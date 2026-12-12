import AppKit
import Foundation

public struct VSCodeVariant: Sendable {
    public let id: String
    public let displayName: String
    public let searchAliases: [String]
    public let bundleIdentifiers: [String]
    public let fallbackAppNames: [String]
    public let appSupportFolderName: String
    public let bundledCLIRelativePath: String
    public let isSecondaryWhenMissing: Bool

    public init(
        id: String,
        displayName: String,
        searchAliases: [String],
        bundleIdentifiers: [String],
        fallbackAppNames: [String],
        appSupportFolderName: String,
        bundledCLIRelativePath: String,
        isSecondaryWhenMissing: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.searchAliases = searchAliases
        self.bundleIdentifiers = bundleIdentifiers
        self.fallbackAppNames = fallbackAppNames
        self.appSupportFolderName = appSupportFolderName
        self.bundledCLIRelativePath = bundledCLIRelativePath
        self.isSecondaryWhenMissing = isSecondaryWhenMissing
    }
}

public struct VSCodeFamilyProvider: HistoryProvider {
    public let variant: VSCodeVariant
    private let appSupportBasePath: String

    public var id: String { variant.id }
    public var displayName: String { variant.displayName }
    public var category: SourceCategory { .editor }
    public var searchAliases: [String] { variant.searchAliases }
    public var supportedBundleIdentifiers: [String] { variant.bundleIdentifiers }
    public var fallbackAppNames: [String] { variant.fallbackAppNames }
    public var isSecondaryWhenMissing: Bool { variant.isSecondaryWhenMissing }

    public init(variant: VSCodeVariant, appSupportBasePath: String? = nil) {
        self.variant = variant
        if let appSupportBasePath {
            self.appSupportBasePath = appSupportBasePath
        } else {
            self.appSupportBasePath = (PathUtilities.homeDirectoryPath as NSString)
                .appendingPathComponent("Library/Application Support")
        }
    }

    public static func builtInProviders() -> [VSCodeFamilyProvider] {
        [
            VSCodeFamilyProvider(variant: VSCodeVariant(
                id: "vscode",
                displayName: "Visual Studio Code",
                searchAliases: ["vs", "vsc", "code", "vscode", "vs code", "visual studio code"],
                bundleIdentifiers: ["com.microsoft.VSCode"],
                fallbackAppNames: ["Visual Studio Code"],
                appSupportFolderName: "Code",
                bundledCLIRelativePath: "Contents/Resources/app/bin/code"
            )),
            VSCodeFamilyProvider(variant: VSCodeVariant(
                id: "cursor",
                displayName: "Cursor",
                searchAliases: ["cursor", "cur", "code"],
                bundleIdentifiers: ["com.todesktop.230313mzl4w4u92"],
                fallbackAppNames: ["Cursor"],
                appSupportFolderName: "Cursor",
                bundledCLIRelativePath: "Contents/Resources/app/bin/cursor"
            )),
            VSCodeFamilyProvider(variant: VSCodeVariant(
                id: "vscode-insiders",
                displayName: "VS Code Insiders",
                searchAliases: ["vscode insiders", "code-insiders", "insiders"],
                bundleIdentifiers: ["com.microsoft.VSCodeInsiders"],
                fallbackAppNames: ["Visual Studio Code - Insiders"],
                appSupportFolderName: "Code - Insiders",
                bundledCLIRelativePath: "Contents/Resources/app/bin/code-insiders"
            )),
            VSCodeFamilyProvider(variant: VSCodeVariant(
                id: "windsurf",
                displayName: "Windsurf",
                searchAliases: ["windsurf", "codeium"],
                bundleIdentifiers: ["com.exafunction.windsurf"],
                fallbackAppNames: ["Windsurf"],
                appSupportFolderName: "Windsurf",
                bundledCLIRelativePath: "Contents/Resources/app/bin/windsurf"
            )),
            VSCodeFamilyProvider(variant: VSCodeVariant(
                id: "antigravity-ide",
                displayName: "Antigravity IDE",
                searchAliases: ["antigravity", "agy"],
                bundleIdentifiers: ["com.google.antigravity"],
                fallbackAppNames: ["Antigravity"],
                appSupportFolderName: "Antigravity",
                bundledCLIRelativePath: "Contents/Resources/app/bin/antigravity",
                isSecondaryWhenMissing: true
            )),
            VSCodeFamilyProvider(variant: VSCodeVariant(
                id: "vscodium",
                displayName: "VSCodium",
                searchAliases: ["vscodium", "codium"],
                bundleIdentifiers: ["com.vscodium", "VSCodium"],
                fallbackAppNames: ["VSCodium"],
                appSupportFolderName: "VSCodium",
                bundledCLIRelativePath: "Contents/Resources/app/bin/codium",
                isSecondaryWhenMissing: true
            ))
        ]
    }

    private var userDir: String {
        ((appSupportBasePath as NSString)
            .appendingPathComponent(variant.appSupportFolderName) as NSString)
            .appendingPathComponent("User")
    }

    private var globalStorageDir: String {
        (userDir as NSString).appendingPathComponent("globalStorage")
    }

    private var workspaceStorageDir: String {
        (userDir as NSString).appendingPathComponent("workspaceStorage")
    }

    private var stateDBPath: String {
        (globalStorageDir as NSString).appendingPathComponent("state.vscdb")
    }

    private var storageJSONPath: String {
        (globalStorageDir as NSString).appendingPathComponent("storage.json")
    }

    public func hasLocalHistory() -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: storageJSONPath) || fm.fileExists(atPath: stateDBPath)
    }

    public func watchPaths() -> [String] {
        [globalStorageDir, storageJSONPath, stateDBPath, workspaceStorageDir]
    }

    public func fetchRecentEntries(limit: Int) -> [HistoryEntry] {
        var collected: [HistoryEntry] = []
        var seenCanonicalKeys = Set<String>()

        func appendIfNew(_ entry: HistoryEntry) {
            if seenCanonicalKeys.insert(entry.target.canonicalKey).inserted {
                collected.append(entry)
            }
        }

        for entry in parseStorageJSON(at: storageJSONPath) {
            appendIfNew(entry)
            if collected.count >= limit { return collected }
        }

        for entry in parseStateVSCDB(at: stateDBPath) {
            appendIfNew(entry)
            if collected.count >= limit { return collected }
        }

        for entry in parseWorkspaceStorage(at: workspaceStorageDir, maxScan: max(limit * 3, 120)) {
            appendIfNew(entry)
            if collected.count >= limit { return collected }
        }

        return collected
    }

    public func open(entry: HistoryEntry, context: OpenContext) throws {
        guard context.availability.isExecutableInstalled, let appURL = context.availability.appURL else {
            if openMissingBinaryFallback(entry: entry) { return }
            throw HistoryOpenError.sourceUnavailable(displayName)
        }

        let cliURL = appURL.appendingPathComponent(variant.bundledCLIRelativePath)
        let hasCLI = FileManager.default.isExecutableFile(atPath: cliURL.path)

        switch entry.target {
        case .filePath(let path):
            if hasCLI {
                try launchProcess(executablePath: cliURL.path, arguments: [path])
            } else {
                try openLocalURLs([URL(fileURLWithPath: path)], with: appURL)
            }

        case .uri(let uriString):
            if let localPath = PathUtilities.filePath(fromFileURI: uriString) {
                if hasCLI {
                    try launchProcess(executablePath: cliURL.path, arguments: [localPath])
                } else {
                    try openLocalURLs([URL(fileURLWithPath: localPath)], with: appURL)
                }
                return
            }

            let flag = entry.kind == .workspaceFile ? "--file-uri" : "--folder-uri"
            if hasCLI {
                try launchProcess(executablePath: cliURL.path, arguments: [flag, uriString])
            } else {
                try launchProcess(
                    executablePath: "/usr/bin/open",
                    arguments: ["-a", appURL.path, "--args", flag, uriString]
                )
            }

        case .multiPath(let paths):
            guard !paths.isEmpty else {
                throw HistoryOpenError.invalidTarget("Empty path list")
            }
            if hasCLI {
                try launchProcess(executablePath: cliURL.path, arguments: paths)
            } else {
                try openLocalURLs(paths.map { URL(fileURLWithPath: $0) }, with: appURL)
            }

        case .remoteSSH(let host, _, _, let path):
            let encodedHost = host.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? host
            let normalizedPath = path.hasPrefix("/") ? path : "/\(path)"
            let uri = "vscode-remote://ssh-remote%2B\(encodedHost)\(normalizedPath)"
            if hasCLI {
                try launchProcess(executablePath: cliURL.path, arguments: ["--folder-uri", uri])
            } else {
                try launchProcess(
                    executablePath: "/usr/bin/open",
                    arguments: ["-a", appURL.path, "--args", "--folder-uri", uri]
                )
            }

        default:
            throw HistoryOpenError.invalidTarget("Unsupported target for \(displayName)")
        }
    }

    // MARK: - Parsers

    func parseStateVSCDB(at dbPath: String) -> [HistoryEntry] {
        guard let reader = SQLiteReader(path: dbPath) else { return [] }
        let rows = reader.query(
            "SELECT value FROM ItemTable WHERE key = ? LIMIT 1;",
            bindings: [.text("history.recentlyOpenedPathsList")]
        )
        guard let jsonString = rows.first?["value"]?.stringValue,
              let data = jsonString.data(using: .utf8) else {
            return []
        }
        return parseRecentlyOpenedJSON(data: data)
    }

    func parseRecentlyOpenedJSON(data: Data) -> [HistoryEntry] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["entries"] as? [[String: Any]] else {
            return []
        }

        let now = Date()
        var results: [HistoryEntry] = []
        for (index, item) in entries.enumerated() {
            let syntheticDate = now.addingTimeInterval(-Double(index) * 60)
            let label = item["label"] as? String

            if let folderURI = item["folderUri"] as? String {
                if let entry = makeEntry(fromURI: folderURI, isWorkspaceFile: false, label: label, lastOpened: syntheticDate) {
                    results.append(entry)
                }
            } else if let workspaceDict = item["workspace"] as? [String: Any],
                      let configPath = workspaceDict["configPath"] as? String {
                if let entry = makeEntry(fromURI: configPath, isWorkspaceFile: true, label: label, lastOpened: syntheticDate) {
                    results.append(entry)
                }
            }
        }
        return results
    }

    func parseStorageJSON(at jsonPath: String) -> [HistoryEntry] {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: jsonPath)) else {
            return []
        }
        return parseStorageJSON(data: data)
    }

    func parseStorageJSON(data: Data) -> [HistoryEntry] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }

        let now = Date()
        var results: [HistoryEntry] = []
        var orderIndex = 0

        if let windowsState = root["windowsState"] as? [String: Any] {
            var windowDicts: [[String: Any]] = []
            if let lastActive = windowsState["lastActiveWindow"] as? [String: Any] {
                windowDicts.append(lastActive)
            }
            if let opened = windowsState["openedWindows"] as? [[String: Any]] {
                windowDicts.append(contentsOf: opened)
            }

            for win in windowDicts {
                let date = now.addingTimeInterval(-Double(orderIndex) * 30)
                if let folder = win["folder"] as? String,
                   let entry = makeEntry(fromURI: folder, isWorkspaceFile: false, label: nil, lastOpened: date) {
                    results.append(entry)
                    orderIndex += 1
                } else if let workspace = win["workspaceIdentifier"] as? [String: Any],
                          let configURI = workspace["configURIPath"] as? String,
                          let entry = makeEntry(fromURI: configURI, isWorkspaceFile: true, label: nil, lastOpened: date) {
                    results.append(entry)
                    orderIndex += 1
                }
            }
        }

        if let menubar = root["lastKnownMenubarData"] as? [String: Any],
           let recentItems = findMenubarRecentItems(in: menubar) {
            for item in recentItems {
                guard let id = item["id"] as? String else { continue }
                guard id == "openRecentFolder" || id == "openRecentWorkspace" else { continue }
                guard let uriDict = item["uri"] as? [String: Any] else { continue }

                let uriString: String?
                if let external = uriDict["external"] as? String, !external.isEmpty {
                    uriString = external
                } else if let scheme = uriDict["scheme"] as? String,
                          let path = uriDict["path"] as? String {
                    if scheme == "file" {
                        uriString = URL(fileURLWithPath: path).absoluteString
                    } else if let authority = uriDict["authority"] as? String {
                        let encodedAuthority = authority.addingPercentEncoding(withAllowedCharacters: .urlHostAllowed) ?? authority
                        uriString = "\(scheme)://\(encodedAuthority)\(path)"
                    } else {
                        uriString = "\(scheme)://\(path)"
                    }
                } else {
                    uriString = nil
                }

                if let uriString {
                    let isWorkspaceFile = (id == "openRecentWorkspace") || uriString.hasSuffix(".code-workspace")
                    let label = item["label"] as? String
                    let date = now.addingTimeInterval(-Double(orderIndex) * 60)
                    if let entry = makeEntry(fromURI: uriString, isWorkspaceFile: isWorkspaceFile, label: label, lastOpened: date) {
                        results.append(entry)
                        orderIndex += 1
                    }
                }
            }
        }

        if let backups = root["backupWorkspaces"] as? [String: Any] {
            if let folders = backups["folders"] as? [[String: Any]] {
                for folder in folders {
                    if let uri = folder["folderUri"] as? String {
                        let date = now.addingTimeInterval(-Double(orderIndex) * 60)
                        if let entry = makeEntry(fromURI: uri, isWorkspaceFile: false, label: nil, lastOpened: date) {
                            results.append(entry)
                            orderIndex += 1
                        }
                    }
                }
            }
            if let workspaces = backups["workspaces"] as? [[String: Any]] {
                for ws in workspaces {
                    if let configURI = ws["configURIPath"] as? String {
                        let date = now.addingTimeInterval(-Double(orderIndex) * 60)
                        if let entry = makeEntry(fromURI: configURI, isWorkspaceFile: true, label: nil, lastOpened: date) {
                            results.append(entry)
                            orderIndex += 1
                        }
                    }
                }
            }
        }

        return results
    }

    private func findMenubarRecentItems(in obj: Any) -> [[String: Any]]? {
        if let dict = obj as? [String: Any] {
            if (dict["id"] as? String) == "submenuitem.MenubarRecentMenu",
               let submenu = dict["submenu"] as? [String: Any],
               let items = submenu["items"] as? [[String: Any]] {
                return items
            }
            for value in dict.values {
                if let found = findMenubarRecentItems(in: value) {
                    return found
                }
            }
        } else if let array = obj as? [Any] {
            for element in array {
                if let found = findMenubarRecentItems(in: element) {
                    return found
                }
            }
        }
        return nil
    }

    func parseWorkspaceStorage(at storageDir: String, maxScan: Int) -> [HistoryEntry] {
        let fm = FileManager.default
        let storageURL = URL(fileURLWithPath: storageDir)
        guard let subdirs = try? fm.contentsOfDirectory(
            at: storageURL,
            includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let sortedDirs: [(url: URL, modDate: Date)] = subdirs.compactMap { dirURL in
            let values = try? dirURL.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey])
            guard values?.isDirectory == true else { return nil }
            return (dirURL, values?.contentModificationDate ?? .distantPast)
        }
        .sorted { $0.modDate > $1.modDate }

        var results: [HistoryEntry] = []
        for (dirURL, modDate) in sortedDirs.prefix(maxScan) {
            let wsJSON = dirURL.appendingPathComponent("workspace.json")
            guard let data = try? Data(contentsOf: wsJSON),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }

            if let folderURI = json["folder"] as? String {
                if let entry = makeEntry(fromURI: folderURI, isWorkspaceFile: false, label: nil, lastOpened: modDate) {
                    results.append(entry)
                }
            } else if let workspaceURI = json["workspace"] as? String {
                if let entry = makeEntry(fromURI: workspaceURI, isWorkspaceFile: true, label: nil, lastOpened: modDate) {
                    results.append(entry)
                }
            }
        }
        return results
    }

    func makeEntry(
        fromURI uriString: String,
        isWorkspaceFile: Bool,
        label: String?,
        lastOpened: Date?
    ) -> HistoryEntry? {
        if let localPath = PathUtilities.filePath(fromFileURI: uriString) {
            guard FileManager.default.fileExists(atPath: localPath) else {
                return nil
            }
            let title = PathUtilities.displayName(forPath: localPath)
            let subtitle = PathUtilities.abbreviateHome(localPath)
            let kind: HistoryItemKind = (isWorkspaceFile || localPath.hasSuffix(".code-workspace"))
                ? .workspaceFile
                : .localFolder
            let keywords = PathUtilities.deduplicateKeywords(
                [title, subtitle, displayName]
                + L10n.commonWorkspaceKeywords
                + searchAliases
                + PathUtilities.pathKeywords(from: localPath)
            )
            return HistoryEntry(
                sourceID: id,
                sourceDisplayName: displayName,
                category: .editor,
                title: title,
                subtitle: subtitle,
                kind: kind,
                target: .filePath(localPath),
                lastOpened: lastOpened,
                keywords: keywords,
                searchPrefixes: Array(searchAliases.prefix(4))
            )
        }

        if let remote = PathUtilities.parseVSCodeRemoteURI(uriString) {
            let cleanPath = remote.remotePath.isEmpty ? uriString : remote.remotePath
            let title = PathUtilities.displayName(forPath: cleanPath)
            let badgePrefix: String
            if let host = remote.host, !host.isEmpty {
                let kindTag = remote.kind.badgeLabel ?? "Remote"
                badgePrefix = "[\(kindTag): \(host)] "
            } else {
                badgePrefix = "[Remote] "
            }
            let subtitle = label ?? "\(badgePrefix)\(cleanPath)"
            var extraKeywords = [title, cleanPath, displayName]
                + L10n.commonWorkspaceKeywords
                + L10n.commonRemoteKeywords
            if let host = remote.host { extraKeywords.append(host) }
            if let tag = remote.kind.badgeLabel { extraKeywords.append(tag) }
            let keywords = PathUtilities.deduplicateKeywords(
                extraKeywords + searchAliases + PathUtilities.pathKeywords(from: cleanPath)
            )
            return HistoryEntry(
                sourceID: id,
                sourceDisplayName: displayName,
                category: .editor,
                title: title,
                subtitle: subtitle,
                kind: isWorkspaceFile ? .workspaceFile : remote.kind,
                target: .uri(uriString),
                lastOpened: lastOpened,
                keywords: keywords,
                searchPrefixes: Array(searchAliases.prefix(4))
            )
        }

        return nil
    }
}
