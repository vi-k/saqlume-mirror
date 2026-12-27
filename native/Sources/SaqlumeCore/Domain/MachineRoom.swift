import Foundation

/// One look at the machine, as a sampling cycle took it.
struct MachineLook: Equatable, Sendable {
    /// What the runs with a place used since the look at `since`, in processor
    /// seconds.
    struct Runs: Equatable, Sendable {
        let since: Date
        let used: TimeInterval
    }

    let at: Date
    /// The cores busy since the look before, whoever kept them so.
    let cores: Double
    /// Nil when it cannot be told: the look says only how memory is.
    let runs: Runs?
    let pressure: MemoryPressureLevel
    /// What the system says it could give away; nil when it does not.
    let availableMemory: UInt64?
}

/// Whether the machine has room for another heavy run, by its last minutes
/// (task 570): how many cores everybody but the runs with a place kept busy,
/// how many were free, and how memory was.
///
/// Pure: the looks and the time come in as arguments.
struct MachineRoom: Equatable, Sendable {
    /// Over how long the cores are averaged. Shorter, one compiler's burst
    /// would hold a place back.
    static let window: TimeInterval = 3 * 60
    /// Others at more than this share of the cores keep a place back…
    static let busyShare = 0.5
    /// …until they are down to this one: at one line the answer would jump.
    static let releaseShare = 0.45
    /// This share of the cores free is room for one more run.
    static let freeShare = 1.0 / 3
    /// How long the places are kept back after memory was critical.
    static let memoryPatience: TimeInterval = 60
    /// An older answer is none, and a longer time between two looks is the
    /// machine's sleep.
    static let staleAfter: TimeInterval = 30

    /// What keeps a place back.
    enum Busy: Equatable, Sendable {
        /// So many cores are busy beside the runs.
        case cores(Int)
        case memory
    }

    enum Answer: Equatable, Sendable {
        case usual
        /// One more run than usual may go, with this share.
        case free(LoadShare)
        case busy(Busy)
    }

    private struct Point: Equatable, Sendable {
        let from: Date
        let to: Date
        let cores: Double
        let others: Double

        var length: TimeInterval { to.timeIntervalSince(from) }
    }

    let ncpu: Int
    private var points: [Point] = []
    private var lastLook: Date?
    private var lastWarning: Date?
    private var lastCritical: Date?
    private var available: UInt64?
    /// Before this the machine was free for a run that has begun since.
    private var freeSince = Date.distantPast
    private var isLoaded = false

    init(ncpu: Int) {
        self.ncpu = max(1, ncpu)
    }

    /// How many of the looks in the window measured the runs.
    var looks: Int { points.count }

    /// When the last of them was.
    var measuredTill: Date? { points.last?.to }

    mutating func look(_ look: MachineLook) {
        let before = lastLook
        lastLook = look.at
        available = look.availableMemory
        if look.pressure == .critical { lastCritical = look.at }
        if look.pressure == .critical || look.pressure == .warning { lastWarning = look.at }

        guard let before, (0...Self.staleAfter).contains(look.at.timeIntervalSince(before)) else {
            forget()
            return
        }
        // Counted since another look, the runs' time is not of this stretch.
        if let runs = look.runs, runs.since == before, look.at > before {
            let cores = min(max(0, look.cores), Double(ncpu))
            let others = cores - runs.used / look.at.timeIntervalSince(before)
            points.append(Point(from: before, to: look.at, cores: cores, others: max(0, others)))
        }
        if let last = points.last {
            if look.at.timeIntervalSince(last.to) > Self.staleAfter { forget() }
            let start = last.to.addingTimeInterval(-Self.window)
            while points.count > 1, points[1].from <= start { points.removeFirst() }
        }
        if let others = average(\.others, since: .distantPast) {
            isLoaded = others > (isLoaded ? Self.releaseShare : Self.busyShare) * Double(ncpu)
        } else {
            isLoaded = false
        }
    }

    /// A run began at `at`: what the machine had free before is the run's.
    mutating func began(at: Date) { freeSince = max(freeSince, at) }

    /// `usual` is the share of a usual place: the one beyond them gets no more.
    func answer(at now: Date, usual: LoadShare) -> Answer {
        guard let lastLook, (0...Self.staleAfter).contains(now.timeIntervalSince(lastLook)) else { return .usual }
        if let lastCritical, now.timeIntervalSince(lastCritical) <= Self.memoryPatience { return .busy(.memory) }
        guard let last = points.last, now.timeIntervalSince(last.to) <= Self.staleAfter else { return .usual }
        if isLoaded {
            return average(\.others, since: .distantPast).map { .busy(.cores(Int($0.rounded()))) } ?? .usual
        }
        if let lastWarning, lastLook.timeIntervalSince(lastWarning) <= Self.window { return .usual }
        guard let cores = average(\.cores, since: freeSince), let available else { return .usual }
        let free = Double(ncpu) - cores
        // Half of it, as a usual place's share is of half the memory.
        let memory = min(Int(clamping: available / 2 / 1_048_576), usual.memoryMB)
        guard free >= Self.freeShare * Double(ncpu), memory * 2 >= usual.memoryMB else { return .usual }
        return .free(LoadShare(cpus: min(max(1, Int(free)), max(1, usual.cpus)), memoryMB: memory))
    }

    /// By time, over the points that began no earlier than `since`; nil while
    /// they are not the whole window.
    private func average(_ value: KeyPath<Point, Double>, since: Date) -> Double? {
        let counted = points.filter { $0.from >= since }
        guard let first = counted.first, let last = counted.last,
              last.to.timeIntervalSince(first.from) >= Self.window
        else { return nil }
        return counted.reduce(0) { $0 + $1[keyPath: value] * $1.length } / counted.reduce(0) { $0 + $1.length }
    }

    private mutating func forget() {
        points = []
        isLoaded = false
    }
}
