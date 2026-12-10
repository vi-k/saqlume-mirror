import Foundation
@testable import SaqlumeCore
import XCTest

final class PickerDeskTests: XCTestCase {
    private static let key = PickerDesk.Key(vendor: .claude, sessionID: "s1")
    private static let moment = Date(timeIntervalSince1970: 1_800_000_000)
    private static let colour = PickerQuestion(
        question: "Which colour?", header: "Colour",
        options: [PickerOption(label: "Red", description: nil), PickerOption(label: "Blue", description: "Cold")],
        multiSelect: false
    )

    /// The guard's question on a task of its own, asked [after] seconds
    /// past `moment`.
    private static func asking(
        _ desk: PickerDesk,
        id: String,
        by pid: Int32? = nil,
        key: PickerDesk.Key = key,
        after: TimeInterval = 0
    ) -> Task<PickerReply?, Never> {
        let colour = colour, moment = moment.addingTimeInterval(after)
        return Task.detached { await desk.ask(key, questions: [colour], askedBy: pid, at: moment, id: id) }
    }

    /// What [asked] gave when it should not wait: a picker that waits all
    /// the same fails the case and is let go, not left to hang the run.
    private func letGoAtOnce(
        _ asked: Task<PickerReply?, Never>,
        _ desk: PickerDesk,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async -> PickerReply? {
        let done = Flag()
        Task { _ = await asked.value; done.raise() }
        for _ in 0..<500 where !done.raised {
            try? await Task.sleep(for: .milliseconds(2))
        }
        if !done.raised {
            XCTFail("the picker waits", file: file, line: line)
            desk.release(Self.key, at: .distantFuture)
        }
        return await asked.value
    }

    /// Waits until the desk holds [count] pickers.
    private func waitFor(_ desk: PickerDesk, count: Int) async {
        for _ in 0..<500 where desk.count != count {
            try? await Task.sleep(for: .milliseconds(2))
        }
        XCTAssertEqual(desk.count, count)
    }

    func testTheWindowsAnswerReachesTheGuard() async {
        let desk = PickerDesk()
        let asked = Self.asking(desk, id: "p1")
        await waitFor(desk, count: 1)
        XCTAssertEqual(desk.picker(Self.key), PendingPicker(id: "p1", sessionID: "s1", since: Self.moment, questions: [Self.colour]))
        XCTAssertEqual(desk.picker(vendor: .claude, ids: [nil, "other", "s1"])?.id, "p1")
        XCTAssertTrue(desk.answer(Self.key, id: "p1", answers: ["Blue"]))
        let answers = await asked.value
        XCTAssertEqual(answers, .answers(["Blue"]))
        XCTAssertNil(desk.picker(Self.key))
    }

    func testAnAnswerWithNoWordReachesTheGuard() async {
        let desk = PickerDesk()
        let asked = Self.asking(desk, id: "p1")
        await waitFor(desk, count: 1)
        XCTAssertTrue(desk.answer(Self.key, id: "p1", answers: [nil]))
        let answers = await asked.value
        XCTAssertEqual(answers, .answers([nil]))
        XCTAssertNil(desk.picker(Self.key))
    }

    func testAnAnswerThatDoesNotFitIsRefusedAndThePickerWaits() async {
        let desk = PickerDesk()
        let asked = Self.asking(desk, id: "p1")
        await waitFor(desk, count: 1)
        XCTAssertFalse(desk.answer(Self.key, id: "p1", answers: []))
        XCTAssertFalse(desk.answer(Self.key, id: "p1", answers: ["  "]))
        XCTAssertFalse(desk.answer(Self.key, id: "p1", answers: ["Red", "Blue"]))
        XCTAssertFalse(desk.answer(Self.key, id: "older", answers: ["Red"]))
        XCTAssertFalse(desk.answer(PickerDesk.Key(vendor: .claude, sessionID: "s2"), id: "p1", answers: ["Red"]))
        XCTAssertEqual(desk.count, 1)
        desk.release(Self.key, at: Self.moment)
        let answers = await asked.value
        XCTAssertNil(answers)
    }

    /// The owner's Esc in the window reaches the guard as a refusal, and
    /// the picker leaves the desk with it (the owner's task 209).
    func testTheWindowsEscReachesTheGuard() async {
        let desk = PickerDesk()
        let asked = Self.asking(desk, id: "p1")
        await waitFor(desk, count: 1)
        XCTAssertFalse(desk.decline(Self.key, id: "older"))
        XCTAssertFalse(desk.decline(PickerDesk.Key(vendor: .claude, sessionID: "s2"), id: "p1"))
        XCTAssertTrue(desk.decline(Self.key, id: "p1"))
        let reply = await asked.value
        XCTAssertEqual(reply, .declined)
        XCTAssertNil(desk.picker(Self.key))
    }

    /// Esc and the answers, the terminal's answer and Esc: the first wins,
    /// and the one after it is told it was late.
    func testTheFirstOfEscAndAnAnswerWins() async {
        let desk = PickerDesk()
        let answered = Self.asking(desk, id: "p1")
        await waitFor(desk, count: 1)
        XCTAssertTrue(desk.answer(Self.key, id: "p1", answers: ["Red"]))
        XCTAssertFalse(desk.decline(Self.key, id: "p1"))
        let answers = await answered.value
        XCTAssertEqual(answers, .answers(["Red"]))

        let declined = Self.asking(desk, id: "p2")
        await waitFor(desk, count: 1)
        XCTAssertTrue(desk.decline(Self.key, id: "p2"))
        XCTAssertFalse(desk.answer(Self.key, id: "p2", answers: ["Red"]))
        let refusal = await declined.value
        XCTAssertEqual(refusal, .declined)

        let letGo = Self.asking(desk, id: "p3", after: 1)
        await waitFor(desk, count: 1)
        desk.release(Self.key, at: Self.moment.addingTimeInterval(1))
        XCTAssertFalse(desk.decline(Self.key, id: "p3"))
        let none = await letGo.value
        XCTAssertNil(none)
    }

    func testTheFirstAnswerWins() async {
        let desk = PickerDesk()
        let asked = Self.asking(desk, id: "p1")
        await waitFor(desk, count: 1)
        desk.release(Self.key, at: Self.moment)
        XCTAssertFalse(desk.answer(Self.key, id: "p1", answers: ["Red"]))
        let answers = await asked.value
        XCTAssertNil(answers)
    }

    /// The end of the picker before, come late, leaves the next one: the
    /// window's answer to the first, its `PostToolUse` slower than the
    /// second picker's guard. Codex's review of 2026-12-03, finding 1.
    func testAnEndOlderThanThePickerLeavesIt() async {
        let desk = PickerDesk()
        let asked = Self.asking(desk, id: "p2")
        await waitFor(desk, count: 1)
        desk.release(Self.key, at: Self.moment.addingTimeInterval(-0.001))
        XCTAssertEqual(desk.picker(Self.key)?.id, "p2")
        desk.release(Self.key, at: Self.moment)
        let answers = await asked.value
        XCTAssertNil(answers)
        XCTAssertEqual(desk.count, 0)
    }

    /// A guard asking again over a helper's restart for a picker the
    /// terminal answered meanwhile is let go at once, and one asked after
    /// that end waits. Codex's review of 2026-12-03, finding 2.
    func testAPickerLetGoBeforeItIsAskedAgainIsLetGoAtOnce() async {
        let desk = PickerDesk()
        desk.release(Self.key, at: Self.moment)
        let again = await letGoAtOnce(Self.asking(desk, id: "p1"), desk)
        XCTAssertNil(again)
        XCTAssertEqual(desk.count, 0)

        let next = Self.asking(desk, id: "p2", after: 1)
        await waitFor(desk, count: 1)
        XCTAssertTrue(desk.answer(Self.key, id: "p2", answers: ["Red"]))
        let answers = await next.value
        XCTAssertEqual(answers, .answers(["Red"]))

        // An older end does not move the one kept, and another session's
        // says nothing of this one.
        let other = PickerDesk.Key(vendor: .claude, sessionID: "s2")
        desk.release(Self.key, at: Self.moment.addingTimeInterval(-10))
        desk.release(other, at: Self.moment.addingTimeInterval(5))
        let older = await letGoAtOnce(Self.asking(desk, id: "p3"), desk)
        XCTAssertNil(older)
        let later = Self.asking(desk, id: "p4", after: 2)
        await waitFor(desk, count: 1)
        desk.release(Self.key, at: Self.moment.addingTimeInterval(3))
        let laterAnswers = await later.value
        XCTAssertNil(laterAnswers)

        // Forgotten after a day, as long as a guard waits.
        desk.release(Self.key, at: Self.moment.addingTimeInterval(PickerDesk.remembered + 10))
        let forgotten = Self.asking(desk, id: "p5", key: other, after: 4)
        await waitFor(desk, count: 1)
        XCTAssertEqual(desk.picker(other)?.id, "p5")
        desk.release(other, at: Self.moment.addingTimeInterval(4))
        let forgottenAnswers = await forgotten.value
        XCTAssertNil(forgottenAnswers)
    }

    func testASecondQuestionLetsTheFirstGo() async {
        let desk = PickerDesk()
        let first = Self.asking(desk, id: "p1")
        await waitFor(desk, count: 1)
        let second = Self.asking(desk, id: "p2")
        let firstAnswers = await first.value
        XCTAssertNil(firstAnswers)
        await waitFor(desk, count: 1)
        XCTAssertEqual(desk.picker(Self.key)?.id, "p2")
        XCTAssertTrue(desk.answer(Self.key, id: "p2", answers: ["Red"]))
        let secondAnswers = await second.value
        XCTAssertEqual(secondAnswers, .answers(["Red"]))
    }

    /// A guard whose question reached the helper late, after its picker was
    /// answered in the terminal and the next one asked, leaves the next one
    /// on the desk: else the next picker waits in the terminal with no card,
    /// and the late one is let go by its own `PostToolUse` a moment later.
    /// Found by `tool/picker_model`, world order.
    func testAnOlderQuestionLeavesTheNewerOneWaiting() async {
        let desk = PickerDesk()
        let newer = Self.asking(desk, id: "p2", after: 2)
        await waitFor(desk, count: 1)
        let older = await letGoAtOnce(Self.asking(desk, id: "p1"), desk)
        XCTAssertNil(older)
        XCTAssertEqual(desk.picker(Self.key)?.id, "p2")
        XCTAssertTrue(desk.answer(Self.key, id: "p2", answers: ["Red"]))
        let newerAnswers = await newer.value
        XCTAssertEqual(newerAnswers, .answers(["Red"]))
    }

    func testACancelledGuardLetsThePickerGo() async {
        let desk = PickerDesk()
        let asked = Self.asking(desk, id: "p1")
        await waitFor(desk, count: 1)
        asked.cancel()
        let answers = await asked.value
        XCTAssertNil(answers)
        XCTAssertEqual(desk.count, 0)
    }

    func testTheBridgeGoneLetsThePickerGo() async throws {
        let desk = PickerDesk()
        let bridge = Process()
        bridge.executableURL = URL(fileURLWithPath: "/bin/sleep")
        bridge.arguments = ["30"]
        try bridge.run()
        let asked = Self.asking(desk, id: "p1", by: bridge.processIdentifier)
        await waitFor(desk, count: 1)
        bridge.terminate()
        let answers = await asked.value
        XCTAssertNil(answers)
        XCTAssertEqual(desk.count, 0)
    }

    func testABridgeGoneBeforeItAskedLetsThePickerGoAtOnce() async throws {
        let desk = PickerDesk()
        let bridge = Process()
        bridge.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try bridge.run()
        bridge.waitUntilExit()
        let answers = await desk.ask(Self.key, questions: [Self.colour], askedBy: bridge.processIdentifier, at: Self.moment)
        XCTAssertNil(answers)
        XCTAssertEqual(desk.count, 0)
    }

    func testEveryChangeIsTold() async {
        let desk = PickerDesk()
        let told = Told()
        desk.onChange { told.add($0) }
        let asked = Self.asking(desk, id: "p1")
        await waitFor(desk, count: 1)
        desk.answer(Self.key, id: "p1", answers: ["Red"])
        _ = await asked.value
        XCTAssertEqual(told.keys, [Self.key, Self.key])
    }

    /// One word a question, or none for a question left unanswered: the
    /// owner's «Submit» sends with some or all of them so, as the
    /// terminal's does (the owner, 2026-12-10).
    func testAPickerIsAnsweredOnlyByOneWordAQuestion() {
        let picker = PendingPicker(id: "p", sessionID: "s1", since: Self.moment, questions: [Self.colour, Self.colour])
        XCTAssertTrue(picker.isAnswered(by: ["Red", "Blue, Red"]))
        XCTAssertTrue(picker.isAnswered(by: ["Red", nil]))
        XCTAssertTrue(picker.isAnswered(by: [nil, nil]))
        XCTAssertFalse(picker.isAnswered(by: ["Red"]))
        XCTAssertFalse(picker.isAnswered(by: [nil]))
        XCTAssertFalse(picker.isAnswered(by: ["Red", ""]))
        XCTAssertFalse(picker.isAnswered(by: [nil, " \n"]))
        XCTAssertTrue(picker.isAnswered(by: ["Red", String(repeating: "x", count: PickerQuestion.longestAnswer)]))
        XCTAssertFalse(picker.isAnswered(by: ["Red", String(repeating: "x", count: PickerQuestion.longestAnswer + 1)]))
    }

    func testTheRowCarriesThePickerInTheSnapshot() throws {
        let row = AgentSession(
            id: "r", vendor: .claude, state: "waiting", cwdBasename: "p", startedAt: Self.moment, pid: 1
        ).with(picker: PendingPicker(id: "p1", sessionID: "s1", since: Self.moment, questions: [Self.colour]))
        let json = try ProtocolCodec.encodeDomain(row)
        guard case let .object(picker)? = json["picker"],
              case let .array(questions)? = picker["questions"],
              case let .object(question)? = questions.first,
              case let .array(options)? = question["options"],
              case let .object(option)? = options.last
        else { return XCTFail("no picker in \(json)") }
        XCTAssertEqual(picker["id"], .string("p1"))
        XCTAssertEqual(picker["session_id"], .string("s1"))
        XCTAssertEqual(question["multi_select"], .bool(false))
        XCTAssertEqual(question["header"], .string("Colour"))
        XCTAssertEqual(option["description"], .string("Cold"))
        XCTAssertNil(row.with(picker: nil).picker)
    }
}

private final class Told: @unchecked Sendable {
    private let lock = NSLock()
    private var told: [PickerDesk.Key] = []
    var keys: [PickerDesk.Key] { lock.withLock { told } }
    func add(_ key: PickerDesk.Key) { lock.withLock { told.append(key) } }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var up = false

    var raised: Bool { lock.withLock { up } }

    func raise() { lock.withLock { up = true } }
}
