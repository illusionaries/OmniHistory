import AppKit
import CoreSpotlight
import Foundation
import OmniHistoryCore
import ServiceManagement
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let indexer = SpotlightIndexer()
    private lazy var coordinator = SyncCoordinator(indexer: indexer)
    private var statusBarController: StatusBarController?
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusBarController = StatusBarController(
            coordinator: coordinator,
            openSettings: { [weak self] in self?.showSettingsWindow() }
        )

        coordinator.onStateChanged = { [weak self] in
            self?.statusBarController?.rebuildMenu()
        }

        coordinator.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator.stop()
    }

    func application(
        _ application: NSApplication,
        continue userActivity: NSUserActivity,
        restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void
    ) -> Bool {
        if userActivity.activityType == CSSearchableItemActionType,
           let identifier = userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String {
            return coordinator.openEntry(uniqueIdentifier: identifier)
        }
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            guard url.scheme?.lowercased() == "omnihistory",
                  url.host?.lowercased() == "open",
                  let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  let id = components.queryItems?.first(where: { $0.name == "id" })?.value else {
                continue
            }
            _ = coordinator.openEntry(uniqueIdentifier: id)
        }
    }

    // MARK: - Native Settings Window

    func showSettingsWindow() {
        if let existing = settingsWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let rootView = SettingsView(
            coordinator: coordinator,
            indexer: indexer,
            launchAtLogin: Binding(
                get: { [weak self] in self?.isLaunchAtLoginEnabled() ?? false },
                set: { [weak self] enabled in self?.setLaunchAtLogin(enabled: enabled) }
            )
        )

        let hostingController = NSHostingController(rootView: rootView)
        hostingController.sizingOptions = []

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 500),
            styleMask: NSWindow.StyleMask([.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]),
            backing: .buffered,
            defer: false
        )
        window.contentViewController = hostingController
        // Re-apply explicit content size AFTER assigning contentViewController,
        // because NSWindow.contentViewController resets the frame to fittingSize (which is 1x1 when sizingOptions is []).
        window.setContentSize(NSSize(width: 720, height: 500))
        window.minSize = NSSize(width: 640, height: 440)
        window.title = L10n.string("settings.window.title", fallback: "OmniHistory Settings")
        window.toolbarStyle = .unified
        window.center()
        window.isReleasedWhenClosed = false
        self.settingsWindow = window

        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Launch at Login (SMAppService)

    private func isLaunchAtLoginEnabled() -> Bool {
        SMAppService.mainApp.status == .enabled
    }

    private func setLaunchAtLogin(enabled: Bool) {
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                }
            }
        } catch {
            NSLog("[OmniHistory] Failed to update Launch at Login: %@", error.localizedDescription)
        }
    }
}
