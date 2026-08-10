import SwiftUI
import AppKit

struct UsageMenuBarLabel: View {
    let snapshot: UsageSnapshot

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: snapshot.loopEnabled ? "bolt.circle.fill" : "pause.circle.fill")
            Text("\(Int(snapshot.usageFraction * 100))%")
                .monospacedDigit()
        }
        .foregroundStyle(snapshot.loopEnabled ? Color.primary : Color.orange)
        .accessibilityLabel("Claude usage \(Int(snapshot.usageFraction * 100)) percent")
    }
}

struct UsagePopoverView: View {
    @EnvironmentObject private var store: UsageStore

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                UsageRing(fraction: store.snapshot.usageFraction)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Whip").font(.headline)
                    Text(store.snapshot.provenance.rawValue.replacingOccurrences(of: "_", with: " "))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }

            Divider()

            VStack(spacing: 10) {
                if let percentage = store.snapshot.officialUsagePercentage {
                    MetricRow("5-hour quota", "\(Int(percentage))% used", "gauge.with.dots.needle.50percent")
                }
                if let percentage = store.snapshot.officialWeeklyUsagePercentage {
                    MetricRow("Weekly quota", "\(Int(percentage))% used", "calendar")
                }
                MetricRow(store.snapshot.provenance == .official ? "Local token traffic" : "Tokens", tokenValue, "text.word.spacing")
                MetricRow("Messages", store.snapshot.messages.formatted(), "bubble.left.and.bubble.right")
                MetricRow("Estimated cost", store.snapshot.estimatedCostUSD.formatted(.currency(code: "USD")), "dollarsign.circle")
                MetricRow("Resets", store.snapshot.resetAt.formatted(date: .omitted, time: .shortened), "timer")
                MetricRow("Loop", store.snapshot.loopState.displayName, store.snapshot.loopState.iconName)
            }

            // A stale percentage must never be shown as though it were current.
            if let caption = store.snapshot.quotaAge.caption() {
                Label(caption, systemImage: "clock.badge.exclamationmark")
                    .font(.caption).foregroundStyle(.orange)
            }

            if !store.snapshot.loopStateReason.isEmpty {
                Text(store.snapshot.loopStateReason)
                    .font(.caption).foregroundStyle(.secondary)
            }

            if let loopFileError = store.loopFileError {
                Label(loopFileError, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.red)
            }

            Divider()

            Toggle("Autonomous Loop", isOn: Binding(
                get: { store.snapshot.loopEnabled },
                set: { store.setLoopEnabled($0) }
            ))
            .font(.headline)

            if let errorMessage = store.errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red)
            }

            HStack {
                Text("Updated \(store.snapshot.updatedAt, style: .relative) ago")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button { Task { await store.refresh() } } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                settingsButton
            }

            Divider()

            Button("Quit Whip") {
                NSApp.terminate(nil)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(16)
        .frame(width: 330)
    }

    private var tokenValue: String {
        if store.snapshot.officialUsagePercentage != nil {
            return store.snapshot.tokens.formatted()
        }
        return "\(store.snapshot.tokens.formatted()) / \(store.snapshot.tokenLimit.formatted())"
    }

    @ViewBuilder
    private var settingsButton: some View {
        if #available(macOS 14.0, *) {
            SettingsLink { Text("Settings…") }
                .buttonStyle(.borderless)
        } else {
            Button("Settings…") {
                NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
            }
            .buttonStyle(.borderless)
        }
    }
}

private struct UsageRing: View {
    let fraction: Double
    var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: 7)
            Circle().trim(from: 0, to: fraction)
                .stroke(fraction >= 0.9 ? Color.red : Color.accentColor, style: .init(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(Int(fraction * 100))%").font(.caption.bold()).monospacedDigit()
        }
        .frame(width: 54, height: 54)
    }
}

private struct MetricRow: View {
    let title: String
    let value: String
    let icon: String
    init(_ title: String, _ value: String, _ icon: String) { self.title = title; self.value = value; self.icon = icon }
    var body: some View {
        HStack {
            Label(title, systemImage: icon).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }.font(.subheadline)
    }
}
