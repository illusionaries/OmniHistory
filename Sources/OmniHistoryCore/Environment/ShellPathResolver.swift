import Foundation

/// Resolves the user's full login-shell `PATH` so GUI-launched macOS apps (which inherit a minimal
/// `/usr/bin:/bin` PATH from LaunchServices) can accurately detect CLI coding agents installed
/// under Homebrew, `~/.local/bin`, `~/.bun/bin`, nvm, cargo, etc.
public final class ShellPathResolver: @unchecked Sendable {
    public static let shared = ShellPathResolver()

    private let lock = NSLock()
    private var cachedDirectories: [String]?
    private static let diskCacheTTL: TimeInterval = 6 * 60 * 60

    private init() {}

    public func refresh(force: Bool = true) {
        if !force, let diskCached = loadDiskCache() {
            lock.lock()
            cachedDirectories = diskCached
            lock.unlock()
            return
        }
        let resolved = computeSearchDirectories()
        lock.lock()
        cachedDirectories = resolved
        lock.unlock()
        saveDiskCache(resolved)
    }

    public func searchDirectories() -> [String] {
        lock.lock()
        if let cached = cachedDirectories {
            lock.unlock()
            return cached
        }
        lock.unlock()

        if let diskCached = loadDiskCache() {
            lock.lock()
            cachedDirectories = diskCached
            lock.unlock()
            return diskCached
        }

        let resolved = computeSearchDirectories()
        lock.lock()
        cachedDirectories = resolved
        lock.unlock()
        saveDiskCache(resolved)
        return resolved
    }

    private struct DiskCachePayload: Codable {
        let updatedAt: Date
        let directories: [String]
    }

    private func diskCacheURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("OmniHistory", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("shell-path-cache.json")
    }

    private func loadDiskCache() -> [String]? {
        let url = diskCacheURL()
        guard let data = try? Data(contentsOf: url),
              let payload = try? JSONDecoder().decode(DiskCachePayload.self, from: data),
              !payload.directories.isEmpty,
              Date().timeIntervalSince(payload.updatedAt) < Self.diskCacheTTL else {
            return nil
        }
        return payload.directories
    }

    private func saveDiskCache(_ directories: [String]) {
        guard !directories.isEmpty else { return }
        let payload = DiskCachePayload(updatedAt: Date(), directories: directories)
        guard let data = try? JSONEncoder().encode(payload) else { return }
        try? data.write(to: diskCacheURL(), options: .atomic)
    }

    public func resolveExecutable(named name: String) -> String? {
        if name.contains("/") {
            let expanded = PathUtilities.normalizeFilePath(name)
            return FileManager.default.isExecutableFile(atPath: expanded) ? expanded : nil
        }

        let fm = FileManager.default
        for dir in searchDirectories() {
            let candidate = (dir as NSString).appendingPathComponent(name)
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    private func computeSearchDirectories() -> [String] {
        var dirs: [String] = []
        var seen = Set<String>()

        func appendDir(_ raw: String) {
            let normalized = PathUtilities.normalizeFilePath(raw.trimmingCharacters(in: .whitespacesAndNewlines))
            guard !normalized.isEmpty, seen.insert(normalized).inserted else { return }
            dirs.append(normalized)
        }

        // 1. Probe the user's login shell PATH (captures zshrc/zprofile/mise/nvm/brew/bun paths)
        if let shellPath = probeLoginShellPATH() {
            for part in shellPath.split(separator: ":") {
                appendDir(String(part))
            }
        }

        // 2. Inherited process PATH
        if let envPath = ProcessInfo.processInfo.environment["PATH"] {
            for part in envPath.split(separator: ":") {
                appendDir(String(part))
            }
        }

        // 3. Well-known macOS developer CLI directories as guaranteed fallback
        let home = PathUtilities.homeDirectoryPath
        let commonDirs = [
            "\(home)/.local/bin",
            "\(home)/.bun/bin",
            "\(home)/.cargo/bin",
            "\(home)/.npm-global/bin",
            "\(home)/.volta/bin",
            "\(home)/.asdf/shims",
            "\(home)/.local/share/mise/shims",
            "\(home)/bin",
            "\(home)/go/bin",
            "/opt/homebrew/bin",
            "/opt/homebrew/sbin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin"
        ]
        for dir in commonDirs {
            appendDir(dir)
        }

        // 4. nvm node bins if present
        let nvmDir = "\(home)/.nvm/versions/node"
        if let versions = try? FileManager.default.contentsOfDirectory(atPath: nvmDir) {
            for version in versions.sorted(by: >).prefix(3) {
                appendDir("\(nvmDir)/\(version)/bin")
            }
        }

        return dirs
    }

    private func probeLoginShellPATH() -> String? {
        let userShell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let shell = FileManager.default.isExecutableFile(atPath: userShell) ? userShell : "/bin/zsh"

        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        // Use login + interactive? Interactive can be slow or block; login (-l) reads .zprofile/.bash_profile,
        // and sourcing .zshrc safely with timeout handles custom PATH exports without hanging.
        if shell.hasSuffix("zsh") {
            process.arguments = ["-l", "-c", "source ~/.zshrc >/dev/null 2>&1 || true; printf '%s' \"$PATH\""]
        } else {
            process.arguments = ["-l", "-c", "printf '%s' \"$PATH\""]
        }

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        let deadline = Date().addingTimeInterval(2.0)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if process.isRunning {
            process.terminate()
            return nil
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let output = String(data: data, encoding: .utf8), !output.isEmpty else {
            return nil
        }
        // Take the last non-empty line in case shell startup printed anything
        return output.split(whereSeparator: \.isNewline).last.map(String.init)
    }
}
