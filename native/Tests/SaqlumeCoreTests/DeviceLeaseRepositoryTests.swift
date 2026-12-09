import Foundation
import XCTest
@testable import SaqlumeCore

final class DeviceLeaseRepositoryTests: XCTestCase {
    fileprivate func makeStore() async throws -> (SQLiteDeviceLeaseStore, SQLiteConnection, LeaseDatabaseFixture) {
        let fixture = try LeaseDatabaseFixture()
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        try await SchemaMigrator(connection: connection).migrate()
        return (SQLiteDeviceLeaseStore(connection: connection), connection, fixture)
    }

    private func lease(
        _ device: String, holder: LeaseHolder, until: Double = 2_000, apps: [String] = []
    ) -> DeviceLease {
        DeviceLease(
            device: device,
            platform: .android,
            holder: holder,
            until: Date(timeIntervalSince1970: until),
            apps: apps,
            takenAt: Date(timeIntervalSince1970: 1_000)
        )
    }

    /// Version 17 adds the table of phone leases and leaves the others alone.
    func testMigrationSeventeenCreatesTable() async throws {
        let fixture = try LeaseDatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        for version in Int64(1)...16 {
            try await connection.executeScript(
                try SchemaMigrator.bundledMigration(version: version)
            )
        }
        let before = try await connection.textColumn(
            "SELECT name FROM sqlite_schema WHERE name = ?",
            parameters: [.text("device_leases")]
        )
        XCTAssertEqual(before, [])

        try await SchemaMigrator(connection: connection).migrate()

        let columns = try await connection.textColumn(
            "SELECT name FROM pragma_table_info('device_leases') ORDER BY cid"
        )
        XCTAssertEqual(columns, [
            "device", "platform", "holder_kind", "holder_vendor", "holder_session",
            "until", "apps", "taken_at", "claim", "holder_process",
        ])
        let version = try await connection.intScalar("PRAGMA user_version")
        XCTAssertEqual(version, SchemaMigrator.latestVersion)
        await connection.close()
    }

    func testSavedLeaseComesBack() async throws {
        let (store, connection, fixture) = try await makeStore()
        defer { fixture.remove() }
        let session = lease(
            "RZCXC0LYZ8Y",
            holder: .session(vendor: .claude, sessionID: "abc-123"),
            apps: ["com.example.app", "com.example.two"]
        )
        let owner = DeviceLease(
            device: "00008110-001600DE0E0B801E",
            platform: .ios,
            holder: .owner,
            until: Date(timeIntervalSince1970: 3_000.5),
            apps: [],
            takenAt: Date(timeIntervalSince1970: 1_500)
        )
        try await store.save(session)
        try await store.save(owner)

        let all = try await store.all()

        XCTAssertEqual(Set(all.map(\.device)), [session.device, owner.device])
        XCTAssertEqual(all.first { $0.device == session.device }, session)
        XCTAssertEqual(all.first { $0.device == owner.device }, owner)
        await connection.close()
    }

    /// A claim comes back a claim, and saving the begun lease over it clears it.
    func testAClaimComesBack() async throws {
        let (store, connection, fixture) = try await makeStore()
        defer { fixture.remove() }
        var claim = lease("P1", holder: .session(vendor: .claude, sessionID: "abc"))
        claim.claim = true
        try await store.save(claim)
        let read = try await store.all()
        XCTAssertEqual(read, [claim])

        try await store.save(lease("P1", holder: .session(vendor: .claude, sessionID: "abc")))
        let begun = try await store.all()
        XCTAssertEqual(begun.map(\.claim), [false])
        await connection.close()
    }

    /// The holder's process comes back with the lease, and saving one
    /// without it clears it: a holder of no known process (task 179).
    func testTheHoldersProcessComesBack() async throws {
        let (store, connection, fixture) = try await makeStore()
        defer { fixture.remove() }
        var held = lease("P1", holder: .session(vendor: .claude, sessionID: "abc"))
        held.process = ProcessIdentity(pid: 4_141, startTime: 1_765_000_000_123_456, uid: 501)
        try await store.save(held)
        let read = try await store.all()
        XCTAssertEqual(read, [held])

        try await store.save(lease("P1", holder: .session(vendor: .codex, sessionID: "thread")))
        let shared = try await store.all()
        XCTAssertEqual(shared.map(\.process), [nil])
        await connection.close()
    }

    /// Version 21 adds the claim, and a lease written before it is a lease
    /// begun.
    func testMigrationTwentyOneReadsAnOlderLeaseAsBegun() async throws {
        let fixture = try LeaseDatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        for version in Int64(1)...20 {
            try await connection.executeScript(
                try SchemaMigrator.bundledMigration(version: version)
            )
        }
        try await connection.execute(
            """
            INSERT INTO device_leases (device, platform, holder_kind, until, taken_at)
            VALUES ('P1', 'android', 'owner', 2000, 1000)
            """
        )

        try await SchemaMigrator(connection: connection).migrate()

        let all = try await SQLiteDeviceLeaseStore(connection: connection).all()
        XCTAssertEqual(all, [lease("P1", holder: .owner)])
        await connection.close()
    }

    func testSaveReplacesLeaseOfSameDevice() async throws {
        let (store, connection, fixture) = try await makeStore()
        defer { fixture.remove() }
        try await store.save(lease("P1", holder: .owner))
        let next = lease(
            "P1", holder: .session(vendor: .codex, sessionID: "t1"), until: 9_000, apps: ["a.b"]
        )
        try await store.save(next)

        let all = try await store.all()

        XCTAssertEqual(all, [next])
        await connection.close()
    }

    func testDeleteForgetsDevice() async throws {
        let (store, connection, fixture) = try await makeStore()
        defer { fixture.remove() }
        try await store.save(lease("P1", holder: .owner))
        try await store.save(lease("P2", holder: .owner))

        try await store.delete(device: "P1")
        try await store.delete(device: "P1")

        let all = try await store.all()
        XCTAssertEqual(all.map(\.device), ["P2"])
        await connection.close()
    }

    func testRowThatDoesNotParseIsSkipped() async throws {
        let (store, connection, fixture) = try await makeStore()
        defer { fixture.remove() }
        try await store.save(lease("P1", holder: .owner))
        try await connection.execute(
            """
            INSERT INTO device_leases (device, platform, holder_kind, until, taken_at)
            VALUES ('P2', 'symbian', 'owner', 1, 1)
            """
        )

        let all = try await store.all()

        XCTAssertEqual(all.map(\.device), ["P1"])
        await connection.close()
    }

    func testTheFallbackMemoryKeepsLeasesToo() async {
        let memory = BoundedMemoryPersistence()
        let one = lease("P1", holder: .owner)
        await memory.saveDeviceLease(one)
        await memory.saveDeviceLease(lease("P2", holder: .owner))
        await memory.deleteDeviceLease("P2")

        let all = await memory.deviceLeases()

        XCTAssertEqual(all, [one])
    }
}

private struct LeaseDatabaseFixture {
    let root: URL
    let databaseURL: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("saqlume-lease-\(UUID().uuidString)", isDirectory: true)
        databaseURL = root.appendingPathComponent("saqlume.sqlite3")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}
