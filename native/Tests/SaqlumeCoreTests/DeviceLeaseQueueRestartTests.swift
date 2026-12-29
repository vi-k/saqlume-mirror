import XCTest

@testable import SaqlumeCore

/// The queue for a phone over a restart of the helper (task 467): every desk
/// here is a new one on the database the last left, as the helper starts.
/// `tick()` is the sampling cycle's first look at the sessions and processes;
/// before it nobody is known to run.
final class DeviceLeaseQueueRestartTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private let alice = LeaseHolder.session(vendor: .claude, sessionID: "alice")
    private let bob = LeaseHolder.session(vendor: .claude, sessionID: "bob")
    private let carol = LeaseHolder.session(vendor: .codex, sessionID: "carol")
    private let dave = LeaseHolder.session(vendor: .claude, sessionID: "dave")

    private var world: RestartWorld!

    override func setUp() async throws {
        world = try await RestartWorld(start: t0)
        for (pid, holder) in [(1, alice), (2, bob), (4, dave)] {
            world.run(holder, in: Self.process(Int32(pid)))
        }
        // A thread of Codex's shared server: known by its id alone.
        world.run(carol, in: nil)
    }

    override func tearDown() async throws { await world.close() }

    private static func process(_ pid: Int32) -> ProcessIdentity {
        ProcessIdentity(pid: pid, startTime: 1, uid: 501)
    }

    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    @discardableResult
    private func take(
        _ desk: DeviceLeaseDesk, _ holder: LeaseHolder, for term: TimeInterval = 3600, queue: Bool = true
    ) async throws -> TakeOutcome {
        try await desk.take(
            LeasablePhone(key: "P1", platform: .ios, names: ["P1"], title: nil, connected: true),
            by: holder, process: world.process(of: holder), for: term, apps: nil, queue: queue)
    }

    /// The phone's holder and its queue, as the helper shows them.
    private func standing(_ desk: DeviceLeaseDesk) async -> [LeaseHolder?] {
        let book = await desk.snapshot()
        return [book.leases.first?.holder] + (book.queues["P1"] ?? []).map(\.holder)
    }

    /// Alice holds the phone, bob, carol and dave wait for it, ten seconds
    /// apart.
    private func queueOfThree(for term: TimeInterval = 3600) async throws -> DeviceLeaseDesk {
        let desk = world.desk()
        try await desk.load()
        for (index, holder) in [alice, bob, carol, dave].enumerated() {
            world.now = at(Double(index) * 10)
            try await take(desk, holder, for: term)
        }
        return desk
    }

    func testTheQueueStandsAsItStood() async throws {
        let first = try await queueOfThree()
        let before = await first.snapshot().queues

        world.now = at(100)
        let desk = world.desk()
        try await desk.load()
        let loaded = await standing(desk)
        XCTAssertEqual(loaded, [alice, bob, carol, dave])
        try await desk.tick()

        let after = await desk.snapshot().queues
        XCTAssertEqual(after["P1"]?.map(\.holder), [bob, carol, dave])
        XCTAssertEqual(after["P1"]?.map(\.since), [at(10), at(20), at(30)])
        XCTAssertEqual(after, before)
    }

    private func phone(_ key: String) -> LeasablePhone {
        LeasablePhone(key: key, platform: .ios, names: [key], title: nil, connected: true)
    }

    /// Alice holds P1 and dave P2, bob waits for either.
    private func eitherOfTwo() async throws -> DeviceLeaseDesk {
        let desk = world.desk()
        try await desk.load()
        for (holder, key) in [(alice, "P1"), (dave, "P2")] {
            _ = try await desk.take(
                phone(key), by: holder, process: world.process(of: holder), for: 3600, apps: nil, queue: false)
        }
        world.now = at(10)
        guard case .none = try await desk.take(
            anyOf: [phone("P1"), phone("P2")], by: bob, process: world.process(of: bob), for: 3600, apps: nil,
            queue: true)
        else { throw XCTSkip("bob got one of them") }
        return desk
    }

    /// The places of a request for any of several stand after a restart, and
    /// are still one request: the one that comes free ends it.
    func testARequestForAnyOfTwoStandsAsItStood() async throws {
        let before = await (try await eitherOfTwo()).snapshot().queues
        XCTAssertEqual(before.mapValues { $0.map(\.among) }, ["P1": [["P1", "P2"]], "P2": [["P1", "P2"]]])

        world.now = at(100)
        let desk = world.desk()
        try await desk.load()
        try await desk.tick()
        let after = await desk.snapshot().queues
        XCTAssertEqual(after, before)

        _ = try await desk.drop(device: "P2", by: dave, process: world.process(of: dave))
        XCTAssertEqual(world.granted.map(\.device), ["P2"])
        let begun = try await desk.take(
            anyOf: [phone("P1"), phone("P2")], by: bob, process: world.process(of: bob), for: 3600, apps: nil,
            queue: false)
        guard case .got("P2", .extended) = begun else { return XCTFail("\(begun)") }
        let left = await desk.snapshot()
        XCTAssertEqual(left.queues, [:])

        let last = world.desk()
        try await last.load()
        let kept = await last.snapshot()
        XCTAssertEqual(kept.queues, [:], "the end of the request is written for each device")
        XCTAssertEqual(kept.leases.first { $0.device == "P2" }?.holder, bob)
    }

    /// Another process under the same id gets nothing of the request of the
    /// first, and queues nowhere.
    func testAnotherProcessUnderTheIdHasNoPartInItsRequest() async throws {
        let desk = try await eitherOfTwo()
        try await desk.tick()
        _ = try await desk.drop(device: "P2", by: dave, process: world.process(of: dave))
        let before = await desk.snapshot()
        let outcome = try await desk.take(
            anyOf: [phone("P1"), phone("P2")], by: bob, process: Self.process(77), for: 3600, apps: nil, queue: true)
        guard case .none = outcome else { return XCTFail("\(outcome)") }
        let after = await desk.snapshot()
        XCTAssertEqual(after.leases, before.leases)
        XCTAssertEqual(after.queues, before.queues)
    }

    /// A `/clear` the cycle has not told of yet: what the caller waits for
    /// under its id before does not make the phone of another process under
    /// that id its own.
    func testASetAskedAfterAClearLeavesThePhoneOfAnotherProcess() async throws {
        let desk = world.desk()
        try await desk.load()
        let (mine, theirs) = (world.process(of: bob), Self.process(77))
        world.run(.session(vendor: .claude, sessionID: "beside"), in: theirs)
        _ = try await desk.take(phone("P1"), by: alice, process: world.process(of: alice), for: 3600, apps: nil, queue: false)
        _ = try await desk.take(phone("P1"), by: bob, process: mine, for: 3600, apps: nil, queue: true)
        _ = try await desk.take(phone("P2"), by: bob, process: theirs, for: 3600, apps: ["theirs"], queue: false)
        let before = await desk.snapshot().leases
        XCTAssertEqual(before.first { $0.device == "P2" }?.process, theirs)

        let cleared = LeaseHolder.session(vendor: .claude, sessionID: "cleared")
        world.run(cleared, in: mine)
        let outcome = try await desk.take(
            anyOf: [phone("P1"), phone("P2")], by: cleared, process: mine, for: 3600, apps: ["mine"], queue: false)

        guard case .none = outcome else { return XCTFail("\(outcome)") }
        let after = await desk.snapshot().leases
        XCTAssertEqual(after, before)
    }

    /// Held under the id after the `/clear`, waited for under the one before:
    /// both are the caller's, and it gets no second phone.
    func testASetAskedAfterAClearFindsThePhoneHeldUnderTheNewId() async throws {
        let desk = world.desk()
        try await desk.load()
        let mine = world.process(of: bob)
        let cleared = LeaseHolder.session(vendor: .claude, sessionID: "cleared")
        world.run(cleared, in: mine)
        _ = try await desk.take(phone("P1"), by: alice, process: world.process(of: alice), for: 3600, apps: nil, queue: false)
        _ = try await desk.take(phone("P1"), by: bob, process: mine, for: 3600, apps: nil, queue: true)
        _ = try await desk.take(phone("P2"), by: cleared, process: mine, for: 3600, apps: nil, queue: false)

        let outcome = try await desk.take(
            anyOf: [phone("P1"), phone("P2"), phone("P3")], by: cleared, process: mine, for: 3600, apps: nil,
            queue: true)

        guard case .got("P2", .extended) = outcome else { return XCTFail("\(outcome)") }
        let after = await desk.snapshot()
        XCTAssertEqual(after.leases.map(\.device), ["P1", "P2"])
        XCTAssertEqual(after.queues, [:], "the request made now stands for the one before the clear")
    }

    /// Brought back in another process, it lets go of the phone it was given
    /// before the cycle has seen it: the request ends with it.
    func testLettingGoOfWhatItGotInAnotherProcessEndsTheRequest() async throws {
        let desk = try await eitherOfTwo()
        _ = try await desk.drop(device: "P2", by: dave, process: world.process(of: dave))
        let given = await desk.snapshot().leases.first { $0.device == "P2" }
        XCTAssertEqual(given?.holder, bob)
        XCTAssertEqual(given?.claim, true)

        let back = Self.process(77)
        world.run(bob, in: back)
        let dropped = try await desk.drop(device: "P2", by: bob, process: back)

        XCTAssertEqual(dropped?.holder, bob)
        let after = await desk.snapshot()
        XCTAssertEqual(after.leases.map(\.device), ["P1"])
        XCTAssertEqual(after.queues, [:])
    }

    /// A session that asks again after the restart, told to or not, stands
    /// where it stood, once.
    func testAskingAgainKeepsTheOnePlace() async throws {
        _ = try await queueOfThree()
        let desk = world.desk()
        try await desk.load()
        for holder in [carol, bob] {
            let outcome = try await take(desk, holder)
            guard case .queued(let place, let waiting) = outcome else { return XCTFail("\(outcome)") }
            XCTAssertEqual(place, holder == bob ? 1 : 2)
            XCTAssertEqual(waiting.map(\.holder), [bob, carol, dave])
        }
    }

    /// The phone given back, or its lease run out, before the cycle has
    /// looked: nobody gets it blindly, and the first who runs gets it after.
    func testNothingIsHandedOutBeforeTheFirstLook() async throws {
        _ = try await queueOfThree()
        world.end(bob)
        let desk = world.desk()
        world.tableRead = false
        try await desk.load()
        _ = try await desk.drop(device: "P1", by: alice, process: world.process(of: alice))
        let free = await standing(desk)
        XCTAssertEqual(free, [nil, bob, carol, dave])

        world.tableRead = true
        try await desk.tick()
        let given = await standing(desk)
        XCTAssertEqual(given, [carol, dave])
    }

    /// A thread the tracker has not found yet keeps its place for the
    /// helper's first five minutes, and a phone that came free waits for it;
    /// once found, it gets the phone.
    func testAFreePhoneWaitsForASessionNotFoundYet() async throws {
        let first = try await queueOfThree()
        _ = try await first.drop(device: "P1", by: bob, process: world.process(of: bob))
        world.end(carol)

        world.now = at(100)
        let desk = world.desk()
        try await desk.load()
        try await desk.tick()
        _ = try await desk.drop(device: "P1", by: alice, process: world.process(of: alice))
        let waiting = await standing(desk)
        XCTAssertEqual(waiting, [nil, carol, dave])
        // The next in line does not get past it either.
        let outcome = try await take(desk, dave)
        guard case .queued(place: 2, _) = outcome else { return XCTFail("\(outcome)") }

        world.now = at(100 + DeviceLeaseBook.goneGrace - 1)
        try await desk.tick()
        let still = await standing(desk)
        XCTAssertEqual(still, [nil, carol, dave])

        world.run(carol, in: nil)
        try await desk.tick()
        let given = await standing(desk)
        XCTAssertEqual(given, [carol, dave])
    }

    /// Not found in five minutes, it leaves the queue, and the phone goes to
    /// the next one there. The desk's timer knows the moment.
    func testASessionNeverFoundLeavesAfterFiveMinutes() async throws {
        let first = try await queueOfThree()
        _ = try await first.drop(device: "P1", by: bob, process: world.process(of: bob))
        world.end(carol)

        world.now = at(100)
        let desk = world.desk()
        try await desk.load()
        try await desk.tick()
        _ = try await desk.drop(device: "P1", by: alice, process: world.process(of: alice))
        let armed = await desk.armedDeadline
        XCTAssertEqual(armed, at(100 + DeviceLeaseBook.goneGrace))

        world.now = at(100 + DeviceLeaseBook.goneGrace)
        try await desk.tick()
        let given = await standing(desk)
        XCTAssertEqual(given, [dave])
    }

    /// Found once, a session is judged as any other: gone later within the
    /// five minutes, it leaves the queue at once.
    func testASessionFoundOnceIsJudgedAsAnyOther() async throws {
        _ = try await queueOfThree()
        let desk = world.desk()
        try await desk.load()
        try await desk.tick()
        world.end(carol)
        try await desk.tick()
        let left = await standing(desk)
        XCTAssertEqual(left, [alice, bob, dave])
    }

    /// A lease that ran out while the helper was away takes no place with
    /// it, however long that was: the phone goes to the first of the
    /// waiters who still runs.
    func testALeaseEndedMeanwhileGoesToTheFirstWhoStillRuns() async throws {
        _ = try await queueOfThree()
        world.end(bob)
        world.now = at(30 * 3600)
        let desk = world.desk()
        try await desk.load()
        try await desk.tick()
        let given = await standing(desk)
        XCTAssertEqual(given, [carol, dave])
        XCTAssertEqual(world.granted.map(\.holder), [carol])
    }

    /// A restart while a free phone waits for a session not found loses no
    /// place either.
    func testAFreePhonesQueueSurvivesAnotherRestart() async throws {
        let first = try await queueOfThree()
        _ = try await first.drop(device: "P1", by: bob, process: world.process(of: bob))
        world.end(carol)
        let second = world.desk()
        try await second.load()
        try await second.tick()
        _ = try await second.drop(device: "P1", by: alice, process: world.process(of: alice))

        world.now = at(7200)
        let third = world.desk()
        try await third.load()
        let kept = await standing(third)
        XCTAssertEqual(kept, [nil, carol, dave])
        world.run(carol, in: nil)
        try await third.tick()
        let given = await standing(third)
        XCTAssertEqual(given, [carol, dave])
    }

    /// A session that ended while the helper was away, or left the queue
    /// before, is not in it after.
    func testTheEndedAndTheLeftDoNotComeBack() async throws {
        let first = try await queueOfThree()
        _ = try await first.drop(device: "P1", by: carol)
        world.end(dave)
        let desk = world.desk()
        try await desk.load()
        try await desk.tick()
        let left = await standing(desk)
        XCTAssertEqual(left, [alice, bob])
    }

    /// The waiter who got the phone waits for it no more, and the next
    /// restart knows it: the lease and the queue are written together.
    func testTheOneWhoGotThePhoneIsNotInItsQueue() async throws {
        let first = try await queueOfThree()
        _ = try await first.drop(device: "P1", by: alice, process: world.process(of: alice))
        let desk = world.desk()
        try await desk.load()
        try await desk.tick()
        let given = await standing(desk)
        XCTAssertEqual(given, [bob, carol, dave])
    }

    /// `/clear` while the helper was away: the cycle hands the old id's
    /// place on before its look, and the place is the new id's.
    func testAPlaceFollowsItsSessionToANewId() async throws {
        _ = try await queueOfThree()
        let next = LeaseHolder.session(vendor: .codex, sessionID: "carol-2")
        world.end(carol)
        let desk = world.desk()
        try await desk.load()
        let moved = try await desk.rekey(from: carol, to: next)
        XCTAssertTrue(moved)
        // Not found under the new id yet either: the place still stands.
        try await desk.tick()
        let unfound = await standing(desk)
        XCTAssertEqual(unfound, [alice, bob, next, dave])
        world.run(next, in: nil)
        try await desk.tick()
        let found = await standing(desk)
        XCTAssertEqual(found, [alice, bob, next, dave])
    }

    /// A place that did not reach the store is answered as not saved, with
    /// what was decided; the lease beside it stays as it was written.
    func testAPlaceNotWrittenIsToldSo() async throws {
        let desk = world.desk()
        try await desk.load()
        try await take(desk, alice)
        try await world.connection.executeScript(
            """
            CREATE TRIGGER refuse BEFORE INSERT ON device_lease_queue
            BEGIN SELECT RAISE(ABORT, 'refused'); END;
            """)
        do {
            try await take(desk, bob)
            XCTFail("the write was to fail")
        } catch let unsaved as DeviceLeaseUnsaved<TakeOutcome> {
            guard case .queued(place: 1, _) = unsaved.outcome else { return XCTFail("\(unsaved.outcome)") }
        }
        let held = try await world.connection.intScalar("SELECT count(*) FROM device_leases")
        XCTAssertEqual(held, 1)

        // The cycle writes it again once it can.
        try await world.connection.execute("DROP TRIGGER refuse")
        try await desk.tick()
        let restarted = world.desk()
        try await restarted.load()
        let kept = await standing(restarted)
        XCTAssertEqual(kept, [alice, bob])
    }

    /// The lease ended while the helper was away, the first in line is not
    /// found yet, and the Mac sleeps past everyone's wait: those who run lose
    /// nothing by it (the review of task 467).
    func testAMacAsleepWhileTheFirstIsAwaitedTakesNoPlace() async throws {
        let owner = LeaseHolder.owner
        // Who the phone goes to, and who waits after, by what comes first on
        // waking: the cycle with carol gone for good, the cycle with carol
        // found, the owner's hand, a call of dave's.
        for (waking, expected) in [
            ("gone", [bob, dave]), ("found", [carol, bob, dave]), ("seized", [owner, bob, dave]),
            ("asked", [bob, dave]),
        ] {
            try await world.empty()
            world.now = t0
            let first = world.desk()
            try await first.load()
            for holder in [alice, carol, bob, dave] { try await take(first, holder, for: 60) }

            world.end(carol)
            world.now = at(100)
            let desk = world.desk()
            try await desk.load()
            try await desk.tick()
            let awaited = await standing(desk)
            XCTAssertEqual(awaited, [nil, carol, bob, dave], waking)

            world.now = at(100 + 8 * 3600)
            let shown = await standing(desk)
            XCTAssertEqual(shown, [nil, bob, dave], waking)
            switch waking {
            case "found": world.run(carol, in: nil)
            case "seized": _ = try await desk.seize(device: "P1", platform: .ios)
            case "asked": try await take(desk, dave)
            default: break
            }
            try await desk.tick()
            let given = await standing(desk)
            XCTAssertEqual(given, expected, waking)
            world.run(carol, in: nil)
        }
    }

    /// The disk fails under a helper that runs: the place is told not saved,
    /// though the helper goes on in memory, and it reaches the database once
    /// that is back.
    func testAPlaceTakenWhileTheDatabaseIsGoneIsToldSoAndWrittenLater() async throws {
        let mode = PersistenceMode(generation: 1, clock: { [world = world!] in world.now })
        let connection = try world.connect()
        let installed = await mode.install(PersistentPersistence(connection: connection), generation: 1)
        XCTAssertTrue(installed)
        let desk = world.desk(on: mode)
        try await desk.load()
        try await take(desk, alice)

        try await connection.execute("PRAGMA query_only = ON")
        // The first write turns the helper to its memory, the second meets it
        // there already.
        for (place, holder) in [(1, bob), (2, dave)] {
            do {
                try await take(desk, holder)
                XCTFail("\(holder) was told its place is saved")
            } catch let unsaved as DeviceLeaseUnsaved<TakeOutcome> {
                guard case .queued(place: place, _) = unsaved.outcome else { return XCTFail("\(unsaved.outcome)") }
            }
        }
        let kind = await mode.backendKind()
        XCTAssertEqual(kind, .boundedMemory)

        let back = await mode.install(PersistentPersistence(connection: try world.connect()), generation: 1)
        XCTAssertTrue(back)
        try await desk.tick()
        await mode.shutdown()
        let restarted = world.desk()
        try await restarted.load()
        let kept = await standing(restarted)
        XCTAssertEqual(kept, [alice, bob, dave])
    }

    /// The database is not there as the helper starts: the desk knows it has
    /// not read it, and the queue comes back with the database.
    func testAQueueComesBackWithADatabaseThatWasGoneAtTheStart() async throws {
        _ = try await queueOfThree()
        let mode = PersistenceMode(generation: 1, clock: { [world = world!] in world.now })
        let desk = world.desk(on: mode)
        do {
            try await desk.load()
            XCTFail("no database was read")
        } catch {}
        var unread = await desk.unread
        XCTAssertTrue(unread)

        let back = await mode.install(PersistentPersistence(connection: try world.connect()), generation: 1)
        XCTAssertTrue(back)
        try await desk.load()
        try await desk.tick()
        unread = await desk.unread
        XCTAssertFalse(unread)
        let book = await standing(desk)
        XCTAssertEqual(book, [alice, bob, carol, dave])
        await mode.shutdown()
    }
}

/// The database and the machine around the desks of a case: the clock, who
/// runs and in which process, and whether the cycle has read the process
/// table yet. Until it has, every process counts as running, as in
/// `LiveStopSessionRegistry.running`.
private final class RestartWorld: @unchecked Sendable {
    let connection: SQLiteConnection
    private let root: URL
    private let lock = NSLock()
    private var date: Date
    private var live: [LeaseHolder: ProcessIdentity?] = [:]
    private var processes: [LeaseHolder: ProcessIdentity] = [:]
    private var read = true
    private var grants: [DeviceLease] = []

    init(start: Date) async throws {
        date = start
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("saqlume-lease-restart-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        connection = try SQLiteConnection(at: root.appendingPathComponent("saqlume.sqlite3"))
        try await SchemaMigrator(connection: connection).migrate()
    }

    /// Another connection to the same database.
    func connect() throws -> SQLiteConnection {
        try SQLiteConnection(at: root.appendingPathComponent("saqlume.sqlite3"))
    }

    /// The database as if no phone was ever leased.
    func empty() async throws {
        try await connection.executeScript("DELETE FROM device_leases; DELETE FROM device_lease_queue;")
    }

    func close() async {
        await connection.close()
        try? FileManager.default.removeItem(at: root)
    }

    var now: Date {
        get { lock.withLock { date } }
        set { lock.withLock { date = newValue } }
    }

    var tableRead: Bool {
        get { lock.withLock { read } }
        set { lock.withLock { read = newValue } }
    }

    var granted: [DeviceLease] { lock.withLock { grants } }

    func run(_ holder: LeaseHolder, in process: ProcessIdentity?) {
        lock.withLock {
            live[holder] = .some(process)
            processes[holder] = process
        }
    }

    func end(_ holder: LeaseHolder) { lock.withLock { live[holder] = nil } }

    /// The process a session calls from, kept once it ended.
    func process(of holder: LeaseHolder) -> ProcessIdentity? { lock.withLock { processes[holder] } }

    /// A desk begun now, whose timer never wakes: the cases tick it.
    func desk(on store: (any DeviceLeaseStore)? = nil) -> DeviceLeaseDesk {
        DeviceLeaseDesk(
            store: store ?? SQLiteDeviceLeaseStore(connection: connection),
            clock: { self.now },
            isLive: { holder in self.lock.withLock { self.live[holder] != nil } },
            isRunning: { process in
                self.lock.withLock { !self.read || self.live.values.contains { $0 == process } }
            },
            sleeper: { _ in try await Task.sleep(for: .seconds(3600)) },
            granted: { given in self.lock.withLock { self.grants += given.map(\.lease) } })
    }
}
