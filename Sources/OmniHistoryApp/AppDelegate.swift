import AppKit
import CoreSpotlight
import Foundation
import OmniHistoryCore

@MainActor
enum AppRuntime {
    static let store = SettingsStore()
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var store: SettingsStore { AppRuntime.store }
    private let windowController = SettingsWindowController()
    private var launchedForExternalAction = false
    private var didPresentSettings = false
    private var pendingTouchTasks: [Task<Void, Never>] = []
    private var pendingLaunchPresentTask: Task<Void, Never>?
    private var externalExitTask: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        if isLaunchedAsLoginItem {
            DaemonController.ensureDaemonRunning()
            NSApp.terminate(nil)
            return
        }

        let isDefaultLaunch = (notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool) ?? true
        if launchedForExternalAction || !isDefaultLaunch {
            launchedForExternalAction = true
            scheduleExternalActionExit()
            return
        }

        // macOS Spotlight (aevt/optc) synthesizes a default launch first and suspends the
        // AppleEvent until activation. Activate invisibly (0 windows) and wait briefly so
        // willContinueUserActivityWithType / continueUserActivity arrives before creating UI.
        NSApp.activate(ignoringOtherApps: true)
        pendingLaunchPresentTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled, let self, !self.launchedForExternalAction else { return }
            self.presentSettings()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        didPresentSettings
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        pendingLaunchPresentTask?.cancel()
        pendingLaunchPresentTask = nil
        if launchedForExternalAction {
            externalExitTask?.cancel()
            externalExitTask = nil
            pendingTouchTasks.removeAll()
            launchedForExternalAction = false
        }

        presentSettings()
        return false
    }

    func application(_ application: NSApplication, willContinueUserActivityWithType userActivityType: String) -> Bool {
        if userActivityType == CSSearchableItemActionType {
            if !didPresentSettings {
                pendingLaunchPresentTask?.cancel()
                pendingLaunchPresentTask = nil
                launchedForExternalAction = true
            }
            return true
        }
        return false
    }

    func application(
        _ application: NSApplication,
        continue userActivity: NSUserActivity,
        restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void
    ) -> Bool {
        if userActivity.activityType == CSSearchableItemActionType,
           let identifier = userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String {
            if !didPresentSettings {
                pendingLaunchPresentTask?.cancel()
                pendingLaunchPresentTask = nil
                launchedForExternalAction = true
            }
            let result = store.openEntry(uniqueIdentifier: identifier)
            if let touchTask = result?.touchTask {
                pendingTouchTasks.append(touchTask)
            }
            if !didPresentSettings {
                scheduleExternalActionExit()
            }
            return result != nil
        }
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        var handled = false
        for url in urls {
            guard url.scheme?.lowercased() == "omnihistory",
                  url.host?.lowercased() == "open",
                  let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  let id = components.queryItems?.first(where: { $0.name == "id" })?.value else {
                continue
            }
            handled = true
            if let result = store.openEntry(uniqueIdentifier: id) {
                pendingTouchTasks.append(result.touchTask)
            }
        }
        if handled && !didPresentSettings {
            pendingLaunchPresentTask?.cancel()
            pendingLaunchPresentTask = nil
            launchedForExternalAction = true
            scheduleExternalActionExit()
        }
    }

    private func presentSettings() {
        pendingLaunchPresentTask?.cancel()
        pendingLaunchPresentTask = nil
        didPresentSettings = true
        installStandardMainMenu()
        store.startDaemon()
        store.reloadFromDisk()
        windowController.show()
    }

    private func scheduleExternalActionExit() {
        externalExitTask?.cancel()
        let tasks = pendingTouchTasks
        externalExitTask = Task { @MainActor [weak self] in
            if tasks.isEmpty {
                // Grace period when launch finishes before continueUserActivity/openURL delivers the item.
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            } else {
                // Each touch task enforces its own CoreSpotlight timeout (2s) inside SpotlightIndexer.touch.
                for task in tasks {
                    await task.value
                }
            }
            guard !Task.isCancelled, let self, self.launchedForExternalAction else { return }
            NSApp.terminate(nil)
        }
    }

    private var isLaunchedAsLoginItem: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else {
            return false
        }
        return event.eventID == AEEventID(kAEOpenApplication)
            && event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == DescType(keyAELaunchedAsLogInItem)
    }
}
