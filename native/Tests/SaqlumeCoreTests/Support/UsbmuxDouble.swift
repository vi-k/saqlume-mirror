#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
@testable import SaqlumeCore

/// A real listener on a Unix socket that speaks what `usbmuxd` speaks.
///
/// A double rather than a seam under the socket code, for the reason
/// `AdbServerDouble` is one: the failures worth a case are what the daemon
/// answers and what it declines to answer, not our own system calls. Scripted
/// one answer per connection, because every question here opens its own — a
/// listing is one connection, and a conversation with a device's `lockdownd` is
/// another that stops belonging to `usbmuxd` halfway through.
final class UsbmuxDouble: @unchecked Sendable {
    enum Answer {
        /// The device list, as `ListDevices` returns it.
        case devices([UsbmuxDeviceEntry])
        /// `Connect` accepted, then a value for every key asked of lockdown. A
        /// key absent from this dictionary answers the way a real device answers
        /// one it will not give: a reply with no value in it.
        case lockdown([String: String])
        /// `Connect` refused with a number of its own — a device that went away
        /// between the listing and the question.
        case connectRefused(Int)
        /// Accepted and never answered, so a case can meet a deadline.
        case silence
    }

    let path: String

    private let lock = NSLock()
    private var received: [[String]] = []
    private let answers: [Answer]
    private let listener: Int32
    private var stopped = false
    private let finished = DispatchSemaphore(value: 0)

    /// What each connection asked, in the order the connections arrived: the
    /// message type for `usbmuxd` itself, then every lockdown key behind it.
    ///
    /// Written before the answer that a question earns, never after. A double
    /// that recorded a conversation once it was over published it after the
    /// client had already read the last answer and returned, so a case could
    /// assert on this while the appending was still to come — green on a quiet
    /// machine, red on a loaded one. That was the failure of
    /// `testAnAttachedPhoneIsNamedByWhatItSaysOfItself` on CI 2026-09-23.
    var requests: [[String]] {
        lock.withLock { received }
    }

    /// How many connections have been made at all, which is what tells a cached
    /// answer from a fresh one.
    var connections: Int {
        lock.withLock { received.count }
    }

    init(answers: [Answer]) throws {
        self.answers = answers
        // Short on purpose: a socket address has room for 104 bytes of path, and
        // the temporary directory of a test run already spends half of it.
        path = NSTemporaryDirectory().appending("u-\(UInt32.random(in: 0...UInt32.max)).sock")
        unlink(path)

        let descriptor = Libc.socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw UsbmuxDoubleError.systemCall("socket") }

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            Libc.close(descriptor)
            throw UsbmuxDoubleError.systemCall("path")
        }
        withUnsafeMutableBytes(of: &address.sun_path) { field in
            field.copyBytes(from: bytes)
            field[bytes.count] = 0
        }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Libc.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, Libc.listen(descriptor, 8) == 0 else {
            Libc.close(descriptor)
            throw UsbmuxDoubleError.systemCall("bind")
        }
        listener = descriptor

        Thread.detachNewThread { [weak self] in self?.serve() }
    }

    func stop() {
        lock.withLock {
            guard !stopped else { return }
            stopped = true
            Libc.shutdown(listener, SHUT_RDWR)
            Libc.close(listener)
        }
        _ = finished.wait(timeout: .now() + 2)
        unlink(path)
    }

    private func serve() {
        var index = 0
        while true {
            let connection = Libc.accept(listener, nil, nil)
            guard connection >= 0 else { break }
            let answer = index < answers.count ? answers[index] : .silence
            index += 1
            answer.serve(on: connection, recording: { [weak self] asked in
                self?.lock.withLock {
                    self?.received.append(asked)
                    return (self?.received.count ?? 1) - 1
                } ?? 0
            }, extending: { [weak self] slot, key in
                self?.lock.withLock {
                    guard let self, slot < self.received.count else { return }
                    self.received[slot].append(key)
                }
            }, isStopped: { [weak self] in
                self?.lock.withLock { self?.stopped } ?? true
            })
            Libc.close(connection)
        }
        finished.signal()
    }
}

enum UsbmuxDoubleError: Error, Equatable {
    case systemCall(String)
}

private extension UsbmuxDouble.Answer {
    /// - Parameters:
    ///   - recording: takes down the question and answers with the place it was
    ///     written to, so what follows on the same connection can join it.
    ///   - extending: adds one lockdown key to that place. Called before the key
    ///     is answered, never after: the client cannot return until it has read
    ///     the answer, so a case that sees the client's result sees the whole
    ///     conversation behind it.
    func serve(
        on connection: Int32,
        recording: ([String]) -> Int,
        extending: (Int, String) -> Void,
        isStopped: () -> Bool
    ) {
        switch self {
        case let .devices(listed):
            guard let asked = readMux(connection) else { return }
            _ = recording([asked["MessageType"] as? String ?? ""])
            writeMux(connection, ["DeviceList": listed.map(Self.listed)])
        case let .lockdown(values):
            guard let asked = readMux(connection) else { return }
            let slot = recording([asked["MessageType"] as? String ?? ""])
            writeMux(connection, ["MessageType": "Result", "Number": 0])
            // Until the client closes: how many keys it wants is its business,
            // and a double that counted them would have to be told twice.
            while let request = readLockdown(connection) {
                let key = request["Key"] as? String ?? ""
                extending(slot, key)
                if let value = values[key] {
                    writeLockdown(connection, ["Request": "GetValue", "Value": value])
                } else {
                    writeLockdown(connection, ["Request": "GetValue", "Error": "GetProhibited"])
                }
            }
        case let .connectRefused(number):
            guard let asked = readMux(connection) else { return }
            _ = recording([asked["MessageType"] as? String ?? ""])
            writeMux(connection, ["MessageType": "Result", "Number": number])
        case .silence:
            if let asked = readMux(connection) {
                _ = recording([asked["MessageType"] as? String ?? ""])
            }
            while !isStopped() { usleep(20_000) }
        }
    }

    static func listed(_ entry: UsbmuxDeviceEntry) -> [String: Any] {
        [
            "DeviceID": entry.id,
            "MessageType": "Attached",
            "Properties": [
                "DeviceID": entry.id,
                "SerialNumber": entry.udid,
                "ConnectionType": entry.link == .usb ? "USB" : "Network",
            ] as [String: Any],
        ]
    }

    private func readMux(_ connection: Int32) -> [String: Any]? {
        guard let head = read(connection, count: 16) else { return nil }
        let length = Int(head.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).littleEndian })
        guard length > 16, let body = read(connection, count: length - 16) else { return nil }
        return plist(body)
    }

    private func readLockdown(_ connection: Int32) -> [String: Any]? {
        guard let head = read(connection, count: 4) else { return nil }
        let length = Int(head.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).bigEndian })
        guard length > 0, let body = read(connection, count: length) else { return nil }
        return plist(body)
    }

    private func plist(_ data: Data) -> [String: Any]? {
        try? PropertyListSerialization.propertyList(
            from: data, options: [], format: nil
        ) as? [String: Any]
    }

    private func writeMux(_ connection: Int32, _ message: [String: Any]) {
        guard let body = try? PropertyListSerialization.data(
            fromPropertyList: message, format: .xml, options: 0
        ) else { return }
        var frame = Data()
        withUnsafeBytes(of: UInt32(16 + body.count).littleEndian) { frame.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt32(1).littleEndian) { frame.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt32(8).littleEndian) { frame.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt32(1).littleEndian) { frame.append(contentsOf: $0) }
        frame.append(body)
        writeAll(connection, frame)
    }

    private func writeLockdown(_ connection: Int32, _ message: [String: Any]) {
        guard let body = try? PropertyListSerialization.data(
            fromPropertyList: message, format: .xml, options: 0
        ) else { return }
        var frame = Data()
        withUnsafeBytes(of: UInt32(body.count).bigEndian) { frame.append(contentsOf: $0) }
        frame.append(body)
        writeAll(connection, frame)
    }

    private func read(_ connection: Int32, count: Int) -> Data? {
        var bytes = [UInt8](repeating: 0, count: count)
        var filled = 0
        while filled < count {
            let taken = bytes[filled...].withUnsafeMutableBytes {
                Libc.read(connection, $0.baseAddress, count - filled)
            }
            if taken <= 0 { return nil }
            filled += taken
        }
        return Data(bytes)
    }

    private func writeAll(_ connection: Int32, _ data: Data) {
        var bytes = [UInt8](data)
        let total = bytes.count
        var offset = 0
        while offset < total {
            let remaining = total - offset
            let written = bytes[offset...].withUnsafeMutableBytes {
                Libc.write(connection, $0.baseAddress, remaining)
            }
            if written <= 0 { return }
            offset += written
        }
    }
}
