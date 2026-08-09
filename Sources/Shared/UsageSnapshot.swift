import Foundation

struct UsageSnapshot: Codable, Equatable {
    var tokens: Int = 0
    var messages: Int = 0
    var estimatedCostUSD: Double = 0
    var resetAt: Date
    var tokenLimit: Int
    var provenance: Provenance = .localEstimate
    var loopEnabled: Bool = true
    var updatedAt: Date = .now
    var burnRateTokensPerHour: Double = 0
    /// Claude Code's statusline rate-limit percentage, when locally captured.
    var officialUsagePercentage: Double?
    var officialWeeklyUsagePercentage: Double?
    var officialWeeklyResetAt: Date?
    var queueStatus: QueueStatus = .notConfigured
    var queueUpdatedAt: Date?

    enum Provenance: String, Codable { case official, localEstimate = "local_estimate", unknown }

    var usageFraction: Double {
        if let officialUsagePercentage { return min(max(officialUsagePercentage / 100, 0), 1) }
        guard tokenLimit > 0 else { return 0 }
        return min(Double(tokens) / Double(tokenLimit), 1)
    }

}

enum QueueStatus: String, Codable {
    case rateLimited = "RATE_LIMITED"
    case localWorkPending = "LOCAL_WORK_PENDING"
    case githubIssueAvailable = "GITHUB_ISSUE_AVAILABLE"
    case idle = "IDLE"
    case backoff = "BACKOFF"
    case notConfigured = "NOT_CONFIGURED"

    var displayName: String {
        switch self {
        case .rateLimited: "Rate limited"
        case .localWorkPending: "Local work pending"
        case .githubIssueAvailable: "GitHub issue available"
        case .idle: "Idle"
        case .backoff: "Backoff active"
        case .notConfigured: "Not configured"
        }
    }
}

struct ModelPrice: Codable, Equatable {
    var inputPerMillion: Double
    var outputPerMillion: Double
    var cacheWritePerMillion: Double
    var cacheReadPerMillion: Double
}
