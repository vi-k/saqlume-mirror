import Foundation
import XCTest
@testable import SaqlumeCore

/// What the history says about a session that outlived the run watching it.
///
/// The owner asked why `arch` — a session he had been working in for three days —
/// was recorded as having ended in the same second it began. Every start of the
/// helper closed whatever the previous run had left open and dated the close by
/// the session's own start, and the upsert that would have written the session
/// again treated a closing time as final. Between them, a session that outlives a
/// restart was recorded forever as never having run.
final class SessionHistoryTests: XCTestCase {
    private let startedAt = Date(timeIntervalSince1970: 1_777_000_000)

    /// The same moment an interrupted incident is dated by, and for the same
    /// reason: nobody saw the session end, but the run was alive at its last
    /// sample, so that is the last moment the claim can be made honestly.
    func testASessionLeftOpenIsClosedAtTheLastMomentTheRunWasAlive() async throws {
        let root = try temporaryRoot()
        let url = root.appendingPathComponent("saqlume.sqlite3")
        let lastSample = startedAt.addingTimeInterval(3_600)

        let first = try await PersistentPersistence.open(at: url)
        try await insertOpenSession(into: first, id: "long-runner")
        try await insertHostSample(into: first, at: lastSample)
        await first.connection.close()

        let second = try await PersistentPersistence.open(at: url)
        defer { Task { await second.connection.close() } }

        let (state, endedAt) = try await session(named: "long-runner", in: second)
        XCTAssertEqual(state, "ended")
        XCTAssertEqual(
            try XCTUnwrap(endedAt),
            lastSample.timeIntervalSince1970,
            accuracy: 0.001
        )
    }

    /// A run that died before its first sample leaves nothing better to date it
    /// by. The start is then the only moment known, and the record says so rather
    /// than inventing one.
    func testWithNoSamplesTheOnlyMomentKnownIsTheStart() async throws {
        let root = try temporaryRoot()
        let url = root.appendingPathComponent("saqlume.sqlite3")

        let first = try await PersistentPersistence.open(at: url)
        try await insertOpenSession(into: first, id: "no-samples")
        await first.connection.close()

        let second = try await PersistentPersistence.open(at: url)
        defer { Task { await second.connection.close() } }

        let (_, endedAt) = try await session(named: "no-samples", in: second)
        XCTAssertEqual(
            try XCTUnwrap(endedAt),
            startedAt.timeIntervalSince1970,
            accuracy: 0.001
        )
    }

    /// The sweep closes a session on the assumption that the run watching it is
    /// over, which says nothing about the session. When the sampling cycle sees
    /// the same session alive this cycle, the row is about a session that never
    /// stopped, and the gap belongs to the samples rather than to its life.
    func testASessionSeenAliveAgainIsOpenAgain() async throws {
        let root = try temporaryRoot()
        let url = root.appendingPathComponent("saqlume.sqlite3")

        let first = try await PersistentPersistence.open(at: url)
        try await insertOpenSession(into: first, id: "long-runner")
        await first.connection.close()

        let second = try await PersistentPersistence.open(at: url)
        defer { Task { await second.connection.close() } }
        try await second.upsert(session: SessionPersistenceRecord(
            id: "long-runner",
            vendor: .claude,
            state: .working,
            cwdBasename: "project",
            startedAt: startedAt,
            endedAt: nil
        ))

        let (state, endedAt) = try await session(named: "long-runner", in: second)
        XCTAssertEqual(state, "working")
        XCTAssertNil(endedAt)
    }

    /// The deferred outbox speaks for a moment already past: a record buffered
    /// while the session was alive says nothing about whether it still is, and
    /// laid down after it ended it would raise the dead.
    func testADeferredReplayDoesNotReopenAClosedSession() async throws {
        let root = try temporaryRoot()
        let url = root.appendingPathComponent("saqlume.sqlite3")

        let first = try await PersistentPersistence.open(at: url)
        try await insertOpenSession(into: first, id: "long-runner")
        await first.connection.close()

        let second = try await PersistentPersistence.open(at: url)
        defer { Task { await second.connection.close() } }
        try await second.replay(sessions: [SessionPersistenceRecord(
            id: "long-runner",
            vendor: .claude,
            state: .working,
            cwdBasename: "project",
            startedAt: startedAt,
            endedAt: nil
        )])

        let (state, endedAt) = try await session(named: "long-runner", in: second)
        XCTAssertEqual(state, "ended")
        XCTAssertNotNil(endedAt)
    }

    /// A session a run watched end is ended, and stays ended at the moment it
    /// was seen to end.
    func testASessionThatReallyEndedKeepsItsEnding() async throws {
        let root = try temporaryRoot()
        let url = root.appendingPathComponent("saqlume.sqlite3")
        let endedAt = startedAt.addingTimeInterval(600)

        let store = try await PersistentPersistence.open(at: url)
        defer { Task { await store.connection.close() } }
        try await store.upsert(session: SessionPersistenceRecord(
            id: "finished",
            vendor: .codex,
            state: .ended,
            cwdBasename: "project",
            startedAt: startedAt,
            endedAt: endedAt
        ))
        try await store.upsert(session: SessionPersistenceRecord(
            id: "finished",
            vendor: .codex,
            state: .ended,
            cwdBasename: "project",
            startedAt: startedAt,
            endedAt: endedAt.addingTimeInterval(300)
        ))

        let (state, stored) = try await session(named: "finished", in: store)
        XCTAssertEqual(state, "ended")
        XCTAssertEqual(
            try XCTUnwrap(stored),
            endedAt.timeIntervalSince1970,
            accuracy: 0.001
        )
    }

    private func temporaryRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("sh-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    private func insertOpenSession(
        into store: PersistentPersistence,
        id: String
    ) async throws {
        try await store.connection.execute(
            """
            INSERT INTO sessions (id, vendor, state, cwd_basename, started_at, ended_at)
            VALUES (?, 'claude', 'working', 'project', ?, NULL)
            """,
            parameters: [.text(id), .double(startedAt.timeIntervalSince1970)]
        )
    }

    private func insertHostSample(
        into store: PersistentPersistence,
        at moment: Date
    ) async throws {
        try await store.connection.execute(
            """
            INSERT INTO host_samples (
                captured_at, cpu_percent, memory_used_bytes, memory_total_bytes,
                memory_compressed_bytes, memory_pressure, swap_delta_bytes,
                thermal_state, disk_free_bytes, disk_free_percent, user_process_count
            )
            VALUES (?, 0, 1, 2, 0, 'normal', 0, 'nominal', 1, 50, 1)
            """,
            parameters: [.double(moment.timeIntervalSince1970)]
        )
    }

    private func session(
        named id: String,
        in store: PersistentPersistence
    ) async throws -> (state: String, endedAt: Double?) {
        let rows = try await store.connection.rows(
            "SELECT state, ended_at FROM sessions WHERE id = ?",
            parameters: [.text(id)]
        )
        let row = try XCTUnwrap(rows.first)
        guard case let .text(state) = row["state"] else {
            throw XCTSkip("a session without a state")
        }
        if case let .double(endedAt) = row["ended_at"] { return (state, endedAt) }
        return (state, nil)
    }
}
