import Foundation

public enum AppLanguage: String, CaseIterable, Codable, Sendable, Identifiable {
    case system
    case en
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case ja
    case enGPT = "en-gpt"
    case zhGPT = "zh-gpt"

    public var id: String { rawValue }

    /// The `.lproj` directory name for this language, or `nil` when following macOS system locale.
    public var lprojCode: String? {
        switch self {
        case .system:
            return nil
        case .en, .zhHans, .zhHant, .ja, .enGPT, .zhGPT:
            return rawValue
        }
    }

    public var foundationLocaleIdentifier: String? {
        switch self {
        case .system:
            return nil
        case .en, .enGPT:
            return "en"
        case .zhHans, .zhGPT:
            return "zh-Hans"
        case .zhHant:
            return "zh-Hant"
        case .ja:
            return "ja"
        }
    }

    public var displayName: String {
        switch self {
        case .system:
            return L10n.string("settings.general.language.system", fallback: "Follow System")
        case .en:
            return "English"
        case .zhHans:
            return "简体中文"
        case .zhHant:
            return "繁體中文"
        case .ja:
            return "日本語"
        case .enGPT:
            return "English (GPT)"
        case .zhGPT:
            return "中文 (GPT)"
        }
    }
}

public enum L10n {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var overrideLanguage: AppLanguage = .system
    private nonisolated(unsafe) static var cachedBundles: [String: Bundle] = [:]

    public static var currentLanguage: AppLanguage {
        lock.lock()
        defer { lock.unlock() }
        return overrideLanguage
    }

    public static func setLanguage(_ language: AppLanguage) {
        lock.lock()
        overrideLanguage = language
        lock.unlock()
    }

    public static func string(_ key: String, fallback: String? = nil, bundle: Bundle = .main) -> String {
        let resolvedBundle = activeBundle(base: bundle)
        return resolvedBundle.localizedString(forKey: key, value: fallback ?? key, table: nil)
    }

    public static func format(_ key: String, fallback: String? = nil, bundle: Bundle = .main, _ args: CVarArg...) -> String {
        let formatString = string(key, fallback: fallback, bundle: bundle)
        let locale: Locale
        if let code = currentLanguage.foundationLocaleIdentifier {
            locale = Locale(identifier: code)
        } else {
            locale = .current
        }
        return String(format: formatString, locale: locale, arguments: args)
    }

    private static func activeBundle(base: Bundle) -> Bundle {
        lock.lock()
        let code = overrideLanguage.lprojCode
        lock.unlock()

        guard let code else { return base }

        let cacheKey = "\(base.bundlePath)::\(code)"
        lock.lock()
        if let cached = cachedBundles[cacheKey] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        guard let lprojPath = base.path(forResource: code, ofType: "lproj"),
              let lprojBundle = Bundle(path: lprojPath) else {
            return base
        }

        lock.lock()
        cachedBundles[cacheKey] = lprojBundle
        lock.unlock()
        return lprojBundle
    }

    public static let commonWorkspaceKeywords: [String] = [
        "workspace", "project", "工作区", "项目"
    ]

    public static let commonRemoteKeywords: [String] = [
        "remote", "远程"
    ]

    public static let commonAgentKeywords: [String] = [
        "agent", "chat", "session", "history", "ai", "对话", "会话", "历史"
    ]

    public static let commonSSHKeywords: [String] = [
        "ssh", "server", "host", "terminal", "服务器", "远程"
    ]
}
