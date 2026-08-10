// swift-tools-version: 5.9
import PackageDescription

// The app itself is an XcodeGen project (see project.yml). This package exists
// so the decision logic can be built and tested with the Swift toolchain alone
// — no Xcode, which means the tests run in CI and on a machine that only has
// Command Line Tools installed.
//
// `WhipCore` is deliberately Foundation-only. Anything importing SwiftUI,
// AppKit or WidgetKit stays out of it and is exercised by building the app.
let package = Package(
    name: "Whip",
    platforms: [.macOS(.v13)],
    targets: [
        .target(
            name: "WhipCore",
            path: "Sources",
            // The UI and transcript-scanning layers belong to the app target
            // only; they pull in SwiftUI/AppKit/WidgetKit.
            exclude: [
                "App/ClaudeUsageRepository.swift",
                "App/SettingsView.swift",
                "App/UsagePopoverView.swift",
                "App/UsageStore.swift",
                "App/WhipApp.swift",
                "Shared/SnapshotStore.swift",
                "Widget",
            ],
            sources: [
                "Shared/UsageSnapshot.swift",
                "App/LoopFileController.swift",
                "App/OfficialRateLimitState.swift",
                "App/MonitorSettings.swift",
            ]
        ),
        // An executable rather than an XCTest bundle: XCTest ships with Xcode,
        // and requiring Xcode to run the tests would defeat the point.
        .executableTarget(
            name: "WhipCoreTests",
            dependencies: ["WhipCore"],
            path: "Tests"
        ),
    ]
)
