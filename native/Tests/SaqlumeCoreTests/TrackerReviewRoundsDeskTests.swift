import Foundation
import XCTest

@testable import SaqlumeCore

/// Task 269 on the desk, on the disk: the rounds of a stage with
/// `findings`, which `post_review` closes. A round is open while fewer
/// results are handed (`reviewed`) than rounds begun (`rounds`). The design
/// is task 269's `design.md`, part 2, the table of steps.
final class TrackerReviewRoundsDeskTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let now = ISO8601DateFormatter().date(from: "2026-12-12T10:40:00Z")!
    private let a = TrackerAgent(holder: "claude A", author: "session a")

    private let workflow: TrackerWorkflowChoice = {
        let text = """
            # Task

            ## Build {id: build}
            Build it.

            ## Review {id: review, rounds: 2, findings}
            Review it.

            ## Trial {id: trial, gate}
            Try it.

            ## Verify {id: verify}
            Check it.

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
        project = testTemporaryRoot + "/sl-" + String(UUID().uuidString.prefix(8).lowercased())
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

    /// A desk with task 1 laid by hand with [keys].
    private func taskDesk(_ keys: KeyValuePairs<String, String>) async throws -> TrackerDesk {
        try await taskDesk(keys.map { ($0.key, $0.value) })
    }

    private func taskDesk(_ keys: [(String, String)]) async throws -> TrackerDesk {
        try? fm.removeItem(atPath: tracker)
        let now = self.now
        let desk = TrackerDesk(project: project, clock: { now }, zone: zone, isLive: { _ in true })
        _ = try await desk.apply(.create)
        _ = try await desk.apply(.addTask(epic: nil, title: "Задача", body: nil, after: nil))
        let text = "---\n" + keys.map { "\($0.0): \($0.1)\n" }.joined() + "---\nBody.\n"
        try text.write(toFile: tracker + "/1-zadacha/task.md", atomically: false, encoding: .utf8)
        await desk.rescan()
        return desk
    }

    /// Task 1 working on [stage], with [counts] as the header writes them.
    private func working(_ stage: String, _ counts: KeyValuePairs<String, String> = [:]) async throws
        -> TrackerDesk
    {
        var keys: [(String, String)] = [
            ("status", "working"), ("session", a.holder), ("mode", "interactive"), ("workflow", "1"),
            ("stage", stage), ("entered", stage == "build" ? "build" : "build, \(stage)"),
        ]
        keys += counts.map { ($0.key, $0.value) }
        return try await taskDesk(keys)
    }

    private func step(_ key: String, rework: Bool = false) -> TrackerChange {
        .agentStage(number: 1, by: a, stage: key, skip: nil, workflow: workflow, expecting: nil, rework: rework)
    }

    private func refusal(_ desk: TrackerDesk, _ change: TrackerChange) async -> TrackerRefusal? {
        do {
            _ = try await desk.apply(change)
            return nil
        } catch {
            return error as? TrackerRefusal
        }
    }

    /// The result of the open round handed, as `post_review` will write it.
    private func hand(_ desk: TrackerDesk, reviewed: Int) async throws {
        var changed = doc()
        changed.set("reviewed", "review \(reviewed)")
        try TrackerFormat.replacingHeader(in: read(), with: changed)
            .write(toFile: tracker + "/1-zadacha/task.md", atomically: false, encoding: .utf8)
        await desk.rescan()
    }

    // MARK: Steps

    // The step onto the stage begins round 1 with none handed; the step
    // onto it again while the round is open begins none and writes nothing.
    func testAStepOntoTheStageBeginsARoundThatStaysOpen() async throws {
        let desk = try await working("build")
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("rounds"), "review 1")
        XCTAssertEqual(value("reviewed"), "review 0")
        XCTAssertEqual(notes().last, "stage review by a")
        let before = read()
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(read(), before)
    }

    // Forward from an open round is refused with nothing written, and the
    // refusal tells how to hand the result; back is open, and the step onto
    // the stage again goes on with the same round.
    func testAnOpenRoundHoldsTheStepForwardButNotBack() async throws {
        let desk = try await working("build")
        _ = try await desk.apply(step("review"))
        let before = read()
        let refused = await refusal(desk, step("verify"))
        XCTAssertEqual(refused, .reviewOwed(1, "review", round: 1))
        XCTAssertEqual(refused?.routeFailureCode, "tracker_review_owed")
        XCTAssertTrue(refused?.routeFailureMessage.contains("post_review {task: 1, round: 1}") == true)
        XCTAssertTrue(refused?.routeFailureMessage.contains("restart the session") == true)
        XCTAssertEqual(read(), before)
        _ = try await desk.apply(step("build"))
        XCTAssertEqual(value("stage"), "build")
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("rounds"), "review 1")
        XCTAssertEqual(value("reviewed"), "review 0")
    }

    // A round handed is closed: forward goes, and the next step onto the
    // stage is the next round, open again.
    func testAHandedRoundLetsTheTaskOnAndTheNextStepBeginsTheNext() async throws {
        let desk = try await working("build")
        _ = try await desk.apply(step("review"))
        try await hand(desk, reviewed: 1)
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("rounds"), "review 2")
        XCTAssertEqual(value("reviewed"), "review 1")
        XCTAssertEqual(notes().last, "round 2 of stage review by a")
        try await hand(desk, reviewed: 2)
        _ = try await desk.apply(step("trial"))
        XCTAssertEqual(value("stage"), "trial")
    }

    // A task from before findings owes nothing: it goes forward, and its
    // next round writes the rounds it had as handed.
    func testATaskFromBeforeFindingsOwesNothing() async throws {
        let desk = try await working("review", ["rounds": "review 1"])
        _ = try await desk.apply(step("trial"))
        XCTAssertEqual(value("stage"), "trial")
        XCTAssertNil(value("reviewed"))

        let again = try await working("review", ["rounds": "review 1"])
        _ = try await again.apply(step("review"))
        XCTAssertEqual(value("rounds"), "review 2")
        XCTAssertEqual(value("reviewed"), "review 1")
    }

    // A step onto the stage from another past its rounds goes through and
    // begins none: the session fixes a little and goes on, or steps onto
    // it again for the owner to decide, which stops the task as before.
    func testAStepOntoASpentStageBeginsNoRound() async throws {
        let desk = try await working("build", ["rounds": "review 2", "reviewed": "review 2"])
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("stage"), "review")
        XCTAssertEqual(value("rounds"), "review 2")
        XCTAssertEqual(value("reviewed"), "review 2")
        XCTAssertNil(value("over"))
        XCTAssertEqual(notes().last, "stage review by a")
        let refused = await refusal(desk, step("review"))
        XCTAssertEqual(refused, .stageLimit(1, "review", .rounds, counted: 2, allowed: 2))
        XCTAssertEqual(value("over"), "review rounds")
        XCTAssertEqual(value("status"), "review")
    }

    // The owner's Return onto the stage is its first round, open.
    func testTheOwnersReturnOpensTheFirstRound() async throws {
        let desk = try await taskDesk([
            "status": "review", "session": a.holder, "mode": "interactive", "workflow": "1",
            "stage": "acceptance", "entered": "build, review, verify, acceptance", "wait": "1",
            "rounds": "review 2", "reviewed": "review 2",
        ])
        _ = try await desk.apply(.returnToStage(number: 1, stage: "review", text: nil, workflow: workflow))
        XCTAssertEqual(value("rounds"), "review 1")
        XCTAssertEqual(value("reviewed"), "review 0")
        let refused = await refusal(desk, step("verify"))
        XCTAssertEqual(refused?.routeFailureCode, "tracker_review_owed")
    }

    // The owner's Anew keeps an open round and counts a closed stage from
    // nothing, whatever stopped it.
    func testAnewKeepsOnlyAnOpenRound() async throws {
        let closed = try await taskDesk([
            "status": "review", "session": a.holder, "mode": "interactive", "workflow": "1",
            "stage": "review", "entered": "build, review", "wait": "1", "over": "review rounds",
            "rounds": "review 2", "reviewed": "review 2",
        ])
        _ = try await closed.apply(
            .stageLimit(number: 1, stage: "review", since: 1, action: .anew, workflow: workflow))
        XCTAssertEqual(value("rounds"), "review 0")
        XCTAssertEqual(value("reviewed"), "review 0")
        _ = try await closed.apply(step("review"))
        XCTAssertEqual(value("rounds"), "review 1")

        let open = try await taskDesk([
            "status": "review", "session": a.holder, "mode": "interactive", "workflow": "1",
            "stage": "review", "entered": "build, review", "wait": "1", "over": "review stuck",
            "rounds": "review 2", "reviewed": "review 1",
        ])
        _ = try await open.apply(
            .stageLimit(number: 1, stage: "review", since: 1, action: .anew, workflow: workflow))
        XCTAssertEqual(value("rounds"), "review 1")
        XCTAssertEqual(value("reviewed"), "review 0")
        let refused = await refusal(open, step("verify"))
        XCTAssertEqual(refused?.routeFailureCode, "tracker_review_owed")
    }

    // The owner's "continue" in the feed answers the call as Continue does
    // (task 288): the open round goes on, its count as it was.
    func testContinueKeepsAnOpenRound() async throws {
        let desk = try await taskDesk([
            "status": "review", "session": a.holder, "mode": "interactive", "workflow": "1",
            "stage": "review", "entered": "build, review", "wait": "1", "over": "review stuck",
            "rounds": "review 2", "reviewed": "review 1",
        ])
        _ = try await desk.apply(
            .agentStatus(
                number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: workflow,
                reason: "нужен ответ"))
        _ = try await desk.apply(.comment(number: 1, text: "продолжай", images: []))
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("status"), "working")
        XCTAssertEqual(value("rounds"), "review 2")
        XCTAssertEqual(value("reviewed"), "review 1")
        XCTAssertEqual(
            notes().suffix(2), ["review withdrawn by a", "stage review goes on by a on the owner's word: продолжай"])
    }

    // The session calls the owner with every round of review handed: their
    // «продолжай» and the session's step back onto review go on with the
    // work, no round begun and no stop for rounds (task 288; the review of
    // its design, finding 3).
    func testContinueAtACallWithEveryRoundHandedBeginsNone() async throws {
        let desk = try await taskDesk([
            "status": "working", "session": a.holder, "mode": "interactive", "workflow": "1",
            "stage": "review", "entered": "build, review", "rounds": "review 2", "reviewed": "review 2",
        ])
        _ = try await desk.apply(
            .agentStatus(
                number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: workflow,
                reason: "править без ревью?"))
        _ = try await desk.apply(.comment(number: 1, text: "продолжай", images: []))
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("status"), "working")
        XCTAssertNil(value("over"))
        XCTAssertEqual(value("rounds"), "review 2")
        XCTAssertEqual(value("reviewed"), "review 2")
        XCTAssertNil(value("extra"))
    }

    // MARK: Rework

    // At the gate the task waits at, a step onto it with rework says the
    // owner asked for a change; without rework, or anywhere else, the note
    // is as before.
    func testReworkAtTheGateIsSaidInTheNote() async throws {
        func atGate() async throws -> TrackerDesk {
            try await taskDesk([
                "status": "review", "session": a.holder, "mode": "interactive", "workflow": "1",
                "stage": "trial", "entered": "build, review, trial", "wait": "1",
                "rounds": "review 1", "reviewed": "review 1",
            ])
        }
        let desk = try await atGate()
        _ = try await desk.apply(step("trial", rework: true))
        XCTAssertEqual(value("status"), "working")
        XCTAssertEqual(notes().last, "review withdrawn for rework by a")

        let plain = try await atGate()
        _ = try await plain.apply(step("trial"))
        XCTAssertEqual(notes().last, "review withdrawn by a")

        let back = try await atGate()
        _ = try await back.apply(step("build", rework: true))
        XCTAssertFalse(notes().contains { $0.contains("rework") })
    }

    // MARK: post_review

    private func review(
        _ round: Int?, findings: [TrackerFinding] = [], bar: [String]? = nil, corrected: Bool = false,
        known: Bool = false
    ) -> TrackerChange {
        .agentReview(
            number: 1, by: a,
            review: TrackerReviewPost(
                round: round, reviewer: "codex", model: "gpt-6.2-sol", effort: "xhigh", author: "claude-opus-5-5",
                findings: findings, bar: bar, corrected: corrected, fieldsKnown: known),
            workflow: workflow)
    }

    private func noRound(_ reason: String) -> TrackerChange {
        .agentReview(number: 1, by: a, review: TrackerReviewPost(noRound: reason), workflow: workflow)
    }

    private func results() -> [TrackerReviewResult] { TrackerFormat.reviewResults(in: doc()) }

    // The result of the open round closes it, its note in the feed; then
    // the step forward goes.
    func testTheResultOfTheOpenRoundClosesIt() async throws {
        let desk = try await working("build")
        _ = try await desk.apply(step("review"))
        let finding = TrackerFinding(title: "Счёт врёт", verdict: .defect, rule: "Д1", fate: .fix)
        _ = try await desk.apply(review(1, findings: [finding], bar: ["Д1", "Н1"]))
        XCTAssertEqual(value("rounds"), "review 1")
        XCTAssertEqual(value("reviewed"), "review 1")
        XCTAssertEqual(
            notes().last,
            """
            findings of round 1 at stage review by a: codex
            models: reviewer gpt-6.2-sol xhigh, author claude-opus-5-5
            bar: Д1 Н1
            - defect Д1 fix: Счёт врёт
            """)
        XCTAssertEqual(results().map(\.findings), [[finding]])
        _ = try await desk.apply(step("trial"))
        XCTAssertEqual(value("stage"), "trial")
    }

    // Task 322: a defect's severity. A session shown the field gives it with
    // every defect; one whose schema lacks it is not stopped; a severity
    // goes with a defect alone; a corrected round may be one written before
    // the field.
    func testADefectCarriesItsSeverityWhenTheFieldIsKnown() async throws {
        let desk = try await working("build")
        _ = try await desk.apply(step("review"))
        let bare = TrackerFinding(title: "Счёт врёт", verdict: .defect, rule: nil, fate: .fix)
        let missing = await refusal(desk, review(1, findings: [bare], known: true))
        XCTAssertEqual(missing, .badReview("findings[0].severity", "is missing: critical, important or minor, as the judge rated it"))
        XCTAssertEqual(missing?.routeFailureCode, "tracker_bad_review")
        var below = TrackerFinding(title: "Серое", verdict: .notDefect, rule: nil, fate: .none)
        below.severity = .minor
        for known in [false, true] {
            let wrong = await refusal(desk, review(1, findings: [below], known: known))
            XCTAssertEqual(wrong, .badReview("findings[0].severity", "goes with defect only"))
        }
        var rated = bare
        rated.severity = .important
        rated.fromFix = true
        _ = try await desk.apply(review(1, findings: [rated], known: true))
        XCTAssertEqual(notes().last?.components(separatedBy: "\n").last, "- defect - fix important from-fix: Счёт врёт")
        XCTAssertEqual(results().map(\.findings), [[rated]])
        // A correction of a round that had severities asks them still: it
        // stands in for the round whole, and would wipe the one written
        // (codex review of task 322, finding 8).
        let wiped = await refusal(desk, review(1, findings: [bare], corrected: true, known: true))
        XCTAssertEqual(wiped, missing)
        XCTAssertEqual(results().map(\.findings), [[rated]])
    }

    // A clean round corrected with a defect asks its severity: the
    // exemption is for a round written before the field, with a defect
    // without one (codex review of task 322, round 2, finding 7).
    func testACleanRoundCorrectedWithADefectAsksItsSeverity() async throws {
        let desk = try await working("build")
        _ = try await desk.apply(step("review"))
        _ = try await desk.apply(review(1, findings: [], known: true))
        let bare = TrackerFinding(title: "Счёт врёт", verdict: .defect, rule: nil, fate: .fix)
        let missing = await refusal(desk, review(1, findings: [bare], corrected: true, known: true))
        XCTAssertEqual(
            missing, .badReview("findings[0].severity", "is missing: critical, important or minor, as the judge rated it"))
    }

    // A round written before the field is corrected without severities.
    func testARoundWrittenBeforeSeveritiesIsCorrectedWithout() async throws {
        let desk = try await working("build")
        _ = try await desk.apply(step("review"))
        let bare = TrackerFinding(title: "Счёт врёт", verdict: .defect, rule: nil, fate: .fix)
        _ = try await desk.apply(review(1, findings: [bare]))
        var moved = bare
        moved.fate = .task
        _ = try await desk.apply(review(1, findings: [moved], corrected: true, known: true))
        XCTAssertEqual(results().map(\.findings), [[moved]])
    }

    // Without the mark, a defect is written without a severity: the session
    // started before the field, or the helper did not name it.
    func testADefectGoesWithoutItsSeverityWhenTheFieldIsNotKnown() async throws {
        let desk = try await working("build")
        _ = try await desk.apply(step("review"))
        let bare = TrackerFinding(title: "Счёт врёт", verdict: .defect, rule: nil, fate: .fix)
        _ = try await desk.apply(review(1, findings: [bare]))
        XCTAssertEqual(results().map(\.findings), [[bare]])
    }

    // Another number is refused with the one taken and the last handed;
    // the same number again only with corrected, which stands in for it.
    func testARoundIsHandedOnceAndCorrected() async throws {
        let desk = try await working("build")
        _ = try await desk.apply(step("review"))
        let wrong = await refusal(desk, review(2))
        XCTAssertEqual(wrong, .noRound(1, accepts: 1, last: 0, corrected: false))
        XCTAssertEqual(wrong?.routeFailureCode, "tracker_no_round")
        XCTAssertTrue(wrong?.routeFailureMessage.contains("post_review takes round 1") == true)
        _ = try await desk.apply(review(1))
        let again = await refusal(desk, review(1))
        XCTAssertEqual(again, .noRound(1, accepts: 2, last: 1, corrected: false))
        XCTAssertTrue(again?.routeFailureMessage.contains("round 1 with corrected: true") == true)
        let before = read()
        let off = await refusal(desk, review(2, corrected: true))
        XCTAssertEqual(off, .noRound(1, accepts: nil, last: 1, corrected: true))
        XCTAssertEqual(read(), before)
        let finding = TrackerFinding(title: "Пропущено", verdict: .defect, rule: nil, fate: .offer)
        _ = try await desk.apply(review(1, findings: [finding], corrected: true))
        XCTAssertEqual(value("reviewed"), "review 1")
        XCTAssertTrue(notes().last?.hasPrefix("findings corrected of round 1 at stage review by a") == true)
        XCTAssertEqual(results().count, 1)
        XCTAssertEqual(results().last?.findings, [finding])
    }

    // A result is corrected after the task went on from review: the
    // owner's later answer changes a verdict (review of task 269, finding
    // 2). A new round there is still refused.
    func testAResultIsCorrectedAfterTheTaskWentOn() async throws {
        let desk = try await working("build")
        _ = try await desk.apply(step("review"))
        _ = try await desk.apply(review(1, findings: [TrackerFinding(title: "А", verdict: .defect, rule: nil, fate: .offer)]))
        _ = try await desk.apply(step("trial"))
        let finding = TrackerFinding(title: "А", verdict: .notDefect, rule: "Н3", fate: .none)
        _ = try await desk.apply(review(1, findings: [finding], bar: ["Н3"], corrected: true))
        XCTAssertEqual(value("stage"), "trial")
        XCTAssertEqual(value("reviewed"), "review 1")
        XCTAssertTrue(notes().last?.hasPrefix("findings corrected of round 1 at stage review by a") == true)
        XCTAssertEqual(results().map(\.findings), [[finding]])
        let wrong = await refusal(desk, review(2, corrected: true))
        XCTAssertEqual(wrong, .noRound(1, accepts: nil, last: 1, corrected: true))
        guard case .noRound? = await refusal(desk, review(2)) else { return XCTFail("a new round off review") }
    }

    // After the owner's Return, which counts the stage anew, the last
    // result is still corrected (review of task 269, round 2, finding 1).
    func testAResultIsCorrectedAfterTheOwnersReturn() async throws {
        let desk = try await working("build")
        _ = try await desk.apply(step("review"))
        _ = try await desk.apply(review(1, findings: [TrackerFinding(title: "А", verdict: .defect, rule: nil, fate: .offer)]))
        _ = try await desk.apply(step("trial"))
        _ = try await desk.apply(.returnToStage(number: 1, stage: "build", text: nil, workflow: workflow))
        _ = try await desk.apply(
            .agentStatus(number: 1, by: a, status: .working, slug: nil, expecting: nil, workflow: workflow))
        XCTAssertEqual(value("stage"), "build")
        let finding = TrackerFinding(title: "А", verdict: .notDefect, rule: "Н3", fate: .none)
        _ = try await desk.apply(review(1, findings: [finding], bar: ["Н3"], corrected: true))
        XCTAssertTrue(notes().last?.hasPrefix("findings corrected of round 1 at stage review by a") == true)
        XCTAssertEqual(results().map(\.findings), [[finding]])
    }

    // The owner took findings off the stage since: its last result is
    // still corrected (review of task 269, round 3, finding 1); a new round
    // there is no longer asked.
    func testAResultIsCorrectedAfterTheWorkflowDroppedFindings() async throws {
        let desk = try await working("build")
        _ = try await desk.apply(step("review"))
        _ = try await desk.apply(review(1, findings: [TrackerFinding(title: "А", verdict: .defect, rule: nil, fate: .offer)]))
        _ = try await desk.apply(step("trial"))
        let text = """
            # Task

            ## Build {id: build}
            Build it.

            ## Review {id: review, rounds: 2}
            Review it.

            ## Trial {id: trial, gate}
            Try it.

            ## Verify {id: verify}
            Check it.

            ## Acceptance {id: acceptance, gate}
            Hand it over.
            """
        guard case let .success(parsed) = TrackerWorkflow.parse(text) else { return XCTFail("the workflow") }
        let dropped = TrackerWorkflowChoice(workflow: parsed, origin: .project, files: [], standardIsNewer: false)
        func post(_ round: Int, _ findings: [TrackerFinding], corrected: Bool) -> TrackerChange {
            .agentReview(
                number: 1, by: a,
                review: TrackerReviewPost(
                    round: round, reviewer: "codex", model: "gpt-6.2-sol", effort: "xhigh", author: "claude-opus-5-5",
                    findings: findings, bar: ["Н3"], corrected: corrected),
                workflow: dropped)
        }
        let finding = TrackerFinding(title: "А", verdict: .notDefect, rule: "Н3", fate: .none)
        _ = try await desk.apply(post(1, [finding], corrected: true))
        XCTAssertEqual(results().map(\.findings), [[finding]])
        XCTAssertEqual(results().last?.stage, "review")
        guard case .noRound? = await refusal(desk, post(2, [], corrected: false)) else {
            return XCTFail("a new round where none is asked")
        }
    }

    // No round open: the next round's result is the step onto the stage the
    // session forgot, begun and closed at once (#169).
    func testAForgottenStepIsBegunAndClosed() async throws {
        let desk = try await working("review", ["rounds": "review 1", "reviewed": "review 1"])
        _ = try await desk.apply(review(2))
        XCTAssertEqual(value("rounds"), "review 2")
        XCTAssertEqual(value("reviewed"), "review 2")
        // The round, the marks of a result with no brief of the tracker's
        // for its reviewer (task 388) and its judge (task 389), the result.
        XCTAssertEqual(notes().suffix(4).first, "round 2 of stage review by a")
        XCTAssertEqual(results().map(\.round), [2])
        // Off the stage there is no forgotten step.
        let off = try await working("trial", ["rounds": "review 1", "reviewed": "review 1"])
        let refused = await refusal(off, review(2))
        XCTAssertEqual(refused, .noRound(1, accepts: nil, last: 0, corrected: false))
    }

    // A forgotten step past the limit stops the task as set_stage would,
    // nothing counted; after the owner's one more round it is handed again.
    func testAForgottenStepPastTheLimitWaitsForTheOwner() async throws {
        let desk = try await working("review", ["rounds": "review 2", "reviewed": "review 2"])
        let refused = await refusal(desk, review(3))
        XCTAssertEqual(refused, .stageLimit(1, "review", .rounds, counted: 2, allowed: 2))
        XCTAssertEqual(value("status"), "review")
        XCTAssertEqual(value("over"), "review rounds")
        XCTAssertEqual(value("rounds"), "review 2")
        XCTAssertEqual(value("reviewed"), "review 2")
        XCTAssertEqual(notes().last, "ready for review by a: stage review reached its limit of 2 rounds")
        XCTAssertTrue(results().isEmpty)
        _ = try await desk.apply(
            .stageLimit(number: 1, stage: "review", since: 1, action: .oneMore, workflow: workflow))
        _ = try await desk.apply(review(3))
        XCTAssertEqual(value("rounds"), "review 3")
        XCTAssertEqual(value("reviewed"), "review 3")
        XCTAssertEqual(results().map(\.round), [3])
    }

    // With a stop standing the owner's "continue" is read first: no word,
    // nothing written; with it the stage has one round more, as after «One
    // more round» (task 288), and the result is that round: the third of
    // two and one more.
    func testAForgottenStepAtAStopReadsTheOwnersWordFirst() async throws {
        let desk = try await taskDesk([
            "status": "review", "session": a.holder, "mode": "interactive", "workflow": "1",
            "stage": "review", "entered": "build, review", "wait": "1", "over": "review rounds",
            "rounds": "review 2", "reviewed": "review 2",
        ])
        _ = try await desk.apply(
            .agentStatus(
                number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: workflow,
                reason: "предел"))
        let before = read()
        let held = await refusal(desk, review(3))
        XCTAssertEqual(held?.routeFailureCode, "tracker_stage_limit")
        XCTAssertEqual(read(), before)
        _ = try await desk.apply(.comment(number: 1, text: "продолжай", images: []))
        _ = try await desk.apply(review(3))
        XCTAssertEqual(value("status"), "working")
        XCTAssertNil(value("over"))
        XCTAssertEqual(value("rounds"), "review 3")
        XCTAssertEqual(value("reviewed"), "review 3")
        XCTAssertEqual(value("extra"), "review 1 0")
        XCTAssertEqual(results().map(\.round), [3])
    }

    // A task that waits for the owner hands the result of its open round,
    // and keeps waiting.
    func testATaskWaitingForTheOwnerHandsItsResult() async throws {
        let desk = try await taskDesk([
            "status": "review", "session": a.holder, "mode": "interactive", "workflow": "1",
            "stage": "review", "entered": "build, review", "wait": "1", "over": "review stuck",
            "rounds": "review 1", "reviewed": "review 0",
        ])
        _ = try await desk.apply(review(1))
        XCTAssertEqual(value("status"), "review")
        XCTAssertEqual(value("over"), "review stuck")
        XCTAssertEqual(value("reviewed"), "review 1")
    }

    // A task on the stage when findings came: its round under way is open,
    // and its result is taken.
    func testATaskFromBeforeFindingsHandsItsRoundUnderWay() async throws {
        let desk = try await working("review", ["rounds": "review 2"])
        let wrong = await refusal(desk, review(1))
        XCTAssertEqual(wrong, .noRound(1, accepts: 2, last: 1, corrected: false))
        _ = try await desk.apply(review(2))
        XCTAssertEqual(value("reviewed"), "review 2")
    }

    // no_round only after a review: it undoes the open round, and with none
    // open says why in the feed.
    func testNoRoundOnlyAfterAReview() async throws {
        let desk = try await working("build")
        _ = try await desk.apply(step("review"))
        let first = await refusal(desk, noRound("мелочь"))
        XCTAssertEqual(first, .reviewFirst(1))
        XCTAssertEqual(first?.routeFailureCode, "tracker_review_first")
        _ = try await desk.apply(review(1))
        _ = try await desk.apply(step("build"))
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("rounds"), "review 2")
        _ = try await desk.apply(noRound("мелкая правка закрыта тестом"))
        XCTAssertEqual(value("rounds"), "review 1")
        XCTAssertEqual(value("reviewed"), "review 1")
        XCTAssertEqual(notes().last, "no round at stage review by a: мелкая правка закрыта тестом")
        _ = try await desk.apply(step("trial"))
        XCTAssertEqual(value("stage"), "trial")
    }

    // After the third round a small fix goes Build → Review → on without a
    // refusal: the step onto the spent stage begins none, no_round says why.
    func testASmallFixAfterTheLastRoundGoesOn() async throws {
        let desk = try await working("build", ["rounds": "review 2", "reviewed": "review 2"])
        _ = try await desk.apply(step("review"))
        _ = try await desk.apply(noRound("правка закрыта тестом"))
        XCTAssertEqual(value("rounds"), "review 2")
        _ = try await desk.apply(step("trial"))
        XCTAssertEqual(value("stage"), "trial")
    }

    // The whole way: enter, result, round, result, the limit, one more
    // round from the owner, its result, and on.
    func testTheWayThroughTheLimitAndOneMore() async throws {
        let desk = try await working("build")
        _ = try await desk.apply(step("review"))
        _ = try await desk.apply(review(1))
        _ = try await desk.apply(step("review"))
        _ = try await desk.apply(review(2))
        let stopped = await refusal(desk, step("review"))
        XCTAssertEqual(stopped, .stageLimit(1, "review", .rounds, counted: 2, allowed: 2))
        _ = try await desk.apply(
            .stageLimit(number: 1, stage: "review", since: 1, action: .oneMore, workflow: workflow))
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("rounds"), "review 3")
        let owed = await refusal(desk, step("trial"))
        XCTAssertEqual(owed, .reviewOwed(1, "review", round: 3))
        _ = try await desk.apply(review(3))
        _ = try await desk.apply(step("trial"))
        XCTAssertEqual(value("stage"), "trial")
        XCTAssertEqual(results().map(\.round), [1, 2, 3])
    }

    // Only the holder hands a result.
    func testOnlyTheHolderHandsAResult() async throws {
        let desk = try await taskDesk([
            "status": "open", "workflow": "1", "stage": "review", "entered": "build, review",
            "rounds": "review 1", "reviewed": "review 0",
        ])
        let free = await refusal(desk, review(1))
        XCTAssertEqual(free, .notHeld(1))
    }

    // MARK: A fix no round has checked (task 332)

    private func found(
        _ severity: TrackerFindingSeverity?, _ fate: TrackerFindingFate = .fix,
        verdict: TrackerFindingVerdict = .defect
    ) -> TrackerFinding {
        TrackerFinding(title: "Счёт врёт", verdict: verdict, rule: nil, fate: fate, severity: severity)
    }

    /// Task 1 on review with round [round] of its two handed, [findings]
    /// in it, in [mode].
    private func reviewed(
        _ round: Int, _ findings: [TrackerFinding], mode: String = "interactive"
    ) async throws -> TrackerDesk {
        let desk = try await taskDesk([
            "status": "working", "session": a.holder, "mode": mode, "workflow": "1",
            "stage": "review", "entered": "build, review",
            "rounds": "review \(round)", "reviewed": "review \(round - 1)",
        ])
        _ = try await desk.apply(review(round, findings: findings))
        return desk
    }

    /// The session calls the owner.
    private func call(_ reason: String = "круги кончились: ещё круг или смена подхода?") -> TrackerChange {
        .agentStatus(
            number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: workflow, reason: reason)
    }

    private func say(_ desk: TrackerDesk, _ words: String) async throws {
        _ = try await desk.apply(.comment(number: 1, text: words, images: []))
    }

    /// The step [key] is refused as a fix no round has checked, nothing
    /// written; its message.
    @discardableResult
    private func held(
        _ desk: TrackerDesk, _ key: String, file: StaticString = #filePath, line: UInt = #line
    ) async -> String {
        let before = read()
        let refused = await refusal(desk, step(key))
        XCTAssertEqual(refused?.routeFailureCode, "tracker_fix_unreviewed", file: file, line: line)
        XCTAssertEqual(read(), before, file: file, line: line)
        return refused?.routeFailureMessage ?? ""
    }

    // The last round handed has a critical or important defect fixed here:
    // the task does not leave review forward, on its own too, till a round
    // after it is clean of such defects; a minor one left in it is not one.
    func testAGraveFixHoldsTheStageTillARoundIsClean() async throws {
        for mode in ["interactive", "auto"] {
            for severity in [TrackerFindingSeverity.critical, .important] {
                let desk = try await reviewed(1, [found(.minor), found(severity)], mode: mode)
                let said = await held(desk, "trial")
                for words in ["Round 1 of stage review", "set_stage {task: 1, stage: \"review\"}", "post_review"] {
                    XCTAssertTrue(said.contains(words), "\(words) in \(said)")
                }
                XCTAssertFalse(said.contains("ревью"), said)
                XCTAssertFalse(said.contains("accept"), said)
                _ = try await desk.apply(step("review"))
                XCTAssertEqual(value("rounds"), "review 2")
                let owed = await refusal(desk, step("trial"))
                XCTAssertEqual(owed?.routeFailureCode, "tracker_review_owed")
                _ = try await desk.apply(review(2, findings: [found(.minor)]))
                _ = try await desk.apply(step("trial"))
                XCTAssertEqual(value("stage"), "trial")
            }
        }
    }

    // What needs no round: a minor fix, which its test closes, a grave
    // defect not fixed here, one that is none, and one of no known severity,
    // written before the field or by a session that has none.
    func testOnlyAGraveDefectFixedHereHoldsTheStage() async throws {
        for finding in [
            found(.minor), found(.important, .offer), found(.critical, .task), found(.important, .none),
            found(nil, verdict: .notDefect), found(nil),
        ] {
            let desk = try await reviewed(1, [finding])
            _ = try await desk.apply(step("trial"))
            XCTAssertEqual(value("stage"), "trial", "\(finding)")
        }
    }

    // The rounds are spent: the refusal sends the session to the owner with
    // the table of rounds and the options, names their word for one more
    // round, and says the word that lets the task go unchecked is theirs.
    func testTheSpentRoundsSendTheSessionToTheOwner() async throws {
        let desk = try await reviewed(2, [found(.important)])
        let said = await held(desk, "trial")
        for words in [
            "Round 2 of stage review", "table of the rounds", "set_task review with reason",
            "a round past the limit", "a change of approach", "«#1 продолжай»", "«#1 review принимаю»",
            "do not advise it",
        ] {
            XCTAssertTrue(said.contains(words), "\(words) in \(said)")
        }
    }

    // At the session's call with the rounds spent the owner's «продолжай»,
    // in words or with Continue, gives a round past the limit: the step onto
    // review begins it, and a clean one lets the task on.
    func testContinueAtACallGivesTheRoundAGraveFixNeeds() async throws {
        for pressed in [false, true] {
            let desk = try await reviewed(2, [found(.important)])
            _ = try await desk.apply(call())
            if pressed {
                _ = try await desk.apply(
                    .stageLimit(number: 1, stage: "review", since: 1, action: .oneMore, workflow: workflow))
                XCTAssertTrue(
                    notes().contains { $0.hasPrefix("stage review one more round by owner") }, "\(notes())")
            } else {
                try await say(desk, "#1 продолжай")
                // The word gives the round, not the way on.
                await held(desk, "trial")
            }
            _ = try await desk.apply(step("review"))
            XCTAssertEqual(value("status"), "working")
            XCTAssertNil(value("over"))
            XCTAssertEqual(value("rounds"), "review 3")
            XCTAssertEqual(value("extra"), "review 1 0")
            if !pressed {
                XCTAssertTrue(
                    notes().contains(
                        "stage review one more round by a on the owner's word (was 2 of 2 rounds): #1 продолжай"),
                    "\(notes())")
            }
            _ = try await desk.apply(review(3))
            _ = try await desk.apply(step("trial"))
            XCTAssertEqual(value("stage"), "trial")
        }
    }

    // The round their «продолжай» gave, handed with no step onto review.
    func testContinueAtACallTakesTheResultOfTheRoundItGives() async throws {
        let desk = try await reviewed(2, [found(.critical)])
        _ = try await desk.apply(call())
        try await say(desk, "продолжай")
        _ = try await desk.apply(review(3))
        XCTAssertEqual(value("rounds"), "review 3")
        XCTAssertEqual(value("reviewed"), "review 3")
        XCTAssertEqual(value("extra"), "review 1 0")
        _ = try await desk.apply(step("trial"))
        XCTAssertEqual(value("stage"), "trial")
    }

    // With a round left, «продолжай» at a call counts none past the limit.
    func testContinueAtACallWithARoundLeftAddsNone() async throws {
        let desk = try await reviewed(1, [found(.important)])
        _ = try await desk.apply(call("подход верен?"))
        try await say(desk, "продолжай")
        _ = try await desk.apply(step("review"))
        XCTAssertNil(value("extra"))
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("rounds"), "review 2")
        XCTAssertNil(value("extra"))
    }

    // The time ran out on the last round and its fix is unchecked: the
    // owner's go on gives the half an hour it names and no round, and the
    // next step onto review calls them with the table, for the round.
    func testContinueAtTheTimeGivesNoRound() async throws {
        for pressed in [false, true] {
            let desk = try await taskDesk([
                "status": "working", "session": a.holder, "mode": "interactive", "workflow": "1",
                "stage": "review", "entered": "build, review", "wait": "1", "over": "review time",
                "rounds": "review 2", "reviewed": "review 1",
            ])
            try await lay(desk, note: "stage review time limit 2 h reached")
            _ = try await desk.apply(review(2, findings: [found(.important)]))
            let said = await held(desk, "trial")
            XCTAssertTrue(said.contains("gives half an hour first"), said)
            if pressed {
                _ = try await desk.apply(
                    .stageLimit(number: 1, stage: "review", since: 1, action: .oneMore, workflow: workflow))
            } else {
                try await say(desk, "#1 продолжай")
            }
            let stopped = await refusal(desk, step("review"))
            XCTAssertEqual(stopped?.routeFailureCode, "tracker_stage_limit")
            XCTAssertTrue(stopped?.routeFailureMessage.contains("table of the rounds") == true, "\(String(describing: stopped))")
            XCTAssertEqual(value("over"), "review rounds")
            // The time is given: the owner's next word gives the round.
            let next = stopped?.routeFailureMessage ?? ""
            XCTAssertFalse(next.contains("half an hour first"), next)
            XCTAssertTrue(next.contains("gives one round past the limit"), next)
            XCTAssertEqual(value("rounds"), "review 2")
            XCTAssertNil(value("extra"))
            XCTAssertEqual(notes().filter { $0.contains(" half an hour more by ") }.count, 1, "\(notes())")
            // Not stuck: their next word gives the round.
            try await say(desk, "#1 продолжай")
            _ = try await desk.apply(step("review"))
            XCTAssertEqual(value("rounds"), "review 3")
        }
    }

    // At the time run out the refusals tell one thing: neither a round nor
    // the next stage is open before the owner's word.
    func testTheTimeRunOutDoesNotSendTheSessionForward() async throws {
        for handed in [1, 2] {
            let desk = try await taskDesk([
                "status": "working", "session": a.holder, "mode": "interactive", "workflow": "1",
                "stage": "review", "entered": "build, review", "wait": "1", "over": "review time",
                "rounds": "review \(handed)", "reviewed": "review \(handed - 1)",
            ])
            _ = try await desk.apply(review(handed, findings: [found(.important)]))
            let ahead = await held(desk, "trial")
            XCTAssertTrue(ahead.contains("gives half an hour"), ahead)
            let round = await refusal(desk, step("review"))?.routeFailureMessage ?? ""
            XCTAssertTrue(round.lowercased().contains("no round has checked the fixes"), round)
            XCTAssertFalse(round.contains("going on to the next is open"), round)
            // With no round left either, the table and the options, and the
            // half an hour their word gives first (the second review, 3).
            for words in ["table of the rounds", "a change of approach", "the one you advise", "half an hour first"] {
                XCTAssertEqual(round.contains(words), handed == 2, "\(words) in \(round)")
            }
        }
        // So does the step that meets the time run out, and its event.
        let timed = try choice(review: "id: review, rounds: 3, limit: 1h, findings")
        for (severity, waits) in [(TrackerFindingSeverity.important, true), (.minor, false)] {
            let desk = try await taskDesk([
                "status": "working", "session": a.holder, "mode": "interactive", "workflow": "1",
                "stage": "review", "entered": "build, review",
                "rounds": "review 1", "reviewed": "review 0", "worked": "review 3600",
            ])
            _ = try await desk.apply(review(1, findings: [found(severity)]))
            let stopped = await refusal(
                desk, .agentStage(number: 1, by: a, stage: "review", skip: nil, workflow: timed, expecting: nil))
            let said = stopped?.routeFailureMessage ?? ""
            XCTAssertEqual(value("over"), "review time", said)
            XCTAssertEqual(said.lowercased().contains("no round has checked the fixes"), waits, said)
            let told = await desk.lastEvents.first?.text ?? ""
            XCTAssertEqual(told.contains("Going on to the next stage is open"), !waits, told)
        }
    }

    // A refused round past the limit says what the step forward does: the
    // table, the options, and whose word is whose (the review's finding 6).
    func testTheRoundPastTheLimitIsRefusedWithTheOptions() async throws {
        let desk = try await reviewed(2, [found(.important)])
        let stop = await refusal(desk, step("review"))
        let again = await refusal(desk, step("review"))
        let forgotten = try await reviewed(2, [found(.important)])
        let post = await refusal(forgotten, review(3))
        for refused in [stop, again, post] {
            XCTAssertEqual(refused?.routeFailureCode, "tracker_stage_limit")
            let said = refused?.routeFailureMessage ?? ""
            for words in [
                "2 of its 2 rounds", "who was called", "table of the rounds", "a round past the limit",
                "a change of approach", "«#1 продолжай»", "«#1 review принимаю»", "do not advise it",
            ] {
                XCTAssertTrue(said.contains(words), "\(words) in \(said)")
            }
        }
        let minor = try await reviewed(2, [found(.minor)])
        let plain = await refusal(minor, step("review"))?.routeFailureMessage ?? ""
        XCTAssertFalse(plain.contains("table of the rounds"), plain)
    }

    // The owner lets the task go with the fix unchecked in the words that
    // accept the stage, at the session's call, at the limit of rounds or
    // with no stop at all; the feed keeps them, and the result asks nothing
    // more.
    func testTheOwnersWordLetsTheTaskGoUnchecked() async throws {
        for stop in ["stuck", "rounds", "none"] {
            let desk = try await reviewed(2, [found(.important)])
            switch stop {
            case "stuck": _ = try await desk.apply(call())
            case "rounds": _ = await refusal(desk, step("review"))
            default: break
            }
            XCTAssertEqual(value("over"), stop == "none" ? nil : "review \(stop)")
            try await say(desk, "Хватит кругов, #1 review принимаю")
            _ = try await desk.apply(step("trial"))
            XCTAssertEqual(value("stage"), "trial", stop)
            XCTAssertEqual(value("status"), "working", stop)
            XCTAssertNil(value("over"), stop)
            XCTAssertEqual(
                Array(notes().suffix(2)),
                ["stage review accepted by a on the owner's word: Хватит кругов, #1 review принимаю",
                 "stage trial by a"], stop)
            _ = try await desk.apply(step("build"))
            _ = try await desk.apply(step("review"))
            _ = try await desk.apply(noRound("правка закрыта тестом"))
            _ = try await desk.apply(step("trial"))
            XCTAssertEqual(value("stage"), "trial", stop)
        }
    }

    // Other words of the owner's let nothing go: a bare acceptance, an
    // answer to the session's question, and an acceptance taken back.
    func testOtherWordsDoNotLetTheTaskGoUnchecked() async throws {
        for words in [["принимаю"], ["да, хватит кругов"], ["#1 review принимаю", "нет, подожди"]] {
            let working = try await reviewed(2, [found(.important)])
            for said in words { try await say(working, said) }
            await held(working, "trial")

            let called = try await reviewed(2, [found(.important)])
            _ = try await called.apply(call())
            for said in words { try await say(called, said) }
            let refused = await refusal(called, step("trial"))
            XCTAssertEqual(refused?.routeFailureCode, "tracker_stage_limit", "\(words)")
        }
    }

    // Words said before the round's result accept nothing of it.
    func testTheWordBeforeTheResultDoesNotCount() async throws {
        let desk = try await working("review", ["rounds": "review 2", "reviewed": "review 1"])
        try await say(desk, "#1 review принимаю")
        _ = try await desk.apply(review(2, findings: [found(.important)]))
        await held(desk, "trial")
    }

    // Nor do those said at a stop before the result: the acceptance lets
    // nothing go, and «продолжай» goes on, giving no round for a defect the
    // owner had not heard of (the review's finding 1).
    func testTheWordAtAStopBeforeTheResultDoesNotCount() async throws {
        let accepted = try await working("review", ["rounds": "review 2", "reviewed": "review 1"])
        _ = try await accepted.apply(call("ещё ждём итог"))
        try await say(accepted, "#1 review принимаю")
        _ = try await accepted.apply(review(2, findings: [found(.important)]))
        let refused = await refusal(accepted, step("trial"))
        XCTAssertEqual(refused?.routeFailureCode, "tracker_stage_limit")
        XCTAssertFalse(notes().contains { $0.hasPrefix("stage review accepted by ") }, "\(notes())")
        try await say(accepted, "#1 review принимаю")
        _ = try await accepted.apply(step("trial"))
        XCTAssertEqual(value("stage"), "trial")

        let wentOn = try await working("review", ["rounds": "review 2", "reviewed": "review 1"])
        _ = try await wentOn.apply(call("ещё ждём итог"))
        try await say(wentOn, "#1 продолжай")
        _ = try await wentOn.apply(review(2, findings: [found(.important)]))
        _ = try await wentOn.apply(step("review"))
        XCTAssertNil(value("extra"))
        XCTAssertEqual(value("rounds"), "review 2")
        XCTAssertTrue(notes().contains { $0.hasPrefix("stage review goes on by ") }, "\(notes())")
        let stopped = await refusal(wentOn, step("review"))
        XCTAssertEqual(stopped?.routeFailureCode, "tracker_stage_limit")
    }

    // The way round through Build and no_round check nothing: the result is
    // still the last one.
    func testNoWayRoundSkipsTheRound() async throws {
        let spent = try await reviewed(2, [found(.important)])
        _ = try await spent.apply(step("build"))
        _ = try await spent.apply(step("review"))
        XCTAssertEqual(value("rounds"), "review 2")
        _ = try await spent.apply(noRound("правка закрыта тестом"))
        await held(spent, "trial")

        let open = try await reviewed(1, [found(.important)])
        _ = try await open.apply(step("review"))
        _ = try await open.apply(noRound("правка закрыта тестом"))
        XCTAssertEqual(value("rounds"), "review 1")
        await held(open, "trial")
    }

    // The owner's Return counts the rounds anew, and the fix unchecked
    // before it still waits for a round.
    func testTheOwnersReturnKeepsTheFixUnchecked() async throws {
        let desk = try await reviewed(2, [found(.important)])
        _ = try await desk.apply(call())
        _ = try await desk.apply(.returnToStage(number: 1, stage: "review", text: nil, workflow: workflow))
        _ = try await desk.apply(
            .agentStatus(number: 1, by: a, status: .working, slug: nil, expecting: nil, workflow: workflow))
        _ = try await desk.apply(noRound("без круга"))
        await held(desk, "trial")
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("rounds"), "review 1")
        _ = try await desk.apply(review(1))
        _ = try await desk.apply(step("trial"))
        XCTAssertEqual(value("stage"), "trial")
    }

    // A corrected result stands in for the last: a defect that was none
    // holds nothing, and one that turned grave holds.
    func testACorrectionDecidesWhetherTheStageHolds() async throws {
        let desk = try await reviewed(2, [found(.important)])
        _ = try await desk.apply(review(2, findings: [found(nil, .none, verdict: .notDefect)], corrected: true))
        _ = try await desk.apply(step("trial"))
        XCTAssertEqual(value("stage"), "trial")

        let raised = try await reviewed(2, [found(.minor)])
        _ = try await raised.apply(review(2, findings: [found(.critical)], corrected: true))
        await held(raised, "trial")
    }

    // Corrected after the task went on, a defect that turned grave sends it
    // back to review, from the gate it stands on too; a task that passed
    // review before this rule is not touched.
    func testACorrectionAfterReviewSendsTheTaskBack() async throws {
        let desk = try await reviewed(1, [found(.minor)])
        _ = try await desk.apply(step("trial"))
        _ = try await desk.apply(review(1, findings: [found(.important)], corrected: true))
        let handing = await refusal(
            desk, .agentStatus(number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: workflow))
        XCTAssertEqual(handing?.routeFailureCode, "tracker_fix_unreviewed")
        XCTAssertTrue(handing?.routeFailureMessage.contains("Go back to stage review") == true, "\(String(describing: handing))")
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("rounds"), "review 2")
        _ = try await desk.apply(review(2))
        _ = try await desk.apply(step("trial"))
        XCTAssertEqual(value("stage"), "trial")

        let before = try await reviewed(1, [found(.important)])
        try TrackerFormat.appending(
            TrackerEntry(at: TrackerFormat.entryTime(now, zone: zone), author: "note", text: "stage trial by a"),
            to: read().replacingOccurrences(of: "stage: review", with: "stage: trial"))
            .write(toFile: tracker + "/1-zadacha/task.md", atomically: false, encoding: .utf8)
        await before.rescan()
        XCTAssertEqual(notes().last, "stage trial by a")
        _ = try await before.apply(
            .agentStatus(number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: workflow))
        XCTAssertEqual(value("status"), "review")
    }

    /// A note of the desk laid into the feed by hand.
    private func lay(_ desk: TrackerDesk, note text: String, in source: String? = nil) async throws {
        try TrackerFormat.appending(
            TrackerEntry(at: TrackerFormat.entryTime(now, zone: zone), author: "note", text: text),
            to: source ?? read())
            .write(toFile: tracker + "/1-zadacha/task.md", atomically: false, encoding: .utf8)
        await desk.rescan()
    }

    /// Task 1 at [stage] after a round with [findings], the steps through
    /// the stages between made; on its own, so that no gate holds it.
    private func passed(to stage: String, _ findings: [TrackerFinding]) async throws -> TrackerDesk {
        let desk = try await reviewed(1, findings, mode: "auto")
        for key in ["trial", "verify", "acceptance"] {
            _ = try await desk.apply(step(key))
            if key == stage { break }
        }
        return desk
    }

    private func handOver() -> TrackerChange {
        .agentStatus(number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: workflow)
    }

    private func done() -> TrackerChange {
        .agentStatus(number: 1, by: a, status: .done, slug: nil, expecting: nil, workflow: workflow)
    }

    // A correction that turned a defect grave after review holds whatever
    // steps the session makes after it: only a round on review, or the
    // owner's word, lets the task on (the review's finding 3).
    func testAWayBackDoesNotLoseTheCorrection() async throws {
        let desk = try await passed(to: "acceptance", [found(.minor)])
        _ = try await desk.apply(review(1, findings: [found(.important)], corrected: true))
        let first = await refusal(desk, handOver())
        XCTAssertEqual(first?.routeFailureCode, "tracker_fix_unreviewed")
        _ = try await desk.apply(step("verify"))
        await held(desk, "acceptance")
        _ = try await desk.apply(step("trial"))
        await held(desk, "verify")
        _ = try await desk.apply(.returnToStage(number: 1, stage: "trial", text: nil, workflow: workflow))
        _ = try await desk.apply(
            .agentStatus(number: 1, by: a, status: .working, slug: nil, expecting: nil, workflow: workflow))
        await held(desk, "verify")
        _ = try await desk.apply(step("review"))
        _ = try await desk.apply(review(2))
        for key in ["trial", "verify", "acceptance"] { _ = try await desk.apply(step(key)) }
        _ = try await desk.apply(handOver())
        XCTAssertEqual(value("status"), "review")
    }

    // The steps after a fix the owner let go, or one that passed review
    // before this rule, are free, back and forth.
    func testALetGoFixDoesNotHoldTheLaterStages() async throws {
        let freed = try await reviewed(2, [found(.important)], mode: "auto")
        try await say(freed, "#1 review принимаю")
        for key in ["trial", "verify", "trial", "verify", "acceptance"] { _ = try await freed.apply(step(key)) }
        // Corrected, still grave: the owner is not asked of it again.
        _ = try await freed.apply(review(2, findings: [found(.critical)], corrected: true))
        _ = try await freed.apply(handOver())
        XCTAssertEqual(value("status"), "review")

        let old = try await reviewed(1, [found(.important)], mode: "auto")
        try await lay(
            old, note: "stage trial by a",
            in: read().replacingOccurrences(of: "stage: review", with: "stage: trial")
                .replacingOccurrences(of: "entered: build, review", with: "entered: build, review, trial"))
        for key in ["verify", "trial", "verify", "acceptance"] { _ = try await old.apply(step(key)) }
        _ = try await old.apply(handOver())
        XCTAssertEqual(value("status"), "review")
    }

    // The owner accepted a round with a minor defect; corrected to a grave
    // one, the result asks them, or a round, anew (the review's finding 2).
    func testAnAcceptanceDoesNotCoverALaterCorrection() async throws {
        let gated = try choice(review: "id: review, rounds: 2, findings, gate")
        func to(_ key: String, skip: String? = nil) -> TrackerChange {
            .agentStage(number: 1, by: a, stage: key, skip: skip, workflow: gated, expecting: nil)
        }
        let desk = try await reviewed(2, [found(.minor)])
        _ = try await desk.apply(
            .agentStatus(number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: gated))
        _ = try await desk.apply(.acceptStage(number: 1, stage: "review", since: 1, workflow: gated))
        _ = try await desk.apply(review(2, findings: [found(.critical)], corrected: true))
        let refused = await refusal(desk, to("acceptance"))
        XCTAssertEqual(refused?.routeFailureCode, "tracker_fix_unreviewed")
        // The acceptance heard since lets it go, pressed or said.
        _ = try await desk.apply(call())
        _ = try await desk.apply(.acceptStage(number: 1, stage: "review", since: 2, workflow: gated))
        _ = try await desk.apply(to("acceptance"))
        XCTAssertEqual(value("stage"), "acceptance")

        // At a limit of rounds the early word is not kept for later either.
        let stopped = try await reviewed(2, [found(.minor)])
        _ = await refusal(stopped, to("review"))
        XCTAssertEqual(value("over"), "review rounds")
        try await say(stopped, "#1 review принимаю")
        _ = try await stopped.apply(review(2, findings: [found(.critical)], corrected: true))
        for _ in 1...2 {
            let held = await refusal(stopped, to("acceptance"))
            XCTAssertEqual(held?.routeFailureCode, "tracker_stage_limit")
        }
        XCTAssertFalse(notes().contains { $0.hasPrefix("stage review accepted by ") }, "\(notes())")
    }

    // A stage the owner accepted is passed over again with a reason alone;
    // with a fix unchecked it is not, but on the owner's words that name it.
    func testReviewIsNotPassedOverWithTheFixUnchecked() async throws {
        let gated = try choice(review: "id: review, rounds: 2, findings, gate: entered, optional", build: "id: build, gate")
        func to(_ key: String, skip: String? = nil) -> TrackerChange {
            .agentStage(number: 1, by: a, stage: key, skip: skip, workflow: gated, expecting: nil)
        }
        let desk = try await reviewed(2, [found(.minor)])
        _ = try await desk.apply(
            .agentStatus(number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: gated))
        _ = try await desk.apply(.acceptStage(number: 1, stage: "review", since: 1, workflow: gated))
        _ = try await desk.apply(to("acceptance"))
        _ = try await desk.apply(review(2, findings: [found(.critical)], corrected: true))
        _ = try await desk.apply(to("build"))
        _ = try await desk.apply(
            .agentStatus(number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: gated))
        try await say(desk, "#1 build принимаю")
        let refused = await refusal(desk, to("acceptance", skip: "принято раньше"))
        XCTAssertEqual(refused?.routeFailureCode, "tracker_fix_unreviewed")
        try await say(desk, "#1 build принимаю, пропусти review")
        _ = try await desk.apply(to("acceptance", skip: "владелец велел"))
        XCTAssertEqual(value("stage"), "acceptance")
        // Their word let it go: the later stages do not ask of it again.
        _ = try await desk.apply(
            .agentStatus(number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: gated))
        XCTAssertEqual(value("status"), "review")
    }

    // The owner's leave to pass over review, pressed or said, given before
    // its result turned grave is of the minor one: it lets nothing go;
    // given since, it does (the second review, finding 1).
    func testALeaveToSkipBeforeTheCorrectionDoesNotCount() async throws {
        let gated = try choice(review: "id: review, rounds: 2, findings, optional", build: "id: build, gate")
        func to(_ key: String, skip: String? = nil) -> TrackerChange {
            .agentStage(number: 1, by: a, stage: key, skip: skip, workflow: gated, expecting: nil)
        }
        func handOver() -> TrackerChange {
            .agentStatus(number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: gated)
        }
        func post(_ severity: TrackerFindingSeverity, corrected: Bool = false) -> TrackerChange {
            .agentReview(
                number: 1, by: a,
                review: TrackerReviewPost(
                    round: 1, reviewer: "codex", model: "gpt-6.2-sol", findings: [found(severity)],
                    corrected: corrected, fieldsKnown: true),
                workflow: gated)
        }
        for (pressed, late) in [(true, false), (false, false), (true, true), (false, true)] {
            let desk = try await taskDesk([
                "status": "working", "session": a.holder, "mode": "interactive", "workflow": "1",
                "stage": "build", "entered": "build",
            ])
            _ = try await desk.apply(handOver())
            _ = try await desk.apply(.acceptStage(number: 1, stage: "build", since: doc().wait, workflow: gated))
            _ = try await desk.apply(to("review"))
            _ = try await desk.apply(post(.minor))
            _ = try await desk.apply(to("build"))
            _ = try await desk.apply(handOver())
            let leave: () async throws -> Void = {
                if pressed {
                    _ = try await desk.apply(
                        .acceptStage(number: 1, stage: "build", since: self.doc().wait, workflow: gated, skip: "review"))
                } else {
                    try await self.say(desk, "#1 build принимаю, пропусти review")
                }
            }
            if !late { try await leave() }
            _ = try await desk.apply(post(.important, corrected: true))
            if late { try await leave() }
            let refused = await refusal(desk, to("acceptance", skip: "владелец велел"))
            XCTAssertEqual(refused?.routeFailureCode, late ? nil : "tracker_fix_unreviewed", "\(pressed) \(late)")
            XCTAssertEqual(value("stage"), late ? "acceptance" : "build", "\(pressed) \(late)")
        }
    }

    // At a later gate the owner lets the fix go and accepts the gate in two
    // entries: the first is kept, the second is enough.
    func testTheWordForTheFixIsKeptAtALaterGate() async throws {
        let desk = try await reviewed(1, [found(.minor)])
        _ = try await desk.apply(step("trial"))
        _ = try await desk.apply(handOver())
        _ = try await desk.apply(review(1, findings: [found(.important)], corrected: true))
        try await say(desk, "#1 trial принимаю")
        await held(desk, "verify")
        try await say(desk, "#1 review принимаю")
        let gate = await refusal(desk, step("verify"))
        XCTAssertEqual(gate?.routeFailureCode, "tracker_no_accept")
        try await say(desk, "#1 trial принимаю")
        _ = try await desk.apply(step("verify"))
        XCTAssertEqual(value("stage"), "verify")
        XCTAssertEqual(notes().filter { $0.hasPrefix("stage review accepted by ") }.count, 1, "\(notes())")
    }

    // The owner's acceptance of the task is of the result they saw: one
    // corrected to a grave defect after it holds the close till a word
    // after the correction (the review's finding 4).
    func testTheCloseWaitsForAWordAfterTheCorrection() async throws {
        for pressed in [false, true] {
            let desk = try await passed(to: "acceptance", [found(.minor)])
            _ = try await desk.apply(handOver())
            let accept = TrackerChange.acceptStage(
                number: 1, stage: "acceptance", since: doc().wait, workflow: workflow)
            if pressed { _ = try await desk.apply(accept) } else { try await say(desk, "#1 задачу принимаю") }
            _ = try await desk.apply(review(1, findings: [found(.important)], corrected: true))
            let before = read()
            let refused = await refusal(desk, done())
            XCTAssertEqual(refused?.routeFailureCode, "tracker_fix_unreviewed")
            XCTAssertTrue(refused?.routeFailureMessage.contains("Go back to stage review") == true)
            XCTAssertEqual(read(), before)
            // Their word since the correction closes it, whichever came first.
            try await say(desk, "Так и оставим, #1 задачу принимаю")
            let closed = try await desk.apply(done())
            XCTAssertEqual(closed.archive?.row(1)?.status, .done, "\(pressed)")
        }
        // «Accept» pressed after it closes as well.
        let desk = try await passed(to: "acceptance", [found(.minor)])
        _ = try await desk.apply(handOver())
        _ = try await desk.apply(review(1, findings: [found(.important)], corrected: true))
        _ = try await desk.apply(
            .acceptStage(number: 1, stage: "acceptance", since: doc().wait, workflow: workflow))
        let closed = try await desk.apply(done())
        XCTAssertEqual(closed.archive?.row(1)?.status, .done)
    }

    // Closed as it is by the owner and taken back from the archive, the task
    // is not asked of the fix again; their own status holds nothing either.
    func testTheOwnersCloseLetsTheFixGo() async throws {
        let desk = try await passed(to: "acceptance", [found(.minor)])
        _ = try await desk.apply(review(1, findings: [found(.important)], corrected: true))
        _ = try await desk.apply(.setStatus(number: 1, status: .review))
        XCTAssertEqual(value("status"), "review")
        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        _ = try await desk.apply(.reopen(number: 1))
        _ = try await desk.apply(
            .agentStatus(number: 1, by: a, status: .working, slug: nil, expecting: nil, workflow: workflow))
        _ = try await desk.apply(handOver())
        XCTAssertEqual(value("status"), "review")

        // Closed with its epic, it was not asked about: taken back, it waits.
        let epics = try await passed(to: "acceptance", [found(.minor)])
        _ = try await epics.apply(review(1, findings: [found(.important)], corrected: true))
        try await lay(epics, note: "closed with epic 5")
        let refused = await refusal(epics, handOver())
        XCTAssertEqual(refused?.routeFailureCode, "tracker_fix_unreviewed")
    }

    /// The workflow with [tags] on its review.
    private func choice(review tags: String, build: String = "id: build") throws -> TrackerWorkflowChoice {
        let text = """
            # Task

            ## Build {\(build)}
            Build it.

            ## Review {\(tags)}
            Review it.

            ## Acceptance {id: acceptance, gate}
            Hand it over.
            """
        return TrackerWorkflowChoice(
            workflow: try TrackerWorkflow.parse(text).get(), origin: .project, files: [], standardIsNewer: false)
    }

    // A review that is a gate of the user's own workflow: the task is not
    // handed over there with the fix unchecked, the call is, and the
    // owner's acceptance there, pressed or said, lets it go.
    func testAReviewThatIsAGateHoldsTheHandingOver() async throws {
        let gated = try choice(review: "id: review, rounds: 2, findings, gate")
        func status(_ reason: String?) -> TrackerChange {
            .agentStatus(
                number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: gated, reason: reason)
        }
        for pressed in [false, true] {
            let desk = try await reviewed(2, [found(.important)])
            let before = read()
            let refused = await refusal(desk, status(nil))
            XCTAssertEqual(refused?.routeFailureCode, "tracker_fix_unreviewed")
            XCTAssertEqual(read(), before)
            _ = try await desk.apply(status("круги кончились"))
            if pressed {
                _ = try await desk.apply(.acceptStage(number: 1, stage: "review", since: 1, workflow: gated))
            } else {
                try await say(desk, "#1 review принимаю")
            }
            _ = try await desk.apply(
                .agentStage(number: 1, by: a, stage: "acceptance", skip: nil, workflow: gated, expecting: nil))
            XCTAssertEqual(value("stage"), "acceptance")
            XCTAssertEqual(notes().filter { $0.hasPrefix("stage review accepted by ") }.count, 1, "\(notes())")
        }
    }

    // A workflow that asks no results asks nothing of their findings.
    func testAReviewWithoutFindingsHoldsNothing() async throws {
        let plain = try choice(review: "id: review, rounds: 2")
        let desk = try await reviewed(2, [found(.critical)])
        _ = try await desk.apply(
            .agentStage(number: 1, by: a, stage: "acceptance", skip: nil, workflow: plain, expecting: nil))
        XCTAssertEqual(value("stage"), "acceptance")
    }
}
