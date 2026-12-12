import Foundation
import SQLite3
import XCTest
@testable import WorkspaceSpotlightCore

final class ProviderParsingTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("WorkspaceSpotlightTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    func testVSCodeStorageJSONAndRemoteParsing() throws {
        let projA = tempDir.appendingPathComponent("alpha-app", isDirectory: true)
        let projB = tempDir.appendingPathComponent("beta-lib", isDirectory: true)
        try FileManager.default.createDirectory(at: projA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: projB, withIntermediateDirectories: true)

        let json: [String: Any] = [
            "windowsState": [
                "lastActiveWindow": [
                    "folder": projA.absoluteString
                ]
            ],
            "lastKnownMenubarData": [
                "menus": [
                    "File": [
                        "items": [
                            [
                                "id": "submenuitem.MenubarRecentMenu",
                                "submenu": [
                                    "items": [
                                        [
                                            "id": "openRecentFolder",
                                            "uri": ["scheme": "file", "path": projB.path],
                                            "label": projB.path
                                        ],
                                        [
                                            "id": "openRecentFolder",
                                            "uri": [
                                                "external": "vscode-remote://ssh-remote%2Bdevbox/home/user/repo",
                                                "scheme": "vscode-remote",
                                                "authority": "ssh-remote+devbox",
                                                "path": "/home/user/repo"
                                            ],
                                            "label": "~/repo [SSH: devbox]"
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]

        let data = try JSONSerialization.data(withJSONObject: json)
        let provider = VSCodeFamilyProvider.builtInProviders()[0]
        let entries = provider.parseStorageJSON(data: data)

        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries[0].title, "alpha-app")
        XCTAssertEqual(entries[0].kind, .localFolder)
        XCTAssertEqual(entries[1].title, "beta-lib")
        XCTAssertEqual(entries[2].title, "repo")
        XCTAssertEqual(entries[2].kind, .remoteSSH)
        XCTAssertEqual(entries[2].target, .uri("vscode-remote://ssh-remote%2Bdevbox/home/user/repo"))
    }

    func testVSCodeRecentlyOpenedJSONParsing() throws {
        let proj = tempDir.appendingPathComponent("my-project", isDirectory: true)
        let wsFile = tempDir.appendingPathComponent("mono.code-workspace")
        try FileManager.default.createDirectory(at: proj, withIntermediateDirectories: true)
        try "{}".write(to: wsFile, atomically: true, encoding: .utf8)

        let json: [String: Any] = [
            "entries": [
                ["folderUri": proj.absoluteString],
                ["workspace": ["configPath": wsFile.absoluteString]],
                ["folderUri": "vscode-remote://tunnel%2Bworkstation/srv/app"]
            ]
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        let provider = VSCodeFamilyProvider.builtInProviders()[0]
        let entries = provider.parseRecentlyOpenedJSON(data: data)

        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries[0].title, "my-project")
        XCTAssertEqual(entries[1].title, "mono")
        XCTAssertEqual(entries[1].kind, .workspaceFile)
        XCTAssertEqual(entries[2].title, "app")
        XCTAssertEqual(entries[2].kind, .remoteTunnel)
    }

    func testZedSQLiteLocalMultiPathAndRemoteParsing() throws {
        let dbURL = tempDir.appendingPathComponent("db.sqlite")
        let localA = tempDir.appendingPathComponent("zed-proj-a", isDirectory: true)
        let localB = tempDir.appendingPathComponent("zed-proj-b", isDirectory: true)
        try FileManager.default.createDirectory(at: localA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: localB, withIntermediateDirectories: true)

        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }

        let schema = """
        CREATE TABLE remote_connections (
            id INTEGER PRIMARY KEY,
            kind TEXT NOT NULL,
            host TEXT,
            port INTEGER,
            user TEXT
        );
        CREATE TABLE workspaces (
            workspace_id INTEGER PRIMARY KEY,
            paths TEXT,
            remote_connection_id INTEGER,
            timestamp TEXT NOT NULL
        );
        INSERT INTO remote_connections (id, kind, host, port, user)
        VALUES (1, 'ssh', 'gpu-server', 2222, 'alice');
        INSERT INTO workspaces (workspace_id, paths, remote_connection_id, timestamp)
        VALUES
            (1, '', NULL, '2026-12-10 10:00:00'),
            (2, '\(localA.path)', NULL, '2026-12-11 10:00:00'),
            (3, '\(localA.path)\n\(localB.path)', NULL, '2026-12-11 11:00:00'),
            (4, '/home/alice/kernel', 1, '2026-12-12 09:30:00');
        """
        XCTAssertEqual(sqlite3_exec(db, schema, nil, nil, nil), SQLITE_OK)

        let provider = ZedProvider.builtInProviders()[0]
        let entries = provider.fetchWorkspaces(fromSQLiteAt: dbURL.path, limit: 10, checkLocalExistence: true)

        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries[0].title, "kernel")
        XCTAssertEqual(entries[0].kind, .remoteSSH)
        XCTAssertEqual(entries[0].target.sshURLString, "ssh://alice@gpu-server:2222/home/alice/kernel")

        XCTAssertEqual(entries[1].title, "zed-proj-a + zed-proj-b")
        XCTAssertEqual(entries[1].target, .multiPath([localA.path, localB.path]))

        XCTAssertEqual(entries[2].title, "zed-proj-a")
        XCTAssertEqual(entries[2].target, .filePath(localA.path))
    }

    func testJetBrainsRecentProjectsXMLParsing() throws {
        let xml = """
        <application>
          <component name="RecentProjectsManager">
            <option name="additionalInfo">
              <map>
                <entry key="$USER_HOME$/source/older-repo">
                  <value>
                    <RecentProjectMetaInfo projectWorkspaceId="1">
                      <option name="projectOpenTimestamp" value="1700000000000" />
                    </RecentProjectMetaInfo>
                  </value>
                </entry>
                <entry key="$USER_HOME$/source/newer-repo">
                  <value>
                    <RecentProjectMetaInfo projectWorkspaceId="2">
                      <option name="projectOpenTimestamp" value="1760000000000" />
                    </RecentProjectMetaInfo>
                  </value>
                </entry>
              </map>
            </option>
          </component>
        </application>
        """
        let provider = JetBrainsProvider.builtInProviders()[0]
        let entries = provider.parseRecentProjectsXML(
            data: Data(xml.utf8),
            limit: 10,
            checkLocalExistence: false
        )

        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].title, "newer-repo")
        XCTAssertEqual(entries[1].title, "older-repo")
    }

    @MainActor
    func testSyncCoordinatorTogglesAndMissingEditorProtection() async throws {
        let mockIndexer = MockSearchIndexer()
        let suiteName = "WorkspaceSpotlightTest-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let prefs = PreferencesStore(defaults: defaults, cacheDirectoryURL: tempDir)

        let installedProvider = FakeEditorProvider(
            id: "fake-installed",
            displayName: "Fake Installed",
            installed: true,
            entries: [
                WorkspaceEntry(
                    editorID: "fake-installed",
                    editorDisplayName: "Fake Installed",
                    title: "demo",
                    subtitle: "~/demo",
                    kind: .localFolder,
                    target: .filePath("/tmp/demo")
                )
            ]
        )
        let missingProvider = FakeEditorProvider(
            id: "fake-missing",
            displayName: "Fake Missing",
            installed: false,
            entries: []
        )

        let coordinator = SyncCoordinator(
            providers: [installedProvider, missingProvider],
            preferences: prefs,
            indexer: mockIndexer
        )
        coordinator.detectEditors()
        await coordinator.syncAll()

        XCTAssertEqual(coordinator.totalIndexedCount, 1)
        let indexedCount = await mockIndexer.indexedCount(for: "fake-installed")
        XCTAssertEqual(indexedCount, 1)

        // Opening an entry triggers in-place touch to reinforce Spotlight Top Hit ranking
        let openedID = installedProvider.entries[0].id
        XCTAssertTrue(coordinator.openWorkspace(uniqueIdentifier: openedID))
        try await Task.sleep(nanoseconds: 100_000_000)
        let touched = await mockIndexer.wasTouched(openedID)
        XCTAssertTrue(touched)

        // Attempt to enable missing editor must be ignored
        coordinator.setEditorEnabled("fake-missing", enabled: true)
        XCTAssertFalse(coordinator.statuses.first(where: { $0.id == "fake-missing" })!.isEnabled)

        // Disabling installed editor clears its Spotlight items
        coordinator.setEditorEnabled("fake-installed", enabled: false)
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(coordinator.totalIndexedCount, 0)
        let cleared = await mockIndexer.wasCleared("fake-installed")
        XCTAssertTrue(cleared)
    }

    func testSpotlightItemExactTitleRankingAndPrefixes() {
        let indexer = SpotlightIndexer()
        let entry = WorkspaceEntry(
            editorID: "vscode",
            editorDisplayName: "Visual Studio Code",
            title: "vlsi-cad",
            subtitle: "~/source/vlsi-cad",
            kind: .localFolder,
            target: .filePath("/tmp/vlsi-cad"),
            lastOpened: Date(),
            keywords: ["vlsi-cad", "vscode"],
            searchPrefixes: ["vs", "vsc", "code", "vscode"]
        )

        let topItem = indexer.makeSearchableItem(
            for: entry,
            rankIndex: 0,
            domain: SpotlightIndexer.domainIdentifier(for: "vscode"),
            iconData: nil
        )
        let lowerItem = indexer.makeSearchableItem(
            for: entry,
            rankIndex: 10,
            domain: SpotlightIndexer.domainIdentifier(for: "vscode"),
            iconData: nil
        )

        XCTAssertEqual(topItem.attributeSet.title, "vlsi-cad")
        XCTAssertEqual(topItem.attributeSet.displayName, "vlsi-cad")
        XCTAssertEqual(topItem.attributeSet.rankingHint?.intValue, 100)
        XCTAssertLessThan(lowerItem.attributeSet.rankingHint?.intValue ?? 100, 100)
        XCTAssertGreaterThanOrEqual(lowerItem.attributeSet.rankingHint?.intValue ?? 0, 50)

        let alternates = topItem.attributeSet.alternateNames ?? []
        XCTAssertTrue(alternates.contains("vs vlsi-cad"))
        XCTAssertTrue(alternates.contains("vsc vlsi-cad"))
        XCTAssertTrue(alternates.contains("code vlsi-cad"))
        XCTAssertTrue(alternates.contains("ws vlsi-cad"))
    }

    func testLocalizationFilesParity() throws {
        // Locate package root from this test file
        let resourcesDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources", isDirectory: true)

        let locales = ["en", "zh-Hans", "zh-Hant", "ja"]
        var keySets: [String: Set<String>] = [:]

        for locale in locales {
            let fileURL = resourcesDir
                .appendingPathComponent("\(locale).lproj", isDirectory: true)
                .appendingPathComponent("Localizable.strings")
            let data = try Data(contentsOf: fileURL)
            let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
            guard let dict = plist as? [String: String] else {
                XCTFail("Expected [String: String] dictionary in \(fileURL.path)")
                return
            }
            XCTAssertFalse(dict.isEmpty, "\(locale) strings should not be empty")
            keySets[locale] = Set(dict.keys)
        }

        let baseKeys = keySets["en"]!
        for locale in locales where locale != "en" {
            XCTAssertEqual(keySets[locale], baseKeys, "Keys mismatch between en and \(locale)")
        }
    }
}

private actor MockSearchIndexer: SearchIndexer {
    private var indexedByEditor: [String: [WorkspaceEntry]] = [:]
    private var clearedEditors: [String] = []
    private var touchedIDs: [String] = []
    private var deletedStaleIDs: [String] = []

    func index(
        entries: [WorkspaceEntry],
        staleIDs: [String],
        forEditor editorID: String,
        appURL: URL?
    ) async throws {
        indexedByEditor[editorID] = entries
        deletedStaleIDs.append(contentsOf: staleIDs)
    }

    func touch(entry: WorkspaceEntry, appURL: URL?) async throws {
        touchedIDs.append(entry.id)
    }

    func clear(editorID: String) async throws {
        indexedByEditor[editorID] = nil
        clearedEditors.append(editorID)
    }

    func clearAll() async throws {
        indexedByEditor.removeAll()
    }

    func indexedCount(for editorID: String) -> Int {
        indexedByEditor[editorID]?.count ?? 0
    }

    func wasCleared(_ editorID: String) -> Bool {
        clearedEditors.contains(editorID)
    }

    func wasTouched(_ id: String) -> Bool {
        touchedIDs.contains(id)
    }
}

private struct FakeEditorProvider: EditorProvider {
    let id: String
    let displayName: String
    let searchAliases: [String] = []
    let supportedBundleIdentifiers: [String] = []
    let fallbackAppNames: [String] = []
    let installed: Bool
    let entries: [WorkspaceEntry]

    func detectInstallation() -> EditorInstallation {
        installed
            ? EditorInstallation(isInstalled: true, appURL: URL(fileURLWithPath: "/Applications/Fake.app"), bundleIdentifier: "fake.app")
            : .notInstalled
    }

    func watchPaths() -> [String] { [] }
    func fetchRecentWorkspaces(limit: Int) -> [WorkspaceEntry] { Array(entries.prefix(limit)) }
    func open(workspace: WorkspaceEntry, installation: EditorInstallation) throws {}
}
