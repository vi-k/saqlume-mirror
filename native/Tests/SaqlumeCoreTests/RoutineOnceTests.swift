import Foundation
import XCTest
@testable import SaqlumeCore

/// A rule of one run (task 393, part 1 of
/// `docs/records/2026-12-16-routines-design.md`): how it reads, when it runs
/// and how its run ends.
final class RoutineOnceTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    private let t0 = ISO8601DateFormatter().date(from: "2026-12-13T03:00:00Z")!

    private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    private func rule(_ text: String, zone: String? = "UTC") -> RoutineRule? {
        try? RoutineRule.parse(text, zone: zone).get()
    }

    private func refused(_ text: String, zone: String? = "UTC") -> RoutineRuleError? {
        if case .failure(let error) = RoutineRule.parse(text, zone: zone) { return error }
        return nil
    }

    // MARK: - The rule

    func testReadsAndWritesAMoment() throws {
        let read = try XCTUnwrap(rule("once 2026-12-20 09:00", zone: "Asia/Almaty"))
        XCTAssertTrue(read.isOnce)
        XCTAssertEqual(read.text, "once 2026-12-20 09:00")
        XCTAssertEqual(read.zone, "Asia/Almaty")
        XCTAssertEqual(read.onceMoment, date("2026-12-20T04:00:00Z"))
        XCTAssertEqual(rule("  once   2026-01-02   00:05 ")?.text, "once 2026-01-02 00:05")
        XCTAssertFalse(try XCTUnwrap(rule("every 2h")).isOnce)
        XCTAssertNil(rule("every 2h")?.onceMoment)
    }

    func testRefusesWhatIsNoMoment() {
        XCTAssertEqual(refused("once 2026-12-20 09:00", zone: nil), .noZone)
        XCTAssertEqual(refused("once 2026-12-20 09:00", zone: ""), .noZone)
        XCTAssertEqual(refused("once 2026-12-20 09:00", zone: "Mars/Olympus"), .unknownZone)
        for text in [
            "once", "once 2026-12-20", "once 2026-12-20 9:00", "once 2026-12-20 24:00",
            "once 2026-02-30 09:00", "once 2026-04-31 09:00", "once 2026-13-01 09:00",
            "once 2026-00-10 09:00", "once 2026-1-01 09:00", "once 26-01-01 09:00",
            "once 2026-01-01 09:00 daily", "once +026-01-01 09:00",
        ] {
            XCTAssertEqual(refused(text), .unreadable, text)
        }
        XCTAssertNotNil(rule("once 2028-02-29 09:00"), "a leap day")
        XCTAssertEqual(refused("once 2027-02-29 09:00"), .unreadable)
    }

    func testItsNextIsItsMomentWhileAhead() throws {
        let once = try XCTUnwrap(rule("once 2026-12-13 03:30"))
        XCTAssertEqual(once.next(after: at(0)), at(30))
        XCTAssertNil(once.next(after: at(30)), "at its moment it is due, not ahead")
        XCTAssertNil(once.next(after: at(31)))
        XCTAssertFalse(once.isPast(now: at(29)))
        XCTAssertTrue(once.isPast(now: at(30)))
        // The other rules always have a next.
        XCTAssertEqual(try XCTUnwrap(rule("every 30m")).next(after: at(0)), at(30))
        XCTAssertFalse(try XCTUnwrap(rule("every 30m")).isPast(now: at(100)))
    }

    func testTheClockOfItsZoneDecidesAsForATimeOfDay() throws {
        // 02:30 is skipped on 2026-03-08 in New York: the first moment after
        // the gap, 03:00 EDT.
        let spring = try XCTUnwrap(rule("once 2026-03-08 02:30", zone: "America/New_York"))
        XCTAssertEqual(spring.onceMoment, date("2026-03-08T07:00:00Z"))
        // 01:30 comes twice on 2026-11-01: the first, EDT.
        let autumn = try XCTUnwrap(rule("once 2026-11-01 01:30", zone: "America/New_York"))
        XCTAssertEqual(autumn.onceMoment, date("2026-11-01T05:30:00Z"))
    }

    func testSettingsRefuseAMomentNotAfterNow() {
        func settings(_ rule: String) -> RoutineSettings {
            RoutineSettings(rule: rule, zone: "UTC", runner: .command, command: "x")
        }
        XCTAssertEqual(settings("once 2026-12-13 03:00").pastRefusal(now: at(0)), "routine_rule_past")
        XCTAssertEqual(settings("once 2026-12-13 02:00").pastRefusal(now: at(0)), "routine_rule_past")
        XCTAssertNil(settings("once 2026-12-13 03:01").pastRefusal(now: at(0.5)), "no minute's margin")
        XCTAssertNil(settings("every 30m").pastRefusal(now: at(0)))
        XCTAssertNil(settings("once 2026-12-13 03:00").refusal, "a past moment is a rule all the same")
        // No zone said: the Mac's, as for a time of day.
        XCTAssertEqual(
            RoutineSettings(rule: "once 2026-12-20 09:00", runner: .command, command: "x").zone,
            TimeZone.current.identifier)
    }

    // MARK: - The schedule

    private let once = RoutineRule.once(
        RoutineWallTime(year: 2026, month: 12, day: 13, hour: 3, minute: 0), zone: "UTC")

    private func task(
        status: RoutineStatus = .open, next: Date? = nil, run: RoutineRunState? = nil,
        report: RoutineCommandReport? = nil, runs: Int = 0
    ) -> RoutineTask {
        RoutineTask(
            key: .of("check"), status: status, rule: once, next: next, runner: .command, run: run, runReport: report,
            runs: runs)
    }

    private func world(_ minutes: Double) -> RoutineWorld {
        RoutineWorld(now: at(minutes), zone: utc, windowOpen: true, ownsCommand: true)
    }

    private func going(by: RoutineTrigger = .schedule) -> RoutineRunState {
        RoutineRunState(id: "7-1", by: by, due: t0, started: t0, phase: .command, phaseStarted: t0)
    }

    private func end(
        _ outcome: RoutineOutcome, why: String? = nil, next: Date? = nil, reason: String? = nil
    ) -> RoutineEnd {
        RoutineEnd(outcome: outcome, report: "r", why: why, next: next, nextReason: reason, at: at(5))
    }

    func testANextIsArmedOnlyWhileTheMomentIsAhead() {
        XCTAssertEqual(RoutineBook.tick(task(), world(-10)), .arm(t0))
        XCTAssertEqual(RoutineBook.tick(task(), world(1)), .none, "passed with no next: nothing to run")
    }

    func testItRunsAtItsMomentAndLateAsACatchUp() {
        guard case .begin(let begin) = RoutineBook.tick(task(next: t0), world(0.5)) else {
            return XCTFail("no run")
        }
        XCTAssertEqual(begin.run.by, .schedule)
        XCTAssertNil(begin.missed)
        // The Mac slept through it: missed, and the one run after.
        guard case .begin(let late) = RoutineBook.tick(task(next: t0), world(60)) else {
            return XCTFail("no catch-up")
        }
        XCTAssertEqual(late.run.by, .catchUp)
        XCTAssertEqual(late.missed?.outcome, .missed)
    }

    func testAMomentWaitingForAllowIsKept() {
        var world = world(5)
        world.awaitsAllow = true
        world.printMatches = false
        XCTAssertEqual(RoutineBook.tick(task(next: t0), world), .none, "no new moment: it is the rule")
        // A rule that repeats moves on as before.
        var repeating = task(next: t0)
        repeating.rule = .every(seconds: 1800)
        XCTAssertEqual(RoutineBook.tick(repeating, world), .arm(at(35)))
    }

    // The review of task 393, finding 4: the owner's Allow late is no
    // missed run of a helper that was down.
    func testAMomentAllowedLateRunsAsACatchUpWithNoMissedLine() {
        var allowed = world(10)
        allowed.allowedAfterWaiting = true
        guard case .begin(let late) = RoutineBook.tick(task(next: t0), allowed) else {
            return XCTFail("no run")
        }
        XCTAssertEqual(late.run.by, .catchUp)
        XCTAssertNil(late.missed, "the helper was up: nothing was missed")
        XCTAssertEqual(late.runs, 1)
        // A repeating rule has moved on meanwhile: the flag is no matter.
        var repeating = task(next: t0)
        repeating.rule = .every(seconds: 1800)
        guard case .begin(let other) = RoutineBook.tick(repeating, allowed) else { return XCTFail("no run") }
        XCTAssertEqual(other.missed?.outcome, .missed)
    }

    func testNothingFoundClosesItAndAnyOtherEndStopsIt() {
        let running = task(next: t0, run: going(), runs: 1)
        let nothing = RoutineBook.finish(running, end(.nothing), zone: utc)
        XCTAssertEqual(nothing?.status, .done)
        XCTAssertNil(nothing?.next)
        XCTAssertNil(nothing?.nextReason)
        XCTAssertEqual(nothing?.noted, false)
        for (outcome, why) in [
            (RoutineOutcome.found, nil), (.failed, "exit 1"), (.stopped, nil), (.nothing, "stopped by owner"),
        ] {
            let ended = RoutineBook.finish(running, end(outcome, why: why), zone: utc)
            XCTAssertEqual(ended?.status, .stopped, "\(outcome) \(why ?? "")")
            XCTAssertNil(ended?.next)
        }
        // Run now of a stopped one: the same.
        let again = task(status: .stopped, run: going(by: .owner), runs: 1)
        XCTAssertEqual(RoutineBook.finish(again, end(.nothing), zone: utc)?.status, .done)
        XCTAssertEqual(RoutineBook.finish(again, end(.found), zone: utc)?.status, .stopped)
    }

    func testTheOutcomeWinsOverAPausePressedDuringTheRun() {
        let paused = task(status: .paused, run: going(), runs: 1)
        XCTAssertEqual(RoutineBook.finish(paused, end(.nothing), zone: utc)?.status, .done)
        XCTAssertEqual(RoutineBook.finish(paused, end(.found), zone: utc)?.status, .stopped)
        // Closed meanwhile stays closed.
        let closed = task(status: .dropped, run: going(), runs: 1)
        XCTAssertEqual(RoutineBook.finish(closed, end(.found), zone: utc)?.status, .dropped)
    }

    func testANextTheRunAskedForIsShownNotTaken() {
        let running = task(next: t0, run: going(), runs: 1)
        let asked = RoutineBook.finish(running, end(.found, next: at(120), reason: "PR ещё открыт"), zone: utc)
        XCTAssertNil(asked?.next)
        XCTAssertEqual(asked?.status, .stopped)
        XCTAssertEqual(asked?.line.next, RoutineFormat.stamp(at(120), zone: utc))
        XCTAssertEqual(asked?.line.nextReason, "PR ещё открыт")
        // The feed says the ask, not taken, for the owner (the review of
        // task 393, finding 5), and with no reason too.
        XCTAssertEqual(
            asked.flatMap { RoutineDesk.note($0, denied: false) }?.text,
            "run 7-1 found: r\nthe run asked to run again at \(RoutineFormat.stamp(at(120), zone: utc)): PR ещё открыт")
        let bare = RoutineBook.finish(running, end(.found, next: at(120)), zone: utc)
        XCTAssertEqual(
            bare.flatMap { RoutineDesk.note($0, denied: false) }?.text,
            "run 7-1 found: r\nthe run asked to run again at \(RoutineFormat.stamp(at(120), zone: utc))")
        // A repeating rule's next is taken, and its feed says nothing of it.
        var repeating = running
        repeating.rule = .every(seconds: 1800)
        let taken = RoutineBook.finish(repeating, end(.found, next: at(120), reason: "PR"), zone: utc)
        XCTAssertEqual(taken.flatMap { RoutineDesk.note($0, denied: false) }?.text, "run 7-1 found: r")
        // A command's `next:`, handed to the session.
        let handed = task(
            next: t0, run: going(), report: RoutineCommandReport(report: "x", next: "2026-12-14T03:00:00Z", reason: "завтра"),
            runs: 1)
        let fromCommand = RoutineBook.finish(handed, end(.nothing), zone: utc)
        XCTAssertEqual(fromCommand?.status, .done)
        XCTAssertNil(fromCommand?.next)
        XCTAssertEqual(fromCommand?.line.next, "2026-12-14T03:00:00Z")
        XCTAssertEqual(fromCommand?.line.nextReason, "завтра")
    }

    func testAnInterruptionIsNoOutcome() {
        // By the schedule: the run waits for the next idle spell, open.
        let scheduled = task(next: t0, run: going(), runs: 1)
        let waits = RoutineBook.interrupted(scheduled, why: .ownerBack, history: [], at: at(5), zone: utc)
        XCTAssertEqual(waits?.status, .open)
        XCTAssertNil(waits?.next)
        XCTAssertEqual(waits?.then?.run.phase, .away)
        XCTAssertEqual(waits?.then?.run.due, t0)
        // By the owner's word before the moment: it waits for its moment.
        var early = task(next: at(60), run: going(by: .owner), runs: 1)
        let back = RoutineBook.interrupted(early, why: .ownerBack, history: [], at: at(5), zone: utc)
        XCTAssertEqual(back?.status, .open)
        XCTAssertEqual(back?.next, at(60))
        XCTAssertNil(back?.then)
        // Of a stopped one: stopped still.
        early.status = .stopped
        early.next = nil
        let stopped = RoutineBook.interrupted(early, why: .ownerBack, history: [], at: at(5), zone: utc)
        XCTAssertEqual(stopped?.status, .stopped)
        XCTAssertNil(stopped?.next)
    }

    func testResumeRunsAPausedOneAtItsMomentOrNow() {
        XCTAssertEqual(RoutineBook.resume(task(status: .paused), now: at(-10)), t0)
        XCTAssertEqual(RoutineBook.resume(task(status: .paused), now: at(10)), at(10), "the pause put it off")
        XCTAssertNil(RoutineBook.resume(task(status: .stopped), now: at(-10)), "it ran: a new moment only")
    }
}
