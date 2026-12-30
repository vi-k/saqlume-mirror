#if canImport(CoreServices)
import CoreServices
#endif
import Foundation

/// Tells the owner of a project when something under its `.saqlume/` folder
/// changed on disk, so an edit made outside the helper is read again.
///
/// It watches the project folder, not `.saqlume/` itself, so the folder
/// appearing or going away is heard too; events outside `.saqlume/` are
/// dropped, and so are those inside the folder's own `.git/`: the desk's
/// commits would otherwise wake a rescan of their own, and a change git
/// makes to the folders is heard there. `.git` itself appearing or going
/// is heard. It reports only "something changed": the temporary files the desk
/// writes are not filtered, the consumer rescans anyway. A change outside
/// `tracker/` and `routines/`, of a file of the owner's or of `queues.json`,
/// is told by `onForeign` in place of `onChange`: no reading of the tracker
/// sees it, and the history is to take it all the same (task 616). The
/// project's own `.git` appearing and its `.gitignore` changing are told by
/// `onGit`.
///
/// `start` and `stop` return at once and do their work on the watcher's own
/// queue: FSEvents blocks the caller while `fseventsd` is busy. `onChange`
/// runs on that private queue. A rename or move of the project folder itself
/// is not reported, by design.
///
/// Under load macOS loses folder events and says nothing: at a load of 7
/// to 15, with `fseventsd` taking a core and 5 GB, 5 writes of 60 were never
/// told and others came two minutes late (task 210). So the watch also keeps
/// the kind, times and size of every path under `.saqlume/` but the hidden ones,
/// `.git` itself but not what is in it, looks at them again every `every` at
/// the most, waiting a hundred times as long as its last look took
/// (`backstopDelay`), and calls `onChange` when they changed. An event of
/// files brings the kept facts of its paths up to date, without a look of
/// the whole tracker; one of a folder, which a rename of a task's folder
/// gives, looks at the whole tracker, as what is under the folder changed
/// too. An event of a change the look told calls nothing, for `toldFor`;
/// one of a change the first look found calls `onChange`. The first look
/// calls `onChange` for what changed since `start`: the owner may have
/// read the tracker before the change, and its event may never come.
///
/// Once started, the stream owns the watcher: `stop()` is required to free
/// it. After `stop()` returns at most one `onChange` already in flight may
/// still arrive, and none after that; the consumer must tolerate it.
public final class TrackerWatch: @unchecked Sendable {
    /// How often the backstop looks at the tracker at the most.
    public static let backstopEvery: TimeInterval = 2

    private let folder: String
    private let latency: TimeInterval
    private let events: Bool
    private let every: TimeInterval?
    private let onForeign: (@Sendable () -> Void)?
    private let onGit: (@Sendable () -> Void)?
    private let onChange: @Sendable () -> Void
    private let queue = DispatchQueue(label: "saqlume.tracker-watch")
    private let lock = NSLock()
    private var stopped = false
    // Touched only on `queue`.
    #if os(macOS)
    private var stream: FSEventStreamRef?
    #endif
    private var root = ""
    private var started = false
    /// What the last look and the events since found; nil before the first
    /// look and without the backstop.
    private var facts: [String: Facts]?
    /// As `facts`, of `gitPaths`.
    private var gitFacts: [Facts?] = []
    /// The paths the look told of, with what it found of each, nil for one
    /// gone, and when: an event of that very change is told already, for
    /// `toldFor`.
    private var told: [String: (facts: Facts?, at: Date)] = [:]
    /// How long the recent looks took, the latest last (`looksWeighed`).
    private var looks: [TimeInterval] = []
    private let toldFor: TimeInterval

    /// `events` false hears no event of the system's, and `every` nil never
    /// looks: for tests of either alone.
    public init(
        folder: String,
        latency: TimeInterval = 0.3,
        events: Bool = true,
        every: TimeInterval? = TrackerWatch.backstopEvery,
        toldFor: TimeInterval = 300,
        onForeign: (@Sendable () -> Void)? = nil,
        onGit: (@Sendable () -> Void)? = nil,
        onChange: @escaping @Sendable () -> Void
    ) {
        self.folder = folder
        self.latency = latency
        self.events = events
        self.every = every
        self.toldFor = toldFor
        self.onForeign = onForeign
        self.onGit = onGit
        self.onChange = onChange
    }

    public func start() {
        let since = Self.fileClockNow()
        queue.async { [self] in
            guard !isStopped, !started else { return }
            started = true
            // FSEvents reports real paths (`/tmp` is `/private/tmp`), and
            // `resolvingSymlinksInPath` would turn `/private/tmp` back into `/tmp`.
            root = folder.withCString { path in
                guard let real = realpath(path, nil) else { return folder }
                defer { free(real) }
                return String(cString: real)
            }
            if let every {
                let took = Date()
                let found = Self.look(root)
                facts = found
                gitFacts = Self.lookAtGit(root)
                schedule(every: every, took: Date().timeIntervalSince(took))
                let changed = Self.changed(found, in: root, since: since)
                if !changed.isEmpty {
                    // Told, so that their late events call nothing more.
                    let at = Date()
                    for path in changed { told[path] = (found[path], at) }
                    tell(changed)
                }
            }
            guard events else { return }
            #if os(macOS)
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
            #else
            // Linux hears no events: the backstop above, every two seconds,
            // is what sees a change (task 109 found it enough).
            #endif
        }
    }

    public func stop() {
        lock.withLock { stopped = true }
        queue.async { [self] in
            #if os(macOS)
            guard let made = stream else { return }
            stream = nil
            FSEventStreamStop(made)
            FSEventStreamInvalidate(made)
            FSEventStreamRelease(made)
            #endif
        }
    }

    /// Returns once `start` has run on the queue; for tests.
    func waitUntilStarted() { queue.sync {} }

    /// Takes events at `paths` as the stream gives them, on the queue; for
    /// tests of an event that comes late.
    func hear(_ paths: [String]) { queue.sync { handle(paths) } }

    /// Runs `body` on the queue, nothing else between; for tests.
    func onQueue(_ body: () throws -> Void) rethrows { try queue.sync { try body() } }

    /// Takes events at `paths` as the stream gives them, already on the
    /// queue; for tests, inside `onQueue`.
    func handleForTests(_ paths: [String]) { handle(paths) }

    /// The project's real path, as events name it; once started.
    var realRoot: String { queue.sync { root } }

    private var isStopped: Bool { lock.withLock { stopped } }

    private func handle(_ paths: [String]) {
        guard !isStopped else { return }
        if let onGit, paths.contains(where: { Self.gitPaths(root).contains($0) }) {
            gitFacts = Self.lookAtGit(root)
            onGit()
        }
        guard Self.heard(paths, in: root) else { return }
        let home = SaqlumeFolder.home(root)
        let mine = paths.filter { Self.isInside($0, home: home) }
        guard let kept = facts else { return tell(mine) }
        var now = kept
        var changed = Set(mine)
        if mine.contains(where: { kept[$0]?.kind == S_IFDIR || Self.facts(of: $0)?.kind == S_IFDIR }) {
            // A folder's paths changed under it, and an event names only
            // the folder: the whole tracker is looked at.
            now = Self.look(root)
            for (path, found) in now where kept[path] != found { changed.insert(path) }
            for path in kept.keys where now[path] == nil { changed.insert(path) }
        } else {
            for path in mine { now[path] = Self.kept(path, home: home) }
        }
        facts = now
        var news: [String] = []
        for path in changed {
            // Every event of a change told is not news, a second one too;
            // one of a change after it is.
            if let was = told[path] {
                if was.facts == now[path] { continue }
                told[path] = nil
            }
            news.append(path)
        }
        if !news.isEmpty { tell(news) }
    }

    /// Tells of the changed [paths].
    private func tell(_ paths: [String]) {
        let home = SaqlumeFolder.home(root)
        if let onForeign, paths.contains(where: { Self.isForeign($0, home: home) }) { return onForeign() }
        onChange()
    }

    /// Whether [path], in the folder [home], is neither the tracker's nor
    /// the routines': a file of the owner's, or `queues.json`.
    static func isForeign(_ path: String, home: String) -> Bool {
        guard path.hasPrefix(home + "/") else { return false }
        let first = path.dropFirst(home.count + 1).split(separator: "/", maxSplits: 1).first.map(String.init)
        return ![SaqlumeFolder.trackerName, RoutineScan.folderName, ".git"].contains(first)
    }

    private func schedule(every: TimeInterval, took: TimeInterval) {
        looks.append(took)
        if looks.count > Self.looksWeighed { looks.removeFirst() }
        // Weakly: a stopped watch is let go of at once, not at its next look.
        queue.asyncAfter(deadline: .now() + Self.backstopDelay(looks: looks, floor: every)) {
            [weak self] in
            guard let self, !isStopped else { return }
            let started = Date()
            let git = Self.lookAtGit(root)
            if git != gitFacts {
                gitFacts = git
                onGit?()
            }
            let now = Self.look(root)
            let stale = Date(timeIntervalSinceNow: -toldFor)
            told = told.filter { $0.value.at >= stale }
            if let kept = facts, now != kept {
                let at = Date()
                var changed: [String] = []
                for (path, was) in kept where now[path] != was { changed.append(path) }
                for path in now.keys where kept[path] == nil { changed.append(path) }
                for path in changed { told[path] = (now[path], at) }
                facts = now
                tell(changed)
            }
            schedule(every: every, took: Date().timeIntervalSince(started))
        }
    }

    /// The wait before the backstop's next look: at least `floor`, and a
    /// hundred times as long as the shortest of the recent `looks` took, so
    /// that the looks take at most a hundredth of a core however big the
    /// tracker. The shortest, not the last: a look is timed by the clock,
    /// and one kept waiting by a loaded machine took many times its cost,
    /// which would have the backstop wait just when macOS loses events (task
    /// 210, the full check).
    static func backstopDelay(looks: [TimeInterval], floor: TimeInterval) -> TimeInterval {
        max(floor, (looks.min() ?? 0) * 100)
    }

    /// How many recent looks `backstopDelay` weighs.
    static let looksWeighed = 3

    /// What the backstop keeps of a path: its kind, and for a file or a link
    /// its times and size. A folder's own times change with its entries,
    /// which the look sees as paths of their own.
    struct Facts: Equatable {
        var kind: mode_t
        var modified: timespec?
        var changed: timespec?
        var size: off_t?

        static func == (a: Facts, b: Facts) -> Bool {
            a.kind == b.kind && a.size == b.size
                && a.modified?.tv_sec == b.modified?.tv_sec && a.modified?.tv_nsec == b.modified?.tv_nsec
                && a.changed?.tv_sec == b.changed?.tv_sec && a.changed?.tv_nsec == b.changed?.tv_nsec
        }
    }

    /// Now, by the clock the kernel stamps file times with. On Linux that is
    /// the coarse real-time clock, a tick behind `Date()`: a file written
    /// just after a `Date()` was stamped before it, and the first look took
    /// it for older than the start and never told it (task 108). Measured
    /// against the coarse clock, a file changed after it is never earlier; one
    /// changed in the same tick before it counts as changed, which costs a
    /// read and loses nothing.
    static func fileClockNow() -> Date {
        #if os(macOS)
        Date()
        #else
        var now = timespec()
        clock_gettime(CLOCK_REALTIME_COARSE, &now)
        return Date(timeIntervalSince1970: Double(now.tv_sec) + Double(now.tv_nsec) / 1e9)
        #endif
    }

    /// What of the project's git says whether it takes `.saqlume`.
    private static func gitPaths(_ root: String) -> [String] { [root + "/.git", root + "/.gitignore"] }

    private static func lookAtGit(_ root: String) -> [Facts?] { gitPaths(root).map(facts(of:)) }

    /// The facts of `.saqlume` under the project `root` and of every path
    /// under it but the hidden ones, by path; empty when there is none.
    static func look(_ root: String) -> [String: Facts] {
        var found: [String: Facts] = [:]
        let home = SaqlumeFolder.home(root)
        walk(home, home: home, into: &found)
        return found
    }

    /// The paths of `found`, the first look at the project `root`, that
    /// changed since `since`: a file by its change time, a folder by its
    /// own, which its entries coming and going set: the tracker gone since
    /// changed `.saqlume`. With no `.saqlume` found, it when the project
    /// folder changed since: it may have gone after the owner read it (codex
    /// review of task 210, round 3).
    static func changed(_ found: [String: Facts], in root: String, since: Date) -> [String] {
        let after = since.timeIntervalSince1970
        func ctime(_ path: String) -> timespec? {
            var info = stat()
            return lstat(path, &info) == 0 ? info.st_ctimespec : nil
        }
        func isAfter(_ time: timespec?) -> Bool {
            guard let time else { return false }
            return Double(time.tv_sec) + Double(time.tv_nsec) / 1e9 >= after
        }
        guard !found.isEmpty else { return isAfter(ctime(root)) ? [SaqlumeFolder.home(root)] : [] }
        return found.compactMap { path, facts in
            isAfter(facts.changed ?? ctime(path)) ? path : nil
        }
    }

    /// What the look keeps of `path`, a path in the folder `home`: nil when
    /// it leaves it out, or nothing is there.
    static func kept(_ path: String, home: String) -> Facts? {
        var found: [String: Facts] = [:]
        if reads(path, home: home) {
            var info = stat()
            if lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR { return facts(of: path) }
            walk(path, home: home, into: &found)
        }
        return found[path]
    }

    /// Puts the facts of `top`, a path the look keeps, and of every such path
    /// under it into `found`.
    private static func walk(_ top: String, home: String, into found: inout [String: Facts]) {
        guard let facts = facts(of: top) else { return }
        let atomic = TrackerHistory.isAtomicWriteName((top as NSString).lastPathComponent)
        if facts.kind != S_IFDIR, atomic { return }
        found[top] = facts
        let git = home + "/.git"
        guard facts.kind == S_IFDIR, top != git,
            let walk = FileManager.default.enumerator(atPath: top)
        else { return }
        while let relative = walk.nextObject() as? String {
            let path = top + "/" + relative
            let name = (relative as NSString).lastPathComponent
            guard let facts = self.facts(of: path) else { continue }
            let folder = facts.kind == S_IFDIR
            // Only a folder's descendants are skipped: after a file it skips
            // the rest of the file's folder, a task's files after its
            // `.DS_Store`.
            if path == git {
                // `.git` itself counts, as an event of it does; what is in it
                // does not.
                if folder { walk.skipDescendants() }
            } else if name.hasPrefix("."), path != home + "/" + numberFile {
                if folder { walk.skipDescendants() }
                continue
            }
            if !folder, TrackerHistory.isAtomicWriteName(name) { continue }
            found[path] = facts
        }
    }

    /// Whether the look keeps `path`, a path in the folder `home`, as far as
    /// its names tell: not under a hidden name, which the desk's temporary
    /// files and the Finder's take, but for `.git` itself and the tracker's
    /// `.last-number`. An atomic write's file is left out by `walk`, which
    /// knows whether it is a folder.
    static func reads(_ path: String, home: String) -> Bool {
        guard path != home else { return true }
        guard path.hasPrefix(home + "/") else { return false }
        let relative = path.dropFirst(home.count + 1)
        if relative == ".git" || relative == numberFile { return true }
        return !relative.split(separator: "/").contains { $0.hasPrefix(".") }
    }

    /// The tracker's `.last-number`, from `.saqlume`.
    private static let numberFile = SaqlumeFolder.trackerName + "/" + TrackerScan.lastNumberFile

    private static func facts(of path: String) -> Facts? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        let kind = info.st_mode & S_IFMT
        if kind == S_IFDIR { return Facts(kind: kind, modified: nil, changed: nil, size: nil) }
        return Facts(
            kind: kind, modified: info.st_mtimespec, changed: info.st_ctimespec, size: info.st_size)
    }

    /// Whether events at [paths], real paths under the project [root], tell
    /// of a change of `.saqlume`: the folder itself or a path inside it, but
    /// not inside its own `.git/`.
    static func heard(_ paths: [String], in root: String) -> Bool {
        let home = SaqlumeFolder.home(root)
        return paths.contains { isInside($0, home: home) }
    }

    private static func isInside(_ path: String, home: String) -> Bool {
        path == home || (path.hasPrefix(home + "/") && !path.hasPrefix(home + "/.git/"))
    }
}
