import Foundation

struct MonitorSettings: Codable, Equatable {
    var claudeProjectsPath: String
    var projectPath: String
    var tokenLimit: Int
    var resetHour: Int
    var pricing: [String: ModelPrice]

    static let defaults = MonitorSettings(
        claudeProjectsPath: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/projects").path,
        projectPath: "",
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
