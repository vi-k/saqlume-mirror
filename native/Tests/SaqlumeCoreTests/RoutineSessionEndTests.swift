import Foundation
import XCTest
@testable import SaqlumeCore

/// How the helper ends the session of a periodic run (task 321): a Codex
/// thread's turn through Codex's server, then its console through the window.
final class RoutineSessionEndTests: XCTestCase {
    /// Answers as told, and notes what it was asked and how many calls the
    /// window had had by then.
    private actor Turns: CodexTurnStopping {
        let outcome: CodexTurnStop
        private(set) var threads: [String] = []
        private(set) var callsBefore: [Int] = []
        private var window: FixtureWindow?

        init(_ outcome: CodexTurnStop) { self.outcome = outcome }
        func watch(_ window: FixtureWindow) { self.window = window }
        func stopTurns(ofThread thread: String) async -> CodexTurnStop {
            threads.append(thread)
            if let window { callsBefore.append(await window.calls.count) }
            return outcome
        }
    }

    private func order(_ holder: String, idle: Bool = false) -> RoutineSessionEnd {
        RoutineSessionEnd(project: "/p", routineKey: .of("tools"), run: "1-1", holder: holder, process: nil, idle: idle)
    }

    /// What the helper says of [order] with the window open or not, and what
    /// was asked of Codex's server and of the window.
    private func end(
        _ order: RoutineSessionEnd, _ outcome: CodexTurnStop, window open: Bool
    ) async throws -> (ended: Bool, threads: [String], calls: [String], callsBefore: [Int]) {
        let turns = Turns(outcome)
        let fixture = try DaemonFixture()
        defer { fixture.remove() }
        fixture.codexTurns = turns
        let running = try await fixture.start()
        var window: FixtureWindow?
        if open {
            let opened = try await FixtureWindow.open(on: running.daemon, answering: [:])
            await turns.watch(opened)
            window = opened
        }
        let ended = await running.daemon.endRoutineSession(order)
        let calls = await window?.calls.map(\.name) ?? []
        await window?.close()
        await running.runtime.shutdown()
        return (ended, await turns.threads, calls, await turns.callsBefore)
    }

    func testACodexTurnIsStoppedBeforeItsConsoleIsClosed() async throws {
        let done = try await end(order("codex thread-a"), .stopped, window: true)
        XCTAssertTrue(done.ended)
        XCTAssertEqual(done.threads, ["thread-a"])
        XCTAssertEqual(done.calls, ["routine_end"])
        XCTAssertEqual(done.callsBefore, [0], "the turn first")
    }

    func testACodexTurnIsStoppedWithoutTheWindow() async throws {
        let done = try await end(order("codex thread-a"), .stopped, window: false)
        XCTAssertTrue(done.ended)
        XCTAssertEqual(done.threads, ["thread-a"])
    }

    /// A thread not on the shared server is a codex of its own in its
    /// terminal: ended with it, and only with it.
    func testAThreadOfItsOwnServerEndsWithItsTerminal() async throws {
        let closed = try await end(order("codex thread-a"), .absent, window: true)
        XCTAssertTrue(closed.ended)
        let left = try await end(order("codex thread-a"), .absent, window: false)
        XCTAssertFalse(left.ended)
    }

    /// The console closed stops no turn the server would not stop.
    func testATurnNotStoppedIsSaidSo() async throws {
        let done = try await end(order("codex thread-a"), .failed("overdue"), window: true)
        XCTAssertFalse(done.ended)
        XCTAssertEqual(done.calls, ["routine_end"], "its console is closed all the same")
    }

    /// A run that ended «nothing» lets its turn end by itself, and a Claude
    /// session is none of Codex's.
    func testNoTurnIsStoppedForAnIdleEndOrAClaudeSession() async throws {
        let idle = try await end(order("codex thread-a", idle: true), .stopped, window: true)
        XCTAssertEqual(idle.threads, [])
        XCTAssertEqual(idle.calls, ["routine_end"])
        let claude = try await end(order("claude conv-a"), .stopped, window: true)
        XCTAssertEqual(claude.threads, [])
        XCTAssertEqual(claude.calls, ["routine_end"])
    }

    /// A helper started in the middle of a run: its first cycle ticks before
    /// it has looked at any session, and the run of a live one goes on.
    func testTheFirstCycleOfANewHelperKeepsARunGoing() async throws {
        typealias World = TrackerSleepingHolderTests
        let project = try World.projectPath()
        defer { World.removeProject(project) }
        let (fixture, running) = try await World.start(agentCwd: project)
        defer { fixture.remove() }
        _ = try await running.daemon.handle(
            try World.change(project, ["kind": .string("create")]), context: World.windowCaller)
        let folder = project + "/.tracker/routines/mail"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let begun = RoutineFormat.stamp(World.now.addingTimeInterval(-60), zone: .current)
        try """
            ---
            title: Mail
            order: 4096
            status: open
            rule: every 1h
            runner: agent
            agent: claude
            limit: 2h
            runs: 1
            run: mail-1 schedule \(begun) \(begun) agent \(begun)
            session: claude \(World.claudeSession)
            ---
            Look at the mail.

            """.write(toFile: folder + "/routine.md", atomically: false, encoding: .utf8)
        try "".write(toFile: folder + "/runs.jsonl", atomically: false, encoding: .utf8)
        await running.daemon.noteRoutineChange(project: project)
        let made = await running.daemon.trackerState.routine
        let desk = try XCTUnwrap(made)
        func phase() async -> RoutinePhase? { await desk.summary.first?.phase }
        var now = await phase()
        XCTAssertEqual(now, .agent)
        let seen = await running.daemon.sessionRegistry.hasCycled
        XCTAssertFalse(seen, "the case is about a helper that has seen no session")

        // The loop's own first turn ticked with no task yet; the next is due
        // in a minute.
        fixture.clock.advance(by: 61)
        await running.daemon.runSamplingCycle()

        now = await phase()
        XCTAssertEqual(now, .agent, "the run goes on")
        fixture.clock.advance(by: 61)
        await running.daemon.runSamplingCycle()
        now = await phase()
        XCTAssertEqual(now, .agent, "its session is seen alive")
        await running.runtime.shutdown()
    }

    /// The session the window started cannot sign in and never takes its run
    /// (task 366): the helper knows it by its name among the live ones, and
    /// the run ends with that word, told to end the same session.
    func testARunWhoseSessionCannotSignInEndsWithThatThroughTheHelper() async throws {
        typealias World = TrackerSleepingHolderTests
        let project = try World.projectPath()
        defer { World.removeProject(project) }
        let (fixture, running) = try await World.start(agentCwd: project, name: "app@mail·1")
        defer { fixture.remove() }
        _ = try await running.daemon.handle(
            try World.change(project, ["kind": .string("create")]), context: World.windowCaller)
        let folder = project + "/.tracker/routines/mail"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let begun = RoutineFormat.stamp(World.now, zone: .current)
        try """
            ---
            title: Mail
            order: 4096
            status: open
            rule: every 1h
            runner: agent
            agent: claude
            limit: 2h
            runs: 1
            run: mail-1 schedule \(begun) \(begun) launching \(begun)
            ---
            Look at the mail.

            """.write(toFile: folder + "/routine.md", atomically: false, encoding: .utf8)
        let history = folder + "/runs.jsonl"
        try "".write(toFile: history, atomically: false, encoding: .utf8)
        await running.daemon.noteRoutineChange(project: project)
        await running.daemon.runSamplingCycle()
        XCTAssertEqual(try String(contentsOfFile: history, encoding: .utf8), "", "it is on its way")

        let launch = RoutineLaunch(
            project: project, routineKey: .of("mail"), run: "mail-1", agent: "claude", login: nil, model: nil, prompt: "")
        let found = await running.daemon.routineTickFacts().started(launch)
        XCTAssertEqual(found?.holder, "claude \(World.claudeSession)")
        XCTAssertEqual(found?.process?.pid, 4_141)
        XCTAssertNil(found?.turnFailure)

        fixture.clock.advance(by: 5)
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "StopFailure", sessionID: World.claudeSession, cwdBasename: "app",
            timestamp: fixture.clock.now(), failure: "authentication_failed",
            failureText: "Login reached its time limit · Please run /login")), context: .unknown)
        await running.daemon.runSamplingCycle()
        fixture.clock.advance(by: 61)
        await running.daemon.runSamplingCycle()

        let line = try XCTUnwrap(
            RoutineFormat.runs(in: try String(contentsOfFile: history, encoding: .utf8)).first)
        XCTAssertEqual(line.why, "login failed")
        XCTAssertEqual(line.session, "claude \(World.claudeSession)")
        await running.runtime.shutdown()
    }

    /// With the sessions not watched they are never looked at: the tick does
    /// not wait for it, or a run would hold its task for good.
    func testARunIsDecidedWithTheSessionsNotWatched() async throws {
        let fixture = try DaemonFixture(settings: Settings(sleepMode: .off, monitoringEnabled: false))
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let looked = await running.daemon.sessionRegistry.hasCycled
        XCTAssertFalse(looked)
        let facts = await running.daemon.routineTickFacts()
        XCTAssertTrue(facts.sessionsSeen)
        await running.runtime.shutdown()
    }
}
