import Foundation

public struct DshProvider: HistoryProvider {
    public let id = "dsh"
    public let displayName = "dsh"
    public let category: SourceCategory = .codingAgent
    public let searchAliases = ["dsh", "deepseek", "harness"]
    public let cliExecutableNames = ["dsh"]
    public let bundledIconName: String? = "dsh"
    public let limitationReasonKey: String? = "limitation.resume_not_supported"

    private let baseDir: String

    public init(baseDir: String? = nil) {
        if let baseDir {
            self.baseDir = baseDir
        } else {
            self.baseDir = (PathUtilities.homeDirectoryPath as NSString)
                .appendingPathComponent(".dsh")
        }
    }

    private var projCacheDir: String {
        ((baseDir as NSString)
            .appendingPathComponent("storages/session_projcache") as NSString)
            .appendingPathComponent("sessions")
    }

    public func hasLocalHistory() -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: projCacheDir),
           let files = try? fm.contentsOfDirectory(atPath: projCacheDir),
           !files.isEmpty {
            return true
        }
        let sessionsDir = (baseDir as NSString).appendingPathComponent("sessions")
        return fm.fileExists(atPath: sessionsDir)
    }

    public func watchPaths() -> [String] {
        [projCacheDir, (baseDir as NSString).appendingPathComponent("sessions")]
    }

    public func fetchRecentEntries(limit: Int) -> [HistoryEntry] {
        fetchFromProjCache(at: projCacheDir, limit: limit)
    }

    public func open(entry: HistoryEntry, context: OpenContext) throws {
        try AgentSessionHelpers.launchCLIAgent(entry: entry, context: context, provider: self) { execPath, sessionID in
            "\(PathUtilities.shellQuote(execPath)) tui --resume \(PathUtilities.shellQuote(sessionID))"
        }
    }

    func fetchFromProjCache(at cacheDir: String, limit: Int) -> [HistoryEntry] {
        let fm = FileManager.default
        let dirURL = URL(fileURLWithPath: cacheDir)
        guard let files = try? fm.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let sorted = files
            .filter { $0.pathExtension == "json" }
            .map { url -> (url: URL, modDate: Date) in
                let d = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return (url, d)
            }
            .sorted { $0.modDate > $1.modDate }

        var results: [HistoryEntry] = []
        var seen = Set<String>()

        for (fileURL, modDate) in sorted.prefix(max(limit * 3, 90)) {
            let sessionID = fileURL.deletingPathExtension().lastPathComponent
            guard !sessionID.isEmpty, seen.insert(sessionID).inserted else { continue }

            guard let data = try? Data(contentsOf: fileURL),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let record = root["record"] as? [String: Any] else {
                continue
            }

            let identity = record["identity"] as? [String: Any]
            let rows = record["rows"] as? [String: Any]

            if let metaRow = rows?["sessionListMetadata"] as? [String: Any],
               let metaVal = metaRow["val"] as? [String: Any],
               (metaVal["blank"] as? Bool) == true {
                continue
            }

            var cwd = identity?["cwd"] as? String
            if let wdRow = rows?["workingDirectory"] as? [String: Any],
               let wdVal = wdRow["val"] as? String, !wdVal.isEmpty {
                cwd = wdVal
            }

            var title: String?
            if let titleRow = rows?["title"] as? [String: Any],
               let val = titleRow["val"] as? String, !val.isEmpty {
                title = val
            } else if let inputRow = rows?["titleInput"] as? [String: Any],
                      let inputVal = inputRow["val"] as? [String: Any],
                      let first = inputVal["first"] as? [String: Any],
                      let text = first["text"] as? String, !text.isEmpty {
                title = text
            }

            var lastOpened: Date?
            if let metaRow = rows?["sessionListMetadata"] as? [String: Any],
               let metaVal = metaRow["val"] as? [String: Any] {
                lastOpened = AgentSessionHelpers.parseTimestamp(metaVal["lastPromptAt"])
            }
            if lastOpened == nil {
                lastOpened = AgentSessionHelpers.parseTimestamp(identity?["createdAt"]) ?? modDate
            }

            let entry = AgentSessionHelpers.makeAgentEntry(
                sourceID: id,
                sourceDisplayName: displayName,
                sessionID: sessionID,
                rawTitle: title,
                workingDirectory: cwd,
                transcriptPath: fileURL.path,
                lastOpened: lastOpened,
                searchAliases: searchAliases,
                searchPrefixes: ["dsh"]
            )
            results.append(entry)
            if results.count >= limit { break }
        }

        return results.sorted { ($0.lastOpened ?? .distantPast) > ($1.lastOpened ?? .distantPast) }
    }
}
