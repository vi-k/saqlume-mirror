import Foundation
import XCTest
@testable import SaqlumeCore

/// The rule that speaks while the lid is being held shut.
///
/// Two steps, and the second is not a louder first: a warning says the hold is
/// about to end, an alarm says it has ended and the Mac is going to sleep. The
/// numbers it warns at belong to the rule; the numbers it warns about belong to
/// `SleepDecision`, which is what actually lets the lid go.
final class LidHoldRuleTests: XCTestCase {
    // MARK: - The charge

    func testTheChargeWarningOpensWhileTheLidIsHeldShut() throws {
        let at = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [DefaultRules.lidHoldEnding])

        let transitions = engine.evaluate(
            input: try input(at: at, lidHold: holding(percent: 24)),
            at: at
        )

        XCTAssertEqual(transitions.map(\.kind), [.opened])
        XCTAssertEqual(transitions.first?.severity, .warning)
        XCTAssertEqual(transitions.first?.reason?.code, .lidHoldBatteryLow)
    }

    /// A charge above the mark is not news, and neither is a charge that is going
    /// up: a Mac on the mains is not a Mac about to run out of it in a bag.
    func testTheChargeWarningIsSilentAboveTheMarkAndWhileCharging() throws {
        let at = Date(timeIntervalSince1970: 1_777_000_000)

        for lidHold in [
            holding(percent: 31),
            holding(percent: 12, isCharging: true),
            // A Mac with no battery, or a source that would not answer. Neither is
            // a Mac running out of charge.
            holding(percent: nil),
        ] {
            let engine = RuleEngine(rules: [DefaultRules.lidHoldEnding])
            XCTAssertEqual(
                engine.evaluate(input: try input(at: at, lidHold: lidHold), at: at).map(\.kind),
                [],
                "\(lidHold)"
            )
        }
    }

    /// The lid is open: the owner is looking at the screen, and telling him what he
    /// can see is noise. The hold itself stands with the lid up while agents work,
    /// which is exactly why holding is not the condition — the shut lid is.
    func testNothingIsSaidWhileTheLidIsOpen() throws {
        let at = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [DefaultRules.lidHoldEnding])

        let transitions = engine.evaluate(
            input: try input(at: at, lidHold: holding(percent: 5, lidIsClosed: false)),
            at: at
        )

        XCTAssertEqual(transitions.map(\.kind), [])
    }

    /// Nothing is being held, so there is nothing about to end. A cycle that could
    /// not read the machine at all says the same by saying nothing.
    func testNothingIsSaidWhenNoLidIsBeingHeldForTheOwner() throws {
        let at = Date(timeIntervalSince1970: 1_777_000_000)

        for lidHold in [
            LidHoldRuleInput(
                isHoldingLid: false,
                refusal: .notEnabled,
                lidIsClosed: true,
                battery: BatteryReading(percent: 5, isCharging: false, isOnWallPower: false),
                closedLidFor: 600,
                lidTimeLimit: nil
            ),
            LidHoldRuleInput(
                isHoldingLid: false,
                refusal: .noAgents,
                lidIsClosed: true,
                battery: BatteryReading(percent: 5, isCharging: false, isOnWallPower: false),
                closedLidFor: 600,
                lidTimeLimit: nil
            ),
            nil,
        ] {
            let engine = RuleEngine(rules: [DefaultRules.lidHoldEnding])
            XCTAssertEqual(
                engine.evaluate(input: try input(at: at, lidHold: lidHold), at: at).map(\.kind),
                [],
                "\(String(describing: lidHold))"
            )
        }
    }

    // MARK: - The budget

    /// The owner's own table, and the shape he put in it: each step of the setting
    /// doubles the room it leaves, and a longer budget earns more room — but not in
    /// proportion to itself. An hour and a half of warning on an eight-hour hold is
    /// not a warning, it is most of the hold; his words, and the reason the numbers
    /// below are not a share.
    func testTheBudgetWarningFollowsTheTableTheOwnerSet() throws {
        let hour: TimeInterval = 3_600
        let table: [(TimeInterval, RuleSensitivity, TimeInterval)] = [
            (hour, .low, 5), (hour, .medium, 10), (hour, .high, 20),
            (4 * hour, .low, 10), (4 * hour, .medium, 20), (4 * hour, .high, 40),
            (8 * hour, .low, 15), (8 * hour, .medium, 30), (8 * hour, .high, 60),
        ]

        for (budget, sensitivity, minutes) in table {
            let mark = minutes * 60
            let said = "\(Int(budget / hour)) h at \(sensitivity.rawValue)"
            XCTAssertEqual(
                try transitions(
                    budget: budget,
                    remaining: mark - 1,
                    sensitivity: sensitivity
                ).map(\.kind),
                [.opened],
                said
            )
            XCTAssertEqual(
                try transitions(
                    budget: budget,
                    remaining: mark + 1,
                    sensitivity: sensitivity
                ).map(\.kind),
                [],
                said
            )
        }
    }

    func testTheBudgetWarningNamesWhatIsLeft() throws {
        let opened = try XCTUnwrap(
            transitions(budget: 3_600, remaining: 300 - 1, sensitivity: .medium).first
        )

        XCTAssertEqual(opened.reason?.code, .lidHoldTimeRunningOut)
        XCTAssertEqual(opened.severity, .warning)
        XCTAssertEqual(
            opened.measurements.first { $0.subject == .lidHoldRemaining }?.number,
            299
        )
        XCTAssertEqual(
            opened.measurements.first { $0.subject == .lidHoldRemaining }?.unit,
            .seconds
        )
    }

    /// A budget nobody offered still gets an answer, because the panel keeps a
    /// setting it does not offer rather than dropping it. Between the budgets the
    /// owner named the room grows evenly; past the ends it stops growing.
    func testABudgetOutsideTheOfferedThreeIsStillAnswered() throws {
        let hour: TimeInterval = 3_600

        // Halfway between one hour and four, at the middle setting: halfway between
        // ten minutes and twenty.
        XCTAssertEqual(
            try transitions(budget: 2.5 * hour, remaining: 15 * 60 - 1, sensitivity: .medium)
                .map(\.kind),
            [.opened]
        )
        XCTAssertEqual(
            try transitions(budget: 2.5 * hour, remaining: 15 * 60 + 1, sensitivity: .medium)
                .map(\.kind),
            []
        )
        // And past the longest budget he named, the room stops growing.
        XCTAssertEqual(
            try transitions(budget: 40 * hour, remaining: 30 * 60 + 1, sensitivity: .medium)
                .map(\.kind),
            []
        )
    }

    /// No limit is the owner asking for none, and a budget that cannot run out
    /// cannot be running out.
    func testNoBudgetIsNoBudgetWarning() throws {
        let at = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [DefaultRules.lidHoldEnding])
        let lidHold = holding(percent: 100, closedLidFor: 40 * 3_600, lidTimeLimit: nil)

        XCTAssertEqual(
            engine.evaluate(input: try input(at: at, lidHold: lidHold), at: at).map(\.kind),
            []
        )
    }

    // MARK: - The hold that ended

    /// Heat lives only here. There is no step between «where a working Mac sits»
    /// and «where the lid is let go», so heat cannot be warned about — only
    /// reported, which is worth doing: this is the message that says why the work
    /// stopped.
    func testEachWayTheHoldEndsIsItsOwnAlarm() throws {
        let at = Date(timeIntervalSince1970: 1_777_000_000)
        let expected: [(LidRefusal, RuleReasonCode)] = [
            (.battery, .lidHoldReleasedOnBattery),
            (.thermal, .lidHoldReleasedOnHeat),
            (.timeLimit, .lidHoldReleasedOnTime),
        ]

        for (refusal, code) in expected {
            let engine = RuleEngine(rules: [DefaultRules.lidHoldEnding])
            let transitions = engine.evaluate(
                input: try input(at: at, lidHold: released(by: refusal)),
                at: at
            )

            XCTAssertEqual(transitions.map(\.kind), [.opened], "\(refusal)")
            XCTAssertEqual(transitions.first?.severity, .critical, "\(refusal)")
            XCTAssertEqual(transitions.first?.reason?.code, code, "\(refusal)")
        }
    }

    /// Linux, task 113: what the holder said of the release reaches the
    /// reason, so the sentence can say whether the laptop will sleep.
    func testTheReleaseCarriesWhetherTheMachineSleeps() throws {
        let at = Date(timeIntervalSince1970: 1_777_000_000)
        for sleeps in [true, false, nil] as [Bool?] {
            let lid = released(by: .timeLimit)
            let input = LidHoldRuleInput(
                isHoldingLid: lid.isHoldingLid, refusal: lid.refusal, lidIsClosed: true,
                battery: lid.battery, closedLidFor: lid.closedLidFor, lidTimeLimit: lid.lidTimeLimit,
                releaseSleeps: sleeps)
            let engine = RuleEngine(rules: [DefaultRules.lidHoldEnding])
            let transitions = engine.evaluate(input: try self.input(at: at, lidHold: input), at: at)
            XCTAssertEqual(transitions.first?.reason?.sleeps, sleeps)
        }
    }

    /// One story told twice rather than two incidents: the warning that the charge
    /// was going becomes the alarm that it went.
    func testTheWarningBecomesTheAlarmWhenTheValveActuallyOpens() throws {
        let at = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [DefaultRules.lidHoldEnding])
        XCTAssertEqual(
            engine.evaluate(input: try input(at: at, lidHold: holding(percent: 24)), at: at)
                .map(\.kind),
            [.opened]
        )

        let later = at.addingTimeInterval(600)
        let escalation = engine.evaluate(
            input: try input(at: later, lidHold: released(by: .battery)),
            at: later
        )

        XCTAssertEqual(escalation.map(\.kind), [.escalated])
        XCTAssertEqual(escalation.first?.severity, .critical)
        XCTAssertEqual(escalation.first?.reason?.code, .lidHoldReleasedOnBattery)
    }

    /// Opening the lid ends everything this rule has to say, whatever it was
    /// saying: there is no shut lid to hold and the owner is at the machine.
    func testOpeningTheLidCallsTheAllClear() throws {
        let at = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [DefaultRules.lidHoldEnding])
        XCTAssertEqual(
            engine.evaluate(input: try input(at: at, lidHold: released(by: .battery)), at: at)
                .map(\.kind),
            [.opened]
        )

        let later = at.addingTimeInterval(600)
        let cleared = engine.evaluate(
            input: try input(at: later, lidHold: holding(percent: 19, lidIsClosed: false)),
            at: later
        )

        XCTAssertEqual(cleared.map(\.kind), [.recovered])
        XCTAssertEqual(cleared.first?.reason?.code, .lidHoldSteady)
    }

    // MARK: - What the settings page is told

    /// The panel says both marks back to the owner: the one the rule warns at, and
    /// the one the Mac sleeps at. The second is not the rule's own number — a second
    /// copy of it here would drift from the valve that actually acts on it.
    func testTheThresholdsNameBothTheWarningAndTheSleep() {
        let thresholds = DefaultRules.lidHoldEnding.thresholds(
            .medium,
            RuleSettings(Settings(sleepMode: .always, lidHoldEnabled: true, lidHoldTimeLimitSeconds: 8 * 3_600))
        )

        XCTAssertEqual(
            thresholds.first { $0.role == .opens && $0.unit == .percentOfCharge }?.number,
            30
        )
        XCTAssertEqual(
            thresholds.first { $0.role == .opensCritical && $0.unit == .percentOfCharge }?
                .number,
            SleepDecision.batteryReleasePercent
        )
        // The budget's mark is a number of seconds, said in the same unit the
        // measurement beside it is said in — which is only possible because the
        // reporter is handed the owner's budget rather than left to guess it.
        XCTAssertEqual(
            thresholds.first { $0.role == .opens && $0.unit == .seconds }?.number,
            30 * 60
        )
        // And the heat, which is a word rather than a number.
        XCTAssertEqual(
            thresholds.first { $0.role == .opensCritical && $0.unit == .state }?.state,
            SleepDecision.thermalRelease.rawValue
        )
    }

    // MARK: - Helpers

    private func holding(
        percent: Double?,
        isCharging: Bool = false,
        lidIsClosed: Bool = true,
        closedLidFor: TimeInterval? = 600,
        lidTimeLimit: TimeInterval? = nil
    ) -> LidHoldRuleInput {
        LidHoldRuleInput(
            isHoldingLid: true,
            refusal: nil,
            lidIsClosed: lidIsClosed,
            battery: percent.map { BatteryReading(percent: $0, isCharging: isCharging, isOnWallPower: isCharging) },
            closedLidFor: closedLidFor,
            lidTimeLimit: lidTimeLimit
        )
    }

    private func released(by refusal: LidRefusal) -> LidHoldRuleInput {
        LidHoldRuleInput(
            isHoldingLid: false,
            refusal: refusal,
            lidIsClosed: true,
            battery: BatteryReading(percent: 19, isCharging: false, isOnWallPower: false),
            closedLidFor: 3_600,
            lidTimeLimit: 3_600
        )
    }

    private func transitions(
        budget: TimeInterval,
        remaining: TimeInterval,
        sensitivity: RuleSensitivity
    ) throws -> [RuleTransition] {
        let at = Date(timeIntervalSince1970: 1_777_000_000)
        let engine = RuleEngine(rules: [DefaultRules.lidHoldEnding])
        let lidHold = holding(
            percent: 100,
            closedLidFor: budget - remaining,
            lidTimeLimit: budget
        )
        return engine.evaluate(
            input: try input(at: at, lidHold: lidHold, sensitivity: sensitivity),
            at: at
        )
    }

    private func input(
        at date: Date,
        lidHold: LidHoldRuleInput?,
        sensitivity: RuleSensitivity = .medium
    ) throws -> RuleInput {
        RuleInput(
            host: try HostSample(
                capturedAt: date,
                cpuPercent: MachineCPUShare(percent: 0),
                memoryUsedBytes: 0,
                memoryTotalBytes: 1
            ),
            swapGrowthBytesInLastFiveMinutes: nil,
            newProcessCountInLastTwoMinutes: nil,
            agents: nil,
            lidHold: lidHold,
            sensitivities: [DefaultRules.lidHoldEnding.id: sensitivity]
        )
    }
}
