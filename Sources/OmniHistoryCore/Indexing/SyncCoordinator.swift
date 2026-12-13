import Foundation

@MainActor
public final class SyncCoordinator {
    public private(set) var statuses: [SourceStatus] = []
    public private(set) var terminals: [TerminalApp] = []
    public private(set) var preferredTerminalID: String?
    public private(set) var terminalOpenMode: TerminalOpenMode = .newTab
    public private(set) var appLanguage: AppLanguage = .system
    public private(set) var lastSyncDate: Date?
    public private(set) var isSyncing: Bool = false
    public private(set) var lastErrorMessage: String?

    private let providers: [any HistoryProvider]
    private let preferences: PreferencesStore
    private let indexer: any SearchIndexer
    private let terminalLauncher: TerminalLauncher
    private var availabilityByID: [String: SourceAvailability] = [:]
    private var entriesBySource: [String: [HistoryEntry]] = [:]
    private let fetchQueue = DispatchQueue(label: "blog.illusion.omnihistory.fetch", qos: .utility)

    public init(
        providers: [any HistoryProvider] = SourceRegistry.defaultProviders(),
        preferences: PreferencesStore = PreferencesStore(),
        indexer: any SearchIndexer = SpotlightIndexer(),
        terminalLauncher: TerminalLauncher = .shared,
        previousEntriesBySource: [String: [HistoryEntry]] = [:]
    ) {
        self.providers = providers
        self.preferences = preferences
        self.indexer = indexer
        self.terminalLauncher = terminalLauncher
        self.preferredTerminalID = preferences.preferredTerminalID
        self.terminalOpenMode = preferences.terminalOpenMode
        self.appLanguage = preferences.appLanguage
        self.entriesBySource = previousEntriesBySource
        L10n.setLanguage(preferences.appLanguage)
    }

    public var totalIndexedCount: Int {
        statuses.filter { $0.availability.canIndex && $0.isEnabled }
            .reduce(0) { $0 + $1.indexedCount }
    }

    public func cachedEntries(forSource sourceID: String) -> [HistoryEntry] {
        entriesBySource[sourceID] ?? []
    }

    public func setTerminalOpenMode(_ mode: TerminalOpenMode) {
        preferences.terminalOpenMode = mode
        terminalOpenMode = mode
    }

    public func setAppLanguage(_ language: AppLanguage) {
        preferences.appLanguage = language
        L10n.setLanguage(language)
        appLanguage = language
    }

    public func setSourceEnabled(_ sourceID: String, enabled: Bool) {
        guard let provider = providers.first(where: { $0.id == sourceID }) else { return }
        guard availabilityByID[sourceID]?.canIndex == true else { return }

        preferences.setSourceEnabled(sourceID, enabled: enabled)
        refreshStatuses()

        Task {
            await syncProvider(provider)
        }
    }

    public func detectAll(refreshShellPath: Bool = true) {
        if refreshShellPath {
            ShellPathResolver.shared.refresh(force: true)
        }
        terminals = terminalLauncher.detectTerminals()
        if preferredTerminalID == nil || terminals.first(where: { $0.id == preferredTerminalID && $0.isInstalled }) == nil {
            let resolved = terminalLauncher.resolvePreferredTerminal(preferredID: preferredTerminalID)
            preferredTerminalID = resolved.id
        }

        for provider in providers {
            availabilityByID[provider.id] = provider.detectAvailability()
        }
        refreshStatuses()
    }

    public func syncAll() async {
        guard !isSyncing else { return }
        isSyncing = true
        lastErrorMessage = nil

        for provider in providers {
            await syncProviderInternal(provider)
        }

        lastSyncDate = Date()
        isSyncing = false
        refreshStatuses()
        await indexer.clearIconCache()
    }

    public func makeSnapshot() -> DaemonSnapshot {
        let sourceSnapshots = providers.map { provider -> SourceSnapshot in
            let availability = availabilityByID[provider.id] ?? .unavailable
            let count = entriesBySource[provider.id]?.count ?? 0
            return SourceSnapshot(
                id: provider.id,
                displayName: provider.displayName,
                category: provider.category,
                availability: availability,
                bundledIconName: provider.bundledIconName,
                indexedCount: count
            )
        }

        let watchPaths = Array(Set(currentWatchPaths())).sorted()
        return DaemonSnapshot(
            sources: sourceSnapshots,
            terminals: terminals,
            entriesBySource: entriesBySource,
            watchPaths: watchPaths,
            lastSyncDate: lastSyncDate,
            lastErrorMessage: lastErrorMessage
        )
    }

    public func currentWatchPaths() -> [String] {
        var paths: [String] = []
        for provider in providers {
            let availability = availabilityByID[provider.id] ?? .unavailable
            guard availability.canIndex, preferences.isSourceEnabled(provider.id) else {
                continue
            }
            paths.append(contentsOf: provider.watchPaths())
        }
        return paths
    }

    @discardableResult
    public func openEntry(uniqueIdentifier: String) -> Bool {
        for entries in entriesBySource.values {
            if let entry = entries.first(where: { $0.id == uniqueIdentifier }) {
                return openEntry(entry)
            }
        }
        NSLog("[OmniHistory] No cached history entry for Spotlight ID: %@", uniqueIdentifier)
        return false
    }

    @discardableResult
    public func openEntry(_ entry: HistoryEntry) -> Bool {
        guard let result = HistoryEntryOpener.open(
            entry: entry,
            providers: providers,
            availability: availabilityByID[entry.sourceID],
            preferences: preferences,
            indexer: indexer,
            terminalLauncher: terminalLauncher
        ) else {
            return false
        }
        if var list = entriesBySource[entry.sourceID],
           let idx = list.firstIndex(where: { $0.id == entry.id }) {
            list[idx] = result.refreshedEntry
            entriesBySource[entry.sourceID] = list
        }
        return true
    }

    private func syncProvider(_ provider: any HistoryProvider) async {
        isSyncing = true
        lastErrorMessage = nil

        await syncProviderInternal(provider)

        lastSyncDate = Date()
        isSyncing = false
        refreshStatuses()
        await indexer.clearIconCache()
    }

    private func syncProviderInternal(_ provider: any HistoryProvider) async {
        let availability = availabilityByID[provider.id] ?? provider.detectAvailability()
        availabilityByID[provider.id] = availability
        let isEnabled = availability.canIndex && preferences.isSourceEnabled(provider.id)

        guard isEnabled else {
            do {
                try await indexer.clear(sourceID: provider.id)
                entriesBySource[provider.id] = nil
            } catch {
                lastErrorMessage = "\(provider.displayName): \(error.localizedDescription)"
                NSLog("[OmniHistory] Failed to clear Spotlight items for %@: %@", provider.id, error.localizedDescription)
            }
            return
        }

        let limit = preferences.itemLimit(for: provider.category)
        let previousIDs = Set((entriesBySource[provider.id] ?? []).map(\.id))
        let queue = fetchQueue
        let entries = await withCheckedContinuation { (continuation: CheckedContinuation<[HistoryEntry], Never>) in
            queue.async {
                let fetched = autoreleasepool {
                    provider.fetchRecentEntries(limit: limit)
                }
                continuation.resume(returning: fetched)
            }
        }

        let newIDs = Set(entries.map(\.id))
        let staleIDs = Array(previousIDs.subtracting(newIDs))

        let indexContext = IndexContext(
            sourceID: provider.id,
            appURL: availability.appURL,
            bundledIconName: provider.bundledIconName,
            isMissingBinary: availability.isMissingBinary
        )
        do {
            try await indexer.index(entries: entries, staleIDs: staleIDs, context: indexContext)
            entriesBySource[provider.id] = entries
            NSLog("[OmniHistory] Indexed %d items for %@ (removed %d stale, missingBinary=%@)", entries.count, provider.displayName, staleIDs.count, availability.isMissingBinary ? "true" : "false")
        } catch {
            lastErrorMessage = "\(provider.displayName): \(error.localizedDescription)"
            NSLog("[OmniHistory] Failed to index %@: %@", provider.displayName, error.localizedDescription)
        }
    }

    private func refreshStatuses() {
        statuses = providers.map { provider in
            let availability = availabilityByID[provider.id] ?? .unavailable
            let enabled = availability.canIndex && preferences.isSourceEnabled(provider.id)
            let count = entriesBySource[provider.id]?.count ?? 0
            return SourceStatus(
                id: provider.id,
                displayName: provider.displayName,
                category: provider.category,
                availability: availability,
                bundledIconName: provider.bundledIconName,
                isEnabled: enabled,
                indexedCount: count
            )
        }
    }
}
