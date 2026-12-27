import Foundation
import XCTest
@testable import SaqlumeCore

/// Which sessions are the owner's — launched by Saqlume or made Saqlume's by
/// his press — and how the list of them keeps itself: a key outlives a
/// session gone for a while, and leaves once it is gone for good. See
/// `docs/records/2026-10-19-own-sessions-design.md`.
final class OwnSessionsTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let day: TimeInterval = 86_400

    // MARK: Keys

    func testAKeyIsReadBackAsWritten() {
        XCTAssertEqual(OwnSessionKey(raw: "job:0123abcd"), .job("0123abcd"))
        XCTAssertEqual(OwnSessionKey(raw: "session:agent-7"), .session("agent-7"))
        XCTAssertEqual(OwnSessionKey.job("0123abcd").raw, "job:0123abcd")
        XCTAssertEqual(OwnSessionKey.session("agent-7").raw, "session:agent-7")
    }

    /// A conversation of codex is known by its thread, a UUID in lowercase,
    /// which outlives the window it was in.
    func testAThreadIsKnownByItsLowercaseUUID() {
        let thread = "01a163dc-9f7e-7c63-b187-b82275ddc239"
        XCTAssertEqual(OwnSessionKey(raw: "thread:\(thread)"), .thread(thread))
        XCTAssertEqual(OwnSessionKey.thread(thread).raw, "thread:\(thread)")
        for bad in ["thread:", "thread:\(thread.uppercased())", "thread:01a163dc", "thread:\(thread)x"] {
            XCTAssertNil(OwnSessionKey(raw: bad), bad)
        }
        let window = Self.row("w", vendor: .codex, threadId: thread)
        XCTAssertEqual(OwnSessionRule.key(of: window), .thread(thread))
        XCTAssertEqual(OwnSessionRule.keys(of: window), [.session("w"), .thread(thread)])
        XCTAssertTrue(OwnSessionRule.own(id: "w", byID: Self.byID([window]), keys: [.thread(thread)]))
    }

    func testAJobIsEightHexDigits() {
        for bad in ["job:0123abc", "job:0123abcde", "job:0123ABCD", "job:xyzxyzxy", "job:", "jobs:0123abcd", "agent-7"] {
            XCTAssertNil(OwnSessionKey(raw: bad), bad)
        }
        XCTAssertNil(OwnSessionKey(raw: "session:"))
    }

    /// A background job of Claude Code is known by its job, which outlives
    /// `/clear` and the daemon's `--resume`; anything else by its row.
    func testTheKeyOfABackgroundJobIsItsJob() {
        XCTAssertEqual(OwnSessionRule.key(of: Self.row("a", jobId: "0123abcd")), .job("0123abcd"))
        XCTAssertEqual(OwnSessionRule.key(of: Self.row("a")), .session("a"))
    }

    // MARK: The rule

    func testASessionWithItsOwnKeyIsOwn() {
        let rows = Self.byID([Self.row("a"), Self.row("b")])
        XCTAssertTrue(OwnSessionRule.own(id: "a", byID: rows, keys: [.session("a")]))
        XCTAssertFalse(OwnSessionRule.own(id: "b", byID: rows, keys: [.session("a")]))
    }

    func testABackgroundJobIsOwnByItsJob() {
        let rows = Self.byID([Self.row("a", jobId: "0123abcd")])
        XCTAssertTrue(OwnSessionRule.own(id: "a", byID: rows, keys: [.job("0123abcd")]))
    }

    /// `codex exec` or `claude -p` started by an own session is its tool, and
    /// nobody has the time to press a button for it.
    func testAChildOfAnOwnSessionIsOwn() {
        let rows = Self.byID([
            Self.row("parent"),
            Self.row("child", parent: "parent"),
            Self.row("grandchild", parent: "child"),
        ])
        XCTAssertTrue(OwnSessionRule.own(id: "child", byID: rows, keys: [.session("parent")]))
        XCTAssertTrue(OwnSessionRule.own(id: "grandchild", byID: rows, keys: [.session("parent")]))
    }

    func testAChildOfAForeignSessionIsForeign() {
        let rows = Self.byID([Self.row("parent"), Self.row("child", parent: "parent")])
        XCTAssertFalse(OwnSessionRule.own(id: "child", byID: rows, keys: [.session("someone")]))
    }

    func testACycleOfParentsEndsAsForeign() {
        let rows = Self.byID([Self.row("a", parent: "b"), Self.row("b", parent: "a")])
        XCTAssertFalse(OwnSessionRule.own(id: "a", byID: rows, keys: []))
    }

    func testAMissingParentEndsTheClimb() {
        let rows = Self.byID([Self.row("child", parent: "gone")])
        XCTAssertFalse(OwnSessionRule.own(id: "child", byID: rows, keys: [.session("someone")]))
    }

    func testRowsAreMarkedOwnOrForeign() {
        let marked = OwnSessionRule.marking(
            [Self.row("a"), Self.row("b", parent: "a"), Self.row("c")],
            keys: [.session("a")]
        )
        XCTAssertEqual(marked.map(\.own), [true, true, false])
    }

    // MARK: Upkeep

    func testASeenEntryIsTouchedOncePerDay() {
        let yesterday = OwnSessionEntry(key: "session:a", seenAt: Self.now.addingTimeInterval(-Self.day))
        let touched = OwnSessionUpkeep.upkeep([yesterday], seen: [Self.row("a")], now: Self.now)
        XCTAssertEqual(touched, [OwnSessionEntry(key: "session:a", seenAt: Self.now)])

        let today = OwnSessionEntry(key: "session:a", seenAt: Self.now.addingTimeInterval(-3_600))
        XCTAssertNil(OwnSessionUpkeep.upkeep([today], seen: [Self.row("a")], now: Self.now))
    }

    /// Kept for a day, it is forgotten a day after it was seen, not a day after
    /// it was last written down.
    func testAShortTermCountsFromWhenItWasSeen() {
        var list = [OwnSessionEntry(key: "session:a", seenAt: Self.now)]
        func cycle(_ after: TimeInterval, seen: Bool) {
            list = OwnSessionUpkeep.upkeep(
                list, seen: seen ? [Self.row("a")] : [], now: Self.now.addingTimeInterval(after),
                forgetAfter: Self.day) ?? list
        }
        for minute in stride(from: 0.0, through: 23 * 60, by: 5) { cycle(minute * 60, seen: true) }
        cycle(Self.day + 1, seen: false)
        XCTAssertEqual(list.count, 1, "seen an hour ago")
        cycle(46 * 3_600, seen: false)
        XCTAssertEqual(list.count, 1, "seen 23 hours ago")
        cycle(47 * 3_600 + 1, seen: false)
        XCTAssertEqual(list, [])
    }

    /// A helper restarted, monitoring off, the Mac asleep: the session comes
    /// back and must still be the owner's.
    func testAnEntryAbsentForTwentyNineDaysStays() {
        let entry = OwnSessionEntry(key: "job:0123abcd", seenAt: Self.now.addingTimeInterval(-29 * Self.day))
        XCTAssertNil(OwnSessionUpkeep.upkeep([entry], seen: [], now: Self.now))
    }

    func testAnEntryAbsentForThirtyDaysGoes() {
        let gone = OwnSessionEntry(key: "job:0123abcd", seenAt: Self.now.addingTimeInterval(-30 * Self.day))
        let kept = OwnSessionEntry(key: "session:b", seenAt: Self.now)
        XCTAssertEqual(OwnSessionUpkeep.upkeep([gone, kept], seen: [], now: Self.now), [kept])
    }

    /// A conversation of the owner's handed to a background job stays his:
    /// the job's key joins the row's, which the next row of the job no
    /// longer carries.
    func testAnOwnConversationHandedToAJobGainsTheJobKey() {
        let entry = OwnSessionEntry(key: "session:a", seenAt: Self.now)
        let next = OwnSessionUpkeep.upkeep([entry], seen: [Self.row("a", jobId: "0123abcd")], now: Self.now)
        XCTAssertEqual(next, [entry, OwnSessionEntry(key: "job:0123abcd", seenAt: Self.now)])
    }

    /// A window of codex the owner made his keeps his thread his when the
    /// window goes and the thread goes on in the background: the owner's
    /// choice of 2026-10-22, 18:52.
    func testAnOwnCodexWindowGainsItsThreadKey() {
        let thread = "01a163dc-9f7e-7c63-b187-b82275ddc239"
        let entry = OwnSessionEntry(key: "session:w", seenAt: Self.now)
        let next = OwnSessionUpkeep.upkeep(
            [entry], seen: [Self.row("w", vendor: .codex, threadId: thread)], now: Self.now
        )
        XCTAssertEqual(next, [entry, OwnSessionEntry(key: "thread:\(thread)", seenAt: Self.now)])
    }

    /// A child is the owner's through its parent, and leaves no key of its
    /// own: the list holds what he pressed and what Saqlume launched.
    func testAChildLeavesNoKey() {
        let entry = OwnSessionEntry(key: "session:a", seenAt: Self.now)
        XCTAssertNil(OwnSessionUpkeep.upkeep(
            [entry],
            seen: [Self.row("a"), Self.row("b", parent: "a", jobId: "0123abcd")],
            now: Self.now
        ))
    }

    /// Every launch adds a key, about 49 bytes of a settings file the helper
    /// refuses past 16 KB: in a month of launches the file would stop being
    /// written. The list keeps the ones seen last, in their order.
    func testTheListKeepsTheLastSeenUpToItsLimit() {
        let limit = OwnSessionUpkeep.limit
        let newestFirst = (0..<(limit + 2)).map { index in
            OwnSessionEntry(
                key: String(format: "job:%08x", index),
                seenAt: Self.now.addingTimeInterval(-Double(index) * 60)
            )
        }
        XCTAssertEqual(
            OwnSessionUpkeep.upkeep(newestFirst, seen: [], now: Self.now),
            Array(newestFirst.prefix(limit))
        )
        let oldestFirst = Array(newestFirst.reversed())
        XCTAssertEqual(
            OwnSessionUpkeep.upkeep(oldestFirst, seen: [], now: Self.now),
            Array(oldestFirst.suffix(limit))
        )
    }

    func testAnUnreadableEntryGoes() {
        let bad = OwnSessionEntry(key: "nonsense", seenAt: Self.now)
        XCTAssertEqual(OwnSessionUpkeep.upkeep([bad], seen: [], now: Self.now), [])
    }

    // MARK: Fixtures

    private static func row(
        _ id: String,
        vendor: AgentVendor = .claude,
        parent: String? = nil,
        jobId: String? = nil,
        threadId: String? = nil
    ) -> AgentSession {
        AgentSession(
            id: id,
            vendor: vendor,
            state: "working",
            cwdBasename: "saqlume",
            startedAt: now,
            pid: 1,
            parentSessionId: parent,
            jobId: jobId,
            threadId: threadId
        )
    }

    private static func byID(_ rows: [AgentSession]) -> [String: AgentSession] {
        Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
    }
}
