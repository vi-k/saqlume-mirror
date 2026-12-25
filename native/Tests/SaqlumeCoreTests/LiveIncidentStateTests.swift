import Foundation
@testable import SaqlumeCore
import XCTest

final class LiveIncidentStateTests: XCTestCase {
    func testRecoveredIncidentChurnLeavesOnlyBoundedActiveState() {
        var state = LiveIncidentState(capacity: 32)
        let openedAt = Date(timeIntervalSince1970: 1_700_000_000)

        for index in 0..<10_000 {
            state.apply(incident(
                id: "incident-\(index)",
                status: "active",
                openedAt: openedAt.addingTimeInterval(Double(index))
            ))
            XCTAssertLessThanOrEqual(state.snapshot.count, 32)
        }
        for index in 0..<10_000 {
            state.apply(incident(
                id: "incident-\(index)",
                status: "recovered",
                openedAt: openedAt.addingTimeInterval(Double(index))
            ))
        }

        XCTAssertEqual(state.snapshot, [])
    }

    // The live state holds the same line the upsert holds: an incident opens once,
    // and the observation that updates it has no business rewriting why it opened.
    func testAnUpdateLeavesTheEvidenceTheIncidentOpenedWith() {
        var state = LiveIncidentState(capacity: 8)
        let openedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let opening = Incident(
            id: "incident-1",
            ruleID: "suspected_agent_loop",
            severity: "warning",
            status: "active",
            message: "Agent is using 3.20 cores; last hook progress was 1240 seconds ago.",
            openedAt: openedAt
        )

        state.apply(opening)
        state.apply(Incident(
            id: "incident-1",
            ruleID: "suspected_agent_loop",
            severity: "warning",
            status: "active",
            message: "Agent is using 2.10 cores; last hook progress was 1800 seconds ago.",
            openedAt: openedAt
        ))

        let held = try? XCTUnwrap(state.snapshot.first)
        XCTAssertEqual(
            held?.message,
            "Agent is using 2.10 cores; last hook progress was 1800 seconds ago."
        )
        XCTAssertEqual(
            held?.openedMessage,
            "Agent is using 3.20 cores; last hook progress was 1240 seconds ago."
        )
    }

    func testOversizedSnapshotReturnsSanitizedStructuredFailure() async throws {
        let hugeIncident = Incident(
            id: "huge",
            ruleID: "disk-space",
            severity: "warning",
            status: "active",
            message: asciiRepeating("x", count: 1_100_000),
            openedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let snapshot = Snapshot(
            capturedAt: Date(timeIntervalSince1970: 1_700_000_000),
            host: try HostSample(
                capturedAt: Date(timeIntervalSince1970: 1_700_000_000),
                cpuPercent: MachineCPUShare(percent: 10),
                memoryUsedBytes: 10,
                memoryTotalBytes: 100
            ),
            agents: [],
            incidents: [hugeIncident],
            settings: Settings(sleepMode: .agentsOnly),
            trackerWorkflowMark: 0, trackerDirectoryMark: 0
        )
        let router = RequestRouter(snapshot: snapshot)

        let response = await router.handle(RequestEnvelope(
            requestID: "snapshot-too-large",
            type: "get_snapshot",
            payload: [:]
        ))

        XCTAssertNil(response.payload)
        XCTAssertEqual(response.error?.code, "snapshot_too_large")
        XCTAssertEqual(response.error?.message, "The live snapshot exceeds the safe IPC limit")
    }

    private func incident(id: String, status: String, openedAt: Date) -> Incident {
        Incident(
            id: id,
            ruleID: "cpu-saturation",
            severity: "warning",
            status: status,
            message: id,
            openedAt: openedAt
        )
    }
}
