import Foundation
import XCTest
@testable import SaqlumeCore

/// What a tick does with a routine on events, and how its runs end (task 383,
/// section 5 of the design).
final class RoutineBookEventTests: XCTestCase {
    private let zone = TimeZone(identifier: "UTC")!
    private let t0 = ISO8601DateFormatter().date(from: "2027-01-02T03:00:00Z")!

    private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    private func task(
        _ runner: RoutineRunner = .command, status: RoutineStatus = .open, next: Date? = nil,
        run: RoutineRunState? = nil, _ change: (inout RoutineEventFacts) -> Void = { _ in }
    ) throws -> RoutineTask {
        let rule = try RoutineRule.parse("on low_power_mode:began,ended", zone: nil).get()
        var task = RoutineTask(
            key: .of("mail"), status: status, rule: rule, next: next, runner: runner, limit: 3600, run: run, runs: 4)
        var facts = RoutineEventFacts(apart: 1800)
        change(&facts)
        task.events = facts
        return task
    }

    private func world(_ minutes: Double, window: Bool = true, print: Bool = true) -> RoutineWorld {
        RoutineWorld(now: at(minutes), zone: zone, windowOpen: window, printMatches: print)
    }

    private func begun(_ step: RoutineStep) -> RoutineBegin? {
        if case let .begin(begin) = step { return begin }
        XCTFail("not a begin: \(step)")
        return nil
    }

    private func run(_ phase: RoutinePhase = .command, by: RoutineTrigger = .event) -> RoutineRunState {
        RoutineRunState(id: "mail-4", by: by, due: at(0), started: at(0), phase: phase, phaseStarted: at(0))
    }

    private func end(_ outcome: RoutineOutcome, why: String? = nil, next: Date? = nil) -> RoutineEnd {
        RoutineEnd(outcome: outcome, report: "", why: why, next: next, at: at(10))
    }

    // MARK: - Starting

    func testWithNothingToWaitForItNeitherRunsNorIsArmed() throws {
        XCTAssertEqual(RoutineBook.tick(try task(), world(0)), .none)
    }

    func testAnEventStartsItAtOnce() throws {
        let begin = begun(RoutineBook.tick(try task { $0.first = at(0) }, world(0.1)))
        XCTAssertEqual(begin?.run.id, "mail-5")
        XCTAssertEqual(begin?.run.by, .event)
        XCTAssertEqual(begin?.run.due, at(0))
        XCTAssertEqual(begin?.run.phase, .command)
        XCTAssertNil(begin?.missed)
    }

    func testAnEventLongWaitingMissesNothing() throws {
        let begin = begun(RoutineBook.tick(try task { $0.first = at(0) }, world(600)))
        XCTAssertEqual(begin?.run.by, .event)
        XCTAssertNil(begin?.missed)
    }

    func testItKeepsApartFromTheLastRun() throws {
        let task = try task {
            $0.first = at(5)
            $0.lastEnded = at(0)
        }
        XCTAssertEqual(RoutineBook.tick(task, world(29)), .none)
        XCTAssertEqual(begun(RoutineBook.tick(task, world(30)))?.run.by, .event)
        // A clock set back: the end is ahead, and nothing is waited for.
        XCTAssertNotNil(begun(RoutineBook.tick(task, world(-5))))
    }

    func testPausedOrNotAllowedItDoesNotStart() throws {
        for status in [RoutineStatus.paused, .stopped, .done] {
            XCTAssertEqual(RoutineBook.tick(try task(status: status) { $0.first = at(0) }, world(1)), .none)
        }
        var asks = world(1, print: false)
        asks.awaitsAllow = true
        XCTAssertEqual(RoutineBook.tick(try task { $0.first = at(0) }, asks), .none)
    }

    func testTheGateShutItOpensAndWaits() throws {
        var task = try task { $0.first = at(0) }
        task.whenAway = true
        var here = world(1)
        here.away = .ownerHere
        let begin = begun(RoutineBook.tick(task, here))
        XCTAssertEqual(begin?.run.phase, .away)
        XCTAssertEqual(begin?.run.by, .event)
    }

    func testAnAgentWithNoWindowWaitsAndMissesNothing() throws {
        let begin = begun(RoutineBook.tick(try task(.agent) { $0.first = at(0) }, world(1, window: false)))
        XCTAssertEqual(begin?.run.phase, .waiting)
        let later = begun(RoutineBook.tick(try task(.agent, run: run(.waiting)), world(300)))
        XCTAssertEqual(later?.run.by, .event)
        XCTAssertNil(later?.missed)
    }

    // MARK: - Ends

    func testAnEndArmsNothing() throws {
        let finish = RoutineBook.finish(try task(run: run()), end(.found), zone: zone)
        XCTAssertEqual(finish?.status, .open)
        XCTAssertNil(finish?.next)
        XCTAssertNil(finish?.attempt)
    }

    func testAShiftTheRunAskedForIsKept() throws {
        let finish = RoutineBook.finish(try task(run: run()), end(.nothing, next: at(60)), zone: zone)
        XCTAssertEqual(finish?.next, at(60))
        let begin = begun(RoutineBook.tick(try task(next: at(60)), world(60)))
        XCTAssertEqual(begin?.run.by, .schedule)
        // An event before it does not wait for it.
        XCTAssertEqual(begun(RoutineBook.tick(try task(next: at(60)) { $0.first = at(20) }, world(20)))?.run.by, .event)
    }

    func testAFailureIsTriedOnceMore() throws {
        var going = try task(run: run())
        let first = RoutineBook.finish(going, end(.failed, why: "exit 1"), zone: zone)
        XCTAssertEqual(first?.attempt, 2)
        XCTAssertEqual(first?.next, at(40), "after the interval")
        var waits = try task(next: at(40))
        waits.attempt = 2
        XCTAssertNil(begun(RoutineBook.tick(waits, world(400)))?.missed, "late, it is the same try")
        going.attempt = 2
        let second = RoutineBook.finish(going, end(.failed, why: "exit 1"), zone: zone)
        XCTAssertNil(second?.attempt)
        XCTAssertNil(second?.next)
    }

    /// What a failed one asked for is no reason for a third (review of task
    /// 383, finding 1).
    func testASecondFailureArmsNothingItAskedFor() throws {
        var going = try task(run: run())
        going.attempt = 2
        let asked = RoutineBook.finish(going, end(.failed, why: "exit 1", next: at(60)), zone: zone)
        XCTAssertEqual(asked?.status, .open)
        XCTAssertNil(asked?.next)
        XCTAssertNil(asked?.line.next)
        XCTAssertEqual(
            RoutineBook.finish(going, end(.found, next: at(60)), zone: zone)?.next, at(60), "it did not fail")
    }

    /// The second try begins by its moment and not by the event (finding 13).
    func testASecondTryWaitingForTheWindowMissesNothing() throws {
        var waits = try task(.agent, run: run(.waiting, by: .schedule))
        waits.attempt = 2
        let begin = begun(RoutineBook.tick(waits, world(300)))
        XCTAssertEqual(begin?.run.phase, .launching)
        XCTAssertEqual(begin?.run.by, .schedule)
        XCTAssertNil(begin?.missed)
        XCTAssertEqual(begin?.runs, 4)
    }

    /// The owner came back and opened the window: the session is for while
    /// they are away (finding 2).
    func testASessionThatWaitedForTheWindowWaitsForTheGateToo() throws {
        var here = world(5)
        here.away = .ownerHere
        var waits = try task(.agent, run: run(.waiting))
        XCTAssertEqual(begun(RoutineBook.tick(waits, here))?.run.phase, .launching, "on no condition")
        waits.whenAway = true
        let begin = begun(RoutineBook.tick(waits, here))
        XCTAssertEqual(begin?.run.phase, .away)
        XCTAssertEqual(begin?.run.id, "mail-4")
        XCTAssertEqual(begin?.runs, 4)
        var gone = world(5)
        gone.away = nil
        XCTAssertEqual(begun(RoutineBook.tick(waits, gone))?.run.phase, .launching)
        // The owner's own word is no wait for an idle spell.
        waits.run = run(.waiting, by: .owner)
        XCTAssertEqual(begun(RoutineBook.tick(waits, here))?.run.phase, .launching)
        // Its command did its part while they were away.
        var second = try task(.commandThenAgent, run: run(.waiting))
        second.whenAway = true
        XCTAssertEqual(begun(RoutineBook.tick(second, here))?.run.phase, .launching)
    }

    func testWhatTheOwnerDidIsNotTriedAgain() throws {
        for why in [RoutineWhy.commandChanged, .closedByOwner] {
            XCTAssertNil(RoutineBook.finish(try task(run: run()), end(.failed, why: why.rawValue), zone: zone)?.attempt)
        }
        var byHand = try task(run: run(by: .owner))
        XCTAssertNil(RoutineBook.finish(byHand, end(.failed, why: "exit 1"), zone: zone)?.attempt)
        byHand.taken = RoutineRunEvents(events: [event(0)])
        XCTAssertEqual(
            RoutineBook.finish(byHand, end(.failed, why: "exit 1"), zone: zone)?.attempt, 2, "it took what waited")
    }

    func testAnInterruptedRunKeepsItsTry() throws {
        var going = try task(run: run())
        going.attempt = 2
        let finish = RoutineBook.interrupted(going, why: .yielded, history: [], at: at(1), zone: zone)
        XCTAssertEqual(finish?.attempt, 2)
        XCTAssertEqual(finish?.then?.run.by, .event)
    }

    // MARK: - A circle

    func testTenRunsOfItsOwnMakingPauseIt() throws {
        func linked(_ streak: Int, _ minutes: Double = 31) throws -> RoutineStep {
            RoutineBook.tick(
                try task {
                    $0.first = at(1)
                    $0.lastEnded = at(0)
                    $0.isLinked = true
                    $0.streak = streak
                }, world(minutes))
        }
        XCTAssertNotNil(begun(try linked(9)))
        guard case let .halt(halt) = try linked(10) else { return XCTFail("no pause") }
        XCTAssertEqual(halt.finish.status, .paused)
        XCTAssertEqual(halt.finish.line.why, RoutineWhy.eventLoop.rawValue)
        XCTAssertEqual(halt.finish.line.outcome, .stopped)
        XCTAssertEqual(halt.finish.line.id, "mail-5")
        XCTAssertEqual(halt.begin.runs, 5)
        XCTAssertEqual(try linked(10, 5), .none, "not before its turn")
        // Ten in a row, and this one is none of the last run's doing.
        XCTAssertNotNil(begun(RoutineBook.tick(
            try task {
                $0.first = at(20)
                $0.lastEnded = at(0)
                $0.streak = 10
            }, world(31))))
    }

    // MARK: - The line

    private func event(_ minutes: Double) -> RoutineEvent {
        RoutineEvent(id: "e\(minutes)", kind: "low_power_mode", moment: .began, at: at(minutes))
    }

    func testTheLineSaysWhatTheRunWasFor() throws {
        var going = try task(run: run())
        going.taken = RoutineRunEvents(events: [event(0)])
        let one = RoutineBook.finish(going, end(.found), zone: zone)?.line
        XCTAssertEqual(
            one?.events, [RoutineLineEvent(kind: "low_power_mode", moment: .began, at: "2027-01-02T03:00:00+00:00")])
        XCTAssertNil(one?.eventsMore)
        going.taken = RoutineRunEvents(events: (0..<12).map { event(Double($0)) }, dropped: 3)
        let many = try XCTUnwrap(RoutineBook.finish(going, end(.found), zone: zone)?.line)
        XCTAssertEqual(many.events?.count, 10)
        XCTAssertEqual(many.events?.last?.at, "2027-01-02T03:11:00+00:00")
        XCTAssertEqual(many.eventsMore, 5)
        XCTAssertEqual(RoutineRunLine(written: many.written), many)
    }

    func testWhatBeganAndIsOverSaysSo() throws {
        var began = event(0)
        began.source = "low_power_mode@1"
        var stands = event(1)
        stands.source = "low_power_mode@2"
        guard case let .object(told) = RoutineRunEvents(events: [began, stands], dropped: 1)
            .told(notOver: ["low_power_mode@2"]), case let .array(list)? = told["events"]
        else { return XCTFail("no list") }
        XCTAssertEqual(told["dropped"], .number(1))
        let over = list.map { event -> Bool in
            guard case let .object(fields) = event else { return false }
            return fields["over"] == .bool(true)
        }
        XCTAssertEqual(over, [true, false])
    }
}
