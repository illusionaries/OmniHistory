import AppKit
import CoreSpotlight
import Foundation
import OmniHistoryCore

@MainActor
enum AppRuntime {
    static let indexer = SpotlightIndexer()
    static let coordinator = SyncCoordinator(indexer: indexer)
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var openSettings: (@MainActor () -> Void)?

    private var coordinator: SyncCoordinator { AppRuntime.coordinator }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if !coordinator.showMenuBarIcon {
            NSApp.activate(ignoringOtherApps: true)
        }
        coordinator.start()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        if let openSettings {
            openSettings()
            return false
        }
        return true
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
}
