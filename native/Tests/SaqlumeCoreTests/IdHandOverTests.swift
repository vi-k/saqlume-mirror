import Foundation
import XCTest
@testable import SaqlumeCore

/// `/clear` renames what its process holds, and a conversation `/resume`d in
/// another process is its own there (task 179, tool/tracker_model, world
/// resume).
final class IdHandOverTests: XCTestCase {
    private let leftIn = ProcessIdentity(pid: 10, startTime: 1, uid: 501)
    private let resumedIn = ProcessIdentity(pid: 20, startTime: 2, uid: 501)

    /// `/clear` in one process and `/resume` of the same conversation in
    /// another within one cycle: each row's move names its process, and the
    /// desks rename only what that process holds (task 179).
    func testAConversationClearedWhileResumedElsewhereInOneCycleMoves() {
        var memory = ClaudeRowConversations()
        let start = Date(timeIntervalSince1970: 1_000)
        _ = memory.moves(of: [Self.claudeRow("p1", "a1"), Self.claudeRow("p2", "b1")], now: start)

        let moves = memory.moves(
            of: [Self.claudeRow("p1", "a2"), Self.claudeRow("p2", "a1")], now: start.addingTimeInterval(2))

        XCTAssertEqual(Set(moves.map(\.from)), ["a1", "b1"])
        XCTAssertTrue(moves.contains(ClaudeRowConversations.Move(from: "a1", to: "a2")))

        var fresh = ClaudeRowConversations()
        _ = fresh.moves(of: [Self.claudeRow("p1", "a1")], now: start)
        let withNewRow = fresh.moves(
            of: [Self.claudeRow("p1", "a2"), Self.claudeRow("p3", "a1")], now: start.addingTimeInterval(2))
        XCTAssertEqual(withNewRow, [ClaudeRowConversations.Move(from: "a1", to: "a2")])
    }

    /// A row of a Codex thread on a shared server has a made-up root (pid
    /// 0): no process of its own, so an id going on to it is nobody's
    /// elsewhere, and its hand-overs are of no known process (the first
    /// review of task 179).
    func testAThreadRowOfASharedServerHasNoProcessOfItsOwn() {
        let made = ProcessIdentity(pid: 0, startTime: 5, uid: 501)
        let thread = TrackedAgentSession(
            id: "thread", agentSessionID: "t2", vendor: .codex, rootIdentity: made,
            state: .waitingInput, stateSource: .hook, cwdBasename: "project", lastSeenAt: Date())
        XCTAssertNil(thread.ownProcess)
        XCTAssertEqual(Self.row("left", conversation: "a2", in: leftIn).ownProcess, leftIn)
    }

    /// A lease call under an id handed on from another process than the one
    /// it went on in is the conversation `/resume`d there: the phone is
    /// taken for the old id. From the process it went on in it lands under
    /// the new one.
    func testALeaseCallFromAnotherProcessUnderAnIdHandedOnIsItsOwn() async throws {
        let desk = DeviceLeaseDesk(
            store: NoLeases(), clock: { Date(timeIntervalSince1970: 1_000) }, isLive: { _ in true })
        let old = LeaseHolder.session(vendor: .claude, sessionID: "a1")
        let new = LeaseHolder.session(vendor: .claude, sessionID: "a2")
        _ = try await desk.rekey(from: old, to: new, process: leftIn)

        let theirs = await desk.current(old, process: resumedIn)
        let ours = await desk.current(old, process: leftIn)
        let nobodys = await desk.current(old)

        XCTAssertEqual(theirs, old)
        XCTAssertEqual(ours, new)
        XCTAssertEqual(nobodys, old)
    }

    /// Until the cycle ends, the registry names the old id one with the
    /// session that left it (`oneCaller`). Once the desk handed the id on in
    /// a known process, a lease under it is the conversation `/resume`d in
    /// another: the leaving session's drop leaves it standing (the second
    /// review of task 179).
    func testALeaseUnderAnIdHandedOnInAProcessIsNotTheLeavingSessions() async throws {
        let desk = DeviceLeaseDesk(
            store: NoLeases(), clock: { Date(timeIntervalSince1970: 1_000) }, isLive: { _ in true },
            oneCaller: { _, _ in true })
        let old = LeaseHolder.session(vendor: .claude, sessionID: "a1")
        let new = LeaseHolder.session(vendor: .claude, sessionID: "a2")
        _ = try await desk.rekey(from: old, to: new, process: leftIn)
        let phone = LeasablePhone(key: "R5", platform: .android, names: ["R5"], title: nil, connected: true)
        _ = try await desk.take(phone, by: old, process: resumedIn, for: nil, apps: nil, queue: false)

        let caller = await desk.caller(new, at: "R5", process: leftIn)
        let dropped = try await desk.dropOnly(by: new, process: leftIn)

        XCTAssertEqual(caller, new)
        XCTAssertNil(try dropped.get())
        let leases = await desk.snapshot().leases
        XCTAssertEqual(leases.map(\.holder), [old])
    }

    private static func row(_ id: String, conversation: String, in process: ProcessIdentity) -> TrackedAgentSession {
        TrackedAgentSession(
            id: id, agentSessionID: conversation, vendor: .claude, rootIdentity: process,
            state: .waitingInput, stateSource: .hook, cwdBasename: "project", lastSeenAt: Date()
        )
    }

    private static func claudeRow(_ id: String, _ conversation: String) -> ClaudeRowConversations.Row {
        ClaudeRowConversations.Row(id: id, vendor: .claude, conversation: conversation)
    }
}

/// A store with no leases: the cases hand ids on with nothing to move.
private struct NoLeases: DeviceLeaseStore {
    func all() async throws -> [DeviceLease] { [] }
    func save(_ lease: DeviceLease) async throws {}
    func delete(device: String) async throws {}
}
