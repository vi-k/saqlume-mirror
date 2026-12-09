import Foundation

/// One row per project the helper has had a tracker desk for, as
/// `024_tracker_projects.sql` lays it out.
///
/// The helper reads the rows once, when it starts, and from then on only
/// writes what changed, in one transaction.
struct SQLiteTrackerProjectStore: Sendable {
    private let connection: SQLiteConnection

    init(connection: SQLiteConnection) {
        self.connection = connection
    }

    func apply(_ changes: TrackerProjectChanges) async throws {
        guard !changes.isEmpty else { return }
        var statements: [SQLiteStatement] = changes.forgotten.sorted().map {
            SQLiteStatement("DELETE FROM tracker_projects WHERE project = ?", parameters: [.text($0)])
        }
        statements += changes.remembered.sorted().map {
            SQLiteStatement(
                "INSERT INTO tracker_projects (project) VALUES (?) ON CONFLICT(project) DO NOTHING",
                parameters: [.text($0)])
        }
        try await connection.executeTransaction(statements)
    }

    func all() async throws -> Set<String> {
        let rows = try await connection.rows("SELECT project FROM tracker_projects ORDER BY project")
        return Set(rows.compactMap { row in
            guard case let .text(project)? = row["project"] else { return nil }
            return project
        })
    }
}

/// What changed in the projects the helper has had a tracker desk for
/// since the last write.
struct TrackerProjectChanges: Equatable, Sendable {
    var remembered: Set<String> = []
    var forgotten: Set<String> = []

    var isEmpty: Bool { remembered.isEmpty && forgotten.isEmpty }

    /// From what is on file, [disk], to [current].
    init(from disk: Set<String>, to current: Set<String>) {
        remembered = current.subtracting(disk)
        forgotten = disk.subtracting(current)
    }
}

enum TrackerProjectPersistenceError: Error, Equatable {
    /// The backend was never taught to keep the projects of the trackers.
    case unsupported
}
