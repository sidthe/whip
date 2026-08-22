import AppKit
import Foundation
import SwiftUI
import WidgetKit

@MainActor
final class UsageStore: ObservableObject {
    @Published private(set) var snapshot = UsageSnapshot(provenance: .unknown)
    @Published private(set) var codexSnapshot = CodexUsageSnapshot()

    /// Lets the offscreen renderer (scripts/render-ui.sh) show real views with
    /// chosen state. Not used by the app itself.
    var previewSnapshot: UsageSnapshot {
        get { snapshot }
        set { snapshot = newValue }
    }
    var previewCodexSnapshot: CodexUsageSnapshot {
        get { codexSnapshot }
        set {
            codexSnapshot = newValue
            snapshot.codex = newValue.enabled ? newValue : nil
        }
    }
    @Published private(set) var settings = MonitorSettings.load()
    /// Same purpose as `previewSnapshot`: the renderer needs to draw states the
    /// running app reaches only with particular settings — a custom threshold,
    /// or the loop file left unmanaged — without touching real preferences.
    var previewSettings: MonitorSettings {
        get { settings }
        set { settings = newValue }
    }
    /// The transcript estimate failed. Cosmetic — quota and the loop still work.
    @Published private(set) var estimateError: String?
    /// Maintaining the loop file failed. Reported separately because it is the
    /// one job that matters, and collapsing the two hid it behind the other.
    @Published private(set) var loopFileError: String?
    @Published private(set) var codexError: String?
    @Published private(set) var codexIsLoading = false
    @Published var loopFileMessage: String?
    /// Set on first run when a loop file exists that Whip did not write.
    @Published var pendingLoopFileAdoption: URL?

    /// Off means the loop file is forced to the resting state regardless of
    /// quota. A manual override, not a second source of truth.
    @Published private(set) var forcedRest = UserDefaults.standard.bool(forKey: MonitorSettings.Key.forcedRest)
    @Published private(set) var codexForcedRest = UserDefaults.standard.bool(
        forKey: MonitorSettings.Key.codexForcedRest)

    private var refreshTask: Task<Void, Never>?
    private var watcher: FileWatcher?
    private var wakeObserver: NSObjectProtocol?
    /// The transcript scan is the expensive half and only feeds a cost
    /// estimate, so it runs far less often than the quota check.
    private var lastScan: Date?
    private var lastEstimate: Result<ClaudeUsageRepository.Estimate, WhipError>?
    private let engine = UsageEngine()
    private var lastCodexState: CodexRateLimitState?
    private var lastCodexAttemptAt: Date?
    private var lastCodexUnavailable = false
    /// Refresh is called from the timer, the toggle, Save, and the refresh
    /// button. Without single-flighting, a slow scan started before a toggle
    /// can resume afterwards and publish the pre-toggle decision — the UI then
    /// shows the opposite of what the file says.
    private var inFlight: Task<Void, Never>?
    private var generation = 0
    private var lastPublishedState: LoopState?
    private var lastPublishedPercentage: Int??
    private var lastPublishedCodexState: LoopState?
    private var lastPublishedCodexPercentage: Int??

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

        // A pending sleep resumes late after the machine wakes, so the first
        // reading after a lid-open can be minutes old — exactly when the window
        // has reset and the loop should be going active again.
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                Log.telemetry.info("woke from sleep — refreshing")
                await self?.refresh()
            }
        }
    }

    func stop() {
        refreshTask?.cancel()
        refreshTask = nil
        watcher?.stop()
        watcher = nil
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        wakeObserver = nil
    }

    /// How long to sleep before the next unprompted check.
    ///
    /// The watcher handles anything that actually happens, so this timer is a
    /// safety net and a clock for the reset boundary — not the primary signal.
    /// While resting there is nothing to learn until the window resets, so it
    /// sleeps until then instead of waking four times a minute to re-read the
    /// same number.
    private func nextPollInterval() -> TimeInterval {
        guard snapshot.loopState == .resting, let resetAt = snapshot.resetAt else { return 60 }
        let untilReset = resetAt.timeIntervalSinceNow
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
        let currentSettings = settings

        // Scanning transcripts is the only expensive thing Whip does, and it
        // feeds a cost estimate rather than any decision. Once every five
        // minutes is plenty; the quota check is what needs to be prompt.
        var estimate = currentSettings.claudeEnabled ? lastEstimate : nil
        let scanIsDue = lastScan.map { Date().timeIntervalSince($0) >= 300 } ?? true
        if currentSettings.claudeEnabled && (scanIsDue || estimate == nil) {
            // The estimate covers the same window the quota does, when one is
            // known, instead of an invented daily boundary.
            let windowStart = OfficialRateLimitState.load()?.fiveHourResetAt
                .addingTimeInterval(-ClaudeUsageRepository.windowLength)
            let repository = ClaudeUsageRepository(settings: currentSettings, windowStart: windowStart)
            estimate = await Task.detached {
                do { return .success(try repository.estimate()) } catch let error as WhipError {
                    return .failure(error)
                } catch {
                    return .failure(.transcriptsDirectoryMissing(path: currentSettings.claudeProjectsPath))
                }
            }.value
            lastEstimate = estimate
            lastScan = Date()
        }

        // A refresh that started earlier must not overwrite a newer one.
        guard token == generation, !Task.isCancelled else { return }

        let result: RefreshResult
        if currentSettings.claudeEnabled {
            result = engine.refresh(.init(
                settings: currentSettings,
                forcedRest: forcedRest,
                estimate: estimate,
                previousLoopState: snapshot.loopState
            ))
        } else {
            // Off means no transcript scan and no quota-file read. If Whip
            // owns loop.md, leave it safely resting before going quiet.
            var writeError: String?
            if currentSettings.managesLoopFile {
                do {
                    try LoopFileController.write(
                        .init(state: .resting, reason: "Claude support is off"),
                        resumeAt: nil,
                        to: LoopFileController.fileURL)
                } catch {
                    writeError = UsageEngine.describe(error)
                }
            }
            let off = UsageSnapshot(provenance: .unknown,
                                    loopEnabled: false,
                                    loopState: .unmanaged,
                                    loopStateReason: "Claude support is off")
            result = RefreshResult(snapshot: off,
                                   loopFileError: writeError,
                                   estimateError: nil,
                                   loopStateChanged: snapshot.loopState != .unmanaged)
        }

        if result.loopStateChanged {
            Log.loop.notice("""
                state -> \(result.snapshot.loopState.rawValue, privacy: .public): \
                \(result.snapshot.loopStateReason, privacy: .public)
                """)
        }
        if snapshot.quotaAge != result.snapshot.quotaAge {
            Log.telemetry.info("quota reading changed freshness")
        }

        snapshot = result.snapshot
        loopFileError = result.loopFileError
        estimateError = result.estimateError
        publishWidgetSnapshotIfChanged(result.snapshot)

        if currentSettings.codexEnabled {
            await refreshCodex()
        } else {
            codexSnapshot = CodexUsageSnapshot()
            codexIsLoading = false
            codexError = nil
            snapshot.codex = nil
            publishWidgetSnapshotIfChanged(snapshot)
        }
    }

    private func refreshCodex() async {
        let due = lastCodexAttemptAt.map { Date().timeIntervalSince($0) >= 60 } ?? true
        if due {
            // Set before leaving the actor. A Claude file-watcher refresh can
            // cancel this task, and without the timestamp each replacement
            // would start another app-server subprocess behind it.
            lastCodexAttemptAt = .now
            codexIsLoading = true
            if lastCodexState == nil {
                var loading = CodexUsageSnapshot()
                loading.enabled = true
                loading.loopStateReason = "Loading Codex quota…"
                codexSnapshot = loading
            }
            let fetched = await Task.detached(priority: .utility) {
                Result { try CodexRateLimitRepository().fetch() }
            }.value
            // Codex quota is independent of Claude's refresh generation. A
            // watcher event may replace that refresh while app-server is
            // answering; discarding the valid result delayed quota for a full
            // retry interval. Only disabling Codex invalidates the response.
            guard settings.codexEnabled else {
                codexIsLoading = false
                return
            }
            codexIsLoading = false

            switch fetched {
            case .success(let state):
                lastCodexState = state
                codexError = nil
                lastCodexUnavailable = state.windows.isEmpty
            case .failure(let error as CodexSupportError):
                codexError = error.safeDescription
                if case .requestFailed = error { lastCodexUnavailable = true }
                else { lastCodexUnavailable = false }
            case .failure:
                codexError = CodexSupportError.launchFailed.safeDescription
                lastCodexUnavailable = false
            }
        } else if codexIsLoading {
            // Join the request already in flight without replacing its loading
            // state with a premature "no data" snapshot.
            return
        }

        let settings = self.settings
        let reading = CodexRateLimitState.reading(
            from: lastCodexState, unavailable: lastCodexUnavailable)
        let decision = CodexDecisionEngine.decide(
            forcedRest: codexForcedRest,
            reading: reading,
            thresholds: settings.codexPauseThresholds)
        let measured: CodexRateLimitState?
        if case .fresh(let state) = reading { measured = state } else { measured = nil }

        var next = CodexUsageSnapshot()
        next.enabled = true
        next.loopEnabled = !codexForcedRest
        next.loopState = decision.state
        next.loopStateReason = decision.reason
        next.primaryUsagePercentage = measured?.primary?.usedPercentage
        next.primaryDurationMinutes = measured?.primary?.durationMinutes
        next.primaryResetAt = measured?.primary?.resetsAt
        next.resumeAt = decision.resetAt
        next.secondaryUsagePercentage = measured?.secondary?.usedPercentage
        next.secondaryDurationMinutes = measured?.secondary?.durationMinutes
        next.secondaryResetAt = measured?.secondary?.resetsAt
        next.updatedAt = .now
        codexSnapshot = next
        snapshot.codex = next
        publishWidgetSnapshotIfChanged(snapshot)

        do {
            try CodexGateStore.write(decision)
        } catch {
            codexError = "Codex gate state could not be written."
        }
    }

    /// WidgetKit budgets reloads; asking four times a minute forever gets them
    /// throttled. Only nudge it when something a viewer would notice changed.
    private func publishWidgetSnapshotIfChanged(_ next: UsageSnapshot) {
        try? SnapshotStore.write(next)
        let percentage = next.quotaFraction.map { Int($0 * 100) }
        let codexState = next.codex?.loopState
        let codexPercentage = next.codex?.primaryFraction.map { Int($0 * 100) }
        guard next.loopState != lastPublishedState
                || percentage != lastPublishedPercentage
                || codexState != lastPublishedCodexState
                || codexPercentage != lastPublishedCodexPercentage
        else { return }
        lastPublishedState = next.loopState
        lastPublishedPercentage = percentage
        lastPublishedCodexState = codexState
        lastPublishedCodexPercentage = codexPercentage
        guard SnapshotStore.isSharingWithWidget else { return }
        WidgetCenter.shared.reloadAllTimelines()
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

    func setCodexEnabled(_ enabled: Bool) {
        if !enabled, settings.codexEnabled {
            do {
                try CodexGateStore.write(CodexDecision(
                    state: .resting, reason: "Codex support is off", resetAt: nil))
            } catch {
                // Do not present the feature as disabled while an earlier
                // ACTIVE gate may still be readable by an external schedule.
                codexError = "Codex could not be disabled because its execution gate could not be stopped."
                return
            }
        }
        if enabled { lastCodexAttemptAt = nil }
        var updated = settings
        updated.codexEnabled = enabled
        saveSettings(updated)
    }

    func setClaudeEnabled(_ enabled: Bool) {
        var updated = settings
        updated.claudeEnabled = enabled
        if enabled { lastScan = nil }
        saveSettings(updated)
    }

    func setCodexLoopEnabled(_ enabled: Bool) {
        codexForcedRest = !enabled
        UserDefaults.standard.set(codexForcedRest, forKey: MonitorSettings.Key.codexForcedRest)
        codexSnapshot.loopEnabled = enabled
        Task { await refresh() }
    }

    func setCodexPauseThreshold(primary: Double? = nil, secondary: Double? = nil) {
        var updated = settings
        updated.codexPauseThresholds = PauseThresholds(
            fiveHour: primary ?? settings.codexPauseThresholds.fiveHour,
            weekly: secondary ?? settings.codexPauseThresholds.weekly)
        saveSettings(updated)
    }

    // Settings apply immediately, so there is no Save button to forget.
    func setManagesLoopFile(_ manage: Bool) {
        var updated = settings
        updated.managesLoopFile = manage
        saveSettings(updated)
    }

    func setTranscriptsPath(_ path: String) {
        var updated = settings
        updated.claudeProjectsPath = path
        saveSettings(updated)
    }

    /// One threshold at a time, since the two sliders are independent.
    ///
    /// `saveSettings` refreshes, and the refresh is what rewrites loop.md — so
    /// lowering a threshold below current usage rests the loop within the poll
    /// interval rather than at some unpredictable later point.
    func setPauseThreshold(fiveHour: Double? = nil, weekly: Double? = nil) {
        var updated = settings
        updated.pauseThresholds = PauseThresholds(
            fiveHour: fiveHour ?? settings.pauseThresholds.fiveHour,
            weekly: weekly ?? settings.pauseThresholds.weekly
        )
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
            // The whole reading, so a manual write reaches the same decision as
            // the scheduled one — including holding a rest through a window
            // whose last measurement has gone stale.
            let reading = OfficialRateLimitState.read()
            let decision = LoopFileController.decide(
                forcedRest: forcedRest,
                reading: reading,
                thresholds: settings.pauseThresholds
            )
            do {
                let changed = try LoopFileController.write(
                    decision, resumeAt: reading.state?.fiveHourResetAt)
                loopFileMessage = changed
                    ? "Wrote \(LoopFileController.fileURL.path.abbreviatingHomeDirectory())"
                    : "Already up to date."
            } catch {
                loopFileMessage = UsageEngine.describe(error)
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
