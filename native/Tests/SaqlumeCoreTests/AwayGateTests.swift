import Foundation
import XCTest
@testable import SaqlumeCore

/// R8: a run for while the owner is away does not start on battery or hot,
/// and the thresholds are the sleep decision's, hysteresis included.
final class AwayGateTests: XCTestCase {
    private let away = PresenceReading(away: true, why: .locked, since: Date(timeIntervalSince1970: 0))
    private let here = PresenceReading(away: false, why: nil, since: Date(timeIntervalSince1970: 0))
    private let wall = BatteryReading(percent: 80, isCharging: true, isOnWallPower: true)
    private let battery = BatteryReading(percent: 80, isCharging: false, isOnWallPower: false)

    private func gate(
        _ presence: PresenceReading?, thermal: ThermalLevel = .nominal,
        battery: BatteryReading? = nil, previous: AwayGateReading? = nil
    ) -> AwayGateReading {
        AwayGate.verdict(presence, thermal: thermal, battery: battery, previous: previous)
    }

    func testAnAwayOwnerOnTheMainsAndCoolOpensTheGate() {
        XCTAssertNil(gate(away, battery: wall).hold)
        XCTAssertNil(gate(away, thermal: .fair, battery: wall).hold)
    }

    /// The Mac is kept awake for such a run only on the wall and cool, the
    /// owner here or not: on battery with the owner at the Mac, no.
    func testTheMacIsKeptAwakeForSuchARunOnlyOnTheWallAndCool() {
        XCTAssertFalse(AwayGate.mayHold(gate(here, battery: battery), battery: battery))
        XCTAssertTrue(AwayGate.mayHold(gate(here, battery: wall), battery: wall))
        XCTAssertFalse(AwayGate.mayHold(gate(away, thermal: .serious, battery: wall), battery: wall))
        XCTAssertTrue(AwayGate.mayHold(gate(away, battery: nil), battery: nil))
    }

    func testADesktopWithoutABatteryIsNotHeldByIt() {
        XCTAssertNil(gate(away, battery: nil).hold)
    }

    func testTheOwnerAtTheMacHoldsIt() {
        XCTAssertEqual(gate(here, battery: wall).hold, .ownerHere)
        XCTAssertEqual(gate(nil, battery: wall).hold, .ownerHere, "presence never read")
    }

    func testOnBatteryThereIsNoStart() {
        XCTAssertEqual(gate(away, battery: battery).hold, .onBattery)
    }

    func testOnTheMainsAtSeriousThereIsNoStart() {
        XCTAssertEqual(gate(away, thermal: .serious, battery: wall).hold, .hot)
        XCTAssertEqual(gate(away, thermal: .critical, battery: wall).hold, .hot)
    }

    func testTheChargerTakenOutMidwayClosesTheGate() {
        let open = gate(away, battery: wall)
        XCTAssertNil(open.hold)
        XCTAssertEqual(gate(away, battery: battery, previous: open).hold, .onBattery)
    }

    func testTheReasonsStandInOrder() {
        XCTAssertEqual(gate(here, thermal: .critical, battery: battery).hold, .ownerHere)
        XCTAssertEqual(gate(away, thermal: .critical, battery: battery).hold, .hot)
    }

    func testHeatComesBackOnlyAtNominalAsTheSleepDecisionDoes() {
        let hot = gate(away, thermal: .serious, battery: wall)
        XCTAssertTrue(hot.hot)
        let fair = gate(away, thermal: .fair, battery: wall, previous: hot)
        XCTAssertEqual(fair.hold, .hot)
        let nominal = gate(away, thermal: .nominal, battery: wall, previous: fair)
        XCTAssertNil(nominal.hold)
        XCTAssertNil(gate(away, thermal: .fair, battery: wall, previous: nominal).hold)
    }

    /// The owner at the Mac names one reason, and the heat behind it is not
    /// forgotten: whoever asks about heat asks it of `hot`, not of the reason.
    func testTheOwnerHereDoesNotHideTheHeat() {
        let hot = gate(here, thermal: .serious, battery: battery)
        XCTAssertEqual(hot.hold, .ownerHere)
        XCTAssertTrue(hot.hot)
        XCTAssertFalse(AwayGate.powerAllows(battery))
        XCTAssertTrue(gate(here, thermal: .fair, battery: wall, previous: hot).hot)
    }

    func testPowerAllowsAnythingButABatteryOffTheMains() {
        XCTAssertTrue(AwayGate.powerAllows(nil))
        XCTAssertTrue(AwayGate.powerAllows(wall))
        XCTAssertTrue(AwayGate.powerAllows(BatteryReading(percent: 100, isCharging: false, isOnWallPower: true)))
        XCTAssertFalse(AwayGate.powerAllows(battery))
    }

    func testTheHeatThresholdIsTheSleepDecisions() {
        XCTAssertEqual(
            SleepDecision.thermalAllows(.serious, released: false),
            !gate(away, thermal: .serious, battery: wall).hot
        )
        XCTAssertFalse(SleepDecision.thermalAllows(.fair, released: true))
        XCTAssertTrue(SleepDecision.thermalAllows(.fair, released: false))
    }
}
