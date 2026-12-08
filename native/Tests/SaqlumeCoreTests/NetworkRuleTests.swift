import Foundation
import XCTest
@testable import SaqlumeCore

/// The rule that speaks when the machine can no longer turn a name into an
/// address while agents are working.
///
/// The case it exists for is measured, not imagined: on 2026-09-07 the Mac spent
/// twenty-two minutes with its lid shut and its path perfectly satisfied, and
/// every agent died of `ENOTFOUND` within seconds because `mDNSResponder` had
/// begun answering `no DNS service`. See
/// `docs/records/2026-09-09-network-gone-rule-design.md`.
final class NetworkRuleTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_777_000_000)

    func testItOpensOnceTheNamesHaveBeenGoneLongEnough() throws {
        let engine = RuleEngine(rules: [DefaultRules.networkGone])

        let immediate = engine.evaluate(
            input: try input(at: base, hasNameService: false, agentIsWorking: true),
            at: base
        )
        let later = engine.evaluate(
            input: try input(
                at: base.addingTimeInterval(61),
                hasNameService: false,
                agentIsWorking: true
            ),
            at: base.addingTimeInterval(61)
        )

        XCTAssertTrue(immediate.isEmpty, "a blip is not an outage")
        XCTAssertEqual(later.map(\.kind), [.opened])
        XCTAssertEqual(later.first?.reason?.code, .networkGone)
    }

    /// Half of the condition, and not a decoration: a Mac with nothing running may
    /// be off the network as long as it likes.
    func testAMachineWithNoAgentsIsAllowedToHaveNoNames() throws {
        let engine = RuleEngine(rules: [DefaultRules.networkGone])

        for offset in [0.0, 61.0, 600.0] {
            let at = base.addingTimeInterval(offset)
            let transitions = engine.evaluate(
                input: try input(at: at, hasNameService: false, agentIsWorking: false),
                at: at
            )
            XCTAssertTrue(transitions.isEmpty, "opened with nobody working, at \(offset)")
        }
    }

    /// Two silences that are not «the network is fine». A cycle that could not ask
    /// the store, and a cycle in which the process scan did not run — the second
    /// matters as much as the first, because «nobody is working» is half the
    /// condition and a missing scan does not mean nobody is.
    func testAReadingThatFailedIsNotAnOutage() throws {
        let engine = RuleEngine(rules: [DefaultRules.networkGone])

        let unread = engine.evaluate(
            input: try input(at: base, hasNameService: nil, agentIsWorking: true),
            at: base
        )
        let unscanned = engine.evaluate(
            input: try input(
                at: base.addingTimeInterval(61),
                hasNameService: false,
                agentIsWorking: nil
            ),
            at: base.addingTimeInterval(61)
        )

        XCTAssertTrue(unread.isEmpty)
        XCTAssertTrue(unscanned.isEmpty)
    }

    /// The agents finishing does not end this. While the names are still gone the
    /// all-clear could not be delivered anyway, and it would be claiming an end to
    /// something that has not ended.
    func testAgentsFinishingDoesNotCloseIt() throws {
        let engine = RuleEngine(rules: [DefaultRules.networkGone])
        _ = engine.evaluate(
            input: try input(at: base, hasNameService: false, agentIsWorking: true),
            at: base
        )
        _ = engine.evaluate(
            input: try input(
                at: base.addingTimeInterval(61),
                hasNameService: false,
                agentIsWorking: true
            ),
            at: base.addingTimeInterval(61)
        )

        let afterTheyStop = engine.evaluate(
            input: try input(
                at: base.addingTimeInterval(300),
                hasNameService: false,
                agentIsWorking: false
            ),
            at: base.addingTimeInterval(300)
        )

        XCTAssertFalse(
            afterTheyStop.contains { $0.kind == .recovered },
            "the outage is not over because the work is"
        )
    }

    /// The one thing that closes it, and the sentence it closes with.
    func testTheNamesComingBackIsWhatClosesIt() throws {
        let engine = RuleEngine(rules: [DefaultRules.networkGone])
        _ = engine.evaluate(
            input: try input(at: base, hasNameService: false, agentIsWorking: true),
            at: base
        )
        _ = engine.evaluate(
            input: try input(
                at: base.addingTimeInterval(61),
                hasNameService: false,
                agentIsWorking: true
            ),
            at: base.addingTimeInterval(61)
        )

        let back = engine.evaluate(
            input: try input(
                at: base.addingTimeInterval(1_321),
                hasNameService: true,
                agentIsWorking: true
            ),
            at: base.addingTimeInterval(1_321)
        )

        XCTAssertEqual(back.map(\.kind), [.recovered])
        XCTAssertEqual(back.first?.reason?.code, .networkBack)
        XCTAssertEqual(back.first?.reason?.minutes, 22, "how long it actually held")
    }

    /// The half the rule cannot see for itself. The Wi-Fi aerials are in the lid,
    /// so a shut lid is what took the network away — and by the time it comes back
    /// the lid is open, because opening it is what brought the network back. The
    /// cause in the all-clear can only have come from the observation that opened
    /// the incident.
    func testTheAllClearNamesTheLidTheOutageBeganUnder() throws {
        let engine = RuleEngine(rules: [DefaultRules.networkGone])
        for offset in [0.0, 61.0] {
            let at = base.addingTimeInterval(offset)
            _ = engine.evaluate(
                input: try input(
                    at: at,
                    hasNameService: false,
                    agentIsWorking: true,
                    lidIsHeldShut: true
                ),
                at: at
            )
        }

        let back = engine.evaluate(
            input: try input(
                at: base.addingTimeInterval(1_321),
                hasNameService: true,
                agentIsWorking: true,
                lidIsHeldShut: false
            ),
            at: base.addingTimeInterval(1_321)
        )

        XCTAssertEqual(back.first?.reason?.code, .networkBackAfterLidClosed)
        XCTAssertEqual(back.first?.openedReason?.code, .networkGoneWithLidClosed)
    }

    /// Nothing of this rule reaches the owner's phone except the all-clear: while
    /// the condition holds, the notification would travel the network that is
    /// missing.
    func testOnlyTheAllClearIsEverAnnounced() throws {
        let engine = RuleEngine(rules: [DefaultRules.networkGone])
        var announced: [RuleTransitionKind: Bool] = [:]
        for (offset, names) in [(0.0, false), (61.0, false), (1_321.0, true)] {
            let at = base.addingTimeInterval(offset)
            for transition in engine.evaluate(
                input: try input(at: at, hasNameService: names, agentIsWorking: true),
                at: at
            ) {
                announced[transition.kind] = transition.isAnnounced
            }
        }

        XCTAssertEqual(announced[.opened], false)
        XCTAssertEqual(announced[.recovered], true)
        XCTAssertEqual(DefaultRules.networkGone.announces, .recoveryOnly)
    }

    func testTheWaitIsShorterWhenTheOwnerAsksForMore() throws {
        XCTAssertEqual(DefaultRules.nameServiceWindow(.high), 30)
        XCTAssertEqual(DefaultRules.nameServiceWindow(.medium), 60)
        XCTAssertEqual(DefaultRules.nameServiceWindow(.low), 120)

        let engine = RuleEngine(rules: [DefaultRules.networkGone])
        _ = engine.evaluate(
            input: try input(
                at: base,
                hasNameService: false,
                agentIsWorking: true,
                sensitivity: .high
            ),
            at: base
        )
        let atThirtyOne = engine.evaluate(
            input: try input(
                at: base.addingTimeInterval(31),
                hasNameService: false,
                agentIsWorking: true,
                sensitivity: .high
            ),
            at: base.addingTimeInterval(31)
        )

        XCTAssertEqual(atThirtyOne.map(\.kind), [.opened])
    }

    /// A minute of no network is not an outage this rule can report, and the
    /// arithmetic is not close. The daemon looks every five seconds, so the first
    /// cycle that sees no names lands somewhere inside the first five; the engine
    /// starts counting from that cycle and opens on the first later cycle at or
    /// past the window. With the window and the outage both a minute, the last
    /// cycle that still sees no names is the one at fifty-five or sixty, and
    /// fifty-five is not sixty. Then the names come back, the waiting is thrown
    /// away, and nothing is written or said — which is exactly what the owner saw
    /// on 2026-09-09 when he pulled the network for a minute and his phone stayed
    /// quiet.
    ///
    /// The rule is behaving as designed here. The instruction was wrong, not the
    /// code: a proof of this rule has to outlast its own window.
    func testAnOutageAsLongAsTheWindowIsNeverReported() throws {
        let engine = RuleEngine(rules: [DefaultRules.networkGone])
        var transitions: [RuleTransition] = []

        // The names go at zero and come back at sixty; the daemon's own cadence.
        for tick in stride(from: 0.0, through: 120.0, by: 5.0) {
            let at = base.addingTimeInterval(tick)
            transitions += engine.evaluate(
                input: try input(
                    at: at,
                    hasNameService: !(tick >= 0 && tick < 60),
                    agentIsWorking: true
                ),
                at: at
            )
        }

        XCTAssertTrue(
            transitions.isEmpty,
            "a minute-long outage produced \(transitions.map(\.kind))"
        )
    }

    /// The same proof from the other side, so the pair states where the edge is
    /// rather than only that it exists: five seconds more of outage — one more
    /// cycle — and the owner gets both the incident and the all-clear.
    func testFiveSecondsMoreOfOutageIsReported() throws {
        let engine = RuleEngine(rules: [DefaultRules.networkGone])
        var transitions: [RuleTransition] = []

        for tick in stride(from: 0.0, through: 120.0, by: 5.0) {
            let at = base.addingTimeInterval(tick)
            transitions += engine.evaluate(
                input: try input(
                    at: at,
                    hasNameService: !(tick >= 0 && tick < 65),
                    agentIsWorking: true
                ),
                at: at
            )
        }

        XCTAssertEqual(transitions.map(\.kind), [.opened, .recovered])
        XCTAssertEqual(transitions.last?.reason?.code, .networkBack)
    }

    private func input(
        at date: Date,
        hasNameService: Bool?,
        agentIsWorking: Bool?,
        lidIsHeldShut: Bool = false,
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
            // `nil` is a scan that did not run; an empty list is a machine with
            // nobody working on it. The rule reads the two differently.
            agents: agentIsWorking.map { working in
                working
                    ? [AgentRuleInput(
                        targetIdentity: "agent-a",
                        cpuCores: CoreEquivalents(cores: 0.1),
                        identicalDescendantCount: 0
                    )]
                    : []
            },
            lidHold: LidHoldRuleInput(
                isHoldingLid: lidIsHeldShut,
                refusal: lidIsHeldShut ? nil : .notEnabled,
                lidIsClosed: lidIsHeldShut,
                battery: nil,
                closedLidFor: nil,
                lidTimeLimit: nil
            ),
            hasNameService: hasNameService,
            sensitivities: [DefaultRules.networkGone.id: sensitivity]
        )
    }
}
