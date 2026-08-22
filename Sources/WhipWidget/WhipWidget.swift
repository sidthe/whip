import SwiftUI
import WidgetKit

struct UsageEntry: TimelineEntry {
    let date: Date
    let snapshot: UsageSnapshot?
}

struct UsageProvider: TimelineProvider {
    func placeholder(in context: Context) -> UsageEntry { entry() }
    func getSnapshot(in context: Context, completion: @escaping (UsageEntry) -> Void) {
        completion(entry())
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<UsageEntry>) -> Void) {
        completion(Timeline(entries: [entry()], policy: .after(.now.addingTimeInterval(15 * 60))))
    }

    /// Nil when there is nothing to show — no App Group configured, or the app
    /// has never run. Rendering an invented zero would be worse than saying so.
    private func entry() -> UsageEntry {
        UsageEntry(date: .now, snapshot: SnapshotStore.read())
    }
}

struct WhipWidget: Widget {
    let kind = "WhipWidget"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: UsageProvider()) { entry in
            // containerBackground is macOS 14+, but the deployment target is
            // 13.0 — without the guard the widget simply fails to build.
            if #available(macOS 14.0, *) {
                WhipWidgetView(entry: entry)
                    .containerBackground(.fill.tertiary, for: .widget)
            } else {
                WhipWidgetView(entry: entry)
            }
        }
        .configurationDisplayName("Whip")
        .description("Loop state and quota at a glance.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct WhipWidgetView: View {
    let entry: UsageEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let snapshot = entry.snapshot {
                Label(
                    effectiveState(snapshot).displayName,
                    systemImage: effectiveState(snapshot).iconName
                )
                .foregroundStyle(effectiveState(snapshot) == .resting ? .orange : .green)
                .font(.headline)

                Text(quota(snapshot))
                    .font(.title3).monospacedDigit()

                // The week, with its horizon attached. Omitted entirely rather
                // than dashed when there is no weekly window — an API-billed
                // account has no week to show, and an empty row states a fact
                // that does not exist.
                if let weekly = weeklyLine(snapshot) {
                    Text(weekly).font(.caption).foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                if let codex = snapshot.codex, codex.enabled {
                    Text(codexLine(codex))
                        .font(.caption).foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                // The one surface glanced at without opening anything must not
                // present a frozen number as current.
                if let caption = staleness(snapshot) {
                    Text(caption).font(.caption2).foregroundStyle(.secondary)
                } else {
                    Text("\(Int(snapshot.burnRateTokensPerHour).formatted()) tokens/hour")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Label("Open Whip", systemImage: "questionmark.circle")
                    .font(.headline)
                Text("No shared data yet. The widget needs an App Group — see the docs.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding()
    }

    private func effectiveState(_ snapshot: UsageSnapshot) -> LoopState {
        if snapshot.codex?.loopState == .resting { return .resting }
        return snapshot.loopState
    }

    private func codexLine(_ codex: CodexUsageSnapshot) -> String {
        let usage = codex.primaryUsagePercentage.map { "\(Int($0.rounded()))%" } ?? "unknown"
        return "Codex \(usage) · \(codex.loopState.displayName.lowercased())"
    }

    private func quota(_ snapshot: UsageSnapshot) -> String {
        if let fraction = snapshot.quotaFraction { return "\(Int((fraction * 100).rounded()))% used" }
        return switch snapshot.quotaAge {
        case .noQuota: UsageSnapshot.noPlanQuotaHeadline
        // Short by necessity: a small widget has one line for this. The popover
        // carries the sentence explaining what is being waited for.
        case .rolledOver: "New window"
        case .live, .stale, .missing: "quota unknown"
        }
    }

    /// "Week 58% · Thu 13:11". Both halves or neither: a percentage without its
    /// reset is the ambiguity this line exists to remove, and a reset without a
    /// percentage is a date with nothing to measure it against.
    private func weeklyLine(_ snapshot: UsageSnapshot) -> String? {
        guard let fraction = snapshot.weeklyFraction,
              let reset = snapshot.weeklyResetText() else { return nil }
        return "Week \(Int((fraction * 100).rounded()))% · \(reset)"
    }

    private func staleness(_ snapshot: UsageSnapshot) -> String? {
        let age = Date.now.timeIntervalSince(snapshot.updatedAt)
        // A no-quota session has nothing that could go stale, and a rolled-over
        // one is current — it is its subject that expired. Both drop through to
        // the burn rate rather than claiming a reading is out of date.
        guard age > 900 else {
            return snapshot.stalenessWarning() == nil ? nil : "quota reading is not current"
        }
        return "last updated \(UsageSnapshot.QuotaAge.elapsed(since: snapshot.updatedAt, now: .now)) ago"
    }
}

@main
struct WhipWidgetBundle: WidgetBundle {
    var body: some Widget { WhipWidget() }
}
