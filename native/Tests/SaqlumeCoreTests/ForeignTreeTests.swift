import Foundation
import XCTest

@testable import SaqlumeCore

/// Whose the changes of a working copy are (task 452): the task's parted
/// from what others brought, on real repositories.
final class ForeignTreeTests: XCTestCase {
    private var repo: ChangeRepo!

    override func setUpWithError() throws {
        try XCTSkipIf(TrackerHistory.git() == nil, "no git on this machine")
        repo = try ChangeRepo()
        repo.write(ChangeRepo.lines(), "a")
        repo.write("others\n", "o")
        repo.commit("the first")
    }

    override func tearDown() { repo?.remove() }

    /// A task's work: its copy and the times it was held.
    private struct Work {
        let copy: String
        var spans: [WorkSpan]
        var known: [String] = []
    }

    private func begin(_ copy: String) throws -> Work {
        repo.now += 60
        defer { repo.now += 60 }
        return Work(copy: copy, spans: [WorkSpan(head: repo.head(in: copy), tree: try snapshot(copy), start: repo.now)])
    }

    private func stop(_ work: inout Work) throws {
        repo.now += 60
        work.spans[work.spans.count - 1].end = repo.now
        work.spans[work.spans.count - 1].endTree = try snapshot(work.copy)
        repo.now += 60
    }

    private func goOn(_ work: inout Work) throws { work.spans += try begin(work.copy).spans }

    /// The copy as it is, with what is not committed.
    private func snapshot(_ copy: String) throws -> String {
        let git = try repo.changes(in: copy)
        return try git.withIndex { index in
            try git.output(["read-tree", "HEAD"], index: index)
            try git.output(["add", "-A"], index: index)
            return try git.line(["write-tree"], index: index)
        }
    }

    private struct Seen: Equatable {
        var files: [String]
        var mixed: [String] = []
        var isDoubtful = false
    }

    private func read(_ work: Work, claimed: Set<String> = []) throws -> (TaskOwnership, Trunks, ChangeGit) {
        let git = try repo.changes(in: work.copy)
        let trunks = try Trunks.read(git: git, mainCopyBranch: work.copy == repo.project ? nil : "refs/heads/main")
        let ownership = try TaskOwnership.read(
            journal: try RefJournal.read("HEAD", git: git), spans: work.spans, trunks: trunks, known: work.known,
            claimed: claimed, git: git)
        return (ownership, trunks, git)
    }

    /// What the tab shows of the whole task: the files, each with the lines
    /// the work added and took away.
    private func seen(
        _ work: Work, claimed: Set<String> = [], left: (head: String, tree: String)? = nil
    ) throws -> Seen {
        let (ownership, trunks, git) = try read(work, claimed: claimed)
        let world = try ForeignTree(git: git, ownership: ownership, trunks: trunks)
            .build(head: repo.head(in: work.copy), spans: work.spans, left: left)
        let now = try snapshot(work.copy)
        let files = try git.lines(["diff-tree", "-r", "--numstat", "--no-renames", world.tree, now]).map { line in
            let parts = line.split(separator: "\t").map(String.init)
            return "\(parts[2]) +\(parts[0]) −\(parts[1])"
        }
        return Seen(files: files, mixed: world.mixed.map(\.text).sorted(), isDoubtful: ownership.isDoubtful)
    }

    /// Others' commit on the main branch.
    private func others(_ text: String = "others \(UUID().uuidString)\n", _ name: String = "o") {
        repo.write(text, name)
        repo.commit("others: \(name)")
    }

    func testARebaseBringsNothingOfOthers() throws {
        let work = try begin(repo.worktree("t"))
        repo.write("mine\n", "m", in: work.copy)
        repo.write(ChangeRepo.lines(30, [20: "mine"]), "a", in: work.copy)
        repo.commit("one", in: work.copy)
        others()
        others(ChangeRepo.lines(30, [2: "others"]), "a")
        repo.git(["rebase", "-q", "main"], in: work.copy)
        repo.write("not committed\n", "u", in: work.copy)
        XCTAssertEqual(try seen(work), Seen(files: ["a +1 −1", "m +1 −0", "u +1 −0"]))
    }

    /// Shown and merged, the work stays the task's, and others' work after
    /// it does not become so.
    func testWorkMergedIntoTheMainBranchStays() throws {
        let work = try begin(repo.worktree("t"))
        repo.write("mine\n", "m", in: work.copy)
        repo.commit("one", in: work.copy)
        repo.git(["merge", "-q", "--ff-only", "t"])
        others()
        repo.git(["rebase", "-q", "main"], in: work.copy)
        repo.write("mine again\n", "n", in: work.copy)
        repo.commit("two", in: work.copy)
        XCTAssertEqual(try seen(work), Seen(files: ["m +1 −0", "n +1 −0"]))
    }

    /// The finding 1 of the code's review: git told to keep no journal.
    func testWithoutAJournalTheBranchIsTheTasks() throws {
        repo.git(["config", "core.logAllRefUpdates", "false"])
        let copy = repo.worktree("t")
        repo.write("before\n", "b", in: copy)
        repo.commit("the task before", in: copy)
        var work = try begin(copy)
        repo.write("mine\n", "m", in: copy)
        repo.commit("one", in: copy)
        others()
        repo.git(["rebase", "-q", "main"], in: copy)
        XCTAssertEqual(try seen(work), Seen(files: ["m +1 −0"]))
        try stop(&work)
        repo.write("another's\n", "x", in: copy)
        repo.commit("the task after", in: copy)
        XCTAssertEqual(try seen(work), Seen(files: ["m +1 −0"]))
    }

    /// On the main branch itself nothing but the author and the time tells,
    /// and it is said so.
    func testWithoutAJournalOnTheMainBranch() throws {
        repo.git(["config", "core.logAllRefUpdates", "false"])
        try FileManager.default.removeItem(atPath: repo.project + "/.git/logs")
        let work = try begin(repo.project)
        repo.write("mine\n", "m")
        repo.commit("one")
        repo.write("theirs\n", "t")
        repo.commit("pulled", author: "other")
        XCTAssertEqual(try seen(work), Seen(files: ["m +1 −0"], isDoubtful: true))
    }

    /// The finding 6 of the design's review: the last boundary was before
    /// what the squash has.
    func testASquashIsTheTasksWork() throws {
        let work = try begin(repo.worktree("t"))
        repo.write("one\ntwo\n", "m", in: work.copy)
        repo.commit("one", in: work.copy)
        repo.write("three\nfour\n", "n", in: work.copy)
        repo.write(ChangeRepo.lines(30, [20: "mine"]), "a", in: work.copy)
        repo.commit("two", in: work.copy)
        others(ChangeRepo.lines(30, [2: "others"]), "a")
        repo.git(["merge", "-q", "--squash", "t"])
        repo.commit("the request (#1)")
        repo.git(["reset", "-q", "--hard", "main"], in: work.copy)
        XCTAssertEqual(try seen(work), Seen(files: ["a +1 −1", "m +2 −0", "n +2 −0"]))
    }

    /// The finding 2 of the code's second review: a picture has no lines.
    func testASquashOfPicturesAlone() throws {
        repo.write("old\u{0}", "changed.png")
        repo.write("gone\u{0}", "gone.png")
        repo.commit("pictures")
        let work = try begin(repo.worktree("t"))
        repo.write("new\u{0}", "new.png", in: work.copy)
        repo.write("draft\u{0}", "changed.png", in: work.copy)
        repo.commit("one", in: work.copy)
        repo.write("done\u{0}", "changed.png", in: work.copy)
        repo.delete("gone.png", in: work.copy)
        repo.commit("two", in: work.copy)
        repo.write("others' own\u{0}", "others.png")
        repo.commit("others")
        repo.git(["merge", "-q", "--squash", "t"])
        repo.commit("the request (#1)")
        repo.git(["reset", "-q", "--hard", "main"], in: work.copy)
        XCTAssertEqual(try seen(work), Seen(files: ["changed.png +- −-", "gone.png +- −-", "new.png +- −-"]))
    }

    func testASquashChangedOnItsPageIsMixedThere() throws {
        let work = try begin(repo.worktree("t"))
        repo.write("one\ntwo\nthree\n", "m", in: work.copy)
        repo.write("same\n", "n", in: work.copy)
        repo.commit("one", in: work.copy)
        repo.git(["merge", "-q", "--squash", "t"])
        repo.write("one\ntwo\nanother\n", "m")
        repo.commit("the request (#1)")
        repo.git(["reset", "-q", "--hard", "main"], in: work.copy)
        XCTAssertEqual(try seen(work), Seen(files: ["m +3 −0", "n +1 −0"], mixed: ["m"]))
    }

    func testASquashOfWhatWasNeverCommittedInTheCopy() throws {
        let work = try begin(repo.worktree("t"))
        repo.write("one\ntwo\n", "m", in: work.copy)
        let left = (head: repo.head(in: work.copy), tree: try snapshot(work.copy))
        repo.write("one\ntwo\n", "m")
        repo.commit("copied over")
        repo.delete("m", in: work.copy)
        repo.git(["reset", "-q", "--hard", "main"], in: work.copy)
        XCTAssertEqual(try seen(work, left: left), Seen(files: ["m +2 −0"]))
    }

    /// Others' change of a file the task changed too is no squash.
    func testOthersChangeOfTheSameFileIsTheirs() throws {
        let work = try begin(repo.worktree("t"))
        repo.write(ChangeRepo.lines(30, [20: "mine"]), "a", in: work.copy)
        repo.commit("one", in: work.copy)
        others(ChangeRepo.lines(30, [2: "others"]), "a")
        repo.git(["rebase", "-q", "main"], in: work.copy)
        XCTAssertEqual(try seen(work), Seen(files: ["a +1 −1"]))
    }

    /// Seen on task 452 itself: seven lines of others, most of them
    /// `children: [` and the like, were taken for a squash of the work.
    func testOthersSmallCommitOfLinesTheWorkHasTooIsTheirs() throws {
        let common = "Row(\nchildren: [\nText(\n],\n"
        let earlier = try begin(repo.worktree("t"))
        others(ChangeRepo.lines() + common + "others\n", "a")
        repo.git(["rebase", "-q", "main"], in: earlier.copy)
        repo.write(common + "mine\n" + ChangeRepo.lines() + common + "others\n", "a", in: earlier.copy)
        repo.commit("one", in: earlier.copy)
        XCTAssertEqual(try seen(earlier), Seen(files: ["a +5 −0"]), "theirs is older than the work")

        let later = try begin(repo.worktree("l"))
        let mine = (1...12).map { "mine \($0)\n" }.joined()
        repo.write(common + mine, "b", in: later.copy)
        repo.commit("one", in: later.copy)
        repo.write("first\n", "c", in: later.copy)
        repo.commit("two", in: later.copy)
        others(common + "others\n", "b")
        repo.git(["reset", "-q", "--hard", "main"], in: later.copy)
        XCTAssertEqual(try seen(later), Seen(files: []), "theirs has none of the work's commits in it")
    }

    func testARequestMergedWithACommitOfItsOwn() throws {
        let work = try begin(repo.worktree("t"))
        repo.write("mine\n", "m", in: work.copy)
        repo.commit("one", in: work.copy)
        others()
        repo.git(["merge", "-q", "--no-ff", "-m", "Merge t", "t"])
        repo.git(["reset", "-q", "--hard", "main"], in: work.copy)
        XCTAssertEqual(try seen(work), Seen(files: ["m +1 −0"]))
    }

    func testOthersRequestMergedWithACommit() throws {
        let work = try begin(repo.worktree("t"))
        repo.write("mine\n", "m", in: work.copy)
        repo.commit("one", in: work.copy)
        let other = repo.worktree("other")
        repo.write("theirs\n", "x", in: other)
        repo.commit("theirs", in: other)
        repo.git(["merge", "-q", "--no-ff", "-m", "Merge other", "other"])
        repo.git(["rebase", "-q", "main"], in: work.copy)
        XCTAssertEqual(try seen(work), Seen(files: ["m +1 −0"]))
    }

    /// The commits rewritten by the server keep the author and the time.
    func testARequestRebasedElsewhere() throws {
        let work = try begin(repo.worktree("t"))
        repo.write("mine\n", "m", in: work.copy)
        repo.commit("one", in: work.copy)
        others()
        repo.git(["cherry-pick", "t"])
        repo.git(["reset", "-q", "--hard", "main"], in: work.copy)
        XCTAssertEqual(try seen(work), Seen(files: ["m +1 −0"]))
    }

    func testTheMainBranchMergedIntoTheTasks() throws {
        let work = try begin(repo.worktree("t"))
        repo.write("mine\n", "m", in: work.copy)
        repo.commit("one", in: work.copy)
        others()
        repo.git(["merge", "-q", "-m", "Merge main", "main"], in: work.copy)
        repo.write("mine\nmore\n", "m", in: work.copy)
        repo.commit("two", in: work.copy)
        XCTAssertEqual(try seen(work), Seen(files: ["m +2 −0"]))
        repo.git(["merge", "-q", "--ff-only", "t"])
        others()
        repo.git(["merge", "-q", "--ff-only", "main"], in: work.copy)
        XCTAssertEqual(try seen(work), Seen(files: ["m +2 −0"]))
    }

    /// A branch a subagent made on a newer main branch: its commits are the
    /// task's, what it stood on is not.
    func testABranchOfASubagent() throws {
        let work = try begin(repo.worktree("t"))
        repo.write("mine\n", "m", in: work.copy)
        repo.commit("one", in: work.copy)
        others()
        let agent = repo.worktree("agent")
        repo.write("agent's\n", "g", in: agent)
        repo.commit("agent", in: agent)
        repo.git(["merge", "-q", "-m", "Merge agent", "agent"], in: work.copy)
        XCTAssertEqual(try seen(work), Seen(files: ["g +1 −0", "m +1 −0"]))
    }

    func testABranchOfAnotherAuthorStaysTheirs() throws {
        let work = try begin(repo.worktree("t"))
        repo.write("mine\n", "m", in: work.copy)
        repo.commit("one", in: work.copy)
        let other = repo.worktree("other")
        repo.write("theirs\n", "x", in: other)
        repo.commit("theirs", in: other, author: "other")
        repo.git(["merge", "-q", "-m", "Merge other", "other"], in: work.copy)
        XCTAssertEqual(try seen(work), Seen(files: ["m +1 −0"]))
    }

    /// The finding 5 of the design's review: the old date of the author is
    /// no word of whose it is.
    func testAnOldCommitTheTaskPicked() throws {
        let old = repo.worktree("old")
        repo.write("the fix\n", "fix", in: old)
        repo.commit("an old fix", in: old)
        let work = try begin(repo.worktree("t"))
        repo.git(["cherry-pick", "old"], in: work.copy)
        others()
        repo.git(["rebase", "-q", "main"], in: work.copy)
        XCTAssertEqual(try seen(work), Seen(files: ["fix +1 −0"]))
    }

    func testTheTaskBeforeInTheSameCopyIsNotThisOne() throws {
        let copy = repo.worktree("t")
        repo.write("before\n", "b", in: copy)
        repo.commit("the task before", in: copy)
        let work = try begin(copy)
        repo.write("mine\n", "m", in: copy)
        repo.commit("one", in: copy)
        XCTAssertEqual(try seen(work), Seen(files: ["m +1 −0"]))
        others()
        repo.git(["rebase", "-q", "main"], in: copy)
        XCTAssertEqual(try seen(work), Seen(files: ["m +1 −0"]))
    }

    /// Only what the amend put in is the task's.
    func testACommitOfBeforeAmended() throws {
        let copy = repo.worktree("t")
        repo.write("before\n", "b", in: copy)
        repo.commit("the task before", in: copy)
        let work = try begin(copy)
        repo.write("mine\n", "m", in: copy)
        repo.git(["add", "-A"], in: copy)
        repo.git(["commit", "-q", "--amend", "-m", "another subject"], in: copy)
        XCTAssertEqual(try seen(work), Seen(files: ["m +1 −0"]))
    }

    /// The finding 4 of the design's review: between two spans the copy did
    /// another task.
    func testATaskOpenedAgainAfterAnotherInTheSameCopy() throws {
        var work = try begin(repo.worktree("t"))
        repo.write("mine\n", "m", in: work.copy)
        repo.commit("one", in: work.copy)
        try stop(&work)
        repo.write("another's\n", "x", in: work.copy)
        repo.commit("another task", in: work.copy)
        try goOn(&work)
        repo.write("mine again\n", "n", in: work.copy)
        repo.commit("two", in: work.copy)
        XCTAssertEqual(try seen(work), Seen(files: ["m +1 −0", "n +1 −0"]))
        others()
        repo.git(["rebase", "-q", "main"], in: work.copy)
        XCTAssertEqual(try seen(work), Seen(files: ["m +1 −0", "n +1 −0"]))
    }

    /// What lay there uncommitted is not the task's, but for what it left
    /// there itself.
    func testWhatLayUncommittedBeforeTheTask() throws {
        let copy = repo.worktree("t")
        repo.write("before\n", "b", in: copy)
        var work = try begin(copy)
        repo.write("mine\n", "m", in: copy)
        XCTAssertEqual(try seen(work), Seen(files: ["m +1 −0"]))
        try stop(&work)
        repo.write("another's\n", "x", in: copy)
        try goOn(&work)
        XCTAssertEqual(try seen(work), Seen(files: ["m +1 −0"]))
    }

    /// The local main branch lags behind the server's: what the rebase
    /// brought is still others'.
    func testARebaseOntoTheServersBranch() throws {
        let server = repo.folder + "/server"
        repo.git(["clone", "-q", "--bare", repo.project, server])
        repo.git(["remote", "add", "origin", server])
        repo.git(["push", "-q", "-u", "origin", "main"])
        repo.git(["remote", "set-head", "origin", "main"])
        let work = try begin(repo.worktree("t"))
        repo.write("mine\n", "m", in: work.copy)
        repo.commit("one", in: work.copy)
        let other = repo.folder + "/other"
        repo.git(["clone", "-q", server, other])
        repo.git(["config", "user.name", "Test"], in: other)
        repo.git(["config", "user.email", "test@localhost"], in: other)
        repo.write("theirs\n", "x", in: other)
        repo.commit("theirs", in: other)
        repo.git(["push", "-q", "origin", "main"], in: other)
        repo.git(["fetch", "-q"], in: work.copy)
        repo.git(["rebase", "-q", "origin/main"], in: work.copy)
        XCTAssertEqual(try seen(work), Seen(files: ["m +1 −0"]))
    }

    /// A project with one copy, the work on a branch of its own in it.
    func testABranchMadeInTheOnlyCopy() throws {
        let work = try begin(repo.project)
        repo.git(["checkout", "-q", "-b", "feature"])
        repo.write("mine\n", "m")
        repo.commit("one")
        XCTAssertEqual(try seen(work), Seen(files: ["m +1 −0"]))
        repo.git(["checkout", "-q", "main"])
        others()
        repo.git(["checkout", "-q", "feature"])
        repo.git(["rebase", "-q", "main"])
        // The others' commit was made in this very copy by the same hand:
        // git tells it from the task's by nothing.
        XCTAssertEqual(try seen(work).files.filter { $0.hasPrefix("m") }, ["m +1 −0"])
    }

    /// A session that said no copy merged into the main one: what another
    /// task claims is that task's, the rest is told as doubtful.
    func testWhatIsMergedInTheMainCopy() throws {
        let work = try begin(repo.project)
        let other = repo.worktree("other")
        repo.write("theirs\n", "x", in: other)
        let claimed = repo.commit("theirs", in: other)
        repo.git(["merge", "-q", "--ff-only", "other"])
        XCTAssertEqual(try seen(work, claimed: [claimed]), Seen(files: []))
        let own = repo.worktree("own")
        repo.write("mine\n", "m", in: own)
        repo.commit("one", in: own)
        repo.git(["merge", "-q", "--ff-only", "own"])
        XCTAssertEqual(try seen(work, claimed: [claimed]), Seen(files: ["m +1 −0"], isDoubtful: true))
    }

    /// The copy is gone and its journal with it: the commits found before
    /// are enough.
    func testCommitsKeptFromBefore() throws {
        var work = try begin(repo.worktree("t"))
        repo.write("mine\n", "m", in: work.copy)
        repo.commit("one", in: work.copy)
        work.known = try read(work).0.own
        XCTAssertEqual(work.known.count, 1)
        try FileManager.default.removeItem(atPath: "\(repo.project)/.git/worktrees/t/logs/HEAD")
        others()
        repo.git(["rebase", "-q", "main"], in: work.copy)
        try FileManager.default.removeItem(atPath: "\(repo.project)/.git/worktrees/t/logs/HEAD")
        XCTAssertEqual(try seen(work), Seen(files: ["m +1 −0"]))
    }

    func testLinesThatEndInTwoLetters() throws {
        let work = try begin(repo.worktree("t"))
        repo.write("one\r\ntwo\r\nthree\r\n", "ж m", in: work.copy)
        repo.commit("one", in: work.copy)
        repo.git(["merge", "-q", "--squash", "t"])
        repo.write("one\r\ntwo\r\nanother\r\n", "ж m")
        repo.commit("the request (#1)")
        repo.git(["reset", "-q", "--hard", "main"], in: work.copy)
        let made = try seen(work)
        XCTAssertEqual(made.mixed, ["ж m"])
        XCTAssertEqual(made.files.count, 1)
    }

    func testWhatTheJournalSays() {
        let made: [(String, TaskOwnership.Action)] = [
            ("commit: a", .made), ("commit (amend): a", .made), ("commit (initial): a", .made),
            ("commit (merge): a", .made), ("cherry-pick: a", .made), ("commit (cherry-pick): a", .made),
            ("revert: a", .made), ("rebase (pick): a", .rewritten), ("rebase -i (squash): a", .rewritten),
            ("rebase (continue): a", .rewritten), ("pull --rebase (pick): a", .rewritten), ("rebase: a", .rewritten),
            ("rebase (start): checkout main", .brought(merge: false)),
            ("pull --rebase origin main (start): checkout 1", .brought(merge: false)),
            ("rebase (finish): returning to refs/heads/t", .brought(merge: false)),
            ("rebase finished: refs/heads/t onto 1", .brought(merge: false)),
            ("merge main: Fast-forward", .brought(merge: true)), ("pull: Fast-forward", .brought(merge: true)),
            ("reset: moving to main", .brought(merge: false)),
            ("checkout: moving from a to b", .brought(merge: false)), ("", .brought(merge: false)),
        ]
        for (message, action) in made { XCTAssertEqual(TaskOwnership.action(message), action, message) }
    }
}
