import Foundation

/// The branches everybody's work comes to (task 452), and where each stood
/// at a moment: what is in one is not a task's only for being in its copy.
struct Trunks: Sendable {
    struct Trunk: Sendable {
        /// The whole name, `refs/heads/main`.
        let name: String
        /// Where it stands now.
        let tip: String
        let journal: RefJournal
    }

    let trunks: [Trunk]

    var tips: [String] { trunks.map(\.tip) }

    /// The trunks of a repository, [named] by their whole names among them:
    /// the branch its main copy stands on, or the one the project lists for
    /// it (task 469). They are the remote's main branch and the local
    /// one of its name, or the local `main` and `master` where there is no
    /// remote, each with its upstream. The branch of the main copy is one
    /// too when the work goes on in a copy of its own: a project with one
    /// copy has the work itself on it.
    static func read(git: ChangeGit, named: [String]) throws -> Trunks {
        var names: [String] = []
        for remote in try git.lines(["for-each-ref", "--format=%(symref)", "refs/remotes/*/HEAD"]) {
            names.append(remote)
            let parts = remote.split(separator: "/", maxSplits: 3)
            if parts.count == 4 { names.append("refs/heads/" + parts[3]) }
        }
        if names.isEmpty { names = ["refs/heads/main", "refs/heads/master"] }
        names += named
        var tips: [String: (tip: String, upstream: String)] = [:]
        for line in try git.lines(["for-each-ref", "--format=%(refname) %(objectname) %(upstream)", "refs/heads", "refs/remotes"]) {
            let parts = line.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
            if parts.count == 3 { tips[parts[0]] = (parts[1], parts[2]) }
        }
        names += names.compactMap { tips[$0]?.upstream }
        var seen: Set<String> = []
        return Trunks(
            trunks: try names.compactMap { name in
                guard seen.insert(name).inserted, let tip = tips[name]?.tip else { return nil }
                return Trunk(name: name, tip: tip, journal: try RefJournal.read(name, git: git))
            })
    }

    /// Where each stood at [at], with [commit] not yet on it. One whose
    /// journal does not go back so far answers by the times of its commits.
    func stood(at: Int, before commit: String? = nil, git: ChangeGit) throws -> [String] {
        try trunks.compactMap { trunk in
            if let known = commit.map({ trunk.journal.value(at: at, before: $0) }) ?? trunk.journal.value(at: at) {
                return known
            }
            let found = try git.line(["rev-list", "-1", "--first-parent", "--before=\(at)", trunk.tip, "--"])
            return found.isEmpty || found == commit ? nil : found
        }
    }
}
