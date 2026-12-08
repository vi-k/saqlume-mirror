import Foundation
import XCTest
@testable import SaqlumeCore

final class IncidentCoordinatorTests: XCTestCase {
    func testDurableCommitFailureRetainsPreparedEvaluationAndRetryStillOpensIncident() async throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let repository = AtomicTransitionRepository(failFirstCommit: true)
        let coordinator = IncidentCoordinator(
            rules: [RuleDoubles.instantMemoryPressure],
            repository: repository,
            clock: { base }
        )
        let input = try hostInput(at: base, pressure: .warning)

        do {
            _ = try await coordinator.evaluate(input: input)
            XCTFail("Expected the atomic durable commit to apply backpressure")
        } catch {
            XCTAssertEqual(error as? AtomicTransitionRepository.Failure, .injected)
        }
        let beforeRetry = await repository.transitions()
        XCTAssertTrue(beforeRetry.isEmpty)

        try await coordinator.flushPendingPersistence()

        let persisted = await repository.transitions()
        XCTAssertEqual(persisted.map(\.kind), [.opened])
        let repeated = try await coordinator.evaluate(input: input)
        XCTAssertTrue(repeated.transitions.isEmpty, "The retained evaluation must commit exactly once")
    }

    /// Found on the live machine, not by a case: `yes` held a core for fifteen
    /// minutes, the notification arrived in Russian, and the row written for it had
    /// `reason` NULL. Schema 6 exists so the panel can phrase an incident itself,
    /// and an incident stored without its reason cannot be phrased at all.
    ///
    /// The repository case that came with the schema built the incident by hand and
    /// so proved only that the column round-trips. What no case watched was the one
    /// place that turns a transition into the incident that is stored.
    func testAPersistedIncidentCarriesTheReasonItsTransitionHad() async throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let repository = RecordingIncidentRepository()
        let coordinator = IncidentCoordinator(
            rules: [RuleDoubles.instantMemoryPressure],
            repository: repository,
            clock: { base }
        )

        let result = try await coordinator.evaluate(input: try hostInput(at: base, pressure: .warning))
        try await coordinator.flushPendingPersistence()
        let persisted = await repository.persistedIncidents()

        XCTAssertEqual(result.transitions.first?.reason?.code, .memoryPressure)
        XCTAssertEqual(persisted.first?.reason?.code, .memoryPressure)
        XCTAssertEqual(persisted.first?.openedReason?.code, .memoryPressure)
    }

    func testPersistsExactlyOneIncidentPerTransitionWithStableIdentity() async throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let clock = MutableDateClock(base)
        let repository = RecordingIncidentRepository()
        let coordinator = IncidentCoordinator(
            rules: [RuleDoubles.withoutHold(DefaultRules.identicalDescendants)],
            repository: repository,
            clock: clock.now
        )

        let opened = try await coordinator.evaluate(input: try agentInput(at: base, count: 21))
        clock.set(base.addingTimeInterval(1))
        let updated = try await coordinator.evaluate(
            input: try agentInput(at: base.addingTimeInterval(1), count: 22)
        )
        try await coordinator.flushPendingPersistence()
        let persisted = await repository.persistedIncidents()

        XCTAssertEqual(opened.transitions.map(\.kind), [.opened])
        XCTAssertEqual(updated.transitions.map(\.kind), [.updated])
        XCTAssertEqual(persisted.count, opened.transitions.count + updated.transitions.count)
        XCTAssertEqual(persisted.map(\.id), [
            opened.transitions[0].incidentID,
            opened.transitions[0].incidentID,
        ])
        XCTAssertEqual(persisted.map(\.openedAt), [base, base])
        XCTAssertEqual(persisted.map(\.status), ["active", "active"])
    }

    func testDurationIsMeasuredFromCaptureNotFromWhenTheQueueWasDrained() async throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let clock = MutableDateClock(base)
        let coordinator = IncidentCoordinator(
            rules: [DefaultRules.sustainedHostCPU],
            repository: RecordingIncidentRepository(),
            clock: clock.now,
            monotonicClock: { 1_000 }
        )

        // Both inputs are drained in the same instant, as happens after a backlog.
        // Their captured readings are five minutes apart, and that is what the rule
        // must measure.
        _ = try await coordinator.evaluate(input: try hostInput(
            at: base,
            pressure: .normal,
            cpu: 92,
            monotonicTime: 1_000
        ))
        let sustained = try await coordinator.evaluate(input: try hostInput(
            at: base.addingTimeInterval(301),
            pressure: .normal,
            cpu: 93,
            monotonicTime: 1_301
        ))
        try await coordinator.flushPendingPersistence()

        XCTAssertEqual(sustained.transitions.map(\.kind), [.opened])
    }

    /// The owner sets how often a held condition repeats itself, and the rule's own
    /// declared cooldown stops being the authority. Said against a chosen interval
    /// shorter than the declared 900 as well as longer, so a case that read the
    /// rule instead of the setting cannot pass by coincidence.
    func testARepeatWaitsTheIntervalTheOwnerChose() async throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let clock = MutableDateClock(base)
        let coordinator = IncidentCoordinator(
            rules: [RuleDoubles.withoutHold(DefaultRules.identicalDescendants)],
            repository: RecordingIncidentRepository(),
            clock: clock.now
        )
        let chosen: TimeInterval = 300

        let opened = try await coordinator.evaluate(input: try agentInput(at: base, count: 21))
        let openedNotified = await notifiedKinds(coordinator, opened.transitions, repeatEvery: chosen)
        clock.set(base.addingTimeInterval(chosen - 1))
        let tooSoon = try await coordinator.evaluate(
            input: try agentInput(at: base.addingTimeInterval(chosen - 1), count: 22)
        )
        let tooSoonNotified = await notifiedKinds(coordinator, tooSoon.transitions, repeatEvery: chosen)
        clock.set(base.addingTimeInterval(chosen))
        let due = try await coordinator.evaluate(
            input: try agentInput(at: base.addingTimeInterval(chosen), count: 23)
        )
        let dueNotified = await notifiedKinds(coordinator, due.transitions, repeatEvery: chosen)
        try await coordinator.flushPendingPersistence()

        XCTAssertEqual(openedNotified, [.opened])
        XCTAssertEqual(tooSoon.transitions.map(\.kind), [.updated])
        XCTAssertTrue(tooSoonNotified.isEmpty, "a repeat came earlier than the owner asked for")
        XCTAssertEqual(dueNotified, [.updated], "the repeat never came at the chosen interval")
    }

    /// A repeat that would say word for word what he was last told is not sent,
    /// however long the interval has been.
    ///
    /// From his own night of 2026-09-08: the lid hold ended at 03:22 and the same
    /// sentence — «Отпустил крышку: время под закрытой крышкой вышло. Mac уснёт» —
    /// arrived five more times, at 03:39, 03:56, 04:13, 04:45 and 07:08. Nothing
    /// had changed and nothing could: the hold does not come back while the lid is
    /// down, so the bot was announcing every quarter of an hour a fact it knew
    /// could not be different until he came back.
    func testARepeatThatSaysNothingNewIsNotSent() async throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let clock = MutableDateClock(base)
        let coordinator = IncidentCoordinator(
            rules: [RuleDoubles.withoutHold(DefaultRules.identicalDescendants)],
            repository: RecordingIncidentRepository(),
            clock: clock.now
        )
        let interval: TimeInterval = 300

        let opened = try await coordinator.evaluate(input: try agentInput(at: base, count: 21))
        let openedNotified = await notifiedKinds(coordinator, opened.transitions, repeatEvery: interval)

        // The interval has passed and the reading has not moved: the sentence
        // comes out the same, and the same sentence twice is not news.
        clock.set(base.addingTimeInterval(interval))
        let unchanged = try await coordinator.evaluate(
            input: try agentInput(at: base.addingTimeInterval(interval), count: 21)
        )
        let unchangedNotified = await notifiedKinds(
            coordinator, unchanged.transitions, repeatEvery: interval
        )

        // It moved: there is something to say, and it is said at once rather than
        // after another interval — the clock has not been touched by the silence.
        clock.set(base.addingTimeInterval(interval + 1))
        let moved = try await coordinator.evaluate(
            input: try agentInput(at: base.addingTimeInterval(interval + 1), count: 25)
        )
        let movedNotified = await notifiedKinds(coordinator, moved.transitions, repeatEvery: interval)
        try await coordinator.flushPendingPersistence()

        XCTAssertEqual(openedNotified, [.opened])
        XCTAssertEqual(unchanged.transitions.map(\.kind), [.updated], "the engine still records it")
        XCTAssertTrue(unchangedNotified.isEmpty, "he was told the same words twice")
        XCTAssertEqual(movedNotified, [.updated], "a reading that moved had something to say")
    }

    /// Zero means the owner does not want repeats at all. It silences repeats and
    /// nothing else: an incident opening, escalating or ending is an event rather
    /// than a repetition, and swallowing one would be lying by silence.
    func testZeroSilencesRepeatsAndNothingElse() async throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let clock = MutableDateClock(base)
        let coordinator = IncidentCoordinator(
            rules: [RuleDoubles.withoutHold(DefaultRules.identicalDescendants)],
            repository: RecordingIncidentRepository(),
            clock: clock.now
        )

        let opened = try await coordinator.evaluate(input: try agentInput(at: base, count: 21))
        let openedNotified = await notifiedKinds(coordinator, opened.transitions, repeatEvery: 0)
        clock.set(base.addingTimeInterval(100_000))
        let later = try await coordinator.evaluate(
            input: try agentInput(at: base.addingTimeInterval(100_000), count: 22)
        )
        let laterNotified = await notifiedKinds(coordinator, later.transitions, repeatEvery: 0)
        clock.set(base.addingTimeInterval(200_000))
        let recovered = try await coordinator.evaluate(
            input: try agentInput(at: base.addingTimeInterval(200_000), count: 0)
        )
        let recoveredNotified = await notifiedKinds(coordinator, recovered.transitions, repeatEvery: 0)
        try await coordinator.flushPendingPersistence()

        XCTAssertEqual(openedNotified, [.opened], "opening is an event, not a repeat")
        XCTAssertEqual(later.transitions.map(\.kind), [.updated])
        XCTAssertTrue(laterNotified.isEmpty, "a repeat came although the owner asked for none")
        XCTAssertEqual(recoveredNotified, [.recovered], "the all-clear is an event, not a repeat")
    }

    func testCooldownSuppressesOnlyRepeatedNotificationCandidate() async throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let clock = MutableDateClock(base)
        let repository = RecordingIncidentRepository()
        let coordinator = IncidentCoordinator(
            rules: [RuleDoubles.withoutHold(DefaultRules.identicalDescendants)],
            repository: repository,
            clock: clock.now
        )

        let opened = try await coordinator.evaluate(input: try agentInput(at: base, count: 21))
        let openedNotified = await notifiedKinds(coordinator, opened.transitions)
        clock.set(base.addingTimeInterval(1))
        let suppressed = try await coordinator.evaluate(
            input: try agentInput(at: base.addingTimeInterval(1), count: 22)
        )
        let suppressedNotified = await notifiedKinds(coordinator, suppressed.transitions)
        clock.set(base.addingTimeInterval(900))
        let afterCooldown = try await coordinator.evaluate(
            input: try agentInput(at: base.addingTimeInterval(900), count: 23)
        )
        let afterCooldownNotified = await notifiedKinds(coordinator, afterCooldown.transitions)
        try await coordinator.flushPendingPersistence()

        XCTAssertEqual(openedNotified, [.opened])
        XCTAssertEqual(suppressed.transitions.map(\.kind), [.updated])
        XCTAssertTrue(suppressedNotified.isEmpty)
        XCTAssertEqual(afterCooldownNotified, [.updated])
        let persistedCount = await repository.persistedCount()
        XCTAssertEqual(persistedCount, 3)
    }

    func testEscalationAndRecoveryBypassCooldown() async throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let clock = MutableDateClock(base)
        let repository = RecordingIncidentRepository()
        let coordinator = IncidentCoordinator(
            rules: [RuleDoubles.instantMemoryPressure],
            repository: repository,
            clock: clock.now
        )

        let opened = try await coordinator.evaluate(
            input: try hostInput(at: base, pressure: .warning)
        )
        let openedNotified = await notifiedKinds(coordinator, opened.transitions)
        clock.set(base.addingTimeInterval(1))
        let escalated = try await coordinator.evaluate(
            input: try hostInput(at: base.addingTimeInterval(1), pressure: .critical)
        )
        let escalatedNotified = await notifiedKinds(coordinator, escalated.transitions)
        clock.set(base.addingTimeInterval(2))
        let unknown = try await coordinator.evaluate(
            input: try hostInput(at: base.addingTimeInterval(2), pressure: .unknown)
        )
        let unknownNotified = await notifiedKinds(coordinator, unknown.transitions)
        clock.set(base.addingTimeInterval(3))
        let recovered = try await coordinator.evaluate(
            input: try hostInput(at: base.addingTimeInterval(3), pressure: .normal)
        )
        let recoveredNotified = await notifiedKinds(coordinator, recovered.transitions)
        try await coordinator.flushPendingPersistence()

        XCTAssertEqual(openedNotified, [.opened])
        XCTAssertEqual(escalatedNotified, [.escalated])
        XCTAssertTrue(unknown.transitions.isEmpty)
        XCTAssertTrue(unknownNotified.isEmpty)
        XCTAssertEqual(recoveredNotified, [.recovered])
        let persisted = await repository.persistedIncidents()
        XCTAssertEqual(persisted.count, 3)
        XCTAssertEqual(persisted.last?.status, "recovered")
        XCTAssertEqual(persisted.last?.severity, "critical")
    }

    func testRecoveryIsNotPublishedOrPersistedBeforeOpen() async throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let repository = RecordingIncidentRepository()
        let coordinator = IncidentCoordinator(
            rules: [RuleDoubles.instantMemoryPressure],
            repository: repository,
            clock: { base }
        )

        let result = try await coordinator.evaluate(
            input: try hostInput(at: base, pressure: .normal)
        )

        let notified = await notifiedKinds(coordinator, result.transitions)
        XCTAssertTrue(result.transitions.isEmpty)
        XCTAssertTrue(notified.isEmpty)
        let persistedCount = await repository.persistedCount()
        XCTAssertEqual(persistedCount, 0)
    }

    func testAFailedCommitIsReportedAndTheRetryStillOpensAndEscalates() async throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let clock = MutableDateClock(base)
        let repository = ScriptedIncidentRepository(failingAttempts: [1, 2])
        let coordinator = IncidentCoordinator(
            rules: [RuleDoubles.instantMemoryPressure],
            repository: repository,
            clock: clock.now
        )

        // A durable transition is published only once it is written, so a refused
        // write is reported rather than swallowed; the caller retries.
        var firstFailed = false
        do {
            _ = try await coordinator.evaluate(
                input: try hostInput(at: base, pressure: .warning)
            )
        } catch {
            firstFailed = true
        }
        var secondFailed = false
        do {
            _ = try await coordinator.evaluate(
                input: try hostInput(at: base, pressure: .warning)
            )
        } catch {
            secondFailed = true
        }
        // The third attempt carries the retry of the refused one, so the opening is
        // written here rather than returned; the caller in production reads the
        // durable outbox, not this value.
        _ = try await coordinator.evaluate(
            input: try hostInput(at: base, pressure: .warning)
        )
        clock.set(base.addingTimeInterval(1))
        let escalated = try await coordinator.evaluate(
            input: try hostInput(at: base.addingTimeInterval(1), pressure: .critical)
        )
        try await coordinator.flushPendingPersistence()
        let persisted = await repository.persistedIncidents()

        XCTAssertTrue(firstFailed)
        XCTAssertTrue(secondFailed)
        XCTAssertEqual(escalated.transitions.map(\.kind), [.escalated])
        XCTAssertEqual(persisted.map(\.severity), ["warning", "critical"])
        XCTAssertEqual(Set(persisted.map(\.id)).count, 1)
    }

    func testBatchRetryResumesAtTheRefusedTransitionAndKeepsLifecycleOrder() async throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let clock = MutableDateClock(base)
        let repository = ScriptedIncidentRepository(failingAttempts: [2])
        let coordinator = IncidentCoordinator(
            rules: [RuleDoubles.instantMemoryPressure, RuleDoubles.instantThermalPressure],
            repository: repository,
            clock: clock.now
        )

        // Two openings in one evaluation; the second write is refused, so the whole
        // evaluation is reported failed and stays pending at that transition.
        var openingFailed = false
        do {
            _ = try await coordinator.evaluate(input: try hostInput(
                at: base,
                pressure: .warning,
                thermalState: .serious
            ))
        } catch {
            openingFailed = true
        }

        clock.set(base.addingTimeInterval(1))
        let recovered = try await coordinator.evaluate(input: try hostInput(
            at: base.addingTimeInterval(1),
            pressure: .normal,
            thermalState: .nominal
        ))
        try await coordinator.flushPendingPersistence()
        let persisted = await repository.persistedIncidents()
        let attemptedRuleIDs = await repository.attemptedRuleIDs()

        XCTAssertTrue(openingFailed)
        XCTAssertEqual(recovered.transitions.map(\.kind), [.recovered, .recovered])
        // The retry resumes at the refused transition rather than replaying the one
        // that already landed.
        XCTAssertEqual(attemptedRuleIDs, [
            "memory_pressure",
            "thermal_pressure",
            "thermal_pressure",
            "memory_pressure",
            "thermal_pressure",
        ])
        XCTAssertEqual(persisted.map(\.status), [
            "active",
            "active",
            "recovered",
            "recovered",
        ])
    }

    func testASecondEvaluationWaitsForTheCommitOfTheFirst() async throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let clock = MutableDateClock(base.addingTimeInterval(901))
        let repository = BlockingIncidentRepository()
        let coordinator = IncidentCoordinator(
            rules: [RuleDoubles.withoutHold(DefaultRules.identicalDescendants)],
            repository: repository,
            clock: clock.now,
            monotonicClock: { 901 }
        )
        let firstInput = try agentInput(at: base, count: 21)
        let secondInput = try agentInput(at: base.addingTimeInterval(1), count: 22)
        let firstReturned = AsyncTestLatch()
        let secondReturned = AsyncTestLatch()

        let first = Task {
            let result = try await coordinator.evaluate(input: firstInput)
            await firstReturned.signal()
            return result
        }
        await repository.waitUntilFirstAttemptIsBlocked()
        let second = Task {
            let result = try await coordinator.evaluate(input: secondInput)
            await secondReturned.signal()
            return result
        }
        // The durable contract publishes nothing before it is written, and a second
        // evaluation may not build on a pending one — that used to kill the process.
        let firstReturnedBeforeRelease = await firstReturned.waitForSignal()
        let secondReturnedBeforeRelease = await secondReturned.waitForSignal()

        await repository.releaseFirstAttempt()
        let firstResult = try await first.value
        let secondResult = try await second.value
        let persisted = await repository.persistedIncidents()

        XCTAssertFalse(firstReturnedBeforeRelease)
        XCTAssertFalse(secondReturnedBeforeRelease)
        XCTAssertEqual(firstResult.transitions.map(\.kind), [.opened])
        XCTAssertEqual(secondResult.transitions.map(\.kind), [.updated])
        XCTAssertEqual(persisted.map(\.message), [
            "Agent tree has 21 identical descendants",
            "Agent tree has 22 identical descendants",
        ])
    }

    func testDelayedOlderHostSampleCannotReopenAfterNewerRecovery() async throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let clock = MutableDateClock(base.addingTimeInterval(10))
        let coordinator = IncidentCoordinator(
            rules: [RuleDoubles.instantMemoryPressure],
            repository: RecordingIncidentRepository(),
            clock: clock.now
        )

        let opened = try await coordinator.evaluate(
            input: try hostInput(at: base.addingTimeInterval(10), pressure: .warning)
        )
        XCTAssertEqual(opened.transitions.map(\.kind), [.opened])
        clock.set(base.addingTimeInterval(20))
        let recovered = try await coordinator.evaluate(
            input: try hostInput(at: base.addingTimeInterval(20), pressure: .normal)
        )
        XCTAssertEqual(recovered.transitions.map(\.kind), [.recovered])
        clock.set(base.addingTimeInterval(21))

        let delayed = try await coordinator.evaluate(
            input: try hostInput(at: base.addingTimeInterval(15), pressure: .warning)
        )

        let delayedNotified = await notifiedKinds(coordinator, delayed.transitions)
        XCTAssertTrue(delayed.transitions.isEmpty)
        XCTAssertTrue(delayedNotified.isEmpty)
    }

    func testBackwardWallClockDoesNotSuppressNewerCriticalEvidence() async throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let clock = MutableDateClock(base.addingTimeInterval(10))
        let coordinator = IncidentCoordinator(
            rules: [RuleDoubles.instantMemoryPressure],
            repository: RecordingIncidentRepository(),
            clock: clock.now
        )

        let opened = try await coordinator.evaluate(
            input: try hostInput(at: base.addingTimeInterval(10), pressure: .warning)
        )
        XCTAssertEqual(opened.transitions.map(\.kind), [.opened])
        clock.set(base.addingTimeInterval(5))

        let escalated = try await coordinator.evaluate(
            input: try hostInput(at: base.addingTimeInterval(20), pressure: .critical)
        )

        let escalatedNotified = await notifiedKinds(coordinator, escalated.transitions)
        XCTAssertEqual(escalated.transitions.map(\.kind), [.escalated])
        XCTAssertEqual(escalated.transitions.first?.occurredAt, base.addingTimeInterval(20))
        XCTAssertEqual(escalatedNotified, [.escalated])
    }

    func testSustainedDurationUsesMonotonicTimeAcrossBackwardWallClockJump() async throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let clock = MutableDateClock(base.addingTimeInterval(100))
        let monotonicClock = MutableMonotonicClock(0)
        let coordinator = IncidentCoordinator(
            rules: [DefaultRules.sustainedHostCPU],
            repository: RecordingIncidentRepository(),
            clock: clock.now,
            monotonicClock: monotonicClock.now
        )

        let pending = try await coordinator.evaluate(
            input: try hostInput(at: base, pressure: .normal, cpu: 86)
        )
        XCTAssertTrue(pending.transitions.isEmpty)

        clock.set(base.addingTimeInterval(-100))
        monotonicClock.set(300)
        let opened = try await coordinator.evaluate(
            input: try hostInput(
                at: base.addingTimeInterval(300),
                pressure: .normal,
                cpu: 87
            )
        )

        XCTAssertEqual(opened.transitions.map(\.kind), [.opened])
        XCTAssertEqual(opened.transitions.first?.occurredAt, base.addingTimeInterval(300))
    }

    func testMixedHostAndAgentEvidenceUsesIndependentSourceTimestamps() async throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let coordinator = IncidentCoordinator(
            rules: [RuleDoubles.instantMemoryPressure, RuleDoubles.withoutHold(DefaultRules.identicalDescendants)],
            repository: RecordingIncidentRepository(),
            clock: { base.addingTimeInterval(1_000) },
            monotonicClock: { 1_000 }
        )

        let opened = try await coordinator.evaluate(input: try mixedInput(
            hostDate: base.addingTimeInterval(10),
            pressure: .warning,
            agents: [agent("agent-a", count: 21, observedAt: base.addingTimeInterval(10))]
        ))
        XCTAssertEqual(opened.transitions.map(\.kind), [.opened, .opened])

        let recovered = try await coordinator.evaluate(input: try mixedInput(
            hostDate: base.addingTimeInterval(20),
            pressure: .normal,
            agents: [agent("agent-a", count: 0, observedAt: base.addingTimeInterval(20))]
        ))
        XCTAssertEqual(recovered.transitions.map(\.kind), [.recovered, .recovered])

        let mixed = try await coordinator.evaluate(input: try mixedInput(
            hostDate: base.addingTimeInterval(15),
            pressure: .warning,
            agents: [
                agent("agent-a", count: 21, observedAt: base.addingTimeInterval(15)),
                agent("agent-b", count: 21, observedAt: base.addingTimeInterval(21)),
            ]
        ))

        XCTAssertEqual(mixed.transitions.map(\.kind), [.opened])
        XCTAssertEqual(mixed.transitions.map(\.ruleID), ["identical_descendants"])
        XCTAssertEqual(mixed.transitions.map(\.targetIdentity), ["agent-b"])
        XCTAssertEqual(mixed.transitions.first?.occurredAt, base.addingTimeInterval(21))
    }

    func testEqualAgentTimestampUsesFirstAndMissingTimestampFallsBackToHost() async throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let coordinator = IncidentCoordinator(
            rules: [RuleDoubles.withoutHold(DefaultRules.identicalDescendants)],
            repository: RecordingIncidentRepository(),
            clock: { base.addingTimeInterval(1_000) },
            monotonicClock: { 1_000 }
        )

        let opened = try await coordinator.evaluate(input: try mixedInput(
            hostDate: base.addingTimeInterval(10),
            pressure: .normal,
            agents: [agent("agent-a", count: 21, observedAt: base.addingTimeInterval(20))]
        ))
        XCTAssertEqual(opened.transitions.map(\.kind), [.opened])
        XCTAssertEqual(opened.transitions.first?.occurredAt, base.addingTimeInterval(20))

        let equal = try await coordinator.evaluate(input: try mixedInput(
            hostDate: base.addingTimeInterval(30),
            pressure: .normal,
            agents: [agent("agent-a", count: 0, observedAt: base.addingTimeInterval(20))]
        ))
        XCTAssertTrue(equal.transitions.isEmpty)

        let olderFallback = try await coordinator.evaluate(input: try mixedInput(
            hostDate: base.addingTimeInterval(15),
            pressure: .normal,
            agents: [agent("agent-a", count: 0, observedAt: nil)]
        ))
        XCTAssertTrue(olderFallback.transitions.isEmpty)

        let recovered = try await coordinator.evaluate(input: try mixedInput(
            hostDate: base.addingTimeInterval(21),
            pressure: .normal,
            agents: [agent("agent-a", count: 0, observedAt: nil)]
        ))
        XCTAssertEqual(recovered.transitions.map(\.kind), [.recovered])
        XCTAssertEqual(recovered.transitions.first?.occurredAt, base.addingTimeInterval(21))
    }

    /// Mirrors what the daemon does when it delivers a transition: ask whether the
    /// notification is still due, and record it only after a successful delivery.
    private func notifiedKinds(
        _ coordinator: IncidentCoordinator,
        _ transitions: [RuleTransition],
        repeatEvery interval: TimeInterval = 900
    ) async -> [RuleTransitionKind] {
        var kinds: [RuleTransitionKind] = []
        for transition in transitions
        where await coordinator.shouldNotify(transition: transition, repeatEvery: interval) {
            kinds.append(transition.kind)
            await coordinator.recordNotification(for: transition)
        }
        return kinds
    }

    private func hostInput(
        at date: Date,
        pressure: MemoryPressureLevel,
        thermalState: ThermalLevel = .nominal,
        cpu: Double = 0,
        monotonicTime: TimeInterval? = nil
    ) throws -> RuleInput {
        RuleInput(
            host: try HostSample(
                capturedAt: date,
                cpuPercent: MachineCPUShare(percent: cpu),
                memoryUsedBytes: 0,
                memoryTotalBytes: 1,
                memoryPressure: pressure,
                thermalState: thermalState,
                diskFreeBytes: 20 * 1_073_741_824,
                diskFreePercent: 20
            ),
            swapGrowthBytesInLastFiveMinutes: nil,
            newProcessCountInLastTwoMinutes: nil,
            agents: [],
            monotonicTime: monotonicTime
        )
    }

    private func agentInput(at date: Date, count: Int) throws -> RuleInput {
        RuleInput(
            host: try HostSample(
                capturedAt: date,
                cpuPercent: MachineCPUShare(percent: 0),
                memoryUsedBytes: 0,
                memoryTotalBytes: 1,
                memoryPressure: .normal,
                diskFreeBytes: 20 * 1_073_741_824,
                diskFreePercent: 20
            ),
            swapGrowthBytesInLastFiveMinutes: nil,
            newProcessCountInLastTwoMinutes: nil,
            agents: [AgentRuleInput(
                targetIdentity: "agent-a",
                cpuCores: CoreEquivalents(cores: 0),
                identicalDescendantCount: count
            )]
        )
    }

    private func mixedInput(
        hostDate: Date,
        pressure: MemoryPressureLevel,
        agents: [AgentRuleInput]
    ) throws -> RuleInput {
        RuleInput(
            host: try HostSample(
                capturedAt: hostDate,
                cpuPercent: MachineCPUShare(percent: 0),
                memoryUsedBytes: 0,
                memoryTotalBytes: 1,
                memoryPressure: pressure,
                diskFreeBytes: 20 * 1_073_741_824,
                diskFreePercent: 20
            ),
            swapGrowthBytesInLastFiveMinutes: nil,
            newProcessCountInLastTwoMinutes: nil,
            agents: agents
        )
    }

    private func agent(
        _ identity: String,
        count: Int,
        observedAt: Date?
    ) -> AgentRuleInput {
        AgentRuleInput(
            targetIdentity: identity,
            cpuCores: CoreEquivalents(cores: 0),
            identicalDescendantCount: count,
            observedAt: observedAt
        )
    }
}

private actor ScriptedIncidentRepository: IncidentTransitionPersisting {
    enum PlannedFailure: Error {
        case requested
    }

    func commit(incident: Incident, transition: RuleTransition) async throws {
        try await upsert(incident: incident)
    }

    private let failingAttempts: Set<Int>
    private var attemptCount = 0
    private var attempts: [Incident] = []
    private var incidents: [Incident] = []
    private var storedByID: [String: Incident] = [:]
    private var attemptWaiters: [(Int, CheckedContinuation<Void, Never>)] = []
    private var persistenceWaiters: [(Int, CheckedContinuation<Void, Never>)] = []

    init(failingAttempts: Set<Int>) {
        self.failingAttempts = failingAttempts
    }

    func upsert(incident: Incident) async throws {
        attemptCount += 1
        attempts.append(incident)
        // Model an idempotent upsert that can side-effect before reporting failure.
        storedByID[incident.id] = incident
        resumeSatisfiedWaiters(&attemptWaiters, count: attempts.count)
        if failingAttempts.contains(attemptCount) {
            throw PlannedFailure.requested
        }
        incidents.append(incident)
        resumeSatisfiedWaiters(&persistenceWaiters, count: incidents.count)
    }

    func persistedIncidents() -> [Incident] {
        incidents
    }

    func storedIncidents() -> [Incident] {
        storedByID.values.sorted { $0.id < $1.id }
    }

    func attemptedRuleIDs() -> [String] {
        attempts.map(\.ruleID)
    }

    func attemptedSeverities() -> [String] {
        attempts.map(\.severity)
    }

    func waitUntilAttemptCount(_ count: Int) async {
        guard attempts.count < count else {
            return
        }
        await withCheckedContinuation { continuation in
            attemptWaiters.append((count, continuation))
        }
    }

    func waitUntilPersistedCount(_ count: Int) async {
        guard incidents.count < count else {
            return
        }
        await withCheckedContinuation { continuation in
            persistenceWaiters.append((count, continuation))
        }
    }

    private func resumeSatisfiedWaiters(
        _ waiters: inout [(Int, CheckedContinuation<Void, Never>)],
        count: Int
    ) {
        let satisfied = waiters.filter { $0.0 <= count }
        waiters.removeAll { $0.0 <= count }
        for (_, waiter) in satisfied {
            waiter.resume()
        }
    }
}

private actor BlockingIncidentRepository: IncidentTransitionPersisting {
    func commit(incident: Incident, transition: RuleTransition) async throws {
        try await upsert(incident: incident)
    }

    private var attempts: [Incident] = []
    private var incidents: [Incident] = []
    private var firstAttemptWaiters: [CheckedContinuation<Void, Never>] = []
    private var firstAttemptRelease: CheckedContinuation<Void, Never>?
    private var persistenceWaiters: [(Int, CheckedContinuation<Void, Never>)] = []

    func upsert(incident: Incident) async throws {
        attempts.append(incident)
        if attempts.count == 1 {
            let waiters = firstAttemptWaiters
            firstAttemptWaiters.removeAll()
            for waiter in waiters {
                waiter.resume()
            }
            await withCheckedContinuation { continuation in
                firstAttemptRelease = continuation
            }
        }
        incidents.append(incident)
        let satisfied = persistenceWaiters.filter { $0.0 <= incidents.count }
        persistenceWaiters.removeAll { $0.0 <= incidents.count }
        for (_, waiter) in satisfied {
            waiter.resume()
        }
    }

    func waitUntilFirstAttemptIsBlocked() async {
        if !attempts.isEmpty {
            return
        }
        await withCheckedContinuation { continuation in
            firstAttemptWaiters.append(continuation)
        }
    }

    func releaseFirstAttempt() {
        firstAttemptRelease?.resume()
        firstAttemptRelease = nil
    }

    func attemptedIncidents() -> [Incident] {
        attempts
    }

    func persistedIncidents() -> [Incident] {
        incidents
    }

    func waitUntilPersistedCount(_ count: Int) async {
        guard incidents.count < count else {
            return
        }
        await withCheckedContinuation { continuation in
            persistenceWaiters.append((count, continuation))
        }
    }
}

private actor AsyncTestLatch {
    private var isSignaled = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func signal() {
        isSignaled = true
        let waiting = waiters
        waiters.removeAll()
        for waiter in waiting {
            waiter.resume()
        }
    }

    func wait() async {
        if isSignaled {
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func waitForSignal(maximumYields: Int = 10_000) async -> Bool {
        for _ in 0..<maximumYields where !isSignaled {
            await Task.yield()
        }
        return isSignaled
    }
}

private actor RecordingIncidentRepository: IncidentTransitionPersisting {
    func commit(incident: Incident, transition: RuleTransition) async throws {
        try await upsert(incident: incident)
    }

    private var incidents: [Incident] = []
    private var persistenceWaiters: [(Int, CheckedContinuation<Void, Never>)] = []

    func upsert(incident: Incident) async throws {
        incidents.append(incident)
        let satisfied = persistenceWaiters.filter { $0.0 <= incidents.count }
        persistenceWaiters.removeAll { $0.0 <= incidents.count }
        for (_, waiter) in satisfied {
            waiter.resume()
        }
    }

    func persistedIncidents() -> [Incident] {
        incidents
    }

    func persistedCount() -> Int {
        incidents.count
    }

    func waitUntilPersistedCount(_ count: Int) async {
        guard incidents.count < count else {
            return
        }
        await withCheckedContinuation { continuation in
            persistenceWaiters.append((count, continuation))
        }
    }
}

private actor AtomicTransitionRepository: IncidentTransitionPersisting {
    enum Failure: Error, Equatable { case injected }

    private var shouldFail: Bool
    private var stored: [RuleTransition] = []

    init(failFirstCommit: Bool) {
        shouldFail = failFirstCommit
    }

    func upsert(incident: Incident) async throws {}

    func commit(incident: Incident, transition: RuleTransition) async throws {
        if shouldFail {
            shouldFail = false
            throw Failure.injected
        }
        if !stored.contains(where: { $0.stableID == transition.stableID }) {
            stored.append(transition)
        }
    }

    func transitions() -> [RuleTransition] { stored }
}

private final class MutableDateClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date

    init(_ date: Date) {
        self.date = date
    }

    func now() -> Date {
        lock.withLock { date }
    }

    func set(_ date: Date) {
        lock.withLock {
            self.date = date
        }
    }
}

private final class MutableMonotonicClock: @unchecked Sendable {
    private let lock = NSLock()
    private var time: TimeInterval

    init(_ time: TimeInterval) {
        self.time = time
    }

    func now() -> TimeInterval {
        lock.withLock { time }
    }

    func set(_ time: TimeInterval) {
        lock.withLock {
            self.time = time
        }
    }
}
