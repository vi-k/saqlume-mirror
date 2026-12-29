import Foundation
import XCTest
@testable import SaqlumeCore

/// The lease journal over the table it is kept in: what it keeps, what it
/// prunes, and what a restart finds.
final class DeviceLeaseJournalTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let day: TimeInterval = 24 * 3_600

    private func record(
        _ device: String, at: Date, what: String = "adb install", app: String? = "com.b",
        session: String = "s-1"
    ) -> DeviceLeaseJournalRecord {
        DeviceLeaseJournalRecord(
            device: device, platform: .android, at: at, what: what, app: app,
            vendor: .codex, sessionID: session
        )
    }

    /// Version 18 adds the journal's table and leaves the others alone.
    func testMigrationEighteenCreatesTable() async throws {
        let fixture = try JournalDatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        for version in Int64(1)...17 {
            try await connection.executeScript(try SchemaMigrator.bundledMigration(version: version))
        }
        let before = try await connection.textColumn(
            "SELECT name FROM sqlite_schema WHERE name = ?", parameters: [.text("device_lease_journal")]
        )
        XCTAssertEqual(before, [])

        try await SchemaMigrator(connection: connection).migrate()

        let columns = try await connection.textColumn(
            "SELECT name FROM pragma_table_info('device_lease_journal') ORDER BY cid"
        )
        XCTAssertEqual(columns, [
            "id", "device", "platform", "at", "what", "app", "session_vendor", "session_id",
        ])
        let leases = try await connection.textColumn(
            "SELECT name FROM pragma_table_info('device_leases') ORDER BY cid"
        )
        XCTAssertEqual(leases.count, 11)
        let version = try await connection.intScalar("PRAGMA user_version")
        XCTAssertEqual(version, SchemaMigrator.latestVersion)
        await connection.close()
    }

    func testTheStoreGivesRecordsBackNewestFirst() async throws {
        let (store, connection, fixture) = try await makeStore()
        defer { fixture.remove() }
        let first = record("P1", at: Self.now.addingTimeInterval(-60), app: nil)
        let second = record("P2", at: Self.now, what: "devicectl device uninstall app")
        let third = record("P1", at: Self.now, what: "flutter install", session: "s-2")

        try await store.append([first])
        try await store.append([second, third])

        let all = try await store.journal()
        // One moment's records come back the last written first.
        XCTAssertEqual(all, [third, second, first])
        await connection.close()
    }

    /// At most twenty per phone, the newest; another phone's are its own.
    func testTheStoreKeepsTwentyPerPhone() async throws {
        let (store, connection, fixture) = try await makeStore()
        defer { fixture.remove() }
        let many = (0..<25).map { record("P1", at: Self.now.addingTimeInterval(Double($0)), app: "com.\($0)") }
        let other = (0..<3).map { record("P2", at: Self.now.addingTimeInterval(Double($0))) }
        try await store.append(many + other)

        try await store.prune(keep: 20, since: Self.now.addingTimeInterval(-7 * Self.day))

        let all = try await store.journal()
        XCTAssertEqual(all.filter { $0.device == "P1" }, Array(many.suffix(20).reversed()))
        XCTAssertEqual(all.filter { $0.device == "P2" }, Array(other.reversed()))
        await connection.close()
    }

    func testTheStoreForgetsWhatIsOlderThanTheCut() async throws {
        let (store, connection, fixture) = try await makeStore()
        defer { fixture.remove() }
        let cut = Self.now.addingTimeInterval(-7 * Self.day)
        let old = record("P1", at: cut.addingTimeInterval(-1))
        let edge = record("P1", at: cut)
        let fresh = record("P2", at: Self.now)
        try await store.append([old, edge, fresh])

        try await store.prune(keep: 20, since: cut)

        let all = try await store.journal()
        XCTAssertEqual(all, [fresh, edge])
        await connection.close()
    }

    /// The journal prunes as it writes: thirty-five records on one phone
    /// leave thirty, in memory and in the table alike, and a record a week
    /// old is gone from both.
    func testTheJournalPrunesOnWrite() async throws {
        let (store, connection, fixture) = try await makeStore()
        defer { fixture.remove() }
        let clock = JournalClock(Self.now)
        let journal = DeviceLeaseJournal(store: store, clock: { clock.now })
        try await journal.load()

        let stale = record("P2", at: Self.now.addingTimeInterval(-8 * Self.day))
        try await journal.record([stale])
        let many = (0..<35).map { record("P1", at: Self.now, app: "com.\($0)") }
        for one in many { try await journal.record([one]) }

        let shown = await journal.snapshot()
        XCTAssertEqual(shown, Array(many.suffix(30).reversed()))
        let stored = try await store.journal()
        XCTAssertEqual(stored, shown)
        await connection.close()
    }

    /// What one write holds is newest last, as the command named it.
    func testOneWriteKeepsItsOrder() async throws {
        let (store, connection, fixture) = try await makeStore()
        defer { fixture.remove() }
        let journal = DeviceLeaseJournal(store: store, clock: { Self.now })
        try await journal.load()
        let install = record("P1", at: Self.now, what: "adb install")
        let uninstall = record("P1", at: Self.now, what: "adb uninstall")

        try await journal.record([install, uninstall])

        let shown = await journal.snapshot()
        XCTAssertEqual(shown, [uninstall, install])
        let stored = try await store.journal()
        XCTAssertEqual(stored, shown)
        await connection.close()
    }

    /// A record written after the clock stepped back is older than those
    /// before it, and takes its place by `at` in memory as in the table: a
    /// phone full to thirty then loses the oldest record in both, not the
    /// one at the bottom of memory.
    func testAClockSteppedBackKeepsMemoryInTheTablesOrder() async throws {
        let (store, connection, fixture) = try await makeStore()
        defer { fixture.remove() }
        let journal = DeviceLeaseJournal(store: store, clock: { Self.now })
        try await journal.load()
        let many = (0..<30).map { record("P1", at: Self.now.addingTimeInterval(Double(-$0)), app: "com.\($0)") }
        for one in many.reversed() { try await journal.record([one]) }
        let back = record("P1", at: Self.now.addingTimeInterval(-10.5), app: "com.back")
        let same = record("P1", at: Self.now, app: "com.same")

        try await journal.record([back])
        try await journal.record([same])

        let shown = await journal.snapshot()
        let stored = try await store.journal()
        XCTAssertEqual(shown, stored)
        XCTAssertEqual(
            shown.compactMap(\.app),
            ["com.same", "com.0"] + (1...10).map { "com.\($0)" } + ["com.back"] + (11...27).map { "com.\($0)" }
        )
        await connection.close()
    }

    /// A record that ages past the week between writes leaves the snapshot
    /// without waiting for the next write.
    func testASnapshotHidesWhatAgedOut() async throws {
        let (store, connection, fixture) = try await makeStore()
        defer { fixture.remove() }
        let clock = JournalClock(Self.now)
        let journal = DeviceLeaseJournal(store: store, clock: { clock.now })
        try await journal.load()
        try await journal.record([record("P1", at: Self.now)])

        clock.set(Self.now.addingTimeInterval(7 * Self.day + 1))

        let shown = await journal.snapshot()
        XCTAssertEqual(shown, [])
        await connection.close()
    }

    /// After a restart the journal reads what the last run wrote, and prunes
    /// what has aged out or overflowed since, in the table too.
    func testAJournalReloadedAfterARestartKeepsItsRecords() async throws {
        let fixture = try JournalDatabaseFixture()
        defer { fixture.remove() }
        let first = try SQLiteConnection(at: fixture.databaseURL)
        try await SchemaMigrator(connection: first).migrate()
        let before = DeviceLeaseJournal(store: SQLiteDeviceLeaseJournalStore(connection: first), clock: { Self.now })
        try await before.load()
        let aged = record("P2", at: Self.now.addingTimeInterval(-6 * Self.day))
        let kept = [
            record("P1", at: Self.now.addingTimeInterval(-60), app: nil, session: "s-2"),
            record("P1", at: Self.now, what: "devicectl device install app"),
        ]
        try await before.record([aged])
        for one in kept { try await before.record([one]) }
        await first.close()

        let second = try SQLiteConnection(at: fixture.databaseURL)
        try await SchemaMigrator(connection: second).migrate()
        let store = SQLiteDeviceLeaseJournalStore(connection: second)
        let later = Self.now.addingTimeInterval(2 * Self.day)
        let after = DeviceLeaseJournal(store: store, clock: { later })
        try await after.load()

        let shown = await after.snapshot()
        XCTAssertEqual(shown, Array(kept.reversed()))
        let stored = try await store.journal()
        XCTAssertEqual(stored, shown, "the load did not prune the table")
        await second.close()
    }

    /// The card may ask for all the journal keeps of a phone, and for no more.
    func testAPhoneKeepsAsManyAsTheCardMayShow() throws {
        let host = SettingHost(cores: 8, memoryBytes: 16 << 30)
        let rows = try XCTUnwrap(SettingCatalog(host: host)["panel.lease_rows"])
        guard case let .integer(range) = rows.kind(host) else { return XCTFail("\(rows)") }
        XCTAssertEqual(DeviceLeaseJournal.keptPerPhone, range.upperBound)
    }

    /// A load prunes what a store holds beyond thirty a phone, as a write does.
    func testTheLoadPrunesAnOverfullStore() async throws {
        let (store, connection, fixture) = try await makeStore()
        defer { fixture.remove() }
        let many = (0..<32).map { record("P1", at: Self.now.addingTimeInterval(Double(-$0))) }
        try await store.append(many)

        let journal = DeviceLeaseJournal(store: store, clock: { Self.now })
        try await journal.load()

        let shown = await journal.snapshot()
        XCTAssertEqual(shown, Array(many.prefix(30)))
        let stored = try await store.journal()
        XCTAssertEqual(stored, shown)
        await connection.close()
    }

    /// The memory a failover writes to keeps the table's order and its cut.
    func testTheFallbackMemoryKeepsTheJournalToo() async {
        let memory = BoundedMemoryPersistence()
        let early = record("P1", at: Self.now.addingTimeInterval(-60))
        let late = record("P1", at: Self.now)
        let same = record("P1", at: Self.now, what: "adb uninstall")
        let old = record("P2", at: Self.now.addingTimeInterval(-8 * Self.day))
        await memory.appendDeviceLeaseJournal([late, old])
        await memory.appendDeviceLeaseJournal([early, same])

        let all = await memory.deviceLeaseJournal()
        XCTAssertEqual(all, [same, late, early, old])

        await memory.pruneDeviceLeaseJournal(keep: 2, since: Self.now.addingTimeInterval(-7 * Self.day))
        let pruned = await memory.deviceLeaseJournal()
        XCTAssertEqual(pruned, [same, late])
    }

    private func makeStore() async throws -> (SQLiteDeviceLeaseJournalStore, SQLiteConnection, JournalDatabaseFixture) {
        let fixture = try JournalDatabaseFixture()
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        try await SchemaMigrator(connection: connection).migrate()
        return (SQLiteDeviceLeaseJournalStore(connection: connection), connection, fixture)
    }
}

private final class JournalClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ start: Date) { current = start }

    var now: Date { lock.withLock { current } }

    func set(_ date: Date) { lock.withLock { current = date } }
}

private struct JournalDatabaseFixture {
    let root: URL
    let databaseURL: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("saqlume-lease-journal-\(UUID().uuidString)", isDirectory: true)
        databaseURL = root.appendingPathComponent("saqlume.sqlite3")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}
