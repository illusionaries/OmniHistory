import Foundation

public struct CodexProvider: HistoryProvider {
    public let id = "codex"
    public let displayName = "Codex"
    public let category: SourceCategory = .codingAgent
    public let searchAliases = ["codex", "cx", "openai"]
    public let cliExecutableNames = ["codex"]
    public let bundledIconName: String? = "codex"

    private let baseDir: String

    public init(baseDir: String? = nil) {
        if let baseDir {
            self.baseDir = baseDir
        } else {
            self.baseDir = (PathUtilities.homeDirectoryPath as NSString)
                .appendingPathComponent(".codex")
        }
    }

    private var sessionIndexPath: String {
        (baseDir as NSString).appendingPathComponent("session_index.jsonl")
    }

    private func latestStateDBPath() -> String? {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(atPath: baseDir) else { return nil }
        let candidates = items
            .filter { $0.hasPrefix("state_") && $0.hasSuffix(".sqlite") }
            .sorted(by: >)
        return candidates.first.map { (baseDir as NSString).appendingPathComponent($0) }
    }

    public func hasLocalHistory() -> Bool {
        latestStateDBPath() != nil || FileManager.default.fileExists(atPath: sessionIndexPath)
    }

    public func watchPaths() -> [String] {
        var paths = [baseDir, sessionIndexPath]
        if let db = latestStateDBPath() {
            paths.append(db)
            paths.append(db + "-wal")
        }
        return paths
    }

    public func fetchRecentEntries(limit: Int) -> [HistoryEntry] {
        if let db = latestStateDBPath() {
            let fromDB = fetchFromStateSQLite(at: db, limit: limit)
            if !fromDB.isEmpty { return fromDB }
        }
        return fetchFromSessionIndex(at: sessionIndexPath, limit: limit)
    }

    public func open(entry: HistoryEntry, context: OpenContext) throws {
        try AgentSessionHelpers.launchCLIAgent(entry: entry, context: context, provider: self) { execPath, sessionID in
            "\(PathUtilities.shellQuote(execPath)) resume \(PathUtilities.shellQuote(sessionID))"
        }
    }

    func fetchFromStateSQLite(at dbPath: String, limit: Int) -> [HistoryEntry] {
        guard let reader = SQLiteReader(path: dbPath),
              reader.tableExists("threads") else {
            return []
        }

        let cols = reader.tableColumns(table: "threads")
        let orderCol = cols.contains("updated_at_ms") ? "COALESCE(updated_at_ms, updated_at * 1000)" : "updated_at"
        let archivedClause = cols.contains("archived") ? "WHERE archived = 0" : ""
        let nameExpr = cols.contains("name") ? "name," : "NULL AS name,"
        let previewExpr = cols.contains("preview") ? "preview," : "NULL AS preview,"
        let firstMsgExpr = cols.contains("first_user_message") ? "first_user_message," : "NULL AS first_user_message,"
        let branchExpr = cols.contains("git_branch") ? "git_branch," : "NULL AS git_branch,"

        let sql = """
        SELECT id, title, \(nameExpr) \(previewExpr) \(firstMsgExpr) cwd, rollout_path, \(branchExpr) \(orderCol) AS sort_ts
        FROM threads
        \(archivedClause)
        ORDER BY sort_ts DESC
        LIMIT \(max(limit * 3, 90));
        """

        let rows = reader.query(sql)
        var results: [HistoryEntry] = []
        var seen = Set<String>()

        for row in rows {
            guard let idVal = row["id"]?.stringValue, !idVal.isEmpty else { continue }
            guard seen.insert(idVal).inserted else { continue }

            let name = row["name"]?.stringValue
            let title = row["title"]?.stringValue
            let preview = row["preview"]?.stringValue
            let firstMsg = row["first_user_message"]?.stringValue
            let effectiveTitle = [name, title, preview, firstMsg]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
            // Skip completely empty threads that have no title or prompt at all
            guard let effectiveTitle else { continue }

            let cwd = row["cwd"]?.stringValue
            let rolloutPath = row["rollout_path"]?.stringValue
            let branch = row["git_branch"]?.stringValue
            let lastOpened = row["sort_ts"]?.int64Value.flatMap { AgentSessionHelpers.dateFromEpochNumber(Double($0)) }

            var extra: [String] = []
            if let branch, !branch.isEmpty { extra.append(branch) }

            let entry = AgentSessionHelpers.makeAgentEntry(
                sourceID: id,
                sourceDisplayName: displayName,
                sessionID: idVal,
                rawTitle: effectiveTitle,
                workingDirectory: cwd,
                transcriptPath: rolloutPath,
                lastOpened: lastOpened,
                searchAliases: searchAliases,
                searchPrefixes: ["codex", "cx"],
                extraKeywords: extra
            )
            results.append(entry)
            if results.count >= limit { break }
        }
        return results
    }

    func fetchFromSessionIndex(at path: String, limit: Int) -> [HistoryEntry] {
        guard let content = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        var records: [(id: String, name: String?, updated: Date?)] = []
        content.enumerateLines { line, _ in
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let sid = obj["id"] as? String else { return }
            let name = obj["thread_name"] as? String
            let updated = AgentSessionHelpers.parseTimestamp(obj["updated_at"])
            records.append((sid, name, updated))
        }
        records.sort { ($0.updated ?? .distantPast) > ($1.updated ?? .distantPast) }
        var seen = Set<String>()
        var results: [HistoryEntry] = []
        for rec in records {
            guard seen.insert(rec.id).inserted else { continue }
            results.append(AgentSessionHelpers.makeAgentEntry(
                sourceID: id,
                sourceDisplayName: displayName,
                sessionID: rec.id,
                rawTitle: rec.name,
                workingDirectory: nil,
                lastOpened: rec.updated,
                searchAliases: searchAliases,
                searchPrefixes: ["codex", "cx"]
            ))
            if results.count >= limit { break }
        }
        return results
    }
}
