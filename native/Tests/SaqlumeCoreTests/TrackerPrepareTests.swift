import Foundation
import XCTest

@testable import SaqlumeCore

/// Every tracker is readied before it is read or changed: its history in a
/// git of its own, `.last-number`, and `archive.jsonl`. Numbers come from
/// `.last-number` alone.
final class TrackerPrepareTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.saqlume/tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let now = ISO8601DateFormatter().date(from: "2026-11-30T10:00:00Z")!
    private var locate: (@Sendable () -> String?)?

    override func setUpWithError() throws {
        try super.setUpWithError()
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        project = testTemporaryRoot + "/df-" + String(UUID().uuidString.prefix(8).lowercased())
        try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
        locate = TrackerHistory.locate
    }

    override func tearDown() {
        if let locate {
            TrackerHistory.locate = locate
            TrackerHistory.foundGit.withLock { $0 = nil }
        }
        try? fm.removeItem(atPath: project)
        super.tearDown()
    }

    // MARK: Helpers

    private func makeDesk() -> TrackerDesk {
        let now = self.now
        return TrackerDesk(project: project, clock: { now }, zone: zone)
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

    private func task(_ title: String, status: String = "open") -> String {
        "---\ntitle: \(title)\nstatus: \(status)\norder: 1024\n---\n"
    }

    /// Git run by the test itself in `folder`, with none of the process's
    /// `GIT_*`; `tracker` names the tracker's own repository outright.
    @discardableResult
    private func git(_ arguments: [String], in folder: String? = nil) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: TrackerHistory.git()!)
        let own = folder == nil ? ["--git-dir=\(history(tracker))/.git", "--work-tree=\(history(tracker))"] : []
        process.arguments =
            own + ["-c", "user.name=Test", "-c", "user.email=test@localhost"] + arguments
        process.currentDirectoryURL = URL(fileURLWithPath: folder ?? tracker)
        process.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return (-1, "") }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (
            process.terminationStatus,
            String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private func lines(_ arguments: [String]) -> [String] {
        git(arguments).output.split(separator: "\n").map(String.init)
    }

    private func refusal(_ body: () async throws -> TrackerIndex) async -> TrackerRefusal? {
        do {
            _ = try await body()
            return nil
        } catch {
            return error as? TrackerRefusal
        }
    }

    private func addTask(_ desk: TrackerDesk, _ title: String) async throws -> TrackerIndex {
        try await desk.apply(.addTask(epic: nil, title: title, body: nil, after: nil))
    }

    private static let hash = String(repeating: "a", count: 40)

    private static func row(_ number: Int, _ title: String) -> String {
        "{\"number\":\(number),\"kind\":\"task\",\"status\":\"done\",\"title\":\"\(title)\","
            + "\"epic\":null,\"release\":null,\"path\":\"\(number)-x\",\"created\":null,\"closed\":null,"
            + "\"commit\":\"\(hash)\"}\n"
    }

    // MARK: Cases

    func testCreateStartsHistoryWithNumberAndIndex() async throws {
        let desk = makeDesk()

        let index = try await desk.apply(.create)

        XCTAssertEqual(lines(["ls-tree", "-r", "--name-only", "HEAD"]), [".last-number", "archive.jsonl", "notes.md"])
        XCTAssertEqual(git(["rev-list", "--count", "HEAD"]).output, "1")
        XCTAssertEqual(read(".last-number"), "0\n")
        XCTAssertEqual(read("archive.jsonl"), "")
        XCTAssertEqual(read("notes.md"), "")
        XCTAssertEqual(git(["status", "--porcelain"]).output, "")
        XCTAssertEqual(index.git, .ok)
        XCTAssertEqual(index.lastNumber, 0)
        XCTAssertEqual(index.nextNumber(), 1)
        XCTAssertEqual(index.archive, TrackerArchive(rows: []))
        XCTAssertTrue(index.archiveWritable)
    }

    func testCreateWithoutGitMakesNoFolder() async throws {
        TrackerHistory.locate = { nil }
        TrackerHistory.foundGit.withLock { $0 = nil }
        let desk = makeDesk()

        let refused = await refusal { try await desk.apply(.create) }

        XCTAssertEqual(refused, .noGit)
        XCTAssertFalse(fm.fileExists(atPath: tracker))
        let index = await desk.listing().index
        XCTAssertEqual(index.git, .missing)
        XCTAssertFalse(index.exists)
    }

    /// A tracker whose git went away is still read, and says so; nothing
    /// changes it until git is back.
    func testMissingGitRefusesChangesAndKeepsTheList() async throws {
        let desk = makeDesk()
        _ = try await desk.apply(.create)
        _ = try await addTask(desk, "First")
        TrackerHistory.locate = { nil }
        TrackerHistory.foundGit.withLock { $0 = nil }

        let index = await desk.listing().index
        let refused = await refusal { try await self.addTask(desk, "Second") }

        XCTAssertEqual(index.git, .missing)
        XCTAssertEqual(index.items.map(\.number), [1])
        XCTAssertEqual(refused, .noGit)
        XCTAssertEqual(read(".last-number"), "1\n")
    }

    func testOldTrackerGetsHistoryAndNumberFromFolders() async throws {
        write("notes.md", "")
        write("3-a/task.md", task("A"))
        write("7-y/task.md", task("Y"))
        try fm.createSymbolicLink(atPath: tracker + "/9-x", withDestinationPath: "7-y")
        let desk = makeDesk()

        let index = await desk.listing().index

        XCTAssertEqual(read(".last-number"), "9\n")
        XCTAssertEqual(read("archive.jsonl"), "")
        XCTAssertEqual(index.lastNumber, 9)
        XCTAssertEqual(index.nextNumber(), 10)
        XCTAssertEqual(index.archive, TrackerArchive(rows: []))
        // The number is in the first commit, before anything else.
        XCTAssertEqual(lines(["log", "--format=%s"]), ["Start the tracker's history"])
        XCTAssertEqual(git(["show", "HEAD:tracker/.last-number"]).output, "9")
        XCTAssertEqual(git(["status", "--porcelain"]).output, "")

        let added = try await addTask(desk, "Next")
        XCTAssertNotNil(added.item(10))
        XCTAssertEqual(read(".last-number"), "10\n")
    }

    /// A folder made by hand gives no number: only the file does.
    func testNumberComesOnlyFromLastNumber() async throws {
        let desk = makeDesk()
        _ = try await desk.apply(.create)
        write(".last-number", "20\n")
        write("25-x/task.md", task("By hand"))

        let index = try await addTask(desk, "Next")

        XCTAssertNotNil(index.item(21))
        XCTAssertEqual(read(".last-number"), "21\n")
        XCTAssertEqual(index.nextNumber(), 22)
    }

    func testLostLastNumberComesFromHistory() async throws {
        let desk = makeDesk()
        _ = try await desk.apply(.create)
        _ = try await addTask(desk, "First")
        _ = try await addTask(desk, "Second")
        try fm.removeItem(atPath: tracker + "/.last-number")

        await desk.rescan()

        XCTAssertEqual(read(".last-number"), "2\n")
        XCTAssertEqual(git(["status", "--porcelain"]).output, "")
        let index = try await addTask(desk, "Third")
        XCTAssertNotNil(index.item(3))
        XCTAssertEqual(read(".last-number"), "3\n")
    }

    /// A history the previous version started never had `.last-number`
    /// when nothing was removed: the live folders prove the number.
    func testAHistoryWithoutTheNumberTakesItFromTheFolders() async throws {
        write("notes.md", "")
        write("3-a/task.md", task("A"))
        write("5-b/task.md", task("B"))
        XCTAssertEqual(git(["init", "-q"]).status, 0)
        XCTAssertEqual(git(["add", "-A"]).status, 0)
        XCTAssertEqual(git(["commit", "-q", "-m", "Tracker history begins"]).status, 0)

        let desk = makeDesk()
        let index = await desk.listing().index

        XCTAssertEqual(index.lastNumber, 5)
        XCTAssertEqual(read(".last-number"), "5\n")
        XCTAssertEqual(git(["show", "HEAD:tracker/.last-number"]).output, "5")
        XCTAssertEqual(git(["status", "--porcelain"]).output, "")
        let added = try await addTask(desk, "Next")
        XCTAssertNotNil(added.item(6))
        XCTAssertEqual(read(".last-number"), "6\n")
    }

    /// The design's sources for a lost number: `HEAD`, the index's rows and
    /// the live folders. Here the index's row is the highest.
    func testAHistoryWithoutTheNumberTakesItFromTheIndex() async throws {
        write("notes.md", "")
        write("3-a/task.md", task("A"))
        write("archive.jsonl", Self.row(8, "Gone"))
        XCTAssertEqual(git(["init", "-q"]).status, 0)
        XCTAssertEqual(git(["add", "-A"]).status, 0)
        XCTAssertEqual(git(["commit", "-q", "-m", "Tracker history begins"]).status, 0)

        let index = await makeDesk().listing().index

        XCTAssertEqual(index.archive?.rows.map(\.number), [8])
        XCTAssertEqual(index.lastNumber, 8)
        XCTAssertEqual(read(".last-number"), "8\n")
        XCTAssertEqual(git(["status", "--porcelain"]).output, "")
    }

    /// The previous version wrote `.last-number` only when it removed an
    /// item; tasks made later never raised it. An old tracker with a
    /// history and such a file takes the highest number on its first
    /// preparation, in the commit that starts its index.
    func testAStaleNumberInAnOldHistoryIsRaised() async throws {
        write("notes.md", "")
        write(".last-number", "5\n")
        write("3-a/task.md", task("A"))
        write("7-b/task.md", task("B"))
        write("9-c/task.md", task("C"))
        XCTAssertEqual(git(["init", "-q"]).status, 0)
        XCTAssertEqual(git(["add", "-A"]).status, 0)
        XCTAssertEqual(git(["commit", "-q", "-m", "Tracker history begins"]).status, 0)

        let desk = makeDesk()
        let index = await desk.listing().index

        XCTAssertEqual(index.lastNumber, 9)
        XCTAssertEqual(index.nextNumber(), 10)
        XCTAssertEqual(read(".last-number"), "9\n")
        XCTAssertEqual(git(["show", "HEAD:tracker/.last-number"]).output, "9")
        XCTAssertEqual(lines(["log", "-1", "--format=%s"]), ["Start the archive index"])
        XCTAssertEqual(git(["status", "--porcelain"]).output, "")
        let added = try await addTask(desk, "Next")
        XCTAssertNotNil(added.item(10))
        XCTAssertEqual(read(".last-number"), "10\n")
    }

    /// A number a live folder, a link or an index row already has is never
    /// given again, whatever `.last-number` says.
    func testANumberAlreadyTakenIsRefused() async throws {
        let desk = makeDesk()
        _ = try await desk.apply(.create)
        write("3-a/task.md", task("A"))
        try fm.createSymbolicLink(atPath: tracker + "/5-old", withDestinationPath: "3-a")
        XCTAssertEqual(git(["add", "-A"]).status, 0)
        XCTAssertEqual(git(["commit", "-q", "-m", "By hand"]).status, 0)

        for (last, taken) in [(4, 5), (2, 3)] {
            write(".last-number", "\(last)\n")
            await desk.rescan()
            let refused = await refusal { try await self.addTask(desk, "Next") }
            XCTAssertEqual(refused, .numberUnknown, "next number \(taken)")
            XCTAssertNil(read("\(taken)-next/task.md"))
        }

        write("archive.jsonl", Self.row(7, "Gone"))
        write(".last-number", "6\n")
        XCTAssertEqual(git(["add", "-A"]).status, 0)
        XCTAssertEqual(git(["commit", "-q", "-m", "By hand"]).status, 0)
        await desk.rescan()
        let refused = await refusal { try await desk.apply(.addEpic(title: "E", body: nil, after: nil)) }
        XCTAssertEqual(refused, .numberUnknown, "next number 7")

        write(".last-number", "7\n")
        await desk.rescan()
        let index = try await addTask(desk, "Next")
        XCTAssertNotNil(index.item(8))
    }

    func testTrackedByProjectGitIsNotStarted() async throws {
        XCTAssertEqual(git(["init", "-q"], in: project).status, 0)
        write("notes.md", "")
        write("1-a/task.md", task("A"))
        XCTAssertEqual(git(["add", ".saqlume/tracker"], in: project).status, 0)
        let desk = makeDesk()

        let index = await desk.listing().index
        let refused = await refusal { try await self.addTask(desk, "B") }

        XCTAssertEqual(index.git, .inProjectGit)
        XCTAssertEqual(index.items.map(\.number), [1])
        XCTAssertEqual(refused, .inProjectGit)
        XCTAssertFalse(fm.fileExists(atPath: tracker.parentPath + "/.git"))
        XCTAssertNil(read(".last-number"))
        XCTAssertNil(read("archive.jsonl"))
    }

    /// A project git that does not track `.saqlume/tracker` leaves it alone.
    func testUntrackedInProjectGitIsStarted() async throws {
        XCTAssertEqual(git(["init", "-q"], in: project).status, 0)
        write("notes.md", "")

        let index = await makeDesk().listing().index

        XCTAssertEqual(index.git, .ok)
        XCTAssertTrue(TrackerHistory.hasCommits(tracker))
    }

    /// A project's `git add -A` takes the tracker's own repository as a
    /// gitlink: no file of `.saqlume` is tracked, and a desk started anew,
    /// as after the helper's restart, goes on working.
    func testAGitlinkInTheProjectsGitIsNotTracking() async throws {
        _ = try await makeDesk().apply(.create)
        XCTAssertEqual(git(["init", "-q"], in: project).status, 0)
        XCTAssertEqual(git(["add", "-A"], in: project).status, 0)
        XCTAssertTrue(git(["ls-files", "-s", "--", ".saqlume"], in: project).output.hasPrefix("160000 "))
        let desk = makeDesk()

        let index = await desk.listing().index
        let added = try await addTask(desk, "First")

        XCTAssertEqual(index.git, .ok)
        XCTAssertNotNil(added.item(1))
        XCTAssertEqual(lines(["log", "-1", "--format=%s"]), ["Add task: First"])
    }

    /// Untracking `.saqlume/tracker` in the project's git is seen at the next
    /// reading, without a restart.
    func testUntrackingTheTrackerIsSeenAtOnce() async throws {
        XCTAssertEqual(git(["init", "-q"], in: project).status, 0)
        write("notes.md", "")
        write("1-a/task.md", task("A"))
        XCTAssertEqual(git(["add", ".saqlume/tracker"], in: project).status, 0)
        let desk = makeDesk()
        let before = await desk.listing().index
        XCTAssertEqual(before.git, .inProjectGit)

        XCTAssertEqual(git(["rm", "-r", "-q", "--cached", ".saqlume/tracker"], in: project).status, 0)
        let after = await desk.listing().index

        XCTAssertEqual(after.git, .ok)
        XCTAssertTrue(TrackerHistory.hasCommits(tracker))
        XCTAssertEqual(after.lastNumber, 1)
        let added = try await addTask(desk, "B")
        XCTAssertNotNil(added.item(2))
    }

    /// A tracker whose own `.git` went away gets its history again, though
    /// the desk had readied it before.
    func testALostHistoryIsStartedAgain() async throws {
        let desk = makeDesk()
        _ = try await desk.apply(.create)
        _ = try await addTask(desk, "First")
        try fm.removeItem(atPath: tracker.parentPath + "/.git")

        let index = await desk.listing().index

        XCTAssertEqual(index.git, .ok)
        XCTAssertTrue(TrackerHistory.hasCommits(tracker))
        XCTAssertEqual(git(["status", "--porcelain"]).output, "")
        let added = try await addTask(desk, "Second")
        XCTAssertNotNil(added.item(2))
        XCTAssertEqual(lines(["log", "-1", "--format=%s"]), ["Add task: Second"])
    }

    /// `create` whose git fails after the folder is made takes the folder
    /// away and says git's reason.
    func testCreateThatFailsInGitLeavesNoFolder() async throws {
        TrackerHistory.locate = { "/usr/bin/false" }
        TrackerHistory.foundGit.withLock { $0 = nil }
        let desk = makeDesk()

        let refused = await refusal { try await desk.apply(.create) }

        guard case let .gitFailed(reason)? = refused else {
            return XCTFail("\(String(describing: refused))")
        }
        XCTAssertFalse(reason.isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: tracker))
    }

    func testBrokenIndexRecoversFromHead() async throws {
        let desk = makeDesk()
        _ = try await desk.apply(.create)
        write("archive.jsonl", Self.row(4, "Old"))
        write(".last-number", "4\n")
        _ = try TrackerHistory.commit(tracker, message: "An archived task")
        write("archive.jsonl", "{\"number\":")

        let index = await makeDesk().listing().index

        XCTAssertEqual(read("archive.jsonl"), Self.row(4, "Old"))
        XCTAssertEqual(index.archive?.row(4)?.title, "Old")
        XCTAssertTrue(index.archiveWritable)
        // `HEAD`'s version back on the disk: nothing new to commit.
        XCTAssertEqual(lines(["log", "-1", "--format=%s"]), ["An archived task"])
        XCTAssertEqual(git(["status", "--porcelain"]).output, "")
    }

    /// A broken index committed is passed over for the last good one.
    func testBrokenIndexRecoversFromAnEarlierVersion() async throws {
        let desk = makeDesk()
        _ = try await desk.apply(.create)
        write("archive.jsonl", Self.row(4, "Old"))
        _ = try TrackerHistory.commit(tracker, message: "An archived task")
        write("archive.jsonl", "not json\n")
        _ = try TrackerHistory.commit(tracker, message: "A broken index")

        let index = await makeDesk().listing().index

        XCTAssertEqual(read("archive.jsonl"), Self.row(4, "Old"))
        XCTAssertEqual(index.archive?.rows.map(\.number), [4])
        XCTAssertTrue(index.archiveWritable)
    }

    /// An index lost from the disk, whose history knew it, comes back.
    func testLostIndexComesBackFromHistory() async throws {
        let desk = makeDesk()
        _ = try await desk.apply(.create)
        write("archive.jsonl", Self.row(4, "Old"))
        _ = try TrackerHistory.commit(tracker, message: "An archived task")
        try fm.removeItem(atPath: tracker + "/archive.jsonl")

        await desk.rescan()

        XCTAssertEqual(read("archive.jsonl"), Self.row(4, "Old"))
        let index = await desk.index()
        XCTAssertEqual(index.archive?.rows.map(\.number), [4])
    }

    /// The index is kept in memory and read again when the file changes.
    func testIndexIsReadAgainWhenItsFileChanges() async throws {
        let desk = makeDesk()
        _ = try await desk.apply(.create)
        write("archive.jsonl", Self.row(4, "Old") + Self.row(5, "Older"))

        await desk.rescan()

        let index = await desk.index()
        XCTAssertEqual(index.archive?.rows.map(\.number), [4, 5])
    }

    func testBrokenIndexWithoutGoodVersionRefusesArchiving() async throws {
        write("notes.md", "")
        write("1-a/task.md", task("A", status: "review"))
        write("2-b/task.md", task("B"))
        write("archive.jsonl", "broken\n")
        let desk = makeDesk()

        let index = await desk.listing().index
        let closing = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }
        let dropping = await refusal { try await desk.apply(.setStatus(number: 2, status: .dropped)) }
        let commented = try await desk.apply(.comment(number: 1, text: "Fine.", images: []))
        let added = try await addTask(desk, "C")

        XCTAssertNil(index.archive)
        XCTAssertFalse(index.archiveWritable)
        XCTAssertEqual(closing, .archiveBroken)
        XCTAssertEqual(dropping, .archiveBroken)
        XCTAssertEqual(commented.item(1)?.status, .review)
        XCTAssertNotNil(added.item(3))
        // What was read wrong is not written over.
        XCTAssertEqual(read("archive.jsonl"), "broken\n")
    }

    /// Every one that gives out a number writes it to `.last-number`, in
    /// the commit of the change.
    func testEveryNumberGiverWritesLastNumber() async throws {
        let desk = makeDesk()
        _ = try await desk.apply(.create)
        func committed() -> [String] {
            lines(["show", "--name-only", "--relative", "--format=", "HEAD"])
        }

        _ = try await addTask(desk, "Task")
        XCTAssertEqual(read(".last-number"), "1\n")
        XCTAssertEqual(committed(), [".last-number", "1-task/task.md"])

        _ = try await desk.apply(.addEpic(title: "Epic", after: nil))
        XCTAssertEqual(read(".last-number"), "2\n")
        XCTAssertEqual(committed(), [".last-number", "2-epic/epic.md"])

        let agent = TrackerAgent(holder: "claude abc", author: "session abc")
        _ = try await desk.apply(
            .agentAddTask(epic: 2, title: "Agents", body: nil, slug: nil, by: agent))
        XCTAssertEqual(read(".last-number"), "3\n")
        XCTAssertEqual(committed(), [".last-number", "2-epic/3-agents/task.md"])

        let index = try await desk.apply(
            .importTodo(
                epics: [],
                tasks: [
                    TrackerImportTask(title: "One", body: nil), TrackerImportTask(title: "Two", body: nil),
                ]))
        XCTAssertEqual(read(".last-number"), "5\n")
        XCTAssertEqual(committed(), [".last-number", "4-one/task.md", "5-two/task.md"])
        XCTAssertEqual(index.lastNumber, 5)
        XCTAssertEqual(git(["status", "--porcelain"]).output, "")
    }

    /// A change whose commit git refuses is refused with git's reason.
    func testRefusedCommitRefusesTheChange() async throws {
        let desk = makeDesk()
        _ = try await desk.apply(.create)
        // A lock git leaves behind stops every commit.
        fm.createFile(atPath: tracker.parentPath + "/.git/index.lock", contents: Data())

        let refused = await refusal { try await self.addTask(desk, "First") }

        guard case .gitFailed? = refused else { return XCTFail("\(String(describing: refused))") }

        // The task git refused is taken back; its number stays given out,
        // skipped, and the next commit holds the second task alone.
        XCTAssertNil(read("1-first/task.md"))
        try fm.removeItem(atPath: tracker.parentPath + "/.git/index.lock")
        let index = try await addTask(desk, "Second")
        XCTAssertNil(index.item(1))
        XCTAssertNotNil(index.item(2))
        XCTAssertEqual(read(".last-number"), "2\n")
        XCTAssertEqual(
            lines(["ls-tree", "-r", "--name-only", "HEAD"]),
            [".last-number", "2-second/task.md", "archive.jsonl", "notes.md"])
        XCTAssertEqual(git(["status", "--porcelain"]).output, "")
    }

    /// Finding 4 of `2026-12-01-tracker-archive-codex-review.md`: an old
    /// history whose `HEAD` keeps the number of an item removed since,
    /// with `.last-number` on disk gone, unreadable or stale. The first
    /// preparation commits the new index, and the deletion or the stale
    /// file with it; the number `HEAD` kept before that still counts.
    func testANumberOnlyHeadKeepsIsNotGivenAgain() async throws {
        for disk in [nil, "not a number\n", "1\n"] {
            try? fm.removeItem(atPath: tracker.parentPath)
            write("notes.md", "")
            write("1-one/task.md", task("One"))
            write("2-two/task.md", task("Two"))
            XCTAssertEqual(git(["init", "-q"]).status, 0)
            XCTAssertEqual(git(["add", "-A"]).status, 0)
            XCTAssertEqual(git(["commit", "-q", "-m", "Tracker history begins"]).status, 0)
            try fm.removeItem(atPath: tracker + "/2-two")
            write(".last-number", "2\n")
            XCTAssertEqual(git(["add", "-A"]).status, 0)
            XCTAssertEqual(git(["commit", "-q", "-m", "Remove task 2"]).status, 0)
            if let disk {
                write(".last-number", disk)
            } else {
                try fm.removeItem(atPath: tracker + "/.last-number")
            }
            let desk = makeDesk()

            let index = await desk.listing().index

            let name = String(describing: disk)
            XCTAssertEqual(index.lastNumber, 2, name)
            XCTAssertEqual(read(".last-number"), "2\n", name)
            XCTAssertEqual(git(["show", "HEAD:tracker/.last-number"]).output, "2", name)
            XCTAssertEqual(git(["status", "--porcelain"]).output, "", name)
            let added = try await addTask(desk, "Different")
            XCTAssertNil(added.item(2), name)
            XCTAssertEqual(added.item(3)?.title, "Different", name)
        }
    }
}
