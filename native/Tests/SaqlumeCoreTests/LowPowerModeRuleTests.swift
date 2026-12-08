import Foundation
import XCTest
@testable import SaqlumeCore

/// The rule that says macOS has Low Power Mode on.
///
/// Asked for by the owner on 2026-11-04. The mode was not what held the helper
/// that evening, but it slows the processor and every agent with it.
final class LowPowerModeRuleTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_777_000_000)

    /// Opened as a warning, and only the opening reaches the phone: the mode is
    /// the owner's own switch, and its going off is what he just did.
    func testItOpensWhileOnAndClosesQuietlyWhenOff() throws {
        let engine = RuleEngine(rules: [DefaultRules.lowPowerMode])
        var seen: [RuleTransition] = []
        for (offset, on) in [(0.0, true), (5, true), (10, false)] {
            let at = base.addingTimeInterval(offset)
            seen += engine.evaluate(input: try input(at: at, lowPowerMode: on), at: at)
                .filter { $0.kind != .updated }
        }

        XCTAssertEqual(seen.map(\.kind), [.opened, .recovered])
        XCTAssertEqual(seen.first?.severity, .warning)
        XCTAssertEqual(seen.map { $0.reason?.code }, [.lowPowerModeOn, .lowPowerModeOff])
        XCTAssertEqual(seen.map(\.isAnnounced), [true, false])
    }

    func testOffIsNothingToSay() throws {
        let engine = RuleEngine(rules: [DefaultRules.lowPowerMode])

        XCTAssertTrue(engine.evaluate(input: try input(at: base, lowPowerMode: false), at: base).isEmpty)
    }

    /// A cycle that could not tell leaves an open incident as it is.
    func testNoReadingIsNotOff() throws {
        let engine = RuleEngine(rules: [DefaultRules.lowPowerMode])
        XCTAssertEqual(
            engine.evaluate(input: try input(at: base, lowPowerMode: true), at: base).map(\.kind),
            [.opened]
        )
        let later = base.addingTimeInterval(5)

        XCTAssertTrue(engine.evaluate(input: try input(at: later, lowPowerMode: nil), at: later).isEmpty)
    }

    /// The seam the product ships with: the daemon's own reading, once a cycle.
    func testTheDaemonReadsTheMode() async throws {
        let fixture = try DaemonFixture(lowPowerMode: true)
        defer { fixture.remove() }
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()

        let opened = await fixture.waitForIncident(ruleID: "low_power_mode")
        XCTAssertTrue(opened)
        let connection = try SQLiteConnection(at: fixture.databaseURL)
        let rows = try await connection.textColumn(
            "SELECT opened_message FROM incidents WHERE rule_id = ?",
            parameters: [.text("low_power_mode")]
        )
        await connection.close()
        XCTAssertEqual(
            rows,
            ["Low Power Mode is on: the processor runs slower, and the agents with it"]
        )
        await running.runtime.shutdown()
    }

    private func input(at date: Date, lowPowerMode: Bool?) throws -> RuleInput {
        RuleInput(
            host: try HostSample(
                capturedAt: date,
                cpuPercent: MachineCPUShare(percent: 0),
                memoryUsedBytes: 0,
                memoryTotalBytes: 1
            ),
            swapGrowthBytesInLastFiveMinutes: nil,
            newProcessCountInLastTwoMinutes: nil,
            agents: nil,
            lowPowerMode: lowPowerMode,
            sensitivities: [DefaultRules.lowPowerMode.id: .medium]
        )
    }
}
