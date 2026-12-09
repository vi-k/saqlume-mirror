import Foundation
@testable import SaqlumeCore
import XCTest

/// The question of permission of a Claude Code session answered from the
/// window, through the helper: the guard's question, the answers the row
/// offers, the window's answer, and the hook's events that let it go. The
/// owner's task 195, `design-2.md` and `probe-bash-edit.md`.
final class LiveHelperDaemonPermissionTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let session = "0b6c1f0e-3a7d-4c2e-9f10-1a2b3c4d5e70"
    private static let options = [
        PermissionOption(kind: .allow),
        PermissionOption(kind: .rule, text: "git add *"),
        PermissionOption(kind: .deny),
    ]

    func testTheWindowsAnswerGoesToTheGuardAndTheRowLetsItsAnswersGo() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        try await Self.waitForPermission(running)

        let asked = Self.ask(running.daemon)
        let ask = try await Self.rowAsk(of: running, offered: true)
        XCTAssertEqual(ask?.options, Self.options)
        XCTAssertEqual(ask?.tool, "Bash")

        // The next cycle builds the row again with them.
        await running.daemon.runSamplingCycle()
        let again = try await Self.row(of: running)
        XCTAssertEqual(again.permissionAsk?.id, ask?.id)

        // Not a session's word, and not a word from a caller the helper
        // cannot name.
        for context in [RequestContext(callerIdentity: Self.agent.identity), .unknown] {
            do {
                _ = try await running.daemon.handle(.answerPermission(Self.answer(ask, 1)), context: context)
                XCTFail("a session answered for the owner")
            } catch let failure as any HelperRouteFailure {
                XCTAssertEqual(failure.routeFailureCode, "owner_only_setting")
            }
        }
        // A number the question does not have.
        let none = try await running.daemon.handle(.answerPermission(Self.answer(ask, 3)), context: .inProcess)
        XCTAssertEqual(none.payload, ["taken": .bool(false)])

        let taken = try await running.daemon.handle(.answerPermission(Self.answer(ask, 1)), context: .inProcess)
        XCTAssertEqual(taken.payload, ["taken": .bool(true)])
        let answered = try await asked.value
        XCTAssertEqual(answered.type, "permission_answered")
        XCTAssertEqual(answered.payload, ["option": .number(1)])
        // Answered, it leaves the desk at once: after «Нет» Claude Code
        // says nothing more. The question itself stays while the row waits.
        let after = try await Self.rowAsk(of: running, offered: false)
        XCTAssertEqual(after?.tool, "Bash")

        let late = try await running.daemon.handle(.answerPermission(Self.answer(ask, 0)), context: .inProcess)
        XCTAssertEqual(late.payload, ["taken": .bool(false)])
        await running.runtime.shutdown()
    }

    /// Yes in the terminal runs the call and leaves the hook to its timeout:
    /// the session's `PostToolUse` lets the question go, and the guard ends
    /// saying nothing. A subagent's does not.
    func testTheCallsEndLetsTheQuestionGoUnanswered() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        try await Self.waitForPermission(running)

        let asked = Self.ask(running.daemon)
        _ = try await Self.rowAsk(of: running, offered: true)
        try await Self.hook("PostToolUse", subagent: "a1", running: running)
        XCTAssertNotNil(running.daemon.permissionDesk.question(Self.key))
        try await Self.hook("PostToolUse", running: running)
        let answered = try await asked.value
        XCTAssertEqual(answered.payload, ["option": .null])
        XCTAssertNil(running.daemon.permissionDesk.question(Self.key))
        await running.runtime.shutdown()
    }

    /// Nobody would answer a question the window cannot show: the guard is
    /// told at once and the terminal asks. A session with no row, and one a
    /// program started (`claude -p`), which would hang on it.
    func testAQuestionTheWindowCannotShowIsNotHeld() async throws {
        let unknown = try DaemonFixture(settings: Settings(sleepMode: .off, monitoringEnabled: true), processes: [[]])
        defer { unknown.remove() }
        let alone = try await unknown.start()
        await alone.daemon.runSamplingCycle()
        let none = try await Self.ask(alone.daemon).value
        XCTAssertEqual(none.payload, ["option": .null])
        XCTAssertEqual(alone.daemon.permissionDesk.count, 0)
        await alone.runtime.shutdown()

        let program = try Self.fixture(origin: .program)
        defer { program.remove() }
        let running = try await program.start()
        await running.daemon.runSamplingCycle()
        let printed = try await Self.ask(running.daemon).value
        XCTAssertEqual(printed.payload, ["option": .null])
        XCTAssertEqual(running.daemon.permissionDesk.count, 0)
        await running.runtime.shutdown()
    }

    func testAQuestionTheHelperStopsWaitingOnIsAskedAgain() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        try await Self.waitForPermission(running)

        let asked = Self.ask(running.daemon)
        _ = try await Self.rowAsk(of: running, offered: true)
        asked.cancel()
        let answered = try await asked.value
        XCTAssertEqual(answered.payload, ["option": .null, "again": .bool(true)])
        await running.runtime.shutdown()
    }

    /// «Нет» from the window is `deny` with `interrupt`: Claude Code cuts
    /// the turn and says nothing more (the probe of 2026-12-09), so the
    /// helper says it for the session, as an `Interrupt` of its own. The row
    /// waits for the owner's prompt, not for permission.
    func testNoFromTheWindowCutsTheTurn() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        try await Self.waitForPermission(running)
        let bridge = try Self.bridge()
        defer { bridge.terminate() }

        let asked = Self.ask(running.daemon, by: bridge.processIdentifier)
        let ask = try await Self.rowAsk(of: running, offered: true)
        fixture.clock.advance(by: 2)
        let taken = try await running.daemon.handle(.answerPermission(Self.answer(ask, 2)), context: .inProcess)
        XCTAssertEqual(taken.payload, ["taken": .bool(true)])
        _ = try await asked.value
        await running.daemon.runSamplingCycle()
        let row = try await Self.row(of: running)
        XCTAssertEqual(row.state, AgentSessionState.waitingInput.rawValue)
        XCTAssertNil(row.permissionAsk)
        await running.runtime.shutdown()
    }

    /// No or Esc in the terminal takes the hook away and says nothing else
    /// (the probe of 2026-12-09): the bridge gone with the question
    /// unanswered is the turn cut.
    func testTheBridgeGoneUnansweredCutsTheTurn() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        try await Self.waitForPermission(running)
        let bridge = try Self.bridge()

        let asked = Self.ask(running.daemon, by: bridge.processIdentifier)
        _ = try await Self.rowAsk(of: running, offered: true)
        fixture.clock.advance(by: 2)
        bridge.terminate()
        let answered = try await asked.value
        XCTAssertEqual(answered.payload, ["option": .null])
        let row = try await Self.rowState(of: running, becoming: .waitingInput)
        XCTAssertEqual(row.state, AgentSessionState.waitingInput.rawValue)
        await running.runtime.shutdown()
    }

    /// «Да» from the window, and a question its session's own event let go,
    /// leave the turn to the session: the call runs, and its events say the
    /// rest. The bridge's exit after them cuts nothing.
    func testYesOrTheCallsEndLeaveTheTurnAlone() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        try await Self.waitForPermission(running)
        let bridge = try Self.bridge()

        let asked = Self.ask(running.daemon, by: bridge.processIdentifier)
        let ask = try await Self.rowAsk(of: running, offered: true)
        fixture.clock.advance(by: 2)
        let taken = try await running.daemon.handle(.answerPermission(Self.answer(ask, 0)), context: .inProcess)
        XCTAssertEqual(taken.payload, ["taken": .bool(true)])
        _ = try await asked.value
        bridge.terminate()
        bridge.waitUntilExit()
        try await Task.sleep(for: .milliseconds(50))
        await running.daemon.runSamplingCycle()
        let row = try await Self.row(of: running)
        XCTAssertEqual(row.state, AgentSessionState.waitingPermission.rawValue)
        await running.runtime.shutdown()
    }

    func testTheCallsEndOrTheTurnsLetsTheQuestionGo() {
        func event(_ name: String, subagent: String? = nil) -> HookEvent {
            HookEvent(
                vendor: .claude, event: name, sessionID: Self.session, cwdBasename: "project",
                timestamp: Self.now, subagentID: subagent
            )
        }
        for name in ["PostToolUse", "Stop", "StopFailure", "SessionEnd", "UserPromptSubmit", "Interrupt"] {
            XCTAssertTrue(LiveHelperDaemon.letsThePermissionGo(event(name)), name)
        }
        // The call's own `PreToolUse` comes just before its question.
        for name in ["PreToolUse", "PermissionRequest", "Notification", "SubagentStart"] {
            XCTAssertFalse(LiveHelperDaemon.letsThePermissionGo(event(name)), name)
        }
        XCTAssertFalse(LiveHelperDaemon.letsThePermissionGo(event("PostToolUse", subagent: "a1")))
        XCTAssertFalse(LiveHelperDaemon.letsThePermissionGo(event("Stop", subagent: "a1")))
    }

    /// The row offers the guard's answers only on its own question: another
    /// tool's, or another line, is shown without them.
    func testTheRowOffersTheAnswersOfItsOwnQuestionAlone() {
        let ask = PermissionAsk(tool: "Bash", what: "git add *", at: Self.now)
        let pending = PendingPermission(
            id: "p1", sessionID: Self.session, since: Self.now, tool: "Bash", what: "git add *", options: Self.options
        )
        XCTAssertEqual(ask.offering(pending).id, "p1")
        XCTAssertEqual(ask.offering(pending).sessionId, Self.session)
        XCTAssertEqual(ask.offering(pending).options, Self.options)
        XCTAssertNil(ask.offering(nil).options)
        XCTAssertNil(ask.offering(pending).offering(nil).id, "the answers go with the desk's question")
        let other = PendingPermission(
            id: "p2", sessionID: Self.session, since: Self.now, tool: "Bash", what: "git push", options: Self.options
        )
        XCTAssertNil(ask.offering(other).id)
    }

    // MARK: - Fixture

    private static let key = PermissionDesk.Key(vendor: .claude, sessionID: session)

    private static func ask(
        _ daemon: LiveHelperDaemon, by pid: Int32 = getpid()
    ) -> Task<HelperRouteResponse, any Error> {
        let ask = PermissionQuestionAsk(
            vendor: .claude, sessionID: session, pid: pid, tool: "Bash", what: "git add *", options: options,
            since: now
        )
        return Task.detached { try await daemon.handle(.askPermission(ask), context: .unknown) }
    }

    /// A process standing for the bridge, to go away when the case says.
    private static func bridge() throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["30"]
        try process.run()
        return process
    }

    /// The session's row once a cycle says [state], built again until it
    /// does: the helper says the turn's end from a task of its own.
    private static func rowState(
        of running: RunningDaemon, becoming state: AgentSessionState
    ) async throws -> AgentSession {
        for _ in 0..<200 {
            await running.daemon.runSamplingCycle()
            let row = try await row(of: running)
            if row.state == state.rawValue { return row }
            try await Task.sleep(for: .milliseconds(5))
        }
        return try await row(of: running)
    }

    private static func answer(_ ask: PermissionAsk?, _ option: Int) -> PermissionAnswer {
        PermissionAnswer(vendor: .claude, sessionID: session, id: ask?.id ?? "", option: option)
    }

    private static func hook(_ event: String, subagent: String? = nil, running: RunningDaemon) async throws {
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: event, sessionID: session, cwdBasename: "project",
            timestamp: now.addingTimeInterval(1), subagentID: subagent
        )), context: .unknown)
    }

    /// The row waiting for permission on the hooks' word, with the question
    /// the bridge named.
    private static func waitForPermission(_ running: RunningDaemon) async throws {
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "PermissionRequest", sessionID: session, cwdBasename: "project",
            timestamp: now, askedTool: "Bash", askedWhat: "git add *"
        )), context: .unknown)
        await running.daemon.runSamplingCycle()
        let waiting = try await row(of: running)
        XCTAssertEqual(waiting.permissionAsk?.tool, "Bash")
    }

    /// The question on the session's row, once its answers are there or
    /// gone as [offered] says: the row is republished from a task of its
    /// own.
    private static func rowAsk(of running: RunningDaemon, offered: Bool) async throws -> PermissionAsk? {
        for _ in 0..<500 {
            let ask = try await row(of: running).permissionAsk
            if (ask?.options != nil) == offered { return ask }
            try await Task.sleep(for: .milliseconds(2))
        }
        XCTFail(offered ? "no answers on the row" : "the answers stayed on the row")
        return nil
    }

    private static func row(of running: RunningDaemon) async throws -> AgentSession {
        let current = await running.daemon.shared.snapshot()
        let snapshot = try XCTUnwrap(current)
        return try XCTUnwrap(snapshot.agents.first { $0.pid == agent.identity.pid })
    }

    private static func fixture(origin: AgentSessionOrigin = .owner) throws -> DaemonFixture {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[agent]]
        )
        fixture.sessionMetadataByPID = [
            agent.identity.pid: AgentSessionMetadata(
                name: "permission-a", reportedState: nil, origin: origin, sessionID: session
            ),
        ]
        return fixture
    }

    private static let agent = ProcessSnapshot(
        identity: ProcessIdentity(
            pid: 4_344,
            startTime: UInt64(now.addingTimeInterval(-3_600).timeIntervalSince1970 * 1_000_000),
            uid: getuid()
        ),
        parentPID: 1,
        resolvedExecutablePath: "/private/home/.local/share/claude/versions/2.1.340",
        cwd: "/private/project",
        cpuPercent: MachineCPUShare(percent: 0),
        residentBytes: 1_024,
        basename: "claude"
    )
}
