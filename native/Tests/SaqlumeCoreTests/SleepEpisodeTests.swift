import Foundation
import XCTest
@testable import SaqlumeCore

/// What the helper makes of a Mac that will not stay awake.
///
/// Driven by the shape of 2026-09-13, which is the only shape this has been
/// seen in and the one the numbers below come from. The lid put the Mac down at
/// 07:24:19 for two seconds; from then until the owner opened it at 10:13 the
/// machine ran a cycle of maintenance sleeps of nine to seventeen minutes with
/// three-quarters of a minute of dark wake between them. The owner got nine
/// messages, and not one of them named the lid. See
/// `docs/records/2026-09-13-lid-hold-cleared-by-powerd-report.md`.
final class SleepEpisodeTests: XCTestCase {
    /// The sleeps that follow a break are the same trouble, not nine of them.
    ///
    /// Saqlume can do nothing about a Mac that is already asleep: the hold it
    /// renews is renewed in the seconds of dark wake and the machine goes down
    /// again regardless. One thing went wrong, and the owner hears about it
    /// once.
    func testABreakIsToldOnceHoweverManyTimesMaintenanceTakesTheMacDownAgain() async throws {
        let fixture = try DaemonFixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await setHold(running, standing: true)

        // A first call has no previous cycle to measure against.
        _ = await running.daemon.sleepGapSinceLastCycle()
        let breaking = await sleepCycle(running, fixture, awakeFor: 44, asleepFor: 543)
        let second = await sleepCycle(running, fixture, awakeFor: 60, asleepFor: 937)
        let third = await sleepCycle(running, fixture, awakeFor: 45, asleepFor: 949)
        await running.runtime.shutdown()

        XCTAssertEqual(breaking?.minutes, 9, "the break itself is told")
        XCTAssertNil(second, "the same trouble, still going on")
        XCTAssertNil(third, "and still")
    }

    /// The kernel names the lid once, at the sleep the lid caused, and writes
    /// over it at the next sleep for any other reason.
    ///
    /// That sleep was two seconds long — under the threshold that makes a sleep
    /// worth noticing at all — so by the time there was anything to report,
    /// `"Last Sleep Reason"` said `Maintenance Sleep` and the sentence the owner
    /// read blamed nothing.
    func testTheKernelsWordOnTheLidOutlivesTheSleepsThatOverwriteIt() async throws {
        let facts = FixtureClamshellFacts(lastSleepWasClamshell: true)
        let fixture = try DaemonFixture(clamshellFacts: facts)
        defer { fixture.remove() }
        let running = try await fixture.start()
        await setHold(running, standing: true)
        _ = await running.daemon.sleepGapSinceLastCycle()

        // The lid puts it down for two seconds. Too short to report, long
        // enough to be the reason for everything that follows.
        let tooShortToReport = await sleepCycle(running, fixture, awakeFor: 5, asleepFor: 2)
        facts.set(lastSleepWasClamshell: false)
        let reported = await sleepCycle(running, fixture, awakeFor: 44, asleepFor: 543)
        await running.runtime.shutdown()

        XCTAssertNil(tooShortToReport, "two seconds is not news")
        XCTAssertEqual(reported?.kernelBlamedTheLid, true, "but the lid is why")
    }

    /// A Mac that woke up properly and later broke its hold again has a second
    /// story to tell. The dark wakes between maintenance sleeps are under a
    /// minute; the system's own cap on them is three. Being awake for longer
    /// than that is a Mac that was awake, not one on its way back down.
    func testABreakAfterTheMacHasReallyWokenUpIsToldAgain() async throws {
        let fixture = try DaemonFixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await setHold(running, standing: true)
        _ = await running.daemon.sleepGapSinceLastCycle()
        let first = await sleepCycle(running, fixture, awakeFor: 44, asleepFor: 543)

        let afterARealWake = await sleepCycle(running, fixture, awakeFor: 900, asleepFor: 600)
        await running.runtime.shutdown()

        XCTAssertNotNil(first)
        XCTAssertEqual(afterARealWake?.minutes, 10, "a second break is a second story")
    }

    /// Being awake is not being awake with the hold standing. A hold the owner
    /// took back and gave again is a new story whatever the clock says.
    func testTakingTheHoldAgainStartsANewStory() async throws {
        let fixture = try DaemonFixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await setHold(running, standing: true)
        _ = await running.daemon.sleepGapSinceLastCycle()
        let first = await sleepCycle(running, fixture, awakeFor: 44, asleepFor: 543)

        await setHold(running, standing: false)
        _ = await sleepCycle(running, fixture, awakeFor: 30, asleepFor: 600)
        await setHold(running, standing: true)
        _ = await running.daemon.sleepGapSinceLastCycle()
        let afterTheHoldCameBack = await sleepCycle(
            running, fixture, awakeFor: 30, asleepFor: 720
        )
        await running.runtime.shutdown()

        XCTAssertNotNil(first)
        XCTAssertEqual(afterTheHoldCameBack?.minutes, 12)
    }

    /// Linux, task 113: the hold the last cycle saw was let go before the
    /// machine slept, as the debounced release after the agents finish is,
    /// and logind's word says so. The sleep Saqlume asked for is no break.
    func testTheSystemsWordOnTheHoldAtSleepOutranksTheLastCycle() async throws {
        let controller = RecordingSleepController()
        controller.holdStoodAtLastSleep = false
        let fixture = try DaemonFixture(sleepController: { _ in controller })
        defer { fixture.remove() }
        let running = try await fixture.start()
        await setHold(running, standing: true)
        _ = await running.daemon.sleepGapSinceLastCycle()

        let released = await sleepCycle(running, fixture, awakeFor: 44, asleepFor: 543)
        controller.holdStoodAtLastSleep = true
        let broken = await sleepCycle(running, fixture, awakeFor: 900, asleepFor: 600)
        await running.runtime.shutdown()

        XCTAssertEqual(released?.holdWasStanding, false, "a sleep after the release")
        XCTAssertEqual(broken?.holdWasStanding, true, "the hold stood: a break")
    }

    /// The hold as the rules read it. Set here rather than reached through a
    /// sampling cycle: these cases are about the gap detector, and driving the
    /// whole decision to arrive at one boolean would hide what they are testing.
    private func setHold(_ running: RunningDaemon, standing: Bool) async {
        await running.daemon.shared.set(sleepState: SleepState(
            isPreventingSystemSleep: standing,
            isHoldingLid: standing,
            lidRefusal: standing ? nil : .noAgents,
            releasePending: false,
            lastError: nil
        ))
    }

    /// One cycle of the machine: some time awake, then a sleep, then the read
    /// the helper makes on the far side of it.
    private func sleepCycle(
        _ running: RunningDaemon,
        _ fixture: DaemonFixture,
        awakeFor: TimeInterval,
        asleepFor: TimeInterval
    ) async -> SleepGapRuleInput? {
        fixture.clock.advance(by: awakeFor)
        _ = await running.daemon.sleepGapSinceLastCycle()
        fixture.clock.sleep(for: asleepFor)
        return await running.daemon.sleepGapSinceLastCycle()
    }
}
