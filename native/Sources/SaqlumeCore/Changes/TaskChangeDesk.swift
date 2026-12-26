import Foundation

/// A boundary of a task's work as the helper meets it, the copy taken
/// already.
struct ChangeMoment: Sendable {
    enum Move: Equatable, Sendable {
        case boundary(ChangeBoundaryKind)
        /// The session let the task go: the work stops, and nothing is
        /// parted there.
        case release
        /// Nothing happened but that the session named its copy.
        case copy
    }

    let move: Move
    var stage: String?
    var round: Int?
    var returned = false
    var brief: Int?
    /// The packet of the owner's comments of a rework.
    var packet: Int?
    let at: Int
    let root: String?
    var isNamed = false
    var isShared = false
    var capture: ChangeCapture?
    /// Why there is no capture.
    var failed: String?
}

/// What the tracker itself has of a task that began before its changes were
/// kept.
struct OldTask: Equatable, Sendable {
    struct Mark: Equatable, Sendable {
        let kind: ChangeBoundaryKind
        var stage: String?
        var round: Int?
        var returned = false
        var brief: Int?
        /// The commit of a review's brief.
        var commit: String?
        let at: Int
        var documents: [String: Data] = [:]
    }

    /// When a session first took it.
    let started: Int
    /// The rounds of review, the returns and the closing, in order.
    var marks: [Mark]
}

/// One changed file between two states of a task's work.
struct ChangedFile: Equatable, Sendable {
    enum Status: String, Sendable { case added, modified, deleted, renamed }

    let path: String
    var oldPath: String?
    let status: Status
    var added = 0
    var removed = 0
    /// Its blobs on both sides, nil where it is not.
    var old: String?
    var new: String?
    var isDocument = false
    /// Others' lines are among the shown.
    var isMixed = false
    var isBinary = false
    /// A new file too large to have been kept.
    var isLarge = false
}

/// Which two states are compared.
enum ChangeRange: Equatable, Sendable {
    /// Between two boundaries by their ids, nil for the copy as it is.
    case between(Int, Int?)
    /// What is not committed.
    case uncommitted
}

/// What the tab shows of a task besides the files.
struct TaskChangeSummary: Sendable {
    struct Stretch: Equatable, Sendable {
        let from: ChangeBoundary
        /// Nil for the copy as it is.
        let to: ChangeBoundary?
        var count: ChangeCount
        /// A boundary between them has no state, and two stretches are one.
        var isJoined = false
        /// Others worked in the same copy by its end.
        var isShared = false
        /// What was not committed at one of its ends is not known.
        var isBare = false
        /// The state it should end or begin at was not kept, and what was
        /// done past the one it has is not in it.
        var isCut = false
    }

    var stretches: [Stretch] = []
    /// The whole task; nil where the rounds of review are all there is.
    var total: Stretch?
    var uncommitted: ChangeCount?
    /// Others are at work in the copy now.
    var isUncommittedShared = false
    /// The task was at work, and of its states there are not two kept to
    /// compare.
    var isLost = false
    var isOld = false
    var hasReviewsOnly = false
    var hasCode = true
    /// Nobody named the copy, and in a project of several repositories it is
    /// not guessed.
    var isUnnamed = false
    /// Where the files' blobs are read: the folder git runs in, and the two
    /// folders of objects.
    var repository = ""
    var objects = ""
    var alternates = ""
    var root: String?
}

/// Keeps the changes of one project's tasks and answers of them (task 452).
/// Everything here waits on git: the caller runs one at a time for a
/// project, off the daemon's own turn.
struct TaskChangeDesk: Sendable {
    /// The helper's folder.
    let base: String
    /// The project's main copy.
    let project: String
    /// The repositories its tasks' work may lie in (task 469).
    let repositories: ProjectRepositories

    init(base: String, project: String, repositories: ProjectRepositories? = nil) {
        self.base = base
        self.project = project
        self.repositories = repositories ?? ProjectRepositories(project: project)
    }

    func store(_ number: Int) -> TaskChangeStore {
        TaskChangeStore(base: base, project: project, owner: .task(number))
    }

    /// Git over the copy [root] with the store of task [number]; nil when
    /// the copy is gone or in no repository.
    private func codeGit(_ number: Int, root: String?) -> ChangeGit? {
        guard let root, Self.hasGit(root), let made = try? store(number).git(root: root), made.hasCode else { return nil }
        return made.git
    }

    // MARK: The copy

    struct Copy: Equatable, Sendable {
        /// Nil while nobody named one in a project of several repositories.
        let root: String?
        /// The session named it, now or before.
        var isNamed = false
        /// Only the folder the session stands in says so, and it is the
        /// main copy; in a project of several repositories, nobody said it,
        /// or the one named is gone.
        var isGuess = false
        /// Named and gone since: there is nothing at [root] to work in.
        var isGone = false
    }

    /// The copy the work of a task goes on in. [named] is the one its
    /// session names now, [kept] one it named a moment ago, [cwd] the folder
    /// it stands in; [isStart] says the task is being taken, maybe by
    /// another session than the one that named a copy.
    func copy(_ number: Int, named: String?, kept: String?, cwd: String?, isStart: Bool) -> Copy {
        if let named { return Copy(root: named, isNamed: true) }
        let record = store(number).load()
        // A task named to be done in another repository is no less so while
        // the list cannot be read, or no more names it.
        if repositories.hasOthers || record?.repository != nil { return saidCopy(record, kept: kept) }
        guard ProjectGit.root(of: project) != nil else { return Copy(root: project) }
        func there(_ path: String?) -> String? {
            path.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil }
        }
        let said = there(kept ?? record.flatMap { $0.isNamed ? $0.root : nil })
        if !isStart, let said { return Copy(root: said, isNamed: true) }
        let stands = cwd.flatMap { isOurs($0) }
        if let stands, stands != project { return Copy(root: stands) }
        if let said { return Copy(root: said, isNamed: true) }
        if let before = there(record?.root), before != project { return Copy(root: before) }
        return Copy(root: project, isGuess: true)
    }

    /// The copy of a task in a project of several repositories: the one
    /// named, else whatever its record has. The session's folder says
    /// nothing there: it is often a copy of another repository. The copy
    /// named and gone since stays the task's till another is named: in its
    /// repository's main clone others work.
    private func saidCopy(_ record: TaskChangeRecord?, kept: String?) -> Copy {
        if let said = kept ?? record.flatMap({ $0.isNamed ? $0.root : nil }) {
            return isThere(said, record) ? Copy(root: said, isNamed: true) : Copy(root: said, isGuess: true, isGone: true)
        }
        return Copy(root: record?.root.flatMap { isThere($0, record) ? $0 : nil }, isGuess: true)
    }

    /// Whether [root] is still the copy the task of [record] was done in, or
    /// for one it does not have, a copy of the project's: a folder may be
    /// made again where a copy was taken away, by a build that went on.
    private func isThere(_ root: String, _ record: TaskChangeRecord?) -> Bool {
        let homes = record.flatMap { $0.root == root ? [repository($0)] : nil } ?? repositories.all
        let shared = Self.hasGit(root) ? ProjectGit.commonDir(root) : nil
        return homes.contains { home in
            guard let its = home.shared ?? ProjectGit.commonDir(home.folder) else {
                // Outside git the project's folder is its one copy.
                return root == home.folder && FileManager.default.fileExists(atPath: root)
            }
            return its == shared
        }
    }

    /// Whether [root] is the root of a working copy, not a mere folder: in
    /// one git would answer for the copy around it.
    private static func hasGit(_ root: String) -> Bool { FileManager.default.fileExists(atPath: root + "/.git") }

    /// What was seen last of the work in the copy [root] of a task, when the
    /// copy is gone. Of a task at work it is said to be short of what was
    /// done since; one let go was looked at as it was.
    private func lastSeen(_ record: TaskChangeRecord, in root: String?) -> ChangeBoundary? {
        guard let root, root == record.root, !isThere(root, record), var last = Self.lately(record) else { return nil }
        if record.isOpen { last.isCut = true }
        return last
    }

    /// The state of [record] whose world was worked out of [capture] itself,
    /// for one taken of a copy that is gone: nothing can be worked out there
    /// any more.
    private func workedOut(_ capture: ChangeCapture?, in record: TaskChangeRecord, root: String?) -> ChangeBoundary? {
        guard let root, !isThere(root, record), let capture, capture.tree != nil else { return nil }
        return ([record.live, record.released].compactMap { $0 } + record.boundaries.reversed())
            .first { $0.world != nil && $0.capture.tree == capture.tree && $0.capture.head == capture.head }
    }

    /// The repository the work of a task lies in: as the project lists it
    /// now, or as the record had it when the list no more does.
    func repository(_ record: TaskChangeRecord) -> WorkRepository {
        guard let kept = record.repository else { return repositories.own }
        return repositories.all.first { $0.folder == kept.folder }
            ?? WorkRepository(folder: kept.folder, main: kept.main, shared: nil, line: 0)
    }

    /// The root of the project's working copy [folder] is in; nil when it is
    /// in none.
    func isOurs(_ folder: String) -> String? {
        guard let root = ProjectGit.root(of: folder), let shared = ProjectGit.commonDir(root),
            shared == ProjectGit.commonDir(project)
        else { return nil }
        return root
    }

    /// Whether the project has working copies besides the main one.
    var hasOtherCopies: Bool { ((try? copies(nil)) ?? []).contains { $0 != project } }

    /// Whether one of [folders] is in the copy [root].
    func isShared(_ root: String?, by folders: [String]) -> Bool {
        guard let root else { return false }
        return Set(folders).contains { ($0 == root || $0.hasPrefix(root + "/")) && ProjectGit.root(of: $0) == root }
    }

    /// Whether what is done in the copy [root] of a task may be of the
    /// others [besides] its session is at work on too. In a project of
    /// several repositories work on two is two tasks, each in a copy of its
    /// own: only one whose copy is the same is in the way. One with none yet
    /// has no code to mix in, for its work does not begin till one is named;
    /// one begun before the list stands where it was guessed to. [named] are
    /// the copies named a moment ago.
    func isShared(_ root: String?, with besides: [Int], named: [Int: String]) -> Bool {
        guard repositories.hasOthers else { return !besides.isEmpty }
        guard let root else { return false }
        return besides.contains { number in
            (named[number] ?? store(number).load()?.root) == root
        }
    }

    // MARK: One repository

    /// What of a task is done already, where it was named to be done.
    struct WorkDone: Equatable, Sendable {
        /// The main clone of its repository.
        let repository: String
        /// Commits and files, a line each.
        let found: [String]
        var more = 0
    }

    /// The most lines a refusal names.
    static let shownWork = 5

    /// What holds task [number] in the repository of the copy named for it;
    /// nil when nothing does. In the main clone, where all work, whose a
    /// commit is nobody can tell: only what was reviewed from it counts. In
    /// a copy of its own what lay there before the task does not, nor what
    /// may be another's: a commit written for another task, and anything not
    /// committed while another session stands there, in one of [others].
    func workDone(_ number: Int, others: [String]) throws -> WorkDone? {
        guard let record = store(number).load(), record.isNamed else { return nil }
        let home = repository(record)
        guard let git = codeGit(number, root: home.folder) else { return nil }
        var found: [String] = record.boundaries.filter {
            $0.kind == .review && $0.stage != TrackerDesk.designStage && $0.root == home.folder
        }.compactMap { boundary in boundary.capture.head.map { "reviewed commit \($0.prefix(12))" } }

        var commits: [String] = [], files: [String] = [], written: Set<String> = []
        for root in Set(record.spans.compactMap(\.root) + [record.root].compactMap { $0 }).sorted()
        where root != home.folder {
            guard isThere(root, record), let copy = codeGit(number, root: root) else {
                // Gone with its journal: what the record knew of it.
                commits += try record.own.filter { try Self.isKept($0, git: git) }
                continue
            }
            let trunks = try trunks(copy, root: root, of: home)
            let journal = try RefJournal.read("HEAD", git: copy), spans = spans(record, root: root)
            let made = try TaskOwnership.read(journal: journal, spans: spans, trunks: trunks, git: copy)
            written.formUnion(TaskOwnership.written(journal, spans: spans))
            commits += try made.own.filter { try Self.isKept($0, git: copy) }
            if !isShared(root, by: others) { files += try left(in: root, of: record, git: copy) }
        }
        var seen: Set<String> = []
        let theirs = try othersWritten(besides: number, among: Set(commits), mine: written, git: git, in: home)
        commits = commits.filter { !theirs.contains($0) && seen.insert($0).inserted }
        if !commits.isEmpty {
            found += try git.lines(["log", "--no-walk=unsorted", "--format=commit %h %s"] + commits)
        }
        found += Set(files).sorted().map { "not committed: \($0)" }
        guard !found.isEmpty else { return nil }
        return WorkDone(
            repository: home.folder, found: Array(found.prefix(Self.shownWork)), more: max(0, found.count - Self.shownWork))
    }

    /// Those of [commits] another task has too that were written for it, or
    /// may have been: its copy's journal says so, and where that is gone,
    /// one not [mine], written in the copy of task [number], may be its.
    private func othersWritten(
        besides number: Int, among commits: Set<String>, mine: Set<String>, git: ChangeGit, in home: WorkRepository
    ) throws -> Set<String> {
        guard !commits.isEmpty else { return [] }
        let trunks = try trunks(git, root: home.folder, of: home)
        var out: Set<String> = []
        for record in records(besides: [number], in: home) {
            let shared = found(record, trunks: trunks, in: home).intersection(commits)
            guard !shared.isEmpty else { continue }
            var written: Set<String> = [], isTold = true
            for root in Set(record.spans.compactMap(\.root) + [record.root].compactMap { $0 }) {
                guard isThere(root, record), let copy = codeGit(record.number, root: root),
                    let journal = try? RefJournal.read("HEAD", git: copy), !journal.entries.isEmpty
                else {
                    isTold = false
                    continue
                }
                written.formUnion(TaskOwnership.written(journal, spans: spans(record, root: root)))
            }
            out.formUnion(shared.filter { written.contains($0) || !isTold && !mine.contains($0) })
        }
        return out
    }

    /// Whether some branch or tag, or the copy's own `HEAD`, still has
    /// [commit]: one reset away is no work any more.
    private static func isKept(_ commit: String, git: ChangeGit) throws -> Bool {
        if try git.attempt(["merge-base", "--is-ancestor", commit, "HEAD"]).status == 0 { return true }
        let found = try git.attempt(["for-each-ref", "--count=1", "--format=%(refname)", "--contains", commit])
        return found.status == 0 && !found.output.isEmpty
    }

    /// The files of the copy [root] not committed that did not lie there so
    /// when the work began; none when it was not taken then.
    private func left(in root: String, of record: TaskChangeRecord, git: ChangeGit) throws -> [String] {
        guard let start = record.spans.first(where: { $0.root == root })?.work.tree,
            let now = capture(record.number, root: root, documents: [:]).capture, let tree = now.tree
        else { return [] }
        let head = try now.head.map { try git.tree($0) } ?? git.emptyTree()
        let since = Set(try Self.files(from: start, to: tree, git: git).map(\.path))
        return try Self.files(from: head, to: tree, git: git).map(\.path).filter { since.contains($0) }
    }

    // MARK: Taking the copy

    /// How long the taking may keep a session waiting for its answer.
    static let captureSeconds: TimeInterval = 5

    /// Takes the copy [root] and the task's [documents] as they are now.
    func capture(_ number: Int, root: String?, documents: [String: Data], seconds: TimeInterval = captureSeconds)
        -> (capture: ChangeCapture?, failed: String?)
    {
        do {
            let (git, hasCode) = try store(number).git(
                root: root.flatMap { Self.hasGit($0) ? $0 : nil }, seconds: seconds)
            var made = hasCode ? try ChangeCapture.take(git) : ChangeCapture()
            made.documents = try ChangeCapture.documents(documents, git: git)
            return (made, nil)
        } catch {
            return (nil, String(describing: error))
        }
    }

    // MARK: Keeping

    /// Writes a boundary down and works its world out. [old] is what the
    /// tracker has of a task that has no record yet.
    func keep(_ given: ChangeMoment, of number: Int, old: OldTask? = nil) throws {
        var moment = given
        guard
            var record = try load(number, moment, old: old)
                ?? (moment.move == .boundary(.start) ? TaskChangeRecord(project: project, number: number) : nil)
        else { return }
        if let packet = moment.packet {
            // The same packet sent again, its answer lost.
            if record.boundaries.contains(where: { $0.packet == packet }) || record.awaiting?.packet == packet { return }
            if !record.isOpen {
                record.awaiting = .init(packet: packet, stage: moment.stage, returned: moment.returned)
                return try store(number).save(record)
            }
        }
        if moment.root != record.root { try move(&record, to: moment.root, isNamed: moment.isNamed) }
        record.isNamed = record.isNamed || moment.isNamed
        let seen = lastSeen(record, in: moment.root)
        if let seen {
            var capture = seen.capture
            capture.documents = moment.capture?.documents ?? capture.documents
            moment.capture = capture
            moment.isShared = moment.isShared || seen.isShared
        }

        switch moment.move {
        case .copy: return try store(number).save(record)
        case .release:
            if record.isOpen, let capture = moment.capture {
                var left = ChangeBoundary(id: Self.liveID, kind: .end, at: moment.at, root: moment.root)
                left.capture = capture
                left.isCut = seen?.isCut
                if let known = workedOut(capture, in: record, root: moment.root) {
                    left.world = known.world
                    left.mixed = known.mixed
                }
                left.isShared = moment.isShared
                record.released = left
            }
            close(&record, moment)
            try store(number).save(record)
            // The session may take the copy away now, and the journal the
            // work is told by with it.
            do {
                try look(nil, in: &record)
                try store(number).save(record)
            } catch {
                Self.say("#\(number): what was let go is not worked out: \(error)")
            }
            return
        case .boundary(.start):
            // Taken again by whoever holds it: the work goes on.
            if record.isOpen { return try store(number).save(record) }
            record.spans.append(
                .init(
                    root: moment.root,
                    work: WorkSpan(
                        head: moment.capture?.head ?? "", tree: moment.capture?.tree, start: moment.at)))
            record.released = nil
            // What others left there meanwhile is not in the last look.
            record.liveKey = nil
            let awaited = record.awaiting
            record.awaiting = nil
            // Let go and taken up again with nothing parted between, unless
            // the owner sent comments meanwhile.
            if let last = record.boundaries.last, last.kind != .end {
                guard let awaited else { return try store(number).save(record) }
                moment = ChangeMoment(
                    move: .boundary(.rework), stage: awaited.stage, returned: awaited.returned,
                    packet: awaited.packet, at: moment.at, root: moment.root, isNamed: moment.isNamed,
                    isShared: moment.isShared, capture: moment.capture, failed: moment.failed)
            }
        case .boundary(.review):
            // The same brief given again, after a wait of the review.
            if let brief = moment.brief, record.boundaries.contains(where: { $0.brief == brief }) {
                return try store(number).save(record)
            }
        case .boundary(.rework):
            // The session steps onto its gate again for the owner's
            // comments, with nothing done since: they part the work already.
            if moment.packet == nil, !moment.returned, let last = record.boundaries.last, last.packet != nil,
                last.failed == nil, last.capture == moment.capture
            {
                return try store(number).save(record)
            }
        case .boundary(.end):
            // Closed after it was let go: what was done in the copy since
            // is not the task's.
            if !record.isOpen, record.boundaries.last?.kind == .end { return }
            if !record.isOpen, let left = record.released {
                moment.capture?.head = left.capture.head
                moment.capture?.tree = left.capture.tree
                moment.capture?.large = left.capture.large
            }
            close(&record, moment)
            record.released = nil
        }
        guard case let .boundary(kind) = moment.move else { return }
        var boundary = ChangeBoundary(
            id: (record.boundaries.last?.id ?? 0) + 1, kind: kind, stage: moment.stage, round: moment.round,
            returned: moment.returned, brief: moment.brief, packet: moment.packet, at: moment.at, root: moment.root)
        boundary.isShared = moment.isShared
        boundary.capture = moment.capture ?? ChangeCapture()
        boundary.failed = moment.capture == nil ? moment.failed ?? "not taken" : nil
        boundary.isCut = seen?.isCut
        if let known = workedOut(moment.capture, in: record, root: moment.root) {
            boundary.world = known.world
            boundary.mixed = known.mixed
            boundary.isBare = known.isBare
            keepSeen(boundary, of: record)
        }
        record.boundaries.append(boundary)
        record.live = nil
        // Kept before it is worked out: a git that fails now may answer
        // when the window asks.
        try store(number).save(record)
        workOut(&record)
        try store(number).save(record)
        if kind == .end { store(number).sweepLoose() }
    }

    /// Packs what a look at a copy gone since saw, a boundary now: what is
    /// loose is swept away as the task ends.
    private func keepSeen(_ boundary: ChangeBoundary, of record: TaskChangeRecord) {
        do {
            let home = repository(record)
            let (git, hasCode) = try store(record.number).git(root: home.folder)
            guard hasCode else { return }
            let capture = boundary.capture
            try store(record.number).pack(
                trees: [capture.tree, boundary.world, capture.documents].compactMap { $0 },
                commits: Set([capture.head].compactMap { $0 } + record.own).sorted(),
                trunks: Self.held(try trunks(git, root: home.folder, of: home)), git: git)
        } catch {
            Self.say("#\(record.number): what was seen of a copy gone is not packed: \(error)")
        }
    }

    private func close(_ record: inout TaskChangeRecord, _ moment: ChangeMoment) {
        guard record.isOpen else { return }
        record.spans[record.spans.count - 1].work.end = moment.at
        record.spans[record.spans.count - 1].work.endTree = moment.capture?.tree
    }

    /// The record of a task, or one put together from what the tracker has
    /// when it began before [moment]; nil when there is neither.
    private func load(_ number: Int, _ moment: ChangeMoment, old: OldTask?) throws -> TaskChangeRecord? {
        let kept = store(number).load()
        if let kept, !isToRebuild(kept, root: moment.root, isNamed: moment.isNamed) { return kept }
        // The feed is read when the change of [moment] is in it already.
        let now = moment.at - 5
        guard var old, old.started < now else { return kept }
        old.marks.removeAll { $0.at >= now }
        return try rebuild(number, root: moment.root, old: old)
    }

    /// Whether what the tracker has of the past of task [number] is needed:
    /// it has no record, or one the copy [copy] is to be put together for.
    func needsPast(_ number: Int, copy: Copy) -> Bool {
        guard let record = store(number).load() else { return true }
        return isToRebuild(record, root: copy.root, isNamed: copy.isNamed)
    }

    /// The rounds of review alone, kept of a task whose copy was not known,
    /// cannot be told by the journal of the one named now.
    private func isToRebuild(_ record: TaskChangeRecord, root: String?, isNamed: Bool) -> Bool {
        record.hasReviewsOnly && isNamed && isNews(root, to: record)
    }

    /// Whether the copy [root] a session named makes what the record has
    /// another's: in a project of several repositories the copy was a guess
    /// before, or is of another repository now.
    private func isNews(_ root: String?, to record: TaskChangeRecord) -> Bool {
        guard let root, root != record.root, let next = repositories.copy(of: root)?.repository else { return false }
        return repositories.hasOthers && !record.isNamed || next.folder != repository(record).folder
    }

    /// The copy the work goes on in turned out to be another. While it was
    /// only the main copy a session stood in, what was kept of it is not
    /// the task's: it is told anew by the journal of the right one. So is
    /// all that was kept before a copy was named in a project of several
    /// repositories, and in another repository.
    private func move(_ record: inout TaskChangeRecord, to root: String?, isNamed: Bool) throws {
        let was = record.root
        let isNews = isNamed && isNews(root, to: record)
        let git = root.flatMap { codeGit(record.number, root: $0) }
        if isNews, git == nil { throw ChangeGitError(what: "move", said: "no git in \(root ?? "")") }
        record.root = root
        if let root, let next = repositories.copy(of: root)?.repository {
            record.repository = next.isOwn ? nil : .init(folder: next.folder, main: next.main)
        }
        guard let git, let root, isNews || (was == project && root != project && !record.isNamed && !record.isOld)
        else { return }
        let journal = try RefJournal.read("HEAD", git: git)
        // Before its first line the copy was not there, or stood where that
        // line left from: what was kept as its head is another repository's.
        let first = isNews ? journal.entries.first.map { $0.old ?? $0.new } : nil
        for place in record.spans.indices where isNews || record.spans[place].root == was {
            record.spans[place].root = root
            record.spans[place].work.tree = nil
            record.spans[place].work.endTree = nil
            if let head = journal.value(at: record.spans[place].work.start) ?? first {
                record.spans[place].work.head = head
            } else if isNews {
                record.spans[place].work.head = ProjectGit.head(root) ?? ""
            }
        }
        for place in record.boundaries.indices where isNews || record.boundaries[place].root == was {
            let head = journal.value(at: record.boundaries[place].at)
            record.boundaries[place].root = root
            record.boundaries[place].world = nil
            record.boundaries[place].failed = nil
            record.boundaries[place].isShared = false
            // Before the copy was made there was nothing of the task.
            record.boundaries[place].isBare = head != nil
            record.boundaries[place].capture.head = head ?? first ?? record.spans.first?.work.head.nonEmpty
            record.boundaries[place].capture.large = []
            record.boundaries[place].capture.tree = try record.boundaries[place].capture.head.map { try git.tree($0) }
            // With no journal where it stood is not known: told as empty,
            // the whole repository would be the task's.
            if isNews, head == nil, first == nil { record.boundaries[place].failed = "no journal" }
        }
        record.counts = [:]
        record.liveCounts = nil
        guard isNews else { return }
        // Objects of what was looked at before, and git here has none.
        record.own = []
        record.squashes = nil
        record.renames = nil
        record.live = nil
        record.liveKey = nil
        record.released = nil
    }

    // MARK: Working out

    /// Works out the world of every boundary that has a copy taken and no
    /// world yet, and packs what they need. One that fails says why and is
    /// tried again the next time.
    private func workOut(_ record: inout TaskChangeRecord) {
        for place in record.boundaries.indices {
            var boundary = record.boundaries[place]
            guard boundary.world == nil, boundary.failed == nil else { continue }
            do {
                let left = record.boundaries[..<place].last { $0.root == boundary.root && $0.capture.tree != nil }
                try workOut(&boundary, of: &record, after: left)
                record.boundaries[place] = boundary
            } catch {
                Self.say("#\(record.number): boundary \(boundary.id) is not worked out: \(error)")
            }
        }
    }

    private func workOut(
        _ boundary: inout ChangeBoundary, of record: inout TaskChangeRecord, after left: ChangeBoundary?
    ) throws {
        let store = store(record.number)
        let (git, hasCode) = try store.git(root: boundary.root.flatMap { Self.hasGit($0) ? $0 : nil })
        let documents = boundary.capture.documents.map { [$0] } ?? []
        guard hasCode, let tree = boundary.capture.tree else {
            return try store.pack(trees: documents, commits: [], trunks: [], git: git)
        }
        let trunks = try trunks(git, root: boundary.root, of: repository(record))
        let world = try world(of: &boundary, in: &record, after: left, trunks: trunks, git: git)
        let commits = [boundary.capture.head ?? ""] + record.spans.map(\.work.head) + record.own
        try store.pack(
            trees: [tree, world] + documents, commits: Set(commits).subtracting([""]).sorted(),
            trunks: Self.held(trunks), git: git)
    }

    /// Works out the world without the task at [boundary] and gives its
    /// tree; what is found of the task's commits goes into the record.
    @discardableResult
    private func world(
        of boundary: inout ChangeBoundary, in record: inout TaskChangeRecord, after left: ChangeBoundary?,
        trunks: Trunks, git: ChangeGit
    ) throws -> String {
        let ownership = try ownership(&record, root: boundary.root, trunks: trunks, git: git)
        let known = (record.squashes ?? [:]).mapValues { Set($0.map { GitPath($0) }) }
        let made = try ForeignTree(git: git, ownership: ownership, trunks: trunks, squashes: known).build(
            head: boundary.capture.head, spans: spans(record, root: boundary.root),
            left: left.flatMap { left in left.capture.head.flatMap { head in left.capture.tree.map { (head, $0) } } })
        record.squashes = known.merging(made.squashes) { $1 }.mapValues { $0.map(\.text).sorted() }
        boundary.world = made.tree
        boundary.mixed = made.mixed.map(\.text).sorted()
        boundary.isShared = boundary.isShared || ownership.isDoubtful
        return made.tree
    }

    /// The branches the project surely keeps: the local ones, or whatever
    /// there is.
    private static func held(_ trunks: Trunks) -> [String] {
        let local = trunks.trunks.filter { $0.name.hasPrefix("refs/heads/") }.map(\.tip)
        return Set(local.isEmpty ? trunks.tips : local).sorted()
    }

    /// The branches everybody's work comes to in [repository], for its copy
    /// [root]. Of one the project lists the main branch is the listed one,
    /// and its main clone may stand on anything.
    func trunks(_ git: ChangeGit, root: String?, of repository: WorkRepository? = nil) throws -> Trunks {
        if let repository, !repository.isOwn {
            return try Trunks.read(git: git, named: repositories.trunk(of: repository)?.refs ?? [])
        }
        let branch = root == project ? nil : ProjectGit.main(of: project)?.branch
        return try Trunks.read(git: git, named: branch.map { ["refs/heads/" + $0] } ?? [])
    }

    /// The spans as the copy [root] knows them: what lay uncommitted in
    /// another is not in it.
    private func spans(_ record: TaskChangeRecord, root: String?) -> [WorkSpan] {
        record.spans.map { span in
            var work = span.work
            if span.root != root {
                work.tree = nil
                work.endTree = nil
            }
            return work
        }
    }

    private func ownership(
        _ record: inout TaskChangeRecord, root: String?, trunks: Trunks, git: ChangeGit
    ) throws -> TaskOwnership {
        // Only in the main copy may another task's commits come in by a
        // merge no one can tell from the task's own.
        let home = repository(record)
        let claimed = root == home.folder ? claimed(besides: record.number, trunks: trunks, in: home) : []
        let journal = try RefJournal.read("HEAD", git: git)
        // Git failed as the work began: the journal has where the copy stood.
        // Of a work begun before the first commit it has nothing so old.
        for place in record.spans.indices where record.spans[place].work.head.isEmpty && record.spans[place].root == root {
            record.spans[place].work.head = journal.value(at: record.spans[place].work.start) ?? ""
        }
        let made = try TaskOwnership.read(
            journal: journal, spans: spans(record, root: root), trunks: trunks, known: record.own, claimed: claimed,
            git: git)
        record.own = made.own
        return made
    }

    /// The commits of the project's other tasks in [home], those at work now
    /// by their copies' journals as they are.
    func claimed(besides number: Int, trunks: Trunks, in home: WorkRepository) -> Set<String> {
        claimed(besides: [number], trunks: trunks, in: home)
    }

    func claimed(besides numbers: Set<Int>, trunks: Trunks, in home: WorkRepository) -> Set<String> {
        records(besides: numbers, in: home).reduce(into: []) { $0.formUnion(found($1, trunks: trunks, in: home)) }
    }

    /// The records of the project's tasks done in [home] but [numbers].
    private func records(besides numbers: Set<Int>, in home: WorkRepository) -> [TaskChangeRecord] {
        let folder = TaskChangeStore.folder(base: base, project: project)
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).compactMap { name in
            guard let other = Int(name), !numbers.contains(other), let record = store(other).load(),
                record.repository?.folder ?? repositories.own.folder == home.folder
            else { return nil }
            return record
        }
    }

    /// The commits of the task of [record], as it is now when it is at work.
    private func found(_ record: TaskChangeRecord, trunks: Trunks, in home: WorkRepository) -> Set<String> {
        guard record.isOpen, let root = record.root, root != home.folder, let git = codeGit(record.number, root: root),
            let made = try? TaskOwnership.read(
                journal: try RefJournal.read("HEAD", git: git), spans: spans(record, root: root), trunks: trunks,
                known: record.own, git: git)
        else { return Set(record.own) }
        return Set(record.own).union(made.own)
    }

    // MARK: Old tasks

    /// The record of a task from before its changes were kept, by the
    /// commits its reviews were of and the journal of its copy. Not saved
    /// here.
    private func rebuild(_ number: Int, root: String?, old: OldTask) throws -> TaskChangeRecord {
        var record = TaskChangeRecord(project: project, number: number)
        record.isOld = true
        let home = root.flatMap { repositories.copy(of: $0)?.repository } ?? repositories.own
        record.repository = home.isOwn ? nil : .init(folder: home.folder, main: home.main)
        let main = home.isOwn ? project : home.folder
        let commits = old.marks.compactMap(\.commit)
        for candidate in try copies(root, of: main) {
            guard let git = codeGit(number, root: candidate) else { continue }
            let journal = try RefJournal.read("HEAD", git: git)
            // Begun in the task's time, or remembering it.
            guard let first = journal.entries.first, first.old == nil || first.at <= old.started else { continue }
            // Another task's copy knows none of this one's commits, and the
            // main one only had them merged in unless they were made there.
            let isWhereItWent = commits.contains { one in
                journal.entries.contains {
                    $0.new == one && (candidate != main || TaskOwnership.action($0.message) == .made)
                }
            }
            guard isWhereItWent || (candidate == root && candidate != main) else { continue }
            let trunks = try trunks(git, root: candidate, of: home)
            let local = trunks.trunks.first { $0.name.hasPrefix("refs/heads/") }
            guard let head = try journal.value(at: old.started) ?? local?.journal.value(at: old.started)
                ?? trunks.stood(at: old.started, git: git).first
            else { continue }
            record.root = candidate
            record.spans = [.init(root: candidate, work: WorkSpan(head: head, start: old.started))]
            func add(_ mark: OldTask.Mark, head: String) throws {
                var boundary = Self.boundary(mark, id: record.boundaries.count + 1, root: candidate)
                boundary.capture.head = head
                boundary.capture.tree = try git.tree(head)
                boundary.capture.documents = try ChangeCapture.documents(mark.documents, git: git)
                boundary.isBare = mark.kind != .start
                record.boundaries.append(boundary)
            }
            try add(.init(kind: .start, at: old.started), head: head)
            for mark in old.marks {
                guard let at = mark.commit ?? journal.value(at: mark.at) else { continue }
                try add(mark, head: at)
                if mark.kind == .end { record.spans[0].work.end = mark.at }
            }
            workOut(&record)
            return record
        }

        // The copy is gone: only what the reviews were of, each over the
        // main branch of its minute.
        record.hasReviewsOnly = true
        guard let git = codeGit(number, root: main) else {
            record.root = root
            return record
        }
        let trunks = try trunks(git, root: nil, of: home)
        for mark in old.marks {
            guard let commit = mark.commit, try git.attempt(["cat-file", "-e", commit + "^{commit}"]).status == 0
            else { continue }
            var boundary = Self.boundary(mark, id: record.boundaries.count + 1, root: nil)
            boundary.isBare = true
            boundary.capture = ChangeCapture(
                head: commit, tree: try git.tree(commit), documents: try ChangeCapture.documents(mark.documents, git: git))
            let stood = try trunks.stood(at: mark.at, git: git)
            let met = try git.attempt(["merge-base", commit] + stood)
            let base = String(decoding: met.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if stood.isEmpty || met.status != 0 || base == commit {
                // The main branch had the work by then: what was the
                // task's in it nobody can tell now.
                boundary.failed = "merged"
            } else {
                boundary.world = try git.tree(base)
                try store(number).pack(
                    trees: [boundary.capture.tree, boundary.world, boundary.capture.documents].compactMap { $0 },
                    commits: [], trunks: Self.held(trunks), git: git)
            }
            record.boundaries.append(boundary)
        }
        return record
    }

    private static func boundary(_ mark: OldTask.Mark, id: Int, root: String?) -> ChangeBoundary {
        ChangeBoundary(
            id: id, kind: mark.kind, stage: mark.stage, round: mark.round, returned: mark.returned, brief: mark.brief,
            at: mark.at, root: root)
    }

    /// The working copies of the repository of [main], the project's own
    /// unless said, [first] before the others.
    private func copies(_ first: String?, of main: String? = nil) throws -> [String] {
        let listed = TrackerHistory.runInFolder(
            ["worktree", "list", "--porcelain"], folder: main ?? project, seconds: 10)
        let all = String(decoding: listed.output, as: UTF8.self).scalarComponents(separatedBy: "\n")
            .filter { $0.hasPrefix("worktree ") }.map { String($0.dropFirst("worktree ".count)) }
        return (first.map { [$0] } ?? []) + all.filter { $0 != first && FileManager.default.fileExists(atPath: $0) }
    }

    // MARK: Answers

    /// What there is of a task's changes. [live] is the copy as it is, taken
    /// just now, of a task at work.
    func summary(_ number: Int, live: ChangeMoment?, old: OldTask?) throws -> TaskChangeSummary {
        let store = store(number)
        let stored = store.load()
        // One that only names the rounds is put together again when its copy
        // is known.
        let kept = stored.flatMap { record in
            old != nil && isToRebuild(record, root: live?.root, isNamed: live?.isNamed ?? false) ? nil : record
        }
        guard var record = try kept ?? old.map({ try rebuild(number, root: live?.root, old: $0) }) else {
            return TaskChangeSummary(hasCode: false, isUnnamed: repositories.hasOthers)
        }
        if let live, live.root != record.root { try move(&record, to: live.root, isNamed: live.isNamed) }
        record.isNamed = record.isNamed || live?.isNamed ?? false
        workOut(&record)
        try look(live, in: &record)

        // Git did not give the copy as it is.
        var made = try told(&record, isLiveLost: record.isOpen && live.map { $0.capture == nil } ?? false)
        made.isUncommittedShared = record.isOpen ? live?.isShared ?? false : record.released?.isShared ?? false
        // Put together with something to tell, an old task is told as a new
        // one from now on; its files are read from what is kept here.
        if kept != nil || !made.stretches.isEmpty || !record.boundaries.contains(where: { $0.failed != nil }) {
            try store.save(record)
        }
        return made
    }

    /// What was known of a task's changes when they were last worked out,
    /// for the window to show while [summary] works them out anew: nothing
    /// is taken, worked out or written. Nil when nothing is kept.
    func kept(_ number: Int) throws -> TaskChangeSummary? {
        guard var record = store(number).load() else { return nil }
        while let last = record.boundaries.last, !last.isWhole, last.failed == nil { record.boundaries.removeLast() }
        guard !record.boundaries.isEmpty else { return nil }
        let isLooked = record.live != nil
        record.live = Self.lately(record)
        var made = try told(&record, isLiveLost: false)
        // Of a boundary what was not committed then is not told.
        if !isLooked { made.uncommitted = nil }
        made.isUncommittedShared = made.uncommitted != nil && record.live?.isShared ?? false
        return made
    }

    /// The copy as it was last looked at; since a boundary nobody has, and
    /// it is as that boundary has it.
    private static func lately(_ record: TaskChangeRecord) -> ChangeBoundary? {
        if let live = record.live { return live }
        guard record.isOpen, let last = record.boundaries.last(where: \.isWhole) else { return nil }
        var made = ChangeBoundary(id: liveID, kind: .end, at: last.at, root: last.root)
        made.capture = last.capture
        made.world = last.world
        made.mixed = last.mixed
        made.isShared = last.isShared
        made.isBare = last.isBare
        made.isCut = last.isCut
        return made
    }

    /// The stretches of [record] with how much each changed.
    private func told(_ record: inout TaskChangeRecord, isLiveLost: Bool) throws -> TaskChangeSummary {
        let (git, _) = try store(record.number).git(root: gitRoot(record))
        var made = TaskChangeSummary(isOld: record.isOld, hasReviewsOnly: record.hasReviewsOnly)
        made.repository = git.folder
        made.objects = git.objects
        made.alternates = git.projectObjects
        made.root = record.root
        made.isUnnamed = repositories.hasOthers && !record.isNamed
        made.hasCode = record.boundaries.contains { $0.capture.tree != nil } || record.live?.capture.tree != nil

        let edges = record.boundaries + (record.live.map { [$0] } ?? [])
        var from: ChangeBoundary?
        var isJoined = false
        for edge in edges {
            guard edge.isWhole else {
                isJoined = from != nil
                continue
            }
            // Between an end and the taking up again the task was nobody's.
            if let from, from.kind != .end {
                let isLive = edge.id == Self.liveID
                made.stretches.append(
                    .init(
                        from: from, to: isLive ? nil : edge,
                        count: try count(from, edge, of: &record, git: git), isJoined: isJoined,
                        isShared: from.isShared || edge.isShared, isBare: Self.isBare(from, edge),
                        isCut: edge.isCut ?? false))
            }
            from = edge
            isJoined = false
        }
        // The last one of a closed task whose end has no state is told too.
        if isJoined || isLiveLost, let from, from.kind != .end, !made.stretches.isEmpty {
            made.stretches[made.stretches.count - 1].isCut = true
        }
        if !record.hasReviewsOnly, let first = edges.first(where: \.isWhole), let last = edges.last(where: \.isWhole),
            first.id != last.id
        {
            made.total = .init(
                from: first, to: last.id == Self.liveID ? nil : last, count: try count(first, last, of: &record, git: git),
                isShared: edges.contains(where: \.isShared), isBare: Self.isBare(first, last),
                isCut: isLiveLost || last.isCut ?? false || edges.first?.isWhole == false || edges.last?.isWhole == false)
        }
        made.isLost = !record.boundaries.isEmpty && made.stretches.isEmpty && made.total == nil
        made.uncommitted = try uncommitted(record, git: git).map(Self.count)
        return made
    }

    /// Whether something at the ends is not known: what was not committed
    /// there, or what lay in the folder before it had a repository.
    private static func isBare(_ from: ChangeBoundary, _ to: ChangeBoundary) -> Bool {
        from.isBare || to.isBare || (from.capture.tree == nil && to.capture.tree != nil)
    }

    /// What the copy as last looked at has not committed; nil where there is
    /// no code or nobody at work.
    private func uncommitted(_ record: TaskChangeRecord, git: ChangeGit) throws -> [ChangedFile]? {
        guard let live = record.live, let tree = live.capture.tree else { return nil }
        if record.isOpen, let root = live.root, !isThere(root, record) { return nil }
        let head = try live.capture.head.map { try git.tree($0) } ?? git.emptyTree()
        return try Self.files(from: head, to: tree, git: git) + Self.large(live.capture.large)
    }

    /// Git runs in the task's copy while it is there, and in its
    /// repository's main one after it.
    private func gitRoot(_ record: TaskChangeRecord) -> String? {
        if let root = record.root, isThere(root, record) { return root }
        return record.repository?.folder ?? project
    }

    /// The id of the copy as it is among the boundaries.
    static let liveID = 0

    /// Puts the copy as it is into the record, its world worked out unless
    /// nothing it hangs on changed.
    private func look(_ live: ChangeMoment?, in record: inout TaskChangeRecord) throws {
        var seen: ChangeBoundary?
        if !record.isOpen {
            seen = record.released
        } else if let live, var last = lastSeen(record, in: live.root) {
            last.capture.documents = live.capture?.documents ?? last.capture.documents
            seen = last
        } else if let live, let capture = live.capture {
            seen = ChangeBoundary(id: Self.liveID, kind: .end, at: live.at, root: live.root)
            seen?.capture = capture
            seen?.isShared = live.isShared
        }
        guard var boundary = seen else {
            record.live = nil
            record.liveKey = nil
            return
        }
        let capture = boundary.capture
        if capture.tree != nil, let root = boundary.root, isThere(root, record), let git = codeGit(record.number, root: root) {
            let trunks = try trunks(git, root: boundary.root, of: repository(record))
            let journal = try RefJournal.read("HEAD", git: git)
            let key = ([capture.head ?? "", "\(journal.entries.count)", "\(record.boundaries.count)"] + trunks.tips)
                .joined(separator: " ")
            if let last = record.live, last.world != nil, record.liveKey == key, last.root == boundary.root {
                boundary.world = last.world
                boundary.mixed = last.mixed
                boundary.isShared = boundary.isShared || last.isShared
            } else {
                let left = record.boundaries.last { $0.root == boundary.root && $0.capture.tree != nil }
                try world(of: &boundary, in: &record, after: left, trunks: trunks, git: git)
                record.liveKey = key
            }
        } else if boundary.world == nil, let known = workedOut(capture, in: record, root: boundary.root) {
            // Let go, and the copy removed after it.
            boundary.world = known.world
            boundary.mixed = known.mixed
        }
        record.live = boundary
    }

    /// The files of [range] of a task whose summary was given, as its record
    /// has it: the copy as it is means the last look at it.
    func files(_ number: Int, _ range: ChangeRange) throws -> [ChangedFile] {
        guard let record = store(number).load() else { return [] }
        let (git, _) = try store(number).git(root: gitRoot(record))
        switch range {
        case .uncommitted:
            return try uncommitted(record, git: git) ?? []
        case let .between(from, to):
            guard let left = record.boundaries.first(where: { $0.id == from }),
                let right = to.map({ id in record.boundaries.first { $0.id == id } }) ?? Self.lately(record)
            else { return [] }
            return try files(left, right, git: git)
        }
    }

    /// Keeps the texts [blobs] while the task's changes are kept: a comment
    /// of the owner's stands on their lines, and one of the copy as it was
    /// looked at is not kept else (task 382). Gives those there are not.
    func keepTexts(_ number: Int, _ blobs: [String]) throws -> [String] {
        guard let record = store(number).load(), !blobs.isEmpty else { return blobs }
        let (git, _) = try store(number).git(root: gitRoot(record))
        let kinds = try git.output(
            ["cat-file", "--batch-check=%(objecttype)"], input: Data(blobs.map { $0 + "\n" }.joined().utf8))
        // One line for each asked: `blob`, or `<name> missing`.
        let there = zip(blobs, String(decoding: kinds, as: UTF8.self).split(separator: "\n")).filter { $1 == "blob" }
        try store(number).pack(trees: [], commits: [], trunks: [], blobs: there.map(\.0), git: git)
        return blobs.filter { blob in !there.contains { $0.0 == blob } }
    }

    /// A file that has another name after boundary `to`, nil for the copy as
    /// it is, than after `from`.
    struct Rename: Equatable, Sendable {
        let from: Int
        let to: Int?
        let was: String
        let now: String
    }

    /// The files renamed between the states of a task whose summary was
    /// given, each and the one after it.
    func renames(_ number: Int) throws -> [Rename] {
        guard var record = store(number).load() else { return [] }
        let (git, _) = try store(number).git(root: gitRoot(record))
        var known = record.renames ?? [:]
        var out: [Rename] = []
        var last: ChangeBoundary?
        for edge in record.boundaries + (record.live.map { [$0] } ?? []) {
            guard let tree = edge.capture.tree else { continue }
            if let last, let before = last.capture.tree {
                let key = "\(last.id)-\(edge.id)", isLive = edge.id == Self.liveID
                let found = try (isLive ? nil : known[key]) ?? Self.renamed(from: before, to: tree, git: git)
                if !isLive { known[key] = found }
                out += found.map { .init(from: last.id, to: isLive ? nil : edge.id, was: $0[0], now: $0[1]) }
            }
            last = edge
        }
        if known != record.renames ?? [:] {
            record.renames = known
            try store(number).save(record)
        }
        return out
    }

    static func renamed(from old: String, to new: String, git: ChangeGit) throws -> [[String]] {
        guard old != new else { return [] }
        let data = try git.output(["diff-tree", "-r", "-z", "-M", "--diff-filter=R", "--name-status", old, new])
        let fields = data.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
        return stride(from: 0, to: fields.count - 2, by: 3).map { [fields[$0 + 1], fields[$0 + 2]] }
    }

    private func count(
        _ from: ChangeBoundary, _ to: ChangeBoundary, of record: inout TaskChangeRecord, git: ChangeGit
    ) throws -> ChangeCount {
        guard to.id != Self.liveID else {
            let state = ([to.capture.tree, to.world, to.capture.documents].map { $0 ?? "-" } + to.capture.large)
                .joined(separator: "\n")
            if record.liveCounts?.state != state { record.liveCounts = .init(state: state) }
            if let known = record.liveCounts?.from[from.id] { return known }
            let made = Self.count(try files(from, to, git: git))
            record.liveCounts?.from[from.id] = made
            return made
        }
        let key = "\(from.id)-\(to.id)"
        if let known = record.counts[key] { return known }
        let made = Self.count(try files(from, to, git: git))
        record.counts[key] = made
        return made
    }

    static func count(_ files: [ChangedFile]) -> ChangeCount {
        ChangeCount(files: files.count, added: files.map(\.added).reduce(0, +), removed: files.map(\.removed).reduce(0, +))
    }

    /// What the task changed between two states: what others brought
    /// meanwhile is laid over the first, so it is on both sides.
    private func files(_ from: ChangeBoundary, _ to: ChangeBoundary, git: ChangeGit) throws -> [ChangedFile] {
        var out: [ChangedFile] = []
        if let new = to.capture.documents {
            let old = try from.capture.documents ?? git.emptyTree()
            out += try Self.files(from: old, to: new, git: git).map { file in
                var file = file
                file.isDocument = true
                return file
            }
        }
        guard let right = to.capture.tree, let new = to.world, from.capture.tree == nil || from.world != nil
        else { return out }
        // Before the folder had a repository there was nothing.
        let left = try from.capture.tree ?? git.emptyTree(), old = try from.world ?? git.emptyTree()
        let carried = try TreeCarry(git: git).carry(from: old, to: new, onto: left)
        let mixed = Set(carried.mixed.map(\.text)).union(Set(to.mixed).subtracting(from.id == to.id ? [] : from.mixed))
        out += try Self.files(from: carried.tree, to: right, git: git).map { file in
            var file = file
            file.isMixed = mixed.contains(file.path) || file.oldPath.map { mixed.contains($0) } ?? false
            return file
        }
        return out + Self.large(to.capture.large.filter { !from.capture.large.contains($0) })
    }

    static func large(_ paths: [String]) -> [ChangedFile] {
        paths.map { ChangedFile(path: $0, status: .added, isLarge: true) }
    }

    /// The files that differ between two trees, a file moved told as one.
    static func files(from old: String, to new: String, git: ChangeGit) throws -> [ChangedFile] {
        guard old != new else { return [] }
        let data = try git.output([
            "diff-tree", "-r", "-z", "-M", "--raw", "--numstat", "--full-index", "--no-ext-diff", "--no-textconv", old, new,
        ])
        var fields = data.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }[...]
        var out: [ChangedFile] = []
        var places: [String: Int] = [:]
        while let head = fields.popFirst(), !head.isEmpty {
            if head.hasPrefix(":") {
                let parts = head.dropFirst().split(separator: " ").map(String.init)
                guard parts.count == 5, let first = fields.popFirst() else { break }
                let isMoved = parts[4].hasPrefix("R")
                guard let path = isMoved ? fields.popFirst() : first else { break }
                let gone = parts[1] == "000000", made = parts[0] == "000000"
                places[path] = out.count
                out.append(
                    ChangedFile(
                        path: path, oldPath: isMoved ? first : nil,
                        status: isMoved ? .renamed : made ? .added : gone ? .deleted : .modified,
                        old: made ? nil : parts[2], new: gone ? nil : parts[3],
                        // A submodule has a commit there, and no text.
                        isBinary: parts[0] == "160000" || parts[1] == "160000"))
            } else {
                let parts = head.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
                guard parts.count == 3 else { break }
                var path = parts[2]
                if path.isEmpty {
                    _ = fields.popFirst()
                    guard let to = fields.popFirst() else { break }
                    path = to
                }
                guard let place = places[path] else { continue }
                if let added = Int(parts[0]), let removed = Int(parts[1]) {
                    out[place].added = added
                    out[place].removed = removed
                } else {
                    out[place].isBinary = true
                }
            }
        }
        return out.filter { !$0.path.hasPrefix(TrackerScan.folderName + "/") }
    }

    private static func say(_ text: String) { TrackerDesk.log.error("Changes of a task: \(text, privacy: .public)") }
}

extension String {
    /// Itself, or nil when it is empty.
    fileprivate var nonEmpty: String? { isEmpty ? nil : self }
}
