import Foundation
import XCTest
@testable import SaqlumeCore

/// What saqlume asks claude and codex themselves (task 385) beside what the
/// sessions say: one entry per login, and an old answer never over a newer
/// one. See `docs/records/2026-12-22-rate-limit-polling-design.md`.
final class RateLimitPollTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_798_000_000)
    private var reset: Date { start.addingTimeInterval(3 * 86_400) }

    private func week(_ percent: Double, shift: TimeInterval = 0) -> [RateLimitWindowKind: RateLimitWindow] {
        [.sevenDay: RateLimitWindow(usedPercentage: percent, resetsAt: reset.addingTimeInterval(shift))]
    }

    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    private func polled(_ seconds: TimeInterval, fable: Double = 3) -> PolledLimits {
        PolledLimits(
            at: at(seconds), models: [.init(name: "Fable", usedPercentage: fable, resetsAt: reset)])
    }

    /// A login no session ever spoke for has its numbers from the poll alone.
    func testAPollMakesTheEntryOfALoginNeverHeard() {
        var book = RateLimitBook()
        XCTAssertEqual(book.apply(poll: week(23), polled: polled(0), accountSlot: "c2"), .changed)
        XCTAssertEqual(book.entries, [
            LoginRateLimits(accountSlot: "c2", windows: week(23), receivedAt: start, polled: polled(0)),
        ])
    }

    func testAPollTakesALowerNumberAndDropsAWindowItDoesNotSay() {
        var book = RateLimitBook()
        var before = week(98)
        before[.fiveHour] = RateLimitWindow(usedPercentage: 40, resetsAt: at(3_600))
        _ = book.apply(accountSlot: "c1", windows: before, receivedAt: start)
        XCTAssertEqual(book.apply(poll: week(0), polled: polled(10), accountSlot: "c1"), .changed)
        XCTAssertEqual(book.entries.first?.windows, week(0))
        XCTAssertEqual(book.entries.first?.receivedAt, at(10))
    }

    /// A login nothing is spent on keeps its number: the poll moves when it
    /// was last known right, not when it changed.
    func testAPollThatConfirmsMovesOnlyTheCheck() {
        var book = RateLimitBook()
        _ = book.apply(accountSlot: "c1", windows: week(58), receivedAt: start)
        XCTAssertEqual(book.apply(poll: week(58), polled: polled(840), accountSlot: "c1"), .checked)
        XCTAssertEqual(book.entries.first?.receivedAt, start)
        XCTAssertEqual(book.entries.first?.checkedAt, at(840))
    }

    /// A session's numbers said after the poll was asked are the newer ones,
    /// the lower number of a plan changed meanwhile too.
    func testASessionsNumbersNewerThanTheAskingStay() {
        var book = RateLimitBook()
        _ = book.apply(accountSlot: "c1", windows: week(98), receivedAt: start)
        _ = book.apply(
            accountSlot: "c1", windows: week(0), receivedAt: at(11), source: .newNumbers(session: "s"))
        XCTAssertEqual(book.apply(poll: week(98), polled: polled(10), accountSlot: "c1"), .checked)
        XCTAssertEqual(book.entries.first?.windows, week(0))
        XCTAssertEqual(book.entries.first?.checkedAt, at(11))
        XCTAssertEqual(book.entries.first?.polled, polled(10))
    }

    func testASessionsWordSaidBeforeTheAskingAndHeardAfterTheAnswerIsLeftOut() {
        var book = RateLimitBook()
        _ = book.apply(poll: week(30), polled: polled(10), accountSlot: "c1")
        for source in [RateLimitBook.Source.newNumbers(session: "s"), .newContext(session: "s")] {
            XCTAssertEqual(
                book.apply(accountSlot: "c1", windows: week(29), receivedAt: at(9), source: source), .confirmed)
        }
        XCTAssertEqual(book.entries.first?.windows, week(30))
    }

    func testASessionsNewNumbersAfterAPollAreTaken() {
        var book = RateLimitBook()
        _ = book.apply(poll: week(30), polled: polled(0), accountSlot: "c1")
        XCTAssertEqual(
            book.apply(
                accountSlot: "c1", windows: week(31), receivedAt: at(5), source: .newNumbers(session: "s")),
            .changed)
        XCTAssertEqual(book.entries.first?.windows, week(31))
        XCTAssertEqual(book.entries.first?.checkedAt, at(5))
        XCTAssertEqual(book.entries.first?.polled, polled(0))
    }

    /// An idle session's first word after a restart of the helper may be hours
    /// old; the larger number of it does not come back over a poll's.
    func testAFirstWordAfterAPollLeavesItsWindows() {
        var book = RateLimitBook()
        _ = book.apply(poll: week(0), polled: polled(0), accountSlot: "c2")
        var old = week(98)
        old[.fiveHour] = RateLimitWindow(usedPercentage: 90, resetsAt: at(3_600))
        XCTAssertEqual(book.apply(accountSlot: "c2", windows: old, receivedAt: at(900)), .confirmed)
        XCTAssertEqual(book.entries.first?.windows, week(0))
        XCTAssertEqual(book.entries.first?.checkedAt, start)

        XCTAssertEqual(book.apply(accountSlot: "c2", windows: week(98), receivedAt: at(901)), .changed)
    }

    func testAFirstWordOfALaterResetIsTakenAfterAPoll() {
        var book = RateLimitBook()
        _ = book.apply(poll: week(100), polled: polled(0), accountSlot: "c1")
        let next = week(2, shift: 7 * 86_400)
        XCTAssertEqual(book.apply(accountSlot: "c1", windows: next, receivedAt: at(60)), .changed)
        XCTAssertEqual(book.entries.first?.windows, next)
    }

    /// 0% with no date is a window not begun: a session that has begun it
    /// says its reset, an idle one still says the window gone by.
    func testAWindowNotBegunYieldsOnlyToOneRunning() {
        var book = RateLimitBook()
        let idle: [RateLimitWindowKind: RateLimitWindow] = [
            .fiveHour: RateLimitWindow(usedPercentage: 0, resetsAt: nil),
        ]
        _ = book.apply(poll: idle, polled: polled(0), accountSlot: "c3")
        func five(_ percent: Double, _ resetsAt: Date) -> [RateLimitWindowKind: RateLimitWindow] {
            [.fiveHour: RateLimitWindow(usedPercentage: percent, resetsAt: resetsAt)]
        }
        XCTAssertEqual(book.apply(accountSlot: "c3", windows: five(80, at(-60)), receivedAt: at(5)), .confirmed)
        XCTAssertEqual(book.entries.first?.windows, idle)
        XCTAssertEqual(book.apply(accountSlot: "c3", windows: five(1, at(18_000)), receivedAt: at(6)), .changed)
        XCTAssertEqual(book.entries.first?.windows, five(1, at(18_000)))
    }

    /// The context alone changed: the numbers are of the answer's start, which
    /// may be before the poll.
    func testAContextAloneWaitsAfterAPoll() {
        var book = RateLimitBook()
        _ = book.apply(poll: week(30), polled: polled(0), accountSlot: "c1")
        let source = RateLimitBook.Source.newContext(session: "s")
        XCTAssertEqual(
            book.apply(accountSlot: "c1", windows: week(29), receivedAt: at(120), source: source), .confirmed)
        XCTAssertEqual(
            book.apply(accountSlot: "c1", windows: week(31), receivedAt: at(121), source: source), .changed)
    }

    /// A session at work confirms with every message; the check moves by the
    /// minute, so that not each is written and published.
    func testAnAnswerOfTheSameNumbersMovesTheCheckByTheMinute() {
        var book = RateLimitBook()
        let source = RateLimitBook.Source.newContext(session: "s")
        _ = book.apply(accountSlot: "c1", windows: week(5), receivedAt: start)
        XCTAssertEqual(
            book.apply(accountSlot: "c1", windows: week(5), receivedAt: at(59), source: source), .confirmed)
        XCTAssertEqual(
            book.apply(accountSlot: "c1", windows: week(5), receivedAt: at(60), source: source), .checked)
        XCTAssertEqual(book.entries.first?.checkedAt, at(60))
        XCTAssertEqual(book.apply(accountSlot: "c1", windows: week(5), receivedAt: at(300)), .confirmed)
        XCTAssertEqual(book.entries.first?.checkedAt, at(60))
    }

    // MARK: - Codex

    func testCodexTakesAPollAsALaterRequest() throws {
        var book = CodexRateLimitBook()
        _ = book.apply(.init(windows: week(34), at: start))
        XCTAssertEqual(book.apply(poll: week(34), polled: polled(840)), .checked)
        XCTAssertEqual(book.entry?.receivedAt, start)
        XCTAssertEqual(book.entry?.checkedAt, at(840))

        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("saqlume-codex-poll-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("codex-limits.json")
        try book.save(to: url)
        var read = CodexRateLimitBook.load(from: url)
        XCTAssertEqual(read.entry, book.entry)

        // A thread writes a request from before the poll after the restart.
        XCTAssertEqual(read.apply(.init(windows: week(33), at: at(600))), .confirmed)
        XCTAssertEqual(read.entry?.windows, week(34))
        XCTAssertEqual(read.apply(.init(windows: week(35), at: at(900))), .changed)
        XCTAssertEqual(read.entry?.polled, polled(840))
    }

    func testACodexRequestLaterThanTheAskingKeepsItsWindows() {
        var book = CodexRateLimitBook()
        _ = book.apply(.init(windows: week(35), at: at(11)))
        XCTAssertEqual(book.apply(poll: week(34), polled: polled(10)), .checked)
        XCTAssertEqual(book.entry?.windows, week(35))
        XCTAssertEqual(book.entry?.polled, polled(10))
    }

    /// A codex file an older helper wrote has no check: its last change is it.
    func testAnOlderCodexFileIsRead() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("saqlume-codex-old-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(#"{"receivedAt":1798000000,"sevenDay":{"resetsAt":1798259200,"usedPercentage":34}}"#.utf8)
            .write(to: url)
        let entry = CodexRateLimitBook.load(from: url).entry
        XCTAssertEqual(entry, LoginRateLimits(accountSlot: nil, windows: week(34), receivedAt: start))
        XCTAssertEqual(entry?.checkedAt, start)
    }

    // MARK: - The review's wait

    func testASpentWindowNotBegunHoldsNoReview() {
        let limits = LoginRateLimits(
            accountSlot: nil, windows: [.fiveHour: RateLimitWindow(usedPercentage: 100, resetsAt: nil)],
            receivedAt: start)
        XCTAssertNil(ReviewBook.backAt(limits, now: start))
    }
}
