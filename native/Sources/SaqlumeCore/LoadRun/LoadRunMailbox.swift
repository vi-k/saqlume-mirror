import Darwin
import Foundation

/// The wrapper's line to the helper, whichever way it goes: the socket
/// (`LoadRunLine`) or the file box (`LoadRunMailbox`). Both carry the same
/// lines of the protocol.
protocol LoadRunChannel: AnyObject {
    /// What the event loop watches for reading.
    var descriptor: Int32 { get }
    var closed: Bool { get }
    /// How often the loop looks again beside the descriptor's wakes; nil
    /// when the descriptor alone says when there is something to read.
    var lookEvery: Double? { get }
    /// Why a run whose first request was never answered goes at once, when
    /// this line knows better than «no answer».
    var unansweredReason: String? { get }
    /// Sends a request; its id, or nil when the line could not take it, and
    /// is closed then.
    func send(_ type: String, _ payload: [String: JSONValue]) -> String?
    func drain() -> [LoadRunLine.Message]
    func close()
}

extension LoadRunLine: LoadRunChannel {
    var lookEvery: Double? { nil }
    var unansweredReason: String? { nil }
}

/// The file box (task 149): how `saqlume-run` asks the helper where a
/// sandbox keeps it off the socket — Codex's `workspace-write` refuses
/// `connect` to any Unix socket with `EPERM` and lets a program write in
/// `/tmp`. The lines are the socket's, in two files of the box
/// `/tmp/saqlume-load-<uid>/`: the wrapper's requests in `<stem>.req`, the
/// helper's answers and the desk's events in `<stem>.ans`.
///
/// The box is this user's alone, or it is not used: `/tmp` is trusted as
/// the system's sticky folder of root's (or a private folder of this user's),
/// and the box under it, opened relative to it without following a link,
/// must be this user's with no right for anyone else. Every file of it is
/// opened relative to the box, without following a link.
///
/// The helper knows the asker by what only the asker can show: the first
/// line names the wrapper's pid and the number of its descriptor of the
/// `.req`, and the helper finds that very file open in that process
/// (`proc_pidfdinfo`). The wrapper holds `flock` on the `.req` from the
/// moment the file exists until it ends, the kernel letting it go on any
/// end, `kill -9` included: that lock is the connection. Neither file is
/// handed to the command.
///
/// A helper that took the box over from another writes `hello` with its
/// name; heard after an answer of an earlier one, the box tells the client
/// `renewed`, and the client asks again on the same request as after a lost
/// socket.
final class LoadRunMailbox: LoadRunChannel {
    static let helperLockName = "helper.lock"

    let descriptor: Int32
    let lookEvery: Double? = 0.25
    let unansweredReason: String? = "the helper does not read its file box"
    private(set) var closed = false
    private let box: Int32
    private var request: Int32
    private let stem: String
    private let client: String
    private var count = 0
    private var moved = false
    private var pending = Data()
    /// Whether the box has carried an answer: a `hello` after one is a new helper.
    private var heard = false
    private var helper: String?
    private var lookedAt = loadRunNow()

    private init(box: Int32, answers: Int32, request: Int32, stem: String, client: String) {
        self.box = box
        descriptor = answers
        self.request = request
        self.stem = stem
        self.client = client
    }

    deinit {
        close()
    }

    /// A request of this wrapper's in the box: `.ans` made, `.tmp` made and
    /// locked; `send` writes the first line and names it `.req`.
    static func open(
        parent: String, name: String, client: String = "saqlume-run"
    ) throws(LoadRunLine.Failure) -> LoadRunMailbox {
        let box = try openBox(parent: parent, name: name)
        switch helperState(in: box) {
        case .gone:
            Darwin.close(box)
            throw .noHelper
        case .alive, .unknown:
            break
        }
        let stem = "\(getpid())-" + String(format: "%08x", arc4random())
        let answers = openat(box, "\(stem).ans", O_RDONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600)
        guard answers >= 0 else {
            let why = String(cString: strerror(errno))
            Darwin.close(box)
            throw .unreachable("file box: \(why)")
        }
        let request = openat(
            box, "\(stem).tmp", O_RDWR | O_APPEND | O_CREAT | O_EXCL | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600)
        guard request >= 0, flock(request, LOCK_EX | LOCK_NB) == 0 else {
            let why = String(cString: strerror(errno))
            if request >= 0 { Darwin.close(request) }
            unlinkat(box, "\(stem).tmp", 0)
            unlinkat(box, "\(stem).ans", 0)
            Darwin.close(answers)
            Darwin.close(box)
            throw .unreachable("file box: \(why)")
        }
        return LoadRunMailbox(box: box, answers: answers, request: request, stem: stem, client: client)
    }

    func send(_ type: String, _ payload: [String: JSONValue]) -> String? {
        guard !closed else { return nil }
        count += 1
        var payload = payload
        if !moved {
            payload["peer_pid"] = .number(Double(getpid()))
            payload["peer_fd"] = .number(Double(request))
        }
        let envelope = RequestEnvelope(requestID: "\(client)-\(getpid())-\(count)", type: type, payload: payload)
        guard var frame = try? ProtocolCodec.encodeRequest(envelope) else { return nil }
        frame.append(UInt8(ascii: "\n"))
        // One line, one write: the helper reads whole lines only.
        let written = frame.withUnsafeBytes { Darwin.write(request, $0.baseAddress, $0.count) }
        guard written == frame.count else {
            close()
            return nil
        }
        if !moved {
            guard renameat(box, "\(stem).tmp", box, "\(stem).req") == 0 else {
                close()
                return nil
            }
            moved = true
        }
        return envelope.requestID
    }

    func drain() -> [LoadRunLine.Message] {
        guard !closed else { return [] }
        let now = loadRunNow()
        if now - lookedAt >= 1 {
            lookedAt = now
            // The helper took the request away (a request it refused), or
            // is gone: the line is over, as a socket's end.
            if moved && !Self.exists(box, "\(stem).req") || !Self.exists(box, "\(stem).ans")
                || Self.helperState(in: box) == .gone {
                close()
                return []
            }
        }
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = read(descriptor, &chunk, chunk.count)
            if count > 0 {
                pending.append(contentsOf: chunk[0..<count])
                continue
            }
            if count < 0, errno == EINTR { continue }
            break
        }
        var messages: [LoadRunLine.Message] = []
        while let end = pending.firstIndex(of: UInt8(ascii: "\n")) {
            let frame = Data(pending[pending.startIndex..<end])
            pending = Data(pending[pending.index(after: end)...])
            guard let message = LoadRunLine.message(frame) else { continue }
            switch message {
            case let .event(type, payload) where type == "hello":
                let named: String? = if case let .string(name)? = payload["helper"] { name } else { nil }
                if heard, named != helper { messages.append(.renewed) }
                helper = named
            case .answer:
                heard = true
                messages.append(message)
            default:
                messages.append(message)
            }
        }
        return messages
    }

    /// Ends the request: its files go, and the lock with the descriptor.
    func close() {
        guard !closed else { return }
        closed = true
        unlinkat(box, moved ? "\(stem).req" : "\(stem).tmp", 0)
        unlinkat(box, "\(stem).ans", 0)
        Darwin.close(request)
        Darwin.close(descriptor)
        Darwin.close(box)
    }

    // MARK: - The box

    /// The box's folder, opened as a descriptor, made if it is not there.
    private static func openBox(parent: String, name: String) throws(LoadRunLine.Failure) -> Int32 {
        guard let resolved = realpath(parent, nil) else { throw .unsafeBox("\(parent) cannot be found") }
        let path = String(cString: resolved)
        free(resolved)
        let top = Darwin.open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard top >= 0 else { throw .unsafeBox("\(parent) cannot be opened") }
        defer { Darwin.close(top) }
        var facts = stat()
        guard fstat(top, &facts) == 0, trustedParent(facts) else {
            throw .unsafeBox("\(parent) is open to others")
        }
        var box = openat(top, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        if box < 0, errno == ENOENT {
            if mkdirat(top, name, 0o700) != 0, errno != EEXIST {
                throw .unsafeBox("\(name) cannot be made in \(parent)")
            }
            box = openat(top, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard box >= 0 else { throw .unsafeBox("\(name) in \(parent) is no folder of its own") }
        guard fstat(box, &facts) == 0, privateFolder(facts) else {
            Darwin.close(box)
            throw .unsafeBox("\(name) in \(parent) is not this user's alone")
        }
        return box
    }

    /// The system's sticky folder of root's, as `/private/tmp` is, or a
    /// folder of this user's nobody else may write in.
    static func trustedParent(_ facts: stat) -> Bool {
        guard facts.st_mode & S_IFMT == S_IFDIR else { return false }
        let mode = facts.st_mode
        if facts.st_uid == 0 { return mode & S_IWOTH == 0 || mode & S_ISVTX != 0 }
        return facts.st_uid == getuid() && mode & (S_IWGRP | S_IWOTH) == 0
    }

    /// A folder of this user's that nobody else may open.
    static func privateFolder(_ facts: stat) -> Bool {
        facts.st_mode & S_IFMT == S_IFDIR && facts.st_uid == getuid() && facts.st_mode & 0o077 == 0
    }

    enum HelperState: Equatable {
        /// A helper holds `helper.lock`.
        case alive
        /// `helper.lock` is there and nobody holds it: no helper runs.
        case gone
        /// No `helper.lock`: a helper that keeps no box, or none yet.
        case unknown
    }

    /// Whether a helper reads the box: it holds `helper.lock` for as long as
    /// it runs.
    static func helperState(in box: Int32) -> HelperState {
        let lock = openat(box, helperLockName, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard lock >= 0 else { return .unknown }
        defer { Darwin.close(lock) }
        guard flock(lock, LOCK_SH | LOCK_NB) == 0 else { return .alive }
        flock(lock, LOCK_UN)
        return .gone
    }

    private static func exists(_ box: Int32, _ name: String) -> Bool {
        var facts = stat()
        return fstatat(box, name, &facts, AT_SYMLINK_NOFOLLOW) == 0
    }
}
