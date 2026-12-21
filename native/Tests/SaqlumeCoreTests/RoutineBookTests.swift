import Foundation
import XCTest
@testable import SaqlumeCore

final class RoutineBookTests: XCTestCase {
    private let zone = TimeZone(identifier: "UTC")!
    private let t0 = ISO8601DateFormatter().date(from: "2026-12-13T03:00:00Z")!

    private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    private func task(
        _ runner: RoutineRunner = .command, status: RoutineStatus = .open,
        next: Date? = nil, run: RoutineRunState? = nil, report: RoutineCommandReport? = nil,
        runs: Int = 4, limit: Int = 3600
    ) -> RoutineTask {
        RoutineTask(
            key: .of("mail"), status: status, rule: .every(seconds: 1800), next: next ?? t0,
            runner: runner, limit: limit, run: run, runReport: report, runs: runs)
    }

    private func world(
        _ minutes: Double, window: Bool = true, woke: Double? = nil, print: Bool = true,
        owns: Bool = true, session: RoutineSessionFacts? = nil
    ) -> RoutineWorld {
        RoutineWorld(
            now: at(minutes), zone: zone, windowOpen: window, wokeAt: woke.map(at),
            printMatches: print, ownsCommand: owns, session: session)
    }

    private func run(
        _ phase: RoutinePhase, by: RoutineTrigger = .schedule, due: Double = 0,
        started: Double = 0, phaseStarted: Double = 0
    ) -> RoutineRunState {
        RoutineRunState(
            id: "mail-5", by: by, due: at(due), started: at(started), phase: phase,
            phaseStarted: at(phaseStarted))
    }

    private func begun(_ step: RoutineStep) -> RoutineBegin? {
        if case .begin(let begin) = step { return begin }
        XCTFail("not a begin: \(step)")
        return nil
    }

    private func failed(_ step: RoutineStep) -> RoutineFailure? {
        if case .fail(let failure) = step { return failure }
        XCTFail("not a failure: \(step)")
        return nil
    }

    // MARK: - Starting

    func testNothingHappensBeforeTheDueMoment() {
        XCTAssertEqual(RoutineBook.tick(task(next: at(1)), world(0.5)), .none)
    }

    func testAnOpenTaskWithoutANextGetsOne() {
        var open = task()
        open.next = nil
        XCTAssertEqual(RoutineBook.tick(open, world(0)), .arm(at(30)))
    }

    func testAPausedStoppedOrClosedTaskDoesNotStart() {
        for status in [RoutineStatus.paused, .stopped, .done, .dropped] {
            XCTAssertEqual(RoutineBook.tick(task(status: status), world(5)), .none, "\(status)")
        }
    }

    func testACommandStartsAtItsDue() {
        let begin = begun(RoutineBook.tick(task(), world(0.5)))
        XCTAssertEqual(begin?.run, RoutineRunState(
            id: "mail-5", by: .schedule, due: t0, started: at(0.5), phase: .command,
            phaseStarted: at(0.5)))
        XCTAssertEqual(begin?.runs, 5)
        XCTAssertNil(begin?.missed)
        XCTAssertEqual(begun(RoutineBook.tick(task(.commandThenAgent), world(0.5)))?.run.phase, .command)
    }

    func testAnAgentAsksTheWindowOrWaitsForIt() {
        XCTAssertEqual(begun(RoutineBook.tick(task(.agent), world(0.5)))?.run.phase, .launching)
        XCTAssertEqual(
            begun(RoutineBook.tick(task(.agent), world(0.5, window: false)))?.run.phase, .waiting)
    }

    func testACommandChangedPastTheWindowDoesNotRun() {
        let failure = failed(RoutineBook.tick(task(), world(0.5, print: false)))
        XCTAssertEqual(failure?.why, "command changed")
        XCTAssertEqual(failure?.begin.run.id, "mail-5")
        XCTAssertEqual(failure?.begin.runs, 5)
        XCTAssertEqual(failure?.killCommand, false)
        // An agent runs no command: the print does not stop it.
        XCTAssertNotNil(begun(RoutineBook.tick(task(.agent), world(0.5, print: false))))
    }

    // MARK: - Missed runs

    func testADueLongPastIsOneMissedLineThenOneCatchUp() {
        let begin = begun(RoutineBook.tick(task(), world(252, woke: 251.9)))
        XCTAssertEqual(begin?.missed, RoutineRunLine(
            id: "mail-5", started: "2026-12-13T03:00:00+00:00", ended: "2026-12-13T07:12:00+00:00",
            by: .schedule, outcome: .missed, report: "", why: "asleep"))
        XCTAssertEqual(begin?.run.id, "mail-6")
        XCTAssertEqual(begin?.run.by, .catchUp)
        XCTAssertEqual(begin?.run.due, t0)
        XCTAssertEqual(begin?.runs, 6)
    }

    func testAMissNotSeenAsSleepIsTheHelperBeingDown() {
        XCTAssertEqual(begun(RoutineBook.tick(task(), world(10)))?.missed?.why, "helper down")
    }

    func testTwoMinutesLateIsNotMissed() {
        XCTAssertNil(begun(RoutineBook.tick(task(), world(2)))?.missed)
        XCTAssertNotNil(begun(RoutineBook.tick(task(), world(2.1)))?.missed)
    }

    func testAnAgentThatWaitedForTheWindowIsMissedOnce() {
        let waiting = task(.agent, run: run(.waiting))
        XCTAssertEqual(RoutineBook.tick(waiting, world(60, window: false)), .none)
        let begin = begun(RoutineBook.tick(waiting, world(60)))
        XCTAssertEqual(begin?.missed?.why, "window closed")
        XCTAssertEqual(begin?.missed?.id, "mail-5", "the miss takes the next number")
        XCTAssertEqual(begin?.runs, 5)
        XCTAssertEqual(begin?.run.id, "mail-5", "the run keeps its own")
        XCTAssertEqual(begin?.run.by, .catchUp)
        XCTAssertEqual(begin?.run.phase, .launching)
        XCTAssertEqual(begin?.run.phaseStarted, at(60), "the limit counts from the launch")
        // A catch-up already missed is not missed again.
        let caught = task(.agent, run: run(.waiting, by: .catchUp))
        XCTAssertNil(begun(RoutineBook.tick(caught, world(60)))?.missed)
        // A session soon after its due misses nothing.
        XCTAssertNil(begun(RoutineBook.tick(waiting, world(1)))?.missed)
    }

    func testASessionAfterACommandIsNotAMiss() {
        let handed = task(.commandThenAgent, run: run(.waiting, phaseStarted: 1))
        let begin = begun(RoutineBook.tick(handed, world(90)))
        XCTAssertNil(begin?.missed)
        XCTAssertEqual(begin?.run.by, .schedule)
    }

    func testResumingAfterAPauseIsNoMiss() {
        // Paused for five hours: the rule counts from now, the tick waits.
        var paused = task(status: .paused)
        paused.next = nil
        XCTAssertEqual(RoutineBook.tick(paused, world(300)), .none)
        var resumed = paused
        resumed.status = .open
        resumed.next = RoutineBook.resume(paused, now: at(300))
        XCTAssertEqual(resumed.next, at(330))
        XCTAssertEqual(RoutineBook.tick(resumed, world(301)), .none)
    }

    // MARK: - Run now

    func testRunNowStartsOnceAndNotBesideARun() {
        let begin = begun(RoutineBook.startNow(task(next: at(20)), by: .owner, world(1))!)
        XCTAssertEqual(begin?.run.by, .owner)
        XCTAssertEqual(begin?.run.due, at(1))
        // The run written, the due coming in the same minute starts nothing.
        let going = task(run: begin!.run, runs: begin!.runs)
        XCTAssertNil(RoutineBook.startNow(going, by: .trigger, world(1)))
        XCTAssertEqual(RoutineBook.tick(going, world(20.5)), .none)
    }

    func testRunNowGoesOnAPausedTaskNotAClosedOne() {
        XCTAssertNotNil(RoutineBook.startNow(task(status: .paused), by: .owner, world(1)))
        XCTAssertNotNil(RoutineBook.startNow(task(status: .stopped), by: .trigger, world(1)))
        XCTAssertNil(RoutineBook.startNow(task(status: .done), by: .owner, world(1)))
        XCTAssertNil(RoutineBook.startNow(task(status: .dropped), by: .owner, world(1)))
    }

    // MARK: - Limits

    func testACommandPastItsLimitIsKilled() {
        let going = task(run: run(.command, phaseStarted: 1))
        XCTAssertEqual(RoutineBook.tick(going, world(61)), .none)
        let failure = failed(RoutineBook.tick(going, world(61.1)))
        XCTAssertEqual(failure?.why, "timeout")
        XCTAssertEqual(failure?.killCommand, true)
        XCTAssertEqual(failure?.begin.runs, 4, "an ongoing run takes no new number")
    }

    func testACommandANewHelperDidNotStartIsStopped() {
        let failure = failed(RoutineBook.tick(task(run: run(.command)), world(1, owns: false)))
        XCTAssertEqual(failure?.why, "helper restarted")
        XCTAssertEqual(failure?.killCommand, true)
    }

    /// A command that ended while no helper was there (task 357): the run
    /// ended then, and the next is counted from when that is read.
    func testALateReadEndCountsTheNextRunFromNow() {
        let end = RoutineEnd(outcome: .nothing, report: "", at: at(1), now: at(50))
        guard case let .finish(finish)? = RoutineBook.commandEnded(
            task(run: run(.command)), end, world(50))
        else { return XCTFail("the run ends") }
        XCTAssertEqual(finish.line.ended, RoutineFormat.stamp(at(1), zone: zone))
        XCTAssertGreaterThan(finish.next ?? .distantPast, at(50))
    }

    func testAWaitingRunHasNoLimit() {
        XCTAssertEqual(RoutineBook.tick(task(.agent, run: run(.waiting)), world(600, window: false)), .none)
    }

    func testASessionThatDoesNotTakeItsRunFails() {
        let launching = task(.agent, run: run(.launching, phaseStarted: 10))
        XCTAssertEqual(RoutineBook.tick(launching, world(12)), .none)
        let failure = failed(RoutineBook.tick(launching, world(12.1)))
        XCTAssertEqual(failure?.why, "session not started")
        XCTAssertEqual(failure?.endSession, true)
    }

    /// The session is there and its first turn ended with an error: the run
    /// says which at once, not `session not started` two minutes later (task
    /// 366).
    func testAFirstTurnThatFailedEndsTheRunBeforeItIsTaken() {
        let launching = task(.agent, run: run(.launching, phaseStarted: 10))
        func tick(_ turn: RoutineTurnFailure?, _ minutes: Double) -> RoutineStep {
            RoutineBook.tick(
                launching,
                world(minutes, session: RoutineSessionFacts(alive: true, busySeconds: 0, turnFailure: turn)))
        }
        func why(_ turn: RoutineTurnFailure?, _ minutes: Double) -> String? { failed(tick(turn, minutes))?.why }
        XCTAssertEqual(why(.login, 11), "login failed")
        XCTAssertEqual(why(.limit, 11), "agent limit")
        XCTAssertEqual(why(.failed, 11), "turn failed")
        XCTAssertEqual(tick(nil, 11), .none, "it is still on its way")
        XCTAssertEqual(why(nil, 12.1), "run not taken", "it is there, and silent")
        XCTAssertEqual(why(.failed, 12.1), "turn failed", "a late tick says the same")
    }

    // MARK: - The Mac's sleep (task 399)

    private let session = RoutineStartedSession(holder: "claude abc", process: nil, turnFailure: nil)

    private func facts(
        busy: Bool = false, _ turn: RoutineTurnFailure? = nil
    ) -> RoutineSessionFacts {
        RoutineSessionFacts(alive: true, busySeconds: 0, busy: busy, turnFailure: turn, started: session)
    }

    private func nudge(_ kind: RoutineNudge.Kind) -> RoutineStep {
        .nudge(RoutineNudge(run: "mail-5", session: session, kind: kind))
    }

    func testASessionStartsOnlyAfterAMinuteAwake() throws {
        let due = task(.agent)
        XCTAssertEqual(RoutineBook.tick(due, world(5, woke: 4.5)), .none)
        XCTAssertEqual(RoutineBook.tick(due, world(5, window: false, woke: 4.5)), .none)
        let begin = begun(RoutineBook.tick(due, world(5, woke: 4)))
        XCTAssertEqual(begin?.run.phase, .launching)
        XCTAssertEqual(begin?.missed?.why, "asleep")
        XCTAssertEqual(begun(RoutineBook.tick(task(), world(5, woke: 4.9)))?.run.phase, .command, "a command waits for none")
        // One run only: its moment stays till it goes.
        var once = due
        once.rule = try RoutineRule.parse("once 2026-12-13 03:00", zone: "UTC").get()
        XCTAssertEqual(RoutineBook.tick(once, world(5, woke: 4.5)), .none)
        XCTAssertEqual(begun(RoutineBook.tick(once, world(5, woke: 4)))?.run.phase, .launching)
    }

    /// The wait is no lateness: a run due a moment after the Mac woke, or a
    /// minute before, misses nothing.
    func testTheWaitForTheMacToStayAwakeIsNoMiss() {
        XCTAssertNil(begun(RoutineBook.tick(task(.agent), world(2.4, woke: 0.5)))?.missed)
        XCTAssertNil(begun(RoutineBook.tick(task(.agent), world(1.9, woke: -0.1)))?.missed)
        XCTAssertEqual(begun(RoutineBook.tick(task(.agent), world(4.5, woke: 2.5)))?.missed?.why, "asleep")
    }

    func testRunNowStartsItsSessionHoweverShortTheMacIsAwake() {
        for by in [RoutineTrigger.owner, .trigger] {
            XCTAssertEqual(
                begun(RoutineBook.startNow(task(.agent), by: by, world(5, woke: 4.9))!)?.run.phase, .launching)
            let waiting = task(.agent, run: run(.waiting, by: by, started: 4))
            XCTAssertEqual(begun(RoutineBook.tick(waiting, world(5, woke: 4.9)))?.run.phase, .launching)
        }
    }

    func testARunWaitingForTheWindowWaitsForTheMacToStayAwakeToo() {
        let waiting = task(.agent, run: run(.waiting))
        XCTAssertEqual(RoutineBook.tick(waiting, world(1.5, woke: 1)), .none)
        let begin = begun(RoutineBook.tick(waiting, world(2.9, woke: 1)))
        XCTAssertEqual(begin?.run.phase, .launching)
        XCTAssertNil(begin?.missed, "the window was not closed for that long")
        XCTAssertEqual(begun(RoutineBook.tick(waiting, world(60, woke: 58)))?.missed?.why, "window closed")
    }

    func testASessionAfterACommandWaitsForTheMacToStayAwake() {
        func phase(_ by: RoutineTrigger, woke: Double?) -> RoutinePhase? {
            let end = RoutineEnd(outcome: .found, report: "2", at: at(5))
            guard case let .handOver(begin, _)? = RoutineBook.commandEnded(
                task(.commandThenAgent, run: run(.command, by: by)), end, world(5, woke: woke))
            else { return nil }
            return begin.run.phase
        }
        XCTAssertEqual(phase(.schedule, woke: nil), .launching)
        XCTAssertEqual(phase(.schedule, woke: 4.5), .waiting)
        XCTAssertEqual(phase(.owner, woke: 4.5), .launching)
        let handed = task(.commandThenAgent, run: run(.waiting, phaseStarted: 5))
        XCTAssertEqual(RoutineBook.tick(handed, world(5.2, woke: 4.5)), .none)
        XCTAssertEqual(begun(RoutineBook.tick(handed, world(5.5, woke: 4.5)))?.run.phase, .launching)
    }

    /// The morning of 2026-12-17: the Mac slept over a session at its first
    /// turn, and the two minutes were counted through the sleep.
    func testSleepSpendsNoneOfTheTimeToTakeARun() {
        let launching = task(.agent, run: run(.launching))
        XCTAssertEqual(RoutineBook.tick(launching, world(10, woke: 9.9, session: facts(busy: true))), .none)
        XCTAssertEqual(RoutineBook.tick(launching, world(11.9, woke: 9.9, session: facts(busy: true))), .none)
        XCTAssertEqual(
            failed(RoutineBook.tick(launching, world(12, woke: 9.9, session: facts(busy: true))))?.why, "run not taken")
        XCTAssertEqual(failed(RoutineBook.tick(launching, world(12, woke: 9.9)))?.why, "session not started")
    }

    func testASessionThatEndedItsTurnHearsItsFirstWordsAgainOnce() {
        let launching = task(.agent, run: run(.launching))
        func tick(_ minutes: Double, woke: Double? = nil, nudged: Double? = nil, busy: Bool = false) -> RoutineStep {
            var world = world(minutes, woke: woke, session: facts(busy: busy))
            world.nudgedAt = nudged.map(at)
            return RoutineBook.tick(launching, world)
        }
        XCTAssertEqual(tick(0.5), .none, "its turn may be still to begin")
        XCTAssertEqual(tick(1, busy: true), .none)
        XCTAssertEqual(tick(1), nudge(.take))
        XCTAssertEqual(tick(2.9, nudged: 1), .none, "once")
        XCTAssertEqual(failed(tick(3.1, nudged: 1))?.why, "run not taken")
        // A sleep after it lets it be told once more, the Mac awake.
        XCTAssertEqual(tick(10, woke: 9.5, nudged: 1), .none)
        XCTAssertEqual(tick(10.5, woke: 9.5, nudged: 1), nudge(.take))
        XCTAssertEqual(tick(11.5, woke: 9.5, nudged: 10.5), .none)
        XCTAssertEqual(failed(tick(12.6, woke: 9.5, nudged: 10.5))?.why, "run not taken")
        // Words that never went — the window closed, the owner's words in the
        // prompt — are tried for a minute past the patience, and no longer.
        XCTAssertEqual(tick(3), nudge(.take))
        XCTAssertEqual(failed(tick(3.1))?.why, "run not taken")
        XCTAssertEqual(tick(12.5, woke: 9.5, nudged: 1), nudge(.take))
        XCTAssertEqual(failed(tick(12.6, woke: 9.5, nudged: 1))?.why, "run not taken")
        XCTAssertEqual(failed(tick(2.1, busy: true))?.why, "run not taken")
        XCTAssertEqual(failed(RoutineBook.tick(launching, world(2.1)))?.why, "session not started")
    }

    /// A session begun after the Mac woke: no sleep cut its turn, however
    /// soon after the error came.
    func testAnErrorOfATurnBegunAfterTheSleepIsItsOwn() {
        for phase in [RoutinePhase.launching, .agent] {
            let task = task(.agent, run: run(phase, phaseStarted: 1.5))
            let step = RoutineBook.tick(task, world(2.5, woke: 0, session: facts(.failed)))
            XCTAssertEqual(failed(step)?.why, "turn failed", phase.rawValue)
        }
    }

    func testAFirstTurnTheSleepCutIsToldAgainAndAnErrorOfItsOwnIsNot() {
        let launching = task(.agent, run: run(.launching))
        func tick(_ turn: RoutineTurnFailure, _ minutes: Double, woke: Double?, nudged: Double? = nil) -> RoutineStep {
            var world = world(minutes, woke: woke, session: facts(turn))
            world.nudgedAt = nudged.map(at)
            return RoutineBook.tick(launching, world)
        }
        XCTAssertEqual(tick(.failed, 10, woke: 9.5), .none, "the Mac may sleep again")
        XCTAssertEqual(tick(.failed, 10.5, woke: 9.5), nudge(.take))
        XCTAssertEqual(failed(tick(.failed, 11.5, woke: 9.5, nudged: 10.5))?.why, "turn failed")
        XCTAssertEqual(failed(tick(.failed, 1, woke: nil))?.why, "turn failed")
        XCTAssertEqual(failed(tick(.limit, 10, woke: 9.5))?.why, "agent limit")
        XCTAssertEqual(failed(tick(.login, 10, woke: 9.5))?.why, "login failed")
    }

    func testATurnOfARunTakenCutBySleepGoesOn() {
        let agent = task(.agent, run: run(.agent))
        func tick(
            _ turn: RoutineTurnFailure?, _ minutes: Double, woke: Double?, nudged: Double? = nil,
            seen: Double? = nil
        ) -> RoutineStep {
            var world = world(minutes, woke: woke, session: facts(turn))
            world.session?.failedAt = seen.map(at)
            world.nudgedAt = nudged.map(at)
            return RoutineBook.tick(agent, world)
        }
        XCTAssertEqual(tick(.failed, 20, woke: 19.5), .none)
        XCTAssertEqual(tick(.failed, 20.5, woke: 19.5), nudge(.goOn))
        XCTAssertEqual(tick(.failed, 25.5, woke: 19.5), nudge(.goOn), "a request is repeated for minutes")
        XCTAssertEqual(tick(.failed, 90, woke: 19.5, seen: 21), nudge(.goOn), "the words did not go till now")
        XCTAssertEqual(failed(tick(.failed, 25.6, woke: 19.5))?.why, "turn failed", "an error of its own")
        XCTAssertEqual(failed(tick(.failed, 21.5, woke: 19.5, nudged: 20.5))?.why, "turn failed")
        XCTAssertEqual(tick(.failed, 31, woke: 30, nudged: 20.5), nudge(.goOn), "once for each sleep")
        XCTAssertEqual(tick(nil, 20.5, woke: 19.5), .none, "a turn over waits for the owner, as before")
        XCTAssertEqual(failed(tick(.limit, 20, woke: 19.5))?.why, "agent limit")
        XCTAssertEqual(failed(tick(.login, 20, woke: 19.5))?.why, "login failed")
    }

    func testASessionSpendsItsLimitOnlyBusy() {
        let agent = task(.agent, run: run(.agent))
        // Nine hours waiting for the owner, fifty busy minutes: it goes on.
        let waited = world(540, session: RoutineSessionFacts(alive: true, busySeconds: 3000))
        XCTAssertEqual(RoutineBook.tick(agent, waited), .none)
        let spent = world(540, session: RoutineSessionFacts(alive: true, busySeconds: 3601))
        let failure = failed(RoutineBook.tick(agent, spent))
        XCTAssertEqual(failure?.why, "timeout")
        XCTAssertEqual(failure?.endSession, true)
        XCTAssertEqual(failure?.killCommand, false)
    }

    func testASessionGoneWithoutFinishingFails() {
        let agent = task(.agent, run: run(.agent))
        let gone = world(5, session: RoutineSessionFacts(alive: false, busySeconds: 10))
        XCTAssertEqual(failed(RoutineBook.tick(agent, gone))?.why, "session gone")
        XCTAssertEqual(failed(RoutineBook.tick(agent, world(5)))?.why, "session gone")
    }

    func testAClaudeTurnThatFailedEndsTheRun() {
        let agent = task(.agent, run: run(.agent))
        let limit = world(5, session: RoutineSessionFacts(alive: true, busySeconds: 10, turnFailure: .limit))
        XCTAssertEqual(failed(RoutineBook.tick(agent, limit))?.why, "agent limit")
        let other = world(5, session: RoutineSessionFacts(alive: true, busySeconds: 10, turnFailure: .failed))
        XCTAssertEqual(failed(RoutineBook.tick(agent, other))?.why, "turn failed")
        XCTAssertEqual(failed(RoutineBook.tick(agent, other))?.endSession, true)
        let login = world(5, session: RoutineSessionFacts(alive: true, busySeconds: 10, turnFailure: .login))
        XCTAssertEqual(failed(RoutineBook.tick(agent, login))?.why, "login failed")
    }

    func testATurnEndedWithoutFinishingWaitsForTheOwner() {
        // Codex sends no failure: its failed turn is an ordinary one.
        let agent = task(.agent, run: run(.agent))
        let idle = world(300, session: RoutineSessionFacts(alive: true, busySeconds: 60))
        XCTAssertEqual(RoutineBook.tick(agent, idle), .none)
    }

    // MARK: - Pause and close while running

    func testAPausedTaskLetsItsRunFinish() {
        let going = task(status: .paused, run: run(.command))
        XCTAssertEqual(RoutineBook.tick(going, world(1)), .none)
        let finish = RoutineBook.finish(going, RoutineEnd(outcome: .nothing, report: "ok", at: at(2)), zone: zone)
        XCTAssertEqual(finish?.status, .paused)
        XCTAssertNil(finish?.next, "a pause has no next")
    }

    func testClosingStopsTheRun() {
        let command = failed(RoutineBook.tick(task(status: .done, run: run(.command)), world(1)))
        XCTAssertEqual(command?.why, "closed by owner")
        XCTAssertEqual(command?.killCommand, true)
        XCTAssertEqual(command?.endSession, false)
        let agent = failed(RoutineBook.tick(task(.agent, status: .dropped, run: run(.agent)), world(1)))
        XCTAssertEqual(agent?.killCommand, false)
        XCTAssertEqual(agent?.endSession, true)
        let closed = RoutineBook.finish(
            task(status: .dropped, run: run(.agent)),
            RoutineEnd(outcome: .failed, report: "", why: "closed by owner", at: at(1)), zone: zone)
        XCTAssertEqual(closed?.status, .dropped)
        XCTAssertNil(closed?.next)
    }

    // MARK: - The end of a run

    func testTheEndWritesItsLineAndTheNextByTheRule() {
        let finish = RoutineBook.finish(
            task(run: run(.command, started: 0.5)),
            RoutineEnd(outcome: .nothing, report: "12 моделей", log: "mail-5", at: at(41)),
            zone: zone)
        XCTAssertEqual(finish?.line, RoutineRunLine(
            id: "mail-5", started: "2026-12-13T03:00:30+00:00", ended: "2026-12-13T03:41:00+00:00",
            by: .schedule, outcome: .nothing, report: "12 моделей", log: "mail-5",
            next: "2026-12-13T04:11:00+00:00"))
        XCTAssertEqual(finish?.next, at(71), "an interval counts from the end")
        XCTAssertEqual(finish?.status, .open)
        XCTAssertEqual(finish?.noted, false, "a quiet end writes no feed entry")
    }

    func testFoundFailedAndStoppedGoIntoTheFeed() {
        for outcome in [RoutineOutcome.found, .failed, .stopped] {
            let finish = RoutineBook.finish(
                task(run: run(.command)), RoutineEnd(outcome: outcome, report: "x", at: at(1)),
                zone: zone)
            XCTAssertEqual(finish?.noted, true, "\(outcome)")
        }
    }

    func testStoppedStopsTheRuns() {
        let finish = RoutineBook.finish(
            task(run: run(.agent)), RoutineEnd(outcome: .stopped, report: "ответ пришёл", at: at(5)),
            zone: zone)
        XCTAssertEqual(finish?.status, .stopped)
        XCTAssertNil(finish?.next)
    }

    func testARunMayShiftTheNextWithinBounds() {
        let shifted = RoutineBook.finish(
            task(run: run(.agent)),
            RoutineEnd(outcome: .nothing, report: "", next: at(600), nextReason: "ждём релиз", at: at(5)),
            zone: zone)
        XCTAssertEqual(shifted?.next, at(600))
        XCTAssertEqual(shifted?.nextReason, "ждём релиз")
        XCTAssertEqual(shifted?.line.nextReason, "ждём релиз")
        // Sooner than a minute: the rule.
        let soon = RoutineBook.finish(
            task(run: run(.agent)),
            RoutineEnd(outcome: .nothing, report: "", next: at(5.5), nextReason: "x", at: at(5)),
            zone: zone)
        XCTAssertEqual(soon?.next, at(35))
        XCTAssertNil(soon?.nextReason)
    }

    func testACommandFoundHandsTheRunToASession() {
        let going = task(.commandThenAgent, run: run(.command))
        let end = RoutineEnd(
            outcome: .found, report: "2 новых issue", next: at(120), nextReason: "по выходным реже",
            at: at(3))
        guard case .handOver(let begin, let report)? = RoutineBook.commandEnded(going, end, world(3)) else {
            return XCTFail("no hand-over")
        }
        XCTAssertEqual(begin.run.phase, .launching)
        XCTAssertEqual(begin.run.phaseStarted, at(3))
        XCTAssertEqual(begin.run.started, at(0), "the run keeps its start")
        XCTAssertEqual(report, RoutineCommandReport(
            report: "2 новых issue", next: "2026-12-13T05:00:00+00:00", reason: "по выходным реже"))
        guard case .handOver(let waiting, _)? = RoutineBook.commandEnded(going, end, world(3, window: false)) else {
            return XCTFail("no hand-over")
        }
        XCTAssertEqual(waiting.run.phase, .waiting)
    }

    func testACommandOfCommandThenAgentFindingNothingEnds() {
        let going = task(.commandThenAgent, run: run(.command))
        let end = RoutineEnd(outcome: .nothing, report: "тихо", at: at(3))
        guard case .finish(let finish)? = RoutineBook.commandEnded(going, end, world(3)) else {
            return XCTFail("no finish")
        }
        XCTAssertEqual(finish.next, at(33))
        XCTAssertNil(RoutineBook.commandEnded(task(.agent, run: run(.agent)), end, world(3)))
    }

    func testTheSessionsShiftBeatsTheCommandsAndALapsedShiftIsDropped() {
        let report = RoutineCommandReport(
            report: "r", next: "2026-12-13T05:00:00+00:00", reason: "команда")
        let handed = task(.commandThenAgent, run: run(.agent), report: report)
        let session = RoutineBook.finish(
            handed, RoutineEnd(outcome: .nothing, report: "", next: at(300), nextReason: "сессия", at: at(10)),
            zone: zone)
        XCTAssertEqual(session?.next, at(300))
        XCTAssertEqual(session?.nextReason, "сессия")
        let command = RoutineBook.finish(
            handed, RoutineEnd(outcome: .nothing, report: "", at: at(10)), zone: zone)
        XCTAssertEqual(command?.next, at(120))
        XCTAssertEqual(command?.nextReason, "команда")
        XCTAssertEqual(command?.lapsedShift, false)
        // The session waited for the owner past the command's shift.
        let lapsed = RoutineBook.finish(
            handed, RoutineEnd(outcome: .nothing, report: "", at: at(200)), zone: zone)
        XCTAssertEqual(lapsed?.next, at(230))
        XCTAssertNil(lapsed?.nextReason)
        XCTAssertEqual(lapsed?.lapsedShift, true)
    }

    func testNoRunNoFinish() {
        XCTAssertNil(RoutineBook.finish(task(), RoutineEnd(outcome: .nothing, report: "", at: at(1)), zone: zone))
    }

    func testATimeOfDayRuleCountsFromTheEndOfACatchUp() {
        var nightly = task(run: run(.command, by: .catchUp, started: 252))
        nightly.rule = .at(hour: 3, minute: 0, days: .week(Set(RoutineWeekday.allCases)), zone: "UTC")
        let finish = RoutineBook.finish(
            nightly, RoutineEnd(outcome: .nothing, report: "", at: at(290)), zone: zone)
        XCTAssertEqual(finish?.next, at(24 * 60))
        XCTAssertEqual(finish?.line.by, .catchUp)
    }

    /// Once a month (task 335): a Mac off over several of its days makes one
    /// missed line and one catch-up, and the rule goes on from its end.
    func testSeveralMonthsMissedAreOneLineAndOneCatchUp() throws {
        func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
        var monthly = task(next: date("2026-11-30T09:00:00Z"))
        monthly.rule = try RoutineRule.parse("at 09:00 monthly 31", zone: "UTC").get()
        var back = world(0)
        back.now = date("2027-02-10T18:00:00Z")
        let begin = begun(RoutineBook.tick(monthly, back))
        XCTAssertEqual(begin?.missed?.started, "2026-11-30T09:00:00+00:00")
        XCTAssertEqual(begin?.run.by, .catchUp)
        XCTAssertEqual(begin?.runs, 6, "the line and the run")
        monthly.run = begin?.run
        let end = RoutineEnd(outcome: .nothing, report: "", at: date("2027-02-10T18:05:00Z"))
        XCTAssertEqual(
            RoutineBook.finish(monthly, end, zone: zone)?.next, date("2027-02-28T09:00:00Z"))
        // Let go on after a pause, it waits for its day.
        XCTAssertEqual(
            RoutineBook.resume(monthly, now: date("2027-03-31T09:00:01Z")), date("2027-04-30T09:00:00Z"))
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
        XCTAssertEqual(RoutineTask(doc, key: .of("check")), RoutineTask(
            key: .of("check"), status: .open, rule: .every(seconds: 900), next: nil, runner: .agent, runs: 3))
        XCTAssertNil(RoutineTask(TrackerFormat.parse("---\ntitle: A\nstatus: open\n---\n"), key: .of("tools")))
    }
}
