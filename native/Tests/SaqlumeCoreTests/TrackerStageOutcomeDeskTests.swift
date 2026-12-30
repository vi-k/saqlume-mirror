import Foundation
import XCTest

@testable import SaqlumeCore

/// Task 322 on the desk, on the disk: the outcome of a stage. A session
/// shown the field (`TrackerStageOutcome.asked`) writes one on every step
/// forward and on every handing over without a reason; the note goes into
/// the feed before the step's. The table of when it is asked is the
/// design's part 1 (`design.md` of task 322).
final class TrackerStageOutcomeDeskTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.saqlume/tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let now = ISO8601DateFormatter().date(from: "2026-12-14T10:40:00Z")!
    private let a = TrackerAgent(holder: "claude A", author: "session a")

    private let workflow: TrackerWorkflowChoice = {
        let text = """
            # Task

            ## Build {id: build}
            Build it.

            ## Plan {id: plan, optional}
            Plan it.

            ## Verify {id: verify}
            Check it.

            ## Trial {id: trial, gate}
            Try it.

            ## Acceptance {id: acceptance, gate}
            Hand it over.
            """
        guard case let .success(parsed) = TrackerWorkflow.parse(text) else {
            fatalError("the test workflow does not parse")
        }
        return TrackerWorkflowChoice(workflow: parsed, origin: .project, files: [], standardIsNewer: false)
    }()

    override func setUp() {
        super.setUp()
        project = testTemporaryRoot + "/so-" + String(UUID().uuidString.prefix(8).lowercased())
        try? fm.createDirectory(atPath: project, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? fm.removeItem(atPath: project)
        super.tearDown()
    }

    // MARK: Helpers

    private func read() -> String {
        (try? String(contentsOfFile: tracker + "/1-zadacha/task.md", encoding: .utf8)) ?? "<missing>"
    }

    private func doc() -> TrackerDocument { TrackerFormat.parse(read()) }

    private func value(_ key: String) -> String? {
        doc().header.first { $0.key == key }?.value
    }

    private func notes() -> [String] {
        doc().entries.filter { $0.author == "note" }.map { $0.text.trimmingCharacters(in: .newlines) }
    }

    private func taskDesk(_ keys: [(String, String)]) async throws -> TrackerDesk {
        try? fm.removeItem(atPath: tracker.parentPath)
        let now = self.now
        let desk = TrackerDesk(project: project, clock: { now }, zone: zone, isLive: { _ in true })
        _ = try await desk.apply(.create)
        _ = try await desk.apply(.addTask(epic: nil, title: "Задача", body: nil, after: nil))
        let text = "---\n" + keys.map { "\($0.0): \($0.1)\n" }.joined() + "---\nBody.\n"
        try text.write(toFile: tracker + "/1-zadacha/task.md", atomically: false, encoding: .utf8)
        await desk.rescan()
        return desk
    }

    /// Task 1 working on [stage], every stage before it entered.
    private func working(_ stage: String?, status: String = "working", wait: Int = 0) async throws -> TrackerDesk {
        var keys: [(String, String)] = [
            ("status", status), ("session", a.holder), ("mode", "interactive"), ("workflow", "1"),
            ("wait", String(wait)),
        ]
        if let stage {
            let order = ["build", "plan", "verify", "trial", "acceptance"]
            let entered = order.prefix(through: order.firstIndex(of: stage)!).joined(separator: ", ")
            keys += [("stage", stage), ("entered", entered)]
        }
        return try await taskDesk(keys)
    }

    private func step(
        _ key: String, skip: String? = nil, rework: Bool = false, outcome: String? = nil, asked: Bool = true
    ) -> TrackerChange {
        .agentStage(
            number: 1, by: a, stage: key, skip: skip, workflow: workflow, expecting: nil, rework: rework,
            outcome: TrackerStageOutcome(text: outcome, asked: asked))
    }

    private func handOver(reason: String? = nil, outcome: String? = nil, asked: Bool = true) -> TrackerChange {
        .agentStatus(
            number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: workflow, reason: reason,
            outcome: TrackerStageOutcome(text: outcome, asked: asked))
    }

    private func accept(_ stage: String) -> TrackerChange {
        .acceptStage(number: 1, stage: stage, since: doc().wait, workflow: workflow)
    }

    private func refusal(_ desk: TrackerDesk, _ change: TrackerChange) async -> TrackerRefusal? {
        do {
            _ = try await desk.apply(change)
            return nil
        } catch {
            return error as? TrackerRefusal
        }
    }

    // MARK: Steps

    // A step forward asks the outcome of the stage it leaves, before
    // anything is written; given, its note goes just before the step's.
    func testAStepForwardWritesTheOutcomeOfTheStageItLeaves() async throws {
        let desk = try await working("build")
        let before = read()
        let missing = await refusal(desk, step("verify", skip: "no plan needed"))
        XCTAssertEqual(missing, .stageOutcome(1, "build", tooLong: false))
        XCTAssertEqual(missing?.routeFailureCode, "tracker_stage_outcome")
        XCTAssertEqual(read(), before)
        let empty = await refusal(desk, step("verify", skip: "no plan needed", outcome: ""))
        XCTAssertEqual(empty, .stageOutcome(1, "build", tooLong: false))

        _ = try await desk.apply(step("verify", skip: "no plan needed", outcome: "Карточка у плашек готова."))
        XCTAssertEqual(value("stage"), "verify")
        XCTAssertEqual(Array(notes().suffix(3)), [
            "outcome of stage build by a: Карточка у плашек готова.",
            "stage plan skipped by a: no plan needed",
            "stage verify by a",
        ])
    }

    // One past the longest is refused whether asked or not.
    func testALongOutcomeIsRefused() async throws {
        let desk = try await working("build")
        let long = String(repeating: "я", count: TrackerFields.longestOutcome + 1)
        for asked in [true, false] {
            let refused = await refusal(desk, step("plan", outcome: long, asked: asked))
            XCTAssertEqual(refused, .stageOutcome(1, "build", tooLong: true))
            let handed = await refusal(desk, handOver(reason: "stuck", outcome: long, asked: asked))
            XCTAssertEqual(handed, .stageOutcome(1, "build", tooLong: true))
        }
        _ = try await desk.apply(step("plan", outcome: String(repeating: "я", count: TrackerFields.longestOutcome)))
        XCTAssertEqual(value("stage"), "plan")
    }

    // A session not shown the field goes on without it: one started before
    // task 322, or whose helper did not name the field.
    func testASessionNotAskedGoesOnWithoutAnOutcome() async throws {
        let desk = try await working("build")
        _ = try await desk.apply(step("plan", asked: false))
        XCTAssertEqual(value("stage"), "plan")
        XCTAssertEqual(notes().last, "stage plan by a")
        XCTAssertFalse(notes().contains { $0.hasPrefix("outcome of stage") })
    }

    // Not asked on the first stage, a step back or onto the stage the task
    // stands on; given there, it is written all the same.
    func testNoOutcomeIsAskedOnAFirstStageABackStepOrTheSameStage() async throws {
        let fresh = try await working(nil)
        _ = try await fresh.apply(step("build"))
        XCTAssertEqual(value("stage"), "build")

        let back = try await working("verify")
        _ = try await back.apply(step("build"))
        XCTAssertEqual(value("stage"), "build")
        XCTAssertFalse(notes().contains { $0.hasPrefix("outcome of stage") })

        let again = try await working("verify")
        _ = try await again.apply(step("build", outcome: "Вернулся: в проверке нашлась ошибка."))
        XCTAssertEqual(Array(notes().suffix(2)), [
            "outcome of stage verify by a: Вернулся: в проверке нашлась ошибка.",
            "stage build by a",
        ])

        let same = try await working("verify")
        _ = try await same.apply(step("verify"))
        XCTAssertEqual(value("stage"), "verify")
    }

    // MARK: Handing over

    // A handing over without a reason asks the outcome; with a reason it
    // calls the owner and may go without. The note goes before the call.
    func testAHandingOverAsksTheOutcomeUnlessItCallsTheOwner() async throws {
        let desk = try await working("trial")
        let missing = await refusal(desk, handOver())
        XCTAssertEqual(missing, .stageOutcome(1, "trial", tooLong: false))

        _ = try await desk.apply(handOver(reason: "нужен твой выбор"))
        XCTAssertEqual(value("status"), "review")
        XCTAssertEqual(notes().last, "ready for review by a: нужен твой выбор")

        let handed = try await working("trial")
        _ = try await handed.apply(handOver(outcome: "Окно показано, переделок нет."))
        XCTAssertEqual(Array(notes().suffix(2)), [
            "outcome of stage trial by a: Окно показано, переделок нет.",
            "ready for review by a",
        ])
    }

    // Handed over with its outcome and accepted, the gate needs none on
    // the step on; reopened for rework, it needs one again.
    func testTheOutcomeWrittenAtTheHandingOverServesTheStepOn() async throws {
        let desk = try await working("trial")
        _ = try await desk.apply(handOver(outcome: "Окно показано."))
        _ = try await desk.apply(accept("trial"))
        _ = try await desk.apply(step("acceptance"))
        XCTAssertEqual(value("stage"), "acceptance")
        XCTAssertEqual(notes().filter { $0.hasPrefix("outcome of stage") }, ["outcome of stage trial by a: Окно показано."])

        let reworked = try await working("trial")
        _ = try await reworked.apply(handOver(outcome: "Окно показано."))
        _ = try await reworked.apply(step("trial", rework: true))
        let missing = await refusal(reworked, handOver())
        XCTAssertEqual(missing, .stageOutcome(1, "trial", tooLong: false))
        _ = try await reworked.apply(handOver(outcome: "Переделал по слову."))
        _ = try await reworked.apply(accept("trial"))
        _ = try await reworked.apply(step("acceptance", outcome: "Ещё строка."))
        XCTAssertEqual(notes().filter { $0.hasPrefix("outcome of stage") }, [
            "outcome of stage trial by a: Окно показано.",
            "outcome of stage trial by a: Переделал по слову.",
            "outcome of stage trial by a: Ещё строка.",
        ])
    }

    // The note is no step, no call and no offer: the stage, the wait and
    // the offers read as before it.
    func testTheNoteOfAnOutcomeIsNoStepNorCall() {
        let note = TrackerEntry(
            at: "", author: "note",
            text: TrackerFormat.outcomeNote(stage: "build", by: "one: two", text: "Сделано: всё."))
        XCTAssertEqual(note.text, "outcome of stage build by one - two: Сделано: всё.")
        let read = TrackerFormat.outcome(in: note)
        XCTAssertEqual(read?.stage, "build")
        XCTAssertEqual(read?.by, "one - two")
        XCTAssertEqual(read?.text, "Сделано: всё.")
        XCTAssertNil(TrackerFormat.outcome(in: TrackerEntry(at: "", author: "owner", text: note.text)))
        XCTAssertNil(TrackerFormat.reviewResult(in: note))
        XCTAssertNil(TrackerFormat.noRound(in: note))
        var doc = TrackerFormat.parse("---\nstatus: working\n---\nBody.\n")
        doc.entries = [note]
        XCTAssertTrue(TrackerFormat.offers(in: doc).isEmpty)
        doc.entries.append(TrackerEntry(at: "", author: "note", text: "stage verify by a"))
        XCTAssertFalse(TrackerDesk.outcomeWritten(doc, stage: "build"))
    }

    // An outcome written on a handover the owner then answered with «go on»
    // is of the work before it: the stage goes on, and its leaving asks
    // it anew (codex review of task 322, finding 7).
    func testAnOutcomeBeforeTheOwnersGoOnIsNotTheStagesLast() {
        for answer in [
            "stage build goes on by owner",
            "stage build half an hour more by owner",
            "stage build one more round by owner",
            "stage build limits anew by owner (was 1 h)",
            "stage build half an hour more by a on the owner's word (was 1 h): ещё",
        ] {
            var doc = TrackerFormat.parse("---\nstatus: working\n---\nBody.\n")
            doc.entries = [
                TrackerEntry(at: "", author: "note", text: TrackerFormat.outcomeNote(stage: "build", by: "a", text: "Половина.")),
                TrackerEntry(at: "", author: "note", text: "ready for review by a: нужен ответ"),
            ]
            XCTAssertTrue(TrackerDesk.outcomeWritten(doc, stage: "build"))
            doc.entries.append(TrackerEntry(at: "", author: "note", text: answer))
            XCTAssertFalse(TrackerDesk.outcomeWritten(doc, stage: "build"), answer)
        }
    }
}
