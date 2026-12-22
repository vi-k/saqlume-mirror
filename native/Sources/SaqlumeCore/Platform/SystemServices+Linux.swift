#if os(Linux)
import Foundation

/// The system services on Linux: `/proc`, `/sys` and the session bus (task
/// 109). What Linux has no counterpart for yet is a stand-in in
/// `Platform/Linux/` that answers «no» or «unknown»: nothing here pretends to
/// have read the machine.
enum SystemServices {
    static func libprocSystem() -> any LibprocSystemCalling { LinuxProcessSystem() }
    static func signatureProvider() -> any ExecutableSignatureProviding { LinuxSignatureProvider() }
    static func executableTrust(rememberingIn file: URL? = nil) -> any ExecutableTrust { LinuxFileTrust() }
    static func keychainClient() -> any KeychainAccessing { LinuxKeychainClient() }
    /// The hottest thermal zone against its trip points; `unknown` without one.
    static func thermalLevel() -> ThermalLevel { LinuxThermalZones().level() }
    static func battery() -> BatteryReading? { LinuxPowerSupplies().battery() }
    /// A battery listed whose charge will not open (task 113).
    static func batteryUnreadable() -> Bool { LinuxPowerSupplies().batteryUnreadable() }
    static func lowPowerMode() -> Bool? { nil }
    static func clamshellState() -> any ClamshellStateReading { LinuxClamshellState() }
    static func displaySleep() -> any DisplaySleepManaging { LinuxDisplaySleep() }
    static func nameService() -> any NameServiceReading { LinuxNameService() }
    static func clamshellFacts() -> any ClamshellFactsReading { LinuxClamshellFacts() }
    static func runTimes() -> any RunTimeReading { LinuxRunTimes() }
    static func openFileIDs() -> any OpenFileIDReading { LinuxOpenFileIDs() }
    static func localConnections() -> any LocalConnectionReading { LinuxLocalConnections() }
    static func processStarts() -> any ProcessStartReading { LinuxProcessStarts() }
    static func systemProcessListing() -> any SystemProcessListing { LinuxSystemProcessListing() }
    /// Privacy prompts are macOS's own (TCC): Linux has none to tell of.
    static func privacyPrompts() -> any PrivacyPromptSource { NoPrivacyPrompts() }

    /// `/proc` and `/sys`, read once a cycle.
    static func hostSample() -> @Sendable () throws -> HostSample {
        let metrics = LinuxHostMetricsProvider()
        return { try metrics.sample() }
    }

    static func sleepController(holdsLid: Bool, markerDirectory: URL) -> any SleepControlling {
        makeLinuxSleepController(holdsLid: holdsLid, markerDirectory: markerDirectory)
    }

    /// The owner's presence on Linux: the session's lock and whether it is
    /// active (logind, task 397), a shut lid with no outside screen (task
    /// 113), and every screen turned off by the system for idle (task 397).
    /// No input time and no threshold are read: Plasma under Wayland tells
    /// neither, and its turning the screens off is its threshold reached.
    /// An unknown takes nobody for away.
    static func presenceFacts(clamshell: any ClamshellStateReading) -> any PresenceFactsReading {
        linuxPresenceFacts(clamshell: clamshell, displays: LinuxDisplaySleep(), session: LogindSession())
    }
}

/// The presence facts of `SystemServices.presenceFacts`, the screens and
/// the session passed in for a case. The outside screen is one other than
/// the built-in connected, `nil` when `/sys/class/drm` would not be read.
func linuxPresenceFacts(
    clamshell: any ClamshellStateReading,
    displays: LinuxDisplaySleep,
    session: LogindSession
) -> MacPresenceFacts {
    MacPresenceFacts(
        pmset: { nil }, screenSaverIdle: { nil }, session: { session.dictionary() }, hidIdle: { nil },
        lidClosed: { clamshell.isClosed() },
        externalDisplay: {
            guard let online = try? displays.onlineDisplays() else { return nil }
            return online.contains { !$0.isBuiltIn }
        },
        screensOff: { displays.screensOff() })
}

/// A service this system does not have yet.
struct SystemServiceUnavailable: Error, LocalizedError, Equatable, Sendable {
    let service: String

    var errorDescription: String? { "\(service) is not available on this system yet." }
}
#endif
