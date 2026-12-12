import AppKit
import Foundation
import OmniHistoryCore

@MainActor
final class StatusBarController: NSObject {
    private let statusItem: NSStatusItem
    private let coordinator: SyncCoordinator
    private let openSettingsHandler: () -> Void
    private let menu = NSMenu()

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = .none
        return f
    }()

    init(
        coordinator: SyncCoordinator,
        openSettings: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self.openSettingsHandler = openSettings
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        configureStatusButton()
        menu.autoenablesItems = false
        statusItem.menu = menu
        rebuildMenu()
    }

    private func configureStatusButton() {
        guard let button = statusItem.button else { return }
        let symbolName = "clock.arrow.trianglehead.counterclockwise.rotate.90"
        let fallbackSymbol = "rectangle.and.text.magnifyingglass"
        if let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "OmniHistory")
            ?? NSImage(systemSymbolName: fallbackSymbol, accessibilityDescription: "OmniHistory") {
            let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
            let configured = image.withSymbolConfiguration(config) ?? image
            configured.isTemplate = true
            button.image = configured
        } else {
            button.title = "OH"
        }
        button.toolTip = L10n.string(
            "menu.tooltip",
            fallback: "OmniHistory — Universal Spotlight history indexer"
        )
    }

    func rebuildMenu() {
        menu.removeAllItems()

        // 1. Status header
        let headerText: String
        if coordinator.isSyncing {
            headerText = L10n.string("menu.status.syncing", fallback: "OmniHistory • Syncing index...")
        } else if let lastSync = coordinator.lastSyncDate {
            let timeStr = Self.timeFormatter.string(from: lastSync)
            headerText = L10n.format(
                "menu.status.indexed",
                fallback: "OmniHistory • %d items indexed (%@)",
                coordinator.totalIndexedCount,
                timeStr
            )
        } else {
            headerText = L10n.string("menu.status.ready", fallback: "OmniHistory • Ready")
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

        // 2. Concise per-category summary
        for category in SourceCategory.allCases {
            let count = coordinator.indexedCount(for: category)
            let activeSources = coordinator.statuses(for: category).filter { $0.availability.canIndex && $0.isEnabled }.count
            let summary = NSMenuItem(
                title: L10n.format(
                    "menu.category.summary",
                    fallback: "%@: %d items (%d sources)",
                    category.localizedTitle,
                    count,
                    activeSources
                ),
                action: nil,
                keyEquivalent: ""
            )
            summary.isEnabled = false
            menu.addItem(summary)
        }

        menu.addItem(.separator())

        // 3. Core actions
        let refreshItem = NSMenuItem(
            title: L10n.string("menu.action.refresh", fallback: "Refresh Index Now"),
            action: #selector(refreshNow),
            keyEquivalent: "r"
        )
        refreshItem.target = self
        refreshItem.isEnabled = !coordinator.isSyncing
        menu.addItem(refreshItem)

        let redetectItem = NSMenuItem(
            title: L10n.string("menu.action.redetect", fallback: "Re-detect Sources"),
            action: #selector(redetectAll),
            keyEquivalent: ""
        )
        redetectItem.target = self
        redetectItem.isEnabled = !coordinator.isSyncing
        menu.addItem(redetectItem)

        let settingsItem = NSMenuItem(
            title: L10n.string("menu.action.settings", fallback: "Settings..."),
            action: #selector(openSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        settingsItem.isEnabled = true
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: L10n.string("menu.action.quit", fallback: "Quit OmniHistory"),
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        quitItem.isEnabled = true
        menu.addItem(quitItem)
    }

    @objc private func refreshNow() {
        Task {
            await coordinator.syncAll()
        }
    }

    @objc private func redetectAll() {
        coordinator.detectAll(refreshShellPath: true)
        Task {
            await coordinator.syncAll()
        }
    }

    @objc private func openSettings() {
        openSettingsHandler()
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }
}
