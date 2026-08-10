import Foundation
@testable import WhipCore

// A tiny harness instead of XCTest, which ships with Xcode. Keeping the tests
// runnable with only the Swift toolchain means CI and a Command Line Tools
// machine run exactly the same suite.

var failures = 0
var checks = 0

func check(_ condition: Bool, _ what: String, detail: @autoclosure () -> String = "") {
    checks += 1
    if condition {
        print("  ok   \(what)")
    } else {
        failures += 1
        let extra = detail()
        print("  FAIL \(what)\(extra.isEmpty ? "" : "\n         \(extra)")")
    }
}

func equal<T: Equatable>(_ got: T, _ want: T, _ what: String) {
    check(got == want, what, detail: "got \(got), want \(want)")
}

func section(_ name: String) { print("\n\(name)") }

// Templates are read from the source tree, so the tests exercise the exact
// files the app bundles rather than a copy that can drift.
let packageRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
let templates = LoopFileController.TemplateSource
    .directory(packageRoot.appendingPathComponent("templates"))

let now = Date(timeIntervalSince1970: 1_800_000_000)
let ahead = now.addingTimeInterval(3600)
let behind = now.addingTimeInterval(-3600)

func state(
    fiveHour: Double,
    reset: Date = ahead,
    weekly: Double? = nil,
    weeklyReset: Date? = nil,
    captured: Date = now
) -> OfficialRateLimitState {
    OfficialRateLimitState(
        fiveHourPercentage: fiveHour,
        fiveHourResetAt: reset,
        sevenDayPercentage: weekly,
        sevenDayResetAt: weeklyReset,
        capturedAt: captured
    )
}

// Each case gets its own empty home, so every test starts from scratch.
func withTemporaryHome(_ body: (URL) throws -> Void) {
    let home = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("whip-tests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: home) }
    do {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try body(home)
    } catch {
        failures += 1
        print("  FAIL threw: \(error)")
    }
}

func writeTelemetry(_ home: URL, percentage: Double, resetAt: Date, capturedAt: Date?, weekly: Double? = nil) throws {
    let directory = home.appendingPathComponent(".claude")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    var object: [String: Any] = [
        "five_hour_used_percentage": percentage,
        "five_hour_resets_at": resetAt.timeIntervalSince1970,
    ]
    if let capturedAt { object["captured_at"] = capturedAt.timeIntervalSince1970 }
    if let weekly {
        object["seven_day_used_percentage"] = weekly
        object["seven_day_resets_at"] = resetAt.addingTimeInterval(86_400).timeIntervalSince1970
    }
    let data = try JSONSerialization.data(withJSONObject: object)
    try data.write(to: directory.appendingPathComponent(OfficialRateLimitState.stateFilename))
}

// MARK: - State decision

section("LoopFileController.decide")

equal(LoopFileController.decide(forcedRest: false, official: nil, now: now).state, .active,
      "no telemetry is active — unknown must not stop work")
equal(LoopFileController.decide(forcedRest: true, official: nil, now: now).state, .resting,
      "forced rest with no telemetry")
equal(LoopFileController.decide(forcedRest: true, official: state(fiveHour: 1), now: now).state, .resting,
      "forced rest overrides plentiful quota")
equal(LoopFileController.decide(forcedRest: false, official: state(fiveHour: 40), now: now).state, .active,
      "40% is active")
equal(LoopFileController.decide(forcedRest: false, official: state(fiveHour: 84.9), now: now).state, .active,
      "just below the threshold is active")
equal(LoopFileController.decide(forcedRest: false, official: state(fiveHour: 85), now: now).state, .resting,
      "exactly at the threshold rests")
equal(LoopFileController.decide(forcedRest: false, official: state(fiveHour: 99), now: now).state, .resting,
      "99% rests")
equal(LoopFileController.decide(forcedRest: false, official: state(fiveHour: 100, reset: behind), now: now).state, .active,
      "an elapsed reset means the window already refilled")
equal(LoopFileController.decide(forcedRest: false,
                                official: state(fiveHour: 10, weekly: 97, weeklyReset: ahead), now: now).state, .resting,
      "weekly quota rests even when the 5-hour window is fine")
equal(LoopFileController.decide(forcedRest: false,
                                official: state(fiveHour: 10, weekly: 94, weeklyReset: ahead), now: now).state, .active,
      "weekly below its own threshold is active")
equal(LoopFileController.decide(forcedRest: false,
                                official: state(fiveHour: 10, weekly: 99, weeklyReset: behind), now: now).state, .active,
      "an elapsed weekly reset does not rest")

check(LoopFileController.decide(forcedRest: false, official: state(fiveHour: 91), now: now)
        .reason.contains("91%"),
      "the reason states the percentage")

// MARK: - Reading telemetry

section("OfficialRateLimitState.read")

withTemporaryHome { home in
    equal(OfficialRateLimitState.read(now: now, home: home).state == nil, true,
          "absent file reads as missing")
    if case .missing = OfficialRateLimitState.read(now: now, home: home) {} else {
        failures += 1; print("  FAIL absent file should be .missing")
    }
}

withTemporaryHome { home in
    try writeTelemetry(home, percentage: 42, resetAt: ahead, capturedAt: now)
    guard case .fresh(let s) = OfficialRateLimitState.read(now: now, home: home) else {
        failures += 1; print("  FAIL just-captured file should be fresh"); return
    }
    equal(s.fiveHourPercentage, 42, "fresh reading carries the percentage")
    equal(OfficialRateLimitState.load(now: now, home: home) != nil, true, "load returns a fresh reading")
}

withTemporaryHome { home in
    // The reported bug: a file written hours ago reported as the current quota.
    let old = now.addingTimeInterval(-7 * 3600)
    try writeTelemetry(home, percentage: 79, resetAt: ahead, capturedAt: old)
    guard case .stale(let s) = OfficialRateLimitState.read(now: now, home: home) else {
        failures += 1; print("  FAIL 7-hour-old file should be stale"); return
    }
    equal(s.fiveHourPercentage, 79, "stale reading still carries its value for display")
    equal(OfficialRateLimitState.load(now: now, home: home) == nil, true,
          "load hides stale data so it cannot be mistaken for live")
    equal(LoopFileController.decide(forcedRest: false,
                                    official: OfficialRateLimitState.load(now: now, home: home),
                                    now: now).state,
          .active,
          "stale telemetry does not rest — that would deadlock the loop")
}

withTemporaryHome { home in
    try writeTelemetry(home, percentage: 50, resetAt: ahead, capturedAt: now.addingTimeInterval(-899))
    check(OfficialRateLimitState.load(now: now, home: home) != nil, "just inside the freshness window")
    try writeTelemetry(home, percentage: 50, resetAt: ahead, capturedAt: now.addingTimeInterval(-901))
    check(OfficialRateLimitState.load(now: now, home: home) == nil, "just outside the freshness window")
}

withTemporaryHome { home in
    try writeTelemetry(home, percentage: 50, resetAt: ahead, capturedAt: nil)
    equal(OfficialRateLimitState.load(now: now, home: home) == nil, true,
          "a file with no captured_at is treated as ancient, not current")
}

// MARK: - Writing the loop file

section("LoopFileController.write")

withTemporaryHome { home in
    // From scratch: no .claude directory at all.
    let destination = home.appendingPathComponent(".claude/loop.md")
    check(!FileManager.default.fileExists(atPath: destination.path), "starting with no loop file")

    let decision = LoopFileController.decide(forcedRest: false, official: state(fiveHour: 20), now: now)
    let wrote = try LoopFileController.write(decision, resumeAt: nil, to: destination, templates: templates)
    equal(wrote, true, "first write creates the file")
    check(FileManager.default.fileExists(atPath: destination.path),
          "the .claude directory is created when missing")

    let contents = try String(contentsOf: destination, encoding: .utf8)
    check(contents.contains("Managed by Whip"), "the file says it is generated")
    check(contents.contains("# Autonomous work loop"), "active body is present")
    check(contents.contains("SUCCESS.md"), "active body points at the success criteria")
    check(contents.contains("MILESTONES.md"), "active body points at the milestones")
    check(contents.contains("gh issue list"), "active body covers GitHub issues")
    check(contents.lowercased().contains("skip"), "active body says to skip what needs the user")
    check(!contents.contains("work_manager"), "no reference to the removed harness")
}

withTemporaryHome { home in
    let destination = home.appendingPathComponent(".claude/loop.md")
    let resting = LoopFileController.decide(forcedRest: false, official: state(fiveHour: 92), now: now)
    _ = try LoopFileController.write(resting, resumeAt: ahead, to: destination, templates: templates)

    let contents = try String(contentsOf: destination, encoding: .utf8)
    check(contents.contains("Loop resting"), "resting body is present")
    check(contents.contains("Stop this tick immediately"), "resting body stops the tick")
    check(contents.contains("92%"), "resting header names the percentage")
    equal(contents.components(separatedBy: "Quota returns at").count - 1, 0,
          "a quota pause does not repeat the reset time it already stated")
    check(!contents.contains("# Autonomous work loop"), "resting file does not also contain the active body")

    let again = try LoopFileController.write(resting, resumeAt: ahead, to: destination, templates: templates)
    equal(again, false, "an unchanged rewrite is skipped so mtime stays stable")

    let active = LoopFileController.decide(forcedRest: false, official: state(fiveHour: 5), now: now)
    let switched = try LoopFileController.write(active, resumeAt: nil, to: destination, templates: templates)
    equal(switched, true, "switching state rewrites")
    let after = try String(contentsOf: destination, encoding: .utf8)
    check(after.contains("# Autonomous work loop"), "state switches back to active after the reset")
    check(!after.contains("Loop resting"), "no resting text left behind")
}

withTemporaryHome { home in
    let destination = home.appendingPathComponent(".claude/loop.md")
    let forced = LoopFileController.decide(forcedRest: true, official: state(fiveHour: 5), now: now)
    _ = try LoopFileController.write(forced, resumeAt: nil, to: destination, templates: templates)
    let contents = try String(contentsOf: destination, encoding: .utf8)
    check(contents.contains("Stop this tick immediately"), "forced rest writes the resting body")
    check(contents.contains("Paused by you"), "forced rest says who paused it")

    // "Paused by you" carries no time, so here the extra line earns its place.
    let destination2 = home.appendingPathComponent(".claude/forced-with-reset.md")
    _ = try LoopFileController.write(forced, resumeAt: ahead, to: destination2, templates: templates)
    let withReset = try String(contentsOf: destination2, encoding: .utf8)
    check(withReset.contains("Quota returns at"),
          "forced rest still states when quota returns, since its reason cannot")
}

// MARK: - Settings

section("MonitorSettings")

func decodeSettings(_ json: String) -> MonitorSettings? {
    try? JSONDecoder().decode(MonitorSettings.self, from: Data(json.utf8))
}

if let decoded = decodeSettings(#"{"claudeProjectsPath":"/tmp/x","tokenLimit":5,"resetHour":4,"pricing":{},"managesLoopFile":false}"#) {
    equal(decoded.claudeProjectsPath, "/tmp/x", "round-trips the transcripts path")
    equal(decoded.tokenLimit, 5, "round-trips the token limit")
    equal(decoded.managesLoopFile, false, "round-trips the manage flag")
} else {
    failures += 1; print("  FAIL complete settings should decode")
}

if let decoded = decodeSettings(#"{"claudeProjectsPath":"/tmp/keepme"}"#) {
    equal(decoded.claudeProjectsPath, "/tmp/keepme",
          "a missing key does not discard the keys that are present")
    equal(decoded.tokenLimit, MonitorSettings.defaults.tokenLimit, "missing fields fall back individually")
    equal(decoded.managesLoopFile, true, "managing the loop file defaults on")
} else {
    failures += 1; print("  FAIL partial settings should still decode")
}

if let decoded = decodeSettings(#"{"claudeProjectsPath":"/tmp/x","projectPath":"/old","projectPaths":["/a"],"tokenLimit":9,"resetHour":3,"pricing":{}}"#) {
    equal(decoded.claudeProjectsPath, "/tmp/x", "keys from removed features are ignored, not fatal")
    equal(decoded.tokenLimit, 9, "surrounding settings survive an obsolete key")
} else {
    failures += 1; print("  FAIL settings with obsolete keys should decode")
}

if let encoded = try? JSONEncoder().encode(MonitorSettings.defaults),
   let text = String(data: encoded, encoding: .utf8) {
    check(!text.contains("projectPath"), "encoding does not reintroduce removed keys")
} else {
    failures += 1; print("  FAIL defaults should encode")
}

// MARK: - Quota age captions

section("UsageSnapshot.QuotaAge")

equal(UsageSnapshot.QuotaAge.live.caption(now: now) == nil, true, "live data needs no caption")
check(UsageSnapshot.QuotaAge.missing.caption(now: now)?.contains("No quota data") == true,
      "missing data says so")
check(UsageSnapshot.QuotaAge.stale(capturedAt: now.addingTimeInterval(-7 * 3600))
        .caption(now: now)?.contains("7h") == true,
      "stale caption reports how old the reading is")
equal(UsageSnapshot.QuotaAge.live.isLive, true, "live is live")
equal(UsageSnapshot.QuotaAge.stale(capturedAt: now).isLive, false, "stale is not live")

// MARK: - Result

print("\n\(checks - failures)/\(checks) checks passed")
if failures > 0 {
    print("\(failures) FAILED")
    exit(1)
}
print("All tests passed.")
