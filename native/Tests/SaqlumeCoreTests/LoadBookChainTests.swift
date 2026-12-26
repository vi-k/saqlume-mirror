import XCTest

@testable import SaqlumeCore

/// Random chains of what `LoadDesk` does to a `LoadBook`, in a world of three
/// place files, of which the owner makes one, two or three places, wrappers and runs outside the desk, with the book's promises
/// checked after every step.
///
/// The desk settles after every call, looking at the files it does not count
/// first; so does a step here. The world is wider than the desk's view: a
/// perl holder takes a free file whenever it likes, the gap between a grant
/// and the wrapper's lock included, and a helper restart is a new book with
/// the old one's hold flag and turns and nothing else, after which the
/// wrappers come back one by one: those holding a file (or locked but not yet confirmed)
/// with `reclaim` and their token, the rest with their `since`. A red run
/// names its seed and the steps that led to it.
///
/// No TLA+ model stands behind the book (the design, «Отвергнутые
/// варианты»): the kernel keeps the number of runs by its locks, and the
/// book answers only for order and liveness, which these chains check.
final class LoadBookChainTests: XCTestCase {
    private static let seeds: ClosedRange<UInt64> = 1...300
    private static let stepsPerRun = 300

    /// What the chains must reach, or a property holds for want of a case.
    private static let reached = [
        "arrive", "grant", "locked", "missed", "perl in the gap",
        "finish", "die waiting", "die granted", "die holding",
        "restart", "restart in the gap", "reclaim", "requeue",
        "held: a waiter and a free file", "grace: a waiter and a free file",
        "two grants in one settle", "stop: term", "stop: kill",
        "a waiter while every file is taken", "outside holds a file",
        "idle granted", "yield: term", "yield: kill",
        "stands by hand", "stands for another", "parked", "goes on", "passed by", "stop a standing run",
        "parked again after a restart", "another idle run stands", "a lock kept past the patience",
        "ordered", "ordered, then a restart",
        "more places", "fewer places", "more go than there are places", "a free file and no place",
        "idle runs stay, for they would not make room",
    ]

    func testRandomChainsKeepTheBooksPromises() {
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

    private static func run(seed: UInt64, counts: inout [String: Int]) -> String? {
        var rng = ChainRandom(state: seed)
        var world = LoadWorld()
        world.calm = seed % 2 == 0
        var trail: [String] = []
        for index in 0..<stepsPerRun {
            var step = world.randomStep(using: &rng)
            // Every second chain is calm: a restart, a hold, a stop or a run
            // outside is rare in it, and the runs get as far as their pauses. A
            // restart or a stop under a standing run is what such a chain is for.
            let keeps = switch step {
            case .restart, .stop: world.someoneStands ? 2 : 20
            case .finish: 2
            default: 20
            }
            if world.calm, step.isTrouble, Int.random(in: 0..<keeps, using: &rng) > 0 { step = .wait(6) }
            let note = world.apply(step, counts: &counts)
            trail.append("\(index): t+\(Int(world.elapsed)) \(step): \(note)")
            if let broken = world.broken ?? world.invariantBroken() {
                return """
                    seed \(seed), step \(index): \(broken)
                    \(trail.suffix(25).joined(separator: "\n"))
                    """
            }
        }
        return nil
    }
}

private struct ChainRandom: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private enum LoadChainStep: CustomStringConvertible {
    case arrive
    case lock(Int)
    case confirm(Int)
    case perlTakes(Int)
    case perlLets(Int)
    case finish(Int)
    case die(Int)
    case poll
    case cycle
    case wait(TimeInterval)
    case hold
    case release
    case stop(Int)
    case restart
    case reconnect(Int)
    case pause(Int)
    case resume(Int)
    case park(Int)
    case order([Int])
    case places(Int)

    var isTrouble: Bool {
        switch self {
        case .restart, .hold, .perlTakes, .die, .finish, .stop: true
        default: false
        }
    }

    var description: String {
        switch self {
        case .arrive: "arrive"
        case .lock(let c): "client \(c) locks"
        case .confirm(let c): "client \(c) confirms"
        case .perlTakes(let p): "perl takes \(p)"
        case .perlLets(let p): "perl lets \(p) go"
        case .finish(let c): "client \(c) finishes"
        case .die(let c): "client \(c) dies"
        case .poll: "poll"
        case .cycle: "cycle"
        case .wait(let s): "wait \(Int(s)) s"
        case .hold: "hold"
        case .release: "release"
        case .stop(let c): "stop client \(c)"
        case .restart: "restart"
        case .reconnect(let c): "client \(c) reconnects"
        case .pause(let c): "pause client \(c)"
        case .resume(let c): "client \(c) may go on"
        case .park(let c): "client \(c) lets its lock go"
        case .order(let ids): "order \(ids)"
        case .places(let n): "\(n) places"
        }
    }
}

/// A wrapper as it sees itself.
private struct LoadClient {
    enum Phase: Equatable {
        case waiting
        case granted(Int)
        /// Locked the file, not yet said so.
        case gap(Int)
        case holding(Int)

        var lockedPlace: Int? {
            switch self {
            case .gap(let place), .holding(let place): place
            case .waiting, .granted: nil
            }
        }
    }

    let id: Int
    var connection: LoadConnection?
    var token: String
    let since: Date
    var phase: Phase
    /// Its command was started: from then it runs, or stands.
    var started = false
    /// The last reason its wrapper heard, which it brings to a new helper.
    var heard = LoadPauseBy.yield
    /// The wrapper was told to let its lock go.
    var told = false
}

private final class ChainTokens {
    private var issued = 0

    func next() -> String {
        issued += 1
        return String(format: "%032x", issued)
    }
}

private enum Locker: Equatable {
    case client(Int)
    case perl
}

private struct LoadWorld {
    static let files = 3
    var places = 2
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    var now: Date
    var book = LoadBook(places: 2)
    var clients: [Int: LoadClient] = [:]
    var locks: [Int: Locker] = [:]
    var nextClient = 1
    var nextConnection: UInt64 = 1
    /// The first cycle of the current book's helper, kept by the world and
    /// not read from the book: the grace is judged on the book, not by it.
    var firstCycle: Date?
    /// The owner's hand as the world gave it, carried over a restart.
    var held = false
    /// Shared by every book of the chain, as the random source is: tokens
    /// of two helpers never meet.
    let tokens = ChainTokens()
    /// The clients in the order the owner means them to stand, whatever
    /// helper there is: as they came, and as they were dealt after.
    var line: [Int] = []
    /// What a step found broken on the way, before the invariants.
    var broken: String?

    init() { now = start }

    var elapsed: TimeInterval { now.timeIntervalSince(start) }

    /// The files whose lock is free, and of them those of a place.
    var unlockedFiles: [Int] { (1...Self.files).filter { locks[$0] == nil } }
    var unlocked: [Int] { unlockedFiles.filter { $0 <= places } }

    /// The files past the last place that the desk does not count and sees
    /// taken.
    var beyond: Set<Int> { Set(locks.keys.filter { $0 > places }).subtracting(book.counted) }

    /// How many places may be handed out, counted by the world: the runs that
    /// have a file or were told one, in the desk's queue or outside it.
    var room: Int { places - Set(locks.keys).union(book.counted).count }

    /// Every second run of such a world is one that can stand.
    var calm = false

    /// A run that began and has no place now.
    var someoneStands: Bool { clients.values.contains { $0.started && $0.phase == .waiting } }

    func randomStep(using rng: inout ChainRandom) -> LoadChainStep {
        let ids = clients.keys.sorted()
        func pick(_ filter: (LoadClient) -> Bool) -> Int? {
            ids.filter { filter(clients[$0]!) }.randomElement(using: &rng)
        }
        func stands(_ client: LoadClient) -> Bool { book.entries[client.token]?.stands == true }
        switch Int.random(in: 0..<129, using: &rng) {
        case 0..<14: return clients.count < 6 ? .arrive : .poll
        case 14..<26:
            return pick { if case .granted = $0.phase, $0.connection != nil { true } else { false } }
                .map(LoadChainStep.lock) ?? .poll
        case 26..<34:
            return pick { if case .gap = $0.phase, $0.connection != nil { true } else { false } }
                .map(LoadChainStep.confirm) ?? .poll
        case 34..<41:
            // Perl favours a granted file: the gap is what is under test.
            // By the client's number: a seed must lead to the same chain.
            let granted = ids.compactMap { id -> Int? in
                if case .granted(let p) = clients[id]!.phase { p } else { nil }
            }.filter { locks[$0] == nil }
            let place = granted.randomElement(using: &rng)
                ?? unlockedFiles.randomElement(using: &rng)
            return place.map(LoadChainStep.perlTakes) ?? .poll
        case 41..<46:
            return locks.filter { $0.value == .perl }.keys.sorted().randomElement(using: &rng)
                .map(LoadChainStep.perlLets) ?? .poll
        case 46..<54:
            return pick { $0.phase.lockedPlace != nil }.map(LoadChainStep.finish) ?? .poll
        case 54..<59:
            return ids.randomElement(using: &rng).map(LoadChainStep.die) ?? .poll
        case 59..<66: return .poll
        case 66..<71: return .cycle
        case 71..<80: return .wait(TimeInterval(Int.random(in: 1...6, using: &rng)))
        case 80..<83: return .hold
        case 83..<87: return .release
        case 87..<90:
            return pick { $0.connection != nil && ($0.phase != .waiting || stands($0)) }.map(LoadChainStep.stop) ?? .poll
        case 90..<93: return .restart
        case 100..<105:
            return pick { $0.connection != nil && book.entries[$0.token]?.canPause == true && !stands($0) }
                .map(LoadChainStep.pause) ?? .poll
        case 105..<110:
            return pick { $0.connection != nil && stands($0) }.map(LoadChainStep.resume) ?? .poll
        case 110..<118:
            return pick { $0.connection != nil && $0.told && $0.phase.lockedPlace != nil }
                .map(LoadChainStep.park) ?? .poll
        case 118..<126:
            return .order(ids.filter { clients[$0]!.phase == .waiting }.shuffled(using: &rng))
        case 126..<129:
            return .places(Int.random(in: 1...Self.files, using: &rng))
        default:
            return pick { $0.connection == nil }.map(LoadChainStep.reconnect) ?? .poll
        }
    }

    mutating func apply(_ step: LoadChainStep, counts: inout [String: Int]) -> String {
        switch step {
        case .arrive:
            let id = nextClient
            nextClient += 1
            // No two come in one moment: of such a new helper takes whoever is
            // back first, and the line would not say who that was.
            now = now.addingTimeInterval(0.001)
            let connection = takeConnection()
            let token = book.arrive(ask(id), connection: connection, now: now, token: tokens.next)
            clients[id] = LoadClient(
                id: id, connection: connection, token: token, since: now, phase: .waiting)
            line.append(id)
            counts["arrive", default: 0] += 1
            return settle(counts: &counts)

        case .lock(let id):
            guard var client = clients[id], case .granted(let place) = client.phase,
                  let connection = client.connection
            else { return "nothing" }
            if locks[place] == nil {
                locks[place] = .client(id)
                client.phase = .gap(place)
                clients[id] = client
                return "locked \(place)"
            }
            if !book.missed(client.token, by: connection) {
                broken = "missed refused for a grant"
            }
            client.phase = .waiting
            clients[id] = client
            counts["missed", default: 0] += 1
            return "missed \(place); " + settle(counts: &counts)

        case .confirm(let id):
            guard var client = clients[id], case .gap(let place) = client.phase,
                  let connection = client.connection
            else { return "nothing" }
            if !book.locked(client.token, by: connection, now: now) {
                broken = "locked refused for a grant"
            }
            client.phase = .holding(place)
            if client.started { counts["goes on", default: 0] += 1 }
            client.started = true
            client.told = false
            clients[id] = client
            counts["locked", default: 0] += 1
            return settle(counts: &counts)

        case .perlTakes(let place):
            guard locks[place] == nil else { return "taken" }
            locks[place] = .perl
            if clients.values.contains(where: { $0.phase == .granted(place) }) {
                counts["perl in the gap", default: 0] += 1
            }
            return "perl holds \(place)"

        case .perlLets(let place):
            if locks[place] == .perl { locks[place] = nil }
            return "free \(place)"

        case .finish(let id):
            guard let client = clients[id] else { return "nothing" }
            counts["finish", default: 0] += 1
            return end(client, counts: &counts)

        case .die(let id):
            guard let client = clients[id] else { return "nothing" }
            switch client.phase {
            case .waiting: counts["die waiting", default: 0] += 1
            case .granted: counts["die granted", default: 0] += 1
            case .gap, .holding: counts["die holding", default: 0] += 1
            }
            return end(client, counts: &counts)

        case .poll:
            return settle(counts: &counts)

        case .cycle:
            book.cycled(now: now)
            _ = book.forgetTurns(butOf: Set(clients.keys.map(Self.keeper)))
            if firstCycle == nil { firstCycle = now }
            return settle(counts: &counts)

        case .wait(let seconds):
            now = now.addingTimeInterval(seconds)
            return "now t+\(Int(elapsed))"

        case .hold:
            book.hold()
            held = true
            return settle(counts: &counts)

        case .release:
            book.release()
            held = false
            return settle(counts: &counts)

        case .stop(let id):
            guard let client = clients[id] else { return "nothing" }
            let before = book.entries[client.token]?.stops ?? 0
            switch book.stop(client.token) {
            case .term?:
                if before != 0 { broken = "term after a stop" }
                counts["stop: term", default: 0] += 1
                if client.started, client.phase.lockedPlace == nil {
                    counts["stop a standing run", default: 0] += 1
                }
                // A newer wrapper told before its command began ends at once.
                if !client.started, client.phase.lockedPlace == nil, id % 2 == 0 {
                    return "term; " + end(client, counts: &counts)
                }
                return "term"
            case .kill?:
                if before == 0 { broken = "kill at the first stop" }
                counts["stop: kill", default: 0] += 1
                return "kill"
            case nil:
                broken = "a run given a place was not stopped"
                return "nil"
            }

        case .restart:
            book = LoadBook(places: places, held: held, turns: book.turns)
            if !book.turns.isEmpty { counts["ordered, then a restart", default: 0] += 1 }
            firstCycle = nil
            for id in clients.keys {
                clients[id]?.connection = nil
                if case .granted = clients[id]!.phase { clients[id]?.phase = .waiting }
                if case .gap = clients[id]!.phase { counts["restart in the gap", default: 0] += 1 }
            }
            counts["restart", default: 0] += 1
            return "new book"

        case .pause(let id):
            guard let client = clients[id] else { return "nothing" }
            let stops = book.entries[client.token]?.stops ?? 0
            if !book.pause(client.token, true), stops == 0 { broken = "a run that can stand was not paused" }
            return settle(counts: &counts)

        case .resume(let id):
            guard let client = clients[id] else { return "nothing" }
            book.pause(client.token, false)
            return settle(counts: &counts)

        case .park(let id):
            guard var client = clients[id], let place = client.phase.lockedPlace, let connection = client.connection
            else { return "nothing" }
            if !book.parked(client.token, by: connection) { broken = "a lock let go was not heard of" }
            locks[place] = nil
            client.phase = .waiting
            client.told = false
            clients[id] = client
            counts["parked", default: 0] += 1
            return settle(counts: &counts)

        case .order(let ids):
            // The groups by the book's own word of who may go; the order in
            // each is the world's to keep.
            let mayGo = Set(book.admitted.map(\.token))
            let moving = ids.compactMap { clients[$0] }.filter {
                $0.connection != nil && book.entries[$0.token].map { $0.stoodAt == nil && $0.keptAt == nil } == true
            }
            let ordered = book.order(ids.compactMap { clients[$0]?.token })
            for group in Dictionary(
                grouping: moving, by: { "\(mayGo.contains($0.token)) \(ask($0.id).loadClass)" }).values {
                let spots = group.map { line.firstIndex(of: $0.id)! }.sorted()
                for (spot, client) in zip(spots, group) { line[spot] = client.id }
            }
            guard ordered else { return "as it was" }
            counts["ordered", default: 0] += 1
            return settle(counts: &counts)

        case .places(let number):
            let changed = book.setPlaces(number)
            if changed != (number != places) { broken = "\(number) places after \(places) are news: \(changed)" }
            if changed { counts[number > places ? "more places" : "fewer places", default: 0] += 1 }
            places = number
            return settle(counts: &counts)

        case .reconnect(let id):
            guard var client = clients[id], client.connection == nil else { return "nothing" }
            let connection = takeConnection()
            client.connection = connection
            if let place = client.phase.lockedPlace {
                let token = book.reclaim(
                    place: place, token: client.token, ask: ask(id), connection: connection,
                    since: client.since, now: now, token: tokens.next)
                if token != client.token { broken = "reclaim did not keep a free well-formed token" }
                client.token = token
                client.phase = .holding(place)
                client.started = true
                client.told = false
                counts["reclaim", default: 0] += 1
            } else if client.started {
                let token = book.park(
                    token: client.token, ask: ask(id), connection: connection, by: client.heard,
                    since: client.since, stoodAt: now, now: now, token: tokens.next)
                if token != client.token { broken = "park did not keep a free well-formed token" }
                client.phase = .waiting
                counts["parked again after a restart", default: 0] += 1
            } else {
                client.token = book.arrive(
                    ask(id), connection: connection, since: client.since, now: now,
                    token: tokens.next)
                counts["requeue", default: 0] += 1
            }
            clients[id] = client
            return settle(counts: &counts)
        }
    }

    private mutating func takeConnection() -> LoadConnection {
        defer { nextConnection += 1 }
        return LoadConnection(nextConnection)
    }

    /// Every third client is a run of the idle class (task 152), every
    /// second of them with a wrapper that lets its lock go.
    private func ask(_ id: Int) -> LoadAsk {
        LoadAsk(
            label: "client \(id)", command: ["check"], cwd: "/w/\(id)", session: "s\(id)",
            loadClass: id % (calm ? 2 : 3) == 0 ? .idle : .default, pauses: id % 2 == 0, keeper: Self.keeper(id))
    }

    private static func keeper(_ id: Int) -> ProcessIdentity {
        ProcessIdentity(pid: Int32(id), startTime: 1, uid: 501)
    }

    /// The waiting of one group stand as the owner means them to.
    private func lineBroken() -> String? {
        let ids = Dictionary(clients.values.map { ($0.token, $0.id) }, uniquingKeysWith: { first, _ in first })
        let mayGo = Set(book.admitted.map(\.token))
        for loadClass in LoadClass.allCases {
            for free in [true, false] {
                let group = book.queue.filter {
                    $0.ask.loadClass == loadClass && mayGo.contains($0.token) == free && ids[$0.token] != nil
                }
                for (ahead, behind) in zip(group, group.dropFirst()) {
                    let (a, b) = (ids[ahead.token]!, ids[behind.token]!)
                    if line.firstIndex(of: a)! > line.firstIndex(of: b)! {
                        return "client \(a) stands ahead of \(b), the owner's line is \(line)"
                    }
                }
            }
        }
        return nil
    }

    /// A wrapper ends: its lock goes with its process, its connection closes.
    private mutating func end(_ client: LoadClient, counts: inout [String: Int]) -> String {
        if let place = client.phase.lockedPlace, locks[place] == .client(client.id) {
            locks[place] = nil
        }
        clients[client.id] = nil
        line.removeAll { $0 == client.id }
        if let connection = client.connection {
            _ = book.leave(connection)
            if book.entries.values.contains(where: { $0.connection == connection }) {
                broken = "the connection left and still holds something"
            }
        }
        return settle(counts: &counts)
    }

    /// The desk's turn after a call: look at the files the book does not
    /// count, settle, and check what the settle did.
    private mutating func settle(counts: inout [String: Int]) -> String {
        let counted = book.counted
        let free = unlocked.filter { !counted.contains($0) }
        let queue = book.admitted
        if queue.count < book.queue.count { counts["passed by", default: 0] += 1 }
        let standing = book.entries.values.contains { $0.stands }
        if standing, book.queue.contains(where: {
            !$0.stands && $0.stops == 0 && $0.ask.loadClass == .idle && !queue.contains($0)
        }) { counts["another idle run stands", default: 0] += 1 }
        let mayGrant = !held && firstCycle.map { now.timeIntervalSince($0) >= LoadBook.grace } == true
        let roomBefore = room
        if roomBefore < 0 { counts["more go than there are places", default: 0] += 1 }
        if roomBefore <= 0, !free.isEmpty, !queue.isEmpty, mayGrant { counts["a free file and no place", default: 0] += 1 }
        if book.room(freePlaces: free, beyond: beyond) != roomBefore {
            broken = "the book counts room \(book.room(freePlaces: free, beyond: beyond)), there is \(roomBefore)"
        }
        let given = book.settle(now: now, freePlaces: free, beyond: beyond)

        if locks.values.contains(.perl) { counts["outside holds a file", default: 0] += 1 }
        if !queue.isEmpty && !free.isEmpty {
            if held { counts["held: a waiter and a free file", default: 0] += 1 }
            else if !mayGrant { counts["grace: a waiter and a free file", default: 0] += 1 }
        }
        if !mayGrant && !given.isEmpty {
            broken = held ? "a grant while held" : "a grant within the grace"
        }
        // Capacity: a grant goes only to a file free and uncounted at the probe.
        for grant in given where !free.contains(grant.place) || counted.contains(grant.place) {
            broken = "place \(grant.place) granted, not free at the probe"
        }
        if given.count > max(0, roomBefore) { broken = "\(given.count) places granted with room for \(roomBefore)" }
        // Order: the first waiters, each its own place, places from the lowest.
        let expected = Array(queue.prefix(given.count)).map(\.token)
        if given.map(\.token) != expected { broken = "granted out of order: \(given) for \(expected)" }
        if given.map(\.place) != Array(free.sorted().prefix(given.count)) {
            broken = "granted places \(given.map(\.place)) of \(free)"
        }
        // Liveness: a waiter left with a place free only while held or in grace.
        if mayGrant {
            let left = free.filter { !book.counted.contains($0) }
            if !book.admitted.isEmpty && !left.isEmpty && room > 0 { broken = "a waiter and free file \(left) left" }
        }
        if given.count > 1 { counts["two grants in one settle", default: 0] += 1 }
        // The idle class: granted only with no default request left waiting.
        if given.contains(where: { book.entries[$0.token]?.ask.loadClass == .idle }) {
            counts["idle granted", default: 0] += 1
            if book.admitted.contains(where: { $0.ask.loadClass == .default }) {
                broken = "an idle run granted a place while a default one waits"
            }
        }
        if !book.stand(now: now).isEmpty { counts["stands by hand", default: 0] += 1 }
        let before = Set(book.entries.values.filter(\.stands).map(\.token))
        let yielded = book.yields(
            now: now, freePlaces: unlocked.filter { !book.counted.contains($0) }, beyond: beyond)
        if mayGrant, hopeless { counts["idle runs stay, for they would not make room", default: 0] += 1 }
        if hopeless, yielded.contains(where: { $0.stop == .term })
            || book.entries.values.contains(where: { $0.stands && !before.contains($0.token) }) {
            broken = "an idle run gives its place up and nobody gets one"
        }
        for one in yielded {
            guard book.entries[one.token]?.ask.loadClass == .idle else {
                broken = "a default run told to give its place up"
                continue
            }
            counts[one.stop == .kill ? "yield: kill" : "yield: term", default: 0] += 1
            if one.stop == .term, before.contains(one.token) {
                counts["a lock kept past the patience", default: 0] += 1
            }
        }
        // The helper stops the tree at once and tells the wrapper.
        for entry in book.entries.values where entry.stands {
            if !before.contains(entry.token) { counts["stands for another", default: 0] += 1 }
            book.froze(entry.token, memoryMB: 1)
            guard let id = clients.first(where: { $0.value.token == entry.token })?.key else { continue }
            clients[id]?.heard = LoadPauseBy.told(book.reasons(entry))
            if case .holding = entry.state { clients[id]?.told = true }
        }
        if let broken = yieldBroken(mayGrant: mayGrant) { self.broken = broken }
        if mayGrant && !book.queue.isEmpty && free.isEmpty {
            counts["a waiter while every file is taken", default: 0] += 1
        }
        for grant in given {
            guard let id = clients.first(where: { $0.value.connection == grant.connection })?.key
            else {
                broken = "a grant to \(grant.connection), which nobody has"
                continue
            }
            if clients[id]?.phase != .waiting { broken = "a grant to client \(id), not waiting" }
            clients[id]?.phase = .granted(grant.place)
            counts["grant", default: 0] += 1
        }
        var said = given.isEmpty ? "settled" : "granted \(given.map { "\($0.place)" }.joined(separator: ","))"
        // A KILL nobody ignores: the wrapper ends.
        for one in yielded where one.stop == .kill {
            if let client = clients.first(where: { $0.value.token == one.token })?.value {
                said += "; killed client \(client.id): " + end(client, counts: &counts)
            }
        }
        if !yielded.isEmpty { said += "; yield \(yielded.map { "\($0.stop)" })" }
        return said
    }

    /// Promises of the idle class after a settle and its yields: enough
    /// idle runs give their places up for the default ones that wait past
    /// the free places, and none gives up for longer than its patience
    /// without its KILL.
    private func yieldBroken(mayGrant: Bool) -> String? {
        for entry in book.entries.values
        where entry.yieldingSince.map({ now.timeIntervalSince($0) >= LoadBook.yieldPatience }) == true && !entry.yieldKilled {
            return "\(entry.token) gives its place up past its patience without a KILL"
        }
        guard mayGrant else { return nil }
        let waiting = book.admitted.filter { $0.ask.loadClass == .default }.count
        let leaving = book.entries.values.filter { !$0.isWaiting && ($0.stops > 0 || $0.stands) }.count
        let idle = book.entries.values.filter { entry in
            guard entry.ask.loadClass == .idle, entry.stops == 0, !entry.stands else { return false }
            // One granted is asked once it has its lock.
            if case .granted = entry.state { return !entry.ask.pauses }
            return !entry.isWaiting
        }.count
        let granted = book.entries.values.filter {
            if case .granted = $0.state { $0.ask.loadClass == .idle && $0.ask.pauses } else { false }
        }.count
        if waiting > 0 && waiting - room > leaving + granted && idle > 0 && !hopeless {
            return "\(waiting) default runs wait past \(room) free places, \(leaving) give up, \(idle) idle hold on"
        }
        return nil
    }

    /// A default run waits, and with every idle run stopped there would be
    /// no place for it yet.
    private var hopeless: Bool {
        guard book.admitted.contains(where: { $0.ask.loadClass == .default }) else { return false }
        return room + book.entries.values.filter { entry in
            !entry.isWaiting && (entry.stops > 0 || entry.stands || entry.ask.loadClass == .idle)
        }.count <= 0
    }

    /// What must hold after every step.
    func invariantBroken() -> String? {
        let connected = Set(clients.values.compactMap(\.connection))
        for entry in book.entries.values where !connected.contains(entry.connection) {
            return "\(entry.connection) is gone and holds \(entry.token)"
        }
        let places = book.entries.values.compactMap(\.place)
        if places.count != Set(places).count { return "one place counted twice: \(places)" }
        for client in clients.values {
            guard let connection = client.connection else { continue }
            let mine = book.entries.values.filter { $0.connection == connection }
            if mine.count != 1 { return "client \(client.id) has \(mine.count) requests" }
            let entry = mine[0]
            if entry.token != client.token { return "client \(client.id) goes by another token" }
            switch (client.phase, entry.state) {
            case (.waiting, .waiting): break
            case (.granted(let a), .granted(let b, _)) where a == b: break
            case (.gap(let a), .granted(let b, _)) where a == b: break
            case (.holding(let a), .holding(let b, _)) where a == b: break
            default: return "client \(client.id) is \(client.phase), the book says \(entry.state)"
            }
            // A command runs only with a lock of its own; without one it
            // stands, or is being stopped.
            if client.started, client.phase.lockedPlace == nil, !entry.stands, entry.stops == 0 {
                return "client \(client.id) runs without a place"
            }
            if entry.stands, entry.stops > 0 { return "\(entry.token) is stopped and stands" }
            if let place = client.phase.lockedPlace, locks[place] != .client(client.id) {
                return "client \(client.id) thinks it holds \(place)"
            }
        }
        if let broken = lineBroken() { return broken }
        // A file is locked by one at a time: two clients in the world on one
        // file would mean a grant the kernel let through twice.
        let holding = clients.values.compactMap(\.phase.lockedPlace)
        if holding.count != Set(holding).count { return "two clients hold one file" }
        return nil
    }
}
