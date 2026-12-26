import Foundation
import XCTest
@testable import SaqlumeCore

/// A rule with no moment (task 522, part 2 of
/// `docs/records/2026-12-26-manual-routine-design.md`): it reads as one word,
/// never runs by itself, and no end of its run changes it.
final class RoutineManualTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    private let t0 = ISO8601DateFormatter().date(from: "2026-12-13T03:00:00Z")!

    private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    private func task(
        _ runner: RoutineRunner = .command, status: RoutineStatus = .open, next: Date? = nil,
        run: RoutineRunState? = nil
    ) -> RoutineTask {
        RoutineTask(key: .of("serve"), status: status, rule: .manual, next: next, runner: runner, run: run, runs: 4)
    }

    private func world(_ minutes: Double) -> RoutineWorld {
        RoutineWorld(now: at(minutes), zone: utc, windowOpen: true, ownsCommand: true)
    }

    private func run(_ phase: RoutinePhase = .command, by: RoutineTrigger = .owner) -> RoutineRunState {
        RoutineRunState(id: "serve-4", by: by, due: at(0), started: at(0), phase: phase, phaseStarted: at(0))
    }

    func testReadsAsOneWord() throws {
        let rule = try RoutineRule.parse(" manual ", zone: "Asia/Almaty").get()
        XCTAssertTrue(rule.isManual)
        XCTAssertFalse(rule.isOnce)
        XCTAssertEqual(rule.text, "manual")
        XCTAssertNil(rule.zone, "a rule with no moment keeps no zone")
        XCTAssertNil(rule.next(after: at(0)))
        XCTAssertFalse(rule.isPast(now: at(0)))
        for text in ["manual daily", "manual 09:00", "Manual"] {
            XCTAssertEqual(RoutineRule.parse(text, zone: "UTC"), .failure(.unreadable), text)
        }
    }

    func testATickNeitherSetsNorStartsARun() {
        XCTAssertEqual(RoutineBook.tick(task(), world(0)), .none)
        XCTAssertEqual(RoutineBook.tick(task(next: at(-60)), world(0)), .none, "a next left in the file by hand")
        XCTAssertNil(RoutineBook.resume(task(status: .paused), now: at(0)))
    }

    func testTheOwnersPressStartsARun() {
        guard case let .begin(begin)? = RoutineBook.startNow(task(), by: .owner, world(0)) else {
            return XCTFail("no run")
        }
        XCTAssertEqual(begin.run.id, "serve-5")
        XCTAssertEqual(begin.run.phase, .command)
        XCTAssertNil(begin.missed)
    }

    func testNoEndChangesIt() throws {
        for outcome in [RoutineOutcome.nothing, .found, .stopped, .failed] {
            let end = RoutineEnd(
                outcome: outcome, report: "", next: at(120), nextReason: "later", at: at(5))
            let finish = try XCTUnwrap(RoutineBook.finish(task(run: run()), end, zone: utc))
            XCTAssertEqual(finish.status, .open, "\(outcome)")
            XCTAssertNil(finish.next)
            XCTAssertNil(finish.nextReason)
            XCTAssertTrue(finish.askedOnce, "what it asked for stays in its line")
            XCTAssertEqual(finish.line.next, "2026-12-13T05:00:00+00:00")
            XCTAssertEqual(finish.line.nextReason, "later")
        }
    }

    /// The fifth review of the design, finding 1.
    func testAnAgentThatWaitedForTheWindowMissedNothing() {
        let waiting = task(.agent, run: run(.waiting, by: .trigger))
        guard case let .begin(begin) = RoutineBook.tick(waiting, world(60)) else { return XCTFail("no launch") }
        XCTAssertNil(begin.missed)
        XCTAssertEqual(begin.runs, 4)
        XCTAssertEqual(begin.run.by, .trigger)
        XCTAssertEqual(begin.run.phase, .launching)
    }
}
