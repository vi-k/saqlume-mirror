import Foundation

/// A place somebody holds, as one look at the queues finds it (task 552).
struct WatchedPlace: Equatable, Sendable {
    let token: String
    let queue: QueueKey
    /// By the desk's word: a new helper has it from the wrapper.
    let heldSince: Date
    let command: [String]
    let label: String
    /// The session's row, and the Codex thread the wrapper named.
    let session: String?
    let thread: String?
    /// Its tree goes on, nobody told it to stop, and it is no periodic run's.
    let isGoing: Bool
    /// How many would be given a place, were this one free now.
    let waiting: Int
    /// The command of a project's queue waits, inside this place, for a place
    /// of another queue: its session can do nothing about it.
    let waitsInside: Bool
    /// The processor seconds the run would have taken so far on a free machine
    /// (`RunMeter.wanted`); nil when it is not measured.
    let wanted: TimeInterval?
}

/// Which places are held for nothing while others wait (task 552): over half
/// an hour, and a heavy run's only when it asks for next to no processor. It
/// says it to the session and does nothing to the run.
///
/// Pure: the time and the looks come in as arguments. What it knows of a place
/// goes by the place's token, which a wrapper keeps across helpers.
struct PlaceWatch: Equatable, Sendable {
    /// How long a place is held before anybody is told.
    static let patience: TimeInterval = 30 * 60
    /// Over how long a run's asking is averaged.
    static let idleWindow: TimeInterval = 10 * 60
    /// A run asking for no more than this many cores is idle. One thread at
    /// work asks for one on any machine.
    static let idleCores = 0.5
    /// A longer time between two looks is the machine's sleep.
    static let sleepGap: TimeInterval = 60
    /// The desk times a place by its own clock and hears the wrapper's after a
    /// restart, a moment earlier. A later time than this is another hold: the
    /// run stood and took a place again.
    static let clockSlack: TimeInterval = 60
    static let pointEvery: TimeInterval = 30
    /// How long a place nobody shows is remembered: its wrapper may not be
    /// back at a new helper yet.
    static let keptFor: TimeInterval = 24 * 3_600

    /// A note in the session's box: its words, and whose box it is.
    struct Boxed: Codable, Equatable, Sendable {
        let text: String
        let holder: String
        let process: ProcessIdentity?
    }

    /// What became of the words about a place.
    enum Words: Equatable, Sendable {
        case none
        case boxed(Boxed)
        /// The window was asked to type them and has not answered.
        case sending
        /// The session read them, or they may have reached it.
        case said
    }

    /// What outlives the helper, by token.
    struct Saved: Codable, Equatable, Sendable {
        let heldSince: Date
        let excluded: TimeInterval
        let seen: Date
        let boxed: Boxed?
        /// `sending` is among them: words that may have gone are not said again.
        let told: Bool
    }

    private struct Point: Equatable, Sendable {
        let at: Date
        let wanted: TimeInterval
    }

    private struct Record: Equatable, Sendable {
        var heldSince: Date
        /// How much of the hold does not count.
        var excluded: TimeInterval = 0
        var seen: Date
        var words = Words.none
        var points: [Point] = []
    }

    private var records: [String: Record] = [:]
    private var lastLook: Date?

    init(_ saved: [String: Saved] = [:]) {
        records = saved.mapValues {
            Record(
                heldSince: $0.heldSince, excluded: $0.excluded, seen: $0.seen,
                words: $0.told ? .said : $0.boxed.map(Words.boxed) ?? .none)
        }
    }

    var saved: [String: Saved] {
        records.compactMapValues { record in
            guard record.excluded > 0 || record.words != .none else { return nil }
            var boxed: Boxed?
            if case let .boxed(note) = record.words { boxed = note }
            return Saved(
                heldSince: record.heldSince, excluded: record.excluded, seen: record.seen, boxed: boxed,
                told: record.words == .sending || record.words == .said)
        }
    }

    func words(of token: String) -> Words { records[token]?.words ?? .none }

    mutating func set(_ words: Words, of token: String) { records[token]?.words = words }

    var boxed: [String: Boxed] {
        records.compactMapValues {
            guard case let .boxed(note) = $0.words else { return nil }
            return note
        }
    }

    /// One look at every place held now: those held for nothing, told of or
    /// not.
    mutating func look(at places: [WatchedPlace], now: Date) -> [WatchedPlace] {
        let gap = lastLook.map { max(0, now.timeIntervalSince($0)) } ?? 0
        lastLook = now
        var idle: [WatchedPlace] = []
        for place in places {
            var record = records[place.token] ?? Record(heldSince: place.heldSince, seen: now)
            if place.heldSince.timeIntervalSince(record.heldSince) > Self.clockSlack {
                record.heldSince = place.heldSince
                record.excluded = 0
                record.points = []
            }
            if gap > Self.sleepGap || place.waitsInside {
                record.excluded += min(gap, max(0, now.timeIntervalSince(record.heldSince)))
            }
            // The time asleep would thin what the run asked for.
            if gap > Self.sleepGap { record.points = [] }
            record.seen = now
            let asksLittle = Self.asksLittle(&record.points, place, now: now)
            records[place.token] = record
            guard place.isGoing, place.waiting > 0, !place.waitsInside,
                  now.timeIntervalSince(record.heldSince) - record.excluded >= Self.patience,
                  place.queue != .runs || asksLittle
            else { continue }
            idle.append(place)
        }
        // After those held are seen: the machine may have slept for days.
        records = records.filter { now.timeIntervalSince($0.value.seen) < Self.keptFor }
        return idle
    }

    /// Whether the run asked for next to no processor for the whole window. A
    /// run not measured, or not for so long yet, did not.
    private static func asksLittle(_ points: inout [Point], _ place: WatchedPlace, now: Date) -> Bool {
        guard place.isGoing, let wanted = place.wanted else {
            points = []
            return false
        }
        // The run was out of sight for a while, or its meter began anew.
        if let last = points.last,
           now.timeIntervalSince(last.at) > pointEvery + sleepGap || wanted < last.wanted {
            points = []
        }
        if points.last.map({ now.timeIntervalSince($0.at) >= pointEvery }) ?? true {
            points.append(Point(at: now, wanted: wanted))
        }
        guard let first = points.lastIndex(where: { now.timeIntervalSince($0.at) >= idleWindow }) else { return false }
        points.removeFirst(first)
        return (wanted - points[0].wanted) / now.timeIntervalSince(points[0].at) <= idleCores
    }

    /// The places held in `queues`, each with who waits for it. `wanted` is
    /// what the heavy runs asked for, by token.
    static func places(in queues: [QueueKey: LoadWatched], wanted: [String: TimeInterval]) -> [WatchedPlace] {
        let waiting = queues.flatMap { key, queue in queue.waiting.map { (queue: key, entry: $0) } }
        return queues.flatMap { key, queue in
            queue.holders.compactMap { entry in
                guard case let .holding(_, since) = entry.state else { return nil }
                return WatchedPlace(
                    token: entry.token, queue: key, heldSince: since, command: entry.ask.command,
                    label: entry.ask.label, session: entry.ask.session, thread: entry.ask.thread,
                    isGoing: !entry.stands && entry.stops == 0 && entry.ask.routine == nil,
                    waiting: queue.wouldGo,
                    waitsInside: key != .runs && waiting.contains { $0.queue != key && $0.entry.isInside(entry) },
                    wanted: key == .runs ? wanted[entry.token] : nil)
            }
        }
    }
}

extension LoadEntry {
    /// It shows the place's token and is under the place's command.
    fileprivate func isInside(_ holder: LoadEntry) -> Bool {
        guard ask.within.contains(holder.token) else { return false }
        guard let root = holder.ask.root else { return true }
        return ask.ancestry.contains(root) || ask.keeper == root
    }
}

/// A queue as the watch of idle places reads it.
struct LoadWatched: Equatable, Sendable {
    /// Granted or held.
    let holders: [LoadEntry]
    let waiting: [LoadEntry]
    /// How many of them would be given a place, were one more free: none while
    /// the owner holds the queue, or more places are taken than there are.
    let wouldGo: Int
}
