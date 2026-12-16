import Foundation
import XCTest
@testable import SaqlumeCore

final class RuleTransitionOutboxTests: XCTestCase {
    func testIncidentAndTransitionAppendRollBackTogetherWhenOutboxWriteFails() async throws {
        let fixture = try RuleOutboxDatabaseFixture()
        defer { fixture.remove() }
        let store = try await PersistentPersistence.open(at: fixture.databaseURL)
        try await store.connection.executeScript(
            """
            CREATE TRIGGER reject_transition BEFORE INSERT ON rule_transition_outbox
            BEGIN SELECT RAISE(ABORT, 'injected outbox failure'); END;
            """
        )
        let transition = makeTransition(index: 1)

        do {
            try await store.commit(
                incident: makeIncident(from: transition),
                transition: transition
            )
            XCTFail("Expected the injected outbox insert to fail")
        } catch {
            // The observable contract is verified through the transaction rows below.
        }

        let incidentCount = try await store.connection.intScalar("SELECT COUNT(*) FROM incidents")
        let transitionCount = try await store.connection.intScalar(
            "SELECT COUNT(*) FROM rule_transition_outbox"
        )
        XCTAssertEqual(incidentCount, 0)
        XCTAssertEqual(transitionCount, 0)
        await store.close()
    }

    func testPersistentOutboxReplaysFIFOAcrossRestartAndAcknowledgesByStableID() async throws {
        let fixture = try RuleOutboxDatabaseFixture()
        defer { fixture.remove() }
        var expected: [RuleTransition] = []
        let store = try await PersistentPersistence.open(at: fixture.databaseURL)
        for index in 0..<3 {
            let transition = makeTransition(index: index)
            expected.append(transition)
            try await store.commit(
                incident: makeIncident(from: transition),
                transition: transition
            )
        }
        await store.close()

        let reopened = try await PersistentPersistence.open(at: fixture.databaseURL)
        let recovered = try await reopened.loadRuleTransitions(limit: 32)
        XCTAssertEqual(recovered, expected)
        XCTAssertEqual(Set(recovered.map(\.stableID)).count, 3)
        try await reopened.acknowledgeRuleTransition(stableID: recovered[0].stableID)
        let remaining = try await reopened.loadRuleTransitions(limit: 32)
        XCTAssertEqual(remaining, Array(expected.dropFirst()))
        await reopened.close()
    }

    func testBoundedMemoryPreservesOneHundredAndOneDistinctImportantTransitions() async throws {
        let memory = BoundedMemoryPersistence()
        for index in 0..<101 {
            let transition = makeTransition(index: index)
            try await memory.commit(
                incident: makeIncident(from: transition),
                transition: transition
            )
        }

        let retained = await memory.loadRuleTransitions(limit: 200)
        XCTAssertEqual(retained.count, 101)
        XCTAssertEqual(retained.map(\.incidentID), (0..<101).map { "incident-\($0)" })
        XCTAssertTrue(retained.allSatisfy { $0.kind != .updated })
    }

    private func makeTransition(index: Int) -> RuleTransition {
        let date = Date(timeIntervalSince1970: 2_000_000_000 + Double(index))
        return RuleTransition(
            kind: index.isMultiple(of: 3) ? .opened : (index.isMultiple(of: 3, offsetBy: 1) ? .escalated : .recovered),
            incidentID: "incident-\(index)",
            ruleID: "rule",
            targetIdentity: "target-\(index)",
            severity: index.isMultiple(of: 3, offsetBy: 1) ? .critical : .warning,
            message: "bounded transition \(index)",
            occurredAt: date,
            openedAt: date.addingTimeInterval(-1),
            // The moment the condition began, which is earlier than the opening
            // by the rule's wait. A transition that loses it on the way through
            // the outbox tells the owner the all-clear lasted less than the last
            // update said it had been holding — and every notification goes
            // through here, so losing it is not the rare case but the only one.
            heldSince: date.addingTimeInterval(-601),
            cooldown: 300
        )
    }

    private func makeIncident(from transition: RuleTransition) -> Incident {
        Incident(
            id: transition.incidentID,
            ruleID: transition.ruleID,
            severity: transition.severity.rawValue,
            status: transition.kind == .recovered ? "recovered" : "active",
            message: transition.message,
            openedAt: transition.openedAt
        )
    }
}

private struct RuleOutboxDatabaseFixture {
    let root: URL
    let databaseURL: URL

    init() throws {
        root = URL(fileURLWithPath: testTemporaryRoot).appendingPathComponent(
            "so-\(UUID().uuidString.prefix(8))",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        databaseURL = root.appendingPathComponent("saqlume.sqlite3")
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}

private extension BinaryInteger {
    func isMultiple(of divisor: Self, offsetBy offset: Self) -> Bool {
        (self - offset).isMultiple(of: divisor)
    }
}
