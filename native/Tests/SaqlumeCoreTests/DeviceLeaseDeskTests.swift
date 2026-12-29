import XCTest

@testable import SaqlumeCore

/// A store that lives in memory, so a test sees exactly what the desk wrote.
private actor MemoryLeaseStore: DeviceLeaseStore {
    private var rows: [String: DeviceLeaseRecord] = [:]

    init(_ leases: [DeviceLease] = []) {
        for lease in leases { rows[lease.device] = DeviceLeaseRecord(device: lease.device, lease: lease) }
    }

    func records() async throws -> [DeviceLeaseRecord] {
        rows.values.sorted { $0.device < $1.device }
    }

    func write(_ record: DeviceLeaseRecord) async throws {
        rows[record.device] = record.isEmpty ? nil : record
    }
}

/// A store whose next `save` stops until the test lets it go, so a test can
/// change the desk's mind while a write is in flight.
private actor GatedLeaseStore: DeviceLeaseStore {
    let inner = MemoryLeaseStore()
    private var armed = false
    private(set) var held = false
    private var gate: CheckedContinuation<Void, Never>?

    func arm() { armed = true }

    func records() async throws -> [DeviceLeaseRecord] { try await inner.records() }

    func write(_ record: DeviceLeaseRecord) async throws {
        if armed {
            armed = false
            held = true
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                gate = continuation
            }
            held = false
        }
        try await inner.write(record)
    }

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

    func records() async throws -> [DeviceLeaseRecord] {
        if unreadable { throw CocoaError(.fileReadUnknown) }
        return try await inner.records()
    }

    func write(_ record: DeviceLeaseRecord) async throws {
        if failing.contains(record.device) { throw CocoaError(.fileWriteUnknown) }
        try await inner.write(record)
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

/// The processes a case lets run, changed as it goes.
private final class ProcessSet: @unchecked Sendable {
    private let lock = NSLock()
    private var processes: Set<ProcessIdentity>

    init(_ processes: ProcessIdentity...) { self.processes = Set(processes) }

    func has(_ process: ProcessIdentity) -> Bool { lock.withLock { processes.contains(process) } }

    func set(_ processes: ProcessIdentity...) { lock.withLock { self.processes = Set(processes) } }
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
        live: LiveSet = LiveSet(), running: @escaping @Sendable (ProcessIdentity) -> Bool = { _ in true }
    ) -> (DeviceLeaseDesk, TestClock, ManualSleeper) {
        let clock = clock ?? TestClock(t0)
        let desk = DeviceLeaseDesk(
            store: store, clock: { clock.now }, isLive: { live.isLive($0) }, isRunning: running,
            sleeper: { try await sleeper.sleep($0) },
            granted: { grants.add($0.map(\.lease)) })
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

    func testReloadKeepsLeasesAndQueues() async throws {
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
        XCTAssertEqual(snapshot.queues[serial]?.map(\.holder), [bob])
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
        var row = lease("P1", alice)
        row.process = leftIn
        try await store.inner.save(row)
        await store.failReads(true)
        let (desk, _, _) = makeDesk(store: store)
        do {
            try await desk.load()
            XCTFail("the read was to fail")
        } catch {}
        let moved = try await desk.rekey(from: alice, to: bob, process: leftIn)
        XCTAssertFalse(moved)

        await store.failReads(false)
        try await desk.load()
        let leases = await desk.snapshot().leases
        XCTAssertEqual(leases.map(\.holder), [bob])
        let rows = try await store.all()
        XCTAssertEqual(rows.map(\.holder), [bob])
    }

    /// A queue read late comes into the book with its lease, and a waiter
    /// handed on to another id meanwhile stands under that id.
    func testAQueueReadLateComesBack() async throws {
        let store = FlakyLeaseStore()
        let (first, clock, _) = makeDesk(store: store)
        let carol = LeaseHolder.session(vendor: .claude, sessionID: "carol")
        let next = LeaseHolder.session(vendor: .claude, sessionID: "carol-2")
        _ = try await first.take(phone("P1"), by: alice, for: nil, apps: nil, queue: false)
        _ = try await first.take(phone("P1"), by: carol, process: leftIn, for: nil, apps: nil, queue: true)
        _ = try await first.take(phone("P1"), by: bob, for: nil, apps: nil, queue: true)

        await store.failReads(true)
        let (desk, _, _) = makeDesk(store: store, clock: clock)
        do {
            try await desk.load()
            XCTFail("the read was to fail")
        } catch {}
        _ = try await desk.rekey(from: carol, to: next, process: leftIn)
        await store.failReads(false)
        try await desk.load()
        try await desk.tick()

        let queue = await desk.snapshot().queues["P1"]
        XCTAssertEqual(queue?.map(\.holder), [next, bob])
        let rows = try await store.records()
        XCTAssertEqual(rows.first?.queue.map(\.holder), [next, bob])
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
    /// knows it by now: a call of the process named by the id it left after
    /// a rename leaves the place the rename moved.
    func testADropTellsALeftPlaceFromALetGoLease() async throws {
        let store = MemoryLeaseStore()
        let (desk, _, _) = makeDesk(store: store)
        let carol = LeaseHolder.session(vendor: .claude, sessionID: "carol")
        _ = try await desk.take(phone(serial), by: alice, for: nil, apps: nil, queue: false)
        _ = try await desk.take(phone(serial), by: bob, process: leftIn, for: nil, apps: nil, queue: true)
        _ = try await desk.rekey(from: bob, to: carol, process: leftIn)

        let left = try await desk.dropOrUnqueue(device: serial, by: bob, process: leftIn)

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

    /// The process a session ran in, and one that `/resume`d its
    /// conversation.
    private let leftIn = ProcessIdentity(pid: 10, startTime: 1, uid: 501)
    private let resumedIn = ProcessIdentity(pid: 20, startTime: 2, uid: 501)

    /// `take_device` names its caller before two awaits: a call named by the
    /// id before `/clear` reaches the desk after the cycle's `rekey`, and the
    /// lease stands under the id the process goes by now, not under one that
    /// is dead once the cycle ends (the lease model's forgetful.cfg). The
    /// desk knows it by the process: the same id from another process is
    /// another conversation (task 179).
    func testATakeOfTheProcessUnderItsIdBeforeHoldsUnderTheNewId() async throws {
        let store = MemoryLeaseStore()
        let (desk, _, _) = makeDesk(store: store)
        let carol = LeaseHolder.session(vendor: .claude, sessionID: "carol")
        let moved = try await desk.rekey(from: alice, to: carol, process: leftIn)
        XCTAssertFalse(moved)

        let outcome = try await desk.take(phone(serial), by: alice, process: leftIn, for: nil, apps: nil, queue: false)

        guard case .taken(let lease) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(lease.holder, carol)
        XCTAssertEqual(lease.process, leftIn)
        let current = await desk.current(alice, process: leftIn)
        let theirs = await desk.current(alice, process: resumedIn)
        XCTAssertEqual(current, carol)
        XCTAssertEqual(theirs, alice)
        let stored = try await store.all()
        XCTAssertEqual(stored.map(\.holder), [carol])
        XCTAssertEqual(stored.map(\.process), [leftIn])
    }

    /// A process's calls under its id before a `/clear` the cycle has not
    /// renamed yet, and after, are its: one phone, extended and let go of
    /// under either.
    func testAProcessHoldsItsPhoneUnderEitherIdOfItsClear() async throws {
        let (desk, _, _) = makeDesk()
        let carol = LeaseHolder.session(vendor: .claude, sessionID: "carol")
        _ = try await desk.take(phone(serial), by: alice, process: leftIn, for: nil, apps: nil, queue: false)

        let again = try await desk.take(phone(serial), by: carol, process: leftIn, for: nil, apps: nil, queue: false)
        guard case .extended(let lease) = again else { return XCTFail("\(again)") }
        XCTAssertEqual(lease.holder, alice)
        let dropped = try await desk.drop(device: serial, by: carol, process: leftIn)

        XCTAssertEqual(dropped?.holder, alice)
        let left = await desk.snapshot().leases
        XCTAssertEqual(left, [])
    }

    /// The conversation `/resume`d beside its running process finds the
    /// phone held, and cannot let it go; once that process is gone, it
    /// takes the phone up under the same id.
    func testAConversationResumedBesideARunningProcessFindsItsPhoneHeld() async throws {
        let running = ProcessSet(leftIn, resumedIn)
        let (desk, _, _) = makeDesk(running: { running.has($0) })
        _ = try await desk.take(phone(serial), by: alice, process: leftIn, for: nil, apps: nil, queue: false)

        let beside = try await desk.take(
            phone(serial), by: alice, process: resumedIn, for: nil, apps: nil, queue: true)
        let dropped = try await desk.drop(device: serial, by: alice, process: resumedIn)
        guard case .held(let lease, let waiting) = beside else { return XCTFail("\(beside)") }
        XCTAssertEqual(lease?.process, leftIn)
        XCTAssertEqual(waiting, [])
        XCTAssertNil(dropped)
        let still = await desk.snapshot().leases.map(\.process)
        XCTAssertEqual(still, [leftIn])

        running.set(resumedIn)
        let taken = try await desk.take(phone(serial), by: alice, process: resumedIn, for: nil, apps: nil, queue: false)
        guard case .extended(let up) = taken else { return XCTFail("\(taken)") }
        XCTAssertEqual(up.process, resumedIn)
    }

    /// The process that took the phone is gone, and the conversation
    /// `/resume`d under its id lets the phone go, named or not: the lease of
    /// a process gone is the id's (the sixth review of task 179).
    func testAConversationResumedAfterItsProcessLetsThePhoneGo() async throws {
        let running = ProcessSet(leftIn, resumedIn)
        let (desk, _, _) = makeDesk(running: { running.has($0) })
        _ = try await desk.take(phone(serial), by: alice, process: leftIn, for: nil, apps: nil, queue: false)
        running.set(resumedIn)

        let named = try await desk.dropOrUnqueue(device: serial, by: alice, process: resumedIn)
        let after = await desk.snapshot().leases

        guard case .dropped(let lease) = named else { return XCTFail("\(named)") }
        XCTAssertEqual(lease?.process, leftIn)
        XCTAssertEqual(after, [])
    }

    /// A process queued for the phone takes up, by `/resume`, the id of the
    /// process that holds it; that process gone, it lets the phone go, and the phone
    /// is not granted back to it from its own place (the seventh review of
    /// task 179).
    func testLettingGoOfAPhoneOfAProcessGoneLeavesTheOwnPlace() async throws {
        let running = ProcessSet(leftIn, resumedIn)
        let (desk, _, _) = makeDesk(running: { running.has($0) })
        _ = try await desk.take(phone(serial), by: alice, process: leftIn, for: nil, apps: nil, queue: false)
        let carol = LeaseHolder.session(vendor: .claude, sessionID: "carol")
        _ = try await desk.take(phone(serial), by: carol, process: resumedIn, for: nil, apps: nil, queue: true)
        _ = try await desk.rekey(from: carol, to: alice, process: resumedIn)
        let queued = await desk.snapshot().queues[serial, default: []].map(\.process)
        running.set(resumedIn)

        let dropped = try await desk.dropOrUnqueue(device: serial, by: alice, process: resumedIn)
        let after = await desk.snapshot()

        XCTAssertEqual(queued, [resumedIn])
        guard case .dropped(let lease) = dropped else { return XCTFail("\(dropped)") }
        XCTAssertEqual(lease?.process, leftIn)
        XCTAssertEqual(after.leases, [])
        XCTAssertEqual(after.queues[serial, default: []].count, 0)
    }

    /// A session unloaded while it waited and brought back in another process
    /// gives up its place, and is told that rather than that it let a phone
    /// go (task 480).
    func testASessionBroughtBackGivesUpThePlaceItWaitedIn() async throws {
        let running = ProcessSet(leftIn)
        let now = t0
        let desk = DeviceLeaseDesk(
            store: MemoryLeaseStore(), clock: { now }, isLive: { _ in true }, isRunning: { running.has($0) },
            fate: { _ in .asleep })
        _ = try await desk.take(phone(serial), by: bob, for: nil, apps: nil, queue: false)
        _ = try await desk.take(phone(serial), by: alice, process: leftIn, for: nil, apps: nil, queue: true)
        running.set(resumedIn)
        let asleep = await desk.snapshot().queues[serial, default: []].map(\.holder)
        XCTAssertEqual(asleep, [alice])

        let dropped = try await desk.dropOrUnqueue(device: serial, by: alice, process: resumedIn)

        guard case .unqueued = dropped else { return XCTFail("\(dropped)") }
        let after = await desk.snapshot()
        XCTAssertEqual(after.queues[serial, default: []].count, 0)
        XCTAssertEqual(after.leases.map(\.holder), [bob])
    }

    /// Two processes wait under one id after a rename: the conversation
    /// `/resume`d first, then the process that `/clear`ed into it. The phone
    /// goes to the first on a claim, and it takes it up and lets it go as
    /// its own: the other's place under the same id makes it no stranger.
    /// The second leaves its own place only (the fifth review of task 179).
    func testAClaimUnderAnIdAnotherProcessWaitsUnderIsTheOwners() async throws {
        let (desk, _, _) = makeDesk()
        let carol = LeaseHolder.session(vendor: .claude, sessionID: "carol")
        let p = phone(serial)
        _ = try await desk.take(p, by: bob, for: nil, apps: nil, queue: false)
        _ = try await desk.take(p, by: carol, process: resumedIn, for: nil, apps: nil, queue: true)
        _ = try await desk.take(p, by: alice, process: leftIn, for: nil, apps: nil, queue: true)
        _ = try await desk.rekey(from: alice, to: carol, process: leftIn)
        _ = try await desk.drop(device: serial, by: bob)

        let left = try await desk.dropOrUnqueue(device: serial, by: carol, process: leftIn)
        let taken = try await desk.take(p, by: carol, process: resumedIn, for: nil, apps: nil, queue: false)
        let dropped = try await desk.drop(device: serial, by: carol, process: resumedIn)

        XCTAssertEqual(left, .unqueued)
        guard case .extended(let lease) = taken else { return XCTFail("\(taken)") }
        XCTAssertEqual(lease.process, resumedIn)
        XCTAssertEqual(dropped?.process, resumedIn)
    }

    /// `/clear` renames what its process holds and the places it stands in,
    /// and nothing of the conversation `/resume`d under the same id in
    /// another process.
    func testRekeyRenamesWhatTheProcessHolds() async throws {
        let (desk, _, _) = makeDesk()
        let carol = LeaseHolder.session(vendor: .claude, sessionID: "carol")
        _ = try await desk.take(phone(serial), by: alice, process: leftIn, for: nil, apps: nil, queue: false)
        _ = try await desk.take(phone("other"), by: alice, process: resumedIn, for: nil, apps: nil, queue: false)
        _ = try await desk.take(phone("other"), by: bob, for: nil, apps: nil, queue: false)
        _ = try await desk.take(phone("other"), by: alice, process: leftIn, for: nil, apps: nil, queue: true)

        let moved = try await desk.rekey(from: alice, to: carol, process: leftIn)

        XCTAssertTrue(moved)
        let (leases, queues, _, _) = await desk.snapshot()
        let held = Dictionary(uniqueKeysWithValues: leases.map { ($0.device, $0.holder) })
        XCTAssertEqual(held[serial], carol)
        XCTAssertEqual(held["other"], alice)
        XCTAssertEqual(queues["other"]?.map(\.holder) ?? [], [])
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

    /// `drop_device` with no phone named from the conversation `/resume`d
    /// under an id another process handed on: it lets go of its own lease,
    /// and the session that left the id, waiting in the queue, gets the
    /// phone. Read again as of no process, the id would be the other's, and
    /// the drop would take that one out of the queue (the first review of
    /// task 179).
    func testDropOnlyFromAResumedConversationLetsGoOfItsOwn() async throws {
        let grants = GrantLog()
        let (desk, _, _) = makeDesk(grants: grants)
        let leftIn = ProcessIdentity(pid: 10, startTime: 1, uid: 501)
        let resumedIn = ProcessIdentity(pid: 20, startTime: 2, uid: 501)
        let cleared = LeaseHolder.session(vendor: .claude, sessionID: "alice-2")
        _ = try await desk.rekey(from: alice, to: cleared, process: leftIn)
        let p = phone(serial)
        _ = try await desk.take(p, by: alice, process: resumedIn, for: nil, apps: nil, queue: false)
        _ = try await desk.take(p, by: cleared, process: leftIn, for: nil, apps: nil, queue: true)

        let dropped = try await desk.dropOnly(by: alice, process: resumedIn)

        XCTAssertEqual(try dropped.get()?.holder, alice)
        XCTAssertEqual(grants.all.map(\.holder), [cleared])
    }

    /// A lease of an older build stands under an id with no process, and
    /// another running process carries that id now: the `/resume` there.
    /// The process leaving the id does not take the lease along: which of
    /// the two took it, nothing says (task 179).
    func testABareLeaseStaysWhenAnotherProcessCarriesItsId() async throws {
        let store = MemoryLeaseStore()
        let (desk, _, _) = makeDesk(store: store)
        let carol = LeaseHolder.session(vendor: .claude, sessionID: "carol")
        _ = try await desk.take(phone(serial), by: alice, for: nil, apps: nil, queue: false)

        let moved = try await desk.rekey(from: alice, to: carol, process: leftIn, bare: false)

        XCTAssertFalse(moved)
        let leases = await desk.snapshot().leases
        XCTAssertEqual(leases.map(\.holder), [alice])
    }
}
