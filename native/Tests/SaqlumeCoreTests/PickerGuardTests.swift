import Foundation
@testable import SaqlumeCore
import XCTest

final class PickerGuardTests: XCTestCase {
    /// The picker's permission request as Claude Code 2.1.334 sent it in the
    /// probe of 2026-12-02, with [questions] in place of its own.
    private static func request(
        questions: [[String: Any]] = [colour],
        event: String = "PermissionRequest",
        tool: String = "AskUserQuestion",
        agentID: String? = nil
    ) -> Data {
        var object: [String: Any] = [
            "session_id": "5c1966a4-5d60-489f-9fad-e5e7c9e53686",
            "transcript_path": "/private/home/.claude/projects/p/5c1966a4.jsonl",
            "cwd": "/private/project",
            "permission_mode": "auto",
            "hook_event_name": event,
            "tool_name": tool,
            "tool_input": ["questions": questions, "metadata": ["source": "probe"]],
        ]
        if let agentID { object["agent_id"] = agentID }
        return try! JSONSerialization.data(withJSONObject: object)
    }

    private static var colour: [String: Any] { [
        "question": "Which colour?",
        "header": "Colour",
        "options": [
            ["label": "Red", "description": "Choose red"],
            ["label": "Blue", "description": "Choose blue"],
        ],
        "multiSelect": false,
    ] }

    func testTheOwnersAnswerIsThePickersOwn() throws {
        let line = Line(answers: ["Blue"])
        let asked = Date(timeIntervalSince1970: 1_800_000_000.25)
        let guardian = PickerGuard(line: line, pid: 4242, startedAt: { asked })

        let output = try XCTUnwrap(guardian.answer(vendor: .claude, input: Self.request()))

        XCTAssertEqual(output.last, 0x0A)
        let json = try JSONDecoder().decode(JSONValue.self, from: output)
        XCTAssertEqual(json, .object([
            "hookSpecificOutput": .object([
                "hookEventName": .string("PermissionRequest"),
                "decision": .object([
                    "behavior": .string("allow"),
                    "updatedInput": .object([
                        "questions": .array([.object([
                            "question": .string("Which colour?"),
                            "header": .string("Colour"),
                            "options": .array([
                                .object(["label": .string("Red"), "description": .string("Choose red")]),
                                .object(["label": .string("Blue"), "description": .string("Choose blue")]),
                            ]),
                            "multiSelect": .bool(false),
                        ])]),
                        "metadata": .object(["source": .string("probe")]),
                        "answers": .object(["Which colour?": .string("Blue")]),
                    ]),
                ]),
            ]),
        ]))
        let request = try XCTUnwrap(line.asked.first)
        XCTAssertEqual(request["vendor"], .string("claude"))
        XCTAssertEqual(request["session_id"], .string("5c1966a4-5d60-489f-9fad-e5e7c9e53686"))
        XCTAssertEqual(request["pid"], .number(4242))
        // When it asked, for a helper restarted under it.
        XCTAssertEqual(request["asked_at"], .string("2027-01-15T08:00:00.250Z"))
        guard case let .askPicker(ask) = try HelperRouteRequest.decode(kind: .askPicker, payload: request) else {
            return XCTFail("not a picker's question")
        }
        XCTAssertEqual(ask.since?.timeIntervalSince1970 ?? 0, asked.timeIntervalSince1970, accuracy: 0.000_5)
        XCTAssertEqual(request["questions"], .array([.object([
            "question": .string("Which colour?"),
            "header": .string("Colour"),
            "multi_select": .bool(false),
            "options": .array([
                .object(["label": .string("Red"), "description": .string("Choose red")]),
                .object(["label": .string("Blue"), "description": .string("Choose blue")]),
            ]),
        ])]))
    }

    /// The window shows the questions clean, and the answer is keyed by the
    /// text Claude Code asked: the one it looks the answer up by.
    func testTheQuestionsGoCleanAndTheAnswersAreKeyedAsAsked() throws {
        let raw = "Which\u{7} colour?\r\n\nSay one."
        let long = String(repeating: "слово ", count: 600)
        let line = Line(answers: ["Red, Blue", "Mine"])
        let output = try XCTUnwrap(PickerGuard(line: line).answer(vendor: .claude, input: Self.request(questions: [
            ["question": raw, "header": "  Col\tour ", "options": [["label": "Red\nish"], ["label": "Blue"]],
             "multiSelect": true],
            ["question": "Why?", "options": [["label": "Because", "description": long]]],
        ])))

        guard case let .array(questions)? = line.asked.first?["questions"],
              case let .object(first) = questions[0], case let .object(second) = questions[1],
              case let .array(options)? = first["options"], case let .object(red) = options[0],
              case let .array(reasons)? = second["options"], case let .object(because) = reasons[0],
              case let .string(description)? = because["description"]
        else { return XCTFail("\(line.asked)") }
        XCTAssertEqual(first["question"], .string("Which colour?\n\nSay one."))
        XCTAssertEqual(first["header"], .string("Col our"))
        XCTAssertEqual(first["multi_select"], .bool(true))
        XCTAssertEqual(red["label"], .string("Red ish"))
        XCTAssertNil(second["header"])
        XCTAssertEqual(second["multi_select"], .bool(false))
        XCTAssertEqual(description.count, PickerQuestion.longestText)
        XCTAssertTrue(description.hasSuffix("…"))

        let json = try JSONDecoder().decode(JSONValue.self, from: output)
        guard case let .object(top) = json, case let .object(specific)? = top["hookSpecificOutput"],
              case let .object(decision)? = specific["decision"], case let .object(input)? = decision["updatedInput"]
        else { return XCTFail("\(json)") }
        XCTAssertEqual(input["answers"], .object([raw: .string("Red, Blue"), "Why?": .string("Mine")]))
    }

    /// An option the card sent goes back under the label Claude Code asked
    /// with, its lines and spaces kept, and several in their order joined
    /// as the card joins them; the owner's own words go as typed. Codex's
    /// review of 2026-12-03, finding 9.
    func testTheOptionsGoBackAsAsked() throws {
        let question: [String: Any] = [
            "question": "Where?", "multiSelect": true,
            "options": [["label": "Stage\n«A»,  B"], ["label": "Other"], ["label": "Red, Blue"]],
        ]
        for (said, expected) in [
            ("Stage «A», B", "Stage\n«A»,  B"),
            ("Stage «A», B, Other", "Stage\n«A»,  B, Other"),
            ("Red, Blue", "Red, Blue"),
            ("Other, Red, Blue", "Other, Red, Blue"),
            // The options marked and his own words after them, of several
            // choices (the owner, 2026-12-10): the options as asked, the
            // words as typed.
            ("Stage «A», B, Mine", "Stage\n«A»,  B, Mine"),
            ("Stage «A», B, Other, Mine, too", "Stage\n«A»,  B, Other, Mine, too"),
            ("Mine, Stage «A», B", "Mine, Stage «A», B"),
            ("Mine", "Mine"),
        ] {
            let line = Line(answers: [said])
            let output = try XCTUnwrap(PickerGuard(line: line).answer(vendor: .claude, input: Self.request(questions: [question])))
            let json = try JSONDecoder().decode(JSONValue.self, from: output)
            guard case let .object(top) = json, case let .object(specific)? = top["hookSpecificOutput"],
                  case let .object(decision)? = specific["decision"], case let .object(input)? = decision["updatedInput"]
            else { return XCTFail("\(json)") }
            XCTAssertEqual(input["answers"], .object(["Where?": .string(expected)]), said)
        }
    }

    /// Of one choice, his own words are his alone: an option's label at
    /// their start is not taken for one.
    func testOwnWordsOfOneChoiceGoAsTyped() throws {
        let question: [String: Any] = [
            "question": "Where?", "multiSelect": false,
            "options": [["label": "Stage\n«A»,  B"], ["label": "Other"]],
        ]
        let line = Line(answers: ["Stage «A», B, Mine"])
        let output = try XCTUnwrap(PickerGuard(line: line).answer(vendor: .claude, input: Self.request(questions: [question])))
        let json = try JSONDecoder().decode(JSONValue.self, from: output)
        guard case let .object(top) = json, case let .object(specific)? = top["hookSpecificOutput"],
              case let .object(decision)? = specific["decision"], case let .object(input)? = decision["updatedInput"]
        else { return XCTFail("\(json)") }
        XCTAssertEqual(input["answers"], .object(["Where?": .string("Stage «A», B, Mine")]))
    }

    /// Sent with a question or all of them unanswered, as «Submit» in the
    /// terminal sends: «кнопка отправки ... должна быть активна и должна
    /// отправлять» (the owner, 2026-12-10). The questions answered go keyed
    /// as asked, the others are left out of `answers`, as Claude Code's own
    /// picker leaves them: with none, the session reads «The user did not
    /// answer the questions.» (the owner's probe of 2026-12-10, 14:01).
    func testAQuestionUnansweredIsLeftOut() throws {
        let questions: [[String: Any]] = [
            Self.colour,
            ["question": "Why?", "options": [["label": "Because"]]],
        ]
        for (said, expected) in [
            ([JSONValue.string("Blue"), .null], JSONValue.object(["Which colour?": .string("Blue")])),
            ([.null, .string("Mine")], .object(["Why?": .string("Mine")])),
            ([.null, .null], .object([:])),
        ] {
            let line = Line(reply: .object(["answers": .array(said)]))
            let output = try XCTUnwrap(
                PickerGuard(line: line).answer(vendor: .claude, input: Self.request(questions: questions)), "\(said)"
            )
            let json = try JSONDecoder().decode(JSONValue.self, from: output)
            guard case let .object(top) = json, case let .object(specific)? = top["hookSpecificOutput"],
                  case let .object(decision)? = specific["decision"], case let .object(input)? = decision["updatedInput"]
            else { return XCTFail("\(json)") }
            XCTAssertEqual(decision["behavior"], .string("allow"))
            XCTAssertEqual(input["answers"], expected, "\(said)")
            XCTAssertNotNil(input["questions"], "the call's own input kept")
        }
    }

    /// No answer from the window — the terminal answered, the turn ended,
    /// no helper — prints nothing: the picker is the terminal's.
    func testNoAnswerPrintsNothing() {
        for reply in [nil, JSONValue.object(["answers": .null]), .object(["answers": .array([])]),
                      .object(["answers": .array([.string("  ")])]),
                      .object(["answers": .array([.number(1)])]),
                      .object(["answers": .array([.string("Red"), .string("Blue")])]),
                      .object(["answers": .array([.null, .null])])] {
            let line = Line(reply: reply)
            XCTAssertNil(PickerGuard(line: line).answer(vendor: .claude, input: Self.request()), "\(String(describing: reply))")
            XCTAssertEqual(line.asked.count, 1)
        }
    }

    /// The owner's Esc on the card in the window takes the question back
    /// from the session as Esc in the terminal does: Claude Code is told
    /// `deny` with `interrupt`, which stops it, and why (the owner's task
    /// 209). The word is the helper's `declined`, whatever the answers say.
    func testTheOwnersEscInTheWindowDeniesAndStopsTheTurn() throws {
        for reply: JSONValue in [
            .object(["answers": .null, "declined": .bool(true)]),
            .object(["answers": .array([.string("Blue")]), "declined": .bool(true)]),
        ] {
            let output = try XCTUnwrap(PickerGuard(line: Line(reply: reply)).answer(vendor: .claude, input: Self.request()))
            XCTAssertEqual(output.last, 0x0A)
            let json = try JSONDecoder().decode(JSONValue.self, from: output)
            XCTAssertEqual(json, .object([
                "hookSpecificOutput": .object([
                    "hookEventName": .string("PermissionRequest"),
                    "decision": .object([
                        "behavior": .string("deny"),
                        "message": .string(
                            "The owner dismissed this question in Saqlume's window without answering. "
                                + "STOP what you are doing and wait for the owner to tell you how to proceed."
                        ),
                        "interrupt": .bool(true),
                    ]),
                ]),
            ]))
        }
        // Not declined: no answers are silence still.
        for reply: JSONValue in [
            .object(["answers": .null, "declined": .bool(false)]),
            .object(["answers": .null, "declined": .string("true")]),
        ] {
            XCTAssertNil(PickerGuard(line: Line(reply: reply)).answer(vendor: .claude, input: Self.request()))
        }
    }

    /// Not the picker of a Claude Code session itself, or a picker the
    /// window could not show: the helper is not asked.
    func testOnlyAPickerTheWindowCanShowIsAsked() {
        let cases: [(String, AgentVendor, Data)] = [
            ("codex", .codex, Self.request()),
            ("a subagent's", .claude, Self.request(agentID: "a1")),
            ("another tool", .claude, Self.request(tool: "Bash")),
            ("another event", .claude, Self.request(event: "PreToolUse")),
            ("no questions", .claude, Self.request(questions: [])),
            ("too many", .claude, Self.request(questions: Array(repeating: Self.colour, count: 9).enumerated().map {
                var question = $0.element
                question["question"] = "Q\($0.offset)?"
                return question
            })),
            ("the same twice", .claude, Self.request(questions: [Self.colour, Self.colour])),
            ("an empty label", .claude, Self.request(questions: [
                ["question": "Which?", "options": [["label": " \n "]], "multiSelect": false],
            ])),
            ("an empty question", .claude, Self.request(questions: [
                ["question": "\u{7}", "options": [["label": "Red"]], "multiSelect": false],
            ])),
            ("not JSON", .claude, Data("{".utf8)),
        ]
        for (name, vendor, input) in cases {
            let line = Line(answers: ["Red"])
            XCTAssertNil(PickerGuard(line: line).answer(vendor: vendor, input: input), name)
            XCTAssertTrue(line.asked.isEmpty, name)
        }
    }

    #if os(macOS)
    /// The guard asks as of its process's start, which the kernel keeps: a
    /// bridge slow to come up must not ask as of a moment after the owner
    /// answered in the terminal, else the helper shows a picker its
    /// `PostToolUse` already let go. Found by `tool/picker_model`, world
    /// late.
    func testTheGuardAsksAsOfItsProcessStart() throws {
        let line = Line(answers: ["Red"])
        _ = PickerGuard(line: line).answer(vendor: .claude, input: Self.request())

        let start = try XCTUnwrap(SysctlProcessStarts().startTime(of: getpid()))
        XCTAssertEqual(line.asked.first?["asked_at"], .string(ProtocolCodec.wireMoment(start.date)))
    }
    #endif

    /// The picker's request is the picker guard's alone on the guards' line:
    /// without it, nothing is printed, and no other guard reads it.
    func testTheBridgeHandsThePickerToItsGuard() throws {
        let runner = HookBridgeRunner()
        let device = DeviceGuard(line: NoVerdict())
        let line = Line(answers: ["Red"])
        let arguments = ["--guard", "--vendor", "claude"]

        XCTAssertNotNil(runner.guardAnswer(
            arguments: arguments, input: Self.request(), guardian: device,
            pickerGuard: PickerGuard(line: line), startedAt: .now()
        ))
        XCTAssertNil(runner.guardAnswer(
            arguments: arguments, input: Self.request(), guardian: device, startedAt: .now()
        ))
        XCTAssertNil(runner.guardAnswer(
            arguments: ["--vendor", "claude"], input: Self.request(), guardian: device,
            pickerGuard: PickerGuard(line: line), startedAt: .now()
        ))
        XCTAssertEqual(line.asked.count, 1)
    }

    func testTheGuardAsksAgainWhileTheHelperIsAwayOrStoppedWaiting() {
        let line = AskingLine([
            .failure(HelperLineError.noHelper(path: "/socket")),
            .failure(HelperLineError.unreachable("closed")),
            .success(.object(["answers": .null, "again": .bool(true)])),
            .success(.object(["answers": .array([.string("Blue")])])),
        ])
        XCTAssertEqual(
            UnixSocketPickerGuardLine.ask(line, ["vendor": .string("claude")], patience: .seconds(60), pause: .zero),
            .object(["answers": .array([.string("Blue")])])
        )
        XCTAssertEqual(line.count, 4)
    }

    func testTheGuardStopsAtALetGoARefusalOrItsPatience() {
        for reply in [
            Result<JSONValue, any Error>.success(.object(["answers": .null])),
            .failure(HelperRefusal(code: "invalid_payload", message: "no")),
            .failure(HelperLineError.timedOut(.seconds(1))),
        ] {
            let line = AskingLine([reply, .success(.object(["answers": .array([.string("Blue")])]))])
            let answer = UnixSocketPickerGuardLine.ask(line, [:], patience: .seconds(60), pause: .zero)
            XCTAssertNotEqual(answer, .object(["answers": .array([.string("Blue")])]))
            XCTAssertEqual(line.count, 1)
        }
        let away = AskingLine(Array(repeating: .failure(HelperLineError.noHelper(path: "/socket")), count: 1000))
        XCTAssertNil(UnixSocketPickerGuardLine.ask(away, [:], patience: .milliseconds(50), pause: .milliseconds(10)))
    }

    /// The guard asks again a second apart, not at once: a helper away for
    /// a day is not asked a thousand times a second.
    func testTheGuardWaitsASecondBeforeAskingAgain() {
        let away = AskingLine(Array(repeating: .failure(HelperLineError.noHelper(path: "/socket")), count: 1000))
        let started = ContinuousClock.now
        XCTAssertNil(UnixSocketPickerGuardLine.ask(away, [:], patience: .milliseconds(1_500)))
        XCTAssertEqual(away.count, 2)
        XCTAssertGreaterThanOrEqual(ContinuousClock.now - started, .milliseconds(1_500))
    }

    /// The guard stops waiting once its parent is gone: another process in
    /// its place, or launchd's, which takes in a bridge whose parent died —
    /// before the guard first looked as well. Codex's review of 2026-12-03,
    /// finding 6, and its mutation that took the look away.
    func testTheGuardLetsGoWhenItsParentIsGone() {
        let answer = JSONValue.object(["answers": .array([.string("Blue")])])
        let quick: @Sendable () -> JSONValue? = { answer }
        let never: @Sendable () -> JSONValue? = {
            Thread.sleep(forTimeInterval: 5)
            return answer
        }
        XCTAssertEqual(UnixSocketPickerGuardLine.whileParentLives(42, current: { 42 }, quick), answer)
        XCTAssertNil(UnixSocketPickerGuardLine.whileParentLives(42, current: { 1 }, quick))
        XCTAssertNil(UnixSocketPickerGuardLine.whileParentLives(1, current: { 1 }, quick))

        let looks = Counter()
        let started = ContinuousClock.now
        XCTAssertNil(UnixSocketPickerGuardLine.whileParentLives(
            42, current: { looks.next() < 3 ? 42 : 1 }, every: .milliseconds(10), never
        ))
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(2))
        let moved = Counter()
        XCTAssertNil(UnixSocketPickerGuardLine.whileParentLives(
            42, current: { moved.next() < 3 ? 42 : 77 }, every: .milliseconds(10), never
        ))
    }

    func testClipKeepsWhatFits() {
        XCTAssertEqual(PickerGuard.clip("abc", 3), "abc")
        XCTAssertEqual(PickerGuard.clip("ab cd", 4), "ab…")
    }
}

private final class Line: PickerGuardLine, @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [[String: JSONValue]] = []
    private let reply: JSONValue?

    init(reply: JSONValue?) { self.reply = reply }

    convenience init(answers: [String]) {
        self.init(reply: .object(["answers": .array(answers.map(JSONValue.string))]))
    }

    var asked: [[String: JSONValue]] { lock.withLock { requests } }

    func answers(_ request: [String: JSONValue]) -> JSONValue? {
        lock.withLock { requests.append(request) }
        return reply
    }
}

private final class AskingLine: PickerAskingLine, @unchecked Sendable {
    private let lock = NSLock()
    private var replies: [Result<JSONValue, any Error>]
    private var asked = 0

    init(_ replies: [Result<JSONValue, any Error>]) { self.replies = replies }

    var count: Int { lock.withLock { asked } }

    func askBlocking(_ route: String, _ arguments: [String: JSONValue], patience: Duration) throws -> JSONValue {
        let reply = lock.withLock {
            asked += 1
            return replies.isEmpty ? Result.failure(HelperLineError.timedOut(patience)) : replies.removeFirst()
        }
        return try reply.get()
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func next() -> Int {
        lock.withLock {
            count += 1
            return count
        }
    }
}

private struct NoVerdict: DeviceGuardLine {
    func verdict(_ request: [String: JSONValue]) -> JSONValue? { nil }
}
