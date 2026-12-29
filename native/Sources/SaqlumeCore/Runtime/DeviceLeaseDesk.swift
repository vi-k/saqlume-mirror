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
/// A phone's queue is stored with its lease, and a claim is a lease: a restart
/// takes nobody's place (task 467). What is not stored is the owner's request
/// to let a phone go and the count of a holder gone.
actor DeviceLeaseDesk {
    private let store: any DeviceLeaseStore
    private let clock: @Sendable () -> Date
    private let isLive: @Sendable (LeaseHolder) -> Bool
    /// Whether two ids are one session now (`caller(_:at:)`): a Codex
    /// window's threads, and the old and new id of a session the cycle is
    /// handing on. Read at every call, as `isLive` is.
    private let oneCaller: @Sendable (LeaseHolder, LeaseHolder) -> Bool
    /// Whether a process runs, by the cycle's table: a holder whose process
    /// runs is that process's alone (`heldBy`, task 179).
    private let isRunning: @Sendable (ProcessIdentity) -> Bool
    /// What became of a session whose process is gone, and whether the
    /// window is there to bring it back (task 480). Read at every call.
    private let fate: @Sendable (LeaseHolder) -> LeaseFate
    private let window: @Sendable () -> LeaseWindow
    /// Whether a device can be used now (`LeaseSleepers.reaches`). Read at
    /// every call.
    private let reaches: @Sendable (String) -> Bool?
    private let sleeper: @Sendable (Duration) async throws -> Void
    /// Told of every lease the desk gave out by itself — from the queue, or
    /// to the owner at the end of a handover — so the new holder can be told.
    /// With each phone, whether it is one of several its session named
    /// (`LeaseWaiter.among`).
    private let granted: @Sendable ([(lease: DeviceLease, ofSeveral: Bool)]) -> Void
    /// Told of every phone taken back from a sleeping session it was handed
    /// to, whose place stands again: what it was told of the phone is not so.
    private let returned: @Sendable ([DeviceLease]) -> Void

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
    /// не в счёт». A place read from the store stands as long for a session
    /// not found yet (`DeviceLeaseBook.unfound`).
    private let startedAt: Date
    /// The id each process `rekey` renamed goes by now, and the ids it left,
    /// while it runs. A call names its caller two awaits before it reaches
    /// the desk, so one under an id the process left with `/clear` can come
    /// after the cycle's `rekey`; what it takes then stands under the id the
    /// process goes by, not under one no conversation answers to (the lease
    /// model's forgetful.cfg). A call under an id the process has not left
    /// keeps it: an early one under the id after a `/clear` the cycle has
    /// not renamed yet. By the process, not the id: a conversation
    /// `/resume`d under the old id in another process is not renamed (task
    /// 179).
    private var ids: [ProcessIdentity: (now: LeaseHolder, left: Set<LeaseHolder>)] = [:]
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
        isRunning: @escaping @Sendable (ProcessIdentity) -> Bool = { _ in true },
        fate: @escaping @Sendable (LeaseHolder) -> LeaseFate = { _ in .gone },
        window: @escaping @Sendable () -> LeaseWindow = { .open },
        sleeper: @escaping @Sendable (Duration) async throws -> Void = {
            try await Task.sleep(for: $0)
        },
        reaches: @escaping @Sendable (String) -> Bool? = { _ in true },
        granted: @escaping @Sendable ([(lease: DeviceLease, ofSeveral: Bool)]) -> Void = { _ in },
        returned: @escaping @Sendable ([DeviceLease]) -> Void = { _ in }
    ) {
        self.store = store
        self.clock = clock
        self.isLive = isLive
        self.oneCaller = oneCaller
        self.isRunning = isRunning
        self.fate = fate
        self.window = window
        self.sleeper = sleeper
        self.reaches = reaches
        self.granted = granted
        self.returned = returned
        self.startedAt = clock()
    }

    deinit {
        timer?.cancel()
        changeContinuation?.finish()
    }

    /// Reads the leases and the queues the last run left. Leases that ran out
    /// meanwhile are removed from the store at once. No phone is handed to a
    /// waiter here: who of them runs, the cycle says (`tick`).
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
        let rows: [DeviceLeaseRecord]
        do {
            rows = try await store.records()
        } catch {
            unread = true
            throw error
        }
        // Read after the await: what was decided while the store was read
        // counts, and a load that ran meanwhile has laid the store over.
        guard let mine = decided else { return }
        let before = book
        let now = clock()
        var read: [String: DeviceLeaseRecord] = [:]
        for row in rows { read[row.device] = row }
        // The store holds what was just read for the phones nobody decided,
        // and what settle removes from those is measured against that.
        var written = before.records
        for (device, row) in read where !mine.contains(device) {
            written[device] = row
            book.adopt(
                handedOn(row), now: now, unfoundUntil: startedAt.addingTimeInterval(book.terms.gone))
        }
        for device in mine where (read[device] ?? DeviceLeaseRecord(device: device)) != book.record(of: device) {
            unwritten.insert(device)
        }
        decided = nil
        unread = false
        settle(now: now)
        try await commit(from: before, written: written)
    }

    /// `row` with its holder and its waiters under the ids `rekey` handed them
    /// on to while the store was unread.
    private func handedOn(_ row: DeviceLeaseRecord) -> DeviceLeaseRecord {
        var row = row
        if let lease = row.lease { row.lease?.holder = current(lease.holder, process: lease.process) }
        row.queue = row.queue.map {
            LeaseWaiter(
                holder: current($0.holder, process: $0.process), until: $0.until, since: $0.since,
                process: $0.process, among: $0.among)
        }
        return row
    }

    /// The owner's times (task 562): the holders already gone are judged by the
    /// new one at once.
    func setTerms(_ terms: DeviceLeaseTerms) async throws {
        guard book.terms != terms else { return }
        let before = book
        book.terms = terms
        settle(now: clock())
        try await commit(from: before)
    }

    /// The sampling cycle's turn at the desk: finds the waiters a start left
    /// unfound, says which holders are gone, once the helper has run for
    /// `goneGrace`, settles the book as the timer would and writes again what
    /// failed to be written.
    func tick() async throws {
        let before = book
        let now = clock()
        book.look(isLive: isLive, sleepers: sleepers)
        if now.timeIntervalSince(startedAt) >= book.terms.gone {
            book.notice(now: now, isLive: isLive, running: isRunning)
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

    /// [process] is the root of the caller's process, when known: the
    /// phone held, or waited for, under the caller's id by another running
    /// process — the conversation `/resume`d beside it — is that process's,
    /// and the caller finds it `held` (`heldBy`, task 179).
    func take(
        _ phone: LeasablePhone, by holder: LeaseHolder, process: ProcessIdentity? = nil,
        for term: TimeInterval?, apps: [String]?, queue: Bool
    ) async throws -> TakeOutcome {
        let now = clock()
        if foreign(holder, at: phone.key, process: process) {
            let (lease, waiting) = book.standing(
                phone.key, now: now, isLive: isLive, running: isRunning, sleepers: sleepers)
            return .held(lease, waiting: waiting)
        }
        let before = book
        let outcome = book.take(
            phone.key, platform: phone.platform, by: caller(holder, at: phone.key, process: process),
            process: process, for: term, apps: apps, queue: queue, now: now, isLive: isLive, running: isRunning,
            sleepers: sleepers)
        settle(now: now)
        return try await commit(answering: outcome, from: before, own: [phone.key])
    }

    /// `take` of any one of `phones`, in the order named (task 549): the
    /// first the caller can have, or a place in the queue of each
    /// (`DeviceLeaseBook.takeAny`).
    func take(
        anyOf phones: [LeasablePhone], by holder: LeaseHolder, process: ProcessIdentity? = nil,
        for term: TimeInterval?, apps: [String]?, queue: Bool
    ) async throws -> AnyTakeOutcome {
        let now = clock()
        let named = current(holder, process: process)
        // What another id of the caller holds or waits for among them is the
        // caller's, as in `take`; the request goes on under the one it stands
        // under.
        let earlier = phones.map { caller(holder, at: $0.key, process: process) }.first { $0 != named }
        let ids = [earlier, named].compactMap { $0 }
        let wished = phones.map {
            LeaseWish(
                key: $0.key, platform: $0.platform, reachable: $0.connected,
                foreign: foreign(ids, at: $0.key, process: process))
        }
        let before = book
        let outcome = book.takeAny(
            wished, by: ids[0], also: Array(ids.dropFirst()), process: process, for: term, apps: apps, queue: queue, now: now,
            isLive: isLive, running: isRunning, sleepers: sleepers)
        settle(now: now)
        return try await commit(answering: outcome, from: before, own: Set(phones.map(\.key)))
    }

    /// Frees `device` (a key, already resolved) and hands it to the first live
    /// waiter. `holder` nil is the owner's hand and frees any lease.
    /// [process] is the root of the caller's process, when known (`take`).
    func drop(
        device: String, by holder: LeaseHolder?, process: ProcessIdentity? = nil
    ) async throws -> DeviceLease? {
        do {
            return Self.lease(of: try await dropOrUnqueue(device: device, by: holder, process: process))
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
    func dropOrUnqueue(
        device: String, by holder: LeaseHolder?, process: ProcessIdentity? = nil
    ) async throws -> DeviceDrop {
        let before = book
        let now = clock()
        if let holder {
            book.comeBack(
                current(holder, process: process), in: process, leases: false, now: now, running: isRunning)
        }
        if let holder, foreign(holder, at: device, process: process),
            !book.waits(caller(holder, at: device, process: process), process: process, for: device)
        {
            return try await commit(answering: .dropped(nil), from: before, own: [device])
        }
        let who = holder.map { caller($0, at: device, process: process) }
        let waiting = who.map { who in
            !book.holds(device, who, process: process, running: isRunning)
                && book.waits(who, process: process, for: device)
        }
        let dropped = book.drop(device, by: who, process: process, now: now, isLive: isLive, running: isRunning)
        settle(now: now)
        let outcome: DeviceDrop = waiting == true ? .unqueued : .dropped(dropped)
        return try await commit(answering: outcome, from: before, own: [device])
    }

    /// The owner's «Забрать»: the phone is his now, whoever held it.
    func seize(device: String, platform: DevicePlatform) async throws -> DeviceLease {
        let before = book
        let now = clock()
        let lease = book.seize(device, platform: platform, now: now, isLive: isLive, running: isRunning)
        settle(now: now)
        return try await commit(answering: lease, from: before, own: [device])
    }

    /// The same, when the phone's lease is still the one the owner's question
    /// named: taken at [shown], or none for nil. Nil when it is another by
    /// now, and nothing changed (task 606). One step with the seizing, so no
    /// take comes between.
    func seize(
        device: String, platform: DevicePlatform, asTakenAt shown: Date?
    ) async throws -> (lease: DeviceLease, before: DeviceLease?)? {
        let standing = book.lease(of: device, now: clock())
        switch (standing, shown) {
        case (nil, nil): break
        // The window has the moment to the millisecond.
        case let (standing?, shown?) where abs(standing.takenAt.timeIntervalSince(shown)) < 0.005: break
        default: return nil
        }
        do {
            return (try await seize(device: device, platform: platform), standing)
        } catch let unsaved as DeviceLeaseUnsaved<DeviceLease> {
            throw unsaved.map { Optional(($0, standing)) }
        }
    }

    /// Ends the owner's lease taken at [takenAt] and no other: they may have
    /// taken the device again since.
    func endOwners(device: String, takenAt: Date) async throws {
        guard let lease = book.leases[device], lease.holder == .owner, lease.takenAt == takenAt else { return }
        _ = try await drop(device: device, by: nil)
    }

    /// The owner's «Забрать после» and «Отпустить» on a session's phone: the
    /// holder has `handoverGrace` to finish, then the phone goes to `target`.
    func handOver(device: String, to target: HandoverTarget) async throws -> HandOverOutcome {
        let before = book
        let now = clock()
        let outcome = book.handOver(
            device, to: target, grace: book.terms.handover, now: now, isLive: isLive, running: isRunning)
        settle(now: now)
        return try await commit(answering: outcome, from: before, own: [device])
    }

    /// Whether the phone was handed to its holder as one of several it named.
    func isOfSeveral(_ lease: DeviceLease) -> Bool { !book.others(of: lease).isEmpty }

    /// The handovers under way, by phone.
    func handovers() -> [String: LeaseHandover] { book.handovers }

    /// `drop_device` without a `device`: the holder's only lease, its other
    /// ids' (`oneCaller`) counted. None is a success with nothing dropped;
    /// several are a question.
    func dropOnly(
        by caller: LeaseHolder, process: ProcessIdentity? = nil
    ) async throws -> Result<DeviceLease?, DeviceChoiceError> {
        let holder = current(caller, process: process)
        let now = clock()
        let own = book.leases.values.filter {
            $0.until > now
                && ($0.holder == holder
                    ? !runsElsewhere($0.process, than: process) : mine($0.holder, $0.process, holder, process))
        }
        switch own.count {
        case 0:
            return .success(nil)
        case 1:
            do {
                return .success(try await drop(device: own[0].device, by: holder, process: process))
            } catch let unsaved as DeviceLeaseUnsaved<DeviceLease?> {
                throw unsaved.map { Result<DeviceLease?, DeviceChoiceError>.success($0) }
            }
        default:
            return .failure(.whichDevice(candidates: own.map(\.device).sorted()))
        }
    }

    /// Hands what `old` of [process] holds and waits for to `new`: the same
    /// process under another id (`/clear`, a `/resume` in place). What
    /// moves is what `heldBy` gives the caller `old` of [process]: the
    /// process's own under any id, and under `old` what a process gone, or
    /// none, held. Returns whether anything moved; nothing moved writes
    /// nothing and wakes nobody. A call under `old` still on its way is the
    /// holder's by the process (`caller(_:at:process:)`); no hand-over is
    /// kept. [bare] false keeps where it is what stands under `old` with no
    /// process, a lease of an older build: another running process carries
    /// `old` too, and which of the two it was, nothing says. It is taken
    /// up by the first call under `old` (`heldBy`), not handed to [process]
    /// (task 179).
    func rekey(
        from old: LeaseHolder, to new: LeaseHolder, process: ProcessIdentity? = nil, bare: Bool = true
    ) async throws -> Bool {
        let before = book
        let now = clock()
        let running = isRunning
        let moves = { (held: LeaseHolder, of: ProcessIdentity?) in
            guard bare || of != nil || process == nil else { return false }
            return heldBy((id: held, process: of), caller: (id: old, process: process), running: running)
        }
        if let process {
            ids = ids.filter { running($0.key) }
            let was = ids[process]
            ids[process] = (new, (was.map { $0.left.union([$0.now]) } ?? []).union([old]).subtracting([new]))
        }
        guard book.rename(where: moves, to: new, process: process, now: now) else { return false }
        settle(now: now)
        try await commit(from: before)
        return true
    }

    /// Takes a session that is over for good out of every queue, and lets go
    /// of the phones handed to it and not taken (`DeviceLeaseBook.leave`).
    func leave(_ holder: LeaseHolder, process: ProcessIdentity? = nil) async throws {
        let before = book
        book.leave(current(holder, process: process), process: process, running: isRunning)
        settle(now: clock())
        try await commit(from: before)
    }

    /// The id a call of `holder` from [process] about `device` is made
    /// under: its own, unless another id of the caller holds the phone in
    /// force or waits for it, as a take would find it; then that id. The
    /// caller's other id is one of its own process — a `/clear` the cycle
    /// has not renamed yet, a late call under the id before (`heldBy`) —
    /// or, where a process is not known, another id of the same session
    /// (`oneCaller`): a Codex window stands on its old thread beside the
    /// new one after `/new`, its lease still under the old, and lets go of
    /// it from either (the lease model's `Own`, two_callers.cfg).
    func caller(_ holder: LeaseHolder, at device: String, process: ProcessIdentity? = nil) -> LeaseHolder {
        let holder = current(holder, process: process)
        let (lease, queue) = book.standing(
            device, now: clock(), isLive: isLive, running: isRunning, sleepers: sleepers)
        if let lease, lease.holder != holder, mine(lease.holder, lease.process, holder, process) {
            return lease.holder
        }
        let place = queue.first { $0.holder != holder && mine($0.holder, $0.process, holder, process) }
        return place?.holder ?? holder
    }

    /// The id [process] goes by now when [holder] is one it left (`rekey`),
    /// else [holder].
    func current(_ holder: LeaseHolder, process: ProcessIdentity? = nil) -> LeaseHolder {
        guard let process, let named = ids[process], named.left.contains(holder) else { return holder }
        return named.now
    }

    /// Whether [held] of [heldProcess], another id than the caller's, is the
    /// caller's: one of its own process, or, where either process is not
    /// known, one the daemon names the same session (`oneCaller`).
    private func mine(
        _ held: LeaseHolder, _ heldProcess: ProcessIdentity?, _ caller: LeaseHolder, _ process: ProcessIdentity?
    ) -> Bool {
        if let heldProcess, let process { return heldProcess == process }
        return oneCaller(caller, held)
    }

    /// Whether [held], a process of a lease or a place under the caller's
    /// id, is another that runs: the conversation `/resume`d beside it.
    private func runsElsewhere(_ held: ProcessIdentity?, than process: ProcessIdentity?) -> Bool {
        guard let held, let process, held != process else { return false }
        return isRunning(held)
    }

    /// Whether the phone stands under [holder]'s id for another running
    /// process (`runsElsewhere`): that process's, not the caller's to take,
    /// extend or let go of. A place in the queue under the same id is no
    /// such thing: the book tells places apart by their process
    /// (`LeaseParty.kin`), and the caller's own place or claim beside it
    /// stays its own (the fifth review of task 179).
    private func foreign(_ holder: LeaseHolder, at device: String, process: ProcessIdentity?) -> Bool {
        foreign([current(holder, process: process)], at: device, process: process)
    }

    /// The same under any of the caller's `ids`.
    private func foreign(_ ids: [LeaseHolder], at device: String, process: ProcessIdentity?) -> Bool {
        let (lease, _) = book.standing(
            device, now: clock(), isLive: isLive, running: isRunning, sleepers: sleepers)
        guard let lease, ids.contains(lease.holder) else { return false }
        return runsElsewhere(lease.process, than: process)
    }

    /// The book as the helper shows it: the leases in force, the queues, the
    /// hand-overs under way and the platform of each phone with a queue.
    typealias Book = (
        leases: [DeviceLease], queues: [String: [LeaseWaiter]], handovers: [String: LeaseHandover],
        platforms: [String: DevicePlatform]
    )

    /// The leases in force (one that ran out and awaits the timer is not
    /// shown), the places in the queues that still stand (not the dead, nor
    /// those whose wait ran out) and the hand-overs, as they stand.
    func snapshot() -> Book {
        let now = clock()
        let leases = book.leases.values.filter { $0.until > now }.sorted { $0.device < $1.device }
        return (
            leases, book.standingQueues(now: now, isLive: isLive, running: isRunning, sleepers: sleepers),
            book.handovers, book.platforms)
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

    private var sleepers: LeaseSleepers { LeaseSleepers(fate: fate, window: window(), reaches: reaches) }

    /// The book's `settle`, with what it gave out told to `granted` and what
    /// it took back to a queue to `returned`.
    private func settle(now: Date) {
        let claims = book.leases.values.filter(\.claim)
        let given = book.settle(now: now, isLive: isLive, running: isRunning, sleepers: sleepers)
        let back = claims.filter {
            book.leases[$0.device]?.holder != $0.holder
                && book.waits($0.holder, process: $0.process, for: $0.device)
        }
        if !back.isEmpty { returned(back) }
        if !given.isEmpty { granted(given.map { ($0, !book.others(of: $0).isEmpty) }) }
    }

    /// Writes the phones whose lease or queue differs from `written` (the
    /// book's before the call, unless the store is known to hold something
    /// else) and those whose last write failed, wakes the subscriber if the book changed and re-arms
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
    /// `own` are the phones the call is about: then only their failed write
    /// is thrown. The batch also writes again the phones an earlier batch failed
    /// to write, and the phones `settle` moved on the way; their failed writes
    /// are the cycle's to report, and a call told its decision was not saved
    /// for another phone's row would be told wrong (the lease store model's
    /// `code_alarm.cfg`). Nil, for the cycle, the timer and the calls about
    /// many phones, throws any failure.
    private func commit(
        from before: DeviceLeaseBook, written: [String: DeviceLeaseRecord]? = nil,
        own: Set<String>? = nil
    ) async throws {
        let stored = written ?? before.records
        let after = book.records
        rearm()
        if book != before { changeContinuation?.yield() }
        let changed = Set(stored.keys).union(after.keys).filter { stored[$0] != after[$0] }
        decided?.formUnion(changed)
        if let own { decided?.formUnion(own) }
        let devices = changed.union(unwritten).sorted()
        if devices.isEmpty { return }
        let records = devices.map { after[$0] ?? DeviceLeaseRecord(device: $0) }
        let previous = writeTail
        let store = self.store
        let next = Task<Void, Error> { [weak self] in
            _ = await previous?.result
            var failure: (any Error)?
            for record in records {
                do {
                    try await store.write(record)
                    await self?.wrote(record.device, failed: false)
                } catch {
                    await self?.wrote(record.device, failed: true)
                    if own?.contains(record.device) != false { failure = failure ?? error }
                }
            }
            if let failure { throw failure }
        }
        writeTail = next
        try await next.value
    }

    /// `commit` for a call about the phones `own`: the call's outcome, or
    /// `DeviceLeaseUnsaved` with it when the row of one was not written.
    private func commit<Outcome: Sendable>(
        answering outcome: Outcome, from before: DeviceLeaseBook, own: Set<String>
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
        let deadline = book.nextDeadline(isLive: isLive, running: isRunning)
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
