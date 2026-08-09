import SwiftUI
import WidgetKit

struct UsageEntry: TimelineEntry {
    let date: Date
    let snapshot: UsageSnapshot
}

struct UsageProvider: TimelineProvider {
    func placeholder(in context: Context) -> UsageEntry { entry() }
    func getSnapshot(in context: Context, completion: @escaping (UsageEntry) -> Void) { completion(entry()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<UsageEntry>) -> Void) {
        completion(Timeline(entries: [entry()], policy: .after(.now.addingTimeInterval(15 * 60))))
    }

    private func entry() -> UsageEntry {
        let fallback = UsageSnapshot(resetAt: .now, tokenLimit: 1, provenance: .unknown)
        let snapshot = SnapshotStore.read() ?? fallback
        return UsageEntry(date: .now, snapshot: snapshot)
    }
}

struct WhipWidget: Widget {
    let kind = "WhipWidget"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: UsageProvider()) { entry in
            VStack(alignment: .leading, spacing: 8) {
                Label(entry.snapshot.loopEnabled ? "Loop running" : "Loop paused", systemImage: entry.snapshot.loopEnabled ? "bolt.fill" : "pause.fill")
                    .foregroundStyle(entry.snapshot.loopEnabled ? .green : .orange)
                Text("\(Int(entry.snapshot.usageFraction * 100))% token usage").font(.headline)
                Text("\(Int(entry.snapshot.burnRateTokensPerHour).formatted()) tokens/hour")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .background(Color.clear)
            .padding()
        }
        .configurationDisplayName("Whip")
        .description("Token burn rate and loop status.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct WhipWidgetBundle: WidgetBundle {
    var body: some Widget { WhipWidget() }
}
