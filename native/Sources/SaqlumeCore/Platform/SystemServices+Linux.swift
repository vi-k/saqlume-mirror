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
        makeLinuxSleepController()
    }

    /// Every fact unknown: nobody is taken for away, so runs that wait for the
    /// owner to leave never start (presence is not read on Linux; task 109
    /// left it out, task 397 reads it). The lid too: the clamshell's «not
    /// shut» stands for no lid read, which is no fact about the owner.
    static func presenceFacts(clamshell: any ClamshellStateReading) -> any PresenceFactsReading {
        MacPresenceFacts(
            pmset: { nil }, screenSaverIdle: { nil }, session: { nil }, hidIdle: { nil },
            lidClosed: { nil }, externalDisplay: { nil })
    }
}

/// A service this system does not have yet.
struct SystemServiceUnavailable: Error, LocalizedError, Equatable, Sendable {
    let service: String

    var errorDescription: String? { "\(service) is not available on this system yet." }
}
#endif
