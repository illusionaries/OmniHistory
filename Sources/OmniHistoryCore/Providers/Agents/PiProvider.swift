import Foundation

public struct PiProvider: HistoryProvider {
    public let id = "pi"
    public let displayName = "Pi"
    public let category: SourceCategory = .codingAgent
    public let searchAliases = ["pi", "pi agent"]
    public let cliExecutableNames = ["pi"]
    public let bundledIconName: String? = "pi"

    private let agentDir: String

    public init(agentDir: String? = nil) {
        if let agentDir {
            self.agentDir = agentDir
        } else {
            self.agentDir = (PathUtilities.homeDirectoryPath as NSString)
                .appendingPathComponent(".pi/agent")
        }
    }

    private var sessionsDir: String {
        (agentDir as NSString).appendingPathComponent("sessions")
    }

    public func hasLocalHistory() -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: sessionsDir),
              let dirs = try? fm.contentsOfDirectory(atPath: sessionsDir) else {
            return false
        }
        return !dirs.isEmpty
    }

    public func watchPaths() -> [String] {
        [sessionsDir]
    }

    public func fetchRecentEntries(limit: Int) -> [HistoryEntry] {
        fetchSessions(sessionsRoot: sessionsDir, limit: limit)
    }

    public func open(entry: HistoryEntry, context: OpenContext) throws {
        try AgentSessionHelpers.launchCLIAgent(entry: entry, context: context, provider: self) { execPath, sessionID in
            "\(PathUtilities.shellQuote(execPath)) --session \(PathUtilities.shellQuote(sessionID))"
        }
    }

    func fetchSessions(sessionsRoot: String, limit: Int) -> [HistoryEntry] {
        let fm = FileManager.default
        let rootURL = URL(fileURLWithPath: sessionsRoot)
        guard let subdirs = try? fm.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var files: [(url: URL, modDate: Date)] = []
        for dir in subdirs {
            let isDir = (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { continue }
            guard let sessionFiles = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for f in sessionFiles where f.pathExtension == "jsonl" {
                let d = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                files.append((f, d))
            }
        }

        files.sort { $0.modDate > $1.modDate }

        var results: [HistoryEntry] = []
        var seen = Set<String>()

        for (fileURL, modDate) in files.prefix(max(limit * 3, 90)) {
            let entry: HistoryEntry? = autoreleasepool {
                let lines = AgentSessionHelpers.readHeadLines(at: fileURL, maxBytes: 131_072, maxLines: 100)
                var sessionID: String?
                var cwd: String?
                var explicitTitle: String?
                var firstPrompt: String?
                var lastOpened: Date?

                for line in lines {
                    guard let data = line.data(using: .utf8),
                          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                        continue
                    }
                    let type = obj["type"] as? String
                    if type == "session" {
                        if let sid = obj["id"] as? String { sessionID = sid }
                        if let c = obj["cwd"] as? String, !c.isEmpty { cwd = c }
                        if let name = obj["name"] as? String, !name.isEmpty { explicitTitle = name }
                        if let d = AgentSessionHelpers.parseTimestamp(obj["timestamp"]) { lastOpened = d }
                    } else if type == "session_info", let name = obj["name"] as? String, !name.isEmpty {
                        explicitTitle = name
                    } else if firstPrompt == nil, type == "message",
                              let msg = obj["message"] as? [String: Any],
                              (msg["role"] as? String) == "user",
                              let text = AgentSessionHelpers.extractMessageText(from: msg["content"]),
                              !text.hasPrefix("/") {
                        firstPrompt = text
                    }
                }

                let effectiveID = sessionID ?? fileURL.deletingPathExtension().lastPathComponent
                guard !effectiveID.isEmpty, seen.insert(effectiveID).inserted else { return nil }

                let finalTitle = explicitTitle ?? firstPrompt
                guard finalTitle != nil else { return nil }

                return AgentSessionHelpers.makeAgentEntry(
                    sourceID: id,
                    sourceDisplayName: displayName,
                    sessionID: effectiveID,
                    rawTitle: finalTitle,
                    workingDirectory: cwd,
                    transcriptPath: fileURL.path,
                    lastOpened: max(lastOpened ?? .distantPast, modDate),
                    searchAliases: searchAliases,
                    searchPrefixes: ["pi"]
                )
            }
            if let entry {
                results.append(entry)
                if results.count >= limit { break }
            }
        }

        return results
    }
}
