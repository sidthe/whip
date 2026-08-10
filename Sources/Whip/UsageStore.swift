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
    private var watcher: FileWatcher?
    /// The transcript scan is the expensive half and only feeds a cost
    /// estimate, so it runs far less often than the quota check.
    private var lastScan: Date?
    private var lastEstimate: ClaudeUsageRepository.Estimate?
    /// Refresh is called from the timer, the toggle, Save, and the refresh
    /// button. Without single-flighting, a slow scan started before a toggle
    /// can resume afterwards and publish the pre-toggle decision — the UI then
    /// shows the opposite of what the file says.
    private var inFlight: Task<Void, Never>?
    private var generation = 0
    private var lastPublishedState: LoopState?
    private var lastPublishedPercentage: Int??

    init(startPolling: Bool = true) {
        checkForUnmanagedLoopFile()
        guard startPolling else { return }

        // React to the quota file changing rather than asking every 15 seconds
        // whether it has. It only changes when Claude Code responds.
        watcher = FileWatcher(url: OfficialRateLimitState.stateFileURL()) { [weak self] in
            Task { @MainActor in await self?.refresh() }
        }
        watcher?.start()

        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                let interval = self.nextPollInterval()
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    func stop() {
        refreshTask?.cancel()
        refreshTask = nil
        watcher?.stop()
        watcher = nil
    }

    /// How long to sleep before the next unprompted check.
    ///
    /// The watcher handles anything that actually happens, so this timer is a
    /// safety net and a clock for the reset boundary — not the primary signal.
    /// While resting there is nothing to learn until the window resets, so it
    /// sleeps until then instead of waking four times a minute to re-read the
    /// same number.
    private func nextPollInterval() -> TimeInterval {
        guard snapshot.loopState == .resting else { return 60 }
        let untilReset = snapshot.resetAt.timeIntervalSinceNow
        guard untilReset > 0 else { return 60 }
        // Wake a little before the reset so the loop resumes promptly, and cap
        // the sleep so a wrong clock cannot strand it.
        return min(max(untilReset - 15, 30), 900)
    }

    // MARK: - Refresh

    func refresh(rescanTranscripts: Bool = false) async {
        if rescanTranscripts { lastScan = nil }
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
        var estimate: Result<ClaudeUsageRepository.Estimate, Error>
        // Scanning transcripts is the only expensive thing Whip does, and it
        // feeds a cost estimate rather than any decision. Once every five
        // minutes is plenty; the quota check is what needs to be prompt.
        let scanIsDue = lastScan.map { Date().timeIntervalSince($0) >= 300 } ?? true
        if scanIsDue || lastEstimate == nil {
            do {
                let repository = ClaudeUsageRepository(settings: currentSettings)
                let values = try await Task.detached { try repository.estimate() }.value
                estimate = .success(values)
                lastEstimate = values
                lastScan = Date()
            } catch {
                estimate = .failure(error)
            }
        } else if let cached = lastEstimate {
            estimate = .success(cached)
        } else {
            estimate = .failure(WhipError.transcriptsDirectoryMissing(path: currentSettings.claudeProjectsPath))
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
        let percentage = next.quotaFraction.map { Int($0 * 100) }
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

    // Settings apply immediately, so there is no Save button to forget.
    func setManagesLoopFile(_ manage: Bool) {
        var updated = settings
        updated.managesLoopFile = manage
        saveSettings(updated)
    }

    func setTokenLimit(_ limit: Int) {
        var updated = settings
        updated.tokenLimit = limit
        saveSettings(updated)
    }

    func setResetHour(_ hour: Int) {
        var updated = settings
        updated.resetHour = hour
        saveSettings(updated)
    }

    func setTranscriptsPath(_ path: String) {
        var updated = settings
        updated.claudeProjectsPath = path
        saveSettings(updated)
    }

    func saveSettings(_ newSettings: MonitorSettings) {
        let pathChanged = newSettings.claudeProjectsPath != settings.claudeProjectsPath
        settings = newSettings
        settings.save()
        Task { await refresh(rescanTranscripts: pathChanged) }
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
