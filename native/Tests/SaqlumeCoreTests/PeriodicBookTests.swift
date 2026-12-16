import Foundation
import XCTest
@testable import SaqlumeCore

final class PeriodicBookTests: XCTestCase {
    private let zone = TimeZone(identifier: "UTC")!
    private let t0 = ISO8601DateFormatter().date(from: "2026-12-13T03:00:00Z")!

    private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    private func task(
        _ runner: PeriodicRunner = .command, status: PeriodicStatus = .open,
        next: Date? = nil, run: PeriodicRunState? = nil, report: PeriodicCommandReport? = nil,
        runs: Int = 4, limit: Int = 3600
    ) -> PeriodicTask {
        PeriodicTask(
            number: 84, status: status, rule: .every(seconds: 1800), next: next ?? t0,
            runner: runner, limit: limit, run: run, runReport: report, runs: runs)
    }

    private func world(
        _ minutes: Double, window: Bool = true, asleep: Bool = false, print: Bool = true,
        owns: Bool = true, session: PeriodicSessionFacts? = nil
    ) -> PeriodicWorld {
        PeriodicWorld(
            now: at(minutes), zone: zone, windowOpen: window, asleep: asleep,
            printMatches: print, ownsCommand: owns, session: session)
    }

    private func run(
        _ phase: PeriodicPhase, by: PeriodicTrigger = .schedule, due: Double = 0,
        started: Double = 0, phaseStarted: Double = 0
    ) -> PeriodicRunState {
        PeriodicRunState(
            id: "84-5", by: by, due: at(due), started: at(started), phase: phase,
            phaseStarted: at(phaseStarted))
    }

    private func begun(_ step: PeriodicStep) -> PeriodicBegin? {
        if case .begin(let begin) = step { return begin }
        XCTFail("not a begin: \(step)")
        return nil
    }

    private func failed(_ step: PeriodicStep) -> PeriodicFailure? {
        if case .fail(let failure) = step { return failure }
        XCTFail("not a failure: \(step)")
        return nil
    }

    // MARK: - Starting

    func testNothingHappensBeforeTheDueMoment() {
        XCTAssertEqual(PeriodicBook.tick(task(next: at(1)), world(0.5)), .none)
    }

    func testAnOpenTaskWithoutANextGetsOne() {
        var open = task()
        open.next = nil
        XCTAssertEqual(PeriodicBook.tick(open, world(0)), .arm(at(30)))
    }

    func testAPausedStoppedOrClosedTaskDoesNotStart() {
        for status in [PeriodicStatus.paused, .stopped, .done, .dropped] {
            XCTAssertEqual(PeriodicBook.tick(task(status: status), world(5)), .none, "\(status)")
        }
    }

    func testACommandStartsAtItsDue() {
        let begin = begun(PeriodicBook.tick(task(), world(0.5)))
        XCTAssertEqual(begin?.run, PeriodicRunState(
            id: "84-5", by: .schedule, due: t0, started: at(0.5), phase: .command,
            phaseStarted: at(0.5)))
        XCTAssertEqual(begin?.runs, 5)
        XCTAssertNil(begin?.missed)
        XCTAssertEqual(begun(PeriodicBook.tick(task(.commandThenAgent), world(0.5)))?.run.phase, .command)
    }

    func testAnAgentAsksTheWindowOrWaitsForIt() {
        XCTAssertEqual(begun(PeriodicBook.tick(task(.agent), world(0.5)))?.run.phase, .launching)
        XCTAssertEqual(
            begun(PeriodicBook.tick(task(.agent), world(0.5, window: false)))?.run.phase, .waiting)
    }

    func testACommandChangedPastTheWindowDoesNotRun() {
        let failure = failed(PeriodicBook.tick(task(), world(0.5, print: false)))
        XCTAssertEqual(failure?.why, "command changed")
        XCTAssertEqual(failure?.begin.run.id, "84-5")
        XCTAssertEqual(failure?.begin.runs, 5)
        XCTAssertEqual(failure?.killCommand, false)
        // An agent runs no command: the print does not stop it.
        XCTAssertNotNil(begun(PeriodicBook.tick(task(.agent), world(0.5, print: false))))
    }

    // MARK: - Missed runs

    func testADueLongPastIsOneMissedLineThenOneCatchUp() {
        let begin = begun(PeriodicBook.tick(task(), world(252, asleep: true)))
        XCTAssertEqual(begin?.missed, PeriodicRunLine(
            id: "84-5", started: "2026-12-13T03:00:00+00:00", ended: "2026-12-13T07:12:00+00:00",
            by: .schedule, outcome: .missed, report: "", why: "asleep"))
        XCTAssertEqual(begin?.run.id, "84-6")
        XCTAssertEqual(begin?.run.by, .catchUp)
        XCTAssertEqual(begin?.run.due, t0)
        XCTAssertEqual(begin?.runs, 6)
    }

    func testAMissNotSeenAsSleepIsTheHelperBeingDown() {
        XCTAssertEqual(begun(PeriodicBook.tick(task(), world(10)))?.missed?.why, "helper down")
    }

    func testTwoMinutesLateIsNotMissed() {
        XCTAssertNil(begun(PeriodicBook.tick(task(), world(2)))?.missed)
        XCTAssertNotNil(begun(PeriodicBook.tick(task(), world(2.1)))?.missed)
    }

    func testAnAgentThatWaitedForTheWindowIsMissedOnce() {
        let waiting = task(.agent, run: run(.waiting))
        XCTAssertEqual(PeriodicBook.tick(waiting, world(60, window: false)), .none)
        let begin = begun(PeriodicBook.tick(waiting, world(60)))
        XCTAssertEqual(begin?.missed?.why, "window closed")
        XCTAssertEqual(begin?.missed?.id, "84-5", "the miss takes the next number")
        XCTAssertEqual(begin?.runs, 5)
        XCTAssertEqual(begin?.run.id, "84-5", "the run keeps its own")
        XCTAssertEqual(begin?.run.by, .catchUp)
        XCTAssertEqual(begin?.run.phase, .launching)
        XCTAssertEqual(begin?.run.phaseStarted, at(60), "the limit counts from the launch")
        // A catch-up already missed is not missed again.
        let caught = task(.agent, run: run(.waiting, by: .catchUp))
        XCTAssertNil(begun(PeriodicBook.tick(caught, world(60)))?.missed)
        // A session soon after its due misses nothing.
        XCTAssertNil(begun(PeriodicBook.tick(waiting, world(1)))?.missed)
    }

    func testASessionAfterACommandIsNotAMiss() {
        let handed = task(.commandThenAgent, run: run(.waiting, phaseStarted: 1))
        let begin = begun(PeriodicBook.tick(handed, world(90)))
        XCTAssertNil(begin?.missed)
        XCTAssertEqual(begin?.run.by, .schedule)
    }

    func testResumingAfterAPauseIsNoMiss() {
        // Paused for five hours: the rule counts from now, the tick waits.
        var paused = task(status: .paused)
        paused.next = nil
        XCTAssertEqual(PeriodicBook.tick(paused, world(300)), .none)
        var resumed = paused
        resumed.status = .open
        resumed.next = PeriodicBook.resume(paused, now: at(300))
        XCTAssertEqual(resumed.next, at(330))
        XCTAssertEqual(PeriodicBook.tick(resumed, world(301)), .none)
    }

    // MARK: - Run now

    func testRunNowStartsOnceAndNotBesideARun() {
        let begin = begun(PeriodicBook.startNow(task(next: at(20)), by: .owner, world(1))!)
        XCTAssertEqual(begin?.run.by, .owner)
        XCTAssertEqual(begin?.run.due, at(1))
        // The run written, the due coming in the same minute starts nothing.
        let going = task(run: begin!.run, runs: begin!.runs)
        XCTAssertNil(PeriodicBook.startNow(going, by: .trigger, world(1)))
        XCTAssertEqual(PeriodicBook.tick(going, world(20.5)), .none)
    }

    func testRunNowGoesOnAPausedTaskNotAClosedOne() {
        XCTAssertNotNil(PeriodicBook.startNow(task(status: .paused), by: .owner, world(1)))
        XCTAssertNotNil(PeriodicBook.startNow(task(status: .stopped), by: .trigger, world(1)))
        XCTAssertNil(PeriodicBook.startNow(task(status: .done), by: .owner, world(1)))
        XCTAssertNil(PeriodicBook.startNow(task(status: .dropped), by: .owner, world(1)))
    }

    // MARK: - Limits

    func testACommandPastItsLimitIsKilled() {
        let going = task(run: run(.command, phaseStarted: 1))
        XCTAssertEqual(PeriodicBook.tick(going, world(61)), .none)
        let failure = failed(PeriodicBook.tick(going, world(61.1)))
        XCTAssertEqual(failure?.why, "timeout")
        XCTAssertEqual(failure?.killCommand, true)
        XCTAssertEqual(failure?.begin.runs, 4, "an ongoing run takes no new number")
    }

    func testACommandANewHelperDidNotStartIsStopped() {
        let failure = failed(PeriodicBook.tick(task(run: run(.command)), world(1, owns: false)))
        XCTAssertEqual(failure?.why, "helper restarted")
        XCTAssertEqual(failure?.killCommand, true)
    }

    /// A command that ended while no helper was there (task 357): the run
    /// ended then, and the next is counted from when that is read.
    func testALateReadEndCountsTheNextRunFromNow() {
        let end = PeriodicEnd(outcome: .nothing, report: "", at: at(1), now: at(50))
        guard case let .finish(finish)? = PeriodicBook.commandEnded(
            task(run: run(.command)), end, world(50))
        else { return XCTFail("the run ends") }
        XCTAssertEqual(finish.line.ended, PeriodicFormat.stamp(at(1), zone: zone))
        XCTAssertGreaterThan(finish.next ?? .distantPast, at(50))
    }

    func testAWaitingRunHasNoLimit() {
        XCTAssertEqual(PeriodicBook.tick(task(.agent, run: run(.waiting)), world(600, window: false)), .none)
    }

    func testASessionThatDoesNotTakeItsRunFails() {
        let launching = task(.agent, run: run(.launching, phaseStarted: 10))
        XCTAssertEqual(PeriodicBook.tick(launching, world(12)), .none)
        let failure = failed(PeriodicBook.tick(launching, world(12.1)))
        XCTAssertEqual(failure?.why, "session not started")
        XCTAssertEqual(failure?.endSession, true)
    }

    /// The session is there and its first turn ended with an error: the run
    /// says which at once, not `session not started` two minutes later (task
    /// 366).
    func testAFirstTurnThatFailedEndsTheRunBeforeItIsTaken() {
        let launching = task(.agent, run: run(.launching, phaseStarted: 10))
        func tick(_ turn: PeriodicTurnFailure?, _ minutes: Double) -> PeriodicStep {
            PeriodicBook.tick(
                launching,
                world(minutes, session: PeriodicSessionFacts(alive: true, busySeconds: 0, turnFailure: turn)))
        }
        func why(_ turn: PeriodicTurnFailure?, _ minutes: Double) -> String? { failed(tick(turn, minutes))?.why }
        XCTAssertEqual(why(.login, 11), "login failed")
        XCTAssertEqual(why(.limit, 11), "agent limit")
        XCTAssertEqual(why(.failed, 11), "turn failed")
        XCTAssertEqual(tick(nil, 11), .none, "it is still on its way")
        XCTAssertEqual(why(nil, 12.1), "session not started", "silent, it did not start")
        XCTAssertEqual(why(.failed, 12.1), "turn failed", "a late tick says the same")
    }

    func testASessionSpendsItsLimitOnlyBusy() {
        let agent = task(.agent, run: run(.agent))
        // Nine hours waiting for the owner, fifty busy minutes: it goes on.
        let waited = world(540, session: PeriodicSessionFacts(alive: true, busySeconds: 3000))
        XCTAssertEqual(PeriodicBook.tick(agent, waited), .none)
        let spent = world(540, session: PeriodicSessionFacts(alive: true, busySeconds: 3601))
        let failure = failed(PeriodicBook.tick(agent, spent))
        XCTAssertEqual(failure?.why, "timeout")
        XCTAssertEqual(failure?.endSession, true)
        XCTAssertEqual(failure?.killCommand, false)
    }

    func testASessionGoneWithoutFinishingFails() {
        let agent = task(.agent, run: run(.agent))
        let gone = world(5, session: PeriodicSessionFacts(alive: false, busySeconds: 10))
        XCTAssertEqual(failed(PeriodicBook.tick(agent, gone))?.why, "session gone")
        XCTAssertEqual(failed(PeriodicBook.tick(agent, world(5)))?.why, "session gone")
    }

    func testAClaudeTurnThatFailedEndsTheRun() {
        let agent = task(.agent, run: run(.agent))
        let limit = world(5, session: PeriodicSessionFacts(alive: true, busySeconds: 10, turnFailure: .limit))
        XCTAssertEqual(failed(PeriodicBook.tick(agent, limit))?.why, "agent limit")
        let other = world(5, session: PeriodicSessionFacts(alive: true, busySeconds: 10, turnFailure: .failed))
        XCTAssertEqual(failed(PeriodicBook.tick(agent, other))?.why, "turn failed")
        XCTAssertEqual(failed(PeriodicBook.tick(agent, other))?.endSession, true)
        let login = world(5, session: PeriodicSessionFacts(alive: true, busySeconds: 10, turnFailure: .login))
        XCTAssertEqual(failed(PeriodicBook.tick(agent, login))?.why, "login failed")
    }

    func testATurnEndedWithoutFinishingWaitsForTheOwner() {
        // Codex sends no failure: its failed turn is an ordinary one.
        let agent = task(.agent, run: run(.agent))
        let idle = world(300, session: PeriodicSessionFacts(alive: true, busySeconds: 60))
        XCTAssertEqual(PeriodicBook.tick(agent, idle), .none)
    }

    // MARK: - Pause and close while running

    func testAPausedTaskLetsItsRunFinish() {
        let going = task(status: .paused, run: run(.command))
        XCTAssertEqual(PeriodicBook.tick(going, world(1)), .none)
        let finish = PeriodicBook.finish(going, PeriodicEnd(outcome: .nothing, report: "ok", at: at(2)), zone: zone)
        XCTAssertEqual(finish?.status, .paused)
        XCTAssertNil(finish?.next, "a pause has no next")
    }

    func testClosingStopsTheRun() {
        let command = failed(PeriodicBook.tick(task(status: .done, run: run(.command)), world(1)))
        XCTAssertEqual(command?.why, "closed by owner")
        XCTAssertEqual(command?.killCommand, true)
        XCTAssertEqual(command?.endSession, false)
        let agent = failed(PeriodicBook.tick(task(.agent, status: .dropped, run: run(.agent)), world(1)))
        XCTAssertEqual(agent?.killCommand, false)
        XCTAssertEqual(agent?.endSession, true)
        let closed = PeriodicBook.finish(
            task(status: .dropped, run: run(.agent)),
            PeriodicEnd(outcome: .failed, report: "", why: "closed by owner", at: at(1)), zone: zone)
        XCTAssertEqual(closed?.status, .dropped)
        XCTAssertNil(closed?.next)
    }

    // MARK: - The end of a run

    func testTheEndWritesItsLineAndTheNextByTheRule() {
        let finish = PeriodicBook.finish(
            task(run: run(.command, started: 0.5)),
            PeriodicEnd(outcome: .nothing, report: "12 моделей", log: "84-5", at: at(41)),
            zone: zone)
        XCTAssertEqual(finish?.line, PeriodicRunLine(
            id: "84-5", started: "2026-12-13T03:00:30+00:00", ended: "2026-12-13T03:41:00+00:00",
            by: .schedule, outcome: .nothing, report: "12 моделей", log: "84-5",
            next: "2026-12-13T04:11:00+00:00"))
        XCTAssertEqual(finish?.next, at(71), "an interval counts from the end")
        XCTAssertEqual(finish?.status, .open)
        XCTAssertEqual(finish?.noted, false, "a quiet end writes no feed entry")
    }

    func testFoundFailedAndStoppedGoIntoTheFeed() {
        for outcome in [PeriodicOutcome.found, .failed, .stopped] {
            let finish = PeriodicBook.finish(
                task(run: run(.command)), PeriodicEnd(outcome: outcome, report: "x", at: at(1)),
                zone: zone)
            XCTAssertEqual(finish?.noted, true, "\(outcome)")
        }
    }

    func testStoppedStopsTheRuns() {
        let finish = PeriodicBook.finish(
            task(run: run(.agent)), PeriodicEnd(outcome: .stopped, report: "ответ пришёл", at: at(5)),
            zone: zone)
        XCTAssertEqual(finish?.status, .stopped)
        XCTAssertNil(finish?.next)
    }

    func testARunMayShiftTheNextWithinBounds() {
        let shifted = PeriodicBook.finish(
            task(run: run(.agent)),
            PeriodicEnd(outcome: .nothing, report: "", next: at(600), nextReason: "ждём релиз", at: at(5)),
            zone: zone)
        XCTAssertEqual(shifted?.next, at(600))
        XCTAssertEqual(shifted?.nextReason, "ждём релиз")
        XCTAssertEqual(shifted?.line.nextReason, "ждём релиз")
        // Sooner than a minute: the rule.
        let soon = PeriodicBook.finish(
            task(run: run(.agent)),
            PeriodicEnd(outcome: .nothing, report: "", next: at(5.5), nextReason: "x", at: at(5)),
            zone: zone)
        XCTAssertEqual(soon?.next, at(35))
        XCTAssertNil(soon?.nextReason)
    }

    func testACommandFoundHandsTheRunToASession() {
        let going = task(.commandThenAgent, run: run(.command))
        let end = PeriodicEnd(
            outcome: .found, report: "2 новых issue", next: at(120), nextReason: "по выходным реже",
            at: at(3))
        guard case .handOver(let begin, let report)? = PeriodicBook.commandEnded(going, end, world(3)) else {
            return XCTFail("no hand-over")
        }
        XCTAssertEqual(begin.run.phase, .launching)
        XCTAssertEqual(begin.run.phaseStarted, at(3))
        XCTAssertEqual(begin.run.started, at(0), "the run keeps its start")
        XCTAssertEqual(report, PeriodicCommandReport(
            report: "2 новых issue", next: "2026-12-13T05:00:00+00:00", reason: "по выходным реже"))
        guard case .handOver(let waiting, _)? = PeriodicBook.commandEnded(going, end, world(3, window: false)) else {
            return XCTFail("no hand-over")
        }
        XCTAssertEqual(waiting.run.phase, .waiting)
    }

    func testACommandOfCommandThenAgentFindingNothingEnds() {
        let going = task(.commandThenAgent, run: run(.command))
        let end = PeriodicEnd(outcome: .nothing, report: "тихо", at: at(3))
        guard case .finish(let finish)? = PeriodicBook.commandEnded(going, end, world(3)) else {
            return XCTFail("no finish")
        }
        XCTAssertEqual(finish.next, at(33))
        XCTAssertNil(PeriodicBook.commandEnded(task(.agent, run: run(.agent)), end, world(3)))
    }

    func testTheSessionsShiftBeatsTheCommandsAndALapsedShiftIsDropped() {
        let report = PeriodicCommandReport(
            report: "r", next: "2026-12-13T05:00:00+00:00", reason: "команда")
        let handed = task(.commandThenAgent, run: run(.agent), report: report)
        let session = PeriodicBook.finish(
            handed, PeriodicEnd(outcome: .nothing, report: "", next: at(300), nextReason: "сессия", at: at(10)),
            zone: zone)
        XCTAssertEqual(session?.next, at(300))
        XCTAssertEqual(session?.nextReason, "сессия")
        let command = PeriodicBook.finish(
            handed, PeriodicEnd(outcome: .nothing, report: "", at: at(10)), zone: zone)
        XCTAssertEqual(command?.next, at(120))
        XCTAssertEqual(command?.nextReason, "команда")
        XCTAssertEqual(command?.lapsedShift, false)
        // The session waited for the owner past the command's shift.
        let lapsed = PeriodicBook.finish(
            handed, PeriodicEnd(outcome: .nothing, report: "", at: at(200)), zone: zone)
        XCTAssertEqual(lapsed?.next, at(230))
        XCTAssertNil(lapsed?.nextReason)
        XCTAssertEqual(lapsed?.lapsedShift, true)
    }

    func testNoRunNoFinish() {
        XCTAssertNil(PeriodicBook.finish(task(), PeriodicEnd(outcome: .nothing, report: "", at: at(1)), zone: zone))
    }

    func testATimeOfDayRuleCountsFromTheEndOfACatchUp() {
        var nightly = task(run: run(.command, by: .catchUp, started: 252))
        nightly.rule = .at(hour: 3, minute: 0, days: .week(Set(PeriodicWeekday.allCases)), zone: "UTC")
        let finish = PeriodicBook.finish(
            nightly, PeriodicEnd(outcome: .nothing, report: "", at: at(290)), zone: zone)
        XCTAssertEqual(finish?.next, at(24 * 60))
        XCTAssertEqual(finish?.line.by, .catchUp)
    }

    /// Once a month (task 335): a Mac off over several of its days makes one
    /// missed line and one catch-up, and the rule goes on from its end.
    func testSeveralMonthsMissedAreOneLineAndOneCatchUp() throws {
        func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
        var monthly = task(next: date("2026-11-30T09:00:00Z"))
        monthly.rule = try PeriodicRule.parse("at 09:00 monthly 31", zone: "UTC").get()
        var back = world(0)
        back.now = date("2027-02-10T18:00:00Z")
        let begin = begun(PeriodicBook.tick(monthly, back))
        XCTAssertEqual(begin?.missed?.started, "2026-11-30T09:00:00+00:00")
        XCTAssertEqual(begin?.run.by, .catchUp)
        XCTAssertEqual(begin?.runs, 6, "the line and the run")
        monthly.run = begin?.run
        let end = PeriodicEnd(outcome: .nothing, report: "", at: date("2027-02-10T18:05:00Z"))
        XCTAssertEqual(
            PeriodicBook.finish(monthly, end, zone: zone)?.next, date("2027-02-28T09:00:00Z"))
        // Let go on after a pause, it waits for its day.
        XCTAssertEqual(
            PeriodicBook.resume(monthly, now: date("2027-03-31T09:00:01Z")), date("2027-04-30T09:00:00Z"))
    }

    func testAHeaderReadsAsATask() {
        let doc = TrackerFormat.parse("""
            ---
            title: Почта
            status: open
            rule: every 15m
            runner: agent
            runs: 3
            ---
            """)
        XCTAssertEqual(PeriodicTask(doc, number: 7), PeriodicTask(
            number: 7, status: .open, rule: .every(seconds: 900), next: nil, runner: .agent, runs: 3))
        XCTAssertNil(PeriodicTask(TrackerFormat.parse("---\ntitle: A\nstatus: open\n---\n"), number: 1))
    }
}
