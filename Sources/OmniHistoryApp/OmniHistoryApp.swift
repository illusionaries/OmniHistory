import AppKit
import OmniHistoryCore
import SwiftUI

struct OmniHistoryApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ObservedObject private var coordinator = AppRuntime.coordinator

    static let settingsWindowID = "settings"

    var body: some Scene {
        MenuBarExtra(isInserted: menuBarInsertedBinding) {
            MenuBarContent(coordinator: coordinator)
        } label: {
            MenuBarLabel(symbolName: menuBarSymbolName, appDelegate: appDelegate)
        }
        .menuBarExtraStyle(.menu)

        settingsWindowScene
    }

    private var settingsWindowScene: some Scene {
        let scene = Window(
            L10n.string("settings.window.title", fallback: "OmniHistory Settings"),
            id: Self.settingsWindowID
        ) {
            SettingsWindowHost(
                coordinator: coordinator,
                indexer: AppRuntime.indexer,
                appDelegate: appDelegate
            )
        }
        .defaultSize(width: 740, height: 520)
        .windowToolbarStyle(.unified)
        .windowResizability(.contentMinSize)

        if #available(macOS 15.0, *) {
            return scene.defaultLaunchBehavior(coordinator.showMenuBarIcon ? .suppressed : .presented)
        } else {
            return scene
        }
    }

    private var menuBarInsertedBinding: Binding<Bool> {
        Binding(
            get: { coordinator.showMenuBarIcon },
            set: { coordinator.setShowMenuBarIcon($0) }
        )
    }

    private var menuBarSymbolName: String {
        let preferred = "clock.arrow.trianglehead.counterclockwise.rotate.90"
        if NSImage(systemSymbolName: preferred, accessibilityDescription: nil) != nil {
            return preferred
        }
        return "rectangle.and.text.magnifyingglass"
    }
}

private struct MenuBarLabel: View {
    let symbolName: String
    let appDelegate: AppDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: symbolName)
            .accessibilityLabel("OmniHistory")
            .onAppear {
                appDelegate.openSettings = { openWindow(id: OmniHistoryApp.settingsWindowID) }
            }
    }
}

private struct SettingsWindowHost: View {
    @ObservedObject var coordinator: SyncCoordinator
    let indexer: SpotlightIndexer
    let appDelegate: AppDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        SettingsView(coordinator: coordinator, indexer: indexer)
            .onAppear {
                appDelegate.openSettings = { openWindow(id: OmniHistoryApp.settingsWindowID) }
            }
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
        let _ = coordinator.appLanguage
        Text(statusHeaderText)

        if let errorMsg = coordinator.lastErrorMessage {
            Text("⚠ \(errorMsg)")
        }

        Divider()

        ForEach(SourceCategory.allCases) { category in
            Text(L10n.format(
                "menu.category.summary",
                fallback: "%@: %d",
                category.localizedTitle,
                coordinator.indexedCount(for: category)
            ))
        }

        Divider()

        Button(L10n.string("menu.action.refresh", fallback: "Refresh")) {
            coordinator.detectAll(refreshShellPath: true)
            Task { await coordinator.syncAll() }
        }
        .keyboardShortcut("r")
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
            return L10n.string("menu.status.syncing", fallback: "Syncing...")
        }
        if let lastSync = coordinator.lastSyncDate {
            let timeStr = Self.timeFormatter.string(from: lastSync)
            return L10n.format(
                "menu.status.indexed",
                fallback: "%d indexed · %@",
                coordinator.totalIndexedCount,
                timeStr
            )
        }
        return L10n.string("menu.status.ready", fallback: "Ready")
    }
}
