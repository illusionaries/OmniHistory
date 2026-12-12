import AppKit
import Foundation

public struct XcodeProvider: EditorProvider {
    public let id = "xcode"
    public let displayName = "Xcode"
    public let searchAliases = ["xcode", "xc", "swift", "ios", "macos"]
    public let supportedBundleIdentifiers = ["com.apple.dt.Xcode"]
    public let fallbackAppNames = ["Xcode"]

    private let sharedFileListDir: String
    private let derivedDataDir: String

    public init(sharedFileListDir: String? = nil, derivedDataDir: String? = nil) {
        if let sharedFileListDir {
            self.sharedFileListDir = sharedFileListDir
        } else {
            self.sharedFileListDir = (PathUtilities.homeDirectoryPath as NSString)
                .appendingPathComponent("Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments")
        }
        if let derivedDataDir {
            self.derivedDataDir = derivedDataDir
        } else {
            self.derivedDataDir = (PathUtilities.homeDirectoryPath as NSString)
                .appendingPathComponent("Library/Developer/Xcode/DerivedData")
        }
    }

    private var candidateSFLPaths: [String] {
        ["com.apple.dt.xcode.sfl4", "com.apple.dt.xcode.sfl3", "com.apple.dt.xcode.sfl2"].map {
            (sharedFileListDir as NSString).appendingPathComponent($0)
        }
    }

    public func watchPaths() -> [String] {
        [derivedDataDir, sharedFileListDir] + candidateSFLPaths
    }

    public func fetchRecentWorkspaces(limit: Int) -> [WorkspaceEntry] {
        var records: [(path: String, date: Date)] = []
        var seen = Set<String>()

        // Source 1: ~/Library/Developer/Xcode/DerivedData/*/info.plist
        // Accessible without Full Disk Access and includes exact LastAccessedDate timestamps.
        for record in fetchFromDerivedData() {
            let normalized = PathUtilities.normalizeFilePath(record.path)
            guard FileManager.default.fileExists(atPath: normalized) else { continue }
            guard isXcodeWorkspaceCandidate(normalized) else { continue }
            if seen.insert(normalized).inserted {
                records.append((normalized, record.date))
            }
        }

        // Source 2: LSSharedFileList (.sfl4/.sfl3/.sfl2) when accessible
        let now = Date()
        var sflIndex = 0
        for sflPath in candidateSFLPaths {
            guard FileManager.default.fileExists(atPath: sflPath) else { continue }
            let bookmarkPaths = extractBookmarkPaths(fromSFLAt: sflPath)
            guard !bookmarkPaths.isEmpty else { continue }
            for path in bookmarkPaths {
                let normalized = PathUtilities.normalizeFilePath(path)
                guard FileManager.default.fileExists(atPath: normalized) else { continue }
                guard isXcodeWorkspaceCandidate(normalized) else { continue }
                if seen.insert(normalized).inserted {
                    records.append((normalized, now.addingTimeInterval(-Double(sflIndex) * 60)))
                    sflIndex += 1
                }
            }
            break
        }

        records.sort { $0.date > $1.date }

        return records.prefix(limit).map { record in
            let title = cleanXcodeTitle(forPath: record.path)
            let subtitle = PathUtilities.abbreviateHome(record.path)
            let keywords = PathUtilities.deduplicateKeywords(
                [title, subtitle, displayName]
                + L10n.commonWorkspaceKeywords
                + searchAliases
                + PathUtilities.pathKeywords(from: record.path)
            )
            return WorkspaceEntry(
                editorID: id,
                editorDisplayName: displayName,
                title: title,
                subtitle: subtitle,
                kind: .xcodeProject,
                target: .filePath(record.path),
                lastOpened: record.date,
                keywords: keywords,
                searchPrefixes: ["xc", "xcode"]
            )
        }
    }

    public func open(workspace: WorkspaceEntry, installation: EditorInstallation) throws {
        guard installation.isInstalled, let appURL = installation.appURL else {
            throw EditorOpenError.editorNotInstalled(displayName)
        }
        switch workspace.target {
        case .filePath(let path):
            try openLocalURLs([URL(fileURLWithPath: path)], with: appURL)
        case .multiPath(let paths):
            try openLocalURLs(paths.map { URL(fileURLWithPath: $0) }, with: appURL)
        default:
            throw EditorOpenError.invalidTarget("Unsupported target for Xcode")
        }
    }

    // MARK: - DerivedData & SFL Parsing

    private func fetchFromDerivedData() -> [(path: String, date: Date)] {
        let fm = FileManager.default
        let baseURL = URL(fileURLWithPath: derivedDataDir)
        guard let subdirs = try? fm.contentsOfDirectory(
            at: baseURL,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var results: [(path: String, date: Date)] = []
        for dirURL in subdirs {
            let infoPlistURL = dirURL.appendingPathComponent("info.plist")
            guard let data = try? Data(contentsOf: infoPlistURL),
                  let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let workspacePath = dict["WorkspacePath"] as? String else {
                continue
            }
            let lastAccessed = (dict["LastAccessedDate"] as? Date)
                ?? ((try? dirURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
            results.append((workspacePath, lastAccessed))
        }
        return results.sorted { $0.date > $1.date }
    }

    /// Parses macOS `.sfl2`/`.sfl3`/`.sfl4` NSKeyedArchiver plists without depending on private SFL classes.
    func extractBookmarkPaths(fromSFLAt path: String) -> [String] {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let objects = plist["$objects"] as? [Any] else {
            return []
        }

        let bookmarkMagic = Data([0x62, 0x6F, 0x6F, 0x6B]) // "book"
        var paths: [String] = []

        for obj in objects {
            guard let raw = obj as? Data, raw.count > 16, raw.prefix(4) == bookmarkMagic else {
                continue
            }
            var isStale = false
            if let url = try? URL(
                resolvingBookmarkData: raw,
                options: [.withoutUI, .withoutMounting],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ), url.isFileURL {
                paths.append(url.path)
            }
        }
        return paths
    }

    private func isXcodeWorkspaceCandidate(_ path: String) -> Bool {
        let lower = path.lowercased()
        if lower.hasSuffix(".xcfilescontainer") {
            return false
        }
        if lower.hasSuffix(".xcodeproj") || lower.hasSuffix(".xcworkspace") || lower.hasSuffix(".playground") || lower.hasSuffix("package.swift") {
            return true
        }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
            let pkgSwift = (path as NSString).appendingPathComponent("Package.swift")
            return FileManager.default.fileExists(atPath: pkgSwift)
        }
        return false
    }

    private func cleanXcodeTitle(forPath path: String) -> String {
        let last = (path as NSString).lastPathComponent
        for ext in [".xcworkspace", ".xcodeproj", ".playground"] {
            if last.hasSuffix(ext) {
                return String(last.dropLast(ext.count))
            }
        }
        if last == "Package.swift" {
            let parent = ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent
            return parent.isEmpty ? last : parent
        }
        return last
    }
}
