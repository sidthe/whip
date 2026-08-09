import Foundation

private struct TranscriptUsage {
    let model: String
    let input: Int
    let output: Int
    let cacheWrite: Int
    let cacheRead: Int
    let timestamp: Date
    var total: Int { input + output + cacheWrite + cacheRead }
}

actor ClaudeUsageRepository {
    private let settings: MonitorSettings
    private let timestampFormatter: ISO8601DateFormatter

    init(settings: MonitorSettings) {
        self.settings = settings
        timestampFormatter = ISO8601DateFormatter()
        timestampFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    }

    func load(loopEnabled: Bool, breakerStates: [CircuitBreaker.ProjectState]) throws -> UsageSnapshot {
        let root = URL(fileURLWithPath: settings.claudeProjectsPath, isDirectory: true)
        guard FileManager.default.fileExists(atPath: root.path) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: root.path])
        }

        let periodStart = mostRecentReset()
        let hourAgo = Date.now.addingTimeInterval(-3_600)
        var seen = Set<String>()
        var tokens = 0
        var messages = 0
        var estimatedCost = 0.0
        var hourlyTokens = 0

        for file in try transcriptFiles(in: root) {
            let text = try String(contentsOf: file, encoding: .utf8)
            for line in text.split(whereSeparator: \.isNewline) {
                guard let data = line.data(using: .utf8),
                      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let usage = parseUsage(object) else { continue }

                // Only the currently configured reset window belongs in the quota view.
                guard usage.timestamp >= periodStart else { continue }

                // Streamed transcript rows can repeat one response. Prefer request/message IDs.
                let id = findString(object, paths: [["requestId"], ["uuid"], ["message", "id"]])
                    ?? "\(file.path):\(messages):\(usage.total)"
                guard seen.insert(id).inserted else { continue }

                tokens += usage.total
                messages += 1
                estimatedCost += cost(of: usage)
                if usage.timestamp >= hourAgo { hourlyTokens += usage.total }
            }
        }

        let officialLimit = OfficialRateLimitState.load()
        let projects = projectStates(breakerStates: breakerStates)
        return UsageSnapshot(
            tokens: tokens,
            messages: messages,
            estimatedCostUSD: estimatedCost,
            resetAt: officialLimit?.fiveHourResetAt ?? nextReset(),
            tokenLimit: settings.tokenLimit,
            provenance: officialLimit == nil ? .localEstimate : .official,
            loopEnabled: loopEnabled,
            updatedAt: .now,
            burnRateTokensPerHour: Double(hourlyTokens),
            officialUsagePercentage: officialLimit?.fiveHourPercentage,
            officialWeeklyUsagePercentage: officialLimit?.sevenDayPercentage,
            officialWeeklyResetAt: officialLimit?.sevenDayResetAt,
            queueStatus: QueueStatus.mostUrgent(of: projects.map(\.status)),
            queueUpdatedAt: projects.compactMap(\.updatedAt).max(),
            projects: projects
        )
    }

    /// Combine what the harness published with what the breaker sees on disk.
    /// A locked project reads as paused regardless of the last status its
    /// script wrote, because the lock is what the next tick will act on.
    private func projectStates(breakerStates: [CircuitBreaker.ProjectState]) -> [ProjectQueueState] {
        breakerStates.map { breaker in
            let published = QueueState.load(projectPath: breaker.path)
            let root = URL(fileURLWithPath: breaker.path, isDirectory: true)
            let harnessInstalled = FileManager.default.fileExists(
                atPath: root.appendingPathComponent("work_manager.sh").path
            )
            return ProjectQueueState(
                path: breaker.path,
                status: breaker.isLocked ? .rateLimited : published.status,
                updatedAt: published.updatedAt,
                isLocked: breaker.isLocked,
                resumeAt: breaker.resumeAt,
                harnessInstalled: harnessInstalled,
                failure: breaker.failure
            )
        }
    }

    private func transcriptFiles(in root: URL) throws -> [URL] {
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
        return (enumerator?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "jsonl" }
    }

    private func parseUsage(_ object: [String: Any]) -> TranscriptUsage? {
        let message = object["message"] as? [String: Any]
        guard let raw = (message?["usage"] as? [String: Any]) ?? object["usage"] as? [String: Any] else { return nil }
        let value: (String) -> Int = { key in (raw[key] as? NSNumber)?.intValue ?? 0 }
        let timestamp = timestampFormatter.date(from: object["timestamp"] as? String ?? "") ?? .distantPast
        let result = TranscriptUsage(
            model: (message?["model"] as? String) ?? (object["model"] as? String) ?? "unknown",
            input: value("input_tokens"), output: value("output_tokens"),
            cacheWrite: value("cache_creation_input_tokens"), cacheRead: value("cache_read_input_tokens"),
            timestamp: timestamp
        )
        return result.total > 0 ? result : nil
    }

    private func cost(of usage: TranscriptUsage) -> Double {
        let price = settings.pricing.first { usage.model.lowercased().contains($0.key.lowercased()) }?.value
        guard let price else { return 0 }
        return (Double(usage.input) * price.inputPerMillion + Double(usage.output) * price.outputPerMillion + Double(usage.cacheWrite) * price.cacheWritePerMillion + Double(usage.cacheRead) * price.cacheReadPerMillion) / 1_000_000
    }

    private func nextReset() -> Date {
        var components = Calendar.current.dateComponents([.year, .month, .day], from: .now)
        components.hour = settings.resetHour
        components.minute = 0
        components.second = 0
        let today = Calendar.current.date(from: components)!
        return today > .now ? today : Calendar.current.date(byAdding: .day, value: 1, to: today)!
    }

    private func mostRecentReset() -> Date {
        let next = nextReset()
        return Calendar.current.date(byAdding: .day, value: -1, to: next)!
    }

    private func findString(_ object: [String: Any], paths: [[String]]) -> String? {
        for path in paths {
            var value: Any? = object
            for key in path { value = (value as? [String: Any])?[key] }
            if let value = value as? String { return value }
        }
        return nil
    }
}

private struct QueueState {
    let status: QueueStatus
    let updatedAt: Date?

    static func load(projectPath: String) -> QueueState {
        guard !projectPath.isEmpty else { return QueueState(status: .notConfigured, updatedAt: nil) }
        let url = URL(fileURLWithPath: projectPath).appendingPathComponent(".whip_queue_state.json")
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawStatus = object["status"] as? String,
              let status = QueueStatus(rawValue: rawStatus)
        else { return QueueState(status: .notConfigured, updatedAt: nil) }
        let timestamp = (object["updated_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
        return QueueState(status: status, updatedAt: timestamp)
    }
}
