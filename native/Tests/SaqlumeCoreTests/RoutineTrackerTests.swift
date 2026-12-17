import Foundation
import XCTest
@testable import SaqlumeCore

/// A periodic task as an item of the tracker (task 84, step 4 of the plan):
/// the scan reads it, the changes of a task refuse it, the archive keeps it.
final class RoutineTrackerTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.tracker" }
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
        run: 2-3 schedule 2026-12-13T15:00:00+05:00 2026-12-13T15:00:20+05:00 command 2026-12-13T15:00:20+05:00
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

    private func makeDesk() -> TrackerDesk {
        let now = self.now
        return TrackerDesk(project: project, clock: { now }, zone: zone)
    }

    private func read(_ relative: String) -> String? {
        try? String(contentsOfFile: tracker + "/" + relative, encoding: .utf8)
    }

    private func write(_ relative: String, _ text: String) {
        let path = tracker + "/" + relative
        try? fm.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? text.write(toFile: path, atomically: false, encoding: .utf8)
    }

    /// A tracker with task 1 and periodic task 2.
    /// [file] its file: `periodic.md` as a build before task 393 wrote it.
    /// [beside]: other files of its folder.
    private func deskWithRoutine(
        _ text: String? = nil, file: String = "routine.md", beside: [String: String] = [:],
        hooks: TrackerDesk.Hooks? = nil
    ) async throws -> TrackerDesk {
        let desk = makeDesk()
        if let hooks { await desk.setHooks(hooks) }
        _ = try await desk.apply(.create)
        _ = try await desk.apply(.addTask(epic: nil, title: "Task", body: nil, after: nil))
        write("2-mail/" + file, text ?? header)
        for (name, text) in beside { write("2-mail/" + name, text) }
        write("2-mail/runs.jsonl", "")
        // As the desk gives a number out.
        write(".last-number", "2\n")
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

    // MARK: - The scan

    func testTheScanReadsARoutineTask() async throws {
        let desk = try await deskWithRoutine()
        let index = await desk.index()
        let item = try XCTUnwrap(index.item(2))
        XCTAssertTrue(item.isRoutine)
        XCTAssertEqual(item.kind, .routine)
        XCTAssertEqual(item.file, "routine.md")
        XCTAssertNil(item.status, "a periodic task has no status of a task")
        XCTAssertEqual(item.title, "Почта")
        XCTAssertEqual(item.routine?.status, .open)
        XCTAssertEqual(item.routine?.rule, "every 30m")
        XCTAssertEqual(item.routine?.runner, .command)
        XCTAssertEqual(item.routine?.command, "tool/mail.sh")
        XCTAssertEqual(item.routine?.run, "2-3")
        XCTAssertEqual(item.routine?.phase, .command)
        XCTAssertEqual(item.routine?.runs, 3)
        XCTAssertNil(item.stage)
        XCTAssertFalse(item.marked)
        let task = await desk.index().item(1)
        XCTAssertEqual(task?.isRoutine, false)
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
            number: 2, folder: "2-mail", isEpic: false, isRoutine: true,
            routine: TrackerItemRoutine(doc), epic: nil, title: "Почта", status: nil, order: 1,
            created: nil, closed: nil, entries: 0, images: 0, headerBroken: false, duplicate: false,
            session: nil, mode: .interactive)
        item.routineOrigin = nil
        let data = try JSONEncoder().encode(item)
        XCTAssertEqual(try JSONDecoder().decode(TrackerItem.self, from: data), item)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("\"isRoutine\":true"))
        XCTAssertTrue(text.contains("\"runner\":\"command\""))
    }

    // MARK: - What a task has and a periodic task has not

    func testTheChangesOfATaskRefuseARoutineTask() async throws {
        let desk = try await deskWithRoutine()
        _ = try await desk.apply(.addEpic(title: "Epic", after: nil))
        let changes: [TrackerChange] = [
            .setStatus(number: 2, status: .working),
            .setStatus(number: 2, status: .done),
            .setMode(number: 2, mode: .auto),
            .setTags(number: 2, tags: ["mail"]),
            .setType(number: 2, type: .bug),
            .place(number: 2, epic: 3, after: nil),
            .setFoundIn(number: 2, release: nil),
        ]
        for change in changes {
            let refused = await refusal { _ = try await desk.apply(change) }
            XCTAssertEqual(refused, .isRoutine(2), "\(change)")
        }
        XCTAssertEqual(read("2-mail/routine.md"), header, "nothing was written")
        XCTAssertTrue(fm.fileExists(atPath: tracker + "/2-mail"), "it stayed out of the epic")
    }

    func testARoutineTaskMovesAmongTheItemsOutsideEpics() async throws {
        let desk = try await deskWithRoutine()
        let index = try await desk.apply(.place(number: 2, epic: nil, after: nil))
        XCTAssertEqual(index.items.first?.number, 2)
        XCTAssertTrue(read("2-mail/routine.md")?.contains("order: ") == true)
        XCTAssertNil(read("2-mail/task.md"))
    }

    func testNoTaskWaitsOnARoutineTask() async throws {
        let desk = try await deskWithRoutine()
        _ = try await desk.apply(.setStatus(number: 1, status: .working))
        let refused = await refusal { _ = try await desk.apply(.setWaits(number: 1, waits: [2])) }
        guard case .badWait(1, _)? = refused else { return XCTFail("\(String(describing: refused))") }
    }

    func testItsHistoryAndMemoryAreNotTheOwnersFiles() async throws {
        let desk = try await deskWithRoutine()
        write("2-mail/state.json", "{}")
        await desk.rescan()
        for name in ["routine.md", "periodic.md", "runs.jsonl", "state.json", "Periodic.md", "Routine.md"] {
            let refused = await refusal { _ = try await desk.apply(.deleteFile(number: 2, name: name)) }
            XCTAssertEqual(refused, .badFileName, name)
        }
        XCTAssertNotNil(read("2-mail/runs.jsonl"))
        XCTAssertEqual(TrackerDesk.freeOwnFileName("runs.jsonl") { _ in false }, "runs-2.jsonl")
    }

    // MARK: - Its file before task 393

    private func subjects() -> [String] {
        let run = TrackerHistory.run(["log", "--format=%s"], root: tracker)
        return String(decoding: run.output, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    private func headFiles(_ folder: String) -> [String] {
        let run = TrackerHistory.run(["ls-tree", "--name-only", "HEAD", folder + "/"], root: tracker)
        return String(decoding: run.output, as: UTF8.self).split(separator: "\n")
            .map { String($0.split(separator: "/").last ?? "") }.sorted()
    }

    /// A routine's file as a build before task 393 wrote it is the
    /// routine's, and the desk renames it in a commit of its own.
    func testARoutinesFileOfTheNameBeforeIsRenamedInACommit() async throws {
        let desk = try await deskWithRoutine(file: "periodic.md")
        let index = await desk.index()
        let item = try XCTUnwrap(index.item(2))
        XCTAssertTrue(item.isRoutine)
        XCTAssertEqual(item.file, "routine.md")
        XCTAssertFalse(item.formerFile)
        XCTAssertEqual(item.routine?.rule, "every 30m")
        XCTAssertEqual(item.routine?.run, "2-3", "a run going is renamed with it")
        XCTAssertEqual(read("2-mail/routine.md"), header)
        XCTAssertNil(read("2-mail/periodic.md"))
        XCTAssertEqual(headFiles("2-mail"), ["routine.md", "runs.jsonl"])
        XCTAssertTrue(subjects().contains(TrackerDesk.routineFilesRenamed), "\(subjects())")
        // Done once: a change after it is no rename.
        let before = subjects().count
        _ = try await desk.apply(.routine(number: 2, change: .pause))
        XCTAssertEqual(subjects().count, before + 1)
        XCTAssertEqual(subjects().filter { $0 == TrackerDesk.routineFilesRenamed }.count, 1)
    }

    /// A tracker the desk cannot write reads the old name as before.
    func testTheScanReadsARoutinesFileOfTheNameBefore() throws {
        write("2-mail/periodic.md", header)
        let index = TrackerScan.scan(project: project)
        let item = try XCTUnwrap(index.item(2))
        XCTAssertTrue(item.isRoutine)
        XCTAssertTrue(item.formerFile)
        XCTAssertEqual(item.file, "periodic.md")
        XCTAssertEqual(item.title, "Почта")
        XCTAssertEqual(item.routine?.rule, "every 30m")
    }

    /// Both names: one routine's twice is a rename cut short, and the old
    /// name goes; else `routine.md` is a file a session put there, and it
    /// moves aside to the first free `routine-N.md`.
    func testBothNamesAreARenameCutShortOrAFileBeside() async throws {
        let made = header.replacingOccurrences(of: "order: 4096\n", with: "order: 4096\ncreated: 2026-12-01T10:00:00+05:00\n")
        _ = try await deskWithRoutine(made, file: "periodic.md", beside: ["routine.md": made])
        XCTAssertEqual(read("2-mail/routine.md"), made)
        XCTAssertNil(read("2-mail/periodic.md"))
        XCTAssertNil(read("2-mail/routine-2.md"))

        try? fm.removeItem(atPath: tracker)
        _ = try await deskWithRoutine(
            made, file: "periodic.md",
            beside: ["routine.md": made.replacingOccurrences(of: "title: Почта", with: "title: Другое")])
        XCTAssertNil(read("2-mail/periodic.md"))
        XCTAssertEqual(read("2-mail/routine.md"), made)
        XCTAssertTrue(read("2-mail/routine-2.md")?.contains("title: Другое") == true, "another routine's: no twin")

        try? fm.removeItem(atPath: tracker)
        let desk = try await deskWithRoutine(
            file: "periodic.md", beside: ["routine.md": "заметки\n", "routine-2.md": "старое\n"])
        XCTAssertEqual(read("2-mail/routine.md"), header)
        XCTAssertEqual(read("2-mail/routine-2.md"), "старое\n")
        XCTAssertEqual(read("2-mail/routine-3.md"), "заметки\n")
        XCTAssertNil(read("2-mail/periodic.md"))
        XCTAssertEqual(headFiles("2-mail"), ["routine-2.md", "routine-3.md", "routine.md", "runs.jsonl"])
        let index = await desk.index()
        XCTAssertEqual(index.item(2)?.routine?.rule, "every 30m")
    }

    /// A rename that fails leaves the old name, read and written as the
    /// routine's: a change goes into it, its closing archives it, and the
    /// archived one, from a commit before the rename, reads and opens again.
    func testARoutineWhoseFileIsNotRenamedLivesAndArchivesUnderIt() async throws {
        let refused = TrackerDesk.Hooks(renameRoutineFile: { _, _ in false })
        let idle = header.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.hasPrefix("run:") }.joined(separator: "\n")
        let desk = try await deskWithRoutine(idle, file: "periodic.md", hooks: refused)
        var index = await desk.index()
        var item = try XCTUnwrap(index.item(2))
        XCTAssertTrue(item.isRoutine)
        XCTAssertEqual(item.file, "periodic.md")
        _ = try await desk.apply(.routine(number: 2, change: .pause))
        XCTAssertEqual(TrackerFormat.parse(read("2-mail/periodic.md") ?? "").routineStatus, .paused)
        XCTAssertNil(read("2-mail/routine.md"))

        let closed = try await desk.apply(.routine(number: 2, change: .close(.done)))
        XCTAssertNil(closed.item(2))
        let row = try XCTUnwrap(closed.archive?.row(2))
        XCTAssertNotEqual(archivedText(closed, 2, "periodic.md"), "<missing>")
        XCTAssertEqual(archivedText(closed, 2, "routine.md"), "<missing>")

        // As the daemon reads an archived one: its snapshot unpacked.
        let unpacked = project + "/unpacked"
        try fm.createDirectory(atPath: unpacked, withIntermediateDirectories: true)
        try archivedText(closed, 2, "periodic.md").write(
            toFile: unpacked + "/periodic.md", atomically: false, encoding: .utf8)
        let view = try TrackerTaskView.read(archived: row, folder: unpacked)
        XCTAssertTrue(view.item.isRoutine)
        XCTAssertEqual(view.item.routine?.rule, "every 30m")
        XCTAssertEqual(view.item.routine?.status, .done)

        let opened = try await desk.apply(.reopen(number: 2))
        item = try XCTUnwrap(opened.item(2))
        XCTAssertTrue(item.isRoutine)
        XCTAssertEqual(item.routine?.status, .open, "its header, read under the old name, opened")
        XCTAssertEqual(item.routine?.rule, "every 30m")

        // The rename going, the next preparation does it.
        await desk.setHooks(TrackerDesk.Hooks())
        await desk.rescan()
        await desk.ready()
        index = await desk.index()
        item = try XCTUnwrap(index.item(2))
        XCTAssertEqual(item.file, "routine.md")
        XCTAssertEqual(TrackerFormat.parse(read("2-mail/routine.md") ?? "").routineStatus, .open)
        XCTAssertNil(read("2-mail/periodic.md"))
    }

    // MARK: - The archive

    /// The header closed as [status], with no run: a run going on keeps
    /// it out of the archive until the run ends.
    private func closed(_ status: String) -> String {
        header.replacingOccurrences(of: "status: open", with: "status: \(status)")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.hasPrefix("run: ") }.joined(separator: "\n")
    }

    func testAClosedRoutineTaskWithARunStaysOutOfTheArchive() async throws {
        let desk = try await deskWithRoutine(header.replacingOccurrences(of: "status: open", with: "status: done"))
        let index = await desk.index()
        XCTAssertNotNil(index.item(2))
        XCTAssertNil(index.archive?.row(2))
    }

    func testAClosedRoutineTaskGoesIntoTheArchiveAsOne() async throws {
        let desk = try await deskWithRoutine(closed("dropped"))
        let index = await desk.index()
        XCTAssertNil(index.item(2))
        let row = try XCTUnwrap(index.archive?.row(2))
        XCTAssertEqual(row.kind, .routine)
        XCTAssertEqual(row.status, .dropped)
        XCTAssertNil(row.type)
        let line = try XCTUnwrap(read("archive.jsonl")?.split(separator: "\n").first { $0.contains("\"number\":2") })
        XCTAssertTrue(line.contains("\"kind\":\"task\""), "a build from before reads it as a task's row")
        XCTAssertTrue(line.contains("\"routine_task\":true"))
        XCTAssertFalse(line.contains("periodic"), "written under the routines' names (task 393)")
        XCTAssertEqual(TrackerArchive.parse(Data((String(line) + "\n").utf8))?.row(2)?.kind, .routine)
    }

    /// Opened again, it counts its next run from now at once: the one it was
    /// closed with, long passed, is neither run nor missed.
    func testAnArchivedRoutineTaskOpensAgainWithItsNextFromNow() async throws {
        let desk = try await deskWithRoutine(closed("done").replacingOccurrences(
            of: "next: 2026-12-13T15:30:00+05:00", with: "next: 2026-11-01T09:00:00+05:00\nnext_reason: позже"))
        let archived = await desk.index().archive?.row(2)
        XCTAssertNotNil(archived)
        let index = try await desk.apply(.reopen(number: 2))
        let item = try XCTUnwrap(index.item(2))
        XCTAssertTrue(item.isRoutine)
        XCTAssertEqual(item.routine?.status, .open)
        let doc = TrackerFormat.parse(try XCTUnwrap(read(item.folder + "/routine.md")))
        XCTAssertNil(doc.routineRun)
        XCTAssertEqual(doc.routineRule, .every(seconds: 1800))
        XCTAssertEqual(doc.routineNext, now.addingTimeInterval(1800))
        XCTAssertNil(doc.routineNextReason)
    }

    /// The header names the routine `routine`, and `periodic` as a build
    /// before task 393 wrote it: the row keeps it under the new name.
    func testATaskARunAddedKeepsItsRoutineTaskInTheArchive() async throws {
        for key in ["routine", "periodic"] {
            try? FileManager.default.removeItem(atPath: tracker)
            let desk = try await deskWithRoutine()
            write("1-task/task.md", (read("1-task/task.md") ?? "").replacingOccurrences(
                of: "status: open\n", with: "status: done\n\(key): 2\n"))
            await desk.rescan()
            await desk.ready()
            let archive = await desk.index().archive
            let row = try XCTUnwrap(archive?.row(1), key)
            XCTAssertEqual(row.kind, .task, key)
            XCTAssertEqual(row.routine, 2, key)
            XCTAssertTrue(read("archive.jsonl")?.contains("\"routine\":2") == true, key)
            XCTAssertFalse(read("archive.jsonl")?.contains("\"periodic\"") == true, key)
        }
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
        // Each under its name of task 393, and as a build before wrote it.
        for (task, once, origin) in [("routine_task", "routine_once", "routine"),
                                     ("periodic_task", "periodic_once", "periodic")] {
            XCTAssertEqual(row(",\"\(task)\":true")?.kind, .routine, task)
            XCTAssertEqual(row(",\"\(task)\":true,\"\(once)\":true")?.once, true, once)
            XCTAssertEqual(row(",\"\(task)\":true")?.once, false, once)
            XCTAssertEqual(row(",\"\(task)\":\"yes\"")?.kind, .task, task)
            XCTAssertEqual(row(",\"\(origin)\":3")?.routine, 3, origin)
            XCTAssertNil(row(",\"\(origin)\":\"x\"")?.routine, "a key of another shape reads as none")
        }
        // The kind is never written `periodic`: such a line is no row.
        XCTAssertNil(TrackerArchive.parse(Data(("{\"number\":5,\"kind\":\"periodic\",\"status\":\"done\","
            + "\"title\":\"T\",\"epic\":null,\"path\":\"5-t\",\"created\":null,\"closed\":null,"
            + "\"commit\":\"\(commit)\"}\n").utf8)))
    }

    // MARK: - The sessions

    func testARoutineTaskHasNoStagesForASession() async throws {
        let desk = try await deskWithRoutine()
        let index = await desk.index()
        let item = try XCTUnwrap(index.item(2))
        XCTAssertTrue(LiveHelperDaemon.stageFields(of: item, by: TrackerDesk.standardWorkflow).isEmpty)
    }

    // MARK: - The changes of a periodic task

    private let settings = RoutineSettings(rule: "every 30m", runner: .command, command: "tool/mail.sh", limit: 600)

    private func deskWithAdded() async throws -> TrackerDesk {
        let desk = makeDesk()
        _ = try await desk.apply(.create)
        _ = try await desk.apply(.addRoutine(title: "Почта", body: "Проверить почту.", settings: settings))
        return desk
    }

    private func change(_ desk: TrackerDesk, _ change: RoutineChange) async throws -> TrackerIndex {
        try await desk.apply(.routine(number: 1, change: change))
    }

    private func run(_ id: String, phase: RoutinePhase = .command) -> RoutineRunState {
        RoutineRunState(id: id, by: .schedule, due: now, started: now, phase: phase, phaseStarted: now)
    }

    func testTheOwnerAddsARoutineTask() async throws {
        let desk = try await deskWithAdded()
        let index = await desk.index()
        let item = try XCTUnwrap(index.item(1))
        XCTAssertTrue(item.isRoutine)
        XCTAssertEqual(item.folder, "1-pochta")
        let text = try XCTUnwrap(read("1-pochta/routine.md"))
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
        XCTAssertEqual(read("1-pochta/runs.jsonl"), "")
        XCTAssertNil(read("1-pochta/task.md"))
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
            let refused = await refusal { _ = try await desk.apply(.addRoutine(title: "P", body: nil, settings: one)) }
            XCTAssertEqual(refused, .badRoutine(code), code)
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
            return TrackerFormat.parse(read("1-pochta/routine.md") ?? "")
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
        XCTAssertNotNil(TrackerFormat.parse(read("1-pochta/routine.md") ?? "").routineNext)
        let missed = RoutineRunLine(
            id: "1-1", started: "a", ended: "b", by: .schedule, outcome: .missed, report: "", why: "asleep")
        let process = ProcessIdentity(pid: 4242, startTime: 7, uid: 501)
        _ = try await change(desk, .begin(RoutineBegin(run: run("1-2"), runs: 2, missed: missed), process: process))
        var doc = TrackerFormat.parse(read("1-pochta/routine.md") ?? "")
        XCTAssertEqual(doc.routineRun?.id, "1-2")
        XCTAssertEqual(doc.routineRuns, 2)
        XCTAssertEqual(doc.routineRunProcess, process)
        XCTAssertEqual(RoutineFormat.runs(in: read("1-pochta/runs.jsonl") ?? ""), [missed])
        // Another run beside it is refused; the same run in another phase is not.
        let twice = await refusal {
            _ = try await self.change(desk, .begin(RoutineBegin(run: self.run("1-3"), runs: 3, missed: nil), process: nil))
        }
        XCTAssertEqual(twice, .routineRunning(1))

        let next = now.addingTimeInterval(1800)
        let line = RoutineRunLine(
            id: "1-2", started: "s", ended: "e", by: .schedule, outcome: .found, report: "2 письма")
        let finish = RoutineFinish(
            line: line, status: .open, next: next, nextReason: nil, lapsedShift: false, noted: true)
        let wrong = await refusal {
            _ = try await self.change(desk, .finish(run: "1-9", finish, state: nil, note: nil))
        }
        XCTAssertEqual(wrong, .routineNotRunning(1))
        let note = RoutineRunNote(end: .init(id: "1-2", outcome: .found, report: "2 письма"))
        _ = try await change(desk, .finish(run: "1-2", finish, state: Data(#"{"seen":3}"#.utf8), note: note))
        let text = try XCTUnwrap(read("1-pochta/routine.md"))
        doc = TrackerFormat.parse(text)
        XCTAssertNil(doc.routineRun)
        XCTAssertNil(doc.routineRunProcess)
        XCTAssertEqual(doc.routineNext, next)
        XCTAssertEqual(doc.entries.last?.text, "run 1-2 found: 2 письма\n")
        XCTAssertEqual(RoutineFormat.runs(in: read("1-pochta/runs.jsonl") ?? "").map(\.id), ["1-1", "1-2"])
        XCTAssertEqual(read("1-pochta/state.json"), #"{"seen":3}"#)
    }

    func testASessionTakesARunHandedOverByItsCommand() async throws {
        let desk = try await deskWithAdded()
        _ = try await change(desk, .begin(RoutineBegin(run: run("1-1"), runs: 1, missed: nil), process: nil))
        let report = RoutineCommandReport(report: "2 новых issue")
        _ = try await change(desk, .handOver(RoutineBegin(run: run("1-1", phase: .launching), runs: 1, missed: nil), report))
        var doc = TrackerFormat.parse(read("1-pochta/routine.md") ?? "")
        XCTAssertEqual(doc.routineRun?.phase, .launching)
        XCTAssertEqual(doc.routineRunReport, report)
        XCTAssertNil(read("1-pochta/state.json"), "a hand-over with no memory writes none")
        let early = await refusal {
            _ = try await self.change(desk, .took(run: "1-2", holder: "claude a", process: nil))
        }
        XCTAssertEqual(early, .routineNotRunning(1))
        _ = try await change(desk, .took(run: "1-1", holder: "claude a", process: nil))
        doc = TrackerFormat.parse(read("1-pochta/routine.md") ?? "")
        XCTAssertEqual(doc.routineRun?.phase, .agent)
        XCTAssertEqual(doc.session, "claude a")
    }

    func testPauseResumeAndANextOnce() async throws {
        let desk = try await deskWithAdded()
        _ = try await change(desk, .arm(now))
        _ = try await change(desk, .pause)
        var doc = TrackerFormat.parse(read("1-pochta/routine.md") ?? "")
        XCTAssertEqual(doc.routineStatus, .paused)
        XCTAssertNil(doc.routineNext)
        let paused = await refusal { _ = try await self.change(desk, .nextOnce(self.now.addingTimeInterval(3600), reason: nil)) }
        XCTAssertEqual(paused, .routineNotOpen(1))
        _ = try await change(desk, .resume(next: now.addingTimeInterval(1800)))
        let soon = await refusal { _ = try await self.change(desk, .nextOnce(self.now.addingTimeInterval(10), reason: nil)) }
        XCTAssertEqual(soon, .badRoutine("routine_shift_out_of_range"))
        _ = try await change(desk, .nextOnce(now.addingTimeInterval(7200), reason: "после релиза"))
        doc = TrackerFormat.parse(read("1-pochta/routine.md") ?? "")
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
                TrackerFormat.parse(read("1-pochta/routine.md") ?? "").entries.last?.text, "Next run \(stamp).\n")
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
        var doc = TrackerFormat.parse(read("1-pochta/routine.md") ?? "")
        XCTAssertEqual(doc.routineNext, once, "the same rule keeps the next run set once")
        XCTAssertEqual(doc.routineLimit, 1200)
        _ = try await change(desk, .settings(RoutineSettings(rule: "every 1h", runner: .command, command: "tool/mail.sh")))
        doc = TrackerFormat.parse(read("1-pochta/routine.md") ?? "")
        XCTAssertEqual(doc.routineNext, now.addingTimeInterval(3600), "a new rule counts from now")

        // One with a reason outlives a new rule too.
        _ = try await change(desk, .nextOnce(once, reason: "после релиза"))
        _ = try await change(desk, .settings(same))
        doc = TrackerFormat.parse(read("1-pochta/routine.md") ?? "")
        XCTAssertEqual(doc.routineNext, once)
        XCTAssertEqual(doc.routineNextReason, "после релиза")

        _ = try await change(desk, .begin(RoutineBegin(run: run("1-1"), runs: 1, missed: nil), process: nil))
        let going = await refusal { _ = try await self.change(desk, .nextOnce(once, reason: nil)) }
        XCTAssertEqual(going, .routineRunning(1))
        // The end of the run sets its next, a new rule or not.
        let before = TrackerFormat.parse(read("1-pochta/routine.md") ?? "").routineNext
        _ = try await change(desk, .settings(settings))
        XCTAssertEqual(TrackerFormat.parse(read("1-pochta/routine.md") ?? "").routineNext, before)
    }

    /// A paused task's new rule sets no time: Resume does.
    func testANewRuleOfAPausedTaskSetsNoNext() async throws {
        let desk = try await deskWithAdded()
        _ = try await change(desk, .pause)
        _ = try await change(desk, .settings(
            RoutineSettings(rule: "every 1h", runner: .command, command: "tool/mail.sh")))
        XCTAssertNil(TrackerFormat.parse(read("1-pochta/routine.md") ?? "").routineNext)
        _ = try await change(desk, .resume(next: nil))
        XCTAssertEqual(
            TrackerFormat.parse(read("1-pochta/routine.md") ?? "").routineNext, now.addingTimeInterval(3600))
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
        XCTAssertEqual(TrackerFormat.parse(read("1-pochta/routine.md") ?? "").routineNext, moved)
    }

    func testClosingWaitsForTheRunThenGoesIntoTheArchive() async throws {
        let desk = try await deskWithAdded()
        _ = try await change(desk, .begin(RoutineBegin(run: run("1-1"), runs: 1, missed: nil), process: nil))
        var index = try await change(desk, .close(.done))
        XCTAssertNotNil(index.item(1), "the run goes on until it is stopped")
        let line = RoutineRunLine(
            id: "1-1", started: "s", ended: "e", by: .schedule, outcome: .failed, report: "",
            why: "closed by owner")
        let finish = RoutineFinish(line: line, status: .open, next: nil, nextReason: nil, lapsedShift: false, noted: true)
        index = try await change(desk, .finish(run: "1-1", finish, state: nil, note: nil))
        XCTAssertNil(index.item(1))
        let row = try XCTUnwrap(index.archive?.row(1))
        XCTAssertEqual(row.kind, .routine)
        XCTAssertEqual(row.status, .done)
        XCTAssertTrue(archivedText(index, 1, "runs.jsonl").contains("closed by owner"))
    }

    // MARK: - Runs for while the owner is away (task 152)

    private func interruptedFinish(then: RoutineBegin?) -> RoutineFinish {
        let line = RoutineRunLine(
            id: "1-1", started: "s", ended: "e", by: .schedule, outcome: .nothing, report: "",
            why: "owner back", interrupted: 1)
        return RoutineFinish(
            line: line, status: .open, next: nil, nextReason: nil, lapsedShift: false, noted: false, then: then)
    }

    func testAWaitingRunTakesTheNextOffAndAnInterruptionOpensTheNextInTheSameCommit() async throws {
        let desk = try await deskWithAdded()
        _ = try await change(desk, .arm(now))
        _ = try await change(desk, .begin(RoutineBegin(run: run("1-1", phase: .away), runs: 1, missed: nil), process: nil))
        var doc = TrackerFormat.parse(read("1-pochta/routine.md") ?? "")
        XCTAssertEqual(doc.routineRun?.phase, .away)
        XCTAssertNil(doc.routineNext, "the due moment lives in the run")
        _ = try await change(desk, .begin(RoutineBegin(run: run("1-1"), runs: 1, missed: nil), process: nil))
        let then = RoutineBegin(run: run("1-2", phase: .away), runs: 2, missed: nil)
        _ = try await change(desk, .finish(run: "1-1", interruptedFinish(then: then), state: nil, note: nil))
        doc = TrackerFormat.parse(read("1-pochta/routine.md") ?? "")
        XCTAssertEqual(doc.routineRun, then.run)
        XCTAssertEqual(doc.routineRuns, 2)
        XCTAssertNil(doc.routineNext)
        XCTAssertEqual(RoutineFormat.runs(in: read("1-pochta/runs.jsonl") ?? "").last?.interrupted, 1)
    }

    func testAPauseDuringTheStopWinsOverTheNextWait() async throws {
        let desk = try await deskWithAdded()
        _ = try await change(desk, .begin(RoutineBegin(run: run("1-1"), runs: 1, missed: nil), process: nil))
        _ = try await change(desk, .pause)
        let then = RoutineBegin(run: run("1-2", phase: .away), runs: 2, missed: nil)
        _ = try await change(desk, .finish(run: "1-1", interruptedFinish(then: then), state: nil, note: nil))
        let doc = TrackerFormat.parse(read("1-pochta/routine.md") ?? "")
        XCTAssertNil(doc.routineRun)
        XCTAssertEqual(doc.routineStatus, .paused)
        XCTAssertEqual(doc.routineRuns, 1)
    }

    func testAPauseOrACloseWhileWaitingWritesNoLine() async throws {
        var desk = try await deskWithAdded()
        _ = try await change(desk, .begin(RoutineBegin(run: run("1-1", phase: .away), runs: 1, missed: nil), process: nil))
        _ = try await change(desk, .pause)
        var doc = TrackerFormat.parse(read("1-pochta/routine.md") ?? "")
        XCTAssertNil(doc.routineRun, "nothing ran")
        XCTAssertEqual(doc.routineStatus, .paused)
        XCTAssertEqual(read("1-pochta/runs.jsonl"), "")

        try? fm.removeItem(atPath: project)
        try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
        desk = try await deskWithAdded()
        _ = try await change(desk, .begin(RoutineBegin(run: run("1-1", phase: .away), runs: 1, missed: nil), process: nil))
        let index = try await change(desk, .close(.done))
        XCTAssertNil(index.item(1), "into the archive at once")
        XCTAssertFalse(archivedText(index, 1, "runs.jsonl").contains("closed by owner"))
        XCTAssertNotEqual(archivedText(index, 1, "routine.md"), "<missing>")
        doc = TrackerFormat.parse(archivedText(index, 1, "routine.md"))
        XCTAssertNil(doc.routineRun)
    }

    func testClosingWithNoRunArchivesAtOnce() async throws {
        let desk = try await deskWithAdded()
        let index = try await change(desk, .close(.dropped))
        XCTAssertNil(index.item(1))
        XCTAssertEqual(index.archive?.row(1)?.status, .dropped)
    }

    func testTheWindowsBannersAreMarkedOnTheirLines() async throws {
        let desk = try await deskWithAdded()
        for id in ["1-1", "1-2"] {
            _ = try await change(desk, .begin(RoutineBegin(run: run(id), runs: 1, missed: nil), process: nil))
            let line = RoutineRunLine(id: id, started: "s", ended: "e", by: .schedule, outcome: .found, report: id)
            _ = try await change(desk, .finish(
                run: id, RoutineFinish(line: line, status: .open, next: nil, nextReason: nil, lapsedShift: false, noted: true),
                state: nil, note: nil))
        }
        _ = try await change(desk, .announced(["1-2"]))
        let lines = RoutineFormat.runs(in: read("1-pochta/runs.jsonl") ?? "")
        XCTAssertEqual(lines.map(\.announced), [false, true])
        let again = try await change(desk, .announced(["1-2"]))
        XCTAssertNotNil(again.item(1))
    }

    func testOneBannerMarksEveryLineUpToItsLatest() async throws {
        let desk = try await deskWithAdded()
        for (id, outcome) in [("1-1", RoutineOutcome.found), ("1-2", .failed), ("1-3", .failed)] {
            _ = try await change(desk, .begin(RoutineBegin(run: run(id), runs: 1, missed: nil), process: nil))
            let line = RoutineRunLine(id: id, started: "s", ended: "e", by: .schedule, outcome: outcome, report: id)
            _ = try await change(desk, .finish(
                run: id, RoutineFinish(line: line, status: .open, next: nil, nextReason: nil, lapsedShift: false, noted: true),
                state: nil, note: nil))
        }
        _ = try await change(desk, .announced(["1-1"], through: "1-2"))
        let lines = RoutineFormat.runs(in: read("1-pochta/runs.jsonl") ?? "")
        XCTAssertEqual(lines.map(\.announced), [true, true, false], "1-3 came after the banner")
    }

    func testARoutineChangeOfATaskIsRefused() async throws {
        let desk = try await deskWithRoutine()
        let refused = await refusal { _ = try await desk.apply(.routine(number: 1, change: .pause)) }
        XCTAssertEqual(refused, .notRoutine(1))
    }

    private func archivedText(_ index: TrackerIndex, _ number: Int, _ file: String) -> String {
        guard let row = index.archive?.row(number),
            let data = TrackerHistory.show(tracker, revision: row.commit, path: row.path + "/" + file)
        else { return "<missing>" }
        return String(decoding: data, as: UTF8.self)
    }
}
