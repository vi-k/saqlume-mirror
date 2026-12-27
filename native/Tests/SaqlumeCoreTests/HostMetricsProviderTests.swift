import Foundation
import XCTest
@testable import SaqlumeCore

final class HostMetricsProviderTests: XCTestCase {
    #if os(macOS)
    func testMachBoundaryReadsCountersThisMachineCanActuallyProduce() throws {
        // The double cannot express a wrong unit or a wrong struct variant, and those
        // are exactly the mistakes this boundary can make, so it is exercised for real.
        let calls = DarwinMachHostSystemCalls()
        let port = try calls.acquireHostPort()
        defer { calls.releaseHostPort(port) }

        let pageSize = try calls.readPageSize(hostPort: port)
        let memory = try calls.readMemory(hostPort: port)
        let first = try calls.readCPU(hostPort: port)
        let second = try calls.readCPU(hostPort: port)

        let installed = ProcessInfo.processInfo.physicalMemory
        let counted = (memory.free + memory.active + memory.inactive + memory.wired)
            * pageSize
        XCTAssertTrue([4_096, 16_384].contains(pageSize), "page size \(pageSize)")
        XCTAssertGreaterThan(memory.active, 0)
        // A quarter rather than a half. Compressed pages are counted nowhere in this
        // sum, so on a busy machine it sits close under half of what is installed:
        // measured at 19.74 GB against a 19.33 GB bound on a 36 GiB machine, a two
        // percent margin that ordinary compression crosses. The mistake this guards
        // against — pages read as bytes, or the wrong page size — is out by a factor
        // of four or of four thousand, and a quarter still catches both.
        XCTAssertGreaterThan(counted, installed / 4, "pages read in the wrong unit")
        XCTAssertLessThan(counted, installed * 2, "pages read in the wrong unit")
        XCTAssertGreaterThanOrEqual(second.idle, first.idle)
        XCTAssertGreaterThan(first.user + first.system + first.idle, 0)
    }
    #endif

    func testASingleWrappedCPUCounterDoesNotReadAsFullLoad() throws {
        let ceiling = UInt64(UInt32.max)
        let previous = wrapCounters(
            at: Date(timeIntervalSince1970: 1_777_000_000),
            user: ceiling - 10,
            idle: 1_000
        )
        let current = wrapCounters(
            at: Date(timeIntervalSince1970: 1_777_000_005),
            user: 9,
            idle: 1_980
        )
        let provider = HostMetricsProvider(readCounters: { current })

        let sample = try provider.sample(previous: previous)

        XCTAssertEqual(sample.cpuPercent.percent, 2, accuracy: 0.5)
    }

    #if os(macOS)
    func testAZeroFromListpidsIsTreatedAsAFailedCallNotAnEmptyMachine() {
        XCTAssertThrowsError(try MachHostMetricsReader.requireListedBytes(0, errorCode: 0))
        XCTAssertThrowsError(try MachHostMetricsReader.requireListedBytes(0, errorCode: EPERM))
        XCTAssertThrowsError(try MachHostMetricsReader.requireListedBytes(-1, errorCode: EPERM))
        XCTAssertEqual(try MachHostMetricsReader.requireListedBytes(64, errorCode: 0), 64)
    }
    #endif

    func testNormalizesCPUToWholeHostCapacity() throws {
        let provider = HostMetricsProvider(readCounters: { .fixtureBusy })

        let sample = try provider.sample(previous: .fixtureIdle)

        XCTAssertEqual(sample.cpuPercent.percent, 75, accuracy: 0.01)
        XCTAssertEqual(sample.swapDeltaBytes, 1_073_741_824)
    }

    func testFirstSampleHasZeroCounterDeltas() throws {
        let provider = HostMetricsProvider(readCounters: { .fixtureBusy })

        let sample = try provider.sample(previous: nil)

        XCTAssertEqual(sample.cpuPercent.percent, 0)
        XCTAssertEqual(sample.swapDeltaBytes, 0)
    }

    func testCounterResetDoesNotUnderflow() throws {
        let provider = HostMetricsProvider(readCounters: { .fixtureIdle })

        let sample = try provider.sample(previous: .fixtureBusy)

        XCTAssertEqual(sample.cpuPercent.percent, 0)
        XCTAssertEqual(sample.swapDeltaBytes, 0)
    }

    func testUnchangedCPUCountersProduceZeroPercent() throws {
        let provider = HostMetricsProvider(readCounters: { .fixtureIdle })

        let sample = try provider.sample(previous: .fixtureIdle)

        XCTAssertEqual(sample.cpuPercent.percent, 0)
    }

    func testRejectsSwapDeltaThatCannotBeRepresentedAsBytes() {
        let current = RawHostCounters(
            capturedAt: Date(timeIntervalSince1970: 1_777_000_005),
            cpuUserTicks: 1,
            cpuSystemTicks: 0,
            cpuNiceTicks: 0,
            cpuIdleTicks: 1,
            pageSizeBytes: UInt64.max,
            freePages: 0,
            activePages: 0,
            inactivePages: 0,
            wiredPages: 0,
            compressedPages: 0,
            swapOutPages: 2,
            memoryTotalBytes: 0,
            memoryPressure: .normal,
            thermalState: .nominal,
            diskFreeBytes: 0,
            diskTotalBytes: 0,
            userProcessCount: 0
        )
        let previous = RawHostCounters(
            capturedAt: Date(timeIntervalSince1970: 1_777_000_000),
            cpuUserTicks: 0,
            cpuSystemTicks: 0,
            cpuNiceTicks: 0,
            cpuIdleTicks: 0,
            pageSizeBytes: UInt64.max,
            freePages: 0,
            activePages: 0,
            inactivePages: 0,
            wiredPages: 0,
            compressedPages: 0,
            swapOutPages: 0,
            memoryTotalBytes: 0,
            memoryPressure: .normal,
            thermalState: .nominal,
            diskFreeBytes: 0,
            diskTotalBytes: 0,
            userProcessCount: 0
        )
        let provider = HostMetricsProvider(readCounters: { current })

        XCTAssertThrowsError(try provider.sample(previous: previous)) { error in
            XCTAssertEqual(error as? HostMetricsError, .counterOverflow)
        }
    }

    func testMapsMemoryPressureThermalDiskAndProcessMetrics() throws {
        let provider = HostMetricsProvider(readCounters: { .fixtureHealthWarning })

        let sample = try provider.sample(previous: .fixtureIdle)

        XCTAssertEqual(sample.memoryUsedBytes, 12_288)
        XCTAssertEqual(sample.memoryTotalBytes, 16_384)
        XCTAssertEqual(sample.memoryCompressedBytes, 4_096)
        XCTAssertEqual(sample.memoryPressure, .warning)
        XCTAssertEqual(sample.thermalState, .serious)
        XCTAssertEqual(sample.diskFreeBytes, 750)
        XCTAssertEqual(sample.diskFreePercent, 75, accuracy: 0.01)
        XCTAssertEqual(sample.userProcessCount, 4)
    }

    func testClampsDerivedMemoryAndUnknownDiskCapacity() throws {
        let counters = RawHostCounters(
            capturedAt: Date(timeIntervalSince1970: 1_777_000_005),
            cpuUserTicks: 1,
            cpuSystemTicks: 0,
            cpuNiceTicks: 0,
            cpuIdleTicks: 1,
            pageSizeBytes: 4_096,
            freePages: 5,
            activePages: 5,
            inactivePages: 0,
            wiredPages: 0,
            compressedPages: 1,
            swapOutPages: 0,
            memoryTotalBytes: 16_384,
            memoryPressure: .critical,
            thermalState: .critical,
            diskFreeBytes: 100,
            diskTotalBytes: 0,
            userProcessCount: 0
        )
        let provider = HostMetricsProvider(readCounters: { counters })

        let sample = try provider.sample(previous: nil)

        XCTAssertEqual(sample.memoryUsedBytes, 16_384)
        XCTAssertEqual(sample.diskFreePercent, 0)
        XCTAssertEqual(sample.memoryPressure, .critical)
        XCTAssertEqual(sample.thermalState, .critical)
    }

    #if os(macOS)
    func testMachProviderRetainsPreviousCountersBetweenSamples() throws {
        let reader = CounterSequence([.fixtureIdle, .fixtureBusy])
        let provider = MachHostMetricsProvider(readCounters: reader.read)

        let first = try provider.sample(previous: nil)
        let second = try provider.sample(previous: nil)

        XCTAssertEqual(first.cpuPercent.percent, 0)
        XCTAssertEqual(first.swapDeltaBytes, 0)
        XCTAssertEqual(second.cpuPercent.percent, 75, accuracy: 0.01)
        XCTAssertEqual(second.swapDeltaBytes, 1_073_741_824)
    }

    func testMachReaderReleasesOwnedHostPortAfterSuccessfulRead() throws {
        let system = HostPortTrackingSystem()
        let reader = makeMachReader(system: system)

        let counters = try reader.read()

        XCTAssertEqual(counters.cpuUserTicks, 100)
        XCTAssertEqual(counters.swapOutPages, 7)
        XCTAssertEqual(system.acquiredPortCount, 1)
        XCTAssertEqual(system.peakOwnedPortCount, 1)
        XCTAssertEqual(system.ownedPortCount, 0)
    }

    /// The share the kernel says, of this machine's memory; nothing for a
    /// share it cannot be.
    func testTheMemoryAvailableIsTheKernelsShare() throws {
        for (percent, bytes) in [(73, 16_384 / 100 * 73), (0, 0), (-1, nil), (101, nil), (nil, nil)] as [(Int?, UInt64?)] {
            let reader = makeMachReader(system: HostPortTrackingSystem(), memoryFreePercent: { percent })
            let counters = try reader.read()
            XCTAssertEqual(counters.memoryAvailableBytes, bytes, "\(percent as Any)")
            let sample = try HostMetricsProvider(readCounters: { counters }).sample(previous: nil)
            XCTAssertEqual(sample.memoryAvailableBytes, bytes)
        }
        XCTAssertTrue((0...100).contains(try XCTUnwrap(MachHostMetricsReader.readMemoryFreePercent())))
    }

    func testMachReaderReleasesOwnedHostPortWhenHostReadFails() {
        let system = HostPortTrackingSystem(failingOperation: .memory)
        let reader = makeMachReader(system: system)

        XCTAssertThrowsError(try reader.read()) { error in
            XCTAssertEqual(
                error as? HostMetricsError,
                .systemCallFailed("host_statistics64", KERN_FAILURE)
            )
        }
        XCTAssertEqual(system.acquiredPortCount, 1)
        XCTAssertEqual(system.peakOwnedPortCount, 1)
        XCTAssertEqual(system.ownedPortCount, 0)
    }

    func testThermalMonitorMapsSystemState() {
        let monitor = ThermalMonitor(readState: { .serious })

        XCTAssertEqual(monitor.currentState(), .serious)
    }

    /// The source reports transitions, and a machine that is fine has no
    /// transition to report — so waiting for one meant the resting level was
    /// never read at all. The owner saw `unknown` on a healthy Mac for as long
    /// as it stayed healthy, which is exactly when the panel is looked at.
    func testMemoryPressureMonitorReadsTheRestingLevelWithoutWaitingForAnEvent() {
        let source = ControlledMemoryPressureSource()
        let monitor = MemoryPressureMonitor(source: source, baseline: { .normal })

        XCTAssertEqual(monitor.currentLevel(), .normal)
    }

    /// A machine already under pressure when the helper starts is the case that
    /// matters most, and it is also the one with no transition coming.
    func testMemoryPressureMonitorStartsFromPressureThatWasAlreadyThere() {
        let source = ControlledMemoryPressureSource()
        let monitor = MemoryPressureMonitor(source: source, baseline: { .critical })

        XCTAssertEqual(monitor.currentLevel(), .critical)
    }

    /// `unknown` keeps one honest use: the kernel would not say.
    func testMemoryPressureMonitorIsUnknownOnlyWhenTheBaselineCannotBeRead() {
        let source = ControlledMemoryPressureSource()
        let monitor = MemoryPressureMonitor(source: source, baseline: { .unknown })

        XCTAssertEqual(monitor.currentLevel(), .unknown)
    }

    func testMemoryPressureEventOutranksTheBaselineItStartedFrom() {
        let source = ControlledMemoryPressureSource()
        let monitor = MemoryPressureMonitor(source: source, baseline: { .normal })

        source.send(.critical)

        XCTAssertEqual(monitor.currentLevel(), .critical)
    }

    /// The real reader, against the machine running the tests. It says nothing
    /// about which level is right — only that the kernel answers and that the
    /// answer is not the absence of one.
    func testTheSystemBaselineIsAnAnswerRatherThanAnAbsence() throws {
        let level = MemoryPressureMonitor.systemBaseline()

        XCTAssertNotEqual(
            level, .unknown,
            "the kernel would not say what the memory pressure is"
        )
    }

    func testMemoryPressureMonitorMapsSourceEventsAfterStartup() {
        let source = ControlledMemoryPressureSource()
        let monitor = MemoryPressureMonitor(source: source)

        source.send(.warning)
        XCTAssertEqual(monitor.currentLevel(), .warning)
        source.send(.normal)
        XCTAssertEqual(monitor.currentLevel(), .normal)
        source.send(.critical)
        XCTAssertEqual(monitor.currentLevel(), .critical)
    }
    #endif

    func testDiskMonitorNormalizesUnavailableCapacity() throws {
        let monitor = DiskMonitor(readCapacity: {
            DiskCapacity(freeBytes: -1, totalBytes: nil)
        })

        let space = try monitor.currentSpace()

        XCTAssertEqual(space.freeBytes, 0)
        XCTAssertEqual(space.totalBytes, 0)
    }

    #if os(macOS)
    private func makeMachReader(
        system: HostPortTrackingSystem, memoryFreePercent: @escaping @Sendable () -> Int? = { nil }
    ) -> MachHostMetricsReader {
        MachHostMetricsReader(
            system: system,
            capturedAt: { Date(timeIntervalSince1970: 1_777_000_005) },
            memoryTotalBytes: { 16_384 },
            memoryFreePercent: memoryFreePercent,
            memoryPressure: { .normal },
            thermalState: { .nominal },
            diskSpace: { DiskSpace(freeBytes: 750, totalBytes: 1_000) },
            userProcessCount: { 4 }
        )
    }
    #endif
}

#if os(macOS)
private final class HostPortTrackingSystem: MachHostSystemCalling, @unchecked Sendable {
    enum Operation {
        case memory
    }

    private let lock = NSLock()
    private let failingOperation: Operation?
    private var ownedPorts = Set<mach_port_t>()
    private var acquisitionCount = 0
    private var maximumOwnedPortCount = 0

    init(failingOperation: Operation? = nil) {
        self.failingOperation = failingOperation
    }

    var ownedPortCount: Int {
        lock.withLock { ownedPorts.count }
    }

    var peakOwnedPortCount: Int {
        lock.withLock { maximumOwnedPortCount }
    }

    var acquiredPortCount: Int {
        lock.withLock { acquisitionCount }
    }

    func acquireHostPort() throws -> mach_port_t {
        lock.withLock {
            let port = mach_port_t(42)
            ownedPorts.insert(port)
            acquisitionCount += 1
            maximumOwnedPortCount = max(maximumOwnedPortCount, ownedPorts.count)
            return port
        }
    }

    func releaseHostPort(_ port: mach_port_t) {
        lock.withLock {
            _ = ownedPorts.remove(port)
        }
    }

    func readCPU(hostPort: mach_port_t) throws -> MachCPUCounters {
        try requireOwnership(of: hostPort)
        return MachCPUCounters(user: 100, system: 50, nice: 25, idle: 200)
    }

    func readMemory(hostPort: mach_port_t) throws -> MachMemoryCounters {
        try requireOwnership(of: hostPort)
        if failingOperation == .memory {
            throw HostMetricsError.systemCallFailed("host_statistics64", KERN_FAILURE)
        }
        return MachMemoryCounters(
            free: 1,
            active: 2,
            inactive: 3,
            wired: 4,
            compressed: 5,
            swapOuts: 7
        )
    }

    func readPageSize(hostPort: mach_port_t) throws -> UInt64 {
        try requireOwnership(of: hostPort)
        return 4_096
    }

    private func requireOwnership(of port: mach_port_t) throws {
        let ownsPort = lock.withLock { ownedPorts.contains(port) }
        guard ownsPort else {
            throw HostMetricsError.systemCallFailed("host_port_ownership", KERN_INVALID_NAME)
        }
    }
}

private final class ControlledMemoryPressureSource: MemoryPressureEventSourcing, @unchecked Sendable {
    private let lock = NSLock()
    private var event: DispatchSource.MemoryPressureEvent = []
    private var handler: (@Sendable () -> Void)?

    func setEventHandler(_ handler: @escaping @Sendable () -> Void) {
        lock.withLock {
            self.handler = handler
        }
    }

    func activate() {}

    func currentEvent() -> DispatchSource.MemoryPressureEvent {
        lock.withLock { event }
    }

    func send(_ event: DispatchSource.MemoryPressureEvent) {
        let handler = lock.withLock {
            self.event = event
            return self.handler
        }
        handler?()
    }
}
#endif

private final class CounterSequence: @unchecked Sendable {
    private let lock = NSLock()
    private var counters: [RawHostCounters]

    init(_ counters: [RawHostCounters]) {
        self.counters = counters
    }

    func read() -> RawHostCounters {
        lock.lock()
        defer { lock.unlock() }
        return counters.removeFirst()
    }
}

private extension RawHostCounters {
    static let fixtureIdle = RawHostCounters(
        capturedAt: Date(timeIntervalSince1970: 1_777_000_000),
        cpuUserTicks: 100,
        cpuSystemTicks: 100,
        cpuNiceTicks: 0,
        cpuIdleTicks: 200,
        pageSizeBytes: 4_096,
        freePages: 1,
        activePages: 1,
        inactivePages: 1,
        wiredPages: 1,
        compressedPages: 0,
        swapOutPages: 0,
        memoryTotalBytes: 16_384,
        memoryPressure: .normal,
        thermalState: .nominal,
        diskFreeBytes: 750,
        diskTotalBytes: 1_000,
        userProcessCount: 4
    )

    static let fixtureBusy = RawHostCounters(
        capturedAt: Date(timeIntervalSince1970: 1_777_000_005),
        cpuUserTicks: 350,
        cpuSystemTicks: 150,
        cpuNiceTicks: 0,
        cpuIdleTicks: 300,
        pageSizeBytes: 4_096,
        freePages: 1,
        activePages: 1,
        inactivePages: 1,
        wiredPages: 1,
        compressedPages: 0,
        swapOutPages: 262_144,
        memoryTotalBytes: 16_384,
        memoryPressure: .normal,
        thermalState: .nominal,
        diskFreeBytes: 750,
        diskTotalBytes: 1_000,
        userProcessCount: 4
    )

    static let fixtureHealthWarning = RawHostCounters(
        capturedAt: Date(timeIntervalSince1970: 1_777_000_005),
        cpuUserTicks: 350,
        cpuSystemTicks: 150,
        cpuNiceTicks: 0,
        cpuIdleTicks: 300,
        pageSizeBytes: 4_096,
        freePages: 0,
        activePages: 1,
        inactivePages: 1,
        wiredPages: 0,
        compressedPages: 1,
        swapOutPages: 262_144,
        memoryTotalBytes: 16_384,
        memoryPressure: .warning,
        thermalState: .serious,
        diskFreeBytes: 750,
        diskTotalBytes: 1_000,
        userProcessCount: 4
    )
}

private func wrapCounters(at date: Date, user: UInt64, idle: UInt64) -> RawHostCounters {
    RawHostCounters(
        capturedAt: date,
        cpuUserTicks: user,
        cpuSystemTicks: 100,
        cpuNiceTicks: 0,
        cpuIdleTicks: idle,
        pageSizeBytes: 4_096,
        freePages: 0,
        activePages: 0,
        inactivePages: 0,
        wiredPages: 0,
        compressedPages: 0,
        swapOutPages: 0,
        memoryTotalBytes: 1_024,
        memoryPressure: .normal,
        thermalState: .nominal,
        diskFreeBytes: 0,
        diskTotalBytes: 1,
        userProcessCount: 1
    )
}
