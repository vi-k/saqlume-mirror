#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import XCTest
@testable import SaqlumeCore

final class RuleWindowTrackerTests: XCTestCase {
    func testSumsSwapDeltasObservedInsideTheFiveMinuteWindow() throws {
        var tracker = RuleWindowTracker()
        let start = Date(timeIntervalSince1970: 1_000_000)

        _ = tracker.windows(host: try host(at: start, swapDelta: 100), processIdentities: [])
        _ = tracker.windows(
            host: try host(at: start.addingTimeInterval(5), swapDelta: 250),
            processIdentities: []
        )
        let windows = tracker.windows(
            host: try host(at: start.addingTimeInterval(10), swapDelta: 400),
            processIdentities: []
        )

        XCTAssertEqual(windows.swapGrowthBytesInLastFiveMinutes, 750)
    }

    func testForgetsSwapDeltasOlderThanTheFiveMinuteWindow() throws {
        var tracker = RuleWindowTracker()
        let start = Date(timeIntervalSince1970: 1_000_000)

        _ = tracker.windows(host: try host(at: start, swapDelta: 1_000), processIdentities: [])
        let windows = tracker.windows(
            host: try host(at: start.addingTimeInterval(301), swapDelta: 7),
            processIdentities: []
        )

        XCTAssertEqual(windows.swapGrowthBytesInLastFiveMinutes, 7)
    }

    /// Till the samples reach five minutes back, a sum that stopped growing says
    /// nothing of what grew before the helper started (task 383).
    func testSaysWhetherItsSamplesReachTheWholeSwapWindowBack() throws {
        var tracker = RuleWindowTracker()
        let start = Date(timeIntervalSince1970: 1_000_000)
        func isComplete(_ seconds: TimeInterval) throws -> Bool {
            tracker.windows(
                host: try host(at: start.addingTimeInterval(seconds), swapDelta: 0), processIdentities: []
            ).isSwapWindowComplete
        }
        XCTAssertFalse(try isComplete(0))
        XCTAssertFalse(try isComplete(295))
        XCTAssertTrue(try isComplete(300))
        XCTAssertTrue(try isComplete(900))
    }

    func testCountsOnlyProcessesStartedInsideTheTwoMinuteWindow() throws {
        var tracker = RuleWindowTracker()
        let now = Date(timeIntervalSince1970: 1_000_000)
        let identities = [
            identity(pid: 1, startedAt: now.addingTimeInterval(-1)),
            identity(pid: 2, startedAt: now.addingTimeInterval(-119)),
            identity(pid: 3, startedAt: now.addingTimeInterval(-121)),
            identity(pid: 4, startedAt: now.addingTimeInterval(-3_600)),
        ]

        let windows = tracker.windows(
            host: try host(at: now, swapDelta: 0),
            processIdentities: identities
        )

        XCTAssertEqual(windows.newProcessCountInLastTwoMinutes, 2)
    }

    func testCountsNoProcessesWhenEveryStartTimeIsInTheFuture() throws {
        var tracker = RuleWindowTracker()
        let now = Date(timeIntervalSince1970: 1_000_000)

        let windows = tracker.windows(
            host: try host(at: now, swapDelta: 0),
            processIdentities: [identity(pid: 9, startedAt: now.addingTimeInterval(60))]
        )

        XCTAssertEqual(windows.newProcessCountInLastTwoMinutes, 0)
    }

    func testKeepsSwapHistoryBoundedWhenSamplesArriveFasterThanTheWindow() throws {
        var tracker = RuleWindowTracker(sampleCapacity: 4)
        let start = Date(timeIntervalSince1970: 1_000_000)

        var windows = RuleWindows(
            swapGrowthBytesInLastFiveMinutes: 0,
            newProcessCountInLastTwoMinutes: 0
        )
        for step in 0..<10 {
            windows = tracker.windows(
                host: try host(
                    at: start.addingTimeInterval(TimeInterval(step) / 100),
                    swapDelta: 10
                ),
                processIdentities: []
            )
        }

        XCTAssertEqual(windows.swapGrowthBytesInLastFiveMinutes, 40)
    }

    func testSaturatesSwapGrowthInsteadOfTrappingOnOverflow() throws {
        var tracker = RuleWindowTracker()
        let start = Date(timeIntervalSince1970: 1_000_000)
        let huge = UInt64(Int64.max)

        _ = tracker.windows(host: try host(at: start, swapDelta: huge), processIdentities: [])
        _ = tracker.windows(
            host: try host(at: start.addingTimeInterval(1), swapDelta: huge),
            processIdentities: []
        )
        let windows = tracker.windows(
            host: try host(at: start.addingTimeInterval(2), swapDelta: huge),
            processIdentities: []
        )

        XCTAssertEqual(windows.swapGrowthBytesInLastFiveMinutes, .max)
    }

    /// What the alarm quotes is a sum over five minutes, so the trouble it reports
    /// began with the first sample that put bytes into that sum — not with the
    /// cycle that noticed. On 2026-09-11 the two were two minutes apart.
    func testNamesTheFirstSampleThatPutBytesIntoTheWindow() throws {
        var tracker = RuleWindowTracker()
        let start = Date(timeIntervalSince1970: 1_000_000)

        _ = tracker.windows(host: try host(at: start, swapDelta: 0), processIdentities: [])
        _ = tracker.windows(
            host: try host(at: start.addingTimeInterval(5), swapDelta: 100),
            processIdentities: []
        )
        let windows = tracker.windows(
            host: try host(at: start.addingTimeInterval(10), swapDelta: 250),
            processIdentities: []
        )

        XCTAssertEqual(windows.swapGrowthSince, start.addingTimeInterval(5))
    }

    /// A window of nothing has no beginning to name, and naming the oldest sample
    /// in it would date a trouble that never happened.
    func testNamesNoSwapStartWhenNothingGrewInsideTheWindow() throws {
        var tracker = RuleWindowTracker()
        let start = Date(timeIntervalSince1970: 1_000_000)

        _ = tracker.windows(host: try host(at: start, swapDelta: 0), processIdentities: [])
        let windows = tracker.windows(
            host: try host(at: start.addingTimeInterval(5), swapDelta: 0),
            processIdentities: []
        )

        XCTAssertNil(windows.swapGrowthSince)
    }

    /// The beginning moves with the window: once the sample that set it is too old
    /// to count, it is too old to date anything either.
    func testMovesTheSwapStartOnWhenTheSampleThatSetItLeavesTheWindow() throws {
        var tracker = RuleWindowTracker()
        let start = Date(timeIntervalSince1970: 1_000_000)

        _ = tracker.windows(host: try host(at: start, swapDelta: 1_000), processIdentities: [])
        let windows = tracker.windows(
            host: try host(at: start.addingTimeInterval(301), swapDelta: 7),
            processIdentities: []
        )

        XCTAssertEqual(windows.swapGrowthSince, start.addingTimeInterval(301))
    }

    /// The same question on the other window: a burst of processes began when the
    /// oldest process it counts began, not when the count crossed the band.
    func testNamesTheEarliestProcessCountedInsideTheTwoMinuteWindow() throws {
        var tracker = RuleWindowTracker()
        let now = Date(timeIntervalSince1970: 1_000_000)

        let windows = tracker.windows(
            host: try host(at: now, swapDelta: 0),
            processIdentities: [
                identity(pid: 1, startedAt: now.addingTimeInterval(-1)),
                identity(pid: 2, startedAt: now.addingTimeInterval(-119)),
                identity(pid: 3, startedAt: now.addingTimeInterval(-121)),
            ]
        )

        let since = try XCTUnwrap(windows.newProcessesSince)
        XCTAssertEqual(
            since.timeIntervalSince1970,
            now.addingTimeInterval(-119).timeIntervalSince1970,
            accuracy: 0.001
        )
    }

    private func host(at date: Date, swapDelta: UInt64) throws -> HostSample {
        try HostSample(
            capturedAt: date,
            cpuPercent: MachineCPUShare(percent: 1),
            memoryUsedBytes: 1,
            memoryTotalBytes: 2,
            swapDeltaBytes: swapDelta
        )
    }

    private func identity(pid: Int32, startedAt: Date) -> ProcessIdentity {
        ProcessIdentity(
            pid: pid,
            startTime: UInt64(startedAt.timeIntervalSince1970 * 1_000_000),
            uid: getuid()
        )
    }
}
