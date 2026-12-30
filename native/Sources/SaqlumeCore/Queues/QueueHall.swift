import Foundation

/// The desks of all the queues, one to a queue: that of the machine's heavy
/// runs (task 548) and those of the projects' own (task 543). What is done for
/// every queue is done here for all of them; how the two kinds differ is
/// `QueueKind.swift`.
///
/// The hall knows which queues there are and hands a request to its desk; the
/// order, the grants and what a waiter is told are the desk's. A project's queue
/// is changed and taken away here too, and only empty: while it is being
/// changed nobody is let to its desk. The desk of the runs comes with the hall
/// and stays.
actor QueueHall {
    enum Taken {
        case taken(LoadAnswer, AsyncStream<LoadEvent>)
        /// The queue is being changed, or was: the wrapper asks again.
        case changing
    }

    enum Changed: Equatable, Sendable {
        case done
        /// Somebody stands in the queue, or may.
        case busy
        /// The queue is another than the one the change is of.
        case moved
        /// Nothing was written, and why.
        case failed(String)
    }

    /// What is asked of the processes: which of `files` the processes `of`, or
    /// their children, have open. Asked only of a place of a run taken past
    /// the desk, whose holder nobody else names.
    typealias HoldersReading = @Sendable (_ of: Set<ProcessIdentity>, _ files: Set<LoadFileID>) async
        -> [ProcessIdentity: Set<LoadFileID>]

    /// What makes a change in a project's `queues.json`: the project's desk,
    /// which alone writes in `.saqlume`. The hall calls it, and it never calls
    /// the hall.
    typealias Describing = @Sendable (_ project: String, QueueFile.Edit) async throws -> Void

    let store: QueueStore
    private let describe: Describing
    private let placesRoot: String
    private let clock: @Sendable () -> Date
    private var terms: LoadTerms
    /// The desk of the machine's heavy runs, one of `desks`: for what only a
    /// run can do, and for its own settings.
    nonisolated let runs: LoadDesk
    private let holding: HoldersReading
    private var desks: [QueueKey: LoadDesk]
    /// The queues being changed, and how many requests are on their way to
    /// each desk: the two never meet.
    private var changing: Set<QueueKey> = []
    /// The projects whose landings are being changed.
    private var changingLandings: Set<String> = []
    private var firstCycle: Date?
    private var coming: [QueueKey: Int] = [:]
    /// Everyone who stands in a queue and the processes above them: no run of
    /// the machine and no periodic run among them is made to stand.
    private(set) var busy: Set<ProcessIdentity> = []
    private var tellBusy: @Sendable (Set<ProcessIdentity>) async -> Void = { _ in }
    private var watches: [QueueKey: Task<Void, Never>] = [:]
    private var pinning = false
    private var pinAgain = false
    private var tellRuns: @Sendable (LoadDeskState) async -> Void = { _ in }
    private var tellShown: @Sendable ([ProjectQueueState]) async -> Void = { _ in }
    /// The queues as they were last shown; nil before the first time.
    private var shown: [ProjectQueueState]?
    private var showing = false
    private var showAgain = false
    private var unwinding = false
    private var unwindAgain = false

    init(
        store: QueueStore, placesRoot: String, runs: LoadDesk, terms: LoadTerms = LoadTerms(),
        clock: @escaping @Sendable () -> Date,
        holding: @escaping HoldersReading = { _, _ in [:] }, describe: @escaping Describing
    ) {
        self.store = store
        self.describe = describe
        self.placesRoot = placesRoot
        self.runs = runs
        desks = [.runs: runs]
        self.clock = clock
        self.terms = terms
        self.holding = holding
        // By what is allowed, whatever the project says now: whoever stood in
        // a queue changed since stands in the one they came to.
        for queue in store.permissions() where desks[queue.key] == nil {
            desks[queue.key] = Self.makeDesk(
                queue, store: store, placesRoot: placesRoot, settled: false, terms: terms, clock: clock)
        }
        for rule in store.landings() {
            for branch in [rule.into] + store.branches(of: rule.project) {
                let queue = QueueDescription(landing: rule, branch: branch)
                guard desks[queue.key] == nil else { continue }
                desks[queue.key] = Self.makeDesk(
                    queue, store: store, placesRoot: placesRoot, settled: false, terms: terms, clock: clock)
            }
        }
    }

    deinit {
        for watch in watches.values { watch.cancel() }
    }

    /// From now on `tell` hears of every change of `busy`, after the desk of
    /// runs; `runs` of every change of that desk, and `show` of every change of
    /// what the window shows of the projects' queues. Both hear at once how it
    /// is now: a queue nobody stands in changes nothing by itself, and what the
    /// desk of runs found before this is no change any more.
    func watch(
        _ tell: @escaping @Sendable (Set<ProcessIdentity>) async -> Void,
        runs: @escaping @Sendable (LoadDeskState) async -> Void,
        show: @escaping @Sendable ([ProjectQueueState]) async -> Void
    ) async {
        tellBusy = tell
        tellRuns = runs
        tellShown = show
        for (key, desk) in desks { await watch(key, desk) }
        await self.show()
    }

    /// Nobody hears of anything any more.
    func stop() {
        for watch in watches.values { watch.cancel() }
        watches = [:]
        tellBusy = { _ in }
        tellRuns = { _ in }
        tellShown = { _ in }
    }

    private func watch(_ key: QueueKey, _ desk: LoadDesk) async {
        let changes = await desk.changes()
        // Before the changes are heard, not beside them: an older state never
        // comes after a newer.
        if key == .runs { await changed(key) }
        watches[key]?.cancel()
        watches[key] = Task { [weak self] in
            // A desk has one stream of its changes: all that hangs on it is
            // done here.
            for await _ in changes { await self?.changed(key) }
        }
    }

    /// The runs change with every look at the machine, and nothing of the
    /// projects' queues is read for that.
    private func changed(_ key: QueueKey) async {
        if key == .runs {
            await tellRuns(await runs.state())
        } else {
            await pin()
            await show()
        }
    }

    /// What the owner set of the rules every queue goes by (task 562).
    func setTerms(_ new: LoadTerms) async {
        terms = new
        for desk in desks.values { await desk.setTerms(new) }
    }

    /// Every queue there is, by its key.
    var all: [QueueKey: LoadDesk] { desks }

    /// The projects' own alone.
    var projects: [QueueKey: LoadDesk] { desks.filter { !$0.key.isMachine } }

    func desk(_ key: QueueKey) -> LoadDesk? { desks[key] }

    enum Opened {
        case desk(LoadDesk)
        /// The project's landings are being changed: the wrapper asks again.
        case changing
        /// The project says another thing of it than the owner allowed.
        case unallowed
        case none
    }

    /// The desk of a queue. A branch's is made by the first to stand there
    /// (task 545), and `tidy` takes it away. Whoever is `holding` a place
    /// already goes on in it, whatever the project says since.
    func open(project: String, name: String, holding: Bool = false) async -> Opened {
        let key = QueueKey.project(root: project, name: name)
        if holding, let desk = desks[key] { return .desk(desk) }
        let branch = LandingBranch.branch(of: name)
        // Both files are written while it is being changed.
        guard !changing.contains(key), branch == nil || !changingLandings.contains(project) else { return .changing }
        let found = store.read(project: project, name: name)
        if case .unallowed = found { return .unallowed }
        if let desk = desks[key] { return .desk(desk) }
        guard let branch, case let .queue(queue) = found else { return .none }
        return .desk(await makeDesk(of: branch, queue))
    }

    private func makeDesk(of branch: String, _ queue: QueueDescription) async -> LoadDesk {
        // Without the note a new helper makes the desk once one of those who
        // stood there is back.
        try? store.noteBranch(branch, project: queue.project)
        let settled = firstCycle.map { clock().timeIntervalSince($0) >= terms.grace } ?? false
        let desk = Self.makeDesk(queue, store: store, placesRoot: placesRoot, settled: settled, terms: terms, clock: clock)
        desks[queue.key] = desk
        await watch(queue.key, desk)
        return desk
    }

    nonisolated func files(project: String, name: String) -> QueuePlaceFiles {
        QueuePlaceFiles(project: project, name: name, root: placesRoot)
    }

    /// Hands a request to `desk`, the one `desk(_:)` gave for the queue.
    func take(_ take: LoadTake, in key: QueueKey, desk: LoadDesk, connection: LoadConnection) async -> Taken {
        guard !changing.contains(key), desks[key] === desk else { return .changing }
        coming[key, default: 0] += 1
        let (answer, events) = await desk.take(take, connection: connection)
        coming[key] = (coming[key] ?? 1) - 1
        if !key.isMachine { await pin() }
        return .taken(answer, events)
    }

    /// The sampling cycle ran: a waiter back from the helper before this one
    /// is served after the first one's grace.
    func cycle() async {
        if firstCycle == nil { firstCycle = clock() }
        for desk in desks.values { await desk.cycle() }
        await tidy()
        await unwind()
    }

    // MARK: - Changing

    /// Makes queue `name` of `project` be `queue`, or none. Only an empty one:
    /// a wrapper reads the description under its place's lock, and with every
    /// lock in hand here nobody has read what is about to change.
    /// With `was`, only while the queue is still that, and with `said`, only
    /// while the project's file still says that of it.
    func change(
        project: String, name: String, to queue: QueueDescription?, was: QueueProposal.Shape?? = nil,
        said: QueueProposal.Shape?? = nil
    ) async -> Changed {
        let key = QueueKey.project(root: project, name: name)
        guard !changing.contains(key), (coming[key] ?? 0) == 0 else { return .busy }
        changing.insert(key)
        defer { changing.remove(key) }
        if let desk = desks[key], await !Self.isEmpty(desk) { return .busy }
        let files = files(project: project, name: name)
        var locks: [QueuePlaceLock] = []
        defer { locks.forEach { $0.letGo() } }
        for place in 1...QueueDescription.maximumPlaces {
            switch files.lock(place) {
            case let .locked(lock): locks.append(lock)
            case .busy: return .busy
            case let .refused(reason): return .failed(reason)
            }
        }
        if let was {
            guard store.shape(project: project, name: name) == was else { return .moved }
        }
        if let said, store.said(project: project, name: name) != said { return .moved }
        let isBranch = LandingBranch.branch(of: name) != nil
        if let failure = await write(
            project,
            isBranch ? nil : .queue(
                name: name, queue.flatMap { QueueFile.Queue(name: name, places: $0.places, purpose: $0.purpose) }),
            back: .queue(name: name, store.said(project: project, name: name).flatMap {
                QueueFile.Queue(name: name, places: $0.places, purpose: $0.purpose)
            }),
            allow: { [store] in
                if let queue {
                    try store.allow(queue)
                } else {
                    try store.remove(project: project, name: name)
                }
            })
        { return .failed(failure) }
        watches.removeValue(forKey: key)?.cancel()
        desks[key] = queue.map {
            Self.makeDesk($0, store: store, placesRoot: placesRoot, settled: true, terms: terms, clock: clock)
        }
        if let desk = desks[key] { await watch(key, desk) }
        await show()
        return .done
    }

    /// What the project says first, then what is allowed: the helper gone in
    /// between leaves a description that waits for the owner, never a
    /// permission of what they did not see. The permission not written, the
    /// description goes back. Nil when both are; else why not.
    private func write(
        _ project: String, _ edit: QueueFile.Edit?, back: QueueFile.Edit, allow: () throws -> Void
    ) async -> String? {
        func words(_ error: any Error) -> String {
            (error as? any HelperRouteFailure)?.routeFailureMessage ?? error.localizedDescription
        }
        // Nothing to take out of a file that has none of it, or is not there.
        let isSaid = edit.map { edit in
            guard case let .contents(said) = QueueFile.read(project) else { return edit == back }
            return said.making(edit) == said
        } ?? true
        if let edit, !isSaid {
            do { try await describe(project, edit) } catch { return words(error) }
        }
        do {
            try allow()
            return nil
        } catch {
            if !isSaid { try? await describe(project, back) }
            return words(error)
        }
    }

    // MARK: - Landings

    /// Makes the landings of `project` go by `rule`, or no more. Those who
    /// stand go where they stood for, so a rule is changed whoever does; it is
    /// taken away with every branch's queue empty, and they go with it.
    func changeLanding(
        project: String, to rule: LandingRule?, was: QueueProposal.Shape?? = nil, said: QueueProposal.Shape?? = nil
    ) async -> Changed {
        guard changingLandings.insert(project).inserted else { return .busy }
        defer { changingLandings.remove(project) }
        func isMoved() -> Bool {
            if let said, store.said(project: project, name: LandingRule.askName) != said { return true }
            guard let was else { return false }
            return store.shape(project: project, name: LandingRule.askName) != was
        }
        if let rule {
            guard !isMoved() else { return .moved }
            let said = store.said(project: project, name: LandingRule.askName)?.landing
            if let failure = await write(
                project, .landing(rule.shape), back: .landing(said), allow: { [store] in try store.allow(rule) })
            { return .failed(failure) }
            let queue = QueueDescription(landing: rule, branch: rule.into)
            if desks[queue.key] == nil { _ = await makeDesk(of: rule.into, queue) }
            await show()
            return .done
        }
        let keys = desks.keys.filter { $0.branch(in: project) != nil }
        guard keys.allSatisfy({ !changing.contains($0) && (coming[$0] ?? 0) == 0 }) else { return .busy }
        changing.formUnion(keys)
        defer { changing.subtract(keys) }
        var locks: [QueuePlaceLock] = []
        defer { locks.forEach { $0.letGo() } }
        for key in keys {
            guard case let .project(_, name) = key else { continue }
            if let desk = desks[key], await !Self.isEmpty(desk) { return .busy }
            switch files(project: project, name: name).lock(1) {
            case let .locked(lock): locks.append(lock)
            case .busy: return .busy
            case let .refused(reason): return .failed(reason)
            }
        }
        guard !isMoved() else { return .moved }
        let said = store.said(project: project, name: LandingRule.askName)?.landing
        if let failure = await write(
            project, .landing(nil), back: .landing(said), allow: { [store] in try store.removeLanding(of: project) })
        { return .failed(failure) }
        for key in keys {
            watches.removeValue(forKey: key)?.cancel()
            desks[key] = nil
        }
        await show()
        return .done
    }

    /// Takes away the queues of branches nobody stands in: all but that of the
    /// branch the project lands into, and one the owner holds.
    private func tidy() async {
        for (key, desk) in desks {
            guard case let .project(project, name) = key, let branch = key.branch(in: project) else { continue }
            let state = await desk.state()
            guard !state.held, state.holders.isEmpty, state.waiting.isEmpty, state.standing.isEmpty, state.outside.isEmpty
            else { continue }
            switch store.landing(of: project) {
            case let .rule(rule) where rule.into == branch: continue
            // What it says may be back, or be allowed.
            case .unreadable, .unallowed: continue
            case .rule, .none: _ = await change(project: project, name: name, to: nil)
            }
        }
    }

    /// The branches' queues somebody stands in, of `project` or of all, with
    /// that of the branch landed into, which is always there, and the held.
    func branchQueues(of project: String? = nil) async -> [BranchQueue] {
        var found: [BranchQueue] = []
        for (key, desk) in desks {
            guard case let .project(root, name) = key, project == nil || project == root,
                  let branch = key.branch(in: root), let rule = store.landingPermission(of: root)
            else { continue }
            let state = await desk.state()
            let standings = await desk.standings()
            let entries = standings.holders + standings.waiting
            // Of landings the project says nothing of any more, only those who
            // stand are seen.
            let isDefault = rule.into == branch && store.shape(project: root, name: LandingRule.askName) != nil
            guard isDefault || state.held || !entries.isEmpty || !state.outside.isEmpty else { continue }
            let record = state.outside.isEmpty ? nil : files(project: root, name: name).record(1)
            var isLeaving = entries.allSatisfy { $0.ask.onward != nil }
            if !state.outside.isEmpty {
                if case .onward? = record?.landing {} else { isLeaving = false }
            }
            found.append(BranchQueue(
                queue: QueueDescription(landing: rule, branch: branch), state: state,
                landing: isDefault ? rule.shape : nil, isOnlyLeft: !isDefault && !state.held && isLeaving))
        }
        return found.sorted { $0.queue.name < $1.queue.name }
    }

    struct BranchQueue {
        let queue: QueueDescription
        let state: LoadDeskState
        /// Of the branch landed into when none is named.
        let landing: LandingShape?
        /// Nobody lands into the branch: whoever stands here holds it while it
        /// is landed itself, and the window shows that where it goes.
        let isOnlyLeft: Bool
    }

    private static func isEmpty(_ desk: LoadDesk) async -> Bool {
        let state = await desk.state()
        // In a helper's first seconds those who stood at the last one are not
        // back yet.
        guard state.holders.isEmpty, state.waiting.isEmpty, state.standing.isEmpty else { return false }
        return await desk.isPastGrace()
    }

    /// The projects' own queues as the owner allowed them, of `project` or of
    /// all, by name. One the project says another thing of is as it was till
    /// they answer; one it says nothing of is there while somebody stands in
    /// it.
    func ownQueues(of project: String? = nil) async -> [(queue: QueueDescription, state: LoadDeskState)] {
        var found: [(queue: QueueDescription, state: LoadDeskState)] = []
        for queue in store.permissions() where project == nil || queue.project == project {
            guard let desk = desks[queue.key] else { continue }
            let state = await desk.state()
            let isStood = !state.holders.isEmpty || !state.waiting.isEmpty || !state.outside.isEmpty
            guard isStood || store.shape(project: queue.project, name: queue.name) != nil else { continue }
            found.append((queue, state))
        }
        return found
    }

    // MARK: - The window

    /// A project's file changed: what is shown goes by it.
    func filesChanged() async { await show() }

    /// Tells the window's side how the queues are, when that is not what it
    /// was told. One telling at a time, so an older one never comes last.
    private func show() async {
        guard !showing else {
            showAgain = true
            return
        }
        showing = true
        defer { showing = false }
        repeat {
            showAgain = false
            var now: [ProjectQueueState] = []
            for (queue, state) in await ownQueues() { now.append(ProjectQueueState(queue, desk: state)) }
            for branch in await branchQueues() where !branch.isOnlyLeft {
                now.append(ProjectQueueState(branch.queue, landing: branch.landing, desk: branch.state))
            }
            now.sort { ($0.project, $0.name) < ($1.project, $1.name) }
            guard now != shown else { continue }
            shown = now
            await tellShown(now)
        } while showAgain
    }

    // MARK: - Pauses

    /// Says who is busy in the projects' queues now: a run is not kept from a
    /// pause by standing in the queue of runs. A paused run keeps its whole tree
    /// from going, the holder of a queue's place in it too. The wrapper itself
    /// is among them: a shell whose only command it is becomes it, and a
    /// routine's command is then the wrapper, with nobody of the run above it
    /// (the review of task 543, round 1, finding 2).
    private func pin() async {
        guard !pinning else {
            pinAgain = true
            return
        }
        pinning = true
        defer { pinning = false }
        repeat {
            pinAgain = false
            var now: Set<ProcessIdentity> = []
            for desk in projects.values {
                let standings = await desk.standings()
                for entry in standings.holders + standings.waiting { now.formUnion(Self.lineage(entry)) }
            }
            guard now != busy else { continue }
            busy = now
            await runs.setBusy(now)
            await tellBusy(now)
        } while pinAgain
    }

    /// Whoever stands in a queue and the processes above them.
    private static func lineage(_ entry: LoadEntry) -> Set<ProcessIdentity> {
        Set(entry.ask.ancestry + [entry.ask.keeper].compactMap { $0 })
    }

    // MARK: - Circles

    /// Whether a process stands inside a place of a project's queue: it shows
    /// the place's token, and the place's command is `lineage`, the process
    /// itself or one above it.
    func stands(within tokens: [String], lineage: Set<ProcessIdentity>) -> Bool {
        guard !tokens.isEmpty else { return false }
        return desks.keys.contains { key in
            placesTaken(key).values.contains { record in
                tokens.contains(record.token) && record.command.map(lineage.contains) == true
            }
        }
    }

    /// Turns away whoever closes a circle, till there is none. Called after
    /// every request, not before it: of two that close one together the later
    /// call sees both.
    func unwind() async {
        guard !unwinding else {
            unwindAgain = true
            return
        }
        unwinding = true
        defer { unwinding = false }
        repeat {
            unwindAgain = false
            // Read twice: the desks are read one after another, and a place
            // that passed on in between may look like a circle once.
            while let victim = await circle()?.victim(), await circle()?.victim() == victim {
                let reason = victim.queue.turnsAway ? victim.reason : nil
                guard await desks[victim.queue]?.turnAway(victim.token, reason: reason) == true else { break }
            }
        } while unwindAgain
    }

    /// All the queues as they are now; nil when nobody waits inside a place.
    private func circle() async -> QueueCircle? {
        var standings: [QueueKey: LoadStandings] = [:]
        for (key, desk) in desks { standings[key] = await desk.standings(owners: true) }
        // A circle takes two queues, one of them a project's.
        guard standings.contains(where: { !$0.key.isMachine && !$0.value.waiting.isEmpty }) else { return nil }

        var lines: [QueueKey: QueueCircle.Line] = [:]
        var waiting: [(queue: QueueKey, entry: LoadEntry)] = []
        var owners: [QueueCircle.Holder: LoadPlaceOwner] = [:]
        var unnamed: [QueueCircle.Holder: Set<LoadFileID>] = [:]
        for (key, now) in standings {
            // One the owner keeps from going waits for the owner.
            waiting += now.waiting.filter { $0.reasons.isEmpty && $0.keptAt == nil }.map { (key, $0) }
            var held = Dictionary(uniqueKeysWithValues: now.holders.map { ($0.place ?? 0, $0.ask.label) })
            for place in now.outside { held[place.place] = place.label ?? key.nameless }
            lines[key] = QueueCircle.Line(held: held, free: now.free)
            for (place, owner) in now.owners { owners[QueueCircle.Holder(queue: key, place: place)] = owner }
            if !now.unnamed.isEmpty {
                for (place, files) in await desks[key]?.fileIDs(ofPlaces: now.unnamed) ?? [:] {
                    unnamed[QueueCircle.Holder(queue: key, place: place)] = files
                }
            }
        }

        // Whoever waits for another queue may stand inside such a place: the
        // processes above it say so, having the place's file open.
        var open: [ProcessIdentity: Set<LoadFileID>] = [:]
        let asked = waiting.filter { waiter in unnamed.keys.contains { $0.queue != waiter.queue } }
            .reduce(into: Set<ProcessIdentity>()) { $0.formUnion(Self.lineage($1.entry)) }
        if !asked.isEmpty { open = await holding(asked, unnamed.values.reduce(into: []) { $0.formUnion($1) }) }

        let waiters = waiting.map { queue, entry -> QueueCircle.Waiter in
            let above = Self.lineage(entry)
            var inside = Set(owners.filter { entry.ask.within.contains($0.value.token) && above.contains($0.value.process) }.keys)
            for (holder, files) in unnamed where above.contains(where: { open[$0]?.isDisjoint(with: files) == false }) {
                inside.insert(holder)
            }
            return QueueCircle.Waiter(
                token: entry.token, queue: queue, since: entry.since, inside: inside,
                yields: !entry.stands && entry.stops == 0)
        }
        guard waiters.contains(where: { !$0.inside.isEmpty }) else { return nil }
        return QueueCircle(lines: lines, waiters: waiters)
    }

    /// What the files of a queue's places say of who has them.
    private func placesTaken(_ key: QueueKey) -> [Int: QueuePlaceRecord] {
        guard case let .project(root, name) = key else { return [:] }
        let files = files(project: root, name: name)
        return Dictionary(uniqueKeysWithValues: (1...QueueDescription.maximumPlaces).compactMap { place in
            files.record(place).map { (place, $0) }
        })
    }

    // MARK: - Parts

    /// The desk of `queue`. `settled` is of a queue made or changed just now:
    /// nobody held a place of it before, and nobody is waited for.
    private static func makeDesk(
        _ queue: QueueDescription, store: QueueStore, placesRoot: String, settled: Bool, terms: LoadTerms,
        clock: @escaping @Sendable () -> Date
    ) -> LoadDesk {
        LoadDesk(
            files: QueuePlaceFiles(project: queue.project, name: queue.name, root: placesRoot),
            stateDirectory: store.folder(project: queue.project, name: queue.name),
            places: queue.places, terms: terms, clock: clock, settled: settled)
    }
}
