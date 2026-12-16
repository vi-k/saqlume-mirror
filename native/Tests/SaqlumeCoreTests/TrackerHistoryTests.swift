import Foundation
import XCTest

@testable import SaqlumeCore

/// The tracker's history runs git one way: none of the user's git settings
/// that would change what is committed, or whether, reach it.
final class TrackerHistoryTests: XCTestCase {
    private var folder = ""
    private var root: String { folder + "/tracker" }
    private let fm = FileManager.default
    private var environment: (@Sendable () -> [String: String])?

    override func setUpWithError() throws {
        try super.setUpWithError()
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        folder = testTemporaryRoot + "/df-" + String(UUID().uuidString.prefix(8).lowercased())
        try fm.createDirectory(atPath: root, withIntermediateDirectories: true)
        environment = TrackerHistory.environment
    }

    override func tearDown() {
        if let environment { TrackerHistory.environment = environment }
        unsetenv("GIT_DIR")
        unsetenv("GIT_INDEX_FILE")
        try? fm.removeItem(atPath: folder)
        super.tearDown()
    }

    // MARK: Helpers

    private func write(_ relative: String, _ text: String, in base: String? = nil) {
        let path = (base ?? root) + "/" + relative
        try? fm.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? text.write(toFile: path, atomically: false, encoding: .utf8)
    }

    private func read(_ relative: String) -> String? {
        try? String(contentsOfFile: root + "/" + relative, encoding: .utf8)
    }

    /// Git asked by the test itself, with no `GIT_*` of the process.
    private func inspect(_ arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: TrackerHistory.git()!)
        process.arguments = ["--git-dir=\(root)/.git", "--work-tree=\(root)"] + arguments
        process.currentDirectoryURL = URL(fileURLWithPath: root)
        process.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "" }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func committedFiles() -> [String] {
        inspect(["ls-tree", "-r", "--name-only", "HEAD"]).split(separator: "\n").map(String.init)
    }

    /// Git with a home of the test's: `.gitconfig` and `.config/git/` there
    /// only when the case writes them.
    private func useHome() -> String {
        let home = folder + "/home"
        try? fm.createDirectory(atPath: home, withIntermediateDirectories: true)
        TrackerHistory.environment = {
            var environment = ProcessInfo.processInfo.environment
            environment["HOME"] = home
            environment.removeValue(forKey: "XDG_CONFIG_HOME")
            return environment
        }
        return home
    }

    // MARK: Cases

    /// Reading the environment leaves it as it was: a helper runs git for
    /// as long as it lives, and a source that grew with each read once
    /// overflowed the stack of a long test run.
    func testReadingTheEnvironmentDoesNotGrowIt() {
        for _ in 0..<50_000 { _ = TrackerHistory.environment }
        XCTAssertFalse(TrackerHistory.environment().isEmpty)
    }

    func testRunIgnoresGitEnvironment() throws {
        write("notes.md", "notes\n")
        setenv("GIT_DIR", "/nonexistent", 1)
        setenv("GIT_INDEX_FILE", "/nonexistent/index", 1)
        try TrackerHistory.start(root)
        unsetenv("GIT_DIR")
        unsetenv("GIT_INDEX_FILE")

        XCTAssertEqual(inspect(["log", "--format=%s"]), "Start the tracker's history")
        XCTAssertEqual(committedFiles(), ["notes.md"])
        XCTAssertEqual(TrackerHistory.head(root), inspect(["rev-parse", "HEAD"]))
    }

    func testHooksDoNotRun() throws {
        write("notes.md", "notes\n")
        try TrackerHistory.start(root)
        let marker = folder + "/hook-ran"
        for hook in ["pre-commit", "commit-msg", "post-commit"] {
            let path = root + "/.git/hooks/" + hook
            try "#!/bin/sh\ntouch \(marker)\nexit 1\n".write(toFile: path, atomically: false, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        }
        let before = TrackerHistory.head(root)
        write("notes.md", "changed\n")

        let hash = try TrackerHistory.commit(root, message: "Edit notes")

        XCTAssertNotEqual(hash, before)
        XCTAssertEqual(hash, TrackerHistory.head(root))
        XCTAssertEqual(inspect(["log", "-1", "--format=%s"]), "Edit notes")
        XCTAssertFalse(fm.fileExists(atPath: marker))
    }

    func testGlobalExcludesDoNotHideFiles() throws {
        let home = useHome()
        write(".gitconfig", "[core]\n\texcludesFile = \(home)/ignore\n", in: home)
        write("ignore", "*.png\n", in: home)
        // Git's default global excludes, read when core.excludesFile is unset.
        write(".config/git/ignore", "*.jpg\n", in: home)
        write("1-x/task.md", "task\n")
        write("1-x/img-1.png", "png")
        write("1-x/img-2.jpg", "jpg")

        try TrackerHistory.start(root)

        XCTAssertEqual(committedFiles(), ["1-x/img-1.png", "1-x/img-2.jpg", "1-x/task.md"])
    }

    /// The Finder's file and the one an atomic write renames a moment later
    /// are all the history leaves out: a name like the latter's is kept.
    func testTheFinderAndAtomicWriteFilesAreTheOnlyExclusions() throws {
        write(".DS_Store", "finder")
        write("1-x/.DS_Store", "finder")
        write("1-x/task.md", "task\n")
        write("1-x/task.md.sb-dbecb6a4-02CwLa", "half\n")
        write("1-x/README.sb-dbecb6a4-02CwLa", "half\n")
        write("1-x/plan.sb-notes.md", "plan\n")
        write("1-x/proof.sb-zzzzzzzz-ABC123", "proof\n")
        write("1-x/proof.sb-deadbeef-ABC123.md", "proof\n")
        // A folder by that shape is a folder of the tracker's.
        write("2-y.sb-deadbeef-A1b2C3/task.md", "task\n")
        write("notes.md", "notes\n")
        write(".last-number", "1\n")

        try TrackerHistory.start(root)

        XCTAssertEqual(
            committedFiles(),
            [
                ".last-number", "1-x/plan.sb-notes.md", "1-x/proof.sb-deadbeef-ABC123.md",
                "1-x/proof.sb-zzzzzzzz-ABC123", "1-x/task.md", "2-y.sb-deadbeef-A1b2C3/task.md", "notes.md",
            ])
        let shape = "*.[sS][bB]-" + String(repeating: "[0-9a-fA-F]", count: 8) + "-"
            + "[A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9]"
        let finder = ".[dD][sS]_[sS][tT][oO][rR][eE]"
        XCTAssertEqual(
            TrackerHistory.excludes,
            finder + "\n!" + finder + "/\n._*\n!._*/\n" + shape + "\n!" + shape + "/\n")
        XCTAssertEqual(read(".git/info/saqlume-exclude"), TrackerHistory.excludes)
        XCTAssertFalse(read(".git/info/exclude")?.contains("sb-") ?? false)

        // Started again, nothing is written again.
        let stamp = try fm.attributesOfItem(atPath: TrackerHistory.excludesFile(root))[.systemFileNumber] as? Int
        try TrackerHistory.start(root)
        XCTAssertEqual(
            try fm.attributesOfItem(atPath: TrackerHistory.excludesFile(root))[.systemFileNumber] as? Int, stamp)
        XCTAssertEqual(inspect(["rev-list", "--count", "HEAD"]), "1")

        // In any case, whether or not git tells case (round 3, finding 3).
        XCTAssertEqual(inspect(["config", "core.ignorecase", "false"]), "")
        write("1-x/task.md.SB-DBECB6A4-02CwLa", "half\n")
        write("1-x/task.md", "task, edited\n")
        try TrackerHistory.commit(root, message: "Edit")
        XCTAssertFalse(committedFiles().contains("1-x/task.md.SB-DBECB6A4-02CwLa"))
    }

    /// A history started before its own excludes file takes it at its next
    /// commit, and that commit leaves the file out.
    func testAnOlderHistoryTakesItsExcludesFileAtItsCommit() throws {
        write("1-x/task.md", "task\n")
        try TrackerHistory.start(root)
        try fm.removeItem(atPath: TrackerHistory.excludesFile(root))
        write("1-x/task.md.sb-dbecb6a4-02CwLa", "half\n")
        write("1-x/task.md", "task, edited\n")

        try TrackerHistory.commit(root, message: "Edit")

        XCTAssertEqual(committedFiles(), ["1-x/task.md"])
        XCTAssertEqual(read(".git/info/saqlume-exclude"), TrackerHistory.excludes)
    }

    /// The owner's `info/exclude` is never written, whatever is in it, and
    /// still counts: its lines come before the history's own (codex review
    /// 2026-12-06, round 5, findings 6 and 7).
    func testTheOwnersExcludeFileIsNotTouched() throws {
        write("1-x/task.md", "task\n")
        try TrackerHistory.start(root)
        let owners = Data([0x23, 0x20, 0xFF, 0x0D, 0x0A]) + Data("private.note\r\n".utf8)
        try owners.write(to: URL(fileURLWithPath: root + "/.git/info/exclude"))
        write("private.note", "mine\n")
        write("1-x/task.md", "task, edited\n")

        try TrackerHistory.commit(root, message: "Edit")

        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: root + "/.git/info/exclude")), owners)
        XCTAssertEqual(committedFiles(), ["1-x/task.md"])
    }

    /// The history's own excludes file, changed by hand (its lines out of
    /// order: `!…/` before the shape takes back nothing), is written whole
    /// again at the next commit (round 5, finding 6).
    func testAChangedExcludesFileIsWrittenWholeAgain() throws {
        write("1-x/task.md", "task\n")
        try TrackerHistory.start(root)
        // The same lines, `.DS_Store` among them, the last two swapped.
        write(
            ".git/info/saqlume-exclude",
            ".[dD][sS]_[sS][tT][oO][rR][eE]\n!.[dD][sS]_[sS][tT][oO][rR][eE]/\n!" + TrackerHistory.atomicWriteFiles
                + "/\n" + TrackerHistory.atomicWriteFiles + "\n")
        write("2-y.sb-deadbeef-A1b2C3/task.md", "task\n")

        try TrackerHistory.commit(root, message: "Add")

        XCTAssertEqual(read(".git/info/saqlume-exclude"), TrackerHistory.excludes)
        XCTAssertTrue(committedFiles().contains("2-y.sb-deadbeef-A1b2C3/task.md"))
    }

    /// `.DS_Store` files a commit took before the history left them out are
    /// taken out of it at the next start, alone in a commit, and stay on
    /// the disk; a later start commits nothing more.
    func testTrackedFinderFilesAreUntrackedAtStart() throws {
        write("1-x/task.md", "task\n")
        try TrackerHistory.start(root)
        for file in [".DS_Store", "1-x/.DS_Store", "1-x/assets/.DS_Store"] {
            write(file, "finder\n")
            _ = inspect(["add", "-f", "--", file])
        }
        _ = inspect(["-c", "user.name=T", "-c", "user.email=t@l", "commit", "-q", "-m", "Old build"])
        let before = inspect(["rev-parse", "HEAD"])

        try TrackerHistory.start(root)
        try TrackerHistory.start(root)

        XCTAssertEqual(committedFiles(), ["1-x/task.md"])
        XCTAssertEqual(inspect(["log", "-1", "--format=%s"]), TrackerHistory.untrackedFinderFiles)
        XCTAssertEqual(inspect(["rev-parse", "HEAD~1"]), before)
        XCTAssertEqual(read("1-x/assets/.DS_Store"), "finder\n")
        XCTAssertEqual(read(".DS_Store"), "finder\n")
    }

    /// A change staged (a commit git refused) stays staged and out of the
    /// commit that takes the `.DS_Store` files out.
    func testTrackedFinderFilesLeaveAStagedChangeStaged() throws {
        write("1-x/task.md", "task\n")
        try TrackerHistory.start(root)
        write(".DS_Store", "finder\n")
        _ = inspect(["add", "-f", "--", ".DS_Store"])
        _ = inspect(["-c", "user.name=T", "-c", "user.email=t@l", "commit", "-q", "-m", "Old build"])
        write("1-x/task.md", "task, edited\n")
        _ = inspect(["add", "--", "1-x/task.md"])

        try TrackerHistory.start(root)

        XCTAssertEqual(inspect(["log", "-1", "--format=%s"]), TrackerHistory.untrackedFinderFiles)
        XCTAssertEqual(inspect(["diff-tree", "--no-commit-id", "--name-status", "-r", "HEAD"]), "D\t.DS_Store")
        XCTAssertEqual(inspect(["diff", "--cached", "--name-only"]), "1-x/task.md")
        XCTAssertEqual(inspect(["show", "HEAD:1-x/task.md"]), "task")
    }

    /// A history whose `info` folder is gone gets it again, with its own
    /// excludes file in it.
    func testAMissingInfoFolderIsMadeAgain() throws {
        write("1-x/task.md", "task\n")
        try TrackerHistory.start(root)
        try fm.removeItem(atPath: root + "/.git/info")
        write("1-x/task.md.sb-dbecb6a4-02CwLa", "half\n")
        write("1-x/task.md", "task, edited\n")

        try TrackerHistory.commit(root, message: "Edit")

        XCTAssertEqual(read(".git/info/saqlume-exclude"), TrackerHistory.excludes)
        XCTAssertEqual(committedFiles(), ["1-x/task.md"])
    }

    /// The shape is read letter by letter as the line spells it: a letter
    /// that only Unicode's case folding takes for `s` (`ſ`) is no atomic
    /// write's, and git keeps it (round 6, finding 4).
    func testTheShapeIsReadAsTheLineSpellsIt() {
        XCTAssertTrue(TrackerHistory.isAtomicWriteName("task.md.sb-dbecb6a4-02CwLa"))
        XCTAssertTrue(TrackerHistory.isAtomicWriteName("img.png.SB-DEADBEEF-A1b2C3"))
        XCTAssertFalse(TrackerHistory.isAtomicWriteName("report.sb-deadbeef-ABC12\u{017F}"))
        XCTAssertFalse(TrackerHistory.isAtomicWriteName("report.\u{017F}b-deadbeef-ABC123"))
        XCTAssertFalse(TrackerHistory.isAtomicWriteName("report.sb-deadbeeg-ABC123"))
        XCTAssertFalse(TrackerHistory.isAtomicWriteName("report.sb-deadbeef-ABC1234"))
    }

    /// An excludes file that cannot be written refuses the commit: it would
    /// take what the file leaves out (round 4, finding 4).
    func testAnExcludesFileThatCannotBeWrittenRefusesTheCommit() throws {
        write("1-x/task.md", "task\n")
        try TrackerHistory.start(root)
        try fm.removeItem(atPath: TrackerHistory.excludesFile(root))
        let info = root + "/.git/info"
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: info)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: info) }
        write("1-x/task.md.sb-dbecb6a4-02CwLa", "half\n")
        write("1-x/task.md", "task, edited\n")

        XCTAssertThrowsError(try TrackerHistory.commit(root, message: "Edit"))
        XCTAssertEqual(inspect(["show", "HEAD:1-x/task.md"]), "task")
    }

    /// A temporary file of an atomic write, in any case, is a file git
    /// ignores: the folder is not as `HEAD` has it, and the archive holds
    /// it live while the save goes on (codex review 2026-12-06, round 4).
    func testAnAtomicWritesFileIsAnIgnoredFile() throws {
        write("1-x/task.md", "task\n")
        try TrackerHistory.start(root)
        write("1-x/deep/img-1.png.sb-DEADBEEF-A1b2C3", "half\n")
        XCTAssertFalse(try TrackerHistory.isClean(root, path: "1-x"))
        XCTAssertTrue(TrackerHistory.holdsIgnored(root, path: "1-x"))
        try TrackerHistory.commit(root, message: "Nothing")
        XCTAssertEqual(committedFiles(), ["1-x/task.md"])
    }

    /// A history whose `.git` is a file naming its git folder keeps its
    /// own excludes file in that folder, and leaves an atomic write's file
    /// out (round 6, finding 5).
    func testAGitFileHistoryKeepsItsExcludesInItsGitFolder() throws {
        write("1-x/task.md", "task\n")
        try TrackerHistory.start(root)
        let real = root + "-git"
        try fm.moveItem(atPath: root + "/.git", toPath: real)
        defer { try? fm.removeItem(atPath: real) }
        write(".git", "gitdir: ../" + (real as NSString).lastPathComponent + "\n")
        write("1-x/task.md.sb-dbecb6a4-02CwLa", "half\n")
        write("1-x/task.md", "task, edited\n")

        try TrackerHistory.commit(root, message: "Edit")

        XCTAssertEqual(
            try String(contentsOfFile: real + "/info/saqlume-exclude", encoding: .utf8), TrackerHistory.excludes)
        XCTAssertEqual(committedFiles(), ["1-x/task.md"])
    }

    func testFallbackAuthorWithoutName() throws {
        _ = useHome()
        write("notes.md", "notes\n")

        try TrackerHistory.start(root)

        XCTAssertEqual(inspect(["log", "-1", "--format=%an <%ae>|%cn <%ce>"]),
                       "Saqlume <saqlume@localhost>|Saqlume <saqlume@localhost>")
    }

    func testUsersNameWhenGitHasBoth() throws {
        let home = useHome()
        write(".gitconfig", "[user]\n\tname = Ann\n\temail = ann@example.com\n", in: home)
        write("notes.md", "notes\n")

        try TrackerHistory.start(root)

        XCTAssertEqual(inspect(["log", "-1", "--format=%an <%ae>"]), "Ann <ann@example.com>")
    }

    func testOnlyANameIsNotEnough() throws {
        let home = useHome()
        write(".gitconfig", "[user]\n\tname = Ann\n", in: home)
        write("notes.md", "notes\n")

        try TrackerHistory.start(root)

        XCTAssertEqual(inspect(["log", "-1", "--format=%an <%ae>"]), "Saqlume <saqlume@localhost>")
    }

    /// The last value counts, as `git config user.name` gives it: a blank
    /// name set after a real one is no name. Keys are matched in any case.
    func testABlankLastNameIsNoName() throws {
        let home = useHome()
        write(".gitconfig", "[user]\n\tname = Ann\n\temail = ann@example.com\n\tname = \" \"\n", in: home)
        write("notes.md", "notes\n")
        try TrackerHistory.start(root)
        XCTAssertEqual(inspect(["log", "-1", "--format=%an <%ae>"]), "Saqlume <saqlume@localhost>")

        write(".gitconfig", "[User]\n\tName = Ann\n\tEmail = ann@example.com\n", in: home)
        write("notes.md", "again\n")
        try TrackerHistory.commit(root, message: "Edit notes")
        XCTAssertEqual(inspect(["log", "-1", "--format=%an <%ae>"]), "Ann <ann@example.com>")
    }

    /// An empty folder starts with a commit of nothing, and a commit after
    /// it with nothing new is no commit.
    func testAnEmptyFolderStartsWithACommit() throws {
        try TrackerHistory.start(root)
        let head = try XCTUnwrap(TrackerHistory.head(root))
        XCTAssertEqual(inspect(["ls-tree", "-r", "--name-only", "HEAD"]), "")

        XCTAssertEqual(try TrackerHistory.commit(root, message: "Nothing"), head)
        XCTAssertEqual(inspect(["rev-list", "--count", "HEAD"]), "1")
    }

    func testCommitFailureCarriesStderr() throws {
        write("notes.md", "notes\n")
        try TrackerHistory.start(root)
        write("notes.md", "changed\n")
        write(".git/index.lock", "")

        XCTAssertThrowsError(try TrackerHistory.commit(root, message: "Edit notes")) { error in
            guard case let .gitFailed(text) = error as? TrackerRefusal else {
                return XCTFail("not gitFailed: \(error)")
            }
            XCTAssertTrue(text.contains("index.lock"), text)
        }
        XCTAssertEqual(TrackerRefusal.gitFailed("x").routeFailureCode, "tracker_git_failed")
    }

    func testCommitWithNothingNewReturnsHead() throws {
        write("notes.md", "notes\n")
        try TrackerHistory.start(root)
        let head = try XCTUnwrap(TrackerHistory.head(root))

        XCTAssertEqual(try TrackerHistory.commit(root, message: "Nothing"), head)
        XCTAssertEqual(inspect(["rev-list", "--count", "HEAD"]), "1")
        // A `.DS_Store` alone is nothing new either.
        write(".DS_Store", "finder")
        XCTAssertEqual(try TrackerHistory.commit(root, message: "Nothing"), head)
    }

    func testHeadAndCommits() throws {
        XCTAssertNil(TrackerHistory.head(root))
        XCTAssertFalse(TrackerHistory.hasCommits(root))
        write("notes.md", "notes\n")
        try TrackerHistory.start(root)

        let head = try XCTUnwrap(TrackerHistory.head(root))
        XCTAssertEqual(head.count, 40)
        XCTAssertTrue(TrackerHistory.hasCommits(root))
        XCTAssertTrue(TrackerHistory.hasCommit(root, head))
        XCTAssertFalse(TrackerHistory.hasCommit(root, String(repeating: "0", count: 40)))
        let tree = inspect(["rev-parse", "HEAD^{tree}"])
        XCTAssertFalse(TrackerHistory.hasCommit(root, tree))
    }

    func testIsCleanSeesUntrackedAndIgnored() throws {
        write("1-x/task.md", "task\n")
        write(".gitignore", "*.log\n")
        try TrackerHistory.start(root)
        XCTAssertTrue(try TrackerHistory.isClean(root, path: "1-x"))

        write("1-x/note.txt", "untracked")
        XCTAssertFalse(try TrackerHistory.isClean(root, path: "1-x"))
        try fm.removeItem(atPath: root + "/1-x/note.txt")

        write("1-x/run.log", "ignored")
        XCTAssertFalse(try TrackerHistory.isClean(root, path: "1-x"))
        try fm.removeItem(atPath: root + "/1-x/run.log")

        write("1-x/task.md", "changed\n")
        XCTAssertFalse(try TrackerHistory.isClean(root, path: "1-x"))
        write("1-x/task.md", "task\n")

        write("1-x/.DS_Store", "finder")
        write("1-x/deep/.DS_Store", "finder")
        XCTAssertTrue(try TrackerHistory.isClean(root, path: "1-x"))
        // Another folder's changes are not this one's.
        write("2-y/task.md", "task\n")
        XCTAssertTrue(try TrackerHistory.isClean(root, path: "1-x"))
    }

    func testShowAndFileLog() throws {
        write("notes.md", "one\n")
        try TrackerHistory.start(root)
        let first = try XCTUnwrap(TrackerHistory.head(root))
        write("notes.md", "two\n")
        write("other.md", "other\n")
        let second = try TrackerHistory.commit(root, message: "Two")
        write("other.md", "changed\n")
        _ = try TrackerHistory.commit(root, message: "Other")

        XCTAssertEqual(TrackerHistory.show(root, revision: first, path: "notes.md"), Data("one\n".utf8))
        XCTAssertEqual(TrackerHistory.show(root, revision: "HEAD", path: "notes.md"), Data("two\n".utf8))
        XCTAssertNil(TrackerHistory.show(root, revision: first, path: "other.md"))
        XCTAssertEqual(TrackerHistory.fileLog(root, path: "notes.md"), [second, first])
        XCTAssertEqual(TrackerHistory.fileLog(root, path: "missing.md"), [])
    }

    func testRestoreBringsBackHeadAndDropsTheRest() throws {
        write("1-x/task.md", "task\n")
        write("notes.md", "notes\n")
        try TrackerHistory.start(root)
        try fm.removeItem(atPath: root + "/1-x")
        write("notes.md", "changed\n")
        write("2-y/task.md", "new\n")
        write("archive.jsonl", "row\n")

        try TrackerHistory.restore(root, paths: ["1-x", "notes.md", "2-y", "archive.jsonl"])

        XCTAssertEqual(read("1-x/task.md"), "task\n")
        XCTAssertEqual(read("notes.md"), "notes\n")
        XCTAssertFalse(fm.fileExists(atPath: root + "/2-y"))
        XCTAssertFalse(fm.fileExists(atPath: root + "/archive.jsonl"))
        XCTAssertTrue(try TrackerHistory.isClean(root, path: "."))
    }

    /// Finding 2 of `2026-12-01-tracker-archive-codex-review.md`: a folder
    /// comes back file by file. What is gone comes back from `HEAD`; what
    /// is there stays as it is, changed or new; a folder `HEAD` has not is
    /// left alone.
    func testRestoreMissingKeepsWhatIsThere() throws {
        write("1-x/task.md", "task\n")
        write("1-x/report.txt", "first\n")
        try TrackerHistory.start(root)
        try fm.removeItem(atPath: root + "/1-x/task.md")
        write("1-x/report.txt", "the owner's new words\n")
        write("1-x/new.txt", "never committed\n")
        write("2-y/task.md", "new\n")

        try TrackerHistory.restoreMissing(root, folder: "1-x")
        try TrackerHistory.restoreMissing(root, folder: "2-y")

        XCTAssertEqual(read("1-x/task.md"), "task\n")
        XCTAssertEqual(read("1-x/report.txt"), "the owner's new words\n")
        XCTAssertEqual(read("1-x/new.txt"), "never committed\n")
        XCTAssertEqual(read("2-y/task.md"), "new\n")
    }

    /// Round 2 of task 174's review, finding 10: a folder swapped for a
    /// link to elsewhere as the rollback puts its files. Nothing goes
    /// outside: the file goes into the folder it reached, the one after
    /// the swap is passed over.
    func testRestoreMissingNeverFollowsAFolderSwapped() throws {
        write("1-x/task.md", "task\n")
        write("1-x/notes/a.txt", "a\n")
        write("1-x/notes/b.txt", "b\n")
        try TrackerHistory.start(root)
        try fm.removeItem(atPath: root + "/1-x/notes/a.txt")
        try fm.removeItem(atPath: root + "/1-x/notes/b.txt")
        let outside = folder + "/outside"
        try fm.createDirectory(atPath: outside, withIntermediateDirectories: true)
        let notes = root + "/1-x/notes"
        TrackerHistory.restoringHook.withLock {
            $0 = { place in
                guard place.hasSuffix("/a.txt") else { return }
                rename(notes, notes + "-x")
                symlink(outside, notes)
            }
        }
        defer { TrackerHistory.restoringHook.withLock { $0 = nil } }

        try TrackerHistory.restoreMissing(root, folder: "1-x")

        XCTAssertEqual(try fm.contentsOfDirectory(atPath: outside), [])
        XCTAssertEqual(read("1-x/notes-x/a.txt"), "a\n")
    }

    /// Round 2, finding 4: on a volume that can neither rename only where
    /// nothing is nor link, the files come back by copies, whole, with
    /// their modes, and a link as a link.
    func testRestoreMissingCopiesWhereItCannotRename() throws {
        write("1-x/task.md", "task\n")
        write("1-x/run.sh", "echo\n")
        XCTAssertEqual(chmod(root + "/1-x/run.sh", 0o755), 0)
        try fm.createSymbolicLink(atPath: root + "/1-x/latest", withDestinationPath: "task.md")
        try TrackerHistory.start(root)
        try fm.removeItem(atPath: root + "/1-x")
        TrackerHistory.placingByCopy.withLock { $0 = true }
        defer { TrackerHistory.placingByCopy.withLock { $0 = false } }

        try TrackerHistory.restoreMissing(root, folder: "1-x")

        XCTAssertEqual(read("1-x/task.md"), "task\n")
        XCTAssertEqual(read("1-x/run.sh"), "echo\n")
        var info = stat()
        XCTAssertEqual(lstat(root + "/1-x/run.sh", &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o755)
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: root + "/1-x/latest"), "task.md")
    }

    /// Round 2, finding 4: a file the disk will not take is a failure, not
    /// a file passed over.
    func testRestoreMissingThrowsWhenAFileCannotGoBack() throws {
        write("1-x/task.md", "task\n")
        write("1-x/notes/a.txt", "a\n")
        try TrackerHistory.start(root)
        try fm.removeItem(atPath: root + "/1-x/notes/a.txt")
        XCTAssertEqual(chmod(root + "/1-x/notes", 0o555), 0)
        defer { chmod(root + "/1-x/notes", 0o755) }

        XCTAssertThrowsError(try TrackerHistory.restoreMissing(root, folder: "1-x"))
    }

    /// Round 3, finding 12: a folder the owner may pass through and write
    /// in, but not list, takes its file back.
    func testRestoreMissingPassesAFolderItCannotList() throws {
        write("1-x/task.md", "task\n")
        write("1-x/notes/a.txt", "a\n")
        try TrackerHistory.start(root)
        try fm.removeItem(atPath: root + "/1-x/notes/a.txt")
        XCTAssertEqual(chmod(root + "/1-x/notes", 0o300), 0)
        defer { chmod(root + "/1-x/notes", 0o755) }

        try TrackerHistory.restoreMissing(root, folder: "1-x")

        chmod(root + "/1-x/notes", 0o755)
        XCTAssertEqual(read("1-x/notes/a.txt"), "a\n")
    }

    /// Round 3, finding 13: git's folder that cannot be written does not
    /// keep the files from coming back: they are laid out elsewhere.
    func testRestoreMissingWorksWithGitsFolderReadOnly() throws {
        write("1-x/task.md", "task\n")
        write("1-x/a.txt", "a\n")
        try TrackerHistory.start(root)
        try fm.removeItem(atPath: root + "/1-x/a.txt")
        let git = TrackerHistory.gitFolder(root)
        XCTAssertEqual(chmod(git, 0o555), 0)
        defer { chmod(git, 0o755) }

        try TrackerHistory.restoreMissing(root, folder: "1-x")

        XCTAssertEqual(read("1-x/a.txt"), "a\n")
    }

    /// Round 4, finding 14: a folder `HEAD` has not, or a `HEAD` that does
    /// not read, makes no folder.
    func testRestoreMissingMakesNoFolderHeadHasNot() throws {
        XCTAssertThrowsError(try TrackerHistory.restoreMissing(root, folder: "absent"))
        XCTAssertFalse(fm.fileExists(atPath: root + "/absent"))
        write("1-x/task.md", "task\n")
        try TrackerHistory.start(root)

        try TrackerHistory.restoreMissing(root, folder: "absent")

        XCTAssertFalse(fm.fileExists(atPath: root + "/absent"))
    }

    /// Round 4, findings 9 and 13: copied in from another volume, a file
    /// keeps the mode it was laid out with, and a folder at a link's name
    /// is not removed for it.
    func testRestoreFromAnotherVolumeKeepsModeAndFolders() throws {
        write("archive.jsonl", "index\n")
        XCTAssertEqual(symlink("relative", root + "/entry"), 0)
        try TrackerHistory.start(root)
        XCTAssertEqual(unlink(root + "/entry"), 0)
        write("entry/draft", "mine\n")
        TrackerHistory.placingByCopy.withLock { $0 = true }
        defer { TrackerHistory.placingByCopy.withLock { $0 = false } }
        let prior = umask(0o077)
        defer { umask(prior) }

        try TrackerHistory.restore(root, paths: ["archive.jsonl"])
        XCTAssertThrowsError(try TrackerHistory.restore(root, paths: ["entry"]))

        var info = stat()
        XCTAssertEqual(stat(root + "/archive.jsonl", &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o600)
        XCTAssertEqual(read("archive.jsonl"), "index\n")
        XCTAssertEqual(read("entry/draft"), "mine\n")
    }

    /// Round 4, finding 17: a folder on the way made a link does not lead
    /// a file elsewhere.
    func testRestoreNeverFollowsAFolderSwappedForALink() throws {
        write("docs/archive.jsonl", "index\n")
        try TrackerHistory.start(root)
        let elsewhere = root + "-elsewhere"
        try fm.createDirectory(atPath: elsewhere, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: elsewhere) }
        try fm.removeItem(atPath: root + "/docs")
        XCTAssertEqual(symlink(elsewhere, root + "/docs"), 0)

        XCTAssertThrowsError(try TrackerHistory.restore(root, paths: ["docs/archive.jsonl"]))

        XCTAssertEqual(try fm.contentsOfDirectory(atPath: elsewhere), [])
    }

    func testGitIsFoundAgainAfterItGoes() throws {
        let real = try XCTUnwrap(TrackerHistory.git())
        let gone = folder + "/gone/git"
        TrackerHistory.foundGit.withLock { $0 = gone }

        XCTAssertEqual(TrackerHistory.git(), real)
        XCTAssertEqual(TrackerHistory.foundGit.withLock { $0 }, real)
    }

    /// `/usr/bin/git` is a shim that asks `xcrun` for git on every run,
    /// which costs more than git itself: the git it would run is run
    /// straight. Asked of the developer tools themselves, as `git()` takes
    /// git from Homebrew first, and the runner has one.
    func testTheShimIsNotRun() {
        XCTAssertNotEqual(TrackerHistory.developerGit(), "/usr/bin/git")
    }

    // MARK: Running

    /// A script run in place of git, doing `body`; git comes back after
    /// the case.
    private func standIn(_ body: String) throws {
        let path = folder + "/stand-in"
        try ("#!/bin/sh\n" + body + "\n").write(toFile: path, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        let locate = TrackerHistory.locate
        TrackerHistory.locate = { path }
        TrackerHistory.foundGit.withLock { $0 = nil }
        addTeardownBlock {
            TrackerHistory.locate = locate
            TrackerHistory.foundGit.withLock { $0 = nil }
        }
    }

    /// Both pipes are read at once and to their end: with stderr read
    /// after stdout, a git that filled stderr first would wait forever.
    /// The script itself writes both, and a watch of its own kills it after
    /// 30 s: a reading gone wrong fails here rather than hangs the run.
    /// The watch is waited for with stderr shut: a shell that sees its job
    /// end before it exits says «Terminated» on stderr (the mirror's CI,
    /// 2026-12-13).
    func testRunReadsBothPipesWholeWithTheExitStatus() throws {
        try standIn(
            """
            e=$(head -c 100000 /dev/zero | tr '\\0' e)
            o=$(head -c 100000 /dev/zero | tr '\\0' o)
            ( sleep 30; kill -9 $$ ) >/dev/null 2>&1 &
            watch=$!
            printf %s "$e" >&2
            printf %s "$o"
            { kill $watch && wait $watch; } 2>/dev/null
            exit 3
            """)

        let run = TrackerHistory.run(["status"], root: root)

        XCTAssertEqual(run.status, 3)
        XCTAssertEqual(run.output, Data(repeating: UInt8(ascii: "o"), count: 100_000))
        XCTAssertEqual(run.error, asciiRepeating("e", count: 100_000))
    }

    /// Git gets none of the helper's descriptors and none of the signals it
    /// ignores; a git a signal ends answers 128 and the signal's number.
    func testRunGivesGitNoDescriptorAndNoIgnoredSignal() throws {
        let opened = open("/dev/null", O_RDONLY)
        XCTAssertGreaterThanOrEqual(opened, 0)
        // Far above the ones `ls` opens for itself.
        let held = fcntl(opened, F_DUPFD, 200)
        close(opened)
        XCTAssertGreaterThanOrEqual(held, 200)
        defer { close(held) }
        let ignored = signal(SIGPIPE, SIG_IGN)
        defer { signal(SIGPIPE, ignored) }
        try standIn("ls /dev/fd\nkill -PIPE $$\necho survived")

        let run = TrackerHistory.run(["status"], root: root)

        XCTAssertEqual(run.status, 128 + SIGPIPE)
        let listed = String(decoding: run.output, as: UTF8.self).split(separator: "\n").map(String.init)
        XCTAssertTrue(listed.contains("2"), "\(listed)")
        XCTAssertFalse(listed.contains(String(held)), "\(listed)")
        XCTAssertFalse(listed.contains("survived"), "\(listed)")
    }

    /// Git leads a process group of its own, as `Process` put it: a signal
    /// to the helper's group, as launchd sends ending the helper, does not
    /// cut a commit short.
    func testRunGivesGitAGroupOfItsOwn() throws {
        try standIn("echo $$\nps -o pgid= -p $$")

        let run = TrackerHistory.run(["status"], root: root)

        XCTAssertEqual(run.status, 0, run.error)
        let said = String(decoding: run.output, as: UTF8.self).split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        XCTAssertEqual(said.count, 2, "\(said)")
        XCTAssertEqual(said.first, said.last, "\(said)")
    }

    func testNewRefusalCodes() {
        let codes: [(TrackerRefusal, String)] = [
            (.archived(3), "tracker_archived"),
            (.epicNotFinished(8, 2), "tracker_epic_not_finished"),
            (.inProjectGit, "tracker_in_project_git"),
            (.archiveBroken, "tracker_archive_broken"),
            (.numberUnknown, "tracker_number_unknown"),
            (.placeTaken("3-x"), "tracker_place_taken"),
            (.gitFailed("fatal"), "tracker_git_failed"),
            (.snapshotLost(3), "tracker_snapshot_lost"),
            (.answerTooLarge(3), "tracker_answer_too_large"),
        ]
        for (refusal, code) in codes {
            XCTAssertEqual(refusal.routeFailureCode, code)
            XCTAssertFalse(refusal.routeFailureMessage.isEmpty)
        }
        XCTAssertTrue(TrackerRefusal.gitFailed("fatal: bad").routeFailureMessage.contains("fatal: bad"))
    }
}

// Round 10 of the commit race review: taking `.DS_Store` out of a history.
extension TrackerHistoryTests {
    private func commitAFindersFile() throws {
        write("t", "original\n")
        try TrackerHistory.start(root)
        write(".DS_Store", "finder\n")
        _ = inspect(["add", "-f", "--", ".DS_Store"])
        _ = inspect(["-c", "user.name=T", "-c", "user.email=t@l", "commit", "-q", "-m", "Old build"])
        XCTAssertTrue(committedFiles().contains(".DS_Store"))
    }

    /// What another client stages as the files are taken out stays out of
    /// that commit, and staged.
    func testWhatIsStagedAsFindersFilesGoIsNotInTheirCommit() throws {
        try commitAFindersFile()
        write("owner.txt", "owner's staged bytes\n")
        let real = try XCTUnwrap(TrackerHistory.git())
        let shim = folder + "/git-shim"
        let script = """
        #!/bin/sh
        for arg do
          if [ "$arg" = rm ]; then
            env -u GIT_INDEX_FILE '\(real)' add -- owner.txt || exit 90
            break
          fi
        done
        exec '\(real)' "$@"
        """
        try script.write(toFile: shim, atomically: false, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shim)
        TrackerHistory.foundGit.withLock { $0 = shim }
        defer { TrackerHistory.foundGit.withLock { $0 = real } }
        TrackerHistory.untrackFinderFiles(root)
        XCTAssertEqual(inspect(["log", "-1", "--format=%s"]), TrackerHistory.untrackedFinderFiles)
        XCTAssertEqual(inspect(["diff-tree", "--no-commit-id", "--name-status", "-r", "HEAD"]), "D\t.DS_Store")
        XCTAssertEqual(inspect(["diff", "--cached", "--name-status"]), "A\towner.txt")
    }

    /// A commit that does not go leaves the index as it was, and the next
    /// start takes the files out in their own commit.
    func testFindersFilesWhoseCommitFailsGoAtTheNextStart() throws {
        try commitAFindersFile()
        let ref = inspect(["symbolic-ref", "HEAD"])
        write(".git/" + ref + ".lock", "")
        TrackerHistory.untrackFinderFiles(root)
        XCTAssertEqual(inspect(["log", "-1", "--format=%s"]), "Old build")
        XCTAssertEqual(inspect(["diff", "--cached", "--name-status"]), "")
        try fm.removeItem(atPath: root + "/.git/" + ref + ".lock")
        try TrackerHistory.start(root)
        write("t", "edit\n")
        try TrackerHistory.commit(root, message: "Edit")
        XCTAssertEqual(inspect(["log", "-2", "--format=%s"]), "Edit\n" + TrackerHistory.untrackedFinderFiles)
        XCTAssertEqual(inspect(["diff-tree", "--no-commit-id", "--name-status", "-r", "HEAD"]), "M\tt")
    }

    func testAFindersFileStagedBeforeTheHistoryIsNotInItsFirstCommit() throws {
        _ = inspect(["init", "-q"])
        write(".DS_Store", "finder\n")
        _ = inspect(["add", "-f", "--", ".DS_Store"])
        write("t", "first\n")
        try TrackerHistory.start(root)
        XCTAssertEqual(inspect(["rev-list", "--count", "HEAD"]), "1")
        XCTAssertEqual(committedFiles(), ["t"])
    }

    /// `gitdir:` is read as git reads it: a space ends the path's name.
    func testAGitFileNamingAFolderWithASpaceKeepsItsExcludesThere() throws {
        try TrackerHistory.start(root)
        let other = root + "-other"
        let named = other + " "
        try fm.moveItem(atPath: root + "/.git", toPath: named)
        write(".git", "gitdir: " + named + "\n")
        let unrelated = other + "/info/saqlume-exclude"
        write("info/saqlume-exclude", "other repository's rules\n", in: other)
        write("t", "edited\n")
        try TrackerHistory.commit(root, message: "Edit")
        XCTAssertEqual(inspect(["show", "HEAD:t"]), "edited")
        XCTAssertEqual(try String(contentsOfFile: unrelated, encoding: .utf8), "other repository's rules\n")
        XCTAssertNotNil(fm.contents(atPath: named + "/info/saqlume-exclude"))
    }
}

// Round 12 of the commit race review: the Finder writes its file all the
// time, and a run can be killed.
extension TrackerHistoryTests {
    /// A `.DS_Store` the Finder wrote again since its commit leaves the
    /// history and the index all the same.
    func testAFindersFileTheFinderWroteAgainLeavesTheHistory() throws {
        write("t", "original\n")
        try TrackerHistory.start(root)
        write(".DS_Store", "finder\n")
        _ = inspect(["add", "-f", "--", ".DS_Store"])
        _ = inspect(["-c", "user.name=T", "-c", "user.email=t@l", "commit", "-q", "-m", "Old build"])
        write(".DS_Store", "finder, written again\n")

        TrackerHistory.untrackFinderFiles(root)
        write("t", "edit\n")
        try TrackerHistory.commit(root, message: "Edit")

        XCTAssertEqual(committedFiles(), ["t"])
        XCTAssertEqual(read(".DS_Store"), "finder, written again\n")
    }

    /// One staged before the history began and written again stays out of
    /// its first commit.
    func testAFindersFileStagedAndWrittenAgainIsNotInTheFirstCommit() throws {
        _ = inspect(["init", "-q"])
        write(".DS_Store", "finder\n")
        _ = inspect(["add", "-f", "--", ".DS_Store"])
        write(".DS_Store", "finder, written again\n")
        write("t", "first\n")
        try TrackerHistory.start(root)
        XCTAssertEqual(committedFiles(), ["t"])
    }

    /// A lock a killed run left beside the desk's own index does not stop
    /// the files from leaving.
    func testALockAKilledRunLeftDoesNotStopTheFindersFilesLeaving() throws {
        write("t", "original\n")
        try TrackerHistory.start(root)
        write(".DS_Store", "finder\n")
        _ = inspect(["add", "-f", "--", ".DS_Store"])
        _ = inspect(["-c", "user.name=T", "-c", "user.email=t@l", "commit", "-q", "-m", "Old build"])
        write(".git/saqlume-untrack-index.lock", "")

        TrackerHistory.untrackFinderFiles(root)

        XCTAssertEqual(inspect(["log", "-1", "--format=%s"]), TrackerHistory.untrackedFinderFiles)
        XCTAssertEqual(committedFiles(), ["t"])
    }
}

// Round 13 of the commit race review.
extension TrackerHistoryTests {
    private func shimGit(_ body: String) throws -> String {
        let real = try XCTUnwrap(TrackerHistory.git())
        let shim = folder + "/git-shim"
        try ("#!/bin/sh\n" + body + "\nexec '\(real)' \"$@\"\n").write(toFile: shim, atomically: false, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shim)
        TrackerHistory.foundGit.withLock { $0 = shim }
        return real
    }

    /// The index failing to let go of the files after `HEAD` did, all
    /// through the untracking, leaves them for the next commit to let go
    /// of, not to take back.
    func testFindersFilesTheIndexKeptOnceAreNotTakenBack() throws {
        write("t", "original\n")
        try TrackerHistory.start(root)
        write(".DS_Store", "finder\n")
        _ = inspect(["add", "-f", "--", ".DS_Store"])
        _ = inspect(["-c", "user.name=T", "-c", "user.email=t@l", "commit", "-q", "-m", "Old build"])
        let failing = folder + "/failing"
        fm.createFile(atPath: failing, contents: nil)
        let real = try shimGit("""
            if [ -z "$GIT_INDEX_FILE" ] && [ -e '\(failing)' ]; then
              for arg do
                if [ "$arg" = rm ]; then exit 1; fi
              done
            fi
            """)
        defer { TrackerHistory.foundGit.withLock { $0 = real } }

        TrackerHistory.untrackFinderFiles(root)
        XCTAssertEqual(inspect(["log", "-1", "--format=%s"]), TrackerHistory.untrackedFinderFiles)
        XCTAssertEqual(inspect(["ls-files", "--", ".DS_Store"]), ".DS_Store")
        try fm.removeItem(atPath: failing)
        write("t", "edit\n")
        try TrackerHistory.commit(root, message: "Edit")

        XCTAssertEqual(committedFiles(), ["t"])
    }

    /// A committed `.DS_Store` that is a folder in the index now keeps no
    /// other from leaving it.
    func testAFindersFileTheIndexHoldsAsAFolderKeepsNoOtherBack() throws {
        write("t", "original\n")
        try TrackerHistory.start(root)
        write("a/.DS_Store", "finder\n")
        write("b/.DS_Store", "finder\n")
        _ = inspect(["add", "-f", "--", "a/.DS_Store", "b/.DS_Store"])
        _ = inspect(["-c", "user.name=T", "-c", "user.email=t@l", "commit", "-q", "-m", "Old build"])
        try fm.removeItem(atPath: root + "/a/.DS_Store")
        write("a/.DS_Store/kept.txt", "kept\n")
        _ = inspect(["add", "-A", "--", "a"])

        TrackerHistory.untrackFinderFiles(root)
        write("t", "edit\n")
        try TrackerHistory.commit(root, message: "Edit")

        XCTAssertEqual(committedFiles(), ["a/.DS_Store/kept.txt", "t"])
    }

    /// The Finder's file in another case staged before the history began
    /// stays out of its first commit.
    func testAFindersFileInAnotherCaseStagedBeforeTheHistoryIsNotInIt() throws {
        _ = inspect(["init", "-q"])
        write(".ds_store", "finder\n")
        _ = inspect(["add", "-f", "--", ".ds_store"])
        write("t", "first\n")
        try TrackerHistory.start(root)
        XCTAssertEqual(committedFiles(), ["t"])
    }
}

// Round 14 of the commit race review.
extension TrackerHistoryTests {
    /// The index lets go of each committed `.DS_Store` on its own: one that
    /// is a folder in the index now keeps no other, even when the index
    /// cannot be asked again.
    func testEachFindersFileLeavesTheIndexOnItsOwn() throws {
        write("t", "original\n")
        try TrackerHistory.start(root)
        write("a/.DS_Store", "finder\n")
        write("b/.DS_Store", "finder\n")
        _ = inspect(["add", "-f", "--", "a/.DS_Store", "b/.DS_Store"])
        _ = inspect(["-c", "user.name=T", "-c", "user.email=t@l", "commit", "-q", "-m", "Old build"])
        try fm.removeItem(atPath: root + "/a/.DS_Store")
        write("a/.DS_Store/kept.txt", "kept\n")
        _ = inspect(["add", "-A", "--", "a"])
        let real = try shimGit("""
            for arg do
              if [ "$arg" = ':(glob,icase)**/.DS_Store' ]; then exit 1; fi
            done
            """)
        defer { TrackerHistory.foundGit.withLock { $0 = real } }

        TrackerHistory.untrackFinderFiles(root)

        XCTAssertEqual(inspect(["log", "-1", "--format=%s"]), TrackerHistory.untrackedFinderFiles)
        XCTAssertEqual(inspect(["ls-files"]), "a/.DS_Store/kept.txt\nt")
    }

    /// A `HEAD` git could not read is no history without a commit: the
    /// `.DS_Store` it holds stays out of another change's commit.
    func testAHeadGitCouldNotReadKeepsTheFindersFilesOutOfACommit() throws {
        write("t", "original\n")
        try TrackerHistory.start(root)
        write(".DS_Store", "finder\n")
        _ = inspect(["add", "-f", "--", ".DS_Store"])
        _ = inspect(["-c", "user.name=T", "-c", "user.email=t@l", "commit", "-q", "-m", "Old build"])
        let once = folder + "/refused"
        let real = try shimGit("""
            if [ ! -e '\(once)' ]; then
              for arg do
                if [ "$arg" = rev-parse ]; then touch '\(once)'; exit 1; fi
              done
            fi
            """)
        defer { TrackerHistory.foundGit.withLock { $0 = real } }

        write("t", "edit\n")
        try TrackerHistory.commit(root, message: "Edit")

        XCTAssertTrue(fm.fileExists(atPath: once))
        XCTAssertEqual(inspect(["diff-tree", "--no-commit-id", "--name-status", "-r", "HEAD"]), "M\tt")
    }
}

// Task 175: the AppleDouble files macOS writes beside each file on a
// volume without extended attributes (exFAT, FAT) stay out of the history,
// as `.DS_Store` does.

/// What an AppleDouble file macOS writes starts with: its magic number
/// (`00 05 16 07`), its version (`00 02 00 00`), 16 bytes of filler and no
/// entries. Every character is ASCII, so the text is these bytes.
let appleDoubleText = "\u{0}\u{5}\u{16}\u{7}\u{0}\u{2}\u{0}\u{0}" + String(repeating: "\u{0}", count: 18)
extension TrackerHistoryTests {
    /// `._task.md`, `._2-two` and `._.git` are left out of every commit, a
    /// staged one too; a folder by that shape is the tracker's.
    func testAppleDoubleFilesStayOutOfTheHistory() throws {
        write("2-two/task.md", "task\n")
        write("2-two/._task.md", appleDoubleText)
        write("._2-two", appleDoubleText)
        write("._.git", appleDoubleText)
        write("._kept/task.md", "a folder by the shape\n")
        XCTAssertEqual(inspect(["init", "-q"]), "")
        write("._staged", appleDoubleText)
        _ = inspect(["add", "-f", "--", "._staged"])

        try TrackerHistory.start(root)
        XCTAssertEqual(committedFiles(), ["._kept/task.md", "2-two/task.md"])

        write("2-two/assets/._img.png", appleDoubleText)
        write("2-two/task.md", "task, edited\n")
        try TrackerHistory.commit(root, message: "Edit")

        XCTAssertEqual(committedFiles(), ["._kept/task.md", "2-two/task.md"])
        XCTAssertEqual(inspect(["ls-files"]), "._kept/task.md\n2-two/task.md")
        XCTAssertEqual(read("2-two/._task.md"), appleDoubleText)
    }

    /// AppleDouble files an older build committed are taken out of the
    /// history at the next start, alone in a commit, and stay on the disk.
    func testTrackedAppleDoubleFilesAreUntrackedAtStart() throws {
        write("1-x/task.md", "task\n")
        try TrackerHistory.start(root)
        for file in ["._x", "._1-x", "1-x/._task.md", "._.git"] {
            write(file, appleDoubleText)
            _ = inspect(["add", "-f", "--", file])
        }
        _ = inspect(["-c", "user.name=T", "-c", "user.email=t@l", "commit", "-q", "-m", "Old build"])
        let before = inspect(["rev-parse", "HEAD"])

        try TrackerHistory.start(root)
        try TrackerHistory.start(root)

        XCTAssertEqual(committedFiles(), ["1-x/task.md"])
        XCTAssertEqual(inspect(["ls-files"]), "1-x/task.md")
        XCTAssertEqual(inspect(["log", "-1", "--format=%s"]), TrackerHistory.untrackedFinderFiles)
        XCTAssertEqual(inspect(["rev-parse", "HEAD~1"]), before)
        XCTAssertEqual(read("._x"), appleDoubleText)
        XCTAssertEqual(read("1-x/._task.md"), appleDoubleText)
    }
}

// Round 1 of the review of task 175.
extension TrackerHistoryTests {
    /// A name by the AppleDouble shape is the Finder's file only when the
    /// file is one: its header, or empty. Text by that name, a link to an
    /// AppleDouble file and a folder are the task's; one gone from the
    /// disk counts as the Finder's, as a gone `.DS_Store` does.
    func testOnlyARealAppleDoubleFileIsTheFinders() throws {
        write("._task.md", appleDoubleText)
        write("._empty", "")
        write("._work.txt", "ordinary text\n")
        write("._short", "\u{0}\u{5}")
        write("._folder/kept.txt", "kept\n")
        try fm.createSymbolicLink(atPath: root + "/._link", withDestinationPath: "._task.md")

        XCTAssertTrue(TrackerHistory.isFinderFile(root + "/._task.md"))
        XCTAssertTrue(TrackerHistory.isFinderFile(root + "/._empty"))
        XCTAssertTrue(TrackerHistory.isFinderFile(root + "/._gone"))
        XCTAssertFalse(TrackerHistory.isFinderFile(root + "/._work.txt"))
        XCTAssertFalse(TrackerHistory.isFinderFile(root + "/._short"))
        XCTAssertFalse(TrackerHistory.isFinderFile(root + "/._folder"))
        XCTAssertFalse(TrackerHistory.isFinderFile(root + "/._link"))
        // `.DS_Store` is the Finder's whatever it holds.
        write(".DS_Store", "anything\n")
        XCTAssertTrue(TrackerHistory.isFinderFile(root + "/.DS_Store"))
    }
}
