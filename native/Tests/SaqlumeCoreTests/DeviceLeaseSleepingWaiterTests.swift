import Foundation
import XCTest
@testable import SaqlumeCore

/// The queue for a phone and a session unloaded while it waits: the helper's
/// cycles over a session of Claude Code in a background job, whose process
/// goes and comes back as another (task 480).
final class DeviceLeaseSleepingWaiterTests: XCTestCase {
    /// The place of a session Claude Code unloaded for idling stands: from
    /// the cycle that misses its process, through the one that finds its
    /// conversation asleep, and on.
    func testThePlaceOfASessionUnloadedStands() async throws {
        let world = try await LeaseSleepWorld()
        try await world.queueUp()

        try await world.unload()
        for _ in 0..<4 {
            await world.cycle()
            let waiting = await world.waiting()
            XCTAssertEqual(waiting, [LeaseSleepWorld.waiter, LeaseSleepWorld.next])
        }
        await world.close()
    }

    /// The phone comes to the session asleep as to any other, the window
    /// shows it as one that waits, and its new process has the phone, the
    /// place and the note at once.
    func testThePhoneComesToASleepingSessionAndGoesToItsNewProcess() async throws {
        let world = try await LeaseSleepWorld()
        try await world.openWindow()
        try await world.queueUp()
        try await world.unload()
        for _ in 0..<3 { await world.cycle() }
        let queued = try await world.entry()
        XCTAssertEqual(queued.waiting.first?.holder.live, true)
        XCTAssertEqual(queued.waiting.first?.holder.name, "sleeper")
        let grey = await world.greyRow()
        XCTAssertEqual(queued.waiting.first?.holder.rowId, try XCTUnwrap(grey))

        try await world.drop(LeaseSleepWorld.holderRoot)
        await world.cycle()
        let given = await world.lease()
        XCTAssertEqual(given?.holder, LeaseSleepWorld.waiter)
        XCTAssertEqual(given?.claim, true)
        let shown = try await world.entry()
        XCTAssertEqual(shown.claim, true)
        XCTAssertEqual(shown.holder.live, true)
        XCTAssertEqual(shown.holder.rowId, grey, "the window finds whom to wake")

        world.wake()
        await world.cycle()
        let moved = await world.lease()
        XCTAssertEqual(moved?.process, LeaseSleepWorld.wokenRoot.identity)
        let note = try await world.borrowNote(process: LeaseSleepWorld.wokenRoot.identity)
        XCTAssertNotNil(note)
        try await world.take(LeaseSleepWorld.wokenRoot)
        let taken = await world.lease()
        XCTAssertEqual(taken?.holder, LeaseSleepWorld.waiter)
        XCTAssertEqual(taken?.claim, false)
        let waiting = await world.waiting()
        XCTAssertEqual(waiting, [LeaseSleepWorld.next])
        await world.close()
    }

    /// The session comes back before its turn: one place, its own, in the new
    /// process, and asking again makes no second.
    func testASessionBroughtBackStandsWhereItStoodOnce() async throws {
        let world = try await LeaseSleepWorld()
        try await world.queueUp()
        try await world.unload()
        for _ in 0..<3 { await world.cycle() }
        world.wake()
        await world.cycle()
        for _ in 0..<2 {
            let places = await world.places()
            XCTAssertEqual(places.map(\.holder), [LeaseSleepWorld.waiter, LeaseSleepWorld.next])
            XCTAssertEqual(places.first?.process, LeaseSleepWorld.wokenRoot.identity)
            try await world.take(LeaseSleepWorld.wokenRoot, wait: true)
        }
        await world.close()
    }

    /// Given the phone awake and unloaded before it took it: the phone waits
    /// for its new process, the note too.
    func testAPhoneGivenAndNotTakenWaitsForASessionUnloadedSince() async throws {
        let world = try await LeaseSleepWorld()
        try await world.openWindow()
        try await world.queueUp()
        try await world.drop(LeaseSleepWorld.holderRoot)
        try await world.unload()
        for _ in 0..<3 { await world.cycle() }
        let shown = try await world.entry()
        XCTAssertEqual(shown.claim, true)
        XCTAssertEqual(shown.holder.live, true)

        world.wake()
        await world.cycle()
        let moved = await world.lease()
        XCTAssertEqual(moved?.holder, LeaseSleepWorld.waiter)
        XCTAssertEqual(moved?.process, LeaseSleepWorld.wokenRoot.identity)
        let note = try await world.borrowNote(process: LeaseSleepWorld.wokenRoot.identity)
        XCTAssertNotNil(note)
        await world.close()
    }

    /// Told of the phone and unloaded before it took it: its new process is
    /// told anew when the window asks so, for as long as the phone is its to
    /// take, and not against the owner's wish.
    func testASessionUnloadedAfterItsNoteIsToldAnew() async throws {
        let world = try await LeaseSleepWorld()
        try await world.openWindow()
        try await world.queueUp()
        try await world.drop(LeaseSleepWorld.holderRoot)
        await world.cycle()
        func borrow(_ root: ProcessSnapshot, again: Bool) async throws -> JSONValue? {
            let note = try await world.borrowNote(process: root.identity, again: again)
            if case let .object(fields)? = note, case let .string(id)? = fields["id"] {
                _ = try await world.running.daemon.handle(
                    .grantNoticeDone(id: id), context: LeaseSleepWorld.windowCall)
            }
            return note
        }
        let first = try await borrow(LeaseSleepWorld.waiterRoot, again: false)
        XCTAssertNotNil(first)

        try await world.unload()
        for _ in 0..<3 { await world.cycle() }
        world.wake()
        await world.cycle()
        let plain = try await borrow(LeaseSleepWorld.wokenRoot, again: false)
        XCTAssertNil(plain)
        let anew = try await borrow(LeaseSleepWorld.wokenRoot, again: true)
        XCTAssertNotNil(anew)

        _ = try await world.running.daemon.handle(
            .handOverDeviceLease(device: LeaseSleepWorld.phone, to: .owner), context: LeaseSleepWorld.windowCall)
        let against = try await borrow(LeaseSleepWorld.wokenRoot, again: true)
        XCTAssertNil(against)
        await world.close()
    }

    /// Nobody brought it back: five minutes later the phone is the next one's
    /// and the place is gone, but the note stays for the session to read.
    func testAPhoneNotTakenInFiveMinutesGoesToTheNext() async throws {
        let world = try await LeaseSleepWorld()
        try await world.openWindow()
        world.fixture.clock.advance(by: DeviceLeaseBook.goneGrace + 1)
        try await world.queueUp()
        try await world.unload()
        for _ in 0..<3 { await world.cycle() }
        try await world.drop(LeaseSleepWorld.holderRoot)
        await world.cycle()
        world.fixture.clock.advance(by: DeviceLeaseBook.goneGrace - 1)
        await world.cycle()
        let still = await world.lease()
        XCTAssertEqual(still?.holder, LeaseSleepWorld.waiter)

        world.fixture.clock.advance(by: 2)
        await world.cycle()
        let passed = await world.lease()
        XCTAssertEqual(passed?.holder, LeaseSleepWorld.next)
        let waiting = await world.waiting()
        XCTAssertEqual(waiting, [])
        let box = try await world.box()
        XCTAssertNotNil(box.read(vendor: .claude, sessionID: LeaseSleepWorld.conversation))
        await world.close()
    }

    /// With the window closed nobody wakes the session: the phone passes it
    /// by and its place stands, first again once the window is back. A
    /// restart of the window is no closing.
    func testAClosedWindowPassesTheSleepingSessionBy() async throws {
        let world = try await LeaseSleepWorld()
        try await world.openWindow()
        try await world.queueUp()
        try await world.unload()
        for _ in 0..<3 { await world.cycle() }
        try await world.closeWindow()
        try await world.drop(LeaseSleepWorld.holderRoot)
        await world.cycle()
        let away = await world.lease()
        XCTAssertNil(away, "a window restarted comes back in a moment")
        let all = await world.waiting()
        XCTAssertEqual(all, [LeaseSleepWorld.waiter, LeaseSleepWorld.next])

        world.fixture.clock.advance(by: DeviceLeaseState.windowPatience + 1)
        await world.cycle()
        let passed = await world.lease()
        XCTAssertEqual(passed?.holder, LeaseSleepWorld.next)
        let kept = await world.waiting()
        XCTAssertEqual(kept, [LeaseSleepWorld.waiter])
        // Nor does it keep the one who has the phone from more of it.
        try await world.take(LeaseSleepWorld.nextRoot)
        world.fixture.clock.advance(by: 60)
        try await world.take(LeaseSleepWorld.nextRoot)
        let extended = await world.lease()
        XCTAssertEqual(
            extended?.until, world.fixture.clock.now().addingTimeInterval(DeviceLeaseBook.defaultTerm))

        try await world.openWindow()
        await world.cycle()
        try await world.drop(LeaseSleepWorld.nextRoot)
        let given = await world.lease()
        XCTAssertEqual(given?.holder, LeaseSleepWorld.waiter)
        await world.close()
    }

    /// The window closed after the phone was given: it goes to the next, the
    /// session is first in the queue again, and the note about the phone, not
    /// so any more, is gone.
    func testAPhoneGivenAsTheWindowClosedGoesOn() async throws {
        let world = try await LeaseSleepWorld()
        try await world.openWindow()
        try await world.queueUp()
        try await world.unload()
        for _ in 0..<3 { await world.cycle() }
        try await world.drop(LeaseSleepWorld.holderRoot)
        try await world.closeWindow()
        world.fixture.clock.advance(by: DeviceLeaseState.windowPatience + 1)
        await world.cycle()
        let passed = await world.lease()
        XCTAssertEqual(passed?.holder, LeaseSleepWorld.next)
        let kept = await world.waiting()
        XCTAssertEqual(kept, [LeaseSleepWorld.waiter])
        let box = try await world.box()
        XCTAssertNil(box.read(vendor: .claude, sessionID: LeaseSleepWorld.conversation))
        await world.close()
    }

    /// Whose place goes: a session not Saqlume's, one removed, one whose
    /// window says it is over.
    func testThePlaceGoesWithTheSession() async throws {
        let foreign = try await LeaseSleepWorld(own: false)
        try await foreign.queueUp()
        try await foreign.unload()
        for _ in 0..<2 { await foreign.cycle() }
        var waiting = await foreign.waiting()
        XCTAssertEqual(waiting, [LeaseSleepWorld.next])
        await foreign.close()

        let removed = try await LeaseSleepWorld()
        try await removed.queueUp()
        try await removed.unload()
        for _ in 0..<3 { await removed.cycle() }
        removed.fixture.claudeJobs.set([])
        await removed.cycle()
        waiting = await removed.waiting()
        XCTAssertEqual(
            waiting, [LeaseSleepWorld.waiter, LeaseSleepWorld.next], "a file read as it is written")
        for _ in 0..<WatchPace().looksToBeGone { await removed.cycle() }
        waiting = await removed.waiting()
        XCTAssertEqual(waiting, [LeaseSleepWorld.next])
        await removed.close()

        let over = try await LeaseSleepWorld()
        try await over.openWindow()
        try await over.queueUp()
        _ = try await over.running.daemon.handle(
            .leaveDeviceQueues(
                holder: LeaseSleepWorld.waiter, process: LeaseSleepWorld.waiterRoot.identity),
            context: LeaseSleepWorld.windowCall)
        waiting = await over.waiting()
        XCTAssertEqual(waiting, [LeaseSleepWorld.next])
        try await over.unload()
        for _ in 0..<3 { await over.cycle() }
        waiting = await over.waiting()
        XCTAssertEqual(waiting, [LeaseSleepWorld.next])
        await over.close()
    }

    /// Only the window says that a session is over.
    func testASessionMayNotTakeAnotherOutOfTheQueue() async throws {
        let world = try await LeaseSleepWorld()
        try await world.queueUp()
        do {
            _ = try await world.running.daemon.handle(
                .leaveDeviceQueues(holder: LeaseSleepWorld.waiter), context: LeaseSleepWorld.nextCall)
            XCTFail("a session took another out of the queue")
        } catch {}
        let waiting = await world.waiting()
        XCTAssertEqual(waiting, [LeaseSleepWorld.waiter, LeaseSleepWorld.next])
        await world.close()
    }

    /// The helper restarted while the session slept: its place stands, and
    /// the phone waits for the window to come to the new helper.
    func testThePlaceStandsOverARestartOfTheHelper() async throws {
        let world = try await LeaseSleepWorld()
        try await world.openWindow()
        try await world.queueUp()
        try await world.unload()
        for _ in 0..<3 { await world.cycle() }
        try await world.restart()
        for _ in 0..<4 { await world.cycle() }
        let waiting = await world.waiting()
        XCTAssertEqual(waiting, [LeaseSleepWorld.waiter, LeaseSleepWorld.next])

        try await world.drop(LeaseSleepWorld.holderRoot)
        await world.cycle()
        let free = await world.lease()
        XCTAssertNil(free)
        try await world.openWindow()
        await world.cycle()
        let given = await world.lease()
        XCTAssertEqual(given?.holder, LeaseSleepWorld.waiter)
        await world.close()
    }

    /// A conversation of Codex's that is Saqlume's by the window it was
    /// started from alone, in no list of the owner's, keeps its place too,
    /// from the first cycle of a helper on.
    func testAConversationOfCodexByOriginKeepsItsPlaceAsleep() async throws {
        let world = try await LeaseSleepWorld(threadByOrigin: true)
        try await world.queueUp()
        world.endNext()
        for _ in 0..<2 { await world.cycle() }
        let asleep = await world.waiting()
        XCTAssertEqual(asleep, [LeaseSleepWorld.waiter, LeaseSleepWorld.next])

        try await world.restart()
        for _ in 0..<3 { await world.cycle() }
        let waiting = await world.waiting()
        XCTAssertEqual(waiting, [LeaseSleepWorld.waiter, LeaseSleepWorld.next])
        await world.close()
    }

    /// A conversation of Codex's that its server let go waits as well, and
    /// loses its place once codex has it no more.
    func testAConversationOfCodexKeepsItsPlaceAsleep() async throws {
        let world = try await LeaseSleepWorld(ownThread: true)
        try await world.openWindow()
        try await world.queueUp()
        await world.cycle()
        world.endNext()
        for _ in 0..<4 {
            await world.cycle()
            let waiting = await world.waiting()
            XCTAssertEqual(waiting, [LeaseSleepWorld.waiter, LeaseSleepWorld.next])
        }
        let shown = try await world.entry()
        XCTAssertEqual(shown.waiting.last?.holder.live, true)
        XCTAssertNotNil(shown.waiting.last?.holder.rowId)

        world.fixture.codexThreads.set([:])
        for _ in 0..<4 { await world.cycle() }
        let waiting = await world.waiting()
        XCTAssertEqual(waiting, [LeaseSleepWorld.waiter])
        await world.close()
    }
}

/// A phone held by a Codex window, a session of Claude Code in a background
/// job of Saqlume's waiting for it, and another Codex window behind it.
final class LeaseSleepWorld: @unchecked Sendable {
    static let phone = "R5CX1234567"
    static let conversation = "5b2e6f1a-8c3d-4e7f-9a0b-1c2d3e4f5a6b"
    static let jobID = "bb0b8993"
    static let holderID = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a01"
    static let nextID = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a02"
    static let holder = LeaseHolder.session(vendor: .codex, sessionID: holderID)
    static let waiter = LeaseHolder.session(vendor: .claude, sessionID: conversation)
    static let next = LeaseHolder.session(vendor: .codex, sessionID: nextID)
    static let now = Date(timeIntervalSince1970: 2_000_000_000)

    static let codexPath =
        "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex"
    static let claudePath = "/private/home/.local/share/claude/versions/2.1.300"

    static let holderRoot = process(4_242, path: codexPath, "codex")
    static let nextRoot = process(4_343, path: codexPath, "codex")
    static let waiterRoot = process(4_444, path: claudePath, "claude")
    /// The process Claude Code gives the conversation when it is brought back.
    static let wokenRoot = process(4_545, path: claudePath, "claude")

    /// Saqlume's window.
    static let windowRoot = process(7_171, path: DaemonFixture.windowPath, "saqlume")

    static let job = ClaudeJob(
        id: jobID, name: "sleeper", cwd: "/private/sleeper", state: "done", updatedAt: now,
        sessionID: conversation)

    let fixture: DaemonFixture
    var running: RunningDaemon
    private var window: FixtureWindow?

    /// [own] false: the job is not Saqlume's. [ownThread]: the next one's
    /// conversation of Codex's is. [threadByOrigin]: it is so by the window
    /// it was started from alone (`OwnSessionOrigin`).
    init(own: Bool = true, ownThread: Bool = false, threadByOrigin: Bool = false) async throws {
        let mine = (own ? [OwnSessionEntry(key: "job:\(Self.jobID)", seenAt: Self.now)] : [])
            + (ownThread ? [OwnSessionEntry(key: "thread:\(Self.nextID)", seenAt: Self.now)] : [])
        fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true, ownSessions: mine),
            processes: [Self.all(waiter: Self.waiterRoot)])
        fixture.claudeJobs.set([Self.job])
        fixture.codexThreads.set([
            Self.nextID: CodexThreadTable.Facts(cwd: "/private/next", archived: false, updatedAt: Self.now),
        ])
        fixture.sessionMetadataByPID = [
            Self.holderRoot.identity.pid: Self.says("holder", Self.holderID),
            Self.nextRoot.identity.pid: Self.says("next", Self.nextID),
            Self.waiterRoot.identity.pid: Self.says("sleeper", Self.conversation, job: Self.jobID),
            Self.wokenRoot.identity.pid: Self.says("sleeper", Self.conversation, job: Self.jobID),
        ]
        // The panel has shown the next one's conversation as a row before.
        if threadByOrigin {
            try OwnSessionOriginFile.write(
                [OwnSessionEntry(key: "thread:\(Self.nextID)", seenAt: Self.now)],
                to: fixture.root.appendingPathComponent(OwnSessionOriginFile.name))
        }
        if ownThread || threadByOrigin {
            try CodexThreadMemory(threads: [.init(id: Self.nextID, seenAt: Self.now)])
                .save(to: LiveHelperDaemon.codexThreadsURL(in: fixture.root))
        }
        running = try await fixture.start()
        try await running.daemon.requireStore().persistence.rememberAdbAddress(RememberedAdbAddress(
            serial: Self.phone, model: "SM_A556E", address: "192.168.1.42:5555", rememberedAt: Self.now))
        await cycle()
    }

    /// Another helper on the files the last one left.
    func restart() async throws {
        await window?.close()
        window = nil
        await running.runtime.shutdown()
        running = try await fixture.start()
        await cycle()
    }

    /// Saqlume's window comes up and takes the helper's calls.
    func openWindow() async throws {
        window = try await FixtureWindow.open(on: running.daemon, answering: [:])
        await cycle()
    }

    func closeWindow() async throws {
        await window?.close()
        window = nil
        for _ in 0..<200 {
            if await running.daemon.routineWindowOpen() == false { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let open = await running.daemon.routineWindowOpen()
        XCTAssertFalse(open)
        await cycle()
    }

    func close() async {
        await window?.close()
        await running.runtime.shutdown()
        fixture.remove()
    }

    func cycle() async { await running.daemon.runSamplingCycle() }

    /// The holder takes the phone, the waiter and the next one queue for it.
    func queueUp() async throws {
        try await take(Self.holderRoot)
        try await take(Self.waiterRoot, wait: true)
        try await take(Self.nextRoot, wait: true)
    }

    @discardableResult
    func take(_ root: ProcessSnapshot, wait: Bool = false) async throws -> HelperRouteResponse {
        var payload: [String: JSONValue] = ["device": .string(Self.phone)]
        if wait { payload["wait"] = .string("30m") }
        return try await running.daemon.handle(
            try HelperRouteRequest.decode(kind: .takeDevice, payload: payload), context: Self.call(root))
    }

    func drop(_ root: ProcessSnapshot) async throws {
        _ = try await running.daemon.handle(.dropDevice(device: Self.phone), context: Self.call(root))
    }

    /// The waiter's process goes, its conversation stays on disk.
    func unload() async throws { fixture.processProvider.list(Self.all(waiter: nil)) }

    /// The waiter's conversation is brought back in a new process.
    func wake() { fixture.processProvider.list(Self.all(waiter: Self.wokenRoot)) }

    /// The next one's Codex window closes, the waiter as it was.
    func endNext() {
        fixture.processProvider.list(
            Self.all(waiter: Self.waiterRoot).filter {
                ![$0.identity.pid, $0.parentPID].contains(Self.nextRoot.identity.pid)
            })
    }

    /// The phone as the window sees it.
    func entry() async throws -> DeviceLeaseEntry {
        let snapshot = await running.daemon.shared.snapshot()
        return try XCTUnwrap(snapshot?.deviceLeases.first { $0.device == Self.phone })
    }

    /// The id of the waiter's grey row.
    func greyRow() async -> String? {
        await running.daemon.shared.snapshot()?.unloadedSessions.first { $0.jobId == Self.jobID }?.id
    }

    /// The words of the note of the grant, borrowed for the waiter.
    func borrowNote(process: ProcessIdentity?, again: Bool = false) async throws -> JSONValue? {
        try await running.daemon.handle(
            .grantNoticeTake(device: Self.phone, holder: Self.waiter, process: process, again: again),
            context: Self.windowCall
        ).payload["notice"]
    }

    /// The box the notes of grants wait in.
    func box() async throws -> LeaseNoticeBox {
        LeaseNoticeBox(
            socketURL: try await running.daemon.requireFoundation().paths.socketURL,
            folder: LeaseNoticeBox.grantFolder)
    }

    /// The phone's lease and those who wait for it, as the helper has them.
    func lease() async -> DeviceLease? {
        await running.daemon.deviceLeaseDesk?.snapshot().leases.first { $0.device == Self.phone }
    }

    func waiting() async -> [LeaseHolder] { await places().map(\.holder) }

    func places() async -> [LeaseWaiter] {
        await running.daemon.deviceLeaseDesk?.snapshot().queues[Self.phone] ?? []
    }

    static let windowCall = RequestContext(callerIdentity: windowRoot.identity)
    static let nextCall = call(nextRoot)

    private static func call(_ root: ProcessSnapshot) -> RequestContext {
        RequestContext(callerIdentity: script(of: root).identity)
    }

    private static func all(waiter: ProcessSnapshot?) -> [ProcessSnapshot] {
        [holderRoot, nextRoot, waiter].compactMap { $0 }.flatMap { [$0, script(of: $0)] } + [windowRoot]
    }

    /// The command of the session's that calls the helper.
    private static func script(of root: ProcessSnapshot) -> ProcessSnapshot {
        process(root.identity.pid + 1_000, parent: root.identity.pid, path: "/usr/bin/python3", "python3")
    }

    private static func says(_ name: String, _ id: String, job: String? = nil) -> AgentSessionMetadata {
        AgentSessionMetadata(name: name, reportedState: nil, sessionIDs: [id], jobID: job)
    }

    private static func process(
        _ pid: Int32, parent: Int32 = 1, path: String, _ name: String
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(
                pid: pid, startTime: UInt64((now.timeIntervalSince1970 - 3_600) * 1_000_000), uid: getuid()),
            parentPID: parent, resolvedExecutablePath: path, cwd: "/private/sleeper",
            cpuPercent: MachineCPUShare(percent: 0), residentBytes: 1_024, basename: name)
    }
}
