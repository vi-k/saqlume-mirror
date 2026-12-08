import CoreServices
import Foundation

/// Tells the owner of a project when something under its `.tracker/` folder
/// changed on disk, so an edit made outside the helper is read again.
///
/// It watches the project folder, not `.tracker/` itself, so the folder
/// appearing or going away is heard too; events outside `.tracker/` are
/// dropped, and so are those inside the tracker's own `.git/`: the desk's
/// commits would otherwise wake a rescan of their own, and a change git
/// makes to the folders is heard there. `.git` itself appearing or going
/// is heard. It reports only "something changed": the temporary files the desk
/// writes are not filtered, the consumer rescans anyway.
///
/// `start` and `stop` return at once and do their work on the watcher's own
/// queue: FSEvents blocks the caller while `fseventsd` is busy. `onChange`
/// runs on that private queue. A rename or move of the project folder itself
/// is not reported, by design.
///
/// Once started, the stream owns the watcher: `stop()` is required to free
/// it. After `stop()` returns at most one `onChange` already in flight may
/// still arrive, and none after that; the consumer must tolerate it.
public final class TrackerWatch: @unchecked Sendable {
    private let folder: String
    private let latency: TimeInterval
    private let onChange: @Sendable () -> Void
    private let queue = DispatchQueue(label: "saqlume.tracker-watch")
    private let lock = NSLock()
    private var stopped = false
    // Touched only on `queue`.
    private var stream: FSEventStreamRef?
    private var root = ""

    public init(
        folder: String,
        latency: TimeInterval = 0.3,
        onChange: @escaping @Sendable () -> Void
    ) {
        self.folder = folder
        self.latency = latency
        self.onChange = onChange
    }

    public func start() {
        queue.async { [self] in
            guard !isStopped, stream == nil else { return }
            // FSEvents reports real paths (`/tmp` is `/private/tmp`), and
            // `resolvingSymlinksInPath` would turn `/private/tmp` back into `/tmp`.
            root = folder.withCString { path in
                guard let real = realpath(path, nil) else { return folder }
                defer { free(real) }
                return String(cString: real)
            }
            let retained = Unmanaged.passRetained(self)
            var context = FSEventStreamContext(
                version: 0,
                info: retained.toOpaque(),
                retain: nil,
                release: { info in
                    if let info { Unmanaged<TrackerWatch>.fromOpaque(info).release() }
                },
                copyDescription: nil)
            let flags = UInt32(
                kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer
                    | kFSEventStreamCreateFlagUseCFTypes)
            let callback: FSEventStreamCallback = { _, info, count, paths, _, _ in
                guard let info else { return }
                let watch = Unmanaged<TrackerWatch>.fromOpaque(info).takeUnretainedValue()
                let all = unsafeBitCast(paths, to: CFArray.self) as? [String] ?? []
                watch.handle(Array(all.prefix(count)))
            }
            guard
                let made = FSEventStreamCreate(
                    nil, callback, &context, [root] as CFArray,
                    FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, flags)
            else {
                retained.release()
                return
            }
            FSEventStreamSetDispatchQueue(made, queue)
            FSEventStreamStart(made)
            stream = made
        }
    }

    public func stop() {
        lock.withLock { stopped = true }
        queue.async { [self] in
            guard let made = stream else { return }
            stream = nil
            FSEventStreamStop(made)
            FSEventStreamInvalidate(made)
            FSEventStreamRelease(made)
        }
    }

    /// Returns once `start` has run on the queue; for tests.
    func waitUntilStarted() { queue.sync {} }

    private var isStopped: Bool { lock.withLock { stopped } }

    private func handle(_ paths: [String]) {
        guard !isStopped else { return }
        if Self.heard(paths, in: root) { onChange() }
    }

    /// Whether events at [paths], real paths under the project [root], tell
    /// of a change of the tracker: `.tracker` itself or a path inside it, but
    /// not inside its own `.git/`.
    static func heard(_ paths: [String], in root: String) -> Bool {
        let tracker = root + "/.tracker"
        let git = tracker + "/.git/"
        return paths.contains { $0 == tracker || ($0.hasPrefix(tracker + "/") && !$0.hasPrefix(git)) }
    }
}
