import AppKit
import Foundation

public struct ZedChannel: Sendable {
    public let id: String
    public let displayName: String
    public let searchAliases: [String]
    public let bundleIdentifiers: [String]
    public let fallbackAppNames: [String]
    public let dbSubfolderName: String
    public let isSecondaryWhenMissing: Bool

    public init(
        id: String,
        displayName: String,
        searchAliases: [String],
        bundleIdentifiers: [String],
        fallbackAppNames: [String],
        dbSubfolderName: String,
        isSecondaryWhenMissing: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.searchAliases = searchAliases
        self.bundleIdentifiers = bundleIdentifiers
        self.fallbackAppNames = fallbackAppNames
        self.dbSubfolderName = dbSubfolderName
        self.isSecondaryWhenMissing = isSecondaryWhenMissing
    }
}

public struct ZedProvider: EditorProvider {
    public let channel: ZedChannel
    private let zedAppSupportPath: String

    public var id: String { channel.id }
    public var displayName: String { channel.displayName }
    public var searchAliases: [String] { channel.searchAliases }
    public var supportedBundleIdentifiers: [String] { channel.bundleIdentifiers }
    public var fallbackAppNames: [String] { channel.fallbackAppNames }
    public var isSecondaryWhenMissing: Bool { channel.isSecondaryWhenMissing }

    public init(channel: ZedChannel, zedAppSupportPath: String? = nil) {
        self.channel = channel
        if let zedAppSupportPath {
            self.zedAppSupportPath = zedAppSupportPath
        } else {
            self.zedAppSupportPath = (PathUtilities.homeDirectoryPath as NSString)
                .appendingPathComponent("Library/Application Support/Zed")
        }
    }

    public static func builtInProviders() -> [ZedProvider] {
        [
            ZedProvider(channel: ZedChannel(
                id: "zed",
                displayName: "Zed",
                searchAliases: ["zed", "editor"],
                bundleIdentifiers: ["dev.zed.Zed"],
                fallbackAppNames: ["Zed"],
                dbSubfolderName: "0-stable"
            )),
            ZedProvider(channel: ZedChannel(
                id: "zed-preview",
                displayName: "Zed Preview",
                searchAliases: ["zed preview", "zed"],
                bundleIdentifiers: ["dev.zed.Zed-Preview"],
                fallbackAppNames: ["Zed Preview"],
                dbSubfolderName: "0-preview",
                isSecondaryWhenMissing: true
            ))
        ]
    }

    private var dbDir: String {
        ((zedAppSupportPath as NSString)
            .appendingPathComponent("db") as NSString)
            .appendingPathComponent(channel.dbSubfolderName)
    }

    private var dbPath: String {
        (dbDir as NSString).appendingPathComponent("db.sqlite")
    }

    public func watchPaths() -> [String] {
        [
            dbDir,
            dbPath,
            dbPath + "-wal"
        ]
    }

    public func fetchRecentWorkspaces(limit: Int) -> [WorkspaceEntry] {
        fetchWorkspaces(fromSQLiteAt: dbPath, limit: limit, checkLocalExistence: true)
    }

    public func open(workspace: WorkspaceEntry, installation: EditorInstallation) throws {
        guard installation.isInstalled, let appURL = installation.appURL else {
            throw EditorOpenError.editorNotInstalled(displayName)
        }

        let cliURL = appURL.appendingPathComponent("Contents/MacOS/cli")
        let hasCLI = FileManager.default.isExecutableFile(atPath: cliURL.path)

        switch workspace.target {
        case .filePath(let path):
            if hasCLI {
                try launchProcess(executablePath: cliURL.path, arguments: [path])
            } else {
                try openLocalURLs([URL(fileURLWithPath: path)], with: appURL)
            }

        case .multiPath(let paths):
            guard !paths.isEmpty else {
                throw EditorOpenError.invalidTarget("Empty Zed workspace paths")
            }
            if hasCLI {
                try launchProcess(executablePath: cliURL.path, arguments: paths)
            } else {
                try openLocalURLs(paths.map { URL(fileURLWithPath: $0) }, with: appURL)
            }

        case .remoteSSH:
            guard let sshURL = workspace.target.sshURLString else {
                throw EditorOpenError.invalidTarget("Invalid SSH target")
            }
            if hasCLI {
                try launchProcess(executablePath: cliURL.path, arguments: [sshURL])
            } else if let url = URL(string: sshURL) {
                try openLocalURLs([url], with: appURL)
            }

        case .uri(let uriString):
            if hasCLI {
                try launchProcess(executablePath: cliURL.path, arguments: [uriString])
            } else if let url = URL(string: uriString) {
                try openLocalURLs([url], with: appURL)
            }
        }
    }

    // MARK: - SQLite Parser (internal for testing)

    func fetchWorkspaces(fromSQLiteAt path: String, limit: Int, checkLocalExistence: Bool) -> [WorkspaceEntry] {
        guard let reader = SQLiteReader(path: path),
              reader.tableExists("workspaces") else {
            return []
        }

        let columns = reader.tableColumns(table: "workspaces")
        let hasPaths = columns.contains("paths")
        let hasLocalPaths = columns.contains("local_paths")
        let hasRemoteConnID = columns.contains("remote_connection_id")
        let hasRemoteTable = reader.tableExists("remote_connections")
        let hasSSHTable = reader.tableExists("ssh_connections")
        let hasSSHConnID = columns.contains("ssh_connection_id")

        guard hasPaths || hasLocalPaths else { return [] }

        let pathColumn = hasPaths ? "w.paths" : "w.local_paths"
        let sql: String
        if hasRemoteConnID && hasRemoteTable {
            sql = """
            SELECT \(pathColumn) AS raw_paths, w.timestamp,
                   rc.kind AS remote_kind, rc.host AS remote_host,
                   rc.port AS remote_port, rc.user AS remote_user
            FROM workspaces w
            LEFT JOIN remote_connections rc ON w.remote_connection_id = rc.id
            WHERE \(pathColumn) IS NOT NULL AND \(pathColumn) != ''
            ORDER BY w.timestamp DESC
            LIMIT \(max(limit * 3, 100));
            """
        } else if hasSSHConnID && hasSSHTable {
            sql = """
            SELECT \(pathColumn) AS raw_paths, w.timestamp,
                   'ssh' AS remote_kind, sc.host AS remote_host,
                   sc.port AS remote_port, sc.nickname AS remote_user
            FROM workspaces w
            LEFT JOIN ssh_connections sc ON w.ssh_connection_id = sc.id
            WHERE \(pathColumn) IS NOT NULL AND \(pathColumn) != ''
            ORDER BY w.timestamp DESC
            LIMIT \(max(limit * 3, 100));
            """
        } else {
            sql = """
            SELECT \(pathColumn) AS raw_paths, w.timestamp
            FROM workspaces w
            WHERE \(pathColumn) IS NOT NULL AND \(pathColumn) != ''
            ORDER BY w.timestamp DESC
            LIMIT \(max(limit * 3, 100));
            """
        }

        let rows = reader.query(sql)
        var results: [WorkspaceEntry] = []
        var seen = Set<String>()

        for row in rows {
            guard let rawValue = row["raw_paths"] else { continue }
            let parsedPaths = extractPaths(from: rawValue)
            guard !parsedPaths.isEmpty else { continue }

            let lastOpened = row["timestamp"]?.stringValue.flatMap(parseZedTimestamp)
            let remoteHost = row["remote_host"]?.stringValue
            let remoteKind = row["remote_kind"]?.stringValue
            let remoteUser = row["remote_user"]?.stringValue
            let remotePort = row["remote_port"]?.intValue

            let entry: WorkspaceEntry?
            if let host = remoteHost, !host.isEmpty {
                let firstPath = parsedPaths[0]
                let title = PathUtilities.displayName(forPath: firstPath)
                let userPrefix = remoteUser.map { "\($0)@" } ?? ""
                let portSuffix = remotePort.map { ":\($0)" } ?? ""
                let tag = (remoteKind?.uppercased() ?? "SSH")
                let subtitle = "[\(tag): \(userPrefix)\(host)\(portSuffix)] \(firstPath)"
                let keywords = PathUtilities.deduplicateKeywords(
                    [title, firstPath, host, displayName, "ssh"]
                    + L10n.commonWorkspaceKeywords
                    + L10n.commonRemoteKeywords
                    + searchAliases
                    + PathUtilities.pathKeywords(from: firstPath)
                )
                entry = WorkspaceEntry(
                    editorID: id,
                    editorDisplayName: displayName,
                    title: title,
                    subtitle: subtitle,
                    kind: .remoteSSH,
                    target: .remoteSSH(host: host, user: remoteUser, port: remotePort, path: firstPath),
                    lastOpened: lastOpened,
                    keywords: keywords,
                    searchPrefixes: Array(searchAliases.prefix(2))
                )
            } else {
                let normalizedPaths = parsedPaths.map(PathUtilities.normalizeFilePath)
                let validPaths = checkLocalExistence
                    ? normalizedPaths.filter { FileManager.default.fileExists(atPath: $0) }
                    : normalizedPaths
                guard !validPaths.isEmpty else { continue }

                let primaryPath = validPaths[0]
                let title: String
                let subtitle: String
                let target: WorkspaceTarget

                if validPaths.count == 1 {
                    title = PathUtilities.displayName(forPath: primaryPath)
                    subtitle = PathUtilities.abbreviateHome(primaryPath)
                    target = .filePath(primaryPath)
                } else {
                    let names = validPaths.map(PathUtilities.displayName(forPath:))
                    title = names.joined(separator: " + ")
                    subtitle = validPaths.map(PathUtilities.abbreviateHome).joined(separator: ", ")
                    target = .multiPath(validPaths)
                }

                let keywords = PathUtilities.deduplicateKeywords(
                    [title, subtitle, displayName]
                    + L10n.commonWorkspaceKeywords
                    + searchAliases
                    + validPaths.flatMap(PathUtilities.pathKeywords(from:))
                )
                entry = WorkspaceEntry(
                    editorID: id,
                    editorDisplayName: displayName,
                    title: title,
                    subtitle: subtitle,
                    kind: validPaths.count > 1 ? .workspaceFile : .localFolder,
                    target: target,
                    lastOpened: lastOpened,
                    keywords: keywords,
                    searchPrefixes: Array(searchAliases.prefix(2))
                )
            }

            if let entry, seen.insert(entry.target.canonicalKey).inserted {
                results.append(entry)
                if results.count >= limit { break }
            }
        }

        return results
    }

    private func extractPaths(from value: SQLiteValue) -> [String] {
        switch value {
        case .text(let text):
            return text
                .split(whereSeparator: { $0 == "\n" || $0 == "\r" })
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        case .blob(let data):
            // Older/alternative Zed binary SerializedPathList fallback: extract printable absolute paths
            return extractPathsFromBinaryBlob(data)
        default:
            return []
        }
    }

    private func extractPathsFromBinaryBlob(_ data: Data) -> [String] {
        // Zed's bincode/length-prefixed local_paths blobs store UTF-8 absolute paths separated by binary headers.
        var paths: [String] = []
        var current: [UInt8] = []
        for byte in data {
            if byte >= 0x20 && byte != 0x7F {
                current.append(byte)
            } else {
                if !current.isEmpty, let str = String(bytes: current, encoding: .utf8) {
                    if let slashRange = str.range(of: "/") {
                        let candidate = String(str[slashRange.lowerBound...])
                        if candidate.count > 1 {
                            paths.append(candidate)
                        }
                    }
                }
                current.removeAll(keepingCapacity: true)
            }
        }
        if !current.isEmpty, let str = String(bytes: current, encoding: .utf8),
           let slashRange = str.range(of: "/") {
            let candidate = String(str[slashRange.lowerBound...])
            if candidate.count > 1 {
                paths.append(candidate)
            }
        }
        return paths
    }

    private func parseZedTimestamp(_ raw: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        if let date = formatter.date(from: raw) {
            return date
        }
        let iso = ISO8601DateFormatter()
        return iso.date(from: raw)
    }
}
