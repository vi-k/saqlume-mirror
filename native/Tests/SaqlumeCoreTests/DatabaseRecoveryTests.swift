import Foundation
import SQLite3
import XCTest
@testable import SaqlumeCore

final class DatabaseRecoveryTests: XCTestCase {
    func testEventsAndIncidentsWrittenInMemoryReachTheDatabaseOnPromotion() async throws {
        let fixture = try RecoveryDatabaseFixture()
        defer { fixture.remove() }
        let now = try utcDate("2026-08-20T12:00:00Z")
        let clock = MutableRecoveryClock(now)
        let opener = SequencedRecoveryOpener()
        let replacement = RecordingPersistentBackend()
        await opener.enqueueFailure(
            .openFailed(code: SQLITE_FULL, message: "database or disk is full"),
            at: fixture.databaseURL
        )
        await opener.enqueueSuccess(replacement, at: fixture.databaseURL)
        let recovery = DatabaseRecovery(
            clock: { clock.now() },
            open: { try await opener.open($0) }
        )
        let facade = await recovery.openOrQuarantine(at: fixture.databaseURL)
        try await facade.append(event: ImportantEvent(
            id: "event-1",
            type: "critical_database_recovery",
            occurredAt: now
        ))
        try await facade.upsert(incident: Incident(
            id: "incident-1",
            ruleID: "memory_pressure",
            severity: "warning",
            status: "active",
            message: "Memory pressure is warning",
            openedAt: now
        ))

        // Five of the eight write domains were replayed on promotion; anything an
        // outage recorded in the other three stayed in memory until the process died.
        clock.advance(by: 60)
        _ = await recovery.openOrQuarantine(at: fixture.databaseURL)

        let replayedEvents = await replacement.replayedEvents()
        let replayedIncidents = await replacement.replayedIncidents()
        XCTAssertEqual(replayedEvents.map(\.id), ["event-1"])
        XCTAssertEqual(replayedIncidents.map(\.id), ["incident-1"])
    }

    func testADatabaseFromANewerBuildIsNeitherQuarantinedNorRetriedEveryMinute() async throws {
        let fixture = try RecoveryDatabaseFixture()
        defer { fixture.remove() }
        let seeded = try SQLiteConnection(at: fixture.databaseURL)
        try await seeded.execute("PRAGMA user_version=99")
        await seeded.close()
        let now = try utcDate("2026-08-20T12:00:00Z")
        let clock = MutableRecoveryClock(now)
        let opener = CountingRecoveryOpener()
        let recovery = DatabaseRecovery(
            clock: { clock.now() },
            open: { url in try await opener.open(url) }
        )

        let facade = await recovery.openOrQuarantine(at: fixture.databaseURL)

        let kind = await facade.backendKind()
        let reported = await recovery.databaseIsFromANewerBuild()
        // The data is good and this build is the old one: quarantine would destroy it.
        let siblings = try FileManager.default.contentsOfDirectory(
            atPath: fixture.root.path
        )
        XCTAssertEqual(kind, .boundedMemory)
        XCTAssertTrue(reported)
        XCTAssertFalse(siblings.contains { $0.contains("corrupt-") }, "\(siblings)")

        clock.advance(by: 120)
        _ = await recovery.openOrQuarantine(at: fixture.databaseURL)
        let attempts = await opener.count()
        XCTAssertEqual(attempts, 1, "two minutes later it must not have tried again")
    }

    func testBoundedFailoverReplayCannotReopenEndedSessionWithSameStableID() async throws {
        let fixture = try RecoveryDatabaseFixture()
        defer { fixture.remove() }
        let now = try utcDate("2026-08-20T12:00:00Z")
        let clock = MutableRecoveryClock(now)
        let opener = SequencedRecoveryOpener()
        let replacement = RecordingPersistentBackend()
        await opener.enqueueFailure(
            .openFailed(code: SQLITE_FULL, message: "database or disk is full"),
            at: fixture.databaseURL
        )
        await opener.enqueueSuccess(replacement, at: fixture.databaseURL)
        let recovery = DatabaseRecovery(
            clock: { clock.now() },
            open: { try await opener.open($0) }
        )
        let facade = await recovery.openOrQuarantine(at: fixture.databaseURL)
        try await facade.upsert(session: SessionPersistenceRecord(
            id: "stable-session",
            vendor: .codex,
            state: .ended,
            cwdBasename: "project",
            startedAt: now,
            endedAt: now.addingTimeInterval(20)
        ))
        try await facade.upsert(session: SessionPersistenceRecord(
            id: "stable-session",
            vendor: .codex,
            state: .working,
            cwdBasename: "project",
            startedAt: now.addingTimeInterval(5),
            endedAt: nil
        ))

        clock.advance(by: 60)
        _ = await recovery.openOrQuarantine(at: fixture.databaseURL)

        let record = await replacement.sessionRecord(id: "stable-session")
        XCTAssertEqual(record?.state, .ended)
        XCTAssertEqual(record?.startedAt, now)
        XCTAssertEqual(record?.endedAt, now.addingTimeInterval(20))
    }

    func testNonDurableStopPreflightRecoversAsTerminalRejectedAuditWithoutSignals() async throws {
        let fixture = try RecoveryDatabaseFixture()
        defer { fixture.remove() }
        let now = try utcDate("2026-08-20T12:00:00Z")
        let clock = MutableRecoveryClock(now)
        let opener = SequencedRecoveryOpener()
        let replacement = RecordingPersistentBackend()
        await opener.enqueueFailure(
            .openFailed(code: SQLITE_FULL, message: "database or disk is full"),
            at: fixture.databaseURL
        )
        await opener.enqueueSuccess(replacement, at: fixture.databaseURL)
        let recovery = DatabaseRecovery(
            clock: { clock.now() },
            open: { try await opener.open($0) }
        )
        let facade = await recovery.openOrQuarantine(at: fixture.databaseURL)
        let signals = RecoveryStopSignalSender()
        let random = RecoveryStopRandomCounter()
        let root = ProcessIdentity(pid: 410, startTime: 4_100, uid: 501)
        let coordinator = StopCoordinator(
            sessions: RecoveryStopSessionProvider(root: root),
            processes: RecoveryStopProcessProvider(root: root),
            signals: signals,
            audits: facade,
            effectiveUID: 501,
            randomBytes: { count in random.bytes(count: count) },
            monotonicNow: { 10 },
            wallClock: { now },
            sleeper: RecoveryStopSleeper()
        )
        let challenge = await coordinator.prepare(sessionID: "recovering-stop", channel: .local)
        let challengeID = try XCTUnwrap(challenge.id)

        let result = await coordinator.confirm(challengeID: challengeID)
        let attemptsBeforeRecovery = signals.attempts

        XCTAssertEqual(result.state, .rejected)
        XCTAssertEqual(result.reason, .auditUnavailable)
        XCTAssertTrue(attemptsBeforeRecovery.isEmpty)

        clock.advance(by: 60)
        _ = await recovery.openOrQuarantine(at: fixture.databaseURL)
        await coordinator.flushPendingFinalizations()
        let recovered = await replacement.stopAuditRecords()
        let pendingFinalizations = await coordinator.pendingFinalizationCount()
        let replay = await coordinator.confirm(challengeID: challengeID)
        let attemptsAfterReplay = signals.attempts

        XCTAssertEqual(recovered.count, 1)
        XCTAssertEqual(recovered.first?.resultID, result.id)
        XCTAssertEqual(recovered.first?.state, .rejected)
        XCTAssertEqual(recovered.first?.resultReason, .auditUnavailable)
        XCTAssertNotNil(recovered.first?.completedAt)
        XCTAssertEqual(pendingFinalizations, 0)
        XCTAssertEqual(replay, result)
        XCTAssertEqual(attemptsAfterReplay, attemptsBeforeRecovery)
        try await replacement.replayStopAudits(recovered)
        let replayedCount = await replacement.stopAuditRecords().count
        XCTAssertEqual(replayedCount, 1)
    }

    func testStopAuditBuffersAcrossOutageAndReplaysFinalStateIdempotently() async throws {
        let fixture = try RecoveryDatabaseFixture()
        defer { fixture.remove() }
        let now = try utcDate("2026-08-20T12:00:00Z")
        let clock = MutableRecoveryClock(now)
        let opener = SequencedRecoveryOpener()
        let replacement = RecordingPersistentBackend()
        await opener.enqueueFailure(
            .openFailed(code: SQLITE_FULL, message: "database or disk is full"),
            at: fixture.databaseURL
        )
        await opener.enqueueSuccess(replacement, at: fixture.databaseURL)
        let recovery = DatabaseRecovery(
            clock: { clock.now() },
            open: { try await opener.open($0) }
        )
        let facade = await recovery.openOrQuarantine(at: fixture.databaseURL)
        let intent = stopAuditRecord(state: .intent, completedAt: nil)
        let final = stopAuditRecord(state: .partial, completedAt: now.addingTimeInterval(11))

        do {
            try await facade.insertStopAuditIntent(intent)
            XCTFail("Bounded memory cannot claim a durable preflight write")
        } catch {
            XCTAssertEqual(error as? StopAuditPersistenceError, .notDurable)
        }
        do {
            try await facade.finalizeStopAudit(final)
            XCTFail("Bounded memory finalization must report that replay is pending")
        } catch {
            XCTAssertEqual(error as? StopAuditPersistenceError, .notDurable)
        }
        do {
            try await facade.insertStopAuditIntent(intent)
            XCTFail("A stale intent remains non-durable during the outage")
        } catch {
            XCTAssertEqual(error as? StopAuditPersistenceError, .notDurable)
        }

        clock.advance(by: 60)
        _ = await recovery.openOrQuarantine(at: fixture.databaseURL)
        let recoveredRecords = await replacement.stopAuditRecords()
        XCTAssertEqual(recoveredRecords, [final])

        try await replacement.replayStopAudits([final])
        let idempotentRecords = await replacement.stopAuditRecords()
        XCTAssertEqual(idempotentRecords, [final])
    }

    func testConcurrentHealthyOpenPublishesOneFacadeAndOneBackend() async throws {
        let fixture = try RecoveryDatabaseFixture()
        defer { fixture.remove() }
        let opener = ControlledRecoveryOpener()
        let recovery = DatabaseRecovery(open: { try await opener.open($0) })

        async let firstCall = recovery.openOrQuarantine(at: fixture.databaseURL)
        await opener.waitForAttempts(1, at: fixture.databaseURL)
        async let secondCall = recovery.openOrQuarantine(at: fixture.databaseURL)
        await Task.yield()
        let backend = RecordingPersistentBackend()
        await opener.succeedNext(at: fixture.databaseURL, with: backend)
        let (first, second) = await (firstCall, secondCall)

        let kind = await first.backendKind()
        let published = await first.persistentBackendForTesting()
        let attempts = await opener.attemptCount(at: fixture.databaseURL)
        XCTAssertTrue(first === second)
        XCTAssertEqual(kind, .persistent)
        XCTAssertTrue((published as AnyObject?) === backend)
        XCTAssertEqual(attempts, 1)
    }

    func testURLChangeDiscardsAndClosesStaleOpenedBackend() async throws {
        let fixture = try RecoveryDatabaseFixture()
        defer { fixture.remove() }
        let secondURL = fixture.root.appendingPathComponent("other.sqlite3")
        let opener = ControlledRecoveryOpener()
        let recovery = DatabaseRecovery(open: { try await opener.open($0) })

        async let staleCall = recovery.openOrQuarantine(at: fixture.databaseURL)
        await opener.waitForAttempts(1, at: fixture.databaseURL)
        async let activeCall = recovery.openOrQuarantine(at: secondURL)
        await opener.waitForAttempts(1, at: secondURL)
        let staleBackend = RecordingPersistentBackend()
        let activeBackend = RecordingPersistentBackend()
        await opener.succeedNext(at: fixture.databaseURL, with: staleBackend)
        await opener.succeedNext(at: secondURL, with: activeBackend)
        let (staleFacade, activeFacade) = await (staleCall, activeCall)

        let staleKind = await staleFacade.backendKind()
        let activeKind = await activeFacade.backendKind()
        let staleCloses = await staleBackend.closeCount()
        let activeCloses = await activeBackend.closeCount()
        XCTAssertFalse(staleFacade === activeFacade)
        XCTAssertEqual(staleKind, .boundedMemory)
        XCTAssertEqual(activeKind, .persistent)
        XCTAssertEqual(staleCloses, 1)
        XCTAssertEqual(activeCloses, 0)
    }

    func testSupersededURLResetReturnsItsInvalidatedFacadeDuringBlockedClose() async throws {
        let fixture = try RecoveryDatabaseFixture()
        defer { fixture.remove() }
        let secondURL = fixture.root.appendingPathComponent("second.sqlite3")
        let thirdURL = fixture.root.appendingPathComponent("third.sqlite3")
        let opener = ControlledRecoveryOpener()
        let recovery = DatabaseRecovery(open: { try await opener.open($0) })
        let firstBackend = RecordingPersistentBackend()

        async let firstOpening = recovery.openOrQuarantine(at: fixture.databaseURL)
        await opener.waitForAttempts(1, at: fixture.databaseURL)
        await opener.succeedNext(at: fixture.databaseURL, with: firstBackend)
        _ = await firstOpening
        await firstBackend.blockClose()

        async let supersededCall = recovery.openOrQuarantine(at: secondURL)
        await firstBackend.waitForCloseCount(1)
        async let activeCall = recovery.openOrQuarantine(at: thirdURL)
        await opener.waitForAttempts(1, at: thirdURL)
        let activeBackend = RecordingPersistentBackend()
        await opener.succeedNext(at: thirdURL, with: activeBackend)
        let activeFacade = await activeCall
        await firstBackend.releaseClose()
        let supersededFacade = await supersededCall

        let supersededKind = await supersededFacade.backendKind()
        let activeKind = await activeFacade.backendKind()
        let secondAttempts = await opener.attemptCount(at: secondURL)
        XCTAssertFalse(supersededFacade === activeFacade)
        XCTAssertEqual(supersededKind, .boundedMemory)
        XCTAssertEqual(activeKind, .persistent)
        XCTAssertEqual(secondAttempts, 0)
    }

    func testRecoveryReplaysBoundedSamplesBeforePublishingPersistentBackend() async throws {
        let fixture = try RecoveryDatabaseFixture()
        defer { fixture.remove() }
        let now = try utcDate("2026-08-20T12:00:00Z")
        let clock = MutableRecoveryClock(now)
        let opener = SequencedRecoveryOpener()
        let replacement = RecordingPersistentBackend()
        await opener.enqueueFailure(
            .openFailed(code: SQLITE_FULL, message: "database or disk is full"),
            at: fixture.databaseURL
        )
        await opener.enqueueSuccess(replacement, at: fixture.databaseURL)
        let recovery = DatabaseRecovery(
            clock: { clock.now() },
            open: { try await opener.open($0) }
        )
        let facade = await recovery.openOrQuarantine(at: fixture.databaseURL)
        let hostSample = try host(index: 11, at: now)
        let agentSample = AgentSample(
            sessionID: "outage-session",
            capturedAt: now,
            cpuPercent: MachineCPUShare(percent: 22),
            memoryBytes: 2_048
        )
        try await facade.insert(host: hostSample)
        try await facade.insert(agent: agentSample)

        clock.advance(by: 60)
        let recoveredFacade = await recovery.openOrQuarantine(at: fixture.databaseURL)

        let replayCalls = await replacement.replayCallCount()
        let counts = await facade.sampleCounts()
        let page = try await facade.query(from: now, to: now)
        XCTAssertTrue(facade === recoveredFacade)
        XCTAssertEqual(replayCalls, 1)
        XCTAssertEqual(counts, BoundedSampleCounts(host: 0, agent: 0))
        XCTAssertEqual(page.hostSamples, [hostSample])
        XCTAssertEqual(page.agentSamples, [agentSample])
    }

    func testPersistentReplayRollsBackAllSamplesWhenOneValueCannotBeStored() async throws {
        let fixture = try RecoveryDatabaseFixture()
        defer { fixture.remove() }
        let now = try utcDate("2026-08-20T12:00:00Z")
        let store = try await PersistentPersistence.open(at: fixture.databaseURL)
        let hostSample = try host(index: 21, at: now)
        let invalidAgent = AgentSample(
            sessionID: "overflow-session",
            capturedAt: now,
            cpuPercent: MachineCPUShare(percent: 1),
            memoryBytes: UInt64.max
        )

        do {
            try await store.replay(hostSamples: [hostSample], agentSamples: [invalidAgent])
            XCTFail("Expected replay to reject an out-of-range agent sample")
        } catch {
            XCTAssertEqual(error as? PersistenceRepositoryError, .valueOutOfRange)
        }

        let hostCount = try await store.connection.intScalar("SELECT COUNT(*) FROM host_samples")
        let agentCount = try await store.connection.intScalar("SELECT COUNT(*) FROM agent_samples")
        let sessionCount = try await store.connection.intScalar("SELECT COUNT(*) FROM sessions")
        XCTAssertEqual(hostCount, 0)
        XCTAssertEqual(agentCount, 0)
        XCTAssertEqual(sessionCount, 0)
        await store.close()
    }

    func testURLResetDuringBlockedReplayRejectsAndClosesStaleInstall() async throws {
        let fixture = try RecoveryDatabaseFixture()
        defer { fixture.remove() }
        let replacementURL = fixture.root.appendingPathComponent("replacement.sqlite3")
        let now = try utcDate("2026-08-20T12:00:00Z")
        let clock = MutableRecoveryClock(now)
        let events = RecoveryTransitionEvents()
        let opener = SequencedRecoveryOpener()
        let staleBackend = RecordingPersistentBackend()
        let activeBackend = RecordingPersistentBackend()
        await opener.enqueueFailure(
            .openFailed(code: SQLITE_FULL, message: "database or disk is full"),
            at: fixture.databaseURL
        )
        await opener.enqueueSuccess(staleBackend, at: fixture.databaseURL)
        await opener.enqueueSuccess(activeBackend, at: replacementURL)
        await opener.reportOpen(at: replacementURL, to: events)
        await staleBackend.blockReplay(reportingTo: events)
        let recovery = DatabaseRecovery(
            clock: { clock.now() },
            open: { try await opener.open($0) }
        )
        let staleFacade = await recovery.openOrQuarantine(at: fixture.databaseURL)
        try await staleFacade.insert(host: host(index: 31, at: now))
        clock.advance(by: 60)
        let retryTask = Task {
            let facade = await recovery.openOrQuarantine(at: fixture.databaseURL)
            await events.record(.retryCompleted)
            return facade
        }

        let firstEvent = await events.next()
        guard firstEvent == .replayStarted else {
            _ = await retryTask.value
            return XCTFail("Expected replay to suspend before install commit, got \(firstEvent)")
        }
        let activeTask = Task {
            await recovery.openOrQuarantine(at: replacementURL)
        }
        let resetEvent = await events.next()
        XCTAssertEqual(resetEvent, .replacementOpenStarted)
        let activeFacade = await activeTask.value
        await staleBackend.releaseReplay()
        _ = await retryTask.value

        let staleKind = await staleFacade.backendKind()
        let activeKind = await activeFacade.backendKind()
        let stalePublished = await staleFacade.persistentBackendForTesting()
        let staleCloses = await staleBackend.closeCount()
        XCTAssertEqual(staleKind, .boundedMemory)
        XCTAssertEqual(activeKind, .persistent)
        XCTAssertNil(stalePublished)
        XCTAssertEqual(staleCloses, 1)
    }

    func testURLResetDuringFailingReplayLeavesStaleFacadeOutOfTransition() async throws {
        let fixture = try RecoveryDatabaseFixture()
        defer { fixture.remove() }
        let replacementURL = fixture.root.appendingPathComponent("replacement.sqlite3")
        let now = try utcDate("2026-08-20T12:00:00Z")
        let clock = MutableRecoveryClock(now)
        let events = RecoveryTransitionEvents()
        let opener = SequencedRecoveryOpener()
        let staleBackend = RecordingPersistentBackend()
        let activeBackend = RecordingPersistentBackend()
        await opener.enqueueFailure(
            .openFailed(code: SQLITE_FULL, message: "database or disk is full"),
            at: fixture.databaseURL
        )
        await opener.enqueueSuccess(staleBackend, at: fixture.databaseURL)
        await opener.enqueueSuccess(activeBackend, at: replacementURL)
        await staleBackend.failNextReplay(
            with: .stepFailed(code: SQLITE_IOERR, message: "disk I/O error"),
            reportingTo: events
        )
        let recovery = DatabaseRecovery(
            clock: { clock.now() },
            open: { try await opener.open($0) }
        )
        let staleFacade = await recovery.openOrQuarantine(at: fixture.databaseURL)
        try await staleFacade.insert(host: host(index: 32, at: now))
        clock.advance(by: 60)
        let retryTask = Task {
            await recovery.openOrQuarantine(at: fixture.databaseURL)
        }

        let replayEvent = await events.next()
        XCTAssertEqual(replayEvent, .replayStarted)
        let activeFacade = await recovery.openOrQuarantine(at: replacementURL)
        await staleBackend.releaseReplay()
        _ = await retryTask.value

        let staleInstallInFlight = await staleFacade.installInFlightForTesting()
        let staleCloseCount = await staleBackend.closeCount()
        let activeKind = await activeFacade.backendKind()
        XCTAssertFalse(staleInstallInFlight)
        XCTAssertEqual(staleCloseCount, 1)
        XCTAssertEqual(activeKind, .persistent)
    }

    func testUnavailableReplayKeepsSamplesAndThrottlesFromFailureTime() async throws {
        let fixture = try RecoveryDatabaseFixture()
        defer { fixture.remove() }
        let now = try utcDate("2026-08-20T12:00:00Z")
        let clock = MutableRecoveryClock(now)
        let events = RecoveryTransitionEvents()
        let opener = SequencedRecoveryOpener()
        let failedReplayBackend = RecordingPersistentBackend()
        let unexpectedBackend = RecordingPersistentBackend()
        await opener.enqueueFailure(
            .openFailed(code: SQLITE_FULL, message: "database or disk is full"),
            at: fixture.databaseURL
        )
        await opener.enqueueSuccess(failedReplayBackend, at: fixture.databaseURL)
        await opener.enqueueSuccess(unexpectedBackend, at: fixture.databaseURL)
        await failedReplayBackend.failNextReplay(
            with: .stepFailed(code: SQLITE_FULL, message: "database or disk is full"),
            reportingTo: events
        )
        let recovery = DatabaseRecovery(
            clock: { clock.now() },
            open: { try await opener.open($0) }
        )
        let facade = await recovery.openOrQuarantine(at: fixture.databaseURL)
        let hostSample = try host(index: 51, at: now)
        let agentSample = AgentSample(
            sessionID: "failed-replay-session",
            capturedAt: now,
            cpuPercent: MachineCPUShare(percent: 52),
            memoryBytes: 5_200
        )
        try await facade.insert(host: hostSample)
        try await facade.insert(agent: agentSample)
        clock.advance(by: 60)
        let retryTask = Task {
            await recovery.openOrQuarantine(at: fixture.databaseURL)
        }
        let replayEvent = await events.next()
        XCTAssertEqual(replayEvent, .replayStarted)
        clock.advance(by: 120)
        await failedReplayBackend.releaseReplay()
        _ = await retryTask.value
        await failedReplayBackend.waitForCloseCount(1)

        let immediateFacade = await recovery.openOrQuarantine(at: fixture.databaseURL)

        let attempts = await opener.attemptCount(at: fixture.databaseURL)
        let kind = await facade.backendKind()
        let counts = await facade.sampleCounts()
        let page = try await facade.query(from: now, to: now)
        let failedCloses = await failedReplayBackend.closeCount()
        XCTAssertTrue(facade === immediateFacade)
        XCTAssertEqual(attempts, 2)
        XCTAssertEqual(kind, .boundedMemory)
        XCTAssertEqual(counts, BoundedSampleCounts(host: 1, agent: 1))
        XCTAssertEqual(page.hostSamples, [hostSample])
        XCTAssertEqual(page.agentSamples, [agentSample])
        XCTAssertEqual(failedCloses, 1)
    }

    func testWriteRacingBlockedReplayIsStoredOnceAfterTransition() async throws {
        let fixture = try RecoveryDatabaseFixture()
        defer { fixture.remove() }
        let now = try utcDate("2026-08-20T12:00:00Z")
        let clock = MutableRecoveryClock(now)
        let events = RecoveryTransitionEvents()
        let opener = SequencedRecoveryOpener()
        let replacement = RecordingPersistentBackend()
        await opener.enqueueFailure(
            .openFailed(code: SQLITE_FULL, message: "database or disk is full"),
            at: fixture.databaseURL
        )
        await opener.enqueueSuccess(replacement, at: fixture.databaseURL)
        await replacement.blockReplay(reportingTo: events)
        let recovery = DatabaseRecovery(
            clock: { clock.now() },
            open: { try await opener.open($0) }
        )
        let facade = await recovery.openOrQuarantine(at: fixture.databaseURL)
        let outageSample = try host(index: 61, at: now)
        let racingSample = try host(index: 62, at: now.addingTimeInterval(1))
        try await facade.insert(host: outageSample)
        clock.advance(by: 60)
        let retryTask = Task {
            await recovery.openOrQuarantine(at: fixture.databaseURL)
        }
        let replayEvent = await events.next()
        XCTAssertEqual(replayEvent, .replayStarted)
        let racingWriteStarted = RecoveryTransitionEvents()
        let racingWrite = Task {
            await racingWriteStarted.record(.racingWriteStarted)
            try await facade.insert(host: racingSample)
        }
        let writeEvent = await racingWriteStarted.next()
        XCTAssertEqual(writeEvent, .racingWriteStarted)
        _ = await facade.sampleCounts()

        await replacement.releaseReplay()
        _ = await retryTask.value
        try await racingWrite.value

        let page = try await facade.query(
            from: now,
            to: now.addingTimeInterval(1)
        )
        let counts = await facade.sampleCounts()
        let directInserts = await replacement.hostInsertCount()
        XCTAssertEqual(page.hostSamples.map(\.cpuPercent.percent), [61, 62])
        XCTAssertEqual(counts, BoundedSampleCounts(host: 0, agent: 0))
        XCTAssertEqual(directInserts, 2)
    }

    func testSecondFailoverDoesNotResurrectPreviouslyReplayedSamples() async throws {
        let fixture = try RecoveryDatabaseFixture()
        defer { fixture.remove() }
        let now = try utcDate("2026-08-20T12:00:00Z")
        let clock = MutableRecoveryClock(now)
        let opener = SequencedRecoveryOpener()
        let replacement = RecordingPersistentBackend()
        await opener.enqueueFailure(
            .openFailed(code: SQLITE_FULL, message: "database or disk is full"),
            at: fixture.databaseURL
        )
        await opener.enqueueSuccess(replacement, at: fixture.databaseURL)
        let recovery = DatabaseRecovery(
            clock: { clock.now() },
            open: { try await opener.open($0) }
        )
        let facade = await recovery.openOrQuarantine(at: fixture.databaseURL)
        let firstOutageSample = try host(index: 71, at: now)
        let secondOutageSample = try host(index: 72, at: now.addingTimeInterval(1))
        try await facade.insert(host: firstOutageSample)
        clock.advance(by: 60)
        _ = await recovery.openOrQuarantine(at: fixture.databaseURL)
        await replacement.failNextHostWrite(
            with: .stepFailed(code: SQLITE_FULL, message: "database or disk is full")
        )

        try await facade.insert(host: secondOutageSample)

        let page = try await facade.query(
            from: now,
            to: now.addingTimeInterval(1)
        )
        let counts = await facade.sampleCounts()
        XCTAssertEqual(page.hostSamples, [secondOutageSample])
        XCTAssertEqual(counts, BoundedSampleCounts(host: 1, agent: 0))
    }

    func testRuntimeFullSwitchesSharedFacadeToBoundedStorageAndKeepsSampleCaps() async throws {
        let fixture = try RecoveryDatabaseFixture()
        defer { fixture.remove() }
        let now = try utcDate("2026-08-20T12:00:00Z")
        let opener = ControlledRecoveryOpener()
        let recovery = DatabaseRecovery(open: { try await opener.open($0) })
        let backend = RecordingPersistentBackend()

        async let opening = recovery.openOrQuarantine(at: fixture.databaseURL)
        await opener.waitForAttempts(1, at: fixture.databaseURL)
        await opener.succeedNext(at: fixture.databaseURL, with: backend)
        let facade = await opening
        let sharedFacade = await recovery.openOrQuarantine(at: fixture.databaseURL)
        await backend.failNextHostWrite(
            with: .stepFailed(code: SQLITE_FULL, message: "database or disk is full")
        )

        try await sharedFacade.insert(host: host(index: 0, at: now))

        let retainedFailure = try await facade.query(from: now, to: now)
        XCTAssertEqual(retainedFailure.hostSamples.map(\.cpuPercent.percent), [0])
        for index in 1...720 {
            try await facade.insert(host: host(index: index, at: now))
        }
        for index in 0...360 {
            try await sharedFacade.insert(agent: AgentSample(
                sessionID: "session-\(index)",
                capturedAt: now,
                cpuPercent: MachineCPUShare(percent: Double(index)),
                memoryBytes: UInt64(index)
            ))
        }

        let counts = await facade.sampleCounts()
        let page = try await sharedFacade.query(from: now, to: now)
        await backend.waitForCloseCount(1)
        let closes = await backend.closeCount()
        let kind = await facade.backendKind()
        XCTAssertTrue(facade === sharedFacade)
        XCTAssertEqual(kind, .boundedMemory)
        XCTAssertEqual(counts, BoundedSampleCounts(host: 720, agent: 360))
        XCTAssertEqual(page.hostSamples.first?.cpuPercent.percent, 1)
        XCTAssertEqual(page.hostSamples.last?.cpuPercent.percent, 720)
        XCTAssertEqual(page.agentSamples.first?.cpuPercent.percent, 1)
        XCTAssertEqual(page.agentSamples.last?.cpuPercent.percent, 360)
        XCTAssertEqual(closes, 1)
    }

    func testBlockedRuntimeCloseRetainsSampleAndThrottlesOneSharedRetry() async throws {
        let fixture = try RecoveryDatabaseFixture()
        defer { fixture.remove() }
        let now = try utcDate("2026-08-20T12:00:00Z")
        let clock = MutableRecoveryClock(now)
        let opener = SequencedRecoveryOpener()
        let failedBackend = RecordingPersistentBackend()
        let replacementBackend = RecordingPersistentBackend()
        await opener.enqueueSuccess(failedBackend, at: fixture.databaseURL)
        await opener.enqueueSuccess(replacementBackend, at: fixture.databaseURL)
        let recovery = DatabaseRecovery(
            clock: { clock.now() },
            open: { try await opener.open($0) }
        )
        let facade = await recovery.openOrQuarantine(at: fixture.databaseURL)
        clock.advance(by: 120)
        let failedSample = try host(index: 41, at: now)
        await failedBackend.failNextHostWrite(
            with: .stepFailed(code: SQLITE_FULL, message: "database or disk is full")
        )
        await failedBackend.blockClose()
        let failedInsert = Task {
            try await facade.insert(host: failedSample)
        }
        await failedBackend.waitForCloseCount(1)

        let pageDuringClose = try await facade.query(from: now, to: now)
        let immediateFacade = await recovery.openOrQuarantine(at: fixture.databaseURL)
        let immediateKind = await immediateFacade.backendKind()
        clock.advance(by: 59)
        let beforeMinuteFacade = await recovery.openOrQuarantine(at: fixture.databaseURL)
        let attemptsBeforeMinute = await opener.attemptCount(at: fixture.databaseURL)

        try await failedInsert.value
        clock.advance(by: 1)
        let readsBeforeRetry = clock.readCount()
        let firstRetry = Task { await recovery.openOrQuarantine(at: fixture.databaseURL) }
        let secondRetry = Task { await recovery.openOrQuarantine(at: fixture.databaseURL) }
        await clock.waitForReads(readsBeforeRetry + 2)
        let attemptsWhileCloseBlocked = await opener.attemptCount(at: fixture.databaseURL)
        await failedBackend.releaseClose()
        let (firstRetriedFacade, secondRetriedFacade) = await (
            firstRetry.value,
            secondRetry.value
        )

        let attemptsAfterMinute = await opener.attemptCount(at: fixture.databaseURL)
        let recoveredPage = try await facade.query(from: now, to: now)
        let counts = await facade.sampleCounts()
        XCTAssertEqual(pageDuringClose.hostSamples, [failedSample])
        XCTAssertTrue(facade === immediateFacade)
        XCTAssertTrue(facade === beforeMinuteFacade)
        XCTAssertTrue(facade === firstRetriedFacade)
        XCTAssertTrue(facade === secondRetriedFacade)
        XCTAssertEqual(immediateKind, .boundedMemory)
        XCTAssertEqual(attemptsBeforeMinute, 1)
        XCTAssertEqual(attemptsWhileCloseBlocked, 1)
        XCTAssertEqual(attemptsAfterMinute, 2)
        XCTAssertEqual(recoveredPage.hostSamples, [failedSample])
        XCTAssertEqual(counts, BoundedSampleCounts(host: 0, agent: 0))
    }

    func testFailedRetryAfterBlockedCleanupThrottlesFromActualAttemptTime() async throws {
        let fixture = try RecoveryDatabaseFixture()
        defer { fixture.remove() }
        let now = try utcDate("2026-08-20T12:00:00Z")
        let clock = MutableRecoveryClock(now)
        let opener = SequencedRecoveryOpener()
        let failedBackend = RecordingPersistentBackend()
        await opener.enqueueSuccess(failedBackend, at: fixture.databaseURL)
        for _ in 0..<3 {
            await opener.enqueueFailure(
                .openFailed(code: SQLITE_FULL, message: "database or disk is full"),
                at: fixture.databaseURL
            )
        }
        let recovery = DatabaseRecovery(
            clock: { clock.now() },
            open: { try await opener.open($0) }
        )
        let facade = await recovery.openOrQuarantine(at: fixture.databaseURL)
        clock.advance(by: 120)
        await failedBackend.failNextHostWrite(
            with: .stepFailed(code: SQLITE_FULL, message: "database or disk is full")
        )
        await failedBackend.blockClose()
        try await facade.insert(host: host(index: 42, at: now))
        await failedBackend.waitForCloseCount(1)

        clock.advance(by: 60)
        let readsBeforeBlockedRetry = clock.readCount()
        let blockedRetry = Task {
            await recovery.openOrQuarantine(at: fixture.databaseURL)
        }
        await clock.waitForReads(readsBeforeBlockedRetry + 1)
        clock.advance(by: 300)
        await failedBackend.releaseClose()
        _ = await blockedRetry.value
        let attemptsAfterActualFailure = await opener.attemptCount(at: fixture.databaseURL)

        async let firstImmediate = recovery.openOrQuarantine(at: fixture.databaseURL)
        async let secondImmediate = recovery.openOrQuarantine(at: fixture.databaseURL)
        _ = await (firstImmediate, secondImmediate)
        let attemptsImmediatelyAfterFailure = await opener.attemptCount(at: fixture.databaseURL)
        let kindImmediatelyAfterFailure = await facade.backendKind()

        clock.advance(by: 59)
        _ = await recovery.openOrQuarantine(at: fixture.databaseURL)
        let attemptsBeforeNewDeadline = await opener.attemptCount(at: fixture.databaseURL)
        clock.advance(by: 1)
        async let firstRetry = recovery.openOrQuarantine(at: fixture.databaseURL)
        async let secondRetry = recovery.openOrQuarantine(at: fixture.databaseURL)
        _ = await (firstRetry, secondRetry)
        let attemptsAtNewDeadline = await opener.attemptCount(at: fixture.databaseURL)

        XCTAssertEqual(attemptsAfterActualFailure, 2)
        XCTAssertEqual(attemptsImmediatelyAfterFailure, 2)
        XCTAssertEqual(kindImmediatelyAfterFailure, .boundedMemory)
        XCTAssertEqual(attemptsBeforeNewDeadline, 2)
        XCTAssertEqual(attemptsAtNewDeadline, 3)
    }

    func testRuntimeExtendedIOErrorOnAgentWriteRetainsFailedSample() async throws {
        let fixture = try RecoveryDatabaseFixture()
        defer { fixture.remove() }
        let now = try utcDate("2026-08-20T12:00:00Z")
        let opener = ControlledRecoveryOpener()
        let recovery = DatabaseRecovery(open: { try await opener.open($0) })
        let backend = RecordingPersistentBackend()

        async let opening = recovery.openOrQuarantine(at: fixture.databaseURL)
        await opener.waitForAttempts(1, at: fixture.databaseURL)
        await opener.succeedNext(at: fixture.databaseURL, with: backend)
        let facade = await opening
        await backend.failNextAgentWrite(
            with: .stepFailed(code: SQLITE_IOERR | (3 << 8), message: "write I/O error")
        )
        let failedSample = AgentSample(
            sessionID: "retained-session",
            capturedAt: now,
            cpuPercent: MachineCPUShare(percent: 42),
            memoryBytes: 1_024
        )

        try await facade.insert(agent: failedSample)

        let page = try await facade.query(from: now, to: now)
        await backend.waitForCloseCount(1)
        let kind = await facade.backendKind()
        let closes = await backend.closeCount()
        XCTAssertEqual(kind, .boundedMemory)
        XCTAssertEqual(page.agentSamples, [failedSample])
        XCTAssertEqual(closes, 1)
    }

    func testRuntimeFailureThrottlesConcurrentRetryAndSwapsSameFacadeToPersistent() async throws {
        let fixture = try RecoveryDatabaseFixture()
        defer { fixture.remove() }
        let now = try utcDate("2026-08-20T12:00:00Z")
        let clock = MutableRecoveryClock(now)
        let opener = ControlledRecoveryOpener()
        let recovery = DatabaseRecovery(
            clock: { clock.now() },
            open: { try await opener.open($0) }
        )
        let failedBackend = RecordingPersistentBackend()

        async let opening = recovery.openOrQuarantine(at: fixture.databaseURL)
        await opener.waitForAttempts(1, at: fixture.databaseURL)
        await opener.succeedNext(at: fixture.databaseURL, with: failedBackend)
        let facade = await opening
        await failedBackend.failNextHostWrite(
            with: .stepFailed(code: SQLITE_FULL, message: "database or disk is full")
        )
        try await facade.insert(host: host(index: 7, at: now))
        await failedBackend.waitForCloseCount(1)

        let immediateFacade = await recovery.openOrQuarantine(at: fixture.databaseURL)
        clock.advance(by: 59)
        let beforeMinuteFacade = await recovery.openOrQuarantine(at: fixture.databaseURL)
        let attemptsBeforeMinute = await opener.attemptCount(at: fixture.databaseURL)
        clock.advance(by: 1)
        async let firstRetry = recovery.openOrQuarantine(at: fixture.databaseURL)
        await opener.waitForAttempts(2, at: fixture.databaseURL)
        async let secondRetry = recovery.openOrQuarantine(at: fixture.databaseURL)
        await Task.yield()
        let replacementBackend = RecordingPersistentBackend()
        await opener.succeedNext(at: fixture.databaseURL, with: replacementBackend)
        let (firstRetriedFacade, secondRetriedFacade) = await (firstRetry, secondRetry)

        try await facade.insert(host: host(index: 8, at: now))
        let attemptsAfterMinute = await opener.attemptCount(at: fixture.databaseURL)
        let published = await facade.persistentBackendForTesting()
        let kind = await facade.backendKind()
        let failedCloses = await failedBackend.closeCount()
        let replacementInserts = await replacementBackend.hostInsertCount()
        let replacementCloses = await replacementBackend.closeCount()
        XCTAssertTrue(facade === immediateFacade)
        XCTAssertTrue(facade === beforeMinuteFacade)
        XCTAssertTrue(facade === firstRetriedFacade)
        XCTAssertTrue(facade === secondRetriedFacade)
        XCTAssertEqual(attemptsBeforeMinute, 1)
        XCTAssertEqual(attemptsAfterMinute, 2)
        XCTAssertEqual(kind, .persistent)
        XCTAssertTrue((published as AnyObject?) === replacementBackend)
        XCTAssertEqual(failedCloses, 1)
        XCTAssertEqual(replacementInserts, 2)
        XCTAssertEqual(replacementCloses, 0)
    }

    func testPersistentOpenRejectsCorruptDatabaseWithoutLeakingItsConnection() async throws {
        let fixture = try RecoveryDatabaseFixture()
        defer { fixture.remove() }
        try Data("this is not a sqlite database".utf8).write(to: fixture.databaseURL)

        do {
            _ = try await PersistentPersistence.open(at: fixture.databaseURL)
            XCTFail("Expected corrupt database open to fail")
        } catch {
            XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.databaseURL.path))
        }
    }

    func testCorruptDatabaseIsQuarantinedBeforeFreshDatabaseEmitsCriticalEvent() async throws {
        let fixture = try RecoveryDatabaseFixture()
        defer { fixture.remove() }
        let corruptBytes = Data("this is not a sqlite database".utf8)
        try corruptBytes.write(to: fixture.databaseURL)
        let now = try utcDate("2026-08-20T12:00:00Z")
        let recovery = DatabaseRecovery(clock: { now })

        let facade = await recovery.openOrQuarantine(at: fixture.databaseURL)

        guard let store = await facade.persistentBackendForTesting() as? PersistentPersistence else {
            return XCTFail("Expected a fresh persistent database")
        }
        let quarantineURL = fixture.root
            .appendingPathComponent("saqlume.sqlite3.corrupt-20260820T120000Z")
        let quarantinedBytes = try Data(contentsOf: quarantineURL)
        let version = try await store.connection.intScalar("PRAGMA user_version")
        let recoveryEvents = try await store.connection.textColumn(
            "SELECT type FROM events ORDER BY occurred_at"
        )
        XCTAssertEqual(quarantinedBytes, corruptBytes)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.databaseURL.path))
        // The fresh database is migrated all the way, whatever that is today:
        // this case is about the quarantine, not about the number.
        XCTAssertEqual(version, SchemaMigrator.latestVersion)
        XCTAssertEqual(recoveryEvents, ["critical_database_recovery"])
        await store.connection.close()
    }

    func testQuarantineTakesTheWholeDatabaseUnitIncludingCompanions() async throws {
        let fixture = try RecoveryDatabaseFixture()
        defer { fixture.remove() }
        let walBytes = try await seedUncleanWriteAheadLog(at: fixture)
        let checkpointedBytes = try Data(contentsOf: fixture.databaseURL)
        try corruptCheckpointedPage(at: fixture.databaseURL)
        let now = try utcDate("2026-08-20T12:00:00Z")
        let recovery = DatabaseRecovery(clock: { now })

        let facade = await recovery.openOrQuarantine(at: fixture.databaseURL)

        guard let store = await facade.persistentBackendForTesting() as? PersistentPersistence else {
            return XCTFail("Expected a fresh persistent database")
        }
        let quarantinedWAL = fixture.root
            .appendingPathComponent("saqlume.sqlite3.corrupt-20260820T120000Z-wal")
        let quarantinedSHM = fixture.root
            .appendingPathComponent("saqlume.sqlite3.corrupt-20260820T120000Z-shm")
        let quarantinedMain = try Data(contentsOf: fixture.root
            .appendingPathComponent("saqlume.sqlite3.corrupt-20260820T120000Z"))
        XCTAssertGreaterThan(walBytes.count, 0)
        XCTAssertGreaterThan(quarantinedMain.count, checkpointedBytes.count)
        #if os(macOS)
        // Apple's SQLite keeps the companions when the last connection
        // closes (persistent WAL); SQLite elsewhere folds the WAL into the
        // main file and removes both, which the size above already shows.
        XCTAssertTrue(FileManager.default.fileExists(atPath: quarantinedWAL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: quarantinedSHM.path))
        #else
        _ = (quarantinedWAL, quarantinedSHM)
        #endif
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.databaseURL.path))
        await store.connection.close()
    }

    private func seedUncleanWriteAheadLog(
        at fixture: RecoveryDatabaseFixture
    ) async throws -> Data {
        let staging = fixture.root.appendingPathComponent("staging", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let stagingURL = staging.appendingPathComponent("saqlume.sqlite3")
        let connection = try SQLiteConnection(at: stagingURL)
        _ = try await connection.textScalar("PRAGMA journal_mode=WAL")
        try await connection.execute(
            "CREATE TABLE owner_history (id INTEGER PRIMARY KEY, payload TEXT)"
        )
        for index in 0..<500 {
            try await connection.execute(
                "INSERT INTO owner_history (payload) VALUES (?)",
                parameters: [.text("checkpointed-\(index)")]
            )
        }
        _ = try await connection.rows("PRAGMA wal_checkpoint(TRUNCATE)")
        _ = try await connection.intScalar("PRAGMA wal_autocheckpoint=0")
        for index in 0..<200 {
            try await connection.execute(
                "INSERT INTO owner_history (payload) VALUES (?)",
                parameters: [.text("only-in-wal-\(index)")]
            )
        }
        for suffix in ["", "-wal", "-shm"] {
            try FileManager.default.copyItem(
                at: staging.appendingPathComponent("saqlume.sqlite3\(suffix)"),
                to: fixture.root.appendingPathComponent("saqlume.sqlite3\(suffix)")
            )
        }
        await connection.close()
        try FileManager.default.removeItem(at: staging)
        return try Data(contentsOf: fixture.walURL)
    }

    private func corruptCheckpointedPage(at url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: 4_096 * 3)
        try handle.write(contentsOf: Data(repeating: 0xA5, count: 4_096))
    }

    func testNoSpaceUsesBoundedSamplesAndRetriesOpeningOnlyOncePerMinute() async throws {
        let fixture = try RecoveryDatabaseFixture()
        defer { fixture.remove() }
        let now = try utcDate("2026-08-20T12:00:00Z")
        let clock = MutableRecoveryClock(now)
        let opener = FailingRecoveryOpener(error: POSIXError(.ENOSPC))
        let recovery = DatabaseRecovery(
            clock: { clock.now() },
            open: { url in try await opener.open(url) }
        )

        let facade = await recovery.openOrQuarantine(at: fixture.databaseURL)
        guard await facade.backendKind() == .boundedMemory else {
            return XCTFail("Expected bounded memory after ENOSPC")
        }
        for index in 0..<721 {
            try await facade.insert(host: host(index: index, at: now))
        }
        for index in 0..<361 {
            try await facade.insert(agent: AgentSample(
                sessionID: "session-\(index)",
                capturedAt: now,
                cpuPercent: MachineCPUShare(percent: Double(index)),
                memoryBytes: UInt64(index)
            ))
        }
        let counts = await facade.sampleCounts()
        let page = try await facade.query(from: now, to: now)

        _ = await recovery.openOrQuarantine(at: fixture.databaseURL)
        clock.advance(by: 59)
        _ = await recovery.openOrQuarantine(at: fixture.databaseURL)
        let attemptsBeforeMinute = opener.attemptCount()
        clock.advance(by: 1)
        let retriedFacade = await recovery.openOrQuarantine(at: fixture.databaseURL)
        let attemptsAtMinute = opener.attemptCount()

        XCTAssertEqual(counts, BoundedSampleCounts(host: 720, agent: 360))
        XCTAssertEqual(page.hostSamples.first?.cpuPercent.percent, 1)
        XCTAssertEqual(page.hostSamples.last?.cpuPercent.percent, 720)
        XCTAssertEqual(page.agentSamples.first?.cpuPercent.percent, 1)
        XCTAssertEqual(page.agentSamples.last?.cpuPercent.percent, 360)
        XCTAssertEqual(attemptsBeforeMinute, 1)
        XCTAssertEqual(attemptsAtMinute, 2)
        guard await retriedFacade.backendKind() == .boundedMemory else {
            return XCTFail("Expected bounded memory while ENOSPC continues")
        }
        XCTAssertTrue(facade === retriedFacade)
    }

    private func host(index: Int, at date: Date) throws -> HostSample {
        try HostSample(
            capturedAt: date,
            cpuPercent: MachineCPUShare(percent: Double(index)),
            memoryUsedBytes: UInt64(index),
            memoryTotalBytes: 1_000
        )
    }

    private func utcDate(_ value: String) throws -> Date {
        try XCTUnwrap(ISO8601DateFormatter().date(from: value))
    }
}

private struct RecoveryDatabaseFixture {
    let root: URL
    let databaseURL: URL

    var walURL: URL {
        root.appendingPathComponent("\(databaseURL.lastPathComponent)-wal")
    }

    var shmURL: URL {
        root.appendingPathComponent("\(databaseURL.lastPathComponent)-shm")
    }

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("saqlume-recovery-\(UUID().uuidString)", isDirectory: true)
        databaseURL = root.appendingPathComponent("saqlume.sqlite3")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}

private final class MutableRecoveryClock: @unchecked Sendable {
    private let lock = NSLock()
    private var instant: Date
    private var reads = 0
    private var observers: [(Int, CheckedContinuation<Void, Never>)] = []

    init(_ instant: Date) {
        self.instant = instant
    }

    func now() -> Date {
        let result = lock.withLock { () -> (Date, [CheckedContinuation<Void, Never>]) in
            reads += 1
            let ready = observers.filter { reads >= $0.0 }.map(\.1)
            observers.removeAll { reads >= $0.0 }
            return (instant, ready)
        }
        for continuation in result.1 {
            continuation.resume()
        }
        return result.0
    }

    func advance(by interval: TimeInterval) {
        lock.withLock { instant = instant.addingTimeInterval(interval) }
    }

    func readCount() -> Int {
        lock.withLock { reads }
    }

    func waitForReads(_ count: Int) async {
        if readCount() >= count { return }
        await withCheckedContinuation { continuation in
            let shouldResume = lock.withLock { () -> Bool in
                guard reads < count else { return true }
                observers.append((count, continuation))
                return false
            }
            if shouldResume {
                continuation.resume()
            }
        }
    }
}

private final class FailingRecoveryOpener: @unchecked Sendable {
    private let lock = NSLock()
    private let error: Error
    private var attempts = 0

    init(error: Error) {
        self.error = error
    }

    func open(_ url: URL) async throws -> PersistentPersistence {
        lock.withLock { attempts += 1 }
        throw error
    }

    func attemptCount() -> Int {
        lock.withLock { attempts }
    }
}

private actor ControlledRecoveryOpener {
    typealias Backend = any PersistentPersistenceBackend

    private var attempts: [URL: Int] = [:]
    private var pending: [URL: [CheckedContinuation<Backend, Never>]] = [:]
    private var observers: [URL: [(Int, CheckedContinuation<Void, Never>)]] = [:]

    func open(_ url: URL) async throws -> Backend {
        attempts[url, default: 0] += 1
        let count = attempts[url, default: 0]
        let ready = observers[url, default: []].filter { count >= $0.0 }
        observers[url, default: []].removeAll { count >= $0.0 }
        for (_, continuation) in ready {
            continuation.resume()
        }
        return await withCheckedContinuation { continuation in
            pending[url, default: []].append(continuation)
        }
    }

    func waitForAttempts(_ count: Int, at url: URL) async {
        guard attempts[url, default: 0] < count else { return }
        await withCheckedContinuation { continuation in
            observers[url, default: []].append((count, continuation))
        }
    }

    func succeedNext(at url: URL, with backend: Backend) {
        precondition(pending[url]?.isEmpty == false)
        pending[url]?.removeFirst().resume(returning: backend)
    }

    func attemptCount(at url: URL) -> Int {
        attempts[url, default: 0]
    }
}

private actor SequencedRecoveryOpener {
    typealias Backend = any PersistentPersistenceBackend

    private enum Outcome: Sendable {
        case success(Backend)
        case failure(SQLiteConnectionError)
    }

    private var outcomes: [URL: [Outcome]] = [:]
    private var attempts: [URL: Int] = [:]
    private var eventTargets: [URL: RecoveryTransitionEvents] = [:]

    func enqueueSuccess(_ backend: Backend, at url: URL) {
        outcomes[url, default: []].append(.success(backend))
    }

    func enqueueFailure(_ error: SQLiteConnectionError, at url: URL) {
        outcomes[url, default: []].append(.failure(error))
    }

    func reportOpen(at url: URL, to events: RecoveryTransitionEvents) {
        eventTargets[url] = events
    }

    func open(_ url: URL) async throws -> Backend {
        attempts[url, default: 0] += 1
        if let events = eventTargets[url] {
            await events.record(.replacementOpenStarted)
        }
        guard outcomes[url]?.isEmpty == false else {
            preconditionFailure("Missing recovery outcome for \(url)")
        }
        switch outcomes[url]!.removeFirst() {
        case let .success(backend): return backend
        case let .failure(error): throw error
        }
    }

    func attemptCount(at url: URL) -> Int {
        attempts[url, default: 0]
    }
}

private func stopAuditRecord(
    state: StopAuditState,
    completedAt: Date?
) -> StopAuditRecord {
    StopAuditRecord(
        resultID: "AQEBAQEBAQEBAQEBAQEBAQ",
        operation: .graceful,
        channel: .local,
        identities: [ProcessIdentity(pid: 100, startTime: 1_000, uid: 501)],
        attemptedSignals: [],
        exclusions: [],
        state: state,
        startedAt: Date(timeIntervalSince1970: 1_777_000_000),
        completedAt: completedAt
    )
}

private struct RecoveryStopSessionProvider: StopSessionProviding {
    let root: ProcessIdentity

    func session(id: String) -> TrackedAgentSession? {
        guard id == "recovering-stop" else { return nil }
        return TrackedAgentSession(
            id: id,
            vendor: .codex,
            rootIdentity: root,
            state: .working,
            stateSource: .process,
            cwdBasename: "RECOVERY_CANARY",
            lastSeenAt: Date(timeIntervalSince1970: 1)
        )
    }
}

private struct RecoveryStopProcessProvider: StopControlProcessProviding {
    let root: ProcessIdentity

    func stopSnapshot() -> StopControlSnapshot {
        StopControlSnapshot(
            processes: [StopControlProcess(
                process: ProcessSnapshot(
                    identity: root,
                    parentPID: 40,
                    resolvedExecutablePath: "/RECOVERY_CANARY",
                    cwd: "/RECOVERY_CANARY",
                    cpuPercent: MachineCPUShare(percent: 0),
                    residentBytes: 1,
                    basename: "RECOVERY_CANARY"
                ),
                processGroupID: 41,
                role: .agentSession
            )],
            protectedIdentities: [],
            callerProcessGroupID: 42
        )
    }
}

private final class RecoveryStopSignalSender: StopSignalSending, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [StopSignalAttempt] = []

    var attempts: [StopSignalAttempt] { lock.withLock { recorded } }

    func send(_ signal: StopSignal, to target: StopSignalTarget) -> StopSignalOutcome {
        lock.withLock {
            recorded.append(StopSignalAttempt(signal: signal, target: target, outcome: .sent))
        }
        return .sent
    }
}

private struct RecoveryStopSleeper: StopSleeping {
    func sleep(for interval: TimeInterval) async throws {}
}

private final class RecoveryStopRandomCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value: UInt8 = 1

    func bytes(count: Int) -> [UInt8] {
        lock.withLock {
            defer { value &+= 1 }
            return [UInt8](repeating: value, count: count)
        }
    }
}

private actor CountingRecoveryOpener {
    private var attempts = 0

    func open(_ url: URL) async throws -> any PersistentPersistenceBackend {
        attempts += 1
        throw SchemaMigrationError.unsupportedVersion(99)
    }

    func count() -> Int { attempts }
}
