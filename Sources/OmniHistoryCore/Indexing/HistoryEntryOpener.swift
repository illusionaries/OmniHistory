import Foundation

public struct EntryOpenResult: Sendable {
    public let refreshedEntry: HistoryEntry
    public let touchTask: Task<Void, Never>

    public init(refreshedEntry: HistoryEntry, touchTask: Task<Void, Never>) {
        self.refreshedEntry = refreshedEntry
        self.touchTask = touchTask
    }
}

@MainActor
public enum HistoryEntryOpener {
    public static func open(
        entry: HistoryEntry,
        providers: [any HistoryProvider],
        availability: SourceAvailability?,
        preferences: PreferencesStore,
        indexer: any SearchIndexer,
        terminalLauncher: TerminalLauncher = .shared
    ) -> EntryOpenResult? {
        guard let provider = providers.first(where: { $0.id == entry.sourceID }) else {
            NSLog("[OmniHistory] Unknown history provider: %@", entry.sourceID)
            return nil
        }
        let resolvedAvailability = availability ?? provider.detectAvailability()
        let context = OpenContext(
            availability: resolvedAvailability,
            preferredTerminalID: preferences.preferredTerminalID,
            terminalOpenMode: preferences.terminalOpenMode,
            terminalLauncher: terminalLauncher
        )

        do {
            try provider.open(entry: entry, context: context)
            NSLog("[OmniHistory] Opened '%@' via %@", entry.title, provider.displayName)

            let refreshed = entry.withLastOpened(Date())
            let indexContext = IndexContext(
                sourceID: provider.id,
                appURL: resolvedAvailability.appURL,
                bundledIconName: provider.bundledIconName,
                isMissingBinary: resolvedAvailability.isMissingBinary
            )
            let touchTask = Task<Void, Never> {
                _ = try? await indexer.touch(entry: refreshed, context: indexContext)
            }
            return EntryOpenResult(refreshedEntry: refreshed, touchTask: touchTask)
        } catch {
            NSLog("[OmniHistory] Failed to open '%@' via %@: %@", entry.title, provider.displayName, error.localizedDescription)
            return nil
        }
    }
}
