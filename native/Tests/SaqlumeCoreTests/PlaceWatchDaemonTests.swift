#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import XCTest

@testable import SaqlumeCore

/// How a session that holds a place for nothing is told so (task 552): a note
/// while its turn goes, the window's words once it is over, and either once.
final class PlaceWatchDaemonTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let project = testTemporaryRoot + "/place-watch-" + UUID().uuidString.prefix(8).lowercased()
    private static let conversation = "019b0000-0000-7000-8000-000000000552"

    private static let agent = process(
        pid: 4_242, parent: 1,
        path: "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex",
        basename: "codex")
    private static let claude = process(
        pid: 4_242, parent: 1, path: "/private/home/.local/share/claude/versions/2.1.300", basename: "claude")
    private static let holder = process(pid: 5_151, parent: 4_242, path: "/bin/saqlume-run", basename: "saqlume-run")
    private static let waiter = process(pid: 5_252, parent: 4_242, path: "/bin/saqlume-run", basename: "saqlume-run")
    private static let inner = process(pid: 5_353, parent: 5_151, path: "/bin/saqlume-run", basename: "saqlume-run")

    private var nextConnection: UInt64 = 1_000
    private var fixture: DaemonFixture!
    private var running: RunningDaemon!
    private var turnGoes = false
    private var vendor = AgentVendor.codex
    /// What the wrapper read in `CODEX_THREAD_ID`.
    private var thread: String?

    override func tearDown() async throws {
        await running?.runtime.shutdown()
        fixture?.remove()
        running = nil
        fixture = nil
    }

    // MARK: - A turn that goes

    func testASessionAtWorkIsLeftOneNote() async throws {
        try await start()
        try await hook("PreToolUse")
        try await hold(Self.holder)
        try await wait(Self.waiter)

        try await minutes(29)
        var note = try await noteInTheBox()
        XCTAssertNil(note)
        try await minutes(2)
        note = try await noteInTheBox()
        XCTAssertEqual(note?.hasPrefix("Saqlume: the helper's observation"), true, note ?? "none")
        XCTAssertEqual(note?.contains("runs waiting for it: 1;"), true, note ?? "none")

        try await minutes(3)
        let same = try await noteInTheBox()
        XCTAssertEqual(same, note)
        try await readTheBox()
        try await minutes(3)
        let again = try await noteInTheBox()
        XCTAssertNil(again, "told twice")
    }

    /// Read or not, the words are gone once there is nothing to say.
    func testANoteNotReadIsTakenBackWithTheLastWaiter() async throws {
        try await start()
        try await hook("PreToolUse")
        try await hold(Self.holder)
        let waiter = try await wait(Self.waiter)
        try await minutes(31)
        let note = try await noteInTheBox()
        XCTAssertNotNil(note)

        await running.daemon.connectionClosed(waiter)
        try await minutes(1)
        let gone = try await noteInTheBox()
        XCTAssertNil(gone)
        try await wait(Self.waiter)
        try await minutes(1)
        let back = try await noteInTheBox()
        XCTAssertNotNil(back, "a note taken back was not told")
    }

    // MARK: - A turn that is over

    func testASessionAtRestIsToldByTheWindowOnce() async throws {
        try await start()
        let window = try await FixtureWindow.open(on: running.daemon, answering: [:])
        try await hook("Stop")
        try await hold(Self.holder)
        try await wait(Self.waiter)
        try await minutes(35)

        let calls = await window.calls
        XCTAssertEqual(calls.map(\.name), ["session_say"])
        XCTAssertEqual(calls.first?.arguments["holder"], .string("codex \(Self.conversation)"))
        guard case let .object(process)? = calls.first?.arguments["process"] else { return XCTFail("\(calls)") }
        XCTAssertEqual(process["pid"], .number(4_242))
        let note = try await noteInTheBox()
        XCTAssertNil(note)
        await window.close()
    }

    /// The turn ended with the note unread: the window says it instead. Read,
    /// it is not said again.
    func testANoteNotReadByTheEndOfTheTurnGoesToTheWindow() async throws {
        for wasRead in [false, true] {
            try await start()
            let window = try await FixtureWindow.open(on: running.daemon, answering: [:])
            try await hook("PreToolUse")
            try await hold(Self.holder)
            try await wait(Self.waiter)
            try await minutes(31)
            if wasRead { try await readTheBox() }

            try await hook("Stop")
            try await minutes(2)

            let calls = await window.calls
            XCTAssertEqual(calls.count, wasRead ? 0 : 1)
            let note = try await noteInTheBox()
            XCTAssertNil(note)
            await window.close()
            try await tearDown()
        }
    }

    func testARefusalIsFollowedByAnotherAskingAMinuteLater() async throws {
        try await start()
        let window = try await FixtureWindow.open(on: running.daemon, answering: [:], refusing: true)
        try await hook("Stop")
        try await hold(Self.holder)
        try await wait(Self.waiter)
        try await minutes(30)
        let first = await window.calls.count
        try await minutes(3)
        let later = await window.calls.count
        XCTAssertEqual(later - first, 3)

        // The turn begins: the words go to the box, not to the window.
        try await hook("PreToolUse")
        try await minutes(1)
        let last = await window.calls.count
        XCTAssertEqual(last, later)
        let note = try await noteInTheBox()
        XCTAssertNotNil(note)
        await window.close()
    }

    // MARK: - Another helper

    /// What was asked of the window and never answered may have gone.
    func testWordsThatMayHaveGoneAreNotSaidByTheNextHelper() async throws {
        try await start()
        let file = PlaceWatchFile(folder: try await running.daemon.requireFoundation().paths.baseDirectory)
        try await hook("Stop")
        let token = try await hold(Self.holder)
        try await wait(Self.waiter)
        try await minutes(5)
        try file.write([token: PlaceWatch.Saved(
            heldSince: Self.now, excluded: 0, seen: fixture.clock.now(), boxed: nil, told: true)])
        await running.daemon.forgetPlaces()
        let window = try await FixtureWindow.open(on: running.daemon, answering: [:])
        try await minutes(35)
        let calls = await window.calls
        XCTAssertEqual(calls, [])
        await window.close()
    }

    func testWordsSaidAreWrittenDown() async throws {
        try await start()
        let file = PlaceWatchFile(folder: try await running.daemon.requireFoundation().paths.baseDirectory)
        let window = try await FixtureWindow.open(on: running.daemon, answering: [:])
        try await hook("Stop")
        let token = try await hold(Self.holder)
        try await wait(Self.waiter)
        try await minutes(29)
        XCTAssertEqual(try file.read(), [:])
        try await minutes(3)
        XCTAssertEqual(try file.read()[token]?.told, true)
        await window.close()
    }

    /// Words that cannot be written down first are not asked for.
    func testNothingIsAskedOfTheWindowWithNoFile() async throws {
        try await start()
        let folder = try await running.daemon.requireFoundation().paths.baseDirectory
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent(PlaceWatchFile.name), withIntermediateDirectories: false)
        let window = try await FixtureWindow.open(on: running.daemon, answering: [:])
        try await hook("Stop")
        try await hold(Self.holder)
        try await wait(Self.waiter)
        try await minutes(33)
        let calls = await window.calls
        XCTAssertEqual(calls, [])
        await window.close()
    }

    // MARK: - Whose place, and which

    func testASessionNotTheOwnersHearsNothing() async throws {
        try await start()
        try await hook("PreToolUse")
        try await hold(Self.holder)
        try await wait(Self.waiter)
        let row = try await row()
        _ = try await running.daemon.handle(.setSessionOwn(.session(row.id), own: false), context: .inProcess)
        try await minutes(35)
        let note = try await noteInTheBox()
        XCTAssertNil(note)
    }

    /// A Claude Code session started by a Codex one inherits the name of its
    /// thread: the run is its own all the same.
    func testANestedClaudeCodeSessionIsToldAndNotTheThreadItInherits() async throws {
        vendor = .claude
        thread = "019b0000-0000-7000-8000-00000000c0de"
        try await start()
        try await hook("PreToolUse")
        try await hold(Self.holder)
        try await wait(Self.waiter)
        try await minutes(31)

        let own = try await noteInTheBox()
        XCTAssertNotNil(own)
        let inherited = try await box().read(vendor: .codex, sessionID: thread ?? "")
        XCTAssertNil(inherited)
    }

    /// A Codex window that goes on to another thread leaves the note with the
    /// thread whose run holds the place.
    func testTheNoteStaysWithTheCodexThread() async throws {
        try await start()
        let box = try await box()
        try box.post("the place", vendor: .codex, sessionID: Self.conversation)
        try box.post("the place", vendor: .claude, sessionID: "a")
        await running.daemon.handNotices(vendor: .codex, from: Self.conversation, to: "b")
        await running.daemon.handNotices(vendor: .claude, from: "a", to: "b")
        XCTAssertNotNil(box.read(vendor: .codex, sessionID: Self.conversation))
        XCTAssertNil(box.read(vendor: .claude, sessionID: "a"))
        XCTAssertNotNil(box.read(vendor: .claude, sessionID: "b"))
    }

    /// Any command in a project's queue, but for the time it waits for a place
    /// of a run.
    func testAPlaceOfAQueueIsToldOfWithoutTheWaitInside() async throws {
        try await start(queues: ["landing"])
        try await hook("PreToolUse")
        _ = try await running.daemon.loadDeskWiring.desk?.setHeld(true)
        let token = try await hold(Self.holder, inQueue: "landing")
        try await wait(Self.waiter, inQueue: "landing")
        let inside = try await wait(Self.inner, within: [token])

        try await minutes(35)
        var note = try await noteInTheBox()
        XCTAssertNil(note, "the wait for a run counted")
        await running.daemon.connectionClosed(inside)
        try await minutes(29)
        note = try await noteInTheBox()
        XCTAssertNil(note)
        try await minutes(2)
        note = try await noteInTheBox()
        XCTAssertEqual(note?.contains("the project's queue \"landing\""), true, note ?? "none")
    }

    /// A show asks the owner in its place of `show`, and builds in one of
    /// `@main` inside it: the build that hangs is told of all the same.
    func testAPlaceThatMayWaitForTheOwnerIsNotToldOf() async throws {
        try await start(queues: ["landing"])
        try await hook("PreToolUse")
        _ = try await hold(Self.holder, inQueue: "landing", waitsOwner: true)
        try await wait(Self.waiter, inQueue: "landing")
        try await minutes(40)
        let note = try await noteInTheBox()
        XCTAssertNil(note)
    }

    /// A run waits in a project's queue, whose holder waits for a place of a
    /// run, on a busy machine (task 570): the first does no work, so the
    /// second goes, and nobody is refused as in a circle.
    func testARunThatWaitsInAQueueKeepsNobodyFromABusyMachine() async throws {
        var host = FixtureHostConditions()
        host.cpuPercent = MachineCPUShare(percent: 100)
        try await start(queues: ["landing"], host: host)
        let desk = try XCTUnwrap(running.daemon.loadDeskWiring.desk)
        await desk.setPlaces(2)
        let run = try await hold(Self.holder)
        try await minutes(4)
        let landing = try await hold(Self.waiter, inQueue: "landing")
        try await wait(Self.waiter, within: [landing])
        try await minutes(1)
        var state = await desk.state()
        XCTAssertEqual(state.holders.map(\.token), [run], "one run is at work, and the machine is busy")
        XCTAssertNotNil(state.busy)

        try await wait(Self.inner, inQueue: "landing", within: [run])
        try await minutes(1)
        state = await desk.state()
        XCTAssertEqual(state.holders.map(\.place), [1, 2])
        XCTAssertEqual(state.waiting.count, 0)
        XCTAssertNil(state.busy)
    }

    /// The same of a run whose place is by a file: it is known by the `perl`
    /// that holds the file, whose parent it is.
    func testARunOfTheFileQueueThatWaitsInAQueueKeepsNobodyEither() async throws {
        var host = FixtureHostConditions()
        host.cpuPercent = MachineCPUShare(percent: 100)
        let perl = Self.process(pid: 5_161, parent: 5_151, path: "/usr/bin/perl", basename: "perl")
        let open = HandOpenFiles()
        open.set(perl.identity, [OnePlaceTaken.file])
        try await start(queues: ["landing"], host: host, extra: [perl], files: OnePlaceTaken(place: 1), open: open)
        let desk = try XCTUnwrap(running.daemon.loadDeskWiring.desk)
        await desk.setPlaces(2)
        try await minutes(4)
        let landing = try await hold(Self.waiter, inQueue: "landing")
        try await wait(Self.waiter, within: [landing])
        try await minutes(1)
        var state = await desk.state()
        XCTAssertEqual(state.holders.count, 0, "one run is at work, and the machine is busy")
        XCTAssertNotNil(state.busy)

        try await wait(Self.inner, inQueue: "landing")
        try await minutes(1)
        state = await desk.state()
        XCTAssertEqual(state.holders.map(\.place), [2])
        XCTAssertNil(state.busy)
    }

    // MARK: - Parts

    private func start(
        queues: [String] = [], host: FixtureHostConditions = FixtureHostConditions(), extra: [ProcessSnapshot] = [],
        files: (any LoadPlaceFiles)? = nil, open: (any OpenFileIDReading)? = nil
    ) async throws {
        fixture = try DaemonFixture(
            clock: FixtureClock(Self.now), settings: Settings(sleepMode: .off, monitoringEnabled: true, language: .en),
            host: host,
            processes: [[
                vendor == .codex ? Self.agent : Self.claude, Self.holder, Self.waiter, Self.inner,
            ] + extra],
            signalsRetireProcesses: false)
        fixture.runTimes = IdleTimes()
        fixture.loadPlaceFiles = files
        fixture.openFileIDs = open
        fixture.sessionMetadataByPID[Self.agent.identity.pid] = AgentSessionMetadata(
            name: "place-552", reportedState: nil, sessionID: Self.conversation)
        let store = QueueStore(data: fixture.root)
        for name in queues {
            try store.write(try XCTUnwrap(QueueDescription(
                project: Self.project, name: name, places: 1, purpose: "for the case",
                allowed: .init(words: "yes", at: Self.now, session: nil))))
        }
        running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        fixture.clock.advance(by: LoadBook.grace + 1)
        let row = try await row()
        _ = try await running.daemon.handle(.setSessionOwn(.session(row.id), own: true), context: .inProcess)
        await running.daemon.loadDeskWiring.desk?.setPlaces(1)
    }

    private func row() async throws -> AgentSession {
        let drawn = await running.daemon.shared.snapshot()?.agents.first
        return try XCTUnwrap(drawn)
    }

    private func hook(_ event: String) async throws {
        turnGoes = event == "PreToolUse"
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: vendor, event: event, sessionID: Self.conversation, cwdBasename: "project",
            timestamp: fixture.clock.now())), context: .inProcess)
    }

    /// The token of the place [process] took and locked.
    @discardableResult
    private func hold(
        _ process: ProcessSnapshot, inQueue queue: String? = nil, waitsOwner: Bool = false
    ) async throws -> String {
        let (answer, context) = try await take(process, queue, waitsOwner: waitsOwner)
        guard case let .string(token)? = answer.payload["token"], answer.payload["outcome"] == .string("granted")
        else { throw Unexpected(answer: "\(answer.payload)") }
        _ = try await running.daemon.handle(.loadPlaceLocked(token: token), context: context)
        return token
    }

    /// The connection of [process], waiting.
    @discardableResult
    private func wait(
        _ process: ProcessSnapshot, inQueue queue: String? = nil, within: [String] = []
    ) async throws -> UInt64 {
        let (answer, context) = try await take(process, queue, within: within)
        guard answer.payload["outcome"] == .string("queued"), let connection = context.connection
        else { throw Unexpected(answer: "\(answer.payload)") }
        return connection
    }

    private func take(
        _ process: ProcessSnapshot, _ queue: String?, within: [String] = [], waitsOwner: Bool = false
    ) async throws -> (HelperRouteResponse, RequestContext) {
        nextConnection += 1
        running.daemon.connectionOpened(nextConnection)
        let context = RequestContext(
            callerIdentity: process.identity, thread: thread, connection: nextConnection)
        let request: HelperRouteRequest = queue.map {
            .takeQueuePlace(QueuePlaceRequest(
                project: Self.project, queue: $0, label: "x", command: ["sleep", "1"], cwd: Self.project,
                within: within, waitsOwner: waitsOwner))
        } ?? .takeLoadPlace(LoadPlaceRequest(
            label: "x", command: ["sleep", "1"], cwd: Self.project, within: within))
        return (try await running.daemon.handle(request, context: context), context)
    }

    /// Cycles, one in twenty seconds, each with what it asked of the window
    /// answered.
    private func minutes(_ count: Int) async throws {
        for look in 0..<count * 3 {
            fixture.clock.advance(by: 20)
            // A turn nobody hears of for ten minutes is judged by its load.
            if turnGoes, look % 3 == 0 { try await hook("PreToolUse") }
            await running.daemon.runSamplingCycle()
            for saying in await running.daemon.placeWatch.saying.values { await saying.value }
        }
    }

    private func box() async throws -> LeaseNoticeBox {
        LeaseNoticeBox(
            boxes: try await running.daemon.requireFoundation().paths.runURL, folder: LeaseNoticeBox.placeFolder)
    }

    private func noteInTheBox() async throws -> String? {
        try await box().read(vendor: vendor, sessionID: Self.conversation)
    }

    private func readTheBox() async throws {
        let note = try await box().take(vendor: .codex, sessionID: Self.conversation)
        XCTAssertNotNil(note)
    }

    private struct Unexpected: Error { let answer: String }

    private static func process(pid: Int32, parent: Int32, path: String, basename: String) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(
                pid: pid, startTime: UInt64((now.timeIntervalSince1970 - 60) * 1_000_000), uid: getuid()),
            parentPID: parent, resolvedExecutablePath: path, cwd: project,
            cpuPercent: MachineCPUShare(percent: 0), residentBytes: 1_024, basename: basename)
    }
}

/// Processes that are read and burn nothing.
private struct IdleTimes: RunTimeReading {
    func times(of identity: ProcessIdentity) -> RunTimes? { RunTimes(own: 0, reaped: 0, waiting: 0) }
}
