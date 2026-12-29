import Foundation
import XCTest
@testable import SaqlumeCore

final class RetentionServiceTests: XCTestCase {
    func testRetentionLeavesNothingHalfTrimmedWhenOneDeletionFails() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("rt-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = try await PersistentPersistence.open(
            at: root.appendingPathComponent("saqlume.sqlite3")
        )
        try await store.insert(host: try HostSample(
            capturedAt: Date(timeIntervalSince1970: 1_000),
            cpuPercent: MachineCPUShare(percent: 1),
            memoryUsedBytes: 1,
            memoryTotalBytes: 2
        ))
        // The last of the five deletions cannot run, so the first one must not stand:
        // half-trimmed retention leaves the window honoured for some records only.
        try await store.connection.execute("DROP TABLE incidents")
        let service = RetentionService(connection: store.connection)

        var failed = false
        do {
            _ = try await service.run(now: Date(timeIntervalSince1970: 10_000_000))
        } catch {
            failed = true
        }

        let survivors = try await store.connection.intScalar(
            "SELECT COUNT(*) FROM host_samples"
        )
        await store.connection.close()
        XCTAssertTrue(failed)
        XCTAssertEqual(survivors, 1, "the whole retention pass must roll back")
    }

    func testOpeningTheDatabaseClosesRowsLeftOpenByAPreviousRun() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ro-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("saqlume.sqlite3")
        let seeded = try await PersistentPersistence.open(at: url)
        try await seeded.connection.execute(
            """
            INSERT INTO sessions (id, vendor, state, cwd_basename, started_at, ended_at)
            VALUES ('abandoned', 'codex', 'working', 'project', 100, NULL)
            """
        )
        try await seeded.connection.execute(
            """
            INSERT INTO incidents (id, rule_id, severity, status, message, opened_at, closed_at)
            VALUES ('open-incident', 'memory_pressure', 'warning', 'active', 'x', 100, NULL)
            """
        )
        // The run kept sampling for a while after the incident opened, and then
        // died. This row is the last moment it is known to have been alive.
        try await seeded.connection.execute(
            """
            INSERT INTO host_samples (
                captured_at, cpu_percent, memory_used_bytes, memory_total_bytes,
                memory_compressed_bytes, memory_pressure, swap_delta_bytes,
                thermal_state, disk_free_bytes, disk_free_percent, user_process_count
            ) VALUES (250, 1, 1, 2, 0, 'normal', 0, 'nominal', 1, 50, 1)
            """
        )
        await seeded.connection.close()

        let reopened = try await PersistentPersistence.open(at: url)

        let sessionEnd = try await reopened.connection.rows(
            "SELECT ended_at FROM sessions WHERE id = 'abandoned'"
        )
        let incident = try await reopened.connection.rows(
            "SELECT status, closed_at FROM incidents WHERE id = 'open-incident'"
        )
        await reopened.connection.close()
        XCTAssertEqual(
            sessionEnd.first?["ended_at"],
            .double(250),
            "a session dated by its own start would say it ran no time at all"
        )
        XCTAssertEqual(
            incident.first?["status"],
            .text(IncidentStatus.interrupted.rawValue),
            "an incident nobody watched end must not read as a recovery"
        )
        XCTAssertEqual(
            incident.first?["closed_at"],
            .double(250),
            "it held at least until the last moment the run was known alive"
        )
    }

    /// A run that died before its first sample leaves nothing to date the closing
    /// by. The opening moment is then the only moment known, and a duration of
    /// zero is what the row honestly holds.
    func testAnInterruptedIncidentFallsBackToItsOpeningWhenNothingWasSampled() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ro-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("saqlume.sqlite3")
        let seeded = try await PersistentPersistence.open(at: url)
        try await seeded.connection.execute(
            """
            INSERT INTO incidents (id, rule_id, severity, status, message, opened_at, closed_at)
            VALUES ('unwatched', 'memory_pressure', 'warning', 'active', 'x', 100, NULL)
            """
        )
        await seeded.connection.close()

        let reopened = try await PersistentPersistence.open(at: url)
        let row = try await reopened.connection.rows(
            "SELECT status, closed_at FROM incidents WHERE id = 'unwatched'"
        )
        await reopened.connection.close()

        XCTAssertEqual(row.first?["status"], .text(IncidentStatus.interrupted.rawValue))
        XCTAssertEqual(row.first?["closed_at"], .double(100))
    }

    /// A sample older than the incident must not drag the closing backwards: an
    /// incident cannot close before it opened.
    func testAnInterruptedIncidentNeverClosesBeforeItOpened() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ro-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("saqlume.sqlite3")
        let seeded = try await PersistentPersistence.open(at: url)
        try await seeded.connection.execute(
            """
            INSERT INTO incidents (id, rule_id, severity, status, message, opened_at, closed_at)
            VALUES ('opened-last', 'memory_pressure', 'warning', 'active', 'x', 400, NULL)
            """
        )
        try await seeded.connection.execute(
            """
            INSERT INTO host_samples (
                captured_at, cpu_percent, memory_used_bytes, memory_total_bytes,
                memory_compressed_bytes, memory_pressure, swap_delta_bytes,
                thermal_state, disk_free_bytes, disk_free_percent, user_process_count
            ) VALUES (250, 1, 1, 2, 0, 'normal', 0, 'nominal', 1, 50, 1)
            """
        )
        await seeded.connection.close()

        let reopened = try await PersistentPersistence.open(at: url)
        let row = try await reopened.connection.rows(
            "SELECT closed_at FROM incidents WHERE id = 'opened-last'"
        )
        await reopened.connection.close()

        XCTAssertEqual(row.first?["closed_at"], .double(400))
    }

    func testStopAuditDetailsCascadeOnlyAfterThirtyDayEventBoundary() async throws {
        let fixture = try RetentionDatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        try await SchemaMigrator(connection: connection).migrate()
        let now = try utcDate("2026-08-20T12:00:00Z")
        let boundary = now.addingTimeInterval(-30 * 24 * 60 * 60)
        try await connection.executeTransaction([
            SQLiteStatement(
                "INSERT INTO events (id, type, occurred_at) VALUES (?, ?, ?)",
                parameters: [.text("stop-result"), .text("stop_audit"), .double(boundary.timeIntervalSince1970)]
            ),
            SQLiteStatement(
                "INSERT INTO stop_audits (event_id, version, result_id, record_json) VALUES (?, ?, ?, ?)",
                parameters: [
                    .text("stop-result"), .int(1),
                    .text("AwMDAwMDAwMDAwMDAwMDAw"), .text("{\"version\":1}"),
                ]
            ),
        ])

        let atBoundary = try await RetentionService(connection: connection).run(now: now)
        let retained = try await connection.intScalar("SELECT COUNT(*) FROM stop_audits")
        let afterBoundary = try await RetentionService(connection: connection).run(
            now: now.addingTimeInterval(1)
        )
        let cascaded = try await connection.intScalar("SELECT COUNT(*) FROM stop_audits")

        XCTAssertEqual(atBoundary.eventsDeleted, 0)
        XCTAssertEqual(retained, 1)
        XCTAssertEqual(afterBoundary.eventsDeleted, 1)
        XCTAssertEqual(cascaded, 0)
        await connection.close()
    }

    func testIncidentRetentionAgeBeginsWhenIncidentCompletes() async throws {
        let fixture = try RetentionDatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        try await SchemaMigrator(connection: connection).migrate()
        let completedAt = try utcDate("2026-07-20T12:00:00Z")
        let events = EventRepository(connection: connection, clock: { completedAt })
        try await events.upsert(incident: Incident(
            id: "long-running",
            ruleID: "cpu",
            severity: "critical",
            status: IncidentStatus.recovered.rawValue,
            message: "Recovered",
            openedAt: completedAt.addingTimeInterval(-60 * 24 * 60 * 60)
        ))

        let beforeThirtyDays = try await RetentionService(connection: connection).run(
            now: completedAt.addingTimeInterval(30 * 24 * 60 * 60)
        )
        let atThirtyDays = try await connection.intScalar(
            "SELECT COUNT(*) FROM incidents WHERE id = ?",
            parameters: [.text("long-running")]
        )
        let afterThirtyDays = try await RetentionService(connection: connection).run(
            now: completedAt.addingTimeInterval(30 * 24 * 60 * 60 + 1)
        )
        let afterBoundary = try await connection.intScalar(
            "SELECT COUNT(*) FROM incidents WHERE id = ?",
            parameters: [.text("long-running")]
        )

        XCTAssertEqual(beforeThirtyDays.incidentsDeleted, 0)
        XCTAssertEqual(atThirtyDays, 1)
        XCTAssertEqual(afterThirtyDays.incidentsDeleted, 1)
        XCTAssertEqual(afterBoundary, 0)
        await connection.close()
    }

    /// Task 565: a week of charts is of the computer alone.
    func testAWeekKeepsTheComputersMeasurementsAndADayOfTheSessions() async throws {
        let fixture = try RetentionDatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        try await SchemaMigrator(connection: connection).migrate()
        let samples = SampleRepository(connection: connection)
        let now = try utcDate("2026-08-20T12:00:00Z")
        for hours in [2, 7, 30, 169] {
            let at = now.addingTimeInterval(-TimeInterval(hours) * 60 * 60)
            try await samples.insert(host: host(at: at, cpu: Double(hours)))
            try await samples.insert(agent: AgentSample(
                sessionID: "at-\(hours)", capturedAt: at, cpuPercent: MachineCPUShare(percent: 1), memoryBytes: 1))
        }
        func left() async throws -> [Int64?] {
            [try await connection.intScalar("SELECT COUNT(*) FROM host_samples"),
             try await connection.intScalar("SELECT COUNT(*) FROM agent_samples")]
        }
        let service = RetentionService(connection: connection)
        _ = try await service.run(now: now, keeping: RetentionTerms(samplesHours: 168))
        var counts = try await left()
        XCTAssertEqual(counts, [3, 2])
        _ = try await service.run(now: now, keeping: RetentionTerms(samplesHours: 6))
        counts = try await left()
        XCTAssertEqual(counts, [1, 1])
        await connection.close()
    }

    func testRunDeletesOnlyRowsStrictlyOlderThanRetentionBoundaries() async throws {
        let fixture = try RetentionDatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        try await SchemaMigrator(connection: connection).migrate()
        let samples = SampleRepository(connection: connection)
        let events = EventRepository(connection: connection)
        let now = try utcDate("2026-08-20T12:00:00Z")
        let sampleBoundary = now.addingTimeInterval(-24 * 60 * 60)
        let durableBoundary = now.addingTimeInterval(-30 * 24 * 60 * 60)

        try await samples.insert(host: host(at: sampleBoundary.addingTimeInterval(-1), cpu: 1))
        try await samples.insert(host: host(at: sampleBoundary, cpu: 2))
        try await samples.insert(agent: AgentSample(
            sessionID: "old-agent",
            capturedAt: sampleBoundary.addingTimeInterval(-1),
            cpuPercent: MachineCPUShare(percent: 1),
            memoryBytes: 1
        ))
        try await samples.insert(agent: AgentSample(
            sessionID: "boundary-agent",
            capturedAt: sampleBoundary,
            cpuPercent: MachineCPUShare(percent: 2),
            memoryBytes: 2
        ))
        try await events.append(event: ImportantEvent(
            id: "old-audit",
            type: "stop_audit",
            occurredAt: durableBoundary.addingTimeInterval(-1)
        ))
        try await events.append(event: ImportantEvent(
            id: "boundary-event",
            type: "important",
            occurredAt: durableBoundary
        ))
        try await insertSession(
            id: "completed-old",
            startedAt: durableBoundary.addingTimeInterval(-100),
            endedAt: durableBoundary.addingTimeInterval(-1),
            connection: connection
        )
        try await insertSession(
            id: "completed-boundary",
            startedAt: durableBoundary.addingTimeInterval(-100),
            endedAt: durableBoundary,
            connection: connection
        )
        try await insertSession(
            id: "active-old",
            startedAt: durableBoundary.addingTimeInterval(-1_000),
            endedAt: nil,
            connection: connection
        )
        try await insertIncident(
            id: "closed-old",
            closedAt: durableBoundary.addingTimeInterval(-1),
            connection: connection
        )
        try await insertIncident(
            id: "closed-boundary",
            closedAt: durableBoundary,
            connection: connection
        )
        try await insertIncident(id: "active-incident", closedAt: nil, connection: connection)

        let result = try await RetentionService(connection: connection).run(now: now)

        XCTAssertEqual(result, RetentionResult(
            hostSamplesDeleted: 1,
            agentSamplesDeleted: 1,
            eventsDeleted: 1,
            sessionsDeleted: 1,
            incidentsDeleted: 1
        ))
        let hostCPUs = try await connection.rows(
            "SELECT cpu_percent FROM host_samples ORDER BY id"
        ).compactMap { row -> Double? in
            guard case let .double(value)? = row["cpu_percent"] else { return nil }
            return value
        }
        let agentIDs = try await connection.textColumn(
            "SELECT session_id FROM agent_samples ORDER BY id"
        )
        let eventIDs = try await connection.textColumn("SELECT id FROM events ORDER BY id")
        let sessionIDs = try await connection.textColumn("SELECT id FROM sessions ORDER BY id")
        let incidentIDs = try await connection.textColumn("SELECT id FROM incidents ORDER BY id")
        XCTAssertEqual(hostCPUs, [2])
        XCTAssertEqual(agentIDs, ["boundary-agent"])
        XCTAssertEqual(eventIDs, ["boundary-event"])
        XCTAssertEqual(
            Set(sessionIDs),
            Set(["active-old", "boundary-agent", "completed-boundary", "old-agent"])
        )
        XCTAssertEqual(Set(incidentIDs), Set(["active-incident", "closed-boundary"]))
        await connection.close()
    }

    func testRunDeletesNoMoreThanFiveHundredRowsAcrossAllTables() async throws {
        let fixture = try RetentionDatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        try await SchemaMigrator(connection: connection).migrate()
        let now = try utcDate("2026-08-20T12:00:00Z")
        let old = now.addingTimeInterval(-31 * 24 * 60 * 60).timeIntervalSince1970
        let statements = (0..<501).map { index in
            SQLiteStatement(
                "INSERT INTO events (id, type, occurred_at) VALUES (?, ?, ?)",
                parameters: [.text("event-\(index)"), .text("important"), .double(old)]
            )
        }
        try await connection.executeTransaction(statements)

        let first = try await RetentionService(connection: connection).run(now: now, batchSize: 9_999)
        let remainingAfterFirst = try await connection.intScalar("SELECT COUNT(*) FROM events")
        let second = try await RetentionService(connection: connection).run(now: now)
        let remainingAfterSecond = try await connection.intScalar("SELECT COUNT(*) FROM events")

        XCTAssertEqual(first.totalDeleted, 500)
        XCTAssertEqual(first.eventsDeleted, 500)
        XCTAssertEqual(remainingAfterFirst, 1)
        XCTAssertEqual(second.totalDeleted, 1)
        XCTAssertEqual(remainingAfterSecond, 0)
        await connection.close()
    }

    func testCompletedSessionWaitsForSampleRetentionWithoutCascadeExceedingBudget() async throws {
        let fixture = try RetentionDatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        try await SchemaMigrator(connection: connection).migrate()
        let now = try utcDate("2026-08-20T12:00:00Z")
        let sampleBoundary = now.addingTimeInterval(-24 * 60 * 60)
        let completedAt = now.addingTimeInterval(-31 * 24 * 60 * 60)
        try await insertSession(
            id: "crowded-completed",
            startedAt: completedAt.addingTimeInterval(-60),
            endedAt: completedAt,
            connection: connection
        )
        var statements = (0..<499).map { index in
            SQLiteStatement(
                "INSERT INTO agent_samples (session_id, captured_at, cpu_percent, memory_bytes) VALUES (?, ?, ?, ?)",
                parameters: [
                    .text("crowded-completed"),
                    .double(sampleBoundary.addingTimeInterval(-Double(index + 1)).timeIntervalSince1970),
                    .double(Double(index)),
                    .int(Int64(index)),
                ]
            )
        }
        statements.append(SQLiteStatement(
            "INSERT INTO agent_samples (session_id, captured_at, cpu_percent, memory_bytes) VALUES (?, ?, ?, ?)",
            parameters: [
                .text("crowded-completed"), .double(sampleBoundary.timeIntervalSince1970),
                .double(499), .int(499),
            ]
        ))
        statements.append(SQLiteStatement(
            "INSERT INTO agent_samples (session_id, captured_at, cpu_percent, memory_bytes) VALUES (?, ?, ?, ?)",
            parameters: [
                .text("crowded-completed"),
                .double(sampleBoundary.addingTimeInterval(1).timeIntervalSince1970),
                .double(500), .int(500),
            ]
        ))
        try await connection.executeTransaction(statements)

        let rowsBefore = try await physicalRows(connection: connection)
        let first = try await RetentionService(connection: connection).run(now: now)
        let rowsAfterFirst = try await physicalRows(connection: connection)
        let protectedTimestamps = try await connection.rows(
            "SELECT captured_at FROM agent_samples ORDER BY captured_at"
        ).compactMap { row -> Double? in
            guard case let .double(value)? = row["captured_at"] else { return nil }
            return value
        }
        let parentAfterFirst = try await connection.intScalar(
            "SELECT COUNT(*) FROM sessions WHERE id = ?",
            parameters: [.text("crowded-completed")]
        )

        let later = now.addingTimeInterval(25 * 60 * 60)
        let second = try await RetentionService(connection: connection).run(now: later)
        let rowsAfterSecond = try await physicalRows(connection: connection)

        XCTAssertEqual(rowsBefore - rowsAfterFirst, 499)
        XCTAssertLessThanOrEqual(rowsBefore - rowsAfterFirst, 500)
        XCTAssertEqual(first.agentSamplesDeleted, 499)
        XCTAssertEqual(first.sessionsDeleted, 0)
        XCTAssertEqual(protectedTimestamps, [
            sampleBoundary.timeIntervalSince1970,
            sampleBoundary.addingTimeInterval(1).timeIntervalSince1970,
        ])
        XCTAssertEqual(parentAfterFirst, 1)
        XCTAssertEqual(second.agentSamplesDeleted, 2)
        XCTAssertEqual(second.sessionsDeleted, 1)
        XCTAssertEqual(second.totalDeleted, 3)
        XCTAssertEqual(rowsAfterSecond, 0)
        await connection.close()
    }

    private func host(at date: Date, cpu: Double) throws -> HostSample {
        try HostSample(
            capturedAt: date,
            cpuPercent: MachineCPUShare(percent: cpu),
            memoryUsedBytes: 1,
            memoryTotalBytes: 2
        )
    }

    private func insertSession(
        id: String,
        startedAt: Date,
        endedAt: Date?,
        connection: SQLiteConnection
    ) async throws {
        try await connection.execute(
            "INSERT INTO sessions (id, vendor, state, cwd_basename, started_at, ended_at) VALUES (?, ?, ?, ?, ?, ?)",
            parameters: [
                .text(id), .text("codex"), .text(endedAt == nil ? "active" : "ended"),
                .text("project"), .double(startedAt.timeIntervalSince1970),
                endedAt.map { .double($0.timeIntervalSince1970) } ?? .null,
            ]
        )
    }

    private func insertIncident(
        id: String,
        closedAt: Date?,
        connection: SQLiteConnection
    ) async throws {
        try await connection.execute(
            "INSERT INTO incidents (id, rule_id, severity, status, message, opened_at, closed_at) VALUES (?, ?, ?, ?, ?, ?, ?)",
            parameters: [
                .text(id), .text("cpu"), .text("warning"),
                .text(closedAt == nil ? "active" : "closed"), .text("CPU"), .double(1),
                closedAt.map { .double($0.timeIntervalSince1970) } ?? .null,
            ]
        )
    }

    private func physicalRows(connection: SQLiteConnection) async throws -> Int {
        let sessions = try await connection.intScalar("SELECT COUNT(*) FROM sessions") ?? 0
        let agentSamples = try await connection.intScalar("SELECT COUNT(*) FROM agent_samples") ?? 0
        return Int(sessions + agentSamples)
    }

    private func utcDate(_ value: String) throws -> Date {
        try XCTUnwrap(ISO8601DateFormatter().date(from: value))
    }
}

private struct RetentionDatabaseFixture {
    let root: URL
    let databaseURL: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("saqlume-retention-\(UUID().uuidString)", isDirectory: true)
        databaseURL = root.appendingPathComponent("saqlume.sqlite3")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}
