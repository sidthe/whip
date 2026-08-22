import SwiftUI
import AppKit

/// The menu-bar item: the brand mark with its ring tracking live state, and the
/// quota percentage.
///
/// This renders `loopState`, not `loopEnabled`. It used to show the switch
/// position, so the bar said "running" while Whip had rested the loop at 91%.
struct UsageMenuBarLabel: View {
    let snapshot: UsageSnapshot
    let codexSnapshot: CodexUsageSnapshot
    let claudeEnabled: Bool
    let codexEnabled: Bool
    @AppStorage("selectedProvider") private var selectedProviderRaw = AgentProvider.claude.rawValue

    var body: some View {
        HStack(spacing: 4) {
            ZStack(alignment: .bottomTrailing) {
                WhipMark(state: selectedState)
                if otherProviderIsResting {
                    Circle().fill(Brand.paused)
                        .frame(width: 5, height: 5)
                        .overlay(Circle().stroke(.background, lineWidth: 1))
                }
            }
            .frame(width: 18, height: 18)
            // Empty for a session with no plan quota, where the mark alone is
            // the whole story. An empty Text would still take the spacing.
            if !menuText.isEmpty || enabledProviders.count > 1 {
                Text(menuText)
                    .monospacedDigit()
                    // MenuBarExtra anchors its window to the full label. A
                    // percentage and a reset time have different natural
                    // widths, so switching providers used to slide the whole
                    // popover sideways beneath the pointer.
                    .frame(width: 44, alignment: .trailing)
            }
        }
        // Fix the complete MenuBarExtra label, not only its Text child. macOS
        // otherwise briefly remeasures the container when @AppStorage changes
        // and reanchors the open window a few points to the right.
        .frame(width: 66, alignment: .leading)
        .transaction { $0.animation = nil }
        .accessibilityLabel(accessibility)
    }

    private var enabledProviders: [AgentProvider] {
        AgentProvider.allCases.filter {
            $0 == .claude ? claudeEnabled : codexEnabled
        }
    }

    private var selectedProvider: AgentProvider? {
        let stored = AgentProvider(rawValue: selectedProviderRaw)
        return enabledProviders.first(where: { $0 == stored }) ?? enabledProviders.first
    }

    private var selectedState: LoopState {
        switch selectedProvider {
        case .claude: snapshot.loopState
        case .codex: codexSnapshot.loopState
        case nil: .unmanaged
        }
    }

    private var otherProviderIsResting: Bool {
        enabledProviders.count > 1 && (
            selectedProvider == .claude
                ? codexSnapshot.loopState == .resting
                : snapshot.loopState == .resting
        )
    }

    private var menuText: String {
        if selectedProvider == .codex {
            if codexSnapshot.loopState == .resting {
                return codexSnapshot.resumeAt?.formatted(date: .omitted, time: .shortened)
                    ?? "Codex"
            }
            return codexSnapshot.primaryFraction
                .map { "\(Int(($0 * 100).rounded()))%" } ?? "—"
        }
        return selectedProvider == .claude ? snapshot.menuBarText() : ""
    }

    private var accessibility: String {
        guard let selectedProvider else { return "Whip, no providers enabled" }
        let loop = "Whip, \(selectedProvider.displayName), loop \(selectedState.displayName.lowercased())"
        let other = otherProviderIsResting ? ", other provider resting" : ""
        if selectedProvider == .codex {
            let quota = codexSnapshot.primaryUsagePercentage
                .map { ", \(codexSnapshot.primaryLabel.lowercased()) \(Int($0.rounded())) percent used" }
                ?? ", quota unknown"
            return loop + quota + other
        }
        if snapshot.loopState == .resting, !snapshot.menuBarText().isEmpty {
            return "\(loop), resuming at \(snapshot.menuBarText())\(other)"
        }
        if snapshot.hasNoPlanQuota {
            return "\(loop), no plan quota\(other)"
        }
        guard let fraction = snapshot.quotaFraction else {
            return "\(loop), quota unknown\(other)"
        }
        return "\(loop), \(Int(fraction * 100)) percent used\(other)"
    }
}

struct UsagePopoverView: View {
    @EnvironmentObject private var store: UsageStore
    @AppStorage("selectedProvider") private var selectedProviderRaw = AgentProvider.claude.rawValue

    private var enabledProviders: [AgentProvider] {
        AgentProvider.allCases.filter {
            $0 == .claude ? store.settings.claudeEnabled : store.settings.codexEnabled
        }
    }

    private var selectedProvider: AgentProvider? {
        let stored = AgentProvider(rawValue: selectedProviderRaw)
        return enabledProviders.first(where: { $0 == stored }) ?? enabledProviders.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if enabledProviders.count > 1 { providerPicker }

            if selectedProvider == .claude, let url = store.pendingLoopFileAdoption {
                adoptionPrompt(url)
                Divider()
            }

            switch selectedProvider {
            case .claude: claudePage
            case .codex: codexPage
            case nil: noProvidersPage
            }

            Divider()

            if selectedProvider == .codex {
                Toggle("Codex autonomous loop", isOn: Binding(
                    get: { store.codexSnapshot.loopEnabled },
                    set: { store.setCodexLoopEnabled($0) }
                ))
                .font(.headline)
            } else if selectedProvider == .claude {
                Toggle("Claude autonomous loop", isOn: Binding(
                    get: { store.snapshot.loopEnabled },
                    set: { store.setLoopEnabled($0) }
                ))
                .font(.headline)
                .disabled(store.pendingLoopFileAdoption != nil)
            }

            ForEach(problems, id: \.self) { problem in
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(Brand.paused)
                    .fixedSize(horizontal: false, vertical: true)
            }

            footer
        }
        .padding(16)
        .frame(width: 340)
    }

    private var providerPicker: some View {
        Picker("Provider", selection: $selectedProviderRaw) {
            ForEach(enabledProviders, id: \.rawValue) { provider in
                Text(provider == .claude ? "Claude" : "Codex").tag(provider.rawValue)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    private var noProvidersPage: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("No providers enabled", systemImage: "pause.circle")
                .font(.headline)
            Text("Enable Claude or Codex in Settings to monitor quota and manage an autonomous loop.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var claudePage: some View {
        VStack(alignment: .leading, spacing: 14) {
            claudeHeader
            metrics

            if let caption = store.snapshot.stalenessWarning() {
                Label(caption, systemImage: "clock.badge.exclamationmark")
                    .font(.caption).foregroundStyle(Brand.paused)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let note = store.snapshot.quotaAge.note {
                Label(note, systemImage: store.snapshot.hasNoPlanQuota
                      ? "infinity" : "arrow.clockwise.circle")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !store.snapshot.loopStateReason.isEmpty {
                Text(store.snapshot.loopStateReason)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var codexPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            codexHeader

            VStack(spacing: 9) {
                if let reset = store.codexSnapshot.primaryResetAt {
                    MetricRow("\(store.codexSnapshot.primaryLabel) resets",
                              codexResetText(reset), "calendar")
                }
                if let reset = store.codexSnapshot.secondaryResetAt {
                    MetricRow("\(store.codexSnapshot.secondaryLabel) resets",
                              codexResetText(reset), "calendar.badge.clock")
                }
            }

            Text(store.codexSnapshot.loopStateReason)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let error = store.codexError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(Brand.paused)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var codexHeader: some View {
        HStack(spacing: 12) {
            UsageRing(
                fraction: store.codexSnapshot.primaryFraction,
                caption: store.codexSnapshot.primaryLabel,
                tint: codexPrimaryTint,
                accessibilityWindow: "Codex \(store.codexSnapshot.primaryLabel.lowercased()) window"
            )

            if let secondary = store.codexSnapshot.secondaryFraction {
                UsageRing(
                    fraction: secondary,
                    caption: store.codexSnapshot.secondaryLabel,
                    tint: secondary >= store.settings.codexPauseThresholds.weekly / 100
                        ? Brand.paused : Brand.primary,
                    accessibilityWindow: "Codex \(store.codexSnapshot.secondaryLabel.lowercased()) window"
                )
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Codex").font(.headline)
                Text(store.codexIsLoading ? "Loading" : store.codexSnapshot.loopState.displayName)
                    .font(.subheadline)
                    .foregroundStyle(store.codexSnapshot.loopState == .resting
                                     ? Brand.paused : Brand.running)
            }
            Spacer()
        }
    }

    private var codexPrimaryTint: Color {
        switch store.codexSnapshot.loopState {
        case .resting: Brand.paused
        case .unmanaged: Brand.grey
        case .active:
            (store.codexSnapshot.primaryFraction ?? 0)
                >= store.settings.codexPauseThresholds.fiveHour / 100
                ? Brand.primary : Brand.running
        }
    }

    private func codexResetText(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        guard !Calendar.current.isDate(date, inSameDayAs: .now) else { return time }
        return "\(date.formatted(.dateTime.weekday(.abbreviated))) \(time)"
    }

    private var claudeHeader: some View {
        HStack(spacing: 12) {
            // Two dials side by side rather than one inside the other. There is
            // room for both at full size, and each then carries its own figure
            // in its own middle — with concentric rings only the outer one
            // could, and the inner arc had to be read against a number that was
            // not its own.
            UsageRing(fraction: store.snapshot.quotaFraction,
                      caption: store.snapshot.hasNoPlanQuota ? "" : "5-hour",
                      tint: fiveHourTint,
                      unlimited: store.snapshot.hasNoPlanQuota,
                      accessibilityWindow: "5-hour window")

            if let weekly = store.snapshot.weeklyFraction {
                UsageRing(fraction: weekly,
                          caption: "Week",
                          tint: weeklyTint(weekly),
                          accessibilityWindow: "weekly window")
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Whip").font(.headline)
                Text(store.snapshot.loopState.displayName)
                    .font(.subheadline)
                    .foregroundStyle(store.snapshot.loopState == .resting ? Brand.paused : Brand.running)
            }
            Spacer()
        }
    }

    /// The loop rests on this one, so it carries the loop's colour.
    private var fiveHourTint: Color {
        switch store.snapshot.loopState {
        case .active:
            // Running low turns the ring blue before it ever rests.
            (store.snapshot.quotaFraction ?? 0) >= store.settings.pauseThresholds.fiveHour / 100
                && !store.snapshot.hasNoPlanQuota ? Brand.primary : Brand.running
        case .resting: Brand.paused
        case .unmanaged: Brand.grey
        }
    }

    /// Deliberately not the loop state. A loop resting because the 5-hour window
    /// is spent must not paint the week red while the week is barely touched.
    ///
    /// Against the user's own threshold, not a fixed one: a ring that warns at
    /// 95% while the loop actually rests at 70% is worse than no warning.
    private func weeklyTint(_ weekly: Double) -> Color {
        weekly >= store.settings.pauseThresholds.weekly / 100 ? Brand.paused : Brand.primary
    }

    @ViewBuilder
    private var metrics: some View {
        VStack(spacing: 9) {
            // No quota rows. Each dial now carries its own figure in its own
            // middle, and printing "62% used" two centimetres under a ring
            // reading 62% is the same number twice.
            MetricRow("Tokens this window", store.snapshot.tokens.formatted(), "text.word.spacing")
            MetricRow("Messages", store.snapshot.messages.formatted(), "bubble.left.and.bubble.right")
            MetricRow("Estimated cost", store.snapshot.estimatedCostUSD.formatted(.currency(code: "USD")), "dollarsign.circle")
            // Hidden rather than dashed. An em dash in a row labelled "Resets"
            // invites the reader to wait for a time that, in every state where
            // it is absent, is not coming.
            if let resets = store.snapshot.resetAt {
                MetricRow("Resets", resets.formatted(date: .omitted, time: .shortened), "timer")
            }
            // The week's horizon, beside its percentage in the ring above. 58%
            // of the week means nothing without knowing whether it refills in
            // two hours or in five days. A different icon from the row above
            // it: two identical ones on adjacent rows make them harder to tell
            // apart, and telling them apart is the entire point.
            if let weeklyResets = store.snapshot.weeklyResetText() {
                MetricRow("Week resets", weeklyResets, "calendar")
            }
        }
    }

    private func adoptionPrompt(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("There is already a loop file", systemImage: "doc.badge.ellipsis")
                .font(.headline)
            Text("\(url.path) was not written by Whip. Managing it replaces its contents — the current file is kept as loop.md.backup.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Back up and manage") { store.adoptLoopFile() }
                    .buttonStyle(.borderedProminent)
                Button("Leave it alone") { store.declineLoopFile() }
            }
        }
    }

    private var problems: [String] {
        switch selectedProvider {
        case .claude: [store.loopFileError, store.estimateError].compactMap { $0 }
        case .codex, nil: []
        }
    }

    private var footer: some View {
        HStack {
            if selectedProvider != nil {
                Text("Updated \(selectedUpdatedAt, style: .relative) ago")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if selectedProvider != nil {
                Button { Task { await store.refresh(rescanTranscripts: true) } } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Refresh now")
            }
            settingsButton
            Button("Quit") { NSApp.terminate(nil) }
                .buttonStyle(.borderless)
        }
    }

    private var selectedUpdatedAt: Date {
        switch selectedProvider {
        case .claude: store.snapshot.updatedAt
        case .codex: store.codexSnapshot.updatedAt
        case nil: .now
        }
    }

    @ViewBuilder
    private var settingsButton: some View {
        if #available(macOS 14.0, *) {
            SettingsLink { Text("Settings…") }.buttonStyle(.borderless)
        } else {
            Button("Settings…") {
                NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
            }
            .buttonStyle(.borderless)
        }
    }
}

/// One dial: a window's consumption, its figure in the middle, its name under it.
///
/// The caption is what makes two of these side by side legible — with the rings
/// nested, radius had to carry the timescale and only the outer one could show
/// its own number. Colour still means the same thing it always did: how close
/// this window is to resting the loop.
private struct UsageRing: View {
    /// Fraction of the window used. Nil when there is no live reading — the
    /// ring shows an em dash rather than a number derived from something else.
    let fraction: Double?
    let caption: String
    let tint: Color
    /// No plan quota at all. The ring is complete rather than empty — nothing
    /// is being consumed towards a limit, which is not the same as a reading
    /// that failed to arrive.
    var unlimited = false
    /// Named in the accessibility label, where the caption is too terse alone.
    let accessibilityWindow: String

    private static let diameter: CGFloat = 54
    private static let lineWidth: CGFloat = 6

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle().stroke(.quaternary, lineWidth: Self.lineWidth)
                Circle().trim(from: 0, to: unlimited ? 1 : (fraction ?? 0))
                    .stroke(tint, style: .init(lineWidth: Self.lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if unlimited {
                    Image(systemName: "infinity").font(.caption.bold())
                } else {
                    Text(fraction.map { "\(Int(($0 * 100).rounded()))%" } ?? "—")
                        .font(.caption.bold()).monospacedDigit()
                }
            }
            .frame(width: Self.diameter, height: Self.diameter)

            // Empty for an account with no windows at all: naming a 5-hour
            // window under a ring that means "no limit" contradicts it.
            if !caption.isEmpty {
                Text(caption)
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(accessibility)
    }

    private var accessibility: String {
        if unlimited { return "no plan quota" }
        return fraction.map { "\(Int(($0 * 100).rounded())) percent of the \(accessibilityWindow) used" }
            ?? "\(accessibilityWindow) reading unavailable"
    }
}

private struct MetricRow: View {
    let title: String, value: String, icon: String
    init(_ title: String, _ value: String, _ icon: String) {
        self.title = title; self.value = value; self.icon = icon
    }
    var body: some View {
        HStack {
            Label(title, systemImage: icon).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }
        .font(.subheadline)
    }
}
