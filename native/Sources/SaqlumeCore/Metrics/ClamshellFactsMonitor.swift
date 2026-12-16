import Foundation
#if canImport(IOKit)
import IOKit
#endif

/// What the power domain says about the lid — read, rather than remembered.
///
/// Its own seam for the reason `NameServiceReading` has one: the live reading
/// talks to the IO registry, and no case may depend on what the machine running
/// the tests happens to have its lid doing.
///
/// This exists because `IOKitClamshellHold` can only write. It sets the hold bit
/// once a second and never reads it back, so `SleepState.isHoldingLid` — the
/// value that reaches the panel and the rules — is an intention, not a fact. See
/// `docs/records/2026-09-09-lid-hold-break-design.md`.
protocol ClamshellFactsReading: Sendable {
    /// Whether the kernel named the shut lid as the cause of the last sleep.
    ///
    /// `nil` when the registry could not be asked, or has not named a cause yet —
    /// a reading that failed, which is a different thing from a machine that
    /// slept for some other reason.
    func lastSleepWasClamshell() -> Bool?

    /// Whether shutting the lid would put this machine down as things stand.
    ///
    /// This is the effect of the hold, as against the intent: with the hold in
    /// force under a shut lid the kernel answers `false`, and a run on 2026-09-07
    /// confirmed exactly that. Read only while a hold is standing, where the
    /// answer means something.
    func clamshellWouldSleep() -> Bool?
}

#if os(macOS)
/// The live reading, out of `IOPMrootDomain`.
///
/// Ordinary user-level registry reads: no entitlement, no user client, nothing
/// sent anywhere. The three keys are Apple's own and are spelled here as they are
/// spelled there.
struct IORegistryClamshellFacts: ClamshellFactsReading, Sendable {
    /// The kernel's word for the lid putting the machine down. Compared rather
    /// than shown: what the owner reads is a sentence of ours in his language,
    /// and this string is neither.
    private static let clamshellSleep = "Clamshell Sleep"

    func lastSleepWasClamshell() -> Bool? {
        guard let reason: String = property("Last Sleep Reason") else { return nil }
        return reason == Self.clamshellSleep
    }

    func clamshellWouldSleep() -> Bool? {
        property("AppleClamshellCausesSleep")
    }

    private func property<T>(_ name: String) -> T? {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("IOPMrootDomain")
        )
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }
        let value = IORegistryEntryCreateCFProperty(
            service,
            name as CFString,
            kCFAllocatorDefault,
            0
        )
        return value?.takeRetainedValue() as? T
    }
}
#endif
