import Foundation

/// Claude Code's own rate-limit figures, captured locally by the statusline
/// bridge.
///
/// The bridge only runs while a Claude session is alive, so the file freezes
/// the moment you stop working and its numbers go stale silently. Anything
/// reading it must therefore treat age as part of the data: a percentage with
/// no timestamp attached is not a measurement, it is a memory.
struct OfficialRateLimitState: Sendable, Equatable {
    let fiveHourPercentage: Double
    let fiveHourResetAt: Date
    let sevenDayPercentage: Double?
    let sevenDayResetAt: Date?
    let capturedAt: Date

    /// The bridge rewrites every ~15 seconds while a session runs, so anything
    /// older than this means nothing is running and the numbers are history.
    static let maximumAge: TimeInterval = 900

    static let stateFilename = "whip-rate-limits.json"

    static func stateFileURL(
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        home.appendingPathComponent(".claude/\(stateFilename)")
    }

    enum Reading: Sendable, Equatable {
        case fresh(OfficialRateLimitState)
        /// A live session that has no quota windows at all, because it is billed
        /// through the Anthropic API rather than a Claude plan. Distinct from
        /// `.missing`: there is nothing to wait for here, and nothing wrong.
        case noQuota(capturedAt: Date)
        /// Present but too old to be a live measurement.
        case stale(OfficialRateLimitState)
        case missing

        /// Any reading, fresh or not — for display of "last seen" only.
        var state: OfficialRateLimitState? {
            switch self {
            case .fresh(let state), .stale(let state): state
            case .noQuota, .missing: nil
            }
        }

        /// Only a live measurement. This is what the loop decision may use.
        var fresh: OfficialRateLimitState? {
            if case .fresh(let state) = self { return state }
            return nil
        }

        /// Takes a clock, because "rolled over" is a fact about the reading
        /// relative to now rather than a property of the file: a reading can be
        /// seconds old and still describe a window that has finished.
        func age(now: Date) -> UsageSnapshot.QuotaAge {
            switch self {
            case .fresh(let state): state.fiveHourResetAt > now ? .live : .rolledOver
            case .noQuota: .noQuota
            case .stale(let state): .stale(capturedAt: state.capturedAt)
            case .missing: .missing
            }
        }
    }

    static func read(
        now: Date = .now,
        maximumAge: TimeInterval = maximumAge,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Reading {
        guard let record = parse(stateFileURL(home: home)) else { return .missing }
        switch record {
        // "This session has no plan quota" is a fact about a session that was
        // running when it was written. An hour later it says nothing about now,
        // so it expires into ignorance rather than persisting as a claim.
        case .noQuota(let capturedAt):
            return now.timeIntervalSince(capturedAt) <= maximumAge
                ? .noQuota(capturedAt: capturedAt)
                : .missing
        // Only the capture's age decides whether a reading is live. An elapsed
        // reset instant makes the RESET TIME untrustworthy, not the percentage:
        // Claude Code keeps reporting the previous window's reset for a while
        // after a rollover, and blanking the whole display through that lag
        // left the app useless for over an hour.
        case .subscription(let state):
            return now.timeIntervalSince(state.capturedAt) <= maximumAge
                ? .fresh(state)
                : .stale(state)
        }
    }

    /// Only a live measurement. Stale data is deliberately indistinguishable
    /// from no data here, so no caller can mistake history for the present.
    static func load(
        now: Date = .now,
        maximumAge: TimeInterval = maximumAge,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> OfficialRateLimitState? {
        if case .fresh(let state) = read(now: now, maximumAge: maximumAge, home: home) {
            return state
        }
        return nil
    }

    /// What the state file can hold. The bridge writes the second shape when a
    /// session turns out to have no quota windows to report.
    private enum Record {
        case subscription(OfficialRateLimitState)
        case noQuota(capturedAt: Date)
    }

    private static func parse(_ url: URL) -> Record? {
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }

        // A file without captured_at cannot be aged, so treat it as ancient
        // rather than as current — failing towards "unknown" is the safe way
        // round, because unknown falls back to the local estimate instead of
        // asserting a stale percentage as fact.
        let captured = number(object["captured_at"]) ?? 0

        // Absent means subscription: every file written before this field
        // existed holds a subscription reading, and must keep behaving as one.
        if object["quota_source"] as? String == "none" {
            return .noQuota(capturedAt: Date(timeIntervalSince1970: captured))
        }

        guard let percentage = number(object["five_hour_used_percentage"]),
              let reset = number(object["five_hour_resets_at"])
        else { return nil }

        return .subscription(OfficialRateLimitState(
            fiveHourPercentage: percentage,
            fiveHourResetAt: Date(timeIntervalSince1970: reset),
            sevenDayPercentage: number(object["seven_day_used_percentage"]),
            sevenDayResetAt: number(object["seven_day_resets_at"]).map(Date.init(timeIntervalSince1970:)),
            capturedAt: Date(timeIntervalSince1970: captured)
        ))
    }

    private static func number(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue
    }
}
