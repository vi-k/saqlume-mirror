#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// What `saqlume-run --land` was asked: which branch, into which, and how it
/// takes in what is new there.
struct LandingOrder: Equatable, Sendable {
    let branch: String
    let into: String
    let by: LandingRule.Way
}

/// How a landing ended without the branch in its target, or why it did not
/// begin: the code of `saqlume-run --land` and the words for the session.
struct LandingEnd: Error, Equatable {
    /// It cannot be taken; the words say why.
    static let refused: Int32 = 2
    static let conflict: Int32 = 9
    static let red: Int32 = 10

    let code: Int32
    let words: String

    static func refused(_ words: String) -> LandingEnd { LandingEnd(code: refused, words: words) }
}

/// The repository a landing is in, as its git tells of it.
struct LandingRepository {
    struct Copy: Equatable {
        let path: String
        let branch: String?
        let detached: Bool
    }

    /// Where a branch and its target stand, found fit for landing.
    struct Ready: Equatable {
        let copy: String
        let tip: String
        let target: String
        /// The target has the branch already.
        let landed: Bool
    }

    let shell: LandingShell
    /// A folder of the repository.
    let folder: String

    // MARK: - Branches and copies

    /// The branches by their exact names: a Mac's file system finds
    /// `refs/heads/Epic` where the branch is `epic`.
    func branches() throws -> [String: String] {
        let run = try shell.git(["for-each-ref", "--format=%(objectname) %(refname)", "refs/heads"], in: folder)
        guard run.code == 0 else { throw LandingEnd.refused("\(folder) is in no git repository") }
        var out: [String: String] = [:]
        for line in run.lines {
            let parts = line.split(separator: " ", maxSplits: 1)
            if parts.count == 2 { out[String(parts[1].dropFirst("refs/heads/".count))] = String(parts[0]) }
        }
        return out
    }

    func tip(of branch: String) throws -> String {
        guard let tip = try branches()[branch] else { throw Self.noBranch(branch) }
        return tip
    }

    /// The branch checked out where the session stands.
    func current() throws -> String {
        let run = try shell.git(["symbolic-ref", "-q", "--short", "HEAD"], in: folder)
        if run.code == 0, !run.text.isEmpty { return run.text }
        let git = try shell.git(["rev-parse", "--absolute-git-dir"], in: folder)
        guard git.code == 0 else { throw LandingEnd.refused("\(folder) is in no git repository") }
        if let standing = Self.standing(in: git.text), let branch = standing.branch {
            throw Self.unfinished(branch, standing, copy: folder)
        }
        throw LandingEnd.refused("no branch is checked out in \(folder): name the one to land")
    }

    func copies() throws -> [Copy] {
        let run = try shell.git(["worktree", "list", "--porcelain"], in: folder)
        guard run.code == 0 else { throw LandingEnd.refused(run.said) }
        var out: [Copy] = []
        var path: String?
        var branch: String?
        var detached = false
        func close() {
            if let path { out.append(Copy(path: path, branch: branch, detached: detached)) }
            (path, branch, detached) = (nil, nil, false)
        }
        for line in String(decoding: run.output, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("worktree ") {
                close()
                path = String(line.dropFirst("worktree ".count))
            } else if line.hasPrefix("branch refs/heads/") {
                branch = String(line.dropFirst("branch refs/heads/".count))
            } else if line == "detached" {
                detached = true
            }
        }
        close()
        // One deleted by hand is on the list till git forgets it.
        return out.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// The copy where `branch` stands in the middle of a rebase or a bisect:
    /// it is checked out nowhere then.
    private func middle(of branch: String, among copies: [Copy]) throws -> (Copy, Standing)? {
        for copy in copies where copy.detached {
            if let standing = Self.standing(in: try gitFolder(copy.path)), standing.branch == branch { return (copy, standing) }
        }
        return nil
    }

    /// Refuses when `branch` stands in the middle of a rebase or a bisect:
    /// moved under one, it is put back by the `--abort`.
    func notInTheMiddle(of branch: String, among known: [Copy]? = nil) throws {
        if let (copy, standing) = try middle(of: branch, among: known ?? copies()) {
            throw Self.unfinished(branch, standing, copy: copy.path)
        }
    }

    private func gitFolder(_ copy: String) throws -> String {
        try shell.git(["rev-parse", "--absolute-git-dir"], in: copy).text
    }

    func commonFolder() throws -> String {
        let run = try shell.git(["rev-parse", "--path-format=absolute", "--git-common-dir"], in: folder)
        guard run.code == 0 else { throw LandingEnd.refused("\(folder) is in no git repository") }
        return run.text
    }

    // MARK: - An operation not finished

    struct Standing: Equatable {
        /// What it is, `rebase`, and the branch it is of, where git says.
        let what: String
        let branch: String?
        /// The words of git that put the copy back.
        let undo: String
    }

    /// The operation that stands unfinished in a copy, by its git folder.
    static func standing(in git: String) -> Standing? {
        func text(_ name: String) -> String? {
            (try? String(contentsOfFile: "\(git)/\(name)", encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func isThere(_ name: String) -> Bool { FileManager.default.fileExists(atPath: "\(git)/\(name)") }
        func branch(_ name: String?) -> String? {
            name.map { $0.hasPrefix("refs/heads/") ? String($0.dropFirst("refs/heads/".count)) : $0 }
        }
        for folder in ["rebase-merge", "rebase-apply"] where isThere(folder) {
            if folder == "rebase-apply", isThere("rebase-apply/applying") {
                return Standing(what: "am", branch: nil, undo: "am --abort")
            }
            return Standing(what: "rebase", branch: branch(text("\(folder)/head-name")), undo: "rebase --abort")
        }
        for (file, what) in [("MERGE_HEAD", "merge"), ("CHERRY_PICK_HEAD", "cherry-pick"), ("REVERT_HEAD", "revert")]
        where isThere(file) {
            return Standing(what: what, branch: nil, undo: "\(what) --abort")
        }
        if isThere("BISECT_START") { return Standing(what: "bisect", branch: branch(text("BISECT_START")), undo: "bisect reset") }
        return nil
    }

    private static func unfinished(_ branch: String, _ standing: Standing, copy: String) -> LandingEnd {
        .refused("\(branch) stands in the middle of a \(standing.what) in \(copy). If nobody is at it there, a landing that "
            + "was killed left it: put it back with `git -C \"\(copy)\" \(standing.undo)`")
    }

    private static func noBranch(_ branch: String) -> LandingEnd { .refused("there is no branch \(branch)") }

    // MARK: - Fit for landing

    /// Whether the order can be done as things are; asked before the queue, not
    /// to wait for nothing, and again in the place. `inPlace` looks at the
    /// target too, which another landing may be at till then.
    func ready(_ order: LandingOrder, defaultBranch: String, inPlace: Bool) throws -> Ready {
        let branches = try branches()
        guard let tip = branches[order.branch] else { throw Self.noBranch(order.branch) }
        guard let target = branches[order.into] else { throw Self.noBranch(order.into) }
        guard order.branch != order.into else { throw LandingEnd.refused("\(order.branch) is the branch it would land in") }
        if try isAncestor(tip, of: target) { return Ready(copy: folder, tip: tip, target: target, landed: true) }
        if order.by == .rebase, order.branch == defaultBranch {
            throw LandingEnd.refused(
                "\(order.branch) is the project's main branch: a rebase would change commits others stand on. "
                    + "Land it with --by merge")
        }
        let copies = try copies()
        guard let copy = copies.first(where: { $0.branch == order.branch }) else {
            if let (copy, standing) = try middle(of: order.branch, among: copies) {
                throw Self.unfinished(order.branch, standing, copy: copy.path)
            }
            throw LandingEnd.refused(
                "\(order.branch) is checked out in no working copy; a landing needs one, to check the branch in: git worktree add")
        }
        if let standing = Self.standing(in: try gitFolder(copy.path)) {
            throw Self.unfinished(order.branch, standing, copy: copy.path)
        }
        try clean(copy.path)
        if order.by == .rebase, try !isAncestor(target, of: tip) {
            let merges = try shell.git(["rev-list", "--count", "--merges", "\(target)..\(tip)"], in: folder)
            if merges.code == 0, merges.text != "0" {
                throw LandingEnd.refused(
                    "\(order.branch) has merge commits (\(merges.text)) that \(order.into) has not: a rebase drops them, and "
                        + "what was mended in them by hand with them. Land it with --by merge")
            }
        }
        if inPlace { try notInTheMiddle(of: order.into, among: copies) }
        return Ready(copy: copy.path, tip: tip, target: target, landed: false)
    }

    /// No tracked file of the copy is changed.
    func clean(_ copy: String) throws {
        let run = try shell.git(["--no-optional-locks", "status", "--porcelain", "--untracked-files=no"], in: copy)
        guard run.code == 0 else { throw LandingEnd.refused(run.said) }
        guard run.output.isEmpty else {
            let edits = String(decoding: run.output, as: UTF8.self).split(separator: "\n").map(String.init)
            throw LandingEnd.refused(
                "\(copy) has edits; commit them first, and leave the copy alone while it lands:\n" + LandingReport.list(edits))
        }
    }

    func isAncestor(_ one: String, of other: String) throws -> Bool {
        try shell.git(["merge-base", "--is-ancestor", one, other], in: folder).code == 0
    }

    func mergeBase(_ one: String, _ other: String) throws -> String? {
        let run = try shell.git(["merge-base", one, other], in: folder)
        return run.code == 0 ? run.text : nil
    }

    func subject(_ commit: String) throws -> String {
        try shell.git(["log", "-1", "--format=%h %s", commit], in: folder).text
    }

    /// Paths from the copy's root and all of them, wherever in it the session
    /// stands and whatever the owner's `diff.relative` is.
    private static let wholeCopy = ["-c", "diff.relative=false"]

    /// The files that differ between two commits, a renamed one by both names.
    func changed(from one: String, to other: String, filter: String? = nil) throws -> [String] {
        let run = try shell.git(
            Self.wholeCopy + ["diff", "--name-only", "-z", "--no-renames"] + (filter.map { ["--diff-filter=\($0)"] } ?? []) + [one, other],
            in: folder)
        guard run.code == 0 else { throw LandingEnd.refused(run.said) }
        return run.paths
    }

    // MARK: - Files git does not keep

    /// Every path the commits of `from..to` add, taken away again later or not.
    func added(from: String, to: String) throws -> [String] {
        let run = try shell.git(
            Self.wholeCopy + ["log", "--format=", "--name-only", "-z", "--no-renames", "--diff-filter=A", "\(from)..\(to)"], in: folder)
        guard run.code == 0 else { throw LandingEnd.refused(run.said) }
        return run.paths
    }

    /// Refuses when files that `commit` is about to write into `copy` lie there
    /// already and git does not keep them: it writes over an ignored one with
    /// no word. One that is the same loses nothing.
    func spareUntracked(_ incoming: [String], in copy: String, from commit: String) throws {
        var there: [String: String] = [:]
        for path in Set(incoming) {
            if let found = Self.lying(path, in: copy) { there[found] = path }
        }
        var lost: [String] = []
        let candidates = there.keys.sorted()
        for start in stride(from: 0, to: candidates.count, by: 200) {
            let part = candidates[start..<min(start + 200, candidates.count)]
            let run = try shell.git(["ls-files", "-o", "-z", "--"] + part.map { ":(literal,icase)\($0)" }, in: copy)
            guard run.code == 0 else { throw LandingEnd.refused(run.said) }
            for path in run.paths {
                if incoming.contains(path) {
                    let mine = try shell.git(["hash-object", "--path=\(path)", "--", path], in: copy)
                    let theirs = try shell.git(["rev-parse", "--verify", "-q", "\(commit):\(path)"], in: copy)
                    if mine.code == 0, theirs.code == 0, mine.text == theirs.text { continue }
                }
                lost.append(path)
            }
        }
        guard !lost.isEmpty else { return }
        throw LandingEnd.refused(
            "git does not keep these files of \(copy), and the landing would write over them; move them away first:\n"
                + LandingReport.list(lost.sorted()))
    }

    /// What lies in the way of `path`: itself, or a file where it has a folder.
    private static func lying(_ path: String, in copy: String) -> String? {
        var part = ""
        let names = path.split(separator: "/")
        for (index, name) in names.enumerated() {
            part += part.isEmpty ? String(name) : "/\(name)"
            var info = stat()
            guard lstat("\(copy)/\(part)", &info) == 0 else { return nil }
            if index == names.count - 1 || (info.st_mode & S_IFMT) != S_IFDIR { return part }
        }
        return nil
    }
}
