import Foundation

/// A run that holds a place, or a run outside the desk holding a file, as a
/// waiter is told of it: who is ahead and who has the places.
struct LoadParty: Equatable, Sendable {
    /// The place it holds; nil for a waiter.
    let place: Int?
    let session: String?
    /// Nil for a file whose holder wrote no label.
    let label: String?
    let command: [String]
    /// The session's name as the window shows it.
    var sessionName: String? = nil
}

/// Where a waiter stands: the first answer to a request that waits, and an
/// event every time any of it changes.
struct LoadQueued: Equatable, Sendable {
    let token: String
    /// From 1.
    let position: Int
    let ahead: [LoadParty]
    let holders: [LoadParty]
    /// Whether the owner holds the queue, so the wrapper can say why it waits.
    let held: Bool
    /// A place is free, and others keep the machine too busy to give it (task
    /// 570). The cores are of when that began: a line for every core more or
    /// less would fill the run's log.
    var busy: LoadBusy? = nil
}

/// A place given: lock file `place` (one of `places`) and run in `share`.
struct LoadGranted: Equatable, Sendable {
    let token: String
    let place: Int
    let places: Int
    let share: LoadShare
}

/// The first answer to `take`.
enum LoadAnswer: Equatable, Sendable {
    case queued(LoadQueued)
    /// Lock the file and say so (`locked`) before the command starts.
    case granted(LoadGranted)
    /// A run that holds its file came back (`LoadTake.holding`): it goes on,
    /// under the token given here.
    case holding(LoadGranted)
    /// A run inside a run that holds a place: it goes at once in its share.
    case nested(LoadShare)
    /// A run that stands came back (`LoadTake.parked`): it stands on, under
    /// the token given here, till it is granted a place.
    case paused(token: String, by: LoadPauseBy, silent: Bool)
}

/// What the desk tells a connection after the first answer.
enum LoadEvent: Equatable, Sendable {
    case queued(LoadQueued)
    case granted(LoadGranted)
    /// The run is stopped: TERM comes next, or KILL when `kill`; [by] says
    /// who and why (task 152).
    case stop(kill: Bool, by: LoadStopBy = .owner)
    /// The run stands, its tree stopped already (task 152): let the lock go
    /// and say so (`parked`), then wait for `granted`. Said again when the
    /// reason changes. `silent` — its log is written by the desk of
    /// periodic tasks.
    case pause(by: LoadPauseBy, silent: Bool)
    /// The waiting would never end (task 543): no place is given.
    case refused(String)
    /// The same of a heavy run, which goes at once beside the queue: a run
    /// is never put off for the queue's sake.
    case beside(token: String, LoadShare)
}

/// Who has the places and who waits, for the look over all the queues at once
/// (`QueueHall`).
struct LoadStandings: Equatable, Sendable {
    /// Granted or held.
    let holders: [LoadEntry]
    let waiting: [LoadEntry]
    /// Taken past the desk.
    let outside: [LoadTakenPlace]
    let free: Bool
    /// Whose the places taken are, by number, when it was asked: one whose
    /// file is written before its command goes is nobody's yet.
    var owners: [Int: LoadPlaceOwner] = [:]
    /// The places taken past the desk whose files name nobody.
    var unnamed: [Int] = []
}

/// Whose a place is: the token whoever stands inside it shows, and the process
/// they are under.
struct LoadPlaceOwner: Equatable, Sendable {
    let token: String
    let process: ProcessIdentity
}

/// A stop as the desk took it: TERM or KILL, the connection it told, and the
/// root of the run's process tree (`LoadAsk.root`); for a run giving its
/// place up, why and whose periodic run it is.
struct LoadStopping: Equatable, Sendable {
    let stop: LoadStop
    let connection: LoadConnection
    let root: ProcessIdentity?
    var by: LoadStopBy = .owner
    var routine: LoadRoutine? = nil
    /// It stood: its tree is to go on to hear the signal, and KILL is owed
    /// to it whatever becomes of its request.
    var stood = false
}

/// A request for a place as the route hands it over.
struct LoadTake: Equatable, Sendable {
    /// A wrapper's claim that it holds the lock of file `place` and its
    /// command runs: it reconnected, to this helper or a new one.
    struct Holding: Equatable, Sendable {
        let place: Int
        let token: String
        /// When it took the lock; nil from a wrapper that does not say.
        var heldSince: Date?
        /// The share its command was started with; nil the same.
        var share: LoadShare? = nil
    }

    /// A wrapper's claim that its run stands without a place (task 152): the
    /// last reason it heard, and since when.
    struct Parked: Equatable, Sendable {
        let token: String
        let by: LoadPauseBy
        let since: Date
        var share: LoadShare? = nil
    }

    var ask: LoadAsk
    /// When the request first stood in a queue, kept across reconnections.
    var since: Date?
    var holding: Holding?
    var parked: Parked?
    /// What the desk of periodic tasks says of the run the request is of.
    var word: LoadRunWord?
    /// The token of the place the caller runs inside, if it says so.
    var inside: String?
    /// The caller's ancestors, nearest first, from the process table: a run
    /// is nested only if the root of the run of `inside` is among them.
    var ancestry: [ProcessIdentity]

    init(
        ask: LoadAsk, since: Date? = nil, holding: Holding? = nil, parked: Parked? = nil,
        word: LoadRunWord? = nil, inside: String? = nil, ancestry: [ProcessIdentity] = []
    ) {
        self.ask = ask
        self.since = since
        self.holding = holding
        self.parked = parked
        self.word = word
        self.inside = inside
        self.ancestry = ancestry
    }
}

/// What a sampling cycle measures of the runs with a place (task 570).
struct LoadMeasured: Equatable, Sendable {
    /// Which runs had a place as this was read (`LoadDesk.lineup`).
    let lineup: Int
    /// The runs of the desk, by token, with the root of each one's tree.
    let holders: [String: ProcessIdentity]
    /// Those that name no root: what they take cannot be told from others.
    let rootless: Bool
    /// The places held past the desk, each with its file by vnode.
    let outside: [Int: Set<LoadFileID>]
}

/// Which of the runs with a place do no work.
struct LoadQuiet: Equatable, Sendable {
    var tokens: Set<String> = []
    var places: Set<Int> = []
}

/// What became of the owner's press on «pause» or «go on».
enum LoadPausing: Equatable, Sendable {
    case done
    case unknown
    /// A run that cannot stand: its wrapper is older, or it is a usual run
    /// of tests.
    case cannot
    /// A periodic task's run: its desk stands the whole command.
    case routine(LoadRoutine)
}

/// The one place where heavy runs of this Mac are given places, in order.
///
/// The rules live in `LoadBook`; the desk owns a book beside the place files,
/// a stream of events for every connection and the owner's hold flag and
/// order on disk. Every call changes the book synchronously and settles it at
/// once, so two requests at once meet one after the other. The places are the file
/// queue's files, locked by the runs themselves: before every settle the
/// desk looks at the files it does not count (`LoadPlaceFiles.probe`), and
/// while anyone waits it looks again once a second, since a run outside the
/// desk lets go of its file without telling anybody.
///
/// A request and its stream are made in one call and returned together: an
/// event born before the route has written the first answer waits in the
/// stream's buffer and goes after it.
actor LoadDesk {
    /// How often the files are looked at while anyone waits, as often as a
    /// perl holder of the file queue tries them.
    static let pollInterval: Duration = .seconds(1)
    /// The flag file's name in the folder the desk is given.
    static let stateFileName = "load-desk.json"

    private let files: any LoadPlaceFiles
    private let stateFile: URL
    private let clock: @Sendable () -> Date
    private let sleeper: @Sendable (Duration) async throws -> Void
    private let makeToken: @Sendable () -> String
    private let machine: (ncpu: Int, memsize: UInt64)
    /// What a run given a place now is told to use.
    private(set) var share: LoadShare
    private var terms: LoadTerms

    /// Read by tests that walk the desk step by step.
    private(set) var book: LoadBook
    private var streams: [LoadConnection: AsyncStream<LoadEvent>.Continuation] = [:]
    /// What each request was last told, its first answer included: a waiter
    /// is told again only when its line changes.
    private var told: [String: LoadEvent] = [:]
    private var lastProbe = LoadPlaceProbe(available: true, free: [], taken: [])
    /// How busy the machine has been (task 570). The desk of a project's queue
    /// is given no look at it and goes by the places alone.
    private(set) var room: MachineRoom
    /// The number of the set of runs with a place: another as soon as one
    /// takes a place or lets it go, in the desk or past it.
    private(set) var lineup = 0
    private var occupants: Set<Occupant> = []
    /// The lineup the last look was of.
    private var lookedAt: Int?
    /// Why a free place is kept back, as the waiters were told.
    private var toldBusy: MachineRoom.Busy?
    private var pollTask: Task<Void, Never>?
    /// How many times the poll woke and settled: a test that lets the poll's
    /// sleep end waits for this to move.
    private(set) var pollTurns = 0
    private var changeContinuation: AsyncStream<Void>.Continuation?
    private var yieldContinuation: AsyncStream<LoadStopping>.Continuation?
    private var freezeContinuation: AsyncStream<Void>.Continuation?
    /// What was last asked to stand (`freezings`).
    private var toldWorld = FreezeWorld()
    /// The runs whose connection ended and whose wrapper may live on.
    private var parted: [PartedRun] = []
    /// The runs that ended light, for the next cycle to take (`endedLight`).
    private var endings: [LightRunEnding] = []
    /// The processes of commands stopped that no run here is of
    /// (`treesStopped`): a wrapper among them may come back later.
    private var stopped: Set<ProcessIdentity> = []

    /// `stateDirectory` holds `load-desk.json`, the owner's hold flag and the
    /// order given to the waiting, read here and written at every change of
    /// them. The machine (`ncpu`, `memsize`) is read from the system by
    /// default: the share is this Mac's, not a constant. `settled` is for a
    /// queue that nobody can be back to: it has no grace.
    init(
        files: any LoadPlaceFiles = DirectoryLoadPlaceFiles(),
        stateDirectory: URL,
        places: Int = LoadBook.defaultPlaces,
        ncpu: Int = ProcessInfo.processInfo.processorCount,
        memsize: UInt64 = ProcessInfo.processInfo.physicalMemory,
        terms: LoadTerms = LoadTerms(),
        clock: @escaping @Sendable () -> Date = { Date() },
        sleeper: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        makeToken: @escaping @Sendable () -> String = { LoadToken.random() },
        settled: Bool = false
    ) {
        self.files = files
        self.stateFile = stateDirectory.appendingPathComponent(Self.stateFileName)
        self.clock = clock
        self.sleeper = sleeper
        self.makeToken = makeToken
        self.machine = (ncpu, memsize)
        self.room = MachineRoom(ncpu: ncpu, limits: terms.room)
        self.terms = terms
        self.share = LoadShare.of(ncpu: ncpu, memsize: memsize, places: places, memoryPercent: terms.memoryPercent)
        let stored = Self.readState(from: stateFile)
        self.book = LoadBook(
            places: places, held: stored?.held ?? false,
            turns: Dictionary(
                (stored?.turns ?? []).map { ($0.keeper, LoadTurn(at: $0.at, seq: $0.seq)) },
                uniquingKeysWith: { first, _ in first }),
            grace: terms.grace, yieldPatience: terms.yieldPatience)
        if settled { book.cycled(now: .distantPast) }
    }

    deinit {
        pollTask?.cancel()
        changeContinuation?.finish()
        for stream in streams.values { stream.finish() }
        yieldContinuation?.finish()
        freezeContinuation?.finish()
    }

    // MARK: - Calls

    /// Whether `take` should be asked again later instead of taken now: it
    /// names a run it is inside (`inside`) that may not have come back yet
    /// (`LoadBook.insideNotBackYet`). The route answers it with the error the
    /// wrapper asks again on, so the caller does not queue for its own outer
    /// run's place.
    func asksTooEarly(_ take: LoadTake) -> Bool {
        guard let inside = take.inside, take.holding == nil, take.parked == nil else { return false }
        return book.insideNotBackYet(inside, now: clock())
    }

    /// Takes a request on `connection` and returns its first answer with the
    /// connection's stream of events. A connection asks once; asking again
    /// ends the stream it was given and every request of the connection is
    /// told on the new one.
    ///
    /// A caller inside a run holding a place goes at once (`nested`); a run
    /// holding its file comes back under its token or a new one
    /// (`LoadBook.reclaim`); anyone else stands in the queue, and is granted
    /// a place at once if one is free.
    func take(
        _ take: LoadTake, connection: LoadConnection
    ) -> (answer: LoadAnswer, events: AsyncStream<LoadEvent>) {
        let before = state()
        streams[connection]?.finish()
        let (events, continuation) = AsyncStream<LoadEvent>.makeStream(bufferingPolicy: .unbounded)
        streams[connection] = continuation
        let now = clock()
        if let keeper = take.ask.keeper {
            parted.removeAll { $0.keeper == keeper }
            endings.removeAll { $0.keeper == keeper }
        }
        if let run = take.ask.routine, let word = take.word {
            book.meet(RunKey(project: run.project, run: run.run), word)
        }

        let answer: LoadAnswer
        if let inside = take.inside, book.nests(inside: inside, ancestry: take.ancestry) {
            book.nested(inside: inside)
            answer = .nested(share)
        } else if let holding = take.holding {
            let token = book.reclaim(
                place: holding.place, token: holding.token, ask: take.ask, connection: connection,
                since: take.since, heldSince: holding.heldSince, share: holding.share, now: now, token: makeToken)
            refresh(now: now)
            answer = .holding(granted(token, place: holding.place))
        } else if let parked = take.parked {
            let token = book.park(
                token: parked.token, ask: take.ask, connection: connection, by: parked.by, since: take.since,
                stoodAt: parked.since, share: parked.share, now: now, token: makeToken)
            book.stopStanding(isStopped)
            let said = book.entries[token].map(pauseEvent) ?? .pause(by: parked.by, silent: false)
            told[token] = said
            refresh(now: now)
            guard case let .pause(by, silent) = said else { preconditionFailure("a pause is said") }
            answer = .paused(token: token, by: by, silent: silent)
        } else {
            let token = book.arrive(
                take.ask, connection: connection, since: take.since, now: now, token: makeToken)
            refresh(now: now, answering: token)
            switch told[token] {
            case .granted(let given): answer = .granted(given)
            case .queued(let line): answer = .queued(line)
            default: answer = .queued(queued(token))
            }
        }
        published(from: before)
        return (answer, events)
    }

    /// The request of `token` locked its file. False for anything that was
    /// not a grant of that connection.
    @discardableResult
    func locked(_ token: String, connection: LoadConnection) -> Bool {
        let before = state()
        let done = book.locked(token, by: connection, now: clock())
        if done { refresh(now: clock()) }
        published(from: before)
        return done
    }

    /// The request of `token` could not lock its file: it waits again first
    /// and is told what it gets next, a place or its line, even if that is
    /// the same file again.
    @discardableResult
    func missed(_ token: String, connection: LoadConnection) -> Bool {
        let before = state()
        let done = book.missed(token, by: connection)
        if done {
            told[token] = nil
            refresh(now: clock())
        }
        published(from: before)
        return done
    }

    /// The connection closed: its requests go, its stream ends, and the
    /// places it held go to the next in line.
    func leave(_ connection: LoadConnection) {
        let before = state()
        let now = clock()
        for entry in book.leave(connection) {
            told[entry.token] = nil
            if let ending = entry.light(at: now, under: terms.lightLimit) { endings.append(ending) }
            // One told to stop is not to be left as it stands.
            if entry.stops == 0, entry.stands || entry.ask.routine != nil, let root = entry.ask.root, let keeper = entry.ask.keeper {
                parted.append(PartedRun(root: root, keeper: keeper))
            }
        }
        streams.removeValue(forKey: connection)?.finish()
        refresh(now: clock())
        published(from: before)
    }

    /// The runs that ended light since the last cycle, by the processes
    /// [running] in this one's table. A wrapper still there may only be on
    /// its way out: it is waited for one cycle, and one alive after that
    /// lost its connection, not its run.
    func endedLight(running: Set<ProcessIdentity>) -> [HeavyRunFingerprint] {
        let ended = endings.filter { !running.contains($0.keeper) }.map(\.run)
        endings = endings.filter { running.contains($0.keeper) && !$0.seenAlive }.map {
            var ending = $0
            ending.seenAlive = true
            return ending
        }
        return ended
    }

    /// The owner holds the queue or lets it go. Returns whether the flag
    /// changed. The book changes whatever happens to the file; a write that
    /// failed is thrown after, and the flag lasts until the helper restarts.
    @discardableResult
    func setHeld(_ held: Bool) throws -> Bool {
        let before = state()
        let changed = held ? book.hold() : book.release()
        refresh(now: clock())
        published(from: before)
        if changed { try writeState() }
        return changed
    }

    /// Another number of places (`runs.at_once`, task 558): with more of them
    /// the next in line go within this call; with fewer nobody who runs
    /// notices, and the next waits till enough of them end.
    func setPlaces(_ number: Int) {
        let before = state()
        guard book.setPlaces(number) else { return }
        divide()
        refresh(now: clock())
        published(from: before)
    }

    /// What the owner set of the rules (task 562). The grace is the start's.
    func setTerms(_ new: LoadTerms) {
        let before = state()
        terms = new
        book.yieldPatience = new.yieldPatience
        room.limits = new.room
        divide()
        refresh(now: clock())
        published(from: before)
    }

    private func divide() {
        share = LoadShare.of(
            ncpu: machine.ncpu, memsize: machine.memsize, places: book.places, memoryPercent: terms.memoryPercent)
    }

    /// How many orders changed the queue since the desk was made.
    private(set) var orders = 0

    /// The owner puts the waiting in the order of [tokens] (`LoadBook.order`,
    /// task 526). Whether anything moved; every waiter whose line reads
    /// otherwise is told, and a write that failed is thrown after, the order
    /// lasting until the helper restarts.
    @discardableResult
    func order(_ tokens: [String]) throws -> Bool {
        let before = state()
        guard book.order(tokens) else { return false }
        orders += 1
        refresh(now: clock())
        published(from: before)
        try writeState()
        return true
    }

    /// A sampling cycle read the processes: the turns of those that ended are
    /// kept no more. A file not written now is written with the next change.
    func forgetTurns(butOf running: Set<ProcessIdentity>) {
        if book.forgetTurns(butOf: running) { try? writeState() }
    }

    /// The owner stops the run of `token`: its connection is told first
    /// (`stop`), so the wrapper knows why its command ends; the signals are
    /// the caller's to send. Nil for a waiter or an unknown token.
    func stop(_ token: String) -> LoadStop? {
        stopping(token)?.stop
    }

    /// `stop`, with what the signals need: the connection told, whose peer
    /// is spared, and the root of the run's tree.
    func stopping(_ token: String) -> LoadStopping? {
        let before = state()
        // A periodic run kept on pause stands whole, its own tree too.
        let stood = book.entries[token].map { $0.stands || $0.keptAt != nil && $0.run != nil } == true
        guard let stop = book.stop(token), let entry = book.entries[token] else { return nil }
        streams[entry.connection]?.yield(.stop(kill: stop == .kill))
        published(from: before)
        return LoadStopping(
            stop: stop, connection: entry.connection, root: entry.ask.root, routine: entry.ask.routine, stood: stood)
    }

    // MARK: - Standing (task 152)

    /// The owner pauses the run of [token] or lets it go on.
    func pause(_ token: String, _ paused: Bool) -> LoadPausing {
        guard let entry = book.entries[token] else { return .unknown }
        guard entry.canPause else { return .cannot }
        if let routine = entry.ask.routine { return .routine(routine) }
        let before = state()
        guard book.pause(token, paused) else { return .cannot }
        refresh(now: clock())
        published(from: before)
        return .done
    }

    /// Whether the run of [token] can be paused still; nil once it ended.
    /// After a settling, false says its tree could not be stopped.
    func canPause(_ token: String) -> Bool? { book.entries[token]?.canPause }

    /// What the desk of periodic tasks says of its run; nil once it ended
    /// or is being stopped.
    func setRun(_ run: RunKey, _ word: LoadRunWord?) {
        let before = state()
        if let word {
            guard book.setRun(run, word) else { return }
        } else {
            book.forgetRun(run)
        }
        refresh(now: clock())
        published(from: before)
    }

    /// `setRun` of every run going at once.
    func setRuns(_ words: [RunKey: LoadRunWord]) {
        let before = state()
        book.setRuns(words)
        refresh(now: clock())
        published(from: before)
    }

    /// The trees of [processes] are being stopped, a command of the helper
    /// before this one: its requests are of no run here, and those that
    /// stand, or come back standing, go on to hear it.
    func treesStopped(_ processes: Set<ProcessIdentity>) {
        let before = state()
        stopped.formUnion(processes)
        book.stopStanding(isStopped)
        refresh(now: clock())
        published(from: before)
    }

    private func isStopped(_ entry: LoadEntry) -> Bool {
        entry.ask.keeper.map(stopped.contains) == true
    }

    /// The wrapper of [token] let its lock go. A settling follows though
    /// nothing else changed: alive past the first pass, the wrapper may have
    /// started its command.
    @discardableResult
    func parked(_ token: String, connection: LoadConnection) -> Bool {
        let before = state()
        let done = book.parked(token, by: connection)
        if done {
            refresh(now: clock())
            freezeContinuation?.yield()
        }
        published(from: before)
        return done
    }

    /// What is to stand by the desk's word, for `RunFreezer`.
    func freezeWorld() -> FreezeWorld {
        var world = FreezeWorld(parted: parted)
        for entry in book.entries.values.sorted(by: { $0.seq < $1.seq }) {
            if let keeper = entry.ask.keeper { world.keepers.insert(keeper) }
            guard let root = entry.ask.root else { continue }
            // One that stood as a request of its own tree came to a project's
            // queue goes on, its place given back or not.
            if entry.stands, !book.isBusy(entry) { world.standing.append(.init(want: .entry(entry.token), root: root)) }
            if entry.cameBack, !entry.isWaiting { world.back[entry.token] = root }
        }
        return world
    }

    /// What a settling found: the wrappers of what stands are told to let
    /// their locks go, what could not be stopped goes on, and parted runs
    /// whose wrapper is dead are forgotten.
    func settled(_ outcome: FreezeOutcome) {
        let before = state()
        for case let (.entry(token), bytes) in outcome.memory {
            book.froze(token, memoryMB: Int(clamping: bytes >> 20))
        }
        for case let .entry(token) in outcome.refused { book.refused(token) }
        parted.removeAll { outcome.gone.contains($0) }
        refresh(now: clock())
        published(from: before)
    }

    /// A stream that yields when `freezeWorld` changes. One subscriber, as
    /// `changes()`.
    func freezings() -> AsyncStream<Void> {
        freezeContinuation?.finish()
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        freezeContinuation = continuation
        return stream
    }

    private func pauseEvent(_ entry: LoadEntry) -> LoadEvent {
        .pause(by: LoadPauseBy.told(book.reasons(entry)), silent: entry.ask.routine != nil)
    }

    /// Tells every request of periodic run [run] of [project] that it is
    /// stopped and why (task 152): the helper stops the run's command tree
    /// itself, and the wrapper writes in its log why its command ended.
    ///
    /// A request already told to stop is not told again: its next stop
    /// would be a KILL, and the helper's own stop of the tree sends that.
    /// The stops told, for the socket's count of them.
    @discardableResult
    func stop(project: String, run: String, by: LoadStopBy) -> [LoadStopping] {
        let before = state()
        var told: [LoadStopping] = []
        for entry in book.entries.values.sorted(by: { $0.seq < $1.seq })
        where entry.ask.routine?.project == project && entry.ask.routine?.run == run && entry.stops == 0
        {
            let stop: LoadStop
            if book.stopWaiting(entry.token, by: by) {
                stop = .term
            } else if let given = book.stop(entry.token, by: by) {
                stop = given
            } else {
                continue
            }
            streams[entry.connection]?.yield(.stop(kill: stop == .kill, by: by))
            told.append(LoadStopping(
                stop: stop, connection: entry.connection, root: entry.ask.root, by: by,
                routine: entry.ask.routine))
        }
        published(from: before)
        return told
    }

    /// The periodic runs one of whose requests waits for a place: their
    /// commands' limits do not count the wait (task 152).
    func hadPlace(_ runs: Set<RunKey>) -> Set<RunKey> { runs.filter(book.hadPlace) }

    /// Whether every run of the helper before has had time to come back.
    func isPastGrace() -> Bool { book.pastGrace(now: clock()) }

    func waitingRuns() -> Set<RunKey> {
        Set(book.queue.compactMap { entry in
            entry.ask.routine.map { RunKey(project: $0.project, run: $0.run) }
        })
    }

    /// The periodic runs one of whose requests stands, or waits with its
    /// tree standing: their logs say so (task 152).
    func standingRuns() -> Set<RunKey> {
        Set(book.entries.values.filter(\.stands).compactMap(\.run))
    }

    /// A stream of the runs of the idle class the book told to give their
    /// places up (task 152): the daemon sends their signals, or interrupts
    /// a periodic run. One subscriber, as `changes()`.
    func yieldings() -> AsyncStream<LoadStopping> {
        yieldContinuation?.finish()
        let (stream, continuation) = AsyncStream<LoadStopping>.makeStream(bufferingPolicy: .unbounded)
        yieldContinuation = continuation
        return stream
    }

    // MARK: - The machine (task 570)

    /// How many runs may go beyond the places on a free machine.
    func setExtra(_ number: Int) {
        let before = state()
        guard book.setExtra(number) else { return }
        refresh(now: clock())
        published(from: before)
    }

    /// The runs with a place, for a cycle to measure: read before their
    /// processes are.
    func toMeasure() -> LoadMeasured {
        let before = state()
        probe(now: clock())
        // Often the first to see a run of the file queue come or go.
        published(from: before)
        let counted = book.counted
        return LoadMeasured(
            lineup: lineup,
            holders: Dictionary(
                uniqueKeysWithValues: book.holders.compactMap { entry in entry.ask.root.map { (entry.token, $0) } }),
            rootless: book.holders.contains { $0.ask.root == nil },
            outside: Dictionary(uniqueKeysWithValues: lastProbe.taken.filter { !counted.contains($0.place) }.map {
                ($0.place, files.fileIDs([$0.place]))
            }))
    }

    /// A sampling cycle measured the machine. The runs are counted only when
    /// the same ones had a place at the cycle before, at `measured` and now:
    /// the time of one that came or went meanwhile is somebody else's. With
    /// no `quiet` the runs were not looked at.
    func look(_ look: MachineLook, of measured: Int? = nil, quiet: LoadQuiet? = nil) {
        let before = state()
        probe(now: clock())
        let isSame = measured == lineup && lookedAt == measured
        lookedAt = measured
        room.look(MachineLook(
            at: look.at, cores: look.cores, runs: isSame ? look.runs : nil, pressure: look.pressure,
            availableMemory: look.availableMemory))
        if let quiet {
            book.quiet = quiet.tokens
            // Of a place somebody else has now, it says nothing.
            if measured == lineup { book.quietPlaces = quiet.places }
        }
        refresh(now: clock())
        published(from: before)
    }

    // MARK: - Beside other queues (task 543)

    /// The processes above everyone in the projects' queues (`LoadBook.busy`).
    func setBusy(_ processes: Set<ProcessIdentity>) {
        let before = state()
        guard book.setBusy(processes) else { return }
        refresh(now: clock())
        published(from: before)
    }

    /// With `owners`, whose the places taken are too, which reads their files:
    /// what a file says goes before what the desk knows, for the wrapper may be
    /// gone and its command not.
    func standings(owners: Bool = false) -> LoadStandings {
        let counted = book.counted
        var now = LoadStandings(
            holders: book.holders, waiting: book.queue,
            outside: lastProbe.taken.filter { !counted.contains($0.place) },
            free: !lastProbe.available || book.room(freePlaces: lastProbe.free, beyond: beyond) > 0)
        guard owners else { return now }
        let holders = now.holders.compactMap { entry in entry.place.map { (place: $0, entry: Optional(entry)) } }
        for (place, entry) in holders + now.outside.map({ (place: $0.place, entry: nil) }) {
            if let record = files.record(place) {
                now.owners[place] = record.command.map { LoadPlaceOwner(token: record.token, process: $0) }
            } else if let entry {
                now.owners[place] = entry.ask.root.map { LoadPlaceOwner(token: entry.token, process: $0) }
            } else {
                now.unnamed.append(place)
            }
        }
        return now
    }

    /// Who holds and who waits, as the watch of idle places reads it (task
    /// 552).
    func watched() -> LoadWatched {
        let goes = book.mayGrant(now: clock()) && book.wouldServe(freePlaces: seenFree, beyond: beyond)
        return LoadWatched(holders: book.holders, waiting: book.queue, wouldGo: goes ? book.admitted.count : 0)
    }

    /// The files of `places`, each by vnode.
    func fileIDs(ofPlaces places: [Int]) -> [Int: Set<LoadFileID>] {
        Dictionary(uniqueKeysWithValues: places.map { ($0, files.fileIDs([$0])) })
    }

    /// The waiter of `token` is given no place, for `reason`; with none it is
    /// a heavy run, and goes beside the queue. False when it waits no more.
    @discardableResult
    func turnAway(_ token: String, reason: String?) -> Bool {
        let before = state()
        guard let entry = book.turnAway(token) else { return false }
        streams[entry.connection]?.yield(reason.map(LoadEvent.refused) ?? .beside(token: token, share))
        refresh(now: clock())
        published(from: before)
        return true
    }

    /// The runs whose session is to be looked for (`LoadBook.sought`).
    func sought() -> [LoadEntry] { book.sought }

    /// The sessions a sampling cycle found for them, by token.
    func name(_ found: [String: (session: String?, name: String?)]) {
        let before = state()
        for (token, whose) in found { book.name(token, session: whose.session, sessionName: whose.name) }
        published(from: before)
    }

    /// The sampling cycle ran: the first one starts the grace.
    func cycle() {
        let before = state()
        book.cycled(now: clock())
        refresh(now: clock())
        published(from: before)
    }

    /// Looks at the files and settles, as the poll does once a second while
    /// anyone waits.
    func poll() {
        let before = state()
        refresh(now: clock())
        published(from: before)
    }

    /// The desk as the snapshot shows it.
    func state() -> LoadDeskState {
        let holders = book.holders.map { entry -> LoadDeskHolder in
            var heldSince: Date?
            if case .holding(_, let since) = entry.state { heldSince = since }
            return LoadDeskHolder(
                token: entry.token, place: entry.place ?? 0, session: entry.ask.session,
                cwd: entry.ask.cwd, label: entry.ask.label, command: entry.ask.command,
                since: entry.since, heldSince: heldSince, stopping: entry.stops > 0,
                sessionName: entry.ask.sessionName,
                class: entry.ask.loadClass == .default ? nil : entry.ask.loadClass,
                routine: entry.ask.routine, stoppingBy: entry.stops > 0 ? entry.stopBy : nil,
                pausable: entry.canPause && entry.stops == 0 ? true : nil,
                pausing: entry.stands && heldSince != nil ? true : nil,
                share: entry.share, extra: entry.extraSince == nil ? nil : true)
        }
        let queue = book.queue.enumerated()
        let admitted = Set(book.admitted.map(\.token))
        let standing = queue.compactMap { index, entry -> LoadDeskStanding? in
            guard let stoodAt = entry.stoodAt ?? entry.keptAt else { return nil }
            return LoadDeskStanding(
                token: entry.token, session: entry.ask.session, cwd: entry.ask.cwd, label: entry.ask.label,
                command: entry.ask.command, since: entry.since, stoodAt: stoodAt,
                by: LoadPauseBy.allCases.filter(book.reasons(entry).contains),
                position: admitted.contains(entry.token) ? index + 1 : nil, stopping: entry.stops > 0,
                sessionName: entry.ask.sessionName,
                class: entry.ask.loadClass == .default ? nil : entry.ask.loadClass,
                routine: entry.ask.routine, memoryMB: entry.standingMemoryMB)
        }
        let waiting = queue.filter { $0.element.stoodAt == nil && $0.element.keptAt == nil }.map { index, entry in
            LoadDeskWaiter(
                token: entry.token, position: index + 1, session: entry.ask.session,
                cwd: entry.ask.cwd, label: entry.ask.label, command: entry.ask.command,
                since: entry.since, sessionName: entry.ask.sessionName,
                class: entry.ask.loadClass == .default ? nil : entry.ask.loadClass,
                routine: entry.ask.routine, passedBy: admitted.contains(entry.token) ? nil : true)
        }
        let counted = book.counted
        return LoadDeskState(
            held: book.held, places: book.places, share: share, files: lastProbe.available,
            holders: holders, waiting: waiting,
            outside: lastProbe.taken.filter { !counted.contains($0.place) },
            standing: standing.sorted { ($0.stoodAt, $0.token) < ($1.stoodAt, $1.token) },
            orders: orders, extra: book.extra == 0 ? nil : book.extra,
            busy: keptBack.map { LoadBusy($0, of: machine.ncpu) })
    }

    /// Why a free place is given to nobody who waits for it.
    private var keptBack: MachineRoom.Busy? {
        guard !book.admitted.isEmpty else { return nil }
        return book.keptBack(freePlaces: seenFree, beyond: beyond, now: clock())
    }

    /// The root of the process tree of every run the desk counts, holders
    /// and waiters, by token (task 150): what a session's run outside the
    /// queue is not, with everything under it. A run re-registered without
    /// its root names none.
    func roots() -> [String: ProcessIdentity] {
        book.entries.compactMapValues(\.ask.root)
    }

    /// The files of the places by vnode, looked at now; none when the desk
    /// sees no folder (task 150).
    func placeFileIDs() -> Set<LoadFileID> {
        guard lastProbe.available else { return [] }
        return files.fileIDs(Array(1...book.places) + files.beyond(book.places))
    }

    /// A stream that yields after every change of what `state()` shows, so
    /// the daemon can publish a new snapshot; a call that changed nothing
    /// wakes nobody. It serves one subscriber: asking again ends the earlier
    /// stream. Yields coalesce; a slow reader sees one wake for several
    /// changes and reads `state()`.
    func changes() -> AsyncStream<Void> {
        changeContinuation?.finish()
        let (stream, continuation) = AsyncStream<Void>.makeStream(
            bufferingPolicy: .bufferingNewest(1))
        changeContinuation = continuation
        return stream
    }

    // MARK: - Internals

    /// Looks at the files the book does not count, settles, and tells every
    /// request whose line or grant changed. `answering` is the request whose
    /// first answer is being made: what it would be told is kept as told and
    /// goes out as the answer instead.
    private func refresh(now: Date, answering: String? = nil) {
        probe(now: now)
        let free = seenFree
        book.machine = room.answer(at: now, usual: share)
        if !book.settle(now: now, freePlaces: free, beyond: beyond, share: share).isEmpty { noteLineup(now: now) }
        _ = book.stand(now: now)
        let stood = Set(book.entries.values.filter(\.stands).map(\.token))
        for given in book.yields(now: now, freePlaces: free, beyond: beyond) {
            guard let entry = book.entries[given.token] else { continue }
            streams[entry.connection]?.yield(.stop(kill: given.stop == .kill, by: given.by))
            yieldContinuation?.yield(LoadStopping(
                stop: given.stop, connection: entry.connection, root: entry.ask.root, by: given.by,
                routine: entry.ask.routine, stood: stood.contains(given.token)))
        }
        switch (toldBusy, keptBack) {
        case (.cores, .cores): break
        case (_, let why): toldBusy = why
        }
        for token in told.keys where book.entries[token] == nil { told[token] = nil }
        for entry in book.entries.values.sorted(by: { $0.seq < $1.seq }) {
            let event: LoadEvent
            switch entry.state {
            case .granted(let place, _): event = .granted(granted(entry.token, place: place))
            case _ where entry.stands:
                // Not before its tree is seen stopped: one that cannot be
                // stopped keeps its place and goes on.
                guard entry.frozen else { continue }
                event = pauseEvent(entry)
            case .waiting: event = .queued(queued(entry.token))
            case .holding:
                told[entry.token] = nil
                continue
            }
            guard told[entry.token] != event else { continue }
            told[entry.token] = event
            if entry.token != answering { streams[entry.connection]?.yield(event) }
        }
        armPoll()
    }

    /// Looks at the files the book does not count. A run that has begun since
    /// the last look has what the machine had free.
    private func probe(now: Date) {
        let counted = book.counted
        let uncounted = (1...book.places).filter { !counted.contains($0) }
        lastProbe = files.probe(uncounted + files.beyond(book.places).filter { !counted.contains($0) })
        noteLineup(now: now)
    }

    /// The places free by the last look, or all the book does not count when
    /// there are no files to look at.
    private var seenFree: [Int] {
        guard !lastProbe.available else { return lastProbe.free }
        let counted = book.counted
        return (1...book.places).filter { !counted.contains($0) }
    }

    /// Who has a place: a run of the desk by its token, another by the label
    /// of its file.
    private struct Occupant: Hashable {
        let place: Int
        let token: String?
        let label: String?
    }

    private func noteLineup(now: Date) {
        let counted = book.counted
        let current = Set(book.holders.map { Occupant(place: $0.place ?? 0, token: $0.token, label: nil) })
            .union(lastProbe.taken.filter { !counted.contains($0.place) }.map {
                Occupant(place: $0.place, token: nil, label: $0.label)
            })
        guard current != occupants else { return }
        if !current.isSubset(of: occupants) { room.began(at: now) }
        // Whoever has the place of a run that did no work has yet to show it.
        book.quietPlaces.formIntersection(current.intersection(occupants).map(\.place))
        occupants = current
        lineup += 1
    }

    /// The files past the last place that the last look found taken.
    private var beyond: Set<Int> { Set(lastProbe.taken.map(\.place).filter { $0 > book.places }) }

    private func queued(_ token: String) -> LoadQueued {
        let queue = book.queue
        let index = queue.firstIndex { $0.token == token } ?? queue.count
        let ahead = queue.prefix(index).map {
            LoadParty(
                place: nil, session: $0.ask.session, label: $0.ask.label, command: $0.ask.command,
                sessionName: $0.ask.sessionName)
        }
        let counted = book.counted
        var holders = book.holders.map {
            LoadParty(
                place: $0.place, session: $0.ask.session, label: $0.ask.label, command: $0.ask.command,
                sessionName: $0.ask.sessionName)
        }
        holders += lastProbe.taken.filter { !counted.contains($0.place) }.map {
            LoadParty(place: $0.place, session: nil, label: $0.label, command: [])
        }
        holders.sort { ($0.place ?? 0) < ($1.place ?? 0) }
        return LoadQueued(
            token: token, position: index + 1, ahead: Array(ahead), holders: holders, held: book.held,
            busy: toldBusy.map { LoadBusy($0, of: machine.ncpu) })
    }

    private func granted(_ token: String, place: Int) -> LoadGranted {
        let entry = book.entries[token]
        return LoadGranted(
            token: token, place: place, places: entry?.placesThen ?? book.places, share: entry?.share ?? share)
    }

    private func published(from before: LoadDeskState) {
        if state() != before { changeContinuation?.yield() }
        let world = freezeWorld()
        if world != toldWorld {
            toldWorld = world
            freezeContinuation?.yield()
        }
    }

    /// Starts the once-a-second look while anyone waits who may go; the poll
    /// ends by itself when nobody does. A waiter passed by is let go by a
    /// call, not by a file.
    private func armPoll() {
        guard pollTask == nil, !book.admitted.isEmpty || yielding else { return }
        let sleeper = self.sleeper
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await sleeper(Self.pollInterval) } catch { return }
                guard let self, await self.pollTurn() else { return }
            }
        }
    }

    /// One turn of the poll; false when it is to end.
    private func pollTurn() -> Bool {
        pollTurns += 1
        poll()
        guard book.admitted.isEmpty, !yielding else { return true }
        pollTask = nil
        return false
    }

    /// A run of the idle class gives its place up: the poll goes on to
    /// send its KILL after its patience.
    private var yielding: Bool {
        book.entries.values.contains { $0.yieldingSince != nil && !$0.yieldKilled }
    }

    /// The file: the hold, and the turns the owner dealt with the process of
    /// the run each is of. A file of a helper before task 526 has none, and
    /// turns that do not read are none: the hold is read all the same.
    private struct StoredState: Codable {
        struct Turn: Codable {
            let keeper: ProcessIdentity
            let at: Date
            let seq: Int
        }

        let held: Bool
        let turns: [Turn]

        init(held: Bool, turns: [Turn]) {
            self.held = held
            self.turns = turns
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            held = try container.decode(Bool.self, forKey: .held)
            turns = (try? container.decode([Turn].self, forKey: .turns)) ?? []
        }
    }

    /// What `file` holds; nil when there is none or it does not read.
    private static func readState(from file: URL) -> StoredState? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(StoredState.self, from: $0) }
    }

    /// Whether the owner holds the desk that keeps its state in `directory`,
    /// for a wrapper with no helper to ask. A state that does not read holds
    /// nothing, as for the desk itself.
    static func storedHold(in directory: URL) -> Bool {
        readState(from: directory.appendingPathComponent(stateFileName))?.held ?? false
    }

    private func writeState() throws {
        try FileManager.default.createDirectory(
            at: stateFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let turns = book.turns.map { StoredState.Turn(keeper: $0.key, at: $0.value.at, seq: $0.value.seq) }
            .sorted { $0.seq < $1.seq }
        try JSONEncoder().encode(StoredState(held: book.held, turns: turns)).write(to: stateFile, options: .atomic)
    }
}
