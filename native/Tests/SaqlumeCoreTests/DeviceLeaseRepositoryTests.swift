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
            "until", "apps", "taken_at", "claim", "holder_process", "furthest",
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

    /// How far a lease can be extended comes back with it, and saving one
    /// without the limit clears it.
    func testTheLimitOfALeaseComesBack() async throws {
        let (store, connection, fixture) = try await makeStore()
        defer { fixture.remove() }
        var held = lease("P1", holder: .session(vendor: .claude, sessionID: "abc"))
        held.furthest = Date(timeIntervalSince1970: 5_600.25)
        try await store.save(held)
        let read = try await store.all()
        XCTAssertEqual(read, [held])

        held.furthest = nil
        try await store.save(held)
        let cleared = try await store.all()
        XCTAssertEqual(cleared, [held])
        await connection.close()
    }

    /// Version 29 adds the limit, and a lease written before it has an hour
    /// past its end.
    func testMigrationTwentyNineGivesAnOlderLeaseAnHour() async throws {
        let (store, connection, fixture) = try await makeStore()
        defer { fixture.remove() }
        try await connection.executeScript(
            """
            ALTER TABLE process_membership DROP COLUMN own;
            ALTER TABLE device_leases DROP COLUMN furthest;
            PRAGMA user_version = 28;
            INSERT INTO device_leases (device, platform, holder_kind, until, taken_at)
            VALUES ('P1', 'android', 'owner', 2000, 1000);
            """)
        try await SchemaMigrator(connection: connection).migrate()
        let read = try await store.all()
        XCTAssertEqual(read, [lease("P1", holder: .owner)])
        XCTAssertEqual(read.first?.queuedLimit, Date(timeIntervalSince1970: 5_600))
        await connection.close()
    }

    private func waiter(_ id: String, since: Double, process: ProcessIdentity? = nil) -> LeaseWaiter {
        LeaseWaiter(
            holder: .session(vendor: .codex, sessionID: id), until: Date(timeIntervalSince1970: 9_000),
            since: Date(timeIntervalSince1970: since), process: process)
    }

    /// A phone's queue comes back in its order with its lease, a free
    /// phone's alone, and each write replaces the queue of that phone only.
    func testAQueueComesBackWithItsLease() async throws {
        let (store, connection, fixture) = try await makeStore()
        defer { fixture.remove() }
        let process = ProcessIdentity(pid: 4_141, startTime: 1_765_000_000_123_456, uid: 501)
        let leased = DeviceLeaseRecord(
            device: "P1", lease: lease("P1", holder: .owner),
            queue: [waiter("z", since: 1_100, process: process), waiter("a", since: 1_200), waiter("m", since: 1_300)],
            queuePlatform: .android)
        let free = DeviceLeaseRecord(device: "P2", queue: [waiter("b", since: 1_100)], queuePlatform: .ios)
        try await store.write(leased)
        try await store.write(free)
        let read = try await store.records()
        XCTAssertEqual(read, [leased, free])

        var shorter = leased
        shorter.queue.removeFirst()
        try await store.write(shorter)
        try await store.write(DeviceLeaseRecord(device: "P2"))
        let left = try await store.records()
        XCTAssertEqual(left, [shorter])
        await connection.close()
    }

    /// The devices a place names beside its own come back in their order. A
    /// list that does not read leaves a place for this device alone.
    func testThePlacesOfARequestForAnyOfSeveralComeBack() async throws {
        let (store, connection, fixture) = try await makeStore()
        defer { fixture.remove() }
        var several = waiter("b", since: 1_100)
        several.among = ["P2", "P1"]
        let record = DeviceLeaseRecord(
            device: "P1", queue: [waiter("a", since: 1_000), several], queuePlatform: .android)
        try await store.write(record)
        let read = try await store.records()
        XCTAssertEqual(read, [record])

        try await connection.execute("UPDATE device_lease_queue SET among = 'P2, P1' WHERE place = 1")
        let mended = try await store.records()
        XCTAssertEqual(mended.first?.queue, [waiter("a", since: 1_000), waiter("b", since: 1_100)])
        await connection.close()
    }

    /// Version 28 adds the devices named together, and every place from
    /// before it waits for its device alone.
    func testMigrationTwentyEightKeepsThePlacesFromBefore() async throws {
        let (store, connection, fixture) = try await makeStore()
        defer { fixture.remove() }
        try await connection.executeScript(
            """
            ALTER TABLE process_membership DROP COLUMN own;
            ALTER TABLE device_leases DROP COLUMN furthest;
            ALTER TABLE device_lease_queue DROP COLUMN among;
            PRAGMA user_version = 27;
            INSERT INTO device_lease_queue
                (device, place, platform, holder_kind, holder_vendor, holder_session, until, since)
            VALUES ('P1', 0, 'android', 'session', 'codex', 'a', 9000, 1100);
            """)
        try await SchemaMigrator(connection: connection).migrate()
        let read = try await store.records()
        XCTAssertEqual(read.first?.queue, [waiter("a", since: 1_100)])
        await connection.close()
    }

    /// The lease and the queue are written at once or not at all.
    func testAQueueThatCannotBeWrittenLeavesTheLeaseAsItWas() async throws {
        let (store, connection, fixture) = try await makeStore()
        defer { fixture.remove() }
        let before = lease("P1", holder: .owner)
        try await store.save(before)
        try await connection.executeScript(
            """
            CREATE TRIGGER refuse BEFORE INSERT ON device_lease_queue
            BEGIN SELECT RAISE(ABORT, 'refused'); END;
            """)
        do {
            try await store.write(DeviceLeaseRecord(
                device: "P1", lease: lease("P1", holder: .session(vendor: .claude, sessionID: "abc")),
                queue: [waiter("b", since: 1_100)], queuePlatform: .android))
            XCTFail("the write was to fail")
        } catch {}
        let read = try await store.records()
        XCTAssertEqual(read, [DeviceLeaseRecord(device: "P1", lease: before)])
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
        try await connection.execute(
            """
            INSERT INTO device_lease_queue
                (device, place, platform, holder_kind, holder_vendor, holder_session, until, since)
            VALUES ('P1', 0, 'android', 'session', 'hal', 'x', 9000, 1),
                   ('P1', 1, 'android', 'session', 'codex', 'b', 9000, 1100)
            """
        )

        let all = try await store.records()

        XCTAssertEqual(all.map(\.device), ["P1"])
        XCTAssertEqual(all.first?.queue, [waiter("b", since: 1_100)])
        await connection.close()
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
