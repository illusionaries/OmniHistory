import AppKit
import CoreSpotlight
import Foundation
import OmniHistoryCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let indexer = SpotlightIndexer()
    lazy var coordinator = SyncCoordinator(indexer: indexer)

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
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
}
