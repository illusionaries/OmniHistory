import Foundation

enum AgentSessionHelpers {
    /// Reads at most `maxBytes` from the start of a file and splits into complete UTF-8 lines,
    /// avoiding loading multi-megabyte session transcripts into memory.
    static func readHeadLines(at url: URL, maxBytes: Int = 65_536, maxLines: Int = 60) -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: maxBytes)) ?? Data()
        guard !data.isEmpty else { return [] }
        let text = String(decoding: data, as: UTF8.self)
        var lines: [String] = []
        lines.reserveCapacity(min(maxLines, 32))
        text.enumerateLines { line, stop in
            lines.append(line)
            if lines.count >= maxLines {
                stop = true
            }
        }
        return lines
    }

    static func parseTimestamp(_ value: Any?) -> Date? {
        if let num = value as? Double {
            return dateFromEpochNumber(num)
        }
        if let num = value as? Int64 {
            return dateFromEpochNumber(Double(num))
        }
        if let num = value as? Int {
            return dateFromEpochNumber(Double(num))
        }
        if let str = value as? String {
            return parseISOOrSQLDate(str)
        }
        return nil
    }

    static func dateFromEpochNumber(_ raw: Double) -> Date? {
        guard raw > 0 else { return nil }
        // Distinguish milliseconds vs seconds
        let seconds = raw > 10_000_000_000 ? raw / 1000.0 : raw
        return Date(timeIntervalSince1970: seconds)
    }

    private static let dateFormatterLock = NSLock()
    private nonisolated(unsafe) static let isoFractionalFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private nonisolated(unsafe) static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    private static let sqlDateFormatters: [DateFormatter] = [
        "yyyy-MM-dd HH:mm:ss.SSSSSSXXXXX",
        "yyyy-MM-dd HH:mm:ssXXXXX",
        "yyyy-MM-dd HH:mm:ss.SSS",
        "yyyy-MM-dd HH:mm:ss"
    ].map { fmt in
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = fmt
        return df
    }

    static func parseISOOrSQLDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        return dateFormatterLock.withLock {
            if let d = isoFractionalFormatter.date(from: trimmed) { return d }
            if let d = isoFormatter.date(from: trimmed) { return d }
            for df in sqlDateFormatters {
                if let d = df.date(from: trimmed) { return d }
            }
            return nil
        }
    }

    static func extractMessageText(from content: Any?) -> String? {
        if let str = content as? String {
            let cleaned = PathUtilities.cleanSessionTitle(str)
            return cleaned.isEmpty ? nil : cleaned
        }
        if let blocks = content as? [[String: Any]] {
            for block in blocks {
                if let text = block["text"] as? String {
                    let cleaned = PathUtilities.cleanSessionTitle(text)
                    if !cleaned.isEmpty { return cleaned }
                }
            }
        }
        return nil
    }

    static func makeAgentEntry(
        sourceID: String,
        sourceDisplayName: String,
        sessionID: String,
        rawTitle: String?,
        workingDirectory: String?,
        transcriptPath: String? = nil,
        lastOpened: Date?,
        searchAliases: [String],
        searchPrefixes: [String],
        extraKeywords: [String] = []
    ) -> HistoryEntry {
        let normalizedCWD = workingDirectory.map(PathUtilities.normalizeFilePath)
        let cleanedTitle = rawTitle.map { PathUtilities.cleanSessionTitle($0) }.flatMap { $0.isEmpty ? nil : $0 }
        let title: String
        if let cleanedTitle {
            title = cleanedTitle
        } else if let cwd = normalizedCWD {
            title = PathUtilities.displayName(forPath: cwd)
        } else {
            title = String(sessionID.prefix(12))
        }

        let subtitle: String
        if let cwd = normalizedCWD {
            subtitle = PathUtilities.abbreviateHome(cwd)
        } else {
            subtitle = sessionID
        }

        var kw: [String] = [title, subtitle, sourceDisplayName, sessionID]
            + L10n.commonAgentKeywords
            + searchAliases
            + extraKeywords
        if let cwd = normalizedCWD {
            kw.append(contentsOf: PathUtilities.pathKeywords(from: cwd))
        }

        return HistoryEntry(
            sourceID: sourceID,
            sourceDisplayName: sourceDisplayName,
            category: .codingAgent,
            title: title,
            subtitle: subtitle,
            kind: .agentSession,
            target: .agentSession(
                sessionID: sessionID,
                workingDirectory: normalizedCWD,
                transcriptPath: transcriptPath
            ),
            lastOpened: lastOpened,
            keywords: PathUtilities.deduplicateKeywords(kw),
            searchPrefixes: searchPrefixes
        )
    }

    static func launchCLIAgent(
        entry: HistoryEntry,
        context: OpenContext,
        provider: any HistoryProvider,
        buildCommand: (_ executablePath: String, _ sessionID: String) -> String
    ) throws {
        guard case let .agentSession(sessionID, cwd, _) = entry.target else {
            throw HistoryOpenError.invalidTarget("Expected agentSession target")
        }
        guard let executable = context.availability.cliExecutablePath else {
            if provider.openMissingBinaryFallback(entry: entry) { return }
            throw HistoryOpenError.sourceUnavailable(provider.displayName)
        }
        let command = buildCommand(executable, sessionID)
        try context.terminalLauncher.launch(
            command: command,
            workingDirectory: cwd,
            preferredTerminalID: context.preferredTerminalID,
            openMode: context.terminalOpenMode
        )
    }
}
