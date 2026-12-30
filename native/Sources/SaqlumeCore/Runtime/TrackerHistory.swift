import Foundation
#if canImport(os)
import os
#endif

/// What one run of git left: its exit status (128 and the signal's number
/// for one a signal ended), what it wrote to stdout (bytes: `show` passes
/// files through it) and to stderr.
struct TrackerGitRun: Sendable {
    let status: Int32
    let output: Data
    let error: String
}

/// The history of a tracker in a git repository of its own, inside the
/// project's `.saqlume/` folder: every change of the tracker is committed there, the
/// project's own git untouched (the owner's word of 2026-11-20: «при
/// создании где-то предлагать сразу для трекера сделать свой git», and «git
/// внутри .tracker»). Since task 616 it is of the whole `.saqlume/`.
///
/// Git runs one way, through `run`: none of the process's `GIT_*`
/// variables, the repository named outright, and none of the user's hooks,
/// signing, global excludes, line-ending conversions or attributes files,
/// so what is committed, and whether, does not depend on how the user set
/// git up. Only the Finder's files (`.DS_Store` and the AppleDouble `._*`)
/// and the file of an atomic write (`atomicWriteFiles`) are left out, by
/// the history's own excludes file (`excludesFile`); the repository's
/// `info/exclude` is the owner's. A snapshot is laid out from the objects
/// themselves (`unpack`), which no attribute reaches.
///
/// The desk commits on its actor, a change or an edit made outside it found
/// by a scan, so each commit holds what it says alone; every run of git in
/// the process still goes one at a time on a queue of its own.
enum TrackerHistory {
    private static let queue = DispatchQueue(label: "saqlume.tracker-history")

    /// The Finder's file, which the history leaves out.
    static let excluded = ".DS_Store"

    /// The AppleDouble files macOS writes beside a file or a folder on a
    /// volume without extended attributes (exFAT, FAT, a share): `._task.md`
    /// for `task.md`, `._.git` for `.git`. The history leaves them out as
    /// it does `.DS_Store`, and calls them the Finder's files too: `add -A`
    /// took them, a snapshot held them, and a reopen laid them out as
    /// files of the task's (task 175). No letter in it: git reads it alike
    /// whether or not it tells case.
    static let appleDoubleFiles = "._*"

    /// `excluded` in an excludes file's words, in any case, as git reads
    /// it whether or not it tells case (`core.ignorecase`): `isFinderFile`
    /// tells no case either (round 12, finding 3).
    static let finderFiles = ".[dD][sS]_[sS][tT][oO][rR][eE]"

    /// Whether `name` is the Finder's file's, by the name alone, as git's
    /// excludes read it: an AppleDouble name (`isAppleDoubleName`), or
    /// `.DS_Store` in any case of its ASCII letters and only those:
    /// Foundation's case folding takes `ſ` for `s`, which git's `[sS]`
    /// does not (round 13, finding 1). Whether a file on disk by an
    /// AppleDouble name is one says `isFinderFile` (`isFinderEntry`).
    static func isFinderName(_ name: String) -> Bool {
        if isAppleDoubleName(name) { return true }
        let bytes = Array(name.utf8)
        let wanted = Array(excluded.lowercased().utf8)
        guard bytes.count == wanted.count else { return false }
        // Typed a step at a time: as one expression of literals, CI's
        // compiler gave up on it ("unable to type-check … in reasonable time").
        return zip(bytes, wanted).allSatisfy { (byte: UInt8, letter: UInt8) -> Bool in
            let upper: Bool = byte >= 0x41 && byte <= 0x5A
            let folded: UInt8 = upper ? byte &+ 0x20 : byte
            return folded == letter
        }
    }

    /// Whether `name` has the AppleDouble shape: `._`, then anything, what
    /// `appleDoubleFiles` matches.
    static func isAppleDoubleName(_ name: String) -> Bool {
        name.utf8.starts(with: [0x2E, 0x5F])
    }

    /// Whether `path` (absolute) is the Finder's file: a Finder's name
    /// (`isFinderName`) and no folder, and by an AppleDouble name an
    /// AppleDouble file (`isAppleDoubleFile`). A folder by that name, a
    /// repository of its own among them, is a task's own, which the history
    /// takes and the archive counts (round 11); so is a file or a link by
    /// an AppleDouble name that is no AppleDouble file: git leaves it out
    /// by its name, and the archive, counting it, holds the task rather
    /// than drop it (review of task 175, round 1, finding 1). One gone from
    /// the disk counts as the Finder's.
    static func isFinderFile(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        guard isFinderName(name) else { return false }
        var info = stat()
        guard lstat(path, &info) == 0 else { return true }
        guard info.st_mode & S_IFMT != S_IFDIR else { return false }
        return !isAppleDoubleName(name) || isAppleDoubleFile(AT_FDCWD, path)
    }

    /// As `isFinderFile`, for `name`, no folder, in the folder open at
    /// `directory`: what the archive deletes as it takes a folder apart.
    static func isFinderEntry(_ directory: Int32, _ name: String) -> Bool {
        guard isFinderName(name) else { return false }
        return !isAppleDoubleName(name) || isAppleDoubleFile(directory, name)
    }

    /// Whether `name` in the folder open at `directory` (or a path with
    /// `AT_FDCWD`) is an AppleDouble file: a regular file that starts with
    /// the format's magic number, `00 05 16 07`, or is empty, as macOS
    /// makes one before it writes it. Opened without following a link: a
    /// link is none. One that cannot be opened or read is none.
    static func isAppleDoubleFile(_ directory: Int32, _ name: String) -> Bool {
        let file = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { return false }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return false }
        var magic = [UInt8](repeating: 0, count: 4)
        var got = 0
        while got < magic.count {
            let read = magic.withUnsafeMutableBytes { Libc.read(file, $0.baseAddress! + got, $0.count - got) }
            if read < 0, errno == EINTR { continue }
            guard read >= 0 else { return false }
            if read == 0 { break }
            got += read
        }
        return got == 0 || (got == magic.count && magic == [0x00, 0x05, 0x16, 0x07])
    }

    /// The file Foundation's atomic write puts beside one before it renames
    /// it over it, in an excludes file's words: the shape
    /// `isAtomicWriteName` says, in any case, as git reads it whether or
    /// not it tells case (`core.ignorecase`). A commit in that moment took
    /// it into the history, or failed on it (`unable to stat`) and refused
    /// another's change: 27 of 60 commits failed and 8 took it against a
    /// writer saving all the time, none with the line
    /// (`2026-12-06-atomic-write-review-report.md`, finding 2).
    static let atomicWriteFiles =
        "*.[sS][bB]-" + String(repeating: "[0-9a-fA-F]", count: 8) + "-"
        + String(repeating: "[A-Za-z0-9]", count: 6)

    /// What the history's own excludes file holds (`excludesFile`), in its
    /// order: a later line overrides an earlier one. A folder by the
    /// atomic write's shape is taken all the same: a task's folder named so
    /// would leave the history whole (codex review 2026-12-06, round 2,
    /// finding 3). So is a folder by a Finder's name (`isFinderFile`). A
    /// refused item's file the desk took aside is not left out: one that
    /// cannot go back holds another's bytes, which the history keeps and
    /// an archiving takes (round 20, finding 1).
    static let excludes = [
        finderFiles, "!" + finderFiles + "/", appleDoubleFiles, "!" + appleDoubleFiles + "/", atomicWriteFiles,
        "!" + atomicWriteFiles + "/",
    ].map { $0 + "\n" }.joined()

    /// The history's own excludes file, which every run names as
    /// `core.excludesFile`: written whole by the app alone, so that no line
    /// of it is ever half there or out of order, and the owner's
    /// `info/exclude`, which comes before it, is never touched (codex review
    /// 2026-12-06, round 5, findings 6 and 7).
    static func excludesFile(_ root: HistoryRoot) -> String {
        gitFolder(root) + "/info/saqlume-exclude"
    }

    /// The history's git folder: `.git`, or the folder a `.git` file names
    /// (`gitdir: <path>`, relative to `root` or not), which git reads as
    /// well (round 6, finding 5).
    static func gitFolder(_ root: HistoryRoot) -> String {
        let dotGit = root.path + "/.git"
        var isFolder: ObjCBool = false
        guard
            FileManager.default.fileExists(atPath: dotGit, isDirectory: &isFolder), !isFolder.boolValue,
            let text = try? String(contentsOfFile: dotGit, encoding: .utf8), text.hasPrefix("gitdir: ")
        else { return dotGit }
        // As git reads it: the rest of the file, its line ends dropped and
        // nothing else (a space is the path's; round 10, finding 4).
        var named = Substring(text.dropFirst("gitdir: ".count))
        while let last = named.unicodeScalars.last, last == "\n" || last == "\r" {
            named = named.dropLast()
        }
        guard !named.isEmpty else { return dotGit }
        return named.hasPrefix("/") ? String(named) : root.path + "/" + named
    }

    /// Whether [name] has the shape of an atomic write's file, in any case
    /// as the line in `excludes` has it: what git leaves out, the scan
    /// leaves out too (round 2, finding 2; round 3, finding 3). Git ignores
    /// such a file, so the archive takes no folder that holds one: it is a
    /// save going on (`isClean`, `holdsIgnored`).
    static func isAtomicWriteName(_ name: String) -> Bool {
        // Cases spelt out as the line spells them: `.caseInsensitive`
        // matches `ſ` for `s` too (round 6, finding 4).
        name.range(of: #"\.[sS][bB]-[0-9a-fA-F]{8}-[A-Za-z0-9]{6}$"#, options: .regularExpression) != nil
    }

    /// The environment git runs with, before the `GIT_*` variables are taken
    /// out. A test replaces it to give git a home of its own.
    static var environment: @Sendable () -> [String: String] {
        get { environmentSource.withLock { $0.read } }
        set { environmentSource.withLock { $0 = EnvironmentSource(read: newValue) } }
    }

    /// The closure in a struct: a lock that holds a bare function hands it
    /// to `withLock` as `inout` and stores it back wrapped in two more
    /// thunks on every read, until a long-lived process runs out of stack.
    private struct EnvironmentSource: Sendable {
        let read: @Sendable () -> [String: String]
    }

    private static let environmentSource = OSAllocatedUnfairLock(
        initialState: EnvironmentSource(read: { ProcessInfo.processInfo.environment }))

    // MARK: Finding git

    /// The git to run, or nil when there is none. `/usr/bin/git` is a shim
    /// that, without the developer tools, asks to install them: from a
    /// helper that would be a dialog on every change, so it is taken only
    /// when `xcode-select` says the tools are there. With them, the git of
    /// the folder it names is run straight: the shim asks `xcrun` for it on
    /// every run, and that cost three times what git itself did (13 ms
    /// against 4, 2026-12-03). A git found once is asked for again when its
    /// file is gone.
    static func git() -> String? {
        if let found = foundGit.withLock({ $0 }),
            FileManager.default.isExecutableFile(atPath: found)
        {
            return found
        }
        let found = locate()
        foundGit.withLock { $0 = found }
        return found
    }

    /// The git `git()` found last; internal for the tests.
    static let foundGit = OSAllocatedUnfairLock<String?>(initialState: nil)

    /// How `git()` looks for a git it has not found yet. A test replaces it
    /// to play a Mac without git.
    static var locate: @Sendable () -> String? {
        get { locateSource.withLock { $0 } }
        set { locateSource.withLock { $0 = newValue } }
    }

    private static let locateSource = OSAllocatedUnfairLock<@Sendable () -> String?>(
        initialState: { findGit() })

    private static func findGit() -> String? {
        #if os(macOS)
        for path in ["/opt/homebrew/bin/git", "/usr/local/bin/git"]
        where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return developerGit()
        #else
        // Linux has no shim that asks for tools: the first git on the PATH,
        // then the system's.
        let folders = (environment()["PATH"] ?? "").split(separator: ":").map(String.init)
        for folder in folders + ["/usr/bin"] where folder.hasPrefix("/") {
            let path = folder + "/git"
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        return nil
        #endif
    }

    /// The git of the developer tools `xcode-select` names, the shim only
    /// when their folder has none, or nil without the tools. Internal for
    /// the tests: on a Mac with git from Homebrew `git()` never gets here.
    static func developerGit() -> String? {
        let tools = launch("/usr/bin/xcode-select", ["-p"], folder: "/", environment: cleanEnvironment())
        guard tools.status == 0, FileManager.default.isExecutableFile(atPath: "/usr/bin/git") else {
            return nil
        }
        let developer = text(tools)
        let own = developer + "/usr/bin/git"
        if developer.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: own) {
            return own
        }
        return "/usr/bin/git"
    }

    // MARK: Running git

    /// Runs git on the repository of the tracker folder `root`, after the
    /// runs asked for before it. Without a git the status is -1.
    static func run(_ arguments: [String], root: HistoryRoot) -> TrackerGitRun {
        queue.sync { runNow(arguments, root: root) }
    }

    /// How many runs of git each tracker folder had; internal for the
    /// tests, which count runs where time would depend on how busy the Mac
    /// is.
    static let runs = OSAllocatedUnfairLock<[HistoryRoot: Int]>(initialState: [:])

    /// `run` for the one already on `queue`.
    private static func runNow(
        _ arguments: [String], root: HistoryRoot, index: String? = nil, input: String = "/dev/null"
    ) -> TrackerGitRun {
        runs.withLock { $0[root, default: 0] += 1 }
        guard let git = git() else { return TrackerGitRun(status: -1, output: Data(), error: "no git") }
        var environment = historyEnvironment()
        if let index { environment["GIT_INDEX_FILE"] = index }
        return launch(git, fixed(root) + arguments, folder: root.path, environment: environment, input: input)
    }

    /// What every run on a tracker's repository begins with: the repository
    /// named outright, and none of the user's hooks, signing, global
    /// excludes, line-ending conversions or attributes, so that a file is
    /// committed byte for byte as it lies (codex review 2026-12-01, finding
    /// 10). The excludes are the history's own (`excludesFile`).
    private static func fixed(_ root: HistoryRoot) -> [String] {
        [
            "--git-dir=\(root.path)/.git", "--work-tree=\(root.path)", "--no-optional-locks",
            "-c", "core.hooksPath=/dev/null", "-c", "commit.gpgsign=false",
            "-c", "core.excludesFile=\(excludesFile(root))",
            "-c", "core.autocrlf=false", "-c", "core.eol=lf", "-c", "core.attributesFile=/dev/null",
        ]
    }

    /// `cleanEnvironment`, without the system's attributes file either.
    private static func historyEnvironment() -> [String: String] {
        var environment = cleanEnvironment()
        environment["GIT_ATTR_NOSYSTEM"] = "1"
        return environment
    }

    /// Whether the project's own git tracks files in its `.saqlume`: plain
    /// git in the project's folder, with the environment of the tracker's
    /// runs and no repository named. A gitlink (mode 160000), which a
    /// project's `git add -A` makes of the tracker's own repository, tracks
    /// no file. A project outside git, or no git at all, tracks nothing.
    static func isTrackedByProject(_ project: String) -> Bool {
        guard let git = git() else { return false }
        let run = queue.sync {
            launch(
                git, ["--no-optional-locks", "ls-files", "-s", "--", SaqlumeFolder.name],
                folder: project, environment: cleanEnvironment())
        }
        guard run.status == 0 else { return false }
        return String(decoding: run.output, as: UTF8.self)
            .split(separator: "\n")
            .contains { !$0.hasPrefix("160000 ") }
    }

    /// Runs git in a folder of the project, not on the tracker's history:
    /// plain git with the environment of the tracker's runs, no repository
    /// named, no optional locks, killed past `seconds`. Not on the
    /// history's queue: a slow project waits for nobody's commit. Without
    /// a git the status is -1. [extra] goes into its environment over the
    /// clean one, and [input] is the file it reads as its stdin (task 452:
    /// objects kept beside the project's, an index of its own).
    static func runInFolder(
        _ arguments: [String], folder: String, seconds: TimeInterval, extra: [String: String] = [:],
        input: String = "/dev/null"
    ) -> TrackerGitRun {
        guard let git = git() else { return TrackerGitRun(status: -1, output: Data(), error: "no git") }
        return launch(
            git, ["--no-optional-locks"] + arguments, folder: folder,
            environment: cleanEnvironment().merging(extra) { $1 }, input: input,
            deadline: Date().addingTimeInterval(seconds))
    }

    private static func cleanEnvironment() -> [String: String] {
        environment().filter { !$0.key.hasPrefix("GIT_") }
    }

    /// Runs `tool` in `folder`, reads both of its pipes to their end and
    /// reaps it. The child gets stdin from `/dev/null`, none of this
    /// process's other descriptors, an empty signal mask, every signal at
    /// its default and a process group of its own, as `Process` gave it:
    /// a signal to the helper's group, as launchd sends ending the helper,
    /// does not cut a commit short.
    ///
    /// Spawned straight rather than through `Process`: with two pipes, one
    /// read on a thread of its own, `Process` cost a run of git 30 to 80 ms
    /// on a busy Mac and this costs 8 (2026-12-03), and the tracker runs
    /// git several times a change. Its own tests, about fifty runs a case,
    /// had grown to 35 of the CI runner's 45 minutes.
    private static func launch(
        _ tool: String, _ arguments: [String], folder: String, environment: [String: String],
        input: String = "/dev/null", deadline: Date? = nil
    ) -> TrackerGitRun {
        let failed = TrackerGitRun(status: -1, output: Data(), error: "\(tool) could not start")
        var output: [Int32] = [-1, -1]
        var errors: [Int32] = [-1, -1]
        defer {
            for descriptor in output + errors where descriptor >= 0 { close(descriptor) }
        }
        guard pipe(&output) == 0, pipe(&errors) == 0 else { return failed }
        // None of the four in a child another thread spawns meanwhile: a
        // write end left open there would keep the reading below from its
        // end until that child exits.
        for descriptor in output + errors { _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC) }

        let pid = SpawnedProcess.spawn(
            tool, arguments, folder: folder, environment: environment, input: input,
            output: output[1], errors: errors[1])
        // Only the child writes now: its end is how the reading ends.
        close(output[1])
        close(errors[1])
        output[1] = -1
        errors[1] = -1
        guard let pid else { return failed }

        // Both pipes at once: a git filling one while the other is read to
        // its end would wait forever.
        var said = [Data(), Data()]
        var polled = [output[0], errors[0]].map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        var outstayed = false
        reading: while polled.contains(where: { $0.fd >= 0 }) {
            var wait: Int32 = -1
            if let deadline {
                let left = deadline.timeIntervalSinceNow
                wait = left > 0 ? Int32(min(left * 1000, Double(Int32.max)).rounded(.up)) : 0
            }
            let ready = poll(&polled, nfds_t(polled.count), wait)
            if ready < 0 {
                if errno == EINTR { continue }
                break reading
            }
            if ready == 0 {
                // Past the deadline: the child is killed, then reaped below.
                outstayed = true
                kill(pid, SIGKILL)
                break reading
            }
            for index in polled.indices where polled[index].fd >= 0 && polled[index].revents != 0 {
                let got = buffer.withUnsafeMutableBytes { read(polled[index].fd, $0.baseAddress, $0.count) }
                if got > 0 {
                    said[index].append(contentsOf: buffer[0..<got])
                } else if got == 0 || errno != EINTR {
                    polled[index].fd = -1
                }
            }
        }
        // Closed before the wait: a git still writing, if the reading broke
        // off, ends on the pipe rather than waiting for it.
        close(output[0])
        close(errors[0])
        output[0] = -1
        errors[0] = -1
        // Killed by a signal is 128 and its number, as a shell says it:
        // never 0, nor the 1 that some runs read as an answer.
        guard let code = SpawnedProcess.wait(pid) else { return failed }
        if outstayed {
            return TrackerGitRun(status: -1, output: Data(), error: "\(tool) outstayed its time")
        }
        let error = String(decoding: said[1], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return TrackerGitRun(status: code, output: said[0], error: error)
    }

    private static func text(_ run: TrackerGitRun) -> String {
        String(decoding: run.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What git said when it refused: stderr, or stdout when stderr is
    /// empty (`commit` tells why on stdout).
    private static func refusal(_ run: TrackerGitRun, _ what: String) -> TrackerRefusal {
        let said = run.error.isEmpty ? text(run) : run.error
        return .gitFailed(said.isEmpty ? "git \(what) failed with status \(run.status)" : said)
    }

    // MARK: Writing

    /// Starts the history of `root`: a repository there, its own excludes
    /// written (`excludesFile`), and a first commit of everything in it. A history with a
    /// commit already is not started again.
    static func start(_ root: HistoryRoot) throws {
        guard git() != nil else { throw TrackerRefusal.noGit }
        try queue.sync {
            let started = runNow(["init", "-q"], root: root)
            guard started.status == 0 else { throw refusal(started, "init") }
            try excludeFiles(root)
            // Before the first commit too: one staged before the history
            // began would go into it (round 10).
            untrackFinderFilesNow(root)
            guard headNow(root) == nil else { return }
            _ = try commitNow(root, message: "Start the tracker's history")
        }
    }

    /// As `untrackFinderFilesNow`, on the queue: the desk asks it at its
    /// first preparation of a history started already.
    static func untrackFinderFiles(_ root: HistoryRoot) {
        guard git() != nil else { return }
        queue.sync { untrackFinderFilesNow(root) }
    }

    /// What the commit that stops tracking the Finder's files says.
    static let untrackedFinderFiles = "Stop tracking .DS_Store and ._* files"

    /// Takes the Finder's files (`isFinderName`) a commit took before the
    /// history left them out (`.DS_Store`: builds of 2026-11-30 and before;
    /// AppleDouble `._*`: before task 175) out of it, alone in a
    /// commit: git keeps a tracked file whatever leaves it out, and the
    /// archive, which never counts them on the disk, would not take a
    /// folder whose snapshot holds one. The files stay on the disk.
    ///
    /// The commit is made in an index of its own, from `HEAD`, and `HEAD`
    /// moves only from the commit it was made from: nothing another client
    /// staged goes into it (round 10, finding 6), and a step before `HEAD`
    /// moved that fails leaves the history and the index as they were, for
    /// the next start or the helper's next first preparation (finding 7).
    /// The index lets the files go only after `HEAD` moved, and lets go of
    /// one only staged (never committed) at once; one it could not let go
    /// of then, the next commit does (`dropStagedFinderFiles`). A
    /// repository of its own by that name
    /// (mode 160000) is no Finder's file and stays (finding 1).
    private static func untrackFinderFilesNow(_ root: HistoryRoot) {
        if let head = headNow(root) {
            let listed = runNow(["ls-tree", "-r", "-z", "--full-tree", head], root: root)
            guard listed.status == 0 else { return }
            let committed = finderFiles(listed.output)
            if !committed.isEmpty, commitWithout(committed, head: head, root: root) {
                dropFromIndex(committed, root: root)
            }
        }
        dropStagedFinderFiles(root)
    }

    /// Lets the index go of the Finder's files it holds and `HEAD` does
    /// not: staged only, before the history began or left by a run whose
    /// last step failed. Every commit asks it after `add -A`, which would
    /// take them (round 13, finding 3), and before its `diff --cached`:
    /// `add -A` takes back one a `.gitignore` among the task's files takes
    /// back from the excludes (`!*.md` for `._notes.md`, `!.*` for
    /// `.DS_Store`; review of task 175, round 1, finding 2). Cheap when
    /// there are none: one `ls-files`.
    private static func dropStagedFinderFiles(_ root: HistoryRoot) {
        let indexed = runNow(
            ["ls-files", "-s", "-z", "--", ":(glob,icase)**/" + excluded, ":(glob)**/" + appleDoubleFiles],
            root: root)
        guard indexed.status == 0 else { return }
        let staged = finderFiles(indexed.output)
        guard !staged.isEmpty else { return }
        var committed: Set<String> = []
        if let head = headNow(root) {
            let listed = runNow(["ls-tree", "-r", "-z", "--full-tree", head], root: root)
            guard listed.status == 0 else { return }
            committed = Set(finderFiles(listed.output))
        } else if !isUnbornNow(root) {
            // `HEAD` there but unread: what it holds would leave in another
            // change's commit (round 14, finding 3).
            return
        }
        dropFromIndex(staged.filter { !committed.contains($0) }, root: root)
    }

    /// Spells each entry of the index under `folders` as its path on disk
    /// is spelled where the two differ only in case. A volume blind to
    /// case keeps git from seeing such a rename (`core.ignorecase`): its
    /// snapshot kept the old spelling, unlike the folder for good, and the
    /// closed task stayed live (offer 16 of task 174). The folder itself
    /// may be the one renamed, so the index is read whole and its entries
    /// taken by the folders' paths whatever their case (round 7, finding
    /// 1). Each entry is moved to the disk's spelling as it is, mode and
    /// blob, by one `update-index --index-info` fed from a file: a file git
    /// kept and an ignore rule now covers stays kept (offer 17), a run cut
    /// short changes nothing (round 7, finding 2), and no list of paths
    /// meets the limit of a command line (finding 3). A path gone from the
    /// disk, or that two names on a volume telling case both match, is
    /// left to `add -A`.
    static func respell(_ root: HistoryRoot, folders: [HistoryPath]) throws {
        func folded(_ text: String) -> String { text.folding(options: .caseInsensitive, locale: nil) }
        let prefixes = folders.map { folded($0.text) + "/" }
        try queue.sync {
            let listed = runNow(["ls-files", "-s", "-z"], root: root)
            guard listed.status == 0 else { throw refusal(listed, "ls-files") }
            // By folder: its names, and its names by their folded spelling
            // (round 7, finding 4).
            var listing: [String: (names: Set<String>, folded: [String: [String]])] = [:]
            func names(in folder: String) -> (names: Set<String>, folded: [String: [String]]) {
                if let known = listing[folder] { return known }
                let found = (try? FileManager.default.contentsOfDirectory(atPath: root.path + "/" + folder)) ?? []
                let entry = (Set(found), Dictionary(grouping: found, by: folded))
                listing[folder] = entry
                return entry
            }
            var records = Data()
            for line in listed.output.split(separator: 0) {
                // `<mode> <blob> <stage>\t<path>`
                guard let tab = line.firstIndex(of: 9) else { continue }
                let fields = String(decoding: line[..<tab], as: UTF8.self).split(separator: " ")
                let path = String(decoding: line[line.index(after: tab)...], as: UTF8.self)
                guard fields.count == 3, fields[2] == "0", prefixes.contains(where: { folded(path).hasPrefix($0) })
                else { continue }
                let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
                var spelled: [String] = []
                for part in parts {
                    let there = names(in: spelled.joined(separator: "/"))
                    if there.names.contains(part) {
                        spelled.append(part)
                        continue
                    }
                    guard let alike = there.folded[folded(part)], alike.count == 1 else { break }
                    spelled.append(alike[0])
                }
                let disk = spelled.joined(separator: "/")
                guard spelled.count == parts.count, disk != path else { continue }
                let none = String(repeating: "0", count: fields[1].count)
                records.append(Data("0 \(none)\t\(path)\u{0}".utf8))
                records.append(Data("\(fields[0]) \(fields[1])\t\(disk)\u{0}".utf8))
            }
            guard !records.isEmpty else { return }
            let input = "\(root.path)/.git/saqlume-respell-\(String(UInt64.random(in: .min ... .max), radix: 36))"
            guard FileManager.default.createFile(atPath: input, contents: records) else {
                throw TrackerRefusal.writeFailed("could not write the respelled names")
            }
            defer { unlink(input) }
            let moved = runNow(["update-index", "-z", "--index-info"], root: root, input: input)
            guard moved.status == 0 else { throw refusal(moved, "update-index") }
        }
    }

    /// Whether the history has no commit yet: `HEAD` names a branch that
    /// is not there. A run that fails says no.
    private static func isUnbornNow(_ root: HistoryRoot) -> Bool {
        let named = runNow(["symbolic-ref", "-q", "HEAD"], root: root)
        let branch = text(named)
        guard named.status == 0, !branch.isEmpty else { return false }
        let listed = runNow(["for-each-ref", "--format=%(refname)", "--", branch], root: root)
        return listed.status == 0 && text(listed).isEmpty
    }

    /// Lets the index go of each of `paths`, one at a time: a path git
    /// refuses (a folder in the index now) keeps no other (round 13,
    /// finding 4). `-f`: once `HEAD` lets go of a file, the index's entry
    /// is staged, and the Finder, which writes the file all the time,
    /// leaves it other than the disk's (round 12, finding 1).
    private static func dropFromIndex(_ paths: [String], root: HistoryRoot) {
        for path in paths {
            _ = runNow(["rm", "--cached", "-f", "-q", "--ignore-unmatch", "--", ":(literal)" + path], root: root)
        }
    }

    /// The Finder's files (`isFinderName`), not repositories, of `ls-tree
    /// -z` or `ls-files -s -z` output: each entry starts with its mode and
    /// ends with a tab and its path.
    private static func finderFiles(_ output: Data) -> [String] {
        output.split(separator: 0).compactMap { entry in
            let line = String(decoding: entry, as: UTF8.self)
            guard let tab = line.firstIndex(of: "\t"), !line.hasPrefix("160000 ") else { return nil }
            let path = String(line[line.index(after: tab)...])
            return isFinderName((path as NSString).lastPathComponent) ? path : nil
        }
    }

    /// Commits `head` without `paths` and moves `HEAD` there if it is
    /// still `head`; whether it moved.
    private static func commitWithout(_ paths: [String], head: String, root: HistoryRoot) -> Bool {
        let index = gitFolder(root) + "/saqlume-untrack-index"
        // A lock a killed run left would refuse every run after it (round
        // 12, finding 2): the index is the desk's own, made on the queue.
        unlink(index + ".lock")
        unlink(index)
        defer { unlink(index) }
        guard
            runNow(["read-tree", head], root: root, index: index).status == 0,
            runNow(["rm", "--cached", "-q", "--"] + paths.map { ":(literal)" + $0 }, root: root, index: index)
                .status == 0
        else { return false }
        let tree = runNow(["write-tree"], root: root, index: index)
        guard tree.status == 0, !text(tree).isEmpty else { return false }
        let author = hasAuthor(root) ? [] : ["-c", "user.name=Saqlume", "-c", "user.email=saqlume@localhost"]
        let made = runNow(author + ["commit-tree", text(tree), "-p", head, "-m", untrackedFinderFiles], root: root)
        guard made.status == 0, !text(made).isEmpty else { return false }
        return runNow(["update-ref", "-m", untrackedFinderFiles, "HEAD", text(made), head], root: root).status == 0
    }

    /// Writes the history's own excludes file (`excludesFile`) as
    /// `excludes` says, whole, when it says anything else. One that cannot
    /// be written refuses: a commit would take what it leaves out.
    private static func excludeFiles(_ root: HistoryRoot) throws {
        let path = excludesFile(root)
        let wanted = Data(excludes.utf8)
        guard FileManager.default.contents(atPath: path) != wanted else { return }
        do {
            try FileManager.default.createDirectory(
                atPath: path.parentPath, withIntermediateDirectories: true)
            try wanted.write(to: URL(fileURLWithPath: path), options: .atomic)
        } catch {
            throw TrackerRefusal.writeFailed("could not write the history's exclude file")
        }
    }

    /// Commits whatever changed in `root` with `message`, after the runs
    /// asked for before it, and returns the commit `HEAD` is then. Nothing
    /// changed: no commit, and the hash of `HEAD`.
    @discardableResult
    static func commit(_ root: HistoryRoot, message: String) throws -> String {
        guard git() != nil else { throw TrackerRefusal.noGit }
        return try queue.sync { try commitNow(root, message: message) }
    }

    /// Six runs of git when something changed, four when nothing did (one
    /// is `dropStagedFinderFiles`'s `ls-files`, two more while the index
    /// holds a Finder's file): the tracker commits on every change, and each
    /// run costs a process (eight runs a commit had made git most of a
    /// tracker case's time, 2026-12-04).
    private static func commitNow(_ root: HistoryRoot, message: String) throws -> String {
        // A history started before the file came, or one changed since.
        try excludeFiles(root)
        let added = runNow(["add", "-A"], root: root)
        guard added.status == 0 else { throw refusal(added, "add") }
        dropStagedFinderFiles(root)
        // Against `HEAD`, or before the first commit against nothing.
        let staged = runNow(["diff", "--cached", "--quiet"], root: root)
        guard staged.status == 0 || staged.status == 1 else { throw refusal(staged, "diff") }
        let empty = staged.status == 0
        if empty, let head = headNow(root) { return head }
        return try commitStaged(root, message: message, empty: empty)
    }

    /// Commits what is staged with `message`; `empty`, the first commit,
    /// made even of an empty folder. Answers `HEAD` then.
    private static func commitStaged(_ root: HistoryRoot, message: String, empty: Bool) throws -> String {
        var arguments: [String] = []
        // The user's name and email when git has both; a git with no name
        // refuses to commit, and the history is the app's then.
        if !hasAuthor(root) {
            arguments += ["-c", "user.name=Saqlume", "-c", "user.email=saqlume@localhost"]
        }
        arguments += ["commit", "-q", "--no-verify", "-m", message]
        // The first commit is made even of an empty folder.
        if empty { arguments.append("--allow-empty") }
        let done = runNow(arguments, root: root)
        guard done.status == 0 else { throw refusal(done, "commit") }
        guard let made = headNow(root) else { throw TrackerRefusal.gitFailed("git made no commit") }
        return made
    }

    /// Whether git has a name and an email that are not blank, each its last
    /// value as `git config <key>` would say it, asked in one run: entries
    /// `key\nvalue\0`, and a key with no value at all without `\nvalue`.
    private static func hasAuthor(_ root: HistoryRoot) -> Bool {
        let asked = runNow(["config", "-z", "--get-regexp", "^user\\.(name|email)$"], root: root)
        guard asked.status == 0 else { return false }
        var last: [String: String] = [:]
        for entry in asked.output.split(separator: 0) {
            let pair = String(decoding: entry, as: UTF8.self)
                .split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            last[String(pair[0])] = pair.count > 1 ? String(pair[1]) : ""
        }
        return ["user.name", "user.email"].allSatisfy { key in
            !(last[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// Puts `paths`, relative to `root`, back as they are in `HEAD`: each
    /// file `HEAD` has under a path is written over what is there, from its
    /// blob, and a path `HEAD` has not is deleted. Git failing to say which
    /// `HEAD` has throws before anything is touched. Git's own index is not
    /// used, so a lock on it does not stop this, as it does not stop
    /// `restoreMissing`: a rollback brings back the folders and the archive
    /// index together (task 174). Each file goes in by one rename into its
    /// folder, reached by descriptors from the tracker without following a
    /// link (round 4, finding 17); laid out on another volume, it is copied
    /// beside its place first, its mode kept (finding 13), and a folder at
    /// its name is never removed for it (finding 9). For files only the
    /// helper writes, as the archive index: a folder the owner may have
    /// written into comes back through `restoreMissing`.
    static func restore(_ root: HistoryRoot, paths: [HistoryPath]) throws {
        guard git() != nil else { throw TrackerRefusal.noGit }
        try queue.sync {
            // Each file of `HEAD` under each path; a path `HEAD` has not
            // lists nothing.
            var kept: [TreeEntry] = []
            var present: Set<HistoryPath> = []
            for path in paths {
                let listed = runNow(["--literal-pathspecs", "ls-tree", "-r", "-z", "HEAD", "--", path.text], root: root)
                guard listed.status == 0 else { throw refusal(listed, "ls-tree") }
                let failed = TrackerRefusal.writeFailed("could not bring back \(path)")
                for record in listed.output.split(separator: 0) {
                    let line = String(decoding: record, as: UTF8.self)
                    guard let tab = line.firstIndex(of: "\t") else { throw failed }
                    let fields = line[..<tab].split(separator: " ")
                    let file = String(line[line.index(after: tab)...])
                    guard fields.count == 3, ["100644", "100755", "120000"].contains(fields[0]), isSafe(file)
                    else { throw failed }
                    kept.append(TreeEntry(mode: String(fields[0]), hash: String(fields[2]), path: file))
                    present.insert(path)
                }
            }
            if !kept.isEmpty {
                let failed = TrackerRefusal.writeFailed("could not bring back \(kept.map(\.path))")
                guard let staging = makeStaging(root) else { throw failed }
                defer { try? FileManager.default.removeItem(atPath: staging) }
                let top = open(root.path, O_SEARCH | O_NOFOLLOW | O_CLOEXEC)
                guard top >= 0 else { throw failed }
                defer { close(top) }
                var folders = HeldFolders(top)
                defer { folders.close() }
                try withBlobs(root: root, failed) { blob in
                    for (index, entry) in kept.enumerated() {
                        let staged = staging + "/\(index)"
                        try lay(entry, at: staged, blob, failed)
                        guard case .opened(let parent) = folders.open(entry.path.parentPath),
                            replace(staged, into: parent, (entry.path as NSString).lastPathComponent)
                        else { throw failed }
                    }
                }
            }
            for path in paths where !present.contains(path) {
                let full = (root.path as NSString).appendingPathComponent(path.text)
                guard (try? FileManager.default.attributesOfItem(atPath: full)) != nil else { continue }
                do {
                    try FileManager.default.removeItem(atPath: full)
                } catch {
                    throw TrackerRefusal.writeFailed("could not delete \(path)")
                }
            }
        }
    }

    /// Moves the file or link `from` to `name` in the folder open at
    /// `folder`, over a file there but never over a folder. From another
    /// volume it is copied beside its place under a hidden name first,
    /// with the mode it has, and renamed over it.
    private static func replace(_ from: String, into folder: Int32, _ name: String) -> Bool {
        let copying = placingByCopy.withLock { $0 }
        if !copying {
            if renameat(AT_FDCWD, from, folder, name) == 0 { return true }
            guard errno == EXDEV else { return false }
        }
        let beside = "." + name + ".saqlume-" + String(UInt32.random(in: .min ... .max), radix: 36)
        guard place(from, into: folder, beside, copying: true) == .placed else { return false }
        if renameat(folder, beside, folder, name) == 0 { return true }
        unlinkat(folder, beside, 0)
        return false
    }

    /// Brings back the files of `folder`, relative to `root`, that `HEAD`
    /// has and the disk has not, into `destination` (the folder's own place
    /// when nil). A file that is there stays as it is, changed or not, for
    /// the next commit to take: someone may have written it after `HEAD`.
    /// Nothing is deleted, and a folder `HEAD` has not is left alone and
    /// not made (round 4, finding 14). Only paths in `only`, relative to
    /// `folder`, come back when it is given: those an archiving took.
    ///
    /// Each file is laid out first in a folder of the history's own
    /// (`makeStaging`), from its blob, and then put at its place only where
    /// nothing is: a writer saving under that name meanwhile keeps their
    /// save (task 174, review finding 2). The destination is opened once
    /// and held, and each folder in it opened once from its parent, none
    /// of them following a link, so a folder renamed or swapped meanwhile
    /// never leads a file elsewhere, nor splits one folder's files in two
    /// (round 2, finding 10; round 3, finding 9; round 4, finding 7). A
    /// path whose folder a writer made a file or a link meanwhile keeps
    /// the writer's, and is rescued (below) or else not taken for back
    /// (finding 3; round 6, finding 2). A path the disk would not look up, a file it would not take, a
    /// folder it would not make, or the destination moved away from its
    /// place as it was filled throws, once every other file is in (round 2,
    /// finding 4; round 3, findings 4 and 5): the caller does not take the
    /// folder for back. Git failing to read `HEAD`, or the folder's place
    /// something else, throws with nothing touched.
    ///
    /// `revision` is read instead of `HEAD` when given. A file whose mode
    /// is in `modes`, by path, gets that mode back rather than the blob's:
    /// a file the owner kept to themselves is not opened to others (round
    /// 5, finding 8), and a folder made again the mode it had (round 6,
    /// finding 4); without one, `guarded` makes a file or folder for its
    /// owner alone, as a rollback that no longer knows the modes does
    /// rather than open one to others (round 6, finding 3). `rescuing`,
    /// for a rollback, puts a file whose path a
    /// writer's file blocks in `rescueFolder` in the folder, by the same
    /// path, rather than passing it over: the rollback takes the row with
    /// it, and the file would be in no snapshot (round 5, finding 3).
    static func restoreMissing(
        _ root: HistoryRoot, folder: HistoryPath, into destination: String? = nil, only: Set<String>? = nil,
        revision: String = "HEAD", modes: [String: mode_t] = [:], rescuing: Bool = false, guarded: Bool = false
    ) throws {
        guard git() != nil else { throw TrackerRefusal.noGit }
        let base = destination ?? (root.path as NSString).appendingPathComponent(folder.text)
        let failed = TrackerRefusal.writeFailed("could not bring back \(folder)")
        let taken = TrackerRefusal.writeFailed("could not bring back \(folder): its place is taken")
        let entries = try listed(root, folder: folder, only: only, revision: revision)
        var info = stat()
        if lstat(base, &info) == 0 {
            guard info.st_mode & S_IFMT == S_IFDIR else { throw taken }
        } else {
            guard errno == ENOENT else { throw failed }
            guard !entries.isEmpty else { return }
            if mkdir(base, 0o755) != 0, errno != EEXIST { throw failed }
        }
        let top = open(base, O_SEARCH | O_NOFOLLOW | O_CLOEXEC)
        guard top >= 0 else { throw [ENOTDIR, ELOOP].contains(errno) ? taken : failed }
        defer { close(top) }
        try fill(root, folder: folder, entries, into: top, modes: modes, rescuing: rescuing, guarded: guarded)
        guard isBound(top, base) else {
            throw TrackerRefusal.writeFailed("could not bring back \(folder): it was moved as it came back")
        }
    }

    /// `restoreMissing` into the folder open at `top`, wherever it is now.
    static func restoreMissing(
        _ root: HistoryRoot, folder: HistoryPath, into top: Int32, only: Set<String>? = nil, modes: [String: mode_t] = [:],
        rescuing: Bool = false
    ) throws {
        guard git() != nil else { throw TrackerRefusal.noGit }
        try fill(
            root, folder: folder, try listed(root, folder: folder, only: only), into: top, modes: modes,
            rescuing: rescuing)
    }

    /// Where `restoreMissing`, rescuing, puts a file whose path is blocked:
    /// the first of these where nothing is at its path (round 6, finding
    /// 1).
    static let rescueFolder = "saqlume-restored"
    static let rescueFolders = [rescueFolder] + (2...9).map { rescueFolder + "-\($0)" }

    /// The files `revision` has under `folder`, relative to it, those in
    /// `only` when it is given.
    private static func listed(
        _ root: HistoryRoot, folder: HistoryPath, only: Set<String>?, revision: String = "HEAD"
    ) throws -> [TreeEntry] {
        let failed = TrackerRefusal.writeFailed("could not bring back \(folder)")
        return try queue.sync {
            let listed = runNow(
                ["--literal-pathspecs", "ls-tree", "-r", "-z", revision, "--", folder.text], root: root)
            guard listed.status == 0 else { throw refusal(listed, "ls-tree") }
            var entries: [TreeEntry] = []
            for record in listed.output.split(separator: 0) {
                let line = String(decoding: record, as: UTF8.self)
                guard let tab = line.firstIndex(of: "\t") else { throw failed }
                let fields = line[..<tab].split(separator: " ")
                let path = String(line[line.index(after: tab)...])
                guard fields.count == 3, path.hasPrefix(folder.text + "/") else { throw failed }
                let inner = String(path.dropFirst(folder.text.count + 1))
                guard isSafe(inner), only?.contains(inner) ?? true else { continue }
                entries.append(TreeEntry(mode: String(fields[0]), hash: String(fields[2]), path: inner))
            }
            return entries
        }
    }

    /// Puts each of `entries` that the folder open at `top` has not into it.
    private static func fill(
        _ root: HistoryRoot, folder: HistoryPath, _ entries: [TreeEntry], into top: Int32, modes: [String: mode_t],
        rescuing: Bool = false, guarded: Bool = false
    ) throws {
        let failed = TrackerRefusal.writeFailed("could not bring back \(folder)")
        try queue.sync {
            var whole = true
            var missing: [TreeEntry] = []
            var modeOf: [String: mode_t] = [:]
            for entry in entries {
                switch lookUp(top, entry.path) {
                case .missing:
                    missing.append(entry)
                    modeOf[entry.path] = modes[entry.path]
                case .there:
                    continue
                case .blocked:
                    // Passed over, it would be taken for back (round 6,
                    // finding 2): a fill that does not rescue is not whole.
                    guard rescuing else {
                        whole = false
                        continue
                    }
                    let free = rescueFolders.lazy.map {
                        TreeEntry(mode: entry.mode, hash: entry.hash, path: $0 + "/" + entry.path)
                    }.first { lookUp(top, $0.path) == .missing }
                    guard let rescued = free else {
                        whole = false
                        continue
                    }
                    missing.append(rescued)
                    modeOf[rescued.path] = modes[entry.path]
                case .failed: whole = false
                }
            }
            guard !missing.isEmpty else {
                guard whole else { throw failed }
                return
            }
            guard let staging = makeStaging(root) else { throw failed }
            // Whatever did not go to its place is a copy of `HEAD`.
            defer { try? FileManager.default.removeItem(atPath: staging) }
            var staged: [(entry: TreeEntry, path: String)] = []
            let blobs = missing.filter { $0.mode != "160000" }
            try withBlobs(root: root, failed) { blob in
                for (index, entry) in blobs.enumerated() {
                    let path = staging + "/\(index)"
                    try lay(entry, at: path, blob, failed)
                    staged.append((entry, path))
                }
            }
            var folders = HeldFolders(top, guarded: guarded)
            defer { folders.close() }
            // A repository of its own comes back as `checkout` made it: an
            // empty folder.
            for entry in missing where entry.mode == "160000" {
                if case .failed = folders.open(entry.path) { whole = false }
            }
            for (entry, path) in staged {
                switch folders.open(entry.path.parentPath) {
                case .blocked:
                    continue
                case .failed:
                    whole = false
                case .opened(let parent):
                    restoringHook.withLock { $0 }?(entry.path)
                    let name = (entry.path as NSString).lastPathComponent
                    switch place(path, into: parent, name) {
                    case .failed: whole = false
                    case .taken: break
                    case .placed:
                        let mode =
                            modeOf[entry.path] ?? (guarded ? (entry.mode == "100755" ? 0o700 : 0o600) : nil)
                        if entry.mode != "120000", let mode,
                            fchmodat(parent, name, mode & 0o7777, AT_SYMLINK_NOFOLLOW) != 0
                        {
                            whole = false
                        }
                    }
                }
            }
            // Each folder made gets its own mode back last, a folder that
            // may not be written having been filled first.
            for relative in folders.made.sorted(by: { $0.count > $1.count }) {
                guard let mode = modes[relative], case .opened(let made) = folders.open(relative) else { continue }
                #if os(macOS)
                if fchmod(made, mode & 0o7777) != 0 { whole = false }
                #else
                // The folder is held by an O_PATH descriptor, which takes no
                // `fchmod`: its mode goes through the descriptor's /proc name,
                // which is that very folder.
                if chmod("/proc/self/fd/\(made)", mode & 0o7777) != 0 { whole = false }
                #endif
            }
            guard whole else { throw failed }
        }
    }

    /// Whether the folder open at `folder` is the one at `path`.
    private static func isBound(_ folder: Int32, _ path: String) -> Bool {
        var held = stat()
        var found = stat()
        return fstat(folder, &held) == 0 && lstat(path, &found) == 0 && held.st_ino == found.st_ino
            && held.st_dev == found.st_dev
    }

    /// Writes the blob or link `entry` at `path`.
    private static func lay(
        _ entry: TreeEntry, at path: String,
        _ blob: (String, (UnsafeRawBufferPointer) throws -> Void) throws -> Void, _ failed: TrackerRefusal
    ) throws {
        switch entry.mode {
        case "100644", "100755":
            let file = open(
                path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, entry.mode == "100755" ? 0o755 : 0o644)
            guard file >= 0 else { throw failed }
            defer { close(file) }
            try blob(entry.hash) { piece in
                guard writeAll(file, piece) else { throw failed }
            }
        case "120000":
            var target = Data()
            try blob(entry.hash) { piece in target.append(contentsOf: piece) }
            guard !target.contains(0), symlink(String(decoding: target, as: UTF8.self), path) == 0
            else { throw failed }
        default:
            throw failed
        }
    }

    /// The folder, in git's folder or the system's temporary one, that
    /// holds every folder `makeStaging` makes there, and nothing else.
    static let stagingHome = "saqlume-restoring"

    /// The system's folder for this user's temporary files, where
    /// `makeStaging` lays files out when git's folder will not do.
    static var temporaryFolder: String { (NSTemporaryDirectory() as NSString).standardizingPath }

    /// `stagingHome` in `place`, made when it is not there: nil when
    /// something else than a folder of this user's is at its name.
    private static func stagingHome(in place: String, making: Bool) -> String? {
        let home = place + "/" + stagingHome
        if making, mkdir(home, 0o700) != 0, errno != EEXIST { return nil }
        var info = stat()
        guard lstat(home, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == geteuid() else { return nil }
        return home
    }

    /// Makes a folder of its own to lay files of `HEAD` out in before they
    /// go to their places, in `stagingHome`: in git's folder, on the
    /// tracker's volume, so a file is renamed into place; when git's
    /// folder is on another volume or cannot be written, in the system's
    /// folder for temporary files, and a file is copied into place (round
    /// 3, finding 13). Never in the tracker, where a like name may be the
    /// owner's (round 2 and 3, finding 3). One a stop left holds only
    /// copies of `HEAD`.
    static func makeStaging(_ root: HistoryRoot) -> String? {
        let gitPath = gitFolder(root)
        var tracker = stat()
        var history = stat()
        var places: [String] = []
        if lstat(root.path, &tracker) == 0, stat(gitPath, &history) == 0, tracker.st_dev == history.st_dev {
            places.append(gitPath)
        }
        places.append(temporaryFolder)
        for place in places {
            guard let home = stagingHome(in: place, making: true) else { continue }
            for _ in 0..<8 {
                let path = home + "/" + String(UInt32.random(in: .min ... .max), radix: 36)
                if mkdir(path, 0o700) == 0 { return path }
                guard errno == EEXIST else { break }
            }
        }
        return nil
    }

    /// The folders a stop left in `stagingHome`, to be removed: every one
    /// in git's folder, and in the system's temporary one, shared by every
    /// tracker, those an hour old, as no rollback lays out that long. Only
    /// `stagingHome` is read, never anyone else's names (round 4,
    /// findings 5 and 16).
    static func stagingLeftovers(_ root: HistoryRoot) -> [String] {
        let hourAgo = Date().addingTimeInterval(-3600)
        var found: [String] = []
        for (place, aged) in [(gitFolder(root), false), (temporaryFolder, true)] {
            guard let home = stagingHome(in: place, making: false) else { continue }
            for name in (try? FileManager.default.contentsOfDirectory(atPath: home)) ?? [] {
                var info = stat()
                guard UInt32(name, radix: 36).map({ String($0, radix: 36) }) == name,
                    lstat(home + "/" + name, &info) == 0, info.st_mode & S_IFMT == S_IFDIR
                else { continue }
                if aged, Double(info.st_mtimespec.tv_sec) >= hourAgo.timeIntervalSince1970 { continue }
                found.append(home + "/" + name)
            }
        }
        return found
    }

    /// Called with each path, relative to the folder, `restoreMissing` is
    /// about to put a file at.
    static let restoringHook = OSAllocatedUnfairLock<(@Sendable (String) -> Void)?>(initialState: nil)

    /// Whether `restoreMissing` puts a file at its place as on a volume
    /// that can neither rename only where nothing is nor link, and
    /// `restore` as from another volume: by a copy.
    static let placingByCopy = OSAllocatedUnfairLock<Bool>(initialState: false)

    /// What `lookUp` found at a path.
    private enum Looked {
        case missing
        case there
        /// Something else than a folder is on the way: a writer's.
        case blocked
        /// The disk would not say.
        case failed
    }

    /// What is at `inner` under the folder open at `top`, looked up by
    /// descriptors, none of them following a link.
    private static func lookUp(_ top: Int32, _ inner: String) -> Looked {
        let parts = inner.split(separator: "/").map(String.init)
        var folder = dup(top)
        guard folder >= 0 else { return .failed }
        defer { close(folder) }
        for (index, part) in parts.enumerated() {
            var info = stat()
            guard fstatat(folder, part, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
                return errno == ENOENT ? .missing : .failed
            }
            if index == parts.count - 1 { return .there }
            guard info.st_mode & S_IFMT == S_IFDIR else { return .blocked }
            let next = openat(folder, part, O_SEARCH | O_NOFOLLOW | O_CLOEXEC)
            guard next >= 0 else { return [ENOTDIR, ELOOP].contains(errno) ? .blocked : .failed }
            close(folder)
            folder = next
        }
        return .there
    }

    /// A folder `HeldFolders` opened, or why it did not.
    private enum OpenedFolder {
        case opened(Int32)
        /// Something else than a folder is on the way: a writer's.
        case blocked
        case failed
    }

    /// The folders under one held open, each opened once, from its parent,
    /// and kept open for every file that goes into it: a folder renamed
    /// meanwhile and one made at its name never share its files (round 4,
    /// finding 7). A folder on the way that is not there is made. Folders
    /// are opened for search only: one the owner may only pass through is
    /// passed (round 3, finding 12).
    private struct HeldFolders {
        let top: Int32
        /// Whether a folder made is for its owner alone.
        let guarded: Bool
        var opened: [String: OpenedFolder] = [:]
        /// The folders made, by path.
        var made: [String] = []

        init(_ top: Int32, guarded: Bool = false) {
            self.top = top
            self.guarded = guarded
        }

        mutating func open(_ relative: String) -> OpenedFolder {
            if relative.isEmpty || relative == "." { return .opened(top) }
            if let known = opened[relative] { return known }
            let found: OpenedFolder
            switch open(relative.parentPath) {
            case .opened(let parent):
                let name = (relative as NSString).lastPathComponent
                var next = openat(parent, name, O_SEARCH | O_NOFOLLOW | O_CLOEXEC)
                if next < 0, errno == ENOENT {
                    if mkdirat(parent, name, guarded ? 0o700 : 0o755) == 0 {
                        made.append(relative)
                    } else if errno != EEXIST {
                        opened[relative] = .failed
                        return .failed
                    }
                    next = openat(parent, name, O_SEARCH | O_NOFOLLOW | O_CLOEXEC)
                }
                found = next >= 0 ? .opened(next) : [ENOTDIR, ELOOP].contains(errno) ? .blocked : .failed
            case let other:
                found = other
            }
            opened[relative] = found
            return found
        }

        func close() {
            for case .opened(let folder) in opened.values { Libc.close(folder) }
        }
    }

    /// How putting a file at its place ended.
    private enum Placing: Equatable {
        case placed
        /// Something is at the name: it stays.
        case taken
        case failed
    }

    /// Moves the file or link `from` to `name` in the folder open at
    /// `folder` where nothing is there; what is there stays. A volume that
    /// cannot rename only where nothing is links instead, and one without
    /// links, or a file laid out on another volume, is copied there, with
    /// the mode it has, never over anything; `copying` copies at once.
    private static func place(_ from: String, into folder: Int32, _ name: String, copying: Bool = false) -> Placing {
        if !copying, !placingByCopy.withLock({ $0 }) {
            if renameatx_np(AT_FDCWD, from, folder, name, UInt32(RENAME_EXCL)) == 0 { return .placed }
            if errno == EEXIST { return .taken }
            guard [ENOTSUP, EINVAL, EXDEV].contains(errno) else { return .failed }
            if linkat(AT_FDCWD, from, folder, name, 0) == 0 { return .placed }
            if errno == EEXIST { return .taken }
            guard [ENOTSUP, EPERM, EXDEV].contains(errno) else { return .failed }
        }
        var info = stat()
        guard lstat(from, &info) == 0 else { return .failed }
        if info.st_mode & S_IFMT == S_IFLNK {
            guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: from) else { return .failed }
            if symlinkat(target, folder, name) == 0 { return .placed }
            return errno == EEXIST ? .taken : .failed
        }
        guard let bytes = FileManager.default.contents(atPath: from) else { return .failed }
        let file = openat(folder, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, info.st_mode & 0o777)
        guard file >= 0 else { return errno == EEXIST ? .taken : .failed }
        defer { close(file) }
        guard bytes.withUnsafeBytes({ writeAll(file, $0) }), fchmod(file, info.st_mode & 0o777) == 0 else {
            // A copy cut short goes, and only the copy: the name may be
            // someone else's by now.
            var made = stat()
            var named = stat()
            if fstat(file, &made) == 0, fstatat(folder, name, &named, AT_SYMLINK_NOFOLLOW) == 0,
                made.st_ino == named.st_ino, made.st_dev == named.st_dev
            {
                unlinkat(folder, name, 0)
            }
            return .failed
        }
        return .placed
    }

    // MARK: Reading

    /// The commit `HEAD` is, or nil before the first commit.
    static func head(_ root: HistoryRoot) -> String? {
        queue.sync { headNow(root) }
    }

    private static func headNow(_ root: HistoryRoot) -> String? {
        let asked = runNow(["rev-parse", "--verify", "-q", "HEAD"], root: root)
        let hash = text(asked)
        return asked.status == 0 && !hash.isEmpty ? hash : nil
    }

    /// Whether the history has a commit at all.
    static func hasCommits(_ root: HistoryRoot) -> Bool {
        head(root) != nil
    }

    /// Whether `hash` names a commit of the history.
    static func hasCommit(_ root: HistoryRoot, _ hash: String) -> Bool {
        run(["cat-file", "-e", "\(hash)^{commit}"], root: root).status == 0
    }

    /// Whether `path`, relative to `root`, is as `HEAD` has it: nothing
    /// changed, untracked or ignored in it but the Finder's files.
    static func isClean(_ root: HistoryRoot, path: HistoryPath) throws -> Bool {
        let asked = run(
            ["status", "--porcelain", "-z", "--ignored=matching", "--untracked-files=all", "--", path.text],
            root: root)
        guard asked.status == 0 else { throw refusal(asked, "status") }
        let entries = asked.output.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
        return entries.allSatisfy { isFinderFile(root.path + "/" + statusPath($0)) }
    }

    /// Whether git ignores a file under `path` (relative to `root`), the
    /// Finder's files aside: `isClean` counts it, and no commit takes
    /// it. False when git cannot say.
    static func holdsIgnored(_ root: HistoryRoot, path: HistoryPath) -> Bool {
        let asked = run(
            ["status", "--porcelain", "-z", "--ignored=matching", "--untracked-files=all", "--", path.text],
            root: root)
        guard asked.status == 0 else { return false }
        return asked.output.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
            .contains { $0.hasPrefix("!! ") && !isFinderFile(root.path + "/" + statusPath($0)) }
    }

    /// The path of an entry of `status --porcelain -z`: after its two
    /// letters and a space; a rename's source entry is the path alone.
    private static func statusPath(_ entry: String) -> String {
        let letters = entry.prefix(3)
        return letters.count == 3 && letters.last == " " ? String(entry.dropFirst(3)) : entry
    }

    /// The file `path`, relative to `root`, as it was in `revision`; nil
    /// when that revision has no such file.
    /// Whether `HEAD` holds `path`, relative to `root`; nil when git
    /// cannot say, a history without a commit among them (the desk starts
    /// its history before it makes an item).
    static func holds(_ root: HistoryRoot, path: HistoryPath) -> Bool? {
        let asked = run(["ls-tree", "--name-only", "HEAD", "--", path.text], root: root)
        guard asked.status == 0 else { return nil }
        return !asked.output.isEmpty
    }

    static func show(_ root: HistoryRoot, revision: String, path: HistoryPath) -> Data? {
        let asked = run(["show", "\(revision):\(path)"], root: root)
        return asked.status == 0 ? asked.output : nil
    }

    /// What `shown` found of a file in a revision.
    enum Shown: Equatable, Sendable {
        case file(Data)
        /// The revision's tree, read whole, has no such regular file: that
        /// never changes.
        case missing
        /// Git failed otherwise, a commit or a tree the history lacks
        /// among it: the file may be there on the next try.
        case failed
    }

    /// The file `path`, relative to `root`, as it was in `revision`, or
    /// whether the revision lacks it or git failed: `shownAll` of the one.
    static func shown(_ root: HistoryRoot, revision: String, path: HistoryPath) -> Shown {
        shownAll(root, revision: revision, paths: [path])[path] ?? .failed
    }

    /// The files `paths`, relative to `root`, as they were in `revision`,
    /// by path. `ls-tree` reads the revision's trees down to the paths,
    /// taken literally, a few hundred a run; one `cat-file --batch` then
    /// reads the blobs of them all (codex review of task 165, round 5,
    /// finding 2). No entry at a path, or one that is no regular file (a
    /// folder, a link, a repository of its own), is a lack, which never
    /// changes. A commit the history does not have fails every path; a
    /// tree or a blob it lacks, as of a lost object, the paths under it
    /// alone, read again once the history has it (round 2, finding 5;
    /// round 3, findings 3 and 4; round 4, findings 3 and 4; round 5,
    /// finding 1). The objects are the history's own, not what
    /// `refs/replace` puts in their place: a snapshot read once is the
    /// same snapshot (round 4, finding 5). A path is read without its
    /// empty and `.` parts, as `git show` read it (round 5, finding 5).
    static func shownAll(_ root: HistoryRoot, revision: String, paths: [HistoryPath]) -> [HistoryPath: Shown] {
        var found: [HistoryPath: Shown] = [:]
        let tidy = Dictionary(paths.map { ($0, tidied($0.text)) }, uniquingKeysWith: { first, _ in first })
        let wanted = Array(Set(tidy.values)).sorted()
        // By the tidied path: the blob of a regular file, or what was found.
        var entries: [String: String?] = [:]
        var known: [String: Shown] = [:]
        var start = 0
        while start < wanted.count {
            let chunk = Array(wanted[start..<min(start + 256, wanted.count)])
            start += chunk.count
            let listed = run(
                ["--no-replace-objects", "--literal-pathspecs", "ls-tree", "-z", "--full-name", revision, "--"]
                    + chunk, root: root)
            guard listed.status == 0 else {
                guard hasCommit(root, revision) else { return Dictionary(uniqueKeysWithValues: tidy.keys.map { ($0, .failed) }) }
                // A tree the history lacks fails only the paths under it.
                settle(root, revision, chunk, entries: &entries, known: &known)
                continue
            }
            take(records(listed.output), of: chunk, entries: &entries, known: &known)
        }
        let blobs = blobContents(root, Array(Set(entries.values.compactMap { $0 })))
        for (path, tidied) in tidy {
            if let shown = known[tidied] {
                found[path] = shown
            } else if let blob = entries[tidied] {
                found[path] = blob.map { blobs?[$0].map(Shown.file) ?? .failed } ?? .missing
            } else {
                found[path] = .failed
            }
        }
        return found
    }

    /// What `ls-tree` listed of `paths`: the blob of each regular file,
    /// and a miss of each path it did not list.
    private static func take(
        _ listed: [String: String?], of paths: [String], entries: inout [String: String?],
        known: inout [String: Shown]
    ) {
        for path in paths {
            if let blob = listed[path] { entries[path] = .some(blob) } else { known[path] = .missing }
        }
    }

    /// `paths` of `revision`, whose `ls-tree` failed though the history has
    /// the commit: a tree of it the history lacks. The way to the paths'
    /// common folder broken fails them all; whole, the paths are read by
    /// halves, down to the ones under the lost tree. A few runs of git,
    /// not one a path, on every reading (review of task 165, round 6,
    /// finding 1).
    private static func settle(
        _ root: HistoryRoot, _ revision: String, _ paths: [String], entries: inout [String: String?],
        known: inout [String: Shown]
    ) {
        guard paths.count > 1, folderIsWhole(root, revision, commonFolder(paths)) else {
            for path in paths { known[path] = .failed }
            return
        }
        let half = paths.count / 2
        for part in [Array(paths[..<half]), Array(paths[half...])] {
            if let listed = listing(root, revision, part) {
                take(listed, of: part, entries: &entries, known: &known)
            } else {
                settle(root, revision, part, entries: &entries, known: &known)
            }
        }
    }

    /// The folder every one of `paths` is under, `""` for the commit's
    /// own tree.
    private static func commonFolder(_ paths: [String]) -> String {
        let parts = paths.map { $0.split(separator: "/", omittingEmptySubsequences: true) }
        var common = Array((parts.first ?? []).dropLast())
        for path in parts.dropFirst() {
            let folder = path.dropLast()
            var count = 0
            while count < common.count, count < folder.count, common[count] == folder[folder.startIndex + count] {
                count += 1
            }
            common = Array(common.prefix(count))
        }
        return common.joined(separator: "/")
    }

    /// Whether the trees down to `folder` of `revision`, the folder's own
    /// among them, are in the history; a folder the commit lacks is no
    /// break.
    private static func folderIsWhole(_ root: HistoryRoot, _ revision: String, _ folder: String) -> Bool {
        run(
            ["--no-replace-objects", "--literal-pathspecs", "ls-tree", "-z", revision, "--"]
                + (folder.isEmpty ? [] : [folder + "/"]), root: root
        ).status == 0
    }

    /// `path` without its empty and `.` parts.
    private static func tidied(_ path: String) -> String {
        path.split(separator: "/", omittingEmptySubsequences: true).filter { $0 != "." }.joined(separator: "/")
    }

    /// The entries `ls-tree` lists of `paths` in `revision`; nil when it
    /// failed.
    private static func listing(_ root: HistoryRoot, _ revision: String, _ paths: [String]) -> [String: String?]? {
        let listed = run(
            ["--no-replace-objects", "--literal-pathspecs", "ls-tree", "-z", "--full-name", revision, "--"] + paths,
            root: root)
        guard listed.status == 0 else { return nil }
        return records(listed.output)
    }

    /// Of what `ls-tree -z` wrote, by path: the blob of a regular file, or
    /// nil of an entry that is none.
    private static func records(_ output: Data) -> [String: String?] {
        var entries: [String: String?] = [:]
        for record in output.split(separator: 0) {
            // `<mode> <type> <object>\t<path>`.
            guard let tab = record.firstIndex(of: 0x09) else { continue }
            let fields = String(decoding: record[record.startIndex..<tab], as: UTF8.self).split(separator: " ")
            guard fields.count == 3 else { continue }
            let path = String(decoding: record[(tab + 1)...], as: UTF8.self)
            let regular = fields[1] == "blob" && (fields[0] == "100644" || fields[0] == "100755")
            entries[path] = .some(regular ? String(fields[2]) : nil)
        }
        return entries
    }

    /// The bytes of [hashes] as the history keeps them (task 388: a document
    /// as the owner accepted it), as `blobContents` reads them.
    static func blobs(_ root: HistoryRoot, _ hashes: [String]) -> [String: Data]? { blobContents(root, hashes) }

    /// The bytes of `blobs`, by blob, read by one `cat-file --batch`; a
    /// blob the history lacks is left out. Nil when git could not be run
    /// or answered otherwise than asked.
    private static func blobContents(_ root: HistoryRoot, _ blobs: [String]) -> [String: Data]? {
        guard !blobs.isEmpty else { return [:] }
        guard let git = git() else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: git)
        process.arguments = fixed(root) + ["--no-replace-objects", "cat-file", "--batch"]
        process.currentDirectoryURL = URL(fileURLWithPath: root.path)
        process.environment = historyEnvironment()
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        #if os(macOS)
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        #endif
        // Linux has no such option for a pipe: the helper ignores SIGPIPE in
        // its `main`, and the tests in their setup.
        runs.withLock { $0[root, default: 0] += 1 }
        do { try process.run() } catch { return nil }
        defer {
            try? input.fileHandleForWriting.close()
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
            try? output.fileHandleForReading.close()
        }
        var reader = BlobReader(file: output.fileHandleForReading.fileDescriptor)
        var read: [String: Data] = [:]
        // Each ask answered before the next is written: neither side waits
        // on a full pipe.
        for blob in blobs {
            let ask = Data((blob + "\n").utf8)
            guard ask.withUnsafeBytes({ writeAll(input.fileHandleForWriting.fileDescriptor, $0) }),
                let header = reader.line()
            else { return nil }
            if header == blob + " missing" { continue }
            let fields = header.split(separator: " ")
            guard fields.count == 3, fields[0] == blob, fields[1] == "blob", let size = Int(fields[2]), size >= 0
            else { return nil }
            var data = Data(capacity: size)
            guard (try? reader.pass(size, to: { data.append(contentsOf: $0) })) == true,
                (try? reader.pass(1, to: { _ in })) == true
            else { return nil }
            read[blob] = data
        }
        return read
    }

    /// Lays the row's folder out, as its commit holds it, under the folder
    /// `into`, which is there already, at `into/<row.path>`: the tree read
    /// with `ls-tree` and every file written from its blob by `cat-file`,
    /// byte for byte. No attribute reaches it, the user's or the
    /// repository's or a `.gitattributes` among the task's files: `git
    /// archive` left out what any of them marked `export-ignore` and
    /// succeeded (codex review 2026-12-01, finding 9). A file keeps its
    /// executable bit, a link is made a link, a repository of its own an
    /// empty folder. The path is taken literally, so a folder named with
    /// `*`, `?` or `[` brings no neighbour along; a name that would lead
    /// out of the folder is refused. A file or a link by a Finder's name
    /// (`isFinderName`) an older build's snapshot holds is left out: the
    /// history leaves it out now, and laid out it would be a file of the
    /// task's (task 175). A commit, or a commit without the folder, that
    /// the history does not have is `snapshotLost`.
    static func unpack(_ row: TrackerArchiveRow, root: HistoryRoot, into: String) throws {
        try unpack(
            commit: row.commit, path: row.path, lost: TrackerRefusal.snapshotLost(row.number), root: root,
            into: into)
    }

    /// The folder [path] of commit [commit], unpacked into [into] at the
    /// same path; [lost] when the commit or the folder is not there. A
    /// routine's row (task 426) as a task's.
    static func unpack(commit: String, path: HistoryPath, lost: Error, root: HistoryRoot, into: String) throws {
        guard git() != nil else { throw TrackerRefusal.noGit }
        let row = (commit: commit, path: path.text)
        let failed = TrackerRefusal.writeFailed("could not unpack the snapshot of \(row.path)")
        let top = "\(row.commit):\(row.path)"
        try queue.sync {
            let kind = runNow(["cat-file", "-t", top], root: root)
            guard kind.status == 0 else { throw lost }
            guard text(kind) == "tree", isSafe(row.path) else { throw failed }
            let listed = runNow(["ls-tree", "-r", "-z", top], root: root)
            guard listed.status == 0 else { throw refusal(listed, "ls-tree") }
            var entries: [TreeEntry] = []
            for record in listed.output.split(separator: 0) {
                let line = String(decoding: record, as: UTF8.self)
                guard let tab = line.firstIndex(of: "\t") else { throw failed }
                let fields = line[..<tab].split(separator: " ")
                let path = String(line[line.index(after: tab)...])
                guard fields.count == 3, isSafe(path) else { throw failed }
                entries.append(TreeEntry(mode: String(fields[0]), hash: String(fields[2]), path: path))
            }
            let base = into + "/" + row.path
            try makeFolders(into, row.path, failed)
            let blobs = entries.filter {
                $0.mode != "160000" && !isFinderName(($0.path as NSString).lastPathComponent)
            }
            try withBlobs(root: root, failed) { blob in
                for entry in entries where entry.mode == "160000" {
                    try makeFolders(base, entry.path, failed)
                }
                for entry in blobs {
                    let parent = entry.path.parentPath
                    if !parent.isEmpty { try makeFolders(base, parent, failed) }
                    let path = base + "/" + entry.path
                    switch entry.mode {
                    case "100644", "100755":
                        let file = open(
                            path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,
                            entry.mode == "100755" ? 0o755 : 0o644)
                        guard file >= 0 else { throw failed }
                        defer { close(file) }
                        try blob(entry.hash) { piece in
                            guard writeAll(file, piece) else { throw failed }
                        }
                    case "120000":
                        var target = Data()
                        try blob(entry.hash) { piece in target.append(contentsOf: piece) }
                        guard !target.contains(0),
                            symlink(String(decoding: target, as: UTF8.self), path) == 0
                        else { throw failed }
                    default:
                        throw failed
                    }
                }
            }
        }
    }

    /// One record of `ls-tree -r`: its mode, its object and its path under
    /// the tree listed.
    private struct TreeEntry {
        let mode: String
        let hash: String
        let path: String
    }

    /// Whether `path` stays where it is put: no empty name, no `.` and no
    /// `..` in it.
    static func isSafe(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return !parts.isEmpty && parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    /// Makes every folder of `relative` under `base` that is not there; one
    /// that is there has to be a folder, not a link to one.
    private static func makeFolders(_ base: String, _ relative: String, _ failed: TrackerRefusal) throws {
        var path = base
        for part in relative.split(separator: "/") {
            path += "/" + part
            var info = stat()
            if lstat(path, &info) == 0 {
                guard info.st_mode & S_IFMT == S_IFDIR else { throw failed }
                continue
            }
            guard mkdir(path, 0o755) == 0 else { throw failed }
        }
    }

    /// Writes all of `piece` to `file`.
    private static func writeAll(_ file: Int32, _ piece: UnsafeRawBufferPointer) -> Bool {
        var done = 0
        while done < piece.count {
            let wrote = write(file, piece.baseAddress! + done, piece.count - done)
            if wrote < 0, errno == EINTR { continue }
            guard wrote > 0 else { return false }
            done += wrote
        }
        return true
    }

    /// Runs one `git cat-file --batch` for `body`, on `queue` already: each
    /// call of the function it is handed asks for one blob and passes its
    /// bytes, piece by piece, to the closure given. Git answers each ask
    /// before the next is written, so neither side waits on a full pipe.
    private static func withBlobs(
        root: HistoryRoot, _ failed: TrackerRefusal,
        _ body: ((String, (UnsafeRawBufferPointer) throws -> Void) throws -> Void) throws -> Void
    ) throws {
        guard let git = git() else { throw TrackerRefusal.noGit }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: git)
        process.arguments = fixed(root) + ["cat-file", "--batch"]
        process.currentDirectoryURL = URL(fileURLWithPath: root.path)
        process.environment = historyEnvironment()
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // A git gone early is a refusal here, not a signal that ends the
        // process writing to it.
        #if os(macOS)
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        #endif
        // Linux has no such option for a pipe: the helper ignores SIGPIPE in
        // its `main`, and the tests in their setup.
        runs.withLock { $0[root, default: 0] += 1 }
        do {
            try process.run()
        } catch {
            throw TrackerRefusal.writeFailed("could not start git")
        }
        var finished = false
        defer {
            // The end of the asks ends git; one left on a failure is ended.
            try? input.fileHandleForWriting.close()
            if !finished, process.isRunning { process.terminate() }
            process.waitUntilExit()
            try? output.fileHandleForReading.close()
        }
        var reader = BlobReader(file: output.fileHandleForReading.fileDescriptor)
        try body { hash, take in
            let ask = Data((hash + "\n").utf8)
            let asked = ask.withUnsafeBytes { writeAll(input.fileHandleForWriting.fileDescriptor, $0) }
            guard asked, let header = reader.line() else { throw failed }
            let fields = header.split(separator: " ")
            guard fields.count == 3, fields[0] == hash, fields[1] == "blob", let size = Int(fields[2]), size >= 0
            else { throw failed }
            guard try reader.pass(size, to: take), try reader.pass(1, to: { _ in }) else { throw failed }
        }
        finished = true
    }

    /// Reads what `cat-file --batch` writes: a header line, then so many
    /// bytes of a blob.
    private struct BlobReader {
        let file: Int32
        private var buffer = [UInt8]()
        private var start = 0

        init(file: Int32) {
            self.file = file
        }

        /// Reads more; false at the end or on an error.
        private mutating func fill() -> Bool {
            if start > 0 {
                buffer.removeFirst(start)
                start = 0
            }
            var chunk = [UInt8](repeating: 0, count: 1 << 16)
            while true {
                let got = chunk.withUnsafeMutableBytes { read(file, $0.baseAddress, $0.count) }
                if got < 0, errno == EINTR { continue }
                guard got > 0 else { return false }
                buffer.append(contentsOf: chunk[0..<got])
                return true
            }
        }

        /// The next line, without its newline; nil at the end.
        mutating func line() -> String? {
            var searched = start
            while true {
                if let end = buffer[searched...].firstIndex(of: 0x0A) {
                    let line = String(decoding: buffer[start..<end], as: UTF8.self)
                    start = end + 1
                    return line
                }
                searched = buffer.count - start
                guard fill() else { return nil }
                searched = start + searched
            }
        }

        /// Hands the next `count` bytes to `take`; false when they do not
        /// all come.
        mutating func pass(_ count: Int, to take: (UnsafeRawBufferPointer) throws -> Void) throws -> Bool {
            var left = count
            while left > 0 {
                if start == buffer.count, !fill() { return false }
                let size = min(left, buffer.count - start)
                try buffer[start..<(start + size)].withUnsafeBytes { try take($0) }
                start += size
                left -= size
            }
            return true
        }
    }

    /// The commits that changed `path`, relative to `root`, newest first.
    static func fileLog(_ root: HistoryRoot, path: HistoryPath) -> [String] {
        let asked = run(["log", "--format=%H", "--", path.text], root: root)
        guard asked.status == 0 else { return [] }
        return text(asked).split(separator: "\n").map(String.init)
    }
}
