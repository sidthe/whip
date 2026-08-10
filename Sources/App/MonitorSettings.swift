import Foundation

struct MonitorSettings: Codable, Equatable {
    var claudeProjectsPath: String
    /// Whether Whip writes `~/.claude/loop.md`. Off leaves whatever is there
    /// untouched, for anyone who would rather manage it by hand.
    var managesLoopFile: Bool
    var tokenLimit: Int
    var resetHour: Int
    var pricing: [String: ModelPrice]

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
        self.tokenLimit = tokenLimit
        self.resetHour = resetHour
        self.pricing = pricing
    }

    /// Every field falls back individually.
    ///
    /// Decoding used to be all-or-nothing: one renamed or missing key threw,
    /// `load()` swallowed it, and *every* setting silently reverted to its
    /// default — which is how a configured transcripts path disappears across
    /// an upgrade. A schema change must cost at most the fields it touched.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = MonitorSettings.defaults
        claudeProjectsPath = (try? container.decodeIfPresent(String.self, forKey: .claudeProjectsPath))
            .flatMap { $0 } ?? fallback.claudeProjectsPath
        tokenLimit = (try? container.decodeIfPresent(Int.self, forKey: .tokenLimit))
            .flatMap { $0 } ?? fallback.tokenLimit
        resetHour = (try? container.decodeIfPresent(Int.self, forKey: .resetHour))
            .flatMap { $0 } ?? fallback.resetHour
        pricing = (try? container.decodeIfPresent([String: ModelPrice].self, forKey: .pricing))
            .flatMap { $0 } ?? fallback.pricing
        // Earlier versions stored projectPath / projectPaths for the per-project
        // harness. Both are obsolete and are ignored rather than migrated.
        managesLoopFile = (try? container.decodeIfPresent(Bool.self, forKey: .managesLoopFile))
            .flatMap { $0 } ?? true
    }

    static let defaults = MonitorSettings(
        claudeProjectsPath: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/projects").path,
        managesLoopFile: true,
        tokenLimit: 88_000,
        resetHour: 3,
        // These are deliberately only estimates. Keep pricing configurable locally.
        pricing: [
            // Prefix matches support versioned Claude Code model names, e.g. claude-sonnet-5.
            "claude-sonnet": ModelPrice(inputPerMillion: 3, outputPerMillion: 15, cacheWritePerMillion: 3.75, cacheReadPerMillion: 0.30),
            "claude-opus": ModelPrice(inputPerMillion: 15, outputPerMillion: 75, cacheWritePerMillion: 18.75, cacheReadPerMillion: 1.50),
            "claude-haiku": ModelPrice(inputPerMillion: 1, outputPerMillion: 5, cacheWritePerMillion: 1.25, cacheReadPerMillion: 0.10)
        ]
    )

    static func load() -> MonitorSettings {
        guard let data = UserDefaults.standard.data(forKey: "monitorSettings"),
              var settings = try? JSONDecoder().decode(MonitorSettings.self, from: data)
        else { return .defaults }
        // Migrate the initial version-specific keys without replacing user-entered prices.
        if let price = settings.pricing.removeValue(forKey: "claude-sonnet-4") {
            settings.pricing["claude-sonnet"] = price
        }
        if let price = settings.pricing.removeValue(forKey: "claude-opus-4") {
            settings.pricing["claude-opus"] = price
        }
        return settings
    }

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: "monitorSettings")
    }
}
