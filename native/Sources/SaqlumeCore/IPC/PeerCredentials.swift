#if canImport(Darwin)
import Darwin
#else
import Glibc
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
    private let resolvePeer: @Sendable (Int32) throws -> PeerToken
    private let resolveIdentity: @Sendable (Int32) throws -> ProcessIdentity
    private let resolveVersion: @Sendable (Int32) throws -> Int32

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
        self.resolvePeer = resolvePeer
        self.resolveIdentity = resolveIdentity
        self.resolveVersion = resolveVersion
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
    func identity(for socketDescriptor: Int32) throws -> ProcessIdentity {
        let peer = try resolvePeer(socketDescriptor)
        let identity = try resolveIdentity(peer.pid)
        guard try resolveVersion(peer.pid) == peer.version else {
            throw POSIXError(.ESRCH)
        }
        return identity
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
    /// Linux reads the caller's user from the socket (`SO_PEERCRED`); who the
    /// process is stays unread until task 109, so every caller is
    /// `RequestContext.unknown` rather than one taken for checked.
    static let system = PeerCredentials(
        uid: { socketDescriptor in
            var uid: uid_t = 0
            guard saqlume_peer_credentials(socketDescriptor, &uid, nil) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            return uid
        }
    )
    #endif
}

#if os(macOS)
private extension PeerToken {
    /// The pid and its version sit at fixed places in the token, as
    /// `audit_token_to_pid` and `audit_token_to_pidversion` in libbsm read them.
    init(audit token: audit_token_t) {
        self.init(pid: Int32(bitPattern: token.val.5), version: Int32(bitPattern: token.val.7))
    }
}
#endif
