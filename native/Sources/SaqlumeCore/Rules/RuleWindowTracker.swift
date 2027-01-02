import Foundation

struct RuleWindows: Equatable, Sendable {
    let swapGrowthBytesInLastFiveMinutes: UInt64
    let newProcessCountInLastTwoMinutes: Int
    /// When the growth in that sum started arriving, and `nil` when none of it
    /// did. A window is a sum over samples, so the trouble it reports is older
    /// than the cycle that reads it — by two minutes, in the swap incident of
    /// 2026-09-11 that had the owner told it lasted two minutes when it had run
    /// five.
    let swapGrowthSince: Date?
    /// Whether the samples reach the whole swap window back: not yet after the
    /// helper started, and a sum of them is then less than what grew.
    let isSwapWindowComplete: Bool
    /// The same for the other window: when the oldest process in the count
    /// started, and `nil` when the count is empty.
    let newProcessesSince: Date?

    init(
        swapGrowthBytesInLastFiveMinutes: UInt64,
        newProcessCountInLastTwoMinutes: Int,
        swapGrowthSince: Date? = nil,
        isSwapWindowComplete: Bool = true,
        newProcessesSince: Date? = nil
    ) {
        self.swapGrowthBytesInLastFiveMinutes = swapGrowthBytesInLastFiveMinutes
        self.newProcessCountInLastTwoMinutes = newProcessCountInLastTwoMinutes
        self.swapGrowthSince = swapGrowthSince
        self.isSwapWindowComplete = isSwapWindowComplete
        self.newProcessesSince = newProcessesSince
    }
}

struct RuleWindowTracker: Sendable {
    private struct SwapObservation: Equatable, Sendable {
        let capturedAt: Date
        let bytes: UInt64
    }

    private let swapWindow: TimeInterval
    private let processWindow: TimeInterval
    private let sampleCapacity: Int
    private var swapObservations: [SwapObservation] = []
    private var firstSampleAt: Date?

    init(
        swapWindow: TimeInterval = 300,
        processWindow: TimeInterval = 120,
        sampleCapacity: Int = 256
    ) {
        self.swapWindow = max(swapWindow, 0)
        self.processWindow = max(processWindow, 0)
        self.sampleCapacity = max(sampleCapacity, 1)
    }

    public mutating func windows(
        host: HostSample,
        processIdentities: [ProcessIdentity]
    ) -> RuleWindows {
        recordSwap(bytes: host.swapDeltaBytes, capturedAt: host.capturedAt)
        let first = firstSampleAt ?? host.capturedAt
        firstSampleAt = first
        let counted = countedProcesses(
            identities: processIdentities,
            observedAt: host.capturedAt
        )
        return RuleWindows(
            swapGrowthBytesInLastFiveMinutes: swapGrowthBytes(),
            newProcessCountInLastTwoMinutes: counted.count,
            swapGrowthSince: swapGrowthSince(),
            isSwapWindowComplete: host.capturedAt.timeIntervalSince(first) >= swapWindow,
            newProcessesSince: counted.earliestStart
        )
    }

    private mutating func recordSwap(bytes: UInt64, capturedAt: Date) {
        let cutoff = capturedAt.addingTimeInterval(-swapWindow)
        swapObservations.removeAll { $0.capturedAt < cutoff }
        swapObservations.append(SwapObservation(capturedAt: capturedAt, bytes: bytes))
        if swapObservations.count > sampleCapacity {
            swapObservations.removeFirst(swapObservations.count - sampleCapacity)
        }
    }

    private func swapGrowthBytes() -> UInt64 {
        swapObservations.reduce(UInt64.zero) { total, observation in
            let (sum, overflow) = total.addingReportingOverflow(observation.bytes)
            return overflow ? .max : sum
        }
    }

    /// The oldest sample still holding bytes, which is where the growth the rule
    /// is about began. A window of zeroes has no beginning to name: the samples in
    /// it are real, but nothing in them is the trouble.
    private func swapGrowthSince() -> Date? {
        swapObservations.first { $0.bytes > 0 }?.capturedAt
    }

    private func countedProcesses(
        identities: [ProcessIdentity],
        observedAt: Date
    ) -> (count: Int, earliestStart: Date?) {
        var count = 0
        var earliest: TimeInterval?
        for identity in identities {
            let startedAt = TimeInterval(identity.startTime) / 1_000_000
            let age = observedAt.timeIntervalSince1970 - startedAt
            guard age >= 0, age <= processWindow else { continue }
            count += 1
            earliest = min(earliest ?? startedAt, startedAt)
        }
        return (count, earliest.map { Date(timeIntervalSince1970: $0) })
    }
}
