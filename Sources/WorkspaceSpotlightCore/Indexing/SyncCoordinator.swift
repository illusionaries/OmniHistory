import Foundation

@MainActor
public final class SyncCoordinator {
    public private(set) var statuses: [EditorStatus] = []
    public private(set) var lastSyncDate: Date?
    public private(set) var isSyncing: Bool = false
    public private(set) var lastErrorMessage: String?

    public var onStateChanged: (() -> Void)?

    private let providers: [any EditorProvider]
    private let preferences: PreferencesStore
    private let indexer: any SearchIndexer
    private var installationsByID: [String: EditorInstallation] = [:]
    private var indexedCountsByID: [String: Int] = [:]
    private var watcher: WorkspaceWatcher?

    public init(
        providers: [any EditorProvider] = EditorRegistry.defaultProviders(),
        preferences: PreferencesStore = PreferencesStore(),
        indexer: any SearchIndexer = SpotlightIndexer()
    ) {
        self.providers = providers
        self.preferences = preferences
        self.indexer = indexer

        self.watcher = WorkspaceWatcher { [weak self] in
            Task { @MainActor [weak self] in
                await self?.syncAll()
            }
        }
    }

    public var totalIndexedCount: Int {
        statuses.filter { $0.installation.isInstalled && $0.isEnabled }
            .reduce(0) { $0 + $1.indexedCount }
    }

    public func start() {
        detectEditors()
        Task {
            await syncAll()
        }
    }

    public func stop() {
        watcher?.stop()
    }

    public func detectEditors() {
        for provider in providers {
            installationsByID[provider.id] = provider.detectInstallation()
        }
        refreshStatuses()
        refreshWatcherPaths()
        onStateChanged?()
    }

    public func setEditorEnabled(_ editorID: String, enabled: Bool) {
        guard let provider = providers.first(where: { $0.id == editorID }) else { return }
        guard installationsByID[editorID]?.isInstalled == true else { return }

        preferences.setEditorEnabled(editorID, enabled: enabled)
        refreshStatuses()
        refreshWatcherPaths()
        onStateChanged?()

        Task {
            await syncProvider(provider)
        }
    }

    public func syncAll() async {
        guard !isSyncing else { return }
        isSyncing = true
        lastErrorMessage = nil
        onStateChanged?()

        for provider in providers {
            await syncProviderInternal(provider)
        }

        lastSyncDate = Date()
        isSyncing = false
        refreshStatuses()
        refreshWatcherPaths()
        onStateChanged?()
    }

    public func syncProvider(id editorID: String) async {
        guard let provider = providers.first(where: { $0.id == editorID }) else { return }
        await syncProvider(provider)
    }

    private func syncProvider(_ provider: any EditorProvider) async {
        isSyncing = true
        lastErrorMessage = nil
        onStateChanged?()

        await syncProviderInternal(provider)

        lastSyncDate = Date()
        isSyncing = false
        refreshStatuses()
        onStateChanged?()
    }

    private func syncProviderInternal(_ provider: any EditorProvider) async {
        let installation = installationsByID[provider.id] ?? provider.detectInstallation()
        installationsByID[provider.id] = installation
        let isEnabled = installation.isInstalled && preferences.isEditorEnabled(provider.id)

        guard isEnabled else {
            indexedCountsByID[provider.id] = 0
            preferences.removeEntries(forEditor: provider.id)
            do {
                try await indexer.clear(editorID: provider.id)
            } catch {
                NSLog("[WorkspaceSpotlight] Failed to clear Spotlight items for %@: %@", provider.id, error.localizedDescription)
            }
            return
        }

        let limit = preferences.maxItemsPerEditor
        let previousIDs = preferences.cachedEntryIDs(forEditor: provider.id)
        let entries = await Task.detached(priority: .utility) {
            provider.fetchRecentWorkspaces(limit: limit)
        }.value

        let newIDs = Set(entries.map(\.id))
        let staleIDs = Array(previousIDs.subtracting(newIDs))

        preferences.saveEntries(entries, forEditor: provider.id)
        do {
            try await indexer.index(
                entries: entries,
                staleIDs: staleIDs,
                forEditor: provider.id,
                appURL: installation.appURL
            )
            indexedCountsByID[provider.id] = entries.count
            NSLog("[WorkspaceSpotlight] Indexed %d workspaces for %@ (removed %d stale)", entries.count, provider.displayName, staleIDs.count)
        } catch {
            lastErrorMessage = "\(provider.displayName): \(error.localizedDescription)"
            NSLog("[WorkspaceSpotlight] Failed to index %@: %@", provider.displayName, error.localizedDescription)
        }
    }

    @discardableResult
    public func openWorkspace(uniqueIdentifier: String) -> Bool {
        guard let entry = preferences.entry(forID: uniqueIdentifier) else {
            NSLog("[WorkspaceSpotlight] No cached workspace found for Spotlight ID: %@", uniqueIdentifier)
            return false
        }
        return openWorkspace(entry: entry)
    }

    @discardableResult
    public func openWorkspace(entry: WorkspaceEntry) -> Bool {
        guard let provider = providers.first(where: { $0.id == entry.editorID }) else {
            NSLog("[WorkspaceSpotlight] Unknown editor provider: %@", entry.editorID)
            return false
        }
        let installation = installationsByID[entry.editorID] ?? provider.detectInstallation()
        installationsByID[entry.editorID] = installation

        do {
            try provider.open(workspace: entry, installation: installation)
            NSLog("[WorkspaceSpotlight] Opened '%@' in %@", entry.title, provider.displayName)

            // Immediately refresh lastUsedDate + rankingHint in-place so Spotlight
            // reinforces this workspace as a Top Hit without resetting its engagement history.
            let refreshed = entry.withLastOpened(Date())
            preferences.updateEntry(refreshed)
            let appURL = installation.appURL
            Task {
                try? await self.indexer.touch(entry: refreshed, appURL: appURL)
            }
            return true
        } catch {
            NSLog("[WorkspaceSpotlight] Failed to open '%@' in %@: %@", entry.title, provider.displayName, error.localizedDescription)
            return false
        }
    }

    public func cachedEntries(forEditor editorID: String) -> [WorkspaceEntry] {
        preferences.allCachedEntries()
            .filter { $0.editorID == editorID }
            .sorted { ($0.lastOpened ?? .distantPast) > ($1.lastOpened ?? .distantPast) }
    }

    private func refreshStatuses() {
        statuses = providers.map { provider in
            let installation = installationsByID[provider.id] ?? .notInstalled
            let enabled = installation.isInstalled && preferences.isEditorEnabled(provider.id)
            let count = enabled ? (indexedCountsByID[provider.id] ?? 0) : 0
            return EditorStatus(
                id: provider.id,
                displayName: provider.displayName,
                installation: installation,
                isEnabled: enabled,
                indexedCount: count,
                isSecondaryWhenMissing: provider.isSecondaryWhenMissing
            )
        }
    }

    private func refreshWatcherPaths() {
        var paths: [String] = []
        for provider in providers {
            let installation = installationsByID[provider.id] ?? .notInstalled
            guard installation.isInstalled, preferences.isEditorEnabled(provider.id) else {
                continue
            }
            paths.append(contentsOf: provider.watchPaths())
        }
        watcher?.updateWatchedPaths(paths)
    }
}
