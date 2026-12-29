import Foundation

/// The rules of the phone lease and its queue, with no clock, store or session
/// tracker of its own.
///
/// Time comes in as an argument and liveness of a holder as a closure, so every
/// rule is a plain function of its inputs and a test can set the world by hand.
/// The actor that owns a book persists its leases and queues (`record`), arms
/// a timer on `nextDeadline(isLive:)` and lets the sampling cycle say who is
/// gone (`notice`) and, after a start, who of the waiters is there (`look`).
///
/// A waiter whose process is gone is judged by what became of its session
/// (`LeaseSleepers`): the place of one unloaded for idling stands, and goes to
/// the process that brings the session back (task 480).
///
/// A session that will do with any one of several devices stands in the queue
/// of each, and its places are one request (`LeaseWaiter.among`): the first
/// device to come free is its, and the rest pass it by from then on (task
/// 549). For a place of a request for one device no rule here is changed.
///
/// Durations are not validated here: the limit (`longestTerm`) is the route
/// layer's to enforce by rejecting a request, and a book handed a longer one
/// simply honours it.
struct DeviceLeaseBook: Equatable, Sendable {
    static let defaultTerm: TimeInterval = 4 * 3600
    static let longestTerm: TimeInterval = 24 * 3600
    /// How long a phone handed over from the queue waits for its new holder to
    /// ask for it; unclaimed, it goes on to the next in line.
    static let claim: TimeInterval = 600
    /// How long a session the owner asked for its phone has to finish calmly:
    /// «быстро, но спокойно».
    static let handoverGrace: TimeInterval = 300
    /// How long a holder the tracker no longer sees keeps its phones: the
    /// owner's word of 2026-11-28, «Отпускать через 5 минут».
    static let goneGrace: TimeInterval = 300
    /// How much a holder can add to its lease in all while others wait for
    /// the phone: the owner's word of 2026-12-28, «продление при очереди:
    /// не больше часа» (task 601).
    static let queuedExtension: TimeInterval = 3600

    var terms = DeviceLeaseTerms.standard
    private(set) var leases: [String: DeviceLease]
    private(set) var queues: [String: [LeaseWaiter]]
    /// The owner's requests to let a phone go, by phone. Kept in memory only:
    /// the holder's cut term is in the store, so after a restart the phone is
    /// still freed on time, and goes to the queue rather than the owner.
    private(set) var handovers: [String: LeaseHandover]
    /// The platform of every phone being handed over, for the owner's lease
    /// `settle` grants once the holder's is gone.
    private var handedPlatforms: [String: DevicePlatform]
    /// The platform of every phone that has a queue. A waiter carries none, yet
    /// a lease granted to it must, so the book remembers it from the take that
    /// queued the waiter.
    private(set) var platforms: [String: DevicePlatform]
    /// When the sampling cycle first found each holder of a lease gone
    /// (`notice`), by its id and its process: two processes under one id
    /// (a conversation `/resume`d beside the one that left it) go each in
    /// its own time (task 179). Kept in memory only: after a restart the
    /// count starts again from the cycle's first look.
    private(set) var gone: [LeaseParty: Date]
    /// The waiters whose places came from the store and whom the cycle has
    /// not found since (`look`). A helper that has just started does not see
    /// every session yet, so until `unfoundUntil` such a place stands, and a
    /// phone that comes free waits for its first waiter to be found rather
    /// than pass it by or be handed to a session that may be gone (task 467).
    private(set) var unfound: Set<LeaseParty> = []
    private var unfoundUntil = Date.distantPast
    /// The free phones `settle` left waiting for a first waiter `unfound`.
    /// So too one whose session's fate or whose window is not known yet
    /// (`Turn.wait`). Their queues have no lease to be held on by
    /// (`holdPlaces`), so nobody's patience runs out there: a Mac that slept past the wait would else have
    /// thrown out everyone, those who run included.
    private var awaited: Set<String> = []

    /// `gone` by id, the earliest of an id's processes.
    var goneSince: [LeaseHolder: Date] {
        Dictionary(gone.map { ($0.key.holder, $0.value) }, uniquingKeysWith: min)
    }

    init(leases: [DeviceLease] = []) {
        self.leases = Dictionary(
            leases.map { ($0.device, $0) }, uniquingKeysWith: { _, last in last })
        self.queues = [:]
        self.handovers = [:]
        self.handedPlatforms = [:]
        self.platforms = [:]
        self.gone = [:]
    }

    /// Puts what the store keeps of a phone in the book: the lease as it
    /// stands, and the queue in its order, `unfound` until the cycle finds
    /// each waiter or `unfoundUntil` comes. The phone is one the desk decided
    /// nothing about, so the book has nothing of it to keep in step.
    ///
    /// A place whose end passed while the helper was away stands on: it ran
    /// out for want of a helper, and not of patience, since no place ends
    /// before the lease ahead of it (`holdPlaces`).
    mutating func adopt(_ record: DeviceLeaseRecord, now: Date, unfoundUntil: Date) {
        leases[record.device] = record.lease
        guard let platform = record.queuePlatform, !record.queue.isEmpty else { return }
        let end = now.addingTimeInterval(terms.claim)
        queues[record.device] = record.queue.map {
            $0.waiting(until: max($0.until, end))
        }
        platforms[record.device] = platform
        self.unfoundUntil = unfoundUntil
        if now < unfoundUntil { unfound.formUnion(record.queue.map(LeaseParty.init)) }
    }

    /// What the store is to keep of `device`.
    func record(of device: String) -> DeviceLeaseRecord {
        DeviceLeaseRecord(
            device: device, lease: leases[device], queue: queues[device] ?? [], queuePlatform: platforms[device])
    }

    /// `record` of every phone with anything to keep.
    var records: [String: DeviceLeaseRecord] {
        Dictionary(uniqueKeysWithValues: Set(leases.keys).union(queues.keys).map { ($0, record(of: $0)) })
    }

    /// Whether a holder or a waiter is there: one of a known process while
    /// that process runs ([running]), one of none by its id ([isLive]), as
    /// `heldBy` reads a holder (task 179). The owner always is.
    static func live(
        _ holder: LeaseHolder, _ process: ProcessIdentity?,
        _ isLive: (LeaseHolder) -> Bool, _ running: (ProcessIdentity) -> Bool
    ) -> Bool {
        if holder == .owner { return true }
        if let process { return running(process) }
        return isLive(holder)
    }

    /// The phones `settle` handed to the first in their queue for `claim`, whose
    /// holder has not started on them yet (`DeviceLease.claim`).
    var claims: Set<String> { Set(leases.values.filter(\.claim).map(\.device)) }

    /// Takes, extends or queues for a phone.
    ///
    /// A free phone with live waiters ahead of the caller is not taken: the plain
    /// call is answered `held(nil, …)` and `queue` queues the caller. With nobody
    /// ahead the phone is taken for the full term, not the claim. A waiter
    /// passed by (`Turn.skip`) is nobody ahead, and holds no extension back.
    ///
    /// The holder's own take sets its end anew while nobody waits for the
    /// phone. With a live waiter the end moves on by `queuedExtension` at most,
    /// at once or in parts: how far it can go is written with the lease
    /// (`DeviceLease.furthest`) at the first such take, and neither a shorter
    /// term nor a restart gives more. Only a term named moves the end then: a
    /// take without one, made to look or to change `apps`, takes no hour from
    /// those who wait. A take that asked for more and got none, or named no
    /// term, is answered `kept`. A claim from the queue is no extension: the
    /// first take on it starts the term asked for, while others wait no further
    /// than the end a request for the phone gave it.
    ///
    /// [process] is the root of the caller's process, kept with what it
    /// takes or the place it stands in; nil keeps the one the book has.
    mutating func take(
        _ device: String,
        platform: DevicePlatform,
        by holder: LeaseHolder,
        process: ProcessIdentity? = nil,
        for term: TimeInterval?,
        apps: [String]?,
        queue: Bool,
        now: Date,
        isLive: (LeaseHolder) -> Bool,
        running: (ProcessIdentity) -> Bool = { _ in true },
        sleepers: LeaseSleepers = .none
    ) -> TakeOutcome {
        comeBack(holder, in: process, now: now, running: running)
        tidy(device, now: now, isLive: isLive, running: running, sleepers: sleepers)
        let until = now.addingTimeInterval(term ?? terms.term)

        if let current = leases[device] {
            if current.holder == holder {
                let waited = (queues[device] ?? []).contains {
                    !LeaseParty.kin($0.holder, $0.process, holder, process ?? current.process)
                        && turn(of: $0, at: device, now: now, isLive: isLive, running: running, sleepers: sleepers) != .skip
                }
                let queued = waited && !current.claim
                var extended = current
                extended.claim = false
                extended.apps = apps ?? current.apps
                extended.process = process ?? current.process
                extended.until = until
                extended.furthest = nil
                if queued {
                    extended.until = term == nil ? current.until : min(until, current.queuedLimit)
                    extended.furthest = current.queuedLimit
                } else if waited, let asked = current.furthest {
                    // A claim has a limit only once asked back, and a restart
                    // forgets the request: its end holds the first term.
                    extended.until = min(until, asked)
                    extended.furthest = asked
                }
                // A holder asked to let go keeps the end it was given.
                if let handover = handovers[device] {
                    extended.until = min(extended.until, handover.until)
                    extended.furthest = handover.until
                }
                leases[device] = extended
                removeWaiter(holder, process: extended.process, from: device)
                endRequest(of: holder, process: extended.process, for: device)
                if queued && (term == nil || (until > extended.until && extended.until <= current.until)) {
                    return .kept(extended, waiting: shown(queues[device] ?? [], of: device, now: now))
                }
                return .extended(extended)
            }
            if queue { narrowRequest(of: holder, process: process, to: device) }
            return refused(
                device, platform: platform, by: holder, process: process, lease: current, queue: queue,
                now: now)
        }

        let ahead = (queues[device] ?? []).prefix { !LeaseParty.kin($0.holder, $0.process, holder, process) }
        if ahead.contains(where: {
            turn(of: $0, at: device, now: now, isLive: isLive, running: running, sleepers: sleepers) != .skip
        }) {
            if queue { narrowRequest(of: holder, process: process, to: device) }
            return refused(
                device, platform: platform, by: holder, process: process, lease: nil, queue: queue,
                now: now)
        }
        let placed = queues[device]?.first { LeaseParty.kin($0.holder, $0.process, holder, process) }?.process
        removeWaiter(holder, process: process ?? placed, from: device)
        endRequest(of: holder, process: process ?? placed, for: device)
        let lease = DeviceLease(
            device: device, platform: platform, holder: holder,
            until: until, apps: apps ?? [], takenAt: now, process: process ?? placed)
        leases[device] = lease
        return .taken(lease)
    }

    /// Takes the first of `wished` the caller can have, or queues it for every
    /// one of them (`among`).
    ///
    /// One it holds already is extended, or its term begun. Else the first in
    /// the order named that is reachable and free to it is taken. Else, with
    /// `queue`, it stands in the queue of each: where it stood it keeps its
    /// place, and a request of its for any of them is replaced as a whole.
    ///
    /// `also` are the caller's other ids, one it went by before a `/clear`:
    /// what they hold is held, and what they wait for is answered with it.
    mutating func takeAny(
        _ wished: [LeaseWish],
        by holder: LeaseHolder,
        also others: [LeaseHolder] = [],
        process: ProcessIdentity? = nil,
        for term: TimeInterval?,
        apps: [String]?,
        queue: Bool,
        now: Date,
        isLive: (LeaseHolder) -> Bool,
        running: (ProcessIdentity) -> Bool = { _ in true },
        sleepers: LeaseSleepers = .none
    ) -> AnyTakeOutcome {
        let ids = [holder] + others
        for id in ids { comeBack(id, in: process, now: now, running: running) }
        for wish in wished { tidy(wish.key, now: now, isLive: isLive, running: running, sleepers: sleepers) }
        let own = wished.filter { wish in !wish.foreign && ids.contains { $0 == leases[wish.key]?.holder } }
        for wish in own.prefix(1) + wished.filter({ $0.reachable && !$0.foreign && own.isEmpty }) {
            let outcome = take(
                wish.key, platform: wish.platform, by: own.isEmpty ? holder : leases[wish.key]?.holder ?? holder,
                process: process, for: term, apps: apps, queue: false, now: now, isLive: isLive, running: running, sleepers: sleepers)
            switch outcome {
            case .taken, .extended, .kept:
                // The request made now stands for every earlier one that named
                // any of these, and it is answered.
                for key in wished.map(\.key) {
                    for id in ids {
                        removeWaiter(id, process: process, from: key)
                        endRequest(of: id, process: process, for: key)
                    }
                }
                return .got(device: wish.key, outcome)
            case .held, .queued: continue
            }
        }
        let keys = wished.map(\.key)
        if queue { replaceRequests(of: holder, process: process, with: keys) }
        return .none(wished.map { wish in
            AnyTakeOutcome.Answer(
                device: wish.key,
                outcome: refused(
                    wish.key, platform: wish.platform, by: holder, process: process, lease: leases[wish.key],
                    queue: queue, among: keys, now: now))
        })
    }

    /// Frees a phone. `holder` nil is the owner's hand and frees any lease; a
    /// session frees only its own, and anything else leaves the lease standing
    /// and returns nil. A lease that ran out is taken away too but returns
    /// nil: it was nobody's any more, and `settle` would have taken it.
    ///
    /// A session that does not hold the phone but waits for it leaves the
    /// queue: it needs the phone no more, and a place left standing would be
    /// granted the claim when the phone came free (`waits` tells beforehand).
    /// Its places for the other devices of that request stand. A phone the
    /// queue gave it, let go of before it began, ends the request: it needs
    /// none of them. Not where the owner asked for the phone back.
    ///
    /// The phone is not handed on here: whoever calls `drop` calls `settle`
    /// straight after, which grants the claim to the first live waiter.
    /// `DeviceLeaseDesk` does so in every call. `isLive` is for a lease that
    /// came due before the call, whose queue waits on from then
    /// (`forgiveLateness`).
    mutating func drop(
        _ device: String, by holder: LeaseHolder?, process: ProcessIdentity? = nil, now: Date,
        isLive: (LeaseHolder) -> Bool,
        running: (ProcessIdentity) -> Bool = { _ in true }
    ) -> DeviceLease? {
        if let holder { comeBack(holder, in: process, leases: false, now: now, running: running) }
        // The lease of another running process under the same id is not
        // the caller's: it leaves its own place only (task 179). One of a
        // process gone is the id's (`heldBy`, the sixth review).
        if let holder, !holds(device, holder, process: process, running: running) {
            removeWaiter(holder, process: process, from: device)
            return nil
        }
        guard let current = leases[device] else { return nil }
        forgiveLateness(of: current, now: now, isLive: isLive, running: running)
        leases[device] = nil
        // A process letting go of the lease of one gone under its id leaves
        // its own place too: `settle` would grant it the phone it let go of
        // (the seventh review of task 179). Without a process, every place
        // under the id would be its; it leaves none.
        if let holder, process != nil { removeWaiter(holder, process: process, from: device) }
        if let holder, current.claim, handovers[device] == nil {
            endRequest(of: current.holder, process: current.process, for: device)
            // Brought back in another process, it stands in the queues in that
            // one already (`comeBack`), and the lease let go of does not.
            if process != nil { endRequest(of: holder, process: process, for: device) }
        }
        // The owner's own hand ends what he asked for; the holder letting go
        // is what the handover waits for, and `settle` completes it.
        if holder == nil { endHandover(device) }
        return current.until > now ? current : nil
    }

    /// Whether the lease of `device` is [holder]'s of [process] by
    /// `heldBy`: its process, while it runs; else the id.
    func holds(
        _ device: String, _ holder: LeaseHolder, process: ProcessIdentity?,
        running: (ProcessIdentity) -> Bool
    ) -> Bool {
        guard let lease = leases[device] else { return false }
        return heldBy((id: lease.holder, process: lease.process), caller: (id: holder, process: process), running: running)
    }

    /// Whether `holder` of [process] stands in the queue for `device`: a
    /// place of another process under the same id is not its (`kin`).
    func waits(_ holder: LeaseHolder, process: ProcessIdentity? = nil, for device: String) -> Bool {
        queues[device]?.contains { LeaseParty.kin($0.holder, $0.process, holder, process) } == true
    }

    /// Takes away everything the book has on `device`: its lease, claim,
    /// handover and queue, so that `settle` hands it to nobody. For a key a
    /// newer build no longer honours, whose queue means no more than its
    /// lease: a queue for an emulator's port waits for whichever emulator runs
    /// there now. Returns the lease that stood, unless it had run out.
    mutating func forget(_ device: String, now: Date) -> DeviceLease? {
        let current = leases[device]
        leases[device] = nil
        endHandover(device)
        queues[device] = nil
        platforms[device] = nil
        return current.flatMap { $0.until > now ? $0 : nil }
    }

    /// Ends whatever lease and handover the phone has and gives it to the
    /// owner for `defaultTerm`, past the queue, which stands as it stood.
    /// `platform` is for a phone nobody held; a held one keeps its own.
    mutating func seize(
        _ device: String, platform: DevicePlatform, now: Date, isLive: (LeaseHolder) -> Bool,
        running: (ProcessIdentity) -> Bool = { _ in true }
    ) -> DeviceLease {
        seize(device, platform: platform, now: now, alive: isLive, running: running)
    }

    private mutating func seize(
        _ device: String, platform: DevicePlatform, now: Date, alive isLive: (LeaseHolder) -> Bool,
        running: (ProcessIdentity) -> Bool
    ) -> DeviceLease {
        if let standing = leases[device] {
            forgiveLateness(of: standing, now: now, isLive: isLive, running: running)
        }
        let current = lease(of: device, now: now)
        endHandover(device)
        let lease = DeviceLease(
            device: device, platform: current?.platform ?? platform, holder: .owner,
            until: now.addingTimeInterval(terms.term), apps: [], takenAt: now)
        leases[device] = lease
        return lease
    }

    /// The owner asks the holder of `device` to let it go within `grace`, to
    /// `target`. A holder that is not a live session has nothing to finish:
    /// the phone is seized or dropped at once. Asked again, the end stays and
    /// the target is the latest.
    mutating func handOver(
        _ device: String, to target: HandoverTarget, grace: TimeInterval, now: Date,
        isLive: (LeaseHolder) -> Bool,
        running: (ProcessIdentity) -> Bool = { _ in true }
    ) -> HandOverOutcome {
        guard let current = lease(of: device, now: now) else { return .free }
        if current.holder == .owner || !Self.live(current.holder, current.process, isLive, running) {
            switch target {
            case .owner:
                return .seized(
                    seize(device, platform: current.platform, now: now, alive: isLive, running: running))
            case .queue:
                forgiveLateness(of: current, now: now, isLive: isLive, running: running)
                leases[device] = nil
                endHandover(device)
                return .dropped(current)
            }
        }
        let end = handovers[device]?.until ?? min(current.until, now.addingTimeInterval(grace))
        var cut = current
        cut.until = end
        // The request itself is in memory only: after a restart a queue must
        // not let the holder have back the hour it no longer has.
        cut.furthest = end
        let handover = LeaseHandover(to: target, until: end)
        leases[device] = cut
        handovers[device] = handover
        handedPlatforms[device] = current.platform
        return .handingOver(cut, handover)
    }

    /// Clears what ran out, and the leases of a holder gone for `goneGrace`,
    /// and hands each free phone with a queue to its first waiter that can
    /// take it (`Turn`) for `claim`. Returns the leases it granted.
    @discardableResult
    mutating func settle(
        now: Date, isLive: (LeaseHolder) -> Bool,
        running: (ProcessIdentity) -> Bool = { _ in true },
        sleepers: LeaseSleepers = .none
    ) -> [DeviceLease] {
        follow(now: now, running: running, sleepers: sleepers)
        if sleepers.window == .closed {
            for device in Array(leases.keys) {
                returnClaim(device, now: now, isLive: isLive, running: running, sleepers: sleepers)
            }
        }
        for device in Array(leases.keys) { dropOverdueLease(device, now: now, isLive: isLive, running: running) }
        var granted: [DeviceLease] = []
        for device in handovers.keys.sorted() {
            if let lease = completeHandover(device, now: now) { granted.append(lease) }
        }
        if now >= unfoundUntil { unfound = [] }
        mend(now: now)
        for device in queues.keys.sorted() {
            pruneQueue(device, now: now, isLive: isLive, running: running, sleepers: sleepers)
            awaited.remove(device)
            guard leases[device] == nil, let platform = platforms[device] else { continue }
            let next = (queues[device] ?? []).first {
                turn(of: $0, at: device, now: now, isLive: isLive, running: running, sleepers: sleepers) != .skip
            }
            guard let first = next else {
                // Everybody was passed by. One that waits for any of several
                // may be there when the device is: no patience runs out.
                if queues[device]?.contains(where: { !$0.among.isEmpty }) == true { awaited.insert(device) }
                continue
            }
            if turn(of: first, at: device, now: now, isLive: isLive, running: running, sleepers: sleepers) == .wait {
                awaited.insert(device)
                continue
            }
            leases[device] = DeviceLease(
                device: device, platform: platform, holder: first.holder,
                until: now.addingTimeInterval(terms.claim), apps: [], takenAt: now, claim: true,
                process: first.process)
            removeWaiter(first.holder, process: first.process, from: device)
            granted.append(leases[device]!)
        }
        mend(now: now)
        for device in Array(queues.keys) { holdPlaces(device, now: now) }
        if !unfound.isEmpty {
            unfound.formIntersection(queues.values.flatMap { $0.map(LeaseParty.init) })
        }
        // A count is kept for a holder of something only.
        let holders = Set(leases.values.map(LeaseParty.init))
        gone = gone.filter { holders.contains($0.key) }
        return granted
    }

    /// The sampling cycle's look at the waiters `unfound` after a start. One
    /// of a known process is told by the cycle's table at once: it runs or it
    /// is gone. One known by its id alone is found once the tracker names the
    /// id; until then it may be on its way. A waiter told is judged as any
    /// other from here on. So is one whose session is found asleep.
    mutating func look(isLive: (LeaseHolder) -> Bool, sleepers: LeaseSleepers = .none) {
        unfound = unfound.filter {
            $0.process == nil && !isLive($0.holder) && sleepers.fate($0.holder) != .asleep
        }
    }

    /// The sampling cycle's look at the holders: one the tracker no longer
    /// sees is gone from now on, unless it was already; one seen again is
    /// not. `settle` lets a holder's phones go once it has been gone for
    /// `goneGrace`, if it is gone still. The owner is never gone.
    mutating func notice(
        now: Date, isLive: (LeaseHolder) -> Bool,
        running: (ProcessIdentity) -> Bool = { _ in true }
    ) {
        var next: [LeaseParty: Date] = [:]
        for party in Set(leases.values.map(LeaseParty.init))
        where !Self.live(party.holder, party.process, isLive, running) {
            next[party] = gone[party] ?? now
        }
        gone = next
    }

    /// Gives `new` everything `old` holds and every place it stands in, for a
    /// session that goes on under another id: Claude Code's `/clear` and
    /// `/resume` in the same process. A lease keeps its term, apps and start.
    /// Where `new` already stands in the same queue the two places are one:
    /// the earlier arrival, waiting as long as the longer wait; where `new` now
    /// holds the phone, its place is dropped. A lease that ran out by `now`
    /// stays where it is: it is nobody's, `settle` takes it away, and a place
    /// `new` holds behind it stays (otherwise `new`, queued behind its own old
    /// id, loses both when the cycle renames before the timer settles). A
    /// count of `old` being gone goes on under `new`: the session went then,
    /// whatever id it goes by now.
    /// Returns whether anything changed.
    mutating func rename(_ old: LeaseHolder, to new: LeaseHolder, now: Date) -> Bool {
        rename(where: { holder, _ in holder == old }, to: new, process: nil, now: now)
    }

    /// `rename` of every holder and waiter [moves] picks by its id and its
    /// process — what a process holds under any of its ids (task 179). The
    /// moved take [process], the one `new` lives in; nil keeps their own.
    mutating func rename(
        where moves: (LeaseHolder, ProcessIdentity?) -> Bool, to new: LeaseHolder,
        process: ProcessIdentity?, now: Date
    ) -> Bool {
        move(where: { $0 != new && moves($0, $1) }, to: new, now: now) { process ?? $0 }
    }

    /// Moves every lease in force and every place [goes] picks to `new`, in
    /// the process [into] gives for the one it was held in; with [taking]
    /// false the places alone.
    private mutating func move(
        where goes: (LeaseHolder, ProcessIdentity?) -> Bool, to new: LeaseHolder, leases taking: Bool = true,
        now: Date,
        into: (ProcessIdentity?) -> ProcessIdentity?
    ) -> Bool {
        var changed = false
        var left: Set<LeaseParty> = []
        for (device, lease) in leases where taking && goes(lease.holder, lease.process) && lease.until > now {
            left.insert(LeaseParty(lease))
            var moved = lease
            moved.holder = new
            moved.process = into(lease.process)
            leases[device] = moved
            changed = true
        }
        for (device, queue) in queues {
            let moved = queue.indices.filter { goes(queue[$0].holder, queue[$0].process) }
            guard let first = moved.first else { continue }
            moved.forEach { left.insert(LeaseParty(queue[$0])) }
            let mover = into(queue[first].process)
            // A place under `new` is the same caller's only within its
            // process: another process's place under that id, the
            // conversation `/resume`d there, keeps its own (task 179).
            let places = moved + queue.indices.filter {
                !moved.contains($0) && LeaseParty.kin(queue[$0].holder, queue[$0].process, new, mover)
            }
            let merged = LeaseWaiter(
                holder: new, until: places.map { queue[$0].until }.max() ?? queue[first].until,
                since: places.map { queue[$0].since }.min() ?? queue[first].since,
                process: mover, among: Self.union(places.map { queue[$0].among }))
            var next = queue
            let at = places.min() ?? first
            next[at] = merged
            for index in places.filter({ $0 != at }).sorted(by: >) { next.remove(at: index) }
            queues[device] = next
            changed = true
        }
        // A holder waits for no phone it holds: `new` may have queued for its
        // own phone while the phone still stood under `old`, and left there it
        // would be handed the phone back the moment it let go.
        for (device, lease) in leases where lease.holder == new && lease.until > now {
            guard queues[device]?.contains(where: {
                LeaseParty.kin($0.holder, $0.process, new, lease.process)
            }) == true else { continue }
            removeWaiter(new, process: lease.process, from: device)
            changed = true
        }
        if changed {
            for old in left {
                let moved = LeaseParty(holder: new, process: into(old.process))
                if unfound.remove(old) != nil { unfound.insert(moved) }
                guard let since = gone.removeValue(forKey: old) else { continue }
                gone[moved] = min(since, gone[moved] ?? since)
            }
        }
        return changed
    }

    /// Gives [process] what stands under its id for a process that is gone:
    /// the session was brought back in it, and calls before the cycle saw it
    /// (`heldBy`). Nothing for a caller of no known process. [leases] false
    /// moves its places alone: a phone let go of is told of as it was held.
    mutating func comeBack(
        _ holder: LeaseHolder, in process: ProcessIdentity?, leases: Bool = true, now: Date,
        running: (ProcessIdentity) -> Bool
    ) {
        guard holder != .owner, let process else { return }
        takeOver(holder, in: process, leases: leases, now: now, running: running)
    }

    /// A session that is over for good, whatever process it had: its places
    /// in the queues go, and the phones handed to it and not taken yet. A
    /// phone it took goes by the count of a holder gone.
    mutating func leave(
        _ holder: LeaseHolder, process: ProcessIdentity?, running: (ProcessIdentity) -> Bool
    ) {
        func its(_ held: LeaseHolder, _ of: ProcessIdentity?) -> Bool {
            heldBy((id: held, process: of), caller: (id: holder, process: process), running: running)
        }
        for (device, lease) in leases where lease.claim && its(lease.holder, lease.process) {
            leases[device] = nil
        }
        for (device, queue) in queues {
            setQueue(queue.filter { !its($0.holder, $0.process) }, for: device)
        }
    }

    /// The lease in force, never an expired one still waiting for `settle`.
    func lease(of device: String, now: Date) -> DeviceLease? {
        guard let lease = leases[device], lease.until > now else { return nil }
        return lease
    }

    /// The nearest moment a lease comes due (`dueAt`) or a waiter's patience
    /// ends: when the timer next has something to do. A waiter that died since
    /// the last settle still counts, until the sampling cycle settles the book
    /// (`DeviceLeaseDesk.tick`). A gone holder seen again is due at the end of
    /// its term, so a count the cycle has yet to clear wakes the timer once.
    /// The end of the wait for the waiters not found after a start is one too:
    /// a free phone passes on then.
    func nextDeadline(
        isLive: (LeaseHolder) -> Bool, running: (ProcessIdentity) -> Bool = { _ in true }
    ) -> Date? {
        let ends = leases.values.map { dueAt($0, isLive: isLive, running: running) }
            + queues.values.flatMap { $0.map(\.until) }
            + (unfound.isEmpty ? [] : [unfoundUntil])
        return ends.min()
    }

    /// `device` as a take at `now` finds it: the lease in force, if any, and
    /// the places that still stand, in order. The book is not changed.
    func standing(
        _ device: String, now: Date, isLive: (LeaseHolder) -> Bool,
        running: (ProcessIdentity) -> Bool = { _ in true },
        sleepers: LeaseSleepers = .none
    ) -> (lease: DeviceLease?, queue: [LeaseWaiter]) {
        var tidied = self
        tidied.tidy(device, now: now, isLive: isLive, running: running, sleepers: sleepers)
        return (tidied.leases[device], tidied.queues[device] ?? [])
    }

    /// The queues as the panel shows them: without the places settle would
    /// throw out, the dead and those whose wait ran out, and without those of
    /// a session another device of its request came to.
    func standingQueues(
        now: Date, isLive: (LeaseHolder) -> Bool,
        running: (ProcessIdentity) -> Bool = { _ in true },
        sleepers: LeaseSleepers = .none
    ) -> [String: [LeaseWaiter]] {
        return Dictionary(uniqueKeysWithValues: queues.keys.compactMap { device in
            let standing = shown(
                standingPlaces(for: device, now: now, isLive: isLive, running: running, sleepers: sleepers),
                of: device, now: now)
            return standing.isEmpty ? nil : (device, standing)
        })
    }

    // MARK: - Internals

    /// What a take does before it looks at `device`: the lease that came
    /// due goes, a handover whose end passed is completed and the queue is
    /// pruned, as the timer would have done.
    private mutating func tidy(
        _ device: String, now: Date, isLive: (LeaseHolder) -> Bool, running: (ProcessIdentity) -> Bool,
        sleepers: LeaseSleepers
    ) {
        follow(now: now, running: running, sleepers: sleepers)
        dropOverdueLease(device, now: now, isLive: isLive, running: running)
        // A handover whose end passed before the timer settled it is completed
        // first, as the timer would have: otherwise the caller takes the phone
        // with the handover still standing on it, its term cut to an end that
        // has passed and the phone given to the owner after it. A lease this
        // grants is the owner's, and the owner is told nothing.
        _ = completeHandover(device, now: now)
        pruneQueue(device, now: now, isLive: isLive, running: running, sleepers: sleepers)
    }

    /// Moves what a session held in a process that is gone to the process it
    /// goes on in: the agent unloads a conversation for idling and brings it
    /// back in another.
    private mutating func follow(now: Date, running: (ProcessIdentity) -> Bool, sleepers: LeaseSleepers) {
        let parties = leases.values.map(LeaseParty.init) + queues.values.joined().map(LeaseParty.init)
        let left = parties.filter { $0.holder != .owner && $0.process.map { !running($0) } == true }
        for holder in Set(left.map(\.holder)) {
            guard case let .live(process) = sleepers.fate(holder) else { continue }
            takeOver(holder, in: process, now: now, running: running)
        }
    }

    /// Gives [process] what [holder] has in processes that are gone.
    private mutating func takeOver(
        _ holder: LeaseHolder, in process: ProcessIdentity?, leases: Bool = true, now: Date,
        running: (ProcessIdentity) -> Bool
    ) {
        _ = move(
            where: { held, of in held == holder && of != process && of.map { !running($0) } == true },
            to: holder, leases: leases, now: now
        ) { _ in process }
    }

    /// Takes a phone handed to a sleeping session and not taken yet back to
    /// the head of its queue: with the window closed nobody brings the
    /// session back, and others may have the phone meanwhile.
    private mutating func returnClaim(
        _ device: String, now: Date, isLive: (LeaseHolder) -> Bool, running: (ProcessIdentity) -> Bool,
        sleepers: LeaseSleepers
    ) {
        guard let lease = leases[device], lease.claim else { return }
        var waiter = LeaseWaiter(
            holder: lease.holder, until: now.addingTimeInterval(terms.claim), since: lease.takenAt,
            process: lease.process)
        guard turn(of: waiter, at: device, now: now, isLive: isLive, running: running, sleepers: sleepers) == .skip
        else { return }
        waiter.among = request(of: lease.holder, process: lease.process, for: device)
        forgiveLateness(of: lease, now: now, isLive: isLive, running: running)
        leases[device] = nil
        queues[device] = [waiter] + (queues[device] ?? [])
        platforms[device] = lease.platform
    }

    private mutating func endHandover(_ device: String) {
        handovers[device] = nil
        handedPlatforms[device] = nil
    }

    /// A handover is complete once its phone is free: to the owner first, for
    /// his full term; to the queue by the queue's own rule, which is the
    /// caller's to apply. Returns the owner's lease when it grants one.
    private mutating func completeHandover(_ device: String, now: Date) -> DeviceLease? {
        guard let handover = handovers[device], leases[device] == nil else { return nil }
        let platform = handedPlatforms[device]
        endHandover(device)
        guard handover.to == .owner, let platform else { return nil }
        let lease = DeviceLease(
            device: device, platform: platform, holder: .owner,
            until: now.addingTimeInterval(terms.term), apps: [], takenAt: now)
        leases[device] = lease
        return lease
    }

    /// Takes away a lease that came due (`dueAt`) by `now`.
    private mutating func dropOverdueLease(
        _ device: String, now: Date, isLive: (LeaseHolder) -> Bool, running: (ProcessIdentity) -> Bool
    ) {
        guard let lease = leases[device], dueAt(lease, isLive: isLive, running: running) <= now else { return }
        forgiveLateness(of: lease, now: now, isLive: isLive, running: running)
        leases[device] = nil
        // One that did not answer leaves the whole request, as a session that
        // waited for this phone alone leaves its queue. Not where the owner
        // asked for the phone back.
        if lease.claim, handovers[device] == nil {
            endRequest(of: lease.holder, process: lease.process, for: device)
        }
    }

    /// When a lease's phone comes due for its queue: at the end of its term,
    /// or `goneGrace` after its holder was found gone, if that is sooner and
    /// the holder is gone still. One given to a holder gone already, a
    /// session asleep, has the whole of `goneGrace` from then.
    private func dueAt(
        _ lease: DeviceLease, isLive: (LeaseHolder) -> Bool, running: (ProcessIdentity) -> Bool
    ) -> Date {
        guard lease.holder != .owner, let since = gone[LeaseParty(lease)],
            !Self.live(lease.holder, lease.process, isLive, running)
        else { return lease.until }
        return min(lease.until, max(since, lease.takenAt).addingTimeInterval(terms.gone))
    }

    /// The queue of a lease that came due before `now` waits on from where it
    /// stood then: the time the desk was late by, a Mac asleep, is not taken
    /// from the waiters. The owner's word of 2026-11-28, «Отдать ждавшему»:
    /// the phone goes to the first live one who was waiting when the term
    /// came. Every place moves on by the same lateness, so one whose wait
    /// had run out before then is still out.
    private mutating func forgiveLateness(
        of lease: DeviceLease, now: Date, isLive: (LeaseHolder) -> Bool, running: (ProcessIdentity) -> Bool
    ) {
        let late = now.timeIntervalSince(dueAt(lease, isLive: isLive, running: running))
        guard late > 0, let queue = queues[lease.device] else { return }
        queues[lease.device] = queue.map { $0.waiting(until: $0.until.addingTimeInterval(late)) }
    }

    /// A place in the queue of a leased phone does not run out before the
    /// lease, and the claim after it: a waiter need not work its wait out from
    /// another's term (tracker task 46, 2026-12-01). A lease begun while others
    /// wait (a claim handed out, the first take on it, the owner's hand) holds
    /// their places on too.
    private mutating func holdPlaces(_ device: String, now: Date) {
        guard let lease = lease(of: device, now: now), let queue = queues[device] else { return }
        let end = lease.until.addingTimeInterval(terms.claim)
        queues[device] = queue.map {
            $0.until >= end ? $0 : $0.waiting(until: end)
        }
    }

    /// Throws out the dead and those whose wait ran out; order is kept.
    private mutating func pruneQueue(
        _ device: String, now: Date, isLive: (LeaseHolder) -> Bool, running: (ProcessIdentity) -> Bool,
        sleepers: LeaseSleepers
    ) {
        guard queues[device] != nil else { return }
        setQueue(
            standingPlaces(for: device, now: now, isLive: isLive, running: running, sleepers: sleepers),
            for: device)
    }

    /// The places in `device`'s queue that stand: not those of sessions gone,
    /// nor those whose wait ran out. At a phone `awaited` no wait runs out:
    /// a place past its end stands on for `claim`, as `adopt` gives it. So
    /// too where this very call has just leased the phone, before `settle`;
    /// and so for one that cannot take the phone yet, asleep or not found, or
    /// waiting for any of several while this one is out of reach.
    private func standingPlaces(
        for device: String, now: Date, isLive: (LeaseHolder) -> Bool, running: (ProcessIdentity) -> Bool,
        sleepers: LeaseSleepers
    ) -> [LeaseWaiter] {
        (queues[device] ?? []).compactMap { waiter in
            guard let turn = turn(
                of: waiter, at: device, now: now, isLive: isLive, running: running, sleepers: sleepers)
            else { return nil }
            if waiter.until > now { return waiter }
            let asleep = !Self.live(waiter.holder, waiter.process, isLive, running)
            guard awaited.contains(device) || turn != .ready || asleep else { return nil }
            return waiter.waiting(until: now.addingTimeInterval(terms.claim))
        }
    }

    /// What a waiter does when the phone comes to it.
    private enum Turn {
        /// It is handed the phone.
        case ready
        /// The phone waits: whether the waiter can take it is known in a
        /// moment.
        case wait
        /// The phone passes it by, and its place stands.
        case skip
    }

    /// The waiter's turn; nil when it is not there any more. One not found
    /// since the start is waited for until `unfoundUntil`. One asleep is
    /// brought back by the window, so without the window it is passed by. One
    /// that waits for any of several is passed by too once another of them
    /// came to it, and while this one is out of reach.
    private func turn(
        of waiter: LeaseWaiter, at device: String, now: Date, isLive: (LeaseHolder) -> Bool,
        running: (ProcessIdentity) -> Bool, sleepers: LeaseSleepers
    ) -> Turn? {
        let turn = turnOfTheSession(waiter, now: now, isLive: isLive, running: running, sleepers: sleepers)
        guard let turn, turn != .skip, !waiter.among.isEmpty else { return turn }
        if served(waiter, besides: device, now: now) { return .skip }
        switch sleepers.reaches(device) {
        case true?: return turn
        case false?: return .skip
        case nil: return .wait
        }
    }

    private func turnOfTheSession(
        _ waiter: LeaseWaiter, now: Date, isLive: (LeaseHolder) -> Bool, running: (ProcessIdentity) -> Bool,
        sleepers: LeaseSleepers
    ) -> Turn? {
        if now < unfoundUntil, unfound.contains(LeaseParty(waiter)) { return .wait }
        if Self.live(waiter.holder, waiter.process, isLive, running) { return .ready }
        switch sleepers.fate(waiter.holder) {
        case .live: return .ready
        case .unsure: return .wait
        case .gone: return nil
        case .asleep:
            switch sleepers.window {
            case .open: return .ready
            case .away: return .wait
            case .closed: return .skip
            }
        }
    }

    /// Takes [holder]'s place of [process] out of the queue: not a place
    /// another process stands in under the same id (task 179). Without a
    /// process on either side, by the id.
    private mutating func removeWaiter(_ holder: LeaseHolder, process: ProcessIdentity?, from device: String) {
        guard let queue = queues[device] else { return }
        setQueue(queue.filter { !LeaseParty.kin($0.holder, $0.process, holder, process) }, for: device)
    }

    private mutating func setQueue(_ queue: [LeaseWaiter], for device: String) {
        if queue.isEmpty {
            queues[device] = nil
            platforms[device] = nil
        } else {
            queues[device] = queue
        }
    }

    /// The answer to a take that cannot succeed: queue the caller when asked,
    /// otherwise report `held`. A new place stands for `claim`, enough to last
    /// until a lease begins ahead of it and `holdPlaces` holds it on; how long
    /// the caller means to wait does not matter (the owner's word of
    /// 2026-12-01, «бери вариант 3»). One already standing keeps its place.
    /// With `among` the place is one of a request for any of those devices.
    private mutating func refused(
        _ device: String, platform: DevicePlatform, by holder: LeaseHolder, process: ProcessIdentity?,
        lease: DeviceLease?, queue: Bool, among: [String] = [], now: Date
    ) -> TakeOutcome {
        guard queue else { return .held(lease, waiting: shown(queues[device] ?? [], of: device, now: now)) }
        var waiting = queues[device] ?? []
        if let at = waiting.firstIndex(where: { LeaseParty.kin($0.holder, $0.process, holder, process) }) {
            waiting[at].among = among
            if !among.isEmpty, let process { waiting[at].process = process }
        } else {
            waiting.append(
                LeaseWaiter(
                    holder: holder, until: now.addingTimeInterval(terms.claim), since: now, process: process,
                    among: among))
        }
        queues[device] = waiting
        platforms[device] = platform
        // As settle would: the answer shows the place as it stands.
        holdPlaces(device, now: now)
        let standing = shown(queues[device] ?? waiting, of: device, now: now)
        let place = (standing.firstIndex { LeaseParty.kin($0.holder, $0.process, holder, process) }
            ?? standing.count - 1) + 1
        return .queued(place: place, waiting: standing)
    }

    // MARK: - Any of several (task 549)

    /// Whether another device of the request [waiter]'s place is one of was
    /// given to it and awaits its answer: its place here stands, for the
    /// device may go back (`returnClaim`, `seize`), and nothing is given to it.
    private func served(_ waiter: LeaseWaiter, besides device: String, now: Date) -> Bool {
        waiter.among.contains {
            guard $0 != device, let lease = leases[$0], lease.claim, lease.until > now else { return false }
            return LeaseParty.kin(lease.holder, lease.process, waiter.holder, waiter.process)
        }
    }

    /// `queue` of `device` as others are told of it: without the places of
    /// those `served` by another device.
    private func shown(_ queue: [LeaseWaiter], of device: String, now: Date) -> [LeaseWaiter] {
        queue.filter { !served($0, besides: device, now: now) }
    }

    /// The devices [holder] of [process] named beside `device`, that one
    /// among them; none when it waits nowhere for any of several with it.
    private func request(of holder: LeaseHolder, process: ProcessIdentity?, for device: String) -> [String] {
        queues.values.joined().first {
            $0.among.contains(device) && LeaseParty.kin($0.holder, $0.process, holder, process)
        }?.among ?? []
    }

    /// The other devices the holder of [lease] still stands at by the request
    /// the lease came from; none for one that waited for this device alone.
    func others(of lease: DeviceLease) -> [String] {
        request(of: lease.holder, process: lease.process, for: lease.device).filter { $0 != lease.device }
    }

    /// Takes away every place of [holder]'s requests that name `device`.
    private mutating func endRequest(of holder: LeaseHolder, process: ProcessIdentity?, for device: String) {
        for (key, queue) in queues where queue.contains(where: { $0.among.contains(device) }) {
            setQueue(
                queue.filter {
                    !($0.among.contains(device) && LeaseParty.kin($0.holder, $0.process, holder, process))
                }, for: key)
        }
    }

    /// The caller asks to wait for `device` alone: its places for the others
    /// it named beside it go, and the one here stays where it is.
    private mutating func narrowRequest(of holder: LeaseHolder, process: ProcessIdentity?, to device: String) {
        for key in request(of: holder, process: process, for: device) where key != device {
            removeWaiter(holder, process: process, from: key)
        }
    }

    /// Makes room for a request for `keys`: the caller's requests that name
    /// any of them end at the devices left out of the new one.
    private mutating func replaceRequests(
        of holder: LeaseHolder, process: ProcessIdentity?, with keys: [String]
    ) {
        for key in keys {
            for old in request(of: holder, process: process, for: key) where !keys.contains(old) {
                removeWaiter(holder, process: process, from: old)
            }
        }
    }

    /// Every key of `lists` once, in the order they come.
    private static func union(_ lists: [[String]]) -> [String] {
        var seen: Set<String> = []
        return lists.joined().filter { seen.insert($0).inserted }
    }

    /// Brings the places of each request into step: they name the devices the
    /// session still stands at, or was given and has not begun on, and none is
    /// left once it holds one of them. What a write cut off between two devices
    /// left behind is mended the same way after a start, and so is a request
    /// whose places came together under one id (`move`).
    private mutating func mend(now: Date) {
        var places: [LeaseParty: [String]] = [:]
        for device in queues.keys.sorted() {
            for waiter in queues[device] ?? [] where !waiter.among.isEmpty {
                places[LeaseParty(waiter), default: []].append(device)
            }
        }
        for (party, devices) in places {
            var requests: [[String]] = []
            for device in devices {
                let among = queues[device]?.first { LeaseParty($0) == party }?.among ?? []
                let joined = requests.filter { !Set($0).isDisjoint(with: among) }
                requests.removeAll { joined.contains($0) }
                requests.append(Self.union(joined + [among]))
            }
            for request in requests {
                let its = request.compactMap { leases[$0] }.filter {
                    $0.until > now && LeaseParty.kin($0.holder, $0.process, party.holder, party.process)
                }
                let over = its.contains { !$0.claim }
                let claimed = its.filter(\.claim).map(\.device)
                let among = request.filter { devices.contains($0) || claimed.contains($0) }
                for device in devices where request.contains(device) {
                    setQueue(
                        (queues[device] ?? []).compactMap { waiter in
                            guard LeaseParty(waiter) == party, !waiter.among.isEmpty else { return waiter }
                            if over { return nil }
                            var kept = waiter
                            kept.among = among
                            return kept
                        }, for: device)
                }
            }
        }
    }
}

/// Who holds a lease or stands in a queue: the id and the root process,
/// when known (task 179).
struct LeaseParty: Hashable, Sendable {
    let holder: LeaseHolder
    let process: ProcessIdentity?

    init(holder: LeaseHolder, process: ProcessIdentity?) {
        self.holder = holder
        self.process = process
    }

    init(_ lease: DeviceLease) { self.init(holder: lease.holder, process: lease.process) }
    init(_ waiter: LeaseWaiter) { self.init(holder: waiter.holder, process: waiter.process) }

    /// Whether two are the same caller: the same id, and the same process
    /// where both are known.
    static func kin(
        _ holder: LeaseHolder, _ process: ProcessIdentity?, _ other: LeaseHolder, _ otherProcess: ProcessIdentity?
    ) -> Bool {
        guard holder == other else { return false }
        guard let process, let otherProcess else { return true }
        return process == otherProcess
    }
}
