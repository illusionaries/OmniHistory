import Foundation

/// Watches editor storage directories/files via kernel vnode events with debouncing
/// plus a low-frequency fallback timer for atomic replacements or newly created files.
public final class WorkspaceWatcher: @unchecked Sendable {
    private let queue = DispatchQueue(label: "blog.illusion.workspacespotlight.watcher", qos: .utility)
    private var sources: [String: DispatchSourceFileSystemObject] = [:]
    private var watchedPaths: [String] = []
    private var debounceWorkItem: DispatchWorkItem?
    private var fallbackTimer: DispatchSourceTimer?
    private let onChange: @Sendable () -> Void
    private let debounceInterval: TimeInterval
    private let fallbackInterval: TimeInterval

    public init(
        debounceInterval: TimeInterval = 1.5,
        fallbackInterval: TimeInterval = 300,
        onChange: @escaping @Sendable () -> Void
    ) {
        self.debounceInterval = debounceInterval
        self.fallbackInterval = fallbackInterval
        self.onChange = onChange
    }

    deinit {
        stop()
    }

    public func updateWatchedPaths(_ paths: [String]) {
        let uniquePaths = Array(Set(paths)).sorted()
        queue.async { [weak self] in
            guard let self else { return }
            self.watchedPaths = uniquePaths
            self.teardownSources()
            for path in uniquePaths {
                self.mountSource(for: path)
            }
            self.startFallbackTimerIfNeeded()
        }
    }

    public func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.debounceWorkItem?.cancel()
            self.debounceWorkItem = nil
            self.fallbackTimer?.cancel()
            self.fallbackTimer = nil
            self.teardownSources()
        }
    }

    private func teardownSources() {
        for (_, source) in sources {
            source.cancel()
        }
        sources.removeAll()
    }

    private func mountSource(for path: String) {
        guard sources[path] == nil else { return }
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .rename, .delete, .attrib],
            queue: queue
        )

        source.setEventHandler { [weak self] in
            guard let self else { return }
            let flags = source.data
            if flags.contains(.delete) || flags.contains(.rename) {
                source.cancel()
                self.sources.removeValue(forKey: path)
                self.queue.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    self?.mountSource(for: path)
                }
            }
            self.scheduleDebouncedCallback()
        }

        source.setCancelHandler {
            close(fd)
        }

        sources[path] = source
        source.resume()
    }

    private func startFallbackTimerIfNeeded() {
        guard fallbackTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + fallbackInterval, repeating: fallbackInterval)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            // Re-attach any paths that didn't exist at startup
            for path in self.watchedPaths where self.sources[path] == nil {
                self.mountSource(for: path)
            }
            self.onChange()
        }
        fallbackTimer = timer
        timer.resume()
    }

    private func scheduleDebouncedCallback() {
        debounceWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.onChange()
        }
        debounceWorkItem = item
        queue.asyncAfter(deadline: .now() + debounceInterval, execute: item)
    }
}
