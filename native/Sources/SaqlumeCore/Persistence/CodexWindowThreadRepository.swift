import Foundation

/// One row per Codex window, as `022_codex_window_threads.sql` lays it out.
///
/// The helper reads the rows once, when it starts, and from then on only
/// writes what changed (`CodexWindowThreads.changes(since:)`), in one
/// transaction.
struct SQLiteCodexWindowThreadStore: Sendable {
    private let connection: SQLiteConnection

    init(connection: SQLiteConnection) {
        self.connection = connection
    }

    func apply(_ changes: CodexWindowThreadChanges) async throws {
        guard !changes.isEmpty else { return }
        var statements: [SQLiteStatement] = changes.forgotten.sorted(by: Self.order).map {
            SQLiteStatement(
                "DELETE FROM codex_window_threads WHERE pid = ? AND start_time = ? AND uid = ?",
                parameters: Self.key($0)
            )
        }
        statements += changes.remembered.sorted { Self.order($0.key, $1.key) }.map {
            SQLiteStatement(
                """
                INSERT INTO codex_window_threads (pid, start_time, uid, thread) VALUES (?, ?, ?, ?)
                ON CONFLICT(pid, start_time, uid) DO UPDATE SET thread = excluded.thread
                """,
                parameters: Self.key($0.key) + [.text($0.value)]
            )
        }
        try await connection.executeTransaction(statements)
    }

    func all() async throws -> [ProcessIdentity: String] {
        let rows = try await connection.rows(
            "SELECT pid, start_time, uid, thread FROM codex_window_threads ORDER BY pid, start_time, uid"
        )
        var read: [ProcessIdentity: String] = [:]
        for row in rows {
            guard case let .int(pid)? = row["pid"],
                  case let .int(startTime)? = row["start_time"],
                  case let .int(uid)? = row["uid"],
                  case let .text(thread)? = row["thread"],
                  let pid32 = Int32(exactly: pid),
                  let start = UInt64(exactly: startTime),
                  let owner = uid_t(exactly: uid) else { continue }
            read[ProcessIdentity(pid: pid32, startTime: start, uid: owner)] = thread
        }
        return read
    }

    private static func key(_ identity: ProcessIdentity) -> [SQLiteValue] {
        // As in `SQLiteProcessMembershipStore`: microseconds since 1970 sit
        // far inside Int64.
        [.int(Int64(identity.pid)), .int(Int64(clamping: identity.startTime)), .int(Int64(identity.uid))]
    }

    private static func order(_ one: ProcessIdentity, _ other: ProcessIdentity) -> Bool {
        (one.pid, one.startTime, one.uid) < (other.pid, other.startTime, other.uid)
    }
}

enum CodexWindowThreadPersistenceError: Error, Equatable {
    /// The backend was never taught to keep the threads of windows.
    case unsupported
}
