#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
#if os(Linux)
import CSaqlumeLinux
import SystemLibC
#endif

/// The C library's calls by a name that is the same on every system.
///
/// Code that has a method of its own named `close`, `read` or `write` reaches
/// the C call through its module: `Darwin.close(descriptor)`. Linux has no
/// `Darwin` module, so those calls go through here: each forwards to the C
/// library of the system it was built on, with the same arguments. On macOS
/// they call exactly what they called before.
public enum Libc {
    #if canImport(Darwin)
    public typealias SignalHandler = sig_t
    #elseif canImport(Glibc)
    public typealias SignalHandler = __sighandler_t
    #else
    public typealias SignalHandler = @convention(c) (Int32) -> Void
    #endif

    @discardableResult @inline(__always) public static func close(_ descriptor: Int32) -> Int32 {
        sys_close(descriptor)
    }

    @discardableResult @inline(__always) public static func read(_ descriptor: Int32, _ buffer: UnsafeMutableRawPointer?, _ count: Int) -> Int {
        sys_read(descriptor, buffer, count)
    }

    @discardableResult @inline(__always) public static func write(_ descriptor: Int32, _ buffer: UnsafeRawPointer?, _ count: Int) -> Int {
        sys_write(descriptor, buffer, count)
    }

    @discardableResult @inline(__always) public static func open(_ path: UnsafePointer<CChar>, _ flags: Int32) -> Int32 {
        sys_open(path, flags)
    }

    @discardableResult @inline(__always) public static func open(_ path: UnsafePointer<CChar>, _ flags: Int32, _ mode: mode_t) -> Int32 {
        sys_open(path, flags, mode)
    }

    @discardableResult @inline(__always) public static func rename(_ from: UnsafePointer<CChar>, _ to: UnsafePointer<CChar>) -> Int32 {
        sys_rename(from, to)
    }

    @discardableResult @inline(__always) public static func unlink(_ path: UnsafePointer<CChar>) -> Int32 {
        sys_unlink(path)
    }

    @discardableResult @inline(__always) public static func socket(_ domain: Int32, _ type: Int32, _ proto: Int32) -> Int32 {
        sys_socket(domain, type, proto)
    }

    @discardableResult @inline(__always) public static func connect(_ descriptor: Int32, _ address: UnsafePointer<sockaddr>?, _ length: socklen_t) -> Int32 {
        sys_connect(descriptor, address, length)
    }

    @discardableResult @inline(__always) public static func bind(_ descriptor: Int32, _ address: UnsafePointer<sockaddr>?, _ length: socklen_t) -> Int32 {
        sys_bind(descriptor, address, length)
    }

    @discardableResult @inline(__always) public static func listen(_ descriptor: Int32, _ backlog: Int32) -> Int32 {
        sys_listen(descriptor, backlog)
    }

    @discardableResult @inline(__always) public static func accept(
        _ descriptor: Int32, _ address: UnsafeMutablePointer<sockaddr>?, _ length: UnsafeMutablePointer<socklen_t>?
    ) -> Int32 {
        sys_accept(descriptor, address, length)
    }

    @discardableResult @inline(__always) public static func recv(_ descriptor: Int32, _ buffer: UnsafeMutableRawPointer?, _ count: Int, _ flags: Int32) -> Int {
        sys_recv(descriptor, buffer, count, flags)
    }

    @discardableResult @inline(__always) public static func shutdown(_ descriptor: Int32, _ how: Int32) -> Int32 {
        sys_shutdown(descriptor, how)
    }

    @discardableResult @inline(__always) public static func poll(_ descriptors: UnsafeMutablePointer<pollfd>?, _ count: nfds_t, _ timeout: Int32) -> Int32 {
        sys_poll(descriptors, count, timeout)
    }

    @discardableResult @inline(__always) public static func pipe(_ descriptors: UnsafeMutablePointer<Int32>?) -> Int32 {
        sys_pipe(descriptors)
    }

    @discardableResult @inline(__always) public static func dup(_ descriptor: Int32) -> Int32 {
        sys_dup(descriptor)
    }

    @discardableResult @inline(__always) public static func dup2(_ descriptor: Int32, _ target: Int32) -> Int32 {
        sys_dup2(descriptor, target)
    }

    @discardableResult @inline(__always) public static func waitpid(_ process: pid_t, _ status: UnsafeMutablePointer<Int32>?, _ options: Int32) -> pid_t {
        sys_waitpid(process, status, options)
    }

    @discardableResult @inline(__always) public static func kill(_ process: pid_t, _ signal: Int32) -> Int32 {
        sys_kill(process, signal)
    }

    @discardableResult @inline(__always) public static func signal(_ signal: Int32, _ handler: SignalHandler?) -> SignalHandler? {
        sys_signal(signal, handler)
    }

    public static func exit(_ status: Int32) -> Never {
        sys_exit(status)
    }

    /// Make writes to this socket answer `EPIPE` instead of raising
    /// `SIGPIPE` when the peer is gone. macOS sets that on the socket
    /// (`SO_NOSIGPIPE`); Linux has no such option and says it on each write
    /// instead (`socketWrite`), so here it only answers success.
    @discardableResult public static func keepFromSigPipe(_ descriptor: Int32) -> Int32 {
        #if canImport(Darwin)
        var on: Int32 = 1
        return setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        #else
        return 0
        #endif
    }

    /// `write` to a socket made with `keepFromSigPipe`: on Linux `send` with
    /// `MSG_NOSIGNAL`, which is what keeps the process alive there.
    @discardableResult @inline(__always) public static func socketWrite(
        _ descriptor: Int32, _ buffer: UnsafeRawPointer?, _ count: Int
    ) -> Int {
        #if canImport(Darwin)
        sys_write(descriptor, buffer, count)
        #else
        SystemLibC.send(descriptor, buffer, count, Int32(SystemLibC.MSG_NOSIGNAL))
        #endif
    }

    /// The path the descriptor's file or folder is at now (macOS
    /// `F_GETPATH`, Linux `/proc/self/fd`); nil when it cannot be told.
    public static func path(of descriptor: Int32) -> String? {
        #if canImport(Darwin)
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(descriptor, F_GETPATH, &path) == 0 else { return nil }
        return String(decoding: path.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
        #else
        var path = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
        let count = readlink("/proc/self/fd/\(descriptor)", &path, path.count - 1)
        guard count > 0 else { return nil }
        let text = String(decoding: path.prefix(count).map(UInt8.init(bitPattern:)), as: UTF8.self)
        // A folder gone from its place reads «<path> (deleted)»: no path now.
        return text.hasSuffix(" (deleted)") ? nil : text
        #endif
    }

    /// The calling thread's last error.
    public static var errno: Int32 {
        #if canImport(Darwin)
        Darwin.errno
        #else
        SystemLibC.errno
        #endif
    }
}

// The module-qualified calls, named so that `Libc`'s own members do not shadow
// them inside the enum.
#if canImport(Darwin)
private let sys_close = Darwin.close
private let sys_read = Darwin.read
private let sys_write = Darwin.write
private func sys_open(_ path: UnsafePointer<CChar>, _ flags: Int32) -> Int32 { Darwin.open(path, flags) }
private func sys_open(_ path: UnsafePointer<CChar>, _ flags: Int32, _ mode: mode_t) -> Int32 { Darwin.open(path, flags, mode) }
private let sys_rename = Darwin.rename
private let sys_unlink = Darwin.unlink
private let sys_socket = Darwin.socket
private let sys_connect = Darwin.connect
private let sys_bind = Darwin.bind
private let sys_listen = Darwin.listen
private let sys_accept = Darwin.accept
private let sys_recv = Darwin.recv
private let sys_shutdown = Darwin.shutdown
private let sys_poll = Darwin.poll
private let sys_pipe = Darwin.pipe
private let sys_dup = Darwin.dup
private let sys_dup2 = Darwin.dup2
private let sys_waitpid = Darwin.waitpid
private let sys_kill = Darwin.kill
private let sys_signal = Darwin.signal
private func sys_exit(_ status: Int32) -> Never { Darwin.exit(status) }
#else
private let sys_close = SystemLibC.close
private let sys_read = SystemLibC.read
private let sys_write = SystemLibC.write
private func sys_open(_ path: UnsafePointer<CChar>, _ flags: Int32) -> Int32 { SystemLibC.open(path, flags) }
private func sys_open(_ path: UnsafePointer<CChar>, _ flags: Int32, _ mode: mode_t) -> Int32 { SystemLibC.open(path, flags, mode) }
private let sys_rename = SystemLibC.rename
private let sys_unlink = SystemLibC.unlink
private let sys_socket = SystemLibC.socket
private let sys_connect = SystemLibC.connect
private let sys_bind = SystemLibC.bind
private let sys_listen = SystemLibC.listen
// Born close-on-exec on Linux: a child spawned between `accept` and a later
// `fcntl` would take the descriptor with it, and macOS's
// `POSIX_SPAWN_CLOEXEC_DEFAULT` has no Linux counterpart (task 109).
private func sys_accept(
    _ descriptor: Int32, _ address: UnsafeMutablePointer<sockaddr>?, _ length: UnsafeMutablePointer<socklen_t>?
) -> Int32 {
    saqlume_accept_cloexec(descriptor, UnsafeMutableRawPointer(address), length.map { UnsafeMutableRawPointer($0) })
}
private let sys_recv = SystemLibC.recv
private let sys_shutdown = SystemLibC.shutdown
private let sys_poll = SystemLibC.poll
private func sys_pipe(_ descriptors: UnsafeMutablePointer<Int32>?) -> Int32 {
    saqlume_pipe_cloexec(descriptors)
}
private let sys_dup = SystemLibC.dup
private let sys_dup2 = SystemLibC.dup2
private let sys_waitpid = SystemLibC.waitpid
private let sys_kill = SystemLibC.kill
private let sys_signal = SystemLibC.signal
private func sys_exit(_ status: Int32) -> Never { SystemLibC.exit(status) }
#endif
