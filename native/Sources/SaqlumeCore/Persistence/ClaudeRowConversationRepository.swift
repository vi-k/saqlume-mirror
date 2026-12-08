import Foundation

/// One row per Claude Code row, as `020_claude_row_conversations.sql` lays it
/// out.
///
/// The helper reads the rows once, when it starts, and from then on only
/// writes what changed (`ClaudeRowConversations.changes(since:)`), in one
/// transaction.
struct SQLiteClaudeRowConversationStore: Sendable {
    private let connection: SQLiteConnection

    init(connection: SQLiteConnection) {
        self.connection = connection
    }

    func apply(_ changes: ClaudeRowConversationChanges) async throws {
        guard !changes.isEmpty else { return }
        var statements: [SQLiteStatement] = changes.forgotten.sorted().map {
            SQLiteStatement(
                "DELETE FROM claude_row_conversations WHERE row_id = ?",
                parameters: [.text($0)]
            )
        }
        statements += changes.remembered.sorted { $0.key < $1.key }.map {
            SQLiteStatement(
                """
                INSERT INTO claude_row_conversations (row_id, conversation) VALUES (?, ?)
                ON CONFLICT(row_id) DO UPDATE SET conversation = excluded.conversation
                """,
                parameters: [.text($0.key), .text($0.value)]
            )
        }
        try await connection.executeTransaction(statements)
    }

    func all() async throws -> [String: String] {
        let rows = try await connection.rows(
            "SELECT row_id, conversation FROM claude_row_conversations ORDER BY row_id"
        )
        var read: [String: String] = [:]
        for row in rows {
            guard case let .text(id)? = row["row_id"],
                  case let .text(conversation)? = row["conversation"] else { continue }
            read[id] = conversation
        }
        return read
    }
}

enum ClaudeRowConversationPersistenceError: Error, Equatable {
    /// The backend was never taught to keep conversations.
    case unsupported
}
