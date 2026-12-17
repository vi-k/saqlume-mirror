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

final class LiveHelperDaemonLifecycleTests: XCTestCase {
    /// The first field run failed this operation 59 times out of 59 and the
    /// journal said only that it failed. The diagnosis took a separate
    /// measurement, which is exactly what the journal exists to avoid.
    func testAFailedSamplingOperationNamesItsCauseInTheJournal() async throws {
        let fixture = try DaemonFixture(processes: [[]])
        defer { fixture.remove() }
        let running = try await fixture.start()
        fixture.processProvider.fail(with: LibprocProcessError.operationFailed(
            operation: "proc_pidinfo(PROC_PIDTBSDINFO)",
            pid: 42,
            code: EPERM
        ))

        await running.daemon.runSamplingCycle()
        await running.runtime.shutdown()

        let journal = try String(
            contentsOf: fixture.root.appendingPathComponent("logs/saqlume.log"),
            encoding: .utf8
        )
        let line = try XCTUnwrap(
            journal.split(separator: "\n").last { $0.contains("process_scan") },
            "no process_scan failure was journalled at all"
        )
        XCTAssertTrue(line.contains("proc_pidinfo(PROC_PIDTBSDINFO)"), String(line))
        XCTAssertTrue(line.contains("\(EPERM)"), String(line))
    }

    func testShutdownPerformsFinalProcessAndHookReconciliationAfterInputDrain() async throws {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let process = Self.codexProcess(pid: 52, at: now, cwd: "/private/final-project")
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: false),
            processes: [[], [process]]
        )
        defer { fixture.remove() }
        let root = fixture.root
        let running = try await fixture.start()
        let daemon = running.daemon
        let runtime = running.runtime
        _ = try await daemon.handle(.updateSettings(Settings(
            sleepMode: .off,
            monitoringEnabled: true
        )), context: .inProcess)
        await daemon.runSamplingCycle()

        await runtime.shutdown()

        let connection = try SQLiteConnection(
            at: root.appendingPathComponent("saqlume.sqlite3")
        )
        let rows = try await connection.rows(
            "SELECT vendor, state, cwd_basename FROM sessions"
        )
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?["vendor"], .text("codex"))
        XCTAssertEqual(rows.first?["cwd_basename"], .text("final-project"))
        await connection.close()
    }

    func testDaemonRunsRetentionAndPersistsCompleteSessionLifecycle() async throws {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let clock = FixtureClock(now)
        let retentionTrigger = LifecycleRetentionTrigger()
        let rootStartedAt = now.addingTimeInterval(-10)
        let process = Self.codexProcess(pid: 42, at: now, secondsOld: 10, cwd: "/private/project")
        let fixture = try DaemonFixture(
            clock: clock,
            settings: Settings(sleepMode: .off, monitoringEnabled: false),
            processes: [[process], [process], [], []],
            databaseRecovery: DatabaseRecovery(clock: clock.now),
            retentionSleep: retentionTrigger.sleep
        )
        defer { fixture.remove() }

        let seed = try await PersistentPersistence.open(at: fixture.databaseURL)
        let oldHostTime = now.addingTimeInterval(-25 * 60 * 60).timeIntervalSince1970
        try await seed.connection.executeTransaction((0..<501).map { _ in
            SQLiteStatement(
                "INSERT INTO host_samples (captured_at, cpu_percent, memory_used_bytes, memory_total_bytes, memory_compressed_bytes, memory_pressure, swap_delta_bytes, thermal_state, disk_free_bytes, disk_free_percent, user_process_count) VALUES (?, 0, 1, 2, 0, 'normal', 0, 'nominal', 1, 50, 1)",
                parameters: [.double(oldHostTime)]
            )
        })
        try await seed.connection.execute(
            """
            INSERT INTO sessions (id, vendor, state, cwd_basename, started_at, ended_at)
            VALUES (?, ?, ?, ?, ?, ?)
            """,
            parameters: [
                .text("expired-session"),
                .text("codex"),
                .text("ended"),
                .text("old-project"),
                .double(now.addingTimeInterval(-31 * 24 * 60 * 60).timeIntervalSince1970),
                .double(now.addingTimeInterval(-31 * 24 * 60 * 60).timeIntervalSince1970),
            ]
        )
        await seed.close()

        let running = try await fixture.start()
        let daemon = running.daemon
        let runtime = running.runtime

        let inspection = try SQLiteConnection(at: fixture.databaseURL)
        let retainedHostCount = try await inspection.intScalar("SELECT COUNT(*) FROM host_samples")
        let retainedExpiredSessionCount = try await inspection.intScalar(
            "SELECT COUNT(*) FROM sessions WHERE id = 'expired-session'"
        )
        XCTAssertEqual(retainedHostCount, 0)
        XCTAssertEqual(retainedExpiredSessionCount, 0)

        _ = try await daemon.handle(HelperRouteRequest.updateSettings(Settings(
            sleepMode: .off,
            monitoringEnabled: true
        )), context: .inProcess)
        for _ in 0..<4 {
            await daemon.runSamplingCycle()
            clock.advance(by: 5)
        }
        // The samples those cycles queued are written on a task of their own. Left to
        // land when they will, they can be written after the sweep below has already
        // run, and the row this case expects gone is then a row that was never there
        // to sweep. Production heals that on the next sweep; a case cannot wait 300 s.
        await daemon.flushPersistence()

        try await inspection.execute(
            "INSERT INTO host_samples (captured_at, cpu_percent, memory_used_bytes, memory_total_bytes, memory_compressed_bytes, memory_pressure, swap_delta_bytes, thermal_state, disk_free_bytes, disk_free_percent, user_process_count) VALUES (?, 0, 1, 2, 0, 'normal', 0, 'nominal', 1, 50, 1)",
            parameters: [.double(now.timeIntervalSince1970)]
        )
        clock.advance(by: 25 * 60 * 60)
        await retentionTrigger.release()
        let routineHostCount = try await waitForHostCount(0, connection: inspection)
        XCTAssertEqual(routineHostCount, 0)

        await runtime.shutdown()

        let rows = try await inspection.rows(
            "SELECT id, vendor, state, cwd_basename, started_at, ended_at FROM sessions WHERE id != 'expired-session'"
        )
        let session = try XCTUnwrap(rows.first)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(session["vendor"], .text("codex"))
        XCTAssertEqual(session["state"], .text("ended"))
        XCTAssertEqual(session["cwd_basename"], .text("project"))
        XCTAssertEqual(session["started_at"], .double(rootStartedAt.timeIntervalSince1970))
        guard case let .double(endedAt)? = session["ended_at"] else {
            return XCTFail("Expected a persisted session end timestamp")
        }
        XCTAssertEqual(endedAt, now.addingTimeInterval(15).timeIntervalSince1970, accuracy: 0.001)

        guard case let .text(sessionID)? = session["id"] else {
            return XCTFail("Expected a persisted session identifier")
        }
        // Buffered while the database was away and laid down after the session
        // ended: it says the session was alive at some moment already past, which
        // is no reason to raise the dead. The live path is allowed to open a row
        // again — a session the owner works in outlives restarts of the helper —
        // and `SessionHistoryTests` holds both halves of that.
        try await SampleRepository(connection: inspection).replay(sessions: [SessionPersistenceRecord(
            id: sessionID,
            vendor: .codex,
            state: .working,
            cwdBasename: "project",
            startedAt: rootStartedAt.addingTimeInterval(1),
            endedAt: nil
        )])
        let monotonicLifecycle = try await inspection.rows(
            "SELECT state, ended_at FROM sessions WHERE id = ?",
            parameters: [.text(sessionID)]
        )
        XCTAssertEqual(monotonicLifecycle.first?["state"], .text("ended"))
        XCTAssertEqual(monotonicLifecycle.first?["ended_at"], .double(endedAt))

        await inspection.close()
    }

    func testSamplingCycleFeedsWindowMetricsToTheHostRules() async throws {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        // The burst rule holds for five minutes and counts only processes younger
        // than two, so proving the count reaches it takes a second crop rather than
        // the first one aged past its own window.
        func crop(startedAt: Date, firstPID: Int32) -> [ProcessSnapshot] {
            (0..<61).map { offset in
                ProcessSnapshot(
                    identity: ProcessIdentity(
                        pid: firstPID + Int32(offset),
                        startTime: UInt64(startedAt.timeIntervalSince1970 * 1_000_000),
                        uid: getuid()
                    ),
                    parentPID: 1,
                    resolvedExecutablePath: "/usr/bin/true",
                    cwd: "/private/burst",
                    cpuPercent: MachineCPUShare(percent: 0),
                    residentBytes: 1_024,
                    basename: "true"
                )
            }
        }
        let early = crop(startedAt: now.addingTimeInterval(-30), firstPID: 600)
        let late = crop(startedAt: now.addingTimeInterval(271), firstPID: 3_000)
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            host: FixtureHostConditions(
                cpuPercent: MachineCPUShare(percent: 1),
                memoryPressure: .critical,
                swapDeltaBytes: 2 * 1_024 * 1_024 * 1_024,
                userProcessCount: early.count
            ),
            processes: [early, late]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        let daemon = running.daemon
        let runtime = running.runtime

        await daemon.runSamplingCycle()
        fixture.clock.advance(by: 301)
        await daemon.runSamplingCycle()
        await runtime.shutdown()

        let connection = try SQLiteConnection(at: fixture.databaseURL)
        let rules = try await connection.rows(
            "SELECT rule_id, message FROM incidents ORDER BY rule_id"
        ).compactMap { row -> String? in
            guard case let .text(value)? = row["rule_id"] else { return nil }
            return value
        }
        await connection.close()

        XCTAssertTrue(rules.contains("swap_growth"), "\(rules)")
        XCTAssertTrue(rules.contains("process_burst"), "\(rules)")
    }

    func testUnreadableSettingsFallBackToDefaultsAndAreReported() async throws {
        let fixture = try DaemonFixture()
        defer { fixture.remove() }
        let root = fixture.root
        let settingsURL = root.appendingPathComponent("settings.json")
        try Data("{ this is not settings".utf8).write(to: settingsURL, options: [.atomic])
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        await running.runtime.shutdown()

        let log = try String(
            contentsOf: root.appendingPathComponent("logs/saqlume.log"),
            encoding: .utf8
        )
        let connection = try SQLiteConnection(
            at: root.appendingPathComponent("saqlume.sqlite3")
        )
        let hosts = try await connection.intScalar("SELECT COUNT(*) FROM host_samples")
        await connection.close()
        XCTAssertTrue(log.contains("runtime.settings.unreadable"), log)
        XCTAssertGreaterThan(
            hosts ?? 0,
            0,
            "monitoring must run on the default settings"
        )
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: settingsURL.path),
            "the unreadable file stays for the owner to inspect"
        )
    }

    func testARefusedSleepReleaseIsReportedInsteadOfStayingInAField() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .agentsOnly, monitoringEnabled: true),
            sleepController: { _ in FailingReleaseSleepController() }
        )
        defer { fixture.remove() }
        let root = fixture.root
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        await running.runtime.shutdown()

        let log = try String(
            contentsOf: root.appendingPathComponent("logs/saqlume.log"),
            encoding: .utf8
        )
        XCTAssertTrue(log.contains("\"operation\":\"release\""), log)
    }

    func testStopControlIsReadyEvenWhileMonitoringIsOff() async throws {
        // Monitoring is off, so no sampling pass runs at all. The coordinator used to
        // exist only as a side effect of that pass, so stop control was unavailable
        // for as long as monitoring stayed off.
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: false)
        )
        defer { fixture.remove() }
        let running = try await fixture.start()

        let response = try await running.daemon.handle(.prepareStop("session-unknown"))

        await running.runtime.shutdown()
        XCTAssertEqual(response.type, "stop_challenge")
    }

    func testChangingSettingsRepublishesTheSnapshotThatCarriesThem() async throws {
        let captured = CapturedRouter()
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            makeIPCServer: { _, router in
                captured.set(router)
                return FixtureNoopIPCServer()
            }
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        let daemon = running.daemon
        let runtime = running.runtime
        await daemon.runSamplingCycle()
        let router = try XCTUnwrap(captured.value)
        let events = await router.snapshotEvents()

        _ = try await daemon.handle(.updateSettings(Settings(
            sleepMode: .always,
            monitoringEnabled: true
        )), context: .inProcess)

        let published = await withTaskGroup(of: SleepMode?.self) { group in
            group.addTask {
                for await event in events {
                    guard let snapshot = try? ProtocolCodec.decodeDomain(
                        Snapshot.self,
                        from: event.payload
                    ) else { continue }
                    return snapshot.settings.sleepMode
                }
                return nil
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(2))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        await runtime.shutdown()
        XCTAssertEqual(published, .always)
    }

    /// The rules that accuse a session of its own tree take its name from the
    /// sampler, not from a case: this drives one of them end to end, and the
    /// suspected loop is built from the same input by the same line. It is the
    /// seam no rule case can see — the session tracked, its row's word handed to
    /// the rule, the sentence in the database naming it.
    func testAnIncidentAboutASessionsTreeNamesTheSession() async throws {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let clock = FixtureClock(now)
        let root = Self.codexProcess(pid: 42, at: now, secondsOld: 10, cwd: "/private/project")
        let copies = (0..<22).map { index in
            Self.burningChild(pid: Int32(100 + index), parentPID: 42, at: now, cores: 0.01)
        }
        let fixture = try DaemonFixture(
            clock: clock,
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[root] + copies]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        // The owner's: on Linux a rule names only his sessions (task 109).
        let drawn = await running.daemon.shared.snapshot()?.agents.first
        _ = try await running.daemon.handle(
            .setSessionOwn(.session(try XCTUnwrap(drawn).id), own: true), context: .inProcess)
        clock.advance(by: 301)
        await running.daemon.runSamplingCycle()
        await running.runtime.shutdown()

        let connection = try SQLiteConnection(at: fixture.databaseURL)
        let messages = try await connection.rows(
            "SELECT message FROM incidents WHERE rule_id = 'identical_descendants'"
        ).compactMap { row -> String? in
            guard case let .text(message)? = row["message"] else { return nil }
            return message
        }
        await connection.close()

        XCTAssertEqual(messages, ["Agent tree of «project» has 21 identical descendants"])
    }

    /// A session the owner made foreign again is not named by the rules any
    /// more, though it lives on (task 109). On macOS every session is named.
    func testASessionMadeForeignAgainIsNotNamed() async throws {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let clock = FixtureClock(now)
        let root = Self.codexProcess(pid: 42, at: now, secondsOld: 10, cwd: "/private/project")
        let copies = (0..<22).map { index in
            Self.burningChild(pid: Int32(100 + index), parentPID: 42, at: now, cores: 0.01)
        }
        let fixture = try DaemonFixture(
            clock: clock,
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[root] + copies]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        let drawn = await running.daemon.shared.snapshot()?.agents.first
        let row = try XCTUnwrap(drawn)
        _ = try await running.daemon.handle(.setSessionOwn(.session(row.id), own: true), context: .inProcess)
        clock.advance(by: 5)
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(.setSessionOwn(.session(row.id), own: false), context: .inProcess)
        clock.advance(by: 301)
        await running.daemon.runSamplingCycle()
        await running.runtime.shutdown()

        let connection = try SQLiteConnection(at: fixture.databaseURL)
        let messages = try await connection.rows(
            "SELECT message FROM incidents WHERE rule_id = 'identical_descendants'"
        ).compactMap { row -> String? in
            guard case let .text(message)? = row["message"] else { return nil }
            return message
        }
        await connection.close()

        #if os(Linux)
        XCTAssertEqual(messages, ["Agent tree has 21 identical descendants"])
        #else
        XCTAssertEqual(messages, ["Agent tree of «project» has 21 identical descendants"])
        #endif
    }

    /// One process, one judge. On 2026-09-25 two test runs a silent session had
    /// left burning were reported three times: once each as themselves, and once
    /// more as the session looping, because the loop rule weighed the whole tree
    /// and the tree held them. Two sessions here, both silent past the loop's ten
    /// minutes: one whose load is in the processes it left, one that burns
    /// itself. Only the second is the agent's own, and only it is a loop — and
    /// since the owner's word later that day, the two copies it left are one
    /// incident that counts them rather than two that read the same.
    func testALoadJudgedProcessByProcessIsNotCountedAgainAsTheAgentLooping() async throws {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let clock = FixtureClock(now)
        let leaving = Self.codexProcess(pid: 42, at: now, secondsOld: 10, cwd: "/private/project")
        let left = [43, 44].map {
            Self.burningChild(pid: Int32($0), parentPID: 42, at: now, cores: 1)
        }
        let spinning = Self.codexProcess(
            pid: 50, at: now, secondsOld: 10, cwd: "/private/spinning", cores: 1.5
        )
        let fixture = try DaemonFixture(
            clock: clock,
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[leaving, spinning] + left]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        for (sessionID, directory) in [("leaving", "project"), ("spinning", "spinning")] {
            _ = try await running.daemon.handle(HelperRouteRequest.hookEvent(HookEvent(
                vendor: .codex,
                event: "UserPromptSubmit",
                sessionID: sessionID,
                cwdBasename: directory,
                timestamp: clock.now()
            )))
        }

        await running.daemon.runSamplingCycle()
        // Past the ten minutes of silence the loop asks for, which is also the
        // wait a process gets once its session has gone quiet…
        clock.advance(by: 601)
        await running.daemon.runSamplingCycle()
        // …and past the five the loop then holds before it opens.
        clock.advance(by: 301)
        await running.daemon.runSamplingCycle()
        await running.runtime.shutdown()

        let connection = try SQLiteConnection(at: fixture.databaseURL)
        let incidents = try await connection.rows(
            "SELECT rule_id, message FROM incidents ORDER BY rule_id, message"
        ).compactMap { row -> (String, String)? in
            guard case let .text(rule)? = row["rule_id"],
                  case let .text(message)? = row["message"] else { return nil }
            return (rule, message)
        }
        await connection.close()

        let forgotten = incidents.filter { $0.0 == "forgotten_descendant" }.map(\.1)
        XCTAssertEqual(forgotten.count, 1, "\(incidents)")
        XCTAssert(forgotten.first?.hasPrefix("dart ×2 ") == true, "\(forgotten)")
        XCTAssert(forgotten.first?.contains(" have been holding 200% of a core ") == true, "\(forgotten)")
        let loops = incidents.filter { $0.0 == "suspected_agent_loop" }.map(\.1)
        XCTAssertEqual(loops.count, 1, "\(loops)")
        // On Linux a session the owner has not made his is judged and not
        // named (task 109); none here is his.
        #if os(Linux)
        XCTAssert(loops.first?.hasPrefix("Agent is using 150% of a core") == true, "\(loops)")
        #else
        XCTAssert(loops.first?.hasPrefix("Agent «spinning» is using 150% of a core") == true, "\(loops)")
        #endif
    }

    /// A recognised Codex root at a given age. Recognition needs the vendor path and
    /// the signature the fixture's provider returns; everything else is scenery.
    /// The night this rule was written for, driven end to end: an agent starts a
    /// process, the agent goes, the process stays and keeps burning. What is proved
    /// here is the whole chain — the sampler remembering whose the process was, the
    /// input reaching the engine, the short wait being served and an incident landing
    /// in the database — none of which the rule's own cases can see.
    func testAProcessLeftBehindByAnEndedSessionOpensAnIncident() async throws {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let clock = FixtureClock(now)
        let root = Self.codexProcess(pid: 42, at: now, secondsOld: 10, cwd: "/private/project")
        let orphan = Self.burningChild(pid: 43, parentPID: 42, at: now, cores: 1.5)
        let fixture = try DaemonFixture(
            clock: clock,
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[root, orphan], [orphan]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        let daemon = running.daemon
        let runtime = running.runtime

        await daemon.runSamplingCycle()
        // The owner's: on Linux a rule names only his sessions, and still
        // does once one has ended (task 109).
        let drawn = await daemon.shared.snapshot()?.agents.first
        _ = try await daemon.handle(
            .setSessionOwn(.session(try XCTUnwrap(drawn).id), own: true), context: .inProcess)
        // A session is not declared over on the strength of one scan that missed it,
        // so the agent's disappearance takes two cycles to become an ended session.
        clock.advance(by: 5)
        await daemon.runSamplingCycle()
        // Longer than the ten minutes a process gets once nobody is watching it, and
        // far shorter than the hour it would get if the wait came from the rule.
        clock.advance(by: 601)
        await daemon.runSamplingCycle()
        await runtime.shutdown()

        let connection = try SQLiteConnection(at: fixture.databaseURL)
        let incidents = try await connection.rows(
            "SELECT rule_id, message FROM incidents ORDER BY rule_id"
        ).compactMap { row -> (String, String)? in
            guard case let .text(rule)? = row["rule_id"],
                  case let .text(message)? = row["message"] else { return nil }
            return (rule, message)
        }
        await connection.close()

        let forgotten = incidents.first { $0.0 == "forgotten_descendant" }
        XCTAssertNotNil(forgotten, "\(incidents.map(\.0))")
        // Named by the word its session's row went by — the project, since the
        // session had no name of its own — though the session is gone by now:
        // the sampler remembered it along with the claim.
        XCTAssertEqual(
            forgotten?.1,
            "dart from «project» in probe has been holding 150% of a core for 10 min; "
                + "the session has ended"
        )
    }

    /// A process an agent started and left running, busy enough to be worth
    /// reporting. Not an agent itself: nothing recognises this path, which is the
    /// point — it is judged by whose tree it was in, not by what it is.
    static func burningChild(
        pid: Int32,
        parentPID: Int32,
        at date: Date,
        cores: Double
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(
                pid: pid,
                startTime: UInt64((date.timeIntervalSince1970 - 5) * 1_000_000),
                uid: getuid()
            ),
            parentPID: parentPID,
            resolvedExecutablePath: "/opt/homebrew/bin/dart",
            cwd: "/private/probe",
            cpuPercent: MachineCPUShare(
                cores: CoreEquivalents(cores: cores),
                processorCount: 8
            ),
            residentBytes: 1_024,
            basename: "dart"
        )
    }

    static func codexProcess(
        pid: Int32,
        at date: Date,
        secondsOld: TimeInterval = 5,
        cwd: String,
        cores: Double? = nil
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(
                pid: pid,
                startTime: UInt64((date.timeIntervalSince1970 - secondsOld) * 1_000_000),
                uid: getuid()
            ),
            parentPID: 1,
            resolvedExecutablePath:
                "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex",
            cwd: cwd,
            cpuPercent: cores.map {
                MachineCPUShare(cores: CoreEquivalents(cores: $0), processorCount: 8)
            } ?? MachineCPUShare(percent: 1),
            residentBytes: 1_024,
            basename: "codex"
        )
    }

    private func waitForHostCount(
        _ expected: Int64,
        connection: SQLiteConnection
    ) async throws -> Int64 {
        for _ in 0..<200 {
            let count = try await connection.intScalar("SELECT COUNT(*) FROM host_samples") ?? -1
            if count == expected { return count }
            try await Task.sleep(for: .milliseconds(5))
        }
        return try await connection.intScalar("SELECT COUNT(*) FROM host_samples") ?? -1
    }

    /// A rule drain already in flight used to swallow the request that arrived during
    /// it: `scheduleRuleDrain` saw a live task and returned, while that task had
    /// already taken its one snapshot of the queue. The input accepted meanwhile then
    /// waited for the next sampling cycle, and a case that runs exactly two cycles
    /// never got one. That is how a plain defect reached CI disguised as three tests
    /// that only failed under load.
    func testAnInputAcceptedWhileADrainRunsIsStillEvaluated() async throws {
        let clock = FixtureClock(Date(timeIntervalSince1970: 2_000_000_000))
        let backend = RecordingPersistentBackend()
        let fixture = try DaemonFixture(
            clock: clock,
            host: FixtureHostConditions(
                cpuPercent: MachineCPUShare(percent: 90),
                memoryPressure: .warning
            ),
            databaseRecovery: DatabaseRecovery(clock: clock.now, open: { _ in backend })
        )
        defer { fixture.remove() }
        let running = try await fixture.start()

        // Memory pressure opens on the first cycle and parks that drain inside its
        // commit. The CPU rule holds for five minutes, so it can only open on the
        // input accepted while the drain is held there.
        await backend.blockCommit()
        await running.daemon.runSamplingCycle()
        let parked = await DaemonFixture.poll {
            await backend.rulesThatReachedCommit().contains("memory_pressure")
        }
        clock.advance(by: 301)
        await running.daemon.runSamplingCycle()
        await backend.releaseCommit()
        let evaluated = await DaemonFixture.poll {
            await backend.rulesThatReachedCommit().contains("host_cpu_sustained")
        }
        await running.runtime.shutdown()

        XCTAssertTrue(parked, "the first drain never reached the commit it parks in")
        XCTAssertTrue(evaluated, "an input accepted while a drain ran was never evaluated")
    }


    /// A refused route used to leave no trace at all: one sentence in the panel and
    /// nothing in the journal, so an exported diagnostic could not say what had
    /// happened either. Turning Telegram on without a token is the case that found
    /// this on the owner's machine.
    func testARefusedRouteSaysWhyInTheJournal() async throws {
        let fixture = try DaemonFixture(processes: [[]])
        defer { fixture.remove() }
        let running = try await fixture.start()

        do {
            _ = try await running.daemon.handle(HelperRouteRequest.updateSettings(
                Settings(sleepMode: .off, monitoringEnabled: true, telegramEnabled: true)
            ), context: .inProcess)
            XCTFail("enabling Telegram without a token should refuse")
        } catch {}
        await running.runtime.shutdown()

        let journal = try String(
            contentsOf: fixture.root
                .appendingPathComponent("logs", isDirectory: true)
                .appendingPathComponent("saqlume.log"),
            encoding: .utf8
        )
        XCTAssertTrue(journal.contains("update_settings"), journal)
        XCTAssertTrue(journal.contains("telegram_token_missing"), journal)
    }

    /// An uninstall moves the data folder to the Trash while the helper is still on
    /// its way out: the socket closes on the third shutdown stage and the journal's
    /// last line is written on the sixth. The logger deliberately recreates a logs
    /// directory that has gone — otherwise diagnostics would stay empty for good
    /// after one — so a removal that reported itself complete left a folder holding
    /// a single line behind. The helper is told why it is stopping; it can hold its
    /// tongue.
    func testAShutdownForUninstallLeavesNoJournalBehind() async throws {
        let fixture = try DaemonFixture(processes: [[]])
        defer { fixture.remove() }
        let running = try await fixture.start()
        // The removal, then the stop — the order the window sends them in. The
        // first is what tells the helper this is an uninstall; the second is an
        // ordinary stop and says nothing about why.
        _ = try await running.daemon.handle(HelperRouteRequest.removeIntegrations)
        _ = try await running.daemon.handle(HelperRouteRequest.shutdownHelper)
        let logs = fixture.root.appendingPathComponent("logs", isDirectory: true)
        try? FileManager.default.removeItem(at: logs)

        await running.runtime.shutdown()

        XCTAssertFalse(
            FileManager.default.fileExists(atPath: logs.path),
            "the shutdown wrote a journal into a directory the uninstall had taken"
        )
    }

    /// The stop the owner's own window asks for is not an uninstall, and it has
    /// to leave the same line as any other.
    ///
    /// The registration cycle stops the running helper over IPC before it puts
    /// the new one in place, and on 2026-09-09 that silenced the journal: the
    /// route that accepts a stop was setting the flag that belongs to the
    /// removal. The helper below went down at 12:02:58 and left no word of it,
    /// which is how a deliberate stop came to look like a disappearance. The
    /// case above this one drove the same route and passed, because driving
    /// `runtime.shutdown()` by hand never touches the flag at all.
    func testAStopAskedForOverIPCStillRecordsItself() async throws {
        let fixture = try DaemonFixture(processes: [[]])
        defer { fixture.remove() }
        let running = try await fixture.start()

        _ = try await running.daemon.handle(HelperRouteRequest.shutdownHelper)
        await running.runtime.shutdown()

        let journal = fixture.root
            .appendingPathComponent("logs", isDirectory: true)
            .appendingPathComponent("saqlume.log")
        let text = (try? String(contentsOf: journal, encoding: .utf8)) ?? ""
        XCTAssertTrue(text.contains("runtime.shutdown"), text)
    }

    /// And an ordinary stop still says so: the line is how a helper that went down
    /// on its own is told from one that was killed.
    func testAnOrdinaryShutdownStillRecordsItself() async throws {
        let fixture = try DaemonFixture(processes: [[]])
        defer { fixture.remove() }
        let running = try await fixture.start()

        await running.runtime.shutdown()

        let journal = fixture.root
            .appendingPathComponent("logs", isDirectory: true)
            .appendingPathComponent("saqlume.log")
        let text = (try? String(contentsOf: journal, encoding: .utf8)) ?? ""
        XCTAssertTrue(text.contains("runtime.shutdown"), text)
    }

    func testScreenObservationReachesSnapshotsWithAndWithoutAProcessScan() async throws {
        let fixture = try DaemonFixture(lidDisplayState: .closedScreenOn)
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let first = await running.daemon.shared.snapshot()
        fixture.processProvider.fail(with: LibprocProcessError.operationFailed(operation: "proc_listpids", pid: nil, code: EPERM))
        await running.daemon.runSamplingCycle()
        let failedScan = await running.daemon.shared.snapshot()
        await running.runtime.shutdown()
        XCTAssertEqual(first?.host.lidDisplayState, .closedScreenOn)
        XCTAssertEqual(failedScan?.host.lidDisplayState, .closedScreenOn)
    }

    func testFailedProcessScanStillReadsAndPublishesOneNetworkFact() async throws {
        let fixture = try DaemonFixture(nameService: FixtureNameService(present: false))
        defer { fixture.remove() }
        let running = try await fixture.start()
        fixture.processProvider.fail(with: LibprocProcessError.operationFailed(
            operation: "proc_listpids",
            pid: nil,
            code: EPERM
        ))

        await running.daemon.runSamplingCycle()
        let snapshot = await running.daemon.shared.snapshot()
        let samplingReadCount = fixture.nameService.readCount
        await running.runtime.shutdown()

        XCTAssertEqual(snapshot?.host.hasNameService, false)
        XCTAssertEqual(samplingReadCount, 1)
    }

}

private actor LifecycleRetentionTrigger {
    private var isReleased = false

    func sleep(_ interval: TimeInterval) async throws {
        while !isReleased {
            try await Task.sleep(for: .milliseconds(1))
        }
        isReleased = false
    }

    func release() {
        isReleased = true
    }
}

private final class FailingReleaseSleepController: SleepControlling, @unchecked Sendable {
    func apply(intent: SleepIntent) throws -> SleepState {
        SleepState(
            isPreventingSystemSleep: true,
            releasePending: true,
            lastError: "release refused"
        )
    }
}

private final class CapturedRouter: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: RequestRouter?

    var value: RequestRouter? { lock.withLock { stored } }

    func set(_ router: RequestRouter) { lock.withLock { stored = router } }
}
