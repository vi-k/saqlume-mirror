import Foundation

/// What `drop_device` on a named phone did: let go of the caller's lease (nil
/// when there was none of the caller's standing), or took the caller's place
/// in the phone's queue.
enum DeviceDrop: Equatable, Sendable {
    case dropped(DeviceLease?)
    case unqueued
}

/// A call about one phone whose decision stands but whose row did not reach
/// the store. `take`, `drop`, `dropOrUnqueue`, `seize`, `handOver` and
/// `dropOnly` throw it in place of their outcome, which it carries, so the
/// route can answer what was decided and say it was not saved. A bare error
/// left the caller not knowing whether it held the phone, waited for it or
/// found it held (the lease store model's `NoBlindAnswer`).
struct DeviceLeaseUnsaved<Outcome: Sendable>: Error {
    let outcome: Outcome
    /// The store's failure.
    let cause: any Error

    func map<Other: Sendable>(_ transform: (Outcome) -> Other) -> DeviceLeaseUnsaved<Other> {
        DeviceLeaseUnsaved<Other>(outcome: transform(outcome), cause: cause)
    }
}

/// The one place where phone leases are decided, in order.
///
/// The rules live in `DeviceLeaseBook`; the desk owns a book beside its store
/// and a timer. Every call mutates the book synchronously, so two takes at once
/// meet one after the other and have one winner, then writes what changed to the
/// store and wakes `changes()`. The timer is the reason the desk is more than a
/// lock: a lease that runs out while others queue must pass the phone on though
/// nobody asks, so one task sleeps until `book.nextDeadline(isLive:)` and
/// settles. The sampling cycle settles it too (`tick()`), so a waiter that
/// died goes within a cycle, and the timer no longer wakes for it; and the
/// cycle says which holders are gone, whose phones go `goneGrace` later.
///
/// The queue is not stored: after `load()` it is empty. A claim is, with its
/// lease.
actor DeviceLeaseDesk {
    private let store: any DeviceLeaseStore
    private let clock: @Sendable () -> Date
    private let isLive: @Sendable (LeaseHolder) -> Bool
    /// Whether two ids are one session now (`caller(_:at:)`): a Codex
    /// window's threads, and the old and new id of a session the cycle is
    /// handing on. Read at every call, as `isLive` is.
    private let oneCaller: @Sendable (LeaseHolder, LeaseHolder) -> Bool
    private let sleeper: @Sendable (Duration) async throws -> Void
    /// Told of every lease the desk gave out by itself — from the queue, or
    /// to the owner at the end of a handover — so the new holder can be told.
    private let granted: @Sendable ([DeviceLease]) -> Void

    /// Read by tests that compare the desk with the lease model step by step.
    private(set) var book = DeviceLeaseBook()
    private var timer: Task<Void, Never>?
    /// Tells a timer that was replaced while it slept that its turn has passed.
    private var timerGeneration = 0
    private var changeContinuation: AsyncStream<Void>.Continuation?
    /// The last queued batch of store writes. Each batch waits for the one
    /// before it, so the store sees writes in the order the desk decided them
    /// and never an older decision after a newer one.
    private var writeTail: Task<Void, Error>?
    /// The phones whose last write failed: the next batch writes them again,
    /// as the book has them then, whether or not they changed.
    private var unwritten: Set<String> = []
    /// The deadline the timer sleeps until, so a call that moves nothing
    /// leaves the same sleep running. A test reads it to know whether the
    /// timer would have woken by now.
    private(set) var armedDeadline: Date?
    /// How many times a timer woke, settled and wrote: a test that lets the
    /// timer's sleep end waits for this to move instead of polling the book.
    private(set) var timerTurns = 0
    /// When this desk began, which is when the helper started. A tracker that
    /// has just started may not see every session yet, so nobody is counted
    /// gone (`DeviceLeaseBook.notice`) until `goneGrace` after it: the
    /// owner's word of 2026-11-28, «первые минуты после перезапуска helper
    /// не в счёт».
    private let startedAt: Date
    /// Every id `rekey` handed on since the helper started, to the id it
    /// lives under now. `take_device` names its caller two awaits before it
    /// reaches the desk, so a call named by the old id can come after the
    /// cycle's `rekey`; it is taken for the new id, or the lease would stand
    /// under an id that is dead once the cycle ends (the lease model's
    /// forgetful.cfg). Kept in memory only, as the queue is.
    private var handedOn: [LeaseHolder: LeaseHolder] = [:]
    /// Whether the last `load()` failed to read the store. The sampling
    /// cycle then calls it again until it reads (the lease store model's
    /// load_fails.cfg): the rows the last run left would otherwise stay in
    /// the store unknown to the book, and come back at the next start even
    /// if their holders let them go meanwhile.
    private(set) var unread = false
    /// The phones the desk decided anything about before a `load()` read the
    /// store, a decision that changed nothing included: their rows are the
    /// book's to write, not the store's to give. Nil once the store is read.
    private var decided: Set<String>? = []

    init(
        store: any DeviceLeaseStore,
        clock: @escaping @Sendable () -> Date,
        isLive: @escaping @Sendable (LeaseHolder) -> Bool,
        oneCaller: @escaping @Sendable (LeaseHolder, LeaseHolder) -> Bool = { _, _ in false },
        sleeper: @escaping @Sendable (Duration) async throws -> Void = {
            try await Task.sleep(for: $0)
        },
        granted: @escaping @Sendable ([DeviceLease]) -> Void = { _ in }
    ) {
        self.store = store
        self.clock = clock
        self.isLive = isLive
        self.oneCaller = oneCaller
        self.sleeper = sleeper
        self.granted = granted
        self.startedAt = clock()
    }

    deinit {
        timer?.cancel()
        changeContinuation?.finish()
    }

    /// Reads the leases the last run left. Those that ran out meanwhile are
    /// removed from the store at once; the queue starts empty.
    ///
    /// A read that fails leaves the book as it is and `unread` set, and the
    /// desk works on: leasing does not wait on the store. Read again later,
    /// the store is laid over the book: a row of a phone the desk decided
    /// nothing about since it began comes into the book, under the id its
    /// holder was handed on to; on a phone it decided the book has the
    /// newer word, and a row that differs is written again. The read is
    /// awaited, so calls come between it and the laying over; a call there
    /// is a decision like any other. A desk that has read the store does not
    /// read it again: the book is newer than any row.
    func load() async throws {
        guard decided != nil else { return }
        let rows: [DeviceLease]
        do {
            rows = try await store.all()
        } catch {
            unread = true
            throw error
        }
        // Read after the await: what was decided while the store was read
        // counts, and a load that ran meanwhile has laid the store over.
        guard let mine = decided else { return }
        let before = book
        var read: [String: DeviceLease] = [:]
        for row in rows { read[row.device] = row }
        // The store holds what was just read for the phones nobody decided,
        // and what settle removes from those is measured against that.
        var written = before.leases
        for (device, row) in read where !mine.contains(device) {
            written[device] = row
            book.adopt(row.holder == current(row.holder) ? row : DeviceLease(
                device: row.device, platform: row.platform, holder: current(row.holder),
                until: row.until, apps: row.apps, takenAt: row.takenAt, claim: row.claim))
        }
        for device in mine where read[device] != book.leases[device] {
            unwritten.insert(device)
        }
        decided = nil
        unread = false
        settle(now: clock())
        try await commit(from: before, written: written)
    }

    /// The sampling cycle's turn at the desk: says which holders are gone,
    /// once the helper has run for `goneGrace`, settles the book as the timer
    /// would and writes again what failed to be written.
    func tick() async throws {
        let before = book
        let now = clock()
        if now.timeIntervalSince(startedAt) >= DeviceLeaseBook.goneGrace {
            book.notice(now: now, isLive: isLive)
        }
        settle(now: now)
        try await commit(from: before)
    }

    /// Ends every lease `unwanted` picks, with its queue and hand-over, and
    /// returns them: the phone goes to nobody (`DeviceLeaseBook.forget`).
    /// For leases a newer build no longer honours: one on an emulator's port
    /// is the first.
    func dropLeases(
        where unwanted: @Sendable (DeviceLease) -> Bool
    ) async throws -> [DeviceLease] {
        let before = book
        let now = clock()
        let gone = book.leases.values.filter(unwanted).sorted { $0.device < $1.device }
        for lease in gone { _ = book.forget(lease.device, now: now) }
        settle(now: now)
        try await commit(from: before)
        return gone
    }

    /// Finds the phone the agent means among the ones the helper knows.
    ///
    /// No name: the one connected phone, otherwise `whichDevice` with the
    /// connected ones (none or several are both a question for the agent). A
    /// name matches a key first, then any of the `names`; a name nobody knows
    /// is nil. `holder` is not used by the rules today; it is in the signature
    /// so that a later preference (the holder's own phone) needs no new route.
    func resolve(
        _ name: String?, among phones: [LeasablePhone], holder: LeaseHolder?
    ) throws -> LeasablePhone? {
        guard let name else {
            let connected = phones.filter(\.connected)
            if connected.count == 1 { return connected[0] }
            throw DeviceChoiceError.whichDevice(candidates: connected.map(\.key).sorted())
        }
        return phones.first { $0.key == name } ?? phones.first { $0.names.contains(name) }
    }

    func take(
        _ phone: LeasablePhone, by holder: LeaseHolder, for term: TimeInterval?,
        apps: [String]?, queue: Bool
    ) async throws -> TakeOutcome {
        let before = book
        let now = clock()
        let outcome = book.take(
            phone.key, platform: phone.platform, by: caller(holder, at: phone.key), for: term,
            apps: apps, queue: queue, now: now, isLive: isLive)
        settle(now: now)
        return try await commit(answering: outcome, from: before, own: phone.key)
    }

    /// Frees `device` (a key, already resolved) and hands it to the first live
    /// waiter. `holder` nil is the owner's hand and frees any lease.
    func drop(device: String, by holder: LeaseHolder?) async throws -> DeviceLease? {
        do {
            return Self.lease(of: try await dropOrUnqueue(device: device, by: holder))
        } catch let unsaved as DeviceLeaseUnsaved<DeviceDrop> {
            throw unsaved.map(Self.lease(of:))
        }
    }

    private static func lease(of drop: DeviceDrop) -> DeviceLease? {
        switch drop {
        case let .dropped(lease): lease
        case .unqueued: nil
        }
    }

    /// `drop`, telling apart a session that let go of no lease but left the
    /// queue for `device`.
    func dropOrUnqueue(device: String, by holder: LeaseHolder?) async throws -> DeviceDrop {
        let before = book
        let now = clock()
        let who = holder.map { caller($0, at: device) }
        let waiting = who.map { book.leases[device]?.holder != $0 && book.waits($0, for: device) }
        let dropped = book.drop(device, by: who, now: now, isLive: isLive)
        settle(now: now)
        let outcome: DeviceDrop = waiting == true ? .unqueued : .dropped(dropped)
        return try await commit(answering: outcome, from: before, own: device)
    }

    /// The owner's «Забрать»: the phone is his now, whoever held it.
    func seize(device: String, platform: DevicePlatform) async throws -> DeviceLease {
        let before = book
        let now = clock()
        let lease = book.seize(device, platform: platform, now: now, isLive: isLive)
        settle(now: now)
        return try await commit(answering: lease, from: before, own: device)
    }

    /// The owner's «Забрать после» and «Отпустить» on a session's phone: the
    /// holder has `handoverGrace` to finish, then the phone goes to `target`.
    func handOver(device: String, to target: HandoverTarget) async throws -> HandOverOutcome {
        let before = book
        let now = clock()
        let outcome = book.handOver(
            device, to: target, grace: DeviceLeaseBook.handoverGrace, now: now, isLive: isLive)
        settle(now: now)
        return try await commit(answering: outcome, from: before, own: device)
    }

    /// The handovers under way, by phone.
    func handovers() -> [String: LeaseHandover] { book.handovers }

    /// `drop_device` without a `device`: the holder's only lease, its other
    /// ids' (`oneCaller`) counted. None is a success with nothing dropped;
    /// several are a question.
    func dropOnly(by caller: LeaseHolder) async throws -> Result<DeviceLease?, DeviceChoiceError> {
        let holder = current(caller)
        let now = clock()
        let own = book.leases.values.filter {
            ($0.holder == holder || oneCaller(holder, $0.holder)) && $0.until > now
        }
        switch own.count {
        case 0:
            return .success(nil)
        case 1:
            do {
                return .success(try await drop(device: own[0].device, by: holder))
            } catch let unsaved as DeviceLeaseUnsaved<DeviceLease?> {
                throw unsaved.map { Result<DeviceLease?, DeviceChoiceError>.success($0) }
            }
        default:
            return .failure(.whichDevice(candidates: own.map(\.device).sorted()))
        }
    }

    /// Hands what `old` holds and waits for to `new`: the same session under
    /// another id. Returns whether anything moved; nothing moved writes
    /// nothing and wakes nobody. Either way the desk remembers the hand-over,
    /// so a call named by `old` that is still on its way lands under `new`.
    func rekey(from old: LeaseHolder, to new: LeaseHolder) async throws -> Bool {
        for (id, to) in handedOn where to == old { handedOn[id] = new }
        handedOn[old] = new
        handedOn.removeValue(forKey: new)
        let before = book
        let now = clock()
        guard book.rename(old, to: new, now: now) else { return false }
        settle(now: now)
        try await commit(from: before)
        return true
    }

    /// The id the desk holds `holder`'s leases under now: the last one
    /// `rekey` handed it on to, or itself.
    func current(_ holder: LeaseHolder) -> LeaseHolder { handedOn[holder] ?? holder }

    /// The id a call of `holder` about `device` is made under: `current`,
    /// unless another id of the same session (`oneCaller`) holds the phone
    /// in force or waits for it, as a take would find it; then that id. A
    /// Codex window stands on its old thread beside the new one after
    /// `/new`, its lease still under the old: taken again from the new
    /// thread, the phone is its own, not another's to queue behind, and it
    /// lets go of it from either (the lease model's `Own`, two_callers.cfg).
    func caller(_ holder: LeaseHolder, at device: String) -> LeaseHolder {
        let me = current(holder)
        let (lease, queue) = book.standing(device, now: clock(), isLive: isLive)
        if let lease, lease.holder != me, oneCaller(me, lease.holder) { return lease.holder }
        let place = queue.first { $0.holder != me && oneCaller(me, $0.holder) }
        return place?.holder ?? me
    }

    /// The ids `rekey` handed on, which the desk still reads as their new ones.
    var handedOnHolders: [LeaseHolder] { Array(handedOn.keys) }

    /// Stops reading `holders` as the ids they were handed on to: each is a
    /// session of its own again, as when `/resume` opens an old conversation
    /// in another process.
    func forgetHandOvers(of holders: Set<LeaseHolder>) {
        for holder in holders { handedOn.removeValue(forKey: holder) }
    }

    /// The book as the helper shows it: the leases in force, the queues and
    /// the hand-overs under way.
    typealias Book = (
        leases: [DeviceLease], queues: [String: [LeaseWaiter]], handovers: [String: LeaseHandover]
    )

    /// The leases in force (one that ran out and awaits the timer is not
    /// shown), the places in the queues that still stand (not the dead, nor
    /// those whose wait ran out) and the hand-overs, as they stand.
    func snapshot() -> Book {
        let now = clock()
        let leases = book.leases.values.filter { $0.until > now }.sorted { $0.device < $1.device }
        return (leases, book.standingQueues(now: now, isLive: isLive), book.handovers)
    }

    /// A stream that yields after every change of the book, so the daemon can
    /// publish a new snapshot; a call that changed nothing wakes nobody. It
    /// serves one subscriber: asking again ends the earlier stream.
    /// Yields coalesce; a slow reader sees one wake for several changes and
    /// reads `snapshot()`.
    func changes() -> AsyncStream<Void> {
        changeContinuation?.finish()
        let (stream, continuation) = AsyncStream<Void>.makeStream(
            bufferingPolicy: .bufferingNewest(1))
        changeContinuation = continuation
        return stream
    }

    // MARK: - Internals

    /// The book's `settle`, with what it gave out told to `granted`.
    private func settle(now: Date) {
        let given = book.settle(now: now, isLive: isLive)
        if !given.isEmpty { granted(given) }
    }

    /// Writes the leases that differ from `written` (the book's before the
    /// call, unless the store is known to hold something else) and those whose
    /// last write failed, wakes the subscriber if the book changed and re-arms
    /// the timer. The timer and the wake come first and survive a failed
    /// write, because the book has already changed.
    ///
    /// The difference is worked out here, without a suspension, and written by a
    /// task chained behind the previous batch: while this call waits on the
    /// store, another may change the book, and its writes must land after ours,
    /// not between them. A write that fails does not stop the batch: the rest
    /// are written, the phone is kept in `unwritten` for the next batch, and the
    /// first failure is thrown at the end.
    ///
    /// `own` is the phone the call is about: then only its failed write is
    /// thrown. The batch also writes again the phones an earlier batch failed
    /// to write, and the phones `settle` moved on the way; their failed writes
    /// are the cycle's to report, and a call told its decision was not saved
    /// for another phone's row would be told wrong (the lease store model's
    /// `code_alarm.cfg`). Nil, for the cycle, the timer and the calls about
    /// many phones, throws any failure.
    private func commit(
        from before: DeviceLeaseBook, written: [String: DeviceLease]? = nil,
        own: String? = nil
    ) async throws {
        let stored = written ?? before.leases
        let after = book.leases
        rearm()
        if book != before { changeContinuation?.yield() }
        let changed = Set(stored.keys).union(after.keys).filter { stored[$0] != after[$0] }
        decided?.formUnion(changed)
        if let own { decided?.insert(own) }
        let devices = changed.union(unwritten).sorted()
        if devices.isEmpty { return }
        let saves = devices.compactMap { after[$0] }
        let deletes = devices.filter { after[$0] == nil }
        let previous = writeTail
        let store = self.store
        let next = Task<Void, Error> { [weak self] in
            _ = await previous?.result
            var failure: (any Error)?
            func failed(_ device: String, _ error: any Error) {
                if own == nil || own == device { failure = failure ?? error }
            }
            for lease in saves {
                do {
                    try await store.save(lease)
                    await self?.wrote(lease.device, failed: false)
                } catch {
                    await self?.wrote(lease.device, failed: true)
                    failed(lease.device, error)
                }
            }
            for device in deletes {
                do {
                    try await store.delete(device: device)
                    await self?.wrote(device, failed: false)
                } catch {
                    await self?.wrote(device, failed: true)
                    failed(device, error)
                }
            }
            if let failure { throw failure }
        }
        writeTail = next
        try await next.value
    }

    /// `commit` for a call about the phone `own`: the call's outcome, or
    /// `DeviceLeaseUnsaved` with it when the phone's row was not written.
    private func commit<Outcome: Sendable>(
        answering outcome: Outcome, from before: DeviceLeaseBook, own: String
    ) async throws -> Outcome {
        do {
            try await commit(from: before, own: own)
        } catch {
            throw DeviceLeaseUnsaved(outcome: outcome, cause: error)
        }
        return outcome
    }

    /// Batches run one after another, so the last word on a phone is its
    /// latest batch's.
    private func wrote(_ device: String, failed: Bool) {
        if failed { unwritten.insert(device) } else { unwritten.remove(device) }
    }

    private func rearm() {
        let deadline = book.nextDeadline(isLive: isLive)
        if timer != nil, deadline == armedDeadline { return }
        timer?.cancel()
        timer = nil
        timerGeneration += 1
        armedDeadline = deadline
        guard let deadline else { return }
        let generation = timerGeneration
        let wait = max(0, deadline.timeIntervalSince(clock()))
        let sleeper = self.sleeper
        timer = Task { [weak self] in
            if wait > 0 {
                do { try await sleeper(.seconds(wait)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            await self?.timerFired(generation: generation)
        }
    }

    private func timerFired(generation: Int) async {
        defer { timerTurns += 1 }
        guard generation == timerGeneration else { return }
        // This is the timer task itself; `commit` re-arms and must not cancel
        // the task whose store writes it is about to await.
        timer = nil
        let before = book
        settle(now: clock())
        // A write that fails here has nowhere to answer: the phone stays in
        // `unwritten`, and the next call or the cycle's `tick()` writes it.
        try? await commit(from: before)
    }
}
