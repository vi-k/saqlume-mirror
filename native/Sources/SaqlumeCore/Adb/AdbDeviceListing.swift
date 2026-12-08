import Foundation

/// The answer to `host:devices-l`, line by line.
///
/// Shape measured on the live server 2026-09-21:
///
/// ```text
/// RZCX61HDS1H            device usb:0-1 product:a55xnsxx model:SM_A556E …
/// 192.168.14.184:5555    offline product:a55xnsxx model:SM_A556E
/// ```
///
/// The serial stands first, the state follows it, and then come fields of the
/// form `key:value`. The state is what lies between the two rather than the
/// next word, because one of the states the server prints is two words long
/// (`no permissions`).
enum AdbDeviceListing {
    static func parse(_ answer: String) -> [AdbDevice] {
        answer.split(separator: "\n").compactMap(device(fromLine:))
    }

    private static func device(fromLine line: Substring) -> AdbDevice? {
        let text = line.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty,
              // Printed by the `adb` client rather than the server, so it never
              // arrives here — but if a build ever sends it, it is not a device.
              !text.hasPrefix("List of devices attached") else { return nil }

        let parts = text.split(
            separator: " ", maxSplits: 1, omittingEmptySubsequences: true
        )
        guard parts.count == 2 else { return nil }
        let serial = String(parts[0])
        let words = parts[1].split(separator: " ", omittingEmptySubsequences: true)

        let firstField = words.firstIndex(where: isField) ?? words.endIndex
        let state = words[words.startIndex..<firstField].joined(separator: " ")
        guard !state.isEmpty else { return nil }

        var fields: [String: String] = [:]
        for word in words[firstField..<words.endIndex] where isField(word) {
            let pair = word.split(separator: ":", maxSplits: 1)
            fields[String(pair[0])] = String(pair[1])
        }

        let link: AdbDeviceLink =
            if fields["usb"] != nil { .usb }
            else if isAddress(serial) || isWirelessDebugging(serial) { .network }
            else { .other }

        return AdbDevice(
            serial: serial,
            state: AdbDeviceState(word: state),
            link: link,
            model: fields["model"],
            address: link == .network ? serial : nil,
            transportID: fields["transport_id"],
            devpath: fields["usb"].map { "usb:" + $0 },
            product: fields["product"],
            codename: fields["device"]
        )
    }

    /// The name a phone on Android's «Wireless debugging» goes by:
    /// `adb-<serial>-<suffix>._adb-tls-connect._tcp`, the service it announces.
    ///
    /// The server finds such a phone itself and calls it by that name rather
    /// than by `<host>:<port>` — measured on the owner's realme C53 2026-10-15.
    /// It is on the network all the same, and the name is where the server
    /// disconnects it, so it stands for the address. Held to letters, digits,
    /// `-` and `_` between the two ends, because the same test lets the name
    /// back into a request to the server: see `HelperRouteDecoding`.
    static func isWirelessDebugging(_ serial: String) -> Bool {
        let prefix = "adb-"
        let suffix = "._adb-tls-connect._tcp"
        guard serial.hasPrefix(prefix), serial.hasSuffix(suffix),
              serial.count > prefix.count + suffix.count else { return false }
        return serial.dropFirst(prefix.count).dropLast(suffix.count).allSatisfy {
            $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_")
        }
    }

    /// `key:value`, where the key is a bare name — as `usb:0-1`,
    /// `model:SM_A556E` and `transport_id:2` are.
    private static func isField(_ word: Substring) -> Bool {
        guard let colon = word.firstIndex(of: ":"), colon != word.startIndex else {
            return false
        }
        return word[word.startIndex..<colon].allSatisfy {
            $0.isLetter || $0.isNumber || $0 == "_"
        }
    }

    /// A serial that is really a place on the network: `<host>:<port>`.
    private static func isAddress(_ serial: String) -> Bool {
        guard let colon = serial.lastIndex(of: ":") else { return false }
        let port = serial[serial.index(after: colon)...]
        return !port.isEmpty && port.allSatisfy(\.isNumber) && colon != serial.startIndex
    }
}
