import Foundation

/// What build this is, and where it is running from.
///
/// Whip had no answer to "am I running the new version?". A machine
/// accumulated five registered copies — `/Applications`, two Xcode DerivedData
/// builds, and the Debug and Release products under `.build/` — and two of them
/// held enabled login items pointing at development builds, so an old one
/// started at every login no matter what was installed. Reading `Info.plist` by
/// hand was the only way to tell them apart.
///
/// The location matters more than the version string. Two builds routinely
/// share a version; the question that actually resolves the confusion is which
/// copy is running.
enum BuildInfo {
    /// Lets the offscreen renderer (scripts/render-ui.sh) draw this section as
    /// a real installed build. Not used by the app itself.
    ///
    /// Without it the renderer — which is a command-line tool, not a bundle —
    /// reports "— (—)" and its own temp directory, and that goes straight into
    /// the README screenshot as a version row that looks broken.
    struct Preview: Sendable {
        var version: String
        var build: String
        /// nil means "installed", which is the state the README should show.
        var location: String?
    }

    nonisolated(unsafe) static var preview: Preview?

    /// `CFBundleShortVersionString`, or an em dash. Never "Unknown" — a version
    /// row that says Unknown reads as a fault, and a missing key here means a
    /// malformed bundle, not a broken app.
    static var version: String {
        preview?.version ?? string(for: "CFBundleShortVersionString")
    }

    /// `CFBundleVersion`. Distinguishes two builds of the same version, which is
    /// exactly the case this type exists for.
    static var build: String {
        preview?.build ?? string(for: "CFBundleVersion")
    }

    static var displayVersion: String { "\(version) (\(build))" }

    static var bundleURL: URL { Bundle.main.bundleURL.standardizedFileURL }

    /// True when this bundle sits in an Applications directory.
    ///
    /// A login item is only as durable as the path it names, and `~/Applications`
    /// is as durable as `/Applications`. A build directory is not: `make`
    /// deletes it.
    static var isInstalled: Bool {
        if let preview { return preview.location == nil }
        return isApplicationsPath(bundleURL.path)
    }

    /// The decision, separated from the running bundle so it can be tested.
    ///
    /// Compares whole path components rather than raw prefixes: `/ApplicationsOld`
    /// starts with `/Applications` and is not inside it, and neither is another
    /// account whose short name starts the same.
    static func isApplicationsPath(
        _ path: String,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        let userApplications = home.appendingPathComponent("Applications")
            .standardizedFileURL.path
        return path.hasPrefix("/Applications/") || path.hasPrefix(userApplications + "/")
    }

    /// Where this build lives, when that is worth saying — nil when installed.
    ///
    /// Home-relative, like every other path Whip puts on screen. The absolute
    /// form would put the account's short username into screenshots and bug
    /// reports to say something the reader already knows.
    static var locationNote: String? {
        if let preview { return preview.location }
        guard !isInstalled else { return nil }
        return bundleURL.deletingLastPathComponent().path.abbreviatingHomeDirectory()
    }

    private static func string(for key: String) -> String {
        let value = Bundle.main.object(forInfoDictionaryKey: key) as? String
        let trimmed = value?.trimmingCharacters(in: .whitespaces) ?? ""
        return trimmed.isEmpty ? "—" : trimmed
    }
}
