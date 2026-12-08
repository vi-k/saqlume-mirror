import Foundation
import XCTest
@testable import SaqlumeCore

/// A helper that has not counted its agents yet does not tell the sleep
/// controller there are none.
///
/// Every run decides about sleep before its first process scan, and in the
/// agents-only mode that zero asks for a release that may wait. The wait is
/// five seconds; a first scan has taken four to eight on a loaded machine and
/// up to eighteen seconds of cycle in the first half minute after a start. A
/// helper restarted under a closed lid it was holding then let the inherited
/// hold go with its agents still running: `tool/sleep_model/`, world
/// `slow_scan`.
final class SleepFirstCountTests: XCTestCase {
    func testAHelperStillOnItsFirstScanLetsNothingGo() async throws {
        let controller = RecordingSleepController()
        let fixture = try Self.fixture(controller)
        defer { fixture.remove() }
        let running = try await fixture.start()
        let before = controller.intents.count

        let gate = fixture.processProvider.holdNextScan()
        let daemon = running.daemon
        let cycle = Task { await daemon.runSamplingCycle() }
        await withCheckedContinuation { scanning in
            DispatchQueue.global().async {
                gate.entered.wait()
                scanning.resume()
            }
        }
        let duringTheScan = Array(controller.intents.dropFirst(before))
        gate.open.signal()
        await cycle.value
        let counted = try XCTUnwrap(controller.intents.last)
        await running.runtime.shutdown()

        XCTAssertFalse(
            duringTheScan.contains { $0.releaseMayWait },
            "a zero nobody counted reached the controller: \(duringTheScan)"
        )
        XCTAssertTrue(counted.releaseMayWait, "a counted zero lets the hold go")
    }

    /// A scan that fails counts nothing either: the helper keeps what it
    /// found standing until a scan succeeds.
    func testAFailedScanCountsNoAgents() async throws {
        let controller = RecordingSleepController()
        let fixture = try Self.fixture(controller)
        defer { fixture.remove() }
        let running = try await fixture.start()
        let before = controller.intents.count
        fixture.processProvider.fail(with: LibprocProcessError.operationFailed(
            operation: "proc_listpids", pid: nil, code: EPERM
        ))

        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()
        let afterFailures = Array(controller.intents.dropFirst(before))
        await running.runtime.shutdown()

        XCTAssertFalse(
            afterFailures.contains { $0.releaseMayWait },
            "a failed scan counted no agents: \(afterFailures)"
        )
    }

    /// With monitoring off the helper counts nobody by choice, and the zero is
    /// the answer: the release goes ahead as before.
    func testWithMonitoringOffTheZeroIsTheAnswer() async throws {
        let controller = RecordingSleepController()
        let fixture = try DaemonFixture(
            settings: Settings(
                sleepMode: .agentsOnly,
                lidHoldEnabled: true,
                monitoringEnabled: false
            ),
            sleepController: { _ in controller },
            clamshell: FixtureClamshell(closed: true)
        )
        defer { fixture.remove() }
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        let intent = try XCTUnwrap(controller.intents.last)
        await running.runtime.shutdown()

        XCTAssertTrue(intent.releaseMayWait)
    }

    private static func fixture(_ controller: RecordingSleepController) throws -> DaemonFixture {
        try DaemonFixture(
            settings: Settings(
                sleepMode: .agentsOnly,
                lidHoldEnabled: true,
                monitoringEnabled: true
            ),
            processes: [[]],
            sleepController: { _ in controller },
            clamshell: FixtureClamshell(closed: true)
        )
    }
}
