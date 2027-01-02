import Foundation
import XCTest

@testable import SaqlumeCore

/// A clock the case moves by hand.
private final class LimitTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ date: Date) { current = date }

    var now: Date { lock.withLock { current } }

    func advance(_ seconds: TimeInterval) { lock.withLock { current += seconds } }
}

/// Task 72 on the desk, on the disk: the rounds of a stage with limits,
/// the stop past them, the owner's answers and the session's own call.
/// The design is `docs/records/2026-12-07-stage-limits-design.md`.
final class TrackerStageLimitDeskTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.saqlume/tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let start = ISO8601DateFormatter().date(from: "2026-11-19T10:40:00Z")!

    private let a = TrackerAgent(holder: "claude A", author: "session a")
    private var clock = LimitTestClock(Date())

    private var workflow = TrackerStageLimitDeskTests.choice(verify: "{id: verify}")

    /// The cycle with Verify marked [verify].
    private static func choice(verify: String) -> TrackerWorkflowChoice {
        let text = """
            # Task

            ## Build {id: build}
            Build it.

            ## Review {id: review, rounds: 2, limit: 1h}
            Review it.

            ## Verify \(verify)
            Check it.

            ## Acceptance {id: acceptance, gate}
            Hand it over.

            ## Returned {on: returned}
            RETURNED-TEXT
            """
        guard case let .success(parsed) = TrackerWorkflow.parse(text) else {
            fatalError("the test workflow does not parse")
        }
        return TrackerWorkflowChoice(
            workflow: parsed, origin: .project, files: [], standardIsNewer: false)
    }

    override func setUp() {
        super.setUp()
        project = testTemporaryRoot + "/sl-" + String(UUID().uuidString.prefix(8).lowercased())
        try? fm.createDirectory(atPath: project, withIntermediateDirectories: true)
        clock = LimitTestClock(start)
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
    private func taskDesk(
        _ keys: KeyValuePairs<String, String>, tuned: SettingValues = .untouched
    ) async throws -> TrackerDesk {
        let clock = self.clock
        let desk = TrackerDesk(
            project: project, clock: { clock.now }, zone: zone, isLive: { _ in true }, tuned: { tuned })
        _ = try await desk.apply(.create)
        _ = try await desk.apply(.addTask(epic: nil, title: "Задача", body: nil, after: nil))
        let text = "---\n" + keys.map { "\($0.key): \($0.value)\n" }.joined() + "---\nBody.\n"
        try text.write(toFile: tracker + "/1-zadacha/task.md", atomically: false, encoding: .utf8)
        await desk.rescan()
        return desk
    }

    private func working(_ stage: String) async throws -> TrackerDesk {
        try await taskDesk([
            "status": "working", "session": a.holder, "mode": "interactive", "workflow": "1",
            "stage": stage, "entered": stage,
        ])
    }

    private func step(_ key: String) -> TrackerChange {
        .agentStage(number: 1, by: a, stage: key, skip: nil, workflow: workflow, expecting: nil)
    }

    private func say(_ desk: TrackerDesk, _ text: String) async throws {
        _ = try await desk.apply(.comment(number: 1, text: text, images: []))
    }

    /// The subject of the tracker's last commit: a stop written before its
    /// refusal is committed as the change's, not as an edit from outside.
    private func lastCommit() -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: TrackerHistory.git()!)
        process.arguments = ["--git-dir=\(history(tracker))/.git", "--work-tree=\(history(tracker))", "log", "-1", "--format=%s"]
        process.currentDirectoryURL = URL(fileURLWithPath: tracker)
        process.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        let output = Pipe()
        process.standardOutput = output
        try? process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func refusal(_ desk: TrackerDesk, _ change: TrackerChange) async -> TrackerRefusal? {
        do {
            _ = try await desk.apply(change)
            return nil
        } catch {
            return error as? TrackerRefusal
        }
    }

    // MARK: Rounds

    // Each step onto a stage with limits is a round, the step onto the stage
    // the task stands on too; one past the limit is refused, and the task
    // waits for the owner as handed over.
    func testARoundPastTheLimitStopsTheTask() async throws {
        let desk = try await working("build")
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("rounds"), "review 1")
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("rounds"), "review 2")
        let refused = await refusal(desk, step("review"))
        XCTAssertEqual(refused, .stageLimit(1, "review", .rounds, counted: 2, allowed: 2))
        XCTAssertEqual(value("status"), "review")
        XCTAssertEqual(value("over"), "review rounds")
        XCTAssertEqual(value("wait"), "1")
        XCTAssertEqual(value("stage"), "review")
        XCTAssertEqual(
            notes().suffix(3),
            [
                "stage review by a", "round 2 of stage review by a",
                "ready for review by a: stage review reached its limit of 2 rounds",
            ])
        XCTAssertEqual(refused?.routeFailureCode, "tracker_stage_limit")
        XCTAssertEqual(lastCommit(), "#1 on stage review by a session")
    }

    // A session's own way back and forth keeps the count: the return to the
    // stage is its next round.
    func testASessionsStepBackKeepsTheCount() async throws {
        let desk = try await working("build")
        _ = try await desk.apply(step("review"))
        _ = try await desk.apply(step("build"))
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("rounds"), "review 2")
        _ = try await desk.apply(step("build"))
        let refused = await refusal(desk, step("review"))
        XCTAssertEqual(refused, .stageLimit(1, "review", .rounds, counted: 2, allowed: 2))
        XCTAssertEqual(value("stage"), "build")
        XCTAssertEqual(value("over"), "review rounds")
    }

    // A stop holds every step, back too, with nothing written, until the
    // owner's last entry since it says "continue" by its form: the tracker
    // reads it itself (task 170).
    func testAStopHoldsTillTheOwnerSaysContinue() async throws {
        let desk = try await working("review")
        _ = try await desk.apply(step("review"))
        _ = await refusal(desk, step("review"))
        let stopped = read()
        let back = await refusal(desk, step("build"))
        XCTAssertEqual(back, .stageLimit(1, "review", .rounds, counted: 2, allowed: 2))
        XCTAssertEqual(read(), stopped)
        // Words that are not "continue" by their form hold: another word,
        // the word not last, a question. Another task's number in a comment
        // of the task's own feed is a reference (task 156): typed into the
        // console it holds, `testAContinueSaidToNoTaskLetsNoneGo`.
        for words in ["посмотрю позже", "продолжай, но сначала покажи", "продолжай?"] {
            try await say(desk, words)
            let held = await refusal(desk, step("review"))
            XCTAssertEqual(held?.routeFailureCode, "tracker_stage_limit", words)
        }
        // A later entry takes "continue" back.
        try await say(desk, "продолжай")
        try await say(desk, "хотя подожди")
        let takenBack = await refusal(desk, step("review"))
        XCTAssertEqual(takenBack?.routeFailureCode, "tracker_stage_limit")
        // The word gives one round more, as «Continue › One more round»
        // does, not a count from nothing (task 288): the third round.
        try await say(desk, "ладно, продолжай")
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("status"), "working")
        XCTAssertNil(value("over"))
        XCTAssertEqual(value("rounds"), "review 3")
        XCTAssertEqual(value("extra"), "review 1 1800")
        XCTAssertEqual(
            notes().suffix(3),
            [
                "review withdrawn by a",
                "stage review one more round by a on the owner's word (was 2 of 2 rounds, 0m of 1h): ладно, продолжай",
                "round 3 of stage review by a",
            ])
        // And only one: the round after it stops again.
        let next = await refusal(desk, step("review"))
        XCTAssertEqual(next, .stageLimit(1, "review", .rounds, counted: 3, allowed: 3))
    }

    // A task that stood on the stage before the limits is in its first
    // round there.
    func testATaskFromBeforeTheLimitsIsInItsFirstRound() async throws {
        let desk = try await working("review")
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("rounds"), "review 2")
    }

    // The clock writing the time of a task from before the limits leaves its
    // rounds uncounted: it is still in its first round (the codex review of
    // task 72, finding 5).
    func testTheClockWritingAnOldTasksTimeKeepsItsFirstRound() async throws {
        let desk = try await working("review")
        _ = try await desk.apply(tick())
        for _ in 0..<10 {
            clock.advance(60)
            _ = try await desk.apply(tick())
        }
        XCTAssertEqual(value("worked"), "review 600")
        XCTAssertNil(value("rounds"))
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("rounds"), "review 2")
    }

    // A stage without limits keeps the old way: the step onto the stage the
    // task stands on writes nothing.
    func testWithoutLimitsTheSameStageIsNothing() async throws {
        let desk = try await working("verify")
        let before = read()
        let moved = try await desk.apply(step("verify"))
        XCTAssertEqual(read(), before)
        _ = moved
    }

    // The owner's Return begins the counts anew from its stage on; the
    // return is the stage's first round.
    func testTheOwnersReturnResetsFromItsStageOn() async throws {
        let desk = try await taskDesk([
            "status": "review", "session": a.holder, "mode": "interactive", "workflow": "1",
            "stage": "review", "entered": "build, review", "wait": "1", "over": "review rounds",
            "rounds": "review 2", "worked": "review 600",
        ])
        _ = try await desk.apply(.returnToStage(number: 1, stage: "review", text: nil, workflow: workflow))
        XCTAssertEqual(value("rounds"), "review 1")
        XCTAssertNil(value("worked"))
        XCTAssertNil(value("over"))
        XCTAssertEqual(value("status"), "returned")
    }

    func testAReturnBeforeTheStageTakesItsCount() async throws {
        let desk = try await taskDesk([
            "status": "working", "session": a.holder, "mode": "interactive", "workflow": "1",
            "stage": "verify", "entered": "build, review, verify", "rounds": "review 2",
        ])
        _ = try await desk.apply(.returnToStage(number: 1, stage: "build", text: nil, workflow: workflow))
        XCTAssertNil(value("rounds"))
    }

    // MARK: Time

    private func tick(_ busy: Set<String> = ["claude a"]) -> TrackerChange {
        .stageClock(busy: busy, workflow: workflow)
    }

    private func reviewing(worked: Int) async throws -> TrackerDesk {
        try await worked > 0
            ? taskDesk([
                "status": "working", "session": a.holder, "mode": "interactive", "workflow": "1",
                "stage": "review", "entered": "build, review", "rounds": "review 1", "worked": "review \(worked)",
            ])
            : taskDesk([
                "status": "working", "session": a.holder, "mode": "interactive", "workflow": "1",
                "stage": "review", "entered": "build, review", "rounds": "review 1",
            ])
    }

    // The time runs while the holder is busy; once it reaches the limit the
    // task stops for time: still at work, a new wait, a note, and the holder
    // hears to finish what runs.
    func testTheTimeRunningOutStopsTheTaskAtWork() async throws {
        let desk = try await reviewing(worked: 3500)
        _ = try await desk.apply(tick())
        clock.advance(60)
        _ = try await desk.apply(tick())
        XCTAssertNil(value("over"))
        clock.advance(60)
        _ = try await desk.apply(tick())
        XCTAssertEqual(value("over"), "review time")
        XCTAssertEqual(value("status"), "working")
        XCTAssertEqual(value("wait"), "1")
        XCTAssertEqual(value("worked"), "review 3620")
        XCTAssertEqual(notes().last, "stage review time limit 1h reached")
        let events = await desk.lastEvents
        XCTAssertEqual(events.map(\.session), [a.holder])
        XCTAssertTrue(events.first?.text.contains("Finish what runs") == true)
    }

    // A holder not busy (waiting for the owner, idle, gone) spends no time.
    func testAnIdleHolderSpendsNoTime() async throws {
        let desk = try await reviewing(worked: 3500)
        let before = read()
        for _ in 0..<10 {
            _ = try await desk.apply(tick([]))
            clock.advance(60)
        }
        XCTAssertEqual(read(), before)
        _ = try await desk.apply(tick(["claude b"]))
        clock.advance(60)
        _ = try await desk.apply(tick(["claude b"]))
        XCTAssertEqual(read(), before)
    }

    // A review the app runs for the task keeps its holder at work, idle as
    // its session is: the reviewer's time is the stage's (task 390).
    func testAReviewTheAppRunsSpendsTheStagesTime() async throws {
        let desk = try await taskDesk([
            "status": "working", "session": a.holder, "mode": "interactive", "workflow": "1",
            "stage": "review", "entered": "build, review", "rounds": "review 1", "worked": "review 3500",
            "briefs": "1=review:",
            "review_run": "abc reviewer stage=review brief=1 agent=codex since=2026-11-19T15:40:00+05:00",
        ])
        _ = try await desk.apply(tick([]))
        clock.advance(60)
        _ = try await desk.apply(tick([]))
        XCTAssertNil(value("over"))
        clock.advance(60)
        _ = try await desk.apply(tick([]))
        XCTAssertEqual(value("over"), "review time")
    }

    // The counted time goes into the header every ten minutes; a gap longer
    // than a few ticks (the Mac asleep) counts nothing (the codex review of
    // task 72, round 2).
    func testTheCountGoesIntoTheHeaderEveryTenMinutes() async throws {
        let desk = try await reviewing(worked: 0)
        _ = try await desk.apply(tick())
        for _ in 0..<3 {
            clock.advance(180)
            _ = try await desk.apply(tick())
        }
        XCTAssertNil(value("worked"))
        clock.advance(4 * 3600)
        _ = try await desk.apply(tick())
        XCTAssertEqual(value("worked"), "review 540")
        XCTAssertNil(value("over"))
    }

    // A step off the stage writes the clock's seconds with it: a restart
    // after it loses none (the design's Д1-б, the codex review of task 72,
    // finding 4).
    func testAStepOffAStageWritesItsClocksTime() async throws {
        let desk = try await reviewing(worked: 100)
        _ = try await desk.apply(tick())
        for _ in 0..<2 {
            clock.advance(60)
            _ = try await desk.apply(tick())
        }
        XCTAssertEqual(value("worked"), "review 100")
        _ = try await desk.apply(step("verify"))
        XCTAssertEqual(value("worked"), "review 220")
    }

    // So does a handing over.
    func testAHandingOverWritesTheClocksTime() async throws {
        let desk = try await reviewing(worked: 100)
        _ = try await desk.apply(tick())
        for _ in 0..<2 {
            clock.advance(60)
            _ = try await desk.apply(tick())
        }
        _ = try await desk.apply(
            .agentStatus(
                number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: workflow,
                reason: "вопрос владельцу"))
        XCTAssertEqual(value("worked"), "review 220")
    }

    // The first stretch the clock counts began a tick before its first
    // count: the ten minutes go by it (the codex review of task 72,
    // finding 4).
    func testTheFirstStretchCountsTowardTheTenMinutes() async throws {
        let desk = try await reviewing(worked: 0)
        _ = try await desk.apply(tick([]))
        clock.advance(65)
        _ = try await desk.apply(tick())
        for _ in 0..<9 {
            clock.advance(60)
            _ = try await desk.apply(tick())
        }
        XCTAssertEqual(value("worked"), "review 605")
    }

    // A tick reads no file of a desk with nothing to count, and says a
    // write is due only when one is (the codex review of task 72,
    // finding 7).
    // The step back refused for another stage's time writes the seconds of
    // the stage the task stands on (the codex review of task 72, round 2).
    func testARefusedStepBackWritesTheClockOfTheStageItStandsOn() async throws {
        workflow = Self.choice(verify: "{id: verify, limit: 1h}")
        let desk = try await reviewing(worked: 3600)
        _ = await refusal(desk, step("review"))
        _ = try await desk.apply(step("verify"))
        _ = try await desk.apply(tick())
        for _ in 0..<2 {
            clock.advance(60)
            _ = try await desk.apply(tick())
        }
        _ = await refusal(desk, step("review"))
        XCTAssertEqual(value("over"), "review time")
        XCTAssertEqual(value("worked"), "review 3600, verify 120")
    }

    // The stage the task stands on runs out of time while another stage's
    // stop for time waits for the owner (the codex review of task 72,
    // round 2).
    func testAStageRunsOutWhileAnotherStageWaits() async throws {
        workflow = Self.choice(verify: "{id: verify, limit: 1h}")
        let desk = try await taskDesk([
            "status": "working", "session": a.holder, "mode": "interactive", "workflow": "1",
            "stage": "verify", "entered": "build, review, verify", "rounds": "review 1",
            "worked": "review 3600, verify 3550", "over": "review time", "wait": "1",
        ])
        _ = try await desk.apply(tick())
        clock.advance(60)
        _ = try await desk.apply(tick())
        XCTAssertEqual(value("over"), "verify time")
        XCTAssertEqual(value("wait"), "2")
        XCTAssertEqual(value("worked"), "review 3600, verify 3610")
    }

    // The owner's Stop writes the seconds counted since the time ran out.
    func testTheOwnersStopWritesTheClock() async throws {
        let desk = try await reviewing(worked: 3550)
        _ = try await desk.apply(tick())
        clock.advance(60)
        _ = try await desk.apply(tick())
        XCTAssertEqual(value("over"), "review time")
        clock.advance(60)
        _ = try await desk.apply(tick())
        XCTAssertEqual(value("worked"), "review 3610")
        _ = try await desk.apply(answer(.stop))
        XCTAssertEqual(value("worked"), "review 3670")
    }

    // A task from before the limits leaving the stage it stood on takes its
    // first round there with it: coming back is its second (the codex
    // review of task 72, round 2).
    func testAnOldTaskLeavingItsStageKeepsItsFirstRound() async throws {
        let desk = try await taskDesk([
            "status": "working", "session": a.holder, "mode": "interactive", "workflow": "1",
            "stage": "review", "entered": "build, review",
        ])
        _ = try await desk.apply(step("verify"))
        XCTAssertEqual(value("rounds"), "review 1")
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("rounds"), "review 2")
        _ = try await desk.apply(step("verify"))
        let refused = await refusal(desk, step("review"))
        XCTAssertEqual(refused, .stageLimit(1, "review", .rounds, counted: 2, allowed: 2))
    }

    // After the owner's answer the clock counts from it, not from the tick
    // before it (the codex review of task 72, round 2).
    func testTheClockCountsFromTheOwnersAnswer() async throws {
        let desk = try await stoppedForRounds()
        _ = try await desk.apply(tick())
        clock.advance(59)
        _ = try await desk.apply(answer(.oneMore))
        clock.advance(1)
        _ = try await desk.apply(tick())
        _ = try await desk.apply(step("verify"))
        XCTAssertEqual(value("worked"), "review 901")
    }

    // A gap longer than the longest tick is the Mac asleep: none of it
    // counts (the codex review of task 72, round 2).
    func testTheMacAsleepCountsNothing() async throws {
        let desk = try await reviewing(worked: 100)
        _ = try await desk.apply(tick())
        clock.advance(8 * 3600)
        _ = try await desk.apply(tick())
        clock.advance(60)
        _ = try await desk.apply(tick())
        _ = try await desk.apply(step("verify"))
        XCTAssertEqual(value("worked"), "review 160")
    }

    // The session's call after the time ran out waits for the owner as
    // their Stop does: let go and taken again, the task waits on (the codex
    // review of task 72, round 3).
    func testACallAfterTheTimeRanOutHoldsATakeAgain() async throws {
        let desk = try await reviewing(worked: 3600)
        _ = await refusal(desk, step("review"))
        _ = try await desk.apply(
            .agentStatus(
                number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: workflow,
                reason: "нужен ответ"))
        _ = try await desk.apply(
            .agentStatus(number: 1, by: a, status: .open, slug: nil, expecting: nil, workflow: workflow))
        _ = try await desk.apply(
            .agentStatus(number: 1, by: a, status: .working, slug: nil, expecting: nil, workflow: workflow))
        XCTAssertEqual(value("status"), "review")
        let held = await refusal(desk, step("verify"))
        XCTAssertEqual(held?.routeFailureCode, "tracker_stage_limit")
        XCTAssertEqual(value("stage"), "review")
    }

    // A take of a task already at work, and a round on the same stage, cut
    // nothing from the time counted (the codex review of task 72, round 3).
    func testATakeOrARoundAtWorkCutsNoTime() async throws {
        let desk = try await reviewing(worked: 100)
        _ = try await desk.apply(tick())
        clock.advance(59)
        _ = try await desk.apply(
            .agentStatus(number: 1, by: a, status: .working, slug: nil, expecting: nil, workflow: workflow))
        clock.advance(1)
        _ = try await desk.apply(tick())
        clock.advance(59)
        _ = try await desk.apply(step("review"))
        clock.advance(1)
        _ = try await desk.apply(tick())
        _ = try await desk.apply(step("verify"))
        XCTAssertEqual(value("worked"), "review 220")
    }

    // «Continue» the owner quoted is not theirs (task 646).
    func testAQuotedContinueLetsNothingGo() async throws {
        workflow = Self.choice(verify: "{id: verify, limit: 1h}")
        let desk = try await reviewing(worked: 3600)
        _ = await refusal(desk, step("review"))
        try await say(desk, "посмотрю\n\n> ладно, продолжай")
        let held = await refusal(desk, step("review"))
        XCTAssertEqual(held?.routeFailureCode, "tracker_stage_limit")
        try await say(desk, "> ждать?\n\nпродолжай")
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("status"), "working")
    }

    // The owner's word for another stage, refused for this one's time, is
    // taken all the same: written with the stop (the codex review of task
    // 72, round 3), going on from the session's call as Continue does.
    func testAWordForAnotherStageIsTakenWithTheStop() async throws {
        workflow = Self.choice(verify: "{id: verify, limit: 1h}")
        let desk = try await reviewing(worked: 3600)
        _ = await refusal(desk, step("review"))
        _ = try await desk.apply(step("verify"))
        _ = try await desk.apply(tick())
        clock.advance(60)
        _ = try await desk.apply(tick())
        _ = try await desk.apply(
            .agentStatus(
                number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: workflow,
                reason: "нужен ответ"))
        XCTAssertEqual(value("worked"), "review 3600, verify 60")
        _ = try await desk.apply(.comment(number: 1, text: "продолжай", images: []))
        let refused = await refusal(desk, step("review"))
        XCTAssertEqual(refused, .stageLimit(1, "review", .time, counted: nil, allowed: nil))
        // Verify's time stays counted, as after Continue (task 288).
        XCTAssertEqual(value("worked"), "review 3600, verify 60")
        XCTAssertEqual(value("over"), "review time")
        let last = notes().suffix(2)
        XCTAssertEqual(last.first, "stage verify goes on by a on the owner's word: продолжай")
        XCTAssertEqual(last.last, "stage review time limit 1h reached")
    }

    // The owner's "continue" in words, taken by the very step that leaves
    // the stage, makes an outcome written when the session called them a
    // middle one: the step asks the stage's last (codex review of task 322,
    // round 2, finding 5), as after their Continue pressed.
    func testAContinueInWordsAsksTheOutcomeOfTheStageItLeaves() async throws {
        let desk = try await taskDesk([
            "status": "working", "session": a.holder, "mode": "interactive", "workflow": "1",
            "stage": "review", "entered": "build, review", "rounds": "review 1", "reviewed": "review 1",
            "worked": "review 3600",
        ])
        _ = try await desk.apply(tick())
        clock.advance(60)
        _ = try await desk.apply(tick())
        XCTAssertEqual(value("over"), "review time")
        _ = try await desk.apply(
            .agentStatus(
                number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: workflow,
                reason: "нужен ответ", outcome: TrackerStageOutcome(text: "Половина.", asked: true)))
        try await say(desk, "продолжай")
        func verify(_ outcome: String?) -> TrackerChange {
            .agentStage(
                number: 1, by: a, stage: "verify", skip: nil, workflow: workflow, expecting: nil,
                outcome: TrackerStageOutcome(text: outcome, asked: true))
        }
        let refused = await refusal(desk, verify(nil))
        XCTAssertEqual(refused, .stageOutcome(1, "review", tooLong: false))
        _ = try await desk.apply(verify("Ревью закончено."))
        XCTAssertEqual(value("stage"), "verify")
    }

    func testATickWithNothingDueReadsNothing() async throws {
        let desk = try await reviewing(worked: 0)
        let scans = await desk.scans
        let idle = await desk.countStageClocks(busy: [], workflow: workflow)
        XCTAssertFalse(idle)
        clock.advance(60)
        let counting = await desk.countStageClocks(busy: ["claude a"], workflow: workflow)
        XCTAssertFalse(counting)
        clock.advance(600)
        let due = await desk.countStageClocks(busy: ["claude a"], workflow: workflow)
        XCTAssertTrue(due)
        let after = await desk.scans
        XCTAssertEqual(after, scans)
    }

    // Two processes under one id: the holder's process idles, the other
    // works. The holder's stage takes none of the other's time: busy goes
    // by the holder's process while it runs (task 179).
    func testAnotherProcessUnderTheHoldersIdTakesNoTimeOfItsStage() async throws {
        let holder = ProcessIdentity(pid: 10, startTime: 1, uid: 501)
        let other = ProcessIdentity(pid: 20, startTime: 2, uid: 501)
        let desk = try await taskDesk([
            "status": "working", "session": a.holder, "session_process": holder.written, "mode": "interactive",
            "workflow": "1", "stage": "review", "entered": "build, review", "rounds": "review 1",
        ])
        let processes = [holder: false, other: true]
        _ = await desk.countStageClocks(busy: ["claude a"], processes: processes, workflow: workflow)
        clock.advance(700)
        let due = await desk.countStageClocks(busy: ["claude a"], processes: processes, workflow: workflow)
        XCTAssertFalse(due)

        clock.advance(60)
        let busy = await desk.countStageClocks(
            busy: ["claude a"], processes: [holder: true, other: false], workflow: workflow)
        XCTAssertFalse(busy)
        clock.advance(600)
        let counted = await desk.countStageClocks(
            busy: [], processes: [holder: true, other: false], workflow: workflow)
        XCTAssertTrue(counted, "the holder's own process works: its time runs")
    }

    // Time out, a new round of the stage is refused with nothing written;
    // going on to the next stage is open and ends the stop.
    func testTimeOutHoldsANewRoundButNotTheNextStage() async throws {
        let desk = try await reviewing(worked: 3600)
        let refused = await refusal(desk, step("review"))
        XCTAssertEqual(refused, .stageLimit(1, "review", .time, counted: nil, allowed: nil))
        XCTAssertEqual(lastCommit(), "#1 on stage review by a session")
        let told = await desk.lastEvents
        XCTAssertEqual(told.map(\.session), [a.holder])
        XCTAssertEqual(value("over"), "review time")
        XCTAssertEqual(value("wait"), "1")
        XCTAssertEqual(notes().last, "stage review time limit 1h reached")
        let stopped = read()
        let again = await refusal(desk, step("review"))
        XCTAssertEqual(again, .stageLimit(1, "review", .time, counted: 1, allowed: 2))
        XCTAssertEqual(read(), stopped)
        _ = try await desk.apply(step("verify"))
        XCTAssertNil(value("over"))
        XCTAssertEqual(value("stage"), "verify")
        XCTAssertEqual(notes().suffix(2), ["stage review ended past its time", "stage verify by a"])
    }

    // Gone on past its time, the stage takes no round back without the
    // owner: the step back onto it stops the task for time again (the codex
    // review of task 72, finding 2).
    func testAStageWhoseTimeRanOutHoldsARoundComingBack() async throws {
        let desk = try await reviewing(worked: 3600)
        _ = await refusal(desk, step("review"))
        _ = try await desk.apply(step("verify"))
        let refused = await refusal(desk, step("review"))
        XCTAssertEqual(refused, .stageLimit(1, "review", .time, counted: nil, allowed: nil))
        XCTAssertEqual(value("stage"), "verify")
        XCTAssertEqual(value("rounds"), "review 1")
        XCTAssertEqual(value("over"), "review time")
        XCTAssertEqual(value("wait"), "2")
        XCTAssertEqual(notes().last, "stage review time limit 1h reached")
    }

    // The session's own call after its time ran out does not end it: let go
    // and taken again, the task begins no round of the stage (the model's
    // SpentHoldsARound).
    func testACallAfterTheTimeRanOutLetsNoRoundBegin() async throws {
        let desk = try await reviewing(worked: 3600)
        _ = await refusal(desk, step("review"))
        _ = try await desk.apply(
            .agentStatus(
                number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: workflow,
                reason: "вопрос владельцу"))
        XCTAssertEqual(value("over"), "review time")
        _ = try await desk.apply(
            .agentStatus(number: 1, by: a, status: .open, slug: nil, expecting: nil, workflow: workflow))
        _ = try await desk.apply(
            .agentStatus(number: 1, by: a, status: .working, slug: nil, expecting: nil, workflow: workflow))
        let refused = await refusal(desk, step("review"))
        XCTAssertEqual(refused, .stageLimit(1, "review", .time, counted: 1, allowed: 2))
        XCTAssertEqual(value("over"), "review time")
        XCTAssertEqual(value("rounds"), "review 1")
    }

    // A "continue" denied holds: the word alone is the last piece, not
    // «не продолжай» (the codex review of task 72, finding 3; task 170).
    func testAContinueDeniedHolds() async throws {
        let desk = try await working("review")
        _ = try await desk.apply(step("review"))
        _ = await refusal(desk, step("review"))
        XCTAssertEqual(value("over"), "review rounds")
        _ = try await desk.apply(.comment(number: 1, text: "пока не продолжай", images: []))
        let denied = await refusal(desk, step("review"))
        XCTAssertEqual(denied?.routeFailureCode, "tracker_stage_limit")
        _ = try await desk.apply(.comment(number: 1, text: "don't continue yet", images: []))
        let english = await refusal(desk, step("review"))
        XCTAssertEqual(english?.routeFailureCode, "tracker_stage_limit")
        XCTAssertEqual(value("over"), "review rounds")
        _ = try await desk.apply(.comment(number: 1, text: "всё, продолжай", images: []))
        _ = try await desk.apply(step("review"))
        XCTAssertNil(value("over"))
    }

    // The owner's Stop after their "continue" is their last word: the
    // "continue" before it lets nothing go (the codex review of task 72,
    // finding 3).
    func testAStopAfterContinueHolds() async throws {
        let desk = try await reviewing(worked: 3600)
        _ = await refusal(desk, step("review"))
        _ = try await desk.apply(.comment(number: 1, text: "продолжай", images: []))
        _ = try await desk.apply(answer(.stop))
        let held = await refusal(desk, step("review"))
        XCTAssertEqual(held?.routeFailureCode, "tracker_stage_limit")
        XCTAssertEqual(value("status"), "review")
        XCTAssertEqual(value("over"), "review time")
    }

    // The owner's Stop holds a task its holder lets go of and takes again:
    // the step on waits for their word (the codex review of task 72,
    // finding 6).
    func testTheOwnersStopHoldsALetGoAndATakeAgain() async throws {
        let desk = try await reviewing(worked: 3600)
        _ = await refusal(desk, step("review"))
        _ = try await desk.apply(answer(.stop))
        _ = try await desk.apply(
            .agentStatus(number: 1, by: a, status: .open, slug: nil, expecting: nil, workflow: workflow))
        _ = try await desk.apply(
            .agentStatus(number: 1, by: a, status: .working, slug: nil, expecting: nil, workflow: workflow))
        XCTAssertEqual(value("status"), "review")
        XCTAssertEqual(value("wait"), "1")
        let held = await refusal(desk, step("verify"))
        XCTAssertEqual(held?.routeFailureCode, "tracker_stage_limit")
        XCTAssertEqual(value("stage"), "review")
        XCTAssertEqual(value("over"), "review time")
    }

    // A header at work after the owner's Stop, as one taken again before
    // the take kept the wait wrote it: the Stop in the feed holds the step.
    func testTheOwnersStopHoldsAHeaderAtWork() async throws {
        let desk = try await reviewing(worked: 3600)
        _ = await refusal(desk, step("review"))
        _ = try await desk.apply(answer(.stop))
        let atWork = read().replacingOccurrences(of: "status: review", with: "status: working")
        try atWork.write(toFile: tracker + "/1-zadacha/task.md", atomically: false, encoding: .utf8)
        await desk.rescan()
        XCTAssertEqual(value("status"), "working")
        let held = await refusal(desk, step("verify"))
        XCTAssertEqual(held?.routeFailureCode, "tracker_stage_limit")
        XCTAssertEqual(value("stage"), "review")
    }

    // A task let go at a stop for rounds and taken again waits on: the
    // window calls nobody anew (the codex review of task 72, round 2).
    func testATaskTakenAgainAtAStopWaitsOn() async throws {
        let desk = try await stoppedForRounds()
        _ = try await desk.apply(
            .agentStatus(number: 1, by: a, status: .open, slug: nil, expecting: nil, workflow: workflow))
        _ = try await desk.apply(
            .agentStatus(number: 1, by: a, status: .working, slug: nil, expecting: nil, workflow: workflow))
        XCTAssertEqual(value("status"), "review")
        XCTAssertEqual(value("wait"), "1")
        XCTAssertEqual(value("over"), "review rounds")
    }

    // The session's call after the owner's Stop keeps it: let go and taken
    // again, the task still waits (the codex review of task 72, round 2).
    func testACallKeepsTheOwnersStop() async throws {
        let desk = try await reviewing(worked: 3600)
        _ = await refusal(desk, step("review"))
        _ = try await desk.apply(answer(.stop))
        _ = try await desk.apply(
            .agentStatus(
                number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: workflow,
                reason: "нужен ответ"))
        XCTAssertEqual(value("over"), "review time")
        _ = try await desk.apply(
            .agentStatus(number: 1, by: a, status: .open, slug: nil, expecting: nil, workflow: workflow))
        _ = try await desk.apply(
            .agentStatus(number: 1, by: a, status: .working, slug: nil, expecting: nil, workflow: workflow))
        let held = await refusal(desk, step("verify"))
        XCTAssertEqual(held?.routeFailureCode, "tracker_stage_limit")
        XCTAssertEqual(value("stage"), "review")
    }

    // The owner's word for the stop of another stage answers that stop, not
    // the time of the one whose time ran out: the step back onto it stops
    // for time (the codex review of task 72, round 2).
    func testAWordForAnotherStageLetsNoRoundOfASpentOne() async throws {
        let desk = try await reviewing(worked: 3600)
        _ = await refusal(desk, step("review"))
        _ = try await desk.apply(step("verify"))
        XCTAssertNil(value("over"))
        _ = try await desk.apply(
            .agentStatus(
                number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: workflow,
                reason: "нужен ответ"))
        XCTAssertEqual(value("over"), "verify stuck")
        _ = try await desk.apply(.comment(number: 1, text: "продолжай", images: []))
        let refused = await refusal(desk, step("review"))
        XCTAssertEqual(refused, .stageLimit(1, "review", .time, counted: nil, allowed: nil))
        XCTAssertEqual(value("stage"), "verify")
        // The word itself is taken: the call answered, verify, which has no
        // limits, uncounted, as after Continue (task 288).
        XCTAssertEqual(value("rounds"), "review 1")
        XCTAssertTrue(notes().contains("stage verify goes on by a on the owner's word: продолжай"), "\(notes())")
        XCTAssertEqual(value("over"), "review time")
    }

    // The owner's latest word on going on decides: «пока не продолжай» after
    // «продолжай» holds, and so does any later entry (the codex review of
    // task 72, round 2).
    func testTheLatestWordOnGoingOnDecides() async throws {
        let desk = try await working("review")
        _ = try await desk.apply(step("review"))
        _ = await refusal(desk, step("review"))
        XCTAssertEqual(value("over"), "review rounds")
        _ = try await desk.apply(.comment(number: 1, text: "продолжай", images: []))
        _ = try await desk.apply(.comment(number: 1, text: "пока не продолжай", images: []))
        let held = await refusal(desk, step("review"))
        XCTAssertEqual(held?.routeFailureCode, "tracker_stage_limit")
        XCTAssertEqual(value("over"), "review rounds")
        _ = try await desk.apply(.comment(number: 1, text: "проверь лог", images: []))
        let still = await refusal(desk, step("review"))
        XCTAssertEqual(still?.routeFailureCode, "tracker_stage_limit")
        _ = try await desk.apply(.comment(number: 1, text: "ладно, продолжай", images: []))
        _ = try await desk.apply(step("review"))
        XCTAssertNil(value("over"))
    }

    // Auto mode passes the gates a task waits at, not a stop at a stage's
    // limit on a gate (the codex review of task 72, finding 6).
    func testModeAutoPassesNoStop() async throws {
        let gated: TrackerWorkflowChoice = {
            let text = """
                # Task

                ## Build {id: build}
                Build it.

                ## Trial {id: trial, gate, rounds: 1}
                Try it.

                ## Acceptance {id: acceptance, gate}
                Hand it over.
                """
            guard case let .success(parsed) = TrackerWorkflow.parse(text) else {
                fatalError("the test workflow does not parse")
            }
            return TrackerWorkflowChoice(workflow: parsed, origin: .project, files: [], standardIsNewer: false)
        }()
        let desk = try await taskDesk([
            "status": "review", "session": a.holder, "mode": "interactive", "workflow": "1",
            "stage": "trial", "entered": "build, trial", "wait": "1", "over": "trial rounds",
            "rounds": "trial 1",
        ])
        _ = try await desk.apply(.setMode(number: 1, mode: .auto, workflow: gated))
        XCTAssertEqual(value("mode"), "auto")
        XCTAssertEqual(value("status"), "review")
        XCTAssertEqual(value("over"), "trial rounds")
        XCTAssertEqual(notes().last, "mode auto by owner")
    }

    // The owner's "continue" after the time ran out gives half an hour
    // more, as «Continue › 30 more minutes» does (task 288): the time and
    // the rounds stay counted.
    func testContinueAfterTheTimeGivesHalfAnHour() async throws {
        let desk = try await reviewing(worked: 3600)
        _ = await refusal(desk, step("review"))
        try await say(desk, "Продолжи!")
        _ = try await desk.apply(step("review"))
        XCTAssertNil(value("over"))
        XCTAssertEqual(value("worked"), "review 3600")
        XCTAssertEqual(value("extra"), "review 0 1800")
        XCTAssertEqual(value("rounds"), "review 2")
        XCTAssertEqual(value("status"), "working")
        XCTAssertTrue(
            notes().contains("stage review half an hour more by a on the owner's word (was 1 of 2 rounds, 1h of 1h): Продолжи!"),
            "\(notes())")
    }

    // Half an hour from the time worked, not from the limit passed long
    // ago (task 364): the session finished what ran, two hours and a half
    // past the stage's hour, and the owner's word lets the round begin.
    func testContinueGivesHalfAnHourFromTheTimeWorked() async throws {
        let desk = try await reviewing(worked: 12600)
        _ = await refusal(desk, step("review"))
        try await say(desk, "продолжай")
        _ = try await desk.apply(step("review"))
        XCTAssertNil(value("over"))
        XCTAssertEqual(value("status"), "working")
        XCTAssertEqual(value("rounds"), "review 2")
        XCTAssertEqual(value("worked"), "review 12600")
        XCTAssertEqual(value("extra"), "review 0 10800")
        XCTAssertTrue(
            notes().contains(
                "stage review half an hour more by a on the owner's word (was 1 of 2 rounds, 3h30m of 1h): продолжай"),
            "\(notes())")
    }

    // The button counts the same, the seconds the clock has not written yet
    // in (task 364): the half hour runs whole, then the time is out again.
    func testThirtyMoreMinutesCountFromTheTimeTheClockHolds() async throws {
        let desk = try await reviewing(worked: 12600)
        _ = await refusal(desk, step("review"))
        func tick(_ minutes: Int) async throws {
            for _ in 0..<minutes {
                clock.advance(60)
                _ = try await desk.apply(.stageClock(busy: [a.holder], workflow: workflow))
            }
        }
        _ = try await desk.apply(.stageClock(busy: [a.holder], workflow: workflow))
        try await tick(5)
        XCTAssertEqual(value("worked"), "review 12600")
        _ = try await desk.apply(answer(.oneMore))
        XCTAssertEqual(value("worked"), "review 12900")
        XCTAssertEqual(value("extra"), "review 0 11100")
        XCTAssertNil(value("over"))
        try await tick(29)
        XCTAssertNil(value("over"))
        try await tick(1)
        XCTAssertEqual(value("over"), "review time")
        XCTAssertEqual(notes().last, "stage review time limit 4h5m reached")
    }

    // The session's call on the stage's last round, answered by the word:
    // the session's step back onto the stage it stands on goes on with its
    // work and begins no round, as after Continue it works on with no step
    // (task 288; the review of its design, finding 3).
    func testContinueAtACallOnTheLastRoundBeginsNone() async throws {
        let desk = try await working("review")
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("rounds"), "review 2")
        _ = try await desk.apply(
            .agentStatus(
                number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: workflow,
                reason: "править без ревью?"))
        XCTAssertEqual(value("over"), "review stuck")
        try await say(desk, "продолжай")
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("status"), "working")
        XCTAssertNil(value("over"))
        XCTAssertEqual(value("rounds"), "review 2")
        XCTAssertNil(value("extra"))
        XCTAssertEqual(notes().last, "stage review goes on by a on the owner's word: продолжай")
        // The session's next step onto it is a round by the rules: past the
        // limit, a stop.
        let next = await refusal(desk, step("review"))
        XCTAssertEqual(next, .stageLimit(1, "review", .rounds, counted: 2, allowed: 2))
    }

    // MARK: The owner's answers

    private func answer(_ action: TrackerLimitAction, since: Int = 1, stage: String = "review") -> TrackerChange {
        .stageLimit(number: 1, stage: stage, since: since, action: action, workflow: workflow)
    }

    private func stoppedForRounds() async throws -> TrackerDesk {
        try await taskDesk([
            "status": "review", "session": a.holder, "mode": "interactive", "workflow": "1",
            "stage": "review", "entered": "build, review", "wait": "1", "over": "review rounds",
            "rounds": "review 2", "worked": "review 900",
        ])
    }

    // One more round: a round and half an hour past the limits, and the
    // session hears to go on; the next round is taken, the one after not.
    func testOneMoreRoundLetsOneRoundMore() async throws {
        let desk = try await stoppedForRounds()
        _ = try await desk.apply(answer(.oneMore))
        XCTAssertNil(value("over"))
        XCTAssertEqual(value("status"), "working")
        XCTAssertEqual(value("extra"), "review 1 1800")
        XCTAssertEqual(notes().last, "stage review one more round by owner")
        let told = await desk.lastEvents
        XCTAssertEqual(told.map(\.session), [a.holder])
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("rounds"), "review 3")
        let refused = await refusal(desk, step("review"))
        XCTAssertEqual(refused, .stageLimit(1, "review", .rounds, counted: 3, allowed: 3))
    }

    // Anew: the stage's count from nothing; the refused round is not begun.
    func testAnewCountsTheStageFromNothing() async throws {
        let desk = try await stoppedForRounds()
        _ = try await desk.apply(answer(.anew))
        XCTAssertNil(value("over"))
        XCTAssertEqual(value("rounds"), "review 0")
        XCTAssertNil(value("worked"))
        XCTAssertEqual(notes().last, "stage review limits anew by owner (was 2 of 2 rounds, 15m of 1h)")
    }

    // After "Anew" the stage has its rounds again, the first of them the
    // session's next step: the 0 written is no task from before the limits
    // (the codex review of task 72, finding 1).
    func testAnewAfterARefusedRoundGivesTheRoundsAgain() async throws {
        let desk = try await stoppedForRounds()
        _ = try await desk.apply(answer(.anew))
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("rounds"), "review 1")
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(value("rounds"), "review 2")
        let refused = await refusal(desk, step("review"))
        XCTAssertEqual(refused, .stageLimit(1, "review", .rounds, counted: 2, allowed: 2))
    }

    // Stop holds a task whose time ran out: it waits for the owner, and its
    // holder hears to stop; one more then gives it half an hour.
    func testStopHoldsATaskWhoseTimeRanOut() async throws {
        let desk = try await reviewing(worked: 3600)
        _ = await refusal(desk, step("review"))
        _ = try await desk.apply(answer(.stop))
        XCTAssertEqual(value("status"), "review")
        XCTAssertEqual(value("over"), "review time")
        XCTAssertEqual(notes().last, "stopped at the stage limit by owner")
        let held = await refusal(desk, step("verify"))
        XCTAssertEqual(held?.routeFailureCode, "tracker_stage_limit")
        _ = try await desk.apply(answer(.oneMore))
        XCTAssertEqual(value("extra"), "review 0 1800")
        XCTAssertEqual(value("status"), "working")
        XCTAssertEqual(notes().last, "stage review half an hour more by owner")
    }

    /// The owner's own time to add (`tracker.more_time`, task 562).
    func testOneMoreGivesTheTimeTheOwnerSet() async throws {
        let tuned = SettingValues(
            catalog: SettingCatalog(host: SettingHost(cores: 8, memoryBytes: 16 << 30)),
            changed: ["tracker.more_time": .integer(45)])
        let desk = try await taskDesk([
            "status": "review", "session": a.holder, "mode": "interactive", "workflow": "1",
            "stage": "review", "entered": "build, review", "wait": "1", "over": "review time",
            "rounds": "review 1", "worked": "review 3600",
        ], tuned: tuned)
        _ = try await desk.apply(answer(.oneMore))
        XCTAssertEqual(value("extra"), "review 0 2700")
        XCTAssertEqual(notes().last, "stage review 45 minutes more by owner")
    }

    // The codex review of task 170, finding 2: words typed into the
    // console of a session holding several tasks are said to none of them:
    // «продолжай» lets none go; «#1 продолжай» lets task 1.
    func testAContinueSaidToNoTaskLetsNoneGo() async throws {
        let desk = try await working("review")
        _ = try await desk.apply(step("review"))
        _ = await refusal(desk, step("review"))
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "продолжай", addressee: 0))
        let held = await refusal(desk, step("review"))
        XCTAssertEqual(held?.routeFailureCode, "tracker_stage_limit")
        // The word of another task, typed into the console, holds too.
        clock.advance(1)
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "#2 продолжай"))
        let other = await refusal(desk, step("review"))
        XCTAssertEqual(other?.routeFailureCode, "tracker_stage_limit")
        clock.advance(1)
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "#1 продолжай", addressee: 0))
        _ = try await desk.apply(step("review"))
        XCTAssertNil(value("over"))
    }

    // Task 156: a comment in the task's own feed is its own whole: «#2
    // продолжай» there lets the stopped task go, another task's number
    // being a reference.
    func testAContinueCommentedInTheTasksFeedLetsItGoWhateverItNames() async throws {
        let desk = try await working("review")
        _ = try await desk.apply(step("review"))
        _ = await refusal(desk, step("review"))
        try await say(desk, "#2 продолжай")
        _ = try await desk.apply(step("review"))
        XCTAssertNil(value("over"))
    }

    // The codex review of task 170, finding 3: the epic's lead holding its
    // stopped task hears «#2 продолжай» typed into its console, which goes
    // into the epic's feed.
    func testTheLeadsContinueInTheEpicReachesItsTask() async throws {
        let clock = self.clock
        let desk = TrackerDesk(project: project, clock: { clock.now }, zone: zone, isLive: { _ in true })
        _ = try await desk.apply(.create)
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        _ = try await desk.apply(.addTask(epic: 1, title: "a", body: nil, after: nil))
        try "---\ntitle: Эпик\nsession: \(a.holder)\nworkflow: 1\n---\nBody.\n".write(
            toFile: tracker + "/1-epik/epic.md", atomically: false, encoding: .utf8)
        let task = tracker + "/1-epik/2-a/task.md"
        try ("---\ntitle: a\nstatus: working\nsession: \(a.holder)\nmode: interactive\nworkflow: 1\n"
            + "stage: review\nentered: review\n---\nBody.\n").write(toFile: task, atomically: false, encoding: .utf8)
        await desk.rescan()
        let two = { (key: String) in
            TrackerChange.agentStage(number: 2, by: self.a, stage: key, skip: nil, workflow: self.workflow)
        }
        _ = try await desk.apply(two("review"))
        _ = await refusal(desk, two("review"))
        func over() -> String? {
            let text = (try? String(contentsOfFile: task, encoding: .utf8)) ?? ""
            return TrackerFormat.parse(text).header.first { $0.key == "over" }?.value
        }
        XCTAssertEqual(over(), "review rounds")
        // «#2 стоп» in the epic in the second of the stop outweighs a
        // «продолжай» of that second in the task's feed (the codex review,
        // round 2).
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "#2 стоп"))
        _ = try await desk.apply(.ownerSaid(number: 2, holder: a.holder, text: "продолжай"))
        let held = await refusal(desk, two("review"))
        XCTAssertEqual(held?.routeFailureCode, "tracker_stage_limit")
        clock.advance(1)
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "#2 продолжай"))
        _ = try await desk.apply(two("review"))
        XCTAssertNil(over())
    }

    // The owner's Stop after their "continue" takes it back: the word was
    // said before it.
    func testStopTakesTheContinueBack() async throws {
        let desk = try await reviewing(worked: 3600)
        _ = await refusal(desk, step("review"))
        try await say(desk, "продолжай")
        _ = try await desk.apply(answer(.stop))
        let held = await refusal(desk, step("verify"))
        XCTAssertEqual(held?.routeFailureCode, "tracker_stage_limit")
        try await say(desk, "prodolzhay")
        _ = try await desk.apply(step("review"))
        XCTAssertNil(value("over"))
        let more = try XCTUnwrap(notes().suffix(2).first)
        XCTAssertTrue(more.hasPrefix("stage review half an hour more by a on the owner's word"), more)
        XCTAssertTrue(more.hasSuffix(": prodolzhay"), more)
    }

    // The refusal names the words that go on, for the session to tell the
    // owner the one of their language.
    func testTheStopsRefusalNamesTheWords() {
        let message = TrackerRefusal.stageLimit(1, "review", .rounds, counted: 2, allowed: 2).routeFailureMessage
        for word in ["«продолжай»", "«продолжи»", "«continue»"] {
            XCTAssertTrue(message.contains(word), message)
        }
    }

    // A press on what the window no longer shows is stale, with nothing
    // written: another wait, another stage, stop of a round.
    func testAStalePressIsRefused() async throws {
        let desk = try await stoppedForRounds()
        let before = read()
        for change in [answer(.oneMore, since: 2), answer(.anew, stage: "build"), answer(.stop)] {
            let refused = await refusal(desk, change)
            XCTAssertEqual(refused, .stageStale(1), "\(change)")
        }
        XCTAssertEqual(read(), before)
    }

    // A session's own call goes on with its count as it is.
    func testOneMoreAfterACallGoesOn() async throws {
        let desk = try await taskDesk([
            "status": "review", "session": a.holder, "mode": "interactive", "workflow": "1",
            "stage": "review", "entered": "build, review", "wait": "1", "over": "review stuck",
            "rounds": "review 1",
        ])
        _ = try await desk.apply(answer(.oneMore))
        XCTAssertNil(value("over"))
        XCTAssertNil(value("extra"))
        XCTAssertEqual(value("rounds"), "review 1")
        XCTAssertEqual(notes().last, "stage review goes on by owner")
    }

    // MARK: What the list and the sessions see

    // The task's row carries its counts on the stage it stopped at, the
    // stage's marks carry the limits and the counts, and a stop for time is
    // a wait the window shows while the task is at work.
    func testTheRowAndTheStagesCarryTheCounts() async throws {
        let desk = try await reviewing(worked: 3600)
        _ = await refusal(desk, step("review"))
        let index = try await desk.apply(tick([]))
        let row = try XCTUnwrap(index.items.first { $0.number == 1 })
        XCTAssertEqual(
            row.limits,
            TrackerItemLimits(TrackerFormat.parse(read())))
        XCTAssertEqual(row.limits?.stage, "review")
        XCTAssertEqual(row.limits?.round, 1)
        XCTAssertEqual(row.limits?.worked, 3600)
        XCTAssertEqual(row.limits?.over, "time")
        XCTAssertEqual(row.waitSince, 1)
        let fields = LiveHelperDaemon.stageFields(of: row, by: workflow, texts: false)
        guard case let .array(stages)? = fields["stages"], stages.count == 4,
            case let .object(review) = stages[1], case let .object(build) = stages[0]
        else { return XCTFail("no stages: \(fields)") }
        XCTAssertEqual(review["rounds"], .number(2))
        XCTAssertEqual(review["limit"], .number(3600))
        XCTAssertEqual(review["round"], .number(1))
        XCTAssertEqual(review["worked"], .number(3600))
        XCTAssertEqual(review["over"], .string("time"))
        XCTAssertNil(build["rounds"])
        XCTAssertNil(build["round"])
    }

    // A task with no counts and no stop has none in its row.
    func testATaskWithoutCountsHasNone() async throws {
        let desk = try await working("build")
        let index = try await desk.apply(tick([]))
        XCTAssertNil(index.items.first { $0.number == 1 }?.limits)
    }

    // MARK: The session's own call

    // With a reason the session hands over on any stage in interactive and
    // the task stops there; without one the gates decide.
    func testAReasonCallsTheOwnerOnAnyStage() async throws {
        let desk = try await working("build")
        let plain = await refusal(
            desk,
            .agentStatus(
                number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: workflow))
        XCTAssertEqual(plain?.routeFailureCode, "tracker_gate")
        _ = try await desk.apply(
            .agentStatus(
                number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: workflow,
                reason: "ревьюер не отвечает"))
        XCTAssertEqual(value("status"), "review")
        XCTAssertEqual(value("over"), "build stuck")
        XCTAssertEqual(notes().last, "ready for review by a: ревьюер не отвечает")
        let held = await refusal(desk, step("review"))
        XCTAssertEqual(held, .stageLimit(1, "build", .stuck, counted: nil, allowed: nil))
    }
}
