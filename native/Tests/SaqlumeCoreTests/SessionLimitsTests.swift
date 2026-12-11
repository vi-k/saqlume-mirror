import Foundation
import XCTest

@testable import SaqlumeCore

/// A session's word of its login's limits, against its own last word: a
/// new answer's numbers, an idle repeat, or the first word of a session
/// (task 262).
final class SessionLimitsTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_764_700_000)
    private let reset = Date(timeIntervalSince1970: 1_764_770_400)
    private let session = "8F6C2D1E-5B4A-4C3D-9E8F-7A6B5C4D3E2F"

    private func windows(_ fiveHour: Double?, _ sevenDay: Double?) -> [RateLimitWindowKind: RateLimitWindow] {
        var windows: [RateLimitWindowKind: RateLimitWindow] = [:]
        if let fiveHour { windows[.fiveHour] = RateLimitWindow(usedPercentage: fiveHour, resetsAt: reset) }
        if let sevenDay {
            windows[.sevenDay] = RateLimitWindow(usedPercentage: sevenDay, resetsAt: reset.addingTimeInterval(86_400))
        }
        return windows
    }

    private func at(_ second: Double) -> Date { start.addingTimeInterval(second) }

    func testTheFirstWordOfASessionIsFirstAndItsRepeatIsRepeated() {
        var book = SessionLimitsBook()
        XCTAssertEqual(book.hear(windows(40, 98), context: nil, sessionID: session, accountSlot: "c2", at: at(0)), .first)
        XCTAssertEqual(book.hear(windows(40, 98), context: nil, sessionID: session, accountSlot: "c2", at: at(1)), .repeated)
        XCTAssertEqual(
            book.hear(windows(40, 98), context: nil, sessionID: session.lowercased(), accountSlot: "c2", at: at(2)),
            .repeated, "ids without case")
    }

    /// Any window of the session's own changed — a lower number too — is a
    /// new answer's.
    func testChangedNumbersAreFresh() {
        var book = SessionLimitsBook()
        _ = book.hear(windows(40, 98), context: nil, sessionID: session, accountSlot: "c2", at: at(0))
        XCTAssertEqual(book.hear(windows(1, 0), context: nil, sessionID: session, accountSlot: "c2", at: at(1)), .fresh)
        XCTAssertEqual(book.hear(windows(1, 0), context: nil, sessionID: session, accountSlot: "c2", at: at(2)), .repeated)
    }

    /// A session before its first answer says none; its first numbers then
    /// are a new answer's. A window it had none of coming is one as well.
    func testNumbersAfterNoneAreFresh() {
        var book = SessionLimitsBook()
        XCTAssertEqual(book.hear([:], context: nil, sessionID: session, accountSlot: "c2", at: at(0)), .first)
        XCTAssertEqual(book.hear(windows(1, nil), context: nil, sessionID: session, accountSlot: "c2", at: at(1)), .fresh)
        XCTAssertEqual(book.hear(windows(1, 0), context: nil, sessionID: session, accountSlot: "c2", at: at(2)), .fresh)
    }

    /// A window whose reset passed is all Claude Code drops on its own: the
    /// rest of an idle session's numbers stay its old ones, and say nothing
    /// new. A window dropped before its reset is an answer's that says the
    /// login has it no more, as after a change of plan.
    func testADroppedWindowIsNewOnlyBeforeItsReset() {
        var book = SessionLimitsBook()
        let past = reset.timeIntervalSince(start) + 1
        _ = book.hear(windows(40, 98), context: nil, sessionID: session, accountSlot: "c2", at: at(past - 10))
        XCTAssertEqual(book.hear(windows(nil, 98), context: nil, sessionID: session, accountSlot: "c2", at: at(past)), .repeated)
        XCTAssertEqual(
            book.hear(windows(3, 98), context: nil, sessionID: session, accountSlot: "c2", at: at(past + 1)), .fresh,
            "the dropped window back is a new answer's")

        var plan = SessionLimitsBook()
        _ = plan.hear(windows(40, 98), context: nil, sessionID: session, accountSlot: "c2", at: at(0))
        XCTAssertEqual(plan.hear(windows(nil, 98), context: nil, sessionID: session, accountSlot: "c2", at: at(1)), .fresh)
    }

    /// Reports come on connections of their own: one said before the last
    /// heard and come late says nothing, and is not kept. Past the lateness
    /// it is the clock that moved back, and the word is the newer one.
    func testALateWordIsRepeatedAndNotKept() {
        var book = SessionLimitsBook()
        _ = book.hear(windows(40, 98), context: nil, sessionID: session, accountSlot: "c2", at: at(0))
        XCTAssertEqual(book.hear(windows(1, 0), context: nil, sessionID: session, accountSlot: "c2", at: at(10)), .fresh)
        XCTAssertEqual(book.hear(windows(40, 98), context: nil, sessionID: session, accountSlot: "c2", at: at(5)), .repeated)
        XCTAssertEqual(
            book.hear(windows(1, 0), context: nil, sessionID: session, accountSlot: "c2", at: at(11)), .repeated,
            "the late word was not kept")
        XCTAssertEqual(
            book.hear(
                windows(9, 0), context: nil, sessionID: session, accountSlot: "c2",
                at: at(11 - SessionLimitsBook.lateness - 1)),
            .fresh)
    }

    /// A session moved to another login: what it says there is the first word
    /// of that login's.
    func testAnotherLoginIsAFirstWord() {
        var book = SessionLimitsBook()
        _ = book.hear(windows(40, 98), context: nil, sessionID: session, accountSlot: "c1", at: at(0))
        XCTAssertEqual(book.hear(windows(40, 98), context: nil, sessionID: session, accountSlot: "c2", at: at(1)), .first)
        XCTAssertEqual(book.hear(windows(40, 98), context: nil, sessionID: session, accountSlot: "c2", at: at(2)), .repeated)
    }

    /// The context changes with every answer: an answer whose limits did not
    /// move — a week at 0% — is told by it, as one whose context alone
    /// changed. A context the line does not say tells nothing.
    func testAChangedContextIsAnAnswerThatEnded() {
        var book = SessionLimitsBook()
        let before = ContextWindow(usedPercentage: 20, totalInputTokens: 40_000, contextWindowSize: 200_000)
        let after = ContextWindow(usedPercentage: 21, totalInputTokens: 42_000, contextWindowSize: 200_000)
        _ = book.hear(windows(nil, 0), context: before, sessionID: session, accountSlot: "c2", at: at(0))
        XCTAssertEqual(book.hear(windows(nil, 0), context: before, sessionID: session, accountSlot: "c2", at: at(1)), .repeated)
        XCTAssertEqual(book.hear(windows(nil, 0), context: after, sessionID: session, accountSlot: "c2", at: at(2)), .freshContext)
        XCTAssertEqual(book.hear(windows(nil, 0), context: nil, sessionID: session, accountSlot: "c2", at: at(3)), .repeated)
        XCTAssertEqual(
            book.hear(windows(nil, 0), context: after, sessionID: session, accountSlot: "c2", at: at(4)), .freshContext,
            "a number after none, as after /compact, is an answer's")
        XCTAssertEqual(
            book.hear(windows(nil, 1), context: before, sessionID: session, accountSlot: "c2", at: at(5)), .fresh,
            "changed windows are new numbers, whatever the context")
    }

    func testTheBookOutlivesItsFile() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("session-limits-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("session-limits.json")
        var book = SessionLimitsBook()
        let context = ContextWindow(usedPercentage: 21, totalInputTokens: 42_000, contextWindowSize: 200_000)
        _ = book.hear(windows(40.5, 98), context: context, sessionID: session, accountSlot: "c2", at: at(0))
        _ = book.hear(windows(nil, 7), context: nil, sessionID: "other", accountSlot: nil, at: at(1))
        XCTAssertTrue(book.unsaved)
        try book.save(to: url)
        XCTAssertFalse(book.unsaved)

        var read = SessionLimitsBook.load(from: url)
        XCTAssertEqual(read, book)
        XCTAssertEqual(read.hear(windows(40.5, 98), context: context, sessionID: session, accountSlot: "c2", at: at(2)), .repeated)
        XCTAssertEqual(read.hear(windows(nil, 7), context: nil, sessionID: "other", accountSlot: nil, at: at(2)), .repeated)
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        XCTAssertEqual(SessionLimitsBook.load(from: directory.appendingPathComponent("none.json")).count, 0)
    }

    /// Past its size the session heard from longest ago goes, never the one
    /// just heard.
    func testPastItsSizeTheOldestGoes() {
        var book = SessionLimitsBook()
        for index in 0..<SessionLimitsBook.capacity {
            _ = book.hear(windows(1, 1), context: nil, sessionID: "s\(index)", accountSlot: nil, at: at(Double(index)))
        }
        _ = book.hear(windows(1, 1), context: nil, sessionID: "late", accountSlot: nil, at: at(-100))
        XCTAssertEqual(book.count, SessionLimitsBook.capacity)
        XCTAssertEqual(book.hear(windows(1, 1), context: nil, sessionID: "late", accountSlot: nil, at: at(-99)), .repeated)
        XCTAssertEqual(book.hear(windows(1, 1), context: nil, sessionID: "s0", accountSlot: nil, at: at(1_000)), .first)
    }
}
