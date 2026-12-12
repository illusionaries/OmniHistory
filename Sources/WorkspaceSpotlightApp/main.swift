import AppKit
import CoreSpotlight
import Foundation
import WorkspaceSpotlightCore

// Optional CLI diagnostic mode: `WorkspaceSpotlight --dump`
if CommandLine.arguments.contains("--dump") {
    let providers = EditorRegistry.defaultProviders()
    let maxItems = 15
    for provider in providers {
        let installation = provider.detectInstallation()
        let statusStr = installation.isInstalled
            ? "INSTALLED (\(installation.appURL?.path ?? "?"))"
            : "not installed"
        print("[\(provider.id)] \(provider.displayName): \(statusStr)")
        if installation.isInstalled {
            let entries = provider.fetchRecentWorkspaces(limit: maxItems)
            print("  Recent workspaces (\(entries.count)):")
            for entry in entries.prefix(10) {
                print("    - \(entry.title) | \(entry.subtitle) [\(entry.kind.rawValue)]")
            }
        }
    }
    exit(0)
}

// Optional CLI CoreSpotlight query verification: `WorkspaceSpotlight --query <keyword>`
if let idx = CommandLine.arguments.firstIndex(of: "--query") {
    let term = (idx + 1 < CommandLine.arguments.count) ? CommandLine.arguments[idx + 1] : "*"
    let escaped = term.replacingOccurrences(of: "\"", with: "\\\"")
    let queryString = term == "*"
        ? "title == \"*\""
        : "(title == \"*\(escaped)*\"cd || keywords == \"*\(escaped)*\"cd || contentDescription == \"*\(escaped)*\"cd)"

    let context = CSSearchQueryContext()
    context.fetchAttributes = ["title", "contentDescription", "domainIdentifier"]
    let query = CSSearchQuery(queryString: queryString, queryContext: context)
    let semaphore = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var found: [CSSearchableItem] = []

    query.foundItemsHandler = { items in
        found.append(contentsOf: items)
    }
    query.completionHandler = { error in
        if let error {
            fputs("CSSearchQuery error: \(error.localizedDescription)\n", stderr)
        }
        semaphore.signal()
    }
    query.start()
    _ = semaphore.wait(timeout: .now() + 5)

    print("CoreSpotlight matches for '\(term)': \(found.count)")
    for item in found.prefix(20) {
        let title = item.attributeSet.title ?? "(no title)"
        let desc = item.attributeSet.contentDescription ?? ""
        print("  - \(title) | \(desc)")
    }
    exit(0)
}

@MainActor
func runApp() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}

runApp()
