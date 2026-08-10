import Foundation
import SwiftUI
import WidgetKit

@MainActor
final class UsageStore: ObservableObject {
    @Published private(set) var snapshot = UsageSnapshot(resetAt: .now, tokenLimit: 1, provenance: .unknown)
    @Published var settings = MonitorSettings.load()
    @Published var errorMessage: String?
    /// Reported separately from `errorMessage`: failing to maintain the loop
    /// file is a different problem from failing to read transcripts, and
    /// collapsing them hid the more important one.
    @Published var loopFileError: String?
    @Published var loopFileMessage: String?

    private var refreshTask: Task<Void, Never>?

    init() {
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    deinit { refreshTask?.cancel() }

    /// Off means the loop file is forced to the resting state regardless of
    /// quota. It is a manual override, not a second source of truth.
    @Published private(set) var forcedRest = UserDefaults.standard.bool(forKey: "forcedRest")

    func refresh() async {
        let reading = OfficialRateLimitState.read()
        let official = reading.state.flatMap { _ -> OfficialRateLimitState? in
            if case .fresh(let state) = reading { return state }
            return nil
        }
        let decision = LoopFileController.decide(forcedRest: forcedRest, official: official)

        // The loop file is written first and outside the do/catch below.
        //
        // It used to share a failure path with the transcript scan, which meant
        // a wrong "Claude projects" folder silently stopped the quota guard
        // from being maintained at all — the one job that must not depend on
        // anything else working.
        if settings.managesLoopFile {
            do {
                try LoopFileController.write(decision, resumeAt: official?.fiveHourResetAt)
                loopFileError = nil
            } catch {
                loopFileError = error.localizedDescription
            }
        }

        do {
            var result = try await ClaudeUsageRepository(settings: settings)
                .load(loopEnabled: !forcedRest)
            result.loopState = settings.managesLoopFile ? decision.state : .unmanaged
            result.loopStateReason = settings.managesLoopFile
                ? decision.reason
                : "Whip is not managing ~/.claude/loop.md"
            result.quotaAge = quotaAge(for: reading)
            snapshot = result
            errorMessage = nil
            writeWidgetSnapshot(result)
        } catch {
            // Keep the loop state visible even when the estimate cannot be
            // computed, rather than leaving the whole popover frozen.
            snapshot.loopState = settings.managesLoopFile ? decision.state : .unmanaged
            snapshot.loopStateReason = settings.managesLoopFile ? decision.reason : "Not managed"
            snapshot.quotaAge = quotaAge(for: reading)
            errorMessage = error.localizedDescription
        }
    }

    private func quotaAge(for reading: OfficialRateLimitState.Reading) -> UsageSnapshot.QuotaAge {
        switch reading {
        case .fresh: .live
        case .stale(let state): .stale(capturedAt: state.capturedAt)
        case .missing: .missing
        }
    }

    func setLoopEnabled(_ enabled: Bool) {
        forcedRest = !enabled
        UserDefaults.standard.set(forcedRest, forKey: "forcedRest")
        Task { await refresh() }
    }

    func saveSettings(_ newSettings: MonitorSettings) {
        settings = newSettings
        settings.save()
        Task { await refresh() }
    }

    /// Rewrite the loop file now, for when the user wants to see it land rather
    /// than wait out the refresh interval.
    func writeLoopFileNow() {
        Task {
            let official = OfficialRateLimitState.load()
            let decision = LoopFileController.decide(forcedRest: forcedRest, official: official)
            do {
                let changed = try LoopFileController.write(decision, resumeAt: official?.fiveHourResetAt)
                loopFileMessage = changed
                    ? "Wrote \(LoopFileController.fileURL.path)"
                    : "Already up to date."
                await refresh()
            } catch {
                loopFileMessage = error.localizedDescription
            }
        }
    }

    private func writeWidgetSnapshot(_ snapshot: UsageSnapshot) {
        try? SnapshotStore.write(snapshot)
        WidgetCenter.shared.reloadAllTimelines()
    }
}
