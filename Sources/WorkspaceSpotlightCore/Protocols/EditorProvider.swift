import AppKit
import Foundation

public enum EditorOpenError: LocalizedError {
    case editorNotInstalled(String)
    case invalidTarget(String)
    case launchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .editorNotInstalled(let name):
            return L10n.format("error.editor_not_installed", fallback: "%@ is not installed.", name)
        case .invalidTarget(let detail):
            return L10n.format("error.invalid_target", fallback: "Cannot open workspace target: %@", detail)
        case .launchFailed(let detail):
            return L10n.format("error.launch_failed", fallback: "Failed to launch editor: %@", detail)
        }
    }
}

/// Core abstraction for any editor/IDE whose recent workspaces can be indexed into Spotlight.
/// To support a new editor (e.g. Sublime Text, Fleet, Neovide), conform to `EditorProvider`
/// and register it in `EditorRegistry.defaultProviders()`.
public protocol EditorProvider: Sendable {
    var id: String { get }
    var displayName: String { get }
    var searchAliases: [String] { get }
    var supportedBundleIdentifiers: [String] { get }
    var fallbackAppNames: [String] { get }

    /// When true and not installed, the UI may place it in a secondary submenu to keep the menu compact.
    var isSecondaryWhenMissing: Bool { get }

    func detectInstallation() -> EditorInstallation
    func watchPaths() -> [String]
    func fetchRecentWorkspaces(limit: Int) -> [WorkspaceEntry]
    func open(workspace: WorkspaceEntry, installation: EditorInstallation) throws
}

public extension EditorProvider {
    var isSecondaryWhenMissing: Bool { false }

    func detectInstallation() -> EditorInstallation {
        for bundleID in supportedBundleIdentifiers {
            if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
               FileManager.default.fileExists(atPath: appURL.path) {
                return EditorInstallation(
                    isInstalled: true,
                    appURL: appURL,
                    bundleIdentifier: bundleID
                )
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
                    return EditorInstallation(
                        isInstalled: true,
                        appURL: url,
                        bundleIdentifier: bundleID
                    )
                }
            }
        }

        return .notInstalled
    }

    /// Helper to launch a local file/folder path directly with the editor's `.app` bundle via NSWorkspace.
    func openLocalURLs(_ urls: [URL], with appURL: URL) throws {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open(urls, withApplicationAt: appURL, configuration: configuration) { _, error in
            if let error {
                NSLog("[WorkspaceSpotlight] Failed to open %@ with %@: %@", urls.map(\.path).joined(separator: ", "), appURL.path, error.localizedDescription)
            }
        }
    }

    /// Helper to run an editor CLI executable asynchronously without blocking the main thread.
    func launchProcess(executablePath: String, arguments: [String]) throws {
        guard FileManager.default.isExecutableFile(atPath: executablePath) else {
            throw EditorOpenError.launchFailed("Executable not found at \(executablePath)")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }
}

public enum EditorRegistry {
    public static func defaultProviders() -> [any EditorProvider] {
        var providers: [any EditorProvider] = []
        providers.append(contentsOf: VSCodeFamilyProvider.builtInProviders())
        providers.append(contentsOf: ZedProvider.builtInProviders())
        providers.append(XcodeProvider())
        providers.append(contentsOf: JetBrainsProvider.builtInProviders())
        return providers
    }
}
