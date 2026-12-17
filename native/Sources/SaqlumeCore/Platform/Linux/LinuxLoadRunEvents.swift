#if os(Linux)
import CSaqlumeLinux
import SystemLibC

/// The wrapper's one place to wait on Linux, as `kqueue` is on macOS: its
/// socket, the signals it watches and its command's end, in one `poll`.
///
/// `kqueue` sees a signal even while it is ignored; Linux has nothing like it
/// (`signalfd` needs the signal blocked, and a blocked mask would pass to the
/// command through `exec`). So the watched signals get a handler that writes
/// their number into a pipe this waits on (`SA_RESTART`: no system call is cut
/// short). `exec` puts a handled signal back to its default in the command,
/// as `POSIX_SPAWN_SETSIGDEF` does for an ignored one. The command's end is
/// its `pidfd` turning readable.
final class LoadRunEvents {
    enum Wake: Equatable {
        case readable(Int32)
        case signal(Int32)
        case exited(pid_t)
    }

    private let pipeRead: Int32
    private let pipeWrite: Int32
    private var sockets: [Int32] = []
    private var children: [(pid: pid_t, descriptor: Int32)] = []

    init(signals: [Int32]) {
        var ends: [Int32] = [-1, -1]
        _ = Libc.pipe(&ends)
        for end in ends {
            _ = fcntl(end, F_SETFD, FD_CLOEXEC)
            _ = fcntl(end, F_SETFL, fcntl(end, F_GETFL) | O_NONBLOCK)
        }
        pipeRead = ends[0]
        pipeWrite = ends[1]
        loadRunSignalPipe = pipeWrite
        for signal in signals {
            var action = sigaction()
            let handler: @convention(c) (Int32) -> Void = { number in
                var byte = UInt8(truncatingIfNeeded: number)
                _ = SystemLibC.write(loadRunSignalPipe, &byte, 1)
            }
            #if canImport(Glibc)
            action.__sigaction_handler.sa_handler = handler
            #else
            action.__sa_handler.sa_handler = handler
            #endif
            action.sa_flags = SA_RESTART
            sigemptyset(&action.sa_mask)
            _ = sigaction(signal, &action, nil)
        }
    }

    deinit {
        for child in children { _ = Libc.close(child.descriptor) }
        _ = Libc.close(pipeRead)
        _ = Libc.close(pipeWrite)
    }

    /// Watches a socket for reading. Closing the descriptor ends the watch.
    func watch(socket descriptor: Int32) {
        if !sockets.contains(descriptor) { sockets.append(descriptor) }
    }

    /// Watches a child for its end; false when it has already gone.
    func watch(child pid: pid_t) -> Bool {
        let descriptor = saqlume_pidfd_open(pid)
        guard descriptor >= 0 else { return false }
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        children.append((pid, descriptor))
        return true
    }

    /// What happened within `timeout` seconds; nothing when nothing did. No
    /// timeout waits until something does.
    func wait(_ timeout: Double?) -> [Wake] {
        var watched = [pollfd(fd: pipeRead, events: Int16(POLLIN), revents: 0)]
        watched += sockets.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
        watched += children.map { pollfd(fd: $0.descriptor, events: Int16(POLLIN), revents: 0) }
        let milliseconds = timeout.map { Int32(min(max(0, $0) * 1000, Double(Int32.max)).rounded(.up)) } ?? -1
        var count: Int32
        repeat {
            count = Libc.poll(&watched, nfds_t(watched.count), milliseconds)
        } while count < 0 && Libc.errno == EINTR
        guard count > 0 else { return [] }
        var wakes: [Wake] = []
        if watched[0].revents & Int16(POLLIN) != 0 {
            var bytes = [UInt8](repeating: 0, count: 64)
            let read = Libc.read(pipeRead, &bytes, bytes.count)
            if read > 0 { wakes += bytes.prefix(read).map { .signal(Int32($0)) } }
        }
        let ready = Int16(POLLIN | POLLHUP | POLLERR)
        let firstChild = 1 + sockets.count
        var closed: Set<Int32> = []
        for (offset, socket) in sockets.enumerated() {
            let events = watched[1 + offset].revents
            if events & Int16(POLLNVAL) != 0 {
                closed.insert(socket)
            } else if events & ready != 0 {
                wakes.append(.readable(socket))
            }
        }
        sockets.removeAll { closed.contains($0) }
        var ended: [pid_t] = []
        for (offset, child) in children.enumerated() where watched[firstChild + offset].revents & ready != 0 {
            wakes.append(.exited(child.pid))
            ended.append(child.pid)
        }
        for child in children where ended.contains(child.pid) { _ = Libc.close(child.descriptor) }
        children.removeAll { ended.contains($0.pid) }
        return wakes
    }
}

/// Where the signal handler writes: a handler can reach nothing but a global.
nonisolated(unsafe) private var loadRunSignalPipe: Int32 = -1
#endif
