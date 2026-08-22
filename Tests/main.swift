import Foundation
@testable import WhipKit

// A tiny harness instead of XCTest, which ships with Xcode. Keeping the tests
// runnable with only the Swift toolchain means CI and a Command Line Tools
// machine run exactly the same suite.
//
// Fixtures are generated at runtime rather than committed, so every case is
// hermetic and no transcript-shaped file ever lands in the repository.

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

func fail(_ what: String) { checks += 1; failures += 1; print("  FAIL \(what)") }

/// Templates are read from the source tree, so the tests exercise the exact
/// files the app bundles rather than a copy that can drift.
let packageRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent()
let templates = LoopFileController.TemplateSource
    .directory(packageRoot.appendingPathComponent("templates"))

let now = Date(timeIntervalSince1970: 1_800_000_000)
let ahead = now.addingTimeInterval(3600)
let behind = now.addingTimeInterval(-3600)

func state(
    fiveHour: Double, reset: Date = ahead,
    weekly: Double? = nil, weeklyReset: Date? = nil, captured: Date = now
) -> OfficialRateLimitState {
    OfficialRateLimitState(
        fiveHourPercentage: fiveHour, fiveHourResetAt: reset,
        sevenDayPercentage: weekly, sevenDayResetAt: weeklyReset, capturedAt: captured
    )
}

/// Each case gets its own empty directory, so every test starts from scratch.
@discardableResult
func withTemporaryDirectory(_ what: String, _ body: (URL) throws -> Void) -> Bool {
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("whip-tests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    do {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try body(root)
        return true
    } catch {
        fail("\(what) threw: \(error)")
        return false
    }
}

func writeTelemetry(
    _ home: URL, percentage: Double, resetAt: Date, capturedAt: Date?, weekly: Double? = nil
) throws {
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
    try JSONSerialization.data(withJSONObject: object)
        .write(to: directory.appendingPathComponent(OfficialRateLimitState.stateFilename))
}

/// The heartbeat the bridge writes for a session billed through the API.
func writeNoQuota(_ home: URL, capturedAt: Date) throws {
    let directory = home.appendingPathComponent(".claude")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try JSONSerialization.data(withJSONObject: [
        "quota_source": "none",
        "captured_at": capturedAt.timeIntervalSince1970,
    ])
    .write(to: directory.appendingPathComponent(OfficialRateLimitState.stateFilename))
}

section("home-directory abbreviation")

let fakeHome = URL(fileURLWithPath: "/Users/sam")
equal("/Users/sam/.claude/loop.md".abbreviatingHomeDirectory(home: fakeHome), "~/.claude/loop.md",
      "a path under home is abbreviated, so no screenshot carries an account name")
equal("/Users/sam".abbreviatingHomeDirectory(home: fakeHome), "~", "the home directory itself is a tilde")
equal("/Users/samantha/.claude".abbreviatingHomeDirectory(home: fakeHome), "/Users/samantha/.claude",
      "a longer name that merely starts the same is left alone")
equal("/opt/whip".abbreviatingHomeDirectory(home: fakeHome), "/opt/whip",
      "a path outside home is untouched")

// MARK: - Loop state decision

section("LoopFileController.decide")

equal(LoopFileController.decide(forcedRest: false, reading: .missing, now: now).state, .active,
      "no telemetry is active — unknown must not stop work")
equal(LoopFileController.decide(forcedRest: true, reading: .missing, now: now).state, .resting,
      "forced rest with no telemetry")
equal(LoopFileController.decide(forcedRest: true, reading: .fresh(state(fiveHour: 1)), now: now).state, .resting,
      "forced rest overrides plentiful quota")
equal(LoopFileController.decide(forcedRest: false, reading: .fresh(state(fiveHour: 40)), now: now).state, .active,
      "40% is active")
equal(LoopFileController.decide(forcedRest: false, reading: .fresh(state(fiveHour: 84.9)), now: now).state, .active,
      "just below the threshold is active")
equal(LoopFileController.decide(forcedRest: false, reading: .fresh(state(fiveHour: 85)), now: now).state, .resting,
      "exactly at the threshold rests")
equal(LoopFileController.decide(forcedRest: false, reading: .fresh(state(fiveHour: 100, reset: behind)), now: now).state, .active,
      "an elapsed reset means the window already refilled")
equal(LoopFileController.decide(forcedRest: false,
                                reading: .fresh(state(fiveHour: 10, weekly: 97, weeklyReset: ahead)), now: now).state, .resting,
      "weekly quota rests even when the 5-hour window is fine")
equal(LoopFileController.decide(forcedRest: false,
                                reading: .fresh(state(fiveHour: 10, weekly: 94, weeklyReset: ahead)), now: now).state, .active,
      "weekly below its own threshold is active")
equal(LoopFileController.decide(forcedRest: false,
                                reading: .fresh(state(fiveHour: 10, weekly: 99, weeklyReset: behind)), now: now).state, .active,
      "an elapsed weekly reset does not rest")
check(LoopFileController.decide(forcedRest: false, reading: .fresh(state(fiveHour: 40)), now: now)
        .reason.contains("40%"),
      "the working reason states the percentage used, matching the display")

equal(LoopFileController.decide(forcedRest: false, reading: .noQuota(capturedAt: now), now: now).state,
      .active, "no plan quota is active — there is no window to run out of")
check(LoopFileController.decide(forcedRest: false, reading: .noQuota(capturedAt: now), now: now)
        .reason.contains("API billing"),
      "and the loop file says why, rather than claiming the data is missing")
equal(LoopFileController.decide(forcedRest: true, reading: .noQuota(capturedAt: now), now: now).state,
      .resting, "forced rest still overrides it")

// MARK: - Configurable thresholds

section("PauseThresholds")

equal(PauseThresholds(fiveHour: 0, weekly: 95).fiveHour, 10,
      "below the floor clamps up — a 0 threshold would rest forever with nothing on screen to say why")
equal(PauseThresholds(fiveHour: 85, weekly: -1).weekly, 10, "a negative weekly clamps to the floor")
equal(PauseThresholds(fiveHour: 500, weekly: 95).fiveHour, 100, "above 100 clamps down")
equal(PauseThresholds(fiveHour: 100, weekly: 100).fiveHour, 100, "100 is a legitimate choice, not clamped away")
equal(PauseThresholds(fiveHour: .nan, weekly: .infinity), PauseThresholds.defaults,
      "non-finite values fall back rather than propagating into a comparison")
equal(PauseThresholds(fiveHour: 60, weekly: 40).weekly, 40,
      "a weekly threshold below the 5-hour one is allowed — the two are independent")

check(PauseThresholds(fiveHour: 70, weekly: 40).ruleSentence.contains("70%")
        && PauseThresholds(fiveHour: 70, weekly: 40).ruleSentence.contains("40%"),
      "the rule sentence quotes both configured values")

if let decoded = try? JSONDecoder().decode(
    PauseThresholds.self, from: Data(#"{"fiveHour":3,"weekly":250}"#.utf8)) {
    equal(decoded, PauseThresholds(fiveHour: 10, weekly: 100),
          "decoding clamps too — the settings blob is hand-editable")
} else {
    fail("out-of-range thresholds decode")
}
if let partial = try? JSONDecoder().decode(
    PauseThresholds.self, from: Data(#"{"fiveHour":60}"#.utf8)) {
    equal(partial, PauseThresholds(fiveHour: 60, weekly: 95),
          "one missing key falls back on its own, without reverting the other")
} else {
    fail("a partial thresholds object decodes")
}

// The regression MonitorSettings.init(from:) exists for: one absent key must
// not revert the settings that are present.
if let partial = decodeSettings(#"{"claudeProjectsPath":"/tmp/x","managesLoopFile":false}"#) {
    equal(partial.pauseThresholds, PauseThresholds.defaults,
          "a settings object with no thresholds key gets the defaults")
    equal(partial.managesLoopFile, false, "and does not lose the settings it did carry")
} else {
    fail("a settings object without thresholds decodes")
}

var customised = MonitorSettings.defaults
customised.pauseThresholds = PauseThresholds(fiveHour: 55, weekly: 65)
if let data = try? JSONEncoder().encode(customised),
   let round = try? JSONDecoder().decode(MonitorSettings.self, from: data) {
    equal(round.pauseThresholds, customised.pauseThresholds, "thresholds survive a settings round trip")
} else {
    fail("settings with custom thresholds round-trip")
}

section("LoopFileController.decide honours the configured thresholds")

let low = PauseThresholds(fiveHour: 50, weekly: 95)
equal(LoopFileController.decide(forcedRest: false, reading: .fresh(state(fiveHour: 60)),
                                thresholds: low, now: now).state, .resting,
      "60% rests at a 50% threshold, where the default would keep working")
equal(LoopFileController.decide(forcedRest: false, reading: .fresh(state(fiveHour: 60)),
                                now: now).state, .active,
      "and the same reading is active at the default, so the threshold is what moved it")

let everyToken = PauseThresholds(fiveHour: 100, weekly: 100)
equal(LoopFileController.decide(forcedRest: false, reading: .fresh(state(fiveHour: 99)),
                                thresholds: everyToken, now: now).state, .active,
      "at 100 the loop works until the window is genuinely spent")
equal(LoopFileController.decide(forcedRest: false, reading: .fresh(state(fiveHour: 100)),
                                thresholds: everyToken, now: now).state, .resting,
      "and 100% still rests — the comparison is >=, which is what makes 100 usable")

equal(LoopFileController.decide(
        forcedRest: false,
        reading: .fresh(state(fiveHour: 10, weekly: 50, weeklyReset: ahead)),
        thresholds: PauseThresholds(fiveHour: 85, weekly: 40), now: now).state, .resting,
      "the weekly threshold moves independently of the 5-hour one")

// The stale path is the one most easily missed when threading a new parameter
// through, and it is the path that holds a rest across a whole window.
equal(LoopFileController.decide(
        forcedRest: false,
        reading: .stale(state(fiveHour: 60, captured: now.addingTimeInterval(-1200))),
        thresholds: low, now: now).state, .resting,
      "a custom threshold applies to a stale reading too, not only a fresh one")

section("The loop file states the rule, not just the measurement")

check(LoopFileController.decide(forcedRest: false, reading: .fresh(state(fiveHour: 40)),
                                thresholds: low, now: now).rule?.contains("50%") == true,
      "a working decision carries the rule, so Claude can see how much runway is left")
check(LoopFileController.decide(forcedRest: false, reading: .fresh(state(fiveHour: 60)),
                                thresholds: low, now: now).rule?.contains("50%") == true,
      "and so does a resting one")
equal(LoopFileController.decide(forcedRest: true, reading: .fresh(state(fiveHour: 10)),
                                thresholds: low, now: now).rule, nil,
      "a forced rest states no rule — it was the switch, not a percentage")
equal(LoopFileController.decide(forcedRest: false, reading: .noQuota(capturedAt: now),
                                thresholds: low, now: now).rule, nil,
      "and neither does an account with no window the rule could ever fire on")

withTemporaryDirectory("the rule reaches the file") { home in
    let destination = home.appendingPathComponent(".claude/loop.md")
    let working = LoopFileController.decide(forcedRest: false, reading: .fresh(state(fiveHour: 40)),
                                            thresholds: low, now: now)
    _ = try LoopFileController.write(working, resumeAt: nil, to: destination, templates: templates)
    let contents = try String(contentsOf: destination, encoding: .utf8)
    check(contents.contains("50%") && contents.contains("95%"),
          "the file quotes both configured values, not the defaults")

    // No window to cross, so no rule to state — the same reason Settings drops
    // the sentence for these accounts.
    let noQuota = LoopFileController.decide(forcedRest: false, reading: .noQuota(capturedAt: now),
                                            thresholds: low, now: now)
    _ = try LoopFileController.write(noQuota, resumeAt: nil, to: destination, templates: templates)
    check(!(try String(contentsOf: destination, encoding: .utf8)).contains("rests the loop at"),
          "and states no rule for an account that has no window to cross")
}

// MARK: - Reading telemetry

section("OfficialRateLimitState.read")

withTemporaryDirectory("missing telemetry") { home in
    if case .missing = OfficialRateLimitState.read(now: now, home: home) {
        check(true, "absent file reads as missing")
    } else {
        fail("absent file should be .missing")
    }
}

withTemporaryDirectory("fresh telemetry") { home in
    try writeTelemetry(home, percentage: 42, resetAt: ahead, capturedAt: now)
    guard case .fresh(let s) = OfficialRateLimitState.read(now: now, home: home) else {
        return fail("just-captured file should be fresh")
    }
    equal(s.fiveHourPercentage, 42, "fresh reading carries the percentage")
    check(OfficialRateLimitState.load(now: now, home: home) != nil, "load returns a fresh reading")
}

withTemporaryDirectory("stale telemetry") { home in
    // The reported bug: a file written hours ago reported as the current quota.
    try writeTelemetry(home, percentage: 79, resetAt: ahead, capturedAt: now.addingTimeInterval(-7 * 3600))
    guard case .stale(let s) = OfficialRateLimitState.read(now: now, home: home) else {
        return fail("7-hour-old file should be stale")
    }
    equal(s.fiveHourPercentage, 79, "stale reading still carries its value for display")
    check(OfficialRateLimitState.load(now: now, home: home) == nil,
          "load hides stale data so it cannot be mistaken for live")
    equal(LoopFileController.decide(
        forcedRest: false, reading: OfficialRateLimitState.read(now: now, home: home), now: now).state,
          .active, "a stale reading below the threshold works — it is a floor, not a verdict")
}

section("holding a rest through a spent window")

// The loop used to resume 15 minutes after Claude went quiet, with the window
// still spent, because a stale reading was discarded entirely. Within one
// window usage only rises, so an old reading is a lower bound on now: 100%
// twenty minutes ago cannot have become 40%.
func held(_ percentage: Double, ago: TimeInterval, resetIn: TimeInterval,
          weekly: Double? = nil, weeklyResetIn: TimeInterval? = nil) -> OfficialRateLimitState.Reading {
    .stale(OfficialRateLimitState(
        fiveHourPercentage: percentage,
        fiveHourResetAt: now.addingTimeInterval(resetIn),
        sevenDayPercentage: weekly,
        sevenDayResetAt: weeklyResetIn.map { now.addingTimeInterval($0) },
        capturedAt: now.addingTimeInterval(-ago)
    ))
}

let holding = LoopFileController.decide(
    forcedRest: false, reading: held(100, ago: 20 * 60, resetIn: 40 * 60), now: now)
equal(holding.state, .resting, "a spent window keeps resting while it is still spent")
check(holding.reason.contains("20m ago"), "and the reason dates the figure rather than implying it is current")
check(holding.reasonStatesResetTime, "the reason names the resume time, so the header does not repeat it")

equal(LoopFileController.decide(
    forcedRest: false, reading: held(100, ago: 90 * 60, resetIn: -60), now: now).state, .active,
      "once the window it named has passed, the hold ends")
equal(LoopFileController.decide(
    forcedRest: false, reading: held(20, ago: 20 * 60, resetIn: 40 * 60), now: now).state, .active,
      "a stale reading below the threshold never rests")
equal(LoopFileController.decide(
    forcedRest: false, reading: held(100, ago: 5 * 3600 + 1, resetIn: 40 * 60), now: now).state, .active,
      "a nonsense reset instant cannot pin the loop past one window")
equal(LoopFileController.decide(
    forcedRest: true, reading: held(20, ago: 20 * 60, resetIn: 40 * 60), now: now).state, .resting,
      "forced rest still wins")

let weeklyHold = LoopFileController.decide(
    forcedRest: false,
    reading: held(10, ago: 30 * 60, resetIn: 40 * 60, weekly: 97, weeklyResetIn: 3 * 86_400),
    now: now)
equal(weeklyHold.state, .resting, "a spent weekly window holds too")
check(weeklyHold.reason.contains("Weekly"), "and says which window it is holding for")
equal(LoopFileController.decide(
    forcedRest: false,
    reading: held(10, ago: 8 * 86_400, resetIn: 40 * 60, weekly: 97, weeklyResetIn: 3 * 86_400),
    now: now).state, .active,
      "beyond a week even a weekly hold expires")

withTemporaryDirectory("freshness boundary") { home in
    try writeTelemetry(home, percentage: 50, resetAt: ahead, capturedAt: now.addingTimeInterval(-899))
    check(OfficialRateLimitState.load(now: now, home: home) != nil, "just inside the freshness window")
    try writeTelemetry(home, percentage: 50, resetAt: ahead, capturedAt: now.addingTimeInterval(-901))
    check(OfficialRateLimitState.load(now: now, home: home) == nil, "just outside the freshness window")
}

withTemporaryDirectory("fresh capture of a finished window") { home in
    // Observed in the wild: Claude Code reported 96% used alongside a reset
    // instant 75 minutes in the past. The capture is seconds old, but the
    // window it measured has ended, so the percentage describes something that
    // no longer exists. Printing it produced "96% — working", which reads as a
    // contradiction and was the remaining source of the flapping display.
    try writeTelemetry(home, percentage: 96, resetAt: behind, capturedAt: now)
    guard case .fresh(let s) = OfficialRateLimitState.read(now: now, home: home) else {
        return fail("a fresh capture stays usable even when its reset has elapsed")
    }
    equal(s.fiveHourPercentage, 96, "the percentage is still reported")
    equal(LoopFileController.decide(
        forcedRest: false, reading: OfficialRateLimitState.read(now: now, home: home), now: now).state,
          .active, "an elapsed window means work may continue")

    // M6 kept displaying the percentage here and hid only the reset instant, on
    // the grounds that the reset was the untrustworthy part. That was half
    // right: both arrived together and describe the same finished window, so
    // trusting one and not the other left the menu bar reading a confident
    // "100%" for a window that ended half an hour earlier. The percentage is
    // now withheld too, and the surfaces say what they are waiting for.
    let engine = UsageEngine(home: home, templates: templates, now: { now })
    var settings = MonitorSettings.defaults
    settings.managesLoopFile = false
    let refreshed = engine.refresh(.init(
        settings: settings, forcedRest: false, estimate: nil, previousLoopState: nil))
    equal(refreshed.snapshot.quotaAge, .rolledOver, "the reading is current but its window is not")
    check(refreshed.snapshot.quotaFraction == nil, "so no percentage is displayed")
    check(refreshed.snapshot.resetAt == nil, "and a reset already in the past is not shown as one")
    check(refreshed.snapshot.quotaAge.caption() == nil, "nothing is flagged as a fault")
    check(refreshed.snapshot.quotaAge.note?.contains("rolled over") == true,
          "the surfaces are told what they are waiting for")
}

withTemporaryDirectory("a finished 5-hour window does not blank the weekly one") { home in
    // The two windows expire independently. Collapsing them meant a rolled-over
    // 5-hour reading took a perfectly current weekly figure down with it.
    try writeTelemetry(home, percentage: 96, resetAt: behind, capturedAt: now, weekly: 40)
    let engine = UsageEngine(home: home, templates: templates, now: { now })
    var settings = MonitorSettings.defaults
    settings.managesLoopFile = false
    let refreshed = engine.refresh(.init(
        settings: settings, forcedRest: false, estimate: nil, previousLoopState: nil))
    check(refreshed.snapshot.quotaFraction == nil, "the spent 5-hour figure is withheld")
    equal(refreshed.snapshot.officialWeeklyUsagePercentage, 40, "the weekly figure survives")
}

withTemporaryDirectory("a session with no plan quota") { home in
    try writeNoQuota(home, capturedAt: now)
    if case .noQuota(let capturedAt) = OfficialRateLimitState.read(now: now, home: home) {
        equal(capturedAt, now, "a no-quota heartbeat reads as such, carrying its capture time")
    } else {
        fail("a quota_source of none should read as .noQuota")
    }
    equal(OfficialRateLimitState.read(now: now, home: home).age(now: now), .noQuota,
          "and reports an age the surfaces can render without a warning")
    check(OfficialRateLimitState.load(now: now, home: home) == nil,
          "it is not a measurement, so the loop decision never sees it as one")
}

withTemporaryDirectory("an aged no-quota heartbeat") { home in
    // It said something true about a session that was running then. It says
    // nothing about now, so it must expire into ignorance rather than persist.
    try writeNoQuota(home, capturedAt: now.addingTimeInterval(-901))
    if case .missing = OfficialRateLimitState.read(now: now, home: home) {
        check(true, "past the freshness limit it is missing, not still 'no quota'")
    } else {
        fail("a stale no-quota heartbeat should read as .missing")
    }
}

withTemporaryDirectory("a file predating quota_source") { home in
    // Every file written by an older bridge lacks the field and holds a real
    // reading. Absence has to keep meaning subscription, or an upgrade would
    // silently reclassify every existing user as API-billed.
    try writeTelemetry(home, percentage: 42, resetAt: ahead, capturedAt: now)
    guard case .fresh(let state) = OfficialRateLimitState.read(now: now, home: home) else {
        return fail("a file with no quota_source should still read as fresh")
    }
    equal(state.fiveHourPercentage, 42, "and its percentage is unchanged")
}

withTemporaryDirectory("no captured_at") { home in
    try writeTelemetry(home, percentage: 50, resetAt: ahead, capturedAt: nil)
    check(OfficialRateLimitState.load(now: now, home: home) == nil,
          "a file with no captured_at is treated as ancient, not current")
}

withTemporaryDirectory("non-numeric telemetry") { home in
    // The bridge writes JSON; a string where a number belongs must not be
    // coerced into a percentage.
    let directory = home.appendingPathComponent(".claude")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try #"{"five_hour_used_percentage":"91","five_hour_resets_at":1900000000,"captured_at":1800000000}"#
        .write(to: directory.appendingPathComponent(OfficialRateLimitState.stateFilename),
               atomically: true, encoding: .utf8)
    if case .missing = OfficialRateLimitState.read(now: now, home: home) {
        check(true, "a string percentage is rejected rather than coerced")
    } else {
        fail("a string percentage should not parse")
    }
}

// MARK: - Writing the loop file

section("LoopFileController.write")

withTemporaryDirectory("first write") { home in
    let destination = home.appendingPathComponent(".claude/loop.md")
    check(!FileManager.default.fileExists(atPath: destination.path), "starting with no loop file")

    let decision = LoopFileController.decide(forcedRest: false, reading: .fresh(state(fiveHour: 20)), now: now)
    equal(try LoopFileController.write(decision, resumeAt: nil, to: destination, templates: templates),
          true, "first write creates the file")
    check(FileManager.default.fileExists(atPath: destination.path),
          "the .claude directory is created when missing")

    let contents = try String(contentsOf: destination, encoding: .utf8)
    check(contents.contains(LoopFileController.managedMarker), "the file says it is generated")
    check(contents.contains("# Autonomous work loop"), "active body is present")
    check(contents.contains("status:queued"), "active body builds only what a label signalled")
    check(contents.contains("needs:decision"), "active body hands questions back as labels")
    check(contents.contains("Never close an issue"), "closing stays the author's decision")
    check(contents.contains("gh pr list"), "active body covers open pull requests")
    check(contents.contains("Invent nothing"),
          "active body refuses work no tree, PR or label asked for")
    check(contents.lowercased().contains("skip"), "active body says to skip what needs the user")
    check(LoopFileController.isManagedByWhip(at: destination), "a written file is recognised as managed")
}

withTemporaryDirectory("state transitions") { home in
    let destination = home.appendingPathComponent(".claude/loop.md")
    let resting = LoopFileController.decide(forcedRest: false, reading: .fresh(state(fiveHour: 92)), now: now)
    _ = try LoopFileController.write(resting, resumeAt: ahead, to: destination, templates: templates)

    var contents = try String(contentsOf: destination, encoding: .utf8)
    check(contents.contains("Loop resting"), "resting body is present")
    check(contents.contains("do not read files"), "resting body stops the tick's work")
    check(contents.contains("Keep the loop scheduled"),
          "resting body keeps the loop scheduled — a rest that drops the schedule is a stop")
    check(contents.contains("Never cancel"), "resting body forbids ending the loop over quota")
    check(contents.contains("92%"), "resting header names the percentage")
    check(contents.contains("already passed, ignore this file"),
          "resting body self-heals if Whip is not running to rewrite it")
    check(!contents.contains("# Autonomous work loop"), "resting file has no active body")
    equal(contents.components(separatedBy: "Quota returns at").count - 1, 0,
          "a quota pause does not repeat the reset time it already stated")

    equal(try LoopFileController.write(resting, resumeAt: ahead, to: destination, templates: templates),
          false, "an unchanged rewrite is skipped so mtime stays stable")

    let active = LoopFileController.decide(forcedRest: false, reading: .fresh(state(fiveHour: 5)), now: now)
    equal(try LoopFileController.write(active, resumeAt: nil, to: destination, templates: templates),
          true, "switching state rewrites")
    contents = try String(contentsOf: destination, encoding: .utf8)
    check(contents.contains("# Autonomous work loop"), "state switches back to active after the reset")
    check(!contents.contains("Loop resting"), "no resting text left behind")
}

withTemporaryDirectory("forced rest") { home in
    let destination = home.appendingPathComponent(".claude/loop.md")
    let forced = LoopFileController.decide(forcedRest: true, reading: .fresh(state(fiveHour: 5)), now: now)
    _ = try LoopFileController.write(forced, resumeAt: ahead, to: destination, templates: templates)
    let contents = try String(contentsOf: destination, encoding: .utf8)
    check(contents.contains("Keep the loop scheduled"), "forced rest writes the resting body")
    check(contents.contains("Paused by you"), "forced rest says who paused it")
    check(contents.contains("Quota returns at"),
          "forced rest still states when quota returns, since its reason cannot")
}

withTemporaryDirectory("symlinked loop file") { home in
    // Anyone keeping ~/.claude in a dotfiles manager has a symlink here.
    // fileExists follows it and reports true, but replaceItemAt throws on the
    // link itself — which meant a permanent write failure every 15 seconds.
    let real = home.appendingPathComponent("real-loop.md")
    try "old contents".write(to: real, atomically: true, encoding: .utf8)
    let link = home.appendingPathComponent("loop.md")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

    let decision = LoopFileController.decide(forcedRest: false, reading: .fresh(state(fiveHour: 10)), now: now)
    equal(try LoopFileController.write(decision, resumeAt: nil, to: link, templates: templates),
          true, "writing through a symlink succeeds")
    let written = try String(contentsOf: real, encoding: .utf8)
    check(written.contains("# Autonomous work loop"), "the symlink target received the content")
    var isDirectory: ObjCBool = false
    check(FileManager.default.fileExists(atPath: link.path, isDirectory: &isDirectory),
          "the symlink still exists afterwards")
    let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: home.path))?
        .filter { $0.hasPrefix(".loop.md.whip-") } ?? []
    equal(leftovers.count, 0, "no temporary file is left behind")
}

withTemporaryDirectory("directory in the way") { home in
    let destination = home.appendingPathComponent("loop.md")
    try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
    let canary = destination.appendingPathComponent("keep-me.txt")
    try "important".write(to: canary, atomically: true, encoding: .utf8)

    let decision = LoopFileController.decide(forcedRest: false, reading: .fresh(state(fiveHour: 10)), now: now)
    do {
        _ = try LoopFileController.write(decision, resumeAt: nil, to: destination, templates: templates)
        fail("writing over a directory should throw, not delete it")
    } catch {
        check(true, "writing over a directory throws")
    }
    check(FileManager.default.fileExists(atPath: canary.path),
          "the directory's contents survive — replaceItemAt would have deleted them")
}

withTemporaryDirectory("missing template") { home in
    let decision = LoopFileController.decide(forcedRest: false, reading: .missing, now: now)
    do {
        _ = try LoopFileController.write(
            decision, resumeAt: nil,
            to: home.appendingPathComponent("loop.md"),
            templates: .directory(home.appendingPathComponent("nowhere")))
        fail("a missing template should throw")
    } catch {
        check(error is WhipError, "a missing template throws a typed WhipError")
    }
}

// MARK: - Transcript scanning

section("ClaudeUsageRepository")

/// One transcript row in Claude Code's shape.
func row(model: String, input: Int, output: Int, at timestamp: String, requestId: String? = nil) -> String {
    var message: [String: Any] = [
        "model": model,
        "usage": ["input_tokens": input, "output_tokens": output],
    ]
    message["id"] = requestId.map { "msg-\($0)" } ?? UUID().uuidString
    var object: [String: Any] = ["message": message, "timestamp": timestamp]
    if let requestId { object["requestId"] = requestId }
    let data = try! JSONSerialization.data(withJSONObject: object)
    return String(data: data, encoding: .utf8)!
}

func repository(_ projects: URL, at instant: Date, windowStart: Date? = nil) -> ClaudeUsageRepository {
    var settings = MonitorSettings.defaults
    settings.claudeProjectsPath = projects.path
    return ClaudeUsageRepository(
        settings: settings,
        windowStart: windowStart ?? instant.addingTimeInterval(-ClaudeUsageRepository.windowLength),
        now: { instant }
    )
}

let scanInstant = ISO8601DateFormatter().date(from: "2026-08-10T12:00:00Z")!

withTemporaryDirectory("transcript parsing") { root in
    let projects = root.appendingPathComponent("projects")
    try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
    let lines = [
        // Both timestamp shapes: trying only one silently dropped every row of
        // the other kind, and a dropped row looks exactly like no usage.
        row(model: "claude-sonnet-4-5-20250929", input: 100, output: 50,
            at: "2026-08-10T11:00:00.123Z", requestId: "a"),
        row(model: "claude-opus-4-6", input: 10, output: 5,
            at: "2026-08-10T11:05:00Z", requestId: "b"),
        // Duplicate requestId — a streamed response repeated.
        row(model: "claude-sonnet-4-5-20250929", input: 100, output: 50,
            at: "2026-08-10T11:00:00.123Z", requestId: "a"),
        // Outside the window (before 03:00 today).
        row(model: "claude-sonnet-4-5", input: 999, output: 999,
            at: "2026-08-10T01:00:00Z", requestId: "c"),
        // A model with no price entry.
        row(model: "some-other-model", input: 1000, output: 0,
            at: "2026-08-10T11:30:00Z", requestId: "d"),
        "this line is not json at all",
    ]
    try lines.joined(separator: "\n")
        .write(to: projects.appendingPathComponent("session.jsonl"), atomically: true, encoding: .utf8)

    let estimate = try repository(projects, at: scanInstant).estimate()
    equal(estimate.messages, 3, "duplicate requestId is counted once, out-of-window row dropped")
    equal(estimate.tokens, 100 + 50 + 10 + 5 + 1000, "tokens sum over in-window, deduplicated rows")
    equal(estimate.unpricedTokens, 1000, "tokens from an unpriced model are reported, not silently free")
    check(estimate.costUSD > 0, "a priced model produces a cost")
    equal(estimate.rowsUnparseable, 1, "an unparseable line is counted, not fatal")
}

withTemporaryDirectory("unreadable transcript") { root in
    let projects = root.appendingPathComponent("projects")
    try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
    try row(model: "claude-sonnet-4-5", input: 7, output: 3, at: "2026-08-10T11:00:00Z", requestId: "ok")
        .write(to: projects.appendingPathComponent("good.jsonl"), atomically: true, encoding: .utf8)
    // Invalid UTF-8: one bad file used to abort the whole scan, zeroing
    // tokens, cost and the widget.
    try Data([0xFF, 0xFE, 0x00, 0x01])
        .write(to: projects.appendingPathComponent("bad.jsonl"))

    let estimate = try repository(projects, at: scanInstant).estimate()
    equal(estimate.tokens, 10, "a good file is still counted alongside an unreadable one")
    check(estimate.filesSkipped >= 1 || estimate.rowsUnparseable >= 1,
          "the unreadable file is accounted for rather than aborting the scan")
}

withTemporaryDirectory("missing transcripts directory") { root in
    do {
        _ = try repository(root.appendingPathComponent("nope"), at: scanInstant).estimate()
        fail("a missing transcripts directory should throw")
    } catch let error as WhipError {
        check(error.recoverySuggestion?.isEmpty == false,
              "the error tells the user how to fix it")
    }
}

section("Estimate window")

withTemporaryDirectory("window follows the real quota") { root in
    let projects = root.appendingPathComponent("projects")
    try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
    // Inside the 5-hour window, and well outside it.
    try [
        row(model: "claude-sonnet-4-5", input: 10, output: 0, at: "2026-08-10T11:00:00Z", requestId: "in"),
        row(model: "claude-sonnet-4-5", input: 999, output: 0, at: "2026-08-10T05:00:00Z", requestId: "out"),
    ].joined(separator: "\n")
        .write(to: projects.appendingPathComponent("s.jsonl"), atomically: true, encoding: .utf8)

    let rolling = try repository(projects, at: scanInstant).estimate()
    equal(rolling.tokens, 10, "the default window is the last five hours")

    // A known reset pins the window to the same period the quota covers.
    let reset = scanInstant.addingTimeInterval(1800)
    let pinned = try repository(
        projects, at: scanInstant,
        windowStart: reset.addingTimeInterval(-ClaudeUsageRepository.windowLength)
    ).estimate()
    equal(pinned.tokens, 10, "a pinned window covers the same rows")
    equal(pinned.windowStart, reset.addingTimeInterval(-ClaudeUsageRepository.windowLength),
          "the window start is the one supplied, not an invented hour")
}

// MARK: - Settings

section("MonitorSettings")

func decodeSettings(_ json: String) -> MonitorSettings? {
    try? JSONDecoder().decode(MonitorSettings.self, from: Data(json.utf8))
}

if let decoded = decodeSettings(#"{"claudeProjectsPath":"/tmp/x","pricing":{},"managesLoopFile":false}"#) {
    equal(decoded.claudeProjectsPath, "/tmp/x", "round-trips the transcripts path")
    equal(decoded.managesLoopFile, false, "round-trips the manage flag")
} else {
    fail("complete settings should decode")
}

if let decoded = decodeSettings(#"{"claudeProjectsPath":"/tmp/keepme"}"#) {
    equal(decoded.claudeProjectsPath, "/tmp/keepme", "a missing key does not discard the keys present")
    equal(decoded.managesLoopFile, true, "managing the loop file defaults on")
    check(!decoded.pricing.isEmpty, "missing fields fall back individually")
} else {
    fail("partial settings should still decode")
}

if let decoded = decodeSettings(#"{"claudeProjectsPath":"/tmp/x","projectPath":"/old","tokenLimit":5,"resetHour":9}"#) {
    equal(decoded.claudeProjectsPath, "/tmp/x", "keys from removed features are ignored, not fatal")
} else {
    fail("settings with obsolete keys should decode")
}

if let encoded = try? JSONEncoder().encode(MonitorSettings.defaults),
   let text = String(data: encoded, encoding: .utf8) {
    check(!text.contains("projectPath") && !text.contains("tokenLimit") && !text.contains("resetHour"),
          "encoding does not reintroduce removed keys")
} else {
    fail("defaults should encode")
}

section("Model pricing")

let pricing = MonitorSettings.defaults
check(pricing.price(forModel: "claude-sonnet-4-5-20250929") != nil, "current sonnet naming is priced")
check(pricing.price(forModel: "claude-3-5-sonnet-20241022") != nil, "older sonnet naming is priced")
check(pricing.price(forModel: "claude-3-opus-20240229") != nil, "older opus naming is priced")
check(pricing.price(forModel: "gpt-4o") == nil, "an unknown model has no price")
// Dictionary order is unspecified, so an unordered first(where:) would pick a
// different price between launches.
var overlapping = MonitorSettings.defaults
overlapping.pricing["claude-sonnet-4-5"] = ModelPrice(
    inputPerMillion: 99, outputPerMillion: 99, cacheWritePerMillion: 99, cacheReadPerMillion: 99)
equal(overlapping.price(forModel: "claude-sonnet-4-5-20250929")?.inputPerMillion, 99,
      "the longest matching key wins, deterministically")

// MARK: - Snapshot

section("UsageSnapshot")

var snapshot = UsageSnapshot()
snapshot.tokens = 250

// The reported flapping: a stale reading fell back to the local estimate,
// which counts every token in the window against an arbitrary reference and so
// clamps to 100% on any normal day. The two must never share a display.
check(snapshot.quotaFraction == nil, "no quota fraction without a live official reading")
snapshot.tokens = 65_318_476
check(snapshot.quotaFraction == nil,
      "a huge token count still yields no quota fraction — this was the 96%/100% flap")
check(snapshot.resetAt == nil, "and no invented reset time — this was the jumping reset")

snapshot.officialUsagePercentage = 91
equal(snapshot.quotaFraction, 0.91, "an official percentage is converted from 0-100 to 0-1")
equal(snapshot.quotaFraction.map { Int(($0 * 100).rounded()) }, 91,
      "the display figure is the percentage used")
snapshot.officialUsagePercentage = 140
equal(snapshot.quotaFraction, 1, "an over-100 percentage clamps to full")
snapshot.officialUsagePercentage = -5
equal(snapshot.quotaFraction, 0, "a negative percentage clamps to empty")
snapshot.officialUsagePercentage = nil

// A time appears only once the budget is spent and the loop is paused. It is
// never shown in place of a usage figure while there is anything left.
snapshot.officialUsagePercentage = 100
snapshot.loopState = .resting
snapshot.resetAt = now.addingTimeInterval(3600)
check(snapshot.menuBarText(now: now).contains(":"),
      "paused and exhausted shows the reset time")
snapshot.loopState = .active
equal(snapshot.menuBarText(now: now), "100%", "working shows the usage figure")
snapshot.officialUsagePercentage = 38
equal(snapshot.menuBarText(now: now), "38%", "the figure is the percentage used")
snapshot.loopState = .resting
snapshot.resetAt = nil
equal(snapshot.menuBarText(now: now), "38%",
      "resting without a known reset shows usage, never a blank time")
snapshot.loopState = .active
snapshot.officialUsagePercentage = nil
equal(snapshot.menuBarText(now: now), "—", "no live reading shows an em dash, not an invented number")
// The ring draws the week as a second arc, so the fraction has to obey the same
// rule as the 5-hour one: derived from the weekly figure or from nothing.
check(snapshot.weeklyFraction == nil, "no weekly figure means no weekly arc")
snapshot.officialWeeklyUsagePercentage = 36
equal(snapshot.weeklyFraction, 0.36, "the weekly fraction is the weekly percentage")
snapshot.officialWeeklyUsagePercentage = 140
equal(snapshot.weeklyFraction, 1, "and is clamped, so a ring cannot overdraw itself")
snapshot.officialWeeklyUsagePercentage = nil

// The week's horizon. A percentage without one cannot be read: 58% of the week
// means nothing until you know whether it refills in two hours or five days.
equal(snapshot.weeklyResetText(now: now), nil,
      "no weekly window means no reset text — hidden rather than dashed")
snapshot.officialWeeklyResetAt = now.addingTimeInterval(3 * 3600)
check(snapshot.weeklyResetText(now: now)?.contains(":") == true,
      "a reset later today is just a time")
equal(snapshot.weeklyResetText(now: now)?.contains(","), false,
      "with no date part, which would be noise for today")
snapshot.officialWeeklyResetAt = now.addingTimeInterval(3 * 86_400)
if let text = snapshot.weeklyResetText(now: now) {
    check(text.contains(":") && text.count > 5,
          "a reset days out carries its weekday — a bare time would read as this afternoon",
          detail: "got \(text)")
} else {
    fail("a weekly reset days out produces text")
}
snapshot.officialWeeklyResetAt = nil

snapshot.quotaAge = .noQuota
equal(snapshot.menuBarText(now: now), "",
      "no plan quota shows the mark alone — an em dash would read as a failed reading")
snapshot.quotaAge = .missing

// A snapshot written by one build is decoded by the widget from another.
snapshot.quotaAge = .stale(capturedAt: now)
snapshot.loopState = .resting
if let data = try? JSONEncoder().encode(snapshot),
   let restored = try? JSONDecoder().decode(UsageSnapshot.self, from: data) {
    equal(restored.loopState, .resting, "loop state survives a Codable round-trip")
    equal(restored.quotaAge, .stale(capturedAt: now), "quota age and its payload survive a round-trip")
} else {
    fail("a snapshot should round-trip through Codable")
}

section("QuotaAge captions")

check(UsageSnapshot.QuotaAge.live.caption(now: now) == nil, "live data needs no caption")
check(UsageSnapshot.QuotaAge.noQuota.caption(now: now) == nil,
      "no plan quota is a fact, not a fault — it gets no warning caption")
check(UsageSnapshot.QuotaAge.missing.caption(now: now)?.contains("No quota data") == true,
      "missing data says so")
check(UsageSnapshot.QuotaAge.stale(capturedAt: now.addingTimeInterval(-7 * 3600))
        .caption(now: now)?.contains("7h") == true, "stale caption reports how old the reading is")
equal(UsageSnapshot.QuotaAge.elapsed(since: now, now: now), "0s", "a zero age reads as seconds, not '1m'")
equal(UsageSnapshot.QuotaAge.elapsed(since: now.addingTimeInterval(-23 * 3600), now: now), "23h",
      "under a day stays in hours")
equal(UsageSnapshot.QuotaAge.elapsed(since: now.addingTimeInterval(-47 * 3600), now: now), "2d",
      "days are rounded, not truncated")

// MARK: - Refresh orchestration

section("UsageEngine")

func engineSettings(_ home: URL, manages: Bool = true) -> MonitorSettings {
    var settings = MonitorSettings.defaults
    settings.managesLoopFile = manages
    settings.claudeProjectsPath = home.appendingPathComponent("projects").path
    return settings
}

withTemporaryDirectory("engine writes the loop file") { home in
    try writeTelemetry(home, percentage: 20, resetAt: ahead, capturedAt: now)
    let engine = UsageEngine(home: home, templates: templates, now: { now })
    let result = engine.refresh(.init(
        settings: engineSettings(home), forcedRest: false, estimate: nil, previousLoopState: nil))

    equal(result.snapshot.loopState, .active, "a live low reading yields the working state")
    equal(result.snapshot.provenance, .official, "a live reading is reported as official")
    equal(result.quotaFractionIsSet, true, "a live reading produces a quota fraction")
    check(result.loopFileError == nil, "no loop-file error on the happy path")
    check(result.loopStateChanged, "the first refresh counts as a state change")

    let written = try String(contentsOf: LoopFileController.loopFileURL(home: home), encoding: .utf8)
    check(written.contains("# Autonomous work loop"), "the engine wrote the active template")
}

withTemporaryDirectory("engine rests on a spent window") { home in
    try writeTelemetry(home, percentage: 93, resetAt: ahead, capturedAt: now)
    let engine = UsageEngine(home: home, templates: templates, now: { now })
    let result = engine.refresh(.init(
        settings: engineSettings(home), forcedRest: false, estimate: nil, previousLoopState: .active))

    equal(result.snapshot.loopState, .resting, "a spent window rests")
    check(result.loopStateChanged, "the transition from active is reported")
    let written = try String(contentsOf: LoopFileController.loopFileURL(home: home), encoding: .utf8)
    check(written.contains("Loop resting"), "the engine wrote the resting template")
}

withTemporaryDirectory("engine holds the rest after Claude goes quiet") { home in
    // Whip rests at 100%, Claude stops, and nothing refreshes the file. Fifteen
    // minutes later the reading ages out — and the loop used to be told to work
    // again with forty minutes of a spent window still to run.
    let resetAt = now.addingTimeInterval(40 * 60)
    try writeTelemetry(home, percentage: 100, resetAt: resetAt, capturedAt: now.addingTimeInterval(-20 * 60))
    let engine = UsageEngine(home: home, templates: templates, now: { now })
    let result = engine.refresh(.init(
        settings: engineSettings(home), forcedRest: false, estimate: nil, previousLoopState: .resting))

    equal(result.snapshot.loopState, .resting, "the rest holds until the window it named is over")
    equal(result.snapshot.resetAt, resetAt, "the resume time comes from the reading that governed")
    equal(result.snapshot.menuBarText(now: now), resetAt.formatted(date: .omitted, time: .shortened),
          "so the menu bar shows when work resumes, not an em dash")
    check(result.snapshot.quotaFraction == nil, "a lower bound is never displayed as a measurement")

    let written = try String(contentsOf: LoopFileController.loopFileURL(home: home), encoding: .utf8)
    check(written.contains("Loop resting"), "the resting template stays in place")
    check(written.contains("20m ago"), "and the file dates the figure it is resting on")
}

withTemporaryDirectory("engine releases the hold when the window ends") { home in
    try writeTelemetry(home, percentage: 100, resetAt: now.addingTimeInterval(-60),
                       capturedAt: now.addingTimeInterval(-20 * 60))
    let engine = UsageEngine(home: home, templates: templates, now: { now })
    let result = engine.refresh(.init(
        settings: engineSettings(home), forcedRest: false, estimate: nil, previousLoopState: .resting))

    equal(result.snapshot.loopState, .active, "the window has refilled, so work resumes by itself")
    check(result.snapshot.resetAt == nil, "and no elapsed instant is offered as a resume time")
}

withTemporaryDirectory("engine works through a session with no plan quota") { home in
    try writeNoQuota(home, capturedAt: now)
    let engine = UsageEngine(home: home, templates: templates, now: { now })
    let result = engine.refresh(.init(
        settings: engineSettings(home), forcedRest: false, estimate: nil, previousLoopState: nil))

    equal(result.snapshot.loopState, .active, "no windows means nothing to rest for")
    equal(result.snapshot.provenance, .noQuota, "the provenance says why there is no percentage")
    equal(result.snapshot.quotaAge, .noQuota, "and the surfaces are told to drop the quota rows")
    equal(result.quotaFractionIsSet, false, "no fraction is invented")
    check(result.snapshot.resetAt == nil, "and no reset time either")
    check(result.snapshot.quotaAge.caption() == nil,
          "nothing is flagged as wrong — this is the red text the change removes")

    let written = try String(contentsOf: LoopFileController.loopFileURL(home: home), encoding: .utf8)
    check(written.contains("API billing"), "the loop file states the reason")
}

withTemporaryDirectory("engine honours forced rest") { home in
    try writeTelemetry(home, percentage: 5, resetAt: ahead, capturedAt: now)
    let engine = UsageEngine(home: home, templates: templates, now: { now })
    let result = engine.refresh(.init(
        settings: engineSettings(home), forcedRest: true, estimate: nil, previousLoopState: nil))
    equal(result.snapshot.loopState, .resting, "forced rest wins over plentiful quota")
    equal(result.snapshot.loopEnabled, false, "the switch position is reflected")
}

withTemporaryDirectory("engine leaves the file alone when unmanaged") { home in
    try writeTelemetry(home, percentage: 93, resetAt: ahead, capturedAt: now)
    let engine = UsageEngine(home: home, templates: templates, now: { now })
    let result = engine.refresh(.init(
        settings: engineSettings(home, manages: false), forcedRest: false,
        estimate: nil, previousLoopState: nil))
    equal(result.snapshot.loopState, .unmanaged, "an unmanaged file reports as such")
    check(!FileManager.default.fileExists(atPath: LoopFileController.loopFileURL(home: home).path),
          "nothing is written when management is off")
}

withTemporaryDirectory("engine keeps the loop working when the estimate fails") { home in
    // The loop guard must not depend on the transcript scan succeeding — that
    // coupling once meant a wrong transcripts folder silently disabled it.
    try writeTelemetry(home, percentage: 93, resetAt: ahead, capturedAt: now)
    let engine = UsageEngine(home: home, templates: templates, now: { now })
    let result = engine.refresh(.init(
        settings: engineSettings(home), forcedRest: false,
        estimate: .failure(.transcriptsDirectoryMissing(path: "/nope")),
        previousLoopState: nil))

    equal(result.snapshot.loopState, .resting, "the decision is unaffected by a failed scan")
    check(result.estimateError != nil, "the estimate failure is reported separately")
    check(result.loopFileError == nil, "the loop file was still written")
    check(FileManager.default.fileExists(atPath: LoopFileController.loopFileURL(home: home).path),
          "the loop file exists despite the estimate failing")
}

withTemporaryDirectory("engine reports a stale reading without acting on it") { home in
    try writeTelemetry(home, percentage: 96, resetAt: ahead, capturedAt: now.addingTimeInterval(-7 * 3600))
    let engine = UsageEngine(home: home, templates: templates, now: { now })
    let result = engine.refresh(.init(
        settings: engineSettings(home), forcedRest: false, estimate: nil, previousLoopState: nil))

    equal(result.snapshot.loopState, .active, "stale telemetry keeps working")
    equal(result.quotaFractionIsSet, false,
          "a stale reading produces no quota fraction — the 96%/100% flap")
    equal(result.snapshot.provenance, .localEstimate, "provenance says it is not official")
    check(result.snapshot.quotaAge.caption(now: now)?.contains("7h") == true, "the age is reported")
}

// MARK: - Codex preview

section("Codex quota projection")

let syntheticPrivateEmail = "private.person" + "@" + "invalid.test"
let codexPayload = Data(#"""
{
  "id": 2,
  "result": {
    "accountEmail": "__SYNTHETIC_PRIVATE_EMAIL__",
    "rateLimits": {
      "primary": {"usedPercent": 99, "windowDurationMins": 15, "resetsAt": 1800000100}
    },
    "rateLimitsByLimitId": {
      "codex": {
        "primary": {"usedPercent": 42, "windowDurationMins": 300, "resetsAt": 1800003600},
        "secondary": {"usedPercent": 73, "windowDurationMins": 10080, "resetsAt": 1800604800}
      }
    }
  }
}
"""#.replacingOccurrences(of: "__SYNTHETIC_PRIVATE_EMAIL__", with: syntheticPrivateEmail).utf8)

if let codex = try? CodexRateLimitState.decodeAppServerResponse(codexPayload, capturedAt: now) {
    equal(codex.primary?.usedPercentage, 42, "the codex bucket wins over the legacy view")
    equal(codex.primary?.durationMinutes, 300, "the primary duration is projected")
    equal(codex.primary?.resetsAt, Date(timeIntervalSince1970: 1_800_003_600),
          "the primary reset is projected")
    equal(codex.secondary?.usedPercentage, 73, "the secondary window is projected")
    equal(codex.primary?.label, "5-hour", "a five-hour window gets a useful label")
    equal(codex.secondary?.label, "Weekly", "a seven-day window gets a useful label")
    equal(CodexRateLimitState.reading(from: codex, now: now), .fresh(codex),
          "a recent capture is fresh")
    equal(CodexRateLimitState.reading(from: codex, now: now.addingTimeInterval(901)), .stale(codex),
          "an old capture is stale")
    equal(CodexRateLimitState.reading(from: codex, unavailable: true, now: now), .unavailable,
          "an unavailable account supersedes cached quota")

    equal(CodexDecisionEngine.decide(forcedRest: false, reading: .fresh(codex), now: now).state,
          .active, "codex works below both thresholds")
    let primarySpent = CodexRateLimitState(
        primary: .init(usedPercentage: 85, durationMinutes: 300, resetsAt: ahead),
        secondary: codex.secondary, capturedAt: now)
    let primaryDecision = CodexDecisionEngine.decide(
        forcedRest: false, reading: .fresh(primarySpent), now: now)
    equal(primaryDecision.state, .resting, "codex rests at the primary threshold")
    equal(primaryDecision.resetAt, ahead, "the primary window supplies the resume time")

    let secondarySpent = CodexRateLimitState(
        primary: .init(usedPercentage: 2, durationMinutes: 300, resetsAt: ahead),
        secondary: .init(usedPercentage: 95, durationMinutes: 10080, resetsAt: ahead),
        capturedAt: now)
    equal(CodexDecisionEngine.decide(
        forcedRest: false, reading: .fresh(secondarySpent), now: now).state,
          .resting, "codex secondary quota can rest independently")
    let secondaryOnly = CodexRateLimitState(
        primary: nil,
        secondary: .init(usedPercentage: 75, durationMinutes: 10080, resetsAt: ahead),
        capturedAt: now)
    equal(CodexDecisionEngine.decide(
        forcedRest: false, reading: .fresh(secondaryOnly), now: now).state,
          .active, "a secondary-only window keeps its secondary threshold")
    equal(CodexDecisionEngine.decide(forcedRest: true, reading: .fresh(codex), now: now).state,
          .resting, "the codex manual override wins")
    equal(CodexDecisionEngine.decide(forcedRest: false, reading: .stale(codex), now: now).state,
          .active, "a stale lower reading cannot rest codex")
    equal(CodexDecisionEngine.decide(
        forcedRest: false, reading: .stale(primarySpent), now: now).state,
          .resting, "a stale threshold-crossing reading holds the rest")
} else {
    for name in ["decode primary", "decode duration", "decode reset", "decode secondary",
                 "primary label", "secondary label", "fresh reading", "stale reading",
                 "unavailable supersedes cache",
                 "active decision", "primary rest", "primary resume", "secondary rest",
                 "secondary-only threshold", "forced rest", "stale active", "stale hold"] {
        fail("Codex fixture: \(name)")
    }
}

let serverError = Data(
    #"{"id":2,"error":{"code":401,"message":"__EMAIL__ /Users/private/auth.json"}}"#
        .replacingOccurrences(of: "__EMAIL__", with: syntheticPrivateEmail).utf8)
do {
    _ = try CodexRateLimitState.decodeAppServerResponse(serverError, capturedAt: now)
    fail("a Codex server error is rejected")
} catch let error as CodexSupportError {
    check(!error.safeDescription.contains("private.person") && !error.safeDescription.contains("/Users/"),
          "Codex errors never repeat server PII or paths")
}

let gateData = try? JSONEncoder().encode(CodexGateState(
    schemaVersion: 1, state: .active, resetAt: ahead, updatedAt: now))
let gateText = gateData.flatMap { String(data: $0, encoding: .utf8) } ?? ""
check(gateText.contains("schemaVersion") && !gateText.contains("path") && !gateText.contains("account"),
      "the execution gate persists no repository or account identity")
equal(MonitorSettings.defaults.codexEnabled, false, "Codex support defaults off after upgrade")
equal(MonitorSettings.defaults.claudeEnabled, true, "Claude support stays on after upgrade")
if let legacy = decodeSettings(#"{"claudeProjectsPath":"/tmp/x","managesLoopFile":true}"#) {
    equal(legacy.codexEnabled, false, "legacy settings keep the Codex preview disabled")
    equal(legacy.claudeEnabled, true, "legacy settings keep Claude enabled")
} else {
    fail("legacy settings with no Codex keys decode")
}

withTemporaryDirectory("Codex app-server transport") { directory in
    let fake = directory.appendingPathComponent("fake-codex")
    let script = #"""
    #!/bin/sh
    IFS= read -r initialize
    test -n "$initialize"
    printf '%s\n' '{"id":1,"result":{}}'
    IFS= read -r initialized
    test -n "$initialized"
    IFS= read -r request
    test -n "$request"
    printf '%s\n' '{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":27,"windowDurationMins":300,"resetsAt":1800003600},"secondary":null}}}'
    """#
    try script.write(to: fake, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
    let repository = CodexRateLimitRepository(
        timeout: 2, executableURL: fake, arguments: [], environment: [:])
    let fetched = try repository.fetch(now: now)
    equal(fetched.primary?.usedPercentage, 27, "the repository completes the JSONL handshake")
    equal(fetched.primary?.durationMinutes, 300, "the repository returns projected fields")
    equal(fetched.capturedAt, now, "the repository timestamps the local capture")
}

withTemporaryDirectory("Codex app-server early EOF") { directory in
    let fake = directory.appendingPathComponent("fake-codex")
    let script = #"""
    #!/bin/sh
    exec 1>&-
    sleep 1
    """#
    try script.write(to: fake, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
    let repository = CodexRateLimitRepository(
        timeout: 2, executableURL: fake, arguments: [], environment: [:])
    do {
        _ = try repository.fetch(now: now)
        fail("early app-server EOF is rejected")
    } catch let error as CodexSupportError {
        equal(error, .unexpectedEOF, "early app-server EOF returns an error instead of crashing")
    }
}

withTemporaryDirectory("Codex executable discovery") { directory in
    let localBin = directory.appendingPathComponent(".local/bin", isDirectory: true)
    try FileManager.default.createDirectory(at: localBin, withIntermediateDirectories: true)
    let executable = localBin.appendingPathComponent("codex")
    try "#!/bin/sh\n".write(to: executable, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
    equal(CodexExecutableLocator.locate(environment: ["PATH": "/usr/bin"], home: directory),
          executable, "GUI discovery finds Codex in the user-local bin directory")
}

// MARK: - Which build is running

section("BuildInfo")

// The test binary is not a bundled app, so Info.plist keys are absent. That is
// the fallback path, and it must not print "Unknown" — a version row reading
// Unknown looks like a fault rather than a bundle without the key.
equal(BuildInfo.version, "—", "a missing version key falls back to an em dash, not to Unknown")
equal(BuildInfo.displayVersion, "— (—)", "and the display form composes from the same fallback")

// isInstalled decides whether a login item may be registered, so its boundaries
// are the interesting part: a path that merely starts the same is not inside.
equal(BuildInfo.isApplicationsPath("/Applications/Whip.app", home: fakeHome), true,
      "the standard install location counts as installed")
equal(BuildInfo.isApplicationsPath("/Users/sam/Applications/Whip.app", home: fakeHome), true,
      "so does a per-user Applications folder — a login item there is just as durable")
equal(BuildInfo.isApplicationsPath("/Users/sam/Development/whip/.build/x/Whip.app", home: fakeHome), false,
      "a build directory does not — this is the path that produced an iconless login item")
equal(BuildInfo.isApplicationsPath("/Users/sam/Library/Developer/Xcode/DerivedData/W/Whip.app", home: fakeHome),
      false, "and neither does DerivedData, which is where the stale login item pointed")
equal(BuildInfo.isApplicationsPath("/ApplicationsOld/Whip.app", home: fakeHome), false,
      "a directory that merely starts the same is not inside it")
equal(BuildInfo.isApplicationsPath("/Users/samantha/Applications/Whip.app", home: fakeHome), false,
      "nor is another account whose name starts the same")

// MARK: - Result

// A block that throws or returns early would otherwise shrink the denominator
// and still report "all passed".
let expectedChecks = 234
print("\n\(checks - failures)/\(checks) checks passed")
if checks != expectedChecks {
    print("EXPECTED \(expectedChecks) checks, ran \(checks) — a test block was skipped or added without updating the count")
    exit(1)
}
if failures > 0 {
    print("\(failures) FAILED")
    exit(1)
}
print("All tests passed.")
