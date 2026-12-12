import AppKit
import Foundation

public struct JetBrainsProduct: Sendable {
    public let id: String
    public let displayName: String
    public let searchAliases: [String]
    public let bundleIdentifiers: [String]
    public let fallbackAppNames: [String]
    public let configFolderPrefixes: [String]
    public let isSecondaryWhenMissing: Bool

    public init(
        id: String,
        displayName: String,
        searchAliases: [String],
        bundleIdentifiers: [String],
        fallbackAppNames: [String],
        configFolderPrefixes: [String],
        isSecondaryWhenMissing: Bool = true
    ) {
        self.id = id
        self.displayName = displayName
        self.searchAliases = searchAliases
        self.bundleIdentifiers = bundleIdentifiers
        self.fallbackAppNames = fallbackAppNames
        self.configFolderPrefixes = configFolderPrefixes
        self.isSecondaryWhenMissing = isSecondaryWhenMissing
    }
}

public struct JetBrainsProvider: EditorProvider {
    public let product: JetBrainsProduct
    private let jetBrainsBasePath: String

    public var id: String { product.id }
    public var displayName: String { product.displayName }
    public var searchAliases: [String] { product.searchAliases }
    public var supportedBundleIdentifiers: [String] { product.bundleIdentifiers }
    public var fallbackAppNames: [String] { product.fallbackAppNames }
    public var isSecondaryWhenMissing: Bool { product.isSecondaryWhenMissing }

    public init(product: JetBrainsProduct, jetBrainsBasePath: String? = nil) {
        self.product = product
        if let jetBrainsBasePath {
            self.jetBrainsBasePath = jetBrainsBasePath
        } else {
            self.jetBrainsBasePath = (PathUtilities.homeDirectoryPath as NSString)
                .appendingPathComponent("Library/Application Support/JetBrains")
        }
    }

    public static func builtInProviders() -> [JetBrainsProvider] {
        [
            JetBrainsProvider(product: JetBrainsProduct(
                id: "intellij-idea",
                displayName: "IntelliJ IDEA",
                searchAliases: ["intellij", "idea", "jetbrains"],
                bundleIdentifiers: ["com.jetbrains.intellij", "com.jetbrains.intellij.ce"],
                fallbackAppNames: ["IntelliJ IDEA", "IntelliJ IDEA CE", "IntelliJ IDEA Ultimate"],
                configFolderPrefixes: ["IntelliJIdea", "IdeaIC"],
                isSecondaryWhenMissing: false
            )),
            JetBrainsProvider(product: JetBrainsProduct(
                id: "pycharm",
                displayName: "PyCharm",
                searchAliases: ["pycharm", "python", "jetbrains"],
                bundleIdentifiers: ["com.jetbrains.pycharm", "com.jetbrains.pycharm.ce"],
                fallbackAppNames: ["PyCharm", "PyCharm CE", "PyCharm Professional"],
                configFolderPrefixes: ["PyCharm", "PyCharmCE"],
                isSecondaryWhenMissing: true
            )),
            JetBrainsProvider(product: JetBrainsProduct(
                id: "webstorm",
                displayName: "WebStorm",
                searchAliases: ["webstorm", "jetbrains"],
                bundleIdentifiers: ["com.jetbrains.WebStorm"],
                fallbackAppNames: ["WebStorm"],
                configFolderPrefixes: ["WebStorm"],
                isSecondaryWhenMissing: true
            )),
            JetBrainsProvider(product: JetBrainsProduct(
                id: "goland",
                displayName: "GoLand",
                searchAliases: ["goland", "go", "jetbrains"],
                bundleIdentifiers: ["com.jetbrains.goland"],
                fallbackAppNames: ["GoLand"],
                configFolderPrefixes: ["GoLand"],
                isSecondaryWhenMissing: true
            )),
            JetBrainsProvider(product: JetBrainsProduct(
                id: "clion",
                displayName: "CLion",
                searchAliases: ["clion", "cpp", "jetbrains"],
                bundleIdentifiers: ["com.jetbrains.CLion"],
                fallbackAppNames: ["CLion"],
                configFolderPrefixes: ["CLion"],
                isSecondaryWhenMissing: true
            )),
            JetBrainsProvider(product: JetBrainsProduct(
                id: "rustrover",
                displayName: "RustRover",
                searchAliases: ["rustrover", "rust", "jetbrains"],
                bundleIdentifiers: ["com.jetbrains.rustrover"],
                fallbackAppNames: ["RustRover"],
                configFolderPrefixes: ["RustRover"],
                isSecondaryWhenMissing: true
            ))
        ]
    }

    public func watchPaths() -> [String] {
        var paths = [jetBrainsBasePath]
        if let xmlPath = latestRecentProjectsXMLPath() {
            paths.append((xmlPath as NSString).deletingLastPathComponent)
            paths.append(xmlPath)
        }
        return paths
    }

    public func fetchRecentWorkspaces(limit: Int) -> [WorkspaceEntry] {
        guard let xmlPath = latestRecentProjectsXMLPath(),
              let data = try? Data(contentsOf: URL(fileURLWithPath: xmlPath)) else {
            return []
        }
        return parseRecentProjectsXML(data: data, limit: limit, checkLocalExistence: true)
    }

    public func open(workspace: WorkspaceEntry, installation: EditorInstallation) throws {
        guard installation.isInstalled, let appURL = installation.appURL else {
            throw EditorOpenError.editorNotInstalled(displayName)
        }
        switch workspace.target {
        case .filePath(let path):
            try openLocalURLs([URL(fileURLWithPath: path)], with: appURL)
        default:
            throw EditorOpenError.invalidTarget("Unsupported target for \(displayName)")
        }
    }

    private func latestRecentProjectsXMLPath() -> String? {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: jetBrainsBasePath) else {
            return nil
        }

        let matching = entries
            .filter { name in
                product.configFolderPrefixes.contains { prefix in name.hasPrefix(prefix) }
            }
            .sorted(by: >)

        for folder in matching {
            let optionsDir = ((jetBrainsBasePath as NSString)
                .appendingPathComponent(folder) as NSString)
                .appendingPathComponent("options")
            for filename in ["recentProjects.xml", "recentSolutions.xml"] {
                let candidate = (optionsDir as NSString).appendingPathComponent(filename)
                if fm.fileExists(atPath: candidate) {
                    return candidate
                }
            }
        }
        return nil
    }

    // MARK: - XML Parser (internal for unit testing)

    func parseRecentProjectsXML(data: Data, limit: Int, checkLocalExistence: Bool) -> [WorkspaceEntry] {
        let delegate = RecentProjectsXMLDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else { return [] }

        let home = PathUtilities.homeDirectoryPath
        let sorted = delegate.records.sorted { ($0.timestamp ?? .distantPast) > ($1.timestamp ?? .distantPast) }
        var results: [WorkspaceEntry] = []
        var seen = Set<String>()

        for record in sorted {
            let expanded = PathUtilities.normalizeFilePath(
                record.rawPath.replacingOccurrences(of: "$USER_HOME$", with: home)
            )
            if checkLocalExistence && !FileManager.default.fileExists(atPath: expanded) {
                continue
            }
            guard seen.insert(expanded).inserted else { continue }

            let title = PathUtilities.displayName(forPath: expanded)
            let subtitle = PathUtilities.abbreviateHome(expanded)
            let keywords = PathUtilities.deduplicateKeywords(
                [title, subtitle, displayName]
                + L10n.commonWorkspaceKeywords
                + searchAliases
                + PathUtilities.pathKeywords(from: expanded)
            )
            results.append(WorkspaceEntry(
                editorID: id,
                editorDisplayName: displayName,
                title: title,
                subtitle: subtitle,
                kind: .localFolder,
                target: .filePath(expanded),
                lastOpened: record.timestamp,
                keywords: keywords,
                searchPrefixes: Array(searchAliases.prefix(2))
            ))
            if results.count >= limit { break }
        }
        return results
    }
}

private final class RecentProjectsXMLDelegate: NSObject, XMLParserDelegate {
    struct Record {
        let rawPath: String
        var timestamp: Date?
    }

    var records: [Record] = []
    private var inAdditionalInfo = false
    private var currentPath: String?
    private var currentTimestamp: Date?

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        if elementName == "option", attributeDict["name"] == "additionalInfo" {
            inAdditionalInfo = true
        } else if inAdditionalInfo && elementName == "entry", let key = attributeDict["key"] {
            currentPath = key
            currentTimestamp = nil
        } else if currentPath != nil && elementName == "option",
                  attributeDict["name"] == "projectOpenTimestamp",
                  let val = attributeDict["value"],
                  let millis = Double(val) {
            currentTimestamp = Date(timeIntervalSince1970: millis / 1000.0)
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        if inAdditionalInfo && elementName == "entry", let path = currentPath {
            records.append(Record(rawPath: path, timestamp: currentTimestamp))
            currentPath = nil
            currentTimestamp = nil
        } else if inAdditionalInfo && elementName == "map" && currentPath == nil {
            inAdditionalInfo = false
        }
    }
}
