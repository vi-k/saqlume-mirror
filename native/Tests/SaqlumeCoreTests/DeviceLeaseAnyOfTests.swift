import XCTest

@testable import SaqlumeCore

/// A session that will do with any one of several devices (task 549): the
/// rules of the book for its places.
final class DeviceLeaseAnyOfTests: XCTestCase {
    private let alice = LeaseHolder.session(vendor: .claude, sessionID: "alice")
    private let bob = LeaseHolder.session(vendor: .codex, sessionID: "bob")
    private let carol = LeaseHolder.session(vendor: .claude, sessionID: "carol")
    private let dave = LeaseHolder.session(vendor: .claude, sessionID: "dave")

    /// `alice` holds A, `bob` holds B, `carol` waits for either.
    private func busy() -> AnyOfWorld {
        var world = AnyOfWorld()
        world.take("A", by: alice)
        world.take("B", by: bob)
        world.takeAny(["A", "B"], by: carol)
        return world
    }

    func testTheFirstReachableFreeOneIsTakenInTheOrderNamed() {
        var world = AnyOfWorld()
        world.take("A", by: alice)
        world.away = ["B"]
        let outcome = world.takeAny(["A", "B", "C", "D"], by: carol)
        guard case let .got(device, .taken(lease)) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(device, "C")
        XCTAssertEqual(lease.device, "C")
        XCTAssertTrue(world.book.queues.isEmpty)
    }

    func testOneHeldAlreadyIsExtendedRatherThanAnotherTaken() {
        var world = AnyOfWorld()
        world.take("B", by: carol)
        let outcome = world.takeAny(["A", "B"], by: carol)
        guard case let .got(device, .extended(lease)) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(device, "B")
        XCTAssertEqual(lease.holder, carol)
        XCTAssertNil(world.holder("A"))
    }

    func testWithoutWaitNothingIsChanged() {
        var world = AnyOfWorld()
        world.take("A", by: alice)
        world.take("B", by: bob)
        let before = world.book
        let outcome = world.takeAny(["A", "B"], by: carol, wait: false)
        guard case let .none(answers) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(answers.map(\.device), ["A", "B"])
        for answer in answers {
            guard case .held(.some, waiting: []) = answer.outcome else { return XCTFail("\(answer)") }
        }
        XCTAssertEqual(world.book, before)
    }

    func testItStandsInEachQueueWithItsOwnPlace() {
        var world = AnyOfWorld()
        world.take("A", by: alice)
        world.take("B", by: bob)
        world.take("B", by: dave, wait: true)
        let outcome = world.takeAny(["A", "B"], by: carol)
        guard case let .none(answers) = outcome else { return XCTFail("\(outcome)") }
        let places = answers.map { answer -> Int? in
            guard case let .queued(place, _) = answer.outcome else { return nil }
            return place
        }
        XCTAssertEqual(places, [1, 2])
        XCTAssertEqual(world.among("A", carol), ["A", "B"])
        XCTAssertEqual(world.among("B", carol), ["A", "B"])
    }

    // MARK: One of them comes free

    func testTheOneThatComesFreeIsItsAndTheOtherGoesPast() {
        var world = busy()
        world.take("B", by: dave, wait: true)
        world.drop("A", by: alice)
        XCTAssertEqual(world.holder("A"), carol)
        XCTAssertEqual(world.waiting("B"), [carol, dave], "the place stands until the term begins")
        XCTAssertEqual(world.shown("B"), [dave], "nobody is told of it")

        world.drop("B", by: bob)
        XCTAssertEqual(world.holder("B"), dave, "a session does not get two for one request")

        world.take("A", by: carol)
        XCTAssertEqual(world.waiting("B"), [])
    }

    func testTheTermBegunByTheSameSetEndsTheRequest() {
        var world = busy()
        world.drop("B", by: bob)
        let outcome = world.takeAny(["A", "B"], by: carol, wait: false)
        guard case let .got(device, .extended(lease)) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(device, "B")
        XCTAssertFalse(lease.claim)
        XCTAssertEqual(world.waiting("A"), [])
    }

    func testAPlaceServedElsewhereDoesNotHoldAnExtensionBack() {
        var world = busy()
        world.drop("A", by: alice)
        let outcome = world.take("B", by: bob, term: 20 * 3600)
        guard case .extended(let lease) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(lease.until, world.now.addingTimeInterval(20 * 3600))
    }

    func testThePlaceToldToTheNextDoesNotCountTheOneServed() {
        var world = busy()
        world.drop("A", by: alice)
        let outcome = world.take("B", by: dave, wait: true)
        guard case let .queued(place, waiting) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(place, 1)
        XCTAssertEqual(waiting.map(\.holder), [dave])
    }

    // MARK: When the request ends

    func testUnansweredItLeavesEveryQueue() {
        var world = busy()
        world.drop("A", by: alice)
        world.pass(DeviceLeaseBook.claim)
        XCTAssertNil(world.holder("A"))
        XCTAssertEqual(world.waiting("B"), [])
    }

    func testLettingGoOfWhatItGotUnbegunEndsTheRequest() {
        var world = busy()
        world.drop("A", by: alice)
        world.drop("A", by: carol)
        XCTAssertNil(world.holder("A"))
        XCTAssertEqual(world.waiting("B"), [])
    }

    func testTheOwnersHandLeavesTheOtherPlaces() {
        var world = busy()
        world.drop("A", by: alice)
        world.seize("A")
        XCTAssertEqual(world.holder("A"), .owner)
        XCTAssertEqual(world.shown("B"), [carol])
        world.drop("B", by: bob)
        XCTAssertEqual(world.holder("B"), carol)
    }

    func testLettingGoAtTheOwnersAskingLeavesTheOtherPlaces() {
        var world = busy()
        world.drop("A", by: alice)
        world.handOver("A")
        world.drop("A", by: carol)
        XCTAssertEqual(world.holder("A"), .owner)
        XCTAssertEqual(world.shown("B"), [carol])
    }

    func testTheHandOverRunningOutLeavesTheOtherPlaces() {
        var world = busy()
        world.drop("A", by: alice)
        world.handOver("A")
        world.pass(DeviceLeaseBook.handoverGrace)
        XCTAssertEqual(world.holder("A"), .owner)
        XCTAssertEqual(world.shown("B"), [carol])
    }

    func testASleeperReturnedToTheQueueWaitsForAllOfThem() {
        var world = busy()
        world.asleep = [carol]
        world.drop("A", by: alice)
        XCTAssertEqual(world.holder("A"), carol)
        world.window = .closed
        world.settle()
        XCTAssertNil(world.holder("A"))
        XCTAssertEqual(world.among("A", carol), ["A", "B"])
        XCTAssertEqual(world.among("B", carol), ["A", "B"])
    }

    func testASessionGoneLeavesEveryQueue() {
        var world = busy()
        world.dead = [carol]
        world.settle()
        XCTAssertTrue(world.book.queues.isEmpty)
    }

    func testGivingUpOneLeavesTheRest() {
        var world = busy()
        world.drop("A", by: carol)
        XCTAssertEqual(world.waiting("A"), [])
        XCTAssertEqual(world.among("B", carol), ["B"])
        world.away = ["B"]
        world.drop("B", by: bob)
        XCTAssertNil(world.holder("B"), "it asked for what can be used, and still does")
    }

    // MARK: One request in place of another

    func testANewSetTakesThePlaceOfTheOldOne() {
        var world = busy()
        world.take("C", by: dave)
        world.take("A", by: dave, wait: true)
        world.takeAny(["C", "A"], by: carol)
        XCTAssertEqual(world.waiting("A"), [carol, dave], "it stands where it stood")
        XCTAssertEqual(world.waiting("B"), [])
        XCTAssertEqual(world.among("A", carol), ["C", "A"])
        XCTAssertEqual(world.among("C", carol), ["C", "A"])
    }

    func testWaitingForOneOfThemAloneLeavesTheOthers() {
        var world = busy()
        world.take("B", by: carol, wait: true)
        XCTAssertEqual(world.waiting("A"), [])
        XCTAssertEqual(world.among("B", carol), [])
    }

    func testAskingOfOneWithoutWaitChangesNothing() {
        var world = busy()
        let before = world.book
        world.take("B", by: carol)
        XCTAssertEqual(world.book, before)
    }

    func testARequestAnsweredEndsTheEarlierOneItMeets() {
        var world = busy()
        world.takeAny(["B", "C"], by: carol)
        XCTAssertEqual(world.holder("C"), carol)
        XCTAssertTrue(world.book.queues.isEmpty)
    }

    func testRequestsWithNothingInCommonStandSideBySide() {
        var world = busy()
        world.take("C", by: alice)
        world.take("D", by: bob)
        world.takeAny(["C", "D"], by: carol)
        world.drop("A", by: alice)
        world.drop("D", by: bob)
        XCTAssertEqual(world.holder("A"), carol)
        XCTAssertEqual(world.holder("D"), carol)
    }

    // MARK: Out of reach

    func testOneOutOfReachIsPassedByAndGivenOnceItIsBack() {
        var world = busy()
        world.away = ["A"]
        world.drop("A", by: alice)
        XCTAssertNil(world.holder("A"))
        for _ in 0..<5 { world.pass(DeviceLeaseBook.claim) }
        XCTAssertEqual(world.shown("A"), [carol], "no patience runs out there")
        world.away = []
        world.settle()
        XCTAssertEqual(world.holder("A"), carol)
    }

    func testOneThatNamedTheDeviceAloneGetsItWhateverItsState() {
        var world = busy()
        world.take("A", by: dave, wait: true)
        world.away = ["A"]
        world.drop("A", by: alice)
        XCTAssertEqual(world.holder("A"), dave)
    }

    func testNothingIsGivenWhileTheListIsNotKnown() {
        var world = busy()
        world.unknown = true
        world.take("A", by: dave, wait: true)
        world.drop("A", by: alice)
        XCTAssertNil(world.holder("A"), "not to the one behind either")
        world.unknown = false
        world.settle()
        XCTAssertEqual(world.holder("A"), carol)
    }

    // MARK: Under another id, and after a restart

    func testTheRequestGoesOnUnderAnotherId() {
        var world = busy()
        _ = world.book.rename(carol, to: dave, now: world.now)
        world.settle()
        XCTAssertEqual(world.among("A", dave), ["A", "B"])
        world.drop("A", by: alice)
        world.take("A", by: dave)
        XCTAssertEqual(world.waiting("B"), [])
    }

    func testTwoRequestsThatMeetUnderOneIdAreOne() {
        var world = busy()
        world.take("C", by: alice)
        world.takeAny(["B", "C"], by: dave)
        _ = world.book.rename(dave, to: carol, now: world.now)
        world.settle()
        for device in ["A", "B", "C"] {
            XCTAssertEqual(world.waiting(device), [carol])
            XCTAssertEqual(Set(world.among(device, carol) ?? []), ["A", "B", "C"])
        }
        world.drop("C", by: alice)
        world.take("C", by: carol)
        XCTAssertTrue(world.book.queues.isEmpty)
    }

    /// The term begun was written, and the helper died before the rows of the
    /// other queues were.
    func testAWriteCutOffIsMendedAtTheStart() {
        var world = busy()
        var records = world.book.records
        world.drop("A", by: alice)
        world.take("A", by: carol)
        records["A"] = world.book.record(of: "A")
        world.restart(from: records)
        XCTAssertEqual(world.holder("A"), carol)
        XCTAssertEqual(world.waiting("B"), [])
    }

    // MARK: Any order of things

    /// What holds after every move, whatever came before it.
    func testRandomMovesKeepTheRules() {
        for seed in 1...150 {
            var dice = Dice(state: UInt64(seed))
            var world = AnyOfWorld()
            var log: [String] = []
            for _ in 0..<120 {
                log.append(world.move(&dice))
                if let broken = world.broken() {
                    XCTFail("seed \(seed): \(broken)\n" + log.suffix(12).joined(separator: "\n"))
                    return
                }
            }
        }
    }

    /// The requests for one device are answered alike whether the devices can
    /// be reached or not.
    func testRequestsForOneDeviceDoNotAskWhatIsReached() {
        for seed in 1...60 {
            var one = Dice(state: UInt64(seed))
            var other = one
            var seen = AnyOfWorld()
            var blind = AnyOfWorld()
            seen.single = true
            blind.single = true
            for _ in 0..<120 {
                _ = seen.move(&one)
                _ = blind.move(&other)
                blind.unknown = true
                XCTAssertEqual(seen.book, blind.book, "seed \(seed)")
            }
        }
    }
}

/// SplitMix64: the same moves for the same seed.
private struct Dice: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// A book and the world around it. Every call is settled, as the desk does.
private struct AnyOfWorld {
    var book = DeviceLeaseBook()
    var now = Date(timeIntervalSince1970: 1_000_000)
    var away: Set<String> = []
    var unknown = false
    var dead: Set<LeaseHolder> = []
    var asleep: Set<LeaseHolder> = []
    var window = LeaseWindow.open
    /// Those that had two given at the moment two sessions became one: each of
    /// the two had its own.
    var joined: Set<LeaseHolder> = []
    /// Requests for one device alone.
    var single = false

    static let devices = ["A", "B", "C", "D"]
    static let sessions = (1...5).map { LeaseHolder.session(vendor: .claude, sessionID: "s\($0)") }

    private var isLive: (LeaseHolder) -> Bool {
        let away = dead.union(asleep)
        return { !away.contains($0) }
    }

    private var sleepers: LeaseSleepers {
        let asleep = asleep
        let (missing, unknown) = (away, unknown)
        return LeaseSleepers(
            fate: { asleep.contains($0) ? .asleep : .gone }, window: window,
            reaches: { unknown ? nil : !missing.contains($0) })
    }

    mutating func settle() { _ = book.settle(now: now, isLive: isLive, sleepers: sleepers) }

    mutating func pass(_ seconds: TimeInterval) {
        now += seconds
        settle()
    }

    @discardableResult
    mutating func take(
        _ device: String, by holder: LeaseHolder, term: TimeInterval? = nil, wait: Bool = false
    ) -> TakeOutcome {
        let outcome = book.take(
            device, platform: .android, by: holder, for: term, apps: nil, queue: wait, now: now, isLive: isLive,
            sleepers: sleepers)
        settle()
        return outcome
    }

    @discardableResult
    mutating func takeAny(_ devices: [String], by holder: LeaseHolder, wait: Bool = true) -> AnyTakeOutcome {
        let outcome = book.takeAny(
            devices.map { LeaseWish(key: $0, platform: .android, reachable: !unknown && !away.contains($0)) },
            by: holder, for: nil, apps: nil, queue: wait, now: now, isLive: isLive, sleepers: sleepers)
        settle()
        return outcome
    }

    mutating func drop(_ device: String, by holder: LeaseHolder?) {
        _ = book.drop(device, by: holder, now: now, isLive: isLive)
        settle()
    }

    mutating func seize(_ device: String) {
        _ = book.seize(device, platform: .android, now: now, isLive: isLive)
        settle()
    }

    mutating func handOver(_ device: String, to target: HandoverTarget = .owner) {
        _ = book.handOver(device, to: target, grace: DeviceLeaseBook.handoverGrace, now: now, isLive: isLive)
        settle()
    }

    mutating func restart(from records: [String: DeviceLeaseRecord]? = nil) {
        let kept = records ?? book.records
        book = DeviceLeaseBook()
        for (_, record) in kept.sorted(by: { $0.key < $1.key }) { book.adopt(record, now: now, unfoundUntil: now) }
        settle()
    }

    func holder(_ device: String) -> LeaseHolder? { book.lease(of: device, now: now)?.holder }

    func waiting(_ device: String) -> [LeaseHolder] { (book.queues[device] ?? []).map(\.holder) }

    func shown(_ device: String) -> [LeaseHolder] {
        (book.standingQueues(now: now, isLive: isLive, sleepers: sleepers)[device] ?? []).map(\.holder)
    }

    func among(_ device: String, _ holder: LeaseHolder) -> [String]? {
        book.queues[device]?.first { $0.holder == holder }?.among
    }

    /// One thing a session, the owner or the world does. Returns what it was.
    mutating func move(_ dice: inout Dice) -> String {
        let device = Self.devices.randomElement(using: &dice)!
        let session = Self.sessions.randomElement(using: &dice)!
        let some = Array(Self.devices.shuffled(using: &dice).prefix(Int.random(in: 2...4, using: &dice)))
        let wait = Int.random(in: 0..<4, using: &dice) > 0
        let step = Int.random(in: 0..<22, using: &dice)
        joined = joined.filter { claims(of: $0) > 1 }
        switch step {
        case 0...3:
            take(device, by: session, term: 1200, wait: wait)
            return "\(session) takes \(device), wait \(wait)"
        case 4...9:
            if single {
                take(some[0], by: session, term: 1200, wait: wait)
            } else {
                takeAny(some, by: session, wait: wait)
            }
            return "\(session) takes any of \(some), wait \(wait)"
        case 10...12:
            drop(device, by: session)
            return "\(session) lets \(device) go"
        case 13:
            seize(device)
            return "the owner has \(device)"
        case 14:
            drop(device, by: nil)
            return "the owner lets \(device) go"
        case 15:
            handOver(device, to: wait ? .owner : .queue)
            return "the owner asks for \(device)"
        case 16:
            if away.remove(device) == nil { away.insert(device) }
            settle()
            return "\(device) in reach: \(!away.contains(device))"
        case 17:
            if asleep.remove(session) == nil { asleep.insert(session) }
            settle()
            return "\(session) asleep: \(asleep.contains(session))"
        case 18:
            window = window == .open ? .closed : .open
            settle()
            return "the window is \(window)"
        case 19:
            let other = Self.sessions.randomElement(using: &dice)!
            if other != session { _ = book.rename(session, to: other, now: now) }
            joined.formUnion(Self.sessions.filter { claims(of: $0) > 1 })
            settle()
            return "\(session) goes on as \(other)"
        case 20:
            restart()
            return "a restart"
        default:
            pass(Double(Int.random(in: 1...900, using: &dice)))
            return "time passes, \(now.timeIntervalSince1970)"
        }
    }

    private func claims(of holder: LeaseHolder) -> Int {
        book.leases.values.filter { $0.claim && $0.holder == holder }.count
    }

    /// The first rule the book does not keep now.
    func broken() -> String? {
        for (device, queue) in book.queues {
            if Set(queue.map(\.holder)).count != queue.count { return "two places of one session at \(device)" }
            for waiter in queue {
                if holder(device) == waiter.holder { return "\(waiter.holder) waits for \(device) it holds" }
                guard !waiter.among.isEmpty else { continue }
                if !waiter.among.contains(device) { return "the place at \(device) does not name it" }
                let its = waiter.among.compactMap { book.lease(of: $0, now: now) }
                    .filter { $0.holder == waiter.holder }
                if its.contains(where: { !$0.claim }) { return "\(waiter.holder) has one and waits at \(device)" }
                if its.count > 1, !joined.contains(waiter.holder) { return "\(waiter.holder) was given two for one request" }
                for other in waiter.among where !its.contains(where: { $0.device == other }) {
                    guard let same = among(other, waiter.holder) else {
                        return "\(waiter.holder) names \(other) at \(device) and does not stand there"
                    }
                    if Set(same) != Set(waiter.among) { return "\(waiter.holder): \(device) and \(other) disagree" }
                }
            }
            if holder(device) == nil, !unknown {
                for waiter in queue {
                    let able = isLive(waiter.holder) || window != .closed
                    let served = waiter.among.contains {
                        guard let lease = book.lease(of: $0, now: now) else { return false }
                        return lease.claim && lease.holder == waiter.holder
                    }
                    if able, waiter.among.isEmpty || (!away.contains(device) && !served) {
                        return "\(device) stands free with \(waiter.holder) waiting"
                    }
                }
            }
        }
        return nil
    }
}
