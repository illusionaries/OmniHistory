import AppKit
import Foundation

public struct TerminalApp: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public let displayName: String
    public let bundleIdentifier: String
    public let fallbackAppName: String
    public let supportsTabs: Bool
    public let appURL: URL?

    public var isInstalled: Bool { appURL != nil }

    public init(
        id: String,
        displayName: String,
        bundleIdentifier: String,
        fallbackAppName: String,
        supportsTabs: Bool,
        appURL: URL?
    ) {
        self.id = id
        self.displayName = displayName
        self.bundleIdentifier = bundleIdentifier
        self.fallbackAppName = fallbackAppName
        self.supportsTabs = supportsTabs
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
        let supportsTabs: Bool
    }

    private static let supportedSpecs: [TerminalSpec] = [
        TerminalSpec(id: "ghostty", displayName: "Ghostty", bundleIdentifier: "com.mitchellh.ghostty", fallbackAppName: "Ghostty", supportsTabs: true),
        TerminalSpec(id: "kitty", displayName: "kitty", bundleIdentifier: "net.kovidgoyal.kitty", fallbackAppName: "kitty", supportsTabs: true),
        TerminalSpec(id: "iterm2", displayName: "iTerm2", bundleIdentifier: "com.googlecode.iterm2", fallbackAppName: "iTerm", supportsTabs: true),
        TerminalSpec(id: "wezterm", displayName: "WezTerm", bundleIdentifier: "com.github.wez.wezterm", fallbackAppName: "WezTerm", supportsTabs: true),
        TerminalSpec(id: "warp", displayName: "Warp", bundleIdentifier: "dev.warp.Warp-Stable", fallbackAppName: "Warp", supportsTabs: false),
        TerminalSpec(id: "alacritty", displayName: "Alacritty", bundleIdentifier: "org.alacritty", fallbackAppName: "Alacritty", supportsTabs: false),
        TerminalSpec(id: "terminal", displayName: "Terminal", bundleIdentifier: "com.apple.Terminal", fallbackAppName: "Terminal", supportsTabs: true)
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
                supportsTabs: spec.supportsTabs,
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
        if let firstInstalled = detected.first(where: { $0.isInstalled }) {
            return firstInstalled
        }
        return TerminalApp(
            id: "terminal",
            displayName: "Terminal",
            bundleIdentifier: "com.apple.Terminal",
            fallbackAppName: "Terminal",
            supportsTabs: true,
            appURL: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        )
    }

    /// Opens the preferred terminal in `workingDirectory` and executes `command`.
    /// When `openMode == .newTab` and the terminal supports tab creation, opens a new tab
    /// in the front window (creating a window automatically if none exist).
    public func launch(
        command: String,
        workingDirectory: String?,
        preferredTerminalID: String?,
        openMode: TerminalOpenMode = .newTab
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
            try launchGhostty(appURL: terminal.appURL, cwd: cwd, shell: shell, command: command, fullShellCommand: fullShellCommand, openMode: openMode)
        case "kitty":
            try launchKitty(appURL: terminal.appURL, cwd: cwd, shell: shell, command: fullShellCommand, openMode: openMode)
        case "iterm2":
            try launchITerm2(command: fullShellCommand, openMode: openMode)
        case "wezterm":
            try launchWezTerm(appURL: terminal.appURL, cwd: cwd, shell: shell, command: fullShellCommand, openMode: openMode)
        case "alacritty":
            try launchAlacritty(appURL: terminal.appURL, cwd: cwd, shell: shell, command: fullShellCommand)
        case "warp":
            try launchViaCommandScript(appURL: terminal.appURL, command: fullShellCommand)
        default:
            try launchAppleTerminal(command: fullShellCommand, openMode: openMode)
        }
    }

    private func launchGhostty(
        appURL: URL?,
        cwd: String,
        shell: String,
        command: String,
        fullShellCommand: String,
        openMode: TerminalOpenMode
    ) throws {
        // Ghostty provides a native AppleScript dictionary supporting `new tab in front window`
        // and `new window` with `surface configuration` (`initial working directory` + `initial input`).
        let escapedCWD = escapeForAppleScript(cwd)
        let escapedInput = escapeForAppleScript(command)
        let openAction: String
        if openMode == .newTab {
            openAction = """
            if (count of windows) > 0 then
                new tab in front window with configuration cfg
            else
                new window with configuration cfg
            end if
            """
        } else {
            openAction = "new window with configuration cfg"
        }

        let script = """
        tell application "Ghostty"
            activate
            set cfg to new surface configuration
            set initial working directory of cfg to "\(escapedCWD)"
            set initial input of cfg to "\(escapedInput)" & linefeed
            \(openAction)
        end tell
        """

        if runSyncExitZero(executable: "/usr/bin/osascript", arguments: ["-e", script]) {
            return
        }

        // Fallback if Ghostty AppleScript is disabled or older Ghostty build
        let targetApp = appURL?.path ?? "/Applications/Ghostty.app"
        let interactiveTail = "\(fullShellCommand); exec \(PathUtilities.shellQuote(shell)) -l"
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

    private func launchKitty(appURL: URL?, cwd: String, shell: String, command: String, openMode: TerminalOpenMode) throws {
        let interactiveTail = "\(command); exec \(PathUtilities.shellQuote(shell)) -l"
        if openMode == .newTab {
            // Try kitty remote control (`kitten @ launch --type=tab`) if running with remote control enabled
            let kittenBin = appURL?.appendingPathComponent("Contents/MacOS/kitten").path
                ?? "/Applications/kitty.app/Contents/MacOS/kitten"
            if FileManager.default.isExecutableFile(atPath: kittenBin),
               runSyncExitZero(
                   executable: kittenBin,
                   arguments: ["@", "launch", "--type=tab", "--cwd", cwd, shell, "-l", "-i", "-c", interactiveTail]
               ) {
                if let appURL {
                    NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
                }
                return
            }
        }

        let binary = appURL?.appendingPathComponent("Contents/MacOS/kitty").path
            ?? "/Applications/kitty.app/Contents/MacOS/kitty"
        if FileManager.default.isExecutableFile(atPath: binary) {
            try runDetached(
                executable: binary,
                arguments: ["--single-instance", "--directory", cwd, shell, "-l", "-i", "-c", interactiveTail]
            )
        } else {
            try launchAppleTerminal(command: command, openMode: openMode)
        }
    }

    private func launchWezTerm(appURL: URL?, cwd: String, shell: String, command: String, openMode: TerminalOpenMode) throws {
        let binary = appURL?.appendingPathComponent("Contents/MacOS/wezterm").path
            ?? "/Applications/WezTerm.app/Contents/MacOS/wezterm"
        let interactiveTail = "\(command); exec \(PathUtilities.shellQuote(shell)) -l"

        if openMode == .newTab,
           FileManager.default.isExecutableFile(atPath: binary),
           runSyncExitZero(
               executable: binary,
               arguments: ["cli", "spawn", "--cwd", cwd, "--", shell, "-l", "-i", "-c", interactiveTail]
           ) {
            if let appURL {
                NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
            }
            return
        }

        if FileManager.default.isExecutableFile(atPath: binary) {
            try runDetached(
                executable: binary,
                arguments: ["start", "--cwd", cwd, "--", shell, "-l", "-i", "-c", interactiveTail]
            )
        } else {
            try launchAppleTerminal(command: command, openMode: openMode)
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
            try launchAppleTerminal(command: command, openMode: .newWindow)
        }
    }

    private func launchITerm2(command: String, openMode: TerminalOpenMode) throws {
        let escaped = escapeForAppleScript(command)
        let script: String
        if openMode == .newTab {
            script = """
            tell application "iTerm"
                activate
                if (count of windows) > 0 then
                    tell current window
                        create tab with default profile command "\(escaped)"
                    end tell
                else
                    create window with default profile command "\(escaped)"
                end if
            end tell
            """
        } else {
            script = """
            tell application "iTerm"
                activate
                create window with default profile command "\(escaped)"
            end tell
            """
        }
        try runDetached(executable: "/usr/bin/osascript", arguments: ["-e", script])
    }

    private func launchAppleTerminal(command: String, openMode: TerminalOpenMode) throws {
        let escaped = escapeForAppleScript(command)
        if openMode == .newTab {
            let script = """
            tell application "Terminal"
                activate
                if (count of windows) > 0 then
                    try
                        tell application "System Events" to keystroke "t" using command down
                        delay 0.15
                        do script "\(escaped)" in selected tab of front window
                    on error
                        do script "\(escaped)"
                    end try
                else
                    do script "\(escaped)"
                end if
            end tell
            """
            try runDetached(executable: "/usr/bin/osascript", arguments: ["-e", script])
        } else {
            let script = """
            tell application "Terminal"
                activate
                do script "\(escaped)"
            end tell
            """
            try runDetached(executable: "/usr/bin/osascript", arguments: ["-e", script])
        }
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

    private func runSyncExitZero(executable: String, arguments: [String], timeout: TimeInterval = 2.0) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return false
        }
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if process.isRunning {
            process.terminate()
            return false
        }
        return process.terminationStatus == 0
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
