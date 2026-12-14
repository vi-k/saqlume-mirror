import Darwin
import Foundation
import os

/// Why a connection to the helper ended with nothing said back.
///
/// Each of these used to be a `continue` or a `break` with no word anywhere,
/// and that silence is what made one loss unexplainable: on 2026-09-11 a
/// session's hooks ran on every event of a minute — the unified log has the
/// twenty processes — and the tracker received none of them. The hook reports
/// what it cannot deliver, but a refusal here is not something it can see: the
/// kernel finishes the handshake on the helper's behalf, so a write into a
/// connection this end is about to drop succeeds.
///
/// A peer that goes away before its answer is written is deliberately not one
/// of these. That is what the hook does on purpose — one line, then close —
/// and a line for each of those would be a line per event.
enum SocketRefusal: String, Sendable {
    /// Sixty-four clients are already being served, and this one is closed
    /// unanswered. The one refusal that can swallow an event whole.
    case atCapacity
    /// `accept` itself failed, which on this path means the process or the
    /// machine has run out of descriptors.
    case acceptFailed
    /// The peer belongs to another account.
    case foreignPeer
    /// A line longer than the frame limit; nothing in it can be trusted to be
    /// a request.
    case frameTooLong
    /// A frame that is not a request this protocol version can read.
    case undecodableFrame
}

/// Where a refusal is said out loud, with a cap so a storm cannot push
/// everything else out of the log.
///
/// Five lines per reason per minute; the first line after a full window says
/// how many refusals it stands for, so a burst is counted even where it is not
/// spelled out. Refusals are rare by nature — an account's own panel and its
/// hooks do not fill sixty-four connections — so the ordinary case is written
/// in full and the cap exists for the pathological one.
final class SocketRefusalLog: @unchecked Sendable {
    static let shared = SocketRefusalLog()

    private struct Window {
        var startedAt: Date
        var written: Int
        var suppressed: Int
    }

    private let lock = NSLock()
    private let window: TimeInterval
    private let burst: Int
    private let now: @Sendable () -> Date
    private let write: @Sendable (SocketRefusal, Int) -> Void
    private var windows: [SocketRefusal: Window] = [:]

    private static let log = Logger(subsystem: "com.saqlume.Saqlume", category: "ipc")

    init(
        window: TimeInterval = 60,
        burst: Int = 5,
        now: @escaping @Sendable () -> Date = Date.init,
        write: @escaping @Sendable (SocketRefusal, Int) -> Void = { refusal, count in
            SocketRefusalLog.log.error(
                """
                connection refused: \(refusal.rawValue, privacy: .public) \
                count=\(count, privacy: .public)
                """
            )
        }
    ) {
        self.window = max(window, 0)
        self.burst = max(burst, 1)
        self.now = now
        self.write = write
    }

    func record(_ refusal: SocketRefusal) {
        let moment = now()
        let count: Int? = lock.withLock {
            guard var current = windows[refusal],
                  moment.timeIntervalSince(current.startedAt) < window else {
                let carried = windows[refusal]?.suppressed ?? 0
                windows[refusal] = Window(startedAt: moment, written: 1, suppressed: 0)
                return carried + 1
            }
            guard current.written < burst else {
                current.suppressed += 1
                windows[refusal] = current
                return nil
            }
            current.written += 1
            windows[refusal] = current
            return 1
        }
        guard let count else { return }
        write(refusal, count)
    }
}

enum UnixSocketServerError: Error, Equatable, Sendable {
    case socketAlreadyActive
    case pathOccupied
    case pathTooLong
    case systemCall(Int32)
    case drainTimedOut
}

struct UnixSocketServerLifecycleHooks: Sendable {
    let afterStaleProbeBeforeRemoval: @Sendable () throws -> Void
    let onDrainStarted: @Sendable () async -> Void

    init(
        afterStaleProbeBeforeRemoval: @escaping @Sendable () throws -> Void = {},
        onDrainStarted: @escaping @Sendable () async -> Void = {}
    ) {
        self.afterStaleProbeBeforeRemoval = afterStaleProbeBeforeRemoval
        self.onDrainStarted = onDrainStarted
    }
}

actor UnixSocketServer {
    private nonisolated static let maximumLineByteCount = 1_048_576
    private nonisolated static let log = Logger(subsystem: "com.saqlume.Saqlume", category: "ipc")
    private let socketURL: URL
    private let router: RequestRouter
    private let peerCredentials: PeerCredentials
    private let lifecycleHooks: UnixSocketServerLifecycleHooks
    private let expectedUID: uid_t
    private let drainTimeout: TimeInterval
    private let cancellationTimeout: TimeInterval
    private let clients: SocketClientRegistry
    private let reportRefusal: @Sendable (SocketRefusal) -> Void
    /// How long a request may take, from its line read to its answer written,
    /// before it is named in the journal. On 2026-10-20 the window's line stood
    /// for thirty seconds and nothing said behind which route; the window's
    /// own patience is thirty seconds, and an ordinary route answers in
    /// milliseconds.
    static let defaultSlowRouteThreshold: Duration = .seconds(2)
    private let slowRouteThreshold: Duration
    private var listeningDescriptor: Int32?
    private var socketIdentity: SocketIdentity?
    private var acceptTask: Task<Void, Never>?
    private var lifecycleLock: SocketLifecycleLock?

    init(
        socketURL: URL,
        router: RequestRouter,
        peerCredentials: PeerCredentials = .system,
        clientCapacity: Int = SocketClientRegistry.defaultCapacity,
        reportRefusal: @escaping @Sendable (SocketRefusal) -> Void = {
            SocketRefusalLog.shared.record($0)
        },
        slowRouteThreshold: Duration = UnixSocketServer.defaultSlowRouteThreshold
    ) {
        self.slowRouteThreshold = slowRouteThreshold
        self.socketURL = socketURL
        self.router = router
        self.peerCredentials = peerCredentials
        clients = SocketClientRegistry(capacity: clientCapacity)
        self.reportRefusal = reportRefusal
        lifecycleHooks = UnixSocketServerLifecycleHooks()
        expectedUID = getuid()
        drainTimeout = 5
        cancellationTimeout = 2
    }

    init(
        socketURL: URL,
        router: RequestRouter,
        peerCredentials: PeerCredentials = .system,
        lifecycleHooks: UnixSocketServerLifecycleHooks,
        drainTimeout: TimeInterval = 5,
        cancellationTimeout: TimeInterval = 2,
        clientCapacity: Int = SocketClientRegistry.defaultCapacity,
        reportRefusal: @escaping @Sendable (SocketRefusal) -> Void = {
            SocketRefusalLog.shared.record($0)
        },
        slowRouteThreshold: Duration = UnixSocketServer.defaultSlowRouteThreshold
    ) {
        self.slowRouteThreshold = slowRouteThreshold
        self.socketURL = socketURL
        self.router = router
        self.peerCredentials = peerCredentials
        clients = SocketClientRegistry(capacity: clientCapacity)
        self.reportRefusal = reportRefusal
        self.lifecycleHooks = lifecycleHooks
        expectedUID = getuid()
        self.drainTimeout = max(drainTimeout, 0)
        self.cancellationTimeout = max(cancellationTimeout, 0)
    }

    deinit {
        acceptTask?.cancel()
        if let descriptor = listeningDescriptor {
            Darwin.shutdown(descriptor, SHUT_RDWR)
            Darwin.close(descriptor)
        }
        if let socketIdentity {
            Self.removeSocketIfOwned(path: socketURL.path, identity: socketIdentity)
        }
        lifecycleLock?.release()
    }

    func start() async throws {
        guard listeningDescriptor == nil else { return }
        let lifecycleLock = try SocketLifecycleLock.acquire(
            path: socketURL.path + ".lock"
        )
        do {
            try await startHoldingLifecycleLock(lifecycleLock)
        } catch {
            lifecycleLock.release()
            throw error
        }
    }

    private func startHoldingLifecycleLock(_ acquiredLock: SocketLifecycleLock) async throws {
        await clients.beginAccepting()
        try Self.prepareSocketPath(socketURL.path, hooks: lifecycleHooks)

        let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw Self.systemCallError() }
        var didBind = false
        var boundIdentity: SocketIdentity?
        do {
            var address = try Self.socketAddress(path: socketURL.path)
            let bindResult = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(descriptor, $0, Self.socketAddressLength(path: socketURL.path))
                }
            }
            guard bindResult == 0 else { throw Self.systemCallError() }
            didBind = true
            boundIdentity = try Self.identity(of: socketURL.path)
            guard chmod(socketURL.path, 0o600) == 0 else { throw Self.systemCallError() }
            // The kernel's longest queue, not sixteen: thirty peers connecting
            // in one millisecond, a hook from each session at once, found
            // fourteen of them refused on 2026-11-06, and a refused hook's
            // event is lost.
            guard Darwin.listen(descriptor, SOMAXCONN) == 0 else { throw Self.systemCallError() }
            guard fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK) == 0 else {
                throw Self.systemCallError()
            }
        } catch {
            Darwin.close(descriptor)
            if didBind, let boundIdentity {
                Self.removeSocketIfOwned(path: socketURL.path, identity: boundIdentity)
            }
            throw error
        }

        listeningDescriptor = descriptor
        socketIdentity = boundIdentity
        lifecycleLock = acquiredLock
        let router = router
        let credentials = peerCredentials
        let uid = expectedUID
        let clients = clients
        let report = reportRefusal
        let threshold = slowRouteThreshold
        acceptTask = Task.detached(priority: .userInitiated) {
            await Self.acceptConnections(
                on: descriptor,
                router: router,
                peerCredentials: credentials,
                expectedUID: uid,
                clients: clients,
                slowRouteThreshold: threshold,
                report: report
            )
        }
    }

    func stop() async throws {
        let stoppingAcceptTask = acceptTask
        stoppingAcceptTask?.cancel()
        acceptTask = nil
        // Closed only once the accept loop is gone: its wait for the next
        // peer watches this descriptor, and a number closed under a watch
        // may be handed to another file first.
        await stoppingAcceptTask?.value
        if let descriptor = listeningDescriptor {
            Darwin.shutdown(descriptor, SHUT_RDWR)
            Darwin.close(descriptor)
            listeningDescriptor = nil
        }
        await lifecycleHooks.onDrainStarted()
        await clients.stopInput()
        // The socket file and the lifecycle lock belong to this process either way:
        // a drain that times out still ends the server, and leaving them behind
        // leaves a dead process's socket in the filesystem.
        defer {
            if let socketIdentity {
                Self.removeSocketIfOwned(path: socketURL.path, identity: socketIdentity)
                self.socketIdentity = nil
            }
            lifecycleLock?.release()
            lifecycleLock = nil
        }
        if !(await waitForClients(timeout: drainTimeout)) {
            await clients.cancelAll()
            guard await waitForClients(timeout: cancellationTimeout) else {
                throw UnixSocketServerError.drainTimedOut
            }
        }
    }

    private func waitForClients(timeout: TimeInterval) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(timeout)
        while await clients.hasActiveClients() {
            if Task.isCancelled || ContinuousClock.now >= deadline { return false }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return true
    }

    enum AcceptFailure: Equatable, Sendable {
        /// Nobody is waiting to be let in: wait until somebody is.
        case wait
        case retry
        case backOff
        case fatal
    }

    nonisolated static func acceptFailure(for code: Int32) -> AcceptFailure {
        switch code {
        case EAGAIN:
            .wait
        case EINTR, ECONNABORTED:
            .retry
        case EMFILE, ENFILE, ENOBUFS, ENOMEM:
            .backOff
        default:
            .fatal
        }
    }

    private nonisolated static func acceptConnections(
        on descriptor: Int32,
        router: RequestRouter,
        peerCredentials: PeerCredentials,
        expectedUID: uid_t,
        clients: SocketClientRegistry,
        slowRouteThreshold: Duration,
        report: @escaping @Sendable (SocketRefusal) -> Void
    ) async {
        while !Task.isCancelled {
            let client = Darwin.accept(descriptor, nil, nil)
            guard client >= 0 else {
                switch acceptFailure(for: errno) {
                case .wait:
                    // A blocking `accept` held a thread of the pool for the
                    // life of the helper; this waits as a suspended task, and
                    // the stop that cancels it ends the wait.
                    await DescriptorWait(descriptor, until: .readable).waitUnlessCancelled()
                    continue
                case .retry:
                    continue
                case .backOff:
                    // Descriptor and buffer exhaustion is temporary. Ending the loop
                    // would leave the socket listening with nobody accepting, so the
                    // UI would connect into the backlog and hang there.
                    report(.acceptFailed)
                    try? await Task.sleep(for: .milliseconds(100))
                    continue
                case .fatal:
                    return
                }
            }
            let clientID: UInt64
            let release = ConnectionRelease()
            switch await clients.register(client, release: release) {
            case let .accepted(id):
                clientID = id
            case .atCapacity:
                // The kernel completed this handshake while the accept loop was
                // busy, so whoever is on the other end believes it is talking to
                // the helper — and a hook, which writes one line and leaves,
                // never learns otherwise. Saying it here is the only place the
                // loss exists.
                report(.atCapacity)
                Darwin.close(client)
                continue
            case .stopped:
                Darwin.close(client)
                return
            }
            let task = Task.detached {
                await handleClient(
                    client,
                    id: clientID,
                    router: router,
                    peerCredentials: peerCredentials,
                    expectedUID: expectedUID,
                    slowRouteThreshold: slowRouteThreshold,
                    release: release,
                    report: report
                )
                await clients.remove(clientID)
                Darwin.close(client)
            }
            await clients.attach(task, to: clientID)
        }
    }

    /// Waits until the peer has something to read — a line, its end, or the
    /// shutdown a stop gives every connection — without holding a thread.
    ///
    /// The read that follows then returns at once. A blocking `read` alone
    /// held one thread of the cooperative pool for every connection waiting
    /// for its peer's next line, and on 2026-11-06 as many peers as the Mac has
    /// cores, each waiting for an answer, held them all: nothing in the helper
    /// ran, the answers they waited for included, until they gave up.
    ///
    /// Not cut short by cancellation: a stop reaches a waiting connection
    /// through the shutdown it gives every descriptor.
    private nonisolated static func untilReadable(_ descriptor: Int32) async {
        await DescriptorWait(descriptor, until: .readable).wait()
    }

    private nonisolated static func handleClient(
        _ descriptor: Int32,
        id connectionID: UInt64,
        router: RequestRouter,
        peerCredentials: PeerCredentials,
        expectedUID: uid_t,
        slowRouteThreshold: Duration,
        release: ConnectionRelease,
        report: @escaping @Sendable (SocketRefusal) -> Void
    ) async {
        var noSigPipe: Int32 = 1
        _ = setsockopt(
            descriptor,
            SOL_SOCKET,
            SO_NOSIGPIPE,
            &noSigPipe,
            socklen_t(MemoryLayout<Int32>.size)
        )
        // Nothing here blocks on the peer: reads and writes wait for the
        // descriptor to be ready, as suspended tasks, not as held threads.
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        // Writable from the first free byte. The mark is 2048 bytes by
        // default, and a peer whose receive buffer is smaller never makes
        // that much room: a write waiting for the mark waited for ever, where
        // a blocking one had gone on a byte at a time.
        var lowWater: Int32 = 1
        _ = setsockopt(
            descriptor,
            SOL_SOCKET,
            SO_SNDLOWAT,
            &lowWater,
            socklen_t(MemoryLayout<Int32>.size)
        )
        guard (try? peerCredentials.uid(for: descriptor)) == expectedUID else {
            report(.foreignPeer)
            return
        }
        // Read once, here, beside the uid check, for every request this
        // connection carries — pid and start time together, at once, since the
        // pid alone can pass to another process while the connection lives. A
        // peer the kernel cannot name is still answered: the route that needs
        // the caller decides what a missing one means, and none of the owner's
        // locks opens to it. Until 2026-10-21 that went unsaid, and such a
        // peer passed the locks as a request from no socket would.
        let context: RequestContext
        do {
            context = RequestContext(
                callerIdentity: try peerCredentials.identity(for: descriptor), connection: connectionID)
        } catch {
            log.notice("peer not named: \(String(describing: error), privacy: .public)")
            context = RequestContext.unknown.on(connection: connectionID)
        }
        // Before the first request is read, so the load desk takes no request
        // of a connection it was not told of; and told of its end on every
        // way out of the loop below.
        router.connectionOpened(connectionID)

        let writer = SocketLineWriter(descriptor: descriptor)
        let aside = RoutesOutOfLine()
        var eventTasks: [Task<Void, Never>] = []
        // The load desk's events, one stream at a time: a second
        // `take_load_place` on the connection ends the first stream, and its
        // task with it.
        var loadTasks: [Task<Void, Never>] = []
        var framer = BoundedJSONLFramer(maximumLineByteCount: maximumLineByteCount)
        var buffer = [UInt8](repeating: 0, count: 8_192)
        // Said after the answer is written, so the journal never delays it;
        // and said when it could not be, as the window had left the line by
        // then: that is the route it gave up on.
        @Sendable func noteIfSlow(
            _ request: RequestEnvelope,
            since readAt: ContinuousClock.Instant,
            timing: RouteTiming,
            outOfLine: Bool,
            answered: Bool
        ) async {
            let took = ContinuousClock.now - readAt
            guard took >= slowRouteThreshold else { return }
            await router.noteSlowRoute(SlowRoute(
                type: request.type,
                took: took,
                outOfLine: outOfLine,
                waited: timing.enteredAt.map { $0 - readAt },
                answered: answered
            ))
        }
        connectionLoop: while true {
            await untilReadable(descriptor)
            let count = buffer.withUnsafeMutableBytes {
                Darwin.read(descriptor, $0.baseAddress, $0.count)
            }
            if count < 0, errno == EAGAIN || errno == EINTR { continue }
            guard count > 0 else { break }
            let received = buffer.prefix(count)

            for byte in received {
                let line: Data?
                do {
                    line = try framer.append(byte)
                } catch {
                    report(.frameTooLong)
                    break connectionLoop
                }
                guard let line else { continue }
                let readAt = ContinuousClock.now
                guard !line.isEmpty,
                      let request = try? ProtocolCodec.decodeRequestAllowingUnsupportedVersion(line)
                else {
                    report(.undecodableFrame)
                    break connectionLoop
                }
                if request.protocolVersion == SaqlumeCore.protocolVersion,
                   HelperRouteKind(rawValue: request.type)?.leavesTheLine == true {
                    await aside.start {
                        let timing = RouteTiming()
                        let response = await RouteTiming.$current.withValue(timing) {
                            await router.handle(request, context: context)
                        }
                        guard var encoded = try? ProtocolCodec.encodeResponse(response) else {
                            return
                        }
                        encoded.append(0x0A)
                        let written = await writer.write(encoded)
                        await noteIfSlow(
                            request, since: readAt, timing: timing,
                            outOfLine: true, answered: written
                        )
                    }
                    continue
                }
                let timing = RouteTiming()
                // A task of its own, so the connection can stop waiting for it
                // once its peer is gone; a hook's event, written by a peer that
                // never waits, is still delivered to the end.
                let route = Task {
                    await RouteTiming.$current.withValue(timing) {
                        await router.handle(request, context: context)
                    }
                }
                let answered = await withTaskCancellationHandler {
                    await release.value(of: route)
                } onCancel: {
                    if !release.isReleased { route.cancel() }
                }
                guard let response = answered else {
                    Task {
                        _ = await route.value
                        await noteIfSlow(
                            request, since: readAt, timing: timing,
                            outOfLine: false, answered: false
                        )
                    }
                    break connectionLoop
                }
                let subscribes = request.protocolVersion == SaqlumeCore.protocolVersion
                    && request.type == "subscribe_snapshots"
                    && response.error == nil
                    && eventTasks.isEmpty
                // Both streams are opened before `subscribed` is written, so an
                // event sent the moment the peer reads it is already on its way.
                let streams = subscribes
                    ? [await router.snapshotEvents(), await router.appCallEvents()]
                    : []
                // The desk made the request and its stream in one call; what
                // it told the stream before this answer is written waits in
                // the stream's buffer and goes after the answer, in order.
                let load = request.protocolVersion == SaqlumeCore.protocolVersion
                    && request.type == HelperRouteKind.takeLoadPlace.rawValue
                    && response.error == nil
                    ? router.loadEvents(connection: connectionID)
                    : nil
                guard var encoded = try? ProtocolCodec.encodeResponse(response) else {
                    break connectionLoop
                }
                encoded.append(0x0A)
                let written = await writer.write(encoded)
                await noteIfSlow(
                    request, since: readAt, timing: timing,
                    outOfLine: false, answered: written
                )
                guard written else { break connectionLoop }
                // One task per stream, both through the one writer: it writes a
                // whole line at a time, so a call and a snapshot never interleave
                // on the wire, and neither stream waits on the other's buffer.
                for events in streams {
                    eventTasks.append(Task {
                        for await event in events {
                            guard var encoded = try? ProtocolCodec.encodeEvent(event) else { return }
                            encoded.append(0x0A)
                            guard await writer.write(encoded) else { return }
                        }
                    })
                }
                if let load {
                    loadTasks.append(Task {
                        for await event in load.events {
                            guard let envelope = LoadPlaceWire.envelope(event),
                                  var encoded = try? ProtocolCodec.encodeEvent(envelope)
                            else { return }
                            encoded.append(0x0A)
                            guard await writer.write(encoded) else { return }
                            load.written(event)
                        }
                    })
                }
            }
        }
        // At once, before the routes aside are waited for: a wrapper's place
        // goes to the next in line the moment its connection ends, and the
        // desk drops a request whose route is answered only after this.
        await router.connectionClosed(connectionID)
        // Before the descriptor is closed by the caller: an answer written after
        // that would go into whatever the number was handed to next. The routes
        // aside are tasks of their own, so the stop that cancels this
        // connection cancels them too: one waiting for the window or the owner
        // would hold the stop past its deadline. A peer that only closed its
        // end is still waited for — it may have shut down only its writing,
        // and macOS tells the two apart by nothing a read or a poll can see —
        // until the registry runs out of places and lets it go.
        let routesAside = Task { await aside.waitForAll() }
        await withTaskCancellationHandler {
            _ = await release.value(of: routesAside)
        } onCancel: {
            Task { await aside.cancelAll() }
        }
        for task in eventTasks + loadTasks { task.cancel() }
        for task in eventTasks + loadTasks { await task.value }
        // A route let go may still be running; its answer must not reach the
        // number this descriptor is handed to next.
        await writer.seal()
    }

    private nonisolated static func prepareSocketPath(
        _ path: String,
        hooks: UnixSocketServerLifecycleHooks
    ) throws {
        var status = stat()
        guard lstat(path, &status) == 0 else {
            if errno == ENOENT { return }
            throw systemCallError()
        }
        guard status.st_mode & S_IFMT == S_IFSOCK else {
            throw UnixSocketServerError.pathOccupied
        }
        let staleIdentity = SocketIdentity(device: status.st_dev, inode: status.st_ino)

        let probe = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard probe >= 0 else { throw systemCallError() }
        defer { Darwin.close(probe) }
        var address = try socketAddress(path: path)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(probe, $0, socketAddressLength(path: path))
            }
        }
        if result == 0 { throw UnixSocketServerError.socketAlreadyActive }
        guard errno == ECONNREFUSED else { throw systemCallError() }
        try hooks.afterStaleProbeBeforeRemoval()
        try removeStaleSocketIfUnchanged(path: path, identity: staleIdentity)
    }

    private nonisolated static func removeStaleSocketIfUnchanged(
        path: String,
        identity: SocketIdentity
    ) throws {
        var status = stat()
        guard lstat(path, &status) == 0 else {
            if errno == ENOENT { return }
            throw systemCallError()
        }
        let currentIdentity = SocketIdentity(device: status.st_dev, inode: status.st_ino)
        guard currentIdentity == identity else {
            throw UnixSocketServerError.socketAlreadyActive
        }
        guard unlink(path) == 0 else { throw systemCallError() }
    }

    private nonisolated static func identity(of path: String) throws -> SocketIdentity {
        var status = stat()
        guard lstat(path, &status) == 0 else { throw systemCallError() }
        return SocketIdentity(device: status.st_dev, inode: status.st_ino)
    }

    private nonisolated static func removeSocketIfOwned(
        path: String,
        identity: SocketIdentity
    ) {
        guard (try? self.identity(of: path)) == identity else { return }
        _ = unlink(path)
    }

    private nonisolated static func socketAddress(path: String) throws -> sockaddr_un {
        guard path.utf8.count < MemoryLayout.size(ofValue: sockaddr_un().sun_path) else {
            throw UnixSocketServerError.pathTooLong
        }
        var address = sockaddr_un()
        address.sun_len = UInt8(socketAddressLength(path: path))
        address.sun_family = sa_family_t(AF_UNIX)
        let pathCapacity = MemoryLayout.size(ofValue: address.sun_path)
        path.withCString { pathPointer in
            withUnsafeMutablePointer(to: &address.sun_path) { sunPath in
                sunPath.withMemoryRebound(to: CChar.self, capacity: pathCapacity) {
                    _ = strlcpy($0, pathPointer, pathCapacity)
                }
            }
        }
        return address
    }

    private nonisolated static func socketAddressLength(path: String) -> socklen_t {
        socklen_t(MemoryLayout.offset(of: \sockaddr_un.sun_path)! + path.utf8.count + 1)
    }

    private nonisolated static func systemCallError() -> UnixSocketServerError {
        .systemCall(errno)
    }
}

enum JSONLFramingError: Error, Equatable, Sendable {
    case lineTooLong
}

struct BoundedJSONLFramer: Sendable {
    private let maximumLineByteCount: Int
    private var buffer = Data()

    init(maximumLineByteCount: Int) {
        self.maximumLineByteCount = maximumLineByteCount
    }

    var bufferedByteCount: Int {
        buffer.count
    }

    mutating func append(_ byte: UInt8) throws -> Data? {
        if byte == 0x0A {
            let line = buffer
            buffer.removeAll(keepingCapacity: true)
            return line
        }
        guard buffer.count < maximumLineByteCount else {
            throw JSONLFramingError.lineTooLong
        }
        buffer.append(byte)
        return nil
    }
}

private struct SocketIdentity: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t
}

private final class SocketLifecycleLock: @unchecked Sendable {
    private let stateLock = NSLock()
    private var descriptor: Int32?

    private init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    deinit {
        release()
    }

    static func acquire(path: String) throws -> SocketLifecycleLock {
        let descriptor = Darwin.open(
            path,
            O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW,
            mode_t(0o600)
        )
        guard descriptor >= 0 else { throw UnixSocketServerError.systemCall(errno) }
        guard fchmod(descriptor, 0o600) == 0 else {
            let error = errno
            Darwin.close(descriptor)
            throw UnixSocketServerError.systemCall(error)
        }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            let error = errno
            Darwin.close(descriptor)
            if error == EWOULDBLOCK || error == EAGAIN {
                throw UnixSocketServerError.socketAlreadyActive
            }
            throw UnixSocketServerError.systemCall(error)
        }
        return SocketLifecycleLock(descriptor: descriptor)
    }

    func release() {
        stateLock.lock()
        let descriptor = descriptor
        self.descriptor = nil
        stateLock.unlock()
        if let descriptor {
            _ = flock(descriptor, LOCK_UN)
            Darwin.close(descriptor)
        }
    }
}

/// The routes of one connection that are being answered outside its line.
///
/// Only the running ones are held, so a panel that asks every few seconds for a
/// day does not leave a day of finished tasks behind it.
private actor RoutesOutOfLine {
    private var running: [UInt64: Task<Void, Never>] = [:]
    private var nextID: UInt64 = 0

    func start(_ work: @escaping @Sendable () async -> Void) {
        let id = nextID
        nextID += 1
        running[id] = Task {
            await work()
            await self.finish(id)
        }
    }

    func waitForAll() async {
        while let task = running.values.first {
            await task.value
        }
    }

    func cancelAll() {
        for task in running.values { task.cancel() }
    }

    private func finish(_ id: UInt64) {
        running[id] = nil
    }
}

/// Lets a connection stop waiting for its routes once its peer is gone.
///
/// On 2026-11-04 the machine's power budget fell to two watts, one sampling
/// cycle held the daemon for eighty-four seconds and lasted eleven minutes,
/// and every route waited behind it. The window gave up on each after thirty
/// seconds and `saqlume-mcp` after two, but the connection stayed until its
/// route was answered, and by 17:44 the sixty-four places all held questions
/// nobody waited for: every new peer was closed unanswered for nine minutes.
/// Released, the connection closes and frees its place; the routes go on to
/// their end, so a hook's event, whose writer never waits, still arrives.
final class ConnectionRelease: @unchecked Sendable {
    private let lock = NSLock()
    private var released = false
    private var waiters: [UInt64: @Sendable () -> Void] = [:]
    private var nextID: UInt64 = 0

    var isReleased: Bool {
        lock.withLock { released }
    }

    func release() {
        let pending: [@Sendable () -> Void] = lock.withLock {
            guard !released else { return [] }
            released = true
            defer { waiters.removeAll() }
            return Array(waiters.values)
        }
        pending.forEach { $0() }
    }

    /// The task's value, or `nil` once the connection is released first. The
    /// task itself is left running either way.
    func value<T: Sendable>(of task: Task<T, Never>) async -> T? {
        await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
            let once = ResumeOnce(continuation)
            let id: UInt64? = lock.withLock {
                guard !released else { return nil }
                let id = nextID
                nextID &+= 1
                waiters[id] = { once.resume(nil) }
                return id
            }
            guard let id else {
                once.resume(nil)
                return
            }
            Task {
                let value = await task.value
                self.forget(id)
                once.resume(value)
            }
        }
    }

    private func forget(_ id: UInt64) {
        lock.withLock { _ = waiters.removeValue(forKey: id) }
    }
}

private final class ResumeOnce<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?

    init(_ continuation: CheckedContinuation<T, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: T) {
        let waiting: CheckedContinuation<T, Never>? = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume(returning: value)
    }
}

/// One wait for a descriptor to be readable or writable, which anyone may cut
/// short — the task's cancellation, or a writer being sealed.
///
/// The source is made when the wait begins and resumes the waiter only from
/// its cancel handler, so once `wait` returns, the descriptor may be closed.
final class DescriptorWait: @unchecked Sendable {
    enum Readiness { case readable, writable }

    private static let queue = DispatchQueue(label: "com.saqlume.socket.readiness")

    private let descriptor: Int32
    private let readiness: Readiness
    private let lock = NSLock()
    private var source: DispatchSourceProtocol?
    private var cut = false

    init(_ descriptor: Int32, until readiness: Readiness) {
        self.descriptor = descriptor
        self.readiness = readiness
    }

    /// Returns once the descriptor is ready, or at once if cut short before.
    func wait() async {
        await withCheckedContinuation { (ready: CheckedContinuation<Void, Never>) in
            let source: DispatchSourceProtocol = switch readiness {
            case .readable: DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: Self.queue)
            case .writable: DispatchSource.makeWriteSource(fileDescriptor: descriptor, queue: Self.queue)
            }
            source.setEventHandler { source.cancel() }
            source.setCancelHandler { ready.resume() }
            let alreadyCut = lock.withLock {
                self.source = source
                return cut
            }
            source.resume()
            if alreadyCut { source.cancel() }
        }
    }

    func cutShort() {
        let source: DispatchSourceProtocol? = lock.withLock {
            cut = true
            return self.source
        }
        source?.cancel()
    }

    /// `wait`, cut short by the cancellation of the task waiting.
    func waitUnlessCancelled() async {
        await withTaskCancellationHandler {
            await wait()
        } onCancel: {
            cutShort()
        }
    }
}

/// Writes whole lines to one peer, one line at a time, without holding a
/// thread while the peer's buffer is full.
///
/// The descriptor is non-blocking: what does not fit waits for room as a
/// suspended task. A blocking `write` held a thread of the cooperative pool
/// for as long as its peer did not read, and as many such peers as there are
/// cores stop the helper whole, as the readers did on 2026-11-06.
///
/// Lines go out in the order `write` was called, each whole: the next waits
/// for the one before. A line cut off in the middle — its caller cancelled, the
/// writer sealed — leaves the wire unreadable, so nothing is written after it.
private actor SocketLineWriter {
    private let descriptor: Int32

    private var sealed = false
    private var broken = false
    private var last: Task<Bool, Never>?
    private var pending: DescriptorWait?

    init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    /// No line is written after this: the descriptor is about to be closed.
    /// Returns once no write touches it any more.
    func seal() async {
        sealed = true
        pending?.cutShort()
        _ = await last?.value
    }

    func write(_ data: Data) async -> Bool {
        let previous = last
        let line = Task { [self] in
            _ = await previous?.value
            return await self.send(data)
        }
        last = line
        return await withTaskCancellationHandler {
            await line.value
        } onCancel: {
            line.cancel()
        }
    }

    private func send(_ data: Data) async -> Bool {
        guard !sealed, !broken, !Task.isCancelled else { return false }
        var offset = 0
        while offset < data.count {
            let count = data.withUnsafeBytes { bytes in
                Darwin.write(descriptor, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
            }
            if count > 0 {
                offset += count
                continue
            }
            let code = errno
            if count < 0, code == EINTR { continue }
            guard count < 0, code == EAGAIN else {
                broken = true
                return false
            }
            let wait = DescriptorWait(descriptor, until: .writable)
            pending = wait
            await wait.waitUnlessCancelled()
            pending = nil
            guard !sealed, !Task.isCancelled else {
                if offset > 0 { broken = true }
                return false
            }
        }
        return true
    }
}

actor SocketClientRegistry {
    enum Registration {
        case accepted(UInt64)
        case atCapacity
        case stopped
    }

    /// How many peers the helper serves at once. The panel holds one, the
    /// dashboard another, and a hook's connection lives for a millisecond, so
    /// this is far above anything an account of one person reaches — which is
    /// why reaching it is worth a line in the log rather than a silent close.
    static let defaultCapacity = 64
    private let capacity: Int
    /// Connections let go still hold their descriptors until their handlers
    /// return, which is at once unless the cooperative pool is starved; past
    /// this many in all, whatever they are, a new peer is refused. The
    /// helper's soft limit is launchd's 256 descriptors.
    private var ceiling: Int { capacity * 2 }

    init(capacity: Int = SocketClientRegistry.defaultCapacity) {
        self.capacity = max(capacity, 1)
    }
    private struct Client {
        let descriptor: Int32
        let release: ConnectionRelease
        var task: Task<Void, Never>?
    }

    private var clients: [UInt64: Client] = [:]
    private var nextID: UInt64 = 0
    private var accepting = false
    private var cancelling = false

    func beginAccepting() {
        accepting = true
        cancelling = false
    }

    func register(_ descriptor: Int32, release: ConnectionRelease) -> Registration {
        guard accepting else { return .stopped }
        if staying() >= capacity { letGoOfGonePeers() }
        guard staying() < capacity, clients.count < ceiling else { return .atCapacity }
        nextID &+= 1
        clients[nextID] = Client(descriptor: descriptor, release: release, task: nil)
        return .accepted(nextID)
    }

    private func staying() -> Int {
        clients.values.count { !$0.release.isReleased }
    }

    /// Asked only when every place is taken, so a peer that shut down just
    /// its writing and still waits for an answer loses it only then.
    private func letGoOfGonePeers() {
        for client in clients.values where !client.release.isReleased {
            var byte: UInt8 = 0
            // Zero is the end of the stream: nothing left unread, nobody to
            // write more. Data or `EAGAIN` is a peer still there.
            if Darwin.recv(client.descriptor, &byte, 1, MSG_PEEK | MSG_DONTWAIT) == 0 {
                client.release.release()
            }
        }
    }

    func attach(_ task: Task<Void, Never>, to id: UInt64) {
        guard var client = clients[id] else {
            task.cancel()
            return
        }
        client.task = task
        clients[id] = client
        if cancelling { task.cancel() }
    }

    func remove(_ id: UInt64) {
        clients.removeValue(forKey: id)
    }

    func stopInput() {
        accepting = false
        for client in clients.values {
            Darwin.shutdown(client.descriptor, SHUT_RD)
        }
    }

    func cancelAll() {
        accepting = false
        cancelling = true
        for client in clients.values {
            client.task?.cancel()
            Darwin.shutdown(client.descriptor, SHUT_RDWR)
        }
    }

    func hasActiveClients() -> Bool { !clients.isEmpty }
}
