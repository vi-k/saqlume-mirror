import Foundation
import XCTest

@testable import SaqlumeCore

/// The queues saqlume shows and does not keep (task 604): asked for by a
/// session, allowed by the owner's press alone.
final class OutsideQueueDaemonTests: QueueDaemonCase {
    private let line = "~/bin/cluster list --json"

    func testOnlyAPressAllowsAQueueToBeShown() async throws {
        let before = await outside()
        XCTAssertEqual(before, [])
        try await hear("показывай cluster, команда ~/bin/cluster list --json")
        try await refused("queue_owner_press") { try await self.show("cluster", self.line) }
        try await hear("да, показывай cluster")
        try await refused("queue_owner_press") { try await self.show("cluster", self.line) }
        let ask = try await one()
        XCTAssertEqual([ask.project, ask.name, ask.outside, ask.sessionName], ["", "cluster", line, "lead"])
        XCTAssertEqual(ask.kind, .make)
        XCTAssertNil(ask.places)
        let none = await outside()
        XCTAssertEqual(none, [])

        try await press(.answerQueueProposal(id: ask.id, allow: true))
        let shown = try await XCTUnwrapAsync(await outside()?.first)
        XCTAssertEqual([shown.name, shown.command, shown.allowed.sessionName], ["cluster", line, "lead"])
        XCTAssertNil(shown.allowed.words)
        let left = await proposals()
        XCTAssertEqual(left, [])
        let again = try await show("cluster", "  \(line)\n")
        XCTAssertEqual(again.payload["allowed"], .bool(true))
        // It is every project's, and its command nobody's to read there.
        let told = try await describe(4_344)
        XCTAssertEqual(told.payload["outside"], .array([.string("cluster")]))
        XCTAssertFalse("\(told.payload)".contains("bin/cluster"))
        XCTAssertEqual(store.all(), [])
    }

    func testAPressOnOneOfTwoLeavesTheOther() async throws {
        try await refused("queue_owner_press") { try await self.show("one", "a") }
        try await refused("queue_owner_press") { try await self.show("two", "b", by: 4_344) }
        let asked = await proposals()
        XCTAssertEqual(asked.map(\.name), ["one", "two"])
        try await press(.answerQueueProposal(id: asked[1].id, allow: true))
        let shown = await outside()
        XCTAssertEqual(shown?.map(\.name), ["two"])
        let left = await proposals()
        XCTAssertEqual(left.map(\.name), ["one"])
    }

    /// Two commands under one name: the press is of the one that was shown.
    func testAPressIsOfTheCommandItWasShownWith() async throws {
        try await refused("queue_owner_press") { try await self.show("ci", "a") }
        try await refused("queue_owner_press") { try await self.show("ci", "b", by: 4_344) }
        let asked = await proposals()
        try await press(.answerQueueProposal(id: asked[0].id, allow: true))
        try await refused("queue_proposal_gone") {
            try await self.press(.answerQueueProposal(id: asked[1].id, allow: true))
        }
        let shown = await outside()
        XCTAssertEqual(shown?.map(\.command), ["a"])

        try await refused("queue_owner_press") { try await self.show("ci", "c") }
        let change = try await one()
        XCTAssertEqual(change.kind, .change)
        XCTAssertEqual([change.outside, change.outsideWas], ["c", "a"])
        try await press(.answerQueueProposal(id: change.id, allow: true))
        let changed = await outside()
        XCTAssertEqual(changed?.map(\.command), ["c"])
    }

    func testADeclinedOneIsNotAskedAgainTillTheOwnerWrites() async throws {
        try await refused("queue_owner_press") { try await self.show("ci", "a") }
        try await press(.answerQueueProposal(id: one().id, allow: false))
        try await refused("queue_declined") { try await self.show("ci", "a") }
        let none = await proposals()
        XCTAssertEqual(none, [])
        try await hear("всё-таки покажи")
        try await refused("queue_owner_press") { try await self.show("ci", "a") }
        _ = try await one()
    }

    func testItIsTakenOffByAPressOfEitherKind() async throws {
        try await refused("queue_unknown") { try await self.show("ci", nil, remove: true) }
        try await allow("ci", "a")
        try await refused("queue_owner_press") { try await self.show("ci", nil, remove: true) }
        let ask = try await one()
        XCTAssertEqual(ask.kind, .remove)
        XCTAssertEqual(ask.outsideWas, "a")
        try await press(.answerQueueProposal(id: ask.id, allow: true))
        var shown = await outside()
        XCTAssertEqual(shown, [])

        try await allow("ci", "a")
        try await refused("queue_owner_press") { try await self.show("ci", "b") }
        for pid in [Int32(4_142), 700] {
            do {
                _ = try await running.daemon.handle(.removeOutsideQueue(name: "ci"), context: caller(pid))
                XCTFail("\(pid)")
            } catch is any HelperRouteFailure {}
        }
        try await press(.removeOutsideQueue(name: "ci"))
        shown = await outside()
        XCTAssertEqual(shown, [])
        // The change was of a queue that is no more.
        let left = await proposals()
        XCTAssertEqual(left, [])
        try await refused("queue_unknown") { try await self.press(.removeOutsideQueue(name: "ci")) }
    }

    func testWhatCannotBeShownIsRefusedInWords() async throws {
        try await refused("queue_bad_name") { try await self.show("Cluster", "a") }
        for bad in [nil, "", "  \n", "a\nb", "a\u{2028}b", "a\0b", String(repeating: "a", count: 501)] {
            try await refused("queue_bad_command") { try await self.show("ci", bad) }
        }
        try await refused("not_in_a_session") { try await self.show("ci", "a", by: 700) }
        for at in 0..<OutsideQueue.most { try await allow("q\(at)", "a") }
        try await refused("queue_too_many") { try await self.show("ci", "a") }
        try await refused("queue_owner_press") { try await self.show("q1", "b") }
    }

    func testAHelperStartedAgainKeepsThemAndWhatIsAsked() async throws {
        try await own("lead")
        try await allow("ci", "a")
        try await refused("queue_owner_press") { try await self.show("ci", "b") }
        await running.runtime.shutdown()
        running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let shown = await outside()
        XCTAssertEqual(shown?.map(\.command), ["a"])
        let ask = try await one()
        XCTAssertEqual([ask.outside, ask.outsideWas], ["b", "a"])
        try await press(.answerQueueProposal(id: ask.id, allow: true))
        let changed = await outside()
        XCTAssertEqual(changed?.map(\.command), ["b"])
    }

    func testTheSessionIsToldOfThePress() async throws {
        try await own("lead")
        fixture.clock.advance(by: 5)
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "PreToolUse", sessionID: Self.first, cwdBasename: "app",
            timestamp: fixture.clock.now())), context: .inProcess)
        await running.daemon.runSamplingCycle()
        try await allow("ci", "a")
        let told = await note()
        XCTAssertTrue(told?.contains("the owner allowed it: queue ci is shown in saqlume's window") == true, told ?? "nil")
    }

    /// The owner may keep the block in another tab, where these words are
    /// read just the same.
    func testTheRefusalAllowsForAMovedBlock() {
        let told = QueueRefusal.ownerPress("ci", command: line, own: true).routeFailureMessage
        XCTAssertTrue(told.contains("in the Queues tab of saqlume's window unless the owner moved the block"), told)
        XCTAssertTrue(told.contains(line), told)
    }

    // MARK: - Parts

    @discardableResult
    private func show(
        _ name: String, _ command: String?, remove: Bool = false, by pid: Int32 = 4_142
    ) async throws -> HelperRouteResponse {
        try await running.daemon.handle(
            .showQueue(OutsideQueueRequest(name: name, command: command, remove: remove)), context: caller(pid))
    }

    private func allow(_ name: String, _ command: String) async throws {
        try await refused("queue_owner_press") { try await self.show(name, command) }
        try await press(.answerQueueProposal(id: one().id, allow: true))
    }

    @discardableResult
    private func press(_ request: HelperRouteRequest) async throws -> HelperRouteResponse {
        try await running.daemon.handle(request, context: caller(7_171))
    }

    private func outside() async -> [OutsideQueueShown]? { await running.daemon.shared.snapshot()?.outsideQueues }
    private func proposals() async -> [QueueProposalShown] {
        await running.daemon.shared.snapshot()?.queueProposals ?? []
    }

    private func one(line: UInt = #line) async throws -> QueueProposalShown {
        let all = await proposals()
        XCTAssertEqual(all.count, 1, line: line)
        return try XCTUnwrap(all.first, line: line)
    }

    private func XCTUnwrapAsync<T>(_ value: T?, line: UInt = #line) async throws -> T {
        try XCTUnwrap(value, line: line)
    }
}
