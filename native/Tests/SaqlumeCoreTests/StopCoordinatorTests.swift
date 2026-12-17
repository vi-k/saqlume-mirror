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

final class StopCoordinatorTests: XCTestCase {
    func testChallengeUsesMonotonicSixtySecondBoundaryAndSecureOpaqueIDs() async throws {
        let environment = makeEnvironment()
        let first = await environment.coordinator.prepare(sessionID: "session-1", channel: .local)
        let firstID = try XCTUnwrap(first.id)
        XCTAssertEqual(first.state, .ready)
        XCTAssertFalse(firstID.contains("session"))
        XCTAssertFalse(firstID.contains("100"))
        XCTAssertGreaterThanOrEqual(Data(base64URLEncoded: firstID)?.count ?? 0, 16)

        environment.clock.set(59.999)
        let valid = await environment.coordinator.confirm(challengeID: firstID)
        XCTAssertNotEqual(valid.state, .rejected)

        environment.provider.replace(with: standardSnapshot())
        let second = await environment.coordinator.prepare(sessionID: "session-1", channel: .local)
        environment.clock.advance(by: 60)
        let expired = await environment.coordinator.confirm(challengeID: try XCTUnwrap(second.id))
        XCTAssertEqual(expired.state, .rejected)
        XCTAssertEqual(expired.reason, .expired)
    }

    /// The panel's row is one process. What it kills is what the owner pointed
    /// at; what calls it a parent keeps running, and the challenge says how much
    /// of that there is — the difference between closing a tab and dropping the
    /// browser.
    func testAProcessStopTakesOneTargetAndSaysWhatItLeaves() async throws {
        let environment = makeEnvironment()

        let challenge = await environment.coordinator.prepare(
            pid: 100,
            startedAt: Date(timeIntervalSince1970: 0.001),
            channel: .local
        )

        XCTAssertEqual(challenge.state, .ready)
        XCTAssertEqual(challenge.summary?.processCount, 1)
        XCTAssertEqual(challenge.summary?.childCount, 2)
        XCTAssertEqual(challenge.summary?.pids, [100])
    }

    /// A pid is a slot, not a process. The moment names which process held it,
    /// and a moment that does not match is not «unsafe» — there is simply
    /// nothing there any more.
    func testAProcessThatIsGoneIsRefusedAsMissingRatherThanUnsafe() async {
        let environment = makeEnvironment()

        let unknown = await environment.coordinator.prepare(
            pid: 999,
            startedAt: Date(timeIntervalSince1970: 0.001),
            channel: .local
        )
        let reused = await environment.coordinator.prepare(
            pid: 100,
            startedAt: Date(timeIntervalSince1970: 5),
            channel: .local
        )

        XCTAssertEqual(unknown.state, .rejected)
        XCTAssertEqual(unknown.reason, .targetNotFound)
        XCTAssertEqual(reused.state, .rejected)
        XCTAssertEqual(reused.reason, .targetNotFound)
    }

    /// The moment reaches the window as the protocol spells it, to the
    /// millisecond, and comes back the same way. The spelling rounds: pid 22320
    /// of 2026-11-06 started at …942.253508, the panel named it …942.254, and the
    /// helper, cutting the kernel's time down to …942.253, answered that the
    /// process was gone while it ran.
    func testAMomentNamedThroughTheWireFindsTheProcessItNames() async throws {
        let startTime: UInt64 = 1_793_959_942_253_508
        let provider = StopTestProcessProvider(snapshot: StopControlSnapshot(
            processes: [controlProcess(pid: 22320, parentPID: 1, startTime: startTime, group: 22320)],
            protectedIdentities: [],
            callerProcessGroupID: 90
        ))
        let coordinator = makeEnvironment(provider: provider).coordinator
        let spelled = ProtocolCodec.wireMoment(
            Date(timeIntervalSince1970: TimeInterval(startTime) / 1_000_000)
        )
        let named = try XCTUnwrap(ProtocolCodec.moment(from: spelled))

        let single = await coordinator.prepare(pid: 22320, startedAt: named, channel: .local)
        let row = await coordinator.prepare(
            processes: [NamedProcess(pid: 22320, startedAt: named)],
            channel: .local
        )

        XCTAssertEqual(spelled, "2026-11-06T10:12:22.254Z")
        XCTAssertEqual(single.state, .ready, String(describing: single.reason))
        XCTAssertEqual(row.state, .ready, String(describing: row.reason))
    }

    /// A gathered row — one program of one session — goes in one stop: every
    /// process of it by its own pair, none of their children, one wait for all.
    /// The owner's word of 2026-11-06: «давай кнопку остановки у собранного
    /// ряда».
    func testARowStopTakesEveryProcessOfTheRowInOneStop() async throws {
        let provider = StopTestProcessProvider(snapshot: rowSnapshot())
        let left = RowLeft([200, 201, 202])
        let environment = makeEnvironment(provider: provider, signalHandler: { signal, target in
            if signal == .interrupt, case let .process(identity) = target {
                provider.replace(with: rowSnapshot(row: left.ending(identity.pid)))
            }
            return .sent
        })

        let challenge = await environment.coordinator.prepare(
            processes: rowNamed(200, 201, 202),
            channel: .local
        )
        XCTAssertEqual(challenge.state, .ready)
        XCTAssertEqual(challenge.summary?.processCount, 3)
        XCTAssertEqual(challenge.summary?.childCount, 1, "the child of 200 keeps running")
        XCTAssertEqual(challenge.summary?.pids, [200, 201, 202])

        let result = await environment.coordinator.confirm(challengeID: try XCTUnwrap(challenge.id))

        XCTAssertEqual(Set(result.exited.map(\.pid)), [200, 201, 202])
        XCTAssertEqual(result.remaining, [])
        let interrupted = environment.signals.attempts()
            .filter { $0.signal == .interrupt }
            .map(\.target)
        XCTAssertEqual(interrupted.count, 3, "\(interrupted)")
        for pid: Int32 in [200, 201, 202] {
            XCTAssertTrue(interrupted.contains(.process(rowIdentity(pid))), "\(pid)")
        }
        XCTAssertEqual(environment.sleeper.total, 0, "one stop, and nobody was left to wait for")
    }

    /// Each process of a row is a root of its own. The first one's pid taken by
    /// another process between the question and the press must leave that one
    /// alone and stop the rest — not leave the whole row running as «the root
    /// is missing».
    func testARowStopStopsTheRestWhenTheFirstPidIsReused() async throws {
        let provider = StopTestProcessProvider(snapshot: rowSnapshot())
        let left = RowLeft([201, 202])
        let environment = makeEnvironment(provider: provider, signalHandler: { signal, target in
            if signal == .interrupt, case let .process(identity) = target {
                provider.replace(with: rowSnapshot(row: left.ending(identity.pid), stranger: true))
            }
            return .sent
        })
        let challenge = await environment.coordinator.prepare(
            processes: rowNamed(200, 201, 202),
            channel: .local
        )
        provider.replace(with: rowSnapshot(row: [201, 202], stranger: true))

        let result = await environment.coordinator.confirm(challengeID: try XCTUnwrap(challenge.id))

        let interrupted = environment.signals.attempts()
            .filter { $0.signal == .interrupt }
            .map(\.target)
        XCTAssertTrue(interrupted.contains(.process(rowIdentity(201))), "\(interrupted)")
        XCTAssertTrue(interrupted.contains(.process(rowIdentity(202))), "\(interrupted)")
        XCTAssertFalse(
            environment.signals.attempts().contains {
                $0.target == .process(identity(200, 9_000_000))
            },
            "the stranger on pid 200 was signalled"
        )
        XCTAssertTrue(result.exclusions.contains {
            $0.identity == rowIdentity(200) && $0.reason == .pidReused
        }, "\(result.exclusions)")
        XCTAssertFalse(result.exclusions.contains { $0.reason == .missingRoot })
    }

    /// A process of the row that ended before the press is left out, the way a
    /// stop leaves out what went by itself; a row with nothing left is gone.
    func testARowStopLeavesOutWhatHasEndedAndIsRefusedWhenAllHas() async {
        let environment = makeEnvironment(
            provider: StopTestProcessProvider(snapshot: rowSnapshot(row: [201, 202]))
        )

        let rest = await environment.coordinator.prepare(
            processes: rowNamed(200, 201, 202),
            channel: .local
        )
        let none = await environment.coordinator.prepare(
            processes: rowNamed(203, 204),
            channel: .local
        )

        XCTAssertEqual(rest.state, .ready)
        XCTAssertEqual(rest.summary?.processCount, 2)
        XCTAssertEqual(rest.summary?.pids, [201, 202], "the window is told which are left")
        XCTAssertEqual(none.state, .rejected)
        XCTAssertEqual(none.reason, .targetNotFound)
    }

    /// A question the owner is still reading says which of its processes still
    /// run — the owner's word of 2026-11-06, «если данные изменились, в окне это
    /// отобразится?». A pid taken by another process is not the process asked
    /// about, and a question answered or gone stale says nothing at all.
    func testACheckSaysWhichProcessesOfTheQuestionStillRun() async throws {
        let provider = StopTestProcessProvider(snapshot: rowSnapshot())
        let clock = StopTestClock()
        let environment = makeEnvironment(provider: provider, clock: clock)
        let challenge = await environment.coordinator.prepare(
            processes: rowNamed(200, 201, 202),
            channel: .local
        )
        let id = try XCTUnwrap(challenge.id)

        let whole = try await environment.coordinator.check(challengeID: id)
        XCTAssertEqual(whole.state, .live)
        XCTAssertEqual(whole.pids, [200, 201, 202])
        XCTAssertEqual(whole.processCount, 3)
        XCTAssertEqual(whole.residentBytes, challenge.summary?.residentBytes)

        // 201 ended, and 200 is another process on the same number now.
        provider.replace(with: rowSnapshot(row: [202], stranger: true))
        let thinner = try await environment.coordinator.check(challengeID: id)
        XCTAssertEqual(thinner.pids, [202])
        XCTAssertEqual(thinner.processCount, 1)
        XCTAssertLessThan(thinner.residentBytes, whole.residentBytes)

        let unknown = try await environment.coordinator.check(challengeID: "nobody")
        XCTAssertEqual(unknown, .expired)
        clock.advance(by: 61)
        let stale = try await environment.coordinator.check(challengeID: id)
        XCTAssertEqual(stale, .expired)
    }

    /// The owner was asked about the row: one process of it the helper must not
    /// signal refuses the stop, rather than stopping all but that one.
    func testARowStopWithAProtectedProcessIsRefusedWhole() async {
        let snapshot = rowSnapshot()
        let environment = makeEnvironment(provider: StopTestProcessProvider(snapshot: StopControlSnapshot(
            processes: snapshot.processes,
            protectedIdentities: [rowIdentity(201)],
            callerProcessGroupID: snapshot.callerProcessGroupID
        )))

        let challenge = await environment.coordinator.prepare(
            processes: rowNamed(200, 201, 202),
            channel: .local
        )

        XCTAssertEqual(challenge.state, .rejected)
        XCTAssertEqual(challenge.reason, .unsafeTarget)
        XCTAssertEqual(environment.signals.attempts(), [])
    }

    func testSecureIDFailureReturnsNonActionableChallenge() async {
        let environment = makeEnvironment(randomBytes: { _ in throw StopTestError.random })

        let challenge = await environment.coordinator.prepare(
            sessionID: "session-1",
            channel: .local
        )

        XCTAssertEqual(challenge.state, .rejected)
        XCTAssertEqual(challenge.reason, .secureIdentifierUnavailable)
        XCTAssertNil(challenge.id)
        let attempts = environment.signals.attempts()
        XCTAssertTrue(attempts.isEmpty)
    }

    func testResultIDCollisionAcrossPendingChallengesRejectsSecondChallenge() async throws {
        let sequence = StopRandomSequence(values: [1, 2, 3, 2])
        let environment = makeEnvironment(randomBytes: { count in
            sequence.bytes(count: count)
        })
        let firstChallenge = await environment.coordinator.prepare(
            sessionID: "session-1", channel: .local
        )
        let secondChallenge = await environment.coordinator.prepare(
            sessionID: "session-1", channel: .local
        )

        let first = await environment.coordinator.confirm(
            challengeID: try XCTUnwrap(firstChallenge.id)
        )

        XCTAssertNotNil(first.id)
        XCTAssertEqual(secondChallenge.state, .rejected)
        XCTAssertEqual(secondChallenge.reason, .secureIdentifierUnavailable)
        XCTAssertNil(secondChallenge.id)
    }

    func testConcurrentAndReplayConfirmationsShareOneExecution() async throws {
        let gate = StopTestGate()
        let audits = StopTestAuditStore(intentGate: gate)
        let environment = makeEnvironment(audits: audits)
        let challenge = await environment.coordinator.prepare(sessionID: "session-1", channel: .local)
        let id = try XCTUnwrap(challenge.id)

        async let first = environment.coordinator.confirm(challengeID: id)
        await gate.waitUntilEntered()
        async let concurrent = environment.coordinator.confirm(challengeID: id)
        await gate.open()
        let (firstResult, concurrentResult) = await (first, concurrent)
        let replay = await environment.coordinator.confirm(challengeID: id)

        XCTAssertEqual(firstResult, concurrentResult)
        XCTAssertEqual(firstResult, replay)
        let intentCount = await environment.audits.intentCount
        let finalCount = await environment.audits.finalCount
        XCTAssertEqual(intentCount, 1)
        XCTAssertEqual(finalCount, 1)
        let attempts = environment.signals.attempts()
        XCTAssertEqual(attempts.count, Set(attempts).count)
    }

    func testTelegramConfirmationRequiresConsumedIdentityBoundCallbackCapability() async throws {
        let identity = TelegramIdentity(chatID: -4_000_000_001, senderUserID: 5_000_000_001)
        let wrongIdentity = TelegramIdentity(chatID: identity.chatID, senderUserID: 5_000_000_002)
        let environment = makeEnvironment()
        let registry = TelegramCallbackRegistry(
            randomBytes: { _ in [UInt8](repeating: 0xAB, count: 16) },
            clock: { Date(timeIntervalSince1970: 1_000) }
        )
        let challenge = await environment.coordinator.prepare(
            sessionID: "session-1",
            channel: .telegram(identity)
        )
        let id = try XCTUnwrap(challenge.id)
        let callback = try await registry.issue(
            sessionID: id,
            identity: identity,
            expiresAt: Date(timeIntervalSince1970: 1_060)
        )

        let wrongCapability = await TelegramStopCapability.consume(
            data: callback,
            identity: wrongIdentity,
            registry: registry
        )
        let rejected = await environment.coordinator.confirm(
            challengeID: id,
            telegramCapability: wrongCapability
        )
        XCTAssertEqual(rejected.reason, .unauthorized)
        let rejectedAttempts = environment.signals.attempts()
        XCTAssertTrue(rejectedAttempts.isEmpty)

        let consumedCapability = await TelegramStopCapability.consume(
            data: callback,
            identity: identity,
            registry: registry
        )
        let capability = try XCTUnwrap(consumedCapability)
        let result = await environment.coordinator.confirm(
            challengeID: id,
            telegramCapability: capability
        )
        XCTAssertNotEqual(result.state, .rejected)

        let unauthorizedReplay = await environment.coordinator.confirm(challengeID: id)
        XCTAssertEqual(unauthorizedReplay.state, .rejected)
        XCTAssertEqual(unauthorizedReplay.reason, .unauthorized)
    }

    func testProviderFailureAndInvalidationNeverSignal() async throws {
        let prepareFailure = makeEnvironment(provider: StopTestProcessProvider(error: .snapshot))
        let rejected = await prepareFailure.coordinator.prepare(
            sessionID: "session-1",
            channel: .local
        )
        XCTAssertEqual(rejected.reason, .snapshotUnavailable)
        XCTAssertNil(rejected.id)

        let environment = makeEnvironment()
        let challenge = await environment.coordinator.prepare(sessionID: "session-1", channel: .local)
        let id = try XCTUnwrap(challenge.id)
        environment.provider.set(error: .snapshot)
        let failed = await environment.coordinator.confirm(challengeID: id)
        XCTAssertEqual(failed.reason, .snapshotUnavailable)
        let failedAttempts = environment.signals.attempts()
        XCTAssertTrue(failedAttempts.isEmpty)

        environment.provider.set(error: nil)
        let another = await environment.coordinator.prepare(sessionID: "session-1", channel: .local)
        let anotherID = try XCTUnwrap(another.id)
        await environment.coordinator.invalidate(challengeID: anotherID)
        let invalidated = await environment.coordinator.confirm(challengeID: anotherID)
        XCTAssertEqual(invalidated.reason, .invalidated)
        let invalidatedAttempts = environment.signals.attempts()
        XCTAssertTrue(invalidatedAttempts.isEmpty)
    }

    func testSafeGroupAndUnsafeGroupInterruptsUseSeparateTargets() async throws {
        let safe = makeEnvironment()
        let safeChallenge = await safe.coordinator.prepare(sessionID: "session-1", channel: .local)
        _ = await safe.coordinator.confirm(challengeID: try XCTUnwrap(safeChallenge.id))
        let safeInterrupts = safe.signals.attempts().filter { $0.signal == .interrupt }
        XCTAssertEqual(Set(safeInterrupts.map(\.target)), [.processGroup(10), .processGroup(11)])

        let unsafeSnapshot = standardSnapshot(extraProcesses: [controlProcess(
            pid: 200, parentPID: 50, startTime: 900, group: 10
        )])
        let unsafe = makeEnvironment(provider: StopTestProcessProvider(snapshot: unsafeSnapshot))
        let unsafeChallenge = await unsafe.coordinator.prepare(
            sessionID: "session-1",
            channel: .local
        )
        _ = await unsafe.coordinator.confirm(challengeID: try XCTUnwrap(unsafeChallenge.id))
        let unsafeInterrupts = unsafe.signals.attempts().filter { $0.signal == .interrupt }
        XCTAssertEqual(Set(unsafeInterrupts.map(\.target)), Set([
            .process(identity(100, 1000)), .process(identity(101, 1001)),
            .process(identity(103, 1003)), .processGroup(11),
        ]))
    }

    func testFinalSignalBoundarySuppressesReplacementPID() async throws {
        let initial = standardSnapshot(extraProcesses: [
            controlProcess(pid: 200, parentPID: 50, startTime: 900, group: 10),
        ])
        let provider = StopTestProcessProvider(snapshot: initial)
        let replacement = StopControlSnapshot(
            processes: initial.processes.map { process in
                guard process.process.identity.pid == 103 else { return process }
                return controlProcess(pid: 103, parentPID: 101, startTime: 9_999, group: 10)
            },
            protectedIdentities: [],
            callerProcessGroupID: 90
        )
        provider.replace(onSnapshotCall: 3, with: replacement)
        let environment = makeEnvironment(provider: provider)
        let challenge = await environment.coordinator.prepare(sessionID: "session-1", channel: .local)

        _ = await environment.coordinator.confirm(challengeID: try XCTUnwrap(challenge.id))
        let attempts = environment.signals.attempts()

        XCTAssertEqual(attempts, [
            StopSignalAttempt(
                signal: .interrupt,
                target: .process(identity(101, 1001)),
                outcome: .sent
            ),
            StopSignalAttempt(
                signal: .interrupt,
                target: .process(identity(100, 1000)),
                outcome: .sent
            ),
            StopSignalAttempt(signal: .interrupt, target: .processGroup(11), outcome: .sent),
            StopSignalAttempt(
                signal: .terminate,
                target: .process(identity(101, 1001)),
                outcome: .sent
            ),
            StopSignalAttempt(
                signal: .terminate,
                target: .process(identity(102, 1002)),
                outcome: .sent
            ),
            StopSignalAttempt(
                signal: .terminate,
                target: .process(identity(100, 1000)),
                outcome: .sent
            ),
        ])
    }

    func testFinalSignalBoundaryFallsBackWhenProcessGroupExpandsAndPreservesOrder() async throws {
        let provider = StopTestProcessProvider(snapshot: standardSnapshot())
        provider.replace(
            onSnapshotCall: 3,
            with: standardSnapshot(extraProcesses: [
                controlProcess(pid: 200, parentPID: 50, startTime: 900, group: 10),
            ])
        )
        let environment = makeEnvironment(provider: provider)
        let challenge = await environment.coordinator.prepare(sessionID: "session-1", channel: .local)

        _ = await environment.coordinator.confirm(challengeID: try XCTUnwrap(challenge.id))
        let interrupts = environment.signals.attempts().filter {
            $0.signal == .interrupt
        }

        XCTAssertEqual(interrupts.map(\.target), [
            .process(identity(103, 1003)),
            .process(identity(101, 1001)),
            .process(identity(100, 1000)),
            .processGroup(11),
        ])
    }

    func testGracefulWaitStopsEarlyAndNeverSendsKill() async throws {
        let provider = StopTestProcessProvider(snapshot: standardSnapshot())
        let environment = makeEnvironment(provider: provider, signalHandler: { signal, _ in
            if signal == .interrupt { provider.replace(with: emptySnapshot()) }
            return .sent
        })
        let challenge = await environment.coordinator.prepare(sessionID: "session-1", channel: .local)

        let result = await environment.coordinator.confirm(challengeID: try XCTUnwrap(challenge.id))

        XCTAssertEqual(environment.sleeper.total, 0)
        XCTAssertTrue(result.remaining.isEmpty)
        let attempts = environment.signals.attempts()
        XCTAssertFalse(attempts.contains { $0.signal == .kill })
    }

    func testGracefulWaitIsExactlyTenVirtualSecondsThenTerminatesLeavesToRoot() async throws {
        let environment = makeEnvironment()
        let challenge = await environment.coordinator.prepare(sessionID: "session-1", channel: .local)

        let result = await environment.coordinator.confirm(challengeID: try XCTUnwrap(challenge.id))

        XCTAssertEqual(environment.sleeper.total, 10, accuracy: 0.000_001)
        let termPIDs = environment.signals.attempts().compactMap { attempt -> Int32? in
            guard attempt.signal == .terminate, case let .process(identity) = attempt.target else {
                return nil
            }
            return identity.pid
        }
        XCTAssertEqual(termPIDs, [103, 101, 102, 100])
        XCTAssertFalse(result.signalAttempts.contains { $0.signal == .kill })
    }

    func testTransientSnapshotFailureDoesNotCutTheGracefulWaitShort() async throws {
        let provider = StopTestProcessProvider(snapshot: standardSnapshot())
        let clock = StopTestClock()
        let sleeper = StopTestSleeper(clock: clock, onSleep: { count in
            provider.set(error: count == 1 ? .snapshot : nil)
        })
        let environment = makeEnvironment(provider: provider, clock: clock, sleeper: sleeper)
        let challenge = await environment.coordinator.prepare(
            sessionID: "session-1",
            channel: .local
        )

        let result = await environment.coordinator.confirm(
            challengeID: try XCTUnwrap(challenge.id)
        )

        XCTAssertEqual(sleeper.total, 10, accuracy: 0.000_001)
        XCTAssertFalse(result.exclusions.contains { $0.reason == .snapshotUnavailable })
    }

    func testConfirmationExpiresAfterSleepEvenThoughUptimeStoodStill() async throws {
        let clock = StopTestClock()
        let wall = LockedWallClock(Date(timeIntervalSince1970: 1_777_000_000))
        let environment = makeEnvironment(clock: clock, wallClock: { wall.value })
        let challenge = await environment.coordinator.prepare(
            sessionID: "session-1",
            channel: .local
        )

        wall.value = wall.value.addingTimeInterval(3_600)
        let result = await environment.coordinator.confirm(
            challengeID: try XCTUnwrap(challenge.id)
        )

        XCTAssertEqual(result.reason, .expired)
    }

    func testUnavailableFinalSnapshotNeverClaimsTargetsExited() async throws {
        let provider = StopTestProcessProvider(snapshot: standardSnapshot())
        let terminations = StopKillCalls()
        let environment = makeEnvironment(provider: provider, signalHandler: { signal, target in
            if signal == .terminate, case let .process(identity) = target {
                terminations.append(pid: identity.pid, signal: SIGTERM)
                if terminations.values.count == 4 {
                    provider.set(error: .snapshot)
                }
            }
            return .sent
        })
        let challenge = await environment.coordinator.prepare(sessionID: "session-1", channel: .local)

        let result = await environment.coordinator.confirm(challengeID: try XCTUnwrap(challenge.id))

        XCTAssertEqual(result.state, .partial)
        XCTAssertTrue(result.exited.isEmpty)
        XCTAssertEqual(Set(result.remaining), Set(standardSnapshot().processes.map {
            $0.process.identity
        }))
        XCTAssertTrue(result.exclusions.contains { $0.reason == .snapshotUnavailable })
    }

    func testRunningInvalidationCancelsSharedExecutionAndTerminalizesAudit() async throws {
        let clock = StopTestClock()
        let gate = StopTestGate()
        let sleeper = StopBlockingSleeper(clock: clock, gate: gate)
        let provider = StopTestProcessProvider(snapshot: standardSnapshot())
        let signals = StopTestSignalSender()
        let audits = StopTestAuditStore()
        let counter = StopRandomCounter()
        let coordinator = StopCoordinator(
            sessions: StopTestSessionProvider(sessions: [
                "session-1": TrackedAgentSession(
                    id: "session-1",
                    vendor: .codex,
                    rootIdentity: identity(100, 1000),
                    state: .working,
                    stateSource: .process,
                    cwdBasename: "TAINT_PROJECT",
                    lastSeenAt: Date(timeIntervalSince1970: 10)
                ),
            ]),
            processes: provider,
            signals: signals,
            audits: audits,
            effectiveUID: 501,
            randomBytes: { count in counter.bytes(count: count) },
            monotonicNow: { clock.now },
            wallClock: { Date(timeIntervalSince1970: 1_777_000_000 + clock.now) },
            sleeper: sleeper,
            pollInterval: 1
        )
        let challenge = await coordinator.prepare(sessionID: "session-1", channel: .local)
        let id = try XCTUnwrap(challenge.id)

        let original = Task { await coordinator.confirm(challengeID: id) }
        await gate.waitUntilEntered()
        let concurrent = Task { await coordinator.confirm(challengeID: id) }
        let attemptsAtInvalidation = signals.attempts()
        await coordinator.invalidate(challengeID: id)
        await gate.open()

        let result = await original.value
        let concurrentResult = await concurrent.value
        let replay = await coordinator.confirm(challengeID: id)
        let finalAudit = await audits.records.last
        let finalAttempts = signals.attempts()
        let intentCount = await audits.intentCount
        let finalCount = await audits.finalCount

        XCTAssertEqual(result.state, .cancelled)
        XCTAssertEqual(concurrentResult, result)
        XCTAssertEqual(replay, result)
        XCTAssertEqual(finalAttempts, attemptsAtInvalidation)
        XCTAssertEqual(sleeper.callCount, 1)
        XCTAssertEqual(finalAudit?.state, .cancelled)
        XCTAssertNotNil(finalAudit?.completedAt)
        XCTAssertEqual(intentCount, 1)
        XCTAssertEqual(finalCount, 1)
    }

    func testInvalidationQueuedAfterFirstFallbackSignalStopsRemainingTargets() async throws {
        let provider = StopTestProcessProvider(snapshot: standardSnapshot())
        provider.replace(
            onSnapshotCall: 3,
            with: standardSnapshot(extraProcesses: [
                controlProcess(pid: 200, parentPID: 50, startTime: 900, group: 10),
            ])
        )
        let yieldGate = StopTestGate()
        let environment = makeEnvironment(provider: provider, cooperativeYield: {
            await yieldGate.enterAndWait()
        })
        let challenge = await environment.coordinator.prepare(
            sessionID: "session-1",
            channel: .local
        )
        let challengeID = try XCTUnwrap(challenge.id)

        let confirmation = Task {
            await environment.coordinator.confirm(challengeID: challengeID)
        }
        await yieldGate.waitUntilEntered()
        await environment.coordinator.invalidate(challengeID: challengeID)
        await yieldGate.open()

        let result = await confirmation.value
        let attempts = environment.signals.attempts()
        let finalAudit = await environment.audits.records.last

        XCTAssertEqual(attempts, [
            StopSignalAttempt(
                signal: .interrupt,
                target: .process(identity(103, 1003)),
                outcome: .sent
            ),
        ])
        XCTAssertEqual(result.state, .cancelled)
        XCTAssertEqual(result.reason, .cancelled)
        XCTAssertEqual(finalAudit?.state, .cancelled)
    }

    func testInvalidationQueuedAfterNoOpTargetStopsBeforeNextSignal() async throws {
        let initial = standardSnapshot(extraProcesses: [
            controlProcess(pid: 200, parentPID: 50, startTime: 900, group: 10),
        ])
        let provider = StopTestProcessProvider(snapshot: initial)
        provider.replace(
            onSnapshotCall: 3,
            with: StopControlSnapshot(
                processes: initial.processes.map { process in
                    guard process.process.identity.pid == 103 else { return process }
                    return controlProcess(pid: 103, parentPID: 101, startTime: 9_999, group: 10)
                },
                protectedIdentities: [],
                callerProcessGroupID: 90
            )
        )
        let yieldGate = StopTestGate()
        let environment = makeEnvironment(provider: provider, cooperativeYield: {
            await yieldGate.enterAndWait()
        })
        let challenge = await environment.coordinator.prepare(
            sessionID: "session-1",
            channel: .local
        )
        let challengeID = try XCTUnwrap(challenge.id)

        let confirmation = Task {
            await environment.coordinator.confirm(challengeID: challengeID)
        }
        await yieldGate.waitUntilEntered()
        await environment.coordinator.invalidate(challengeID: challengeID)
        await yieldGate.open()

        let result = await confirmation.value
        let attempts = environment.signals.attempts()
        let finalAudit = await environment.audits.records.last

        XCTAssertEqual(attempts, [])
        XCTAssertEqual(result.state, .cancelled)
        XCTAssertEqual(result.reason, .cancelled)
        XCTAssertEqual(finalAudit?.state, .cancelled)
    }

    func testInvalidationAfterEmptyGroupEvaluationStopsBeforeNextGroupSignal() async throws {
        let provider = StopTestProcessProvider(snapshot: standardSnapshot())
        provider.replace(onSnapshotCall: 3, with: emptySnapshot())
        provider.replace(onSnapshotCall: 4, with: standardSnapshot())
        let yieldGate = StopTestGate()
        let environment = makeEnvironment(provider: provider, cooperativeYield: {
            await yieldGate.enterAndWait()
        })
        let challenge = await environment.coordinator.prepare(
            sessionID: "session-1",
            channel: .local
        )
        let challengeID = try XCTUnwrap(challenge.id)

        let confirmation = Task {
            await environment.coordinator.confirm(challengeID: challengeID)
        }
        await yieldGate.waitUntilEntered()
        await environment.coordinator.invalidate(challengeID: challengeID)
        await yieldGate.open()

        let result = await confirmation.value
        let attempts = environment.signals.attempts()

        XCTAssertEqual(attempts, [])
        XCTAssertEqual(result.state, .cancelled)
        XCTAssertEqual(result.reason, .cancelled)
    }

    func testImmediateRevalidationSuppressesIdentityChangedAfterPreviousSignal() async throws {
        let provider = StopTestProcessProvider(snapshot: standardSnapshot(extraProcesses: [controlProcess(
            pid: 200, parentPID: 50, startTime: 900, group: 10
        )]))
        let environment = makeEnvironment(provider: provider, signalHandler: { signal, target in
            if signal == .interrupt, target == .process(identity(103, 1003)) {
                provider.replaceProcess(pid: 101, withStartTime: 9_999)
            }
            return .sent
        })
        let challenge = await environment.coordinator.prepare(sessionID: "session-1", channel: .local)

        let result = await environment.coordinator.confirm(challengeID: try XCTUnwrap(challenge.id))

        let attempts = environment.signals.attempts()
        XCTAssertFalse(attempts.contains {
            $0.target == .process(identity(101, 1001))
        })
        XCTAssertTrue(result.exclusions.contains {
            $0.identity == identity(101, 1001) && $0.reason == .pidReused
        })
    }

    func testESRCHAndPartialFailuresAreBoundedAndDoNotLeakSystemContent() async throws {
        let environment = makeEnvironment(signalHandler: { _, target in
            switch target {
            case .processGroup(10): .alreadyExited
            case .processGroup(11): .denied
            default: .failed
            }
        })
        let challenge = await environment.coordinator.prepare(
            sessionID: "TAINT_SESSION",
            channel: .local
        )

        let result = await environment.coordinator.confirm(challengeID: try XCTUnwrap(challenge.id))
        let lastRecord = await environment.audits.records.last
        let encoded = try JSONEncoder().encode(try XCTUnwrap(lastRecord))
        let text = String(decoding: encoded, as: UTF8.self)

        XCTAssertEqual(result.state, .partial)
        XCTAssertLessThanOrEqual(result.signalAttempts.count, StopResult.maximumRecordedEntries)
        XCTAssertFalse(text.contains("TAINT"))
        XCTAssertFalse(text.contains("/private"))
    }

    func testAuditIntentMustSucceedBeforeSignalsAndFinalizeRetryNeverResignals() async throws {
        let preflightFailure = StopTestAuditStore(intentError: .audit)
        let blocked = makeEnvironment(audits: preflightFailure)
        let blockedChallenge = await blocked.coordinator.prepare(
            sessionID: "session-1", channel: .local
        )
        let blockedResult = await blocked.coordinator.confirm(
            challengeID: try XCTUnwrap(blockedChallenge.id)
        )
        XCTAssertEqual(blockedResult.reason, .auditUnavailable)
        let blockedAttempts = blocked.signals.attempts()
        XCTAssertTrue(blockedAttempts.isEmpty)

        let intentProbe = StopAuditIntentProbe()
        let finalFailure = StopTestAuditStore(
            finalError: .audit,
            onIntent: { intentProbe.markInserted() }
        )
        let environment = makeEnvironment(audits: finalFailure, signalHandler: { _, _ in
            XCTAssertTrue(intentProbe.wasInserted, "Every signal must follow the durable intent")
            return .sent
        })
        let challenge = await environment.coordinator.prepare(sessionID: "session-1", channel: .local)
        let id = try XCTUnwrap(challenge.id)
        let first = await environment.coordinator.confirm(challengeID: id)
        let attemptsAfterFirst = environment.signals.attempts()
        let replay = await environment.coordinator.confirm(challengeID: id)
        XCTAssertEqual(first, replay)
        let attemptsAfterReplay = environment.signals.attempts()
        let pendingBeforeFlush = await environment.coordinator.pendingFinalizationCount()
        XCTAssertEqual(attemptsAfterReplay, attemptsAfterFirst)
        XCTAssertEqual(pendingBeforeFlush, 1)

        await finalFailure.setFinalError(nil)
        await environment.coordinator.flushPendingFinalizations()
        let pendingAfterFlush = await environment.coordinator.pendingFinalizationCount()
        let attemptsAfterFlush = environment.signals.attempts()
        XCTAssertEqual(pendingAfterFlush, 0)
        XCTAssertEqual(attemptsAfterFlush, attemptsAfterFirst)
    }

    func testForceUsesOnlyPriorRemainingTargetsAndKillsLeavesToRootAfterSecondConfirmation() async throws {
        let provider = StopTestProcessProvider(snapshot: standardSnapshot())
        let environment = makeEnvironment(provider: provider, signalHandler: { signal, _ in
            signal == .kill ? .sent : .failed
        })
        let gracefulChallenge = await environment.coordinator.prepare(
            sessionID: "session-1", channel: .local
        )
        let graceful = await environment.coordinator.confirm(
            challengeID: try XCTUnwrap(gracefulChallenge.id)
        )
        XCTAssertFalse(graceful.remaining.isEmpty)
        XCTAssertFalse(graceful.signalAttempts.contains { $0.signal == .kill })

        provider.append(controlProcess(pid: 150, parentPID: 103, startTime: 2_000, group: 10))
        let forceChallenge = await environment.coordinator.prepareForce(
            previousResultID: try XCTUnwrap(graceful.id)
        )
        XCTAssertEqual(forceChallenge.state, .ready)
        let force = await environment.coordinator.confirm(
            challengeID: try XCTUnwrap(forceChallenge.id)
        )
        let killPIDs = force.signalAttempts.compactMap { attempt -> Int32? in
            guard attempt.signal == .kill, case let .process(identity) = attempt.target else {
                return nil
            }
            return identity.pid
        }
        XCTAssertEqual(killPIDs, [103, 101, 102, 100])
        XCTAssertFalse(killPIDs.contains(150))

        let replay = await environment.coordinator.confirm(
            challengeID: try XCTUnwrap(forceChallenge.id)
        )
        XCTAssertEqual(replay, force)
    }

    func testForceTreatsAbsentUnreusedPlannedRootAsExitedAndKillsOnlySafeSurvivors() async throws {
        let provider = StopTestProcessProvider(snapshot: standardSnapshot())
        let environment = makeEnvironment(provider: provider, signalHandler: { signal, _ in
            signal == .kill ? .sent : .failed
        })
        let gracefulChallenge = await environment.coordinator.prepare(
            sessionID: "session-1", channel: .local
        )
        let graceful = await environment.coordinator.confirm(
            challengeID: try XCTUnwrap(gracefulChallenge.id)
        )
        XCTAssertEqual(Set(graceful.remaining), Set(standardSnapshot().processes.map {
            $0.process.identity
        }))
        let forceChallenge = await environment.coordinator.prepareForce(
            previousResultID: try XCTUnwrap(graceful.id)
        )
        XCTAssertEqual(forceChallenge.summary?.processCount, 4)
        provider.replace(with: StopControlSnapshot(
            processes: [
                controlProcess(pid: 101, parentPID: 50, startTime: 1001, group: 10),
                controlProcess(pid: 102, parentPID: 50, startTime: 1002, group: 11),
                controlProcess(pid: 103, parentPID: 101, startTime: 1003, group: 10),
                controlProcess(pid: 150, parentPID: 103, startTime: 2_000, group: 10),
            ],
            protectedIdentities: [],
            callerProcessGroupID: 90
        ))

        let force = await environment.coordinator.confirm(
            challengeID: try XCTUnwrap(forceChallenge.id)
        )
        let killPIDs = force.signalAttempts.compactMap { attempt -> Int32? in
            guard attempt.signal == .kill, case let .process(identity) = attempt.target else {
                return nil
            }
            return identity.pid
        }

        XCTAssertEqual(killPIDs, [103, 101, 102])
        XCTAssertFalse(killPIDs.contains(100))
        XCTAssertFalse(killPIDs.contains(150))
    }

    func testForceRejectsReusedRootAndArbitraryReparentingWithoutSignals() async throws {
        for unsafeSnapshot in [
            StopControlSnapshot(
                processes: [
                    controlProcess(pid: 100, parentPID: 50, startTime: 9_999, group: 10),
                    controlProcess(pid: 101, parentPID: 100, startTime: 1001, group: 10),
                    controlProcess(pid: 102, parentPID: 100, startTime: 1002, group: 11),
                    controlProcess(pid: 103, parentPID: 101, startTime: 1003, group: 10),
                ],
                protectedIdentities: [],
                callerProcessGroupID: 90
            ),
            StopControlSnapshot(
                processes: [
                    controlProcess(pid: 101, parentPID: 999, startTime: 1001, group: 10),
                    controlProcess(pid: 102, parentPID: 999, startTime: 1002, group: 11),
                    controlProcess(pid: 103, parentPID: 101, startTime: 1003, group: 10),
                    controlProcess(pid: 999, parentPID: 50, startTime: 900, group: 99),
                ],
                protectedIdentities: [],
                callerProcessGroupID: 90
            ),
        ] {
            let provider = StopTestProcessProvider(snapshot: standardSnapshot())
            let environment = makeEnvironment(provider: provider, signalHandler: { signal, _ in
                signal == .kill ? .sent : .failed
            })
            let gracefulChallenge = await environment.coordinator.prepare(
                sessionID: "session-1", channel: .local
            )
            let graceful = await environment.coordinator.confirm(
                challengeID: try XCTUnwrap(gracefulChallenge.id)
            )
            let forceChallenge = await environment.coordinator.prepareForce(
                previousResultID: try XCTUnwrap(graceful.id)
            )
            provider.replace(with: unsafeSnapshot)

            let force = await environment.coordinator.confirm(
                challengeID: try XCTUnwrap(forceChallenge.id)
            )

            XCTAssertFalse(force.signalAttempts.contains { $0.signal == .kill })
        }
    }

    func testForceExpiryAndProtectedOrReusedLeftoversNeverReceiveKill() async throws {
        let provider = StopTestProcessProvider(snapshot: standardSnapshot())
        let environment = makeEnvironment(provider: provider, signalHandler: { signal, _ in
            signal == .kill ? .sent : .failed
        })
        let ordinaryChallenge = await environment.coordinator.prepare(
            sessionID: "session-1", channel: .local
        )
        let ordinary = await environment.coordinator.confirm(
            challengeID: try XCTUnwrap(ordinaryChallenge.id)
        )
        let forceChallenge = await environment.coordinator.prepareForce(
            previousResultID: try XCTUnwrap(ordinary.id)
        )
        environment.clock.advance(by: 60)
        let expired = await environment.coordinator.confirm(
            challengeID: try XCTUnwrap(forceChallenge.id)
        )
        XCTAssertEqual(expired.reason, .expired)

        environment.clock.advance(by: -60)
        let second = await environment.coordinator.prepareForce(
            previousResultID: try XCTUnwrap(ordinary.id)
        )
        provider.replaceProcess(pid: 101, withStartTime: 8_888)
        provider.protect(pid: 102)
        let result = await environment.coordinator.confirm(challengeID: try XCTUnwrap(second.id))
        let killed = Set(result.signalAttempts.compactMap { attempt -> Int32? in
            guard attempt.signal == .kill, case let .process(identity) = attempt.target else {
                return nil
            }
            return identity.pid
        })
        XCTAssertFalse(killed.contains(101))
        XCTAssertFalse(killed.contains(102))
        XCTAssertTrue(result.exclusions.contains { $0.reason == .pidReused })
        XCTAssertTrue(result.exclusions.contains { $0.reason == .explicitlyProtected })
    }

    func testDarwinSignalSenderUsesInjectedKillAndErrnoWithoutEverPassingUnsafeValues() async {
        let calls = StopKillCalls()
        let sender = DarwinSignalSender(
            kill: { pid, signal in calls.append(pid: pid, signal: signal); return -1 },
            errno: { ESRCH }
        )
        let process = sender.send(.interrupt, to: .process(identity(42, 100)))
        let group = sender.send(.terminate, to: .processGroup(12))
        let unsafeProcess = sender.send(.kill, to: .process(identity(1, 1)))
        let unsafeGroup = sender.send(.interrupt, to: .processGroup(1))

        XCTAssertEqual(process, .alreadyExited)
        XCTAssertEqual(group, .alreadyExited)
        XCTAssertEqual(unsafeProcess, .invalidTarget)
        XCTAssertEqual(unsafeGroup, .invalidTarget)
        XCTAssertEqual(calls.values.map(\.pid), [42, -12])
        XCTAssertFalse(calls.values.contains { $0.pid == 0 || $0.pid == 1 || $0.pid == -1 })
    }
}

private struct StopTestEnvironment {
    let coordinator: StopCoordinator
    let provider: StopTestProcessProvider
    let signals: StopTestSignalSender
    let audits: StopTestAuditStore
    let clock: StopTestClock
    let sleeper: StopTestSleeper
}

private func makeEnvironment(
    provider: StopTestProcessProvider = StopTestProcessProvider(snapshot: standardSnapshot()),
    audits: StopTestAuditStore = StopTestAuditStore(),
    clock: StopTestClock = StopTestClock(),
    sleeper: StopTestSleeper? = nil,
    randomBytes: StopCoordinator.RandomBytes? = nil,
    signalHandler: StopTestSignalSender.Handler? = nil,
    wallClock: (@Sendable () -> Date)? = nil,
    cooperativeYield: StopCoordinator.CooperativeYield? = nil
) -> StopTestEnvironment {
    let signals = StopTestSignalSender(handler: signalHandler)
    let actualSleeper = sleeper ?? StopTestSleeper(clock: clock)
    let sessions = StopTestSessionProvider(sessions: [
        "session-1": TrackedAgentSession(
            id: "session-1",
            vendor: .codex,
            rootIdentity: identity(100, 1000),
            state: .working,
            stateSource: .process,
            cwdBasename: "TAINT_PROJECT",
            lastSeenAt: Date(timeIntervalSince1970: 10)
        ),
        "TAINT_SESSION": TrackedAgentSession(
            id: "TAINT_SESSION",
            vendor: .codex,
            rootIdentity: identity(100, 1000),
            state: .working,
            stateSource: .process,
            cwdBasename: "TAINT_PROJECT",
            lastSeenAt: Date(timeIntervalSince1970: 10)
        ),
    ])
    let counter = StopRandomCounter()
    let coordinator = StopCoordinator(
        sessions: sessions,
        processes: provider,
        signals: signals,
        audits: audits,
        effectiveUID: 501,
        randomBytes: randomBytes ?? { count in counter.bytes(count: count) },
        monotonicNow: { clock.now },
        wallClock: wallClock ?? { Date(timeIntervalSince1970: 1_777_000_000 + clock.now) },
        sleeper: actualSleeper,
        pollInterval: 1,
        cooperativeYield: cooperativeYield ?? { await Task.yield() }
    )
    return StopTestEnvironment(
        coordinator: coordinator,
        provider: provider,
        signals: signals,
        audits: audits,
        clock: clock,
        sleeper: actualSleeper
    )
}

private enum StopTestError: Error {
    case random
    case snapshot
    case audit
}

private final class StopTestSessionProvider: StopSessionProviding, @unchecked Sendable {
    private let sessions: [String: TrackedAgentSession]
    init(sessions: [String: TrackedAgentSession]) { self.sessions = sessions }
    func session(id: String) -> TrackedAgentSession? { sessions[id] }
}

private final class StopTestProcessProvider: StopControlProcessProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var current: StopControlSnapshot
    private var currentError: StopTestError?
    private var snapshotCallCount = 0
    private var replacementsByCall: [Int: StopControlSnapshot] = [:]

    init(snapshot: StopControlSnapshot = emptySnapshot(), error: StopTestError? = nil) {
        current = snapshot
        currentError = error
    }

    func stopSnapshot() throws -> StopControlSnapshot {
        try lock.withLock {
            if let currentError { throw currentError }
            snapshotCallCount += 1
            if let replacement = replacementsByCall.removeValue(forKey: snapshotCallCount) {
                current = replacement
            }
            return current
        }
    }

    func replace(with snapshot: StopControlSnapshot) {
        lock.withLock { current = snapshot }
    }

    func replace(onSnapshotCall call: Int, with snapshot: StopControlSnapshot) {
        lock.withLock { replacementsByCall[call] = snapshot }
    }

    func set(error: StopTestError?) {
        lock.withLock { currentError = error }
    }

    func append(_ process: StopControlProcess) {
        lock.withLock {
            current = StopControlSnapshot(
                processes: current.processes + [process],
                protectedIdentities: current.protectedIdentities,
                callerProcessGroupID: current.callerProcessGroupID
            )
        }
    }

    func replaceProcess(pid: Int32, withStartTime startTime: UInt64) {
        lock.withLock {
            current = StopControlSnapshot(
                processes: current.processes.map { item in
                    guard item.process.identity.pid == pid else { return item }
                    return controlProcess(
                        pid: pid,
                        parentPID: item.process.parentPID,
                        startTime: startTime,
                        group: item.processGroupID,
                        role: item.role
                    )
                },
                protectedIdentities: current.protectedIdentities,
                callerProcessGroupID: current.callerProcessGroupID
            )
        }
    }

    func protect(pid: Int32) {
        lock.withLock {
            let identity = current.processes.first { $0.process.identity.pid == pid }?.process.identity
            current = StopControlSnapshot(
                processes: current.processes,
                protectedIdentities: current.protectedIdentities.union(identity.map { [$0] } ?? []),
                callerProcessGroupID: current.callerProcessGroupID
            )
        }
    }
}

private final class StopTestSignalSender: StopSignalSending, @unchecked Sendable {
    typealias Handler = @Sendable (StopSignal, StopSignalTarget) -> StopSignalOutcome
    private let handler: Handler?
    private let lock = NSLock()
    private var recorded: [StopSignalAttempt] = []

    init(handler: Handler? = nil) { self.handler = handler }

    func send(_ signal: StopSignal, to target: StopSignalTarget) -> StopSignalOutcome {
        let outcome = handler?(signal, target) ?? .sent
        lock.withLock {
            recorded.append(StopSignalAttempt(signal: signal, target: target, outcome: outcome))
        }
        return outcome
    }

    func attempts() -> [StopSignalAttempt] { lock.withLock { recorded } }
}

private actor StopTestAuditStore: StopAuditPersisting {
    private(set) var records: [StopAuditRecord] = []
    private(set) var intentCount = 0
    private(set) var finalCount = 0
    private var intentError: StopTestError?
    private var finalError: StopTestError?
    private let intentGate: StopTestGate?
    private let onIntent: (@Sendable () -> Void)?

    init(
        intentError: StopTestError? = nil,
        finalError: StopTestError? = nil,
        intentGate: StopTestGate? = nil,
        onIntent: (@Sendable () -> Void)? = nil
    ) {
        self.intentError = intentError
        self.finalError = finalError
        self.intentGate = intentGate
        self.onIntent = onIntent
    }

    func insertStopAuditIntent(_ record: StopAuditRecord) async throws {
        intentCount += 1
        if let intentGate { await intentGate.enterAndWait() }
        if let intentError { throw intentError }
        records.append(record)
        onIntent?()
    }

    func finalizeStopAudit(_ record: StopAuditRecord) throws {
        finalCount += 1
        if let finalError { throw finalError }
        if let index = records.firstIndex(where: { $0.resultID == record.resultID }) {
            records[index] = record
        } else {
            records.append(record)
        }
    }

    func setFinalError(_ error: StopTestError?) { finalError = error }
}

private final class StopTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: TimeInterval = 0
    var now: TimeInterval { lock.withLock { value } }
    func set(_ value: TimeInterval) { lock.withLock { self.value = value } }
    func advance(by interval: TimeInterval) { lock.withLock { value += interval } }
}

private final class StopTestSleeper: StopSleeping, @unchecked Sendable {
    let clock: StopTestClock
    private let lock = NSLock()
    private var intervals: [TimeInterval] = []
    private let error: Error?
    private let onSleep: (@Sendable (Int) -> Void)?

    init(
        clock: StopTestClock,
        error: Error? = nil,
        onSleep: (@Sendable (Int) -> Void)? = nil
    ) {
        self.clock = clock
        self.error = error
        self.onSleep = onSleep
    }

    var total: TimeInterval { lock.withLock { intervals.reduce(0, +) } }

    func sleep(for interval: TimeInterval) async throws {
        if let error { throw error }
        let count = lock.withLock { () -> Int in
            intervals.append(interval)
            return intervals.count
        }
        clock.advance(by: interval)
        onSleep?(count)
    }
}

private final class StopBlockingSleeper: StopSleeping, @unchecked Sendable {
    let clock: StopTestClock
    private let gate: StopTestGate
    private let lock = NSLock()
    private var calls = 0

    init(clock: StopTestClock, gate: StopTestGate) {
        self.clock = clock
        self.gate = gate
    }

    var callCount: Int { lock.withLock { calls } }

    func sleep(for interval: TimeInterval) async throws {
        lock.withLock { calls += 1 }
        await gate.enterAndWait()
        try Task.checkCancellation()
        clock.advance(by: interval)
    }
}

private final class StopRandomCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value: UInt8 = 1
    func bytes(count: Int) -> [UInt8] {
        lock.withLock {
            defer { value &+= 1 }
            return [UInt8](repeating: value, count: count)
        }
    }
}

private final class StopRandomSequence: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [UInt8]

    init(values: [UInt8]) { self.values = values }

    func bytes(count: Int) -> [UInt8] {
        lock.withLock {
            let value = values.isEmpty ? 0 : values.removeFirst()
            return [UInt8](repeating: value, count: count)
        }
    }
}

private actor StopTestGate {
    private var entered = false
    private var opened = false
    private var enterWaiters: [CheckedContinuation<Void, Never>] = []
    private var openWaiters: [CheckedContinuation<Void, Never>] = []

    func enterAndWait() async {
        entered = true
        enterWaiters.forEach { $0.resume() }
        enterWaiters.removeAll()
        guard !opened else { return }
        await withCheckedContinuation { openWaiters.append($0) }
    }

    func waitUntilEntered() async {
        guard !entered else { return }
        await withCheckedContinuation { enterWaiters.append($0) }
    }

    func open() {
        opened = true
        openWaiters.forEach { $0.resume() }
        openWaiters.removeAll()
    }
}

private final class StopKillCalls: @unchecked Sendable {
    struct Call { let pid: Int32; let signal: Int32 }
    private let lock = NSLock()
    private var calls: [Call] = []
    var values: [Call] { lock.withLock { calls } }
    func append(pid: Int32, signal: Int32) { lock.withLock { calls.append(Call(pid: pid, signal: signal)) } }
}

private final class StopAuditIntentProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var inserted = false

    var wasInserted: Bool { lock.withLock { inserted } }
    func markInserted() { lock.withLock { inserted = true } }
}

private func identity(_ pid: Int32, _ startTime: UInt64) -> ProcessIdentity {
    ProcessIdentity(pid: pid, startTime: startTime, uid: 501)
}

private func controlProcess(
    pid: Int32,
    parentPID: Int32,
    startTime: UInt64,
    group: Int32,
    role: StopProcessRole = .ordinary
) -> StopControlProcess {
    StopControlProcess(
        process: ProcessSnapshot(
            identity: identity(pid, startTime),
            parentPID: parentPID,
            resolvedExecutablePath: "/private/TAINT_EXECUTABLE",
            cwd: "/private/TAINT_CWD",
            cpuPercent: MachineCPUShare(percent: 1),
            residentBytes: 10,
            basename: "TAINT_COMMAND"
        ),
        processGroupID: group,
        role: role
    )
}

private func standardSnapshot(extraProcesses: [StopControlProcess] = []) -> StopControlSnapshot {
    StopControlSnapshot(
        processes: [
            controlProcess(pid: 100, parentPID: 50, startTime: 1000, group: 10, role: .agentSession),
            controlProcess(pid: 101, parentPID: 100, startTime: 1001, group: 10),
            controlProcess(pid: 102, parentPID: 100, startTime: 1002, group: 11),
            controlProcess(pid: 103, parentPID: 101, startTime: 1003, group: 10),
        ] + extraProcesses,
        protectedIdentities: [],
        callerProcessGroupID: 90
    )
}

/// The processes of the row still running, as each goes on its interrupt.
private final class RowLeft: @unchecked Sendable {
    private let lock = NSLock()
    private var pids: [Int32]

    init(_ pids: [Int32]) { self.pids = pids }

    func ending(_ pid: Int32) -> [Int32] {
        lock.withLock {
            pids.removeAll { $0 == pid }
            return pids
        }
    }
}

/// A process of the row `node ×3`: started at ten microseconds a pid, so
/// pid 200 at 2 000 µs.
private func rowIdentity(_ pid: Int32) -> ProcessIdentity {
    identity(pid, UInt64(pid) * 10)
}

private func rowNamed(_ pids: Int32...) -> [NamedProcess] {
    pids.map {
        NamedProcess(pid: $0, startedAt: Date(timeIntervalSince1970: Double($0) * 10 / 1_000_000))
    }
}

/// A shell (300) and the row of its three `node` in its process group, and a
/// child of 200 that is no part of the row. [stranger] puts another process on
/// pid 200, started long after.
private func rowSnapshot(row: [Int32] = [200, 201, 202], stranger: Bool = false) -> StopControlSnapshot {
    StopControlSnapshot(
        processes: [controlProcess(pid: 300, parentPID: 1, startTime: 3000, group: 30)]
            + row.map {
                controlProcess(pid: $0, parentPID: 300, startTime: UInt64($0) * 10, group: 30)
            }
            + [controlProcess(pid: 210, parentPID: 200, startTime: 2100, group: 30)]
            + (stranger
                ? [controlProcess(pid: 200, parentPID: 1, startTime: 9_000_000, group: 40)]
                : []),
        protectedIdentities: [],
        callerProcessGroupID: 90
    )
}

private func emptySnapshot() -> StopControlSnapshot {
    StopControlSnapshot(processes: [], protectedIdentities: [], callerProcessGroupID: 90)
}

private extension Data {
    init?(base64URLEncoded value: String) {
        var base64 = value.replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        self.init(base64Encoded: base64)
    }
}

private final class LockedWallClock: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Date

    init(_ value: Date) { stored = value }

    var value: Date {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
