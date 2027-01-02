import Foundation
import XCTest

@testable import SaqlumeCore

/// A task's way through its stages, read from its feed (task 102). The feeds
/// are cut from real tasks of this project's tracker.
final class TrackerStageJourneyTests: XCTestCase {
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!

    private let cycle: TrackerCycle = {
        guard case let .success(workflow) = TrackerWorkflow.parse(TrackerWorkflowStandard.copyText(.en)),
            let cycle = workflow.cycles[.task]
        else { fatalError("the standard workflow does not parse") }
        return cycle
    }()

    /// Entries from `HH:MM author text` lines of one day.
    private func feed(_ lines: [String]) -> [TrackerEntry] {
        lines.map { line in
            let parts = line.split(separator: " ", maxSplits: 2).map(String.init)
            return TrackerEntry(at: "2026-12-05 \(parts[0])", author: parts[1], text: parts[2])
        }
    }

    private func at(_ time: String) -> Date {
        TrackerStageJourney.time("2026-12-05 \(time)", zone: zone)!
    }

    private func read(_ lines: [String]) -> TrackerStageJourney {
        TrackerStageJourney.read(feed(lines), cycle: cycle, zone: zone)
    }

    // Task 129: requirements accepted on the owner's words, plan skipped,
    // build, trial, acceptance pressed, done.
    func testAWayForwardWithAWordAndAPress() {
        let journey = read([
            "17:20 note stage requirements by saqlume#129",
            "17:33 note ready for review by saqlume#129",
            "17:56 owner принимаю, проектирование пропускай",
            "17:56 note stage requirements accepted by saqlume#129 on the owner's word: принимаю",
            "18:02 note stage plan skipped by saqlume#129: План не нужен: одна правка",
            "18:02 note stage build by saqlume#129",
            "18:13 note stage trial by saqlume#129",
            "20:40 note stage acceptance by saqlume#129",
            "20:41 note ready for review by saqlume#129",
            "21:09 note stage acceptance accepted by owner",
            "21:09 note done by saqlume#129",
        ])
        XCTAssertEqual(journey.visits.map(\.stage), ["requirements", "build", "trial", "acceptance"])
        XCTAssertEqual(journey.returns, [])
        XCTAssertEqual(journey.skipped, ["plan": "План не нужен: одна правка"])
        XCTAssertEqual(journey.done, at("21:09"))
        XCTAssertNil(journey.current)

        let requirements = journey.visits[0]
        XCTAssertEqual(requirements.entered, at("17:20"))
        XCTAssertEqual(requirements.left, at("18:02"))
        XCTAssertEqual(requirements.handovers, 1)
        XCTAssertEqual(requirements.waits, [TrackerStageWait(from: at("17:33"), to: at("17:56"), end: .word)])
        XCTAssertEqual(requirements.passed, .words)
        XCTAssertEqual(requirements.waited, 23 * 60)

        let acceptance = journey.visits[3]
        XCTAssertEqual(acceptance.waits, [TrackerStageWait(from: at("20:41"), to: at("21:09"), end: .accepted)])
        XCTAssertEqual(acceptance.passed, .pressed)
        XCTAssertEqual(acceptance.left, at("21:09"))
    }

    // Task 125: the owner asks for a change at the trial, the session steps
    // back to build and comes to the trial again. The step back is a return
    // to build from the trial with the owner's words; the second trial is a
    // new stay, not a return to the trial.
    func testAStepBackOnTheOwnersWordsIsAReturn() {
        let journey = read([
            "19:40 note stage build by saqlume#125",
            "20:00 note stage trial by saqlume#125",
            "20:03 note ready for review by saqlume#125",
            "20:08 owner есть ощущение, что рамка уже, чем надо",
            "20:11 note review withdrawn by saqlume#125",
            "20:11 note stage build by saqlume#125",
            "20:25 note stage trial by saqlume#125",
            "20:25 note ready for review by saqlume#125",
            "22:10 owner принимаю, иди на ревью",
            "22:10 note stage trial accepted by saqlume#125 on the owner's word: принимаю, иди на ревью",
            "22:10 note stage review by saqlume#125",
        ])
        XCTAssertEqual(journey.visits.map(\.stage), ["build", "trial", "build", "trial", "review"])
        XCTAssertEqual(
            journey.returns,
            [
                TrackerStageReturn(
                    to: "build", from: "trial", at: at("20:11"), stamp: "2026-12-05 20:11", byOwner: false,
                    words: ["есть ощущение, что рамка уже, чем надо"])
            ])
        // The session withdrew it after the owner's words (review of task 269,
        // round 2, finding 3).
        XCTAssertEqual(
            journey.visits[1].waits, [TrackerStageWait(from: at("20:03"), to: at("20:08"), end: .word, withdrawn: true)])
        XCTAssertNil(journey.visits[1].passed)
        XCTAssertEqual(journey.visits[3].passed, .words)
        XCTAssertEqual(journey.current?.stage, "review")
        XCTAssertEqual(journey.current?.entered, at("22:10"))
        XCTAssertEqual(journey.lastEvent, at("22:10"))
    }

    // The owner's Return: their comment comes first, the note after it; the
    // stage is set by the note, and the comment goes with the return.
    func testTheOwnersReturnIsAReturnWithItsComment() {
        let journey = read([
            "10:00 note stage build by s",
            "10:30 note stage trial by s",
            "10:31 note ready for review by s",
            "10:50 owner не тот цвет",
            "10:50 note returned to stage build by owner",
            "11:20 note stage trial by s",
        ])
        XCTAssertEqual(journey.visits.map(\.stage), ["build", "trial", "build", "trial"])
        XCTAssertEqual(
            journey.returns,
            [
                TrackerStageReturn(
                    to: "build", from: "trial", at: at("10:50"), stamp: "2026-12-05 10:50", byOwner: true,
                    words: ["не тот цвет"])
            ])
        XCTAssertEqual(journey.visits[1].waits.first?.end, .word)
    }

    // Words that came with an acceptance are no reason for a Return after
    // it (review of task 103, finding 10).
    func testWordsOfAnAcceptanceGoWithNoReturn() {
        let journey = read([
            "10:00 note stage build by s",
            "10:30 note stage trial by s",
            "10:31 note ready for review by s",
            "10:40 owner принимаю",
            "10:40 note stage trial accepted by owner",
            "11:00 note returned to stage build by owner",
        ])
        XCTAssertEqual(
            journey.returns,
            [
                TrackerStageReturn(
                    to: "build", from: "trial", at: at("11:00"), stamp: "2026-12-05 11:00", byOwner: true, words: [])
            ])
    }

    // A Return to the stage the task is on is a stage done over: a new stay.
    func testAReturnToTheStageItIsOnIsANewStay() {
        let journey = read([
            "10:00 note stage build by s",
            "10:20 note ready for review by s",
            "10:40 note returned to stage build by owner",
        ])
        XCTAssertEqual(journey.visits.map(\.stage), ["build", "build"])
        XCTAssertEqual(journey.visits[0].waits.first?.end, .returned)
        XCTAssertEqual(journey.returns.map(\.to), ["build"])
        XCTAssertEqual(journey.returns.first?.from, "build")
    }

    // A session's step to the stage it is on adds nothing.
    func testAStepToTheSameStageIsNoNewStay() {
        let journey = read([
            "10:00 note stage build by s",
            "10:05 note stage build by s",
        ])
        XCTAssertEqual(journey.visits.count, 1)
        XCTAssertEqual(journey.returns, [])
    }

    // In auto the gate passes on the change of mode, with no wait.
    func testAGatePassedByAutoIsPassedWithoutAWait() {
        let journey = read([
            "10:00 note stage design by s",
            "10:10 note ready for review by s",
            "10:12 note mode auto by owner",
            "10:12 note gate design passed: mode auto",
            "10:13 note stage plan by s",
        ])
        XCTAssertEqual(journey.visits[0].passed, .auto)
        XCTAssertEqual(journey.visits[0].waits.first?.end, .accepted)
        XCTAssertEqual(journey.visits[0].waited, 2 * 60)
    }

    // Handing over twice on one stay is two handings over; a handing over
    // while one is open keeps the first wait.
    func testHandingsOverAreCountedPerStay() {
        let journey = read([
            "10:00 note stage design by s",
            "10:10 note ready for review by s",
            "10:20 owner а что с краями?",
            "10:25 note ready for review by s",
            "10:30 note ready for review by s",
            "10:40 note stage design accepted by owner",
        ])
        let design = journey.visits[0]
        XCTAssertEqual(design.handovers, 3)
        XCTAssertEqual(
            design.waits,
            [
                TrackerStageWait(from: at("10:10"), to: at("10:20"), end: .word),
                TrackerStageWait(from: at("10:25"), to: at("10:40"), end: .accepted),
            ])
        XCTAssertEqual(design.passed, .pressed)
    }

    // Dropped is not done; the last stay ends on it.
    func testADroppedTaskEndsItsLastStay() {
        let journey = read([
            "10:00 note stage build by s",
            "11:00 note dropped by the owner",
        ])
        XCTAssertTrue(journey.dropped)
        XCTAssertNil(journey.done)
        XCTAssertEqual(journey.visits[0].left, at("11:00"))
    }

    // Closed by the owner or with its epic is done too.
    func testClosedByTheOwnerIsDone() {
        XCTAssertNotNil(read(["10:00 note stage build by s", "11:00 note closed by the owner"]).done)
        XCTAssertNotNil(read(["10:00 note stage build by s", "11:00 note closed with epic 5"]).done)
    }

    // Task 188: a trial the owner accepted before, passed over again, is a
    // skip with its reason, as a plain one.
    func testATrialSkippedAsAcceptedBeforeIsASkip() {
        let journey = read([
            "10:00 note stage build by s",
            "10:01 note stage trial skipped as accepted before by s: only tests: nothing new",
            "10:02 note stage review by s",
        ])
        XCTAssertEqual(journey.skipped, ["trial": "only tests: nothing new"])
        XCTAssertEqual(journey.visits.map(\.stage), ["build", "review"])
    }

    // Notes that only look alike are not stage events: a skip's reason
    // ending "accepted by owner", a title, a file.
    func testOtherNotesAreNotStageEvents() {
        let journey = read([
            "10:00 note stage build by s",
            "10:01 note stage trial skipped by s: nothing to look at, stage review accepted by owner",
            "10:02 note file plan.md by s",
            "10:03 note title stage x by y by s",
            "10:04 session s stage review by s",
        ])
        XCTAssertEqual(journey.visits.map(\.stage), ["build"])
        XCTAssertNil(journey.visits[0].passed)
        XCTAssertEqual(journey.skipped.keys.sorted(), ["trial"])
    }

    // Codex review of task 102, finding 12: a quote saying "skipped by" in
    // an acceptance on the owner's words is no skip, and closing on the
    // owner's words passes the last stage by them.
    func testTheOwnersWordsPassAndAQuoteIsNoSkip() {
        let journey = read([
            "10:00 note stage design by s",
            "10:10 note ready for review by s",
            "10:20 owner the stage was skipped by mistake, it is fine",
            "10:30 note stage design accepted by s on the owner's word: the stage was skipped by mistake",
            "10:30 note stage acceptance by s",
            "10:40 note ready for review by s",
            "10:50 owner принимаю",
            "10:55 note done by s on the owner's word: принимаю",
        ])
        XCTAssertEqual(journey.skipped, [:])
        XCTAssertEqual(journey.visits.map(\.passed), [.words, .words])
    }

    // The owner closing a task passes its last stage, and no other.
    func testTheOwnerClosingPassesTheLastStageOnly() {
        let last = read(["10:00 note stage acceptance by s", "11:00 note closed by the owner"])
        XCTAssertEqual(last.visits[0].passed, .closed)
        let early = read(["10:00 note stage build by s", "11:00 note closed by the owner"])
        XCTAssertNil(early.visits[0].passed)
    }

    // Codex review of task 102, finding 2: a task dropped and reopened goes
    // on with the stay it was dropped on, the time closed left out.
    func testAReopenedTaskGoesOnWithItsStay() {
        let journey = read([
            "10:00 note stage build by s",
            "10:10 note dropped by the owner",
            "10:20 note reopened by the owner",
            "10:30 note taken by s",
            "10:40 note stage trial by s",
        ])
        XCTAssertFalse(journey.dropped)
        XCTAssertNil(journey.done)
        XCTAssertEqual(journey.visits.map(\.stage), ["build", "trial"])
        XCTAssertEqual(journey.visits[0].left, at("10:40"))
        XCTAssertEqual(journey.visits[0].away, 10 * 60)
        XCTAssertTrue(journey.returns.isEmpty)
    }

    // Codex review of task 102, finding 3: the owner's word ending a wait,
    // or the session's release, is the task's last event.
    func testAWaitEndedIsTheLastEvent() {
        let word = read([
            "09:00 note stage design by s",
            "09:01 note ready for review by s",
            "12:00 owner да",
        ])
        XCTAssertEqual(word.lastEvent, at("12:00"))
        let released = read([
            "09:00 note stage design by s",
            "09:01 note ready for review by s",
            "12:00 note released by s",
        ])
        XCTAssertEqual(released.lastEvent, at("12:00"))
        // A word with no wait is none.
        XCTAssertEqual(read(["09:00 note stage design by s", "12:00 owner да"]).lastEvent, at("09:00"))
    }

    // Codex review of task 102, finding 4: the owner's release of the
    // session leaves the task on review, waiting; a deferral ends the wait.
    func testTheOwnersReleaseKeepsTheWaitAndADeferralEndsIt() {
        let released = read([
            "10:00 note stage design by s",
            "10:05 note ready for review by s",
            "10:10 note released by owner",
            "10:35 note stage design accepted by owner",
            "10:40 note stage plan by s",
        ])
        XCTAssertEqual(released.visits[0].waited, 30 * 60)
        // Task 193: the session removed by the owner leaves it waiting too.
        let removed = read([
            "10:00 note stage design by s",
            "10:05 note ready for review by s",
            "10:10 note session removed by owner",
            "10:35 note stage design accepted by owner",
            "10:40 note stage plan by s",
        ])
        XCTAssertEqual(removed.visits[0].waited, 30 * 60)
        let deferred = read([
            "10:00 note stage design by s",
            "10:05 note ready for review by s",
            "10:10 note deferred by the owner",
            "15:00 owner позже",
        ])
        XCTAssertEqual(deferred.visits[0].waited, 5 * 60)
        XCTAssertEqual(deferred.visits[0].waits[0].end, .closed)
    }

    /// A session's deferral ends the wait as the owner's does, and its
    /// putting back opens none (task 665).
    func testASessionsDeferralEndsTheWaitToo() {
        for note in ["deferred by s: рано", "deferred by s on the owner's word: #1 отложи"] {
            let deferred = read([
                "10:00 note stage design by s",
                "10:05 note ready for review by s",
                "10:10 note \(note)",
                "15:00 note put back in the plan by s: пора",
                "16:00 owner позже",
            ])
            XCTAssertEqual(deferred.visits[0].waited, 5 * 60, note)
            XCTAssertEqual(deferred.visits[0].waits.map(\.end), [.closed], note)
        }
    }

    /// Handed over and then set to wait on another task, it waits for that
    /// one, not for the owner, and lifting the wait opens none (task 668).
    func testAWaitOnOtherTasksEndsTheWaitForTheOwner() {
        for note in ["waits on #2 by s on the owner's word: пусть ждёт #2", "waits on #2 by the owner"] {
            let waiting = read([
                "10:00 note stage design by s",
                "10:05 note ready for review by s",
                "10:10 note \(note)",
                "15:00 note wait lifted by s: #2 не нужна",
                "15:10 note taken by s",
                "15:20 note ready for review by s",
                "15:30 owner принимаю",
            ])
            XCTAssertEqual(waiting.visits[0].waited, 15 * 60, note)
            XCTAssertEqual(waiting.visits[0].waits.first?.end, .withdrawn, note)
        }
    }

    // Codex review of task 102, finding 13: the hour a clock change in
    // autumn repeats reads no wait as negative, and a day no calendar has
    // is no time.
    func testARepeatedHourIsNoNegativeSpan() {
        let berlin = TimeZone(identifier: "Europe/Berlin")!
        let journey = TrackerStageJourney.read([
            TrackerEntry(at: "2026-10-25 02:50", author: "note", text: "stage design by s"),
            TrackerEntry(at: "2026-10-25 02:55", author: "note", text: "ready for review by s"),
            TrackerEntry(at: "2026-10-25 02:05", author: "owner", text: "да"),
        ], cycle: cycle, zone: berlin)
        XCTAssertGreaterThanOrEqual(journey.visits[0].waited, 0)
        XCTAssertNil(TrackerStageJourney.time("2026-02-31 10:00", zone: zone))
    }

    // Review of task 163, finding 1: two returns of one minute are first and
    // second however each is written, an old time read in the desk's zone
    // among them.
    func testTheReturnsOfAMinuteAreCountedByItsMoment() {
        let utc = TimeZone(identifier: "UTC")!
        let journey = TrackerStageJourney.read([
            TrackerEntry(at: "2026-12-05 10:00", author: "note", text: "stage build by s"),
            TrackerEntry(at: "2026-12-05 10:10", author: "note", text: "stage trial by s"),
            TrackerEntry(at: "2026-12-05 10:20", author: "note", text: "returned to stage build by owner"),
            TrackerEntry(at: "2026-12-05 10:20 +00:00", author: "note", text: "stage trial by s"),
            TrackerEntry(at: "2026-12-05 13:20 +03:00", author: "note", text: "returned to stage build by owner"),
            TrackerEntry(at: "2026-12-05 10:21 +00:00", author: "note", text: "stage trial by s"),
            TrackerEntry(at: "2026-12-05 15:21 +05:00", author: "note", text: "returned to stage build by owner"),
        ], cycle: cycle, zone: utc)
        XCTAssertEqual(
            journey.returns(to: "build").map { [$0.back.stamp, "\($0.nth)"] },
            [["2026-12-05 10:20", "1"], ["2026-12-05 13:20 +03:00", "2"], ["2026-12-05 15:21 +05:00", "1"]])
    }

    // Review of task 163, finding 2: an old time read in a zone it was not
    // written in is no earlier bound for a time that says its offset: a
    // return keeps its own moment, while the stays still take no negative
    // span.
    func testAReturnWithItsOffsetKeepsItsMomentAfterAnOldEntry() {
        let east = TimeZone(identifier: "America/New_York")!
        let journey = TrackerStageJourney.read([
            TrackerEntry(at: "2026-12-05 10:00", author: "note", text: "stage build by s"),
            TrackerEntry(at: "2026-12-05 10:10 +00:00", author: "note", text: "stage trial by s"),
            TrackerEntry(at: "2026-12-05 10:20 +00:00", author: "note", text: "returned to stage build by owner"),
        ], cycle: cycle, zone: east)
        XCTAssertEqual(journey.returns.map(\.at), [TrackerFormat.moment("2026-12-05 10:20 +00:00", zone: east)!])
        XCTAssertTrue(journey.visits.allSatisfy { ($0.left ?? $0.entered) >= $0.entered })
    }

    // Without a cycle no step is a return but the owner's.
    func testWithoutACycleOnlyTheOwnersReturnCounts() {
        let journey = TrackerStageJourney.read(
            feed([
                "10:00 note stage trial by s",
                "10:10 note stage build by s",
                "10:20 note returned to stage build by owner",
            ]), cycle: nil, zone: zone)
        XCTAssertEqual(journey.returns.map(\.byOwner), [true])
    }

    // The order a step is read by is the task's own: 69 of this project's
    // archived tasks went by a cycle with the check before the trial and the
    // review, and read by today's order every one of them came back from the
    // check twice (seen on the real tracker: 45 returns to the review).
    func testAStepIsReadByTheTasksOwnOrder() {
        let old = ["requirements", "design", "plan", "build", "verify", "trial", "review", "acceptance"]
        let lines = feed([
            "10:00 note stage build by s",
            "10:10 note stage verify by s",
            "10:20 note stage trial by s",
            "10:30 note stage review by s",
            "10:40 note stage build by s",
        ])
        let journey = TrackerStageJourney.read(lines, order: old, zone: zone)
        XCTAssertEqual(journey.returns.map(\.to), ["build"])
        XCTAssertEqual(journey.returns.map(\.from), ["review"])
        // By today's order the check to the trial is a step back.
        let today = TrackerStageJourney.read(lines, cycle: cycle, zone: zone)
        XCTAssertEqual(today.returns.map(\.to), ["trial", "build"])
    }

    // MARK: What a stay was (task 322)

    // The outcome goes to the stay of the stage it names, the file to the
    // stay under way, the round to the last stay on its stage: here handed
    // after the step back. A corrected result stands in for its round.
    func testAStayKeepsItsOutcomesFilesAndRounds() {
        let journey = read([
            "10:00 note stage build by a",
            "10:30 note file plan-notes.md by a",
            "11:00 note outcome of stage build by a: Сделал карточку.",
            "11:00 note stage review by a",
            "11:01 note round 1 of stage review by a",
            "11:40 note stage build by a",
            "11:41 note findings of round 1 at stage review by a: codex\nmodels: reviewer gpt-6.2-sol xhigh\n- defect Д1 fix P2: Счёт врёт",
            "12:00 note findings corrected of round 1 at stage review by a: codex\nmodels: reviewer gpt-6.2-sol xhigh\n- defect Д1 fix P1: Счёт врёт",
            "12:10 note no round at stage review by a: мелочь закрыта тестом",
        ])
        XCTAssertEqual(journey.visits.map(\.stage), ["build", "review", "build"])
        let first = journey.visits[0]
        XCTAssertEqual(first.files.map(\.text), ["plan-notes.md"])
        XCTAssertEqual(first.outcomes.map(\.text), ["Сделал карточку."])
        XCTAssertEqual(first.outcomes.first?.at, at("11:00"))
        XCTAssertEqual(first.outcomes.first?.stamp, "2026-12-05 11:00")
        let review = journey.visits[1]
        XCTAssertEqual(review.rounds.count, 2)
        XCTAssertEqual(review.rounds[0].result?.findings.first?.severity, .critical)
        XCTAssertEqual(review.rounds[0].result?.corrected, true)
        XCTAssertEqual(review.rounds[1].noRound, "мелочь закрыта тестом")
        XCTAssertEqual(journey.visits[2].rounds, [])
        XCTAssertEqual(journey.visits[2].cameBack?.from, "review")
        XCTAssertNil(review.cameBack)
        // None of them is a step: the stays stand as the steps made them.
        XCTAssertEqual(journey.visits[1].left, at("11:40"))
    }

    // A round numbered again after the limits counted anew is a new round
    // of the stay it is handed in, and a corrected one stands in for the
    // last of its number.
    func testARoundAgainAfterAnewIsANewRound() {
        let journey = read([
            "10:00 note stage review by a",
            "10:10 note findings of round 1 at stage review by a: codex\nmodels: reviewer x",
            "10:20 note stage review limits anew by owner (was 1 of 1)",
            "10:30 note findings of round 1 at stage review by a: codex\nmodels: reviewer y",
            "10:40 note findings corrected of round 1 at stage review by a: codex\nmodels: reviewer z",
        ])
        let rounds = journey.visits[0].rounds.compactMap { $0.result?.models.reviewer }
        XCTAssertEqual(rounds, ["x", "z"])
    }

    // The owner's answer to a stop at a stage's limit ends the wait for
    // them: before task 322 it ran on to the session's next step.
    func testTheOwnersAnswerToAStopEndsTheWait() {
        for answer in [
            "stage review one more round by owner",
            "stage review half an hour more by owner",
            "stage review limits anew by owner (was 3 of 3)",
            "stage review goes on by owner",
        ] {
            let journey = read([
                "10:00 note stage review by a",
                "10:30 note ready for review by a: stage review reached its limit of 3 rounds",
                "11:00 note \(answer)",
                "12:00 note stage verify by a",
            ])
            XCTAssertEqual(
                journey.visits[0].waits,
                [TrackerStageWait(from: at("10:30"), to: at("11:00"), end: .answered)], answer)
        }
    }

    // The owner's Stop at the stage's time begins a wait for them that no
    // handover began; their answer ends it (codex review of task 322,
    // finding 11). The time running out alone begins none: the session
    // finishes what runs and may go on without them (round 2, finding 1).
    func testAStopAtTheStagesTimeWaitsForTheOwner() {
        let journey = read([
            "10:00 note stage build by a",
            "10:30 note stage build time limit 30 min reached",
            "10:40 note stopped at the stage limit by owner",
            "11:00 note stage build half an hour more by owner",
            "12:00 note stage review by a",
        ])
        XCTAssertEqual(
            journey.visits[0].waits, [TrackerStageWait(from: at("10:40"), to: at("11:00"), end: .answered)])
        XCTAssertEqual(journey.visits[0].handovers, 0)
        let ranOut = read([
            "10:00 note stage review by a",
            "10:30 note stage review time limit 30 min reached",
            "11:10 note stage verify by a",
        ])
        XCTAssertEqual(ranOut.visits[0].waits, [])
        let stopped = read([
            "10:00 note stage build by a",
            "10:40 note stopped at the stage limit by owner",
            "11:00 note stage build goes on by owner",
        ])
        XCTAssertEqual(
            stopped.visits[0].waits, [TrackerStageWait(from: at("10:40"), to: at("11:00"), end: .answered)])
    }

    // A rework at a gate is kept with its stay.
    func testAReworkIsKeptWithItsStay() {
        let journey = read([
            "10:00 note stage trial by a",
            "10:10 note ready for review by a",
            "10:20 owner карточка мигает",
            "10:21 note review withdrawn for rework by a",
        ])
        XCTAssertEqual(journey.visits[0].reworks.map(\.words), [["карточка мигает"]])
    }

    // An epic's journey: its handing over is `at gate`, and the owner's
    // words naming another item are not its own.
    func testAnEpicsJourneyReadsItsGateAndItsOwnWords() {
        let order = ["plan", "work", "outcome"]
        let journey = TrackerStageJourney.readEpic(feed([
            "10:00 note stage plan by a",
            "10:10 note at gate plan by a",
            "10:20 owner #12 поправь заголовок",
            "10:30 owner #7 план принимаю",
            "10:30 note stage plan accepted by a on the owner's word: #7 план принимаю",
            "10:31 note outcome of stage plan by a: Десять задач.",
            "10:31 note stage work by a",
        ]), epic: 7, order: order, zone: zone)
        XCTAssertEqual(journey.visits.map(\.stage), ["plan", "work"])
        XCTAssertEqual(journey.visits[0].handovers, 1)
        XCTAssertEqual(journey.visits[0].waits, [TrackerStageWait(from: at("10:10"), to: at("10:30"), end: .word)])
        XCTAssertEqual(journey.visits[0].passed, .words)
        XCTAssertEqual(journey.visits[0].outcomes.map(\.text), ["Десять задач."])
    }

    // An epic's journey reads the owner's lines as its gate does: one
    // entry accepting the epic's plan and asking a change of a task on the
    // next line ends the wait at it, and words said to a task of it are
    // not the epic's (codex review of task 322, finding 12).
    func testAnEpicsJourneyReadsTheOwnersLinesAsItsGate() {
        let order = ["plan", "work", "outcome"]
        let entries = feed([
            "10:00 note stage plan by a",
            "10:10 note at gate plan by a",
            "10:15 owner поправь заголовок",
            "10:20 owner #7 план принимаю\n#12 поправь заголовок",
            "10:40 note stage plan accepted by a on the owner's word: #7 план принимаю",
            "10:40 note stage work by a",
        ])
        let journey = TrackerStageJourney.readEpic(
            entries, epic: 7, order: order, zone: zone, addressed: [2: 12])
        XCTAssertEqual(journey.visits[0].waits, [TrackerStageWait(from: at("10:10"), to: at("10:20"), end: .word)])
        // A number left in the lines chosen, in code or beside the epic's
        // own, does not drop them again (round 2, finding 4).
        for said in ["#7 план принимаю\nпример: `C#12`", "#7 план принимаю, #12 потом"] {
            let mixed = TrackerStageJourney.readEpic(feed([
                "10:00 note stage plan by a",
                "10:10 note at gate plan by a",
                "10:20 owner \(said)",
                "10:40 note stage plan accepted by a on the owner's word: #7 план принимаю",
                "10:40 note stage work by a",
            ]), epic: 7, order: order, zone: zone, addressed: [2: 7])
            XCTAssertEqual(
                mixed.visits[0].waits, [TrackerStageWait(from: at("10:10"), to: at("10:20"), end: .word)], said)
        }
    }
}
