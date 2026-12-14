import Darwin
import Foundation

/// The helper's side of the file box (task 149): the requests of
/// `saqlume-run` that a sandbox keeps off the socket, read from
/// `/tmp/saqlume-load-<uid>/` (`LoadRunMailbox` is the wrapper's side). Each
/// request is a connection of its own to the load desk, numbered from a range
/// the socket's counter never reaches, and its lines go through the router
/// as the socket's do — only the desk's three routes of a wrapper.
///
/// Who asks is proved, not said. The first line names the asker's pid and the
/// number of its descriptor of the `.req`; the helper finds that very file
/// (device and inode of its own descriptor) open there with
/// `proc_pidfdinfo`, sees its lock held, and reads the process's identity.
/// While the file is open the process is alive, and its pid is no other's.
/// A request that does not pass is answered `peer_unverified` and its files go.
/// What the proof does not give: a process of the same user may still write
/// into a request's files, as it may on the socket hold a token it did not
/// get (`docs/architecture.md`, «Стол нагрузки»).
///
/// The lock on the `.req` is the connection: tried once a second, it is
/// taken once the asker is gone, `kill -9` included, and then the
/// connection is closed at the desk and the files go. So do they when the
/// asker removed them.
///
/// The helper holds `helper.lock` for as long as it runs. A new helper walks
/// the box at its start: a request an earlier helper answered is told
/// `hello` with this helper's name, the lines before it are of the old
/// generation and are not run — its `take_load_place` would stand in the
/// book beside the repeat the wrapper sends — and only what the wrapper
/// writes after it is. A request no helper answered yet is run from its
/// first line.
///
/// Every file is opened relative to the box's descriptor without following a
/// link and without blocking, so a FIFO put there hangs nobody.
actor LoadMailbox {
    /// Where the box is: `name` in `parent`.
    struct Place: Sendable, Equatable {
        var parent = "/tmp"
        var name = "saqlume-load-\(getuid())"
    }

    /// This helper's name in a `hello`: its pid and when it started.
    static var thisInstance: String {
        let identity = try? DarwinLibprocSystem().processMetadata(pid: getpid())?.identity
        return "\(getpid())-\(identity?.startTime ?? 0)"
    }

    /// The first number of the box's connections: the socket counts from 1.
    static let firstConnection: UInt64 = 1 << 63

    /// Leftovers no live request owns are taken away past this age.
    static let staleAfter: TimeInterval = 60

    /// How often the box is walked while a request is open, and when not.
    static let busyLook: Duration = .milliseconds(250)
    static let idleLook: Duration = .seconds(1)

    private struct Entry {
        let request: Int32
        let answers: Int32
        let connection: UInt64
        let identity: ProcessIdentity
        var offset: off_t = 0
        var pending = Data()
        var events: Task<Void, Never>?
        var triedAt: Date = .distantPast
    }

    private let parent: String
    private let name: String
    private let router: RequestRouter
    private let instance: String
    private var box: Int32 = -1
    private var helperLock: Int32 = -1
    private var entries: [String: Entry] = [:]
    /// Requests whose lines are being run: a walk that comes meanwhile (the
    /// actor lets it in at every `await`) leaves them be, so the lines of
    /// one request are answered in their order.
    private var running: Set<String> = []
    private var nextConnection = LoadMailbox.firstConnection
    private var loop: Task<Void, Never>?
    private var watch: (any DispatchSourceFileSystemObject)?

    init(
        parent: String = "/tmp", name: String = "saqlume-load-\(getuid())", router: RequestRouter,
        instance: String = LoadMailbox.thisInstance
    ) {
        self.parent = parent
        self.name = name
        self.router = router
        self.instance = instance
    }

    /// Takes the box: made if it is not there, used only if it is this
    /// user's alone and no other helper holds it. False when it is not used:
    /// a sandboxed run then goes at once, as before the box.
    @discardableResult
    func start() async -> Bool {
        guard box < 0 else { return true }
        guard let opened = Self.openBox(parent: parent, name: name) else { return false }
        let lock = openat(opened, LoadRunMailbox.helperLockName, O_RDWR | O_CREAT | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600)
        var facts = stat()
        guard lock >= 0, fstat(lock, &facts) == 0, facts.st_mode & S_IFMT == S_IFREG, facts.st_uid == getuid(),
              flock(lock, LOCK_EX | LOCK_NB) == 0
        else {
            if lock >= 0 { close(lock) }
            close(opened)
            return false
        }
        box = opened
        helperLock = lock
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: opened, eventMask: .write)
        source.setEventHandler { [weak self] in
            Task { await self?.walk() }
        }
        source.resume()
        watch = source
        await walk()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let busy = await self.isBusy
                try? await Task.sleep(for: busy ? Self.busyLook : Self.idleLook)
                await self.walk()
            }
        }
        return true
    }

    /// Lets the box go. The requests stay where they are, for the helper that
    /// comes next: their wrappers live on.
    func stop() {
        loop?.cancel()
        loop = nil
        watch?.cancel()
        watch = nil
        for entry in entries.values {
            entry.events?.cancel()
            close(entry.request)
            close(entry.answers)
        }
        entries = [:]
        if helperLock >= 0 { close(helperLock) }
        helperLock = -1
        if box >= 0 { close(box) }
        box = -1
    }

    private var isBusy: Bool { !entries.isEmpty }

    // MARK: - The walk

    /// New requests are taken in, the lines of every open one are run, the
    /// ended ones are closed, and leftovers past their age are taken away.
    func walk() async {
        guard box >= 0 else { return }
        let names = Self.names(in: box)
        let now = Date()
        for name in names where name.hasSuffix(".req") {
            let stem = String(name.dropLast(4))
            if entries[stem] == nil { await admit(stem) }
        }
        for stem in Array(entries.keys) {
            guard var entry = entries[stem] else { continue }
            if now.timeIntervalSince(entry.triedAt) >= 1 {
                entry.triedAt = now
                entries[stem] = entry
                if !Self.exists(box, "\(stem).req") || !Self.exists(box, "\(stem).ans") || !Self.isHeld(entry.request) {
                    await drop(stem)
                    continue
                }
            }
            await run(stem)
        }
        sweep(names, now: now)
    }

    /// A new `.req`: its asker proved, its connection opened, and a `hello`
    /// if an earlier helper answered it.
    private func admit(_ stem: String) async {
        let request = openat(box, "\(stem).req", O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard request >= 0 else { return }
        var facts = stat()
        guard fstat(request, &facts) == 0, facts.st_mode & S_IFMT == S_IFREG, facts.st_uid == getuid() else {
            close(request)
            unlinkat(box, "\(stem).req", 0)
            return
        }
        // Nobody holds it: its wrapper is gone, and the request with it.
        guard Self.isHeld(request) else {
            close(request)
            remove(stem)
            return
        }
        guard let answers = Self.openAnswers(box, stem) else {
            close(request)
            return
        }
        let first = Self.firstLine(of: request)
        guard let first else {
            // The line is written before the file is named `.req`: one with
            // none is no wrapper's.
            close(request)
            close(answers)
            remove(stem)
            return
        }
        guard let identity = Self.asker(of: first, request: request, facts: facts) else {
            Self.write(Self.refusal(first, code: "peer_unverified",
                                    message: "the request's file is not open in the process it names"), to: answers)
            close(request)
            close(answers)
            remove(stem)
            return
        }
        var answerFacts = stat()
        let answeredBefore = fstat(answers, &answerFacts) == 0 && answerFacts.st_size > 0
        let connection = nextConnection
        nextConnection += 1
        router.connectionOpened(connection)
        var entry = Entry(request: request, answers: answers, connection: connection, identity: identity)
        if answeredBefore {
            // The border of the generation: what is in the file now was the
            // earlier helper's to run.
            entry.offset = facts.st_size
            let hello = ServerEventEnvelope.loose(type: "hello", payload: ["helper": .string(instance)])
            Self.write(hello, to: answers)
        }
        entries[stem] = entry
    }

    /// Runs the whole lines written since the last look, in order.
    private func run(_ stem: String) async {
        guard !running.contains(stem), var entry = entries[stem] else { return }
        running.insert(stem)
        defer { running.remove(stem) }
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = pread(entry.request, &chunk, chunk.count, entry.offset)
            guard count > 0 else { break }
            entry.offset += off_t(count)
            entry.pending.append(contentsOf: chunk[0..<count])
        }
        var frames: [Data] = []
        while let end = entry.pending.firstIndex(of: UInt8(ascii: "\n")) {
            frames.append(Data(entry.pending[entry.pending.startIndex..<end]))
            entry.pending = Data(entry.pending[entry.pending.index(after: end)...])
        }
        entries[stem] = entry
        for frame in frames {
            guard let request = try? ProtocolCodec.decodeRequestAllowingUnsupportedVersion(frame) else { continue }
            var payload = request.payload
            for key in ["peer_pid", "peer_fd", "peerPid", "peerFd"] { payload[key] = nil }
            let envelope = RequestEnvelope(
                protocolVersion: request.protocolVersion, requestID: request.requestID, type: request.type, payload: payload)
            let context = RequestContext(callerIdentity: entry.identity, connection: entry.connection)
            let response = await router.handleBoxLine(envelope, context: context)
            guard entries[stem] != nil, let encoded = try? ProtocolCodec.encodeResponse(response) else { return }
            Self.write(encoded, to: entry.answers)
            if request.type == HelperRouteKind.takeLoadPlace.rawValue, response.error == nil,
               let outlet = router.loadEvents(connection: entry.connection) {
                follow(stem, outlet)
            }
        }
    }

    /// The desk's events for the request, each a line of `.ans`; `written`
    /// once the whole line is in the file, so the owner's stop signals only
    /// after its line is there to read.
    private func follow(_ stem: String, _ outlet: LoadEventOutlet) {
        guard var entry = entries[stem] else { return }
        entry.events?.cancel()
        let answers = dup(entry.answers)
        guard answers >= 0 else { return }
        _ = fcntl(answers, F_SETFD, FD_CLOEXEC)
        entry.events = Task.detached {
            defer { close(answers) }
            for await event in outlet.events {
                guard let envelope = LoadPlaceWire.envelope(event),
                      let encoded = try? ProtocolCodec.encodeEvent(envelope)
                else { return }
                guard Self.write(encoded, to: answers) else { return }
                outlet.written(event)
            }
        }
        entries[stem] = entry
    }

    /// The request ended: its connection closed at the desk, its files gone.
    private func drop(_ stem: String) async {
        guard let entry = entries.removeValue(forKey: stem) else { return }
        entry.events?.cancel()
        close(entry.request)
        close(entry.answers)
        remove(stem)
        await router.connectionClosed(entry.connection)
    }

    private func remove(_ stem: String) {
        unlinkat(box, "\(stem).req", 0)
        unlinkat(box, "\(stem).ans", 0)
    }

    /// What no live request owns, past `staleAfter`: a `.req` or `.tmp`
    /// nobody holds, an `.ans` with neither beside it, anything else.
    private func sweep(_ names: [String], now: Date) {
        let present = Set(names)
        for name in names where name != LoadRunMailbox.helperLockName {
            let stem: String
            if name.hasSuffix(".req") || name.hasSuffix(".tmp") || name.hasSuffix(".ans") {
                stem = String(name.dropLast(4))
            } else {
                stem = name
            }
            guard entries[stem] == nil else { continue }
            var facts = stat()
            guard fstatat(box, name, &facts, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
            let age = now.timeIntervalSince1970 - TimeInterval(facts.st_mtimespec.tv_sec)
            guard age >= Self.staleAfter else { continue }
            if name.hasSuffix(".req") || name.hasSuffix(".tmp") {
                let file = openat(box, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
                let held = file >= 0 && facts.st_mode & S_IFMT == S_IFREG && Self.isHeld(file)
                if file >= 0 { close(file) }
                if held { continue }
            } else if name.hasSuffix(".ans"), present.contains("\(stem).req") || present.contains("\(stem).tmp") {
                continue
            }
            if facts.st_mode & S_IFMT == S_IFDIR { continue }
            unlinkat(box, name, 0)
        }
    }

    // MARK: - Files

    private static func openBox(parent: String, name: String) -> Int32? {
        guard let resolved = realpath(parent, nil) else { return nil }
        let path = String(cString: resolved)
        free(resolved)
        let top = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard top >= 0 else { return nil }
        defer { close(top) }
        var facts = stat()
        guard fstat(top, &facts) == 0, LoadRunMailbox.trustedParent(facts) else { return nil }
        if mkdirat(top, name, 0o700) != 0, errno != EEXIST { return nil }
        let box = openat(top, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard box >= 0 else { return nil }
        guard fstat(box, &facts) == 0, LoadRunMailbox.privateFolder(facts) else {
            close(box)
            return nil
        }
        return box
    }

    /// The `.ans` to write into: a regular file of this user's, appended to.
    private static func openAnswers(_ box: Int32, _ stem: String) -> Int32? {
        let answers = openat(box, "\(stem).ans", O_WRONLY | O_APPEND | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard answers >= 0 else { return nil }
        var facts = stat()
        guard fstat(answers, &facts) == 0, facts.st_mode & S_IFMT == S_IFREG, facts.st_uid == getuid() else {
            close(answers)
            return nil
        }
        return answers
    }

    /// Whether somebody holds a lock on the file: the try is let go at once.
    private static func isHeld(_ descriptor: Int32) -> Bool {
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { return errno == EWOULDBLOCK }
        flock(descriptor, LOCK_UN)
        return false
    }

    private static func firstLine(of descriptor: Int32) -> Data? {
        var bytes = [UInt8](repeating: 0, count: 65_536)
        let count = pread(descriptor, &bytes, bytes.count, 0)
        guard count > 0, let end = bytes.prefix(count).firstIndex(of: UInt8(ascii: "\n")) else { return nil }
        return Data(bytes[0..<end])
    }

    /// The asker, if the process its first line names has this very file
    /// open under the descriptor it names, and is this user's.
    private static func asker(of line: Data, request: Int32, facts: stat) -> ProcessIdentity? {
        guard case let .object(fields)? = try? JSONDecoder().decode(JSONValue.self, from: line),
              case let .object(payload)? = fields["payload"],
              case let .number(pidNumber)? = payload["peer_pid"], case let .number(fdNumber)? = payload["peer_fd"],
              pidNumber > 1, pidNumber < Double(Int32.max), fdNumber >= 0, fdNumber < Double(Int32.max),
              pidNumber.rounded() == pidNumber, fdNumber.rounded() == fdNumber
        else { return nil }
        let pid = Int32(pidNumber)
        var info = vnode_fdinfowithpath()
        let read = proc_pidfdinfo(
            pid, Int32(fdNumber), PROC_PIDFDVNODEPATHINFO, &info, Int32(MemoryLayout<vnode_fdinfowithpath>.size))
        guard read == Int32(MemoryLayout<vnode_fdinfowithpath>.size) else { return nil }
        let stat = info.pvip.vip_vi.vi_stat
        guard UInt64(stat.vst_dev) == UInt64(facts.st_dev), stat.vst_ino == facts.st_ino else { return nil }
        guard let identity = try? DarwinLibprocSystem().processMetadata(pid: pid)?.identity,
              identity.uid == getuid()
        else { return nil }
        return identity
    }

    private static func refusal(_ line: Data, code: String, message: String) -> Data {
        var id = ""
        var type = "error"
        if case let .object(fields)? = try? JSONDecoder().decode(JSONValue.self, from: line) {
            if case let .string(found)? = fields["request_id"] { id = found }
            if case let .string(found)? = fields["type"] { type = found }
        }
        let object: JSONValue = .object([
            "protocol_version": .number(Double(SaqlumeCore.protocolVersion)), "request_id": .string(id),
            "type": .string(type), "error": .object(["code": .string(code), "message": .string(message)]),
        ])
        return (try? JSONEncoder().encode(object)) ?? Data()
    }

    /// One line, one write: the wrapper reads whole lines only.
    @discardableResult
    private static func write(_ line: Data, to descriptor: Int32) -> Bool {
        var frame = line
        frame.append(UInt8(ascii: "\n"))
        let written = frame.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
        return written == frame.count
    }

    private static func names(in box: Int32) -> [String] {
        let copy = dup(box)
        guard copy >= 0, let folder = fdopendir(copy) else {
            if copy >= 0 { close(copy) }
            return []
        }
        defer { closedir(folder) }
        rewinddir(folder)
        var found: [String] = []
        while let item = readdir(folder) {
            let name = withUnsafePointer(to: &item.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }
            if name != "." && name != ".." { found.append(name) }
        }
        return found
    }

    private static func exists(_ box: Int32, _ name: String) -> Bool {
        var facts = stat()
        return fstatat(box, name, &facts, AT_SYMLINK_NOFOLLOW) == 0
    }
}

private extension ServerEventEnvelope {
    /// An event line with no route of its own: `hello`.
    static func loose(type: String, payload: [String: JSONValue]) -> Data {
        let object: JSONValue = .object([
            "protocol_version": .number(Double(SaqlumeCore.protocolVersion)), "type": .string(type),
            "payload": .object(payload),
        ])
        return (try? JSONEncoder().encode(object)) ?? Data()
    }
}
