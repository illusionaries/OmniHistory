import Foundation

public struct AntigravityAgentProvider: HistoryProvider {
    public let id = "antigravity"
    public let displayName = "Antigravity"
    public let category: SourceCategory = .codingAgent
    public let searchAliases = ["agy", "antigravity", "gemini"]
    public let cliExecutableNames = ["agy"]
    public let bundledIconName: String? = "antigravity"

    private let baseDir: String

    public init(baseDir: String? = nil) {
        if let baseDir {
            self.baseDir = baseDir
        } else {
            self.baseDir = (PathUtilities.homeDirectoryPath as NSString)
                .appendingPathComponent(".gemini/antigravity-cli")
        }
    }

    private var dbPath: String {
        (baseDir as NSString).appendingPathComponent("conversation_summaries.db")
    }

    public func hasLocalHistory() -> Bool {
        FileManager.default.fileExists(atPath: dbPath)
    }

    public func watchPaths() -> [String] {
        [baseDir, dbPath, dbPath + "-wal"]
    }

    public func fetchRecentEntries(limit: Int) -> [HistoryEntry] {
        fetchFromSQLite(at: dbPath, limit: limit)
    }

    public func open(entry: HistoryEntry, context: OpenContext) throws {
        try AgentSessionHelpers.launchCLIAgent(entry: entry, context: context, provider: self) { execPath, sessionID in
            "\(PathUtilities.shellQuote(execPath)) --conversation \(PathUtilities.shellQuote(sessionID))"
        }
    }

    func fetchFromSQLite(at path: String, limit: Int) -> [HistoryEntry] {
        guard let reader = SQLiteReader(path: path, immutableFallback: true),
              reader.tableExists("conversation_summaries") else {
            return []
        }

        let sql = """
        SELECT conversation_id, title, preview, workspace_uris, last_modified_time
        FROM conversation_summaries
        WHERE (parent_conversation_id IS NULL OR parent_conversation_id = '')
          AND killed = 0
          AND (trim(title) != '' OR trim(preview) != '')
        ORDER BY last_modified_time DESC
        LIMIT \(max(limit * 2, 60));
        """

        let rows = reader.query(sql)
        var results: [HistoryEntry] = []
        var seen = Set<String>()

        for row in rows {
            guard let convID = row["conversation_id"]?.stringValue, !convID.isEmpty else { continue }
            guard seen.insert(convID).inserted else { continue }

            let titleText = row["title"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            let previewText = row["preview"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            let effectiveTitle = (titleText?.isEmpty == false) ? titleText : previewText
            guard let effectiveTitle, !effectiveTitle.isEmpty else { continue }
            let rawWorkspaces = row["workspace_uris"]?.stringValue
            let cwd = parseFirstWorkspacePath(from: rawWorkspaces)
            let lastOpened = row["last_modified_time"]?.stringValue.flatMap(AgentSessionHelpers.parseISOOrSQLDate)

            let transcript = ((baseDir as NSString)
                .appendingPathComponent("brain") as NSString)
                .appendingPathComponent("\(convID)/.system_generated/logs/transcript.jsonl")
            let transcriptPath = FileManager.default.fileExists(atPath: transcript) ? transcript : nil

            let entry = AgentSessionHelpers.makeAgentEntry(
                sourceID: id,
                sourceDisplayName: displayName,
                sessionID: convID,
                rawTitle: effectiveTitle,
                workingDirectory: cwd,
                transcriptPath: transcriptPath,
                lastOpened: lastOpened,
                searchAliases: searchAliases,
                searchPrefixes: ["agy", "antigravity"]
            )
            results.append(entry)
            if results.count >= limit { break }
        }
        return results
    }

    private func parseFirstWorkspacePath(from raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        // `workspace_uris` may be a JSON array (`["file:///..."]`) or newline/comma-separated string
        if let data = raw.data(using: .utf8),
           let array = try? JSONSerialization.jsonObject(with: data) as? [String],
           let first = array.first {
            return PathUtilities.filePath(fromFileURI: first) ?? first
        }
        let firstToken = raw
            .split(whereSeparator: { $0 == "\n" || $0 == "," })
            .first
            .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: " \"[]")) }
        guard let firstToken, !firstToken.isEmpty else { return nil }
        return PathUtilities.filePath(fromFileURI: firstToken) ?? firstToken
    }
}
