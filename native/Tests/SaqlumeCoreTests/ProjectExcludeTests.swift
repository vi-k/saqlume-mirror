import Foundation
#if canImport(os)
import os
#endif
import XCTest

@testable import SaqlumeCore

/// `.saqlume` kept out of the project's own git by a line of its
/// `info/exclude` (task 616).
final class ProjectExcludeTests: XCTestCase {
    private var top = ""
    private let fm = FileManager.default
    private let now = ISO8601DateFormatter().date(from: "2026-12-30T10:00:00Z")!

    override func setUpWithError() throws {
        try super.setUpWithError()
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        top = testTemporaryRoot + "/pe-" + String(UUID().uuidString.prefix(8).lowercased())
        try fm.createDirectory(atPath: top, withIntermediateDirectories: true)
    }

    override func tearDown() {
        chmod(top + "/.git/info/exclude", 0o644)
        try? fm.removeItem(atPath: top)
        super.tearDown()
    }

    @discardableResult
    private func git(_ arguments: [String], in folder: String? = nil) -> String {
        let run = TrackerHistory.runInFolder(
            ["-c", "user.name=t", "-c", "user.email=t@localhost"] + arguments, folder: folder ?? top, seconds: 20)
        XCTAssertEqual(run.status, 0, run.error)
        return String(decoding: run.output, as: UTF8.self)
    }

    private func write(_ path: String, _ text: String) throws {
        try fm.createDirectory(atPath: path.parentPath, withIntermediateDirectories: true)
        try text.write(toFile: path, atomically: false, encoding: .utf8)
    }

    private var exclude: String { top + "/.git/info/exclude" }
    private func lines(_ path: String? = nil) -> [String] {
        ((try? String(contentsOfFile: path ?? exclude, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
            .filter { !$0.hasPrefix("#") }
    }

    /// What the project's own git would take of [folder] with `add -A`.
    private func seen(_ folder: String? = nil) -> String {
        git(["status", "--porcelain", "--untracked-files=all"], in: folder)
    }

    private func desk(_ project: String) -> TrackerDesk {
        let now = self.now
        return TrackerDesk(project: project, clock: { now }, zone: TimeZone(identifier: "UTC")!)
    }

    func testAProjectOutsideGitHasNothingToLeaveOut() throws {
        XCTAssertEqual(try ProjectExclude.ensure(top), .notInGit)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: top), [])
    }

    func testTheLineIsWrittenOnce() throws {
        git(["init", "-q"])
        try write(top + "/.saqlume/a", "x")
        XCTAssertNotEqual(seen(), "")
        for _ in 1...2 { XCTAssertEqual(try ProjectExclude.ensure(top), .excluded) }
        XCTAssertEqual(lines(), ["/.saqlume/"])
        XCTAssertEqual(seen(), "")
        XCTAssertFalse(fm.fileExists(atPath: top + "/.gitignore"))
    }

    /// The owner's lines stay, one with no line break at its end too; a line
    /// that only looks like it does not count.
    func testTheOwnersLinesStay() throws {
        git(["init", "-q"])
        try write(exclude, "/.saqlume/tracker\nmine.txt")
        try ProjectExclude.ensure(top)
        XCTAssertEqual(try String(contentsOfFile: exclude, encoding: .utf8), "/.saqlume/tracker\nmine.txt\n/.saqlume/\n")
        try write(exclude, "/.saqlume/\r\nmine.txt\r\n")
        try ProjectExclude.ensure(top)
        XCTAssertEqual(try String(contentsOfFile: exclude, encoding: .utf8), "/.saqlume/\r\nmine.txt\r\n")
    }

    func testTheFileAndItsFolderAreMade() throws {
        git(["init", "-q"])
        try fm.removeItem(atPath: exclude.parentPath)
        try ProjectExclude.ensure(top)
        XCTAssertEqual(lines(), ["/.saqlume/"])
    }

    /// A project inside a repository, its folder's name full of what a line
    /// reads as a pattern, in Cyrillic too.
    func testANestedProjectIsNamedByItsPath() throws {
        git(["init", "-q"])
        for name in ["apps/[a] b*?", "проекты/ёж", "back\\slash"] {
            let project = top + "/" + name
            try write(project + "/.saqlume/a", "x")
            XCTAssertNotEqual(seen(project), "", name)
            XCTAssertEqual(try ProjectExclude.ensure(project), .excluded)
            XCTAssertEqual(seen(project), "", name)
        }
        // A neighbour the pattern would match unescaped is not left out.
        try write(top + "/apps/a bcd/.saqlume/a", "x")
        XCTAssertNotEqual(seen(), "")
        XCTAssertEqual(lines().first, "/apps/\\[a] b\\*\\?/.saqlume/")
    }

    func testANameWithALineBreakIsRefused() throws {
        git(["init", "-q"])
        let project = top + "/a\nb"
        try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
        XCTAssertThrowsError(try ProjectExclude.ensure(project))
        XCTAssertEqual(lines(), [])
    }

    func testAWorktreeReadsTheOneList() throws {
        git(["init", "-q"])
        git(["commit", "-q", "--allow-empty", "-m", "one"])
        let copy = top + "/copy"
        git(["worktree", "add", "-q", copy])
        XCTAssertEqual(try ProjectExclude.ensure(copy), .excluded)
        XCTAssertEqual(lines(), ["/.saqlume/"])
        for folder in [top, copy] { try write(folder + "/.saqlume/a", "x") }
        XCTAssertEqual(seen(copy), "")
        XCTAssertFalse(seen().contains(".saqlume"))
    }

    /// A `.gitignore` of one branch says it already; the line is written all
    /// the same, for another branch has it not.
    func testAGitignoreOfOneBranchIsNotEnough() throws {
        git(["init", "-q"])
        git(["commit", "-q", "--allow-empty", "-m", "one"])
        git(["checkout", "-q", "-b", "with"])
        try write(top + "/.gitignore", ".saqlume/\n")
        git(["add", ".gitignore"])
        git(["commit", "-q", "-m", "ignore"])
        try ProjectExclude.ensure(top)
        XCTAssertEqual(lines(), ["/.saqlume/"])
        git(["checkout", "-q", "-"])
        try write(top + "/.saqlume/a", "x")
        XCTAssertEqual(seen(), "")
    }

    /// A `.gitignore` goes before `info/exclude`, and one that lets every
    /// folder in takes `.saqlume` back: that is told, till it is mended. So
    /// is one the index holds.
    func testAFolderGitSeesAllTheSameIsTold() async throws {
        git(["init", "-q"])
        try write(top + "/.gitignore", "*\n!*/\n")
        let desk = desk(top)
        _ = try await desk.apply(.create)
        XCTAssertEqual(lines(), ["/.saqlume/"])
        XCTAssertNotEqual(seen(), "", "git sees it")
        var index = await desk.listing().index
        XCTAssertTrue(index.isSeenByGit)
        XCTAssertEqual(index.git, .ok, "the tracker works on")

        let (_, before) = await desk.listing()
        try write(top + "/.gitignore", "*\n!*/\n/.saqlume/\n")
        await desk.projectGitChanged()
        let after = await desk.listing()
        XCTAssertGreaterThan(after.revision, before, "the window reads it anew")
        index = after.index
        XCTAssertFalse(index.isSeenByGit)
        XCTAssertEqual(seen(), "")

        git(["add", "-f", ".saqlume"])
        let next = await self.desk(top).listing().index
        XCTAssertTrue(next.isSeenByGit)
        XCTAssertEqual(next.git, .ok)
    }

    // MARK: The desk

    func testATrackerIsNeverSeenByTheProjectsGit() async throws {
        git(["init", "-q"])
        _ = try await desk(top).apply(.create)
        XCTAssertEqual(lines(), ["/.saqlume/"])
        XCTAssertEqual(seen(), "")
        git(["add", "-A"])
        XCTAssertEqual(git(["ls-files"]), "")
    }

    /// Git begun in the project later: the line comes with the `.git` heard,
    /// or with the next commit when nobody heard it.
    func testGitBegunLaterIsToldToo() async throws {
        for heard in [true, false] {
            let project = top + "/later-\(heard)"
            try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
            let desk = desk(project)
            _ = try await desk.apply(.create)
            git(["init", "-q"], in: project)
            XCTAssertNotEqual(seen(project), "")
            if heard {
                await desk.projectGitChanged()
            } else {
                _ = try await desk.apply(.addTask(epic: nil, title: "One", body: nil, after: nil))
            }
            XCTAssertEqual(seen(project), "", "heard \(heard)")
        }
    }

    /// A tracker there before the line: the first look of a helper adds it.
    func testAnOldTrackerGetsTheLineAtTheFirstLook() async throws {
        git(["init", "-q"])
        _ = try await desk(top).apply(.create)
        try write(exclude, "")
        _ = await desk(top).listing()
        XCTAssertEqual(lines(), ["/.saqlume/"])
    }

    /// The line cannot be written: nothing is made for the first time, and a
    /// tracker already there works on.
    func testALineThatCannotBeWrittenStopsOnlyTheFirstWriting() async throws {
        git(["init", "-q"])
        XCTAssertEqual(chmod(exclude, 0o444), 0)
        do {
            _ = try await desk(top).apply(.create)
            XCTFail("made")
        } catch {
            guard case .writeFailed = error as? TrackerRefusal else { return XCTFail("\(error)") }
        }
        XCTAssertFalse(fm.fileExists(atPath: top + "/.saqlume"))

        XCTAssertEqual(chmod(exclude, 0o644), 0)
        _ = try await desk(top).apply(.create)
        try write(exclude, "")
        XCTAssertEqual(chmod(exclude, 0o444), 0)
        let index = try await desk(top).apply(.addTask(epic: nil, title: "One", body: nil, after: nil))
        XCTAssertEqual(index.items.map(\.number), [1])
        XCTAssertEqual(lines(), [])
    }

    func testTheWatchTellsTheProjectsGit() throws {
        let calls = OSAllocatedUnfairLock(initialState: [String]())
        let watch = TrackerWatch(
            folder: top, events: false, every: 60, onGit: { calls.withLock { $0.append("git") } }
        ) { calls.withLock { $0.append("change") } }
        watch.start()
        defer { watch.stop() }
        watch.waitUntilStarted()
        calls.withLock { $0 = [] }
        watch.hear([watch.realRoot + "/.git/index.lock"])
        XCTAssertEqual(calls.withLock { $0 }, [])
        watch.hear([watch.realRoot + "/.git"])
        XCTAssertEqual(calls.withLock { $0 }, ["git"])
        watch.hear([watch.realRoot + "/.gitignore"])
        XCTAssertEqual(calls.withLock { $0 }, ["git", "git"])
    }

    /// Linux hears no events, and macOS loses some: the backstop sees the
    /// project's `.git` and `.gitignore` as well, each change once.
    func testTheBackstopTellsTheProjectsGit() throws {
        let calls = OSAllocatedUnfairLock(initialState: [String]())
        let watch = TrackerWatch(
            folder: top, events: false, every: 0.02, onGit: { calls.withLock { $0.append("git") } }
        ) {}
        watch.start()
        defer { watch.stop() }
        watch.waitUntilStarted()
        func told(_ count: Int, _ step: String) {
            let end = Date(timeIntervalSinceNow: 10)
            while calls.withLock({ $0.count }) < count, Date() < end { usleep(5_000) }
            usleep(100_000)
            XCTAssertEqual(calls.withLock { $0.count }, count, step)
        }
        told(0, "nothing changed")
        try write(top + "/.gitignore", "*\n!*/\n")
        told(1, ".gitignore made")
        try fm.removeItem(atPath: top + "/.gitignore")
        told(2, ".gitignore gone")
        git(["init", "-q"])
        told(3, ".git made")
    }
}
