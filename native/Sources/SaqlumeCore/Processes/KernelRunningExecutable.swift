#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// What the kernel still holds of a process whose executable has left the disk:
/// the path it was started from and the signature checked when it started.
struct RunningExecutable: Equatable, Sendable {
    let path: String
    let provenance: ExecutableProvenance

    init(path: String, provenance: ExecutableProvenance) {
        self.path = path
        self.provenance = provenance
    }

    init(path: String, signature: ExecutableSignature) {
        self.init(path: path, provenance: .signed(signature))
    }
}

/// Asked only of a process the provider found no path for. See
/// `AgentRecognizer.recognitionOfAMissingExecutable`.
protocol RunningExecutableInspecting: Sendable {
    func executable(of identity: ProcessIdentity) -> RunningExecutable?
}

/// Reads the launch path out of `KERN_PROCARGS2` and the signature out of
/// `csops`, for a process whose file was deleted under it.
///
/// Claude Code updates itself into a new version file and deletes the old one
/// while sessions still run from it. `proc_pidpath` then answers nothing, the
/// file cannot be validated, and a session the owner was working in went
/// unseen: TT-2375 on 2026-10-19, running 2.1.300 with only 2.1.301 to 2.1.303
/// left on disk, stood in the panel as unloaded. The tracker keeps a session it
/// had already proved, but a helper started after the update had proved none.
///
/// The kernel's word is weaker than the file's. `CS_VALID` says the pages that
/// run are the pages the signature hashed, and the team and identifier are the
/// ones that signature names, but no certificate chain is checked here: a
/// signature made on this machine with a certificate of its own could name any
/// team. An ad-hoc or linker signature, which is what a lookalike built here
/// carries, is refused, and only a process whose file is gone is asked at all.
struct KernelRunningExecutableInspector: RunningExecutableInspecting {
    init() {}

    func executable(of identity: ProcessIdentity) -> RunningExecutable? {
        #if os(Linux)
        return Self.linuxExecutable(of: identity, proc: ProcFileSystem())
        #else
        let pid = identity.pid
        guard let path = DarwinEphemeralArgumentReader.processArguments(pid: pid)
            .flatMap(Self.executablePath(in:)),
            let status = Self.status(pid: pid),
            Self.isTrusted(status: status),
            let identifier = Self.blobString(pid: pid, operation: Self.identityOperation),
            let team = Self.blobString(pid: pid, operation: Self.teamOperation),
            // Everything above was read from whatever holds that PID now. Only a
            // process that still has the start time asked for can have been
            // that process.
            let metadata = try? SystemServices.libprocSystem().processMetadata(pid: pid),
            metadata.identity == identity else {
            return nil
        }
        return RunningExecutable(
            path: path,
            signature: ExecutableSignature(identifier: identifier, teamIdentifier: team)
        )
        #endif
    }

    #if os(Linux)
    /// `/proc/<pid>/exe` still opens the deleted file: its owner and mode are
    /// asked of it as of any other, and the path it was run from is the
    /// link's target without the kernel's « (deleted)».
    static func linuxExecutable(of identity: ProcessIdentity, proc: ProcFileSystem) -> RunningExecutable? {
        let pid = identity.pid
        guard let target = proc.link("\(pid)/exe").target else { return nil }
        let marker = " (deleted)"
        let path = target.hasSuffix(marker) ? String(target.dropLast(marker.count)) : target
        var status = stat()
        guard path.hasPrefix("/"),
              stat(proc.path("\(pid)/exe"), &status) == 0,
              LinuxFileTrust.trusts(status, owner: geteuid()),
              let metadata = try? LinuxProcessSystem(proc: proc).processMetadata(pid: pid),
              metadata.identity == identity
        else { return nil }
        return RunningExecutable(path: path, provenance: .trustedFile)
    }
    #endif

    /// The path `KERN_PROCARGS2` carries after `argc`: the one the process was
    /// started from, kept by the kernel whatever became of the file.
    static func executablePath(in buffer: [UInt8]) -> String? {
        let start = MemoryLayout<Int32>.size
        guard buffer.count > start else { return nil }
        var end = start
        while end < buffer.count, buffer[end] != 0 { end += 1 }
        guard end > start else { return nil }
        let path = String(decoding: buffer[start..<end], as: UTF8.self)
        return path.hasPrefix("/") ? path : nil
    }

    /// Valid and signed with a real signature: neither ad-hoc nor made by the
    /// linker. Values from `<kern/cs_blobs.h>`.
    static func isTrusted(status: UInt32) -> Bool {
        let valid: UInt32 = 0x0000_0001
        let adhoc: UInt32 = 0x0000_0002
        let linkerSigned: UInt32 = 0x0002_0000
        let signed: UInt32 = 0x2000_0000
        return status & valid != 0 && status & signed != 0
            && status & (adhoc | linkerSigned) == 0
    }

    private static let statusOperation: UInt32 = 0
    private static let identityOperation: UInt32 = 11
    private static let teamOperation: UInt32 = 14

    private static func status(pid: pid_t) -> UInt32? {
        #if os(Linux)
        // No code signatures on Linux: nothing is trusted (task 109).
        return nil
        #else
        var status: UInt32 = 0
        guard csops(pid, statusOperation, &status, MemoryLayout<UInt32>.size) == 0 else {
            return nil
        }
        return status
        #endif
    }

    /// `CS_OPS_IDENTITY` and `CS_OPS_TEAMID` answer a blob: a magic and a
    /// big-endian length, eight bytes, then the string with its zero.
    private static func blobString(pid: pid_t, operation: UInt32) -> String? {
        #if os(Linux)
        return nil
        #else
        var buffer = [UInt8](repeating: 0, count: 1_024)
        guard csops(pid, operation, &buffer, buffer.count) == 0 else { return nil }
        let length = buffer[4..<8].reduce(0) { $0 << 8 | Int($1) }
        guard length > 8, length <= buffer.count else { return nil }
        let body = buffer[8..<length]
        let text = String(decoding: body.prefix { $0 != 0 }, as: UTF8.self)
        return text.isEmpty ? nil : text
        #endif
    }
}

#if os(macOS)
@_silgen_name("csops")
private func csops(
    _ pid: pid_t,
    _ operation: UInt32,
    _ buffer: UnsafeMutableRawPointer?,
    _ size: Int
) -> Int32
#endif
