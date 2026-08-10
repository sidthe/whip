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
        /// Present but too old to be a live measurement.
        case stale(OfficialRateLimitState)
        /// Captured recently, but describing a window that has since ended —
        /// its reset instant is in the past. Claude Code can report a
        /// percentage alongside an already-elapsed reset, and passing that
        /// through means showing a figure for a window that no longer exists.
        case expired(OfficialRateLimitState)
        case missing

        /// Any reading, fresh or not — for display of "last seen" only.
        var state: OfficialRateLimitState? {
            switch self {
            case .fresh(let state), .stale(let state), .expired(let state): state
            case .missing: nil
            }
        }

        /// Only a live measurement. This is what the loop decision may use.
        var fresh: OfficialRateLimitState? {
            if case .fresh(let state) = self { return state }
            return nil
        }

        var age: UsageSnapshot.QuotaAge {
            switch self {
            case .fresh: .live
            case .stale(let state): .stale(capturedAt: state.capturedAt)
            case .expired: .expired
            case .missing: .missing
            }
        }
    }

    static func read(
        now: Date = .now,
        maximumAge: TimeInterval = maximumAge,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Reading {
        guard let state = parse(stateFileURL(home: home)) else { return .missing }
        guard now.timeIntervalSince(state.capturedAt) <= maximumAge else { return .stale(state) }
        // A fresh capture can still describe a finished window.
        guard state.fiveHourResetAt > now else { return .expired(state) }
        return .fresh(state)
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
