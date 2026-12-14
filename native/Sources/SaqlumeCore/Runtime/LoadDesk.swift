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
}

/// What the desk tells a connection after the first answer.
enum LoadEvent: Equatable, Sendable {
    case queued(LoadQueued)
    case granted(LoadGranted)
    /// The owner stopped the run: TERM comes next, or KILL when `kill`.
    case stop(kill: Bool)
}

/// The owner's stop as the desk took it: TERM or KILL, the connection it told,
/// and the root of the run's process tree (`LoadAsk.root`).
struct LoadStopping: Equatable, Sendable {
    let stop: LoadStop
    let connection: LoadConnection
    let root: ProcessIdentity?
}

/// A request for a place as the route hands it over.
struct LoadTake: Equatable, Sendable {
    /// A wrapper's claim that it holds the lock of file `place` and its
    /// command runs: it reconnected, to this helper or a new one.
    struct Holding: Equatable, Sendable {
        let place: Int
        let token: String
    }

    var ask: LoadAsk
    /// When the request first stood in a queue, kept across reconnections.
    var since: Date?
    var holding: Holding?
    /// The token of the place the caller runs inside, if it says so.
    var inside: String?
    /// The caller's ancestors, nearest first, from the process table: a run
    /// is nested only if the root of the run of `inside` is among them.
    var ancestry: [ProcessIdentity]

    init(
        ask: LoadAsk, since: Date? = nil, holding: Holding? = nil, inside: String? = nil,
        ancestry: [ProcessIdentity] = []
    ) {
        self.ask = ask
        self.since = since
        self.holding = holding
        self.inside = inside
        self.ancestry = ancestry
    }
}

/// The one place where heavy runs of this Mac are given places, in order.
///
/// The rules live in `LoadBook`; the desk owns a book beside the place files,
/// a stream of events for every connection and the owner's hold flag on
/// disk. Every call changes the book synchronously and settles it at once,
/// so two requests at once meet one after the other. The places are the file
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
    let share: LoadShare

    /// Read by tests that walk the desk step by step.
    private(set) var book: LoadBook
    private var streams: [LoadConnection: AsyncStream<LoadEvent>.Continuation] = [:]
    /// What each request was last told, its first answer included: a waiter
    /// is told again only when its line changes.
    private var told: [String: LoadEvent] = [:]
    private var lastProbe = LoadPlaceProbe(available: true, free: [], taken: [])
    private var pollTask: Task<Void, Never>?
    /// How many times the poll woke and settled: a test that lets the poll's
    /// sleep end waits for this to move.
    private(set) var pollTurns = 0
    private var changeContinuation: AsyncStream<Void>.Continuation?

    /// `stateDirectory` holds `load-desk.json`, the owner's hold flag, read
    /// here and written at every change of it. The machine (`ncpu`,
    /// `memsize`) is read from the system by default: the share is this
    /// Mac's, not a constant.
    init(
        files: any LoadPlaceFiles = DirectoryLoadPlaceFiles(),
        stateDirectory: URL,
        places: Int = LoadBook.defaultPlaces,
        ncpu: Int = ProcessInfo.processInfo.processorCount,
        memsize: UInt64 = ProcessInfo.processInfo.physicalMemory,
        clock: @escaping @Sendable () -> Date = { Date() },
        sleeper: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        makeToken: @escaping @Sendable () -> String = { LoadToken.random() }
    ) {
        self.files = files
        self.stateFile = stateDirectory.appendingPathComponent(Self.stateFileName)
        self.clock = clock
        self.sleeper = sleeper
        self.makeToken = makeToken
        self.share = LoadShare.of(ncpu: ncpu, memsize: memsize, places: places)
        self.book = LoadBook(places: places, held: Self.readHeld(from: stateFile))
    }

    deinit {
        pollTask?.cancel()
        changeContinuation?.finish()
        for stream in streams.values { stream.finish() }
    }

    // MARK: - Calls

    /// Whether `take` should be asked again later instead of taken now: it
    /// names a run it is inside (`inside`) that may not have come back yet
    /// (`LoadBook.insideNotBackYet`). The route answers it with the error the
    /// wrapper asks again on, so the caller does not queue for its own outer
    /// run's place.
    func asksTooEarly(_ take: LoadTake) -> Bool {
        guard let inside = take.inside, take.holding == nil else { return false }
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

        let answer: LoadAnswer
        if let inside = take.inside, book.nests(inside: inside, ancestry: take.ancestry) {
            answer = .nested(share)
        } else if let holding = take.holding {
            let token = book.reclaim(
                place: holding.place, token: holding.token, ask: take.ask, connection: connection,
                since: take.since, now: now, token: makeToken)
            refresh(now: now)
            answer = .holding(granted(token, place: holding.place))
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
        for entry in book.leave(connection) { told[entry.token] = nil }
        streams.removeValue(forKey: connection)?.finish()
        refresh(now: clock())
        published(from: before)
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
        if changed { try Self.writeHeld(held, to: stateFile) }
        return changed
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
        guard let stop = book.stop(token), let entry = book.entries[token] else { return nil }
        streams[entry.connection]?.yield(.stop(kill: stop == .kill))
        published(from: before)
        return LoadStopping(stop: stop, connection: entry.connection, root: entry.ask.root)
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
                sessionName: entry.ask.sessionName)
        }
        let waiting = book.queue.enumerated().map { index, entry in
            LoadDeskWaiter(
                token: entry.token, position: index + 1, session: entry.ask.session,
                cwd: entry.ask.cwd, label: entry.ask.label, command: entry.ask.command,
                since: entry.since, sessionName: entry.ask.sessionName)
        }
        let counted = book.counted
        return LoadDeskState(
            held: book.held, places: book.places, share: share, files: lastProbe.available,
            holders: holders, waiting: waiting,
            outside: lastProbe.taken.filter { !counted.contains($0.place) })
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
        return files.fileIDs(Array(1...book.places))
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
        let uncounted = (1...book.places).filter { !book.counted.contains($0) }
        lastProbe = files.probe(uncounted)
        let free = lastProbe.available ? lastProbe.free : uncounted
        _ = book.settle(now: now, freePlaces: free)
        for token in told.keys where book.entries[token] == nil { told[token] = nil }
        for entry in book.entries.values.sorted(by: { $0.seq < $1.seq }) {
            let event: LoadEvent
            switch entry.state {
            case .waiting: event = .queued(queued(entry.token))
            case .granted(let place, _): event = .granted(granted(entry.token, place: place))
            case .holding: continue
            }
            guard told[entry.token] != event else { continue }
            told[entry.token] = event
            if entry.token != answering { streams[entry.connection]?.yield(event) }
        }
        armPoll()
    }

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
            token: token, position: index + 1, ahead: Array(ahead), holders: holders, held: book.held)
    }

    private func granted(_ token: String, place: Int) -> LoadGranted {
        LoadGranted(token: token, place: place, places: book.places, share: share)
    }

    private func published(from before: LoadDeskState) {
        if state() != before { changeContinuation?.yield() }
    }

    /// Starts the once-a-second look while anyone waits; the poll ends by
    /// itself when the queue is empty.
    private func armPoll() {
        guard pollTask == nil, !book.queue.isEmpty else { return }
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
        guard book.queue.isEmpty else { return true }
        pollTask = nil
        return false
    }

    private struct StoredState: Codable {
        let held: Bool
    }

    /// The flag in `file`; false when there is none or it does not read.
    private static func readHeld(from file: URL) -> Bool {
        guard let data = try? Data(contentsOf: file),
              let stored = try? JSONDecoder().decode(StoredState.self, from: data)
        else { return false }
        return stored.held
    }

    private static func writeHeld(_ held: Bool, to file: URL) throws {
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(StoredState(held: held)).write(to: file, options: .atomic)
    }
}
