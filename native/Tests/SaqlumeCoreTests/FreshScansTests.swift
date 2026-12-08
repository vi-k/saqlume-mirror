import Foundation
import XCTest
@testable import SaqlumeCore

/// Requests that come together share one process scan, and none gets a scan
/// that began before it asked.
final class FreshScansTests: XCTestCase {
    /// A read that counts itself and stops at a gate until the case lets it on.
    private final class GatedRead: @unchecked Sendable {
        private let lock = NSLock()
        private var reads = 0
        private var gates: [Int: DispatchSemaphore] = [:]

        var count: Int { lock.withLock { reads } }

        func gate(_ number: Int) -> DispatchSemaphore {
            lock.withLock {
                if let gate = gates[number] { return gate }
                let gate = DispatchSemaphore(value: 0)
                gates[number] = gate
                return gate
            }
        }

        func callAsFunction() -> Int {
            let number = lock.withLock {
                reads += 1
                return reads
            }
            gate(number).wait()
            return number
        }
    }

    private func until(_ condition: @escaping () async -> Bool) async throws {
        for _ in 0..<500 {
            if await condition() { return }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
        XCTFail("never came")
    }

    func testCallersThatComeTogetherShareOneScan() async throws {
        let read = GatedRead()
        let scans = FreshScans { read() }
        let first = Task { try await scans.fresh() }
        try await until { read.count == 1 }

        let crowd = (0..<20).map { _ in Task { try await scans.fresh() } }
        try await until { await scans.asked == 21 }
        read.gate(1).signal()
        read.gate(2).signal()

        let firstGot = try await first.value
        var crowdGot: [Int] = []
        for caller in crowd { crowdGot.append(try await caller.value) }
        XCTAssertEqual(firstGot, 1)
        XCTAssertEqual(Set(crowdGot), [2], "the crowd waited for one scan")
        XCTAssertEqual(read.count, 2, "twenty one callers, two scans")
    }

    func testACallerDuringAScanGetsTheNextOne() async throws {
        let read = GatedRead()
        let scans = FreshScans { read() }
        let first = Task { try await scans.fresh() }
        try await until { read.count == 1 }

        // The running scan began before this caller asked, so it may hold no
        // trace of the caller's own script: it gets the next one.
        let late = Task { try await scans.fresh() }
        try await until { await scans.asked == 2 }
        read.gate(1).signal()
        try await until { read.count == 2 }
        read.gate(2).signal()

        let firstGot = try await first.value
        let lateGot = try await late.value
        XCTAssertEqual(firstGot, 1)
        XCTAssertEqual(lateGot, 2)
    }

    func testAFailedScanFailsItsCallersAndTheNextReadsAgain() async throws {
        struct Refused: Error {}
        let fails = Atomic(true)
        let scans = FreshScans { () throws -> Int in
            if fails.swap(false) { throw Refused() }
            return 7
        }
        do {
            _ = try await scans.fresh()
            XCTFail("the failed scan answered")
        } catch is Refused {}
        let next = try await scans.fresh()
        XCTAssertEqual(next, 7)
    }

    private final class Atomic: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Bool
        init(_ value: Bool) { self.value = value }
        func swap(_ new: Bool) -> Bool {
            lock.withLock {
                let old = value
                value = new
                return old
            }
        }
    }
}
