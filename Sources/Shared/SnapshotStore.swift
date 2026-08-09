import Foundation

enum SnapshotStore {
    private static let filename = "usage-snapshot.json"
    private static let appGroup = "group.com.arcea.Whip"

    static func write(_ snapshot: UsageSnapshot) throws {
        let url = try snapshotURL(createDirectory: true)
        try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
    }

    static func read() -> UsageSnapshot? {
        guard let url = try? snapshotURL(createDirectory: false),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return try? JSONDecoder().decode(UsageSnapshot.self, from: data)
    }

    private static func snapshotURL(createDirectory: Bool) throws -> URL {
        // Preferred for a signed distribution. The fallback makes local Xcode runs
        // work before an App Group is registered with the developer team.
        let directory = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroup
        ) ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Whip", isDirectory: true)

        if createDirectory {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        return directory.appendingPathComponent(filename)
    }
}
