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

    func testAConversationAnotherRowStillCarriesDoesNotMove() {
        var memory = ClaudeRowConversations()
        _ = memory.moves(of: [row("r1", "a"), row("r2", "a")], now: at(0))
        XCTAssertEqual(memory.moves(of: [row("r1", "b"), row("r2", "a")], now: at(2)), [])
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
}
