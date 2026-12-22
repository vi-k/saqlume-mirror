#if os(Linux)
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import CSaqlumeLinux
import Foundation
@testable import SaqlumeCore

/// The other end: answers the handshake, then hands each message to
/// `answer` and writes back what it returns, with the descriptors a reply
/// carries passed beside it (task 113). `agreesToDescriptors` is its answer
/// to `NEGOTIATE_UNIX_FD`.
final class StubDBus: @unchecked Sendable {
    let client: Int32
    private let server: Int32
    private let lock = NSLock()
    private var seen: [DBusMessage] = []
    private var authLine = ""
    private var negotiated = false
    let agreesToDescriptors: Bool
    let answer: @Sendable (DBusMessage) -> [DBusMessage]

    init(agreesToDescriptors: Bool = true, answer: @escaping @Sendable (DBusMessage) -> [DBusMessage]) {
        self.agreesToDescriptors = agreesToDescriptors
        var pair: [Int32] = [-1, -1]
        _ = socketpair(AF_UNIX, SOCK_STREAM, 0, &pair)
        client = pair[0]
        server = pair[1]
        self.answer = answer
        let thread = Thread { [self] in serve() }
        thread.start()
    }

    var messages: [DBusMessage] { lock.withLock { seen } }
    var authentication: String { lock.withLock { authLine } }
    /// Whether the client asked to pass descriptors.
    var askedForDescriptors: Bool { lock.withLock { negotiated } }

    func write(_ message: DBusMessage, serial: UInt32 = 900) {
        let bytes = (try? message.encoded(serial: serial)) ?? []
        guard !message.descriptors.isEmpty else { return write(bytes) }
        _ = bytes.withUnsafeBytes { raw in
            message.descriptors.withUnsafeBufferPointer { passed in
                saqlume_send_with_descriptors(
                    server, raw.baseAddress, UInt(raw.count), passed.baseAddress, Int32(passed.count))
            }
        }
    }

    func write(_ bytes: [UInt8]) {
        _ = bytes.withUnsafeBytes { send(server, $0.baseAddress, $0.count, Int32(MSG_NOSIGNAL)) }
    }

    func hangUp() { _ = shutdown(server, SHUT_RDWR) }

    private func serve() {
        var buffer: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 4096)
        var begun = false
        var serial: UInt32 = 1000
        while true {
            let count = chunk.withUnsafeMutableBytes { read(server, $0.baseAddress, $0.count) }
            guard count > 0 else { break }
            buffer.append(contentsOf: chunk[0..<count])
            if !begun {
                if authentication.isEmpty, let end = Self.find(Array("\r\n".utf8), in: buffer) {
                    lock.withLock { authLine = String(decoding: buffer[0..<end], as: UTF8.self) }
                    write(Array("OK 0123456789abcdef0123456789abcdef\r\n".utf8))
                }
                let negotiate = Array("NEGOTIATE_UNIX_FD\r\n".utf8)
                if !askedForDescriptors, let at = Self.find(negotiate, in: buffer) {
                    lock.withLock { negotiated = true }
                    buffer.removeFirst(at + negotiate.count)
                    write(Array((agreesToDescriptors ? "AGREE_UNIX_FD\r\n" : "ERROR not here\r\n").utf8))
                }
                let begin = Array("BEGIN\r\n".utf8)
                guard let at = Self.find(begin, in: buffer) else { continue }
                buffer.removeFirst(at + begin.count)
                begun = true
            }
            while let length = try? DBusMessage.length(ofFrameStarting: buffer[...]), buffer.count >= length {
                let frame = Array(buffer[0..<length])
                buffer.removeFirst(length)
                guard let message = try? DBusMessage.decode(frame) else { continue }
                lock.withLock { seen.append(message) }
                for var reply in reply(to: message) {
                    serial += 1
                    if reply.kind != .signal { reply.replySerial = message.serial }
                    write(reply, serial: serial)
                }
            }
        }
        _ = close(server)
    }

    static func find(_ needle: [UInt8], in haystack: [UInt8]) -> Int? {
        guard haystack.count >= needle.count else { return nil }
        return (0...(haystack.count - needle.count)).first { Array(haystack[$0..<$0 + needle.count]) == needle }
    }

    private func reply(to message: DBusMessage) -> [DBusMessage] {
        switch message.member {
        case "Hello": [DBusMessage(kind: .reply, body: [.string(":1.42")])]
        case "AddMatch": [DBusMessage(kind: .reply)]
        default: answer(message)
        }
    }
}
#endif
