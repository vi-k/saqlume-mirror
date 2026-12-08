import Darwin
import Dispatch
import Foundation

/// What a conversation with `usbmuxd` can end in.
///
/// `noService` is not a breakage: a Mac without the socket is a Mac with no iOS
/// devices to speak of, and the block says nothing rather than showing an error.
enum UsbmuxConversationFailure: Error, Equatable, Sendable {
    case noService
    case deadlineExceeded
    /// `usbmuxd` answered with a result number of its own — a device that went
    /// away between the listing and the connect answers this way.
    case refused(Int)
    case malformed
    case systemCall(Int32)
}

/// One request to `usbmuxd`, the daemon macOS already runs for every iOS device
/// it has ever seen.
///
/// Saqlume speaks this protocol rather than running `xcrun devicectl` or
/// `ideviceinfo`, for the same reason it speaks adb's: a socket asks a question,
/// and a binary is an installation. `devicectl` needs the whole of Xcode on the
/// machine of everyone who runs saqlume, takes seconds to answer, and would mean
/// a process spawned on every question the panel asks; `ideviceinfo` is a
/// Homebrew package. The socket is part of the system and answered the same
/// questions in a millisecond — measured 2026-09-22 on the owner's Mac.
///
/// That is about the list. Whether a listed phone can be debugged is Xcode's
/// to say, and only where there is an Xcode: see `CoreDeviceActions`, which
/// found on 2026-09-26 that CoreDevice answers in 0.03 s rather than seconds.
///
/// Two framings, one after the other. A question to `usbmuxd` itself is a
/// sixteen-byte header — length, version, kind, tag, little-endian — and a
/// property list behind it. After `Connect` the socket stops belonging to
/// `usbmuxd` and becomes the device's own channel, where `lockdownd` frames its
/// property lists with four big-endian bytes of length and nothing else.
struct UsbmuxConversation: Sendable {
    static let defaultSocketPath = "/var/run/usbmuxd"

    /// Where `lockdownd` listens on the device itself. `usbmuxd` wants it in
    /// network byte order, which is the one detail of this protocol that cannot
    /// be guessed from a packet capture.
    private static let lockdownPort: UInt16 = 62078

    /// The plist message kind. `usbmuxd` also speaks an older binary dialect;
    /// nothing here uses it.
    private static let plistMessage: UInt32 = 8

    private let path: String
    private let seconds: TimeInterval

    init(path: String = UsbmuxConversation.defaultSocketPath, deadline: TimeInterval = 1) {
        self.path = path
        seconds = max(deadline, 0.01)
    }

    /// Everything attached right now, by the cable or over the network.
    func listDevices() throws -> [UsbmuxDeviceEntry] {
        let socket = try connect()
        defer { Darwin.close(socket) }
        let limit = Deadline(after: seconds)
        try send(Self.preamble("ListDevices"), on: socket, before: limit)
        let answer = try readMuxPlist(on: socket, before: limit)
        guard let listed = answer["DeviceList"] as? [[String: Any]] else {
            throw UsbmuxConversationFailure.malformed
        }
        return listed.compactMap(UsbmuxDeviceEntry.init(listed:))
    }

    /// What the device says about itself, asked of its `lockdownd`.
    ///
    /// No session and no pairing handshake: the keys a name is built from are
    /// the public ones, and a phone answers them whether or not it has ever
    /// trusted this Mac. That is deliberate — starting a session is what makes a
    /// phone ask its owner to trust the computer, and a panel that draws a list
    /// must never put a dialogue on his phone. Keys outside that set answer
    /// `GetProhibited`, which arrives as a reply with no value and is skipped
    /// here.
    func lockdownValues(_ keys: [String], onDevice id: Int) throws -> [String: String] {
        let socket = try connect()
        defer { Darwin.close(socket) }
        let limit = Deadline(after: seconds)

        var ask = Self.preamble("Connect")
        ask["DeviceID"] = id
        ask["PortNumber"] = Int(Self.lockdownPort.bigEndian)
        try send(ask, on: socket, before: limit)
        let opened = try readMuxPlist(on: socket, before: limit)
        let number = opened["Number"] as? Int ?? -1
        guard number == 0 else { throw UsbmuxConversationFailure.refused(number) }

        var found: [String: String] = [:]
        for key in keys {
            try sendLockdown(
                ["Request": "GetValue", "Key": key, "Label": "Saqlume"],
                on: socket,
                before: limit
            )
            let reply = try readLockdownPlist(on: socket, before: limit)
            if let value = reply["Value"] as? String { found[key] = value }
        }
        return found
    }
}

/// One device as `usbmuxd` lists it. Nothing here comes from the device: the
/// daemon knows where it is attached and what it calls itself, and everything
/// else is a question for `lockdownd`.
struct UsbmuxDeviceEntry: Equatable, Sendable {
    /// The daemon's own handle, good only while the device stays attached. It is
    /// the address of a channel, not an identity — see `IosDevice.udid` for the
    /// one that is.
    let id: Int
    let udid: String
    let link: IosDeviceLink

    init?(listed: [String: Any]) {
        guard let id = listed["DeviceID"] as? Int,
              let properties = listed["Properties"] as? [String: Any],
              let udid = properties["SerialNumber"] as? String,
              !udid.isEmpty
        else { return nil }
        self.id = id
        self.udid = udid
        link = IosDeviceLink(connectionType: properties["ConnectionType"] as? String)
    }

    init(id: Int, udid: String, link: IosDeviceLink) {
        self.id = id
        self.udid = udid
        self.link = link
    }
}

private extension UsbmuxConversation {
    /// What every question to `usbmuxd` carries before its own fields. The name
    /// travels because the daemon logs it, and this is the one place saqlume
    /// appears in a system daemon's journal.
    static func preamble(_ message: String) -> [String: Any] {
        [
            "MessageType": message,
            "ClientVersionString": "saqlume",
            "ProgName": "saqlume",
            "kLibUSBMuxVersion": 3,
        ]
    }

    struct Deadline {
        let instant: DispatchTime

        init(after seconds: TimeInterval) {
            instant = DispatchTime.now() + seconds
        }

        /// Milliseconds left, or nothing when the time is up.
        var remaining: Int32? {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < instant.uptimeNanoseconds else { return nil }
            let left = instant.uptimeNanoseconds - now
            return Int32(min((left + 999_999) / 1_000_000, 60_000))
        }
    }

    func connect() throws -> Int32 {
        let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw UsbmuxConversationFailure.systemCall(errno) }
        var opened = false
        defer { if !opened { Darwin.close(descriptor) } }

        let flags = fcntl(descriptor, F_GETFL)
        var noSigPipe: Int32 = 1
        guard flags >= 0,
              fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) == 0,
              setsockopt(
                  descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe,
                  socklen_t(MemoryLayout<Int32>.size)
              ) == 0
        else { throw UsbmuxConversationFailure.systemCall(errno) }

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(path.utf8)
        let room = MemoryLayout.size(ofValue: address.sun_path)
        guard bytes.count < room else { throw UsbmuxConversationFailure.noService }
        withUnsafeMutableBytes(of: &address.sun_path) { field in
            field.copyBytes(from: bytes)
            field[bytes.count] = 0
        }

        let started = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if started != 0 {
            let reason = errno
            guard reason == EINPROGRESS || reason == EALREADY || reason == EWOULDBLOCK else {
                throw Self.failure(forConnect: reason)
            }
            let limit = Deadline(after: seconds)
            guard let milliseconds = limit.remaining,
                  wait(descriptor, for: Int16(POLLOUT), milliseconds: milliseconds)
            else { throw UsbmuxConversationFailure.deadlineExceeded }
            let pending = pendingError(descriptor)
            guard pending == 0 else { throw Self.failure(forConnect: pending) }
        }
        opened = true
        return descriptor
    }

    /// No socket and nobody listening say the same thing: this machine has no
    /// `usbmuxd` to ask.
    static func failure(forConnect code: Int32) -> UsbmuxConversationFailure {
        switch code {
        case ECONNREFUSED, ENOENT, EACCES: .noService
        default: .systemCall(code)
        }
    }

    func pendingError(_ descriptor: Int32) -> Int32 {
        var error: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &error, &length) == 0 else {
            return errno
        }
        return error
    }

    /// True when the socket said anything at all, false only on the deadline.
    /// What actually happened is asked of the socket afterwards rather than
    /// guessed from the wake-up — the same lesson `AdbHostConversation` records.
    func wait(_ descriptor: Int32, for events: Int16, milliseconds: Int32) -> Bool {
        var watched = pollfd(fd: descriptor, events: events, revents: 0)
        while true {
            let ready = Darwin.poll(&watched, 1, milliseconds)
            if ready > 0 { return true }
            if ready < 0, errno == EINTR { continue }
            return false
        }
    }

    func send(_ message: [String: Any], on descriptor: Int32, before limit: Deadline) throws {
        let body = try Self.encoded(message)
        var frame = Data()
        frame.append(Self.littleEndian(UInt32(16 + body.count)))
        frame.append(Self.littleEndian(1))
        frame.append(Self.littleEndian(Self.plistMessage))
        frame.append(Self.littleEndian(1))
        frame.append(body)
        try write(frame, on: descriptor, before: limit)
    }

    func sendLockdown(
        _ message: [String: Any],
        on descriptor: Int32,
        before limit: Deadline
    ) throws {
        let body = try Self.encoded(message)
        var frame = Data()
        frame.append(Self.bigEndian(UInt32(body.count)))
        frame.append(body)
        try write(frame, on: descriptor, before: limit)
    }

    static func encoded(_ message: [String: Any]) throws -> Data {
        do {
            return try PropertyListSerialization.data(
                fromPropertyList: message, format: .xml, options: 0
            )
        } catch {
            throw UsbmuxConversationFailure.malformed
        }
    }

    static func littleEndian(_ value: UInt32) -> Data {
        withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }

    static func bigEndian(_ value: UInt32) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }

    /// An answer from `usbmuxd`: its own header, and the length in it counts the
    /// header itself.
    func readMuxPlist(on descriptor: Int32, before limit: Deadline) throws -> [String: Any] {
        let head = try read(count: 16, on: descriptor, before: limit)
        let length = Int(head.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).littleEndian })
        guard length >= 16, length <= 1 << 22 else {
            throw UsbmuxConversationFailure.malformed
        }
        return try Self.decoded(try read(count: length - 16, on: descriptor, before: limit))
    }

    /// An answer from the device: four bytes of length, then the plist.
    func readLockdownPlist(on descriptor: Int32, before limit: Deadline) throws -> [String: Any] {
        let head = try read(count: 4, on: descriptor, before: limit)
        let length = Int(head.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).bigEndian })
        guard length > 0, length <= 1 << 22 else {
            throw UsbmuxConversationFailure.malformed
        }
        return try Self.decoded(try read(count: length, on: descriptor, before: limit))
    }

    static func decoded(_ data: Data) throws -> [String: Any] {
        guard let plist = try? PropertyListSerialization.propertyList(
            from: data, options: [], format: nil
        ), let dictionary = plist as? [String: Any] else {
            throw UsbmuxConversationFailure.malformed
        }
        return dictionary
    }

    func write(_ data: Data, on descriptor: Int32, before limit: Deadline) throws {
        let bytes = [UInt8](data)
        var offset = 0
        while offset < bytes.count {
            guard let milliseconds = limit.remaining else {
                throw UsbmuxConversationFailure.deadlineExceeded
            }
            let remaining = bytes.count - offset
            let written = bytes[offset...].withUnsafeBytes {
                Darwin.write(descriptor, $0.baseAddress, remaining)
            }
            if written > 0 {
                offset += written
                continue
            }
            if written < 0, errno == EINTR { continue }
            if written < 0, errno == EAGAIN || errno == EWOULDBLOCK {
                guard wait(descriptor, for: Int16(POLLOUT), milliseconds: milliseconds) else {
                    throw UsbmuxConversationFailure.deadlineExceeded
                }
                continue
            }
            throw UsbmuxConversationFailure.systemCall(errno)
        }
    }

    func read(count: Int, on descriptor: Int32, before limit: Deadline) throws -> Data {
        var bytes = [UInt8]()
        while bytes.count < count {
            guard let milliseconds = limit.remaining else {
                throw UsbmuxConversationFailure.deadlineExceeded
            }
            guard wait(descriptor, for: Int16(POLLIN), milliseconds: milliseconds) else {
                throw UsbmuxConversationFailure.deadlineExceeded
            }
            var buffer = [UInt8](repeating: 0, count: count - bytes.count)
            let taken = buffer.withUnsafeMutableBytes {
                Darwin.read(descriptor, $0.baseAddress, count - bytes.count)
            }
            if taken > 0 {
                bytes.append(contentsOf: buffer.prefix(taken))
                continue
            }
            if taken == 0 { throw UsbmuxConversationFailure.malformed }
            if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK { continue }
            throw UsbmuxConversationFailure.systemCall(errno)
        }
        return Data(bytes)
    }
}
