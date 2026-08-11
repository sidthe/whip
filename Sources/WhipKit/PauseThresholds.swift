import Foundation

/// The two percentages at which Whip rests the loop.
///
/// A value type rather than two loose `Double` parameters: at a call site the
/// two are indistinguishable, and swapping them is not a crash — it is a loop
/// that rests at the wrong time and looks entirely plausible while doing it.
///
/// Percentages (85), not fractions (0.85), matching what Claude Code reports in
/// `OfficialRateLimitState` and what the decision compares against. The views
/// divide by 100 at the point of use.
struct PauseThresholds: Codable, Equatable, Sendable {
    /// Whip's original hard-coded pair, now the starting point rather than the
    /// only option.
    static let defaults = PauseThresholds(fiveHour: 85, weekly: 95)

    /// Below 10 the loop is effectively off, and the menu-bar switch already
    /// expresses "off" properly — with a state the UI can show and undo. 100 is
    /// allowed and means "rest only once the window is genuinely spent", which
    /// is why the decision compares with `>=` rather than `>`.
    static let range: ClosedRange<Double> = 10...100

    var fiveHour: Double
    var weekly: Double

    /// Clamps on the way in, so no construction path — including `Codable`
    /// decode, which routes through here — can produce an out-of-range value.
    ///
    /// This matters because the settings blob is JSON in `UserDefaults` and is
    /// hand-editable: a stored `0` would mean "rest always", which is an app
    /// that never works again with nothing on screen to say why.
    init(fiveHour: Double, weekly: Double) {
        self.fiveHour = Self.clamp(fiveHour, fallback: 85)
        self.weekly = Self.clamp(weekly, fallback: 95)
    }

    /// The two thresholds are independent. A weekly threshold below the 5-hour
    /// one is coherent — the week is the scarcer resource — so nothing here
    /// orders or couples them.
    private static func clamp(_ value: Double, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(max(value, range.lowerBound), range.upperBound)
    }

    /// Each field falls back on its own, matching `MonitorSettings` — one
    /// missing key must not revert the other threshold too.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            fiveHour: ((try? container.decodeIfPresent(Double.self, forKey: .fiveHour)) ?? nil)
                ?? Self.defaults.fiveHour,
            weekly: ((try? container.decodeIfPresent(Double.self, forKey: .weekly)) ?? nil)
                ?? Self.defaults.weekly
        )
    }

    /// How the rule reads in `~/.claude/loop.md` and in Settings.
    ///
    /// One sentence, one place: the file and the settings footer stating the
    /// same rule in two different ways is how they come to disagree.
    var ruleSentence: String {
        "Whip rests the loop at \(Int(fiveHour))% of the 5-hour window "
            + "or \(Int(weekly))% of the week."
    }
}
