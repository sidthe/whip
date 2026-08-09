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
            let breaker = CircuitBreaker(projectPaths: settings.projectPaths)
            let breakerStates = await breaker.projectStates()
            let loopEnabled = !breakerStates.contains { $0.isLocked }
            let result = try await ClaudeUsageRepository(settings: settings)
                .load(loopEnabled: loopEnabled, breakerStates: breakerStates)
            snapshot = result
            errorMessage = nil
            for path in settings.projectPaths {
                LoopFileManager.synchronize(
                    projectPath: path,
                    officialUsagePercentage: result.officialUsagePercentage,
                    officialResetAt: result.resetAt
                )
            }
            writeWidgetSnapshot(result)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func setLoopEnabled(_ enabled: Bool) {
        Task {
            do {
                try await CircuitBreaker(projectPaths: settings.projectPaths)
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

    func addProject(_ path: String) {
        var updated = settings
        updated.projectPaths = MonitorSettings.normalize(settings.projectPaths + [path])
        saveSettings(updated)
    }

    func removeProject(_ path: String) {
        var updated = settings
        updated.projectPaths.removeAll { $0 == path }
        saveSettings(updated)
        harnessMessage = "Removed \((path as NSString).lastPathComponent). Its loop.md is no longer maintained."
    }

    /// Installs, or refreshes, the harness in one project. Re-running is how a
    /// project picks up an updated template, so the script is always rewritten.
    func installHarness(at path: String) {
        do {
            try QueueHarnessInstaller.install(at: path)
            if !settings.projectPaths.contains(path) {
                addProject(path)
            } else {
                Task { await refresh() }
            }
            harnessMessage = "Harness installed in \((path as NSString).lastPathComponent)."
        } catch {
            harnessMessage = error.localizedDescription
        }
    }

    private func writeWidgetSnapshot(_ snapshot: UsageSnapshot) {
        try? SnapshotStore.write(snapshot)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

/// Copies the harness out of the app bundle.
///
/// `templates/work_manager.sh` and `templates/loop.md` ship as resources and
/// are the only copies. They were previously duplicated as string constants
/// here, which meant clicking the button and following the README installed
/// different harnesses.
private enum QueueHarnessInstaller {
    enum InstallError: LocalizedError {
        case invalidProject
        case missingTemplate(String)

        var errorDescription: String? {
            switch self {
            case .invalidProject:
                "Choose an existing automation project folder first."
            case .missingTemplate(let name):
                "\(name) is missing from the app bundle. Rebuild Whip."
            }
        }
    }

    static func install(at path: String) throws {
        guard !path.isEmpty else { throw InstallError.invalidProject }
        let root = URL(fileURLWithPath: path, isDirectory: true)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw InstallError.invalidProject
        }

        // The script is always rewritten, so re-running picks up an updated
        // template. Anything the user changed in it would be overwritten, which
        // is why project-specific behaviour belongs in loop.md instead.
        let managerURL = root.appendingPathComponent("work_manager.sh")
        try template(named: "work_manager", extension: "sh")
            .write(to: managerURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o755)], ofItemAtPath: managerURL.path)

        try ignoreRuntimeFiles(in: root)

        // loop.md is the user's file — Whip only maintains its guard block —
        // so an existing one is never replaced.
        let claudeDirectory = root.appendingPathComponent(".claude", isDirectory: true)
        try FileManager.default.createDirectory(at: claudeDirectory, withIntermediateDirectories: true)
        let loopURL = claudeDirectory.appendingPathComponent("loop.md")
        if !FileManager.default.fileExists(atPath: loopURL.path) {
            try template(named: "loop", extension: "md")
                .write(to: loopURL, atomically: true, encoding: .utf8)
        }
    }

    /// The queue state and the lock are runtime files, not work. Committing
    /// them would put a machine's local state into shared history, and leaving
    /// them untracked makes the project look permanently dirty to the harness.
    private static func ignoreRuntimeFiles(in root: URL) throws {
        let entries = [".whip_queue_state.json", ".rate_limit_lock"]
        let gitignore = root.appendingPathComponent(".gitignore")
        let existing = (try? String(contentsOf: gitignore, encoding: .utf8)) ?? ""
        let lines = Set(existing.split(whereSeparator: \.isNewline).map(String.init))
        let missing = entries.filter { !lines.contains($0) }
        guard !missing.isEmpty else { return }

        var updated = existing
        if !updated.isEmpty && !updated.hasSuffix("\n") { updated += "\n" }
        if !updated.isEmpty { updated += "\n" }
        updated += "# Whip runtime state — local to this machine\n"
        updated += missing.joined(separator: "\n") + "\n"
        try updated.write(to: gitignore, atomically: true, encoding: .utf8)
    }

    private static func template(named name: String, extension ext: String) throws -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: ext),
              let contents = try? String(contentsOf: url, encoding: .utf8)
        else { throw InstallError.missingTemplate("\(name).\(ext)") }
        return contents
    }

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

    // The guard is generated, not a second copy of the instructions: the rules
    // live above it in loop.md, and this block only says which of them apply
    // right now. Keeping it short is what stops it drifting from the template.
    private static let activeGuard = """
    \(begin)
    ## Whip loop guard — active

    Whip is running and the quota is below \(Int(pauseThreshold))%. Follow the instructions above,
    starting with `./work_manager.sh`.
    \(end)
    """

    private static let pausedGuard = """
    \(begin)
    ## Whip loop guard — quota pause

    Claude Code's official 5-hour quota is at or above \(Int(pauseThreshold))% used. **Stop this
    cycle immediately.** Do not call tools, poll GitHub, retry requests, or
    start new work — not even `./work_manager.sh`. Say that Whip has paused the
    loop, and end the tick.

    Whip rewrites this block automatically once the quota resets.
    \(end)
    """
}
