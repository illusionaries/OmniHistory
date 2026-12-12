import AppKit
import Foundation

public struct TerminalApp: Sendable, Identifiable, Hashable {
    public let id: String
    public let displayName: String
    public let bundleIdentifier: String
    public let fallbackAppName: String
    public let appURL: URL?

    public var isInstalled: Bool { appURL != nil }

    public init(
        id: String,
        displayName: String,
        bundleIdentifier: String,
        fallbackAppName: String,
        appURL: URL?
    ) {
        self.id = id
        self.displayName = displayName
        self.bundleIdentifier = bundleIdentifier
        self.fallbackAppName = fallbackAppName
        self.appURL = appURL
    }
}

public final class TerminalLauncher: Sendable {
    public static let shared = TerminalLauncher()

    private struct TerminalSpec {
        let id: String
        let displayName: String
        let bundleIdentifier: String
        let fallbackAppName: String
    }

    private static let supportedSpecs: [TerminalSpec] = [
        TerminalSpec(id: "ghostty", displayName: "Ghostty", bundleIdentifier: "com.mitchellh.ghostty", fallbackAppName: "Ghostty"),
        TerminalSpec(id: "kitty", displayName: "kitty", bundleIdentifier: "net.kovidgoyal.kitty", fallbackAppName: "kitty"),
        TerminalSpec(id: "iterm2", displayName: "iTerm2", bundleIdentifier: "com.googlecode.iterm2", fallbackAppName: "iTerm"),
        TerminalSpec(id: "warp", displayName: "Warp", bundleIdentifier: "dev.warp.Warp-Stable", fallbackAppName: "Warp"),
        TerminalSpec(id: "wezterm", displayName: "WezTerm", bundleIdentifier: "com.github.wez.wezterm", fallbackAppName: "WezTerm"),
        TerminalSpec(id: "alacritty", displayName: "Alacritty", bundleIdentifier: "org.alacritty", fallbackAppName: "Alacritty"),
        TerminalSpec(id: "terminal", displayName: "Terminal", bundleIdentifier: "com.apple.Terminal", fallbackAppName: "Terminal")
    ]

    public init() {}

    public func detectTerminals() -> [TerminalApp] {
        Self.supportedSpecs.map { spec in
            let url = resolveAppURL(bundleID: spec.bundleIdentifier, fallbackName: spec.fallbackAppName)
            return TerminalApp(
                id: spec.id,
                displayName: spec.displayName,
                bundleIdentifier: spec.bundleIdentifier,
                fallbackAppName: spec.fallbackAppName,
                appURL: url
            )
        }
    }

    public func resolvePreferredTerminal(preferredID: String?) -> TerminalApp {
        let detected = detectTerminals()
        if let preferredID,
           let match = detected.first(where: { $0.id == preferredID && $0.isInstalled }) {
            return match
        }
        // Prefer third-party developer terminals if installed, otherwise Terminal.app
        if let firstInstalled = detected.first(where: { $0.isInstalled }) {
            return firstInstalled
        }
        return TerminalApp(
            id: "terminal",
            displayName: "Terminal",
            bundleIdentifier: "com.apple.Terminal",
            fallbackAppName: "Terminal",
            appURL: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        )
    }

    /// Opens the preferred terminal in `workingDirectory` and executes `command`.
    /// When the command exits, drops the user into an interactive login shell so output stays visible.
    public func launch(
        command: String,
        workingDirectory: String?,
        preferredTerminalID: String?
    ) throws {
        let terminal = resolvePreferredTerminal(preferredID: preferredTerminalID)
        let cwd = workingDirectory.flatMap { dir -> String? in
            let normalized = PathUtilities.normalizeFilePath(dir)
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: normalized, isDirectory: &isDir) && isDir.boolValue
                ? normalized
                : nil
        } ?? PathUtilities.homeDirectoryPath

        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let fullShellCommand = "cd \(PathUtilities.shellQuote(cwd)) && \(command)"

        switch terminal.id {
        case "ghostty":
            try launchGhostty(appURL: terminal.appURL, cwd: cwd, shell: shell, command: fullShellCommand)
        case "kitty":
            try launchKitty(appURL: terminal.appURL, cwd: cwd, shell: shell, command: fullShellCommand)
        case "iterm2":
            try launchITerm2(command: fullShellCommand)
        case "wezterm":
            try launchWezTerm(appURL: terminal.appURL, cwd: cwd, shell: shell, command: fullShellCommand)
        case "alacritty":
            try launchAlacritty(appURL: terminal.appURL, cwd: cwd, shell: shell, command: fullShellCommand)
        case "warp":
            // Warp does not expose a direct `-e` flag; use a temporary executable .command helper opened with Warp
            try launchViaCommandScript(appURL: terminal.appURL, command: fullShellCommand)
        default:
            try launchAppleTerminal(command: fullShellCommand)
        }
    }

    private func launchGhostty(appURL: URL?, cwd: String, shell: String, command: String) throws {
        let targetApp = appURL?.path ?? "/Applications/Ghostty.app"
        let interactiveTail = "\(command); exec \(PathUtilities.shellQuote(shell)) -l"
        try runDetached(
            executable: "/usr/bin/open",
            arguments: [
                "-na", targetApp,
                "--args",
                "--working-directory=\(cwd)",
                "-e", shell, "-l", "-i", "-c", interactiveTail
            ]
        )
    }

    private func launchKitty(appURL: URL?, cwd: String, shell: String, command: String) throws {
        let binary = appURL?.appendingPathComponent("Contents/MacOS/kitty").path
            ?? "/Applications/kitty.app/Contents/MacOS/kitty"
        let interactiveTail = "\(command); exec \(PathUtilities.shellQuote(shell)) -l"
        if FileManager.default.isExecutableFile(atPath: binary) {
            try runDetached(
                executable: binary,
                arguments: ["--directory", cwd, shell, "-l", "-i", "-c", interactiveTail]
            )
        } else {
            try launchAppleTerminal(command: command)
        }
    }

    private func launchWezTerm(appURL: URL?, cwd: String, shell: String, command: String) throws {
        let binary = appURL?.appendingPathComponent("Contents/MacOS/wezterm").path
            ?? "/Applications/WezTerm.app/Contents/MacOS/wezterm"
        let interactiveTail = "\(command); exec \(PathUtilities.shellQuote(shell)) -l"
        if FileManager.default.isExecutableFile(atPath: binary) {
            try runDetached(
                executable: binary,
                arguments: ["start", "--cwd", cwd, "--", shell, "-l", "-i", "-c", interactiveTail]
            )
        } else {
            try launchAppleTerminal(command: command)
        }
    }

    private func launchAlacritty(appURL: URL?, cwd: String, shell: String, command: String) throws {
        let binary = appURL?.appendingPathComponent("Contents/MacOS/alacritty").path
            ?? "/Applications/Alacritty.app/Contents/MacOS/alacritty"
        let interactiveTail = "\(command); exec \(PathUtilities.shellQuote(shell)) -l"
        if FileManager.default.isExecutableFile(atPath: binary) {
            try runDetached(
                executable: binary,
                arguments: ["--working-directory", cwd, "-e", shell, "-l", "-i", "-c", interactiveTail]
            )
        } else {
            try launchAppleTerminal(command: command)
        }
    }

    private func launchITerm2(command: String) throws {
        let escaped = escapeForAppleScript(command)
        let script = """
        tell application "iTerm"
            activate
            create window with default profile command "\(escaped)"
        end tell
        """
        try runDetached(executable: "/usr/bin/osascript", arguments: ["-e", script])
    }

    private func launchAppleTerminal(command: String) throws {
        let escaped = escapeForAppleScript(command)
        let script = """
        tell application "Terminal"
            activate
            do script "\(escaped)"
        end tell
        """
        try runDetached(executable: "/usr/bin/osascript", arguments: ["-e", script])
    }

    private func launchViaCommandScript(appURL: URL?, command: String) throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("OmniHistory-launch", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let scriptURL = dir.appendingPathComponent("launch-\(UUID().uuidString).command")
        let body = """
        #!/bin/zsh -l
        rm -f \(PathUtilities.shellQuote(scriptURL.path))
        \(command)
        exec "$SHELL" -l
        """
        try body.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        if let appURL {
            try runDetached(executable: "/usr/bin/open", arguments: ["-a", appURL.path, scriptURL.path])
        } else {
            try runDetached(executable: "/usr/bin/open", arguments: [scriptURL.path])
        }
    }

    private func escapeForAppleScript(_ str: String) -> String {
        str
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private func runDetached(executable: String, arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    private func resolveAppURL(bundleID: String, fallbackName: String) -> URL? {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
           FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        let searchDirs = [
            "/Applications",
            "/System/Applications/Utilities",
            (PathUtilities.homeDirectoryPath as NSString).appendingPathComponent("Applications")
        ]
        for dir in searchDirs {
            let candidate = (dir as NSString).appendingPathComponent("\(fallbackName).app")
            if FileManager.default.fileExists(atPath: candidate) {
                return URL(fileURLWithPath: candidate)
            }
        }
        return nil
    }
}
