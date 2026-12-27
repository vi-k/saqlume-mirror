import Foundation

enum HostMetricsError: Error, Equatable, Sendable {
    case counterOverflow
    case systemCallFailed(String, Int32)
}

extension HostMetricsError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .counterOverflow:
            "Host metric counters exceed the supported byte range."
        case let .systemCallFailed(operation, code):
            "Host metric operation \(operation) failed with code \(code)."
        }
    }
}

struct RawHostCounters: Equatable, Sendable {
    let capturedAt: Date
    let cpuUserTicks: UInt64
    let cpuSystemTicks: UInt64
    let cpuNiceTicks: UInt64
    let cpuIdleTicks: UInt64
    let pageSizeBytes: UInt64
    let freePages: UInt64
    let activePages: UInt64
    let inactivePages: UInt64
    let wiredPages: UInt64
    let compressedPages: UInt64
    let swapOutPages: UInt64
    let memoryTotalBytes: UInt64
    /// By the system's own estimate; nil when it gives none.
    let memoryAvailableBytes: UInt64?
    let memoryPressure: MemoryPressureLevel
    let thermalState: ThermalLevel
    let diskFreeBytes: UInt64
    let diskTotalBytes: UInt64
    let userProcessCount: Int

    init(
        capturedAt: Date,
        cpuUserTicks: UInt64,
        cpuSystemTicks: UInt64,
        cpuNiceTicks: UInt64,
        cpuIdleTicks: UInt64,
        pageSizeBytes: UInt64,
        freePages: UInt64,
        activePages: UInt64,
        inactivePages: UInt64,
        wiredPages: UInt64,
        compressedPages: UInt64,
        swapOutPages: UInt64,
        memoryTotalBytes: UInt64,
        memoryAvailableBytes: UInt64? = nil,
        memoryPressure: MemoryPressureLevel,
        thermalState: ThermalLevel,
        diskFreeBytes: UInt64,
        diskTotalBytes: UInt64,
        userProcessCount: Int
    ) {
        self.capturedAt = capturedAt
        self.cpuUserTicks = cpuUserTicks
        self.cpuSystemTicks = cpuSystemTicks
        self.cpuNiceTicks = cpuNiceTicks
        self.cpuIdleTicks = cpuIdleTicks
        self.pageSizeBytes = pageSizeBytes
        self.freePages = freePages
        self.activePages = activePages
        self.inactivePages = inactivePages
        self.wiredPages = wiredPages
        self.compressedPages = compressedPages
        self.swapOutPages = swapOutPages
        self.memoryTotalBytes = memoryTotalBytes
        self.memoryAvailableBytes = memoryAvailableBytes
        self.memoryPressure = memoryPressure
        self.thermalState = thermalState
        self.diskFreeBytes = diskFreeBytes
        self.diskTotalBytes = diskTotalBytes
        self.userProcessCount = userProcessCount
    }
}

struct HostMetricsProvider: Sendable {
    private let readCounters: @Sendable () throws -> RawHostCounters

    init(readCounters: @escaping @Sendable () throws -> RawHostCounters) {
        self.readCounters = readCounters
    }

    func sample(previous: RawHostCounters?) throws -> HostSample {
        let current = try readCounters()
        let cpuPercent: MachineCPUShare
        let swapDeltaBytes: UInt64

        if let previous {
            cpuPercent = normalizedCPUPercent(current: current, previous: previous)
            let swapPages = delta(current.swapOutPages, previous.swapOutPages)
            let multiplication = swapPages.multipliedReportingOverflow(by: current.pageSizeBytes)
            guard !multiplication.overflow, multiplication.partialValue <= UInt64(Int64.max) else {
                throw HostMetricsError.counterOverflow
            }
            swapDeltaBytes = multiplication.partialValue
        } else {
            cpuPercent = MachineCPUShare(percent: 0)
            swapDeltaBytes = 0
        }

        let usedPages = try sumPages([
            current.activePages,
            current.inactivePages,
            current.wiredPages,
            current.compressedPages,
        ])
        let derivedMemoryUsedBytes = try bytes(
            pages: usedPages,
            pageSize: current.pageSizeBytes
        )
        let compressedBytes = try bytes(pages: current.compressedPages, pageSize: current.pageSizeBytes)
        let memoryUsedBytes = min(derivedMemoryUsedBytes, current.memoryTotalBytes)
        let diskFreePercent = current.diskTotalBytes == 0
            ? 0
            : min(Double(current.diskFreeBytes) / Double(current.diskTotalBytes) * 100, 100)

        return try HostSample(
            capturedAt: current.capturedAt,
            cpuPercent: cpuPercent,
            memoryUsedBytes: memoryUsedBytes,
            memoryTotalBytes: current.memoryTotalBytes,
            memoryCompressedBytes: compressedBytes,
            memoryPressure: current.memoryPressure,
            swapDeltaBytes: swapDeltaBytes,
            thermalState: current.thermalState,
            diskFreeBytes: current.diskFreeBytes,
            diskFreePercent: diskFreePercent,
            userProcessCount: current.userProcessCount,
            memoryAvailableBytes: current.memoryAvailableBytes
        )
    }

    private func normalizedCPUPercent(current: RawHostCounters, previous: RawHostCounters) -> MachineCPUShare {
        let pairs = [
            (current.cpuUserTicks, previous.cpuUserTicks),
            (current.cpuSystemTicks, previous.cpuSystemTicks),
            (current.cpuNiceTicks, previous.cpuNiceTicks),
            (current.cpuIdleTicks, previous.cpuIdleTicks),
        ]
        // A reboot resets every counter at once; a 32-bit wrap, which arrives after
        // about 41 days of uptime, moves one of them backwards while the others keep
        // counting. Only the second case is corrected, so a reset still reads as no
        // measurement rather than as a counter's worth of activity.
        let isReset = pairs.allSatisfy { $0.0 <= $0.1 } && pairs.contains { $0.0 < $0.1 }
        let deltas = pairs.map { current, previous -> Double in
            Double(isReset ? delta(current, previous) : wrappingDelta(current, previous))
        }
        let activeDelta = deltas[0] + deltas[1] + deltas[2]
        let totalDelta = activeDelta + deltas[3]
        // Active ticks over all ticks is already the share of the whole machine.
        return MachineCPUShare(percent: totalDelta == 0 ? 0 : activeDelta / totalDelta * 100)
    }

    private func wrappingDelta(_ current: UInt64, _ previous: UInt64) -> UInt64 {
        if current >= previous { return current - previous }
        let ceiling = UInt64(UInt32.max)
        guard previous <= ceiling, current <= ceiling else { return 0 }
        return ceiling - previous + current + 1
    }

    private func delta(_ current: UInt64, _ previous: UInt64) -> UInt64 {
        current >= previous ? current - previous : 0
    }

    private func bytes(pages: UInt64, pageSize: UInt64) throws -> UInt64 {
        let multiplication = pages.multipliedReportingOverflow(by: pageSize)
        guard !multiplication.overflow, multiplication.partialValue <= UInt64(Int64.max) else {
            throw HostMetricsError.counterOverflow
        }
        return multiplication.partialValue
    }

    private func sumPages(_ values: [UInt64]) throws -> UInt64 {
        try values.reduce(UInt64(0)) { sum, value in
            let addition = sum.addingReportingOverflow(value)
            guard !addition.overflow else {
                throw HostMetricsError.counterOverflow
            }
            return addition.partialValue
        }
    }
}
