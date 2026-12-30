import Foundation
import XCTest
@testable import SaqlumeCore

/// The move of routines of a number apart from the tasks (task 426, step 9
/// of the plan, «Переход» of the design): live ones to `routines/<key>`,
/// closed ones into the archive of routines, the tasks their runs added by
/// the key, in one commit; cut short, done again to the same end.
final class RoutineMoveTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.saqlume/tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let now = ISO8601DateFormatter().date(from: "2026-12-13T10:00:00Z")!

    override func setUpWithError() throws {
        try super.setUpWithError()
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        project = testTemporaryRoot + "/rm-" + String(UUID().uuidString.prefix(8).lowercased())
        try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? fm.removeItem(atPath: project)
        super.tearDown()
    }

    private func routine(_ title: String, status: String = "open", run: Bool = false) -> String {
        """
        ---
        title: \(title)
        status: \(status)
        order: 4096
        rule: every 30m
        runner: command
        command: tool/mail.sh
        next: 2026-12-13T15:30:00+05:00
        \(run ? "run: 84-3 schedule 2026-12-13T15:00:00+05:00 2026-12-13T15:00:20+05:00 command 2026-12-13T15:00:20+05:00\n" : "")runs: 3
        created: 2026-12-01T09:00:00+05:00
        ---
        Проверить почту.
        """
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

    @discardableResult
    private func git(_ arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: TrackerHistory.git() ?? "/usr/bin/git")
        process.arguments = ["-C", tracker] + arguments
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        try? process.run()
        process.waitUntilExit()
        return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func commits() -> Int { Int(git(["rev-list", "--count", "HEAD"])) ?? 0 }

    private final class Moved: @unchecked Sendable {
        let lock = NSLock()
        var calls: [(Int, RoutineKey)] = []
    }

    /// The commits of the history before the desk read the tracker again.
    private var commitsBefore = 0

    /// A desk over a tracker a build before task 426 left: task 1, the
    /// [before] folders and files written, and the archive's [rows], given
    /// the commit that holds the snapshot of a closed routine `315-stub`,
    /// committed as that build would have. The desk reads it then, and
    /// prepares it: the move is done ([commitsBefore] the count before).
    private func formerTracker(
        rows: (String) -> [String] = { _ in [] },
        before: (String) -> Void = { _ in },
        moved: (@Sendable (String, Int, RoutineKey) -> Void)? = nil
    ) async throws -> TrackerDesk {
        let now = self.now
        let desk = TrackerDesk(project: project, clock: { now }, zone: zone, moveRoutineCache: moved)
        _ = try await desk.apply(.create)
        _ = try await desk.apply(.addTask(epic: nil, title: "Task", body: nil, after: nil))
        write("315-stub/routine.md", routine("Заглушка", status: "done"))
        git(["add", "-A"])
        git(["commit", "-q", "-m", "a routine closed"])
        let snapshot = git(["rev-parse", "HEAD"])
        try fm.removeItem(atPath: tracker + "/315-stub")
        let lines = rows(snapshot)
        if !lines.isEmpty { write("archive.jsonl", lines.joined(separator: "\n") + "\n") }
        before(snapshot)
        git(["add", "-A"])
        git(["commit", "-q", "-m", "as a build before task 426 left it"])
        commitsBefore = commits()
        await desk.rescan()
        await desk.ready()
        return desk
    }

    private func closedRow(_ number: Int, path: String, commit: String) -> String {
        "{\"number\":\(number),\"kind\":\"task\",\"status\":\"done\",\"title\":\"Заглушка\",\"epic\":null,"
            + "\"path\":\"\(path)\",\"created\":null,\"closed\":\"2026-12-02T10:00:00+05:00\","
            + "\"commit\":\"\(commit)\",\"routine_task\":true}"
    }

    private func taskRow(_ number: Int, routine: Int, commit: String) -> String {
        "{\"number\":\(number),\"kind\":\"task\",\"status\":\"done\",\"title\":\"From a run\",\"epic\":null,"
            + "\"path\":\"\(number)-from-a-run\",\"created\":null,\"closed\":null,"
            + "\"commit\":\"\(commit)\",\"routine\":\(routine)}"
    }

    // MARK: - The move

    /// Live, closed, `periodic.md`, the tasks live and archived, an alias:
    /// all of it moves, in one commit of the history.
    func testRoutinesOfANumberMoveApartInOneCommit() async throws {
        let desk = try await formerTracker(
            rows: { [self.closedRow(315, path: "315-stub", commit: $0), self.taskRow(2, routine: 84, commit: $0)] },
            before: { _ in
                self.write("84-mail/routine.md", self.routine("Почта"))
                self.write("84-mail/runs.jsonl", "")
                self.write("93-pochta/periodic.md", self.routine("Почта ещё"))
                try? self.fm.createSymbolicLink(atPath: self.tracker + "/84-old", withDestinationPath: "84-mail")
                self.write(
                    "1-task/task.md",
                    (self.read("1-task/task.md") ?? "").replacingOccurrences(
                        of: "status: open\n", with: "status: open\nperiodic: 84\n"))
            })
        let before = commitsBefore
        let index = await desk.index()
        XCTAssertNotNil(index.routine(.of("mail")))
        XCTAssertNotNil(index.routine(.of("pochta")))
        XCTAssertTrue(fm.fileExists(atPath: tracker.parentPath + "/routines/pochta/routine.md"), "periodic.md renamed")
        XCTAssertFalse(fm.fileExists(atPath: tracker.parentPath + "/routines/pochta/periodic.md"))
        for gone in ["84-mail", "93-pochta", "84-old"] {
            XCTAssertNil(try? fm.attributesOfItem(atPath: tracker + "/" + gone), gone)
        }
        XCTAssertEqual(index.items.map(\.number), [1])
        let task = TrackerFormat.parse(read("1-task/task.md") ?? "")
        XCTAssertEqual(task.routineOrigin, .of("mail"))
        XCTAssertNil(task.value("periodic"))
        XCTAssertEqual(index.item(1)?.routineOrigin, .of("mail"))
        let closed = try XCTUnwrap(index.routineArchive?.row(.of("stub")))
        XCTAssertEqual(closed.folder, "315-stub")
        XCTAssertEqual(closed.status, .done)
        XCTAssertEqual(index.archive?.rows.map(\.number), [2], "the routine's row out of the tasks' archive")
        XCTAssertEqual(index.archive?.row(2)?.routine, .of("mail"))
        XCTAssertNil(index.archive?.row(2)?.formerOrigin)
        XCTAssertEqual(commits(), before + 1, "one commit")
        XCTAssertEqual(git(["log", "-1", "--format=%s"]), TrackerDesk.routinesMovedApart)
        XCTAssertEqual(git(["status", "--porcelain"]), "", "nothing left out of it")
        let moved = await desk.movedRoutines
        XCTAssertEqual(moved, [84: .of("mail"), 93: .of("pochta"), 315: .of("stub")], "for the window's snapshot")

        // Done: the next preparation moves nothing.
        await desk.ready()
        XCTAssertEqual(commits(), before + 1)
    }

    /// A key taken by a live routine, a closed one or one before it in the
    /// plan takes `-2`; a number no routine has is dropped from its task.
    func testATakenKeyTakesASuffixAndANumberOfNoRoutineGoes() async throws {
        let desk = try await formerTracker(
            rows: { [self.closedRow(90, path: "90-mail", commit: $0)] },
            before: { _ in
                self.write("routines/mail/routine.md", self.routine("Почта"))
                self.write("84-mail/routine.md", self.routine("Почта"))
                self.write(
                    "1-task/task.md",
                    (self.read("1-task/task.md") ?? "").replacingOccurrences(
                        of: "status: open\n", with: "status: open\nroutine: 999\n"))
            })
        let plan = await desk.routineMovePlan()
        XCTAssertEqual(plan, [], "all of it moved")
        let index = await desk.index()
        XCTAssertNotNil(index.routine(.of("mail-2")))
        XCTAssertNotNil(index.routineArchive?.row(.of("mail-3")))
        let task = TrackerFormat.parse(read("1-task/task.md") ?? "")
        XCTAssertNil(task.value("routine"), "no routine of that number: the mark goes")
    }

    /// Cut short after the archive of routines was written and before the
    /// archive of tasks lost the row: the row keeps the key it has there,
    /// and is not written twice.
    func testAMoveCutShortAfterTheFirstWriteEndsTheSame() async throws {
        let desk = try await formerTracker(
            rows: { [self.closedRow(315, path: "315-stub", commit: $0), self.taskRow(2, routine: 315, commit: $0)] },
            before: { commit in
                // The first write as a move cut short left it: the row by
                // another key than its slug would give, as one taken then.
                self.write(
                    "routines/archive.jsonl",
                    "{\"key\":\"stub-2\",\"title\":\"Заглушка\",\"status\":\"done\",\"created\":null,"
                        + "\"closed\":\"2026-12-02T10:00:00+05:00\",\"commit\":\"\(commit)\",\"path\":\"315-stub\"}\n")
            })
        let index = await desk.index()
        XCTAssertEqual(index.routineArchive?.rows.map(\.key.value), ["stub-2"])
        XCTAssertEqual(index.archive?.rows.map(\.number), [2])
        XCTAssertEqual(index.archive?.row(2)?.routine, .of("stub-2"), "the task names the key the row has")
    }

    /// Cut short after the tasks named the key and before the folder
    /// moved: the plan gives the same key, and the task keeps it.
    func testAMoveCutShortBeforeTheFoldersEndsTheSame() async throws {
        let desk = try await formerTracker(before: { _ in
            self.write("84-mail/routine.md", self.routine("Почта"))
            self.write(
                "1-task/task.md",
                (self.read("1-task/task.md") ?? "").replacingOccurrences(
                    of: "status: open\n", with: "status: open\nroutine: mail\n"))
        })
        let index = await desk.index()
        XCTAssertNotNil(index.routine(.of("mail")))
        XCTAssertEqual(index.item(1)?.routineOrigin, .of("mail"))
    }

    /// While the folder and its link swap places, the old path a command
    /// was told reads the routine's file every time (Д35).
    func testTheOldPathReadsWhileTheFolderSwaps() async throws {
        // Its calls: the reader's misses, then the test's stop.
        let stop = Moved()
        let missed = Moved()
        let reader = Thread { [tracker] in
            while stop.lock.withLock({ stop.calls.isEmpty }) {
                if access(tracker + "/84-mail/routine.md", R_OK) != 0 {
                    missed.lock.withLock { missed.calls.append((0, .of("missed"))) }
                }
            }
        }
        _ = try await formerTracker(before: { _ in
            self.write("84-mail/routine.md", self.routine("Почта", run: true))
            reader.start()
        })
        stop.lock.withLock { stop.calls.append((0, .of("stop"))) }
        while reader.isExecuting { usleep(1000) }
        XCTAssertEqual(missed.lock.withLock { missed.calls.count }, 0)
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: tracker + "/84-mail"), "../routines/mail")
    }

    /// A command going was told the folder's old path: the folder and a link
    /// there swap places, the old path never empty; the link goes once the
    /// run is over.
    func testACommandGoingKeepsItsOldPathTillItsRunEnds() async throws {
        let desk = try await formerTracker(before: { _ in
            self.write("84-mail/routine.md", self.routine("Почта", run: true))
        })

        let link = tracker + "/84-mail"
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: link), "../routines/mail")
        XCTAssertTrue(fm.fileExists(atPath: link + "/routine.md"), "the old path reads the folder")
        let index = await desk.index()
        XCTAssertNotNil(index.routine(.of("mail")), "no alias makes it a task")
        XCTAssertEqual(index.items.map(\.number), [1])

        // The run over: the next preparation takes the link away.
        write("routines/mail/routine.md", routine("Почта"))
        await desk.rescan()
        await desk.ready()
        XCTAssertNil(try? fm.attributesOfItem(atPath: link))
        XCTAssertEqual(git(["log", "-1", "--format=%s"]), TrackerDesk.routineSwapLinksDropped)
    }

    /// A swap cut short left a dangling link at the new place: the move done
    /// again takes it away first.
    func testADanglingLinkOfASwapCutShortGoes() async throws {
        let desk = try await formerTracker(before: { _ in
            self.write("84-mail/routine.md", self.routine("Почта", run: true))
            try? self.fm.createDirectory(atPath: self.tracker.parentPath + "/routines", withIntermediateDirectories: true)
            try? self.fm.createSymbolicLink(
                atPath: self.tracker.parentPath + "/routines/mail", withDestinationPath: "../routines/mail")
        })

        var info = stat()
        XCTAssertEqual(lstat(tracker.parentPath + "/routines/mail", &info), 0)
        XCTAssertEqual(info.st_mode & S_IFMT, S_IFDIR, "the folder, not the link")
        let index = await desk.index()
        XCTAssertNotNil(index.routine(.of("mail")))
    }

    /// What the helper keeps by the number is moved for every routine of the
    /// plan, live or closed.
    func testWhatTheHelperKeepsMovesToTheKey() async throws {
        let calls = Moved()
        let desk = try await formerTracker(
            rows: { [self.closedRow(315, path: "315-stub", commit: $0)] },
            before: { _ in self.write("84-mail/routine.md", self.routine("Почта")) },
            moved: { project, number, key in
                calls.lock.withLock { calls.calls.append((number, key)) }
                XCTAssertFalse(project.isEmpty)
            })
        _ = desk

        let made = calls.lock.withLock { calls.calls }
        XCTAssertEqual(made.map(\.0), [84, 315])
        XCTAssertEqual(made.map(\.1.value), ["mail", "stub"])
    }

    // MARK: - The helper's cache

    func testAPrintMovesFromTheNumberToTheKey() throws {
        let folder = testTemporaryRoot + "/rp-" + String(UUID().uuidString.prefix(8).lowercased())
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: folder) }
        let url = URL(fileURLWithPath: folder + "/routine-prints.json")
        try JSONEncoder().encode(["/p#84": RoutinePrints.digest("tool/mail.sh"), "/p#7": RoutinePrints.awaiting])
            .write(to: url)
        let prints = RoutinePrints(url: url)
        prints.move(project: "/p", number: 84, to: .of("mail"))
        prints.move(project: "/p", number: 7, to: .of("tools"))
        prints.move(project: "/p", number: 5, to: .of("none"))
        XCTAssertTrue(prints.matches(project: "/p", routineKey: .of("mail"), print: "tool/mail.sh"))
        XCTAssertTrue(prints.awaitsAllow(project: "/p", routineKey: .of("tools")), "an awaited Allow stays awaited")
        let kept = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: url))
        XCTAssertEqual(Set(kept.keys), ["/p@mail", "/p@tools"])
        XCTAssertTrue(RoutinePrints(url: url).matches(project: "/p", routineKey: .of("mail"), print: "tool/mail.sh"))
    }

    func testTheLogsMoveToTheKeyWithALinkTillNoRunGoes() throws {
        let root = testTemporaryRoot + "/rl-" + String(UUID().uuidString.prefix(8).lowercased())
        defer { try? fm.removeItem(atPath: root) }
        let runner = RoutineCommandRunner(root: root, path: TerminalPath(shell: "/bin/sh", patience: 1) { _, _, _ in nil })
        let numbered = runner.folder(project: "/p", owner: "84")
        try fm.createDirectory(atPath: numbered + "/" + RoutineRunFolder.prefix + "84-3", withIntermediateDirectories: true)
        try Data("log".utf8).write(to: URL(fileURLWithPath: numbered + "/84-2.log"))

        RoutineCommandRunner.moveNumbered(root: root, project: "/p", number: 84, key: .of("mail"))
        RoutineCommandRunner.moveNumbered(root: root, project: "/p", number: 84, key: .of("mail"))

        let keyed = runner.folder(project: "/p", owner: "mail")
        XCTAssertTrue(fm.fileExists(atPath: keyed + "/84-2.log"))
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: numbered), "mail")
        XCTAssertTrue(fm.fileExists(atPath: numbered + "/" + RoutineRunFolder.prefix + "84-3"), "the old path holds")
        runner.prune(project: "/p", owner: "mail")
        XCTAssertNotNil(try? fm.destinationOfSymbolicLink(atPath: numbered), "a run goes in it: the link stays")
        try fm.removeItem(atPath: keyed + "/" + RoutineRunFolder.prefix + "84-3")
        runner.prune(project: "/p", owner: "mail")
        XCTAssertNil(try? fm.destinationOfSymbolicLink(atPath: numbered), "no run: the link goes")
    }

    /// The snapshot tells the window the routines moved, number to key, and
    /// says nothing of a tracker that moved none.
    func testTheSnapshotCarriesTheRoutinesMoved() throws {
        let moved = try ProtocolCodec.encodeDomain(
            SnapshotTracker(project: "/p", revision: 3, movedRoutines: ["319": "whats-new"]))
        XCTAssertEqual(moved["moved_routines"], .object(["319": .string("whats-new")]))
        let none = try ProtocolCodec.encodeDomain(SnapshotTracker(project: "/p", revision: 3))
        XCTAssertNil(none["moved_routines"])
    }
}
