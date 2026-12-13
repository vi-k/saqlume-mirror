import XCTest

@testable import SaqlumeCore

final class ClaudeRowConversationsTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    private func row(
        _ id: String, _ conversation: String?, vendor: AgentVendor = .claude
    ) -> ClaudeRowConversations.Row {
        ClaudeRowConversations.Row(id: id, vendor: vendor, conversation: conversation)
    }

    func testAConversationChangedInTheSameRowIsAMove() {
        var memory = ClaudeRowConversations()
        XCTAssertEqual(memory.moves(of: [row("r1", "a")], now: at(0)), [])
        XCTAssertEqual(
            memory.moves(of: [row("r1", "b")], now: at(2)),
            [ClaudeRowConversations.Move(from: "a", to: "b")])
        XCTAssertEqual(memory.moves(of: [row("r1", "b")], now: at(4)), [])
    }

    func testARowWithoutAConversationKeepsTheOneItHad() {
        var memory = ClaudeRowConversations()
        _ = memory.moves(of: [row("r1", "a")], now: at(0))
        XCTAssertEqual(memory.moves(of: [row("r1", nil)], now: at(2)), [])
        XCTAssertEqual(
            memory.moves(of: [row("r1", "b")], now: at(4)),
            [ClaudeRowConversations.Move(from: "a", to: "b")])
    }

    func testARowAwayForAWhileIsRememberedAndThenForgotten() {
        var memory = ClaudeRowConversations()
        _ = memory.moves(of: [row("r1", "a"), row("r2", "x")], now: at(0))
        XCTAssertEqual(memory.moves(of: [row("r2", "x")], now: at(300)), [])
        XCTAssertEqual(
            memory.moves(of: [row("r1", "b"), row("r2", "x")], now: at(302)),
            [ClaudeRowConversations.Move(from: "a", to: "b")])
        XCTAssertEqual(memory.moves(of: [row("r2", "x")], now: at(1000)), [])
        XCTAssertEqual(memory.moves(of: [row("r1", "c"), row("r2", "x")], now: at(1002)), [])
    }

    /// A conversation two rows carried moves with the row that left it, and
    /// names its process: what the other row's process holds stays (task
    /// 179).
    func testAConversationAnotherRowStillCarriesMovesWithItsProcess() {
        let left = ProcessIdentity(pid: 10, startTime: 1, uid: 501)
        let stays = ProcessIdentity(pid: 20, startTime: 2, uid: 501)
        var memory = ClaudeRowConversations()
        let both = { (first: String) in
            [ClaudeRowConversations.Row(id: "r1", vendor: .claude, conversation: first, process: left),
             ClaudeRowConversations.Row(id: "r2", vendor: .claude, conversation: "a", process: stays)]
        }
        _ = memory.moves(of: both("a"), now: at(0))
        XCTAssertEqual(
            memory.moves(of: both("b"), now: at(2)),
            [ClaudeRowConversations.Move(from: "a", to: "b", process: left)])
    }

    func testOnlyClaudeRowsMove() {
        var memory = ClaudeRowConversations()
        _ = memory.moves(of: [row("r1", "a", vendor: .codex)], now: at(0))
        XCTAssertEqual(memory.moves(of: [row("r1", "b", vendor: .codex)], now: at(2)), [])
    }

    func testTheSameConversationInAnotherCaseIsNoMove() {
        var memory = ClaudeRowConversations()
        _ = memory.moves(of: [row("r1", "abc")], now: at(0))
        XCTAssertEqual(memory.moves(of: [row("r1", "ABC")], now: at(2)), [])
    }

    // MARK: - On disk

    /// A memory read back at a start sees the change the helper missed while
    /// it was down, and forgets a row that never comes back `keep` after the
    /// start.
    func testARestoredMemoryMovesWhatChangedWhileTheHelperWasDown() {
        var memory = ClaudeRowConversations(restoring: ["r1": "a", "r2": "x"], now: at(0))
        XCTAssertEqual(
            memory.moves(of: [row("r1", "b")], now: at(2)),
            [ClaudeRowConversations.Move(from: "a", to: "b")])
        _ = memory.moves(of: [row("r1", "b")], now: at(ClaudeRowConversations.keep + 1))
        XCTAssertEqual(memory.conversations, ["r1": "b"])
    }

    /// Only a conversation changed or a row forgotten is written: a cycle that
    /// sees the rows again changes nothing on disk.
    func testTheChangesAreTheConversationsNotTheSightings() {
        var memory = ClaudeRowConversations()
        _ = memory.moves(of: [row("r1", "a"), row("r2", "x")], now: at(0))
        let disk = memory.conversations
        XCTAssertEqual(disk, ["r1": "a", "r2": "x"])
        _ = memory.moves(of: [row("r1", "a"), row("r2", "x")], now: at(2))
        XCTAssertTrue(memory.changes(since: disk).isEmpty)

        _ = memory.moves(of: [row("r1", "b")], now: at(4))
        _ = memory.moves(of: [row("r1", "b")], now: at(ClaudeRowConversations.keep + 4))
        XCTAssertEqual(
            memory.changes(since: disk),
            ClaudeRowConversationChanges(remembered: ["r1": "b"], forgotten: ["r2"]))
    }

    /// A job's row unloaded before a cycle saw the id it went on under:
    /// the job's grey row naming another conversation than the row last
    /// did is the row's move, with its process; once, and only by the same
    /// job (finding 6 of the review of task 277).
    func testAGreyRowOfTheJobUnderAnotherConversationIsAMove() {
        let process = ProcessIdentity(pid: 10, startTime: 1, uid: 501)
        var memory = ClaudeRowConversations()
        _ = memory.moves(
            of: [ClaudeRowConversations.Row(id: "r1", vendor: .claude, conversation: "a", process: process, job: "j1")],
            now: at(0))
        XCTAssertEqual(memory.moves(of: [], now: at(5)), [])

        XCTAssertEqual(
            memory.moves(ofUnloaded: [.init(job: "j1", conversation: "b"), .init(job: "j2", conversation: "x")],
                         now: at(10)),
            [ClaudeRowConversations.Move(from: "a", to: "b", process: process)])
        XCTAssertEqual(memory.moves(ofUnloaded: [.init(job: "j1", conversation: "B")], now: at(15)), [], "once")
        XCTAssertEqual(memory.moves(ofUnloaded: [.init(job: "j1", conversation: nil)], now: at(20)), [])
        XCTAssertEqual(
            memory.moves(ofUnloaded: [.init(job: "j2", conversation: "y")], now: at(25)),
            [ClaudeRowConversations.Move(from: "x", to: "y")], "a job first seen grey")
    }

    /// A row that named the same conversation as its job's grey row moved
    /// nowhere, and a row of no job is no job's.
    func testAGreyRowOfTheSameConversationIsNoMove() {
        var memory = ClaudeRowConversations()
        _ = memory.moves(
            of: [ClaudeRowConversations.Row(id: "r1", vendor: .claude, conversation: "a", job: "j1"),
                 row("r2", "c")],
            now: at(0))
        XCTAssertEqual(
            memory.moves(ofUnloaded: [.init(job: "j1", conversation: "A"), .init(job: "r2", conversation: "d")],
                         now: at(5)),
            [])
    }
}
