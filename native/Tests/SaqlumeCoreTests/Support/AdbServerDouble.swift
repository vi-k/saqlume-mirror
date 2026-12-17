#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import SaqlumeCore

/// A real listener on the loopback that speaks the adb server's host protocol.
///
/// A double rather than a seam underneath the socket code: the conversation
/// only ever talks to `127.0.0.1`, so the failures worth a case are the
/// server's answers and its silences, not our own system calls. Scripted one
/// answer per connection, because the protocol is one service per connection —
/// measured 2026-09-21, and the reason this class counts connections at all.
final class AdbServerDouble: @unchecked Sendable {
    enum Answer {
        /// `OKAY`, four hex digits of length, the text.
        case host(String)
        /// `FAIL`, four hex digits of length, the text.
        case fail(String)
        /// A bare `OKAY` for the transport — no length follows it — then `OKAY`
        /// and a stream the device ends by closing.
        case transportThenStream(String)
        /// A bare `OKAY` for the transport, then `FAIL` and a reason — which is
        /// how the live server answered `tcpip:5555` on 2026-09-21: the service
        /// restarts adbd, the transport dies with it, and the server reports the
        /// death as the service's own failure.
        case transportThenFail(String)
        /// Accepted and never answered, so a case can meet a deadline.
        case silence
        /// `OKAY` at once and then nothing — how the live server answered
        /// `host:connect` to an address nobody holds on 2026-09-24: it takes the
        /// request, waits on the address, and gives up only when the kernel does,
        /// seventy-five seconds later.
        case okayThenSilence
    }

    let port: UInt16

    private let lock = NSLock()
    private var received: [[String]] = []
    private let answers: [Answer]
    private let listener: Int32
    private var stopped = false
    private let finished = DispatchSemaphore(value: 0)

    /// Every request of every connection, in the order the connections arrived.
    var requests: [[String]] {
        lock.withLock { received }
    }

    /// The socket is set up through a local descriptor, not through `listener`:
    /// a closure that reads a stored property captures `self`, and `self`
    /// cannot be captured before `port` has a value.
    init(answers: [Answer]) throws {
        self.answers = answers
        let descriptor = Libc.socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw AdbServerDoubleError.systemCall("socket") }

        var reuse: Int32 = 1
        setsockopt(
            descriptor, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size)
        )

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Libc.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, Libc.listen(descriptor, 8) == 0 else {
            Libc.close(descriptor)
            throw AdbServerDoubleError.systemCall("bind")
        }

        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &actual) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(descriptor, $0, &length)
            }
        }
        guard named == 0 else {
            Libc.close(descriptor)
            throw AdbServerDoubleError.systemCall("getsockname")
        }
        listener = descriptor
        port = UInt16(bigEndian: actual.sin_port)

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
    }

    private func serve() {
        var index = 0
        while true {
            let connection = Libc.accept(listener, nil, nil)
            guard connection >= 0 else { break }
            let answer = index < answers.count ? answers[index] : .silence
            index += 1
            answer.serve(on: connection, recording: { [weak self] services in
                self?.lock.withLock { self?.received.append(services) }
            }, isStopped: { [weak self] in
                self?.lock.withLock { self?.stopped } ?? true
            })
            Libc.close(connection)
        }
        finished.signal()
    }
}

enum AdbServerDoubleError: Error, Equatable {
    case systemCall(String)
}

private extension AdbServerDouble.Answer {
    func serve(
        on connection: Int32,
        recording: ([String]) -> Void,
        isStopped: () -> Bool
    ) {
        switch self {
        case let .host(text):
            guard let service = readService(connection) else { return }
            recording([service])
            writeAll(connection, "OKAY" + lengthPrefixed(text))
        case let .fail(text):
            guard let service = readService(connection) else { return }
            recording([service])
            writeAll(connection, "FAIL" + lengthPrefixed(text))
        case let .transportThenStream(text):
            guard let transport = readService(connection) else { return }
            writeAll(connection, "OKAY")
            guard let service = readService(connection) else {
                recording([transport])
                return
            }
            recording([transport, service])
            writeAll(connection, "OKAY" + text)
        case let .transportThenFail(text):
            guard let transport = readService(connection) else { return }
            writeAll(connection, "OKAY")
            guard let service = readService(connection) else {
                recording([transport])
                return
            }
            recording([transport, service])
            writeAll(connection, "FAIL" + lengthPrefixed(text))
        case .silence:
            if let service = readService(connection) { recording([service]) }
            while !isStopped() { usleep(20_000) }
        case .okayThenSilence:
            guard let service = readService(connection) else { return }
            recording([service])
            writeAll(connection, "OKAY")
            while !isStopped() { usleep(20_000) }
        }
    }

    private func lengthPrefixed(_ text: String) -> String {
        String(format: "%04x", text.utf8.count) + text
    }

    private func readService(_ connection: Int32) -> String? {
        guard let head = read(connection, count: 4),
              let length = Int(head, radix: 16),
              let body = read(connection, count: length) else { return nil }
        return body
    }

    private func read(_ connection: Int32, count: Int) -> String? {
        guard count > 0 else { return "" }
        var bytes = [UInt8](repeating: 0, count: count)
        var filled = 0
        while filled < count {
            let taken = bytes[filled...].withUnsafeMutableBytes {
                Libc.read(connection, $0.baseAddress, count - filled)
            }
            if taken <= 0 { return nil }
            filled += taken
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private func writeAll(_ connection: Int32, _ text: String) {
        var data = Array(text.utf8)
        let total = data.count
        var offset = 0
        while offset < total {
            let remaining = total - offset
            let written = data[offset...].withUnsafeMutableBytes {
                Libc.write(connection, $0.baseAddress, remaining)
            }
            if written <= 0 { return }
            offset += written
        }
    }
}
