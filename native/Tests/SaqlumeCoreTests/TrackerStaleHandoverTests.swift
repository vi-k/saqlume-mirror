import Foundation
import XCTest

@testable import SaqlumeCore

/// Task 435 on the desk: the owner's answer to a question of a gate the
/// task was handed over at with its documents makes the handing over
/// stale. Accept stage and the owner's words wait for the session to take
/// the answers in and hand the stage over again (the owner's choice А).
final class TrackerStaleHandoverTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.saqlume/tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let a = TrackerAgent(holder: "claude A", author: "session a")
    private let workflow = TrackerWorkflowChoice.standard(.en)
    private let clock = Ticks()

    /// A clock a second later on each reading: the feeds tell what came
    /// first by their times.
    private final class Ticks: @unchecked Sendable {
        private let lock = NSLock()
        private var now = ISO8601DateFormatter().date(from: "2026-12-23T05:00:00Z")!
        func next() -> Date {
            lock.withLock {
                now += 1
                return now
            }
        }
    }

    override func setUp() {
        super.setUp()
        project = testTemporaryRoot + "/sh-" + String(UUID().uuidString.prefix(8).lowercased())
        try? fm.createDirectory(atPath: project, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? fm.removeItem(atPath: project)
        super.tearDown()
    }

    // MARK: Helpers

    private var file: String { tracker + "/1-zadacha/task.md" }

    private func read() -> String { (try? String(contentsOfFile: file, encoding: .utf8)) ?? "<missing>" }

    private func doc() -> TrackerDocument { TrackerFormat.parse(read()) }

    private func value(_ key: String) -> String? { doc().header.first { $0.key == key }?.value }

    private func notes() -> [String] {
        doc().entries.filter { $0.author == "note" }.map { $0.text.trimmingCharacters(in: .newlines) }
    }

    private func put(_ name: String, _ text: String) {
        fm.createFile(atPath: tracker + "/1-zadacha/" + name, contents: Data(text.utf8))
    }

    /// A desk with task 1 at work on [stage], entered up to it, held by `a`.
    private func working(on stage: String = "requirements") async throws -> TrackerDesk {
        let clock = clock
        let desk = TrackerDesk(project: project, clock: { clock.next() }, zone: zone, isLive: { _ in true })
        _ = try await desk.apply(.create)
        _ = try await desk.apply(.addTask(epic: nil, title: "Задача", body: nil, after: nil))
        let order = ["requirements", "design", "plan", "build", "trial", "review", "verify", "acceptance"]
        let entered = order[...order.firstIndex(of: stage)!].joined(separator: ", ")
        let text = "---\nstatus: working\nsession: \(a.holder)\nmode: interactive\nworkflow: 1\nstage: \(stage)\n"
            + "entered: \(entered)\n---\nBody.\n"
        try text.write(toFile: file, atomically: false, encoding: .utf8)
        await desk.rescan()
        return desk
    }

    /// Task 1 handed over at the requirements with `requirements.md` and
    /// the question [optional] or not, unanswered.
    private func handedOver(optional: Bool = false, files: [String]? = ["requirements.md"]) async throws
        -> TrackerDesk
    {
        let desk = try await working()
        put("requirements.md", "требования")
        try await ask(desk, optional: optional)
        _ = try await desk.apply(handOver(files: files))
        XCTAssertEqual(value("status"), "review")
        return desk
    }

    private func ask(_ desk: TrackerDesk, optional: Bool = false) async throws {
        _ = try await desk.apply(
            .agentAsk(
                number: 1, by: a,
                question: TrackerQuestion(
                    number: 0, title: "Какой вид?", text: "", by: "", options: ["Вкладки", "Список"],
                    recommended: 1, reason: "как сейчас", verdict: "решать владельцу"),
                optional: optional))
    }

    private func handOver(files: [String]? = nil, reason: String? = nil) -> TrackerChange {
        .agentStatus(
            number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: workflow, reason: reason,
            advice: TrackerStageAdvice(choice: .accept, reason: "готово"), files: files)
    }

    private func answer(_ offer: Int = 1) -> TrackerChange {
        .answerQuestion(number: 1, offer: offer, answer: .option(2), workflow: workflow)
    }

    private func step(_ key: String) -> TrackerChange {
        .agentStage(number: 1, by: a, stage: key, skip: nil, workflow: workflow, expecting: nil)
    }

    private func say(_ desk: TrackerDesk, _ text: String) async throws {
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: text))
    }

    private func refusal(_ desk: TrackerDesk, _ change: TrackerChange) async -> TrackerRefusal? {
        do {
            _ = try await desk.apply(change)
            return nil
        } catch {
            return error as? TrackerRefusal
        }
    }

    private let staleNote = "handing over of stage requirements stale: question 1 answered by the owner"

    private func assertStale(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(value("status"), "working", file: file, line: line)
        XCTAssertNil(doc().waitSince, file: file, line: line)
        XCTAssertNil(doc().advice, file: file, line: line)
        XCTAssertNil(value("over"), file: file, line: line)
        XCTAssertEqual(doc().gateFiles, ["requirements.md"], file: file, line: line)
        XCTAssertEqual(notes().last, staleNote, file: file, line: line)
    }

    private func assertNotStale(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(value("status"), "review", file: file, line: line)
        XCTAssertFalse(notes().contains(staleNote), "\(notes())", file: file, line: line)
    }

    // MARK: The answer makes the handing over stale

    func testThePressedAnswerMakesTheHandingOverStaleAndAcceptStageIsRefused() async throws {
        let desk = try await handedOver()
        let since = try XCTUnwrap(doc().waitSince)
        XCTAssertNotNil(doc().advice)
        _ = try await desk.apply(answer())
        assertStale()
        XCTAssertEqual(notes().suffix(2).first, "question 1 answered by the owner: option 2: Список")
        // A press of the wait before, come late.
        let late = await refusal(desk, .acceptStage(number: 1, stage: "requirements", since: since, workflow: workflow))
        XCTAssertEqual(late, .stageStale(1))
        XCTAssertEqual(value("stage"), "requirements")
        XCTAssertNil(value("accepted"))
    }

    func testTheOwnersWordsTheSessionClosesTheQuestionWithMakeItStaleToo() async throws {
        let desk = try await handedOver()
        try await say(desk, "список")
        _ = try await desk.apply(
            .agentEndQuestion(
                number: 1, by: a, offer: 1, end: .answer("Список", quote: "список"), workflow: workflow))
        assertStale()
        XCTAssertEqual(TrackerDesk.staleHandover(of: doc())?.files, ["requirements.md"])
    }

    /// The acceptance said before the answer, and the one said before the
    /// handing over again, accept nothing; the one after it does, and the
    /// documents recorded are the ones with the answer in.
    func testWordsOfAcceptanceBeforeTheHandingOverAgainDoNotCount() async throws {
        let desk = try await handedOver()
        try await say(desk, "#1 requirements принимаю")
        _ = try await desk.apply(answer())
        assertStale()
        let before = await refusal(desk, step("design"))
        XCTAssertEqual(before, .gate(1, "requirements"))
        try await say(desk, "вопрос 1: список. #1 requirements принимаю")
        put("requirements.md", "требования со списком")
        // Again with no files: the documents stay the gate's.
        _ = try await desk.apply(handOver())
        XCTAssertEqual(value("status"), "review")
        XCTAssertEqual(doc().gateFiles, ["requirements.md"])
        // On review the first gate takes no step but its acceptance.
        let old = await refusal(desk, step("design"))
        XCTAssertEqual(old, .noWayBack(1, "requirements"))
        XCTAssertEqual(value("stage"), "requirements")
        try await say(desk, "#1 requirements принимаю")
        _ = try await desk.apply(step("design"))
        XCTAssertEqual(value("stage"), "design")
        XCTAssertEqual(
            doc().acceptedFiles.map(\.blob),
            [TrackerFolderContent.blobHash(Data("требования со списком".utf8), hashLength: 40)])
    }

    /// Accept stage pressed after the handing over again accepts.
    func testAcceptStageAfterTheHandingOverAgainAccepts() async throws {
        let desk = try await handedOver()
        _ = try await desk.apply(answer())
        _ = try await desk.apply(handOver())
        let since = try XCTUnwrap(doc().waitSince)
        _ = try await desk.apply(.acceptStage(number: 1, stage: "requirements", since: since, workflow: workflow))
        XCTAssertEqual(value("accepted"), "requirements")
    }

    // MARK: What makes none stale

    func testAnOptionalQuestionMakesNoneStale() async throws {
        let desk = try await handedOver(optional: true)
        _ = try await desk.apply(answer())
        assertNotStale()
    }

    func testAQuestionWithdrawnMakesNoneStale() async throws {
        let desk = try await handedOver()
        _ = try await desk.apply(
            .agentEndQuestion(number: 1, by: a, offer: 1, end: .withdraw("не нужен"), workflow: workflow))
        assertNotStale()
    }

    func testAGateHandedOverWithNoDocumentsMakesNoneStale() async throws {
        let desk = try await handedOver(files: nil)
        XCTAssertEqual(doc().gateFiles, [])
        _ = try await desk.apply(answer())
        assertNotStale()
    }

    func testAStageThatIsNoGateMakesNoneStale() async throws {
        let desk = try await working(on: "build")
        put("requirements.md", "требования")
        try await ask(desk)
        _ = try await desk.apply(handOver(reason: "какой вид взять?"))
        _ = try await desk.apply(answer())
        assertNotStale()
    }

    // MARK: Stops at the gate

    /// The session's call at the gate after its handing over, answered,
    /// leaves no Continue to bring the stale handing over back.
    func testACallAtTheGateGoesWithTheStaleHandingOver() async throws {
        let desk = try await handedOver()
        _ = try await desk.apply(handOver(reason: "какой вид взять?"))
        XCTAssertEqual(value("over"), "requirements stuck")
        _ = try await desk.apply(answer())
        assertStale()
        XCTAssertNil(TrackerDesk.resumedOnGate(doc(), "requirements"))
    }

    /// Continue first, the answer after it: the acceptance Continue opened
    /// on the gate goes stale as well (task 231, Б1).
    func testAnAnswerAfterContinueMakesTheGateStale() async throws {
        let desk = try await handedOver()
        _ = try await desk.apply(handOver(reason: "какой вид взять?"))
        _ = try await desk.apply(
            .stageLimit(number: 1, stage: "requirements", since: doc().wait, action: .oneMore, workflow: workflow))
        XCTAssertEqual(value("status"), "working")
        XCTAssertNotNil(TrackerDesk.resumedOnGate(doc(), "requirements"))
        _ = try await desk.apply(answer())
        XCTAssertEqual(notes().last, staleNote)
        XCTAssertNil(TrackerDesk.resumedOnGate(doc(), "requirements"))
        try await say(desk, "#1 requirements принимаю")
        let refused = await refusal(desk, step("design"))
        XCTAssertEqual(refused, .gate(1, "requirements"))
    }

    /// A stop for the gate's time goes with the handing over it held: its
    /// start gives the old words nothing.
    func testAStopForTheGatesTimeGoesWithTheStaleHandingOver() async throws {
        let desk = try await handedOver()
        try await say(desk, "#1 requirements принимаю")
        try read().replacingOccurrences(of: "status: review\n", with: "status: review\nover: requirements time\n")
            .write(toFile: file, atomically: false, encoding: .utf8)
        await desk.rescan()
        XCTAssertEqual(value("over"), "requirements time")
        _ = try await desk.apply(answer())
        assertStale()
        _ = try await desk.apply(handOver())
        let old = await refusal(desk, step("design"))
        XCTAssertEqual(old, .noWayBack(1, "requirements"))
        XCTAssertEqual(value("stage"), "requirements")
    }

    /// The gate's time runs out after the answer, the owner presses
    /// Continue: the stale handing over stays stale, Accept stage and the
    /// old words take nothing (the review of task 435, round 1, finding 1).
    func testContinueAtAStopAfterTheAnswerBringsNoStaleHandingOverBack() async throws {
        let desk = try await handedOver()
        try await say(desk, "#1 requirements принимаю")
        _ = try await desk.apply(answer())
        assertStale()
        try read().replacingOccurrences(of: "status: working\n", with: "status: working\nover: requirements time\n")
            .write(toFile: file, atomically: false, encoding: .utf8)
        await desk.rescan()
        _ = try await desk.apply(
            .stageLimit(number: 1, stage: "requirements", since: doc().wait, action: .oneMore, workflow: workflow))
        XCTAssertNil(value("over"))
        XCTAssertNil(TrackerDesk.resumedOnGate(doc(), "requirements"))
        XCTAssertNil(TrackerDesk.resumedWait(doc()))
        let pressed = await refusal(
            desk, .acceptStage(number: 1, stage: "requirements", since: doc().wait, workflow: workflow))
        XCTAssertNotNil(pressed)
        try await say(desk, "#1 requirements принимаю")
        let said = await refusal(desk, step("design"))
        XCTAssertEqual(said, .gate(1, "requirements"))
        XCTAssertEqual(value("stage"), "requirements")
        XCTAssertNil(value("accepted"))
    }

    /// Another session taking the task on hands over the same gate: the
    /// documents stay (the review of task 435, round 1, finding 2).
    func testAnotherSessionTakingTheTaskOnKeepsTheStaleGatesDocuments() async throws {
        let desk = try await handedOver()
        _ = try await desk.apply(answer())
        let taken = TrackerEntry(at: "2026-12-23 11:00:00 +05:00", author: "note", text: "taken by b")
        var later = doc()
        later.entries.append(taken)
        XCTAssertEqual(TrackerDesk.staleHandover(of: later)?.stage, "requirements")
        XCTAssertEqual(TrackerDesk.staleHandover(of: later)?.files, ["requirements.md"])
        let waits = TrackerEntry(at: "2026-12-23 11:00:00 +05:00", author: "note", text: "waits on #2 by b")
        later.entries.append(waits)
        XCTAssertEqual(TrackerDesk.staleHandover(of: later)?.files, ["requirements.md"])
        let handed = TrackerEntry(at: "2026-12-23 11:00:01 +05:00", author: "note", text: "ready for review by b")
        later.entries.append(handed)
        XCTAssertNil(TrackerDesk.staleHandover(of: later))
    }

    /// A wait on another task between the stale handing over and the next one
    /// takes no document away (the codex review of task 668's design,
    /// finding 3).
    func testAWaitOnAnotherTaskKeepsTheStaleGatesDocuments() async throws {
        let desk = try await handedOver()
        _ = try await desk.apply(answer())
        _ = try await desk.apply(.addTask(epic: nil, title: "Другая", body: nil, after: nil))
        _ = try await desk.apply(
            .agentStatus(number: 1, by: a, status: .waiting, slug: nil, expecting: nil, waits: [2]))
        _ = try await desk.apply(
            .agentPlan(number: 1, by: a, move: .lift, grounds: .itself(reason: "ждать нечего")))
        _ = try await desk.apply(.agentStatus(number: 1, by: a, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(handOver())
        XCTAssertEqual(value("status"), "review")
        XCTAssertEqual(doc().gateFiles, ["requirements.md"])
    }

    // MARK: Readers of the feed

    func testTheWaitForTheOwnerEndsAtTheStaleNote() async throws {
        let desk = try await handedOver()
        _ = try await desk.apply(answer())
        guard case let .success(parsed) = TrackerWorkflow.parse(TrackerWorkflowStandard.copyText(.en)) else {
            return XCTFail("the standard workflow does not parse")
        }
        // The task laid by hand entered its stage in no note.
        let entered = TrackerEntry(at: "2026-12-23 10:00:00 +05:00", author: "note", text: "stage requirements by a")
        let journey = TrackerStageJourney.read([entered] + doc().entries, cycle: parsed.cycles[.task], zone: zone)
        let wait = try XCTUnwrap(journey.visits.last?.waits.last)
        XCTAssertNotNil(wait.to)
        XCTAssertEqual(wait.end, .word)
        XCTAssertFalse(TrackerDesk.waitsForTheOwner(after: doc().entries))
    }

    func testTheSessionHearsToHandTheStageOverAgain() {
        XCTAssertEqual(
            TrackerDesk.handOverAgainText(files: ["requirements.md"], left: []),
            "The handing over of the stage is stale: take the answers into its documents and hand the stage over "
                + "again with set_task review and files: requirements.md. Words of acceptance said before that do "
                + "not count: ask the owner to accept again.")
        XCTAssertTrue(
            TrackerDesk.handOverAgainText(files: ["a.md", "b.html"], left: [2])
                .contains("wait for the last answer"))
    }
}
