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
        func decode(_ word: String) throws -> [String]? {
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
        ] {
            XCTAssertEqual(try decode(word), [word])
        }
        for word in [String(repeating: "я", count: PickerQuestion.longestText + 1), " \n "] {
            XCTAssertThrowsError(try decode(word))
        }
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

    private static func answer(_ picker: PendingPicker?, _ word: String) -> PickerAnswer {
        PickerAnswer(vendor: .claude, sessionID: sessionA, id: picker?.id ?? "", answers: [word])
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

    private static func fixture() throws -> DaemonFixture {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[agent]]
        )
        fixture.sessionMetadataByPID = [
            agent.identity.pid: AgentSessionMetadata(name: "picker-a", reportedState: nil, sessionID: sessionA),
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
