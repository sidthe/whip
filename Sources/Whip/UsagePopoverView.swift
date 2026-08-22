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

    var body: some View {
        HStack(spacing: 4) {
            WhipMark(state: effectiveState)
                .frame(width: 18, height: 18)
            // Empty for a session with no plan quota, where the mark alone is
            // the whole story. An empty Text would still take the spacing.
            if !menuText.isEmpty {
                Text(menuText)
                    .monospacedDigit()
            }
        }
        .accessibilityLabel(accessibility)
    }

    private var effectiveState: LoopState {
        if codexSnapshot.enabled, codexSnapshot.loopState == .resting { return .resting }
        return snapshot.loopState
    }

    private var menuText: String {
        if codexSnapshot.enabled, codexSnapshot.loopState == .resting {
            return codexSnapshot.resumeAt?.formatted(date: .omitted, time: .shortened)
                ?? "Codex"
        }
        return snapshot.menuBarText()
    }

    private var accessibility: String {
        let loop = "Whip, loop \(effectiveState.displayName.lowercased())"
        if codexSnapshot.enabled, codexSnapshot.loopState == .resting {
            return "\(loop), Codex quota resting"
        }
        if snapshot.loopState == .resting, !snapshot.menuBarText().isEmpty {
            return "\(loop), resuming at \(snapshot.menuBarText())"
        }
        if snapshot.hasNoPlanQuota {
            return "\(loop), no plan quota"
        }
        guard let fraction = snapshot.quotaFraction else {
            return "\(loop), quota unknown"
        }
        return "\(loop), \(Int(fraction * 100)) percent used"
    }
}

struct UsagePopoverView: View {
    @EnvironmentObject private var store: UsageStore

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            if let url = store.pendingLoopFileAdoption {
                adoptionPrompt(url)
                Divider()
            }

            metrics

            if store.codexSnapshot.enabled {
                codexStatus
            }

            if let caption = store.snapshot.stalenessWarning() {
                Label(caption, systemImage: "clock.badge.exclamationmark")
                    .font(.caption).foregroundStyle(Brand.paused)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let note = store.snapshot.quotaAge.note {
                // Deliberately secondary, not Brand.paused. These are states
                // where Whip is waiting on Claude Code, not on the user.
                Label(note, systemImage: store.snapshot.hasNoPlanQuota ? "infinity" : "arrow.clockwise.circle")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !store.snapshot.loopStateReason.isEmpty {
                if store.codexSnapshot.enabled {
                    Label(store.snapshot.loopStateReason, systemImage: "c.circle")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(store.snapshot.loopStateReason)
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Divider()

            Toggle("Claude autonomous loop", isOn: Binding(
                get: { store.snapshot.loopEnabled },
                set: { store.setLoopEnabled($0) }
            ))
            .font(.headline)
            .disabled(store.pendingLoopFileAdoption != nil)

            if store.codexSnapshot.enabled {
                Toggle("Codex autonomous loop", isOn: Binding(
                    get: { store.codexSnapshot.loopEnabled },
                    set: { store.setCodexLoopEnabled($0) }
                ))
                .font(.headline)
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

    private var codexStatus: some View {
        VStack(alignment: .leading, spacing: 5) {
            Divider()
            HStack {
                Label("Codex", systemImage: "terminal")
                    .font(.headline)
                Spacer()
                if let used = store.codexSnapshot.primaryUsagePercentage {
                    Text("\(Int(used.rounded()))%")
                        .monospacedDigit()
                }
                Text(store.codexSnapshot.loopState.displayName)
                    .foregroundStyle(store.codexSnapshot.loopState == .resting
                                     ? Brand.paused : Brand.running)
            }
            Text(store.codexSnapshot.loopStateReason)
                .font(.caption).foregroundStyle(.secondary)
            if let error = store.codexError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(Brand.paused)
            }
        }
    }

    private var header: some View {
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
        [store.loopFileError, store.estimateError].compactMap { $0 }
    }

    private var footer: some View {
        HStack {
            Text("Updated \(store.snapshot.updatedAt, style: .relative) ago")
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button { Task { await store.refresh(rescanTranscripts: true) } } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help("Refresh now")
            settingsButton
            Button("Quit") { NSApp.terminate(nil) }
                .buttonStyle(.borderless)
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
