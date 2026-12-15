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
        project = "/private/tmp/sl-" + String(UUID().uuidString.prefix(8).lowercased())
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
        XCTAssertEqual(notes().suffix(2).first, "round 2 of stage review by a")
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
}
