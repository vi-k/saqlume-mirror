import Foundation

/// A domain type reporting a broken invariant of its own. It used to raise the
/// transport protocol's error, which made every non-IPC consumer — the diagnostics
/// export, a future CLI, a test — catch a protocol error to learn that a byte count
/// was out of range.
enum DomainValidationError: Error, Equatable, LocalizedError, Sendable {
    case invalidValue

    var errorDescription: String? {
        "A saqlume measurement is outside its permitted range."
    }
}


enum MemoryPressureLevel: String, Codable, Equatable, Sendable {
    case unknown
    case normal
    case warning
    case critical
}

enum ThermalLevel: String, Codable, Equatable, Sendable {
    /// No reading: a Linux machine without thermal zones that name their
    /// trip points (task 109). Decisions — sleep, rules, the gate of runs —
    /// take it for `nominal`, as Linux was taken before it read anything;
    /// the panel says it has no data. macOS always has a reading.
    case unknown
    case nominal
    case fair
    case serious
    case critical
}

struct HostSample: Codable, Equatable, Sendable {
    let capturedAt: Date
    let cpuPercent: MachineCPUShare
    let memoryUsedBytes: UInt64
    let memoryTotalBytes: UInt64
    let memoryCompressedBytes: UInt64
    let memoryPressure: MemoryPressureLevel
    let swapDeltaBytes: UInt64
    let thermalState: ThermalLevel
    let diskFreeBytes: UInt64
    let diskFreePercent: Double
    let userProcessCount: Int

    /// Whether Saqlume was holding the lid shut when this was measured.
    ///
    /// The one thing in a host sample that is Saqlume's doing rather than the
    /// machine's. It rides along because it is read on the same cycle and drawn
    /// on the same axis as the machine's own stepped states, and because a fact
    /// that lives only in the running helper cannot be drawn behind the moment
    /// it was read.
    let lidHeld: Bool

    /// Whether the lid was shut when this was measured.
    ///
    /// A different question from [lidHeld], and the one the owner asks of the
    /// panel: the hold also stands with the lid up while agents work, and a lid
    /// shut without a hold is the ordinary case. Read from `AppleClamshellState`
    /// on the same cycle — the reading the lid budget counts from.
    let lidClosed: Bool

    /// Whether the machine could resolve names when this sample was taken.
    /// `nil` means the monitor could not produce a reading, including rows and
    /// payloads written before this fact existed.
    let hasNameService: Bool?

    /// What the system says it could give away before it has to swap (task
    /// 570); nil when it does not say. `memoryUsedBytes` cannot tell it: on
    /// macOS the cache of files is in it. Of this cycle alone: neither stored
    /// nor published.
    let memoryAvailableBytes: UInt64?

    /// A jointly observed lid and built-in screen state; nil means unavailable.
    let lidDisplayState: LidDisplayState?

    init(
        capturedAt: Date,
        cpuPercent: MachineCPUShare,
        memoryUsedBytes: UInt64,
        memoryTotalBytes: UInt64,
        memoryCompressedBytes: UInt64 = 0,
        memoryPressure: MemoryPressureLevel = .unknown,
        swapDeltaBytes: UInt64 = 0,
        thermalState: ThermalLevel = .nominal,
        diskFreeBytes: UInt64 = 0,
        diskFreePercent: Double = 0,
        userProcessCount: Int = 0,
        lidHeld: Bool = false,
        lidClosed: Bool = false,
        lidDisplayState: LidDisplayState? = nil,
        hasNameService: Bool? = nil,
        memoryAvailableBytes: UInt64? = nil
    ) throws {
        try Self.validateByteCounts(
            memoryUsedBytes: memoryUsedBytes,
            memoryTotalBytes: memoryTotalBytes,
            memoryCompressedBytes: memoryCompressedBytes,
            swapDeltaBytes: swapDeltaBytes,
            diskFreeBytes: diskFreeBytes
        )
        guard userProcessCount >= 0 else {
            throw DomainValidationError.invalidValue
        }
        self.capturedAt = capturedAt
        self.cpuPercent = cpuPercent
        self.memoryUsedBytes = memoryUsedBytes
        self.memoryTotalBytes = memoryTotalBytes
        self.memoryCompressedBytes = memoryCompressedBytes
        self.memoryPressure = memoryPressure
        self.swapDeltaBytes = swapDeltaBytes
        self.thermalState = thermalState
        self.diskFreeBytes = diskFreeBytes
        self.diskFreePercent = diskFreePercent
        self.userProcessCount = userProcessCount
        self.lidHeld = lidHeld
        self.lidClosed = lidClosed
        self.lidDisplayState = lidDisplayState
        self.hasNameService = hasNameService
        self.memoryAvailableBytes = memoryAvailableBytes
    }

    /// The same measurements with the lid stamped on them.
    ///
    /// The metrics provider reads the machine and knows nothing of the lid; the
    /// daemon decides about the lid and holds no measurements. This is where the
    /// two meet, and it is called once per cycle so the stored sample and the
    /// published one say the same thing.
    ///
    /// Both facts at once rather than one call each: they are read on the same
    /// cycle from the same decision, and two stampings would let a sample carry
    /// a hold from one moment and a lid from another.
    func withLid(held: Bool, closed: Bool, lidDisplayState: LidDisplayState? = nil) -> HostSample {
        HostSample(
            capturedAt: capturedAt,
            cpuPercent: cpuPercent,
            memoryUsedBytes: memoryUsedBytes,
            memoryTotalBytes: memoryTotalBytes,
            memoryCompressedBytes: memoryCompressedBytes,
            memoryPressure: memoryPressure,
            swapDeltaBytes: swapDeltaBytes,
            thermalState: thermalState,
            diskFreeBytes: diskFreeBytes,
            diskFreePercent: diskFreePercent,
            userProcessCount: userProcessCount,
            lidHeld: held,
            lidClosed: closed,
            lidDisplayState: lidDisplayState,
            hasNameService: hasNameService,
            memoryAvailableBytes: memoryAvailableBytes,
            validated: ()
        )
    }

    /// The same validated measurements stamped with the network fact read by
    /// the sampling cycle.
    func withNameService(_ hasNameService: Bool?) -> HostSample {
        HostSample(
            capturedAt: capturedAt,
            cpuPercent: cpuPercent,
            memoryUsedBytes: memoryUsedBytes,
            memoryTotalBytes: memoryTotalBytes,
            memoryCompressedBytes: memoryCompressedBytes,
            memoryPressure: memoryPressure,
            swapDeltaBytes: swapDeltaBytes,
            thermalState: thermalState,
            diskFreeBytes: diskFreeBytes,
            diskFreePercent: diskFreePercent,
            userProcessCount: userProcessCount,
            lidHeld: lidHeld,
            lidClosed: lidClosed,
            lidDisplayState: lidDisplayState,
            hasNameService: hasNameService,
            memoryAvailableBytes: memoryAvailableBytes,
            validated: ()
        )
    }

    /// The unchecked twin of the throwing initialiser, for rebuilding a sample
    /// out of one that already passed those checks. Private so that nothing but
    /// [withLid] can reach a HostSample that was never validated.
    private init(
        capturedAt: Date,
        cpuPercent: MachineCPUShare,
        memoryUsedBytes: UInt64,
        memoryTotalBytes: UInt64,
        memoryCompressedBytes: UInt64,
        memoryPressure: MemoryPressureLevel,
        swapDeltaBytes: UInt64,
        thermalState: ThermalLevel,
        diskFreeBytes: UInt64,
        diskFreePercent: Double,
        userProcessCount: Int,
        lidHeld: Bool,
        lidClosed: Bool,
        lidDisplayState: LidDisplayState?,
        hasNameService: Bool?,
        memoryAvailableBytes: UInt64?,
        validated: Void
    ) {
        self.capturedAt = capturedAt
        self.cpuPercent = cpuPercent
        self.memoryUsedBytes = memoryUsedBytes
        self.memoryTotalBytes = memoryTotalBytes
        self.memoryCompressedBytes = memoryCompressedBytes
        self.memoryPressure = memoryPressure
        self.swapDeltaBytes = swapDeltaBytes
        self.thermalState = thermalState
        self.diskFreeBytes = diskFreeBytes
        self.diskFreePercent = diskFreePercent
        self.userProcessCount = userProcessCount
        self.lidHeld = lidHeld
        self.lidClosed = lidClosed
        self.lidDisplayState = lidDisplayState
        self.hasNameService = hasNameService
        self.memoryAvailableBytes = memoryAvailableBytes
    }

    private static let maxByteCount = UInt64(Int64.max)

    private enum CodingKeys: String, CodingKey {
        case capturedAt
        case cpuPercent
        case memoryUsedBytes
        case memoryTotalBytes
        case memoryCompressedBytes
        case memoryPressure
        case swapDeltaBytes
        case thermalState
        case diskFreeBytes
        case diskFreePercent
        case userProcessCount
        case lidHeld
        case lidClosed
        case lidDisplayState
        case hasNameService
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        capturedAt = try container.decode(Date.self, forKey: .capturedAt)
        cpuPercent = try container.decode(MachineCPUShare.self, forKey: .cpuPercent)
        memoryUsedBytes = try container.decode(UInt64.self, forKey: .memoryUsedBytes)
        memoryTotalBytes = try container.decode(UInt64.self, forKey: .memoryTotalBytes)
        memoryCompressedBytes = try container.decode(UInt64.self, forKey: .memoryCompressedBytes)
        memoryPressure = try container.decode(MemoryPressureLevel.self, forKey: .memoryPressure)
        swapDeltaBytes = try container.decode(UInt64.self, forKey: .swapDeltaBytes)
        thermalState = try container.decode(ThermalLevel.self, forKey: .thermalState)
        diskFreeBytes = try container.decode(UInt64.self, forKey: .diskFreeBytes)
        diskFreePercent = try container.decode(Double.self, forKey: .diskFreePercent)
        userProcessCount = try container.decode(Int.self, forKey: .userProcessCount)
        // Absent from a helper older than the row that draws it, which is not a
        // reason to refuse the sample: nothing was being held by a helper that
        // could not hold anything.
        lidHeld = try container.decodeIfPresent(Bool.self, forKey: .lidHeld) ?? false
        // Absent for the same reason and read the same way: a helper that could
        // not tell whether the lid was shut was not reporting it open.
        lidClosed = try container.decodeIfPresent(Bool.self, forKey: .lidClosed) ?? false
        lidDisplayState = try container.decodeIfPresent(LidDisplayState.self, forKey: .lidDisplayState)
        hasNameService = try container.decodeIfPresent(Bool.self, forKey: .hasNameService)
        memoryAvailableBytes = nil
        try Self.validateByteCounts(
            memoryUsedBytes: memoryUsedBytes,
            memoryTotalBytes: memoryTotalBytes,
            memoryCompressedBytes: memoryCompressedBytes,
            swapDeltaBytes: swapDeltaBytes,
            diskFreeBytes: diskFreeBytes
        )
        guard userProcessCount >= 0 else {
            throw DomainValidationError.invalidValue
        }
    }

    private static func validateByteCounts(
        memoryUsedBytes: UInt64,
        memoryTotalBytes: UInt64,
        memoryCompressedBytes: UInt64,
        swapDeltaBytes: UInt64,
        diskFreeBytes: UInt64
    ) throws {
        let byteCounts = [
            memoryUsedBytes,
            memoryTotalBytes,
            memoryCompressedBytes,
            swapDeltaBytes,
            diskFreeBytes,
        ]
        guard byteCounts.allSatisfy({ $0 <= Self.maxByteCount }) else {
            throw DomainValidationError.invalidValue
        }
    }
}
