import Foundation

/// Owns `~/.claude/loop.md`.
///
/// Claude Code resolves a loop file as `<cwd>/.claude/loop.md` first and falls
/// back to this one, so a single global file governs every repository that does
/// not deliberately override it. Which repository a loop runs in is decided by
/// where the user starts it, which is why there is no per-project state here.
enum LoopFileController {
    /// Whip owns the whole file rather than a marked block: the two states
    /// contradict each other, and standing instructions above a "rest now"
    /// block would tell Claude to work in the same breath.
    static let fileURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude/loop.md")

    static let fiveHourPauseThreshold = 85.0
    static let weeklyPauseThreshold = 95.0

    struct Decision: Equatable {
        let state: LoopState
        /// Shown in Settings and the popover, so the user can see why.
        let reason: String
        /// True when `reason` already names the reset time, so the header does
        /// not print it a second time.
        var reasonStatesResetTime = false
    }

    /// Forced rest wins over quota; absent telemetry means active, because
    /// "unknown" must not stop work — the bridge only refreshes while a session
    /// is alive, so treating silence as exhaustion would deadlock the loop.
    static func decide(
        forcedRest: Bool,
        official: OfficialRateLimitState?,
        now: Date = .now
    ) -> Decision {
        if forcedRest {
            return Decision(state: .resting, reason: "Paused by you")
        }

        guard let official else {
            return Decision(state: .active, reason: "No quota data — assuming quota is available")
        }

        if official.fiveHourPercentage >= fiveHourPauseThreshold, official.fiveHourResetAt > now {
            return Decision(
                state: .resting,
                reason: "5-hour quota at \(Int(official.fiveHourPercentage))%, resting until \(Self.time(official.fiveHourResetAt))",
                reasonStatesResetTime: true
            )
        }

        if let weekly = official.sevenDayPercentage,
           let weeklyReset = official.sevenDayResetAt,
           weekly >= weeklyPauseThreshold, weeklyReset > now {
            return Decision(
                state: .resting,
                reason: "Weekly quota at \(Int(weekly))%, resting until \(Self.date(weeklyReset))",
                reasonStatesResetTime: true
            )
        }

        return Decision(
            state: .active,
            reason: "5-hour quota at \(Int(official.fiveHourPercentage))% — working"
        )
    }

    /// Writes the file for `decision`, skipping the write when nothing changed
    /// so a 15-second refresh does not churn the file's mtime.
    ///
    /// `destination` defaults to the managed path and is a parameter so the
    /// behaviour can be exercised without writing to a real home directory.
    @discardableResult
    static func write(
        _ decision: Decision,
        resumeAt: Date?,
        to destination: URL = fileURL,
        templates: TemplateSource = .appBundle
    ) throws -> Bool {
        let body = try template(for: decision.state, from: templates)
        let contents = header(decision, resumeAt: resumeAt) + body

        let existing = try? String(contentsOf: destination, encoding: .utf8)
        guard existing != contents else { return false }

        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let temporaryURL = destination.deletingLastPathComponent()
            .appendingPathComponent(".loop.md.whip.tmp")
        try contents.write(to: temporaryURL, atomically: true, encoding: .utf8)
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporaryURL)
        } else {
            try FileManager.default.moveItem(at: temporaryURL, to: destination)
        }
        return true
    }

    /// Names Whip so the file is not mistaken for something hand-written, and
    /// carries the reset time so the resting text itself says when work resumes.
    private static func header(_ decision: Decision, resumeAt: Date?) -> String {
        var lines = [
            "<!-- Managed by Whip. Edits are overwritten.",
            "     A repository overrides this entirely with its own .claude/loop.md. -->",
            "",
            "> **\(decision.reason).**"
        ]
        // Only when the reason has not already named it — a quota-driven pause
        // says "resting until 09:03" and repeating that reads as a stutter,
        // whereas "Paused by you" genuinely needs the time adding.
        if decision.state == .resting, !decision.reasonStatesResetTime, let resumeAt {
            lines.append("> Quota returns at \(Self.date(resumeAt)).")
        }
        lines.append("")
        lines.append("")
        return lines.joined(separator: "\n")
    }

    /// Where the two state templates are read from. The app uses its bundle;
    /// tests point at the `templates/` directory in the source tree, so what is
    /// tested is the file that actually ships.
    enum TemplateSource {
        case appBundle
        case directory(URL)

        func url(named name: String) -> URL? {
            switch self {
            case .appBundle:
                Bundle.main.url(forResource: name, withExtension: "md")
            case .directory(let directory):
                directory.appendingPathComponent("\(name).md")
            }
        }
    }

    private static func template(for state: LoopState, from source: TemplateSource) throws -> String {
        let name = state == .resting ? "loop-resting" : "loop-active"
        guard let url = source.url(named: name),
              let contents = try? String(contentsOf: url, encoding: .utf8)
        else { throw Failure.missingTemplate("\(name).md") }
        return contents
    }

    private static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    private static func date(_ date: Date) -> String {
        Calendar.current.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(date: .abbreviated, time: .shortened)
    }

    enum Failure: LocalizedError {
        case missingTemplate(String)
        var errorDescription: String? {
            switch self {
            case .missingTemplate(let name):
                "\(name) is missing from the app bundle. Rebuild Whip."
            }
        }
    }
}
