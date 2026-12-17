#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// The TCP sockets of one process that stay on this Mac: the ports it
/// listens on, and its open connections whose both ends are on the loopback
/// (task 338). Two processes talk to each other when one has a link and the
/// other its `mirrored` one.
struct LocalConnections: Equatable, Sendable {
    struct Link: Hashable, Sendable {
        let local: UInt16
        let remote: UInt16

        /// The same connection as its other end has it.
        var mirrored: Link { Link(local: remote, remote: local) }
    }

    var listening: Set<UInt16> = []
    var links: Set<Link> = []

    /// The links other processes opened to a port this one listens on.
    var served: Set<Link> { links.filter { listening.contains($0.local) } }
}

/// Reads `LocalConnections` of running processes: of the build daemons, and
/// of the members of runs while one of those daemons serves somebody.
protocol LocalConnectionReading: Sendable {
    /// The sockets of the process with this identity; none when it is gone
    /// or the pid is another process now.
    func connections(of identity: ProcessIdentity) -> LocalConnections
}

extension LocalConnectionReading {
    func connections(of identities: some Sequence<ProcessIdentity>) -> [ProcessIdentity: LocalConnections] {
        var read: [ProcessIdentity: LocalConnections] = [:]
        for identity in identities where read[identity] == nil { read[identity] = connections(of: identity) }
        return read
    }
}

#if os(macOS)
/// `proc_pidinfo(PROC_PIDLISTFDS)` and `PROC_PIDFDSOCKETINFO` of each
/// descriptor that is a socket. Works for a process of the same user without
/// privileges.
struct DarwinLocalConnections: LocalConnectionReading {
    init() {}

    func connections(of identity: ProcessIdentity) -> LocalConnections {
        let pid = identity.pid
        let sized = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard sized > 0 else { return LocalConnections() }
        let capacity = Int(sized) / MemoryLayout<proc_fdinfo>.stride + 32
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: capacity)
        let listed = descriptors.withUnsafeMutableBytes {
            proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count))
        }
        guard listed > 0 else { return LocalConnections() }
        let count = min(Int(listed) / MemoryLayout<proc_fdinfo>.stride, capacity)
        var found = LocalConnections()
        for index in 0..<count where descriptors[index].proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var info = socket_fdinfo()
            let read = proc_pidfdinfo(
                pid, descriptors[index].proc_fd, PROC_PIDFDSOCKETINFO, &info,
                Int32(MemoryLayout<socket_fdinfo>.size))
            guard read > 0, info.psi.soi_kind == Int32(SOCKINFO_TCP) else { continue }
            let tcp = info.psi.soi_proto.pri_tcp
            let local = Self.port(tcp.tcpsi_ini.insi_lport)
            switch tcp.tcpsi_state {
            case Int32(TSI_S_LISTEN):
                found.listening.insert(local)
            case Int32(TSI_S_ESTABLISHED):
                guard Self.onLoopback(tcp.tcpsi_ini.insi_laddr), Self.onLoopback(tcp.tcpsi_ini.insi_faddr)
                else { continue }
                found.links.insert(.init(local: local, remote: Self.port(tcp.tcpsi_ini.insi_fport)))
            default:
                continue
            }
        }
        // Read from whatever holds the pid now: only a process that still
        // has the start time asked for can have been it.
        guard let metadata = try? SystemServices.libprocSystem().processMetadata(pid: pid),
              metadata.identity == identity else { return LocalConnections() }
        return found
    }

    /// The kernel hands a port over in the network's order.
    private static func port(_ value: Int32) -> UInt16 {
        UInt16(bigEndian: UInt16(truncatingIfNeeded: value))
    }

    /// Whether an address of `in_sockinfo` is the loopback's. The sixteen
    /// bytes hold an IPv6 address, or an IPv4 one in the last four with the
    /// rest zero or `::ffff:`, as Java's sockets have it.
    private static func onLoopback<Address>(_ address: Address) -> Bool {
        withUnsafeBytes(of: address) { bytes in
            guard bytes.count >= 16, bytes[0..<10].allSatisfy({ $0 == 0 }) else { return false }
            let mapped = (bytes[10] == 0 && bytes[11] == 0) || (bytes[10] == 0xff && bytes[11] == 0xff)
            if mapped, bytes[12] == 127 { return true }
            return bytes[10..<15].allSatisfy { $0 == 0 } && bytes[15] == 1
        }
    }
}
#endif
