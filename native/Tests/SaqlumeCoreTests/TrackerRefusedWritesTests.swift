#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import XCTest

@testable import SaqlumeCore

/// What a write leaves when it is refused, or must not be made: a new item
/// whose commit git refused is taken back, its number skipped, so a retry
/// makes one copy; the sweep of old names writes nothing where the tracker
/// takes no changes; a session hears the number it was given (codex review
/// 2026-12-01, findings 7, 12 and 19).
final class TrackerRefusedWritesTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.saqlume/tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let now = ISO8601DateFormatter().date(from: "2026-11-30T10:00:00Z")!
    private let agent = TrackerAgent(holder: "claude unit", author: "session unit")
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

    private func createdDesk() async throws -> TrackerDesk {
        let desk = makeDesk()
        _ = try await desk.apply(.create)
        return desk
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

    /// Git run by the test itself, with none of the process's `GIT_*`.
    @discardableResult
    private func git(_ arguments: [String], in folder: String? = nil) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: TrackerHistory.git()!)
        let named = folder == nil ? ["--git-dir=\(history(tracker))/.git", "--work-tree=\(history(tracker))"] : []
        process.arguments =
            named + ["--no-optional-locks", "-c", "user.name=Test", "-c", "user.email=test@localhost"]
            + arguments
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

    /// Git run from a hook, as another client of the history would.
    @discardableResult
    private static func git(_ arguments: [String], tracker: String) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: TrackerHistory.git()!)
        process.arguments =
            ["--git-dir=\(history(tracker))/.git", "--work-tree=\(history(tracker))"]
            + ["-c", "user.name=Test", "-c", "user.email=test@localhost"] + arguments
        process.currentDirectoryURL = URL(fileURLWithPath: tracker)
        process.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return -1 }
        process.waitUntilExit()
        return process.terminationStatus
    }

    /// The item folders `HEAD` holds, top level and in epics.
    private func committedFolders() -> [String] {
        git(["ls-tree", "-r", "--name-only", "HEAD"]).output.split(separator: "\n")
            .map(String.init)
            .filter { $0.hasSuffix("/task.md") || $0.hasSuffix("/epic.md") }
            .map { ($0 as NSString).deletingLastPathComponent }
            .sorted()
    }

    private func liveFolders() -> [String] {
        ((try? fm.contentsOfDirectory(atPath: tracker)) ?? [])
            .filter { TrackerFolderName($0) != nil }
            .sorted()
    }

    /// Runs `body` with the history's index locked, as a git busy elsewhere
    /// holds it: every commit is refused.
    private func withGitBusy<T>(_ body: () async throws -> T) async rethrows -> T {
        let lock = tracker.parentPath + "/.git/index.lock"
        XCTAssertTrue(fm.createFile(atPath: lock, contents: Data()))
        defer { try? fm.removeItem(atPath: lock) }
        return try await body()
    }

    private func refusal<T>(_ body: () async throws -> T) async -> TrackerRefusal? {
        do {
            _ = try await body()
            return nil
        } catch {
            return error as? TrackerRefusal
        }
    }

    // MARK: Finding 7: a refused new item is taken back

    /// A session's `add_task` git refused leaves no folder; its number is
    /// skipped, and the retry makes one task, which the answer names.
    func testAnAgentsAddGitRefusedLeavesNoCopy() async throws {
        let desk = try await createdDesk()
        let change = TrackerChange.agentAddTask(
            epic: nil, title: "Review task", body: "Same request", slug: nil, by: agent)

        let refused = await withGitBusy { await refusal { try await desk.applyingForAgent(change, number: nil) } }

        guard case .gitFailed = refused else { return XCTFail("\(String(describing: refused))") }
        XCTAssertEqual(liveFolders(), [])
        XCTAssertEqual(read(".last-number"), "1\n")

        let retried = try await desk.applyingForAgent(change, number: nil)

        XCTAssertEqual(retried.item.number, 2)
        XCTAssertEqual(retried.index.items.map(\.number), [2])
        XCTAssertEqual(committedFolders(), ["2-review-task"])
        XCTAssertEqual(git(["show", "HEAD:tracker/.last-number"]).output, "2")
        XCTAssertEqual(git(["status", "--porcelain"]).output, "")
    }

    /// The window's new task and new epic the same.
    func testTheWindowsAddGitRefusedLeavesNoCopy() async throws {
        let desk = try await createdDesk()

        let task = await withGitBusy {
            await refusal { try await desk.apply(.addTask(epic: nil, title: "One", body: nil, after: nil)) }
        }
        let epic = await withGitBusy {
            await refusal { try await desk.apply(.addEpic(title: "Epic", after: nil)) }
        }

        guard case .gitFailed = task, case .gitFailed = epic else {
            return XCTFail("\(String(describing: task)) \(String(describing: epic))")
        }
        XCTAssertEqual(liveFolders(), [])
        XCTAssertEqual(read(".last-number"), "2\n")

        let made = try await desk.apply(.addTask(epic: nil, title: "One", body: nil, after: nil))

        XCTAssertEqual(made.items.map(\.number), [3])
        XCTAssertEqual(committedFolders(), ["3-one"])
    }

    /// A move of `TODO.md` git refused takes back every item it made; the
    /// retry makes each once.
    func testAnImportGitRefusedLeavesNoCopy() async throws {
        let desk = try await createdDesk()
        let change = TrackerChange.importTodo(
            epics: [TrackerImportEpic(title: "Payments", tasks: [TrackerImportTask(title: "Refunds", body: nil)])],
            tasks: [TrackerImportTask(title: "A", body: nil), TrackerImportTask(title: "B", body: nil)])

        let refused = await withGitBusy { await refusal { try await desk.apply(change) } }

        guard case .gitFailed = refused else { return XCTFail("\(String(describing: refused))") }
        XCTAssertEqual(liveFolders(), [])
        XCTAssertEqual(read(".last-number"), "4\n")

        let made = try await desk.apply(change)

        XCTAssertEqual(made.items.map(\.title).sorted(), ["A", "B", "Payments", "Refunds"])
        XCTAssertEqual(committedFolders(), ["5-a", "6-b", "7-payments", "7-payments/8-refunds"])
    }

    /// An import git refused, one of whose tasks another client of the
    /// history committed meanwhile, takes back none of its items: the
    /// committed task keeps its epic (codex review 2026-12-06, round 7,
    /// finding 4).
    func testAnImportPartlyCommittedElsewhereKeepsEveryItem() async throws {
        let desk = try await createdDesk()
        let tracker = self.tracker
        await desk.setHooks(
            .init(beforeCommit: { _, folder in
                guard folder == "1-payments/3-chargebacks" else { return }
                Self.git(["add", "1-payments/2-refunds/task.md"], tracker: tracker)
                Self.git(["commit", "-q", "-m", "Another client"], tracker: tracker)
                FileManager.default.createFile(atPath: tracker.parentPath + "/.git/index.lock", contents: nil)
            }))
        let change = TrackerChange.importTodo(
            epics: [
                TrackerImportEpic(
                    title: "Payments",
                    tasks: [
                        TrackerImportTask(title: "Refunds", body: nil),
                        TrackerImportTask(title: "Chargebacks", body: nil),
                    ])
            ],
            tasks: [])

        let refused = await refusal { try await desk.apply(change) }
        await desk.setHooks(.init())
        try fm.removeItem(atPath: tracker.parentPath + "/.git/index.lock")
        await desk.rescan()

        guard case .gitFailed = refused else { return XCTFail("\(String(describing: refused))") }
        XCTAssertEqual(committedFolders(), ["1-payments", "1-payments/2-refunds", "1-payments/3-chargebacks"])
        let index = await desk.index()
        XCTAssertEqual(index.items.map(\.title).sorted(), ["Chargebacks", "Payments", "Refunds"])
    }

    /// A new item whose file will not go stays, and its change is owed as
    /// it was, not as numbers skipped (codex review 2026-12-06, round 7,
    /// finding 5).
    func testANewItemThatWillNotGoKeepsItsChangesMessage() async throws {
        let desk = try await createdDesk()
        let tracker = self.tracker
        await desk.setHooks(
            .init(beforeCommit: { _, folder in
                guard folder == "2-b" else { return }
                chmod(tracker + "/1-a", 0o555)
            }))
        let change = TrackerChange.importTodo(
            epics: [], tasks: [TrackerImportTask(title: "A", body: nil), TrackerImportTask(title: "B", body: nil)])

        let refused = await withGitBusy { await refusal { try await desk.apply(change) } }
        chmod(tracker + "/1-a", 0o755)
        await desk.setHooks(.init())
        await desk.rescan()

        guard case .gitFailed = refused else { return XCTFail("\(String(describing: refused))") }
        XCTAssertEqual(committedFolders(), ["1-a"])
        XCTAssertEqual(git(["log", "-1", "--format=%s"]).output, "Import tasks from To Do")
    }

    /// A new item git refused while it could not read the history goes all
    /// the same, for the change made no commit that could hold it: a retry
    /// makes it once (round 7, finding 4).
    func testANewItemGitCouldNotReadTheHistoryForGoes() async throws {
        let desk = try await createdDesk()
        let objects = tracker.parentPath + "/.git/objects"
        await desk.setHooks(
            .init(beforeCommit: { _, folder in
                guard !folder.isEmpty else { return }
                chmod(objects, 0o000)
            }))

        let refused = await refusal { try await desk.apply(.addTask(epic: nil, title: "A", body: nil, after: nil)) }
        chmod(objects, 0o755)
        await desk.setHooks(.init())
        let made = try await desk.apply(.addTask(epic: nil, title: "A", body: nil, after: nil))

        guard case .gitFailed = refused else { return XCTFail("\(String(describing: refused))") }
        XCTAssertEqual(made.items.map(\.title), ["A"])
        XCTAssertEqual(liveFolders().count, 1)
    }

    /// An epic whose task will not go keeps its file: without it the task
    /// would drop out of the list (codex review 2026-12-06, round 8,
    /// finding 2).
    func testAnEpicWhoseTaskWillNotGoStays() async throws {
        let desk = try await createdDesk()
        let tracker = self.tracker
        await desk.setHooks(
            .init(beforeCommit: { _, folder in
                guard folder == "1-payments/3-chargebacks" else { return }
                chmod(tracker + "/1-payments/2-refunds", 0o555)
            }))
        let change = TrackerChange.importTodo(
            epics: [
                TrackerImportEpic(
                    title: "Payments",
                    tasks: [
                        TrackerImportTask(title: "Refunds", body: nil),
                        TrackerImportTask(title: "Chargebacks", body: nil),
                    ])
            ],
            tasks: [])

        let refused = await withGitBusy { await refusal { try await desk.apply(change) } }
        chmod(tracker + "/1-payments/2-refunds", 0o755)
        await desk.setHooks(.init())
        await desk.rescan()

        guard case .gitFailed = refused else { return XCTFail("\(String(describing: refused))") }
        XCTAssertEqual(committedFolders(), ["1-payments", "1-payments/2-refunds"])
        let index = await desk.index()
        XCTAssertEqual(index.items.map(\.title).sorted(), ["Payments", "Refunds"])
    }

    // MARK: Finding 12: the sweep writes nothing where changes are refused

    private func closedTaskWithAnOldName() throws {
        write("1-one/task.md", "---\ntitle: One\nstatus: done\nclosed: 2025-01-01T00:00:00Z\norder: 1024\n---\n")
        try fm.createSymbolicLink(atPath: tracker + "/1-old", withDestinationPath: "1-one")
    }

    /// A tracker the project's git tracks keeps the link of an old name
    /// through the sweep: deleting it would be a change in the project's
    /// tree before the owner untracks it.
    func testTheSweepLeavesATrackerOfTheProjectsGitAlone() async throws {
        try closedTaskWithAnOldName()
        XCTAssertEqual(git(["init", "-q"], in: project).status, 0)
        XCTAssertEqual(git(["add", "-A"], in: project).status, 0)
        XCTAssertEqual(git(["commit", "-q", "-m", "Project"], in: project).status, 0)
        let desk = makeDesk()
        let before = await desk.listing().index
        XCTAssertEqual(before.git, .inProjectGit)

        await desk.sweepAliases(now: Date(timeIntervalSince1970: 1_800_000_000))

        XCTAssertNotNil(try? fm.destinationOfSymbolicLink(atPath: tracker + "/1-old"))
        XCTAssertEqual(git(["status", "--porcelain"], in: project).output, "")
    }

    /// Without git the same: the tracker is only read.
    func testTheSweepLeavesATrackerWithoutGitAlone() async throws {
        try closedTaskWithAnOldName()
        TrackerHistory.locate = { nil }
        TrackerHistory.foundGit.withLock { $0 = nil }
        let desk = makeDesk()
        let before = await desk.listing().index
        XCTAssertEqual(before.git, .missing)

        await desk.sweepAliases(now: Date(timeIntervalSince1970: 1_800_000_000))

        XCTAssertNotNil(try? fm.destinationOfSymbolicLink(atPath: tracker + "/1-old"))
    }

    // MARK: Finding 19: the number a session is told

    /// `.last-number` set back below a live folder, into the hole a deleted
    /// one left: the session hears the number its task got, not the highest
    /// live one.
    func testASessionHearsTheNumberItsTaskGot() async throws {
        let desk = try await createdDesk()
        for title in ["Old first", "Existing item"] {
            _ = try await desk.apply(.addTask(epic: nil, title: title, body: nil, after: nil))
        }
        _ = try await desk.apply(.remove(number: 1, withTasks: false))
        write(".last-number", "0\n")

        let reply = try await desk.applyingForAgent(
            .agentAddTask(epic: nil, title: "New item", body: "Requested", slug: nil, by: agent), number: nil)

        let made = try XCTUnwrap(reply.index.items.first { $0.title == "New item" })
        XCTAssertEqual(reply.item.number, made.number)
        XCTAssertEqual(reply.item.title, "New item")
        XCTAssertTrue(reply.folder.hasSuffix("/" + made.folder), reply.folder)
    }

    /// A new item git refused is taken back by removing only the file the
    /// helper wrote: a file someone saved into its folder meanwhile stays,
    /// and so does the folder.
    func testTakingBackANewItemKeepsAFileSavedIntoIt() async throws {
        let desk = try await createdDesk()
        let tracker = self.tracker
        await desk.setHooks(
            .init(beforeCommit: { _, folder in
                guard !folder.isEmpty else { return }
                try? "saved meanwhile\n".write(
                    toFile: tracker + "/" + folder + "/notes.txt", atomically: false, encoding: .utf8)
            }))

        let refused = await withGitBusy {
            await refusal { try await desk.apply(.addTask(epic: nil, title: "Draft", body: nil, after: nil)) }
        }

        guard case .gitFailed = refused else { return XCTFail("\(String(describing: refused))") }
        XCTAssertEqual(read("1-draft/notes.txt"), "saved meanwhile\n")
        XCTAssertNil(read("1-draft/task.md"))
    }

    // Review of task 103, finding 20: a note made of the workflow file as it
    // was read is not written over one the owner saved since, nor in place
    // of one saved where there was none.
    func testANoteOnAWorkflowSavedSinceIsRefused() async throws {
        let desk = try await createdDesk()
        let (was, saved, note) = Self.workflowTexts
        write(TrackerDesk.workflowFile, saved)
        for read in [was, nil] {
            let refused = await noting(desk, was: read, note)
            XCTAssertEqual(refused, .workflowChanged, "\(String(describing: read))")
            XCTAssertEqual(self.read(TrackerDesk.workflowFile), saved)
        }
    }

    // Task 162: the owner's editor saves the workflow file after the desk
    // found it as read and before the note's file takes its place. The
    // owner's file stays, the note is refused, and nothing is left beside it.
    func testAWorkflowSavedJustBeforeTheNoteStays() async throws {
        let desk = try await createdDesk()
        let (was, saved, note) = Self.workflowTexts
        write(TrackerDesk.workflowFile, was)
        await desk.setHooks(
            .init(beforeWorkflowNote: { _, path in
                // As an editor saves: a new file put in the old one's place.
                try? saved.write(toFile: path, atomically: true, encoding: .utf8)
            }))

        let refused = await noting(desk, was: was, note)

        XCTAssertEqual(refused, .workflowChanged)
        XCTAssertEqual(read(TrackerDesk.workflowFile), saved)
        XCTAssertEqual(try workflowFiles(), [TrackerDesk.workflowFile])
    }

    // Task 162: an editor that writes into the file in place, not through a
    // new one, between the look and the write, keeps its text as well.
    func testAWorkflowWrittenInPlaceJustBeforeTheNoteStays() async throws {
        let desk = try await createdDesk()
        let (was, saved, note) = Self.workflowTexts
        write(TrackerDesk.workflowFile, was)
        await desk.setHooks(
            .init(beforeWorkflowNote: { _, path in
                try? saved.write(toFile: path, atomically: false, encoding: .utf8)
            }))

        let refused = await noting(desk, was: was, note)

        XCTAssertEqual(refused, .workflowChanged)
        XCTAssertEqual(read(TrackerDesk.workflowFile), saved)
        XCTAssertEqual(try workflowFiles(), [TrackerDesk.workflowFile])
    }

    // Task 162: a file the owner saved where there was none, between the
    // look and the write, stays, and the note is refused as changed.
    func testAWorkflowMadeJustBeforeTheNoteStays() async throws {
        let desk = try await createdDesk()
        let (_, saved, note) = Self.workflowTexts
        await desk.setHooks(
            .init(beforeWorkflowNote: { _, path in
                try? saved.write(toFile: path, atomically: true, encoding: .utf8)
            }))

        let refused = await noting(desk, was: nil, note)

        XCTAssertEqual(refused, .workflowChanged)
        XCTAssertEqual(read(TrackerDesk.workflowFile), saved)
        XCTAssertEqual(try workflowFiles(), [TrackerDesk.workflowFile])
    }

    // Task 162: with nothing saved meanwhile the note takes the file's
    // place, and nothing is left beside it.
    func testANoteOnTheFileAsReadIsWritten() async throws {
        let desk = try await createdDesk()
        let (was, _, note) = Self.workflowTexts
        write(TrackerDesk.workflowFile, was)

        let refused = await noting(desk, was: was, note)

        XCTAssertNil(refused)
        XCTAssertEqual(read(TrackerDesk.workflowFile), note)
        XCTAssertEqual(try workflowFiles(), [TrackerDesk.workflowFile])
    }

    // Review of task 162, finding 2 (Important): a volume that cannot swap
    // two files takes no note, so a save made meanwhile stays.
    func testAVolumeThatCannotSwapTakesNoNote() async throws {
        let desk = try await createdDesk()
        let (was, saved, note) = Self.workflowTexts
        write(TrackerDesk.workflowFile, was)
        await desk.setHooks(
            .init(
                beforeWorkflowNote: { _, path in
                    try? saved.write(toFile: path, atomically: true, encoding: .utf8)
                },
                workflowSwap: { _, _ in
                    errno = ENOTSUP
                    return -1
                }))

        let refused = await noting(desk, was: was, note)

        guard case .workflowWriteFailed = refused else { return XCTFail("\(String(describing: refused))") }
        XCTAssertEqual(read(TrackerDesk.workflowFile), saved)
        XCTAssertEqual(try workflowFiles(), [TrackerDesk.workflowFile])
    }

    // Review of task 162, finding 3: the editor saves twice, the second
    // time before the first save is put back. The second, newer save is
    // what stays.
    func testASecondSaveBeforeThePutBackStays() async throws {
        let desk = try await createdDesk()
        let (was, saved, note) = Self.workflowTexts
        let second = saved + "\nmine again\n"
        write(TrackerDesk.workflowFile, was)
        let calls = Calls()
        await desk.setHooks(
            .init(workflowSwap: { one, other in
                let text = calls.next() == 1 ? saved : second
                try? text.write(toFile: other, atomically: true, encoding: .utf8)
                return TrackerWorkflowFiles.swapPlaces(one, other)
            }))

        let refused = await noting(desk, was: was, note)

        XCTAssertEqual(refused, .workflowChanged)
        XCTAssertEqual(read(TrackerDesk.workflowFile), second)
        XCTAssertEqual(try workflowFiles(), [TrackerDesk.workflowFile])
    }

    // Review of task 162, finding 4: when the swap back fails, the owner's
    // save still goes back in place, and no file of either is left beside.
    func testAPutBackThatCannotSwapStillPutsTheSaveBack() async throws {
        let desk = try await createdDesk()
        let (was, saved, note) = Self.workflowTexts
        write(TrackerDesk.workflowFile, was)
        let calls = Calls()
        await desk.setHooks(
            .init(workflowSwap: { one, other in
                guard calls.next() == 1 else {
                    errno = EBUSY
                    return -1
                }
                try? saved.write(toFile: other, atomically: true, encoding: .utf8)
                return TrackerWorkflowFiles.swapPlaces(one, other)
            }))

        let refused = await noting(desk, was: was, note)

        XCTAssertEqual(refused, .workflowChanged)
        XCTAssertEqual(read(TrackerDesk.workflowFile), saved)
        XCTAssertEqual(try workflowFiles(), [TrackerDesk.workflowFile])
    }

    // Review of task 162, finding 4: a file the owner took away after the
    // save and before the swap back stays away, and the save is not left
    // beside it for the tracker's commit to take.
    func testAFileTakenAwayBeforeThePutBackStaysAway() async throws {
        let desk = try await createdDesk()
        let (was, saved, note) = Self.workflowTexts
        write(TrackerDesk.workflowFile, was)
        let calls = Calls()
        await desk.setHooks(
            .init(workflowSwap: { one, other in
                if calls.next() == 1 {
                    try? saved.write(toFile: other, atomically: true, encoding: .utf8)
                } else {
                    unlink(other)
                }
                return TrackerWorkflowFiles.swapPlaces(one, other)
            }))

        let refused = await noting(desk, was: was, note)

        XCTAssertEqual(refused, .workflowChanged)
        XCTAssertEqual(try workflowFiles(), [])
    }

    // Review of task 162, finding 8: a file taken away between the look and
    // the write is refused as changed, and none is made in its place.
    func testAFileTakenAwayBeforeTheNoteStaysAway() async throws {
        let desk = try await createdDesk()
        let (was, _, note) = Self.workflowTexts
        write(TrackerDesk.workflowFile, was)
        await desk.setHooks(.init(beforeWorkflowNote: { _, path in unlink(path) }))

        let refused = await noting(desk, was: was, note)

        XCTAssertEqual(refused, .workflowChanged)
        XCTAssertEqual(try workflowFiles(), [])
    }

    // Review of task 162, finding 7: a link put in the file's place just
    // before the swap, to a file of the very bytes read, is not the file
    // read: it goes back in place, and what it leads to is not touched.
    func testALinkPutJustBeforeTheSwapStays() async throws {
        let desk = try await createdDesk()
        let (was, _, note) = Self.workflowTexts
        write(TrackerDesk.workflowFile, was)
        let target = project + "/elsewhere.md"
        try was.write(toFile: target, atomically: true, encoding: .utf8)
        let calls = Calls()
        await desk.setHooks(
            .init(workflowSwap: { one, other in
                if calls.next() == 1 {
                    unlink(other)
                    symlink(target, other)
                }
                return TrackerWorkflowFiles.swapPlaces(one, other)
            }))

        let refused = await noting(desk, was: was, note)

        XCTAssertEqual(refused, .workflowChanged)
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: tracker + "/" + TrackerDesk.workflowFile), target)
        XCTAssertEqual(try String(contentsOfFile: target, encoding: .utf8), was)
        XCTAssertEqual(try workflowFiles(), [TrackerDesk.workflowFile])
    }

    // Review of task 162, finding 6: two spellings of one letter are two
    // files. A save that only changes how a letter is written is a change,
    // before the desk looks and after.
    func testASaveThatOnlyRespellsALetterIsAChange() async throws {
        let desk = try await createdDesk()
        let head = TrackerWorkflowDocument.extendsMark + "\n\n# Task\n\n## Build {id: build}\n\n"
        let was = head + "Open caf\u{E9}.md.\n"
        let saved = head + "Open cafe\u{301}.md.\n"
        let note = was + "<!-- dismissed #1 2026-12-05 10:20 -->\n"
        write(TrackerDesk.workflowFile, saved)
        let calls = Calls()
        await desk.setHooks(
            .init(workflowSwap: { one, other in
                _ = calls.next()
                return TrackerWorkflowFiles.swapPlaces(one, other)
            }))
        let before = await noting(desk, was: was, note)
        XCTAssertEqual(before, .workflowChanged)
        // The desk's own look tells them apart: no swap is tried.
        XCTAssertEqual(calls.next(), 1)

        write(TrackerDesk.workflowFile, was)
        await desk.setHooks(
            .init(beforeWorkflowNote: { _, path in
                try? saved.write(toFile: path, atomically: true, encoding: .utf8)
            }))
        let after = await noting(desk, was: was, note)

        XCTAssertEqual(after, .workflowChanged)
        XCTAssertEqual(fm.contents(atPath: tracker + "/" + TrackerDesk.workflowFile), Data(saved.utf8))
    }

    /// The text read, a save of the owner's, and the note made of the text.
    private static let workflowTexts: (was: String, saved: String, note: String) = {
        let was = TrackerWorkflowDocument.extendsMark + "\n\n# Task\n"
        return (
            was, was + "\n## Build {id: build}\n\nmine\n", was + "<!-- dismissed #1 2026-12-05 10:20 -->\n"
        )
    }()

    /// The refusal of a note `text` made of the workflow file read as `was`.
    private func noting(_ desk: TrackerDesk, was: String?, _ text: String) async -> TrackerRefusal? {
        await refusal {
            try await desk.apply(
                .noteStage(stage: "build", task: 1, action: .dismiss, was: was.map { Data($0.utf8) }, text: text))
        }
    }

    /// Everything in `.saqlume/tracker/` named after the workflow file, the desk's
    /// temporary files (`.workflow.md.tmp-…`) included.
    private func workflowFiles() throws -> [String] {
        try fm.contentsOfDirectory(atPath: tracker).filter { $0.contains(TrackerDesk.workflowFile) }.sorted()
    }

    /// Counts the calls of a hook, which come one after another.
    private final class Calls: @unchecked Sendable {
        private var count = 0
        func next() -> Int {
            count += 1
            return count
        }
    }
}

// Round 10 of the commit race review: taking back a refused change's new
// items.
extension TrackerRefusedWritesTests {
    /// The scan's commit of an edit made outside, before the change made
    /// anything, does not keep the change's new item: a retry makes it once.
    func testAnOutsideEditCommittedBeforeANewItemDoesNotKeepIt() async throws {
        let desk = try await createdDesk()
        let tracker = self.tracker
        let change = TrackerChange.addTask(epic: nil, title: "One", body: nil, after: nil)
        _ = try await desk.apply(.addTask(epic: nil, title: "Existing", body: nil, after: nil))
        let existing = try XCTUnwrap(read("1-existing/task.md"))
        write("1-existing/task.md", existing.replacingOccurrences(of: "title: Existing", with: "title: Edited"))
        await desk.setHooks(.init(beforeCommit: { _, folder in
            guard folder == "2-one" else { return }
            FileManager.default.createFile(atPath: tracker.parentPath + "/.git/index.lock", contents: nil)
        }))
        let refused = await refusal { try await desk.apply(change) }
        await desk.setHooks(.init())
        try fm.removeItem(atPath: tracker.parentPath + "/.git/index.lock")
        guard case .gitFailed = refused else { return XCTFail("expected git failure") }
        XCTAssertEqual(git(["log", "-1", "--format=%s"]).output, "Changed outside saqlume")
        XCTAssertEqual(committedFolders(), ["1-existing"])
        let retried = try await desk.apply(change)
        XCTAssertEqual(retried.items.filter { $0.title == "One" }.count, 1)
    }

    /// An item another client committed and wrote again stays when git
    /// cannot read the history: its bytes are not the desk's.
    func testANewItemWrittenElsewhereStaysWhenTheHistoryCannotBeRead() async throws {
        let desk = try await createdDesk()
        let tracker = self.tracker
        let first = "1-payments/2-refunds/task.md"
        await desk.setHooks(.init(beforeCommit: { _, folder in
            guard folder == "1-payments/3-chargebacks" else { return }
            XCTAssertEqual(Self.git(["add", "--", first], tracker: tracker), 0)
            XCTAssertEqual(Self.git(["commit", "-q", "-m", "External"], tracker: tracker), 0)
            let path = tracker + "/" + first
            let old = try! String(contentsOfFile: path, encoding: .utf8)
            try! (old + "\nowner's only copy\n").write(toFile: path, atomically: false, encoding: .utf8)
            XCTAssertEqual(chmod(tracker.parentPath + "/.git/objects", 0o000), 0)
        }))
        let change = TrackerChange.importTodo(epics: [TrackerImportEpic(title: "Payments", tasks: [
            TrackerImportTask(title: "Refunds", body: nil), TrackerImportTask(title: "Chargebacks", body: nil)])], tasks: [])
        let refused = await refusal { try await desk.apply(change) }
        chmod(tracker.parentPath + "/.git/objects", 0o755)
        await desk.setHooks(.init())
        guard case .gitFailed = refused else { return XCTFail("expected git failure") }
        XCTAssertTrue(read(first)?.contains("owner's only copy") == true)
        XCTAssertNotNil(read("1-payments/epic.md"))
    }

    /// A sibling written elsewhere as another item's commit is seen stays.
    func testASiblingWrittenAsAnotherItemIsCommittedStays() async throws {
        let desk = try await createdDesk()
        let tracker = self.tracker
        let other = "1-payments/2-refunds/task.md"
        let committed = "1-payments/3-chargebacks/task.md"
        let real = try XCTUnwrap(TrackerHistory.git())
        let shim = project + "/git-shim"
        let once = project + "/checked"
        let script = """
        #!/bin/sh
        last=
        for arg do last=$arg; done
        if [ "$last" = 'tracker/\(committed)' ]; then
          case " $* " in *" ls-tree --name-only HEAD -- "*)
            if [ -e '\(once)' ] && [ -e '\(tracker.parentPath)/.git/index.lock' ]; then
              rm '\(tracker.parentPath)/.git/index.lock' || exit 90
              '\(real)' add -- 'tracker/\(committed)' || exit 91
              '\(real)' -c user.name=T -c user.email=t@local commit -qm External || exit 92
              printf '\\nonly in sibling\\n' >> '\(tracker)/\(other)' || exit 93
            else
              touch '\(once)'
            fi ;;
          esac
        fi
        exec '\(real)' "$@"
        """
        try script.write(toFile: shim, atomically: false, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shim)
        TrackerHistory.foundGit.withLock { $0 = shim }
        defer { TrackerHistory.foundGit.withLock { $0 = real } }
        await desk.setHooks(.init(beforeCommit: { _, folder in
            guard folder == "1-payments/3-chargebacks" else { return }
            FileManager.default.createFile(atPath: tracker.parentPath + "/.git/index.lock", contents: nil)
        }))
        let change = TrackerChange.importTodo(epics: [TrackerImportEpic(title: "Payments", tasks: [
            TrackerImportTask(title: "Refunds", body: nil), TrackerImportTask(title: "Chargebacks", body: nil)])], tasks: [])
        let refused = await refusal { try await desk.apply(change) }
        guard case .gitFailed = refused else { return XCTFail("expected git failure") }
        XCTAssertEqual(git(["log", "-1", "--format=%s"]).output, "External")
        XCTAssertNotNil(read(committed))
        XCTAssertNotNil(read("1-payments/epic.md"))
        XCTAssertTrue(read(other)?.contains("only in sibling") == true)
    }
}

// Round 13 of the commit race review.
extension TrackerRefusedWritesTests {
    /// A new item written elsewhere while git is asked about it stays:
    /// its bytes are read after git answers, just before it would go.
    func testANewItemWrittenAsGitIsAskedStays() async throws {
        let desk = try await createdDesk()
        let tracker = self.tracker
        let file = "1-one/task.md"
        let real = try XCTUnwrap(TrackerHistory.git())
        let shim = project + "/git-shim"
        let once = project + "/checked"
        let script = """
        #!/bin/sh
        last=
        for arg do last=$arg; done
        if [ "$last" = 'tracker/\(file)' ]; then
          case " $* " in *" ls-tree --name-only HEAD -- "*)
            if [ -e '\(once)' ]; then
              printf '\\nowner wrote this meanwhile\\n' >> '\(tracker)/\(file)' || exit 93
            else
              touch '\(once)'
            fi ;;
          esac
        fi
        exec '\(real)' "$@"
        """
        try script.write(toFile: shim, atomically: false, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shim)
        TrackerHistory.foundGit.withLock { $0 = shim }
        defer { TrackerHistory.foundGit.withLock { $0 = real } }
        await desk.setHooks(.init(beforeCommit: { _, folder in
            guard folder == "1-one" else { return }
            FileManager.default.createFile(atPath: tracker.parentPath + "/.git/index.lock", contents: nil)
        }))
        let refused = await refusal { try await desk.apply(.addTask(epic: nil, title: "One", body: nil, after: nil)) }
        try? fm.removeItem(atPath: tracker.parentPath + "/.git/index.lock")
        guard case .gitFailed = refused else { return XCTFail("expected git failure") }
        XCTAssertTrue(read(file)?.contains("owner wrote this meanwhile") == true)
    }
}

// Round 14 of the commit race review.
extension TrackerRefusedWritesTests {
    /// A writer replacing a refused new item's file just as it is found
    /// the desk's own keeps what it wrote: the desk unlinks the file it
    /// took aside, not the path.
    func testANewItemReplacedAsItGoesStays() async throws {
        let desk = try await createdDesk()
        let tracker = self.tracker
        let file = "1-one/task.md"
        await desk.setHooks(.init(
            beforeCommit: { _, folder in
                guard folder == "1-one" else { return }
                FileManager.default.createFile(atPath: tracker.parentPath + "/.git/index.lock", contents: nil)
            },
            beforeUnlinkingMade: { _, made in
                try? "owner's own\n".write(toFile: tracker + "/" + made, atomically: true, encoding: .utf8)
            }))
        let refused = await refusal { try await desk.apply(.addTask(epic: nil, title: "One", body: nil, after: nil)) }
        try? fm.removeItem(atPath: tracker.parentPath + "/.git/index.lock")
        guard case .gitFailed = refused else { return XCTFail("expected git failure") }
        XCTAssertEqual(read(file), "owner's own\n")
        XCTAssertFalse(fm.fileExists(atPath: tracker + "/" + file + ".saqlume-taken-back"))
    }
}

// Round 15 of the commit race review: taking a refused new item's file
// aside.
extension TrackerRefusedWritesTests {
    fileprivate func refusedOne(_ hooks: TrackerDesk.Hooks, desk: TrackerDesk) async -> TrackerRefusal? {
        let tracker = self.tracker
        var hooks = hooks
        let before = hooks.beforeCommit
        hooks.beforeCommit = { desk, folder in
            before?(desk, folder)
            guard folder == "1-one" else { return }
            FileManager.default.createFile(atPath: tracker.parentPath + "/.git/index.lock", contents: nil)
        }
        await desk.setHooks(hooks)
        let refused = await refusal { try await desk.apply(.addTask(epic: nil, title: "One", body: nil, after: nil)) }
        await desk.setHooks(.init())
        try? fm.removeItem(atPath: tracker.parentPath + "/.git/index.lock")
        return refused
    }

    /// A volume that cannot rename only where nothing is (exFAT) takes the
    /// refused item away all the same: a retry makes it once.
    func testANewItemGoesOnAVolumeWithoutAnExclusiveRename() async throws {
        let desk = try await createdDesk()
        var hooks = TrackerDesk.Hooks()
        hooks.exclusiveRename = { _, _ in
            errno = ENOTSUP
            return -1
        }
        let refused = await refusedOne(hooks, desk: desk)
        guard case .gitFailed = refused else { return XCTFail("expected git failure") }
        XCTAssertFalse(fm.fileExists(atPath: tracker + "/1-one"))
        let retried = try await desk.apply(.addTask(epic: nil, title: "One", body: nil, after: nil))
        XCTAssertEqual(retried.items.filter { $0.title == "One" }.count, 1)
    }

    /// A file that cannot be unlinked aside goes back in place: the item
    /// stays as it was.
    func testANewItemThatCannotBeUnlinkedAsideGoesBack() async throws {
        let desk = try await createdDesk()
        let tracker = self.tracker
        var hooks = TrackerDesk.Hooks()
        hooks.beforeUnlinkingMade = { _, made in
            let aside = tracker + "/" + made + TrackerDesk.takenAsideSuffix
            try? FileManager.default.removeItem(atPath: aside)
            try? FileManager.default.createDirectory(atPath: aside, withIntermediateDirectories: false)
            FileManager.default.createFile(atPath: aside + "/in", contents: Data())
        }
        let refused = await refusedOne(hooks, desk: desk)
        guard case .gitFailed = refused else { return XCTFail("expected git failure") }
        XCTAssertTrue(fm.fileExists(atPath: tracker + "/1-one/task.md"))
        XCTAssertFalse(fm.fileExists(atPath: tracker + "/1-one/task.md" + TrackerDesk.takenAsideSuffix))
    }

    /// Another's bytes go back in place only where nothing is: a file
    /// written there meanwhile stays, and so does what was aside.
    func testAFileTakenAsideGoesBackOverNothing() async throws {
        let desk = try await createdDesk()
        let tracker = self.tracker
        var hooks = TrackerDesk.Hooks()
        hooks.afterTakingAside = { _, made in
            let path = tracker + "/" + made
            try? "first\n".write(toFile: path + TrackerDesk.takenAsideSuffix, atomically: false, encoding: .utf8)
            try? "second\n".write(toFile: path, atomically: true, encoding: .utf8)
        }
        let refused = await refusedOne(hooks, desk: desk)
        guard case .gitFailed = refused else { return XCTFail("expected git failure") }
        XCTAssertEqual(read("1-one/task.md"), "second\n")
        XCTAssertEqual(read("1-one/task.md" + TrackerDesk.takenAsideSuffix), "first\n")
    }

    /// A file already by the aside name is not written over.
    func testAFileByTheAsideNameIsNotWrittenOver() async throws {
        let desk = try await createdDesk()
        let tracker = self.tracker
        var hooks = TrackerDesk.Hooks()
        hooks.beforeCommit = { _, folder in
            guard folder == "1-one" else { return }
            try? "someone's\n".write(
                toFile: tracker + "/1-one/task.md" + TrackerDesk.takenAsideSuffix, atomically: false, encoding: .utf8)
        }
        let refused = await refusedOne(hooks, desk: desk)
        guard case .gitFailed = refused else { return XCTFail("expected git failure") }
        XCTAssertEqual(read("1-one/task.md" + TrackerDesk.takenAsideSuffix), "someone's\n")
        XCTAssertNotNil(read("1-one/task.md"))
    }

    /// A file a stopped helper left aside goes back at the next first
    /// preparation: the item is read, and its bytes are kept.
    func testAFileAStoppedHelperLeftAsideGoesBack() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addTask(epic: nil, title: "One", body: nil, after: nil))
        let original = try XCTUnwrap(read("1-one/task.md"))
        let owned = original + "\nowner's text\n"
        try owned.write(toFile: tracker + "/1-one/task.md", atomically: true, encoding: .utf8)
        XCTAssertEqual(rename(tracker + "/1-one/task.md", tracker + "/1-one/task.md" + TrackerDesk.takenAsideSuffix), 0)

        let index = try await makeDesk().apply(.addTask(epic: nil, title: "Two", body: nil, after: nil))

        XCTAssertEqual(index.items.map(\.number).sorted(), [1, 2])
        XCTAssertEqual(read("1-one/task.md"), owned)
        XCTAssertNil(read("1-one/task.md" + TrackerDesk.takenAsideSuffix))
    }
}

// Round 16 of the commit race review: what a stopped helper left aside, and
// a volume without an exclusive rename.
extension TrackerRefusedWritesTests {
    /// A rename as exFAT does it: a missing source and a taken name are
    /// refused as everywhere, any other exclusive rename is not supported.
    private static let exFATRename: @Sendable (String, String) -> Int32 = { from, to in
        var info = stat()
        if lstat(from, &info) != 0 {
            errno = ENOENT
            return -1
        }
        if lstat(to, &info) == 0 {
            errno = EEXIST
            return -1
        }
        errno = ENOTSUP
        return -1
    }

    private func takeAside(_ relative: String) {
        XCTAssertEqual(rename(place(relative, in: tracker), place(relative, in: tracker) + TrackerDesk.takenAsideSuffix), 0)
    }

    /// The first read after a stopped helper's file went back finds its
    /// item.
    func testAnItemPutBackIsSeenAtOnce() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addTask(epic: nil, title: "One", body: nil, after: nil))
        takeAside("1-one/task.md")

        let reader = makeDesk()
        await reader.ready()
        let read = await reader.index().items.map(\.number)
        XCTAssertEqual(read, [1])
    }

    /// The first change after a stopped helper's file went back finds its
    /// item.
    func testTheFirstChangeFindsAnItemPutBack() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addTask(epic: nil, title: "One", body: nil, after: nil))
        takeAside("1-one/task.md")

        let changed = await refusal { try await makeDesk().apply(.edit(number: 1, title: "Renamed", body: nil)) }
        XCTAssertNil(changed)
    }

    /// A volume that refuses an exclusive rename even where a name is taken
    /// writes over nothing aside: the file there and the item stay.
    func testAnUnsupportedRenameKeepsAFileByTheAsideName() async throws {
        let desk = try await createdDesk()
        let tracker = self.tracker
        var hooks = TrackerDesk.Hooks()
        hooks.exclusiveRename = { _, _ in
            errno = ENOTSUP
            return -1
        }
        hooks.beforeCommit = { _, folder in
            guard folder == "1-one" else { return }
            try? "someone's\n".write(
                toFile: tracker + "/1-one/task.md" + TrackerDesk.takenAsideSuffix, atomically: false, encoding: .utf8)
        }
        let refused = await refusedOne(hooks, desk: desk)
        guard case .gitFailed = refused else { return XCTFail("expected git failure") }
        XCTAssertEqual(read("1-one/task.md" + TrackerDesk.takenAsideSuffix), "someone's\n")
        XCTAssertNotNil(read("1-one/task.md"))
    }

    /// Nor does it put back over a file written in place meanwhile.
    func testAnUnsupportedRenamePutsBackOverNothing() async throws {
        let desk = try await createdDesk()
        let tracker = self.tracker
        var hooks = TrackerDesk.Hooks()
        hooks.exclusiveRename = { _, _ in
            errno = ENOTSUP
            return -1
        }
        hooks.afterTakingAside = { _, made in
            let path = tracker + "/" + made
            try? "first\n".write(toFile: path + TrackerDesk.takenAsideSuffix, atomically: false, encoding: .utf8)
            try? "second\n".write(toFile: path, atomically: true, encoding: .utf8)
        }
        let refused = await refusedOne(hooks, desk: desk)
        guard case .gitFailed = refused else { return XCTFail("expected git failure") }
        XCTAssertEqual(read("1-one/task.md"), "second\n")
        XCTAssertEqual(read("1-one/task.md" + TrackerDesk.takenAsideSuffix), "first\n")
    }

    /// An epic's task left aside goes back too.
    func testAnEpicsTaskLeftAsideGoesBack() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Epic", after: nil))
        _ = try await desk.apply(.addTask(epic: 1, title: "Inner", body: nil, after: nil))
        let file = "1-epic/2-inner/task.md"
        let original = try XCTUnwrap(read(file))
        takeAside(file)

        let index = try await makeDesk().apply(.addTask(epic: nil, title: "Three", body: nil, after: nil))

        XCTAssertEqual(read(file), original)
        XCTAssertTrue(index.items.contains { $0.number == 2 })
    }

    /// Only an item's own file goes back: another's file by the name keeps
    /// it.
    func testAnotherFileByTheAsideNameKeepsIt() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addTask(epic: nil, title: "One", body: nil, after: nil))
        write("1-one/notes.txt" + TrackerDesk.takenAsideSuffix, "mine\n")
        write("workflow.md" + TrackerDesk.takenAsideSuffix, "mine\n")

        _ = try await makeDesk().apply(.addTask(epic: nil, title: "Two", body: nil, after: nil))

        XCTAssertEqual(read("1-one/notes.txt" + TrackerDesk.takenAsideSuffix), "mine\n")
        XCTAssertNil(read("1-one/notes.txt"))
        XCTAssertEqual(read("workflow.md" + TrackerDesk.takenAsideSuffix), "mine\n")
    }

    /// Without an exclusive rename the file is still read aside: a writer
    /// replacing it before the unlink keeps what it wrote.
    func testAWriterOnAVolumeWithoutAnExclusiveRenameKeepsItsFile() async throws {
        let desk = try await createdDesk()
        let tracker = self.tracker
        var hooks = TrackerDesk.Hooks()
        hooks.exclusiveRename = Self.exFATRename
        hooks.beforeUnlinkingMade = { _, made in
            try? "writer's\n".write(toFile: tracker + "/" + made, atomically: true, encoding: .utf8)
        }
        let refused = await refusedOne(hooks, desk: desk)
        guard case .gitFailed = refused else { return XCTFail("expected git failure") }
        XCTAssertEqual(read("1-one/task.md"), "writer's\n")
        XCTAssertNil(read("1-one/task.md" + TrackerDesk.takenAsideSuffix))
    }

    /// Without an exclusive rename a file left aside goes back all the same.
    func testAFileLeftAsideGoesBackWithoutAnExclusiveRename() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addTask(epic: nil, title: "One", body: nil, after: nil))
        let original = try XCTUnwrap(read("1-one/task.md"))
        takeAside("1-one/task.md")

        let fresh = makeDesk()
        var hooks = TrackerDesk.Hooks()
        hooks.exclusiveRename = Self.exFATRename
        await fresh.setHooks(hooks)
        let index = try await fresh.apply(.addTask(epic: nil, title: "Two", body: nil, after: nil))

        XCTAssertEqual(index.items.map(\.number).sorted(), [1, 2])
        XCTAssertEqual(read("1-one/task.md"), original)
        XCTAssertNil(read("1-one/task.md" + TrackerDesk.takenAsideSuffix))
    }
}

// Round 18 of the commit race review: a copy back cut short.
extension TrackerRefusedWritesTests {
    /// A copy back cut short, as by a full disk, leaves nothing in place
    /// and the whole file aside, which goes back once it can.
    func testACopyBackCutShortLeavesTheWholeFileAside() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addTask(epic: nil, title: "One", body: nil, after: nil))
        let original = try XCTUnwrap(read("1-one/task.md"))
        takeAside("1-one/task.md")

        let cut = makeDesk()
        var hooks = TrackerDesk.Hooks()
        hooks.exclusiveRename = Self.exFATRename
        hooks.cutsCopyBackShort = { _ in true }
        await cut.setHooks(hooks)
        await cut.ready()
        XCTAssertNil(read("1-one/task.md"))
        XCTAssertEqual(read("1-one/task.md" + TrackerDesk.takenAsideSuffix), original)
        XCTAssertNil(read("1-one/task.md" + TrackerDesk.puttingBackSuffix))

        let fresh = makeDesk()
        var plain = TrackerDesk.Hooks()
        plain.exclusiveRename = Self.exFATRename
        await fresh.setHooks(plain)
        await fresh.ready()
        let items = await fresh.index().items.map(\.number)
        XCTAssertEqual(items, [1])
        XCTAssertEqual(read("1-one/task.md"), original)
        XCTAssertNil(read("1-one/task.md" + TrackerDesk.takenAsideSuffix))
    }

    /// A copy back a stopped helper cut short is put back whole at the next
    /// first preparation.
    func testACopyBackAStoppedHelperCutShortIsRedone() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addTask(epic: nil, title: "One", body: nil, after: nil))
        let original = try XCTUnwrap(read("1-one/task.md"))
        takeAside("1-one/task.md")
        write("1-one/task.md", String(original.prefix(10)))
        write("1-one/task.md" + TrackerDesk.puttingBackSuffix, "")

        let index = try await makeDesk().apply(.addTask(epic: nil, title: "Two", body: nil, after: nil))

        XCTAssertEqual(index.items.map(\.number).sorted(), [1, 2])
        XCTAssertEqual(read("1-one/task.md"), original)
        XCTAssertNil(read("1-one/task.md" + TrackerDesk.takenAsideSuffix))
        XCTAssertNil(read("1-one/task.md" + TrackerDesk.puttingBackSuffix))
    }
}

// Round 19 of the commit race review: a copy back on exFAT, and the owner's
// edit under its mark.
extension TrackerRefusedWritesTests {
    private func cutDesk(_ cut: @escaping @Sendable (String) -> Bool) async -> TrackerDesk {
        let desk = makeDesk()
        var hooks = TrackerDesk.Hooks()
        hooks.exclusiveRename = Self.exFATRename
        hooks.cutsCopyBackShort = cut
        await desk.setHooks(hooks)
        await desk.ready()
        return desk
    }

    private func itemTakenAside() async throws -> String {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addTask(epic: nil, title: "One", body: nil, after: nil))
        let original = try XCTUnwrap(read("1-one/task.md"))
        takeAside("1-one/task.md")
        return original
    }

    /// A copy cut short goes though the volume numbered it anew as it grew
    /// (exFAT): it is known by its bytes.
    func testACopyCutShortAndNumberedAnewGoes() async throws {
        let original = try await itemTakenAside()
        _ = await cutDesk { path in
            let other = path + ".other"
            FileManager.default.createFile(atPath: other, contents: Data())
            return rename(other, path) == 0
        }
        XCTAssertNil(read("1-one/task.md"))
        XCTAssertEqual(read("1-one/task.md" + TrackerDesk.takenAsideSuffix), original)
    }

    /// A file someone put in place while the copy was cut short is theirs,
    /// and stays.
    func testAFileWrittenOverACopyCutShortStays() async throws {
        let original = try await itemTakenAside()
        _ = await cutDesk { path in
            try? "writer's\n".write(toFile: path, atomically: true, encoding: .utf8)
            return true
        }
        XCTAssertEqual(read("1-one/task.md"), "writer's\n")
        XCTAssertEqual(read("1-one/task.md" + TrackerDesk.takenAsideSuffix), original)
        XCTAssertNil(read("1-one/task.md" + TrackerDesk.puttingBackSuffix))
    }

    /// The mark is there before the copy is made.
    func testACopyBackIsMarkedBeforeItIsMade() async throws {
        _ = try await itemTakenAside()
        let seen = Locked<(marked: Bool, copied: Bool)?>(nil)
        let desk = makeDesk()
        var hooks = TrackerDesk.Hooks()
        hooks.exclusiveRename = Self.exFATRename
        hooks.afterMarkingCopyBack = { path in
            seen.set((
                FileManager.default.fileExists(atPath: path + TrackerDesk.puttingBackSuffix),
                FileManager.default.fileExists(atPath: path)
            ))
        }
        await desk.setHooks(hooks)
        await desk.ready()
        XCTAssertEqual(seen.get()?.marked, true)
        XCTAssertEqual(seen.get()?.copied, false)
        XCTAssertNotNil(read("1-one/task.md"))
    }

    /// A file in place that cannot be read is someone else's: a copy cut
    /// short leaves it.
    func testAnUnreadableFileOverACopyCutShortStays() async throws {
        _ = try await itemTakenAside()
        _ = await cutDesk { path in
            let other = path + ".w"
            try? "writer's\n".write(toFile: other, atomically: false, encoding: .utf8)
            chmod(other, 0)
            return rename(other, path) == 0
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: tracker + "/1-one/task.md"))
        chmod(tracker + "/1-one/task.md", 0o644)
        XCTAssertEqual(read("1-one/task.md"), "writer's\n")
    }

    /// A file that cannot go back is kept in the history, its bytes with
    /// it; the mark of the copy is not.
    func testAFileThatCannotGoBackIsKeptInTheHistory() async throws {
        _ = try await itemTakenAside()
        let desk = await cutDesk { _ in true }

        _ = try await desk.apply(.addTask(epic: nil, title: "Two", body: nil, after: nil))

        let tree = git(["ls-tree", "-r", "--name-only", "HEAD"]).output
        XCTAssertTrue(tree.contains("1-one/task.md" + TrackerDesk.takenAsideSuffix))
        XCTAssertFalse(tree.contains(TrackerDesk.puttingBackSuffix))
    }

    /// A task whose file aside could not go back over the owner's edit is
    /// archived when done, the file aside with it.
    func testAFileAsideThatCannotGoBackLetsTheTaskBeArchived() async throws {
        let original = try await itemTakenAside()
        write("1-one/task.md", original + "\nOwner's edit.\n")
        let desk = makeDesk()
        await desk.ready()

        _ = try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.withoutReleases))
        _ = try await desk.apply(.addTask(epic: nil, title: "Two", body: nil, after: nil))
        await desk.ready()

        let archived = await desk.index().archive?.row(1)
        XCTAssertNotNil(archived)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tracker + "/1-one"))
    }

    private static let withoutReleases: TrackerWorkflowChoice = {
        let text = TrackerWorkflowStandard.copyText(.en)
            .replacingOccurrences(of: "{releases: accumulate}", with: "{releases: none}")
        guard case let .success(parsed) = TrackerWorkflow.parse(text), parsed.releases == .none else {
            fatalError("the workflow without releases does not parse")
        }
        return TrackerWorkflowChoice(workflow: parsed, origin: .project, files: [], standardIsNewer: false)
    }()

    /// The owner's edit made while a helper stopped midway was down stays:
    /// only a beginning of the bytes aside counts as the copy.
    func testTheOwnersEditUnderAMarkStays() async throws {
        let original = try await itemTakenAside()
        let edited = original + "\nOwner's edit made while the helper was down.\n"
        write("1-one/task.md", edited)
        write("1-one/task.md" + TrackerDesk.puttingBackSuffix, "")

        await makeDesk().ready()

        XCTAssertEqual(read("1-one/task.md"), edited)
        XCTAssertEqual(read("1-one/task.md" + TrackerDesk.takenAsideSuffix), original)
        XCTAssertNil(read("1-one/task.md" + TrackerDesk.puttingBackSuffix))
    }

    /// While the helper lives, a file that could not go back goes back at
    /// the next preparation, before it commits: `HEAD` then holds the
    /// item's file, not the one aside.
    func testAFileThatCouldNotGoBackGoesBackWhileTheHelperLives() async throws {
        let original = try await itemTakenAside()
        let desk = await cutDesk { _ in true }
        var hooks = TrackerDesk.Hooks()
        hooks.exclusiveRename = Self.exFATRename
        await desk.setHooks(hooks)

        let index = try await desk.apply(.addTask(epic: nil, title: "Two", body: nil, after: nil))

        XCTAssertEqual(index.items.map(\.number).sorted(), [1, 2])
        XCTAssertEqual(read("1-one/task.md"), original)
        let tree = git(["ls-tree", "-r", "--name-only", "HEAD"]).output
        XCTAssertTrue(tree.contains("1-one/task.md\n"))
        XCTAssertFalse(tree.contains(TrackerDesk.takenAsideSuffix))
    }
}

/// A value a hook sets and a case reads.
private final class Locked<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func get() -> Value { lock.withLock { value } }
    func set(_ new: Value) { lock.withLock { value = new } }
}

// Round 21 of the commit race review: files by the taking back's names.
extension TrackerRefusedWritesTests {
    /// A session's file cannot take a name the taking back uses.
    func testAFileCannotTakeTheTakingBacksNames() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addTask(epic: nil, title: "One", body: nil, after: nil))
        for name in ["task.md.saqlume-putting-back", "epic.md.SAQLUME-TAKEN-BACK", "notes.saqlume-taken-back"] {
            let refused = await refusal {
                try await desk.apply(.putFile(number: 1, by: agent, name: name, source: .text("agent's notes\n")))
            }
            XCTAssertNotNil(refused, name)
            XCTAssertNil(read("1-one/" + name), name)
        }
    }

    /// An item's file aside goes back only into a folder that holds no
    /// item's file: a task stays a task.
    func testAnotherItemsFileAsideDoesNotMakeATaskAnEpic() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addTask(epic: nil, title: "One", body: nil, after: nil))
        write("1-one/epic.md" + TrackerDesk.takenAsideSuffix, "someone's\n")

        let fresh = makeDesk()
        await fresh.ready()

        XCTAssertNil(read("1-one/epic.md"))
        XCTAssertEqual(read("1-one/epic.md" + TrackerDesk.takenAsideSuffix), "someone's\n")
        let tasks = await fresh.index().items.filter { $0.number == 1 }.map(\.title)
        XCTAssertEqual(tasks, ["One"])
    }

    /// A file by the mark's name that is not empty is someone's, and stays.
    func testAFileByTheMarksNameThatIsNotEmptyStays() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addTask(epic: nil, title: "One", body: nil, after: nil))
        write("1-one/task.md" + TrackerDesk.puttingBackSuffix, "someone's\n")

        await makeDesk().ready()

        XCTAssertEqual(read("1-one/task.md" + TrackerDesk.puttingBackSuffix), "someone's\n")
    }
}

// Round 22 of the commit race review: someone's file by the mark's name, a
// release's folder, and two files aside.
extension TrackerRefusedWritesTests {
    /// A copy back does not take someone's file by the mark's name for its
    /// mark: that file stays, and the file aside waits.
    func testACopyBackLeavesSomeonesFileByTheMarksName() async throws {
        let original = try await itemTakenAside()
        write("1-one/task.md" + TrackerDesk.puttingBackSuffix, "someone's\n")

        let fresh = makeDesk()
        var hooks = TrackerDesk.Hooks()
        hooks.exclusiveRename = Self.exFATRename
        await fresh.setHooks(hooks)
        await fresh.ready()

        XCTAssertEqual(read("1-one/task.md" + TrackerDesk.puttingBackSuffix), "someone's\n")
        XCTAssertEqual(read("1-one/task.md" + TrackerDesk.takenAsideSuffix), original)
    }

    /// No item's file aside goes back into a folder of another kind: a task
    /// stays a task, a release a release.
    func testAnItemsFileAsideGoesIntoNoOtherKindsFolder() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addTask(epic: nil, title: "One", body: nil, after: nil))
        write("1-one/release.md" + TrackerDesk.takenAsideSuffix, "someone's\n")
        let release = try await desk.apply(.newRelease(title: "0.6"))
        let folder = try XCTUnwrap(release.items.first { $0.isRelease }?.folder)
        write(folder + "/epic.md" + TrackerDesk.takenAsideSuffix, "someone's\n")

        let fresh = makeDesk()
        await fresh.ready()

        XCTAssertNil(read("1-one/release.md"))
        XCTAssertNil(read(folder + "/epic.md"))
        let items = await fresh.index().items
        XCTAssertEqual(items.first { $0.number == 1 }?.isRelease, false)
        XCTAssertEqual(items.first { $0.folder == folder }?.isEpic, false)
    }

    /// A folder with two items' files aside gets neither back.
    func testTwoItemsFilesAsideStayAside() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Epic", after: nil))
        rename(tracker + "/1-epic/epic.md", tracker + "/1-epic/epic.md" + TrackerDesk.takenAsideSuffix)
        write("1-epic/task.md" + TrackerDesk.takenAsideSuffix, "someone's\n")

        await makeDesk().ready()

        XCTAssertNil(read("1-epic/task.md"))
        XCTAssertNil(read("1-epic/epic.md"))
        XCTAssertEqual(read("1-epic/task.md" + TrackerDesk.takenAsideSuffix), "someone's\n")
    }
}
