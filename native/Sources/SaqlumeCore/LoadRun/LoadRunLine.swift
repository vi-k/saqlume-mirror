#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// One connection of `saqlume-run` to the helper: a request goes out as a
/// line, and the answers and the desk's events come back as lines on the
/// same socket, read without blocking when the event loop says there is
/// something to read.
///
/// The descriptor is close-on-exec from the moment it exists, and the
/// command is spawned with `POSIX_SPAWN_CLOEXEC_DEFAULT` besides: a command
/// or a daemon of it that carried the socket away would keep the place for
/// as long as it lived, after the wrapper itself was gone (н.5).
final class LoadRunLine {
    /// What came from the helper.
    enum Message: Equatable {
        /// The answer to the request of `id`: its payload or its error.
        case answer(id: String, payload: [String: JSONValue]?, error: ProtocolErrorPayload?)
        /// An event of the desk, `load_place` for this route.
        case event(type: String, payload: [String: JSONValue])
    }

    enum Failure: Error, Equatable {
        /// Nothing listens at the socket: no helper runs.
        case noHelper
        /// The socket may not be reached from here, `EPERM` or `EACCES`: a
        /// sandbox's refusal. The run goes at once (task 149).
        case denied(String)
        case unreachable(String)
    }

    let descriptor: Int32
    private(set) var closed = false
    private var pending = Data()
    private var count = 0
    private let client: String

    private init(descriptor: Int32, client: String) {
        self.descriptor = descriptor
        self.client = client
    }

    deinit {
        close()
    }

    static func connect(to path: String, client: String = "saqlume-run") throws(Failure) -> LoadRunLine {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw .unreachable(String(cString: strerror(errno))) }
        // No command is spawned between the two calls: the wrapper starts its
        // command from this same thread.
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        Libc.keepFromSigPipe(descriptor)
        let line = LoadRunLine(descriptor: descriptor, client: client)

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < capacity else { throw .noHelper }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: path.utf8)
            buffer[path.utf8.count] = 0
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Libc.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            if errno == ENOENT || errno == ECONNREFUSED { throw .noHelper }
            if errno == EPERM || errno == EACCES { throw .denied(String(cString: strerror(errno))) }
            throw .unreachable(String(cString: strerror(errno)))
        }
        let flags = fcntl(descriptor, F_GETFL)
        _ = fcntl(descriptor, F_SETFL, flags | O_NONBLOCK)
        return line
    }

    /// Sends a request; its id, or nil when the line could not take it, and
    /// is closed then.
    func send(_ type: String, _ payload: [String: JSONValue]) -> String? {
        guard !closed else { return nil }
        count += 1
        let request = RequestEnvelope(requestID: "\(client)-\(getpid())-\(count)", type: type, payload: payload)
        guard var frame = try? ProtocolCodec.encodeRequest(request) else { return nil }
        frame.append(UInt8(ascii: "\n"))
        var offset = 0
        while offset < frame.count {
            let written = frame.withUnsafeBytes { bytes in
                Libc.socketWrite(descriptor, bytes.baseAddress! + offset, frame.count - offset)
            }
            if written > 0 {
                offset += written
                continue
            }
            if written < 0, errno == EINTR { continue }
            if written < 0, errno == EAGAIN {
                // A request is a few hundred bytes, and the helper reads them
                // as they come; a socket this full is a helper that stopped.
                var poller = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
                if poll(&poller, 1, 5_000) > 0 { continue }
            }
            close()
            return nil
        }
        return request.requestID
    }

    /// Asks the helper something it answers whatever its version, for the
    /// answer alone: whether the lock of a token nobody has is counted. It
    /// goes through the load desk, so a desk that hung alone is found too.
    func askWhetherItAnswers() -> String? {
        send("load_place_locked", ["token": .string("none")])
    }

    /// Everything the helper has written so far, read without waiting. A
    /// line that is no message of the protocol is skipped. The end of the
    /// connection or an error closes the line.
    func drain() -> [Message] {
        guard !closed else { return [] }
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = read(descriptor, &chunk, chunk.count)
            if count > 0 {
                pending.append(contentsOf: chunk[0..<count])
                continue
            }
            if count < 0, errno == EINTR { continue }
            if count < 0, errno == EAGAIN || errno == EWOULDBLOCK { break }
            close()
            break
        }
        var messages: [Message] = []
        while let end = pending.firstIndex(of: UInt8(ascii: "\n")) {
            let frame = Data(pending[pending.startIndex..<end])
            pending = Data(pending[pending.index(after: end)...])
            if let message = Self.message(frame) { messages.append(message) }
        }
        return messages
    }

    func close() {
        guard !closed else { return }
        closed = true
        Libc.close(descriptor)
    }

    /// Read softly: whatever version the helper speaks, a refusal is read
    /// for its code, and fields a newer helper adds are left alone.
    static func message(_ frame: Data) -> Message? {
        guard case let .object(fields)? = try? JSONDecoder().decode(JSONValue.self, from: frame),
              case let .string(type)? = fields["type"]
        else { return nil }
        let payload: [String: JSONValue]? = if case let .object(payload)? = fields["payload"] { payload } else { nil }
        switch fields["request_id"] {
        case let .string(id)?:
            var error: ProtocolErrorPayload?
            if case let .object(failure)? = fields["error"] {
                let code: String = if case let .string(code)? = failure["code"] { code } else { "request_failed" }
                let text: String = if case let .string(text)? = failure["message"] { text } else { "" }
                error = ProtocolErrorPayload(code: code, message: text)
            }
            guard payload != nil || error != nil else { return nil }
            return .answer(id: id, payload: error == nil ? payload : nil, error: error)
        case .null?, nil:
            guard let payload else { return nil }
            return .event(type: type, payload: payload)
        default:
            return nil
        }
    }
}

#if os(macOS)
/// The wrapper's one place to wait: its socket, the signals it watches and
/// its command's end, in one `kqueue`.
///
/// The signals are set to be ignored by whoever made the wrapper
/// (`saqlume-run`'s `main`): `EVFILT_SIGNAL` still sees them, and nothing
/// interrupts a system call midway.
final class LoadRunEvents {
    enum Wake: Equatable {
        case readable(Int32)
        case signal(Int32)
        case exited(pid_t)
    }

    private let queue: Int32

    init(signals: [Int32]) {
        queue = kqueue()
        _ = fcntl(queue, F_SETFD, FD_CLOEXEC)
        for signal in signals {
            var change = kevent(
                ident: UInt(signal), filter: Int16(EVFILT_SIGNAL), flags: UInt16(EV_ADD), fflags: 0, data: 0,
                udata: nil)
            _ = kevent(queue, &change, 1, nil, 0, nil)
        }
    }

    deinit {
        close(queue)
    }

    /// Watches a socket for reading. Closing the descriptor ends the watch.
    func watch(socket descriptor: Int32) {
        var change = kevent(
            ident: UInt(descriptor), filter: Int16(EVFILT_READ), flags: UInt16(EV_ADD), fflags: 0, data: 0,
            udata: nil)
        _ = kevent(queue, &change, 1, nil, 0, nil)
    }

    /// Watches a child for its end; false when it has already gone.
    func watch(child pid: pid_t) -> Bool {
        var change = kevent(
            ident: UInt(pid), filter: Int16(EVFILT_PROC), flags: UInt16(EV_ADD | EV_ONESHOT),
            fflags: UInt32(NOTE_EXIT), data: 0, udata: nil)
        return kevent(queue, &change, 1, nil, 0, nil) == 0
    }

    /// What happened within `timeout` seconds; nothing when nothing did. No
    /// timeout waits until something does.
    func wait(_ timeout: Double?) -> [Wake] {
        let empty = kevent(ident: 0, filter: 0, flags: 0, fflags: 0, data: 0, udata: nil)
        var out = Array(repeating: empty, count: 16)
        let count: Int32
        if let timeout {
            let span = max(0, timeout)
            var spec = timespec(tv_sec: Int(span), tv_nsec: Int((span - Double(Int(span))) * 1e9))
            count = kevent(queue, nil, 0, &out, Int32(out.count), &spec)
        } else {
            count = kevent(queue, nil, 0, &out, Int32(out.count), nil)
        }
        guard count > 0 else { return [] }
        return out.prefix(Int(count)).compactMap { event in
            switch Int32(event.filter) {
            case EVFILT_READ: .readable(Int32(event.ident))
            case EVFILT_SIGNAL: .signal(Int32(event.ident))
            case EVFILT_PROC: .exited(pid_t(event.ident))
            default: nil
            }
        }
    }
}
#endif

/// Seconds of a clock that goes on while the Mac sleeps: a run that waited
/// over the night waited that long.
func loadRunNow() -> Double {
    Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1e9
}
