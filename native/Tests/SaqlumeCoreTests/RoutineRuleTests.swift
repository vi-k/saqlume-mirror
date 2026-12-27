import Foundation
import XCTest
@testable import SaqlumeCore

final class RoutineRuleTests: XCTestCase {
    private func rule(_ text: String, zone: String? = nil) -> RoutineRule {
        guard case .success(let rule) = RoutineRule.parse(text, zone: zone) else {
            XCTFail("\(text) refused")
            return .every(seconds: 0)
        }
        return rule
    }

    private func refused(_ text: String, zone: String? = nil) -> RoutineRuleError? {
        if case .failure(let error) = RoutineRule.parse(text, zone: zone) { return error }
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

    /// How often a new rule may run is the owner's to say: one written before
    /// reads all the same.
    func testARuleIsReadHoweverOftenItRuns() {
        XCTAssertEqual(rule("every 1m"), .every(seconds: 60))
        XCTAssertEqual(rule("every 4m").isMoreOften(than: 300), true)
        XCTAssertEqual(rule("every 5m").isMoreOften(than: 300), false)
        XCTAssertEqual(rule("at 09:00 daily", zone: "UTC").isMoreOften(than: 86_400), false)
    }

    func testRefusesWhatIsNoRule() {
        XCTAssertEqual(refused("every 0m"), .unreadable)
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
        // A run over before the second 02:30 is not followed by another.
        XCTAssertEqual(berlin.next(after: date("2026-10-25T00:41:00Z")), date("2026-10-26T01:30:00Z"))
    }

    func testTheClocksGoingForwardTakeTheFirstMomentAfterTheGap() {
        // Berlin skips 02:00–03:00 on 2026-03-29: 02:30 does not happen.
        let berlin = rule("at 02:30 daily", zone: "Europe/Berlin")
        XCTAssertEqual(berlin.next(after: date("2026-03-28T23:00:00Z")), date("2026-03-29T01:00:00Z"))
    }

    // MARK: - Once a month (task 335)

    /// The runs of [text] one after another, each ended [minutes] after it
    /// began, the first after [start]: [count] of them.
    private func runs(
        _ text: String, zone: String = "UTC", after start: String, _ count: Int, minutes: Double = 10
    ) -> [Date] {
        let rule = rule(text, zone: zone)
        var ended = date(start)
        return (0..<count).map { _ in
            let next = rule.next(after: ended)!
            ended = next.addingTimeInterval(minutes * 60)
            return next
        }
    }

    func testADayOfTheMonthReadsAndIsWrittenBack() {
        for text in ["at 09:00 monthly 1", "at 23:59 monthly 15", "at 00:00 monthly 31"] {
            XCTAssertEqual(rule(text, zone: "UTC").text, text)
        }
        XCTAssertEqual(rule("  at 09:00  monthly  05 ", zone: "UTC").text, "at 09:00 monthly 5")
        XCTAssertEqual(rule("at 09:00 monthly 1", zone: "Asia/Almaty").zone, "Asia/Almaty")
        XCTAssertEqual(refused("at 09:00 monthly 1"), .noZone)
        XCTAssertEqual(refused("at 09:00 monthly 1", zone: "Mars/Olympus"), .unknownZone)
    }

    func testADayNoMonthHasIsRefusedByItsOwnCode() {
        for day in ["0", "32", "99", "-1", "+5", "1.5", "1,15", "1-5", "last", "015", "\u{0665}", "", "1 15"] {
            XCTAssertEqual(
                refused("at 09:00 monthly \(day)", zone: "UTC")?.rawValue, "routine_rule_bad_month_day", day)
        }
        XCTAssertEqual(refused("at 9:00 monthly 1", zone: "UTC"), .unreadable)
        XCTAssertEqual(refused("monthly 1 09:00", zone: "UTC"), .unreadable)
        XCTAssertEqual(refused("at 09:00 mon 1", zone: "UTC"), .unreadable)
    }

    func testADayOfTheMonthBeforeAndAfterItsTimeToday() {
        let monthly = rule("at 09:00 monthly 15", zone: "UTC")
        XCTAssertEqual(monthly.next(after: date("2026-12-15T08:59:59Z")), date("2026-12-15T09:00:00Z"))
        XCTAssertEqual(monthly.next(after: date("2026-12-15T09:00:00Z")), date("2027-01-15T09:00:00Z"))
        XCTAssertEqual(monthly.next(after: date("2026-12-16T00:00:00Z")), date("2027-01-15T09:00:00Z"))
    }

    func testAMonthWithoutTheDayRunsOnItsLastOne() {
        XCTAssertEqual(
            runs("at 09:00 monthly 31", after: "2026-12-31T10:00:00Z", 12),
            ["01-31", "02-28", "03-31", "04-30", "05-31", "06-30", "07-31", "08-31", "09-30", "10-31", "11-30", "12-31"]
                .map { date("2027-\($0)T09:00:00Z") })
        XCTAssertEqual(
            runs("at 09:00 monthly 30", after: "2027-01-01T00:00:00Z", 4),
            ["01-30", "02-28", "03-30", "04-30"].map { date("2027-\($0)T09:00:00Z") })
        // 2028 is a leap year, 2100 is none.
        XCTAssertEqual(
            runs("at 09:00 monthly 29", after: "2028-01-30T00:00:00Z", 2),
            ["02-29", "03-29"].map { date("2028-\($0)T09:00:00Z") })
        XCTAssertEqual(
            runs("at 09:00 monthly 31", after: "2028-02-01T00:00:00Z", 1), [date("2028-02-29T09:00:00Z")])
        XCTAssertEqual(
            runs("at 09:00 monthly 29", after: "2100-02-01T00:00:00Z", 2),
            ["02-28", "03-29"].map { date("2100-\($0)T09:00:00Z") })
    }

    func testADayOfTheMonthIsInItsZone() {
        // The 1st at 03:00 in Almaty (UTC+5) is the last day before in UTC.
        XCTAssertEqual(
            runs("at 03:00 monthly 1", zone: "Asia/Almaty", after: "2026-12-13T12:00:00Z", 2),
            [date("2026-12-31T22:00:00Z"), date("2027-01-31T22:00:00Z")])
        XCTAssertEqual(
            runs("at 23:30 monthly 31", zone: "America/New_York", after: "2027-02-01T12:00:00Z", 2),
            [date("2027-03-01T04:30:00Z"), date("2027-04-01T03:30:00Z")])
    }

    func testADayOfTheMonthOnAChangeOfClocks() {
        // Berlin has 02:30 twice on 2026-10-25 and none on 2026-03-29: one
        // run each, on the first of the two and right after the gap.
        XCTAssertEqual(
            runs("at 02:30 monthly 25", zone: "Europe/Berlin", after: "2026-10-01T00:00:00Z", 2),
            [date("2026-10-25T00:30:00Z"), date("2026-11-25T01:30:00Z")])
        XCTAssertEqual(
            runs("at 02:30 monthly 29", zone: "Europe/Berlin", after: "2026-03-01T00:00:00Z", 2),
            [date("2026-03-29T01:00:00Z"), date("2026-04-29T00:30:00Z")])
    }

    /// A gap that ends the day takes the run into the first moment of the
    /// next one: Nuuk skips 23:00–24:00 on Saturday 2030-03-30. The month,
    /// and the week of a day of the week, still has its run.
    func testAGapOverMidnightSkipsNoRun() {
        XCTAssertEqual(
            runs("at 23:30 monthly 30", zone: "America/Nuuk", after: "2030-03-01T12:00:00Z", 2),
            [date("2030-03-31T01:00:00Z"), date("2030-05-01T00:30:00Z")])
        XCTAssertEqual(
            runs("at 23:30 sat", zone: "America/Nuuk", after: "2030-03-28T12:00:00Z", 2),
            [date("2030-03-31T01:00:00Z"), date("2030-04-07T00:30:00Z")])
    }

    func testAShiftIsBetweenAMinuteAndNinetyDays() {
        let now = date("2026-12-13T21:00:00Z")
        XCTAssertFalse(RoutineRule.shiftAllowed(now.addingTimeInterval(59), now: now))
        XCTAssertTrue(RoutineRule.shiftAllowed(now.addingTimeInterval(60), now: now))
        XCTAssertTrue(RoutineRule.shiftAllowed(now.addingTimeInterval(90 * 86_400), now: now))
        XCTAssertFalse(RoutineRule.shiftAllowed(now.addingTimeInterval(90 * 86_400 + 1), now: now))
        XCTAssertFalse(RoutineRule.shiftAllowed(now.addingTimeInterval(-3600), now: now))
        // After the run of 15 December the next, on 15 January, moves on by
        // two days (task 335, review round 1).
        XCTAssertTrue(RoutineRule.shiftAllowed(date("2027-01-17T09:00:00Z"), now: date("2026-12-15T09:05:00Z")))
    }
}
