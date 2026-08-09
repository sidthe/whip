import Foundation

struct MonitorSettings: Codable, Equatable {
    var claudeProjectsPath: String
    /// Every project Whip guards. The 5-hour window is one global budget, so
    /// guarding a single "current" project would leave the others unwatched
    /// while still reporting the same percentage.
    var projectPaths: [String]
    var tokenLimit: Int
    var resetHour: Int
    var pricing: [String: ModelPrice]

    private enum CodingKeys: String, CodingKey {
        case claudeProjectsPath, projectPaths, tokenLimit, resetHour, pricing
        case projectPath // pre-multi-project installs
    }

    init(
        claudeProjectsPath: String,
        projectPaths: [String],
        tokenLimit: Int,
        resetHour: Int,
        pricing: [String: ModelPrice]
    ) {
        self.claudeProjectsPath = claudeProjectsPath
        self.projectPaths = projectPaths
        self.tokenLimit = tokenLimit
        self.resetHour = resetHour
        self.pricing = pricing
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        claudeProjectsPath = try container.decode(String.self, forKey: .claudeProjectsPath)
        tokenLimit = try container.decode(Int.self, forKey: .tokenLimit)
        resetHour = try container.decode(Int.self, forKey: .resetHour)
        pricing = try container.decode([String: ModelPrice].self, forKey: .pricing)

        // Migrate the single-project key. Decoding must not lose the project a
        // user already configured, or the breaker silently stops guarding it.
        if let paths = try container.decodeIfPresent([String].self, forKey: .projectPaths) {
            projectPaths = MonitorSettings.normalize(paths)
        } else if let legacy = try container.decodeIfPresent(String.self, forKey: .projectPath) {
            projectPaths = MonitorSettings.normalize([legacy])
        } else {
            projectPaths = []
        }
    }

    /// Written explicitly because `projectPath` is a decode-only compatibility
    /// key with no stored property. Encoding omits it, so the first save after
    /// an upgrade migrates the stored settings forward for good.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(claudeProjectsPath, forKey: .claudeProjectsPath)
        try container.encode(projectPaths, forKey: .projectPaths)
        try container.encode(tokenLimit, forKey: .tokenLimit)
        try container.encode(resetHour, forKey: .resetHour)
        try container.encode(pricing, forKey: .pricing)
    }

    /// Drop blanks and duplicates while preserving the order the user added them.
    static func normalize(_ paths: [String]) -> [String] {
        var seen = Set<String>()
        return paths
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    static let defaults = MonitorSettings(
        claudeProjectsPath: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/projects").path,
        projectPaths: [],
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
        var normalized = self
        normalized.projectPaths = MonitorSettings.normalize(projectPaths)
        UserDefaults.standard.set(try? JSONEncoder().encode(normalized), forKey: "monitorSettings")
    }
}
