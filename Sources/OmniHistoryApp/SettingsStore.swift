import Combine
import Foundation
import OmniHistoryCore

/// Pure GUI presentation & settings store:
/// - Sole writer to `UserDefaults` (`PreferencesStore`).
/// - Strictly read-only consumer of `state.json` (`DaemonSnapshot`) produced by the background daemon/worker.
/// - Communicates with `--daemon` via lightweight Darwin Notify signals.
@MainActor
final class SettingsStore: ObservableObject {
    @Published private(set) var snapshot: DaemonSnapshot = DaemonSnapshot()
    @Published private(set) var daemonStatus: DaemonStatus = DaemonStatus(isRunning: false)
    @Published private(set) var daemonErrorMessage: String?
    @Published private(set) var preferredTerminalID: String?
    @Published private(set) var terminalOpenMode: TerminalOpenMode = .newTab
    @Published private(set) var appLanguage: AppLanguage = .system
    @Published private(set) var settingsRevision: Int = 0

    let indexer: SpotlightIndexer
    private let preferences: PreferencesStore
    private let providers: [any HistoryProvider]
    private let terminalLauncher: TerminalLauncher
    private var stateObserver: DarwinNotifyObserver?

    init(
        preferences: PreferencesStore = PreferencesStore(),
        indexer: SpotlightIndexer = SpotlightIndexer(),
        providers: [any HistoryProvider] = SourceRegistry.defaultProviders(),
        terminalLauncher: TerminalLauncher = .shared
    ) {
        self.preferences = preferences
        self.indexer = indexer
        self.providers = providers
        self.terminalLauncher = terminalLauncher
        self.preferredTerminalID = preferences.preferredTerminalID
        self.terminalOpenMode = preferences.terminalOpenMode
        self.appLanguage = preferences.appLanguage
        L10n.setLanguage(preferences.appLanguage)

        reloadFromDisk()

        self.stateObserver = DaemonController.observeNotification(
            DaemonNotification.stateChanged,
            queue: .main
        ) { [weak self] in
            Task { @MainActor [weak self] in
                self?.reloadFromDisk()
            }
        }
    }

    // MARK: - Derived Read-Only State (UserDefaults + state.json)

    var isSyncing: Bool {
        daemonStatus.isSyncing
    }

    var lastSyncDate: Date? {
        snapshot.lastSyncDate
    }

    var lastErrorMessage: String? {
        daemonErrorMessage ?? snapshot.lastErrorMessage
    }

    var terminals: [TerminalApp] {
        snapshot.terminals
    }

    var installedTerminals: [TerminalApp] {
        let installed = snapshot.terminals.filter(\.isInstalled)
        if !installed.isEmpty {
            return installed
        }
        return [terminalLauncher.resolvePreferredTerminal(preferredID: preferredTerminalID)]
    }

    var activeTerminal: TerminalApp {
        let installed = installedTerminals
        if let preferredTerminalID,
           let match = installed.first(where: { $0.id == preferredTerminalID }) {
            return match
        }
        return installed.first ?? terminalLauncher.resolvePreferredTerminal(preferredID: preferredTerminalID)
    }

    var activeLocale: Locale {
        if let code = appLanguage.foundationLocaleIdentifier {
            return Locale(identifier: code)
        }
        return .autoupdatingCurrent
    }

    var statuses: [SourceStatus] {
        _ = settingsRevision
        return snapshot.sources.map { source in
            let enabled = source.availability.canIndex && preferences.isSourceEnabled(source.id)
            return SourceStatus(
                id: source.id,
                displayName: source.displayName,
                category: source.category,
                availability: source.availability,
                bundledIconName: source.bundledIconName,
                isEnabled: enabled,
                indexedCount: source.indexedCount
            )
        }
    }

    var totalIndexedCount: Int {
        snapshot.sources.reduce(0) { $0 + $1.indexedCount }
    }

    func indexedCount(for category: SourceCategory) -> Int {
        snapshot.sources
            .filter { $0.category == category }
            .reduce(0) { $0 + $1.indexedCount }
    }

    func statuses(for category: SourceCategory) -> [SourceStatus] {
        statuses.filter { $0.category == category }
    }

    func status(forSource sourceID: String) -> SourceStatus? {
        statuses.first(where: { $0.id == sourceID })
    }

    func cachedEntries(forSource sourceID: String) -> [HistoryEntry] {
        snapshot.entriesBySource[sourceID] ?? []
    }

    func itemLimit(for category: SourceCategory) -> Int {
        _ = settingsRevision
        return preferences.itemLimit(for: category)
    }

    // MARK: - Snapshot & Daemon Polling

    func reloadFromDisk() {
        let stateURL = DaemonController.defaultStateFileURL()
        var snapshotReadError: String?
        if FileManager.default.fileExists(atPath: stateURL.path) {
            do {
                snapshot = try DaemonController.loadSnapshotThrowing(from: stateURL)
            } catch {
                NSLog("[OmniHistory] Failed to read state snapshot: %@", error.localizedDescription)
                snapshotReadError = L10n.string(
                    "settings.daemon.error.read_failed",
                    fallback: "Failed to read sync state."
                )
            }
        }
        daemonErrorMessage = DaemonController.currentSyncError().localizedMessage ?? snapshotReadError
        refreshDaemonStatus()
    }

    func refreshDaemonStatus() {
        daemonStatus = DaemonController.currentStatus(watchedPathCount: snapshot.watchPaths.count)
    }

    // MARK: - Daemon Actions

    func startDaemon() {
        DaemonController.ensureDaemonRunning()
        refreshDaemonStatus()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            self?.reloadFromDisk()
        }
    }

    func stopDaemon() {
        DaemonController.stopDaemon()
        refreshDaemonStatus()
    }

    func requestRefresh() {
        guard daemonStatus.isRunning else { return }
        DaemonController.requestSync(refreshShellPath: true)
        refreshDaemonStatus()
    }

    // MARK: - UserDefaults Writers (GUI Sole Writer)

    func setPreferredTerminal(id: String) {
        preferences.preferredTerminalID = id
        preferredTerminalID = id
    }

    func setTerminalOpenMode(_ mode: TerminalOpenMode) {
        preferences.terminalOpenMode = mode
        terminalOpenMode = mode
    }

    func setAppLanguage(_ language: AppLanguage) {
        preferences.appLanguage = language
        L10n.setLanguage(language)
        appLanguage = language
        if daemonStatus.isRunning {
            DaemonController.requestSync(refreshShellPath: false)
        }
    }

    func setItemLimit(_ limit: Int, for category: SourceCategory) {
        preferences.setItemLimit(limit, for: category)
        settingsRevision += 1
        if daemonStatus.isRunning {
            DaemonController.requestSync(refreshShellPath: false)
        }
    }

    func setSourceEnabled(_ sourceID: String, enabled: Bool) {
        guard let source = snapshot.sources.first(where: { $0.id == sourceID }),
              source.availability.canIndex else {
            return
        }
        preferences.setSourceEnabled(sourceID, enabled: enabled)
        settingsRevision += 1
        if daemonStatus.isRunning {
            DaemonController.requestSync(refreshShellPath: false)
        }
    }

    // MARK: - Entry Opening (Read-Only from state.json)

    @discardableResult
    func openEntry(uniqueIdentifier: String) -> EntryOpenResult? {
        if let entry = snapshot.entry(forID: uniqueIdentifier) {
            return openEntry(entry)
        }
        if let reloaded = DaemonController.loadSnapshot() {
            snapshot = reloaded
            if let entry = reloaded.entry(forID: uniqueIdentifier) {
                return openEntry(entry)
            }
        }
        NSLog("[OmniHistory] No cached history entry for Spotlight ID: %@", uniqueIdentifier)
        return nil
    }

    @discardableResult
    func openEntry(_ entry: HistoryEntry) -> EntryOpenResult? {
        let availability = snapshot.sources.first(where: { $0.id == entry.sourceID })?.availability
        guard let result = HistoryEntryOpener.open(
            entry: entry,
            providers: providers,
            availability: availability,
            preferences: preferences,
            indexer: indexer,
            terminalLauncher: terminalLauncher
        ) else {
            return nil
        }

        // Immediately reflect updated lastOpened in the visible GUI snapshot
        var updatedEntries = snapshot.entriesBySource
        if var list = updatedEntries[entry.sourceID],
           let idx = list.firstIndex(where: { $0.id == entry.id }) {
            list[idx] = result.refreshedEntry
            updatedEntries[entry.sourceID] = list
            snapshot = DaemonSnapshot(
                sources: snapshot.sources,
                terminals: snapshot.terminals,
                entriesBySource: updatedEntries,
                watchPaths: snapshot.watchPaths,
                lastSyncDate: snapshot.lastSyncDate,
                lastErrorMessage: snapshot.lastErrorMessage
            )
        }
        return result
    }
}
