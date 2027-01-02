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

/// What a session says it waits for (task 529), through the helper: from
/// `set_summary` and its hooks to its row, over a restart, and the stop
/// guard's question.
final class SessionWaitDaemonTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let session = "8f6c2d1e-5b4a-4c3d-9e8f-7a6b5c4d3e2f"
    private static let agent = process(
        4_242, parent: 1, path: "/Users/dev/.local/share/claude/versions/2.1.358", name: "claude")
    private static let script = process(5_151, parent: 4_242, path: "/usr/bin/python3", name: "python3")
    private static let caller = RequestContext(callerIdentity: script.identity)

    private static func process(_ pid: Int32, parent: Int32, path: String, name: String) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(
                pid: pid, startTime: UInt64(now.addingTimeInterval(-600).timeIntervalSince1970 * 1_000_000),
                uid: getuid()),
            parentPID: parent, resolvedExecutablePath: path, cwd: "/private/project",
            cpuPercent: MachineCPUShare(percent: 0), residentBytes: 1_024, basename: name)
    }

    private struct World {
        let fixture: DaemonFixture
        var running: RunningDaemon

        func cycle(after seconds: TimeInterval = 5) async {
            fixture.clock.advance(by: seconds)
            await running.daemon.runSamplingCycle()
        }

        func row() async throws -> AgentSession {
            let current = await running.daemon.shared.snapshot()
            return try XCTUnwrap(current?.agents.first { $0.pid == SessionWaitDaemonTests.agent.identity.pid })
        }

        func hook(
            _ name: String, prompt: String? = nil, notice: Bool? = nil, tasks: [String] = [], timers: Int = 0,
            silent: Bool = false
        ) async throws {
            fixture.clock.advance(by: 1)
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .claude, event: name, sessionID: SessionWaitDaemonTests.session, cwdBasename: "project",
                timestamp: fixture.clock.now(), prompt: prompt, startedByNotice: notice, outTasks: tasks,
                timers: timers, silent: silent)), context: .unknown)
        }

        func say(_ whom: String?, _ what: String? = "сборка", overdueIn: String? = nil) async throws {
            fixture.clock.advance(by: 1)
            _ = try await running.daemon.handle(
                .setSummary(
                    overall: nil, now: "работаю", suggestions: nil,
                    waiting: whom.map { SessionWaitWord(whom: $0, what: what, overdueIn: overdueIn) },
                    knowsWaiting: true),
                context: SessionWaitDaemonTests.caller)
        }

        func ask(tasks: Int = 0, timers: Int = 0, silent: Bool = false) async throws -> [String: JSONValue] {
            try await running.daemon.handle(.checkTurnEnd(TurnEndCheck(
                vendor: .claude, sessionID: SessionWaitDaemonTests.session, at: fixture.clock.now(), tasks: tasks,
                timers: timers, silent: silent)), context: .unknown).payload
        }
    }

    private func world() async throws -> World {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true), processes: [[Self.agent, Self.script]],
            sessionMetadata: AgentSessionMetadata(name: nil, reportedState: nil, sessionIDs: [Self.session]))
        let world = World(fixture: fixture, running: try await fixture.start())
        try await world.hook("UserPromptSubmit", prompt: "собери")
        await world.cycle()
        return world
    }

    func testAWaitForAReviewIsQuietUntilTheReviewIsGone() async throws {
        let world = try await world()
        defer { world.fixture.remove() }
        await world.running.daemon.hold(reviews: ["claude \(Self.session)"])
        try await world.say("own", "ревью")
        try await world.hook("Stop")
        let since = world.fixture.clock.now()
        await world.cycle()
        let quiet = try await world.row()
        XCTAssertEqual(quiet.state, AgentSessionState.waitingInput.rawValue)
        XCTAssertNil(quiet.attention)
        XCTAssertEqual(quiet.waiting, WaitMark(for: "own", what: "ревью", since: since))
        guard case let .object(wire)? = try ProtocolCodec.encodeDomain(quiet)["waiting"] else {
            return XCTFail("no wait on the wire")
        }
        XCTAssertEqual(wire, [
            "for": .string("own"), "what": .string("ревью"), "since": .string(ProtocolCodec.wireMoment(since)),
        ])

        await world.running.daemon.hold(reviews: [])
        await world.cycle()
        let calling = try await world.row()
        XCTAssertEqual(calling.attention, SessionAttention.unseen.rawValue)
        XCTAssertNil(calling.waiting)
        await world.running.runtime.shutdown()
    }

    /// The Mac's sleep is no time of the wait; the limit passed calls once,
    /// and «Видел» holds over a restart of the helper.
    func testALimitSeenIsNotCalledAgainByARestartedHelper() async throws {
        var world = try await world()
        defer { world.fixture.remove() }
        try await world.say("own", "ответ сервера", overdueIn: "2m")
        try await world.hook("Stop", timers: 1)
        let since = world.fixture.clock.now()
        await world.cycle()
        world.fixture.clock.sleep(for: 7_200)
        await world.cycle()
        let slept = try await world.row()
        XCTAssertEqual(slept.waiting?.isOwn, true)
        XCTAssertNil(slept.waiting?.overdue)
        XCTAssertNil(slept.attention)

        await world.cycle(after: 120)
        let late = try await world.row()
        XCTAssertEqual(late.waiting?.overdue, true)
        XCTAssertEqual(late.waiting?.since, since)
        XCTAssertEqual(late.attention, SessionAttention.unseen.rawValue)
        _ = try await world.running.daemon.handle(.acknowledgeSession(late.id, since: since), context: .unknown)
        await world.running.runtime.shutdown()

        world.running = try await world.fixture.start()
        await world.cycle()
        await world.cycle()
        let again = try await world.row()
        XCTAssertEqual(again.state, AgentSessionState.waitingInput.rawValue)
        XCTAssertEqual(again.waiting?.since, since)
        XCTAssertEqual(again.waiting?.overdue, true)
        XCTAssertEqual(again.attention, SessionAttention.seen.rawValue)
        await world.running.runtime.shutdown()
    }

    /// Nor is a wait the session said nothing of (task 550).
    func testAWaitNobodyNamedAndSeenIsNotCalledAgainByARestartedHelper() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true), processes: [[Self.agent]],
            sessionMetadata: AgentSessionMetadata(
                name: nil, reportedState: .waitingInput, stateReportedAt: Self.now, sessionIDs: [Self.session]))
        defer { fixture.remove() }
        var world = World(fixture: fixture, running: try await fixture.start())
        await world.cycle()
        let calling = try await world.row()
        XCTAssertEqual(calling.attention, SessionAttention.unseen.rawValue)
        _ = try await world.running.daemon.handle(
            .acknowledgeSession(calling.id, since: calling.waitingSince), context: .unknown)
        await world.running.runtime.shutdown()

        world.running = try await fixture.start()
        for _ in 0..<3 {
            await world.cycle()
            let again = try await world.row()
            XCTAssertEqual(again.attention, SessionAttention.seen.rawValue)
            XCTAssertEqual(again.waitingSince, calling.waitingSince)
        }
        await world.running.runtime.shutdown()
    }

    /// A silent turn of a notice keeps the owner's wait, one that spoke
    /// takes it, and the owner's message does.
    func testTheTurnsOfTheSessionWeighItsWord() async throws {
        let world = try await world()
        defer { world.fixture.remove() }
        try await world.say("owner", "какой вариант взять")
        try await world.hook("Stop")
        let since = world.fixture.clock.now()
        await world.cycle()
        let asked = try await world.row()
        XCTAssertEqual(asked.waitingSince, since)
        XCTAssertEqual(asked.waiting?.what, "какой вариант взять")

        for line in [nil, "Saqlume: the phone is yours"] {
            try await world.hook("UserPromptSubmit", prompt: line, notice: line == nil ? true : nil)
            await world.cycle()
            let carried = try await world.row()
            XCTAssertEqual(carried.waiting, WaitMark(for: "owner", since: since, carried: true))
            try await world.hook("Stop", silent: true)
            await world.cycle()
            let same = try await world.row()
            XCTAssertEqual(same.waitingSince, since)
        }
        try await world.hook("UserPromptSubmit", prompt: "второй")
        try await world.hook("Stop")
        await world.cycle()
        let answered = try await world.row()
        XCTAssertNil(answered.waiting)
        await world.running.runtime.shutdown()
    }

    func testAWaitNotToBeSaidIsRefusedAndChangesNothing() async throws {
        let world = try await world()
        defer { world.fixture.remove() }
        for (whom, what, term) in [
            ("nobody", "сборка", nil), ("own", nil, nil), ("own", " ", nil), ("owner", "ответ", "30m"),
            ("own", "сборка", "30s"), ("own", "сборка", "49h"), ("own", "сборка", "soon"),
            ("own", String(repeating: "ж", count: 301), nil),
        ] as [(String, String?, String?)] {
            do {
                try await world.say(whom, what, overdueIn: term)
                XCTFail("\(whom) \(what ?? "") \(term ?? "")")
            } catch let refusal as SessionSummaryRefusal {
                XCTAssertEqual(refusal.routeFailureCode, "summary_waiting")
            }
        }
        let summaries = await world.running.daemon.sessionSummaries
        XCTAssertNil(summaries.summary(vendor: .claude, ids: [Self.session])?.now)
        XCTAssertNil(summaries.wait(vendor: .claude, ids: [Self.session]))
        await world.running.runtime.shutdown()
    }

    func testTheGuardAsksOnlyASessionThatOwesAWord() async throws {
        let world = try await world()
        defer { world.fixture.remove() }
        var answer = try await world.ask(tasks: 1)
        XCTAssertEqual(answer["ask"], .bool(false), "its tool has no field yet")
        try await world.say(nil)
        answer = try await world.ask(tasks: 1)
        XCTAssertEqual(answer, ["ask": .bool(true)])
        answer = try await world.ask(timers: 1)
        XCTAssertEqual(answer["ask"], .bool(true))
        answer = try await world.ask()
        XCTAssertEqual(answer["ask"], .bool(false), "nothing will wake it")
        await world.running.daemon.hold(reviews: ["claude \(Self.session)"])
        answer = try await world.ask()
        XCTAssertEqual(answer["ask"], .bool(true), "the review will")

        try await world.say("own", "сборка")
        answer = try await world.ask(tasks: 1)
        XCTAssertEqual(answer["ask"], .bool(false), "it said")
        try await world.hook("Stop", tasks: ["b"])
        // A notice's turn that spoke takes the word, whichever comes first,
        // the `Stop` or the question.
        try await world.hook("UserPromptSubmit", notice: true)
        world.fixture.clock.advance(by: 1)
        answer = try await world.ask(tasks: 1, silent: true)
        XCTAssertEqual(answer["ask"], .bool(false))
        answer = try await world.ask(tasks: 1)
        XCTAssertEqual(answer, ["ask": .bool(true), "what": .string("сборка")])
        try await world.hook("Stop", tasks: ["b"])
        answer = try await world.ask(tasks: 1)
        XCTAssertEqual(answer, ["ask": .bool(true), "what": .string("сборка")])

        // Only a session of the owner's offers its end.
        let row = try await world.row()
        _ = try await world.running.daemon.handle(.setSessionOwn(.session(row.id), own: true), context: .inProcess)
        _ = try await world.running.daemon.handle(.readyToEnd, context: Self.caller)
        answer = try await world.ask(tasks: 1)
        XCTAssertEqual(answer["ask"], .bool(false), "it may be ended")
        await world.running.runtime.shutdown()
    }

    /// The owner's acceptance came in the middle of the turn that had said it
    /// waits for it, and the session wrapped up in that same turn: it waits
    /// for nothing, or the window would not ask whether to end it (task 621).
    func testASessionThatMayBeEndedWaitsForNothingItNamedBefore() async throws {
        for whom in ["owner", "own"] {
            var world = try await world()
            defer { world.fixture.remove() }
            // The review keeps a word of its own work standing.
            await world.running.daemon.hold(reviews: whom == "own" ? ["claude \(Self.session)"] : [])
            let row = try await world.row()
            _ = try await world.running.daemon.handle(
                .setSessionOwn(.session(row.id), own: true), context: .inProcess)
            // The helper hears the turn's beginning only of a session it
            // knows to have the field.
            try await world.say(nil)
            try await world.hook("UserPromptSubmit", prompt: "покажи")
            try await world.say(whom, "твою приёмку")
            try await world.hook("UserPromptSubmit", prompt: "Saqlume: the owner closed the task")
            try await world.say(nil)
            // A line said with no `waiting` takes nothing away (task 529).
            let said = await world.running.daemon.sessionSummaries.wait(vendor: .claude, ids: [Self.session])
            XCTAssertEqual(said?.word?.what, "твою приёмку", whom)
            world.fixture.clock.advance(by: 1)
            let answer = try await world.running.daemon.handle(.readyToEnd, context: Self.caller).payload
            XCTAssertEqual(answer["asks_owner"], .bool(true), whom)
            try await world.hook("Stop")
            await world.cycle()
            let done = try await world.row()
            XCTAssertNil(done.waiting, whom)
            XCTAssertNotNil(done.summary?.readyToEndAt, whom)
            await world.running.runtime.shutdown()

            world.running = try await world.fixture.start()
            let book = await world.running.daemon.sessionSummaries
            let kept = try XCTUnwrap(book.wait(vendor: .claude, ids: [Self.session]), whom)
            XCTAssertNil(kept.word, whom)
            XCTAssertTrue(kept.knows, whom)
            await world.running.runtime.shutdown()
        }
    }

    /// What it names after it said it may be ended stands.
    func testAWaitNamedAfterTheSessionMayBeEndedStands() async throws {
        let world = try await world()
        defer { world.fixture.remove() }
        let row = try await world.row()
        _ = try await world.running.daemon.handle(.setSessionOwn(.session(row.id), own: true), context: .inProcess)
        try await world.say("owner", "твою приёмку")
        world.fixture.clock.advance(by: 1)
        _ = try await world.running.daemon.handle(.readyToEnd, context: Self.caller)
        try await world.say("owner", "какой вариант взять")
        try await world.hook("Stop")
        await world.cycle()
        let waiting = try await world.row()
        XCTAssertEqual(waiting.waiting?.what, "какой вариант взять")
        await world.running.runtime.shutdown()
    }

    /// A session told that the owner is not asked goes on, and so does its
    /// wait.
    func testASessionThatIsNotEndedStillWaits() async throws {
        let world = try await world()
        defer { world.fixture.remove() }
        try await world.say("owner", "твою приёмку")
        world.fixture.clock.advance(by: 1)
        let answer = try await world.running.daemon.handle(.readyToEnd, context: Self.caller).payload
        XCTAssertEqual(answer["asks_owner"], .bool(false))
        try await world.hook("Stop")
        await world.cycle()
        let waiting = try await world.row()
        XCTAssertEqual(waiting.waiting?.what, "твою приёмку")
        await world.running.runtime.shutdown()
    }

    /// The guard's half: the `Stop` as the bridge reads it goes with the
    /// question, and one reason asks for both fields of one call.
    func testTheGuardSendsATurnBackForAWordOfItsWait() throws {
        let run = FileManager.default.temporaryDirectory
            .appendingPathComponent("waits-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: run) }
        let due = LeaseNoticeBox(
            socketURL: run.appendingPathComponent("helper.sock"), folder: LeaseNoticeBox.summaryDueFolder)
        func input(_ extra: [String: Any] = [:]) throws -> Data {
            try JSONSerialization.data(withJSONObject: ([
                "session_id": "s", "cwd": "/tmp/project", "hook_event_name": "Stop", "stop_hook_active": false,
                "last_assistant_message": "(no content)",
                "background_tasks": [["id": "b1", "status": "running"]], "session_crons": [["id": "c"]],
            ] as [String: Any]).merging(extra) { $1 })
        }
        func reason(_ answer: Data?) throws -> String? {
            try answer.map {
                try XCTUnwrap((JSONSerialization.jsonObject(with: $0) as? [String: Any])?["reason"] as? String)
            }
        }
        let line = StubDeviceGuardLine(answer: .object(["ask": .bool(true), "what": .string("сборка")]))
        let stopGuard = SummaryStopGuard(due: due, language: .ru, waits: line)
        let alone = try XCTUnwrap(reason(stopGuard.answer(vendor: .claude, input: input(), askedAt: Self.now)))
        XCTAssertTrue(alone.hasPrefix("Saqlume: ход кончается"), alone)
        XCTAssertTrue(alone.contains("«сборка»"), alone)
        XCTAssertEqual(line.requests, [[
            "vendor": .string("claude"), "session_id": .string("s"),
            "at": .string(ProtocolCodec.wireMoment(Self.now)), "tasks": .number(1), "timers": .number(1),
            "silent": .bool(true),
        ]])
        XCTAssertNoThrow(try HelperRouteRequest.decode(kind: .checkTurnEnd, payload: line.requests[0]))

        try due.put("due", vendor: .claude, sessionID: "s")
        let both = try XCTUnwrap(reason(stopGuard.answer(vendor: .claude, input: input())))
        XCTAssertFalse(both.contains("\n\n"), "one reason for one call")
        XCTAssertTrue(both.contains("suggestions") && both.contains("Тем же вызовом передай и waiting"), both)

        // Under a note of the limit it asks of the work left (task 666).
        for due in [nil, due] {
            try due?.put("due", vendor: .claude, sessionID: "s")
            let limited = SummaryStopGuard(
                due: due, language: .ru,
                waits: StubDeviceGuardLine(answer: .object(["ask": .bool(true), "limit": .bool(true)])))
            let asked = try XCTUnwrap(reason(limited.answer(vendor: .claude, input: input())))
            XCTAssertTrue(asked.contains("лимит исчерпан") && asked.contains("for — limit"), asked)
            XCTAssertFalse(asked.contains("\n\n"), "one reason for one call")
        }

        XCTAssertNil(try stopGuard.answer(vendor: .claude, input: input(["stop_hook_active": true])))
        for answer in [JSONValue.object(["ask": .bool(false)]), nil] {
            let silent = SummaryStopGuard(due: due, waits: StubDeviceGuardLine(answer: answer))
            XCTAssertNil(try silent.answer(vendor: .claude, input: input()))
        }
    }
}

extension LiveHelperDaemon {
    /// With no desk of reviews, whose tick in the cycle would write its own.
    func hold(reviews holders: Set<String>) {
        trackerState.review = nil
        trackerState.reviewHolders = holders
    }
}
