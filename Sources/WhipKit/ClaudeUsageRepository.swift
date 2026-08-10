import Foundation

/// Reads Claude Code's local transcripts to estimate token traffic and cost.
///
/// This is the *estimate*, not the quota. The authoritative quota comes from
/// `OfficialRateLimitState`; nothing here influences the loop decision.
struct ClaudeUsageRepository: Sendable {
    struct Estimate: Sendable, Equatable {
        var tokens = 0
        var messages = 0
        var costUSD: Double = 0
        var burnRateTokensPerHour: Double = 0
        var unpricedTokens = 0
        var filesScanned = 0
        var filesSkipped = 0
        var rowsUnparseable = 0
        var windowStart = Date.distantPast
        var nextReset = Date.distantFuture
    }

    private let settings: MonitorSettings
    private let calendar: Calendar
    private let now: @Sendable () -> Date

    init(
        settings: MonitorSettings,
        calendar: Calendar = .current,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.settings = settings
        self.calendar = calendar
        self.now = now
    }

    // Claude Code has written timestamps both with and without fractional
    // seconds. Trying only one format silently dropped every row of the other
    // kind, and a dropped row is indistinguishable from no usage.
    private static let parsers: [ISO8601DateFormatter] = {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return [withFraction, plain]
    }()

    func estimate() throws -> Estimate {
        let root = URL(fileURLWithPath: settings.claudeProjectsPath, isDirectory: true)
        guard FileManager.default.fileExists(atPath: root.path) else {
            throw WhipError.transcriptsDirectoryMissing(path: settings.claudeProjectsPath)
        }

        let started = now()
        var result = Estimate()
        result.windowStart = mostRecentReset()
        result.nextReset = nextReset()
        let hourAgo = started.addingTimeInterval(-3600)

        var seen = Set<String>()
        var hourlyTokens = 0

        for file in transcriptFiles(in: root, modifiedSince: result.windowStart, into: &result) {
            do {
                try scan(file, into: &result, seen: &seen,
                         windowStart: result.windowStart, hourAgo: hourAgo,
                         hourlyTokens: &hourlyTokens)
                result.filesScanned += 1
            } catch {
                // One unreadable transcript used to abort the whole refresh,
                // zeroing tokens, cost and the widget. A non-UTF-8 file, or one
                // rotated between enumeration and read, is normal.
                result.filesSkipped += 1
                Log.scan.debug("skipped \(file.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }

        result.burnRateTokensPerHour = Double(hourlyTokens)
        let elapsed = now().timeIntervalSince(started)
        Log.scan.debug("""
            scanned \(result.filesScanned, privacy: .public) file(s), \
            skipped \(result.filesSkipped, privacy: .public), \
            \(result.tokens, privacy: .public) tokens in \
            \(String(format: "%.2f", elapsed), privacy: .public)s
            """)
        return result
    }

    /// Lazily enumerated and filtered by modification date.
    ///
    /// `enumerator.allObjects` materialised every URL under the tree, and every
    /// file was then read in full — including files whose last write predates
    /// the window and therefore cannot contain a usable row.
    private func transcriptFiles(
        in root: URL,
        modifiedSince windowStart: Date,
        into result: inout Estimate
    ) -> [URL] {
        var enumerationFailures = 0
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { url, error in
                // Swallowing these used to turn an unreadable subdirectory into
                // a confidently-reported total of zero.
                enumerationFailures += 1
                Log.scan.debug("enumeration error at \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
                return true
            }
        ) else { return [] }

        var files: [URL] = []
        for case let url as URL in enumerator {
            guard url.pathExtension == "jsonl" else { continue }
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isRegularFile == false { continue }
            if let modified = values?.contentModificationDate, modified < windowStart {
                result.filesSkipped += 1
                continue
            }
            files.append(url)
        }
        result.filesSkipped += enumerationFailures
        return files
    }

    private func scan(
        _ file: URL,
        into result: inout Estimate,
        seen: inout Set<String>,
        windowStart: Date,
        hourAgo: Date,
        hourlyTokens: inout Int
    ) throws {
        // Read once, but decode line by line — a transcript can be hundreds of
        // megabytes and only its tail is ever in the window.
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        guard let data = try handle.readToEnd() else { return }

        var lineIndex = 0
        data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true).forEach { line in
            lineIndex += 1
            guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else {
                result.rowsUnparseable += 1
                return
            }
            guard let usage = parseUsage(object) else { return }
            guard usage.timestamp >= windowStart else { return }

            // Streamed rows repeat one response; prefer a real identifier.
            let identity = string(object, paths: [["requestId"], ["message", "id"], ["uuid"]])
                ?? "\(file.path):\(lineIndex)"
            guard seen.insert(identity).inserted else { return }

            result.tokens += usage.total
            result.messages += 1
            if let price = settings.price(forModel: usage.model) {
                result.costUSD += cost(of: usage, at: price)
            } else {
                result.unpricedTokens += usage.total
            }
            if usage.timestamp >= hourAgo { hourlyTokens += usage.total }
        }
    }

    private struct TranscriptUsage {
        let model: String
        let input, output, cacheWrite, cacheRead: Int
        let timestamp: Date
        var total: Int { input + output + cacheWrite + cacheRead }
    }

    private func parseUsage(_ object: [String: Any]) -> TranscriptUsage? {
        let message = object["message"] as? [String: Any]
        guard let raw = (message?["usage"] as? [String: Any]) ?? object["usage"] as? [String: Any]
        else { return nil }
        let count: (String) -> Int = { (raw[$0] as? NSNumber)?.intValue ?? 0 }

        let stamp = object["timestamp"] as? String ?? ""
        let timestamp = Self.parsers.lazy.compactMap { $0.date(from: stamp) }.first ?? .distantPast

        let usage = TranscriptUsage(
            model: (message?["model"] as? String) ?? (object["model"] as? String) ?? "unknown",
            input: count("input_tokens"), output: count("output_tokens"),
            cacheWrite: count("cache_creation_input_tokens"),
            cacheRead: count("cache_read_input_tokens"),
            timestamp: timestamp
        )
        return usage.total > 0 ? usage : nil
    }

    private func cost(of usage: TranscriptUsage, at price: ModelPrice) -> Double {
        (Double(usage.input) * price.inputPerMillion
            + Double(usage.output) * price.outputPerMillion
            + Double(usage.cacheWrite) * price.cacheWritePerMillion
            + Double(usage.cacheRead) * price.cacheReadPerMillion) / 1_000_000
    }

    private func string(_ object: [String: Any], paths: [[String]]) -> String? {
        for path in paths {
            var value: Any? = object
            for key in path { value = (value as? [String: Any])?[key] }
            if let value = value as? String, !value.isEmpty { return value }
        }
        return nil
    }

    // MARK: - The local estimate window

    /// The next rollover at `resetHour` local time.
    ///
    /// Every date component here is optional-safe: `resetHour` is clamped at
    /// decode time, but a force-unwrap in a 15-second polling loop is not worth
    /// the risk, and `Calendar.date(from:)` genuinely returns nil across a DST
    /// spring-forward when the wall-clock hour does not exist.
    func nextReset() -> Date {
        let current = now()
        var components = calendar.dateComponents([.year, .month, .day], from: current)
        components.hour = settings.resetHour
        components.minute = 0
        components.second = 0

        // nextDate handles non-existent and repeated wall-clock times, so a DST
        // transition shifts the window correctly instead of silently by an hour.
        if let next = calendar.nextDate(
            after: current,
            matching: DateComponents(hour: settings.resetHour, minute: 0, second: 0),
            matchingPolicy: .nextTime
        ) {
            return next
        }
        return (calendar.date(from: components) ?? current).addingTimeInterval(86_400)
    }

    func mostRecentReset() -> Date {
        let current = now()
        if let previous = calendar.nextDate(
            after: current,
            matching: DateComponents(hour: settings.resetHour, minute: 0, second: 0),
            matchingPolicy: .nextTime,
            direction: .backward
        ) {
            return previous
        }
        return nextReset().addingTimeInterval(-86_400)
    }
}

/// Errors worth showing a user, with something they can act on.
enum WhipError: LocalizedError, Equatable {
    case transcriptsDirectoryMissing(path: String)
    case loopFileNotWritable(path: String, reason: String)
    case templateMissing(String)

    var errorDescription: String? {
        switch self {
        case .transcriptsDirectoryMissing:
            "Can't find Claude Code's transcripts."
        case .loopFileNotWritable:
            "Can't update the loop file."
        case .templateMissing(let name):
            "\(name) is missing from the app bundle."
        }
    }

    var recoverySuggestion: String? {
        switch self {
        case .transcriptsDirectoryMissing(let path):
            "Nothing at \(path). Set the correct folder under Settings → Claude projects. Quota and the loop still work; only the cost estimate is affected."
        case .loopFileNotWritable(let path, let reason):
            "\(path): \(reason). Check the file is writable and is not a directory."
        case .templateMissing:
            "Rebuild Whip — the loop templates did not make it into the bundle."
        }
    }
}
