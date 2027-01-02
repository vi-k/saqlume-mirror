import Foundation
import XCTest

@testable import SaqlumeCore

/// A task waiting on others (task 135): the desk's side of the waits model
/// (`tool/tracker_model/TrackerWaits.tla`). Each case names the property or
/// the rule of the model it holds.
final class TrackerWaitsTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.saqlume/tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let agent = TrackerAgent(holder: "claude A", author: "session app")
    private let lead = TrackerAgent(holder: "claude L", author: "session lead")

    override func setUp() {
        super.setUp()
        project = testTemporaryRoot + "/tw-" + String(UUID().uuidString.prefix(8).lowercased())
        try? fm.createDirectory(atPath: project, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? fm.removeItem(atPath: project)
        super.tearDown()
    }

    // MARK: Helpers

    private func desk(live: Set<String> = ["claude A", "claude L"]) async throws -> TrackerDesk {
        let start = ISO8601DateFormatter().date(from: "2026-12-06T05:00:00Z")!
        let desk = TrackerDesk(
            project: project, clock: { start }, zone: zone, isLive: { live.contains($0) })
        _ = try await desk.apply(.create)
        return desk
    }

    private func read(_ relative: String) -> String {
        (try? String(contentsOfFile: place(relative, in: tracker), encoding: .utf8)) ?? "<missing>"
    }

    private func write(_ relative: String, _ text: String) {
        try? text.write(toFile: place(relative, in: tracker), atomically: false, encoding: .utf8)
    }

    /// Task [title] made and its header changed: the workflow mark taken
    /// off (a task from before the stages: these cases are not about its
    /// gates) and [lines] put in place of `status: open`.
    @discardableResult
    private func task(
        _ desk: TrackerDesk, _ title: String, folder: String, epic: Int? = nil,
        _ lines: String = "status: open\n"
    ) async throws -> TrackerIndex {
        let index = try await desk.apply(.addTask(epic: epic, title: title, body: nil, after: nil))
        let file = (index.items.first { $0.title == title }?.folder ?? folder) + "/task.md"
        write(
            file,
            read(file).replacingOccurrences(of: "workflow: 1\n", with: "")
                .replacingOccurrences(of: "status: open\n", with: lines))
        await desk.rescan()
        return await desk.index()
    }

    private func refusal(_ body: () async throws -> TrackerIndex) async -> TrackerRefusal? {
        do {
            _ = try await body()
            return nil
        } catch {
            return error as? TrackerRefusal
        }
    }

    private func wait(
        _ desk: TrackerDesk, _ number: Int, on waits: [Int], by: TrackerAgent? = nil, quote: String? = nil
    ) async throws -> TrackerIndex {
        try await desk.apply(
            .agentStatus(
                number: number, by: by ?? agent, status: .waiting, slug: nil, expecting: nil, quote: quote,
                waits: waits))
    }

    /// The subjects of the tracker history's last `count` commits.
    private func historySubjects(_ count: Int) -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: TrackerHistory.git()!)
        process.arguments =
            ["--git-dir=\(history(tracker))/.git", "--work-tree=\(history(tracker))", "--no-optional-locks"]
            + ["log", "-\(count)", "--format=%s"]
        process.currentDirectoryURL = URL(fileURLWithPath: tracker)
        process.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    private func notes(_ file: String) -> [String] {
        TrackerFormat.parse(read(file)).entries.filter { $0.author == "note" }.map {
            $0.text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    // MARK: Setting a wait

    /// AgentMayWait: the holder of a task at work, on any stage. The holder
    /// goes, the stage stays (WaitingHeldByNobody, WaitKeepsStage).
    func testTheHolderSetsATaskAtWorkToWait() async throws {
        let desk = try await desk()
        try await task(desk, "Ждущая", folder: "1-zhdushchaya", "status: working\nsession: claude A\nstage: build\n")
        try await task(desk, "Нужная", folder: "2-nuzhnaya")

        let index = try await wait(desk, 1, on: [2, 2])

        let item = try XCTUnwrap(index.item(1))
        XCTAssertEqual(item.status, .waiting)
        XCTAssertEqual(item.waits, [2], "each task once")
        XCTAssertNil(item.session)
        XCTAssertEqual(item.stage, "build")
        XCTAssertEqual(notes("1-zhdushchaya/task.md").last, "waits on #2 by app")
    }

    /// WaitingHeldByNobody: no session takes a waiting task, moves it or
    /// hands it over; the refusal names what it waits on.
    func testNoSessionTakesAWaitingTask() async throws {
        let desk = try await desk()
        try await task(desk, "Ждущая", folder: "1-zhdushchaya", "status: working\nsession: claude A\n")
        try await task(desk, "Нужная", folder: "2-nuzhnaya")
        try await task(desk, "Третья", folder: "3-tretya")
        _ = try await wait(desk, 1, on: [2, 3])

        for status in [TrackerStatus.working, .review, .open, .done] {
            let refused = await refusal {
                try await desk.apply(.agentStatus(number: 1, by: self.agent, status: status, slug: nil, expecting: nil))
            }
            XCTAssertEqual(refused, TrackerRefusal.waiting(1, [2, 3]), "\(status)")
        }
        let refused = await refusal {
            try await desk.apply(
                .agentStage(number: 1, by: self.agent, stage: "build", skip: nil, workflow: .standard(.en)))
        }
        XCTAssertEqual(refused, TrackerRefusal.waiting(1, [2, 3]))
        XCTAssertEqual(refused?.routeFailureCode, "tracker_waiting")
        XCTAssertEqual(
            refused?.routeFailureMessage,
            "Task 1 waits on #2 and #3: it opens again by itself once they all close. When there is nothing left "
                + "to wait for, the owner lifts the wait, or you with set_task status open. On what you may: "
                + "deferring in the answer of describe_tracker.")
    }

    /// WaitAtGateOnOwnersWord: on review, only on the owner's words since
    /// the handing over, which the session quotes.
    func testATaskOnReviewWaitsOnlyOnTheOwnersWord() async throws {
        let desk = try await desk()
        try await task(desk, "Ждущая", folder: "1-zhdushchaya", "status: working\nsession: claude A\n")
        try await task(desk, "Нужная", folder: "2-nuzhnaya")
        _ = try await desk.apply(.agentStatus(number: 1, by: agent, status: .review, slug: nil, expecting: nil))

        var refused = await refusal { try await self.wait(desk, 1, on: [2]) }
        XCTAssertEqual(refused?.routeFailureCode, "tracker_bad_wait", "the owner has said nothing")

        _ = try await desk.apply(.ownerSaid(number: 1, holder: agent.holder, text: "Вливай, пусть ждёт #2."))
        refused = await refusal { try await self.wait(desk, 1, on: [2], quote: "Начинай") }
        XCTAssertEqual(refused?.routeFailureCode, "tracker_bad_wait", "no such words")

        let index = try await wait(desk, 1, on: [2], quote: "пусть ждёт")
        XCTAssertEqual(index.item(1)?.status, .waiting)
        XCTAssertEqual(
            notes("1-zhdushchaya/task.md").last, "waits on #2 by app on the owner's word: Вливай, пусть ждёт #2.")
    }

    /// The codex review of task 170, round 4: words a task waits on count
    /// when all the entry names is among them, line by line as before.
    func testAWaitTakesTheWholeEntrysNumbers() async throws {
        let desk = try await desk()
        try await task(desk, "Ждущая", folder: "1-zhdushchaya", "status: working\nsession: claude A\n")
        try await task(desk, "Нужная", folder: "2-nuzhnaya")
        _ = try await desk.apply(.agentStatus(number: 1, by: agent, status: .review, slug: nil, expecting: nil))
        _ = try await desk.apply(.ownerSaid(number: 1, holder: agent.holder, text: "пусть ждёт #2\nбери #3"))
        let refused = await refusal { try await self.wait(desk, 1, on: [2], quote: "пусть ждёт #2") }
        XCTAssertEqual(refused?.routeFailureCode, "tracker_bad_wait")
    }

    /// AgentMayWait: the epic's lead, on an open task of the epic nobody
    /// holds; not on one another session holds, nor outside its epic.
    func testTheLeadSetsAnOpenTaskOfItsEpicToWait() async throws {
        let desk = try await desk()
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        _ = try await desk.apply(.agentStatus(number: 1, by: lead, status: .working, slug: nil, expecting: nil))
        try await task(desk, "Ждущая", folder: "1-epik/2-zhdushchaya", epic: 1)
        try await task(desk, "Нужная", folder: "3-nuzhnaya")
        try await task(desk, "Чужая", folder: "1-epik/4-chuzhaya", epic: 1, "status: working\nsession: claude A\n")

        let index = try await wait(desk, 2, on: [3], by: lead)
        XCTAssertEqual(index.item(2)?.status, .waiting)

        let refused = await refusal { try await self.wait(desk, 4, on: [3], by: self.lead) }
        XCTAssertEqual(refused, .taken(4))
        let loose = await refusal { try await self.wait(desk, 3, on: [2], by: self.lead) }
        XCTAssertEqual(loose, .notHeld(3))
    }

    /// WaitList: not empty, not itself, a live task not closed.
    func testAWaitNamesLiveTasksNotClosed() async throws {
        let desk = try await desk()
        try await task(desk, "Ждущая", folder: "1-zhdushchaya", "status: working\nsession: claude A\n")
        try await task(desk, "Закрытая", folder: "2-zakrytaya")
        _ = try await desk.apply(.setStatus(number: 2, status: .done))
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))

        for (waits, reason) in [
            ([Int](), "no task to wait on was named"), ([1], "a task does not wait on itself"),
            ([2], "#2 is closed"), ([9], "the tracker has no task #9"),
            ([3], "#3 is an epic, a release or a routine, not a task"),
        ] {
            let refused = await refusal { try await self.wait(desk, 1, on: waits) }
            XCTAssertEqual(refused, .badWait(1, reason), "\(waits)")
        }
    }

    /// NoWaitCycle: directly and through a third task (the model's mutant
    /// waits-reach-one-step).
    func testTasksDoNotWaitOnEachOtherInACircle() async throws {
        let desk = try await desk()
        for (title, folder) in [("Первая", "1-pervaya"), ("Вторая", "2-vtoraya"), ("Третья", "3-tretya")] {
            try await task(desk, title, folder: folder, "status: working\nsession: claude A\n")
        }
        _ = try await wait(desk, 1, on: [2])
        var refused = await refusal { try await self.wait(desk, 2, on: [1]) }
        XCTAssertEqual(refused, .waitCycle(2, 1))
        XCTAssertEqual(refused?.routeFailureCode, "tracker_wait_cycle")

        _ = try await wait(desk, 2, on: [3])
        refused = await refusal { try await self.wait(desk, 3, on: [1]) }
        XCTAssertEqual(refused, .waitCycle(3, 1))
    }

    // MARK: The owner

    /// OwnerWait and Lift: the owner sets a wait whoever holds the task,
    /// and lifts it into open on the same stage; nothing else but a close
    /// or a deferral (WaitingLeavesAsDesigned).
    func testTheOwnerSetsAndLiftsAWait() async throws {
        let desk = try await desk()
        try await task(desk, "Ждущая", folder: "1-zhdushchaya", "status: working\nsession: claude A\nstage: build\n")
        try await task(desk, "Нужная", folder: "2-nuzhnaya")

        var index = try await desk.apply(.setWaits(number: 1, waits: [2]))
        XCTAssertEqual(index.item(1)?.status, .waiting)
        XCTAssertNil(index.item(1)?.session)
        XCTAssertEqual(notes("1-zhdushchaya/task.md").last, "waits on #2 by the owner")

        for status in [TrackerStatus.working, .review, .returned, .waiting] {
            let refused = await refusal { try await desk.apply(.setStatus(number: 1, status: status)) }
            XCTAssertEqual(refused?.routeFailureCode, status == .waiting ? "tracker_bad_wait" : "tracker_bad_status")
        }

        index = try await desk.apply(.setStatus(number: 1, status: .open))
        let item = try XCTUnwrap(index.item(1))
        XCTAssertEqual(item.status, .open)
        XCTAssertEqual(item.waits, [])
        XCTAssertEqual(item.stage, "build")
        XCTAssertNil(TrackerFormat.parse(read("1-zhdushchaya/task.md")).value("waits"))
        XCTAssertEqual(notes("1-zhdushchaya/task.md").last, "wait lifted by the owner")
    }

    // MARK: The end of a wait

    /// CloseAs: the last task waited on closes, the waiting task is open on
    /// its stage, in the same change; with no lead it gets woke for the
    /// owner (WakeIsHeard), which a session's take takes away
    /// (WokeOnlyWhileOpen).
    func testTheLastCloseOpensTheWaitingTask() async throws {
        let desk = try await desk()
        try await task(desk, "Ждущая", folder: "1-zhdushchaya", "status: working\nsession: claude A\nstage: build\n")
        try await task(desk, "Нужная", folder: "2-nuzhnaya")
        try await task(desk, "Третья", folder: "3-tretya")
        _ = try await wait(desk, 1, on: [2, 3])

        var index = try await desk.apply(.setStatus(number: 2, status: .dropped))
        XCTAssertEqual(index.item(1)?.status, .waiting, "WaitEndsOnlyWhenDone: #3 is open still")
        XCTAssertEqual(index.item(1)?.waits, [3])
        XCTAssertEqual(notes("1-zhdushchaya/task.md").last, "#2 dropped")

        index = try await desk.apply(.setStatus(number: 3, status: .done))
        let item = try XCTUnwrap(index.item(1))
        XCTAssertEqual(item.status, .open)
        XCTAssertEqual(item.waits, [])
        XCTAssertEqual(item.stage, "build")
        XCTAssertEqual(item.woke, "2026-12-06T10:00:00+05:00")
        XCTAssertEqual(
            Array(notes("1-zhdushchaya/task.md").suffix(2)), ["#3 done", "waiting over: you may go on at stage build"])
        let told = await desk.lastEvents
        XCTAssertTrue(told.isEmpty, "nobody to tell: the panel tells the owner")

        index = try await desk.apply(.agentStatus(number: 1, by: agent, status: .working, slug: nil, expecting: nil))
        XCTAssertNil(index.item(1)?.woke)
    }

    /// WakeIsHeard: a task of an epic with a live lead; the lead hears,
    /// and no woke is written.
    func testTheEpicsLeadHearsTheWaitEnd() async throws {
        let desk = try await desk()
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        _ = try await desk.apply(.agentStatus(number: 1, by: lead, status: .working, slug: nil, expecting: nil))
        try await task(desk, "Ждущая", folder: "1-epik/2-zhdushchaya", epic: 1, "status: working\nsession: claude A\n")
        try await task(desk, "Нужная", folder: "3-nuzhnaya")
        _ = try await wait(desk, 2, on: [3])

        let index = try await desk.apply(.setStatus(number: 3, status: .done))

        XCTAssertEqual(index.item(2)?.status, .open)
        XCTAssertNil(index.item(2)?.woke)
        let events = await desk.lastEvents
        XCTAssertEqual(events.map(\.session), ["claude L"])
        XCTAssertEqual(events.first?.number, 2)
        XCTAssertEqual(
            events.first?.text,
            "[event 2-1] Saqlume: task 2 \"Ждущая\" no longer waits: #3 closed. It is open, nobody holds it: "
                + "take it with take_task to go on.")
    }

    /// Every way a task closes comes through the end of a wait: a
    /// session's done on the owner's word too.
    func testASessionsDoneEndsTheWait() async throws {
        let desk = try await desk()
        try await task(desk, "Ждущая", folder: "1-zhdushchaya", "status: working\nsession: claude A\n")
        try await task(desk, "Нужная", folder: "2-nuzhnaya", "status: working\nsession: claude L\n")
        _ = try await wait(desk, 1, on: [2])
        _ = try await desk.apply(.agentStatus(number: 2, by: lead, status: .review, slug: nil, expecting: nil))
        _ = try await desk.apply(.ownerSaid(number: 2, holder: lead.holder, text: "Задачу принимаю."))

        let index = try await desk.apply(
            .agentStatus(number: 2, by: lead, status: .done, slug: nil, expecting: nil))

        XCTAssertNil(index.item(2))
        XCTAssertEqual(index.item(1)?.status, .open)
    }

    /// A task closed with no change to end its waits — outside, or by a
    /// change cut short — lets its waiters go on the next reading; with no
    /// change to carry an event, the owner's panel hears (the codex review
    /// of task 135, finding 2).
    func testAWaitOwedEndsOnTheNextReading() async throws {
        let desk = try await desk()
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        _ = try await desk.apply(.agentStatus(number: 1, by: lead, status: .working, slug: nil, expecting: nil))
        try await task(desk, "Ждущая", folder: "1-epik/2-zhdushchaya", epic: 1, "status: open\nstage: build\n")
        try await task(desk, "Нужная", folder: "3-nuzhnaya")
        _ = try await desk.apply(.setWaits(number: 2, waits: [3]))
        write("3-nuzhnaya/task.md", read("3-nuzhnaya/task.md").replacingOccurrences(of: "status: open", with: "status: done"))

        await desk.rescan()

        let index = await desk.index()
        XCTAssertNil(index.item(3), "#3 went into the archive")
        let item = try XCTUnwrap(index.item(2))
        XCTAssertEqual(item.status, .open)
        XCTAssertEqual(item.stage, "build")
        XCTAssertEqual(item.woke, "2026-12-06T10:00:00+05:00")
        XCTAssertEqual(
            Array(notes("1-epik/2-zhdushchaya/task.md").suffix(2)),
            ["#3 done", "waiting over: you may go on at stage build"])
        XCTAssertTrue(historySubjects(3).contains("Let the tasks waiting on closed ones go"), "\(historySubjects(3))")
    }

    /// A task waited on, removed with its folder, is nothing left to wait
    /// for (the codex review of task 135, finding M4).
    func testARemovedTaskLetsItsWaitersGo() async throws {
        let desk = try await desk()
        try await task(desk, "Ждущая", folder: "1-zhdushchaya")
        try await task(desk, "Нужная", folder: "2-nuzhnaya")
        _ = try await desk.apply(.setWaits(number: 1, waits: [2]))

        let index = try await desk.apply(.remove(number: 2, withTasks: false))

        XCTAssertEqual(index.item(1)?.status, .open)
        XCTAssertEqual(Array(notes("1-zhdushchaya/task.md").suffix(2)), ["#2 removed", "waiting over: you may go on"])
    }

    /// Words typed into a console go into the feed of each task its session
    /// holds: words naming only the task to wait on let none of two tasks on
    /// review wait; the task's own number does (the codex review of task
    /// 135, finding 4).
    func testWordsToSeveralTasksLetNoneOfThemWait() async throws {
        let desk = try await desk()
        try await task(desk, "Первая", folder: "1-pervaya", "status: working\nsession: claude A\n")
        try await task(desk, "Вторая", folder: "2-vtoraya", "status: working\nsession: claude A\n")
        try await task(desk, "Нужная", folder: "3-nuzhnaya")
        for number in [1, 2] {
            _ = try await desk.apply(.agentStatus(number: number, by: agent, status: .review, slug: nil, expecting: nil))
            _ = try await desk.apply(.ownerSaid(number: number, holder: agent.holder, text: "Пусть ждёт #3."))
        }

        let refused = await refusal { try await self.wait(desk, 1, on: [3], quote: "пусть ждёт") }
        XCTAssertEqual(refused?.routeFailureCode, "tracker_bad_wait")

        _ = try await desk.apply(.ownerSaid(number: 1, holder: agent.holder, text: "#1 пусть ждёт #3."))
        let index = try await wait(desk, 1, on: [3], quote: "#1 пусть ждёт #3")
        XCTAssertEqual(index.item(1)?.status, .waiting)
    }

    /// WaitingHeldByNobody: no session moves a waiting task into another
    /// epic, where another lead would hear its end (the codex review of
    /// task 135, finding M1).
    func testNoSessionMovesAWaitingTask() async throws {
        let desk = try await desk()
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        try await task(desk, "Ждущая", folder: "2-zhdushchaya")
        try await task(desk, "Нужная", folder: "3-nuzhnaya")
        _ = try await desk.apply(.setWaits(number: 2, waits: [3]))

        let refused = await refusal {
            try await desk.apply(.agentPlace(number: 2, epic: 1, after: nil, by: self.agent))
        }

        XCTAssertEqual(refused, .waiting(2, [3]))
    }

    /// A task closed while a save goes on in its folder stays out of the
    /// archive for now, and the close stands: the task waiting on it is
    /// woken (codex review 2026-12-06, round 5, finding 4).
    func testAClosedTaskHeldOutOfTheArchiveEndsTheWait() async throws {
        let desk = try await desk()
        try await task(desk, "Ждущая", folder: "1-zhdushchaya", "status: working\nsession: claude A\n")
        try await task(desk, "Нужная", folder: "2-nuzhnaya")
        _ = try await wait(desk, 1, on: [2])
        write("2-nuzhnaya/task.md.sb-0123abcd-AbC123", "half\n")

        let index = try await desk.apply(.setStatus(number: 2, status: .done))

        XCTAssertEqual(index.item(2)?.status, .done)
        XCTAssertEqual(index.item(1)?.status, .open)
    }

    /// A save that ends as the snapshot is checked, its file renamed over
    /// an attachment with new bytes, holds the task out of the archive for
    /// now, and the close stands all the same (codex review 2026-12-06,
    /// round 7, finding 2).
    func testASaveEndingWithNewBytesAsTheSnapshotIsCheckedEndsTheWait() async throws {
        let desk = try await desk()
        try await task(desk, "Ждущая", folder: "1-zhdushchaya", "status: working\nsession: claude A\n")
        try await task(desk, "Нужная", folder: "2-nuzhnaya")
        write("2-nuzhnaya/notes.txt", "old\n")
        _ = try await wait(desk, 1, on: [2])
        write("2-nuzhnaya/notes.txt.sb-0123abcd-AbC123", "new\n")
        let tracker = self.tracker
        await desk.setHooks(
            .init(beforeHolding: { _, folder in
                rename(
                    tracker + "/" + folder + "/notes.txt.sb-0123abcd-AbC123", tracker + "/" + folder + "/notes.txt")
            }))

        let index = try await desk.apply(.setStatus(number: 2, status: .done))
        await desk.setHooks(.init())

        XCTAssertEqual(index.item(2)?.status, .done)
        XCTAssertEqual(index.item(1)?.status, .open)
        XCTAssertNil(index.archive?.row(2))
        // Held, not stuck: the next preparation takes it.
        await desk.rescan()
        let after = await desk.index()
        XCTAssertNotNil(after.archive?.row(2))
    }

    /// The owner's look at the task takes woke away (tracker_seen), and
    /// writes nothing on a task without it.
    func testTheOwnersLookTakesWokeAway() async throws {
        let desk = try await desk()
        try await task(desk, "Ждущая", folder: "1-zhdushchaya", "status: open\nwoke: 2026-12-06T10:00:00+05:00\n")

        var index = try await desk.apply(.lookedAt(number: 1))
        XCTAssertNil(index.item(1)?.woke)
        let before = read("1-zhdushchaya/task.md")
        index = try await desk.apply(.lookedAt(number: 1))
        XCTAssertEqual(read("1-zhdushchaya/task.md"), before)
    }

    /// A waiting task keeps its epic from closing, as a deferred one does.
    func testAnEpicWithAWaitingTaskDoesNotClose() async throws {
        let desk = try await desk()
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        try await task(desk, "Ждущая", folder: "1-epik/2-zhdushchaya", epic: 1)
        try await task(desk, "Нужная", folder: "3-nuzhnaya")
        _ = try await desk.apply(.setWaits(number: 2, waits: [3]))

        let refused = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }

        XCTAssertEqual(refused, .epicNotFinished(1, 1))
    }
}
