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
                    snapshot.loopState.displayName,
                    systemImage: snapshot.loopState.iconName
                )
                .foregroundStyle(snapshot.loopState == .resting ? .orange : .green)
                .font(.headline)

                Text(quota(snapshot))
                    .font(.title3).monospacedDigit()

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

    private func quota(_ snapshot: UsageSnapshot) -> String {
        if let fraction = snapshot.quotaFraction { return "\(Int((fraction * 100).rounded()))% used" }
        return snapshot.hasNoPlanQuota ? UsageSnapshot.noPlanQuotaHeadline : "quota unknown"
    }

    private func staleness(_ snapshot: UsageSnapshot) -> String? {
        let age = Date.now.timeIntervalSince(snapshot.updatedAt)
        // A no-quota session has nothing that could go stale, so it drops
        // through to the burn rate — the only live figure it has.
        guard age > 900 else {
            return snapshot.quotaAge.isLive || snapshot.hasNoPlanQuota
                ? nil
                : "quota reading is not current"
        }
        return "last updated \(UsageSnapshot.QuotaAge.elapsed(since: snapshot.updatedAt, now: .now)) ago"
    }
}

@main
struct WhipWidgetBundle: WidgetBundle {
    var body: some Widget { WhipWidget() }
}
