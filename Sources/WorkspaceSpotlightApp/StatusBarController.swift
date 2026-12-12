import AppKit
import Foundation
import WorkspaceSpotlightCore

@MainActor
final class StatusBarController: NSObject {
    private let statusItem: NSStatusItem
    private let coordinator: SyncCoordinator
    private let launchAtLoginProvider: () -> Bool
    private let toggleLaunchAtLoginHandler: () -> Void
    private let menu = NSMenu()

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = .none
        return f
    }()

    init(
        coordinator: SyncCoordinator,
        launchAtLoginProvider: @escaping () -> Bool,
        toggleLaunchAtLogin: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self.launchAtLoginProvider = launchAtLoginProvider
        self.toggleLaunchAtLoginHandler = toggleLaunchAtLogin
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        configureStatusButton()
        menu.autoenablesItems = false
        statusItem.menu = menu
        rebuildMenu()
    }

    private func configureStatusButton() {
        guard let button = statusItem.button else { return }
        let symbolName = "rectangle.and.text.magnifyingglass"
        if let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "WorkspaceSpotlight") {
            let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
            let configured = image.withSymbolConfiguration(config) ?? image
            configured.isTemplate = true
            button.image = configured
        } else {
            button.title = "WS"
        }
        button.toolTip = L10n.string(
            "menu.tooltip",
            fallback: "WorkspaceSpotlight — Spotlight editor workspace indexer"
        )
    }

    func rebuildMenu() {
        menu.removeAllItems()

        // 1. Header status
        let headerText: String
        if coordinator.isSyncing {
            headerText = L10n.string(
                "menu.status.syncing",
                fallback: "WorkspaceSpotlight • Syncing index..."
            )
        } else if let lastSync = coordinator.lastSyncDate {
            let timeStr = Self.timeFormatter.string(from: lastSync)
            headerText = L10n.format(
                "menu.status.indexed",
                fallback: "WorkspaceSpotlight • %d workspaces indexed (%@)",
                coordinator.totalIndexedCount,
                timeStr
            )
        } else {
            headerText = L10n.string(
                "menu.status.ready",
                fallback: "WorkspaceSpotlight • Ready"
            )
        }
        let headerItem = NSMenuItem(title: headerText, action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        menu.addItem(headerItem)

        if let errorMsg = coordinator.lastErrorMessage {
            let errItem = NSMenuItem(title: "⚠ \(errorMsg)", action: nil, keyEquivalent: "")
            errItem.isEnabled = false
            menu.addItem(errItem)
        }

        menu.addItem(.separator())

        // 2. Installed editors (interactive toggles)
        let installed = coordinator.statuses.filter { $0.installation.isInstalled }
        let primaryMissing = coordinator.statuses.filter { !$0.installation.isInstalled && !$0.isSecondaryWhenMissing }
        let secondaryMissing = coordinator.statuses.filter { !$0.installation.isInstalled && $0.isSecondaryWhenMissing }

        let editorsHeader = NSMenuItem(
            title: L10n.string("menu.section.editors", fallback: "Editor Indexing"),
            action: nil,
            keyEquivalent: ""
        )
        editorsHeader.isEnabled = false
        menu.addItem(editorsHeader)

        if installed.isEmpty {
            let emptyItem = NSMenuItem(
                title: L10n.string("menu.editors.none", fallback: "No supported editors detected"),
                action: nil,
                keyEquivalent: ""
            )
            emptyItem.isEnabled = false
            menu.addItem(emptyItem)
        } else {
            let pausedSuffix = L10n.string("menu.editor.paused_suffix", fallback: " (Paused)")
            for status in installed {
                let countSuffix = status.isEnabled ? " (\(status.indexedCount))" : pausedSuffix
                let item = NSMenuItem(
                    title: "\(status.displayName)\(countSuffix)",
                    action: #selector(toggleEditor(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = status.id
                item.state = status.isEnabled ? .on : .off
                item.isEnabled = true
                if let appURL = status.installation.appURL {
                    item.image = smallIcon(forAppURL: appURL)
                }
                menu.addItem(item)
            }
        }

        // 3. Not-installed editors (disabled items)
        if !primaryMissing.isEmpty || !secondaryMissing.isEmpty {
            menu.addItem(.separator())
            for status in primaryMissing {
                let item = NSMenuItem(
                    title: L10n.format(
                        "menu.editor.not_installed",
                        fallback: "%@ (Not Installed)",
                        status.displayName
                    ),
                    action: nil,
                    keyEquivalent: ""
                )
                item.isEnabled = false
                menu.addItem(item)
            }

            if !secondaryMissing.isEmpty {
                let moreItem = NSMenuItem(
                    title: L10n.format(
                        "menu.editor.more_not_installed",
                        fallback: "Other Uninstalled Editors (%d)",
                        secondaryMissing.count
                    ),
                    action: nil,
                    keyEquivalent: ""
                )
                let submenu = NSMenu()
                submenu.autoenablesItems = false
                for status in secondaryMissing {
                    let sub = NSMenuItem(
                        title: L10n.format(
                            "menu.editor.not_installed",
                            fallback: "%@ (Not Installed)",
                            status.displayName
                        ),
                        action: nil,
                        keyEquivalent: ""
                    )
                    sub.isEnabled = false
                    submenu.addItem(sub)
                }
                moreItem.submenu = submenu
                menu.addItem(moreItem)
            }
        }

        menu.addItem(.separator())

        // 4. Actions
        let refreshItem = NSMenuItem(
            title: L10n.string("menu.action.refresh", fallback: "Refresh Index Now"),
            action: #selector(refreshNow),
            keyEquivalent: "r"
        )
        refreshItem.target = self
        refreshItem.isEnabled = !coordinator.isSyncing
        menu.addItem(refreshItem)

        let redetectItem = NSMenuItem(
            title: L10n.string("menu.action.redetect", fallback: "Re-detect Installed Editors"),
            action: #selector(redetectEditors),
            keyEquivalent: ""
        )
        redetectItem.target = self
        redetectItem.isEnabled = !coordinator.isSyncing
        menu.addItem(redetectItem)

        let loginItem = NSMenuItem(
            title: L10n.string("menu.action.launch_at_login", fallback: "Launch at Login"),
            action: #selector(toggleLaunchAtLogin),
            keyEquivalent: ""
        )
        loginItem.target = self
        loginItem.state = launchAtLoginProvider() ? .on : .off
        loginItem.isEnabled = true
        menu.addItem(loginItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: L10n.string("menu.action.quit", fallback: "Quit WorkspaceSpotlight"),
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        quitItem.isEnabled = true
        menu.addItem(quitItem)
    }

    private func smallIcon(forAppURL appURL: URL) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: appURL.path)
        let copy = (icon.copy() as? NSImage) ?? icon
        copy.size = NSSize(width: 16, height: 16)
        return copy
    }

    @objc private func toggleEditor(_ sender: NSMenuItem) {
        guard let editorID = sender.representedObject as? String else { return }
        let currentlyEnabled = sender.state == .on
        coordinator.setEditorEnabled(editorID, enabled: !currentlyEnabled)
    }

    @objc private func refreshNow() {
        Task {
            await coordinator.syncAll()
        }
    }

    @objc private func redetectEditors() {
        coordinator.detectEditors()
        Task {
            await coordinator.syncAll()
        }
    }

    @objc private func toggleLaunchAtLogin() {
        toggleLaunchAtLoginHandler()
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }
}
