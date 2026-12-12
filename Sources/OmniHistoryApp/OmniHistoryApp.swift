import AppKit
import OmniHistoryCore
import SwiftUI

struct OmniHistoryApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    static let settingsWindowID = "settings"

    var body: some Scene {
        MenuBarExtra {
            MenuBarContent(coordinator: appDelegate.coordinator)
        } label: {
            Image(systemName: menuBarSymbolName)
                .accessibilityLabel("OmniHistory")
        }
        .menuBarExtraStyle(.menu)

        Window(
            L10n.string("settings.window.title", fallback: "OmniHistory Settings"),
            id: Self.settingsWindowID
        ) {
            SettingsView(
                coordinator: appDelegate.coordinator,
                indexer: appDelegate.indexer
            )
        }
        .defaultSize(width: 740, height: 520)
        .windowToolbarStyle(.unified)
        .windowResizability(.contentMinSize)
    }

    private var menuBarSymbolName: String {
        let preferred = "clock.arrow.trianglehead.counterclockwise.rotate.90"
        if NSImage(systemSymbolName: preferred, accessibilityDescription: nil) != nil {
            return preferred
        }
        return "rectangle.and.text.magnifyingglass"
    }
}

private struct MenuBarContent: View {
    @ObservedObject var coordinator: SyncCoordinator
    @Environment(\.openWindow) private var openWindow

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter
    }()

    var body: some View {
        Text(statusHeaderText)

        if let errorMsg = coordinator.lastErrorMessage {
            Text("⚠ \(errorMsg)")
        }

        Divider()

        ForEach(SourceCategory.allCases) { category in
            let count = coordinator.indexedCount(for: category)
            let activeSources = coordinator.statuses(for: category)
                .filter { $0.availability.canIndex && $0.isEnabled }
                .count
            Text(L10n.format(
                "menu.category.summary",
                fallback: "%@: %d items (%d sources)",
                category.localizedTitle,
                count,
                activeSources
            ))
        }

        Divider()

        Button(L10n.string("menu.action.refresh", fallback: "Refresh Index Now")) {
            Task { await coordinator.syncAll() }
        }
        .keyboardShortcut("r")
        .disabled(coordinator.isSyncing)

        Button(L10n.string("menu.action.redetect", fallback: "Re-detect Sources")) {
            coordinator.detectAll(refreshShellPath: true)
            Task { await coordinator.syncAll() }
        }
        .disabled(coordinator.isSyncing)

        Button(L10n.string("menu.action.settings", fallback: "Settings...")) {
            NSApp.activate(ignoringOtherApps: true)
            openWindow(id: OmniHistoryApp.settingsWindowID)
        }
        .keyboardShortcut(",")

        Divider()

        Button(L10n.string("menu.action.quit", fallback: "Quit OmniHistory")) {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }

    private var statusHeaderText: String {
        if coordinator.isSyncing {
            return L10n.string("menu.status.syncing", fallback: "OmniHistory • Syncing index...")
        }
        if let lastSync = coordinator.lastSyncDate {
            let timeStr = Self.timeFormatter.string(from: lastSync)
            return L10n.format(
                "menu.status.indexed",
                fallback: "OmniHistory • %d items indexed (%@)",
                coordinator.totalIndexedCount,
                timeStr
            )
        }
        return L10n.string("menu.status.ready", fallback: "OmniHistory • Ready")
    }
}
