import Foundation

enum AgentProvider: String, Codable, CaseIterable, Sendable {
    case claude
    case codex

    var displayName: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        }
    }
}

/// The deliberately small projection Whip keeps from Codex app-server.
///
/// The protocol also carries account, workspace, session, and transcript
/// metadata. None of it belongs in a quota guard, so the raw response is parsed
/// into this value and immediately discarded. This type is also the complete
/// list of fields that may cross into snapshots, logs, or the widget.
struct CodexRateLimitState: Equatable, Sendable {
    struct Window: Equatable, Sendable {
        let usedPercentage: Double
        let durationMinutes: Int?
        let resetsAt: Date?

        var label: String {
            CodexRateLimitState.windowLabel(durationMinutes: durationMinutes)
        }
    }

    let primary: Window?
    let secondary: Window?
    let capturedAt: Date

    static let maximumAge: TimeInterval = 900

    var windows: [Window] { [primary, secondary].compactMap { $0 } }

    static func windowLabel(durationMinutes: Int?) -> String {
        guard let durationMinutes else { return "Quota" }
        if durationMinutes == 7 * 24 * 60 { return "Weekly" }
        if durationMinutes == 24 * 60 { return "Daily" }
        if durationMinutes % (24 * 60) == 0 { return "\(durationMinutes / (24 * 60))-day" }
        if durationMinutes % 60 == 0 { return "\(durationMinutes / 60)-hour" }
        return "\(durationMinutes)-minute"
    }

    enum Reading: Equatable, Sendable {
        case fresh(CodexRateLimitState)
        case stale(CodexRateLimitState)
        case unavailable
        case missing

        var state: CodexRateLimitState? {
            switch self {
            case .fresh(let value), .stale(let value): value
            case .unavailable, .missing: nil
            }
        }
    }

    static func reading(
        from state: CodexRateLimitState?, unavailable: Bool = false, now: Date = .now
    ) -> Reading {
        // An explicit account/quota-unavailable response supersedes a cached
        // reading. Otherwise old authenticated data can masquerade as current
        // quota after the user signs out or changes account.
        guard !unavailable else { return .unavailable }
        guard let state else { return .missing }
        return now.timeIntervalSince(state.capturedAt) <= maximumAge ? .fresh(state) : .stale(state)
    }

    /// Decode only a response to `account/rateLimits/read`.
    /// Unknown fields are ignored and never become stored application state.
    static func decodeAppServerResponse(_ data: Data, capturedAt: Date = .now) throws -> Self {
        guard data.count <= 1_048_576 else { throw CodexSupportError.responseTooLarge }
        let envelope = try JSONDecoder().decode(RateLimitEnvelope.self, from: data)
        if let error = envelope.error {
            // Error text may contain account or service details. Classify it,
            // but never propagate or log the server's message.
            throw CodexSupportError.requestFailed(code: error.code)
        }
        guard let result = envelope.result else { throw CodexSupportError.invalidResponse }
        let snapshot = result.rateLimitsByLimitId?["codex"] ?? result.rateLimits
        func project(_ wire: RateLimitWindow?) -> Window? {
            wire.map {
                Window(
                    usedPercentage: $0.usedPercent,
                    durationMinutes: $0.windowDurationMins,
                    resetsAt: $0.resetsAt.map { Date(timeIntervalSince1970: TimeInterval($0)) }
                )
            }
        }
        return Self(
            primary: project(snapshot?.primary),
            secondary: project(snapshot?.secondary),
            capturedAt: capturedAt
        )
    }

    private struct RateLimitEnvelope: Decodable {
        struct ServerError: Decodable { let code: Int? }
        let result: RateLimitResult?
        let error: ServerError?
    }

    private struct RateLimitResult: Decodable {
        let rateLimits: RateLimitSnapshot?
        let rateLimitsByLimitId: [String: RateLimitSnapshot]?
    }

    private struct RateLimitSnapshot: Decodable {
        let primary: RateLimitWindow?
        let secondary: RateLimitWindow?
    }

    private struct RateLimitWindow: Decodable {
        let usedPercent: Double
        let windowDurationMins: Int?
        let resetsAt: Int?
    }
}

enum CodexSupportError: Error, Equatable, Sendable {
    case codexNotFound
    case launchFailed
    case timedOut
    case invalidResponse
    case unexpectedEOF
    case responseTooLarge
    case requestFailed(code: Int?)

    /// Intentionally static. Raw stderr and server messages can contain local
    /// paths or account metadata and must not reach logs, widgets, or reports.
    var safeDescription: String {
        switch self {
        case .codexNotFound: "Codex CLI could not be found in a standard install location."
        case .launchFailed: "Codex quota reader could not be started."
        case .timedOut: "Codex did not return quota data in time."
        case .unexpectedEOF: "Codex app-server stopped before returning quota data."
        case .invalidResponse, .responseTooLarge: "This Codex version returned an unsupported quota response."
        case .requestFailed: "Codex quota is unavailable for the current account."
        }
    }
}

/// A short-lived app-server request. Keeping the process lifetime bounded makes
/// upgrades and crashes self-healing, while the 60-second app refresh interval
/// avoids creating a hot subprocess loop.
struct CodexRateLimitRepository: Sendable {
    var timeout: TimeInterval
    var executableURL: URL
    var arguments: [String]
    var environment: [String: String]?

    init(
        timeout: TimeInterval = 8,
        executableURL: URL? = nil,
        arguments: [String]? = nil,
        environment: [String: String]? = nil
    ) {
        self.timeout = timeout
        self.environment = environment
        if let executableURL {
            self.executableURL = executableURL
            self.arguments = arguments ?? []
        } else {
            self.executableURL = CodexExecutableLocator.locate(environment: environment)
                ?? URL(fileURLWithPath: "/__whip_missing_codex__")
            self.arguments = arguments ?? ["app-server", "--stdio"]
        }
    }

    func fetch(now: Date = .now) throws -> CodexRateLimitState {
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = executableURL
        process.arguments = arguments
        process.environment = environment
        process.standardInput = input
        process.standardOutput = output
        // Never copy stderr into a user-facing error: it can contain a home
        // path, configuration value, or service response.
        process.standardError = FileHandle.nullDevice

        do { try process.run() } catch {
            throw CodexSupportError.codexNotFound
        }

        let deadline = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: deadline)
        defer {
            deadline.cancel()
            if process.isRunning { process.terminate() }
            try? input.fileHandleForWriting.close()
            try? output.fileHandleForReading.close()
        }

        var buffer = Data()
        func write(_ line: String) throws {
            do {
                try input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8))
            } catch {
                throw CodexSupportError.launchFailed
            }
        }

        func response(id: Int) throws -> Data {
            while true {
                if let newline = buffer.firstIndex(of: 0x0A) {
                    let line = buffer[..<newline]
                    buffer.removeSubrange(...newline)
                    guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                          (object["id"] as? NSNumber)?.intValue == id
                    else { continue }
                    return Data(line)
                }
                let chunk = output.fileHandleForReading.availableData
                guard !chunk.isEmpty else {
                    // `terminationReason` raises an Objective-C exception when
                    // stdout has reached EOF but Process still reports itself
                    // as running. That race cannot be caught by Swift and used
                    // to crash Whip when Codex support was first enabled.
                    throw CodexSupportError.unexpectedEOF
                }
                buffer.append(chunk)
                guard buffer.count <= 1_048_576 else { throw CodexSupportError.responseTooLarge }
            }
        }

        // App-server does not accept application requests until initialization
        // has completed. Sending all three lines and immediately closing stdin
        // can race shutdown and produce no quota response at all.
        try write(#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"whip","version":"preview"}}}"#)
        _ = try response(id: 1)
        try write(#"{"method":"initialized"}"#)
        try write(#"{"id":2,"method":"account/rateLimits/read"}"#)
        let quota = try response(id: 2)
        return try CodexRateLimitState.decodeAppServerResponse(quota, capturedAt: now)
    }
}

enum CodexExecutableLocator {
    static func locate(
        environment: [String: String]? = nil,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> URL? {
        let values = environment ?? ProcessInfo.processInfo.environment
        var candidates = (values["PATH"] ?? "")
            .split(separator: ":")
            .map { URL(fileURLWithPath: String($0)).appendingPathComponent("codex") }
        // LaunchServices applications commonly receive a minimal PATH. Check
        // the standard installers directly without invoking a login shell,
        // whose startup scripts could print data into the JSONL transport.
        candidates += [
            home.appendingPathComponent(".local/bin/codex"),
            URL(fileURLWithPath: "/opt/homebrew/bin/codex"),
            URL(fileURLWithPath: "/usr/local/bin/codex"),
        ]
        var seen = Set<String>()
        return candidates.first { candidate in
            seen.insert(candidate.path).inserted && isExecutable(candidate.path)
        }
    }
}

struct CodexDecision: Equatable, Sendable {
    let state: LoopState
    let reason: String
    let resetAt: Date?
}

enum CodexDecisionEngine {
    static func decide(
        forcedRest: Bool,
        reading: CodexRateLimitState.Reading,
        thresholds: PauseThresholds = .defaults,
        now: Date = .now
    ) -> CodexDecision {
        if forcedRest { return CodexDecision(state: .resting, reason: "Paused by you", resetAt: nil) }
        switch reading {
        case .unavailable:
            return CodexDecision(state: .active, reason: "No ChatGPT quota available — working", resetAt: nil)
        case .missing:
            return CodexDecision(state: .active, reason: "No Codex quota data — assuming quota is available", resetAt: nil)
        case .fresh(let state):
            return decide(state, thresholds: thresholds, held: false, now: now)
        case .stale(let state):
            return decide(state, thresholds: thresholds, held: true, now: now)
        }
    }

    private static func decide(
        _ state: CodexRateLimitState, thresholds: PauseThresholds, held: Bool, now: Date
    ) -> CodexDecision {
        for (window, threshold) in [
            (state.primary, thresholds.fiveHour),
            (state.secondary, thresholds.weekly),
        ] {
            guard let window else { continue }
            guard window.usedPercentage >= threshold,
                  let reset = window.resetsAt, reset > now
            else { continue }
            let tense = held ? "was at" : "at"
            return CodexDecision(
                state: .resting,
                reason: "Codex \(window.label.lowercased()) quota \(tense) \(Int(window.usedPercentage))% — resting",
                resetAt: reset
            )
        }
        if held {
            return CodexDecision(state: .active, reason: "No current Codex quota data — assuming quota is available", resetAt: nil)
        }
        let primary = state.primary.map {
            "Codex \($0.label.lowercased()) quota at \(Int($0.usedPercentage))% — working"
        }
        return CodexDecision(state: .active, reason: primary ?? "No Codex quota window — working", resetAt: nil)
    }
}

struct CodexUsageSnapshot: Codable, Equatable, Sendable {
    var enabled = false
    var loopEnabled = true
    var loopState: LoopState = .unmanaged
    var loopStateReason = "Codex support is off"
    var primaryUsagePercentage: Double?
    var primaryDurationMinutes: Int?
    var primaryResetAt: Date?
    var resumeAt: Date?
    var secondaryUsagePercentage: Double?
    var secondaryDurationMinutes: Int?
    var secondaryResetAt: Date?
    var updatedAt = Date.now

    var primaryLabel: String {
        CodexRateLimitState.windowLabel(durationMinutes: primaryDurationMinutes)
    }
    var secondaryLabel: String {
        CodexRateLimitState.windowLabel(durationMinutes: secondaryDurationMinutes)
    }

    var primaryFraction: Double? {
        primaryUsagePercentage.map { min(max($0 / 100, 0), 1) }
    }
    var secondaryFraction: Double? {
        secondaryUsagePercentage.map { min(max($0 / 100, 0), 1) }
    }
}

/// The execution helper reads this file. It contains no path, account, session,
/// prompt, or transcript field by construction.
struct CodexGateState: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let state: LoopState
    let resetAt: Date?
    let updatedAt: Date
}

enum CodexGateStore {
    static let filename = "codex-gate.json"

    static func write(_ decision: CodexDecision, now: Date = .now) throws {
        let directory = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("Whip", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let value = CodexGateState(schemaVersion: 1, state: decision.state,
                                   resetAt: decision.resetAt, updatedAt: now)
        try JSONEncoder().encode(value).write(
            to: directory.appendingPathComponent(filename), options: .atomic)
    }
}
