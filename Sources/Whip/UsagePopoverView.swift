import SwiftUI
import AppKit

/// The menu-bar item: the brand mark with its ring tracking live state, and the
/// quota percentage.
///
/// This renders `loopState`, not `loopEnabled`. It used to show the switch
/// position, so the bar said "running" while Whip had rested the loop at 91%.
struct UsageMenuBarLabel: View {
    let snapshot: UsageSnapshot

    var body: some View {
        HStack(spacing: 4) {
            WhipMark(state: snapshot.loopState)
                .frame(width: 18, height: 18)
            // Empty for a session with no plan quota, where the mark alone is
            // the whole story. An empty Text would still take the spacing.
            if !snapshot.menuBarText().isEmpty {
                Text(snapshot.menuBarText())
                    .monospacedDigit()
            }
        }
        .accessibilityLabel(accessibility)
    }

    private var accessibility: String {
        let loop = "Whip, loop \(snapshot.loopState.displayName.lowercased())"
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
                Text(store.snapshot.loopStateReason)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            Toggle("Autonomous Loop", isOn: Binding(
                get: { store.snapshot.loopEnabled },
                set: { store.setLoopEnabled($0) }
            ))
            .font(.headline)
            .disabled(store.pendingLoopFileAdoption != nil)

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

    private var header: some View {
        HStack(spacing: 12) {
            UsageRing(used: store.snapshot.quotaFraction,
                      weekly: store.snapshot.weeklyFraction,
                      state: store.snapshot.loopState,
                      unlimited: store.snapshot.hasNoPlanQuota)
            VStack(alignment: .leading, spacing: 2) {
                Text("Whip").font(.headline)
                Text(store.snapshot.loopState.displayName)
                    .font(.subheadline)
                    .foregroundStyle(store.snapshot.loopState == .resting ? Brand.paused : Brand.running)
            }
            Spacer()
        }
    }

    @ViewBuilder
    private var metrics: some View {
        VStack(spacing: 9) {
            if let used = store.snapshot.quotaFraction {
                MetricRow("5-hour quota", "\(Int((used * 100).rounded()))% used", "gauge.with.dots.needle.50percent")
            }
            if let weekly = store.snapshot.officialWeeklyUsagePercentage {
                MetricRow("Weekly quota", "\(Int(weekly.rounded()))% used", "calendar")
            }
            MetricRow("Tokens this window", store.snapshot.tokens.formatted(), "text.word.spacing")
            MetricRow("Messages", store.snapshot.messages.formatted(), "bubble.left.and.bubble.right")
            MetricRow("Estimated cost", store.snapshot.estimatedCostUSD.formatted(.currency(code: "USD")), "dollarsign.circle")
            // Hidden rather than dashed. An em dash in a row labelled "Resets"
            // invites the reader to wait for a time that, in every state where
            // it is absent, is not coming.
            if let resets = store.snapshot.resetAt {
                MetricRow("Resets", resets.formatted(date: .omitted, time: .shortened), "timer")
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

/// Two concentric rings: the 5-hour window outside, the week inside.
///
/// Radius carries the timescale — the bigger ring is the shorter window — and
/// the rows beneath carry the labels. Colour keeps meaning what it already
/// means: how close *that* window is to resting the loop. The centre stays the
/// 5-hour figure, because that is the one the menu bar echoes and the one that
/// governs minute to minute.
private struct UsageRing: View {
    /// Fraction of the window used. Nil when there is no live reading — the
    /// ring shows an em dash rather than a number derived from something else.
    let used: Double?
    /// Fraction of the week used, when Claude Code reported one.
    var weekly: Double?
    let state: LoopState
    /// No plan quota at all. The ring is complete rather than empty — nothing
    /// is being consumed towards a limit, which is not the same as a reading
    /// that failed to arrive.
    var unlimited = false

    private static let outerDiameter: CGFloat = 60
    private static let innerDiameter: CGFloat = 44

    private var tint: Color {
        switch state {
        // Running low turns the ring amber-blue before it ever rests.
        case .active: (used ?? 0) >= 0.85 && !unlimited ? Brand.primary : Brand.running
        case .resting: Brand.paused
        case .unmanaged: Brand.grey
        }
    }

    /// Deliberately not `loopState`. A loop resting because the 5-hour window is
    /// spent must not paint the week red while the week is barely touched.
    private var weeklyTint: Color {
        (weekly ?? 0) >= LoopFileController.weeklyPauseThreshold / 100
            ? Brand.paused
            : Brand.primary
    }

    var body: some View {
        ZStack {
            ring(diameter: Self.outerDiameter, width: 7,
                 fraction: unlimited ? 1 : (used ?? 0), tint: tint)

            if let weekly, !unlimited {
                ring(diameter: Self.innerDiameter, width: 5, fraction: weekly, tint: weeklyTint)
            }

            if unlimited {
                Image(systemName: "infinity").font(.caption.bold())
            } else {
                Text(used.map { "\(Int(($0 * 100).rounded()))%" } ?? "—")
                    .font(.caption.bold()).monospacedDigit()
            }
        }
        .frame(width: Self.outerDiameter, height: Self.outerDiameter)
        .accessibilityElement()
        .accessibilityLabel(accessibility)
    }

    private func ring(diameter: CGFloat, width: CGFloat, fraction: Double, tint: Color) -> some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: width)
            Circle().trim(from: 0, to: fraction)
                .stroke(tint, style: .init(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: diameter, height: diameter)
    }

    private var accessibility: String {
        if unlimited { return "no plan quota" }
        let fiveHour = used.map { "\(Int(($0 * 100).rounded())) percent of the 5-hour window used" }
            ?? "5-hour quota reading unavailable"
        guard let weekly else { return fiveHour }
        return "\(fiveHour), \(Int((weekly * 100).rounded())) percent of the weekly window used"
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
