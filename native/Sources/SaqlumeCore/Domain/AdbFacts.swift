import Foundation

/// Everything the devices block draws itself from.
///
/// Asked while the block is on screen, and not for the block on a sampling
/// tick: adb is not a measurement of the machine, and a shut panel has no
/// business touching a foreign daemon. Beside the cycle the phone lease asks
/// for its own list of phones (`relistLeasablePhones`): every cycle while a
/// lease or a queue stands, and once a minute otherwise.
struct AdbFacts: Codable, Equatable, Sendable {
    let server: AdbServerState
    /// What the server lists, less the dead addresses of phones that are
    /// answering somewhere else — see the second initialiser.
    let devices: [AdbDeviceFact]
    /// Only phones missing from `devices`: a remembered row beside a live one
    /// would say the same thing twice.
    let remembered: [RememberedAdbAddress]
    /// The AVDs of this Mac, running or not — see `VirtualDevices`. The panel
    /// keeps a row for a leased one that is not running, and tells it from a
    /// phone that is away by this list.
    let avds: [String]

    /// No server, nothing seen, nothing remembered.
    static let empty = AdbFacts(
        server: AdbServerState(live: false, version: nil),
        devices: [],
        remembered: []
    )

    init(
        server: AdbServerState,
        devices: [AdbDeviceFact],
        remembered: [RememberedAdbAddress],
        avds: [String] = []
    ) {
        self.server = server
        self.devices = devices
        self.remembered = remembered
        self.avds = avds
    }

    /// What the block shows, assembled from what the server said and what the
    /// database remembers.
    ///
    /// Every name of every device present is collected, because a phone has
    /// more than one: on the cable the server calls it by its serial, on the
    /// network by its address. The switch to Wi-Fi remembers it under the cable
    /// serial, so a memory matched by serial alone stood in the block beside the
    /// very device it describes — met by the owner on 2026-09-22.
    ///
    /// The serial the phone itself answers with is the third, and the one that
    /// survives DHCP: a phone that comes back at another address is the same
    /// phone, and the memory of its old address has nothing left to offer.
    ///
    /// Every name is collected before any row is dropped, so that removing a
    /// dead address cannot hand the same address back as a memory row.
    init(
        devices: [AdbDeviceFact],
        version: Int?,
        remembered: [RememberedAdbAddress],
        avds: [String] = []
    ) {
        let live = version != nil
        let present = Set(
            devices.map(\.serial)
                + devices.compactMap(\.address)
                + devices.compactMap(\.phoneSerial)
        )
        self.init(
            server: AdbServerState(live: live, version: version),
            devices: Self.withoutDeadTwins(devices, remembered: remembered),
            remembered: remembered.filter {
                !present.contains($0.serial) && !present.contains($0.address)
            },
            avds: avds
        )
    }

    /// Without the addresses that are dead while the phone behind them answers
    /// elsewhere.
    ///
    /// The server lists transports, and the panel draws phones. A transport it
    /// can no longer reach stays `offline` in that list until somebody
    /// disconnects it — so a phone whose address changed is listed twice, once
    /// where it answers and once where it used to. Met by the owner on
    /// 2026-09-23: he pressed «Wi-Fi», the phone moved to another network a
    /// minute later, and the block stood with the phone on the cable and a
    /// second row of the same phone marked as not answering.
    ///
    /// Only a dead one goes. Two rows of one phone that both answer are the
    /// ordinary picture right after that press — the cable holds one while the
    /// network brings the other, and that second row is how the press is seen
    /// to have worked.
    ///
    /// Which phone a dead address belonged to is asked of two sources, because
    /// each of them alone has a hole. The phone's own answer
    /// (`AdbActions.phoneSerial`) is only ever taken while the address still
    /// answers, so a helper started after it died never heard it speak. The
    /// memory of a press outlives the helper, but holds one address per phone —
    /// the last one that worked.
    ///
    /// A dead address neither of them can name keeps its row: it might belong
    /// to the phone on the cable and it might not, and a row dropped on a guess
    /// is a phone hidden on a guess.
    ///
    /// DHCP can hand an address to another phone while the server still holds
    /// the dead transport, and then a name from either source is out of date
    /// and this drops a row that belonged to somebody else. What is lost then
    /// is a dead transport with a disconnect on it, never a phone within reach.
    private static func withoutDeadTwins(
        _ devices: [AdbDeviceFact],
        remembered: [RememberedAdbAddress]
    ) -> [AdbDeviceFact] {
        let answering = Set(
            devices
                .filter { $0.state == AdbDeviceState.device.wireName }
                .compactMap(\.phoneSerial)
        )
        let filedUnder = Dictionary(
            remembered.map { ($0.address, $0.serial) },
            uniquingKeysWith: { first, _ in first }
        )
        return devices.filter { device in
            guard device.link == AdbDeviceLink.network.rawValue,
                  device.state == AdbDeviceState.offline.wireName,
                  let phone = device.phoneSerial ?? device.address.flatMap({ filedUnder[$0] })
            else { return true }
            return !answering.contains(phone)
        }
    }
}

struct AdbServerState: Codable, Equatable, Sendable {
    let live: Bool
    /// The version the server answers with, absent when none is running.
    let version: Int?

    init(live: Bool, version: Int?) {
        self.live = live
        self.version = version
    }
}

/// One device as it travels to the panel.
struct AdbDeviceFact: Codable, Equatable, Sendable {
    let serial: String
    /// A code from the closed vocabulary in
    /// `protocol/fixtures/adb-device-states.json`.
    let state: String
    /// The server's own word, and only when `state` is `other`. A helper newer
    /// than the panel is a case this project has met before.
    let stateText: String?
    /// `usb`, `network` or `other`.
    let link: String
    let model: String?
    let address: String?

    /// True for a phone on Android's «Wireless debugging», whose `address` is
    /// the name of the service it announces — see
    /// `AdbDeviceListing.isWirelessDebugging(_:)`. The panel gives such a row a
    /// sign of its own: the same phone on `adb tcpip` stands beside it under
    /// the same name, and the two rows read as one phone twice. Absent for every
    /// other device, and from a helper too old to tell.
    let wirelessDebugging: Bool?

    /// The serial printed on the phone, when this build could learn it.
    ///
    /// On the cable it is the name the server already uses. On the network the
    /// server knows only an address, so the phone is asked — see
    /// `AdbActions.phoneSerial(onTransport:)`. Nothing for an emulator, and
    /// nothing for a phone that did not answer.
    let phoneSerial: String?

    /// Who made the phone, when it said so — see
    /// `AdbActions.whatThePhoneSays(onTransport:)`. Asked on the cable and on
    /// the network alike: the server's list has no word for it anywhere, nor
    /// for the three below.
    let manufacturer: String?

    /// The name the phone goes by — «Galaxy A55 5G» where the server prints
    /// `SM_A556E`.
    let phoneName: String?

    /// The Android it runs, as a person says it: `16`.
    let androidRelease: String?

    /// The API level of that Android, the number a build is checked against.
    let androidSdk: Int?

    /// The name of the emulator's AVD — `Pixel_4` — and nothing for a phone.
    /// What a lease on an emulator is kept under: its port is only where it
    /// runs today, and its `ro.serialno` is the same on every AVD.
    let avdName: String?

    /// Whether the emulator was started with a window, which its card offers
    /// to bring forward — see `VirtualDevices.avdWindows`. Nothing for a phone,
    /// and for an emulator whose process was not read.
    var avdWindow: Bool?

    /// The device's path on the bus (`usb:0-1`), its product (`a55xnsxx`)
    /// and its device (`a55x`), as the server lists them: names `adb -s`
    /// takes, read by the phone lease's guard. The panel shows none of them.
    var devpath: String?
    var product: String?
    var codename: String?

    /// - Parameter askedSerial: what the phone answered, for a device the
    ///   server names by address. Ignored for one on the cable, where the
    ///   server's own name for it is already the serial.
    /// - Parameter said: what the phone answered about itself.
    init(_ device: AdbDevice, askedSerial: String? = nil, said: AdbPhoneSays = .nothing) {
        serial = device.serial
        state = device.state.wireName
        stateText = device.state.text
        link = device.link.rawValue
        model = device.model
        address = device.address
        wirelessDebugging = AdbDeviceListing.isWirelessDebugging(device.serial) ? true : nil
        phoneSerial = device.link == .usb ? device.serial : askedSerial
        manufacturer = said.maker
        phoneName = said.name
        androidRelease = said.release
        androidSdk = said.sdk
        avdName = said.avdName
        devpath = device.devpath
        product = device.product
        codename = device.codename
    }
}

/// What a phone says about itself that the server's list does not — see
/// `AdbActions.whatThePhoneSays(onTransport:)`. Each part is nothing when the
/// phone did not say it, or said something that is not one.
struct AdbPhoneSays: Equatable, Sendable {
    var maker: String?
    var name: String?
    var release: String?
    var sdk: Int?
    /// An emulator's AVD — see `AdbDeviceFact.avdName`.
    var avdName: String?

    /// A phone that was asked and said nothing, which is worth remembering:
    /// it is not asked again while it stays in the list.
    static let nothing = AdbPhoneSays()

    /// Whether every part was said, so that nothing older is wanted in place
    /// of a gap. Not the AVD: a phone never says one, and would never be
    /// whole.
    var isWhole: Bool {
        maker != nil && name != nil && release != nil && sdk != nil
    }

    /// The gaps filled from what was known before — what a press keeps of a
    /// phone it is reconnecting by the same name.
    func filled(from known: AdbPhoneSays) -> AdbPhoneSays {
        AdbPhoneSays(
            maker: maker ?? known.maker,
            name: name ?? known.name,
            release: release ?? known.release,
            sdk: sdk ?? known.sdk,
            avdName: avdName ?? known.avdName
        )
    }
}
