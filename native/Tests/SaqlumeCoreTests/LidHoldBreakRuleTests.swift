import Foundation
import XCTest
@testable import SaqlumeCore

/// The rule that speaks when the Mac slept while the lid hold was standing.
///
/// The hold is one machine-wide bit with no owner and no reference count. It is
/// renewed once a second, and on 2026-09-09 the kernel latched Clamshell Sleep
/// about a millisecond after something cleared it: the Mac slept in a bag with
/// agents running and Saqlume said nothing, because it believed it was holding.
/// See `docs/records/2026-09-09-lid-hold-break-design.md`.
final class LidHoldBreakRuleTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_777_000_000)

    /// The harm this exists for, and the sentence it earns: the kernel named the
    /// shut lid as the cause.
    func testASleepUnderAStandingHoldOpensAtOnce() throws {
        let engine = RuleEngine(rules: [DefaultRules.lidHoldBroken])

        let transitions = engine.evaluate(
            input: try input(at: base, slept: 840, heldLid: true, clamshell: true),
            at: base
        )

        XCTAssertEqual(transitions.map(\.kind), [.opened])
        XCTAssertEqual(transitions.first?.reason?.code, .lidHoldBrokenByClamshell)
        XCTAssertEqual(
            transitions.first?.measurements.first(where: { $0.subject == .sleepLength })?.number,
            840,
            "how long it slept, which the engine does not own"
        )
    }

    /// No waiting. Every other rule watches a condition that has to last; this one
    /// watches something that has already happened, and a wait would only delay
    /// the news by a cycle.
    func testItDoesNotWaitForTheConditionToHold() {
        XCTAssertEqual(DefaultRules.lidHoldBroken.duration, 0)
    }

    /// The kernel naming something we did not expect is no reason to keep quiet
    /// about a sleep that should not have happened. The sentence changes; the
    /// silence does not come back.
    func testAnUnexpectedCauseStillSpeaks() throws {
        let engine = RuleEngine(rules: [DefaultRules.lidHoldBroken])

        let transitions = engine.evaluate(
            input: try input(at: base, slept: 300, heldLid: false, clamshell: false, wasHolding: true),
            at: base
        )

        XCTAssertEqual(transitions.map(\.kind), [.opened])
        XCTAssertEqual(transitions.first?.reason?.code, .lidHoldBroken)
    }

    /// The narrowing that keeps this rule honest. A Mac is allowed to sleep, and
    /// a Mac whose hold Saqlume itself let go — battery, heat, the budget — is
    /// sleeping exactly as it was told to. `lid_hold_ending` already says that.
    func testASleepWeAgreedToIsNotABreak() throws {
        let engine = RuleEngine(rules: [DefaultRules.lidHoldBroken])

        let transitions = engine.evaluate(
            input: try input(at: base, slept: 840, heldLid: false, clamshell: true, wasHolding: false),
            at: base
        )

        XCTAssertTrue(transitions.isEmpty, "spoke about a sleep it had agreed to")
    }

    /// A machine that did not sleep has nothing to report, and a cycle that could
    /// not tell is not a cycle in which nothing happened.
    func testNoSleepIsNothingToSay() throws {
        let engine = RuleEngine(rules: [DefaultRules.lidHoldBroken])

        XCTAssertTrue(engine.evaluate(
            input: try input(at: base, slept: nil, heldLid: true, clamshell: false),
            at: base
        ).isEmpty)
    }

    /// It is an event, not a condition: it opens on the cycle that noticed and is
    /// gone on the next one. The owner hears the opening and nothing else — there
    /// is no all-clear to give, because the hold stands again within the second.
    func testItOpensAndClosesItselfAndOnlyTheOpeningIsAnnounced() throws {
        let engine = RuleEngine(rules: [DefaultRules.lidHoldBroken])
        var announced: [RuleTransitionKind: Bool] = [:]

        for (offset, slept) in [(0.0, TimeInterval(840)), (5.0, nil)] as [(Double, TimeInterval?)] {
            let at = base.addingTimeInterval(offset)
            for transition in engine.evaluate(
                input: try input(at: at, slept: slept, heldLid: true, clamshell: true),
                at: at
            ) {
                announced[transition.kind] = transition.isAnnounced
            }
        }

        XCTAssertEqual(announced[.opened], true)
        XCTAssertEqual(announced[.recovered], false, "the all-clear says nothing worth a message")
        XCTAssertEqual(DefaultRules.lidHoldBroken.announces, .openingOnly)
    }

    private func input(
        at date: Date,
        slept: TimeInterval?,
        heldLid: Bool,
        clamshell: Bool,
        wasHolding: Bool? = nil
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
            lidHold: LidHoldRuleInput(
                isHoldingLid: heldLid,
                refusal: heldLid ? nil : .notEnabled,
                lidIsClosed: heldLid,
                battery: nil,
                closedLidFor: nil,
                lidTimeLimit: nil
            ),
            sleepGap: slept.map {
                SleepGapRuleInput(
                    seconds: $0,
                    // What the hold was doing when the machine went down, which is
                    // not what it is doing now: waking is what puts it back.
                    holdWasStanding: wasHolding ?? heldLid,
                    kernelBlamedTheLid: clamshell
                )
            },
            sensitivities: [DefaultRules.lidHoldBroken.id: .medium]
        )
    }
}
