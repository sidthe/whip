import Foundation

/// Claude Code's own rate-limit figures, captured locally by the statusline
/// bridge.
///
/// The bridge only runs while a Claude session is alive, so the file freezes
/// the moment you stop working and its numbers go stale silently. Anything
/// reading it must therefore treat age as part of the data: a percentage with
/// no timestamp attached is not a measurement, it is a memory.
struct OfficialRateLimitState {
    let fiveHourPercentage: Double
    let fiveHourResetAt: Date
    let sevenDayPercentage: Double?
    let sevenDayResetAt: Date?
    let capturedAt: Date

    /// The bridge rewrites every ~15 seconds while a session runs, so anything
    /// older than this means nothing is running and the numbers are history.
    static let maximumAge: TimeInterval = 900

    /// Both filenames are read and the **freshest** wins.
    ///
    /// Preferring by name order instead would let a single stale
    /// `whip-rate-limits.json` shadow a legacy file that the installed
    /// statusline is still actively updating — the app would then report a
    /// frozen number indefinitely.
    private static let stateFilenames = [
        "whip-rate-limits.json",
        "claude-loop-monitor-rate-limits.json",
    ]

    enum Reading {
        case fresh(OfficialRateLimitState)
        /// Present but too old to be a live measurement.
        case stale(OfficialRateLimitState)
        case missing

        var state: OfficialRateLimitState? {
            switch self {
            case .fresh(let state), .stale(let state): state
            case .missing: nil
            }
        }
    }

    static func read(
        now: Date = .now,
        maximumAge: TimeInterval = maximumAge,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Reading {
        let newest = stateFilenames
            .map { home.appendingPathComponent(".claude/\($0)") }
            .compactMap(parse)
            .max { $0.capturedAt < $1.capturedAt }

        guard let newest else { return .missing }
        return now.timeIntervalSince(newest.capturedAt) <= maximumAge
            ? .fresh(newest)
            : .stale(newest)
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

    private static func parse(_ url: URL) -> OfficialRateLimitState? {
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let percentage = number(object["five_hour_used_percentage"]),
              let reset = number(object["five_hour_resets_at"])
        else { return nil }

        // A file without captured_at cannot be aged, so treat it as ancient
        // rather than as current — failing towards "unknown" is the safe way
        // round, because unknown falls back to the local estimate instead of
        // asserting a stale percentage as fact.
        let captured = number(object["captured_at"]) ?? 0

        return OfficialRateLimitState(
            fiveHourPercentage: percentage,
            fiveHourResetAt: Date(timeIntervalSince1970: reset),
            sevenDayPercentage: number(object["seven_day_used_percentage"]),
            sevenDayResetAt: number(object["seven_day_resets_at"]).map(Date.init(timeIntervalSince1970:)),
            capturedAt: Date(timeIntervalSince1970: captured)
        )
    }

    private static func number(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue
    }
}
