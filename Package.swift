// swift-tools-version: 5.9
import PackageDescription

// The app is an XcodeGen project (project.yml). This package exists so the
// domain layer can be built and tested with the Swift toolchain alone — no
// Xcode, which means the suite runs in CI and on a machine that has only
// Command Line Tools installed.
//
// WhipKit's sources are compiled twice: once here as a library for the tests,
// once by Xcode directly into the app and widget targets. That is deliberate.
// Making it a real package dependency of the app would force ~40 declarations
// public and add package resolution to the Xcode build, to buy a boundary that
// a one-line CI check already enforces:
//
//     ! grep -rlE '^import (SwiftUI|AppKit|WidgetKit)' Sources/WhipKit
//
// WhipKit is Foundation-only. Anything that imports a UI framework belongs in
// Sources/Whip or Sources/WhipWidget.
let package = Package(
    name: "Whip",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "WhipKit", path: "Sources/WhipKit"),
        // An executable rather than an XCTest bundle: XCTest ships with Xcode,
        // and needing Xcode to run the tests would defeat the point.
        .executableTarget(name: "WhipKitTests", dependencies: ["WhipKit"], path: "Tests"),
    ]
)
