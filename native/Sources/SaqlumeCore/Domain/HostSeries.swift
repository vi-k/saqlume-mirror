import Foundation

/// One stretch of time with the host measurements taken during it collapsed into
/// a few numbers.
///
/// Both an average and a peak travel, because the two answer different
/// questions and neither can be recovered from the other: a five-minute average
/// says what the machine was generally doing, and the peak says whether
/// something in those five minutes pinned it.
struct HostSeriesBucket: Codable, Equatable, Sendable {
    /// The start of the bucket, aligned to a multiple of the bucket width since
    /// the epoch rather than to the moment the question was asked.
    let start: Date

    /// How many samples fell inside. A bucket with none is never sent: the gap
    /// is what actually happened, and a zero would read as an idle machine.
    let sampleCount: Int

    let cpuPercentAverage: MachineCPUShare
    let cpuPercentPeak: MachineCPUShare
    let memoryUsedBytesAverage: UInt64
    let memoryUsedBytesPeak: UInt64
    /// Compressed memory, folded the same way as used: the owner asked to see
    /// it beside the memory in use, and the raw samples already carried it.
    let memoryCompressedBytesAverage: UInt64
    let memoryCompressedBytesPeak: UInt64
    let swapDeltaBytes: UInt64

    /// The worst the machine was pressed for memory inside this bucket.
    ///
    /// The colour of the memory chart, and the one thing about memory that
    /// actually opens an incident: how much is in use decides nothing, and the
    /// kernel's own three levels decide everything. `unknown` is what a bucket
    /// says when it has no reading to give, and it is drawn as calm — marking
    /// ignorance as alarm would be worse than saying nothing.
    let memoryPressure: MemoryPressureLevel

    /// The hottest the machine reported being inside this bucket.
    ///
    /// Not degrees: this is the pressure the OS admits to, four steps of «how
    /// hard am I throttling myself», and there is no curve to be had from it.
    /// The stretch takes the worst step of its samples, the way pressure does —
    /// a minute of `serious` inside five calm ones is the minute worth seeing.
    let thermalState: ThermalLevel

    /// Whether Saqlume was holding the lid shut at any point inside this bucket.
    ///
    /// Not a level but a doing, and its own doing rather than the machine's: a
    /// stretch it happened anywhere in is a stretch it happened. A bucket with
    /// no reading says `false`, which is the truth — nothing was held, because
    /// nothing was running.
    let lidHeld: Bool

    /// Whether the lid was shut at any point inside this bucket.
    ///
    /// The worst step of its samples, the way every other state in a bucket is
    /// folded: a stretch the lid was down in is a stretch the lid was down. On a
    /// day-long window a bucket is two minutes, so a lid opened inside one moves
    /// the step by that much and no more.
    let lidClosed: Bool

    /// The network fact across the bucket: any observed failure wins, success
    /// requires every sample to be known and successful, and otherwise it is unknown.
    let hasNameService: Bool?

    /// A jointly observed lid and built-in screen state; nil means unavailable.
    let lidDisplayState: LidDisplayState?

    init(
        start: Date,
        sampleCount: Int,
        cpuPercentAverage: MachineCPUShare,
        cpuPercentPeak: MachineCPUShare,
        memoryUsedBytesAverage: UInt64,
        memoryUsedBytesPeak: UInt64,
        memoryCompressedBytesAverage: UInt64 = 0,
        memoryCompressedBytesPeak: UInt64 = 0,
        swapDeltaBytes: UInt64,
        memoryPressure: MemoryPressureLevel = .unknown,
        thermalState: ThermalLevel = .nominal,
        lidHeld: Bool = false,
        lidClosed: Bool = false,
        lidDisplayState: LidDisplayState? = nil,
        hasNameService: Bool? = nil
    ) {
        self.start = start
        self.sampleCount = sampleCount
        self.cpuPercentAverage = cpuPercentAverage
        self.cpuPercentPeak = cpuPercentPeak
        self.memoryUsedBytesAverage = memoryUsedBytesAverage
        self.memoryUsedBytesPeak = memoryUsedBytesPeak
        self.memoryCompressedBytesAverage = memoryCompressedBytesAverage
        self.memoryCompressedBytesPeak = memoryCompressedBytesPeak
        self.swapDeltaBytes = swapDeltaBytes
        self.memoryPressure = memoryPressure
        self.thermalState = thermalState
        self.lidHeld = lidHeld
        self.lidClosed = lidClosed
        self.lidDisplayState = lidDisplayState
        self.hasNameService = hasNameService
    }
}

extension ThermalLevel {
    /// The order the steps stand in, hottest last. Not the alphabet SQLite would
    /// sort by — there `critical` comes before `nominal` and `fair` before
    /// `serious` — and the same shape as [MemoryPressureLevel.severityRank], so
    /// the SQL and the in-memory builder fold both states the one way.
    ///
    /// There is no rank 0 here: unlike pressure, a thermal state is always
    /// known. A sample with nothing to say says `nominal`, and so does a rank
    /// SQL could not compute.
    var severityRank: Int {
        switch self {
        case .nominal: 1
        case .fair: 2
        case .serious: 3
        case .critical: 4
        }
    }

    static func worst(_ levels: some Sequence<ThermalLevel>) -> ThermalLevel {
        levels.max { $0.severityRank < $1.severityRank } ?? .nominal
    }

    /// Read back from the rank the aggregate carries, because SQL can compare
    /// numbers and not words.
    static func ofRank(_ rank: Int) -> ThermalLevel {
        switch rank {
        case 2: .fair
        case 3: .serious
        case 4: .critical
        default: .nominal
        }
    }
}

extension MemoryPressureLevel {
    /// The order the levels stand in, worst last. Not the alphabet SQLite would
    /// sort by — there `critical` comes before `normal` — and not the raw values
    /// of the kernel's flags either, which are 1, 2 and 4 with no room for
    /// «unknown». Stated once, and both the SQL and the in-memory builder fold
    /// buckets by it.
    var severityRank: Int {
        switch self {
        case .unknown: 0
        case .normal: 1
        case .warning: 2
        case .critical: 3
        }
    }

    static func worst(_ levels: some Sequence<MemoryPressureLevel>) -> MemoryPressureLevel {
        levels.max { $0.severityRank < $1.severityRank } ?? .unknown
    }

    /// Read back from the rank the aggregate carries, because SQL can compare
    /// numbers and not words.
    static func ofRank(_ rank: Int) -> MemoryPressureLevel {
        switch rank {
        case 1: .normal
        case 2: .warning
        case 3: .critical
        default: .unknown
        }
    }
}

/// A day of host history at the density a chart can use.
///
/// The raw samples are five seconds apart and kept for a day, which is more
/// rows than one socket answer may carry. Thinning happens where the rows
/// already are — in SQLite — so what crosses the socket is what will be drawn.
struct HostSeries: Codable, Equatable, Sendable {
    let bucketSeconds: Int
    let buckets: [HostSeriesBucket]

    init(bucketSeconds: Int, buckets: [HostSeriesBucket]) {
        self.bucketSeconds = bucketSeconds
        self.buckets = buckets
    }

    /// The bucket width for a window and the number of buckets asked for.
    ///
    /// The caller states a density, not a width: it knows how many points its
    /// chart can show and not how long the helper's window turned out to be.
    static func bucketSeconds(window: TimeInterval, buckets: Int) -> Int {
        guard window.isFinite, window > 0 else { return 1 }
        let seconds = (window / Double(max(buckets, 1))).rounded()
        guard seconds.isFinite, seconds >= 1 else { return 1 }
        return Int(min(seconds, Double(maximumBucketSeconds)))
    }

    /// A month is the longest window the routes accept, so no bucket needs to be
    /// wider than one.
    static let maximumBucketSeconds = 31 * 24 * 60 * 60

    /// The most buckets one answer carries. The routes cap the request well below
    /// this; the cap exists so a window and a width that disagree cannot turn
    /// into an unbounded answer.
    static let maximumBucketCount = 2_000
}

/// Bucketing done in Swift, for the mode that has no SQL to do it in.
///
/// It exists so the bounded in-memory store answers the same question the same
/// way: one implementation would have been better, but the durable store must
/// aggregate where the rows are, and this one has them in an array.
enum HostSeriesBuilder {
    static func buckets(
        from samples: [HostSample],
        bucketSeconds: Int
    ) -> [HostSeriesBucket] {
        let width = Double(max(bucketSeconds, 1))
        var order: [Int] = []
        var grouped: [Int: [HostSample]] = [:]
        for sample in samples {
            let index = Int((sample.capturedAt.timeIntervalSince1970 / width).rounded(.down))
            if grouped[index] == nil { order.append(index) }
            grouped[index, default: []].append(sample)
        }
        return order.sorted().prefix(HostSeries.maximumBucketCount).map { index in
            let bucket = grouped[index] ?? []
            let count = max(bucket.count, 1)
            let cpuTotal = bucket.reduce(0.0) { $0 + $1.cpuPercent.percent }
            let memoryTotal = bucket.reduce(0.0) { $0 + Double($1.memoryUsedBytes) }
            let compressedTotal = bucket.reduce(0.0) { $0 + Double($1.memoryCompressedBytes) }
            return HostSeriesBucket(
                start: Date(timeIntervalSince1970: Double(index) * width),
                sampleCount: bucket.count,
                cpuPercentAverage: MachineCPUShare(percent: cpuTotal / Double(count)),
                cpuPercentPeak: MachineCPUShare(
                    percent: bucket.map(\.cpuPercent.percent).max() ?? 0
                ),
                memoryUsedBytesAverage: UInt64((memoryTotal / Double(count)).rounded()),
                memoryUsedBytesPeak: bucket.map(\.memoryUsedBytes).max() ?? 0,
                memoryCompressedBytesAverage: UInt64((compressedTotal / Double(count)).rounded()),
                memoryCompressedBytesPeak: bucket.map(\.memoryCompressedBytes).max() ?? 0,
                swapDeltaBytes: bucket.reduce(UInt64(0)) { $0 &+ $1.swapDeltaBytes },
                memoryPressure: MemoryPressureLevel.worst(bucket.map(\.memoryPressure)),
                thermalState: ThermalLevel.worst(bucket.map(\.thermalState)),
                lidHeld: bucket.contains { $0.lidHeld },
                lidClosed: bucket.contains { $0.lidClosed },
                lidDisplayState: bucket.compactMap(\.lidDisplayState).max { $0.rawValue < $1.rawValue },
                hasNameService: foldedNameService(bucket.map(\.hasNameService))
            )
        }
    }

    private static func foldedNameService(_ readings: [Bool?]) -> Bool? {
        if readings.contains(where: { $0 == false }) { return false }
        if readings.allSatisfy({ $0 == true }) { return true }
        return nil
    }
}
