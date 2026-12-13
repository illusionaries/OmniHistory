import Foundation

public struct OmpProvider: HistoryProvider {
    public let id = "omp"
    public let displayName = "OMP"
    public let category: SourceCategory = .codingAgent
    public let searchAliases = ["omp", "oh-my-pi"]
    public let cliExecutableNames = ["omp"]
    public let bundledIconName: String? = "omp"

    private let agentDir: String

    public init(agentDir: String? = nil) {
        if let agentDir {
            self.agentDir = agentDir
        } else {
            self.agentDir = (PathUtilities.homeDirectoryPath as NSString)
                .appendingPathComponent(".omp/agent")
        }
    }

    private var sessionsDir: String {
        (agentDir as NSString).appendingPathComponent("sessions")
    }

    private var historyDBPath: String {
        (agentDir as NSString).appendingPathComponent("history.db")
    }

    public func hasLocalHistory() -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: sessionsDir) || fm.fileExists(atPath: historyDBPath)
    }

    public func watchPaths() -> [String] {
        [sessionsDir, historyDBPath, historyDBPath + "-wal"]
    }

    public func fetchRecentEntries(limit: Int) -> [HistoryEntry] {
        fetchSessions(sessionsRoot: sessionsDir, historyDB: historyDBPath, limit: limit)
    }

    public func open(entry: HistoryEntry, context: OpenContext) throws {
        try AgentSessionHelpers.launchCLIAgent(entry: entry, context: context, provider: self) { execPath, sessionID in
            "\(PathUtilities.shellQuote(execPath)) --resume=\(PathUtilities.shellQuote(sessionID))"
        }
    }

    func fetchSessions(sessionsRoot: String, historyDB: String, limit: Int) -> [HistoryEntry] {
        let titleLookup = loadTitlesFromHistoryDB(at: historyDB)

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
                let lines = AgentSessionHelpers.readHeadLines(at: fileURL, maxBytes: 32_768, maxLines: 30)
                var sessionID: String?
                var cwd: String?
                var title: String?
                var lastOpened: Date?

                for line in lines {
                    guard let data = line.data(using: .utf8),
                          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                        continue
                    }
                    let type = obj["type"] as? String
                    if type == "title" {
                        if let t = obj["title"] as? String, !t.isEmpty { title = t }
                        if let d = AgentSessionHelpers.parseTimestamp(obj["updatedAt"]) { lastOpened = d }
                    } else if type == "session" {
                        if let sid = obj["id"] as? String { sessionID = sid }
                        if let c = obj["cwd"] as? String, !c.isEmpty { cwd = c }
                        if title == nil, let t = obj["title"] as? String, !t.isEmpty { title = t }
                        if lastOpened == nil { lastOpened = AgentSessionHelpers.parseTimestamp(obj["timestamp"]) }
                    } else if title == nil, type == "message",
                              let msg = obj["message"] as? [String: Any],
                              (msg["role"] as? String) == "user",
                              let text = AgentSessionHelpers.extractMessageText(from: msg["content"]) {
                        title = text
                    }
                }

                let effectiveID = sessionID ?? fileURL.deletingPathExtension().lastPathComponent
                guard !effectiveID.isEmpty, seen.insert(effectiveID).inserted else { return nil }

                let finalTitle = title ?? titleLookup[effectiveID]
                return AgentSessionHelpers.makeAgentEntry(
                    sourceID: id,
                    sourceDisplayName: displayName,
                    sessionID: effectiveID,
                    rawTitle: finalTitle,
                    workingDirectory: cwd,
                    transcriptPath: fileURL.path,
                    lastOpened: max(lastOpened ?? .distantPast, modDate),
                    searchAliases: searchAliases,
                    searchPrefixes: ["omp"]
                )
            }
            if let entry {
                results.append(entry)
                if results.count >= limit { break }
            }
        }

        return results
    }

    private func loadTitlesFromHistoryDB(at path: String) -> [String: String] {
        guard let reader = SQLiteReader(path: path),
              reader.tableExists("session_titles") else {
            return [:]
        }
        let rows = reader.query("SELECT session_id, title FROM session_titles;")
        var dict: [String: String] = [:]
        for row in rows {
            if let sid = row["session_id"]?.stringValue,
               let t = row["title"]?.stringValue, !t.isEmpty {
                dict[sid] = t
            }
        }
        return dict
    }
}
