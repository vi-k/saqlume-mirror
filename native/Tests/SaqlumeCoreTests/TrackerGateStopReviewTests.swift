// The cases the first review of task 231 found, from its reviewer's probes:
// an acceptance kept through a stop of the stage ahead, a gate seen twice, the
// two words in one line either way round, a skip kept with the acceptance.
import Foundation
import XCTest

@testable import SaqlumeCore

private final class GateReviewClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date

    init(_ date: Date) { self.date = date }

    var now: Date { lock.withLock { date } }
    func advance() { lock.withLock { date += 120 } }
}

final class TrackerGateStopReviewTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.saqlume/tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let start = ISO8601DateFormatter().date(from: "2026-11-19T10:40:00Z")!

    private let a = TrackerAgent(holder: "claude A", author: "session a")

    /// The standard cycle: requirements and design gates, the trial a gate
    /// on entry, review three rounds; review asks no result of its rounds,
    /// so that a step onto it past its limit stops there, as in
    /// `TrackerGateStopDeskTests` (task 269 gave the standard one findings).
    private var workflow: TrackerWorkflowChoice = {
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
        project = testTemporaryRoot + "/sr-" + String(UUID().uuidString.prefix(8).lowercased())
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
    private func taskDesk(_ keys: KeyValuePairs<String, String>, clock: GateReviewClock? = nil) async throws -> TrackerDesk {
        let start = self.start
        let desk = TrackerDesk(project: project, clock: { clock?.now ?? start }, zone: zone, isLive: { _ in true })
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

    private func handOver(reason: String? = nil, advice: TrackerStageAdvice? = nil) -> TrackerChange {
        .agentStatus(
            number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: workflow, reason: reason,
            advice: advice)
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

    /// Whether task 1 went on onto review in its fourth round, past the
    /// limit by the owner's "continue", nothing holding it.
    private func assertOnReview(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(value("stage"), "review", file: file, line: line)
        XCTAssertEqual(value("status"), "working", file: file, line: line)
        XCTAssertNil(value("over"), file: file, line: line)
    }


    private func setWorkflow(_ content: String) {
        guard case let .success(parsed) = TrackerWorkflow.parse(content) else {
            fatalError("the test workflow does not parse")
        }
        workflow = TrackerWorkflowChoice(workflow: parsed, origin: .project, files: [], standardIsNewer: false)
    }

    func testAcceptanceAfterButtonSurvivesNextTimeStop() async throws {
        for wordsBeforeButton in [false, true] {
            fresh()
            let desk = try await taskDesk([
                "status": "working", "session": a.holder, "mode": "interactive", "workflow": "1",
                "stage": "trial", "entered": "requirements, design, build, trial, review", "skipped": "plan",
                "rounds": "review 1", "worked": "review 14400",
            ])
            _ = try await desk.apply(handOver(reason: "Need the owner"))
            if wordsBeforeButton { try await say(desk, "#1 accept trial") }
            _ = try await desk.apply(answer(.oneMore, stage: "trial"))
            if !wordsBeforeButton { try await say(desk, "#1 accept trial") }
            let stopped = await refusal(desk, step("review"))
            XCTAssertEqual(stopped?.routeFailureCode, "tracker_stage_limit")
            XCTAssertEqual(value("accepted"), "trial", "wordsBeforeButton=\(wordsBeforeButton)")
            try await say(desk, "#1 continue")
            do {
                _ = try await desk.apply(step("review"))
            } catch {
                XCTFail("wordsBeforeButton=\(wordsBeforeButton): \(error)")
            }
            XCTAssertEqual(value("stage"), "review", "wordsBeforeButton=\(wordsBeforeButton)")
        }
    }


    func testAcceptanceSaidAfterTheTimeStopSurvivesContinueButton() async throws {
        let desk = try await taskDesk([
            "status": "working", "session": a.holder, "mode": "interactive", "workflow": "1",
            "stage": "trial", "entered": "requirements, design, build, trial, review", "skipped": "plan",
            "rounds": "review 1", "worked": "review 14400",
        ])
        _ = try await desk.apply(handOver())
        let stopped = await refusal(desk, step("review"))
        XCTAssertEqual(stopped?.routeFailureCode, "tracker_stage_limit")
        try await say(desk, "#1 accept trial")
        _ = try await desk.apply(answer(.anew, stage: "review"))
        let after = await refusal(desk, step("review"))
        XCTAssertNil(after)
    }

    func testReHandingOverDoesNotEraseAcceptedTrialWhileTheLimitStays() async throws {
        let desk = try await onTrialPastReview()
        _ = try await desk.apply(handOver())
        try await say(desk, "#1 accept trial")
        _ = await refusal(desk, step("review"))
        XCTAssertEqual(value("accepted"), "trial")
        _ = try await desk.apply(handOver())
        XCTAssertEqual(value("over"), "review rounds")
        XCTAssertEqual(value("accepted"), "trial")
        try await say(desk, "#1 continue")
        let after = await refusal(desk, step("review"))
        XCTAssertNil(after)
    }

    func testSingleEntryCountsContinueFirstToo() async throws {
        let desk = try await onTrialPastReview()
        _ = try await desk.apply(handOver())
        try await say(desk, "#1 accept trial")
        _ = await refusal(desk, step("review"))
        try await say(desk, "#1 continue, accept trial")
        let after = await refusal(desk, step("review"))
        XCTAssertNil(after)
    }

    func testAcceptanceButtonAfterContinueButton() async throws {
        let desk = try await working(on: "trial", entered: "requirements, design, build, trial")
        _ = try await desk.apply(handOver(reason: "Need the owner"))
        _ = try await desk.apply(answer(.oneMore, stage: "trial"))
        // The row names the wait the window's Accept stage names.
        let index = try await desk.apply(.stageClock(busy: [], workflow: workflow))
        let row = try XCTUnwrap(index.items.first { $0.number == 1 })
        XCTAssertEqual(row.resumedWait, doc().wait)
        XCTAssertNil(row.waitSince)
        let after = await refusal(desk, accept("trial"))
        XCTAssertNil(after)
        XCTAssertEqual(value("accepted"), "trial")
        // Accepted, the row has no open acceptance left.
        let accepted = try await desk.apply(.stageClock(busy: [], workflow: workflow))
        XCTAssertNil(accepted.items.first { $0.number == 1 }?.resumedWait)
    }

    func testOldAcceptanceCannotPassTheGateAfterASecondVisit() async throws {
        setWorkflow("""
            # Task

            ## Trial {id: trial, gate, limit: 1m}
            Trial.

            ## Review {id: review}
            Review.

            ## Acceptance {id: acceptance, gate}
            Accept.
            """)
        let clock = GateReviewClock(start)
        let desk = try await taskDesk([
            "status": "working", "session": a.holder, "mode": "interactive", "workflow": "1",
            "stage": "trial", "entered": "trial",
        ], clock: clock)
        _ = try await desk.apply(handOver())
        try await say(desk, "#1 accept trial")
        _ = try await desk.apply(step("review"))
        _ = try await desk.apply(step("trial"))
        let tick = TrackerChange.stageClock(busy: ["claude a"], workflow: workflow)
        _ = try await desk.apply(tick)
        clock.advance()
        _ = try await desk.apply(tick)
        clock.advance()
        _ = try await desk.apply(tick)
        XCTAssertEqual(value("over"), "trial time")
        _ = try await desk.apply(answer(.anew, stage: "trial"))
        let after = await refusal(desk, step("review"))
        XCTAssertEqual(after?.routeFailureCode, "tracker_gate")
        XCTAssertEqual(value("stage"), "trial")
    }


    func testTimeRefusalNamesOnlyContinueAfterTheTrialWasAccepted() async throws {
        let desk = try await taskDesk([
            "status": "working", "session": a.holder, "mode": "interactive", "workflow": "1",
            "stage": "trial", "entered": "requirements, design, build, trial, review", "skipped": "plan",
            "rounds": "review 1", "worked": "review 14400",
        ])
        _ = try await desk.apply(handOver())
        try await say(desk, "#1 accept trial")
        let stopped = await refusal(desk, step("review"))
        XCTAssertEqual(stopped, .stageLimit(1, "review", .time, counted: nil, allowed: nil, accepted: "trial"))
        let message = stopped?.routeFailureMessage ?? ""
        XCTAssertTrue(message.contains("accepted stage trial"), message)
        XCTAssertTrue(message.contains("continue"), message)
    }


    func testOptionalGateSkipSurvivesRoundAndTimeStops() async throws {
        setWorkflow("""
            # Task

            ## Trial {id: trial, gate}
            Trial.

            ## Design {id: design, gate, optional}
            Design.

            ## Review {id: review, rounds: 2, limit: 1h}
            Review.

            ## Acceptance {id: acceptance, gate}
            Accept.
            """)
        for (rounds, worked) in [("review 2", "review 0"), ("review 1", "review 3600")] {
            fresh()
            let desk = try await taskDesk([
                "status": "working", "session": a.holder, "mode": "interactive", "workflow": "1",
                "stage": "trial", "entered": "trial, design, review", "rounds": rounds, "worked": worked,
            ])
            _ = try await desk.apply(handOver())
            try await say(desk, "#1 accept trial, skip design")
            let skip = TrackerChange.agentStage(
                number: 1, by: a, stage: "review", skip: "The owner asked to skip design",
                workflow: workflow, expecting: nil)
            let stopped = await refusal(desk, skip)
            XCTAssertEqual(stopped?.routeFailureCode, "tracker_stage_limit", "\(rounds) \(worked)")
            XCTAssertEqual(value("accepted"), "trial", "\(rounds) \(worked)")
            try await say(desk, "#1 continue")
            let after = await refusal(desk, skip)
            XCTAssertNil(after, "\(rounds) \(worked)")
        }
    }

    // The second review of task 231: the clock of the gate itself keeps the
    // acceptance said there, and a handing over again keeps the answer
    // already said to the same stop.

    func testOwnGateTimeLimitKeepsExistingAcceptance() async throws {
        setWorkflow("""
            # Task

            ## Trial {id: trial, gate, limit: 1m}
            Trial.

            ## Review {id: review}
            Review.

            ## Acceptance {id: acceptance, gate}
            Accept.
            """)
        for byButton in [false, true] {
            fresh()
            let clock = GateReviewClock(start)
            let desk = try await taskDesk([
                "status": "working", "session": a.holder, "mode": "interactive", "workflow": "1",
                "stage": "trial", "entered": "trial",
            ], clock: clock)
            _ = try await desk.apply(handOver(reason: "Need the owner"))
            if byButton {
                _ = try await desk.apply(accept("trial"))
                XCTAssertEqual(value("accepted"), "trial")
            } else {
                _ = try await desk.apply(answer(.oneMore, stage: "trial"))
                try await say(desk, "#1 accept trial")
            }
            let tick = TrackerChange.stageClock(busy: ["claude a"], workflow: workflow)
            _ = try await desk.apply(tick)
            clock.advance()
            _ = try await desk.apply(tick)
            clock.advance()
            _ = try await desk.apply(tick)
            XCTAssertEqual(value("over"), "trial time")
            let afterTick = await refusal(desk, step("review"))
            XCTAssertNil(afterTick, "byButton=\(byButton), accepted=\(value("accepted") ?? "nil")")
            XCTAssertEqual(value("stage"), "review", "byButton=\(byButton)")
            if value("stage") == "trial" {
                try await say(desk, "#1 accept trial")
                _ = try await desk.apply(step("review"))
                XCTAssertEqual(value("stage"), "review")
            }
        }
    }

    func testRepeatedHandoverKeepsOwnerContinueForSameRoundsStop() async throws {
        let desk = try await onTrialPastReview()
        _ = try await desk.apply(handOver())
        try await say(desk, "#1 accept trial")
        let stopped = await refusal(desk, step("review"))
        XCTAssertEqual(stopped?.routeFailureCode, "tracker_stage_limit")
        XCTAssertEqual(value("accepted"), "trial")
        try await say(desk, "#1 continue")
        _ = try await desk.apply(handOver())
        XCTAssertEqual(value("accepted"), "trial")
        XCTAssertEqual(value("over"), "review rounds")
        let after = await refusal(desk, step("review"))
        XCTAssertNil(after, "The same rounds stop already has the owner's answer")
        XCTAssertEqual(value("stage"), "review")
        if value("stage") == "trial" {
            try await say(desk, "#1 continue")
            _ = try await desk.apply(step("review"))
            XCTAssertEqual(value("stage"), "review")
        }
    }

    func testRepeatedHandoverKeepsUnconsumedAcceptanceForSameTimeStop() async throws {
        let desk = try await taskDesk([
            "status": "working", "session": a.holder, "mode": "interactive", "workflow": "1",
            "stage": "trial", "entered": "requirements, design, build, trial, review", "skipped": "plan",
            "rounds": "review 1", "worked": "review 14400",
        ])
        _ = try await desk.apply(handOver())
        let stopped = await refusal(desk, step("review"))
        XCTAssertEqual(stopped?.routeFailureCode, "tracker_stage_limit")
        XCTAssertNil(value("accepted"))
        try await say(desk, "#1 accept trial")
        _ = try await desk.apply(handOver())
        XCTAssertEqual(value("over"), "review time")
        try await say(desk, "#1 continue")
        let after = await refusal(desk, step("review"))
        XCTAssertNil(after, "Both words were said on the same stop")
        XCTAssertEqual(value("stage"), "review")
        if value("stage") == "trial" {
            try await say(desk, "#1 accept trial, continue")
            _ = try await desk.apply(step("review"))
            XCTAssertEqual(value("stage"), "review")
        }
    }

    // The third review of task 231: the gate's own time out, a handing over
    // again keeps the acceptance said before it (finding 1), and a
    // "continue" said before that stop does not count the gate's time anew
    // (finding 2).

    private func onTimedTrial() async throws -> (TrackerDesk, GateReviewClock) {
        setWorkflow("""
            # Task

            ## Trial {id: trial, gate, limit: 1m}
            Trial.

            ## Review {id: review}
            Review.

            ## Acceptance {id: acceptance, gate}
            Accept.
            """)
        fresh()
        let clock = GateReviewClock(start)
        let desk = try await taskDesk([
            "status": "working", "session": a.holder, "mode": "interactive", "workflow": "1",
            "stage": "trial", "entered": "trial",
        ], clock: clock)
        return (desk, clock)
    }

    private func runOutTheTrial(_ desk: TrackerDesk, _ clock: GateReviewClock) async throws {
        let tick = TrackerChange.stageClock(busy: ["claude a"], workflow: workflow)
        _ = try await desk.apply(tick)
        clock.advance()
        _ = try await desk.apply(tick)
        clock.advance()
        _ = try await desk.apply(tick)
        XCTAssertEqual(value("over"), "trial time")
    }

    func testHandingOverAgainAfterTheGatesOwnTimeKeepsTheAcceptance() async throws {
        for byButton in [false, true] {
            let (desk, clock) = try await onTimedTrial()
            _ = try await desk.apply(handOver(reason: "Need the owner"))
            if byButton {
                _ = try await desk.apply(accept("trial"))
            } else {
                _ = try await desk.apply(answer(.oneMore, stage: "trial"))
                try await say(desk, "#1 accept trial")
            }
            try await runOutTheTrial(desk, clock)
            // The advice to accept what the owner's press accepted already
            // is none (codex review of task 267, round 3); their words wait
            // in the feed, and the window offers «Accept» on.
            _ = try await desk.apply(handOver(advice: TrackerStageAdvice(choice: .accept, reason: "as shown")))
            if byButton {
                XCTAssertEqual(value("accepted"), "trial")
                XCTAssertNil(value("advice"))
            }
            let after = await refusal(desk, step("review"))
            XCTAssertNil(after, "byButton=\(byButton)")
            XCTAssertEqual(value("stage"), "review", "byButton=\(byButton)")
        }
    }

    func testContinueBeforeTheGatesOwnTimeDoesNotCountItAnew() async throws {
        for continueFirst in [false, true] {
            let (desk, clock) = try await onTimedTrial()
            _ = try await desk.apply(handOver(reason: "Need the owner"))
            if continueFirst {
                try await say(desk, "#1 continue")
                _ = try await desk.apply(answer(.oneMore, stage: "trial"))
                try await say(desk, "#1 accept trial")
            } else {
                _ = try await desk.apply(answer(.oneMore, stage: "trial"))
                try await say(desk, "#1 accept trial, continue")
            }
            try await runOutTheTrial(desk, clock)
            _ = try await desk.apply(step("review"))
            XCTAssertEqual(value("stage"), "review", "continueFirst=\(continueFirst)")
            XCTAssertFalse(
                notes().contains { $0.contains("counted anew") }, "continueFirst=\(continueFirst): \(notes())")
            let back = await refusal(desk, step("trial"))
            XCTAssertNotNil(back, "continueFirst=\(continueFirst): the trial's time stays used up")
        }
    }
}
