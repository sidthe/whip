import Foundation
import SwiftUI
import WidgetKit

@MainActor
final class UsageStore: ObservableObject {
    @Published private(set) var snapshot = UsageSnapshot(resetAt: .now, tokenLimit: 1, provenance: .unknown)
    @Published var settings = MonitorSettings.load()
    @Published var errorMessage: String?
    @Published var harnessMessage: String?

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

    func refresh() async {
        do {
            let breaker = CircuitBreaker(projectPath: settings.projectPath)
            let loopEnabled = await breaker.isLoopEnabled()
            let result = try await ClaudeUsageRepository(settings: settings).load(loopEnabled: loopEnabled)
            snapshot = result
            errorMessage = nil
            LoopFileManager.synchronize(
                projectPath: settings.projectPath,
                officialUsagePercentage: result.officialUsagePercentage,
                officialResetAt: result.resetAt
            )
            writeWidgetSnapshot(result)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func setLoopEnabled(_ enabled: Bool) {
        Task {
            do {
                try await CircuitBreaker(projectPath: settings.projectPath)
                    .setLoopEnabled(enabled, resumeAt: snapshot.resetAt)
                await refresh()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func saveSettings(_ newSettings: MonitorSettings) {
        settings = newSettings
        settings.save()
        Task { await refresh() }
    }

    func installHarness(at path: String) {
        do {
            try QueueHarnessInstaller.install(at: path)
            var updated = settings
            updated.projectPath = path
            saveSettings(updated)
            harnessMessage = "Harness installed. Whip will maintain .claude/loop.md."
        } catch {
            harnessMessage = error.localizedDescription
        }
    }

    private func writeWidgetSnapshot(_ snapshot: UsageSnapshot) {
        try? SnapshotStore.write(snapshot)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

private enum QueueHarnessInstaller {
    enum InstallError: LocalizedError {
        case invalidProject
        var errorDescription: String? { "Choose an existing automation project folder first." }
    }

    static func install(at path: String) throws {
        guard !path.isEmpty else { throw InstallError.invalidProject }
        let root = URL(fileURLWithPath: path, isDirectory: true)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw InstallError.invalidProject
        }

        let managerURL = root.appendingPathComponent("work_manager.sh")
        if !FileManager.default.fileExists(atPath: managerURL.path) {
            try workManager.write(to: managerURL, atomically: true, encoding: .utf8)
        }
        try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o755)], ofItemAtPath: managerURL.path)

        let claudeDirectory = root.appendingPathComponent(".claude", isDirectory: true)
        try FileManager.default.createDirectory(at: claudeDirectory, withIntermediateDirectories: true)
        let loopURL = claudeDirectory.appendingPathComponent("loop.md")
        if !FileManager.default.fileExists(atPath: loopURL.path) {
            try loopInstructions.write(to: loopURL, atomically: true, encoding: .utf8)
        }
    }

    private static let workManager = """
    #!/bin/bash
    set -euo pipefail
    state_file=.whip_queue_state.json
    publish() { jq -n --arg status \"$1\" --argjson updated_at \"$(date +%s)\" '{status:$status,updated_at:$updated_at}' > \"$state_file.tmp\" && mv \"$state_file.tmp\" \"$state_file\"; echo \"STATUS: $1\"; }
    if [[ -f .rate_limit_lock ]]; then
      unlock=\"$(tr -dc '0-9' < .rate_limit_lock)\"
      if [[ \"$unlock\" =~ ^[0-9]+$ ]] && (( $(date +%s) < unlock )); then publish RATE_LIMITED; exit 0; fi
      rm -f .rate_limit_lock
    fi
    if ! git diff-index --quiet HEAD --; then publish LOCAL_WORK_PENDING; exit 0; fi
    if ! issue=\"$(gh issue list --state open --limit 1 --json number,title,body --jq '.[0]')\"; then date -v+1H +%s > .rate_limit_lock; publish BACKOFF; exit 0; fi
    if [[ \"$issue\" != \"null\" && -n \"$issue\" ]]; then publish GITHUB_ISSUE_AVAILABLE; echo \"Issue Data: $issue\"; exit 0; fi
    publish IDLE
    """

    private static let loopInstructions = """
    Run `./work_manager.sh` and parse its STATUS strictly.

    If STATUS is RATE_LIMITED, BACKOFF, or IDLE, stop this cycle immediately without calling tools.
    If STATUS is LOCAL_WORK_PENDING, finish the existing local work, test it, and commit it.
    If STATUS is GITHUB_ISSUE_AVAILABLE, implement only the supplied issue, test it, and commit it.
    If an error persists, run `date -v+1H +%s > .rate_limit_lock` and stop. Never retry the same failing action.
    """
}

/// Keeps the project-level `.claude/loop.md` aligned with the official local
/// quota signal. Only the marked Whip block is replaced; user instructions are
/// preserved byte-for-byte outside that block.
private enum LoopFileManager {
    private static let begin = "<!-- WHIP-LOOP-GUARD:BEGIN -->"
    private static let end = "<!-- WHIP-LOOP-GUARD:END -->"
    private static let pauseThreshold = 85.0

    static func synchronize(projectPath: String, officialUsagePercentage: Double?, officialResetAt: Date) {
        guard !projectPath.isEmpty else { return }
        let claudeDirectory = URL(fileURLWithPath: projectPath, isDirectory: true)
            .appendingPathComponent(".claude", isDirectory: true)
        let loopURL = claudeDirectory.appendingPathComponent("loop.md")

        do {
            try FileManager.default.createDirectory(at: claudeDirectory, withIntermediateDirectories: true)
            let original = (try? String(contentsOf: loopURL, encoding: .utf8)) ?? ""
            let userContent = removingWhipBlock(from: original).trimmingCharacters(in: .whitespacesAndNewlines)
            let resetHasPassed = officialResetAt <= .now
            let shouldPause = (officialUsagePercentage ?? 0) >= pauseThreshold && !resetHasPassed
            let guardText = shouldPause ? pausedGuard : activeGuard
            let updated = [userContent, guardText].filter { !$0.isEmpty }.joined(separator: "\n\n") + "\n"

            guard updated != original else { return }
            let temporaryURL = loopURL.deletingLastPathComponent()
                .appendingPathComponent(".loop.md.whip.tmp")
            try updated.write(to: temporaryURL, atomically: true, encoding: .utf8)
            if FileManager.default.fileExists(atPath: loopURL.path) {
                _ = try FileManager.default.replaceItemAt(loopURL, withItemAt: temporaryURL)
            } else {
                try FileManager.default.moveItem(at: temporaryURL, to: loopURL)
            }
        } catch {
            // Loop-file control must never make usage refresh fail.
        }
    }

    private static func removingWhipBlock(from text: String) -> String {
        guard let start = text.range(of: begin), let end = text.range(of: Self.end, range: start.upperBound..<text.endIndex) else {
            return text
        }
        var result = text
        result.removeSubrange(start.lowerBound..<end.upperBound)
        return result
    }

    private static let activeGuard = """
    \(begin)
    ## Whip loop guard
    Run `./work_manager.sh` first and parse its `STATUS` strictly. If it reports `RATE_LIMITED`, `BACKOFF`, or `IDLE`, stop this cycle immediately without calling tools or starting work. If it reports `LOCAL_WORK_PENDING` or `GITHUB_ISSUE_AVAILABLE`, do only that bounded task, test it, and commit it. Never retry a persistent error; write `date -v+1H +%s > .rate_limit_lock` and stop.
    \(end)
    """

    private static let pausedGuard = """
    \(begin)
    ## Whip loop guard — quota pause
    Whip detected that Claude Code's official 5-hour quota is at least 85% used. Stop this cycle immediately. Do not call tools, retry requests, poll GitHub, or start new work. Wait for the next loop cycle after Claude Code's reset time.
    \(end)
    """
}
