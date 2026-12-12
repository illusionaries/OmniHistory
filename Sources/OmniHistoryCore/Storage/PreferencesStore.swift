import Foundation

public final class PreferencesStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let cacheURL: URL
    private let lock = NSLock()
    private var cachedEntriesByID: [String: HistoryEntry] = [:]
    private var orderedEntryIDsBySource: [String: [String]] = [:]

    private static let enabledKeyPrefix = "source.enabled."
    private static let categoryLimitKeyPrefix = "indexing.limit."
    private static let preferredTerminalKey = "terminal.preferredID"
    private static let terminalOpenModeKey = "terminal.openMode"
    private static let appLanguageKey = "app.language"
    private static let showMenuBarIconKey = "app.showMenuBarIcon"

    public init(
        defaults: UserDefaults = .standard,
        cacheDirectoryURL: URL? = nil
    ) {
        self.defaults = defaults
        let appSupportDir: URL
        if let cacheDirectoryURL {
            appSupportDir = cacheDirectoryURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            appSupportDir = base.appendingPathComponent("OmniHistory", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: appSupportDir, withIntermediateDirectories: true)
        self.cacheURL = appSupportDir.appendingPathComponent("indexed-history.json")
        loadCacheFromDisk()
    }

    public var preferredTerminalID: String? {
        get { defaults.string(forKey: Self.preferredTerminalKey) }
        set {
            if let newValue {
                defaults.set(newValue, forKey: Self.preferredTerminalKey)
            } else {
                defaults.removeObject(forKey: Self.preferredTerminalKey)
            }
        }
    }

    public var terminalOpenMode: TerminalOpenMode {
        get {
            guard let raw = defaults.string(forKey: Self.terminalOpenModeKey),
                  let mode = TerminalOpenMode(rawValue: raw) else {
                return .newTab
            }
            return mode
        }
        set {
            defaults.set(newValue.rawValue, forKey: Self.terminalOpenModeKey)
        }
    }

    public var appLanguage: AppLanguage {
        get {
            guard let raw = defaults.string(forKey: Self.appLanguageKey),
                  let lang = AppLanguage(rawValue: raw) else {
                return .system
            }
            return lang
        }
        set {
            defaults.set(newValue.rawValue, forKey: Self.appLanguageKey)
        }
    }

    public var showMenuBarIcon: Bool {
        get {
            if defaults.object(forKey: Self.showMenuBarIconKey) == nil {
                return true
            }
            return defaults.bool(forKey: Self.showMenuBarIconKey)
        }
        set {
            defaults.set(newValue, forKey: Self.showMenuBarIconKey)
        }
    }

    public func itemLimit(for category: SourceCategory) -> Int {
        let key = Self.categoryLimitKeyPrefix + category.rawValue
        let stored = defaults.integer(forKey: key)
        return stored > 0 ? stored : category.defaultItemLimit
    }

    public func setItemLimit(_ limit: Int, for category: SourceCategory) {
        defaults.set(max(5, min(200, limit)), forKey: Self.categoryLimitKeyPrefix + category.rawValue)
    }

    public func isSourceEnabled(_ sourceID: String, default defaultValue: Bool = true) -> Bool {
        let key = Self.enabledKeyPrefix + sourceID
        if defaults.object(forKey: key) == nil {
            return defaultValue
        }
        return defaults.bool(forKey: key)
    }

    public func setSourceEnabled(_ sourceID: String, enabled: Bool) {
        defaults.set(enabled, forKey: Self.enabledKeyPrefix + sourceID)
    }

    public func saveEntries(_ entries: [HistoryEntry], forSource sourceID: String) {
        lock.lock()
        cachedEntriesByID = cachedEntriesByID.filter { $0.value.sourceID != sourceID }
        var orderedIDs: [String] = []
        orderedIDs.reserveCapacity(entries.count)
        for entry in entries {
            cachedEntriesByID[entry.id] = entry
            orderedIDs.append(entry.id)
        }
        orderedEntryIDsBySource[sourceID] = orderedIDs
        let snapshot = cachedEntriesByID
        lock.unlock()
        persistCacheToDisk(snapshot)
    }

    public func removeEntries(forSource sourceID: String) {
        saveEntries([], forSource: sourceID)
    }

    public func cachedEntryIDs(forSource sourceID: String) -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return Set(cachedEntriesByID.values.filter { $0.sourceID == sourceID }.map(\.id))
    }

    public func cachedEntries(forSource sourceID: String) -> [HistoryEntry] {
        lock.lock()
        defer { lock.unlock() }
        if let orderedIDs = orderedEntryIDsBySource[sourceID] {
            return orderedIDs.compactMap { cachedEntriesByID[$0] }
        }
        return cachedEntriesByID.values
            .filter { $0.sourceID == sourceID }
            .sorted(by: { lhs, rhs in
                let lDate = lhs.lastOpened ?? .distantPast
                let rDate = rhs.lastOpened ?? .distantPast
                if lDate != rDate { return lDate > rDate }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            })
    }

    public func updateEntry(_ entry: HistoryEntry) {
        lock.lock()
        cachedEntriesByID[entry.id] = entry
        let snapshot = cachedEntriesByID
        lock.unlock()
        persistCacheToDisk(snapshot)
    }

    public func entry(forID id: String) -> HistoryEntry? {
        lock.lock()
        defer { lock.unlock() }
        return cachedEntriesByID[id]
    }

    public func allCachedEntries() -> [HistoryEntry] {
        lock.lock()
        defer { lock.unlock() }
        return Array(cachedEntriesByID.values)
    }

    private func loadCacheFromDisk() {
        guard let data = try? Data(contentsOf: cacheURL),
              let decoded = try? JSONDecoder().decode([HistoryEntry].self, from: data) else {
            return
        }
        lock.lock()
        cachedEntriesByID = Dictionary(uniqueKeysWithValues: decoded.map { ($0.id, $0) })
        lock.unlock()
    }

    private func persistCacheToDisk(_ snapshot: [String: HistoryEntry]) {
        let entries = Array(snapshot.values)
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: cacheURL, options: .atomic)
    }
}
