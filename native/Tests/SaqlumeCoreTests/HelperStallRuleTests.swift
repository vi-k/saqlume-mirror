import Foundation
import XCTest
@testable import SaqlumeCore

/// The rule that speaks when the helper itself stood still.
///
/// On 2026-11-04 the charge fell to 3 %, the kernel cut the processor's power
/// budget, and one sampling cycle held the helper for eleven minutes. The
/// window gave up on every question, agents were refused, and nothing anywhere
/// said what had happened. The cycle that comes back is the first moment
/// anything can, so this rule reports a stretch already over, the way
/// `lid_hold_broken` reports a sleep.
final class HelperStallRuleTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_777_000_000)

    func testAStallOpensAtOnceWithItsLengthAndTheCharge() throws {
        let engine = RuleEngine(rules: [DefaultRules.helperStalled])

        let transitions = engine.evaluate(
            input: try input(at: base, stalled: 698, charge: 4),
            at: base
        )

        XCTAssertEqual(transitions.map(\.kind), [.opened])
        XCTAssertEqual(transitions.first?.reason?.code, .helperStalled)
        XCTAssertEqual(
            transitions.first?.measurements.first { $0.subject == .helperStall }?.number,
            698
        )
        XCTAssertEqual(
            transitions.first?.measurements.first { $0.subject == .batteryCharge }?.number,
            4
        )
        XCTAssertEqual(DefaultRules.helperStalled.duration, 0)
    }

    /// A Mac with no battery, or one that would not say, stalls all the same.
    func testAChargeOnTheChargerIsNotSaid() throws {
        let engine = RuleEngine(rules: [DefaultRules.helperStalled])
        var input = try input(at: base, stalled: 120, charge: nil)
        input = RuleInput(
            host: input.host,
            swapGrowthBytesInLastFiveMinutes: nil,
            newProcessCountInLastTwoMinutes: nil,
            agents: [],
            helperStall: HelperStallRuleInput(
                seconds: 120,
                battery: BatteryReading(percent: 100, isCharging: false, isOnWallPower: true)
            ),
            sensitivities: input.sensitivities
        )

        let transitions = engine.evaluate(input: input, at: base)

        XCTAssertEqual(transitions.map(\.kind), [.opened])
        XCTAssertFalse(transitions.first?.measurements.contains { $0.subject == .batteryCharge } ?? true)
    }

    func testAStallWithoutABatteryStillSpeaks() throws {
        let engine = RuleEngine(rules: [DefaultRules.helperStalled])

        let transitions = engine.evaluate(
            input: try input(at: base, stalled: 120, charge: nil),
            at: base
        )

        XCTAssertEqual(transitions.map(\.kind), [.opened])
        XCTAssertFalse(transitions.first?.measurements.contains { $0.subject == .batteryCharge } ?? true)
    }

    func testNoStallIsNothingToSay() throws {
        let engine = RuleEngine(rules: [DefaultRules.helperStalled])

        XCTAssertTrue(engine.evaluate(
            input: try input(at: base, stalled: nil, charge: 50),
            at: base
        ).isEmpty)
    }

    /// An event, not a condition: open on the cycle that came back, closed on
    /// the next. The owner's phone hears the opening only.
    func testItOpensAndClosesItselfAndOnlyTheOpeningIsAnnounced() throws {
        let engine = RuleEngine(rules: [DefaultRules.helperStalled])
        var announced: [RuleTransitionKind: Bool] = [:]
        var reasons: [RuleTransitionKind: RuleReasonCode] = [:]

        for (offset, stalled) in [(0.0, TimeInterval(698)), (5.0, nil)] as [(Double, TimeInterval?)] {
            let at = base.addingTimeInterval(offset)
            for transition in engine.evaluate(input: try input(at: at, stalled: stalled, charge: 4), at: at) {
                announced[transition.kind] = transition.isAnnounced
                reasons[transition.kind] = transition.reason?.code
            }
        }

        XCTAssertEqual(announced[.opened], true)
        XCTAssertEqual(announced[.recovered], false)
        XCTAssertEqual(reasons[.recovered], .helperAnswering)
        XCTAssertEqual(DefaultRules.helperStalled.announces, .openingOnly)
    }

    func testTheSentencesSayHowLongAndTheCharge() {
        let measurements = [
            RuleMeasurement(subject: .helperStall, unit: .seconds, number: 698),
            RuleMeasurement(subject: .batteryCharge, unit: .percentOfCharge, number: 4),
        ]
        XCTAssertEqual(
            RulePhrasebook.sentence(.helperStalled, measurements: measurements, language: .en),
            "The helper did not answer for 12 min; the battery was at 4%"
        )
        XCTAssertEqual(
            RulePhrasebook.sentence(.helperStalled, measurements: measurements, language: .ru),
            "Helper не отвечал 12 минут; заряд был 4%"
        )
        XCTAssertEqual(
            RulePhrasebook.sentence(.helperStalled, measurements: [measurements[0]], language: .en),
            "The helper did not answer for 12 min"
        )
    }

    /// The seam the product ships with: the loop's own turns, on the clock
    /// that stops while the machine sleeps.
    func testTheLoopTellsAStallAndNotASleep() async throws {
        let fixture = try DaemonFixture(
            helperStallThreshold: LiveHelperDaemon.longestTurnNotWorthTelling
        )
        defer { fixture.remove() }
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        fixture.clock.sleep(for: 840)
        await running.daemon.runSamplingCycle()
        fixture.clock.advance(by: 5)
        await running.daemon.runSamplingCycle()
        fixture.clock.advance(by: 698)
        await running.daemon.runSamplingCycle()

        let stalled = await fixture.waitForIncident(ruleID: "helper_stalled")
        XCTAssertTrue(stalled)
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        let rows = try await connection.textColumn(
            "SELECT opened_message FROM incidents WHERE rule_id = ?",
            parameters: [.text("helper_stalled")]
        )
        await connection.close()
        // The fixture's battery is on the charger: no charge to speak of.
        XCTAssertEqual(rows, ["The helper did not answer for 12 min"], "a sleep was told as a stall")
        await running.runtime.shutdown()
    }

    private func input(at date: Date, stalled: TimeInterval?, charge: Double?) throws -> RuleInput {
        RuleInput(
            host: try HostSample(
                capturedAt: date,
                cpuPercent: MachineCPUShare(percent: 0),
                memoryUsedBytes: 0,
                memoryTotalBytes: 1
            ),
            swapGrowthBytesInLastFiveMinutes: nil,
            newProcessCountInLastTwoMinutes: nil,
            agents: [],
            helperStall: stalled.map {
                HelperStallRuleInput(
                    seconds: $0,
                    battery: charge.map { BatteryReading(percent: $0, isCharging: false, isOnWallPower: false) }
                )
            },
            sensitivities: [DefaultRules.helperStalled.id: .medium]
        )
    }
}
