import Foundation
#if canImport(os)
import os
#endif

/// The facts about a project's code that the tracker learns itself for a
/// reviewer's brief (task 388): which working copy a folder is in, its
/// commit, what is not committed, where the work began and what came into
/// the main branch since. Plain git in the project's folders, each run
/// bounded in time (`TrackerHistory.runInFolder`): a hung git must not
/// hold the tracker's desk.
///
/// A folder outside git, or a Mac without git, is a project without a
/// history of versions (the owner's choice 3A at the design's gate): the
/// answers say so with nil, never with an error. A git that ran and
/// failed throws `TrackerRefusal.gitFailed`.
enum ProjectGit {
    /// How long one run may take. A test shortens it.
    static var seconds: TimeInterval {
        get { limit.withLock { $0 } }
        set { limit.withLock { $0 = newValue } }
    }

    private static let limit = OSAllocatedUnfairLock<TimeInterval>(initialState: 10)

    /// The most uncommitted paths a refusal names.
    static let shownUncommitted = 20

    /// The root of the working copy `folder` is in, or nil outside git.
    static func root(of folder: String) -> String? {
        let run = TrackerHistory.runInFolder(["rev-parse", "--show-toplevel"], folder: folder, seconds: seconds)
        guard run.status == 0 else { return nil }
        let root = text(run)
        return root.hasPrefix("/") ? root : nil
    }

    /// The commit checked out in `root`, or nil before its first commit.
    static func head(_ root: String) -> String? {
        let run = TrackerHistory.runInFolder(["rev-parse", "--verify", "-q", "HEAD"], folder: root, seconds: seconds)
        return run.status == 0 ? text(run) : nil
    }

    /// What in the working copy `root` is not committed: changed tracked
    /// files and untracked ones, whatever the user's
    /// `status.showUntrackedFiles` says (design, round 1, finding 4), the
    /// tracker's own folder left out (round 2, finding 13). At most
    /// `shownUncommitted` paths; `more` is how many were left out.
    static func uncommitted(_ root: String) throws -> (paths: [String], more: Int) {
        let run = TrackerHistory.runInFolder(
            [
                "status", "--porcelain", "--untracked-files=normal", "--", ".",
                ":(exclude)\(TrackerScan.folderName)",
            ], folder: root, seconds: seconds)
        guard run.status == 0 else { throw failure(run, "status") }
        let paths = lines(run).map { String($0.dropFirst(3)) }
        return (Array(paths.prefix(shownUncommitted)), max(0, paths.count - shownUncommitted))
    }

    /// The repository's own folder `root` shares with its other working
    /// copies (`--git-common-dir`), whole: two copies of one repository
    /// share it. Nil outside git.
    static func commonDir(_ root: String) -> String? {
        let run = TrackerHistory.runInFolder(
            ["rev-parse", "--path-format=absolute", "--git-common-dir"], folder: root, seconds: seconds)
        guard run.status == 0 else { return nil }
        let dir = text(run)
        return dir.hasPrefix("/") ? (dir as NSString).standardizingPath : nil
    }

    /// The branch checked out in `root`, nil on a detached `HEAD`.
    static func branch(_ root: String) -> String? {
        let run = TrackerHistory.runInFolder(["symbolic-ref", "-q", "--short", "HEAD"], folder: root, seconds: seconds)
        let name = text(run)
        return run.status == 0 && !name.isEmpty ? name : nil
    }

    /// The best common ancestor of two commits, or nil when they share none.
    static func mergeBase(_ one: String, _ other: String, in root: String) -> String? {
        let run = TrackerHistory.runInFolder(["merge-base", one, other], folder: root, seconds: seconds)
        return run.status == 0 ? text(run) : nil
    }

    /// Whether `ancestor` is `commit` or comes before it.
    static func isAncestor(_ ancestor: String, of commit: String, in root: String) -> Bool {
        TrackerHistory.runInFolder(
            ["merge-base", "--is-ancestor", ancestor, commit], folder: root, seconds: seconds
        ).status == 0
    }

    /// The branch the project's main copy stands on and the commit at its
    /// tip, or nil outside git, before the first commit, or on a detached
    /// `HEAD`.
    static func main(of project: String) -> (branch: String, tip: String)? {
        let branch = TrackerHistory.runInFolder(
            ["symbolic-ref", "-q", "--short", "HEAD"], folder: project, seconds: seconds)
        guard branch.status == 0, let tip = head(project) else { return nil }
        let name = text(branch)
        return name.isEmpty ? nil : (name, tip)
    }

    /// Whether the repository of [folder] has the commit [commit].
    static func has(_ commit: String, in folder: String) -> Bool {
        TrackerHistory.runInFolder(["cat-file", "-e", commit + "^{commit}"], folder: folder, seconds: seconds)
            .status == 0
    }

    /// The branches under [prefixes] by their whole names, each with its tip
    /// and its upstream's whole name, empty without one.
    static func refs(_ prefixes: [String], in folder: String) -> [String: (tip: String, upstream: String)] {
        let run = TrackerHistory.runInFolder(
            ["for-each-ref", "--format=%(refname) %(objectname) %(upstream)"] + prefixes, folder: folder,
            seconds: seconds)
        guard run.status == 0 else { return [:] }
        var out: [String: (tip: String, upstream: String)] = [:]
        for line in lines(run) {
            let parts = line.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
            if parts.count == 3 { out[parts[0]] = (parts[1], parts[2]) }
        }
        return out
    }

    /// The commit branch [branch] stood at by [date], along its first
    /// parents; nil when it has none so old or git fails.
    static func tip(of branch: String, before date: Date, in root: String) -> String? {
        let found = TrackerHistory.runInFolder(
            ["rev-list", "-1", "--first-parent", "--before=\(Int(date.timeIntervalSince1970))", branch, "--"],
            folder: root, seconds: seconds)
        guard found.status == 0 else { return nil }
        let hash = text(found)
        return hash.isEmpty ? nil : hash
    }

    /// The commits of `base..commit` that the main branch's `tip` reaches
    /// too, newest first, each with its subject: work merged into the main
    /// branch since the work began, this task's show or another's work
    /// (design, round 2, finding 1).
    static func merged(from base: String, to commit: String, mainTip tip: String, in root: String) throws
        -> [(commit: String, subject: String)]
    {
        let range = TrackerHistory.runInFolder(
            ["log", "--format=%H %s", "\(base)..\(commit)"], folder: root, seconds: seconds)
        guard range.status == 0 else { throw failure(range, "log") }
        let reached = TrackerHistory.runInFolder(
            ["rev-list", "\(base)..\(tip)"], folder: root, seconds: seconds)
        guard reached.status == 0 else { throw failure(reached, "rev-list") }
        let inMain = Set(lines(reached))
        return lines(range).compactMap { line in
            let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
            guard let hash = parts.first.map(String.init), inMain.contains(hash) else { return nil }
            return (hash, parts.count > 1 ? String(parts[1]) : "")
        }
    }

    private static func text(_ run: TrackerGitRun) -> String {
        String(decoding: run.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func lines(_ run: TrackerGitRun) -> [String] {
        String(decoding: run.output, as: UTF8.self)
            .scalarComponents(separatedBy: "\n")
            .filter { !$0.isEmpty }
    }

    private static func failure(_ run: TrackerGitRun, _ what: String) -> TrackerRefusal {
        let said = run.error.isEmpty ? text(run) : run.error
        return .gitFailed(said.isEmpty ? "git \(what) failed with status \(run.status)" : said)
    }
}
