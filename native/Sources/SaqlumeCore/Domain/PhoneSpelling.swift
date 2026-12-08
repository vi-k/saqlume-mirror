import Foundation

/// How the phone lease's guard finds a phone by a name no phone goes by
/// exactly: the way the tool in the command reads a name.
///
/// An agent may call a held phone in a spelling the helper never matched:
/// `flutter run -d r5cx` (flutter 3.50 takes a case-blind prefix),
/// `adb -s 192.168.1.5` (adb takes an address without its port, and its
/// own `usb:`, `product:`, `model:` and `device:`), `devicectl --device`
/// with an ECID or a serial number. Without this the guard let such a
/// command through (2026-11-27).
///
/// Generous where unsure: case is let go of for every tool, though adb and
/// devicectl may hold to it, and so is the apostrophe: an iPhone is called
/// `Ivan’s iPhone` with U+2019, and an agent types `Ivan's iPhone` with the
/// one on its keyboard. A name the tool would not take costs a denial
/// the agent answers by naming the phone by its serial; a name the tool
/// takes and the guard misses costs a held phone.
enum PhoneSpelling {
    /// How a tool reads the name of a phone.
    enum Reader: Equatable, Sendable {
        /// flutter's `-d`: an id or a name, case-blind, exactly first and
        /// then by its start (`DeviceManager.getDevicesById`).
        case flutter
        /// adb's `-s` and `ANDROID_SERIAL` (`atransport::MatchesTarget`).
        case adb
        /// Every other tool: any spelling, case-blind, whole.
        case exact
    }

    /// The reader of the tool the bridge's touch names (`flutter run`,
    /// `adb shell`, `gradlew connected`, `devicectl device …`).
    static func reader(of what: String) -> Reader {
        if what.hasPrefix("flutter ") { return .flutter }
        if what.hasPrefix("adb ") || what.hasPrefix("gradlew ") { return .adb }
        return .exact
    }

    /// The phones `name` may mean when `reader`'s tool reads it, in the
    /// order of `phones`. Each phone is matched by its key, its names, its
    /// spellings and its title. Several are every phone the name fits:
    /// which of them the tool goes to, or whether it asks, is the tool's.
    static func phones(
        named name: String, by reader: Reader, among phones: [LeasablePhone]
    ) -> [LeasablePhone] {
        let wanted = folded(name)
        let exact = phones.filter { phone in
            let spelled = spellings(of: phone)
            if spelled.contains(wanted) { return true }
            guard reader == .adb else { return false }
            return adbFits(wanted, spelled)
        }
        guard exact.isEmpty, reader == .flutter else { return exact }
        return phones.filter { phone in spellings(of: phone).contains { $0.hasPrefix(wanted) } }
    }

    /// What `flutter devices` calls an Android phone, from the model adb
    /// lists: `cleanAdbDeviceName` of flutter 3.50.
    static func flutterName(ofModel model: String) -> String {
        model
            .replacingOccurrences(of: "___", with: ", ")
            .replacingOccurrences(of: "_", with: " ")
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")
    }

    /// The spellings of an Android phone beyond its serials: its model as
    /// adb lists it and as flutter calls it, and the `usb:`, `product:`,
    /// `model:` and `device:` adb takes. Nothing for a part not known.
    static func android(
        model: String?, devpath: String? = nil, product: String? = nil, codename: String? = nil
    ) -> Set<String> {
        var spelled: Set<String> = []
        if let model, !model.isEmpty {
            spelled.formUnion([model, flutterName(ofModel: model), "model:" + model])
        }
        if let devpath, !devpath.isEmpty { spelled.insert(devpath) }
        if let product, !product.isEmpty { spelled.insert("product:" + product) }
        if let codename, !codename.isEmpty { spelled.insert("device:" + codename) }
        return spelled
    }

    /// Every way an ECID may be written: in decimal, and in hex with and
    /// without `0x` and the zeros a UDID pads it to sixteen digits with.
    static func ecid(_ value: UInt64) -> Set<String> {
        let hex = String(value, radix: 16)
        let padded = String(repeating: "0", count: max(0, 16 - hex.count)) + hex
        return [String(value), hex, "0x" + hex, padded, "0x" + padded]
    }

    /// The DNS names CoreDevice lists, each whole and by its first label.
    static func hostnames(_ names: [String]) -> Set<String> {
        var spelled: Set<String> = []
        for name in names where !name.isEmpty {
            if let head = name.split(separator: ".").first {
                spelled.insert(name)
                spelled.insert(String(head))
            }
        }
        return spelled
    }

    private static func spellings(of phone: LeasablePhone) -> Set<String> {
        var all = phone.names.union(phone.spellings)
        all.insert(phone.key)
        if let title = phone.title { all.insert(title) }
        return Set(all.map(folded))
    }

    /// `name` lowered, its apostrophes and single quotation marks, typed or
    /// typeset, one ASCII apostrophe.
    private static func folded(_ name: String) -> String {
        String(name.lowercased().map { apostrophes.contains($0) ? "'" : $0 })
    }

    /// U+2018 and U+2019, the quotation marks macOS and iOS set for an
    /// apostrophe, and U+02BC, the modifier letter one.
    private static let apostrophes: Set<Character> = ["\u{2018}", "\u{2019}", "\u{02BC}"]

    /// A network phone by `[tcp:|udp:]host[:port]`, the port left out
    /// meaning the phone's own.
    private static func adbFits(_ wanted: String, _ spelled: Set<String>) -> Bool {
        var target = Substring(wanted)
        if target.hasPrefix("tcp:") || target.hasPrefix("udp:") { target = target.dropFirst(4) }
        if spelled.contains(String(target)) { return true }
        guard let (host, port) = address(target) else { return false }
        return spelled.contains { name in
            guard let (otherHost, otherPort) = address(Substring(name)), let otherPort else {
                return false
            }
            return otherHost == host && (port == nil || port == otherPort)
        }
    }

    /// `host` or `host:port`, the port all digits; nil for anything else,
    /// an IPv6 address among it.
    private static func address(_ text: Substring) -> (host: Substring, port: Substring?)? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        switch parts.count {
        case 1:
            return parts[0].isEmpty ? nil : (parts[0], nil)
        case 2:
            guard !parts[0].isEmpty, !parts[1].isEmpty,
                parts[1].allSatisfy({ $0.isASCII && $0.isNumber })
            else { return nil }
            return (parts[0], parts[1])
        default:
            return nil
        }
    }
}
