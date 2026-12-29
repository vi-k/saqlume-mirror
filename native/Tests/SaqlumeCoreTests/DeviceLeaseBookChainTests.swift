import XCTest

@testable import SaqlumeCore

/// Random chains of the calls `DeviceLeaseDesk` makes on a `DeviceLeaseBook`,
/// with the properties of the lease's TLA+ model (`tool/lease_model/`) checked
/// after every step.
///
/// The model was retold from the code by hand and does not follow the code
/// when it changes; this test does. A step is what the desk does: one call,
/// then `settle` at the same moment. The timer is a bare `settle`, the
/// cycle's turn `look`, `notice` and `settle`; a restart is a book that takes
/// up the records of the last, as `DeviceLeaseDesk.load` builds it.
/// The world around the book is the model's, a little wider: two phones, three
/// processes going through `/clear` one at a time, a process that ended
/// replaced by a new one, time in seconds and a timer that may be late, as
/// after a Mac's sleep. A red run names its seed and the steps that led to it.
///
/// A property here is named after the model's, and one added to either goes
/// to the other: `StoreMatchesBook` alone stays in the model, being the desk's
/// and not the book's. The model's promises to a waiter, which say what comes
/// at last, are checked here as what one step must do: `GoneHolderYields`
/// after the timer or the cycle, `OverdueServesTheWaiter` after the timer.
final class DeviceLeaseBookChainTests: XCTestCase {
    private static let seeds: ClosedRange<UInt64> = 1...300
    private static let stepsPerRun = 300

    /// What the chains must reach, or a property holds for want of a case:
    /// the outcomes of the calls and the premise of every property.
    private static let reached = [
        "take: taken", "take: extended", "take: kept", "take: held", "take: queued",
        "hand over: handing over", "hand over: seized", "hand over: dropped",
        "settle: a claim", "settle: the owner's after a handover",
        "rekey: moved", "rekey: nothing moved", "rekey: both ids in one queue",
        "rekey: the new id waits for the old id's phone",
        "rekey: the new id waits behind the old id's expired lease",
        "restart", "die", "clear",
        "RestartKeepsTheQueue: a queue", "RestartKeepsTheQueue: a dead waiter",
        "UnfoundIsWaitedFor: a free phone", "OnlyTheUnfoundStandDead: a dead waiter",
        "QueueDistinct: a queue of two",
        "NoIdlePhoneWithLiveWaiter: a lease ended with a queue",
        "HandoverOnLease: a handover",
        "HolderNotQueued: a lease with a queue",
        "PlaceOutlastsTheLease: a lease in force with a queue",
        "NoStrandedLease: a lease under an old id",
        "PlaceKeptStep: a watched place",
        "QueueKeepsTheLimit: extended while others wait", "QueueKeepsTheLimit: at the limit",
        "QueueKeepsTheLimit: a claim asked back before a restart",
        "RekeyKeepsNewPlace: a place of the new id",
        "RekeyMovesOldPlace: a place of the old id",
        "a claim", "notice",
        "GoneOnlyDead: a countdown",
        "GoneHolderYields: a gone holder's phone past its grace",
        "OverdueServesTheWaiter: a waiter at an overdue phone",
        "rekey: the countdown carried",
        "GoneHolderYields: a count carried to the new id",
    ]

    func testRandomChainsKeepTheModelsProperties() {
        var counts: [String: Int] = [:]
        for seed in Self.seeds {
            if let failure = Self.run(seed: seed, counts: &counts) {
                return XCTFail(failure)
            }
        }
        let missing = Self.reached.filter { (counts[$0] ?? 0) == 0 }
        XCTAssertEqual(
            missing, [],
            "never reached; reached: \(counts.sorted { $0.key < $1.key })")
    }

    /// One chain: nil if every property held, else what broke and the steps
    /// before it.
    private static func run(seed: UInt64, counts: inout [String: Int]) -> String? {
        var rng = SplitMix64(state: seed)
        var world = ChainWorld()
        var trail: [String] = []
        for index in 0..<stepsPerRun {
            let step = world.randomStep(using: &rng)
            let before = world
            let note = world.apply(step, counts: &counts)
            trail.append("\(index): t+\(Int(before.elapsed)) \(step): \(note)")
            if let broken = world.broken(after: step, from: before, counts: &counts) {
                return """
                    seed \(seed), step \(index): \(broken)
                    \(trail.suffix(25).joined(separator: "\n"))
                    \(world.bookDescription)
                    """
            }
        }
        return nil
    }
}

/// SplitMix64: a seeded generator, so a red chain can be replayed.
private struct SplitMix64: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private enum ChainStep: CustomStringConvertible {
    case take(process: Int, phone: String, term: TimeInterval?, queue: Bool)
    case drop(process: Int, phone: String)
    case ownerTake(String)
    case ownerDrop(String)
    case seize(String)
    case handOver(String, HandoverTarget)
    case timer
    case notice
    case tick(TimeInterval)
    case die(Int)
    case begin(Int)
    case clear(Int)
    case rekey(Int)
    case restart

    var description: String {
        switch self {
        case .take(let process, let phone, let term, let queue):
            let term = term.map { "\(Int($0))" } ?? "default"
            return "take p\(process) \(phone) term \(term)" + (queue ? " queue" : "")
        case .drop(let process, let phone): return "drop p\(process) \(phone)"
        case .ownerTake(let phone): return "owner take \(phone)"
        case .ownerDrop(let phone): return "owner drop \(phone)"
        case .seize(let phone): return "seize \(phone)"
        case .handOver(let phone, let target): return "hand over \(phone) to \(target)"
        case .timer: return "timer"
        case .notice: return "notice"
        case .tick(let seconds): return "tick \(Int(seconds))"
        case .die(let process): return "die p\(process)"
        case .begin(let process): return "begin p\(process)"
        case .clear(let process): return "clear p\(process)"
        case .rekey(let process): return "rekey p\(process)"
        case .restart: return "restart"
        }
    }
}

/// A place of an old id that `/clear` left for `rekey` to move: the model's
/// `watch`. `rekey` and the end of the process end the promise.
private struct WatchedPlace: Equatable {
    let process: Int
    let phone: String
    let holder: LeaseHolder
    let until: Date
}

/// The book and the world the model keeps beside it.
private struct ChainWorld {
    static let phones = ["P1", "P2"]
    static let processes = 3
    /// Ids a process goes through by `/clear`.
    static let idsPerProcess = 4
    static let start = Date(timeIntervalSince1970: 1_000_000)

    var book = DeviceLeaseBook()
    var now = start
    /// A process that ended is replaced by a new one in its slot.
    var generation = Array(repeating: 0, count: processes)
    /// The ids of each process, built once a generation.
    var ids = (0..<processes).map { ChainWorld.ids(of: $0, generation: 0) }
    /// The index of each process's id its hooks name.
    var current = Array(repeating: 0, count: processes)
    /// The index of the id the cycle last saw for each process
    /// (`ClaudeRowConversations`): below `current`, a `rekey` is due. Kept
    /// across a restart, as the store keeps it.
    var known = Array(repeating: 0, count: processes)
    var alive = Array(repeating: true, count: processes)
    var watch: [WatchedPlace] = []
    /// When the helper last started; the first start has nothing to find.
    var startedAt = Date.distantPast
    var unfoundUntil: Date { startedAt.addingTimeInterval(DeviceLeaseBook.goneGrace) }

    var elapsed: TimeInterval { now.timeIntervalSince(Self.start) }

    func id(_ process: Int, _ index: Int) -> LeaseHolder { ids[process][index] }

    static func ids(of process: Int, generation: Int) -> [LeaseHolder] {
        (0..<idsPerProcess).map {
            .session(vendor: .claude, sessionID: "p\(process).\(generation).\($0)")
        }
    }

    func holder(_ process: Int) -> LeaseHolder { id(process, current[process]) }

    /// `LiveHelperDaemon.isLive` as the model has it: the owner, the current id
    /// of a live process, and the id the cycle is still to move from
    /// (`LiveStopSessionRegistry.isGoingOn`).
    var liveHolders: Set<LeaseHolder> {
        var live: Set<LeaseHolder> = [.owner]
        for process in 0..<Self.processes where alive[process] {
            live.insert(id(process, current[process]))
            live.insert(id(process, known[process]))
        }
        return live
    }

    func randomStep(using rng: inout SplitMix64) -> ChainStep {
        let terms: [TimeInterval?] = [nil, 60, 300, 900, 3600, 14400]
        let waits: [TimeInterval?] = [nil, nil, 120, 600, 1800, 7200]
        let ticks: [TimeInterval] = [1, 10, 30, 60, 120, 300, 600, 3600, 14400]
        while true {
            let phone = Self.phones.randomElement(using: &rng)!
            let process = Int.random(in: 0..<Self.processes, using: &rng)
            switch Int.random(in: 0..<100, using: &rng) {
            case 0..<28, 93..<100:
                guard alive[process] else { continue }
                // A session goes on with the phone it had before `/clear`.
                let own = Bool.random(using: &rng) ? phoneHeld(by: process) : nil
                return .take(
                    process: process, phone: own ?? phone,
                    term: terms.randomElement(using: &rng)!, queue: waits.randomElement(using: &rng)! != nil
                )
            case 28..<36:
                guard alive[process] else { continue }
                return .drop(process: process, phone: phone)
            case 36..<39: return .ownerTake(phone)
            case 39..<42: return .ownerDrop(phone)
            case 42..<44: return .seize(phone)
            case 44..<48: return .handOver(phone, Bool.random(using: &rng) ? .owner : .queue)
            case 48..<56: return .timer
            case 56..<71: return .tick(ticks.randomElement(using: &rng)!)
            case 71..<76: return .notice
            case 76..<78:
                guard alive[process] else { continue }
                return .die(process)
            case 78..<80:
                guard !alive[process] else { continue }
                return .begin(process)
            case 80..<86:
                // The cycle moves one change before it sees the next.
                let ready = (0..<Self.processes).filter {
                    alive[$0] && known[$0] == current[$0] && current[$0] < Self.idsPerProcess - 1
                }
                guard let process = ready.randomElement(using: &rng) else { continue }
                return .clear(process)
            case 86..<91:
                let due = (0..<Self.processes).filter { known[$0] < current[$0] }
                guard let process = due.randomElement(using: &rng) else { continue }
                return .rekey(process)
            case 91..<93:
                return .restart
            default:
                continue
            }
        }
    }

    /// Makes the step and says what came of it.
    mutating func apply(_ step: ChainStep, counts: inout [String: Int]) -> String {
        let live = liveHolders
        let isLive: (LeaseHolder) -> Bool = { live.contains($0) }
        switch step {
        case .take(let process, let phone, let term, let queue):
            let who = holder(process)
            let outcome = book.take(
                phone, platform: .android, by: who, for: term, apps: nil, queue: queue, now: now,
                isLive: isLive)
            counts["take: \(Self.kind(outcome))", default: 0] += 1
            return "\(Self.name(who)) \(Self.kind(outcome))" + settle(isLive, counts: &counts)
        case .drop(let process, let phone):
            let who = holder(process)
            let dropped = book.drop(phone, by: who, now: now, isLive: isLive)
            return "\(Self.name(who)) dropped \(dropped == nil ? "nothing" : "it")"
                + settle(isLive, counts: &counts)
        case .ownerTake(let phone):
            let outcome = book.take(
                phone, platform: .android, by: .owner, for: DeviceLeaseBook.defaultTerm,
                apps: nil, queue: false, now: now, isLive: isLive)
            return "owner \(Self.kind(outcome))" + settle(isLive, counts: &counts)
        case .ownerDrop(let phone):
            let dropped = book.drop(phone, by: nil, now: now, isLive: isLive)
            return "owner dropped \(dropped.map { Self.name($0.holder) } ?? "nothing")"
                + settle(isLive, counts: &counts)
        case .seize(let phone):
            _ = book.seize(phone, platform: .android, now: now, isLive: isLive)
            return "the owner's" + settle(isLive, counts: &counts)
        case .handOver(let phone, let target):
            let outcome = book.handOver(
                phone, to: target, grace: DeviceLeaseBook.handoverGrace, now: now,
                isLive: isLive)
            let kind: String
            switch outcome {
            case .handingOver: kind = "handing over"
            case .seized: kind = "seized"
            case .dropped: kind = "dropped"
            case .free: kind = "free"
            }
            counts["hand over: \(kind)", default: 0] += 1
            return kind + settle(isLive, counts: &counts)
        case .timer:
            return "settled" + settle(isLive, counts: &counts)
        case .notice:
            book.look(isLive: isLive)
            book.notice(now: now, isLive: isLive)
            counts["notice", default: 0] += 1
            return "\(book.goneSince.count) gone" + settle(isLive, counts: &counts)
        case .tick(let seconds):
            now = now.addingTimeInterval(seconds)
            return "now t+\(Int(elapsed))"
        case .die(let process):
            alive[process] = false
            watch.removeAll { $0.process == process }
            counts["die", default: 0] += 1
            return "\(Self.name(holder(process))) ended"
        case .begin(let process):
            generation[process] += 1
            ids[process] = Self.ids(of: process, generation: generation[process])
            current[process] = 0
            known[process] = 0
            alive[process] = true
            return "\(Self.name(holder(process))) began"
        case .clear(let process):
            let old = holder(process)
            for (phone, queue) in book.queues {
                guard let place = queue.first(where: { $0.holder == old }) else { continue }
                watch.append(
                    WatchedPlace(process: process, phone: phone, holder: old, until: place.until))
            }
            current[process] += 1
            counts["clear", default: 0] += 1
            return "\(Self.name(old)) goes on as \(Self.name(holder(process)))"
        case .rekey(let process):
            let old = id(process, known[process])
            let new = holder(process)
            countRekey(from: old, to: new, counts: &counts)
            let counted = book.goneSince[old] != nil
            let moved = book.rename(old, to: new, now: now)
            if moved && counted { counts["rekey: the countdown carried", default: 0] += 1 }
            counts[moved ? "rekey: moved" : "rekey: nothing moved", default: 0] += 1
            known[process] = current[process]
            watch.removeAll { $0.holder == old }
            let what = "\(Self.name(old)) to \(Self.name(new))"
            // The old id stays live to the end of the move, its settle included.
            return moved
                ? what + " moved" + settle(isLive, counts: &counts) : what + " nothing moved"
        case .restart:
            let records = book.records
            book = DeviceLeaseBook()
            startedAt = now
            for record in records.values { book.adopt(record, now: now, unfoundUntil: unfoundUntil) }
            counts["restart", default: 0] += 1
            return "restarted" + settle(isLive, counts: &counts)
        }
    }

    /// The property broken after `step`, nil if every one holds.
    func broken(after step: ChainStep, from before: ChainWorld, counts: inout [String: Int])
        -> String?
    {
        let live = liveHolders
        for (phone, queue) in book.queues where queue.count > 1 {
            counts["QueueDistinct: a queue of two", default: 0] += 1
            if Set(queue.map(\.holder)).count != queue.count {
                return "QueueDistinct: one holder stands twice for \(phone)"
            }
        }
        for phone in Self.phones {
            guard let was = before.book.leases[phone], before.book.queues[phone]?.isEmpty == false,
                book.leases[phone]?.holder != was.holder
            else { continue }
            counts["NoIdlePhoneWithLiveWaiter: a lease ended with a queue", default: 0] += 1
        }
        if case .restart = step {
            for (phone, queue) in before.book.queues {
                counts["RestartKeepsTheQueue: a queue", default: 0] += 1
                if queue.contains(where: { !live.contains($0.holder) }) {
                    counts["RestartKeepsTheQueue: a dead waiter", default: 0] += 1
                }
                let kept = book.queues[phone] ?? []
                if kept.map(\.holder) != queue.map(\.holder) || kept.map(\.since) != queue.map(\.since) {
                    return "RestartKeepsTheQueue: the queue for \(phone) is not what it was"
                }
            }
        }
        switch step {
        case .timer, .notice:
            for (phone, queue) in book.queues {
                guard let dead = queue.first(where: { !live.contains($0.holder) }) else { continue }
                counts["OnlyTheUnfoundStandDead: a dead waiter", default: 0] += 1
                if now >= unfoundUntil || !book.unfound.contains(LeaseParty(dead)) {
                    return "OnlyTheUnfoundStandDead: \(Self.name(dead.holder)) waits for \(phone)"
                }
            }
        default:
            break
        }
        for phone in Self.phones where book.leases[phone] == nil {
            // A free phone waits for its first waiter to be found; the end of
            // that wait comes with the settle after it.
            if let first = book.queues[phone]?.first, book.unfound.contains(LeaseParty(first)) {
                counts["UnfoundIsWaitedFor: a free phone", default: 0] += 1
                continue
            }
            if let waiter = book.queues[phone]?.first(where: {
                $0.until > now && live.contains($0.holder)
            }) {
                let who = Self.name(waiter.holder)
                return "NoIdlePhoneWithLiveWaiter: \(phone) is free and \(who) waits"
            }
        }
        for (phone, handover) in book.handovers {
            counts["HandoverOnLease: a handover", default: 0] += 1
            guard let lease = book.leases[phone], lease.holder != .owner,
                lease.until <= handover.until, lease.queuedLimit <= handover.until
            else { return "HandoverOnLease: the handover of \(phone)" }
        }
        for (phone, lease) in book.leases {
            guard let queue = book.queues[phone] else { continue }
            counts["HolderNotQueued: a lease with a queue", default: 0] += 1
            if queue.contains(where: { $0.holder == lease.holder }) {
                return "HolderNotQueued: \(Self.name(lease.holder)) holds \(phone) and waits for it"
            }
        }
        for (phone, lease) in book.leases where lease.until > now {
            guard let queue = book.queues[phone] else { continue }
            counts["PlaceOutlastsTheLease: a lease in force with a queue", default: 0] += 1
            if let short = queue.first(where: { $0.until <= lease.until }) {
                let who = Self.name(short.holder)
                return "PlaceOutlastsTheLease: \(who)'s place for \(phone) ends at "
                    + "t+\(offset(short.until)), the lease at t+\(offset(lease.until))"
            }
        }
        for (phone, lease) in book.leases where lease.until > now {
            for process in 0..<Self.processes where alive[process] {
                guard (0..<current[process]).contains(where: { id(process, $0) == lease.holder })
                else { continue }
                counts["NoStrandedLease: a lease under an old id", default: 0] += 1
                if known[process] == current[process] {
                    let who = Self.name(lease.holder)
                    return "NoStrandedLease: \(phone) stays under \(who), no rekey due"
                }
            }
        }
        for (holder, since) in book.goneSince {
            counts["GoneOnlyDead: a countdown", default: 0] += 1
            let who = Self.name(holder)
            guard book.leases.values.contains(where: { $0.holder == holder }) else {
                return "GoneOnlyDead: \(who) counted gone since t+\(offset(since)), holding nothing"
            }
            if live.contains(holder) { return "GoneOnlyDead: \(who) counted gone, and live" }
        }
        switch step {
        case .timer, .notice:
            for (phone, lease) in before.book.leases where before.pastGrace(lease, at: now) {
                counts["GoneHolderYields: a gone holder's phone past its grace", default: 0] += 1
                if book.leases[phone]?.holder == lease.holder {
                    let who = Self.name(lease.holder)
                    return "GoneHolderYields: \(who) keeps \(phone) past its grace"
                }
            }
        default:
            break
        }
        if case .timer = step {
            for phone in Self.phones {
                guard let lease = before.book.leases[phone], before.book.handovers[phone] == nil
                else { continue }
                let due = before.dueAt(lease, at: now)
                guard due <= now,
                    let first = before.book.queues[phone]?.first(where: {
                        $0.until > due && (live.contains($0.holder) || before.mayCome($0, at: now))
                    }), !before.mayCome(first, at: now)
                else { continue }
                counts["OverdueServesTheWaiter: a waiter at an overdue phone", default: 0] += 1
                if book.leases[phone]?.holder != first.holder {
                    let who = Self.name(first.holder)
                    return "OverdueServesTheWaiter: \(who) waited for \(phone) when it came due"
                }
            }
        }
        if !book.claims.isEmpty { counts["a claim", default: 0] += 1 }
        if let stray = book.claims.first(where: { book.leases[$0] == nil }) {
            return "a claim on \(stray), which nobody holds"
        }
        for place in before.watch where watch.contains(place) {
            guard place.until > before.now,
                before.book.queues[place.phone]?.contains(where: { $0.holder == place.holder })
                    == true
            else { continue }
            counts["PlaceKeptStep: a watched place", default: 0] += 1
            let kept =
                book.queues[place.phone]?.contains { $0.holder == place.holder } == true
                || book.leases[place.phone]?.holder == place.holder
            if !kept {
                return "PlaceKeptStep: \(Self.name(place.holder)) lost its place for \(place.phone)"
            }
        }
        for (phone, was) in before.book.leases
        where was.holder != .owner && (!was.claim || was.furthest != nil) && was.until > before.now {
            guard before.book.queues[phone]?.contains(where: { before.liveHolders.contains($0.holder) }) == true,
                let lease = book.leases[phone], lease.holder == was.holder
            else { continue }
            if was.claim && !lease.claim && before.book.handovers[phone] == nil {
                counts["QueueKeepsTheLimit: a claim asked back before a restart", default: 0] += 1
            }
            if lease.until > was.until {
                counts["QueueKeepsTheLimit: extended while others wait", default: 0] += 1
                if lease.until == lease.queuedLimit { counts["QueueKeepsTheLimit: at the limit", default: 0] += 1 }
            }
            if lease.queuedLimit > was.queuedLimit || lease.until > was.queuedLimit {
                return "QueueKeepsTheLimit: \(Self.name(lease.holder)) can keep \(phone) till "
                    + "t+\(offset(lease.queuedLimit)), before the step till t+\(offset(was.queuedLimit))"
            }
        }
        if case .rekey(let process) = step {
            let old = before.id(process, before.known[process])
            let new = before.holder(process)
            if let since = before.book.goneSince[old],
                before.book.leases.values.contains(where: {
                    $0.holder == old && $0.until > before.now
                }),
                book.leases.values.contains(where: { $0.holder == new })
            {
                counts["GoneHolderYields: a count carried to the new id", default: 0] += 1
                guard let carried = book.goneSince[new], carried <= since else {
                    return "GoneHolderYields: \(Self.name(new)) counts gone anew after the rekey"
                }
            }
            for phone in Self.phones {
                guard before.liveHolders.contains(old),
                    let place = before.book.queues[phone]?.first(where: { $0.holder == old }),
                    place.until > before.now
                else { continue }
                counts["RekeyMovesOldPlace: a place of the old id", default: 0] += 1
                let moved =
                    book.queues[phone]?.contains { $0.holder == new } == true
                    || book.leases[phone].map { $0.holder == new && $0.until > now } == true
                if !moved {
                    return "RekeyMovesOldPlace: \(Self.name(old))'s place for \(phone) is lost"
                }
            }
            for phone in Self.phones {
                guard before.liveHolders.contains(new),
                    let place = before.book.queues[phone]?.first(where: { $0.holder == new }),
                    place.until > before.now
                else { continue }
                counts["RekeyKeepsNewPlace: a place of the new id", default: 0] += 1
                let kept =
                    book.queues[phone]?.contains { $0.holder == new } == true
                    || book.leases[phone].map { $0.holder == new && $0.until > now } == true
                if !kept {
                    return "RekeyKeepsNewPlace: \(Self.name(new)) lost its place for \(phone)"
                }
            }
        }
        return nil
    }

    var bookDescription: String {
        let leases = book.leases.values.sorted { $0.device < $1.device }.map {
            "\($0.device): \(Self.name($0.holder)) till t+\(offset($0.until))"
        }
        let queues = book.queues.keys.sorted().map { phone in
            "\(phone) queue: "
                + (book.queues[phone] ?? []).map {
                    "\(Self.name($0.holder)) till t+\(offset($0.until))"
                }
                .joined(separator: ", ")
        }
        let handovers = book.handovers.sorted { $0.key < $1.key }.map { phone, handover in
            "\(phone) handover to \(handover.to) by t+\(offset(handover.until))"
        }
        let gone = book.goneSince.sorted { $0.value < $1.value }.map { holder, since in
            "\(Self.name(holder)) gone since t+\(offset(since))"
        }
        // Appended a part at a time: Swift 6.1 gives up inferring six arrays
        // joined by `+` in one expression.
        var lines: [String] = ["now t+\(Int(elapsed))"]
        lines += leases
        lines += queues
        lines += handovers
        lines += gone
        lines.append("claims: \(book.claims.sorted())")
        return lines.joined(separator: "\n")
    }

    // MARK: - Internals

    /// Whether `lease`'s holder has been counted gone for `goneGrace` by
    /// `date` and is gone still.
    func pastGrace(_ lease: DeviceLease, at date: Date) -> Bool {
        guard let since = book.goneSince[lease.holder], !liveHolders.contains(lease.holder)
        else { return false }
        return since.addingTimeInterval(DeviceLeaseBook.goneGrace) <= date
    }

    /// Whether `waiter` was not found since the start and is waited for still.
    func mayCome(_ waiter: LeaseWaiter, at date: Date) -> Bool {
        date < unfoundUntil && book.unfound.contains(LeaseParty(waiter))
    }

    /// When `lease`'s phone came due for its queue, as the book has it: the
    /// end of its term, or the end of its gone holder's grace if sooner.
    func dueAt(_ lease: DeviceLease, at date: Date) -> Date {
        guard let since = book.goneSince[lease.holder], !liveHolders.contains(lease.holder)
        else { return lease.until }
        return min(lease.until, since.addingTimeInterval(DeviceLeaseBook.goneGrace))
    }

    /// A phone some id of `process` holds.
    private func phoneHeld(by process: Int) -> String? {
        let ids = Set((0...current[process]).map { id(process, $0) })
        return Self.phones.first { book.leases[$0].map { ids.contains($0.holder) } == true }
    }

    private mutating func settle(_ isLive: (LeaseHolder) -> Bool, counts: inout [String: Int])
        -> String
    {
        let granted = book.settle(now: now, isLive: isLive)
        guard !granted.isEmpty else { return "" }
        for lease in granted {
            let what = lease.holder == .owner ? "the owner's after a handover" : "a claim"
            counts["settle: \(what)", default: 0] += 1
        }
        return "; settled "
            + granted.map { "\($0.device) to \(Self.name($0.holder))" }.joined(separator: ", ")
    }

    private func countRekey(from old: LeaseHolder, to new: LeaseHolder, counts: inout [String: Int])
    {
        for (phone, lease) in book.leases where lease.holder == old {
            guard book.queues[phone]?.contains(where: { $0.holder == new }) == true else {
                continue
            }
            let what =
                lease.until > now
                ? "the new id waits for the old id's phone"
                : "the new id waits behind the old id's expired lease"
            counts["rekey: \(what)", default: 0] += 1
        }
        for queue in book.queues.values
        where queue.contains(where: { $0.holder == old })
            && queue.contains(where: { $0.holder == new })
        {
            counts["rekey: both ids in one queue", default: 0] += 1
        }
    }

    private func offset(_ date: Date) -> Int { Int(date.timeIntervalSince(Self.start)) }

    private static func name(_ holder: LeaseHolder) -> String {
        switch holder {
        case .owner: return "owner"
        case .session(_, let id): return id
        }
    }

    private static func kind(_ outcome: TakeOutcome) -> String {
        switch outcome {
        case .taken: return "taken"
        case .extended: return "extended"
        case .kept: return "kept"
        case .held: return "held"
        case .queued: return "queued"
        }
    }
}
