import Foundation

/// Why a run for while the owner is away may not go now.
enum AwayHold: String, Codable, Equatable, Sendable {
    case ownerHere = "owner here"
    case onBattery = "on battery"
    case hot
}

/// What the gate said this cycle, with the heat kept apart from the reason.
///
/// One reason is named, the one most plain to the owner; whoever decides on
/// heat or power (sleep) asks `hot` and `AwayGate.powerAllows`, not the
/// reason, or «owner here» would hide them both.
struct AwayGateReading: Equatable, Sendable {
    /// `nil` — the gate is open.
    let hold: AwayHold?
    /// Hot by the sleep decision's valve, hysteresis included.
    let hot: Bool

    static let closed = AwayGateReading(hold: .ownerHere, hot: false)
}

/// The gate of runs for while the owner is away: presence, the battery off
/// the mains, heat at `serious` and above. No thresholds of its own — the
/// heat valve is `SleepDecision.thermalAllows`, the same rule and the same
/// way back (R8).
enum AwayGate {
    static func verdict(
        _ presence: PresenceReading?,
        thermal: ThermalLevel,
        battery: BatteryReading?,
        previous: AwayGateReading?
    ) -> AwayGateReading {
        let hot = !SleepDecision.thermalAllows(thermal, released: previous?.hot ?? false)
        let hold: AwayHold? =
            if presence?.away != true { .ownerHere }
            else if hot { .hot }
            else if !powerAllows(battery) { .onBattery }
            else { nil }
        return AwayGateReading(hold: hold, hot: hot)
    }

    /// A Mac with no battery (`nil`) is not held by one.
    static func powerAllows(_ battery: BatteryReading?) -> Bool {
        battery?.isOnWallPower != false
    }

    /// Whether the Mac may be kept from idle sleep for a run for while the
    /// owner is away: power and heat, each read for itself — the owner at
    /// the Mac would hide the battery behind the gate's one reason.
    static func mayHold(_ reading: AwayGateReading, battery: BatteryReading?) -> Bool {
        !reading.hot && powerAllows(battery)
    }
}
