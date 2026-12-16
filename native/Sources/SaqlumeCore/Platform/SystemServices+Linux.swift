#if os(Linux)
import Foundation

/// The system services on Linux. Until tasks 109 and 110 bring the real ones,
/// each is a stand-in in `Platform/Linux/` that answers «no» or «unknown»:
/// nothing here pretends to have read the machine.
enum SystemServices {
    static func libprocSystem() -> any LibprocSystemCalling { LinuxProcessSystem() }
    static func signatureProvider() -> any ExecutableSignatureProviding { LinuxSignatureProvider() }
    static func keychainClient() -> any KeychainAccessing { LinuxKeychainClient() }
    /// `ThermalLevel` has no «unknown»; sleep is never held on Linux, and the
    /// gate of runs while the owner is away stays shut (presence is not read),
    /// so this answer decides nothing (task 109 brings a reading).
    static func thermalLevel() -> ThermalLevel { .nominal }
    static func battery() -> BatteryReading? { nil }
    static func lowPowerMode() -> Bool? { nil }
    static func clamshellState() -> any ClamshellStateReading { LinuxClamshellState() }
    static func displaySleep() -> any DisplaySleepManaging { LinuxDisplaySleep() }
    static func nameService() -> any NameServiceReading { LinuxNameService() }
    static func clamshellFacts() -> any ClamshellFactsReading { LinuxClamshellFacts() }
    static func runTimes() -> any RunTimeReading { LinuxRunTimes() }
    static func openFileIDs() -> any OpenFileIDReading { LinuxOpenFileIDs() }
    static func localConnections() -> any LocalConnectionReading { LinuxLocalConnections() }
    static func processStarts() -> any ProcessStartReading { LinuxProcessStarts() }
    /// Privacy prompts are macOS's own (TCC): Linux has none to tell of.
    static func privacyPrompts() -> any PrivacyPromptSource { NoPrivacyPrompts() }

    static func hostSample() -> @Sendable () throws -> HostSample {
        { throw SystemServiceUnavailable(service: "host metrics") }
    }

    static func sleepController(holdsLid: Bool, markerDirectory: URL) -> any SleepControlling {
        LinuxSleepController()
    }

    /// Every fact unknown: nobody is taken for away, so runs that wait for the
    /// owner to leave never start (task 109).
    static func presenceFacts(clamshell: any ClamshellStateReading) -> any PresenceFactsReading {
        MacPresenceFacts(
            pmset: { nil }, screenSaverIdle: { nil }, session: { nil }, hidIdle: { nil },
            lidClosed: { clamshell.isClosed() }, externalDisplay: { nil })
    }
}

/// A service this system does not have yet.
struct SystemServiceUnavailable: Error, LocalizedError, Equatable, Sendable {
    let service: String

    var errorDescription: String? { "\(service) is not available on this system yet." }
}
#endif
