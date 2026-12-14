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

    /// «Нет» from the window is the owner's, though Claude Code 2.1.335 says
    /// the turn it cuts by it was cut by Claude Code, a refused permission
    /// (`system`, `permission_denied`): the helper knows it cut the turn by
    /// his answer, and the row waits as after his Esc. A cut of Claude
    /// Code's own in the next turn is Claude Code's (the owner's task 189).
    func testNoFromTheWindowStaysTheOwnersThoughClaudeCodeSaysItsOwn() async throws {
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
        fixture.clock.advance(by: 1)
        try await Self.interrupt(
            source: "system", reason: "permission_denied", at: fixture.clock.now(), running: running
        )
        await running.daemon.runSamplingCycle()
        let cut = try await Self.row(of: running)
        XCTAssertEqual(cut.state, AgentSessionState.waitingInput.rawValue)
        XCTAssertNil(cut.turnFailure, "the owner's no")

        fixture.clock.advance(by: 5)
        try await Self.hook("UserPromptSubmit", at: fixture.clock.now().timeIntervalSince(Self.now), running: running)
        fixture.clock.advance(by: 1)
        try await Self.interrupt(
            source: "system", reason: "permission_denied", at: fixture.clock.now(), running: running
        )
        await running.daemon.runSamplingCycle()
        let next = try await Self.row(of: running)
        XCTAssertEqual(next.state, AgentSessionState.waitingInput.rawValue)
        XCTAssertEqual(next.turnFailure, "interrupt.permission_denied", "Claude Code's own")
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
        for name in [
            "PostToolUse", "PostToolUseFailure", "Stop", "StopFailure", "SessionEnd", "UserPromptSubmit", "Interrupt",
        ] {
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

    /// An older question left on the desk — its call failed, or its end
    /// was lost — is not the one the session asks now, though its tool and
    /// line are the same: its answers went to a hook Claude Code no longer
    /// hears, and the window marked them taken (the review of task 195,
    /// Minor-2). The guard and the event that names the question start
    /// together, a moment apart.
    func testTheRowOffersTheAnswersOfAQuestionAskedWithItAlone() {
        let ask = PermissionAsk(tool: "Bash", what: "git add *", at: Self.now)
        func pending(_ since: Date) -> PendingPermission {
            PendingPermission(
                id: "p1", sessionID: Self.session, since: since, tool: "Bash", what: "git add *", options: Self.options
            )
        }
        XCTAssertNil(ask.offering(pending(Self.now.addingTimeInterval(-60))).id, "the question before")
        XCTAssertNil(ask.offering(pending(Self.now.addingTimeInterval(60))).id, "the question after")
        XCTAssertEqual(ask.offering(pending(Self.now.addingTimeInterval(-0.5))).id, "p1")
        XCTAssertEqual(ask.offering(pending(Self.now.addingTimeInterval(0.5))).id, "p1")
    }

    /// A call that failed after Yes in the terminal says `PostToolUseFailure`
    /// in place of `PostToolUse`: the question goes all the same (the review
    /// of task 195, Minor-2).
    func testAFailedCallLetsTheQuestionGo() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        try await Self.waitForPermission(running)

        let asked = Self.ask(running.daemon)
        _ = try await Self.rowAsk(of: running, offered: true)
        try await Self.hook("PostToolUseFailure", running: running)
        guard running.daemon.permissionDesk.question(Self.key) == nil else {
            XCTFail("the failed call left the question on the desk")
            asked.cancel()
            _ = try? await asked.value
            return await running.runtime.shutdown()
        }
        let answered = try await asked.value
        XCTAssertEqual(answered.payload, ["option": .null])
        XCTAssertNil(running.daemon.permissionDesk.question(Self.key))
        // The call is over and the agent goes on with its turn.
        fixture.clock.advance(by: 2)
        await running.daemon.runSamplingCycle()
        let row = try await Self.row(of: running)
        XCTAssertEqual(row.state, AgentSessionState.working.rawValue)
        XCTAssertNil(row.permissionAsk)
        await running.runtime.shutdown()
    }

    /// A helper restarted under the question has lost the hooks' word for
    /// it, and the guard asks again: while the session's own file says a
    /// question stands on its screen since the guard asked, the row shows
    /// the desk's question and its answers, and they are answered (the
    /// review of task 195, Minor-3). Answered, the question leaves the row
    /// whole: nothing but the desk named it.
    func testAfterARestartTheRowShowsTheDesksQuestion() async throws {
        let fixture = try Self.fixture(fileAsksAt: Self.now.addingTimeInterval(-0.3))
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let before = try await Self.row(of: running)
        XCTAssertNil(before.permissionAsk)
        XCTAssertNotNil(before.askingSince)

        let asked = Self.ask(running.daemon)
        guard let ask = try await Self.rowAsk(of: running, offered: true) else {
            asked.cancel()
            _ = try? await asked.value
            return await running.runtime.shutdown()
        }
        XCTAssertEqual(ask.tool, "Bash")
        XCTAssertEqual(ask.what, "git add *")
        XCTAssertEqual(ask.options, Self.options)
        await running.daemon.runSamplingCycle()
        let again = try await Self.row(of: running)
        XCTAssertEqual(again.permissionAsk?.id, ask.id, "the next cycle keeps it")

        let taken = try await running.daemon.handle(.answerPermission(Self.answer(ask, 0)), context: .inProcess)
        XCTAssertEqual(taken.payload, ["taken": .bool(true)])
        let answered = try await asked.value
        XCTAssertEqual(answered.payload, ["option": .number(0)])
        var after = try await Self.row(of: running)
        for _ in 0..<500 where after.permissionAsk != nil {
            try await Task.sleep(for: .milliseconds(2))
            after = try await Self.row(of: running)
        }
        XCTAssertNil(after.permissionAsk)
        await running.runtime.shutdown()
    }

    /// The desk's question is not shown over another the file says: one
    /// the guard asked long before the question on the screen was answered
    /// in the terminal while no helper heard it.
    func testAfterARestartAnOlderQuestionIsNotShown() async throws {
        let fixture = try Self.fixture(fileAsksAt: Self.now.addingTimeInterval(-1))
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()

        let asked = Self.ask(running.daemon, since: Self.now.addingTimeInterval(-120))
        for _ in 0..<500 where running.daemon.permissionDesk.count == 0 {
            try await Task.sleep(for: .milliseconds(2))
        }
        XCTAssertEqual(running.daemon.permissionDesk.count, 1)
        try await Task.sleep(for: .milliseconds(50))
        await running.daemon.runSamplingCycle()
        let row = try await Self.row(of: running)
        XCTAssertNotNil(row.askingSince)
        XCTAssertNil(row.permissionAsk)
        asked.cancel()
        _ = try? await asked.value
        await running.runtime.shutdown()
    }

    /// No or Esc in the terminal says nothing but the bridge's end, not
    /// even `Stop` (the probe of 2026-12-09): the owner's next message
    /// starts a turn of its own. It is not glued to the message of the cut
    /// one, and the cut one's summary is owed no more (the review of task
    /// 195, round 2, P2-1).
    func testNoInTheTerminalEndsTheTurnForTheNextPrompt() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.cutInTheTerminal(fixture)

        try await Self.hook("UserPromptSubmit", at: 3, prompt: "second", running: running)
        let summary = running.daemon.sessionSummaries.summary(vendor: .claude, ids: [Self.session])
        XCTAssertEqual(summary?.ask, "second")
        XCTAssertNil(summary?.askBefore, "a new turn")
        let due = await running.daemon.summaryDueBox?.read(vendor: .claude, sessionID: Self.session)
        XCTAssertNil(due, "the cut turn's summary is owed no more")
        await running.runtime.shutdown()
    }

    /// A turn the scheduler or the window starts after No in the terminal
    /// carries no prompt: the cut turn's summary is owed no more either.
    func testNoInTheTerminalEndsTheTurnForATurnWithoutAPrompt() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.cutInTheTerminal(fixture)

        try await Self.hook("UserPromptSubmit", at: 3, running: running)
        let due = await running.daemon.summaryDueBox?.read(vendor: .claude, sessionID: Self.session)
        XCTAssertNil(due)
        let next = running.daemon.sessionSummaries.setAsk(
            vendor: .claude, sessionID: Self.session, ask: "second", at: Self.now.addingTimeInterval(4)
        )
        XCTAssertNil(next.askBefore)
        await running.runtime.shutdown()
    }

    /// The bridge may end for another reason than No — another hook decided
    /// first, its patience ran out, and the terminal asked —: a call of the
    /// session that ran after it says the turn went on, and the owner's next
    /// message is glued to the one before as within any turn (the review of
    /// task 195, Minor-4 of round 1, P2-1 of round 2). A `PreToolUse` alone
    /// says it no more (round 3, Minor-1): a call that runs ends with one of
    /// these.
    func testACallAfterTheBridgeGoneKeepsTheTurn() async throws {
        for call in ["PostToolUse", "PostToolUseFailure"] {
            let fixture = try Self.fixture()
            defer { fixture.remove() }
            let running = try await Self.cutInTheTerminal(fixture)

            try await Self.hook(call, at: 3, running: running)
            try await Self.hook("UserPromptSubmit", at: 4, prompt: "second", running: running)
            let summary = running.daemon.sessionSummaries.summary(vendor: .claude, ids: [Self.session])
            XCTAssertEqual(summary?.ask, "second", call)
            XCTAssertEqual(summary?.askBefore, "first", call)
            let due = await running.daemon.summaryDueBox?.read(vendor: .claude, sessionID: Self.session)
            XCTAssertEqual(due, "due", call)
            await running.runtime.shutdown()
        }
    }

    /// A word of the session stamped before the question — the call's own
    /// `PreToolUse`, the `PostToolUse` of the call before, both read off the
    /// helper's queue after the bridge's end — says nothing of how the
    /// question went; nor does a `PreToolUse` at all: a call about to start
    /// is no call that ran. The guess stands, and the owner's next message
    /// starts a turn of its own (the review of task 195, round 3, Minor-1).
    func testAWordFromBeforeTheQuestionOrACallsStartLeavesTheGuess() async throws {
        for words in [[("PreToolUse", -1.0), ("PostToolUse", -0.5)], [("PreToolUse", 3.0)]] {
            let fixture = try Self.fixture()
            defer { fixture.remove() }
            let running = try await Self.cutInTheTerminal(fixture)

            for (word, seconds) in words {
                try await Self.hook(word, at: seconds, running: running)
            }
            try await Self.hook("UserPromptSubmit", at: 4, prompt: "second", running: running)
            let named = words.map(\.0).joined(separator: ", ")
            let summary = running.daemon.sessionSummaries.summary(vendor: .claude, ids: [Self.session])
            XCTAssertEqual(summary?.ask, "second", named)
            XCTAssertNil(summary?.askBefore, named)
            let due = await running.daemon.summaryDueBox?.read(vendor: .claude, sessionID: Self.session)
            XCTAssertNil(due, named)
            await running.runtime.shutdown()
        }
    }

    /// A turn that ended by its own word after the bridge's end leaves
    /// nothing for the next one: `Stop` takes the guess away.
    func testStopAfterTheBridgeGoneLeavesTheNextTurnItsOwn() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.cutInTheTerminal(fixture)

        try await Self.hook("Stop", at: 3, running: running)
        try await running.daemon.summaryDueBox?.put("due", vendor: .claude, sessionID: Self.session)
        try await Self.hook("UserPromptSubmit", at: 4, running: running)
        let due = await running.daemon.summaryDueBox?.read(vendor: .claude, sessionID: Self.session)
        XCTAssertEqual(due, "due", "a turn of the scheduler withdraws only a notice")
        await running.runtime.shutdown()
    }

    /// «Нет» from the window on a question the desk lent the row after a
    /// helper's restart: the row stands in the file's `waitingInput`, and
    /// the turn ends for the summary all the same (the review of task 195,
    /// round 2, Minor-2).
    func testNoFromTheWindowOnALentQuestionEndsTheTurn() async throws {
        let fixture = try Self.fixture(fileAsksAt: Self.now.addingTimeInterval(-0.3))
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        running.daemon.sessionSummaries.setAsk(vendor: .claude, sessionID: Self.session, ask: "first", at: Self.now)
        try await running.daemon.summaryDueBox?.put("due", vendor: .claude, sessionID: Self.session)

        let asked = Self.ask(running.daemon)
        guard let ask = try await Self.rowAsk(of: running, offered: true) else {
            asked.cancel()
            _ = try? await asked.value
            return await running.runtime.shutdown()
        }
        let lent = try await Self.row(of: running)
        XCTAssertEqual(lent.state, AgentSessionState.waitingInput.rawValue)
        let taken = try await running.daemon.handle(.answerPermission(Self.answer(ask, 2)), context: .inProcess)
        XCTAssertEqual(taken.payload, ["taken": .bool(true)])
        _ = try await asked.value

        let due = await running.daemon.summaryDueBox?.read(vendor: .claude, sessionID: Self.session)
        XCTAssertNil(due)
        let next = running.daemon.sessionSummaries.setAsk(
            vendor: .claude, sessionID: Self.session, ask: "second", at: Self.now.addingTimeInterval(3)
        )
        XCTAssertNil(next.askBefore)
        await running.runtime.shutdown()
    }

    // MARK: - Fixture

    private static let key = PermissionDesk.Key(vendor: .claude, sessionID: session)

    private static func ask(
        _ daemon: LiveHelperDaemon, by pid: Int32 = getpid(), since: Date = now
    ) -> Task<HelperRouteResponse, any Error> {
        let ask = PermissionQuestionAsk(
            vendor: .claude, sessionID: session, pid: pid, tool: "Bash", what: "git add *", options: options,
            since: since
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

    private static func hook(
        _ event: String, subagent: String? = nil, at seconds: TimeInterval = 1, prompt: String? = nil,
        running: RunningDaemon
    ) async throws {
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: event, sessionID: session, cwdBasename: "project",
            timestamp: now.addingTimeInterval(seconds), subagentID: subagent, prompt: prompt
        )), context: .unknown)
    }

    /// Claude Code's `Interrupt` of the session, saying who cut the turn
    /// and why.
    private static func interrupt(
        source: String, reason: String, at moment: Date, running: RunningDaemon
    ) async throws {
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "Interrupt", sessionID: session, cwdBasename: "project",
            timestamp: moment, stopReason: reason, interruptSource: source
        )), context: .unknown)
    }

    /// A session asked «first», owing its summary, whose question of
    /// permission was answered No in the terminal: the bridge gone, the row
    /// waits for input, and nothing else is said.
    private static func cutInTheTerminal(_ fixture: DaemonFixture) async throws -> RunningDaemon {
        let running = try await fixture.start()
        try await waitForPermission(running)
        running.daemon.sessionSummaries.setAsk(vendor: .claude, sessionID: session, ask: "first", at: now)
        try await running.daemon.summaryDueBox?.put("due", vendor: .claude, sessionID: session)
        let bridge = try bridge()

        let asked = ask(running.daemon, by: bridge.processIdentifier)
        _ = try await rowAsk(of: running, offered: true)
        fixture.clock.advance(by: 2)
        bridge.terminate()
        _ = try await asked.value
        let row = try await rowState(of: running, becoming: .waitingInput)
        XCTAssertEqual(row.state, AgentSessionState.waitingInput.rawValue)
        try await Task.sleep(for: .milliseconds(50))
        let due = await running.daemon.summaryDueBox?.read(vendor: .claude, sessionID: session)
        XCTAssertEqual(due, "due", "the bridge's end alone is a guess")
        return running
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

    /// [fileAsksAt]: the session's own file says a question stands on its
    /// screen since then (`waiting`), as after a helper's restart, when no
    /// hook has said anything yet.
    private static func fixture(
        origin: AgentSessionOrigin = .owner, fileAsksAt: Date? = nil
    ) throws -> DaemonFixture {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[agent]]
        )
        fixture.sessionMetadataByPID = [
            agent.identity.pid: fileAsksAt.map {
                AgentSessionMetadata(
                    name: "permission-a", reportedState: .waitingInput, origin: origin, stateReportedAt: $0,
                    sessionIDs: [session], asksForAnAnswer: true
                )
            } ?? AgentSessionMetadata(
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
