#if os(macOS)
import Foundation

/// The live system services of the platform the helper is built for: one
/// place that picks them, so the code that uses one does not ask which system
/// it runs on. On macOS each is exactly what the code named before there was
/// a second platform, with the same arguments.
enum SystemServices {
    static func libprocSystem() -> any LibprocSystemCalling { DarwinLibprocSystem() }
    static func signatureProvider() -> any ExecutableSignatureProviding { SecurityExecutableSignatureProvider() }
    /// The signature, cached against the file, and kept in `file` between runs
    /// when one is named.
    static func executableTrust(rememberingIn file: URL? = nil) -> any ExecutableTrust {
        SignatureTrust(provider: CachingExecutableSignatureProvider(remembered: file.map { FileSignatureVerdicts(url: $0) }))
    }
    static func keychainClient() -> any KeychainAccessing { SystemKeychainClient() }
    static func thermalLevel() -> ThermalLevel { ThermalMonitor().currentState() }
    static func battery() -> BatteryReading? { IOPSBatteryProvider().read() }
    /// The power sources answer for a battery whole or not at all.
    static func batteryUnreadable() -> Bool { false }
    static func lowPowerMode() -> Bool? { ProcessInfo.processInfo.isLowPowerModeEnabled }
    static func clamshellState() -> any ClamshellStateReading { IOKitClamshellState() }
    static func displaySleep() -> any DisplaySleepManaging { MacDisplaySleepManager() }
    static func nameService() -> any NameServiceReading { SCDynamicStoreNameService() }
    static func clamshellFacts() -> any ClamshellFactsReading { IORegistryClamshellFacts() }
    static func runTimes() -> any RunTimeReading { DarwinRunTimeReader() }
    static func systemProcessListing() -> any SystemProcessListing { DarwinSystemProcessListing() }
    static func openFileIDs() -> any OpenFileIDReading { DarwinOpenFileIDs() }
    static func localConnections() -> any LocalConnectionReading { DarwinLocalConnections() }
    static func processStarts() -> any ProcessStartReading { SysctlProcessStarts() }
    static func privacyPrompts() -> any PrivacyPromptSource { LogStreamPrivacyPrompts() }

    /// The machine's counters, read once a cycle.
    static func hostSample() -> @Sendable () throws -> HostSample {
        let metrics = MachHostMetricsProvider()
        return { try metrics.sample(previous: nil) }
    }

    static func sleepController(holdsLid: Bool, markerDirectory: URL) -> any SleepControlling {
        IOKitSleepController(holdsLid: holdsLid, markerDirectory: markerDirectory)
    }

    static func presenceFacts(clamshell: any ClamshellStateReading) -> any PresenceFactsReading {
        SystemPresenceSources.reader(clamshell: clamshell)
    }
}
#endif
