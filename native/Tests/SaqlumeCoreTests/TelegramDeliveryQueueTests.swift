import Foundation
import XCTest
@testable import SaqlumeCore

final class TelegramDeliveryQueueTests: XCTestCase {
    func testOfflineItemsPersistAndRestoreInFIFOOrder() async throws {
        let persistence = MemoryTelegramStateStore()
        let first = lifecycle("open-1", incident: "incident-1", kind: .opening)
        let second = lifecycle("escalate-1", incident: "incident-1", kind: .escalation)
        let queue = TelegramDeliveryQueue(persistence: persistence)

        let acceptedFirst = try await queue.enqueue(first)
        let acceptedSecond = try await queue.enqueue(second)
        let restarted = TelegramDeliveryQueue(persistence: persistence)
        let restored = try await restarted.pending()

        XCTAssertTrue(acceptedFirst)
        XCTAssertTrue(acceptedSecond)
        XCTAssertEqual(restored, [first, second])
    }

    func testHeadThatNeverSendsIsDroppedSoTheQueueCanMoveOn() async throws {
        let persistence = MemoryTelegramStateStore()
        let queue = TelegramDeliveryQueue(persistence: persistence)
        let stuck = lifecycle("stuck", incident: "incident-1", kind: .opening)
        let next = lifecycle("next", incident: "incident-2", kind: .opening)
        _ = try await queue.enqueue(stuck)
        _ = try await queue.enqueue(next)
        let sender = ScriptedDeliverySender(
            results: Array(repeating: .failure, count: TelegramDeliveryQueue.maximumDeliveryAttempts)
        )

        for _ in 0...TelegramDeliveryQueue.maximumDeliveryAttempts {
            try await queue.deliver(using: sender)
        }

        let pending = try await queue.pending()
        let sent = await sender.sentIDs()
        XCTAssertEqual(pending, [])
        XCTAssertEqual(sent.filter { $0 == "stuck" }.count, TelegramDeliveryQueue.maximumDeliveryAttempts)
        XCTAssertTrue(sent.contains("next"))
    }

    /// Task 460: with the network gone for longer than a minute the queue took
    /// five silences for five refusals and threw the alert away.
    func testAnAlertWaitsOutAnOutageOfAnyLength() async throws {
        let persistence = MemoryTelegramStateStore()
        let queue = TelegramDeliveryQueue(persistence: persistence)
        let first = lifecycle("first", incident: "incident-1", kind: .opening)
        let second = lifecycle("second", incident: "incident-1", kind: .recovery)
        _ = try await queue.enqueue(first)
        _ = try await queue.enqueue(second)
        let outage = TelegramDeliveryQueue.maximumDeliveryAttempts * 10
        let sender = ScriptedDeliverySender(
            results: Array(repeating: .unavailable, count: outage)
        )

        for _ in 0..<outage { try await queue.deliver(using: sender) }
        let waiting = try await queue.pending()
        let stored = try await persistence.load().outbox
        let streak = await queue.deliveryFailureStreak()
        try await queue.deliver(using: sender)

        XCTAssertEqual(waiting, [first, second])
        XCTAssertEqual(stored, [first, second])
        XCTAssertEqual(streak, outage, "The pauses still have to grow.")
        let sent = await sender.sentIDs()
        XCTAssertEqual(Array(sent.suffix(2)), ["first", "second"])
        let pending = try await queue.pending()
        XCTAssertEqual(pending, [])
    }

    /// An outage neither spends the attempts of a refused message nor gives
    /// them back: a network that comes and goes must not keep one for ever.
    func testAnOutageBetweenRefusalsLeavesTheirCountAlone() async throws {
        let queue = TelegramDeliveryQueue(persistence: MemoryTelegramStateStore())
        _ = try await queue.enqueue(lifecycle("stuck", incident: "incident-1", kind: .opening))
        let limit = TelegramDeliveryQueue.maximumDeliveryAttempts
        let script: [ScriptedDeliverySender.Result] =
            Array(repeating: .failure, count: limit - 1)
            + Array(repeating: .unavailable, count: limit)
            + [.failure]
        let sender = ScriptedDeliverySender(results: script)

        for _ in 0..<(script.count - 1) { try await queue.deliver(using: sender) }
        let beforeLast = try await queue.pending()
        try await queue.deliver(using: sender)
        let afterLast = try await queue.pending()

        XCTAssertEqual(beforeLast.map(\.stableID), ["stuck"])
        XCTAssertEqual(afterLast, [])
    }

    func testDeliveryFailureStreakGrowsWhileSendingFailsAndResetsOnSuccess() async throws {
        let persistence = MemoryTelegramStateStore()
        let queue = TelegramDeliveryQueue(persistence: persistence)
        _ = try await queue.enqueue(lifecycle("one", incident: "incident-1", kind: .opening))
        let sender = ScriptedDeliverySender(results: [.failure, .failure])

        try await queue.deliver(using: sender)
        let afterFirst = await queue.deliveryFailureStreak()
        try await queue.deliver(using: sender)
        let afterSecond = await queue.deliveryFailureStreak()
        try await queue.deliver(using: sender)
        let afterSuccess = await queue.deliveryFailureStreak()

        XCTAssertEqual(afterFirst, 1)
        XCTAssertEqual(afterSecond, 2)
        XCTAssertEqual(afterSuccess, 0)
    }

    func testEnqueueDoesNotClaimSuccessForAnItemCompactionEvicted() async throws {
        let persistence = MemoryTelegramStateStore()
        let queue = TelegramDeliveryQueue(persistence: persistence)
        for index in 0..<TelegramDeliveryQueue.capacity {
            _ = try await queue.enqueue(
                lifecycle("open-\(index)", incident: "incident-\(index)", kind: .opening)
            )
        }
        let filled = try await queue.pending()
        XCTAssertEqual(filled.count, TelegramDeliveryQueue.capacity)

        await XCTAssertThrowsErrorAsync {
            _ = try await queue.enqueue(
                lifecycle("escalate-0", incident: "incident-0", kind: .escalation)
            )
        }
        let remaining = try await queue.pending()
        XCTAssertFalse(remaining.contains { $0.stableID == "escalate-0" })
    }

    func testDeliveryCadenceBacksOffWhileTheHeadKeepsFailing() {
        XCTAssertEqual(DefaultLiveTelegramRuntimeSession.deliveryDelay(afterFailures: 0), 2)
        XCTAssertEqual(DefaultLiveTelegramRuntimeSession.deliveryDelay(afterFailures: 1), 4)
        XCTAssertEqual(DefaultLiveTelegramRuntimeSession.deliveryDelay(afterFailures: 3), 16)
        XCTAssertEqual(DefaultLiveTelegramRuntimeSession.deliveryDelay(afterFailures: 30), 60)
    }

    func testMergingTwoValidStatesStaysWithinTheAcknowledgementBound() throws {
        let capacity = TelegramDeliveryQueue.deliveredUpdateCapacity
        let existing = TelegramPersistentState(
            nextOffset: 1,
            outbox: [],
            deliveredUpdateIDs: Array(1...Int64(capacity))
        )
        let bounded = TelegramPersistentState(
            nextOffset: 1,
            outbox: [],
            deliveredUpdateIDs: Array(Int64(capacity + 1)...Int64(capacity * 2))
        )

        let merged = try PersistenceMode.mergeTelegramState(existing: existing, bounded: bounded)

        XCTAssertEqual(merged.deliveredUpdateIDs.count, capacity)
        XCTAssertEqual(merged.deliveredUpdateIDs.last, Int64(capacity * 2))
    }

    func testIdenticalLifecycleAndStableUpdateIDsCoalesceDurably() async throws {
        let persistence = MemoryTelegramStateStore()
        let queue = TelegramDeliveryQueue(persistence: persistence)
        let first = lifecycle("update-41", incident: "incident-1", kind: .opening)
        let sameTransitionNewID = lifecycle("other-id", incident: "incident-1", kind: .opening)

        let accepted = try await queue.enqueue(first)
        let duplicate = try await queue.enqueue(first)
        let sameLifecycle = try await queue.enqueue(sameTransitionNewID)
        let pending = try await queue.pending()
        XCTAssertTrue(accepted)
        XCTAssertFalse(duplicate)
        XCTAssertFalse(sameLifecycle)
        XCTAssertEqual(pending, [first])
    }

    func testDistinctEscalationUpdatesForSameIncidentRemainFIFO() async throws {
        let persistence = MemoryTelegramStateStore()
        let queue = TelegramDeliveryQueue(persistence: persistence)
        let warning = TelegramDeliveryItem(
            stableID: "escalation-warning",
            kind: .escalation,
            incidentID: "incident-1",
            chatID: -4_000_000_001,
            text: "Warning summary"
        )
        let critical = TelegramDeliveryItem(
            stableID: "escalation-critical",
            kind: .escalation,
            incidentID: "incident-1",
            chatID: -4_000_000_001,
            text: "Critical summary"
        )

        _ = try await queue.enqueue(warning)
        let acceptedCritical = try await queue.enqueue(critical)
        let pending = try await queue.pending()

        XCTAssertTrue(acceptedCritical)
        XCTAssertEqual(pending, [warning, critical])
    }

    func testFailedSendRetainsHeadAndRetryRemovesSuccessfulPrefixWithoutReordering() async throws {
        let persistence = MemoryTelegramStateStore()
        let queue = TelegramDeliveryQueue(persistence: persistence)
        let values = [
            lifecycle("a", incident: "i1", kind: .opening),
            lifecycle("b", incident: "i1", kind: .escalation),
            lifecycle("c", incident: "i1", kind: .recovery),
        ]
        for value in values { _ = try await queue.enqueue(value) }
        let firstSender = ScriptedDeliverySender(results: [.success, .failure])

        try await queue.deliver(using: firstSender)
        let retained = try await queue.pending()
        XCTAssertEqual(retained, Array(values.dropFirst()))

        let retrySender = ScriptedDeliverySender(results: [.success, .success])
        try await queue.deliver(using: retrySender)
        let pending = try await queue.pending()
        let sentIDs = await retrySender.sentIDs()
        XCTAssertEqual(pending, [])
        XCTAssertEqual(sentIDs, ["b", "c"])
    }

    func testPersistenceFailureLeavesInMemoryAndDurableQueueAtomic() async throws {
        let persistence = MemoryTelegramStateStore(failReplaceAttempts: [2])
        let queue = TelegramDeliveryQueue(persistence: persistence)
        let first = lifecycle("a", incident: "i1", kind: .opening)
        let second = lifecycle("b", incident: "i2", kind: .opening)
        let accepted = try await queue.enqueue(first)
        XCTAssertTrue(accepted)

        await XCTAssertThrowsErrorAsync { _ = try await queue.enqueue(second) }

        let pending = try await queue.pending()
        let durable = try await persistence.load().outbox
        XCTAssertEqual(pending, [first])
        XCTAssertEqual(durable, [first])
    }

    func testCapacityNeverExceeds100AndEvictsWholeLifecycleChainInsteadOfOrphaningRecovery() async throws {
        let persistence = MemoryTelegramStateStore()
        let queue = TelegramDeliveryQueue(persistence: persistence)
        _ = try await queue.enqueue(lifecycle("old-open", incident: "old", kind: .opening))
        _ = try await queue.enqueue(lifecycle("old-recovery", incident: "old", kind: .recovery))
        for index in 0..<99 {
            _ = try await queue.enqueue(lifecycle(
                "open-\(index)",
                incident: "incident-\(index)",
                kind: .opening
            ))
        }

        let pending = try await queue.pending()

        XCTAssertEqual(pending.count, 99)
        XCTAssertFalse(pending.contains { $0.incidentID == "old" })
        XCTAssertFalse(orphanRecoveryExists(in: pending))
    }

    func testSQLiteSettingsStateRestoresOffsetAndOutboxWithoutMigration() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("telegram-state-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let connection = try SQLiteConnection(at: root.appendingPathComponent("state.sqlite3"))
        try await SchemaMigrator(connection: connection).migrate()
        let store = SQLiteTelegramStateStore(
            connection: connection,
            clock: { Date(timeIntervalSince1970: 1_787_299_200) }
        )
        let item = TelegramDeliveryItem(
            stableID: "telegram.update.42.response",
            kind: .message,
            incidentID: nil,
            chatID: -4_000_000_001,
            text: "Bounded response",
            sourceUpdateID: 42
        )

        try await store.replaceDeliveryState(outbox: [item], deliveredUpdateIDs: [])
        let queued = try await store.load()
        XCTAssertEqual(queued.outbox, [item])
        try await store.replaceDeliveryState(outbox: [], deliveredUpdateIDs: [42])
        let reopened = SQLiteTelegramStateStore(connection: connection)
        let state = try await reopened.load()

        XCTAssertEqual(state.version, 1)
        XCTAssertEqual(state.nextOffset, 0)
        XCTAssertEqual(state.outbox, [])
        XCTAssertEqual(state.deliveredUpdateIDs, [42])
        try await reopened.commitNextOffset(43, deliveredUpdateIDs: [])
        let committed = try await reopened.load()
        XCTAssertEqual(committed.nextOffset, 43)
        XCTAssertEqual(committed.deliveredUpdateIDs, [])
        let schemaVersion = try await connection.intScalar("PRAGMA user_version")
        XCTAssertEqual(schemaVersion, SchemaMigrator.latestVersion)
        await connection.close()
    }

    func testConcurrentSQLiteOffsetAndOutboxWritesCannotOverwriteEachOther() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("telegram-state-race-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let connection = try SQLiteConnection(at: root.appendingPathComponent("state.sqlite3"))
        try await SchemaMigrator(connection: connection).migrate()
        let store = SQLiteTelegramStateStore(connection: connection)
        let item = lifecycle("concurrent", incident: "incident", kind: .opening)

        async let outboxWrite: Void = store.replaceDeliveryState(
            outbox: [item],
            deliveredUpdateIDs: []
        )
        async let offsetWrite: Void = store.commitNextOffset(43, deliveredUpdateIDs: [])
        _ = try await (outboxWrite, offsetWrite)
        let state = try await store.load()

        XCTAssertEqual(state.nextOffset, 43)
        XCTAssertEqual(state.outbox, [item])
        await connection.close()
    }

    func testTelegramRecoveryReplayIsAtomicAcrossOffsetOutboxAndTombstones() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("telegram-replay-atomic-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let connection = try SQLiteConnection(at: root.appendingPathComponent("state.sqlite3"))
        try await SchemaMigrator(connection: connection).migrate()
        let backend = PersistentPersistence(connection: connection)
        let original = lifecycle("original", incident: "original", kind: .opening)
        let replacement = lifecycle("replacement", incident: "replacement", kind: .opening)
        try await backend.replaceTelegramDeliveryState(
            outbox: [original],
            deliveredUpdateIDs: []
        )
        try await backend.commitTelegramNextOffset(40, deliveredUpdateIDs: [])
        try await connection.execute(
            """
            CREATE TRIGGER fail_telegram_offset
            BEFORE UPDATE ON settings
            WHEN NEW.key = 'telegram.offset.v1'
            BEGIN
                SELECT RAISE(FAIL, 'forced offset failure');
            END
            """
        )

        do {
            try await backend.replayTelegram(
                state: TelegramPersistentState(
                    nextOffset: 43,
                    outbox: [replacement],
                    deliveredUpdateIDs: [42]
                ),
                securityEvents: []
            )
            XCTFail("Expected replay to fail")
        } catch {}
        let restored = try await backend.loadTelegramState()

        XCTAssertEqual(restored.nextOffset, 40)
        XCTAssertEqual(restored.outbox, [original])
        XCTAssertEqual(restored.deliveredUpdateIDs, [])
        await connection.close()
    }

    func testTelegramPersistenceFollowsRecoveryFacadeAcrossFailoverAndReplacement() async throws {
        let first = RecoveringTelegramBackend()
        let replacement = RecoveringTelegramBackend()
        let opener = TelegramRecoveryOpener(backends: [first, replacement])
        let clock = TelegramRecoveryClock(Date(timeIntervalSince1970: 1_787_299_200))
        let recovery = DatabaseRecovery(
            clock: clock.now,
            open: { url in try await opener.open(url) }
        )
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("telegram-recovery-(UUID().uuidString).sqlite3")
        let mode = await recovery.openOrQuarantine(at: databaseURL)
        let stateStore: any TelegramStatePersisting = mode
        let auditStore: any TelegramSecurityEventPersisting = mode
        let item = lifecycle("recoverable", incident: "incident", kind: .opening)

        try await stateStore.replaceDeliveryState(outbox: [item], deliveredUpdateIDs: [])
        await first.failNextTelegramWrite()
        try await stateStore.commitNextOffset(43, deliveredUpdateIDs: [])
        try await auditStore.record(TelegramSecurityEvent(
            id: "telegram.security.unauthorized.42",
            category: "telegram_unauthorized",
            occurredAt: Date(timeIntervalSince1970: 1_787_299_201)
        ))
        clock.advance(by: 61)
        _ = await recovery.openOrQuarantine(at: databaseURL)

        let restored = try await stateStore.load()
        let auditIDs = await replacement.telegramSecurityEventIDs()
        let firstCloseCount = await first.closeCount()
        XCTAssertEqual(restored.nextOffset, 43)
        XCTAssertEqual(restored.outbox, [item])
        XCTAssertEqual(auditIDs, ["telegram.security.unauthorized.42"])
        XCTAssertEqual(firstCloseCount, 1)
    }

    func testInitialRecoveryInstallPreservesExistingTelegramState() async throws {
        let item = lifecycle("existing", incident: "incident", kind: .opening)
        let existing = TelegramPersistentState(nextOffset: 43, outbox: [item])
        let backend = RecoveringTelegramBackend(initialState: existing)
        let opener = TelegramRecoveryOpener(backends: [backend])
        let recovery = DatabaseRecovery(open: { url in try await opener.open(url) })
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("telegram-existing-\(UUID().uuidString).sqlite3")

        let mode = await recovery.openOrQuarantine(at: databaseURL)
        let restored = try await mode.loadTelegramState()

        XCTAssertEqual(restored, existing)
    }

    func testSameQueueReloadsExistingTelegramStateAfterInitialBoundedOpenRecovers() async throws {
        let existingItem = lifecycle("existing", incident: "existing", kind: .opening)
        let existing = TelegramPersistentState(nextOffset: 43, outbox: [existingItem])
        let backend = RecoveringTelegramBackend(initialState: existing)
        let opener = InitiallyFailingTelegramRecoveryOpener(backend: backend)
        let clock = TelegramRecoveryClock(Date(timeIntervalSince1970: 1_787_299_200))
        let recovery = DatabaseRecovery(
            clock: clock.now,
            open: { url in try await opener.open(url) }
        )
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("telegram-live-queue-\(UUID().uuidString).sqlite3")
        let mode = await recovery.openOrQuarantine(at: databaseURL)
        let queue = TelegramDeliveryQueue(persistence: mode)
        let boundedOffset = try await queue.requestedOffset()
        let boundedOutbox = try await queue.pending()
        XCTAssertEqual(boundedOffset, 0)
        XCTAssertEqual(boundedOutbox, [])

        clock.advance(by: 61)
        _ = await recovery.openOrQuarantine(at: databaseURL)

        let recoveredOffset = try await queue.requestedOffset()
        let recoveredOutbox = try await queue.pending()
        XCTAssertEqual(recoveredOffset, 43)
        XCTAssertEqual(recoveredOutbox, [existingItem])
    }

    func testInitialRecoveryMergesBoundedAndExistingTelegramStateWithoutLoss() async throws {
        let existingItem = lifecycle("existing", incident: "existing", kind: .opening)
        let boundedItem = lifecycle("bounded", incident: "bounded", kind: .opening)
        let backend = RecoveringTelegramBackend(initialState: TelegramPersistentState(
            nextOffset: 43,
            outbox: [existingItem]
        ))
        let opener = InitiallyFailingTelegramRecoveryOpener(backend: backend)
        let clock = TelegramRecoveryClock(Date(timeIntervalSince1970: 1_787_299_200))
        let recovery = DatabaseRecovery(
            clock: clock.now,
            open: { url in try await opener.open(url) }
        )
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("telegram-merge-\(UUID().uuidString).sqlite3")
        let mode = await recovery.openOrQuarantine(at: databaseURL)
        let queue = TelegramDeliveryQueue(persistence: mode)
        let boundedOffset = try await queue.requestedOffset()
        XCTAssertEqual(boundedOffset, 0)
        _ = try await queue.enqueue(boundedItem)
        try await queue.commitNextOffset(5)

        clock.advance(by: 61)
        _ = await recovery.openOrQuarantine(at: databaseURL)

        let recoveredOffset = try await queue.requestedOffset()
        let recoveredOutbox = try await queue.pending()
        let duplicateWasEnqueued = try await queue.enqueue(existingItem)
        XCTAssertEqual(recoveredOffset, 43)
        XCTAssertEqual(recoveredOutbox, [existingItem, boundedItem])
        XCTAssertFalse(duplicateWasEnqueued)
        try await queue.commitNextOffset(44)
        let durable = try await backend.loadTelegramState()
        XCTAssertEqual(durable.nextOffset, 44)
        XCTAssertEqual(durable.outbox, [existingItem, boundedItem])
    }

    func testInitialRecoveryUsesBoundedTombstoneBeforePruningItAtRecoveredOffset() async throws {
        let response = TelegramDeliveryItem(
            stableID: "telegram.update.42.response",
            kind: .message,
            incidentID: nil,
            chatID: -4_000_000_001,
            text: "Bounded response",
            sourceUpdateID: 42
        )
        let backend = RecoveringTelegramBackend(initialState: TelegramPersistentState(
            nextOffset: 43,
            outbox: [response]
        ))
        let opener = InitiallyFailingTelegramRecoveryOpener(backend: backend)
        let clock = TelegramRecoveryClock(Date(timeIntervalSince1970: 1_787_299_200))
        let recovery = DatabaseRecovery(
            clock: clock.now,
            open: { url in try await opener.open(url) }
        )
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("telegram-merge-tombstone-\(UUID().uuidString).sqlite3")
        let mode = await recovery.openOrQuarantine(at: databaseURL)
        let queue = TelegramDeliveryQueue(persistence: mode)
        _ = try await queue.enqueue(response)
        let sender = ScriptedDeliverySender(results: [.success])
        try await queue.deliver(using: sender)
        try await queue.commitNextOffset(5)

        clock.advance(by: 61)
        _ = await recovery.openOrQuarantine(at: databaseURL)

        let recoveredOutbox = try await queue.pending()
        let durable = try await backend.loadTelegramState()
        let sentIDs = await sender.sentIDs()
        XCTAssertEqual(recoveredOutbox, [])
        XCTAssertEqual(durable.outbox, [])
        XCTAssertEqual(durable.deliveredUpdateIDs, [])
        XCTAssertEqual(sentIDs, ["telegram.update.42.response"])
    }

    func testRecoveryCompactsTwoFullOutboxesWithoutOrphaningLifecycleChains() async throws {
        let evictedOpening = lifecycle("existing-old-opening", incident: "existing-old", kind: .opening)
        let evictedRecovery = lifecycle("existing-old-recovery", incident: "existing-old", kind: .recovery)
        let existingMessages = (0..<98).map {
            message("existing-\($0)", sourceUpdateID: Int64($0))
        }
        let existing = [evictedOpening, evictedRecovery] + existingMessages
        let existingOverlap = existingMessages[97]
        let boundedOverlap = message(
            existingOverlap.stableID,
            sourceUpdateID: 997,
            text: "Bounded copy must not replace persistent copy"
        )
        let boundedMessages = (0..<99).map {
            message("bounded-\($0)", sourceUpdateID: Int64(100 + $0))
        }
        let backend = RecoveringTelegramBackend(initialState: TelegramPersistentState(
            outbox: existing
        ))
        let opener = InitiallyFailingTelegramRecoveryOpener(backend: backend)
        let clock = TelegramRecoveryClock(Date(timeIntervalSince1970: 1_787_299_200))
        let recovery = DatabaseRecovery(clock: clock.now, open: { url in try await opener.open(url) })
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("telegram-capacity-merge-\(UUID().uuidString).sqlite3")
        let mode = await recovery.openOrQuarantine(at: databaseURL)
        let queue = TelegramDeliveryQueue(persistence: mode)
        _ = try await queue.requestedOffset()
        for item in [boundedOverlap] + boundedMessages { _ = try await queue.enqueue(item) }

        clock.advance(by: 61)
        _ = await recovery.openOrQuarantine(at: databaseURL)

        let expected = [existingOverlap] + boundedMessages
        let sameQueueState = try await queue.pending()
        let durable = try await backend.loadTelegramState()
        let persistentInstalled = await mode.persistentBackendForTesting() != nil
        XCTAssertTrue(persistentInstalled)
        XCTAssertEqual(sameQueueState, expected)
        XCTAssertEqual(durable.outbox, expected)
        XCTAssertEqual(Set(durable.outbox.map(\.stableID)).count, 100)
        XCTAssertFalse(orphanRecoveryExists(in: durable.outbox))
    }

    func testRecoveryPreservesTwoFullDisjointTombstoneSets() async throws {
        let replacementTombstones = Array(Int64(300)..<Int64(400))
        let backend = RecoveringTelegramBackend(initialState: TelegramPersistentState(
            deliveredUpdateIDs: replacementTombstones
        ))
        let opener = InitiallyFailingTelegramRecoveryOpener(backend: backend)
        let clock = TelegramRecoveryClock(Date(timeIntervalSince1970: 1_787_299_200))
        let recovery = DatabaseRecovery(clock: clock.now, open: { url in try await opener.open(url) })
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("telegram-tombstone-capacity-\(UUID().uuidString).sqlite3")
        let mode = await recovery.openOrQuarantine(at: databaseURL)
        let queue = TelegramDeliveryQueue(persistence: mode)
        for sourceUpdateID in Int64(200)..<Int64(300) {
            _ = try await queue.enqueue(message(
                "bounded-tombstone-\(sourceUpdateID)",
                sourceUpdateID: sourceUpdateID
            ))
        }
        try await queue.deliver(using: ScriptedDeliverySender(results: []))

        clock.advance(by: 61)
        _ = await recovery.openOrQuarantine(at: databaseURL)

        let durable = try await backend.loadTelegramState()
        let persistentInstalled = await mode.persistentBackendForTesting() != nil
        let sameQueueOutbox = try await queue.pending()
        XCTAssertTrue(persistentInstalled)
        XCTAssertEqual(durable.deliveredUpdateIDs, Array(Int64(200)..<Int64(400)))
        XCTAssertEqual(sameQueueOutbox, [])
    }

    func testBlockedSendAcceptsRecoveryThatAlreadyCommittedItsSourceUpdate() async throws {
        let head = message("in-flight", sourceUpdateID: 41)
        let backend = RecoveringTelegramBackend(initialState: TelegramPersistentState(
            nextOffset: 42,
            deliveredUpdateIDs: [41]
        ))
        let opener = InitiallyFailingTelegramRecoveryOpener(backend: backend)
        let clock = TelegramRecoveryClock(Date(timeIntervalSince1970: 1_787_299_200))
        let recovery = DatabaseRecovery(clock: clock.now, open: { url in try await opener.open(url) })
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("telegram-in-flight-recovery-\(UUID().uuidString).sqlite3")
        let mode = await recovery.openOrQuarantine(at: databaseURL)
        let queue = TelegramDeliveryQueue(persistence: mode)
        _ = try await queue.enqueue(head)
        let sender = BlockingDeliverySender()
        let delivery = Task { try await queue.deliver(using: sender) }
        await sender.waitUntilSendBlocks()

        clock.advance(by: 61)
        _ = await recovery.openOrQuarantine(at: databaseURL)
        await sender.releaseSends()
        try await delivery.value

        let sentIDs = await sender.sentIDs()
        let sameQueueOutbox = try await queue.pending()
        let durable = try await backend.loadTelegramState()
        XCTAssertEqual(sentIDs, ["in-flight"])
        XCTAssertEqual(sameQueueOutbox, [])
        XCTAssertEqual(durable.outbox, [])
    }

    func testBlockedSendNeverRemovesRecoveredLookalikeHead() async throws {
        let inFlight = message("shared-stable-id", sourceUpdateID: 41, text: "First bounded response")
        let recoveredLookalike = message(
            "shared-stable-id",
            sourceUpdateID: 42,
            text: "Unrelated bounded response"
        )
        let backend = RecoveringTelegramBackend(initialState: TelegramPersistentState(
            nextOffset: 42,
            outbox: [recoveredLookalike],
            deliveredUpdateIDs: [41]
        ))
        let opener = InitiallyFailingTelegramRecoveryOpener(backend: backend)
        let clock = TelegramRecoveryClock(Date(timeIntervalSince1970: 1_787_299_200))
        let recovery = DatabaseRecovery(clock: clock.now, open: { url in try await opener.open(url) })
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("telegram-in-flight-lookalike-\(UUID().uuidString).sqlite3")
        let mode = await recovery.openOrQuarantine(at: databaseURL)
        let queue = TelegramDeliveryQueue(persistence: mode)
        _ = try await queue.enqueue(inFlight)
        let sender = BlockingThenFailingDeliverySender()
        let delivery = Task { try await queue.deliver(using: sender) }
        await sender.waitUntilFirstSendBlocks()

        clock.advance(by: 61)
        _ = await recovery.openOrQuarantine(at: databaseURL)
        await sender.releaseFirstSend()
        try await delivery.value

        let sentItems = await sender.sentItems()
        let sameQueueOutbox = try await queue.pending()
        let durable = try await backend.loadTelegramState()
        XCTAssertEqual(sentItems, [inFlight, recoveredLookalike])
        XCTAssertEqual(sameQueueOutbox, [recoveredLookalike])
        XCTAssertEqual(durable.outbox, [recoveredLookalike])
    }

    func testDeliveryReconcilesRecoveredGenerationBeforeRemovingSentItem() async throws {
        let existingItem = lifecycle("existing", incident: "existing", kind: .opening)
        let boundedItem = lifecycle("bounded", incident: "bounded", kind: .opening)
        let backend = RecoveringTelegramBackend(initialState: TelegramPersistentState(
            nextOffset: 43,
            outbox: [existingItem]
        ))
        let opener = InitiallyFailingTelegramRecoveryOpener(backend: backend)
        let clock = TelegramRecoveryClock(Date(timeIntervalSince1970: 1_787_299_200))
        let recovery = DatabaseRecovery(
            clock: clock.now,
            open: { url in try await opener.open(url) }
        )
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("telegram-delivery-recovery-\(UUID().uuidString).sqlite3")
        let mode = await recovery.openOrQuarantine(at: databaseURL)
        let queue = TelegramDeliveryQueue(persistence: mode)
        _ = try await queue.enqueue(boundedItem)
        let sender = BlockingDeliverySender()
        let delivery = Task { try await queue.deliver(using: sender) }
        await sender.waitUntilSendBlocks()

        clock.advance(by: 61)
        _ = await recovery.openOrQuarantine(at: databaseURL)
        await sender.releaseSends()
        try await delivery.value

        let sentIDs = await sender.sentIDs()
        let durable = try await backend.loadTelegramState()
        XCTAssertEqual(sentIDs, ["bounded", "existing"])
        XCTAssertEqual(durable.nextOffset, 43)
        XCTAssertEqual(durable.outbox, [])
    }

    func testEnqueueReloadsWhenPersistenceGenerationChangesAfterSnapshot() async throws {
        let existingItem = lifecycle("existing", incident: "existing", kind: .opening)
        let boundedItem = lifecycle("bounded", incident: "bounded", kind: .opening)
        let persistence = GenerationChangingQueueStore(existingItem: existingItem)
        let queue = TelegramDeliveryQueue(persistence: persistence)

        _ = try await queue.enqueue(boundedItem)

        let pending = try await queue.pending()
        let durable = await persistence.load()
        XCTAssertEqual(pending, [existingItem, boundedItem])
        XCTAssertEqual(durable.outbox, [existingItem, boundedItem])
    }

    func testConcurrentEnqueuesCannotLoseEitherDurableItem() async throws {
        let persistence = BlockingReplaceQueueStore()
        let queue = TelegramDeliveryQueue(persistence: persistence)
        let first = lifecycle("concurrent-a", incident: "incident-a", kind: .opening)
        let second = lifecycle("concurrent-b", incident: "incident-b", kind: .opening)

        let firstTask = Task { try await queue.enqueue(first) }
        await persistence.waitUntilFirstReplaceBlocks()
        let secondTask = Task { try await queue.enqueue(second) }
        await Task.yield()
        await persistence.releaseFirstReplace()
        _ = try await (firstTask.value, secondTask.value)
        let pending = try await queue.pending()
        let durable = try await persistence.load().outbox

        XCTAssertEqual(pending, [first, second])
        XCTAssertEqual(durable, [first, second])
    }

    func testConcurrentDeliverCallsNeverSendTheSameHeadTwice() async throws {
        let persistence = MemoryTelegramStateStore()
        let queue = TelegramDeliveryQueue(persistence: persistence)
        let item = lifecycle("single-head", incident: "incident", kind: .opening)
        _ = try await queue.enqueue(item)
        let sender = BlockingDeliverySender()

        let first = Task { try await queue.deliver(using: sender) }
        await sender.waitUntilSendBlocks()
        let second = Task { try await queue.deliver(using: sender) }
        await Task.yield()
        await sender.releaseSends()
        _ = try await (first.value, second.value)
        let sent = await sender.sentIDs()
        let pending = try await queue.pending()

        XCTAssertEqual(sent, ["single-head"])
        XCTAssertEqual(pending, [])
    }

    func testIncidentCandidateProducesStableBoundedLifecycleDeliveryItem() throws {
        let candidate = IncidentNotificationCandidate(
            kind: .escalated,
            incident: Incident(
                id: "memory_pressure:host",
                ruleID: "memory_pressure",
                severity: "critical",
                status: "active",
                message: "Memory pressure is critical",
                openedAt: Date(timeIntervalSince1970: 1_787_299_200)
            )
        )

        let item = try TelegramDeliveryItem.lifecycle(
            candidate: candidate,
            chatID: -4_000_000_001,
            language: .en
        )

        XCTAssertEqual(item.kind, .escalation)
        XCTAssertEqual(item.incidentID, "memory_pressure:host")
        XCTAssertEqual(item.chatID, -4_000_000_001)
        XCTAssertEqual(item.text, "🟣 [escalated · critical] Memory pressure is critical")
        XCTAssertEqual(
            item.stableID,
            try TelegramDeliveryItem.lifecycle(
                candidate: candidate,
                chatID: -4_000_000_001,
                language: .en
            ).stableID
        )

        // The identity does not move with the language, and that is the whole
        // reason it hashes the English sentence: an owner who switched languages
        // would otherwise be sent every transition still in the outbox again.
        XCTAssertEqual(
            item.stableID,
            try TelegramDeliveryItem.lifecycle(
                candidate: candidate,
                chatID: -4_000_000_001,
                language: .ru
            ).stableID
        )

        let different = try TelegramDeliveryItem.lifecycle(
            candidate: IncidentNotificationCandidate(
                kind: .updated,
                incident: Incident(
                    id: "memory_pressure:host",
                    ruleID: "memory_pressure",
                    severity: "warning",
                    status: "active",
                    message: "Memory pressure remains elevated",
                    openedAt: Date(timeIntervalSince1970: 1_787_299_200)
                )
            ),
            chatID: -4_000_000_001,
            language: .en
        )
        XCTAssertNotEqual(item.stableID, different.stableID)
        XCTAssertFalse(item.stableID.contains("memory_pressure:host"))
    }

    /// The defect this wave was told to fix. Every transition was printed
    /// `[severity] message` alike, so the owner read
    /// «[warning] WindowServer has held 0.24 cores…» as a new alert when it was
    /// the all-clear. The kind is known — it was simply never said.
    func testARecoveryDoesNotReadAsAnAlert() throws {
        let reason = RuleReason.stuckProcessReleased(program: "WindowServer")
        let candidate = IncidentNotificationCandidate(
            kind: .recovered,
            incident: Incident(
                id: "stuck_process:system-400",
                ruleID: "stuck_process",
                severity: "warning",
                status: "recovered",
                message: "WindowServer has dropped to 0.24 cores.",
                openedAt: Date(timeIntervalSince1970: 1_787_299_200),
                measurements: [
                    RuleMeasurement(subject: .processCPU, unit: .cores, number: 0.24),
                ],
                reason: reason
            )
        )

        XCTAssertEqual(
            try TelegramDeliveryItem.lifecycle(
                candidate: candidate,
                chatID: -4_000_000_001,
                language: .en
            ).text,
            "🟢 [recovered] <b>WindowServer</b> has dropped to 24% of a core"
        )
        XCTAssertEqual(
            try TelegramDeliveryItem.lifecycle(
                candidate: candidate,
                chatID: -4_000_000_001,
                language: .ru
            ).text,
            "🟢 [отбой] <b>WindowServer</b> сбросил нагрузку до 24% ядра"
        )
    }

    /// Seen before it is read. A phone shows a notification for a second on a lock
    /// screen, and in that second the only question is whether something started
    /// or something ended — which is what the owner asked this for.
    func testEveryKindIsMarkedBeforeItIsWorded() throws {
        func mark(_ kind: RuleTransitionKind, _ severity: String) throws -> String {
            let text = try TelegramDeliveryItem.lifecycle(
                candidate: IncidentNotificationCandidate(
                    kind: kind,
                    incident: Incident(
                        id: "memory_pressure:host",
                        ruleID: "memory_pressure",
                        severity: severity,
                        status: kind == .recovered ? "recovered" : "active",
                        message: "Memory pressure is warning",
                        openedAt: Date(timeIntervalSince1970: 1_787_299_200)
                    )
                ),
                chatID: -4_000_000_001,
                language: .ru
            ).text
            return String(text.prefix(while: { $0 != " " }))
        }

        XCTAssertEqual(try mark(.opened, "warning"), "🟠")
        XCTAssertEqual(try mark(.opened, "critical"), "🔴")
        XCTAssertEqual(try mark(.escalated, "critical"), "🟣")
        XCTAssertEqual(try mark(.recovered, "warning"), "🟢")
        XCTAssertEqual(try mark(.recovered, "critical"), "🟢", "it is over either way")

        // An update repeats the mark of the level it reports rather than having
        // one of its own: the news of an update is that nothing has changed, and
        // a mark of its own would suggest something had. The word beside it is
        // what says this is a repeat.
        XCTAssertEqual(try mark(.updated, "warning"), try mark(.opened, "warning"))
        XCTAssertEqual(try mark(.updated, "critical"), try mark(.opened, "critical"))

        // Four levels, four marks: one standing for two would say nothing.
        XCTAssertEqual(
            Set([
                try mark(.opened, "warning"), try mark(.opened, "critical"),
                try mark(.escalated, "critical"), try mark(.recovered, "warning"),
            ]).count,
            4
        )
    }

    /// An all-clear that does not say how long is an all-clear the owner has to
    /// date himself against the opening message he has scrolled past.
    func testAnAllClearSaysHowLongTheIncidentLasted() throws {
        let opened = Date(timeIntervalSince1970: 1_787_299_200)
        let item = try TelegramDeliveryItem.lifecycle(
            candidate: IncidentNotificationCandidate(
                kind: .recovered,
                incident: Incident(
                    id: "stuck_process:system-400",
                    ruleID: "stuck_process",
                    severity: "warning",
                    status: "recovered",
                    message: "WindowServer has dropped to 24% of a core",
                    openedAt: opened,
                    measurements: [
                        RuleMeasurement(subject: .processCPU, unit: .cores, number: 0.24),
                    ],
                    reason: .stuckProcessReleased(program: "WindowServer")
                )
            ),
            chatID: -4_000_000_001,
            language: .ru,
            heldFor: 95 * 60
        )

        XCTAssertEqual(
            item.text,
            "🟢 [отбой] <b>WindowServer</b> сбросил нагрузку до 24% ядра · длилось 1 час 35 минут"
        )
    }

    /// Only the all-clear. An opening has lasted nothing yet, and an update
    /// quotes how long the condition has held — a different quantity measured
    /// from a different moment.
    func testAnOpeningSaysNothingAboutHowLongItHasLasted() throws {
        let item = try TelegramDeliveryItem.lifecycle(
            candidate: IncidentNotificationCandidate(
                kind: .opened,
                incident: Incident(
                    id: "memory_pressure:host",
                    ruleID: "memory_pressure",
                    severity: "warning",
                    status: "active",
                    message: "Memory pressure is warning",
                    openedAt: Date(timeIntervalSince1970: 1_787_299_200)
                )
            ),
            chatID: -4_000_000_001,
            language: .ru,
            heldFor: 95 * 60
        )

        XCTAssertFalse(item.text.contains("длилось"), item.text)
    }

    /// The severity is worth a word exactly when it is the bad one. A warning
    /// opening is the ordinary case, and naming it adds nothing the kind has not
    /// already said.
    func testAnOpeningNamesItsSeverityOnlyWhenItIsCritical() throws {
        func text(_ severity: String, _ language: AppLanguage.Resolved) throws -> String {
            try TelegramDeliveryItem.lifecycle(
                candidate: IncidentNotificationCandidate(
                    kind: .opened,
                    incident: Incident(
                        id: "low_disk_space:host",
                        ruleID: "low_disk_space",
                        severity: severity,
                        status: "active",
                        message: "Disk has 585 GB (62%) free",
                        openedAt: Date(timeIntervalSince1970: 1_787_299_200)
                    )
                ),
                chatID: -4_000_000_001,
                language: language
            ).text
        }

        XCTAssertTrue(try text("warning", .en).hasPrefix("🟠 [opened] "))
        XCTAssertTrue(try text("critical", .en).hasPrefix("🔴 [opened · critical] "))
        XCTAssertTrue(try text("warning", .ru).hasPrefix("🟠 [открыто] "))
        XCTAssertTrue(try text("critical", .ru).hasPrefix("🔴 [открыто · критично] "))
    }

    /// An all-clear does not wear the level of what it ended.
    ///
    /// «[отбой · критично]» is a contradiction in its own two words, and the
    /// owner read one on 2026-09-08. The word says how bad the machine is; an
    /// all-clear says it is no longer bad at all, and the green circle beside it
    /// has already said which incident it closes.
    func testAnAllClearIsNotCalledCritical() throws {
        func text(_ language: AppLanguage.Resolved) throws -> String {
            try TelegramDeliveryItem.lifecycle(
                candidate: IncidentNotificationCandidate(
                    kind: .recovered,
                    incident: Incident(
                        id: "lid_hold_ending:host",
                        ruleID: "lid_hold_ending",
                        severity: "critical",
                        status: "recovered",
                        message: "The lid hold is steady again",
                        openedAt: Date(timeIntervalSince1970: 1_787_299_200)
                    )
                ),
                chatID: -4_000_000_001,
                language: language
            ).text
        }

        let english = try text(.en)
        let russian = try text(.ru)
        XCTAssertTrue(english.hasPrefix("🟢 [recovered] "), english)
        XCTAssertTrue(russian.hasPrefix("🟢 [отбой] "), russian)
    }

    /// An incident from a build that only spelled sentences has no reason, and it
    /// keeps the sentence it was written with rather than losing its text to a
    /// language it was never said in.
    func testAnIncidentWithoutAReasonKeepsItsStoredSentence() throws {
        let item = try TelegramDeliveryItem.lifecycle(
            candidate: IncidentNotificationCandidate(
                kind: .opened,
                incident: Incident(
                    id: "memory_pressure:host",
                    ruleID: "memory_pressure",
                    severity: "warning",
                    status: "active",
                    message: "Memory pressure is warning",
                    openedAt: Date(timeIntervalSince1970: 1_787_299_200)
                )
            ),
            chatID: -4_000_000_001,
            language: .ru
        )

        XCTAssertEqual(item.text, "🟠 [открыто] Memory pressure is warning")
    }

    private func lifecycle(
        _ stableID: String,
        incident: String,
        kind: TelegramDeliveryKind
    ) -> TelegramDeliveryItem {
        TelegramDeliveryItem(
            stableID: stableID,
            kind: kind,
            incidentID: incident,
            chatID: -4_000_000_001,
            text: "Bounded approved incident summary"
        )
    }

    private func message(
        _ stableID: String,
        sourceUpdateID: Int64,
        text: String = "Bounded response"
    ) -> TelegramDeliveryItem {
        TelegramDeliveryItem(
            stableID: stableID,
            kind: .message,
            incidentID: nil,
            chatID: -4_000_000_001,
            text: text,
            sourceUpdateID: sourceUpdateID
        )
    }

    private func orphanRecoveryExists(in items: [TelegramDeliveryItem]) -> Bool {
        for (index, item) in items.enumerated() where item.kind == .recovery {
            guard let incidentID = item.incidentID else { return true }
            if !items[..<index].contains(where: {
                $0.incidentID == incidentID && $0.kind == .opening
            }) { return true }
        }
        return false
    }
}



private actor BlockingReplaceQueueStore: TelegramStatePersisting {
    private var state = TelegramPersistentState()
    private var replaceAttempts = 0
    private var firstContinuation: CheckedContinuation<Void, Never>?
    func load() throws -> TelegramPersistentState { state }
    func replaceDeliveryState(
        outbox: [TelegramDeliveryItem],
        deliveredUpdateIDs: [Int64]
    ) async throws {
        replaceAttempts += 1
        if replaceAttempts == 1 {
            await withCheckedContinuation { firstContinuation = $0 }
        }
        state = TelegramPersistentState(
            nextOffset: state.nextOffset,
            outbox: outbox,
            deliveredUpdateIDs: deliveredUpdateIDs
        )
    }
    func commitNextOffset(_ offset: Int64, deliveredUpdateIDs: [Int64]) throws {
        state = TelegramPersistentState(
            nextOffset: offset,
            outbox: state.outbox,
            deliveredUpdateIDs: deliveredUpdateIDs
        )
    }
    func waitUntilFirstReplaceBlocks() async {
        while firstContinuation == nil { await Task.yield() }
    }
    func releaseFirstReplace() { firstContinuation?.resume(); firstContinuation = nil }
}

private actor GenerationChangingQueueStore: TelegramStatePersisting {
    private var state = TelegramPersistentState()
    private var generation: UInt64 = 0
    private var changesOnNextSnapshot = true
    private let existingItem: TelegramDeliveryItem

    init(existingItem: TelegramDeliveryItem) {
        self.existingItem = existingItem
    }

    func load() -> TelegramPersistentState { state }

    func loadSnapshot() -> TelegramPersistenceSnapshot {
        let snapshot = TelegramPersistenceSnapshot(state: state, generation: generation)
        if changesOnNextSnapshot {
            changesOnNextSnapshot = false
            generation = 1
            state = TelegramPersistentState(nextOffset: 43, outbox: [existingItem])
        }
        return snapshot
    }

    func replaceDeliveryState(
        outbox: [TelegramDeliveryItem],
        deliveredUpdateIDs: [Int64]
    ) {
        state = TelegramPersistentState(
            nextOffset: state.nextOffset,
            outbox: outbox,
            deliveredUpdateIDs: deliveredUpdateIDs
        )
    }

    func replaceDeliveryState(
        outbox: [TelegramDeliveryItem],
        deliveredUpdateIDs: [Int64],
        ifGenerationMatches expectedGeneration: UInt64
    ) -> Bool {
        guard generation == expectedGeneration else { return false }
        replaceDeliveryState(outbox: outbox, deliveredUpdateIDs: deliveredUpdateIDs)
        return true
    }

    func commitNextOffset(_ offset: Int64, deliveredUpdateIDs: [Int64]) {
        state = TelegramPersistentState(
            nextOffset: offset,
            outbox: state.outbox,
            deliveredUpdateIDs: deliveredUpdateIDs
        )
    }
}

private actor BlockingDeliverySender: TelegramDeliverySending {
    private var sent: [String] = []
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var released = false
    func send(_ item: TelegramDeliveryItem) async throws {
        sent.append(item.stableID)
        if !released { await withCheckedContinuation { waiters.append($0) } }
    }
    func waitUntilSendBlocks() async {
        while sent.isEmpty { await Task.yield() }
    }
    func releaseSends() {
        released = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }
    func sentIDs() -> [String] { sent }
}

private actor BlockingThenFailingDeliverySender: TelegramDeliverySending {
    private var sent: [TelegramDeliveryItem] = []
    private var firstWaiter: CheckedContinuation<Void, Never>?

    func send(_ item: TelegramDeliveryItem) async throws {
        sent.append(item)
        if sent.count == 1 {
            await withCheckedContinuation { firstWaiter = $0 }
        } else {
            throw QueueFixtureError.network
        }
    }

    func waitUntilFirstSendBlocks() async {
        while firstWaiter == nil { await Task.yield() }
    }

    func releaseFirstSend() {
        firstWaiter?.resume()
        firstWaiter = nil
    }

    func sentItems() -> [TelegramDeliveryItem] { sent }
}

private actor TelegramRecoveryOpener {
    private var backends: [RecoveringTelegramBackend]

    init(backends: [RecoveringTelegramBackend]) {
        self.backends = backends
    }

    func open(_ url: URL) throws -> any PersistentPersistenceBackend {
        guard !backends.isEmpty else { throw QueueFixtureError.persistence }
        return backends.removeFirst()
    }
}

private actor InitiallyFailingTelegramRecoveryOpener {
    private let backend: RecoveringTelegramBackend
    private var isFirstAttempt = true

    init(backend: RecoveringTelegramBackend) {
        self.backend = backend
    }

    func open(_ url: URL) throws -> any PersistentPersistenceBackend {
        if isFirstAttempt {
            isFirstAttempt = false
            throw SQLiteConnectionError.stepFailed(code: 13, message: "Storage unavailable")
        }
        return backend
    }
}

private final class TelegramRecoveryClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date

    init(_ value: Date) { self.value = value }

    func now() -> Date { lock.withLock { value } }

    func advance(by interval: TimeInterval) {
        lock.withLock { value = value.addingTimeInterval(interval) }
    }
}

private actor RecoveringTelegramBackend: PersistentPersistenceBackend {
    private var sessions: [String: SessionPersistenceRecord] = [:]
    private var adbAddresses: [String: RememberedAdbAddress] = [:]
    private var iosNames: [String: RememberedIosDevice] = [:]

    func upsert(session record: SessionPersistenceRecord) async throws {
        sessions[record.id] = record
    }

    func runRetention(now _: Date, keeping _: RetentionTerms, batchSize _: Int) async throws -> RetentionResult {
        RetentionResult(
            hostSamplesDeleted: 0,
            agentSamplesDeleted: 0,
            eventsDeleted: 0,
            sessionsDeleted: 0,
            incidentsDeleted: 0
        )
    }

    func loadRuleTransitions(limit _: Int) async throws -> [RuleTransition] { [] }

    func acknowledgeRuleTransition(stableID _: String) async throws {}

    private var state: TelegramPersistentState
    private var securityEvents: [TelegramSecurityEvent] = []
    private var shouldFailTelegramWrite = false
    private var closes = 0

    init(initialState: TelegramPersistentState = TelegramPersistentState()) {
        state = initialState
    }

    func insert(host sample: HostSample) async throws {}
    func insert(agent sample: AgentSample) async throws {}
    func replay(hostSamples: [HostSample], agentSamples: [AgentSample]) async throws {}
    func append(event: ImportantEvent) async throws {}
    func upsert(incident: Incident) async throws {}
    func query(from: Date, to: Date) async throws -> HistoryPage {
        HistoryPage(hostSamples: [], agentSamples: [], incidents: [])
    }
    func hostSeries(
        from: Date,
        to: Date,
        bucketSeconds: Int
    ) async throws -> [HostSeriesBucket] { [] }
    func incidents(from: Date, to: Date, limit: Int) async throws -> [Incident] { [] }
    func close() { closes += 1 }

    func loadTelegramState() throws -> TelegramPersistentState { state }

    func replaceTelegramDeliveryState(
        outbox: [TelegramDeliveryItem],
        deliveredUpdateIDs: [Int64]
    ) throws {
        try failTelegramWriteIfRequested()
        state = TelegramPersistentState(
            nextOffset: state.nextOffset,
            outbox: outbox,
            deliveredUpdateIDs: deliveredUpdateIDs
        )
    }

    func commitTelegramNextOffset(_ offset: Int64, deliveredUpdateIDs: [Int64]) throws {
        try failTelegramWriteIfRequested()
        state = TelegramPersistentState(
            nextOffset: offset,
            outbox: state.outbox,
            deliveredUpdateIDs: deliveredUpdateIDs
        )
    }

    /// This backend is about Telegram; the phone addresses are stored here
    /// only because the port says they can be.
    func forgetAdbAddress(_ address: String) throws {
        adbAddresses = adbAddresses.filter { $0.value.address != address }
    }

    func rememberAdbAddress(_ remembered: RememberedAdbAddress) throws {
        adbAddresses[remembered.serial] = remembered
    }

    func rememberedAdbAddresses() throws -> [RememberedAdbAddress] {
        adbAddresses.values.sorted { $0.rememberedAt > $1.rememberedAt }
    }

    func rememberIosDevice(_ remembered: RememberedIosDevice) throws {
        iosNames[remembered.udid] = remembered
    }

    func rememberedIosDevices() throws -> [RememberedIosDevice] {
        iosNames.values.sorted { $0.rememberedAt > $1.rememberedAt }
    }

    func forgetIosDevice(_ udid: String) throws {
        iosNames[udid] = nil
    }

    func recordTelegramSecurityEvent(_ event: TelegramSecurityEvent) throws {
        try failTelegramWriteIfRequested()
        if !securityEvents.contains(where: { $0.id == event.id }) {
            securityEvents.append(event)
        }
    }

    func replayTelegram(
        state: TelegramPersistentState?,
        securityEvents: [TelegramSecurityEvent]
    ) throws {
        if let state { self.state = state }
        for event in securityEvents where !self.securityEvents.contains(where: { $0.id == event.id }) {
            self.securityEvents.append(event)
        }
    }

    func failNextTelegramWrite() { shouldFailTelegramWrite = true }
    func telegramSecurityEventIDs() -> [String] { securityEvents.map(\.id) }
    func closeCount() -> Int { closes }

    private func failTelegramWriteIfRequested() throws {
        guard shouldFailTelegramWrite else { return }
        shouldFailTelegramWrite = false
        throw SQLiteConnectionError.stepFailed(code: 13, message: "Storage unavailable")
    }
}


private func XCTAssertThrowsErrorAsync(
    _ expression: () async throws -> Void,
    file: StaticString = #filePath,
    line: UInt = #line
) async {
    do {
        try await expression()
        XCTFail("Expected an error", file: file, line: line)
    } catch {}
}
