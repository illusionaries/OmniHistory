import Darwin
import Foundation
import OmniHistoryCore

private final class WatcherDaemonState: @unchecked Sendable {
    private let queue = DispatchQueue(label: "blog.illusion.omnihistory.daemon.sync", qos: .utility)
    private let executableURL: URL?
    private let lock: DaemonLock
    private var watcher: HistoryWatcher?
    private var activeSyncProcess: Process?
    private var syncPending = false
    private var pendingRefreshShellPath = false
    private var lockBusyAttempt = 0
    private var retryWorkItem: DispatchWorkItem?
    private var isShuttingDown = false
    private var signalSources: [DispatchSourceSignal] = []
    private var notifyObservers: [DarwinNotifyObserver] = []
    private var statePublisher: DarwinNotifyStatePublisher?

    init(lock: DaemonLock, executableURL: URL?) {
        self.lock = lock
        self.executableURL = executableURL
    }

    func start() {
        signal(SIGTERM, SIG_IGN)
        signal(SIGINT, SIG_IGN)

        for sig in [SIGTERM, SIGINT] {
            let source = DispatchSource.makeSignalSource(signal: sig, queue: queue)
            source.setEventHandler { [weak self] in
                self?.shutdown()
            }
            source.resume()
            signalSources.append(source)
        }

        let publisher = DaemonController.makeStatePublisher()
        publisher?.setState(DaemonSyncError.none.rawValue)
        self.statePublisher = publisher

        if let syncObserver = DaemonController.observeNotification(
            DaemonNotification.requestSync,
            queue: queue,
            handler: { [weak self] in
                self?.triggerSync(refreshShellPath: false)
            }
        ) {
            notifyObservers.append(syncObserver)
        }

        if let refreshObserver = DaemonController.observeNotification(
            DaemonNotification.requestRefresh,
            queue: queue,
            handler: { [weak self] in
                self?.triggerSync(refreshShellPath: true)
            }
        ) {
            notifyObservers.append(refreshObserver)
        }

        let watcher = HistoryWatcher { [weak self] in
            self?.triggerSync(refreshShellPath: false)
        }
        self.watcher = watcher

        if let savedPaths = DaemonController.loadWatchPaths() {
            watcher.updateWatchedPaths(savedPaths)
        }

        triggerSync(refreshShellPath: false)
    }

    private func triggerSync(refreshShellPath: Bool) {
        queue.async { [weak self] in
            guard let self, !self.isShuttingDown else { return }
            if self.activeSyncProcess != nil || self.retryWorkItem != nil {
                self.syncPending = true
                if refreshShellPath {
                    self.pendingRefreshShellPath = true
                }
                return
            }
            self.launchSyncWorkerLocked(refreshShellPath: refreshShellPath)
        }
    }

    private func schedulePendingRetryLocked() {
        retryWorkItem?.cancel()
        lockBusyAttempt += 1
        let delay = min(0.5 * Double(lockBusyAttempt), 2.0)
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.retryWorkItem = nil
            guard !self.isShuttingDown, self.activeSyncProcess == nil, self.syncPending else { return }
            let nextRefresh = self.pendingRefreshShellPath
            self.syncPending = false
            self.pendingRefreshShellPath = false
            self.launchSyncWorkerLocked(refreshShellPath: nextRefresh)
        }
        retryWorkItem = workItem
        queue.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func launchSyncWorkerLocked(refreshShellPath: Bool) {
        guard !isShuttingDown,
              let executableURL,
              FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            return
        }

        let process = Process()
        process.executableURL = executableURL
        process.arguments = refreshShellPath ? ["--sync-once", "--refresh-shell-path"] : ["--sync-once"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] exited in
            self?.queue.async { [weak self] in
                guard let self else { return }
                self.activeSyncProcess = nil
                guard !self.isShuttingDown else { return }

                let exitReason = exited.terminationReason
                let exitStatus = exited.terminationStatus

                if exitReason == .exit && exitStatus == DaemonController.syncLockBusyExitCode {
                    self.syncPending = true
                    if refreshShellPath {
                        self.pendingRefreshShellPath = true
                    }
                    self.schedulePendingRetryLocked()
                    return
                }

                self.lockBusyAttempt = 0

                if exitReason == .exit && exitStatus == 0 {
                    if let updatedPaths = DaemonController.loadWatchPaths() {
                        self.watcher?.updateWatchedPaths(updatedPaths)
                    }
                    self.statePublisher?.setState(DaemonSyncError.none.rawValue, notify: true)
                } else if exitReason == .exit && exitStatus == DaemonController.syncSaveFailedExitCode {
                    NSLog("[OmniHistory] Sync worker failed to persist state snapshot")
                    self.statePublisher?.setState(DaemonSyncError.snapshotSaveFailed.rawValue, notify: true)
                } else {
                    NSLog(
                        "[OmniHistory] Sync worker exited abnormally (reason=%ld, status=%d)",
                        exitReason.rawValue,
                        exitStatus
                    )
                    self.statePublisher?.setState(DaemonSyncError.workerFailed.rawValue, notify: true)
                }

                if self.syncPending {
                    let nextRefresh = self.pendingRefreshShellPath
                    self.syncPending = false
                    self.pendingRefreshShellPath = false
                    self.launchSyncWorkerLocked(refreshShellPath: nextRefresh)
                }
            }
        }

        do {
            try process.run()
            activeSyncProcess = process
            DaemonController.notifyStateChanged()
        } catch {
            NSLog("[OmniHistory] Failed to spawn --sync-once worker: %@", error.localizedDescription)
            statePublisher?.setState(DaemonSyncError.workerSpawnFailed.rawValue, notify: true)
        }
    }

    private func shutdown() {
        isShuttingDown = true
        retryWorkItem?.cancel()
        retryWorkItem = nil
        notifyObservers.forEach { $0.cancel() }
        notifyObservers.removeAll()
        watcher?.stop()

        if let worker = activeSyncProcess {
            worker.terminationHandler = nil
            if worker.isRunning {
                worker.terminate()
                let deadline = Date().addingTimeInterval(0.8)
                while worker.isRunning && Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.02)
                }
            }
            activeSyncProcess = nil
        }

        statePublisher?.cancel()
        statePublisher = nil
        lock.release()
        DaemonController.notifyStateChanged()
        exit(0)
    }
}

private nonisolated(unsafe) var activeWatcherDaemon: WatcherDaemonState?
private nonisolated(unsafe) var activeSyncLock: DaemonLock?

func runBackgroundDaemon() -> Never {
    guard let lock = DaemonController.acquireLock() else {
        exit(0)
    }

    let daemon = WatcherDaemonState(lock: lock, executableURL: Bundle.main.executableURL)
    activeWatcherDaemon = daemon
    daemon.start()
    dispatchMain()
}

func runSyncOnce(refreshShellPath: Bool) -> Never {
    guard let syncLock = DaemonController.acquireSyncLock() else {
        exit(DaemonController.syncLockBusyExitCode)
    }
    activeSyncLock = syncLock
    DaemonController.notifyStateChanged()

    Task { @MainActor in
        let previousEntries = DaemonController.loadSnapshot()?.entriesBySource
            ?? DaemonController.loadLegacyEntriesBySource()
            ?? [:]
        let coordinator = SyncCoordinator(
            indexer: SpotlightIndexer(),
            previousEntriesBySource: previousEntries
        )
        coordinator.detectAll(refreshShellPath: refreshShellPath)
        await coordinator.syncAll()

        do {
            try DaemonController.saveSnapshot(coordinator.makeSnapshot())
            DaemonController.removeLegacyFiles()
            activeSyncLock?.release()
            DaemonController.notifyStateChanged()
            exit(0)
        } catch {
            NSLog("[OmniHistory] Failed to persist state snapshot: %@", error.localizedDescription)
            activeSyncLock?.release()
            exit(DaemonController.syncSaveFailedExitCode)
        }
    }
    dispatchMain()
}
