import Foundation
@testable import SaqlumeCore
import XCTest

/// The picker of a Claude Code session through the helper: the guard's
/// question, the row that carries it, the window's answer, and the hook's
/// events that let it go.
final class LiveHelperDaemonPickerTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let sessionA = "0b6c1f0e-3a7d-4c2e-9f10-1a2b3c4d5e6f"
    private static let colour = PickerQuestion(
        question: "Which colour?", header: "Colour",
        options: [PickerOption(label: "Red", description: nil), PickerOption(label: "Blue", description: nil)],
        multiSelect: false
    )

    func testTheWindowsAnswerGoesToTheGuardAndTheRowLetsThePickerGo() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()

        let asked = Self.ask(running.daemon)
        let picker = try await Self.rowPicker(of: running, present: true)
        XCTAssertEqual(picker?.questions, [Self.colour])

        // The next cycle builds the row again with it.
        await running.daemon.runSamplingCycle()
        let again = try await Self.row(of: running)
        XCTAssertEqual(again.picker?.id, picker?.id)

        // Not a session's word, and not a word from a caller the helper
        // cannot name.
        for context in [RequestContext(callerIdentity: Self.agent.identity), .unknown] {
            do {
                _ = try await running.daemon.handle(.answerPicker(Self.answer(picker, "Blue")), context: context)
                XCTFail("a session answered for the owner")
            } catch let failure as any HelperRouteFailure {
                XCTAssertEqual(failure.routeFailureCode, "owner_only_setting")
            }
        }

        let taken = try await running.daemon.handle(.answerPicker(Self.answer(picker, "Blue")), context: .inProcess)
        XCTAssertEqual(taken.payload, ["taken": .bool(true)])
        let answered = try await asked.value
        XCTAssertEqual(answered.type, "picker_answered")
        XCTAssertEqual(answered.payload, ["answers": .array([.string("Blue")])])
        _ = try await Self.rowPicker(of: running, present: false)

        // Late: the picker no longer waits.
        let late = try await running.daemon.handle(.answerPicker(Self.answer(picker, "Red")), context: .inProcess)
        XCTAssertEqual(late.payload, ["taken": .bool(false)])
        await running.runtime.shutdown()
    }

    /// «Submit» with no answer, as the terminal's: the question unanswered
    /// goes to the guard as `null`, for it to leave the question out of
    /// Claude Code's `answers` (the owner, 2026-12-10).
    func testTheWindowsAnswerWithNoWordGoesToTheGuard() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()

        let asked = Self.ask(running.daemon)
        let picker = try await Self.rowPicker(of: running, present: true)
        let taken = try await running.daemon.handle(.answerPicker(Self.answer(picker, nil)), context: .inProcess)
        XCTAssertEqual(taken.payload, ["taken": .bool(true)])
        let answered = try await asked.value
        XCTAssertEqual(answered.payload, ["answers": .array([.null])])
        _ = try await Self.rowPicker(of: running, present: false)
        await running.runtime.shutdown()
    }

    /// The owner's Esc on the card in the window (`decline_picker`): the
    /// owner's alone, told to the waiting guard as `declined`, and the turn
    /// its `deny` with `interrupt` stops ends here too, Claude Code saying
    /// nothing more of it: the row waits for the owner's prompt, and the
    /// cut turn's summary is owed no more (the owner's task 209).
    func testTheWindowsEscDeclinesThePickerAndCutsTheTurn() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        // The picker's own question of permission, as the hooks say it.
        try await Self.hook("PermissionRequest", prompt: nil, running: running)
        await running.daemon.runSamplingCycle()
        let waiting = try await Self.row(of: running)
        XCTAssertEqual(waiting.state, AgentSessionState.waitingPermission.rawValue)
        running.daemon.sessionSummaries.setAsk(vendor: .claude, sessionID: Self.sessionA, ask: "first", at: Self.now)
        try await running.daemon.summaryDueBox?.put("due", vendor: .claude, sessionID: Self.sessionA)

        let asked = Self.ask(running.daemon)
        let picker = try await Self.rowPicker(of: running, present: true)
        let decline = PickerDecline(vendor: .claude, sessionID: Self.sessionA, id: picker?.id ?? "")
        for context in [RequestContext(callerIdentity: Self.agent.identity), .unknown] {
            do {
                _ = try await running.daemon.handle(.declinePicker(decline), context: context)
                XCTFail("a session took its picker back for the owner")
            } catch let failure as any HelperRouteFailure {
                XCTAssertEqual(failure.routeFailureCode, "owner_only_setting")
            }
        }

        fixture.clock.advance(by: 2)
        let taken = try await running.daemon.handle(.declinePicker(decline), context: .inProcess)
        XCTAssertEqual(taken.type, "picker_decline")
        XCTAssertEqual(taken.payload, ["taken": .bool(true)])
        let answered = try await asked.value
        XCTAssertEqual(answered.type, "picker_answered")
        XCTAssertEqual(answered.payload, ["answers": .null, "declined": .bool(true)])
        _ = try await Self.rowPicker(of: running, present: false)
        await running.daemon.runSamplingCycle()
        let row = try await Self.row(of: running)
        XCTAssertEqual(row.state, AgentSessionState.waitingInput.rawValue)
        let due = await running.daemon.summaryDueBox?.read(vendor: .claude, sessionID: Self.sessionA)
        XCTAssertNil(due, "the cut turn's summary is owed no more")

        // Late: the picker no longer waits, and the turn is left alone.
        let late = try await running.daemon.handle(.declinePicker(decline), context: .inProcess)
        XCTAssertEqual(late.payload, ["taken": .bool(false)])
        await running.runtime.shutdown()
    }

    /// Esc on the picker in the window is the owner's, though Claude Code
    /// 2.1.335 says the turn its `deny` cuts was cut by Claude Code, a
    /// refused permission: the row waits as after his Esc in the terminal
    /// (the owner's task 189).
    func testTheWindowsEscStaysTheOwnersThoughClaudeCodeSaysItsOwn() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        try await Self.hook("PermissionRequest", prompt: nil, running: running)
        await running.daemon.runSamplingCycle()

        let asked = Self.ask(running.daemon)
        let picker = try await Self.rowPicker(of: running, present: true)
        fixture.clock.advance(by: 2)
        let decline = PickerDecline(vendor: .claude, sessionID: Self.sessionA, id: picker?.id ?? "")
        let taken = try await running.daemon.handle(.declinePicker(decline), context: .inProcess)
        XCTAssertEqual(taken.payload, ["taken": .bool(true)])
        _ = try await asked.value
        fixture.clock.advance(by: 1)
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "Interrupt", sessionID: Self.sessionA, cwdBasename: "project",
            timestamp: fixture.clock.now(), stopReason: "permission_denied", interruptSource: "system"
        )), context: .unknown)
        await running.daemon.runSamplingCycle()
        let row = try await Self.row(of: running)
        XCTAssertEqual(row.state, AgentSessionState.waitingInput.rawValue)
        XCTAssertNil(row.turnFailure, "the owner's Esc")
        await running.runtime.shutdown()
    }

    /// Esc come after the terminal's answer finds no picker: the session's
    /// turn goes on, and the helper says nothing of it.
    func testTheWindowsEscAfterTheTerminalsAnswerLeavesTheTurn() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        try await Self.hook("PermissionRequest", prompt: nil, running: running)
        let asked = Self.ask(running.daemon)
        let picker = try await Self.rowPicker(of: running, present: true)
        try await Self.hook("PostToolUse", prompt: "\u{1C}Colour →\u{1D} Red", running: running)
        _ = try await asked.value
        try await running.daemon.summaryDueBox?.put("due", vendor: .claude, sessionID: Self.sessionA)
        await running.daemon.runSamplingCycle()
        let before = try await Self.row(of: running).state

        fixture.clock.advance(by: 2)
        let decline = PickerDecline(vendor: .claude, sessionID: Self.sessionA, id: picker?.id ?? "")
        let late = try await running.daemon.handle(.declinePicker(decline), context: .inProcess)
        XCTAssertEqual(late.payload, ["taken": .bool(false)])
        await running.daemon.runSamplingCycle()
        let row = try await Self.row(of: running)
        XCTAssertEqual(row.state, before, "no Interrupt of the helper's")
        let due = await running.daemon.summaryDueBox?.read(vendor: .claude, sessionID: Self.sessionA)
        XCTAssertEqual(due, "due")
        await running.runtime.shutdown()
    }

    func testTheTerminalsAnswerLetsThePickerGoUnanswered() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()

        let asked = Self.ask(running.daemon)
        _ = try await Self.rowPicker(of: running, present: true)
        // Another tool's end, run beside the picker, says nothing of it.
        try await Self.hook("PostToolUse", prompt: nil, running: running)
        try await Self.hook("PermissionRequest", prompt: nil, running: running)
        XCTAssertNotNil(running.daemon.pickerDesk.picker(Self.key))
        // The picker's own end carries the owner's words.
        try await Self.hook("PostToolUse", prompt: "\u{1C}Colour →\u{1D} Red", running: running)
        let answered = try await asked.value
        XCTAssertEqual(answered.payload, ["answers": .null])
        _ = try await Self.rowPicker(of: running, present: false)
        await running.runtime.shutdown()
    }

    /// The end of the picker before, come after the next one was asked,
    /// leaves the next one: its moment is older. Codex's review of
    /// 2026-12-03, finding 1.
    func testALateEndOfThePickerBeforeLeavesTheNextOne() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()

        let asked = Self.ask(running.daemon, since: Self.now.addingTimeInterval(1))
        _ = try await Self.rowPicker(of: running, present: true)
        try await Self.hook("PostToolUse", prompt: "\u{1C}Colour →\u{1D} Red", running: running)
        XCTAssertNotNil(running.daemon.pickerDesk.picker(Self.key))
        try await Self.hook(
            "PostToolUse", prompt: "\u{1C}Colour →\u{1D} Blue", at: Self.now.addingTimeInterval(2), running: running
        )
        let answered = try await asked.value
        XCTAssertEqual(answered.payload, ["answers": .null])
        await running.runtime.shutdown()
    }

    /// The owner's own words go as typed: an emoji of several joined,
    /// quotes, lines, up to the longest answer. Cleaned as the agent's
    /// words are, the first of them was refused. Codex's review of
    /// 2026-12-03, finding 4.
    func testTheOwnersWordsGoAsTyped() throws {
        func decode(_ word: String) throws -> [String?]? {
            let request = try HelperRouteRequest.decode(kind: .answerPicker, payload: [
                "vendor": .string("claude"), "session_id": .string(Self.sessionA), "id": .string("p1"),
                "answers": .array([.string(word)]),
            ])
            guard case let .answerPicker(answer) = request else { return nil }
            return answer.answers
        }
        for word in [
            "Спросить 👩‍💻, \"да\"", "строка\n\n  ещё\u{00AD}",
            String(repeating: "я", count: PickerQuestion.longestText),
            String(repeating: "👩‍💻", count: PickerQuestion.longestText),
            // Every option of several choices, each as long as a label
            // may be, and his own words after them (the owner, 2026-12-10).
            (Array(repeating: String(repeating: "л", count: PickerQuestion.longestName), count: PickerQuestion.mostOptions)
                + [String(repeating: "я", count: PickerQuestion.longestText)]).joined(separator: ", "),
        ] {
            XCTAssertEqual(try decode(word), [word])
        }
        for word in [String(repeating: "я", count: PickerQuestion.longestAnswer + 1), " \n "] {
            XCTAssertThrowsError(try decode(word))
        }
    }

    /// A question left unanswered by «Submit» is `null` in its place, as
    /// the route's fixture, which the window reads too, says (the owner,
    /// 2026-12-10).
    func testAQuestionUnansweredIsNull() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("protocol/fixtures/requests/answer_picker.jsonl")
        var read: [[String?]] = []
        for line in try String(contentsOf: url, encoding: .utf8).split(separator: "\n") {
            guard case let .object(message) = try JSONDecoder().decode(JSONValue.self, from: Data(line.utf8)),
                  case let .object(payload)? = message["payload"],
                  case let .answerPicker(answer) = try HelperRouteRequest.decode(kind: .answerPicker, payload: payload)
            else { return XCTFail(String(line)) }
            read.append(answer.answers)
        }
        XCTAssertEqual(read, [["Blue"], ["Red", nil], [nil, nil]])
    }

    func testAPickerTheHelperStopsWaitingOnIsAskedAgain() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()

        let asked = Self.ask(running.daemon)
        _ = try await Self.rowPicker(of: running, present: true)
        asked.cancel()
        let answered = try await asked.value
        XCTAssertEqual(answered.payload, ["answers": .null, "again": .bool(true)])
        await running.runtime.shutdown()
    }

    func testTheEndOfTheTurnLetsThePickerGo() {
        func event(_ name: String, prompt: String? = nil, subagent: String? = nil) -> HookEvent {
            HookEvent(
                vendor: .claude, event: name, sessionID: Self.sessionA, cwdBasename: "project",
                timestamp: Self.now, subagentID: subagent, prompt: prompt
            )
        }
        for name in ["Stop", "StopFailure", "SessionEnd", "UserPromptSubmit", "Interrupt"] {
            XCTAssertTrue(LiveHelperDaemon.letsThePickerGo(event(name)), name)
        }
        XCTAssertTrue(LiveHelperDaemon.letsThePickerGo(event("PostToolUse", prompt: "x")))
        XCTAssertFalse(LiveHelperDaemon.letsThePickerGo(event("PostToolUse")))
        XCTAssertFalse(LiveHelperDaemon.letsThePickerGo(event("PreToolUse")))
        XCTAssertFalse(LiveHelperDaemon.letsThePickerGo(event("PermissionRequest")))
        XCTAssertFalse(LiveHelperDaemon.letsThePickerGo(event("SubagentStop", subagent: "a1")))
        XCTAssertFalse(LiveHelperDaemon.letsThePickerGo(event("Stop", subagent: "a1")))
    }

    // MARK: - Fixture

    private static let key = PickerDesk.Key(vendor: .claude, sessionID: sessionA)

    private static func ask(_ daemon: LiveHelperDaemon, since: Date? = nil) -> Task<HelperRouteResponse, any Error> {
        let ask = PickerAsk(vendor: .claude, sessionID: sessionA, pid: getpid(), questions: [colour], since: since)
        return Task.detached { try await daemon.handle(.askPicker(ask), context: .unknown) }
    }

    private static func answer(_ picker: PendingPicker?, _ word: String?) -> PickerAnswer {
        PickerAnswer(vendor: .claude, sessionID: sessionA, id: picker?.id ?? "", answers: [word])
    }

    /// A picker that went past its guard — asked while the bridge was being
    /// swapped, task 481 — is on the row all the same, read from the job's
    /// file and marked as the console's: not at once, for the guard may be on
    /// its way, and gone at the event that ends it, before the next cycle.
    func testAPickerNoGuardHoldsIsReadFromTheJobsFile() async throws {
        let fixture = try Self.fixture(askingSince: Self.now)
        defer { fixture.remove() }
        fixture.claudeJobs.set([Self.job(asks: [Self.colour], writtenAt: Self.now)])
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        var row = try await Self.row(of: running)
        XCTAssertNil(row.consoleQuestions, "its guard may be on its way")

        fixture.clock.advance(by: 5)
        await running.daemon.runSamplingCycle()
        row = try await Self.row(of: running)
        XCTAssertEqual(row.consoleQuestions, [Self.colour])
        XCTAssertNil(row.picker, "nothing here can answer it")

        try await Self.hook("PostToolUse", prompt: "Blue", at: Self.now.addingTimeInterval(6), running: running)
        row = try await Self.row(of: running)
        XCTAssertNil(row.consoleQuestions)
        await running.runtime.shutdown()
    }

    /// The guard's card and the file's question are never on a row together.
    func testAPickerItsGuardHoldsIsNotReadFromTheJobsFile() async throws {
        let fixture = try Self.fixture(askingSince: Self.now)
        defer { fixture.remove() }
        fixture.claudeJobs.set([Self.job(asks: [Self.colour], writtenAt: Self.now)])
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let asked = Self.ask(running.daemon)
        _ = try await Self.rowPicker(of: running, present: true)
        for _ in 0..<3 {
            fixture.clock.advance(by: 5)
            await running.daemon.runSamplingCycle()
            let row = try await Self.row(of: running)
            XCTAssertNotNil(row.picker)
            XCTAssertNil(row.consoleQuestions)
        }
        asked.cancel()
        _ = try? await asked.value
        await running.runtime.shutdown()
    }

    /// When the watch names a question: the clock, the two files and the
    /// guard, each on its own.
    func testTheWatchNamesOnlyAQuestionThatStandsUnguarded() {
        func sight(
            _ questions: [PickerQuestion] = [LiveHelperDaemonPickerTests.colour],
            written: TimeInterval? = 0, asking: TimeInterval = 0, held: Bool = false
        ) -> ConsoleQuestionWatch.Sight {
            ConsoleQuestionWatch.Sight(
                row: "a", questions: questions, writtenAt: written.map(Self.now.addingTimeInterval),
                askingSince: Self.now.addingTimeInterval(asking), held: held
            )
        }
        /// What is shown at the last of [looks], seconds past `now`.
        func shown(_ looks: [(TimeInterval, ConsoleQuestionWatch.Sight?)]) -> Bool {
            var watch = ConsoleQuestionWatch()
            var last: [String: [PickerQuestion]] = [:]
            for (at, sight) in looks {
                last = watch.look(at: Self.now.addingTimeInterval(at), sight.map { [$0] } ?? [])
            }
            return last["a"] != nil
        }

        XCTAssertFalse(shown([(60, sight())]), "a helper just started, its guards on their way")
        XCTAssertFalse(shown([(0, sight()), (2.9, sight())]))
        XCTAssertTrue(shown([(0, sight()), (3, sight())]))
        XCTAssertFalse(shown([(0, sight()), (5, sight([]))]), "answered")
        XCTAssertFalse(shown([(0, sight()), (5, nil)]), "the session's file asks nothing")
        XCTAssertFalse(shown([(0, sight()), (5, sight(held: true))]))
        XCTAssertFalse(
            shown([(0, sight(held: true)), (5, sight(held: true)), (6, sight())]),
            "just answered from the window, the files a moment behind"
        )
        XCTAssertFalse(
            shown([(0, sight()), (5, sight()), (6, sight(written: 6, asking: 6))]), "the next picker waits its own time"
        )
        XCTAssertFalse(
            shown([(60, sight(written: 0, asking: 60)), (65, sight(written: 0, asking: 60))]),
            "left by a process killed under it"
        )
        XCTAssertFalse(shown([(0, sight(written: nil)), (5, sight(written: nil))]))
    }

    private static func job(asks questions: [PickerQuestion], writtenAt: Date) -> ClaudeJob {
        ClaudeJob(
            id: "0b6c1f0e", name: "picker-a", cwd: "/private/project", state: "blocked", updatedAt: writtenAt,
            sessionID: sessionA, questions: questions
        )
    }

    private static func hook(
        _ event: String, prompt: String?, at moment: Date = now, running: RunningDaemon
    ) async throws {
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: event, sessionID: sessionA, cwdBasename: "project", timestamp: moment,
            prompt: prompt
        )), context: .unknown)
    }

    /// The picker on the session's row, once it is there or gone as
    /// [present] says: the row is republished from a task of its own.
    private static func rowPicker(of running: RunningDaemon, present: Bool) async throws -> PendingPicker? {
        for _ in 0..<500 {
            let picker = try await row(of: running).picker
            if (picker != nil) == present { return picker }
            try await Task.sleep(for: .milliseconds(2))
        }
        XCTFail(present ? "no picker on the row" : "the picker stayed on the row")
        return nil
    }

    private static func row(of running: RunningDaemon) async throws -> AgentSession {
        let current = await running.daemon.shared.snapshot()
        let snapshot = try XCTUnwrap(current)
        return try XCTUnwrap(snapshot.agents.first { $0.pid == agent.identity.pid })
    }

    /// With [askingSince], a background job whose own file says a question
    /// stands on its screen since then.
    private static func fixture(askingSince: Date? = nil) throws -> DaemonFixture {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[agent]]
        )
        fixture.sessionMetadataByPID = [
            agent.identity.pid: askingSince.map {
                AgentSessionMetadata(
                    name: "picker-a", reportedState: .waitingInput, stateReportedAt: $0, sessionIDs: [sessionA],
                    jobID: "0b6c1f0e", asksForAnAnswer: true
                )
            } ?? AgentSessionMetadata(name: "picker-a", reportedState: nil, sessionID: sessionA),
        ]
        return fixture
    }

    private static let agent = ProcessSnapshot(
        identity: ProcessIdentity(
            pid: 4_343,
            startTime: UInt64(now.addingTimeInterval(-3_600).timeIntervalSince1970 * 1_000_000),
            uid: getuid()
        ),
        parentPID: 1,
        resolvedExecutablePath: "/private/home/.local/share/claude/versions/2.1.300",
        cwd: "/private/project",
        cpuPercent: MachineCPUShare(percent: 0),
        residentBytes: 1_024,
        basename: "claude"
    )
}
