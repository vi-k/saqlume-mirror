import Foundation
import XCTest
@testable import SaqlumeCore

/// R1, R6, R7: a task with `when: away` — its due run waits in phase `away`,
/// goes when the gate opens, an interrupted one ends quietly, and its limit
/// counts working time alone.
final class PeriodicBookAwayTests: XCTestCase {
    private let zone = TimeZone(identifier: "UTC")!
    private let t0 = ISO8601DateFormatter().date(from: "2026-12-13T03:00:00Z")!

    private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    private func task(
        _ runner: PeriodicRunner = .command, status: PeriodicStatus = .open, away: Bool = true,
        next: Date? = nil, run: PeriodicRunState? = nil, runs: Int = 4, limit: Int = 3600
    ) -> PeriodicTask {
        var task = PeriodicTask(
            number: 152, status: status, rule: .every(seconds: 1800), next: next ?? t0,
            runner: runner, limit: limit, run: run, runs: runs)
        task.whenAway = away
        return task
    }

    private func world(
        _ minutes: Double, gate: AwayHold? = nil, window: Bool = true, asleep: Bool = false,
        print: Bool = true, owns: Bool = true, seconds: Int? = nil
    ) -> PeriodicWorld {
        var world = PeriodicWorld(
            now: at(minutes), zone: zone, windowOpen: window, asleep: asleep, printMatches: print,
            ownsCommand: owns)
        world.away = gate
        world.commandSeconds = seconds
        return world
    }

    private func run(
        _ phase: PeriodicPhase, by: PeriodicTrigger = .schedule, due: Double = 0,
        started: Double = 0, phaseStarted: Double = 0, id: String = "152-5"
    ) -> PeriodicRunState {
        PeriodicRunState(
            id: id, by: by, due: at(due), started: at(started), phase: phase, phaseStarted: at(phaseStarted))
    }

    private func begun(_ step: PeriodicStep?) -> PeriodicBegin? {
        if case .begin(let begin)? = step { return begin }
        XCTFail("not a begin: \(String(describing: step))")
        return nil
    }

    // MARK: - Waiting

    func testDueWhileTheOwnerIsHereWaitsInPhaseAway() {
        let begin = begun(PeriodicBook.tick(task(), world(0.5, gate: .ownerHere)))
        XCTAssertEqual(begin?.run, run(.away, started: 0.5, phaseStarted: 0.5))
        XCTAssertEqual(begin?.runs, 5)
        XCTAssertNil(begin?.missed)
    }

    /// Once a month (task 335): its day passing while the owner is here keeps
    /// the run waiting, and the next is counted from the end of it.
    func testADayOfTheMonthWaitsForTheOwnerToBeAway() throws {
        func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
        let due = date("2027-01-31T23:00:00Z")
        var monthly = task(next: due)
        monthly.rule = try PeriodicRule.parse("at 23:00 monthly 31", zone: "UTC").get()
        var here = world(0, gate: .ownerHere)
        here.now = due
        monthly.run = begun(PeriodicBook.tick(monthly, here))?.run
        XCTAssertEqual(monthly.run?.phase, .away)
        here.now = date("2027-02-02T12:00:00Z")
        XCTAssertEqual(PeriodicBook.tick(monthly, here), .none)
        here.away = nil
        let begin = begun(PeriodicBook.tick(monthly, here))
        XCTAssertNil(begin?.missed)
        XCTAssertEqual(begin?.run.due, due)
        monthly.run = begin?.run
        let end = PeriodicEnd(outcome: .nothing, report: "", at: date("2027-02-02T13:00:00Z"))
        XCTAssertEqual(
            PeriodicBook.finish(monthly, end, zone: zone)?.next, date("2027-02-28T23:00:00Z"))
    }

    func testDueWhileAwayStartsAtOnceWithoutPhaseAway() {
        XCTAssertEqual(begun(PeriodicBook.tick(task(), world(0.5)))?.run.phase, .command)
        XCTAssertEqual(begun(PeriodicBook.tick(task(.agent), world(0.5)))?.run.phase, .launching)
    }

    func testATaskWithoutTheConditionIgnoresTheGate() {
        XCTAssertEqual(begun(PeriodicBook.tick(task(away: false), world(0.5, gate: .ownerHere)))?.run.phase, .command)
    }

    func testTheGateOpeningStartsTheRunWithANewStart() {
        let waiting = task(run: run(.away, started: 0.5, phaseStarted: 0.5), runs: 5)
        XCTAssertEqual(PeriodicBook.tick(waiting, world(40, gate: .ownerHere)), .none)
        let begin = begun(PeriodicBook.tick(waiting, world(41)))
        XCTAssertEqual(begin?.run, run(.command, started: 41, phaseStarted: 41))
        XCTAssertEqual(begin?.runs, 5, "the same run, no new count")
        XCTAssertNil(begin?.missed)
        // The condition taken off lets it go too.
        XCTAssertEqual(begun(PeriodicBook.tick(task(away: false, run: waiting.run, runs: 5), world(41, gate: .ownerHere)))?.run.phase, .command)
        // An agent leaves for the window's session.
        XCTAssertEqual(begun(PeriodicBook.tick(task(.agent, run: waiting.run, runs: 5), world(41)))?.run.phase, .launching)
        XCTAssertEqual(begun(PeriodicBook.tick(task(.agent, run: waiting.run, runs: 5), world(41, window: false)))?.run.phase, .waiting)
    }

    func testAMissInSleepThenIdleIsOneMissedAndOneCatchUpWaiting() {
        let begin = begun(PeriodicBook.tick(task(), world(200, gate: .ownerHere, asleep: true)))
        XCTAssertEqual(begin?.missed?.outcome, .missed)
        XCTAssertEqual(begin?.missed?.why, PeriodicWhy.asleep.rawValue)
        XCTAssertEqual(begin?.run.by, .catchUp)
        XCTAssertEqual(begin?.run.phase, .away)
        XCTAssertEqual(begin?.runs, 6)
    }

    func testSleepWhileWaitingWritesNoNewLines() {
        let waiting = task(run: run(.away, started: 0.5, phaseStarted: 0.5), runs: 5)
        XCTAssertEqual(PeriodicBook.tick(waiting, world(600, gate: .ownerHere, asleep: true)), .none)
    }

    func testLeavingAwayWithAChangedCommandFails() {
        let waiting = task(run: run(.away, started: 0.5, phaseStarted: 0.5), runs: 5)
        guard case .fail(let failure) = PeriodicBook.tick(waiting, world(41, print: false)) else {
            return XCTFail("not a failure")
        }
        XCTAssertEqual(failure.why, PeriodicWhy.commandChanged.rawValue)
        XCTAssertEqual(failure.begin.run.id, "152-5")
        XCTAssertFalse(failure.killCommand)
        guard case .fail(let owner)? = PeriodicBook.startNow(waiting, by: .owner, world(41, gate: .ownerHere, print: false)) else {
            return XCTFail("not a failure")
        }
        XCTAssertEqual(owner.why, PeriodicWhy.commandChanged.rawValue)
    }

    func testLeavingAwayWaitsForTheOwnersAllow() {
        let waiting = task(run: run(.away, started: 0.5, phaseStarted: 0.5), runs: 5)
        var w = world(41, print: false)
        w.awaitsAllow = true
        XCTAssertEqual(PeriodicBook.tick(waiting, w), .none)
    }

    func testRunNowOnAWaitingRunStartsItWithTheGateShut() {
        let waiting = task(run: run(.away, started: 0.5, phaseStarted: 0.5), runs: 5)
        let begin = begun(PeriodicBook.startNow(waiting, by: .owner, world(10, gate: .ownerHere)))
        XCTAssertEqual(begin?.run.id, "152-5")
        XCTAssertEqual(begin?.run.by, .owner)
        XCTAssertEqual(begin?.run.phase, .command)
        XCTAssertEqual(begin?.runs, 5)
        let going = task(run: begin!.run, runs: 5)
        XCTAssertEqual(PeriodicBook.tick(going, world(11, gate: .ownerHere)), .none)
    }

    func testRunNowIsNotRefusedForAWaitingRun() {
        let waiting = task(run: run(.away, started: 0.5, phaseStarted: 0.5), runs: 5)
        XCTAssertNotNil(PeriodicBook.startNow(waiting, by: .trigger, world(10, gate: .ownerHere)))
        XCTAssertNil(PeriodicBook.startNow(task(run: run(.command)), by: .owner, world(10)))
    }

    // MARK: - Interrupting

    /// The gate is for a start; what a run going does is `AwayPlan`'s.
    func testTheGateStopsNoRunGoing() {
        for hold in [AwayHold.ownerHere, .onBattery, .hot] {
            for by in [PeriodicTrigger.schedule, .catchUp] {
                let going = task(run: run(.command, by: by, started: 1, phaseStarted: 1))
                XCTAssertEqual(PeriodicBook.tick(going, world(5, gate: hold)), .none, "\(hold) \(by)")
            }
        }
        XCTAssertEqual(PeriodicBook.tick(task(run: run(.command, by: .owner)), world(5, gate: .ownerHere)), .none)
        XCTAssertEqual(PeriodicBook.tick(task(run: run(.command, by: .trigger)), world(5, gate: .ownerHere)), .none)
        XCTAssertEqual(PeriodicBook.tick(task(away: false, run: run(.command)), world(5, gate: .ownerHere)), .none)
        var session = world(5, gate: .ownerHere)
        session.session = PeriodicSessionFacts(alive: true, busySeconds: 0)
        XCTAssertEqual(PeriodicBook.tick(task(.commandThenAgent, run: run(.agent)), session), .none)
        XCTAssertEqual(PeriodicBook.tick(task(.commandThenAgent, run: run(.launching)), world(1, gate: .ownerHere)), .none)
    }

    func testAnInterruptionIsAQuietNothingAndTheNextRunWaitsWithTheSameDue() {
        for why in PeriodicInterruption.allCases {
            let going = task(run: run(.command, due: 0, started: 1, phaseStarted: 1), runs: 5)
            let finish = PeriodicBook.interrupted(going, why: why, history: [], at: at(9), zone: zone)
            XCTAssertEqual(finish?.line.outcome, .nothing)
            XCTAssertEqual(finish?.line.why, why.rawValue)
            XCTAssertEqual(finish?.line.interrupted, 1)
            XCTAssertEqual(finish?.line.log, "152-5")
            XCTAssertEqual(finish?.noted, false, "no feed, no banner")
            XCTAssertNil(finish?.next)
            XCTAssertNil(finish?.line.next)
            XCTAssertEqual(finish?.status, .open)
            XCTAssertEqual(finish?.then, PeriodicBegin(
                run: PeriodicRunState(
                    id: "152-6", by: .schedule, due: t0, started: at(9), phase: .away, phaseStarted: at(9)),
                runs: 6, missed: nil))
        }
    }

    func testACatchUpInterruptedWaitsAsACatchUp() {
        let going = task(run: run(.command, by: .catchUp, started: 1, phaseStarted: 1), runs: 5)
        XCTAssertEqual(
            PeriodicBook.interrupted(going, why: .yielded, history: [], at: at(9), zone: zone)?.then?.run.by,
            .catchUp)
    }

    func testAnOwnersRunInterruptedOpensNoWaitAndTheNextIsByTheRule() {
        for by in [PeriodicTrigger.owner, .trigger] {
            let going = task(run: run(.command, by: by, started: 1, phaseStarted: 1), runs: 5)
            let finish = PeriodicBook.interrupted(going, why: .yielded, history: [], at: at(9), zone: zone)
            XCTAssertNil(finish?.then)
            XCTAssertEqual(finish?.next, at(39))
        }
    }

    func testThreeInARowSayThirdAndMissedLinesDoNotBreakTheCount() {
        let going = task(run: run(.command, started: 1, phaseStarted: 1), runs: 5)
        func line(_ id: String, _ outcome: PeriodicOutcome, interrupted: Int? = nil) -> PeriodicRunLine {
            PeriodicRunLine(
                id: id, started: "x", ended: "x", by: .schedule, outcome: outcome, report: "",
                interrupted: interrupted)
        }
        let history = [
            line("152-1", .nothing), line("152-2", .nothing, interrupted: 1),
            line("152-3", .missed), line("152-4", .nothing, interrupted: 2),
        ]
        XCTAssertEqual(
            PeriodicBook.interrupted(going, why: .ownerBack, history: history, at: at(9), zone: zone)?.line.interrupted,
            3)
        XCTAssertEqual(
            PeriodicBook.interrupted(going, why: .ownerBack, history: history + [line("152-5", .nothing)], at: at(9), zone: zone)?.line.interrupted,
            1)
    }

    func testAPausedTaskInterruptedOpensNoWait() {
        let going = task(status: .paused, run: run(.command, started: 1, phaseStarted: 1), runs: 5)
        let finish = PeriodicBook.interrupted(going, why: .ownerBack, history: [], at: at(9), zone: zone)
        XCTAssertNil(finish?.then)
        XCTAssertEqual(finish?.status, .paused)
    }

    // MARK: - The limit

    func testWorkingSecondsDecideTheLimitNotTheWallClock() {
        let going = task(run: run(.command, started: 0, phaseStarted: 0), limit: 3600)
        // Four hours of sleep since the start, ten minutes of work.
        XCTAssertEqual(PeriodicBook.tick(going, world(240, seconds: 600)), .none)
        // A wait for a place longer than the limit is no work either.
        XCTAssertEqual(PeriodicBook.tick(going, world(300, seconds: 30)), .none)
        guard case .fail(let failure) = PeriodicBook.tick(going, world(300, seconds: 3601)) else {
            return XCTFail("not a timeout")
        }
        XCTAssertEqual(failure.why, PeriodicWhy.timeout.rawValue)
        // Without the count, the wall clock, as before.
        guard case .fail = PeriodicBook.tick(going, world(61)) else { return XCTFail("not a timeout") }
    }

    // MARK: - The header

    func testAHeaderWithTheConditionReadsAsATaskThatWaits() {
        let doc = TrackerFormat.parse("---\nstatus: open\nrunner: command\nwhen: away\n---\n")
        XCTAssertEqual(PeriodicTask(doc, number: 1)?.whenAway, true)
        let plain = TrackerFormat.parse("---\nstatus: open\nrunner: command\n---\n")
        XCTAssertEqual(PeriodicTask(plain, number: 1)?.whenAway, false)
    }
}
