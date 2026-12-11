import XCTest

@testable import SaqlumeCore

/// Each Claude Code process says the numbers of its own last answer, so the
/// sessions of one login speak with different ages: an idle one repeats
/// what it heard an hour ago, a fresh one says nothing before its first
/// answer. The book merges them window by window.
final class RateLimitBookTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_764_700_000)
    private let reset = Date(timeIntervalSince1970: 1_764_770_400)

    private func window(_ percent: Double, resetShiftedBy shift: TimeInterval = 0) -> RateLimitWindow {
        RateLimitWindow(usedPercentage: percent, resetsAt: reset.addingTimeInterval(shift))
    }

    func testANewLoginIsAChange() {
        var book = RateLimitBook()
        let outcome = book.apply(
            accountSlot: "c1", windows: [.fiveHour: window(10)], receivedAt: start)
        XCTAssertEqual(outcome, .changed)
        XCTAssertEqual(book.entries.count, 1)
    }

    /// The same numbers again confirm and leave the entry as it was, the
    /// moment of the last change with it.
    func testTheSameNumbersOnlyConfirm() {
        var book = RateLimitBook()
        _ = book.apply(accountSlot: "c1", windows: [.fiveHour: window(10)], receivedAt: start)
        let before = book
        let outcome = book.apply(
            accountSlot: "c1", windows: [.fiveHour: window(10)], receivedAt: start.addingTimeInterval(1))
        XCTAssertEqual(outcome, .confirmed)
        XCTAssertEqual(book, before)
        XCTAssertEqual(book.entries.first?.receivedAt, start)
    }

    /// A session that has not heard a window says nothing of it: what another
    /// session heard stays.
    func testAMissingWindowIsKept() {
        var book = RateLimitBook()
        _ = book.apply(
            accountSlot: "c1", windows: [.fiveHour: window(10), .sevenDay: window(20)],
            receivedAt: start)
        let before = book
        let outcome = book.apply(
            accountSlot: "c1", windows: [.fiveHour: window(10)], receivedAt: start.addingTimeInterval(1))
        XCTAssertEqual(outcome, .confirmed)
        XCTAssertEqual(book, before)
    }

    /// A session before its first answer has no numbers at all: the login
    /// keeps its own, and nothing moves.
    func testAnEmptyReportKeepsTheNumbers() {
        var book = RateLimitBook()
        _ = book.apply(accountSlot: "c1", windows: [.fiveHour: window(10)], receivedAt: start)
        let before = book
        let outcome = book.apply(accountSlot: "c1", windows: [:], receivedAt: start.addingTimeInterval(5))
        XCTAssertEqual(outcome, .confirmed)
        XCTAssertEqual(book, before)
        XCTAssertEqual(book.entries.first?.windows, [.fiveHour: window(10)])
        XCTAssertEqual(book.entries.first?.receivedAt, start)
    }

    /// The moment of an entry is when its numbers last changed. An idle
    /// session saying its old numbers every second leaves it there, so the
    /// numbers do not read as fresh.
    func testAnIdleSessionRepeatingOldNumbersLeavesTheMomentOfTheLastChange() {
        var book = RateLimitBook()
        _ = book.apply(accountSlot: "c1", windows: [.fiveHour: window(40)], receivedAt: start)
        let change = start.addingTimeInterval(10)
        XCTAssertEqual(
            book.apply(accountSlot: "c1", windows: [.fiveHour: window(45)], receivedAt: change),
            .changed)
        XCTAssertEqual(book.entries.first?.receivedAt, change)
        for second in 11...13 {
            XCTAssertEqual(
                book.apply(
                    accountSlot: "c1", windows: [.fiveHour: window(40)],
                    receivedAt: start.addingTimeInterval(Double(second))),
                .confirmed)
        }
        XCTAssertEqual(
            book.entries,
            [LoginRateLimits(accountSlot: "c1", windows: [.fiveHour: window(45)], receivedAt: change)])
    }

    /// A lower number for the same window is a session that has not asked
    /// since: usage does not go down inside a window.
    func testALowerPercentInTheSameWindowIsAStaleSession() {
        var book = RateLimitBook()
        _ = book.apply(accountSlot: "c1", windows: [.fiveHour: window(40)], receivedAt: start)
        let outcome = book.apply(
            accountSlot: "c1", windows: [.fiveHour: window(30)], receivedAt: start.addingTimeInterval(1))
        XCTAssertEqual(outcome, .confirmed)
        XCTAssertEqual(book.entries.first?.windows[.fiveHour], window(40))
        XCTAssertEqual(book.entries.first?.receivedAt, start)
    }

    func testAHigherPercentInTheSameWindowIsAChange() {
        var book = RateLimitBook()
        _ = book.apply(accountSlot: "c1", windows: [.fiveHour: window(40)], receivedAt: start)
        let outcome = book.apply(
            accountSlot: "c1", windows: [.fiveHour: window(41.5)], receivedAt: start.addingTimeInterval(1))
        XCTAssertEqual(outcome, .changed)
        XCTAssertEqual(book.entries.first?.windows[.fiveHour], window(41.5))
        XCTAssertEqual(book.entries.first?.receivedAt, start.addingTimeInterval(1))
    }

    /// Two sessions racing: the one that read the clock first arrives second
    /// and still changes a window the other left out. The login's moment of
    /// change stays the later one — the bar picks the login whose numbers
    /// changed last by it, and it does not run backwards.
    func testAChangeReportedLateDoesNotMoveTheMomentBack() {
        var book = RateLimitBook()
        _ = book.apply(accountSlot: "c1", windows: [.fiveHour: window(40)], receivedAt: start)
        let outcome = book.apply(
            accountSlot: "c1", windows: [.sevenDay: window(12)], receivedAt: start.addingTimeInterval(-5))
        XCTAssertEqual(outcome, .changed)
        XCTAssertEqual(book.entries.first?.windows[.sevenDay], window(12))
        XCTAssertEqual(book.entries.first?.receivedAt, start)
    }

    /// A window that resets five hours before the one on file is the one
    /// before it, from a session idle since then.
    func testAnOlderWindowIsAStaleSession() {
        var book = RateLimitBook()
        _ = book.apply(accountSlot: "c1", windows: [.fiveHour: window(5)], receivedAt: start)
        let outcome = book.apply(
            accountSlot: "c1", windows: [.fiveHour: window(90, resetShiftedBy: -5 * 3_600)],
            receivedAt: start.addingTimeInterval(1))
        XCTAssertEqual(outcome, .confirmed)
        XCTAssertEqual(book.entries.first?.windows[.fiveHour], window(5))
        XCTAssertEqual(book.entries.first?.receivedAt, start)
    }

    /// A window that resets five hours later is the next one: it is taken
    /// whole, its lower number with it.
    func testANewerWindowIsTaken() {
        var book = RateLimitBook()
        _ = book.apply(accountSlot: "c1", windows: [.fiveHour: window(90)], receivedAt: start)
        let newer = window(5, resetShiftedBy: 5 * 3_600)
        let outcome = book.apply(
            accountSlot: "c1", windows: [.fiveHour: newer], receivedAt: start.addingTimeInterval(1))
        XCTAssertEqual(outcome, .changed)
        XCTAssertEqual(book.entries.first?.windows[.fiveHour], newer)
        XCTAssertEqual(book.entries.first?.receivedAt, start.addingTimeInterval(1))
    }

    /// Seconds between two sessions' resets are the same window: an earlier
    /// one with the same number confirms, and the later reset stays.
    func testJitterOfSecondsWithTheSameNumberConfirms() {
        var book = RateLimitBook()
        _ = book.apply(
            accountSlot: "c1", windows: [.fiveHour: window(40, resetShiftedBy: 3)], receivedAt: start)
        let outcome = book.apply(
            accountSlot: "c1", windows: [.fiveHour: window(40)], receivedAt: start.addingTimeInterval(1))
        XCTAssertEqual(outcome, .confirmed)
        XCTAssertEqual(book.entries.first?.windows[.fiveHour], window(40, resetShiftedBy: 3))
        XCTAssertEqual(book.entries.first?.receivedAt, start)
    }

    /// Two sessions whose resets differ by seconds, taking turns: the later
    /// reset is taken once, and from then on each turn confirms.
    func testSessionsTakingTurnsWithJitterChangeOnce() {
        var book = RateLimitBook()
        _ = book.apply(accountSlot: "c1", windows: [.fiveHour: window(40)], receivedAt: start)
        var outcomes: [RateLimitBook.Outcome] = []
        for turn in 1...4 {
            let shift: TimeInterval = turn.isMultiple(of: 2) ? 0 : 3
            outcomes.append(book.apply(
                accountSlot: "c1", windows: [.fiveHour: window(40, resetShiftedBy: shift)],
                receivedAt: start.addingTimeInterval(Double(turn))))
        }
        XCTAssertEqual(outcomes, [.changed, .confirmed, .confirmed, .confirmed])
        XCTAssertEqual(book.entries.first?.windows[.fiveHour], window(40, resetShiftedBy: 3))
        XCTAssertEqual(book.entries.first?.receivedAt, start.addingTimeInterval(1), "the turn that changed it")
    }

    /// Inside the tolerance it is the same window, with the larger number and
    /// the later reset; at the tolerance it is another window.
    func testTheToleranceDividesTheSameWindowFromTheNext() {
        let tolerance = RateLimitBook.sameWindowTolerance
        var book = RateLimitBook()
        _ = book.apply(accountSlot: "c1", windows: [.fiveHour: window(40)], receivedAt: start)
        XCTAssertEqual(
            book.apply(
                accountSlot: "c1", windows: [.fiveHour: window(30, resetShiftedBy: tolerance - 1)],
                receivedAt: start),
            .changed)
        XCTAssertEqual(book.entries.first?.windows[.fiveHour], window(40, resetShiftedBy: tolerance - 1))

        var next = RateLimitBook()
        _ = next.apply(accountSlot: "c1", windows: [.fiveHour: window(40)], receivedAt: start)
        XCTAssertEqual(
            next.apply(
                accountSlot: "c1", windows: [.fiveHour: window(30, resetShiftedBy: tolerance)],
                receivedAt: start),
            .changed)
        XCTAssertEqual(next.entries.first?.windows[.fiveHour], window(30, resetShiftedBy: tolerance))
    }

    func testLoginsAreKeptApart() {
        var book = RateLimitBook()
        _ = book.apply(accountSlot: "c2", windows: [.fiveHour: window(20)], receivedAt: start)
        _ = book.apply(accountSlot: nil, windows: [.fiveHour: window(5)], receivedAt: start)
        _ = book.apply(accountSlot: "c1", windows: [.fiveHour: window(10)], receivedAt: start)
        XCTAssertEqual(book.entries.map(\.accountSlot), [nil, "c1", "c2"])
        let outcome = book.apply(
            accountSlot: "c1", windows: [.fiveHour: window(10)], receivedAt: start)
        XCTAssertEqual(outcome, .confirmed)
        XCTAssertEqual(book.entries[2].windows[.fiveHour]?.usedPercentage, 20)
    }

    /// A word whose context alone changed is held off by another session's
    /// new numbers, its own session's are not, and past `newNumbersHold`
    /// nobody's are: B's 63% stands over A's answer going on, A's late 61%
    /// stands over B's for the hold, then B's word takes it back (task 262).
    func testANewContextWordIsHeldOffByAnotherSessionsNewNumbersForTheHold() {
        var book = RateLimitBook()
        let hold = RateLimitBook.newNumbersHold
        func at(_ second: TimeInterval) -> Date { start.addingTimeInterval(second) }
        _ = book.apply(accountSlot: "c1", windows: [.fiveHour: window(63)], receivedAt: at(0), source: .newNumbers(session: "B"))
        XCTAssertEqual(
            book.apply(accountSlot: "c1", windows: [.fiveHour: window(61)], receivedAt: at(5), source: .newContext(session: "A")),
            .confirmed)
        XCTAssertEqual(
            book.apply(accountSlot: "c1", windows: [.fiveHour: window(61)], receivedAt: at(10), source: .newNumbers(session: "A")),
            .changed, "late numbers are numbers")
        XCTAssertEqual(
            book.apply(accountSlot: "c1", windows: [.fiveHour: window(63)], receivedAt: at(20), source: .newContext(session: "b")),
            .confirmed, "within the hold, ids without case")
        XCTAssertEqual(
            book.apply(accountSlot: "c1", windows: [.fiveHour: window(62)], receivedAt: at(30), source: .newContext(session: "a")),
            .changed, "the setter's own word")
        XCTAssertEqual(
            book.apply(
                accountSlot: "c1", windows: [.fiveHour: window(63)], receivedAt: at(10 + hold + 1),
                source: .newContext(session: "B")),
            .changed, "past the hold")
        XCTAssertEqual(book.entries.first?.windows[.fiveHour], window(63))
    }
}
