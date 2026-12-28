import Foundation
import XCTest
@testable import SaqlumeCore

/// A bridge published from a bundle rebuilt under a running helper speaks a
/// newer `hook_event` than the helper reads, until the helper restarts
/// (`noticeBridgeSource`). The route stays strict: a field the helper cannot
/// name is refused with the whole event, unless the bridge names it among
/// those a helper built before them may pass over (`ignorable`). The
/// owner's choice of 2026-12-04, «Пропускает помеченные».
final class HookEventFieldTests: XCTestCase {
    private let base: [String: JSONValue] = [
        "vendor": .string("claude"),
        "event": .string("Stop"),
        "session_id": .string("session-1"),
        "cwd_basename": .string("saqlume"),
        "timestamp": .string("2026-12-04T05:00:00Z"),
    ]

    private func decoded(_ payload: [String: JSONValue]) throws -> HookEvent {
        guard case let .hookEvent(event) = try HelperRouteRequest.decode(kind: .hookEvent, payload: payload) else {
            XCTFail("not a hook event")
            throw HelperRouteValidationError.invalidPayload
        }
        return event
    }

    /// The route takes the session's model as the bridge does: the
    /// session's own, never a subagent's nor agy's, and only one a command
    /// line's model could be (task 329).
    func testTheRouteTakesTheSessionsModelAsTheBridgeDoes() throws {
        var payload = base
        payload["model"] = .string("claude-haiku-5-5")
        XCTAssertEqual(try decoded(payload).model, "claude-haiku-5-5")

        let refused: [[String: JSONValue]] = [
            ["model": .string("two words")],
            ["model": .string(String(repeating: "m", count: 65))],
            ["model": .string("-x")],
            ["model": .string("claude-haiku-5-5"), "subagent_id": .string("agent-1")],
            ["model": .string("claude-haiku-5-5"), "event": .string("SubagentStop")],
            ["model": .string("claude-haiku-5-5"), "event": .string("StopSentBack")],
            ["model": .string("gpt-5.5"), "vendor": .string("agy"), "event": .string("Stop"),
             "cwd_basename": .string("")],
        ]
        for extra in refused {
            var payload = base
            payload.merge(extra) { _, new in new }
            XCTAssertThrowsError(try decoded(payload), "\(extra)")
        }
    }

    /// What a turn left to wake the session is taken as the bridge sends it:
    /// from the end of a turn, the tasks and timers of Claude Code's alone
    /// (task 529).
    func testTheRouteTakesWhatIsOutAsTheBridgeDoes() throws {
        var payload = base
        payload["out_tasks"] = .array([.string("b1a2"), .string("c3")])
        payload["timers"] = .number(2)
        payload["silent"] = .bool(true)
        payload["resumed"] = .bool(true)
        let event = try decoded(payload)
        XCTAssertEqual(event.outTasks, ["b1a2", "c3"])
        XCTAssertEqual(event.timers, 2)
        XCTAssertEqual(event.silent, true)
        XCTAssertEqual(event.resumed, true)
        XCTAssertEqual(
            HookEvent.ignorable(in: payload.keys.sorted()), ["out_tasks", "resumed", "silent", "timers"])
        let refused: [[String: JSONValue]] = [
            ["out_tasks": .array([.string("a b")])],
            ["out_tasks": .array([.string("a"), .string("a")])],
            ["out_tasks": .array((0..<33).map { .string("t\($0)") })],
            ["timers": .number(-1)], ["timers": .number(100)],
            ["event": .string("PostToolUse")],
            ["vendor": .string("codex")],
        ]
        for extra in refused {
            XCTAssertThrowsError(try decoded(payload.merging(extra) { _, new in new }), "\(extra)")
        }
        var codex = base
        codex["vendor"] = .string("codex")
        codex["silent"] = .bool(true)
        XCTAssertEqual(try decoded(codex).silent, true)
        var prompt = base
        prompt["event"] = .string("UserPromptSubmit")
        prompt["resumed"] = .bool(true)
        XCTAssertThrowsError(try decoded(prompt))
    }

    /// The folder of the session is taken as the bridge sends it: whole, of
    /// the session itself, on the events that say it (task 453).
    func testTheRouteTakesTheSessionsFolderAsTheBridgeDoes() throws {
        var payload = base
        payload["cwd"] = .string("/Users/me/my app")
        XCTAssertEqual(try decoded(payload).cwd, "/Users/me/my app")
        let refused: [[String: JSONValue]] = [
            ["cwd": .string("app")], ["cwd": .string("/Users/../me")], ["cwd": .string("/Users/me\n")],
            ["cwd": .string("/" + String(repeating: "a", count: 4_096))],
            ["event": .string("PreToolUse")], ["subagent_id": .string("agent-1")],
        ]
        for extra in refused {
            XCTAssertThrowsError(try decoded(payload.merging(extra) { $1 }), "\(extra)")
        }
    }

    func testAFieldTheBridgeNamesIgnorableIsPassedOver() throws {
        var payload = base
        payload["answer"] = .string("done")
        payload["mood_of_a_newer_build"] = .string("calm")
        payload["ignorable"] = .array([.string("mood_of_a_newer_build")])

        let event = try decoded(payload)

        XCTAssertEqual(event.event, "Stop")
        XCTAssertEqual(event.answer, "done", "the fields it knows are read as ever")
    }

    func testAFieldTheBridgeDoesNotNameIgnorableRefusesTheEvent() {
        var payload = base
        payload["mood_of_a_newer_build"] = .string("calm")
        XCTAssertThrowsError(try decoded(payload), "unnamed")

        payload["ignorable"] = .array([.string("another_field")])
        XCTAssertThrowsError(try decoded(payload), "named, but another")
    }

    func testAListOfIgnorableFieldsOutOfShapeRefusesTheEvent() throws {
        // The event carries no field of a newer build: only the list is
        // wrong, and a list in shape passes.
        let lists: [JSONValue] = [
            .string("mood_of_a_newer_build"),
            .array([]),
            .array([.string("mood_of_a_newer_build"), .number(1)]),
            .array([.string("Mood")]),
            .array([.string("_mood")]),
            .array([.string("mood of a newer build")]),
            .array([.string(String(repeating: "m", count: 65))]),
            .array([.string("mood_of_a_newer_build"), .string("mood_of_a_newer_build")]),
            .array((0...32).map { .string("field_\($0)") }),
        ]
        for list in lists {
            var payload = base
            payload["ignorable"] = list
            XCTAssertThrowsError(try decoded(payload), "\(list)")
        }

        for list: JSONValue in [
            .array([.string("mood_of_a_newer_build")]),
            .array([.string(String(repeating: "m", count: 64))]),
            .array((1...32).map { .string("field_\($0)") }),
        ] {
            var payload = base
            payload["ignorable"] = list
            XCTAssertNoThrow(try decoded(payload), "\(list)")
        }
    }

    func testAFieldTheHelperKnowsMayBeNamedIgnorableToo() throws {
        // A newer bridge names a field it added; a helper as new knows it,
        // and reads it.
        var payload = base
        payload["answer"] = .string("done")
        payload["ignorable"] = .array([.string("answer")])

        XCTAssertEqual(try decoded(payload).answer, "done")
    }

    func testEveryFieldOfTheEventIsKnownWithoutAList() throws {
        // The names the encoder writes are the names the helper knows.
        let every = try ProtocolCodec.encodeDomain(HookEvent.withEveryField)
        XCTAssertEqual(Set(every.keys), HookEvent.wireFields)

        // No one event carries them all; these do between them.
        let moment = Date(timeIntervalSince1970: 1_796_360_400)
        let events = [
            HookEvent(
                vendor: .claude, event: "PostToolUse", sessionID: "session-1", cwdBasename: "saqlume",
                timestamp: moment, permission: "default", subagentID: "agent-1", subagentType: "Explore",
                prompt: "Look", question: "Which?", scheduledPrompt: "Again", tookStep: true
            ),
            HookEvent(
                vendor: .claude, event: "Stop", sessionID: "session-1", cwdBasename: "saqlume",
                timestamp: moment, stopReason: "end_turn", answer: "Done", model: "claude-haiku-5-5",
                outTasks: ["b1a2"], timers: 1, silent: true, resumed: true
            ),
            {
                var event = HookEvent(
                    vendor: .claude, event: "UserPromptSubmit", sessionID: "session-1", cwdBasename: "saqlume",
                    timestamp: moment, startedByNotice: true
                )
                event.process = HookEvent.Process(ProcessIdentity(pid: 4242, startTime: 7, uid: getuid()))
                return event
            }(),
            HookEvent(
                vendor: .claude, event: "StopFailure", sessionID: "session-1", cwdBasename: "saqlume",
                timestamp: moment, failure: "server_error", failureText: "API Error: Connection lost"
            ),
            HookEvent(
                vendor: .claude, event: "PermissionRequest", sessionID: "session-1", cwdBasename: "saqlume",
                timestamp: moment, askedTool: "Bash", askedWhat: "git status"
            ),
            HookEvent(
                vendor: .claude, event: "PreCompact", sessionID: "session-1", cwdBasename: "saqlume",
                timestamp: moment, compaction: "manual"
            ),
            HookEvent(
                vendor: .claude, event: "Interrupt", sessionID: "session-1", cwdBasename: "saqlume",
                timestamp: moment, stopReason: "permission_denied", interruptSource: "system"
            ),
            HookEvent(
                vendor: .claude, event: "UserPromptSubmit", sessionID: "session-1", cwdBasename: "saqlume",
                timestamp: moment, prompt: "Look [Image #1]", pictures: ["/tmp/image-1.png"],
                cwd: "/Users/me/saqlume"
            ),
            HookEvent(
                vendor: .codex, event: "UserPromptSubmit", sessionID: "session-1", cwdBasename: "saqlume",
                timestamp: moment, prompt: "Yes", question: "Which?", answeredQuestions: ["name"]
            ),
            HookEvent(
                vendor: .claude, event: "PreToolUse", sessionID: "session-1", cwdBasename: "saqlume",
                timestamp: moment, run: HeavyRunCall(nil)
            ),
        ]
        let carried = try events.reduce(into: Set<String>()) { keys, event in
            keys.formUnion(try ProtocolCodec.encodeDomain(event).keys)
        }
        XCTAssertEqual(carried, HookEvent.wireFields)
        for event in events {
            XCTAssertEqual(try decoded(try ProtocolCodec.encodeDomain(event)), event, event.event)
        }
    }

    func testTodaysBridgeNamesTheFailureTheQuestionAndTheProcessIgnorable() throws {
        // A helper built before the list knows none of it, and a list costs
        // it the event: `StopFailure` carries one, an event such a helper
        // refuses by its name all the same, `PermissionRequest` with the
        // question's tool (the owner's task 195), the owner's words with
        // the process of their session (task 179), which a helper from
        // before 2026-12-04 refuses with the words, and a compaction with
        // who began it (task 318), the session's model (task 329), and who
        // cut a turn (task 189), the pictures sent with the words (task
        // 401), the folder it stands in (task 453), the run of a Bash
        // call (task 463), what the end of a turn left out (task 529), and
        // codex's questions the owner answered (task 518).
        let payload = try HookEvent.withEveryField.payload()

        XCTAssertEqual(
            payload[HookEvent.ignorableKey],
            .array([
                .string("answered_questions"), .string("asked_tool"), .string("asked_what"),
                .string("compaction"), .string("cwd"), .string("failure"),
                .string("failure_text"), .string("interrupt_source"), .string("model"), .string("out_tasks"),
                .string("pictures"), .string("process"), .string("resumed"), .string("run"), .string("silent"),
                .string("timers"),
            ])
        )
        XCTAssertEqual(Set(payload.keys), HookEvent.wireFields.union([HookEvent.ignorableKey]))
        let stop = HookEvent(
            vendor: .claude, event: "Stop", sessionID: "session-1", cwdBasename: "saqlume",
            timestamp: Date(timeIntervalSince1970: 1_796_360_400), answer: "Done"
        )
        XCTAssertNil(try stop.payload()[HookEvent.ignorableKey])
    }

    func testTheBridgeNamesTheIgnorableFieldsItCarries() {
        let keys = ["vendor", "question", "answer", "started_by_notice"]
        let ignorable = HookEvent.ignorable(in: keys) { field in
            switch field {
            case .question, .startedByNotice: .ignorable
            case .answer: .essential
            default: .known
            }
        }

        XCTAssertEqual(ignorable, ["question", "started_by_notice"])
        // A key that names no field of the event is none of its fields.
        XCTAssertEqual(HookEvent.ignorable(in: ["vendor", "mystery"]) { _ in .ignorable }, ["vendor"])
        XCTAssertEqual(HookEvent.ignorable(in: ["vendor", "answer"]) { _ in .known }, [])
    }
}

extension HookEvent {
    /// An event with every field the bridge can send.
    static let withEveryField: HookEvent = {
        var event = HookEvent(
        vendor: .claude,
        event: "UserPromptSubmit",
        sessionID: "session-1",
        cwdBasename: "saqlume",
        timestamp: Date(timeIntervalSince1970: 1_796_360_400),
        permission: "default",
        stopReason: "end_turn",
        subagentID: "agent-1",
        subagentType: "Explore",
        prompt: "Look",
        question: "Which?",
        scheduledPrompt: "Again",
        answer: "Done",
        tookStep: true,
        startedByNotice: true,
        failure: "server_error",
        failureText: "API Error: Connection lost",
        askedTool: "Bash",
        askedWhat: "git status",
        compaction: "manual",
        model: "claude-haiku-5-5",
        interruptSource: "system",
        pictures: ["/tmp/image-1.png"],
        cwd: "/Users/me/saqlume",
        run: HeavyRunCall(nil),
        outTasks: ["b1a2"],
        timers: 1,
        silent: true,
        resumed: true,
        answeredQuestions: ["name"]
        )
        event.process = HookEvent.Process(ProcessIdentity(pid: 4242, startTime: 7, uid: getuid()))
        return event
    }()
}
