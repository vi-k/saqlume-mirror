import Foundation
import XCTest
@testable import SaqlumeCore

/// The limits of each Claude login, kept across a restart of the helper
/// (`023_rate_limits.sql`): the helper restarts with every rebuild, and the
/// week's number is worth having after it.
final class RateLimitPersistenceTests: XCTestCase {
    private static let received = Date(timeIntervalSince1970: 1_764_766_800.25)
    private static let fiveHour = RateLimitWindow(
        usedPercentage: 32.5, resetsAt: Date(timeIntervalSince1970: 1_764_770_400))
    private static let sevenDay = RateLimitWindow(
        usedPercentage: 57, resetsAt: Date(timeIntervalSince1970: 1_765_288_800))

    /// Version 23 adds the table.
    func testMigrationTwentyThreeCreatesTheTable() async throws {
        let (_, connection, root) = try await Self.store()
        defer { try? FileManager.default.removeItem(at: root) }
        let version = try await connection.intScalar("PRAGMA user_version")
        let tables = try await connection.textColumn(
            "SELECT name FROM sqlite_schema WHERE type = 'table' AND name = ?",
            parameters: [.text("rate_limits")]
        )
        XCTAssertGreaterThanOrEqual(version ?? 0, 23)
        XCTAssertEqual(tables, ["rate_limits"])
        await connection.close()
    }

    /// What is written is what a new connection reads: each window with its
    /// percentage and its reset, the moment the numbers came, one row a
    /// login. A second write of a login replaces its row.
    func testTheEntriesWrittenAreWhatTheNextStartReads() async throws {
        let (store, connection, root) = try await Self.store()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.save(LoginRateLimits(
            accountSlot: "c1", windows: [.fiveHour: Self.fiveHour], receivedAt: Self.received))
        let c1 = LoginRateLimits(
            accountSlot: "c1",
            windows: [.fiveHour: Self.fiveHour, .sevenDay: Self.sevenDay],
            receivedAt: Self.received.addingTimeInterval(60)
        )
        let c2 = LoginRateLimits(
            accountSlot: "c2", windows: [.sevenDay: Self.sevenDay], receivedAt: Self.received)
        try await store.save(c2)
        try await store.save(c1)
        await connection.close()

        let reopened = try SQLiteConnection(at: root.appendingPathComponent("saqlume.sqlite3"))
        let read = try await SQLiteRateLimitStore(connection: reopened).all()
        XCTAssertEqual(read, [c1, c2])
        await reopened.close()
    }

    /// An entry without windows, a login whose sessions have said no numbers
    /// yet, is a row with no numbers; written over one that had them, it
    /// leaves none.
    func testALoginWithoutWindowsKeepsItsRow() async throws {
        let (store, connection, root) = try await Self.store()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.save(LoginRateLimits(
            accountSlot: "c1", windows: [.fiveHour: Self.fiveHour], receivedAt: Self.received))
        let emptied = LoginRateLimits(
            accountSlot: "c1", windows: [:], receivedAt: Self.received.addingTimeInterval(5))
        try await store.save(emptied)

        let read = try await store.all()
        XCTAssertEqual(read, [emptied])
        await connection.close()
    }

    /// The shared login has no word. The key cannot be null, so the row says
    /// the empty string, which no word of a login is, and is read back as the
    /// shared login, first, as the book orders it.
    func testTheSharedLoginIsTheEmptyStringOnDisk() async throws {
        let (store, connection, root) = try await Self.store()
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = LoginRateLimits(
            accountSlot: nil, windows: [.sevenDay: Self.sevenDay], receivedAt: Self.received)
        let c1 = LoginRateLimits(
            accountSlot: "c1", windows: [.fiveHour: Self.fiveHour], receivedAt: Self.received)
        try await store.save(c1)
        try await store.save(shared)

        let keys = try await connection.textColumn("SELECT account_slot FROM rate_limits ORDER BY account_slot")
        XCTAssertEqual(keys, ["", "c1"])
        let read = try await store.all()
        XCTAssertEqual(read, [shared, c1])
        await connection.close()
    }

    /// What a poll adds, and a window not begun, over a restart (version 26).
    func testWhatAPollSaysIsReadBack() async throws {
        let (store, connection, root) = try await Self.store()
        defer { try? FileManager.default.removeItem(at: root) }
        let entry = LoginRateLimits(
            accountSlot: "c3",
            windows: [.fiveHour: RateLimitWindow(usedPercentage: 0, resetsAt: nil), .sevenDay: Self.sevenDay],
            receivedAt: Self.received, checkedAt: Self.received.addingTimeInterval(840),
            polled: PolledLimits(
                at: Self.received.addingTimeInterval(840),
                models: [.init(name: "Fable", usedPercentage: 12, resetsAt: Self.sevenDay.resetsAt)],
                credits: .init(amount: 12.4, currency: "USD"), resetCredits: 1))
        try await store.save(entry)
        let read = try await store.all()
        XCTAssertEqual(read, [entry])
        await connection.close()
    }

    /// A row an older helper wrote: checked when it last changed.
    func testARowFromBeforeThePollsIsRead() async throws {
        let (store, connection, root) = try await Self.store()
        defer { try? FileManager.default.removeItem(at: root) }
        try await connection.execute(
            """
            INSERT INTO rate_limits (account_slot, seven_day_percent, seven_day_resets_at, received_at)
            VALUES ('c1', 57, 1765288800, 1764766800.25)
            """)
        let read = try await store.all()
        XCTAssertEqual(read, [
            LoginRateLimits(accountSlot: "c1", windows: [.sevenDay: Self.sevenDay], receivedAt: Self.received),
        ])
        await connection.close()
    }

    private static func store() async throws -> (SQLiteRateLimitStore, SQLiteConnection, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("saqlume-rate-limits-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let connection = try SQLiteConnection(at: root.appendingPathComponent("saqlume.sqlite3"))
        try await SchemaMigrator(connection: connection).migrate()
        return (SQLiteRateLimitStore(connection: connection), connection, root)
    }
}
