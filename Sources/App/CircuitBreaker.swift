import Foundation

actor CircuitBreaker {
    enum Error: LocalizedError {
        case noProjectDirectory
        var errorDescription: String? { "Choose a project directory in Settings first." }
    }

    private let projectURL: URL?

    init(projectPath: String) {
        projectURL = projectPath.isEmpty ? nil : URL(fileURLWithPath: projectPath, isDirectory: true)
    }

    private var lockURL: URL? { projectURL?.appendingPathComponent(".rate_limit_lock") }

    func isLoopEnabled() -> Bool {
        guard let lockURL else { return true }
        return !FileManager.default.fileExists(atPath: lockURL.path)
    }

    func setLoopEnabled(_ enabled: Bool, resumeAt: Date) throws {
        guard let projectURL, let lockURL else { throw Error.noProjectDirectory }
        if enabled {
            guard FileManager.default.fileExists(atPath: lockURL.path) else { return }
            try FileManager.default.removeItem(at: lockURL)
            return
        }

        let temporaryURL = projectURL.appendingPathComponent(".rate_limit_lock.tmp")
        let timestamp = String(Int64(resumeAt.timeIntervalSince1970)) + "\n"
        try timestamp.write(to: temporaryURL, atomically: true, encoding: .utf8)

        if FileManager.default.fileExists(atPath: lockURL.path) {
            _ = try FileManager.default.replaceItemAt(lockURL, withItemAt: temporaryURL)
        } else {
            try FileManager.default.moveItem(at: temporaryURL, to: lockURL)
        }
    }
}
