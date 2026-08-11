import OSLog

/// Whip rewrites a file that changes what an autonomous agent does, sometimes
/// while nobody is watching. When a user asks "why did my loop stop at 3am",
/// this is the only way to answer.
///
/// Stream it with:
///
///     log stream --predicate 'subsystem == "com.sidthe.Whip"' --info
enum Log {
    private static let subsystem = "com.sidthe.Whip"

    /// Loop-state transitions. The audit trail — logged at `.notice` so it
    /// survives in the system log without the user enabling anything.
    static let loop = Logger(subsystem: subsystem, category: "loop")
    /// Freshness transitions of the quota reading.
    static let telemetry = Logger(subsystem: subsystem, category: "telemetry")
    /// Transcript scanning: durations, file counts, skipped files.
    static let scan = Logger(subsystem: subsystem, category: "scan")
}
