import Darwin
import Dispatch
import Foundation

/// What a conversation with the adb server can end in.
///
/// `noServer` is not a breakage and does not read as one: the server on this
/// machine vanished three times in the day the design was measured, taking the
/// owner's `logcat` with it each time, and the panel has to say so plainly
/// rather than show an error.
enum AdbConversationFailure: Error, Equatable, Sendable {
    case noServer
    case deadlineExceeded
    /// The server said `OKAY` to a host service and then nothing more before the
    /// deadline. It is alive and it took the request; what it is waiting on is
    /// whatever the service is about — for `host:connect`, the address.
    case answerOverdue
    /// The server said `FAIL` and these were its own words.
    case rejected(String)
    case malformed
    case systemCall(Int32)
}

/// One request to the adb server, one connection.
///
/// Saqlume speaks this protocol instead of running `adb`, and the reason is a
/// measurement rather than taste: any invocation of the binary starts a server
/// when none is running, and a server started in the wrong context takes port
/// 5037 while being unable to reach the phone — see
/// `docs/records/2026-09-21-adb-devices-in-the-panel-design.md`. A socket
/// cannot start anything.
///
/// Two shapes of answer, both measured 2026-09-21. A host service answers with
/// `OKAY` and a block whose length arrives as four hexadecimal digits, and the
/// server closes the connection afterwards — hence one service per connection.
/// `host:transport:` answers with a bare `OKAY` and **no length behind it**;
/// what follows belongs to the device, which ends it by closing.
struct AdbHostConversation: Sendable {
    private let port: UInt16
    private let seconds: TimeInterval

    init(port: UInt16 = 5037, deadline: TimeInterval = 1) {
        self.port = port
        seconds = max(deadline, 0.01)
    }

    /// A service the server answers itself, such as `host:devices-l`.
    func hostService(_ service: String) throws -> String {
        let socket = try connect()
        defer { Darwin.close(socket) }
        let limit = Deadline(after: seconds)
        try send(service, on: socket, before: limit)
        try expectOkay(on: socket, before: limit)
        do {
            return try readBlock(on: socket, before: limit)
        } catch AdbConversationFailure.deadlineExceeded {
            throw AdbConversationFailure.answerOverdue
        }
    }

    /// A service the device answers, reached through its transport.
    func deviceService(_ service: String, onTransport serial: String) throws -> String {
        let socket = try connect()
        defer { Darwin.close(socket) }
        let limit = Deadline(after: seconds)
        try send("host:transport:\(serial)", on: socket, before: limit)
        try expectOkay(on: socket, before: limit)
        try send(service, on: socket, before: limit)
        try expectOkay(on: socket, before: limit)
        let answer = try readUntilClose(on: socket, before: limit)
        return answer.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private extension AdbHostConversation {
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
        let descriptor = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw AdbConversationFailure.systemCall(errno) }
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
        else { throw AdbConversationFailure.systemCall(errno) }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
        let started = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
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
            else { throw AdbConversationFailure.deadlineExceeded }
            let pending = pendingError(descriptor)
            guard pending == 0 else { throw Self.failure(forConnect: pending) }
        }
        opened = true
        return descriptor
    }

    /// Nobody listening is the one connect failure with a meaning of its own.
    static func failure(forConnect code: Int32) -> AdbConversationFailure {
        code == ECONNREFUSED ? .noServer : .systemCall(code)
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
    ///
    /// Asking `revents` for the event we waited on would be wrong here: a
    /// refused connection wakes `poll` with `POLLERR` and `POLLHUP` and no
    /// `POLLOUT`, and reading that as silence turned «nobody is listening» into
    /// «the server is slow» — which is the opposite of what the panel must say.
    /// What actually happened is asked of the socket afterwards, not guessed
    /// from the wake-up.
    func wait(_ descriptor: Int32, for events: Int16, milliseconds: Int32) -> Bool {
        var watched = pollfd(fd: descriptor, events: events, revents: 0)
        while true {
            let ready = Darwin.poll(&watched, 1, milliseconds)
            if ready > 0 { return true }
            if ready < 0, errno == EINTR { continue }
            return false
        }
    }

    func send(_ service: String, on descriptor: Int32, before limit: Deadline) throws {
        let frame = Array(String(format: "%04x", service.utf8.count).utf8) + Array(service.utf8)
        var offset = 0
        while offset < frame.count {
            guard let milliseconds = limit.remaining else {
                throw AdbConversationFailure.deadlineExceeded
            }
            let remaining = frame.count - offset
            let written = frame[offset...].withUnsafeBytes {
                Darwin.write(descriptor, $0.baseAddress, remaining)
            }
            if written > 0 {
                offset += written
                continue
            }
            if written < 0, errno == EINTR { continue }
            if written < 0, errno == EAGAIN || errno == EWOULDBLOCK {
                guard wait(descriptor, for: Int16(POLLOUT), milliseconds: milliseconds) else {
                    throw AdbConversationFailure.deadlineExceeded
                }
                continue
            }
            throw AdbConversationFailure.systemCall(errno)
        }
    }

    /// `OKAY`, or `FAIL` with the server's own explanation behind it.
    func expectOkay(on descriptor: Int32, before limit: Deadline) throws {
        let status = try read(count: 4, on: descriptor, before: limit)
        switch status {
        case "OKAY":
            return
        case "FAIL":
            throw AdbConversationFailure.rejected(try readBlock(on: descriptor, before: limit))
        default:
            throw AdbConversationFailure.malformed
        }
    }

    func readBlock(on descriptor: Int32, before limit: Deadline) throws -> String {
        let head = try read(count: 4, on: descriptor, before: limit)
        guard let length = Int(head, radix: 16) else {
            throw AdbConversationFailure.malformed
        }
        guard length > 0 else { return "" }
        return try read(count: length, on: descriptor, before: limit)
    }

    func read(count: Int, on descriptor: Int32, before limit: Deadline) throws -> String {
        var bytes = [UInt8]()
        while bytes.count < count {
            guard let milliseconds = limit.remaining else {
                throw AdbConversationFailure.deadlineExceeded
            }
            guard wait(descriptor, for: Int16(POLLIN), milliseconds: milliseconds) else {
                throw AdbConversationFailure.deadlineExceeded
            }
            var buffer = [UInt8](repeating: 0, count: count - bytes.count)
            let taken = buffer.withUnsafeMutableBytes {
                Darwin.read(descriptor, $0.baseAddress, count - bytes.count)
            }
            if taken > 0 {
                bytes.append(contentsOf: buffer.prefix(taken))
                continue
            }
            if taken == 0 { throw AdbConversationFailure.malformed }
            if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK { continue }
            throw AdbConversationFailure.systemCall(errno)
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// The device's answer, which it ends by closing rather than by counting.
    func readUntilClose(on descriptor: Int32, before limit: Deadline) throws -> String {
        var bytes = [UInt8]()
        while true {
            guard let milliseconds = limit.remaining else {
                throw AdbConversationFailure.deadlineExceeded
            }
            guard wait(descriptor, for: Int16(POLLIN), milliseconds: milliseconds) else {
                throw AdbConversationFailure.deadlineExceeded
            }
            var buffer = [UInt8](repeating: 0, count: 4_096)
            let taken = buffer.withUnsafeMutableBytes {
                Darwin.read(descriptor, $0.baseAddress, 4_096)
            }
            if taken > 0 {
                bytes.append(contentsOf: buffer.prefix(taken))
                continue
            }
            if taken == 0 { return String(decoding: bytes, as: UTF8.self) }
            if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK { continue }
            throw AdbConversationFailure.systemCall(errno)
        }
    }
}
