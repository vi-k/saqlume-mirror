import Foundation
import XCTest
@testable import SaqlumeCore

final class DefaultRulesTests: XCTestCase {
    func testHostRulesStillFireWhenTheProcessScanDidNotRun() throws {
        let date = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: DefaultRules.all)
        let unscanned = RuleInput(
            host: try HostSample(
                capturedAt: date,
                cpuPercent: MachineCPUShare(percent: 0),
                memoryUsedBytes: 0,
                memoryTotalBytes: 1,
                memoryPressure: .critical,
                diskFreeBytes: 1,
                diskFreePercent: 1
            ),
            swapGrowthBytesInLastFiveMinutes: nil,
            newProcessCountInLastTwoMinutes: nil,
            agents: nil,
            // Unnamed: the census walks the scan, and there was none.
            ptyPool: PtyPoolRuleInput(pool: PtyPool(used: 500, limit: 511), holders: nil)
        )

        let transitions = engine.evaluate(input: unscanned, at: date)

        let rules = Set(transitions.map(\.ruleID))
        XCTAssertTrue(rules.contains("memory_pressure"), "\(rules)")
        XCTAssertTrue(rules.contains("low_disk_space"), "\(rules)")
        XCTAssertTrue(rules.contains("pty_pool_low"), "\(rules)")
        XCTAssertFalse(rules.contains("identical_descendants"))
        XCTAssertFalse(rules.contains("suspected_loop"))
    }

    /// Memory pressure and thermal state are the two rules with neither a band nor a
    /// hold before opening, so a machine sitting on the boundary used to send the
    /// owner an alert and an all-clear every five seconds. The recovery window makes
    /// the flapping one incident; only a full minute of quiet closes it.
    func testAFlappingDiscreteConditionIsOneIncidentRatherThanAPairEveryCycle() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [DefaultRules.memoryPressure])

        var kinds: [RuleTransitionKind] = []
        for step in 0..<12 {
            let at = base.addingTimeInterval(Double(step) * 5)
            kinds += engine.evaluate(
                input: try input(at: at, memoryPressure: step.isMultiple(of: 2) ? .warning : .normal),
                at: at
            ).map(\.kind)
        }

        XCTAssertEqual(kinds.filter { $0 == .opened }.count, 1, "\(kinds)")
        XCTAssertEqual(kinds.filter { $0 == .recovered }.count, 0, "\(kinds)")

        // A full minute of quiet, and only then the all-clear.
        let quiet = base.addingTimeInterval(60)
        XCTAssertTrue(engine.evaluate(input: try input(at: quiet), at: quiet).isEmpty)
        let settled = base.addingTimeInterval(121)
        XCTAssertEqual(
            engine.evaluate(input: try input(at: settled), at: settled).map(\.kind),
            [.recovered]
        )
    }

    func testDefaultThresholdsAreStrictAndOpenAtTheirRequiredDuration() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let gibibyte = UInt64(1_073_741_824)
        let cases: [ThresholdCase] = [
            ThresholdCase(
                name: "host CPU",
                rule: DefaultRules.sustainedHostCPU,
                duration: 300,
                nonQualifying: { date in try self.input(at: date, cpuPercent: MachineCPUShare(percent: 85)) },
                qualifying: { date in try self.input(at: date, cpuPercent: MachineCPUShare(percent: 85.01)) }
            ),
            ThresholdCase(
                name: "memory pressure",
                rule: DefaultRules.memoryPressure,
                duration: 0,
                nonQualifying: { date in try self.input(at: date, memoryPressure: .normal) },
                qualifying: { date in try self.input(at: date, memoryPressure: .warning) }
            ),
            ThresholdCase(
                name: "swap growth",
                rule: DefaultRules.swapGrowth,
                duration: 0,
                nonQualifying: { date in
                    try self.input(
                        at: date,
                        memoryPressure: .warning,
                        swapGrowthBytesInLastFiveMinutes: gibibyte
                    )
                },
                qualifying: { date in
                    try self.input(
                        at: date,
                        memoryPressure: .warning,
                        swapGrowthBytesInLastFiveMinutes: gibibyte + 1
                    )
                }
            ),
            ThresholdCase(
                name: "thermal pressure",
                rule: DefaultRules.thermalPressure,
                duration: 0,
                nonQualifying: { date in try self.input(at: date, thermalState: .fair) },
                qualifying: { date in try self.input(at: date, thermalState: .serious) }
            ),
            ThresholdCase(
                // Linux without thermal zones (task 109): no reading is no strain.
                name: "thermal pressure without a reading",
                rule: DefaultRules.thermalPressure,
                duration: 0,
                nonQualifying: { date in try self.input(at: date, thermalState: .unknown) },
                qualifying: { date in try self.input(at: date, thermalState: .serious) }
            ),
            ThresholdCase(
                name: "new process burst",
                rule: DefaultRules.processBurst,
                duration: 300,
                nonQualifying: { date in
                    try self.input(at: date, newProcessCountInLastTwoMinutes: 60)
                },
                qualifying: { date in
                    try self.input(at: date, newProcessCountInLastTwoMinutes: 61)
                }
            ),
            ThresholdCase(
                name: "identical descendants",
                rule: DefaultRules.identicalDescendants,
                duration: 300,
                nonQualifying: { date in
                    try self.input(
                        at: date,
                        agents: [AgentRuleInput(
                            targetIdentity: "agent-a",
                            cpuCores: CoreEquivalents(cores: 0),
                            identicalDescendantCount: 20
                        )]
                    )
                },
                qualifying: { date in
                    try self.input(
                        at: date,
                        agents: [AgentRuleInput(
                            targetIdentity: "agent-a",
                            cpuCores: CoreEquivalents(cores: 0),
                            identicalDescendantCount: 21
                        )]
                    )
                }
            ),
            ThresholdCase(
                name: "suspected loop",
                rule: DefaultRules.suspectedLoop,
                duration: 300,
                nonQualifying: { date in
                    try self.input(
                        at: date,
                        agents: [AgentRuleInput(
                            targetIdentity: "agent-a",
                            cpuCores: CoreEquivalents(cores: 1),
                            identicalDescendantCount: 0,
                            hookProgress: HookProgressEvidence(
                                lastProgressAt: base.addingTimeInterval(-600),
                                observedAt: date
                            )
                        )]
                    )
                },
                qualifying: { date in
                    try self.input(
                        at: date,
                        agents: [AgentRuleInput(
                            targetIdentity: "agent-a",
                            cpuCores: CoreEquivalents(cores: 1.01),
                            identicalDescendantCount: 0,
                            hookProgress: HookProgressEvidence(
                                lastProgressAt: base.addingTimeInterval(-600),
                                observedAt: date
                            )
                        )]
                    )
                }
            ),
            ThresholdCase(
                name: "low disk space",
                rule: DefaultRules.lowDiskSpace,
                duration: 0,
                nonQualifying: { date in
                    try self.input(
                        at: date,
                        diskFreeBytes: gibibyte * 10,
                        diskFreePercent: 10
                    )
                },
                qualifying: { date in
                    try self.input(
                        at: date,
                        diskFreeBytes: gibibyte * 10 - 1,
                        diskFreePercent: 50
                    )
                }
            ),
        ]

        for item in cases {
            let nonQualifyingEngine = RuleEngine(rules: [item.rule])
            XCTAssertTrue(
                nonQualifyingEngine.evaluate(
                    input: try item.nonQualifying(base),
                    at: base
                ).isEmpty,
                item.name
            )
            XCTAssertTrue(
                nonQualifyingEngine.evaluate(
                    input: try item.nonQualifying(base.addingTimeInterval(item.duration)),
                    at: base.addingTimeInterval(item.duration)
                ).isEmpty,
                item.name
            )

            let qualifyingEngine = RuleEngine(rules: [item.rule])
            let first = qualifyingEngine.evaluate(
                input: try item.qualifying(base),
                at: base
            )
            let transitions = item.duration == 0
                ? first
                : qualifyingEngine.evaluate(
                    input: try item.qualifying(base.addingTimeInterval(item.duration)),
                    at: base.addingTimeInterval(item.duration)
                )

            XCTAssertEqual(transitions.map(\.kind), [.opened], item.name)
            XCTAssertEqual(transitions.first?.severity, .warning, item.name)
        }
    }

    func testCriticalMemoryThermalAndDiskEvidenceEscalatesImmediately() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let gibibyte = UInt64(1_073_741_824)
        let cases: [(RuleDefinition, RuleInput, RuleInput)] = [
            (
                DefaultRules.memoryPressure,
                try input(at: base, memoryPressure: .warning),
                try input(at: base.addingTimeInterval(1), memoryPressure: .critical)
            ),
            (
                DefaultRules.thermalPressure,
                try input(at: base, thermalState: .serious),
                try input(at: base.addingTimeInterval(1), thermalState: .critical)
            ),
            (
                DefaultRules.lowDiskSpace,
                try input(
                    at: base,
                    diskFreeBytes: gibibyte * 10 - 1,
                    diskFreePercent: 50
                ),
                try input(
                    at: base.addingTimeInterval(1),
                    diskFreeBytes: gibibyte * 3 - 1,
                    diskFreePercent: 50
                )
            ),
        ]

        for (rule, warning, critical) in cases {
            let engine = RuleEngine(rules: [rule])
            XCTAssertEqual(engine.evaluate(input: warning, at: base).map(\.kind), [.opened])
            let escalation = engine.evaluate(
                input: critical,
                at: base.addingTimeInterval(1)
            )
            XCTAssertEqual(escalation.map(\.kind), [.escalated])
            XCTAssertEqual(escalation.first?.severity, .critical)
        }
    }

    func testDiskCriticalBoundaryIsStrict() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let gibibyte = UInt64(1_073_741_824)
        let engine = RuleEngine(rules: [DefaultRules.lowDiskSpace])

        XCTAssertEqual(
            engine.evaluate(
                input: try input(
                    at: base,
                    diskFreeBytes: gibibyte * 10 - 1,
                    diskFreePercent: 50
                ),
                at: base
            ).map(\.kind),
            [.opened]
        )
        let exactCriticalBoundary = engine.evaluate(
            input: try input(
                at: base.addingTimeInterval(1),
                diskFreeBytes: gibibyte * 3,
                diskFreePercent: 3
            ),
            at: base.addingTimeInterval(1)
        )
        XCTAssertEqual(exactCriticalBoundary.map(\.kind), [.updated])
        XCTAssertEqual(exactCriticalBoundary.first?.severity, .warning)

        let belowCriticalBoundary = engine.evaluate(
            input: try input(
                at: base.addingTimeInterval(2),
                diskFreeBytes: gibibyte * 3,
                diskFreePercent: 2.99
            ),
            at: base.addingTimeInterval(2)
        )
        XCTAssertEqual(belowCriticalBoundary.map(\.kind), [.escalated])
        XCTAssertEqual(belowCriticalBoundary.first?.severity, .critical)
    }

    func testUnknownMemoryPressureDoesNotOpenOrRecoverIncident() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [DefaultRules.memoryPressure])

        XCTAssertTrue(
            engine.evaluate(
                input: try input(at: base, memoryPressure: .unknown),
                at: base
            ).isEmpty
        )
        XCTAssertEqual(
            engine.evaluate(
                input: try input(at: base.addingTimeInterval(1), memoryPressure: .warning),
                at: base.addingTimeInterval(1)
            ).map(\.kind),
            [.opened]
        )
        XCTAssertTrue(
            engine.evaluate(
                input: try input(at: base.addingTimeInterval(2), memoryPressure: .unknown),
                at: base.addingTimeInterval(2)
            ).isEmpty
        )
        // Pressure gone starts the recovery window rather than closing the incident;
        // the all-clear is owed a minute of quiet.
        XCTAssertTrue(
            engine.evaluate(
                input: try input(at: base.addingTimeInterval(3), memoryPressure: .normal),
                at: base.addingTimeInterval(3)
            ).isEmpty
        )
        XCTAssertEqual(
            engine.evaluate(
                input: try input(at: base.addingTimeInterval(64), memoryPressure: .normal),
                at: base.addingTimeInterval(64)
            ).map(\.kind),
            [.recovered]
        )
    }

    func testSuspectedLoopRequiresKnownFreshHookEvidence() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let evidenceCases: [HookProgressEvidence?] = [
            nil,
            HookProgressEvidence(lastProgressAt: nil, observedAt: base),
            HookProgressEvidence(
                lastProgressAt: base.addingTimeInterval(-600),
                observedAt: base.addingTimeInterval(-31)
            ),
        ]

        for evidence in evidenceCases {
            let engine = RuleEngine(rules: [DefaultRules.suspectedLoop])
            for offset in [0.0, 300.0] {
                let date = base.addingTimeInterval(offset)
                let input = try input(
                    at: date,
                    agents: [AgentRuleInput(
                        targetIdentity: "agent-a",
                        cpuCores: CoreEquivalents(cores: 2),
                        identicalDescendantCount: 0,
                        hookProgress: evidence.map {
                            HookProgressEvidence(
                                lastProgressAt: $0.lastProgressAt,
                                observedAt: $0.observedAt.addingTimeInterval(offset)
                            )
                        }
                    )]
                )
                XCTAssertTrue(engine.evaluate(input: input, at: date).isEmpty)
            }
        }
    }

    /// Proves each rule opens when handed its qualifying input directly. It says
    /// nothing about whether the daemon ever builds such an input — that is the
    /// vertical slice in `LiveHelperDaemonTelegramTests`, and reading the two as one
    /// claim is what let two rules stay dead behind a green suite.
    func testEveryRuleOpensWhenHandedItsQualifyingInput() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let gibibyte = UInt64(1_073_741_824)
        let engine = RuleEngine(rules: DefaultRules.all)

        // The lid is shut, the hold stands, and the charge is walking towards the
        // mark it is dropped at. The charger has just gone in too — under a shut
        // lid that is the hold's seventy-second notice, and a charger that is in
        // without charging is an ordinary state.
        let shutAndHeld = LidHoldRuleInput(
            isHoldingLid: true,
            refusal: nil,
            lidIsClosed: true,
            battery: BatteryReading(percent: 24, isCharging: false, isOnWallPower: true),
            closedLidFor: 600,
            lidTimeLimit: nil,
            wallPowerJustAttached: true
        )

        func qualifyingInput(
            at date: Date,
            lidHold: LidHoldRuleInput = shutAndHeld
        ) throws -> RuleInput {
            try input(
                at: date,
                cpuPercent: MachineCPUShare(percent: 90),
                memoryPressure: .warning,
                swapGrowthBytesInLastFiveMinutes: gibibyte + 1,
                thermalState: .serious,
                diskFreeBytes: gibibyte * 9,
                diskFreePercent: 50,
                newProcessCountInLastTwoMinutes: 61,
                agents: [AgentRuleInput(
                    targetIdentity: "agent-a",
                    cpuCores: CoreEquivalents(cores: 1.5),
                    identicalDescendantCount: 21,
                    hookProgress: HookProgressEvidence(
                        lastProgressAt: base.addingTimeInterval(-600),
                        observedAt: date
                    )
                )],
                descendants: [descendant(cores: 1.5, presence: .gone, at: date)],
                stuckCandidates: [stuckProcess(cores: 1.5, at: date)],
                lidHold: lidHold,
                // And the names have stopped resolving, which with the shut lid
                // above is the whole of what happened on 2026-09-07.
                hasNameService: false,
                // And the pseudo-terminals are nearly gone, which is what
                // happened on 2026-11-03.
                ptyPool: PtyPoolRuleInput(pool: PtyPool(used: 450, limit: 511), holders: nil),
                // And the Mac slept through the middle of it with the hold
                // standing, which is what happened two days later.
                sleepGap: SleepGapRuleInput(
                    seconds: 840,
                    holdWasStanding: true,
                    kernelBlamedTheLid: true
                ),
                // And the helper itself stood still for eleven minutes, which
                // is what happened on 2026-11-04.
                helperStall: HelperStallRuleInput(seconds: 698, battery: nil),
                // And Low Power Mode is on, which the owner thought it was.
                lowPowerMode: true,
                // And a week of Claude is at 92%, as the book of calls has it.
                limits: LimitStandings(standing: [.init(
                    target: "claude/seven_day",
                    severity: .warning,
                    since: base,
                    fact: LimitFact(.limitLow(.sevenDay, of: "Claude", until: nil), used: 92),
                    moved: true
                )])
            )
        }

        let immediate = engine.evaluate(input: try qualifyingInput(at: base), at: base)
        let sustained = engine.evaluate(
            input: try qualifyingInput(at: base.addingTimeInterval(300)),
            at: base.addingTimeInterval(300)
        )
        // A third pass, because the longest wait any rule imposes on a qualifying
        // input is now ten minutes rather than five: a process whose session has
        // ended is held that long before it is called forgotten.
        let held = engine.evaluate(
            input: try qualifyingInput(at: base.addingTimeInterval(600)),
            at: base.addingTimeInterval(600)
        )
        // And a fourth, because the longest wait is now half an hour: a process is
        // not called stuck until it has held the same load that long without a break.
        let steady = engine.evaluate(
            input: try qualifyingInput(at: base.addingTimeInterval(1_801)),
            at: base.addingTimeInterval(1_801)
        )
        // And a fifth with the lid up and the charger out at 9 %: the low
        // charge is the one rule the shut lid above keeps quiet, because
        // under it the charge is the hold's to speak about.
        let unplugged = engine.evaluate(
            input: try qualifyingInput(
                at: base.addingTimeInterval(1_806),
                lidHold: LidHoldRuleInput(
                    isHoldingLid: true,
                    refusal: nil,
                    lidIsClosed: false,
                    battery: BatteryReading(percent: 9, isCharging: false, isOnWallPower: false),
                    closedLidFor: nil,
                    lidTimeLimit: nil
                )
            ),
            at: base.addingTimeInterval(1_806)
        )
        let openedRuleIDs = Set((immediate + sustained + held + steady + unplugged)
            .filter { $0.kind == .opened }
            .map(\.ruleID))

        XCTAssertEqual(openedRuleIDs, Set(DefaultRules.all.map(\.id)))
        XCTAssertEqual(openedRuleIDs.count, 19)
    }

    // MARK: - Forgotten descendant

    /// The night this rule exists for: the session that started the process is gone,
    /// nobody is waiting for its output, and it burns a core and a half. Ten minutes,
    /// not seventeen hours.
    func testAProcessOutlivingItsSessionIsHeldForTheShortWait() throws {
        let date = Date(timeIntervalSince1970: 1_777_000_000)
        let observations = DefaultRules.forgottenDescendant.evaluator(
            try input(at: date, descendants: [descendant(cores: 1.5, presence: .gone, at: date)]),
            nil,
            [:],
            .medium
        )

        XCTAssertEqual(observations.count, 1)
        XCTAssertEqual(observations.first?.hold, 600)
        XCTAssertEqual(observations.first?.disposition, .triggered(.warning))
    }

    /// The same process, the same load, two different waits: what changes is whether
    /// anybody is still reading its output. A session reporting progress buys it an
    /// hour; five minutes of silence from that session drops the wait to ten minutes.
    func testTheWaitDependsOnWhetherTheSessionIsStillWatching() throws {
        let date = Date(timeIntervalSince1970: 1_777_000_000)

        func hold(lastProgress seconds: TimeInterval) throws -> TimeInterval? {
            DefaultRules.forgottenDescendant.evaluator(
                try input(at: date, descendants: [descendant(
                    cores: 1.5,
                    presence: .present,
                    lastProgressAt: date.addingTimeInterval(-seconds),
                    at: date
                )]),
                nil,
                [:],
                .medium
            ).first?.hold
        }

        XCTAssertEqual(try hold(lastProgress: 10), 3_600)
        XCTAssertEqual(try hold(lastProgress: 400), 600)
    }

    /// A process under the band is not this rule's business, whatever its session is
    /// doing. Only a process already reported is held on by the lower mark, which is
    /// what stops a load wandering around one number opening and closing an incident
    /// every cycle.
    func testALoadUnderTheBandIsClearAndOneInsideItHoldsAnOpenIncident() throws {
        let date = Date(timeIntervalSince1970: 1_777_000_000)

        func disposition(cores: Double, phases: [String: RulePhase]) throws -> RuleDisposition? {
            DefaultRules.forgottenDescendant.evaluator(
                try input(at: date, descendants: [descendant(cores: cores, presence: .gone, at: date)]),
                nil,
                phases,
                .medium
            ).first?.disposition
        }

        XCTAssertEqual(try disposition(cores: 0.4, phases: [:]), .clear)
        XCTAssertEqual(try disposition(cores: 0.6, phases: [:]), .clear)
        XCTAssertEqual(
            try disposition(cores: 0.6, phases: ["4242-1777000000": .active]),
            .retained
        )
    }

    /// A forgotten process is done being forgotten when it exits, and the incident
    /// has to close on that: nothing else will ever report on it again.
    func testAProcessThatIsNoLongerRunningIsCalledRecovered() throws {
        let date = Date(timeIntervalSince1970: 1_777_000_000)

        let observations = DefaultRules.forgottenDescendant.evaluator(
            try input(at: date, descendants: []),
            nil,
            ["4242-1777000000": .active],
            .medium
        )

        XCTAssertEqual(observations.map(\.targetIdentity), ["4242-1777000000"])
        XCTAssertEqual(observations.first?.disposition, .clear)
    }

    /// A cycle whose process scan failed knows nothing about anybody's descendants,
    /// which is not the same as knowing there are none. Reading it as none would
    /// close every open incident of this rule on a failed scan.
    func testACycleWithoutAProcessScanSaysNothingAboutDescendants() throws {
        let date = Date(timeIntervalSince1970: 1_777_000_000)

        let observations = DefaultRules.forgottenDescendant.evaluator(
            try input(at: date, descendants: nil),
            nil,
            ["4242-1777000000": .active],
            .medium
        )

        XCTAssertTrue(observations.isEmpty)
    }

    /// The setting reaches this rule like it reaches every other one: off means the
    /// rule is never evaluated, and the same input that opens an incident at medium
    /// opens nothing at all.
    func testTurningTheForgottenDescendantRuleOffSilencesIt() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)

        func transitions(at sensitivity: RuleSensitivity) throws -> [RuleTransitionKind] {
            let engine = RuleEngine(rules: [DefaultRules.forgottenDescendant])
            var kinds: [RuleTransitionKind] = []
            for offset in [0.0, 601.0] {
                let date = base.addingTimeInterval(offset)
                let carried = RuleInput(
                    host: try input(at: date).host,
                    swapGrowthBytesInLastFiveMinutes: nil,
                    newProcessCountInLastTwoMinutes: nil,
                    agents: [],
                    descendants: [descendant(cores: 1.5, presence: .gone, at: date)],
                    sensitivities: ["forgotten_descendant": sensitivity]
                )
                kinds += engine.evaluate(input: carried, at: date).map(\.kind)
            }
            return kinds
        }

        XCTAssertEqual(try transitions(at: .medium), [.opened])
        XCTAssertEqual(try transitions(at: .off), [])
    }

    // MARK: - Forgotten processes said together

    /// The picture of 2026-09-25: one session left two copies of one program
    /// burning, and the owner read two identical incidents. Now it is one, named
    /// by the copy that opened it, counting both and holding their sum.
    func testTwoCopiesLeftByOneSessionAreOneIncidentThatCountsThem() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [DefaultRules.forgottenDescendant])

        var said: [RuleTransition] = []
        for offset in [0.0, 601.0] {
            let date = base.addingTimeInterval(offset)
            said += engine.evaluate(input: try input(at: date, descendants: [43, 44].map {
                descendant(pid: $0, cores: 1, presence: .gone, at: date)
            }), at: date)
        }

        XCTAssertEqual(said.map(\.kind), [.opened])
        XCTAssertEqual(said.first?.targetIdentity, "43-1777000000")
        XCTAssertEqual(
            said.first?.message,
            "dart ×2 in probe have been holding 200% of a core for 10 min; the session has ended"
        )
        XCTAssertEqual(said.first?.openedMeasurements, said.first?.measurements)
    }

    /// Each copy still waits for itself: a second one that appears later joins
    /// only once its own wait is served, and the incident says it as an update
    /// rather than a second alarm. The first one leaving is not an all-clear
    /// either — the incident keeps its name and closes with the last copy.
    func testACopyJoinsAfterItsOwnWaitAndOnlyTheLastOneLeavingClosesIt() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [DefaultRules.forgottenDescendant])

        func cycle(_ offset: TimeInterval, _ pids: [Int32]) throws -> [RuleTransition] {
            let date = base.addingTimeInterval(offset)
            return engine.evaluate(input: try input(at: date, descendants: pids.map {
                descendant(pid: $0, cores: 1.5, presence: .gone, at: date)
            }), at: date)
        }

        _ = try cycle(0, [43])
        _ = try cycle(300, [43, 44])
        let first = try cycle(601, [43, 44])
        XCTAssertEqual(first.map(\.kind), [.opened])
        XCTAssertEqual(
            first.first?.message,
            "dart in probe has been holding 150% of a core for 10 min; the session has ended",
            "a group of one reads exactly as the process alone did"
        )
        XCTAssertEqual(first.first?.measurements.map(\.subject), [.descendantCPU])

        let joined = try cycle(901, [43, 44])
        XCTAssertEqual(joined.map(\.kind), [.updated])
        XCTAssertEqual(joined.first?.incidentID, first.first?.incidentID)
        XCTAssertEqual(
            joined.first?.message,
            "dart ×2 in probe have been holding 300% of a core for 15 min; the session has ended"
        )

        let firstLeft = try cycle(1_000, [44])
        XCTAssertEqual(firstLeft.map(\.kind), [.updated])
        XCTAssertEqual(firstLeft.first?.incidentID, first.first?.incidentID)
        XCTAssertEqual(
            firstLeft.first?.message,
            "dart in probe has been holding 150% of a core for 17 min; the session has ended",
            "the trouble began with the first copy, whoever is left burning"
        )

        let closed = try cycle(1_100, [])
        XCTAssertEqual(closed.map(\.kind), [.recovered])
        XCTAssertEqual(closed.first?.incidentID, first.first?.incidentID)
        XCTAssertEqual(closed.first?.message, "dart is no longer running")
    }

    /// Only the same program, from the same session, in the same directory is one
    /// incident — the directory by the owner's word: the sentence names one, and
    /// the tests of two packages are two different things left running.
    func testCopiesDifferingInProgramSessionOrDirectoryAreSeparateIncidents() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [DefaultRules.forgottenDescendant])

        var said: [RuleTransition] = []
        for offset in [0.0, 601.0] {
            let date = base.addingTimeInterval(offset)
            said += engine.evaluate(input: try input(at: date, descendants: [
                descendant(pid: 41, cores: 1, presence: .gone, at: date),
                descendant(pid: 42, programName: "node", cores: 1, presence: .gone, at: date),
                descendant(pid: 43, directoryName: "core", cores: 1, presence: .gone, at: date),
                descendant(pid: 44, sessionID: "session-b", cores: 1, presence: .gone, at: date),
            ]), at: date)
        }

        XCTAssertEqual(said.map(\.kind), [.opened, .opened, .opened, .opened])
        XCTAssertEqual(
            Set(said.map(\.targetIdentity)),
            ["41-1777000000", "42-1777000000", "43-1777000000", "44-1777000000"]
        )
        XCTAssert(said.allSatisfy { !$0.message.contains("×") }, "\(said.map(\.message))")
    }

    /// The incidents table keeps one row per name. A group that closes and later
    /// gathers again is a new incident, named by the copy that opened it this
    /// time, so it does not overwrite the row of the last one.
    func testAGroupThatGathersAgainOpensANewIncident() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [DefaultRules.forgottenDescendant])

        func cycle(_ offset: TimeInterval, _ pids: [Int32]) throws -> [RuleTransition] {
            let date = base.addingTimeInterval(offset)
            return engine.evaluate(input: try input(at: date, descendants: pids.map {
                descendant(pid: $0, cores: 1, presence: .gone, at: date)
            }), at: date)
        }

        _ = try cycle(0, [43])
        let first = try cycle(601, [43])
        _ = try cycle(700, [])
        _ = try cycle(800, [44])
        let second = try cycle(1_401, [44])

        XCTAssertEqual(second.map(\.kind), [.opened])
        XCTAssertNotEqual(second.first?.incidentID, first.first?.incidentID)
        XCTAssertEqual(second.first?.targetIdentity, "44-1777000000")
    }

    /// A rule turned off says its all-clear once for what it had open, not once
    /// for every copy in it.
    func testTurningTheRuleOffClosesAGroupOnce() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [DefaultRules.forgottenDescendant])

        func cycle(
            _ offset: TimeInterval,
            _ sensitivity: RuleSensitivity = .medium
        ) throws -> [RuleTransition] {
            let date = base.addingTimeInterval(offset)
            return engine.evaluate(input: RuleInput(
                host: try input(at: date).host,
                swapGrowthBytesInLastFiveMinutes: nil,
                newProcessCountInLastTwoMinutes: nil,
                agents: [],
                descendants: [43, 44].map {
                    descendant(pid: $0, cores: 1, presence: .gone, at: date)
                },
                sensitivities: ["forgotten_descendant": sensitivity]
            ), at: date)
        }

        _ = try cycle(0)
        XCTAssertEqual(try cycle(601).map(\.kind), [.opened])
        let off = try cycle(700, .off)
        XCTAssertEqual(off.map(\.kind), [.recovered])
        XCTAssertEqual(off.first?.message, "This alert was turned off")
    }

    /// A cycle whose writing failed is prepared again; if preparing it had moved
    /// the groups, the retry would read an incident already open and say an
    /// update where the owner has not yet been told anything.
    func testAPreparedCycleThatIsNeverCommittedLeavesTheGroupsAlone() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [DefaultRules.forgottenDescendant])
        func carried(_ date: Date) throws -> RuleInput {
            try input(at: date, descendants: [43, 44].map {
                descendant(pid: $0, cores: 1, presence: .gone, at: date)
            })
        }

        _ = engine.evaluate(input: try carried(base), at: base)
        let opening = base.addingTimeInterval(601)
        let abandoned = engine.prepare(
            input: try carried(opening),
            monotonicTime: opening.timeIntervalSinceReferenceDate
        )
        let retried = engine.prepare(
            input: try carried(opening),
            monotonicTime: opening.timeIntervalSinceReferenceDate
        )

        XCTAssertEqual(abandoned.transitions.map(\.kind), [.opened])
        XCTAssertEqual(retried.transitions.map(\.kind), [.opened])
    }

    // MARK: - Stuck process

    /// The rule states its own wait, because the wait is what the sensitivity moves:
    /// a quarter of a core for fifteen minutes and eight tenths for an hour are the
    /// same judgement made more or less readily.
    func testTheRuleStatesTheWaitOfTheSettingItIsRunningAt() throws {
        let date = Date(timeIntervalSince1970: 1_777_000_000)

        func hold(at sensitivity: RuleSensitivity.Active) throws -> TimeInterval? {
            DefaultRules.stuckProcess.evaluator(
                try input(at: date, stuckCandidates: [stuckProcess(cores: 1.0, at: date)]),
                nil,
                [:],
                RuleGrade(sensitivity)
            ).first?.hold
        }

        XCTAssertEqual(try hold(at: .low), 3_600)
        XCTAssertEqual(try hold(at: .medium), 1_800)
        XCTAssertEqual(try hold(at: .high), 900)
    }

    func testTheRuleReportsTheBandAndTheWaitItIsMeasuringBy() {
        XCTAssertEqual(DefaultRules.stuckProcess.thresholds(.medium, RuleSettings(Settings(sleepMode: .off))), [
            RuleThreshold(role: .opens, unit: .cores, number: 0.4),
            RuleThreshold(role: .holdsFor, unit: .seconds, number: 1_800),
        ])
        XCTAssertEqual(DefaultRules.stuckProcess.thresholds(.high, RuleSettings(Settings(sleepMode: .off))), [
            RuleThreshold(role: .opens, unit: .cores, number: 0.25),
            RuleThreshold(role: .holdsFor, unit: .seconds, number: 900),
        ])
    }

    /// The whole discrimination this rule rests on. A build takes eight cores and
    /// then waits on the disk; a browser surges and settles. Either would clear any
    /// band this rule could set, and neither holds it without a break — one reading
    /// below the mark starts the wait over.
    func testOneBreathBelowTheBandStartsTheWaitOver() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [DefaultRules.stuckProcess])

        func evaluate(cores: Double, at offset: TimeInterval) throws -> [RuleTransitionKind] {
            let date = base.addingTimeInterval(offset)
            return engine.evaluate(
                input: try input(at: date, stuckCandidates: [stuckProcess(cores: cores, at: date)]),
                at: date
            ).map(\.kind)
        }

        XCTAssertEqual(try evaluate(cores: 0.5, at: 0), [])
        XCTAssertEqual(try evaluate(cores: 0.5, at: 1_500), [])
        // The breath. Nothing is announced, and nothing is remembered.
        XCTAssertEqual(try evaluate(cores: 0.3, at: 1_600), [])
        XCTAssertEqual(
            try evaluate(cores: 0.5, at: 1_900),
            [],
            "the wait carried on across a reading below the band"
        )
        XCTAssertEqual(try evaluate(cores: 0.5, at: 3_500), [])
        XCTAssertEqual(try evaluate(cores: 0.5, at: 3_450 + 1_800), [.opened])
    }

    /// And the same load with no breath in it does open, at the wait the setting
    /// names. Without this case the one above would pass on a rule that never opens.
    func testALoadHeldWithoutABreathOpensAtTheStatedWait() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [DefaultRules.stuckProcess])

        func evaluate(at offset: TimeInterval) throws -> [RuleTransition] {
            let date = base.addingTimeInterval(offset)
            return engine.evaluate(
                input: try input(at: date, stuckCandidates: [stuckProcess(cores: 0.45, at: date)]),
                at: date
            )
        }

        XCTAssertEqual(try evaluate(at: 0).map(\.kind), [])
        XCTAssertEqual(try evaluate(at: 1_799).map(\.kind), [])
        let opened = try evaluate(at: 1_801)

        XCTAssertEqual(opened.map(\.kind), [.opened])
        XCTAssertEqual(
            opened.first?.message,
            "WindowServer has held 45% of a core without a break for 30 min"
        )
        XCTAssertEqual(opened.first?.measurements, [
            RuleMeasurement(subject: .processCPU, unit: .cores, number: 0.45),
        ])
    }

    /// The all-clear cannot be the alert with a smaller number in it.
    ///
    /// This rule's sentence asserts the condition — held, without a break, for over
    /// so long — and the reading that ends the incident is precisely the one that
    /// broke it. Repeating the sentence there sent the owner
    /// «WindowServer has held 0.24 cores without a break for over 15 min» as the
    /// all-clear, which is untrue in the very message saying it is over.
    func testTheAllClearSaysTheLoadDroppedRatherThanThatItHeld() throws {
        let date = Date(timeIntervalSince1970: 1_777_000_000)

        let observations = DefaultRules.stuckProcess.evaluator(
            try input(at: date, stuckCandidates: [stuckProcess(cores: 0.24, at: date)]),
            nil,
            ["system-400-1776999000": .active],
            .high
        )

        XCTAssertEqual(observations.first?.disposition, .clear)
        XCTAssertEqual(
            RulePhrasebook.sentence(
                try XCTUnwrap(observations.first?.reason),
                measurements: try XCTUnwrap(observations.first?.measurements),
                language: .en
            ),
            "WindowServer has dropped to 24% of a core"
        )
        // The number still travels as a fact, because the panel shows what an
        // incident measured in the units it shows thresholds in.
        XCTAssertEqual(observations.first?.measurements, [
            RuleMeasurement(subject: .processCPU, unit: .cores, number: 0.24),
        ])
    }

    /// A process that has gone cannot be stuck, and nothing else will ever report on
    /// it again — so the incident closes on its disappearance.
    func testAProcessThatEndedClosesItsStuckIncident() throws {
        let date = Date(timeIntervalSince1970: 1_777_000_000)

        let observations = DefaultRules.stuckProcess.evaluator(
            try input(at: date, stuckCandidates: []),
            nil,
            ["system-400-1776999000": .active],
            .medium
        )

        XCTAssertEqual(observations.map(\.targetIdentity), ["system-400-1776999000"])
        XCTAssertEqual(observations.first?.disposition, .clear)
    }

    func testACycleWithoutAProcessScanSaysNothingAboutStuckProcesses() throws {
        let date = Date(timeIntervalSince1970: 1_777_000_000)

        let observations = DefaultRules.stuckProcess.evaluator(
            try input(at: date, stuckCandidates: nil),
            nil,
            ["system-400-1776999000": .active],
            .medium
        )

        XCTAssertTrue(observations.isEmpty)
    }

    /// A rule reports why it spoke and stops spelling the sentence itself.
    ///
    /// The sentence has a language and the helper has two readers who do not share
    /// one; the reason and the facts are what both of them can build a sentence
    /// from. What the sentence quotes beyond the numbers — the program, the wait it
    /// names — travels in the reason, because a name is not a measurement and the
    /// panel renders measurements beside thresholds.
    func testARuleReportsAReasonRatherThanASentence() throws {
        let date = Date(timeIntervalSince1970: 1_777_000_000)

        let observations = DefaultRules.stuckProcess.evaluator(
            try input(at: date, stuckCandidates: [stuckProcess(cores: 0.45, at: date)]),
            nil,
            [:],
            .medium
        )

        let reason = try XCTUnwrap(observations.first?.reason)
        XCTAssertEqual(reason.code, .stuckProcessHolding)
        XCTAssertEqual(reason.program, "WindowServer")
        XCTAssertEqual(reason.minutes, 30)
    }

    /// The wait belongs to the reason, not to the sentence: the same rule says a
    /// different thing on the way down, and it is a different reason rather than
    /// the same one with a smaller number.
    func testTheAllClearCarriesItsOwnReason() throws {
        let date = Date(timeIntervalSince1970: 1_777_000_000)

        let observations = DefaultRules.stuckProcess.evaluator(
            try input(at: date, stuckCandidates: [stuckProcess(cores: 0.24, at: date)]),
            nil,
            ["system-400-1776999000": .active],
            .high
        )

        let reason = try XCTUnwrap(observations.first?.reason)
        XCTAssertEqual(reason.code, .stuckProcessReleased)
        XCTAssertEqual(reason.program, "WindowServer")
    }

    /// A process nobody is waiting for names who stopped waiting, and the caller
    /// that reads the reason can say so in its own language.
    func testAForgottenProcessCarriesWhoStoppedWaiting() throws {
        let date = Date(timeIntervalSince1970: 1_777_000_000)

        let observations = DefaultRules.forgottenDescendant.evaluator(
            try input(at: date, descendants: [descendant(cores: 1.5, presence: .gone, at: date)]),
            nil,
            [:],
            .medium
        )

        let reason = try XCTUnwrap(observations.first?.reason)
        XCTAssertEqual(reason.code, .forgottenDescendant)
        XCTAssertEqual(reason.watch, .ended)
    }

    /// Whose process it is, by the name the session's own row goes by. On
    /// 2026-09-25 three incidents about one session read «flutter_tester in app»
    /// and «Agent», and nothing in them said which of eight sessions to go to.
    func testAForgottenProcessNamesTheSessionItCameFrom() throws {
        let date = Date(timeIntervalSince1970: 1_777_000_000)

        let observations = DefaultRules.forgottenDescendant.evaluator(
            try input(at: date, descendants: [descendant(
                cores: 1.5,
                presence: .gone,
                sessionName: "kj",
                at: date
            )]),
            nil,
            [:],
            .medium
        )

        XCTAssertEqual(try XCTUnwrap(observations.first?.reason).session, "kj")
    }

    /// The two rules that accuse a session of its own load name it too: «Agent is
    /// using 202% of a core» does not say which one.
    func testARuleAccusingASessionNamesIt() throws {
        let date = Date(timeIntervalSince1970: 1_777_000_000)
        let agent = AgentRuleInput(
            targetIdentity: "agent-a",
            cpuCores: CoreEquivalents(cores: 2),
            identicalDescendantCount: 30,
            hookProgress: HookProgressEvidence(
                lastProgressAt: date.addingTimeInterval(-1_200),
                observedAt: date
            ),
            sessionName: "kj"
        )

        for rule in [DefaultRules.suspectedLoop, DefaultRules.identicalDescendants] {
            let reason = try XCTUnwrap(
                rule.evaluator(try input(at: date, agents: [agent]), nil, [:], .medium).first?.reason,
                rule.id
            )
            XCTAssertEqual(reason.session, "kj", rule.id)
        }
    }

    /// The all-clear cannot be the alert. `swap_growth` closed with «Swap grew by
    /// 2.4 GB in five minutes» — the sentence that opened it, sent under ✅ отбой,
    /// which is the same defect already fixed once for the stuck-process rule.
    ///
    /// This rule ends two ways and they are different news. Pressure returning to
    /// normal ends it whatever swap is doing, and then the growth number is beside
    /// the point; growth falling under the mark while pressure is still up is the
    /// other, and then the number is the news.
    func testTheAllClearSaysWhatEndedItRatherThanWhatOpenedIt() throws {
        let date = Date(timeIntervalSince1970: 1_777_000_000)

        let eased = DefaultRules.swapGrowth.evaluator(
            try input(
                at: date,
                memoryPressure: .normal,
                swapGrowthBytesInLastFiveMinutes: 2_576_980_377
            ),
            nil,
            [hostTargetIdentity: .active],
            .medium
        )
        XCTAssertEqual(eased.first?.disposition, .clear)
        XCTAssertEqual(eased.first?.reason.code, .swapPressureEased)

        let slowed = DefaultRules.swapGrowth.evaluator(
            try input(
                at: date,
                memoryPressure: .warning,
                swapGrowthBytesInLastFiveMinutes: 1_048_576
            ),
            nil,
            [hostTargetIdentity: .active],
            .medium
        )
        XCTAssertEqual(slowed.first?.disposition, .clear)
        XCTAssertEqual(slowed.first?.reason.code, .swapGrowthSlowed)
    }

    private let hostTargetIdentity = "host"

    private func stuckProcess(
        targetIdentity: String = "system-400-1776999000",
        programName: String = "WindowServer",
        origin: ProcessOrigin = .system,
        cores: Double,
        at date: Date
    ) -> StuckProcessRuleInput {
        StuckProcessRuleInput(
            targetIdentity: targetIdentity,
            programName: programName,
            origin: origin,
            cpuCores: CoreEquivalents(cores: cores),
            observedAt: date
        )
    }

    private func descendant(
        pid: Int32 = 4_242,
        startTime: UInt64 = 1_777_000_000,
        programName: String = "dart",
        directoryName: String? = "probe",
        sessionID: String = "session-a",
        cores: Double,
        presence: AgentSessionPresence,
        lastProgressAt: Date? = nil,
        sessionName: String? = nil,
        at date: Date
    ) -> DescendantRuleInput {
        DescendantRuleInput(
            targetIdentity: "\(pid)-\(startTime)",
            programName: programName,
            directoryName: directoryName,
            cpuCores: CoreEquivalents(cores: cores),
            sessionID: sessionID,
            sessionName: sessionName,
            sessionPresence: presence,
            hookProgress: lastProgressAt.map {
                HookProgressEvidence(lastProgressAt: $0, observedAt: date)
            },
            observedAt: date
        )
    }

    /// The swap pair of 2026-09-11. The growth — 1.2 GB of it — ran for seventeen
    /// seconds under normal pressure, where this rule may not speak; pressure
    /// turned two minutes later and the alarm went out then, quoting a sum whose
    /// bytes had all arrived before it. An incident dated by its own opening
    /// therefore said it lasted two minutes when the trouble had run five.
    func testASwapIncidentIsDatedByTheSampleThatFedTheAlarm() throws {
        let grew = Date(timeIntervalSince1970: 1_777_000_000)
        let noticed = grew.addingTimeInterval(130)
        let gibibyte = UInt64(1_073_741_824)
        let engine = RuleEngine(rules: [DefaultRules.swapGrowth])

        let transitions = engine.evaluate(
            input: try input(
                at: noticed,
                memoryPressure: .warning,
                swapGrowthBytesInLastFiveMinutes: 2 * gibibyte,
                swapGrowthSince: grew
            ),
            at: noticed
        )

        XCTAssertEqual(transitions.map(\.kind), [.opened])
        XCTAssertEqual(transitions.first?.heldSince, grew)
    }

    /// The other window, asked the same question: a burst of processes began with
    /// the oldest process in the count, which is up to two minutes before any
    /// cycle could see the count cross.
    func testAProcessBurstIsDatedByTheOldestProcessItCounted() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let started = base.addingTimeInterval(-90)
        let engine = RuleEngine(rules: [RuleDoubles.withoutHold(DefaultRules.processBurst)])

        let transitions = engine.evaluate(
            input: try input(
                at: base,
                newProcessCountInLastTwoMinutes: 61,
                newProcessesSince: started
            ),
            at: base
        )

        XCTAssertEqual(transitions.map(\.kind), [.opened])
        XCTAssertEqual(transitions.first?.heldSince, started)
    }

    private func input(
        at date: Date,
        cpuPercent: MachineCPUShare = MachineCPUShare(percent: 0),
        memoryPressure: MemoryPressureLevel = .normal,
        swapGrowthBytesInLastFiveMinutes: UInt64? = nil,
        swapGrowthSince: Date? = nil,
        thermalState: ThermalLevel = .nominal,
        diskFreeBytes: UInt64 = 20 * 1_073_741_824,
        diskFreePercent: Double = 20,
        newProcessCountInLastTwoMinutes: Int? = nil,
        newProcessesSince: Date? = nil,
        agents: [AgentRuleInput] = [],
        descendants: [DescendantRuleInput]? = nil,
        stuckCandidates: [StuckProcessRuleInput]? = nil,
        lidHold: LidHoldRuleInput? = nil,
        hasNameService: Bool? = true,
        ptyPool: PtyPoolRuleInput? = nil,
        sleepGap: SleepGapRuleInput? = nil,
        helperStall: HelperStallRuleInput? = nil,
        lowPowerMode: Bool? = nil,
        limits: LimitStandings? = nil
    ) throws -> RuleInput {
        RuleInput(
            host: try HostSample(
                capturedAt: date,
                cpuPercent: cpuPercent,
                memoryUsedBytes: 0,
                memoryTotalBytes: 1,
                memoryPressure: memoryPressure,
                thermalState: thermalState,
                diskFreeBytes: diskFreeBytes,
                diskFreePercent: diskFreePercent
            ),
            swapGrowthBytesInLastFiveMinutes: swapGrowthBytesInLastFiveMinutes,
            swapGrowthSince: swapGrowthSince,
            newProcessCountInLastTwoMinutes: newProcessCountInLastTwoMinutes,
            newProcessesSince: newProcessesSince,
            agents: agents,
            descendants: descendants,
            stuckCandidates: stuckCandidates,
            lidHold: lidHold,
            hasNameService: hasNameService,
            ptyPool: ptyPool,
            sleepGap: sleepGap,
            helperStall: helperStall,
            lowPowerMode: lowPowerMode,
            limits: limits
        )
    }
}

private struct ThresholdCase {
    let name: String
    let rule: RuleDefinition
    let duration: TimeInterval
    let nonQualifying: (Date) throws -> RuleInput
    let qualifying: (Date) throws -> RuleInput
}
