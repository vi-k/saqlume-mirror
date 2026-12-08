import Foundation
@testable import SaqlumeCore
import XCTest

/// A sampling cycle holds the daemon's actor until its first await, and every
/// route of the window waits behind it. On 2026-10-27 the cycle ran 40 to 118
/// seconds under load and the window's `set_owner_terminal` stood in that
/// queue, while the journal said nothing of the cycle at all.
final class SlowCycleJournalTests: XCTestCase {
    func testASlowCycleIsNotedWithHowLongItHeldTheDaemon() async throws {
        let fixture = try DaemonFixture(slowCycleThreshold: .zero)
        defer { fixture.remove() }
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()

        let cycles = try Self.slowCycles(in: fixture)
        XCTAssertEqual(cycles.count, 1)
        XCTAssertNotNil(cycles.first?["duration_ms"] as? Double)
        XCTAssertNotNil(cycles.first?["held_ms"] as? Double)
        XCTAssertEqual(cycles.first?["component"] as? String, "sampling")
        await running.runtime.shutdown()
    }

    /// Which part of the cycle took the time: on 2026-11-04 the journal said
    /// the cycle held the daemon 84 seconds and nothing of where they went.
    func testASlowCycleSaysWhereTheTimeWent() async throws {
        let fixture = try DaemonFixture(slowCycleThreshold: .zero)
        defer { fixture.remove() }
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()

        let cycle = try XCTUnwrap(Self.slowCycles(in: fixture).last)
        for step in ["host_ms", "processes_ms", "reconcile_ms", "system_processes_ms"] {
            XCTAssertNotNil(cycle[step] as? Double, step)
        }
        await running.runtime.shutdown()
    }

    /// `ps` is a child process the cycle waits for, up to five seconds, and on
    /// 2026-11-04 it overran them twice while every route waited behind it.
    /// It runs beside the cycle now, and the daemon answers meanwhile.
    func testASlowPsDoesNotHoldTheDaemon() async throws {
        let fixture = try DaemonFixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        fixture.systemProcesses.takes(1.5)

        let cycle = Task { await running.daemon.runSamplingCycle() }
        try await Task.sleep(for: .milliseconds(300))
        let asked = ContinuousClock.now
        _ = try await running.daemon.handle(.describeRules)
        let waited = ContinuousClock.now - asked
        await cycle.value

        XCTAssertLessThan(waited, .milliseconds(700))
        await running.runtime.shutdown()
    }

    /// The scan of the processes walks every process of the owner through
    /// `libproc`, and on 2026-11-04 it took four to eight seconds a cycle on
    /// a loaded machine while every route of the window waited behind it.
    /// It runs off the daemon now, and the daemon answers meanwhile.
    func testASlowProcessScanDoesNotHoldTheDaemon() async throws {
        let fixture = try DaemonFixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        let gate = fixture.processProvider.holdNextScan()

        let cycle = Task { await running.daemon.runSamplingCycle() }
        await withCheckedContinuation { scanning in
            DispatchQueue.global().async {
                gate.entered.wait()
                scanning.resume()
            }
        }
        let daemon = running.daemon
        let answer = Task {
            _ = try await daemon.handle(.describeRules)
            return ContinuousClock.now
        }
        try await Task.sleep(for: .milliseconds(500))
        let opened = ContinuousClock.now
        gate.open.signal()
        let answered = try await answer.value
        await cycle.value

        XCTAssertLessThan(answered, opened, "the route waited for the scan")
        await running.runtime.shutdown()
    }

    /// Listing Claude Code's jobs reads a directory and a file a job: it ran
    /// on the daemon until 2026-11-18, and every route waited behind it.
    func testASlowListingOfJobsDoesNotHoldTheDaemon() async throws {
        let fixture = try DaemonFixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        let gate = fixture.claudeJobs.holdNextListing()

        let cycle = Task { await running.daemon.runSamplingCycle() }
        await withCheckedContinuation { listing in
            DispatchQueue.global().async {
                gate.entered.wait()
                listing.resume()
            }
        }
        let daemon = running.daemon
        let answer = Task {
            _ = try await daemon.handle(.describeRules)
            return ContinuousClock.now
        }
        try await Task.sleep(for: .milliseconds(500))
        let opened = ContinuousClock.now
        gate.open.signal()
        let answered = try await answer.value
        await cycle.value

        XCTAssertLessThan(answered, opened, "the route waited for the listing")
        await running.runtime.shutdown()
    }

    /// The time the scan ran off the daemon is not time the cycle held it.
    func testTheScanOffTheDaemonIsNotCountedAsHeld() async throws {
        let fixture = try DaemonFixture(slowCycleThreshold: .zero)
        defer { fixture.remove() }
        let running = try await fixture.start()
        let gate = fixture.processProvider.holdNextScan()

        let cycle = Task { await running.daemon.runSamplingCycle() }
        await withCheckedContinuation { scanning in
            DispatchQueue.global().async {
                gate.entered.wait()
                Thread.sleep(forTimeInterval: 1)
                gate.open.signal()
                scanning.resume()
            }
        }
        await cycle.value

        let last = try XCTUnwrap(Self.slowCycles(in: fixture).last)
        let held = try XCTUnwrap(last["held_ms"] as? Double)
        let processes = try XCTUnwrap(last["processes_ms"] as? Double)
        XCTAssertGreaterThanOrEqual(processes, 1000)
        XCTAssertLessThan(held, 500)
        await running.runtime.shutdown()
    }

    func testAnOrdinaryCycleIsNotNoted() async throws {
        let fixture = try DaemonFixture()
        defer { fixture.remove() }
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()

        XCTAssertEqual(try Self.slowCycles(in: fixture).count, 0)
        await running.runtime.shutdown()
    }

    private static func slowCycles(in fixture: DaemonFixture) throws -> [[String: Any]] {
        let journal = fixture.root
            .appendingPathComponent("logs", isDirectory: true)
            .appendingPathComponent(DiagnosticsLogger.activeFilename)
        let text = (try? String(contentsOf: journal, encoding: .utf8)) ?? ""
        return try text.split(separator: "\n").compactMap { line in
            let record = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
            return record?["status"] as? String == "slow_cycle" ? record : nil
        }
    }
}
