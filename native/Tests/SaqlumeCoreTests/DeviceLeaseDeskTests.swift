import XCTest

@testable import SaqlumeCore

/// A store that lives in memory, so a test sees exactly what the desk wrote.
private actor MemoryLeaseStore: DeviceLeaseStore {
    private var rows: [String: DeviceLease] = [:]

    init(_ leases: [DeviceLease] = []) {
        for lease in leases { rows[lease.device] = lease }
    }

    func all() async throws -> [DeviceLease] {
        rows.values.sorted { $0.device < $1.device }
    }

    func save(_ lease: DeviceLease) async throws { rows[lease.device] = lease }

    func delete(device: String) async throws { rows[device] = nil }
}

/// A store whose next `save` stops until the test lets it go, so a test can
/// change the desk's mind while a write is in flight.
private actor GatedLeaseStore: DeviceLeaseStore {
    let inner = MemoryLeaseStore()
    private var armed = false
    private(set) var held = false
    private var gate: CheckedContinuation<Void, Never>?

    func arm() { armed = true }

    func all() async throws -> [DeviceLease] { try await inner.all() }

    func save(_ lease: DeviceLease) async throws {
        if armed {
            armed = false
            held = true
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                gate = continuation
            }
            held = false
        }
        try await inner.save(lease)
    }

    func delete(device: String) async throws { try await inner.delete(device: device) }

    func release() {
        gate?.resume()
        gate = nil
    }
}

/// A store whose writes for the phones in `failing` fail until a test lets
/// them through, and whose reads fail while `unreadable`.
private actor FlakyLeaseStore: DeviceLeaseStore {
    let inner = MemoryLeaseStore()
    private var failing: Set<String> = []
    private var unreadable = false

    func fail(_ devices: Set<String>) { failing = devices }

    func failReads(_ on: Bool) { unreadable = on }

    func all() async throws -> [DeviceLease] {
        if unreadable { throw CocoaError(.fileReadUnknown) }
        return try await inner.all()
    }

    func save(_ lease: DeviceLease) async throws {
        if failing.contains(lease.device) { throw CocoaError(.fileWriteUnknown) }
        try await inner.save(lease)
    }

    func delete(device: String) async throws {
        if failing.contains(device) { throw CocoaError(.fileWriteUnknown) }
        try await inner.delete(device: device)
    }
}

/// Who is live, for a test to change while the desk runs.
private final class LiveSet: @unchecked Sendable {
    private let lock = NSLock()
    private var dead: Set<LeaseHolder> = []

    func kill(_ holder: LeaseHolder) {
        lock.lock()
        defer { lock.unlock() }
        dead.insert(holder)
    }

    func isLive(_ holder: LeaseHolder) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return !dead.contains(holder)
    }
}

private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ start: Date) { current = start }

    var now: Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func set(_ date: Date) {
        lock.lock()
        defer { lock.unlock() }
        current = date
    }
}

/// A sleep that ends only when the test lets it, so no test waits in real time.
private actor ManualSleeper {
    private var pending: [Int: CheckedContinuation<Void, Error>] = [:]
    private var cancelledEarly: Set<Int> = []
    private var nextID = 0
    private(set) var durations: [Duration] = []

    func sleep(_ duration: Duration) async throws {
        let id = nextID
        nextID += 1
        durations.append(duration)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if cancelledEarly.remove(id) != nil {
                    continuation.resume(throwing: CancellationError())
                } else {
                    pending[id] = continuation
                }
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    private func cancel(_ id: Int) {
        if let continuation = pending.removeValue(forKey: id) {
            continuation.resume(throwing: CancellationError())
        } else {
            cancelledEarly.insert(id)
        }
    }

    func releaseAll() {
        let all = pending
        pending = [:]
        for continuation in all.values { continuation.resume() }
    }

    var hasPending: Bool { !pending.isEmpty }
}

/// The leases the desk said it granted, in order.
private final class GrantLog: @unchecked Sendable {
    private let lock = NSLock()
    private var granted: [DeviceLease] = []

    func add(_ leases: [DeviceLease]) {
        lock.lock()
        defer { lock.unlock() }
        granted += leases
    }

    var all: [DeviceLease] {
        lock.lock()
        defer { lock.unlock() }
        return granted
    }
}

final class DeviceLeaseDeskTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private let serial = "R5CX123"
    private let wifi = "192.168.1.5:5555"
    private let alice = LeaseHolder.session(vendor: .claude, sessionID: "alice")
    private let bob = LeaseHolder.session(vendor: .codex, sessionID: "bob")

    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    private func phone(
        _ key: String, names: Set<String> = [], connected: Bool = true
    ) -> LeasablePhone {
        LeasablePhone(
            key: key, platform: .android, names: names.union([key]), title: nil,
            connected: connected)
    }

    private func makeDesk(
        store: any DeviceLeaseStore = MemoryLeaseStore(), clock: TestClock? = nil,
        sleeper: ManualSleeper = ManualSleeper(), grants: GrantLog = GrantLog(),
        live: LiveSet = LiveSet()
    ) -> (DeviceLeaseDesk, TestClock, ManualSleeper) {
        let clock = clock ?? TestClock(t0)
        let desk = DeviceLeaseDesk(
            store: store, clock: { clock.now }, isLive: { live.isLive($0) },
            sleeper: { try await sleeper.sleep($0) },
            granted: { grants.add($0) })
        return (desk, clock, sleeper)
    }

    func testWifiAddressNamesTheLeaseTakenBySerial() async throws {
        let (desk, _, _) = makeDesk()
        let r5 = phone(serial, names: [wifi])
        let byAddress = try await desk.resolve(wifi, among: [r5], holder: alice)
        let outcome = try await desk.take(
            XCTUnwrap(byAddress), by: alice, for: nil, apps: nil, queue: false)
        guard case .taken = outcome else { return XCTFail("\(outcome)") }

        let bySerial = try await desk.resolve(serial, among: [r5], holder: bob)
        XCTAssertEqual(bySerial?.key, serial)
        let second = try await desk.take(
            XCTUnwrap(bySerial), by: bob, for: nil, apps: nil, queue: false)
        guard case .held(let lease, _) = second else { return XCTFail("\(second)") }
        XCTAssertEqual(lease?.holder, alice)
        let snapshot = await desk.snapshot()
        XCTAssertEqual(snapshot.leases.count, 1)
    }

    func testUnknownNameResolvesToNothing() async throws {
        let (desk, _, _) = makeDesk()
        let found = try await desk.resolve("nope", among: [phone(serial)], holder: alice)
        XCTAssertNil(found)
    }

    func testNoNameTakesTheOnlyConnectedPhone() async throws {
        let (desk, _, _) = makeDesk()
        let away = phone("OLD", connected: false)
        let found = try await desk.resolve(
            nil, among: [away, phone(serial)], holder: alice)
        XCTAssertEqual(found?.key, serial)
    }

    func testNoNameWithTwoPhonesAsksWhich() async throws {
        let (desk, _, _) = makeDesk()
        do {
            _ = try await desk.resolve(
                nil, among: [phone("B2"), phone("A1")], holder: alice)
            XCTFail("expected whichDevice")
        } catch let error as DeviceChoiceError {
            XCTAssertEqual(error, .whichDevice(candidates: ["A1", "B2"]))
        }
    }

    func testTimerPassesExpiredLeaseToWaiter() async throws {
        let store = MemoryLeaseStore()
        let (desk, clock, sleeper) = makeDesk(store: store)
        let p = phone(serial)
        _ = try await desk.take(p, by: alice, for: 100, apps: nil, queue: false)
        let queued = try await desk.take(p, by: bob, for: nil, apps: nil, queue: true)
        guard case .queued = queued else { return XCTFail("\(queued)") }

        clock.set(at(100))
        // The book changes before the store is written, so both are waited
        // for: the hand-over alone left the store a step behind under load.
        for _ in 0..<10_000 {
            await sleeper.releaseAll()
            let leases = await desk.snapshot().leases
            let stored = try await store.all()
            if leases.first?.holder == bob, stored.first?.holder == bob { break }
            await Task.yield()
        }

        let snapshot = await desk.snapshot()
        XCTAssertEqual(snapshot.leases.count, 1)
        XCTAssertEqual(snapshot.leases.first?.holder, bob)
        XCTAssertEqual(snapshot.leases.first?.until, at(100 + 600))
        XCTAssertEqual(snapshot.queues[serial] ?? [], [])
        let stored = try await store.all()
        XCTAssertEqual(stored.first?.holder, bob)
        XCTAssertEqual(stored.first?.until, at(700))
    }

    func testTimerSleepsUntilTheNearestDeadline() async throws {
        let (desk, _, sleeper) = makeDesk()
        _ = try await desk.take(phone(serial), by: alice, for: 100, apps: nil, queue: false)
        for _ in 0..<10_000 {
            if await sleeper.hasPending { break }
            await Task.yield()
        }
        let durations = await sleeper.durations
        XCTAssertEqual(durations.last, .seconds(100))
    }

    func testExpiredLeaseWithNobodyWaitingIsDeletedFromStore() async throws {
        let store = MemoryLeaseStore()
        let (desk, clock, sleeper) = makeDesk(store: store)
        _ = try await desk.take(phone(serial), by: alice, for: 100, apps: nil, queue: false)
        let before = try await store.all()
        XCTAssertEqual(before.count, 1)

        clock.set(at(100))
        for _ in 0..<10_000 {
            await sleeper.releaseAll()
            if try await store.all().isEmpty { break }
            await Task.yield()
        }
        let after = try await store.all()
        XCTAssertEqual(after, [])
    }

    func testConcurrentTakesHaveOneWinner() async throws {
        let (desk, _, _) = makeDesk()
        let p = phone(serial)
        let taken = await withTaskGroup(of: Bool.self) { group in
            for index in 0..<20 {
                let holder = LeaseHolder.session(vendor: .claude, sessionID: "s\(index)")
                group.addTask {
                    let outcome = try? await desk.take(
                        p, by: holder, for: nil, apps: nil, queue: false)
                    if case .taken? = outcome { return true }
                    return false
                }
            }
            var count = 0
            for await won in group where won { count += 1 }
            return count
        }
        XCTAssertEqual(taken, 1)
    }

    func testReloadKeepsLeasesAndLosesQueue() async throws {
        let store = MemoryLeaseStore()
        let (first, clock, _) = makeDesk(store: store)
        let p = phone(serial)
        _ = try await first.take(p, by: alice, for: nil, apps: ["com.a"], queue: false)
        _ = try await first.take(p, by: bob, for: nil, apps: nil, queue: true)

        let (second, _, _) = makeDesk(store: store, clock: clock)
        try await second.load()
        let snapshot = await second.snapshot()
        XCTAssertEqual(snapshot.leases.map(\.holder), [alice])
        XCTAssertEqual(snapshot.leases.first?.apps, ["com.a"])
        XCTAssertEqual(snapshot.queues[serial] ?? [], [])
    }

    func testLoadDeletesLeasesThatRanOutWhileDown() async throws {
        let stale = DeviceLease(
            device: serial, platform: .android, holder: alice, until: at(-5), apps: [],
            takenAt: at(-100))
        let store = MemoryLeaseStore([stale])
        let (desk, _, _) = makeDesk(store: store)
        try await desk.load()
        let snapshot = await desk.snapshot()
        XCTAssertEqual(snapshot.leases, [])
        let rows = try await store.all()
        XCTAssertEqual(rows, [])
    }

    func testDropOnlyWithTwoOwnLeasesAsksWhich() async throws {
        let (desk, _, _) = makeDesk()
        _ = try await desk.take(phone("B2"), by: alice, for: nil, apps: nil, queue: false)
        _ = try await desk.take(phone("A1"), by: alice, for: nil, apps: nil, queue: false)
        let result = try await desk.dropOnly(by: alice)
        XCTAssertEqual(result, .failure(.whichDevice(candidates: ["A1", "B2"])))
        let snapshot = await desk.snapshot()
        XCTAssertEqual(snapshot.leases.count, 2)
    }

    func testDropOnlyDropsTheSingleOwnLease() async throws {
        let store = MemoryLeaseStore()
        let (desk, _, _) = makeDesk(store: store)
        _ = try await desk.take(phone(serial), by: alice, for: nil, apps: nil, queue: false)
        let result = try await desk.dropOnly(by: alice)
        guard case .success(let lease?) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(lease.device, serial)
        let rows = try await store.all()
        XCTAssertEqual(rows, [])
        let none = try await desk.dropOnly(by: alice)
        XCTAssertEqual(none, .success(nil))
    }

    func testDropHandsThePhoneToTheFirstWaiter() async throws {
        let store = MemoryLeaseStore()
        let (desk, _, _) = makeDesk(store: store)
        let p = phone(serial)
        _ = try await desk.take(p, by: alice, for: nil, apps: nil, queue: false)
        _ = try await desk.take(p, by: bob, for: nil, apps: nil, queue: true)
        let dropped = try await desk.drop(device: serial, by: alice)
        XCTAssertEqual(dropped?.holder, alice)
        let snapshot = await desk.snapshot()
        XCTAssertEqual(snapshot.leases.first?.holder, bob)
        XCTAssertEqual(snapshot.leases.first?.until, at(600))
        let rows = try await store.all()
        XCTAssertEqual(rows.first?.holder, bob)
    }

    /// A lease a newer build no longer honours goes with its queue, and the
    /// phone to nobody: a queue for an emulator's port waits for whichever
    /// emulator runs there now, as the lease did.
    func testDroppedLeasesTakeTheirQueueAlong() async throws {
        let store = MemoryLeaseStore()
        let grants = GrantLog()
        let (desk, _, _) = makeDesk(store: store, grants: grants)
        let port = phone("emulator-5554")
        _ = try await desk.take(port, by: alice, for: nil, apps: nil, queue: false)
        _ = try await desk.take(port, by: bob, for: nil, apps: nil, queue: true)
        let gone = try await desk.dropLeases { $0.device == "emulator-5554" }
        XCTAssertEqual(gone.map(\.holder), [alice])
        let snapshot = await desk.snapshot()
        XCTAssertEqual(snapshot.leases, [])
        XCTAssertEqual(snapshot.queues, [:])
        XCTAssertEqual(grants.all, [])
        let rows = try await store.all()
        XCTAssertEqual(rows, [])
    }

    /// A lease dropped while an earlier decision is still being written must not
    /// be written back by it.
    func testDropDuringInFlightWriteIsNotUndone() async throws {
        let store = GatedLeaseStore()
        let (desk, clock, _) = makeDesk(store: store)
        let p2 = phone("P2")
        _ = try await desk.take(p2, by: alice, for: 100, apps: nil, queue: false)
        _ = try await desk.take(p2, by: bob, for: nil, apps: nil, queue: true)
        clock.set(at(100))
        await store.arm()

        let eve = LeaseHolder.session(vendor: .claude, sessionID: "eve")
        let p3 = phone("P3")
        let taking = Task { try await desk.take(p3, by: eve, for: nil, apps: nil, queue: false) }
        while !(await store.held) { await Task.yield() }
        let dropping = Task { try await desk.drop(device: "P3", by: nil) }
        while await desk.snapshot().leases.contains(where: { $0.device == "P3" }) {
            await Task.yield()
        }
        await store.release()
        _ = try await taking.value
        _ = try await dropping.value

        let stored = try await store.all()
        let snapshot = await desk.snapshot()
        XCTAssertEqual(stored, snapshot.leases)
        XCTAssertEqual(stored.map(\.device), ["P2"])
    }

    /// A phone freed by the timer and taken again while the timer's writes are
    /// in flight must stay taken in the store.
    func testTakeDuringTimerWritesIsNotDeleted() async throws {
        let store = GatedLeaseStore()
        let (desk, clock, sleeper) = makeDesk(store: store)
        let p1 = phone("P1")
        let p2 = phone("P2")
        _ = try await desk.take(p1, by: alice, for: 100, apps: nil, queue: false)
        _ = try await desk.take(p2, by: alice, for: 100, apps: nil, queue: false)
        _ = try await desk.take(p2, by: bob, for: nil, apps: nil, queue: true)
        clock.set(at(100))
        await store.arm()
        while !(await store.held) {
            await sleeper.releaseAll()
            await Task.yield()
        }

        let dave = LeaseHolder.session(vendor: .codex, sessionID: "dave")
        let taking = Task { try await desk.take(p1, by: dave, for: nil, apps: nil, queue: false) }
        while !(await desk.snapshot().leases.contains { $0.device == "P1" }) {
            await Task.yield()
        }
        await store.release()
        // Dave's write is chained behind the timer's batch: once his take
        // returns, both batches are in the store.
        _ = try await taking.value

        let stored = try await store.all()
        let snapshot = await desk.snapshot()
        XCTAssertEqual(stored, snapshot.leases)
        XCTAssertEqual(Set(stored.map(\.device)), ["P1", "P2"])
    }

    func testChangesWakeOnEveryChange() async throws {
        let (desk, _, _) = makeDesk()
        var iterator = await desk.changes().makeAsyncIterator()
        _ = try await desk.take(phone(serial), by: alice, for: nil, apps: nil, queue: false)
        let woke: Void? = await iterator.next()
        XCTAssertNotNil(woke)
    }

    /// A call that changes nothing (bob lets go of a phone he does not hold)
    /// wakes nobody: the daemon would publish the same snapshot again.
    func testACallThatChangesNothingWakesNobody() async throws {
        let (desk, _, _) = makeDesk()
        _ = try await desk.take(phone(serial), by: alice, for: nil, apps: nil, queue: false)
        let stream = await desk.changes()
        _ = try await desk.drop(device: serial, by: bob)
        _ = await desk.changes()  // ends `stream`, after whatever it buffered
        var iterator = stream.makeAsyncIterator()
        let woke: Void? = await iterator.next()
        XCTAssertNil(woke)
    }

    /// A waiter that died is not shown, though the book keeps its place until
    /// the next settle; the cycle's tick settles, and the timer then sleeps
    /// past the dead waiter's end.
    func testADeadWaiterIsNeitherShownNorWaitedFor() async throws {
        let live = LiveSet()
        let (desk, _, sleeper) = makeDesk(live: live)
        _ = try await desk.take(phone(serial), by: alice, for: 1000, apps: nil, queue: false)
        _ = try await desk.take(phone(serial), by: bob, for: nil, apps: nil, queue: true)
        let queued = await desk.snapshot().queues[serial]
        XCTAssertEqual(queued?.map(\.holder), [bob])

        live.kill(bob)
        let shown = await desk.snapshot().queues[serial]
        XCTAssertNil(shown)
        try await desk.tick()
        for _ in 0..<10_000 {
            if await sleeper.durations.last == .seconds(1000) { break }
            await Task.yield()
        }
        let durations = await sleeper.durations
        XCTAssertEqual(durations.last, .seconds(1000))
    }

    /// A write that failed is written by the next call, though that call
    /// changes nothing on the phone.
    func testAFailedWriteIsWrittenByTheNextTick() async throws {
        let store = FlakyLeaseStore()
        let (desk, _, _) = makeDesk(store: store)
        await store.fail([serial])
        do {
            _ = try await desk.take(phone(serial), by: alice, for: nil, apps: nil, queue: false)
            XCTFail("the write was to fail")
        } catch {}
        let unsaved = try await store.all()
        XCTAssertEqual(unsaved, [])

        await store.fail([])
        try await desk.tick()
        let stored = try await store.all()
        let shown = await desk.snapshot().leases
        XCTAssertEqual(stored, shown)
        XCTAssertEqual(stored.map(\.holder), [alice])
    }

    /// A call is told it was not saved for its own phone only: another
    /// phone the batch writes again, whose write fails again, is the cycle's
    /// to write (the lease store model's code_alarm.cfg).
    func testAnotherPhonesFailedWriteDoesNotFailTheCall() async throws {
        let store = FlakyLeaseStore()
        let (desk, _, _) = makeDesk(store: store)
        await store.fail(["P1"])
        do {
            _ = try await desk.take(phone("P1"), by: alice, for: nil, apps: nil, queue: false)
            XCTFail("the write was to fail")
        } catch {}

        let outcome = try await desk.take(phone("P2"), by: bob, for: nil, apps: nil, queue: false)
        guard case .taken = outcome else { return XCTFail("\(outcome)") }
        let stored = try await store.all()
        XCTAssertEqual(stored.map(\.device), ["P2"])

        do {
            try await desk.tick()
            XCTFail("the cycle is told of every failed write")
        } catch {}
        await store.fail([])
        try await desk.tick()
        let written = try await store.all()
        XCTAssertEqual(written.map(\.device).sorted(), ["P1", "P2"])
    }

    /// A call whose own row was not written throws its outcome beside the
    /// failure, and `dropOnly`, which drops through `drop`, its own (the
    /// lease store model's `NoBlindAnswer`).
    func testAnUnsavedCallThrowsItsOutcome() async throws {
        let store = FlakyLeaseStore()
        let (desk, _, _) = makeDesk(store: store)
        await store.fail(["P1"])
        do {
            _ = try await desk.take(phone("P1"), by: alice, for: nil, apps: nil, queue: false)
            XCTFail("the write was to fail")
        } catch let unsaved as DeviceLeaseUnsaved<TakeOutcome> {
            guard case .taken = unsaved.outcome else { return XCTFail("\(unsaved.outcome)") }
        }
        do {
            _ = try await desk.dropOnly(by: alice)
            XCTFail("the write was to fail")
        } catch let unsaved as DeviceLeaseUnsaved<Result<DeviceLease?, DeviceChoiceError>> {
            guard case let .success(dropped) = unsaved.outcome else { return XCTFail("\(unsaved.outcome)") }
            XCTAssertEqual(dropped?.device, "P1")
        }
        let leases = await desk.snapshot().leases
        XCTAssertEqual(leases, [], "the drop stands")
    }

    private func lease(_ device: String, _ holder: LeaseHolder) -> DeviceLease {
        DeviceLease(
            device: device, platform: .android, holder: holder, until: at(600), apps: [],
            takenAt: at(-10))
    }

    /// A load that failed, read again, takes the rows of the phones the desk
    /// decided nothing about meanwhile, and keeps the book's word on the rest
    /// (the lease store model's load_fails.cfg).
    func testALoadReadAgainTakesTheRowsOfPhonesNobodyDecided() async throws {
        let store = FlakyLeaseStore()
        try await store.inner.save(lease("P1", alice))
        try await store.inner.save(lease("P2", alice))
        await store.failReads(true)
        let (desk, _, _) = makeDesk(store: store)
        do {
            try await desk.load()
            XCTFail("the read was to fail")
        } catch {}
        let unread = await desk.unread
        XCTAssertTrue(unread)

        // The empty book does not know alice holds P2.
        let outcome = try await desk.take(phone("P2"), by: bob, for: nil, apps: nil, queue: false)
        guard case .taken = outcome else { return XCTFail("\(outcome)") }

        await store.failReads(false)
        try await desk.load()
        let read = await desk.unread
        XCTAssertFalse(read)
        let leases = await desk.snapshot().leases
        XCTAssertEqual(leases.map(\.device), ["P1", "P2"])
        XCTAssertEqual(leases.map(\.holder), [alice, bob])
        let rows = try await store.all()
        XCTAssertEqual(rows.map(\.holder), [alice, bob])
    }

    /// A desk that has read the store does not lay it over the book again:
    /// the book is newer than any row, even a row the store still holds
    /// because its write failed.
    func testALoadAfterTheStoreWasReadLeavesTheBookAlone() async throws {
        let store = FlakyLeaseStore()
        try await store.inner.save(lease("P1", alice))
        let (desk, _, _) = makeDesk(store: store)
        try await desk.load()

        await store.fail(["P1"])
        _ = try? await desk.drop(device: "P1", by: alice)
        await store.fail([])
        let kept = try await store.all()
        XCTAssertEqual(kept.map(\.device), ["P1"], "the delete was to fail")

        try await desk.load()
        let leases = await desk.snapshot().leases
        XCTAssertEqual(leases.map(\.device), [])
    }

    /// A lease the empty book did not know, let go while the store was
    /// unread, stays let go: the load that reads the store deletes its row,
    /// and the next start does not raise it again.
    func testALeaseLetGoWhileTheStoreWasUnreadStaysGone() async throws {
        let store = FlakyLeaseStore()
        try await store.inner.save(lease("P1", alice))
        await store.failReads(true)
        let (desk, clock, _) = makeDesk(store: store)
        do {
            try await desk.load()
            XCTFail("the read was to fail")
        } catch {}
        let dropped = try await desk.drop(device: "P1", by: alice)
        XCTAssertNil(dropped)

        await store.failReads(false)
        try await desk.load()
        let leases = await desk.snapshot().leases
        XCTAssertEqual(leases, [])
        let rows = try await store.all()
        XCTAssertEqual(rows, [])

        let (restarted, _, _) = makeDesk(store: store, clock: clock)
        try await restarted.load()
        let again = await restarted.snapshot().leases
        XCTAssertEqual(again, [])
    }

    /// A row read late whose holder was handed on to another id meanwhile is
    /// taken for the new id, as a lease in the book would have been.
    func testARowReadLateGoesToTheIdItsHolderWasHandedOnTo() async throws {
        let store = FlakyLeaseStore()
        try await store.inner.save(lease("P1", alice))
        await store.failReads(true)
        let (desk, _, _) = makeDesk(store: store)
        do {
            try await desk.load()
            XCTFail("the read was to fail")
        } catch {}
        let moved = try await desk.rekey(from: alice, to: bob)
        XCTAssertFalse(moved)

        await store.failReads(false)
        try await desk.load()
        let leases = await desk.snapshot().leases
        XCTAssertEqual(leases.map(\.holder), [bob])
        let rows = try await store.all()
        XCTAssertEqual(rows.map(\.holder), [bob])
    }

    /// One phone's failed write does not keep the others of the batch from
    /// the store: two leases run out at once, the first delete fails.
    func testAFailedWriteDoesNotStopTheBatch() async throws {
        let store = FlakyLeaseStore()
        let (desk, clock, _) = makeDesk(store: store)
        _ = try await desk.take(phone("P1"), by: alice, for: 100, apps: nil, queue: false)
        _ = try await desk.take(phone("P2"), by: bob, for: 100, apps: nil, queue: false)
        await store.fail(["P1"])
        clock.set(at(100))
        do {
            try await desk.tick()
            XCTFail("the write was to fail")
        } catch {}
        let left = try await store.all()
        XCTAssertEqual(left.map(\.device), ["P1"])
    }

    /// The cycle counts a holder gone only once the helper has run for
    /// `goneGrace`: a tracker just started may not see every session yet.
    /// Counted then, the holder keeps its phone for `goneGrace` more.
    func testTheCycleCountsNobodyGoneInTheHelpersFirstMinutes() async throws {
        let live = LiveSet()
        let (desk, clock, _) = makeDesk(live: live)
        _ = try await desk.take(phone(serial), by: alice, for: nil, apps: nil, queue: false)
        live.kill(alice)
        clock.set(at(100))
        try await desk.tick()
        clock.set(at(DeviceLeaseBook.goneGrace))
        try await desk.tick()
        clock.set(at(2 * DeviceLeaseBook.goneGrace - 1))
        try await desk.tick()
        let standing = await desk.snapshot().leases.map(\.holder)
        XCTAssertEqual(standing, [alice])
        clock.set(at(2 * DeviceLeaseBook.goneGrace))
        try await desk.tick()
        let left = await desk.snapshot().leases
        XCTAssertEqual(left, [])
    }

    /// A claim is written with its lease, so a desk loaded after a restart
    /// knows it: the holder's first take starts its term with others waiting.
    func testARestartedDeskKeepsAClaim() async throws {
        let store = MemoryLeaseStore()
        let (desk, _, _) = makeDesk(store: store)
        _ = try await desk.take(phone(serial), by: alice, for: nil, apps: nil, queue: false)
        _ = try await desk.take(phone(serial), by: bob, for: nil, apps: nil, queue: true)
        _ = try await desk.drop(device: serial, by: alice)
        let stored = try await store.all()
        XCTAssertEqual(stored.map(\.claim), [true])

        let (restarted, _, _) = makeDesk(store: store)
        try await restarted.load()
        let carol = LeaseHolder.session(vendor: .claude, sessionID: "carol")
        _ = try await restarted.take(phone(serial), by: carol, for: nil, apps: nil, queue: true)
        let outcome = try await restarted.take(
            phone(serial), by: bob, for: nil, apps: nil, queue: false)
        guard case .extended = outcome else { return XCTFail("\(outcome)") }
    }

    /// A waiter's drop is told apart from a holder's, under the id the desk
    /// knows it by now: a call named by the old id after a rename leaves the
    /// place the rename moved.
    func testADropTellsALeftPlaceFromALetGoLease() async throws {
        let store = MemoryLeaseStore()
        let (desk, _, _) = makeDesk(store: store)
        let carol = LeaseHolder.session(vendor: .claude, sessionID: "carol")
        _ = try await desk.take(phone(serial), by: alice, for: nil, apps: nil, queue: false)
        _ = try await desk.take(phone(serial), by: bob, for: nil, apps: nil, queue: true)
        _ = try await desk.rekey(from: bob, to: carol)

        let left = try await desk.dropOrUnqueue(device: serial, by: bob)

        XCTAssertEqual(left, .unqueued)
        var snapshot = await desk.snapshot()
        XCTAssertNil(snapshot.queues[serial])
        XCTAssertEqual(snapshot.leases.map(\.holder), [alice])

        let nothing = try await desk.dropOrUnqueue(device: serial, by: carol)
        XCTAssertEqual(nothing, .dropped(nil))

        let dropped = try await desk.dropOrUnqueue(device: serial, by: alice)
        guard case let .dropped(lease) = dropped else { return XCTFail("\(dropped)") }
        XCTAssertEqual(lease?.holder, alice)
        snapshot = await desk.snapshot()
        XCTAssertEqual(snapshot.leases, [])
        let stored = try await store.all()
        XCTAssertEqual(stored, [])
    }

    func testRekeyWritesTheLeaseUnderTheNewHolder() async throws {
        let store = MemoryLeaseStore()
        let (desk, _, _) = makeDesk(store: store)
        let carol = LeaseHolder.session(vendor: .claude, sessionID: "carol")
        _ = try await desk.take(phone(serial), by: alice, for: nil, apps: ["com.a"], queue: false)
        var iterator = await desk.changes().makeAsyncIterator()

        let moved = try await desk.rekey(from: alice, to: carol)

        XCTAssertTrue(moved)
        let woke: Void? = await iterator.next()
        XCTAssertNotNil(woke)
        let snapshot = await desk.snapshot()
        XCTAssertEqual(snapshot.leases.map(\.holder), [carol])
        let stored = try await store.all()
        XCTAssertEqual(stored, snapshot.leases)
    }

    /// The cycle renames after the lease ran out but before the timer settled
    /// it (tracker task 6): nothing moves, the new id keeps its place, and the
    /// timer hands it the phone.
    func testRekeyAfterTheLeaseRanOutKeepsTheNewIdsPlace() async throws {
        let store = MemoryLeaseStore()
        let (desk, clock, sleeper) = makeDesk(store: store)
        let carol = LeaseHolder.session(vendor: .claude, sessionID: "carol")
        _ = try await desk.take(phone(serial), by: alice, for: 100, apps: nil, queue: false)
        _ = try await desk.take(phone(serial), by: carol, for: nil, apps: nil, queue: true)
        clock.set(at(100))

        let moved = try await desk.rekey(from: alice, to: carol)

        XCTAssertFalse(moved)
        let waiting = await desk.snapshot().queues[serial]
        XCTAssertEqual(waiting?.map(\.holder), [carol])
        for _ in 0..<10_000 {
            await sleeper.releaseAll()
            let leases = await desk.snapshot().leases
            let stored = try await store.all()
            if leases.first?.holder == carol, stored.first?.holder == carol { break }
            await Task.yield()
        }
        let snapshot = await desk.snapshot()
        XCTAssertEqual(snapshot.leases.map(\.holder), [carol])
        XCTAssertEqual(snapshot.queues[serial] ?? [], [])
        let stored = try await store.all()
        XCTAssertEqual(stored, snapshot.leases)
    }

    func testRekeyOfNobodyIsNoChange() async throws {
        let store = MemoryLeaseStore()
        let (desk, _, _) = makeDesk(store: store)
        _ = try await desk.take(phone(serial), by: bob, for: nil, apps: nil, queue: false)
        let moved = try await desk.rekey(
            from: alice, to: .session(vendor: .claude, sessionID: "carol"))
        XCTAssertFalse(moved)
        let stored = try await store.all()
        XCTAssertEqual(stored.map(\.holder), [bob])
    }

    /// `take_device` names its caller before two awaits: a call named by the
    /// id the cycle has since handed on reaches the desk after `rekey`, and
    /// the lease stands under the new id, not under one that is dead once
    /// the cycle ends (the lease model's forgetful.cfg).
    func testATakeNamedByAnIdHandedOnHoldsUnderTheNewId() async throws {
        let store = MemoryLeaseStore()
        let (desk, _, _) = makeDesk(store: store)
        let carol = LeaseHolder.session(vendor: .claude, sessionID: "carol")
        let moved = try await desk.rekey(from: alice, to: carol)
        XCTAssertFalse(moved)

        let outcome = try await desk.take(phone(serial), by: alice, for: nil, apps: nil, queue: false)

        guard case .taken(let lease) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(lease.holder, carol)
        let current = await desk.current(alice)
        XCTAssertEqual(current, carol)
        let stored = try await store.all()
        XCTAssertEqual(stored.map(\.holder), [carol])
    }

    /// Two `/clear` in a row: a call named by the first id lands under the
    /// last, and a drop by it drops the last id's lease.
    func testAnIdHandedOnTwiceSpeaksForTheLastId() async throws {
        let (desk, _, _) = makeDesk()
        let carol = LeaseHolder.session(vendor: .claude, sessionID: "carol")
        let dave = LeaseHolder.session(vendor: .claude, sessionID: "dave")
        _ = try await desk.rekey(from: alice, to: carol)
        _ = try await desk.rekey(from: carol, to: dave)

        _ = try await desk.take(phone(serial), by: alice, for: nil, apps: nil, queue: false)
        let held = await desk.snapshot().leases.map(\.holder)
        XCTAssertEqual(held, [dave])

        let dropped = try await desk.drop(device: serial, by: carol)
        XCTAssertEqual(dropped?.holder, dave)
        let left = await desk.snapshot().leases
        XCTAssertEqual(left, [])
    }

    /// The old id resumed in another process (`/resume`) is a session of its
    /// own again: once the desk forgets the hand-over, it holds for itself.
    func testAForgottenHandOverLetsTheOldIdHoldForItself() async throws {
        let (desk, _, _) = makeDesk()
        let carol = LeaseHolder.session(vendor: .claude, sessionID: "carol")
        _ = try await desk.rekey(from: alice, to: carol)
        let handedOn = await desk.handedOnHolders
        XCTAssertEqual(handedOn, [alice])

        await desk.forgetHandOvers(of: [alice])

        _ = try await desk.take(phone(serial), by: alice, for: nil, apps: nil, queue: false)
        let held = await desk.snapshot().leases.map(\.holder)
        XCTAssertEqual(held, [alice])
        let left = await desk.handedOnHolders
        XCTAssertEqual(left, [])
    }

    // MARK: - Taking a phone back from a session

    func testHandOverCutsTheStoredTermAndTheTimerGivesTheOwnerThePhone() async throws {
        let store = MemoryLeaseStore()
        let grants = GrantLog()
        let (desk, clock, sleeper) = makeDesk(store: store, grants: grants)
        _ = try await desk.take(phone(serial), by: alice, for: nil, apps: nil, queue: false)

        let outcome = try await desk.handOver(device: serial, to: .owner)
        guard case .handingOver(let cut, _) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(cut.until, at(DeviceLeaseBook.handoverGrace))
        let stored = try await store.all()
        XCTAssertEqual(stored.first?.until, at(DeviceLeaseBook.handoverGrace))
        let handovers = await desk.handovers()
        XCTAssertEqual(handovers[serial]?.to, .owner)

        clock.set(at(DeviceLeaseBook.handoverGrace))
        for _ in 0..<10_000 {
            await sleeper.releaseAll()
            let leases = await desk.snapshot().leases
            let written = try await store.all()
            if leases.first?.holder == .owner, written.first?.holder == .owner { break }
            await Task.yield()
        }
        let after = try await store.all()
        XCTAssertEqual(after.first?.holder, .owner)
        XCTAssertEqual(after.first?.until, at(DeviceLeaseBook.handoverGrace + DeviceLeaseBook.defaultTerm))
        XCTAssertEqual(grants.all.map(\.holder), [.owner])
        let none = await desk.handovers()
        XCTAssertTrue(none.isEmpty)
    }

    func testSeizeWritesTheOwnersLease() async throws {
        let store = MemoryLeaseStore()
        let (desk, _, _) = makeDesk(store: store)
        _ = try await desk.take(phone(serial), by: alice, for: nil, apps: nil, queue: false)
        let lease = try await desk.seize(device: serial, platform: .android)
        XCTAssertEqual(lease.holder, .owner)
        let stored = try await store.all()
        XCTAssertEqual(stored, [lease])
    }

    func testAPhoneGrantedFromTheQueueIsTold() async throws {
        let grants = GrantLog()
        let (desk, _, _) = makeDesk(grants: grants)
        let p = phone(serial)
        _ = try await desk.take(p, by: alice, for: nil, apps: nil, queue: false)
        _ = try await desk.take(p, by: bob, for: nil, apps: nil, queue: true)
        _ = try await desk.drop(device: serial, by: alice)
        XCTAssertEqual(grants.all.map(\.holder), [bob])
        XCTAssertEqual(grants.all.first?.until, at(DeviceLeaseBook.claim))
    }
}
