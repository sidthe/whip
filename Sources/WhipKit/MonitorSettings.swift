import Foundation

struct MonitorSettings: Codable, Equatable, Sendable {
    var claudeProjectsPath: String
    /// Whether Whip writes `~/.claude/loop.md`. Off leaves whatever is there
    /// untouched, for anyone who would rather manage it by hand.
    var managesLoopFile: Bool
    /// Reference figure for the local estimate when no official quota is
    /// available. Not a real quota — see `UsageSnapshot.provenance`.
    var tokenLimit: Int {
        get { storedTokenLimit }
        set { storedTokenLimit = newValue.clamped(to: Self.tokenLimitRange) }
    }
    /// Hour of the local day the estimate's window rolls over, 0...23.
    ///
    /// Clamped on every assignment, not just at decode. An out-of-range hour
    /// used to reach `Calendar.date(from:)!` and crash the app on every
    /// refresh, with no way to correct it from the UI.
    var resetHour: Int {
        get { storedResetHour }
        set { storedResetHour = newValue.clamped(to: Self.resetHourRange) }
    }

    private var storedTokenLimit: Int
    private var storedResetHour: Int
    var pricing: [String: ModelPrice]

    static let resetHourRange = 0...23
    static let tokenLimitRange = 1...100_000_000

    private enum CodingKeys: String, CodingKey {
        case claudeProjectsPath, managesLoopFile, tokenLimit, resetHour, pricing
    }

    init(
        claudeProjectsPath: String,
        managesLoopFile: Bool,
        tokenLimit: Int,
        resetHour: Int,
        pricing: [String: ModelPrice]
    ) {
        self.claudeProjectsPath = claudeProjectsPath
        self.managesLoopFile = managesLoopFile
        self.storedTokenLimit = tokenLimit.clamped(to: MonitorSettings.tokenLimitRange)
        self.storedResetHour = resetHour.clamped(to: MonitorSettings.resetHourRange)
        self.pricing = pricing
    }

    /// Every field falls back individually, and the numeric fields are clamped.
    ///
    /// Decoding used to be all-or-nothing: one renamed or missing key threw,
    /// `load()` swallowed it, and every setting silently reverted to its
    /// default. And an out-of-range `resetHour` from a hand-edited file used to
    /// reach `Calendar.date(from:)!` and crash the app on every refresh, with
    /// no way to fix it from the UI.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = MonitorSettings.defaults
        func value<T: Decodable>(_ key: CodingKeys, _ default: T) -> T {
            ((try? container.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? `default`
        }
        claudeProjectsPath = value(.claudeProjectsPath, fallback.claudeProjectsPath)
        storedTokenLimit = value(.tokenLimit, fallback.tokenLimit)
            .clamped(to: MonitorSettings.tokenLimitRange)
        storedResetHour = value(.resetHour, fallback.resetHour)
            .clamped(to: MonitorSettings.resetHourRange)
        pricing = value(.pricing, fallback.pricing)
        managesLoopFile = value(.managesLoopFile, true)
    }

    /// Explicit because `tokenLimit` and `resetHour` are computed accessors
    /// over clamped storage, so nothing can be synthesised.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(claudeProjectsPath, forKey: .claudeProjectsPath)
        try container.encode(managesLoopFile, forKey: .managesLoopFile)
        try container.encode(tokenLimit, forKey: .tokenLimit)
        try container.encode(resetHour, forKey: .resetHour)
        try container.encode(pricing, forKey: .pricing)
    }

    static let defaults = MonitorSettings(
        claudeProjectsPath: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/projects").path,
        managesLoopFile: true,
        tokenLimit: 88_000,
        resetHour: 3,
        // Deliberately local estimates. Keep pricing editable.
        pricing: [
            "claude-opus": ModelPrice(inputPerMillion: 15, outputPerMillion: 75,
                                      cacheWritePerMillion: 18.75, cacheReadPerMillion: 1.50),
            "claude-sonnet": ModelPrice(inputPerMillion: 3, outputPerMillion: 15,
                                        cacheWritePerMillion: 3.75, cacheReadPerMillion: 0.30),
            "claude-haiku": ModelPrice(inputPerMillion: 1, outputPerMillion: 5,
                                       cacheWritePerMillion: 1.25, cacheReadPerMillion: 0.10),
        ]
    )

    /// Matches a price key against a model id by word, not by substring.
    ///
    /// Claude Code has used at least two naming conventions —
    /// `claude-3-5-sonnet-20241022` and `claude-sonnet-4-5-20250929`. A plain
    /// `contains("claude-sonnet")` matches the second and silently misses the
    /// first, so whole model families were counted as costing nothing while
    /// their tokens still counted. Requiring every non-numeric word of the key
    /// to appear in the model handles both.
    ///
    /// The most specific key wins. Dictionary iteration order is unspecified,
    /// so an unordered `first(where:)` would apply a different price between
    /// launches once two keys overlap.
    func price(forModel model: String) -> ModelPrice? {
        let words = Set(model.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init))
        return pricing
            .compactMap { key, price -> (specificity: Int, price: ModelPrice)? in
                let keyWords = key.lowercased()
                    .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                    .map(String.init)
                guard !keyWords.isEmpty, keyWords.allSatisfy(words.contains) else { return nil }
                return (keyWords.joined().count, price)
            }
            .max { $0.specificity < $1.specificity }?
            .price
    }

    static func load(defaults store: UserDefaults = .standard) -> MonitorSettings {
        guard let data = store.data(forKey: Key.settings),
              var settings = try? JSONDecoder().decode(MonitorSettings.self, from: data)
        else { return .defaults }

        // Fold the original version-specific keys forward, without replacing a
        // price the user has since customised.
        for (legacy, current) in [("claude-sonnet-4", "claude-sonnet"), ("claude-opus-4", "claude-opus")] {
            if let price = settings.pricing.removeValue(forKey: legacy), settings.pricing[current] == nil {
                settings.pricing[current] = price
            }
        }
        return settings
    }

    func save(defaults store: UserDefaults = .standard) {
        store.set(try? JSONEncoder().encode(self), forKey: Key.settings)
    }

    /// Defaults keys in one place rather than as string literals across files.
    enum Key {
        static let settings = "monitorSettings"
        static let forcedRest = "forcedRest"
        static let hasPromptedForLoopFile = "hasPromptedForLoopFile"
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
