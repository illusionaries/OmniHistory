import Foundation

public struct OpenCodeProvider: HistoryProvider {
    public let id = "opencode"
    public let displayName = "OpenCode"
    public let category: SourceCategory = .codingAgent
    public let searchAliases = ["oc", "opencode"]
    public let cliExecutableNames = ["opencode"]
    public let bundledIconName: String? = "opencode"

    private let dataDir: String

    public init(dataDir: String? = nil) {
        if let dataDir {
            self.dataDir = dataDir
        } else {
            self.dataDir = (PathUtilities.homeDirectoryPath as NSString)
                .appendingPathComponent(".local/share/opencode")
        }
    }

    private var dbPath: String {
        (dataDir as NSString).appendingPathComponent("opencode.db")
    }

    public func hasLocalHistory() -> Bool {
        FileManager.default.fileExists(atPath: dbPath)
    }

    public func watchPaths() -> [String] {
        [dataDir, dbPath, dbPath + "-wal"]
    }

    public func fetchRecentEntries(limit: Int) -> [HistoryEntry] {
        fetchFromSQLite(at: dbPath, limit: limit)
    }

    public func open(entry: HistoryEntry, context: OpenContext) throws {
        try AgentSessionHelpers.launchCLIAgent(entry: entry, context: context, provider: self) { execPath, sessionID in
            "\(PathUtilities.shellQuote(execPath)) -s \(PathUtilities.shellQuote(sessionID))"
        }
    }

    func fetchFromSQLite(at path: String, limit: Int) -> [HistoryEntry] {
        guard let reader = SQLiteReader(path: path),
              reader.tableExists("session") else {
            return []
        }

        let columns = reader.tableColumns(table: "session")
        let archiveClause = columns.contains("time_archived") ? "AND time_archived IS NULL" : ""
        let parentClause = columns.contains("parent_id") ? "AND (parent_id IS NULL OR parent_id = '')" : ""

        let sql = """
        SELECT id, title, directory, time_updated
        FROM session
        WHERE 1=1 \(parentClause) \(archiveClause)
          AND trim(title) != ''
          AND title NOT LIKE 'New session - %'
        ORDER BY time_updated DESC
        LIMIT \(max(limit * 2, 60));
        """

        let rows = reader.query(sql)
        var results: [HistoryEntry] = []
        var seen = Set<String>()

        for row in rows {
            guard let sessionID = row["id"]?.stringValue, !sessionID.isEmpty else { continue }
            guard seen.insert(sessionID).inserted else { continue }

            let title = row["title"]?.stringValue
            let directory = row["directory"]?.stringValue
            let updated = row["time_updated"]?.int64Value.flatMap { AgentSessionHelpers.dateFromEpochNumber(Double($0)) }

            let entry = AgentSessionHelpers.makeAgentEntry(
                sourceID: id,
                sourceDisplayName: displayName,
                sessionID: sessionID,
                rawTitle: title,
                workingDirectory: directory,
                lastOpened: updated,
                searchAliases: searchAliases,
                searchPrefixes: ["oc", "opencode"]
            )
            results.append(entry)
            if results.count >= limit { break }
        }
        return results
    }
}
