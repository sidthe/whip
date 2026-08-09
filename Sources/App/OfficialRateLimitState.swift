import Foundation

struct OfficialRateLimitState {
    let fiveHourPercentage: Double
    let fiveHourResetAt: Date
    let sevenDayPercentage: Double?
    let sevenDayResetAt: Date?

    /// The statusline bridge writes `whip-rate-limits.json`. The older
    /// `claude-loop-monitor-rate-limits.json` is still read as a fallback, so an
    /// install carrying the pre-rename script keeps reporting instead of
    /// silently dropping to the local estimate. Remove once no installs remain.
    private static let stateFilenames = [
        "whip-rate-limits.json",
        "claude-loop-monitor-rate-limits.json",
    ]

    static func load() -> OfficialRateLimitState? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let data = stateFilenames.lazy
            .map { home.appendingPathComponent(".claude/\($0)") }
            .compactMap { try? Data(contentsOf: $0) }
            .first

        guard let data,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let percentage = number(object["five_hour_used_percentage"]),
              let reset = number(object["five_hour_resets_at"])
        else { return nil }
        return OfficialRateLimitState(
            fiveHourPercentage: percentage,
            fiveHourResetAt: Date(timeIntervalSince1970: reset),
            sevenDayPercentage: number(object["seven_day_used_percentage"]),
            sevenDayResetAt: number(object["seven_day_resets_at"]).map(Date.init(timeIntervalSince1970:))
        )
    }

    private static func number(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue
    }
}
