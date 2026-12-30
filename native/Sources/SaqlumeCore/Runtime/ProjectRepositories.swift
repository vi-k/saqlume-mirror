import Foundation
#if canImport(os)
import os
#endif

/// One repository work of a project's tasks may lie in (task 469).
struct WorkRepository: Equatable, Sendable {
    /// Its main clone, whole: the project's own folder outside git.
    let folder: String
    /// The branch everybody's work comes to there, as the project's list
    /// says it. Nil for the tracker's own repository, whose main branch is
    /// the one its main copy stands on.
    let main: String?
    /// The folder its working copies share; nil outside git.
    let shared: String?
    /// Its line in the project's workflow, nil for the tracker's own.
    var line: Int?
    /// Why the list's row for it does not do.
    var problem: String?

    /// Whether it is the repository the tracker lies in.
    var isOwn: Bool { line == nil }
}

/// The repositories of one project: its own and those its workflow lists
/// (task 469). Made for one call and asked off the daemon's turn: every
/// answer is git's, taken when it is first needed and kept.
final class ProjectRepositories: Sendable {
    /// The folder the tracker lies in; the list's paths go from it.
    let project: String
    let listed: TrackerRepositories?
    /// Why the project's own workflow is not in effect, and its list with it.
    let unread: TrackerWorkflowIssue?

    private struct Known: Sendable {
        var own: WorkRepository?
        var rows: [Row]?
        var trunks: [String: Trunk?] = [:]
    }

    /// A row of the list as the disk has it.
    private struct Row: Sendable {
        let line: Int
        let repository: WorkRepository?
        /// Why the folder it names is no repository to look in.
        let problem: String?
    }

    private let known = OSAllocatedUnfairLock<Known>(initialState: Known())

    init(project: String, listed: TrackerRepositories? = nil, unread: TrackerWorkflowIssue? = nil) {
        self.project = project
        self.listed = listed
        self.unread = unread
    }

    convenience init(project: String, choice: TrackerWorkflowChoice) {
        self.init(
            project: project, listed: choice.repositories,
            unread: choice.files.first { $0.origin == .project && $0.exists }?.problem)
    }

    /// Whether the project lists others: which copy a task is done in is
    /// then never guessed.
    var hasOthers: Bool { !(listed?.rows.isEmpty ?? true) }

    // MARK: The repositories

    /// The one the tracker lies in.
    var own: WorkRepository {
        if let own = known.withLock({ $0.own }) { return own }
        let root = ProjectGit.root(of: project)
        let made = WorkRepository(folder: root ?? project, main: nil, shared: root.flatMap(ProjectGit.commonDir))
        known.withLock { $0.own = made }
        return made
    }

    private var rows: [Row] {
        if let rows = known.withLock({ $0.rows }) { return rows }
        var made: [Row] = []
        for row in listed?.rows ?? [] { made.append(look(row, after: made)) }
        let rows = made
        known.withLock { $0.rows = rows }
        return rows
    }

    private func look(_ row: TrackerRepositories.Row, after before: [Row]) -> Row {
        func no(_ problem: String) -> Row { Row(line: row.line, repository: nil, problem: row.problem ?? problem) }
        guard !row.path.isEmpty else { return no("The repository has no path.") }
        let path = Self.whole(row.path, from: project)
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue else {
            return no("There is no folder \(path).")
        }
        guard let root = ProjectGit.root(of: path), let shared = ProjectGit.commonDir(root) else {
            return no("The folder \(path) is no git repository.")
        }
        if shared == own.shared { return no("\"\(row.path)\" is the repository the tracker itself lies in.") }
        if before.contains(where: { $0.repository?.shared == shared }) {
            return no("The repository \"\(row.path)\" is named twice.")
        }
        // A row may name any copy; the work is told by the main clone, its
        // path in git's own words, as every copy's root is.
        let main = (shared as NSString).lastPathComponent == ".git" ? shared.parentPath : root
        let folder = main == root ? root : ProjectGit.root(of: main) ?? root
        var made = WorkRepository(folder: folder, main: row.main, shared: shared, line: row.line, problem: row.problem)
        if made.problem == nil, let main = row.main, trunk(of: made) == nil {
            made.problem = "The repository \"\(row.path)\" has no branch \(main), its own or a remote's."
        }
        return Row(line: row.line, repository: made, problem: nil)
    }

    private static func whole(_ path: String, from project: String) -> String {
        let path = (path as NSString).expandingTildeInPath
        return ((path.hasPrefix("/") ? path : project + "/" + path) as NSString).standardizingPath
    }

    /// Those there are to look in, the tracker's own first.
    var all: [WorkRepository] { [own] + rows.compactMap(\.repository) }

    /// What does not do in the list by what is on the disk; what does not by
    /// its words alone the workflow says itself.
    func problems() -> [TrackerWorkflowIssue] {
        let said = Set((listed?.rows ?? []).filter { $0.problem != nil }.map(\.line))
        return rows.compactMap { row in
            guard !said.contains(row.line), let problem = row.problem ?? row.repository?.problem else { return nil }
            return TrackerWorkflowIssue(line: row.line, message: problem)
        }
    }

    // MARK: A copy

    struct Copy: Equatable, Sendable {
        /// Its root.
        let root: String
        let repository: WorkRepository
    }

    /// The working copy [folder] is in; nil for one of no repository of the
    /// project. Outside git the project has one copy, its folder.
    func copy(of folder: String) -> Copy? {
        guard folder.hasPrefix("/") else { return nil }
        guard let root = ProjectGit.root(of: folder) else {
            return own.shared == nil ? Copy(root: project, repository: own) : nil
        }
        // Without a list a project outside git takes whatever is named for
        // its one copy, as it always did.
        if own.shared == nil, !hasOthers { return Copy(root: project, repository: own) }
        guard let shared = ProjectGit.commonDir(root),
            let repository = shared == own.shared ? own : rows.compactMap(\.repository).first(where: { $0.shared == shared })
        else { return nil }
        return Copy(root: root, repository: repository)
    }

    /// As [copy(of:)], refused when there is none, and when the list's row
    /// for its repository does not do.
    func find(_ folder: String) throws -> Copy {
        var isFolder: ObjCBool = false
        let isThere = FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder) && isFolder.boolValue
        guard isThere || own.shared == nil, let copy = copy(of: folder) else {
            throw TrackerRefusal.briefFolder(folder, among: isThere ? unseen() : [])
        }
        if let problem = copy.repository.problem {
            throw TrackerRefusal.repositoryBroken(copy.repository.folder, line: copy.repository.line ?? 0, problem)
        }
        return copy
    }

    /// The rows no copy can be matched with, each with its line and why: a
    /// copy refused as a stranger's may be of one of them.
    private func unseen() -> [String] {
        if let unread {
            return ["the project's .saqlume/tracker/workflow.md is not in effect, line \(unread.line): \(unread.message)"]
        }
        return rows.compactMap { row in row.problem.map { "line \(row.line): \($0)" } }
    }

    // MARK: The main branch

    struct Trunk: Equatable, Sendable {
        /// The branch by its whole name, whose tip is [tip].
        let ref: String
        let tip: String
        /// Every ref everybody's work comes to there, the local one first.
        let refs: [String]
    }

    /// Where the main branch of [repository] stands; nil when it has none.
    /// Of one the project lists it is the branch the list names, wherever
    /// its main clone stands: the local one, or the server's when there is
    /// no local or the local is behind it.
    func trunk(of repository: WorkRepository) -> Trunk? {
        if let kept = known.withLock({ $0.trunks[repository.folder] }) { return kept }
        let made = Self.read(repository)
        known.withLock { $0.trunks[repository.folder] = .some(made) }
        return made
    }

    private static func read(_ repository: WorkRepository) -> Trunk? {
        let folder = repository.folder
        guard let main = repository.main else {
            guard repository.isOwn, let main = ProjectGit.main(of: folder) else { return nil }
            return Trunk(ref: "refs/heads/" + main.branch, tip: main.tip, refs: ["refs/heads/" + main.branch])
        }
        let local = "refs/heads/" + main
        let refs = ProjectGit.refs(["refs/heads", "refs/remotes"], in: folder)
        let upstream = refs[local]?.upstream ?? ""
        let remotes = refs.keys.filter { ref in
            let parts = ref.split(separator: "/", maxSplits: 3)
            return ref.hasPrefix("refs/remotes/") && parts.count == 4 && parts[3] == main
        }.sorted { ($0.hasPrefix("refs/remotes/origin/") ? 0 : 1, $0) < ($1.hasPrefix("refs/remotes/origin/") ? 0 : 1, $1) }
        let server = upstream.hasPrefix("refs/remotes/") && refs[upstream] != nil ? upstream : remotes.first
        guard let there = server, let tip = refs[there]?.tip else {
            return refs[local].map { Trunk(ref: local, tip: $0.tip, refs: [local]) }
        }
        guard let own = refs[local]?.tip else { return Trunk(ref: there, tip: tip, refs: [there]) }
        return own == tip || ProjectGit.isAncestor(tip, of: own, in: folder)
            ? Trunk(ref: local, tip: own, refs: [local, there]) : Trunk(ref: there, tip: tip, refs: [local, there])
    }

    /// The first of the repositories that has [commit], the tracker's own
    /// first; nil when none has.
    func holder(of commit: String) -> WorkRepository? {
        all.first { $0.shared != nil && ProjectGit.has(commit, in: $0.folder) }
    }
}
