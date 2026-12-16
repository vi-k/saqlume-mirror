import Foundation
#if canImport(IOKit)
import IOKit.ps
#endif

/// What the battery says, for the one decision that needs it.
///
/// Deliberately not part of `RawHostCounters`. Those are written to storage and
/// kept for a day, and the charge is only ever wanted as of this moment;
/// widening a stored schema is its own piece of work with its own migration.
protocol BatteryReporting: Sendable {
    /// `nil` for a Mac with no battery, or a power source that would not answer.
    func read() -> BatteryReading?
}

#if os(macOS)
struct IOPSBatteryProvider: BatteryReporting, Sendable {
    func read() -> BatteryReading? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else {
            return nil
        }
        // Asked of the blob rather than of the battery: this is what the machine
        // is running on, and it answers even while a battery is not charging.
        let onWallPower = IOPSGetProvidingPowerSourceType(blob)?
            .takeUnretainedValue() as String? == kIOPSACPowerValue
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(blob, source)?
                .takeUnretainedValue() as? [String: Any],
                description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                let current = description[kIOPSCurrentCapacityKey] as? Double,
                let maximum = description[kIOPSMaxCapacityKey] as? Double,
                maximum > 0
            else {
                continue
            }
            // Charging rather than on wall power. A full battery on the mains
            // is not charging and does not need to be: the percentage answers
            // for it. What the wall-power reading could not tell apart is a
            // charger that is not keeping up, and that is the case the valve
            // exists for.
            return BatteryReading(
                percent: current / maximum * 100,
                isCharging: description[kIOPSIsChargingKey] as? Bool ?? false,
                isOnWallPower: onWallPower
            )
        }
        return nil
    }
}
#endif
