import Darwin
import Foundation
import notify

public struct DaemonStatus: Sendable, Equatable {
    public let isRunning: Bool
    public let isSyncing: Bool
    public let pid: pid_t?
    public let memoryFootprintBytes: UInt64?
    public let watchedPathCount: Int

    public init(
        isRunning: Bool,
        isSyncing: Bool = false,
        pid: pid_t? = nil,
        memoryFootprintBytes: UInt64? = nil,
        watchedPathCount: Int = 0
    ) {
        self.isRunning = isRunning
        self.isSyncing = isSyncing
        self.pid = pid
        self.memoryFootprintBytes = memoryFootprintBytes
        self.watchedPathCount = watchedPathCount
    }
}

public final class DaemonLock: @unchecked Sendable {
    private var fd: Int32

    fileprivate init(fd: Int32) {
        self.fd = fd
    }

    public func release() {
        guard fd >= 0 else { return }
        flock(fd, LOCK_UN)
        close(fd)
        fd = -1
    }

    deinit {
        release()
    }
}

public final class DarwinNotifyObserver: @unchecked Sendable {
    private var token: Int32

    fileprivate init(token: Int32) {
        self.token = token
    }

    public func cancel() {
        guard token != NOTIFY_TOKEN_INVALID else { return }
        notify_cancel(token)
        token = NOTIFY_TOKEN_INVALID
    }

    deinit {
        cancel()
    }
}

public final class DarwinNotifyStatePublisher: @unchecked Sendable {
    private let name: String
    private var token: Int32

    fileprivate init(name: String, token: Int32) {
        self.name = name
        self.token = token
    }

    public func setState(_ state: UInt64, notify: Bool = false) {
        guard token != NOTIFY_TOKEN_INVALID else { return }
        _ = notify_set_state(token, state)
        if notify {
            _ = notify_post(name)
        }
    }

    public func cancel() {
        guard token != NOTIFY_TOKEN_INVALID else { return }
        notify_cancel(token)
        token = NOTIFY_TOKEN_INVALID
    }

    deinit {
        cancel()
    }
}

public enum DaemonSyncError: UInt64, Sendable, Equatable {
    case none = 0
    case snapshotSaveFailed = 1
    case workerFailed = 2
    case workerSpawnFailed = 3

    public var localizedMessage: String? {
        switch self {
        case .none:
            return nil
        case .snapshotSaveFailed:
            return L10n.string(
                "settings.daemon.error.save_failed",
                fallback: "Failed to save sync state."
            )
        case .workerFailed:
            return L10n.string(
                "settings.daemon.error.worker_failed",
                fallback: "Background sync worker failed."
            )
        case .workerSpawnFailed:
            return L10n.string(
                "settings.daemon.error.spawn_failed",
                fallback: "Failed to start sync worker."
            )
        }
    }
}

public enum DaemonNotification {
    public static let requestSync = "blog.illusion.omnihistory.cmd.sync"
    public static let requestRefresh = "blog.illusion.omnihistory.cmd.refresh"
    public static let stateChanged = "blog.illusion.omnihistory.state.changed"
}

public enum DaemonController {
    public static let syncSaveFailedExitCode: Int32 = EX_IOERR
    public static let syncLockBusyExitCode: Int32 = EX_TEMPFAIL

    private static func appSupportDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("OmniHistory", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static func defaultLockFileURL() -> URL {
        appSupportDirectory().appendingPathComponent("daemon.lock")
    }

    public static func defaultSyncLockFileURL() -> URL {
        appSupportDirectory().appendingPathComponent("sync.lock")
    }

    public static func defaultStateFileURL() -> URL {
        appSupportDirectory().appendingPathComponent("state.json")
    }

    public static func defaultLegacyCacheFileURL() -> URL {
        appSupportDirectory().appendingPathComponent("indexed-history.json")
    }

    public static func defaultLegacyWatchPathsFileURL() -> URL {
        appSupportDirectory().appendingPathComponent("watch-paths.json")
    }

    // MARK: - File Locks

    public static func acquireLock(at lockURL: URL = defaultLockFileURL()) -> DaemonLock? {
        try? FileManager.default.createDirectory(
            at: lockURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let fd = open(lockURL.path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { return nil }

        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            return nil
        }

        _ = ftruncate(fd, 0)
        _ = lseek(fd, 0, SEEK_SET)
        let pidString = "\(getpid())\n"
        _ = pidString.withCString { ptr in
            write(fd, ptr, strlen(ptr))
        }
        return DaemonLock(fd: fd)
    }

    public static func acquireSyncLock(at lockURL: URL = defaultSyncLockFileURL()) -> DaemonLock? {
        acquireLock(at: lockURL)
    }

    public static func isLockHeld(at lockURL: URL) -> Bool {
        let fd = open(lockURL.path, O_RDONLY)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        if flock(fd, LOCK_EX | LOCK_NB) == 0 {
            flock(fd, LOCK_UN)
            return false
        }
        return errno == EWOULDBLOCK || errno == EAGAIN
    }

    public static func isDaemonRunning(lockURL: URL = defaultLockFileURL()) -> Bool {
        isLockHeld(at: lockURL)
    }

    public static func isSyncRunning(lockURL: URL = defaultSyncLockFileURL()) -> Bool {
        isLockHeld(at: lockURL)
    }

    public static func runningDaemonPID(lockURL: URL = defaultLockFileURL()) -> pid_t? {
        guard isDaemonRunning(lockURL: lockURL),
              let content = try? String(contentsOf: lockURL, encoding: .utf8),
              let rawPID = Int32(content.trimmingCharacters(in: .whitespacesAndNewlines)),
              rawPID > 0,
              rawPID != getpid(),
              kill(rawPID, 0) == 0 else {
            return nil
        }
        return rawPID
    }

    private struct WatchPathsOnly: Decodable {
        let watchPaths: [String]
    }

    public static func loadWatchPaths(from url: URL = defaultStateFileURL()) -> [String]? {
        autoreleasepool {
            guard let data = try? Data(contentsOf: url),
                  let decoded = try? JSONDecoder().decode(WatchPathsOnly.self, from: data) else {
                return nil
            }
            return decoded.watchPaths
        }
    }

    public static func currentStatus(
        lockURL: URL = defaultLockFileURL(),
        syncLockURL: URL = defaultSyncLockFileURL(),
        watchedPathCount: Int? = nil,
        stateURL: URL = defaultStateFileURL()
    ) -> DaemonStatus {
        let count = watchedPathCount ?? (loadWatchPaths(from: stateURL)?.count ?? 0)
        let syncing = isSyncRunning(lockURL: syncLockURL)
        guard let pid = runningDaemonPID(lockURL: lockURL) else {
            return DaemonStatus(isRunning: false, isSyncing: syncing, watchedPathCount: count)
        }
        return DaemonStatus(
            isRunning: true,
            isSyncing: syncing,
            pid: pid,
            memoryFootprintBytes: memoryFootprintBytes(for: pid),
            watchedPathCount: count
        )
    }

    public static func memoryFootprintBytes(for pid: pid_t) -> UInt64? {
        var rusage = rusage_info_v4()
        let result: Int32 = withUnsafeMutableBytes(of: &rusage) { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return -1 }
            return proc_pid_rusage(
                pid,
                RUSAGE_INFO_V4,
                base.assumingMemoryBound(to: rusage_info_t?.self)
            )
        }
        guard result == 0 else { return nil }
        return rusage.ri_phys_footprint
    }

    // MARK: - Snapshot (state.json) & Legacy Migration

    public static func saveSnapshot(_ snapshot: DaemonSnapshot, to url: URL = defaultStateFileURL()) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try JSONEncoder().encode(snapshot)
        try data.write(to: url, options: .atomic)
    }

    public static func loadSnapshot(from url: URL = defaultStateFileURL()) -> DaemonSnapshot? {
        try? loadSnapshotThrowing(from: url)
    }

    public static func loadSnapshotThrowing(from url: URL = defaultStateFileURL()) throws -> DaemonSnapshot {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(DaemonSnapshot.self, from: data)
    }

    public static func loadLegacyEntriesBySource(
        from url: URL = defaultLegacyCacheFileURL()
    ) -> [String: [HistoryEntry]]? {
        guard let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([HistoryEntry].self, from: data) else {
            return nil
        }
        var grouped: [String: [HistoryEntry]] = [:]
        for entry in entries {
            grouped[entry.sourceID, default: []].append(entry)
        }
        return grouped
    }

    public static func removeLegacyFiles(
        legacyCacheURL: URL = defaultLegacyCacheFileURL(),
        legacyWatchPathsURL: URL = defaultLegacyWatchPathsFileURL()
    ) {
        let fm = FileManager.default
        if fm.fileExists(atPath: legacyCacheURL.path) {
            try? fm.removeItem(at: legacyCacheURL)
        }
        if fm.fileExists(atPath: legacyWatchPathsURL.path) {
            try? fm.removeItem(at: legacyWatchPathsURL)
        }
    }

    // MARK: - Darwin Notify IPC

    public static func postNotification(_ name: String) {
        _ = notify_post(name)
    }

    public static func observeNotification(
        _ name: String,
        queue: DispatchQueue = .main,
        handler: @escaping @Sendable () -> Void
    ) -> DarwinNotifyObserver? {
        var token: Int32 = NOTIFY_TOKEN_INVALID
        let status = notify_register_dispatch(name, &token, queue) { _ in
            handler()
        }
        guard status == NOTIFY_STATUS_OK, token != NOTIFY_TOKEN_INVALID else {
            return nil
        }
        return DarwinNotifyObserver(token: token)
    }

    public static func requestSync(refreshShellPath: Bool = false) {
        postNotification(refreshShellPath ? DaemonNotification.requestRefresh : DaemonNotification.requestSync)
    }

    public static func notifyStateChanged() {
        postNotification(DaemonNotification.stateChanged)
    }

    public static func makeStatePublisher(
        name: String = DaemonNotification.stateChanged
    ) -> DarwinNotifyStatePublisher? {
        var token: Int32 = NOTIFY_TOKEN_INVALID
        let status = notify_register_check(name, &token)
        guard status == NOTIFY_STATUS_OK, token != NOTIFY_TOKEN_INVALID else {
            return nil
        }
        return DarwinNotifyStatePublisher(name: name, token: token)
    }

    public static func currentSyncError(
        name: String = DaemonNotification.stateChanged
    ) -> DaemonSyncError {
        var token: Int32 = NOTIFY_TOKEN_INVALID
        guard notify_register_check(name, &token) == NOTIFY_STATUS_OK,
              token != NOTIFY_TOKEN_INVALID else {
            return .none
        }
        defer { notify_cancel(token) }

        var state: UInt64 = 0
        guard notify_get_state(token, &state) == NOTIFY_STATUS_OK else {
            return .none
        }
        return DaemonSyncError(rawValue: state) ?? .none
    }

    // MARK: - Process Lifecycle

    @discardableResult
    public static func ensureDaemonRunning(
        executableURL: URL? = Bundle.main.executableURL,
        lockURL: URL = defaultLockFileURL()
    ) -> Bool {
        if isDaemonRunning(lockURL: lockURL) {
            return true
        }
        guard let executableURL,
              FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            return false
        }

        let process = Process()
        process.executableURL = executableURL
        process.arguments = ["--daemon"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            return true
        } catch {
            NSLog("[OmniHistory] Failed to launch background daemon: %@", error.localizedDescription)
            return false
        }
    }

    public static func stopDaemon(lockURL: URL = defaultLockFileURL(), timeout: TimeInterval = 1.0) {
        guard let pid = runningDaemonPID(lockURL: lockURL) else { return }
        _ = kill(pid, SIGTERM)

        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline && isDaemonRunning(lockURL: lockURL) {
            Thread.sleep(forTimeInterval: 0.025)
        }
    }
}
