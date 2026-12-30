import Foundation
import XCTest

@testable import SaqlumeCore

/// The facts about a project's code the tracker learns itself for a
/// reviewer's brief (task 388), on real repositories in a temporary folder.
final class ProjectGitTests: XCTestCase {
    private var folder = ""

    override func setUpWithError() throws {
        try XCTSkipIf(TrackerHistory.git() == nil, "no git on this machine")
        folder = "\(testTemporaryRoot)/sl-project-git-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        // The path git names: `/tmp` on a Mac is `/private/tmp`, which
        // Foundation's resolving shortens back.
        folder = realpath(folder, nil).map { pointer in
            defer { free(pointer) }
            return String(cString: pointer)
        } ?? folder
    }

    override func tearDown() {
        ProjectGit.seconds = 10
        try? FileManager.default.removeItem(atPath: folder)
    }

    // MARK: Helpers

    @discardableResult
    private func git(_ arguments: [String], in path: String) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: TrackerHistory.git()!)
        process.arguments = ["-c", "user.name=Test", "-c", "user.email=test@localhost"] + arguments
        process.currentDirectoryURL = URL(fileURLWithPath: path)
        process.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try? process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "git \(arguments.joined(separator: " "))")
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func write(_ text: String, _ name: String, in path: String) {
        let file = "\(path)/\(name)"
        try? FileManager.default.createDirectory(
            atPath: URL(fileURLWithPath: file).deletingLastPathComponent().path,
            withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: file, contents: Data(text.utf8))
    }

    /// A project with one commit on `main`.
    private func project() -> String {
        let path = "\(folder)/project"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        git(["init", "-q", "-b", "main"], in: path)
        write("one\n", "a.txt", in: path)
        git(["add", "-A"], in: path)
        git(["commit", "-q", "-m", "first"], in: path)
        return path
    }

    private func commit(_ name: String, in path: String) -> String {
        write("\(name)\n", "\(name).txt", in: path)
        git(["add", "-A"], in: path)
        git(["commit", "-q", "-m", name], in: path)
        return git(["rev-parse", "HEAD"], in: path)
    }

    // MARK: Cases

    func testTheRootOfASubfolderIsTheCopysRoot() {
        let project = project()
        write("x\n", "src/deep/b.txt", in: project)
        XCTAssertEqual(ProjectGit.root(of: "\(project)/src/deep"), project)
    }

    func testAWorktreeIsItsOwnRoot() {
        let project = project()
        let copy = "\(folder)/copy"
        git(["worktree", "add", "-q", "-b", "work", copy], in: project)
        XCTAssertEqual(ProjectGit.root(of: copy), copy)
        XCTAssertEqual(ProjectGit.head(copy), git(["rev-parse", "HEAD"], in: project))
    }

    func testAFolderOutsideGitHasNoRoot() {
        let plain = "\(folder)/plain"
        try? FileManager.default.createDirectory(atPath: plain, withIntermediateDirectories: true)
        XCTAssertNil(ProjectGit.root(of: plain))
        XCTAssertNil(ProjectGit.main(of: plain))
    }

    func testAnUntrackedFileCountsWhateverTheUserHides() throws {
        let project = project()
        git(["config", "status.showUntrackedFiles", "no"], in: project)
        write("new\n", "src/new.txt", in: project)
        let found = try ProjectGit.uncommitted(project)
        XCTAssertEqual(found.paths, ["src/"])
    }

    func testAChangedTrackedFileCounts() throws {
        let project = project()
        write("two\n", "a.txt", in: project)
        XCTAssertEqual(try ProjectGit.uncommitted(project).paths, ["a.txt"])
    }

    func testTheTrackersFolderDoesNotCount() throws {
        let project = project()
        write("task\n", ".saqlume/tracker/1-task/task.md", in: project)
        XCTAssertEqual(try ProjectGit.uncommitted(project).paths, [])
        // Its own repository inside does not count either.
        git(["init", "-q"], in: "\(project)/.saqlume/tracker")
        XCTAssertEqual(try ProjectGit.uncommitted(project).paths, [])
    }

    func testOnlyTwentyPathsAreNamed() throws {
        let project = project()
        for index in 0..<23 { write("\(index)\n", "f\(index).txt", in: project) }
        let found = try ProjectGit.uncommitted(project)
        XCTAssertEqual(found.paths.count, ProjectGit.shownUncommitted)
        XCTAssertEqual(found.more, 3)
    }

    func testTheMainBranchAndItsTip() {
        let project = project()
        let main = ProjectGit.main(of: project)
        XCTAssertEqual(main?.branch, "main")
        XCTAssertEqual(main?.tip, git(["rev-parse", "HEAD"], in: project))
    }

    func testADetachedMainCopyHasNoMainBranch() {
        let project = project()
        git(["checkout", "-q", "--detach"], in: project)
        XCTAssertNil(ProjectGit.main(of: project))
    }

    /// The work began at `start`; the main branch got another task's commit
    /// and this task's show; the copy was rebased onto it. The range from
    /// the base holds both, and both are named as merged.
    func testMergedWorkIsNamedFromTheRange() throws {
        let project = project()
        let start = git(["rev-parse", "HEAD"], in: project)
        let copy = "\(folder)/copy"
        git(["worktree", "add", "-q", "-b", "work", copy], in: project)
        let shown = commit("shown", in: copy)
        let other = commit("other", in: project)
        git(["merge", "-q", "--no-edit", "work"], in: project)
        git(["rebase", "-q", "main"], in: copy)
        let later = commit("later", in: copy)
        let tip = git(["rev-parse", "HEAD"], in: project)

        let base = try XCTUnwrap(ProjectGit.mergeBase(later, start, in: copy))
        XCTAssertEqual(base, start)
        let merged = try ProjectGit.merged(from: base, to: later, mainTip: tip, in: copy)
        // The merge commit is the main branch's tip; the copy's own commit
        // after the rebase is not merged.
        XCTAssertEqual(Set(merged.map(\.commit)), [shown, other, tip])
        XCTAssertFalse(merged.contains { $0.commit == later })
        XCTAssertTrue(merged.contains { $0.commit == other && $0.subject == "other" })
        XCTAssertTrue(ProjectGit.isAncestor(start, of: later, in: copy))
        XCTAssertFalse(ProjectGit.isAncestor(later, of: start, in: copy))
    }

    func testAGitPastItsTimeIsKilled() {
        let project = project()
        ProjectGit.seconds = 0.3
        let began = Date()
        let run = TrackerHistory.runInFolder(
            ["-c", "alias.hang=!sleep 5", "hang"], folder: project, seconds: ProjectGit.seconds)
        XCTAssertLessThan(Date().timeIntervalSince(began), 3)
        XCTAssertEqual(run.status, -1)
        XCTAssertTrue(run.error.contains("outstayed"), run.error)
    }
}
