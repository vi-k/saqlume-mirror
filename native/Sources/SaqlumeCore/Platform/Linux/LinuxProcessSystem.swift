#if os(Linux)
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import SystemLibC

/// The process table from `/proc` (task 109): what libproc gives on macOS.
///
/// A process that ends while it is read is «no such process», as `ESRCH`
/// is at libproc: its files vanish between two reads, and a half-read one
/// is not taken for another.
struct LinuxProcessSystem: LibprocSystemCalling {
    let proc: ProcFileSystem
    let anchor: BootAnchor
    let pageSize: UInt64

    init(proc: ProcFileSystem = ProcFileSystem(), anchor: BootAnchor = .shared) {
        self.proc = proc
        self.anchor = anchor
        let size = sysconf(Int32(_SC_PAGESIZE))
        pageSize = size > 0 ? UInt64(size) : 4096
    }

    func listProcessIDs() throws -> [Int32] {
        // No machine runs no process: an empty table read as one would leave
        // every holder dead to the cycle, as on macOS.
        guard let pids = proc.processIDs(), !pids.isEmpty else {
            throw LibprocProcessError.operationFailed(operation: "readdir(/proc)", pid: nil, code: Libc.errno == 0 ? EIO : Libc.errno)
        }
        return pids
    }

    func processMetadata(pid: Int32) throws -> LibprocProcessMetadata? {
        guard let stat = proc.stat(of: pid), let uid = proc.effectiveUID(of: pid) else { return nil }
        guard let startTime = anchor.startTime(ticks: stat.startTicks) else {
            throw LibprocProcessError.invalidStartTime(pid: pid)
        }
        return LibprocProcessMetadata(
            identity: ProcessIdentity(pid: pid, startTime: startTime, uid: uid),
            parentPID: stat.parentPID,
            basename: linuxProcessName(comm: stat.name, arguments: proc.arguments(of: pid)),
            tty: linuxTerminalName(stat.terminal),
            ttyLeader: stat.terminal == 0 ? nil : stat.sessionLeader,
            stopped: stat.stopped,
            processGroupID: stat.processGroupID
        )
    }

    func processDetails(for metadata: LibprocProcessMetadata) throws -> LibprocProcessDetails? {
        let pid = metadata.identity.pid
        guard let stat = proc.stat(of: pid) else { return nil }
        // Another user's process: its links are closed, and the table holds it
        // with no details, as libproc does.
        let executable = proc.link("\(pid)/exe")
        guard executable.error != EACCES, executable.error != EPERM else { return nil }
        let cwd = proc.link("\(pid)/cwd").target
        let resident = proc.text("\(pid)/statm").flatMap { text -> UInt64? in
            let fields = text.split(separator: " ")
            return fields.count >= 2 ? UInt64(fields[1]).map { $0 * pageSize } : nil
        }
        guard let confirmed = try processMetadata(pid: pid), confirmed == metadata else { return nil }
        let ticks = stat.userTicks &+ stat.systemTicks
        let (nanoseconds, overflow) = ticks.multipliedReportingOverflow(by: 1_000_000_000 / linuxClockTicks)
        return LibprocProcessDetails(
            executablePath: executable.target.flatMap(Self.livePath),
            cwd: cwd,
            cpuTimeNanoseconds: overflow ? UInt64.max : nanoseconds,
            residentBytes: resident ?? 0
        )
    }

    /// The executable's path; nil for a file deleted since the process
    /// started (` (deleted)` after the path), as `proc_pidpath` answers on
    /// macOS while the process runs on.
    static func livePath(_ target: String) -> String? {
        target.hasSuffix(" (deleted)") ? nil : target
    }
}

/// The process's own time and its reaped children's (`stat` 14–17), and what
/// its threads waited for a core (`schedstat`).
struct LinuxRunTimes: RunTimeReading {
    var proc = ProcFileSystem()
    var system = LinuxProcessSystem()

    func times(of identity: ProcessIdentity) -> RunTimes? {
        guard let stat = proc.stat(of: identity.pid),
              let metadata = try? system.processMetadata(pid: identity.pid), metadata.identity == identity
        else { return nil }
        let ticks = Double(linuxClockTicks)
        return RunTimes(
            own: Double(stat.userTicks &+ stat.systemTicks) / ticks,
            reaped: Double(stat.reapedUserTicks &+ stat.reapedSystemTicks) / ticks,
            waiting: Double(proc.waitedNanoseconds(of: identity.pid)) / 1_000_000_000,
            privateBytes: proc.text("\(identity.pid)/statm").map { Self.privatePages($0) * system.pageSize } ?? 0)
    }

    /// `resident - shared` of a `statm` line, in pages: what is mapped from
    /// files and shared memory is every process's that maps it.
    static func privatePages(_ statm: String) -> UInt64 {
        let fields = statm.split(separator: " ")
        guard fields.count >= 3, let resident = UInt64(fields[1]), let shared = UInt64(fields[2]) else { return 0 }
        return resident > shared ? resident - shared : 0
    }
}

/// The files a process holds open: `stat` through each `/proc/<pid>/fd/N`.
struct LinuxOpenFileIDs: OpenFileIDReading {
    var proc = ProcFileSystem()
    var system = LinuxProcessSystem()

    func fileIDs(of identity: ProcessIdentity) -> Set<LoadFileID> {
        let folder = "\(identity.pid)/fd"
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: proc.path(folder)) else { return [] }
        var found: Set<LoadFileID> = []
        for name in names {
            var info = stat()
            guard fstatat(AT_FDCWD, proc.path("\(folder)/\(name)"), &info, 0) == 0,
                  info.st_mode & S_IFMT == S_IFREG
            else { continue }
            found.insert(LoadFileID(info))
        }
        guard let metadata = try? system.processMetadata(pid: identity.pid), metadata.identity == identity
        else { return [] }
        return found
    }
}

/// A process's TCP sockets: the inodes of its `socket:[N]` descriptors
/// against `/proc/net/tcp` and `tcp6`.
struct LinuxLocalConnections: LocalConnectionReading {
    var proc = ProcFileSystem()
    var system = LinuxProcessSystem()

    func connections(of identity: ProcessIdentity) -> LocalConnections {
        let folder = "\(identity.pid)/fd"
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: proc.path(folder)) else {
            return LocalConnections()
        }
        var sockets: Set<UInt64> = []
        for name in names {
            guard let target = proc.link("\(folder)/\(name)").target,
                  target.hasPrefix("socket:["), target.hasSuffix("]"),
                  let inode = UInt64(target.dropFirst(8).dropLast())
            else { continue }
            sockets.insert(inode)
        }
        var found = LocalConnections()
        if !sockets.isEmpty {
            for table in ["net/tcp", "net/tcp6"] {
                guard let text = proc.text("\(identity.pid)/\(table)") ?? proc.text(table) else { continue }
                for line in text.split(separator: "\n").dropFirst() {
                    guard let entry = TCPEntry(line), sockets.contains(entry.inode) else { continue }
                    switch entry.state {
                    case 0x0A:
                        found.listening.insert(entry.localPort)
                    case 0x01 where entry.localOnLoopback && entry.remoteOnLoopback:
                        found.links.insert(.init(local: entry.localPort, remote: entry.remotePort))
                    default:
                        continue
                    }
                }
            }
        }
        guard let metadata = try? system.processMetadata(pid: identity.pid), metadata.identity == identity
        else { return LocalConnections() }
        return found
    }

    /// A line of `/proc/net/tcp` or `tcp6`: `sl local remote st … inode`.
    struct TCPEntry: Equatable {
        let localPort: UInt16
        let remotePort: UInt16
        let localOnLoopback: Bool
        let remoteOnLoopback: Bool
        let state: UInt8
        let inode: UInt64

        init?(_ line: Substring) {
            let fields = line.split(separator: " ", omittingEmptySubsequences: true)
            guard fields.count >= 10,
                  let local = Self.address(fields[1]), let remote = Self.address(fields[2]),
                  let state = UInt8(fields[3], radix: 16), let inode = UInt64(fields[9])
            else { return nil }
            localPort = local.port
            remotePort = remote.port
            localOnLoopback = local.loopback
            remoteOnLoopback = remote.loopback
            self.state = state
            self.inode = inode
        }

        /// `0100007F:1F90`: the address as the kernel's words in host order,
        /// then the port in hex.
        static func address(_ field: Substring) -> (port: UInt16, loopback: Bool)? {
            let parts = field.split(separator: ":")
            guard parts.count == 2, let port = UInt16(parts[1], radix: 16) else { return nil }
            let hex = parts[0]
            var bytes: [UInt8] = []
            var index = hex.startIndex
            while index < hex.endIndex {
                let next = hex.index(index, offsetBy: 8, limitedBy: hex.endIndex) ?? hex.endIndex
                guard let word = UInt32(hex[index..<next], radix: 16) else { return nil }
                // Each 32-bit word is printed as the host holds it: little-endian.
                bytes += [UInt8(word & 0xff), UInt8((word >> 8) & 0xff), UInt8((word >> 16) & 0xff), UInt8(word >> 24)]
                index = next
            }
            switch bytes.count {
            case 4:
                return (port, bytes[0] == 127)
            case 16:
                let zeros = bytes[0..<10].allSatisfy { $0 == 0 }
                let mapped = zeros && bytes[10] == 0xff && bytes[11] == 0xff && bytes[12] == 127
                let loopback = bytes[0..<15].allSatisfy { $0 == 0 } && bytes[15] == 1
                return (port, mapped || loopback)
            default:
                return nil
            }
        }
    }
}

/// Every process of the machine, every user's (task 109): `ps` prints
/// another shape on Linux, and busybox's prints none of it. `/proc` shows
/// another user's `stat`, `status` and `statm`; its `exe` is closed, so its
/// program is `comm`.
struct LinuxSystemProcessListing: SystemProcessListing {
    var proc = ProcFileSystem()
    var anchor = BootAnchor.shared

    func list() throws -> String {
        throw SystemProcessError.couldNotRun
    }

    func samples() throws -> [SystemProcessSample] {
        guard let pids = proc.processIDs(), !pids.isEmpty else { throw SystemProcessError.couldNotRun }
        let pageSize = UInt64(max(sysconf(Int32(_SC_PAGESIZE)), 1))
        return pids.compactMap { pid in
            guard let stat = proc.stat(of: pid), let uid = proc.effectiveUID(of: pid),
                  let start = anchor.startTime(ticks: stat.startTicks)
            else { return nil }
            let program = proc.link("\(pid)/exe").target.flatMap(LinuxProcessSystem.livePath) ?? stat.name
            let resident = proc.text("\(pid)/statm").flatMap { text -> UInt64? in
                let fields = text.split(separator: " ")
                return fields.count >= 2 ? UInt64(fields[1]).map { $0 * pageSize } : nil
            }
            let ticks = stat.userTicks &+ stat.systemTicks
            return SystemProcessSample(
                pid: pid, parentPID: stat.parentPID, uid: uid,
                startedAt: Date(timeIntervalSince1970: TimeInterval(start / 1_000_000)),
                programPath: program,
                cpuTimeNanoseconds: ticks.multipliedReportingOverflow(by: 1_000_000_000 / linuxClockTicks).partialValue,
                residentBytes: resident ?? 0)
        }
    }
}

/// A process's start, of any user's process: `stat` is readable by all.
struct LinuxProcessStarts: ProcessStartReading {
    var proc = ProcFileSystem()
    var anchor = BootAnchor.shared

    func startTime(of pid: Int32) -> ProcessStart? {
        guard let stat = proc.stat(of: pid), let micro = anchor.startTime(ticks: stat.startTicks) else { return nil }
        return ProcessStart(seconds: Int(micro / 1_000_000), microseconds: Int(micro % 1_000_000))
    }
}
#endif
