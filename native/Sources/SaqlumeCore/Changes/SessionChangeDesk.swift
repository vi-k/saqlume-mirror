import Foundation

/// A moment of a session's work as the helper meets it, the copy taken
/// already.
struct SessionMoment: Sendable {
    enum Move: Equatable, Sendable {
        /// The session goes to work, whoever set it to.
        case begin
        /// The owner's words, or their packet of comments.
        case message(said: String, of: Int?, packet: Int?)
        /// The session stopped.
        case end
        /// The guard sent it back to work it had stopped at.
        case sentBack
        /// The tasks it holds may have changed, or its copy.
        case look
        /// Another session went to work in its copy; the copy is not taken.
        case shared
    }

    var move: Move
    /// When the copy was taken, and when the taking began.
    let at: Int
    var began: Int?
    let root: String
    var capture: ChangeCapture?
    /// Why there is no capture.
    var failed: String?
    /// The copy the session came from as it left it, when it was at work.
    var left: ChangeCapture?
    /// The tasks the session holds.
    var tasks: [Int] = []
    var isShared = false
    /// The session had messages before this one, and no changes kept.
    var isLate = false
    var named: NamedCopy?
    var home: SessionHome?
}

/// What the tab shows of a session besides the files.
struct SessionChangeSummary: Sendable {
    struct Stretch: Equatable, Sendable {
        let from: SessionBoundary
        /// Nil for the copy as it is.
        let to: SessionBoundary?
        /// The copy it ended in.
        let root: String
        var count = ChangeCount()
        var isShared = false
        /// A boundary inside it has no state, and two stretches are one.
        var isJoined = false
        /// The boundaries right before it have no state: what was done after
        /// them is not known.
        var isMissed = false
        /// The session left a copy that is gone, and what it did there last
        /// is not known.
        var isCut = false
        /// Git no longer has what it is told by.
        var isLost = false
    }

    var id = ""
    var stretches: [Stretch] = []
    /// The whole of the work, by the copies where it stayed.
    var totals: [Stretch] = []
    var uncommitted: ChangeCount?
    var isLate = false
    /// There are boundaries, and no state at any.
    var isMissed = false
    var repository = ""
    var objects = ""
    var alternates = ""
    var root = ""
    var home: SessionHome?
}

/// Keeps the changes of one project's sessions and answers of them (task
/// 453). As `TaskChangeDesk`, it waits on git: the caller runs one at a time
/// for a project.
struct SessionChangeDesk: Sendable {
    /// The helper's folder.
    let base: String
    /// The project's main copy.
    let project: String

    private var tasks: TaskChangeDesk { TaskChangeDesk(base: base, project: project) }

    /// The changes of the tasks the session of [record] may have held, and
    /// the repository its work is in as their project knows it.
    private func work(_ record: SessionChangeRecord) -> (tasks: TaskChangeDesk, repository: WorkRepository) {
        guard let home = record.home else { return (tasks, tasks.repositories.own) }
        let repositories = ProjectRepositories(project: home.tracker)
        return (
            TaskChangeDesk(base: base, project: repositories.own.folder, repositories: repositories),
            WorkRepository(folder: project, main: home.main, shared: ProjectGit.commonDir(project), line: 0)
        )
    }

    func store(_ session: String) -> TaskChangeStore {
        TaskChangeStore(base: base, project: project, owner: .session(session))
    }

    func load(_ session: String) -> SessionChangeRecord? {
        store(session).load(SessionChangeRecord.self) { $0.version == SessionChangeRecord.version }
    }

    func has(_ session: String) -> Bool { FileManager.default.fileExists(atPath: store(session).recordPath) }

    /// Takes the copy [root] as it is now.
    func capture(_ session: String, root: String, seconds: TimeInterval = TaskChangeDesk.captureSeconds)
        -> (capture: ChangeCapture?, failed: String?)
    {
        do {
            let (git, hasCode) = try store(session).git(root: root, seconds: seconds)
            guard hasCode else { return (nil, "no repository") }
            return (try ChangeCapture.take(git), nil)
        } catch {
            return (nil, String(describing: error))
        }
    }

    // MARK: Keeping

    /// Writes a moment down. Only the owner's words begin a record. Gives
    /// it when the window has something new to ask for: a boundary more, or
    /// the session in another copy.
    @discardableResult
    func keep(_ moment: SessionMoment, of session: String) throws -> SessionChangeRecord? {
        var record: SessionChangeRecord
        if let kept = load(session) {
            record = kept
        } else if case .message = moment.move {
            record = SessionChangeRecord(project: project, session: session)
            record.isLate = moment.isLate
        } else {
            return nil
        }
        let before = record
        try write(moment, into: &record)
        guard record != before else { return nil }
        try store(session).save(record)
        let isNews = record.boundaries.count != before.boundaries.count || record.snaps.last?.root != before.snaps.last?.root
        return isNews ? record : nil
    }

    private func write(_ moment: SessionMoment, into record: inout SessionChangeRecord) throws {
        if moment.move == .shared {
            guard record.isOpen, record.turns.last?.root == moment.root else { return }
            Self.settleShared(&record)
            return Self.meetOthers(&record, true)
        }
        Self.settleShared(&record)
        record.named = moment.named
        record.home = moment.home
        if case let .message(said, of, packet) = moment.move {
            // The same packet sent again, its answer lost.
            if let packet, record.boundaries.contains(where: { $0.packet == packet }) { return }
            // A packet has no words of its own here: the comments are its.
            if packet == nil {
                record.said = said
                record.saidOf = of
            }
        }
        guard let capture = moment.capture else {
            // Without a state the turn goes on as it was: what is not known
            // to be others' is shown as the session's.
            if moment.move != .look, moment.move != .end, !record.isOpen { reopen(&record) }
            if record.isOpen, record.turns.last?.root == moment.root { Self.meetOthers(&record, moment.isShared) }
            // Within a task the owner's words part nothing, but where the
            // work begins is said of it too.
            let isFirst = !record.boundaries.contains { $0.snap != nil }
            if case let .message(said, of, packet) = moment.move, moment.tasks.isEmpty || isFirst {
                let isMessage = moment.tasks.isEmpty
                record.boundaries.append(
                    SessionBoundary(
                        id: Self.nextID(record), kind: isMessage ? .message : .task, at: moment.at,
                        failed: moment.failed ?? "not taken", said: isMessage && packet == nil ? said : nil,
                        saidOf: isMessage ? of : nil, tasks: moment.tasks, packet: isMessage ? packet : nil))
            }
            return
        }
        let wasOpen = record.isOpen
        // The turn in a copy that went before its last state was taken: the
        // work there is seen by what came of it here.
        var gone: SessionTurn?
        if let last = record.snaps.last, last.root != moment.root {
            if record.isOpen {
                if let left = moment.left {
                    Self.snap(left, at: moment.at, isEnd: true, isShared: false, in: &record)
                } else if !FileManager.default.fileExists(atPath: last.root) {
                    gone = record.turns.last
                }
                try close(&record, at: moment.at)
                Self.forgetVisit(&record, backTo: moment.root)
            }
            // It stopped in the copy it left; what is here is seen when it
            // goes to work here.
            if moment.move == .end, gone == nil { return }
        }
        if let gone { open(&record, moment, capture, after: gone) }

        switch moment.move {
        case .begin, .message: open(&record, moment, capture)
        case .sentBack:
            if !record.isOpen { reopen(&record) }
            open(&record, moment, capture)
        case .look, .shared:
            guard wasOpen else { return }
            open(&record, moment, capture)
        case .end:
            guard record.isOpen else { return }
            Self.meetOthers(&record, moment.isShared)
            if record.tasks != moment.tasks { part(&record, moment, capture) }
            Self.snap(capture, at: moment.at, isEnd: true, isShared: moment.isShared, in: &record)
            return try close(&record, at: moment.at)
        }
        // Whoever is here as the session comes back was not in the work it
        // had stopped at.
        if wasOpen { Self.meetOthers(&record, moment.isShared) }
        part(&record, moment, capture)
        Self.meetOthers(&record, moment.isShared)
    }

    /// Others have worked in the copy since the last state, if [isShared].
    private static func meetOthers(_ record: inout SessionChangeRecord, _ isShared: Bool) {
        if isShared, let last = record.turns.indices.last { record.turns[last].isShared = true }
    }

    /// Parts the work here when the moment does.
    private func part(_ record: inout SessionChangeRecord, _ moment: SessionMoment, _ capture: ChangeCapture) {
        var isMessage = false
        var packet: Int?
        if case let .message(_, _, number) = moment.move {
            isMessage = moment.tasks.isEmpty
            packet = number
        }
        let isFirst = !record.boundaries.contains { $0.snap != nil }
        guard isMessage || isFirst || record.tasks != moment.tasks else { return }
        let hasWords = moment.tasks.isEmpty && packet == nil
        Self.snap(capture, at: moment.at, isEnd: false, isShared: moment.isShared, in: &record)
        record.boundaries.append(
            SessionBoundary(
                id: Self.nextID(record), kind: moment.tasks.isEmpty ? .message : .task, at: moment.at,
                snap: record.snaps.last?.id, said: hasWords ? record.said : nil,
                saidOf: hasWords ? record.saidOf : nil, tasks: moment.tasks, packet: isMessage ? packet : nil))
    }

    /// The session goes to work, unless it is at it. What it did in the
    /// copy of the turn [gone] came here meanwhile: the turn is as long.
    private func open(
        _ record: inout SessionChangeRecord, _ moment: SessionMoment, _ capture: ChangeCapture,
        after gone: SessionTurn? = nil
    ) {
        guard !record.isOpen else { return }
        // Nothing changed since it stopped: the turn goes on.
        if let last = record.snaps.last, last.root == moment.root, last.capture == capture { return reopen(&record) }
        let turn = (record.turns.last?.id ?? 0) + 1
        record.turns.append(
            SessionTurn(
                id: turn, root: moment.root, start: gone?.start ?? moment.began ?? moment.at,
                isShared: gone.map { $0.isShared || moment.isShared } ?? false))
        Self.snap(capture, at: moment.at, isEnd: false, isShared: moment.isShared, in: &record)
    }

    private func reopen(_ record: inout SessionChangeRecord) {
        guard let last = record.turns.indices.last else { return }
        record.turns[last].end = nil
        record.turns[last].journal = nil
        record.turns[last].claimed = []
        guard let snap = record.snaps.last, snap.isEnd else { return }
        record.turns[last].isShared = false
        if record.boundaries.contains(where: { $0.snap == snap.id }) || record.snaps.dropLast().last?.turn != snap.turn {
            record.snaps[record.snaps.count - 1].isEnd = false
        } else {
            // What it said of the work before it, the next state will.
            record.turns[last].isShared = snap.isShared ?? false
            record.snaps.removeLast()
        }
    }

    /// Puts a state into the open turn, unless the last one there is the
    /// same. With [isShared] others are at work in the copy as it is taken,
    /// and so in what comes after.
    private static func snap(
        _ capture: ChangeCapture, at: Int, isEnd: Bool, isShared: Bool, in record: inout SessionChangeRecord
    ) {
        guard let turn = record.turns.last else { return }
        defer { record.turns[record.turns.count - 1].isShared = isShared }
        if let last = record.snaps.last, last.turn == turn.id, last.capture == capture {
            record.snaps[record.snaps.count - 1].isEnd = last.isEnd || isEnd
            return
        }
        record.snaps.append(
            SessionSnap(
                id: (record.snaps.last?.id ?? 0) + 1, at: at, root: turn.root, turn: turn.id, capture: capture,
                isEnd: isEnd, isShared: turn.isShared))
    }

    /// The states of a record written before each said whether others had
    /// worked in the copy: their turn's word is theirs.
    private static func settleShared(_ record: inout SessionChangeRecord) {
        guard let turn = record.turns.last else { return }
        for place in record.snaps.indices.reversed() {
            guard record.snaps[place].turn == turn.id, record.snaps[place].isShared == nil else { return }
            record.snaps[place].isShared = turn.isShared
        }
    }

    /// The turn is over: what its copy's journal got meanwhile is kept with
    /// it.
    private func close(_ record: inout SessionChangeRecord, at: Int) throws {
        guard record.isOpen else { return }
        let last = record.turns.count - 1
        record.turns[last].end = at
        let journal = (try? journal(of: record.turns[last], in: record)) ?? []
        record.turns[last].journal = journal
        if journal.contains(where: Self.isBrought) {
            record.turns[last].claimed = ((try? claimed(besides: record)) ?? []).sorted()
        }
    }

    /// A copy the session went into, left as it was and came back from says
    /// nothing of its work, which goes on where it was. One that was told of
    /// already stays.
    private static func forgetVisit(_ record: inout SessionChangeRecord, backTo root: String) {
        guard let turn = record.turns.last, turn.journal?.isEmpty == true, record.turns.dropLast().last?.root == root
        else { return }
        let snaps = record.snaps.filter { $0.turn == turn.id }
        guard snaps.count == 1, let snap = snaps.first, snap.isEnd, !snap.isWorkedOut,
            !record.boundaries.contains(where: { $0.snap == snap.id })
        else { return }
        record.snaps.removeLast()
        record.turns.removeLast()
    }

    /// The ids past it are of the boundaries a copy left behind makes: they
    /// are told by the state, for they may be worked out more than once.
    private static let brokenIDs = 1_000_000

    private static func nextID(_ record: SessionChangeRecord) -> Int {
        (record.boundaries.map(\.id).filter { $0 < brokenIDs }.max() ?? 0) + 1
    }

    // MARK: Git

    /// Git over the copy [root], or over the main one when it is gone.
    private func git(_ session: String, root: String, seconds: TimeInterval = 30) throws -> ChangeGit {
        let there = FileManager.default.fileExists(atPath: root) ? root : project
        let made = try store(session).git(root: there, seconds: seconds)
        guard made.hasCode else { throw ChangeGitError(what: "rev-parse", said: "no repository") }
        return made.git
    }

    /// What the journal of the copy of [turn] got during it.
    private func journal(of turn: SessionTurn, in record: SessionChangeRecord) throws -> [RefJournal.Entry] {
        if let kept = turn.journal { return kept }
        guard FileManager.default.fileExists(atPath: turn.root) else { return [] }
        let entries = try RefJournal.read("HEAD", git: git(record.session, root: turn.root)).entries
            .filter { $0.at >= turn.start && $0.at <= turn.end ?? .max }
        // Of the very second it began in, what came before it is not its.
        let head = record.snaps.first { $0.turn == turn.id }?.capture.head
        let before = entries.lastIndex { $0.at == turn.start && $0.new == head }
        return Array(entries[(before.map { $0 + 1 } ?? 0)...])
    }

    private static func isBrought(_ entry: RefJournal.Entry) -> Bool {
        entry.new != entry.old && TaskOwnership.action(entry.message) != .made
    }

    /// The commits of the project's other work: its tasks but those this
    /// session held, and its other sessions.
    private func claimed(besides record: SessionChangeRecord) throws -> Set<String> {
        let git = try git(record.session, root: project)
        let work = work(record)
        let trunks = try work.tasks.trunks(git, root: project, of: work.repository)
        var out = work.tasks.claimed(besides: record.allTasks, trunks: trunks, in: work.repository)
        // The repository may have a tracker of its own, with other numbers.
        if record.home != nil { out.formUnion(tasks.claimed(besides: [], trunks: trunks, in: tasks.repositories.own)) }
        let folder = TaskChangeStore.folder(base: base, project: project)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        where name != record.session && ChangeOwner.isSession(name) {
            guard var other = load(name) else { continue }
            if other.isOpen, let last = other.turns.last {
                other.turns[other.turns.count - 1].journal = try? journal(of: last, in: other)
            }
            out.formUnion(other.made(through: .max))
        }
        return out.subtracting(record.made(through: .max))
    }

    // MARK: Working out

    /// Works out the states of [record] in their order. With [isLast] false
    /// the last copy the session came to is left for later while its work
    /// may still get there.
    private func workOut(_ record: inout SessionChangeRecord, isLast: Bool) throws {
        var place = 0
        while place < record.snaps.count {
            defer { place += 1 }
            guard !record.snaps[place].isWorkedOut else { continue }
            guard try workOut(place, in: &record, isLast: isLast) else { return }
        }
    }

    /// Works out one state; false while it cannot be yet.
    private func workOut(_ place: Int, in record: inout SessionChangeRecord, isLast: Bool) throws -> Bool {
        let snap = record.snaps[place]
        guard let tree = snap.capture.tree else { return false }
        let git = try git(record.session, root: snap.root)
        guard place > 0 else {
            record.snaps[0].foreign = LaidTree(tree)
            record.snaps[0].whole = LaidTree(tree)
            return true
        }
        let prior = record.snaps[place - 1]
        guard let whole = prior.whole, let was = prior.state else { return false }

        var step: SessionSnap.Step
        if prior.root != snap.root {
            let turn = record.turns.first { $0.id == snap.turn }
            guard isLast || turn?.end != nil || place + 1 < record.snaps.count else { return false }
            let known = prior.isEnd ? nil : try unseen(at: place, over: (whole.tree, was), in: record, git: git)
            guard let arrived = try known ?? arrival(of: (whole.tree, was), at: place, in: record, git: git) else {
                part(&record, at: place)
                record.snaps[place].foreign = LaidTree(tree)
                record.snaps[place].whole = LaidTree(tree)
                record.snaps[place].hasArrived = false
                return true
            }
            record.snaps[place].hasArrived = true
            if known == nil {
                if arrived.tree != tree || !arrived.mixed.isEmpty { record.snaps[place].arrived = arrived }
                if !prior.isEnd, whole.tree == was { record.snaps[place].isCut = true }
            }
            record.snaps[place].foreign = LaidTree(tree)
            step = .init(from: was, to: arrived.tree, mixed: arrived.mixed)
        } else if prior.turn == snap.turn {
            let foreign = try foreign(at: place, in: record, git: git)
            record.snaps[place].foreign = foreign
            step = .init(from: prior.foreign?.tree ?? was, to: foreign.tree, mixed: foreign.mixed)
        } else {
            // It did not work between: all of it is others'.
            record.snaps[place].foreign = LaidTree(tree)
            step = .init(from: was, to: tree)
        }
        if step.from != step.to {
            let laid = try TreeCarry(git: git, followsRenames: true).carry(from: step.from, to: step.to, onto: whole.tree)
            record.snaps[place].step = step
            record.snaps[place].whole = LaidTree(laid, with: whole.mixed + step.mixed)
        } else {
            record.snaps[place].whole = whole
        }
        return true
    }

    /// The state the turn began on with what others brought to the copy by
    /// the state at [place].
    private func foreign(at place: Int, in record: SessionChangeRecord, git: ChangeGit) throws -> LaidTree {
        let snap = record.snaps[place]
        guard let turn = record.turns.first(where: { $0.id == snap.turn }),
            let first = record.snaps.first(where: { $0.turn == snap.turn }), let began = first.capture.tree
        else { return LaidTree(snap.capture.tree ?? "") }
        let entries = try journal(of: turn, in: record).filter { $0.at <= snap.at }
        guard first.capture.head != snap.capture.head, let head = snap.capture.head, entries.contains(where: Self.isBrought)
        else { return LaidTree(began) }
        let (old, new, _) = try others(from: first.capture.head, to: head, by: entries, of: turn, in: record, git: git)
        let laid = try TreeCarry(git: git, followsRenames: true).carry(from: old.tree, to: new.tree, onto: began)
        return LaidTree(laid, with: old.mixed.union(new.mixed).map(\.text))
    }

    /// The state at [place], the first after a copy that went before its
    /// last state was taken, without what the session did there since the
    /// one before: that is told by the commits which came here meanwhile,
    /// [work] being what was seen of it. Nil when none of them are its.
    private func unseen(
        at place: Int, over work: (from: String, to: String), in record: SessionChangeRecord, git: ChangeGit
    ) throws -> LaidTree? {
        let snap = record.snaps[place]
        guard let turn = record.turns.first(where: { $0.id == snap.turn }), let tree = snap.capture.tree,
            let head = snap.capture.head
        else { return nil }
        let entries = try journal(of: turn, in: record).filter { $0.at <= snap.at }
        guard let first = entries.first, first.old != head else { return nil }
        let (_, new, hasOwn) = try others(from: first.old, to: head, by: entries, of: turn, in: record, git: git)
        guard hasOwn else { return nil }
        // What is not committed here is not known to be the session's.
        let carry = TreeCarry(git: git, followsRenames: true)
        let without = try carry.carry(from: git.tree(head), to: new.tree, onto: tree)
        let seen = try carry.carry(from: work.from, to: work.to, onto: without.tree)
        return LaidTree(seen, with: new.mixed.union(without.mixed).map(\.text))
    }

    /// What others did on the two lines of commits, to [old] and to [head],
    /// since these part, [entries] being the journal of the copy meanwhile;
    /// and whether any commit was the session's.
    private func others(
        from old: String?, to head: String, by entries: [RefJournal.Entry], of turn: SessionTurn,
        in record: SessionChangeRecord, git: ChangeGit
    ) throws -> (old: ForeignTree.Result, new: ForeignTree.Result, hasOwn: Bool) {
        let work = work(record)
        let trunks = try work.tasks.trunks(git, root: turn.root, of: work.repository)
        let claimed = try turn.end != nil ? Set(turn.claimed) : claimed(besides: record)
        let ownership = try TaskOwnership.read(
            journal: RefJournal(entries: entries),
            spans: [WorkSpan(head: old ?? "", start: turn.start, end: turn.end)], trunks: trunks,
            known: record.made(through: turn.id - 1), claimed: claimed, git: git)
        let others = ForeignTree(git: git, ownership: ownership, trunks: trunks)
        // The two lines of commits part here: what others did on the one
        // before is out of the copy, and what they did on this one is in.
        var met: String?
        if let from = old {
            let common = try git.attempt(["merge-base", from, head])
            met = String(decoding: common.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if common.status != 0 { met = nil }
        }
        let base = try met ?? git.emptyTree()
        func line(_ tip: String) -> String { met.map { "\($0)..\(tip)" } ?? tip }
        return (
            try others.others(along: old.map(line), from: base), try others.others(along: line(head), from: base),
            !ownership.own.isEmpty
        )
    }

    /// The first state in the copy the session came to, with the work of
    /// the copy it left over it, [work] being the pair of trees that work
    /// is between; nil when the work did not get there.
    private func arrival(
        of work: (from: String, to: String), at place: Int, in record: SessionChangeRecord, git: ChangeGit
    ) throws -> LaidTree? {
        let snap = record.snaps[place]
        guard let tree = snap.capture.tree else { return nil }
        if work.from == work.to { return LaidTree(tree) }
        let carry = TreeCarry(git: git)
        let next = record.snaps.dropFirst(place + 1).first { $0.turn == snap.turn }
        var states = [tree]
        if let turn = record.turns.first(where: { $0.id == snap.turn }) {
            states += try journal(of: turn, in: record).filter { entry in next.map { entry.at <= $0.at } ?? true }.map(\.new)
        }
        if let after = next?.capture.tree { states.append(after) }
        var seen: Set<String> = []
        for name in states {
            guard let state = try? git.tree(name), seen.insert(state).inserted else { continue }
            let laid = try carry.carry(from: work.from, to: work.to, onto: state)
            guard laid.tree == state, laid.mixed.isEmpty else { continue }
            return LaidTree(try carry.carry(from: work.from, to: work.to, onto: tree))
        }
        return nil
    }

    /// The work stayed in the copy left at the state before [place]: it
    /// ends there, and what follows is told apart.
    private func part(_ record: inout SessionChangeRecord, at place: Int) {
        let snap = record.snaps[place], prior = record.snaps[place - 1]
        let next = record.boundaries.firstIndex { (record.place(of: $0.snap) ?? -1) >= place } ?? record.boundaries.count
        let last = record.boundaries[..<next].last { $0.kind != .end }
        var made = [
            SessionBoundary(id: Self.brokenIDs + snap.id * 2, kind: .end, at: prior.at, snap: prior.id)
        ]
        if next == record.boundaries.count || record.boundaries[next].snap != snap.id, let last {
            made.append(
                SessionBoundary(
                    id: Self.brokenIDs + snap.id * 2 + 1, kind: last.kind, at: snap.at, snap: snap.id, said: last.said,
                    saidOf: last.saidOf, tasks: last.tasks, isContinued: true))
        }
        record.boundaries.insert(contentsOf: made, at: next)
    }

    // MARK: Answers

    /// Where what the window was last told is: its files are read by it.
    private func lookPath(_ session: String) -> String { store(session).folder + "/look.json" }

    private func looked(_ session: String) -> SessionChangeRecord? {
        guard let data = FileManager.default.contents(atPath: lookPath(session)),
            let record = try? JSONDecoder().decode(SessionChangeRecord.self, from: data),
            record.version == SessionChangeRecord.version
        else { return nil }
        return record
    }

    /// What there is of a session's changes, with the copy as it is in
    /// [live]; nil when nothing is kept.
    func summary(_ session: String, live: SessionMoment?) throws -> SessionChangeSummary? {
        guard var record = load(session) else { return nil }
        do {
            try workOut(&record, isLast: false)
        } catch {
            Self.say("\(session) is not worked out: \(error)")
        }
        var look = record
        if let live, let capture = live.capture { put(live, capture, into: &look) }
        do {
            try workOut(&look, isLast: true)
        } catch {
            Self.say("\(session) is not worked out as it is: \(error)")
        }
        let made = try told(&look)
        record.counts = look.counts.filter { Self.isKept($0.key, in: record) }
        try store(session).save(record)
        try JSONEncoder().encode(look).write(to: URL(fileURLWithPath: lookPath(session)), options: .atomic)
        return made
    }

    /// Whether [key], `<from>-<to>`, is between boundaries that are kept:
    /// any other is of the copy as it is, and its name may come again.
    private static func isKept(_ key: String, in record: SessionChangeRecord) -> Bool {
        key.split(separator: "-").allSatisfy { id in record.boundaries.contains { String($0.id) == id } }
    }

    /// The copy as it is, put after the last state for a look at it.
    private func put(_ live: SessionMoment, _ capture: ChangeCapture, into look: inout SessionChangeRecord) {
        Self.settleShared(&look)
        if look.isOpen, look.snaps.last?.root == live.root {
            Self.meetOthers(&look, live.isShared)
        } else {
            if look.isOpen { try? close(&look, at: live.at) }
            look.turns.append(SessionTurn(id: (look.turns.last?.id ?? 0) + 1, root: live.root, start: live.at))
        }
        Self.snap(capture, at: live.at, isEnd: false, isShared: live.isShared, in: &look)
    }

    /// What was told last, for the window to show while it is worked out
    /// anew.
    func kept(_ session: String) throws -> SessionChangeSummary? {
        guard has(session), var look = looked(session) else { return nil }
        return try told(&look)
    }

    /// The states between two boundaries: the places of the first and the
    /// last, nil for the copy as it is.
    private func places(_ from: Int, _ to: Int?, in record: SessionChangeRecord) -> (Int, Int)? {
        guard let left = record.place(of: record.boundaries.first { $0.id == from }?.snap) else { return nil }
        guard let to else { return (left, record.snaps.count - 1) }
        guard let right = record.place(of: record.boundaries.first { $0.id == to }?.snap), right >= left else { return nil }
        // Over a copy left behind there is no one change.
        return record.snaps[(left + 1)..<(max(left, right) + 1)].contains { $0.hasArrived == false } ? nil : (left, right)
    }

    private func told(_ record: inout SessionChangeRecord) throws -> SessionChangeSummary {
        var made = SessionChangeSummary(id: record.id, isLate: record.isLate, home: record.home)
        guard let last = record.snaps.last else {
            made.root = project
            made.isMissed = !record.boundaries.isEmpty
            return made
        }
        let git = try git(record.session, root: last.root)
        made.repository = git.folder
        made.objects = git.objects
        made.alternates = git.projectObjects
        made.root = last.root

        var from: SessionBoundary?
        var first: SessionBoundary?
        var isJoined = false
        // Whether the boundaries passed since the last end had no state, and
        // the same of those before the work at hand and the whole of it.
        var isPassed = false, isMissed = false, isWholeMissed = false
        func add(to next: SessionBoundary?) {
            guard let from else { return }
            var one = stretch(from, next, of: &record, git: git)
            one.isJoined = isJoined
            one.isMissed = isMissed
            made.stretches.append(one)
        }
        func addWhole(to next: SessionBoundary?) {
            guard let first else { return }
            var one = stretch(first, next, of: &record, git: git)
            one.isMissed = isWholeMissed
            made.totals.append(one)
        }
        for edge in record.boundaries {
            guard edge.snap != nil else {
                if from == nil { isPassed = true } else { isJoined = true }
                continue
            }
            add(to: edge)
            (isJoined, isMissed) = (false, isPassed)
            if edge.kind == .end {
                addWhole(to: edge)
                (from, first) = (nil, nil)
            } else {
                if first == nil { (first, isWholeMissed) = (edge, isPassed) }
                from = edge
            }
            isPassed = false
        }
        add(to: nil)
        addWhole(to: nil)
        // Of a copy that is gone nothing waits to be committed.
        if let tree = last.capture.tree, FileManager.default.fileExists(atPath: last.root) {
            let head = try? last.capture.head.map { try git.tree($0) } ?? git.emptyTree()
            made.uncommitted = try? head.map {
                TaskChangeDesk.count(
                    try TaskChangeDesk.files(from: $0, to: tree, git: git) + TaskChangeDesk.large(last.capture.large))
            }
        }
        return made
    }

    /// Stands for the copy as it is in the name of a count.
    private static let now = "now"

    private func stretch(
        _ from: SessionBoundary, _ to: SessionBoundary?, of record: inout SessionChangeRecord, git: ChangeGit
    ) -> SessionChangeSummary.Stretch {
        let places = places(from.id, to?.id, in: record)
        var made = SessionChangeSummary.Stretch(
            from: from, to: to, root: places.map { record.snaps[$0.1].root } ?? record.snaps.last?.root ?? project)
        made.isShared = places.map { isShared($0.0, $0.1, in: record) } ?? false
        made.isCut = places.map { record.snaps[$0.0...$0.1].dropFirst().contains { $0.isCut == true } } ?? false
        let key = "\(from.id)-\(to.map { String($0.id) } ?? Self.now)"
        if let known = record.counts[key] {
            made.count = known
        } else if let files = try? files(from.id, to?.id, of: record, git: git) {
            made.count = TaskChangeDesk.count(files)
            record.counts[key] = made.count
        } else {
            made.isLost = true
        }
        return made
    }

    private func isShared(_ from: Int, _ to: Int, in record: SessionChangeRecord) -> Bool {
        let turns = Dictionary(record.turns.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        return zip(record.snaps[from...to], record.snaps[from...to].dropFirst()).contains {
            // Out of a copy that is gone the work goes on into the next.
            ($0.turn == $1.turn || ($0.root != $1.root && !$0.isEnd))
                && $1.isShared ?? (turns[$0.turn]?.isShared == true)
        }
    }

    /// The files between two boundaries of a session whose summary was
    /// given, or those not committed.
    func files(_ session: String, _ range: ChangeRange) throws -> [ChangedFile] {
        guard let record = looked(session), let last = record.snaps.last else { return [] }
        let git = try git(session, root: last.root)
        switch range {
        case .uncommitted:
            guard let tree = last.capture.tree else { return [] }
            let head = try last.capture.head.map { try git.tree($0) } ?? git.emptyTree()
            return try TaskChangeDesk.files(from: head, to: tree, git: git) + TaskChangeDesk.large(last.capture.large)
        case let .between(from, to): return try files(from, to, of: record, git: git)
        }
    }

    private func files(_ from: Int, _ to: Int?, of record: SessionChangeRecord, git: ChangeGit) throws -> [ChangedFile] {
        guard let (first, last) = places(from, to, in: record) else {
            throw ChangeGitError(what: "changes", said: "no states between \(from) and \(to.map(String.init) ?? "now")")
        }
        let states = record.snaps[first...last]
        guard states.allSatisfy(\.isWorkedOut), let begun = states.first?.state, let right = states.last?.state else {
            throw ChangeGitError(what: "changes", said: "not worked out")
        }
        var left = LaidTree(begun)
        let carry = TreeCarry(git: git, followsRenames: true)
        // From where the work in this copy began it is laid already.
        if first == 0 || record.snaps[first].hasArrived == false, let whole = states.last?.whole {
            left = whole
        } else {
            for step in states.dropFirst().compactMap(\.step) {
                left = LaidTree(try carry.carry(from: step.from, to: step.to, onto: left.tree), with: left.mixed + step.mixed)
            }
        }
        let mixed = Set(left.mixed)
        // A large file of others is not kept either: only that it was there.
        var known = Set(states.first?.capture.large ?? [])
        for (one, next) in zip(states, states.dropFirst()) where one.turn != next.turn {
            known.formUnion(Set(next.capture.large).subtracting(one.capture.large))
        }
        return try TaskChangeDesk.files(from: left.tree, to: right, git: git).map { file in
            var file = file
            file.isMixed = mixed.contains(file.path) || file.oldPath.map { mixed.contains($0) } ?? false
            return file
        } + TaskChangeDesk.large((states.last?.capture.large ?? []).filter { !known.contains($0) })
    }

    /// The files renamed between the states of a session whose summary was
    /// given, each and the one after it.
    func renames(_ session: String) throws -> [TaskChangeDesk.Rename] {
        guard let look = looked(session), let last = look.snaps.last, var record = load(session) else { return [] }
        let git = try git(session, root: last.root)
        var out: [TaskChangeDesk.Rename] = []
        let edges = look.boundaries.compactMap { edge in look.place(of: edge.snap).map { (id: Int?(edge.id), snap: look.snaps[$0]) } }
        var known = record.renames
        for (one, next) in zip(edges, edges.dropFirst() + [(id: nil, snap: last)]) {
            guard let from = one.id, let before = one.snap.state, let after = next.snap.state else { continue }
            let key = next.id.map { "\(from)-\($0)" }
            let found = try key.flatMap { known[$0] } ?? TaskChangeDesk.renamed(from: before, to: after, git: git)
            if let key { known[key] = found }
            out += found.map { .init(from: from, to: next.id, was: $0[0], now: $0[1]) }
        }
        known = known.filter { Self.isKept($0.key, in: record) }
        if known != record.renames {
            record.renames = known
            try store(session).save(record)
        }
        return out
    }

    // MARK: What is kept

    /// The desks with a record of session [session], that of the project it
    /// worked in last first.
    static func kept(base: String, session: String) -> [SessionChangeDesk] {
        projects(base).map { $0 + "/" + session }.filter { ChangeOwner.isSession(session) && hasRecord($0) }
            .sorted { written($0) > written($1) }.compactMap { desk(base, $0) }
    }

    /// Takes away everything of [session] in every project, a copy taken
    /// with nothing written of it too.
    static func forget(base: String, session: String) {
        guard ChangeOwner.isSession(session) else { return }
        for folder in projects(base) { try? FileManager.default.removeItem(atPath: folder + "/" + session) }
    }

    /// Every session something is kept of.
    static func sessions(base: String) -> [String: [SessionChangeDesk]] {
        var out: [String: [SessionChangeDesk]] = [:]
        for folder in projects(base) {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
            where ChangeOwner.isSession(name) {
                if let desk = desk(base, folder + "/" + name) { out[name, default: []].append(desk) }
            }
        }
        return out
    }

    private static func projects(_ base: String) -> [String] {
        let all = base + "/changes"
        return ((try? FileManager.default.contentsOfDirectory(atPath: all)) ?? []).map { all + "/" + $0 }
    }

    private static func hasRecord(_ folder: String) -> Bool {
        FileManager.default.fileExists(atPath: folder + "/changes.json")
    }

    private static func written(_ folder: String) -> Date {
        let known = try? FileManager.default.attributesOfItem(atPath: folder + "/changes.json")
        return known?[.modificationDate] as? Date ?? .distantPast
    }

    /// The desk whose folder of a session [folder] is, by the record in it.
    private static func desk(_ base: String, _ folder: String) -> SessionChangeDesk? {
        guard let data = FileManager.default.contents(atPath: folder + "/changes.json"),
            let record = try? JSONDecoder().decode(SessionChangeRecord.self, from: data)
        else { return nil }
        let desk = SessionChangeDesk(base: base, project: record.project)
        return desk.store(record.session).folder == folder ? desk : nil
    }

    func forget(_ session: String) { try? FileManager.default.removeItem(atPath: store(session).folder) }

    /// Keeps the texts [blobs] while the record is: the owner's comments
    /// stand on them. Gives those there are not.
    func keepTexts(_ session: String, _ blobs: [String]) throws -> [String] {
        guard var record = load(session), let last = record.snaps.last, !blobs.isEmpty else { return blobs }
        let kinds = try git(session, root: last.root).output(
            ["cat-file", "--batch-check=%(objecttype)"], input: Data(blobs.map { $0 + "\n" }.joined().utf8))
        // One line for each asked: `blob`, or `<name> missing`.
        let there = zip(blobs, String(decoding: kinds, as: UTF8.self).split(separator: "\n")).filter { $1 == "blob" }.map(\.0)
        let new = there.filter { !record.kept.contains($0) }
        if !new.isEmpty {
            record.kept += new
            try store(session).save(record)
        }
        return blobs.filter { !there.contains($0) }
    }

    /// The most objects a session's folder holds before those nothing stands
    /// on go: each look at the copy leaves some.
    static let mostObjects = 1_000

    /// Takes away the objects neither the record nor what the window was
    /// last told stands on, when there are many.
    func sweepObjects(_ session: String, most: Int = SessionChangeDesk.mostObjects, olderThan age: TimeInterval = 3_600)
        throws
    {
        let files = FileManager.default, objects = store(session).objects
        let loose = ((try? files.contentsOfDirectory(atPath: objects)) ?? []).filter { $0.count == 2 }.flatMap { part in
            ((try? files.contentsOfDirectory(atPath: objects + "/" + part)) ?? []).map { (name: part + $0, path: "\(objects)/\(part)/\($0)") }
        }
        guard loose.count > most, let record = load(session) else { return }
        var tips = Set(record.kept)
        for snap in record.snaps + (looked(session)?.snaps ?? []) {
            tips.formUnion(
                [
                    snap.capture.tree, snap.step?.from, snap.step?.to, snap.foreign?.tree, snap.whole?.tree,
                    snap.arrived?.tree,
                ].compactMap { $0 })
        }
        // Git no longer has one of them: what else goes with it cannot be
        // told, and nothing is taken.
        let listed = try git(session, root: project).lines(
            ["rev-list", "--objects", "--stdin"], input: Data(tips.map { $0 + "\n" }.joined().utf8))
        let used = Set(listed.map { String($0.prefix { $0 != " " }) })
        let now = Date()
        for one in loose where !used.contains(one.name) {
            let known = try? files.attributesOfItem(atPath: one.path)
            guard let at = known?[.modificationDate] as? Date, now.timeIntervalSince(at) > age else { continue }
            try? files.removeItem(atPath: one.path)
        }
    }

    private static func say(_ text: String) { TrackerDesk.log.error("Changes of a session: \(text, privacy: .public)") }
}
