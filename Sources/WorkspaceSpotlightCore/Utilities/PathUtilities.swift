import Foundation

public enum PathUtilities {
    public static var homeDirectoryPath: String {
        FileManager.default.homeDirectoryForCurrentUser.path
    }

    public static func normalizeFilePath(_ path: String) -> String {
        var normalized = (path as NSString).expandingTildeInPath
        while normalized.count > 1 && normalized.hasSuffix("/") {
            normalized.removeLast()
        }
        return normalized
    }

    public static func abbreviateHome(_ path: String) -> String {
        let normalized = normalizeFilePath(path)
        let home = homeDirectoryPath
        if normalized == home {
            return "~"
        }
        if normalized.hasPrefix(home + "/") {
            return "~" + normalized.dropFirst(home.count)
        }
        return normalized
    }

    public static func displayName(forPath path: String) -> String {
        let normalized = normalizeFilePath(path)
        let last = (normalized as NSString).lastPathComponent
        if last.isEmpty || last == "/" {
            return normalized
        }
        if last.hasSuffix(".code-workspace") {
            return String(last.dropLast(".code-workspace".count))
        }
        return last
    }

    public static func filePath(fromFileURI uriString: String) -> String? {
        guard uriString.hasPrefix("file://") else { return nil }
        if let url = URL(string: uriString), url.isFileURL {
            return normalizeFilePath(url.path)
        }
        let rawPath = String(uriString.dropFirst("file://".count))
        let decoded = rawPath.removingPercentEncoding ?? rawPath
        return normalizeFilePath(decoded)
    }

    public static func pathKeywords(from path: String) -> [String] {
        let normalized = normalizeFilePath(path)
        let components = normalized
            .split(separator: "/")
            .map(String.init)
            .filter { !$0.isEmpty && $0 != "Users" && $0 != "home" }
        // Include last 3 meaningful components (e.g. project name + parent folders)
        return Array(components.suffix(3))
    }

    public static func parseVSCodeRemoteURI(_ uriString: String) -> (kind: WorkspaceKind, host: String?, remotePath: String)? {
        guard uriString.hasPrefix("vscode-remote://") else { return nil }
        let withoutScheme = String(uriString.dropFirst("vscode-remote://".count))
        guard let slashIndex = withoutScheme.firstIndex(of: "/") else {
            return (.other, nil, "")
        }
        let rawAuthority = String(withoutScheme[..<slashIndex])
        let authority = rawAuthority.removingPercentEncoding ?? rawAuthority
        let rawPath = String(withoutScheme[slashIndex...])
        let remotePath = rawPath.removingPercentEncoding ?? rawPath

        if authority.hasPrefix("ssh-remote+") {
            let host = String(authority.dropFirst("ssh-remote+".count))
            return (.remoteSSH, host, remotePath)
        } else if authority.hasPrefix("dev-container+") || authority.hasPrefix("attached-container+") {
            let parts = authority.split(separator: "+", maxSplits: 1)
            let name = parts.count > 1 ? String(parts[1]) : nil
            return (.remoteContainer, name, remotePath)
        } else if authority.hasPrefix("tunnel+") {
            let host = String(authority.dropFirst("tunnel+".count))
            return (.remoteTunnel, host, remotePath)
        } else {
            return (.other, authority, remotePath)
        }
    }

    public static func deduplicateKeywords(_ items: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for item in items {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                result.append(trimmed)
            }
        }
        return result
    }
}
