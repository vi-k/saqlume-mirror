import Foundation

/// A phone as the lease sees it: one thing with many names.
///
/// The agent may call a phone by whatever adb or Xcode calls it (a cable serial,
/// `ip:port`, an mDNS name, a UDID), while a lease is kept under one `key`, the
/// phone's own identity. The caller builds this from what the helper has
/// sampled; the desk only matches names against it.
struct LeasablePhone: Equatable, Sendable {
    /// `ro.serialno` (`phone_serial`, else `serial`) for an Android phone, the
    /// AVD for an emulator, the UDID for an iPhone and an iOS simulator.
    let key: String
    let platform: DevicePlatform
    /// Every spelling the agent may use: adb serial, address, mDNS name, UDID,
    /// CoreDevice identifier.
    let names: Set<String>
    /// The phone's name for answers to the agent.
    let title: String?
    /// adb state `device`, an iPhone Xcode can reach, or a booted simulator:
    /// what the block shows as connected.
    let connected: Bool
    /// An iOS simulator rather than an iPhone, which the agent is told: the
    /// platform is `ios` for both, and a UDID does not say which.
    var simulator: Bool = false
    /// Other names a tool takes for the phone, which only the guard reads
    /// (`PhoneSpelling`): case-blind, and shared by several phones at once —
    /// unlike `names`, which a take resolves exactly and one phone alone
    /// has. An Android phone's model as adb lists it and as flutter calls
    /// it, and adb's `usb:`, `product:`, `model:` and `device:`; an iPhone's
    /// ECID, serial number, own name and DNS names, as Xcode says them.
    var spellings: Set<String> = []

    /// The same phone, going by `name` too.
    func adding(name: String) -> LeasablePhone {
        var phone = LeasablePhone(
            key: key, platform: platform, names: names.union([name]), title: title,
            connected: connected, simulator: simulator
        )
        phone.spellings = spellings
        return phone
    }

    /// The same phone, spelled `more` ways too.
    func adding(spellings more: Set<String>) -> LeasablePhone {
        var phone = self
        phone.spellings.formUnion(more)
        return phone
    }

    /// Whether `serial` is the adb server's name for an emulator,
    /// `emulator-<port>`. Such a name says where an emulator runs today and
    /// never which one: a lease is kept under its AVD instead.
    static func isEmulatorSerial(_ serial: String) -> Bool {
        let prefix = "emulator-"
        guard serial.hasPrefix(prefix), serial.count > prefix.count else { return false }
        return serial.dropFirst(prefix.count).allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// Whether `name` has the shape of a phone's name on the wire: a serial,
    /// `ip:port`, an mDNS service name, a UDID, or an iPhone's own name such
    /// as `Ivan's iPhone`. At most 256 UTF-8 bytes on one line, nothing
    /// unprintable, and words parted by single spaces with none at either end.
    ///
    /// Every route that takes a phone's name, and the hook bridge before it
    /// sends one, holds the name to this one check. A name is only ever
    /// compared with names the helper itself read, so a name of this shape
    /// that no phone has simply matches none.
    static func isPhoneName(_ name: String) -> Bool {
        guard !name.isEmpty, name.utf8.count <= 256,
              !name.hasPrefix(" "), !name.hasSuffix(" "), !name.contains("  ")
        else { return false }
        return name.unicodeScalars.allSatisfy { scalar in
            scalar == " "
                || !(scalar.properties.isWhitespace || scalar.properties.generalCategory == .control
                    || scalar.properties.generalCategory == .lineSeparator
                    || scalar.properties.generalCategory == .paragraphSeparator)
        }
    }
}

/// The agent left the phone unnamed and the helper cannot tell which is meant.
enum DeviceChoiceError: Error, Equatable {
    /// `candidates` are the keys of the phones (or leases) to choose from, sorted;
    /// empty when there is none at all.
    case whichDevice(candidates: [String])
}
