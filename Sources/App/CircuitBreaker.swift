import Foundation

/// The lock file is the immediate, unconditional stop for shell workers.
///
/// Whip writes it from outside the Claude session, which is what makes it
/// trustworthy: a session that has exhausted its quota cannot be relied on to
/// record its own exhaustion, but the app always can.
actor CircuitBreaker {
    enum Error: LocalizedError {
        case noProjectDirectory
        var errorDescription: String? { "Add an automation project in Settings first." }
    }

    struct ProjectState: Equatable {
        let path: String
        let isLocked: Bool
        /// When the lock expires. Nil when unlocked or the file is unreadable.
        let resumeAt: Date?
        /// Set when the folder is gone or unwritable. A breaker that cannot
        /// write its lock must not look armed.
        let failure: String?
    }

    private let projectURLs: [URL]

    init(projectPaths: [String]) {
        projectURLs = MonitorSettings.normalize(projectPaths)
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    private func lockURL(for project: URL) -> URL {
        project.appendingPathComponent(".rate_limit_lock")
    }

    /// An expired lock is cleared rather than counted — it represents a pause
    /// whose reset has already arrived.
    private func state(of project: URL) -> ProjectState {
        let path = project.path
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return ProjectState(path: path, isLocked: false, resumeAt: nil, failure: "Folder is missing")
        }

        let lock = lockURL(for: project)
        guard FileManager.default.fileExists(atPath: lock.path) else {
            return ProjectState(path: path, isLocked: false, resumeAt: nil, failure: nil)
        }

        let digits = (try? String(contentsOf: lock, encoding: .utf8))?
            .filter(\.isNumber) ?? ""
        guard let seconds = TimeInterval(digits) else {
            // Unparseable lock: treat as locked rather than assuming it is safe.
            return ProjectState(path: path, isLocked: true, resumeAt: nil, failure: nil)
        }

        let resumeAt = Date(timeIntervalSince1970: seconds)
        if resumeAt <= .now {
            try? FileManager.default.removeItem(at: lock)
            return ProjectState(path: path, isLocked: false, resumeAt: nil, failure: nil)
        }
        return ProjectState(path: path, isLocked: true, resumeAt: resumeAt, failure: nil)
    }

    func projectStates() -> [ProjectState] {
        projectURLs.map(state(of:))
    }

    /// True when no configured project holds an unexpired lock.
    func isLoopEnabled() -> Bool {
        !projectStates().contains { $0.isLocked }
    }

    func setLoopEnabled(_ enabled: Bool, resumeAt: Date) throws {
        guard !projectURLs.isEmpty else { throw Error.noProjectDirectory }

        var failures: [String] = []
        for project in projectURLs {
            do {
                try apply(enabled: enabled, resumeAt: resumeAt, to: project)
            } catch {
                failures.append("\(project.lastPathComponent): \(error.localizedDescription)")
            }
        }

        // Report partial failure. Silently succeeding while one project stayed
        // unguarded is the failure mode this whole file exists to prevent.
        if !failures.isEmpty {
            throw NSError(
                domain: "Whip.CircuitBreaker",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Could not update \(failures.joined(separator: "; "))"]
            )
        }
    }

    private func apply(enabled: Bool, resumeAt: Date, to project: URL) throws {
        let lock = lockURL(for: project)
        if enabled {
            guard FileManager.default.fileExists(atPath: lock.path) else { return }
            try FileManager.default.removeItem(at: lock)
            return
        }

        let temporaryURL = project.appendingPathComponent(".rate_limit_lock.tmp")
        let timestamp = String(Int64(resumeAt.timeIntervalSince1970)) + "\n"
        try timestamp.write(to: temporaryURL, atomically: true, encoding: .utf8)

        if FileManager.default.fileExists(atPath: lock.path) {
            _ = try FileManager.default.replaceItemAt(lock, withItemAt: temporaryURL)
        } else {
            try FileManager.default.moveItem(at: temporaryURL, to: lock)
        }
    }
}
