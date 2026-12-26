import Foundation

/// A commit by what survives its being written again: a rebase keeps the
/// author, the time they wrote it and the subject.
struct CommitKey: Hashable, Codable, Sendable {
    let at: Int
    let email: String
    let subject: String
}

struct CommitFacts: Equatable, Sendable {
    let hash: String
    let parents: [String]
    let key: CommitKey
    let committed: Int
}

/// A time a session held the task: from taking it to letting it go. What is
/// done in the copy between two of them is not the task's.
struct WorkSpan: Codable, Equatable, Sendable {
    /// `HEAD` of the copy at its start; empty before the first commit.
    var head: String
    /// The copy's tree at its start with what was not committed.
    var tree: String?
    var start: Int
    /// Nil while it goes on.
    var end: Int?
    /// The copy's tree at its end.
    var endTree: String?

    func contains(_ at: Int) -> Bool { at >= start && end.map { at <= $0 } ?? true }
}

/// Which commits are the task's (task 452), by the journal of its copy's
/// `HEAD`: git writes there every commit made in the copy, whatever its
/// message says.
struct TaskOwnership: Equatable, Sendable {
    /// The task's commits, those a rebase left behind among them, in the
    /// order they came.
    private(set) var own: [String] = []
    private(set) var ownKeys: Set<CommitKey> = []

    /// Commits that lay in the copy over the main branch when a span began
    /// and are not the task's, by key: a rebase writes them again.
    private(set) var prior: [CommitKey: String] = [:]

    /// Whether commits were merged into a main branch right in the copy, by
    /// a session that said no other: whose they are cannot be told.
    private(set) var isDoubtful = false

    private var ownSet: Set<String> = []

    func isOwn(_ commit: CommitFacts) -> Bool {
        priorOriginal(of: commit) == nil && (ownSet.contains(commit.hash) || ownKeys.contains(commit.key))
    }

    /// The commit of before the task that [commit] is a rewriting of. An
    /// amended message still leaves the author and the time.
    func priorOriginal(of commit: CommitFacts) -> String? {
        if let same = prior[commit.key] { return same }
        guard !ownKeys.contains(commit.key) else { return nil }
        let alike = prior.filter { $0.key.at == commit.key.at && $0.key.email == commit.key.email }
        return alike.count == 1 ? alike.first?.value : nil
    }

    /// [known] are the task's commits found before, kept as the journal
    /// goes with its copy; [claimed], those of the project's other tasks.
    static func read(
        journal: RefJournal, spans: [WorkSpan], trunks: Trunks, known: [String] = [], claimed: Set<String> = [],
        git: ChangeGit
    ) throws -> TaskOwnership {
        var made = TaskOwnership()
        let email = try authorEmail(git)
        // Rewritten by a rebase, a commit of others that the main branches
        // do not have stays theirs.
        var foreignKeys: Set<CommitKey> = []
        for fact in try facts(of: known, git: git) { made.add(fact) }
        // Asked of git at once: a long work has a hundred entries, and a run
        // for each was most of the wait.
        let writtenFacts = Dictionary(
            try facts(of: written(journal, spans: spans).sorted(), git: git).map { ($0.hash, $0) }, uniquingKeysWith: { $1 })

        for span in spans {
            if !span.head.isEmpty {
                let lying = try git.attempt(
                    ["log", "--format=" + Self.format, span.head, "--not"] + (try trunks.stood(at: span.start, git: git)))
                guard lying.status == 0 else { throw ChangeGitError(what: "log", said: lying.error) }
                // The commit the copy stands on too, a main branch's or not:
                // an amend writes it again.
                for fact in Self.parse(lying.output) + (try facts(of: [span.head], git: git))
                where !made.ownSet.contains(fact.hash) && !made.ownKeys.contains(fact.key) {
                    made.prior[fact.key] = fact.hash
                }
            }
            for entry in journal.entries where span.contains(entry.at) && entry.new != entry.old {
                try made.take(
                    entry, fact: writtenFacts[entry.new], span: span, trunks: trunks, email: email, claimed: claimed,
                    foreignKeys: &foreignKeys, git: git)
            }
        }
        if journal.entries.isEmpty {
            try made.takeWithoutJournal(spans: spans, trunks: trunks, email: email, claimed: claimed, git: git)
        }
        return made
    }

    /// Git was told to keep no journal (`core.logAllRefUpdates`): the task's
    /// is what its branch has over the main ones. On a main branch itself the
    /// author and the time are all there is to go by, and it is said so.
    private mutating func takeWithoutJournal(
        spans: [WorkSpan], trunks: Trunks, email: String?, claimed: Set<String>, git: ChangeGit
    ) throws {
        let name = try git.attempt(["symbolic-ref", "-q", "HEAD"])
        let branch = String(decoding: name.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let onTrunk = trunks.trunks.contains { $0.name == branch }
        let before = spans.map(\.head).filter { !$0.isEmpty }
        let found = try git.attempt(
            ["log", "--reverse", "--format=" + Self.format, "HEAD", "--not"] + before + (onTrunk ? [] : trunks.tips))
        // Before the first commit there is nothing to list.
        guard found.status == 0 else { return }
        for fact in Self.parse(found.output)
        where spans.contains(where: { $0.contains(fact.committed) }) && priorOriginal(of: fact) == nil
            && !claimed.contains(fact.hash)
        {
            if onTrunk {
                if let email, email != fact.key.email { continue }
                if !ownSet.contains(fact.hash) { isDoubtful = true }
            }
            add(fact)
        }
    }

    private mutating func add(_ fact: CommitFacts) {
        guard ownSet.insert(fact.hash).inserted else { return }
        own.append(fact.hash)
        ownKeys.insert(fact.key)
    }

    private mutating func take(
        _ entry: RefJournal.Entry, fact: CommitFacts?, span: WorkSpan, trunks: Trunks, email: String?, claimed: Set<String>,
        foreignKeys: inout Set<CommitKey>, git: ChangeGit
    ) throws {
        switch Self.action(entry.message) {
        case .made:
            // One of before the task amended is still that one; what the
            // amend put in is told apart by `ForeignTree`.
            if let fact, priorOriginal(of: fact) == nil { add(fact) }
        case .rewritten:
            if let fact, priorOriginal(of: fact) == nil, !foreignKeys.contains(fact.key) { add(fact) }
        case let .brought(merge):
            guard let old = entry.old else { return }
            // Merged in the copy that stands on a main branch: that branch
            // has them this very second.
            let onTrunk = trunks.trunks.contains { trunk in
                trunk.journal.entries.contains {
                    $0.new == entry.new && $0.old == entry.old && abs($0.at - entry.at) <= 1
                }
            }
            let has = try trunks.stood(at: entry.at, before: onTrunk ? entry.new : nil, git: git)
            let found = try git.attempt(["log", "--format=" + Self.format, entry.new, "--not", old] + has)
            // Its objects may be gone with a branch: nothing is known then.
            guard found.status == 0 else { return }
            for fact in Self.parse(found.output) {
                let isTheirs = email.map { $0 != fact.key.email } ?? false
                let isOld = !merge && fact.committed < span.start
                if isTheirs || isOld || claimed.contains(fact.hash) || priorOriginal(of: fact) != nil {
                    if !ownKeys.contains(fact.key) { foreignKeys.insert(fact.key) }
                } else {
                    if onTrunk, fact.hash != entry.new || fact.parents.count < 2, !ownSet.contains(fact.hash) {
                        isDoubtful = true
                    }
                    add(fact)
                }
            }
        }
    }

    enum Action: Equatable {
        /// A new commit made in the copy.
        case made
        /// One a rebase wrote again.
        case rewritten
        /// The copy came to stand on commits made elsewhere.
        case brought(merge: Bool)

        /// Whether the entry is of a commit written in the copy.
        var isWritten: Bool { self == .made || self == .rewritten }
    }

    /// What an entry of the journal says was done: `commit (amend): …`,
    /// `rebase -i (pick): …`, `merge topic: Fast-forward`.
    static func action(_ message: String) -> Action {
        let head = message.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
        let word = head.split(separator: "(").dropFirst().first?.prefix { $0 != ")" } ?? ""
        let verb = head.prefix { $0 != " " && $0 != "(" }
        if head.contains("rebase") {
            let moves: Set<Substring> = ["start", "finish", "abort", "reset", "checkout"]
            if moves.contains(word) || (word.isEmpty && verb != "rebase") || head.hasPrefix("rebase finished") {
                return .brought(merge: false)
            }
            return .rewritten
        }
        switch verb {
        case "commit", "cherry-pick", "revert", "am", "initial": return .made
        case "merge", "pull": return .brought(merge: true)
        default: return .brought(merge: false)
        }
    }

    /// The commits the journal of a copy says were written in it, not
    /// brought there, while [spans] went on.
    static func written(_ journal: RefJournal, spans: [WorkSpan]) -> Set<String> {
        Set(journal.entries.filter { entry in
            action(entry.message).isWritten && entry.new != entry.old && spans.contains { $0.contains(entry.at) }
        }.map(\.new))
    }

    // MARK: Facts

    static let format = "%H%x00%P%x00%at%x00%ae%x00%ct%x00%s"

    static func parse(_ output: Data) -> [CommitFacts] {
        String(decoding: output, as: UTF8.self).scalarComponents(separatedBy: "\n").compactMap { line in
            let parts = line.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 6, let at = Int(parts[2]), let committed = Int(parts[4]) else { return nil }
            return CommitFacts(
                hash: parts[0], parents: parts[1].split(separator: " ").map(String.init),
                key: CommitKey(at: at, email: parts[3], subject: parts[5]), committed: committed)
        }
    }

    /// The facts of [commits], in their order; one git no longer has is
    /// left out.
    static func facts(of commits: [String], git: ChangeGit) throws -> [CommitFacts] {
        guard !commits.isEmpty else { return [] }
        let run = try git.attempt(
            ["log", "--no-walk=unsorted", "--ignore-missing", "--format=" + format, "--stdin"],
            input: Data(commits.map { $0 + "\n" }.joined().utf8))
        guard run.status == 0 else { throw ChangeGitError(what: "log", said: run.error) }
        return parse(run.output)
    }

    /// Whose name the copy commits under; nil when git was told none.
    private static func authorEmail(_ git: ChangeGit) throws -> String? {
        let run = try git.attempt(["config", "user.email"])
        let email = String(decoding: run.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return run.status == 0 && !email.isEmpty ? email : nil
    }
}
