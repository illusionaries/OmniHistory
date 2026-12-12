import Foundation
import SQLite3
import XCTest
@testable import OmniHistoryCore

final class OmniHistoryTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OmniHistoryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    // MARK: - Editors

    func testVSCodeParsingAndPrefixes() throws {
        let proj = tempDir.appendingPathComponent("alpha-app", isDirectory: true)
        try FileManager.default.createDirectory(at: proj, withIntermediateDirectories: true)

        let json: [String: Any] = [
            "entries": [
                ["folderUri": proj.absoluteString],
                ["folderUri": "vscode-remote://ssh-remote%2Bdevbox/home/user/repo"]
            ]
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        let provider = VSCodeFamilyProvider.builtInProviders()[0]
        let entries = provider.parseRecentlyOpenedJSON(data: data)

        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].title, "alpha-app")
        XCTAssertTrue(entries[0].searchPrefixes.contains("vsc"))
        XCTAssertTrue(entries[0].searchPrefixes.contains("vs"))
        XCTAssertEqual(entries[1].kind, .remoteSSH)
    }

    func testZedSQLiteParsing() throws {
        let dbURL = tempDir.appendingPathComponent("zed.sqlite")
        let localA = tempDir.appendingPathComponent("proj-a", isDirectory: true)
        try FileManager.default.createDirectory(at: localA, withIntermediateDirectories: true)

        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }

        let sql = """
        CREATE TABLE remote_connections (id INTEGER PRIMARY KEY, kind TEXT NOT NULL, host TEXT, port INTEGER, user TEXT);
        CREATE TABLE workspaces (workspace_id INTEGER PRIMARY KEY, paths TEXT, remote_connection_id INTEGER, timestamp TEXT NOT NULL);
        INSERT INTO remote_connections VALUES (1, 'ssh', 'gpu-box', 2222, 'alice');
        INSERT INTO workspaces VALUES (1, '\(localA.path)', NULL, '2026-12-10 10:00:00');
        INSERT INTO workspaces VALUES (2, '/home/alice/kernel', 1, '2026-12-12 09:30:00');
        """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)

        let entries = ZedProvider.builtInProviders()[0].fetchWorkspaces(fromSQLiteAt: dbURL.path, limit: 10, checkLocalExistence: true)
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].title, "kernel")
        XCTAssertEqual(entries[0].target.sshURLString, "ssh://alice@gpu-box:2222/home/alice/kernel")
        XCTAssertEqual(entries[1].title, "proj-a")
    }

    func testJetBrainsXMLParsing() throws {
        let xml = """
        <application><component name="RecentProjectsManager"><option name="additionalInfo"><map>
          <entry key="$USER_HOME$/source/older"><value><RecentProjectMetaInfo><option name="projectOpenTimestamp" value="1700000000000"/></RecentProjectMetaInfo></value></entry>
          <entry key="$USER_HOME$/source/newer"><value><RecentProjectMetaInfo><option name="projectOpenTimestamp" value="1760000000000"/></RecentProjectMetaInfo></value></entry>
        </map></option></component></application>
        """
        let entries = JetBrainsProvider.builtInProviders()[0].parseRecentProjectsXML(data: Data(xml.utf8), limit: 10, checkLocalExistence: false)
        XCTAssertEqual(entries.map(\.title), ["newer", "older"])
    }

    // MARK: - Coding Agents

    func testAntigravityOpenCodeAndCodexSQLiteProviders() throws {
        // Antigravity
        let agyDB = tempDir.appendingPathComponent("agy.db")
        var db1: OpaquePointer?
        XCTAssertEqual(sqlite3_open(agyDB.path, &db1), SQLITE_OK)
        defer { sqlite3_close(db1) }
        XCTAssertEqual(sqlite3_exec(db1, """
        CREATE TABLE conversation_summaries (
            conversation_id TEXT PRIMARY KEY, title TEXT NOT NULL, preview TEXT NOT NULL,
            workspace_uris TEXT NOT NULL, last_modified_time TEXT NOT NULL,
            parent_conversation_id TEXT NOT NULL DEFAULT '', killed INTEGER NOT NULL DEFAULT 0
        );
        INSERT INTO conversation_summaries VALUES ('conv-1', 'Build OmniHistory', '', '["file:///tmp/demo"]', '2026-12-12 15:00:00', '', 0);
        INSERT INTO conversation_summaries VALUES ('sub-1', 'Subagent', '', '["file:///tmp/demo"]', '2026-12-12 15:01:00', 'conv-1', 0);
        """, nil, nil, nil), SQLITE_OK)
        let agyEntries = AntigravityAgentProvider(baseDir: tempDir.path).fetchFromSQLite(at: agyDB.path, limit: 10)
        XCTAssertEqual(agyEntries.count, 1)
        XCTAssertEqual(agyEntries[0].title, "Build OmniHistory")

        // OpenCode
        let ocDB = tempDir.appendingPathComponent("opencode.db")
        var db2: OpaquePointer?
        XCTAssertEqual(sqlite3_open(ocDB.path, &db2), SQLITE_OK)
        defer { sqlite3_close(db2) }
        XCTAssertEqual(sqlite3_exec(db2, """
        CREATE TABLE session (id TEXT PRIMARY KEY, parent_id TEXT, directory TEXT NOT NULL, title TEXT NOT NULL, time_updated INTEGER NOT NULL, time_archived INTEGER);
        INSERT INTO session VALUES ('ses_1', NULL, '/tmp/proj', 'Refactor parser', 1789574191954, NULL);
        INSERT INTO session VALUES ('ses_archived', NULL, '/tmp/proj', 'Old', 1789574191955, 1789574191956);
        """, nil, nil, nil), SQLITE_OK)
        let ocEntries = OpenCodeProvider(dataDir: tempDir.path).fetchFromSQLite(at: ocDB.path, limit: 10)
        XCTAssertEqual(ocEntries.count, 1)
        XCTAssertEqual(ocEntries[0].title, "Refactor parser")

        // Codex
        let codexDB = tempDir.appendingPathComponent("state_5.sqlite")
        var db3: OpaquePointer?
        XCTAssertEqual(sqlite3_open(codexDB.path, &db3), SQLITE_OK)
        defer { sqlite3_close(db3) }
        XCTAssertEqual(sqlite3_exec(db3, """
        CREATE TABLE threads (id TEXT PRIMARY KEY, rollout_path TEXT NOT NULL, updated_at INTEGER NOT NULL, updated_at_ms INTEGER, cwd TEXT NOT NULL, title TEXT NOT NULL, name TEXT, first_user_message TEXT NOT NULL, archived INTEGER NOT NULL DEFAULT 0, git_branch TEXT);
        INSERT INTO threads VALUES ('thr_1', '/tmp/r.jsonl', 1789500000, 1789500000000, '/tmp/app', 'Fix test suite', NULL, 'Fix tests', 0, 'main');
        """, nil, nil, nil), SQLITE_OK)
        let codexEntries = CodexProvider(baseDir: tempDir.path).fetchFromStateSQLite(at: codexDB.path, limit: 10)
        XCTAssertEqual(codexEntries.count, 1)
        XCTAssertEqual(codexEntries[0].title, "Fix test suite")
        XCTAssertTrue(codexEntries[0].keywords.contains("main"))
    }

    func testFileBasedAgentProvidersClaudeKimiDshOmpPi() throws {
        // Claude Code
        let claudeProj = tempDir.appendingPathComponent("claude/projects/-tmp-app", isDirectory: true)
        try FileManager.default.createDirectory(at: claudeProj, withIntermediateDirectories: true)
        let claudeFile = claudeProj.appendingPathComponent("session-claude-1.jsonl")
        try """
        {"type":"user","cwd":"/tmp/app","timestamp":"2026-12-10T10:00:00Z","message":{"role":"user","content":"Implement caching layer"}}
        """.write(to: claudeFile, atomically: true, encoding: .utf8)
        let claudeEntries = ClaudeCodeProvider(baseDir: tempDir.appendingPathComponent("claude").path).fetchRecentEntries(limit: 10)
        XCTAssertEqual(claudeEntries.count, 1)
        XCTAssertEqual(claudeEntries[0].title, "Implement caching layer")

        // Kimi Code
        let kimiBase = tempDir.appendingPathComponent("kimi", isDirectory: true)
        let kimiSessDir = kimiBase.appendingPathComponent("sessions/s1", isDirectory: true)
        try FileManager.default.createDirectory(at: kimiSessDir, withIntermediateDirectories: true)
        try """
        {"id":"s1","cwd":"/tmp/kimi","archived":false,"title":"Optimize shader","updatedAt":1796890750454}
        """.write(to: kimiSessDir.appendingPathComponent("state.json"), atomically: true, encoding: .utf8)
        try """
        {"sessionId":"s1","sessionDir":"\(kimiSessDir.path)","workDir":"/tmp/kimi"}
        """.write(to: kimiBase.appendingPathComponent("session_index.jsonl"), atomically: true, encoding: .utf8)
        let kimiEntries = KimiCodeProvider(baseDir: kimiBase.path).fetchRecentEntries(limit: 10)
        XCTAssertEqual(kimiEntries.count, 1)
        XCTAssertEqual(kimiEntries[0].title, "Optimize shader")

        // dsh
        let dshCache = tempDir.appendingPathComponent("dsh/storages/session_projcache/sessions", isDirectory: true)
        try FileManager.default.createDirectory(at: dshCache, withIntermediateDirectories: true)
        try """
        {"version":7,"record":{"identity":{"cwd":"/tmp/dsh","createdAt":1796353125930},"rows":{"title":{"val":"Tune kernel"},"sessionListMetadata":{"val":{"blank":false,"lastPromptAt":1797053476969}}}}}
        """.write(to: dshCache.appendingPathComponent("session-dsh-1.json"), atomically: true, encoding: .utf8)
        let dshEntries = DshProvider(baseDir: tempDir.appendingPathComponent("dsh").path).fetchRecentEntries(limit: 10)
        XCTAssertEqual(dshEntries.count, 1)
        XCTAssertEqual(dshEntries[0].title, "Tune kernel")

        // OMP
        let ompSess = tempDir.appendingPathComponent("omp/sessions/proj", isDirectory: true)
        try FileManager.default.createDirectory(at: ompSess, withIntermediateDirectories: true)
        try """
        {"type":"title","title":"Configure TLS","updatedAt":"2026-12-10T14:45:45Z"}
        {"type":"session","id":"omp-1","cwd":"/tmp/omp","timestamp":"2026-12-10T14:44:39Z"}
        """.write(to: ompSess.appendingPathComponent("s.jsonl"), atomically: true, encoding: .utf8)
        let ompEntries = OmpProvider(agentDir: tempDir.appendingPathComponent("omp").path).fetchRecentEntries(limit: 10)
        XCTAssertEqual(ompEntries.count, 1)
        XCTAssertEqual(ompEntries[0].title, "Configure TLS")

        // Pi
        let piSess = tempDir.appendingPathComponent("pi/sessions/proj", isDirectory: true)
        try FileManager.default.createDirectory(at: piSess, withIntermediateDirectories: true)
        try """
        {"type":"session","id":"pi-1","cwd":"/tmp/pi","timestamp":"2026-10-18T15:51:20Z"}
        {"type":"message","message":{"role":"user","content":[{"type":"text","text":"Explain architecture"}]}}
        """.write(to: piSess.appendingPathComponent("s.jsonl"), atomically: true, encoding: .utf8)
        let piEntries = PiProvider(agentDir: tempDir.appendingPathComponent("pi").path).fetchRecentEntries(limit: 10)
        XCTAssertEqual(piEntries.count, 1)
        XCTAssertEqual(piEntries[0].title, "Explain architecture")

        // Nerd Font PUA glyph cleanup & HTML entity unescaping
        let cleaned = PathUtilities.cleanSessionTitle("\u{F06A9} PRIV: Fix Privacy &amp; Security pane")
        XCTAssertEqual(cleaned, "PRIV: Fix Privacy & Security pane")
    }

    // MARK: - SSH Config

    func testSSHConfigParsingWithIncludesAndWildcards() throws {
        let sshDir = tempDir.appendingPathComponent("ssh", isDirectory: true)
        let confD = sshDir.appendingPathComponent("config.d", isDirectory: true)
        try FileManager.default.createDirectory(at: confD, withIntermediateDirectories: true)

        try """
        Host extra-node
            HostName 203.0.113.10
            User deploy
            Port 2200
        """.write(to: confD.appendingPathComponent("extra.conf"), atomically: true, encoding: .utf8)

        let mainConfig = sshDir.appendingPathComponent("config")
        try """
        Include config.d/*

        Host *
            ServerAliveInterval 60

        Host build-server prod-box
            HostName 198.51.100.5
            User ubuntu
        """.write(to: mainConfig, atomically: true, encoding: .utf8)

        let entries = SSHHostProvider(sshConfigPath: mainConfig.path).fetchRecentEntries(limit: 20)
        XCTAssertEqual(entries.map(\.title), ["extra-node", "build-server", "prod-box"])
        XCTAssertTrue(entries[0].subtitle.contains("deploy@203.0.113.10"))
        XCTAssertTrue(entries[0].subtitle.contains("2200"))
    }

    // MARK: - Tiered Ranking, Missing Binary Badge & Coordinator

    func testTieredSpotlightRankingAndMissingBinaryBadge() {
        let indexer = SpotlightIndexer()

        let editorEntry = HistoryEntry(
            sourceID: "vscode", sourceDisplayName: "Visual Studio Code", category: .editor,
            title: "demo", subtitle: "~/demo", kind: .localFolder, target: .filePath("/tmp/demo"),
            searchPrefixes: ["vs", "vsc"]
        )
        let sshEntry = HistoryEntry(
            sourceID: "ssh-hosts", sourceDisplayName: "SSH Hosts", category: .sshHost,
            title: "prod", subtitle: "ubuntu@198.51.100.5", kind: .sshHost,
            target: .sshHost(alias: "prod", hostName: "198.51.100.5", user: "ubuntu", port: nil),
            searchPrefixes: ["ssh"]
        )
        let agentEntry = HistoryEntry(
            sourceID: "claude-code", sourceDisplayName: "Claude Code", category: .codingAgent,
            title: "Fix bug", subtitle: "~/demo", kind: .agentSession,
            target: .agentSession(sessionID: "s1", workingDirectory: "/tmp/demo", transcriptPath: nil),
            searchPrefixes: ["claude", "cc"]
        )

        let edItem = indexer.makeSearchableItem(for: editorEntry, rankIndex: 0, domain: "d1", iconData: nil, isMissingBinary: false)
        let sshItem = indexer.makeSearchableItem(for: sshEntry, rankIndex: 0, domain: "d2", iconData: nil, isMissingBinary: false)
        let agItem = indexer.makeSearchableItem(for: agentEntry, rankIndex: 0, domain: "d3", iconData: nil, isMissingBinary: true)

        XCTAssertEqual(edItem.attributeSet.rankingHint?.intValue, 100)
        XCTAssertEqual(sshItem.attributeSet.rankingHint?.intValue, 95)
        XCTAssertEqual(agItem.attributeSet.rankingHint?.intValue, 85)
        XCTAssertTrue((agItem.attributeSet.contentDescription ?? "").contains("App/CLI Missing"))
        XCTAssertTrue((edItem.attributeSet.alternateNames ?? []).contains("vsc demo"))
    }

    @MainActor
    func testCoordinatorHistoryOnlySourceAndTouch() async throws {
        let mockIndexer = MockSearchIndexer()
        let suiteName = "OmniHistoryTest-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let prefs = PreferencesStore(defaults: defaults, cacheDirectoryURL: tempDir)

        let entry = HistoryEntry(
            sourceID: "ghost-agent", sourceDisplayName: "Ghost Agent", category: .codingAgent,
            title: "Past session", subtitle: "~/proj", kind: .agentSession,
            target: .agentSession(sessionID: "g1", workingDirectory: "/tmp", transcriptPath: nil)
        )
        let historyOnlyProvider = FakeHistoryProvider(
            id: "ghost-agent",
            displayName: "Ghost Agent",
            category: .codingAgent,
            availability: SourceAvailability(state: .historyOnlyMissingBinary, hasLocalHistory: true),
            entries: [entry]
        )
        let unavailableProvider = FakeHistoryProvider(
            id: "absent-editor",
            displayName: "Absent Editor",
            category: .editor,
            availability: .unavailable,
            entries: []
        )

        let coordinator = SyncCoordinator(
            providers: [historyOnlyProvider, unavailableProvider],
            preferences: prefs,
            indexer: mockIndexer
        )
        coordinator.detectAll(refreshShellPath: false)
        await coordinator.syncAll()

        XCTAssertEqual(coordinator.totalIndexedCount, 1)
        let missingFlag = await mockIndexer.lastMissingBinaryFlag(for: "ghost-agent")
        XCTAssertEqual(missingFlag, true)

        XCTAssertTrue(coordinator.openEntry(uniqueIdentifier: entry.id))
        try await Task.sleep(nanoseconds: 100_000_000)
        let touched = await mockIndexer.wasTouched(entry.id)
        XCTAssertTrue(touched)

        // Unavailable source cannot be enabled
        coordinator.setSourceEnabled("absent-editor", enabled: true)
        XCTAssertFalse(coordinator.statuses.first(where: { $0.id == "absent-editor" })!.isEnabled)

        // Kimi Code and dsh are disabled under current limitations
        XCTAssertEqual(KimiCodeProvider(baseDir: tempDir.path).detectAvailability().state, .unsupportedLimitation)
        XCTAssertFalse(KimiCodeProvider(baseDir: tempDir.path).detectAvailability().canIndex)
        XCTAssertEqual(DshProvider(baseDir: tempDir.path).detectAvailability().state, .unsupportedLimitation)
        XCTAssertFalse(DshProvider(baseDir: tempDir.path).detectAvailability().canIndex)

        // Default terminal open mode is New Tab
        XCTAssertEqual(prefs.terminalOpenMode, .newTab)
        coordinator.setTerminalOpenMode(.newWindow)
        XCTAssertEqual(prefs.terminalOpenMode, .newWindow)

        // Default app language follows system, updates live, and persists
        XCTAssertEqual(prefs.appLanguage, .system)
        coordinator.setAppLanguage(.ja)
        XCTAssertEqual(prefs.appLanguage, .ja)
        XCTAssertEqual(L10n.currentLanguage, .ja)
        coordinator.setAppLanguage(.system)
        XCTAssertEqual(L10n.currentLanguage, .system)

        // Menu bar icon is visible by default and persists toggles
        XCTAssertTrue(prefs.showMenuBarIcon)
        XCTAssertTrue(coordinator.showMenuBarIcon)
        coordinator.setShowMenuBarIcon(false)
        XCTAssertFalse(prefs.showMenuBarIcon)
        XCTAssertFalse(coordinator.showMenuBarIcon)
        coordinator.setShowMenuBarIcon(true)
        XCTAssertTrue(prefs.showMenuBarIcon)
        XCTAssertTrue(coordinator.showMenuBarIcon)

        // Cached entries preserve indexing order for source inspection
        let cached = coordinator.cachedEntries(forSource: "ghost-agent")
        XCTAssertEqual(cached.map(\.id), [entry.id])
    }

    func testLocalizationFilesParity() throws {
        let resourcesDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources", isDirectory: true)

        let locales = ["en", "zh-Hans", "zh-Hant", "ja", "en-gpt", "zh-gpt"]
        var keySets: [String: Set<String>] = [:]

        for locale in locales {
            let fileURL = resourcesDir
                .appendingPathComponent("\(locale).lproj", isDirectory: true)
                .appendingPathComponent("Localizable.strings")
            let data = try Data(contentsOf: fileURL)
            let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
            guard let dict = plist as? [String: String] else {
                XCTFail("Expected [String: String] in \(fileURL.path)")
                return
            }
            XCTAssertFalse(dict.isEmpty)
            keySets[locale] = Set(dict.keys)
        }

        let baseKeys = keySets["en"]!
        for locale in locales where locale != "en" {
            XCTAssertEqual(keySets[locale], baseKeys, "Key mismatch between en and \(locale)")
        }
    }
}

private actor MockSearchIndexer: SearchIndexer {
    private var indexed: [String: [HistoryEntry]] = [:]
    private var missingFlags: [String: Bool] = [:]
    private var touched: [String] = []
    private var cleared: [String] = []

    func index(entries: [HistoryEntry], staleIDs: [String], context: IndexContext) async throws {
        indexed[context.sourceID] = entries
        missingFlags[context.sourceID] = context.isMissingBinary
    }

    func touch(entry: HistoryEntry, context: IndexContext) async throws {
        touched.append(entry.id)
    }

    func clear(sourceID: String) async throws {
        indexed[sourceID] = nil
        cleared.append(sourceID)
    }

    func clearAll() async throws {
        indexed.removeAll()
    }

    func lastMissingBinaryFlag(for sourceID: String) -> Bool? {
        missingFlags[sourceID]
    }

    func wasTouched(_ id: String) -> Bool {
        touched.contains(id)
    }
}

private struct FakeHistoryProvider: HistoryProvider {
    let id: String
    let displayName: String
    let category: SourceCategory
    let searchAliases: [String] = []
    let availability: SourceAvailability
    let entries: [HistoryEntry]

    func hasLocalHistory() -> Bool { availability.hasLocalHistory }
    func detectAvailability() -> SourceAvailability { availability }
    func watchPaths() -> [String] { [] }
    func fetchRecentEntries(limit: Int) -> [HistoryEntry] { Array(entries.prefix(limit)) }
    func open(entry: HistoryEntry, context: OpenContext) throws {}
}
