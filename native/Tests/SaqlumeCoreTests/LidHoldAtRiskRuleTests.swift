import Foundation
import XCTest
@testable import SaqlumeCore

/// The one warning about the lid hold that can arrive before the harm.
///
/// The charger going in under a shut lid kills the hold seventy seconds later:
/// `PowerChime` takes a display wake it cannot satisfy, hangs for its whole
/// timeout, and when it expires `powerd` writes zero over the bit Saqlume holds.
/// Measured and reproduced on 2026-09-17 — see
/// `docs/records/2026-09-17-what-wipes-the-lid-bit-report.md`. Nothing can
/// stop it, so the seventy seconds are the whole product.
final class LidHoldAtRiskRuleTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_777_000_000)

    /// The case it exists for.
    func testTheChargerGoingInUnderAShutLidWarnsAtOnce() throws {
        let engine = RuleEngine(rules: [DefaultRules.lidHoldAtRisk])

        let transitions = engine.evaluate(
            input: try input(at: base, attached: true, holding: true, lidClosed: true),
            at: base
        )

        XCTAssertEqual(transitions.map(\.kind), [.opened])
        XCTAssertEqual(transitions.first?.reason?.code, .lidHoldAtRiskFromCharger)
    }

    /// No waiting: by the time a duration had passed, a good part of the seventy
    /// seconds would be gone.
    func testItDoesNotWaitForTheConditionToHold() {
        XCTAssertEqual(DefaultRules.lidHoldAtRisk.duration, 0)
    }

    /// The owner is looking at the screen, and `PowerChime` lets its display wake
    /// go within the second because there is a display to wake. Nothing happens
    /// and nothing is said.
    func testAnOpenLidIsNothingToWarnAbout() throws {
        let engine = RuleEngine(rules: [DefaultRules.lidHoldAtRisk])

        let transitions = engine.evaluate(
            input: try input(at: base, attached: true, holding: true, lidClosed: false),
            at: base
        )

        XCTAssertTrue(transitions.isEmpty, "warned about a lid the owner is looking at")
    }

    /// A lid nobody is holding shut has nothing to lose when the bit is wiped.
    func testNoHoldIsNothingToWarnAbout() throws {
        let engine = RuleEngine(rules: [DefaultRules.lidHoldAtRisk])

        let transitions = engine.evaluate(
            input: try input(at: base, attached: true, holding: false, lidClosed: true),
            at: base
        )

        XCTAssertTrue(transitions.isEmpty, "warned while holding nothing")
    }

    /// The narrowing that keeps this rule quiet. Pulling the charger out creates
    /// no assertion for `powerd` to count, so its decision never moves and the
    /// bit is never rewritten: two runs on 2026-09-17 sat four minutes each under
    /// a shut lid on battery with nothing happening at all.
    func testPullingTheChargerOutSaysNothing() throws {
        let engine = RuleEngine(rules: [DefaultRules.lidHoldAtRisk])

        let transitions = engine.evaluate(
            input: try input(at: base, attached: false, holding: true, lidClosed: true),
            at: base
        )

        XCTAssertTrue(transitions.isEmpty, "warned about a charger coming out")
    }

    /// A cycle that could not read the lid at all says nothing rather than
    /// calling an open incident recovered — the silence every lid rule keeps.
    func testACycleThatCouldNotReadTheLidSaysNothing() throws {
        let engine = RuleEngine(rules: [DefaultRules.lidHoldAtRisk])

        let transitions = engine.evaluate(
            input: try input(at: base, attached: true, holding: true, lidClosed: true, lidHold: false),
            at: base
        )

        XCTAssertTrue(transitions.isEmpty, "spoke on a cycle that read nothing")
    }

    /// It is an event, not a condition: it opens on the cycle that saw the
    /// charger go in and is gone on the next. The all-clear is never announced —
    /// by then the owner has either opened the lid or read the other rule.
    func testItOpensAndClosesItselfAndOnlyTheOpeningIsAnnounced() throws {
        let engine = RuleEngine(rules: [DefaultRules.lidHoldAtRisk])
        var announced: [RuleTransitionKind: Bool] = [:]

        for (offset, attached) in [(0.0, true), (5.0, false)] as [(Double, Bool)] {
            let at = base.addingTimeInterval(offset)
            for transition in engine.evaluate(
                input: try input(at: at, attached: attached, holding: true, lidClosed: true),
                at: at
            ) {
                announced[transition.kind] = transition.isAnnounced
            }
        }

        XCTAssertEqual(announced[.opened], true)
        XCTAssertEqual(announced[.recovered], false, "the all-clear says nothing worth a message")
        XCTAssertEqual(DefaultRules.lidHoldAtRisk.announces, .openingOnly)
    }

    /// A firm hold cannot be broken by the charger going in — the bit is wiped
    /// just the same and the machine stays awake, measured 2026-09-19. Warning
    /// about a break that cannot happen teaches the owner to distrust warnings.
    func testAFirmHoldSaysNothingWhenTheChargerGoesIn() throws {
        let engine = RuleEngine(rules: [DefaultRules.lidHoldAtRisk])

        let transitions = engine.evaluate(
            input: try input(
                at: base,
                attached: true,
                holding: true,
                lidClosed: true,
                firm: true
            ),
            at: base
        )

        XCTAssertTrue(transitions.isEmpty, "warned about a break that cannot happen")
    }

    /// The same cycle without the grant is the case the rule exists for.
    func testAFragileHoldStillWarnsWhenTheChargerGoesIn() throws {
        let engine = RuleEngine(rules: [DefaultRules.lidHoldAtRisk])

        let transitions = engine.evaluate(
            input: try input(
                at: base,
                attached: true,
                holding: true,
                lidClosed: true,
                firm: false
            ),
            at: base
        )

        XCTAssertEqual(transitions.map(\.kind), [.opened])
        XCTAssertEqual(transitions.first?.reason?.code, .lidHoldAtRiskFromCharger)
    }

    private func input(
        at date: Date,
        attached: Bool,
        holding: Bool,
        lidClosed: Bool,
        lidHold: Bool = true,
        firm: Bool = false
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
            agents: [],
            lidHold: lidHold ? LidHoldRuleInput(
                isHoldingLid: holding,
                refusal: holding ? nil : .notEnabled,
                lidIsClosed: lidClosed,
                battery: BatteryReading(
                    percent: 100, isCharging: attached, isOnWallPower: attached
                ),
                closedLidFor: nil,
                lidTimeLimit: nil,
                holdIsFirm: firm,
                wallPowerJustAttached: attached
            ) : nil,
            sensitivities: [DefaultRules.lidHoldAtRisk.id: .medium]
        )
    }
}
