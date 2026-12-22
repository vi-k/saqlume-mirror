import Foundation
import XCTest
@testable import SaqlumeCore

/// The rule that says the Mac is running out of charge.
///
/// On 2026-11-04 the charge fell to 3 % with nothing in the panel saying so,
/// and the helper stood still for eleven minutes at the bottom of it. The
/// owner set the marks himself: «20 % и 10 %».
final class BatteryLowRuleTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_777_000_000)

    func testTwentyIsTheWarningAndTenTheAlarm() throws {
        let cases: [(Double, [RuleTransitionKind], RuleSeverity?)] = [
            (20, [], nil),
            (19.5, [.opened], .warning),
            (10, [.opened], .warning),
            (9, [.opened], .critical),
        ]
        for (charge, kinds, severity) in cases {
            let engine = RuleEngine(rules: [DefaultRules.batteryLow])
            let transitions = engine.evaluate(input: try input(at: base, charge: charge), at: base)

            XCTAssertEqual(transitions.map(\.kind), kinds, "\(charge)")
            XCTAssertEqual(transitions.first?.severity, severity, "\(charge)")
            if !transitions.isEmpty {
                XCTAssertEqual(transitions.first?.reason?.code, .batteryLow)
                XCTAssertEqual(
                    transitions.first?.measurements.first { $0.subject == .batteryCharge }?.number,
                    charge
                )
            }
        }
    }

    func testTheOtherSettingsMoveTheMarks() throws {
        let cases: [(RuleSensitivity, Double, RuleSeverity?)] = [
            (.low, 16, nil),
            (.low, 14, .warning),
            (.low, 4, .critical),
            (.high, 29, .warning),
            (.high, 14, .critical),
        ]
        for (sensitivity, charge, severity) in cases {
            let engine = RuleEngine(rules: [DefaultRules.batteryLow])
            let transitions = engine.evaluate(
                input: try input(at: base, charge: charge, sensitivity: sensitivity),
                at: base
            )

            XCTAssertEqual(transitions.first?.severity, severity, "\(sensitivity) \(charge)")
        }
    }

    /// A low charge on the charger is filling up, not running out.
    func testTheChargerKeepsItQuietAndClosesIt() throws {
        let engine = RuleEngine(rules: [DefaultRules.batteryLow])
        XCTAssertTrue(engine.evaluate(
            input: try input(at: base, charge: 5, onWallPower: true),
            at: base
        ).isEmpty)

        let later = base.addingTimeInterval(5)
        XCTAssertEqual(
            engine.evaluate(input: try input(at: later, charge: 5), at: later).map(\.kind),
            [.opened]
        )
        let plugged = base.addingTimeInterval(10)
        let closing = engine.evaluate(
            input: try input(at: plugged, charge: 5, onWallPower: true),
            at: plugged
        )

        XCTAssertEqual(closing.map(\.kind), [.recovered])
        XCTAssertEqual(closing.first?.reason?.code, .batteryOnCharger)
        XCTAssertEqual(
            RulePhrasebook.sentence(
                .batteryOnCharger, measurements: closing.first?.measurements ?? [], language: .ru, host: .mac),
            "Mac снова на зарядке, заряд 5%"
        )
    }

    /// A reading that wanders across the mark does not open and close an
    /// incident every cycle: it closes three points above.
    func testItClosesOnTheBatteryOnlyThreePointsAboveTheMark() throws {
        let engine = RuleEngine(rules: [DefaultRules.batteryLow])
        var kinds: [RuleTransitionKind] = []
        for (offset, charge) in [(0.0, 19.0), (5, 21), (10, 22.5), (15, 23)] {
            let at = base.addingTimeInterval(offset)
            kinds += engine.evaluate(input: try input(at: at, charge: charge), at: at)
                .map(\.kind)
                .filter { $0 != .updated }
        }

        XCTAssertEqual(kinds, [.opened, .recovered])
    }

    /// Under a shut lid the charge is `lid_hold_ending`'s to speak about, and an
    /// incident already open is left as it is rather than called recovered.
    func testAShutLidKeepsItQuietAndLeavesItOpen() throws {
        let engine = RuleEngine(rules: [DefaultRules.batteryLow])
        XCTAssertTrue(engine.evaluate(
            input: try input(at: base, charge: 5, lidIsClosed: true),
            at: base
        ).isEmpty)

        let open = base.addingTimeInterval(5)
        XCTAssertEqual(
            engine.evaluate(input: try input(at: open, charge: 5), at: open).map(\.kind),
            [.opened]
        )
        let shut = base.addingTimeInterval(10)
        XCTAssertTrue(engine.evaluate(
            input: try input(at: shut, charge: 30, lidIsClosed: true),
            at: shut
        ).isEmpty)
    }

    /// Linux, task 113: a laptop Plasma leaves awake under its shut lid —
    /// an outside screen, «Do nothing» — runs on its battery all the same,
    /// and nothing holds it, so nobody else speaks of the charge.
    func testALaptopAwakeUnderItsLidIsWarned() throws {
        let engine = RuleEngine(rules: [DefaultRules.batteryLow])
        XCTAssertEqual(
            engine.evaluate(
                input: try input(at: base, charge: 5, lidIsClosed: true, closedLidSleeps: false),
                at: base
            ).map(\.kind),
            [.opened]
        )
    }

    /// A Mac with no battery, or a source that would not answer.
    func testNoReadingIsNothingToSay() throws {
        let engine = RuleEngine(rules: [DefaultRules.batteryLow])
        XCTAssertEqual(
            engine.evaluate(input: try input(at: base, charge: 5), at: base).map(\.kind),
            [.opened]
        )
        let later = base.addingTimeInterval(5)

        XCTAssertTrue(engine.evaluate(input: try input(at: later, charge: nil), at: later).isEmpty)
    }

    /// The seam the product ships with: the reading `applySleep` takes once a
    /// cycle, through the daemon's own rule input.
    func testTheDaemonReadsTheChargeItShares() async throws {
        let fixture = try DaemonFixture(battery: FixtureBattery(percent: 9, isCharging: false))
        defer { fixture.remove() }
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()

        let opened = await fixture.waitForIncident(ruleID: "battery_low")
        XCTAssertTrue(opened)
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        let rows = try await connection.textColumn(
            "SELECT opened_message FROM incidents WHERE rule_id = ?",
            parameters: [.text("battery_low")]
        )
        await connection.close()
        XCTAssertEqual(rows, ["On battery with 9% left"])
        await running.runtime.shutdown()
    }

    private func input(
        at date: Date,
        charge: Double?,
        onWallPower: Bool = false,
        lidIsClosed: Bool = false,
        closedLidSleeps: Bool = true,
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
            lidHold: LidHoldRuleInput(
                isHoldingLid: false,
                refusal: .noAgents,
                lidIsClosed: lidIsClosed,
                battery: charge.map {
                    BatteryReading(percent: $0, isCharging: onWallPower, isOnWallPower: onWallPower)
                },
                closedLidFor: lidIsClosed ? 60 : nil,
                lidTimeLimit: nil,
                closedLidSleeps: closedLidSleeps
            ),
            sensitivities: [DefaultRules.batteryLow.id: sensitivity]
        )
    }
}
