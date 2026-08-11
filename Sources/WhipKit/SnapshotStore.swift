import Foundation

/// The small file the menu-bar app writes and the widget reads.
///
/// **On the App Group and the "access data from other apps" prompt.**
/// A widget extension is sandboxed, so a shared App Group container is the only
/// way it can read anything the app writes. But calling
/// `containerURL(forSecurityApplicationGroupIdentifier:)` touches
/// `~/Library/Group Containers`, which macOS 14+ protects behind the
/// `SystemPolicyAppData` TCC service — the "would like to access data from
/// other apps" dialog.
///
/// This used to say the dialog appears "on every build whose signature has
/// changed", which was wrong and hid a real defect for a release: it returned
/// on every *launch*. Whip is not sandboxed, and macOS requires a
/// non-sandboxed app's group identifier to begin with its team id; ours did
/// not, so the container was never recognised as one this app owned. The
/// installed build also carried `get-task-allow`, and TCC will not hold a
/// grant for a binary that can be attached to. Both are fixed in the build
/// configuration — see project.yml, and docs/specs/t2-app-group-tcc-prompt.md.
///
/// So the group is opt-in. Unless a group identifier is configured in
/// Info.plist, neither the app nor the widget asks for the container at all,
/// and no prompt can appear. The app then writes to its own Application Support
/// directory, which needs no permission. The widget cannot read that — a
/// sandboxed extension has its own container — so without a group the widget
/// shows its placeholder and everything else works.
enum SnapshotStore {
    private static let filename = "usage-snapshot.json"

    /// Read from Info.plist rather than hardcoded, so the identifier lives in
    /// one place (`project.yml`) instead of drifting between source and the two
    /// entitlement files.
    static var appGroupIdentifier: String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "WhipAppGroupIdentifier") as? String,
              !value.trimmingCharacters(in: .whitespaces).isEmpty
        else { return nil }
        return value
    }

    static var isSharingWithWidget: Bool { appGroupIdentifier != nil }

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
        let directory = try containerDirectory()
        if createDirectory {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        return directory.appendingPathComponent(filename)
    }

    private static func containerDirectory() throws -> URL {
        if let identifier = appGroupIdentifier,
           let container = FileManager.default.containerURL(
               forSecurityApplicationGroupIdentifier: identifier
           ) {
            return container
        }

        // The app's own Application Support directory. No TCC prompt: an app
        // reaching into its own container is not "data from other apps".
        return try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: false
        ).appendingPathComponent("Whip", isDirectory: true)
    }
}
