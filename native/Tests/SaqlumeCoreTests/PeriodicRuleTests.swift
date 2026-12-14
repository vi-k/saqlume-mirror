import Foundation
import XCTest
@testable import SaqlumeCore

final class PeriodicRuleTests: XCTestCase {
    private func rule(_ text: String, zone: String? = nil) -> PeriodicRule {
        guard case .success(let rule) = PeriodicRule.parse(text, zone: zone) else {
            XCTFail("\(text) refused")
            return .every(seconds: 0)
        }
        return rule
    }

    private func refused(_ text: String, zone: String? = nil) -> PeriodicRuleError? {
        if case .failure(let error) = PeriodicRule.parse(text, zone: zone) { return error }
        return nil
    }

    private func date(_ text: String) -> Date {
        ISO8601DateFormatter().date(from: text)!
    }

    func testReadsIntervals() {
        XCTAssertEqual(rule("every 30m"), .every(seconds: 1800))
        XCTAssertEqual(rule("every 2h"), .every(seconds: 7200))
        XCTAssertEqual(rule("every 1d"), .every(seconds: 86_400))
        XCTAssertEqual(rule("  every   5m "), .every(seconds: 300))
    }

    func testRefusesWhatIsNoRule() {
        XCTAssertEqual(refused("every 4m"), .tooOften)
        XCTAssertEqual(refused("every 0h"), .unreadable)
        XCTAssertEqual(refused("every 2w"), .unreadable)
        XCTAssertEqual(refused("every"), .unreadable)
        XCTAssertEqual(refused(""), .unreadable)
        XCTAssertEqual(refused("hourly"), .unreadable)
        XCTAssertEqual(refused("at 3:00 daily", zone: "UTC"), .unreadable)
        XCTAssertEqual(refused("at 24:00 daily", zone: "UTC"), .unreadable)
        XCTAssertEqual(refused("at 03:60 daily", zone: "UTC"), .unreadable)
        XCTAssertEqual(refused("at 03:00 mon,fun", zone: "UTC"), .unknownDay)
        XCTAssertEqual(refused("at 03:00 daily"), .noZone)
        XCTAssertEqual(refused("at 03:00 daily", zone: "Mars/Olympus"), .unknownZone)
    }

    func testWritesWhatItRead() {
        for text in ["every 30m", "every 2h", "every 3d", "every 90m"] {
            XCTAssertEqual(rule(text).text, text)
        }
        XCTAssertEqual(rule("every 120m").text, "every 2h")
        XCTAssertEqual(rule("at 03:00 daily", zone: "Asia/Almaty").text, "at 03:00 daily")
        // Days in the week's order, whatever order the owner wrote.
        XCTAssertEqual(rule("at 09:30 fri,mon,wed", zone: "UTC").text, "at 09:30 mon,wed,fri")
        XCTAssertEqual(
            rule("at 09:30 mon,tue,wed,thu,fri,sat,sun", zone: "UTC").text, "at 09:30 daily")
        XCTAssertEqual(rule("at 03:00 daily", zone: "Asia/Almaty").zone, "Asia/Almaty")
        XCTAssertNil(rule("every 2h").zone)
    }

    func testAnIntervalCountsFromTheEndOfTheRun() {
        let end = date("2026-12-13T21:41:07Z")
        XCTAssertEqual(rule("every 30m").next(after: end), date("2026-12-13T22:11:07Z"))
    }

    func testATimeOfDayIsTheFirstAfterTheEnd() {
        let nightly = rule("at 03:00 daily", zone: "UTC")
        // Before three: this night; at three or after: the next.
        XCTAssertEqual(nightly.next(after: date("2026-12-13T02:59:00Z")), date("2026-12-13T03:00:00Z"))
        XCTAssertEqual(nightly.next(after: date("2026-12-13T03:00:00Z")), date("2026-12-14T03:00:00Z"))
        XCTAssertEqual(nightly.next(after: date("2026-12-13T03:41:00Z")), date("2026-12-14T03:00:00Z"))
        // Over the year's end.
        XCTAssertEqual(nightly.next(after: date("2026-12-31T23:00:00Z")), date("2027-01-01T03:00:00Z"))
    }

    func testATimeOfDayKeepsToItsDays() {
        // 2026-12-13 is a Sunday.
        let mondays = rule("at 10:00 mon", zone: "UTC")
        XCTAssertEqual(mondays.next(after: date("2026-12-13T12:00:00Z")), date("2026-12-14T10:00:00Z"))
        XCTAssertEqual(mondays.next(after: date("2026-12-14T10:30:00Z")), date("2026-12-21T10:00:00Z"))
        let weekdays = rule("at 09:00 mon,tue,wed,thu,fri", zone: "UTC")
        XCTAssertEqual(weekdays.next(after: date("2026-12-18T09:30:00Z")), date("2026-12-21T09:00:00Z"))
    }

    func testATimeOfDayIsInItsZone() {
        // 03:00 in Almaty (UTC+5) is 22:00 UTC the day before.
        let almaty = rule("at 03:00 daily", zone: "Asia/Almaty")
        XCTAssertEqual(almaty.next(after: date("2026-12-13T12:00:00Z")), date("2026-12-13T22:00:00Z"))
    }

    func testTheClocksGoingBackTakeTheFirstOfTheTwoHours() {
        // Berlin goes back at 03:00 CEST on 2026-10-25: 02:30 happens twice,
        // first at 00:30 UTC, then at 01:30 UTC.
        let berlin = rule("at 02:30 daily", zone: "Europe/Berlin")
        XCTAssertEqual(berlin.next(after: date("2026-10-24T23:00:00Z")), date("2026-10-25T00:30:00Z"))
    }

    func testTheClocksGoingForwardTakeTheFirstMomentAfterTheGap() {
        // Berlin skips 02:00–03:00 on 2026-03-29: 02:30 does not happen.
        let berlin = rule("at 02:30 daily", zone: "Europe/Berlin")
        XCTAssertEqual(berlin.next(after: date("2026-03-28T23:00:00Z")), date("2026-03-29T01:00:00Z"))
    }

    func testAShiftIsBetweenAMinuteAndThirtyDays() {
        let now = date("2026-12-13T21:00:00Z")
        XCTAssertFalse(PeriodicRule.shiftAllowed(now.addingTimeInterval(59), now: now))
        XCTAssertTrue(PeriodicRule.shiftAllowed(now.addingTimeInterval(60), now: now))
        XCTAssertTrue(PeriodicRule.shiftAllowed(now.addingTimeInterval(30 * 86_400), now: now))
        XCTAssertFalse(PeriodicRule.shiftAllowed(now.addingTimeInterval(30 * 86_400 + 1), now: now))
        XCTAssertFalse(PeriodicRule.shiftAllowed(now.addingTimeInterval(-3600), now: now))
    }
}
