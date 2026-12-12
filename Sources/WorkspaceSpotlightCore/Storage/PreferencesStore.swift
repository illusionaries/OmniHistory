import Foundation

public final class PreferencesStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let cacheURL: URL
    private let lock = NSLock()
    private var cachedEntriesByID: [String: WorkspaceEntry] = [:]

    private static let enabledKeyPrefix = "editor.enabled."
    private static let maxItemsPerEditorKey = "indexing.maxItemsPerEditor"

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
            appSupportDir = base.appendingPathComponent("WorkspaceSpotlight", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: appSupportDir, withIntermediateDirectories: true)
        self.cacheURL = appSupportDir.appendingPathComponent("indexed-workspaces.json")
        loadCacheFromDisk()
    }

    public var maxItemsPerEditor: Int {
        get {
            let value = defaults.integer(forKey: Self.maxItemsPerEditorKey)
            return value > 0 ? value : 50
        }
        set {
            defaults.set(max(5, newValue), forKey: Self.maxItemsPerEditorKey)
        }
    }

    public func isEditorEnabled(_ editorID: String, default defaultValue: Bool = true) -> Bool {
        let key = Self.enabledKeyPrefix + editorID
        if defaults.object(forKey: key) == nil {
            return defaultValue
        }
        return defaults.bool(forKey: key)
    }

    public func setEditorEnabled(_ editorID: String, enabled: Bool) {
        defaults.set(enabled, forKey: Self.enabledKeyPrefix + editorID)
    }

    public func saveEntries(_ entries: [WorkspaceEntry], forEditor editorID: String) {
        lock.lock()
        cachedEntriesByID = cachedEntriesByID.filter { $0.value.editorID != editorID }
        for entry in entries {
            cachedEntriesByID[entry.id] = entry
        }
        let snapshot = cachedEntriesByID
        lock.unlock()
        persistCacheToDisk(snapshot)
    }

    public func removeEntries(forEditor editorID: String) {
        saveEntries([], forEditor: editorID)
    }

    public func cachedEntryIDs(forEditor editorID: String) -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return Set(cachedEntriesByID.values.filter { $0.editorID == editorID }.map(\.id))
    }

    public func updateEntry(_ entry: WorkspaceEntry) {
        lock.lock()
        cachedEntriesByID[entry.id] = entry
        let snapshot = cachedEntriesByID
        lock.unlock()
        persistCacheToDisk(snapshot)
    }

    public func entry(forID id: String) -> WorkspaceEntry? {
        lock.lock()
        defer { lock.unlock() }
        return cachedEntriesByID[id]
    }

    public func allCachedEntries() -> [WorkspaceEntry] {
        lock.lock()
        defer { lock.unlock() }
        return Array(cachedEntriesByID.values)
    }

    private func loadCacheFromDisk() {
        guard let data = try? Data(contentsOf: cacheURL),
              let decoded = try? JSONDecoder().decode([WorkspaceEntry].self, from: data) else {
            return
        }
        lock.lock()
        cachedEntriesByID = Dictionary(uniqueKeysWithValues: decoded.map { ($0.id, $0) })
        lock.unlock()
    }

    private func persistCacheToDisk(_ snapshot: [String: WorkspaceEntry]) {
        let entries = Array(snapshot.values)
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: cacheURL, options: .atomic)
    }
}
