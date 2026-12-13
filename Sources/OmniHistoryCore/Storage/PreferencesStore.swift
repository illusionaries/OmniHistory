import Foundation

public final class PreferencesStore: @unchecked Sendable {
    private let defaults: UserDefaults

    private static let enabledKeyPrefix = "source.enabled."
    private static let categoryLimitKeyPrefix = "indexing.limit."
    private static let preferredTerminalKey = "terminal.preferredID"
    private static let terminalOpenModeKey = "terminal.openMode"
    private static let appLanguageKey = "app.language"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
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
}
