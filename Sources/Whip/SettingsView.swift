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

    var body: some View {
        Form {
            loopSection
            quotaSection
            estimateSection
        }
        .formStyle(.grouped)
        // Width only. Pinning the height to 600 left the content — which
        // measures 632 — scrolling by the 32pt it was short, with the last
        // footer line clipped. Unpinned, the Settings scene sizes the window to
        // whatever the current state actually needs.
        .frame(width: 520)
        .background(WindowBringsItselfForward())
        .onAppear { launchAtLogin.refresh() }
    }

    // MARK: - Loop

    private var loopSection: some View {
        Section {
            HStack(spacing: 10) {
                WhipMark(state: store.snapshot.loopState)
                    .frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(store.snapshot.loopState.displayName)
                        .font(.body.weight(.medium))
                    if !store.snapshot.loopStateReason.isEmpty {
                        Text(store.snapshot.loopStateReason)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            .padding(.vertical, 2)

            Toggle("Start Whip at login", isOn: Binding(
                get: { launchAtLogin.isEnabled },
                set: { launchAtLogin.set($0) }
            ))
            .help("""
                While Whip is not running nothing maintains the loop file, so a                 loop left resting has nothing to switch it back when the quota                 returns.
                """)
            if let failure = launchAtLogin.failure {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(Brand.paused)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Toggle("Manage the loop file", isOn: Binding(
                get: { store.settings.managesLoopFile },
                set: { store.setManagesLoopFile($0) }
            ))
            .help("""
                Whip keeps ~/.claude/loop.md in one of two states: work the \
                backlog while there is quota, rest when there is none. Turn this \
                off to leave the file completely alone.
                """)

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
                    .disabled(!store.settings.managesLoopFile)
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
        } header: {
            Text("Loop")
        } footer: {
            // Quoting thresholds at someone who has no windows to cross states
            // a rule that cannot fire, which reads as a promise Whip is failing
            // to keep.
            Text(store.snapshot.hasNoPlanQuota
                 ? "There is no quota window to rest for on this account, so the loop keeps working. The menu-bar switch forces resting regardless."
                 : "Rests at \(Int(LoopFileController.fiveHourPauseThreshold))% of the 5-hour quota or \(Int(LoopFileController.weeklyPauseThreshold))% of the weekly one, until that window resets. The menu-bar switch forces resting regardless.")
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
