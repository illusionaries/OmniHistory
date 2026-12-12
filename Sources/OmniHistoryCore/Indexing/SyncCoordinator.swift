import Combine
import Foundation

@MainActor
public final class SyncCoordinator: ObservableObject {
    @Published public private(set) var statuses: [SourceStatus] = []
    @Published public private(set) var terminals: [TerminalApp] = []
    @Published public private(set) var preferredTerminalID: String?
    @Published public private(set) var terminalOpenMode: TerminalOpenMode = .newTab
    @Published public private(set) var appLanguage: AppLanguage = .system
    @Published public private(set) var lastSyncDate: Date?
    @Published public private(set) var isSyncing: Bool = false
    @Published public private(set) var lastErrorMessage: String?

    public var onStateChanged: (() -> Void)?

    private let providers: [any HistoryProvider]
    private let preferences: PreferencesStore
    private let indexer: any SearchIndexer
    private let terminalLauncher: TerminalLauncher
    private var availabilityByID: [String: SourceAvailability] = [:]
    private var indexedCountsByID: [String: Int] = [:]
    private var watcher: HistoryWatcher?

    public init(
        providers: [any HistoryProvider] = SourceRegistry.defaultProviders(),
        preferences: PreferencesStore = PreferencesStore(),
        indexer: any SearchIndexer = SpotlightIndexer(),
        terminalLauncher: TerminalLauncher = .shared
    ) {
        self.providers = providers
        self.preferences = preferences
        self.indexer = indexer
        self.terminalLauncher = terminalLauncher
        self.preferredTerminalID = preferences.preferredTerminalID
        self.terminalOpenMode = preferences.terminalOpenMode
        self.appLanguage = preferences.appLanguage
        L10n.setLanguage(preferences.appLanguage)

        self.watcher = HistoryWatcher { [weak self] in
            Task { @MainActor [weak self] in
                await self?.syncAll()
            }
        }
    }

    public var totalIndexedCount: Int {
        statuses.filter { $0.availability.canIndex && $0.isEnabled }
            .reduce(0) { $0 + $1.indexedCount }
    }

    public func indexedCount(for category: SourceCategory) -> Int {
        statuses
            .filter { $0.category == category && $0.availability.canIndex && $0.isEnabled }
            .reduce(0) { $0 + $1.indexedCount }
    }

    public func statuses(for category: SourceCategory) -> [SourceStatus] {
        statuses.filter { $0.category == category }
    }

    public func itemLimit(for category: SourceCategory) -> Int {
        preferences.itemLimit(for: category)
    }

    public func setItemLimit(_ limit: Int, for category: SourceCategory) {
        preferences.setItemLimit(limit, for: category)
        notifyChanged()
        Task {
            await syncAll()
        }
    }

    public var activeTerminal: TerminalApp {
        terminalLauncher.resolvePreferredTerminal(preferredID: preferredTerminalID)
    }

    public func setPreferredTerminal(id: String) {
        preferences.preferredTerminalID = id
        preferredTerminalID = id
        notifyChanged()
    }

    public func setTerminalOpenMode(_ mode: TerminalOpenMode) {
        preferences.terminalOpenMode = mode
        terminalOpenMode = mode
        notifyChanged()
    }

    public var activeLocale: Locale {
        if let code = appLanguage.foundationLocaleIdentifier {
            return Locale(identifier: code)
        }
        return .autoupdatingCurrent
    }

    public func setAppLanguage(_ language: AppLanguage) {
        preferences.appLanguage = language
        L10n.setLanguage(language)
        appLanguage = language
        notifyChanged()
    }

    public func cachedEntries(forSource sourceID: String) -> [HistoryEntry] {
        preferences.cachedEntries(forSource: sourceID)
    }

    public func status(forSource sourceID: String) -> SourceStatus? {
        statuses.first(where: { $0.id == sourceID })
    }

    public func start() {
        detectAll(refreshShellPath: true)
        Task {
            await syncAll()
        }
    }

    public func stop() {
        watcher?.stop()
    }

    public func detectAll(refreshShellPath: Bool = true) {
        if refreshShellPath {
            ShellPathResolver.shared.refresh()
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
        refreshWatcherPaths()
        notifyChanged()
    }

    public func setSourceEnabled(_ sourceID: String, enabled: Bool) {
        guard let provider = providers.first(where: { $0.id == sourceID }) else { return }
        guard availabilityByID[sourceID]?.canIndex == true else { return }

        preferences.setSourceEnabled(sourceID, enabled: enabled)
        refreshStatuses()
        refreshWatcherPaths()
        notifyChanged()

        Task {
            await syncProvider(provider)
        }
    }

    public func syncAll() async {
        guard !isSyncing else { return }
        isSyncing = true
        lastErrorMessage = nil
        notifyChanged()

        for provider in providers {
            await syncProviderInternal(provider)
        }

        lastSyncDate = Date()
        isSyncing = false
        refreshStatuses()
        refreshWatcherPaths()
        notifyChanged()
    }

    private func syncProvider(_ provider: any HistoryProvider) async {
        isSyncing = true
        lastErrorMessage = nil
        notifyChanged()

        await syncProviderInternal(provider)

        lastSyncDate = Date()
        isSyncing = false
        refreshStatuses()
        notifyChanged()
    }

    private func syncProviderInternal(_ provider: any HistoryProvider) async {
        let availability = availabilityByID[provider.id] ?? provider.detectAvailability()
        availabilityByID[provider.id] = availability
        let isEnabled = availability.canIndex && preferences.isSourceEnabled(provider.id)

        guard isEnabled else {
            indexedCountsByID[provider.id] = 0
            preferences.removeEntries(forSource: provider.id)
            do {
                try await indexer.clear(sourceID: provider.id)
            } catch {
                NSLog("[OmniHistory] Failed to clear Spotlight items for %@: %@", provider.id, error.localizedDescription)
            }
            return
        }

        let limit = preferences.itemLimit(for: provider.category)
        let previousIDs = preferences.cachedEntryIDs(forSource: provider.id)
        let entries = await Task.detached(priority: .utility) {
            provider.fetchRecentEntries(limit: limit)
        }.value

        let newIDs = Set(entries.map(\.id))
        let staleIDs = Array(previousIDs.subtracting(newIDs))

        preferences.saveEntries(entries, forSource: provider.id)
        let indexContext = IndexContext(
            sourceID: provider.id,
            appURL: availability.appURL,
            bundledIconName: provider.bundledIconName,
            isMissingBinary: availability.isMissingBinary
        )
        do {
            try await indexer.index(entries: entries, staleIDs: staleIDs, context: indexContext)
            indexedCountsByID[provider.id] = entries.count
            NSLog("[OmniHistory] Indexed %d items for %@ (removed %d stale, missingBinary=%@)", entries.count, provider.displayName, staleIDs.count, availability.isMissingBinary ? "true" : "false")
        } catch {
            lastErrorMessage = "\(provider.displayName): \(error.localizedDescription)"
            NSLog("[OmniHistory] Failed to index %@: %@", provider.displayName, error.localizedDescription)
        }
    }

    @discardableResult
    public func openEntry(uniqueIdentifier: String) -> Bool {
        guard let entry = preferences.entry(forID: uniqueIdentifier) else {
            NSLog("[OmniHistory] No cached history entry for Spotlight ID: %@", uniqueIdentifier)
            return false
        }
        return openEntry(entry)
    }

    @discardableResult
    public func openEntry(_ entry: HistoryEntry) -> Bool {
        guard let provider = providers.first(where: { $0.id == entry.sourceID }) else {
            NSLog("[OmniHistory] Unknown history provider: %@", entry.sourceID)
            return false
        }
        let availability = availabilityByID[entry.sourceID] ?? provider.detectAvailability()
        availabilityByID[entry.sourceID] = availability

        let context = OpenContext(
            availability: availability,
            preferredTerminalID: preferredTerminalID,
            terminalOpenMode: terminalOpenMode,
            terminalLauncher: terminalLauncher
        )

        do {
            try provider.open(entry: entry, context: context)
            NSLog("[OmniHistory] Opened '%@' via %@", entry.title, provider.displayName)

            let refreshed = entry.withLastOpened(Date())
            preferences.updateEntry(refreshed)
            let indexContext = IndexContext(
                sourceID: provider.id,
                appURL: availability.appURL,
                bundledIconName: provider.bundledIconName,
                isMissingBinary: availability.isMissingBinary
            )
            Task {
                try? await self.indexer.touch(entry: refreshed, context: indexContext)
            }
            return true
        } catch {
            NSLog("[OmniHistory] Failed to open '%@' via %@: %@", entry.title, provider.displayName, error.localizedDescription)
            return false
        }
    }

    private func refreshStatuses() {
        statuses = providers.map { provider in
            let availability = availabilityByID[provider.id] ?? .unavailable
            let enabled = availability.canIndex && preferences.isSourceEnabled(provider.id)
            let count = enabled ? (indexedCountsByID[provider.id] ?? 0) : 0
            return SourceStatus(
                id: provider.id,
                displayName: provider.displayName,
                category: provider.category,
                availability: availability,
                bundledIconName: provider.bundledIconName,
                isEnabled: enabled,
                indexedCount: count,
                isSecondaryWhenMissing: provider.isSecondaryWhenMissing
            )
        }
    }

    private func refreshWatcherPaths() {
        var paths: [String] = []
        for provider in providers {
            let availability = availabilityByID[provider.id] ?? .unavailable
            guard availability.canIndex, preferences.isSourceEnabled(provider.id) else {
                continue
            }
            paths.append(contentsOf: provider.watchPaths())
        }
        watcher?.updateWatchedPaths(paths)
    }

    private func notifyChanged() {
        onStateChanged?()
    }
}
