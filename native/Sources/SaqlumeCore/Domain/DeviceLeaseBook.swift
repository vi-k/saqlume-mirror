import Foundation

/// The rules of the phone lease and its queue, with no clock, store or session
/// tracker of its own.
///
/// Time comes in as an argument and liveness of a holder as a closure, so every
/// rule is a plain function of its inputs and a test can set the world by hand.
/// The actor that owns a book persists `leases`, keeps the queue in memory,
/// arms a timer on `nextDeadline(isLive:)` and lets the sampling cycle say who
/// is gone (`notice`).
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
    private var platforms: [String: DevicePlatform]
    /// When the sampling cycle first found each holder of a lease gone
    /// (`notice`). Kept in memory only: after a restart the count starts
    /// again from the cycle's first look.
    private(set) var goneSince: [LeaseHolder: Date]

    init(leases: [DeviceLease] = []) {
        self.leases = Dictionary(
            leases.map { ($0.device, $0) }, uniquingKeysWith: { _, last in last })
        self.queues = [:]
        self.handovers = [:]
        self.handedPlatforms = [:]
        self.platforms = [:]
        self.goneSince = [:]
    }

    /// Puts `lease` in the book as it stands, for a row of the store read
    /// after the desk began: the phone is one the desk decided nothing
    /// about, so it has no queue or hand-over to keep in step.
    mutating func adopt(_ lease: DeviceLease) {
        leases[lease.device] = lease
    }

    /// The phones `settle` handed to the first in their queue for `claim`, whose
    /// holder has not started on them yet (`DeviceLease.claim`).
    var claims: Set<String> { Set(leases.values.filter(\.claim).map(\.device)) }

    /// Takes, extends or queues for a phone.
    ///
    /// A free phone with live waiters ahead of the caller is not taken: the plain
    /// call is answered `held(nil, …)` and `queue` queues the caller. With nobody
    /// ahead the phone is taken for the full term, not the claim.
    ///
    /// The holder's own take extends its lease while nobody waits for the phone.
    /// With a live waiter the end does not move on, «продление при очереди
    /// не задумано» (the owner's word of 2026-11-27), and the take is answered
    /// `kept`; a shorter term may still be asked. A claim from the queue is no
    /// extension: the first take on it starts the term asked for.
    mutating func take(
        _ device: String,
        platform: DevicePlatform,
        by holder: LeaseHolder,
        for term: TimeInterval?,
        apps: [String]?,
        queue: Bool,
        now: Date,
        isLive: (LeaseHolder) -> Bool
    ) -> TakeOutcome {
        tidy(device, now: now, isLive: isLive)
        let until = now.addingTimeInterval(term ?? Self.defaultTerm)

        if let current = leases[device] {
            if current.holder == holder {
                let queued = !current.claim
                    && (queues[device] ?? []).contains { $0.holder != holder }
                var end = queued ? min(until, current.until) : until
                // A holder asked to let go keeps the end it was given.
                if let handover = handovers[device] { end = min(end, handover.until) }
                let extended = DeviceLease(
                    device: device, platform: current.platform, holder: holder,
                    until: end, apps: apps ?? current.apps, takenAt: current.takenAt)
                leases[device] = extended
                removeWaiter(holder, from: device)
                if queued && until > current.until {
                    return .kept(extended, waiting: queues[device] ?? [])
                }
                return .extended(extended)
            }
            return refused(
                device, platform: platform, by: holder, lease: current, queue: queue, now: now)
        }

        let ahead = (queues[device] ?? []).prefix { $0.holder != holder }
        if !ahead.isEmpty {
            return refused(
                device, platform: platform, by: holder, lease: nil, queue: queue, now: now)
        }
        removeWaiter(holder, from: device)
        let lease = DeviceLease(
            device: device, platform: platform, holder: holder,
            until: until, apps: apps ?? [], takenAt: now)
        leases[device] = lease
        return .taken(lease)
    }

    /// Frees a phone. `holder` nil is the owner's hand and frees any lease; a
    /// session frees only its own, and anything else leaves the lease standing
    /// and returns nil. A lease that ran out is taken away too but returns
    /// nil: it was nobody's any more, and `settle` would have taken it.
    ///
    /// A session that does not hold the phone but waits for it leaves the
    /// queue: it needs the phone no more, and a place left standing would be
    /// granted the claim when the phone came free (`waits` tells beforehand).
    ///
    /// The phone is not handed on here: whoever calls `drop` calls `settle`
    /// straight after, which grants the claim to the first live waiter.
    /// `DeviceLeaseDesk` does so in every call. `isLive` is for a lease that
    /// came due before the call, whose queue waits on from then
    /// (`forgiveLateness`).
    mutating func drop(
        _ device: String, by holder: LeaseHolder?, now: Date, isLive: (LeaseHolder) -> Bool
    ) -> DeviceLease? {
        if let holder, leases[device]?.holder != holder {
            removeWaiter(holder, from: device)
            return nil
        }
        guard let current = leases[device] else { return nil }
        forgiveLateness(of: current, now: now, isLive: isLive)
        leases[device] = nil
        // The owner's own hand ends what he asked for; the holder letting go
        // is what the handover waits for, and `settle` completes it.
        if holder == nil { endHandover(device) }
        return current.until > now ? current : nil
    }

    /// Whether `holder` stands in the queue for `device`.
    func waits(_ holder: LeaseHolder, for device: String) -> Bool {
        queues[device]?.contains { $0.holder == holder } == true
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
        _ device: String, platform: DevicePlatform, now: Date, isLive: (LeaseHolder) -> Bool
    ) -> DeviceLease {
        if let standing = leases[device] {
            forgiveLateness(of: standing, now: now, isLive: isLive)
        }
        let current = lease(of: device, now: now)
        endHandover(device)
        let lease = DeviceLease(
            device: device, platform: current?.platform ?? platform, holder: .owner,
            until: now.addingTimeInterval(Self.defaultTerm), apps: [], takenAt: now)
        leases[device] = lease
        return lease
    }

    /// The owner asks the holder of `device` to let it go within `grace`, to
    /// `target`. A holder that is not a live session has nothing to finish:
    /// the phone is seized or dropped at once. Asked again, the end stays and
    /// the target is the latest.
    mutating func handOver(
        _ device: String, to target: HandoverTarget, grace: TimeInterval, now: Date,
        isLive: (LeaseHolder) -> Bool
    ) -> HandOverOutcome {
        guard let current = lease(of: device, now: now) else { return .free }
        if current.holder == .owner || !isLive(current.holder) {
            switch target {
            case .owner:
                return .seized(
                    seize(device, platform: current.platform, now: now, isLive: isLive))
            case .queue:
                forgiveLateness(of: current, now: now, isLive: isLive)
                leases[device] = nil
                endHandover(device)
                return .dropped(current)
            }
        }
        let end = handovers[device]?.until ?? min(current.until, now.addingTimeInterval(grace))
        let cut = DeviceLease(
            device: device, platform: current.platform, holder: current.holder,
            until: end, apps: current.apps, takenAt: current.takenAt, claim: current.claim)
        let handover = LeaseHandover(to: target, until: end)
        leases[device] = cut
        handovers[device] = handover
        handedPlatforms[device] = current.platform
        return .handingOver(cut, handover)
    }

    /// Clears what ran out, and the leases of a holder gone for `goneGrace`,
    /// and hands each free phone with a queue to its first live waiter for
    /// `claim`. Returns the leases it granted.
    @discardableResult
    mutating func settle(now: Date, isLive: (LeaseHolder) -> Bool) -> [DeviceLease] {
        for device in Array(leases.keys) { dropOverdueLease(device, now: now, isLive: isLive) }
        var granted: [DeviceLease] = []
        for device in handovers.keys.sorted() {
            if let lease = completeHandover(device, now: now) { granted.append(lease) }
        }
        for device in queues.keys.sorted() {
            pruneQueue(device, now: now, isLive: isLive)
            guard leases[device] == nil, let first = queues[device]?.first,
                let platform = platforms[device]
            else { continue }
            leases[device] = DeviceLease(
                device: device, platform: platform, holder: first.holder,
                until: now.addingTimeInterval(Self.claim), apps: [], takenAt: now, claim: true)
            removeWaiter(first.holder, from: device)
            granted.append(leases[device]!)
        }
        for device in Array(queues.keys) { holdPlaces(device, now: now) }
        // A count is kept for a holder of something only.
        let holders = Set(leases.values.map(\.holder))
        goneSince = goneSince.filter { holders.contains($0.key) }
        return granted
    }

    /// The sampling cycle's look at the holders: one the tracker no longer
    /// sees is gone from now on, unless it was already; one seen again is
    /// not. `settle` lets a holder's phones go once it has been gone for
    /// `goneGrace`, if it is gone still. The owner is never gone.
    mutating func notice(now: Date, isLive: (LeaseHolder) -> Bool) {
        var gone: [LeaseHolder: Date] = [:]
        for holder in Set(leases.values.map(\.holder)) where holder != .owner && !isLive(holder) {
            gone[holder] = goneSince[holder] ?? now
        }
        goneSince = gone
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
        guard old != new else { return false }
        var changed = false
        for (device, lease) in leases where lease.holder == old && lease.until > now {
            leases[device] = DeviceLease(
                device: device, platform: lease.platform, holder: new,
                until: lease.until, apps: lease.apps, takenAt: lease.takenAt,
                claim: lease.claim)
            changed = true
        }
        for (device, queue) in queues {
            guard let mine = queue.firstIndex(where: { $0.holder == old }) else { continue }
            var next = queue
            let moved = next[mine]
            if let theirs = next.firstIndex(where: { $0.holder == new }) {
                let kept = next[theirs]
                let merged = LeaseWaiter(
                    holder: new, until: max(kept.until, moved.until),
                    since: min(kept.since, moved.since))
                next[min(mine, theirs)] = merged
                next.remove(at: max(mine, theirs))
            } else {
                next[mine] = LeaseWaiter(holder: new, until: moved.until, since: moved.since)
            }
            queues[device] = next
            changed = true
        }
        // A holder waits for no phone it holds: `new` may have queued for its
        // own phone while the phone still stood under `old`, and left there it
        // would be handed the phone back the moment it let go.
        for (device, lease) in leases where lease.holder == new && lease.until > now {
            guard queues[device]?.contains(where: { $0.holder == new }) == true else { continue }
            removeWaiter(new, from: device)
            changed = true
        }
        if changed, let since = goneSince.removeValue(forKey: old) {
            goneSince[new] = min(since, goneSince[new] ?? since)
        }
        return changed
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
    func nextDeadline(isLive: (LeaseHolder) -> Bool) -> Date? {
        let ends = leases.values.map { dueAt($0, isLive: isLive) }
            + queues.values.flatMap { $0.map(\.until) }
        return ends.min()
    }

    /// `device` as a take at `now` finds it: the lease in force, if any, and
    /// the places that still stand, in order. The book is not changed.
    func standing(
        _ device: String, now: Date, isLive: (LeaseHolder) -> Bool
    ) -> (lease: DeviceLease?, queue: [LeaseWaiter]) {
        var tidied = self
        tidied.tidy(device, now: now, isLive: isLive)
        return (tidied.leases[device], tidied.queues[device] ?? [])
    }

    /// The queues as the panel shows them: without the places settle would
    /// throw out, the dead and those whose wait ran out.
    func standingQueues(now: Date, isLive: (LeaseHolder) -> Bool) -> [String: [LeaseWaiter]] {
        queues.compactMapValues { queue in
            let standing = queue.filter { $0.until > now && stands($0, isLive: isLive) }
            return standing.isEmpty ? nil : standing
        }
    }

    // MARK: - Internals

    /// What a take does before it looks at `device`: the lease that came
    /// due goes, a handover whose end passed is completed and the queue is
    /// pruned, as the timer would have done.
    private mutating func tidy(_ device: String, now: Date, isLive: (LeaseHolder) -> Bool) {
        dropOverdueLease(device, now: now, isLive: isLive)
        // A handover whose end passed before the timer settled it is completed
        // first, as the timer would have: otherwise the caller takes the phone
        // with the handover still standing on it, its term cut to an end that
        // has passed and the phone given to the owner after it. A lease this
        // grants is the owner's, and the owner is told nothing.
        _ = completeHandover(device, now: now)
        pruneQueue(device, now: now, isLive: isLive)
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
            until: now.addingTimeInterval(Self.defaultTerm), apps: [], takenAt: now)
        leases[device] = lease
        return lease
    }

    /// Takes away a lease that came due (`dueAt`) by `now`.
    private mutating func dropOverdueLease(
        _ device: String, now: Date, isLive: (LeaseHolder) -> Bool
    ) {
        guard let lease = leases[device], dueAt(lease, isLive: isLive) <= now else { return }
        forgiveLateness(of: lease, now: now, isLive: isLive)
        leases[device] = nil
    }

    /// When a lease's phone comes due for its queue: at the end of its term,
    /// or `goneGrace` after its holder was found gone, if that is sooner and
    /// the holder is gone still.
    private func dueAt(_ lease: DeviceLease, isLive: (LeaseHolder) -> Bool) -> Date {
        guard lease.holder != .owner, let since = goneSince[lease.holder], !isLive(lease.holder)
        else { return lease.until }
        return min(lease.until, since.addingTimeInterval(Self.goneGrace))
    }

    /// The queue of a lease that came due before `now` waits on from where it
    /// stood then: the time the desk was late by, a Mac asleep, is not taken
    /// from the waiters. The owner's word of 2026-11-28, «Отдать ждавшему»:
    /// the phone goes to the first live one who was waiting when the term
    /// came. Every place moves on by the same lateness, so one whose wait
    /// had run out before then is still out.
    private mutating func forgiveLateness(
        of lease: DeviceLease, now: Date, isLive: (LeaseHolder) -> Bool
    ) {
        let late = now.timeIntervalSince(dueAt(lease, isLive: isLive))
        guard late > 0, let queue = queues[lease.device] else { return }
        queues[lease.device] = queue.map {
            LeaseWaiter(holder: $0.holder, until: $0.until.addingTimeInterval(late), since: $0.since)
        }
    }

    /// A place in the queue of a leased phone does not run out before the
    /// lease, and the claim after it: a waiter need not work its wait out from
    /// another's term (tracker task 46, 2026-12-01). A lease begun while others
    /// wait (a claim handed out, the first take on it, the owner's hand) holds
    /// their places on too.
    private mutating func holdPlaces(_ device: String, now: Date) {
        guard let lease = lease(of: device, now: now), let queue = queues[device] else { return }
        let end = lease.until.addingTimeInterval(Self.claim)
        queues[device] = queue.map {
            $0.until >= end ? $0 : LeaseWaiter(holder: $0.holder, until: end, since: $0.since)
        }
    }

    /// Throws out the dead and those whose wait ran out; order is kept.
    private mutating func pruneQueue(
        _ device: String, now: Date, isLive: (LeaseHolder) -> Bool
    ) {
        guard let queue = queues[device] else { return }
        setQueue(queue.filter { $0.until > now && stands($0, isLive: isLive) }, for: device)
    }

    /// Whether a waiter is still there to be handed a phone.
    private func stands(_ waiter: LeaseWaiter, isLive: (LeaseHolder) -> Bool) -> Bool {
        waiter.holder == .owner || isLive(waiter.holder)
    }

    private mutating func removeWaiter(_ holder: LeaseHolder, from device: String) {
        guard let queue = queues[device] else { return }
        setQueue(queue.filter { $0.holder != holder }, for: device)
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
    private mutating func refused(
        _ device: String, platform: DevicePlatform, by holder: LeaseHolder,
        lease: DeviceLease?, queue: Bool, now: Date
    ) -> TakeOutcome {
        guard queue else { return .held(lease, waiting: queues[device] ?? []) }
        var waiting = queues[device] ?? []
        if !waiting.contains(where: { $0.holder == holder }) {
            waiting.append(
                LeaseWaiter(holder: holder, until: now.addingTimeInterval(Self.claim), since: now))
        }
        queues[device] = waiting
        platforms[device] = platform
        // As settle would: the answer shows the place as it stands.
        holdPlaces(device, now: now)
        let place = (waiting.firstIndex { $0.holder == holder } ?? waiting.count - 1) + 1
        return .queued(place: place, waiting: queues[device] ?? waiting)
    }
}
