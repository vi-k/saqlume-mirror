import Foundation

/// One connection to the helper that asked the load desk for a place: the
/// desk's whole word for "this caller". The kernel closes the socket when the
/// wrapper ends, `kill -9` included, so everything a connection holds goes with
/// it (`LoadBook.leave`), and no record has to be dropped by hand.
struct LoadConnection: Hashable, Sendable, CustomStringConvertible {
    let raw: UInt64

    init(_ raw: UInt64) { self.raw = raw }

    var description: String { "connection \(raw)" }
}

/// The order a request stands in: by class, then by arrival. A request
/// naming a class this build does not know reads as `default`, so a newer
/// wrapper is never refused by an older helper.
enum LoadClass: String, Codable, Sendable, CaseIterable {
    case `default`
    /// A run that can wait (task 152): it is given a place only when no
    /// `default` request waits, and gives its place up to one that does.
    case idle

    init(wire: String?) {
        self = wire.flatMap(LoadClass.init(rawValue:)) ?? .default
    }

    /// A class a newer helper adds reads as `default`, so a snapshot or a
    /// saved book never fails on one.
    init(from decoder: any Decoder) throws {
        self.init(wire: try decoder.singleValueContainer().decode(String.self))
    }

    /// Lower goes first.
    var rank: Int {
        switch self {
        case .default: 0
        case .idle: 1
        }
    }
}

/// A place's share of the machine: what a run is told to use of it, so that
/// two runs side by side do not each take every core.
struct LoadShare: Codable, Equatable, Sendable {
    let cpus: Int
    let memoryMB: Int

    /// `memory_mb` on the wire both ways: the codec's snake case writes
    /// `memoryMB` so, and reads it back as `memoryMb`.
    private enum CodingKeys: String, CodingKey {
        case cpus
        case memoryMB = "memoryMb"
    }

    /// How much of the memory the places divide, in percent, unless the owner
    /// sets another (`runs.memory_share`): the rest is left to the system and
    /// the owner.
    static let memoryPercent = 50

    /// `hw.ncpu` and `hw.memsize` (bytes) of this Mac, divided by the places.
    /// Read from the system by the caller, so the rule holds on any Mac and a
    /// test sets the machine by hand.
    static func of(
        ncpu: Int, memsize: UInt64, places: Int, memoryPercent: Int = LoadShare.memoryPercent
    ) -> LoadShare {
        let places = max(1, places)
        let memory = memsize * UInt64(max(0, memoryPercent)) / 100 / UInt64(places) / 1_048_576
        return LoadShare(cpus: max(1, ncpu / places), memoryMB: Int(clamping: memory))
    }
}

/// What a caller asks a place for, as the route read it: who and what is
/// going to run. The book keeps it for the snapshot and the waiting lines;
/// it decides nothing by it but the class.
struct LoadAsk: Equatable, Sendable {
    var label: String
    /// The command, cut short by the route as `take_load_place` asks.
    var command: [String]
    var cwd: String
    /// The session of the window the run is of, as the route names it; nil
    /// for a run back after a restart (`reclaim`, `park`, a waiter's `since`)
    /// before the helper knows its sessions, till a sampling cycle finds it
    /// (`LoadBook.name`), and for one in no session. A Codex thread's run
    /// goes to another row with its thread.
    var session: String?
    /// The session's name as the window shows it, for the lines a waiter
    /// reads; nil where `session` is, or its row is not drawn yet.
    var sessionName: String?
    /// The root of the run's process tree: the wrapper's command or the
    /// holder's `owner`. A nested wrapper is let through by it, and the
    /// owner's stop is sent to its tree.
    var root: ProcessIdentity?
    var loadClass: LoadClass
    /// The run of a periodic task whose command the request is of (task
    /// 152): the route finds it among the caller's ancestors.
    var routine: LoadRoutine?
    /// The wrapper says it lets its lock go on `pause` and takes it again
    /// (task 152); an older one is stopped where a newer one stands.
    var pauses: Bool
    /// The wrapper's own process, which holds the lock: it is never frozen,
    /// nor stopped with its run.
    var keeper: ProcessIdentity?
    /// The Codex thread the wrapper says it runs for, as the route heard it:
    /// what the session is found by where the process alone does not say.
    var thread: String?
    /// The one run of the command, for its end to say whether it is light
    /// (task 463).
    var heavyRun: HeavyRunFingerprint?
    /// The tokens of the places the wrapper says it stands inside, and the
    /// processes above it: whether it is inside one is judged by both
    /// (task 543).
    var within: [String]
    var ancestry: [ProcessIdentity]
    /// The run is inside a place of a project's queue, found so by both: while
    /// it waits, everybody in that queue waits with it.
    var isInQueue: Bool
    /// The queue its command waits for next, `@main`: it holds a branch's
    /// place while the branch itself is landed (task 545).
    var onward: String?
    /// The command may stand waiting for the owner (`--waits owner`, task
    /// 546): its place is not idle for that.
    var waitsOwner: Bool

    init(
        label: String, command: [String] = [], cwd: String = "", session: String? = nil,
        sessionName: String? = nil, root: ProcessIdentity? = nil, loadClass: LoadClass = .default,
        routine: LoadRoutine? = nil, pauses: Bool = false, keeper: ProcessIdentity? = nil,
        thread: String? = nil, heavyRun: HeavyRunFingerprint? = nil, within: [String] = [],
        ancestry: [ProcessIdentity] = [], isInQueue: Bool = false, onward: String? = nil,
        waitsOwner: Bool = false
    ) {
        self.label = label
        self.command = command
        self.cwd = cwd
        self.session = session
        self.sessionName = sessionName
        self.root = root
        self.loadClass = loadClass
        self.routine = routine
        self.pauses = pauses
        self.keeper = keeper
        self.thread = thread
        self.heavyRun = heavyRun
        self.within = within
        self.ancestry = ancestry
        self.isInQueue = isInQueue
        self.onward = onward
        self.waitsOwner = waitsOwner
    }
}

/// Why a run stands, as the `pause` event's `by` says it (task 152).
enum LoadPauseBy: String, Codable, Sendable, CaseIterable {
    case owner
    case ownerBack = "owner_back"
    case onBattery = "on_battery"
    case hot
    /// Nothing keeps it but the place it gave up.
    case yield

    /// The one of [reasons] most plain to the owner, as a row and a log say
    /// it; `yield` for none.
    static func told(_ reasons: Set<LoadPauseBy>) -> LoadPauseBy {
        [.owner, .hot, .onBattery, .ownerBack].first(where: reasons.contains) ?? .yield
    }
}

/// What the desk of periodic tasks says of a run going: it lies on every
/// request of the run, those that come later too.
struct LoadRunWord: Equatable, Sendable {
    /// Why the run may not go now.
    var reasons: Set<LoadPauseBy> = []
    /// A run for while the owner is away, and the owner is here: it is not
    /// begun, so no first place. The next step of one begun has its place,
    /// or «go on» would be a pause.
    var ownerHere = false
    /// Its requests are of the idle class.
    var idle = false
    /// It had a place under the helper before this one.
    var begun = false
}

/// A periodic task's run, as a request of its command names it.
struct LoadRoutine: Equatable, Sendable, Codable {
    let project: String
    /// Its routine's key (task 426).
    let key: RoutineKey
    let title: String
    let run: String
    /// A run for while the owner is away, which stops as he comes back; a
    /// periodic run of another kind that asked for the idle class does not.
    var away: Bool = false
}

/// Why a run is told to stop, as the `stop` event's `by` says it: the
/// wrapper writes its own line for each, and one it does not know is the
/// helper's.
enum LoadStopBy: String, Equatable, Sendable, Codable {
    case owner
    /// Its place goes to a run that cannot wait (task 152).
    case yield
    case ownerBack = "owner_back"
    case onBattery = "on_battery"
    case hot

    /// A periodic run's interruption as its requests hear it.
    init(_ why: RoutineInterruption) {
        switch why {
        case .ownerBack: self = .ownerBack
        case .yielded: self = .yield
        case .onBattery: self = .onBattery
        case .hot: self = .hot
        }
    }
}

/// Where a request stands.
enum LoadEntryState: Equatable, Sendable {
    /// In the queue.
    case waiting
    /// Told to lock file `place` at `at`, and not yet said it did. The place is
    /// the request's: nobody else is given it, though its file looks free.
    case granted(place: Int, at: Date)
    /// Holds the lock of file `place` since `since`, its command running.
    case holding(place: Int, since: Date)
}

/// Where a request stands in the order of its class: by the time first, by the
/// number among equal times. The one it comes with is its `since` and arrival;
/// the owner's hand deals the turns of the waiting among them
/// (`LoadBook.order`), and `since` stays what it was.
struct LoadTurn: Codable, Comparable, Hashable, Sendable {
    let at: Date
    let seq: Int

    static func < (a: LoadTurn, b: LoadTurn) -> Bool {
        a.at != b.at ? a.at < b.at : a.seq < b.seq
    }
}

/// One request at the desk, from its arrival until its connection goes.
struct LoadEntry: Equatable, Sendable {
    /// The request's name for its whole life: what `granted` hands out, what
    /// `load_place_locked` and the owner's `stop_load_run` name, and what a
    /// wrapper shows a new helper after a restart (`reclaim`).
    let token: String
    var connection: LoadConnection
    var ask: LoadAsk
    /// When the request first stood in the queue: kept across reconnections,
    /// so a waiter that comes back to a new helper keeps its place (R12).
    let since: Date
    /// Arrival order here.
    let seq: Int
    /// Its place in the order.
    var turn: LoadTurn
    var state: LoadEntryState
    /// How many times the owner asked to stop the run: the first is TERM, any
    /// later one KILL.
    var stops: Int = 0
    /// Why the last stop was asked.
    var stopBy: LoadStopBy? = nil
    /// Since when this `idle` run gives its place up; KILL follows after
    /// `LoadBook.yieldPatience`.
    var yieldingSince: Date? = nil
    var yieldKilled = false
    /// Its tree stands, or is to (task 152): while it still holds its place,
    /// while it waits for one, and till it says it has the lock again.
    /// Waiting, it is a request like any: its order, its grant and its lock
    /// go the same way.
    var stands = false { didSet { if stands { hasStood = true } } }
    /// It stood at some time: how long it held a place says nothing of it.
    private(set) var hasStood = false
    /// A run inside it asked for a place of its own and went in its share.
    var nestedInside = false
    /// Since when it stands.
    var stoodAt: Date? = nil
    /// Since when a waiter whose own tree does not stand has a reason not to
    /// go: a periodic run stands whole, its wrapper waiting still. It is
    /// shown on pause with those that stand, and stopped as they are.
    var keptAt: Date? = nil
    /// Its tree was seen stopped: only then is its wrapper told to let the
    /// lock go, so that a tree that cannot be stopped keeps its place.
    var frozen = false
    /// The resident memory its tree kept as it stopped.
    var standingMemoryMB: Int? = nil
    /// Why it may not go, its own reasons; those of a periodic run are the
    /// run's (`LoadBook.runs`).
    var reasons: Set<LoadPauseBy> = []
    /// The share it was told with its place, and how many places there were
    /// then: the command has the share in its environment and keeps it to its
    /// end, whatever the number of places becomes (task 558). Nil for a run
    /// back from a wrapper that does not say.
    var share: LoadShare?
    var placesThen: Int?
    /// When it was given a place beyond the usual number, while the runs going
    /// are more than that (task 570).
    var extraSince: Date?
    /// It came back holding its place: to a new helper its tree may stand
    /// from the one before.
    var cameBack = false

    /// The place the book counts as this request's, granted or held.
    var place: Int? {
        switch state {
        case .waiting: nil
        case .granted(let place, _), .holding(let place, _): place
        }
    }

    var isWaiting: Bool { state == .waiting }

    /// Whether the owner may pause it: never a usual run of tests, which
    /// would fail by its own limits.
    var canPause: Bool { ask.pauses && (ask.loadClass == .idle || ask.routine != nil) }

    /// The periodic run it is of.
    var run: RunKey? { ask.routine.map { RunKey(project: $0.project, run: $0.run) } }

    /// It stands no more, whatever it was to wait for.
    mutating func goesOn() {
        stands = false
        stoodAt = nil
        frozen = false
        standingMemoryMB = nil
    }

    /// Its run is told to stop: it stands no more and is given no place, for
    /// frozen again it would not clean up after itself.
    mutating func stopped(by: LoadStopBy?) {
        let stood = stoodAt
        stops += 1
        stopBy = by
        goesOn()
        // Till its connection goes a row says what it was.
        if isWaiting { stoodAt = stood }
        reasons = []
    }

    /// Queue order: by class, then by turn.
    static func precedes(_ a: LoadEntry, _ b: LoadEntry) -> Bool {
        if a.ask.loadClass.rank != b.ask.loadClass.rank {
            return a.ask.loadClass.rank < b.ask.loadClass.rank
        }
        return a.turn < b.turn
    }
}

/// A place `settle` handed out: the connection to tell, the token and the file.
struct LoadGrant: Equatable, Sendable {
    let token: String
    let connection: LoadConnection
    let place: Int
}

/// What the owner's stop asks of a run's tree.
enum LoadStop: Equatable, Sendable {
    case term
    case kill
}

/// A stop the book decided on its own: a run of the idle class gives its
/// place up.
struct LoadYield: Equatable, Sendable {
    let token: String
    let connection: LoadConnection
    let stop: LoadStop
    let by: LoadStopBy
}

/// Token names: 128 random bits, written as 32 hex digits. A wrapper shows
/// its token to a new helper after a restart, which takes it over only in
/// this shape (or the 22 letters of base64url), so a malformed name never
/// becomes the key of a place.
enum LoadToken {
    static func random() -> String {
        var generator = SystemRandomNumberGenerator()
        let high = generator.next() as UInt64
        let low = generator.next() as UInt64
        return hex(high) + hex(low)
    }

    private static func hex(_ value: UInt64) -> String {
        let digits = String(value, radix: 16)
        return String(repeating: "0", count: 16 - digits.count) + digits
    }

    /// Whether `token` is 128 bits written out: 32 hex digits, or 22
    /// base64url letters whose last carries the 4 bits left (`A`, `Q`, `g`,
    /// `w`).
    static func isWellFormed(_ token: String) -> Bool {
        let scalars = Array(token.unicodeScalars)
        if scalars.count == 32 {
            return scalars.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0)
                || ("A"..."F").contains($0) }
        }
        if scalars.count == 22 {
            let body = scalars.dropLast().allSatisfy {
                ("0"..."9").contains($0) || ("a"..."z").contains($0) || ("A"..."Z").contains($0)
                    || $0 == "-" || $0 == "_"
            }
            return body && "AQgw".unicodeScalars.contains(scalars[21])
        }
        return false
    }
}

/// The rules of the load desk, with no clock, files or sockets of its own.
///
/// The places are the files of the file queue (`scripts/check_queue.sh`), and
/// the lock on a file is held by the run's own process, not by the helper:
/// the kernel keeps the number of runs, the book only their order. So the
/// book's every mistake can hold a place back, but none can give a third run
/// one. Time, the free files and the token source come in as arguments, so
/// every rule is a plain function of its inputs and a test sets the world by
/// hand; `LoadDesk` owns a book beside the files and the connections' streams.
///
/// A request lives as long as its connection: it waits, is granted a file
/// (`settle`), says it locked it (`locked`) or could not (`missed`), and goes
/// with its connection (`leave`). A helper started afresh begins with an empty
/// book: the runs holding files come back with `reclaim`, the waiters with
/// their `since`, and for `grace` after the first sampling cycle nothing is
/// handed out, so they find their places before newcomers do.
struct LoadBook: Equatable, Sendable {
    /// The number of places unless the owner sets another (`runs.at_once`): a
    /// ratio of runs, as `CHECK_SLOTS` is, so it holds on any Mac. One run's steps leave much of the machine idle and a
    /// second fills it; a third only splits the cores again.
    static let defaultPlaces = 2
    /// How long after the first sampling cycle a new helper hands out
    /// nothing: the wrappers of the helper before reconnect once a second for
    /// up to a minute, and the first ones are back within a few.
    static let grace: TimeInterval = 10
    /// How long a run giving its place up has before KILL, as the owner's
    /// second press.
    static let yieldPatience: TimeInterval = 30

    /// The two as the owner has them (task 562).
    private let grace: TimeInterval
    var yieldPatience: TimeInterval

    private(set) var places: Int
    private(set) var entries: [String: LoadEntry] = [:]
    /// The owner's hand: no new places while set, nested runs and holders go
    /// on. The desk keeps it in a file, so a helper rebuilt by an agent does
    /// not set the queue moving behind the owner's back.
    private(set) var held: Bool
    /// When this helper's first sampling cycle ran; nil before it.
    private(set) var firstCycle: Date?
    /// The periodic runs going, as their desk last said it.
    private(set) var runs: [RunKey: LoadRunWord] = [:]
    /// The processes above everyone who stands in a project's queue (task
    /// 543): a run among them is not to stand and gives no place up, or the
    /// place it has inside, or waits for, would stand with it and the whole
    /// queue behind.
    private(set) var busy: Set<ProcessIdentity> = []
    /// Those of them that have had a place.
    private var begun: Set<RunKey> = []
    private var nextSeq = 0
    /// The turns by the wrapper's process, since the owner first dealt them:
    /// a run that comes back, to this helper or the next, has a new token and
    /// only the process it had. The desk keeps them in its file.
    private(set) var turns: [ProcessIdentity: LoadTurn]

    // How busy the machine is (task 570). The desk of a project's queue sets
    // none of it.

    /// How many runs may go beyond `places` on a free machine.
    private(set) var extra = 0
    /// What the machine has room for now.
    var machine = MachineRoom.Answer.usual
    /// The runs with a place that do no work, by token: they ask for next to
    /// no processor, or wait in a project's queue themselves.
    var quiet: Set<String> = []
    /// The places such runs hold past the book.
    var quietPlaces: Set<Int> = []
    /// The places the idle runs gave up to those that wait: each may be handed
    /// on though the machine is busy, for no more runs go than before.
    private var vacated = 0

    init(
        places: Int = LoadBook.defaultPlaces, held: Bool = false, turns: [ProcessIdentity: LoadTurn] = [:],
        grace: TimeInterval = LoadBook.grace, yieldPatience: TimeInterval = LoadBook.yieldPatience
    ) {
        self.grace = grace
        self.yieldPatience = yieldPatience
        self.places = max(1, places)
        self.held = held
        self.turns = turns
        self.nextSeq = (turns.values.map(\.seq).max() ?? -1) + 1
    }

    /// Another number of places; false when it is no news. Nobody loses a
    /// place: with more runs going than there are places now, the next one
    /// waits till enough of them end.
    @discardableResult
    mutating func setPlaces(_ number: Int) -> Bool {
        let number = max(1, number)
        guard places != number else { return false }
        places = number
        return true
    }

    /// Another number of runs beyond the places; false when it is no news.
    @discardableResult
    mutating func setExtra(_ number: Int) -> Bool {
        let number = max(0, number)
        guard extra != number else { return false }
        extra = number
        return true
    }

    /// How many runs may begin now (task 570): the free places, one beyond
    /// them on a free machine, and on one busy with others only what leaves
    /// no fewer runs at work than one. Below nothing when more go than there
    /// are places.
    func opening(freePlaces: [Int], beyond: Set<Int> = []) -> Int {
        let room = room(freePlaces: freePlaces, beyond: beyond)
        switch machine {
        case .usual:
            return room
        case .busy:
            guard room > 0 else { return room }
            return min(room, max(vacated, isAnyAtWork(freePlaces: freePlaces, beyond: beyond) ? 0 : 1))
        case .free:
            guard room <= 0, room + extra > 0, admitted.first?.ask.loadClass == .default else { return room }
            // An idle run gives its place up in seconds, and one more run
            // would split the machine for nothing; but `yields` asks it to
            // only when that makes room for one.
            let going = entries.values.filter { !$0.isWaiting }
            let idle = going.filter { $0.ask.loadClass == .idle && !isBusy($0) }
            let leaving = going.filter { $0.stops > 0 || ($0.ask.loadClass == .idle && !isBusy($0)) }
            return !idle.isEmpty && room + leaving.count > 0 ? room : 1
        }
    }

    /// Whether one of the waiters would be given a place, were one more free:
    /// what the watch of idle places asks (task 552). On a busy machine only
    /// when nobody else is at work: the run that holds it for nothing is not.
    func wouldServe(freePlaces: [Int], beyond: Set<Int> = []) -> Bool {
        guard room(freePlaces: freePlaces, beyond: beyond) >= 0 else { return false }
        guard case .busy = machine else { return true }
        return vacated > 0 || !isAnyAtWork(freePlaces: freePlaces, beyond: beyond)
    }

    /// Why a free place is not given to anybody; nil when none is kept back.
    func keptBack(freePlaces: [Int], beyond: Set<Int> = [], now: Date) -> MachineRoom.Busy? {
        guard case .busy(let why) = machine, mayGrant(now: now), room(freePlaces: freePlaces, beyond: beyond) > 0,
              opening(freePlaces: freePlaces, beyond: beyond) <= 0
        else { return nil }
        return why
    }

    /// Whether a run with a place is at work. One that was told to stand and
    /// has its lock still is: its place goes to somebody in a moment.
    private func isAnyAtWork(freePlaces: [Int], beyond: Set<Int>) -> Bool {
        let taken = counted
        let past = Set((1...places).filter { !taken.contains($0) }).subtracting(freePlaces).union(beyond.subtracting(taken))
        return !past.isSubset(of: quietPlaces) || entries.values.contains { !$0.isWaiting && !quiet.contains($0.token) }
    }

    /// How many places may still be handed out: the free ones, less the runs
    /// that go in files past the last place, of the book's (`counted`) or not
    /// (`beyond`) — left from when there were more places. Below nothing when
    /// more go than there are places.
    func room(freePlaces: [Int], beyond: Set<Int> = []) -> Int {
        open(freePlaces).count - counted.union(beyond).filter { $0 > places }.count
    }

    /// Of the files seen free, those of a place nobody has, the lowest first.
    private func open(_ freePlaces: [Int]) -> [Int] {
        let taken = counted
        return Set(freePlaces).filter { (1...places).contains($0) && !taken.contains($0) }.sorted()
    }

    func isBusy(_ entry: LoadEntry) -> Bool { entry.ask.root.map(busy.contains) == true }

    /// The runs busy in the projects' queues now; false when it is no news.
    /// One to stand whose wrapper has not been told yet goes on.
    @discardableResult
    mutating func setBusy(_ processes: Set<ProcessIdentity>) -> Bool {
        guard busy != processes else { return false }
        busy = processes
        for entry in entries.values where entry.stands && !entry.frozen && !entry.isWaiting && isBusy(entry) {
            entries[entry.token]?.goesOn()
        }
        return true
    }

    /// The waiters in the order they are served: those that may go, then
    /// those passed by till they may.
    var queue: [LoadEntry] {
        let waiting = entries.values.filter(\.isWaiting).sorted(by: LoadEntry.precedes)
        let mayGo = Dictionary(uniqueKeysWithValues: waiting.map { ($0.token, isAdmitted($0)) })
        return waiting.filter { mayGo[$0.token] == true } + waiting.filter { mayGo[$0.token] != true }
    }

    /// The waiters that may be given a place, in order: what is granted,
    /// what asks an idle run for its place, and the numbers in the queue.
    var admitted: [LoadEntry] {
        entries.values.filter { $0.isWaiting && isAdmitted($0) }.sorted(by: LoadEntry.precedes)
    }

    /// Why [entry] may not go: its own reasons and its periodic run's.
    func reasons(_ entry: LoadEntry) -> Set<LoadPauseBy> {
        entry.reasons.union(entry.run.flatMap { runs[$0]?.reasons } ?? [])
    }

    /// Whether a waiter may be given a place. Passed by are: one told to
    /// stop, one with a reason to stand, one of a run not to be begun while
    /// the owner is here, and an idle one while another idle run stands —
    /// each standing run keeps its memory, and a Mac full of them would
    /// have none. The last two pass by nobody inside a place of a project's
    /// queue: that queue would stand till the owner leaves the Mac (the review
    /// of task 543, round 2, finding 3).
    private func isAdmitted(_ entry: LoadEntry) -> Bool {
        // An older wrapper told to stop before its command began waits for
        // its place all the same, and ends with it.
        guard entry.stops == 0 || !entry.ask.pauses, reasons(entry).isEmpty else { return false }
        if entry.ask.isInQueue { return true }
        if let run = entry.run, runs[run]?.ownerHere == true, !begun.contains(run) { return false }
        guard entry.ask.loadClass == .idle, !entry.stands else { return true }
        let another = entries.values.contains {
            $0.stands && $0.ask.loadClass == .idle && $0.token != entry.token
                && ($0.run == nil || $0.run != entry.run)
        }
        return !another && !runs.contains { $0.key != entry.run && $0.value.idle && !$0.value.reasons.isEmpty }
    }

    /// The requests granted or holding a place, by place.
    var holders: [LoadEntry] {
        entries.values.filter { !$0.isWaiting }.sorted {
            ($0.place ?? 0, $0.seq) < ($1.place ?? 0, $1.seq)
        }
    }

    /// The places the book counts as somebody's, granted or held.
    var counted: Set<Int> { Set(entries.values.compactMap(\.place)) }

    /// Where `token` stands in the queue, from 1; nil if it does not wait.
    func position(of token: String) -> Int? {
        queue.firstIndex { $0.token == token }.map { $0 + 1 }
    }

    /// Whether `settle` may hand out places at `now`: not held, and `grace`
    /// past this helper's first cycle.
    func mayGrant(now: Date) -> Bool {
        !held && pastGrace(now: now)
    }

    /// Whether `grace` has passed since this helper's first cycle: by then
    /// every run that held a file when the old helper went has had time to
    /// come back (`reclaim`).
    func pastGrace(now: Date) -> Bool {
        guard let firstCycle else { return false }
        return now.timeIntervalSince(firstCycle) >= grace
    }

    /// Whether a caller that says it runs inside the run of `inside` should
    /// ask again rather than stand in the queue: in the grace after a new
    /// helper began, the run of a token the book does not know may not be
    /// back yet, and in the queue the caller would wait for a place its own
    /// outer run holds — the outer run waiting for it in turn.
    func insideNotBackYet(_ inside: String, now: Date) -> Bool {
        entries[inside] == nil && !pastGrace(now: now)
    }

    /// The sampling cycle ran: the first one starts the grace.
    mutating func cycled(now: Date) {
        if firstCycle == nil { firstCycle = now }
    }

    /// Puts a request in the queue and returns its token. `since` is when it
    /// first stood in a queue, kept by the wrapper across reconnections; a
    /// time after `now` is read as `now`, so nobody jumps ahead by a clock
    /// set forward.
    mutating func arrive(
        _ ask: LoadAsk, connection: LoadConnection, since: Date? = nil, now: Date,
        token newToken: () -> String
    ) -> String {
        let token = fresh(newToken)
        entries[token] = newEntry(token, ask, connection, since: min(since ?? now, now), state: .waiting)
        return token
    }

    /// A request new to the book, at the turn its process had here before, or
    /// at the one it comes with.
    private mutating func newEntry(
        _ token: String, _ ask: LoadAsk, _ connection: LoadConnection, since: Date, state: LoadEntryState
    ) -> LoadEntry {
        let seq = takeSeq()
        return LoadEntry(
            token: token, connection: connection, ask: ask, since: since, seq: seq,
            turn: ask.keeper.flatMap { turns[$0] } ?? LoadTurn(at: since, seq: seq), state: state)
    }

    // MARK: - The owner's order

    /// The owner puts the waiting in the order of [tokens]; false when they
    /// stand so already. They change turns among themselves only: whoever
    /// comes later is behind them, one not named stays where it is, and
    /// nobody passes from one group of the queue into another — a class, or
    /// those that may go into those passed by. A run on pause, one with a
    /// place and a token nobody has are passed over.
    @discardableResult
    mutating func order(_ tokens: [String]) -> Bool {
        var named: Set<String> = []
        let moving = tokens.compactMap { token -> LoadEntry? in
            guard named.insert(token).inserted, let entry = entries[token], entry.isWaiting,
                  entry.stoodAt == nil, entry.keptAt == nil
            else { return nil }
            return entry
        }
        var changed = false
        for mayGo in [true, false] {
            for loadClass in LoadClass.allCases {
                let group = moving.filter { $0.ask.loadClass == loadClass && isAdmitted($0) == mayGo }
                for (entry, turn) in zip(group, group.map(\.turn).sorted()) where entry.turn != turn {
                    entries[entry.token]?.turn = turn
                    changed = true
                }
            }
        }
        // Everybody's, not only those moved: a wrapper remembers its `since`
        // a little otherwise than the book does, and beside the turns kept
        // here it would come back to another place.
        if changed {
            for entry in entries.values {
                if let keeper = entry.ask.keeper { turns[keeper] = entry.turn }
            }
        }
        return changed
    }

    /// Forgets the turns of the processes neither [running] nor of a request
    /// here; whether there were any.
    mutating func forgetTurns(butOf running: Set<ProcessIdentity>) -> Bool {
        guard !turns.isEmpty else { return false }
        let kept = running.union(entries.values.compactMap(\.ask.keeper))
        let before = turns.count
        turns = turns.filter { kept.contains($0.key) }
        return turns.count != before
    }

    /// Registers a run that already holds the lock of file `place` and whose
    /// command runs: a wrapper reconnecting after its connection broke, to
    /// this helper or a new one. Returns the token the run goes by from now.
    ///
    /// The run's own token is taken if it is well formed and free: a nested
    /// wrapper inside the run shows it as `inside`, and with a new token it
    /// would stand in the queue behind its own outer run's place. A token
    /// some other request has, or a malformed one, is not, and the run gets a
    /// new one. The same token already counted on the same place is the same
    /// run come back on a new connection before its old one was seen to
    /// close: the entry moves to the new connection, with its stops.
    ///
    /// `told` is when the wrapper took its lock, which only it knows once the
    /// helper is another: read no later than `now` and no earlier than
    /// `since`, and as `now` from a wrapper that does not say.
    ///
    /// No grace or hold applies: the file is locked whatever the book says.
    /// A grant of the same file to another request is taken back, that
    /// request waiting again first: its lock would fail.
    mutating func reclaim(
        place: Int, token shown: String, ask: LoadAsk, connection: LoadConnection,
        since: Date? = nil, heldSince told: Date? = nil, share: LoadShare? = nil, now: Date,
        token newToken: () -> String
    ) -> String {
        if let same = entries[shown], same.place == place {
            var moved = same
            moved.connection = connection
            moved.ask.keeper = ask.keeper
            moved.state = .holding(
                place: place, since: heldSince(same) ?? max(same.since, min(told ?? now, now)))
            moved.share = moved.share ?? share
            moved.goesOn()
            moved.cameBack = true
            entries[shown] = moved
            if let run = moved.run { begun.insert(run) }
            return shown
        }
        let token = LoadToken.isWellFormed(shown) && entries[shown] == nil ? shown : fresh(newToken)
        for (other, entry) in entries where entry.place == place {
            if case .granted = entry.state { entries[other]?.state = .waiting }
        }
        let stoodSince = min(since ?? now, now)
        var entry = newEntry(
            token, ask, connection, since: stoodSince,
            state: .holding(place: place, since: max(stoodSince, min(told ?? now, now))))
        entry.share = share
        entry.cameBack = true
        entries[token] = entry
        if let run = entry.run { begun.insert(run) }
        return token
    }

    /// Registers a run that stands without a place, its wrapper back after
    /// its connection broke: under its token by the rules of `reclaim`, its
    /// command knowing its inner runs by it. [by] is the last the wrapper
    /// heard, all that is left of the owner's hand after a restart; a
    /// periodic run's reasons are its desk's to say.
    mutating func park(
        token shown: String, ask: LoadAsk, connection: LoadConnection, by: LoadPauseBy, since: Date?,
        stoodAt: Date, share: LoadShare? = nil, now: Date, token newToken: () -> String
    ) -> String {
        if let same = entries[shown] {
            var moved = same
            moved.connection = connection
            moved.ask.keeper = ask.keeper
            moved.state = .waiting
            moved.share = moved.share ?? share
            moved.stands = moved.stops == 0
            moved.stoodAt = moved.stoodAt ?? min(stoodAt, now)
            moved.frozen = true
            entries[shown] = moved
            return shown
        }
        let token = LoadToken.isWellFormed(shown) ? shown : fresh(newToken)
        var entry = newEntry(token, ask, connection, since: min(since ?? now, now), state: .waiting)
        entry.share = share
        entry.stands = true
        entry.stoodAt = min(stoodAt, now)
        entry.frozen = true
        if by == .owner, ask.routine == nil { entry.reasons = [.owner] }
        entries[token] = entry
        if let run = entry.run { begun.insert(run) }
        return token
    }

    /// The runs whose session is looked for each cycle: those the book does
    /// not have it of, or its name, back from a helper before this one, most
    /// of them ahead of its first cycle; and those of a Codex thread, whose
    /// window may leave it (`/new`) or another take it up (`resume`) while
    /// the run goes (task 464). A periodic run goes by its task.
    var sought: [LoadEntry] {
        entries.values.filter {
            $0.ask.routine == nil && $0.ask.keeper != nil
                && ($0.ask.session == nil || $0.ask.sessionName == nil || $0.ask.thread != nil)
        }
    }

    /// Whose run `token` is, found after it came. What is known stays but
    /// for a Codex thread's run, which goes where its thread is shown; and
    /// nothing else of the run changes: its place and its turn are not the
    /// session's. With no [session] a thread's run is nobody's for now: the
    /// window it stood with shows another thread.
    mutating func name(_ token: String, session: String?, sessionName: String?) {
        guard let ask = entries[token]?.ask, ask.session == nil || ask.session == session || ask.thread != nil
        else { return }
        entries[token]?.ask.session = session
        entries[token]?.ask.sessionName = (ask.session == session ? ask.sessionName : nil) ?? sessionName
    }

    /// The request of `token` on `connection` locked the file it was granted.
    /// Anything else — a token of another connection, one not granted — is
    /// no news and changes nothing.
    @discardableResult
    mutating func locked(_ token: String, by connection: LoadConnection, now: Date) -> Bool {
        guard var entry = entries[token], entry.connection == connection,
              case .granted(let place, _) = entry.state
        else { return false }
        entry.state = .holding(place: place, since: now)
        entry.goesOn()
        entries[token] = entry
        if let run = entry.run { begun.insert(run) }
        return true
    }

    // MARK: - Standing (task 152)

    /// The owner pauses the run of [token] or lets it go on; false for one
    /// that cannot stand. A periodic run's hand is its desk's (`setRun`).
    @discardableResult
    mutating func pause(_ token: String, _ paused: Bool) -> Bool {
        guard let entry = entries[token], entry.canPause, entry.stops == 0, !(paused && isBusy(entry)) else { return false }
        if paused { entries[token]?.reasons.insert(.owner) } else { entries[token]?.reasons.remove(.owner) }
        dropUntold(token)
        return true
    }

    /// The word of periodic run [run] now; false when it is no news.
    @discardableResult
    mutating func setRun(_ run: RunKey, _ word: LoadRunWord) -> Bool {
        guard runs[run] != word else { return false }
        runs[run] = word
        if word.begun { begun.insert(run) }
        for token in entries.keys where entries[token]?.run == run { dropUntold(token) }
        return true
    }

    /// Whether a request of [run] ever had a place.
    func hadPlace(_ run: RunKey) -> Bool { begun.contains(run) }

    /// [words] are the runs going, and no other: one not among them ended or
    /// is being stopped.
    mutating func setRuns(_ words: [RunKey: LoadRunWord]) {
        for run in runs.keys where words[run] == nil { forgetRun(run) }
        for (run, word) in words { setRun(run, word) }
    }

    /// A request of run [run] came with its word, before the desk heard it.
    mutating func meet(_ run: RunKey, _ word: LoadRunWord) {
        if runs[run] == nil { setRun(run, word) }
    }

    /// Routine run [run] ended, or is being stopped.
    mutating func forgetRun(_ run: RunKey) {
        runs[run] = nil
        begun.remove(run)
        stopStanding { $0.run == run }
    }

    /// The trees of the requests [ended] says are being stopped past the
    /// desk: those that stand go on to hear it.
    mutating func stopStanding(_ ended: (LoadEntry) -> Bool) {
        for entry in entries.values where entry.stands && entry.stops == 0 && ended(entry) {
            entries[entry.token]?.stopped(by: nil)
        }
    }

    /// The runs that hold a place and have a reason to stand: they stand
    /// from now, each returned once. A place granted and not locked yet is
    /// let come first. A waiter with a reason is kept from now (`keptAt`).
    mutating func stand(now: Date) -> [String] {
        var stood: [String] = []
        for (token, entry) in entries where entry.stops == 0 {
            let kept = entry.isWaiting && entry.canPause && !entry.stands && !reasons(entry).isEmpty
            entries[token]?.keptAt = kept ? entry.keptAt ?? now : nil
        }
        for entry in entries.values.sorted(by: { $0.seq < $1.seq })
        where entry.canPause && !entry.stands && entry.stops == 0 && !reasons(entry).isEmpty && !isBusy(entry) {
            guard case .holding = entry.state else { continue }
            entries[entry.token]?.stands = true
            entries[entry.token]?.stoodAt = now
            stood.append(entry.token)
        }
        return stood
    }

    /// The tree of [token]'s run was seen stopped, keeping [memoryMB].
    mutating func froze(_ token: String, memoryMB: Int?) {
        guard let entry = entries[token], entry.stands, !entry.frozen || entry.standingMemoryMB == nil else { return }
        entries[token]?.frozen = true
        entries[token]?.standingMemoryMB = memoryMB
    }

    /// The tree of [token]'s run could not be stopped: it goes on, and
    /// another time it is stopped as one that cannot stand.
    mutating func refused(_ token: String) {
        entries[token]?.goesOn()
        entries[token]?.reasons = []
        entries[token]?.ask.pauses = false
    }

    /// The wrapper of [token]'s standing run let its lock go: it waits at
    /// its old place in the order.
    @discardableResult
    mutating func parked(_ token: String, by connection: LoadConnection) -> Bool {
        guard let entry = entries[token], entry.connection == connection, entry.stands || entry.stops > 0,
              case .holding = entry.state
        else { return false }
        entries[token]?.state = .waiting
        entries[token]?.extraSince = nil
        if entry.stops == 0, reasons(entry).isEmpty { vacated += 1 }
        return true
    }

    /// A run to stand whose wrapper has not been told yet, its reason gone
    /// meanwhile: it just goes on.
    private mutating func dropUntold(_ token: String) {
        guard let entry = entries[token], entry.stands, !entry.frozen, !entry.isWaiting, reasons(entry).isEmpty
        else { return }
        entries[token]?.goesOn()
    }

    /// The request of `token` could not lock the file it was granted: a run
    /// outside the desk took it in the gap. The grant is taken back and the
    /// request waits again at its old place in the order, which is first:
    /// it was served before everyone who waits now, whose turns the owner's
    /// hand deals among themselves, and a waiter who came back to the queue
    /// meanwhile with an older `since` came during the grace, when nobody was
    /// served.
    @discardableResult
    mutating func missed(_ token: String, by connection: LoadConnection) -> Bool {
        guard var entry = entries[token], entry.connection == connection,
              case .granted = entry.state
        else { return false }
        entry.state = .waiting
        entry.extraSince = nil
        entries[token] = entry
        return true
    }

    /// The waiter of `token` is given no place and stands here no more (task
    /// 543); nil for one that has a place, stands, or is told to stop.
    mutating func turnAway(_ token: String) -> LoadEntry? {
        guard let entry = entries[token], entry.isWaiting, !entry.stands, entry.stops == 0 else { return nil }
        entries[token] = nil
        return entry
    }

    /// The connection closed: its waiters, its grants and its holders go,
    /// and are returned. The holder's file lock goes with its process; one
    /// that outlives its connection is seen as a run outside the desk.
    mutating func leave(_ connection: LoadConnection) -> [LoadEntry] {
        let gone = entries.values.filter { $0.connection == connection }
            .sorted { $0.seq < $1.seq }
        for entry in gone { entries[entry.token] = nil }
        vacated += gone.filter { !$0.isWaiting && $0.stopBy == .yield }.count
        return gone
    }

    /// The owner holds the queue; false if it already was.
    @discardableResult
    mutating func hold() -> Bool {
        defer { held = true }
        return !held
    }

    /// The owner lets the queue go; false if it was not held.
    @discardableResult
    mutating func release() -> Bool {
        defer { held = false }
        return held
    }

    /// The owner asks the run of `token` to stop: TERM the first time, KILL
    /// every time after. A run given a place is stopped, one that stands and
    /// one kept on pause; another waiter or an unknown token is nil. The
    /// place stays the run's until its connection goes: the wrapper waits for
    /// its command, the holder for its owner.
    mutating func stop(_ token: String, by: LoadStopBy = .owner) -> LoadStop? {
        guard var entry = entries[token],
              !entry.isWaiting || entry.stands || entry.keptAt != nil || entry.stops > 0
        else { return nil }
        entry.stopped(by: by)
        entries[token] = entry
        return entry.stops == 1 ? .term : .kill
    }

    /// The waiter [token] of a run being stopped: it is given no place, and
    /// told once.
    mutating func stopWaiting(_ token: String, by: LoadStopBy) -> Bool {
        guard let entry = entries[token], entry.isWaiting, !entry.stands, entry.stops == 0 else { return false }
        entries[token]?.stops = 1
        entries[token]?.stopBy = by
        return true
    }

    /// Which runs of the idle class give their places up, called after
    /// `settle` (task 152): as many as the `default` requests that may go
    /// and wait past the free places, less the places already on their way —
    /// of a run that stands, or is stopped; the ones that came latest first,
    /// losing least. None while the book hands out nothing — held or within
    /// the grace — nor while all of them together would not make room for one:
    /// a place given up would go to nobody.
    ///
    /// A run whose wrapper lets its lock go stands (`stands`) and loses
    /// nothing; returned are only those to be stopped: of an older wrapper,
    /// or standing for `yieldPatience` with its lock still held. One told to
    /// stop for as long and still there is stopped again, KILL.
    mutating func yields(now: Date, freePlaces: [Int], beyond: Set<Int> = []) -> [LoadYield] {
        var out: [LoadYield] = []
        for entry in entries.values.sorted(by: { $0.seq < $1.seq })
        where !entry.yieldKilled && !isBusy(entry) && entry.yieldingSince.map({ now.timeIntervalSince($0) >= yieldPatience }) == true {
            entries[entry.token]?.yieldKilled = true
            entries[entry.token]?.stops += 1
            out.append(LoadYield(token: entry.token, connection: entry.connection, stop: .kill, by: .yield))
        }
        guard mayGrant(now: now) else { return out }
        let waiting = admitted.filter { $0.ask.loadClass == .default }.count
        guard waiting > 0 else { return out }
        func overdue(_ entry: LoadEntry) -> Bool {
            // One that stood and has just been given its place is on its way.
            guard entry.stands, case .holding = entry.state, let since = entry.stoodAt else { return false }
            return now.timeIntervalSince(since) >= yieldPatience
        }
        let onTheirWay = entries.values.filter {
            !$0.isWaiting && ($0.stops > 0 || ($0.stands && !overdue($0)))
        }.count
        let coming = opening(freePlaces: freePlaces, beyond: beyond) + onTheirWay
        let need = waiting - coming
        guard need > 0 else { return out }
        let idle = entries.values
            .filter {
                !$0.isWaiting && $0.ask.loadClass == .idle && $0.stops == 0 && (!$0.stands || overdue($0)) && !isBusy($0)
            }
            .sorted { (placeSince($0), $0.seq) > (placeSince($1), $1.seq) }
        guard coming + idle.count > 0 else { return out }
        for entry in idle.prefix(need) {
            if entry.ask.pauses, !entry.stands {
                // One granted and not locked yet is asked once it is.
                guard case .holding = entry.state else { continue }
                entries[entry.token]?.stands = true
                entries[entry.token]?.stoodAt = now
                continue
            }
            entries[entry.token]?.goesOn()
            entries[entry.token]?.yieldingSince = now
            entries[entry.token]?.stops += 1
            entries[entry.token]?.stopBy = .yield
            out.append(LoadYield(token: entry.token, connection: entry.connection, stop: .term, by: .yield))
        }
        return out
    }

    /// Hands out places to the first waiters, in order, one place each.
    ///
    /// `freePlaces` are the files whose lock was free at the probe; of them,
    /// those the book counts as granted or held are left out (a granted
    /// file looks free until its lock is taken), and so is any number past
    /// `places`. A free file is not yet a place: `beyond` are the files past
    /// the last place that somebody outside the book holds, and each run in
    /// one takes the room of another (`room`). A waiter is given one file at
    /// a time, and only the first in the queue: a place is never handed past
    /// someone ahead who may go. `share` is what a run given a place now is
    /// told; one that stood goes on with its own.
    ///
    /// How many go now is `opening`'s to say. A run beyond the places is given
    /// the first file past them, and one at a time: the machine is no longer
    /// as free as it was measured.
    mutating func settle(
        now: Date, freePlaces: [Int], beyond: Set<Int> = [], share: LoadShare? = nil
    ) -> [LoadGrant] {
        dropExtras(going: places - room(freePlaces: freePlaces, beyond: beyond))
        if !admitted.contains(where: { $0.ask.loadClass == .default }) { vacated = 0 }
        guard mayGrant(now: now) else { return [] }
        let room = room(freePlaces: freePlaces, beyond: beyond)
        let opening = max(0, opening(freePlaces: freePlaces, beyond: beyond))
        let isExtra = opening > 0 && room <= 0
        var share = share
        if isExtra, case .free(let less) = machine { share = less }
        let taken = counted.union(beyond)
        let past = isExtra ? ((places + 1)...(places + extra)).filter { !taken.contains($0) } : []
        var free = (open(freePlaces) + past).prefix(opening)
        var given: [LoadGrant] = []
        for waiter in admitted {
            guard !free.isEmpty else { break }
            let place = free.removeFirst()
            entries[waiter.token]?.state = .granted(place: place, at: now)
            entries[waiter.token]?.share = (waiter.stands ? waiter.share : nil) ?? share
            entries[waiter.token]?.placesThen = places
            entries[waiter.token]?.extraSince = isExtra ? now : nil
            given.append(LoadGrant(token: waiter.token, connection: waiter.connection, place: place))
        }
        vacated = max(0, vacated - given.count)
        if !given.isEmpty, case .free = machine { machine = .usual }
        return given
    }

    /// No more runs are beyond the places than go past their number: with one
    /// gone the first of them is a usual run.
    private mutating func dropExtras(going: Int) {
        let marked = entries.values.filter { $0.extraSince != nil }
            .sorted { ($0.extraSince ?? .distantPast, $0.seq) < ($1.extraSince ?? .distantPast, $1.seq) }
        for entry in marked.dropLast(max(0, going - places)) { entries[entry.token]?.extraSince = nil }
    }

    /// Whether a caller inside the run of `inside` goes in that run's place:
    /// the token holds a place, or stands between two, and the run's root is
    /// among the caller's ancestors. Otherwise the caller stands in the queue like anyone,
    /// whatever token it shows.
    func nests(inside: String, ancestry: [ProcessIdentity]) -> Bool {
        guard let entry = entries[inside], let root = entry.ask.root else { return false }
        if !entry.stands { guard case .holding = entry.state else { return false } }
        return ancestry.contains(root)
    }

    /// A run went in the share of [token]'s.
    mutating func nested(inside token: String) { entries[token]?.nestedInside = true }

    // MARK: - Internals

    /// When the entry was given its place, granted or held.
    private func placeSince(_ entry: LoadEntry) -> Date {
        switch entry.state {
        case .waiting: entry.since
        case .granted(_, let at): at
        case .holding(_, let since): since
        }
    }

    private func heldSince(_ entry: LoadEntry) -> Date? {
        if case .holding(_, let since) = entry.state { return since }
        return nil
    }

    private mutating func takeSeq() -> Int {
        defer { nextSeq += 1 }
        return nextSeq
    }

    /// A token from `newToken` that no request has.
    private func fresh(_ newToken: () -> String) -> String {
        var token = newToken()
        while entries[token] != nil { token = newToken() }
        return token
    }
}
