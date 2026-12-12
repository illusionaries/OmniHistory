import AppKit
import Foundation

public enum HistoryOpenError: LocalizedError {
    case sourceUnavailable(String)
    case invalidTarget(String)
    case launchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .sourceUnavailable(let name):
            return L10n.format("error.source_unavailable", fallback: "%@ is not installed.", name)
        case .invalidTarget(let detail):
            return L10n.format("error.invalid_target", fallback: "Cannot open target: %@", detail)
        case .launchFailed(let detail):
            return L10n.format("error.launch_failed", fallback: "Failed to launch: %@", detail)
        }
    }
}

public struct OpenContext: Sendable {
    public let availability: SourceAvailability
    public let preferredTerminalID: String?
    public let terminalOpenMode: TerminalOpenMode
    public let terminalLauncher: TerminalLauncher

    public init(
        availability: SourceAvailability,
        preferredTerminalID: String?,
        terminalOpenMode: TerminalOpenMode = .newTab,
        terminalLauncher: TerminalLauncher = .shared
    ) {
        self.availability = availability
        self.preferredTerminalID = preferredTerminalID
        self.terminalOpenMode = terminalOpenMode
        self.terminalLauncher = terminalLauncher
    }
}

/// Core protocol for any history source (Editor, Coding Agent, SSH Hosts, Browser, etc.)
/// whose recent history can be indexed into Spotlight and reopened on selection.
public protocol HistoryProvider: Sendable {
    var id: String { get }
    var displayName: String { get }
    var category: SourceCategory { get }
    var searchAliases: [String] { get }
    var supportedBundleIdentifiers: [String] { get }
    var fallbackAppNames: [String] { get }
    var cliExecutableNames: [String] { get }

    /// Optional bundled PNG icon name inside `Resources/Icons/<name>.png` (without `.png`).
    var bundledIconName: String? { get }
    var isSecondaryWhenMissing: Bool { get }
    /// Non-nil when a source is temporarily disabled due to a known current limitation (e.g. cannot resume).
    var limitationReasonKey: String? { get }

    /// Checks whether local history files/databases exist on disk even if the binary/app is missing.
    func hasLocalHistory() -> Bool

    func detectAvailability() -> SourceAvailability
    func watchPaths() -> [String]
    func fetchRecentEntries(limit: Int) -> [HistoryEntry]
    func open(entry: HistoryEntry, context: OpenContext) throws
}

public extension HistoryProvider {
    var supportedBundleIdentifiers: [String] { [] }
    var fallbackAppNames: [String] { [] }
    var cliExecutableNames: [String] { [] }
    var bundledIconName: String? { nil }
    var isSecondaryWhenMissing: Bool { false }
    var limitationReasonKey: String? { nil }

    func detectGUIApp() -> (url: URL, bundleID: String?)? {
        for bundleID in supportedBundleIdentifiers {
            if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
               FileManager.default.fileExists(atPath: appURL.path) {
                return (appURL, bundleID)
            }
        }

        let searchDirs = [
            "/Applications",
            (PathUtilities.homeDirectoryPath as NSString).appendingPathComponent("Applications")
        ]
        for dir in searchDirs {
            for appName in fallbackAppNames {
                let candidate = (dir as NSString).appendingPathComponent("\(appName).app")
                if FileManager.default.fileExists(atPath: candidate) {
                    let url = URL(fileURLWithPath: candidate)
                    let bundleID = Bundle(url: url)?.bundleIdentifier ?? supportedBundleIdentifiers.first
                    return (url, bundleID)
                }
            }
        }
        return nil
    }

    func detectCLIExecutable() -> String? {
        for name in cliExecutableNames {
            if let path = ShellPathResolver.shared.resolveExecutable(named: name) {
                return path
            }
        }
        return nil
    }

    func detectAvailability() -> SourceAvailability {
        let gui = detectGUIApp()
        let cli = detectCLIExecutable()
        let hasHistory = hasLocalHistory()

        if let reasonKey = limitationReasonKey {
            return SourceAvailability(
                state: .unsupportedLimitation,
                appURL: gui?.url,
                cliExecutablePath: cli,
                bundleIdentifier: gui?.bundleID,
                hasLocalHistory: hasHistory,
                limitationReasonKey: reasonKey
            )
        }

        if gui != nil || cli != nil {
            return SourceAvailability(
                state: .available,
                appURL: gui?.url,
                cliExecutablePath: cli,
                bundleIdentifier: gui?.bundleID,
                hasLocalHistory: hasHistory
            )
        }

        if hasHistory {
            return SourceAvailability(
                state: .historyOnlyMissingBinary,
                appURL: nil,
                cliExecutablePath: nil,
                bundleIdentifier: nil,
                hasLocalHistory: true
            )
        }

        return .unavailable
    }

    func openLocalURLs(_ urls: [URL], with appURL: URL) throws {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open(urls, withApplicationAt: appURL, configuration: configuration) { _, error in
            if let error {
                NSLog("[OmniHistory] Failed to open %@ with %@: %@", urls.map(\.path).joined(separator: ", "), appURL.path, error.localizedDescription)
            }
        }
    }

    func launchProcess(executablePath: String, arguments: [String]) throws {
        guard FileManager.default.isExecutableFile(atPath: executablePath) else {
            throw HistoryOpenError.launchFailed("Executable not found at \(executablePath)")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    /// Graceful fallback when the user clicks an indexed entry whose app/CLI binary is missing:
    /// opens the working directory or transcript in Finder so the history remains useful.
    func openMissingBinaryFallback(entry: HistoryEntry) -> Bool {
        switch entry.target {
        case .filePath(let path):
            if FileManager.default.fileExists(atPath: path) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                return true
            }
        case .agentSession(_, let cwd, let transcriptPath):
            if let cwd, FileManager.default.fileExists(atPath: cwd) {
                NSWorkspace.shared.open(URL(fileURLWithPath: cwd))
                return true
            }
            if let transcriptPath, FileManager.default.fileExists(atPath: transcriptPath) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: transcriptPath)])
                return true
            }
        case .multiPath(let paths):
            if let first = paths.first, FileManager.default.fileExists(atPath: first) {
                NSWorkspace.shared.open(URL(fileURLWithPath: first))
                return true
            }
        default:
            break
        }
        return false
    }
}

public enum SourceRegistry {
    public static func defaultProviders() -> [any HistoryProvider] {
        var providers: [any HistoryProvider] = []
        // 1. Editors
        providers.append(contentsOf: VSCodeFamilyProvider.builtInProviders())
        providers.append(contentsOf: ZedProvider.builtInProviders())
        providers.append(XcodeProvider())
        providers.append(contentsOf: JetBrainsProvider.builtInProviders())
        // 2. Coding Agents
        providers.append(AntigravityAgentProvider())
        providers.append(OpenCodeProvider())
        providers.append(ClaudeCodeProvider())
        providers.append(CodexProvider())
        providers.append(KimiCodeProvider())
        providers.append(DshProvider())
        providers.append(OmpProvider())
        providers.append(PiProvider())
        // 3. SSH Hosts
        providers.append(SSHHostProvider())
        return providers
    }
}
