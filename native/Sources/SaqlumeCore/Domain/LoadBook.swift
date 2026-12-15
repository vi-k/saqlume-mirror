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

    /// `hw.ncpu` and `hw.memsize` (bytes) of this Mac, divided by the places:
    /// half the memory is left to the system and the owner, as the models'
    /// queue does (`model_queue`). Read from the system by the caller, so the
    /// rule holds on any Mac and a test sets the machine by hand.
    static func of(ncpu: Int, memsize: UInt64, places: Int) -> LoadShare {
        let places = max(1, places)
        let memory = memsize / 2 / UInt64(places) / 1_048_576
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
    /// for a run re-registered after a restart (`reclaim`, a waiter's `since`),
    /// which is not asked for its session again.
    var session: String?
    /// The session's name as the window shows it, for the lines a waiter
    /// reads; nil where `session` is.
    var sessionName: String?
    /// The root of the run's process tree: the wrapper's command or the
    /// holder's `owner`. A nested wrapper is let through by it, and the
    /// owner's stop is sent to its tree.
    var root: ProcessIdentity?
    var loadClass: LoadClass
    /// The run of a periodic task whose command the request is of (task
    /// 152): the route finds it among the caller's ancestors.
    var periodic: LoadPeriodic?

    init(
        label: String, command: [String] = [], cwd: String = "", session: String? = nil,
        sessionName: String? = nil, root: ProcessIdentity? = nil, loadClass: LoadClass = .default,
        periodic: LoadPeriodic? = nil
    ) {
        self.label = label
        self.command = command
        self.cwd = cwd
        self.session = session
        self.sessionName = sessionName
        self.root = root
        self.loadClass = loadClass
        self.periodic = periodic
    }
}

/// A periodic task's run, as a request of its command names it.
struct LoadPeriodic: Equatable, Sendable, Codable {
    let project: String
    let number: Int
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
    init(_ why: PeriodicInterruption) {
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
    /// Arrival order among requests of one `since`.
    let seq: Int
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

    /// The place the book counts as this request's, granted or held.
    var place: Int? {
        switch state {
        case .waiting: nil
        case .granted(let place, _), .holding(let place, _): place
        }
    }

    var isWaiting: Bool { state == .waiting }

    /// Queue order: by class, then by first arrival, then by arrival here.
    static func precedes(_ a: LoadEntry, _ b: LoadEntry) -> Bool {
        if a.ask.loadClass.rank != b.ask.loadClass.rank {
            return a.ask.loadClass.rank < b.ask.loadClass.rank
        }
        if a.since != b.since { return a.since < b.since }
        return a.seq < b.seq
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
    /// The number of places: a ratio of runs, as `CHECK_SLOTS` is, so it
    /// holds on any Mac. One run's steps leave much of the machine idle and a
    /// second fills it; a third only splits the cores again.
    static let defaultPlaces = 2
    /// How long after the first sampling cycle a new helper hands out
    /// nothing: the wrappers of the helper before reconnect once a second for
    /// up to a minute, and the first ones are back within a few.
    static let grace: TimeInterval = 10
    /// How long a run giving its place up has before KILL, as the owner's
    /// second press.
    static let yieldPatience: TimeInterval = 30

    let places: Int
    private(set) var entries: [String: LoadEntry] = [:]
    /// The owner's hand: no new places while set, nested runs and holders go
    /// on. The desk keeps it in a file, so a helper rebuilt by an agent does
    /// not set the queue moving behind the owner's back.
    private(set) var held: Bool
    /// When this helper's first sampling cycle ran; nil before it.
    private(set) var firstCycle: Date?
    private var nextSeq = 0

    init(places: Int = LoadBook.defaultPlaces, held: Bool = false) {
        self.places = max(1, places)
        self.held = held
    }

    /// The waiters in the order they are served.
    var queue: [LoadEntry] {
        entries.values.filter(\.isWaiting).sorted(by: LoadEntry.precedes)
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
        return now.timeIntervalSince(firstCycle) >= Self.grace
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
        entries[token] = LoadEntry(
            token: token, connection: connection, ask: ask, since: min(since ?? now, now),
            seq: takeSeq(), state: .waiting)
        return token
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
    /// No grace or hold applies: the file is locked whatever the book says.
    /// A grant of the same file to another request is taken back, that
    /// request waiting again first: its lock would fail.
    mutating func reclaim(
        place: Int, token shown: String, ask: LoadAsk, connection: LoadConnection,
        since: Date? = nil, now: Date, token newToken: () -> String
    ) -> String {
        if let same = entries[shown], same.place == place {
            var moved = same
            moved.connection = connection
            moved.state = .holding(place: place, since: heldSince(same) ?? now)
            entries[shown] = moved
            return shown
        }
        let token = LoadToken.isWellFormed(shown) && entries[shown] == nil ? shown : fresh(newToken)
        for (other, entry) in entries where entry.place == place {
            if case .granted = entry.state { entries[other]?.state = .waiting }
        }
        entries[token] = LoadEntry(
            token: token, connection: connection, ask: ask, since: min(since ?? now, now),
            seq: takeSeq(), state: .holding(place: place, since: now))
        return token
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
        entries[token] = entry
        return true
    }

    /// The request of `token` could not lock the file it was granted: a run
    /// outside the desk took it in the gap. The grant is taken back and the
    /// request waits again at its old place in the order, which is first:
    /// it was served before everyone who waits now, and a waiter who came
    /// back to the queue meanwhile with an older `since` came during the
    /// grace, when nobody was served.
    @discardableResult
    mutating func missed(_ token: String, by connection: LoadConnection) -> Bool {
        guard var entry = entries[token], entry.connection == connection,
              case .granted = entry.state
        else { return false }
        entry.state = .waiting
        entries[token] = entry
        return true
    }

    /// The connection closed: its waiters, its grants and its holders go,
    /// and are returned. The holder's file lock goes with its process; one
    /// that outlives its connection is seen as a run outside the desk.
    mutating func leave(_ connection: LoadConnection) -> [LoadEntry] {
        let gone = entries.values.filter { $0.connection == connection }
            .sorted { $0.seq < $1.seq }
        for entry in gone { entries[entry.token] = nil }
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
    /// every time after. Only a run given a place is stopped; a waiter or an
    /// unknown token is nil. The place stays the run's until its connection
    /// goes: the wrapper waits for its command, the holder for its owner.
    mutating func stop(_ token: String, by: LoadStopBy = .owner) -> LoadStop? {
        guard var entry = entries[token], !entry.isWaiting else { return nil }
        entry.stops += 1
        entry.stopBy = by
        entries[token] = entry
        return entry.stops == 1 ? .term : .kill
    }

    /// Which runs of the idle class give their places up, called after
    /// `settle` (task 152): as many as the `default` requests that wait
    /// past the free places, less those already giving theirs up; the ones
    /// that came latest first, losing least. None while the book hands out
    /// nothing — held or within the grace — since a place given up would go
    /// to nobody. A run giving up for `yieldPatience` and still there is
    /// stopped again, KILL.
    mutating func yields(now: Date, freePlaces: [Int]) -> [LoadYield] {
        var out: [LoadYield] = []
        for entry in entries.values.sorted(by: { $0.seq < $1.seq })
        where !entry.yieldKilled && entry.yieldingSince.map({ now.timeIntervalSince($0) >= Self.yieldPatience }) == true {
            entries[entry.token]?.yieldKilled = true
            entries[entry.token]?.stops += 1
            out.append(LoadYield(token: entry.token, connection: entry.connection, stop: .kill, by: .yield))
        }
        guard mayGrant(now: now) else { return out }
        let taken = counted
        let free = Set(freePlaces).filter { (1...places).contains($0) && !taken.contains($0) }.count
        let waiting = entries.values.filter { $0.isWaiting && $0.ask.loadClass == .default }.count
        let yielding = entries.values.filter { $0.yieldingSince != nil }.count
        let need = max(0, waiting - free) - yielding
        guard need > 0 else { return out }
        let idle = entries.values
            .filter { !$0.isWaiting && $0.ask.loadClass == .idle && $0.yieldingSince == nil }
            .sorted { (placeSince($0), $0.seq) > (placeSince($1), $1.seq) }
        for entry in idle.prefix(need) {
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
    /// `places`. A waiter is given one file at a time, and only the first
    /// in the queue: a place is never handed past someone ahead.
    mutating func settle(now: Date, freePlaces: [Int]) -> [LoadGrant] {
        guard mayGrant(now: now) else { return [] }
        let taken = counted
        var free = Array(Set(freePlaces)).filter { (1...places).contains($0) && !taken.contains($0) }
            .sorted()
        var given: [LoadGrant] = []
        for waiter in queue {
            guard !free.isEmpty else { break }
            let place = free.removeFirst()
            entries[waiter.token]?.state = .granted(place: place, at: now)
            given.append(LoadGrant(token: waiter.token, connection: waiter.connection, place: place))
        }
        return given
    }

    /// Whether a caller inside the run of `inside` goes in that run's place:
    /// the token holds a place and the run's root is among the caller's
    /// ancestors. Otherwise the caller stands in the queue like anyone,
    /// whatever token it shows.
    func nests(inside: String, ancestry: [ProcessIdentity]) -> Bool {
        guard let entry = entries[inside], case .holding = entry.state,
              let root = entry.ask.root
        else { return false }
        return ancestry.contains(root)
    }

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
