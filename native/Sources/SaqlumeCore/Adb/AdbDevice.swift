import Foundation

/// One device as the adb server sees it.
struct AdbDevice: Equatable, Sendable {
    let serial: String
    let state: AdbDeviceState
    let link: AdbDeviceLink
    let model: String?
    /// `<host>:<port>` for a device reached over the network, and nothing for
    /// one on the cable — there the address does not exist yet, which is the
    /// whole reason the panel has a button. For a phone on «Wireless debugging»
    /// it is the name of the service it announces, the one name the server
    /// knows it by — see `AdbDeviceListing.isWirelessDebugging(_:)`.
    let address: String?
    /// The number the server gave this connection (`transport_id:3`), new
    /// for every one. What tells an emulator stopped and another started on
    /// its port apart, which the name `emulator-5554` does not. Nothing where
    /// the server printed none.
    var transportID: String? = nil
    /// The device's path on the bus as the server prints it (`usb:0-1`),
    /// and the product, model and device names beside it (`product:a55xnsxx`,
    /// `device:a55x`): `adb -s` takes a phone by each of them, so the phone
    /// lease's guard reads them too. Nothing where the server printed none.
    var devpath: String? = nil
    var product: String? = nil
    /// `device:` of the list, `ro.product.device`: the name `device` is
    /// the whole struct's here.
    var codename: String? = nil

    /// An emulator: a device the server reaches on its own and names
    /// `emulator-<port>`.
    var isEmulator: Bool {
        link == .other && LeasablePhone.isEmulatorSerial(serial)
    }
}

/// How the server reaches the device.
enum AdbDeviceLink: String, CaseIterable, Equatable, Sendable {
    case usb
    case network
    /// An emulator, or anything else this build has no word for.
    case other
}

/// Every state the server prints, and a case for the one it invents next.
///
/// A closed vocabulary held on both sides, so the unknown one keeps the
/// server's own word rather than disappearing: the helper can be newer than the
/// panel, and a state nobody can name is still a state the owner should see.
enum AdbDeviceState: Equatable, Sendable {
    case device
    case offline
    case unauthorized
    case authorizing
    case connecting
    case bootloader
    case recovery
    case sideload
    case noPermissions
    case other(String)

    /// How the server spells it, and the code that travels to the panel — one
    /// table, because a vocabulary kept in two places drifts silently. The two
    /// spellings differ only where the server uses two words.
    private static let table: [(spelling: String, code: String, state: AdbDeviceState)] = [
        ("device", "device", .device),
        ("offline", "offline", .offline),
        ("unauthorized", "unauthorized", .unauthorized),
        ("authorizing", "authorizing", .authorizing),
        ("connecting", "connecting", .connecting),
        ("bootloader", "bootloader", .bootloader),
        ("recovery", "recovery", .recovery),
        ("sideload", "sideload", .sideload),
        ("no permissions", "noPermissions", .noPermissions),
    ]

    /// Every code this build can put on the wire, `other` included — the fixture
    /// in `protocol/fixtures/adb-device-states.json` is held to this.
    static var allWireNames: [String] {
        table.map(\.code) + ["other"]
    }

    init(word: String) {
        self = Self.table.first { $0.spelling == word }?.state ?? .other(word)
    }

    /// The code that travels to the panel.
    var wireName: String {
        Self.table.first { $0.state == self }?.code ?? "other"
    }

    /// The server's own word, and only when this build cannot name the state.
    var text: String? {
        guard case let .other(word) = self else { return nil }
        return word
    }
}
