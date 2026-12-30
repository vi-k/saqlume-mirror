import Foundation
import XCTest
@testable import SaqlumeCore

/// A holder of a tracker's task with no process, whose conversation sleeps in
/// a grey row of the owner's: live for the tracker, not for the lease desk,
/// and told what a live holder is told (task 277).
final class TrackerSleepingHolderTests: XCTestCase {
    // MARK: Live for the tracker

    /// Another session's take of a task a sleeping holder holds is refused,
    /// as of a live one: the holder wakes to it.
    func testASleepingHoldersTaskIsNotTakenOver() async throws {
        let (project, fixture, running) = try await Self.heldBySleeper()
        defer { Self.removeProject(project); fixture.remove() }

        let failed = await Self.failureCode {
            try await running.daemon.handle(
                try Self.agent(.takeTask, ["task": .number(1)]), context: Self.sessionCaller)
        }

        XCTAssertEqual(failed, "tracker_taken")
        let desk = try await Self.desk(project, running)
        let holder = try await desk.holder(of: 1)
        XCTAssertEqual(holder, Self.sleeper)
        await running.runtime.shutdown()
    }

    /// A grey row not the owner's is a conversation gone for the tracker,
    /// as before: its task is taken over (the owner's answer of 2026-12-12).
    func testAForeignSleepingConversationIsGone() async throws {
        let (project, fixture, running) = try await Self.heldBySleeper(own: false)
        defer { Self.removeProject(project); fixture.remove() }

        let taken = try await running.daemon.handle(
            try Self.agent(.takeTask, ["task": .number(1)]), context: Self.sessionCaller)

        XCTAssertEqual(taken.payload["status"], .string("working"))
        let desk = try await Self.desk(project, running)
        let holder = try await desk.holder(of: 1)
        XCTAssertEqual(holder, "claude \(Self.claudeSession)")
        await running.runtime.shutdown()
    }

    /// The owner's comment the window had no console for is a note in the
    /// sleeping holder's box, as for a live one.
    func testTheOwnersCommentIsANoteForASleepingHolder() async throws {
        let (project, fixture, running) = try await Self.heldBySleeper()
        defer { Self.removeProject(project); fixture.remove() }

        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(1), "text": .string("Anyone?"),
        ])

        let note = await Self.notice(running, session: Self.sleeperID)
        XCTAssertEqual(
            note, "Saqlume: the owner wrote to you from the feed of task 1 \"Fix the login\". "
                + "Read it with describe_tracker, task 1, and answer in that feed with post_task.")
        await running.runtime.shutdown()
    }

    /// Another session's entry in the task is a note for its sleeping
    /// holder (task 252's word, now to a holder asleep).
    func testAnotherSessionsEntryIsANoteForASleepingHolder() async throws {
        let (project, fixture, running) = try await Self.heldBySleeper()
        defer { Self.removeProject(project); fixture.remove() }

        _ = try await running.daemon.handle(
            try Self.agent(.postTask, ["task": .number(1), "text": .string("Look here.")]),
            context: Self.sessionCaller)

        let left = await Self.notice(running, session: Self.sleeperID)
        let note = try XCTUnwrap(left)
        XCTAssertTrue(note.hasPrefix("Saqlume: session tracker wrote in task 1"), note)
        await running.runtime.shutdown()
    }

    /// «Accept» on the last stage goes to the sleeping holder, which closes
    /// the task after its cleaning up: the press does not close it at once,
    /// and the header names who heard it.
    func testAcceptOnTheLastStageOfASleepingHolderDoesNotCloseIt() async throws {
        let (project, fixture, running) = try await Self.heldBySleeper()
        defer { Self.removeProject(project); fixture.remove() }
        let path = try Self.onTheLastStage(project, running)
        let desk = try await Self.desk(project, running)
        await desk.rescan()

        _ = try await running.daemon.handle(
            try Self.change(project, [
                "kind": .string("accept_stage"), "number": .number(1), "stage": .string("acceptance"),
                "since": .number(1),
            ]),
            context: Self.windowCaller)

        let task = TrackerFormat.parse(try String(contentsOfFile: path, encoding: .utf8))
        XCTAssertEqual(task.status, .review, "the holder closes it")
        XCTAssertEqual(task.accepted, "acceptance")
        XCTAssertEqual(task.heard, Self.sleeper)
        await running.runtime.shutdown()
    }

    /// The lease desk and the panel go by the old rule: a session asleep
    /// holds no phone, and is not called live.
    func testASleepingHolderIsLiveForTheTrackerAlone() async throws {
        let (project, fixture, running) = try await Self.heldBySleeper()
        defer { Self.removeProject(project); fixture.remove() }
        let holder = LeaseHolder.session(vendor: .claude, sessionID: Self.sleeperID)
        let registry = await running.daemon.sessionRegistry

        let tracker = await running.daemon.trackerLive(holder)
        XCTAssertTrue(tracker)
        XCTAssertFalse(LiveHelperDaemon.isLive(holder, in: registry))
        await running.runtime.shutdown()
    }

    /// The snapshot names the holders asleep in the owner's grey rows, a
    /// job's by its conversation and a thread's by its id, in lower case;
    /// a row not the owner's sleeps for nobody, and with none asleep the
    /// field is not written.
    func testTheSnapshotNamesTheSleepingHolders() async throws {
        let (project, fixture, running) = try await Self.heldBySleeper()
        defer { Self.removeProject(project); fixture.remove() }
        try await Self.showAsleep(running, [
            Self.row(Self.sleeperID, cwd: project),
            Self.row("Thread-B", vendor: .codex, cwd: project),
            Self.row("foreign-1", own: false, cwd: project),
        ])

        let snapshot = await running.daemon.shared.snapshot()
        XCTAssertEqual(snapshot?.sleepingSessions, ["claude \(Self.sleeperID)", "codex thread-b"])
        let encoded = try Self.wire(try XCTUnwrap(snapshot))
        XCTAssertEqual(
            encoded["sleeping_sessions"], .array([.string("claude \(Self.sleeperID)"), .string("codex thread-b")]))

        try await Self.showAsleep(running, [Self.row("foreign-1", own: false, cwd: project)])
        let last = await running.daemon.shared.snapshot()
        let none = try XCTUnwrap(last)
        XCTAssertNil(none.sleepingSessions)
        XCTAssertNil(try Self.wire(none)["sleeping_sessions"])
        await running.runtime.shutdown()
    }

    /// `asleep` matches a row by vendor and id in either case, and only the
    /// owner's.
    func testAsleepIsTheOwnersRowOfTheHolder() {
        let rows = [
            Self.row("Conv-A", cwd: "/p"),
            Self.row("thread-b", vendor: .codex, cwd: "/p"),
            Self.row("conv-c", own: false, cwd: "/p"),
        ]
        func asleep(_ vendor: AgentVendor, _ id: String) -> Bool {
            LiveHelperDaemon.asleep(.session(vendor: vendor, sessionID: id), among: rows)
        }
        XCTAssertTrue(asleep(.claude, "conv-a"))
        XCTAssertTrue(asleep(.codex, "THREAD-B"))
        XCTAssertFalse(asleep(.codex, "conv-a"), "another vendor's id")
        XCTAssertFalse(asleep(.claude, "thread-b"), "a thread is no job's conversation")
        XCTAssertFalse(asleep(.claude, "conv-c"), "not the owner's")
        XCTAssertFalse(LiveHelperDaemon.asleep(.owner, among: rows))
    }

    // MARK: Notes into the box at once, waking

    /// The owner's comment to a holder asleep waits in its box marked to
    /// wake it, about the task.
    func testANoteToASleepingHolderWakesItAboutTheTask() async throws {
        let (project, fixture, running) = try await Self.heldBySleeper()
        defer { Self.removeProject(project); fixture.remove() }

        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(1), "text": .string("Anyone?"),
        ])

        let wakes = await Self.wakes(running, session: Self.sleeperID)
        XCTAssertEqual(wakes, [1])
        await running.runtime.shutdown()
    }

    /// A live holder the window had no console for gets its note as before:
    /// it wakes nobody.
    func testANoteToALiveHolderWithoutAConsoleWakesNobody() async throws {
        let (project, fixture, running) = try await Self.heldBySleeper()
        defer { Self.removeProject(project); fixture.remove() }
        let desk = try await Self.desk(project, running)
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("add_task"), "title": .string("Fix the logout")]),
            context: Self.windowCaller)
        _ = try await desk.apply(.agentStatus(
            number: 2, by: TrackerAgent(holder: "claude \(Self.claudeSession)", author: "session tracker"),
            status: .working, slug: nil, expecting: nil))

        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(2), "text": .string("And this?"),
        ])

        let wakes = await Self.wakes(running, session: Self.claudeSession)
        XCTAssertEqual(wakes, [])
        let note = await Self.notice(running, session: Self.claudeSession)
        XCTAssertNotNil(note)
        await running.runtime.shutdown()
    }

    /// With the helper's patience, the events of the owner's change and
    /// another session's entry are not held for a holder asleep, whose
    /// console the window has not: they wait in its box at once, waking it,
    /// and the window is given nothing to print or type.
    func testEventsAndWordsForASleepingHolderAreNotHeld() async throws {
        let (project, fixture, running) = try await Self.heldBySleeper(eventPatience: .seconds(60))
        defer { Self.removeProject(project); fixture.remove() }

        let changed = try await running.daemon.handle(
            try Self.change(project, [
                "kind": .string("set_mode"), "number": .number(1), "mode": .string("auto"),
                "delivered": .bool(false),
            ]),
            context: Self.windowCaller)
        XCTAssertNil(changed.payload["events"], "nothing to print")
        var wakes = await Self.wakes(running, session: Self.sleeperID)
        XCTAssertEqual(wakes, [1])

        _ = try await running.daemon.handle(
            try Self.agent(.postTask, ["task": .number(1), "text": .string("Look here.")]),
            context: Self.sessionCaller)
        wakes = await Self.wakes(running, session: Self.sleeperID)
        XCTAssertEqual(wakes, [1, 1])
        let listed = try await running.daemon.handle(
            try HelperRouteRequest.decode(kind: .trackerList, payload: ["project": .string(project)]),
            context: Self.windowCaller)
        XCTAssertNil(listed.payload["words"], "no word to type")
        let unseen = await running.daemon.trackerState.unseenEvents
        XCTAssertTrue(unseen.isEmpty, "\(unseen)")
        await running.runtime.shutdown()
    }

    /// Closing a task and taking it back tell the holder asleep its last
    /// words, waking it: the cleaning up is still its own.
    func testACloseAndATakingBackWakeTheSleepingHolder() async throws {
        let (project, fixture, running) = try await Self.heldBySleeper()
        defer { Self.removeProject(project); fixture.remove() }

        try await Self.owner(project, running, [
            "kind": .string("set_status"), "number": .number(1), "status": .string("open"),
        ])
        var wakes = await Self.wakes(running, session: Self.sleeperID)
        XCTAssertEqual(wakes, [1], "taken back")
        _ = await Self.notice(running, session: Self.sleeperID)

        let desk = try await Self.desk(project, running)
        _ = try await desk.apply(.agentStatus(
            number: 1, by: TrackerAgent(holder: Self.sleeper, author: "session sleeper"), status: .working, slug: nil,
            expecting: nil))
        try await Self.owner(project, running, [
            "kind": .string("set_status"), "number": .number(1), "status": .string("done"),
        ])
        wakes = await Self.wakes(running, session: Self.sleeperID)
        XCTAssertFalse(wakes.isEmpty, "closed")
        XCTAssertEqual(Set(wakes), [1])
        await running.runtime.shutdown()
    }

    // MARK: Owed a waking, once until read

    /// A holder asleep with a waking note is owed a waking in the snapshot,
    /// by its job and folder, and a live holder is owed nothing; with
    /// nobody owed the field is not written.
    func testASleepingHolderWithAWakingNoteIsOwed() async throws {
        let (project, fixture, running) = try await Self.heldBySleeper()
        defer { Self.removeProject(project); fixture.remove() }
        try await Self.showAsleep(running, [Self.row(Self.sleeperID, cwd: project)])
        let before = await running.daemon.shared.snapshot()
        XCTAssertNil(before?.trackerOwed)
        XCTAssertNil(try Self.wire(try XCTUnwrap(before))["tracker_owed"])

        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(1), "text": .string("Anyone?"),
        ])
        try await Self.showAsleep(running, [Self.row(Self.sleeperID, cwd: project)])

        let published = await running.daemon.shared.snapshot()
        let snapshot = try XCTUnwrap(published)
        let owed = try XCTUnwrap(snapshot.trackerOwed)
        XCTAssertEqual(owed.map(\.holder), [Self.sleeper])
        XCTAssertEqual(owed.first?.jobId, "job-\(Self.sleeperID)")
        XCTAssertNil(owed.first?.threadId)
        XCTAssertEqual(owed.first?.cwd, project)
        let posted = await running.daemon.trackerNoticeBox?.wakes(vendor: .claude, sessionID: Self.sleeperID)
        XCTAssertEqual(owed.first?.serial, posted?.first.map { Int($0.posted / 1_000) })
        guard case let .array(wire)? = try Self.wire(snapshot)["tracker_owed"],
              case let .object(first)? = wire.first
        else { return XCTFail("no tracker_owed on the wire") }
        XCTAssertEqual(first["holder"], .string(Self.sleeper))
        XCTAssertEqual(first["job_id"], .string("job-\(Self.sleeperID)"))
        XCTAssertNil(first["thread_id"])
        await running.runtime.shutdown()
    }

    /// The window takes the notes of the holder it woke: all of them, by
    /// their words, once. After the take the holder is owed nothing for new
    /// notes, and a reading of the task that is not its own — the header's
    /// `read` grown by another — lets it go no more (finding 4 of the review
    /// of task 277). Driven by the helper's cycle over a job of Claude
    /// Code's, the owner's.
    func testAHolderWokenIsNotOwedAgainUntilItReads() async throws {
        let (project, fixture, running) = try await Self.heldBySleepingJob()
        defer { Self.removeProject(project); fixture.remove() }
        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(1), "text": .string("Anyone?"),
        ])
        await running.daemon.runSamplingCycle()
        let published = await running.daemon.shared.snapshot()
        let first = try XCTUnwrap(published?.trackerOwed?.first)
        XCTAssertEqual(first.holder, Self.sleeper)
        XCTAssertEqual(first.jobId, "a1b2c3d4")

        let notes = try await Self.take(running)
        XCTAssertEqual(notes, [
            "Saqlume: the owner wrote to you from the feed of task 1 \"Fix the login\". "
                + "Read it with describe_tracker, task 1, and answer in that feed with post_task.",
        ])
        let again = try await Self.take(running)
        XCTAssertEqual(again, [], "taken once")

        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(1), "text": .string("Still there?"),
        ])
        await running.daemon.runSamplingCycle()
        var owed = await running.daemon.shared.snapshot()?.trackerOwed
        XCTAssertNil(owed, "not before it reads")
        let waiting = await Self.wakes(running, session: Self.sleeperID)
        XCTAssertEqual(waiting, [1], "the note waits in its box")

        let desk = try await Self.desk(project, running)
        let entries = try await desk.task(1).entries.count
        _ = try await desk.apply(.markRead(number: 1, entries: entries))
        await running.daemon.runSamplingCycle()
        owed = await running.daemon.shared.snapshot()?.trackerOwed
        XCTAssertNil(owed, "another's reading is not the holder's")
        await running.runtime.shutdown()
    }

    /// The item it was woken about closing lets the holder go: the close's
    /// own note wakes it.
    func testAClosedItemLetsTheWokenHolderGo() async throws {
        let (project, fixture, running) = try await Self.heldBySleepingJob()
        defer { Self.removeProject(project); fixture.remove() }
        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(1), "text": .string("Anyone?"),
        ])
        _ = try await Self.take(running)
        let woken = await running.daemon.trackerState.woken
        XCTAssertEqual(woken.count, 1)

        try await Self.owner(project, running, [
            "kind": .string("set_status"), "number": .number(1), "status": .string("done"),
        ])
        await running.daemon.runSamplingCycle()

        let owed = await running.daemon.shared.snapshot()?.trackerOwed
        XCTAssertEqual(owed?.map(\.holder), [Self.sleeper])
        await running.runtime.shutdown()
    }

    /// A session woken about a task that reads it with describe_tracker may
    /// be woken again, though its reading marked nothing new.
    func testReadingTheTaskWithDescribeLetsTheWokenHolderGo() async throws {
        let (project, fixture, running) = try await Self.heldBySleeper()
        defer { Self.removeProject(project); fixture.remove() }
        let desk = try await Self.desk(project, running)
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("add_task"), "title": .string("Fix the logout")]),
            context: Self.windowCaller)
        let live = "claude \(Self.claudeSession)"
        _ = try await desk.apply(.agentStatus(
            number: 2, by: TrackerAgent(holder: live, author: "session tracker"), status: .working, slug: nil,
            expecting: nil))
        try await running.daemon.trackerNoticeBox?.post(
            "Saqlume: the owner set task 2 to auto mode.", vendor: .claude, sessionID: Self.claudeSession, wake: 2)
        _ = try await running.daemon.handle(
            try HelperRouteRequest.decode(kind: .trackerNotesTake, payload: ["holder": .string(live)]),
            context: Self.windowCaller)
        var woken = await running.daemon.trackerState.woken
        XCTAssertEqual(woken[live.lowercased()]?.map(\.number), [2])

        _ = try await running.daemon.handle(
            try HelperRouteRequest.decode(kind: .describeTracker, payload: ["task": .number(1)]),
            context: Self.sessionCaller)
        woken = await running.daemon.trackerState.woken
        XCTAssertNotNil(woken[live.lowercased()], "another task read")
        _ = try await running.daemon.handle(
            try HelperRouteRequest.decode(kind: .describeTracker, payload: ["task": .number(2)]),
            context: Self.sessionCaller)
        woken = await running.daemon.trackerState.woken
        XCTAssertNil(woken[live.lowercased()])
        await running.runtime.shutdown()
    }

    /// Notes the window gives back wait in the box as they were, by their
    /// moments, waking the holder as before: it is owed again with the same
    /// serial, and the waking their borrowing counted did not happen
    /// (finding 3 of the review of task 277).
    func testNotesGivenBackWakeAsBefore() async throws {
        let (project, fixture, running) = try await Self.heldBySleeper()
        defer { Self.removeProject(project); fixture.remove() }
        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(1), "text": .string("Anyone?"),
        ])
        try await Self.showAsleep(running, [Self.row(Self.sleeperID, cwd: project)])
        let shown = await running.daemon.shared.snapshot()?.trackerOwed?.first
        let first = try XCTUnwrap(shown)
        let notes = try await Self.borrow(running)
        var woken = await running.daemon.trackerState.woken
        XCTAssertNotNil(woken[Self.sleeper.lowercased()])

        try await Self.giveBack(running, notes.map(\.id))
        try await Self.showAsleep(running, [Self.row(Self.sleeperID, cwd: project)])

        let owed = await running.daemon.shared.snapshot()?.trackerOwed
        XCTAssertEqual(owed, [first], "owed again, by the same serial")
        woken = await running.daemon.trackerState.woken
        XCTAssertNil(woken[Self.sleeper.lowercased()], "no waking happened")
        let wakes = await Self.wakes(running, session: Self.sleeperID)
        XCTAssertEqual(wakes, [1])
        let left = await Self.notice(running, session: Self.sleeperID)
        XCTAssertEqual(left, notes.map(\.text).joined(separator: "\n\n"))
        await running.runtime.shutdown()
    }

    /// The window's take lends the notes, each by its id: the bridge does
    /// not see them meanwhile, and the window's word that they were typed
    /// lets them go for good (finding 2 of the review of task 277).
    func testATakeLendsTheNotesTillTheWindowSaysTheyWereTyped() async throws {
        let (project, fixture, running) = try await Self.heldBySleeper()
        defer { Self.removeProject(project); fixture.remove() }
        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(1), "text": .string("Anyone?"),
        ])

        let notes = try await Self.borrow(running)

        XCTAssertEqual(notes.map(\.text), [
            "Saqlume: the owner wrote to you from the feed of task 1 \"Fix the login\". "
                + "Read it with describe_tracker, task 1, and answer in that feed with post_task.",
        ])
        XCTAssertFalse(notes[0].id.isEmpty)
        var taken = await Self.notice(running, session: Self.sleeperID)
        XCTAssertNil(taken, "the bridge does not see a note lent")
        var lent = await running.daemon.trackerNoticeBox?.lent().map(\.id)
        XCTAssertEqual(lent, notes.map(\.id))

        _ = try await running.daemon.handle(
            try HelperRouteRequest.decode(kind: .trackerNotesDone, payload: [
                "holder": .string(Self.sleeper), "ids": .array(notes.map { .string($0.id) }),
            ]),
            context: Self.windowCaller)

        lent = await running.daemon.trackerNoticeBox?.lent().map(\.id)
        XCTAssertEqual(lent, [])
        await running.daemon.reviewWokenTrackerHolders()
        taken = await Self.notice(running, session: Self.sleeperID)
        XCTAssertNil(taken, "typed, gone for good")
        let woken = await running.daemon.trackerState.woken
        XCTAssertEqual(woken[Self.sleeper.lowercased()]?.map(\.number), [1], "the waking stands")
        await running.runtime.shutdown()
    }

    /// A note lent past the loan goes back into the box by itself, waking
    /// as before, and the waking its borrowing counted did not happen: the
    /// window that took it quit or lost the helper.
    func testANoteLentPastTheLoanGoesBackByItself() async throws {
        let (project, fixture, running) = try await Self.heldBySleeper()
        defer { Self.removeProject(project); fixture.remove() }
        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(1), "text": .string("Anyone?"),
        ])
        let notes = try await Self.borrow(running)

        fixture.clock.advance(by: 100)
        await running.daemon.reviewWokenTrackerHolders()
        var wakes = await Self.wakes(running, session: Self.sleeperID)
        XCTAssertEqual(wakes, [], "still lent")

        fixture.clock.advance(by: 21)
        await running.daemon.reviewWokenTrackerHolders()
        wakes = await Self.wakes(running, session: Self.sleeperID)
        XCTAssertEqual(wakes, [1])
        let woken = await running.daemon.trackerState.woken
        XCTAssertNil(woken[Self.sleeper.lowercased()])
        let left = await Self.notice(running, session: Self.sleeperID)
        XCTAssertEqual(left, notes.map(\.text).joined())
        await running.runtime.shutdown()
    }

    /// A note a helper before this one lent goes back into the box at the
    /// first look, however young: that helper's window never says.
    func testANoteLentByAHelperBeforeGoesBackAtTheFirstLook() async throws {
        let (project, fixture, running) = try await Self.heldBySleeper()
        defer { Self.removeProject(project); fixture.remove() }
        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(1), "text": .string("Anyone?"),
        ])
        let found = await running.daemon.trackerNoticeBox
        let box = try XCTUnwrap(found)
        let lent = box.lend(
            vendor: .claude, sessionID: Self.sleeperID,
            at: LiveHelperDaemon.nanoseconds(fixture.clock.now()), by: "before")
        XCTAssertEqual(lent.count, 1)

        await running.daemon.reviewWokenTrackerHolders()

        let wakes = await Self.wakes(running, session: Self.sleeperID)
        XCTAssertEqual(wakes, [1])
        XCTAssertEqual(box.lent().count, 0)
        await running.runtime.shutdown()
    }

    /// A waking note the bridge of the session awake took counts the holder
    /// woken, as the window's take does: it is owed nothing for new notes
    /// until it reads (finding 4 of the review of task 277).
    func testAWakingNoteTheBridgeTookCountsTheHolderWoken() async throws {
        let (project, fixture, running) = try await Self.heldBySleeper()
        defer { Self.removeProject(project); fixture.remove() }
        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(1), "text": .string("Anyone?"),
        ])
        let bridge = await Self.notice(running, session: Self.sleeperID)
        XCTAssertNotNil(bridge)

        await running.daemon.reviewWokenTrackerHolders()
        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(1), "text": .string("Still there?"),
        ])
        try await Self.showAsleep(running, [Self.row(Self.sleeperID, cwd: project)])

        let woken = await running.daemon.trackerState.woken
        XCTAssertEqual(woken[Self.sleeper.lowercased()]?.map(\.number), [1])
        let owed = await running.daemon.shared.snapshot()?.trackerOwed
        XCTAssertNil(owed, "not before it reads")
        let wakes = await Self.wakes(running, session: Self.sleeperID)
        XCTAssertEqual(wakes, [1], "the note waits in its box")
        await running.runtime.shutdown()
    }

    /// The owner's comment on an epic naming a task of a holder asleep
    /// wakes it about the epic, which the note bids it read: the waking
    /// waits on the epic, whose reading lets it go (finding 5 of the review
    /// of task 277).
    func testAWordInTheEpicWakesTheHolderAboutTheEpic() async throws {
        let (project, fixture, running) = try await Self.heldBySleeper()
        defer { Self.removeProject(project); fixture.remove() }
        _ = try await running.daemon.handle(
            try Self.change(project, ["kind": .string("add_epic"), "title": .string("Auth")]),
            context: Self.windowCaller)
        let desk = try await Self.desk(project, running)
        let opened = await desk.index()
        let epic = try XCTUnwrap(opened.items.first { $0.isEpic }?.number)
        _ = try await desk.apply(.place(number: 1, epic: epic, after: nil))

        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(Double(epic)), "text": .string("#1 годится"),
        ])

        let wakes = await Self.wakes(running, session: Self.sleeperID)
        XCTAssertEqual(wakes, [epic])
        _ = try await Self.borrow(running)
        let woken = await running.daemon.trackerState.woken
        XCTAssertEqual(woken[Self.sleeper.lowercased()]?.map(\.number), [epic])
        await running.runtime.shutdown()
    }

    /// A session woken that went on under another id (`/clear`) takes what
    /// it was woken about along: its reading under the new id lets it go.
    func testTheWakingGoesWithTheSessionToItsNewId() async throws {
        let (project, fixture, running) = try await Self.heldBySleeper()
        defer { Self.removeProject(project); fixture.remove() }
        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(1), "text": .string("Anyone?"),
        ])
        _ = try await Self.borrow(running)
        let live = "claude \(Self.claudeSession)"

        await running.daemon.handWakingsOn(vendor: .claude, from: Self.sleeperID, to: Self.claudeSession)
        var woken = await running.daemon.trackerState.woken
        XCTAssertNil(woken[Self.sleeper.lowercased()])
        XCTAssertEqual(woken[live.lowercased()]?.map(\.number), [1])

        _ = try await running.daemon.handle(
            try HelperRouteRequest.decode(kind: .describeTracker, payload: ["task": .number(1)]),
            context: Self.sessionCaller)
        woken = await running.daemon.trackerState.woken
        XCTAssertNil(woken[live.lowercased()])
        await running.runtime.shutdown()
    }

    /// A note lent before its holder went on under a new id (`/clear`),
    /// given back by the old id the window lent it for, goes into the new
    /// id's box, waking it (the second review of task 277, finding 1).
    func testANoteGivenBackAfterClearGoesToTheNewId() async throws {
        let (project, fixture, running) = try await Self.heldBySleeper()
        defer { Self.removeProject(project); fixture.remove() }
        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(1), "text": .string("Anyone?"),
        ])
        let notes = try await Self.borrow(running)
        await running.daemon.handNotices(vendor: .claude, from: Self.sleeperID, to: Self.claudeSession)
        await running.daemon.handWakingsOn(vendor: .claude, from: Self.sleeperID, to: Self.claudeSession)

        try await Self.giveBack(running, notes.map(\.id))

        let moved = await Self.wakes(running, session: Self.claudeSession)
        XCTAssertEqual(moved, [1])
        let left = await Self.wakes(running, session: Self.sleeperID)
        XCTAssertEqual(left, [])
        await running.runtime.shutdown()
    }

    /// The holder's own reading of the item after its bridge took the note
    /// about it counts: the cycle after does not hold it back (the third
    /// review of task 277, finding 3).
    func testTheHoldersReadingAfterTheBridgeTookItsNoteLetsItGo() async throws {
        let (project, fixture, running) = try await Self.heldBySleeper()
        defer { Self.removeProject(project); fixture.remove() }
        let box = try await Self.holdingTaskTwo(project, running)
        try await Self.wakeAboutTaskTwo(box, session: Self.claudeSession)
        XCTAssertNotNil(box.take(vendor: .claude, sessionID: Self.claudeSession), "the bridge took it")

        try await Self.readTaskTwo(running)
        await running.daemon.reviewWokenTrackerHolders()

        let woken = await running.daemon.trackerState.woken
        XCTAssertNil(woken[Self.live.lowercased()], "it read the note's item after the note")
        await running.runtime.shutdown()
    }

    /// The holder's own reading of the item while the cycle weighs the
    /// bridge's receipt of the note about it counts as well: the cycle does
    /// not hold it back after (the third review of task 277, finding 3).
    func testTheHoldersReadingWhileTheCycleWeighsTheReceiptLetsItGo() async throws {
        let (project, fixture, running) = try await Self.heldBySleeper()
        defer { Self.removeProject(project); fixture.remove() }
        let box = try await Self.holdingTaskTwo(project, running)
        try await Self.wakeAboutTaskTwo(box, session: Self.claudeSession)
        XCTAssertNotNil(box.take(vendor: .claude, sessionID: Self.claudeSession), "the bridge took it")
        let readings = Self.Refusals()
        await running.daemon.setAmidBridgeReceipts {
            await readings.add(await Self.failureCode {
                try await running.daemon.handle(
                    try HelperRouteRequest.decode(kind: .describeTracker, payload: ["task": .number(2)]),
                    context: Self.sessionCaller)
            })
        }

        await running.daemon.reviewWokenTrackerHolders()
        await running.daemon.setAmidBridgeReceipts(nil)

        let codes = await readings.codes
        XCTAssertEqual(codes, [nil], "it read amid the cycle")
        let woken = await running.daemon.trackerState.woken
        XCTAssertNil(woken[Self.live.lowercased()], "it read the note's item after the note")
        await running.runtime.shutdown()
    }

    /// A note the bridge took that the holder has not read since holds it
    /// back: a note a helper before this one left, whose memory of it is
    /// gone, as well (the third review of task 277, finding 4). Its reading
    /// lets it go.
    func testABridgesReceiptUnreadHoldsTheHolderBack() async throws {
        let (project, fixture, running) = try await Self.heldBySleeper()
        defer { Self.removeProject(project); fixture.remove() }
        let box = try await Self.holdingTaskTwo(project, running)
        try await Self.wakeAboutTaskTwo(box, session: Self.claudeSession)
        XCTAssertNotNil(box.take(vendor: .claude, sessionID: Self.claudeSession), "the bridge took it")

        await running.daemon.reviewWokenTrackerHolders()
        var woken = await running.daemon.trackerState.woken
        XCTAssertEqual(woken[Self.live.lowercased()]?.map(\.number), [2], "not read since")

        try await Self.readTaskTwo(running)
        woken = await running.daemon.trackerState.woken
        XCTAssertNil(woken[Self.live.lowercased()])
        await running.runtime.shutdown()
    }

    /// The bridge's taking of a waking note outlives a restart of the
    /// helper before the cycle counted it: the helper after counts it, and
    /// the holder is owed nothing until it reads (the third review of task
    /// 277, finding 4).
    func testABridgesReceiptOutlivesARestartOfTheHelper() async throws {
        let (project, fixture, running) = try await Self.heldBySleeper()
        defer { Self.removeProject(project); fixture.remove() }
        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(1), "text": .string("Anyone?"),
        ])
        let bridge = await Self.notice(running, session: Self.sleeperID)
        XCTAssertNotNil(bridge, "the bridge took it")
        await running.runtime.shutdown()

        let second = try await fixture.start()
        await second.daemon.reviewWokenTrackerHolders()
        let woken = await second.daemon.trackerState.woken
        XCTAssertEqual(woken[Self.sleeper.lowercased()]?.map(\.number), [1])

        try await Self.owner(project, second, [
            "kind": .string("comment"), "number": .number(1), "text": .string("Still there?"),
        ])
        try await Self.showAsleep(second, [Self.row(Self.sleeperID, cwd: project)])
        let owed = await second.daemon.shared.snapshot()?.trackerOwed
        XCTAssertNil(owed, "not before it reads")
        await second.runtime.shutdown()
    }

    /// The bridge's receipt of a note taken under an id the session left
    /// (`/clear`) goes with it to the new id: the cycle counts the session
    /// woken under that one, and its reading there lets it go (the third
    /// review of task 277).
    func testABridgesReceiptGoesWithTheSessionToItsNewId() async throws {
        let (project, fixture, running) = try await Self.heldBySleeper()
        defer { Self.removeProject(project); fixture.remove() }
        let box = try await Self.holdingTaskTwo(project, running)
        let old = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a77"
        try await Self.wakeAboutTaskTwo(box, session: old)
        XCTAssertNotNil(box.take(vendor: .claude, sessionID: old), "the bridge took it")

        await running.daemon.handNotices(vendor: .claude, from: old, to: Self.claudeSession)
        await running.daemon.handWakingsOn(vendor: .claude, from: old, to: Self.claudeSession)
        await running.daemon.reviewWokenTrackerHolders()
        var woken = await running.daemon.trackerState.woken
        XCTAssertEqual(woken[Self.live.lowercased()]?.map(\.number), [2])

        try await Self.readTaskTwo(running)
        woken = await running.daemon.trackerState.woken
        XCTAssertNil(woken[Self.live.lowercased()])
        await running.runtime.shutdown()
    }

    /// The live session `tracker`.
    static var live: String { "claude \(claudeSession)" }

    /// Task 2 added to [project], held by the live session `tracker`; the
    /// tracker's box.
    static func holdingTaskTwo(_ project: String, _ running: RunningDaemon) async throws -> LeaseNoticeBox {
        let desk = try await desk(project, running)
        _ = try await running.daemon.handle(
            try change(project, ["kind": .string("add_task"), "title": .string("Fix the logout")]),
            context: windowCaller)
        _ = try await desk.apply(.agentStatus(
            number: 2, by: TrackerAgent(holder: live, author: "session tracker"), status: .working, slug: nil,
            expecting: nil))
        let found = await running.daemon.trackerNoticeBox
        return try XCTUnwrap(found)
    }

    /// A note waking [session] about task 2.
    static func wakeAboutTaskTwo(_ box: LeaseNoticeBox, session: String) async throws {
        try box.post("Saqlume: the owner commented on task 2.", vendor: .claude, sessionID: session, wake: 2)
    }

    /// The live session `tracker` reads task 2 itself.
    static func readTaskTwo(_ running: RunningDaemon) async throws {
        _ = try await running.daemon.handle(
            try HelperRouteRequest.decode(kind: .describeTracker, payload: ["task": .number(2)]),
            context: sessionCaller)
    }

    /// A note the window gives back takes away the waking its borrowing
    /// counted and leaves the one the bridge's taking counted: the holder
    /// read neither (the second review of task 277, finding 3).
    func testANoteGivenBackLeavesTheBridgesWaking() async throws {
        let (project, fixture, running) = try await Self.heldBySleeper()
        defer { Self.removeProject(project); fixture.remove() }
        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(1), "text": .string("Anyone?"),
        ])
        let bridge = await Self.notice(running, session: Self.sleeperID)
        XCTAssertNotNil(bridge, "the bridge took it")
        await running.daemon.reviewWokenTrackerHolders()
        try await Self.owner(project, running, [
            "kind": .string("comment"), "number": .number(1), "text": .string("Still there?"),
        ])
        let notes = try await Self.borrow(running)
        XCTAssertEqual(notes.count, 1)

        try await Self.giveBack(running, notes.map(\.id))
        try await Self.showAsleep(running, [Self.row(Self.sleeperID, cwd: project)])

        let woken = await running.daemon.trackerState.woken
        XCTAssertEqual(woken[Self.sleeper.lowercased()]?.map(\.number), [1], "the bridge's waking stands")
        let owed = await running.daemon.shared.snapshot()?.trackerOwed
        XCTAssertNil(owed)
        await running.runtime.shutdown()
    }

    // MARK: Unloaded right after `/clear`

    /// A job of the owner's unloaded this cycle sleeps for the tracker as
    /// soon as the cycle told the registry its sessions, before the snapshot
    /// names its grey row: another session's take of its task meanwhile is
    /// refused (task 277).
    func testAJobUnloadedThisCycleSleepsBeforeTheSnapshotSaysSo() async throws {
        let (project, fixture, running) = try await Self.heldByLiveJob()
        defer { Self.removeProject(project); fixture.remove() }
        let taken = Self.Refusals()
        await running.daemon.setAfterRegistryReplace { [daemon = running.daemon] in
            await taken.add(await Self.failureCode {
                try await daemon.handle(try Self.agent(.takeTask, ["task": .number(1)]), context: Self.otherCaller)
            })
        }

        Self.unload(fixture, project, as: Self.claudeSession)
        // The first cycle holds the row of the process gone; the second
        // takes it away and finds the job's grey row.
        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()

        let codes = await taken.codes
        XCTAssertEqual(codes, ["tracker_taken", "tracker_taken"])
        let desk = try await Self.desk(project, running)
        let holder = try await desk.holder(of: 1)
        XCTAssertEqual(holder, "claude \(Self.claudeSession)")
        await running.runtime.shutdown()
    }

    /// While the cycle reads Claude Code's jobs, the registry knows this
    /// cycle's sessions already, and a session whose process went stays
    /// live till the reading says it sleeps: another session's take of its
    /// task meanwhile is refused (task 277).
    func testAJobUnloadingStaysLiveWhileTheCycleReadsTheJobs() async throws {
        let (project, fixture, running) = try await Self.heldByLiveJob()
        defer { Self.removeProject(project); fixture.remove() }
        Self.unload(fixture, project, as: Self.claudeSession)

        var codes: [String?] = []
        // The first cycle holds the row of the process gone; the second
        // takes it away and finds the job's grey row.
        for _ in 0..<2 {
            let gate = fixture.claudeJobs.holdNextListing()
            let cycle = Task { await running.daemon.runSamplingCycle() }
            let entered = await withCheckedContinuation { listing in
                DispatchQueue.global().async {
                    listing.resume(returning: gate.entered.wait(timeout: .now() + 5) == .success)
                }
            }
            XCTAssertTrue(entered, "the cycle did not list the jobs")
            codes.append(await Self.failureCode {
                try await running.daemon.handle(try Self.agent(.takeTask, ["task": .number(1)]), context: Self.otherCaller)
            })
            gate.open.signal()
            await cycle.value
        }

        XCTAssertEqual(codes, ["tracker_taken", "tracker_taken"])
        let desk = try await Self.desk(project, running)
        let holder = try await desk.holder(of: 1)
        XCTAssertEqual(holder, "claude \(Self.claudeSession)")
        await running.runtime.shutdown()
    }

    /// A job unloaded right after `/clear` stays live under its old id while
    /// the cycle hands its task to the new one, as a row's own move keeps
    /// it: another session's take meanwhile is refused.
    func testAJobUnloadedRightAfterClearIsLiveWhileItsTaskMoves() async throws {
        let (project, fixture, running) = try await Self.heldByLiveJob(own: false)
        defer { Self.removeProject(project); fixture.remove() }
        let taken = Self.Refusals()
        await running.daemon.setAfterRegistryReplace { [daemon = running.daemon] in
            await taken.add(await Self.failureCode {
                try await daemon.handle(try Self.agent(.takeTask, ["task": .number(1)]), context: Self.otherCaller)
            })
        }

        Self.unload(fixture, project, as: Self.sleeperID)
        // The first cycle holds the row of the process gone; the second
        // takes it away and finds the job's grey row.
        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()

        let codes = await taken.codes
        XCTAssertEqual(codes, ["tracker_taken", "tracker_taken"])
        let desk = try await Self.desk(project, running)
        let holder = try await desk.holder(of: 1)
        XCTAssertEqual(holder, Self.sleeper)
        await running.runtime.shutdown()
    }

    /// A job's process goes on under another id (`/clear`) and is unloaded
    /// before a cycle sees it: its grey row names the new id first, and the
    /// task it held goes to the new id, which sleeps in the row (finding 6
    /// of the review of task 277).
    func testAJobUnloadedRightAfterClearKeepsItsTask() async throws {
        let project = try Self.projectPath()
        defer { Self.removeProject(project) }
        let agent = Self.process(
            pid: 4_141, parentPID: 1, path: "/private/home/.local/share/claude/versions/2.1.300",
            basename: "claude", cwd: project)
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.window, agent, Self.script]],
            preferredLanguages: ["en-US"])
        defer { fixture.remove() }
        fixture.sessionMetadataByPID = [
            agent.identity.pid: AgentSessionMetadata(
                name: "tracker", reportedState: nil, sessionIDs: [Self.claudeSession], jobID: "a1b2c3d4"),
        ]
        fixture.claudeJobs.set([ClaudeJob(
            id: "a1b2c3d4", name: "tracker", cwd: project, state: "working", updatedAt: Self.now,
            sessionID: Self.claudeSession)])
        let running = try await fixture.start()
        for fields: [String: JSONValue] in [
            ["kind": .string("create")], ["kind": .string("add_task"), "title": .string("Fix the login")],
        ] {
            _ = try await running.daemon.handle(try Self.change(project, fields), context: Self.windowCaller)
        }
        await running.daemon.runSamplingCycle()
        let jobs = await running.daemon.shared.snapshot()?.agents.map(\.jobId)
        XCTAssertEqual(jobs, ["a1b2c3d4"])
        _ = try await running.daemon.handle(
            try Self.agent(.takeTask, ["task": .number(1)]), context: Self.sessionCaller)
        let desk = try await Self.desk(project, running)
        var holder = try await desk.holder(of: 1)
        XCTAssertEqual(holder, "claude \(Self.claudeSession)")

        fixture.processProvider.list([Self.window, Self.script])
        fixture.claudeJobs.set([ClaudeJob(
            id: "a1b2c3d4", name: "tracker", cwd: project, state: "done", updatedAt: Self.now,
            sessionID: Self.sleeperID)])
        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()

        let rows = await running.daemon.shared.snapshot()?.unloadedSessions
        XCTAssertEqual(rows?.map(\.conversationId), [Self.sleeperID])
        holder = try await desk.holder(of: 1)
        XCTAssertEqual(holder, Self.sleeper)
        await running.runtime.shutdown()
    }

    /// Only the owner's window takes a session's notes or gives them back.
    func testOnlyTheWindowTakesAndGivesBackNotes() async throws {
        let (project, fixture, running) = try await Self.heldBySleeper()
        defer { Self.removeProject(project); fixture.remove() }
        for request in [
            try HelperRouteRequest.decode(kind: .trackerNotesTake, payload: ["holder": .string(Self.sleeper)]),
            try HelperRouteRequest.decode(
                kind: .trackerNotesDone, payload: ["holder": .string(Self.sleeper), "ids": .array([])]),
            try HelperRouteRequest.decode(
                kind: .trackerNotesReturn, payload: ["holder": .string(Self.sleeper), "ids": .array([])]),
        ] {
            let failed = await Self.failureCode {
                try await running.daemon.handle(request, context: Self.sessionCaller)
            }
            XCTAssertEqual(failed, "owner_only", "\(request)")
        }
        XCTAssertThrowsError(
            try HelperRouteRequest.decode(kind: .trackerNotesTake, payload: ["holder": .string("nobody")]))
        for kind in [HelperRouteKind.trackerNotesDone, .trackerNotesReturn] {
            for ids: JSONValue in [
                .array([.string("")]), .array([.string("../claude-ab")]), .array([.string(".lent-1")]),
                .string("claude-ab"),
            ] {
                XCTAssertThrowsError(
                    try HelperRouteRequest.decode(kind: kind, payload: ["holder": .string(Self.sleeper), "ids": ids]),
                    "\(kind) \(ids)")
            }
            XCTAssertThrowsError(
                try HelperRouteRequest.decode(kind: kind, payload: [
                    "holder": .string(Self.sleeper), "notes": .array([]),
                ]), "the old shape")
        }
        await running.runtime.shutdown()
    }

    // MARK: - Support

    /// Another live session beside the job, and the script it runs.
    static let otherSession = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a6c"
    static func other(in project: String) -> ProcessSnapshot {
        process(
            pid: 5_151, parentPID: 1, path: "/private/home/.local/share/claude/versions/2.1.300", basename: "claude",
            cwd: project)
    }
    static let otherScript = process(pid: 5_152, parentPID: 5_151, path: "/usr/bin/python3", basename: "python3")
    static let otherCaller = RequestContext(callerIdentity: otherScript.identity)

    /// The refusals a seam's calls met, in turn.
    actor Refusals {
        var codes: [String?] = []
        func add(_ code: String?) { codes.append(code) }
    }

    /// A project with task 1, taken by the live session `tracker`, which
    /// runs job `a1b2c3d4` ([own] the owner's or not), with session
    /// [otherSession] live beside it.
    static func heldByLiveJob(own: Bool = true) async throws -> (String, DaemonFixture, RunningDaemon) {
        let project = try projectPath()
        let worker = process(
            pid: 4_141, parentPID: 1, path: "/private/home/.local/share/claude/versions/2.1.300",
            basename: "claude", cwd: project)
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[window, worker, script, other(in: project), otherScript]],
            preferredLanguages: ["en-US"])
        fixture.sessionMetadataByPID = [
            worker.identity.pid: AgentSessionMetadata(
                name: "tracker", reportedState: nil, sessionIDs: [claudeSession], jobID: "a1b2c3d4"),
            other(in: project).identity.pid: AgentSessionMetadata(name: "other", reportedState: nil, sessionIDs: [otherSession]),
        ]
        fixture.claudeJobs.set([ClaudeJob(
            id: "a1b2c3d4", name: "tracker", cwd: project, state: "working", updatedAt: now,
            sessionID: claudeSession)])
        let running = try await fixture.start()
        for fields: [String: JSONValue] in [
            ["kind": .string("create")], ["kind": .string("add_task"), "title": .string("Fix the login")],
        ] {
            _ = try await running.daemon.handle(try change(project, fields), context: windowCaller)
        }
        if own { _ = try await running.daemon.handle(.setSessionOwn(.job("a1b2c3d4"), own: true), context: .inProcess) }
        await running.daemon.runSamplingCycle()
        let jobs = await running.daemon.shared.snapshot()?.agents.compactMap(\.jobId)
        XCTAssertEqual(jobs, ["a1b2c3d4"])
        _ = try await running.daemon.handle(try agent(.takeTask, ["task": .number(1)]), context: sessionCaller)
        let holder = try await desk(project, running).holder(of: 1)
        XCTAssertEqual(holder, "claude \(claudeSession)")
        return (project, fixture, running)
    }

    /// The job's process goes, its file naming [conversation] now.
    static func unload(_ fixture: DaemonFixture, _ project: String, as conversation: String) {
        fixture.processProvider.list([window, other(in: project), otherScript])
        fixture.claudeJobs.set([ClaudeJob(
            id: "a1b2c3d4", name: "tracker", cwd: project, state: "done", updatedAt: now, sessionID: conversation)])
    }

    /// As `heldBySleeper`, the sleeper a job of Claude Code's the owner's,
    /// `a1b2c3d4`, that the helper's own cycles find with no process.
    static func heldBySleepingJob() async throws -> (String, DaemonFixture, RunningDaemon) {
        let project = try projectPath()
        let (fixture, running) = try await start(agentCwd: project)
        for fields: [String: JSONValue] in [
            ["kind": .string("create")], ["kind": .string("add_task"), "title": .string("Fix the login")],
        ] {
            _ = try await running.daemon.handle(try change(project, fields), context: windowCaller)
        }
        await running.daemon.runSamplingCycle()
        let desk = try await desk(project, running)
        _ = try await desk.apply(.agentStatus(
            number: 1, by: TrackerAgent(holder: sleeper, author: "session sleeper"), status: .working, slug: nil,
            expecting: nil))
        fixture.claudeJobs.set([ClaudeJob(
            id: "a1b2c3d4", name: "sleeper", cwd: project, state: "done", updatedAt: now, sessionID: sleeperID)])
        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()
        let grey = await running.daemon.shared.snapshot()?.unloadedSessions.first?.id
        _ = try await running.daemon.handle(.setSessionOwn(.session(try XCTUnwrap(grey)), own: true), context: .inProcess)
        await running.daemon.runSamplingCycle()
        let rows = await running.daemon.shared.snapshot()?.unloadedSessions
        XCTAssertEqual(rows?.map(\.own), [true])
        XCTAssertEqual(rows?.map(\.conversationId), [sleeperID])
        return (project, fixture, running)
    }

    /// The window's take of the sleeper's notes, by their words.
    static func take(_ running: RunningDaemon) async throws -> [String] {
        try await borrow(running).map(\.text)
    }

    /// The window's take of the sleeper's notes, each with its id.
    static func borrow(_ running: RunningDaemon) async throws -> [(id: String, text: String)] {
        let answer = try await running.daemon.handle(
            try HelperRouteRequest.decode(kind: .trackerNotesTake, payload: ["holder": .string(sleeper)]),
            context: windowCaller)
        guard case let .array(notes)? = answer.payload["notes"] else { return [] }
        return notes.compactMap {
            guard case let .object(note) = $0, case let .string(id)? = note["id"], case let .string(text)? = note["text"]
            else { return nil }
            return (id, text)
        }
    }

    /// The window gives the sleeper's notes [ids] back.
    static func giveBack(_ running: RunningDaemon, _ ids: [String]) async throws {
        _ = try await running.daemon.handle(
            try HelperRouteRequest.decode(kind: .trackerNotesReturn, payload: [
                "holder": .string(sleeper), "ids": .array(ids.map(JSONValue.string)),
            ]),
            context: windowCaller)
    }

    /// The items the waking notes waiting for [session] are about.
    static func wakes(_ running: RunningDaemon, session: String) async -> [Int] {
        await running.daemon.trackerNoticeBox?.wakes(vendor: .claude, sessionID: session).map(\.item) ?? []
    }

    static let now = Date(timeIntervalSince1970: 2_000_000_000)
    static let window = process(pid: 7_171, parentPID: 1, path: DaemonFixture.windowPath, basename: "saqlume")
    static let script = process(pid: 4_142, parentPID: 4_141, path: "/usr/bin/python3", basename: "python3")
    static let windowCaller = RequestContext(callerIdentity: window.identity)
    static let sessionCaller = RequestContext(callerIdentity: script.identity)
    /// The live session the fixture runs, named `tracker`.
    static let claudeSession = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"
    /// The conversation of the holder asleep.
    static let sleeperID = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a99"
    static var sleeper: String { "claude \(sleeperID)" }

    /// A project with task 1, held by the sleeper, whose grey row the
    /// snapshot shows ([own] the owner's or not); the session `tracker`
    /// lives beside it.
    static func heldBySleeper(
        own: Bool = true, eventPatience: Duration = .zero
    ) async throws -> (String, DaemonFixture, RunningDaemon) {
        let project = try projectPath()
        let (fixture, running) = try await start(agentCwd: project, eventPatience: eventPatience)
        for fields: [String: JSONValue] in [
            ["kind": .string("create")], ["kind": .string("add_task"), "title": .string("Fix the login")],
        ] {
            _ = try await running.daemon.handle(try change(project, fields), context: windowCaller)
        }
        await running.daemon.runSamplingCycle()
        let desk = try await desk(project, running)
        _ = try await desk.apply(.agentStatus(
            number: 1, by: TrackerAgent(holder: sleeper, author: "session sleeper"), status: .working, slug: nil,
            expecting: nil))
        try await showAsleep(running, [row(sleeperID, own: own, cwd: project)])
        return (project, fixture, running)
    }

    static func desk(_ project: String, _ running: RunningDaemon) async throws -> TrackerDesk {
        let desks = await running.daemon.trackerState.desks
        return try XCTUnwrap(desks[project])
    }

    /// A grey row of the conversation [id]: a Claude Code job's, or a Codex
    /// thread's.
    static func row(
        _ id: String, own: Bool = true, vendor: AgentVendor = .claude, cwd: String
    ) -> UnloadedSession {
        UnloadedSession(
            id: vendor == .codex ? "thread-codex-501-\(id)" : "job-claude-501-\(id)", vendor: vendor,
            jobId: vendor == .codex ? nil : "job-\(id)", threadId: vendor == .codex ? id : nil,
            conversationId: vendor == .codex ? nil : id, name: "sleeper", cwd: cwd,
            cwdBasename: (cwd as NSString).lastPathComponent, jobState: "done", unloadedAt: now, own: own)
    }

    /// Publishes the last snapshot again with [rows] as its grey rows, as a
    /// cycle that found them would.
    static func showAsleep(_ running: RunningDaemon, _ rows: [UnloadedSession]) async throws {
        let current = await running.daemon.shared.snapshot()
        let host = try current?.host ?? HostSample(
            capturedAt: now, cpuPercent: MachineCPUShare(percent: 1), memoryUsedBytes: 1, memoryTotalBytes: 2)
        await running.daemon.publish(Snapshot(
            capturedAt: current?.capturedAt ?? now, host: host, agents: current?.agents ?? [],
            incidents: current?.incidents ?? [], settings: Settings(sleepMode: .off, monitoringEnabled: true),
            unloadedSessions: rows, trackers: current?.trackers ?? [], trackerWorkflowMark: 0, trackerDirectoryMark: 0))
    }

    /// The snapshot as the window gets it.
    static func wire(_ snapshot: Snapshot) throws -> [String: JSONValue] {
        try ProtocolCodec.encodeDomain(snapshot)
    }

    /// Task 1 laid on the standard's last stage, waiting on the owner since
    /// wait 1; its file.
    static func onTheLastStage(_ project: String, _ running: RunningDaemon) throws -> String {
        let folder = try XCTUnwrap(
            try FileManager.default.contentsOfDirectory(atPath: project + "/.saqlume/tracker").first { $0.hasPrefix("1-") })
        let path = project + "/.saqlume/tracker/" + folder + "/task.md"
        let text = try String(contentsOfFile: path, encoding: .utf8)
        XCTAssertTrue(text.contains("status: working\n"), text)
        try text.replacingOccurrences(
            of: "status: working\n", with: "status: review\nstage: acceptance\nentered: acceptance\nwait: 1\n"
        ).write(toFile: path, atomically: false, encoding: .utf8)
        return path
    }

    /// The notes the session [session] has waiting, taken.
    static func notice(_ running: RunningDaemon, session: String) async -> String? {
        await running.daemon.trackerNoticeBox?.take(vendor: .claude, sessionID: session)
    }

    static func owner(
        _ project: String, _ running: RunningDaemon, _ fields: [String: JSONValue], delivered: Bool? = false
    ) async throws {
        var fields = fields
        if let delivered { fields["delivered"] = .bool(delivered) }
        _ = try await running.daemon.handle(try change(project, fields), context: windowCaller)
    }

    static func start(
        agentCwd: String, name: String = "tracker", eventPatience: Duration = .zero
    ) async throws -> (DaemonFixture, RunningDaemon) {
        let agent = process(
            pid: 4_141, parentPID: 1, path: "/private/home/.local/share/claude/versions/2.1.300",
            basename: "claude", cwd: agentCwd)
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[window, agent, script]],
            preferredLanguages: ["en-US"])
        fixture.sessionMetadataByPID = [
            agent.identity.pid: AgentSessionMetadata(name: name, reportedState: nil, sessionID: claudeSession),
        ]
        fixture.trackerEventPatience = eventPatience
        return (fixture, try await fixture.start())
    }

    static func agent(_ kind: HelperRouteKind, _ payload: [String: JSONValue]) throws -> HelperRouteRequest {
        try HelperRouteRequest.decode(kind: kind, payload: payload)
    }

    static func change(_ project: String, _ change: [String: JSONValue]) throws -> HelperRouteRequest {
        try HelperRouteRequest.decode(
            kind: .trackerChange, payload: ["project": .string(project), "change": .object(change)])
    }

    /// A git checkout in a folder of its own.
    static func projectPath() throws -> String {
        let project = testTemporaryRoot + "/sh-" + UUID().uuidString.prefix(8).lowercased() + "/app"
        try FileManager.default.createDirectory(atPath: project + "/.git", withIntermediateDirectories: true)
        return project
    }

    static func removeProject(_ project: String) {
        try? FileManager.default.removeItem(atPath: (project as NSString).deletingLastPathComponent)
    }

    static func process(
        pid: Int32, parentPID: Int32, path: String, basename: String, cwd: String = "/private/project"
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(
                pid: pid, startTime: UInt64(now.addingTimeInterval(-600).timeIntervalSince1970 * 1_000_000),
                uid: getuid()),
            parentPID: parentPID, resolvedExecutablePath: path, cwd: cwd, cpuPercent: MachineCPUShare(percent: 0),
            residentBytes: 1_024, basename: basename)
    }

    static func failureCode(_ body: () async throws -> HelperRouteResponse) async -> String? {
        do {
            _ = try await body()
            return nil
        } catch {
            return (error as? any HelperRouteFailure)?.routeFailureCode ?? "\(error)"
        }
    }
}
