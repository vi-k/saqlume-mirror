import Foundation
import XCTest
@testable import SaqlumeCore

/// The conversation each Claude Code row last named, kept across a restart of
/// the helper (`020_claude_row_conversations.sql`): trace `stranded.out` of
/// the lease model, 2026-11-27.
final class ClaudeRowConversationPersistenceTests: XCTestCase {
    /// Version 20 adds the table.
    func testMigrationTwentyCreatesTheTable() async throws {
        let (_, connection, root) = try await Self.store()
        defer { try? FileManager.default.removeItem(at: root) }
        let version = try await connection.intScalar("PRAGMA user_version")
        let tables = try await connection.textColumn(
            "SELECT name FROM sqlite_schema WHERE type = 'table' AND name = ?",
            parameters: [.text("claude_row_conversations")]
        )
        XCTAssertGreaterThanOrEqual(version ?? 0, 20)
        XCTAssertEqual(tables, ["claude_row_conversations"])
        await connection.close()
    }

    /// What is written is what a new connection reads: two rows, then one
    /// changed and the other forgotten.
    func testTheChangesWrittenAreWhatTheNextStartReads() async throws {
        let (store, connection, root) = try await Self.store()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.apply(ClaudeRowConversationChanges(remembered: ["r1": "a", "r2": "x"]))
        try await store.apply(ClaudeRowConversationChanges(remembered: ["r1": "b"], forgotten: ["r2"]))
        await connection.close()

        let reopened = try SQLiteConnection(at: root.appendingPathComponent("saqlume.sqlite3"))
        let read = try await SQLiteClaudeRowConversationStore(connection: reopened).all()
        XCTAssertEqual(read, ["r1": "b"])
        await reopened.close()
    }

    private static func store() async throws -> (SQLiteClaudeRowConversationStore, SQLiteConnection, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("saqlume-conversations-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let connection = try SQLiteConnection(at: root.appendingPathComponent("saqlume.sqlite3"))
        try await SchemaMigrator(connection: connection).migrate()
        return (SQLiteClaudeRowConversationStore(connection: connection), connection, root)
    }
}
