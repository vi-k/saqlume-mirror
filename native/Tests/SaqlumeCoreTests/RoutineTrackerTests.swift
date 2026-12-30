import Foundation
import XCTest
@testable import SaqlumeCore

/// A periodic task as an item of the tracker (task 84, step 4 of the plan):
/// the scan reads it, the changes of a task refuse it, the archive keeps it.
final class RoutineTrackerTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.saqlume/tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let now = ISO8601DateFormatter().date(from: "2026-12-13T10:00:00Z")!

    private let header = """
        ---
        title: Почта
        status: open
        order: 4096
        rule: every 30m
        runner: command
        command: tool/mail.sh
        next: 2026-12-13T15:30:00+05:00
        run: mail-3 schedule 2026-12-13T15:00:00+05:00 2026-12-13T15:00:20+05:00 command 2026-12-13T15:00:20+05:00
        runs: 3
        ---
        Проверить почту.
        """

    override func setUpWithError() throws {
        try super.setUpWithError()
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        project = testTemporaryRoot + "/pt-" + String(UUID().uuidString.prefix(8).lowercased())
        try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? fm.removeItem(atPath: project)
        super.tearDown()
    }

    private func makeDesk(_ changed: [String: Int] = [:]) -> TrackerDesk {
        let now = self.now
        let tuned = SettingValues(
            catalog: SettingCatalog(host: SettingHost(cores: 8, memoryBytes: 16 << 30)),
            changed: changed.mapValues(SettingValue.integer))
        return TrackerDesk(project: project, clock: { now }, zone: zone, tuned: { tuned })
    }

    private func read(_ relative: String) -> String? {
        try? String(contentsOfFile: place(relative, in: tracker), encoding: .utf8)
    }

    private func write(_ relative: String, _ text: String) {
        let path = place(relative, in: tracker)
        try? fm.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? text.write(toFile: path, atomically: false, encoding: .utf8)
    }

    private let mail = RoutineKey.of("mail")

    /// A tracker with task 1 and routine `@mail` (task 426).
    private func deskWithRoutine(_ text: String? = nil) async throws -> TrackerDesk {
        let desk = makeDesk()
        _ = try await desk.apply(.create)
        _ = try await desk.apply(.addTask(epic: nil, title: "Task", body: nil, after: nil))
        write("routines/mail/routine.md", text ?? header)
        write("routines/mail/runs.jsonl", "")
        await desk.rescan()
        await desk.ready()
        return desk
    }

    private func refusal(_ body: () async throws -> Void) async -> TrackerRefusal? {
        do {
            try await body()
            return nil
        } catch let refusal as TrackerRefusal {
            return refusal
        } catch {
            XCTFail("\(error)")
            return nil
        }
    }

    // MARK: - The holder of a run

    /// The session at work on a routine's run goes on under a new id
    /// (`/clear`): the routine is its still, as a task it holds is, and the
    /// run's `finish_run` under the new id finds it (task 426, step 4,
    /// D36). Before, the hand-over read the tasks alone, and the routine
    /// stayed with the id left.
    func testANewIdOfTheSessionAtARunHoldsTheRoutine() async throws {
        let desk = try await deskWithRoutine(
            header.replacingOccurrences(of: "runs: 3\n", with: "runs: 3\nsession: claude A\n"))
        let move = TrackerRekey(from: "claude A", to: "claude C")
        XCTAssertTrue(TrackerDesk.names(move, project: project), "the tracker names the session")

        _ = try await desk.apply(.rekeyHolder(from: "claude A", to: "claude C"))

        let doc = TrackerFormat.parse(read("routines/mail/routine.md") ?? "")
        XCTAssertEqual(doc.session, "claude C")
        let item = await desk.index().routine(mail)
        XCTAssertEqual(item?.session, "claude C")
        XCTAssertFalse(
            TrackerDesk.names(TrackerRekey(from: "claude B", to: "claude D"), project: project),
            "a session holding nothing is no one's here")
    }

    // MARK: - The scan

    func testTheScanReadsARoutineApartFromTheTasks() async throws {
        let desk = try await deskWithRoutine()
        let index = await desk.index()
        let item = try XCTUnwrap(index.routine(mail))
        XCTAssertEqual(index.items.map(\.number), [1], "no routine among the tasks")
        XCTAssertEqual(item.routineKey, mail)
        XCTAssertEqual(item.folder, "routines/mail")
        XCTAssertEqual(item.number, 0, "no number")
        XCTAssertTrue(item.isRoutine)
        XCTAssertEqual(item.kind, .routine)
        XCTAssertEqual(item.file, "routine.md")
        XCTAssertNil(item.status, "a periodic task has no status of a task")
        XCTAssertEqual(item.title, "Почта")
        XCTAssertEqual(item.routine?.status, .open)
        XCTAssertEqual(item.routine?.rule, "every 30m")
        XCTAssertEqual(item.routine?.runner, .command)
        XCTAssertEqual(item.routine?.command, "tool/mail.sh")
        XCTAssertEqual(item.routine?.run, "mail-3")
        XCTAssertEqual(item.routine?.phase, .command)
        XCTAssertEqual(item.routine?.runs, 3)
        XCTAssertNil(item.stage)
        XCTAssertFalse(item.marked)
        let task = await desk.index().item(1)
        XCTAssertEqual(task?.isRoutine, false)
    }

    /// A folder of `routines/` whose name is no key, or with no
    /// `routine.md`, is no routine; nor is a link.
    func testOnlyAKeysFolderWithItsFileIsARoutine() async throws {
        let desk = try await deskWithRoutine()
        write("routines/Mail_1/routine.md", header)
        write("routines/epic/routine.md", header)
        write("routines/notes/runs.jsonl", "")
        try fm.createSymbolicLink(atPath: tracker.parentPath + "/routines/link", withDestinationPath: tracker.parentPath + "/routines/mail")
        await desk.rescan()
        let index = await desk.index()
        XCTAssertEqual(index.routines.sorted.compactMap(\.routineKey), [mail])
    }

    func testAFolderWithATaskFileStaysATask() async throws {
        let desk = try await deskWithRoutine()
        write("1-task/routine.md", header)
        await desk.rescan()
        let index = await desk.index()
        let item = try XCTUnwrap(index.item(1))
        XCTAssertFalse(item.isRoutine)
        XCTAssertEqual(item.status, .open)
    }

    func testTheRoutineFactsGoOnTheWire() throws {
        let doc = TrackerFormat.parse(header)
        var item = TrackerItem(
            number: 0, folder: "routines/mail", isEpic: false, isRoutine: true,
            routine: TrackerItemRoutine(doc), epic: nil, title: "Почта", status: nil, order: 1,
            created: nil, closed: nil, entries: 0, images: 0, headerBroken: false, duplicate: false,
            session: nil, mode: .interactive)
        item.routineKey = mail
        let data = try JSONEncoder().encode(item)
        XCTAssertEqual(try JSONDecoder().decode(TrackerItem.self, from: data), item)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("\"isRoutine\":true"))
        XCTAssertTrue(text.contains("\"runner\":\"command\""))
        XCTAssertTrue(text.contains("\"key\":\"mail\""), text)
    }

    // MARK: - What a task has and a periodic task has not

    /// Only its feed and files are a task's changes on a routine: the rest
    /// are the owner's, through `routine`.
    func testTheChangesOfATaskRefuseARoutine() async throws {
        let desk = try await deskWithRoutine()
        _ = try await desk.apply(.addEpic(title: "Epic", after: nil))
        let feed = TrackerDesk.routineFeedNumber
        let changes: [TrackerChange] = [
            .setStatus(number: feed, status: .working),
            .setStatus(number: feed, status: .done),
            .setMode(number: feed, mode: .auto),
            .setTags(number: feed, tags: ["mail"]),
            .setType(number: feed, type: .bug),
            .place(number: feed, epic: 2, after: nil),
            .setFoundIn(number: feed, release: nil),
        ]
        for change in changes {
            let refused = await refusal { _ = try await desk.apply(.routineFeed(key: self.mail, change: change)) }
            XCTAssertEqual(refused, .routineOwnerOnly(mail), "\(change)")
        }
        XCTAssertEqual(read("routines/mail/routine.md"), header, "nothing was written")
    }

    func testNoTaskWaitsOnARoutineTask() async throws {
        let desk = try await deskWithRoutine()
        _ = try await desk.apply(.setStatus(number: 1, status: .working))
        let refused = await refusal { _ = try await desk.apply(.setWaits(number: 1, waits: [2])) }
        guard case .badWait(1, _)? = refused else { return XCTFail("\(String(describing: refused))") }
    }

    func testItsHistoryAndMemoryAreNotTheOwnersFiles() async throws {
        let desk = try await deskWithRoutine()
        write("routines/mail/state.json", "{}")
        await desk.rescan()
        for name in ["routine.md", "periodic.md", "runs.jsonl", "state.json", "Periodic.md", "Routine.md"] {
            let refused = await refusal {
                _ = try await desk.apply(.routineFeed(
                    key: self.mail, change: .deleteFile(number: TrackerDesk.routineFeedNumber, name: name)))
            }
            XCTAssertEqual(refused, .badFileName, name)
        }
        XCTAssertNotNil(read("routines/mail/runs.jsonl"))
        XCTAssertEqual(TrackerDesk.freeOwnFileName("runs.jsonl") { _ in false }, "runs-2.jsonl")
    }

    // MARK: - The archive

    /// The header closed as [status], with no run: a run going on keeps
    /// it out of the archive until the run ends.
    private func closed(_ status: String) -> String {
        header.replacingOccurrences(of: "status: open", with: "status: \(status)")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.hasPrefix("run: ") }.joined(separator: "\n")
    }

    func testAClosedRoutineWithARunStaysOutOfTheArchive() async throws {
        let desk = try await deskWithRoutine(header.replacingOccurrences(of: "status: open", with: "status: done"))
        let index = await desk.index()
        XCTAssertNotNil(index.routine(mail))
        XCTAssertNil(index.routineArchive?.row(mail))
    }

    /// A routine closed goes into the routines' own archive, by its key,
    /// and none of it into the tasks' (task 426).
    func testAClosedRoutineGoesIntoItsOwnArchive() async throws {
        let desk = try await deskWithRoutine(closed("dropped"))
        let index = await desk.index()
        XCTAssertNil(index.routine(mail))
        XCTAssertFalse(fm.fileExists(atPath: tracker.parentPath + "/routines/mail"))
        let row = try XCTUnwrap(index.routineArchive?.row(mail))
        XCTAssertEqual(row.status, .dropped)
        XCTAssertEqual(row.title, "Почта")
        XCTAssertEqual(row.folder, "routines/mail")
        XCTAssertEqual(index.archive?.rows.map(\.kind), [], "the tasks' archive has none of it")
        let line = try XCTUnwrap(read("routines/archive.jsonl"))
        XCTAssertTrue(line.contains("\"key\":\"mail\""), line)
        XCTAssertEqual(RoutineArchive.parse(Data(line.utf8))?.row(mail), row)
        XCTAssertNotEqual(archivedText(index, "routine.md"), "<missing>")
        // Its key stays taken: a new routine takes another.
        let taken = await refusal {
            _ = try await desk.apply(.addRoutine(key: "mail", title: "P", body: nil, settings: self.settings))
        }
        XCTAssertEqual(taken, .routineKeyTaken(mail))
    }

    /// Opened again, it counts its next run from now at once: the one it was
    /// closed with, long passed, is neither run nor missed.
    func testAnArchivedRoutineTaskOpensAgainWithItsNextFromNow() async throws {
        let desk = try await deskWithRoutine(closed("done").replacingOccurrences(
            of: "next: 2026-12-13T15:30:00+05:00", with: "next: 2026-11-01T09:00:00+05:00\nnext_reason: позже"))
        let archived = await desk.index().routineArchive?.row(mail)
        XCTAssertNotNil(archived)
        let index = try await desk.apply(.reopenRoutine(key: mail))
        let item = try XCTUnwrap(index.routine(mail))
        XCTAssertTrue(item.isRoutine)
        XCTAssertEqual(item.folder, "routines/mail")
        XCTAssertNil(index.routineArchive?.row(mail), "out of the archive")
        XCTAssertEqual(item.routine?.status, .open)
        let doc = TrackerFormat.parse(try XCTUnwrap(read(item.folder + "/routine.md")))
        XCTAssertNil(doc.routineRun)
        XCTAssertEqual(doc.routineRule, .every(seconds: 1800))
        XCTAssertEqual(doc.routineNext, now.addingTimeInterval(1800))
        XCTAssertNil(doc.routineNextReason)
    }

    /// A task a run added keeps its routine's key in the archive, and
    /// back from it (task 426).
    func testATaskARunAddedKeepsItsRoutineInTheArchive() async throws {
        let desk = try await deskWithRoutine()
        write("1-task/task.md", (read("1-task/task.md") ?? "").replacingOccurrences(
            of: "status: open\n", with: "status: done\nroutine: mail\n"))
        await desk.rescan()
        await desk.ready()
        let archive = await desk.index().archive
        let row = try XCTUnwrap(archive?.row(1))
        XCTAssertEqual(row.kind, .task)
        XCTAssertEqual(row.routine, mail)
        XCTAssertNil(row.formerOrigin)
        XCTAssertTrue(read("archive.jsonl")?.contains("\"routine\":\"mail\"") == true)
        let back = try await desk.apply(.reopen(number: 1))
        XCTAssertEqual(back.item(1)?.routineOrigin, mail)
        XCTAssertTrue(read("1-task/task.md")?.contains("routine: mail\n") == true)
    }

    /// A task of a run from before the move apart comes back from the
    /// archive by its row's key, not the number its old snapshot keeps: the
    /// move rewrote the row alone (task 426, the first review, finding 3).
    func testATaskBackFromTheArchiveTakesItsRowsKeyNotItsOldNumber() async throws {
        let desk = try await deskWithRoutine()
        write("1-task/task.md", (read("1-task/task.md") ?? "").replacingOccurrences(
            of: "status: open\n", with: "status: done\nroutine: 7\n"))
        await desk.rescan()
        await desk.ready()
        // The row as the move leaves it: the key, the snapshot's number kept.
        let written = try XCTUnwrap(read("archive.jsonl"))
        XCTAssertFalse(written.contains("\"routine\""), written)
        write("archive.jsonl", written.replacingOccurrences(
            of: "\"path\":\"tracker/1-task\"", with: "\"path\":\"tracker/1-task\",\"routine\":\"mail\""))
        await desk.rescan()
        await desk.ready()
        let moved = await desk.index().archive?.row(1)
        XCTAssertEqual(moved?.routine, mail)
        let back = try await desk.apply(.reopen(number: 1))
        XCTAssertEqual(back.item(1)?.routineOrigin, mail)
        let text = try XCTUnwrap(read("1-task/task.md"))
        XCTAssertTrue(text.contains("routine: mail\n"), text)
        XCTAssertFalse(text.contains("routine: 7\n"), text)
    }

    func testAnArchiveRowReadsAsBefore() {
        let commit = String(repeating: "a", count: 40)
        func row(_ extra: String) -> TrackerArchiveRow? {
            TrackerArchive.parse(Data(("{\"number\":5,\"kind\":\"task\",\"status\":\"done\",\"title\":\"T\","
                + "\"epic\":null,\"path\":\"5-t\",\"created\":null,\"closed\":null,\"commit\":\"\(commit)\"\(extra)}\n").utf8))?
                .row(5)
        }
        XCTAssertEqual(row("")?.kind, .task)
        XCTAssertNil(row("")?.routine)
        XCTAssertEqual(row(",\"routine\":\"whats-new\"")?.routine, .of("whats-new"), "by key since task 426")
        XCTAssertNil(row(",\"routine\":\"whats-new\"")?.formerOrigin)
        // Each under its name of task 393, and as a build before wrote it.
        for (task, once, origin) in [("routine_task", "routine_once", "routine"),
                                     ("periodic_task", "periodic_once", "periodic")] {
            XCTAssertEqual(row(",\"\(task)\":true")?.kind, .routine, task)
            XCTAssertEqual(row(",\"\(task)\":true,\"\(once)\":true")?.once, true, once)
            XCTAssertEqual(row(",\"\(task)\":true")?.once, false, once)
            XCTAssertEqual(row(",\"\(task)\":\"yes\"")?.kind, .task, task)
            XCTAssertEqual(row(",\"\(origin)\":3")?.formerOrigin, 3, origin)
            XCTAssertNil(row(",\"\(origin)\":3")?.routine, origin)
            XCTAssertNil(row(",\"\(origin)\":\"X_1\"")?.routine, "a key of another shape reads as none")
            XCTAssertNil(row(",\"\(origin)\":\"X_1\"")?.formerOrigin)
        }
        // The kind is never written `periodic`: such a line is no row.
        XCTAssertNil(TrackerArchive.parse(Data(("{\"number\":5,\"kind\":\"periodic\",\"status\":\"done\","
            + "\"title\":\"T\",\"epic\":null,\"path\":\"5-t\",\"created\":null,\"closed\":null,"
            + "\"commit\":\"\(commit)\"}\n").utf8)))
    }

    // MARK: - The sessions

    func testARoutineHasNoStagesForASession() async throws {
        let desk = try await deskWithRoutine()
        let index = await desk.index()
        let item = try XCTUnwrap(index.routine(mail))
        XCTAssertTrue(LiveHelperDaemon.stageFields(of: item, by: TrackerDesk.standardWorkflow).isEmpty)
    }

    // MARK: - The changes of a periodic task

    private let settings = RoutineSettings(rule: "every 30m", runner: .command, command: "tool/mail.sh", limit: 600)

    private func deskWithAdded() async throws -> TrackerDesk {
        let desk = makeDesk()
        _ = try await desk.apply(.create)
        _ = try await desk.apply(.addRoutine(key: "mail", title: "Почта", body: "Проверить почту.", settings: settings))
        return desk
    }

    private func change(_ desk: TrackerDesk, _ change: RoutineChange) async throws -> TrackerIndex {
        try await desk.apply(.routine(key: mail, change: change))
    }

    private func run(_ id: String, phase: RoutinePhase = .command) -> RoutineRunState {
        RoutineRunState(id: id, by: .schedule, due: now, started: now, phase: phase, phaseStarted: now)
    }

    /// The interval is for a new rule (`routines.min_interval`, task 562): one
    /// already there runs on, and is saved unchanged.
    func testAShorterRuleThanTheIntervalRunsOnAndIsNotAdded() async throws {
        let often = RoutineSettings(rule: "every 5m", runner: .command, command: "tool/mail.sh", limit: 600)
        let first = makeDesk()
        _ = try await first.apply(.create)
        _ = try await first.apply(.addRoutine(key: "mail", title: "Почта", body: "Проверить.", settings: often))

        let desk = makeDesk(["routines.min_interval": 60])
        await desk.rescan()
        await desk.ready()
        let item = await desk.index().routine(mail)
        XCTAssertNotNil(item)
        XCTAssertEqual(TrackerFormat.parse(read("routines/mail/routine.md") ?? "").routineRule, .every(seconds: 300))
        let refused = await refusal {
            _ = try await desk.apply(.addRoutine(key: "chat", title: "Чат", body: "Проверить.", settings: often))
        }
        XCTAssertEqual(refused, .routineTooOften(least: 3_600))
        XCTAssertEqual(refused?.routeFailureCode, "routine_rule_too_often")
        XCTAssertTrue(refused?.routeFailureMessage.contains("at least 60 minutes") ?? false)
        XCTAssertNil(read("routines/chat/routine.md"))

        // Each minute is as often as the owner may let it be.
        let quick = makeDesk(["routines.min_interval": 1])
        await quick.rescan()
        var every = often
        every.rule = "every 1m"
        let minute = every
        _ = try await quick.apply(.addRoutine(key: "chat", title: "Чат", body: "Проверить.", settings: minute))
    }

    func testTheOwnerAddsARoutine() async throws {
        let desk = makeDesk()
        _ = try await desk.apply(.create)
        let last = read(".last-number")
        _ = try await desk.apply(.addRoutine(key: "mail", title: "Почта", body: "Проверить почту.", settings: settings))
        XCTAssertEqual(read(".last-number"), last, "no number given out")
        let index = await desk.index()
        XCTAssertTrue(index.items.isEmpty)
        let item = try XCTUnwrap(index.routine(mail))
        XCTAssertTrue(item.isRoutine)
        XCTAssertEqual(item.folder, "routines/mail")
        let text = try XCTUnwrap(read("routines/mail/routine.md"))
        let doc = TrackerFormat.parse(text)
        XCTAssertEqual(doc.routineStatus, .open)
        XCTAssertEqual(doc.routineRule, .every(seconds: 1800))
        XCTAssertEqual(doc.routineRunner, .command)
        XCTAssertEqual(doc.routineCommand, "tool/mail.sh")
        XCTAssertEqual(doc.routineLimit, 600)
        XCTAssertEqual(doc.routineRuns, 0)
        XCTAssertEqual(doc.routineNext, now.addingTimeInterval(1800), "by the rule from now")
        XCTAssertNil(doc.value("workflow"), "no stage mark")
        XCTAssertNil(doc.value("agent"))
        XCTAssertEqual(read("routines/mail/runs.jsonl"), "")
        XCTAssertNil(read("routines/mail/task.md"))
    }

    /// A key not of the grammar, a word kept for other things and one a
    /// routine has, live or closed, are refused (task 426).
    func testARoutinesKeyIsRefusedBadReservedOrTaken() async throws {
        let desk = try await deskWithAdded()
        func added(_ key: String) async -> TrackerRefusal? {
            await refusal { _ = try await desk.apply(.addRoutine(key: key, title: "P", body: nil, settings: self.settings)) }
        }
        for bad in ["", "m", "Mail", "1mail", "mail-", "mail--box", "почта", String(repeating: "a", count: 41)] {
            let refused = await added(bad)
            XCTAssertEqual(refused, .routineBadKey(bad), bad)
        }
        for word in ["epic", "claude", "routine"] {
            let refused = await added(word)
            XCTAssertEqual(refused, .routineKeyReserved(word), word)
        }
        let live = await added("mail")
        XCTAssertEqual(live, .routineKeyTaken(mail))
        _ = try await change(desk, .close(.done))
        let closed = await added("mail")
        XCTAssertEqual(closed, .routineKeyTaken(mail), "a closed one's key too")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: tracker.parentPath + "/routines").sorted(), ["archive.jsonl"])
    }

    /// The key of a routine forgotten is given again only once no task names
    /// it, open or closed: a task of its runs would read as the new one's
    /// (Т2; the first review of task 426, finding 11).
    func testAForgottenRoutinesKeyIsTakenWhileATaskNamesIt() async throws {
        let desk = try await deskWithAdded()
        _ = try await desk.apply(.addTask(epic: nil, title: "Found", body: nil, after: nil))
        let items = await desk.index().items
        let task = try XCTUnwrap(items.first { $0.title == "Found" })
        let file = place(task.folder + "/task.md", in: tracker)
        let text = try String(contentsOfFile: file, encoding: .utf8)
        try text.replacingOccurrences(of: "status: open\n", with: "status: open\nroutine: mail\n")
            .write(toFile: file, atomically: true, encoding: .utf8)
        await desk.rescan()
        await desk.ready()
        _ = try await change(desk, .close(.done))
        _ = try await desk.apply(.forgetRoutine(key: mail))
        func added() async -> TrackerRefusal? {
            await refusal { _ = try await desk.apply(.addRoutine(key: "mail", title: "P", body: nil, settings: self.settings)) }
        }
        let open = await added()
        XCTAssertEqual(open, .routineKeyTaken(mail), "an open task names it")
        // Closed by its file, as a rescan archives it.
        let open2 = try String(contentsOfFile: file, encoding: .utf8)
        try open2.replacingOccurrences(of: "status: open\n", with: "status: done\n")
            .write(toFile: file, atomically: true, encoding: .utf8)
        await desk.rescan()
        await desk.ready()
        let archived = await desk.index().archive?.row(task.number)
        XCTAssertEqual(archived?.routine, mail)
        let closed = await added()
        XCTAssertEqual(closed, .routineKeyTaken(mail), "a closed task too")
    }

    func testSettingsARoutineTaskDoesNotTakeAreRefused() async throws {
        let desk = makeDesk()
        _ = try await desk.apply(.create)
        let cases: [(RoutineSettings, String)] = [
            (RoutineSettings(rule: "every 1m", runner: .command, command: "x"), "routine_rule_too_often"),
            (RoutineSettings(rule: "every 1h", runner: .command), "routine_no_command"),
            (RoutineSettings(rule: "every 1h", runner: .agent, agent: "gemini"), "routine_no_agent"),
            (RoutineSettings(rule: "at 03:00 daily", zone: "", runner: .agent, agent: "claude"), "routine_rule_no_zone"),
            (RoutineSettings(rule: "at 03:00 daily", zone: "Mars/Olympus", runner: .agent, agent: "claude"),
             "routine_rule_unknown_zone"),
            (RoutineSettings(rule: "at 03:00 monthly 32", runner: .agent, agent: "claude"), "routine_rule_bad_month_day"),
            (RoutineSettings(rule: "at 03:00 monthly 1,15", runner: .agent, agent: "claude"), "routine_rule_bad_month_day"),
            (RoutineSettings(rule: "every 1h", runner: .command, command: "a\nb"), "routine_bad_value"),
            (RoutineSettings(rule: "every 1h", runner: .command, command: "x", limit: 30), "routine_limit_out_of_range"),
        ]
        for (one, code) in cases {
            let refused = await refusal { _ = try await desk.apply(.addRoutine(key: "p-\(code.count)", title: "P", body: nil, settings: one)) }
            XCTAssertEqual(refused?.routeFailureCode, code)
        }
        let left = await desk.index().items
        XCTAssertTrue(left.isEmpty)
    }

    /// A time of day with no zone said is the Mac's zone: the window has no
    /// name for it.
    func testATimeOfDayWithNoZoneIsTheMacs() {
        let settings = RoutineSettings(rule: "at 03:00 daily", runner: .agent, agent: "claude")
        XCTAssertEqual(settings.zone, TimeZone.current.identifier)
        XCTAssertNil(settings.refusal)
        XCTAssertNil(RoutineSettings(rule: "every 1h", runner: .command, command: "x").zone)
    }

    /// Once a month (task 335) and back: each new rule counts the next run
    /// from now, the zone stays while the rule has a time of day.
    func testARuleBecomesOnceAMonthAndBack() async throws {
        let desk = try await deskWithAdded()
        _ = try await change(desk, .arm(now))
        func save(_ rule: String, zone: String? = nil) async throws -> TrackerDocument {
            _ = try await change(desk, .settings(
                RoutineSettings(rule: rule, zone: zone, runner: .command, command: "tool/mail.sh", limit: 600)))
            return TrackerFormat.parse(read("routines/mail/routine.md") ?? "")
        }
        var doc = try await save("at 09:00 monthly 05", zone: "Asia/Almaty")
        XCTAssertEqual(doc.value("rule"), "at 09:00 monthly 5")
        XCTAssertEqual(doc.value("zone"), "Asia/Almaty")
        let fifth = ISO8601DateFormatter().date(from: "2027-01-05T04:00:00Z")!
        XCTAssertEqual(doc.routineNext, fifth, "a new rule counts from now")
        _ = try await change(desk, .nextOnce(now.addingTimeInterval(7200), reason: nil))
        doc = try await save("at 09:00 monthly 5", zone: "Asia/Almaty")
        XCTAssertEqual(doc.routineNext, now.addingTimeInterval(7200), "the same rule keeps its next run")
        doc = try await save("at 09:00 monthly 6", zone: "Asia/Almaty")
        XCTAssertEqual(doc.routineNext, fifth.addingTimeInterval(86_400))
        doc = try await save("at 09:00 mon", zone: "Asia/Almaty")
        XCTAssertEqual(doc.value("zone"), "Asia/Almaty")
        XCTAssertEqual(doc.routineNext, ISO8601DateFormatter().date(from: "2026-12-14T04:00:00Z")!)
        doc = try await save("every 30m")
        XCTAssertEqual(doc.routineNext, now.addingTimeInterval(1800))
        XCTAssertNil(doc.nonEmpty("zone"))
        doc = try await save("at 09:00 monthly 31")
        XCTAssertEqual(doc.value("zone"), TimeZone.current.identifier, "none said is the Mac's")
    }

    func testARunBeginsEndsAndSetsTheNext() async throws {
        let desk = try await deskWithAdded()
        _ = try await change(desk, .arm(now))
        XCTAssertNotNil(TrackerFormat.parse(read("routines/mail/routine.md") ?? "").routineNext)
        let missed = RoutineRunLine(
            id: "mail-1", started: "a", ended: "b", by: .schedule, outcome: .missed, report: "", why: "asleep")
        let process = ProcessIdentity(pid: 4242, startTime: 7, uid: 501)
        _ = try await change(desk, .begin(RoutineBegin(run: run("mail-2"), runs: 2, missed: missed), process: process))
        var doc = TrackerFormat.parse(read("routines/mail/routine.md") ?? "")
        XCTAssertEqual(doc.routineRun?.id, "mail-2")
        XCTAssertEqual(doc.routineRuns, 2)
        XCTAssertEqual(doc.routineRunProcess, process)
        XCTAssertEqual(RoutineFormat.runs(in: read("routines/mail/runs.jsonl") ?? ""), [missed])
        // Another run beside it is refused; the same run in another phase is not.
        let twice = await refusal {
            _ = try await self.change(desk, .begin(RoutineBegin(run: self.run("mail-3"), runs: 3, missed: nil), process: nil))
        }
        XCTAssertEqual(twice, .routineRunning(mail))

        let next = now.addingTimeInterval(1800)
        let line = RoutineRunLine(
            id: "mail-2", started: "s", ended: "e", by: .schedule, outcome: .found, report: "2 письма")
        let finish = RoutineFinish(
            line: line, status: .open, next: next, nextReason: nil, lapsedShift: false, noted: true)
        let wrong = await refusal {
            _ = try await self.change(desk, .finish(run: "mail-9", finish, state: nil, note: nil))
        }
        XCTAssertEqual(wrong, .routineNotRunning(mail))
        let note = RoutineRunNote(end: .init(id: "mail-2", outcome: .found, report: "2 письма"))
        _ = try await change(desk, .finish(run: "mail-2", finish, state: Data(#"{"seen":3}"#.utf8), note: note))
        let text = try XCTUnwrap(read("routines/mail/routine.md"))
        doc = TrackerFormat.parse(text)
        XCTAssertNil(doc.routineRun)
        XCTAssertNil(doc.routineRunProcess)
        XCTAssertEqual(doc.routineNext, next)
        XCTAssertEqual(doc.entries.last?.text, "run mail-2 found: 2 письма\n")
        XCTAssertEqual(RoutineFormat.runs(in: read("routines/mail/runs.jsonl") ?? "").map(\.id), ["mail-1", "mail-2"])
        XCTAssertEqual(read("routines/mail/state.json"), #"{"seen":3}"#)
    }

    func testASessionTakesARunHandedOverByItsCommand() async throws {
        let desk = try await deskWithAdded()
        _ = try await change(desk, .begin(RoutineBegin(run: run("mail-1"), runs: 1, missed: nil), process: nil))
        let report = RoutineCommandReport(report: "2 новых issue")
        _ = try await change(desk, .handOver(RoutineBegin(run: run("mail-1", phase: .launching), runs: 1, missed: nil), report))
        var doc = TrackerFormat.parse(read("routines/mail/routine.md") ?? "")
        XCTAssertEqual(doc.routineRun?.phase, .launching)
        XCTAssertEqual(doc.routineRunReport, report)
        XCTAssertNil(read("routines/mail/state.json"), "a hand-over with no memory writes none")
        let early = await refusal {
            _ = try await self.change(desk, .took(run: "mail-2", holder: "claude a", process: nil))
        }
        XCTAssertEqual(early, .routineNotRunning(mail))
        _ = try await change(desk, .took(run: "mail-1", holder: "claude a", process: nil))
        doc = TrackerFormat.parse(read("routines/mail/routine.md") ?? "")
        XCTAssertEqual(doc.routineRun?.phase, .agent)
        XCTAssertEqual(doc.session, "claude a")
    }

    func testPauseResumeAndANextOnce() async throws {
        let desk = try await deskWithAdded()
        _ = try await change(desk, .arm(now))
        _ = try await change(desk, .pause)
        var doc = TrackerFormat.parse(read("routines/mail/routine.md") ?? "")
        XCTAssertEqual(doc.routineStatus, .paused)
        XCTAssertNil(doc.routineNext)
        let paused = await refusal { _ = try await self.change(desk, .nextOnce(self.now.addingTimeInterval(3600), reason: nil)) }
        XCTAssertEqual(paused, .routineNotOpen(mail))
        _ = try await change(desk, .resume(next: now.addingTimeInterval(1800)))
        let soon = await refusal { _ = try await self.change(desk, .nextOnce(self.now.addingTimeInterval(10), reason: nil)) }
        XCTAssertEqual(soon, .badRoutine("routine_shift_out_of_range"))
        _ = try await change(desk, .nextOnce(now.addingTimeInterval(7200), reason: "после релиза"))
        doc = TrackerFormat.parse(read("routines/mail/routine.md") ?? "")
        XCTAssertEqual(doc.routineStatus, .open)
        XCTAssertEqual(doc.routineNext, now.addingTimeInterval(7200))
        XCTAssertEqual(doc.routineNextReason, "после релиза")
        XCTAssertEqual(doc.entries.last?.author, "owner")
        let stamp = try XCTUnwrap(doc.nonEmpty("next"))
        XCTAssertEqual(doc.entries.last?.text, "Next run \(stamp): после релиза\n")
        // Blank words are no reason.
        for reason in [nil, " "] {
            _ = try await change(desk, .nextOnce(now.addingTimeInterval(7200), reason: reason))
            XCTAssertEqual(
                TrackerFormat.parse(read("routines/mail/routine.md") ?? "").entries.last?.text, "Next run \(stamp).\n")
        }
    }

    /// A next run set once stays: settings saved with the same rule keep
    /// it, a run going on refuses it, as its end would set its own (review
    /// round 1).
    func testANextOnceIsNotLostToSettingsOrARun() async throws {
        let desk = try await deskWithAdded()
        _ = try await change(desk, .arm(now))
        let once = now.addingTimeInterval(7200)
        _ = try await change(desk, .nextOnce(once, reason: nil))
        let same = RoutineSettings(rule: "every 30m", runner: .command, command: "tool/mail.sh", limit: 1200)
        _ = try await change(desk, .settings(same))
        var doc = TrackerFormat.parse(read("routines/mail/routine.md") ?? "")
        XCTAssertEqual(doc.routineNext, once, "the same rule keeps the next run set once")
        XCTAssertEqual(doc.routineLimit, 1200)
        _ = try await change(desk, .settings(RoutineSettings(rule: "every 1h", runner: .command, command: "tool/mail.sh")))
        doc = TrackerFormat.parse(read("routines/mail/routine.md") ?? "")
        XCTAssertEqual(doc.routineNext, now.addingTimeInterval(3600), "a new rule counts from now")

        // One with a reason outlives a new rule too.
        _ = try await change(desk, .nextOnce(once, reason: "после релиза"))
        _ = try await change(desk, .settings(same))
        doc = TrackerFormat.parse(read("routines/mail/routine.md") ?? "")
        XCTAssertEqual(doc.routineNext, once)
        XCTAssertEqual(doc.routineNextReason, "после релиза")

        _ = try await change(desk, .begin(RoutineBegin(run: run("mail-1"), runs: 1, missed: nil), process: nil))
        let going = await refusal { _ = try await self.change(desk, .nextOnce(once, reason: nil)) }
        XCTAssertEqual(going, .routineRunning(mail))
        // The end of the run sets its next, a new rule or not.
        let before = TrackerFormat.parse(read("routines/mail/routine.md") ?? "").routineNext
        _ = try await change(desk, .settings(settings))
        XCTAssertEqual(TrackerFormat.parse(read("routines/mail/routine.md") ?? "").routineNext, before)
    }

    /// A paused task's new rule sets no time: Resume does.
    func testANewRuleOfAPausedTaskSetsNoNext() async throws {
        let desk = try await deskWithAdded()
        _ = try await change(desk, .pause)
        _ = try await change(desk, .settings(
            RoutineSettings(rule: "every 1h", runner: .command, command: "tool/mail.sh")))
        XCTAssertNil(TrackerFormat.parse(read("routines/mail/routine.md") ?? "").routineNext)
        _ = try await change(desk, .resume(next: nil))
        XCTAssertEqual(
            TrackerFormat.parse(read("routines/mail/routine.md") ?? "").routineNext, now.addingTimeInterval(3600))
    }

    /// A rule once a month has its next run up to 31 days on: the owner moves
    /// it past thirty days (task 335, review round 1).
    func testARunOnceAMonthIsMovedPastItsNext() async throws {
        let desk = try await deskWithAdded()
        // Since 13 December 10:00 UTC: 17 January 09:00 in Yekaterinburg.
        let moved = ISO8601DateFormatter().date(from: "2027-01-17T04:00:00Z")!
        _ = try await change(desk, .settings(RoutineSettings(
            rule: "at 09:00 monthly 15", zone: zone.identifier, runner: .command, command: "tool/mail.sh")))
        _ = try await change(desk, .nextOnce(moved, reason: nil))
        XCTAssertEqual(TrackerFormat.parse(read("routines/mail/routine.md") ?? "").routineNext, moved)
    }

    func testClosingWaitsForTheRunThenGoesIntoTheArchive() async throws {
        let desk = try await deskWithAdded()
        _ = try await change(desk, .begin(RoutineBegin(run: run("mail-1"), runs: 1, missed: nil), process: nil))
        var index = try await change(desk, .close(.done))
        XCTAssertNotNil(index.routine(mail), "the run goes on until it is stopped")
        let line = RoutineRunLine(
            id: "mail-1", started: "s", ended: "e", by: .schedule, outcome: .failed, report: "",
            why: "closed by owner")
        let finish = RoutineFinish(line: line, status: .open, next: nil, nextReason: nil, lapsedShift: false, noted: true)
        index = try await change(desk, .finish(run: "mail-1", finish, state: nil, note: nil))
        XCTAssertNil(index.routine(mail))
        let row = try XCTUnwrap(index.routineArchive?.row(mail))
        XCTAssertEqual(row.status, .done)
        XCTAssertTrue(archivedText(index, "runs.jsonl").contains("closed by owner"))
    }

    // MARK: - Runs for while the owner is away (task 152)

    private func interruptedFinish(then: RoutineBegin?) -> RoutineFinish {
        let line = RoutineRunLine(
            id: "mail-1", started: "s", ended: "e", by: .schedule, outcome: .nothing, report: "",
            why: "owner back", interrupted: 1)
        return RoutineFinish(
            line: line, status: .open, next: nil, nextReason: nil, lapsedShift: false, noted: false, then: then)
    }

    func testAWaitingRunTakesTheNextOffAndAnInterruptionOpensTheNextInTheSameCommit() async throws {
        let desk = try await deskWithAdded()
        _ = try await change(desk, .arm(now))
        _ = try await change(desk, .begin(RoutineBegin(run: run("mail-1", phase: .away), runs: 1, missed: nil), process: nil))
        var doc = TrackerFormat.parse(read("routines/mail/routine.md") ?? "")
        XCTAssertEqual(doc.routineRun?.phase, .away)
        XCTAssertNil(doc.routineNext, "the due moment lives in the run")
        _ = try await change(desk, .begin(RoutineBegin(run: run("mail-1"), runs: 1, missed: nil), process: nil))
        let then = RoutineBegin(run: run("mail-2", phase: .away), runs: 2, missed: nil)
        _ = try await change(desk, .finish(run: "mail-1", interruptedFinish(then: then), state: nil, note: nil))
        doc = TrackerFormat.parse(read("routines/mail/routine.md") ?? "")
        XCTAssertEqual(doc.routineRun, then.run)
        XCTAssertEqual(doc.routineRuns, 2)
        XCTAssertNil(doc.routineNext)
        XCTAssertEqual(RoutineFormat.runs(in: read("routines/mail/runs.jsonl") ?? "").last?.interrupted, 1)
    }

    func testAPauseDuringTheStopWinsOverTheNextWait() async throws {
        let desk = try await deskWithAdded()
        _ = try await change(desk, .begin(RoutineBegin(run: run("mail-1"), runs: 1, missed: nil), process: nil))
        _ = try await change(desk, .pause)
        let then = RoutineBegin(run: run("mail-2", phase: .away), runs: 2, missed: nil)
        _ = try await change(desk, .finish(run: "mail-1", interruptedFinish(then: then), state: nil, note: nil))
        let doc = TrackerFormat.parse(read("routines/mail/routine.md") ?? "")
        XCTAssertNil(doc.routineRun)
        XCTAssertEqual(doc.routineStatus, .paused)
        XCTAssertEqual(doc.routineRuns, 1)
    }

    func testAPauseOrACloseWhileWaitingWritesNoLine() async throws {
        var desk = try await deskWithAdded()
        _ = try await change(desk, .begin(RoutineBegin(run: run("mail-1", phase: .away), runs: 1, missed: nil), process: nil))
        _ = try await change(desk, .pause)
        var doc = TrackerFormat.parse(read("routines/mail/routine.md") ?? "")
        XCTAssertNil(doc.routineRun, "nothing ran")
        XCTAssertEqual(doc.routineStatus, .paused)
        XCTAssertEqual(read("routines/mail/runs.jsonl"), "")

        try? fm.removeItem(atPath: project)
        try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
        desk = try await deskWithAdded()
        _ = try await change(desk, .begin(RoutineBegin(run: run("mail-1", phase: .away), runs: 1, missed: nil), process: nil))
        let index = try await change(desk, .close(.done))
        XCTAssertNil(index.routine(mail), "into the archive at once")
        XCTAssertFalse(archivedText(index, "runs.jsonl").contains("closed by owner"))
        XCTAssertNotEqual(archivedText(index, "routine.md"), "<missing>")
        doc = TrackerFormat.parse(archivedText(index, "routine.md"))
        XCTAssertNil(doc.routineRun)
    }

    func testClosingWithNoRunArchivesAtOnce() async throws {
        let desk = try await deskWithAdded()
        let index = try await change(desk, .close(.dropped))
        XCTAssertNil(index.routine(mail))
        XCTAssertEqual(index.routineArchive?.row(mail)?.status, .dropped)
    }

    func testTheWindowsBannersAreMarkedOnTheirLines() async throws {
        let desk = try await deskWithAdded()
        for id in ["mail-1", "mail-2"] {
            _ = try await change(desk, .begin(RoutineBegin(run: run(id), runs: 1, missed: nil), process: nil))
            let line = RoutineRunLine(id: id, started: "s", ended: "e", by: .schedule, outcome: .found, report: id)
            _ = try await change(desk, .finish(
                run: id, RoutineFinish(line: line, status: .open, next: nil, nextReason: nil, lapsedShift: false, noted: true),
                state: nil, note: nil))
        }
        _ = try await change(desk, .announced(["mail-2"]))
        let lines = RoutineFormat.runs(in: read("routines/mail/runs.jsonl") ?? "")
        XCTAssertEqual(lines.map(\.announced), [false, true])
        let again = try await change(desk, .announced(["mail-2"]))
        XCTAssertNotNil(again.routine(mail))
    }

    func testOneBannerMarksEveryLineUpToItsLatest() async throws {
        let desk = try await deskWithAdded()
        for (id, outcome) in [("mail-1", RoutineOutcome.found), ("mail-2", .failed), ("mail-3", .failed)] {
            _ = try await change(desk, .begin(RoutineBegin(run: run(id), runs: 1, missed: nil), process: nil))
            let line = RoutineRunLine(id: id, started: "s", ended: "e", by: .schedule, outcome: outcome, report: id)
            _ = try await change(desk, .finish(
                run: id, RoutineFinish(line: line, status: .open, next: nil, nextReason: nil, lapsedShift: false, noted: true),
                state: nil, note: nil))
        }
        _ = try await change(desk, .announced(["mail-1"], through: "mail-2"))
        let lines = RoutineFormat.runs(in: read("routines/mail/runs.jsonl") ?? "")
        XCTAssertEqual(lines.map(\.announced), [true, true, false], "mail-3 came after the banner")
    }

    func testARoutineChangeOfAKeyNoRoutineHasIsRefused() async throws {
        let desk = try await deskWithRoutine()
        let refused = await refusal { _ = try await desk.apply(.routine(key: .of("bank"), change: .pause)) }
        XCTAssertEqual(refused, .notRoutine(.of("bank")))
    }

    /// File [file] of `@mail` in the archive's snapshot.
    private func archivedText(_ index: TrackerIndex, _ file: String) -> String {
        guard let row = index.routineArchive?.row(mail),
            let data = TrackerHistory.show(tracker, revision: row.commit, path: row.folder + "/" + file)
        else { return "<missing>" }
        return String(decoding: data, as: UTF8.self)
    }
}
