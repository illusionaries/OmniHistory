import Foundation

public enum L10n {
    public static func string(_ key: String, fallback: String? = nil, bundle: Bundle = .main) -> String {
        bundle.localizedString(forKey: key, value: fallback ?? key, table: nil)
    }

    public static func format(_ key: String, fallback: String? = nil, bundle: Bundle = .main, _ args: CVarArg...) -> String {
        let formatString = string(key, fallback: fallback, bundle: bundle)
        return String(format: formatString, locale: .current, arguments: args)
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
