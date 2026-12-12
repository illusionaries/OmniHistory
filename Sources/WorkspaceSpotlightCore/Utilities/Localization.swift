import Foundation

public enum L10n {
    public static func string(_ key: String, fallback: String? = nil, bundle: Bundle = .main) -> String {
        let value = bundle.localizedString(forKey: key, value: fallback ?? key, table: nil)
        return value
    }

    public static func format(_ key: String, fallback: String? = nil, bundle: Bundle = .main, _ args: CVarArg...) -> String {
        let formatString = string(key, fallback: fallback, bundle: bundle)
        return String(format: formatString, locale: .current, arguments: args)
    }

    /// Common multilingual Spotlight keywords so users can search in either English or Chinese.
    public static let commonWorkspaceKeywords: [String] = [
        "workspace", "project", "工作区", "项目"
    ]

    public static let commonRemoteKeywords: [String] = [
        "remote", "远程"
    ]
}
