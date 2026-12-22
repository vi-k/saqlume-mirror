import Foundation
import XCTest
@testable import SaqlumeCore

/// The daemon's half of the time limit: how long the lid has been shut.
///
/// The rule itself is a pure function and lives in `SleepDecisionTests`. What is
/// here is the counting — which lid state starts a stretch, which ends it, and
/// what an unanswered lid is taken to mean.
final class LidHoldTimeLimitTests: XCTestCase {
    func testAShutLidSpendsTheBudgetAndAnOpenOneGivesItBack() async throws {
        let controller = RecordingSleepController()
        let clamshell = FixtureClamshell(closed: true)
        let fixture = try DaemonFixture(
            // Always, so the case is about the lid rather than about whether the
            // fixture happens to have an agent process in it.
            settings: Settings(
                sleepMode: .always,
                lidHoldEnabled: true,
                lidHoldTimeLimitSeconds: 60,
                monitoringEnabled: true
            ),
            sleepController: { _ in controller },
            clamshell: clamshell
        )
        defer { fixture.remove() }
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        let held = try XCTUnwrap(controller.intents.last)

        fixture.clock.advance(by: 61)
        await running.daemon.runSamplingCycle()
        let spent = try XCTUnwrap(controller.intents.last)

        clamshell.set(closed: false)
        await running.daemon.runSamplingCycle()
        let afterOpening = try XCTUnwrap(controller.intents.last)

        await running.runtime.shutdown()

        XCTAssertTrue(held.holdLid)
        XCTAssertFalse(spent.holdLid)
        XCTAssertEqual(spent.lidRefusal, .timeLimit)
        XCTAssertTrue(afterOpening.holdLid, "opening the lid ends the stretch")
    }

    /// Linux, task 113: a battery is there and its charge will not open.
    /// The lid is let go as at a low charge; no battery at all holds on.
    func testABatteryThatCannotBeReadLetsTheLidGoAndNoBatteryDoesNot() async throws {
        let controller = RecordingSleepController()
        let battery = FixtureBattery(reading: nil)
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .always, lidHoldEnabled: true, monitoringEnabled: true),
            sleepController: { _ in controller },
            clamshell: FixtureClamshell(closed: true),
            battery: battery
        )
        defer { fixture.remove() }
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        let noBattery = try XCTUnwrap(controller.intents.last)
        battery.unreadable = true
        await running.daemon.runSamplingCycle()
        let unreadable = try XCTUnwrap(controller.intents.last)
        await running.runtime.shutdown()

        XCTAssertTrue(noBattery.holdLid)
        XCTAssertFalse(unreadable.holdLid)
        XCTAssertEqual(unreadable.lidRefusal, .battery)
    }

    /// Linux, task 113: the holder's word on whether its release puts the
    /// laptop to sleep reaches the rule that says so.
    func testTheHoldersWordOnTheReleaseReachesTheRule() async throws {
        let controller = RecordingSleepController()
        controller.releaseSleeps = false
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .always, lidHoldEnabled: true, monitoringEnabled: true),
            sleepController: { _ in controller },
            clamshell: FixtureClamshell(closed: true)
        )
        defer { fixture.remove() }
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        let input = await running.daemon.lastLidHold
        await running.runtime.shutdown()

        XCTAssertEqual(input?.releaseSleeps, false)
    }

    /// Linux, task 113: the holder's word on its firmness and on whether a
    /// shut lid nobody holds sleeps reaches the rules: a hold firm by itself
    /// is one the charger cannot break, even refused, and the Mac's default
    /// is a lid that sleeps.
    func testTheHoldersWordOnFirmnessAndTheShutLidReachesTheRules() async throws {
        let controller = RecordingSleepController()
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .always, lidHoldEnabled: true, monitoringEnabled: true),
            sleepController: { _ in controller },
            clamshell: FixtureClamshell(closed: true)
        )
        defer { fixture.remove() }
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        let mac = await running.daemon.lastLidHold
        controller.lidHoldFirmAlone = true
        controller.closedLidSleeps = false
        await running.daemon.runSamplingCycle()
        let linux = await running.daemon.lastLidHold
        await running.runtime.shutdown()

        XCTAssertEqual(mac?.holdIsFirm, false)
        XCTAssertEqual(mac?.closedLidSleeps, true)
        XCTAssertEqual(linux?.holdIsFirm, true)
        XCTAssertEqual(linux?.closedLidSleeps, false)
    }

    /// A hold that stands with the lid up spends nothing. The owner is sitting
    /// in front of the screen, and there is nothing there to limit.
    func testAnOpenLidSpendsNothingHoweverLongTheHoldStands() async throws {
        let controller = RecordingSleepController()
        let fixture = try DaemonFixture(
            settings: Settings(
                sleepMode: .always,
                lidHoldEnabled: true,
                lidHoldTimeLimitSeconds: 60,
                monitoringEnabled: true
            ),
            sleepController: { _ in controller },
            clamshell: FixtureClamshell(closed: false)
        )
        defer { fixture.remove() }
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        fixture.clock.advance(by: 6_000)
        await running.daemon.runSamplingCycle()
        let intent = try XCTUnwrap(controller.intents.last)

        await running.runtime.shutdown()

        XCTAssertTrue(intent.holdLid)
    }

    /// A guard against a reading that lied must not be switched off by a reading
    /// that lied, so a kernel that will not answer for the lid is taken to mean
    /// the lid is shut.
    func testALidTheKernelWillNotAnswerForCountsAsShut() async throws {
        let controller = RecordingSleepController()
        let fixture = try DaemonFixture(
            settings: Settings(
                sleepMode: .always,
                lidHoldEnabled: true,
                lidHoldTimeLimitSeconds: 60,
                monitoringEnabled: true
            ),
            sleepController: { _ in controller },
            clamshell: FixtureClamshell(closed: nil)
        )
        defer { fixture.remove() }
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        fixture.clock.advance(by: 61)
        await running.daemon.runSamplingCycle()
        let intent = try XCTUnwrap(controller.intents.last)

        await running.runtime.shutdown()

        XCTAssertFalse(intent.holdLid)
        XCTAssertEqual(intent.lidRefusal, .timeLimit)
    }

    /// Zero is the owner asking for no limit, and it has to survive the trip
    /// through the decision as an absence rather than as a budget of nothing.
    func testNoLimitReachesTheDecisionAsNoLimit() async throws {
        let controller = RecordingSleepController()
        let fixture = try DaemonFixture(
            settings: Settings(
                sleepMode: .always,
                lidHoldEnabled: true,
                lidHoldTimeLimitSeconds: 0,
                monitoringEnabled: true
            ),
            sleepController: { _ in controller },
            clamshell: FixtureClamshell(closed: true)
        )
        defer { fixture.remove() }
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        fixture.clock.advance(by: 90_000)
        await running.daemon.runSamplingCycle()
        let intent = try XCTUnwrap(controller.intents.last)

        await running.runtime.shutdown()

        XCTAssertTrue(intent.holdLid)
    }
}
