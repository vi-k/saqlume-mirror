import Foundation
import XCTest
@testable import SaqlumeCore

final class SleepControllerTests: XCTestCase {
    func testLastErrorFollowsTheLatestOperationInsteadOfSticking() throws {
        let assertions = FakeSleepAssertions()
        let controller = SleepController(assertions: assertions)
        _ = try controller.apply(intent: .holdingIdle)
        assertions.releaseError = SleepFixtureError.refused

        let afterRefusedRelease = try controller.apply(intent: .stopped)
        assertions.releaseError = nil
        let afterSuccessfulCreate = try controller.apply(intent: .holdingIdle)

        XCTAssertNotNil(afterRefusedRelease.lastError)
        XCTAssertNil(afterSuccessfulCreate.lastError)
    }

    func testHoldingCreatesOneAssertionHoweverOftenItIsAsked() throws {
        let fixture = SleepFixture()

        let first = try fixture.controller.apply(intent: .holdingIdle)
        let repeated = try fixture.controller.apply(intent: .holdingIdle)

        XCTAssertTrue(first.isPreventingSystemSleep)
        XCTAssertTrue(repeated.isPreventingSystemSleep)
        XCTAssertEqual(fixture.assertions.activeAssertionCount, 1)
        XCTAssertEqual(fixture.assertions.createCount, 1)
        XCTAssertEqual(
            fixture.assertions.creationReasons,
            ["saqlume is supervising active coding agents"]
        )
    }

    func testAgentsRunningOutReleasesAfterDebounce() throws {
        let fixture = SleepFixture()
        _ = try fixture.controller.apply(intent: .holdingIdle)

        let pending = try fixture.controller.apply(intent: .agentsGone)
        fixture.clock.advance(by: 4)
        let stillPending = try fixture.controller.apply(intent: .agentsGone)
        fixture.clock.advance(by: 1)
        let released = try fixture.controller.apply(intent: .agentsGone)

        XCTAssertTrue(pending.releasePending)
        XCTAssertTrue(stillPending.isPreventingSystemSleep)
        XCTAssertFalse(released.isPreventingSystemSleep)
        XCTAssertFalse(released.releasePending)
        XCTAssertEqual(fixture.assertions.activeAssertionCount, 0)
    }

    func testAgentsRunningOutReleasesWithoutAnotherApplyAfterDebounce() throws {
        let fixture = SleepFixture()
        _ = try fixture.controller.apply(intent: .holdingIdle)
        _ = try fixture.controller.apply(intent: .agentsGone)

        fixture.clock.advance(by: 5)

        XCTAssertEqual(fixture.assertions.activeAssertionCount, 0)
    }

    func testHoldingAgainCancelsPendingReleaseAndKeepsAssertion() throws {
        let fixture = SleepFixture()
        _ = try fixture.controller.apply(intent: .holdingIdle)
        _ = try fixture.controller.apply(intent: .agentsGone)

        let state = try fixture.controller.apply(intent: .holdingIdle)
        fixture.clock.advance(by: 10)
        let later = try fixture.controller.apply(intent: .holdingIdle)

        XCTAssertTrue(state.isPreventingSystemSleep)
        XCTAssertFalse(state.releasePending)
        XCTAssertTrue(later.isPreventingSystemSleep)
        XCTAssertEqual(fixture.assertions.createCount, 1)
    }

    func testStoppingReleasesImmediately() throws {
        let fixture = SleepFixture()
        _ = try fixture.controller.apply(intent: .holdingIdle)

        let state = try fixture.controller.apply(intent: .stopped)

        XCTAssertFalse(state.isPreventingSystemSleep)
        XCTAssertFalse(state.releasePending)
        XCTAssertEqual(fixture.assertions.activeAssertionCount, 0)
    }

    func testReleaseFailureRemainsVisibleInState() throws {
        let fixture = SleepFixture()
        _ = try fixture.controller.apply(intent: .holdingIdle)
        fixture.assertions.releaseError = TestAssertionError.releaseFailed

        let state = try fixture.controller.apply(intent: .stopped)

        XCTAssertTrue(state.isPreventingSystemSleep)
        XCTAssertEqual(state.lastError, "The sleep assertion could not be released.")
        XCTAssertEqual(fixture.assertions.activeAssertionCount, 1)
    }

    /// A creation that fails leaves the Mac free to sleep under a working agent, and
    /// the caller has to hear about it: the daemon journals it, and the panel shows
    /// it beside the switch that is now telling the truth about nothing.
    func testAnAssertionThatCannotBeCreatedIsReportedAndStaysVisible() throws {
        let fixture = SleepFixture()
        fixture.assertions.createErrors = [.idle: TestAssertionError.createFailed]

        XCTAssertThrowsError(try fixture.controller.apply(intent: .holdingIdle)) {
            XCTAssertEqual(
                ($0 as? TestAssertionError)?.errorDescription,
                "The sleep assertion could not be created."
            )
        }

        // Stopping touches nothing when there is no assertion, so the state it
        // returns is the one the failed creation left behind.
        let state = try fixture.controller.apply(intent: .stopped)
        XCTAssertFalse(state.isPreventingSystemSleep)
        XCTAssertEqual(state.lastError, "The sleep assertion could not be created.")
        XCTAssertEqual(fixture.assertions.activeAssertionCount, 0)
    }

    // MARK: - The lid, which fails apart from the assertion

    func testTheLidIsHeldAndLetGoWithTheIntent() throws {
        let fixture = SleepFixture()

        let held = try fixture.controller.apply(intent: .holdingLid)
        let letGo = try fixture.controller.apply(intent: .holdingIdle)

        XCTAssertTrue(held.isHoldingLid)
        XCTAssertNil(held.lidRefusal)
        XCTAssertFalse(letGo.isHoldingLid)
        XCTAssertEqual(letGo.lidRefusal, .notEnabled)
        XCTAssertTrue(letGo.isPreventingSystemSleep)
        XCTAssertEqual(fixture.clamshell.releaseCount, 1)
    }

    /// The kernel bit behind the lid is shared with the system, which clears it
    /// around lid and display events. A hold asked for once is not a hold, so the
    /// controller asks on every cycle and the real one renews faster still.
    func testTheLidIsAskedForOnEveryCycleRatherThanOnlyOnTheWayIn() throws {
        let fixture = SleepFixture()

        _ = try fixture.controller.apply(intent: .holdingLid)
        _ = try fixture.controller.apply(intent: .holdingLid)
        _ = try fixture.controller.apply(intent: .holdingLid)

        XCTAssertEqual(fixture.clamshell.holdCount, 3)
    }

    /// Two mechanisms, two failures. A lid that will not hold must not take the
    /// assertion down with it: the Mac is still being kept awake with its lid up,
    /// which is the promise Saqlume has always made.
    func testALidThatWillNotHoldLeavesTheAssertionStanding() throws {
        let fixture = SleepFixture()
        fixture.clamshell.holdError = SleepControllerError.lidUnsupported(-536_870_212)

        let state = try fixture.controller.apply(intent: .holdingLid)

        XCTAssertTrue(state.isPreventingSystemSleep)
        XCTAssertFalse(state.isHoldingLid)
        XCTAssertEqual(state.lidRefusal, .unsupported)
        XCTAssertEqual(
            state.lastError,
            "This Mac would not allow a closed-lid hold (code -536870212)."
        )
        XCTAssertEqual(fixture.assertions.activeAssertionCount, 1)
    }

    /// Waiting five seconds is right for a lull between agents and wrong for a Mac
    /// that has just been called too hot to hold shut.
    func testASafetyValveReleasesTheLidWithoutWaitingOutTheDebounce() throws {
        let fixture = SleepFixture()
        _ = try fixture.controller.apply(intent: .holdingLid)

        let state = try fixture.controller.apply(intent: .tooHot)

        XCTAssertFalse(state.isHoldingLid)
        XCTAssertEqual(state.lidRefusal, .thermal)
        XCTAssertFalse(state.releasePending)
        XCTAssertEqual(fixture.clamshell.releaseCount, 1)
        // The agents are still working, so the assertion is untouched.
        XCTAssertTrue(state.isPreventingSystemSleep)
    }

    func testAgentsRunningOutTakesTheLidDownWithTheAssertion() throws {
        let fixture = SleepFixture()
        _ = try fixture.controller.apply(intent: .holdingLid)

        let pending = try fixture.controller.apply(intent: .agentsGone)
        XCTAssertTrue(pending.isHoldingLid, "one debounce covers both")
        fixture.clock.advance(by: 5)

        XCTAssertEqual(fixture.clamshell.releaseCount, 1)
        XCTAssertEqual(fixture.assertions.activeAssertionCount, 0)
    }

    // MARK: - The hold this process did not take

    /// The flag has no owner, no reference count, and outlives whoever raised it,
    /// so a helper that died holding the lid leaves the Mac unable to sleep with
    /// its lid shut until the next reboot. Putting that down used to happen blind
    /// in the constructor, which made every start a moment with the flag down —
    /// and the kernel latches `Clamshell Sleep` inside that moment and does not
    /// unlatch when the flag comes back. So a start that is going to hold puts
    /// nothing down first. See
    /// `docs/records/2026-09-09-lid-hold-cleared-by-own-tests-report.md`.
    func testAStartThatHoldsTheLidPutsDownNothingFirst() throws {
        let fixture = SleepFixture()

        let state = try fixture.controller.apply(intent: .holdingLid)

        XCTAssertEqual(fixture.clamshell.releaseCount, 0)
        XCTAssertEqual(fixture.clamshell.holdCount, 1)
        XCTAssertTrue(state.isHoldingLid)
    }

    /// The other half of the same rule. A start that is not going to hold is the
    /// only thing that can clear what a dead helper left standing, so it does —
    /// even though this process holds nothing of its own.
    func testAStartThatWillNotHoldTheLidClearsWhatItInherited() throws {
        let fixture = SleepFixture()

        let state = try fixture.controller.apply(intent: .tooHot)

        XCTAssertEqual(fixture.clamshell.releaseCount, 1)
        XCTAssertFalse(state.isHoldingLid)
        XCTAssertEqual(state.lidRefusal, .thermal)
    }

    func testWhatWasInheritedIsClearedOnceRatherThanOnEveryCycle() throws {
        let fixture = SleepFixture()

        _ = try fixture.controller.apply(intent: .tooHot)
        _ = try fixture.controller.apply(intent: .tooHot)
        _ = try fixture.controller.apply(intent: .tooHot)

        XCTAssertEqual(fixture.clamshell.releaseCount, 1)
    }

    /// A helper decides about sleep before it has counted anything: sleep is a
    /// stage of its own, and the first pass of the sampling loop runs with no
    /// snapshot and so reports no agents. That zero is the lull the debounce
    /// exists for, and an inherited hold has to wait it out too — otherwise a
    /// restart under a closed lid drops the flag at the one moment the kernel is
    /// deciding whether to sleep.
    func testAStartThatHasNotCountedAnythingYetWaitsBeforeClearing() throws {
        let fixture = SleepFixture()

        let pending = try fixture.controller.apply(intent: .agentsGone)
        XCTAssertTrue(pending.releasePending)
        XCTAssertEqual(fixture.clamshell.releaseCount, 0)

        fixture.clock.advance(by: 5)

        XCTAssertEqual(fixture.clamshell.releaseCount, 1)
    }

    /// And the case that wait is for: the real count arrives, it is not zero, and
    /// the flag was never touched at all.
    func testAStartWhoseCountArrivesInTimeNeverTouchesTheFlag() throws {
        let fixture = SleepFixture()
        _ = try fixture.controller.apply(intent: .agentsGone)

        _ = try fixture.controller.apply(intent: .holdingLid)
        fixture.clock.advance(by: 10)

        XCTAssertEqual(fixture.clamshell.releaseCount, 0)
        XCTAssertEqual(fixture.clamshell.holdCount, 1)
    }

    /// The kernel keeps a lid hold after the process that set it is gone, and no
    /// crash path can put it down. The orderly exit is the only chance there is.
    func testDeinitPutsDownALidHoldBecauseTheKernelWouldNot() throws {
        let clamshell = FakeClamshell()
        var controller: SleepController? = SleepController(
            assertions: FakeSleepAssertions(),
            clamshell: clamshell,
            clock: ManualSleepClock(),
            debounce: 5
        )
        _ = try controller?.apply(intent: .holdingLid)

        controller = nil

        XCTAssertEqual(clamshell.releaseCount, 1)
    }

    // MARK: - A hold firm by itself, and a stop that is no release (task 113)

    /// logind's inhibitor counts its holders: nothing beside it makes it
    /// firmer, and no flag is missing from it.
    func testAHoldFirmByItselfIsFirmWithoutAFlag() throws {
        let clamshell = FakeClamshell()
        clamshell.firmAlone = true
        let controller = SleepController(
            assertions: FakeSleepAssertions(), clamshell: clamshell, clock: ManualSleepClock(), debounce: 5)

        let state = try controller.apply(intent: .holdingLid)

        XCTAssertTrue(state.isHoldingLid)
        XCTAssertEqual(state.lidHoldFirmness, .firm)
    }

    func testAHoldWithoutAFlagIsFragileUnlessFirmByItself() throws {
        let controller = SleepController(
            assertions: FakeSleepAssertions(), clamshell: FakeClamshell(), clock: ManualSleepClock(), debounce: 5)

        XCTAssertEqual(try controller.apply(intent: .holdingLid).lidHoldFirmness, .fragileNoGrant)
    }

    /// The helper stopping is no word on the lid: Linux's holder puts a
    /// shut machine to sleep on a release, and must not on a stop.
    func testStoppingRelinquishesTheLidRatherThanReleasingIt() throws {
        let fixture = SleepFixture()
        fixture.clamshell.relinquishesApart = true
        _ = try fixture.controller.apply(intent: .holdingLid)

        fixture.controller.stop()

        XCTAssertEqual(fixture.clamshell.relinquishCount, 1)
        XCTAssertEqual(fixture.clamshell.releaseCount, 0)
        XCTAssertEqual(fixture.assertions.activeAssertionCount, 0)
        XCTAssertFalse(try fixture.controller.apply(intent: .stopped).isHoldingLid)
        XCTAssertEqual(fixture.clamshell.releaseCount, 0, "nothing is left to release after the stop")
    }

    /// What the holder says of the lid and of its last release reaches the
    /// window (task 113); the Mac's holder says nothing, and nothing goes.
    func testTheHoldersWordOnTheLidIsInTheState() throws {
        let fixture = SleepFixture()
        XCTAssertNil(try fixture.controller.apply(intent: .holdingLid).lidPresent)

        fixture.clamshell.present = true
        fixture.clamshell.releaseSleepsValue = false
        let state = try fixture.controller.apply(intent: .stopped)
        XCTAssertEqual(state.lidPresent, true)
        XCTAssertEqual(state.lidReleaseSleeps, false)
    }

    /// The owner choosing «may sleep» is the decision's release, a real one.
    func testTheOwnersSwitchReleasesTheLid() throws {
        let fixture = SleepFixture()
        fixture.clamshell.relinquishesApart = true
        _ = try fixture.controller.apply(intent: .holdingLid)

        _ = try fixture.controller.apply(intent: .stopped)

        XCTAssertEqual(fixture.clamshell.releaseCount, 1)
        XCTAssertEqual(fixture.clamshell.relinquishCount, 0)
    }

    func testDeinitRelinquishesTheLid() throws {
        let clamshell = FakeClamshell()
        clamshell.relinquishesApart = true
        var controller: SleepController? = SleepController(
            assertions: FakeSleepAssertions(), clamshell: clamshell, clock: ManualSleepClock(), debounce: 5)
        _ = try controller?.apply(intent: .holdingLid)

        controller = nil

        XCTAssertEqual(clamshell.relinquishCount, 1)
        XCTAssertEqual(clamshell.releaseCount, 0)
    }

    func testFailedRenewalStillReleasesTheHoldWhenTheOwnerDisablesIt() throws {
        let f = SleepFixture()
        _ = try f.controller.apply(intent: .holdingLid)
        f.clamshell.holdError = SleepControllerError.lidHoldFailed(1)
        _ = try f.controller.apply(intent: .holdingLid)

        _ = try f.controller.apply(intent: .stopped)

        XCTAssertEqual(f.clamshell.releaseCount, 1, "the renewal timer must be cancelled")
    }

    func testFailedReleaseAfterFailedRenewalIsRetried() throws {
        let f = SleepFixture()
        _ = try f.controller.apply(intent: .holdingLid)
        f.clamshell.holdError = SleepControllerError.lidHoldFailed(1)
        _ = try f.controller.apply(intent: .holdingLid)
        f.clamshell.releaseError = SleepControllerError.lidReleaseFailed(2)
        _ = try f.controller.apply(intent: .stopped)

        f.clamshell.releaseError = nil
        _ = try f.controller.apply(intent: .stopped)

        XCTAssertEqual(f.clamshell.releaseCount, 1)
    }

    func testDeinitReleasesTheHoldEvenAfterItsRenewalFailed() throws {
        let clamshell = FakeClamshell()
        var controller: SleepController? = SleepController(
            assertions: FakeSleepAssertions(), clamshell: clamshell, clock: ManualSleepClock()
        )
        _ = try controller?.apply(intent: .holdingLid)
        clamshell.holdError = SleepControllerError.lidHoldFailed(1)
        _ = try controller?.apply(intent: .holdingLid)

        controller = nil

        XCTAssertEqual(clamshell.releaseCount, 1)
    }

    /// The bit behind the lid belongs to nobody, and `powerd` writes it from a
    /// model of its own that our writes are invisible to. On 2026-09-13 that
    /// model reached zero, `powerd` cleared the bit, and the kernel latched
    /// `Clamshell Sleep` a millisecond later — see
    /// `docs/records/2026-09-13-lid-hold-cleared-by-powerd-report.md`. The
    /// assertion is held so that model never reaches zero while we hold.
    func testHoldingTheLidTakesTheAssertionThatKeepsPowerdFromClearingTheBit() throws {
        let f = SleepFixture()

        _ = try f.controller.apply(intent: .holdingLid)

        XCTAssertEqual(f.assertions.activeKinds, [.idle, .system])
    }

    /// The bit is written every cycle because the system moves it; the
    /// assertion is reference counted and stays where it was put.
    func testTheLidAssertionIsTakenOnceHoweverOftenTheBitIsRenewed() throws {
        let f = SleepFixture()

        _ = try f.controller.apply(intent: .holdingLid)
        _ = try f.controller.apply(intent: .holdingLid)
        _ = try f.controller.apply(intent: .holdingLid)

        XCTAssertEqual(f.assertions.createdKinds.filter { $0 == .system }.count, 1)
        XCTAssertEqual(f.clamshell.holdCount, 3, "the bit itself is still renewed")
    }

    func testLettingTheLidGoReleasesItsAssertionAndKeepsTheIdleOne() throws {
        let f = SleepFixture()
        _ = try f.controller.apply(intent: .holdingLid)

        _ = try f.controller.apply(intent: .holdingIdle)

        XCTAssertTrue(f.assertions.createdKinds.contains(.system), "it was taken")
        XCTAssertEqual(f.assertions.activeKinds, [.idle], "and put down with the bit")
    }

    /// The assertion guards someone else's decision; it is not the hold. One
    /// that cannot be created is worth saying out loud and worth nothing else —
    /// the bit is still ours to set, and setting it is still better than not.
    func testAnAssertionThatWillNotBeCreatedDoesNotUndoTheLidHold() throws {
        let f = SleepFixture()
        f.assertions.createErrors = [.system: SleepFixtureError.refused]

        let state = try f.controller.apply(intent: .holdingLid)

        XCTAssertTrue(state.isHoldingLid)
        XCTAssertEqual(f.clamshell.holdCount, 1)
        XCTAssertNotNil(state.lastError)
    }

    func testDeinitPutsDownTheLidAssertionWithTheHold() throws {
        let assertions = FakeSleepAssertions()
        var controller: SleepController? = SleepController(
            assertions: assertions, clamshell: FakeClamshell(), clock: ManualSleepClock()
        )
        _ = try controller?.apply(intent: .holdingLid)
        XCTAssertTrue(assertions.createdKinds.contains(.system), "it was taken")

        controller = nil

        XCTAssertEqual(assertions.activeAssertionCount, 0)
    }

    /// These reach the owner, so they are read here rather than left to whatever
    /// `String(describing:)` would have made of the case names.
    func testEverySleepFailureSaysWhatWentWrongInPlainEnglish() {
        XCTAssertEqual(
            SleepControllerError.assertionCreateFailed(-536_870_212).errorDescription,
            "The system sleep assertion could not be created (code -536870212)."
        )
        XCTAssertEqual(
            SleepControllerError.assertionReleaseFailed(1).errorDescription,
            "The system sleep assertion could not be released (code 1)."
        )
        XCTAssertEqual(
            SleepControllerError.lidHoldFailed(2).errorDescription,
            "The closed lid could not be held awake (code 2)."
        )
        XCTAssertEqual(
            SleepControllerError.lidReleaseFailed(3).errorDescription,
            "The closed-lid hold could not be released (code 3)."
        )
        XCTAssertEqual(
            SleepControllerError.lidUnsupported(4).errorDescription,
            "This Mac would not allow a closed-lid hold (code 4)."
        )
    }

    /// The clock every other case replaces with a manual one. The debounce is the only
    /// thing standing between a momentary lull between agents and a Mac that goes to
    /// sleep, so what actually cancels a scheduled release is worth reading once.
    func testTheRealClockRunsWhatItScheduled() {
        let clock = DispatchSleepClock()
        let ran = expectation(description: "a scheduled action ran")

        _ = clock.schedule(after: 0) { ran.fulfill() }

        wait(for: [ran], timeout: 5)
    }

    func testACancelledScheduleDoesNotRunEvenAfterItsDeadlinePasses() {
        let clock = DispatchSleepClock()
        let cancelledRan = SleepRunFlag()
        let later = expectation(description: "a later action on the same queue ran")

        let cancellation = clock.schedule(after: 0.05) { cancelledRan.mark() }
        cancellation.cancel()
        // One queue, one order: the later action running means the cancelled one's
        // deadline is behind us rather than still ahead of the assertion. Waiting on
        // that instead of on an inverted expectation keeps the case from spending its
        // whole timeout proving a negative.
        _ = clock.schedule(after: 0.1) { later.fulfill() }

        wait(for: [later], timeout: 5)
        XCTAssertFalse(cancelledRan.wasSet)
    }

    // MARK: - The privileged half

    /// Strongest first: there must be no instant where the bit stands and the
    /// flag that survives `powerd` does not.
    func testHoldingTheLidRaisesThePrivilegedFlagBeforeTheBit() throws {
        let fixture = SleepFixture()

        let state = try fixture.controller.apply(intent: .holdingLid)

        XCTAssertEqual(state.lidHoldFirmness, .firm)
        XCTAssertEqual(fixture.flag.raiseCount, 1)
        XCTAssertEqual(fixture.log.all, [.flagRaised, .bitHeld])
    }

    /// The case of a machine where the owner never ran the grant script: the
    /// hold is what it always was, and the panel is told so.
    func testAMissingGrantLeavesTheLidHeldFragilyRatherThanNotAtAll() throws {
        let fixture = SleepFixture()
        fixture.flag.raiseError = SystemSleepFlagError.notGranted

        let state = try fixture.controller.apply(intent: .holdingLid)

        XCTAssertTrue(state.isHoldingLid)
        XCTAssertEqual(state.lidHoldFirmness, .fragileNoGrant)
        XCTAssertEqual(fixture.clamshell.holdCount, 1)
    }

    func testAFailedPrivilegedWriteIsReportedAndTheBitStillHolds() throws {
        let fixture = SleepFixture()
        fixture.flag.raiseError = SystemSleepFlagError.readbackDisagrees

        let state = try fixture.controller.apply(intent: .holdingLid)

        XCTAssertTrue(state.isHoldingLid)
        XCTAssertEqual(state.lidHoldFirmness, .fragileFailed)
        XCTAssertNotNil(state.lastError)
    }

    /// The field describes the latest operation, so a hold that went through
    /// clears what the failed one before it left behind.
    func testAFirmHoldClearsTheErrorTheFailedOneLeft() throws {
        let fixture = SleepFixture()
        fixture.flag.raiseError = SystemSleepFlagError.readbackDisagrees
        _ = try fixture.controller.apply(intent: .holdingLid)
        fixture.flag.raiseError = nil

        let state = try fixture.controller.apply(intent: .holdingLid)

        XCTAssertEqual(state.lidHoldFirmness, .firm)
        XCTAssertNil(state.lastError)
    }

    /// No bit, no flag: a state that says the lid is not held must not leave the
    /// machine unable to sleep.
    func testABitThatWillNotHoldTakesThePrivilegedFlagDownWithIt() throws {
        let fixture = SleepFixture()
        fixture.clamshell.holdError = SleepFixtureError.refused

        let state = try fixture.controller.apply(intent: .holdingLid)

        XCTAssertFalse(state.isHoldingLid)
        XCTAssertNil(state.lidHoldFirmness)
        XCTAssertEqual(fixture.flag.lowerCount, 1)
    }

    /// Mirrors the way in: dropping the flag first would let `powerd` recompute
    /// and the machine sleep a moment before we meant it to.
    func testLettingTheLidGoLowersTheFlagAfterTheBit() throws {
        let fixture = SleepFixture()
        _ = try fixture.controller.apply(intent: .holdingLid)
        fixture.log.clear()

        _ = try fixture.controller.apply(intent: .stopped)

        XCTAssertEqual(fixture.log.all, [.bitReleased, .flagLowered])
    }

    /// Anyone may lower a machine-wide flag, so standing once is not standing.
    func testTheFlagIsAskedForOnEveryCycleSoAnOutsideLoweringIsUndone() throws {
        let fixture = SleepFixture()
        _ = try fixture.controller.apply(intent: .holdingLid)

        _ = try fixture.controller.apply(intent: .holdingLid)

        XCTAssertEqual(fixture.flag.raiseCount, 2)
    }

    /// A flag a killed helper left behind is put down by the first decision that
    /// says not to hold — never at start, which is the 2026-09-09 mistake.
    func testAStartThatWillNotHoldTheLidLowersTheFlagItInherited() throws {
        let fixture = SleepFixture()

        _ = try fixture.controller.apply(intent: .stopped)

        XCTAssertEqual(fixture.flag.lowerCount, 1)
    }

    func testAStartThatHoldsTheLidLowersNothing() throws {
        let fixture = SleepFixture()

        _ = try fixture.controller.apply(intent: .holdingLid)

        XCTAssertEqual(fixture.flag.lowerCount, 0)
    }

    func testDeinitLowersThePrivilegedFlagBecauseNobodyElseWill() throws {
        let flag = FakeSystemSleepFlag()
        do {
            let controller = SleepController(
                assertions: FakeSleepAssertions(),
                clamshell: FakeClamshell(),
                flag: flag,
                clock: ManualSleepClock(),
                debounce: 5
            )
            _ = try controller.apply(intent: .holdingLid)
        }

        XCTAssertEqual(flag.lowerCount, 1)
    }

    // MARK: - A lowering that did not go through

    /// The bit is down and the flag is not, and the flag is sleep turned off
    /// for the whole machine, lid open or shut. Nobody else will lower it, so
    /// the next decision not to hold tries again (`tool/sleep_model/`, world
    /// `lower_fails`).
    func testAFailedLoweringIsTriedAgainByTheNextDecision() throws {
        let fixture = SleepFixture()
        _ = try fixture.controller.apply(intent: .holdingLid)
        fixture.flag.lowerError = SystemSleepFlagError.readbackDisagrees
        _ = try fixture.controller.apply(intent: .stopped)
        fixture.flag.lowerError = nil

        _ = try fixture.controller.apply(intent: .stopped)

        XCTAssertEqual(fixture.flag.lowerCount, 2)
        XCTAssertFalse(fixture.flag.standing)
    }

    /// Only the flag is owed. The bit went down with the release, and zero
    /// written over it again would undo whoever holds the lid since: `powerd`,
    /// or another app.
    func testRetryingTheFlagLeavesTheBitAlone() throws {
        let fixture = SleepFixture()
        _ = try fixture.controller.apply(intent: .holdingLid)
        fixture.flag.lowerError = SystemSleepFlagError.commandFailed(1)
        _ = try fixture.controller.apply(intent: .stopped)

        _ = try fixture.controller.apply(intent: .stopped)
        _ = try fixture.controller.apply(intent: .stopped)

        XCTAssertEqual(fixture.flag.lowerCount, 3)
        XCTAssertEqual(fixture.clamshell.releaseCount, 1)
    }

    /// The release was waited out already. What is owed is the rest of it, not
    /// a new one, and it does not wait the debounce again.
    func testAgentsRunningOutRetriesTheFlagWithoutWaitingAgain() throws {
        let fixture = SleepFixture()
        _ = try fixture.controller.apply(intent: .holdingLid)
        fixture.flag.lowerError = SystemSleepFlagError.readbackDisagrees
        _ = try fixture.controller.apply(intent: .agentsGone)
        fixture.clock.advance(by: 5)
        XCTAssertEqual(fixture.flag.lowerCount, 1)
        fixture.flag.lowerError = nil

        let state = try fixture.controller.apply(intent: .agentsGone)

        XCTAssertEqual(fixture.flag.lowerCount, 2)
        XCTAssertFalse(state.releasePending)
    }

    /// A hold asked for again takes the flag over rather than lowering it: the
    /// flag is wanted again, and the release that hold owes puts it down.
    func testHoldingAgainTakesTheOwedFlagOver() throws {
        let fixture = SleepFixture()
        _ = try fixture.controller.apply(intent: .holdingLid)
        fixture.flag.lowerError = SystemSleepFlagError.readbackDisagrees
        _ = try fixture.controller.apply(intent: .stopped)
        fixture.flag.lowerError = nil

        _ = try fixture.controller.apply(intent: .holdingLid)
        XCTAssertEqual(fixture.flag.lowerCount, 1)
        _ = try fixture.controller.apply(intent: .stopped)

        XCTAssertEqual(fixture.flag.lowerCount, 2)
        XCTAssertFalse(fixture.flag.standing)
    }

    /// The orderly exit is the flag's last chance as much as the bit's, and a
    /// flag still owed is lowered there with no bit written.
    func testDeinitLowersAFlagStillOwed() throws {
        let flag = FakeSystemSleepFlag()
        let clamshell = FakeClamshell()
        do {
            let controller = SleepController(
                assertions: FakeSleepAssertions(),
                clamshell: clamshell,
                flag: flag,
                clock: ManualSleepClock(),
                debounce: 5
            )
            _ = try controller.apply(intent: .holdingLid)
            flag.lowerError = SystemSleepFlagError.readbackDisagrees
            _ = try controller.apply(intent: .stopped)
            flag.lowerError = nil
        }

        XCTAssertEqual(flag.lowerCount, 2)
        XCTAssertEqual(clamshell.releaseCount, 1)
    }

    /// A copy of the helper — a test home, `verify_bundle.sh` — is handed no
    /// privileged half at all, and holds the lid with the bit alone rather than
    /// touching a flag that belongs to the machine. See `HelperInstallation`.
    func testAHelperCopyHoldsTheLidWithTheBitAlone() throws {
        let clamshell = FakeClamshell()
        let controller = SleepController(
            assertions: FakeSleepAssertions(),
            clamshell: clamshell,
            flag: nil,
            clock: ManualSleepClock(),
            debounce: 5
        )

        let state = try controller.apply(intent: .holdingLid)

        XCTAssertTrue(state.isHoldingLid)
        XCTAssertEqual(state.lidHoldFirmness, .fragileNoGrant)
        XCTAssertEqual(clamshell.holdCount, 1)
    }

    func testDeinitReleasesOwnedAssertion() throws {
        let clock = ManualSleepClock()
        let assertions = FakeSleepAssertions()
        var controller: SleepController? = SleepController(
            assertions: assertions,
            clock: clock,
            debounce: 5
        )
        _ = try controller?.apply(intent: .holdingIdle)

        controller = nil

        XCTAssertEqual(assertions.activeAssertionCount, 0)
    }
}

/// The intents these cases are written in. Named rather than spelled out at each
/// call so a case reads as the situation it is about.
private extension SleepIntent {
    /// Agents are working and the owner has not asked for the lid.
    static let holdingIdle = SleepIntent(
        holdIdle: true,
        holdLid: false,
        lidRefusal: .notEnabled
    )
    /// Agents are working and the lid is held too.
    static let holdingLid = SleepIntent(holdIdle: true, holdLid: true, lidRefusal: nil)
    /// The agents have run out — the one release worth waiting on.
    static let agentsGone = SleepIntent(
        holdIdle: false,
        holdLid: false,
        lidRefusal: .noAgents,
        releaseMayWait: true
    )
    /// A safety valve has opened while the agents are still working.
    static let tooHot = SleepIntent(holdIdle: true, holdLid: false, lidRefusal: .thermal)
    /// The owner switched it off, or the helper is shutting down.
    static let stopped = SleepIntent.none
}

private final class FakeClamshell: ClamshellHolding, @unchecked Sendable {
    private let lock = NSLock()
    private var holds = 0
    private var releases = 0
    private let log: SleepStepLog?
    private var relinquishes = 0
    var holdError: Error?
    var releaseError: Error?
    /// logind's hold: firm by itself (task 113).
    var firmAlone = false
    /// A holder whose stop is not its release, as Linux's; otherwise the
    /// protocol's own: the stop is a release, as on the Mac.
    var relinquishesApart = false

    init(log: SleepStepLog? = nil) {
        self.log = log
    }

    var holdCount: Int { lock.withLock { holds } }
    var releaseCount: Int { lock.withLock { releases } }
    var relinquishCount: Int { lock.withLock { relinquishes } }
    var isFirmAlone: Bool { firmAlone }
    var present: Bool?
    var releaseSleepsValue: Bool?
    var lidPresent: Bool? { present }
    var releaseSleeps: Bool? { releaseSleepsValue }

    func relinquish() throws {
        guard relinquishesApart else { return try release() }
        lock.withLock { relinquishes += 1 }
    }

    func hold() throws {
        if let holdError { throw holdError }
        lock.withLock { holds += 1 }
        log?.add(.bitHeld)
    }

    func release() throws {
        if let releaseError { throw releaseError }
        lock.withLock { releases += 1 }
        log?.add(.bitReleased)
    }
}

/// Which half moved, and in what order. The order is the whole point of the two
/// halves: the flag goes up before the bit and comes down after it.
enum SleepStep: Equatable {
    case flagRaised, flagLowered, bitHeld, bitReleased
}

private final class SleepStepLog: @unchecked Sendable {
    private let lock = NSLock()
    private var steps: [SleepStep] = []

    var all: [SleepStep] { lock.withLock { steps } }

    func add(_ step: SleepStep) { lock.withLock { steps.append(step) } }

    func clear() { lock.withLock { steps = [] } }
}

private final class FakeSystemSleepFlag: SystemSleepDisabling, @unchecked Sendable {
    private let lock = NSLock()
    private var raises = 0
    private var lowers = 0
    private let log: SleepStepLog?
    var raiseError: Error?
    /// A lowering that does not go through leaves the flag standing and the
    /// marker in place, as `SystemSleepFlag.lower` does.
    var lowerError: Error?
    var standing = false
    var ours = false

    init(log: SleepStepLog? = nil) {
        self.log = log
    }

    var raiseCount: Int { lock.withLock { raises } }
    var lowerCount: Int { lock.withLock { lowers } }

    func raise() throws {
        lock.withLock { raises += 1 }
        if let raiseError { throw raiseError }
        standing = true
        ours = true
        log?.add(.flagRaised)
    }

    func lower() throws {
        lock.withLock { lowers += 1 }
        if let lowerError { throw lowerError }
        standing = false
        ours = false
        log?.add(.flagLowered)
    }

    func isRaised() -> Bool? { standing }

    func isOurs() -> Bool { ours }
}

private struct SleepFixture {
    let clock: ManualSleepClock
    let assertions: FakeSleepAssertions
    let clamshell: FakeClamshell
    let flag: FakeSystemSleepFlag
    let log: SleepStepLog
    let controller: SleepController

    init() {
        let log = SleepStepLog()
        let clock = ManualSleepClock()
        let assertions = FakeSleepAssertions()
        let clamshell = FakeClamshell(log: log)
        let flag = FakeSystemSleepFlag(log: log)
        controller = SleepController(
            assertions: assertions,
            clamshell: clamshell,
            flag: flag,
            clock: clock,
            debounce: 5
        )
        self.log = log
        self.clock = clock
        self.assertions = assertions
        self.clamshell = clamshell
        self.flag = flag
    }
}

private final class ManualSleepClock: SleepClock, @unchecked Sendable {
    private let lock = NSLock()
    private var instant = Date(timeIntervalSince1970: 1_777_000_000)
    private var scheduled: [ManualScheduledAction] = []

    func now() -> Date {
        lock.withLock { instant }
    }

    func advance(by seconds: TimeInterval) {
        let ready: [ManualScheduledAction] = lock.withLock {
            instant = instant.addingTimeInterval(seconds)
            let ready = scheduled.filter { $0.deadline <= instant }
            scheduled.removeAll { $0.deadline <= instant }
            return ready
        }
        for item in ready where !item.cancellation.isCancelled {
            item.action()
        }
    }

    func schedule(
        after delay: TimeInterval,
        action: @escaping @Sendable () -> Void
    ) -> any SleepClockCancellation {
        lock.withLock {
            let cancellation = ManualSleepCancellation()
            scheduled.append(ManualScheduledAction(
                deadline: instant.addingTimeInterval(delay),
                cancellation: cancellation,
                action: action
            ))
            return cancellation
        }
    }
}

private struct ManualScheduledAction: @unchecked Sendable {
    let deadline: Date
    let cancellation: ManualSleepCancellation
    let action: @Sendable () -> Void
}

private final class ManualSleepCancellation: SleepClockCancellation, @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.withLock { cancelled }
    }

    func cancel() {
        lock.withLock {
            cancelled = true
        }
    }
}

/// Whether a scheduled action ran, readable from the queue that would have run it.
private final class SleepRunFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func mark() { lock.withLock { value = true } }
    var wasSet: Bool { lock.withLock { value } }
}

private enum TestAssertionError: LocalizedError {
    case releaseFailed
    case createFailed

    var errorDescription: String? {
        switch self {
        case .releaseFailed: "The sleep assertion could not be released."
        case .createFailed: "The sleep assertion could not be created."
        }
    }
}

private final class FakeSleepAssertions: SleepAssertionManaging, @unchecked Sendable {
    private let lock = NSLock()
    private var nextID: UInt32 = 1
    private var activeIDs: Set<UInt32> = []
    private var reasons: [String] = []
    private var kinds: [SleepAssertionKind] = []
    private var liveKinds: [UInt32: SleepAssertionKind] = [:]
    private(set) var createCount = 0
    var releaseError: Error?
    /// What `create` refuses, by kind. Empty is a manager that creates anything.
    var createErrors: [SleepAssertionKind: Error] = [:]

    var activeAssertionCount: Int {
        lock.withLock { activeIDs.count }
    }

    var creationReasons: [String] {
        lock.withLock { reasons }
    }

    /// Every kind ever asked for, in order, repeats included.
    var createdKinds: [SleepAssertionKind] {
        lock.withLock { kinds }
    }

    /// The kinds standing right now.
    var activeKinds: Set<SleepAssertionKind> {
        lock.withLock { Set(activeIDs.compactMap { liveKinds[$0] }) }
    }

    func create(kind: SleepAssertionKind, reason: String) throws -> UInt32 {
        if let createError = createErrors[kind] {
            throw createError
        }
        return lock.withLock {
            defer { nextID += 1 }
            createCount += 1
            reasons.append(reason)
            kinds.append(kind)
            activeIDs.insert(nextID)
            liveKinds[nextID] = kind
            return nextID
        }
    }

    func release(id: UInt32) throws {
        if let releaseError {
            throw releaseError
        }
        lock.withLock {
            _ = activeIDs.remove(id)
        }
    }
}

private enum SleepFixtureError: Error {
    case refused
}
