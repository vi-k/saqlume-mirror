import Foundation
import XCTest
@testable import SaqlumeCore

/// The decision is a pure function, and that is the whole reason a table of
/// cases can stand in for a Mac with a lid.
final class SleepDecisionTests: XCTestCase {
    // MARK: - The idle assertion, which the lid never overrides

    func testIdleHoldFollowsTheModeAsItAlwaysHas() {
        XCTAssertTrue(decide(mode: .always, agents: 0).holdIdle)
        XCTAssertFalse(decide(mode: .off, agents: 5).holdIdle)
        XCTAssertTrue(decide(mode: .agentsOnly, agents: 1).holdIdle)
        XCTAssertFalse(decide(mode: .agentsOnly, agents: 0).holdIdle)
    }

    func testLidIsNeverHeldHarderThanTheAssertion() {
        // Off means the Mac is allowed to sleep, and a lid held under it would
        // be a promise the owner switched off.
        let intent = decide(mode: .off, agents: 5, lidHold: true)

        XCTAssertFalse(intent.holdIdle)
        XCTAssertFalse(intent.holdLid)
        XCTAssertEqual(intent.lidRefusal, .noAgents)
    }

    /// The count comes from the snapshot the daemon has just built. A negative one
    /// means that count is wrong, and the two readings of it are not equally safe:
    /// "no agents" releases the hold under a Mac that has agents on it. The
    /// controller used to refuse such a count outright; now the decision reads it
    /// the way that cannot hurt.
    func testANonsenseAgentCountIsReadAsAgentsRatherThanAsIdle() {
        let intent = decide(mode: .agentsOnly, agents: -1)

        XCTAssertTrue(intent.holdIdle)
        XCTAssertFalse(intent.releaseMayWait)
    }

    /// Waiting is right for a lull between agents and wrong for every other
    /// release, and the controller is told which one this is.
    /// A run for while the owner is away keeps the agents-only mode's idle
    /// hold as a working agent does, and its end may wait as theirs (task
    /// 152, choice 1A); the other modes are as they were, and the lid is
    /// held only as the owner allowed.
    func testARunForWhileTheOwnerIsAwayHoldsIdleSleepInTheAgentsOnlyMode() {
        let wants = SleepDecision.decide(
            SleepInputs(mode: .agentsOnly, activeAgentCount: 0, lidHoldEnabled: false, awayRunWants: true),
            previous: .none)
        XCTAssertTrue(wants.holdIdle)
        XCTAssertFalse(wants.holdLid)
        XCTAssertFalse(wants.releaseMayWait)
        XCTAssertFalse(SleepDecision.decide(
            SleepInputs(mode: .off, activeAgentCount: 0, lidHoldEnabled: false, awayRunWants: true),
            previous: .none).holdIdle)
        XCTAssertFalse(decide(mode: .agentsOnly, agents: 0).holdIdle)
    }

    func testOnlyAgentsRunningOutMayWait() {
        XCTAssertTrue(decide(mode: .agentsOnly, agents: 0).releaseMayWait)
        XCTAssertFalse(decide(mode: .off, agents: 0).releaseMayWait)
        XCTAssertFalse(decide(mode: .agentsOnly, agents: 1, thermal: .critical).releaseMayWait)
        XCTAssertFalse(decide(mode: .agentsOnly, agents: 1, lidHold: false).releaseMayWait)
    }

    // MARK: - The opt-in

    func testLidIsNotHeldWithoutItsOwnConsent() {
        let intent = decide(mode: .always, agents: 3, lidHold: false)

        XCTAssertTrue(intent.holdIdle)
        XCTAssertFalse(intent.holdLid)
        XCTAssertEqual(intent.lidRefusal, .notEnabled)
    }

    func testLidIsHeldWhenAskedForAndNothingObjects() {
        let intent = decide(mode: .agentsOnly, agents: 1, lidHold: true)

        XCTAssertTrue(intent.holdIdle)
        XCTAssertTrue(intent.holdLid)
        XCTAssertNil(intent.lidRefusal)
    }

    func testAgentsRunningOutReleasesTheLidAndNamesWhy() {
        let intent = decide(mode: .agentsOnly, agents: 0, lidHold: true)

        XCTAssertFalse(intent.holdLid)
        XCTAssertEqual(intent.lidRefusal, .noAgents)
    }

    // MARK: - Heat

    func testHeatReleasesTheLidAtSerious() {
        XCTAssertTrue(decide(thermal: .nominal).holdLid)
        XCTAssertTrue(decide(thermal: .fair).holdLid)
        XCTAssertFalse(decide(thermal: .serious).holdLid)
        XCTAssertEqual(decide(thermal: .serious).lidRefusal, .thermal)
        XCTAssertEqual(decide(thermal: .critical).lidRefusal, .thermal)
    }

    func testHeatComesBackOnlyAtNominal() {
        let released = decide(thermal: .serious)
        // Fair is where a Mac under a working agent sits most of the time, so
        // returning there would put the valve straight back on its threshold.
        let stillReleased = decide(thermal: .fair, previous: released)
        let resumed = decide(thermal: .nominal, previous: released)

        XCTAssertFalse(stillReleased.holdLid)
        XCTAssertEqual(stillReleased.lidRefusal, .thermal)
        XCTAssertTrue(resumed.holdLid)
    }

    func testHeatDoesNotStickOnceItHasComeBack() {
        let released = decide(thermal: .serious)
        let resumed = decide(thermal: .nominal, previous: released)
        let warmAgain = decide(thermal: .fair, previous: resumed)

        XCTAssertTrue(warmAgain.holdLid)
    }

    // MARK: - Charge

    func testChargeReleasesTheLidBelowTwenty() {
        XCTAssertTrue(decide(battery: reading(21)).holdLid)
        XCTAssertTrue(decide(battery: reading(20)).holdLid)
        XCTAssertFalse(decide(battery: reading(19.9)).holdLid)
        XCTAssertEqual(decide(battery: reading(19.9)).lidRefusal, .battery)
    }

    func testChargeComesBackAtTwentyFiveOrOnceItIsGoingUpAgain() {
        let released = decide(battery: reading(15))
        let stillReleased = decide(battery: reading(22), previous: released)
        let resumed = decide(battery: reading(25), previous: released)
        let charging = decide(battery: reading(5, charging: true), previous: released)

        XCTAssertFalse(stillReleased.holdLid)
        XCTAssertEqual(stillReleased.lidRefusal, .battery)
        XCTAssertTrue(resumed.holdLid)
        XCTAssertTrue(charging.holdLid)
    }

    func testAChargeThatIsGoingUpIsNotAChargeAboutToRunOut() {
        XCTAssertTrue(decide(battery: reading(1, charging: true)).holdLid)
    }

    /// The valve used to read wall power as «the charge cannot run out», which
    /// switched it off in the one case it was for: a charger that cannot keep up
    /// under load leaves the Mac on AC while the charge falls the whole way
    /// down, and nothing about the power state ever changes to say so.
    func testWallPowerThatIsNotKeepingUpNoLongerHidesTheDrain() {
        let intent = decide(battery: reading(15, charging: false))

        XCTAssertFalse(intent.holdLid)
        XCTAssertEqual(intent.lidRefusal, .battery)
    }

    // MARK: - The clock

    func testTheLidIsHeldUntilTheBudgetIsSpent() {
        XCTAssertTrue(decide(closedFor: 3_599, limit: 3_600).holdLid)
        XCTAssertFalse(decide(closedFor: 3_600, limit: 3_600).holdLid)
        XCTAssertEqual(decide(closedFor: 3_600, limit: 3_600).lidRefusal, .timeLimit)
    }

    func testNoLimitIsNoLimit() {
        XCTAssertTrue(decide(closedFor: 86_400, limit: nil).holdLid)
    }

    /// An open lid is not a stretch at all, however long the hold has stood: the
    /// owner is sitting in front of the screen, and there is nothing to limit.
    func testAnOpenLidSpendsNoBudget() {
        XCTAssertTrue(decide(closedFor: nil, limit: 1).holdLid)
    }

    /// Without this the next sampling cycle hands the hold straight back and the
    /// limit means nothing at all.
    func testASpentBudgetIsNotHandedBackWhileTheLidIsStillShut() {
        let spent = decide(closedFor: 3_600, limit: 3_600)
        // The daemon counts the stretch from when it began, so the number keeps
        // climbing; the case that matters is the one where it does not.
        let stillShut = decide(closedFor: 10, limit: 3_600, previous: spent)

        XCTAssertFalse(stillShut.holdLid)
        XCTAssertEqual(stillShut.lidRefusal, .timeLimit)
    }

    func testOpeningTheLidGivesTheBudgetBack() {
        let spent = decide(closedFor: 3_600, limit: 3_600)
        let opened = decide(closedFor: nil, limit: 3_600, previous: spent)
        let shutAgain = decide(closedFor: 5, limit: 3_600, previous: opened)

        XCTAssertTrue(opened.holdLid)
        XCTAssertTrue(shutAgain.holdLid)
    }

    /// The clock names no risk it measured, so when something that did applies
    /// too, that is the reason worth showing.
    func testAMeasuredReasonIsNamedBeforeTheClock() {
        let intent = decide(thermal: .critical, closedFor: 86_400, limit: 60)

        XCTAssertEqual(intent.lidRefusal, .thermal)
    }

    func testAMachineWithNoBatteryIsNotAMachineAboutToRunOut() {
        let intent = decide(battery: nil)

        XCTAssertTrue(intent.holdLid)
        XCTAssertNil(intent.lidRefusal)
    }

    /// Linux, task 113: a battery is listed and its charge will not open.
    /// Nobody knows it is not the machine in the bag running out.
    func testABatteryWhoseChargeCannotBeReadDoesNotHoldTheLid() {
        let intent = SleepDecision.decide(
            SleepInputs(mode: .agentsOnly, activeAgentCount: 1, lidHoldEnabled: true, battery: nil, batteryUnreadable: true),
            previous: .none)

        XCTAssertFalse(intent.holdLid)
        XCTAssertEqual(intent.lidRefusal, .battery)
        XCTAssertTrue(intent.holdIdle, "the lid is let go, the agents still keep the machine awake")
    }

    // MARK: - Both valves at once

    func testHeatIsNamedBeforeCharge() {
        // Either would do; the point is that the reason shown is stable rather
        // than whichever check happened to run last.
        let intent = decide(thermal: .critical, battery: reading(3))

        XCTAssertEqual(intent.lidRefusal, .thermal)
    }

    func testConsentIsNamedBeforeEverythingElse() {
        let intent = decide(
            mode: .agentsOnly,
            agents: 0,
            lidHold: false,
            thermal: .critical,
            battery: reading(1)
        )

        XCTAssertEqual(intent.lidRefusal, .notEnabled)
    }

    // MARK: - Helpers

    private func reading(_ percent: Double, charging: Bool = false) -> BatteryReading {
        BatteryReading(percent: percent, isCharging: charging, isOnWallPower: charging)
    }

    private func decide(
        mode: SleepMode = .agentsOnly,
        agents: Int = 1,
        lidHold: Bool = true,
        thermal: ThermalLevel = .nominal,
        battery: BatteryReading? = nil,
        closedFor: TimeInterval? = nil,
        limit: TimeInterval? = nil,
        previous: SleepIntent = .none
    ) -> SleepIntent {
        SleepDecision.decide(
            SleepInputs(
                mode: mode,
                activeAgentCount: agents,
                lidHoldEnabled: lidHold,
                thermal: thermal,
                battery: battery,
                closedLidFor: closedFor,
                lidTimeLimit: limit
            ),
            previous: previous
        )
    }
}

/// The route the compact panel writes sleep through.
///
/// Its own route rather than the settings object, like muting and pinning: two
/// windows sending settings whole would race each other for every field in it.
final class SetSleepChoicesRouteTests: XCTestCase {
    func testEachFieldTravelsOnItsOwnAndBothTravelTogether() throws {
        XCTAssertEqual(
            try decode(["sleep_mode": .string("always")]),
            .setSleepChoices(mode: .always, lidHoldEnabled: nil)
        )
        XCTAssertEqual(
            try decode(["lid_hold_enabled": .bool(true)]),
            .setSleepChoices(mode: nil, lidHoldEnabled: true)
        )
        XCTAssertEqual(
            try decode(["sleep_mode": .string("agents_only"), "lid_hold_enabled": .bool(false)]),
            .setSleepChoices(mode: .agentsOnly, lidHoldEnabled: false)
        )
    }

    /// A request that asks for nothing is a caller that has lost track of what
    /// it is doing.
    func testAnEmptyRequestIsRefused() {
        XCTAssertThrowsError(try decode([:]))
    }

    /// The opposite of what `update_settings` does with a word it cannot place,
    /// and the difference is what the word is doing there: in the settings object
    /// it is one field among twenty, and here it is the whole request.
    func testAModeThisBuildCannotNameIsRefusedRatherThanIgnored() {
        XCTAssertThrowsError(try decode(["sleep_mode": .string("a_later_build")]))
    }

    func testAnUnknownFieldIsRefusedLikeTheOtherNarrowRoutes() {
        XCTAssertThrowsError(
            try decode(["sleep_mode": .string("off"), "surprise": .bool(true)])
        )
    }

    private func decode(_ payload: [String: JSONValue]) throws -> HelperRouteRequest {
        try HelperRouteRequest.decode(
            kind: .setSleepChoices,
            payload: payload
        )
    }
}
