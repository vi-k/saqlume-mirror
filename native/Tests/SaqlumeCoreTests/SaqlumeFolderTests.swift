import XCTest

@testable import SaqlumeCore

/// The folder `.saqlume` (task 616): one history for the tracker, the
/// routines, `queues.json` and the owner's files.
final class SaqlumeFolderTests: XCTestCase {
    private var project = ""
    private var home: String { project + "/.saqlume" }
    private let fm = FileManager.default
    private let now = ISO8601DateFormatter().date(from: "2026-12-30T10:00:00Z")!
    private let queues = "{\"queues\":[],\"version\":1}\n"

    override func setUpWithError() throws {
        try super.setUpWithError()
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        project = testTemporaryRoot + "/sf-" + String(UUID().uuidString.prefix(8).lowercased())
        try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
    }

    override func tearDown() {
        chmod(home, 0o755)
        try? fm.removeItem(atPath: project)
        super.tearDown()
    }

    private func makeDesk() -> TrackerDesk {
        let now = self.now
        return TrackerDesk(project: project, clock: { now }, zone: TimeZone(identifier: "UTC")!)
    }

    private func read(_ path: String) -> String? {
        try? String(contentsOfFile: home + "/" + path, encoding: .utf8)
    }

    private func write(_ path: String, _ text: String) throws {
        let file = home + "/" + path
        try fm.createDirectory(atPath: file.parentPath, withIntermediateDirectories: true)
        try text.write(toFile: file, atomically: false, encoding: .utf8)
    }

    private func git(_ arguments: [String]) -> String {
        String(decoding: TrackerHistory.run(arguments, root: HistoryRoot(path: home)).output, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func refusal(_ body: () async throws -> TrackerIndex) async -> TrackerRefusal? {
        do {
            _ = try await body()
            return nil
        } catch {
            return error as? TrackerRefusal
        }
    }

    private func add(_ desk: TrackerDesk, _ title: String) async throws {
        _ = try await desk.apply(.addTask(epic: nil, title: title, body: nil, after: nil))
    }

    private func row() throws -> TrackerArchiveRow {
        try XCTUnwrap(TrackerArchive.parse(Data((read("tracker/archive.jsonl") ?? "").utf8))?.rows.first)
    }

    // MARK: Paths

    func testAShortPathGoesIntoTheHistoryAndBack() {
        for (short, path) in [
            ("616-slug", "tracker/616-slug"), ("3-epic/14-name/task.md", "tracker/3-epic/14-name/task.md"),
            ("archive.jsonl", "tracker/archive.jsonl"), (".last-number", "tracker/.last-number"),
            ("types/post.md", "tracker/types/post.md"), ("", "tracker"),
            ("routines", "routines"), ("routines/mail/routine.md", "routines/mail/routine.md"),
            ("routines-old", "tracker/routines-old"),
        ] {
            XCTAssertEqual(SaqlumeFolder.inHistory(short).text, path)
            XCTAssertEqual(SaqlumeFolder.short(HistoryPath(text: path)), short)
        }
        for foreign in ["queues.json", "draft.txt", "tracker-old/a.md", "notes/tracker/a.md", "616-slug"] {
            XCTAssertNil(SaqlumeFolder.short(HistoryPath(text: foreign)), foreign)
        }
        XCTAssertEqual(SaqlumeFolder.path(of: "7-a", in: "/p"), "/p/.saqlume/tracker/7-a")
        XCTAssertEqual(SaqlumeFolder.path(of: "routines/mail", in: "/p"), "/p/.saqlume/routines/mail")
    }

    func testALinkByTheFoldersNameIsNoFolderOfTheProjects() throws {
        let elsewhere = project + "/elsewhere"
        try fm.createDirectory(atPath: elsewhere + "/tracker", withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: home, withDestinationPath: elsewhere)
        XCTAssertFalse(SaqlumeFolder.isThere(project))
        XCTAssertFalse(TrackerScan.scan(project: project).exists)
    }

    // MARK: A file beside the tracker

    /// `queues.json` edited and not committed neither stops a closing nor a
    /// reopening, and is taken along as it is.
    func testATaskClosesAndComesBackBesideAnEditedFile() async throws {
        let desk = makeDesk()
        _ = try await desk.apply(.create)
        try write("queues.json", queues)
        try await add(desk, "One")
        try write("queues.json", queues + "\n")

        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        XCTAssertNil(read("tracker/1-one/task.md"))
        XCTAssertEqual(try row().path.text, "tracker/1-one")
        XCTAssertEqual(try row().folder, "1-one")
        XCTAssertEqual(read("queues.json"), queues + "\n")

        try write("queues.json", queues)
        _ = try await desk.apply(.reopen(number: 1))
        XCTAssertNotNil(read("tracker/1-one/task.md"))
        XCTAssertEqual(read("queues.json"), queues)
        XCTAssertEqual(git(["status", "--porcelain"]), "")
    }

    /// A closing git stopped halfway is finished by the next helper though a
    /// file no part of it waits uncommitted beside it.
    func testAClosingCutShortEndsBesideAnEditedFile() async throws {
        let desk = makeDesk()
        _ = try await desk.apply(.create)
        try write("queues.json", queues)
        try await add(desk, "One")
        let lock = home + "/.git/index.lock"
        await desk.setHooks(
            .init(
                beforeArchiveCommit: { _, _ in _ = FileManager.default.createFile(atPath: lock, contents: nil) },
                leavesCutShort: { _, _ in true }))
        let refused = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }
        guard case .gitFailed = refused else { return XCTFail("\(String(describing: refused))") }
        try fm.removeItem(atPath: lock)
        try write("queues.json", queues + "\n")
        try write("draft.txt", "mine\n")

        let index = await makeDesk().listing().index

        let live = index.item(1) != nil
        let archived = index.archive?.row(1) != nil
        XCTAssertNotEqual(live, archived, "one place, not both and not neither")
        XCTAssertEqual(read("queues.json"), queues + "\n")
        XCTAssertEqual(read("draft.txt"), "mine\n")
        XCTAssertEqual(git(["status", "--porcelain"]), "")
    }

    /// The owner's file alone changed: the history takes it, and the window
    /// has nothing to read anew.
    func testAForeignFileIsCommittedWithNoRevision() async throws {
        let desk = makeDesk()
        _ = try await desk.apply(.create)
        try write("notes/draft.txt", "mine\n")
        let before = await desk.revision

        await desk.rescan()
        XCTAssertNotEqual(git(["status", "--porcelain"]), "", "no reading of the tracker sees it")
        await desk.rescan(foreign: true)

        XCTAssertEqual(git(["show", "HEAD:notes/draft.txt"]), "mine")
        XCTAssertEqual(git(["log", "-1", "--format=%s"]), "Changed outside saqlume")
        let after = await desk.revision
        XCTAssertEqual(after, before)
    }

    // MARK: A history of before the folder

    /// A row of before the move keeps the path of its own commit, where the
    /// tracker was the history's root: it reads, and its task comes back
    /// into `tracker/`.
    func testARowOfBeforeTheMoveReadsAndReopens() async throws {
        let desk = makeDesk()
        _ = try await desk.apply(.create)
        try await add(desk, "One")
        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        let closed = try row()
        // The tracker's folder made a commit's root, as it was.
        let old = git([
            "-c", "user.name=t", "-c", "user.email=t@localhost", "commit-tree", "\(closed.commit):tracker", "-m", "Old",
        ])
        XCTAssertEqual(old.count, 40, old)
        try write(
            "tracker/archive.jsonl",
            (read("tracker/archive.jsonl") ?? "").replacingOccurrences(of: closed.commit, with: old)
                .replacingOccurrences(of: "\"path\":\"tracker/1-one\"", with: "\"path\":\"1-one\""))
        await desk.rescan()

        let row = try row()
        XCTAssertEqual(row.path.text, "1-one")
        XCTAssertEqual(row.folder, "1-one")
        let snapshot = try await TrackerSnapshots(cache: project + "/cache").folder(project: project, row: row)
        XCTAssertTrue(fm.fileExists(atPath: snapshot + "/task.md"), snapshot)

        let index = try await desk.apply(.reopen(number: 1))
        XCTAssertEqual(index.item(1)?.folder, "1-one")
        XCTAssertNotNil(read("tracker/1-one/task.md"))
        XCTAssertNil(read("1-one/task.md"))
        XCTAssertEqual(git(["status", "--porcelain"]), "")
    }

    // MARK: The tracker made

    func testATrackerIsMadeInAHistoryAlreadyBegun() async throws {
        try write("queues.json", queues)
        try TrackerHistory.start(HistoryRoot(path: home))
        try write("draft.txt", "mine\n")

        let index = try await makeDesk().apply(.create)

        XCTAssertTrue(index.exists)
        XCTAssertEqual(
            git(["log", "--format=%s"]).split(separator: "\n").map(String.init),
            ["Start the tracker", TrackerDesk.leftUncommitted, "Start the tracker's history"])
        XCTAssertEqual(read("draft.txt"), "mine\n")
        XCTAssertEqual(git(["status", "--porcelain"]), "")
    }

    /// The tracker thrown away and made again counts from one, with an empty
    /// archive, though the history remembers the first.
    func testATrackerMadeAgainStartsAnew() async throws {
        for restart in [false, true] {
            try? fm.removeItem(atPath: home)
            var desk = makeDesk()
            _ = try await desk.apply(.create)
            try await add(desk, "One")
            try await add(desk, "Two")
            _ = try await desk.apply(.setStatus(number: 1, status: .done))
            try fm.removeItem(atPath: home + "/tracker")
            if restart { desk = makeDesk() }
            await desk.rescan()
            let gone = await desk.index()
            XCTAssertFalse(gone.exists)

            _ = try await desk.apply(.create)
            let index = try await desk.apply(.addTask(epic: nil, title: "New", body: nil, after: nil))

            XCTAssertEqual(index.items.map(\.number), [1], "restart \(restart)")
            XCTAssertEqual(index.archive?.rows, [], "restart \(restart)")
            XCTAssertEqual(git(["status", "--porcelain"]), "")
            let next = await makeDesk().listing().index
            XCTAssertEqual(next.lastNumber, 1, "restart \(restart)")
        }
    }

    /// A start that fails takes away what it made and nothing of the owner's.
    func testAStartThatFailsTakesAwayOnlyWhatItMade() async throws {
        for mine in [false, true] {
            try? fm.removeItem(atPath: home)
            if mine { try write("draft.txt", "mine\n") }
            let desk = makeDesk()
            await desk.setHooks(
                .init(beforeCommit: { [home] _, _ in
                    // Its place taken by a folder, `.last-number` is not written.
                    try? FileManager.default.createDirectory(
                        atPath: home + "/tracker/.last-number/x", withIntermediateDirectories: true)
                }))

            let refused = await refusal { try await desk.apply(.create) }

            XCTAssertNotNil(refused, "mine \(mine)")
            XCTAssertFalse(fm.fileExists(atPath: home + "/tracker"), "mine \(mine)")
            XCTAssertFalse(fm.fileExists(atPath: home + "/.git"), "mine \(mine)")
            XCTAssertEqual(fm.fileExists(atPath: home), mine)
            XCTAssertEqual(read("draft.txt"), mine ? "mine\n" : nil)
        }
    }

    // MARK: Routines without a tracker

    private let mail = RoutineKey.of("mail")

    private func addMail(_ desk: TrackerDesk) async throws -> TrackerIndex {
        try await desk.apply(
            .addRoutine(
                key: "mail", title: "Mail", body: "Check it.",
                settings: RoutineSettings(rule: "every 30m", runner: .command, command: "tool/mail.sh")))
    }

    /// The first routine makes `.saqlume` with its history, and no tracker:
    /// that is the owner's own button. A task is refused there still.
    func testTheFirstRoutineMakesTheFolderAndNoTracker() async throws {
        for mine in [false, true] {
            try? fm.removeItem(atPath: home)
            if mine { try write("draft.txt", "mine\n") }
            let desk = makeDesk()

            let index = try await addMail(desk)

            XCTAssertFalse(index.exists, "mine \(mine)")
            XCTAssertTrue(index.hasHome, "mine \(mine)")
            XCTAssertEqual(index.routines.sorted.map(\.title), ["Mail"])
            XCTAssertFalse(fm.fileExists(atPath: home + "/tracker"), "mine \(mine)")
            XCTAssertEqual(git(["status", "--porcelain"]), "", "mine \(mine)")
            XCTAssertNotNil(
                TrackerHistory.show(
                    HistoryRoot(path: home), revision: "HEAD", path: HistoryPath(text: "routines/mail/routine.md")))
            let refused = await refusal {
                try await desk.apply(.addTask(epic: nil, title: "Task", body: nil, after: nil))
            }
            XCTAssertEqual(refused, .noTracker)
            XCTAssertFalse(fm.fileExists(atPath: home + "/tracker"), "mine \(mine)")
        }
    }

    /// A first routine cut short takes away what it made, whether its file
    /// was not written or git refused it, and nothing of the owner's.
    /// `.saqlume` that is a link to a history of somebody's: neither a first
    /// routine nor the queues go into it.
    func testNothingIsBegunThroughALink() async throws {
        let other = project + "/theirs"
        try fm.createDirectory(atPath: other, withIntermediateDirectories: true)
        for arguments in [["init", "-q"], ["commit", "-q", "--allow-empty", "-m", "theirs"]] {
            let run = TrackerHistory.runInFolder(
                ["-c", "user.name=t", "-c", "user.email=t@localhost"] + arguments, folder: other, seconds: 20)
            XCTAssertEqual(run.status, 0, run.error)
        }
        // Their queues.json is a link too: the refusal writes nothing back.
        let queues = project + "/theirs.json"
        try "{}".write(toFile: queues, atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(atPath: other + "/" + QueueFile.name, withDestinationPath: queues)
        try fm.createSymbolicLink(atPath: home, withDestinationPath: other)
        let desk = makeDesk()
        let refused = await refusal { try await self.addMail(desk) }
        guard case .writeFailed? = refused else { return XCTFail("\(String(describing: refused))") }
        do {
            try await desk.describeQueues(.queue(
                name: "land", QueueFile.Queue(name: "land", places: 1, purpose: "Merges")))
            XCTFail("the queues went through the link")
        } catch let refusal as TrackerRefusal {
            guard case .writeFailed = refusal else { return XCTFail("\(refusal)") }
        }
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: other).sorted(), [".git", QueueFile.name])
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: other + "/" + QueueFile.name), queues)
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: home), other)
    }

    func testAFirstRoutineThatFailsTakesAwayOnlyWhatItMade() async throws {
        for (mine, unwritten) in [(false, true), (true, true), (false, false), (true, false)] {
            let step = "mine \(mine), unwritten \(unwritten)"
            try? fm.removeItem(atPath: home)
            if mine { try write("draft.txt", "mine\n") }
            let desk = makeDesk()
            await desk.setHooks(
                .init(beforeCommit: { [home] _, folder in
                    if unwritten {
                        chmod(home + "/" + folder, 0o555)
                    } else {
                        // Git finds its index locked and refuses the commit.
                        FileManager.default.createFile(atPath: home + "/.git/index.lock", contents: nil)
                    }
                }))

            let refused = await refusal { try await self.addMail(desk) }

            XCTAssertNotNil(refused, step)
            XCTAssertFalse(fm.fileExists(atPath: home + "/.git"), step)
            XCTAssertFalse(fm.fileExists(atPath: home + "/routines/mail/runs.jsonl"), step)
            XCTAssertEqual(fm.fileExists(atPath: home), mine, step)
            XCTAssertEqual(read("draft.txt"), mine ? "mine\n" : nil, step)

            await desk.setHooks(.init())
            let index = try await addMail(desk)
            XCTAssertNotNil(index.routine(mail), step)
            XCTAssertEqual(git(["status", "--porcelain"]), "", step)
        }
    }

    /// A `.saqlume` the owner made for files of their own is left as it is:
    /// nothing of Saqlume's is in it to keep.
    func testAFolderTheOwnerMadeGetsNoHistoryByBeingRead() async throws {
        try write("draft.txt", "mine\n")
        let desk = makeDesk()
        await desk.rescan(foreign: true)
        await desk.ready()
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: home), ["draft.txt"])
    }

    /// Routines a project came with, without a history, get one.
    func testRoutinesFoundWithoutAHistoryGetOne() async throws {
        _ = try await addMail(makeDesk())
        try fm.removeItem(atPath: home + "/.git")
        let desk = makeDesk()
        await desk.ready()
        XCTAssertEqual(git(["status", "--porcelain"]), "")
        XCTAssertNotEqual(git(["ls-files", "routines/mail/routine.md"]), "")
    }

    /// Closed, a routine goes into the archive of routines, and comes back
    /// from it; what a return cut short left goes with the next helper.
    func testARoutineClosesAndComesBackWithoutATracker() async throws {
        let desk = makeDesk()
        _ = try await addMail(desk)
        _ = try await desk.apply(.routine(key: mail, change: .close(.done)))
        await desk.ready()
        var index = await desk.index()
        XCTAssertNil(index.routine(mail))
        XCTAssertNotNil(index.routineArchive?.row(mail))
        XCTAssertFalse(fm.fileExists(atPath: home + "/routines/mail"))

        try write("routines/.reopen-0@mail/routines/mail/routine.md", "cut short")
        let next = makeDesk()
        await next.ready()
        XCTAssertFalse(fm.fileExists(atPath: home + "/routines/.reopen-0@mail"))

        index = try await next.apply(.reopenRoutine(key: mail))
        XCTAssertEqual(index.routine(mail)?.routine?.status, .open)
        XCTAssertNil(index.routineArchive?.row(mail))
        XCTAssertFalse(fm.fileExists(atPath: home + "/tracker"))
        XCTAssertEqual(git(["status", "--porcelain"]), "")
    }

    /// The tracker thrown away, the history has it, and the routines go on:
    /// their feed, their settings, their removal.
    func testRoutinesGoOnOnceTheTrackerIsGone() async throws {
        let desk = makeDesk()
        _ = try await desk.apply(.create)
        try await add(desk, "One")
        _ = try await addMail(desk)
        try fm.removeItem(atPath: home + "/tracker")
        await desk.rescan()
        XCTAssertEqual(git(["log", "-1", "--format=%s"]), "Changed outside saqlume")
        XCTAssertEqual(git(["status", "--porcelain"]), "")

        let session = TrackerAgent(holder: "claude A", author: "session a")
        _ = try await desk.apply(
            .routineFeed(
                key: mail,
                change: .post(number: TrackerDesk.routineFeedNumber, by: session, text: "A letter.", foreign: true)))
        XCTAssertTrue(read("routines/mail/routine.md")?.contains("A letter.") == true)
        _ = try await desk.apply(.routine(key: mail, change: .pause))
        var index = await desk.index()
        XCTAssertEqual(index.routine(mail)?.routine?.status, .paused)
        index = try await desk.apply(.removeRoutine(key: mail))
        XCTAssertNil(index.routine(mail))
        XCTAssertEqual(git(["status", "--porcelain"]), "")
    }

    // MARK: The queues' descriptions

    private func show(_ places: Int = 1) -> QueueFile.Edit {
        .queue(name: "show", QueueFile.Queue(name: "show", places: places, purpose: "for the case"))
    }

    /// The first queue makes `.saqlume` and its history as the first routine
    /// does, each change is a commit, and no tracker is made.
    func testTheQueuesAreKeptInTheHistory() async throws {
        let desk = makeDesk()
        try await desk.describeQueues(show())
        try await desk.describeQueues(show(2))
        try await desk.describeQueues(show(2))
        try await desk.describeQueues(.landing(LandingShape(into: "main", by: .rebase, check: nil)))
        XCTAssertEqual(git(["log", "--format=%s"]).split(separator: "\n").map(String.init), [
            "Set how branches are landed", "Set queue show", "Set queue show", "Start the tracker's history",
        ])
        XCTAssertEqual(git(["status", "--porcelain"]), "")
        XCTAssertFalse(fm.fileExists(atPath: home + "/tracker"))
        guard case let .contents(said) = QueueFile.read(project) else { return XCTFail("unread") }
        XCTAssertEqual(said.queues.map(\.places), [2])
        XCTAssertEqual(said.landing?.into, "main")

        _ = try await desk.apply(.create)
        try await desk.describeQueues(.queue(name: "show", nil))
        XCTAssertEqual(git(["log", "-1", "--format=%s"]), "Remove queue show")
        XCTAssertNotNil(read("queues.json"))
    }

    /// A change git or the disk refuses leaves the file as it was, and one
    /// that does not read is not written over: the owner's queues are in it.
    func testAChangeOfTheQueuesThatFailsChangesNothing() async throws {
        let lock = "/.git/index.lock"
        for mine in [false, true] {
            try? fm.removeItem(atPath: home)
            if mine { try write("draft.txt", "mine\n") }
            let desk = makeDesk()
            try write("queues.json", "{")
            let unread = await failure { try await desk.describeQueues(self.show()) }
            XCTAssertNotNil(unread)
            XCTAssertEqual(read("queues.json"), "{")
            try fm.removeItem(atPath: home + "/queues.json")
            if !mine { try fm.removeItem(atPath: home) }

            try await desk.describeQueues(show())
            fm.createFile(atPath: home + lock, contents: nil)
            let before = read("queues.json")
            let refused = await failure { try await desk.describeQueues(self.show(3)) }
            XCTAssertNotNil(refused)
            XCTAssertEqual(read("queues.json"), before)
            try fm.removeItem(atPath: home + lock)
            try await desk.describeQueues(show(3))
            XCTAssertEqual(git(["status", "--porcelain"]), "")
        }
    }

    private func failure(_ body: () async throws -> Void) async -> (any Error)? {
        do {
            try await body()
            return nil
        } catch {
            return error
        }
    }

    /// `/clear` finds the routine a session runs where there is no tracker,
    /// and nothing to hand on where the session runs none.
    func testANewIdOfASessionIsNamedByTheRoutinesAlone() async throws {
        _ = try await addMail(makeDesk())
        let move = TrackerRekey(from: "claude A", to: "claude C")
        XCTAssertFalse(TrackerDesk.names(move, project: project))
        let text = try XCTUnwrap(read("routines/mail/routine.md"))
        try write("routines/mail/routine.md", text.replacingOccurrences(of: "runs: 0\n", with: "runs: 0\nsession: claude A\n"))
        XCTAssertTrue(TrackerDesk.names(move, project: project))

        let desk = makeDesk()
        _ = try await desk.apply(.rekeyHolders([move]))
        let index = await desk.index()
        XCTAssertEqual(index.routine(mail)?.session, "claude C")
    }
}
