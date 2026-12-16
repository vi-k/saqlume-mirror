import Foundation
import XCTest
@testable import SaqlumeCore

/// A periodic task as an item of the tracker (task 84, step 4 of the plan):
/// the scan reads it, the changes of a task refuse it, the archive keeps it.
final class PeriodicTrackerTests: XCTestCase {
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
    private func deskWithPeriodic(_ text: String? = nil) async throws -> TrackerDesk {
        let desk = makeDesk()
        _ = try await desk.apply(.create)
        _ = try await desk.apply(.addTask(epic: nil, title: "Task", body: nil, after: nil))
        write("2-mail/periodic.md", text ?? header)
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

    func testTheScanReadsAPeriodicTask() async throws {
        let desk = try await deskWithPeriodic()
        let index = await desk.index()
        let item = try XCTUnwrap(index.item(2))
        XCTAssertTrue(item.isPeriodic)
        XCTAssertEqual(item.kind, .periodic)
        XCTAssertEqual(item.file, "periodic.md")
        XCTAssertNil(item.status, "a periodic task has no status of a task")
        XCTAssertEqual(item.title, "Почта")
        XCTAssertEqual(item.periodic?.status, .open)
        XCTAssertEqual(item.periodic?.rule, "every 30m")
        XCTAssertEqual(item.periodic?.runner, .command)
        XCTAssertEqual(item.periodic?.command, "tool/mail.sh")
        XCTAssertEqual(item.periodic?.run, "2-3")
        XCTAssertEqual(item.periodic?.phase, .command)
        XCTAssertEqual(item.periodic?.runs, 3)
        XCTAssertNil(item.stage)
        XCTAssertFalse(item.marked)
        let task = await desk.index().item(1)
        XCTAssertEqual(task?.isPeriodic, false)
    }

    func testAFolderWithATaskFileStaysATask() async throws {
        let desk = try await deskWithPeriodic()
        write("1-task/periodic.md", header)
        await desk.rescan()
        let index = await desk.index()
        let item = try XCTUnwrap(index.item(1))
        XCTAssertFalse(item.isPeriodic)
        XCTAssertEqual(item.status, .open)
    }

    func testThePeriodicFactsGoOnTheWire() throws {
        let doc = TrackerFormat.parse(header)
        var item = TrackerItem(
            number: 2, folder: "2-mail", isEpic: false, isPeriodic: true,
            periodic: TrackerItemPeriodic(doc), epic: nil, title: "Почта", status: nil, order: 1,
            created: nil, closed: nil, entries: 0, images: 0, headerBroken: false, duplicate: false,
            session: nil, mode: .interactive)
        item.periodicOrigin = nil
        let data = try JSONEncoder().encode(item)
        XCTAssertEqual(try JSONDecoder().decode(TrackerItem.self, from: data), item)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("\"isPeriodic\":true"))
        XCTAssertTrue(text.contains("\"runner\":\"command\""))
    }

    // MARK: - What a task has and a periodic task has not

    func testTheChangesOfATaskRefuseAPeriodicTask() async throws {
        let desk = try await deskWithPeriodic()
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
            XCTAssertEqual(refused, .isPeriodic(2), "\(change)")
        }
        XCTAssertEqual(read("2-mail/periodic.md"), header, "nothing was written")
        XCTAssertTrue(fm.fileExists(atPath: tracker + "/2-mail"), "it stayed out of the epic")
    }

    func testAPeriodicTaskMovesAmongTheItemsOutsideEpics() async throws {
        let desk = try await deskWithPeriodic()
        let index = try await desk.apply(.place(number: 2, epic: nil, after: nil))
        XCTAssertEqual(index.items.first?.number, 2)
        XCTAssertTrue(read("2-mail/periodic.md")?.contains("order: ") == true)
        XCTAssertNil(read("2-mail/task.md"))
    }

    func testNoTaskWaitsOnAPeriodicTask() async throws {
        let desk = try await deskWithPeriodic()
        _ = try await desk.apply(.setStatus(number: 1, status: .working))
        let refused = await refusal { _ = try await desk.apply(.setWaits(number: 1, waits: [2])) }
        guard case .badWait(1, _)? = refused else { return XCTFail("\(String(describing: refused))") }
    }

    func testItsHistoryAndMemoryAreNotTheOwnersFiles() async throws {
        let desk = try await deskWithPeriodic()
        write("2-mail/state.json", "{}")
        await desk.rescan()
        for name in ["periodic.md", "runs.jsonl", "state.json", "Periodic.md"] {
            let refused = await refusal { _ = try await desk.apply(.deleteFile(number: 2, name: name)) }
            XCTAssertEqual(refused, .badFileName, name)
        }
        XCTAssertNotNil(read("2-mail/runs.jsonl"))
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

    func testAClosedPeriodicTaskWithARunStaysOutOfTheArchive() async throws {
        let desk = try await deskWithPeriodic(header.replacingOccurrences(of: "status: open", with: "status: done"))
        let index = await desk.index()
        XCTAssertNotNil(index.item(2))
        XCTAssertNil(index.archive?.row(2))
    }

    func testAClosedPeriodicTaskGoesIntoTheArchiveAsOne() async throws {
        let desk = try await deskWithPeriodic(closed("dropped"))
        let index = await desk.index()
        XCTAssertNil(index.item(2))
        let row = try XCTUnwrap(index.archive?.row(2))
        XCTAssertEqual(row.kind, .periodic)
        XCTAssertEqual(row.status, .dropped)
        XCTAssertNil(row.type)
        let line = try XCTUnwrap(read("archive.jsonl")?.split(separator: "\n").first { $0.contains("\"number\":2") })
        XCTAssertTrue(line.contains("\"kind\":\"task\""), "a build from before reads it as a task's row")
        XCTAssertTrue(line.contains("\"periodic_task\":true"))
        XCTAssertEqual(TrackerArchive.parse(Data((String(line) + "\n").utf8))?.row(2)?.kind, .periodic)
    }

    /// Opened again, it counts its next run from now at once: the one it was
    /// closed with, long passed, is neither run nor missed.
    func testAnArchivedPeriodicTaskOpensAgainWithItsNextFromNow() async throws {
        let desk = try await deskWithPeriodic(closed("done").replacingOccurrences(
            of: "next: 2026-12-13T15:30:00+05:00", with: "next: 2026-11-01T09:00:00+05:00\nnext_reason: позже"))
        let archived = await desk.index().archive?.row(2)
        XCTAssertNotNil(archived)
        let index = try await desk.apply(.reopen(number: 2))
        let item = try XCTUnwrap(index.item(2))
        XCTAssertTrue(item.isPeriodic)
        XCTAssertEqual(item.periodic?.status, .open)
        let doc = TrackerFormat.parse(try XCTUnwrap(read(item.folder + "/periodic.md")))
        XCTAssertNil(doc.periodicRun)
        XCTAssertEqual(doc.periodicRule, .every(seconds: 1800))
        XCTAssertEqual(doc.periodicNext, now.addingTimeInterval(1800))
        XCTAssertNil(doc.periodicNextReason)
    }

    func testATaskARunAddedKeepsItsPeriodicTaskInTheArchive() async throws {
        let desk = try await deskWithPeriodic()
        write("1-task/task.md", (read("1-task/task.md") ?? "").replacingOccurrences(
            of: "status: open\n", with: "status: done\nperiodic: 2\n"))
        await desk.rescan()
        await desk.ready()
        let archive = await desk.index().archive
        let row = try XCTUnwrap(archive?.row(1))
        XCTAssertEqual(row.kind, .task)
        XCTAssertEqual(row.periodic, 2)
        XCTAssertTrue(read("archive.jsonl")?.contains("\"periodic\":2") == true)
    }

    func testAnArchiveRowReadsAsBefore() {
        let commit = String(repeating: "a", count: 40)
        func row(_ extra: String) -> TrackerArchiveRow? {
            TrackerArchive.parse(Data(("{\"number\":5,\"kind\":\"task\",\"status\":\"done\",\"title\":\"T\","
                + "\"epic\":null,\"path\":\"5-t\",\"created\":null,\"closed\":null,\"commit\":\"\(commit)\"\(extra)}\n").utf8))?
                .row(5)
        }
        XCTAssertEqual(row("")?.kind, .task)
        XCTAssertNil(row("")?.periodic)
        XCTAssertEqual(row(",\"periodic_task\":true")?.kind, .periodic)
        XCTAssertEqual(row(",\"periodic_task\":\"yes\"")?.kind, .task)
        XCTAssertNil(row(",\"periodic\":\"x\"")?.periodic, "a key of another shape reads as none")
        // The kind is never written `periodic`: such a line is no row.
        XCTAssertNil(TrackerArchive.parse(Data(("{\"number\":5,\"kind\":\"periodic\",\"status\":\"done\","
            + "\"title\":\"T\",\"epic\":null,\"path\":\"5-t\",\"created\":null,\"closed\":null,"
            + "\"commit\":\"\(commit)\"}\n").utf8)))
    }

    // MARK: - The sessions

    func testAPeriodicTaskHasNoStagesForASession() async throws {
        let desk = try await deskWithPeriodic()
        let index = await desk.index()
        let item = try XCTUnwrap(index.item(2))
        XCTAssertTrue(LiveHelperDaemon.stageFields(of: item, by: TrackerDesk.standardWorkflow).isEmpty)
    }

    // MARK: - The changes of a periodic task

    private let settings = PeriodicSettings(rule: "every 30m", runner: .command, command: "tool/mail.sh", limit: 600)

    private func deskWithAdded() async throws -> TrackerDesk {
        let desk = makeDesk()
        _ = try await desk.apply(.create)
        _ = try await desk.apply(.addPeriodic(title: "Почта", body: "Проверить почту.", settings: settings))
        return desk
    }

    private func change(_ desk: TrackerDesk, _ change: PeriodicChange) async throws -> TrackerIndex {
        try await desk.apply(.periodic(number: 1, change: change))
    }

    private func run(_ id: String, phase: PeriodicPhase = .command) -> PeriodicRunState {
        PeriodicRunState(id: id, by: .schedule, due: now, started: now, phase: phase, phaseStarted: now)
    }

    func testTheOwnerAddsAPeriodicTask() async throws {
        let desk = try await deskWithAdded()
        let index = await desk.index()
        let item = try XCTUnwrap(index.item(1))
        XCTAssertTrue(item.isPeriodic)
        XCTAssertEqual(item.folder, "1-pochta")
        let text = try XCTUnwrap(read("1-pochta/periodic.md"))
        let doc = TrackerFormat.parse(text)
        XCTAssertEqual(doc.periodicStatus, .open)
        XCTAssertEqual(doc.periodicRule, .every(seconds: 1800))
        XCTAssertEqual(doc.periodicRunner, .command)
        XCTAssertEqual(doc.periodicCommand, "tool/mail.sh")
        XCTAssertEqual(doc.periodicLimit, 600)
        XCTAssertEqual(doc.periodicRuns, 0)
        XCTAssertEqual(doc.periodicNext, now.addingTimeInterval(1800), "by the rule from now")
        XCTAssertNil(doc.value("workflow"), "no stage mark")
        XCTAssertNil(doc.value("agent"))
        XCTAssertEqual(read("1-pochta/runs.jsonl"), "")
        XCTAssertNil(read("1-pochta/task.md"))
    }

    func testSettingsAPeriodicTaskDoesNotTakeAreRefused() async throws {
        let desk = makeDesk()
        _ = try await desk.apply(.create)
        let cases: [(PeriodicSettings, String)] = [
            (PeriodicSettings(rule: "every 1m", runner: .command, command: "x"), "periodic_rule_too_often"),
            (PeriodicSettings(rule: "every 1h", runner: .command), "periodic_no_command"),
            (PeriodicSettings(rule: "every 1h", runner: .agent, agent: "gemini"), "periodic_no_agent"),
            (PeriodicSettings(rule: "at 03:00 daily", zone: "", runner: .agent, agent: "claude"), "periodic_rule_no_zone"),
            (PeriodicSettings(rule: "at 03:00 daily", zone: "Mars/Olympus", runner: .agent, agent: "claude"),
             "periodic_rule_unknown_zone"),
            (PeriodicSettings(rule: "at 03:00 monthly 32", runner: .agent, agent: "claude"), "periodic_rule_bad_month_day"),
            (PeriodicSettings(rule: "at 03:00 monthly 1,15", runner: .agent, agent: "claude"), "periodic_rule_bad_month_day"),
            (PeriodicSettings(rule: "every 1h", runner: .command, command: "a\nb"), "periodic_bad_value"),
            (PeriodicSettings(rule: "every 1h", runner: .command, command: "x", limit: 30), "periodic_limit_out_of_range"),
        ]
        for (one, code) in cases {
            let refused = await refusal { _ = try await desk.apply(.addPeriodic(title: "P", body: nil, settings: one)) }
            XCTAssertEqual(refused, .badPeriodic(code), code)
        }
        let left = await desk.index().items
        XCTAssertTrue(left.isEmpty)
    }

    /// A time of day with no zone said is the Mac's zone: the window has no
    /// name for it.
    func testATimeOfDayWithNoZoneIsTheMacs() {
        let settings = PeriodicSettings(rule: "at 03:00 daily", runner: .agent, agent: "claude")
        XCTAssertEqual(settings.zone, TimeZone.current.identifier)
        XCTAssertNil(settings.refusal)
        XCTAssertNil(PeriodicSettings(rule: "every 1h", runner: .command, command: "x").zone)
    }

    /// Once a month (task 335) and back: each new rule counts the next run
    /// from now, the zone stays while the rule has a time of day.
    func testARuleBecomesOnceAMonthAndBack() async throws {
        let desk = try await deskWithAdded()
        _ = try await change(desk, .arm(now))
        func save(_ rule: String, zone: String? = nil) async throws -> TrackerDocument {
            _ = try await change(desk, .settings(
                PeriodicSettings(rule: rule, zone: zone, runner: .command, command: "tool/mail.sh", limit: 600)))
            return TrackerFormat.parse(read("1-pochta/periodic.md") ?? "")
        }
        var doc = try await save("at 09:00 monthly 05", zone: "Asia/Almaty")
        XCTAssertEqual(doc.value("rule"), "at 09:00 monthly 5")
        XCTAssertEqual(doc.value("zone"), "Asia/Almaty")
        let fifth = ISO8601DateFormatter().date(from: "2027-01-05T04:00:00Z")!
        XCTAssertEqual(doc.periodicNext, fifth, "a new rule counts from now")
        _ = try await change(desk, .nextOnce(now.addingTimeInterval(7200), reason: nil))
        doc = try await save("at 09:00 monthly 5", zone: "Asia/Almaty")
        XCTAssertEqual(doc.periodicNext, now.addingTimeInterval(7200), "the same rule keeps its next run")
        doc = try await save("at 09:00 monthly 6", zone: "Asia/Almaty")
        XCTAssertEqual(doc.periodicNext, fifth.addingTimeInterval(86_400))
        doc = try await save("at 09:00 mon", zone: "Asia/Almaty")
        XCTAssertEqual(doc.value("zone"), "Asia/Almaty")
        XCTAssertEqual(doc.periodicNext, ISO8601DateFormatter().date(from: "2026-12-14T04:00:00Z")!)
        doc = try await save("every 30m")
        XCTAssertEqual(doc.periodicNext, now.addingTimeInterval(1800))
        XCTAssertNil(doc.nonEmpty("zone"))
        doc = try await save("at 09:00 monthly 31")
        XCTAssertEqual(doc.value("zone"), TimeZone.current.identifier, "none said is the Mac's")
    }

    func testARunBeginsEndsAndSetsTheNext() async throws {
        let desk = try await deskWithAdded()
        _ = try await change(desk, .arm(now))
        XCTAssertNotNil(TrackerFormat.parse(read("1-pochta/periodic.md") ?? "").periodicNext)
        let missed = PeriodicRunLine(
            id: "1-1", started: "a", ended: "b", by: .schedule, outcome: .missed, report: "", why: "asleep")
        let process = ProcessIdentity(pid: 4242, startTime: 7, uid: 501)
        _ = try await change(desk, .begin(PeriodicBegin(run: run("1-2"), runs: 2, missed: missed), process: process))
        var doc = TrackerFormat.parse(read("1-pochta/periodic.md") ?? "")
        XCTAssertEqual(doc.periodicRun?.id, "1-2")
        XCTAssertEqual(doc.periodicRuns, 2)
        XCTAssertEqual(doc.periodicRunProcess, process)
        XCTAssertEqual(PeriodicFormat.runs(in: read("1-pochta/runs.jsonl") ?? ""), [missed])
        // Another run beside it is refused; the same run in another phase is not.
        let twice = await refusal {
            _ = try await self.change(desk, .begin(PeriodicBegin(run: self.run("1-3"), runs: 3, missed: nil), process: nil))
        }
        XCTAssertEqual(twice, .periodicRunning(1))

        let next = now.addingTimeInterval(1800)
        let line = PeriodicRunLine(
            id: "1-2", started: "s", ended: "e", by: .schedule, outcome: .found, report: "2 письма")
        let finish = PeriodicFinish(
            line: line, status: .open, next: next, nextReason: nil, lapsedShift: false, noted: true)
        let wrong = await refusal {
            _ = try await self.change(desk, .finish(run: "1-9", finish, state: nil, note: nil))
        }
        XCTAssertEqual(wrong, .periodicNotRunning(1))
        let note = PeriodicRunNote(end: .init(id: "1-2", outcome: .found, report: "2 письма"))
        _ = try await change(desk, .finish(run: "1-2", finish, state: Data(#"{"seen":3}"#.utf8), note: note))
        let text = try XCTUnwrap(read("1-pochta/periodic.md"))
        doc = TrackerFormat.parse(text)
        XCTAssertNil(doc.periodicRun)
        XCTAssertNil(doc.periodicRunProcess)
        XCTAssertEqual(doc.periodicNext, next)
        XCTAssertEqual(doc.entries.last?.text, "run 1-2 found: 2 письма\n")
        XCTAssertEqual(PeriodicFormat.runs(in: read("1-pochta/runs.jsonl") ?? "").map(\.id), ["1-1", "1-2"])
        XCTAssertEqual(read("1-pochta/state.json"), #"{"seen":3}"#)
    }

    func testASessionTakesARunHandedOverByItsCommand() async throws {
        let desk = try await deskWithAdded()
        _ = try await change(desk, .begin(PeriodicBegin(run: run("1-1"), runs: 1, missed: nil), process: nil))
        let report = PeriodicCommandReport(report: "2 новых issue")
        _ = try await change(desk, .handOver(PeriodicBegin(run: run("1-1", phase: .launching), runs: 1, missed: nil), report))
        var doc = TrackerFormat.parse(read("1-pochta/periodic.md") ?? "")
        XCTAssertEqual(doc.periodicRun?.phase, .launching)
        XCTAssertEqual(doc.periodicRunReport, report)
        XCTAssertNil(read("1-pochta/state.json"), "a hand-over with no memory writes none")
        let early = await refusal {
            _ = try await self.change(desk, .took(run: "1-2", holder: "claude a", process: nil))
        }
        XCTAssertEqual(early, .periodicNotRunning(1))
        _ = try await change(desk, .took(run: "1-1", holder: "claude a", process: nil))
        doc = TrackerFormat.parse(read("1-pochta/periodic.md") ?? "")
        XCTAssertEqual(doc.periodicRun?.phase, .agent)
        XCTAssertEqual(doc.session, "claude a")
    }

    func testPauseResumeAndANextOnce() async throws {
        let desk = try await deskWithAdded()
        _ = try await change(desk, .arm(now))
        _ = try await change(desk, .pause)
        var doc = TrackerFormat.parse(read("1-pochta/periodic.md") ?? "")
        XCTAssertEqual(doc.periodicStatus, .paused)
        XCTAssertNil(doc.periodicNext)
        let paused = await refusal { _ = try await self.change(desk, .nextOnce(self.now.addingTimeInterval(3600), reason: nil)) }
        XCTAssertEqual(paused, .periodicNotOpen(1))
        _ = try await change(desk, .resume(next: now.addingTimeInterval(1800)))
        let soon = await refusal { _ = try await self.change(desk, .nextOnce(self.now.addingTimeInterval(10), reason: nil)) }
        XCTAssertEqual(soon, .badPeriodic("periodic_shift_out_of_range"))
        _ = try await change(desk, .nextOnce(now.addingTimeInterval(7200), reason: "после релиза"))
        doc = TrackerFormat.parse(read("1-pochta/periodic.md") ?? "")
        XCTAssertEqual(doc.periodicStatus, .open)
        XCTAssertEqual(doc.periodicNext, now.addingTimeInterval(7200))
        XCTAssertEqual(doc.periodicNextReason, "после релиза")
        XCTAssertEqual(doc.entries.last?.author, "owner")
        let stamp = try XCTUnwrap(doc.nonEmpty("next"))
        XCTAssertEqual(doc.entries.last?.text, "Next run \(stamp): после релиза\n")
        // Blank words are no reason.
        for reason in [nil, " "] {
            _ = try await change(desk, .nextOnce(now.addingTimeInterval(7200), reason: reason))
            XCTAssertEqual(
                TrackerFormat.parse(read("1-pochta/periodic.md") ?? "").entries.last?.text, "Next run \(stamp).\n")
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
        let same = PeriodicSettings(rule: "every 30m", runner: .command, command: "tool/mail.sh", limit: 1200)
        _ = try await change(desk, .settings(same))
        var doc = TrackerFormat.parse(read("1-pochta/periodic.md") ?? "")
        XCTAssertEqual(doc.periodicNext, once, "the same rule keeps the next run set once")
        XCTAssertEqual(doc.periodicLimit, 1200)
        _ = try await change(desk, .settings(PeriodicSettings(rule: "every 1h", runner: .command, command: "tool/mail.sh")))
        doc = TrackerFormat.parse(read("1-pochta/periodic.md") ?? "")
        XCTAssertEqual(doc.periodicNext, now.addingTimeInterval(3600), "a new rule counts from now")

        // One with a reason outlives a new rule too.
        _ = try await change(desk, .nextOnce(once, reason: "после релиза"))
        _ = try await change(desk, .settings(same))
        doc = TrackerFormat.parse(read("1-pochta/periodic.md") ?? "")
        XCTAssertEqual(doc.periodicNext, once)
        XCTAssertEqual(doc.periodicNextReason, "после релиза")

        _ = try await change(desk, .begin(PeriodicBegin(run: run("1-1"), runs: 1, missed: nil), process: nil))
        let going = await refusal { _ = try await self.change(desk, .nextOnce(once, reason: nil)) }
        XCTAssertEqual(going, .periodicRunning(1))
        // The end of the run sets its next, a new rule or not.
        let before = TrackerFormat.parse(read("1-pochta/periodic.md") ?? "").periodicNext
        _ = try await change(desk, .settings(settings))
        XCTAssertEqual(TrackerFormat.parse(read("1-pochta/periodic.md") ?? "").periodicNext, before)
    }

    /// A paused task's new rule sets no time: Resume does.
    func testANewRuleOfAPausedTaskSetsNoNext() async throws {
        let desk = try await deskWithAdded()
        _ = try await change(desk, .pause)
        _ = try await change(desk, .settings(
            PeriodicSettings(rule: "every 1h", runner: .command, command: "tool/mail.sh")))
        XCTAssertNil(TrackerFormat.parse(read("1-pochta/periodic.md") ?? "").periodicNext)
        _ = try await change(desk, .resume(next: nil))
        XCTAssertEqual(
            TrackerFormat.parse(read("1-pochta/periodic.md") ?? "").periodicNext, now.addingTimeInterval(3600))
    }

    /// A rule once a month has its next run up to 31 days on: the owner moves
    /// it past thirty days (task 335, review round 1).
    func testARunOnceAMonthIsMovedPastItsNext() async throws {
        let desk = try await deskWithAdded()
        // Since 13 December 10:00 UTC: 17 January 09:00 in Yekaterinburg.
        let moved = ISO8601DateFormatter().date(from: "2027-01-17T04:00:00Z")!
        _ = try await change(desk, .settings(PeriodicSettings(
            rule: "at 09:00 monthly 15", zone: zone.identifier, runner: .command, command: "tool/mail.sh")))
        _ = try await change(desk, .nextOnce(moved, reason: nil))
        XCTAssertEqual(TrackerFormat.parse(read("1-pochta/periodic.md") ?? "").periodicNext, moved)
    }

    func testClosingWaitsForTheRunThenGoesIntoTheArchive() async throws {
        let desk = try await deskWithAdded()
        _ = try await change(desk, .begin(PeriodicBegin(run: run("1-1"), runs: 1, missed: nil), process: nil))
        var index = try await change(desk, .close(.done))
        XCTAssertNotNil(index.item(1), "the run goes on until it is stopped")
        let line = PeriodicRunLine(
            id: "1-1", started: "s", ended: "e", by: .schedule, outcome: .failed, report: "",
            why: "closed by owner")
        let finish = PeriodicFinish(line: line, status: .open, next: nil, nextReason: nil, lapsedShift: false, noted: true)
        index = try await change(desk, .finish(run: "1-1", finish, state: nil, note: nil))
        XCTAssertNil(index.item(1))
        let row = try XCTUnwrap(index.archive?.row(1))
        XCTAssertEqual(row.kind, .periodic)
        XCTAssertEqual(row.status, .done)
        XCTAssertTrue(archivedText(index, 1, "runs.jsonl").contains("closed by owner"))
    }

    // MARK: - Runs for while the owner is away (task 152)

    private func interruptedFinish(then: PeriodicBegin?) -> PeriodicFinish {
        let line = PeriodicRunLine(
            id: "1-1", started: "s", ended: "e", by: .schedule, outcome: .nothing, report: "",
            why: "owner back", interrupted: 1)
        return PeriodicFinish(
            line: line, status: .open, next: nil, nextReason: nil, lapsedShift: false, noted: false, then: then)
    }

    func testAWaitingRunTakesTheNextOffAndAnInterruptionOpensTheNextInTheSameCommit() async throws {
        let desk = try await deskWithAdded()
        _ = try await change(desk, .arm(now))
        _ = try await change(desk, .begin(PeriodicBegin(run: run("1-1", phase: .away), runs: 1, missed: nil), process: nil))
        var doc = TrackerFormat.parse(read("1-pochta/periodic.md") ?? "")
        XCTAssertEqual(doc.periodicRun?.phase, .away)
        XCTAssertNil(doc.periodicNext, "the due moment lives in the run")
        _ = try await change(desk, .begin(PeriodicBegin(run: run("1-1"), runs: 1, missed: nil), process: nil))
        let then = PeriodicBegin(run: run("1-2", phase: .away), runs: 2, missed: nil)
        _ = try await change(desk, .finish(run: "1-1", interruptedFinish(then: then), state: nil, note: nil))
        doc = TrackerFormat.parse(read("1-pochta/periodic.md") ?? "")
        XCTAssertEqual(doc.periodicRun, then.run)
        XCTAssertEqual(doc.periodicRuns, 2)
        XCTAssertNil(doc.periodicNext)
        XCTAssertEqual(PeriodicFormat.runs(in: read("1-pochta/runs.jsonl") ?? "").last?.interrupted, 1)
    }

    func testAPauseDuringTheStopWinsOverTheNextWait() async throws {
        let desk = try await deskWithAdded()
        _ = try await change(desk, .begin(PeriodicBegin(run: run("1-1"), runs: 1, missed: nil), process: nil))
        _ = try await change(desk, .pause)
        let then = PeriodicBegin(run: run("1-2", phase: .away), runs: 2, missed: nil)
        _ = try await change(desk, .finish(run: "1-1", interruptedFinish(then: then), state: nil, note: nil))
        let doc = TrackerFormat.parse(read("1-pochta/periodic.md") ?? "")
        XCTAssertNil(doc.periodicRun)
        XCTAssertEqual(doc.periodicStatus, .paused)
        XCTAssertEqual(doc.periodicRuns, 1)
    }

    func testAPauseOrACloseWhileWaitingWritesNoLine() async throws {
        var desk = try await deskWithAdded()
        _ = try await change(desk, .begin(PeriodicBegin(run: run("1-1", phase: .away), runs: 1, missed: nil), process: nil))
        _ = try await change(desk, .pause)
        var doc = TrackerFormat.parse(read("1-pochta/periodic.md") ?? "")
        XCTAssertNil(doc.periodicRun, "nothing ran")
        XCTAssertEqual(doc.periodicStatus, .paused)
        XCTAssertEqual(read("1-pochta/runs.jsonl"), "")

        try? fm.removeItem(atPath: project)
        try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
        desk = try await deskWithAdded()
        _ = try await change(desk, .begin(PeriodicBegin(run: run("1-1", phase: .away), runs: 1, missed: nil), process: nil))
        let index = try await change(desk, .close(.done))
        XCTAssertNil(index.item(1), "into the archive at once")
        XCTAssertFalse(archivedText(index, 1, "runs.jsonl").contains("closed by owner"))
        XCTAssertNotEqual(archivedText(index, 1, "periodic.md"), "<missing>")
        doc = TrackerFormat.parse(archivedText(index, 1, "periodic.md"))
        XCTAssertNil(doc.periodicRun)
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
            _ = try await change(desk, .begin(PeriodicBegin(run: run(id), runs: 1, missed: nil), process: nil))
            let line = PeriodicRunLine(id: id, started: "s", ended: "e", by: .schedule, outcome: .found, report: id)
            _ = try await change(desk, .finish(
                run: id, PeriodicFinish(line: line, status: .open, next: nil, nextReason: nil, lapsedShift: false, noted: true),
                state: nil, note: nil))
        }
        _ = try await change(desk, .announced(["1-2"]))
        let lines = PeriodicFormat.runs(in: read("1-pochta/runs.jsonl") ?? "")
        XCTAssertEqual(lines.map(\.announced), [false, true])
        let again = try await change(desk, .announced(["1-2"]))
        XCTAssertNotNil(again.item(1))
    }

    func testOneBannerMarksEveryLineUpToItsLatest() async throws {
        let desk = try await deskWithAdded()
        for (id, outcome) in [("1-1", PeriodicOutcome.found), ("1-2", .failed), ("1-3", .failed)] {
            _ = try await change(desk, .begin(PeriodicBegin(run: run(id), runs: 1, missed: nil), process: nil))
            let line = PeriodicRunLine(id: id, started: "s", ended: "e", by: .schedule, outcome: outcome, report: id)
            _ = try await change(desk, .finish(
                run: id, PeriodicFinish(line: line, status: .open, next: nil, nextReason: nil, lapsedShift: false, noted: true),
                state: nil, note: nil))
        }
        _ = try await change(desk, .announced(["1-1"], through: "1-2"))
        let lines = PeriodicFormat.runs(in: read("1-pochta/runs.jsonl") ?? "")
        XCTAssertEqual(lines.map(\.announced), [true, true, false], "1-3 came after the banner")
    }

    func testAPeriodicChangeOfATaskIsRefused() async throws {
        let desk = try await deskWithPeriodic()
        let refused = await refusal { _ = try await desk.apply(.periodic(number: 1, change: .pause)) }
        XCTAssertEqual(refused, .notPeriodic(1))
    }

    private func archivedText(_ index: TrackerIndex, _ number: Int, _ file: String) -> String {
        guard let row = index.archive?.row(number),
            let data = TrackerHistory.show(tracker, revision: row.commit, path: row.path + "/" + file)
        else { return "<missing>" }
        return String(decoding: data, as: UTF8.self)
    }
}
