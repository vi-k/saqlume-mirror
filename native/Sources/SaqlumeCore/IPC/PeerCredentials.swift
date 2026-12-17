#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
#if os(Linux)
import CSaqlumeLinux
#endif
import Foundation

/// The process that connected, as the kernel wrote it down at `connect`: its
/// pid, and the version of that pid — a number the kernel gives each new
/// process and each `exec`, so a pid that went to another process has
/// another version.
struct PeerToken: Equatable, Sendable {
    let pid: Int32
    let version: Int32
}

struct PeerCredentials: Sendable {
    private let resolveUID: @Sendable (Int32) throws -> uid_t
    private let resolvePeerIdentity: @Sendable (Int32) throws -> ProcessIdentity

    /// `peer`, `identity` and `version` default to readers that fail: a test
    /// that only cares who may talk to the helper does not have to invent a
    /// process for the caller. `peer` reads the socket; `identity` and `version`
    /// take the pid it gave and say whose process that is right now — start
    /// time, and the version of the pid.
    init(
        uid resolveUID: @escaping @Sendable (Int32) throws -> uid_t,
        peer resolvePeer: @escaping @Sendable (Int32) throws -> PeerToken = { _ in
            throw POSIXError(.ESRCH)
        },
        identity resolveIdentity: @escaping @Sendable (Int32) throws -> ProcessIdentity = { _ in
            throw POSIXError(.ESRCH)
        },
        version resolveVersion: @escaping @Sendable (Int32) throws -> Int32 = { _ in
            throw POSIXError(.ESRCH)
        }
    ) {
        self.resolveUID = resolveUID
        self.resolvePeerIdentity = { socketDescriptor in
            let peer = try resolvePeer(socketDescriptor)
            let identity = try resolveIdentity(peer.pid)
            guard try resolveVersion(peer.pid) == peer.version else {
                throw POSIXError(.ESRCH)
            }
            return identity
        }
    }

    /// One reader for the whole name, where the system pins the process some
    /// other way than a pid's version: Linux holds a pidfd while it reads.
    init(
        uid resolveUID: @escaping @Sendable (Int32) throws -> uid_t,
        peerIdentity: @escaping @Sendable (Int32) throws -> ProcessIdentity
    ) {
        self.resolveUID = resolveUID
        self.resolvePeerIdentity = peerIdentity
    }

    func uid(for socketDescriptor: Int32) throws -> uid_t {
        try resolveUID(socketDescriptor)
    }

    /// The process on the other end, named by pid and start time together.
    ///
    /// A bare pid is not a name: a connection outlives the process that opened
    /// it (a child inherits the descriptor, the opener exits), and the number
    /// can then go to a stranger. The start time is read by pid, a moment after
    /// the socket gave it; the pid's version, read once more after it, says
    /// whether the pid still names the process that connected. If it does not,
    /// the start time may be a stranger's, and the peer names nobody. A process
    /// that ran `exec` after connecting names nobody too: its version changed
    /// with the `exec`.
    ///
    /// On Linux the process is held by a pidfd instead (`LinuxPeerIdentity`),
    /// and `exec` changes neither pid nor start time: a process that ran it
    /// after connecting is still the caller. Trust there is the same uid, and
    /// processes of one uid are open to each other anyway.
    func identity(for socketDescriptor: Int32) throws -> ProcessIdentity {
        try resolvePeerIdentity(socketDescriptor)
    }

    #if os(macOS)
    static let system = PeerCredentials(
        uid: { socketDescriptor in
            var uid: uid_t = 0
            var gid: gid_t = 0
            guard getpeereid(socketDescriptor, &uid, &gid) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            return uid
        },
        peer: { socketDescriptor in
            var token = audit_token_t()
            var length = socklen_t(MemoryLayout<audit_token_t>.size)
            guard getsockopt(socketDescriptor, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &length) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            return PeerToken(audit: token)
        },
        identity: { pid in
            // The same reader the process table is made with, not a second one.
            guard let metadata = try SystemServices.libprocSystem().processMetadata(pid: pid) else {
                throw POSIXError(.ESRCH)
            }
            return metadata.identity
        },
        version: { pid in
            // The task's name port is open to a process of the same user, the
            // hardened runtime included; only the uid check above lets a peer
            // this far.
            var name: mach_port_name_t = 0
            guard task_name_for_pid(mach_task_self_, pid, &name) == KERN_SUCCESS else {
                throw POSIXError(.ESRCH)
            }
            defer { mach_port_deallocate(mach_task_self_, name) }
            var token = audit_token_t()
            var count = mach_msg_type_number_t(
                MemoryLayout<audit_token_t>.size / MemoryLayout<natural_t>.size
            )
            let result = withUnsafeMutablePointer(to: &token) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(name, task_flavor_t(TASK_AUDIT_TOKEN), $0, &count)
                }
            }
            guard result == KERN_SUCCESS else { throw POSIXError(.ESRCH) }
            let current = PeerToken(audit: token)
            guard current.pid == pid else { throw POSIXError(.ESRCH) }
            return current.version
        }
    )
    #else
    /// Linux reads the caller's user from the socket (`SO_PEERCRED`), and who
    /// the process is through a pidfd held while its start is read.
    static let system = PeerCredentials(
        uid: { socketDescriptor in
            var uid: uid_t = 0
            guard saqlume_peer_credentials(socketDescriptor, &uid, nil) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            return uid
        },
        peerIdentity: { try LinuxPeerIdentity.system.identity(for: $0) }
    )
    #endif
}

#if os(Linux)
/// The process on the other end of a socket, on Linux (task 109).
///
/// `SO_PEERPIDFD` (Linux 6.5) hands a pidfd of the very process that
/// connected. Its start is read by pid while the pidfd is held, and the
/// pidfd, still alive after the read, says the pid was not handed on in
/// between: the start is that process's. An older kernel gives only the
/// pid; a pidfd opened on it then pins whoever holds it now, and a holder
/// that started after this reading began cannot be the one that connected.
struct LinuxPeerIdentity: Sendable {
    /// The pid from `SO_PEERCRED`.
    var peerPID: @Sendable (Int32) throws -> Int32
    /// `SO_PEERPIDFD`, or `ENOPROTOOPT` where the kernel has none.
    var peerPidfd: @Sendable (Int32) throws -> Int32
    var openPidfd: @Sendable (Int32) throws -> Int32
    var alive: @Sendable (Int32) -> Bool
    var close: @Sendable (Int32) -> Void
    var identity: @Sendable (Int32) throws -> ProcessIdentity?
    /// Microseconds since 1970, as `ProcessIdentity.startTime` counts them:
    /// from the same boot anchor, or a step of the clock makes every fresh
    /// caller seem to start after the reading began.
    var now: @Sendable () -> UInt64

    static let system = reading(anchor: .shared)

    /// The system's own calls, with the starts and now both counted from
    /// `anchor`.
    static func reading(anchor: BootAnchor) -> LinuxPeerIdentity { LinuxPeerIdentity(
        peerPID: { socketDescriptor in
            var pid: Int32 = 0
            guard saqlume_peer_credentials(socketDescriptor, nil, &pid) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            return pid
        },
        peerPidfd: { socketDescriptor in
            let pidfd = saqlume_peer_pidfd(socketDescriptor)
            guard pidfd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            return pidfd
        },
        openPidfd: { pid in
            let pidfd = saqlume_pidfd_open(pid)
            guard pidfd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            return pidfd
        },
        alive: { saqlume_pidfd_alive($0) == 1 },
        close: { _ = Libc.close($0) },
        identity: { try LinuxProcessSystem(anchor: anchor).processMetadata(pid: $0)?.identity },
        now: { anchor.now() ?? UInt64(max(Date().timeIntervalSince1970, 0) * 1_000_000) }
    ) }

    func identity(for socketDescriptor: Int32) throws -> ProcessIdentity {
        // Taken before anything is read: the fallback's bound.
        let began = now()
        let pid = try peerPID(socketDescriptor)
        guard pid > 0 else { throw POSIXError(.ESRCH) }
        let pidfd: Int32
        var pinnedAtConnect = true
        do {
            pidfd = try peerPidfd(socketDescriptor)
        } catch let error as POSIXError where error.code == .ENOPROTOOPT || error.code == .EINVAL {
            pidfd = try openPidfd(pid)
            pinnedAtConnect = false
        }
        defer { close(pidfd) }
        guard let found = try identity(pid), alive(pidfd) else { throw POSIXError(.ESRCH) }
        if !pinnedAtConnect, found.startTime > began { throw POSIXError(.ESRCH) }
        return found
    }
}
#endif

#if os(macOS)
private extension PeerToken {
    /// The pid and its version sit at fixed places in the token, as
    /// `audit_token_to_pid` and `audit_token_to_pidversion` in libbsm read them.
    init(audit token: audit_token_t) {
        self.init(pid: Int32(bitPattern: token.val.5), version: Int32(bitPattern: token.val.7))
    }
}
#endif
