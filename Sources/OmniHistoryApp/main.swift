import AppKit
import CoreSpotlight
import Foundation
import OmniHistoryCore

if CommandLine.arguments.contains("--daemon") {
    runBackgroundDaemon()
}

if CommandLine.arguments.contains("--sync-once") {
    runSyncOnce(refreshShellPath: CommandLine.arguments.contains("--refresh-shell-path"))
}

if CommandLine.arguments.contains("--dump") {
    ShellPathResolver.shared.refresh()
    let providers = SourceRegistry.defaultProviders()
    for category in SourceCategory.allCases {
        print("================ \(category.rawValue.uppercased()) ================")
        for provider in providers where provider.category == category {
            let avail = provider.detectAvailability()
            let statusDesc: String
            switch avail.state {
            case .available:
                let loc = avail.appURL?.path ?? avail.cliExecutablePath ?? "available"
                statusDesc = "AVAILABLE (\(loc))"
            case .historyOnlyMissingBinary:
                statusDesc = "HISTORY ONLY (APP/CLI MISSING)"
            case .unsupportedLimitation:
                let reason = avail.limitationReasonKey.map { L10n.string($0) } ?? "current limitation"
                statusDesc = "DISABLED (\(reason))"
            case .unavailable:
                statusDesc = "not installed"
            }
            print("[\(provider.id)] \(provider.displayName): \(statusDesc)")
            if avail.canIndex {
                let entries = provider.fetchRecentEntries(limit: 10)
                print("  Recent items (\(entries.count)):")
                for entry in entries.prefix(5) {
                    print("    - \(entry.title) | \(entry.subtitle) [\(entry.kind.rawValue)]")
                }
            }
        }
    }
    print("================ TERMINALS ================")
    for term in TerminalLauncher.shared.detectTerminals() {
        print("[\(term.id)] \(term.displayName): \(term.isInstalled ? (term.appURL?.path ?? "installed") : "not installed")")
    }
    exit(0)
}

if let idx = CommandLine.arguments.firstIndex(of: "--query") {
    let term = (idx + 1 < CommandLine.arguments.count) ? CommandLine.arguments[idx + 1] : "*"
    let escaped = term.replacingOccurrences(of: "\"", with: "\\\"")
    let queryString = term == "*"
        ? "title == \"*\""
        : "(title == \"*\(escaped)*\"cd || contentDescription == \"*\(escaped)*\"cd)"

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
    for item in found.prefix(25) {
        let title = item.attributeSet.title ?? "(no title)"
        let desc = item.attributeSet.contentDescription ?? ""
        print("  - \(title) | \(desc)")
    }
    exit(0)
}

runGUIApp()
