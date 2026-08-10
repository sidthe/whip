import Foundation
import SwiftUI
import WidgetKit

@MainActor
final class UsageStore: ObservableObject {
    @Published private(set) var snapshot = UsageSnapshot(resetAt: .now, tokenLimit: 1, provenance: .unknown)
    @Published private(set) var settings = MonitorSettings.load()
    /// The transcript estimate failed. Cosmetic — quota and the loop still work.
    @Published private(set) var estimateError: String?
    /// Maintaining the loop file failed. Reported separately because it is the
    /// one job that matters, and collapsing the two hid it behind the other.
    @Published private(set) var loopFileError: String?
    @Published var loopFileMessage: String?
    /// Set on first run when a loop file exists that Whip did not write.
    @Published var pendingLoopFileAdoption: URL?

    /// Off means the loop file is forced to the resting state regardless of
    /// quota. A manual override, not a second source of truth.
    @Published private(set) var forcedRest = UserDefaults.standard.bool(forKey: MonitorSettings.Key.forcedRest)

    private var refreshTask: Task<Void, Never>?
    /// Refresh is called from the timer, the toggle, Save, and the refresh
    /// button. Without single-flighting, a slow scan started before a toggle
    /// can resume afterwards and publish the pre-toggle decision — the UI then
    /// shows the opposite of what the file says.
    private var inFlight: Task<Void, Never>?
    private var generation = 0
    private var lastPublishedState: LoopState?
    private var lastPublishedPercentage: Int?

    init(startPolling: Bool = true) {
        checkForUnmanagedLoopFile()
        guard startPolling else { return }
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    func stop() {
        refreshTask?.cancel()
        refreshTask = nil
    }

    // MARK: - Refresh

    func refresh() async {
        inFlight?.cancel()
        let task = Task { await performRefresh() }
        inFlight = task
        await task.value
    }

    private func performRefresh() async {
        generation += 1
        let token = generation

        let reading = OfficialRateLimitState.read()
        let official = reading.fresh
        let decision = LoopFileController.decide(forcedRest: forcedRest, official: official)

        // Written first and outside the estimate's failure path. These used to
        // share a do/catch, so a wrong transcripts directory silently stopped
        // the quota guard being maintained at all.
        if settings.managesLoopFile, pendingLoopFileAdoption == nil {
            do {
                try LoopFileController.write(decision, resumeAt: official?.fiveHourResetAt)
                loopFileError = nil
            } catch {
                loopFileError = describe(error)
                Log.loop.error("loop file write failed: \(self.describe(error), privacy: .public)")
            }
        }

        let currentSettings = settings
        let estimate: Result<ClaudeUsageRepository.Estimate, Error>
        do {
            let repository = ClaudeUsageRepository(settings: currentSettings)
            estimate = .success(try await Task.detached { try repository.estimate() }.value)
        } catch {
            estimate = .failure(error)
        }

        // A refresh that started earlier must not overwrite a newer one.
        guard token == generation, !Task.isCancelled else { return }

        var next = UsageSnapshot(
            resetAt: official?.fiveHourResetAt ?? (try? estimate.get().nextReset) ?? .now,
            tokenLimit: currentSettings.tokenLimit
        )
        next.provenance = official == nil ? .localEstimate : .official
        next.loopEnabled = !forcedRest
        next.updatedAt = .now
        next.officialUsagePercentage = official?.fiveHourPercentage
        next.officialWeeklyUsagePercentage = official?.sevenDayPercentage
        next.officialWeeklyResetAt = official?.sevenDayResetAt
        next.quotaAge = reading.age
        next.loopState = settings.managesLoopFile ? decision.state : .unmanaged
        next.loopStateReason = settings.managesLoopFile
            ? decision.reason
            : "Whip is not managing ~/.claude/loop.md"

        switch estimate {
        case .success(let values):
            next.tokens = values.tokens
            next.messages = values.messages
            next.estimatedCostUSD = values.costUSD
            next.burnRateTokensPerHour = values.burnRateTokensPerHour
            next.unpricedTokens = values.unpricedTokens
            estimateError = nil
        case .failure(let error):
            // Keep the loop state visible; only the estimate is missing.
            estimateError = describe(error)
        }

        logTransition(to: next, reading: reading)
        snapshot = next
        publishWidgetSnapshotIfChanged(next)
    }

    private func logTransition(to next: UsageSnapshot, reading: OfficialRateLimitState.Reading) {
        if lastPublishedState != next.loopState {
            Log.loop.notice("""
                state \(self.lastPublishedState?.rawValue ?? "-", privacy: .public) \
                -> \(next.loopState.rawValue, privacy: .public): \
                \(next.loopStateReason, privacy: .public)
                """)
            lastPublishedState = next.loopState
        }
        if snapshot.quotaAge != next.quotaAge {
            Log.telemetry.info("quota reading is now \(String(describing: reading.age), privacy: .public)")
        }
    }

    /// WidgetKit budgets reloads; asking four times a minute forever gets them
    /// throttled. Only nudge it when something a viewer would notice changed.
    private func publishWidgetSnapshotIfChanged(_ next: UsageSnapshot) {
        try? SnapshotStore.write(next)
        let percentage = Int(next.usageFraction * 100)
        guard next.loopState != lastPublishedState || percentage != lastPublishedPercentage else { return }
        lastPublishedPercentage = percentage
        guard SnapshotStore.isSharingWithWidget else { return }
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func describe(_ error: Error) -> String {
        guard let whipError = error as? WhipError else { return error.localizedDescription }
        return [whipError.errorDescription, whipError.recoverySuggestion]
            .compactMap { $0 }.joined(separator: " ")
    }

    // MARK: - Actions

    func setLoopEnabled(_ enabled: Bool) {
        forcedRest = !enabled
        UserDefaults.standard.set(forcedRest, forKey: MonitorSettings.Key.forcedRest)
        // Reflect it immediately: the switch used to spring back whenever the
        // estimate failed, because only the success path republished it.
        snapshot.loopEnabled = enabled
        Task { await refresh() }
    }

    func saveSettings(_ newSettings: MonitorSettings) {
        settings = newSettings
        settings.save()
        Task { await refresh() }
    }

    /// Rewrite the loop file now, rather than waiting out the interval.
    func writeLoopFileNow() {
        Task {
            let official = OfficialRateLimitState.load()
            let decision = LoopFileController.decide(forcedRest: forcedRest, official: official)
            do {
                let changed = try LoopFileController.write(decision, resumeAt: official?.fiveHourResetAt)
                loopFileMessage = changed ? "Wrote \(LoopFileController.fileURL.path)" : "Already up to date."
            } catch {
                loopFileMessage = describe(error)
            }
            await refresh()
            try? await Task.sleep(for: .seconds(6))
            loopFileMessage = nil
        }
    }

    // MARK: - First run

    /// Whip rewrites the whole of `~/.claude/loop.md`. If one already exists
    /// that Whip did not write, destroying it unprompted — within a second of
    /// first launch, before Settings has even been opened — would be
    /// indefensible. Back it up and ask.
    private func checkForUnmanagedLoopFile() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: MonitorSettings.Key.hasPromptedForLoopFile) else { return }
        let url = LoopFileController.fileURL
        guard FileManager.default.fileExists(atPath: url.path),
              !LoopFileController.isManagedByWhip(at: url)
        else {
            defaults.set(true, forKey: MonitorSettings.Key.hasPromptedForLoopFile)
            return
        }
        pendingLoopFileAdoption = url
    }

    func adoptLoopFile() {
        let url = LoopFileController.fileURL
        let backup = url.appendingPathExtension("backup")
        try? FileManager.default.removeItem(at: backup)
        try? FileManager.default.copyItem(at: url, to: backup)
        loopFileMessage = "Existing file backed up to \(backup.lastPathComponent)"
        finishAdoptionPrompt(manage: true)
    }

    func declineLoopFile() {
        finishAdoptionPrompt(manage: false)
    }

    private func finishAdoptionPrompt(manage: Bool) {
        UserDefaults.standard.set(true, forKey: MonitorSettings.Key.hasPromptedForLoopFile)
        pendingLoopFileAdoption = nil
        var updated = settings
        updated.managesLoopFile = manage
        saveSettings(updated)
    }
}
