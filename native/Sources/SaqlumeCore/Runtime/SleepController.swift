import Foundation

/// What Saqlume is actually doing about sleep, as opposed to what the owner
/// asked for.
///
/// The tile used to show the mode he picked, which answers a different question:
/// a mode is a wish, and this is whether the Mac is being held. A lid hold
/// nobody can see is the case where the Mac quietly cooks in a bag, so being
/// visible is part of the safety valve rather than decoration.
struct SleepState: Codable, Equatable, Sendable {
    let isPreventingSystemSleep: Bool
    let isHoldingLid: Bool
    /// Why the lid is not held. Absent exactly when `isHoldingLid` is true.
    let lidRefusal: LidRefusal?
    /// How firmly it is held. Present exactly when `isHoldingLid` is true, the
    /// mirror image of the refusal above.
    let lidHoldFirmness: LidHoldFirmness?
    let releasePending: Bool
    let lastError: String?
    /// Whether this machine has a lid there is a hold for (task 113): on
    /// Linux a lid UPower watches and Plasma's power management to act on
    /// it. Absent where the holder does not say, as the Mac's does not; the
    /// window then goes by the platform.
    let lidPresent: Bool?
    /// Whether the last release under a shut lid was to put the machine to
    /// sleep (Linux, task 113): Plasma leaves a lid alone at an external
    /// screen, and the release then says the machine will not sleep by
    /// itself. Absent with none, and on the Mac.
    let lidReleaseSleeps: Bool?

    init(
        isPreventingSystemSleep: Bool,
        isHoldingLid: Bool = false,
        lidRefusal: LidRefusal? = .notEnabled,
        lidHoldFirmness: LidHoldFirmness? = nil,
        releasePending: Bool,
        lastError: String?,
        lidPresent: Bool? = nil,
        lidReleaseSleeps: Bool? = nil
    ) {
        self.isPreventingSystemSleep = isPreventingSystemSleep
        self.isHoldingLid = isHoldingLid
        self.lidRefusal = lidRefusal
        self.lidHoldFirmness = lidHoldFirmness
        self.releasePending = releasePending
        self.lastError = lastError
        self.lidPresent = lidPresent
        self.lidReleaseSleeps = lidReleaseSleeps
    }

    /// A Mac nothing is being done to.
    static let notHolding = SleepState(
        isPreventingSystemSleep: false,
        isHoldingLid: false,
        lidRefusal: .notEnabled,
        releasePending: false,
        lastError: nil
    )
}

/// How firmly a closed lid is held.
///
/// The kernel bit alone is fragile by nature, not by accident: `powerd` writes
/// zero over it whenever its clamshell decision changes, and the kernel latches
/// `Clamshell Sleep` in the same millisecond — three milliseconds of ours were
/// not enough (2026-09-17). What does survive that is the machine-wide
/// sleep-disable flag, which needs the owner's one-time grant and was measured
/// holding through the very break that ends a fragile hold (2026-09-19).
///
/// So this is not a detail for the curious: the difference between the two is
/// the difference between a promise kept and a promise broken seventy seconds
/// after the charger goes in.
enum LidHoldFirmness: String, Codable, Equatable, Sendable {
    /// The sleep-disable flag stands, whoever raised it.
    case firm
    /// Held by the kernel bit alone: no privileged grant on this machine.
    case fragileNoGrant = "fragile_no_grant"
    /// Held by the kernel bit alone: the granted command would not work.
    case fragileFailed = "fragile_failed"
}

protocol SleepControlling: Sendable {
    func apply(intent: SleepIntent) throws -> SleepState
    /// Puts everything down as the helper stops: unlike a release the
    /// decision asked for, it is no word on the lid (task 113), so a holder
    /// that acts on a release leaves the next helper to decide.
    func stop()
    /// Whether the lid hold stood when the system last announced sleep
    /// since `moment`, by the system's own word (logind's, task 113); `nil`
    /// where nobody announces it, the Mac, or nothing was announced.
    func holdStoodAtSleep(since moment: Date) -> Bool?
    /// Whether the lid hold here is firm by itself, so the charger never
    /// breaks it (`ClamshellHolding.isFirmAlone`); false on the Mac.
    var lidHoldFirmAlone: Bool { get }
    /// Whether a shut lid nobody holds puts this machine to sleep; `nil`
    /// where the holder does not say, which is yes: the Mac's (task 113).
    var closedLidSleeps: Bool? { get }
}

extension SleepControlling {
    func stop() { _ = try? apply(intent: .none) }
    func holdStoodAtSleep(since moment: Date) -> Bool? { nil }
    var lidHoldFirmAlone: Bool { false }
    var closedLidSleeps: Bool? { nil }
}

/// Which of the two assertions is meant.
///
/// They are different promises to different readers. One keeps an idle Mac
/// awake; the other exists to be counted by `powerd`, which is a separate
/// matter from whether it holds anything itself.
enum SleepAssertionKind: Hashable, Sendable {
    /// Keeps an idle Mac from falling asleep. What Saqlume has always held.
    case idle
    /// Held for exactly as long as the closed-lid bit is.
    ///
    /// Not for its own effect: `kIOPMAssertionTypePreventSystemSleep` is
    /// documented as unsupported and only bites on wall power. It is held
    /// because `powerd` counts assertions of this kind, and that count is one
    /// of the two terms it decides the closed-lid bit from. See
    /// `ClamshellHolding` for why that matters.
    ///
    /// Whether that count ever includes ours is unproven, and the 2026-09-17
    /// break says it does not: `powerd` wrote `assertions 0` twice with this
    /// assertion standing — once on battery, once on wall power — cleared the
    /// bit, and on the first of those the kernel latched clamshell sleep in the
    /// same millisecond. The properties that would make it count are refused to
    /// a process without root; see `IOKitSleepController`. The assertion is
    /// kept because it costs nothing and its own effect on wall power is real.
    case system
}

protocol SleepAssertionManaging: Sendable {
    func create(kind: SleepAssertionKind, reason: String) throws -> UInt32
    func release(id: UInt32) throws
}

/// Holding the lid shut without the Mac sleeping.
///
/// Mirrors `SleepAssertionManaging` and for the same reason: the real IOKit
/// takes no part in the tests. Two methods rather than three — whether the hold
/// has to be renewed is the real implementation's business, and it does have to
/// be: the kernel bit behind this is one global flag rather than a reference
/// count, and the system moves it around lid and display events.
protocol ClamshellHolding: Sendable {
    func hold() throws
    func release() throws
    /// Puts the hold down as the helper stops rather than on the decision's
    /// word (task 113): Linux's holder puts a shut machine to sleep on a
    /// release and must not on a stop. The same as `release` elsewhere.
    func relinquish() throws
    /// Whether the hold is firm by itself, with no privileged flag beside
    /// it: logind's inhibitor counts its holders and nobody else can take it
    /// away (task 113), where the Mac's bit is cleared by the system.
    var isFirmAlone: Bool { get }
    /// Whether there is a lid to hold here; `nil` where the holder does
    /// not say (`SleepState.lidPresent`).
    var lidPresent: Bool? { get }
    /// Whether the last release under a shut lid put the machine to sleep
    /// (`SleepState.lidReleaseSleeps`).
    var releaseSleeps: Bool? { get }
    /// `SleepControlling.holdStoodAtSleep`.
    func holdStoodAtSleep(since moment: Date) -> Bool?
    /// `SleepControlling.closedLidSleeps`.
    var closedLidSleeps: Bool? { get }
}

extension ClamshellHolding {
    func relinquish() throws { try release() }
    var isFirmAlone: Bool { false }
    var lidPresent: Bool? { nil }
    var releaseSleeps: Bool? { nil }
    func holdStoodAtSleep(since moment: Date) -> Bool? { nil }
    var closedLidSleeps: Bool? { nil }
}

/// Whether the lid is shut.
///
/// Its own seam rather than a method on `ClamshellHolding`: this reads a
/// property of `IOPMrootDomain` where that one calls into its user client, and
/// the two have no connection to share.
protocol ClamshellStateReading: Sendable {
    /// `nil` only when `IOPMrootDomain` could not be reached at all. A Mac with
    /// no lid answers `false`, which is true of it: it never has a shut one.
    func isClosed() -> Bool?
}

protocol SleepClockCancellation: Sendable {
    func cancel()
}

protocol SleepClock: Sendable {
    func schedule(
        after delay: TimeInterval,
        action: @escaping @Sendable () -> Void
    ) -> any SleepClockCancellation
}

enum SleepControllerError: Error, Equatable, Sendable {
    case assertionCreateFailed(Int32)
    case assertionReleaseFailed(Int32)
    case lidHoldFailed(Int32)
    case lidReleaseFailed(Int32)
    /// The kernel would not open the door at all.
    case lidUnsupported(Int32)
}

extension SleepControllerError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case let .assertionCreateFailed(code):
            "The system sleep assertion could not be created (code \(code))."
        case let .assertionReleaseFailed(code):
            "The system sleep assertion could not be released (code \(code))."
        case let .lidHoldFailed(code):
            "The closed lid could not be held awake (code \(code))."
        case let .lidReleaseFailed(code):
            "The closed-lid hold could not be released (code \(code))."
        case let .lidUnsupported(code):
            "This Mac would not allow a closed-lid hold (code \(code))."
        }
    }
}

/// Carries out an intent. It no longer decides anything — see `SleepDecision`.
final class SleepController: SleepControlling, @unchecked Sendable {
    static let assertionReason = "saqlume is supervising active coding agents"
    /// Read by the owner in `pmset -g assertions`, so it says what it is for
    /// rather than repeating the one above.
    static let lidAssertionReason = "saqlume is holding the closed lid awake"

    private let lock = NSLock()
    private let assertions: SleepAssertionManaging
    private let clamshell: (any ClamshellHolding)?
    /// The privileged half. `nil` for every helper that is not the account's
    /// own: the flag behind it belongs to the machine, and a copy that lowers it
    /// lowers the owner's hold. See `HelperInstallation`.
    private let flag: (any SystemSleepDisabling)?
    private let clock: any SleepClock
    private let debounce: TimeInterval
    private var assertionID: UInt32?
    /// The `.system` assertion, held for exactly as long as the lid bit is.
    ///
    /// Its own field rather than a second use of `assertionID`: the two are
    /// taken and put down on different occasions, and the idle one outlives the
    /// lid every time the owner unticks the lid while agents keep working.
    private var lidAssertionID: UInt32?
    private var isHoldingLid = false
    /// A failed renewal does not cancel the existing timer or clear the kernel
    /// flag. Keep the cleanup obligation apart from the latest reported state.
    private var lidNeedsRelease = false
    /// A lowering of the flag that did not go through, still to be done.
    ///
    /// The release counts as done once the bit is down, and a flag left
    /// standing after it is sleep turned off for the whole machine, lid open or
    /// shut, with nobody else to put it down (`tool/sleep_model/`, world
    /// `lower_fails`). A debt of its own rather than `lidNeedsRelease` kept
    /// standing: that would write zero over the bit on every retry, and the bit
    /// may be someone else's by then — `powerd`'s, or another app's.
    private var flagNeedsLowering = false
    /// Whether this process has yet settled the lid one way or the other.
    ///
    /// The flag behind the lid has no owner and outlives whoever raised it, so a
    /// helper that died holding it leaves the Mac unable to sleep with its lid
    /// shut until the next reboot. Someone has to put that down, and it used to
    /// be done blind in `IOKitSleepController.init` — which made every start a
    /// moment with the flag down. The kernel latches `Clamshell Sleep` inside
    /// that moment and does not unlatch when the flag comes back, so on
    /// 2026-09-09 a `swift test` run under a closed lid put the Mac to sleep. See
    /// `docs/records/2026-09-09-lid-hold-cleared-by-own-tests-report.md`.
    ///
    /// Now the first decision does it. If it says hold, there was nothing to put
    /// down and nothing is put down; if it says otherwise, this is the one
    /// release that acts on a hold this process never took.
    private var hasSettledTheLid = false
    private var lidRefusal: LidRefusal? = .notEnabled
    private var lidHoldFirmness: LidHoldFirmness?
    private var releaseCancellation: (any SleepClockCancellation)?
    private var releaseGeneration: UInt64 = 0
    private var lastError: String?

    init(
        assertions: SleepAssertionManaging,
        clamshell: (any ClamshellHolding)? = nil,
        flag: (any SystemSleepDisabling)? = nil,
        clock: any SleepClock = DispatchSleepClock(),
        debounce: TimeInterval = 5
    ) {
        self.assertions = assertions
        self.clamshell = clamshell
        self.flag = flag
        self.clock = clock
        self.debounce = debounce
    }

    deinit {
        releaseCancellation?.cancel()
        if let assertionID {
            try? assertions.release(id: assertionID)
        }
        if let lidAssertionID {
            try? assertions.release(id: lidAssertionID)
        }
        // A lid hold outlives the process that set it: the kernel does not drop
        // it when the holder dies, and there is no crash path that could. The
        // orderly exit is the only chance there is to put it down.
        if lidNeedsRelease {
            try? clamshell?.relinquish()
        }
        if lidNeedsRelease || flagNeedsLowering {
            // The flag outlives the process even harder than the bit does: it
            // outlives the reboot. This is the one orderly chance to drop it.
            try? flag?.lower()
        }
    }

    func apply(intent: SleepIntent) throws -> SleepState {
        try lock.withLock {
            // The field describes the outcome of the latest operation: a failed
            // creation used to leave it empty, and a failed release used to outlive
            // the successful attempt that followed it.
            var assertionFailure: (any Error)?
            if intent.holdIdle {
                cancelPendingRelease()
                do {
                    try ensureAssertion()
                } catch {
                    lastError = error.localizedDescription
                    assertionFailure = error
                }
            } else if intent.releaseMayWait {
                scheduleDebouncedRelease()
            } else {
                cancelPendingRelease()
                releaseAssertionIfPresent()
            }

            // The two mechanisms fail apart. A lid that will not hold leaves the
            // assertion standing, and the Mac is still kept awake with its lid up.
            if intent.holdIdle, intent.holdLid, releaseCancellation == nil {
                applyLidHold()
            } else if !intent.holdLid, releaseCancellation == nil {
                releaseLidIfPresent(refusal: intent.lidRefusal)
            } else if !intent.holdLid {
                lidRefusal = intent.lidRefusal
            }

            if let assertionFailure {
                throw assertionFailure
            }
            return currentState()
        }
    }

    private func ensureAssertion() throws {
        guard assertionID == nil else {
            lastError = nil
            return
        }
        assertionID = try assertions.create(kind: .idle, reason: Self.assertionReason)
        lastError = nil
    }

    /// Asking for the hold every cycle rather than only on the way in: the bit
    /// behind it is shared with the system, which clears it around lid and
    /// display events, and a hold set once is not a hold.
    private func applyLidHold() {
        // Settled either way: a controller with no clamshell has nothing to
        // inherit and nothing to put down, and saying so keeps it from arming a
        // release for a hold that cannot exist.
        hasSettledTheLid = true
        guard let clamshell else {
            isHoldingLid = false
            lidRefusal = .unsupported
            return
        }
        lidNeedsRelease = true
        // A flag still owed is the hold's again: it is wanted, and the release
        // this hold owes puts it down.
        flagNeedsLowering = false
        // Strongest first. The flag is what survives `powerd` recomputing its
        // clamshell decision, so there must be no instant where the bit stands
        // and the flag does not.
        let (firmness, flagFailure) = raiseSleepFlag()
        // Before the bit rather than after it. `powerd` decides the bit from a
        // model of its own, and this assertion is a term in that model: raised
        // first, there is never an instant where we hold the bit while its
        // model says nothing wants it held.
        let shieldFailure = raiseLidShield()
        do {
            try clamshell.hold()
            isHoldingLid = true
            lidRefusal = nil
            lidHoldFirmness = firmness
            // The field describes the latest operation, so it is written here
            // once and from both halves. The privileged one comes first: a hold
            // that quietly lost its firmness is the more consequential news.
            lastError = (flagFailure ?? shieldFailure)?.localizedDescription
        } catch {
            // No bit, no shield, no flag. `PreventSystemSleep` bites on wall
            // power by itself, and a raised flag would keep the whole machine
            // awake for a lid the state below says is not being held.
            lowerLidShield()
            lowerSleepFlag()
            isHoldingLid = false
            lidRefusal = .unsupported
            lidHoldFirmness = nil
            lastError = error.localizedDescription
        }
    }

    /// Takes the assertion `powerd` counts, if it is not standing already.
    ///
    /// - Returns: what went wrong, for the caller to report. A shield that
    ///   cannot be raised is worth saying and worth nothing else: the bit is
    ///   still ours to set, and a hold guarded by nothing beats no hold.
    private func raiseLidShield() -> (any Error)? {
        guard lidAssertionID == nil else { return nil }
        do {
            lidAssertionID = try assertions.create(
                kind: .system,
                reason: Self.lidAssertionReason
            )
            return nil
        } catch {
            return error
        }
    }

    /// Takes the privileged half of the hold, if the owner granted it.
    ///
    /// - Returns: how firm the hold is now. A privileged half that will not work
    ///   costs the hold nothing — the bit is still ours to set — but the owner
    ///   is told, because a hold weaker than the one he asked for is exactly
    ///   what he would want to know about the machine in his bag.
    private func raiseSleepFlag() -> (firmness: LidHoldFirmness, failure: (any Error)?) {
        // No privileged half at all: a copy of the helper, which may not touch a
        // machine-wide flag. Reported as the missing grant it amounts to; a copy
        // has no panel of its own to mislead.
        // A hold firm by itself needs none (logind's, task 113).
        guard let flag else { return (clamshell?.isFirmAlone == true ? .firm : .fragileNoGrant, nil) }
        do {
            try flag.raise()
            return (.firm, nil)
        } catch SystemSleepFlagError.notGranted {
            // Not a failure: this machine was never granted the privilege, and
            // the hold is exactly what it was before the privilege existed.
            return (.fragileNoGrant, nil)
        } catch {
            return (.fragileFailed, error)
        }
    }

    /// - Precondition: `lock` is held.
    private func lowerSleepFlag() {
        lidHoldFirmness = nil
        do {
            try flag?.lower()
            flagNeedsLowering = false
        } catch {
            flagNeedsLowering = true
            lastError = error.localizedDescription
        }
    }

    func holdStoodAtSleep(since moment: Date) -> Bool? {
        clamshell?.holdStoodAtSleep(since: moment)
    }

    var lidHoldFirmAlone: Bool { clamshell?.isFirmAlone ?? false }

    var closedLidSleeps: Bool? { clamshell?.closedLidSleeps }

    /// Everything down as the helper stops: the release of `.none` at once,
    /// with the lid relinquished rather than released (task 113).
    func stop() {
        lock.withLock {
            cancelPendingRelease()
            releaseAssertionIfPresent()
            releaseLidIfPresent(refusal: SleepIntent.none.lidRefusal, stopping: true)
        }
    }

    private func releaseLidIfPresent(refusal: LidRefusal?, stopping: Bool = false) {
        lidRefusal = refusal
        // The latest hold may have failed with a previous timer still running.
        // Before the first decision, also clear any hold a dead helper left.
        guard lidNeedsRelease || !hasSettledTheLid else {
            // The bit is down already. What may be left is a flag whose
            // lowering failed, and only the flag is tried again: no wait
            // either, since this release was decided, and waited out if it
            // had to be.
            if flagNeedsLowering {
                lowerSleepFlag()
            }
            return
        }
        hasSettledTheLid = true
        lidNeedsRelease = true
        do {
            if stopping {
                try clamshell?.relinquish()
            } else {
                try clamshell?.release()
            }
            isHoldingLid = false
            lidNeedsRelease = false
        } catch {
            lastError = error.localizedDescription
        }
        // After the bit, mirroring the way in. Dropping it first would have
        // `powerd` recompute and clear the bit a moment before we do, which is
        // the same end by someone else's hand.
        lowerLidShield()
        lowerSleepFlag()
    }

    /// - Precondition: `lock` is held.
    private func lowerLidShield() {
        guard let lidAssertionID else { return }
        do {
            try assertions.release(id: lidAssertionID)
            self.lidAssertionID = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func scheduleDebouncedRelease() {
        // A helper decides about sleep before it has counted anything: sleep is a
        // stage of its own and the sampling loop's first pass has no snapshot to
        // read, so the first decision of every run reports no agents. Clearing an
        // inherited hold on that zero is the restart-under-a-closed-lid case of
        // the very bug this waiting exists to prevent, so an unsettled lid is
        // reason enough to wait even when there is nothing of ours to release.
        guard assertionID != nil || lidNeedsRelease || !hasSettledTheLid else {
            cancelPendingRelease()
            return
        }
        guard releaseCancellation == nil else { return }
        releaseGeneration &+= 1
        let generation = releaseGeneration
        releaseCancellation = clock.schedule(after: debounce) { [weak self] in
            self?.performDebouncedRelease(generation: generation)
        }
    }

    private func performDebouncedRelease(generation: UInt64) {
        lock.withLock {
            guard generation == releaseGeneration, releaseCancellation != nil else { return }
            releaseCancellation = nil
            releaseAssertionIfPresent()
            releaseLidIfPresent(refusal: .noAgents)
        }
    }

    private func cancelPendingRelease() {
        releaseGeneration &+= 1
        releaseCancellation?.cancel()
        releaseCancellation = nil
    }

    private func releaseAssertionIfPresent() {
        guard let assertionID else { return }
        do {
            try assertions.release(id: assertionID)
            self.assertionID = nil
            releaseCancellation = nil
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func currentState() -> SleepState {
        SleepState(
            isPreventingSystemSleep: assertionID != nil,
            isHoldingLid: isHoldingLid,
            lidRefusal: isHoldingLid ? nil : lidRefusal,
            lidHoldFirmness: isHoldingLid ? lidHoldFirmness : nil,
            releasePending: releaseCancellation != nil,
            lastError: lastError,
            lidPresent: clamshell?.lidPresent,
            lidReleaseSleeps: clamshell?.releaseSleeps
        )
    }
}

struct DispatchSleepClock: SleepClock, Sendable {
    private let queue: DispatchQueue

    init(queue: DispatchQueue = DispatchQueue(label: "com.saqlume.sleep-debounce")) {
        self.queue = queue
    }

    func schedule(
        after delay: TimeInterval,
        action: @escaping @Sendable () -> Void
    ) -> any SleepClockCancellation {
        let cancellation = DispatchSleepCancellation()
        queue.asyncAfter(deadline: .now() + max(delay, 0)) {
            cancellation.perform(action)
        }
        return cancellation
    }
}

private final class DispatchSleepCancellation: SleepClockCancellation, @unchecked Sendable {
    private let lock = NSLock()
    private var isCancelled = false

    func cancel() {
        lock.withLock {
            isCancelled = true
        }
    }

    func perform(_ action: @Sendable () -> Void) {
        let shouldRun = lock.withLock { !isCancelled }
        if shouldRun {
            action()
        }
    }
}
