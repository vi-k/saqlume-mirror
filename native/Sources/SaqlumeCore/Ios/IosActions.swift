import Foundation

/// Where an iOS device is attached.
///
/// `usbmuxd` says `USB` for the cable and `Network` for a device that syncs over
/// Wi-Fi. Anything else is a word from a system newer than this build, and the
/// panel draws no mark for it rather than inventing one.
enum IosDeviceLink: String, Codable, CaseIterable, Sendable {
    case usb
    case network
    case other

    init(connectionType: String?) {
        switch connectionType?.lowercased() {
        case "usb": self = .usb
        case "network": self = .network
        default: self = .other
        }
    }
}

/// What a device said about itself, and nothing it would not say.
///
/// Every field is absent for a device that never answered — locked, or attached
/// to a Mac it has not been told to trust. The panel then calls it by its UDID,
/// which is at least true.
struct IosDeviceDetails: Equatable, Sendable {
    /// What its owner named it: «iPhone (nashol)». Unlike an Android phone, an
    /// iPhone has a name of its own, so this is the one thing a row needs.
    let name: String?

    /// «iPhone 13 mini», said by the phone itself. No table of model codes: the
    /// phone knows the marketing name, and a table shipped here would go stale
    /// with every new phone Apple sells. `iPhone14,4` is the fallback, which is
    /// what the phone answers when it is too old to know the friendly one.
    let model: String?

    /// `26.6.2`, without the word iOS in front of it — that word is the panel's.
    let systemVersion: String?

    var isEmpty: Bool { name == nil && model == nil && systemVersion == nil }
}

/// Everything the panel asks about iOS devices, which is the list and the names.
///
/// No actions, by the owner's word of 2026-09-22: adb has a switch to Wi-Fi
/// because `adb tcpip` exists, and iOS has no counterpart — Wi-Fi sync is a
/// checkbox in Finder, ticked once for the life of a phone, and writing it from
/// here would need a trusted session this app does not open. So this side asks
/// and never tells. What Xcode says of a phone, and the one press that reaches
/// a phone itself, are `CoreDeviceActions`.
struct IosActions: Sendable {
    private static let nameKey = "DeviceName"
    private static let marketingKey = "MarketingName"
    private static let modelKey = "ProductType"
    private static let versionKey = "ProductVersion"

    private let socketPath: String

    init(socketPath: String = UsbmuxConversation.defaultSocketPath) {
        self.socketPath = socketPath
    }

    /// Every device attached right now, each of them once. A machine with no
    /// `usbmuxd` answers this with a failure, and the caller reads that as an
    /// empty list: it is not an error that there are no iPhones.
    func devices() throws -> [UsbmuxDeviceEntry] {
        Self.oneEach(try conversation(deadline: 1).listDevices())
    }

    /// What one device says about itself, in one conversation.
    ///
    /// Four keys down one channel rather than four channels: opening it is the
    /// expensive half, and the whole round trip took six milliseconds when it
    /// was measured on the owner's iPhone.
    func details(onDevice id: Int) throws -> IosDeviceDetails {
        let said = try conversation(deadline: 2).lockdownValues(
            [Self.nameKey, Self.marketingKey, Self.modelKey, Self.versionKey],
            onDevice: id
        )
        return IosDeviceDetails(
            name: Self.spoken(said[Self.nameKey]),
            model: Self.spoken(said[Self.marketingKey]) ?? Self.spoken(said[Self.modelKey]),
            systemVersion: Self.spoken(said[Self.versionKey])
        )
    }
}

private extension IosActions {
    func conversation(deadline: TimeInterval) -> UsbmuxConversation {
        UsbmuxConversation(path: socketPath, deadline: deadline)
    }

    /// One entry per device, the cable's one when there are two.
    ///
    /// A phone with Wi-Fi sync on is listed twice while the cable is in: the
    /// same UDID under two `DeviceID`s, one `USB` and one `Network`. That is the
    /// truth about the connections and not about the phone, and the panel draws
    /// phones — its rows are keyed by UDID, and two rows under one key do not
    /// double a phone, they blank the whole block.
    ///
    /// The cable wins because it is how this Mac actually reaches the phone, and
    /// because it is the half that changes: pull it out and the row says Wi-Fi
    /// by itself, with the name it already knows.
    static func oneEach(_ listed: [UsbmuxDeviceEntry]) -> [UsbmuxDeviceEntry] {
        var order: [String] = []
        var kept: [String: UsbmuxDeviceEntry] = [:]
        for entry in listed {
            guard let standing = kept[entry.udid] else {
                order.append(entry.udid)
                kept[entry.udid] = entry
                continue
            }
            if standing.link != .usb, entry.link == .usb { kept[entry.udid] = entry }
        }
        return order.compactMap { kept[$0] }
    }

    /// A word a row can carry, or nothing.
    ///
    /// A device names itself, so unlike a serial this can hold spaces and
    /// brackets and any alphabet at all. What it cannot hold is a line break —
    /// a row has one line, and a name with a second one in it would be drawn
    /// half-missing rather than read as odd.
    static func spoken(_ value: String?) -> String? {
        guard let said = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !said.isEmpty,
              said.count <= 64,
              !said.contains(where: \.isNewline)
        else { return nil }
        return said
    }
}
