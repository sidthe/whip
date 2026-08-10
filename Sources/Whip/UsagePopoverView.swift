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
            Text(snapshot.menuBarText())
                .monospacedDigit()
        }
        .accessibilityLabel(accessibility)
    }

    private var accessibility: String {
        let loop = "Whip, loop \(snapshot.loopState.displayName.lowercased())"
        if snapshot.loopState == .resting {
            return "\(loop), resuming at \(snapshot.menuBarText())"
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

            if let caption = store.snapshot.quotaAge.caption() {
                Label(caption, systemImage: "clock.badge.exclamationmark")
                    .font(.caption).foregroundStyle(Brand.paused)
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
            UsageRing(fraction: store.snapshot.quotaFraction, state: store.snapshot.loopState)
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
            if let percentage = store.snapshot.officialUsagePercentage {
                MetricRow("5-hour quota", "\(Int(percentage))% used", "gauge.with.dots.needle.50percent")
            }
            if let percentage = store.snapshot.officialWeeklyUsagePercentage {
                MetricRow("Weekly quota", "\(Int(percentage))% used", "calendar")
            }
            MetricRow(
                store.snapshot.provenance == .official ? "Local token traffic" : "Tokens",
                tokenValue, "text.word.spacing"
            )
            MetricRow("Messages", store.snapshot.messages.formatted(), "bubble.left.and.bubble.right")
            MetricRow("Estimated cost", store.snapshot.estimatedCostUSD.formatted(.currency(code: "USD")), "dollarsign.circle")
            MetricRow("Resets", store.snapshot.resetAt.formatted(date: .omitted, time: .shortened), "timer")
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

    private var tokenValue: String {
        let tokens = store.snapshot.tokens.formatted()
        if store.snapshot.provenance == .official { return tokens }
        return "\(tokens) / \(store.snapshot.tokenLimit.formatted())"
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

/// Ring tinted by state, per the brand: green running, red reined in.
private struct UsageRing: View {
    /// Nil when there is no live quota reading — the ring shows an em dash
    /// rather than a number derived from something else.
    let fraction: Double?
    let state: LoopState

    private var tint: Color {
        switch state {
        case .active: (fraction ?? 0) >= 0.85 ? Brand.primary : Brand.running
        case .resting: Brand.paused
        case .unmanaged: Brand.grey
        }
    }

    var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: 7)
            Circle().trim(from: 0, to: fraction ?? 0)
                .stroke(tint, style: .init(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(fraction.map { "\(Int($0 * 100))%" } ?? "—")
                .font(.caption.bold()).monospacedDigit()
        }
        .frame(width: 54, height: 54)
        .accessibilityLabel(fraction.map { "\(Int($0 * 100)) percent of quota used" }
            ?? "quota reading unavailable")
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
