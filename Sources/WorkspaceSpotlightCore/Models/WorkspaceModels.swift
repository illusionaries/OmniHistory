import Foundation

public enum WorkspaceKind: String, Codable, Sendable, Hashable {
    case localFolder
    case workspaceFile
    case remoteSSH
    case remoteContainer
    case remoteTunnel
    case xcodeProject
    case other

    public var badgeLabel: String? {
        switch self {
        case .localFolder: return nil
        case .workspaceFile: return "Workspace"
        case .remoteSSH: return "SSH"
        case .remoteContainer: return "Container"
        case .remoteTunnel: return "Tunnel"
        case .xcodeProject: return nil
        case .other: return nil
        }
    }
}

public enum WorkspaceTarget: Codable, Sendable, Hashable {
    case filePath(String)
    case uri(String)
    case multiPath([String])
    case remoteSSH(host: String, user: String?, port: Int?, path: String)

    /// Stable canonical string used for deduplication and Spotlight uniqueIdentifier generation.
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

public struct WorkspaceEntry: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let editorID: String
    public let editorDisplayName: String
    public let title: String
    public let subtitle: String
    public let kind: WorkspaceKind
    public let target: WorkspaceTarget
    public let lastOpened: Date?
    public let keywords: [String]

    public init(
        editorID: String,
        editorDisplayName: String,
        title: String,
        subtitle: String,
        kind: WorkspaceKind,
        target: WorkspaceTarget,
        lastOpened: Date? = nil,
        keywords: [String] = []
    ) {
        self.id = Self.makeStableID(editorID: editorID, canonicalKey: target.canonicalKey)
        self.editorID = editorID
        self.editorDisplayName = editorDisplayName
        self.title = title
        self.subtitle = subtitle
        self.kind = kind
        self.target = target
        self.lastOpened = lastOpened
        self.keywords = keywords
    }

    public static func makeStableID(editorID: String, canonicalKey: String) -> String {
        // Stable, URL-safe deterministic identifier suitable for CoreSpotlight uniqueIdentifier.
        let combined = "\(editorID)::\(canonicalKey)"
        let encoded = Data(combined.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "ws.\(editorID).\(encoded)"
    }
}

public struct EditorInstallation: Sendable, Hashable {
    public let isInstalled: Bool
    public let appURL: URL?
    public let bundleIdentifier: String?

    public init(isInstalled: Bool, appURL: URL?, bundleIdentifier: String?) {
        self.isInstalled = isInstalled
        self.appURL = appURL
        self.bundleIdentifier = bundleIdentifier
    }

    public static let notInstalled = EditorInstallation(
        isInstalled: false,
        appURL: nil,
        bundleIdentifier: nil
    )
}

public struct EditorStatus: Sendable, Identifiable {
    public let id: String
    public let displayName: String
    public let installation: EditorInstallation
    public let isEnabled: Bool
    public let indexedCount: Int
    public let isSecondaryWhenMissing: Bool

    public init(
        id: String,
        displayName: String,
        installation: EditorInstallation,
        isEnabled: Bool,
        indexedCount: Int,
        isSecondaryWhenMissing: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.installation = installation
        self.isEnabled = isEnabled
        self.indexedCount = indexedCount
        self.isSecondaryWhenMissing = isSecondaryWhenMissing
    }
}
