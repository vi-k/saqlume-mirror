import XCTest

@testable import SaqlumeCore

/// The rules of the queue for sessions unloaded while they wait (task 480),
/// on the book alone.
final class DeviceLeaseSleepersTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private let phone = "R5CT123"
    private let alice = LeaseHolder.session(vendor: .claude, sessionID: "alice")
    private let bob = LeaseHolder.session(vendor: .claude, sessionID: "bob")
    private let carol = LeaseHolder.session(vendor: .codex, sessionID: "carol")

    private var book = DeviceLeaseBook()
    private var fates: [LeaseHolder: LeaseFate] = [:]
    private var window = LeaseWindow.open
    private var live: Set<ProcessIdentity> = []

    /// Alice holds the phone; bob, then carol wait.
    override func setUp() {
        live = Set((1...3).map(process))
        for (pid, holder) in [(1, alice), (2, bob), (3, carol)] { take(holder, in: Int32(pid), queue: true) }
    }

    private func process(_ pid: Int) -> ProcessIdentity { ProcessIdentity(pid: Int32(pid), startTime: 1, uid: 501) }

    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    private var sleepers: LeaseSleepers {
        LeaseSleepers(fate: { [fates] in fates[$0] ?? .gone }, window: window)
    }

    @discardableResult
    private func take(
        _ holder: LeaseHolder, in pid: Int32, for term: TimeInterval? = nil, queue: Bool = false,
        now: TimeInterval = 0
    ) -> TakeOutcome {
        book.take(
            phone, platform: .android, by: holder, process: process(Int(pid)), for: term, apps: nil, queue: queue,
            now: at(now), isLive: { _ in false }, running: { [live] in live.contains($0) }, sleepers: sleepers)
    }

    @discardableResult
    private func settle(now: TimeInterval) -> [DeviceLease] {
        book.settle(
            now: at(now), isLive: { _ in false }, running: { [live] in live.contains($0) }, sleepers: sleepers)
    }

    private func drop(_ holder: LeaseHolder, in pid: Int, now: TimeInterval) {
        _ = book.drop(
            phone, by: holder, process: process(pid), now: at(now), isLive: { _ in false },
            running: { [live] in live.contains($0) })
    }

    private func sleep(_ holder: LeaseHolder, _ pid: Int, as fate: LeaseFate = .asleep) {
        live.remove(process(pid))
        fates[holder] = fate
    }

    private var waiting: [LeaseHolder] { (book.queues[phone] ?? []).map(\.holder) }

    /// What became of the session decides whether its place stands.
    func testAPlaceStandsByWhatBecameOfItsSession() {
        for (fate, stands) in [
            (LeaseFate.asleep, true), (.unsure, true), (.live(process(9)), true), (.gone, false),
        ] {
            book = DeviceLeaseBook()
            fates = [:]
            setUp()
            sleep(bob, 2, as: fate)
            settle(now: 1)
            XCTAssertEqual(waiting, stands ? [bob, carol] : [carol], "\(fate)")
        }
    }

    /// While it is not known what became of the first one the phone waits:
    /// neither the next in line nor a plain take gets past it.
    func testAFreePhoneWaitsForTheWordOfTheFirst() {
        sleep(bob, 2, as: .unsure)
        drop(alice, in: 1, now: 1)
        XCTAssertEqual(settle(now: 1), [])
        guard case .held(nil, _) = take(carol, in: 3, now: 2) else { return XCTFail("carol got past bob") }

        fates[bob] = .asleep
        XCTAssertEqual(settle(now: 5).map(\.holder), [bob])
    }

    /// A place of a session asleep does not run out, however long the phone
    /// passed it by.
    func testAPlacePassedByDoesNotRunOut() {
        sleep(bob, 2)
        window = .closed
        drop(alice, in: 1, now: 1)
        XCTAssertEqual(settle(now: 1).map(\.holder), [carol])
        drop(carol, in: 3, now: 2)
        for hour in 1...30 { settle(now: Double(hour) * 3600) }
        XCTAssertEqual(waiting, [bob])
        XCTAssertNil(book.leases[phone])

        // Free to anybody meanwhile, and for the whole term.
        guard case .taken(let lease) = take(alice, in: 1, for: 600, now: 110_000) else {
            return XCTFail("a free phone was held for one asleep")
        }
        XCTAssertEqual(lease.until, at(110_600))
        guard case .extended = take(alice, in: 1, for: 1200, now: 110_010) else {
            return XCTFail("one asleep kept the holder from more")
        }
        window = .open
        guard case .extended(let longer) = take(alice, in: 1, for: 7200, now: 110_020) else {
            return XCTFail("an hour is the holder's to add")
        }
        XCTAssertEqual(longer.until, at(111_210 + 3600), "with the window there it waits as any other")
    }

    /// The place, and a phone given, go to the process that brings the
    /// session back; there is one place, where the first stood.
    func testWhatASessionHeldGoesToItsNewProcess() {
        sleep(bob, 2)
        settle(now: 1)
        live.insert(process(9))
        // It asks before the cycle knows of the process.
        take(bob, in: 9, queue: true, now: 2)
        XCTAssertEqual(waiting, [bob, carol])
        XCTAssertEqual(book.queues[phone]?.first?.process, process(9))
        XCTAssertEqual(book.queues[phone]?.first?.since, at(0))

        sleep(bob, 9)
        drop(alice, in: 1, now: 3)
        settle(now: 3)
        XCTAssertEqual(book.leases[phone]?.holder, bob)
        live.insert(process(10))
        fates[bob] = .live(process(10))
        settle(now: 4)
        XCTAssertEqual(book.leases[phone]?.process, process(10))
        XCTAssertEqual(book.leases[phone]?.claim, true)
    }

    /// Another process of the conversation that runs keeps its own place
    /// (task 179).
    func testAPlaceOfARunningProcessIsNotMoved() {
        live.insert(process(9))
        take(bob, in: 9, queue: true, now: 1)
        XCTAssertEqual(book.queues[phone]?.map(\.process), [process(2), process(3), process(9)])
        fates[bob] = .live(process(9))
        settle(now: 2)
        XCTAssertEqual(book.queues[phone]?.map(\.process), [process(2), process(3), process(9)])
    }

    /// A phone given to one asleep and not taken goes back to the head of
    /// its queue once the window is closed; one it took does not.
    func testAPhoneGivenGoesBackWhenTheWindowCloses() {
        sleep(bob, 2)
        drop(alice, in: 1, now: 1)
        settle(now: 1)
        window = .away
        settle(now: 2)
        XCTAssertEqual(book.leases[phone]?.holder, bob)
        window = .closed
        XCTAssertEqual(settle(now: 3).map(\.holder), [carol])
        XCTAssertEqual(waiting, [bob])

        live.insert(process(2))
        drop(carol, in: 3, now: 4)
        take(bob, in: 2, now: 5)
        sleep(bob, 2)
        settle(now: 6)
        XCTAssertEqual(book.leases[phone]?.holder, bob)
    }

    /// The window closed over a phone given to one asleep, and the Mac slept
    /// past every wait: the one awake that was waiting has the phone, as
    /// after any term the desk was late for.
    func testAPhoneGivenGoesBackLateToTheOneThatWaited() {
        sleep(bob, 2)
        drop(alice, in: 1, now: 1)
        XCTAssertEqual(settle(now: 1).map(\.holder), [bob])
        window = .closed
        XCTAssertEqual(settle(now: 16_000).map(\.holder), [carol])
        XCTAssertEqual(waiting, [bob])
    }

    /// A session asleep has the whole of `goneGrace` for a phone given to
    /// it, though it was found gone before, holding another.
    func testAPhoneGivenIsWaitedForFromWhenItWasGiven() {
        _ = book.take(
            "tablet", platform: .android, by: bob, process: process(2), for: nil, apps: nil, queue: false, now: at(0),
            isLive: { _ in false }, running: { [live] in live.contains($0) }, sleepers: sleepers)
        sleep(bob, 2)
        func notice(now: TimeInterval) {
            book.notice(now: at(now), isLive: { _ in false }, running: { [live] in live.contains($0) })
        }
        notice(now: 1)
        drop(alice, in: 1, now: 290)
        XCTAssertEqual(settle(now: 290).map(\.holder), [bob])
        notice(now: 305)
        settle(now: 305)
        XCTAssertNil(book.leases["tablet"])
        XCTAssertEqual(book.leases[phone]?.holder, bob)
        notice(now: 591)
        XCTAssertEqual(settle(now: 591).map(\.holder), [carol])
    }

    /// A session over for good leaves every queue and lets go of a phone
    /// given to it and not taken, not of one it took.
    func testASessionOverLeavesItsPlaces() {
        func leave(_ holder: LeaseHolder, _ pid: Int) {
            book.leave(holder, process: process(pid), running: { [live] in live.contains($0) })
        }
        leave(bob, 2)
        XCTAssertEqual(waiting, [carol])
        leave(alice, 1)
        XCTAssertEqual(book.leases[phone]?.holder, alice)
        drop(alice, in: 1, now: 1)
        settle(now: 1)
        leave(carol, 3)
        XCTAssertNil(book.leases[phone])
    }

    // MARK: - LeaseSleeperWatch

    /// A conversation the files name is in doubt while neither asleep nor
    /// live, one they stopped naming for `memory` cycles more, and neither
    /// for longer than `patience`.
    func testASessionIsInDoubtForAWhileOnly() {
        var watch = LeaseSleeperWatch()
        let one: Set<String> = ["claude one"]
        XCTAssertEqual(watch.unsure(known: one, asleep: [], live: one), [])
        for _ in 0..<watch.pace.looks(in: LeaseSleeperWatch.patience) {
            XCTAssertEqual(watch.unsure(known: one, asleep: [], live: []), one)
        }
        XCTAssertEqual(watch.unsure(known: one, asleep: [], live: []), [])

        XCTAssertEqual(watch.unsure(known: one, asleep: one, live: []), [])
        for _ in 0..<watch.pace.looksToBeGone {
            XCTAssertEqual(watch.unsure(known: [], asleep: [], live: []), one)
        }
        XCTAssertEqual(watch.unsure(known: [], asleep: [], live: []), [])
        XCTAssertEqual(watch.unsure(known: [], asleep: [], live: one), [])
    }
}
