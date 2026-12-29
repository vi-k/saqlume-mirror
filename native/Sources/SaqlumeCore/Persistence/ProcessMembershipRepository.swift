import Foundation

/// One row per claimed process, as `019_process_membership.sql` lays it out,
/// with `own` of `030_process_membership_own.sql`.
///
/// The helper reads the rows once, when it starts, and from then on only writes
/// what changed (`DescendantMembership.changes(since:)`), in one transaction, so a
/// copy on disk is never half of one cycle and half of the next.
struct SQLiteProcessMembershipStore: Sendable {
    private let connection: SQLiteConnection

    init(connection: SQLiteConnection) {
        self.connection = connection
    }

    func apply(_ changes: MembershipChanges) async throws {
        guard !changes.isEmpty else { return }
        var statements: [SQLiteStatement] = changes.released.map {
            SQLiteStatement(
                "DELETE FROM process_membership WHERE pid = ? AND start_time = ? AND uid = ?",
                parameters: Self.key($0)
            )
        }
        statements += changes.claimed.map {
            SQLiteStatement(
                """
                INSERT INTO process_membership (pid, start_time, uid, session_id, session_label, own)
                VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT(pid, start_time, uid) DO UPDATE SET
                    session_id = excluded.session_id,
                    session_label = excluded.session_label,
                    own = excluded.own
                """,
                parameters: Self.key($0.identity)
                    + [.text($0.sessionID), $0.label.map(SQLiteValue.text) ?? .null, .int($0.own ? 1 : 0)]
            )
        }
        statements += changes.relabeled.sorted { $0.key < $1.key }.map {
            SQLiteStatement(
                "UPDATE process_membership SET session_label = ? WHERE session_id = ?",
                parameters: [.text($0.value), .text($0.key)]
            )
        }
        statements += changes.owned.sorted { $0.key < $1.key }.map {
            SQLiteStatement(
                "UPDATE process_membership SET own = ? WHERE session_id = ?",
                parameters: [.int($0.value ? 1 : 0), .text($0.key)]
            )
        }
        try await connection.executeTransaction(statements)
    }

    func all() async throws -> [MembershipClaim] {
        let rows = try await connection.rows(
            """
            SELECT pid, start_time, uid, session_id, session_label, own
            FROM process_membership
            ORDER BY pid, start_time, uid
            """
        )
        return rows.compactMap(Self.claim(from:))
    }

    private static func key(_ identity: ProcessIdentity) -> [SQLiteValue] {
        // A start time is microseconds since 1970: far inside Int64 for as long
        // as this table can matter.
        [.int(Int64(identity.pid)), .int(Int64(clamping: identity.startTime)), .int(Int64(identity.uid))]
    }

    private static func claim(from row: [String: SQLiteValue]) -> MembershipClaim? {
        guard case let .int(pid)? = row["pid"],
              case let .int(startTime)? = row["start_time"],
              case let .int(uid)? = row["uid"],
              case let .text(sessionID)? = row["session_id"],
              let pid32 = Int32(exactly: pid),
              let start = UInt64(exactly: startTime),
              let owner = uid_t(exactly: uid) else { return nil }
        var label: String?
        if case let .text(said)? = row["session_label"] { label = said }
        return MembershipClaim(
            identity: ProcessIdentity(pid: pid32, startTime: start, uid: owner),
            sessionID: sessionID,
            label: label,
            own: row["own"] != .int(0)
        )
    }
}

enum ProcessMembershipPersistenceError: Error, Equatable {
    /// The backend was never taught to keep claims.
    case unsupported
}
