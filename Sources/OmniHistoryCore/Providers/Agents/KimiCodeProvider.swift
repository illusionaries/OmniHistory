import AppKit
import Foundation

public struct KimiCodeProvider: HistoryProvider {
    public let id = "kimi-code"
    public let displayName = "Kimi Code"
    public let category: SourceCategory = .codingAgent
    public let searchAliases = ["kimi", "kimi code", "kc"]
    public let supportedBundleIdentifiers = ["com.kimi.code.desktop"]
    public let fallbackAppNames = ["Kimi Code"]
    public let cliExecutableNames = ["kimi"]
    public let bundledIconName: String? = "kimi-code"
    public let limitationReasonKey: String? = "limitation.resume_not_supported"

    private let baseDir: String

    public init(baseDir: String? = nil) {
        if let baseDir {
            self.baseDir = baseDir
        } else {
            self.baseDir = (PathUtilities.homeDirectoryPath as NSString)
                .appendingPathComponent(".kimi-code")
        }
    }

    private var sessionIndexPath: String {
        (baseDir as NSString).appendingPathComponent("session_index.jsonl")
    }

    private var sessionsDir: String {
        (baseDir as NSString).appendingPathComponent("sessions")
    }

    public func hasLocalHistory() -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: sessionIndexPath) || fm.fileExists(atPath: sessionsDir)
    }

    public func watchPaths() -> [String] {
        [baseDir, sessionIndexPath, sessionsDir]
    }

    public func fetchRecentEntries(limit: Int) -> [HistoryEntry] {
        fetchFromSessionIndex(at: sessionIndexPath, limit: limit)
    }

    public func open(entry: HistoryEntry, context: OpenContext) throws {
        guard case let .agentSession(sessionID, cwd, _) = entry.target else {
            throw HistoryOpenError.invalidTarget("Expected agentSession target")
        }

        if let appURL = context.availability.appURL {
            // Try deep link `kimi-code://session/<id>` first, or bring Kimi Code.app to front
            if let deepLink = URL(string: "kimi-code://session/\(sessionID)") {
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                NSWorkspace.shared.open([deepLink], withApplicationAt: appURL, configuration: config) { _, error in
                    if error != nil {
                        NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
                    }
                }
                return
            }
            try openLocalURLs(cwd.map { [URL(fileURLWithPath: $0)] } ?? [], with: appURL)
            return
        }

        if let cliPath = context.availability.cliExecutablePath {
            let cmd = "\(PathUtilities.shellQuote(cliPath)) --session \(PathUtilities.shellQuote(sessionID))"
            try context.terminalLauncher.launch(
                command: cmd,
                workingDirectory: cwd,
                preferredTerminalID: context.preferredTerminalID,
                openMode: context.terminalOpenMode
            )
            return
        }

        if openMissingBinaryFallback(entry: entry) { return }
        throw HistoryOpenError.sourceUnavailable(displayName)
    }

    func fetchFromSessionIndex(at indexPath: String, limit: Int) -> [HistoryEntry] {
        guard let content = try? String(contentsOfFile: indexPath, encoding: .utf8) else {
            return []
        }

        struct RawRecord {
            let sessionID: String
            let title: String?
            let cwd: String?
            let updatedAt: Date
            let statePath: String
        }

        var records: [RawRecord] = []
        var seen = Set<String>()

        // Reverse iterate so latest index entries come first
        let lines = content.split(whereSeparator: \.isNewline).reversed()
        for line in lines {
            guard let data = String(line).data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let sessionID = obj["sessionId"] as? String,
                  let sessionDir = obj["sessionDir"] as? String,
                  seen.insert(sessionID).inserted else {
                continue
            }

            let statePath = (sessionDir as NSString).appendingPathComponent("state.json")
            var title: String?
            var cwd = obj["workDir"] as? String
            var updatedAt: Date?
            var archived = false

            if let stateData = try? Data(contentsOf: URL(fileURLWithPath: statePath)),
               let state = try? JSONSerialization.jsonObject(with: stateData) as? [String: Any] {
                archived = (state["archived"] as? Bool) ?? false
                if let stateTitle = state["title"] as? String, !stateTitle.isEmpty {
                    title = stateTitle
                } else if let lastPrompt = state["lastPrompt"] as? String, !lastPrompt.isEmpty {
                    title = lastPrompt
                }
                if let stateCwd = state["cwd"] as? String, !stateCwd.isEmpty {
                    cwd = stateCwd
                }
                updatedAt = AgentSessionHelpers.parseTimestamp(state["updatedAt"])
                    ?? AgentSessionHelpers.parseTimestamp(state["createdAt"])
            }

            if archived { continue }

            let effectiveDate = updatedAt
                ?? ((try? URL(fileURLWithPath: statePath).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
            records.append(RawRecord(
                sessionID: sessionID,
                title: title,
                cwd: cwd,
                updatedAt: effectiveDate,
                statePath: statePath
            ))
        }

        records.sort { $0.updatedAt > $1.updatedAt }

        return records.prefix(limit).map { rec in
            AgentSessionHelpers.makeAgentEntry(
                sourceID: id,
                sourceDisplayName: displayName,
                sessionID: rec.sessionID,
                rawTitle: rec.title,
                workingDirectory: rec.cwd,
                transcriptPath: rec.statePath,
                lastOpened: rec.updatedAt,
                searchAliases: searchAliases,
                searchPrefixes: ["kimi", "kc"]
            )
        }
    }
}
