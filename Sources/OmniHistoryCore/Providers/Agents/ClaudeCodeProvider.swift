import Foundation

public struct ClaudeCodeProvider: HistoryProvider {
    public let id = "claude-code"
    public let displayName = "Claude Code"
    public let category: SourceCategory = .codingAgent
    public let searchAliases = ["claude", "cc", "claude code"]
    public let cliExecutableNames = ["claude"]
    public let bundledIconName: String? = "claude"

    private let baseDir: String

    public init(baseDir: String? = nil) {
        if let baseDir {
            self.baseDir = baseDir
        } else {
            self.baseDir = (PathUtilities.homeDirectoryPath as NSString)
                .appendingPathComponent(".claude")
        }
    }

    private var projectsDir: String {
        (baseDir as NSString).appendingPathComponent("projects")
    }

    private var historyJSONLPath: String {
        (baseDir as NSString).appendingPathComponent("history.jsonl")
    }

    public func hasLocalHistory() -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: projectsDir),
           let items = try? fm.contentsOfDirectory(atPath: projectsDir),
           !items.isEmpty {
            return true
        }
        return fm.fileExists(atPath: historyJSONLPath)
    }

    public func watchPaths() -> [String] {
        [baseDir, projectsDir, historyJSONLPath]
    }

    public func fetchRecentEntries(limit: Int) -> [HistoryEntry] {
        fetchProjectSessions(at: projectsDir, limit: limit)
    }

    public func open(entry: HistoryEntry, context: OpenContext) throws {
        try AgentSessionHelpers.launchCLIAgent(entry: entry, context: context, provider: self) { execPath, sessionID in
            "\(PathUtilities.shellQuote(execPath)) --resume \(PathUtilities.shellQuote(sessionID))"
        }
    }

    func fetchProjectSessions(at rootPath: String, limit: Int) -> [HistoryEntry] {
        let fm = FileManager.default
        let rootURL = URL(fileURLWithPath: rootPath)
        guard let projectDirs = try? fm.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        // Gather all *.jsonl session files sorted by mtime descending
        var candidateFiles: [(url: URL, modDate: Date, folderName: String)] = []
        for projDir in projectDirs {
            let isDir = (try? projDir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { continue }
            guard let files = try? fm.contentsOfDirectory(
                at: projDir,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for fileURL in files where fileURL.pathExtension == "jsonl" {
                let modDate = (try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                candidateFiles.append((fileURL, modDate, projDir.lastPathComponent))
            }
        }

        candidateFiles.sort { $0.modDate > $1.modDate }

        var results: [HistoryEntry] = []
        var seen = Set<String>()

        for item in candidateFiles.prefix(max(limit * 3, 90)) {
            let sessionID = item.url.deletingPathExtension().lastPathComponent
            guard !sessionID.isEmpty, !sessionID.hasPrefix("agent-"), seen.insert(sessionID).inserted else {
                continue
            }

            let parsed = autoreleasepool {
                parseClaudeSessionHead(at: item.url, fallbackFolderName: item.folderName)
            }
            guard parsed.title != nil else { continue }

            let entry = AgentSessionHelpers.makeAgentEntry(
                sourceID: id,
                sourceDisplayName: displayName,
                sessionID: sessionID,
                rawTitle: parsed.title,
                workingDirectory: parsed.cwd,
                transcriptPath: item.url.path,
                lastOpened: parsed.lastOpened ?? item.modDate,
                searchAliases: searchAliases,
                searchPrefixes: ["claude", "cc"]
            )
            results.append(entry)
            if results.count >= limit { break }
        }
        return results
    }

    private func parseClaudeSessionHead(at url: URL, fallbackFolderName: String) -> (title: String?, cwd: String?, lastOpened: Date?) {
        let lines = AgentSessionHelpers.readHeadLines(at: url, maxBytes: 131_072, maxLines: 120)
        var title: String?
        var cwd: String?
        var date: Date?

        for line in lines {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }

            if cwd == nil, let foundCwd = obj["cwd"] as? String, !foundCwd.isEmpty {
                cwd = foundCwd
            }
            if date == nil, let ts = obj["timestamp"] {
                date = AgentSessionHelpers.parseTimestamp(ts)
            }

            let msgType = obj["type"] as? String
            if title == nil, msgType == "summary", let summary = obj["summary"] as? String, !summary.isEmpty {
                title = summary
            } else if title == nil, msgType == "user",
                      let message = obj["message"] as? [String: Any],
                      let text = AgentSessionHelpers.extractMessageText(from: message["content"]) {
                // Skip bare slash commands or command XML tags
                if !text.hasPrefix("/") && !text.hasPrefix("<command-") && !text.hasPrefix("<local-command") {
                    title = text
                }
            }

            if title != nil && cwd != nil {
                break
            }
        }

        if cwd == nil {
            cwd = decodeClaudeFolderName(fallbackFolderName)
        }
        return (title, cwd, date)
    }

    private func decodeClaudeFolderName(_ encoded: String) -> String? {
        guard encoded.hasPrefix("-"), encoded.count > 1 else { return nil }
        let candidate = "/" + encoded.dropFirst().replacingOccurrences(of: "-", with: "/")
        return FileManager.default.fileExists(atPath: candidate) ? candidate : nil
    }
}
