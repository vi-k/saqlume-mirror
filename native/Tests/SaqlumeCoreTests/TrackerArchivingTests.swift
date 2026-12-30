import Foundation
#if canImport(os)
import os
#endif
import XCTest

@testable import SaqlumeCore

/// Runs a hook's body the first time only.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func callAsFunction(_ body: () -> Void) {
        let first = lock.withLock {
            defer { done = true }
            return !done
        }
        if first { body() }
    }
}

/// Writes `text` to `name` in the folder an archiving moved aside in
/// `tracker`, as a writer holding the folder open does: in place, not by
/// its path.
private func writeAside(_ tracker: String, _ name: String, _ text: String) {
    try? text.write(toFile: asideFile(tracker, name), atomically: false, encoding: .utf8)
}

/// A folder's times, kept between two hooks.
private final class Times: @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [timespec] = []

    func keep(_ path: String) {
        var info = stat()
        lstat(path, &info)
        lock.withLock { kept = accessAndModificationTimes(info) }
    }

    func put(_ path: String) {
        var times = lock.withLock { kept }
        utimensat(AT_FDCWD, path, &times, AT_SYMLINK_NOFOLLOW)
    }
}

/// Counts a hook's calls.
private final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func callAsFunction() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}

/// Closing a task or an epic snapshots its folder in the tracker's git,
/// writes its row into `archive.jsonl` and takes the folder away; a closing
/// cut short anywhere is finished, or rolled back and done again, by the
/// next preparation. The number is always in one place.
final class TrackerArchivingTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.saqlume/tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let now = ISO8601DateFormatter().date(from: "2026-11-30T10:00:00Z")!
    private let agent = TrackerAgent(holder: "claude A", author: "session A")

    override func setUpWithError() throws {
        try super.setUpWithError()
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        project = testTemporaryRoot + "/df-" + String(UUID().uuidString.prefix(8).lowercased())
        try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
    }

    override func tearDown() {
        // A file the test made unreadable is still deleted with its folder,
        // but `chmod` first keeps the removal simple everywhere.
        if let paths = fm.enumerator(atPath: project) {
            for case let path as String in paths {
                chmod(project + "/" + path, 0o755)
            }
        }
        try? fm.removeItem(atPath: project)
        super.tearDown()
    }

    // MARK: Helpers

    private func makeDesk() -> TrackerDesk {
        let now = self.now
        return TrackerDesk(project: project, clock: { now }, zone: zone)
    }

    /// The standard workflow with releases switched off: the cases about
    /// numbers and the archive close tasks without gathering them into a
    /// release, which would take a number and a folder of its own. The
    /// releases have their own cases in TrackerReleasesTests.
    private static let noReleases: TrackerWorkflowChoice = {
        let text = TrackerWorkflowStandard.copyText(.en)
            .replacingOccurrences(of: "{releases: accumulate}", with: "{releases: none}")
        guard case let .success(parsed) = TrackerWorkflow.parse(text), parsed.releases == .none else {
            fatalError("the workflow without releases does not parse")
        }
        return TrackerWorkflowChoice(workflow: parsed, origin: .project, files: [], standardIsNewer: false)
    }()

    /// A desk over a tracker just created, a copy (`TrackerCreatedCopy`).
    private func createdDesk() async throws -> TrackerDesk {
        try await TrackerCreatedCopy.desk(in: project, now: now, zone: zone, make: makeDesk)
    }

    override class func tearDown() {
        TrackerCreatedCopy.removeAll()
        super.tearDown()
    }

    @discardableResult
    private func addTask(_ desk: TrackerDesk, _ title: String, epic: Int? = nil) async throws
        -> TrackerIndex
    {
        try await desk.apply(.addTask(epic: epic, title: title, body: nil, after: nil))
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

    /// Takes the stage mark off [file]: a task from before the stages, which
    /// hands over and closes by the rules these cases are about. The stages
    /// have their own cases in TrackerStagesTests.
    private func unmarked(_ desk: TrackerDesk, _ file: String) async {
        write(file, (read(file) ?? "").replacingOccurrences(of: "workflow: 1\n", with: ""))
        await desk.rescan()
    }

    private func exists(_ relative: String) -> Bool {
        var info = stat()
        return lstat(place(relative, in: tracker), &info) == 0
    }

    private func link(_ relative: String) -> String? {
        try? fm.destinationOfSymbolicLink(atPath: place(relative, in: tracker))
    }

    /// Git run by the test itself on the tracker's repository, with none of
    /// the process's `GIT_*`.
    @discardableResult
    private func git(_ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: TrackerHistory.git()!)
        process.arguments =
            ["--git-dir=\(history(tracker))/.git", "--work-tree=\(history(tracker))", "--no-optional-locks"]
            + ["-c", "user.name=Test", "-c", "user.email=test@localhost"] + arguments
        process.currentDirectoryURL = URL(fileURLWithPath: tracker)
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

    private func subjects(_ count: Int) -> [String] {
        git(["log", "-\(count)", "--format=%s"]).output.split(separator: "\n").map(String.init)
    }

    private func commitCount() -> Int {
        Int(git(["rev-list", "--count", "HEAD"]).output) ?? -1
    }

    private func show(_ commit: String, _ path: String) -> String? {
        let shown = git(["show", "\(commit):\(SaqlumeFolder.inHistory(path))"])
        return shown.status == 0 ? shown.output : nil
    }

    private func refusal(_ body: () async throws -> TrackerIndex) async -> TrackerRefusal? {
        do {
            _ = try await body()
            return nil
        } catch {
            return error as? TrackerRefusal
        }
    }

    /// The index as it is on disk now.
    private func rows() -> [TrackerArchiveRow] {
        guard let data = fm.contents(atPath: tracker + "/archive.jsonl") else { return [] }
        return TrackerArchive.parse(data)?.rows ?? []
    }

    /// Each number either names live folders once or is one row of the
    /// index on disk, never both and never neither.
    private func assertNumberInExactlyOnePlace(
        _ numbers: [Int], file: StaticString = #filePath, line: UInt = #line
    ) {
        let live = TrackerScan.scan(project: project).items.map(\.number)
        let archived = rows().map(\.number)
        for number in numbers {
            let places = live.filter { $0 == number }.count + archived.filter { $0 == number }.count
            XCTAssertEqual(places, 1, "number \(number)", file: file, line: line)
        }
    }

    private func assertClean(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(git(["status", "--porcelain", "--untracked-files=all"]).output, "", file: file, line: line)
    }

    // MARK: Cases

    /// Task 88: a tracker saved to its repository comes back as a clone of
    /// its history in place of `.saqlume/tracker` — the README's recovery. The next
    /// number goes on after the highest one, though that one is archived,
    /// and a closed task opens again from its snapshot.
    func testAClonedHistoryGoesOnWhereTheTrackerLeftOff() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Mini map")
        try await addTask(desk, "Sound")
        try await addTask(desk, "Saves")
        _ = try await desk.apply(
            .agentStatus(number: 3, by: agent, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(.setStatus(number: 3, status: .done))
        XCTAssertFalse(exists("3-saves"))
        assertClean()
        // Closing gathers the task into a release, which takes a number too.
        let original = await desk.listing().index

        let copy = project + "/copy"
        try fm.createDirectory(atPath: copy, withIntermediateDirectories: true)
        let clone = Process()
        clone.executableURL = URL(fileURLWithPath: try XCTUnwrap(TrackerHistory.git()))
        clone.arguments = ["clone", "--quiet", history(tracker).path, copy + "/.saqlume"]
        clone.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        try clone.run()
        clone.waitUntilExit()
        XCTAssertEqual(clone.terminationStatus, 0)

        let now = self.now
        let restored = TrackerDesk(project: copy, clock: { now }, zone: zone)
        let before = await restored.listing().index
        XCTAssertEqual(before.items.map(\.number), original.items.map(\.number))
        XCTAssertEqual(before.lastNumber, original.lastNumber)
        XCTAssertEqual(before.archive?.row(3)?.title, "Saves")
        XCTAssertNil(before.item(3))

        let added = try await addTask(restored, "Music")
        XCTAssertEqual(
            Set(added.items.map(\.number)).subtracting(original.items.map(\.number)),
            [try XCTUnwrap(original.lastNumber) + 1])
        let reopened = try await restored.apply(.reopen(number: 3))
        XCTAssertEqual(reopened.item(3)?.status, .open)
        XCTAssertEqual(reopened.item(3)?.title, "Saves")
    }

    func testClosingATaskArchivesIt() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Mini map")
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .working, slug: nil, expecting: nil))
        let commits = commitCount()

        let index = try await desk.apply(.setStatus(number: 1, status: .done))

        XCTAssertFalse(exists("1-mini-map"))
        XCTAssertNil(index.item(1))
        let row = try XCTUnwrap(index.archive?.row(1))
        XCTAssertEqual(row.kind, .task)
        XCTAssertEqual(row.status, .done)
        XCTAssertEqual(row.title, "Mini map")
        XCTAssertNil(row.epic)
        XCTAssertEqual(row.folder, "1-mini-map")
        XCTAssertEqual(row.created, "2026-11-30T15:00:00+05:00")
        XCTAssertEqual(row.closed, "2026-11-30T15:00:00+05:00")
        // The row's commit holds the folder closed, with no holder left.
        let snapshot = try XCTUnwrap(show(row.commit, "1-mini-map/task.md"))
        XCTAssertTrue(snapshot.contains("status: done\n"), snapshot)
        XCTAssertFalse(snapshot.contains("session:"), snapshot)
        XCTAssertTrue(snapshot.contains("closed by the owner"), snapshot)
        XCTAssertEqual(commitCount(), commits + 2)
        XCTAssertEqual(subjects(2), ["Archive task 1", "Close task 1: Mini map"])
        XCTAssertEqual(git(["rev-parse", "HEAD~1"]).output, row.commit)
        XCTAssertEqual(fm.contents(atPath: tracker + "/archive.jsonl"), index.archive?.rendered())
        assertClean()
        let archived = await desk.lastArchived
        XCTAssertEqual(archived?.rows, [row])
        XCTAssertEqual(archived?.items.map(\.number), [1])
        XCTAssertEqual(archived?.items.first?.status, .done)
        assertNumberInExactlyOnePlace([1])

        // The next change archives nothing, and says so.
        try await addTask(desk, "Next")
        let after = await desk.lastArchived
        XCTAssertNil(after)
    }

    /// Task 82: the row keeps what the window filters by and the stages
    /// the strip draws, with the cycle the task went by.
    func testArchivingATaskWritesItsKindTagsAndStages() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Refund")
        _ = try await desk.apply(.setType(number: 1, type: .bug))
        _ = try await desk.apply(.setTags(number: 1, tags: ["ui", "pay"]))
        var doc = TrackerFormat.parse(read("1-refund/task.md") ?? "")
        doc.set("stage", "build")
        doc.setKeys("entered", ["plan", "build"])
        doc.setKeys("skipped", ["requirements"])
        write("1-refund/task.md", TrackerFormat.replacingHeader(in: read("1-refund/task.md") ?? "", with: doc))
        await desk.rescan()

        let index = try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases))

        let row = try XCTUnwrap(index.archive?.row(1))
        XCTAssertEqual(row.type, .bug)
        XCTAssertEqual(row.tags, ["ui", "pay"])
        XCTAssertEqual(row.stage, "build")
        XCTAssertEqual(row.entered, ["plan", "build"])
        XCTAssertEqual(row.skipped, ["requirements"])
        // A bug's: the standard's design is not for bugs (task 104).
        XCTAssertEqual(row.cycle, Self.stages(.task).filter { $0.id != "design" })
        XCTAssertEqual(TrackerArchive.parse(fm.contents(atPath: tracker + "/archive.jsonl") ?? Data())?.row(1), row)
    }

    func testAnEpicRowCarriesItsCycle() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Epic", after: nil))

        let index = try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases))

        let row = try XCTUnwrap(index.archive?.row(1))
        XCTAssertEqual(row.kind, .epic)
        XCTAssertNil(row.type)
        XCTAssertEqual(row.cycle, Self.stages(.epic))
    }

    /// A folder closed by hand goes into the archive at the next
    /// preparation, which knows no workflow: its row has no cycle, as an old
    /// one, for the fill to complete (task 82, ruling of task 2).
    func testAFolderClosedByHandHasNoCycleYet() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "By hand")
        _ = try await desk.apply(.setType(number: 1, type: .debt))
        write("1-by-hand/task.md", (read("1-by-hand/task.md") ?? "").replacingOccurrences(
            of: "status: open\n", with: "status: done\n"))

        await desk.rescan()
        await desk.ready()

        let index = await desk.index()
        let row = try XCTUnwrap(index.archive?.row(1))
        XCTAssertNil(row.cycle)
        XCTAssertEqual(row.type, .debt)
    }

    private static func stages(_ kind: TrackerCycleKind) -> [TrackerArchiveStage] {
        (noReleases.workflow.cycles[kind]?.stages ?? []).map {
            TrackerArchiveStage(
                id: $0.id, name: $0.name, gate: $0.gate, optional: $0.optional,
                gateOnEntry: $0.gateOnEntry)
        }
    }

    /// A bug with tags at the stage `build`, and an epic, both closed: the
    /// index as a helper of now writes it.
    private func closedBugAndEpic(_ desk: TrackerDesk) async throws -> TrackerArchive {
        try await addTask(desk, "Refund")
        _ = try await desk.apply(.setType(number: 1, type: .bug))
        _ = try await desk.apply(.setTags(number: 1, tags: ["ui", "pay"]))
        var doc = TrackerFormat.parse(read("1-refund/task.md") ?? "")
        doc.set("stage", "build")
        doc.setKeys("entered", ["plan", "build"])
        doc.setKeys("skipped", ["requirements"])
        write("1-refund/task.md", TrackerFormat.replacingHeader(in: read("1-refund/task.md") ?? "", with: doc))
        await desk.rescan()
        _ = try await desk.apply(.addEpic(title: "Epic", after: nil))
        _ = try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases))
        _ = try await desk.apply(.setStatus(number: 2, status: .done, workflow: Self.noReleases))
        return try XCTUnwrap(TrackerArchive.parse(fm.contents(atPath: tracker + "/archive.jsonl") ?? Data()))
    }

    /// The index as a helper from before task 82 writes it back, committed:
    /// every row without the new keys.
    private func oldHelperRewrites(_ desk: TrackerDesk, paths: [Int: String] = [:]) async throws {
        let archive = try XCTUnwrap(TrackerArchive.parse(fm.contents(atPath: tracker + "/archive.jsonl") ?? Data()))
        let old = archive.rows.map { row in
            TrackerArchiveRow(
                number: row.number, kind: row.kind, status: row.status, title: row.title, epic: row.epic,
                release: row.release, path: paths[row.number].map(SaqlumeFolder.inHistory) ?? row.path, created: row.created,
                closed: row.closed, commit: row.commit)
        }
        write("archive.jsonl", String(decoding: TrackerArchive(rows: old).rendered(), as: UTF8.self))
        git(["commit", "-qam", "An old helper's write"])
        await desk.rescan()
    }

    /// Task 82: rows from before the keys get them from their snapshot's
    /// header, the cycle by the workflow of now; one commit, none again.
    func testOldRowsAreFilledFromTheirSnapshots() async throws {
        let desk = try await createdDesk()
        let full = try await closedBugAndEpic(desk)
        try await oldHelperRewrites(desk)
        XCTAssertNil(TrackerArchive.parse(fm.contents(atPath: tracker + "/archive.jsonl") ?? Data())?.row(1)?.cycle)
        let commits = commitCount()

        let index = try await desk.apply(.fillArchive(workflow: Self.noReleases))

        XCTAssertEqual(index.archive?.row(1), full.row(1))
        XCTAssertEqual(index.archive?.row(2), full.row(2))
        XCTAssertEqual(index.archive?.row(1)?.type, .bug)
        XCTAssertEqual(index.archive?.row(1)?.entered, ["plan", "build"])
        XCTAssertEqual(TrackerArchive.parse(fm.contents(atPath: tracker + "/archive.jsonl") ?? Data()), index.archive)
        XCTAssertEqual(commitCount(), commits + 1)
        XCTAssertEqual(subjects(1), ["Fill the archive index"])

        let again = try await desk.apply(.fillArchive(workflow: Self.noReleases))

        XCTAssertEqual(again.archive, index.archive)
        XCTAssertEqual(commitCount(), commits + 1)
    }

    /// A row whose snapshot does not read gets an empty cycle and nothing
    /// else; the next fill leaves it be.
    func testAnUnreadableSnapshotGetsAnEmptyCycle() async throws {
        let desk = try await createdDesk()
        _ = try await closedBugAndEpic(desk)
        try await oldHelperRewrites(desk, paths: [1: "1-elsewhere"])
        let commits = commitCount()

        let index = try await desk.apply(.fillArchive(workflow: Self.noReleases))

        let row = try XCTUnwrap(index.archive?.row(1))
        XCTAssertEqual(row.cycle, [])
        XCTAssertNil(row.type)
        XCTAssertEqual(row.tags, [])
        XCTAssertNil(row.stage)
        XCTAssertEqual(row.entered, [])
        XCTAssertEqual(row.skipped, [])
        XCTAssertEqual(row.folder, "1-elsewhere")
        XCTAssertEqual(index.archive?.row(2)?.cycle, Self.stages(.epic))
        XCTAssertEqual(commitCount(), commits + 1)

        let again = try await desk.apply(.fillArchive(workflow: Self.noReleases))

        XCTAssertEqual(again.archive?.row(1), row)
        XCTAssertEqual(commitCount(), commits + 1)
    }

    /// Rows a helper from before task 82 wrote back again, after a fill,
    /// are filled again.
    func testAnOldHelpersRewriteIsFilledAgain() async throws {
        let desk = try await createdDesk()
        let full = try await closedBugAndEpic(desk)
        try await oldHelperRewrites(desk)
        _ = try await desk.apply(.fillArchive(workflow: Self.noReleases))
        try await oldHelperRewrites(desk)
        let commits = commitCount()

        let index = try await desk.apply(.fillArchive(workflow: Self.noReleases))

        XCTAssertEqual(index.archive?.row(1), full.row(1))
        XCTAssertEqual(index.archive?.row(2), full.row(2))
        XCTAssertEqual(commitCount(), commits + 1)
    }

    /// A tracker whose rows all have their keys: the fill writes nothing.
    func testANewIndexIsNotFilled() async throws {
        let desk = try await createdDesk()
        let full = try await closedBugAndEpic(desk)
        let commits = commitCount()

        let index = try await desk.apply(.fillArchive(workflow: Self.noReleases))

        XCTAssertEqual(index.archive, full)
        XCTAssertEqual(commitCount(), commits)
    }

    func testDroppedTaskKeepsDroppedStatus() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Gone")

        let index = try await desk.apply(.setStatus(number: 1, status: .dropped))

        let row = try XCTUnwrap(index.archive?.row(1))
        XCTAssertEqual(row.status, .dropped)
        let snapshot = try XCTUnwrap(show(row.commit, "1-gone/task.md"))
        XCTAssertTrue(snapshot.contains("status: dropped\n"), snapshot)
        XCTAssertTrue(snapshot.contains("dropped by the owner"), snapshot)
        XCTAssertFalse(exists("1-gone"))
        assertClean()
        assertNumberInExactlyOnePlace([1])
    }

    func testClosingAnEpicTakesItsReviewedTasks() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Tracker", after: nil))
        try await addTask(desk, "Review me", epic: 1)
        try await addTask(desk, "Done first", epic: 1)
        await unmarked(desk, "1-tracker/2-review-me/task.md")
        _ = try await desk.apply(
            .agentStatus(number: 2, by: agent, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(
            .agentStatus(number: 2, by: agent, status: .review, slug: nil, expecting: nil))
        // A done task of an open epic goes alone, at once.
        var index = try await desk.apply(.setStatus(number: 3, status: .done, workflow: Self.noReleases))
        XCTAssertEqual(index.archive?.row(3)?.epic, 1)
        XCTAssertNotNil(index.item(1))

        index = try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases))

        XCTAssertEqual(index.archive?.rows.map(\.number), [1, 2, 3])
        XCTAssertTrue(index.items.isEmpty)
        XCTAssertFalse(exists("1-tracker"))
        let epic = try XCTUnwrap(index.archive?.row(1))
        let task = try XCTUnwrap(index.archive?.row(2))
        XCTAssertEqual(epic.kind, .epic)
        XCTAssertEqual(epic.status, .closed)
        XCTAssertNil(epic.epic)
        XCTAssertEqual(task.status, .done)
        XCTAssertEqual(task.epic, 1)
        XCTAssertEqual(task.folder, "1-tracker/2-review-me")
        XCTAssertEqual(task.closed, epic.closed)
        XCTAssertEqual(task.commit, epic.commit)
        let snapshot = try XCTUnwrap(show(task.commit, "1-tracker/2-review-me/task.md"))
        XCTAssertTrue(snapshot.contains("status: done\n"), snapshot)
        XCTAssertTrue(snapshot.contains("closed with epic 1"), snapshot)
        XCTAssertFalse(snapshot.contains("session:"), snapshot)
        let epicFile = try XCTUnwrap(show(epic.commit, "1-tracker/epic.md"))
        XCTAssertTrue(epicFile.contains("closed by the owner"), epicFile)
        XCTAssertEqual(subjects(2), ["Archive epic 1", "Close epic 1: Tracker"])
        let archived = await desk.lastArchived
        XCTAssertEqual(archived?.items.map(\.number), [1, 2])
        assertClean()
        assertNumberInExactlyOnePlace([1, 2, 3])
    }

    func testEpicWithWorkingTaskRefusesToClose() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Tracker", after: nil))
        try await addTask(desk, "At work", epic: 1)
        try await addTask(desk, "Waits", epic: 1)
        _ = try await desk.apply(
            .agentStatus(number: 2, by: agent, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(.setStatus(number: 3, status: .review))
        let head = git(["rev-parse", "HEAD"]).output
        let epicFile = read("1-tracker/epic.md")
        let waits = read("1-tracker/3-waits/task.md")

        let refused = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }

        XCTAssertEqual(refused, .epicNotFinished(1, 1))
        XCTAssertEqual(git(["rev-parse", "HEAD"]).output, head)
        XCTAssertEqual(read("1-tracker/epic.md"), epicFile)
        XCTAssertEqual(read("1-tracker/3-waits/task.md"), waits)
        XCTAssertEqual(rows(), [])
        assertClean()
        assertNumberInExactlyOnePlace([1, 2, 3])
    }

    /// An epic's task with no status, a broken header or a twin counts as
    /// not finished too.
    func testEpicCountsEveryUnfinishedKind() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Tracker", after: nil))
        write("1-tracker/2-bare/task.md", "---\ntitle: Bare\norder: 1024\n---\n")
        write("1-tracker/3-broken/task.md", "---\ntitle: Broken\nstatus: done\n")
        write("1-tracker/4-twin/task.md", "---\ntitle: Twin\nstatus: review\norder: 2048\n---\n")
        write("1-tracker/4-twin-2/task.md", "---\ntitle: Twin\nstatus: review\norder: 3072\n---\n")
        write("1-tracker/5-fine/task.md", "---\ntitle: Fine\nstatus: review\norder: 4096\n---\n")
        write(".last-number", "5\n")
        await desk.rescan()

        let refused = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }

        XCTAssertEqual(refused, .epicNotFinished(1, 4))
        XCTAssertEqual(rows(), [])
        XCTAssertTrue(exists("1-tracker/5-fine/task.md"))
    }

    func testIncompleteSnapshotKeepsTheFolder() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Mini map")
        let tracker = self.tracker
        let once = Once()
        await desk.setHooks(
            .init(beforeSnapshotCheck: { _, folder in
                once {
                    let path = tracker + "/" + folder + "/secret.txt"
                    FileManager.default.createFile(atPath: path, contents: Data("hidden\n".utf8))
                    chmod(path, 0)
                }
            }))

        let refused = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }

        guard case let .gitFailed(reason) = refused else {
            return XCTFail("expected gitFailed, got \(String(describing: refused))")
        }
        XCTAssertTrue(reason.hasPrefix("the snapshot of 1-mini-map is incomplete"), reason)
        XCTAssertTrue(exists("1-mini-map/task.md"))
        XCTAssertTrue(exists("1-mini-map/secret.txt"))
        XCTAssertTrue(read("1-mini-map/task.md")?.contains("status: done\n") == true)
        // The status went into the history; only the unreadable file did not.
        XCTAssertTrue(show("HEAD", "1-mini-map/task.md")?.contains("status: done\n") == true)
        XCTAssertNil(show("HEAD", "1-mini-map/secret.txt"))
        XCTAssertEqual(rows(), [])
        let index = await desk.index()
        XCTAssertEqual(index.item(1)?.status, .done)
        XCTAssertNil(index.archive?.row(1))
        assertNumberInExactlyOnePlace([1])
    }

    func testOutsideEditAfterSnapshotGoesIntoIt() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Mini map")
        let tracker = self.tracker
        let once = Once()
        await desk.setHooks(
            .init(afterSnapshot: { _, folder in
                once {
                    let path = tracker + "/" + folder + "/task.md"
                    let text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
                    try? (text + "\nSaved in an editor.\n").write(
                        toFile: path, atomically: false, encoding: .utf8)
                }
            }))

        let index = try await desk.apply(.setStatus(number: 1, status: .done))

        let row = try XCTUnwrap(index.archive?.row(1))
        let snapshot = try XCTUnwrap(show(row.commit, "1-mini-map/task.md"))
        XCTAssertTrue(snapshot.contains("Saved in an editor."), snapshot)
        XCTAssertEqual(subjects(3), ["Archive task 1", "Close task 1: Mini map", "Close task 1: Mini map"])
        XCTAssertEqual(git(["rev-parse", "HEAD~1"]).output, row.commit)
        XCTAssertFalse(exists("1-mini-map"))
        assertClean()
        assertNumberInExactlyOnePlace([1])
    }

    /// Git refusing the archive's commit stands for a crash after the index
    /// was written and the folder taken away: the next preparation commits
    /// what it finds, for it is exactly that archiving.
    func testCrashAfterIndexWriteIsFinishedByPrepare() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Mini map")
        let tracker = self.tracker
        await desk.setHooks(
            .init(
                beforeArchiveCommit: { _, _ in
                    FileManager.default.createFile(atPath: tracker.parentPath + "/.git/index.lock", contents: nil)
                },
                leavesCutShort: { _, _ in true }))

        let refused = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }

        guard case .gitFailed = refused else {
            return XCTFail("expected gitFailed, got \(String(describing: refused))")
        }
        // Cut short: the row on disk, the folder gone, neither committed.
        XCTAssertEqual(rows().map(\.number), [1])
        XCTAssertFalse(exists("1-mini-map"))
        XCTAssertEqual(subjects(1), ["Close task 1: Mini map"])
        assertNumberInExactlyOnePlace([1])
        try fm.removeItem(atPath: tracker.parentPath + "/.git/index.lock")

        let index = await makeDesk().listing().index

        XCTAssertEqual(rows().map(\.number), [1])
        XCTAssertEqual(index.archive?.rows.map(\.number), [1])
        XCTAssertNil(index.item(1))
        XCTAssertFalse(exists("1-mini-map"))
        XCTAssertEqual(subjects(2), ["Archive task 1", "Close task 1: Mini map"])
        let row = try XCTUnwrap(index.archive?.row(1))
        XCTAssertEqual(git(["rev-parse", "HEAD~1"]).output, row.commit)
        XCTAssertNotNil(show(row.commit, "1-mini-map/task.md"))
        assertClean()
        assertNumberInExactlyOnePlace([1])
    }

    /// Git refusing the archive's commit while the helper runs on: the
    /// rollback brings back the folder and the index both, with git's own
    /// index still locked, so the number is in one place, the folder's
    /// (task 174: the folder comes back without git, and so must the row).
    func testRefusedCommitBringsBackTheFolderAndTheIndexTogether() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Mini map")
        let tracker = self.tracker
        await desk.setHooks(
            .init(beforeArchiveCommit: { _, _ in
                FileManager.default.createFile(atPath: tracker.parentPath + "/.git/index.lock", contents: nil)
            }))

        let refused = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }

        guard case .gitFailed = refused else {
            return XCTFail("expected gitFailed, got \(String(describing: refused))")
        }
        XCTAssertEqual(rows(), [])
        XCTAssertTrue(read("1-mini-map/task.md")?.contains("status: done\n") == true)
        assertNumberInExactlyOnePlace([1])
        try fm.removeItem(atPath: tracker.parentPath + "/.git/index.lock")
    }

    /// A crash as above, then someone else's row in the index and a file
    /// saved into the folder's old place: it is not that archiving, so the
    /// index and the folder go back to `HEAD`, the file the folder did not
    /// have stays in it, and the folder is closed again, file and all.
    func testCrashWithForeignChangeRollsBackAndRetries() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Mini map")
        let tracker = self.tracker
        await desk.setHooks(
            .init(
                beforeArchiveCommit: { _, _ in
                    FileManager.default.createFile(atPath: tracker.parentPath + "/.git/index.lock", contents: nil)
                },
                leavesCutShort: { _, _ in true }))
        _ = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }
        try fm.removeItem(atPath: tracker.parentPath + "/.git/index.lock")
        let foreign =
            "{\"number\":99,\"kind\":\"task\",\"status\":\"done\",\"title\":\"Foreign\",\"epic\":null,"
            + "\"path\":\"99-foreign\",\"created\":null,\"closed\":null,"
            + "\"commit\":\"\(String(repeating: "b", count: 40))\"}\n"
        write("archive.jsonl", (read("archive.jsonl") ?? "") + foreign)
        write("1-mini-map/notes.txt", "Saved late.\n")

        let index = await makeDesk().listing().index

        XCTAssertEqual(rows().map(\.number), [1])
        XCTAssertEqual(index.archive?.rows.map(\.number), [1])
        XCTAssertNil(index.item(1))
        XCTAssertFalse(exists("1-mini-map"))
        let row = try XCTUnwrap(index.archive?.row(1))
        XCTAssertTrue(show(row.commit, "1-mini-map/task.md")?.contains("status: done\n") == true)
        XCTAssertEqual(show(row.commit, "1-mini-map/notes.txt"), "Saved late.")
        XCTAssertEqual(subjects(2), ["Archive task 1", "Close task 1: Mini map"])
        assertClean()
        assertNumberInExactlyOnePlace([1])
    }

    /// Two closed folders found at once; the first one's `Archive` commit
    /// fails and so does its restore, once. Its row stays in the index on
    /// disk, uncommitted, so the second is not taken over that index (it
    /// would write its rows without the first's). The next preparation
    /// finishes the first and takes the second; no number is lost.
    func testInterruptedCleanupDropsNoRow() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "First")
        try await addTask(desk, "Second")
        for folder in ["1-first", "2-second"] {
            let text = try XCTUnwrap(read(folder + "/task.md"))
            write(folder + "/task.md", text.replacingOccurrences(of: "status: open\n", with: "status: done\n"))
        }
        let lock = tracker.parentPath + "/.git/index.lock"
        let once = Once()
        let stopped = Once()
        await desk.setHooks(
            .init(
                beforeArchiving: { _, folder in
                    // The failure was a passing one: gone by the next closing.
                    if folder == "2-second" { try? FileManager.default.removeItem(atPath: lock) }
                },
                beforeArchiveCommit: { _, folder in
                    guard folder == "1-first" else { return }
                    once { FileManager.default.createFile(atPath: lock, contents: nil) }
                },
                leavesCutShort: { _, folder in
                    var first = false
                    if folder == "1-first" { stopped { first = true } }
                    return first
                }))

        await desk.rescan()

        assertNumberInExactlyOnePlace([1, 2])
        XCTAssertEqual(rows().map(\.number), [1])
        XCTAssertTrue(exists("2-second"))
        try? fm.removeItem(atPath: lock)

        await desk.rescan()

        XCTAssertEqual(rows().map(\.number), [1, 2])
        let index = await desk.index()
        XCTAssertEqual(index.archive?.rows.map(\.number), [1, 2])
        XCTAssertTrue(index.items.isEmpty)
        // The first snapshot took the second folder's closing too: its own
        // has nothing new and names the commit that holds it.
        XCTAssertEqual(subjects(3), ["Archive task 2", "Archive task 1", "Close task 1: First"])
        let second = try XCTUnwrap(index.archive?.row(2))
        XCTAssertTrue(show(second.commit, "2-second/task.md")?.contains("status: done\n") == true)
        assertClean()
        assertNumberInExactlyOnePlace([1, 2])
    }

    /// A rollback after a crash brings back the closing's folder only: a
    /// live folder that lost a file and had its `task.md` edited meanwhile
    /// keeps both changes.
    func testRollbackLeavesALiveFolderAlone() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Mini map")
        try await addTask(desk, "Live")
        write("2-live/notes.txt", "Attached.\n")
        await desk.rescan()
        let tracker = self.tracker
        await desk.setHooks(
            .init(
                beforeArchiveCommit: { _, _ in
                    FileManager.default.createFile(atPath: tracker.parentPath + "/.git/index.lock", contents: nil)
                },
                leavesCutShort: { _, _ in true }))
        _ = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }
        try fm.removeItem(atPath: tracker.parentPath + "/.git/index.lock")
        try fm.removeItem(atPath: tracker + "/2-live/notes.txt")
        let edited = try XCTUnwrap(read("2-live/task.md")) + "Edited while the helper was down.\n"
        write("2-live/task.md", edited)

        let index = await makeDesk().listing().index

        XCTAssertEqual(read("2-live/task.md"), edited)
        XCTAssertFalse(exists("2-live/notes.txt"))
        XCTAssertNotNil(index.item(2))
        XCTAssertEqual(index.archive?.rows.map(\.number), [1])
        XCTAssertFalse(exists("1-mini-map"))
        assertClean()
        assertNumberInExactlyOnePlace([1, 2])
    }

    /// The index on disk changed by hand with no closing under way is not a
    /// crash: it is read as it is (`TrackerPrepareTests`), not rolled back.
    func testHandEditOfTheIndexIsNoCrash() async throws {
        let desk = try await createdDesk()
        let foreign =
            "{\"number\":4,\"kind\":\"task\",\"status\":\"done\",\"title\":\"Old\",\"epic\":null,"
            + "\"path\":\"4-old\",\"created\":null,\"closed\":null,"
            + "\"commit\":\"\(String(repeating: "a", count: 40))\"}\n"
        write("archive.jsonl", foreign)

        await desk.rescan()

        XCTAssertEqual(read("archive.jsonl"), foreign)
        let index = await desk.index()
        XCTAssertEqual(index.archive?.rows.map(\.number), [4])
    }

    func testClosedFolderMadeOutsideIsArchivedOnRescan() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Mini map")
        let text = try XCTUnwrap(read("1-mini-map/task.md"))
        write(
            "1-mini-map/task.md",
            text.replacingOccurrences(of: "status: open\n", with: "status: done\n"))

        await desk.rescan()

        let index = await desk.index()
        XCTAssertNil(index.item(1))
        let row = try XCTUnwrap(index.archive?.row(1))
        XCTAssertEqual(row.status, .done)
        XCTAssertFalse(exists("1-mini-map"))
        XCTAssertTrue(show(row.commit, "1-mini-map/task.md")?.contains("status: done\n") == true)
        XCTAssertEqual(subjects(2), ["Archive task 1", "Close task 1: Mini map"])
        assertClean()
        assertNumberInExactlyOnePlace([1])
    }

    /// An old tracker taken into a history of its own: its closed epic goes
    /// with its tasks, a closed task of an open epic alone, and a closed
    /// epic with a task still open waits.
    func testOldTrackerClosedFoldersGoIntoTheArchive() async throws {
        write("notes.md", "")
        write("1-old/epic.md", "---\ntitle: Old\norder: 1024\nclosed: 2026-11-01T10:00:00+05:00\n---\n")
        write("1-old/2-a/task.md", "---\ntitle: A\nstatus: done\norder: 1024\n---\n")
        write("1-old/3-b/task.md", "---\ntitle: B\nstatus: dropped\norder: 2048\n---\n")
        write("4-live/epic.md", "---\ntitle: Live\norder: 2048\n---\n")
        write("4-live/5-c/task.md", "---\ntitle: C\nstatus: done\norder: 1024\n---\n")
        write("4-live/6-d/task.md", "---\ntitle: D\nstatus: open\norder: 2048\n---\n")
        write("7-half/epic.md", "---\ntitle: Half\norder: 3072\nclosed: 2026-11-01T10:00:00+05:00\n---\n")
        write("7-half/8-e/task.md", "---\ntitle: E\nstatus: working\norder: 1024\n---\n")

        let index = await makeDesk().listing().index

        XCTAssertEqual(index.archive?.rows.map(\.number), [1, 2, 3, 5])
        XCTAssertEqual(index.items.map(\.number), [4, 6, 7, 8])
        XCTAssertEqual(index.archive?.row(3)?.status, .dropped)
        XCTAssertEqual(index.archive?.row(1)?.closed, "2026-11-01T10:00:00+05:00")
        XCTAssertNil(index.archive?.row(2)?.closed)
        XCTAssertEqual(index.lastNumber, 8)
        assertClean()
        assertNumberInExactlyOnePlace(Array(1...8))
    }

    /// A link at an old name outside the folder: one that led into it goes
    /// with it; one that led through it to a live task leads there straight.
    func testAliasThroughArchivedFolderIsRedirected() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Epic", after: nil))
        try await addTask(desk, "Two")
        _ = try await desk.apply(.place(number: 2, epic: 1, after: nil))
        _ = try await desk.apply(.renameFolder(number: 2, slug: "renamed"))
        _ = try await desk.apply(.place(number: 2, epic: nil, after: nil))
        _ = try await desk.apply(.renameFolder(number: 1, slug: "big"))
        XCTAssertEqual(link("1-epic"), "1-big")
        XCTAssertEqual(link("2-two"), "1-epic/2-two")
        XCTAssertEqual(
            URL(fileURLWithPath: tracker + "/2-two").resolvingSymlinksInPath().path,
            URL(fileURLWithPath: tracker + "/2-renamed").resolvingSymlinksInPath().path)

        let index = try await desk.apply(.setStatus(number: 1, status: .done))

        XCTAssertNotNil(index.archive?.row(1))
        XCTAssertFalse(exists("1-big"))
        XCTAssertNil(link("1-epic"))
        XCTAssertFalse(exists("1-epic"))
        XCTAssertEqual(link("2-two"), "2-renamed")
        XCTAssertNotNil(index.item(2))
        assertClean()
        assertNumberInExactlyOnePlace([1, 2])
    }

    /// The number is in the live list or in one row of the index, never
    /// both, at every step of the tracker's life.
    func testNumberIsInExactlyOnePlace() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Epic", after: nil))
        try await addTask(desk, "In review", epic: 1)
        try await addTask(desk, "To drop", epic: 1)
        try await addTask(desk, "Loose")
        try await addTask(desk, "Also loose")
        _ = try await desk.apply(.setStatus(number: 2, status: .review))
        assertNumberInExactlyOnePlace(Array(1...5))

        _ = try await desk.apply(.setStatus(number: 4, status: .done, workflow: Self.noReleases))
        assertNumberInExactlyOnePlace(Array(1...5))
        _ = try await desk.apply(.setStatus(number: 5, status: .dropped))
        assertNumberInExactlyOnePlace(Array(1...5))
        _ = try await desk.apply(.setStatus(number: 3, status: .dropped))
        assertNumberInExactlyOnePlace(Array(1...5))
        let index = try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases))
        assertNumberInExactlyOnePlace(Array(1...5))

        XCTAssertTrue(index.items.isEmpty)
        XCTAssertEqual(index.archive?.rows.map(\.number), [1, 2, 3, 4, 5])
        // A number archived is not given out again.
        let added = try await addTask(desk, "Sixth")
        XCTAssertNotNil(added.item(6))
        assertNumberInExactlyOnePlace(Array(1...6))
        assertClean()
    }

    /// A lead on its own closes a task through `set_task done`: it goes
    /// into the archive with the lead's note, and the holder is gone.
    /// A session closes a task only on the owner's word after the review
    /// (the owner's word of 2026-11-30, task 37 of the tracker); closed so,
    /// it goes into the archive at once.
    func testALeadClosingOnTheOwnersWordArchivesTheTask() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Epic", after: nil))
        try await addTask(desk, "Task", epic: 1)
        await unmarked(desk, "1-epic/2-task/task.md")
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(
            .agentStatus(number: 2, by: agent, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(
            .agentStatus(number: 2, by: agent, status: .review, slug: nil, expecting: nil))
        _ = try await desk.apply(.ownerSaid(number: 2, holder: agent.holder, text: "Задачу принимаю."))

        let index = try await desk.apply(
            .agentStatus(number: 2, by: agent, status: .done, slug: "finished", expecting: nil))

        XCTAssertNil(index.item(2))
        let row = try XCTUnwrap(index.archive?.row(2))
        XCTAssertEqual(row.folder, "1-epic/2-finished")
        let snapshot = try XCTUnwrap(show(row.commit, "1-epic/2-finished/task.md"))
        XCTAssertTrue(snapshot.contains("done by A"), snapshot)
        XCTAssertFalse(snapshot.contains("session:"), snapshot)
        XCTAssertFalse(exists("1-epic/2-finished"))
        XCTAssertFalse(exists("1-epic/2-task"))
        let archived = await desk.lastArchived
        XCTAssertEqual(archived?.items.map(\.number), [2])
        assertClean()
        assertNumberInExactlyOnePlace([1, 2])
    }

    // MARK: Who held it (task 182)

    /// The owner closing or dropping a task a session holds leaves the
    /// session in its row; one nobody holds has none, and one a session let
    /// go of and another closed names only the other.
    func testTheRowKeepsWhoHeldTheTaskAtTheClose() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Held")
        try await addTask(desk, "Nobody")
        try await addTask(desk, "Passed on")
        let other = TrackerAgent(holder: "claude B", author: "session B")
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(
            .agentStatus(number: 3, by: agent, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(
            .agentStatus(number: 3, by: agent, status: .open, slug: nil, expecting: nil))
        _ = try await desk.apply(
            .agentStatus(number: 3, by: other, status: .working, slug: nil, expecting: nil))

        _ = try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases))
        _ = try await desk.apply(.setStatus(number: 2, status: .dropped, workflow: Self.noReleases))
        let index = try await desk.apply(.setStatus(number: 3, status: .dropped, workflow: Self.noReleases))

        XCTAssertEqual(index.archive?.row(1)?.heldBy, agent.holder)
        XCTAssertNil(index.archive?.row(2)?.heldBy)
        XCTAssertEqual(index.archive?.row(3)?.heldBy, other.holder)
        XCTAssertEqual(rows().map(\.heldBy), [agent.holder, nil, other.holder])
        // The snapshot says so too, and nobody holds it there.
        let first = try XCTUnwrap(index.archive?.row(1))
        let snapshot = try XCTUnwrap(show(first.commit, "1-held/task.md"))
        XCTAssertTrue(snapshot.contains("held_by: claude A\n"), snapshot)
        XCTAssertFalse(snapshot.contains("session:"), snapshot)
        let third = try XCTUnwrap(index.archive?.row(3))
        let passed = TrackerFormat.parse(try XCTUnwrap(show(third.commit, "3-passed-on/task.md")))
        XCTAssertEqual(passed.heldBy, other.holder)
        XCTAssertEqual(passed.heldBefore, [agent.holder])
        assertClean()
    }

    /// A session closing on the owner's word is who held the task.
    func testASessionClosingIsWhoHeldIt() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Task")
        await unmarked(desk, "1-task/task.md")
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .review, slug: nil, expecting: nil))
        _ = try await desk.apply(.ownerSaid(number: 1, holder: agent.holder, text: "Задачу принимаю."))

        let index = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .done, slug: nil, expecting: nil))

        let row = try XCTUnwrap(index.archive?.row(1))
        XCTAssertEqual(row.heldBy, agent.holder)
        let snapshot = TrackerFormat.parse(try XCTUnwrap(show(row.commit, "1-task/task.md")))
        XCTAssertNil(snapshot.session)
        XCTAssertEqual(snapshot.heldBy, agent.holder)
        assertClean()
    }

    /// The epic closed with its tasks on review: each task's row names its
    /// holder, the epic's its lead.
    func testAnEpicClosingKeepsItsTasksHolders() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Epic", after: nil))
        try await addTask(desk, "Review me", epic: 1)
        await unmarked(desk, "1-epic/2-review-me/task.md")
        let lead = TrackerAgent(holder: "codex t-1", author: "lead")
        _ = try await desk.apply(
            .agentStatus(number: 1, by: lead, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(
            .agentStatus(number: 2, by: agent, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(
            .agentStatus(number: 2, by: agent, status: .review, slug: nil, expecting: nil))

        let index = try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases))

        XCTAssertEqual(index.archive?.row(1)?.heldBy, lead.holder)
        XCTAssertEqual(index.archive?.row(2)?.heldBy, agent.holder)
        assertClean()
    }

    /// `/clear` hands the session's closed rows on with its live items, in
    /// the change's one commit; the others stay.
    func testClearHandsTheClosedRowsOn() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Mine")
        try await addTask(desk, "Live")
        try await addTask(desk, "Let go")
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases))
        _ = try await desk.apply(
            .agentStatus(number: 2, by: agent, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(
            .agentStatus(number: 3, by: agent, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(
            .agentStatus(number: 3, by: agent, status: .open, slug: nil, expecting: nil))
        let commits = commitCount()

        let index = try await desk.apply(.rekeyHolder(from: agent.holder, to: "claude C"))

        XCTAssertEqual(index.archive?.row(1)?.heldBy, "claude C")
        XCTAssertEqual(rows().first?.heldBy, "claude C")
        XCTAssertEqual(index.item(2)?.session, "claude C")
        XCTAssertEqual(index.item(3)?.heldBefore, ["claude C"])
        XCTAssertEqual(TrackerFormat.parse(read("3-let-go/task.md") ?? "").heldBefore, ["claude C"])
        XCTAssertEqual(commitCount(), commits + 1)
        assertClean()
    }

    /// Let go of, by the session, the owner or a wait, or taken from a
    /// holder gone, a task remembers who held it; a reopened one, who held
    /// it at its close, as its row names them after `/clear`.
    func testATaskLetGoOfRemembersWhoHeldIt() async throws {
        let desk = try await createdDesk()
        for title in ["Opened", "Deferred", "Waits", "Taken over", "Reopened"] {
            try await addTask(desk, title)
        }
        for number in 1...5 {
            _ = try await desk.apply(
                .agentStatus(number: number, by: agent, status: .working, slug: nil, expecting: nil))
        }
        let other = TrackerAgent(holder: "claude B", author: "session B")

        _ = try await desk.apply(.setStatus(number: 1, status: .open, workflow: Self.noReleases))
        _ = try await desk.apply(.setStatus(number: 2, status: .deferred, workflow: Self.noReleases))
        _ = try await desk.apply(
            .agentStatus(number: 3, by: agent, status: .waiting, slug: nil, expecting: nil, waits: [1]))
        _ = try await desk.apply(
            .agentStatus(number: 4, by: other, status: .working, slug: nil, expecting: agent.held))
        _ = try await desk.apply(.setStatus(number: 5, status: .done, workflow: Self.noReleases))
        _ = try await desk.apply(.rekeyHolder(from: agent.holder, to: "claude C"))
        let index = try await desk.apply(.reopen(number: 5))

        XCTAssertEqual(index.item(1)?.heldBefore, ["claude C"])
        XCTAssertEqual(index.item(2)?.heldBefore, ["claude C"])
        XCTAssertEqual(index.item(3)?.heldBefore, ["claude C"])
        XCTAssertEqual(index.item(4)?.session, other.holder)
        XCTAssertEqual(index.item(4)?.heldBefore, ["claude C"])
        let reopened = try XCTUnwrap(index.item(5))
        XCTAssertNil(reopened.session)
        XCTAssertNil(reopened.heldBy)
        XCTAssertEqual(reopened.heldBefore, ["claude C"])
        assertClean()
    }

    /// A task one session let go of and another closed keeps the first in
    /// its row's `held_before`, which `/clear` hands on as it does
    /// `held_by`; opened again, it remembers them as the row names them,
    /// not as its snapshot did (the first review of task 182, finding 2:
    /// the row had no `held_before`, and the reopened task came back with
    /// `[A, B]`, not `[C, B]`).
    func testTheRowKeepsWhoLetGoOfTheTaskAndHandsThemOn() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Passed on")
        let other = TrackerAgent(holder: "claude B", author: "session B")
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .open, slug: nil, expecting: nil))
        _ = try await desk.apply(
            .agentStatus(number: 1, by: other, status: .working, slug: nil, expecting: nil))
        let closed = try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases))
        XCTAssertEqual(closed.archive?.row(1)?.heldBy, other.holder)
        XCTAssertEqual(closed.archive?.row(1)?.heldBefore, [agent.holder])
        XCTAssertEqual(rows().first?.heldBefore, [agent.holder])

        let handed = try await desk.apply(.rekeyHolder(from: agent.holder, to: "claude C"))
        XCTAssertEqual(handed.archive?.row(1)?.heldBefore, ["claude C"])
        XCTAssertEqual(rows().first?.heldBefore, ["claude C"])
        XCTAssertEqual(rows().first?.heldBy, other.holder)

        let index = try await desk.apply(.reopen(number: 1))
        let reopened = try XCTUnwrap(index.item(1))
        XCTAssertEqual(reopened.heldBefore, ["claude C", other.holder])
        XCTAssertNil(reopened.heldBy)
        assertClean()
    }

    /// Two tasks held by a session and closed in one second, as `closed`
    /// names it, keep the order of their closes in `close_order`: the later
    /// close has the greater, a third the greatest, whatever their numbers;
    /// one closed with nobody holding it has none, and one opened again
    /// loses it (the first review of task 182, finding 6: the window could
    /// only order them by number).
    func testClosesOfOneSecondKeepTheirOrder() async throws {
        let desk = try await createdDesk()
        for title in ["First", "Second", "Nobody", "Again"] { try await addTask(desk, title) }
        for number in [1, 2, 4] {
            _ = try await desk.apply(
                .agentStatus(number: number, by: agent, status: .working, slug: nil, expecting: nil))
        }

        _ = try await desk.apply(.setStatus(number: 2, status: .done, workflow: Self.noReleases))
        _ = try await desk.apply(.setStatus(number: 1, status: .dropped, workflow: Self.noReleases))
        _ = try await desk.apply(.setStatus(number: 3, status: .done, workflow: Self.noReleases))
        let index = try await desk.apply(.setStatus(number: 4, status: .done, workflow: Self.noReleases))

        let first = try XCTUnwrap(index.archive?.row(1))
        let second = try XCTUnwrap(index.archive?.row(2))
        XCTAssertEqual(first.closed, second.closed)
        XCTAssertEqual(second.closeOrder, 1)
        XCTAssertEqual(first.closeOrder, 2)
        XCTAssertNil(index.archive?.row(3)?.closeOrder)
        XCTAssertEqual(index.archive?.row(4)?.closeOrder, 3)
        XCTAssertEqual(rows().map(\.closeOrder), [2, 1, nil, 3])
        let snapshot = TrackerFormat.parse(try XCTUnwrap(show(first.commit, "1-first/task.md")))
        XCTAssertEqual(snapshot.closeOrder, 2)
        guard case let .object(object) = LiveHelperDaemon.archiveRowObject(first) else {
            return XCTFail("a row is no object")
        }
        XCTAssertEqual(object["close_order"], .number(2))

        let reopened = try await desk.apply(.reopen(number: 4))
        XCTAssertNil(reopened.item(4)?.closeOrder)
        XCTAssertNil(TrackerFormat.parse(read("4-again/task.md") ?? "").closeOrder)
        assertClean()
    }

    // MARK: Reopen and forget

    /// The order of item `number` in the live list.
    private func order(_ number: Int) -> Int? {
        TrackerScan.scan(project: project).items.first { $0.number == number }?.order
    }

    func testReopenPutsTaskLastInItsOpenEpic() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Tracker", after: nil))
        try await addTask(desk, "Review me", epic: 1)
        try await addTask(desk, "Other", epic: 1)
        _ = try await desk.apply(.setStatus(number: 2, status: .done, workflow: Self.noReleases))
        try await addTask(desk, "Newest", epic: 1)
        let commits = commitCount()
        let lastNumber = read(".last-number")

        let index = try await desk.apply(.reopen(number: 2))

        let item = try XCTUnwrap(index.item(2))
        XCTAssertEqual(item.folder, "1-tracker/2-review-me")
        XCTAssertEqual(item.epic, 1)
        XCTAssertEqual(item.status, .open)
        XCTAssertNil(item.closed)
        // Last of the epic's tasks.
        XCTAssertEqual(index.items.filter { $0.epic == 1 && !$0.isEpic }.map(\.number), [3, 4, 2])
        XCTAssertGreaterThan(try XCTUnwrap(order(2)), try XCTUnwrap(order(4)))
        let text = try XCTUnwrap(read("1-tracker/2-review-me/task.md"))
        XCTAssertTrue(text.contains("status: open\n"), text)
        XCTAssertFalse(text.contains("closed:"), text)
        XCTAssertTrue(text.contains("closed by the owner"), text)
        XCTAssertTrue(text.hasSuffix("reopened by the owner\n"), text)
        XCTAssertNil(index.archive?.row(2))
        XCTAssertEqual(rows(), [])
        XCTAssertEqual(read(".last-number"), lastNumber)
        XCTAssertFalse(exists(".reopen-2"))
        XCTAssertEqual(commitCount(), commits + 1)
        XCTAssertEqual(subjects(1), ["Reopen task 2"])
        assertClean()
        assertNumberInExactlyOnePlace([1, 2, 3, 4])
    }

    func testReopenGoesToTopWhenEpicIsArchived() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Tracker", after: nil))
        try await addTask(desk, "Review me", epic: 1)
        try await addTask(desk, "Loose")
        _ = try await desk.apply(.setStatus(number: 2, status: .done, workflow: Self.noReleases))
        _ = try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases))
        XCTAssertEqual(rows().map(\.number), [1, 2])

        let index = try await desk.apply(.reopen(number: 2))

        let item = try XCTUnwrap(index.item(2))
        XCTAssertEqual(item.folder, "2-review-me")
        XCTAssertNil(item.epic)
        XCTAssertEqual(index.items.map(\.number), [3, 2])
        XCTAssertEqual(rows().map(\.number), [1])
        XCTAssertFalse(exists("1-tracker"))
        XCTAssertEqual(subjects(1), ["Reopen task 2"])
        assertClean()
        assertNumberInExactlyOnePlace([1, 2, 3])
    }

    /// A folder or a link at the name refuses, and nothing is touched: the
    /// row, the index file, the history and what is at the name.
    func testReopenRefusesTakenName() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Mini map")
        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        let indexFile = read("archive.jsonl")

        write("1-mini-map/keep.txt", "Someone's.\n")
        await desk.rescan()
        let head = git(["rev-parse", "HEAD"]).output
        let byFolder = await refusal { try await desk.apply(.reopen(number: 1)) }

        XCTAssertEqual(byFolder, .placeTaken("1-mini-map"))
        XCTAssertEqual(read("1-mini-map/keep.txt"), "Someone's.\n")
        XCTAssertFalse(exists("1-mini-map/task.md"))
        XCTAssertEqual(read("archive.jsonl"), indexFile)
        XCTAssertEqual(git(["rev-parse", "HEAD"]).output, head)
        XCTAssertFalse(exists(".reopen-1"))

        try fm.removeItem(atPath: tracker + "/1-mini-map")
        try fm.createSymbolicLink(atPath: tracker + "/1-mini-map", withDestinationPath: "nowhere")
        await desk.rescan()
        let linkHead = git(["rev-parse", "HEAD"]).output
        let byLink = await refusal { try await desk.apply(.reopen(number: 1)) }

        XCTAssertEqual(byLink, .placeTaken("1-mini-map"))
        XCTAssertEqual(link("1-mini-map"), "nowhere")
        XCTAssertEqual(read("archive.jsonl"), indexFile)
        XCTAssertEqual(rows().map(\.number), [1])
        XCTAssertEqual(git(["rev-parse", "HEAD"]).output, linkHead)
        XCTAssertFalse(exists(".reopen-1"))
        let index = await desk.index()
        XCTAssertNotNil(index.archive?.row(1))
    }

    /// An epic comes back alone, without the folders of its tasks; they
    /// stay in the archive and come back one by one, into it.
    func testReopenedEpicComesAloneWithoutTaskFolders() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Tracker", after: nil))
        try await addTask(desk, "Early", epic: 1)
        try await addTask(desk, "Late", epic: 1)
        _ = try await desk.apply(.renameFolder(number: 3, slug: "later"))
        _ = try await desk.apply(.setStatus(number: 2, status: .done))
        _ = try await desk.apply(.setStatus(number: 3, status: .review))
        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        let row = try XCTUnwrap(rows().first { $0.number == 1 })
        XCTAssertNotNil(show(row.commit, "1-tracker/3-later/task.md"))

        var index = try await desk.apply(.reopen(number: 1))

        let epic = try XCTUnwrap(index.item(1))
        XCTAssertTrue(epic.isEpic)
        XCTAssertEqual(epic.folder, "1-tracker")
        XCTAssertNil(epic.closed)
        let names = try fm.contentsOfDirectory(atPath: tracker + "/1-tracker")
        XCTAssertEqual(names, ["epic.md"])
        let text = try XCTUnwrap(read("1-tracker/epic.md"))
        XCTAssertFalse(text.contains("status:"), text)
        XCTAssertFalse(text.contains("closed:"), text)
        XCTAssertTrue(text.hasSuffix("reopened by the owner\n"), text)
        XCTAssertEqual(rows().map(\.number), [2, 3])
        XCTAssertEqual(rows().map(\.epic), [1, 1])
        XCTAssertEqual(subjects(1), ["Reopen epic 1"])
        assertClean()

        index = try await desk.apply(.reopen(number: 3))

        XCTAssertEqual(index.item(3)?.folder, "1-tracker/3-later")
        XCTAssertEqual(index.item(3)?.epic, 1)
        XCTAssertEqual(rows().map(\.number), [2])
        assertClean()
        assertNumberInExactlyOnePlace([1, 2, 3])
    }

    /// The number stays, and a holder the snapshot kept is gone: an old
    /// tracker's closed task went into the archive with its `session`.
    func testReopenKeepsNumberAndClearsHolder() async throws {
        write("notes.md", "")
        write(
            "7-old/task.md",
            "---\ntitle: Old\nstatus: done\norder: 1024\ncreated: 2026-11-01T10:00:00+05:00\n"
                + "closed: 2026-11-02T10:00:00+05:00\nsession: claude abc\n---\n")
        write("8-live/task.md", "---\ntitle: Live\nstatus: open\norder: 2048\n---\n")
        let desk = makeDesk()
        let before = await desk.listing().index
        XCTAssertNotNil(before.archive?.row(7))
        let row = try XCTUnwrap(rows().first)
        XCTAssertTrue(show(row.commit, "7-old/task.md")?.contains("session: claude abc") == true)
        let lastNumber = read(".last-number")

        let index = try await desk.apply(.reopen(number: 7))

        let item = try XCTUnwrap(index.item(7))
        XCTAssertEqual(item.folder, "7-old")
        XCTAssertNil(item.session)
        XCTAssertEqual(item.status, .open)
        XCTAssertEqual(item.created, "2026-11-01T10:00:00+05:00")
        XCTAssertNil(item.closed)
        XCTAssertEqual(index.items.map(\.number), [8, 7])
        XCTAssertEqual(read(".last-number"), lastNumber)
        XCTAssertEqual(index.lastNumber, 8)
        assertClean()
        assertNumberInExactlyOnePlace([7, 8])
    }

    /// Control state 5: a reopen cut short leaves the row, and whatever
    /// else is there, as it was; a temporary folder a crash left behind is
    /// taken away by the next preparation.
    func testInterruptedReopenLeavesRowAndCleansTemp() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Mini map")
        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        let indexFile = read("archive.jsonl")
        let tracker = self.tracker
        let once = Once()
        // Something takes the name while the snapshot is being readied.
        await desk.setHooks(
            .init(beforeCommit: { _, folder in
                guard folder.hasPrefix(".reopen-") else { return }
                once {
                    try? "Someone's.\n".write(
                        toFile: tracker + "/1-mini-map", atomically: false, encoding: .utf8)
                }
            }))

        let refused = await refusal { try await desk.apply(.reopen(number: 1)) }

        XCTAssertEqual(refused, .placeTaken("1-mini-map"))
        XCTAssertEqual(read("1-mini-map"), "Someone's.\n")
        XCTAssertEqual(read("archive.jsonl"), indexFile)
        XCTAssertFalse(exists(".reopen-1"))
        XCTAssertNotEqual(subjects(1), ["Reopen task 1"])
        await desk.setHooks(.init())
        try fm.removeItem(atPath: tracker + "/1-mini-map")

        // A crash with the snapshot unpacked.
        write(".reopen-1/1-mini-map/task.md", "---\ntitle: Mini map\nstatus: open\n---\n")

        let index = await makeDesk().listing().index

        XCTAssertFalse(exists(".reopen-1"))
        XCTAssertEqual(index.archive?.rows.map(\.number), [1])
        XCTAssertNil(index.item(1))
        XCTAssertEqual(read("archive.jsonl"), indexFile)
        assertClean()
        assertNumberInExactlyOnePlace([1])

        let reopened = try await makeDesk().apply(.reopen(number: 1))
        XCTAssertNotNil(reopened.item(1))
        assertClean()
        assertNumberInExactlyOnePlace([1])
    }

    /// A crash after the folder went back to its place and before the
    /// index lost its row, with nothing in the folder its snapshot has not:
    /// the folder goes again, and the row stays. One holding anything else
    /// stays live (`testAReopenCutShortKeepsAFileTheOwnerAdded`).
    func testReopenCutShortBeforeTheIndexIsUndone() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Mini map")
        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        let row = try XCTUnwrap(rows().first)
        let snapshot = try XCTUnwrap(
            TrackerHistory.show(tracker, revision: row.commit, path: "1-mini-map/task.md"))
        try fm.createDirectory(atPath: tracker + "/1-mini-map", withIntermediateDirectories: false)
        try snapshot.write(to: URL(fileURLWithPath: tracker + "/1-mini-map/task.md"))

        let index = await makeDesk().listing().index

        XCTAssertFalse(exists("1-mini-map"))
        XCTAssertNil(index.item(1))
        XCTAssertEqual(index.archive?.rows.map(\.number), [1])
        XCTAssertEqual(subjects(1), ["Archive task 1"])
        assertClean()
        assertNumberInExactlyOnePlace([1])
    }

    func testForgetTaskKeepsNumberTaken() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Mini map")
        _ = try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases))
        let commits = commitCount()

        var index = try await desk.apply(.forget(number: 1, withTasks: false))

        XCTAssertNil(index.archive?.row(1))
        XCTAssertEqual(rows(), [])
        XCTAssertEqual(fm.contents(atPath: tracker + "/archive.jsonl"), Data())
        XCTAssertEqual(commitCount(), commits + 1)
        XCTAssertEqual(subjects(1), ["Forget task 1"])
        XCTAssertEqual(read(".last-number"), "1\n")
        assertClean()

        index = try await addTask(desk, "Next")

        XCTAssertNil(index.item(1))
        XCTAssertNotNil(index.item(2))
    }

    func testForgetEpicAloneDetachesTasks() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Tracker", after: nil))
        try await addTask(desk, "A", epic: 1)
        try await addTask(desk, "B", epic: 1)
        try await addTask(desk, "Loose")
        _ = try await desk.apply(.setStatus(number: 2, status: .done))
        _ = try await desk.apply(.setStatus(number: 3, status: .dropped))
        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        _ = try await desk.apply(.setStatus(number: 4, status: .done))

        let index = try await desk.apply(.forget(number: 1, withTasks: false))

        XCTAssertEqual(rows().map(\.number), [2, 3, 4])
        XCTAssertEqual(rows().map(\.epic), [nil, nil, nil])
        XCTAssertEqual(index.archive?.rows, rows())
        XCTAssertEqual(subjects(1), ["Forget epic 1"])
        assertClean()
    }

    func testForgetEpicWithTasks() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Tracker", after: nil))
        try await addTask(desk, "A", epic: 1)
        try await addTask(desk, "B", epic: 1)
        try await addTask(desk, "Loose")
        _ = try await desk.apply(.setStatus(number: 2, status: .done))
        _ = try await desk.apply(.setStatus(number: 3, status: .dropped))
        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        _ = try await desk.apply(.setStatus(number: 4, status: .done))

        let index = try await desk.apply(.forget(number: 1, withTasks: true))

        XCTAssertEqual(rows().map(\.number), [4])
        XCTAssertEqual(index.archive?.rows.map(\.number), [4])
        XCTAssertEqual(subjects(1), ["Forget epic 1"])
        assertClean()
        // None of the numbers is given out again.
        let added = try await addTask(desk, "Fifth")
        XCTAssertNotNil(added.item(5))
    }

    /// Control state 6: the index lost after a forget comes back as last
    /// committed, without the forgotten row.
    func testIndexLostAfterForgetRecoversLastCommitted() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "First")
        try await addTask(desk, "Second")
        _ = try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases))
        _ = try await desk.apply(.setStatus(number: 2, status: .done, workflow: Self.noReleases))
        _ = try await desk.apply(.forget(number: 1, withTasks: false))
        try fm.removeItem(atPath: tracker + "/archive.jsonl")

        let index = await makeDesk().listing().index

        XCTAssertEqual(index.archive?.rows.map(\.number), [2])
        XCTAssertEqual(rows().map(\.number), [2])
        XCTAssertEqual(index.archive?.search("First", limit: nil), [])
        XCTAssertEqual(index.lastNumber, 2)
        assertClean()
    }

    func testRemoveOpenEpicDetachesArchivedTasks() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Tracker", after: nil))
        try await addTask(desk, "Archived", epic: 1)
        try await addTask(desk, "Live", epic: 1)
        _ = try await desk.apply(.setStatus(number: 2, status: .done))
        let commits = commitCount()

        let index = try await desk.apply(.remove(number: 1, withTasks: false))

        XCTAssertNil(index.item(1))
        XCTAssertEqual(index.item(3)?.folder, "3-live")
        XCTAssertEqual(rows().map(\.number), [2])
        XCTAssertEqual(rows().first?.epic, nil)
        XCTAssertEqual(index.archive?.rows, rows())
        XCTAssertEqual(commitCount(), commits + 1)
        XCTAssertEqual(subjects(1), ["Remove #1: Tracker"])
        assertClean()
    }

    func testRemoveOpenEpicWithTasksForgetsArchivedOnes() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Tracker", after: nil))
        try await addTask(desk, "Archived", epic: 1)
        try await addTask(desk, "Live", epic: 1)
        try await addTask(desk, "Loose")
        _ = try await desk.apply(.setStatus(number: 2, status: .done, workflow: Self.noReleases))
        _ = try await desk.apply(.setStatus(number: 4, status: .done, workflow: Self.noReleases))
        let commits = commitCount()

        let index = try await desk.apply(.remove(number: 1, withTasks: true))

        XCTAssertTrue(index.items.isEmpty)
        XCTAssertEqual(rows().map(\.number), [4])
        XCTAssertEqual(index.archive?.rows, rows())
        XCTAssertEqual(commitCount(), commits + 1)
        XCTAssertEqual(subjects(1), ["Remove #1 with its tasks: Tracker"])
        assertClean()
        let added = try await addTask(desk, "Fifth")
        XCTAssertNotNil(added.item(5))
    }

    /// With the index broken, whether an epic has archived tasks cannot be
    /// told: removing an epic is refused, removing a task is not.
    func testRemoveEpicRefusedWhileIndexBroken() async throws {
        write("notes.md", "")
        write("1-epic/epic.md", "---\ntitle: Epic\norder: 1024\n---\n")
        write("2-task/task.md", "---\ntitle: Task\nstatus: open\norder: 2048\n---\n")
        write("archive.jsonl", "broken\n")
        let desk = makeDesk()
        _ = await desk.listing()

        let epic = await refusal { try await desk.apply(.remove(number: 1, withTasks: false)) }
        let reopen = await refusal { try await desk.apply(.reopen(number: 3)) }
        let forget = await refusal { try await desk.apply(.forget(number: 3, withTasks: false)) }
        let task = try await desk.apply(.remove(number: 2, withTasks: false))

        XCTAssertEqual(epic, .archiveBroken)
        XCTAssertEqual(reopen, .archiveBroken)
        XCTAssertEqual(forget, .archiveBroken)
        XCTAssertNil(task.item(2))
        XCTAssertTrue(exists("1-epic/epic.md"))
        XCTAssertEqual(read("archive.jsonl"), "broken\n")
    }

    func testReopenAndForgetOfANumberNotArchived() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Live")

        let reopen = await refusal { try await desk.apply(.reopen(number: 1)) }
        let forget = await refusal { try await desk.apply(.forget(number: 9, withTasks: false)) }

        XCTAssertEqual(reopen, .noSuchItem(1))
        XCTAssertEqual(forget, .noSuchItem(9))
    }

    /// History rewritten by hand lost the snapshot: the row stays, and the
    /// reopen says why.
    func testReopenOfALostSnapshotIsRefused() async throws {
        let desk = try await createdDesk()
        let lost = String(repeating: "c", count: 40)
        let head = git(["rev-parse", "HEAD"]).output
        write(
            "archive.jsonl",
            "{\"number\":4,\"kind\":\"task\",\"status\":\"done\",\"title\":\"Old\",\"epic\":null,"
                + "\"path\":\"4-old\",\"created\":null,\"closed\":null,\"commit\":\"\(lost)\"}\n"
                // A path whose name is not the item's would come back unread.
                + "{\"number\":5,\"kind\":\"task\",\"status\":\"done\",\"title\":\"Odd\",\"epic\":null,"
                + "\"path\":\"odd\",\"created\":null,\"closed\":null,\"commit\":\"\(head)\"}\n")
        await desk.rescan()

        let refused = await refusal { try await desk.apply(.reopen(number: 4)) }
        let odd = await refusal { try await desk.apply(.reopen(number: 5)) }

        XCTAssertEqual(refused, .snapshotLost(4))
        XCTAssertEqual(odd, .writeFailed("the archive keeps item 5 at odd, not a folder of it"))
        XCTAssertEqual(rows().map(\.number), [4, 5])
        XCTAssertFalse(exists("4-old"))
        XCTAssertFalse(exists(".reopen-4"))
        XCTAssertFalse(exists("odd"))
    }
}

// MARK: The codex review of 2026-12-01

/// Findings 1, 2, 3, 5 and 6 of `2026-12-01-tracker-archive-codex-review.md`:
/// nothing the owner wrote is lost on the way into the archive or out of it,
/// and a change git refused reaches the history with the next commit.
extension TrackerArchivingTests {
    /// Finding 1: an editor saves into the folder after its last clean
    /// `git status`, as the folder is about to go. The save stays live, the
    /// archiving is undone, and the next preparation archives the folder
    /// with the save in its snapshot.
    func testAnEditSavedAsTheFolderGoesIsKept() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Mini map")
        write("1-mini-map/report.txt", "first\n")
        await desk.rescan()
        let tracker = self.tracker
        let once = Once()
        await desk.setHooks(
            .init(beforeTakingAway: { _, folder in
                once {
                    try? "later from an editor\n".write(
                        toFile: tracker + "/" + folder + "/report.txt", atomically: true, encoding: .utf8)
                }
            }))

        let closed = try await desk.apply(.setStatus(number: 1, status: .done))

        XCTAssertEqual(read("1-mini-map/report.txt"), "later from an editor\n")
        XCTAssertEqual(rows(), [])
        XCTAssertNil(closed.archive?.row(1))
        XCTAssertEqual(closed.item(1)?.status, .done)
        assertNumberInExactlyOnePlace([1])

        await desk.setHooks(.init())
        await desk.rescan()

        let row = try XCTUnwrap(rows().first)
        XCTAssertEqual(show(row.commit, "1-mini-map/report.txt"), "later from an editor")
        XCTAssertFalse(exists("1-mini-map"))
        assertClean()
        assertNumberInExactlyOnePlace([1])
    }

    /// Finding 1, the folder's place taken again while the folder was moved
    /// aside: both stay, the one moved aside under its hidden name, and the
    /// archiving is undone.
    func testAFolderMadeAgainAtTheOldPlaceKeepsBoth() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Mini map")
        write("1-mini-map/report.txt", "first\n")
        await desk.rescan()
        let tracker = self.tracker
        let once = Once()
        await desk.setHooks(
            .init(afterMovingAside: { _, folder in
                once {
                    let path = tracker + "/" + folder
                    try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
                    try? "made again\n".write(toFile: path + "/report.txt", atomically: false, encoding: .utf8)
                }
            }))

        let closed = try await desk.apply(.setStatus(number: 1, status: .done))

        XCTAssertEqual(read("1-mini-map/report.txt"), "made again\n")
        let aside = try XCTUnwrap(asideFolders().first)
        XCTAssertTrue(aside.hasPrefix(".archiving-1-"))
        XCTAssertEqual(read(aside + "/report.txt"), "first\n")
        XCTAssertTrue(read(aside + "/task.md")?.contains("status: done\n") == true)
        // What the snapshot had and the new folder lacks came back into it.
        XCTAssertTrue(read("1-mini-map/task.md")?.contains("status: done\n") == true)
        XCTAssertEqual(rows(), [])
        XCTAssertNil(closed.archive?.row(1))
        assertNumberInExactlyOnePlace([1])
    }

    /// Finding 2: a crash after the index was written, before the folder
    /// went; then the owner saves a new version of a file the snapshot
    /// has. The rollback keeps the new version, and it goes into the
    /// folder's next snapshot.
    func testRollbackKeepsAChangedTrackedFile() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/report.txt", "first\n")
        let header = try XCTUnwrap(read("1-one/task.md"))
        write("1-one/task.md", header.replacingOccurrences(of: "status: open\n", with: "status: done\n"))
        let snapshot = try TrackerHistory.commit(tracker, message: "Close task 1: One")
        let row = TrackerArchiveRow(
            number: 1, kind: .task, status: .done, title: "One", epic: nil, path: "1-one",
            created: nil, closed: nil, commit: snapshot)
        try TrackerArchive(rows: [row]).rendered().write(to: URL(fileURLWithPath: tracker + "/archive.jsonl"))
        write("1-one/report.txt", "the owner's new words\n")

        let index = await makeDesk().listing().index

        let archived = try XCTUnwrap(index.archive?.row(1))
        XCTAssertEqual(show(archived.commit, "1-one/report.txt"), "the owner's new words")
        XCTAssertFalse(exists("1-one"))
        assertClean()
        assertNumberInExactlyOnePlace([1])
    }

    /// Finding 3: a reopen cut short after the folder went back, before the
    /// index lost its row; the owner saves a new file into the folder. The
    /// folder stays live, file and all, and the reopen is finished: the row
    /// goes.
    func testAReopenCutShortKeepsAFileTheOwnerAdded() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        let closed = try await desk.apply(.setStatus(number: 1, status: .done))
        let row = try XCTUnwrap(closed.archive?.row(1))
        let snapshot = try XCTUnwrap(show(row.commit, "1-one/task.md"))
        write("1-one/task.md", snapshot.replacingOccurrences(of: "status: done\n", with: "status: open\n") + "\n")
        write("1-one/report.txt", "never in the snapshot\n")

        let index = await makeDesk().listing().index

        XCTAssertEqual(read("1-one/report.txt"), "never in the snapshot\n")
        XCTAssertEqual(index.item(1)?.status, .open)
        XCTAssertNil(index.archive?.row(1))
        XCTAssertEqual(rows(), [])
        XCTAssertEqual(subjects(1), ["Reopen task 1"])
        assertClean()
        assertNumberInExactlyOnePlace([1])
    }

    /// Finding 3, in the reopen itself: the index cannot be written, and
    /// the folder already back has a file the reopen did not put there. The
    /// folder stays, and the next preparation finishes the reopen.
    func testAReopenWhoseIndexFailsKeepsAFileAddedMeanwhile() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        let tracker = self.tracker
        let once = Once()
        await desk.setHooks(
            .init(beforeReopenIndex: { _, folder in
                once {
                    try? "saved at once\n".write(
                        toFile: tracker + "/" + folder + "/report.txt", atomically: false, encoding: .utf8)
                    // The index's temporary file cannot be made.
                    try? FileManager.default.createDirectory(
                        atPath: tracker + "/archive.jsonl.tmp", withIntermediateDirectories: false)
                }
            }))

        let refused = await refusal { try await desk.apply(.reopen(number: 1)) }

        XCTAssertNotNil(refused)
        XCTAssertEqual(read("1-one/report.txt"), "saved at once\n")
        try fm.removeItem(atPath: tracker + "/archive.jsonl.tmp")
        await desk.setHooks(.init())

        let index = await desk.listing().index

        XCTAssertEqual(read("1-one/report.txt"), "saved at once\n")
        XCTAssertEqual(index.item(1)?.status, .open)
        XCTAssertNil(index.archive?.row(1))
        XCTAssertEqual(rows(), [])
        assertClean()
        assertNumberInExactlyOnePlace([1])
    }

    /// Finding 5: a folder holding a git repository of its own is not
    /// archived: its snapshot would keep only a link to that repository.
    /// The folder stays live and closed; other closed items still go.
    func testAFolderWithANestedRepositoryStaysLive() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        try await addTask(desk, "Two")
        write("1-one/example/notes.txt", "unpublished example\n")
        try TrackerHistory.start(tracker + "/1-one/example")

        let first = try await desk.apply(.setStatus(number: 1, status: .done))

        XCTAssertEqual(first.item(1)?.status, .done)
        XCTAssertNil(first.archive?.row(1))
        XCTAssertEqual(read("1-one/example/notes.txt"), "unpublished example\n")
        XCTAssertTrue(exists("1-one/example/.git"))
        let archived = await desk.lastArchived
        XCTAssertNil(archived)

        let second = try await desk.apply(.setStatus(number: 2, status: .done))

        XCTAssertNotNil(second.archive?.row(2))
        XCTAssertFalse(exists("2-two"))
        XCTAssertNotNil(second.item(1))
        XCTAssertTrue(exists("1-one/example/.git"))
        XCTAssertEqual(rows().map(\.number), [2])
        assertNumberInExactlyOnePlace([1, 2])
    }

    /// Finding 6: «Удалить из архива» while git cannot commit. The index on
    /// disk lost the row; after git is free again the next preparation
    /// commits it, in this helper and in a new one.
    func testAForgetGitRefusedIsCommittedLater() async throws {
        for restart in [false, true] {
            try? fm.removeItem(atPath: tracker.parentPath)
            let desk = try await createdDesk()
            try await addTask(desk, "One")
            _ = try await desk.apply(.setStatus(number: 1, status: .done))
            let lock = tracker.parentPath + "/.git/index.lock"
            fm.createFile(atPath: lock, contents: Data())

            let refused = await refusal { try await desk.apply(.forget(number: 1, withTasks: false)) }

            guard case .gitFailed = refused else {
                return XCTFail("expected gitFailed, got \(String(describing: refused))")
            }
            try fm.removeItem(atPath: lock)

            let index = await (restart ? makeDesk() : desk).listing().index

            XCTAssertEqual(index.archive?.rows, [], "restart \(restart)")
            XCTAssertEqual(show("HEAD", "archive.jsonl"), "", "restart \(restart)")
            XCTAssertEqual(subjects(1), [restart ? "Commit what was left uncommitted" : "Forget task 1"])
            assertClean()
        }
    }

    /// Finding 6, «Вернуть в открытые»: the folder is back and the row gone
    /// on disk when git refuses; a new helper commits both.
    func testAReopenGitRefusedIsCommittedByTheNextHelper() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        let lock = tracker.parentPath + "/.git/index.lock"
        fm.createFile(atPath: lock, contents: Data())

        let refused = await refusal { try await desk.apply(.reopen(number: 1)) }

        guard case .gitFailed = refused else {
            return XCTFail("expected gitFailed, got \(String(describing: refused))")
        }
        try fm.removeItem(atPath: lock)

        let index = await makeDesk().listing().index

        XCTAssertEqual(index.item(1)?.status, .open)
        XCTAssertNil(index.archive?.row(1))
        XCTAssertEqual(show("HEAD", "archive.jsonl"), "")
        XCTAssertTrue(show("HEAD", "1-one/task.md")?.contains("status: open\n") == true)
        assertClean()
        assertNumberInExactlyOnePlace([1])
    }
}

// MARK: The review of the fixes, round 2

/// The review of the fixes for findings 1–6: a folder that never matches
/// its snapshot, an epic put back by hand, a rollback that cannot bring a
/// folder back, and `.last-number` lowered under a running helper.
extension TrackerArchivingTests {
    /// The folders moved aside by an archiving, by hidden name.
    private func asideFolders() -> [String] {
        ((try? fm.contentsOfDirectory(atPath: tracker)) ?? []).filter { name in
            var isFolder: ObjCBool = false
            return name.hasPrefix(".archiving-")
                && fm.fileExists(atPath: tracker + "/" + name, isDirectory: &isFolder) && isFolder.boolValue
        }
    }

    /// Every name an archiving left in `.saqlume/tracker`: folders aside, their
    /// `.place` files and the folders their files go through.
    private func asideNames() -> [String] {
        ((try? fm.contentsOfDirectory(atPath: tracker)) ?? []).filter { $0.hasPrefix(".archiving-") }.sorted()
    }

    private func inode(_ relative: String) -> UInt64 {
        var info = stat()
        return lstat(place(relative, in: tracker), &info) == 0 ? UInt64(info.st_ino) : 0
    }

    /// A folder whose `.gitattributes` makes its blobs unlike its bytes
    /// never matches its snapshot. The first try leaves it live; later
    /// preparations neither write the index nor move the folder again, so
    /// the watcher hears nothing of them. Changed, it is tried again.
    func testAFolderThatNeverMatchesItsSnapshotIsLeftAlone() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/example/.gitattributes", "* text=auto\n")
        write("1-one/example/win.txt", "a\r\nb\r\n")
        await desk.rescan()
        let tries = Calls()
        let moves = Calls()
        await desk.setHooks(
            .init(
                beforeArchiving: { _, _ in tries() },
                beforeTakingAway: { _, _ in moves() }))

        let closed = try await desk.apply(.setStatus(number: 1, status: .done))

        XCTAssertEqual(closed.item(1)?.status, .done)
        XCTAssertEqual(rows(), [])
        let index = inode("archive.jsonl")
        let commits = commitCount()
        for _ in 1...3 { await desk.rescan() }
        _ = await desk.listing()

        XCTAssertEqual(tries.value, 1)
        XCTAssertEqual(moves.value, 0)
        XCTAssertEqual(inode("archive.jsonl"), index)
        XCTAssertEqual(commitCount(), commits)
        XCTAssertEqual(read("1-one/example/win.txt"), "a\r\nb\r\n")
        XCTAssertEqual(asideFolders(), [])
        assertNumberInExactlyOnePlace([1])

        write("1-one/example/win.txt", "a\nb\n")
        await desk.rescan()

        XCTAssertEqual(rows().map(\.number), [1])
        XCTAssertFalse(exists("1-one"))
        assertClean()
    }

    /// A folder left moved aside, its place taken again, does not keep the
    /// folder now at that place from going into the archive.
    func testAFolderLeftAsideDoesNotBlockTheNextArchiving() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Mini map")
        write("1-mini-map/report.txt", "first\n")
        await desk.rescan()
        let tracker = self.tracker
        let once = Once()
        await desk.setHooks(
            .init(afterMovingAside: { _, folder in
                once {
                    let path = tracker + "/" + folder
                    try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
                    try? "made again\n".write(toFile: path + "/report.txt", atomically: false, encoding: .utf8)
                }
            }))
        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        let aside = asideFolders()
        XCTAssertEqual(aside.count, 1)

        await desk.setHooks(.init())
        await desk.rescan()

        XCTAssertEqual(rows().map(\.number), [1])
        XCTAssertFalse(exists("1-mini-map"))
        let row = try XCTUnwrap(rows().first)
        XCTAssertEqual(show(row.commit, "1-mini-map/report.txt"), "made again")
        XCTAssertEqual(asideFolders(), aside)
        XCTAssertEqual(read(aside[0] + "/report.txt"), "first\n")
    }

    /// An epic put back by hand from its snapshot, its task inside: a
    /// preparation that takes the epic's folder away as a reopen cut short
    /// keeps the task's row too. Neither number is lost.
    func testAnEpicPutBackByHandKeepsItsTasksRow() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Tracker", after: nil))
        try await addTask(desk, "Review me", epic: 1)
        await unmarked(desk, "1-tracker/2-review-me/task.md")
        _ = try await desk.apply(
            .agentStatus(number: 2, by: agent, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(
            .agentStatus(number: 2, by: agent, status: .review, slug: nil, expecting: nil))
        let closed = try await desk.apply(.setStatus(number: 1, status: .done))
        XCTAssertEqual(closed.archive?.rows.map(\.number), [1, 2])
        let commit = try XCTUnwrap(closed.archive?.row(1)?.commit)
        XCTAssertEqual(git(["checkout", commit, "--", "1-tracker"]).status, 0)
        XCTAssertTrue(exists("1-tracker/2-review-me/task.md"))

        _ = await makeDesk().listing()

        assertNumberInExactlyOnePlace([1, 2])
    }

    /// A rollback whose folder cannot come back (a file took its place
    /// while it was moved aside) leaves the index as it is: the number
    /// stays in it, and the folder moved aside stays where it is.
    func testARollbackThatCannotBringTheFolderBackKeepsTheRow() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/report.txt", "first\n")
        await desk.rescan()
        let tracker = self.tracker
        let once = Once()
        await desk.setHooks(
            .init(afterMovingAside: { _, folder in
                once {
                    FileManager.default.createFile(atPath: tracker + "/" + folder, contents: Data("a file\n".utf8))
                }
            }))

        _ = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }

        XCTAssertEqual(rows().map(\.number), [1])
        XCTAssertEqual(read("1-one"), "a file\n")
        let aside = asideFolders()
        XCTAssertEqual(aside.count, 1)
        XCTAssertEqual(aside.first.flatMap { read($0 + "/report.txt") }, "first\n")
        assertNumberInExactlyOnePlace([1])

        await desk.setHooks(.init())
        await desk.rescan()

        assertNumberInExactlyOnePlace([1])
        XCTAssertEqual(aside.first.flatMap { read($0 + "/report.txt") }, "first\n")
    }

    /// `.last-number` lowered outside a running helper, along with the
    /// folder of the highest number: the next item gets a number above the
    /// one removed, never it again.
    func testANumberLoweredOutsideIsNotGivenAgain() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "A")
        try await addTask(desk, "B")
        try await addTask(desk, "C")
        try fm.removeItem(atPath: tracker + "/3-c")
        write(".last-number", "2\n")
        await desk.rescan()

        let index = try await addTask(desk, "D")

        XCTAssertNil(index.item(3))
        XCTAssertEqual(index.item(4)?.title, "D")
        XCTAssertEqual(read(".last-number"), "4\n")
    }

    /// The same when a reading sees the lowered number first: its
    /// preparation archives a closing git refused, and the commit must not
    /// take `.last-number` lowered into `HEAD`, where no later scan would
    /// see it change.
    func testANumberLoweredBeforeAReadingIsNotGivenAgain() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "A")
        try await addTask(desk, "B")
        try await addTask(desk, "C")
        let lock = tracker.parentPath + "/.git/index.lock"
        fm.createFile(atPath: lock, contents: Data())
        let refused = await refusal { try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases)) }
        guard case .gitFailed = refused else {
            return XCTFail("expected gitFailed, got \(String(describing: refused))")
        }
        try fm.removeItem(atPath: lock)
        try fm.removeItem(atPath: tracker + "/3-c")
        write(".last-number", "2\n")

        _ = await desk.listing()

        XCTAssertEqual(rows().map(\.number), [1])
        XCTAssertEqual(show("HEAD", ".last-number"), "3")
        await desk.rescan()
        let index = try await addTask(desk, "D")

        XCTAssertNil(index.item(3))
        XCTAssertEqual(index.item(4)?.title, "D")
        XCTAssertEqual(read(".last-number"), "4\n")
    }

    /// `.last-number` removed outside, first seen by a reading whose
    /// preparation archives a closing git refused: the number written back
    /// is the highest the desk saw, in `HEAD` as on the disk.
    func testANumberRemovedBeforeAReadingComesBackWhole() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "A")
        try await addTask(desk, "B")
        try await addTask(desk, "C")
        let lock = tracker.parentPath + "/.git/index.lock"
        fm.createFile(atPath: lock, contents: Data())
        let refused = await refusal { try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases)) }
        guard case .gitFailed = refused else {
            return XCTFail("expected gitFailed, got \(String(describing: refused))")
        }
        try fm.removeItem(atPath: lock)
        try fm.removeItem(atPath: tracker + "/3-c")
        try fm.removeItem(atPath: tracker + "/.last-number")

        _ = await desk.listing()
        await desk.rescan()

        XCTAssertEqual(rows().map(\.number), [1])
        XCTAssertEqual(read(".last-number"), "3\n")
        XCTAssertEqual(show("HEAD", ".last-number"), "3")
        let index = try await addTask(desk, "D")
        XCTAssertNil(index.item(3))
        XCTAssertEqual(index.item(4)?.title, "D")
    }

    /// A lowered `.last-number` that could not be raised again gives out
    /// no number: the change is refused as `numberUnknown`. The tracker's
    /// folder is read-only for every write into it while the file holds
    /// the lowered number, so nothing raises it.
    func testANumberThatCouldNotBeRaisedGivesOutNone() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "A")
        try await addTask(desk, "B")
        try await addTask(desk, "C")
        try fm.removeItem(atPath: tracker + "/3-c")
        write(".last-number", "2\n")
        let root = tracker
        await desk.setHooks(
            .init(beforeCommit: { _, folder in
                guard folder.isEmpty else { return }
                let lowered = (try? String(contentsOfFile: root + "/.last-number", encoding: .utf8)) == "2\n"
                chmod(root, lowered ? 0o555 : 0o755)
            }))
        defer { chmod(root, 0o755) }

        let refused = await refusal { try await addTask(desk, "D") }

        guard case .numberUnknown = refused else {
            return XCTFail("expected numberUnknown, got \(String(describing: refused))")
        }
        XCTAssertFalse(exists("3-d"))
    }

    /// `.last-number` gone, not a number or empty, first seen by a reading
    /// whose preparation archives a closing git refused: no commit takes
    /// the loss into `HEAD`, and a helper begun after it gives the number
    /// out once.
    func testANumberLostBeforeAReadingIsNotGivenAgainAfterARestart() async throws {
        for lost in [nil, "abc\n", ""] as [String?] {
            try? fm.removeItem(atPath: tracker.parentPath)
            let desk = try await createdDesk()
            try await addTask(desk, "A")
            try await addTask(desk, "B")
            try await addTask(desk, "C")
            let lock = tracker.parentPath + "/.git/index.lock"
            fm.createFile(atPath: lock, contents: Data())
            let refused = await refusal { try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases)) }
            guard case .gitFailed = refused else {
                return XCTFail("expected gitFailed, got \(String(describing: refused))")
            }
            try fm.removeItem(atPath: lock)
            try fm.removeItem(atPath: tracker + "/3-c")
            if let lost {
                write(".last-number", lost)
            } else {
                try fm.removeItem(atPath: tracker + "/.last-number")
            }

            _ = await desk.listing()
            let index = try await addTask(makeDesk(), "D")

            let said = String(describing: lost)
            XCTAssertEqual(rows().map(\.number), [1], said)
            XCTAssertNil(index.item(3), said)
            XCTAssertEqual(index.item(4)?.title, "D", said)
        }
    }

    /// `.last-number` lowered while it cannot be written back (the
    /// tracker's folder read-only, its git not): the rescan's commit does
    /// not take the lowered number into `HEAD`, and a helper begun after
    /// it gives the number out once.
    func testANumberLoweredInAReadOnlyTrackerIsNotGivenAgainAfterARestart() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "A")
        try await addTask(desk, "B")
        try await addTask(desk, "C")
        try fm.removeItem(atPath: tracker + "/3-c")
        write(".last-number", "2\n")
        chmod(tracker, 0o555)
        defer { chmod(tracker, 0o755) }

        await desk.rescan()

        XCTAssertEqual(show("HEAD", ".last-number"), "3")
        chmod(tracker, 0o755)
        let index = try await addTask(makeDesk(), "D")

        XCTAssertNil(index.item(3))
        XCTAssertEqual(index.item(4)?.title, "D")
    }

    /// The same for a helper that just began: its first preparation, by a
    /// reading with nothing to do, scans nothing, and the number it found
    /// counts all the same.
    func testANumberLoweredUnderANewHelperIsNotGivenAgain() async throws {
        let first = try await createdDesk()
        try await addTask(first, "A")
        try await addTask(first, "B")
        try await addTask(first, "C")
        let desk = makeDesk()
        _ = await desk.listing()
        try fm.removeItem(atPath: tracker + "/3-c")
        write(".last-number", "2\n")
        await desk.rescan()

        let index = try await addTask(desk, "D")

        XCTAssertNil(index.item(3))
        XCTAssertEqual(index.item(4)?.title, "D")
        XCTAssertEqual(read(".last-number"), "4\n")
    }

    /// A folder by an atomic write's shape is the task's: it goes into the
    /// snapshot, and the archive takes the task with it (codex review
    /// 2026-12-06, round 3, finding 1).
    func testAFolderByAnAtomicWritesShapeGoesWithTheTask() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/assets.sb-deadbeef-A1b2C3/report.txt", "report\n")
        await desk.rescan()

        _ = try await desk.apply(.setStatus(number: 1, status: .done))

        let row = try XCTUnwrap(rows().first)
        XCTAssertEqual(show(row.commit, "1-one/assets.sb-deadbeef-A1b2C3/report.txt"), "report")
        XCTAssertFalse(exists("1-one"))
        assertClean()
    }

    /// An atomic write's file is a save going on: the folder that holds it
    /// stays live, the file in it, and goes once the save is done (round
    /// 4, findings 1 and 2).
    func testASaveGoingOnKeepsTheFolderLive() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/task.md.sb-0123abcd-AbC123", "half\n")
        await desk.rescan()

        _ = try? await desk.apply(.setStatus(number: 1, status: .done))

        XCTAssertEqual(rows(), [])
        XCTAssertEqual(read("1-one/task.md.sb-0123abcd-AbC123"), "half\n")

        try fm.removeItem(atPath: tracker + "/1-one/task.md.sb-0123abcd-AbC123")
        await desk.rescan()

        XCTAssertEqual(rows().map(\.number), [1])
        XCTAssertFalse(exists("1-one"))
    }

    /// A save that ends between git's answer and the folder being
    /// remembered as stuck tries the folder again: it is remembered as it
    /// was before git was asked (round 2, finding 1).
    func testASaveEndingAsTheFolderSticksTriesItAgain() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/task.md.sb-0123abcd-AbC123", "half\n")
        await desk.rescan()
        let tracker = self.tracker
        let once = Once()
        await desk.setHooks(
            .init(beforeSticking: { _, folder in
                once { unlink(tracker + "/" + folder + "/task.md.sb-0123abcd-AbC123") }
            }))

        _ = try? await desk.apply(.setStatus(number: 1, status: .done))
        await desk.setHooks(.init())
        await desk.rescan()

        XCTAssertEqual(rows().map(\.number), [1])
        XCTAssertFalse(exists("1-one"))
    }

    /// A save going on keeps the folder live even when the owner's own line
    /// lets git take its file: the folder does not go from under the
    /// writer (round 6, finding 1).
    func testASaveGitTakesByTheOwnersLineKeepsTheFolder() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write(".git/info/exclude", "!*.sb-*\n")
        write("1-one/task.md.sb-0123abcd-AbC123", "half\n")
        await desk.rescan()

        _ = try await desk.apply(.setStatus(number: 1, status: .done))

        XCTAssertEqual(rows(), [])
        XCTAssertTrue(exists("1-one/task.md.sb-0123abcd-AbC123"))
        try fm.removeItem(atPath: tracker + "/1-one/task.md.sb-0123abcd-AbC123")
        await desk.rescan()
        XCTAssertEqual(rows().map(\.number), [1])
    }

    /// A folder git cannot make whole (a repository of its own in it, with
    /// a changed file) is held, and not tried again until it changes
    /// (round 6, finding 6).
    func testAFolderGitCannotMakeWholeIsTriedOnceItChanges() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        let inner = tracker + "/1-one/lib"
        try fm.createDirectory(atPath: inner, withIntermediateDirectories: true)
        write("1-one/lib/a.txt", "one\n")
        for arguments in [["init", "-q"], ["add", "a.txt"], ["commit", "-q", "-m", "a"]] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: TrackerHistory.git()!)
            process.arguments = ["-C", inner, "-c", "user.name=T", "-c", "user.email=t@l"] + arguments
            process.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
            try process.run()
            process.waitUntilExit()
        }
        write("1-one/lib/a.txt", "two\n")
        await desk.rescan()
        let calls = Calls()
        await desk.setHooks(.init(beforeArchiving: { _, _ in calls() }))

        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        for _ in 0..<3 { await desk.rescan() }

        XCTAssertEqual(calls.value, 1)
        XCTAssertEqual(rows(), [])
        XCTAssertTrue(exists("1-one"))
    }

    /// A task whose snapshot would hold a `.DS_Store` an older build
    /// committed goes into the archive: the helper's first preparation
    /// takes the file out of the history.
    func testATaskWithAnOldCommittedFinderFileGoes() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/.DS_Store", "finder\n")
        _ = git(["add", "-f", "--", "1-one/.DS_Store"])
        _ = git(["commit", "-q", "-m", "Old build"])

        // The helper started again.
        let again = makeDesk()
        _ = await again.listing()
        _ = try await again.apply(.setStatus(number: 1, status: .done))

        XCTAssertEqual(rows().map(\.number), [1])
        XCTAssertFalse(exists("1-one"))
        XCTAssertEqual(git(["log", "-1", "--skip=2", "--format=%s"]).output, TrackerHistory.untrackedFinderFiles)
    }

    /// A folder git found not whole that is, by the time it is asked why,
    /// clean and as it was before git was asked is tried again: remembered
    /// as stuck, it would never be (codex review 2026-12-06, round 7,
    /// finding 3).
    func testAFolderCleanAgainAsItIsHeldIsTriedAgain() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        await desk.rescan()
        let tracker = self.tracker
        let folder = tracker + "/1-one"
        let file = folder + "/task.md.sb-0123abcd-AbC123"
        let made = Once()
        let gone = Once()
        let times = Times()
        await desk.setHooks(
            .init(
                beforeSnapshotCheck: { _, _ in
                    made {
                        times.keep(folder)
                        FileManager.default.createFile(atPath: file, contents: Data("half\n".utf8))
                    }
                },
                beforeHolding: { _, _ in
                    // Gone, and the folder's own times as they were.
                    gone {
                        unlink(file)
                        times.put(folder)
                    }
                }))

        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        await desk.setHooks(.init())
        XCTAssertEqual(rows(), [])
        await desk.rescan()

        XCTAssertEqual(rows().map(\.number), [1])
        XCTAssertFalse(exists("1-one"))
    }

    /// An atomic write's file made while the folder is moved aside is a
    /// save going on: the folder comes back with it (round 3, finding 2).
    func testASaveMadeAsTheFolderGoesKeepsIt() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        await desk.rescan()
        let tracker = self.tracker
        let once = Once()
        await desk.setHooks(
            .init(afterMovingAside: { _, _ in
                once {
                    // The folder, not the file of its place beside it.
                    let names = (try? FileManager.default.contentsOfDirectory(atPath: tracker)) ?? []
                    guard
                        let aside = names.first(where: { name in
                            var folder: ObjCBool = false
                            return name.hasPrefix(".archiving-1-")
                                && FileManager.default.fileExists(atPath: tracker + "/" + name, isDirectory: &folder)
                                && folder.boolValue
                        })
                    else { return }
                    try? "half\n".write(
                        toFile: tracker + "/" + aside + "/task.md.sb-0123abcd-AbC123", atomically: false,
                        encoding: .utf8)
                }
            }))

        _ = try? await desk.apply(.setStatus(number: 1, status: .done))

        XCTAssertEqual(rows(), [])
        XCTAssertEqual(read("1-one/task.md.sb-0123abcd-AbC123"), "half\n")
    }

    /// A snapshot taken before the history left an atomic write's file out
    /// holds it; the reopen lays the folder out without it, and the folder
    /// goes into the archive again. The first snapshot keeps its bytes
    /// (round 2, finding 4).
    func testAReopenDropsAnAtomicWritesFileAnOldSnapshotHolds() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        let closed = try XCTUnwrap(rows().first)
        // The snapshot an older build made: the folder with the files of an
        // atomic write in it. The archive of this one keeps such a folder
        // live, so the commit is made by hand and the row points at it.
        write("half", "half\n")
        let blob = git(["hash-object", "-w", "half"]).output
        try fm.removeItem(atPath: tracker + "/half")
        XCTAssertEqual(git(["read-tree", closed.commit]).status, 0)
        for file in ["1-one/task.md.sb-0123abcd-AbC123", "1-one/assets/img.png.sb-0123abcd-AbC123"] {
            XCTAssertEqual(git(["update-index", "--add", "--cacheinfo", "100644,\(blob),tracker/\(file)"]).status, 0)
        }
        let tree = git(["write-tree"]).output
        let older = git(["commit-tree", tree, "-p", closed.commit, "-m", "An older snapshot"]).output
        XCTAssertEqual(git(["read-tree", "HEAD"]).status, 0)
        let index = try XCTUnwrap(read(TrackerArchive.fileName))
        write(TrackerArchive.fileName, index.replacingOccurrences(of: closed.commit, with: older))
        XCTAssertEqual(git(["commit", "-q", "-a", "-m", "An older index"]).status, 0)
        await desk.rescan()
        let first = try XCTUnwrap(rows().first)
        XCTAssertEqual(first.commit, older)
        XCTAssertEqual(show(first.commit, "1-one/task.md.sb-0123abcd-AbC123"), "half")

        _ = try await desk.apply(.reopen(number: 1))
        XCTAssertFalse(exists("1-one/task.md.sb-0123abcd-AbC123"))
        XCTAssertFalse(exists("1-one/assets/img.png.sb-0123abcd-AbC123"))
        _ = try await desk.apply(.setStatus(number: 1, status: .done))

        XCTAssertEqual(rows().map(\.number), [1])
        XCTAssertFalse(exists("1-one"))
        XCTAssertEqual(show(first.commit, "1-one/task.md.sb-0123abcd-AbC123"), "half")
    }

    /// A closed folder whose snapshot stays incomplete for a file git
    /// ignores is tried once, not on every rescan the attempt's own git
    /// wakes; changed, it is tried again.
    func testAFolderWithAnIgnoredFileIsTriedOnce() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/.gitignore", "*.log\n")
        write("1-one/x.log", "x\n")
        await desk.rescan()
        let tries = Calls()
        await desk.setHooks(.init(beforeArchiving: { _, _ in tries() }))

        _ = try? await desk.apply(.setStatus(number: 1, status: .done))
        let commits = commitCount()
        for _ in 1...3 { await desk.rescan() }
        _ = await desk.listing()

        XCTAssertEqual(tries.value, 1)
        XCTAssertEqual(commitCount(), commits)
        XCTAssertEqual(rows(), [])
        XCTAssertEqual(read("1-one/x.log"), "x\n")

        try fm.removeItem(atPath: tracker + "/1-one/x.log")
        await desk.rescan()

        XCTAssertEqual(rows().map(\.number), [1])
        XCTAssertFalse(exists("1-one"))
        assertClean()
    }
}

// Round 10 of the commit race review: what the review of the reviewed
// verdicts found.
extension TrackerArchivingTests {
    private func makeRepository(_ inner: String, file: String) throws {
        for arguments in [["init", "-q"], ["add", "--", file], ["commit", "-q", "-m", "Local"]] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: try XCTUnwrap(TrackerHistory.git()))
            process.arguments = ["-C", inner, "-c", "user.name=T", "-c", "user.email=t@local"] + arguments
            process.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
            try process.run()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
        }
    }

    /// A repository of its own named `.DS_Store`, which a history holds
    /// as a gitlink, is no Finder's file: the start leaves it tracked, and
    /// the close does not take the folder with its changed file.
    func testARepositoryNamedAsTheFindersFileStaysTracked() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        let hidden = "1-one/.DS_Store"
        write(hidden + "/unique", "initial\n")
        try makeRepository(tracker + "/" + hidden, file: "unique")
        XCTAssertEqual(git(["add", "-f", "--", hidden]).status, 0)
        XCTAssertEqual(git(["commit", "-qm", "Old build"]).status, 0)
        XCTAssertTrue(git(["ls-tree", "HEAD", "--", hidden]).output.hasPrefix("160000 "))
        write(hidden + "/unique", "only on this disk\n")

        let again = makeDesk()
        _ = await again.listing()
        XCTAssertTrue(git(["ls-tree", "HEAD", "--", hidden]).output.hasPrefix("160000 "))
        _ = try await again.apply(.setStatus(number: 1, status: .done))

        XCTAssertEqual(read(hidden + "/unique"), "only on this disk\n")
        XCTAssertEqual(rows().map(\.number), [])
    }

    /// The owner's line that lets git take a save holds a save in a
    /// subfolder too, and the close goes once it is gone.
    func testASaveInASubfolderGitTakesKeepsTheFolder() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write(".git/info/exclude", "!*.sb-*\n")
        let save = "1-one/assets/img.sb-deadbeef-ABC123"
        write(save, "half\n")
        await desk.rescan()
        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        XCTAssertEqual(rows().map(\.number), [])
        XCTAssertTrue(exists(save))

        try fm.removeItem(atPath: tracker + "/" + save)
        await desk.rescan()
        XCTAssertEqual(rows().map(\.number), [1])
    }

    /// A folder named `.DS_Store` is the task's own, not the Finder's file:
    /// a save in it holds the close, the close goes once it is gone, and
    /// the snapshot keeps the folder's files.
    func testAFolderNamedAsTheFindersFileIsTheTasksOwn() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        let save = "1-one/.DS_Store/note.sb-deadbeef-ABC123"
        write("1-one/.DS_Store/kept.txt", "only here\n")
        write(save, "writing\n")
        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        XCTAssertEqual(rows(), [])
        XCTAssertTrue(exists(save))

        try fm.removeItem(atPath: tracker + "/" + save)
        await desk.rescan()
        XCTAssertEqual(rows().map(\.number), [1])
        let row = try XCTUnwrap(rows().first)
        XCTAssertEqual(show(row.commit, "1-one/.DS_Store/kept.txt"), "only here")
    }

    /// A folder git cannot make whole goes once the repository in it
    /// leaves.
    func testAFolderGitCannotMakeWholeGoesOnceItIsWhole() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        let inner = tracker + "/1-one/lib"
        write("1-one/lib/a.txt", "one\n")
        try makeRepository(inner, file: "a.txt")
        write("1-one/lib/a.txt", "two\n")
        await desk.rescan()
        let calls = Calls()
        await desk.setHooks(.init(beforeArchiving: { _, _ in calls() }))

        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        for _ in 0..<3 { await desk.rescan() }
        XCTAssertEqual(calls.value, 1)
        XCTAssertEqual(rows(), [])

        let moved = project + "/moved-out"
        try fm.moveItem(atPath: inner, toPath: moved)
        await desk.rescan()
        XCTAssertGreaterThan(calls.value, 1)
        XCTAssertEqual(rows().map(\.number), [1])
        XCTAssertEqual(try String(contentsOfFile: moved + "/a.txt", encoding: .utf8), "two\n")
    }

    /// A `.DS_Store` staged before the history began stays out of its
    /// first commit, and the first close goes.
    func testAFindersFileStagedBeforeTheHistoryLetsTheFirstCloseGo() async throws {
        write("1-one/task.md", "---\ntitle: One\nstatus: open\norder: 1024\n---\nRequest\n")
        write("1-one/.DS_Store", "Finder metadata")
        XCTAssertEqual(git(["init", "-q"]).status, 0)
        XCTAssertEqual(git(["add", "-f", "--", "1-one/.DS_Store"]).status, 0)
        let desk = makeDesk()
        _ = await desk.listing()
        XCTAssertNil(show("HEAD", "1-one/.DS_Store"))
        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        await desk.rescan()
        XCTAssertEqual(rows().map(\.number), [1])
    }
}

// Round 12 of the commit race review.
extension TrackerArchivingTests {
    /// A task whose committed `.DS_Store` the Finder wrote again goes at
    /// its close.
    func testATaskWhoseFindersFileWasWrittenAgainGoes() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/.DS_Store", "finder\n")
        XCTAssertEqual(git(["add", "-f", "--", "1-one/.DS_Store"]).status, 0)
        XCTAssertEqual(git(["commit", "-qm", "Old build"]).status, 0)
        write("1-one/.DS_Store", "finder, written again\n")

        let again = makeDesk()
        _ = await again.listing()
        _ = try await again.apply(.setStatus(number: 1, status: .done))
        await again.rescan()

        XCTAssertEqual(rows().map(\.number), [1])
        XCTAssertNil(show("HEAD", "1-one/.DS_Store"))
    }

    /// The Finder's file in another case is the Finder's to git and to
    /// the archive alike: it does not hold the close.
    func testAFindersFileInAnotherCaseDoesNotHoldTheClose() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/.ds_store", "lower\n")
        await desk.rescan()
        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        await desk.rescan()
        XCTAssertEqual(rows().map(\.number), [1])
    }
}

// Round 13 of the commit race review.
extension TrackerArchivingTests {
    /// A name Foundation folds to `.DS_Store` (`ſ` for `s`) is no Finder's
    /// file to git, nor to the archive: the close goes with it in its
    /// snapshot, and a closed task does not come back.
    func testANameThatFoldsToTheFindersIsTheTasksOwn() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        let name = "1-one/.D\u{17F}_Store"
        write(name, "owner's notes\n")
        await desk.rescan()
        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        await desk.rescan()
        let again = makeDesk()
        _ = await again.listing()
        await again.rescan()
        XCTAssertEqual(rows().map(\.number), [1])
        let row = try XCTUnwrap(rows().first)
        XCTAssertEqual(show(row.commit, name), "owner's notes")
    }

    /// Such a file written as the folder goes keeps the folder.
    func testANameThatFoldsToTheFindersWrittenAsTheFolderGoesStays() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        let tracker = self.tracker
        await desk.setHooks(.init(beforeTakingAway: { _, folder in
            try? "owner's late words\n".write(
                toFile: tracker + "/" + folder + "/.D\u{17F}_Store", atomically: false, encoding: .utf8)
        }))
        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        XCTAssertEqual(read("1-one/.D\u{17F}_Store"), "owner's late words\n")
    }

    /// With `core.ignorecase` off the excludes line still leaves out the
    /// Finder's file in another case.
    func testAFindersFileInAnotherCaseGoesWhenGitTellsCase() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        XCTAssertEqual(git(["config", "core.ignorecase", "false"]).status, 0)
        write("1-one/.ds_store", "lower\n")
        await desk.rescan()
        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        await desk.rescan()
        XCTAssertEqual(rows().map(\.number), [1])
    }

    // MARK: A write into the folder as it goes (task 174)

    /// A writer holding the folder open (a shell whose working folder it
    /// is) writes a new file into it after the folder moved aside was
    /// found as its snapshot holds it, before it is deleted. The write
    /// stays: the folder comes back with it, and the next preparation
    /// archives it with the write in its snapshot.
    func testAFileWrittenIntoTheFolderAsideBeforeItGoesIsKept() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Mini map")
        write("1-mini-map/report.txt", "first\n")
        await desk.rescan()
        let once = Once()
        await desk.setHooks(
            .init(beforeTakingApart: { [tracker] _, _ in
                once { writeAside(tracker, "late.txt", "written through the folder\n") }
            }))

        let closed = try await desk.apply(.setStatus(number: 1, status: .done))

        XCTAssertEqual(read("1-mini-map/late.txt"), "written through the folder\n")
        XCTAssertEqual(read("1-mini-map/report.txt"), "first\n")
        XCTAssertTrue(read("1-mini-map/task.md")?.contains("status: done\n") == true)
        XCTAssertEqual(rows(), [])
        XCTAssertNil(closed.archive?.row(1))
        XCTAssertEqual(asideFolders(), [])
        assertNumberInExactlyOnePlace([1])

        await desk.setHooks(.init())
        await desk.rescan()

        let row = try XCTUnwrap(rows().first)
        XCTAssertEqual(show(row.commit, "1-mini-map/late.txt"), "written through the folder")
        XCTAssertFalse(exists("1-mini-map"))
        XCTAssertEqual(asideNames(), [])
        assertClean()
    }

    /// A writer holding a file of the folder open writes it over after the
    /// folder moved aside was found as its snapshot holds it. The new bytes
    /// stay.
    func testAFileWrittenOverAsideBeforeItGoesIsKept() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Mini map")
        write("1-mini-map/report.txt", "first\n")
        await desk.rescan()
        let once = Once()
        await desk.setHooks(
            .init(beforeTakingApart: { [tracker] _, _ in
                once { writeAside(tracker, "report.txt", "second\n") }
            }))

        _ = try await desk.apply(.setStatus(number: 1, status: .done))

        XCTAssertEqual(read("1-mini-map/report.txt"), "second\n")
        XCTAssertEqual(rows(), [])
        assertNumberInExactlyOnePlace([1])

        await desk.setHooks(.init())
        await desk.rescan()

        let row = try XCTUnwrap(rows().first)
        XCTAssertEqual(show(row.commit, "1-mini-map/report.txt"), "second")
        XCTAssertEqual(asideNames(), [])
    }

    /// A writer holding a file of the folder open writes through it after
    /// the file was compared on its way out, before its name went. The
    /// last look, after the name is gone, sees it: the file is made again
    /// with the new bytes, and the folder comes back.
    func testAWriteThroughAnOpenFileAsItsNameGoesIsKept() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Mini map")
        write("1-mini-map/report.txt", "first\n")
        await desk.rescan()
        let writer = HeldFile()
        await desk.setHooks(
            .init(
                beforeTakingApart: { [tracker] _, _ in writer.open(asideFile(tracker, "report.txt")) },
                beforeUnlinkingTaken: { _, file in
                    if file == "1-mini-map/report.txt" { writer.write("through the descriptor\n") }
                }))

        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        writer.close()

        XCTAssertEqual(read("1-mini-map/report.txt"), "through the descriptor\n")
        XCTAssertTrue(read("1-mini-map/task.md")?.contains("status: done\n") == true)
        XCTAssertEqual(rows(), [])
        XCTAssertEqual(asideNames(), [])
        assertNumberInExactlyOnePlace([1])

        await desk.setHooks(.init())
        await desk.rescan()

        let row = try XCTUnwrap(rows().first)
        XCTAssertEqual(show(row.commit, "1-mini-map/report.txt"), "through the descriptor")
        XCTAssertFalse(exists("1-mini-map"))
        XCTAssertEqual(asideNames(), [])
    }

    /// A writer holding the folder open makes a file in it after it was
    /// listed on its way out: `rmdir` keeps the folder, and it comes back
    /// with the new file and with the files that already went.
    func testAFileMadeAfterTheFolderWasListedIsKept() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Mini map")
        write("1-mini-map/report.txt", "first\n")
        await desk.rescan()
        let once = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, _ in
                once { writeAside(tracker, "zz-late.txt", "made after the listing\n") }
            }))

        _ = try await desk.apply(.setStatus(number: 1, status: .done))

        XCTAssertEqual(read("1-mini-map/zz-late.txt"), "made after the listing\n")
        XCTAssertEqual(read("1-mini-map/report.txt"), "first\n")
        XCTAssertTrue(read("1-mini-map/task.md")?.contains("status: done\n") == true)
        XCTAssertEqual(rows(), [])
        XCTAssertEqual(asideNames(), [])
        assertNumberInExactlyOnePlace([1])

        await desk.setHooks(.init())
        await desk.rescan()

        let row = try XCTUnwrap(rows().first)
        XCTAssertEqual(show(row.commit, "1-mini-map/zz-late.txt"), "made after the listing")
        XCTAssertFalse(exists("1-mini-map"))
    }

    /// A file written through its descriptor as its name went, whose name
    /// a writer took again meanwhile: both stay, the new one at its name,
    /// the one written through the descriptor in the trash.
    func testAWriteThroughAnOpenFileWhoseNameWasTakenStaysInTheTrash() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Mini map")
        write("1-mini-map/report.txt", "first\n")
        await desk.rescan()
        let writer = HeldFile()
        await desk.setHooks(
            .init(
                beforeTakingApart: { [tracker] _, _ in writer.open(asideFile(tracker, "report.txt")) },
                beforeUnlinkingTaken: { [tracker] _, file in
                    guard file == "1-mini-map/report.txt" else { return }
                    writer.write("through the descriptor\n")
                    writeAside(tracker, "report.txt", "made by name\n")
                }))

        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        writer.close()

        XCTAssertEqual(read("1-mini-map/report.txt"), "made by name\n")
        XCTAssertEqual(rows(), [])
        let trash = try XCTUnwrap(asideNames().first)
        XCTAssertTrue(trash.hasSuffix(".trash"))
        XCTAssertEqual(asideNames(), [trash])
        XCTAssertEqual(read(trash + "/report.txt"), "through the descriptor\n")
        assertNumberInExactlyOnePlace([1])

        await desk.setHooks(.init())
        await desk.rescan()

        XCTAssertEqual(rows().map(\.number), [1])
        XCTAssertEqual(read(trash + "/report.txt"), "through the descriptor\n")
    }

    /// A folder with a folder and a link in it goes whole, file by file,
    /// and leaves nothing of its archiving behind.
    func testAFolderWithAFolderAndALinkGoesWhole() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Mini map")
        write("1-mini-map/notes/deep/report.txt", "first\n")
        try fm.createSymbolicLink(atPath: tracker + "/1-mini-map/notes/latest", withDestinationPath: "deep/report.txt")
        await desk.rescan()

        let closed = try await desk.apply(.setStatus(number: 1, status: .done))

        let row = try XCTUnwrap(closed.archive?.row(1))
        XCTAssertEqual(show(row.commit, "1-mini-map/notes/deep/report.txt"), "first")
        XCTAssertEqual(show(row.commit, "1-mini-map/notes/latest"), "deep/report.txt")
        XCTAssertFalse(exists("1-mini-map"))
        XCTAssertEqual(asideNames(), [])
        assertClean()
    }

    // MARK: Review of task 174 (codex 2026-12-07)

    /// Finding 1: a writer changes a piece of the file already read while
    /// the last look reads the rest. The reading is not taken half old,
    /// half new: the new bytes stay.
    func testAWriteDuringTheLastReadingIsKept() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/report.txt", asciiRepeating("A", count: 128 * 1024))
        await desk.rescan()
        let writer = HeldFile()
        let once = Once()
        await desk.setHooks(
            .init(
                beforeTakingApart: { [tracker] _, _ in writer.open(asideFile(tracker, "report.txt")) },
                afterReadingPiece: { file in
                    var info = stat()
                    guard fstat(file, &info) == 0, info.st_nlink == 0 else { return }
                    once { writer.put("B", at: 0) }
                }))

        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        writer.close()

        XCTAssertEqual(read("1-one/report.txt")?.first, "B")
        XCTAssertEqual(rows(), [])
        XCTAssertEqual(asideNames(), [])
        assertNumberInExactlyOnePlace([1])
    }

    /// Finding 2: an editor saves under a name the rollback is about to
    /// bring back from the snapshot. The save stays.
    func testASaveAsTheRollbackBringsAFileBackStays() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/a.txt", "snapshot\n")
        await desk.rescan()
        let path = tracker + "/1-one/a.txt"
        TrackerHistory.restoringHook.withLock {
            $0 = { place in
                if place == "a.txt" { try? "saved by an editor\n".write(toFile: path, atomically: true, encoding: .utf8) }
            }
        }
        defer { TrackerHistory.restoringHook.withLock { $0 = nil } }
        let once = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, _ in
                once { writeAside(tracker, "zz-new.txt", "keeps the folder\n") }
            }))

        _ = try await desk.apply(.setStatus(number: 1, status: .done))

        XCTAssertEqual(read("1-one/zz-new.txt"), "keeps the folder\n")
        XCTAssertEqual(read("1-one/a.txt"), "saved by an editor\n")
        XCTAssertEqual(rows(), [])
        assertNumberInExactlyOnePlace([1])
    }

    /// Finding 3: a writer saves a file under the name of a folder that
    /// already went. The rollback passes the folder's files over, the
    /// writer's file stays, and other tasks are changed as ever.
    func testAFileAtTheNameOfAFolderThatWentDoesNotStopTheTracker() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/aaa/old.txt", "old\n")
        write("1-one/b.txt", "b\n")
        await desk.rescan()
        let once = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, file in
                guard file == "1-one/b.txt" else { return }
                once {
                    writeAside(tracker, "aaa", "a file now\n")
                    writeAside(tracker, "zz-new.txt", "keeps the folder\n")
                }
            }))

        _ = try await desk.apply(.setStatus(number: 1, status: .done))

        XCTAssertEqual(read("1-one/aaa"), "a file now\n")
        XCTAssertEqual(read("1-one/b.txt"), "b\n")
        XCTAssertEqual(rows(), [])
        assertNumberInExactlyOnePlace([1])

        await desk.setHooks(.init())
        try await addTask(desk, "Two")
        let listed = await makeDesk().listing()
        XCTAssertNotNil(listed.index.item(2))
    }

    /// Finding 4: on a volume that cannot rename only where nothing is, a
    /// file goes back by a link, never over a file a writer made at its
    /// name meanwhile.
    func testWithoutAnExclusiveRenameAFileTakenOutNeverGoesOverAnother() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Mini map")
        write("1-mini-map/report.txt", "first\n")
        await desk.rescan()
        let writer = HeldFile()
        await desk.setHooks(
            .init(
                beforeTakingApart: { [tracker] _, _ in writer.open(asideFile(tracker, "report.txt")) },
                beforeUnlinkingTaken: { [tracker] _, file in
                    guard file == "1-mini-map/report.txt" else { return }
                    writer.write("through the descriptor\n")
                    writeAside(tracker, "report.txt", "made by name\n")
                },
                cannotRenameExclusively: true))

        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        writer.close()

        XCTAssertEqual(read("1-mini-map/report.txt"), "made by name\n")
        let trash = try XCTUnwrap(asideNames().first)
        XCTAssertEqual(read(trash + "/report.txt"), "through the descriptor\n")
    }

    /// Findings 4 and 10, a volume without clones: a file written after its
    /// name went comes back by a copy, with its mode.
    func testAFileWrittenAsItsNameGoesComesBackByACopyWithItsMode() async throws {
        try await assertCopiedBack(exclusive: true)
    }

    /// The same on a volume that cannot rename only where nothing is: the
    /// copy goes back by a link.
    func testWithoutAnExclusiveRenameACopyGoesBackByALink() async throws {
        try await assertCopiedBack(exclusive: false)
    }

    private func assertCopiedBack(exclusive: Bool, line: UInt = #line) async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Mini map")
        write("1-mini-map/report.txt", "first\n")
        XCTAssertEqual(chmod(tracker + "/1-mini-map/report.txt", 0o666), 0, line: line)
        await desk.rescan()
        let writer = HeldFile()
        await desk.setHooks(
            .init(
                beforeTakingApart: { [tracker] _, _ in writer.open(asideFile(tracker, "report.txt")) },
                beforeUnlinkingTaken: { _, file in
                    if file == "1-mini-map/report.txt" { writer.write("saved\n") }
                },
                cannotClone: true, cannotRenameExclusively: !exclusive))

        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        writer.close()

        XCTAssertEqual(read("1-mini-map/report.txt"), "saved\n", line: line)
        var info = stat()
        XCTAssertEqual(lstat(tracker + "/1-mini-map/report.txt", &info), 0, line: line)
        XCTAssertEqual(info.st_mode & 0o777, 0o666, line: line)
        XCTAssertEqual(asideNames(), [], line: line)
    }

    /// Finding 10, with a clone: the file comes back with its mode.
    func testAFileWrittenAsItsNameGoesComesBackWithItsMode() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Mini map")
        write("1-mini-map/report.txt", "first\n")
        XCTAssertEqual(chmod(tracker + "/1-mini-map/report.txt", 0o666), 0)
        await desk.rescan()
        let writer = HeldFile()
        await desk.setHooks(
            .init(
                beforeTakingApart: { [tracker] _, _ in writer.open(asideFile(tracker, "report.txt")) },
                beforeUnlinkingTaken: { _, file in
                    if file == "1-mini-map/report.txt" { writer.write("saved\n") }
                }))

        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        writer.close()

        XCTAssertEqual(read("1-mini-map/report.txt"), "saved\n")
        var info = stat()
        XCTAssertEqual(lstat(tracker + "/1-mini-map/report.txt", &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o666)
    }

    /// Finding 7: the folder is made again at its place while the folder
    /// moved aside is taken apart. The archiving does not stand: the number
    /// stays live only, the new folder keeps its own file, and gets what
    /// the snapshot has.
    func testAFolderMadeAgainAsTheOldOneIsTakenApartKeepsTheNumberLive() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/a.txt", "original\n")
        await desk.rescan()
        let once = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, _ in
                once {
                    let path = tracker + "/1-one"
                    try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
                    try? "a sync's own\n".write(toFile: path + "/saved.txt", atomically: true, encoding: .utf8)
                }
            }))

        _ = try await desk.apply(.setStatus(number: 1, status: .done))

        XCTAssertEqual(read("1-one/saved.txt"), "a sync's own\n")
        XCTAssertEqual(read("1-one/a.txt"), "original\n")
        XCTAssertTrue(read("1-one/task.md")?.contains("status: done\n") == true)
        XCTAssertEqual(rows(), [])
        assertNumberInExactlyOnePlace([1])
    }

    /// Finding 7: the folder moved aside changes and its place is taken
    /// again as it is taken apart. It stays aside, whole again: what went
    /// of it before it was kept comes back into it.
    func testAFolderKeptAsideAsItIsTakenApartIsWholeAgain() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/a.txt", "original\n")
        await desk.rescan()
        let once = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, _ in
                once {
                    let path = tracker + "/1-one"
                    try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
                    try? "a sync's own\n".write(toFile: path + "/saved.txt", atomically: true, encoding: .utf8)
                    writeAside(tracker, "zz-late.txt", "late\n")
                }
            }))

        _ = try await desk.apply(.setStatus(number: 1, status: .done))

        let aside = try XCTUnwrap(asideFolders().first)
        XCTAssertEqual(read(aside + "/zz-late.txt"), "late\n")
        XCTAssertEqual(read(aside + "/a.txt"), "original\n")
        XCTAssertTrue(read(aside + "/task.md")?.contains("status: done\n") == true)
        XCTAssertEqual(read("1-one/saved.txt"), "a sync's own\n")
        XCTAssertEqual(rows(), [])
    }

    /// Finding 8: a writer renames a folder inside the folder while it is
    /// taken apart, from within it. That is a change, not a failure: the
    /// folder comes back with the renamed folder, and nothing is refused.
    func testAFolderRenamedInsideAsItIsTakenApartIsAChange() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/a.txt", "a\n")
        write("1-one/notes/z.txt", "z\n")
        await desk.rescan()
        let once = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, file in
                guard file == "1-one/notes/z.txt" else { return }
                once {
                    XCTAssertEqual(rename(asideFile(tracker, "notes"), asideFile(tracker, "drafts")), 0)
                    writeAside(tracker, "drafts/z.txt", "new notes\n")
                }
            }))

        let failure = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }

        XCTAssertNil(failure)
        XCTAssertEqual(read("1-one/drafts/z.txt"), "new notes\n")
        XCTAssertEqual(read("1-one/a.txt"), "a\n")
        XCTAssertEqual(rows(), [])
        assertNumberInExactlyOnePlace([1])
    }

    /// Finding 9: the Finder writes its file into the folder after it was
    /// listed. That file goes, and so does the folder.
    func testAFindersFileMadeAsTheFolderIsTakenApartDoesNotKeepIt() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/a.txt", "a\n")
        await desk.rescan()
        let once = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, _ in
                once { writeAside(tracker, ".DS_Store", "finder\n") }
            }))

        let closed = try await desk.apply(.setStatus(number: 1, status: .done))

        XCTAssertNotNil(closed.archive?.row(1))
        XCTAssertFalse(exists("1-one"))
        XCTAssertEqual(asideNames(), [])
    }

    /// Finding 11: a folder of someone else's by a name like a trash's is
    /// not taken away by the next preparation; an empty trash is, and one
    /// with a file in it stays.
    func testOnlyAnEmptyTrashOfTheDesksOwnGoes() async throws {
        _ = try await createdDesk()
        for name in [
            ".archiving-personal.trash", ".archiving-1-personalnotes.trash", ".archiving-01-abc.trash",
            ".archiving-0-abc.trash",
            ".archiving-1-abc.trash", ".archiving-2-xyz.trash",
        ] {
            try fm.createDirectory(atPath: tracker + "/" + name, withIntermediateDirectories: false)
        }
        write(".archiving-2-xyz.trash/report.txt", "kept\n")

        _ = await makeDesk().listing()

        XCTAssertTrue(exists(".archiving-personal.trash"))
        XCTAssertTrue(exists(".archiving-1-personalnotes.trash"))
        XCTAssertTrue(exists(".archiving-01-abc.trash"))
        XCTAssertTrue(exists(".archiving-0-abc.trash"))
        XCTAssertFalse(exists(".archiving-1-abc.trash"))
        XCTAssertEqual(read(".archiving-2-xyz.trash/report.txt"), "kept\n")
    }

    /// Finding 12: a folder inside swapped for a link to a folder outside
    /// as the folder is taken apart. Nothing outside is touched, and the
    /// folder comes back.
    func testAFolderSwappedForALinkLeadsNowhereOutside() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/a.txt", "a\n")
        write("1-one/notes/z.txt", "z\n")
        await desk.rescan()
        let outside = project + "/outside"
        try fm.createDirectory(atPath: outside, withIntermediateDirectories: true)
        try "z\n".write(toFile: outside + "/z.txt", atomically: false, encoding: .utf8)
        let once = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, file in
                guard file == "1-one/a.txt" else { return }
                once {
                    let notes = asideFile(tracker, "notes")
                    XCTAssertEqual(rename(notes, notes + "-old"), 0)
                    XCTAssertEqual(symlink(outside, notes), 0)
                }
            }))

        _ = try await desk.apply(.setStatus(number: 1, status: .done))

        XCTAssertEqual(try String(contentsOfFile: outside + "/z.txt", encoding: .utf8), "z\n")
        XCTAssertEqual(rows(), [])
        assertNumberInExactlyOnePlace([1])
    }

    /// A link whose target a writer changed as the folder is taken apart
    /// comes back with the new target (the review's mutation M5).
    func testALinkChangedAsTheFolderIsTakenApartIsKept() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/notes/a.txt", "a\n")
        write("1-one/notes/b.txt", "b\n")
        try fm.createSymbolicLink(atPath: tracker + "/1-one/notes/latest", withDestinationPath: "a.txt")
        await desk.rescan()
        let once = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, file in
                guard file == "1-one/notes/a.txt" else { return }
                once {
                    let latest = asideFile(tracker, "notes/latest")
                    XCTAssertEqual(unlink(latest), 0)
                    XCTAssertEqual(symlink("b.txt", latest), 0)
                }
            }))

        _ = try await desk.apply(.setStatus(number: 1, status: .done))

        XCTAssertEqual(link("1-one/notes/latest"), "b.txt")
        XCTAssertEqual(rows(), [])
        XCTAssertEqual(asideNames(), [])
    }

    // MARK: Review of task 174, round 2 (codex 2026-12-07)

    /// Round 2, finding 1: a writer changes a piece already read and puts
    /// the file's time of change back, as a sync keeping the source's time
    /// does. The new byte stays.
    func testAWriteThatPutsTheTimeBackIsKept() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/report.txt", asciiRepeating("A", count: 128 * 1024))
        await desk.rescan()
        let writer = HeldFile()
        let once = Once()
        await desk.setHooks(
            .init(
                beforeTakingApart: { [tracker] _, _ in writer.open(asideFile(tracker, "report.txt")) },
                afterReadingPiece: { file in
                    var info = stat()
                    guard fstat(file, &info) == 0, info.st_nlink == 0 else { return }
                    once { writer.putKeepingTime("B", at: 0) }
                }))

        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        writer.close()

        XCTAssertEqual(read("1-one/report.txt")?.first, "B")
        XCTAssertEqual(rows(), [])
        assertNumberInExactlyOnePlace([1])
    }

    /// Round 2, finding 2: on a volume without clones, a writer writing on
    /// all the while the file is kept. Its newest bytes stay, not the
    /// snapshot's, and the closing is not refused.
    func testAFileWrittenAllTheWhileKeepsItsNewestBytes() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/report.txt", asciiRepeating("A", count: 128 * 1024))
        await desk.rescan()
        let writer = HeldFile()
        await desk.setHooks(
            .init(
                beforeTakingApart: { [tracker] _, _ in writer.open(asideFile(tracker, "report.txt")) },
                cannotClone: true,
                afterReadingPiece: { file in
                    var info = stat()
                    guard fstat(file, &info) == 0, info.st_nlink == 0 else { return }
                    writer.put("Z", at: 0)
                }))

        let failure = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }
        writer.close()

        XCTAssertNil(failure)
        XCTAssertEqual(read("1-one/report.txt")?.first, "Z")
        XCTAssertEqual(rows(), [])
        XCTAssertEqual(asideNames(), [])
    }

    /// Round 2 and 3, finding 3: someone's own files by a name like a
    /// rollback's stay, in the tracker and in git's folder; what a rollback
    /// left in git's folder goes.
    func testOnlyTheHistorysOwnRestoringLeftoversGo() async throws {
        _ = try await createdDesk()
        write(".restoring-my-draft.txt", "draft\n")
        write(".restoring-family-backup/notes.txt", "notes\n")
        write(".restoring-draft", "draft\n")
        write(".restoring-notes/letter", "letter\n")
        write(".git/saqlume-restoring-my-notes.txt", "notes\n")
        let home = TrackerHistory.gitFolder(tracker) + "/" + TrackerHistory.stagingHome
        try fm.createDirectory(atPath: home + "/1abc", withIntermediateDirectories: true)
        try "copy\n".write(toFile: home + "/1abc/0", atomically: false, encoding: .utf8)

        _ = await makeDesk().listing()

        XCTAssertEqual(read(".restoring-my-draft.txt"), "draft\n")
        XCTAssertEqual(read(".restoring-family-backup/notes.txt"), "notes\n")
        XCTAssertEqual(read(".restoring-draft"), "draft\n")
        XCTAssertEqual(read(".restoring-notes/letter"), "letter\n")
        XCTAssertEqual(read(".git/saqlume-restoring-my-notes.txt"), "notes\n")
        XCTAssertFalse(fm.fileExists(atPath: home + "/1abc"))
    }

    /// Round 2, finding 4: the folder made again where the rollback may not
    /// write. The rollback does not take the folder for back: the closing
    /// is refused and the row stays, and once the folder may be written,
    /// the next preparation brings the task back whole and closes it
    /// again, the writer's file in its snapshot.
    func testARollbackThatCannotWriteDoesNotLoseTheTask() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/proof.txt", "proof\n")
        await desk.rescan()
        let once = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, _ in
                once {
                    let path = tracker + "/1-one"
                    try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
                    try? "late sync\n".write(toFile: path + "/peer", atomically: false, encoding: .utf8)
                    chmod(path, 0o555)
                }
            }))

        let failure = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }

        XCTAssertNotNil(failure)
        XCTAssertEqual(rows().map(\.number), [1])
        XCTAssertEqual(read("1-one/peer"), "late sync\n")
        XCTAssertEqual(chmod(tracker + "/1-one", 0o755), 0)

        _ = await makeDesk().listing()

        let row = try XCTUnwrap(rows().first { $0.number == 1 })
        XCTAssertEqual(show(row.commit, "1-one/proof.txt"), "proof")
        XCTAssertEqual(show(row.commit, "1-one/peer"), "late sync")
        XCTAssertNotNil(show(row.commit, "1-one/task.md"))
        assertNumberInExactlyOnePlace([1])
    }

    /// Round 2, finding 5: a writer saves a file under the name of the
    /// task's folder itself as it goes. The folder went: the archiving
    /// stands, the writer's file stays, and other tasks are added as ever.
    func testAFileAtTheFoldersOwnNameDoesNotStopTheTracker() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        await desk.rescan()
        let once = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, _ in
                once { try? "a sync's own\n".write(toFile: tracker + "/1-one", atomically: false, encoding: .utf8) }
            }))

        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        await desk.setHooks(.init())
        try await addTask(desk, "Two")

        XCTAssertEqual(read("1-one"), "a sync's own\n")
        XCTAssertEqual(rows().map(\.number), [1])
        let listed = await makeDesk().listing()
        XCTAssertNotNil(listed.index.item(2))
        try await addTask(makeDesk(), "Three")
    }

    /// Round 2, finding 5, the folder changed too: it is kept aside, and
    /// the next preparation finishes the archiving rather than stopping
    /// at the writer's file.
    func testAFolderKeptAsideBesideAFileAtItsNameIsSettled() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        await desk.rescan()
        let once = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, _ in
                once {
                    writeAside(tracker, "zz-late.txt", "late\n")
                    try? "a sync's own\n".write(toFile: tracker + "/1-one", atomically: false, encoding: .utf8)
                }
            }))

        _ = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }
        try await addTask(makeDesk(), "Two")

        let aside = try XCTUnwrap(asideFolders().first)
        XCTAssertEqual(read(aside + "/zz-late.txt"), "late\n")
        XCTAssertEqual(read("1-one"), "a sync's own\n")
        XCTAssertEqual(rows().map(\.number), [1])
    }

    /// Round 2, finding 6: the folder made again after it went and before
    /// the archive's commit. The commit never holds both: the number stays
    /// live, the new folder keeps its file and gets the snapshot's.
    func testAFolderMadeAgainBeforeTheCommitKeepsTheNumberLive() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        await desk.rescan()
        await desk.setHooks(
            .init(beforeArchiveCommit: { [tracker] _, _ in
                let path = tracker + "/1-one"
                try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
                try? "peer\n".write(toFile: path + "/peer", atomically: false, encoding: .utf8)
            }))

        _ = try await desk.apply(.setStatus(number: 1, status: .done))

        XCTAssertEqual(read("1-one/peer"), "peer\n")
        XCTAssertTrue(read("1-one/task.md")?.contains("status: done\n") == true)
        XCTAssertEqual(rows(), [])
        XCTAssertFalse(git(["log", "--format=%s"]).output.contains("Archive"))
        assertNumberInExactlyOnePlace([1])
    }

    /// Round 2, finding 7: a writer renames a folder inside while files are
    /// still in it. The renamed folder keeps all of them: those not yet
    /// taken, and those taken before it was renamed.
    func testAFolderRenamedWithFilesInItKeepsThemAll() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/notes/a.txt", "a\n")
        write("1-one/notes/b.txt", "b\n")
        await desk.rescan()
        let once = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, file in
                guard file == "1-one/notes/a.txt" else { return }
                once { XCTAssertEqual(rename(asideFile(tracker, "notes"), asideFile(tracker, "drafts")), 0) }
            }))

        let failure = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }

        XCTAssertNil(failure)
        XCTAssertEqual(read("1-one/drafts/a.txt"), "a\n")
        XCTAssertEqual(read("1-one/drafts/b.txt"), "b\n")
        XCTAssertEqual(rows(), [])
        assertNumberInExactlyOnePlace([1])
    }

    /// Round 2, finding 8: a writer renames a folder inside and makes an
    /// empty one at its name. Neither goes: the writer's empty folder is
    /// the one at the name afterwards.
    func testAnEmptyFolderMadeAtAFoldersNameStays() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/notes/z.txt", "z\n")
        await desk.rescan()
        let made = OSAllocatedUnfairLock<UInt64>(initialState: 0)
        let once = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, file in
                guard file == "1-one/notes/z.txt" else { return }
                once {
                    let notes = asideFile(tracker, "notes")
                    XCTAssertEqual(rename(notes, notes + "-old"), 0)
                    XCTAssertEqual(mkdir(notes, 0o755), 0)
                    var info = stat()
                    let found = lstat(notes, &info) == 0 ? UInt64(info.st_ino) : 0
                    made.withLock { $0 = found }
                }
            }))

        _ = try await desk.apply(.setStatus(number: 1, status: .done))

        XCTAssertEqual(inode("1-one/notes"), made.withLock { $0 })
        XCTAssertEqual(read("1-one/notes-old/z.txt"), "z\n")
        XCTAssertEqual(rows(), [])
        assertNumberInExactlyOnePlace([1])
    }

    // MARK: Review of task 174, round 3 (codex 2026-12-07)

    /// Round 3, finding 4: a folder in the folder made again the rollback
    /// may not look into. The rollback is not taken for whole: the closing
    /// is refused, the row stays, and once the folder may be read the next
    /// preparation brings the task back and closes it again.
    func testARollbackThatCannotLookDoesNotLoseTheTask() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/notes/proof.txt", "proof\n")
        await desk.rescan()
        let once = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, _ in
                once {
                    let path = tracker + "/1-one"
                    try? FileManager.default.createDirectory(
                        atPath: path + "/notes", withIntermediateDirectories: true)
                    try? "late sync\n".write(toFile: path + "/peer", atomically: false, encoding: .utf8)
                    chmod(path + "/notes", 0o000)
                }
            }))

        let failure = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }

        XCTAssertNotNil(failure)
        XCTAssertEqual(rows().map(\.number), [1])
        XCTAssertEqual(chmod(tracker + "/1-one/notes", 0o755), 0)

        _ = await makeDesk().listing()

        let row = try XCTUnwrap(rows().first { $0.number == 1 })
        XCTAssertEqual(show(row.commit, "1-one/notes/proof.txt"), "proof")
        XCTAssertEqual(show(row.commit, "1-one/peer"), "late sync")
        assertNumberInExactlyOnePlace([1])
    }

    /// Round 3, finding 5: a writer moves the folder made again away as
    /// the rollback fills it, and saves a file at its place. The rollback
    /// is not taken for whole: the row stays, the number is not lost.
    func testAFolderMovedAwayAsItIsFilledKeepsTheRow() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/a.txt", "a\n")
        write("1-one/b.txt", "b\n")
        await desk.rescan()
        let made = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, _ in
                made {
                    try? FileManager.default.createDirectory(
                        atPath: tracker + "/1-one", withIntermediateDirectories: false)
                }
            }))
        let moved = Once()
        let tracker = self.tracker
        TrackerHistory.restoringHook.withLock {
            $0 = { _ in
                moved {
                    rename(tracker + "/1-one", tracker + "/moved")
                    try? "a sync's own\n".write(toFile: tracker + "/1-one", atomically: false, encoding: .utf8)
                }
            }
        }
        defer { TrackerHistory.restoringHook.withLock { $0 = nil } }

        let failure = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }

        XCTAssertNotNil(failure)
        XCTAssertEqual(rows().map(\.number), [1])
        XCTAssertEqual(read("1-one"), "a sync's own\n")
    }

    /// Round 3, finding 6: a writer's file at the folder's place, a late
    /// file in the folder kept aside, and someone else's file in the
    /// tracker besides. The next preparation lets other tasks be added.
    func testAFileAtTheFoldersPlaceBesideOtherChangesDoesNotStopTheTracker() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        await desk.rescan()
        let once = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, _ in
                once {
                    writeAside(tracker, "zz-late.txt", "late\n")
                    try? "a sync's own\n".write(toFile: tracker + "/1-one", atomically: false, encoding: .utf8)
                    try? "elsewhere\n".write(toFile: tracker + "/notes.txt", atomically: false, encoding: .utf8)
                }
            }))

        _ = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }
        try await addTask(makeDesk(), "Two")

        XCTAssertEqual(read("1-one"), "a sync's own\n")
        XCTAssertEqual(read("notes.txt"), "elsewhere\n")
        let aside = try XCTUnwrap(asideFolders().first)
        XCTAssertEqual(read(aside + "/zz-late.txt"), "late\n")
        XCTAssertEqual(rows().map(\.number), [1])
    }

    /// Round 3, finding 8: a writer renames a folder inside and changes a
    /// file in it as that file is taken. The renamed folder gets back the
    /// file taken before, and keeps the changed one.
    func testAFolderRenamedAsAFileInItChangesGetsBackWhatWent() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/notes/a.txt", "a\n")
        write("1-one/notes/b.txt", "b\n")
        await desk.rescan()
        let writer = HeldFile()
        let once = Once()
        await desk.setHooks(
            .init(
                beforeTakingApart: { [tracker] _, _ in writer.open(asideFile(tracker, "notes/b.txt")) },
                beforeUnlinkingTaken: { [tracker] _, file in
                    guard file == "1-one/notes/b.txt" else { return }
                    once {
                        XCTAssertEqual(rename(asideFile(tracker, "notes"), asideFile(tracker, "drafts")), 0)
                        writer.write("changed\n")
                    }
                }))

        let failure = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }
        writer.close()

        XCTAssertNil(failure)
        XCTAssertEqual(read("1-one/drafts/a.txt"), "a\n")
        XCTAssertEqual(read("1-one/drafts/b.txt"), "changed\n")
        XCTAssertFalse(exists("1-one/notes"))
        assertNumberInExactlyOnePlace([1])
    }

    /// Round 3, finding 9: the writer renames the folder again as its
    /// files come back into it. They all go into the folder they came
    /// back to, none into a folder made at its name after.
    func testFilesComeBackIntoTheRenamedFolderEvenIfItMovesAgain() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        for name in ["a", "b", "c"] { write("1-one/notes/\(name).txt", "\(name)\n") }
        await desk.rescan()
        let once = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, file in
                guard file == "1-one/notes/c.txt" else { return }
                once { XCTAssertEqual(rename(asideFile(tracker, "notes"), asideFile(tracker, "drafts")), 0) }
            }))
        let again = Once()
        let tracker = self.tracker
        TrackerHistory.restoringHook.withLock {
            $0 = { _ in
                again {
                    let drafts = asideFile(tracker, "drafts")
                    rename(drafts, drafts + "2")
                    mkdir(drafts, 0o755)
                }
            }
        }
        defer { TrackerHistory.restoringHook.withLock { $0 = nil } }

        _ = try await desk.apply(.setStatus(number: 1, status: .done))

        for name in ["a", "b", "c"] { XCTAssertEqual(read("1-one/drafts2/\(name).txt"), "\(name)\n") }
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: tracker + "/1-one/drafts"), [])
    }

    /// Round 3, finding 15: a writer deletes a file not yet taken and
    /// renames the folder. The renamed folder gets back only what was
    /// taken; the file the writer deleted does not come back, and the old
    /// name does not come back beside the new one.
    func testARenamedFolderGetsBackOnlyWhatWasTaken() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/notes/a.txt", "a\n")
        write("1-one/notes/z.txt", "z\n")
        await desk.rescan()
        let once = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, file in
                guard file == "1-one/notes/a.txt" else { return }
                once {
                    XCTAssertEqual(unlink(asideFile(tracker, "notes/z.txt")), 0)
                    XCTAssertEqual(rename(asideFile(tracker, "notes"), asideFile(tracker, "drafts")), 0)
                }
            }))

        _ = try await desk.apply(.setStatus(number: 1, status: .done))

        XCTAssertEqual(read("1-one/drafts/a.txt"), "a\n")
        XCTAssertNil(read("1-one/drafts/z.txt"))
        XCTAssertFalse(exists("1-one/notes"))
    }

    /// Round 3, finding 14: someone's file by a name like a folder moved
    /// aside does not go into the commit that finishes an archiving cut
    /// short.
    func testAFileLikeAnAsideNameIsNotTheArchivingsChange() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Mini map")
        let tracker = self.tracker
        await desk.setHooks(
            .init(
                beforeArchiveCommit: { _, _ in
                    FileManager.default.createFile(atPath: tracker.parentPath + "/.git/index.lock", contents: nil)
                },
                leavesCutShort: { _, _ in true }))
        _ = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }
        try fm.removeItem(atPath: tracker.parentPath + "/.git/index.lock")
        write(".archiving-personal.md", "mine\n")

        _ = await makeDesk().listing()

        let archived = git(["log", "--format=%H", "--grep=^Archive task 1$"]).output
            .split(separator: "\n").map(String.init)
        for commit in archived {
            let files = git(["show", "--format=", "--name-only", commit]).output
            XCTAssertFalse(files.contains(".archiving-personal.md"), files)
        }
        XCTAssertEqual(read(".archiving-personal.md"), "mine\n")
        assertNumberInExactlyOnePlace([1])
    }

    // MARK: Review of task 174, round 4 (codex 2026-12-07)

    /// Cuts the closing of `number` short after its folders went, the index
    /// written and not committed.
    private func cutShort(_ desk: TrackerDesk, _ number: Int) async throws {
        let lock = tracker.parentPath + "/.git/index.lock"
        await desk.setHooks(
            .init(
                beforeArchiveCommit: { _, _ in
                    XCTAssertTrue(FileManager.default.createFile(atPath: lock, contents: nil))
                },
                leavesCutShort: { _, _ in true }))
        let refused = await refusal {
            try await desk.apply(.setStatus(number: number, status: .done, workflow: Self.noReleases))
        }
        guard case .gitFailed = refused else { return XCTFail("cut short: \(String(describing: refused))") }
        try fm.removeItem(atPath: lock)
    }

    /// Round 4, finding 1: a closing cut short, then a writer's file at the
    /// folder's place and an index that does not read. The preparation
    /// does not put `HEAD`'s index back, which has not the row: it refuses
    /// and leaves both as they are.
    func testABrokenIndexAndAFileAtTheFoldersPlaceAreLeftAsTheyAre() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        try await cutShort(desk, 1)
        write("1-one", "writer\n")
        write("archive.jsonl", "{unfinished\n")

        _ = await makeDesk().listing()

        XCTAssertEqual(read("1-one"), "writer\n")
        XCTAssertEqual(read("archive.jsonl"), "{unfinished\n")
        XCTAssertFalse(subjects(1).contains("Restore the archive index"))
    }

    /// Round 4, finding 2: the folder made again holds a task header that
    /// is a link whose target has not come yet. The rollback keeps the row
    /// until the task reads; once the target comes, the number is live.
    func testARollbackKeepsTheRowWhileTheTaskDoesNotRead() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        let header = try XCTUnwrap(read("1-one/task.md"))
        let once = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, _ in
                once {
                    let path = tracker + "/1-one"
                    XCTAssertEqual(mkdir(path, 0o755), 0)
                    XCTAssertEqual(symlink("draft.md", path + "/task.md"), 0)
                }
            }))

        _ = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }

        XCTAssertEqual(link("1-one/task.md"), "draft.md")
        XCTAssertEqual(rows().map(\.number), [1])
        write("1-one/draft.md", header)
        _ = await makeDesk().listing()
        assertNumberInExactlyOnePlace([1])
    }

    /// Round 4, finding 3: a closing cut short, then a writer's file at the
    /// place of the epic the task was in. Other tasks are added all the
    /// same, and the writer's file stays.
    func testAFileAtTheParentsPlaceDoesNotStopTheTracker() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Epic", after: nil))
        try await addTask(desk, "One", epic: 1)
        try await cutShort(desk, 2)
        try fm.moveItem(atPath: tracker + "/1-epic", toPath: tracker + "/moved-epic")
        write("1-epic", "writer\n")

        let failure = await refusal {
            try await self.makeDesk().apply(.addTask(epic: nil, title: "Two", body: nil, after: nil))
        }

        XCTAssertNil(failure)
        XCTAssertEqual(read("1-epic"), "writer\n")
    }

    /// Round 4, finding 4: the renamed folder may not take its files back.
    /// They come back at the old name instead, and the next closing has
    /// every file.
    func testFilesARenamedFolderCannotTakeComeBackAtTheOldName() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/notes/a.txt", "a\n")
        write("1-one/notes/z.txt", "z\n")
        await desk.rescan()
        let once = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, file in
                guard file == "1-one/notes/a.txt" else { return }
                once {
                    let notes = asideFile(tracker, "notes")
                    XCTAssertEqual(rename(notes, notes + "-moved"), 0)
                    XCTAssertEqual(chmod(notes + "-moved", 0o555), 0)
                }
            }))

        let failure = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }

        XCTAssertNotNil(failure)
        XCTAssertEqual(chmod(tracker + "/1-one/notes-moved", 0o755), 0)
        XCTAssertEqual(read("1-one/notes/a.txt"), "a\n")
        _ = await makeDesk().listing()
        let row = try XCTUnwrap(rows().first { $0.number == 1 })
        XCTAssertEqual(show(row.commit, "1-one/notes-moved/z.txt"), "z")
        XCTAssertEqual(show(row.commit, "1-one/notes/a.txt"), "a")
    }

    /// Round 4, findings 5 and 16: only the history's own folder for laying
    /// out is read and cleaned; files by like names, there and beside it,
    /// stay, and in the system's temporary folder only an old layout goes.
    func testOnlyTheStagingHomeIsCleaned() async throws {
        _ = try await createdDesk()
        let temp = TrackerHistory.temporaryFolder + "/" + TrackerHistory.stagingHome
        let git = TrackerHistory.gitFolder(tracker) + "/" + TrackerHistory.stagingHome
        try fm.createDirectory(atPath: temp, withIntermediateDirectories: true)
        try fm.createDirectory(atPath: git, withIntermediateDirectories: true)
        func layout(_ home: String, hours: Double) throws -> String {
            let path = home + "/" + String(UInt32.random(in: .min ... .max), radix: 36)
            try fm.createDirectory(atPath: path, withIntermediateDirectories: false)
            try "copy\n".write(toFile: path + "/0", atomically: false, encoding: .utf8)
            try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-3600 * hours)], ofItemAtPath: path)
            return path
        }
        let old = try layout(temp, hours: 2)
        let fresh = try layout(temp, hours: 0)
        defer { try? fm.removeItem(atPath: fresh) }
        let ours = try layout(git, hours: 0)
        // A name of its own, made new: a file of the same name the machine
        // had is neither written over nor removed (offer 10 of task 174).
        let beside =
            TrackerHistory.temporaryFolder + "/" + TrackerHistory.stagingHome + "-notes-"
            + String(UInt64.random(in: .min ... .max), radix: 36)
        let made = Libc.open(beside, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        XCTAssertGreaterThanOrEqual(made, 0, "a file of that name was there")
        guard made >= 0 else { return }
        XCTAssertEqual(Libc.write(made, "mine\n", 5), 5)
        Libc.close(made)
        defer { try? fm.removeItem(atPath: beside) }
        write(".git/notes", "notes\n")
        try "mine\n".write(toFile: git + "/notes", atomically: false, encoding: .utf8)

        _ = await makeDesk().listing()

        XCTAssertFalse(fm.fileExists(atPath: old))
        XCTAssertTrue(fm.fileExists(atPath: fresh))
        XCTAssertFalse(fm.fileExists(atPath: ours))
        XCTAssertTrue(fm.fileExists(atPath: beside))
        XCTAssertEqual(read(".git/notes"), "notes\n")
        XCTAssertTrue(fm.fileExists(atPath: git + "/notes"))
    }

    /// Round 4, finding 6: a writer renames the folder going itself and
    /// writes in it. It gets back every file taken of it, and nothing is
    /// made at its hidden name; the task stays live at its place.
    func testTheFolderGoingRenamedGetsBackWhatWent() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        for file in ["a", "b", "z"] { write("1-one/" + file, file) }
        await desk.rescan()
        let once = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, file in
                guard file == "1-one/b" else { return }
                once {
                    let directory = (asideFile(tracker, "b") as NSString).deletingLastPathComponent
                    XCTAssertEqual(rename(directory, tracker + "/saved"), 0)
                    XCTAssertTrue(
                        FileManager.default.createFile(atPath: tracker + "/saved/peer", contents: Data("late".utf8)))
                }
            }))

        _ = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }

        for file in ["a", "b", "z"] { XCTAssertEqual(read("saved/" + file), file) }
        XCTAssertEqual(read("saved/peer"), "late")
        XCTAssertEqual(asideFolders(), [])
        assertNumberInExactlyOnePlace([1])
    }

    /// Round 4, finding 7: a writer moves a folder in the folder made again
    /// as the rollback fills it, and makes another at its name. The files
    /// of one folder all go into the folder they began in.
    func testAFolderMovedAsTheRollbackFillsItKeepsAllItsFiles() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        for name in ["a", "b", "c"] { write("1-one/notes/" + name, name) }
        await desk.rescan()
        let once = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, _ in
                once { XCTAssertEqual(mkdir(tracker + "/1-one", 0o755), 0) }
            }))
        let notes = tracker + "/1-one/notes"
        TrackerHistory.restoringHook.withLock {
            $0 = { path in
                if path == "notes/b" {
                    XCTAssertEqual(rename(notes, notes + "-moved"), 0)
                    XCTAssertEqual(mkdir(notes, 0o755), 0)
                    XCTAssertTrue(FileManager.default.createFile(atPath: notes + "/peer", contents: Data("sync".utf8)))
                }
            }
        }
        defer { TrackerHistory.restoringHook.withLock { $0 = nil } }

        _ = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }

        for name in ["a", "b", "c"] { XCTAssertEqual(read("1-one/notes-moved/" + name), name) }
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: notes), ["peer"])
    }

    /// Round 4, finding 8: someone's file named like the note beside a
    /// folder moved aside stays.
    func testAFileLikeAnAsidesNoteStays() async throws {
        _ = try await createdDesk()
        write(".archiving-personal.place", "draft\n")
        write(".archiving-personal", "mine\n")
        write(".archiving-draft.place", "draft\n")
        write(".archiving-notes.place", "1-one\n")
        try fm.createDirectory(atPath: tracker + "/.archiving-notes", withIntermediateDirectories: false)

        _ = await makeDesk().listing()

        XCTAssertEqual(read(".archiving-personal.place"), "draft\n")
        XCTAssertEqual(read(".archiving-personal"), "mine\n")
        XCTAssertEqual(read(".archiving-draft.place"), "draft\n")
        XCTAssertTrue(exists(".archiving-notes"))
        XCTAssertFalse(exists("1-one"))
    }

    /// Round 4, finding 10: a writer renames a folder before it is reached,
    /// or a folder in it and then the folder. Its old name does not come
    /// back, nor a file twice.
    func testARenamedFolderDoesNotComeBackAtItsOldName() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/notes/z.txt", "z\n")
        write("1-one/drafts/inner/a.txt", "a\n")
        write("1-one/drafts/inner/z.txt", "z\n")
        await desk.rescan()
        let once = Once()
        await desk.setHooks(
            .init(
                beforeTakingApart: { [tracker] _, _ in
                    let notes = asideFile(tracker, "notes")
                    XCTAssertEqual(rename(notes, notes + "-moved"), 0)
                },
                beforeUnlinkingTaken: { [tracker] _, file in
                    guard file == "1-one/drafts/inner/a.txt" else { return }
                    once {
                        let drafts = asideFile(tracker, "drafts")
                        XCTAssertEqual(rename(drafts + "/inner", drafts + "/new"), 0)
                        XCTAssertEqual(rename(drafts, drafts + "-moved"), 0)
                    }
                }))

        _ = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }

        XCTAssertEqual(read("1-one/notes-moved/z.txt"), "z\n")
        XCTAssertFalse(exists("1-one/notes"))
        XCTAssertEqual(read("1-one/drafts-moved/new/a.txt"), "a\n")
        XCTAssertEqual(read("1-one/drafts-moved/new/z.txt"), "z\n")
        XCTAssertFalse(exists("1-one/drafts-moved/inner"))
        XCTAssertFalse(exists("1-one/drafts"))
    }

    /// Round 4, finding 11: a writer renames a folder only in case as it
    /// goes. It is a change: the task stays live, by the writer's name,
    /// every file in it.
    func testAFolderRenamedOnlyInCaseKeepsItsNewName() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/notes/a", "a")
        write("1-one/notes/z", "z")
        await desk.rescan()
        let once = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, file in
                guard file == "1-one/notes/a" else { return }
                once {
                    let old = asideFile(tracker, "notes")
                    let parent = (old as NSString).deletingLastPathComponent
                    XCTAssertEqual(rename(old, parent + "/Notes"), 0)
                }
            }))

        _ = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }

        let names = try fm.contentsOfDirectory(atPath: tracker + "/1-one")
        XCTAssertTrue(names.contains("Notes"), "\(names)")
        XCTAssertFalse(names.contains("notes"), "\(names)")
        XCTAssertEqual(read("1-one/Notes/a"), "a")
        XCTAssertEqual(read("1-one/Notes/z"), "z")
        assertNumberInExactlyOnePlace([1])
    }

    /// Round 4, finding 12: someone's folder by the shape of a folder moved
    /// aside, of another number, does not go into the commit that finishes
    /// an archiving cut short.
    func testAnAsideOfAnotherNumberIsNotTheArchivingsChange() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        try await cutShort(desk, 1)
        write(".archiving-77-notes/draft.md", "private draft\n")

        _ = await makeDesk().listing()

        let commits = git(["log", "--format=%H", "--grep=^Archive task 1$"]).output.split(separator: "\n")
        XCTAssertFalse(commits.isEmpty)
        for commit in commits {
            let paths = git(["show", "--format=", "--name-only", String(commit)]).output
            XCTAssertFalse(paths.contains(".archiving-77-notes"), paths)
        }
        XCTAssertEqual(read(".archiving-77-notes/draft.md"), "private draft\n")
    }

    /// Round 4, finding 15: a writer saves a document package anew, the
    /// old one deleted and a new one at its name, as it goes. The closing
    /// is not refused, and the new save stays.
    func testADocumentSavedAnewAsItGoesIsAChange() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/document.rtfd/a", "old-a")
        write("1-one/document.rtfd/z", "old-z")
        await desk.rescan()
        let once = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, file in
                guard file == "1-one/document.rtfd/a" else { return }
                once {
                    let doc = asideFile(tracker, "document.rtfd")
                    XCTAssertNotNil(try? FileManager.default.removeItem(atPath: doc))
                    XCTAssertEqual(mkdir(doc, 0o755), 0)
                    XCTAssertTrue(FileManager.default.createFile(atPath: doc + "/new", contents: Data("new".utf8)))
                }
            }))

        let failure = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }

        XCTAssertNil(failure)
        XCTAssertEqual(read("1-one/document.rtfd/new"), "new")
        XCTAssertNil(read("1-one/document.rtfd/a"))
    }

    // MARK: Review of task 174, round 5 (codex 2026-12-07)

    /// Round 5, finding 1: an epic closed with its task is made again by a
    /// writer, the task's header a link whose target has not come yet.
    /// Neither number is lost, now or after the next preparation.
    func testAnEpicRollbackKeepsTheNumberOfATaskThatDoesNotRead() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Epic", after: nil))
        try await addTask(desk, "One", epic: 1)
        _ = try await desk.apply(.setStatus(number: 2, status: .review))
        let once = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, _ in
                once {
                    let child = tracker + "/1-epic/2-one"
                    XCTAssertNotNil(try? FileManager.default.createDirectory(atPath: child, withIntermediateDirectories: true))
                    XCTAssertEqual(symlink("draft.md", child + "/task.md"), 0)
                }
            }))

        _ = await refusal { try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases)) }

        assertNumberInExactlyOnePlace([1, 2])
        _ = await makeDesk().listing()
        assertNumberInExactlyOnePlace([1, 2])
    }

    /// Round 5, finding 2: a closing of a task in an epic cut short, then
    /// the epic moved by a writer and its place left empty. Other tasks
    /// are added all the same, and the row stays.
    func testAnEpicMovedAwayDoesNotStopTheTracker() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Epic", after: nil))
        try await addTask(desk, "One", epic: 1)
        try await cutShort(desk, 2)
        try fm.moveItem(atPath: tracker + "/1-epic", toPath: tracker + "/moved-epic")

        for _ in 0..<2 {
            let failure = await refusal {
                try await self.makeDesk().apply(.addTask(epic: nil, title: "Independent", body: nil, after: nil))
            }
            XCTAssertNil(failure)
        }
        XCTAssertNotNil(rows().first { $0.number == 2 })
        XCTAssertFalse(exists("1-epic"))
    }

    /// Round 5, finding 3: a file that could not go back into the folder a
    /// writer renamed, its old name a writer's file as well. It comes back
    /// once, under the rescue folder, and nothing of the writer's is lost.
    func testAFileWithNoPlaceToComeBackToIsRescued() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/notes/a.txt", "original a")
        write("1-one/notes/z.txt", "original z")
        await desk.rescan()
        let once = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, file in
                guard file == "1-one/notes/a.txt" else { return }
                once {
                    let notes = asideFile(tracker, "notes")
                    XCTAssertEqual(rename(notes, notes + "-moved"), 0)
                    XCTAssertEqual(chmod(notes + "-moved", 0o555), 0)
                    XCTAssertTrue(FileManager.default.createFile(atPath: notes, contents: Data("replacement".utf8)))
                }
            }))

        let failure = await refusal { try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases)) }

        XCTAssertNotNil(failure)
        XCTAssertEqual(chmod(tracker + "/1-one/notes-moved", 0o755), 0)
        XCTAssertEqual(read("1-one/notes"), "replacement")
        XCTAssertEqual(read("1-one/notes-moved/z.txt"), "original z")
        XCTAssertEqual(read("1-one/" + TrackerHistory.rescueFolder + "/notes/a.txt"), "original a")
        assertNumberInExactlyOnePlace([1])
    }

    /// Round 5, finding 4: a writer moves a folder inside under a folder of
    /// its own and takes away the right to pass through that. The moved
    /// folder still gets back what went of it.
    func testAFolderMovedWhereItCannotBeLookedUpGetsBackWhatWent() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/notes/a", "a")
        write("1-one/notes/z", "z")
        await desk.rescan()
        let box = project + "/in-transit"
        XCTAssertEqual(mkdir(box, 0o700), 0)
        defer { chmod(box, 0o700) }
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, file in
                guard file == "1-one/notes/a" else { return }
                XCTAssertEqual(rename(asideFile(tracker, "notes"), box + "/notes"), 0)
                XCTAssertEqual(chmod(box, 0), 0)
            }))

        _ = await refusal { try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases)) }

        XCTAssertEqual(chmod(box, 0o700), 0)
        XCTAssertEqual(try String(contentsOfFile: box + "/notes/a", encoding: .utf8), "a")
        XCTAssertEqual(try String(contentsOfFile: box + "/notes/z", encoding: .utf8), "z")
    }

    /// Round 5, finding 5: a folder kept aside that may not be written
    /// misses what went of it; once it may, the next preparation brings
    /// that back.
    func testAFolderKeptAsideGetsItsFilesOnceItMayBeWritten() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        for name in ["a", "b", "z"] { write("1-one/" + name, name) }
        await desk.rescan()
        let once = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, file in
                guard file == "1-one/b" else { return }
                once {
                    let aside = (asideFile(tracker, "b") as NSString).deletingLastPathComponent
                    XCTAssertTrue(FileManager.default.createFile(atPath: aside + "/peer", contents: Data("late".utf8)))
                    XCTAssertTrue(FileManager.default.createFile(atPath: tracker + "/1-one", contents: Data("occupant".utf8)))
                    XCTAssertEqual(chmod(aside, 0o555), 0)
                }
            }))

        let failure = await refusal { try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases)) }

        XCTAssertNotNil(failure)
        let aside = try XCTUnwrap(asideFolders().first)
        XCTAssertEqual(chmod(tracker + "/" + aside, 0o755), 0)
        _ = await makeDesk().listing()
        XCTAssertEqual(read("1-one"), "occupant")
        XCTAssertEqual(read(aside + "/peer"), "late")
        XCTAssertEqual(read(aside + "/a"), "a")
        XCTAssertEqual(read(aside + "/b"), "b")
        XCTAssertFalse(exists(aside + TrackerDesk.missingSuffix))
    }

    /// Round 5, finding 6: a folder renamed only in case as it went. The
    /// next preparations close the task again, the writer's spelling in
    /// its snapshot.
    func testAFolderRenamedOnlyInCaseIsArchivedByItsNewName() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/notes/a", "a")
        write("1-one/notes/z", "z")
        await desk.rescan()
        let once = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, file in
                guard file == "1-one/notes/a" else { return }
                once {
                    let old = asideFile(tracker, "notes")
                    XCTAssertEqual(rename(old, (old as NSString).deletingLastPathComponent + "/Notes"), 0)
                }
            }))

        _ = try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases))
        let fresh = makeDesk()
        for _ in 0..<3 { _ = await fresh.listing() }

        let row = try XCTUnwrap(rows().first { $0.number == 1 })
        XCTAssertEqual(show(row.commit, "1-one/Notes/a"), "a")
        XCTAssertEqual(show(row.commit, "1-one/Notes/z"), "z")
    }

    /// Round 5, finding 7: someone's note by a name like the desk's, its
    /// text not a folder's path of that number, stays.
    func testANoteLikeTheDesksWithOtherTextStays() async throws {
        _ = try await createdDesk()
        let text = "These are my working notes.\nSecond paragraph.\n"
        write(".archiving-1-notes.place", text)
        write(".archiving-2-notes.place", "1-one")
        write(".archiving-3-notes.place", "3-three")

        _ = await makeDesk().listing()

        XCTAssertEqual(read(".archiving-1-notes.place"), text)
        XCTAssertEqual(read(".archiving-2-notes.place"), "1-one")
        XCTAssertFalse(exists(".archiving-3-notes.place"))
    }

    /// Round 5, finding 8: a file the owner kept to themselves, taken and
    /// brought back by the rollback, is not opened to others.
    func testARollbackKeepsTheModeOfAFileItBringsBack() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/a", "private")
        XCTAssertEqual(chmod(tracker + "/1-one/a", 0o600), 0)
        write("1-one/z", "before")
        await desk.rescan()
        let prior = umask(0o022)
        defer { umask(prior) }
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, file in
                guard file == "1-one/a" else { return }
                writeAside(tracker, "z", "late")
            }))

        _ = try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases))

        XCTAssertEqual(read("1-one/a"), "private")
        XCTAssertEqual(read("1-one/z"), "late")
        var info = stat()
        XCTAssertEqual(stat(tracker + "/1-one/a", &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o600)
    }

    // MARK: Offers of task 174 the owner had fixed here

    /// Offer 9: what an archiving took and the modes are its own, gone when it ends, whether it stood or was undone.
    func testAnArchivingKeepsNothingOfWhatItTookPastItself() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        try await addTask(desk, "Two")
        write("1-one/notes/a", "a")
        write("2-two/notes/b", "b")
        await desk.rescan()
        _ = try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases))
        XCTAssertEqual(rows().map(\.number), [1])
        var lastTaken = await desk.lastTaken
        var takenModes = await desk.takenModes
        XCTAssertEqual(lastTaken, [])
        XCTAssertEqual(takenModes, [:])

        let once = Once()
        await desk.setHooks(.init(beforeUnlinkingTaken: { [tracker] _, file in
            guard file == "2-two/task.md" else { return }
            once { writeAside(tracker, "late", "late") }
        }))
        _ = try? await desk.apply(.setStatus(number: 2, status: .done, workflow: Self.noReleases))
        XCTAssertEqual(read("2-two/late"), "late")
        lastTaken = await desk.lastTaken
        takenModes = await desk.takenModes
        XCTAssertEqual(lastTaken, [])
        XCTAssertEqual(takenModes, [:])
    }

    /// Offer 16: a folder in a task renamed only in case, long before the
    /// task closes, on a volume blind to case, where git does not see it.
    /// The task goes into the archive by the new spelling.
    func testAFolderRenamedInCaseBeforeClosingGoesIntoTheArchive() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/notes/a", "kept")
        _ = try await addTask(desk, "Committed")
        XCTAssertEqual(show("HEAD", "1-one/notes/a"), "kept")
        XCTAssertEqual(rename(tracker + "/1-one/notes", tracker + "/1-one/Notes"), 0)

        _ = try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases))

        let row = try XCTUnwrap(rows().first { $0.number == 1 })
        XCTAssertEqual(show(row.commit, "1-one/Notes/a"), "kept")
        XCTAssertFalse(exists("1-one"))
    }

    /// Offer 16, a file: `z.txt` renamed `Z.txt` before the task closes.
    func testAFileRenamedInCaseBeforeClosingGoesIntoTheArchive() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/z.txt", "kept")
        _ = try await addTask(desk, "Committed")
        XCTAssertEqual(rename(tracker + "/1-one/z.txt", tracker + "/1-one/Z.txt"), 0)

        _ = try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases))

        let row = try XCTUnwrap(rows().first { $0.number == 1 })
        XCTAssertEqual(show(row.commit, "1-one/Z.txt"), "kept")
        XCTAssertFalse(exists("1-one"))
    }

    #if os(macOS)
    /// Offer 17: a file git kept before an ignore rule came to cover it
    /// stays kept when its folder is spelled anew, and the task goes into
    /// the archive with it.
    func testAKeptFileAnIgnoreRuleCoversStaysKeptWhenRespelled() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/notes/a", "tracked before ignore")
        write("1-one/notes/z", "marker")
        _ = try await addTask(desk, "Committed")
        XCTAssertEqual(show("HEAD", "1-one/notes/a"), "tracked before ignore")
        write(".gitignore", (read(".gitignore") ?? "") + "\na\n")
        _ = try await addTask(desk, "With ignore")
        XCTAssertEqual(show("HEAD", "1-one/notes/a"), "tracked before ignore")
        XCTAssertEqual(rename(tracker + "/1-one/notes", tracker + "/1-one/Notes"), 0)

        _ = try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases))

        let row = try XCTUnwrap(rows().first { $0.number == 1 })
        XCTAssertEqual(show(row.commit, "1-one/Notes/a"), "tracked before ignore")
        XCTAssertEqual(show(row.commit, "1-one/Notes/z"), "marker")
        XCTAssertFalse(exists("1-one"))
    }
    #endif

    // MARK: Review of task 174, round 7 (Opus 2026-12-07)

    /// Round 7, finding 1: the task folder itself renamed only in case
    /// before the task closes.
    func testATaskFolderRenamedInCaseGoesIntoTheArchive() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/z.txt", "kept")
        _ = try await addTask(desk, "Committed")
        XCTAssertEqual(show("HEAD", "1-one/z.txt"), "kept")
        XCTAssertEqual(rename(tracker + "/1-one", tracker + "/1-One"), 0)
        await desk.rescan()
        let failure = await refusal { try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases)) }
        let fresh = makeDesk()
        for _ in 0..<2 { _ = await fresh.listing() }
        let row = rows().first { $0.number == 1 }
        XCTAssertNotNil(row, "the closed task stays out of the archive")
        if let row { XCTAssertEqual(show(row.commit, "1-One/z.txt"), "kept") }
        XCTAssertFalse(exists("1-One"), "the closed task's folder stays live")
    }

    /// Round 7, finding 1: the epic folder renamed only in case; a task in
    /// it closes.
    func testATaskInAnEpicRenamedInCaseGoesIntoTheArchive() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Epic", after: nil))
        try await addTask(desk, "In", epic: 1)
        write("1-epic/2-in/z.txt", "kept")
        _ = try await addTask(desk, "Committed")
        XCTAssertEqual(show("HEAD", "1-epic/2-in/z.txt"), "kept")
        XCTAssertEqual(rename(tracker + "/1-epic", tracker + "/1-Epic"), 0)
        await desk.rescan()
        let failure = await refusal { try await desk.apply(.setStatus(number: 2, status: .done, workflow: Self.noReleases)) }
        let fresh = makeDesk()
        for _ in 0..<2 { _ = await fresh.listing() }
        let row = rows().first { $0.number == 2 }
        XCTAssertNotNil(row, "the closed task in the respelled epic stays out of the archive")
        XCTAssertFalse(exists("1-Epic/2-in"), "the closed task's folder stays live")
    }

    #if os(macOS)
    /// Round 7, finding 2: a kept file an ignore rule covers, unreadable
    /// while its folder is spelled anew, stays in the history.
    func testAnUnreadableFileKeepsItsPlaceInTheHistoryWhenRespelled() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/notes/a", "tracked before ignore")
        write("1-one/notes/z", "marker")
        _ = try await addTask(desk, "Committed")
        write(".gitignore", (read(".gitignore") ?? "") + "\na\n")
        _ = try await addTask(desk, "With ignore")
        XCTAssertEqual(show("HEAD", "1-one/notes/a"), "tracked before ignore")
        XCTAssertEqual(rename(tracker + "/1-one/notes", tracker + "/1-one/Notes"), 0)
        XCTAssertEqual(chmod(tracker + "/1-one/Notes/a", 0o000), 0)
        await desk.rescan()
        let failure = await refusal { try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases)) }
        XCTAssertEqual(chmod(tracker + "/1-one/Notes/a", 0o644), 0)
        let fresh = makeDesk()
        for _ in 0..<3 { _ = await fresh.listing() }
        let row = rows().first { $0.number == 1 }
        XCTAssertNotNil(row, "the task stays out of the archive")
        let inHistory = show("HEAD", "1-one/Notes/a") ?? show("HEAD", "1-one/notes/a")
        XCTAssertEqual(inHistory ?? row.flatMap { show($0.commit, "1-one/Notes/a") }, "tracked before ignore",
                       "the kept file left the history")
    }
    #endif

    /// Round 7, finding 3: more paths than a command line holds.
    func testManyFilesAreRespelledPastTheCommandLine() throws {
        // Over a mebibyte of paths in few files, each path long: thousands
        // of files would flood `fseventsd`, and the watch cases running
        // beside this one would wait past their time.
        let root = project + "/many"
        let deep = (1...3).map { String(repeating: "d\($0)", count: 120) }.joined(separator: "/")
        try fm.createDirectory(atPath: root + "/1-one/notes/" + deep, withIntermediateDirectories: true)
        let long = String(repeating: "n", count: 200)
        for index in 0..<1200 {
            try "x".write(toFile: root + "/1-one/notes/\(deep)/\(long)-\(index)", atomically: false, encoding: .utf8)
        }
        try TrackerHistory.start(root)
        XCTAssertEqual(rename(root + "/1-one/notes", root + "/1-one/Notes"), 0)
        try TrackerHistory.respell(root, folders: ["1-one"])
        let last = "1-one/Notes/\(deep)/\(long)-1199"
        let listed = TrackerHistory.run(["ls-files", "--", last], root: root)
        XCTAssertEqual(String(decoding: listed.output, as: UTF8.self), last + "\n")
    }


    /// Round 7, finding 5: a folder kept aside gets back, once it may be
    /// written, a folder that went of it with the mode it had.
    func testAFolderKeptAsideGetsBackAFolderWithItsMode() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        for name in ["a", "private/note", "z"] { write("1-one/" + name, name) }
        XCTAssertEqual(chmod(tracker + "/1-one/private", 0o700), 0)
        let prior = umask(0o022)
        defer { umask(prior) }
        await desk.rescan()
        let once = Once()
        await desk.setHooks(
            .init(beforeUnlinkingTaken: { [tracker] _, file in
                guard file == "1-one/z" else { return }
                once {
                    let aside = (asideFile(tracker, "z") as NSString).deletingLastPathComponent
                    XCTAssertTrue(FileManager.default.createFile(atPath: aside + "/peer", contents: Data("late".utf8)))
                    XCTAssertTrue(FileManager.default.createFile(atPath: tracker + "/1-one", contents: Data("occupant".utf8)))
                    XCTAssertEqual(chmod(aside, 0o555), 0)
                }
            }))

        let failure = await refusal { try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases)) }

        XCTAssertNotNil(failure)
        let aside = try XCTUnwrap(asideFolders().first)
        XCTAssertTrue(exists(aside + TrackerDesk.missingSuffix))
        XCTAssertEqual(chmod(tracker + "/" + aside, 0o755), 0)
        _ = await makeDesk().listing()
        XCTAssertEqual(read(aside + "/private/note"), "private/note")
        var info = stat()
        XCTAssertEqual(stat(tracker + "/" + aside + "/private", &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o700)
        XCTAssertFalse(exists(aside + TrackerDesk.missingSuffix))
    }

    // MARK: Review of task 174, round 6 (codex 2026-12-07)

    /// Round 6, finding 1: the rescue folder already holds a file by the
    /// rescued path, or is a file itself. The file goes beside, and no
    /// other work stops.
    private func checkTakenRescue(fileAtRoot: Bool) async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/notes/a", "original-A")
        write("1-one/notes/z", "remain-Z")
        let rescue = "1-one/" + TrackerHistory.rescueFolder
        write(fileAtRoot ? rescue : rescue + "/notes/a", "earlier rescue")
        await desk.rescan()
        let once = Once()
        await desk.setHooks(.init(beforeUnlinkingTaken: { [tracker] _, file in
            guard file == "1-one/notes/a" else { return }
            once {
                let old = asideFile(tracker, "notes")
                XCTAssertEqual(rename(old, old + "-moved"), 0)
                XCTAssertEqual(chmod(old + "-moved", 0o555), 0)
                XCTAssertTrue(FileManager.default.createFile(atPath: old, contents: Data("writer".utf8)))
            }
        }))
        let failure = await refusal { try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases)) }
        XCTAssertNotNil(failure)
        XCTAssertEqual(chmod(tracker + "/1-one/notes-moved", 0o755), 0)
        if fileAtRoot {
            for _ in 0..<2 {
                let problem = await refusal { try await self.addTask(self.makeDesk(), "Independent") }
                _ = ("R6 root rescue independent", String(describing: problem), "rows", rows().map(\.number))
                XCTAssertNil(problem, "independent task should be writable")
            }
            // Live, or in the snapshot of the task closed again.
            let kept = read(rescue) ?? rows().first { $0.number == 1 }.flatMap { show($0.commit, rescue) }
            XCTAssertEqual(kept?.trimmingCharacters(in: .newlines), "earlier rescue")
        } else {
            let fresh = makeDesk()
            for _ in 0..<2 { _ = await fresh.listing() }
            let row = try XCTUnwrap(rows().first { $0.number == 1 })
            _ = ("R6 rescue collision tree", git(["ls-tree", "-r", "--name-only", row.commit, "--", "1-one"]).output)
            _ = try await fresh.apply(.reopen(number: 1))
            let names = fm.subpaths(atPath: tracker + "/1-one") ?? []
            let originals = names.filter { read("1-one/" + $0) == "original-A" }
            _ = ("R6 rescue collision contents", originals, read(rescue + "/notes/a") ?? "nil", read("1-one/notes") ?? "nil")
            XCTAssertEqual(read(rescue + "/notes/a"), "earlier rescue")
            XCTAssertEqual(read("1-one/notes"), "writer")
            XCTAssertFalse(originals.isEmpty, "original-A must come back on reopen")
        }
    }

    func testARescueWhereAnEarlierOneIsGoesBeside() async throws { try await checkTakenRescue(fileAtRoot: false) }
    func testAFileAtTheRescueFolderDoesNotStopTheTracker() async throws { try await checkTakenRescue(fileAtRoot: true) }

    /// Round 6, finding 2: a writer blocks a path in a folder it renamed.
    /// The file taken of it is not taken for back there: it comes back at
    /// the old name, and reopening finds it.
    func testAFileBlockedInARenamedFolderComesBackAtTheOldName() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/notes/inner/a", "taken-A")
        write("1-one/notes/m", "marker")
        write("1-one/notes/z", "remain-Z")
        await desk.rescan()
        let once = Once()
        await desk.setHooks(.init(beforeUnlinkingTaken: { [tracker] _, file in
            guard file == "1-one/notes/m" else { return }
            once {
                let old = asideFile(tracker, "notes")
                XCTAssertEqual(rename(old, old + "-moved"), 0)
                XCTAssertTrue(FileManager.default.createFile(atPath: old + "-moved/inner", contents: Data("writer".utf8)))
            }
        }))
        _ = await refusal { try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases)) }
        let fresh = makeDesk()
        for _ in 0..<2 { _ = await fresh.listing() }
        let row = try XCTUnwrap(rows().first { $0.number == 1 })
        _ = ("R6 moved tree", git(["ls-tree", "-r", "--name-only", row.commit, "--", "1-one"]).output)
        _ = try await fresh.apply(.reopen(number: 1))
        XCTAssertEqual(read("1-one/notes-moved/inner"), "writer")
        XCTAssertEqual(read("1-one/notes-moved/z"), "remain-Z")
        let names = fm.subpaths(atPath: tracker + "/1-one") ?? []
        XCTAssertFalse(names.filter { read("1-one/" + $0) == "taken-A" }.isEmpty, "original absent after reopen")
    }

    /// Round 6, finding 3: a rollback left to the next preparation, which
    /// no longer knows the modes, makes the files for their owner alone.
    func testARollbackLaterKeepsFilesToTheirOwner() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        let openHeader = try XCTUnwrap(read("1-one/task.md"))
        write("1-one/a", "private")
        XCTAssertEqual(chmod(tracker + "/1-one/a", 0o600), 0)
        await desk.rescan()
        let once = Once()
        let prior = umask(0o022)
        defer { umask(prior) }
        await desk.setHooks(.init(beforeUnlinkingTaken: { [tracker] _, _ in
            once {
                let path = tracker + "/1-one"
                XCTAssertEqual(mkdir(path, 0o755), 0)
                XCTAssertTrue(FileManager.default.createFile(atPath: path + "/task.md", contents: Data(openHeader.utf8)))
                XCTAssertTrue(FileManager.default.createFile(atPath: path + "/peer", contents: Data("writer".utf8)))
                XCTAssertEqual(chmod(path, 0o555), 0)
            }
        }))
        let failure = await refusal { try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases)) }
        XCTAssertNotNil(failure)
        XCTAssertEqual(rows().map(\.number), [1])
        XCTAssertFalse(exists("1-one/a"))
        XCTAssertEqual(chmod(tracker + "/1-one", 0o755), 0)
        _ = await makeDesk().listing()
        XCTAssertEqual(read("1-one/a"), "private")
        XCTAssertEqual(read("1-one/peer"), "writer")
        var info = stat()
        XCTAssertEqual(stat(tracker + "/1-one/a", &info), 0)
        _ = ("R6 deferred mode", String(info.st_mode & 0o777, radix: 8))
        XCTAssertEqual(info.st_mode & 0o777, 0o600)
    }

    /// Round 6, finding 5: a note of an `item` aside, or one whose path is
    /// not a task folder's, stays.
    func testNotesNotOfATaskFolderStay() async throws {
        _ = try await createdDesk()
        write(".archiving-item-notes.place", "Buy milk")
        write(".archiving-1-notes.place", "photos/raw/1-one")
        write(".archiving-2-notes.place", "unrelated text")
        _ = await makeDesk().listing()
        XCTAssertEqual(read(".archiving-item-notes.place"), "Buy milk")
        XCTAssertEqual(read(".archiving-1-notes.place"), "photos/raw/1-one")
        XCTAssertEqual(read(".archiving-2-notes.place"), "unrelated text")
    }

    /// Round 6, finding 4: a folder made again by a rollback gets the mode
    /// it had.
    func testARollbackKeepsTheModeOfAFolderItMakesAgain() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/private/note", "private directory")
        write("1-one/z", "before")
        XCTAssertEqual(chmod(tracker + "/1-one/private", 0o700), 0)
        XCTAssertEqual(chmod(tracker + "/1-one/private/note", 0o644), 0)
        let prior = umask(0o022)
        defer { umask(prior) }
        await desk.rescan()
        let once = Once()
        await desk.setHooks(.init(beforeUnlinkingTaken: { [tracker] _, file in
            guard file == "1-one/task.md" else { return }
            once { writeAside(tracker, "z", "late") }
        }))
        _ = try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases))
        XCTAssertEqual(read("1-one/private/note"), "private directory")
        XCTAssertEqual(read("1-one/z"), "late")
        var info = stat()
        XCTAssertEqual(stat(tracker + "/1-one/private", &info), 0)
        _ = ("R6 immediate parent mode", String(info.st_mode & 0o777, radix: 8))
        XCTAssertEqual(info.st_mode & 0o777, 0o700)
    }
}

/// A file a writer holds open across hooks.
private final class HeldFile: @unchecked Sendable {
    private let lock = NSLock()
    private var file: Int32 = -1

    func open(_ path: String) {
        lock.withLock { file = Libc.open(path, O_WRONLY) }
    }

    /// Writes `text` over what the file holds, through the descriptor.
    func write(_ text: String) {
        lock.withLock {
            let bytes = Array(text.utf8)
            ftruncate(file, 0)
            _ = bytes.withUnsafeBytes { pwrite(file, $0.baseAddress, $0.count, 0) }
        }
    }

    /// Writes `text` at `offset`, leaving the rest as it is.
    func put(_ text: String, at offset: off_t) {
        lock.withLock {
            let bytes = Array(text.utf8)
            _ = bytes.withUnsafeBytes { pwrite(file, $0.baseAddress, $0.count, offset) }
        }
    }

    /// Writes `text` at `offset` and puts the file's times back as they
    /// were, as a sync keeping the source's time does.
    func putKeepingTime(_ text: String, at offset: off_t) {
        lock.withLock {
            var info = stat()
            fstat(file, &info)
            let bytes = Array(text.utf8)
            _ = bytes.withUnsafeBytes { pwrite(file, $0.baseAddress, $0.count, offset) }
            var times = accessAndModificationTimes(info)
            futimens(file, &times)
        }
    }

    func close() {
        lock.withLock {
            if file >= 0 { Libc.close(file) }
            file = -1
        }
    }
}

/// The path of `name` in the folder an archiving moved aside in `tracker`.
// Task 175: the AppleDouble files macOS writes on a volume without
// extended attributes (exFAT, FAT).
extension TrackerArchivingTests {
    /// A task with AppleDouble files beside its own goes into the archive
    /// without them: no snapshot holds them, as none holds `.DS_Store`.
    func testATaskWithAppleDoubleFilesGoesWithoutThem() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/._task.md", appleDoubleText)
        write("1-one/assets/._img.png", appleDoubleText)
        write("._1-one", appleDoubleText)
        await desk.rescan()

        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        await desk.rescan()

        XCTAssertEqual(rows().map(\.number), [1])
        XCTAssertFalse(exists("1-one"))
        let row = try XCTUnwrap(rows().first)
        XCTAssertNotNil(show(row.commit, "1-one/task.md"))
        XCTAssertNil(show(row.commit, "1-one/._task.md"))
        XCTAssertNil(show(row.commit, "1-one/assets/._img.png"))
        XCTAssertNil(show("HEAD", "._1-one"))
    }

    /// A snapshot an older build made with AppleDouble files in it: the
    /// reopen lays the folder out without them, and it goes into the
    /// archive again. The old snapshot keeps their bytes.
    func testAReopenLeavesOutTheAppleDoubleFilesAnOldSnapshotHolds() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        let closed = try XCTUnwrap(rows().first)
        write("double", appleDoubleText)
        let blob = git(["hash-object", "-w", "double"]).output
        try fm.removeItem(atPath: tracker + "/double")
        XCTAssertEqual(git(["read-tree", closed.commit]).status, 0)
        for file in ["1-one/._task.md", "1-one/assets/._img.png"] {
            XCTAssertEqual(git(["update-index", "--add", "--cacheinfo", "100644,\(blob),tracker/\(file)"]).status, 0)
        }
        let tree = git(["write-tree"]).output
        let older = git(["commit-tree", tree, "-p", closed.commit, "-m", "An older snapshot"]).output
        XCTAssertEqual(git(["read-tree", "HEAD"]).status, 0)
        let index = try XCTUnwrap(read(TrackerArchive.fileName))
        write(TrackerArchive.fileName, index.replacingOccurrences(of: closed.commit, with: older))
        XCTAssertEqual(git(["commit", "-q", "-a", "-m", "An older index"]).status, 0)
        await desk.rescan()
        let first = try XCTUnwrap(rows().first)
        XCTAssertEqual(first.commit, older)

        _ = try await desk.apply(.reopen(number: 1))
        XCTAssertTrue(exists("1-one/task.md"))
        XCTAssertFalse(exists("1-one/._task.md"))
        XCTAssertFalse(exists("1-one/assets/._img.png"))
        _ = try await desk.apply(.setStatus(number: 1, status: .done))

        XCTAssertEqual(rows().map(\.number), [1])
        XCTAssertFalse(exists("1-one"))
        XCTAssertNotNil(show(first.commit, "1-one/._task.md"))
    }
}

// Round 1 of the review of task 175.
extension TrackerArchivingTests {
    /// A file named `._…` that is no AppleDouble file (no header) is the
    /// owner's: git leaves it out by its name, so the close holds the task
    /// rather than drop the file. The real AppleDouble file beside it goes
    /// with the folder once the owner's file is gone.
    func testReview175RealFilesAndLinks() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/._work.txt", "ordinary text\n")
        write("1-one/._task.md", appleDoubleText)
        await desk.rescan()

        _ = try? await desk.apply(.setStatus(number: 1, status: .done))
        await desk.rescan()

        XCTAssertEqual(rows(), [])
        XCTAssertEqual(read("1-one/._work.txt"), "ordinary text\n")
        XCTAssertTrue(exists("1-one/task.md"))
        XCTAssertTrue(exists("1-one/._task.md"))

        try fm.removeItem(atPath: tracker + "/1-one/._work.txt")
        await desk.rescan()

        XCTAssertEqual(rows().map(\.number), [1])
        XCTAssertFalse(exists("1-one"))
    }

    /// A `.gitignore` among a task's files that takes back `*.md` takes
    /// back `._notes.md` from the history's excludes: the commit still
    /// leaves it out, and the close goes.
    func testReview175TaskGitignoreBringsAppleDoubleBack() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/assets/.gitignore", "*\n!*.md\n!.gitignore\n")
        write("1-one/assets/notes.md", "real document\n")
        write("1-one/assets/._notes.md", appleDoubleText)
        try await addTask(desk, "Two")
        XCTAssertNotNil(show("HEAD", "1-one/assets/notes.md"))
        XCTAssertNil(show("HEAD", "1-one/assets/._notes.md"))

        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        await desk.rescan()

        XCTAssertEqual(rows().map(\.number), [1])
        XCTAssertFalse(exists("1-one"))
        let row = try XCTUnwrap(rows().first)
        XCTAssertNil(show(row.commit, "1-one/assets/._notes.md"))
    }

    /// The same for `.DS_Store` and a `.gitignore` that takes back `.*`.
    func testReview175TaskGitignoreBringsFindersFileBack() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "One")
        write("1-one/assets/.gitignore", "*\n!.*\n")
        write("1-one/assets/.DS_Store", "finder\n")
        try await addTask(desk, "Two")
        XCTAssertNotNil(show("HEAD", "1-one/assets/.gitignore"))
        XCTAssertNil(show("HEAD", "1-one/assets/.DS_Store"))

        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        await desk.rescan()

        XCTAssertEqual(rows().map(\.number), [1])
        XCTAssertFalse(exists("1-one"))
    }
}

private func asideFile(_ tracker: String, _ name: String) -> String {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: tracker)) ?? []
    let aside = names.first { $0.hasPrefix(".archiving-") && !$0.hasSuffix(".place") && !$0.hasSuffix(".trash") }
    return tracker + "/" + (aside ?? "") + "/" + name
}
