import Foundation
import XCTest
@testable import SaqlumeCore

final class RuleEngineTests: XCTestCase {
    /// «has held … for over 15 min» is the threshold speaking, not the machine.
    /// The owner read it on an update half an hour in and asked what the fifteen
    /// meant: by then it had held for thirty, and the sentence still quoted the
    /// window it had crossed once. The rule cannot know how long — only the engine
    /// knows when the streak began — so the engine is what says it.
    func testAnUpdateSaysHowLongItHasHeldRatherThanTheWindowItCrossed() {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [DefaultRules.stuckProcess])
        var transitions: [RuleTransition] = []

        // The rule opens after fifteen minutes at `high`, then keeps reporting.
        for minute in stride(from: 0, through: 90, by: 5) {
            let at = base.addingTimeInterval(Double(minute) * 60)
            transitions += engine.evaluate(input: Self.stuckInput(at: at), at: at)
        }

        let opened = transitions.first { $0.kind == .opened }
        XCTAssertEqual(opened?.reason?.minutes, 15, "the first word is the window it crossed")
        let last = transitions.last
        XCTAssertEqual(last?.kind, .updated)
        XCTAssertEqual(last?.reason?.minutes, 90, "an update quoted the window, not the hold")
        // Hours past the hour: «for 90 min» is a number the reader has to divide.
        XCTAssertEqual(
            last?.message,
            "WindowServer has held 45% of a core without a break for 1 h 30 min"
        )
    }

    /// «Процесс больше не работает» — which process? The rule cannot say: by the
    /// time it notices, the process is gone from the list it reads, and all it has
    /// is an identity like `owner-24529-1788186472502631`. The engine still holds
    /// what the incident opened with, and that is where the name is.
    func testAnAllClearNamesTheProcessItIsAbout() {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [DefaultRules.stuckProcess])

        for minute in stride(from: 0, through: 20, by: 5) {
            let at = base.addingTimeInterval(Double(minute) * 60)
            _ = engine.evaluate(input: Self.stuckInput(at: at), at: at)
        }
        let gone = base.addingTimeInterval(25 * 60)
        let recovered = engine.evaluate(input: Self.emptyInput(at: gone), at: gone)

        XCTAssertEqual(recovered.map(\.kind), [.recovered])
        XCTAssertEqual(recovered.first?.reason?.program, "WindowServer")
        XCTAssertEqual(recovered.first?.message, "WindowServer is no longer running")
    }

    /// The wait subtracted from the opening dates a streak by the cycle that
    /// happened to look, not by the reading that started it. Cycles are five
    /// seconds apart on a working machine and minutes apart across a sleep, and
    /// the difference goes straight into what the owner is told the trouble lasted.
    func testAStreakIsDatedByItsFirstBadReadingRatherThanByTheWaitSubtracted() {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [DefaultRules.stuckProcess])

        _ = engine.evaluate(input: Self.stuckInput(at: base), at: base)
        let late = base.addingTimeInterval(1_200)
        let opened = engine.evaluate(input: Self.stuckInput(at: late), at: late)

        XCTAssertEqual(opened.map(\.kind), [.opened])
        XCTAssertEqual(opened.first?.heldSince, base)
        XCTAssertEqual(opened.first?.reason?.minutes, 20)
    }

    private static func emptyInput(at date: Date) -> RuleInput {
        stuckInput(at: date, candidates: [])
    }

    private static func stuckInput(
        at date: Date,
        candidates: [StuckProcessRuleInput]? = nil
    ) -> RuleInput {
        let candidates = candidates ?? [StuckProcessRuleInput(
            targetIdentity: "system-400-1776999000",
            programName: "WindowServer",
            origin: .system,
            cpuCores: CoreEquivalents(cores: 0.45),
            observedAt: date
        )]
        return RuleInput(
            host: try! HostSample(
                capturedAt: date,
                cpuPercent: MachineCPUShare(percent: 0),
                memoryUsedBytes: 0,
                memoryTotalBytes: 1,
                memoryPressure: .normal,
                thermalState: .nominal,
                diskFreeBytes: 20 * 1_073_741_824,
                diskFreePercent: 20
            ),
            swapGrowthBytesInLastFiveMinutes: nil,
            newProcessCountInLastTwoMinutes: nil,
            agents: [],
            stuckCandidates: candidates,
            sensitivities: ["stuck_process": .high]
        )
    }

    func testWatermarksForgetTargetsOlderThanTheRetentionWindow() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [RuleDoubles.withoutHold(DefaultRules.identicalDescendants)])
        _ = engine.evaluate(
            input: try agentInput(at: base, targets: [AgentRuleInput(
                targetIdentity: "run-old",
                cpuCores: CoreEquivalents(cores: 0),
                identicalDescendantCount: 1
            )]),
            at: base
        )
        let afterFirst = engine.watermarks.count

        let later = base.addingTimeInterval(RuleEngine.watermarkRetention + 1)
        _ = engine.evaluate(
            input: try agentInput(at: later, targets: [AgentRuleInput(
                targetIdentity: "run-new",
                cpuCores: CoreEquivalents(cores: 0),
                identicalDescendantCount: 1
            )]),
            at: later
        )

        XCTAssertEqual(afterFirst, 1)
        XCTAssertEqual(engine.watermarks.map(\.key.targetIdentity), ["run-new"])
    }

    /// Retention alone does not bound the map: a machine running many short agent
    /// runs inside one hour produces a watermark per run, and every evaluation walks
    /// what is there. The cap is the second bound.
    ///
    /// It takes hold at the start of an evaluation rather than as each watermark is
    /// written, so a cycle that exceeds it leaves the excess behind until the next
    /// one. What that buys is a map that stays level across cycles instead of
    /// climbing by one target after another.
    func testWatermarksStopClimbingOnceTheirCapIsReached() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [RuleDoubles.withoutHold(DefaultRules.identicalDescendants)])
        let burst = (0...RuleEngine.watermarkCapacity).map { index in
            AgentRuleInput(
                targetIdentity: "run-\(index)",
                cpuCores: CoreEquivalents(cores: 0),
                identicalDescendantCount: 1
            )
        }
        _ = engine.evaluate(input: try agentInput(at: base, targets: burst), at: base)
        let afterTheBurst = engine.watermarks.count

        var counts: [Int] = []
        for cycle in 1...3 {
            let at = base.addingTimeInterval(Double(cycle) * 5)
            _ = engine.evaluate(
                input: try agentInput(at: at, targets: [AgentRuleInput(
                    targetIdentity: "later-run-\(cycle)",
                    cpuCores: CoreEquivalents(cores: 0),
                    identicalDescendantCount: 1
                )]),
                at: at
            )
            counts.append(engine.watermarks.count)
        }

        XCTAssertEqual(afterTheBurst, RuleEngine.watermarkCapacity + 1)
        // Level, not climbing: each cycle is trimmed back to the cap before it
        // writes the one target it saw.
        XCTAssertEqual(counts, Array(repeating: RuleEngine.watermarkCapacity + 1, count: 3))
    }

    func testCPUIncidentOpensOnceUpdatesAndRecoversBelowHysteresis() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [DefaultRules.sustainedHostCPU])

        XCTAssertTrue(engine.evaluate(input: try input(at: base, cpu: 86), at: base).isEmpty)
        XCTAssertEqual(
            engine.evaluate(
                input: try input(at: base.addingTimeInterval(300), cpu: 87),
                at: base.addingTimeInterval(300)
            ).map(\.kind),
            [.opened]
        )
        let updated = engine.evaluate(
            input: try input(at: base.addingTimeInterval(360), cpu: 88),
            at: base.addingTimeInterval(360)
        )
        XCTAssertEqual(updated.map(\.kind), [.updated])

        let retainedByHysteresis = engine.evaluate(
            input: try input(at: base.addingTimeInterval(420), cpu: 80),
            at: base.addingTimeInterval(420)
        )
        XCTAssertEqual(retainedByHysteresis.map(\.kind), [.updated])

        let recovered = engine.evaluate(
            input: try input(at: base.addingTimeInterval(480), cpu: 70),
            at: base.addingTimeInterval(480)
        )
        XCTAssertEqual(recovered.map(\.kind), [.recovered])
        XCTAssertEqual(recovered.first?.incidentID, updated.first?.incidentID)
        XCTAssertEqual(recovered.first?.openedAt, base.addingTimeInterval(300))
    }

    func testSustainedDurationResetsWhenThresholdStopsQualifying() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [DefaultRules.sustainedHostCPU])

        XCTAssertTrue(engine.evaluate(input: try input(at: base, cpu: 86), at: base).isEmpty)
        XCTAssertTrue(
            engine.evaluate(
                input: try input(at: base.addingTimeInterval(300), cpu: 85),
                at: base.addingTimeInterval(300)
            ).isEmpty
        )
        XCTAssertTrue(
            engine.evaluate(
                input: try input(at: base.addingTimeInterval(301), cpu: 86),
                at: base.addingTimeInterval(301)
            ).isEmpty
        )
        XCTAssertEqual(
            engine.evaluate(
                input: try input(at: base.addingTimeInterval(601), cpu: 86),
                at: base.addingTimeInterval(601)
            ).map(\.kind),
            [.opened]
        )
    }

    func testProgressDuringPendingRestartsSuspectedLoopDuration() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [DefaultRules.suspectedLoop])

        XCTAssertTrue(engine.evaluate(
            input: try loopInput(
                at: base,
                lastProgressAt: base.addingTimeInterval(-1_200)
            ),
            at: base
        ).isEmpty)
        XCTAssertTrue(engine.evaluate(
            input: try loopInput(
                at: base.addingTimeInterval(240),
                lastProgressAt: base.addingTimeInterval(-1_100)
            ),
            at: base.addingTimeInterval(240)
        ).isEmpty)
        XCTAssertTrue(engine.evaluate(
            input: try loopInput(
                at: base.addingTimeInterval(300),
                lastProgressAt: base.addingTimeInterval(-1_100)
            ),
            at: base.addingTimeInterval(300)
        ).isEmpty)
        XCTAssertEqual(engine.evaluate(
            input: try loopInput(
                at: base.addingTimeInterval(540),
                lastProgressAt: base.addingTimeInterval(-1_100)
            ),
            at: base.addingTimeInterval(540)
        ).map(\.kind), [.opened])
    }

    func testMissingSuspectedLoopTargetClearsPendingDuration() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let lastProgressAt = base.addingTimeInterval(-1_200)
        let engine = RuleEngine(rules: [DefaultRules.suspectedLoop])

        XCTAssertTrue(engine.evaluate(
            input: try loopInput(at: base, lastProgressAt: lastProgressAt),
            at: base
        ).isEmpty)
        XCTAssertTrue(engine.evaluate(
            input: try agentInput(at: base.addingTimeInterval(60), targets: []),
            at: base.addingTimeInterval(60)
        ).isEmpty)

        XCTAssertTrue(engine.evaluate(
            input: try loopInput(
                at: base.addingTimeInterval(301),
                lastProgressAt: lastProgressAt
            ),
            at: base.addingTimeInterval(301)
        ).isEmpty)
        XCTAssertEqual(engine.evaluate(
            input: try loopInput(
                at: base.addingTimeInterval(601),
                lastProgressAt: lastProgressAt
            ),
            at: base.addingTimeInterval(601)
        ).map(\.kind), [.opened])
    }

    func testIncidentIdentityCombinesRuleAndTargetAndRemainsStable() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [RuleDoubles.withoutHold(DefaultRules.identicalDescendants)])

        let opened = engine.evaluate(
            input: try agentInput(at: base, targets: [
                AgentRuleInput(
                    targetIdentity: "agent-a",
                    cpuCores: CoreEquivalents(cores: 0),
                    identicalDescendantCount: 21
                )
            ]),
            at: base
        )
        let repeated = engine.evaluate(
            input: try agentInput(at: base.addingTimeInterval(1), targets: [
                AgentRuleInput(
                    targetIdentity: "agent-a",
                    cpuCores: CoreEquivalents(cores: 0),
                    identicalDescendantCount: 22
                ),
                AgentRuleInput(
                    targetIdentity: "agent-b",
                    cpuCores: CoreEquivalents(cores: 0),
                    identicalDescendantCount: 21
                ),
            ]),
            at: base.addingTimeInterval(1)
        )

        XCTAssertEqual(opened.map(\.kind), [.opened])
        XCTAssertEqual(repeated.map(\.kind), [.updated, .opened])
        XCTAssertEqual(opened[0].incidentID, repeated[0].incidentID)
        XCTAssertNotEqual(opened[0].incidentID, repeated[1].incidentID)
        XCTAssertEqual(repeated.map(\.targetIdentity), ["agent-a", "agent-b"])
    }

    func testCriticalEvidenceEscalatesImmediatelyAndUnknownDoesNotRecover() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [RuleDoubles.instantMemoryPressure])

        XCTAssertEqual(
            engine.evaluate(
                input: try input(at: base, memoryPressure: .warning),
                at: base
            ).map(\.kind),
            [.opened]
        )
        let escalation = engine.evaluate(
            input: try input(at: base.addingTimeInterval(1), memoryPressure: .critical),
            at: base.addingTimeInterval(1)
        )
        XCTAssertEqual(escalation.map(\.kind), [.escalated])
        XCTAssertEqual(escalation.first?.severity, .critical)
        XCTAssertTrue(
            engine.evaluate(
                input: try input(at: base.addingTimeInterval(2), memoryPressure: .unknown),
                at: base.addingTimeInterval(2)
            ).isEmpty
        )
        XCTAssertEqual(
            engine.evaluate(
                input: try input(at: base.addingTimeInterval(3), memoryPressure: .normal),
                at: base.addingTimeInterval(3)
            ).map(\.kind),
            [.recovered]
        )
    }

    func testRecoveryIsNeverEmittedBeforeAnIncidentOpens() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: DefaultRules.all)

        let transitions = engine.evaluate(input: try input(at: base), at: base)

        XCTAssertTrue(transitions.isEmpty)
    }

    func testOlderObservationCannotReopenAfterNewerRecovery() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [RuleDoubles.instantMemoryPressure])

        XCTAssertEqual(engine.evaluate(
            input: try input(at: base.addingTimeInterval(10), memoryPressure: .warning),
            at: base.addingTimeInterval(10)
        ).map(\.kind), [.opened])
        XCTAssertEqual(engine.evaluate(
            input: try input(at: base.addingTimeInterval(20), memoryPressure: .normal),
            at: base.addingTimeInterval(20)
        ).map(\.kind), [.recovered])

        XCTAssertTrue(engine.evaluate(
            input: try input(at: base.addingTimeInterval(15), memoryPressure: .warning),
            at: base.addingTimeInterval(15)
        ).isEmpty)
        XCTAssertEqual(engine.evaluate(
            input: try input(at: base.addingTimeInterval(21), memoryPressure: .warning),
            at: base.addingTimeInterval(21)
        ).map(\.kind), [.opened])
    }

    func testOlderObservationCannotRecoverBeforeOpenOrOverwriteSeverity() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [RuleDoubles.instantMemoryPressure])

        let opened = engine.evaluate(
            input: try input(at: base.addingTimeInterval(10), memoryPressure: .warning),
            at: base.addingTimeInterval(10)
        )
        XCTAssertEqual(opened.map(\.kind), [.opened])
        XCTAssertEqual(engine.evaluate(
            input: try input(at: base.addingTimeInterval(20), memoryPressure: .critical),
            at: base.addingTimeInterval(20)
        ).map(\.kind), [.escalated])

        XCTAssertTrue(engine.evaluate(
            input: try input(at: base.addingTimeInterval(5), memoryPressure: .normal),
            at: base.addingTimeInterval(5)
        ).isEmpty)
        let recovered = engine.evaluate(
            input: try input(at: base.addingTimeInterval(21), memoryPressure: .normal),
            at: base.addingTimeInterval(21)
        )

        XCTAssertEqual(recovered.map(\.kind), [.recovered])
        XCTAssertEqual(recovered.first?.severity, .critical)
        XCTAssertEqual(recovered.first?.openedAt, opened.first?.openedAt)
        XCTAssertGreaterThanOrEqual(
            try XCTUnwrap(recovered.first?.occurredAt),
            try XCTUnwrap(recovered.first?.openedAt)
        )
    }

    func testEqualTimestampUsesFirstObservationPerRuleAndTarget() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [
            RuleDoubles.instantMemoryPressure,
            RuleDoubles.instantThermalPressure,
        ])

        XCTAssertEqual(engine.evaluate(
            input: try input(
                at: base,
                memoryPressure: .warning,
                thermalState: .serious
            ),
            at: base
        ).map(\.kind), [.opened, .opened])
        XCTAssertTrue(engine.evaluate(
            input: try input(
                at: base,
                memoryPressure: .critical,
                thermalState: .critical
            ),
            at: base
        ).isEmpty)
        XCTAssertEqual(engine.evaluate(
            input: try input(
                at: base.addingTimeInterval(1),
                memoryPressure: .critical,
                thermalState: .critical
            ),
            at: base.addingTimeInterval(1)
        ).map(\.kind), [.escalated, .escalated])
    }

    func testWatermarksAreIndependentForTargetsWithinOneRule() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [RuleDoubles.withoutHold(DefaultRules.identicalDescendants)])

        XCTAssertEqual(engine.evaluate(
            input: try agentInput(at: base.addingTimeInterval(20), targets: [
                AgentRuleInput(
                    targetIdentity: "agent-a",
                    cpuCores: CoreEquivalents(cores: 0),
                    identicalDescendantCount: 21
                ),
            ]),
            at: base.addingTimeInterval(20)
        ).map(\.kind), [.opened])

        let mixedAge = engine.evaluate(
            input: try agentInput(at: base.addingTimeInterval(10), targets: [
                AgentRuleInput(
                    targetIdentity: "agent-a",
                    cpuCores: CoreEquivalents(cores: 0),
                    identicalDescendantCount: 0
                ),
                AgentRuleInput(
                    targetIdentity: "agent-b",
                    cpuCores: CoreEquivalents(cores: 0),
                    identicalDescendantCount: 21
                ),
            ]),
            at: base.addingTimeInterval(10)
        )

        XCTAssertEqual(mixedAge.map(\.kind), [.opened])
        XCTAssertEqual(mixedAge.map(\.targetIdentity), ["agent-b"])
        XCTAssertEqual(mixedAge.first?.occurredAt, base.addingTimeInterval(10))
    }

    func testNewerMissingTargetObservationRejectsDelayedReappearance() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [RuleDoubles.withoutHold(DefaultRules.identicalDescendants)])
        let present = AgentRuleInput(
            targetIdentity: "agent-a",
            cpuCores: CoreEquivalents(cores: 0),
            identicalDescendantCount: 21
        )

        XCTAssertEqual(engine.evaluate(
            input: try agentInput(at: base.addingTimeInterval(10), targets: [present]),
            at: base.addingTimeInterval(10)
        ).map(\.kind), [.opened])
        XCTAssertEqual(engine.evaluate(
            input: try agentInput(at: base.addingTimeInterval(20), targets: []),
            at: base.addingTimeInterval(20)
        ).map(\.kind), [.recovered])
        XCTAssertTrue(engine.evaluate(
            input: try agentInput(at: base.addingTimeInterval(30), targets: []),
            at: base.addingTimeInterval(30)
        ).isEmpty)

        XCTAssertTrue(engine.evaluate(
            input: try agentInput(at: base.addingTimeInterval(25), targets: [present]),
            at: base.addingTimeInterval(25)
        ).isEmpty)
    }

    // MARK: - Recovering

    /// An incident whose rule asks for a settling period does not recover the moment
    /// the condition clears: a value oscillating around a threshold would otherwise
    /// announce itself open and recovered every cycle.
    ///
    /// No rule Saqlume ships sets a recovery duration today, so this whole half of
    /// the state machine is reached only from here. It is written down so the first
    /// rule that turns it on inherits a settled meaning rather than one read off the
    /// implementation.
    func testAClearedIncidentWaitsOutItsRecoveryBeforeItIsCalledRecovered() throws {
        let rule = SettlingRule()
        let engine = RuleEngine(rules: [rule.definition])
        _ = try Self.observe(engine, reporting: rule, .triggered(.warning), at: 0)

        let onFirstClear = try Self.observe(engine, reporting: rule, .clear, at: 10)
        let stillSettling = try Self.observe(engine, reporting: rule, .clear, at: 40)
        let settled = try Self.observe(engine, reporting: rule, .clear, at: 70)

        XCTAssertEqual(onFirstClear.map(\.kind), [], "recovery was announced on sight")
        XCTAssertEqual(stillSettling.map(\.kind), [])
        XCTAssertEqual(settled.map(\.kind), [.recovered])
    }

    /// The settling period is a window, not a countdown that survives the condition
    /// coming back. A value that trips again mid-recovery is active again, and the
    /// next clear starts the wait from the beginning.
    func testAConditionThatComesBackMidRecoveryIsActiveAgainAndStartsTheWaitOver() throws {
        let rule = SettlingRule()
        let engine = RuleEngine(rules: [rule.definition])
        _ = try Self.observe(engine, reporting: rule, .triggered(.warning), at: 0)
        _ = try Self.observe(engine, reporting: rule, .clear, at: 10)

        let backAgain = try Self.observe(engine, reporting: rule, .triggered(.warning), at: 20)
        let clearedAgain = try Self.observe(engine, reporting: rule, .clear, at: 30)
        // Sixty seconds after the first clear, but only thirty after this one.
        let atTheOldDeadline = try Self.observe(engine, reporting: rule, .clear, at: 70)
        let atTheNewDeadline = try Self.observe(engine, reporting: rule, .clear, at: 90)

        XCTAssertEqual(backAgain.map(\.kind), [.updated])
        XCTAssertEqual(clearedAgain.map(\.kind), [])
        XCTAssertEqual(
            atTheOldDeadline.map(\.kind),
            [],
            "the recovery clock kept running through the condition coming back"
        )
        XCTAssertEqual(atTheNewDeadline.map(\.kind), [.recovered])
    }

    /// A cycle that could not measure the target says nothing about it. Counting
    /// that silence as part of the settling period would recover an incident on the
    /// strength of measurements nobody took.
    func testACycleThatMeasuredNothingNeitherAdvancesNorEndsARecovery() throws {
        let rule = SettlingRule()
        let engine = RuleEngine(rules: [rule.definition])
        _ = try Self.observe(engine, reporting: rule, .triggered(.warning), at: 0)
        _ = try Self.observe(engine, reporting: rule, .clear, at: 10)

        let unmeasured = try Self.observe(engine, reporting: rule, .unavailable, at: 70)
        let measured = try Self.observe(engine, reporting: rule, .clear, at: 71)

        XCTAssertEqual(unmeasured.map(\.kind), [])
        XCTAssertEqual(
            measured.map(\.kind),
            [.recovered],
            "the silent cycle reset a recovery that was already due"
        )
    }

    /// A rule of the kind none of the shipped ones are: a target that has to stay
    /// clear for a minute before the incident closes.
    ///
    /// The evaluator is handed measurements and decides for itself; these cases are
    /// about the phase machine rather than about any measurement, so the disposition
    /// is dictated through the box instead of being derived.
    private final class SettlingRule: @unchecked Sendable {
        private let lock = NSLock()
        private var disposition: RuleDisposition = .clear

        lazy var definition = RuleDefinition(
            id: "settling_target",
            duration: 0,
            recoveryDuration: 60,
            cooldown: 0
        ) { [self] _, dateOverride, _, _ in
            [RuleObservation(
                targetIdentity: "host",
                observedAt: dateOverride ?? Date(timeIntervalSince1970: 0),
                disposition: lock.withLock { disposition },
                reason: .hostCPUBusy,
                continuityToken: nil
            )]
        }

        func reports(_ next: RuleDisposition) {
            lock.withLock { disposition = next }
        }
    }

    private static func observe(
        _ engine: RuleEngine,
        reporting rule: SettlingRule,
        _ disposition: RuleDisposition,
        at seconds: TimeInterval
    ) throws -> [RuleTransition] {
        rule.reports(disposition)
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let at = base.addingTimeInterval(seconds)
        return engine.evaluate(
            input: RuleInput(
                host: try HostSample(
                    capturedAt: at,
                    cpuPercent: MachineCPUShare(percent: 0),
                    memoryUsedBytes: 0,
                    memoryTotalBytes: 1
                ),
                swapGrowthBytesInLastFiveMinutes: nil,
                newProcessCountInLastTwoMinutes: nil,
                agents: []
            ),
            at: at
        )
    }

    // MARK: - The wait an observation states

    /// A rule whose wait depends on what it just saw states that wait in the
    /// observation. Without this the engine would hold every target of the rule for
    /// the longest wait the rule can have, which for a dead session is an hour of
    /// silence about a process nobody is waiting for.
    func testAnObservationCanShortenTheWaitItsRuleWouldOtherwiseImpose() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let rule = HeldRule(duration: 3_600, hold: 10)
        let engine = RuleEngine(rules: [rule.definition])

        let onFirstSight = engine.evaluate(input: try input(at: base), at: base)
        let stillWaiting = engine.evaluate(
            input: try input(at: base.addingTimeInterval(9)),
            at: base.addingTimeInterval(9)
        )
        let afterTheShortWait = engine.evaluate(
            input: try input(at: base.addingTimeInterval(11)),
            at: base.addingTimeInterval(11)
        )

        XCTAssertTrue(onFirstSight.isEmpty)
        XCTAssertTrue(stillWaiting.isEmpty)
        XCTAssertEqual(afterTheShortWait.map(\.kind), [.opened])
    }

    /// The wait comes from the latest observation, not from the one that started the
    /// waiting. A session that goes quiet over a process already burning drops the
    /// wait from an hour to ten minutes, and the incident opens on the short one.
    func testTheWaitComesFromTheLatestObservationRatherThanTheOneThatStartedIt() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let rule = HeldRule(duration: 3_600, hold: 3_600)
        let engine = RuleEngine(rules: [rule.definition])
        _ = engine.evaluate(input: try input(at: base), at: base)

        rule.holds(for: 10)
        let afterTheWaitShortened = engine.evaluate(
            input: try input(at: base.addingTimeInterval(11)),
            at: base.addingTimeInterval(11)
        )

        XCTAssertEqual(afterTheWaitShortened.map(\.kind), [.opened])
    }

    /// A wait of zero opens on sight, wherever the zero came from. The engine reads
    /// one wait, not a rule's wait with an observation's wait beside it, so a rule
    /// that carries an hour and observes zero opens as readily as a rule that
    /// carries zero.
    ///
    /// No rule Saqlume ships states a zero wait today; it is written down so the
    /// first one that does inherits a settled meaning rather than one read off the
    /// implementation.
    func testAWaitOfZeroStatedByAnObservationOpensOnSight() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let rule = HeldRule(duration: 3_600, hold: 0)
        let engine = RuleEngine(rules: [rule.definition])

        let onFirstSight = engine.evaluate(input: try input(at: base), at: base)

        XCTAssertEqual(onFirstSight.map(\.kind), [.opened])
    }

    /// A rule of a kind none of the shipped ones are yet: its wait belongs to what it
    /// just saw, so it states the wait in every observation it makes.
    ///
    /// Built like `SettlingRule` and for the same reason: these cases are about the
    /// phase machine rather than about any measurement, so the wait is dictated
    /// through the box instead of being derived from a number in the input.
    private final class HeldRule: @unchecked Sendable {
        private let lock = NSLock()
        private var hold: TimeInterval?
        private let duration: TimeInterval

        init(duration: TimeInterval, hold: TimeInterval?) {
            self.duration = duration
            self.hold = hold
        }

        lazy var definition = RuleDefinition(
            id: "held_target",
            duration: duration,
            cooldown: 0
        ) { [self] _, dateOverride, _, _ in
            [RuleObservation(
                targetIdentity: "host",
                observedAt: dateOverride ?? Date(timeIntervalSince1970: 0),
                disposition: .triggered(.warning),
                reason: .hostCPUBusy,
                continuityToken: nil,
                hold: lock.withLock { hold }
            )]
        }

        func holds(for seconds: TimeInterval?) {
            lock.withLock { hold = seconds }
        }
    }

    private func input(
        at date: Date,
        cpu: Double = 0,
        memoryPressure: MemoryPressureLevel = .normal,
        thermalState: ThermalLevel = .nominal
    ) throws -> RuleInput {
        RuleInput(
            host: try HostSample(
                capturedAt: date,
                cpuPercent: MachineCPUShare(percent: cpu),
                memoryUsedBytes: 0,
                memoryTotalBytes: 1,
                memoryPressure: memoryPressure,
                thermalState: thermalState,
                diskFreeBytes: 20 * 1_073_741_824,
                diskFreePercent: 20
            ),
            swapGrowthBytesInLastFiveMinutes: nil,
            newProcessCountInLastTwoMinutes: nil,
            agents: []
        )
    }

    private func agentInput(at date: Date, targets: [AgentRuleInput]) throws -> RuleInput {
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
            agents: targets
        )
    }

    private func loopInput(at date: Date, lastProgressAt: Date) throws -> RuleInput {
        try agentInput(at: date, targets: [AgentRuleInput(
            targetIdentity: "agent-a",
            cpuCores: CoreEquivalents(cores: 1.5),
            identicalDescendantCount: 0,
            hookProgress: HookProgressEvidence(
                lastProgressAt: lastProgressAt,
                observedAt: date
            )
        )])
    }
}
