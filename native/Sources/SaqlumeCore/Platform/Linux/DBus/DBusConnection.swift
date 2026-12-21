#if os(Linux)
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import SystemLibC

/// A connection to the session bus (task 109) or the system bus (task 433):
/// SASL `EXTERNAL`, `Hello`, calls that wait for their reply with a time
/// limit, and signals by match rule. One reader thread takes every message off the socket; signal
/// handlers run on a queue of their own, so one may call the bus again.
///
/// The descriptor is the object's for its whole life and is closed in
/// `deinit` alone: the reader holds the object, so that comes after it has
/// stopped. An end of the bus or `close()` only shuts the socket down. A
/// descriptor closed when the bus ended was shut down again by `close()`
/// later, by then under the number the next connection had been given.
final class DBusConnection: @unchecked Sendable {
    typealias SignalHandler = @Sendable (DBusMessage) -> Void

    private final class Pending: @unchecked Sendable {
        let done = DispatchSemaphore(value: 0)
        var result: Result<DBusMessage, DBusError>?
    }

    private let descriptor: Int32
    private let lock = NSLock()
    private let writing = NSLock()
    private let signals = DispatchQueue(label: "saqlume.dbus.signals")
    private var serial: UInt32 = 0
    private var pending: [UInt32: Pending] = [:]
    private var handlers: [Int: (rule: DBusMatch, handler: SignalHandler)] = [:]
    private var nextHandler = 0
    private var closedFlag = false
    private var closeHandlers: [@Sendable () -> Void] = []
    private(set) var uniqueName = ""

    /// The default limit of a call: a bus that has not answered in this long
    /// is stuck, and the helper's cycle must not stand behind it.
    static let callTimeout: TimeInterval = 5

    /// Takes over `descriptor`, a connected stream socket: authenticates,
    /// starts reading and says `Hello`.
    init(descriptor: Int32, uid: uid_t = geteuid()) throws {
        // Before the object is whole: a refusal closes the descriptor here,
        // and no `deinit` comes after to close it again.
        do {
            try Self.authenticate(descriptor, uid: uid)
        } catch {
            _ = SystemLibC.close(descriptor)
            throw error
        }
        self.descriptor = descriptor
        let thread = Thread { [self] in readLoop() }
        thread.name = "saqlume.dbus.reader"
        thread.start()
        do {
            let hello = try call(.call(
                destination: "org.freedesktop.DBus", path: "/org/freedesktop/DBus",
                interface: "org.freedesktop.DBus", member: "Hello"))
            uniqueName = hello.body.first?.string ?? ""
        } catch {
            // The reader stops on it and lets go; `deinit` closes.
            close()
            throw error
        }
    }

    /// The session bus of this user: `DBUS_SESSION_BUS_ADDRESS`, else the
    /// runtime folder's `bus`.
    static func session(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws -> DBusConnection {
        var paths = DBusAddress.unixPaths(environment["DBUS_SESSION_BUS_ADDRESS"] ?? "")
        let runtime = environment["XDG_RUNTIME_DIR"] ?? "/run/user/\(geteuid())"
        paths.append(.path(runtime + "/bus"))
        var lastError: Error = DBusError.noBus
        for path in paths {
            do {
                return try DBusConnection(descriptor: try DBusAddress.connect(path))
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    /// The system bus: `DBUS_SYSTEM_BUS_ADDRESS`, else its well-known
    /// socket (task 433).
    static func system(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws -> DBusConnection {
        var paths = DBusAddress.unixPaths(environment["DBUS_SYSTEM_BUS_ADDRESS"] ?? "")
        paths.append(.path("/run/dbus/system_bus_socket"))
        var lastError: Error = DBusError.noBus
        for path in paths {
            do {
                return try DBusConnection(descriptor: try DBusAddress.connect(path))
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    deinit {
        _ = shutdown(descriptor, SHUT_RDWR)
        _ = SystemLibC.close(descriptor)
    }

    var isClosed: Bool { lock.withLock { closedFlag } }

    /// Called once, on the reader thread, when the connection ends; at once
    /// when it has ended already.
    func onClose(_ handler: @escaping @Sendable () -> Void) {
        let already = lock.withLock { () -> Bool in
            if closedFlag { return true }
            closeHandlers.append(handler)
            return false
        }
        if already { handler() }
    }

    /// Ends the connection: the reader hears it and stops; the descriptor
    /// stays the object's till `deinit`.
    func close() {
        _ = shutdown(descriptor, SHUT_RDWR)
    }

    // MARK: - Calls

    func call(_ message: DBusMessage, timeout: TimeInterval = DBusConnection.callTimeout) throws -> DBusMessage {
        let waiting = Pending()
        let number = try send(message, registering: waiting)
        if waiting.done.wait(timeout: .now() + timeout) == .timedOut {
            lock.withLock { _ = pending.removeValue(forKey: number) }
            throw DBusError.timedOut
        }
        switch waiting.result {
        case let .success(reply)?: return reply
        case let .failure(error)?: throw error
        case nil: throw DBusError.disconnected
        }
    }

    /// Sends without waiting: a signal, a reply, or a call whose answer
    /// nobody needs.
    @discardableResult
    func send(_ message: DBusMessage) throws -> UInt32 {
        try send(message, registering: nil)
    }

    private func send(_ message: DBusMessage, registering waiting: Pending?) throws -> UInt32 {
        let number = try lock.withLock { () throws -> UInt32 in
            guard !closedFlag else { throw DBusError.disconnected }
            serial = serial &+ 1
            if serial == 0 { serial = 1 }
            if let waiting { pending[serial] = waiting }
            return serial
        }
        let bytes = try message.encoded(serial: number)
        do {
            try writing.withLock { try Self.writeAll(descriptor, bytes) }
        } catch {
            lock.withLock { _ = pending.removeValue(forKey: number) }
            throw error
        }
        return number
    }

    /// Hears the signals `rule` matches, asking the bus to route them here.
    @discardableResult
    func subscribe(_ rule: DBusMatch, handler: @escaping SignalHandler) throws -> Int {
        let id = lock.withLock { () -> Int in
            nextHandler += 1
            handlers[nextHandler] = (rule, handler)
            return nextHandler
        }
        do {
            _ = try call(.call(
                destination: "org.freedesktop.DBus", path: "/org/freedesktop/DBus",
                interface: "org.freedesktop.DBus", member: "AddMatch", body: [.string(rule.text)]))
        } catch {
            _ = lock.withLock { handlers.removeValue(forKey: id) }
            throw error
        }
        return id
    }

    // MARK: - Reading

    private func readLoop() {
        var buffer: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        reading: while true {
            let count = chunk.withUnsafeMutableBytes { read(descriptor, $0.baseAddress, $0.count) }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { break }
            buffer.append(contentsOf: chunk[0..<count])
            while true {
                let length: Int?
                do {
                    length = try DBusMessage.length(ofFrameStarting: buffer[...])
                } catch {
                    break reading
                }
                guard let length, buffer.count >= length else { break }
                let frame = Array(buffer[0..<length])
                buffer.removeFirst(length)
                guard let message = try? DBusMessage.decode(frame) else { break reading }
                deliver(message)
            }
        }
        finish()
    }

    private func deliver(_ message: DBusMessage) {
        switch message.kind {
        case .reply, .error:
            guard let replySerial = message.replySerial,
                  let waiting = lock.withLock({ pending.removeValue(forKey: replySerial) })
            else { return }
            if message.kind == .error {
                waiting.result = .failure(.remote(
                    name: message.errorName ?? "org.freedesktop.DBus.Error.Failed",
                    message: message.body.first?.string))
            } else {
                waiting.result = .success(message)
            }
            waiting.done.signal()
        case .signal:
            let matching = lock.withLock { handlers.values.filter { $0.rule.matches(message) } }
            for entry in matching {
                signals.async { entry.handler(message) }
            }
        case .call:
            // Nothing is served here; a caller that waits is told so.
            guard message.flags & DBusMessage.noReplyExpected == 0, let sender = message.sender else { return }
            var refusal = DBusMessage(kind: .error, errorName: "org.freedesktop.DBus.Error.UnknownMethod")
            refusal.replySerial = message.serial
            refusal.destination = sender
            refusal.body = [.string("Saqlume serves nothing on the bus")]
            _ = try? send(refusal)
        }
    }

    private func finish() {
        let (waiting, closing) = lock.withLock { () -> ([Pending], [@Sendable () -> Void]) in
            closedFlag = true
            let all = Array(pending.values)
            pending.removeAll()
            let closing = closeHandlers
            closeHandlers.removeAll()
            return (all, closing)
        }
        for entry in waiting {
            entry.result = .failure(.disconnected)
            entry.done.signal()
        }
        for handler in closing { handler() }
    }

    // MARK: - The socket

    private static func writeAll(_ descriptor: Int32, _ bytes: [UInt8]) throws {
        var sent = 0
        while sent < bytes.count {
            let count = bytes.withUnsafeBytes {
                Libc.socketWrite(descriptor, $0.baseAddress! + sent, bytes.count - sent)
            }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { throw DBusError.disconnected }
            sent += count
        }
    }

    /// The handshake may take this long; a bus that says nothing in it is
    /// not one to wait on.
    static let handshakeTimeout: Int32 = 5_000

    private static func authenticate(_ descriptor: Int32, uid: uid_t) throws {
        let hexUID = String("\(uid)".utf8.map { String(format: "%02x", $0) }.joined())
        try writeAll(descriptor, [0] + Array("AUTH EXTERNAL \(hexUID)\r\n".utf8))
        let answer = try readLine(descriptor)
        guard answer.hasPrefix("OK ") else { throw DBusError.authenticationRefused(answer) }
        try writeAll(descriptor, Array("BEGIN\r\n".utf8))
    }

    /// One line of the handshake, a byte at a time: the bytes after it are
    /// the first message, and are the reader thread's to take.
    private static func readLine(_ descriptor: Int32) throws -> String {
        var line: [UInt8] = []
        while line.count < 512 {
            var ready = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let polled = poll(&ready, 1, handshakeTimeout)
            if polled < 0, errno == EINTR { continue }
            guard polled > 0 else { throw DBusError.timedOut }
            var byte: UInt8 = 0
            let count = read(descriptor, &byte, 1)
            if count < 0, errno == EINTR { continue }
            guard count == 1 else { throw DBusError.disconnected }
            if byte == UInt8(ascii: "\n"), line.last == UInt8(ascii: "\r") {
                return String(decoding: line.dropLast(), as: UTF8.self)
            }
            line.append(byte)
        }
        throw DBusError.authenticationRefused("a line over 512 bytes")
    }
}

/// A match rule: the signals a subscriber hears.
struct DBusMatch: Equatable, Sendable {
    var sender: String?
    var interface: String?
    var member: String?
    var path: String?
    /// The first argument, when it must be this string (`arg0`).
    var firstArgument: String?

    var text: String {
        var parts = ["type='signal'"]
        func add(_ key: String, _ value: String?) {
            if let value { parts.append("\(key)='\(value.replacingOccurrences(of: "'", with: "'\\''"))'") }
        }
        add("sender", sender)
        add("interface", interface)
        add("member", member)
        add("path", path)
        add("arg0", firstArgument)
        return parts.joined(separator: ",")
    }

    /// Senders are matched by the bus, which knows which unique name owns
    /// a well-known one; here the rest, so two subscriptions on one
    /// connection hear only their own.
    func matches(_ message: DBusMessage) -> Bool {
        guard message.kind == .signal else { return false }
        if let interface, message.interface != interface { return false }
        if let member, message.member != member { return false }
        if let path, message.path != path { return false }
        if let firstArgument, message.body.first?.string != firstArgument { return false }
        return true
    }
}

/// Where a bus is, from its address string.
enum DBusAddress {
    enum Socket: Equatable {
        case path(String)
        case abstract(String)
    }

    /// The `unix:` addresses of `address`, in order; `%xx` escapes undone.
    static func unixPaths(_ address: String) -> [Socket] {
        address.split(separator: ";").compactMap { entry in
            guard entry.hasPrefix("unix:") else { return nil }
            var keys: [String: String] = [:]
            for pair in entry.dropFirst("unix:".count).split(separator: ",") {
                let parts = pair.split(separator: "=", maxSplits: 1)
                if parts.count == 2 { keys[String(parts[0])] = unescape(parts[1]) }
            }
            if let path = keys["path"] { return .path(path) }
            if let name = keys["abstract"] { return .abstract(name) }
            return nil
        }
    }

    private static func unescape(_ text: Substring) -> String {
        var bytes: [UInt8] = []
        var index = text.utf8.startIndex
        let utf8 = text.utf8
        while index < utf8.endIndex {
            let byte = utf8[index]
            if byte == UInt8(ascii: "%"),
               let high = utf8.index(index, offsetBy: 1, limitedBy: utf8.endIndex), high < utf8.endIndex,
               let low = utf8.index(index, offsetBy: 2, limitedBy: utf8.endIndex), low < utf8.endIndex,
               let value = UInt8(String(decoding: [utf8[high], utf8[low]], as: UTF8.self), radix: 16) {
                bytes.append(value)
                index = utf8.index(index, offsetBy: 3)
            } else {
                bytes.append(byte)
                index = utf8.index(after: index)
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func connect(_ socketAddress: Socket) throws -> Int32 {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw DBusError.noBus }
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let name: [UInt8]
        switch socketAddress {
        case let .path(path): name = Array(path.utf8) + [0]
        case let .abstract(text): name = [0] + Array(text.utf8)
        }
        let room = MemoryLayout.size(ofValue: address.sun_path)
        guard name.count <= room else {
            _ = SystemLibC.close(descriptor)
            throw DBusError.noBus
        }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: name) }
        let length = socklen_t(MemoryLayout<sa_family_t>.size + name.count)
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { SystemLibC.connect(descriptor, $0, length) }
        }
        guard connected == 0 else {
            _ = SystemLibC.close(descriptor)
            throw DBusError.noBus
        }
        return descriptor
    }
}
#endif
