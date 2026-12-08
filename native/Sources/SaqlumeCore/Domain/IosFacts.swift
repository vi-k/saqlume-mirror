import Foundation

/// The iOS half of what the devices block draws.
///
/// Asked while the block is on screen and never on a sampling tick, for the same
/// reason `AdbFacts` is: what is plugged into this Mac is not a measurement of
/// it, and a shut panel has no business talking to a system daemon.
///
/// No state of the service beside the list, which is where this differs from
/// adb: `usbmuxd` belongs to macOS and is always there, so a silence means
/// «nothing is attached» rather than «something is wrong» — there is no button
/// to offer and nothing to report.
struct IosFacts: Codable, Equatable, Sendable {
    let devices: [IosDeviceFact]
    /// Only phones missing from `devices`, as with adb: a remembered row beside
    /// an attached one would say the same thing twice.
    let remembered: [RememberedIosDeviceFact]
    /// Every iOS simulator this Mac can start, booted or not: the panel draws
    /// a row for a booted one and for a stopped one that is leased or pinned,
    /// and names it either way. Empty without Xcode.
    let simulators: [IosSimulatorFact]

    /// Nothing attached and nothing known, which is also what a machine without
    /// `usbmuxd` says before a phone has ever been on its cable.
    static let empty = IosFacts(devices: [], remembered: [])

    init(
        devices: [IosDeviceFact],
        remembered: [RememberedIosDeviceFact] = [],
        simulators: [IosSimulatorFact] = []
    ) {
        self.devices = devices
        self.remembered = remembered
        self.simulators = simulators
    }
}

/// One iOS simulator this Mac can start, as `simctl` lists it.
///
/// No details to ask and nothing to remember: the simulator says all of it
/// itself, on every listing, booted or not.
struct IosSimulatorFact: Codable, Equatable, Sendable {
    /// What CoreSimulator keeps it under, and what its lease is kept under.
    let udid: String
    /// What its owner called it, or the model it was made as. Repeats from
    /// one iOS to the next.
    let name: String
    /// `26.5`, from the runtime it runs.
    let systemVersion: String
    let booted: Bool
}

/// One iOS device as it travels to the panel.
struct IosDeviceFact: Codable, Equatable, Sendable {
    /// The identity, and the only field a device cannot decline to give: it is
    /// what `usbmuxd` knows it by, and it outlives cables, addresses and names.
    let udid: String

    /// `usb`, `network` or `other`.
    let link: String

    /// What its owner called it. Absent for a phone that would not say.
    let name: String?

    /// «iPhone 13 mini», or the model code from a phone too old to know it.
    let model: String?
    let systemVersion: String?

    /// What Xcode says of it, when there is an Xcode and it knows the phone.
    let xcode: XcodeDeviceFacts?

    init(_ entry: UsbmuxDeviceEntry, details: IosDeviceDetails?, xcode: XcodeDeviceFacts? = nil) {
        udid = entry.udid
        link = entry.link.rawValue
        name = details?.name
        model = details?.model
        systemVersion = details?.systemVersion
        self.xcode = xcode
    }

    /// A phone `usbmuxd` does not list and Xcode reaches all the same — which
    /// is how 2026-09-26 23:12 looked: `usbmuxd` had dropped the phone's Wi-Fi
    /// record at 23:05:17, and CoreDevice, which finds phones by itself through
    /// `remotepairingd`, still had it. The row is about whether the phone can be
    /// debugged, by the owner's word of that day, so it is lit, and the link is
    /// the one Xcode uses.
    init(udid: String, reachedBy xcode: XcodeDeviceFacts, link: IosDeviceLink, details: IosDeviceDetails) {
        self.udid = udid
        self.link = link.rawValue
        name = details.name
        model = details.model
        systemVersion = details.systemVersion
        self.xcode = xcode
    }
}

/// A phone this helper knows by what it once said on the cable, and that
/// `usbmuxd` does not list right now.
///
/// No link, because it has none: it is not attached. And no age — this helper
/// asks `usbmuxd` only while the devices block is on screen, so «not seen since»
/// would count the hours the panel was shut as hours the phone was away.
struct RememberedIosDeviceFact: Codable, Equatable, Sendable {
    let udid: String
    let name: String?
    let model: String?
    let systemVersion: String?

    /// What Xcode says of it. Never a phone it reaches — that one is attached
    /// as far as the panel is concerned — but it can still say the phone is
    /// unpaired, or that Developer Mode is off.
    let xcode: XcodeDeviceFacts?

    init(udid: String, details: IosDeviceDetails, xcode: XcodeDeviceFacts? = nil) {
        self.udid = udid
        name = details.name
        model = details.model
        systemVersion = details.systemVersion
        self.xcode = xcode
    }
}
