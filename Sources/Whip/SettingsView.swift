import SwiftUI
import AppKit

/// Brings the window hosting it to the front, and Whip with it.
///
/// Whip is an accessory app: it has no Dock icon, so opening Settings does not
/// activate it and the window arrives behind whatever the user was looking at —
/// on another Space, entirely invisible. Activating has to happen from inside
/// the window's own lifecycle rather than at the call site, because there are
/// two of those (`SettingsLink` on macOS 14+, and the `showPreferencesWindow:`
/// fallback below it) and only one of them is under our control.
private struct WindowBringsItselfForward: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        // The view has no window yet during makeNSView; one run loop turn later
        // it does.
        DispatchQueue.main.async { bringForward(view.window) }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        // Reopening Settings reuses the window and this view, so the same work
        // has to happen again — onAppear alone does not fire reliably for a
        // window that was only ordered out.
        DispatchQueue.main.async { bringForward(view.window) }
    }

    private func bringForward(_ window: NSWindow?) {
        guard let window else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.makeKeyAndOrderFront(nil)
    }
}

/// Settings applies changes immediately, the way macOS settings normally do.
///
/// The previous version was a single `Form` of `LabeledContent` rows with
/// paragraph-long captions, which macOS lays out as a narrow right-aligned
/// label column plus a value column — so section headers rendered as values and
/// every explanation truncated with an ellipsis. Short labels, grouped
/// sections, and help popovers for the detail.
struct SettingsView: View {
    @EnvironmentObject private var store: UsageStore
    @StateObject private var launchAtLogin = LaunchAtLogin()
    @AppStorage("selectedProvider") private var selectedProviderRaw = AgentProvider.claude.rawValue
    /// In-flight slider positions, keyed by row title, held only while a drag
    /// is in progress. Without this the slider reads back from settings that
    /// have not been written yet and springs back under the pointer.
    @State private var draft: [String: Double] = [:]

    var body: some View {
        Form {
            generalSection

            providerPickerSection

            providerStatusSection

            if selectedProvider == .codex {
                codexSection
            } else {
                loopSection
                if store.settings.claudeEnabled {
                    quotaSection
                    estimateSection
                }
            }
            aboutSection
        }
        .formStyle(.grouped)
        // Keep the shorter Codex tab from collapsing Settings into a cramped
        // utility panel. Taller Claude content remains scrollable.
        .frame(width: 520)
        .frame(minHeight: 680)
        .background(WindowBringsItselfForward())
        .onAppear { launchAtLogin.refresh() }
    }

    private var selectedProvider: AgentProvider {
        AgentProvider(rawValue: selectedProviderRaw) ?? .claude
    }

    private var providerPickerSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Choose provider").font(.headline)
                        Text("Status and controls below follow this selection.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "rectangle.2.swap")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(Brand.primary)
                }

                Picker("Provider", selection: $selectedProviderRaw) {
                    Text("Claude").tag(AgentProvider.claude.rawValue)
                    Text("Codex").tag(AgentProvider.codex.rawValue)
                }
                .pickerStyle(.segmented)
                .controlSize(.large)
                .labelsHidden()
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Brand.primary.opacity(0.13))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Brand.primary.opacity(0.7), lineWidth: 2)
            }
        } header: {
            Text("Provider")
        }
    }

    private var generalSection: some View {
        Section {
            Toggle("Start Whip at login", isOn: Binding(
                get: { launchAtLogin.isEnabled },
                set: { launchAtLogin.set($0) }
            ))
            .disabled(!BuildInfo.isInstalled)
            .help("Whip must be running to update either provider's autonomous-loop state when quota resets.")

            if let failure = launchAtLogin.failure {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(Brand.paused)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("General")
        }
    }

    private var providerStatusSection: some View {
        Section {
            HStack(spacing: 10) {
                WhipMark(state: providerState)
                    .frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(providerStateName).font(.body.weight(.medium))
                    if !providerStatusDetail.isEmpty {
                        Text(providerStatusDetail)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            .padding(.vertical, 2)

            if selectedProvider == .codex, let error = store.codexError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(Brand.paused)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Status")
        }
    }

    private var providerState: LoopState {
        if selectedProvider == .codex {
            return store.settings.codexEnabled ? store.codexSnapshot.loopState : .unmanaged
        }
        return store.settings.claudeEnabled ? store.snapshot.loopState : .unmanaged
    }

    private var providerStateName: String {
        if selectedProvider == .codex && store.codexIsLoading { return "Loading" }
        return switch selectedProvider {
        case .claude where !store.settings.claudeEnabled: "Off"
        case .codex where !store.settings.codexEnabled: "Off"
        default: providerState.displayName
        }
    }

    private var providerStatusDetail: String {
        if selectedProvider == .codex {
            guard store.settings.codexEnabled else { return "Enable Codex support below to read quota." }
            if store.codexIsLoading { return "Reading quota from the local Codex app-server…" }
            if store.codexSnapshot.loopState == .resting,
               let resume = store.codexSnapshot.resumeAt {
                return "Resumes \(settingsResetText(resume))"
            }
            return store.codexSnapshot.loopStateReason
        }
        guard store.settings.claudeEnabled else { return "Enable Claude support below to read quota." }
        if store.snapshot.loopState == .resting, let resume = store.snapshot.resetAt {
            return "Resumes \(settingsResetText(resume))"
        }
        return store.snapshot.loopStateReason
    }

    private func settingsResetText(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }

    // MARK: - Loop

    private var loopSection: some View {
        Section {
            Toggle("Enable Claude support", isOn: Binding(
                get: { store.settings.claudeEnabled },
                set: { store.setClaudeEnabled($0) }
            ))

            if store.settings.claudeEnabled {
                Toggle("Manage the loop file", isOn: Binding(
                    get: { store.settings.managesLoopFile },
                    set: { store.setManagesLoopFile($0) }
                ))
                .help("""
                    Whip keeps ~/.claude/loop.md in one of two states: work the \
                    backlog while there is quota, rest when there is none. Turn this \
                    off to leave the file completely alone.
                    """)

                thresholdSlider(
                "5-hour threshold",
                value: store.settings.pauseThresholds.fiveHour,
                enabled: store.settings.claudeEnabled && store.settings.managesLoopFile,
                help: "How much of the 5-hour window the loop may spend before Whip rests it."
            ) { store.setPauseThreshold(fiveHour: $0) }

                thresholdSlider(
                "Weekly threshold",
                value: store.settings.pauseThresholds.weekly,
                enabled: store.settings.claudeEnabled && store.settings.managesLoopFile,
                help: "Independent of the 5-hour threshold — a lower weekly one keeps the rest of the week for you."
            ) { store.setPauseThreshold(weekly: $0) }

                LabeledContent("File") {
                HStack(spacing: 6) {
                    // Abbreviated, like the transcripts row beneath it. The
                    // absolute form put the account's short username on screen
                    // — in screenshots, screen shares and bug reports — to say
                    // something the reader already knows.
                    Text(abbreviated(LoopFileController.fileURL.path))
                        .font(.callout).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.head)
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([LoopFileController.fileURL])
                    } label: {
                        Image(systemName: "folder")
                    }
                    .buttonStyle(.borderless)
                    .help("Reveal in Finder")
                }
            }

                HStack {
                Button("Write now") { store.writeLoopFileNow() }
                    .disabled(!store.settings.claudeEnabled || !store.settings.managesLoopFile)
                if let message = store.loopFileMessage {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer()
            }

                if let loopFileError = store.loopFileError {
                    Label(loopFileError, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(Brand.paused)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } header: {
            Text("Loop")
        } footer: {
            // Quoting thresholds at someone who has no windows to cross states
            // a rule that cannot fire, which reads as a promise Whip is failing
            // to keep.
            Text(!store.settings.claudeEnabled
                 ? "Claude quota reading and transcript estimation are off. A Whip-managed loop is kept resting until Claude support is enabled again."
                 : store.snapshot.hasNoPlanQuota
                    ? "There is no quota window to rest for on this account, so the loop keeps working. The menu-bar switch forces resting regardless."
                    : "Rests at \(Int(store.settings.pauseThresholds.fiveHour))% of the 5-hour quota or \(Int(store.settings.pauseThresholds.weekly))% of the weekly one, until that window resets. Whichever comes first; the two are independent. The menu-bar switch forces resting regardless.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    /// One threshold row: a slider with its value beside it.
    ///
    /// A slider rather than a text field — a typo in a field silently changes
    /// when the loop rests — and rather than a stepper, which needs eighteen
    /// clicks to cross the useful range. The figure is printed alongside
    /// because a slider alone cannot say "85".
    ///
    /// The write is gated on `onEditingChanged`, so a drag does not save
    /// settings and rewrite loop.md on every intermediate frame.
    @ViewBuilder
    private func thresholdSlider(
        _ title: String,
        value: Double,
        enabled: Bool? = nil,
        help: String,
        onCommit: @escaping (Double) -> Void
    ) -> some View {
        let enabled = enabled ?? store.settings.managesLoopFile
        LabeledContent(title) {
            HStack(spacing: 8) {
                Slider(
                    value: Binding(get: { draft[title] ?? value },
                                   set: { draft[title] = $0 }),
                    in: PauseThresholds.range,
                    step: 5,
                    onEditingChanged: { editing in
                        guard !editing, let settled = draft[title] else { return }
                        draft[title] = nil
                        onCommit(settled)
                    }
                )
                .frame(width: 140)
                Text("\(Int(draft[title] ?? value))%")
                    .monospacedDigit()
                    .frame(width: 38, alignment: .trailing)
            }
        }
        // Thresholds decide nothing while Whip is not writing the file, and a
        // live control that changes nothing is a lie about what the app does.
        //
        // Deliberately NOT disabled for an account with no plan quota, unlike
        // the footer sentence above. The setting is persistent and would govern
        // the moment such an account had a window; blocking it would stop
        // someone configuring Whip before the thing it configures exists.
        .disabled(!enabled)
        // .disabled alone stops the row working without making it look
        // stopped: LabeledContent does not dim its label, and neither the
        // percentage Text nor the Slider's knob visibly change. Rendering the
        // unmanaged state is what showed that — an inert control at full
        // contrast beside a greyed-out "Write now" reads as a bug in the app.
        .opacity(enabled ? 1 : 0.4)
        .help(help)
    }

    // MARK: - Codex preview

    private var codexSection: some View {
        Section {
            Toggle("Enable Codex support", isOn: Binding(
                get: { store.settings.codexEnabled },
                set: { store.setCodexEnabled($0) }
            ))

            if store.settings.codexEnabled {
                thresholdSlider(
                    "\(store.codexSnapshot.primaryLabel) threshold",
                    value: store.settings.codexPauseThresholds.fiveHour,
                    enabled: true,
                    help: "How much of Codex's \(store.codexSnapshot.primaryLabel.lowercased()) quota window autonomous work may use."
                ) { store.setCodexPauseThreshold(primary: $0) }

                if store.codexSnapshot.secondaryDurationMinutes != nil
                    || store.codexSnapshot.secondaryUsagePercentage != nil {
                    thresholdSlider(
                        "\(store.codexSnapshot.secondaryLabel) threshold",
                        value: store.settings.codexPauseThresholds.weekly,
                        enabled: true,
                        help: "How much of Codex's \(store.codexSnapshot.secondaryLabel.lowercased()) quota window autonomous work may use."
                    ) { store.setCodexPauseThreshold(secondary: $0) }
                }

            }
        } header: {
            Text("Loop")
        } footer: {
            Text("Whip gates automation you schedule; it does not schedule Codex. Run ~/.codex/whip/whip-codex-tick from the intended repository on each scheduled tick. Install it and the mandatory credentials-scanner hook with `./scripts/install.sh --codex`. Whip reads quota-only fields and never stores account, session, transcript, or repository identity in its gate state.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: - Quota

    private var quotaSection: some View {
        Section {
            if let used = store.snapshot.quotaFraction {
                LabeledContent("5-hour") {
                    Text(store.snapshot.resetAt.map {
                        "\(Int((used * 100).rounded()))% used · resets \($0.formatted(date: .omitted, time: .shortened))"
                    } ?? "\(Int((used * 100).rounded()))% used")
                    .monospacedDigit()
                }
                if let weekly = store.snapshot.officialWeeklyUsagePercentage {
                    LabeledContent("Weekly") {
                        Text(weeklyValue(weekly)).monospacedDigit()
                    }
                }
            } else if store.snapshot.hasNoPlanQuota {
                // The section footer carries the explanation; repeating it in
                // the row would be the same sentence twice on one screen.
                Label(UsageSnapshot.noPlanQuotaHeadline, systemImage: "infinity")
                    .font(.callout)
            } else if let note = store.snapshot.quotaAge.note {
                Label(note, systemImage: "arrow.clockwise.circle")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            } else if store.snapshot.loopState == .resting, let resets = store.snapshot.resetAt {
                // Resting on a reading that has gone stale inside its own
                // window. There is no current percentage to print, and the
                // resume time is the figure that matters anyway.
                Label("Resting until \(resets.formatted(date: .omitted, time: .shortened))",
                      systemImage: "moon.zzz")
                    .font(.callout)
            } else {
                Label(
                    store.snapshot.stalenessWarning() ?? "Waiting for Claude Code's next response.",
                    systemImage: "clock.badge.exclamationmark"
                )
                .font(.callout).foregroundStyle(Brand.paused)
                .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Claude Code quota")
        } footer: {
            Text(store.snapshot.hasNoPlanQuota
                 ? "Claude Code reports 5-hour and weekly windows only for Claude plan accounts. This session is billed through the Anthropic API, so there is no window for Whip to guard and the loop runs until you stop it."
                 : "Captured locally from Claude Code's status line, which only runs while a session is live. Genuinely unknown quota counts as available, or the loop could never restart itself — but a reading that went stale inside the window it measured keeps resting until that window ends.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func weeklyValue(_ used: Double) -> String {
        let figure = Int(used.rounded())
        guard let reset = store.snapshot.officialWeeklyResetAt else { return "\(figure)% used" }
        return "\(figure)% used · resets \(reset.formatted(date: .abbreviated, time: .shortened))"
    }

    // MARK: - Estimate

    private var estimateSection: some View {
        Section {
            LabeledContent("Transcripts") {
                HStack(spacing: 6) {
                    Text(abbreviated(store.settings.claudeProjectsPath))
                        .font(.callout).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.head)
                    Button("Choose…") { chooseTranscriptsFolder() }
                }
            }
            if store.snapshot.unpricedTokens > 0 {
                Label(
                    "\(store.snapshot.unpricedTokens.formatted()) tokens came from models with no price set, so the cost is an undercount.",
                    systemImage: "info.circle"
                )
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            if let estimateError = store.estimateError {
                Label(estimateError, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(Brand.paused)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Cost estimate")
        } footer: {
            Text("Read locally from Claude Code's transcripts, over the same 5-hour window as the quota. Affects nothing but the cost figure — never the loop. Nothing leaves this machine.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: - About

    /// Which build this is, and — when it matters — which copy.
    ///
    /// Here rather than in the popover: the popover is a glance surface with a
    /// fixed width and a footer already carrying four controls, and this
    /// answers a question asked twice a year. Settings is where someone goes
    /// *when* they are asking it.
    private var aboutSection: some View {
        Section {
            LabeledContent("Version") {
                Text(BuildInfo.displayVersion).monospacedDigit()
            }
            // Only when this is not the installed copy. Two builds routinely
            // share a version string, so the useful fact is which one is
            // running — that is what a machine with five registered copies and
            // an old one starting at login could not answer.
            if let location = BuildInfo.locationNote {
                LabeledContent("Running from") {
                    Text(location)
                        .font(.callout).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.head)
                }
            }
        } header: {
            Text("About")
        } footer: {
            if BuildInfo.locationNote != nil {
                Text("This is not the copy in Applications. Starting it at login is turned off, because the login item would point at a directory the next build deletes.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func abbreviated(_ path: String) -> String {
        path.abbreviatingHomeDirectory()
    }

    private func chooseTranscriptsFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: store.settings.claudeProjectsPath)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        store.setTranscriptsPath(url.path)
    }
}
