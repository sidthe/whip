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
    static let filename = "loop.md"
    static let managedMarker = "Managed by Whip"

    static var fileURL: URL { loopFileURL() }

    static func loopFileURL(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent(".claude/\(filename)")
    }

    struct Decision: Equatable, Sendable {
        let state: LoopState
        /// Shown in Settings and the popover, so the user can see why.
        let reason: String
        /// True when `reason` already names the reset time, so the header does
        /// not print it a second time.
        var reasonStatesResetTime = false
        /// The threshold rule that governs this decision, written into
        /// `loop.md` so Claude can see the rule it is being held to and not
        /// just the measurement that tripped it.
        ///
        /// Nil where no threshold was consulted: a forced rest is the user's
        /// switch, not a percentage, and an account with no plan quota has no
        /// window the rule could ever fire on. Stating a rule that cannot apply
        /// reads as a promise Whip is failing to keep.
        var rule: String?
    }

    /// How long a reading may go on governing after it stopped being current.
    ///
    /// Belt and braces only: a sane reset instant is at most one window after
    /// its own capture, so "the window is still open" already implies the
    /// reading is younger than the window. These stop a nonsense far-future
    /// reset from pinning the loop indefinitely.
    static let fiveHourHoldLimit: TimeInterval = 5 * 3600
    static let weeklyHoldLimit: TimeInterval = 7 * 86_400

    /// Forced rest wins over everything; genuinely unknown means active, because
    /// "unknown" must not stop work — the bridge only refreshes while a session
    /// is alive, so treating silence as exhaustion would deadlock the loop.
    ///
    /// The whole reading is the parameter, not a state value plus flags. Taking
    /// only the fresh state is exactly how the loop came to resume 15 minutes
    /// into a window it had already spent: a caller held a percentage and had
    /// no way to be reminded to ask which window it belonged to.
    ///
    /// `thresholds` is a parameter rather than something read from
    /// `UserDefaults` in here, and that is deliberate. This function's ~20 tests
    /// are meaningful because it is a function of its arguments and nothing
    /// else; reaching for ambient global state would make every one of them
    /// share mutable process state.
    static func decide(
        forcedRest: Bool,
        reading: OfficialRateLimitState.Reading,
        thresholds: PauseThresholds = .defaults,
        now: Date = .now
    ) -> Decision {
        if forcedRest {
            return Decision(state: .resting, reason: "Paused by you")
        }

        switch reading {
        case .noQuota:
            // No windows exist to reach a threshold, so none is consulted.
            return Decision(state: .active, reason: "No plan quota (API billing) — working")
        case .missing:
            return Decision(state: .active,
                            reason: "No quota data — assuming quota is available",
                            rule: thresholds.ruleSentence)
        case .fresh(let official):
            return decideOnMeasurement(official, thresholds: thresholds, now: now)
        case .stale(let official):
            return decideOnLowerBound(official, thresholds: thresholds, now: now)
        }
    }

    /// A current reading, spoken about in the present tense.
    private static func decideOnMeasurement(
        _ official: OfficialRateLimitState, thresholds: PauseThresholds, now: Date
    ) -> Decision {
        let rule = thresholds.ruleSentence

        if official.fiveHourPercentage >= thresholds.fiveHour, official.fiveHourResetAt > now {
            return Decision(
                state: .resting,
                reason: "5-hour quota at \(Int(official.fiveHourPercentage))%, resting until \(time(official.fiveHourResetAt))",
                reasonStatesResetTime: true,
                rule: rule
            )
        }

        if let weekly = official.sevenDayPercentage,
           let weeklyReset = official.sevenDayResetAt,
           weekly >= thresholds.weekly, weeklyReset > now {
            return Decision(
                state: .resting,
                reason: "Weekly quota at \(Int(weekly))%, resting until \(date(weeklyReset))",
                reasonStatesResetTime: true,
                rule: rule
            )
        }

        // Past its reset instant the percentage describes a window that has
        // ended, so it is not quoted as though it were the current one.
        guard official.fiveHourResetAt > now else {
            return Decision(state: .active,
                            reason: "The 5-hour window has rolled over — working",
                            rule: rule)
        }
        return Decision(
            state: .active,
            reason: "5-hour quota at \(Int(official.fiveHourPercentage))% — working",
            rule: rule
        )
    }

    /// An old reading, still inside the window it describes.
    ///
    /// Usage only rises within a window — the bridge's merge rule depends on the
    /// same property — so this is not a guess about now, it is a floor under it.
    /// A reading of 100% twenty minutes ago cannot have become 40%. Discarding
    /// it and resuming work was the defect; holding it until the window it names
    /// is over is bounded, self-correcting on the next message, and never rests
    /// on anything that has to be assumed.
    private static func decideOnLowerBound(
        _ official: OfficialRateLimitState, thresholds: PauseThresholds, now: Date
    ) -> Decision {
        let age = UsageSnapshot.QuotaAge.elapsed(since: official.capturedAt, now: now)
        let rule = thresholds.ruleSentence

        if official.fiveHourPercentage >= thresholds.fiveHour,
           official.fiveHourResetAt > now,
           now.timeIntervalSince(official.capturedAt) <= fiveHourHoldLimit {
            return Decision(
                state: .resting,
                reason: "5-hour quota was at \(Int(official.fiveHourPercentage))% \(age) ago — resting until \(time(official.fiveHourResetAt))",
                reasonStatesResetTime: true,
                rule: rule
            )
        }

        if let weekly = official.sevenDayPercentage,
           let weeklyReset = official.sevenDayResetAt,
           weekly >= thresholds.weekly,
           weeklyReset > now,
           now.timeIntervalSince(official.capturedAt) <= weeklyHoldLimit {
            return Decision(
                state: .resting,
                reason: "Weekly quota was at \(Int(weekly))% \(age) ago — resting until \(date(weeklyReset))",
                reasonStatesResetTime: true,
                rule: rule
            )
        }

        return Decision(state: .active,
                        reason: "No current quota data — assuming quota is available",
                        rule: rule)
    }

    /// True when the file at `url` was written by Whip.
    ///
    /// Used before the first write so a hand-written global loop file is backed
    /// up rather than silently destroyed.
    static func isManagedByWhip(at url: URL) -> Bool {
        guard let contents = try? String(contentsOf: url, encoding: .utf8) else { return false }
        return contents.contains(managedMarker)
    }

    /// Where the two state templates are read from. The app uses its bundle;
    /// tests point at the `templates/` directory in the source tree, so what is
    /// tested is the file that actually ships.
    enum TemplateSource: Sendable {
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

        // Follow a symlink to its target before writing.
        //
        // fileExists() follows symlinks and reports true, but replaceItemAt()
        // throws ENOENT on the link itself — so anyone keeping ~/.claude in a
        // dotfiles manager (stow, chezmoi) got a permanent write failure every
        // 15 seconds and a loop that never rested.
        let target = destination.resolvingSymlinksInPath()

        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: target.path, isDirectory: &isDirectory),
           isDirectory.boolValue {
            // replaceItemAt on a directory succeeds and deletes its contents.
            throw WhipError.loopFileNotWritable(path: target.path, reason: "it is a directory")
        }

        if let existing = try? String(contentsOf: target, encoding: .utf8), existing == contents {
            return false
        }

        let directory = target.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        // A unique temp name: a fixed one races between two running copies, and
        // a crash between write and replace leaves it behind forever.
        let temporaryURL = directory.appendingPathComponent(".\(filename).whip-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporaryURL) }

        do {
            try contents.write(to: temporaryURL, atomically: false, encoding: .utf8)
            if FileManager.default.fileExists(atPath: target.path) {
                _ = try FileManager.default.replaceItemAt(target, withItemAt: temporaryURL)
            } else {
                try FileManager.default.moveItem(at: temporaryURL, to: target)
            }
        } catch {
            throw WhipError.loopFileNotWritable(path: target.path, reason: error.localizedDescription)
        }

        Log.loop.notice("""
            loop.md -> \(decision.state.rawValue, privacy: .public) \
            (\(decision.reason, privacy: .public))
            """)
        return true
    }

    /// Names Whip so the file is not mistaken for something hand-written, and
    /// carries the reset time so the resting text itself says when work resumes.
    private static func header(_ decision: Decision, resumeAt: Date?) -> String {
        var lines = [
            "<!-- \(managedMarker). Edits are overwritten.",
            "     A repository overrides this entirely with its own .claude/loop.md. -->",
            "",
            "> **\(decision.reason).**",
        ]
        // Only when the reason has not already named it — a quota-driven pause
        // says "resting until 09:03" and repeating that reads as a stutter,
        // whereas "Paused by you" genuinely needs the time adding.
        if decision.state == .resting, !decision.reasonStatesResetTime, let resumeAt {
            lines.append("> Quota returns at \(date(resumeAt)).")
        }
        // The rule, not just the measurement. Claude reads this file as its
        // instruction and could previously see that it had been rested without
        // seeing what it was rested for — which makes a rest at 60% look
        // arbitrary from the inside. Stated while working too: that is the
        // half that says how much runway is left.
        if let rule = decision.rule {
            lines.append("> \(rule)")
        }
        lines.append("")
        lines.append("")
        return lines.joined(separator: "\n")
    }

    private static func template(for state: LoopState, from source: TemplateSource) throws -> String {
        let name = state == .resting ? "loop-resting" : "loop-active"
        guard let url = source.url(named: name),
              let contents = try? String(contentsOf: url, encoding: .utf8)
        else { throw WhipError.templateMissing("\(name).md") }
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
}
