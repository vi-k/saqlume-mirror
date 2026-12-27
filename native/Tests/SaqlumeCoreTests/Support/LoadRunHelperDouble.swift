#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
@testable import SaqlumeCore

/// A helper for `saqlume-run` on a real Unix socket: every request is
/// recorded and answered by the case's `reply`, and the case writes the
/// desk's events into a connection, or closes it, when it likes.
///
/// A descriptor is closed only by the thread that polls it, everyone else
/// shuts it down. Closed by another, its number went to the next socket
/// while the thread still waited: Linux looks the number up again as `poll`
/// ends, and a double that was gone accepted the next one's connection.
final class LoadRunHelperDouble: @unchecked Sendable {
    struct Request: Sendable {
        let connection: Int
        let id: String
        let type: String
        let payload: [String: JSONValue]
    }

    enum Reply: Sendable {
        case payload([String: JSONValue])
        case error(String)
        /// No answer at all.
        case silence
        /// The connection is closed instead of answered.
        case close
    }

    let socketPath: String
    private let lock = NSLock()
    private var listener: Int32 = -1
    private var stopping = false
    private var hung = false
    private var connections: [Int: Int32] = [:]
    private var ended: Set<Int> = []
    private var recorded: [Request] = []
    private var nextConnection = 0
    /// Whether the last pause told was silent: what a run that comes back
    /// parked is told again (`standingTake`).
    private var silentPause = false
    private var replying: @Sendable (Request) -> Reply = { _ in .silence }

    init(socketPath: String) throws {
        self.socketPath = socketPath
        ignoreSIGPIPEInThisProcess()
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw POSIXError(.EIO) }
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        unlink(socketPath)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: socketPath.utf8)
            buffer[socketPath.utf8.count] = 0
        }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, listen(descriptor, 16) == 0 else {
            Libc.close(descriptor)
            throw POSIXError(.EADDRINUSE)
        }
        listener = descriptor
        Thread.detachNewThread { [self] in accepting() }
    }

    deinit {
        shutdown()
    }

    /// How every request from now on is answered.
    func reply(_ answer: @escaping @Sendable (Request) -> Reply) {
        lock.withLock { replying = answer }
    }

    /// From now on nothing is answered, a run back on its lock let go
    /// neither: a helper that hung with its socket open.
    func hang() {
        lock.withLock { hung = true }
    }

    var requests: [Request] { lock.withLock { recorded } }

    func requests(_ type: String) -> [Request] { requests.filter { $0.type == type } }

    /// Whether the client has closed connection `number`, or the double did.
    func isClosed(_ number: Int) -> Bool { lock.withLock { ended.contains(number) } }

    /// Writes an event of the desk into connection `number`. A connection
    /// the run has left since is the run's still: the event goes to the
    /// connection of its last take, as the real desk tells a run wherever it
    /// stands now (task 418: a reconnect under load lost the grant).
    func send(event payload: [String: JSONValue], to number: Int) {
        let object: JSONValue = .object([
            "protocol_version": .number(1), "request_id": .null, "type": .string("load_place"),
            "payload": .object(payload),
        ])
        let target: Int = lock.withLock {
            if payload["outcome"] == .string("pause") { silentPause = payload["silent"] == .bool(true) }
            guard connections[number] == nil,
                  let last = recorded.last(where: { $0.type == "take_load_place" })?.connection,
                  connections[last] != nil else { return number }
            return last
        }
        write(object, to: target)
    }

    func close(connection number: Int) {
        lock.withLock {
            ended.insert(number)
            if let descriptor = connections.removeValue(forKey: number) { Libc.shutdown(descriptor, SHUT_RDWR) }
        }
    }

    func shutdown() {
        // Once: shut down again as it goes, it would take away the socket of
        // a double made at the same path since.
        let first: Bool = lock.withLock {
            defer { stopping = true }
            for descriptor in connections.values { Libc.shutdown(descriptor, SHUT_RDWR) }
            connections = [:]
            return !stopping
        }
        if first, listener >= 0 { unlink(socketPath) }
    }

    /// Waits up to `timeout` seconds for `condition`.
    @discardableResult
    func wait(_ timeout: Double = 20, for condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            usleep(10_000)
        }
        return condition()
    }

    // MARK: - The socket

    private func accepting() {
        let listening = listener
        defer { Libc.close(listening) }
        while !lock.withLock({ stopping }) {
            var poller = pollfd(fd: listening, events: Int16(POLLIN), revents: 0)
            guard poll(&poller, 1, 50) > 0 else { continue }
            let accepted = accept(listening, nil, nil)
            guard accepted >= 0 else { continue }
            keepTestSocketFromSigPipe(accepted)
            let number: Int? = lock.withLock {
                guard !stopping else { return nil }
                let number = nextConnection
                nextConnection += 1
                connections[number] = accepted
                return number
            }
            guard let number else {
                Libc.close(accepted)
                return
            }
            Thread.detachNewThread { [self] in reading(number, accepted) }
        }
    }

    private func reading(_ number: Int, _ descriptor: Int32) {
        // Off the list first: a write finds its descriptor there.
        defer {
            lock.withLock { if connections[number] == descriptor { connections[number] = nil } }
            Libc.close(descriptor)
        }
        var pending = Data()
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while true {
            let open: Bool = lock.withLock { !stopping && connections[number] == descriptor }
            guard open else { return }
            var poller = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            guard poll(&poller, 1, 50) > 0 else { continue }
            let count = read(descriptor, &chunk, chunk.count)
            guard count > 0 else {
                lock.withLock {
                    ended.insert(number)
                    if connections[number] == descriptor { connections[number] = nil }
                }
                return
            }
            pending.append(contentsOf: chunk[0..<count])
            while let end = pending.firstIndex(of: UInt8(ascii: "\n")) {
                let frame = Data(pending[pending.startIndex..<end])
                pending = Data(pending[pending.index(after: end)...])
                guard let request = try? ProtocolCodec.decodeRequestAllowingUnsupportedVersion(frame) else { continue }
                let recordedRequest = Request(
                    connection: number, id: request.requestID, type: request.type, payload: request.payload)
                let answer: (@Sendable (Request) -> Reply)? = lock.withLock {
                    recorded.append(recordedRequest)
                    return hung ? nil : replying
                }
                guard let answer else { continue }
                switch standingTake(recordedRequest) ?? answer(recordedRequest) {
                case let .payload(payload):
                    write(.object([
                        "protocol_version": .number(1), "request_id": .string(request.requestID),
                        "type": .string(request.type), "payload": .object(payload),
                    ]), to: number)
                case let .error(code):
                    write(.object([
                        "protocol_version": .number(1), "request_id": .string(request.requestID),
                        "type": .string(request.type),
                        "error": .object(["code": .string(code), "message": .string("refused by the double")]),
                    ]), to: number)
                case .silence:
                    break
                case .close:
                    close(connection: number)
                    return
                }
            }
        }
    }

    /// A run that stands and came back (`parked`) is told to stand on, its
    /// token and reason kept and as silent as the last pause told, as the
    /// real desk tells it (`LoadDesk.take`), whatever the case answers a take
    /// with: a reply that granted it a place would lock a file the run let
    /// go, and one that broke the silence would let it wake its command
    /// (task 418).
    private func standingTake(_ request: Request) -> Reply? {
        guard request.type == "take_load_place", case let .object(parked)? = request.payload["parked"],
              let token = parked["token"], let by = parked["by"] else { return nil }
        let silent = lock.withLock { silentPause }
        return .payload(["outcome": .string("pause"), "token": token, "by": by, "silent": .bool(silent)])
    }

    private func write(_ object: JSONValue, to number: Int) {
        guard var data = try? JSONEncoder().encode(object) else { return }
        data.append(UInt8(ascii: "\n"))
        lock.withLock {
            guard let descriptor = connections[number] else { return }
            data.withUnsafeBytes { bytes in
                var offset = 0
                while offset < bytes.count {
                    let written = Libc.write(descriptor, bytes.baseAddress! + offset, bytes.count - offset)
                    guard written > 0 else { return }
                    offset += written
                }
            }
        }
    }
}
