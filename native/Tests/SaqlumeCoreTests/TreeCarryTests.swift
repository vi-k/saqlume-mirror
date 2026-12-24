import Foundation
import XCTest

@testable import SaqlumeCore

/// What others changed laid over the task's work, and the store its objects
/// go to (task 452).
final class TreeCarryTests: XCTestCase {
    private var repo: ChangeRepo!

    override func setUpWithError() throws {
        try XCTSkipIf(TrackerHistory.git() == nil, "no git on this machine")
        repo = try ChangeRepo()
    }

    override func tearDown() { repo?.remove() }

    /// The tree of [files] and nothing else.
    private func tree(_ files: [String: String]) -> String {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: repo.project)) ?? [] where name != ".git" {
            repo.delete(name)
        }
        for (name, text) in files { repo.write(text, name) }
        return repo.commit("a state")
    }

    private func carry(
        _ base: [String: String], theirs: [String: String], ours: [String: String], followsRenames: Bool = false
    ) throws -> (files: [String: String], mixed: [String]) {
        let (b, t, o) = (tree(base), tree(theirs), tree(ours))
        let before = try repo.gitFolder()
        let git = try repo.changes()
        let result = try TreeCarry(git: git, followsRenames: followsRenames).carry(from: b, to: t, onto: o)
        XCTAssertEqual(try repo.gitFolder(), before, "the project's repository was written to")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: repo.store + "/scratch"), [])
        var files: [String: String] = [:]
        for name in try git.output(["ls-tree", "-r", "-z", "--name-only", result.tree]).split(separator: 0) {
            let path = String(decoding: name, as: UTF8.self)
            files[path] = String(decoding: try git.output(["cat-file", "blob", "\(result.tree):\(path)"]), as: UTF8.self)
        }
        return (files, result.mixed.map(\.text).sorted())
    }

    func testFilesOneSideChangedAreTakenWhole() throws {
        let made = try carry(
            ["a": "1\n", "b": "2\n", "gone": "3\n"],
            theirs: ["a": "their\n", "b": "2\n", "new file ж": "4\n"],
            ours: ["a": "1\n", "b": "mine\n", "gone": "3\n", "own": "5\n"])
        XCTAssertEqual(made.files, ["a": "their\n", "b": "mine\n", "new file ж": "4\n", "own": "5\n"])
        XCTAssertEqual(made.mixed, [])
    }

    func testBothChangesOfOneFileMeetApart() throws {
        let made = try carry(
            ["a": ChangeRepo.lines()], theirs: ["a": ChangeRepo.lines(30, [3: "their"])],
            ours: ["a": ChangeRepo.lines(30, [25: "mine"])])
        XCTAssertEqual(made.files, ["a": ChangeRepo.lines(30, [3: "their", 25: "mine"])])
        XCTAssertEqual(made.mixed, [])
    }

    /// A file they renamed takes our lines with it, when asked to: a session's
    /// steps are laid so, a task's are not.
    func testAFileTheyRenamed() throws {
        let base = ["a": ChangeRepo.lines(), "b": "2\n"]
        let theirs = ["dir/c": ChangeRepo.lines(30, [3: "their"]), "b": "2\n"]
        let ours = ["a": ChangeRepo.lines(30, [25: "mine"]), "b": "2\n"]
        let followed = try carry(base, theirs: theirs, ours: ours, followsRenames: true)
        XCTAssertEqual(followed.files, ["dir/c": ChangeRepo.lines(30, [3: "their", 25: "mine"]), "b": "2\n"])
        XCTAssertEqual(followed.mixed, [])
        let plain = try carry(base, theirs: theirs, ours: ours)
        XCTAssertEqual(plain.files, ours.merging(["dir/c": theirs["dir/c"]!]) { $1 })
        XCTAssertEqual(plain.mixed, ["a"])
    }

    /// The task's lines stay and the path is told: too much of others may be
    /// seen there, never less of the task.
    func testTheSameLinesKeepTheTasksSide() throws {
        let made = try carry(
            ["a": ChangeRepo.lines()], theirs: ["a": ChangeRepo.lines(30, [3: "their", 12: "their"])],
            ours: ["a": ChangeRepo.lines(30, [12: "mine"])])
        XCTAssertEqual(made.files, ["a": ChangeRepo.lines(30, [3: "their", 12: "mine"])])
        XCTAssertEqual(made.mixed, ["a"])
    }

    func testAFileGoneOnOneSideAndChangedOnTheOther() throws {
        let made = try carry(
            ["a": "1\n", "b": "2\n"], theirs: ["a": "their\n"], ours: ["b": "mine\n"])
        XCTAssertEqual(made.files, ["b": "mine\n"])
        XCTAssertEqual(made.mixed, ["a", "b"])
    }

    func testTheSameChangeOnBothSidesIsNoDispute() throws {
        let made = try carry(
            ["a": "1\n", "b": "2\n"], theirs: ["a": "one\n", "n": "new\n"], ours: ["a": "one\n", "n": "new\n"])
        XCTAssertEqual(made.files, ["a": "one\n", "n": "new\n"])
        XCTAssertEqual(made.mixed, [])
    }

    func testAFileInPlaceOfTheTasksFolderGoesNowhere() throws {
        let made = try carry(["x": "1\n"], theirs: ["x": "1\n", "a": "their\n"], ours: ["x": "1\n", "a/b": "mine\n"])
        XCTAssertEqual(made.files, ["x": "1\n", "a/b": "mine\n"])
        XCTAssertEqual(made.mixed, ["a"])
    }

    func testAFileInPlaceOfAFolderTheyEmptied() throws {
        let made = try carry(["a/b": "1\n", "x": "1\n"], theirs: ["a": "their\n", "x": "1\n"], ours: ["a/b": "1\n", "x": "2\n"])
        XCTAssertEqual(made.files, ["a": "their\n", "x": "2\n"])
        XCTAssertEqual(made.mixed, [])
    }

    func testAFileThatIsNoTextStaysTheTasks() throws {
        let made = try carry(["a": "1\u{0}\n"], theirs: ["a": "2\u{0}\n"], ours: ["a": "3\u{0}\n"])
        XCTAssertEqual(made.files, ["a": "3\u{0}\n"])
        XCTAssertEqual(made.mixed, ["a"])
    }

    /// What a mode says and what the lines say come from different sides.
    func testAModeAndTheLinesComeTogether() throws {
        let base = tree(["a": "1\n"])
        let theirs = tree(["a": "2\n"])
        repo.git(["checkout", "-q", "--detach", base])
        chmod(repo.project + "/a", 0o755)
        let ours = repo.commit("runs")
        let git = try repo.changes()
        let made = try TreeCarry(git: git).carry(from: base, to: theirs, onto: ours)
        let listed = try git.line(["ls-tree", made.tree])
        XCTAssertTrue(listed.hasPrefix("100755 blob " + repo.git(["rev-parse", theirs + ":a"])), listed)
        XCTAssertEqual(made.mixed, [])
    }

    /// With none of the task's work the others' state comes out whole, and
    /// without a dispute the tree is the one `git merge-tree` makes.
    func testAgreesWithMergeTreeOnRandomStates() throws {
        var random = SystemRandomNumberGenerator()
        func state(from files: [String: String]) -> [String: String] {
            var out = files
            for name in ["a", "b", "c/d", "e f"] {
                switch Int.random(in: 0..<5, using: &random) {
                case 0: out[name] = nil
                case 1: out[name] = "\(UInt32.random(in: 0...UInt32.max, using: &random))\n"
                case 2, 3:
                    guard var lines = out[name]?.scalarComponents(separatedBy: "\n"), lines.count > 1 else { continue }
                    lines[Int.random(in: 0..<(lines.count - 1), using: &random)] = "changed \(Int.random(in: 0..<9, using: &random))"
                    out[name] = lines.joined(separator: "\n")
                default: break
                }
            }
            return out
        }
        let has = repo.git(["merge-tree", "-h"], fails: true).contains("--merge-base")
        for _ in 0..<12 {
            let start = ["a": ChangeRepo.lines(), "b": ChangeRepo.lines(9), "c/d": ChangeRepo.lines(20), "keep": "1\n"]
            let (theirs, ours) = (state(from: start), state(from: start))
            let (b, t, o) = (tree(start), tree(theirs), tree(ours))
            let git = try repo.changes()
            let carry = TreeCarry(git: git)
            XCTAssertEqual(try carry.carry(from: b, to: t, onto: b).tree, try git.tree(t))
            let made = try carry.carry(from: b, to: t, onto: o)
            guard has, made.mixed.isEmpty else { continue }
            let expected = try git.lines(["merge-tree", "--write-tree", "--merge-base=" + b, o, t])
            XCTAssertEqual(made.tree, expected.first, "\(start)\n\(theirs)\n\(ours)")
        }
    }

    func testAStoreWhosePathHasAColon() throws {
        let odd = repo.folder + "/odd: \"name\""
        repo.git(["init", "-q", "-b", "main", odd])
        repo.git(["config", "user.name", "Test"], in: odd)
        repo.git(["config", "user.email", "test@localhost"], in: odd)
        repo.write("1\n", "a", in: odd)
        let commit = repo.commit("one", in: odd)
        XCTAssertEqual(try repo.changes(in: odd).line(["cat-file", "-t", commit]), "commit")
    }
}
