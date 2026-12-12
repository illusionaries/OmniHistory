# WorkspaceSpotlight

A lightweight native macOS menu bar utility that indexes recent workspaces and projects from multiple code editors into **Apple Spotlight** using **Core Spotlight (`CSSearchableIndex`)**, allowing you to search and open workspaces directly from `⌘ Space`.

## Features

- **Native Spotlight Integration**: Pushes recent workspaces (with editor icons, paths, remote badges, and search aliases) into `CSSearchableIndex.default()`. Selecting a result routes back to `WorkspaceSpotlight` and opens the project in the right editor.
- **Minimal Menu Bar UI**: Runs as a background menu bar accessory (`LSUIElement`), showing indexed counts, per-editor toggle switches, manual refresh, re-detection, and Launch at Login (`SMAppService`).
- **Multilingual Support**: Ships with native macOS `.lproj` localizations (`en`, `zh-Hans`, `zh-Hant`, `ja`) that follow system language or per-app language preferences in System Settings, plus bilingual Spotlight search keywords.
- **Automatic Editor Detection**: Detects installed editors via LaunchServices (`NSWorkspace`) and disables switches for editors that are not installed.
- **Extensible `EditorProvider` Architecture**: Built around a protocol-oriented provider abstraction rather than hardcoding VS Code.
- **Live Auto-Sync**: Watches editor state files/directories with kernel vnode events (`DispatchSourceFileSystemObject`) plus a low-frequency fallback timer.

## Supported Editors

| Family / Provider | Built-in Editors | Storage Source |
|---|---|---|
| `VSCodeFamilyProvider` | Visual Studio Code, Cursor, VS Code Insiders, Windsurf, Antigravity, VSCodium | `storage.json` (`MenubarRecentMenu`, `windowsState`, `backupWorkspaces`), `state.vscdb`, and `workspaceStorage/*/workspace.json` |
| `ZedProvider` | Zed, Zed Preview | `Zed/db/0-stable/db.sqlite` (`workspaces` + `remote_connections` for SSH) |
| `XcodeProvider` | Xcode | `LSSharedFileList` (`com.apple.dt.xcode.sfl4`/`.sfl3`/`.sfl2`) |
| `JetBrainsProvider` | IntelliJ IDEA, PyCharm, WebStorm, GoLand, CLion, RustRover | `JetBrains/<Product>/options/recentProjects.xml` |

## Adding a New Editor

Conform to `EditorProvider` in `Sources/WorkspaceSpotlightCore/Protocols/EditorProvider.swift` and register it in `EditorRegistry.defaultProviders()`:

```swift
public protocol EditorProvider: Sendable {
    var id: String { get }
    var displayName: String { get }
    var searchAliases: [String] { get }
    var supportedBundleIdentifiers: [String] { get }
    var fallbackAppNames: [String] { get }
    func watchPaths() -> [String]
    func fetchRecentWorkspaces(limit: Int) -> [WorkspaceEntry]
    func open(workspace: WorkspaceEntry, installation: EditorInstallation) throws
}
```

## Build & Install

```bash
# Run unit tests
swift test

# Build .app bundle into ./dist/WorkspaceSpotlight.app
./scripts/build-app.sh

# Build, install to ~/Applications/WorkspaceSpotlight.app, and register with LaunchServices
./scripts/build-app.sh --install

# Launch
open ~/Applications/WorkspaceSpotlight.app
```

## Diagnostics

Dump detected editors and discovered recent workspaces to stdout without launching the menu bar app:

```bash
~/Applications/WorkspaceSpotlight.app/Contents/MacOS/WorkspaceSpotlight --dump
```
