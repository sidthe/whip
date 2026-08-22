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
    /// Present only when the opt-in Codex preview is enabled. Optional keeps
    /// widget snapshots written by older builds decodable.
    var codex: CodexUsageSnapshot?

    enum Provenance: String, Codable, Sendable {
        case official, localEstimate = "local_estimate", noQuota = "no_quota", unknown
    }

    /// True when Claude Code reported, from a live session, that there are no
    /// quota windows at all — the account is billed through the Anthropic API.
    var hasNoPlanQuota: Bool { quotaAge.hasNoPlanQuota }

    /// The staleness warning, or nil when showing it would only alarm.
    ///
    /// The warning exists so a displayed percentage cannot be mistaken for a
    /// current one. While resting there is no percentage on screen, and the loop
    /// reason already dates the reading being held — "was at 100% 20m ago,
    /// resting until 19:49". Adding "so this is not current" beside that reads
    /// as the app doubting its own decision.
    func stalenessWarning(now: Date = .now) -> String? {
        loopState == .resting ? nil : quotaAge.caption(now: now)
    }

    /// One wording, shared by the popover, Settings and the widget, so the four
    /// surfaces cannot drift into telling three different stories.
    static let noPlanQuotaHeadline = "No plan quota"
    /// Says what is true, and stops. The line beneath it in the popover is the
    /// loop reason, which already states that work continues; saying so twice
    /// reads as an app arguing with itself.
    static let noPlanQuotaExplanation = """
        This session is billed through the Anthropic API, which has no 5-hour \
        or weekly window to track.
        """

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

    /// 0...1 of the week consumed, or nil when Claude Code reported none.
    ///
    /// Same rule as `quotaFraction`: never derived from anything but the weekly
    /// figure itself, and gated by the engine on the weekly window still being
    /// the current one.
    var weeklyFraction: Double? {
        guard let officialWeeklyUsagePercentage else { return nil }
        return min(max(officialWeeklyUsagePercentage / 100, 0), 1)
    }

    /// What the menu bar shows beside the mark.
    ///
    /// Usage while there is budget to spend. A time appears only once the
    /// budget is exhausted and the loop is paused, where the percentage is
    /// pinned at 100 and the reset time is the only actionable number. A time
    /// is never shown in place of a usage figure otherwise.
    func menuBarText(now: Date = .now) -> String {
        if loopState == .resting, let resetAt, resetAt > now {
            return resetAt.formatted(date: .omitted, time: .shortened)
        }
        // There is no percentage here and never will be, so the mark stands
        // alone. An em dash would read as a reading that failed to arrive.
        if hasNoPlanQuota { return "" }
        guard let quotaFraction else { return "—" }
        return "\(Int((quotaFraction * 100).rounded()))%"
    }

    /// Short form of the weekly reset instant, or nil when there is no weekly
    /// window to reset.
    ///
    /// Carries its weekday unless it falls today. The 5-hour reset can be shown
    /// as a bare "13:11" because it is always within five hours; the weekly one
    /// is usually days out, where the same bare time reads as this afternoon and
    /// makes a week that is nearly gone look like it refills after lunch.
    ///
    /// Abbreviated rather than Settings' full "Aug 13, 2026 at 13:11": a weekly
    /// window is at most seven days ahead, so the weekday names it without
    /// ambiguity and fits a popover row and a small widget.
    func weeklyResetText(now: Date = .now) -> String? {
        guard let officialWeeklyResetAt else { return nil }
        let time = officialWeeklyResetAt.formatted(date: .omitted, time: .shortened)
        guard !Calendar.current.isDate(officialWeeklyResetAt, inSameDayAs: now) else { return time }
        return "\(officialWeeklyResetAt.formatted(.dateTime.weekday(.abbreviated))) \(time)"
    }

    enum QuotaAge: Codable, Equatable, Sendable {
        case live
        /// A live session with no quota windows to read — API billing.
        case noQuota
        /// The reading is current, but the window it describes has finished.
        /// Claude Code keeps reporting a spent window for a while after the
        /// rollover, and freshness cannot catch that: the capture really is
        /// seconds old, it is the subject that is out of date.
        case rolledOver
        case stale(capturedAt: Date)
        case missing

        var isLive: Bool { self == .live }

        /// True when there are no windows to show, so the surfaces drop the
        /// quota rows entirely instead of rendering them empty.
        var hasNoPlanQuota: Bool { self == .noQuota }

        /// Waiting on Claude Code rather than on the user. Rendered as a plain
        /// note, never in the warning colour.
        var note: String? {
            switch self {
            case .noQuota: UsageSnapshot.noPlanQuotaExplanation
            case .rolledOver:
                "The 5-hour window has rolled over — waiting for Claude Code's first reading of the new one."
            case .live, .stale, .missing: nil
            }
        }

        /// Short caption for the UI, in the app's warning colour. Nil when
        /// there is nothing wrong to report — which includes `.noQuota`: not
        /// having a plan is a fact about the account, not a fault to fix, and
        /// dressing it as one is the defect this case exists to end.
        func caption(now: Date = .now) -> String? {
            switch self {
            case .live, .noQuota, .rolledOver:
                nil
            case .stale(let capturedAt):
                "Last seen \(Self.elapsed(since: capturedAt, now: now)) ago — Claude Code is not running, so this is not current"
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
