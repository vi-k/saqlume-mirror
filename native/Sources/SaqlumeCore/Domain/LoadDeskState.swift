import Foundation

/// The load desk as the snapshot shows it (R16): who holds the places, who
/// waits, which places runs outside the desk hold, and whether the owner
/// holds the queue. The window (task 151) and MCP (task 149) read it; the
/// tokens are those `stop_load_run` takes.
///
/// With the sampling cycle's measures laid over it (task 150): the cores of
/// this Mac, what each holder's tree uses, and the sessions' heavy runs past
/// the queue. `LoadDesk.state()` has none of them, so `describe_load`, which
/// reads it, says nothing of them.
struct LoadDeskState: Codable, Equatable, Sendable {
    let held: Bool
    let places: Int
    let share: LoadShare
    /// Whether the desk sees the file queue's folder. Without it places are
    /// handed out without files, and runs of the file queue are not counted.
    let files: Bool
    /// The requests granted or holding a place, by place.
    var holders: [LoadDeskHolder]
    /// The queue, in the order it is served.
    var waiting: [LoadDeskWaiter]
    /// The places locked by runs the desk does not count, by place.
    let outside: [LoadTakenPlace]
    /// `hw.ncpu` of this Mac, for «of 14 cores»; nil before a cycle measured.
    var cpus: Int? = nil
    /// The sessions' heavy runs past the queue, the heaviest first. On the
    /// wire they follow the places in `outside`, each with `kind:
    /// "session_run"`: a window of task 151 reads a row without `kind` as a
    /// place and passes by one of a kind it does not know.
    var sessionRuns: [LoadSessionRun] = []
    /// The runs that stand without a place, in the order they came (task
    /// 152). A window that does not know the list shows none of them.
    var standing: [LoadDeskStanding] = []
    /// How many times the owner changed the order of the waiting since this
    /// helper started (`set_load_order`, task 526). The answer to an order says
    /// the count too, and a window knows by it whether this desk is from
    /// before that order or after. Nil from a helper that takes none: a window
    /// draws no buttons for one.
    var orders: Int? = nil
    /// How many runs may go beyond the places while the machine is free (task
    /// 570); nil for none.
    var extra: Int? = nil
    /// A place is free, runs wait, and others keep the machine too busy to
    /// give it.
    var busy: LoadBusy? = nil
}

/// What keeps a free place from the waiters, on the wire (task 570): so many
/// cores of so many are busy beside the runs, or the memory is short. One of a
/// kind this build does not know has none of them.
struct LoadBusy: Codable, Equatable, Sendable {
    var cores: Int? = nil
    var of: Int? = nil
    var memory: Bool? = nil

    init(_ why: MachineRoom.Busy, of ncpu: Int) {
        switch why {
        case .cores(let busy): (cores, of) = (busy, ncpu)
        case .memory: memory = true
        }
    }
}

extension LoadDeskState {
    private enum CodingKeys: String, CodingKey {
        case held, places, share, files, holders, waiting, outside, cpus, standing, orders, extra, busy
    }

    /// One row of `outside`: a place, a session's run, or a row of a kind
    /// this build does not know, which is passed by.
    private enum Outside: Decodable {
        case place(LoadTakenPlace)
        case run(LoadSessionRun)
        case unknown

        private enum Keys: String, CodingKey { case kind }

        init(from decoder: any Decoder) throws {
            switch try decoder.container(keyedBy: Keys.self).decodeIfPresent(String.self, forKey: .kind) {
            case nil: self = .place(try LoadTakenPlace(from: decoder))
            case LoadSessionRun.kind: self = .run(try LoadSessionRun(from: decoder))
            default: self = .unknown
            }
        }
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let outside = try container.decode([Outside].self, forKey: .outside)
        self.init(
            held: try container.decode(Bool.self, forKey: .held),
            places: try container.decode(Int.self, forKey: .places),
            share: try container.decode(LoadShare.self, forKey: .share),
            files: try container.decode(Bool.self, forKey: .files),
            holders: try container.decode([LoadDeskHolder].self, forKey: .holders),
            waiting: try container.decode([LoadDeskWaiter].self, forKey: .waiting),
            outside: outside.compactMap { if case let .place(place) = $0 { place } else { nil } },
            cpus: try container.decodeIfPresent(Int.self, forKey: .cpus),
            sessionRuns: outside.compactMap { if case let .run(run) = $0 { run } else { nil } },
            standing: try container.decodeIfPresent([LoadDeskStanding].self, forKey: .standing) ?? [],
            orders: try container.decodeIfPresent(Int.self, forKey: .orders),
            extra: try container.decodeIfPresent(Int.self, forKey: .extra),
            busy: try container.decodeIfPresent(LoadBusy.self, forKey: .busy))
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(held, forKey: .held)
        try container.encode(places, forKey: .places)
        try container.encodeIfPresent(cpus, forKey: .cpus)
        try container.encode(share, forKey: .share)
        try container.encode(files, forKey: .files)
        try container.encode(holders, forKey: .holders)
        try container.encode(waiting, forKey: .waiting)
        if !standing.isEmpty { try container.encode(standing, forKey: .standing) }
        try container.encodeIfPresent(orders, forKey: .orders)
        try container.encodeIfPresent(extra, forKey: .extra)
        try container.encodeIfPresent(busy, forKey: .busy)
        var rows = container.nestedUnkeyedContainer(forKey: .outside)
        for place in outside { try rows.encode(place) }
        for run in sessionRuns { try rows.encode(run) }
    }
}

extension LoadSessionRun: Codable {
    /// The `kind` of a session's run in `outside`.
    static let kind = "session_run"

    private enum CodingKeys: String, CodingKey {
        case kind, key, session, sessionName, cwd, command, since, noticedAt, cores, why, told
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            key: try container.decode(String.self, forKey: .key),
            session: try container.decodeIfPresent(String.self, forKey: .session),
            sessionName: try container.decodeIfPresent(String.self, forKey: .sessionName),
            cwd: try container.decode(String.self, forKey: .cwd),
            command: try container.decode([String].self, forKey: .command),
            since: try container.decode(Date.self, forKey: .since),
            noticedAt: try container.decode(Date.self, forKey: .noticedAt),
            cores: try container.decode(Double.self, forKey: .cores),
            // A reason a newer helper adds reads as the wrapper's other one.
            why: LoadRunWhy(rawValue: try container.decode(String.self, forKey: .why)) ?? .notQueued,
            told: try container.decode(Bool.self, forKey: .told))
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.kind, forKey: .kind)
        try container.encode(key, forKey: .key)
        try container.encodeIfPresent(session, forKey: .session)
        try container.encodeIfPresent(sessionName, forKey: .sessionName)
        try container.encode(cwd, forKey: .cwd)
        try container.encode(command, forKey: .command)
        try container.encode(since, forKey: .since)
        try container.encode(noticedAt, forKey: .noticedAt)
        try container.encode(cores, forKey: .cores)
        try container.encode(why, forKey: .why)
        try container.encode(told, forKey: .told)
    }
}

/// A request given a place.
struct LoadDeskHolder: Codable, Equatable, Sendable {
    let token: String
    let place: Int
    var session: String?
    let cwd: String
    let label: String
    let command: [String]
    /// When the request first stood in a queue.
    let since: Date
    /// When it said it locked the file; nil while the grant waits for that.
    let heldSince: Date?
    /// Whether the owner asked it to stop.
    let stopping: Bool
    /// The session's name as the window shows it.
    var sessionName: String? = nil
    /// Cores the holder's tree used on average over the last 30 s, the runs
    /// nested in it included (task 150); nil with no measure.
    var cores: Double? = nil
    /// The class when it is not `default` (task 152): nil on the wire else.
    var `class`: LoadClass? = nil
    /// The routine whose run it is.
    var routine: LoadRoutine? = nil
    /// Why it was told to stop, when it was.
    var stoppingBy: LoadStopBy? = nil
    /// The owner may pause it (task 152); nil on the wire else.
    var pausable: Bool? = nil
    /// Its tree stands and its place is on its way to the next.
    var pausing: Bool? = nil
    /// The share it was started with: another than the desk's when the number
    /// of places changed since (task 558). Nil when its wrapper did not say.
    var share: LoadShare? = nil
    /// It was given a place beyond the usual number, the machine being free
    /// (task 570); nil on the wire else.
    var extra: Bool? = nil
    /// In a project's queue on Linux: the command of a session that is not
    /// the owner's (task 544).
    var foreign: Bool? = nil
}

/// A run that stands without a place (task 152): its tree is stopped, its
/// memory kept.
struct LoadDeskStanding: Codable, Equatable, Sendable {
    let token: String
    var session: String?
    let cwd: String
    let label: String
    let command: [String]
    let since: Date
    let stoodAt: Date
    /// Why it stands; empty when it only waits for a place.
    let by: [LoadPauseBy]
    /// Its number in the queue, from 1, when nothing but a place keeps it.
    var position: Int? = nil
    /// Told to stop: it goes on to end.
    var stopping: Bool = false
    var sessionName: String? = nil
    var `class`: LoadClass? = nil
    var routine: LoadRoutine? = nil
    /// The resident memory of its tree as it stopped.
    var memoryMB: Int? = nil

    private enum CodingKeys: String, CodingKey {
        case token, session, cwd, label, command, since, stoodAt, by, position, stopping, sessionName
        case `class`, routine
        case memoryMB = "memoryMb"
    }
}

/// A request in the queue.
struct LoadDeskWaiter: Codable, Equatable, Sendable {
    let token: String
    /// From 1.
    let position: Int
    var session: String?
    let cwd: String
    let label: String
    let command: [String]
    let since: Date
    /// The session's name as the window shows it.
    var sessionName: String? = nil
    /// The class when it is not `default` (task 152).
    var `class`: LoadClass? = nil
    /// The routine whose run it is.
    var routine: LoadRoutine? = nil
    /// It may not go now, though a place be free: those that may stand ahead
    /// of it, and the owner's order does not cross that line (task 526). Nil
    /// on the wire else.
    var passedBy: Bool? = nil
    /// As a holder's.
    var foreign: Bool? = nil
}

/// A place whose file is locked by a run the desk does not count: a perl
/// holder of `scripts/check_queue.sh` (an old copy, hisbible, the owner's
/// terminal) or a wrapper whose connection is gone.
struct LoadTakenPlace: Codable, Equatable, Sendable {
    let place: Int
    /// The first line of the file, which the holder writes when it takes the
    /// lock; nil when the file is empty or cannot be read.
    let label: String?
}
