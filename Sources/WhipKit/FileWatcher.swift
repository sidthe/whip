import Foundation

/// Watches one file and calls back when it changes.
///
/// The quota file changes only when Claude Code responds, so polling it on a
/// timer is mostly wasted wake-ups. Watching it means Whip reacts immediately
/// when something happens and sleeps when nothing does.
///
/// The file is replaced by `mv`, not written in place, so the descriptor is
/// invalidated on every update — the watcher re-arms itself on delete/rename
/// rather than dying silently after the first change.
final class FileWatcher {
    private let url: URL
    private let queue: DispatchQueue
    private let onChange: @Sendable () -> Void
    private var source: DispatchSourceFileSystemObject?
    private var descriptor: CInt = -1
    private var isCancelled = false

    init(url: URL, queue: DispatchQueue = .global(qos: .utility), onChange: @escaping @Sendable () -> Void) {
        self.url = url
        self.queue = queue
        self.onChange = onChange
    }

    func start() {
        queue.async { [weak self] in self?.arm() }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            isCancelled = true
            source?.cancel()
            source = nil
        }
    }

    deinit {
        source?.cancel()
        if descriptor >= 0 { close(descriptor) }
    }

    private func arm() {
        guard !isCancelled else { return }
        source?.cancel()
        source = nil

        descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else {
            // Not there yet — the bridge has not run. Try again shortly rather
            // than giving up for the lifetime of the process.
            queue.asyncAfter(deadline: .now() + 5) { [weak self] in self?.arm() }
            return
        }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .delete, .rename, .extend],
            queue: queue
        )
        source.setEventHandler { [weak self] in
            guard let self else { return }
            let events = source.data
            onChange()
            if events.contains(.delete) || events.contains(.rename) {
                // Replaced by mv: the descriptor now points at the old inode.
                arm()
            }
        }
        let descriptor = self.descriptor
        source.setCancelHandler { close(descriptor) }
        self.source = source
        source.resume()
    }
}
