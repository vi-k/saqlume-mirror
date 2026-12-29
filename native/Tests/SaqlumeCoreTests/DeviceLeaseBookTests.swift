import XCTest

@testable import SaqlumeCore

final class DeviceLeaseBookTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private let phone = "R5CT123"
    private let alice = LeaseHolder.session(vendor: .claude, sessionID: "alice")
    private let bob = LeaseHolder.session(vendor: .codex, sessionID: "bob")
    private let carol = LeaseHolder.session(vendor: .claude, sessionID: "carol")

    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }
    private let allLive: (LeaseHolder) -> Bool = { _ in true }

    private func take(
        _ book: inout DeviceLeaseBook, _ holder: LeaseHolder, term: TimeInterval? = nil,
        apps: [String]? = nil, queue: Bool = false, now: TimeInterval = 0,
        live: ((LeaseHolder) -> Bool)? = nil
    ) -> TakeOutcome {
        book.take(
            phone, platform: .android, by: holder, for: term, apps: apps, queue: queue,
            now: at(now), isLive: live ?? allLive)
    }

    func testFreeDeviceIsTakenForFourHours() {
        var book = DeviceLeaseBook()
        let outcome = take(&book, alice)
        guard case .taken(let lease) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(lease.until, at(14400))
        XCTAssertEqual(lease.takenAt, at(0))
        XCTAssertEqual(lease.holder, alice)
        XCTAssertEqual(lease.apps, [])
        XCTAssertEqual(book.lease(of: phone, now: at(1)), lease)
    }

    func testSameHolderExtendsAndKeepsApps() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice, apps: ["com.a"])
        let outcome = take(&book, alice, term: 3600, now: 100)
        guard case .extended(let lease) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(lease.until, at(3700))
        XCTAssertEqual(lease.apps, ["com.a"])
        XCTAssertEqual(lease.takenAt, at(0))
    }

    func testExtensionWithAppsReplacesThem() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice, apps: ["com.a"])
        let outcome = take(&book, alice, apps: ["com.b", "com.c"], now: 10)
        guard case .extended(let lease) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(lease.apps, ["com.b", "com.c"])
    }

    func testOtherHolderGetsHeld() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice, apps: ["com.a"])
        let outcome = take(&book, bob, now: 5)
        guard case .held(let lease, let waiting) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(lease?.holder, alice)
        XCTAssertEqual(lease?.apps, ["com.a"])
        XCTAssertEqual(waiting, [])
    }

    func testPlainTakeDoesNotJumpTheQueue() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice, term: 60)
        _ = take(&book, bob, queue: true, now: 1)
        // Alice's lease ran out, settle has not run yet; Carol asks plainly.
        let outcome = take(&book, carol, now: 100)
        guard case .held(let lease, let waiting) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertNil(lease)
        XCTAssertEqual(waiting.map(\.holder), [bob])
    }

    /// Alice's lease ran out and settle has not run yet. Bob, first in the
    /// queue, asks plainly and takes the phone for a term of his own; Carol
    /// keeps her place behind him, and settle has nothing left to grant.
    func testTheFirstWaitersPlainTakeTakesAPhoneWhoseLeaseRanOut() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice, term: 60)
        _ = take(&book, bob, queue: true, now: 1)
        _ = take(&book, carol, queue: true, now: 2)
        let outcome = take(&book, bob, now: 100)
        guard case .taken(let lease) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(lease.holder, bob)
        XCTAssertEqual(lease.until, at(100 + 14400))
        XCTAssertEqual(book.queues[phone]?.map(\.holder), [carol])
        XCTAssertEqual(book.settle(now: at(100), isLive: allLive), [])
        XCTAssertEqual(book.lease(of: phone, now: at(101))?.holder, bob)
    }

    /// A take that would wait finds the phone free and takes it at once, for
    /// the full term, without a place in any queue.
    func testAWaitForAFreePhoneTakesIt() {
        var book = DeviceLeaseBook()
        let outcome = take(&book, alice, queue: true, now: 10)
        guard case .taken(let lease) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(lease.holder, alice)
        XCTAssertEqual(lease.until, at(10 + 14400))
        XCTAssertEqual(book.queues[phone]?.map(\.holder) ?? [], [])
    }

    func testWaitQueuesInOrder() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        let first = take(&book, bob, queue: true, now: 1)
        let second = take(&book, carol, queue: true, now: 2)
        guard case .queued(let p1, _) = first, case .queued(let p2, let waiting) = second else {
            return XCTFail("\(first) \(second)")
        }
        XCTAssertEqual(p1, 1)
        XCTAssertEqual(p2, 2)
        XCTAssertEqual(waiting.map(\.holder), [bob, carol])
    }

    /// Asked again, a waiter keeps its place and its end: how long it means
    /// to wait does not matter (the owner's word of 2026-12-01, «бери
    /// вариант 3»), the place stands to the lease's end and the claim after.
    func testRequeueKeepsPlace() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice, term: 600)
        _ = take(&book, bob, queue: true, now: 1)
        _ = take(&book, carol, queue: true, now: 2)
        let again = take(&book, bob, queue: true, now: 50)
        guard case .queued(let place, let waiting) = again else { return XCTFail("\(again)") }
        XCTAssertEqual(place, 1)
        XCTAssertEqual(waiting.map(\.holder), [bob, carol])
        XCTAssertEqual(waiting[0].since, at(1))
        XCTAssertEqual(waiting[0].until, at(1200))
    }

    func testDropWakesFirstLiveWaiterWithClaim() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        _ = take(&book, bob, queue: true, now: 1)
        _ = take(&book, carol, queue: true, now: 2)
        XCTAssertNotNil(book.drop(phone, by: alice, now: at(100), isLive: allLive))
        let granted = book.settle(now: at(100), isLive: allLive)
        XCTAssertEqual(granted.count, 1)
        XCTAssertEqual(granted.first?.holder, bob)
        XCTAssertEqual(granted.first?.until, at(700))
        XCTAssertEqual(granted.first?.platform, .android)
        XCTAssertEqual(book.lease(of: phone, now: at(101))?.holder, bob)
        XCTAssertEqual(book.queues[phone]?.map(\.holder), [carol])
    }

    func testDeadWaiterIsSkipped() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        _ = take(&book, bob, queue: true, now: 1)
        _ = take(&book, carol, queue: true, now: 2)
        _ = book.drop(phone, by: alice, now: at(100), isLive: allLive)
        let granted = book.settle(now: at(100)) { $0 != self.bob }
        XCTAssertEqual(granted.map(\.holder), [carol])
        XCTAssertNil(book.queues[phone])
    }

    /// A place does not run out before the lease ahead: it stands to the
    /// lease's end and the claim after it (tracker task 46). Before, a session
    /// queued at 09:50 for a phone leased to 12:49 could ask for two hours at
    /// most and lost its place at 11:50.
    func testAShortWaitOutlastsTheLeaseAhead() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        let queued = take(&book, bob, queue: true, now: 1)
        guard case .queued(1, let waiting) = queued else { return XCTFail("\(queued)") }
        XCTAssertEqual(waiting.map(\.until), [at(14400 + 600)])
        _ = book.settle(now: at(7300), isLive: allLive)
        XCTAssertEqual(
            book.standingQueues(now: at(7300), isLive: allLive)[phone]?.map(\.holder), [bob])
        let granted = book.settle(now: at(14400), isLive: allLive)
        XCTAssertEqual(granted.map(\.holder), [bob])
    }

    /// The second in line stands behind the lease the first starts on its
    /// claim, not only behind the one that stood when it queued: the first
    /// take on a claim starts a full term even with others waiting.
    func testTheSecondInLineOutlastsTheTermTheFirstStarts() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice, term: 600)
        _ = take(&book, bob, queue: true, now: 1)
        _ = take(&book, carol, queue: true, now: 2)
        XCTAssertEqual(book.settle(now: at(600), isLive: allLive).map(\.holder), [bob])
        _ = take(&book, bob, term: 3600, now: 700)
        _ = book.settle(now: at(700), isLive: allLive)
        XCTAssertEqual(
            book.standingQueues(now: at(700), isLive: allLive)[phone]?.map(\.until),
            [at(700 + 3600 + 600)])
        XCTAssertEqual(book.settle(now: at(4300), isLive: allLive).map(\.holder), [carol])
    }

    /// The owner's lease holds the places behind it too.
    func testPlacesOutlastTheOwnersLease() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice, term: 600)
        _ = take(&book, bob, queue: true, now: 1)
        _ = book.seize(phone, platform: .android, now: at(10), isLive: allLive)
        _ = book.settle(now: at(10), isLive: allLive)
        XCTAssertEqual(
            book.standingQueues(now: at(10), isLive: allLive)[phone]?.map(\.until),
            [at(10 + 14400 + 600)])
    }

    /// A dead waiter's place goes, however long the lease ahead.
    func testADeadWaiterBehindALongLeaseIsDropped() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        _ = take(&book, bob, queue: true, now: 1)
        _ = take(&book, carol, queue: true, now: 2)
        let bobGone: (LeaseHolder) -> Bool = { $0 != self.bob }
        _ = book.drop(phone, by: alice, now: at(100), isLive: bobGone)
        XCTAssertEqual(book.settle(now: at(100), isLive: bobGone).map(\.holder), [carol])
    }

    func testUnusedClaimPassesToNextWaiter() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        _ = take(&book, bob, queue: true, now: 1)
        _ = take(&book, carol, queue: true, now: 2)
        _ = book.drop(phone, by: alice, now: at(100), isLive: allLive)
        _ = book.settle(now: at(100), isLive: allLive)
        let granted = book.settle(now: at(701), isLive: allLive)
        XCTAssertEqual(granted.map(\.holder), [carol])
        XCTAssertEqual(granted.first?.until, at(1301))
        XCTAssertEqual(book.lease(of: phone, now: at(702))?.holder, carol)
    }

    func testExpiredLeaseIsFree() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice, term: 60)
        XCTAssertNil(book.lease(of: phone, now: at(60)))
        let outcome = take(&book, bob, now: 61)
        guard case .taken(let lease) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(lease.holder, bob)
        XCTAssertEqual(lease.until, at(61 + 14400))
    }

    func testDropByOtherHolderIsRefused() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        XCTAssertNil(book.drop(phone, by: bob, now: at(10), isLive: allLive))
        XCTAssertEqual(book.lease(of: phone, now: at(11))?.holder, alice)
    }

    func testDropByAWaiterTakesItsPlaceAndNoOneElses() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        _ = take(&book, bob, queue: true, now: 10)
        _ = take(&book, carol, queue: true, now: 20)
        XCTAssertTrue(book.waits(bob, for: phone))

        XCTAssertNil(book.drop(phone, by: bob, now: at(30), isLive: allLive))
        XCTAssertEqual(book.lease(of: phone, now: at(31))?.holder, alice)
        XCTAssertFalse(book.waits(bob, for: phone))
        XCTAssertEqual(book.queues[phone]?.map(\.holder), [carol])

        // Alice lets go: the claim is Carol's, not the place Bob left.
        _ = book.drop(phone, by: alice, now: at(40), isLive: allLive)
        _ = book.settle(now: at(40), isLive: allLive)
        XCTAssertEqual(book.lease(of: phone, now: at(41))?.holder, carol)
    }

    func testOwnersHandDropsAnyLease() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        XCTAssertEqual(book.drop(phone, by: nil, now: at(10), isLive: allLive)?.holder, alice)
        XCTAssertNil(book.lease(of: phone, now: at(11)))
    }

    func testNextDeadlineIsEarliestOfLeasesAndWaiters() {
        var book = DeviceLeaseBook()
        XCTAssertNil(book.nextDeadline(isLive: allLive))
        _ = take(&book, alice, term: 1000)
        _ = book.take(
            "other", platform: .ios, by: bob, for: 500, apps: nil, queue: false, now: at(0),
            isLive: allLive)
        // Carol's place stands to alice's end and the claim after it.
        _ = take(&book, carol, queue: true, now: 0)
        XCTAssertEqual(book.nextDeadline(isLive: allLive), at(500))
        _ = book.settle(now: at(501), isLive: allLive)
        XCTAssertEqual(book.nextDeadline(isLive: allLive), at(1000))
    }

    func testOwnerIsAlwaysLive() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        _ = take(&book, .owner, queue: true, now: 1)
        _ = book.drop(phone, by: alice, now: at(10), isLive: allLive)
        let granted = book.settle(now: at(10)) { _ in false }
        XCTAssertEqual(granted.map(\.holder), [.owner])
    }

    // MARK: - A holder renamed

    func testRenameHandsTheLeaseOver() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice, apps: ["com.a"])
        XCTAssertTrue(book.rename(alice, to: carol, now: at(1)))
        let lease = book.lease(of: phone, now: at(1))
        XCTAssertEqual(lease?.holder, carol)
        XCTAssertEqual(lease?.apps, ["com.a"])
        XCTAssertEqual(lease?.until, at(14400))
        XCTAssertEqual(lease?.takenAt, at(0))
    }

    func testRenameHandsThePlaceInTheQueueOver() {
        var book = DeviceLeaseBook()
        _ = take(&book, bob, term: 600)
        _ = take(&book, alice, queue: true, now: 5)
        XCTAssertTrue(book.rename(alice, to: carol, now: at(6)))
        XCTAssertEqual(book.queues[phone], [LeaseWaiter(holder: carol, until: at(1200), since: at(5))])
        // The renamed waiter is the one the phone goes to.
        _ = book.drop(phone, by: bob, now: at(10), isLive: allLive)
        let granted = book.settle(now: at(10)) { $0 == carol }
        XCTAssertEqual(granted.map(\.holder), [carol])
    }

    func testRenameMergesTwoPlacesOfTheSameQueue() {
        var book = DeviceLeaseBook()
        _ = take(&book, bob, term: 3000)
        _ = take(&book, carol, queue: true, now: 5)
        _ = take(&book, alice, queue: true, now: 10)
        XCTAssertTrue(book.rename(alice, to: carol, now: at(11)))
        XCTAssertEqual(book.queues[phone], [LeaseWaiter(holder: carol, until: at(3600), since: at(5))])
    }

    /// After `/clear` the new id asked for its own phone, still under the old
    /// id, and queued for it (trace `holder.out` of the lease model).
    func testRenameTakesTheNewHolderOutOfTheQueueForItsOwnPhone() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        _ = take(&book, carol, queue: true, now: 5)
        _ = take(&book, bob, queue: true, now: 10)
        XCTAssertTrue(book.rename(alice, to: carol, now: at(11)))
        XCTAssertEqual(book.lease(of: phone, now: at(11))?.holder, carol)
        XCTAssertEqual(book.queues[phone]?.map(\.holder), [bob])
        // Letting go hands the phone on, not back.
        _ = book.drop(phone, by: carol, now: at(20), isLive: allLive)
        XCTAssertEqual(book.settle(now: at(20), isLive: allLive).map(\.holder), [bob])
    }

    func testRenameOfNobodyChangesNothing() {
        var book = DeviceLeaseBook()
        _ = take(&book, bob)
        let before = book
        XCTAssertFalse(book.rename(alice, to: carol, now: at(1)))
        XCTAssertEqual(book, before)
    }

    /// The lease ran out and the timer has not settled yet when the cycle
    /// renames (tracker task 6, trace of `RekeyKeepsNewPlace` in the lease
    /// model): the new id stood in the queue behind its own old id, and keeps
    /// its place; the phone goes to it as soon as `settle` runs.
    func testRenameLeavesAnExpiredLeaseAndTheNewIdsPlace() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice, term: 60)
        _ = take(&book, carol, queue: true, now: 5)
        XCTAssertFalse(book.rename(alice, to: carol, now: at(60)))
        XCTAssertEqual(book.leases[phone]?.holder, alice)
        XCTAssertEqual(book.queues[phone]?.map(\.holder), [carol])
        XCTAssertEqual(book.settle(now: at(60), isLive: allLive).map(\.holder), [carol])
    }

    /// The expired lease stays behind while the old id's place in another
    /// phone's queue still becomes the new id's.
    func testRenameMovesThePlacesPastAnExpiredLease() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice, term: 60)
        _ = book.take(
            "P2", platform: .android, by: bob, for: nil, apps: nil, queue: false,
            now: at(0), isLive: allLive)
        _ = book.take(
            "P2", platform: .android, by: alice, for: nil, apps: nil, queue: true,
            now: at(5), isLive: allLive)
        XCTAssertTrue(book.rename(alice, to: carol, now: at(61)))
        XCTAssertEqual(book.leases[phone]?.holder, alice)
        XCTAssertEqual(book.queues["P2"]?.map(\.holder), [carol])
    }

    // MARK: - Taking a phone back from a session

    private func handOver(
        _ book: inout DeviceLeaseBook, to target: HandoverTarget, now: TimeInterval,
        live: ((LeaseHolder) -> Bool)? = nil
    ) -> HandOverOutcome {
        book.handOver(
            phone, to: target, grace: DeviceLeaseBook.handoverGrace, now: at(now),
            isLive: live ?? allLive)
    }

    func testSeizeGivesAHeldPhoneToTheOwnerPastTheQueue() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        _ = take(&book, bob, queue: true, now: 5)
        let lease = book.seize(phone, platform: .android, now: at(100), isLive: allLive)
        XCTAssertEqual(lease.holder, .owner)
        XCTAssertEqual(lease.until, at(100 + 14400))
        XCTAssertEqual(lease.takenAt, at(100))
        XCTAssertEqual(book.lease(of: phone, now: at(101)), lease)
        // The queue stands as it stood, for when the owner lets go.
        XCTAssertEqual(book.queues[phone]?.map(\.holder), [bob])
    }

    func testHandOverToTheOwnerEndsTheHoldersTermAfterTheGrace() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice, apps: ["com.a"])
        _ = take(&book, bob, queue: true, now: 5)
        let outcome = handOver(&book, to: .owner, now: 100)
        guard case .handingOver(let lease, let handover) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(lease.holder, alice)
        XCTAssertEqual(lease.until, at(400))
        XCTAssertEqual(lease.apps, ["com.a"])
        XCTAssertEqual(handover, LeaseHandover(to: .owner, until: at(400)))
        XCTAssertEqual(book.handovers[phone], handover)

        // At its end the owner has the phone, before the one in the queue.
        let granted = book.settle(now: at(400), isLive: allLive)
        XCTAssertEqual(granted.map(\.holder), [.owner])
        XCTAssertEqual(book.lease(of: phone, now: at(401))?.holder, .owner)
        XCTAssertEqual(book.lease(of: phone, now: at(401))?.until, at(400 + 14400))
        XCTAssertNil(book.handovers[phone])
        XCTAssertEqual(book.queues[phone]?.map(\.holder), [bob])
    }

    func testAHolderThatLetsGoEarlyHandsTheOwnerThePhoneAtOnce() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        _ = handOver(&book, to: .owner, now: 100)
        XCTAssertNotNil(book.drop(phone, by: alice, now: at(200), isLive: allLive))
        let granted = book.settle(now: at(200), isLive: allLive)
        XCTAssertEqual(granted.map(\.holder), [.owner])
        XCTAssertEqual(book.lease(of: phone, now: at(201))?.until, at(200 + 14400))
    }

    func testHandOverToTheQueueGoesToTheFirstWaiterAfterTheGrace() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        _ = take(&book, bob, queue: true, now: 5)
        _ = handOver(&book, to: .queue, now: 100)
        XCTAssertEqual(book.settle(now: at(399), isLive: allLive), [])
        let granted = book.settle(now: at(400), isLive: allLive)
        XCTAssertEqual(granted.map(\.holder), [bob])
        XCTAssertEqual(granted.first?.until, at(400 + DeviceLeaseBook.claim))
        XCTAssertNil(book.handovers[phone])
    }

    func testHandOverToAnEmptyQueueFreesThePhone() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        _ = handOver(&book, to: .queue, now: 100)
        XCTAssertEqual(book.settle(now: at(400), isLive: allLive), [])
        XCTAssertNil(book.lease(of: phone, now: at(401)))
        XCTAssertNil(book.handovers[phone])
    }

    func testHandOverKeepsAnEarlierEnd() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice, term: 60)
        let outcome = handOver(&book, to: .owner, now: 10)
        guard case .handingOver(let lease, let handover) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(lease.until, at(60))
        XCTAssertEqual(handover.until, at(60))
    }

    func testAHolderHandingOverCannotExtendPastIt() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        _ = handOver(&book, to: .owner, now: 100)
        let outcome = take(&book, alice, apps: ["com.b"], now: 200)
        guard case .extended(let lease) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(lease.until, at(400))
        XCTAssertEqual(lease.apps, ["com.b"])
        XCTAssertEqual(book.handovers[phone]?.to, .owner)
    }

    func testASecondPressKeepsTheEndAndTakesTheNewTarget() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        _ = handOver(&book, to: .queue, now: 100)
        let outcome = handOver(&book, to: .owner, now: 200)
        guard case .handingOver(let lease, let handover) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(lease.until, at(400))
        XCTAssertEqual(handover, LeaseHandover(to: .owner, until: at(400)))
    }

    func testAnEndedSessionHandsOverAtOnce() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        _ = take(&book, bob, queue: true, now: 5)
        let alice = self.alice
        let gone: (LeaseHolder) -> Bool = { [alice] in $0 != alice }

        var toOwner = book
        let seized = handOver(&toOwner, to: .owner, now: 100, live: gone)
        guard case .seized(let lease) = seized else { return XCTFail("\(seized)") }
        XCTAssertEqual(lease.holder, .owner)
        XCTAssertNil(toOwner.handovers[phone])

        var toQueue = book
        let dropped = handOver(&toQueue, to: .queue, now: 100, live: gone)
        guard case .dropped(let ended) = dropped else { return XCTFail("\(dropped)") }
        XCTAssertEqual(ended.holder, alice)
        XCTAssertEqual(toQueue.settle(now: at(100), isLive: gone).map(\.holder), [bob])
    }

    func testAFreePhoneHasNothingToHandOver() {
        var book = DeviceLeaseBook()
        XCTAssertEqual(handOver(&book, to: .owner, now: 0), .free)
        XCTAssertTrue(book.handovers.isEmpty)
    }

    /// A forgotten key keeps nothing a settle could hand on: neither the
    /// queue nor a handover to the owner.
    func testForgetHandsThePhoneToNobody() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        _ = take(&book, bob, queue: true, now: 5)
        _ = handOver(&book, to: .owner, now: 100)
        XCTAssertEqual(book.forget(phone, now: at(200))?.holder, alice)
        XCTAssertEqual(book.settle(now: at(200 + DeviceLeaseBook.handoverGrace), isLive: allLive), [])
        XCTAssertNil(book.lease(of: phone, now: at(200 + DeviceLeaseBook.handoverGrace)))
        XCTAssertNil(book.queues[phone])
        XCTAssertNil(book.handovers[phone])
        XCTAssertTrue(book.claims.isEmpty)
    }

    func testTheOwnersDropEndsTheHandover() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        _ = take(&book, bob, queue: true, now: 5)
        _ = handOver(&book, to: .owner, now: 100)
        _ = book.drop(phone, by: nil, now: at(200), isLive: allLive)
        XCTAssertEqual(book.settle(now: at(200), isLive: allLive).map(\.holder), [bob])
        XCTAssertNil(book.handovers[phone])
    }

    // The handover's end passed and the timer has not settled yet: the take
    // that finds the expired lease completes the handover first (trace
    // `handover.out` of the lease model, 2026-11-27).

    func testATakeAfterAHandoverToTheOwnerRanOutFindsTheOwnersPhone() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        _ = handOver(&book, to: .owner, now: 100)
        let outcome = take(&book, bob, now: 450)
        guard case .held(let lease, _) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(lease?.holder, .owner)
        XCTAssertEqual(lease?.until, at(450 + 14400))
        XCTAssertNil(book.handovers[phone])
    }

    func testTheHolderAskedToLetGoDoesNotTakeThePhoneBackAfterItsEnd() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        _ = handOver(&book, to: .owner, now: 100)
        let outcome = take(&book, alice, now: 450)
        guard case .held(let lease, _) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(lease?.holder, .owner)
    }

    func testATakeAfterAHandoverToTheQueueRanOutTakesAFreePhoneInFull() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        _ = handOver(&book, to: .queue, now: 100)
        let outcome = take(&book, bob, now: 450)
        guard case .taken(let lease) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(lease.until, at(450 + 14400))
        XCTAssertNil(book.handovers[phone])
        // Nothing is left to cut bob's term or to give his phone away after him.
        guard case .extended(let longer) = take(&book, bob, now: 500) else { return XCTFail() }
        XCTAssertEqual(longer.until, at(500 + 14400))
        _ = book.drop(phone, by: bob, now: at(600), isLive: allLive)
        XCTAssertEqual(book.settle(now: at(600), isLive: allLive), [])
        XCTAssertNil(book.lease(of: phone, now: at(601)))
    }

    func testATakeAfterAHandoverToTheQueueRanOutLeavesThePhoneToTheQueue() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        _ = take(&book, carol, queue: true, now: 5)
        _ = handOver(&book, to: .queue, now: 100)
        let outcome = take(&book, bob, now: 450)
        guard case .held(nil, let waiting) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(waiting.map(\.holder), [carol])
        XCTAssertNil(book.handovers[phone])
        XCTAssertEqual(book.settle(now: at(450), isLive: allLive).map(\.holder), [carol])
    }

    func testSeizeEndsTheHandover() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        _ = handOver(&book, to: .queue, now: 100)
        _ = book.seize(phone, platform: .android, now: at(150), isLive: allLive)
        XCTAssertNil(book.handovers[phone])
        XCTAssertEqual(book.lease(of: phone, now: at(500))?.holder, .owner)
    }

    // Past a live waiter a lease is extended by an hour in all: «продление при
    // очереди: не больше часа», the owner's word of 2026-12-28 (task 601).

    /// The end `alice`'s take for `term` at `now` comes to, and whether it is
    /// answered `kept`.
    private func extend(
        _ book: inout DeviceLeaseBook, _ term: TimeInterval?, now: TimeInterval,
        file: StaticString = #filePath, line: UInt = #line
    ) -> (end: TimeInterval, kept: Bool) {
        let outcome = take(&book, alice, term: term, now: now)
        _ = book.settle(now: at(now), isLive: allLive)
        switch outcome {
        case .extended(let lease): return (lease.until.timeIntervalSince(t0), false)
        case .kept(let lease, _): return (lease.until.timeIntervalSince(t0), true)
        default:
            XCTFail("\(outcome)", file: file, line: line)
            return (0, false)
        }
    }

    /// `alice` holds the phone for an hour, `bob` waits for it.
    private func anHourWithAWaiter() -> DeviceLeaseBook {
        var book = DeviceLeaseBook()
        _ = take(&book, alice, term: 3600)
        _ = take(&book, bob, queue: true, now: 1)
        _ = book.settle(now: at(1), isLive: allLive)
        return book
    }

    func testAHolderAddsAnHourInPartsWhileAnotherWaits() {
        var book = anHourWithAWaiter()
        XCTAssertTrue(extend(&book, 3600, now: 1800) == (5400, false))
        XCTAssertEqual(book.queues[phone]?.map(\.until), [at(5400 + 600)], "the place outlasts the lease")
        XCTAssertTrue(extend(&book, 3600, now: 3600) == (7200, false))
        XCTAssertTrue(extend(&book, 3600, now: 3700) == (7200, true))
        XCTAssertEqual(book.nextDeadline(isLive: allLive), at(7200))
        XCTAssertEqual(book.settle(now: at(7200), isLive: allLive).map(\.holder), [bob])
    }

    func testAskingForMoreThanTheHourGivesTheHour() {
        var book = anHourWithAWaiter()
        XCTAssertTrue(extend(&book, 14400, now: 100) == (7200, false))
        XCTAssertTrue(extend(&book, 14400, now: 200) == (7200, true))
    }

    /// Less may be asked for, and it gives nothing back above the limit.
    func testAShorterTermDoesNotMoveTheLimit() {
        var book = anHourWithAWaiter()
        XCTAssertTrue(extend(&book, 60, now: 100) == (160, false))
        XCTAssertTrue(extend(&book, 14400, now: 110) == (7200, false))
    }

    /// With the queue gone the term is the holder's to name, and the next
    /// queue finds an hour to add to the end it has then.
    func testANewQueueGivesANewHour() {
        var book = anHourWithAWaiter()
        XCTAssertTrue(extend(&book, 14400, now: 100) == (7200, false))
        _ = book.drop(phone, by: bob, now: at(200), isLive: allLive)
        XCTAssertTrue(extend(&book, 10000, now: 200) == (10200, false))
        _ = take(&book, carol, queue: true, now: 300)
        XCTAssertTrue(extend(&book, 86400, now: 400) == (13800, false))
        XCTAssertTrue(extend(&book, 86400, now: 500) == (13800, true))
    }

    /// The owner asked for the phone back: no hour is left, nor after a
    /// restart, which forgets the request and not the limit.
    func testAPhoneAskedBackIsNotExtendedNorAfterARestart() {
        var book = anHourWithAWaiter()
        XCTAssertTrue(extend(&book, 3600, now: 1800) == (5400, false))
        _ = book.handOver(phone, to: .queue, grace: 300, now: at(2000), isLive: allLive)
        XCTAssertTrue(extend(&book, 3600, now: 2010) == (2300, true))

        var restarted = DeviceLeaseBook()
        restarted.adopt(book.record(of: phone), now: at(2020), unfoundUntil: at(2020))
        XCTAssertNil(restarted.handovers[phone])
        XCTAssertTrue(extend(&restarted, 3600, now: 2030) == (2300, true))
    }

    /// The owner asked for a phone the session had from the queue and had not
    /// started on: a restart forgets the request, and the first take is held
    /// to the end it gave while others wait.
    func testAClaimAskedBackKeepsItsEndAfterARestart() {
        for waits in [true, false] {
            var book = anHourWithAWaiter()
            if waits { _ = take(&book, carol, queue: true, now: 2) }
            _ = book.drop(phone, by: alice, now: at(10), isLive: allLive)
            XCTAssertEqual(book.settle(now: at(10), isLive: allLive).map(\.holder), [bob])
            _ = book.handOver(phone, to: .queue, grace: 300, now: at(20), isLive: allLive)

            var restarted = DeviceLeaseBook()
            restarted.adopt(book.record(of: phone), now: at(30), unfoundUntil: at(30))
            for now in [40.0, 50] {
                _ = take(&restarted, bob, term: 14400, now: now)
                guard let lease = restarted.leases[phone] else { return XCTFail("\(waits)") }
                XCTAssertEqual(lease.holder, bob)
                XCTAssertFalse(lease.claim)
                // With nobody behind it the term is the holder's to name.
                XCTAssertEqual(lease.until, at(waits ? 320 : now + 14400))
            }
        }
    }

    /// A restart in the middle of the hour gives no second one.
    func testARestartKeepsTheLimit() {
        var book = anHourWithAWaiter()
        XCTAssertTrue(extend(&book, 3600, now: 1800) == (5400, false))
        var restarted = DeviceLeaseBook()
        restarted.adopt(book.record(of: phone), now: at(1900), unfoundUntil: at(1900))
        XCTAssertTrue(extend(&restarted, 14400, now: 2000) == (7200, false))
    }

    /// The limit goes with the lease to the session's next id and process.
    func testTheLimitGoesToTheNextIdAndProcess() {
        let (first, second) = (
            ProcessIdentity(pid: 1, startTime: 1, uid: 501), ProcessIdentity(pid: 2, startTime: 1, uid: 501))
        var book = DeviceLeaseBook()
        func take(_ holder: LeaseHolder, in process: ProcessIdentity?, _ term: TimeInterval, now: TimeInterval)
            -> TakeOutcome
        {
            book.take(
                phone, platform: .android, by: holder, process: process, for: term, apps: nil, queue: holder == bob,
                now: at(now), isLive: allLive, running: { $0 == (now < 300 ? first : second) })
        }
        _ = take(alice, in: first, 3600, now: 0)
        _ = take(bob, in: nil, 60, now: 1)
        _ = take(alice, in: first, 5000, now: 100)
        XCTAssertTrue(book.rename(alice, to: carol, now: at(200)))
        // Brought back in another process, it calls before the cycle saw it.
        guard case .extended(let lease) = take(carol, in: second, 14400, now: 400) else { return XCTFail() }
        XCTAssertEqual(lease.process, second)
        XCTAssertEqual(lease.until, at(7200))
    }

    /// A take that names no term, made to look or to change the apps, moves
    /// nothing.
    func testATakeWithoutATermKeepsTheEndWhileAnotherWaits() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice, apps: ["com.a"])
        _ = take(&book, bob, queue: true, now: 1)
        let outcome = take(&book, alice, apps: ["com.b"], now: 100)
        guard case .kept(let lease, let waiting) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(lease.until, at(14400))
        XCTAssertEqual(lease.apps, ["com.b"], "the apps are the holder's to change")
        XCTAssertEqual(waiting.map(\.holder), [bob])
        XCTAssertEqual(book.lease(of: phone, now: at(101)), lease)
    }

    func testAHolderWithALiveWaiterMayAskForLess() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        _ = take(&book, bob, queue: true, now: 1)
        let outcome = take(&book, alice, term: 60, now: 100)
        guard case .extended(let lease) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(lease.until, at(160))
    }

    /// Gone waiters keep no end. A wait past its time behind a lease in force
    /// is no longer a case: the place stands to the lease's end (task 46).
    func testGoneWaitersNoLongerKeepTheEnd() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        _ = take(&book, bob, queue: true, now: 1)
        _ = take(&book, carol, queue: true, now: 2)
        let alice = self.alice
        let outcome = take(&book, alice, now: 100) { $0 == alice }
        guard case .extended(let lease) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(lease.until, at(100 + 14400))
    }

    func testTheOwnerWithALiveWaiterAddsNoMoreThanAnHourToo() {
        var book = DeviceLeaseBook()
        _ = take(&book, .owner)
        _ = take(&book, bob, queue: true, now: 1)
        let outcome = take(&book, .owner, term: 86400, now: 100)
        guard case .extended(let lease) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(lease.until, at(14400 + 3600))
    }

    func testAClaimStartsItsTermWithOthersWaitingAndGetsAnHourAfter() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        _ = take(&book, bob, queue: true, now: 1)
        _ = take(&book, carol, queue: true, now: 2)
        _ = book.drop(phone, by: alice, now: at(100), isLive: allLive)
        XCTAssertEqual(book.settle(now: at(100), isLive: allLive).map(\.holder), [bob])
        XCTAssertEqual(book.claims, [phone])

        let started = take(&book, bob, term: 1800, now: 200)
        guard case .extended(let lease) = started else { return XCTFail("\(started)") }
        XCTAssertEqual(lease.until, at(2000))
        XCTAssertEqual(lease.takenAt, at(100))
        XCTAssertEqual(book.claims, [])

        let again = take(&book, bob, term: 14400, now: 300)
        guard case .extended(let longer) = again else { return XCTFail("\(again)") }
        XCTAssertEqual(longer.until, at(2000 + 3600))
        guard case .kept(let kept, let waiting) = take(&book, bob, term: 14400, now: 400) else { return XCTFail() }
        XCTAssertEqual(kept.until, at(2000 + 3600))
        XCTAssertEqual(waiting.map(\.holder), [carol])
    }

    func testAClaimLetGoOrRunOutIsForgotten() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        _ = take(&book, bob, queue: true, now: 1)
        _ = book.drop(phone, by: alice, now: at(100), isLive: allLive)
        _ = book.settle(now: at(100), isLive: allLive)
        XCTAssertNotNil(book.drop(phone, by: bob, now: at(150), isLive: allLive))
        XCTAssertEqual(book.claims, [])

        _ = take(&book, carol, now: 150)
        _ = take(&book, bob, queue: true, now: 160)
        guard case .kept = take(&book, carol, now: 170) else { return XCTFail() }

        // A claim nobody started runs out, and the next one is the next waiter's.
        var unused = DeviceLeaseBook()
        _ = take(&unused, alice)
        _ = take(&unused, bob, queue: true, now: 1)
        _ = take(&unused, carol, queue: true, now: 2)
        _ = unused.drop(phone, by: alice, now: at(100), isLive: allLive)
        _ = unused.settle(now: at(100), isLive: allLive)
        XCTAssertEqual(unused.settle(now: at(700), isLive: allLive).map(\.holder), [carol])
        XCTAssertEqual(unused.claims, [phone])
    }

    /// A claim is stored with its lease: after a restart its holder's first
    /// take still starts the term it asks for, though others wait.
    func testAClaimIsKeptByARestart() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice)
        _ = take(&book, bob, queue: true, now: 1)
        _ = book.drop(phone, by: alice, now: at(100), isLive: allLive)
        _ = book.settle(now: at(100), isLive: allLive)

        var restarted = DeviceLeaseBook(leases: Array(book.leases.values))
        XCTAssertEqual(restarted.claims, [phone])
        _ = take(&restarted, carol, queue: true, now: 150)
        let outcome = take(&restarted, bob, now: 200)
        guard case .extended(let lease) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(lease.until, at(200 + DeviceLeaseBook.defaultTerm))
        XCTAssertEqual(restarted.claims, [])
    }

    // MARK: - A holder gone, a Mac asleep

    /// A holder the cycle finds gone keeps its phone for `goneGrace`, then
    /// the phone goes to the queue, long before its term ends.
    func testAGoneHolderLetsItsPhoneGoAfterTheGrace() {
        var book = DeviceLeaseBook()
        let gone: (LeaseHolder) -> Bool = { [alice] in $0 != alice }
        _ = take(&book, alice)
        _ = take(&book, bob, queue: true, now: 1)
        book.notice(now: at(100), isLive: gone)
        XCTAssertEqual(book.goneSince, [alice: at(100)])
        XCTAssertEqual(book.nextDeadline(isLive: gone), at(100 + DeviceLeaseBook.goneGrace))

        book.notice(now: at(200), isLive: gone)
        XCTAssertEqual(book.goneSince, [alice: at(100)], "the count goes on from the first look")
        XCTAssertEqual(book.settle(now: at(399), isLive: gone), [])
        XCTAssertEqual(book.lease(of: phone, now: at(399))?.holder, alice)
        let granted = book.settle(now: at(400), isLive: gone)
        XCTAssertEqual(granted.map(\.holder), [bob])
        XCTAssertEqual(book.goneSince, [:])
    }

    /// A holder seen again keeps its phone: the next look ends its count, and
    /// a settle before that look asks whether it is gone still.
    func testAHolderSeenAgainKeepsItsPhone() {
        var book = DeviceLeaseBook()
        let gone: (LeaseHolder) -> Bool = { [alice] in $0 != alice }
        _ = take(&book, alice)
        _ = take(&book, bob, queue: true, now: 1)
        book.notice(now: at(100), isLive: gone)

        XCTAssertEqual(book.settle(now: at(500), isLive: allLive), [])
        XCTAssertEqual(book.lease(of: phone, now: at(500))?.holder, alice)
        XCTAssertEqual(
            book.nextDeadline(isLive: allLive), at(14400), "the lease's end, not the count")
        book.notice(now: at(510), isLive: allLive)
        XCTAssertEqual(book.goneSince, [:])
        XCTAssertEqual(book.settle(now: at(900), isLive: gone), [])
        XCTAssertEqual(book.lease(of: phone, now: at(900))?.holder, alice)
    }

    /// The owner is nobody's session: nobody counts him gone.
    func testTheOwnerIsNeverGone() {
        var book = DeviceLeaseBook()
        _ = take(&book, .owner)
        book.notice(now: at(100), isLive: { _ in false })
        XCTAssertEqual(book.goneSince, [:])
    }

    /// `/clear` after the process died: the count goes on under the new id,
    /// from when the session went.
    func testAGoneCountGoesOnUnderTheNewId() {
        var book = DeviceLeaseBook()
        let nobody: (LeaseHolder) -> Bool = { $0 == .owner }
        _ = take(&book, alice)
        _ = take(&book, bob, queue: true, now: 1, live: nobody)
        book.notice(now: at(100), isLive: nobody)
        XCTAssertTrue(book.rename(alice, to: carol, now: at(200)))
        XCTAssertEqual(book.goneSince, [carol: at(100)])
        _ = book.settle(now: at(400), isLive: nobody)
        XCTAssertNil(book.lease(of: phone, now: at(400)))
    }

    /// The timer late by a Mac's sleep: the phone goes to the first live one
    /// who was waiting when the term came, not to nobody because every wait
    /// ran out in the sleep (the owner's word of 2026-11-28, «Отдать
    /// ждавшему»). Every place stood to the term's end and the claim after it
    /// (task 46), so both wait on, in their order.
    func testAfterASleepThePhoneGoesToWhoWaitedWhenTheTermCame() {
        var book = DeviceLeaseBook()
        _ = take(&book, alice, term: 1000)
        _ = take(&book, carol, queue: true, now: 0)
        _ = take(&book, bob, queue: true, now: 0)
        let granted = book.settle(now: at(5000), isLive: allLive)
        XCTAssertEqual(granted.map(\.holder), [carol])
        XCTAssertEqual(granted.first?.until, at(5000 + DeviceLeaseBook.claim))
        XCTAssertEqual(book.queues[phone]?.map(\.holder), [bob])
    }

    /// The same for a gone holder whose grace ran out in the sleep.
    func testAfterASleepAGoneHoldersPhoneGoesToWhoWaitedThen() {
        var book = DeviceLeaseBook()
        let gone: (LeaseHolder) -> Bool = { [alice] in $0 != alice }
        _ = take(&book, alice)
        _ = take(&book, bob, queue: true, now: 0)
        book.notice(now: at(100), isLive: gone)
        let granted = book.settle(now: at(9000), isLive: gone)
        XCTAssertEqual(granted.map(\.holder), [bob])
    }

    /// The owner's hand on a phone that came due in a sleep, before the timer:
    /// a drop leaves it to who waited then, a seize keeps their places.
    func testTheOwnersHandAfterASleepKeepsTheWaitersOfThen() {
        var dropped = DeviceLeaseBook()
        _ = take(&dropped, alice, term: 1000)
        _ = take(&dropped, bob, queue: true, now: 0)
        XCTAssertNil(dropped.drop(phone, by: nil, now: at(5000), isLive: allLive))
        XCTAssertEqual(dropped.settle(now: at(5000), isLive: allLive).map(\.holder), [bob])

        var seized = DeviceLeaseBook()
        _ = take(&seized, alice, term: 1000)
        _ = take(&seized, bob, queue: true, now: 0)
        _ = seized.seize(phone, platform: .android, now: at(5000), isLive: allLive)
        _ = seized.settle(now: at(5000), isLive: allLive)
        XCTAssertEqual(seized.queues[phone]?.map(\.holder), [bob])
        // Behind the owner's lease now, to its end and the claim after it.
        XCTAssertEqual(
            seized.queues[phone]?.first?.until,
            at(5000 + DeviceLeaseBook.defaultTerm + DeviceLeaseBook.claim))
    }

    // MARK: - Two processes under one id (task 179)

    private let leaving = ProcessIdentity(pid: 401, startTime: 1, uid: 501)
    private let resumed = ProcessIdentity(pid: 402, startTime: 2, uid: 501)

    /// A process that goes on under an id another process already waits
    /// under — `/clear` there, `/resume` of that conversation here — keeps
    /// its own place: the two places are not one caller's (the fourth
    /// review of task 179).
    func testARenameOntoAnIdAnotherProcessWaitsUnderKeepsBothPlaces() {
        var book = DeviceLeaseBook()
        _ = take(&book, carol)
        _ = book.take(
            phone, platform: .android, by: bob, process: resumed, for: nil, apps: nil, queue: true,
            now: at(1), isLive: allLive)
        _ = book.take(
            phone, platform: .android, by: alice, process: leaving, for: nil, apps: nil, queue: true,
            now: at(2), isLive: allLive)

        _ = book.rename(where: { $0 == alice && $1 == leaving }, to: bob, process: leaving, now: at(3))

        XCTAssertEqual(book.queues[phone]?.map(\.holder), [bob, bob])
        XCTAssertEqual(book.queues[phone]?.map(\.process), [resumed, leaving])
    }

    /// Two processes under one id hold a phone each: the one whose process
    /// ended lets its phone go after `goneGrace`, though the id lives on in
    /// the other.
    func testAProcessGoneLetsItsPhoneGoThoughItsIdLivesOn() {
        var book = DeviceLeaseBook()
        let other = "R5CT999"
        _ = book.take(
            phone, platform: .android, by: alice, process: leaving, for: nil, apps: nil, queue: false,
            now: at(0), isLive: allLive)
        _ = book.take(
            other, platform: .android, by: alice, process: resumed, for: nil, apps: nil, queue: false,
            now: at(0), isLive: allLive)
        let running: (ProcessIdentity) -> Bool = { [resumed] in $0 == resumed }

        book.notice(now: at(100), isLive: allLive, running: running)
        _ = book.settle(now: at(100 + DeviceLeaseBook.goneGrace), isLive: allLive, running: running)

        XCTAssertNil(book.lease(of: phone, now: at(400)))
        XCTAssertEqual(book.lease(of: other, now: at(400))?.process, resumed)
    }
}
