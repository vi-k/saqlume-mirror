import Foundation
import XCTest
@testable import SaqlumeCore

/// The bridge's half of the words a session without a task hears before it
/// answers the owner (task 612): when it asks the helper, what it asks and
/// prints, and that it never holds the message longer than its second.
final class NoTaskGuardTests: XCTestCase {
    private static let words = JSONValue.object(["words": .string("Saqlume: нет задачи.\n\nПредложи \"завести\".")])

    private func input(
        _ prompt: String? = "почини вход", event: String = "UserPromptSubmit", cwd: String? = "/work/app",
        extra: [String: Any] = [:]
    ) throws -> Data {
        var fields: [String: Any] = ["session_id": "session-1", "hook_event_name": event]
        fields["prompt"] = prompt
        fields["cwd"] = cwd
        return try JSONSerialization.data(withJSONObject: fields.merging(extra) { $1 })
    }

    private func answer(
        _ input: Data, _ line: any DeviceGuardLine, vendor: AgentVendor = .claude,
        process: ProcessIdentity? = nil, startedAt: DispatchTime = .now()
    ) -> Data? {
        NoTaskGuard(line: { _ in line })
            .answer(vendor: vendor, input: input, process: { process }, startedAt: startedAt)
    }

    func testTheHelpersWordsStandBesideTheMessage() throws {
        let process = ProcessIdentity(pid: 4_242, startTime: 1_798_535_505_116_409, uid: 501)
        for vendor in [AgentVendor.claude, .codex] {
            let line = StubDeviceGuardLine(answer: Self.words)
            let printed = try XCTUnwrap(answer(try input(), line, vendor: vendor, process: process), "\(vendor)")
            let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: printed) as? [String: Any])
            XCTAssertEqual(object.keys.sorted(), ["hookSpecificOutput"], "it forbids nothing, \(vendor)")
            XCTAssertEqual(object["hookSpecificOutput"] as? [String: String], [
                "hookEventName": "UserPromptSubmit",
                "additionalContext": "Saqlume: нет задачи.\n\nПредложи \"завести\".",
            ], "\(vendor)")
            let request = try XCTUnwrap(line.requests.first)
            XCTAssertEqual(request, [
                "vendor": .string(vendor.rawValue), "session_id": .string("session-1"), "cwd": .string("/work/app"),
                "process": DeviceGuard.wire(process), "armed": .string("почини вход"),
            ], "\(vendor)")
            XCTAssertNoThrow(try HelperRouteRequest.decode(kind: .checkNoTask, payload: request), "\(vendor)")
        }
    }

    /// A message that opens with a tag of a page is asked about as any other
    /// of the owner's (task 620); the program's own notice is not.
    func testAMessageThatOpensWithATagOfAPageIsAskedAbout() throws {
        for vendor in [AgentVendor.claude, .codex] {
            let line = StubDeviceGuardLine(answer: Self.words)
            let prompt = "<button>OK</button> — замени на кнопку со значком"
            XCTAssertNotNil(answer(try input(prompt), line, vendor: vendor), "\(vendor)")
            XCTAssertEqual(line.requests.first?["armed"], .string(prompt), "\(vendor)")
            let quiet = StubDeviceGuardLine(answer: Self.words)
            XCTAssertNil(answer(try input("<task-notification>x</task-notification>"), quiet, vendor: vendor))
            XCTAssertTrue(quiet.requests.isEmpty, "\(vendor)")
        }
    }

    /// The longest message is asked about too: its words are cut as the
    /// timer's are kept, and the helper counts them as the cut does. Counted
    /// in scalars, a long message with two emoji of two scalars each was
    /// refused, and its session heard nothing (task 612's review).
    func testALongMessageIsAskedAbout() throws {
        let long = String(repeating: "слово ", count: 9_000)
        for prompt in [long, "👍🏻👍🏻 " + long, String(repeating: "👨‍👩‍👧‍👦", count: 21_000)] {
            let line = StubDeviceGuardLine(answer: Self.words)
            XCTAssertNotNil(answer(try input(prompt), line), "\(prompt.prefix(8))")
            let request = try XCTUnwrap(line.requests.first)
            XCTAssertNoThrow(try HelperRouteRequest.decode(kind: .checkNoTask, payload: request), "\(prompt.prefix(8))")
        }
    }

    /// A text no bridge cuts so is no request of one.
    func testAMessageLongerThanTheCutIsRefused() throws {
        func decode(_ count: Int) throws {
            _ = try HelperRouteRequest.decode(kind: .checkNoTask, payload: [
                "vendor": .string("claude"), "session_id": .string("session-1"), "cwd": .string("/work/app"),
                "armed": .string(String(repeating: "я", count: count)),
            ])
        }
        XCTAssertNoThrow(try decode(SessionSummary.longestAnswer))
        XCTAssertThrowsError(try decode(SessionSummary.longestAnswer + 1))
    }

    /// None of these is the owner's message to a session of theirs.
    func testNothingIsAskedForWhatTheOwnerDidNotWrite() throws {
        let run = RoutineDesk.prompt(run: "mail-1", routineKey: .of("mail"))
        let silent: [(String, Data)] = [
            ("a subagent's", try input(extra: ["agent_id": "a1"])),
            ("the window's line", try input("Saqlume: the review of task 7 is over.")),
            ("the window's event", try input("[event 3-1] Saqlume: the owner accepted Build.")),
            ("a routine's run", try input(run)),
            ("no words", try input(nil)),
            ("no folder", try input(cwd: nil)),
            ("another event", try input(event: "SessionStart")),
            ("no JSON", Data("x".utf8)),
        ]
        for (name, data) in silent {
            let line = StubDeviceGuardLine(answer: Self.words)
            XCTAssertNil(answer(data, line), name)
            XCTAssertEqual(line.requests.count, 0, name)
        }
        let line = StubDeviceGuardLine(answer: Self.words)
        XCTAssertNil(answer(try input(), line, vendor: .agy))
        XCTAssertNotNil(answer(try input("про \(run)"), line), "the owner may speak of a run")
    }

    func testNoWordsAreNothingPrinted() throws {
        for said in [nil, .object([:]), .object(["words": .string("")]), .string("x")] as [JSONValue?] {
            XCTAssertNil(answer(try input(), StubDeviceGuardLine(answer: said)), "\(String(describing: said))")
        }
    }

    /// The second is counted from the bridge's start: what was spent before
    /// the question is taken off, and past it the helper is not asked.
    func testTheWholeOfItTakesASecond() throws {
        let given = Box<Duration>()
        let line = StubDeviceGuardLine(answer: Self.words)
        let guardian = NoTaskGuard(line: { given.set($0); return line })
        func ask(_ spent: DispatchTimeInterval) throws -> Data? {
            guardian.answer(
                vendor: .claude, input: try input(), process: { nil },
                startedAt: DispatchTime(uptimeNanoseconds: DispatchTime.now().uptimeNanoseconds) - spent)
        }
        XCTAssertNotNil(try ask(.milliseconds(400)))
        XCTAssertLessThanOrEqual(try XCTUnwrap(given.value), .milliseconds(600))
        XCTAssertNil(try ask(.milliseconds(1_001)))
        XCTAssertEqual(line.requests.count, 1)
    }

    /// The bridge's `--guard` gives the event to this guard alone, and one
    /// that is not there says nothing.
    func testTheBridgeSendsTheMessageToThisGuard() throws {
        let runner = HookBridgeRunner(
            receivedAt: { Date() }, requestID: { "hook-request-1" }, report: { XCTFail("\($0)") })
        func ask(_ data: Data, _ mine: NoTaskGuard?) -> (Data?, Int, Int) {
            let transport = Told()
            let others = StubDeviceGuardLine(answer: Self.words)
            let printed = runner.guardAnswer(
                arguments: ["--guard", "--vendor", "claude"], input: data,
                guardian: DeviceGuard(line: others, environment: [:]), noTaskGuard: mine, startedAt: .now(),
                events: transport)
            return (printed, others.requests.count, transport.count)
        }
        let line = StubDeviceGuardLine(answer: Self.words)
        let told = ask(try input(), NoTaskGuard(line: { _ in line }))
        XCTAssertNotNil(told.0)
        XCTAssertEqual([told.1, told.2], [0, 0])
        XCTAssertNil(ask(try input(), nil).0)
        _ = ask(try input(nil, event: "Stop"), NoTaskGuard(line: { _ in line }))
        XCTAssertEqual(line.requests.count, 1, "the end of a turn is another's")
    }

    /// With no helper the message goes on at once.
    func testWithNoHelperTheMessageGoesOn() throws {
        let nowhere = URL(fileURLWithPath: testTemporaryRoot).appendingPathComponent("none-\(UUID().uuidString)/h.sock")
        let began = Date()
        XCTAssertNil(HookBridgeRunner().guardAnswer(
            arguments: ["--guard", "--vendor", "claude"], input: try input(), socketURL: nowhere))
        XCTAssertLessThan(Date().timeIntervalSince(began), 3)
    }

    /// What the guards sent the helper by themselves.
    private final class Told: HookBridgeTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var sent = 0
        var count: Int { lock.withLock { sent } }
        func send(_ data: Data) throws { lock.withLock { sent += 1 } }
    }

    private final class Box<Value>: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: Value?
        var value: Value? { lock.withLock { kept } }
        func set(_ value: Value) { lock.withLock { kept = value } }
    }
}
