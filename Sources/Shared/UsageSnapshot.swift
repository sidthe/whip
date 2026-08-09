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
    /// The most urgent status across all projects. Kept as a flat field so an
    /// older widget build still decodes a snapshot written by a newer app.
    var queueStatus: QueueStatus = .notConfigured
    var queueUpdatedAt: Date?
    var projects: [ProjectQueueState] = []

    enum Provenance: String, Codable { case official, localEstimate = "local_estimate", unknown }

    var usageFraction: Double {
        if let officialUsagePercentage { return min(max(officialUsagePercentage / 100, 0), 1) }
        guard tokenLimit > 0 else { return 0 }
        return min(Double(tokens) / Double(tokenLimit), 1)
    }

}

struct ProjectQueueState: Codable, Equatable, Identifiable {
    var path: String
    var status: QueueStatus = .notConfigured
    var updatedAt: Date?
    var isLocked: Bool = false
    var resumeAt: Date?
    var harnessInstalled: Bool = false
    /// Set when the folder is missing or the lock could not be read.
    var failure: String?

    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
}

enum QueueStatus: String, Codable {
    case rateLimited = "RATE_LIMITED"
    case budgetExhausted = "BUDGET_EXHAUSTED"
    case localWorkPending = "LOCAL_WORK_PENDING"
    case githubIssueAvailable = "GITHUB_ISSUE_AVAILABLE"
    case idle = "IDLE"
    /// Written by pre-BUDGET_EXHAUSTED harnesses. Still decoded so an old state
    /// file left in a project does not read as "not configured".
    case backoff = "BACKOFF"
    case notConfigured = "NOT_CONFIGURED"

    var displayName: String {
        switch self {
        case .rateLimited: "Paused by Whip"
        case .budgetExhausted: "Quota spent"
        case .localWorkPending: "Local work pending"
        case .githubIssueAvailable: "GitHub issue available"
        case .idle: "Idle"
        case .backoff: "Backoff active"
        case .notConfigured: "Not configured"
        }
    }

    var iconName: String {
        switch self {
        case .idle: "moon"
        case .githubIssueAvailable: "exclamationmark.circle"
        case .localWorkPending: "hammer"
        case .rateLimited: "pause.circle"
        case .budgetExhausted: "gauge.with.dots.needle.100percent"
        case .backoff: "exclamationmark.triangle"
        case .notConfigured: "questionmark.circle"
        }
    }

    /// Most urgent first. The menu bar shows one line for any number of
    /// projects, so it must show the one the user would act on.
    private var urgency: Int {
        switch self {
        case .githubIssueAvailable: 0
        case .localWorkPending: 1
        case .budgetExhausted: 2
        case .rateLimited: 3
        case .backoff: 4
        case .idle: 5
        case .notConfigured: 6
        }
    }

    static func mostUrgent(of statuses: [QueueStatus]) -> QueueStatus {
        statuses.min { $0.urgency < $1.urgency } ?? .notConfigured
    }
}

struct ModelPrice: Codable, Equatable {
    var inputPerMillion: Double
    var outputPerMillion: Double
    var cacheWritePerMillion: Double
    var cacheReadPerMillion: Double
}
