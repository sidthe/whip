import Foundation

/// What the menu bar, the popover and the widget all render.
///
/// `Sendable` because it crosses the actor boundary between the scanning layer
/// and the main actor on every refresh.
struct UsageSnapshot: Codable, Equatable, Sendable {
    var tokens: Int = 0
    var messages: Int = 0
    var estimatedCostUSD: Double = 0
    /// When the 5-hour window refills. Nil when there is no live reading —
    /// never a locally invented time. Falling back to a local daily window made
    /// the displayed reset jump between the real one and an unrelated hour.
    var resetAt: Date?

    var provenance: Provenance = .localEstimate
    /// False only when the user has forced resting from the menu bar. This is
    /// the switch position, not the loop state — read `loopState` for that.
    var loopEnabled: Bool = true
    var updatedAt: Date = .now
    var burnRateTokensPerHour: Double = 0
    /// Claude Code's own figures, present only when the reading is live.
    var officialUsagePercentage: Double?
    var officialWeeklyUsagePercentage: Double?
    var officialWeeklyResetAt: Date?
    /// What `~/.claude/loop.md` currently tells Claude to do.
    var loopState: LoopState = .active
    /// Why it says that — "5-hour quota at 91%, resting until 02:30".
    var loopStateReason: String = ""
    /// Whether the quota figures are a live measurement. Without this the UI
    /// showed a frozen percentage from hours ago as though it were current.
    var quotaAge: QuotaAge = .missing
    /// Transcript rows whose model matched no entry in the price table. Their
    /// tokens are counted but contribute nothing to the cost, so the two
    /// figures disagree unless this is surfaced.
    var unpricedTokens: Int = 0

    enum Provenance: String, Codable, Sendable {
        case official, localEstimate = "local_estimate", unknown
    }

    /// Tokens remaining, 0...1, or nil when there is no live quota reading.
    ///
    /// Remaining rather than used: the question the app answers is "how much
    /// have I got left", and a ring that empties as you spend reads the same
    /// way a fuel gauge does.
    var quotaRemainingFraction: Double? {
        quotaFraction.map { 1 - $0 }
    }

    /// 0...1 of the window consumed, or nil when there is no live reading.
    ///
    /// Deliberately NOT backed by the local estimate. The estimate counts every
    /// token in the window against an arbitrary reference figure, so a normal
    /// day reaches several hundred times that reference and clamps to 1.0.
    /// Substituting it whenever the official reading went stale made the
    /// display flap between the real percentage and a hard 100% — the same
    /// number, meaning something completely different, with nothing on screen
    /// to distinguish them.
    var quotaFraction: Double? {
        guard let officialUsagePercentage else { return nil }
        return min(max(officialUsagePercentage / 100, 0), 1)
    }

    /// What the menu bar shows beside the mark.
    ///
    /// Tokens left while there is anything left to spend. A time appears only
    /// once the budget is exhausted and the loop is paused — at that point the
    /// percentage is 0 and tells you nothing you can act on, whereas the reset
    /// time does. A time is never shown as though it were a usage figure.
    func menuBarText(now: Date = .now) -> String {
        if loopState == .resting, let resetAt, resetAt > now {
            return resetAt.formatted(date: .omitted, time: .shortened)
        }
        guard let remaining = quotaRemainingFraction else { return "—" }
        return "\(Int((remaining * 100).rounded()))% left"
    }

    enum QuotaAge: Codable, Equatable, Sendable {
        case live
        case stale(capturedAt: Date)
        /// Recently captured, but for a window that has already reset.
        case expired
        case missing

        var isLive: Bool { self == .live }

        /// Short caption for the UI. Nil when the data is live and needs none.
        func caption(now: Date = .now) -> String? {
            switch self {
            case .live:
                nil
            case .stale(let capturedAt):
                "Last seen \(Self.elapsed(since: capturedAt, now: now)) ago — Claude Code is not running, so this is not current"
            case .expired:
                "The window this measured has already reset — waiting for Claude Code to report the new one"
            case .missing:
                "No quota data yet — send one Claude message to populate it"
            }
        }

        static func elapsed(since: Date, now: Date) -> String {
            let seconds = Int(max(0, now.timeIntervalSince(since)))
            if seconds < 60 { return "\(seconds)s" }
            if seconds < 3600 { return "\(seconds / 60)m" }
            let hours = seconds / 3600
            if hours < 24 { return "\(hours)h" }
            // Round rather than truncate, so 47h reads as "2d" and not "1d".
            return "\((hours + 12) / 24)d"
        }
    }
}

/// The two states `~/.claude/loop.md` can be in, plus the case where Whip has
/// been told to leave the file alone.
enum LoopState: String, Codable, Sendable {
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

struct ModelPrice: Codable, Equatable, Sendable {
    var inputPerMillion: Double
    var outputPerMillion: Double
    var cacheWritePerMillion: Double
    var cacheReadPerMillion: Double
}
