#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import XCTest
@testable import SaqlumeCore

/// Which session claimed which process, kept across a restart of the helper
/// (`019_process_membership.sql`). The owner's word of 2026-11-05, «делай
/// сразу», after a `dart analyze` server had sat under launchd for four days
/// with nobody's name on it.
final class ProcessMembershipPersistenceTests: XCTestCase {
    private static let child = ProcessIdentity(pid: 4_242, startTime: 1_777_000_000_000_000, uid: 502)
    private static let other = ProcessIdentity(pid: 4_343, startTime: 1_777_000_100_000_000, uid: 502)

    // MARK: - The table

    /// Version 19 adds the table and leaves the others alone.
    func testMigrationNineteenCreatesTheTable() async throws {
        let (_, connection, root) = try await Self.store()
        defer { try? FileManager.default.removeItem(at: root) }
        let version = try await connection.intScalar("PRAGMA user_version")
        let tables = try await connection.textColumn(
            "SELECT name FROM sqlite_schema WHERE type = 'table' AND name = ?",
            parameters: [.text("process_membership")]
        )
        XCTAssertGreaterThanOrEqual(version ?? 0, 19)
        XCTAssertEqual(tables, ["process_membership"])
        await connection.close()
    }

    /// What is written is what a new connection reads: a claim, then the
    /// session renamed, then one process gone.
    func testTheChangesWrittenAreWhatTheNextStartReads() async throws {
        let (store, connection, root) = try await Self.store()
        defer { try? FileManager.default.removeItem(at: root) }
        var memory = DescendantMembership()
        memory.remember(sessionID: "session-a", label: "solo", descendants: [Self.child, Self.other])
        try await store.apply(memory.changes(since: DescendantMembership()))
        var disk = memory

        memory.remember(sessionID: "session-a", label: "solo-2", descendants: [])
        memory.forgetProcessesThatAreGone(alive: [Self.child])
        try await store.apply(memory.changes(since: disk))
        disk = memory
        await connection.close()

        let reopened = try SQLiteConnection(at: root.appendingPathComponent("saqlume.sqlite3"))
        let read = try await SQLiteProcessMembershipStore(connection: reopened).all()
        XCTAssertEqual(read, [MembershipClaim(identity: Self.child, sessionID: "session-a", label: "solo-2")])
        XCTAssertEqual(DescendantMembership(claims: read), disk)
        await reopened.close()
    }

    /// The start time is microseconds since 1970 and read back exactly, and a
    /// session never heard by name reads back without one.
    func testAClaimReadsBackExactlyWithoutALabelToo() async throws {
        let (store, connection, root) = try await Self.store()
        defer { try? FileManager.default.removeItem(at: root) }
        let nameless = MembershipClaim(identity: Self.other, sessionID: "session-b", label: nil)
        try await store.apply(MembershipChanges(claimed: [nameless]))

        let read = try await store.all()

        XCTAssertEqual(read, [nameless])
        await connection.close()
    }

    /// What a closed session left is saqlume's load only when the session was
    /// the owner's own, and the mark outlives the session and a restart; a row
    /// from before the mark is the owner's own (task 606).
    func testTheMarkOfAnOwnSessionReadsBack() async throws {
        let (store, connection, root) = try await Self.store()
        defer { try? FileManager.default.removeItem(at: root) }
        var memory = DescendantMembership()
        memory.remember(sessionID: "session-a", label: "solo", descendants: [Self.child])
        memory.mark("session-a", own: false)
        try await store.apply(memory.changes(since: DescendantMembership()))
        var read = DescendantMembership(claims: try await store.all())
        XCTAssertFalse(read.isOwn("session-a"))

        memory.mark("session-a", own: true)
        try await store.apply(memory.changes(since: read))
        read = DescendantMembership(claims: try await store.all())
        XCTAssertTrue(read.isOwn("session-a"))

        try await connection.executeTransaction([
            SQLiteStatement("UPDATE process_membership SET own = NULL", parameters: [])
        ])
        read = DescendantMembership(claims: try await store.all())
        XCTAssertTrue(read.isOwn("session-a"))
        await connection.close()
    }

    // MARK: - Through the helper

    /// The seam this ships through: a session claims a child; the session ends,
    /// the child goes to launchd, and the helper restarts. The new helper still
    /// names the session on the child's row and calls it an orphan, though it
    /// never saw the tree — and the child is idle, which an orphan may be.
    func testAnOrphanIsStillItsSessionsAfterTheHelperRestarts() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [Self.sessionWithChild(), Self.orphanedChild()]
        )
        defer { fixture.remove() }

        let first = try await fixture.start()
        fixture.clock.advance(by: 5)
        await first.daemon.runSamplingCycle()
        let claimed = await first.daemon.descendantMembership.sessionID(of: Self.childIdentity)
        XCTAssertNotNil(claimed, "the first helper did not claim the child")
        // The drain the cycle scheduled, so the claim is on disk before the stop.
        await first.daemon.drainPersistence()
        await first.runtime.shutdown()

        let second = try await fixture.start()
        fixture.clock.advance(by: 5)
        await second.daemon.runSamplingCycle()
        let rows = await second.daemon.shared.snapshot()?.topConsumers ?? []
        let row = try XCTUnwrap(rows.first { $0.pid == Self.childIdentity.pid }, "no row for the orphan: \(rows)")

        XCTAssertEqual(row.orphaned, true)
        XCTAssertEqual(row.sessionID, claimed)
        XCTAssertNotNil(row.sessionName)
        await second.runtime.shutdown()
    }

    // MARK: - Fixtures

    private static func store() async throws -> (SQLiteProcessMembershipStore, SQLiteConnection, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("saqlume-membership-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let connection = try SQLiteConnection(at: root.appendingPathComponent("saqlume.sqlite3"))
        try await SchemaMigrator(connection: connection).migrate()
        return (SQLiteProcessMembershipStore(connection: connection), connection, root)
    }

    private static let startedAt = UInt64(Date(timeIntervalSince1970: 1_999_996_400).timeIntervalSince1970 * 1_000_000)
    private static let rootIdentity = ProcessIdentity(pid: 42, startTime: startedAt, uid: getuid())
    private static let childIdentity = ProcessIdentity(pid: 43, startTime: startedAt, uid: getuid())

    private static func sessionWithChild() -> [ProcessSnapshot] {
        [
            ProcessSnapshot(
                identity: rootIdentity,
                parentPID: 1,
                resolvedExecutablePath:
                    "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex",
                cwd: "/private/project",
                cpuPercent: MachineCPUShare(percent: 0),
                residentBytes: 1_024,
                basename: "codex"
            ),
            child(parentPID: 42),
        ]
    }

    private static func orphanedChild() -> [ProcessSnapshot] {
        [child(parentPID: 1)]
    }

    private static func child(parentPID: Int32) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: childIdentity,
            parentPID: parentPID,
            resolvedExecutablePath: "/opt/homebrew/bin/dart",
            cwd: "/private/project",
            cpuPercent: MachineCPUShare(percent: 0),
            residentBytes: 1_024,
            basename: "dart"
        )
    }
}
