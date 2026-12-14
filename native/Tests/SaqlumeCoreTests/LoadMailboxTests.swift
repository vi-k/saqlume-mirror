import Darwin
import Foundation
import XCTest
@testable import SaqlumeCore

/// The helper's side of the file box (task 149): who the asker is, what a
/// request of it carries to the desk, when it ends, and what a new helper
/// makes of the requests an old one answered. On real files in a box of the
/// case's own, the wrapper's side played by `LoadRunMailbox` itself or, where
/// another process has to hold the file, by a child.
final class LoadMailboxTests: XCTestCase {
    private var root: URL!
    private var box: URL { root.appendingPathComponent("box") }
    private var mailboxes: [LoadMailbox] = []

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: "/private/tmp/lm-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("places"), withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        for mailbox in mailboxes { await mailbox.stop() }
        mailboxes = []
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Who asks

    /// A request the wrapper wrote and holds is taken under the wrapper's
    /// own identity, on a connection of the box's range; the wrapper gone,
    /// its connection is closed and its files are gone.
    func testARequestWrittenByItsOwnProcessIsTakenUnderItsIdentity() async throws {
        let handler = try await BoxDeskHandler(root: root)
        try await startBox(handler, instance: "A")

        let wrapper = try LoadRunMailbox.open(parent: root.path, name: "box")
        XCTAssertNotNil(wrapper.send("take_load_place", Self.take))
        let answer = try await answer(on: wrapper)

        XCTAssertEqual(answer["outcome"], .string("granted"), "\(answer)")
        let context = try XCTUnwrap(handler.contexts.first)
        let me = try XCTUnwrap(try DarwinLibprocSystem().processMetadata(pid: getpid())).identity
        XCTAssertEqual(context.callerIdentity, me)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(context.connection), 1 << 63)
        wrapper.close()
        let closed = await Self.poll(2.5) { handler.closed.contains(context.connection!) }
        XCTAssertTrue(closed, "the connection outlived its request")
        let state = await handler.desk.state()
        XCTAssertEqual(state.holders.count, 0)
    }

    /// A request that names another live process as its asker — one that
    /// has no such file open — is refused and its files taken away.
    func testARequestNamingAnotherProcessIsRefused() async throws {
        let handler = try await BoxDeskHandler(root: root)
        try await startBox(handler, instance: "A")
        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["30"]
        try sleeper.run()
        defer { sleeper.terminate() }

        let request = try HandRequest(in: box, stem: "forged", peer: sleeper.processIdentifier)
        defer { request.close() }
        let refused = await Self.poll(3) { request.answers().contains("peer_unverified") }

        XCTAssertTrue(refused, "answers: \(request.answers())")
        XCTAssertEqual(handler.contexts.count, 0, "the desk heard a forged request")
        let gone = await Self.poll(1) { self.boxFiles().isEmpty }
        XCTAssertTrue(gone, "\(boxFiles())")
    }

    /// The wrapper killed by `kill -9`: the kernel lets its lock go, and
    /// within two seconds its connection is closed and its files are gone.
    func testARequestWhoseHolderIsKilledEndsItsConnection() async throws {
        let handler = try await BoxDeskHandler(root: root)
        try await startBox(handler, instance: "A")
        let line = #"{"protocol_version":1,"request_id":"p-1","type":"take_load_place","payload":{"label":"perl","command":["perl"],"cwd":"/","peer_pid":PID,"peer_fd":FD}}"#
        let script = """
            use Fcntl qw(:DEFAULT :flock);
            my $b = $ARGV[0];
            sysopen(my $a, "$b/perl.ans", O_RDONLY|O_CREAT|O_EXCL, 0600) or die;
            sysopen(my $r, "$b/perl.tmp", O_RDWR|O_APPEND|O_CREAT|O_EXCL, 0600) or die;
            flock($r, LOCK_EX) or die;
            my $l = '\(line)';
            my $p = $$; my $f = fileno($r);
            $l =~ s/PID/$p/; $l =~ s/FD/$f/;
            syswrite($r, "$l\\n");
            rename("$b/perl.tmp", "$b/perl.req") or die;
            sleep 60;
            """
        let perl = Process()
        perl.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        perl.arguments = ["-e", script, box.path]
        try perl.run()
        defer { if perl.isRunning { kill(perl.processIdentifier, SIGKILL) } }

        let heard = await Self.poll(5) { handler.contexts.count == 1 }
        XCTAssertTrue(heard, "the desk never heard perl's request")
        let connection = try XCTUnwrap(handler.contexts.first?.connection)
        kill(perl.processIdentifier, SIGKILL)
        perl.waitUntilExit()
        let ended = await Self.poll(2) { handler.closed.contains(connection) }

        XCTAssertTrue(ended, "the connection outlived its killed holder")
        let gone = await Self.poll(1) { self.boxFiles().isEmpty }
        XCTAssertTrue(gone, "\(boxFiles())")
    }

    // MARK: - A new helper

    /// The helper restarts with a run holding its place and one waiting. The
    /// new helper says `hello` to both, runs nothing of the old generation,
    /// and takes each back once from its repeat: the holder keeps its token,
    /// which a run inside it nests by, and the book has one entry each.
    func testANewHelperSaysHelloAndTakesEachRunBackOnce() async throws {
        let first = try await BoxDeskHandler(root: root, places: 1)
        let old = try await startBox(first, instance: "A")
        let holder = try LoadRunMailbox.open(parent: root.path, name: "box")
        _ = holder.send("take_load_place", Self.take)
        let granted = try await answer(on: holder)
        let token = try XCTUnwrap(granted["token"].flatMap { if case let .string(t) = $0 { t } else { nil } })
        _ = holder.send("load_place_locked", ["token": .string(token)])
        let counted = try await answer(on: holder)
        XCTAssertEqual(counted, ["counted": .bool(true)])
        let waiter = try LoadRunMailbox.open(parent: root.path, name: "box")
        _ = waiter.send("take_load_place", Self.take)
        let firstWait = try await answer(on: waiter)
        XCTAssertEqual(firstWait["outcome"], .string("queued"))

        await old.stop()
        // In its grace, as a new helper is: the holder's file is not locked
        // here, and only the grace keeps the waiter off its place.
        let second = try await BoxDeskHandler(root: root, places: 1, graceOver: false)
        try await startBox(second, instance: "B")
        let renewedHolder = await Self.poll(3) { holder.drain().contains(.renewed) }
        let renewedWaiter = await Self.poll(3) { waiter.drain().contains(.renewed) }
        XCTAssertTrue(renewedHolder, "no hello to the holder")
        XCTAssertTrue(renewedWaiter, "no hello to the waiter")
        XCTAssertEqual(second.contexts.count, 0, "the new helper ran the old generation's lines")

        _ = holder.send("take_load_place", Self.take.merging([
            "holding": .object(["place": .number(1), "token": .string(token)]),
        ]) { $1 })
        _ = waiter.send("take_load_place", Self.take.merging(["since": .string("2026-12-14T09:00:00Z")]) { $1 })
        let back = try await answer(on: holder)
        let queued = try await answer(on: waiter)

        XCTAssertEqual(back["outcome"], .string("holding"), "\(back)")
        XCTAssertEqual(back["token"], .string(token))
        XCTAssertEqual(queued["outcome"], .string("queued"), "\(queued)")
        XCTAssertEqual(second.contexts.count, 2)
        let state = await second.desk.state()
        XCTAssertEqual(state.holders.map(\.token), [token])
        XCTAssertEqual(state.waiting.count, 1)
        let me = try XCTUnwrap(try DarwinLibprocSystem().processMetadata(pid: getpid())).identity
        let (inside, _) = await second.desk.take(
            LoadTake(ask: LoadAsk(label: "inner"), inside: token, ancestry: [me]), connection: LoadConnection(7))
        let share = await second.desk.share
        XCTAssertEqual(inside, .nested(share))
        holder.close()
        waiter.close()
    }

    // MARK: - Lines

    /// The owner's stop is in the `.ans` before the box says it was written:
    /// the stop's signals wait for that word.
    func testAStopIsInTheFileBeforeItIsSaidWritten() async throws {
        let handler = StopHandler(answers: box.path)
        let router = RequestRouter(runtimeHandler: handler)
        let mailbox = LoadMailbox(parent: root.path, name: "box", router: router, instance: "A")
        mailboxes.append(mailbox)
        let started = await mailbox.start()
        XCTAssertTrue(started)

        let wrapper = try LoadRunMailbox.open(parent: root.path, name: "box")
        _ = wrapper.send("take_load_place", Self.take)
        let told = await Self.poll(3) { handler.seenAtWritten != nil }

        XCTAssertTrue(told, "the stop was never said written")
        XCTAssertEqual(handler.seenAtWritten?.contains(#""outcome":"stop""#), true, "\(handler.seenAtWritten ?? "")")
        wrapper.close()
    }

    /// A FIFO put in the box hangs nobody: the walk goes on to the requests
    /// beside it, and a request asking a route not the desk's is refused.
    func testAFIFOInTheBoxHangsNothingAndOnlyTheDesksRoutesAreAsked() async throws {
        let handler = try await BoxDeskHandler(root: root)
        try await startBox(handler, instance: "A")
        XCTAssertEqual(mkfifo(box.appendingPathComponent("trap.req").path, 0o600), 0)
        XCTAssertEqual(mkfifo(box.appendingPathComponent("trap2.ans").path, 0o600), 0)

        let wrapper = try LoadRunMailbox.open(parent: root.path, name: "box")
        _ = wrapper.send("describe_app", [:])
        let refused = try await answerLine(on: wrapper)

        guard case let .answer(_, _, error) = refused else { return XCTFail("\(refused)") }
        XCTAssertEqual(error?.code, "unknown_request")
        XCTAssertEqual(handler.contexts.count, 0)
        wrapper.close()
    }

    /// A box another helper holds, or one open to others, is not taken: the
    /// runs of a sandbox then go at once rather than talk to a box that is
    /// not this helper's alone.
    func testABoxHeldByAnotherHelperOrOpenToOthersIsNotTaken() async throws {
        let first = try await BoxDeskHandler(root: root)
        try await startBox(first, instance: "A")
        let second = LoadMailbox(
            parent: root.path, name: "box", router: RequestRouter(runtimeHandler: first), instance: "B")
        mailboxes.append(second)
        let secondStarted = await second.start()
        XCTAssertFalse(secondStarted, "two helpers took one box")

        let widely = root.appendingPathComponent("widely")
        try FileManager.default.createDirectory(at: widely, withIntermediateDirectories: false)
        chmod(widely.path, 0o755)
        let open = LoadMailbox(
            parent: root.path, name: "widely", router: RequestRouter(runtimeHandler: first), instance: "C")
        mailboxes.append(open)
        let openStarted = await open.start()
        XCTAssertFalse(openStarted, "a box open to others was taken")
        XCTAssertFalse(FileManager.default.fileExists(atPath: widely.appendingPathComponent("helper.lock").path))
    }

    // MARK: - Helpers

    private static let take: [String: JSONValue] = [
        "label": .string("check"), "command": .array([.string("scripts/check.sh")]), "cwd": .string("/private/project"),
    ]

    @discardableResult
    private func startBox(_ handler: BoxDeskHandler, instance: String) async throws -> LoadMailbox {
        let mailbox = LoadMailbox(
            parent: root.path, name: "box", router: RequestRouter(runtimeHandler: handler), instance: instance)
        mailboxes.append(mailbox)
        let started = await mailbox.start()
        XCTAssertTrue(started, "the box was not started")
        return mailbox
    }

    private func answerLine(on line: LoadRunMailbox, _ timeout: Double = 3) async throws -> LoadRunLine.Message {
        var found: LoadRunLine.Message?
        _ = await Self.poll(timeout) {
            found = line.drain().first { if case .answer = $0 { true } else { false } }
            return found != nil
        }
        return try XCTUnwrap(found, "no answer in the box")
    }

    private func answer(on line: LoadRunMailbox) async throws -> [String: JSONValue] {
        guard case let .answer(_, payload, error) = try await answerLine(on: line) else { return [:] }
        return try XCTUnwrap(payload, "refused: \(String(describing: error))")
    }

    private func boxFiles() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: box.path)) ?? []).filter { $0 != "helper.lock" }
    }

    private static func poll(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }
}

/// A request written by hand, as a wrapper would, but naming `peer` as the
/// process that holds it.
private final class HandRequest {
    private let request: Int32
    private let answersFile: Int32

    init(in box: URL, stem: String, peer: pid_t) throws {
        answersFile = open(box.appendingPathComponent("\(stem).ans").path, O_RDONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        request = open(box.appendingPathComponent("\(stem).tmp").path, O_RDWR | O_APPEND | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard answersFile >= 0, request >= 0, flock(request, LOCK_EX | LOCK_NB) == 0 else { throw POSIXError(.EIO) }
        let line = #"{"protocol_version":1,"request_id":"h-1","type":"take_load_place","payload":{"label":"x","command":[],"cwd":"/","peer_pid":\#(peer),"peer_fd":\#(request)}}"# + "\n"
        _ = line.withCString { write(request, $0, strlen($0)) }
        guard rename(box.appendingPathComponent("\(stem).tmp").path, box.appendingPathComponent("\(stem).req").path) == 0
        else { throw POSIXError(.EIO) }
    }

    /// What the helper wrote, the file read from the start.
    func answers() -> String {
        var bytes = [UInt8](repeating: 0, count: 65_536)
        let count = pread(answersFile, &bytes, bytes.count, 0)
        return count > 0 ? String(decoding: bytes.prefix(count), as: UTF8.self) : ""
    }

    func close() {
        Darwin.close(request)
        Darwin.close(answersFile)
    }
}

/// The desk's three routes over a real `LoadDesk` past its grace, as the
/// daemon routes them but with no session asked: what the box hands over is
/// what is measured.
private final class BoxDeskHandler: HelperRequestHandling, @unchecked Sendable {
    let desk: LoadDesk
    private let wiring = LoadDeskWiring()
    private let lock = NSLock()
    private var heard: [RequestContext] = []
    private var ended: [UInt64] = []

    /// A desk past its grace, unless `graceOver` is false: a new helper's,
    /// in whose grace nothing is handed out.
    init(root: URL, places: Int = 2, graceOver: Bool = true) async throws {
        let shift = Shift()
        let state = root.appendingPathComponent("helper-\(UUID().uuidString.prefix(4))")
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
        desk = LoadDesk(
            files: DirectoryLoadPlaceFiles(directory: root.appendingPathComponent("places").path),
            stateDirectory: state, places: places, ncpu: 8, memsize: 16 << 30,
            clock: { Date().addingTimeInterval(shift.seconds) })
        await desk.cycle()
        if graceOver { shift.seconds = LoadBook.grace + 1 }
    }

    var contexts: [RequestContext] { lock.withLock { heard } }
    var closed: [UInt64] { lock.withLock { ended } }

    func handle(_ request: HelperRouteRequest, context: RequestContext) async throws -> HelperRouteResponse {
        lock.withLock { heard.append(context) }
        guard let raw = context.connection else { throw LoadDeskRefusal.noConnection }
        let connection = LoadConnection(raw)
        switch request {
        case let .takeLoadPlace(place):
            _ = wiring.begin(raw, peer: context.callerIdentity)
            let (answer, events) = await desk.take(LoadTake(
                ask: LoadAsk(label: place.label, command: place.command, cwd: place.cwd, root: context.callerIdentity),
                since: place.since, holding: place.holding, inside: place.inside), connection: connection)
            _ = wiring.keep(raw, events: events)
            return HelperRouteResponse(type: LoadPlaceWire.type, payload: LoadPlaceWire.payload(answer))
        case let .loadPlaceLocked(token):
            let counted = await desk.locked(token, connection: connection)
            return HelperRouteResponse(type: "load_place_locked", payload: ["counted": .bool(counted)])
        default:
            throw LoadDeskRefusal.unknownRun
        }
    }

    func connectionOpened(_ connection: UInt64) { wiring.opened(connection) }

    func connectionClosed(_ connection: UInt64) async {
        lock.withLock { ended.append(connection) }
        if wiring.closed(connection) { await desk.leave(LoadConnection(connection)) }
    }

    func loadEvents(connection: UInt64) -> LoadEventOutlet? {
        guard let events = wiring.takeEvents(connection) else { return nil }
        let wiring = wiring
        return LoadEventOutlet(events: events, written: { wiring.written(connection, $0) })
    }
}

private final class Shift: @unchecked Sendable {
    private let lock = NSLock()
    private var value: TimeInterval = 0
    var seconds: TimeInterval {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

/// A desk whose every take is queued and at once stopped by the owner: what
/// the `.ans` holds at the moment the box says the stop was written.
private final class StopHandler: HelperRequestHandling, @unchecked Sendable {
    private let lock = NSLock()
    private let folder: String
    private var pending: [UInt64: AsyncStream<LoadEvent>] = [:]
    private var seen: String?

    init(answers folder: String) {
        self.folder = folder
    }

    var seenAtWritten: String? { lock.withLock { seen } }

    func handle(_ request: HelperRouteRequest, context: RequestContext) async throws -> HelperRouteResponse {
        let (events, continuation) = AsyncStream<LoadEvent>.makeStream()
        continuation.yield(.stop(kill: false))
        lock.withLock { pending[context.connection ?? 0] = events }
        return HelperRouteResponse(type: LoadPlaceWire.type, payload: ["outcome": .string("queued")])
    }

    func loadEvents(connection: UInt64) -> LoadEventOutlet? {
        guard let events = lock.withLock({ pending.removeValue(forKey: connection) }) else { return nil }
        let folder = folder
        return LoadEventOutlet(events: events, written: { [weak self] _ in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
            let text = names.filter { $0.hasSuffix(".ans") }
                .compactMap { try? String(contentsOfFile: "\(folder)/\($0)", encoding: .utf8) }.joined()
            self?.lock.withLock { self?.seen = text }
        })
    }
}
