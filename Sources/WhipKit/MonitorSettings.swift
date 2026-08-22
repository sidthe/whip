import Foundation

struct MonitorSettings: Codable, Equatable, Sendable {
    var claudeProjectsPath: String
    /// Whether Whip writes `~/.claude/loop.md`. Off leaves whatever is there
    /// untouched, for anyone who would rather manage it by hand.
    var managesLoopFile: Bool
    /// The percentages at which the loop rests. User-set; `PauseThresholds`
    /// owns the valid range.
    var pauseThresholds: PauseThresholds
    /// Claude remains enabled for existing installs. Turning it off stops
    /// transcript estimation and removes Claude from the menu-bar surfaces.
    var claudeEnabled: Bool
    /// Preview support is opt-in so upgrading Whip cannot start a Codex
    /// subprocess or create a Codex gate file unexpectedly.
    var codexEnabled: Bool
    var codexPauseThresholds: PauseThresholds
    var pricing: [String: ModelPrice]

    private enum CodingKeys: String, CodingKey {
        case claudeProjectsPath, managesLoopFile, pauseThresholds, claudeEnabled
        case codexEnabled, codexPauseThresholds, pricing
    }

    /// `pauseThresholds` is defaulted so the existing construction sites — all
    /// of them in tests — keep compiling and keep meaning what they meant.
    init(
        claudeProjectsPath: String,
        managesLoopFile: Bool,
        pauseThresholds: PauseThresholds = .defaults,
        claudeEnabled: Bool = true,
        codexEnabled: Bool = false,
        codexPauseThresholds: PauseThresholds = .defaults,
        pricing: [String: ModelPrice]
    ) {
        self.claudeProjectsPath = claudeProjectsPath
        self.managesLoopFile = managesLoopFile
        self.pauseThresholds = pauseThresholds
        self.claudeEnabled = claudeEnabled
        self.codexEnabled = codexEnabled
        self.codexPauseThresholds = codexPauseThresholds
        self.pricing = pricing
    }

    /// Every field falls back individually.
    ///
    /// Decoding used to be all-or-nothing: one renamed or missing key threw,
    /// `load()` swallowed it, and every setting silently reverted to its
    /// default.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = MonitorSettings.defaults
        func value<T: Decodable>(_ key: CodingKeys, _ default: T) -> T {
            ((try? container.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? `default`
        }
        claudeProjectsPath = value(.claudeProjectsPath, fallback.claudeProjectsPath)
        pricing = value(.pricing, fallback.pricing)
        managesLoopFile = value(.managesLoopFile, true)
        pauseThresholds = value(.pauseThresholds, fallback.pauseThresholds)
        claudeEnabled = value(.claudeEnabled, true)
        codexEnabled = value(.codexEnabled, false)
        codexPauseThresholds = value(.codexPauseThresholds, fallback.codexPauseThresholds)
    }

    /// Explicit because `init(from:)` is custom.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(claudeProjectsPath, forKey: .claudeProjectsPath)
        try container.encode(managesLoopFile, forKey: .managesLoopFile)
        try container.encode(pauseThresholds, forKey: .pauseThresholds)
        try container.encode(claudeEnabled, forKey: .claudeEnabled)
        try container.encode(codexEnabled, forKey: .codexEnabled)
        try container.encode(codexPauseThresholds, forKey: .codexPauseThresholds)
        try container.encode(pricing, forKey: .pricing)
    }

    static let defaults = MonitorSettings(
        claudeProjectsPath: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/projects").path,
        managesLoopFile: true,
        pauseThresholds: .defaults,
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
              let settings = try? JSONDecoder().decode(MonitorSettings.self, from: data)
        else { return .defaults }
        return settings
    }

    func save(defaults store: UserDefaults = .standard) {
        store.set(try? JSONEncoder().encode(self), forKey: Key.settings)
    }

    /// Defaults keys in one place rather than as string literals across files.
    enum Key {
        static let settings = "monitorSettings"
        static let forcedRest = "forcedRest"
        static let codexForcedRest = "codexForcedRest"
        static let hasPromptedForLoopFile = "hasPromptedForLoopFile"
    }
}
