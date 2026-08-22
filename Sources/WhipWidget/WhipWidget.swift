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

    private func entry() -> UsageEntry {
        UsageEntry(date: .now, snapshot: SnapshotStore.read())
    }
}

/// Keeps the original kind so existing Whip widgets migrate to the
/// Claude-specific view rather than disappearing after the update.
struct WhipClaudeWidget: Widget {
    let kind = "WhipWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: UsageProvider()) { entry in
            if #available(macOS 14.0, *) {
                WhipWidgetView(entry: entry, provider: .claude)
                    .containerBackground(.fill.tertiary, for: .widget)
            } else {
                WhipWidgetView(entry: entry, provider: .claude)
            }
        }
        .configurationDisplayName("Whip — Claude")
        .description("Claude loop state and quota at a glance.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct WhipCodexWidget: Widget {
    let kind = "WhipCodexWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: UsageProvider()) { entry in
            if #available(macOS 14.0, *) {
                WhipWidgetView(entry: entry, provider: .codex)
                    .containerBackground(.fill.tertiary, for: .widget)
            } else {
                WhipWidgetView(entry: entry, provider: .codex)
            }
        }
        .configurationDisplayName("Whip — Codex")
        .description("Codex loop state and quota at a glance.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct WhipWidgetView: View {
    let entry: UsageEntry
    let provider: AgentProvider

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let snapshot = entry.snapshot {
                switch provider {
                case .claude: claude(snapshot)
                case .codex: codex(snapshot)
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

    @ViewBuilder
    private func claude(_ snapshot: UsageSnapshot) -> some View {
        Label(snapshot.loopState.displayName, systemImage: snapshot.loopState.iconName)
            .foregroundStyle(snapshot.loopState == .resting ? .orange : .green)
            .font(.headline)

        Text(claudeQuota(snapshot)).font(.title3).monospacedDigit()

        if let weekly = claudeWeeklyLine(snapshot) {
            Text(weekly).font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }

        if let caption = claudeStaleness(snapshot) {
            Text(caption).font(.caption2).foregroundStyle(.secondary)
        } else {
            Text("\(Int(snapshot.burnRateTokensPerHour).formatted()) tokens/hour")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func codex(_ snapshot: UsageSnapshot) -> some View {
        if let codex = snapshot.codex, codex.enabled {
            Label(codex.loopState.displayName, systemImage: codex.loopState.iconName)
                .foregroundStyle(codex.loopState == .resting ? .orange : .green)
                .font(.headline)

            Text(codex.primaryUsagePercentage
                .map { "\(Int($0.rounded()))% used" } ?? "quota unknown")
                .font(.title3).monospacedDigit()

            Text(codexWindowLine(
                label: codex.primaryLabel,
                percentage: nil,
                reset: codex.primaryResetAt
            ))
            .font(.caption).foregroundStyle(.secondary).monospacedDigit()

            if codex.secondaryUsagePercentage != nil || codex.secondaryResetAt != nil {
                Text(codexWindowLine(
                    label: codex.secondaryLabel,
                    percentage: codex.secondaryUsagePercentage,
                    reset: codex.secondaryResetAt
                ))
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }

            if Date.now.timeIntervalSince(codex.updatedAt) > CodexRateLimitState.maximumAge {
                Text("Codex reading is not current")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        } else {
            Label("Codex is off", systemImage: "terminal")
                .font(.headline)
            Text("Enable Codex support in Whip Settings.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func claudeQuota(_ snapshot: UsageSnapshot) -> String {
        if let fraction = snapshot.quotaFraction {
            return "\(Int((fraction * 100).rounded()))% used"
        }
        return switch snapshot.quotaAge {
        case .noQuota: UsageSnapshot.noPlanQuotaHeadline
        case .rolledOver: "New window"
        case .live, .stale, .missing: "quota unknown"
        }
    }

    private func claudeWeeklyLine(_ snapshot: UsageSnapshot) -> String? {
        guard let fraction = snapshot.weeklyFraction,
              let reset = snapshot.weeklyResetText() else { return nil }
        return "Week \(Int((fraction * 100).rounded()))% · \(reset)"
    }

    private func claudeStaleness(_ snapshot: UsageSnapshot) -> String? {
        let age = Date.now.timeIntervalSince(snapshot.updatedAt)
        guard age > 900 else {
            return snapshot.stalenessWarning() == nil ? nil : "quota reading is not current"
        }
        return "last updated \(UsageSnapshot.QuotaAge.elapsed(since: snapshot.updatedAt, now: .now)) ago"
    }

    private func codexWindowLine(label: String, percentage: Double?, reset: Date?) -> String {
        var parts = [label]
        if let percentage { parts.append("\(Int(percentage.rounded()))%") }
        if let reset { parts.append(shortReset(reset)) }
        return parts.joined(separator: " · ")
    }

    private func shortReset(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        guard !Calendar.current.isDate(date, inSameDayAs: .now) else { return time }
        return "\(date.formatted(.dateTime.weekday(.abbreviated))) \(time)"
    }
}

@main
struct WhipWidgetBundle: WidgetBundle {
    var body: some Widget {
        WhipClaudeWidget()
        WhipCodexWidget()
    }
}
