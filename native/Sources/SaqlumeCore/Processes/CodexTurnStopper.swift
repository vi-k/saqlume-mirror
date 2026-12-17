#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What became of the turns of a codex thread asked to stop.
enum CodexTurnStop: Equatable, Sendable {
    /// Nothing of the thread's family runs a turn now: stopped, or none was
    /// going.
    case stopped
    /// The shared server has no such thread: its turn, if any, is of a codex
    /// that runs its own server in its terminal.
    case absent
    /// The turn may go on, and why.
    case failed(String)
}

/// Stops the turn of a codex thread; a case's stand-in, or
/// [CodexTurnStopper].
protocol CodexTurnStopping: Sendable {
    func stopTurns(ofThread thread: String) async -> CodexTurnStop
}

/// Interrupts a codex thread's turn, and its subagents' turns, as Esc in its
/// terminal would, through the control socket of codex's shared server (task
/// 321, `docs/records/2026-12-15-codex-turn-stop-design.md`).
///
/// A thread lives on that server whether a terminal shows it or not, so a
/// terminal closed stops nothing, and neither does a window of ours that is
/// not there. Measured 2026-12-15 against codex 0.177.4: a second client, not
/// subscribed to the thread, interrupts its turn in 35 ms, and a subagent
/// goes on when its parent is interrupted.
///
/// codex calls the protocol experimental. One that changed is an answer this
/// cannot read, and so a `failed`, never a `stopped`.
struct CodexTurnStopper: CodexTurnStopping {
    /// How many times the family is read again for a turn begun meanwhile.
    static let passes = 5

    private let socketURL: URL
    private let patience: TimeInterval

    init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser, patience: TimeInterval = 5
    ) {
        self.init(
            socketURL: home.appendingPathComponent(".codex/app-server-control/app-server-control.sock"),
            patience: patience)
    }

    init(socketURL: URL, patience: TimeInterval) {
        self.socketURL = socketURL
        self.patience = patience
    }

    func stopTurns(ofThread thread: String) async -> CodexTurnStop {
        await withCheckedContinuation { continuation in
            // Blocking calls, on a thread of their own for the few
            // milliseconds they take.
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: stopTurnsBlocking(ofThread: thread.lowercased()))
            }
        }
    }

    private func stopTurnsBlocking(ofThread root: String) -> CodexTurnStop {
        do {
            let server = try CodexServerConversation(path: socketURL.path, patience: patience)
            for pass in 0..<Self.passes {
                if pass > 0 { usleep(100_000) }
                let (family, unread) = try family(of: root, on: server)
                let going = family.filter(\.active)
                if going.isEmpty {
                    // A thread it could not read may be one that goes on.
                    if let unread { throw unread }
                    return family.isEmpty ? .absent : .stopped
                }
                for thread in going { try interrupt(thread.id, on: server) }
            }
            return .failed("a turn goes on after \(Self.passes) interrupts")
        } catch let failure as CodexServerFailure {
            return .failed(failure.words)
        } catch {
            return .failed("\(error)")
        }
    }

    private struct LoadedThread {
        let id: String
        let parent: String?
        let active: Bool
    }

    /// The thread [root] and its subagents, theirs too, as the server has
    /// them now, parents before children; empty when it has none of them.
    /// With them, why a loaded thread could not be read, if one could not:
    /// the rest are to be stopped all the same.
    private func family(
        of root: String, on server: CodexServerConversation
    ) throws -> ([LoadedThread], unread: CodexServerFailure?) {
        var loaded: [LoadedThread] = []
        var unread: CodexServerFailure?
        var cursor: JSONValue = .null
        repeat {
            let page = try server.ask("thread/loaded/list", ["cursor": cursor])
            guard case let .array(ids)? = page["data"] else { throw CodexServerFailure.unread("thread/loaded/list") }
            for case let .string(id) in ids {
                do {
                    if let thread = try read(id, on: server) { loaded.append(thread) }
                } catch let failure as CodexServerFailure where failure.ofOneAnswer {
                    unread = failure
                }
            }
            cursor = page["nextCursor"] ?? .null
        } while cursor != .null
        var family = loaded.filter { $0.id.lowercased() == root }
        var known: Set<String> = [root]
        while true {
            let children = loaded.filter { thread in
                thread.parent.map { known.contains($0.lowercased()) } == true && !known.contains(thread.id.lowercased())
            }
            if children.isEmpty { return (family, unread) }
            family += children
            known.formUnion(children.map { $0.id.lowercased() })
        }
    }

    /// The thread [id], or nil when the server let it go meanwhile.
    private func read(_ id: String, on server: CodexServerConversation) throws -> LoadedThread? {
        let answer: [String: JSONValue]
        do {
            answer = try server.ask("thread/read", ["threadId": .string(id)])
        } catch let CodexServerFailure.refused(_, message) where message.hasPrefix("thread not loaded") {
            return nil
        }
        guard case let .object(thread)? = answer["thread"], case let .object(status)? = thread["status"],
            case let .string(type)? = status["type"]
        else { throw CodexServerFailure.unread("thread/read") }
        let parent: String?
        switch thread["parentThreadId"] {
        case let .string(named)?: parent = named
        case .null?: parent = nil
        default: throw CodexServerFailure.unread("thread/read")
        }
        switch type {
        case "active": return LoadedThread(id: id, parent: parent, active: true)
        case "idle", "notLoaded", "systemError": return LoadedThread(id: id, parent: parent, active: false)
        default: throw CodexServerFailure.unread("thread/read")
        }
    }

    /// Interrupts the turn going in thread [id]. One that ended meanwhile is
    /// a refusal of the server's, and the next pass sees what is left.
    private func interrupt(_ id: String, on server: CodexServerConversation) throws {
        let page = try server.ask(
            "thread/turns/list",
            ["threadId": .string(id), "limit": .number(1), "itemsView": .string("notLoaded")])
        guard case let .array(turns)? = page["data"] else { throw CodexServerFailure.unread("thread/turns/list") }
        guard case let .object(turn)? = turns.first, case let .string(turnID)? = turn["id"],
            turn["status"] == .string("inProgress")
        else { return }
        do {
            _ = try server.ask("turn/interrupt", ["threadId": .string(id), "turnId": .string(turnID)])
        } catch CodexServerFailure.refused {
            return
        }
    }
}

/// Why a conversation with codex's server ended without an answer.
enum CodexServerFailure: Error, Equatable {
    case noServer
    case overdue
    case closed
    /// The server answered [method] with an error of its own.
    case refused(method: String, message: String)
    /// An answer to [0] this does not know.
    case unread(String)
    case system(Int32)

    /// The failure is of one answer, and the conversation goes on.
    var ofOneAnswer: Bool {
        switch self {
        case .refused, .unread: true
        case .noServer, .overdue, .closed, .system: false
        }
    }

    var words: String {
        switch self {
        case .noServer: "codex's shared server is not there"
        case .overdue: "codex's server did not answer in time"
        case .closed: "codex's server closed the connection"
        case let .refused(method, message): "\(method): \(message)"
        case let .unread(what): "an answer to \(what) it cannot read"
        case let .system(code): String(cString: strerror(code))
        }
    }
}

/// One connection to codex's shared server: JSON-RPC in text frames of a
/// WebSocket on a Unix socket. Blocking, with one deadline for all of it.
///
/// Written by hand, as the conversations with `usbmuxd` and `adb` are:
/// `URLSessionWebSocketTask` takes no Unix socket, and what is needed of the
/// protocol is the handshake and unextended frames.
private final class CodexServerConversation {
    private static let longestAnswer = 32 << 20

    private let descriptor: Int32
    private let deadline: DispatchTime
    private var unread = Data()
    private var lastID = 0

    init(path: String, patience: TimeInterval) throws {
        deadline = .now() + patience
        descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw CodexServerFailure.system(errno) }
        // A failure from here on is thrown by a whole object, whose deinit
        // closes the socket.
        try connect(to: path)
        try shakeHands()
        _ = try ask("initialize", [
            "clientInfo": .object(["name": .string("saqlume"), "title": .string("Saqlume"), "version": .string("1")]),
            "capabilities": .object(["experimentalApi": .bool(false), "requestAttestation": .bool(false)]),
        ])
        try send(.object(["method": .string("initialized")]))
    }

    deinit { if descriptor >= 0 { close(descriptor) } }

    /// The server's answer to [method]. What it says of its own meanwhile —
    /// notifications, its requests of its clients — is passed over.
    func ask(_ method: String, _ params: [String: JSONValue]) throws -> [String: JSONValue] {
        lastID += 1
        let id = JSONValue.number(Double(lastID))
        try send(.object(["id": id, "method": .string(method), "params": .object(params)]))
        while true {
            guard case let .object(message) = try receive(), message["id"] == id, message["method"] == nil
            else { continue }
            if case let .object(error)? = message["error"] {
                var words = "refused"
                if case let .string(said)? = error["message"] { words = said }
                throw CodexServerFailure.refused(method: method, message: words)
            }
            guard case let .object(result)? = message["result"] else { throw CodexServerFailure.unread(method) }
            return result
        }
    }

    // MARK: - WebSocket

    private func shakeHands() throws {
        let key = Data((0..<16).map { _ in UInt8.random(in: 0...255) }).base64EncodedString()
        try write(Data("""
            GET / HTTP/1.1\r
            Host: localhost\r
            Upgrade: websocket\r
            Connection: Upgrade\r
            Sec-WebSocket-Key: \(key)\r
            Sec-WebSocket-Version: 13\r
            \r\n
            """.utf8))
        let end = Data("\r\n\r\n".utf8)
        while unread.range(of: end) == nil {
            guard unread.count < 16_384 else { throw CodexServerFailure.unread("the handshake") }
            try readMore()
        }
        let head = unread.range(of: end)!
        guard String(decoding: unread[..<head.lowerBound], as: UTF8.self).hasPrefix("HTTP/1.1 101") else {
            throw CodexServerFailure.unread("the handshake")
        }
        unread = Data(unread[head.upperBound...])
    }

    private func send(_ message: JSONValue) throws {
        try writeFrame(opcode: 1, try JSONEncoder().encode(message))
    }

    /// One whole frame; a client's frames are masked.
    private func writeFrame(opcode: UInt8, _ body: Data) throws {
        var frame = Data([0x80 | opcode])
        switch body.count {
        case ..<126: frame.append(0x80 | UInt8(body.count))
        case ..<65536:
            frame.append(0x80 | 126)
            withUnsafeBytes(of: UInt16(body.count).bigEndian) { frame.append(contentsOf: $0) }
        default:
            frame.append(0x80 | 127)
            withUnsafeBytes(of: UInt64(body.count).bigEndian) { frame.append(contentsOf: $0) }
        }
        let mask = (0..<4).map { _ in UInt8.random(in: 0...255) }
        frame.append(contentsOf: mask)
        frame.append(contentsOf: body.enumerated().map { $1 ^ mask[$0 % 4] })
        try write(frame)
    }

    /// The next message, its fragments put together; a ping is answered.
    private func receive() throws -> JSONValue {
        var message = Data()
        while true {
            let head = try take(2)
            let last = head[0] & 0x80 != 0
            var length = Int(head[1] & 0x7F)
            if length == 126 {
                length = try take(2).reduce(0) { $0 << 8 | Int($1) }
            } else if length == 127 {
                let long = try take(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
                length = Int(clamping: long)
            }
            guard head[1] & 0x80 == 0, length + message.count <= Self.longestAnswer else {
                throw CodexServerFailure.unread("a frame")
            }
            let body = Data(try take(length))
            switch head[0] & 0x0F {
            case 0, 1: message.append(body)
            case 8: throw CodexServerFailure.closed
            case 9:
                try writeFrame(opcode: 10, body)
                continue
            case 10: continue
            default: throw CodexServerFailure.unread("a frame")
            }
            guard last else { continue }
            guard let read = try? JSONDecoder().decode(JSONValue.self, from: message) else {
                throw CodexServerFailure.unread("a message")
            }
            return read
        }
    }

    // MARK: - The socket

    private func connect(to path: String) throws {
        let flags = fcntl(descriptor, F_GETFL)
        guard flags >= 0, fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) == 0,
            Libc.keepFromSigPipe(descriptor) == 0
        else { throw CodexServerFailure.system(errno) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let room = MemoryLayout.size(ofValue: address.sun_path)
        // codex keeps the socket itself under `/private/tmp` and a link to it
        // in its home, so that a long home does not outgrow the address.
        var bytes = Array(path.utf8)
        if bytes.count >= room, let link = try? FileManager.default.destinationOfSymbolicLink(atPath: path) {
            bytes = Array(link.utf8)
        }
        guard bytes.count < room else { throw CodexServerFailure.noServer }
        withUnsafeMutableBytes(of: &address.sun_path) { field in
            field.copyBytes(from: bytes)
            field[bytes.count] = 0
        }
        let started = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Libc.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard started != 0 else { return }
        var reason = errno
        if reason == EINPROGRESS || reason == EWOULDBLOCK {
            try wait(for: Int16(POLLOUT))
            var length = socklen_t(MemoryLayout<Int32>.size)
            guard getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &reason, &length) == 0 else {
                throw CodexServerFailure.system(errno)
            }
            if reason == 0 { return }
        }
        throw reason == ENOENT || reason == ECONNREFUSED
            ? CodexServerFailure.noServer : CodexServerFailure.system(reason)
    }

    /// Returns once the socket has something to say; what it is, the call
    /// after it finds out.
    private func wait(for events: Int16) throws {
        var watched = pollfd(fd: descriptor, events: events, revents: 0)
        while true {
            let now = DispatchTime.now()
            guard now < deadline else { throw CodexServerFailure.overdue }
            let left = (deadline.uptimeNanoseconds - now.uptimeNanoseconds + 999_999) / 1_000_000
            let ready = poll(&watched, 1, Int32(clamping: left))
            if ready > 0 { return }
            if ready < 0, errno != EINTR { throw CodexServerFailure.system(errno) }
        }
    }

    private func write(_ data: Data) throws {
        let bytes = [UInt8](data)
        var offset = 0
        while offset < bytes.count {
            try wait(for: Int16(POLLOUT))
            let written = bytes[offset...].withUnsafeBytes { Libc.socketWrite(descriptor, $0.baseAddress, $0.count) }
            if written > 0 {
                offset += written
            } else if errno == EPIPE {
                throw CodexServerFailure.closed
            } else if errno != EINTR, errno != EAGAIN {
                throw CodexServerFailure.system(errno)
            }
        }
    }

    private func readMore() throws {
        try wait(for: Int16(POLLIN))
        var chunk = [UInt8](repeating: 0, count: 65536)
        let count = read(descriptor, &chunk, chunk.count)
        if count > 0 {
            unread.append(contentsOf: chunk[0..<count])
        } else if count == 0 || errno == ECONNRESET {
            throw CodexServerFailure.closed
        } else if errno != EINTR, errno != EAGAIN {
            throw CodexServerFailure.system(errno)
        }
    }

    private func take(_ count: Int) throws -> [UInt8] {
        while unread.count < count { try readMore() }
        let taken = [UInt8](unread.prefix(count))
        unread = Data(unread.dropFirst(count))
        return taken
    }
}
