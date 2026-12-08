import Foundation
import XCTest
@testable import SaqlumeCore

/// The checkout a folder's work belongs to, read off the files git leaves the
/// way `git worktree add` lays them out: the worktree's `.git` names its own
/// `.git/worktrees/<name>`, and that one's `commondir` names the shared `.git`.
final class GitProjectTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("git-project-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// `tez-taxi-monorepo` on the owner's machine 2026-10-21: TT-2740 works in
    /// `.claude/worktrees/TT-2740-paid-waiting` under the checkout.
    private func checkoutWithAWorktree(relative: Bool = false) throws -> (main: String, worktree: String) {
        let main = root.appendingPathComponent("monorepo").path
        let worktree = main + "/.claude/worktrees/TT-2740"
        let own = main + "/.git/worktrees/TT-2740"
        try FileManager.default.createDirectory(atPath: own, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: worktree + "/lib", withIntermediateDirectories: true)
        try "../..\n".write(toFile: own + "/commondir", atomically: true, encoding: .utf8)
        let gitdir = relative ? "../../../.git/worktrees/TT-2740" : own
        try "gitdir: \(gitdir)\n".write(toFile: worktree + "/.git", atomically: true, encoding: .utf8)
        return (main, worktree)
    }

    func testAWorktreeBelongsToItsMainCheckout() throws {
        let (main, worktree) = try checkoutWithAWorktree()
        XCTAssertEqual(GitProject.of(worktree), main)
        XCTAssertEqual(GitProject.of(worktree + "/lib"), main)
    }

    func testARelativeGitdirIsReadFromTheWorktree() throws {
        let (main, worktree) = try checkoutWithAWorktree(relative: true)
        XCTAssertEqual(GitProject.of(worktree), main)
    }

    func testTheCheckoutAndAFolderOutsideGitAreTheirOwn() throws {
        let (main, _) = try checkoutWithAWorktree()
        XCTAssertEqual(GitProject.of(main), main)
        XCTAssertEqual(GitProject.of(main + "/.claude"), main)
        let elsewhere = root.appendingPathComponent("elsewhere").path
        try FileManager.default.createDirectory(atPath: elsewhere, withIntermediateDirectories: true)
        XCTAssertEqual(GitProject.of(elsewhere), elsewhere)
    }

    /// A submodule's `.git` names its own repository under the parent's, which
    /// has no `commondir`: the submodule is a project of its own.
    func testASubmoduleIsItsOwnProject() throws {
        let module = root.appendingPathComponent("parent/module").path
        let own = root.appendingPathComponent("parent/.git/modules/module").path
        try FileManager.default.createDirectory(atPath: module, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: own, withIntermediateDirectories: true)
        try "gitdir: ../.git/modules/module\n".write(
            toFile: module + "/.git", atomically: true, encoding: .utf8
        )
        XCTAssertEqual(GitProject.of(module), module)
    }

    /// Read once a folder: a cycle asks for every row, and a worktree does not
    /// move under a process working in it.
    func testTheAnswerIsKeptForTheFolder() throws {
        let (main, worktree) = try checkoutWithAWorktree()
        var projects = GitProjects()
        XCTAssertEqual(projects.project(of: worktree), main)
        try FileManager.default.removeItem(atPath: worktree + "/.git")
        XCTAssertEqual(projects.project(of: worktree), main)
    }
}
