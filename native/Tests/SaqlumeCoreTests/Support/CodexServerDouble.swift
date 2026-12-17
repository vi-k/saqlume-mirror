#if canImport(CryptoKit)
import CryptoKit
#endif
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
@testable import SaqlumeCore

/// A listener on a Unix socket that answers what codex's shared server
/// answers about threads and their turns, in its words of 0.177.4 (measured
/// 2026-12-15): a WebSocket with JSON-RPC in it.
///
/// A double rather than a seam under the socket code, as `UsbmuxDouble` is:
/// what is worth a case is what the server says and declines to say.
final class CodexServerDouble: @unchecked Sendable {
    struct Thread {
        var parent: String?
        /// The turn going; nil for an idle thread.
        var turn: String?
        /// The server answers a reading of it with these words of refusal.
        var refusal: String?
        /// The type its status is told by instead of the one it has.
        var status: String?
        /// Whether a reading names its parent at all, null for none.
        var namesParent = true
    }

    enum Manner {
        case usual
        /// Accepts and says nothing, not even the handshake.
        case silent
        /// Answers the handshake and hangs up on the first question of this
        /// method.
        case hangsUp(on: String)
        /// Answers this method with a result nobody knows.
        case changed(String)
        /// Says each answer in two fragments, after a notification, a request
        /// of its own and a ping.
        case talkative
    }

    let path: String
    private let manner: Manner
    private let lock = NSLock()
    private var threads: [String: Thread]
    private var asked: [(method: String, thread: String?)] = []
    private var heardPong = false
    private var stopped = false
    private let listener: Int32
    /// Told of each interrupt before it is answered, the threads to change
    /// as it sees fit: a subagent born meanwhile, a turn that will not stop.
    private let onInterrupt: (@Sendable (String, inout [String: Thread]) -> Void)?

    var methods: [String] { lock.withLock { asked.map(\.method) } }
    var interrupted: [String] {
        lock.withLock { asked.filter { $0.method == "turn/interrupt" }.compactMap(\.thread) }
    }
    var going: Set<String> { lock.withLock { Set(threads.filter { $0.value.turn != nil }.keys) } }
    var pong: Bool { lock.withLock { heardPong } }

    init(
        _ threads: [String: Thread], manner: Manner = .usual,
        onInterrupt: (@Sendable (String, inout [String: Thread]) -> Void)? = nil
    ) throws {
        self.threads = threads
        self.manner = manner
        self.onInterrupt = onInterrupt
        path = NSTemporaryDirectory().appending("c-\(UInt32.random(in: 0...UInt32.max)).sock")
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        guard at(path, listener, Libc.bind) == 0, listen(listener, 8) == 0 else { throw POSIXError(.EADDRINUSE) }
        Foundation.Thread.detachNewThread { [self] in
            while true {
                let connection = accept(listener, nil, nil)
                guard connection >= 0, !lock.withLock({ stopped }) else {
                    close(connection)
                    close(listener)
                    return
                }
                keepTestSocketFromSigPipe(connection)
                serve(connection)
                close(connection)
            }
        }
    }

    /// The listening thread closes its socket itself, once it is out of
    /// `accept`: closed here, its number went to the next double's, whose
    /// client this one's thread then answered.
    func stop() {
        lock.withLock { stopped = true }
        // `shutdown` does not wake an `accept` on a Unix socket; a client does.
        let client = socket(AF_UNIX, SOCK_STREAM, 0)
        _ = at(path, client, Libc.connect)
        close(client)
        unlink(path)
    }

    // MARK: - A connection

    private func serve(_ connection: Int32) {
        if case .silent = manner {
            var byte: UInt8 = 0
            while read(connection, &byte, 1) > 0 {}
            return
        }
        var head = Data()
        while head.range(of: Data("\r\n\r\n".utf8)) == nil {
            guard let byte = take(connection, 1) else { return }
            head.append(contentsOf: byte)
        }
        let key = String(decoding: head, as: UTF8.self).components(separatedBy: "\r\n")
            .first { $0.hasPrefix("Sec-WebSocket-Key: ") }?.dropFirst(19) ?? ""
        let accept = Data(Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8)))
            .base64EncodedString()
        put(connection, Data((
            "HTTP/1.1 101 Switching Protocols\r\nconnection: Upgrade\r\nupgrade: websocket\r\n"
                + "sec-websocket-accept: \(accept)\r\n\r\n").utf8))
        while let (opcode, body) = frame(connection) {
            if opcode == 10 { lock.withLock { heardPong = true } }
            guard opcode == 1, let message = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
                let method = message["method"] as? String
            else { continue }
            guard let id = message["id"] else { continue }
            if case .hangsUp(on: method) = manner { return }
            var answer = self.answer(method, message["params"] as? [String: Any] ?? [:])
            answer["id"] = id
            say(answer, to: connection)
        }
    }

    private func answer(_ method: String, _ params: [String: Any]) -> [String: Any] {
        func refused(_ words: String) -> [String: Any] { ["error": ["code": -32600, "message": words]] }
        let id = params["threadId"] as? String
        return lock.withLock {
            asked.append((method, id))
            if case .changed(method) = manner { return ["result": ["of": "tomorrow"]] }
            switch method {
            case "initialize": return ["result": ["userAgent": "double"]]
            case "thread/loaded/list":
                // A page a thread, so that a cursor has to be followed.
                let all = threads.keys.sorted()
                let at = (params["cursor"] as? String).flatMap(Int.init) ?? 0
                return ["result": [
                    "data": Array(all.dropFirst(at).prefix(1)),
                    "nextCursor": at + 1 < all.count ? "\(at + 1)" as Any : NSNull(),
                ]]
            case "thread/read":
                guard let id, let thread = threads[id] else { return refused("thread not loaded: \(id ?? "")") }
                if let words = thread.refusal { return refused(words) }
                var told: [String: Any] = [
                    "id": id, "status": ["type": thread.status ?? (thread.turn == nil ? "idle" : "active")],
                ]
                if thread.namesParent { told["parentThreadId"] = thread.parent as Any? ?? NSNull() }
                return ["result": ["thread": told]]
            case "thread/turns/list":
                guard let id, let thread = threads[id] else { return refused("thread not loaded") }
                return ["result": ["data": [
                    ["id": thread.turn ?? "done", "status": thread.turn == nil ? "completed" : "inProgress"],
                ], "nextCursor": NSNull()]]
            case "turn/interrupt":
                guard let id, let turn = threads[id]?.turn, turn == params["turnId"] as? String else {
                    return refused("no active turn to interrupt")
                }
                threads[id]?.turn = nil
                onInterrupt?(id, &threads)
                return ["result": [:] as [String: Any]]
            default: return refused("unknown method \(method)")
            }
        }
    }

    private func say(_ message: [String: Any], to connection: Int32) {
        guard let body = try? JSONSerialization.data(withJSONObject: message) else { return }
        guard case .talkative = manner else { return put(connection, framed(0x81, body)) }
        let note = Data(#"{"method":"thread/status/changed","params":{"threadId":"x"}}"#.utf8)
        // A request of the server's own, under the id of the answer waited for.
        let request = Data("{\"method\":\"item/tool/call\",\"id\":\(message["id"]!),\"params\":{}}".utf8)
        put(connection, framed(0x81, note) + framed(0x81, request) + framed(0x01, body.prefix(3)))
        put(connection, framed(0x89, Data("hi".utf8)))
        put(connection, framed(0x80, body.dropFirst(3)))
    }

    private func framed(_ first: UInt8, _ body: Data) -> Data {
        var frame = Data([first])
        if body.count < 126 {
            frame.append(UInt8(body.count))
        } else {
            frame.append(126)
            withUnsafeBytes(of: UInt16(body.count).bigEndian) { frame.append(contentsOf: $0) }
        }
        return frame + body
    }

    /// A client's frame, unmasked; nil when it went, or sent one unmasked.
    private func frame(_ connection: Int32) -> (UInt8, Data)? {
        guard let head = take(connection, 2), head[1] & 0x80 != 0 else { return nil }
        var length = Int(head[1] & 0x7F)
        if length == 126 {
            guard let long = take(connection, 2) else { return nil }
            length = Int(long[0]) << 8 | Int(long[1])
        }
        guard let mask = take(connection, 4), let body = take(connection, length) else { return nil }
        return (head[0] & 0x0F, Data(body.enumerated().map { $1 ^ mask[$0 % 4] }))
    }

    private func take(_ connection: Int32, _ count: Int) -> [UInt8]? {
        var taken: [UInt8] = []
        while taken.count < count {
            var chunk = [UInt8](repeating: 0, count: count - taken.count)
            let got = read(connection, &chunk, chunk.count)
            guard got > 0 else { return nil }
            taken += chunk[0..<got]
        }
        return taken
    }

    private func put(_ connection: Int32, _ data: Data) {
        _ = data.withUnsafeBytes { write(connection, $0.baseAddress, $0.count) }
    }
}

/// [call], `bind` or `connect`, of [descriptor] with the Unix address [path].
private func at(
    _ path: String, _ descriptor: Int32, _ call: (Int32, UnsafePointer<sockaddr>?, socklen_t) -> Int32
) -> Int32 {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    let bytes = Array(path.utf8)
    precondition(bytes.count < MemoryLayout.size(ofValue: address.sun_path))
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
    return withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            call(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
}
