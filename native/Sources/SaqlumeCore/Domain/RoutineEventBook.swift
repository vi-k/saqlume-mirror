import Foundation

/// The events that wait for their routines and those of the runs going, with
/// what the incidents were at when last looked at (task 383, section 4 of
/// `docs/records/2027-01-02-routine-events-design.md`): `routine-events.json`
/// of the helper, one write for all of it, or a cut between two would lose an
/// event or say it twice. No clock and no disk here: `RoutineDesk` brings the
/// headers and writes what came of them.
struct RoutineEventBook: Codable, Equatable, Sendable {
    /// The events of a run, from before its begin is written till its end is.
    struct Taken: Codable, Equatable, Sendable {
        /// The run they are of: `clean-7`.
        var id: String
        var events: [RoutineEvent]
        /// How many more there were, gone before it began.
        var dropped = 0
        /// The chain of runs before this one, for a begin taken back.
        var streakBefore = 0
    }

    struct Notes: Codable, Equatable, Sendable {
        /// The rule they wait under, as the header writes it.
        var rule: String
        var waiting: [RoutineEvent] = []
        /// How many older ones went for the newer.
        var dropped = 0
        var run: Taken? = nil
        /// How many runs in a row began by something of the one before.
        var streak = 0

        var isEmpty: Bool { waiting.isEmpty && dropped == 0 && run == nil && streak == 0 }
    }

    /// The most that wait for one routine; the oldest go first.
    static let most = 200

    var version = 1
    var incidents = RuleMemory()
    /// By project, then by the routine's key.
    private(set) var routines: [String: [String: Notes]] = [:]

    subscript(project: String, key: RoutineKey) -> Notes? {
        get { routines[project]?[key.value] }
        set {
            routines[project, default: [:]][key.value] = newValue.flatMap { $0.isEmpty ? nil : $0 }
            if routines[project]?.isEmpty == true { routines[project] = nil }
        }
    }

    /// [event] waits for routine [key], whose rule is [rule].
    mutating func hear(_ event: RoutineEvent, project: String, key: RoutineKey, rule: String) {
        var notes = self[project, key] ?? Notes(rule: rule)
        notes.add([event])
        self[project, key] = notes
    }

    /// Run [id] takes what waits, and the events of a try before it. Before
    /// its begin is written: what comes from now on waits for the next one.
    /// [streak] is the chain with this run, nil for one that leaves it.
    mutating func take(project: String, key: RoutineKey, run id: String, streak: Int?) {
        guard var notes = self[project, key] else { return }
        var taken = notes.run ?? Taken(id: id, events: [], streakBefore: notes.streak)
        if taken.id != id { taken.streakBefore = notes.streak }
        taken.id = id
        taken.events += notes.waiting
        taken.dropped += notes.dropped
        notes.waiting = []
        notes.dropped = 0
        notes.run = taken.events.isEmpty ? nil : taken
        if let streak { notes.streak = streak }
        self[project, key] = notes
    }

    /// The begin of run [id] was not written: its events wait again, before
    /// those that came meanwhile.
    mutating func giveBack(project: String, key: RoutineKey, run id: String) {
        guard var notes = self[project, key], let taken = notes.run, taken.id == id else { return }
        notes.streak = taken.streakBefore
        notes.giveBack()
        self[project, key] = notes
    }

    /// Holds what is kept for routine [key] against its header and history as
    /// they are now: after each change, and after a helper that fell between
    /// two writes, by the same table.
    mutating func settle(project: String, key: RoutineKey, _ header: Header) {
        guard var notes = self[project, key] else { return }
        if var taken = notes.run, header.run != taken.id {
            if header.isInterrupted(taken.id), let next = header.run {
                taken.id = next
                notes.run = taken
            } else if header.run == nil, header.hasAttempt {
                // For the second try.
            } else if header.ended.contains(taken.id) {
                notes.run = nil
            } else {
                notes.giveBack()
            }
        }
        if !header.listens || header.rule != notes.rule {
            notes.waiting = []
            notes.dropped = 0
            notes.streak = 0
            notes.rule = header.rule ?? ""
        }
        self[project, key] = notes
    }

    /// Nothing is kept for the routines of [project] but those of [keys].
    mutating func keep(_ keys: Set<RoutineKey>, of project: String) {
        guard let notes = routines[project] else { return }
        let left = notes.filter { key, _ in RoutineKey(key).map(keys.contains) ?? false }
        routines[project] = left.isEmpty ? nil : left
    }

    /// What of a routine's header and history the events are held against.
    struct Header: Equatable, Sendable {
        /// The rule as the header writes it.
        var rule: String?
        /// Open, on events, and its command allowed: what happens is for it.
        var listens: Bool
        /// The run going.
        var run: String?
        var hasAttempt = false
        /// The ids of the runs in its history, oldest first, without those
        /// missed.
        var ended: [String] = []

        /// Whether run [id] was interrupted and the one going is its next.
        func isInterrupted(_ id: String) -> Bool { run != nil && ended.last == id }
    }
}

extension RoutineEventBook.Notes {
    fileprivate mutating func add(_ events: [RoutineEvent]) {
        waiting += events
        let over = waiting.count - RoutineEventBook.most
        guard over > 0 else { return }
        waiting.removeFirst(over)
        dropped += over
    }

    fileprivate mutating func giveBack() {
        guard let taken = run else { return }
        let came = waiting
        run = nil
        waiting = []
        dropped += taken.dropped
        add(taken.events + came)
    }
}

/// The file the book is kept in, read once and written whole. A write that
/// fails — the disk is full — leaves the book in memory for the next one.
final class RoutineEventFile {
    private let url: URL?
    var book: RoutineEventBook {
        didSet { isSaved = isSaved && book == oldValue }
    }
    private var isSaved = true

    /// [url] nil keeps it in memory alone.
    init(url: URL?) {
        self.url = url
        book = url.flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode(RoutineEventBook.self, from: $0) } ?? RoutineEventBook()
    }

    /// Writes the book if it changed since it was last written.
    func save() {
        guard !isSaved else { return }
        guard let url else {
            isSaved = true
            return
        }
        guard let data = try? JSONEncoder().encode(book), (try? data.write(to: url, options: [.atomic])) != nil
        else { return }
        isSaved = true
        // Names of programs, folders and sessions are in it.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
