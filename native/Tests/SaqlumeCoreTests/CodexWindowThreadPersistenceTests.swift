import Foundation
import XCTest
@testable import SaqlumeCore

/// The thread each Codex window last showed alone, kept across a restart of
/// the helper (`022_codex_window_threads.sql`): world codex_restart of the
/// tracker model, 2026-12-02.
final class CodexWindowThreadPersistenceTests: XCTestCase {
    private let window = ProcessIdentity(pid: 4_242, startTime: 1_764_000_000_123_456, uid: 501)
    private let other = ProcessIdentity(pid: 4_343, startTime: 2, uid: 501)

    /// Version 22 adds the table.
    func testMigrationTwentyTwoCreatesTheTable() async throws {
        let (_, connection, root) = try await Self.store()
        defer { try? FileManager.default.removeItem(at: root) }
        let version = try await connection.intScalar("PRAGMA user_version")
        let tables = try await connection.textColumn(
            "SELECT name FROM sqlite_schema WHERE type = 'table' AND name = ?",
            parameters: [.text("codex_window_threads")]
        )
        XCTAssertGreaterThanOrEqual(version ?? 0, 22)
        XCTAssertEqual(tables, ["codex_window_threads"])
        await connection.close()
    }

    /// What is written is what a new connection reads: two windows, then one
    /// on another thread and the other forgotten. A window is its process's
    /// whole identity, the start time in microseconds included.
    func testTheChangesWrittenAreWhatTheNextStartReads() async throws {
        let (store, connection, root) = try await Self.store()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.apply(CodexWindowThreadChanges(remembered: [window: "a", other: "x"]))
        try await store.apply(CodexWindowThreadChanges(remembered: [window: "b"], forgotten: [other]))
        await connection.close()

        let reopened = try SQLiteConnection(at: root.appendingPathComponent("saqlume.sqlite3"))
        let read = try await SQLiteCodexWindowThreadStore(connection: reopened).all()
        XCTAssertEqual(read, [window: "b"])
        await reopened.close()
    }

    private static func store() async throws -> (SQLiteCodexWindowThreadStore, SQLiteConnection, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("saqlume-window-threads-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let connection = try SQLiteConnection(at: root.appendingPathComponent("saqlume.sqlite3"))
        try await SchemaMigrator(connection: connection).migrate()
        return (SQLiteCodexWindowThreadStore(connection: connection), connection, root)
    }
}
