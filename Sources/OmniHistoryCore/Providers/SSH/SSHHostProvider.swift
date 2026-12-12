import Foundation

public struct SSHHostProvider: HistoryProvider {
    public let id = "ssh-hosts"
    public let displayName = "SSH Hosts"
    public let category: SourceCategory = .sshHost
    public let searchAliases = ["ssh", "server", "host"]
    public let cliExecutableNames = ["ssh"]
    public let bundledIconName: String? = nil

    private let sshConfigPath: String
    private static let terminalAppURL = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")

    public init(sshConfigPath: String? = nil) {
        if let sshConfigPath {
            self.sshConfigPath = sshConfigPath
        } else {
            self.sshConfigPath = (PathUtilities.homeDirectoryPath as NSString)
                .appendingPathComponent(".ssh/config")
        }
    }

    public func hasLocalHistory() -> Bool {
        FileManager.default.fileExists(atPath: sshConfigPath)
    }

    public func detectAvailability() -> SourceAvailability {
        let cli = detectCLIExecutable()
        let hasConfig = hasLocalHistory()
        let iconAppURL = FileManager.default.fileExists(atPath: Self.terminalAppURL.path) ? Self.terminalAppURL : nil
        if cli != nil && hasConfig {
            return SourceAvailability(state: .available, appURL: iconAppURL, cliExecutablePath: cli, hasLocalHistory: true)
        }
        if hasConfig {
            return SourceAvailability(state: .historyOnlyMissingBinary, appURL: iconAppURL, hasLocalHistory: true)
        }
        return .unavailable
    }

    public func watchPaths() -> [String] {
        [
            (sshConfigPath as NSString).deletingLastPathComponent,
            sshConfigPath
        ]
    }

    public func fetchRecentEntries(limit: Int) -> [HistoryEntry] {
        var visited = Set<String>()
        let hosts = parseSSHConfigFile(at: sshConfigPath, visited: &visited)
        let modDate = (try? URL(fileURLWithPath: sshConfigPath)
            .resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()

        return hosts.prefix(limit).enumerated().map { index, host in
            var detailParts: [String] = []
            if let user = host.user, !user.isEmpty, let hn = host.hostName, !hn.isEmpty {
                detailParts.append("\(user)@\(hn)")
            } else if let hn = host.hostName, !hn.isEmpty {
                detailParts.append(hn)
            } else if let user = host.user, !user.isEmpty {
                detailParts.append("\(user)@\(host.alias)")
            }
            if let port = host.port, port != 22 {
                detailParts.append("port \(port)")
            }
            let subtitle = detailParts.isEmpty ? "ssh \(host.alias)" : detailParts.joined(separator: " • ")

            var kw = [host.alias, subtitle, "ssh \(host.alias)"] + L10n.commonSSHKeywords
            if let hn = host.hostName { kw.append(hn) }
            if let user = host.user { kw.append(user) }

            return HistoryEntry(
                sourceID: id,
                sourceDisplayName: displayName,
                category: .sshHost,
                title: host.alias,
                subtitle: subtitle,
                kind: .sshHost,
                target: .sshHost(alias: host.alias, hostName: host.hostName, user: host.user, port: host.port),
                lastOpened: modDate.addingTimeInterval(-Double(index)),
                keywords: PathUtilities.deduplicateKeywords(kw),
                searchPrefixes: ["ssh"]
            )
        }
    }

    public func open(entry: HistoryEntry, context: OpenContext) throws {
        guard case let .sshHost(alias, _, _, _) = entry.target else {
            throw HistoryOpenError.invalidTarget("Expected sshHost target")
        }
        guard let sshExec = context.availability.cliExecutablePath else {
            throw HistoryOpenError.sourceUnavailable("ssh")
        }
        let command = "\(PathUtilities.shellQuote(sshExec)) \(PathUtilities.shellQuote(alias))"
        try context.terminalLauncher.launch(
            command: command,
            workingDirectory: nil,
            preferredTerminalID: context.preferredTerminalID,
            openMode: context.terminalOpenMode
        )
    }

    // MARK: - OpenSSH Config Parser

    struct ParsedSSHHost: Equatable {
        let alias: String
        var hostName: String?
        var user: String?
        var port: Int?
    }

    func parseSSHConfigFile(at path: String, visited: inout Set<String>) -> [ParsedSSHHost] {
        let normalized = PathUtilities.normalizeFilePath(path)
        guard visited.insert(normalized).inserted,
              let content = try? String(contentsOfFile: normalized, encoding: .utf8) else {
            return []
        }

        let baseDir = (normalized as NSString).deletingLastPathComponent
        return parseSSHConfig(content: content, baseDirectory: baseDir, visited: &visited)
    }

    func parseSSHConfig(content: String, baseDirectory: String, visited: inout Set<String>) -> [ParsedSSHHost] {
        var hosts: [ParsedSSHHost] = []
        var activeIndices: [Int] = []
        var aliasToIndex: [String: Int] = [:]

        for rawLine in content.split(whereSeparator: \.isNewline) {
            // Strip inline comments
            let lineWithoutComment: Substring
            if let hashIdx = rawLine.firstIndex(of: "#") {
                lineWithoutComment = rawLine[..<hashIdx]
            } else {
                lineWithoutComment = rawLine
            }

            let trimmed = lineWithoutComment.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            // Split key and value (supports both whitespace and `=` separator)
            let tokens = splitDirective(trimmed)
            guard tokens.count >= 2 else { continue }
            let key = tokens[0].lowercased()
            let values = Array(tokens.dropFirst())

            switch key {
            case "include":
                for pattern in values {
                    let expanded = resolveIncludePaths(pattern: pattern, baseDirectory: baseDirectory)
                    for incPath in expanded {
                        let included = parseSSHConfigFile(at: incPath, visited: &visited)
                        for h in included where aliasToIndex[h.alias] == nil {
                            aliasToIndex[h.alias] = hosts.count
                            hosts.append(h)
                        }
                    }
                }
            case "host":
                activeIndices = []
                for pattern in values {
                    // Ignore wildcards and negated patterns
                    if pattern.contains("*") || pattern.contains("?") || pattern.hasPrefix("!") {
                        continue
                    }
                    if let existing = aliasToIndex[pattern] {
                        activeIndices.append(existing)
                    } else {
                        let idx = hosts.count
                        aliasToIndex[pattern] = idx
                        hosts.append(ParsedSSHHost(alias: pattern))
                        activeIndices.append(idx)
                    }
                }
            case "hostname":
                let val = values[0]
                for idx in activeIndices where hosts[idx].hostName == nil {
                    hosts[idx].hostName = val
                }
            case "user":
                let val = values[0]
                for idx in activeIndices where hosts[idx].user == nil {
                    hosts[idx].user = val
                }
            case "port":
                if let port = Int(values[0]) {
                    for idx in activeIndices where hosts[idx].port == nil {
                        hosts[idx].port = port
                    }
                }
            default:
                break
            }
        }

        return hosts
    }

    private func splitDirective(_ line: String) -> [String] {
        // Handle `Key=Value` as well as `Key Value1 Value2`
        if let eqIdx = line.firstIndex(of: "="),
           !line[..<eqIdx].contains(where: \.isWhitespace) {
            let key = String(line[..<eqIdx])
            let rest = String(line[line.index(after: eqIdx)...]).trimmingCharacters(in: .whitespaces)
            return [key] + rest.split(whereSeparator: \.isWhitespace).map(String.init)
        }
        return line.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private func resolveIncludePaths(pattern: String, baseDirectory: String) -> [String] {
        let expanded: String
        if pattern.hasPrefix("~") || pattern.hasPrefix("/") {
            expanded = PathUtilities.normalizeFilePath(pattern)
        } else {
            expanded = (baseDirectory as NSString).appendingPathComponent(pattern)
        }

        // Handle simple `*` glob inside a directory (e.g. `config.d/*`)
        if expanded.contains("*") {
            let parent = (expanded as NSString).deletingLastPathComponent
            let filePattern = (expanded as NSString).lastPathComponent
            guard let items = try? FileManager.default.contentsOfDirectory(atPath: parent) else {
                return []
            }
            return items
                .filter { matchesSimpleGlob($0, pattern: filePattern) }
                .sorted()
                .map { (parent as NSString).appendingPathComponent($0) }
        }

        return FileManager.default.fileExists(atPath: expanded) ? [expanded] : []
    }

    private func matchesSimpleGlob(_ text: String, pattern: String) -> Bool {
        if pattern == "*" { return !text.hasPrefix(".") }
        let regexStr = "^" + NSRegularExpression.escapedPattern(for: pattern)
            .replacingOccurrences(of: "\\*", with: ".*")
            .replacingOccurrences(of: "\\?", with: ".") + "$"
        return text.range(of: regexStr, options: .regularExpression) != nil
    }
}
