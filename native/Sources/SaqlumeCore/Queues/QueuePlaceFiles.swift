#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// What a place's file says of who has it: a line of who it is, the place's
/// token, and, once the command runs, `command <pid> <start> <uid>`.
struct QueuePlaceRecord: Equatable, Sendable {
    var label: String
    var token: String
    var command: ProcessIdentity?
    /// What a landing (task 545), or a command with `--waits none`, says of
    /// its place: with no helper, that is how one who waits inside a place
    /// tells a wait from a circle.
    var landing: Landing?

    enum Landing: Equatable, Sendable {
        /// The branch itself is being landed: its holder waits for this queue
        /// of the project, by its folder (`LandingBranch.folder`), or has it.
        case onward(String)
        /// The holder has all it needs, and ends by itself.
        case last

        var text: String {
            switch self {
            case let .onward(queue): "onward \(queue)"
            case .last: "landing"
            }
        }

        init?(text: String) {
            if text == "landing" {
                self = .last
            } else if text.hasPrefix("onward "), text.count > 7 {
                self = .onward(String(text.dropFirst(7)))
            } else {
                return nil
            }
        }
    }

    private static let commandWord = "command "

    init(label: String, token: String, command: ProcessIdentity? = nil, landing: Landing? = nil) {
        self.landing = landing
        self.label = label.split(whereSeparator: \.isNewline).joined(separator: " ")
        self.token = token
        self.command = command
    }

    init?(text: String) {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.count >= 2, !lines[1].isEmpty else { return nil }
        label = lines[0]
        token = lines[1]
        for line in lines.dropFirst(2) {
            if line.hasPrefix(Self.commandWord) {
                command = ProcessIdentity(written: String(line.dropFirst(Self.commandWord.count)))
            } else if let said = Landing(text: line) {
                landing = said
            }
        }
    }

    var text: String {
        "\(label)\n\(token)\n" + (command.map { "\(Self.commandWord)\($0.written)\n" } ?? "")
            + (landing.map { "\($0.text)\n" } ?? "")
    }
}

/// The places of one queue: `/tmp/saqlume-queues-<uid>/<project>/<queue>/1…N`
/// (task 543). Under `/tmp`, where Codex's sandbox lets a command write.
///
/// A place is free when its file's lock can be taken **and** the command
/// written in it is gone: a wrapper killed by `kill -9` takes its lock with it,
/// and the command it ran goes on merging. Unlike a run's place, one that
/// cannot be locked is never handed out without a file.
struct QueuePlaceFiles: LoadPlaceFiles {
    enum Taking {
        case locked(QueuePlaceLock)
        case busy
        /// The file cannot be had, and why: the run is refused.
        case refused(String)
    }

    /// The folder all the queues' places are under, made with 0700.
    let root: String
    /// The folders below it to this queue's.
    let parts: [String]
    /// Whether the process of an identity runs; true where it cannot be told.
    let alive: @Sendable (ProcessIdentity) -> Bool

    static var defaultRoot: String { "/tmp/saqlume-queues-\(getuid())" }

    init(
        project: String, name: String, root: String = QueuePlaceFiles.defaultRoot,
        alive: @escaping @Sendable (ProcessIdentity) -> Bool = QueuePlaceFiles.runs
    ) {
        self.init(project: project, folder: LandingBranch.folder(name), root: root, alive: alive)
    }

    /// The places of the queue whose folder is `folder` (`LandingBranch.folder`).
    init(
        project: String, folder: String, root: String,
        alive: @escaping @Sendable (ProcessIdentity) -> Bool = QueuePlaceFiles.runs
    ) {
        self.root = root
        parts = [RoutineCommandRunner.projectDigest(project), folder]
        self.alive = alive
    }

    var directory: String { ([root] + parts).joined(separator: "/") }

    func path(_ place: Int) -> String { "\(directory)/\(place)" }

    // MARK: - Taking

    /// Takes `place` for `label` under `token`, writing them in its file.
    func take(_ place: Int, label: String, token: String, landing: QueuePlaceRecord.Landing? = nil) -> Taking {
        switch lock(place) {
        case let .locked(lock):
            guard lock.write(QueuePlaceRecord(label: label, token: token, landing: landing)) else {
                return .refused("cannot write \(path(place)): \(Self.reason())")
            }
            return .locked(lock)
        case let other: return other
        }
    }

    /// The lock of `place` with its file as it was; what was in it is the
    /// taker's to write over. For the helper changing the queue, too: with
    /// every place's lock in hand nobody stands in one.
    func lock(_ place: Int) -> Taking {
        if let refusal = prepare() { return .refused(refusal) }
        let path = path(place)
        // The file may be swept from `/tmp` between its opening and its
        // lock: a lock of a file no longer there keeps nobody out.
        for _ in 0..<8 {
            let descriptor = open(path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
            guard descriptor >= 0 else { return .refused("cannot open \(path): \(Self.reason())") }
            guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
                let busy = errno == EWOULDBLOCK
                let reason = Self.reason()
                close(descriptor)
                return busy ? .busy : .refused("cannot lock \(path): \(reason)")
            }
            guard Self.isStill(descriptor, at: path) else {
                close(descriptor)
                continue
            }
            if let command = Self.record(of: descriptor)?.command, alive(command) {
                close(descriptor)
                return .busy
            }
            return .locked(QueuePlaceLock(descriptor: descriptor))
        }
        return .refused("\(path) goes away as soon as it is made")
    }

    // MARK: - Looking

    func probe(_ places: [Int]) -> LoadPlaceProbe {
        guard prepare() == nil else { return .unavailable }
        var free: [Int] = []
        var taken: [LoadTakenPlace] = []
        for place in places.sorted() where place > 0 {
            if case let .locked(lock) = lock(place) {
                lock.letGo()
                free.append(place)
            } else {
                taken.append(LoadTakenPlace(place: place, label: record(place)?.label))
            }
        }
        return LoadPlaceProbe(available: true, free: free, taken: taken)
    }

    /// What the file of `place` says, whoever has it.
    func record(_ place: Int) -> QueuePlaceRecord? {
        let descriptor = open(path(place), O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        return Self.record(of: descriptor)
    }

    /// What the file of the place taken under `token` says; nil when no place
    /// up to `places` is taken under it.
    func taken(under token: String, places: Int) -> QueuePlaceRecord? {
        for place in 1...max(1, places) {
            guard let record = record(place), record.token == token else { continue }
            if case let .locked(lock) = lock(place) {
                lock.letGo()
                continue
            }
            return record
        }
        return nil
    }

    func fileIDs(_ places: [Int]) -> Set<LoadFileID> {
        DirectoryLoadPlaceFiles(directory: directory).fileIDs(places)
    }

    // MARK: - Parts

    /// Makes the folders; why they are not this user's to use when they are
    /// not: `/tmp` is everybody's, and a folder another user made there
    /// first is theirs to change.
    private func prepare() -> String? {
        var folder = root
        for part in [nil] + parts.map(Optional.some) {
            if let part { folder += "/\(part)" }
            if mkdir(folder, 0o700) == 0 { continue }
            guard errno == EEXIST else { return "cannot make \(folder): \(Self.reason())" }
            var info = stat()
            guard lstat(folder, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR else { return "\(folder) is not a folder" }
            guard info.st_uid == getuid() else { return "\(folder) is another user's" }
        }
        return nil
    }

    private static func isStill(_ descriptor: Int32, at path: String) -> Bool {
        var opened = stat()
        var named = stat()
        return fstat(descriptor, &opened) == 0 && lstat(path, &named) == 0
            && opened.st_dev == named.st_dev && opened.st_ino == named.st_ino
    }

    private static func record(of descriptor: Int32) -> QueuePlaceRecord? {
        var buffer = [UInt8](repeating: 0, count: 4096)
        let count = buffer.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress, $0.count, 0) }
        guard count > 0 else { return nil }
        return QueuePlaceRecord(text: String(decoding: buffer.prefix(count), as: UTF8.self))
    }

    static func reason() -> String { String(cString: strerror(errno)) }

    /// Whether the process of `identity` runs. One whose pid is taken and
    /// whose start cannot be read is taken for running: better to wait for a
    /// stranger than to let two in.
    @Sendable static func runs(_ identity: ProcessIdentity) -> Bool {
        guard kill(identity.pid, 0) == 0 || errno == EPERM else { return false }
        guard let found = try? SystemServices.libprocSystem().processMetadata(pid: identity.pid) else { return true }
        return found.identity.startTime == identity.startTime
    }
}

/// A place taken: its lock, held as long as this lives and has not let go.
final class QueuePlaceLock {
    /// How often a holder says its file is in use: macOS sweeps `/tmp` of
    /// what nobody touched for three days, systemd for ten.
    static let touchEvery: Double = 3_600

    private var descriptor: Int32
    private var record: QueuePlaceRecord?

    fileprivate init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    deinit { letGo() }

    fileprivate func write(_ record: QueuePlaceRecord) -> Bool {
        let bytes = Array(record.text.utf8)
        guard descriptor >= 0, bytes.withUnsafeBytes({ pwrite(descriptor, $0.baseAddress, $0.count, 0) }) == bytes.count,
              ftruncate(descriptor, off_t(bytes.count)) == 0
        else { return false }
        self.record = record
        return true
    }

    /// The command of the place runs as `command`: the place is taken till it
    /// ends, whatever becomes of this process.
    @discardableResult
    func runs(_ command: ProcessIdentity) -> Bool {
        guard var record else { return false }
        record.command = command
        return write(record)
    }

    func touch() {
        guard descriptor >= 0 else { return }
        _ = futimens(descriptor, nil)
    }

    /// The command ended, or never began: the place is anybody's.
    func finish() {
        if var record {
            record.command = nil
            _ = write(record)
        }
        letGo()
    }

    /// Lets the lock go and leaves the file as it is. Unlocked outright: a
    /// process that failed to start may have a copy of the descriptor yet, and
    /// closing this one alone would leave the place taken till it is gone.
    func letGo() {
        guard descriptor >= 0 else { return }
        _ = flock(descriptor, LOCK_UN)
        close(descriptor)
        descriptor = -1
    }
}
