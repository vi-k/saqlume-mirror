import XCTest

@testable import SaqlumeCore

/// What a landing does to a repository (task 545): real git, no queue.
final class LandingWorkTests: XCTestCase {
    private var stand: LandingStand!

    override func setUpWithError() throws { stand = try LandingStand() }
    override func tearDownWithError() throws { stand = nil }

    /// `fix` with a file of its own, and `main` one commit further.
    @discardableResult
    private func apart(_ branch: String = "fix") -> URL {
        let copy = stand.branch(branch)
        stand.commit(["b.txt": "mine\n"], "mine", in: copy)
        stand.commit(["c.txt": "theirs\n"], "theirs")
        return copy
    }

    private func assertAsItWas(_ branch: String, _ tip: String, line: UInt = #line) {
        XCTAssertEqual(stand.tip(branch), tip, line: line)
        XCTAssertEqual(stand.git("status", "--porcelain", "--untracked-files=no", in: stand.copy(branch)), "", line: line)
        XCTAssertEqual(stand.git("symbolic-ref", "--short", "HEAD", in: stand.copy(branch)), branch, line: line)
    }

    // MARK: - Landed

    func testARebasedBranchIsLanded() throws {
        apart()
        let theirs = stand.tip("main")
        XCTAssertEqual(try stand.land("fix"), 0, stand.words)
        XCTAssertEqual(stand.tip("main"), stand.tip("fix"))
        XCTAssertEqual(stand.git("rev-parse", "main~1"), theirs)
        XCTAssertEqual(stand.text("b.txt"), "mine\n", "the main copy has the files")
        XCTAssertEqual(stand.git("status", "--porcelain"), "")
        XCTAssertTrue(stand.words.contains("the project names no check"))
        XCTAssertTrue(stand.words.contains("fix is landed: main is at "))
    }

    func testAMergedBranchIsLandedWithItsCommitsAsTheyWere() throws {
        apart()
        let (mine, theirs) = (stand.tip("fix"), stand.tip("main"))
        XCTAssertEqual(try stand.land("fix", by: .merge), 0, stand.words)
        XCTAssertEqual(stand.tip("main"), stand.tip("fix"))
        XCTAssertEqual(stand.git("rev-list", "--parents", "-1", "main"), "\(stand.tip("main")) \(mine) \(theirs)")
        XCTAssertEqual(stand.git("log", "-1", "--format=%s"), "Merge branch 'main' into fix")
    }

    func testABranchOnTheTargetsTipIsNotTouched() throws {
        let copy = stand.branch("fix")
        let mine = stand.commit(["b.txt": "mine\n"], "mine", in: copy)
        XCTAssertEqual(try stand.land("fix", by: .merge), 0, stand.words)
        XCTAssertEqual(stand.tip("main"), mine)
    }

    func testABranchInTheTargetAlreadyIsNoFailure() throws {
        stand.branch("fix")
        stand.commit(["c.txt": "theirs\n"], "theirs")
        let main = stand.tip("main")
        XCTAssertEqual(try stand.land("fix", check: "exit 1"), 0)
        XCTAssertEqual(stand.said, ["main has fix already"])
        XCTAssertEqual(stand.tip("main"), main)
    }

    func testATargetCheckedOutNowhereMoves() throws {
        stand.git("branch", "epic")
        let copy = stand.branch("task", from: "epic")
        let mine = stand.commit(["b.txt": "mine\n"], "mine", in: copy)
        XCTAssertEqual(try stand.land("task", into: "epic"), 0, stand.words)
        XCTAssertEqual(stand.tip("epic"), mine)
        XCTAssertNil(stand.text("b.txt"))
    }

    func testTheReportNamesSharedFilesAndRules() throws {
        let copy = stand.branch("fix")
        stand.commit(["a.txt": "one\nmine\nthree\n", "b.txt": "mine\n"], "mine", in: copy)
        stand.commit(["a.txt": "one\ntheirs\nthree\n", "docs/CLAUDE.md": "new\n"], "theirs")
        XCTAssertEqual(try stand.land("fix"), 9, stand.words)
        // Rebased by hand, the branch stands on the new main; what came with
        // it is told all the same.
        stand.git("reset", "-q", "--hard", "main", in: copy)
        stand.commit(["a.txt": "one\ntheirs\nmine\nthree\n", "b.txt": "mine\n"], "mine", in: copy)
        XCTAssertEqual(try stand.land("fix"), 0, stand.words)
        XCTAssertTrue(stand.words.contains("main changed these files of the branch too; run the tests around them:\n  a.txt\n"), stand.words)
        XCTAssertTrue(stand.words.contains("the rules changed; read them again:\n  docs/CLAUDE.md"), stand.words)
        let bases = stand.main.appendingPathComponent(".git/saqlume-landing/bases").path
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: bases), [], "it is in: nothing to remember")
    }

    // MARK: - A conflict

    func testAConflictLeavesTheBranchAsItWas() throws {
        for way in LandingRule.Way.allCases {
            let name = "fix-\(way.rawValue)"
            let copy = stand.branch(name)
            let mine = stand.commit(["a.txt": "\(name)\n"], "mine", in: copy)
            stand.commit(["a.txt": "theirs \(name)\n"], "theirs")
            let main = stand.tip("main")
            XCTAssertEqual(try stand.land(name, by: way), 9, stand.words)
            assertAsItWas(name, mine)
            XCTAssertEqual(stand.tip("main"), main)
            XCTAssertTrue(stand.words.contains("a conflict with main"), stand.words)
            XCTAssertTrue(stand.words.hasSuffix("\n  a.txt"), stand.words)
        }
    }

    func testAHookThatRefusesIsNoConflict() throws {
        let copy = apart()
        let hook = stand.main.appendingPathComponent(".git/hooks/pre-merge-commit")
        try FileManager.default.createDirectory(at: hook.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#!/bin/sh\necho no merges on Sunday >&2\nexit 1\n".write(to: hook, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
        let mine = stand.tip("fix")
        XCTAssertEqual(try stand.land("fix", by: .merge), 2, stand.words)
        XCTAssertTrue(stand.words.contains("no merges on Sunday"), stand.words)
        assertAsItWas("fix", mine)
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.appendingPathComponent("c.txt").path))
    }

    // MARK: - The check

    func testTheCheckRunsOnWhatIsLanded() throws {
        let copy = apart()
        let main = stand.tip("main")
        XCTAssertEqual(
            try stand.land("fix", check: "cat b.txt c.txt; echo $SAQLUME_LANDING_BRANCH $SAQLUME_LANDING_INTO; "
                + "echo $SAQLUME_LANDING_FROM; echo $SAQLUME_LANDING_TO; pwd -P; git rev-parse --show-toplevel"), 0, stand.words)
        let place = QueueProject.root(of: "/tmp") + "/" + copy.path.dropFirst("/tmp/".count)
        XCTAssertTrue(
            stand.words.contains("mine\ntheirs\nfix main\n\(main)\n\(stand.tip("main"))\n\(place)\n\(place)"), stand.words)
    }

    func testARedCheckLandsNothing() throws {
        apart()
        let main = stand.tip("main")
        XCTAssertEqual(try stand.land("fix", check: "echo broken; exit 3"), 10)
        XCTAssertEqual(stand.tip("main"), main)
        XCTAssertEqual(stand.git("merge-base", "main", "fix"), main, "the branch keeps what it took in")
        XCTAssertTrue(stand.words.contains("broken\nthe check is red (3)"), stand.words)
        let log = try XCTUnwrap(stand.words.components(separatedBy: "All the check said: ").last)
        XCTAssertEqual(try String(contentsOfFile: log, encoding: .utf8), "broken\n")
    }

    func testACheckThatChangesTheBranchLandsNothing() throws {
        apart()
        let main = stand.tip("main")
        XCTAssertEqual(try stand.land("fix", check: "echo more >> b.txt"), 2)
        XCTAssertTrue(stand.words.contains("has edits"), stand.words)
        stand.git("checkout", "-q", "--", ".", in: stand.copy("fix"))
        XCTAssertEqual(try stand.land("fix", check: "git commit -q --allow-empty -m more"), 2)
        XCTAssertTrue(stand.words.contains("got other commits"), stand.words)
        XCTAssertEqual(stand.tip("main"), main)
    }

    /// Where the branch was when it first came: a refused landing leaves it on
    /// a newer target, and what came with it is still news.
    func testTheCheckIsToldWhereTheBranchWasBefore() throws {
        apart()
        let before = stand.git("merge-base", "main", "fix")
        let seen = stand.root.appendingPathComponent("seen")
        let line = "echo $SAQLUME_LANDING_BASE >> '\(seen.path)'; "
        XCTAssertEqual(try stand.land("fix", check: line + "exit 1"), 10, stand.words)
        XCTAssertNotEqual(stand.git("merge-base", "main", "fix"), before)
        XCTAssertEqual(try stand.land("fix", check: line), 0, stand.words)
        XCTAssertEqual(try String(contentsOf: seen, encoding: .utf8), "\(before)\n\(before)\n")
    }

    // MARK: - The target moves meanwhile

    private func commitOnMain(times: String) -> String {
        "n=$(cat ../n 2>/dev/null || echo 0); echo $((n + 1)) > ../n; [ $n -ge \(times) ] || "
            + "git -C '\(stand.main.path)' commit -q --allow-empty -m past-$n"
    }

    func testATargetThatMovedIsTakenInAgain() throws {
        apart()
        XCTAssertEqual(try stand.land("fix", check: commitOnMain(times: "1")), 0, stand.words)
        XCTAssertEqual(stand.git("log", "-3", "--format=%s"), "mine\npast-0\ntheirs")
        XCTAssertTrue(stand.words.contains("main moved past the queue; once more"))
    }

    func testATargetThatKeepsMovingIsLetGo() throws {
        apart()
        XCTAssertEqual(try stand.land("fix", check: commitOnMain(times: "9")), 2)
        XCTAssertTrue(stand.words.hasSuffix("main kept moving past the queue: come again"), stand.words)
        XCTAssertEqual(stand.text("n", in: stand.root), "3\n")
    }

    // MARK: - Refused

    func testWhatCannotBeLandedIsRefused() throws {
        func refused(_ branch: String, into: String = "main", by: LandingRule.Way = .rebase, _ why: String, line: UInt = #line) throws {
            XCTAssertEqual(try stand.land(branch, into: into, by: by), 2, stand.words, line: line)
            XCTAssertTrue(stand.words.contains(why), stand.words, line: line)
        }
        let copy = apart()
        try refused("none", "there is no branch none")
        try refused("fix", into: "none", "there is no branch none")
        // A Mac's file system finds a ref by any case; there is one queue to a branch.
        try refused("Fix", "there is no branch Fix")
        try refused("fix", into: "fix", "is the branch it would land in")
        try refused("main", into: "fix", "is the project's main branch")

        stand.write(["a.txt": "edited\n"], in: copy)
        try refused("fix", "has edits; commit them first, and leave the copy alone while it lands:\n   M a.txt")
        stand.git("checkout", "-q", "--", ".", in: copy)

        stand.git("branch", "loose", "fix")
        try refused("loose", "is checked out in no working copy")
    }

    func testTheMainBranchIsMergedIntoAnother() throws {
        let copy = stand.branch("epic")
        stand.commit(["b.txt": "epic\n"], "epic", in: copy)
        stand.commit(["c.txt": "main\n"], "main")
        XCTAssertEqual(try stand.land("main", into: "epic", by: .merge), 0, stand.words)
        XCTAssertEqual(stand.text("c.txt", in: copy), "main\n")
    }

    /// A rebase would drop the merge and what was mended in it.
    func testABranchWithMergesOfItsOwnIsNotRebased() throws {
        let copy = apart()
        stand.git("merge", "-q", "--no-edit", "main", in: copy)
        stand.commit(["d.txt": "more\n"], "more")
        let mine = stand.tip("fix")
        XCTAssertEqual(try stand.land("fix"), 2)
        XCTAssertTrue(stand.words.contains("has merge commits (1) that main has not"), stand.words)
        assertAsItWas("fix", mine)
        XCTAssertEqual(try stand.land("fix", by: .merge), 0, stand.words)
    }

    func testABranchWithMergesThatHasAllTheTargetHasIsLanded() throws {
        let copy = apart()
        stand.git("merge", "-q", "--no-edit", "main", in: copy)
        XCTAssertEqual(try stand.land("fix"), 0, stand.words)
    }

    /// A landing killed in its rebase leaves the copy so; the words say how
    /// to put it back.
    func testAnUnfinishedOperationIsNamed() throws {
        let copy = stand.branch("fix")
        let mine = stand.commit(["a.txt": "mine\n"], "mine", in: copy)
        stand.commit(["a.txt": "theirs\n"], "theirs")
        stand.git("rebase", "main", in: copy, fails: true)
        XCTAssertEqual(try stand.land("fix"), 2)
        let place = QueueProject.root(of: "/tmp") + "/" + copy.path.dropFirst("/tmp/".count)
        XCTAssertTrue(stand.words.contains("fix stands in the middle of a rebase in \(place)"), stand.words)
        XCTAssertTrue(stand.words.contains("git -C \"\(place)\" rebase --abort"), stand.words)
        XCTAssertThrowsError(try LandingRepository(
            shell: LandingShell(environment: LandingStand.environment), folder: copy.path).current()
        ) { XCTAssertTrue("\($0)".contains("fix stands in the middle of a rebase"), "\($0)") }
        // It is the target of another now, which waits for nothing there.
        let other = stand.branch("other")
        stand.commit(["o.txt": "o\n"], "o", in: other)
        XCTAssertEqual(try stand.land("other", into: "fix"), 2)
        XCTAssertTrue(stand.words.contains("fix stands in the middle of a rebase"), stand.words)
        stand.git("rebase", "--abort", in: copy)
        assertAsItWas("fix", mine)
    }

    /// The owner began a rebase of the target while the branch was checked:
    /// moved under it, the target would lose the landing to `rebase --abort`.
    func testATargetPutInTheMiddleOfARebaseMeanwhileStays() throws {
        let epic = stand.branch("epic")
        stand.commit(["a.txt": "epic\n"], "epic", in: epic)
        let copy = stand.branch("task", from: "epic")
        stand.commit(["b.txt": "mine\n"], "mine", in: copy)
        stand.commit(["a.txt": "main\n"], "main")
        let was = stand.tip("epic")
        XCTAssertEqual(
            try stand.land("task", into: "epic", check: "git -C '\(epic.path)' rebase main >/dev/null 2>&1; true"), 2, stand.words)
        XCTAssertTrue(stand.words.contains("epic stands in the middle of a rebase"), stand.words)
        XCTAssertEqual(stand.tip("epic"), was)
        stand.git("rebase", "--abort", in: epic)
        XCTAssertEqual(try stand.land("task", into: "epic"), 0, stand.words)
    }

    // MARK: - The settings of the owner's git

    /// A merge left without its commit moved the target to a tip that has not
    /// the target's own commits.
    func testTheMergeOptionsOfABranchDoNotHold() throws {
        stand.git("branch", "epic")
        for option in ["--no-commit", "--squash"] {
            let name = "fix\(option)"
            let copy = stand.branch(name, from: "epic")
            stand.commit(["\(name).txt": "mine\n"], "mine", in: copy)
            let other = stand.branch("other\(option)", from: "epic")
            stand.commit(["other\(option).txt": "theirs\n"], "theirs", in: other)
            XCTAssertEqual(try stand.land("other\(option)", into: "epic"), 0, stand.words)
            let theirs = stand.tip("epic")
            stand.git("config", "branch.\(name).mergeOptions", option)
            XCTAssertEqual(try stand.land(name, into: "epic", by: .merge), 0, stand.words)
            XCTAssertEqual(stand.tip("epic"), stand.tip(name), option)
            XCTAssertEqual(stand.git("merge-base", theirs, "epic"), theirs, option)
            XCTAssertEqual(stand.git("status", "--porcelain", in: copy), "", option)
        }
        // The target's own options, in the copy that has it.
        stand.git("config", "branch.main.mergeOptions", "--squash")
        XCTAssertEqual(try stand.land("epic", by: .merge), 2, "epic is checked out nowhere")
        let copy = stand.branch("last")
        stand.commit(["last.txt": "mine\n"], "mine", in: copy)
        XCTAssertEqual(try stand.land("last"), 0, stand.words)
        XCTAssertEqual(stand.git("status", "--porcelain"), "")
    }

    // MARK: - What the owner has in the copies

    func testEditsInTheTargetsCopyAreKept() throws {
        let copy = stand.branch("fix")
        stand.git("config", "merge.autoStash", "true")
        stand.commit(["a.txt": "one\n"], "mine", in: copy)
        stand.write(["a.txt": "the owner's\n"])
        let main = stand.tip("main")
        XCTAssertEqual(try stand.land("fix"), 2, stand.words)
        XCTAssertTrue(stand.words.contains("main would not take fix"), stand.words)
        XCTAssertEqual(stand.tip("main"), main)
        XCTAssertEqual(stand.text("a.txt"), "the owner's\n")

        // Not in the way of what comes, they stay as they are.
        stand.git("checkout", "-q", "--", "a.txt")
        stand.write(["AGENTS.md": "the owner's\n"])
        XCTAssertEqual(try stand.land("fix"), 0, stand.words)
        XCTAssertEqual(stand.text("AGENTS.md"), "the owner's\n")
        XCTAssertEqual(stand.text("a.txt"), "one\n")
    }

    /// git writes over an ignored file with no word.
    func testAnIgnoredFileIsNotWrittenOver() throws {
        stand.commit([".gitignore": ".env\nkeys\n"], "ignore")
        let copy = stand.branch("fix")
        stand.commit([".env": "default\n"], "mine", in: copy)
        stand.write([".env": "secret\n"])
        XCTAssertEqual(try stand.land("fix"), 2)
        XCTAssertTrue(stand.words.hasSuffix("move them away first:\n  .env"), stand.words)
        XCTAssertEqual(stand.text(".env"), "secret\n")
        // The same file loses nothing.
        stand.write([".env": "default\n"])
        XCTAssertEqual(try stand.land("fix"), 0, stand.words)

        for way in LandingRule.Way.allCases {
            let name = "take-\(way.rawValue)"
            let other = stand.branch(name)
            let mine = stand.commit(["\(name).txt": "mine\n"], "mine", in: other)
            // A file where what comes has a folder.
            stand.write(["keys": "secret\n"], in: other)
            stand.commit(["keys/\(name).txt": "public\n"], "keys")
            XCTAssertEqual(try stand.land(name, by: way), 2, stand.words)
            XCTAssertTrue(stand.words.hasSuffix("move them away first:\n  keys"), stand.words)
            XCTAssertEqual(stand.text("keys", in: other), "secret\n")
            assertAsItWas(name, mine)
            stand.git("rm", "-q", "-r", "keys")
            stand.git("commit", "-q", "-m", "no keys")
        }
    }

    /// `diff.relative` leaves out what lies past the folder a landing is
    /// called from.
    func testAnIgnoredFileIsNotWrittenOverFromAFolderWithin() throws {
        stand.commit([".gitignore": ".env\n", "sub/s.txt": "s\n"], "ignore")
        stand.git("config", "diff.relative", "true")
        let copy = stand.branch("fix")
        stand.commit(["b.txt": "mine\n"], "mine", in: copy)
        stand.write([".env": "secret\n"], in: copy)
        stand.commit([".env": "default\n", "AGENTS.md": "new\n"], "theirs")
        let sub = copy.appendingPathComponent("sub")
        for way in LandingRule.Way.allCases {
            XCTAssertEqual(try stand.land("fix", by: way, from: sub), 2, stand.words)
            XCTAssertTrue(stand.words.hasSuffix("move them away first:\n  .env"), stand.words)
            XCTAssertEqual(stand.text(".env", in: copy), "secret\n")
        }
        // The same of what the branch's own commits write on the way.
        let other = stand.branch("other")
        stand.git("rm", "-q", "--cached", ".env", in: other)
        stand.git("commit", "-q", "-m", "no default", in: other)
        stand.commit([".env": "oops\n"], "oops", in: other)
        stand.git("rm", "-q", "--cached", ".env", in: other)
        stand.git("commit", "-q", "-m", "out again", in: other)
        stand.write([".env": "secret\n"], in: other)
        stand.commit(["c.txt": "theirs\n"], "more")
        XCTAssertEqual(try stand.land("other", from: other.appendingPathComponent("sub")), 2, stand.words)
        XCTAssertEqual(stand.text(".env", in: other), "secret\n")

        try FileManager.default.removeItem(at: copy.appendingPathComponent(".env"))
        XCTAssertEqual(try stand.land("fix", from: sub), 0, stand.words)
        XCTAssertTrue(stand.words.contains("AGENTS.md"), stand.words)
    }

    /// Committed by mistake, taken out and ignored: a rebase writes it anew on
    /// its way.
    func testAnIgnoredFileOfAnEarlierCommitIsNotWrittenOver() throws {
        let copy = stand.branch("fix")
        stand.commit([".env": "old\n"], "oops", in: copy)
        stand.git("rm", "-q", "--cached", ".env", in: copy)
        stand.commit([".gitignore": ".env\n"], "ignore", in: copy)
        stand.write([".env": "secret\n"], in: copy)
        stand.commit(["c.txt": "theirs\n"], "theirs")
        XCTAssertEqual(try stand.land("fix"), 2, stand.words)
        XCTAssertEqual(stand.text(".env", in: copy), "secret\n")
        XCTAssertEqual(try stand.land("fix", by: .merge), 0, stand.words)
        XCTAssertEqual(stand.text(".env", in: copy), "secret\n")
    }
}
