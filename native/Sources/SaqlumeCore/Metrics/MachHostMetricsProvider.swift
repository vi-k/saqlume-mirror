#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

#if os(macOS)
final class MachHostMetricsProvider: @unchecked Sendable {
    private let lock = NSLock()
    private let readCounters: @Sendable () throws -> RawHostCounters
    private var storedPrevious: RawHostCounters?

    public convenience init() {
        let reader = MachHostMetricsReader()
        self.init(readCounters: reader.read)
    }

    init(readCounters: @escaping @Sendable () throws -> RawHostCounters) {
        self.readCounters = readCounters
    }

    func sample(previous: RawHostCounters?) throws -> HostSample {
        try lock.withLock {
            let current = try readCounters()
            let baseline = previous ?? storedPrevious
            let provider = HostMetricsProvider(readCounters: { current })
            let sample = try provider.sample(previous: baseline)
            storedPrevious = current
            return sample
        }
    }
}

struct MachCPUCounters: Sendable {
    let user: UInt64
    let system: UInt64
    let nice: UInt64
    let idle: UInt64
}

struct MachMemoryCounters: Sendable {
    let free: UInt64
    let active: UInt64
    let inactive: UInt64
    let wired: UInt64
    let compressed: UInt64
    let swapOuts: UInt64
}

protocol MachHostSystemCalling: Sendable {
    func acquireHostPort() throws -> mach_port_t
    func releaseHostPort(_ port: mach_port_t)
    func readCPU(hostPort: mach_port_t) throws -> MachCPUCounters
    func readMemory(hostPort: mach_port_t) throws -> MachMemoryCounters
    func readPageSize(hostPort: mach_port_t) throws -> UInt64
}

/// Internal rather than private so the real boundary can be exercised: a double
/// cannot express a wrong page-size unit or the wrong struct variant, which are the
/// mistakes this code can actually make.
struct DarwinMachHostSystemCalls: MachHostSystemCalling {
    func acquireHostPort() throws -> mach_port_t {
        let port = mach_host_self()
        guard port != MACH_PORT_NULL else {
            throw HostMetricsError.systemCallFailed("mach_host_self", KERN_INVALID_NAME)
        }
        return port
    }

    func releaseHostPort(_ port: mach_port_t) {
        mach_port_deallocate(mach_task_self_, port)
    }

    func readCPU(hostPort: mach_port_t) throws -> MachCPUCounters {
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size
        )
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(hostPort, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else {
            throw HostMetricsError.systemCallFailed("host_statistics", result)
        }
        return MachCPUCounters(
            user: UInt64(info.cpu_ticks.0),
            system: UInt64(info.cpu_ticks.1),
            nice: UInt64(info.cpu_ticks.3),
            idle: UInt64(info.cpu_ticks.2)
        )
    }

    func readMemory(hostPort: mach_port_t) throws -> MachMemoryCounters {
        var info = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size
        )
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(hostPort, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else {
            throw HostMetricsError.systemCallFailed("host_statistics64", result)
        }
        return MachMemoryCounters(
            free: UInt64(info.free_count),
            active: UInt64(info.active_count),
            inactive: UInt64(info.inactive_count),
            wired: UInt64(info.wire_count),
            compressed: UInt64(info.compressor_page_count),
            swapOuts: info.swapouts
        )
    }

    func readPageSize(hostPort: mach_port_t) throws -> UInt64 {
        var pageSize: vm_size_t = 0
        let result = host_page_size(hostPort, &pageSize)
        guard result == KERN_SUCCESS else {
            throw HostMetricsError.systemCallFailed("host_page_size", result)
        }
        return UInt64(pageSize)
    }
}

final class MachHostMetricsReader: @unchecked Sendable {
    private let system: any MachHostSystemCalling
    private let capturedAt: @Sendable () -> Date
    private let memoryTotalBytes: @Sendable () -> UInt64
    private let memoryFreePercent: @Sendable () -> Int?
    private let memoryPressure: @Sendable () -> MemoryPressureLevel
    private let thermalState: @Sendable () -> ThermalLevel
    private let diskSpace: @Sendable () throws -> DiskSpace
    private let userProcessCount: @Sendable () throws -> Int

    convenience init() {
        let thermalMonitor = ThermalMonitor()
        let pressureMonitor = MemoryPressureMonitor()
        let diskMonitor = DiskMonitor()
        self.init(
            system: DarwinMachHostSystemCalls(),
            capturedAt: Date.init,
            memoryTotalBytes: { ProcessInfo.processInfo.physicalMemory },
            memoryFreePercent: Self.readMemoryFreePercent,
            memoryPressure: pressureMonitor.currentLevel,
            thermalState: thermalMonitor.currentState,
            diskSpace: diskMonitor.currentSpace,
            userProcessCount: Self.readLiveUserProcessCount
        )
    }

    init(
        system: any MachHostSystemCalling,
        capturedAt: @escaping @Sendable () -> Date,
        memoryTotalBytes: @escaping @Sendable () -> UInt64,
        memoryFreePercent: @escaping @Sendable () -> Int? = { nil },
        memoryPressure: @escaping @Sendable () -> MemoryPressureLevel,
        thermalState: @escaping @Sendable () -> ThermalLevel,
        diskSpace: @escaping @Sendable () throws -> DiskSpace,
        userProcessCount: @escaping @Sendable () throws -> Int
    ) {
        self.system = system
        self.capturedAt = capturedAt
        self.memoryTotalBytes = memoryTotalBytes
        self.memoryFreePercent = memoryFreePercent
        self.memoryPressure = memoryPressure
        self.thermalState = thermalState
        self.diskSpace = diskSpace
        self.userProcessCount = userProcessCount
    }

    func read() throws -> RawHostCounters {
        let hostPort = try system.acquireHostPort()
        defer { system.releaseHostPort(hostPort) }

        let cpu = try system.readCPU(hostPort: hostPort)
        let memory = try system.readMemory(hostPort: hostPort)
        let pageSize = try system.readPageSize(hostPort: hostPort)
        let disk = try diskSpace()
        let total = memoryTotalBytes()

        return RawHostCounters(
            capturedAt: capturedAt(),
            cpuUserTicks: cpu.user,
            cpuSystemTicks: cpu.system,
            cpuNiceTicks: cpu.nice,
            cpuIdleTicks: cpu.idle,
            pageSizeBytes: pageSize,
            freePages: memory.free,
            activePages: memory.active,
            inactivePages: memory.inactive,
            wiredPages: memory.wired,
            compressedPages: memory.compressed,
            swapOutPages: memory.swapOuts,
            memoryTotalBytes: total,
            memoryAvailableBytes: memoryFreePercent().flatMap { (0...100).contains($0) ? total / 100 * UInt64($0) : nil },
            memoryPressure: memoryPressure(),
            thermalState: thermalState(),
            diskFreeBytes: disk.freeBytes,
            diskTotalBytes: disk.totalBytes,
            userProcessCount: try userProcessCount()
        )
    }

    /// The share of memory the kernel counts as free, the cache it can drop
    /// among it: what `memory_pressure` prints.
    static func readMemoryFreePercent() -> Int? {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_level", &level, &size, nil, 0) == 0 else { return nil }
        return Int(level)
    }

    /// libproc reports a failure as zero, not as a negative value, and the caller
    /// itself is always one of the owner's processes — so a zero here is a failed
    /// system call, never a true measurement of "no processes".
    static func requireListedBytes(_ result: Int32, errorCode: Int32) throws -> Int32 {
        guard result > 0 else {
            throw HostMetricsError.systemCallFailed(
                "proc_listpids",
                errorCode == 0 ? EIO : errorCode
            )
        }
        return result
    }

    private static func readLiveUserProcessCount() throws -> Int {
        errno = 0
        let requiredBytes = try requireListedBytes(
            proc_listpids(UInt32(PROC_UID_ONLY), UInt32(getuid()), nil, 0),
            errorCode: errno
        )
        var identifiers = [pid_t](
            repeating: 0,
            count: max(Int(requiredBytes) / MemoryLayout<pid_t>.size + 32, 32)
        )
        errno = 0
        let usedBytes = try requireListedBytes(
            identifiers.withUnsafeMutableBytes {
                proc_listpids(
                    UInt32(PROC_UID_ONLY),
                    UInt32(getuid()),
                    $0.baseAddress,
                    Int32($0.count)
                )
            },
            errorCode: errno
        )
        return identifiers.prefix(Int(usedBytes) / MemoryLayout<pid_t>.size).count(where: { $0 > 0 })
    }
}
#endif
