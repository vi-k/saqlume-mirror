#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// The MCP server's way to the helper: one route asked, its payload or its
/// refusal back.
///
/// The helper tells who is asking by the process on the other end of the
/// socket, so the line is opened by the MCP server itself — a child of the
/// agent's session — and never by anything that relays for it.
protocol HelperLine: Sendable {
    /// The route's payload as an object. A refusal is thrown as
    /// `HelperRefusal`; a helper that is not there, or not in time, as
    /// `HelperLineError`. `patience` is how long the answer is worth waiting
    /// for; the server stops waiting then whatever the line does.
    func ask(
        _ route: String,
        _ arguments: [String: JSONValue],
        patience: Duration
    ) async throws -> JSONValue
}

/// The helper's `error` of a route: its code and its message, as it sent them.
struct HelperRefusal: Error, Equatable, Sendable {
    let code: String
    let message: String
}

/// Why the helper gave no answer at all, as the agent is told it.
enum HelperLineError: Error, Equatable, Sendable {
    /// Nothing listens at the socket: the helper is not running.
    case noHelper(path: String)
    /// The helper did not answer within the patience.
    case timedOut(Duration)
    /// The socket broke between the question and its answer.
    case unreachable(String)

    var code: String {
        switch self {
        case .noHelper: "no_helper"
        case .timedOut: "timed_out"
        case .unreachable: "helper_unreachable"
        }
    }

    var message: String {
        switch self {
        case let .noHelper(path): "nothing answers at \(path)"
        case let .timedOut(patience): "the helper did not answer in \(patience.components.seconds) s"
        case let .unreachable(reason): reason
        }
    }
}

/// What the server waits by. A double in the cases ends its waits at once,
/// or never, so that no case waits for real seconds.
protocol MCPClock: Sendable {
    func sleep(for duration: Duration) async throws
}

struct ContinuousMCPClock: MCPClock {
    func sleep(for duration: Duration) async throws {
        try await Task.sleep(for: duration)
    }
}

/// The helper's own socket, asked one route per connection the way
/// `scripts/saqlume-ask.py` asks it.
///
/// The connection is blocking and runs on a queue of its own; its timeouts
/// are the patience, so a helper that never answers holds the thread no
/// longer than the server waits for it.
struct UnixSocketHelperLine: HelperLine {
    let socketURL: URL
    /// The program asking, as the ids of its requests begin.
    var client = "saqlume-mcp"

    func ask(
        _ route: String,
        _ arguments: [String: JSONValue],
        patience: Duration
    ) async throws -> JSONValue {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result {
                    try askBlocking(route, arguments, patience: patience)
                })
            }
        }
    }

    /// The same question on the calling thread, for a caller with no
    /// concurrency of its own: the hook bridge's guard. The socket's own
    /// timeouts are the patience, per call; a caller that needs one deadline
    /// for the whole exchange keeps it itself (`UnixSocketDeviceGuardLine`).
    func askBlocking(
        _ route: String,
        _ arguments: [String: JSONValue],
        patience: Duration
    ) throws -> JSONValue {
        try askBlocking(route, arguments, patience: patience, connected: { _ in })
    }

    /// The same, with the connected socket given to [connected] first.
    func askBlocking(
        _ route: String,
        _ arguments: [String: JSONValue],
        patience: Duration,
        connected: (Int32) -> Void
    ) throws -> JSONValue {
        let request = RequestEnvelope(
            requestID: "\(client)-\(getpid())-\(UUID().uuidString)",
            type: route,
            payload: arguments
        )
        var line = try ProtocolCodec.encodeRequest(request)
        line.append(UInt8(ascii: "\n"))
        return try Self.exchange(
            line, id: request.requestID, path: socketURL.path, patience: patience, connected: connected)
    }

    /// `connected` is given the connected socket before anything is sent: the
    /// installer asks the kernel there who listens (`HelperProbe`).
    private static func exchange(
        _ frame: Data,
        id: String,
        path: String,
        patience: Duration,
        connected onConnected: (Int32) -> Void
    ) throws -> JSONValue {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw HelperLineError.unreachable(String(cString: strerror(errno))) }
        defer { close(descriptor) }
        Libc.keepFromSigPipe(descriptor)
        var timeout = timeval(
            tv_sec: Int(max(patience.components.seconds, 1)),
            tv_usec: 0
        )
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < capacity else { throw HelperLineError.noHelper(path: path) }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: path.utf8)
            buffer[path.utf8.count] = 0
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            if errno == ENOENT || errno == ECONNREFUSED { throw HelperLineError.noHelper(path: path) }
            throw HelperLineError.unreachable(String(cString: strerror(errno)))
        }
        onConnected(descriptor)

        var offset = 0
        while offset < frame.count {
            let written = frame.withUnsafeBytes { bytes in
                Libc.socketWrite(descriptor, bytes.baseAddress! + offset, frame.count - offset)
            }
            if written < 0, errno == EINTR { continue }
            guard written > 0 else { throw failure(patience) }
            offset += written
        }

        var pending = Data()
        var chunk = [UInt8](repeating: 0, count: 65536)
        while true {
            while let end = pending.firstIndex(of: UInt8(ascii: "\n")) {
                let line = pending[pending.startIndex..<end]
                pending = Data(pending[pending.index(after: end)...])
                // A line about something else is skipped, as the Python client
                // skips it: the id is all that ties an answer to its question.
                guard let response = try? ProtocolCodec.decodeResponse(Data(line)),
                      response.requestID == id else { continue }
                if let error = response.error {
                    throw HelperRefusal(code: error.code, message: error.message)
                }
                return .object(response.payload ?? [:])
            }
            let count = read(descriptor, &chunk, chunk.count)
            if count < 0, errno == EINTR { continue }
            if count < 0 { throw failure(patience) }
            guard count > 0 else {
                throw HelperLineError.unreachable("the helper closed the connection without an answer")
            }
            pending.append(contentsOf: chunk[0..<count])
        }
    }

    /// A blocking call that gave up: its timeout is the patience, anything
    /// else is the socket's own trouble.
    private static func failure(_ patience: Duration) -> HelperLineError {
        errno == EAGAIN || errno == EWOULDBLOCK
            ? .timedOut(patience)
            : .unreachable(String(cString: strerror(errno)))
    }
}
