import Foundation

public enum SourceCategory: String, Codable, Sendable, CaseIterable, Identifiable {
    case editor
    case codingAgent
    case sshHost

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .editor:
            return L10n.string("category.editors", fallback: "Editors")
        case .codingAgent:
            return L10n.string("category.coding_agents", fallback: "Coding Agents")
        case .sshHost:
            return L10n.string("category.ssh_hosts", fallback: "SSH Hosts")
        }
    }

    public var symbolName: String {
        switch self {
        case .editor: return "chevron.left.forwardslash.chevron.right"
        case .codingAgent: return "sparkles"
        case .sshHost: return "terminal"
        }
    }

    /// Tiered Spotlight ranking ranges:
    /// Editors (80–100) > SSH Hosts (75–95) > Coding Agent sessions (60–85)
    public var rankingRange: ClosedRange<Int> {
        switch self {
        case .editor: return 80...100
        case .sshHost: return 75...95
        case .codingAgent: return 60...85
        }
    }

    public var defaultItemLimit: Int {
        switch self {
        case .editor: return 50
        case .codingAgent: return 30
        case .sshHost: return 60
        }
    }
}

public enum HistoryItemKind: String, Codable, Sendable, Hashable {
    case localFolder
    case workspaceFile
    case remoteSSH
    case remoteContainer
    case remoteTunnel
    case xcodeProject
    case agentSession
    case sshHost
    case other

    public var badgeLabel: String? {
        switch self {
        case .localFolder: return nil
        case .workspaceFile: return "Workspace"
        case .remoteSSH: return "SSH"
        case .remoteContainer: return "Container"
        case .remoteTunnel: return "Tunnel"
        case .xcodeProject: return nil
        case .agentSession: return nil
        case .sshHost: return "SSH"
        case .other: return nil
        }
    }
}

public enum HistoryTarget: Codable, Sendable, Hashable {
    case filePath(String)
    case uri(String)
    case multiPath([String])
    case remoteSSH(host: String, user: String?, port: Int?, path: String)
    case agentSession(sessionID: String, workingDirectory: String?, transcriptPath: String?)
    case sshHost(alias: String, hostName: String?, user: String?, port: Int?)

    public var canonicalKey: String {
        switch self {
        case .filePath(let path):
            return "file::" + PathUtilities.normalizeFilePath(path)
        case .uri(let uri):
            return "uri::" + uri
        case .multiPath(let paths):
            return "multi::" + paths.map(PathUtilities.normalizeFilePath).joined(separator: "|")
        case .remoteSSH(let host, let user, let port, let path):
            let userPart = user.map { "\($0)@" } ?? ""
            let portPart = port.map { ":\($0)" } ?? ""
            return "ssh::\(userPart)\(host)\(portPart)::\(path)"
        case .agentSession(let sessionID, _, _):
            return "agent::\(sessionID)"
        case .sshHost(let alias, _, _, _):
            return "sshhost::\(alias)"
        }
    }

    public var sshURLString: String? {
        guard case let .remoteSSH(host, user, port, path) = self else { return nil }
        let userPart = user.map { "\($0)@" } ?? ""
        let portPart = port.map { ":\($0)" } ?? ""
        let normalizedPath = path.hasPrefix("/") ? path : "/\(path)"
        return "ssh://\(userPart)\(host)\(portPart)\(normalizedPath)"
    }
}

public struct HistoryEntry: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let sourceID: String
    public let sourceDisplayName: String
    public let category: SourceCategory
    public let title: String
    public let subtitle: String
    public let kind: HistoryItemKind
    public let target: HistoryTarget
    public let lastOpened: Date?
    public let keywords: [String]
    public let searchPrefixes: [String]

    public init(
        sourceID: String,
        sourceDisplayName: String,
        category: SourceCategory,
        title: String,
        subtitle: String,
        kind: HistoryItemKind,
        target: HistoryTarget,
        lastOpened: Date? = nil,
        keywords: [String] = [],
        searchPrefixes: [String] = []
    ) {
        self.id = Self.makeStableID(sourceID: sourceID, canonicalKey: target.canonicalKey)
        self.sourceID = sourceID
        self.sourceDisplayName = sourceDisplayName
        self.category = category
        self.title = title
        self.subtitle = subtitle
        self.kind = kind
        self.target = target
        self.lastOpened = lastOpened
        self.keywords = keywords
        self.searchPrefixes = searchPrefixes
    }

    public func withLastOpened(_ date: Date) -> HistoryEntry {
        HistoryEntry(
            sourceID: sourceID,
            sourceDisplayName: sourceDisplayName,
            category: category,
            title: title,
            subtitle: subtitle,
            kind: kind,
            target: target,
            lastOpened: date,
            keywords: keywords,
            searchPrefixes: searchPrefixes
        )
    }

    public static func makeStableID(sourceID: String, canonicalKey: String) -> String {
        let combined = "\(sourceID)::\(canonicalKey)"
        let encoded = Data(combined.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "oh.\(sourceID).\(encoded)"
    }
}

public enum TerminalOpenMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case newTab
    case newWindow

    public var id: String { rawValue }
}

public enum SourceAvailabilityState: String, Codable, Sendable, Hashable {
    /// Both executable (GUI app or CLI binary) and source are ready.
    case available
    /// Local history exists on disk, but the GUI app or CLI binary is missing.
    /// Still indexable with an explicit `[App/CLI Missing]` badge in Spotlight.
    case historyOnlyMissingBinary
    /// Source is intentionally disabled due to a known upstream/resume limitation.
    case unsupportedLimitation
    /// Neither executable nor local history was detected.
    case unavailable
}

public struct SourceAvailability: Codable, Sendable, Hashable {
    public let state: SourceAvailabilityState
    public let appURL: URL?
    public let cliExecutablePath: String?
    public let bundleIdentifier: String?
    public let hasLocalHistory: Bool
    public let limitationReasonKey: String?

    public init(
        state: SourceAvailabilityState,
        appURL: URL? = nil,
        cliExecutablePath: String? = nil,
        bundleIdentifier: String? = nil,
        hasLocalHistory: Bool = false,
        limitationReasonKey: String? = nil
    ) {
        self.state = state
        self.appURL = appURL
        self.cliExecutablePath = cliExecutablePath
        self.bundleIdentifier = bundleIdentifier
        self.hasLocalHistory = hasLocalHistory
        self.limitationReasonKey = limitationReasonKey
    }

    public var isExecutableInstalled: Bool {
        state == .available
    }

    public var canIndex: Bool {
        state == .available || state == .historyOnlyMissingBinary
    }

    public var isMissingBinary: Bool {
        state == .historyOnlyMissingBinary
    }

    public var isDisabledByLimitation: Bool {
        state == .unsupportedLimitation
    }

    public static let unavailable = SourceAvailability(state: .unavailable)
}

public struct SourceStatus: Sendable, Identifiable {
    public let id: String
    public let displayName: String
    public let category: SourceCategory
    public let availability: SourceAvailability
    public let bundledIconName: String?
    public let isEnabled: Bool
    public let indexedCount: Int

    public init(
        id: String,
        displayName: String,
        category: SourceCategory,
        availability: SourceAvailability,
        bundledIconName: String?,
        isEnabled: Bool,
        indexedCount: Int
    ) {
        self.id = id
        self.displayName = displayName
        self.category = category
        self.availability = availability
        self.bundledIconName = bundledIconName
        self.isEnabled = isEnabled
        self.indexedCount = indexedCount
    }
}

public struct SourceSnapshot: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let displayName: String
    public let category: SourceCategory
    public let availability: SourceAvailability
    public let bundledIconName: String?
    public let indexedCount: Int

    public init(
        id: String,
        displayName: String,
        category: SourceCategory,
        availability: SourceAvailability,
        bundledIconName: String?,
        indexedCount: Int
    ) {
        self.id = id
        self.displayName = displayName
        self.category = category
        self.availability = availability
        self.bundledIconName = bundledIconName
        self.indexedCount = indexedCount
    }
}

public struct DaemonSnapshot: Codable, Sendable, Equatable {
    public let sources: [SourceSnapshot]
    public let terminals: [TerminalApp]
    public let entriesBySource: [String: [HistoryEntry]]
    public let watchPaths: [String]
    public let lastSyncDate: Date?
    public let lastErrorMessage: String?

    public init(
        sources: [SourceSnapshot] = [],
        terminals: [TerminalApp] = [],
        entriesBySource: [String: [HistoryEntry]] = [:],
        watchPaths: [String] = [],
        lastSyncDate: Date? = nil,
        lastErrorMessage: String? = nil
    ) {
        self.sources = sources
        self.terminals = terminals
        self.entriesBySource = entriesBySource
        self.watchPaths = watchPaths
        self.lastSyncDate = lastSyncDate
        self.lastErrorMessage = lastErrorMessage
    }

    public func entry(forID id: String) -> HistoryEntry? {
        for entries in entriesBySource.values {
            if let match = entries.first(where: { $0.id == id }) {
                return match
            }
        }
        return nil
    }
}
