#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

struct LibprocProcessMetadata: Equatable, Sendable {
    let identity: ProcessIdentity
    let parentPID: Int32
    let basename: String

    /// The controlling terminal, as `ps` names it (`ttys041`), and nothing for a
    /// process without one. What window shows that terminal is not the helper's
    /// to know; this is the one fact that lets the host find out.
    let tty: String?

    /// The leader of the session `tty` belongs to: the process the terminal
    /// was opened with. A terminal closed is the next one's by the same name,
    /// and the leader tells the two apart (task 528).
    let ttyLeader: Int32?

    /// Stopped by a signal and standing until it is let go on: Ctrl+Z in its
    /// terminal, or `kill -STOP`. The kernel says which state, not which
    /// signal.
    let stopped: Bool

    /// The process group, which outlives the parent: a process adopted by
    /// launchd still says which command it came out of.
    let processGroupID: Int32?

    init(
        identity: ProcessIdentity,
        parentPID: Int32,
        basename: String,
        tty: String? = nil,
        ttyLeader: Int32? = nil,
        stopped: Bool = false,
        processGroupID: Int32? = nil
    ) {
        self.identity = identity
        self.parentPID = parentPID
        self.basename = basename
        self.tty = tty
        self.ttyLeader = ttyLeader
        self.stopped = stopped
        self.processGroupID = processGroupID
    }
}

/// The leader of the session `pid` is in, and nothing once it has gone.
func sessionLeader(of pid: Int32) -> Int32? {
    let leader = getsid(pid)
    return leader > 0 ? leader : nil
}

/// The name of a terminal device, as the kernel names it, or nothing when the
/// process has no controlling terminal (`NODEV`) or the device has no name.
func terminalName(device: UInt32) -> String? {
    TerminalNames.shared.name(device: device)
}

/// Terminal names by device, found once.
///
/// `devname` reads `/dev` and `lstat`s its entries until one has the device:
/// asked for every process with a terminal on every cycle, 0.22 s in fifteen
/// of the helper's actor on 2026-11-18 while every route waited. A device
/// number is the same terminal for as long as the machine runs — the pty's
/// minor is its index, `ttys012` — so a name found is kept. A device with no
/// name yet is asked again: its node may not be made yet.
final class TerminalNames: @unchecked Sendable {
    static let shared = TerminalNames()

    /// More terminals than any machine opens at once: past it the table
    /// starts over rather than growing.
    static let capacity = 4096

    private let lookup: @Sendable (UInt32) -> String?
    private let lock = NSLock()
    private var names: [UInt32: String] = [:]

    init(lookup: @escaping @Sendable (UInt32) -> String? = TerminalNames.devname) {
        self.lookup = lookup
    }

    func name(device: UInt32) -> String? {
        guard device != UInt32.max else { return nil }
        if let known = lock.withLock({ names[device] }) { return known }
        guard let found = lookup(device) else { return nil }
        lock.withLock {
            if names.count >= Self.capacity { names.removeAll(keepingCapacity: true) }
            names[device] = found
        }
        return found
    }

    #if os(macOS)
    static func devname(_ device: UInt32) -> String? {
        guard let name = Darwin.devname(dev_t(device), mode_t(S_IFCHR)) else { return nil }
        return String(cString: name)
    }
    #else
    /// Linux numbers its terminals by rule (`tty_nr`): no folder to search.
    static func devname(_ device: UInt32) -> String? {
        linuxTerminalName(device)
    }
    #endif
}

struct LibprocProcessDetails: Equatable, Sendable {
    let executablePath: String?
    let cwd: String?
    let cpuTimeNanoseconds: UInt64
    let residentBytes: UInt64

    init(
        executablePath: String?,
        cwd: String?,
        cpuTimeNanoseconds: UInt64,
        residentBytes: UInt64
    ) {
        self.executablePath = executablePath
        self.cwd = cwd
        self.cpuTimeNanoseconds = cpuTimeNanoseconds
        self.residentBytes = residentBytes
    }
}

enum LibprocProcessError: Error, Equatable, Sendable {
    case operationFailed(operation: String, pid: Int32?, code: Int32)
    case invalidStartTime(pid: Int32)
}

extension LibprocProcessError: DiagnosticallyNameable {
    /// The syscall and its errno, which is what tells a reader whether the code
    /// met a real fault or a process it is simply not allowed to look at. PIDs
    /// and errnos name nothing about the owner or their work.
    var diagnosticReason: String {
        switch self {
        case let .operationFailed(operation, _, code):
            "\(operation) code \(code)"
        case .invalidStartTime:
            "invalid start time"
        }
    }
}

extension LibprocProcessError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case let .operationFailed(operation, pid, code):
            if let pid {
                "The process operation \(operation) failed for PID \(pid) (code \(code))."
            } else {
                "The process operation \(operation) failed (code \(code))."
            }
        case let .invalidStartTime(pid):
            "The process start time is invalid for PID \(pid)."
        }
    }
}

struct MachTimebase: Equatable, Sendable {
    let numerator: UInt64
    let denominator: UInt64

    init(numerator: UInt64, denominator: UInt64) {
        self.numerator = max(numerator, 1)
        self.denominator = max(denominator, 1)
    }

    #if os(macOS)
    static let current: MachTimebase = {
        var info = mach_timebase_info_data_t()
        guard mach_timebase_info(&info) == KERN_SUCCESS, info.denom != 0 else {
            return MachTimebase(numerator: 1, denominator: 1)
        }
        return MachTimebase(
            numerator: UInt64(info.numer),
            denominator: UInt64(info.denom)
        )
    }()
    #else
    /// Linux reads times in nanoseconds already.
    static let current = MachTimebase(numerator: 1, denominator: 1)
    #endif

    func nanoseconds(fromAbsolute ticks: UInt64) -> UInt64 {
        guard numerator != denominator else { return ticks }
        let (whole, overflow) = (ticks / denominator).multipliedReportingOverflow(
            by: numerator
        )
        guard !overflow else { return .max }
        let remainder = ticks % denominator * numerator / denominator
        let (total, totalOverflow) = whole.addingReportingOverflow(remainder)
        return totalOverflow ? .max : total
    }
}

protocol LibprocSystemCalling: Sendable {
    func listProcessIDs() throws -> [Int32]
    func processMetadata(pid: Int32) throws -> LibprocProcessMetadata?
    func processDetails(for metadata: LibprocProcessMetadata) throws -> LibprocProcessDetails?
}

struct LibprocCallResult: Equatable, Sendable {
    let value: Int32
    let errorCode: Int32

    init(value: Int32, errorCode: Int32) {
        self.value = value
        self.errorCode = errorCode
    }
}

#if os(macOS)
protocol DarwinLibprocCalling: Sendable {
    func listAllProcessIDs(
        buffer: UnsafeMutableRawPointer?,
        byteCount: Int32
    ) -> LibprocCallResult
    func processInfo(
        pid: Int32,
        flavor: Int32,
        buffer: UnsafeMutableRawPointer?,
        byteCount: Int32
    ) -> LibprocCallResult
    func processPath(
        pid: Int32,
        buffer: UnsafeMutableRawPointer?,
        byteCount: UInt32
    ) -> LibprocCallResult
}

struct DarwinLibprocCalls: DarwinLibprocCalling {
    init() {}

    func listAllProcessIDs(
        buffer: UnsafeMutableRawPointer?,
        byteCount: Int32
    ) -> LibprocCallResult {
        errno = 0
        let value = proc_listallpids(buffer, byteCount)
        return LibprocCallResult(value: value, errorCode: errno)
    }

    func processInfo(
        pid: Int32,
        flavor: Int32,
        buffer: UnsafeMutableRawPointer?,
        byteCount: Int32
    ) -> LibprocCallResult {
        errno = 0
        let value = proc_pidinfo(pid, flavor, 0, buffer, byteCount)
        return LibprocCallResult(value: value, errorCode: errno)
    }

    func processPath(
        pid: Int32,
        buffer: UnsafeMutableRawPointer?,
        byteCount: UInt32
    ) -> LibprocCallResult {
        errno = 0
        let value = proc_pidpath(pid, buffer, byteCount)
        return LibprocCallResult(value: value, errorCode: errno)
    }
}
#endif

final class LibprocProcessProvider: ProcessProviding, @unchecked Sendable {
    private struct CPUObservation {
        let totalNanoseconds: UInt64
        let sampledAt: Date
    }

    private let lock = NSLock()
    private let system: any LibprocSystemCalling
    private let pathResolver: any ExecutablePathResolving
    private let monitoredUID: uid_t
    let processorCount: Int
    private let now: @Sendable () -> Date
    private var previousCPU: [ProcessIdentity: CPUObservation] = [:]

    init(
        system: any LibprocSystemCalling = SystemServices.libprocSystem(),
        pathResolver: any ExecutablePathResolving = FileSystemExecutablePathResolver(),
        monitoredUID: uid_t = getuid(),
        processorCount: Int = ProcessInfo.processInfo.activeProcessorCount,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.system = system
        self.pathResolver = pathResolver
        self.monitoredUID = monitoredUID
        self.processorCount = max(processorCount, 1)
        self.now = now
    }

    func snapshot() throws -> [ProcessSnapshot] {
        try lock.withLock {
            let sampledAt = now()
            let processIDs = try system.listProcessIDs()
            var snapshots: [ProcessSnapshot] = []
            var nextCPU: [ProcessIdentity: CPUObservation] = [:]

            for pid in processIDs.sorted() {
                guard let metadata = try system.processMetadata(pid: pid),
                      metadata.identity.pid == pid,
                      metadata.identity.uid == monitoredUID,
                      let details = try system.processDetails(for: metadata) else {
                    continue
                }

                let cpuPercent = normalizedCPUPercent(
                    currentNanoseconds: details.cpuTimeNanoseconds,
                    previous: previousCPU[metadata.identity],
                    sampledAt: sampledAt
                )
                let resolvedPath = details.executablePath.flatMap {
                    pathResolver.resolveExecutablePath($0)
                }
                snapshots.append(ProcessSnapshot(
                    identity: metadata.identity,
                    parentPID: metadata.parentPID,
                    resolvedExecutablePath: resolvedPath,
                    cwd: details.cwd,
                    cpuPercent: cpuPercent,
                    residentBytes: details.residentBytes,
                    basename: metadata.basename,
                    tty: metadata.tty,
                    ttyLeader: metadata.ttyLeader,
                    stopped: metadata.stopped,
                    processGroupID: metadata.processGroupID
                ))
                nextCPU[metadata.identity] = CPUObservation(
                    totalNanoseconds: details.cpuTimeNanoseconds,
                    sampledAt: sampledAt
                )
            }

            previousCPU = nextCPU
            return snapshots
        }
    }

    private func normalizedCPUPercent(
        currentNanoseconds: UInt64,
        previous: CPUObservation?,
        sampledAt: Date
    ) -> MachineCPUShare {
        guard let previous,
              currentNanoseconds >= previous.totalNanoseconds else {
            return MachineCPUShare(percent: 0)
        }
        let elapsed = sampledAt.timeIntervalSince(previous.sampledAt)
        guard elapsed > 0, elapsed.isFinite else { return MachineCPUShare(percent: 0) }
        let consumed = Double(currentNanoseconds - previous.totalNanoseconds) / 1_000_000_000
        // Consumed seconds over elapsed seconds is fully busy cores; the machine share
        // needs the core count, and the type will not let the two be confused.
        let cores = CoreEquivalents(cores: consumed / elapsed)
        guard cores.cores.isFinite else { return MachineCPUShare(percent: 0) }
        let share = MachineCPUShare(cores: cores, processorCount: processorCount)
        return MachineCPUShare(percent: min(max(share.percent, 0), 100))
    }
}

#if os(macOS)
struct DarwinLibprocSystem: LibprocSystemCalling {
    private let calls: any DarwinLibprocCalling
    private let timebase: MachTimebase

    init(
        calls: any DarwinLibprocCalling = DarwinLibprocCalls(),
        timebase: MachTimebase = .current
    ) {
        self.calls = calls
        self.timebase = timebase
    }

    func listProcessIDs() throws -> [Int32] {
        // A failure comes as 0 with `errno`, not only as a negative count
        // (libproc.c): no machine runs no process, and an empty list read as
        // a snapshot would leave every holder dead to the cycle (the third
        // review of task 179).
        let estimate = calls.listAllProcessIDs(buffer: nil, byteCount: 0)
        guard estimate.value > 0 else {
            throw operationError(
                "proc_listallpids",
                pid: nil,
                errorCode: estimate.errorCode
            )
        }

        var capacity = max(Int(estimate.value) + 64, 128)
        for _ in 0..<3 {
            var processIDs = Array(repeating: Int32(0), count: capacity)
            let result = processIDs.withUnsafeMutableBytes { buffer in
                calls.listAllProcessIDs(
                    buffer: buffer.baseAddress,
                    byteCount: Int32(buffer.count)
                )
            }
            guard result.value > 0 else {
                throw operationError(
                    "proc_listallpids",
                    pid: nil,
                    errorCode: result.errorCode
                )
            }
            if result.value < capacity {
                return Array(processIDs.prefix(Int(result.value))).filter { $0 > 0 }
            }
            capacity *= 2
        }

        throw LibprocProcessError.operationFailed(
            operation: "proc_listallpids",
            pid: nil,
            code: EOVERFLOW
        )
    }

    func processMetadata(pid: Int32) throws -> LibprocProcessMetadata? {
        var info = proc_bsdinfo()
        let expectedSize = MemoryLayout<proc_bsdinfo>.size
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            calls.processInfo(
                pid: pid,
                flavor: PROC_PIDTBSDINFO,
                buffer: pointer,
                byteCount: Int32(expectedSize)
            )
        }
        guard result.value == expectedSize else {
            if result.value <= 0,
               isDisappearance(errorCode: result.errorCode)
                   || isForeignProcess(errorCode: result.errorCode) {
                return nil
            }
            throw LibprocProcessError.operationFailed(
                operation: "proc_pidinfo(PROC_PIDTBSDINFO)",
                pid: pid,
                code: result.value > 0 ? EIO : normalizedErrorCode(result.errorCode)
            )
        }

        let (seconds, secondsOverflow) = info.pbi_start_tvsec.multipliedReportingOverflow(
            by: 1_000_000
        )
        let (startTime, microsecondsOverflow) = seconds.addingReportingOverflow(
            info.pbi_start_tvusec
        )
        guard !secondsOverflow, !microsecondsOverflow else {
            throw LibprocProcessError.invalidStartTime(pid: pid)
        }

        var name = info.pbi_name
        var command = info.pbi_comm
        let registeredName = decodeFixedCString(&name)
        let basename = registeredName.isEmpty ? decodeFixedCString(&command) : registeredName
        // Told together or not at all: a process that has gone since has no
        // leader to ask of, and its terminal's name alone may be another's.
        let named = terminalName(device: info.e_tdev)
        let leader = named == nil ? nil : sessionLeader(of: pid)
        let tty = leader == nil ? nil : named
        return LibprocProcessMetadata(
            identity: ProcessIdentity(pid: pid, startTime: startTime, uid: info.pbi_uid),
            parentPID: Int32(bitPattern: info.pbi_ppid),
            basename: basename,
            tty: tty,
            ttyLeader: leader,
            stopped: info.pbi_status == UInt32(SSTOP),
            processGroupID: Int32(bitPattern: info.pbi_pgid)
        )
    }

    func processDetails(
        for metadata: LibprocProcessMetadata
    ) throws -> LibprocProcessDetails? {
        let pid = metadata.identity.pid
        var taskInfo = proc_taskinfo()
        let expectedSize = MemoryLayout<proc_taskinfo>.size
        let result = withUnsafeMutablePointer(to: &taskInfo) { pointer in
            calls.processInfo(
                pid: pid,
                flavor: PROC_PIDTASKINFO,
                buffer: pointer,
                byteCount: Int32(expectedSize)
            )
        }
        guard result.value == expectedSize else {
            if result.value <= 0, isDisappearance(errorCode: result.errorCode) {
                return nil
            }
            throw LibprocProcessError.operationFailed(
                operation: "proc_pidinfo(PROC_PIDTASKINFO)",
                pid: pid,
                code: result.value > 0 ? EIO : normalizedErrorCode(result.errorCode)
            )
        }

        // A live process whose binary was deleted answers ENOENT here while it keeps
        // running, so an unavailable path must not remove it from the scan. The
        // identity confirmation below is what decides whether the process is gone.
        let executablePath = try readExecutablePath(pid: pid)
        let cwd = try readCurrentDirectory(pid: pid)
        guard let confirmed = try processMetadata(pid: pid), confirmed == metadata else {
            return nil
        }

        let (cpuTime, overflow) = taskInfo.pti_total_user.addingReportingOverflow(
            taskInfo.pti_total_system
        )
        return LibprocProcessDetails(
            executablePath: executablePath,
            cwd: cwd,
            cpuTimeNanoseconds: timebase.nanoseconds(
                fromAbsolute: overflow ? UInt64.max : cpuTime
            ),
            residentBytes: taskInfo.pti_resident_size
        )
    }

    private func readExecutablePath(pid: Int32) throws -> String? {
        var buffer = Array(repeating: CChar(0), count: 4_096)
        let result = buffer.withUnsafeMutableBytes { rawBuffer in
            calls.processPath(
                pid: pid,
                buffer: rawBuffer.baseAddress,
                byteCount: UInt32(rawBuffer.count)
            )
        }
        guard result.value > 0, result.value < buffer.count else {
            if result.value <= 0, Self.isPathUnavailable(errorCode: result.errorCode) {
                return nil
            }
            throw LibprocProcessError.operationFailed(
                operation: "proc_pidpath",
                pid: pid,
                code: result.value > 0 ? EIO : normalizedErrorCode(result.errorCode)
            )
        }
        return buffer.withUnsafeBufferPointer { pointer in
            guard let baseAddress = pointer.baseAddress else { return nil }
            return String(cString: baseAddress)
        }
    }

    private func readCurrentDirectory(pid: Int32) throws -> String? {
        var vnodeInfo = proc_vnodepathinfo()
        let expectedSize = MemoryLayout<proc_vnodepathinfo>.size
        let result = withUnsafeMutablePointer(to: &vnodeInfo) { pointer in
            calls.processInfo(
                pid: pid,
                flavor: PROC_PIDVNODEPATHINFO,
                buffer: pointer,
                byteCount: Int32(expectedSize)
            )
        }
        guard result.value == expectedSize else {
            if result.value <= 0, isDisappearance(errorCode: result.errorCode) {
                return nil
            }
            throw LibprocProcessError.operationFailed(
                operation: "proc_pidinfo(PROC_PIDVNODEPATHINFO)",
                pid: pid,
                code: result.value > 0 ? EIO : normalizedErrorCode(result.errorCode)
            )
        }
        var path = vnodeInfo.pvi_cdir.vip_path
        let cwd = decodeFixedCString(&path)
        return cwd.isEmpty ? nil : cwd
    }

    private func isDisappearance(errorCode: Int32) -> Bool {
        errorCode == 0 || errorCode == ESRCH || errorCode == ENOENT
    }

    /// `EPERM` at this boundary names a process owned by another user, which is
    /// the ordinary answer for a large part of the process table: the helper
    /// runs without root and watches one uid. Treating it as a hard error made
    /// a single system process abort the whole scan, so no scan ever finished.
    private func isForeignProcess(errorCode: Int32) -> Bool {
        errorCode == EPERM
    }

    /// `ENOENT` from `proc_pidpath` names a missing executable file, not a missing
    /// process: a process outlives the deletion of its own binary, which happens
    /// whenever an update removes the version directory an agent is running from.
    static func isPathUnavailable(errorCode: Int32) -> Bool {
        errorCode == 0 || errorCode == ESRCH || errorCode == ENOENT
    }

    private func normalizedErrorCode(_ errorCode: Int32) -> Int32 {
        errorCode == 0 ? EIO : errorCode
    }

    private func operationError(
        _ operation: String,
        pid: Int32?,
        errorCode: Int32
    ) -> LibprocProcessError {
        LibprocProcessError.operationFailed(
            operation: operation,
            pid: pid,
            code: normalizedErrorCode(errorCode)
        )
    }
}

private func decodeFixedCString<Value>(_ value: inout Value) -> String {
    withUnsafeBytes(of: &value) { bytes in
        let characters = bytes.prefix { $0 != 0 }
        return String(decoding: characters, as: UTF8.self)
    }
}
#endif
