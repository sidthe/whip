import Foundation

/// Everything a refresh decides, with nothing UI-shaped in it.
///
/// This used to live inside `UsageStore`, an `@MainActor ObservableObject`
/// reaching into the real home directory through static functions — so none of
/// it could be tested. Here the clock, the home directory, the templates and
/// the transcript source are all injected, and the result is a value.
struct RefreshResult: Sendable, Equatable {
    var snapshot: UsageSnapshot
    /// Failing to maintain the loop file is a different problem from failing to
    /// read transcripts, and collapsing them hid the more important one.
    var loopFileError: String?
    var estimateError: String?
    var loopStateChanged: Bool

    /// Convenience for tests and callers checking only presence.
    var quotaFractionIsSet: Bool { snapshot.quotaFraction != nil }
}

/// Computes a refresh: read telemetry once, decide, write the loop file, and
/// fold in a transcript estimate.
struct UsageEngine: Sendable {
    struct Inputs: Sendable {
        var settings: MonitorSettings
        var forcedRest: Bool
        /// Nil skips the scan and reuses whatever the caller last had; the scan
        /// is the only expensive step and feeds nothing but the cost figure.
        var estimate: Result<ClaudeUsageRepository.Estimate, WhipError>?
        var previousLoopState: LoopState?

        init(
            settings: MonitorSettings,
            forcedRest: Bool,
            estimate: Result<ClaudeUsageRepository.Estimate, WhipError>?,
            previousLoopState: LoopState?
        ) {
            self.settings = settings
            self.forcedRest = forcedRest
            self.estimate = estimate
            self.previousLoopState = previousLoopState
        }
    }

    let home: URL
    let templates: LoopFileController.TemplateSource
    let now: @Sendable () -> Date

    init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        templates: LoopFileController.TemplateSource = .appBundle,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.home = home
        self.templates = templates
        self.now = now
    }

    func refresh(_ inputs: Inputs) -> RefreshResult {
        let instant = now()

        // Read once. Reading again for the display let the popover show a
        // percentage from a different capture than the one the loop acted on.
        let reading = OfficialRateLimitState.read(now: instant, home: home)
        let official = reading.fresh
        let decision = LoopFileController.decide(
            forcedRest: inputs.forcedRest,
            official: official,
            noPlanQuota: reading.age.hasNoPlanQuota,
            now: instant
        )

        var loopFileError: String?
        if inputs.settings.managesLoopFile {
            do {
                try LoopFileController.write(
                    decision,
                    resumeAt: official?.fiveHourResetAt,
                    to: LoopFileController.loopFileURL(home: home),
                    templates: templates
                )
            } catch {
                loopFileError = Self.describe(error)
            }
        }

        // Only the real reset instant. Falling back to a locally computed
        // window made the displayed reset jump between two unrelated times.
        // Claude Code keeps reporting the previous window's reset for a while
        // after a rollover, so a reset already in the past is not shown as one.
        let reset = official?.fiveHourResetAt
        var snapshot = UsageSnapshot(resetAt: reset.flatMap { $0 > instant ? $0 : nil })
        snapshot.quotaAge = reading.age
        snapshot.provenance = switch reading {
        case .fresh: .official
        case .noQuota: .noQuota
        case .stale, .missing: .localEstimate
        }
        snapshot.loopEnabled = !inputs.forcedRest
        snapshot.updatedAt = instant
        snapshot.officialUsagePercentage = official?.fiveHourPercentage
        snapshot.officialWeeklyUsagePercentage = official?.sevenDayPercentage
        snapshot.officialWeeklyResetAt = official?.sevenDayResetAt
        snapshot.loopState = inputs.settings.managesLoopFile ? decision.state : .unmanaged
        snapshot.loopStateReason = inputs.settings.managesLoopFile
            ? decision.reason
            : "Whip is not managing ~/.claude/loop.md"

        var estimateError: String?
        switch inputs.estimate {
        case .success(let values):
            snapshot.tokens = values.tokens
            snapshot.messages = values.messages
            snapshot.estimatedCostUSD = values.costUSD
            snapshot.burnRateTokensPerHour = values.burnRateTokensPerHour
            snapshot.unpricedTokens = values.unpricedTokens
        case .failure(let error):
            estimateError = Self.describe(error)
        case nil:
            break
        }

        return RefreshResult(
            snapshot: snapshot,
            loopFileError: loopFileError,
            estimateError: estimateError,
            loopStateChanged: inputs.previousLoopState != snapshot.loopState
        )
    }

    static func describe(_ error: Error) -> String {
        guard let whipError = error as? WhipError else { return error.localizedDescription }
        return [whipError.errorDescription, whipError.recoverySuggestion]
            .compactMap { $0 }.joined(separator: " ")
    }
}
