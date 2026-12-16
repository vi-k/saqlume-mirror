import Foundation
#if canImport(IOKit)
import IOKit
#endif
#if canImport(IOKit)
import IOKit.pwr_mgt
#endif
#if canImport(os)
import os
#endif

#if os(macOS)
final class IOKitSleepController: SleepControlling, @unchecked Sendable {
    private let controller: SleepController

    /// - Parameter holdsLid: whether this installation may touch the machine-wide
    ///   closed-lid flag at all. False for every helper that is not the account's
    ///   own — see `HelperInstallation`. The idle-sleep assertion below is
    ///   reference counted and dies with the process, so a copy of the helper may
    ///   take one of those; the clamshell flag is neither, so a copy may not
    ///   touch it — above all not clear it.
    /// - Parameter markerDirectory: where the note saying «the machine-wide flag
    ///   is ours» lives — the installation's own `run`, beside its socket.
    init(
        holdsLid: Bool,
        markerDirectory: URL,
        clock: any SleepClock = DispatchSleepClock(),
        debounce: TimeInterval = 5
    ) {
        controller = SleepController(
            assertions: IOKitSleepAssertionManager(),
            clamshell: holdsLid ? IOKitClamshellHold() : nil,
            // The same key as the bit, for a stronger version of the same
            // reason: `SleepDisabled` belongs to the machine, it has no
            // reference count, and it outlives a reboot. A copy of the helper
            // must not touch it at all.
            flag: holdsLid
                ? SystemSleepFlag(
                    reader: IOKitSleepDisabledState(),
                    writer: RememberedSleepGrant(asking: PmsetSleepDisableCommand()),
                    marker: markerDirectory.appendingPathComponent("lid-flag-owned"),
                    trace: markerDirectory.appendingPathComponent("lid-flag-writing")
                )
                : nil,
            clock: clock,
            debounce: debounce
        )
    }

    func apply(intent: SleepIntent) throws -> SleepState {
        try controller.apply(intent: intent)
    }
}

private struct IOKitSleepAssertionManager: SleepAssertionManaging {
    private static func type(of kind: SleepAssertionKind) -> String {
        switch kind {
        case .idle: kIOPMAssertionTypePreventUserIdleSystemSleep
        case .system: kIOPMAssertionTypePreventSystemSleep
        }
    }

    /// The two properties that would make `powerd` count our assertion where
    /// it matters — `AppliesToLimitedPower`, so the count survives the charger
    /// coming out, and `AppliesOnLidClose`, so it counts towards the closed-lid
    /// decision at all — are refused to an ordinary user. Measured 2026-09-17:
    /// `IOPMAssertionCreateWithProperties` returns `kIOReturnNotPrivileged`
    /// (`0xE00002C1`) for either key, on every assertion type, while an
    /// ungated property of the same dictionary goes through and reads back.
    /// Saqlume runs without root, so this door stays shut; do not spend a
    /// second afternoon on it. See
    /// `docs/records/2026-09-17-what-wipes-the-lid-bit-report.md`.
    func create(kind: SleepAssertionKind, reason: String) throws -> UInt32 {
        var assertionID = IOPMAssertionID(0)
        let result = IOPMAssertionCreateWithName(
            Self.type(of: kind) as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason as CFString,
            &assertionID
        )
        guard result == kIOReturnSuccess else {
            throw SleepControllerError.assertionCreateFailed(result)
        }
        return assertionID
    }

    func release(id: UInt32) throws {
        let result = IOPMAssertionRelease(IOPMAssertionID(id))
        guard result == kIOReturnSuccess else {
            throw SleepControllerError.assertionReleaseFailed(result)
        }
    }
}

/// What the kernel says about the lid.
///
/// `AppleClamshellState` follows the lid without delay — the acceptance run on
/// 2026-09-07 caught it turning over within a second of each kernel event. Its
/// neighbour `AppleClamshellCausesSleep` is the one not to trust: that is
/// recomputed only on a lid event, so it goes on saying `No` long after a hold
/// has been let go.
struct IOKitClamshellState: ClamshellStateReading, Sendable {
    func isClosed() -> Bool? {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("IOPMrootDomain")
        )
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        let value = IORegistryEntryCreateCFProperty(
            service,
            "AppleClamshellState" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue()
        // Absent is a Mac with no lid rather than a reading that failed, and
        // «this Mac never has a shut lid» is the truth about it.
        return value as? Bool ?? false
    }
}

/// What the kernel says about machine-wide sleep being disabled.
///
/// The property, not `pmset -g`, and above all not the preference file: the plist
/// under `/Library/Preferences` lags a write by seconds — measured 2026-09-19,
/// where it still read `true` two seconds after the flag had been cleared — so
/// the only live truth is here. Reading it costs one registry lookup, which is
/// what makes confirming every write affordable.
struct IOKitSleepDisabledState: SleepDisabledReading, Sendable {
    func isDisabled() -> Bool? {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("IOPMrootDomain")
        )
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        let value = IORegistryEntryCreateCFProperty(
            service,
            "SleepDisabled" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue()
        // Absent is a machine that has never had it set, which is «not
        // disabled»; unreachable is the `nil` above.
        return value as? Bool ?? false
    }
}

/// Keeping a closed lid from being a reason to sleep.
///
/// Not an assertion. `kIOPMAssertionTypePreventSystemSleep` is documented as
/// unsupported and `caffeinate -s` only works on wall power, so neither can do
/// this; what does is a separate entrance into the same `IOPMrootDomain`, its
/// user client, and it needs no root. Measured on 2026-09-07: from an ordinary
/// user the kernel logs `PMRD: setClamShellSleepDisable(0->2)` and a Mac on
/// battery then sits with its lid shut without sleeping.
///
/// Two properties of that flag shape everything here. It is one global bit
/// rather than a reference count, so a release clears everyone's hold and
/// everyone's release clears ours. And it outlives the process that set it, so
/// it has to be put down deliberately and cannot be left to process exit.
private final class IOKitClamshellHold: ClamshellHolding, @unchecked Sendable {
    /// `IOKit.framework/Headers/pwr_mgt/IOPMLibDefs.h:43`. Written out rather
    /// than imported: it is a plain `#define`, and one line of ours is cheaper
    /// than depending on how the importer feels about it.
    private static let setClamshellSleepState: UInt32 = 12

    /// How often the hold is renewed while it stands.
    ///
    /// The system moves the same bit around lid and display events — a run on
    /// 2026-09-07 caught it cleared twice while a hold was standing — so a hold
    /// set once is not a hold. One IOKit call a second is the price of that.
    private static let renewalInterval: TimeInterval = 1

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "com.saqlume.clamshell-hold")
    private let displaySleep = ClosedLidDisplaySleep(
        lid: IOKitClamshellState(), displays: MacDisplaySleepManager()
    )
    private static let displayLog = Logger(subsystem: "com.saqlume.helper", category: "display")
    private var displayFailureLogged = false
    private var connection: io_connect_t = 0
    private var renewal: DispatchSourceTimer?

    deinit {
        renewal?.cancel()
        try? set(0)
        closeConnection()
    }

    func hold() throws {
        try lock.withLock {
            try renewHold()
            guard renewal == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(
                deadline: .now() + Self.renewalInterval,
                repeating: Self.renewalInterval
            )
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                lock.withLock {
                    // Cancellation does not retract a handler already queued
                    // behind release(). Never recreate its hold or blank a
                    // display after the owner has let the lid go.
                    guard renewal != nil else { return }
                    try? renewHold()
                }
            }
            timer.activate()
            renewal = timer
        }
    }

    func release() throws {
        try lock.withLock {
            renewal?.cancel()
            renewal = nil
            displaySleep.reset()
            displayFailureLogged = false
            defer { closeConnection() }
            try set(0)
        }
    }

    /// - Precondition: `lock` is held. A display failure must not undo the hold.
    private func renewHold() throws {
        try set(1)
        do {
            if try displaySleep.update() {
                displayFailureLogged = false
                Self.displayLog.info("Requested display sleep under a closed lid.")
            }
        } catch {
            if !displayFailureLogged {
                Self.displayLog.error("Closed-lid display sleep failed: \(error.localizedDescription, privacy: .public)")
                displayFailureLogged = true
            }
        }
    }

    /// - Precondition: `lock` is held.
    private func set(_ value: UInt64) throws {
        let connection = try openedConnection()
        var scalar = value
        let result = IOConnectCallScalarMethod(
            connection,
            Self.setClamshellSleepState,
            &scalar,
            1,
            nil,
            nil
        )
        guard result == kIOReturnSuccess else {
            throw value == 0
                ? SleepControllerError.lidReleaseFailed(result)
                : SleepControllerError.lidHoldFailed(result)
        }
    }

    /// - Precondition: `lock` is held.
    private func openedConnection() throws -> io_connect_t {
        if connection != 0 { return connection }
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("IOPMrootDomain")
        )
        guard service != 0 else {
            throw SleepControllerError.lidUnsupported(kIOReturnNoDevice)
        }
        defer { IOObjectRelease(service) }
        var opened: io_connect_t = 0
        let result = IOServiceOpen(service, mach_task_self_, 0, &opened)
        guard result == kIOReturnSuccess else {
            throw SleepControllerError.lidUnsupported(result)
        }
        connection = opened
        return opened
    }

    /// - Precondition: `lock` is held.
    private func closeConnection() {
        guard connection != 0 else { return }
        IOServiceClose(connection)
        connection = 0
    }
}
#endif
