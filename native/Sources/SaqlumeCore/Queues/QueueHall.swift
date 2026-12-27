import Foundation

/// The desks of the projects' queues, one to a queue (task 543): the same desk
/// the machine's heavy runs have (`LoadDesk`), over the places of the queue.
///
/// The hall knows which queues there are and hands a request to its desk; the
/// order, the grants and what a waiter is told are the desk's. A queue is
/// changed and taken away here too, and only empty: while it is being changed
/// nobody is let to its desk.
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

    let store: QueueStore
    private let placesRoot: String
    private let clock: @Sendable () -> Date
    private var terms: LoadTerms
    /// The desk of the machine's heavy runs, which is not the hall's.
    private let runs: LoadDesk?
    private let holding: HoldersReading
    private var desks: [QueueKey: LoadDesk] = [:]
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
    private var tellShown: @Sendable ([ProjectQueueState]) async -> Void = { _ in }
    /// The queues as they were last shown; nil before the first time.
    private var shown: [ProjectQueueState]?
    private var showing = false
    private var showAgain = false
    private var unwinding = false
    private var unwindAgain = false

    init(
        store: QueueStore, placesRoot: String, runs: LoadDesk?, terms: LoadTerms = LoadTerms(),
        clock: @escaping @Sendable () -> Date,
        holding: @escaping HoldersReading = { _, _ in [:] }
    ) {
        self.store = store
        self.placesRoot = placesRoot
        self.runs = runs
        self.clock = clock
        self.terms = terms
        self.holding = holding
        for queue in store.all() where desks[queue.key] == nil {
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
    /// runs, and `show` of every change of what the window shows of the
    /// queues, and how they are now: a queue nobody stands in changes nothing
    /// by itself.
    func watch(
        _ tell: @escaping @Sendable (Set<ProcessIdentity>) async -> Void,
        show: @escaping @Sendable ([ProjectQueueState]) async -> Void
    ) async {
        tellBusy = tell
        tellShown = show
        for (key, desk) in desks { await watch(key, desk) }
        await self.show()
    }

    private func watch(_ key: QueueKey, _ desk: LoadDesk) async {
        let changes = await desk.changes()
        watches[key]?.cancel()
        watches[key] = Task { [weak self] in
            // A desk has one stream of its changes: both hang on it.
            for await _ in changes {
                await self?.pin()
                await self?.show()
            }
        }
    }

    /// What the owner set of the rules every queue goes by (task 562).
    func setTerms(_ new: LoadTerms) async {
        terms = new
        for desk in desks.values { await desk.setTerms(new) }
    }

    /// Every queue there is, by its key.
    var all: [QueueKey: LoadDesk] { desks }

    func desk(_ key: QueueKey) -> LoadDesk? { desks[key] }

    enum Opened {
        case desk(LoadDesk)
        /// The project's landings are being changed: the wrapper asks again.
        case changing
        case none
    }

    /// The desk of a queue. A branch's is made by the first to stand there
    /// (task 545), and `tidy` takes it away.
    func open(project: String, name: String) async -> Opened {
        let key = QueueKey.project(root: project, name: name)
        if let desk = desks[key] { return .desk(desk) }
        guard let branch = LandingBranch.branch(of: name), case let .queue(queue) = store.read(project: project, name: name)
        else { return .none }
        guard !changing.contains(key), !changingLandings.contains(project) else { return .changing }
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
        await pin()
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
    /// With `was`, only while the queue is still that.
    func change(
        project: String, name: String, to queue: QueueDescription?, was: QueueProposal.Shape?? = nil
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
        do {
            if let queue {
                try store.write(queue)
            } else {
                try store.remove(project: project, name: name)
            }
        } catch {
            return .failed(error.localizedDescription)
        }
        watches.removeValue(forKey: key)?.cancel()
        desks[key] = queue.map {
            Self.makeDesk($0, store: store, placesRoot: placesRoot, settled: true, terms: terms, clock: clock)
        }
        if let desk = desks[key] { await watch(key, desk) }
        await show()
        return .done
    }

    // MARK: - Landings

    /// Makes the landings of `project` go by `rule`, or no more. Those who
    /// stand go where they stood for, so a rule is changed whoever does; it is
    /// taken away with every branch's queue empty, and they go with it.
    func changeLanding(project: String, to rule: LandingRule?, was: QueueProposal.Shape?? = nil) async -> Changed {
        guard changingLandings.insert(project).inserted else { return .busy }
        defer { changingLandings.remove(project) }
        func isMoved() -> Bool {
            guard let was else { return false }
            return store.shape(project: project, name: LandingRule.askName) != was
        }
        if let rule {
            guard !isMoved() else { return .moved }
            do { try store.write(rule) } catch { return .failed(error.localizedDescription) }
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
        do { try store.removeLanding(of: project) } catch { return .failed(error.localizedDescription) }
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
            // What it says may be back.
            case .unreadable: continue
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
                  let branch = key.branch(in: root), case let .rule(rule) = store.landing(of: root)
            else { continue }
            let state = await desk.state()
            let standings = await desk.standings()
            let entries = standings.holders + standings.waiting
            let isDefault = rule.into == branch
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

    // MARK: - The window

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
            for queue in store.all() {
                guard let desk = desks[queue.key] else { continue }
                now.append(ProjectQueueState(queue, desk: await desk.state()))
            }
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

    /// Says who is busy in the queues now. A paused run keeps its whole tree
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
            for desk in desks.values {
                let standings = await desk.standings()
                for entry in standings.holders + standings.waiting { now.formUnion(Self.lineage(entry)) }
            }
            guard now != busy else { continue }
            busy = now
            await runs?.setBusy(now)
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
                let desk = victim.queue == .runs ? runs : desks[victim.queue]
                guard await desk?.turnAway(victim.token, reason: victim.queue == .runs ? nil : victim.reason) == true
                else { break }
            }
        } while unwindAgain
    }

    /// All the queues as they are now; nil when nobody waits inside a place.
    private func circle() async -> QueueCircle? {
        var lines: [QueueKey: QueueCircle.Line] = [:]
        var waiting: [(queue: QueueKey, entry: LoadEntry)] = []
        /// Whose place each is: the token it is shown by and the process its
        /// waiters are under.
        var owners: [QueueCircle.Holder: (token: String, process: ProcessIdentity)] = [:]

        var standings: [QueueKey: LoadStandings] = [:]
        for (key, desk) in desks { standings[key] = await desk.standings() }
        // A circle takes two queues, one of them a project's.
        guard standings.values.contains(where: { !$0.waiting.isEmpty }) else { return nil }
        for (key, now) in standings {
            waiting += now.waiting.map { (key, $0) }
            var held = Dictionary(uniqueKeysWithValues: now.holders.map { ($0.place ?? 0, $0.ask.label) })
            for place in now.outside { held[place.place] = place.label ?? "a command" }
            lines[key] = QueueCircle.Line(held: held, free: now.free)
            for (place, record) in placesTaken(key) where held[place] != nil {
                if let command = record.command {
                    owners[QueueCircle.Holder(queue: key, place: place)] = (record.token, command)
                }
            }
        }
        var unnamed: [Int: Set<LoadFileID>] = [:]
        if let runs {
            let now = await runs.standings()
            // One the owner keeps from going waits for the owner.
            waiting += now.waiting.filter { $0.reasons.isEmpty && $0.keptAt == nil }.map { (.runs, $0) }
            var held = Dictionary(uniqueKeysWithValues: now.holders.map { ($0.place ?? 0, $0.ask.label) })
            for place in now.outside { held[place.place] = place.label ?? "a run" }
            lines[.runs] = QueueCircle.Line(held: held, free: now.free)
            for entry in now.holders {
                guard let place = entry.place, let root = entry.ask.root else { continue }
                owners[QueueCircle.Holder(queue: .runs, place: place)] = (entry.token, root)
            }
            if !now.outside.isEmpty, !waiting.isEmpty { unnamed = await runs.fileIDs(ofPlaces: now.outside.map(\.place)) }
        }

        var open: [ProcessIdentity: Set<LoadFileID>] = [:]
        if !unnamed.isEmpty {
            let asked = waiting.filter { $0.queue != .runs }.reduce(into: Set<ProcessIdentity>()) {
                $0.formUnion(Self.lineage($1.entry))
            }
            if !asked.isEmpty { open = await holding(asked, unnamed.values.reduce(into: []) { $0.formUnion($1) }) }
        }

        let waiters = waiting.map { queue, entry -> QueueCircle.Waiter in
            let above = Self.lineage(entry)
            var inside = Set(owners.filter { entry.ask.within.contains($0.value.token) && above.contains($0.value.process) }.keys)
            for (place, files) in unnamed where above.contains(where: { open[$0]?.isDisjoint(with: files) == false }) {
                inside.insert(QueueCircle.Holder(queue: .runs, place: place))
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
