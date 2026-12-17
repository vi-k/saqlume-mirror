#if os(Linux)
import CSaqlumeLinux
import Dispatch
import Foundation
import SystemLibC

/// Dispatch's process source where libdispatch has none: the end of a
/// process, heard as its `pidfd` becoming readable. The helper waits on it the
/// way it waits on `DispatchSource.makeProcessSource` on macOS; only `.exit`
/// is asked for there, so only `.exit` is here.
extension DispatchSource {
    public struct ProcessEvent: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let exit = ProcessEvent(rawValue: 0x8000_0000)
    }

    public static func makeProcessSource(
        identifier: pid_t, eventMask: ProcessEvent, queue: DispatchQueue? = nil
    ) -> DispatchSourceProcess {
        DispatchSourceProcess(pid: identifier, queue: queue ?? .global())
    }
}

/// What `makeProcessSource` gives on Linux: the calls the helper makes on it.
public final class DispatchSourceProcess: @unchecked Sendable {
    private let lock = NSLock()
    private let queue: DispatchQueue
    private let descriptor: Int32
    private let read: DispatchSourceRead?
    /// The pid had no process when asked: the end is already here.
    private let goneAtStart: Bool
    private var handler: (@Sendable () -> Void)?
    private var resumed = false
    private var cancelled = false

    init(pid: pid_t, queue: DispatchQueue) {
        self.queue = queue
        descriptor = saqlume_pidfd_open(pid)
        goneAtStart = descriptor < 0 && Libc.errno == ESRCH
        if descriptor >= 0 {
            let read = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
            self.read = read
            read.setCancelHandler { [descriptor] in _ = Libc.close(descriptor) }
        } else {
            read = nil
        }
    }

    public func setEventHandler(handler: @escaping @Sendable () -> Void) {
        lock.withLock { self.handler = handler }
        read?.setEventHandler { [weak self] in self?.fire() }
    }

    public func resume() {
        let first = lock.withLock { () -> Bool in
            defer { resumed = true }
            return !resumed
        }
        guard first else { return }
        if let read {
            read.resume()
        } else if goneAtStart {
            queue.async { [weak self] in self?.fire() }
        }
        // Any other refusal (no descriptor left, a kernel before 5.3) hears
        // nothing, as a process that never ends: a question is not let go on
        // a guess.
    }

    public func cancel() {
        let first = lock.withLock { () -> Bool in
            defer { cancelled = true }
            return !cancelled
        }
        guard first else { return }
        read?.cancel()
    }

    private func fire() {
        let handler = lock.withLock { () -> (@Sendable () -> Void)? in
            guard !cancelled else { return nil }
            cancelled = true
            return self.handler
        }
        read?.cancel()
        handler?()
    }

    deinit {
        // A read source must be resumed before it is let go.
        if let read, !resumed { read.resume() }
        read?.cancel()
    }
}
#endif
