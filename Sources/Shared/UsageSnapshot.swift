import Foundation

struct UsageSnapshot: Codable, Equatable {
    var tokens: Int = 0
    var messages: Int = 0
    var estimatedCostUSD: Double = 0
    var resetAt: Date
    var tokenLimit: Int
    var provenance: Provenance = .localEstimate
    var loopEnabled: Bool = true
    var updatedAt: Date = .now
    var burnRateTokensPerHour: Double = 0
    /// Claude Code's statusline rate-limit percentage, when locally captured.
    var officialUsagePercentage: Double?
    var officialWeeklyUsagePercentage: Double?
    var officialWeeklyResetAt: Date?
    /// What `~/.claude/loop.md` currently tells Claude to do.
    var loopState: LoopState = .active
    /// Why it says that, in words — "5-hour quota at 91%, resting until 02:30".
    var loopStateReason: String = ""
    /// Whether the quota figures are a live measurement. Without this the UI
    /// showed a frozen percentage from hours ago as though it were current.
    var quotaAge: QuotaAge = .missing

    enum QuotaAge: Codable, Equatable {
        case live
        case stale(capturedAt: Date)
        case missing

        var isLive: Bool { self == .live }

        /// Short caption for the UI. Nil when the data is live and needs none.
        func caption(now: Date = .now) -> String? {
            switch self {
            case .live:
                nil
            case .stale(let capturedAt):
                "Last seen \(Self.elapsed(since: capturedAt, now: now)) ago — Claude Code is not running, so this is not current"
            case .missing:
                "No quota data yet — send one Claude message to populate it"
            }
        }

        private static func elapsed(since: Date, now: Date) -> String {
            let seconds = Int(max(0, now.timeIntervalSince(since)))
            if seconds < 3600 { return "\(max(1, seconds / 60))m" }
            let hours = seconds / 3600
            return hours < 48 ? "\(hours)h" : "\(hours / 24)d"
        }
    }

    enum Provenance: String, Codable { case official, localEstimate = "local_estimate", unknown }

    var usageFraction: Double {
        if let officialUsagePercentage { return min(max(officialUsagePercentage / 100, 0), 1) }
        guard tokenLimit > 0 else { return 0 }
        return min(Double(tokens) / Double(tokenLimit), 1)
    }

}

/// The two states `~/.claude/loop.md` can be in, plus the case where Whip has
/// been told to leave the file alone.
enum LoopState: String, Codable {
    case active = "ACTIVE"
    case resting = "RESTING"
    case unmanaged = "UNMANAGED"

    var displayName: String {
        switch self {
        case .active: "Working"
        case .resting: "Resting"
        case .unmanaged: "Not managed"
        }
    }

    var iconName: String {
        switch self {
        case .active: "bolt.fill"
        case .resting: "moon.zzz.fill"
        case .unmanaged: "questionmark.circle"
        }
    }
}

struct ModelPrice: Codable, Equatable {
    var inputPerMillion: Double
    var outputPerMillion: Double
    var cacheWritePerMillion: Double
    var cacheReadPerMillion: Double
}
