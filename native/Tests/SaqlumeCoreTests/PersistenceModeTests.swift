import Foundation
import SQLite3
import XCTest
@testable import SaqlumeCore

/// What the helper still answers while the database is gone.
///
/// A facade with no database is not a special state reached only by a broken disk:
/// it is the state every helper starts in, before the first open succeeds. The
/// bounded store behind it holds a fixed number of rows and drops the oldest, which
/// means every question asked during an outage has a smaller true answer — and the
/// caps, the ordering and the refusals below are what the owner actually sees.
///
/// Recovery itself — quarantine, retry throttling, promotion back onto a database —
/// belongs to `DatabaseRecoveryTests`. Here the facade never leaves bounded storage.
final class PersistenceModeTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)

    /// The most transitions one answer carries. Stated here because the outbox
    /// clamps to it without naming it, and two cases below turn on the boundary.
    private static let batchLimit = 256

    /// The outbox cap, made small for the two cases that fill it to the brim. What
    /// they turn on is the boundary, not the shipped five hundred: filling that many
    /// spends twelve seconds hashing transition identities and shows nothing the
    /// eighth row does not.
    private static let smallOutbox = BoundedMemoryCapacities(ruleTransitions: 8)

    private func makeBounded(
        capacities: BoundedMemoryCapacities = BoundedMemoryCapacities()
    ) -> PersistenceMode {
        PersistenceMode(generation: 1, clock: { Self.now }, capacities: capacities)
    }

    // MARK: - Samples

    func testAFacadeWithNoDatabaseSaysItsStorageIsBounded() async throws {
        let facade = makeBounded()

        let kind = await facade.backendKind()

        XCTAssertEqual(kind, .boundedMemory)
    }

    /// Host and agent samples have separate caps because they arrive at different
    /// rates: one host sample a cycle against one per agent per cycle. A shared cap
    /// would let a busy machine's agents push the host history out.
    func testBoundedSamplesFillToTheirOwnCapsAndThenDropTheOldest() async throws {
        let capacities = BoundedMemoryCapacities()
        let facade = makeBounded(capacities: capacities)
        for index in 0..<(capacities.hostSamples + 1) {
            try await facade.insert(host: Self.hostSample(secondsFromNow: Double(index)))
        }
        for index in 0..<(capacities.agentSamples + 1) {
            try await facade.insert(agent: Self.agentSample(secondsFromNow: Double(index)))
        }

        let counts = await facade.sampleCounts()

        XCTAssertEqual(counts.host, capacities.hostSamples)
        XCTAssertEqual(counts.agent, capacities.agentSamples)
        // The first of each is what fell off: the cap keeps the newest.
        let page = try await facade.query(
            from: Self.now,
            to: Self.now.addingTimeInterval(1)
        )
        XCTAssertEqual(page.hostSamples.count, 1, "the oldest host sample survived its cap")
        XCTAssertEqual(page.agentSamples.count, 1, "the oldest agent sample survived its cap")
        XCTAssertEqual(page.hostSamples.first?.capturedAt, Self.now.addingTimeInterval(1))
    }

    func testABoundedQueryAnswersOnlyForTheWindowItWasGiven() async throws {
        let facade = makeBounded()
        try await facade.insert(host: Self.hostSample(secondsFromNow: -10))
        try await facade.insert(host: Self.hostSample(secondsFromNow: 10))
        try await facade.insert(agent: Self.agentSample(secondsFromNow: 10))
        try await facade.upsert(incident: Self.incident(id: "inside", secondsFromNow: 10))
        try await facade.upsert(incident: Self.incident(id: "outside", secondsFromNow: 100))

        let page = try await facade.query(
            from: Self.now,
            to: Self.now.addingTimeInterval(60)
        )

        XCTAssertEqual(page.hostSamples.map(\.capturedAt), [Self.now.addingTimeInterval(10)])
        XCTAssertEqual(page.agentSamples.count, 1)
        XCTAssertEqual(page.incidents.map(\.id), ["inside"])
        XCTAssertNil(page.nextCursor, "bounded storage has no cursor to hand out")
    }

    /// The same buckets the database would have built, over the twelve minutes the
    /// bounded store still holds. A gap stays a gap here too: an outage is exactly
    /// when a zero would be read as an idle machine.
    func testABoundedHostSeriesBucketsWhatIsLeftAndStillLeavesTheGap() async throws {
        let facade = makeBounded()
        try await facade.insert(host: Self.hostSample(secondsFromNow: 10, cpuPercent: 20))
        try await facade.insert(host: Self.hostSample(secondsFromNow: 20, cpuPercent: 40))
        try await facade.insert(host: Self.hostSample(secondsFromNow: 410, cpuPercent: 5))

        let buckets = try await facade.hostSeries(
            from: Self.now,
            to: Self.now.addingTimeInterval(600),
            bucketSeconds: 200
        )

        XCTAssertEqual(buckets.count, 2)
        XCTAssertEqual(buckets.first?.start, Self.now)
        XCTAssertEqual(buckets.first?.sampleCount, 2)
        XCTAssertEqual(buckets.first?.cpuPercentAverage, MachineCPUShare(percent: 30))
        XCTAssertEqual(buckets.first?.cpuPercentPeak, MachineCPUShare(percent: 40))
        XCTAssertEqual(buckets.last?.start, Self.now.addingTimeInterval(400))
    }

    /// Retention deletes rows from a database. There is none, and the bounded store
    /// evicts by its own caps rather than by age, so the answer is honest zeros
    /// instead of a count of nothing.
    func testABoundedRetentionPassDeletesNothingAndReportsExactlyThat() async throws {
        let facade = makeBounded()
        try await facade.insert(host: Self.hostSample(secondsFromNow: 0))

        let result = try await facade.runRetention(now: Self.now.addingTimeInterval(86_400 * 40))

        XCTAssertEqual(result, RetentionResult(
            hostSamplesDeleted: 0,
            agentSamplesDeleted: 0,
            eventsDeleted: 0,
            sessionsDeleted: 0,
            incidentsDeleted: 0
        ))
        let counts = await facade.sampleCounts()
        XCTAssertEqual(counts.host, 1, "a retention pass took a sample it never stored")
    }

    // MARK: - Incidents

    func testBoundedIncidentsComeBackNewestFirstAndNeverFewerThanOne() async throws {
        let facade = makeBounded()
        try await facade.upsert(incident: Self.incident(id: "oldest", secondsFromNow: -3_600))
        try await facade.upsert(incident: Self.incident(id: "middle", secondsFromNow: -1_800))
        try await facade.upsert(incident: Self.incident(id: "newest", secondsFromNow: -600))

        let window = (from: Self.now.addingTimeInterval(-86_400), to: Self.now)
        let two = try await facade.incidents(from: window.from, to: window.to, limit: 2)
        let none = try await facade.incidents(from: window.from, to: window.to, limit: 0)

        XCTAssertEqual(two.map(\.id), ["newest", "middle"])
        XCTAssertEqual(none.map(\.id), ["newest"], "a limit of zero answered with nothing at all")
    }

    /// An incident seen again is the same incident: the bounded store keys them by
    /// id, so a rule that fires every cycle for an hour costs one entry, not three
    /// hundred, and does not push the rest of the outage out of the list.
    func testAnIncidentSeenAgainReplacesItselfRatherThanFillingTheStore() async throws {
        let facade = makeBounded()
        try await facade.upsert(incident: Self.incident(id: "cpu", secondsFromNow: -60))
        try await facade.upsert(incident: Self.incident(
            id: "cpu",
            secondsFromNow: -60,
            message: "The machine is still busy."
        ))

        let incidents = try await facade.incidents(
            from: Self.now.addingTimeInterval(-86_400),
            to: Self.now,
            limit: 100
        )

        XCTAssertEqual(incidents.count, 1)
        XCTAssertEqual(incidents.first?.message, "The machine is still busy.")
    }

    // MARK: - Rule transitions

    /// The outbox is what Telegram delivers from. During an outage it lives here,
    /// and it has to behave the same way: one row per transition, and the
    /// acknowledgement of a delivered one removes it.
    func testABoundedTransitionIsHeldOnceAndLeavesOnAcknowledgement() async throws {
        let facade = makeBounded()
        let transition = Self.transition(kind: .opened, incidentID: "cpu")
        try await facade.commit(incident: Self.incident(id: "cpu", secondsFromNow: 0), transition: transition)
        try await facade.commit(incident: Self.incident(id: "cpu", secondsFromNow: 0), transition: transition)

        let held = try await facade.loadRuleTransitions()
        try await facade.acknowledgeRuleTransition(stableID: transition.stableID)
        let afterAcknowledgement = try await facade.loadRuleTransitions()

        XCTAssertEqual(held.map(\.stableID), [transition.stableID])
        XCTAssertTrue(afterAcknowledgement.isEmpty)
    }

    /// A routine update supersedes the one before it for the same incident. Holding
    /// every one of them would spend the outage's whole capacity on repetitions of
    /// a message the owner has already read.
    func testARoutineUpdateSupersedesTheOneItFollowsForTheSameIncident() async throws {
        let facade = makeBounded()
        let opened = Self.transition(kind: .opened, incidentID: "cpu")
        let firstUpdate = Self.transition(kind: .updated, incidentID: "cpu", message: "first")
        let secondUpdate = Self.transition(kind: .updated, incidentID: "cpu", message: "second")
        let otherIncident = Self.transition(kind: .updated, incidentID: "disk", message: "disk")
        for transition in [opened, firstUpdate, otherIncident, secondUpdate] {
            try await facade.commit(
                incident: Self.incident(id: transition.incidentID, secondsFromNow: 0),
                transition: transition
            )
        }

        let held = try await facade.loadRuleTransitions()

        XCTAssertEqual(held.map(\.message), ["opened", "second", "disk"])
    }

    /// Full of routine updates, an important transition takes the place of one of
    /// them: an opening or a recovery is what the owner needs to see, and a dropped
    /// "still busy" costs nothing.
    func testAFullBoundedOutboxGivesUpARoutineUpdateToHoldAnImportantOne() async throws {
        let facade = makeBounded(capacities: Self.smallOutbox)
        try await Self.fill(facade, withUpdates: Self.smallOutbox.ruleTransitions)
        let opened = Self.transition(kind: .opened, incidentID: "late")

        try await facade.commit(
            incident: Self.incident(id: "late", secondsFromNow: 0),
            transition: opened
        )

        let held = try await Self.allHeld(facade)
        XCTAssertEqual(held.count, Self.smallOutbox.ruleTransitions)
        XCTAssertTrue(held.contains { $0.stableID == opened.stableID })
    }

    /// One answer is a batch, not the whole outbox. The caller that asks for
    /// everything gets a bounded batch it can acknowledge and ask again — and the
    /// caller that asks for nothing still gets one, because a drain that requests
    /// zero rows would otherwise spin forever.
    func testTheBoundedOutboxHandsOutBatchesItCannotBeTalkedOutOf() async throws {
        let facade = makeBounded()
        try await Self.fill(facade, withOpenings: Self.batchLimit + 1)

        let everything = try await facade.loadRuleTransitions(limit: 1_000)
        let nothing = try await facade.loadRuleTransitions(limit: 0)

        XCTAssertEqual(everything.count, Self.batchLimit)
        XCTAssertEqual(nothing.count, 1)
    }

    /// Full of important transitions there is nothing safe to drop, so the write
    /// fails rather than silently losing one — and a routine update arriving into
    /// the same full store is the one that gives way instead.
    func testAnOutboxFullOfImportantTransitionsRefusesAnotherAndDropsARoutineOne() async throws {
        let facade = makeBounded(capacities: Self.smallOutbox)
        try await Self.fill(facade, withOpenings: Self.smallOutbox.ruleTransitions)
        let routine = Self.transition(kind: .updated, incidentID: "late", message: "routine")
        let important = Self.transition(kind: .recovered, incidentID: "late")

        // Dropped, not refused: nothing is lost that the owner would miss.
        try await facade.commit(
            incident: Self.incident(id: "late", secondsFromNow: 0),
            transition: routine
        )
        do {
            try await facade.commit(
                incident: Self.incident(id: "late", secondsFromNow: 0),
                transition: important
            )
            XCTFail("Expected a full outbox to refuse an important transition")
        } catch {
            XCTAssertEqual(error as? RuleTransitionPersistenceError, .importantCapacityReached)
        }

        let held = try await Self.allHeld(facade)
        XCTAssertEqual(held.count, Self.smallOutbox.ruleTransitions)
        XCTAssertFalse(held.contains { $0.stableID == routine.stableID })
        XCTAssertFalse(held.contains { $0.stableID == important.stableID })
    }

    // MARK: - Telegram

    func testBoundedTelegramStateStartsEmptyAndKeepsWhatIsWrittenIntoIt() async throws {
        let facade = makeBounded()
        let item = Self.deliveryItem(stableID: "item-1")

        let initial = try await facade.loadTelegramState()
        try await facade.replaceTelegramDeliveryState(outbox: [item], deliveredUpdateIDs: [7])
        let withOutbox = try await facade.loadTelegramState()
        try await facade.commitTelegramNextOffset(42, deliveredUpdateIDs: [7, 8])
        let withOffset = try await facade.loadTelegramState()

        XCTAssertEqual(initial, TelegramPersistentState())
        XCTAssertEqual(withOutbox.outbox, [item])
        XCTAssertEqual(withOutbox.deliveredUpdateIDs, [7])
        XCTAssertEqual(withOutbox.nextOffset, 0)
        XCTAssertEqual(withOffset.nextOffset, 42)
        XCTAssertEqual(
            withOffset.outbox,
            [item],
            "committing an offset dropped the outbox it was not asked to touch"
        )
    }

    /// The queue writes back only against the generation it read. Storage being gone
    /// does not suspend that check: a write from before a promotion must not land on
    /// the state that replaced it.
    func testABoundedTelegramWriteStillHonoursTheGenerationItReadAt() async throws {
        let facade = makeBounded()
        let snapshot = try await facade.loadTelegramSnapshot()

        let matching = try await facade.replaceTelegramDeliveryState(
            outbox: [Self.deliveryItem(stableID: "item-1")],
            deliveredUpdateIDs: [],
            ifGenerationMatches: snapshot.generation
        )
        let stale = try await facade.replaceTelegramDeliveryState(
            outbox: [Self.deliveryItem(stableID: "item-2")],
            deliveredUpdateIDs: [],
            ifGenerationMatches: snapshot.generation &+ 1
        )
        let matchingOffset = try await facade.commitTelegramNextOffset(
            9,
            deliveredUpdateIDs: [],
            ifGenerationMatches: snapshot.generation
        )
        let staleOffset = try await facade.commitTelegramNextOffset(
            10,
            deliveredUpdateIDs: [],
            ifGenerationMatches: snapshot.generation &+ 1
        )

        XCTAssertTrue(matching)
        XCTAssertFalse(stale)
        XCTAssertTrue(matchingOffset)
        XCTAssertFalse(staleOffset)
        let state = try await facade.loadTelegramState()
        XCTAssertEqual(state.outbox.map(\.stableID), ["item-1"])
        XCTAssertEqual(state.nextOffset, 9)
    }

    /// The bounded store is not a place where anything goes. State the database
    /// would refuse is refused here too, so an outage cannot be the moment a
    /// malformed row gets in and reaches the database on promotion.
    func testBoundedTelegramWritesRefuseWhatTheDatabaseWouldHaveRefused() async throws {
        let facade = makeBounded()

        do {
            try await facade.commitTelegramNextOffset(-1, deliveredUpdateIDs: [])
            XCTFail("Expected a negative offset to be refused")
        } catch {
            XCTAssertEqual(error as? TelegramPersistenceError, .invalidState)
        }
        do {
            try await facade.replaceTelegramDeliveryState(
                outbox: [],
                deliveredUpdateIDs: [1, 1]
            )
            XCTFail("Expected duplicate update identifiers to be refused")
        } catch {
            XCTAssertEqual(error as? TelegramPersistenceError, .invalidState)
        }
        let state = try await facade.loadTelegramState()
        XCTAssertEqual(state, TelegramPersistentState())
    }

    func testABoundedSecurityEventIsAcceptedAndAMalformedOneIsNot() async throws {
        let facade = makeBounded()

        try await facade.recordTelegramSecurityEvent(TelegramSecurityEvent(
            id: "telegram.security.unauthorized.17",
            category: "telegram_unauthorized",
            occurredAt: Self.now
        ))

        do {
            try await facade.recordTelegramSecurityEvent(TelegramSecurityEvent(
                id: "telegram.security.unauthorized.not-a-number",
                category: "telegram_unauthorized",
                occurredAt: Self.now
            ))
            XCTFail("Expected a malformed security event to be refused")
        } catch {
            XCTAssertEqual(error as? TelegramPersistenceError, .invalidState)
        }
    }

    // MARK: - Stop audits

    /// A stop is the one operation that must not proceed on a promise it cannot
    /// keep. The record is kept so promotion can replay it, and the caller is told
    /// in the same breath that it is not durable — the coordinator turns that into
    /// a rejected stop rather than signalling anything.
    func testABoundedStopAuditIsKeptAndTheCallerIsToldItIsNotDurable() async throws {
        let facade = makeBounded()
        let intent = Self.stopAudit(state: .intent)

        do {
            try await facade.insertStopAuditIntent(intent)
            XCTFail("Expected a bounded stop audit to report that it is not durable")
        } catch {
            XCTAssertEqual(error as? StopAuditPersistenceError, .notDurable)
        }
        do {
            try await facade.finalizeStopAudit(Self.stopAudit(state: .completed))
            XCTFail("Expected a bounded stop audit to report that it is not durable")
        } catch {
            XCTAssertEqual(error as? StopAuditPersistenceError, .notDurable)
        }
    }

    func testAStopAuditInTheWrongStateIsRefusedBeforeStorageIsConsulted() async throws {
        let facade = makeBounded()

        do {
            try await facade.insertStopAuditIntent(Self.stopAudit(state: .completed))
            XCTFail("Expected a finalised record to be refused by the intent route")
        } catch {
            XCTAssertEqual(error as? StopAuditPersistenceError, .invalidRecord)
        }
        do {
            try await facade.finalizeStopAudit(Self.stopAudit(state: .intent))
            XCTFail("Expected an intent record to be refused by the finalise route")
        } catch {
            XCTAssertEqual(error as? StopAuditPersistenceError, .invalidRecord)
        }
    }

    // MARK: - The database going away under a call

    /// Every read has the same contract: an answer the caller can use, from whatever
    /// is left, rather than an error it has no way to act on. What it must not do is
    /// keep asking a store that is gone, so the facade drops to bounded storage in
    /// the same breath.
    func testEveryReadFallsBackToMemoryWhenStorageDisappearsUnderIt() async throws {
        for route in Self.readRoutes {
            let (facade, backend) = try await Self.makePersistent()
            await backend.fail(route.name, with: Self.storageIsGone)

            try await route.ask(facade)

            let kind = await facade.backendKind()
            XCTAssertEqual(kind, .boundedMemory, "\(route.label) kept a store that is gone")
            await facade.waitForCleanup()
        }
    }

    /// A rejected row is not a broken disk. Falling over on one would abandon a
    /// perfectly good database and answer every later question from twelve minutes
    /// of memory, so a failure that is not storage going away is passed through.
    func testAFailureThatIsNotStorageGoingIsPassedThroughAndTheStoreIsKept() async throws {
        for route in Self.readRoutes {
            let (facade, backend) = try await Self.makePersistent()
            await backend.fail(route.name, with: Self.rowWasRejected)

            do {
                try await route.ask(facade)
                XCTFail("\(route.label) swallowed a failure that was not an outage")
            } catch {
                XCTAssertEqual(
                    (error as? SQLiteConnectionError).map { "\($0)" },
                    "\(Self.rowWasRejected)",
                    route.label
                )
            }

            let kind = await facade.backendKind()
            XCTAssertEqual(kind, .persistent, "\(route.label) gave up a working store")
        }
    }

    /// A write caught by the outage is not lost: it lands in memory on the way past,
    /// which is what lets promotion replay it once a database is back.
    func testAWriteCaughtByTheOutageIsKeptInMemoryOnTheWayPast() async throws {
        let (facade, backend) = try await Self.makePersistent()
        await backend.fail(.insertHost, with: Self.storageIsGone)

        try await facade.insert(host: Self.hostSample(secondsFromNow: 0))

        let counts = await facade.sampleCounts()
        XCTAssertEqual(counts.host, 1)
        let kind = await facade.backendKind()
        XCTAssertEqual(kind, .boundedMemory)
        await facade.waitForCleanup()
    }

    /// A stop is the one write that must not report success it cannot back. The
    /// record is kept for replay and the caller is told in the same breath that it
    /// is not durable, which the coordinator turns into a refusal rather than a
    /// signal.
    func testAStopAuditCaughtByTheOutageIsKeptAndStillReportedAsNotDurable() async throws {
        for route in [
            RecordingPersistentBackend.Route.insertStopAuditIntent,
            .finalizeStopAudit,
        ] {
            let (facade, backend) = try await Self.makePersistent()
            await backend.fail(route, with: Self.storageIsGone)

            do {
                if route == .insertStopAuditIntent {
                    try await facade.insertStopAuditIntent(Self.stopAudit(state: .intent))
                } else {
                    try await facade.finalizeStopAudit(Self.stopAudit(state: .completed))
                }
                XCTFail("a stop audit written into memory was reported as durable")
            } catch {
                XCTAssertEqual(error as? StopAuditPersistenceError, .notDurable)
            }

            let kind = await facade.backendKind()
            XCTAssertEqual(kind, .boundedMemory)
            await facade.waitForCleanup()
        }
    }

    /// The outbox is the one write with its own failover block, because clearing the
    /// flag that guards reopening must not depend on the in-memory write succeeding:
    /// a refused mirror would otherwise leave the flag raised and forbid every later
    /// attempt to get back onto a database.
    func testATransitionCaughtByTheOutageIsHeldForTheNextDatabase() async throws {
        let (facade, backend) = try await Self.makePersistent()
        let transition = Self.transition(kind: .opened, incidentID: "cpu")
        await backend.fail(.commitTransition, with: Self.storageIsGone)

        try await facade.commit(
            incident: Self.incident(id: "cpu", secondsFromNow: 0),
            transition: transition
        )

        let held = try await facade.loadRuleTransitions()
        XCTAssertEqual(held.map(\.stableID), [transition.stableID])
        let kind = await facade.backendKind()
        XCTAssertEqual(kind, .boundedMemory)
        await facade.waitForCleanup()
        let allowed = await facade.retryAllowed(at: Self.now.addingTimeInterval(120))
        XCTAssertTrue(allowed, "the flag guarding a reopen stayed raised after the outage")
    }

    /// The same write without a generation to check — the shutdown flush uses it —
    /// is mirrored the same way. Only the answer differs: there is none to disbelieve.
    func testATelegramWriteWithNoGenerationToCheckIsMirroredJustTheSame() async throws {
        let (facade, backend) = try await Self.makePersistent()
        await backend.fail(.replaceTelegramDeliveryState, with: Self.storageIsGone)

        try await facade.replaceTelegramDeliveryState(
            outbox: [Self.deliveryItem(stableID: "item-1")],
            deliveredUpdateIDs: [5]
        )

        let state = try await facade.loadTelegramState()
        XCTAssertEqual(state.outbox.map(\.stableID), ["item-1"])
        XCTAssertEqual(state.deliveredUpdateIDs, [5])
        await facade.waitForCleanup()
    }

    /// The delivery queue writes back only against the generation it read at, and an
    /// outage moves that generation: the state it was about to write describes a
    /// database that is no longer under the facade. The write is mirrored so nothing
    /// is lost, and the queue is told it did not land.
    func testAnOutageMovesTheGenerationATelegramWriteWasAimedAt() async throws {
        let (facade, backend) = try await Self.makePersistent()
        let snapshot = try await facade.loadTelegramSnapshot()
        await backend.fail(.replaceTelegramDeliveryState, with: Self.storageIsGone)

        let landed = try await facade.replaceTelegramDeliveryState(
            outbox: [Self.deliveryItem(stableID: "item-1")],
            deliveredUpdateIDs: [],
            ifGenerationMatches: snapshot.generation
        )

        XCTAssertFalse(landed)
        let state = try await facade.loadTelegramState()
        XCTAssertEqual(
            state.outbox.map(\.stableID),
            ["item-1"],
            "the write was reported as lost and then actually lost"
        )
        let after = try await facade.loadTelegramSnapshot()
        XCTAssertNotEqual(after.generation, snapshot.generation)
        await facade.waitForCleanup()
    }

    func testAnOutageUnderAnOffsetCommitIsReportedTheSameWay() async throws {
        let (facade, backend) = try await Self.makePersistent()
        let snapshot = try await facade.loadTelegramSnapshot()
        await backend.fail(.commitTelegramNextOffset, with: Self.storageIsGone)

        let landed = try await facade.commitTelegramNextOffset(
            11,
            deliveredUpdateIDs: [3],
            ifGenerationMatches: snapshot.generation
        )

        XCTAssertFalse(landed)
        let state = try await facade.loadTelegramState()
        XCTAssertEqual(state.nextOffset, 11)
        XCTAssertEqual(state.deliveredUpdateIDs, [3])
        await facade.waitForCleanup()
    }

    func testASecurityEventCaughtByTheOutageIsKeptRatherThanRefused() async throws {
        let (facade, backend) = try await Self.makePersistent()
        await backend.fail(.recordTelegramSecurityEvent, with: Self.storageIsGone)

        try await facade.recordTelegramSecurityEvent(TelegramSecurityEvent(
            id: "telegram.security.unauthorized.4",
            category: "telegram_unauthorized",
            occurredAt: Self.now
        ))

        let kind = await facade.backendKind()
        XCTAssertEqual(kind, .boundedMemory)
        await facade.waitForCleanup()
    }

    /// A question arriving while a database is being promoted waits for it rather
    /// than being answered out of the memory that is at that moment being emptied
    /// into it. Answering early is how the same rows come back twice.
    func testAQuestionArrivingMidPromotionWaitsForTheDatabaseItIsPromoting() async throws {
        let facade = PersistenceMode(generation: 1, clock: { Self.now })
        let backend = RecordingPersistentBackend()
        let events = RecoveryTransitionEvents()
        try await facade.insert(host: Self.hostSample(secondsFromNow: 0))
        await backend.blockReplay(reportingTo: events)
        async let installed = facade.install(backend, generation: 1)
        // The replay has started, so the facade is holding the install and every
        // caller now takes the arm under test.
        let started = await events.next()
        XCTAssertEqual(started, .replayStarted)

        async let page = facade.query(
            from: Self.now.addingTimeInterval(-60),
            to: Self.now.addingTimeInterval(60)
        )
        await backend.releaseReplay()

        let answered = try await page
        let promoted = await installed
        XCTAssertTrue(promoted)
        XCTAssertEqual(
            answered.hostSamples.count,
            1,
            "the question was answered out of memory the promotion had already drained"
        )
        let kind = await facade.backendKind()
        XCTAssertEqual(kind, .persistent)
    }

    // MARK: - Fixtures

    /// Storage itself is gone: the facade may abandon the store on this one.
    private static let storageIsGone = SQLiteConnectionError.stepFailed(
        code: SQLITE_IOERR,
        message: "disk I/O error"
    )

    /// One row the database refused. The store behind it is fine.
    private static let rowWasRejected = SQLiteConnectionError.stepFailed(
        code: SQLITE_CONSTRAINT,
        message: "constraint failed"
    )

    private struct ReadRoute {
        let label: String
        let name: RecordingPersistentBackend.Route
        let ask: @Sendable (PersistenceMode) async throws -> Void
    }

    /// One entry per route that reads through the facade. Each carries its own copy
    /// of the failover block, so each needs its own turn rather than one standing in
    /// for the rest.
    private static let readRoutes: [ReadRoute] = [
        ReadRoute(label: "query", name: .query) {
            _ = try await $0.query(from: now.addingTimeInterval(-60), to: now)
        },
        ReadRoute(label: "host series", name: .hostSeries) {
            _ = try await $0.hostSeries(
                from: now.addingTimeInterval(-600),
                to: now,
                bucketSeconds: 200
            )
        },
        ReadRoute(label: "incidents", name: .incidents) {
            _ = try await $0.incidents(from: now.addingTimeInterval(-600), to: now, limit: 10)
        },
        ReadRoute(label: "rule transitions", name: .loadRuleTransitions) {
            _ = try await $0.loadRuleTransitions()
        },
        ReadRoute(label: "retention", name: .runRetention) {
            _ = try await $0.runRetention(now: now)
        },
        ReadRoute(label: "telegram state", name: .loadTelegramState) {
            _ = try await $0.loadTelegramState()
        },
    ]

    /// A facade standing on a database, which is where every failover case starts.
    private static func makePersistent() async throws -> (PersistenceMode, RecordingPersistentBackend) {
        let facade = PersistenceMode(generation: 1, clock: { now })
        let backend = RecordingPersistentBackend()
        let installed = await facade.install(backend, generation: 1)
        XCTAssertTrue(installed, "the case never got onto a database to lose")
        return (facade, backend)
    }


    private static func hostSample(
        secondsFromNow: Double,
        cpuPercent: Double = 0
    ) throws -> HostSample {
        try HostSample(
            capturedAt: now.addingTimeInterval(secondsFromNow),
            cpuPercent: MachineCPUShare(percent: cpuPercent),
            memoryUsedBytes: 1,
            memoryTotalBytes: 2
        )
    }

    private static func agentSample(secondsFromNow: Double) -> AgentSample {
        AgentSample(
            sessionID: "session-1",
            capturedAt: now.addingTimeInterval(secondsFromNow),
            cpuPercent: MachineCPUShare(percent: 1),
            memoryBytes: 1
        )
    }

    private static func incident(
        id: String,
        secondsFromNow: Double,
        message: String = "The machine was busy."
    ) -> Incident {
        Incident(
            id: id,
            ruleID: "host.cpu",
            severity: "warning",
            status: "open",
            message: message,
            openedAt: now.addingTimeInterval(secondsFromNow)
        )
    }

    private static func transition(
        kind: RuleTransitionKind,
        incidentID: String,
        message: String? = nil
    ) -> RuleTransition {
        RuleTransition(
            kind: kind,
            incidentID: incidentID,
            ruleID: "host.cpu",
            targetIdentity: "host",
            severity: .warning,
            message: message ?? kind.rawValue,
            occurredAt: now,
            openedAt: now,
            cooldown: 60
        )
    }

    private static func deliveryItem(stableID: String) -> TelegramDeliveryItem {
        TelegramDeliveryItem(
            stableID: stableID,
            kind: .message,
            incidentID: nil,
            chatID: 1,
            text: "A message."
        )
    }

    private static func stopAudit(state: StopAuditState) -> StopAuditRecord {
        StopAuditRecord(
            resultID: "stop.result.0123456789abcdef",
            operation: .graceful,
            channel: .local,
            identities: [ProcessIdentity(pid: 42, startTime: 1, uid: 501)],
            attemptedSignals: [],
            exclusions: [],
            state: state,
            startedAt: now,
            completedAt: state == .intent ? nil : now
        )
    }

    /// Everything the outbox is holding, drawn out one batch at a time: a single
    /// answer never carries more than the batch limit.
    private static func allHeld(_ facade: PersistenceMode) async throws -> [RuleTransition] {
        var held: [RuleTransition] = []
        // `stableID` hashes nine fields on every access, so it is read once per
        // transition and kept. Asking for it inside a membership test turned the
        // drain into a few hundred thousand digests.
        var seen: Set<String> = []
        while true {
            let batch = try await facade.loadRuleTransitions(limit: batchLimit)
            let fresh = batch.map { ($0, $0.stableID) }.filter { !seen.contains($0.1) }
            guard !fresh.isEmpty else { return held }
            for (transition, stableID) in fresh {
                seen.insert(stableID)
                held.append(transition)
                try await facade.acknowledgeRuleTransition(stableID: stableID)
            }
        }
    }

    private static func fill(_ facade: PersistenceMode, withUpdates count: Int) async throws {
        for index in 0..<count {
            try await facade.commit(
                incident: incident(id: "rule-\(index)", secondsFromNow: 0),
                transition: transition(kind: .updated, incidentID: "rule-\(index)")
            )
        }
    }

    private static func fill(_ facade: PersistenceMode, withOpenings count: Int) async throws {
        for index in 0..<count {
            try await facade.commit(
                incident: incident(id: "rule-\(index)", secondsFromNow: 0),
                transition: transition(kind: .opened, incidentID: "rule-\(index)")
            )
        }
    }
}
