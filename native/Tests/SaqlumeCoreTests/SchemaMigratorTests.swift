import Foundation
import XCTest
@testable import SaqlumeCore

final class SchemaMigratorTests: XCTestCase {
    func testBundledMigrationsCreateVersionThreeSchemaWithRequiredPragmas() async throws {
        let fixture = try DatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)

        try await SchemaMigrator(connection: connection).migrate()

        let journalMode = try await connection.textScalar("PRAGMA journal_mode")
        let foreignKeys = try await connection.intScalar("PRAGMA foreign_keys")
        let busyTimeout = try await connection.intScalar("PRAGMA busy_timeout")
        let version = try await connection.intScalar("PRAGMA user_version")
        let tableNames = try await connection.textColumn(
            "SELECT name FROM sqlite_schema WHERE type = ? AND name NOT LIKE ? ORDER BY name",
            parameters: [.text("table"), .text("sqlite_%")]
        )
        XCTAssertEqual(journalMode, "wal")
        XCTAssertEqual(foreignKeys, 1)
        XCTAssertEqual(busyTimeout, 2_000)
        XCTAssertEqual(version, 27)
        XCTAssertEqual(
            Set(tableNames),
            Set([
                "host_samples", "agent_samples", "sessions", "events", "incidents",
                "settings", "stop_audits", "rule_transition_outbox",
                "adb_device_addresses", "ios_device_names", "device_leases", "device_lease_journal",
                "device_lease_queue",
                "process_membership", "claude_row_conversations", "codex_window_threads", "rate_limits",
                "tracker_projects",
            ])
        )

        await connection.close()
    }

    /// The compiled table and the `.sql` files it was made from, held together.
    ///
    /// The files are what a migration is written and reviewed as; the table is
    /// what ships. One vocabulary kept in two places drifts silently — the
    /// warning is in `docs/conventions.md` — and here the drift would be a
    /// migration that exists on disk and not in any build. Run
    /// `scripts/generate_migrations.sh` when this fails.
    func testEveryMigrationOnDiskIsInTheCompiledTable() throws {
        let directory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/SaqlumeCore/Persistence/Migrations")
        let files = try FileManager.default
            .contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "sql" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        XCTAssertFalse(files.isEmpty, "no migrations on disk to compare against")
        XCTAssertEqual(
            files.count, BundledMigrations.byVersion.count,
            "run scripts/generate_migrations.sh")

        for file in files {
            let name = file.deletingPathExtension().lastPathComponent
            let version = try XCTUnwrap(
                Int64(name.prefix(while: \.isNumber)),
                "\(name) does not begin with a version")
            let onDisk = try String(contentsOf: file, encoding: .utf8)
            XCTAssertEqual(
                BundledMigrations.byVersion[version],
                onDisk.replacingOccurrences(
                    of: "\n+$", with: "", options: .regularExpression),
                "\(name) has changed since the table was generated")
        }
    }

    func testMigrationResourceComesFromBuiltBundleAndMigrationIsIdempotent() async throws {
        let fixture = try DatabaseFixture()
        defer { fixture.remove() }
        let migration = try SchemaMigrator.bundledMigration(version: 3)
        let connection = try SQLiteConnection(at: fixture.databaseURL)

        XCTAssertFalse(migration.isEmpty)
        XCTAssertTrue(migration.contains("rule_transition_outbox"))
        try await SchemaMigrator(connection: connection).migrate()
        let before = try await schemaDefinition(in: connection)

        try await SchemaMigrator(connection: connection).migrate()

        let after = try await schemaDefinition(in: connection)
        let version = try await connection.intScalar("PRAGMA user_version")
        XCTAssertEqual(after, before)
        XCTAssertEqual(version, 27)
        await connection.close()
    }

    func testVersionOneDatabaseUpgradesToVersionTwoWithoutChangingExistingRows() async throws {
        let fixture = try DatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        let v1URL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/databases/v1.sql")
        try await connection.executeScript(String(contentsOf: v1URL, encoding: .utf8))
        try await connection.execute(
            "INSERT INTO events (id, type, occurred_at) VALUES (?, ?, ?)",
            parameters: [.text("existing"), .text("important"), .double(10)]
        )

        try await SchemaMigrator(connection: connection).migrate()

        let version = try await connection.intScalar("PRAGMA user_version")
        let existingType = try await connection.textScalar(
            "SELECT type FROM events WHERE id = ?", parameters: [.text("existing")]
        )
        let stopAuditTableCount = try await connection.intScalar(
            "SELECT COUNT(*) FROM sqlite_schema WHERE type = 'table' AND name = 'stop_audits'"
        )
        XCTAssertEqual(version, 27)
        XCTAssertEqual(existingType, "important")
        XCTAssertEqual(stopAuditTableCount, 1)
        await connection.close()
    }

    func testFailedVersionTwoMigrationRollsBackAndCanRetry() async throws {
        let fixture = try DatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        let v1URL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/databases/v1.sql")
        try await connection.executeScript(String(contentsOf: v1URL, encoding: .utf8))
        let broken = SchemaMigrator(connection: connection, migrationLoader: { version in
            XCTAssertTrue((2...27).contains(version), "Unexpected migration version \(version)")
            guard version == 2 else { return "" }
            return "CREATE TABLE partial_stop_audit (id TEXT); THIS IS NOT SQL; PRAGMA user_version=2;"
        })

        await XCTAssertThrowsErrorAsync { try await broken.migrate() }

        let rolledBackVersion = try await connection.intScalar("PRAGMA user_version")
        let partialTableCount = try await connection.intScalar(
            "SELECT COUNT(*) FROM sqlite_schema WHERE name = 'partial_stop_audit'"
        )
        XCTAssertEqual(rolledBackVersion, 1)
        XCTAssertEqual(partialTableCount, 0)
        try await SchemaMigrator(connection: connection).migrate()
        let retriedVersion = try await connection.intScalar("PRAGMA user_version")
        XCTAssertEqual(retriedVersion, 27)
        await connection.close()
    }

    func testFreshDatabaseRollsBackVersionOneAndTwoAsOneUnit() async throws {
        let fixture = try DatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        let v1 = try SchemaMigrator.bundledInitialMigration()
        let broken = SchemaMigrator(connection: connection, migrationLoader: { version in
            version == 1 ? v1 : "CREATE TABLE partial_stop_audit (id TEXT); NOT SQL;"
        })

        await XCTAssertThrowsErrorAsync { try await broken.migrate() }

        let rolledBackVersion = try await connection.intScalar("PRAGMA user_version")
        let initialTableCount = try await connection.intScalar(
            "SELECT COUNT(*) FROM sqlite_schema WHERE name = 'host_samples'"
        )
        XCTAssertEqual(rolledBackVersion, 0)
        XCTAssertEqual(initialTableCount, 0)
        try await SchemaMigrator(connection: connection).migrate()
        let retriedVersion = try await connection.intScalar("PRAGMA user_version")
        XCTAssertEqual(retriedVersion, 27)
        await connection.close()
    }

    /// The reason arrived after these rows did, and it cannot arrive for them.
    ///
    /// An incident written by a build that only spelled sentences has no reason and
    /// never will: it cannot be recovered after the fact, and guessing it from the
    /// text would be lying. What it has is the sentence, and that is what a reader
    /// gets — the same border already drawn for measurements one version ago.
    func testAnIncidentFromVersionFiveKeepsItsSentenceAndHasNoReason() async throws {
        let fixture = try DatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        for version in Int64(1)...5 {
            try await connection.executeScript(
                try SchemaMigrator.bundledMigration(version: version))
        }
        try await connection.execute(
            """
            INSERT INTO incidents (
                id, rule_id, severity, status, message, opened_at, opened_message
            ) VALUES (?, ?, ?, ?, ?, ?, ?)
            """,
            parameters: [
                .text("swap_growth:host"),
                .text("swap_growth"),
                .text("warning"),
                .text("active"),
                .text("Swap grew by 299 MB in five minutes"),
                .double(1_777_000_000),
                .text("Swap grew by 299 MB in five minutes"),
            ]
        )

        try await SchemaMigrator(connection: connection).migrate()

        let stored = try await EventRepository(connection: connection).incidents(
            from: Date(timeIntervalSince1970: 1_776_000_000),
            to: Date(timeIntervalSince1970: 1_778_000_000),
            limit: 10
        )
        let version = try await connection.intScalar("PRAGMA user_version")
        let incident = try XCTUnwrap(stored.first)
        XCTAssertEqual(incident.message, "Swap grew by 299 MB in five minutes")
        XCTAssertNil(incident.reason)
        XCTAssertNil(incident.openedReason)
        XCTAssertEqual(version, 27)
        await connection.close()
    }

    /// The reason has to survive the round trip both an incident and a transition
    /// make, or a notification reloaded from disk would fall back to English.
    func testAReasonSurvivesTheIncidentTableAndTheOutbox() async throws {
        let fixture = try DatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        try await SchemaMigrator(connection: connection).migrate()
        let repository = EventRepository(connection: connection)

        let reason = RuleReason.stuckProcessHolding(program: "WindowServer", minutes: 30)
        let openedAt = Date(timeIntervalSince1970: 1_777_000_000)
        let incident = Incident(
            id: "stuck_process:system-400",
            ruleID: "stuck_process",
            severity: "warning",
            status: "active",
            message: "WindowServer has held 0.47 cores without a break for over 30 min.",
            openedAt: openedAt,
            reason: reason
        )
        try await repository.commit(
            incident: incident,
            transition: RuleTransition(
                kind: .opened,
                incidentID: incident.id,
                ruleID: incident.ruleID,
                targetIdentity: "system-400",
                severity: .warning,
                message: incident.message,
                occurredAt: openedAt,
                openedAt: openedAt,
                cooldown: 900,
                reason: reason,
                openedReason: reason
            )
        )

        let incidents = try await repository.incidents(
            from: Date(timeIntervalSince1970: 1_776_000_000),
            to: Date(timeIntervalSince1970: 1_778_000_000),
            limit: 10
        )
        let transitions = try await repository.loadRuleTransitions(limit: 10)
        let stored = try XCTUnwrap(incidents.first)
        XCTAssertEqual(stored.reason, reason)
        XCTAssertEqual(stored.openedReason, reason)
        XCTAssertEqual(try XCTUnwrap(transitions.first).reason, reason)
        await connection.close()
    }

    /// The card and the message about one incident have to name one stretch, so
    /// the moment the streak began travels with the row and not only with the
    /// notification. A row written before the column existed keeps `nil`, and the
    /// card falls back to the opening there.
    func testTheMomentTheTroubleBeganSurvivesTheIncidentTable() async throws {
        let fixture = try DatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        try await SchemaMigrator(connection: connection).migrate()
        let repository = EventRepository(connection: connection)

        let began = Date(timeIntervalSince1970: 1_777_000_000)
        let openedAt = began.addingTimeInterval(30 * 60)
        let incident = Incident(
            id: "stuck_process:system-400",
            ruleID: "stuck_process",
            severity: "warning",
            status: "active",
            message: "WindowServer has held 0.47 cores without a break for 30 min",
            openedAt: openedAt,
            heldSince: began
        )
        try await repository.upsert(incident: incident)

        let stored = try await repository.incidents(
            from: Date(timeIntervalSince1970: 1_776_000_000),
            to: Date(timeIntervalSince1970: 1_778_000_000),
            limit: 10
        )
        XCTAssertEqual(try XCTUnwrap(stored.first).heldSince, began)
        await connection.close()
    }

    /// A helper downgraded in the middle of an incident sends no beginning at
    /// all. The row keeps the one it has rather than forgetting it: what the card
    /// says about a stretch would otherwise shrink as the incident goes on.
    func testAnIncidentKeepsItsBeginningWhenALaterWriteHasNone() async throws {
        let fixture = try DatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        try await SchemaMigrator(connection: connection).migrate()
        let repository = EventRepository(connection: connection)

        let began = Date(timeIntervalSince1970: 1_777_000_000)
        let openedAt = began.addingTimeInterval(30 * 60)
        func incident(heldSince: Date?, message: String) -> Incident {
            Incident(
                id: "stuck_process:system-400",
                ruleID: "stuck_process",
                severity: "warning",
                status: "active",
                message: message,
                openedAt: openedAt,
                heldSince: heldSince
            )
        }
        try await repository.upsert(incident: incident(heldSince: began, message: "opened"))
        try await repository.upsert(incident: incident(heldSince: nil, message: "updated"))

        let stored = try await repository.incidents(
            from: Date(timeIntervalSince1970: 1_776_000_000),
            to: Date(timeIntervalSince1970: 1_778_000_000),
            limit: 10
        )
        XCTAssertEqual(try XCTUnwrap(stored.first).message, "updated")
        XCTAssertEqual(try XCTUnwrap(stored.first).heldSince, began)
        await connection.close()
    }

    func testUnsupportedSchemaVersionIsRejectedWithoutMutation() async throws {
        let fixture = try DatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        // One past the last migration this build has: a database written by a
        // later build is refused rather than half-read. Counted off the
        // migrations rather than written out, so that adding one does not make
        // this case about the wrong number.
        let unsupported = SchemaMigrator.latestVersion + 1
        try await connection.execute("PRAGMA user_version=\(unsupported)")

        do {
            try await SchemaMigrator(connection: connection).migrate()
            XCTFail("Expected unsupported version")
        } catch {
            XCTAssertEqual(error as? SchemaMigrationError, .unsupportedVersion(unsupported))
        }
        let unchangedVersion = try await connection.intScalar("PRAGMA user_version")
        XCTAssertEqual(unchangedVersion, unsupported)
        await connection.close()
    }

    func testStopAuditRoundTripsAcrossRestartIdempotentlyWithoutPrivacyCanaries() async throws {
        let fixture = try DatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        try await SchemaMigrator(connection: connection).migrate()
        let store = SQLiteStopAuditStore(connection: connection)
        let intent = schemaStopAudit(state: .intent, completedAt: nil)
        let final = schemaStopAudit(
            state: .partial,
            completedAt: Date(timeIntervalSince1970: 1_777_000_011)
        )

        try await store.insertIntent(intent)
        try await store.insertIntent(intent)
        try await store.finalize(final)
        try await store.finalize(final)
        await connection.close()

        let reopened = try SQLiteConnection(at: fixture.databaseURL)
        try await SchemaMigrator(connection: reopened).migrate()
        let loaded = try await SQLiteStopAuditStore(connection: reopened).loadAll()
        let payload = try await reopened.textScalar(
            "SELECT record_json FROM stop_audits WHERE result_id = ?",
            parameters: [.text(final.resultID)]
        ) ?? ""
        let schemaSQL = try await reopened.textColumn(
            "SELECT sql FROM sqlite_schema WHERE name = 'stop_audits'"
        ).joined(separator: " ").lowercased()

        XCTAssertEqual(loaded, [final])
        XCTAssertFalse(payload.contains("TAINT_COMMAND"))
        XCTAssertFalse(payload.contains("TAINT_PATH"))
        XCTAssertFalse(payload.contains("TAINT_TELEGRAM"))
        for forbidden in ["command", "path", "cwd", "chat", "telegram", "challenge", "token"] {
            XCTAssertFalse(schemaSQL.contains(forbidden), forbidden)
        }
        await reopened.close()
    }

    func testIncidentIdentityIsUniqueAndAgentSamplesEnforceSessionForeignKey() async throws {
        let fixture = try DatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        try await SchemaMigrator(connection: connection).migrate()

        try await connection.execute(
            "INSERT INTO incidents (id, rule_id, severity, status, message, opened_at) VALUES (?, ?, ?, ?, ?, ?)",
            parameters: [.text("incident-1"), .text("cpu"), .text("critical"), .text("active"), .text("High CPU"), .double(1)]
        )

        await XCTAssertThrowsErrorAsync {
            try await connection.execute(
                "INSERT INTO incidents (id, rule_id, severity, status, message, opened_at) VALUES (?, ?, ?, ?, ?, ?)",
                parameters: [.text("incident-1"), .text("memory"), .text("warning"), .text("active"), .text("Memory pressure"), .double(2)]
            )
        }
        await XCTAssertThrowsErrorAsync {
            try await connection.execute(
                "INSERT INTO agent_samples (session_id, captured_at, cpu_percent, memory_bytes) VALUES (?, ?, ?, ?)",
                parameters: [.text("missing-session"), .double(1), .double(2), .int(3)]
            )
        }

        await connection.close()
    }

    func testVersionThreeDatabaseGainsOpeningEvidenceForEveryIncident() async throws {
        let fixture = try DatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        for version in Int64(1)...3 {
            try await connection.executeScript(
                try SchemaMigrator.bundledMigration(version: version))
        }
        try await connection.execute(
            """
            INSERT INTO incidents (id, rule_id, severity, status, message, opened_at)
            VALUES (?, ?, ?, ?, ?, ?)
            """,
            parameters: [
                .text("incident-1"),
                .text("suspected_agent_loop"),
                .text("warning"),
                .text("active"),
                .text("Agent is using 3.20 cores; last hook progress was 1240 seconds ago."),
                .double(10),
            ]
        )

        try await SchemaMigrator(connection: connection).migrate()

        let version = try await connection.intScalar("PRAGMA user_version")
        let opening = try await connection.textScalar(
            "SELECT opened_message FROM incidents WHERE id = ?",
            parameters: [.text("incident-1")]
        )
        XCTAssertEqual(version, 27)
        // The best that can be said for a row written before the column existed:
        // whatever it holds now is all there ever was.
        XCTAssertEqual(
            opening,
            "Agent is using 3.20 cores; last hook progress was 1240 seconds ago."
        )
        await connection.close()
    }

    /// How long an incident held is the difference between the two moments, and
    /// only one of them was ever on the wire. Without the other the panel can say
    /// how long ago an incident opened, which for a recovered one is a number about
    /// today rather than about the incident.
    /// An incident identifier is the rule and its target, so it is the same string
    /// every time that rule fires. The row is inserted once and updated forever
    /// after, which made "written on insert, never updated" mean "written for the
    /// first incident this rule ever had" — every later one inherited it.
    func testAnIncidentThatFiresAgainCarriesItsOwnOpeningEvidence() async throws {
        let fixture = try DatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        try await SchemaMigrator(connection: connection).migrate()
        let events = EventRepository(connection: connection)
        let first = Date(timeIntervalSince1970: 1_777_000_000)
        let second = Date(timeIntervalSince1970: 1_777_009_000)

        func report(_ status: String, _ message: String, openedAt: Date) async throws {
            try await events.upsert(incident: Incident(
                id: "identical_descendants|agent-1",
                ruleID: "identical_descendants",
                severity: "warning",
                status: status,
                message: message,
                openedAt: openedAt
            ))
        }

        try await report("active", "Agent tree has 24 identical descendants.", openedAt: first)
        try await report("recovered", "Agent tree has 1 identical descendants.", openedAt: first)
        // The same rule, the same agent, a new incident: the same row.
        try await report("active", "Agent tree has 31 identical descendants.", openedAt: second)
        try await report("recovered", "Agent tree has 2 identical descendants.", openedAt: second)

        let stored = try await events.incidents(
            from: second.addingTimeInterval(-1),
            to: second.addingTimeInterval(1),
            limit: 10
        )
        let incident = try XCTUnwrap(stored.first)
        XCTAssertEqual(
            incident.openedMessage,
            "Agent tree has 31 identical descendants.",
            "the second incident inherited the first one's evidence"
        )
        XCTAssertEqual(incident.message, "Agent tree has 2 identical descendants.")
        await connection.close()
    }

    func testARecoveredIncidentSaysWhenItClosedAndAnOpenOneDoesNot() async throws {
        let fixture = try DatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        try await SchemaMigrator(connection: connection).migrate()
        let closedAt = Date(timeIntervalSince1970: 1_777_000_600)
        let events = EventRepository(connection: connection, clock: { closedAt })
        let openedAt = Date(timeIntervalSince1970: 1_777_000_000)

        try await events.upsert(incident: Incident(
            id: "incident-1",
            ruleID: "process_burst",
            severity: "warning",
            status: "active",
            message: "Detected 61 new processes in two minutes.",
            openedAt: openedAt
        ))
        let open = try await events.incidents(
            from: openedAt.addingTimeInterval(-1),
            to: openedAt.addingTimeInterval(1),
            limit: 10
        )
        XCTAssertNil(try XCTUnwrap(open.first).closedAt)

        try await events.upsert(incident: Incident(
            id: "incident-1",
            ruleID: "process_burst",
            severity: "warning",
            status: "recovered",
            message: "Detected 3 new processes in two minutes.",
            openedAt: openedAt
        ))

        let closed = try await events.incidents(
            from: openedAt.addingTimeInterval(-1),
            to: openedAt.addingTimeInterval(1),
            limit: 10
        )
        XCTAssertEqual(try XCTUnwrap(closed.first).closedAt, closedAt)
        await connection.close()
    }

    func testTheEvidenceAnIncidentOpenedWithOutlivesEveryLaterObservation() async throws {
        let fixture = try DatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        try await SchemaMigrator(connection: connection).migrate()
        let events = EventRepository(connection: connection)
        let openedAt = Date(timeIntervalSince1970: 1_777_000_000)

        try await events.upsert(incident: Incident(
            id: "incident-1",
            ruleID: "suspected_agent_loop",
            severity: "warning",
            status: "active",
            message: "Agent is using 3.20 cores; last hook progress was 1240 seconds ago.",
            openedAt: openedAt
        ))
        try await events.upsert(incident: Incident(
            id: "incident-1",
            ruleID: "suspected_agent_loop",
            severity: "warning",
            status: "active",
            message: "Agent is using 2.10 cores; last hook progress was 1800 seconds ago.",
            openedAt: openedAt
        ))
        try await events.upsert(incident: Incident(
            id: "incident-1",
            ruleID: "suspected_agent_loop",
            severity: "warning",
            status: "recovered",
            message: "Agent is using 1.05 cores; last hook progress was 1 seconds ago.",
            openedAt: openedAt
        ))

        let stored = try await events.incidents(
            from: openedAt.addingTimeInterval(-1),
            to: openedAt.addingTimeInterval(1),
            limit: 10
        )
        let incident = try XCTUnwrap(stored.first)
        // What closed it is what the panel shows while it is open; what opened it
        // is the only thing that explains why it ever was.
        XCTAssertEqual(
            incident.message,
            "Agent is using 1.05 cores; last hook progress was 1 seconds ago."
        )
        XCTAssertEqual(
            incident.openedMessage,
            "Agent is using 3.20 cores; last hook progress was 1240 seconds ago."
        )
        await connection.close()
    }

    func testRepositoriesRoundTripParameterizedValuesAndUpsertIncidentIdentity() async throws {
        let fixture = try DatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        try await SchemaMigrator(connection: connection).migrate()
        let samples = SampleRepository(connection: connection)
        let events = EventRepository(connection: connection)
        let capturedAt = Date(timeIntervalSince1970: 1_777_000_000)
        let host = try HostSample(
            capturedAt: capturedAt,
            cpuPercent: MachineCPUShare(percent: 42.5),
            memoryUsedBytes: 1_024,
            memoryTotalBytes: 2_048,
            memoryCompressedBytes: 256,
            memoryPressure: .warning,
            swapDeltaBytes: 64,
            thermalState: .fair,
            diskFreeBytes: 4_096,
            diskFreePercent: 25,
            userProcessCount: 17,
            hasNameService: false
        )
        let agent = AgentSample(
            sessionID: "session-'?;--",
            capturedAt: capturedAt.addingTimeInterval(1),
            cpuPercent: MachineCPUShare(percent: 12.5),
            memoryBytes: 512
        )

        try await samples.insert(host: host)
        try await samples.insert(agent: agent)
        try await events.append(event: ImportantEvent(
            id: "event-'?;--",
            type: "database'); DROP TABLE events;--",
            occurredAt: capturedAt
        ))
        try await events.upsert(incident: Incident(
            id: "incident-'?;--",
            ruleID: "cpu",
            severity: "warning",
            status: "active",
            message: "First message",
            openedAt: capturedAt
        ))
        try await events.upsert(incident: Incident(
            id: "incident-'?;--",
            ruleID: "cpu",
            severity: "critical",
            status: "active",
            message: "Updated message');--",
            openedAt: capturedAt
        ))

        let page = try await samples.query(
            from: capturedAt.addingTimeInterval(-1),
            to: capturedAt.addingTimeInterval(2)
        )
        let eventType = try await connection.textScalar(
            "SELECT type FROM events WHERE id = ?",
            parameters: [.text("event-'?;--")]
        )
        let incidentCount = try await connection.intScalar(
            "SELECT COUNT(*) FROM incidents WHERE id = ?",
            parameters: [.text("incident-'?;--")]
        )

        XCTAssertEqual(page.hostSamples, [host])
        XCTAssertEqual(page.agentSamples, [agent])
        XCTAssertEqual(page.incidents, [Incident(
            id: "incident-'?;--",
            ruleID: "cpu",
            severity: "critical",
            status: "active",
            message: "Updated message');--",
            openedAt: capturedAt
        )])
        XCTAssertEqual(eventType, "database'); DROP TABLE events;--")
        XCTAssertEqual(incidentCount, 1)
        await connection.close()
    }

    func testVersionTenRowsKeepUnknownScreenAndNewJointStatesRoundTrip() async throws {
        let fixture = try DatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        for version in Int64(1)...10 {
            try await connection.executeScript(try SchemaMigrator.bundledMigration(version: version))
        }
        try await connection.executeScript("""
            INSERT INTO host_samples (captured_at, cpu_percent, memory_used_bytes,
                memory_total_bytes, memory_compressed_bytes, memory_pressure,
                swap_delta_bytes, thermal_state, disk_free_bytes, disk_free_percent,
                user_process_count, lid_closed) VALUES (1000, 1, 1, 2, 0, 'normal', 0, 'nominal', 0, 0, 0, 1);
            """)
        try await SchemaMigrator(connection: connection).migrate()
        let repository = SampleRepository(connection: connection)
        for state in LidDisplayState.allCases {
            try await repository.insert(host: HostSample(capturedAt: Date(timeIntervalSince1970: Double(1001 + state.rawValue)), cpuPercent: MachineCPUShare(percent: 1), memoryUsedBytes: 1, memoryTotalBytes: 2, lidDisplayState: state))
        }
        let page = try await repository.query(from: Date(timeIntervalSince1970: 1000), to: Date(timeIntervalSince1970: 1005))
        XCTAssertEqual(page.hostSamples.map { $0.lidDisplayState?.rawValue }, [nil, 0, 1, 2, 3])
        XCTAssertEqual(page.hostSamples.first?.lidClosed, true)
        await connection.close()
    }

    func testVersionNineRowsGainAnUnknownNetworkFactAndNewValuesRoundTrip() async throws {
        let fixture = try DatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        for version in Int64(1)...9 {
            try await connection.executeScript(
                try SchemaMigrator.bundledMigration(version: version)
            )
        }
        let capturedAt = Date(timeIntervalSince1970: 1_777_000_000)
        try await connection.execute(
            """
            INSERT INTO host_samples (
                captured_at, cpu_percent, memory_used_bytes, memory_total_bytes,
                memory_compressed_bytes, memory_pressure, swap_delta_bytes,
                thermal_state, disk_free_bytes, disk_free_percent, user_process_count,
                lid_held, lid_closed
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            parameters: [
                .double(capturedAt.timeIntervalSince1970), .double(1), .int(1), .int(2),
                .int(0), .text("normal"), .int(0), .text("nominal"), .int(0),
                .double(0), .int(0), .int(0), .int(0),
            ]
        )

        try await SchemaMigrator(connection: connection).migrate()
        let samples = SampleRepository(connection: connection)
        for (offset, value) in [true, false].enumerated() {
            try await samples.insert(host: try HostSample(
                capturedAt: capturedAt.addingTimeInterval(Double(offset + 1)),
                cpuPercent: MachineCPUShare(percent: 1),
                memoryUsedBytes: 1,
                memoryTotalBytes: 2,
                hasNameService: value
            ))
        }

        let page = try await samples.query(
            from: capturedAt,
            to: capturedAt.addingTimeInterval(3)
        )

        let version = try await connection.intScalar("PRAGMA user_version")
        XCTAssertEqual(version, 27)
        XCTAssertEqual(page.hostSamples.map(\.hasNameService), [nil, true, false])
        await connection.close()
    }

    /// A phone remembered before anybody asked who made it keeps its row and
    /// has no maker; the next press writes one beside it.
    func testVersionFourteenPhonesKeepTheirRowsAndLearnNoMaker() async throws {
        let fixture = try DatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        for version in Int64(1)...14 {
            try await connection.executeScript(
                try SchemaMigrator.bundledMigration(version: version)
            )
        }
        try await connection.execute(
            """
            INSERT INTO adb_device_addresses (serial, model, address, remembered_at)
            VALUES ('6xu8r8mzvgvomzhu', '24117RN76O', '192.168.16.248:5555', 1)
            """
        )

        try await SchemaMigrator(connection: connection).migrate()
        let store = SQLiteAdbAddressStore(connection: connection)
        let before = try await store.all()
        let pressed = RememberedAdbAddress(
            serial: "6xu8r8mzvgvomzhu",
            model: "24117RN76O",
            manufacturer: "Xiaomi",
            address: "192.168.16.248:5555",
            rememberedAt: Date(timeIntervalSince1970: 2)
        )
        try await store.remember(pressed)
        let after = try await store.all()

        XCTAssertEqual(before.map(\.model), ["24117RN76O"])
        XCTAssertEqual(before.map(\.manufacturer), [nil])
        XCTAssertEqual(after, [pressed])
        await connection.close()
    }

    /// A phone remembered before anybody asked its name keeps its row, its
    /// maker and nothing more; the next press writes the name and the Android
    /// beside them.
    func testVersionFifteenPhonesKeepTheirRowsAndLearnNoName() async throws {
        let fixture = try DatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        for version in Int64(1)...15 {
            try await connection.executeScript(
                try SchemaMigrator.bundledMigration(version: version)
            )
        }
        try await connection.execute(
            """
            INSERT INTO adb_device_addresses
                (serial, model, manufacturer, address, remembered_at)
            VALUES ('RZCXC0LYZ8Y', 'SM_A556E', 'samsung', '192.168.15.157:5555', 1)
            """
        )

        try await SchemaMigrator(connection: connection).migrate()
        let store = SQLiteAdbAddressStore(connection: connection)
        let before = try await store.all()
        let pressed = RememberedAdbAddress(
            serial: "RZCXC0LYZ8Y",
            model: "SM_A556E",
            manufacturer: "samsung",
            phoneName: "Galaxy A55 5G",
            androidRelease: "16",
            androidSdk: 36,
            address: "192.168.15.157:5555",
            rememberedAt: Date(timeIntervalSince1970: 2)
        )
        try await store.remember(pressed)
        let after = try await store.all()

        XCTAssertEqual(before.map(\.manufacturer), ["samsung"])
        XCTAssertEqual(before.map(\.phoneName), [nil])
        XCTAssertEqual(before.map(\.androidSdk), [nil])
        XCTAssertEqual(after, [pressed])
        await connection.close()
    }

    func testHistoryQueryCapsPagesAtTwoThousandAndUsesStableCursor() async throws {
        let fixture = try DatabaseFixture()
        defer { fixture.remove() }
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        try await SchemaMigrator(connection: connection).migrate()
        let samples = SampleRepository(connection: connection)
        let capturedAt = Date(timeIntervalSince1970: 1_777_000_000)
        for index in 0..<2_001 {
            try await samples.insert(host: HostSample(
                capturedAt: capturedAt,
                cpuPercent: MachineCPUShare(percent: Double(index)),
                memoryUsedBytes: UInt64(index),
                memoryTotalBytes: 3_000
            ))
        }

        let first = try await samples.query(
            from: capturedAt,
            to: capturedAt,
            cursor: nil,
            limit: 9_999
        )
        let second = try await samples.query(
            from: capturedAt,
            to: capturedAt,
            cursor: try XCTUnwrap(first.nextCursor),
            limit: 9_999
        )

        XCTAssertEqual(first.hostSamples.count, 2_000)
        XCTAssertTrue(first.agentSamples.isEmpty)
        XCTAssertTrue(first.incidents.isEmpty)
        XCTAssertEqual(first.hostSamples.first?.cpuPercent.percent, 0)
        XCTAssertEqual(first.hostSamples.last?.cpuPercent.percent, 1_999)
        XCTAssertEqual(second.hostSamples.map(\.cpuPercent.percent), [2_000])
        XCTAssertNil(second.nextCursor)
        await connection.close()
    }

    private func schemaDefinition(in connection: SQLiteConnection) async throws -> [String] {
        try await connection.textColumn(
            "SELECT sql FROM sqlite_schema WHERE sql IS NOT NULL ORDER BY type, name"
        )
    }
}

private func schemaStopAudit(state: StopAuditState, completedAt: Date?) -> StopAuditRecord {
    StopAuditRecord(
        resultID: "AgICAgICAgICAgICAgICAg",
        operation: .graceful,
        channel: .telegram,
        identities: [ProcessIdentity(pid: 321, startTime: 654, uid: 501)],
        attemptedSignals: [StopSignalAttempt(
            signal: .interrupt,
            target: .process(ProcessIdentity(pid: 321, startTime: 654, uid: 501)),
            outcome: .denied
        )],
        exclusions: [StopExclusion(
            identity: ProcessIdentity(pid: 322, startTime: 655, uid: 501),
            reason: .explicitlyProtected
        )],
        state: state,
        startedAt: Date(timeIntervalSince1970: 1_777_000_000),
        completedAt: completedAt
    )
}

private struct DatabaseFixture {
    let root: URL
    let databaseURL: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("saqlume-schema-\(UUID().uuidString)", isDirectory: true)
        databaseURL = root.appendingPathComponent("saqlume.sqlite3")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}

private func XCTAssertThrowsErrorAsync(
    _ expression: () async throws -> Void,
    file: StaticString = #filePath,
    line: UInt = #line
) async {
    do {
        try await expression()
        XCTFail("Expected expression to throw", file: file, line: line)
    } catch {}
}
