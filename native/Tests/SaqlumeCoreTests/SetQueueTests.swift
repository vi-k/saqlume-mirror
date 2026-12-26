import Foundation
import XCTest

@testable import SaqlumeCore

/// `set_queue` and `describe_queues` (task 543): a queue is made, changed and
/// removed on the owner's words alone, and only empty.
final class SetQueueTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let first = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"
    private static let second = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a66"

    private var project = ""
    private var fixture: DaemonFixture!
    private var running: RunningDaemon!
    private var nextConnection: UInt64 = 5_000

    override func setUp() async throws {
        project = testTemporaryRoot + "/sq-" + UUID().uuidString.prefix(8).lowercased() + "/app"
        // The second session stands in a worktree of the same project.
        let copy = project + "/.claude/worktrees/w"
        let own = project + "/.git/worktrees/w"
        for folder in [own, copy] {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        }
        try "../..\n".write(toFile: own + "/commondir", atomically: true, encoding: .utf8)
        try "gitdir: \(own)\n".write(toFile: copy + "/.git", atomically: true, encoding: .utf8)

        let claude = "/private/home/.local/share/claude/versions/2.1.300"
        fixture = try DaemonFixture(
            clock: FixtureClock(Self.now), settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[
                Self.process(4_141, 1, claude, project), Self.process(4_142, 4_141, "/bin/python3", project),
                Self.process(4_343, 1, claude, copy), Self.process(4_344, 4_343, "/bin/python3", copy),
                Self.process(700, 1, "/bin/zsh", project), Self.process(7_171, 1, DaemonFixture.windowPath, "/"),
            ]], signalsRetireProcesses: false)
        fixture.sessionMetadataByPID = [
            4_141: AgentSessionMetadata(name: "lead", reportedState: nil, sessionID: Self.first),
            4_343: AgentSessionMetadata(name: "second", reportedState: nil, sessionID: Self.second),
        ]
        running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        fixture.clock.advance(by: LoadBook.grace + 1)
    }

    override func tearDown() async throws {
        await running?.runtime.shutdown()
        fixture?.remove()
        try? FileManager.default.removeItem(atPath: (project as NSString).deletingLastPathComponent)
    }

    // MARK: - Words

    func testTheQueueIsNamedOnlyAsAWordOfItsOwn() {
        for text in ["landing", "Заводи Landing.", "очередь «landing»", "landing-очередь, одно место", "landing-2, landing"] {
            XCTAssertTrue(QueuePermission.names("landing", in: text), text)
        }
        for text in ["landing-2", "landings", "scripts/landing", "landing.sh", "my-landing", "_landing", "заводи", ""] {
            XCTAssertFalse(QueuePermission.names("landing", in: text), text)
        }
    }

    func testWithNoWordsNothingIsMadeAndTheAnswerToTheProposalMakesIt() async throws {
        try await hear("да, заводи")
        try await refused("queue_owner_word") { try await self.set("landing") }
        // Said before it was proposed: of something else.
        try await refused("queue_owner_word") { try await self.set("landing", quote: "да, заводи") }
        XCTAssertEqual(store.all(), [])

        try await hear("да,\nно побыстрее")
        try await refused("queue_owner_word") { try await self.set("landing", quote: "да, конечно") }
        let made = try await set("landing", quote: "да")
        XCTAssertEqual(made.payload["changed"], .bool(true))
        XCTAssertEqual(made.payload["run"], .string(QueueWords.command("landing")))
        let queue = try XCTUnwrap(store.queues(of: key).first)
        XCTAssertEqual(queue.places, 1)
        XCTAssertEqual(queue.allowed.words, "да,\nно побыстрее", "the message is kept whole")
        XCTAssertEqual(queue.allowed.session, "lead")
    }

    func testAnAnswerToAnotherProposalMakesNothing() async throws {
        try await refused("queue_owner_word") { try await self.set("landing", places: 1) }
        try await hear("да")
        try await refused("queue_owner_word") { try await self.set("landing", places: 3, quote: "да") }
        try await refused("queue_owner_word") { try await self.set("stand", quote: "да") }
        // The first is not on the table any more: the owner saw the last one.
        try await refused("queue_owner_word") { try await self.set("landing", places: 1, quote: "да") }
        XCTAssertEqual(store.all(), [])
    }

    func testWordsThatNameTheQueueNeedNoProposalAndAreOneSessions() async throws {
        try await hear("заводи landing на одно место")
        try await refused("queue_owner_word") { try await self.set("stand", quote: "заводи landing") }
        try await refused("queue_owner_word") {
            try await self.set("landing", quote: "заводи landing", by: 4_344)
        }
        _ = try await set("landing", quote: "заводи landing")
        XCTAssertEqual(store.all().map(\.name), ["landing"])
        // The same again changes nothing and asks for nothing.
        let again = try await set("landing")
        XCTAssertEqual(again.payload["changed"], .bool(false))
    }

    /// The owner answers in the feed of the task the session holds, or with a
    /// button there.
    func testTheOwnersWordsInTheTrackerCount() async throws {
        let window = RequestContext(callerIdentity: Self.identity(7_171))
        func change(_ fields: [String: JSONValue]) async throws {
            _ = try await running.daemon.handle(
                try HelperRouteRequest.decode(
                    kind: .trackerChange, payload: ["project": .string(project), "change": .object(fields)]),
                context: window)
        }
        try await change(["kind": .string("create")])
        try await change(["kind": .string("add_task"), "title": .string("Fix the login")])
        _ = try await running.daemon.handle(
            try HelperRouteRequest.decode(kind: .takeTask, payload: ["task": .number(1)]), context: caller(4_142))
        try await refused("queue_owner_word") { try await self.set("landing") }
        fixture.clock.advance(by: 5)
        try await change([
            "kind": .string("comment"), "number": .number(1), "text": .string("давай, согласен"), "delivered": .bool(false),
        ])
        _ = try await set("landing", quote: "согласен")
        XCTAssertEqual(store.all().map(\.allowed.words), ["давай, согласен"])
    }

    // MARK: - Only an empty one

    func testAQueueSomebodyStandsInIsLeftAsItIs() async throws {
        try await hear("заводи landing, потом landing на два места, потом убери landing")
        let quote = "заводи landing"
        _ = try await set("landing", quote: quote)
        let made = store.all()

        let holder = connected(700)
        let granted = try await take(holder)
        XCTAssertEqual(granted.payload["outcome"], .string("granted"), "it is served at once")
        try await refused("queue_busy") { try await self.set("landing", places: 2, quote: quote) }
        try await refused("queue_busy") { try await self.remove("landing", quote: quote) }
        await running.daemon.connectionClosed(try XCTUnwrap(holder.connection))

        // Taken past the helper, and a command left by a wrapper that is dead.
        let files = QueuePlaceFiles(project: key, name: "landing", root: fixture.root.appendingPathComponent("queue-places").path)
        guard case let .locked(lock) = files.take(1, label: "alone", token: "t") else { return XCTFail("no lock") }
        try await refused("queue_busy") { try await self.remove("landing", quote: quote) }
        lock.runs(try XCTUnwrap(ProcessIdentity.current(getpid())))
        lock.letGo()
        try await refused("queue_busy") { try await self.remove("landing", quote: quote) }
        XCTAssertEqual(store.all(), made)

        guard case .busy = files.lock(1) else { return XCTFail("the command does not hold the place") }
        try FileManager.default.removeItem(atPath: files.path(1))
        _ = try await set("landing", places: 2, quote: quote)
        let one = try await take(connected(700)), two = try await take(connected(4_344))
        XCTAssertEqual([one, two].map { $0.payload["outcome"] }, [.string("granted"), .string("granted")])
    }

    func testARemovedQueueIsNoQueueAndItsPlacesAreFree() async throws {
        try await hear("landing: заводи")
        _ = try await set("landing", quote: "заводи")
        let gone = try await remove("landing", quote: "landing")
        XCTAssertEqual(gone.payload["removed"], .bool(true))
        let answer = try await take(connected(700))
        XCTAssertEqual(answer.payload["outcome"], .string("refused"))
        try await refused("queue_unknown") { try await self.remove("landing", quote: "landing") }
        let files = QueuePlaceFiles(project: key, name: "landing", root: fixture.root.appendingPathComponent("queue-places").path)
        guard case .locked = files.lock(16)
        else { return XCTFail("a place was left locked") }
    }

    func testWhatIsNoQueueIsSaidInWords() async throws {
        try await hear("runs landing")
        try await refused("queue_bad_name") { try await self.set("../landing", quote: "landing") }
        try await refused("queue_bad_places") { try await self.set("landing", places: 17, quote: "landing") }
        try await refused("queue_bad_places") { try await self.set("landing", places: nil, quote: "landing") }
        try await refused("queue_bad_purpose") { try await self.set("landing", purpose: " \n", quote: "landing") }
        // A name of the machine's own queue is a project's like any other.
        _ = try await set("runs", quote: "runs")
        let runs = await running.daemon.loadDeskWiring.desk?.state()
        XCTAssertEqual(runs?.holders, [])
    }

    // MARK: - Reading

    /// The server of MCP is told of the queues as it asks who it serves: a
    /// session of the project, whichever copy, and nobody else.
    func testTheCallerIsToldOfItsProjectsQueues() async throws {
        func told(_ pid: Int32) async throws -> JSONValue? {
            try await running.daemon.handle(.describeCaller, context: caller(pid)).payload["queues"]
        }
        let before = try await told(4_344)
        XCTAssertNil(before)
        try await hear("заводи landing")
        _ = try await set("landing", quote: "заводи landing")
        let after = try await told(4_344)
        XCTAssertEqual(after, QueueWords.paragraph(store.all()).map(JSONValue.string))
        let terminal = try await told(700)
        XCTAssertNil(terminal)
    }

    func testAnotherSessionOfTheProjectSeesWhoStandsWhere() async throws {
        let none = try await describe(4_142)
        XCTAssertEqual(none.payload["queues"], .array([]))
        try await hear("заводи landing")
        _ = try await set("landing", quote: "заводи landing")
        _ = try await take(connected(700))
        _ = try await take(connected(4_344))

        let read = try await describe(4_344)
        guard case let .array(queues)? = read.payload["queues"], case let .object(queue)? = queues.first,
              case let .array(holders)? = queue["holders"], case let .array(waiting)? = queue["waiting"],
              case let .object(waiter)? = waiting.first, case let .object(you)? = queue["you"],
              case let .array(mine)? = you["waiting"], case let .object(allowed)? = queue["allowed"]
        else { return XCTFail("\(read.payload)") }
        XCTAssertEqual(queues.count, 1)
        XCTAssertEqual(queue["name"], .string("landing"))
        XCTAssertEqual(queue["purpose"], .string("Merges, one at a time"))
        XCTAssertEqual(allowed["words"], .string("заводи landing"))
        XCTAssertEqual(holders.count, 1)
        XCTAssertEqual(waiter["session_name"], .string("second"))
        XCTAssertEqual(waiter["yours"], .bool(true))
        XCTAssertEqual(mine.count, 1)
    }

    // MARK: - Parts

    private var key: String { QueueProject.root(of: project) }
    private var store: QueueStore { QueueStore(data: fixture.root) }

    private func hear(_ words: String) async throws {
        fixture.clock.advance(by: 5)
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "UserPromptSubmit", sessionID: Self.first, cwdBasename: "app",
            timestamp: fixture.clock.now(), prompt: words)), context: .unknown)
        fixture.clock.advance(by: 5)
    }

    @discardableResult
    private func set(
        _ name: String, places: Int? = 1, purpose: String = "Merges, one at a time", quote: String? = nil,
        by pid: Int32 = 4_142
    ) async throws -> HelperRouteResponse {
        try await running.daemon.handle(
            .setQueue(QueueChangeRequest(name: name, places: places, purpose: purpose, quote: quote)),
            context: caller(pid))
    }

    @discardableResult
    private func remove(_ name: String, quote: String) async throws -> HelperRouteResponse {
        try await running.daemon.handle(
            .setQueue(QueueChangeRequest(name: name, remove: true, quote: quote)), context: caller(4_142))
    }

    private func describe(_ pid: Int32) async throws -> HelperRouteResponse {
        try await running.daemon.handle(.describeQueues, context: caller(pid))
    }

    private func take(_ context: RequestContext) async throws -> HelperRouteResponse {
        try await running.daemon.handle(
            .takeQueuePlace(QueuePlaceRequest(
                project: key, queue: "landing", label: "land", command: ["true"], cwd: project)),
            context: context)
    }

    private func refused(
        _ code: String, line: UInt = #line, _ body: () async throws -> HelperRouteResponse
    ) async throws {
        do {
            let answer = try await body()
            XCTFail("not refused: \(answer.payload)", line: line)
        } catch let refusal as any HelperRouteFailure {
            XCTAssertEqual(refusal.routeFailureCode, code, line: line)
        }
    }

    private func caller(_ pid: Int32) -> RequestContext { RequestContext(callerIdentity: Self.identity(pid)) }

    private func connected(_ pid: Int32) -> RequestContext {
        nextConnection += 1
        running.daemon.connectionOpened(nextConnection)
        return RequestContext(callerIdentity: Self.identity(pid), connection: nextConnection)
    }

    private static func identity(_ pid: Int32) -> ProcessIdentity {
        ProcessIdentity(
            pid: pid, startTime: UInt64(now.addingTimeInterval(-600).timeIntervalSince1970 * 1_000_000), uid: getuid())
    }

    private static func process(_ pid: Int32, _ parent: Int32, _ path: String, _ cwd: String) -> ProcessSnapshot {
        let name = path.contains("/claude/") ? "claude" : (path as NSString).lastPathComponent
        return ProcessSnapshot(
            identity: identity(pid), parentPID: parent, resolvedExecutablePath: path, cwd: cwd,
            cpuPercent: MachineCPUShare(percent: 0), residentBytes: 1_024, basename: name)
    }
}
