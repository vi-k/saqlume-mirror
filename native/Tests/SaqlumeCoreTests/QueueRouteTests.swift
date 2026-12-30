import Foundation
import XCTest

@testable import SaqlumeCore

/// `take_queue_place` in the helper (task 543): which desk a request comes to,
/// who is let in, and what the desk of runs does not see of it.
final class QueueRouteTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let project = testTemporaryRoot + "/queue-route-" + UUID().uuidString.prefix(8).lowercased()
    private static let other = project + "-other"

    /// A terminal's wrapper, its command, and a process of nobody's.
    private static let wrapper = process(pid: 5_151, parent: 700, ago: 60, basename: "saqlume-run")
    private static let command = process(pid: 5_252, parent: 5_151, ago: 50, basename: "zsh")
    private static let inner = process(pid: 5_353, parent: 5_252, ago: 40, basename: "saqlume-run")
    private static let stranger = process(pid: 6_161, parent: 1, ago: 60, basename: "saqlume-run")
    private static let shell = process(pid: 700, parent: 1, ago: 600, basename: "zsh")
    private static let table = [shell, wrapper, command, inner, stranger]

    private var nextConnection: UInt64 = 1_000

    override func tearDown() {
        for project in [Self.project, Self.other] { try? FileManager.default.removeItem(atPath: project) }
        super.tearDown()
    }

    // MARK: - Decoding

    func testARequestIsReadAndANewerFieldIsPassedOver() throws {
        var payload: [String: JSONValue] = [
            "project": .string("/private/project/"), "queue": .string("landing"), "label": .string("show\nit"),
            "command": .array([.string("true")]), "cwd": .string("/private/project"),
            "within": .array([.string("t")]), "field_from_a_newer_build": .number(1),
        ]
        let read = try HelperRouteRequest.decode(kind: .takeQueuePlace, payload: payload)
        XCTAssertEqual(read, .takeQueuePlace(QueuePlaceRequest(
            project: "/private/project", queue: "landing", label: "show it", command: ["true"],
            cwd: "/private/project", within: ["t"])))
        XCTAssertTrue(HelperRouteKind.takeQueuePlace.namesAThread)
        for (field, bad): (String, JSONValue) in [
            ("queue", .string("../landing")), ("project", .string("project")), ("project", .string("/a/../b")),
            ("within", .string("t")), ("within", .array(Array(repeating: .string("t"), count: 40))),
        ] {
            let good = payload[field]
            payload[field] = bad
            XCTAssertThrowsError(try HelperRouteRequest.decode(kind: .takeQueuePlace, payload: payload), "\(field) \(bad)")
            payload[field] = good
        }
    }

    // MARK: - Whose place, and where

    /// A terminal, and with nobody watched: a run's first request is let in
    /// from an own session alone, a queue's from anybody.
    func testAnybodyIsLetInAndOneQueueKnowsNothingOfAnother() async throws {
        let (fixture, running) = try await start(["landing", "stand"], monitoring: false)
        defer { fixture.remove() }
        let first = try await take("landing", Self.wrapper, running)
        let second = try await take("landing", Self.stranger, running)
        let other = try await take("stand", Self.stranger, running)

        XCTAssertEqual(first.payload["outcome"], .string("granted"))
        XCTAssertEqual(first.payload["places"], .number(1))
        XCTAssertEqual(second.payload["outcome"], .string("queued"))
        XCTAssertEqual(second.payload["position"], .number(1))
        XCTAssertEqual(other.payload["outcome"], .string("granted"))
        let runs = await running.daemon.loadDeskWiring.desk?.state()
        XCTAssertEqual(runs?.holders, [])
        XCTAssertEqual(runs?.waiting, [])
        await running.runtime.shutdown()
    }

    func testTheSameNameInAnotherProjectIsAnotherQueue() async throws {
        let (fixture, running) = try await start(["landing"], other: ["landing"])
        defer { fixture.remove() }
        let first = try await take("landing", Self.wrapper, running)
        let second = try await take("landing", Self.stranger, running, project: Self.other)
        XCTAssertEqual(first.payload["outcome"], .string("granted"))
        XCTAssertEqual(second.payload["outcome"], .string("granted"))
        await running.runtime.shutdown()
    }

    func testAQueueNobodyMadeIsRefused() async throws {
        let (fixture, running) = try await start(["landing"])
        defer { fixture.remove() }
        let answer = try await take("runs", Self.wrapper, running)
        XCTAssertEqual(answer.payload["outcome"], .string("refused"))
        await running.runtime.shutdown()
    }

    /// The holder says it has the lock and goes, by its own connection: the
    /// desk of the queue hears it, not the desk of runs.
    func testAPlaceGoesToTheNextAsItsConnectionCloses() async throws {
        let (fixture, running) = try await start(["landing"])
        defer { fixture.remove() }
        let holder = caller(Self.wrapper, running)
        let granted = try await take("landing", holder, running)
        let token = try XCTUnwrap(Self.string(granted.payload["token"]))
        let locked = try await running.daemon.handle(.loadPlaceLocked(token: token), context: holder)
        XCTAssertEqual(locked.payload, ["counted": .bool(true)])

        let waiter = caller(Self.stranger, running)
        let queued = try await take("landing", waiter, running)
        XCTAssertEqual(queued.payload["outcome"], .string("queued"))
        let events = try XCTUnwrap(running.daemon.loadEvents(connection: try XCTUnwrap(waiter.connection)))
        await running.daemon.connectionClosed(try XCTUnwrap(holder.connection))

        var next = events.events.makeAsyncIterator()
        guard case let .granted(given)? = await next.next() else { return XCTFail("the place went to nobody") }
        XCTAssertEqual(given.place, 1)
        await running.runtime.shutdown()
    }

    /// A connection stands at one desk: at a second one its close would leave
    /// the first one's place taken for good.
    func testAConnectionAsksOneDesk() async throws {
        let (fixture, running) = try await start(["landing", "stand"])
        defer { fixture.remove() }
        let context = caller(Self.wrapper, running)
        _ = try await take("landing", context, running)
        do {
            _ = try await take("stand", context, running)
            XCTFail("a connection was let to two desks")
        } catch {
            XCTAssertEqual(error as? LoadDeskRefusal, .noConnection)
        }
        await running.runtime.shutdown()
    }

    /// The helper's own first seconds: a new one hands out nothing till those
    /// who stood at the last one are back, and they are back in their order.
    func testAWaiterBackAfterARestartIsAheadOfANewcomer() async throws {
        let (fixture, running) = try await start(["landing"], graceOver: false)
        defer { fixture.remove() }
        let newcomer = try await take("landing", Self.stranger, running)
        let back = try await take(
            "landing", Self.wrapper, running, since: Self.now.addingTimeInterval(-600))
        XCTAssertEqual(newcomer.payload["outcome"], .string("queued"))
        XCTAssertEqual(back.payload["position"], .number(1))
        await running.runtime.shutdown()
    }

    // MARK: - Inside

    /// The wrapper could not read the processes above it: the helper does,
    /// by the command written in the place's file.
    func testACallerInsideThePlaceIsToldSoAndOneOutsideWaits() async throws {
        let (fixture, running) = try await start(["landing"])
        defer { fixture.remove() }
        let files = QueuePlaceFiles(
            project: Self.project, name: "landing", root: fixture.root.appendingPathComponent("queue-places").path)
        let token = String(repeating: "ab", count: 16)
        guard case let .locked(lock) = files.take(1, label: "held", token: token) else { return XCTFail("no lock") }

        do {
            _ = try await take("landing", Self.inner, running, inside: token)
            XCTFail("answered before the command was written")
        } catch {
            XCTAssertEqual(error as? LiveHelperDaemonError, .stageUnavailable)
        }
        lock.runs(Self.command.identity)
        let inner = try await take("landing", Self.inner, running, inside: token)
        let outside = try await take("landing", Self.stranger, running, inside: token)
        XCTAssertEqual(inner.payload, ["outcome": .string("nested")])
        XCTAssertEqual(outside.payload["outcome"], .string("queued"))
        lock.finish()
        await running.runtime.shutdown()
    }

    // MARK: - Parts

    private func start(
        _ names: [String], other: [String] = [], monitoring: Bool = true, graceOver: Bool = true
    ) async throws -> (DaemonFixture, RunningDaemon) {
        let fixture = try DaemonFixture(
            clock: FixtureClock(Self.now), settings: Settings(sleepMode: .off, monitoringEnabled: monitoring),
            processes: [Self.table], signalsRetireProcesses: false)
        let store = QueueStore(data: fixture.root)
        for (project, names) in [(Self.project, names), (Self.other, other)] {
            for name in names {
                try store.write(try XCTUnwrap(QueueDescription(
                    project: project, name: name, places: 1, purpose: "for the case",
                    allowed: .init(words: "yes", at: Self.now, session: nil))))
            }
        }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        if graceOver { fixture.clock.advance(by: LoadBook.grace + 1) }
        return (fixture, running)
    }

    private func caller(_ process: ProcessSnapshot, _ running: RunningDaemon) -> RequestContext {
        nextConnection += 1
        running.daemon.connectionOpened(nextConnection)
        return RequestContext(callerIdentity: process.identity, connection: nextConnection)
    }

    private func take(
        _ queue: String, _ process: ProcessSnapshot, _ running: RunningDaemon, project: String = QueueRouteTests.project,
        since: Date? = nil, inside: String? = nil
    ) async throws -> HelperRouteResponse {
        try await take(queue, caller(process, running), running, project: project, since: since, inside: inside)
    }

    private func take(
        _ queue: String, _ context: RequestContext, _ running: RunningDaemon, project: String = QueueRouteTests.project,
        since: Date? = nil, inside: String? = nil
    ) async throws -> HelperRouteResponse {
        try await running.daemon.handle(
            .takeQueuePlace(QueuePlaceRequest(
                project: project, queue: queue, label: queue, command: ["true"], cwd: project, since: since,
                inside: inside)),
            context: context)
    }

    private static func string(_ value: JSONValue?) -> String? {
        if case let .string(text)? = value { return text }
        return nil
    }

    private static func process(pid: Int32, parent: Int32, ago: TimeInterval, basename: String) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(
                pid: pid, startTime: UInt64(now.addingTimeInterval(-ago).timeIntervalSince1970 * 1_000_000),
                uid: getuid()),
            parentPID: parent, resolvedExecutablePath: "/bin/\(basename)", cwd: project,
            cpuPercent: MachineCPUShare(percent: 0), residentBytes: 1_024, basename: basename)
    }
}
