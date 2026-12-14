import Darwin
import Foundation
@testable import SaqlumeCore

/// A helper for `saqlume-run` at the file box (task 149), on real files in a
/// folder of the case's own: every request line of a `.req` is recorded and
/// answered by the case's `reply` into the request's `.ans`, and the case
/// writes the desk's events or a new helper's `hello` there when it likes.
final class LoadRunFileBoxDouble: @unchecked Sendable {
    struct Request: Sendable {
        /// The request's file name without `.req`.
        let stem: String
        let id: String
        let type: String
        let payload: [String: JSONValue]
        /// Whether the wrapper held its lock on the `.req` when the line was read.
        let locked: Bool
    }

    enum Reply: Sendable {
        case payload([String: JSONValue])
        case error(String)
        case silence
    }

    let box: URL
    private let lock = NSLock()
    private var stopping = false
    private var reading: [String: (descriptor: Int32, offset: off_t, pending: Data)] = [:]
    private var recorded: [Request] = []
    private var replying: @Sendable (Request) -> Reply = { _ in .silence }
    private var helperLock: Int32 = -1

    /// `alive`: a `helper.lock` held as a running helper holds it.
    init(box: URL, alive: Bool = true) throws {
        self.box = box
        if mkdir(box.path, 0o700) != 0, errno != EEXIST { throw POSIXError(.EIO) }
        chmod(box.path, 0o700)
        if alive {
            helperLock = open(box.appendingPathComponent("helper.lock").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
            guard helperLock >= 0, flock(helperLock, LOCK_EX | LOCK_NB) == 0 else { throw POSIXError(.EBUSY) }
        }
        Thread.detachNewThread { [self] in watching() }
    }

    deinit {
        shutdown()
    }

    func reply(_ answer: @escaping @Sendable (Request) -> Reply) {
        lock.withLock { replying = answer }
    }

    var requests: [Request] { lock.withLock { recorded } }

    func requests(_ type: String) -> [Request] { requests.filter { $0.type == type } }

    /// The files in the box but `helper.lock`.
    var files: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: box.path)) ?? []).filter { $0 != "helper.lock" }.sorted()
    }

    func send(event payload: [String: JSONValue], to stem: String, type: String = LoadPlaceWire.type) {
        write(.object(["protocol_version": .number(1), "type": .string(type), "payload": .object(payload)]), to: stem)
    }

    /// The line a helper that took the box over writes to a request it found.
    func hello(_ instance: String, to stem: String) {
        send(event: ["helper": .string(instance)], to: stem, type: "hello")
    }

    /// The helper is gone: its lock is let go.
    func die() {
        lock.withLock {
            if helperLock >= 0 { close(helperLock) }
            helperLock = -1
        }
    }

    func shutdown() {
        let open: [Int32] = lock.withLock {
            stopping = true
            defer { reading = [:] }
            return reading.values.map(\.descriptor)
        }
        for descriptor in open { close(descriptor) }
        die()
    }

    func wait(_ timeout: Double = 5, for condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            usleep(10_000)
        }
        return condition()
    }

    private func watching() {
        while !(lock.withLock { stopping }) {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: box.path)) ?? [] where name.hasSuffix(".req") {
                let stem = String(name.dropLast(4))
                let known = lock.withLock { reading[stem] != nil }
                if !known {
                    let descriptor = open(box.appendingPathComponent(name).path, O_RDONLY | O_CLOEXEC)
                    guard descriptor >= 0 else { continue }
                    lock.withLock { reading[stem] = (descriptor, 0, Data()) }
                }
                readLines(of: stem)
            }
            usleep(10_000)
        }
    }

    private func readLines(of stem: String) {
        guard var state = lock.withLock({ reading[stem] }) else { return }
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = pread(state.descriptor, &chunk, chunk.count, state.offset)
            guard count > 0 else { break }
            state.offset += off_t(count)
            state.pending.append(contentsOf: chunk[0..<count])
        }
        var frames: [Data] = []
        while let end = state.pending.firstIndex(of: UInt8(ascii: "\n")) {
            frames.append(Data(state.pending[state.pending.startIndex..<end]))
            state.pending = Data(state.pending[state.pending.index(after: end)...])
        }
        lock.withLock { reading[stem] = state }
        for frame in frames {
            guard let request = try? ProtocolCodec.decodeRequestAllowingUnsupportedVersion(frame) else { continue }
            let free = flock(state.descriptor, LOCK_EX | LOCK_NB) == 0
            if free { flock(state.descriptor, LOCK_UN) }
            let made = Request(stem: stem, id: request.requestID, type: request.type, payload: request.payload, locked: !free)
            let answer: @Sendable (Request) -> Reply = lock.withLock {
                recorded.append(made)
                return replying
            }
            switch answer(made) {
            case let .payload(payload):
                write(.object([
                    "protocol_version": .number(1), "request_id": .string(request.requestID),
                    "type": .string(request.type), "payload": .object(payload),
                ]), to: stem)
            case let .error(code):
                write(.object([
                    "protocol_version": .number(1), "request_id": .string(request.requestID),
                    "type": .string(request.type),
                    "error": .object(["code": .string(code), "message": .string("refused by the double")]),
                ]), to: stem)
            case .silence:
                break
            }
        }
    }

    private func write(_ object: JSONValue, to stem: String) {
        guard var data = try? JSONEncoder().encode(object) else { return }
        data.append(UInt8(ascii: "\n"))
        let descriptor = open(box.appendingPathComponent("\(stem).ans").path, O_WRONLY | O_APPEND | O_CLOEXEC)
        guard descriptor >= 0 else { return }
        defer { close(descriptor) }
        _ = data.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
    }
}
