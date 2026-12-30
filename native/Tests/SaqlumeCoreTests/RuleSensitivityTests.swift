import Foundation
import XCTest
@testable import SaqlumeCore

/// The thresholds used to be literals inside each rule's closure, which meant the
/// only way to learn what fires an alert was to read Swift, and the only way to
/// change it was to ship a build. They are named sets now; these cases hold the
/// names to what they are supposed to mean.
final class RuleSensitivityTests: XCTestCase {
    /// The marks of `identical_descendants`, at each and one above it (#630).
    func testACrowdOpensAboveItsMarkAndHoldsAboveTheOther() throws {
        let marks: [(RuleSensitivity.Active, opens: Int, closes: Int)] = [(.low, 80, 40), (.medium, 60, 30), (.high, 20, 10)]
        for (level, opens, closes) in marks {
            XCTAssertEqual(try descendants(count: opens, at: level), .clear, "\(level)")
            XCTAssertEqual(try descendants(count: opens + 1, at: level), .triggered(.warning), "\(level)")
            XCTAssertEqual(try descendants(count: closes + 1, at: level, phase: .active), .retained, "\(level)")
            XCTAssertEqual(try descendants(count: closes, at: level, phase: .active), .clear, "\(level)")
        }
    }

    /// Medium stands between ordinary work and a crowd worth a word. A full test
    /// run, or a session with a file watcher for each of its worktrees, held 43
    /// at most for five minutes (2026-12-27…30); three full runs at once made 81
    /// and a script that started itself 900.
    func testMediumPassesOrdinaryWorkAndCatchesACrowd() throws {
        XCTAssertEqual(try descendants(count: 43, at: .medium), .clear)
        XCTAssertEqual(try descendants(count: 81, at: .medium), .triggered(.warning))
        XCTAssertEqual(try descendants(count: 900, at: .low), .triggered(.warning))
    }

    /// Every incident this rule produced lived five or six seconds and recovered
    /// on its own, each while a build was fanning out copies of one compiler. A
    /// burst is what ordinary work looks like; repetition that does not stop is
    /// what is worth a word.
    func testABurstThatPassesDoesNotOpenAnIncident() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [DefaultRules.identicalDescendants])

        var transitions: [RuleTransition] = []
        // Six seconds of eighty copies, then quiet — the shape of the first false
        // alarms this rule raised.
        for step in 0..<2 {
            let at = base.addingTimeInterval(Double(step) * 5)
            transitions += engine.evaluate(input: try input(at: at, descendants: 80), at: at)
        }
        let quiet = base.addingTimeInterval(400)
        transitions += engine.evaluate(input: try input(at: quiet, descendants: 0), at: quiet)

        XCTAssertEqual(transitions, [])
    }

    /// The owner read `Opens at 1.0 GB` beside `Swap grew by 313851904 bytes` and
    /// had to divide in his head. The sentence is built out of the measurement
    /// now, so the two cannot say different numbers, and the number reads the way
    /// the panel writes one.
    func testARuleSaysItsNumberTheWayItMeasuredIt() throws {
        let date = Date(timeIntervalSince1970: 1_777_000_000)
        // Above medium's gibibyte, so this is the alert rather than the all-clear:
        // the case is about an opening sentence quoting the number that opened it.
        let observations = DefaultRules.swapGrowth.evaluator(
            try swapInput(at: date, growth: 1_610_612_736),
            date,
            [:],
            .medium
        )

        let observation = try XCTUnwrap(observations.first)
        let measured = try XCTUnwrap(observation.measurements.first)
        XCTAssertEqual(measured.subject, .swapGrowth)
        XCTAssertEqual(measured.unit, .bytes)
        XCTAssertEqual(measured.number, 1_610_612_736)
        // Rounded the way the panel rounds: above a hundred it drops the tenths,
        // and matching the interface matters more here than a spare digit.
        XCTAssertEqual(measured.text, "1.5 GB")
        // The observation reports why, not what to say; the sentence is built from
        // it, and this is the check that the English has not moved while moving.
        XCTAssertEqual(observation.reason.code, .swapGrew)
        XCTAssertEqual(
            RulePhrasebook.sentence(
                observation.reason,
                measurements: observation.measurements,
                language: .en
            ),
            "Swap grew by 1.5 GB in five minutes"
        )
    }

    /// An observation that measured nothing carries nothing, rather than a zero
    /// that would read as a measurement.
    func testAnObservationWithNothingToMeasureCarriesNoNumbers() throws {
        let date = Date(timeIntervalSince1970: 1_777_000_000)
        let observations = DefaultRules.swapGrowth.evaluator(
            try swapInput(at: date, growth: nil),
            date,
            [:],
            .medium
        )

        XCTAssertEqual(try XCTUnwrap(observations.first).measurements, [])
    }

    /// A setting that cannot fire is not a setting. Swap grew at most 1.7 GiB in a
    /// day of this machine's record, so the two gibibytes first written for `low`
    /// made the least sensitive setting the same thing as off.
    func testTheLeastSensitiveSettingCanStillFire() {
        let low = DefaultRules.swapGrowth.thresholds(.low, RuleSettings(Settings(sleepMode: .off)))
        let trigger = try? XCTUnwrap(low.first { $0.role == .opens }?.number)

        XCTAssertNotNil(trigger)
        XCTAssertLessThan(trigger ?? .infinity, 1_709 * 1_048_576)
    }

    /// Memory pressure is one of the two rules whose condition is a state the kernel
    /// names rather than a number, so its settings are the states worth reporting,
    /// not a band. There is nothing more eager than reporting every abnormal state,
    /// which is why it offers no `high` for the panel to show.
    func testADiscreteRuleOffersOnlyTheSettingsItCanTellApart() throws {
        XCTAssertEqual(
            DefaultRules.memoryPressure.sensitivities,
            [.off, .low, .medium]
        )
        XCTAssertEqual(try memoryPressure(.warning, at: .medium), .triggered(.warning))
        XCTAssertEqual(try memoryPressure(.critical, at: .medium), .triggered(.critical))
        XCTAssertEqual(try memoryPressure(.warning, at: .low), .clear)
        XCTAssertEqual(try memoryPressure(.critical, at: .low), .triggered(.critical))
    }

    func testEveryRuleCanBeTurnedOffAndKeepsTheTuningItShipsWith() {
        for rule in DefaultRules.all {
            XCTAssertTrue(rule.sensitivities.contains(.off), rule.id)
            XCTAssertTrue(rule.sensitivities.contains(.medium), rule.id)
            // Whatever a rule offers, it offers in one order, so the panel never has
            // to decide how to sort settings it does not understand.
            XCTAssertEqual(
                rule.sensitivities,
                RuleSensitivity.allCases.filter(rule.sensitivities.contains),
                rule.id
            )
        }
    }

    func testTurningARuleOffLeavesItNoLevelToMeasureAt() {
        XCTAssertNil(RuleSensitivity.off.active)
        XCTAssertEqual(RuleSensitivity.high.active, .high)
    }

    func testARuleTurnedOffIsNeverEvaluated() throws {
        let engine = RuleEngine(rules: [DefaultRules.identicalDescendants])

        let transitions = try openLoudly(
            on: engine,
            sensitivities: ["identical_descendants": .off]
        )

        XCTAssertEqual(transitions, [])
    }

    /// Turning a rule off has to close what it left open. Nothing else can: the rule
    /// that would have reported the all-clear is the one that stopped running.
    func testTurningARuleOffClosesTheIncidentItLeftOpen() throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [DefaultRules.identicalDescendants])
        XCTAssertEqual(try openLoudly(on: engine, from: base).map(\.kind), [.opened])

        let later = base.addingTimeInterval(400)
        let closed = engine.evaluate(
            input: try loudInput(at: later, sensitivities: ["identical_descendants": .off]),
            at: later
        )

        XCTAssertEqual(closed.map(\.kind), [.recovered])
        // And it stays closed rather than being closed again on every cycle.
        let after = base.addingTimeInterval(405)
        XCTAssertEqual(
            engine.evaluate(
                input: try loudInput(at: after, sensitivities: ["identical_descendants": .off]),
                at: after
            ),
            []
        )
    }

    /// A rule that never opened anything has nothing to close, so turning it off
    /// must not manufacture a recovery for an incident that never existed.
    func testTurningAQuietRuleOffAnnouncesNothing() throws {
        let date = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [DefaultRules.identicalDescendants])

        XCTAssertEqual(
            engine.evaluate(
                input: try input(at: date, descendants: 0, sensitivities: [
                    "identical_descendants": .off,
                ]),
                at: date
            ),
            []
        )
    }

    func testTheChosenLevelReachesTheRuleThroughTheEngine() throws {
        let date = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [DefaultRules.identicalDescendants])

        // Twenty-five is quiet at medium and loud at high.
        XCTAssertEqual(
            try open(on: engine, descendants: 25, from: date),
            []
        )
        let high = RuleEngine(rules: [DefaultRules.identicalDescendants])
        XCTAssertEqual(
            try open(
                on: high,
                descendants: 25,
                from: date,
                sensitivities: ["identical_descendants": .high]
            ).map(\.kind),
            [.opened]
        )
    }

    func testSettingsCarryTheChosenLevelsAndKeepOnesTheyDoNotKnow() throws {
        let stored = """
        {
          "sleepMode": "off",
          "ruleSensitivities": {
            "identical_descendants": "off",
            "a_rule_from_a_later_build": "high"
          }
        }
        """

        let settings = try JSONDecoder().decode(Settings.self, from: Data(stored.utf8))

        XCTAssertEqual(settings.ruleSensitivities["identical_descendants"], .off)
        // Kept rather than dropped: a panel that round-trips settings through
        // `update_settings` would otherwise erase the setting of a rule it has never
        // heard of, and the owner would find it silently back on.
        XCTAssertEqual(settings.ruleSensitivities["a_rule_from_a_later_build"], .high)

        let round = try JSONDecoder().decode(
            Settings.self,
            from: try JSONEncoder().encode(settings)
        )
        XCTAssertEqual(round.ruleSensitivities, settings.ruleSensitivities)
    }

    func testSettingsWithoutLevelsLeaveEveryRuleWhereItShipped() throws {
        let settings = try JSONDecoder().decode(
            Settings.self,
            from: Data(#"{"sleepMode":"off"}"#.utf8)
        )

        XCTAssertEqual(settings.ruleSensitivities, [:])
        XCTAssertEqual(settings.sensitivity(for: "identical_descendants"), .medium)
    }

    /// The rule holds for five minutes before it opens, so one observation proves
    /// nothing about it. Two, far enough apart, are the shortest honest way to
    /// reach an opening.
    private func openLoudly(
        on engine: RuleEngine,
        from base: Date = Date(timeIntervalSince1970: 1_777_000_000),
        sensitivities: [String: RuleSensitivity] = [:]
    ) throws -> [RuleTransition] {
        try open(on: engine, descendants: 80, from: base, sensitivities: sensitivities)
    }

    private func open(
        on engine: RuleEngine,
        descendants count: Int,
        from base: Date,
        sensitivities: [String: RuleSensitivity] = [:]
    ) throws -> [RuleTransition] {
        _ = engine.evaluate(
            input: try input(at: base, descendants: count, sensitivities: sensitivities),
            at: base
        )
        let held = base.addingTimeInterval(301)
        return engine.evaluate(
            input: try input(at: held, descendants: count, sensitivities: sensitivities),
            at: held
        )
    }

    private func swapInput(at date: Date, growth: UInt64?) throws -> RuleInput {
        RuleInput(
            host: try HostSample(
                capturedAt: date,
                cpuPercent: MachineCPUShare(percent: 0),
                memoryUsedBytes: 0,
                memoryTotalBytes: 1,
                memoryPressure: .warning,
                diskFreeBytes: 20 * 1_073_741_824,
                diskFreePercent: 20
            ),
            swapGrowthBytesInLastFiveMinutes: growth,
            newProcessCountInLastTwoMinutes: nil,
            agents: []
        )
    }

    private func loudInput(
        at date: Date,
        sensitivities: [String: RuleSensitivity] = [:]
    ) throws -> RuleInput {
        try input(at: date, descendants: 80, sensitivities: sensitivities)
    }

    private func input(
        at date: Date,
        descendants: Int,
        sensitivities: [String: RuleSensitivity] = [:]
    ) throws -> RuleInput {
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
                targetIdentity: "agent-1",
                cpuCores: CoreEquivalents(cores: 0),
                identicalDescendantCount: descendants,
                observedAt: date
            )],
            sensitivities: sensitivities
        )
    }

    /// The dialog explaining an alert has to say at what value the rule fires, and
    /// it cannot ask Swift. The numbers travel as facts — a role, a unit, a value —
    /// and the sentence is built on the panel, where the reader's language is.
    func testARuleReportsTheNumbersItIsActuallyMeasuringBy() {
        let medium = DefaultRules.identicalDescendants.thresholds(.medium, RuleSettings(Settings(sleepMode: .off)))

        XCTAssertEqual(medium, [
            RuleThreshold(role: .opens, unit: .count, number: 60),
            RuleThreshold(role: .staysOpen, unit: .count, number: 30),
        ])
        // And they move with the setting, which is the whole reason they are not
        // written into the panel.
        XCTAssertEqual(
            DefaultRules.identicalDescendants.thresholds(.high, RuleSettings(Settings(sleepMode: .off))),
            [
                RuleThreshold(role: .opens, unit: .count, number: 20),
                RuleThreshold(role: .staysOpen, unit: .count, number: 10),
            ]
        )
    }

    /// Two rules have no number to give: their condition is a state the kernel
    /// names. A threshold model that only held numbers would have had to pretend.
    func testADiscreteRuleReportsTheStatesItSpeaksFor() {
        XCTAssertEqual(DefaultRules.memoryPressure.thresholds(.medium, RuleSettings(Settings(sleepMode: .off))), [
            RuleThreshold(role: .opens, state: "warning"),
            RuleThreshold(role: .opensCritical, state: "critical"),
        ])
        XCTAssertEqual(DefaultRules.memoryPressure.thresholds(.low, RuleSettings(Settings(sleepMode: .off))), [
            RuleThreshold(role: .opensCritical, state: "critical"),
        ])
    }

    /// A role travels as a word, and the panel turns that word into a sentence. So
    /// the word is the contract and the case name is not free to change: renaming
    /// one of these would leave the panel reading it as a role it has never heard
    /// of, which it silently leaves out of the explanation.
    ///
    /// No rule reports these two yet — the rule that has two waits comes later, and
    /// this is here so it finds the words already agreed.
    func testTheTwoWaitsTravelAsTheWordsThePanelReads() {
        XCTAssertEqual(RuleThresholdRole.waitsWhileWorking.rawValue, "waitsWhileWorking")
        XCTAssertEqual(RuleThresholdRole.waitsWhileIdle.rawValue, "waitsWhileIdle")
    }

    /// Free space runs out two ways at once, so one role carries two facts and the
    /// panel joins them. Nothing else in the set does this, and it is why a
    /// threshold is a list rather than a field.
    func testARuleWithTwoDimensionsReportsBoth() {
        let thresholds = DefaultRules.lowDiskSpace.thresholds(.medium, RuleSettings(Settings(sleepMode: .off)))

        XCTAssertEqual(thresholds.filter { $0.role == .opensCritical }, [
            RuleThreshold(role: .opensCritical, unit: .bytes, number: 3 * 1_073_741_824),
            RuleThreshold(role: .opensCritical, unit: .percentOfDisk, number: 3),
        ])
    }

    /// The panel says this number back to the owner as «repeats no more than once
    /// in X», so it has to be the interval he chose rather than the one every rule
    /// happens to be declared with.
    func testTheCatalogueCarriesTheRepeatIntervalTheOwnerChose() {
        let engine = RuleEngine(rules: DefaultRules.all)

        let described = engine.descriptions(settings: RuleSettings(Settings(
            sleepMode: .off,
            telegramUpdateSeconds: 300
        )))

        XCTAssertFalse(described.isEmpty)
        XCTAssertTrue(
            described.allSatisfy { $0.cooldownSeconds == 300 || $0.id == DefaultRules.limitLow.id },
            "a rule reported its declared cooldown instead of the chosen interval"
        )
        XCTAssertEqual(
            described.first { $0.id == DefaultRules.limitLow.id }?.cooldownSeconds, 0,
            "a rule that announces nothing has nothing to repeat"
        )
    }

    func testTheCatalogueCarriesTheNumbersOfTheLevelInForce() {
        let settings = Settings(
            sleepMode: .off,
            ruleSensitivities: ["identical_descendants": .high]
        )
        let engine = RuleEngine(rules: DefaultRules.all)

        let described = engine.descriptions(settings: RuleSettings(settings))

        let descendants = described.first { $0.id == "identical_descendants" }
        XCTAssertEqual(descendants?.thresholds.first?.number, 20)
        // A rule that is off is measuring by nothing, and says so rather than
        // reporting numbers it is not using.
        let off = engine.descriptions(settings: RuleSettings(Settings(
            sleepMode: .off,
            ruleSensitivities: ["process_burst": .off]
        ))).first { $0.id == "process_burst" }
        XCTAssertEqual(off?.thresholds, [])
    }

    private func descendants(
        count: Int,
        at sensitivity: RuleSensitivity.Active,
        phase: RulePhase? = nil
    ) throws -> RuleDisposition {
        let date = Date(timeIntervalSince1970: 1_777_000_000)
        let agent = AgentRuleInput(
            targetIdentity: "agent-1",
            cpuCores: CoreEquivalents(cores: 0),
            identicalDescendantCount: count,
            observedAt: date
        )
        let observations = DefaultRules.identicalDescendants.evaluator(
            try input(at: date, agents: [agent]),
            date,
            phase.map { ["agent-1": $0] } ?? [:],
            RuleGrade(sensitivity)
        )
        return try XCTUnwrap(observations.first).disposition
    }

    private func memoryPressure(
        _ level: MemoryPressureLevel,
        at sensitivity: RuleSensitivity.Active
    ) throws -> RuleDisposition {
        let date = Date(timeIntervalSince1970: 1_777_000_000)
        let observations = DefaultRules.memoryPressure.evaluator(
            try input(at: date, memoryPressure: level),
            date,
            [:],
            RuleGrade(sensitivity)
        )
        return try XCTUnwrap(observations.first).disposition
    }

    private func input(
        at date: Date,
        memoryPressure: MemoryPressureLevel = .normal,
        agents: [AgentRuleInput] = []
    ) throws -> RuleInput {
        RuleInput(
            host: try HostSample(
                capturedAt: date,
                cpuPercent: MachineCPUShare(percent: 0),
                memoryUsedBytes: 0,
                memoryTotalBytes: 1,
                memoryPressure: memoryPressure,
                diskFreeBytes: 20 * 1_073_741_824,
                diskFreePercent: 20
            ),
            swapGrowthBytesInLastFiveMinutes: nil,
            newProcessCountInLastTwoMinutes: nil,
            agents: agents
        )
    }
}
