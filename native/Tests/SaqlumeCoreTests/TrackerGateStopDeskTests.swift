import Foundation
import XCTest

@testable import SaqlumeCore

/// Task 231 on the desk: a gate's acceptance and a stop's "continue" are
/// two words, each said once, in any order (the requirements of task 231).
/// The acceptance closes what the stage itself holds, the session's call
/// on it too; "continue" is needed only for work past the limit of the
/// stage ahead. The cases follow tasks 86, 208, 41 and 253 step by step.
final class TrackerGateStopDeskTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.saqlume/tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let start = ISO8601DateFormatter().date(from: "2026-11-19T10:40:00Z")!

    private let a = TrackerAgent(holder: "claude A", author: "session a")

    /// The standard cycle: requirements and design gates, the trial a gate
    /// on entry, review three rounds; review asks no result of its rounds,
    /// so that a step onto it past its limit stops there. With `findings`,
    /// as the standard review has since task 269, the step goes on and
    /// begins no round (`testAnAcceptedTrialGoesOntoASpentReviewWithFindings`).
    private let workflow: TrackerWorkflowChoice = {
        let text = TrackerWorkflowStandard.copyText(.en)
            .replacingOccurrences(of: "rounds: 3, limit: 4h, findings}", with: "rounds: 3, limit: 4h}")
        guard case let .success(parsed) = TrackerWorkflow.parse(text),
            parsed.cycles[.task]?.stage("review")?.limits.findings == false
        else { fatalError("the workflow without findings does not parse") }
        return TrackerWorkflowChoice(workflow: parsed, origin: .project, files: [], standardIsNewer: false)
    }()

    override func setUp() {
        super.setUp()
        fresh()
    }

    /// A new empty project, the one before removed: a case laying the task
    /// anew in a loop starts from nothing.
    private func fresh() {
        if !project.isEmpty { try? fm.removeItem(atPath: project) }
        project = testTemporaryRoot + "/sg-" + String(UUID().uuidString.prefix(8).lowercased())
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
        let start = self.start
        let desk = TrackerDesk(project: project, clock: { start }, zone: zone, isLive: { _ in true })
        _ = try await desk.apply(.create)
        _ = try await desk.apply(.addTask(epic: nil, title: "Задача", body: nil, after: nil))
        let text = "---\n" + keys.map { "\($0.key): \($0.value)\n" }.joined() + "---\nBody.\n"
        try text.write(toFile: tracker + "/1-zadacha/task.md", atomically: false, encoding: .utf8)
        await desk.rescan()
        return desk
    }

    /// Task 1 back on the trial after review spent its three rounds, at
    /// work: the way tasks 86 and 208 stood.
    private func onTrialPastReview() async throws -> TrackerDesk {
        try await taskDesk([
            "status": "working", "session": a.holder, "mode": "interactive", "workflow": "1",
            "stage": "trial", "entered": "requirements, design, build, trial, review", "skipped": "plan",
            "rounds": "review 3",
        ])
    }

    /// Task 1 at work on gate [stage], review not begun: the way tasks 41
    /// (the trial) and 253 (the requirements) stood.
    private func working(on stage: String, entered: String) async throws -> TrackerDesk {
        try await taskDesk([
            "status": "working", "session": a.holder, "mode": "interactive", "workflow": "1",
            "stage": stage, "entered": entered,
        ])
    }

    private func step(_ key: String) -> TrackerChange {
        .agentStage(number: 1, by: a, stage: key, skip: nil, workflow: workflow, expecting: nil)
    }

    private func handOver(reason: String? = nil) -> TrackerChange {
        .agentStatus(
            number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: workflow, reason: reason)
    }

    private func say(_ desk: TrackerDesk, _ text: String) async throws {
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: text))
    }

    private func answer(_ action: TrackerLimitAction, stage: String) -> TrackerChange {
        .stageLimit(number: 1, stage: stage, since: doc().wait, action: action, workflow: workflow)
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

    /// An acceptance at the session's call, then a wait on another task: once
    /// the wait is lifted, by a session or a press, the stop stands and the
    /// old acceptance passes no gate; one said since does (the codex review
    /// of task 668's design, finding 2).
    func testAnAcceptanceFromBeforeAWaitPassesNoGate() async throws {
        for bySession in [true, false] {
            fresh()
            let desk = try await working(on: "trial", entered: "requirements, design, build, trial")
            _ = try await desk.apply(.addTask(epic: nil, title: "Другая", body: nil, after: nil))
            _ = try await desk.apply(handOver(reason: "нет стенда"))
            try await say(desk, "#1 accept trial")
            _ = try await desk.apply(.setWaits(number: 1, waits: [2]))
            _ = try await desk.apply(
                bySession
                    ? .agentPlan(number: 1, by: a, move: .lift, grounds: .itself(reason: "стенд есть"))
                    : .setStatus(number: 1, status: .open))
            _ = try await desk.apply(.agentStatus(number: 1, by: a, status: .working, slug: nil, expecting: nil))
            XCTAssertNotNil(value("over"), "\(bySession)")
            let old = await refusal(desk, step("review"))
            XCTAssertNotNil(old, "\(bySession)")
            XCTAssertEqual(value("stage"), "trial", "\(bySession)")
            try await say(desk, "#1 accept trial")
            _ = try await desk.apply(step("review"))
            assertOnReview()
        }
    }

    /// A task at the session's call on [stage], accepted by the owner's
    /// words, then set to wait on task 2, let go and taken again. With
    /// [deleting], the note that it was set to wait is deleted first.
    private func acceptedBeforeAWait(
        on stage: String, entered: String, words: String, deleting: Bool = false
    ) async throws -> TrackerDesk {
        fresh()
        let desk = try await working(on: stage, entered: entered)
        _ = try await desk.apply(.addTask(epic: nil, title: "Другая", body: nil, after: nil))
        _ = try await desk.apply(handOver(reason: "нет стенда"))
        try await say(desk, words)
        _ = try await desk.apply(.setWaits(number: 1, waits: [2]))
        if deleting {
            let note = try XCTUnwrap(doc().entries.lastIndex { $0.text.hasPrefix("waits on ") })
            _ = try await desk.apply(
                .deleteEntry(number: 1, entry: note, at: doc().entries[note].at, author: "note"))
            XCTAssertFalse(notes().contains { $0.hasPrefix("waits on ") })
        }
        _ = try await desk.apply(
            .agentPlan(number: 1, by: a, move: .lift, grounds: .itself(reason: "стенд есть")))
        _ = try await desk.apply(.agentStatus(number: 1, by: a, status: .working, slug: nil, expecting: nil))
        XCTAssertNotNil(value("over"))
        return desk
    }

    /// The owner's Continue after the wait brings the acceptance from before
    /// it back no more than the lifting does: the gate is handed over and
    /// accepted again (the codex review of task 668, finding 1).
    func testContinueBringsBackNoAcceptanceFromBeforeAWait() async throws {
        for deleting in [false, true] {
            let desk = try await acceptedBeforeAWait(
                on: "trial", entered: "requirements, design, build, trial", words: "#1 accept trial",
                deleting: deleting)
            _ = try await desk.apply(answer(.oneMore, stage: "trial"))
            XCTAssertEqual(value("status"), "working", "\(deleting)")
            let old = await refusal(desk, step("review"))
            XCTAssertNotNil(old, "\(deleting)")
            XCTAssertEqual(value("stage"), "trial", "\(deleting)")
            _ = try await desk.apply(handOver())
            try await say(desk, "#1 accept trial")
            _ = try await desk.apply(step("review"))
            assertOnReview()
        }
    }

    /// On its last stage the task closes on an acceptance said since the
    /// wait alone (the codex review of task 668, finding 2).
    func testAnAcceptanceFromBeforeAWaitClosesNoTask() async throws {
        let done = TrackerChange.agentStatus(
            number: 1, by: a, status: .done, slug: nil, expecting: nil, workflow: workflow)
        for deleting in [false, true] {
            let desk = try await acceptedBeforeAWait(
                on: "acceptance", entered: "requirements, design, build, trial, review, verify, acceptance",
                words: "#1 accept task", deleting: deleting)
            XCTAssertEqual(value("status"), "review", "\(deleting)")
            let old = await refusal(desk, done)
            XCTAssertNotNil(old, "\(deleting)")
            XCTAssertEqual(value("status"), "review", "\(deleting)")
            try await say(desk, "#1 accept task")
            let new = await refusal(desk, done)
            XCTAssertNil(new, "\(deleting)")
        }
    }

    /// The note of the wait deleted, the acceptance from before it still
    /// passes no gate, nor with an entry before it deleted too (the codex
    /// review of task 668, finding 3).
    func testADeletedNoteOfAWaitBringsBackNoAcceptance() async throws {
        let desk = try await acceptedBeforeAWait(
            on: "trial", entered: "requirements, design, build, trial", words: "#1 accept trial", deleting: true)
        let old = await refusal(desk, step("review"))
        XCTAssertNotNil(old)
        XCTAssertEqual(value("stage"), "trial")
        // The place moves with the feed: an entry from before the wait goes,
        // and one said since it counts still.
        try await say(desk, "#1 accept trial")
        let lifted = try XCTUnwrap(doc().entries.firstIndex { $0.text.hasPrefix("wait lifted by ") })
        let earlier = try XCTUnwrap(doc().entries[..<lifted].lastIndex { $0.author == "owner" })
        _ = try await desk.apply(
            .deleteEntry(number: 1, entry: earlier, at: doc().entries[earlier].at, author: "owner"))
        _ = try await desk.apply(step("review"))
        assertOnReview()
    }

    /// A wait set by an earlier build left its note alone: deleted, it is
    /// kept in the header first.
    func testANoteOfAWaitFromAnEarlierBuildIsKeptAsItGoes() async throws {
        let desk = try await acceptedBeforeAWait(
            on: "trial", entered: "requirements, design, build, trial", words: "#1 accept trial")
        var old = doc()
        old.header.removeAll { $0.key == "waited" }
        try TrackerFormat.replacingHeader(in: read(), with: old)
            .write(toFile: tracker + "/1-zadacha/task.md", atomically: true, encoding: .utf8)
        await desk.rescan()
        let note = try XCTUnwrap(old.entries.lastIndex { $0.text.hasPrefix("waits on ") })
        _ = try await desk.apply(.deleteEntry(number: 1, entry: note, at: old.entries[note].at, author: "note"))
        let refused = await refusal(desk, step("review"))
        XCTAssertNotNil(refused)
        XCTAssertEqual(value("stage"), "trial")
    }

    /// Whether task 1 went on onto review in its fourth round, past the
    /// limit by the owner's "continue", nothing holding it.
    private func assertOnReview(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(value("stage"), "review", file: file, line: line)
        XCTAssertEqual(value("status"), "working", file: file, line: line)
        XCTAssertNil(value("over"), file: file, line: line)
    }

    // MARK: The trial accepted, review spent (tasks 86 and 208)

    // Task 208: the trial accepted, the step stops at review's limit and
    // keeps the acceptance; "continue" alone then lets it onto review.
    func testTheTrialsAcceptanceOutlivesReviewsLimit() async throws {
        let desk = try await onTrialPastReview()
        _ = try await desk.apply(handOver())
        try await say(desk, "#1 trial принимаю")
        let stopped = await refusal(desk, step("review"))
        XCTAssertEqual(stopped, .stageLimit(1, "review", .rounds, counted: 3, allowed: 3, accepted: "trial"))
        XCTAssertEqual(value("over"), "review rounds")
        XCTAssertEqual(value("accepted"), "trial")
        XCTAssertEqual(
            notes().suffix(2),
            [
                "stage trial accepted by a on the owner's word: #1 trial принимаю",
                "ready for review by a: stage review reached its limit of 3 rounds",
            ])
        // The acceptance alone gives no round past the limit; the refusal
        // says only "continue" is missing.
        let held = await refusal(desk, step("review"))
        XCTAssertEqual(held, .stageLimit(1, "review", .rounds, counted: 3, allowed: 3, accepted: "trial"))
        XCTAssertTrue(held?.routeFailureMessage.contains("accepted stage trial already") == true, held?.routeFailureMessage ?? "")
        try await say(desk, "#1 продолжай")
        _ = try await desk.apply(step("review"))
        assertOnReview()
    }

    // Task 269: the standard review asks a result of each round; spent and
    // closed, the step onto it from the accepted trial goes on with no
    // round begun and no stop, and no "continue" is asked.
    func testAnAcceptedTrialGoesOntoASpentReviewWithFindings() async throws {
        let desk = try await onTrialPastReview()
        _ = try await desk.apply(handOver())
        try await say(desk, "#1 trial принимаю")
        _ = try await desk.apply(
            .agentStage(number: 1, by: a, stage: "review", skip: nil, workflow: .standard(.en), expecting: nil))
        assertOnReview()
        XCTAssertEqual(value("rounds"), "review 3")
        // A task from before findings: no round begun, none owed.
        XCTAssertNil(value("reviewed"))
    }

    // Task 86: "continue" before the stop counts for nothing (В1), the
    // acceptance then stops at the limit, and "continue" after it goes on:
    // the trial is not accepted a second time.
    func testAContinueBeforeTheStopIsNoAcceptance() async throws {
        let desk = try await onTrialPastReview()
        _ = try await desk.apply(handOver())
        try await say(desk, "#1 продолжай")
        let gate = await refusal(desk, step("review"))
        XCTAssertEqual(gate?.routeFailureCode, "tracker_no_accept")
        try await say(desk, "#1 trial принимаю")
        let stopped = await refusal(desk, step("review"))
        XCTAssertEqual(stopped?.routeFailureCode, "tracker_stage_limit")
        try await say(desk, "#1 продолжай")
        _ = try await desk.apply(step("review"))
        assertOnReview()
    }

    // Both words in one entry before the stop: only the acceptance counts
    // (В1), the limit stops the task and asks for "continue" by itself.
    func testBothWordsBeforeTheStopCountOnlyTheAcceptance() async throws {
        let desk = try await onTrialPastReview()
        _ = try await desk.apply(handOver())
        try await say(desk, "#1 trial принимаю, продолжай")
        let stopped = await refusal(desk, step("review"))
        XCTAssertEqual(stopped?.routeFailureCode, "tracker_stage_limit")
        XCTAssertEqual(value("accepted"), "trial")
        let held = await refusal(desk, step("review"))
        XCTAssertEqual(held?.routeFailureCode, "tracker_stage_limit")
        try await say(desk, "#1 продолжай")
        _ = try await desk.apply(step("review"))
        assertOnReview()
    }

    // The button after the stop keeps the acceptance said in words before
    // it: Continue › One more round lets the task onto review at once.
    func testContinueKeepsTheAcceptanceSaidBefore() async throws {
        for action in [TrackerLimitAction.oneMore, .anew] {
            fresh()
            let desk = try await onTrialPastReview()
            _ = try await desk.apply(handOver())
            try await say(desk, "#1 trial принимаю")
            _ = await refusal(desk, step("review"))
            _ = try await desk.apply(answer(action, stage: "review"))
            _ = try await desk.apply(step("review"))
            XCTAssertEqual(value("stage"), "review", "\(action)")
            XCTAssertNil(value("over"), "\(action)")
        }
    }

    // Task 292: the acceptance, then «continue» alone in an entry of its
    // own, before the stop: the continue takes the acceptance back no more,
    // the two entries go as the one line does (В1 of task 231): the limit
    // stops the task with the trial accepted, and «continue» after it goes on.
    func testAContinueAloneAfterTheAcceptanceTakesNothingBack() async throws {
        let desk = try await onTrialPastReview()
        _ = try await desk.apply(handOver())
        try await say(desk, "#1 trial принимаю")
        try await say(desk, "#1 продолжай")
        let stopped = await refusal(desk, step("review"))
        XCTAssertEqual(stopped, .stageLimit(1, "review", .rounds, counted: 3, allowed: 3, accepted: "trial"))
        XCTAssertEqual(value("accepted"), "trial")
        XCTAssertTrue(
            notes().contains("stage trial accepted by a on the owner's word: #1 trial принимаю"), "\(notes())")
        try await say(desk, "#1 продолжай")
        _ = try await desk.apply(step("review"))
        assertOnReview()
    }

    // Task 292: other words after the acceptance take it back, «continue»
    // among them as well; «continue» alone with no acceptance before it
    // opens nothing.
    func testOtherWordsAfterTheAcceptanceTakeItBack() async throws {
        for words in [["#1 trial принимаю", "#1 подожди"], ["#1 trial принимаю", "#1 подожди, продолжай"],
                      ["#1 подожди", "#1 продолжай"], ["#1 продолжай", "#1 продолжай"]] {
            fresh()
            let desk = try await onTrialPastReview()
            _ = try await desk.apply(handOver())
            for said in words { try await say(desk, said) }
            let refused = await refusal(desk, step("review"))
            XCTAssertEqual(refused?.routeFailureCode, "tracker_no_accept", "\(words)")
            XCTAssertNil(value("accepted"), "\(words)")
            // The refusal tells the session the rule as it is now.
            XCTAssertTrue(
                refused?.routeFailureMessage.contains("a later entry takes it back, but one of «continue» alone")
                    == true, refused?.routeFailureMessage ?? "")
        }
    }

    // Accept stage pressed before the step: the stop at review's limit
    // keeps it as it keeps the words, and Continue lets the task on.
    func testTheStopKeepsAnAcceptStagePress() async throws {
        let desk = try await onTrialPastReview()
        _ = try await desk.apply(handOver())
        _ = try await desk.apply(accept("trial"))
        let stopped = await refusal(desk, step("review"))
        XCTAssertEqual(stopped, .stageLimit(1, "review", .rounds, counted: 3, allowed: 3, accepted: "trial"))
        XCTAssertEqual(value("accepted"), "trial")
        _ = try await desk.apply(answer(.oneMore, stage: "review"))
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("stage"), "review")
    }

    // Review's time stays run out while the task is back on the trial: the
    // acceptance said then is kept for the owner's "continue", written with
    // its note, and Continue lets the task on without a second acceptance.
    func testAnAcceptanceAtAStopOfTheStageAheadIsKept() async throws {
        let desk = try await taskDesk([
            "status": "working", "session": a.holder, "mode": "interactive", "workflow": "1",
            "stage": "trial", "entered": "requirements, design, build, trial, review", "skipped": "plan",
            "rounds": "review 1", "worked": "review 14400", "over": "review time",
        ])
        _ = try await desk.apply(handOver())
        try await say(desk, "#1 trial принимаю")
        let held = await refusal(desk, step("review"))
        XCTAssertEqual(held, .stageLimit(1, "review", .time, counted: 1, allowed: 3, accepted: "trial"))
        XCTAssertEqual(value("accepted"), "trial")
        XCTAssertEqual(notes().last, "stage trial accepted by a on the owner's word: #1 trial принимаю")
        _ = try await desk.apply(answer(.anew, stage: "review"))
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("stage"), "review")
        XCTAssertNil(value("over"))
    }

    // A later other word takes the pair back: after the stop the owner's
    // last entries that accept or go on count, up to one that does neither.
    func testALaterWordTakesTheContinueBack() async throws {
        let desk = try await onTrialPastReview()
        _ = try await desk.apply(handOver())
        try await say(desk, "#1 trial принимаю")
        _ = await refusal(desk, step("review"))
        try await say(desk, "#1 продолжай")
        try await say(desk, "#1 подожди")
        let held = await refusal(desk, step("review"))
        XCTAssertEqual(held?.routeFailureCode, "tracker_stage_limit")
    }

    // MARK: The session's call at a gate (tasks 41 and 253)

    // Task 41: the trial handed over with a question, the owner accepts it:
    // the acceptance answers the call too, no "continue" needed.
    func testTheAcceptanceAnswersTheSessionsCallOnTheTrial() async throws {
        let desk = try await working(on: "trial", entered: "requirements, design, build, trial")
        _ = try await desk.apply(handOver(reason: "какой знак взять?"))
        XCTAssertEqual(value("over"), "trial stuck")
        // Before the owner's word the refusal names both phrases.
        let waits = await refusal(desk, step("review"))
        guard case let .stageLimit(_, "trial", .stuck, _, _, nil, phrase?, _) = waits else {
            return XCTFail("\(String(describing: waits))")
        }
        XCTAssertTrue(waits?.routeFailureMessage.contains("«\(phrase)»") == true, waits?.routeFailureMessage ?? "")
        try await say(desk, "#1 trial принимаю")
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("stage"), "review")
        XCTAssertNil(value("over"))
        XCTAssertEqual(value("status"), "working")
    }

    // Task 253: the requirements handed over with a question, accepted in
    // the right phrase: the step goes on to the next stage.
    func testTheAcceptanceAnswersTheSessionsCallOnTheRequirements() async throws {
        let desk = try await working(on: "requirements", entered: "requirements")
        _ = try await desk.apply(handOver(reason: "А или Б?"))
        try await say(desk, "#1 А, requirements принимаю")
        _ = try await desk.apply(step("design"))
        XCTAssertEqual(value("stage"), "design")
        XCTAssertNil(value("over"))
    }

    // After a call at a gate both words count in either order: the last of
    // them need not be the acceptance.
    func testAfterACallTheWordsCountInEitherOrder() async throws {
        for words in [["#1 продолжай", "#1 trial принимаю"], ["#1 trial принимаю", "#1 продолжай"],
                      ["#1 trial принимаю, продолжай"]] {
            fresh()
            let desk = try await working(on: "trial", entered: "requirements, design, build, trial")
            _ = try await desk.apply(handOver(reason: "какой знак взять?"))
            for said in words { try await say(desk, said) }
            _ = try await desk.apply(step("review"))
            XCTAssertEqual(value("stage"), "review", "\(words)")
            XCTAssertNil(value("over"), "\(words)")
        }
    }

    // Task 292, the case of task 291: after a call the owner accepts, then
    // says «continue» in an entry of its own; the session steps onto the
    // gate again, the continue answering the call, then forward: the
    // acceptance said before still counts.
    func testAfterACallTheContinueAnsweredKeepsTheAcceptance() async throws {
        let desk = try await working(on: "trial", entered: "requirements, design, build, trial")
        _ = try await desk.apply(handOver(reason: "какой знак взять?"))
        try await say(desk, "#1 trial принимаю")
        try await say(desk, "#1 продолжай")
        _ = try await desk.apply(step("trial"))
        XCTAssertEqual(value("status"), "working")
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("stage"), "review")
        XCTAssertNil(value("over"))
    }

    // Task 41 with the button (Б1): Continue lets the call go, the task at
    // work on the same gate; the owner's acceptance after it counts.
    func testAnAcceptanceAfterContinueOnTheSameGateCounts() async throws {
        let desk = try await working(on: "trial", entered: "requirements, design, build, trial")
        _ = try await desk.apply(handOver(reason: "какой знак взять?"))
        _ = try await desk.apply(answer(.oneMore, stage: "trial"))
        XCTAssertEqual(value("status"), "working")
        try await say(desk, "#1 trial принимаю")
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("stage"), "review")
    }

    // The same with the owner's word instead of the button (the comparison
    // of reviewers, N3): their «продолжай» answers the call, the session
    // steps onto the gate again and the note says it goes on on the owner's
    // word (task 288); the acceptance said after it counts.
    func testAnAcceptanceAfterAContinueWordOnTheSameGateCounts() async throws {
        let desk = try await working(on: "trial", entered: "requirements, design, build, trial")
        _ = try await desk.apply(handOver(reason: "какой знак взять?"))
        try await say(desk, "#1 продолжай")
        _ = try await desk.apply(step("trial"))
        XCTAssertEqual(value("status"), "working")
        XCTAssertNil(value("over"))
        XCTAssertTrue(notes().contains("stage trial goes on by a on the owner's word: #1 продолжай"), "\(notes())")
        try await say(desk, "#1 trial принимаю")
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("stage"), "review")
    }

    // A task file from before task 288 notes the word «counted anew»: the
    // acceptance said after it counts as well.
    func testAnAcceptanceAfterAnOldContinueNoteCounts() async throws {
        let desk = try await working(on: "trial", entered: "requirements, design, build, trial")
        _ = try await desk.apply(handOver(reason: "какой знак взять?"))
        try await say(desk, "#1 продолжай")
        _ = try await desk.apply(step("trial"))
        let file = tracker + "/1-zadacha/task.md"
        let text = try String(contentsOfFile: file, encoding: .utf8)
        let new = "stage trial goes on by a on the owner's word: #1 продолжай"
        XCTAssertTrue(text.contains(new), text)
        try text.replacingOccurrences(
            of: new, with: "stage trial counted anew by a on the owner's word: #1 продолжай"
        ).write(toFile: file, atomically: false, encoding: .utf8)
        await desk.rescan()
        try await say(desk, "#1 trial принимаю")
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("stage"), "review")
    }

    // The acceptance said before Continue counts as well (requirement 4):
    // the press takes nothing the owner said away.
    func testAnAcceptanceBeforeContinueOnTheSameGateCounts() async throws {
        let desk = try await working(on: "trial", entered: "requirements, design, build, trial")
        _ = try await desk.apply(handOver(reason: "какой знак взять?"))
        try await say(desk, "#1 trial принимаю")
        _ = try await desk.apply(answer(.oneMore, stage: "trial"))
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("stage"), "review")
    }

    // Review's time ran out before, the task went on and came back to the
    // trial: the step from the accepted trial stops for time and keeps the
    // acceptance, and Continue lets the task onto review.
    func testAStopForTimeKeepsTheAcceptance() async throws {
        let desk = try await taskDesk([
            "status": "working", "session": a.holder, "mode": "interactive", "workflow": "1",
            "stage": "trial", "entered": "requirements, design, build, trial, review", "skipped": "plan",
            "rounds": "review 1", "worked": "review 14400",
        ])
        _ = try await desk.apply(handOver())
        try await say(desk, "#1 trial принимаю")
        let stopped = await refusal(desk, step("review"))
        XCTAssertEqual(stopped, .stageLimit(1, "review", .time, counted: nil, allowed: nil, accepted: "trial"))
        XCTAssertEqual(value("over"), "review time")
        XCTAssertEqual(value("accepted"), "trial")
        XCTAssertEqual(
            notes().suffix(2),
            ["stage trial accepted by a on the owner's word: #1 trial принимаю", "stage review time limit 4h reached"])
        _ = try await desk.apply(answer(.anew, stage: "review"))
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("stage"), "review")
        XCTAssertNil(value("over"))
    }

    // The same stop of review answered in words (the review of task 291,
    // round 1, finding 2): «продолжай», the session's step onto the trial
    // notes half an hour more for review on the owner's word (task 288), and
    // the acceptance said after it counts, as after the button.
    func testAnAcceptanceAfterAContinueWordOnAStopAheadCounts() async throws {
        let desk = try await taskDesk([
            "status": "working", "session": a.holder, "mode": "interactive", "workflow": "1",
            "stage": "trial", "entered": "requirements, design, build, trial, review", "skipped": "plan",
            "rounds": "review 1", "worked": "review 14400",
        ])
        _ = try await desk.apply(handOver())
        let stopped = await refusal(desk, step("review"))
        XCTAssertEqual(value("over"), "review time", "\(String(describing: stopped))")
        try await say(desk, "#1 продолжай")
        _ = try await desk.apply(step("trial"))
        XCTAssertNil(value("over"))
        XCTAssertTrue(
            notes().contains { $0.hasPrefix("stage review half an hour more by a on the owner's word") }, "\(notes())")
        try await say(desk, "#1 trial принимаю")
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("stage"), "review")
    }

    // Gone over to working on its own after the word, the task passes the
    // trial as after the button (the review of task 291, round 2, finding
    // 1): the «продолжай» left last is no refusal of the gate.
    func testOnItsOwnAfterAContinueWordTheGatePasses() async throws {
        let desk = try await taskDesk([
            "status": "working", "session": a.holder, "mode": "interactive", "workflow": "1",
            "stage": "trial", "entered": "requirements, design, build, trial, review", "skipped": "plan",
            "rounds": "review 1", "worked": "review 14400",
        ])
        _ = try await desk.apply(handOver())
        _ = await refusal(desk, step("review"))
        XCTAssertEqual(value("over"), "review time")
        try await say(desk, "#1 продолжай")
        _ = try await desk.apply(step("trial"))
        _ = try await desk.apply(.setMode(number: 1, mode: .auto, workflow: workflow))
        XCTAssertEqual(value("mode"), "auto")
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("stage"), "review")
    }

    // Accept stage pressed on a call at a gate lets the task go on (А1),
    // before Continue or after it.
    func testAcceptStageAnswersTheCall() async throws {
        let desk = try await working(on: "trial", entered: "requirements, design, build, trial")
        _ = try await desk.apply(handOver(reason: "какой знак взять?"))
        _ = try await desk.apply(accept("trial"))
        XCTAssertNil(value("over"))
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("stage"), "review")
    }

    // A handing over again with no question ends the session's own call:
    // the gate waits as any gate does. A stop at a limit stays.
    func testAHandingOverWithoutAQuestionEndsTheCall() async throws {
        let desk = try await working(on: "trial", entered: "requirements, design, build, trial")
        _ = try await desk.apply(handOver(reason: "какой знак взять?"))
        _ = try await desk.apply(handOver())
        XCTAssertNil(value("over"))
        XCTAssertEqual(value("status"), "review")

        fresh()
        let spent = try await onTrialPastReview()
        _ = try await spent.apply(handOver())
        try await say(spent, "#1 trial принимаю")
        _ = await refusal(spent, step("review"))
        _ = try await spent.apply(handOver())
        XCTAssertEqual(value("over"), "review rounds")
    }
}
