import XCTest

@testable import SaqlumeCore

/// Tokens a case can predict: `t1`, `t2`, … written as 32 hex digits.
private final class Tokens {
    private var issued = 0

    func next() -> String {
        issued += 1
        return Self.name(issued)
    }

    static func name(_ n: Int) -> String { String(format: "%032x", n) }
}

/// One rule of `LoadBook` a case.
final class LoadBookTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let one = LoadConnection(1)
    private let two = LoadConnection(2)
    private let three = LoadConnection(3)

    private func ask(_ label: String, root: ProcessIdentity? = nil) -> LoadAsk {
        LoadAsk(label: label, command: ["scripts/check.sh"], cwd: "/w", session: "claude s", root: root)
    }

    /// A book past its grace at `start + grace`.
    private func readyBook(places: Int = 2) -> (LoadBook, Date) {
        var book = LoadBook(places: places)
        book.cycled(now: start)
        return (book, start.addingTimeInterval(LoadBook.grace))
    }

    // MARK: - Share, class, token

    func testShareDividesTheCoresAndHalfTheMemoryByThePlaces() {
        let share = LoadShare.of(ncpu: 14, memsize: 36 * 1024 * 1024 * 1024, places: 2)
        XCTAssertEqual(share, LoadShare(cpus: 7, memoryMB: 9216))
        XCTAssertEqual(LoadShare.of(ncpu: 1, memsize: 8 << 30, places: 2).cpus, 1)
        XCTAssertEqual(LoadShare.of(ncpu: 8, memsize: 8 << 30, places: 0).cpus, 8)
    }

    func testAnUnknownClassReadsAsDefault() {
        XCTAssertEqual(LoadClass(wire: "default"), .default)
        XCTAssertEqual(LoadClass(wire: "x"), .default)
        XCTAssertEqual(LoadClass(wire: "idle"), .idle)
        XCTAssertEqual(LoadClass(wire: nil), .default)
    }

    func testTokensAre128BitsInHexOrBase64url() {
        XCTAssertTrue(LoadToken.isWellFormed(String(repeating: "aF0", count: 10) + "9b"))
        XCTAssertFalse(LoadToken.isWellFormed(String(repeating: "a", count: 31)))
        XCTAssertFalse(LoadToken.isWellFormed(String(repeating: "g", count: 32)))
        XCTAssertTrue(LoadToken.isWellFormed("Ab-_" + String(repeating: "z", count: 17) + "w"))
        XCTAssertFalse(LoadToken.isWellFormed("Ab-_" + String(repeating: "z", count: 17) + "B"))
        XCTAssertFalse(LoadToken.isWellFormed("Ab-+" + String(repeating: "z", count: 17) + "A"))
        XCTAssertFalse(LoadToken.isWellFormed(""))
        let a = LoadToken.random()
        XCTAssertTrue(LoadToken.isWellFormed(a))
        XCTAssertNotEqual(a, LoadToken.random())
    }

    // MARK: - Grace and hold

    func testNothingIsGrantedBeforeTheFirstCycleNorWithinTheGrace() {
        var book = LoadBook()
        let tokens = Tokens()
        _ = book.arrive(ask("a"), connection: one, now: start, token: tokens.next)
        XCTAssertEqual(book.settle(now: start.addingTimeInterval(60), freePlaces: [1, 2]), [])
        book.cycled(now: start.addingTimeInterval(60))
        XCTAssertEqual(book.settle(now: start.addingTimeInterval(69), freePlaces: [1, 2]), [])
        // A later cycle does not move the grace on.
        book.cycled(now: start.addingTimeInterval(69))
        XCTAssertEqual(
            book.settle(now: start.addingTimeInterval(70), freePlaces: [1, 2]),
            [LoadGrant(token: Tokens.name(1), connection: one, place: 1)])
    }

    /// In the grace a run named by `inside` that the book does not know may
    /// still come back; a known one, or any after the grace, is no reason to
    /// wait. A hold has nothing to do with it.
    func testACallerInsideAnUnknownRunWaitsOnlyWithinTheGrace() {
        var book = LoadBook(held: true)
        let tokens = Tokens()
        let outer = Tokens.name(7)
        XCTAssertTrue(book.insideNotBackYet(outer, now: start))
        book.cycled(now: start)
        XCTAssertTrue(book.insideNotBackYet(outer, now: start.addingTimeInterval(LoadBook.grace - 1)))
        _ = book.reclaim(
            place: 1, token: outer, ask: ask("outer"), connection: one, now: start, token: tokens.next)
        XCTAssertFalse(book.insideNotBackYet(outer, now: start.addingTimeInterval(1)))
        XCTAssertFalse(book.insideNotBackYet(Tokens.name(8), now: start.addingTimeInterval(LoadBook.grace)))
    }

    func testAHeldQueueGrantsNothingUntilReleased() {
        var (book, now) = readyBook()
        let tokens = Tokens()
        _ = book.arrive(ask("a"), connection: one, now: now, token: tokens.next)
        XCTAssertTrue(book.hold())
        XCTAssertFalse(book.hold())
        XCTAssertEqual(book.settle(now: now, freePlaces: [1, 2]), [])
        XCTAssertTrue(book.release())
        XCTAssertFalse(book.release())
        XCTAssertEqual(book.settle(now: now, freePlaces: [1, 2]).map(\.place), [1])
    }

    func testABookMadeHeldIsHeld() {
        var book = LoadBook(held: true)
        book.cycled(now: start)
        _ = book.arrive(ask("a"), connection: one, now: start, token: Tokens().next)
        XCTAssertEqual(book.settle(now: start.addingTimeInterval(100), freePlaces: [1]), [])
    }

    // MARK: - Arrival and order

    func testArrivalTakesAFreshTokenFromTheSource() {
        var (book, now) = readyBook()
        var names = [Tokens.name(7), Tokens.name(7), Tokens.name(8)]
        let first = book.arrive(ask("a"), connection: one, now: now) { names.removeFirst() }
        let second = book.arrive(ask("b"), connection: two, now: now) { names.removeFirst() }
        XCTAssertEqual(first, Tokens.name(7))
        XCTAssertEqual(second, Tokens.name(8), "a token in use is drawn again")
    }

    func testTheQueueGoesBySinceThenByArrival() {
        var (book, now) = readyBook()
        let tokens = Tokens()
        let late = book.arrive(ask("late"), connection: one, now: now, token: tokens.next)
        let early = book.arrive(
            ask("early"), connection: two, since: now.addingTimeInterval(-30), now: now,
            token: tokens.next)
        let after = book.arrive(ask("after"), connection: three, now: now, token: tokens.next)
        XCTAssertEqual(book.queue.map(\.token), [early, late, after])
        XCTAssertEqual(book.position(of: late), 2)
        XCTAssertNil(book.position(of: "nobody"))
    }

    func testASinceInTheFutureReadsAsNow() {
        var (book, now) = readyBook()
        let tokens = Tokens()
        let first = book.arrive(ask("a"), connection: one, now: now, token: tokens.next)
        let forward = book.arrive(
            ask("b"), connection: two, since: now.addingTimeInterval(3600), now: now,
            token: tokens.next)
        XCTAssertEqual(book.entries[forward]?.since, now)
        XCTAssertEqual(book.queue.map(\.token), [first, forward])
    }

    // MARK: - Settle

    func testSettleGrantsTheFirstWaitersOnePlaceEach() {
        var (book, now) = readyBook()
        let tokens = Tokens()
        let a = book.arrive(ask("a"), connection: one, now: now, token: tokens.next)
        let b = book.arrive(ask("b"), connection: two, now: now, token: tokens.next)
        let c = book.arrive(ask("c"), connection: three, now: now, token: tokens.next)
        let given = book.settle(now: now, freePlaces: [2, 1, 1])
        XCTAssertEqual(given, [
            LoadGrant(token: a, connection: one, place: 1),
            LoadGrant(token: b, connection: two, place: 2),
        ])
        XCTAssertEqual(book.queue.map(\.token), [c])
        XCTAssertEqual(book.entries[a]?.state, .granted(place: 1, at: now))
    }

    func testOnlyTheFirstWaiterIsGrantedTheOneFreePlace() {
        var (book, now) = readyBook()
        let tokens = Tokens()
        let a = book.arrive(ask("a"), connection: one, now: now, token: tokens.next)
        _ = book.arrive(ask("b"), connection: two, now: now, token: tokens.next)
        XCTAssertEqual(book.settle(now: now, freePlaces: [2]).map(\.token), [a])
    }

    func testSettleSkipsCountedPlacesAndPlacesPastTheNumber() {
        var (book, now) = readyBook()
        let tokens = Tokens()
        let a = book.arrive(ask("a"), connection: one, now: now, token: tokens.next)
        XCTAssertEqual(book.settle(now: now, freePlaces: [1]).map(\.place), [1])
        let b = book.arrive(ask("b"), connection: two, now: now, token: tokens.next)
        // File 1 still looks free: its grant is not locked yet.
        XCTAssertEqual(book.settle(now: now, freePlaces: [1, 3]), [])
        XCTAssertEqual(book.settle(now: now, freePlaces: [1, 2]).map(\.token), [b])
        XCTAssertEqual(book.counted, [1, 2])
        XCTAssertEqual(book.entries[a]?.place, 1)
    }

    func testAWaiterIsNeverGrantedTwoPlaces() {
        var (book, now) = readyBook()
        let a = book.arrive(ask("a"), connection: one, now: now, token: Tokens().next)
        XCTAssertEqual(book.settle(now: now, freePlaces: [1, 2]).count, 1)
        XCTAssertEqual(book.settle(now: now, freePlaces: [1, 2]), [])
        XCTAssertEqual(book.holders.map(\.token), [a])
    }

    // MARK: - Locked and missed

    func testLockedMakesTheGrantAHoldOfItsOwnConnectionOnly() {
        var (book, now) = readyBook()
        let tokens = Tokens()
        let a = book.arrive(ask("a"), connection: one, now: now, token: tokens.next)
        let b = book.arrive(ask("b"), connection: two, now: now, token: tokens.next)
        XCTAssertFalse(book.locked(a, by: one, now: now), "not granted yet")
        _ = book.settle(now: now, freePlaces: [1])
        XCTAssertFalse(book.locked(a, by: two, now: now), "another connection's")
        XCTAssertFalse(book.locked(b, by: two, now: now), "still waiting")
        let later = now.addingTimeInterval(1)
        XCTAssertTrue(book.locked(a, by: one, now: later))
        XCTAssertEqual(book.entries[a]?.state, .holding(place: 1, since: later))
        XCTAssertFalse(book.locked(a, by: one, now: later), "already holding")
    }

    func testMissedPutsTheRequestBackFirstAndItIsGrantedTheNextFreePlace() {
        var (book, now) = readyBook()
        let tokens = Tokens()
        let a = book.arrive(ask("a"), connection: one, now: now, token: tokens.next)
        XCTAssertEqual(book.settle(now: now, freePlaces: [1]).map(\.token), [a])
        let b = book.arrive(ask("b"), connection: two, now: now, token: tokens.next)
        XCTAssertFalse(book.missed(a, by: two))
        XCTAssertTrue(book.missed(a, by: one))
        XCTAssertFalse(book.missed(a, by: one), "a waiter misses nothing")
        XCTAssertEqual(book.queue.map(\.token), [a, b])
        XCTAssertEqual(book.counted, [])
        // Perl took file 1 in the gap; file 2 is free now.
        XCTAssertEqual(book.settle(now: now, freePlaces: [2]).map(\.token), [a])
        XCTAssertEqual(book.entries[a]?.place, 2)
    }

    // MARK: - Leave

    func testLeaveTakesEverythingOfTheConnectionAndNothingElse() {
        var (book, now) = readyBook()
        let tokens = Tokens()
        let held = book.arrive(ask("held"), connection: one, now: now, token: tokens.next)
        _ = book.settle(now: now, freePlaces: [1])
        book.locked(held, by: one, now: now)
        let granted = book.arrive(ask("granted"), connection: one, now: now, token: tokens.next)
        _ = book.settle(now: now, freePlaces: [2])
        let waiting = book.arrive(ask("waiting"), connection: one, now: now, token: tokens.next)
        let other = book.arrive(ask("other"), connection: two, now: now, token: tokens.next)
        XCTAssertEqual(book.leave(one).map(\.token), [held, granted, waiting])
        XCTAssertEqual(Array(book.entries.keys), [other])
        XCTAssertEqual(book.leave(one), [])
        XCTAssertEqual(book.settle(now: now, freePlaces: [1, 2]).map(\.token), [other])
    }

    // MARK: - Reclaim

    func testReclaimTakesAWellFormedFreeTokenAndHoldsThePlaceAtOnce() {
        var book = LoadBook()
        let shown = String(repeating: "c", count: 32)
        let token = book.reclaim(
            place: 2, token: shown, ask: ask("run"), connection: one, now: start,
            token: Tokens().next)
        XCTAssertEqual(token, shown)
        XCTAssertEqual(book.entries[shown]?.state, .holding(place: 2, since: start))
        XCTAssertEqual(book.counted, [2], "no grace or hold applies")
    }

    func testReclaimGivesANewTokenForAMalformedOrTakenOne() {
        var (book, now) = readyBook()
        let tokens = Tokens()
        let malformed = book.reclaim(
            place: 1, token: "x", ask: ask("a"), connection: one, now: now, token: tokens.next)
        XCTAssertEqual(malformed, Tokens.name(1))
        let waiter = book.arrive(ask("w"), connection: two, now: now, token: tokens.next)
        let taken = book.reclaim(
            place: 2, token: waiter, ask: ask("b"), connection: three, now: now, token: tokens.next)
        XCTAssertNotEqual(taken, waiter)
        XCTAssertEqual(book.entries[waiter]?.state, .waiting)
        XCTAssertEqual(book.entries[taken]?.place, 2)
    }

    func testReclaimOfTheSameTokenOnItsPlaceMovesItToTheNewConnection() {
        var (book, now) = readyBook()
        let a = book.arrive(ask("a"), connection: one, now: now, token: Tokens().next)
        _ = book.settle(now: now, freePlaces: [1])
        book.locked(a, by: one, now: now)
        XCTAssertEqual(book.stop(a), .term)
        let back = book.reclaim(
            place: 1, token: a, ask: ask("a"), connection: two, now: now.addingTimeInterval(5),
            token: Tokens().next)
        XCTAssertEqual(back, a)
        XCTAssertEqual(book.entries[a]?.connection, two)
        XCTAssertEqual(book.entries[a]?.state, .holding(place: 1, since: now))
        XCTAssertEqual(book.leave(one), [], "the old connection holds it no more")
        XCTAssertEqual(book.stop(a), .kill, "the stops went with it")
    }

    func testReclaimTakesBackAGrantOfTheSameFile() {
        var (book, now) = readyBook()
        let tokens = Tokens()
        let a = book.arrive(ask("a"), connection: one, now: now, token: tokens.next)
        _ = book.settle(now: now, freePlaces: [1])
        _ = book.reclaim(
            place: 1, token: String(repeating: "d", count: 32), ask: ask("run"), connection: two,
            now: now, token: tokens.next)
        XCTAssertEqual(book.entries[a]?.state, .waiting)
        XCTAssertEqual(book.queue.map(\.token), [a])
    }

    // MARK: - Stop

    func testStopIsTermThenKillAndOnlyForAPlace() {
        var (book, now) = readyBook()
        let tokens = Tokens()
        let a = book.arrive(ask("a"), connection: one, now: now, token: tokens.next)
        XCTAssertNil(book.stop(a), "a waiter is not stopped")
        XCTAssertNil(book.stop("nobody"))
        _ = book.settle(now: now, freePlaces: [1])
        XCTAssertEqual(book.stop(a), .term, "a grant is")
        book.locked(a, by: one, now: now)
        XCTAssertEqual(book.stop(a), .kill)
        XCTAssertEqual(book.stop(a), .kill)
        XCTAssertEqual(book.entries[a]?.place, 1, "the place stays until the connection goes")
    }

    // MARK: - Nesting

    func testACallerNestsOnlyInsideAHeldPlaceWhoseRootIsItsAncestor() {
        var (book, now) = readyBook()
        let root = ProcessIdentity(pid: 100, startTime: 1, uid: 501)
        let other = ProcessIdentity(pid: 200, startTime: 1, uid: 501)
        let a = book.arrive(ask("a", root: root), connection: one, now: now, token: Tokens().next)
        XCTAssertFalse(book.nests(inside: a, ancestry: [other, root]), "waiting")
        _ = book.settle(now: now, freePlaces: [1])
        XCTAssertFalse(book.nests(inside: a, ancestry: [other, root]), "granted, not locked")
        book.locked(a, by: one, now: now)
        XCTAssertTrue(book.nests(inside: a, ancestry: [other, root]))
        XCTAssertFalse(book.nests(inside: a, ancestry: [other]))
        XCTAssertFalse(book.nests(inside: "nobody", ancestry: [root]))
        let rootless = book.reclaim(
            place: 2, token: String(repeating: "e", count: 32), ask: ask("b"), connection: two,
            now: now, token: Tokens().next)
        XCTAssertFalse(book.nests(inside: rootless, ancestry: [root]), "no root, no nesting")
    }

    // MARK: - The idle class (task 152)

    private func idle(_ label: String) -> LoadAsk {
        LoadAsk(label: label, command: ["models"], cwd: "/w", session: nil, loadClass: .idle)
    }

    func testAnIdleRequestDoesNotOvertakeADefaultOne() {
        var (book, now) = readyBook(places: 1)
        let tokens = Tokens()
        let lazy = book.arrive(idle("idle"), connection: one, now: start, token: tokens.next)
        let busy = book.arrive(ask("busy"), connection: two, now: now, token: tokens.next)
        XCTAssertEqual(book.queue.map(\.token), [busy, lazy])
        XCTAssertEqual(book.settle(now: now, freePlaces: [1]).map(\.token), [busy])
        XCTAssertNil(book.entries[lazy]?.place)
    }

    func testTwoIdleRequestsGoBySince() {
        var (book, now) = readyBook(places: 1)
        let tokens = Tokens()
        let late = book.arrive(idle("late"), connection: one, since: start.addingTimeInterval(5), now: now, token: tokens.next)
        let early = book.arrive(idle("early"), connection: two, since: start, now: now, token: tokens.next)
        XCTAssertEqual(book.queue.map(\.token), [early, late])
    }

    /// R4: two places, an idle run and a default one hold them, a second
    /// default one comes: the idle run is told to stop, its place goes to
    /// the newcomer once it lets go.
    func testAnIdleRunGivesItsPlaceUpToADefaultOne() {
        var (book, now) = readyBook(places: 2)
        let tokens = Tokens()
        let lazy = book.arrive(idle("idle"), connection: one, now: now, token: tokens.next)
        let busy = book.arrive(ask("busy"), connection: two, now: now, token: tokens.next)
        _ = book.settle(now: now, freePlaces: [1, 2])
        book.locked(lazy, by: one, now: now)
        book.locked(busy, by: two, now: now)
        XCTAssertTrue(book.yields(now: now, freePlaces: []).isEmpty, "nobody waits")
        let newcomer = book.arrive(ask("new"), connection: three, now: now, token: tokens.next)
        XCTAssertTrue(book.settle(now: now, freePlaces: []).isEmpty)
        let yielded = book.yields(now: now, freePlaces: [])
        XCTAssertEqual(yielded, [LoadYield(token: lazy, connection: one, stop: .term, by: .yield)])
        XCTAssertEqual(book.entries[lazy]?.stopBy, .yield)
        XCTAssertTrue(book.yields(now: now.addingTimeInterval(1), freePlaces: []).isEmpty, "told once")
        let place = book.entries[lazy]?.place
        _ = book.leave(one)
        XCTAssertEqual(book.settle(now: now.addingTimeInterval(2), freePlaces: [place!]).map(\.token), [newcomer])
    }

    func testAnIdleRunStillHoldingAfterThirtySecondsIsKilled() {
        var (book, now) = readyBook(places: 1)
        let tokens = Tokens()
        let lazy = book.arrive(idle("idle"), connection: one, now: now, token: tokens.next)
        _ = book.settle(now: now, freePlaces: [1])
        book.locked(lazy, by: one, now: now)
        _ = book.arrive(ask("busy"), connection: two, now: now, token: tokens.next)
        XCTAssertEqual(book.yields(now: now, freePlaces: []).map(\.stop), [.term])
        XCTAssertTrue(book.yields(now: now.addingTimeInterval(29), freePlaces: []).isEmpty)
        XCTAssertEqual(
            book.yields(now: now.addingTimeInterval(30), freePlaces: []),
            [LoadYield(token: lazy, connection: one, stop: .kill, by: .yield)])
        XCTAssertTrue(book.yields(now: now.addingTimeInterval(60), freePlaces: []).isEmpty)
    }

    func testNobodyGivesUpWhileTheDeskHandsNothingOutOrAPlaceIsFree() {
        var (book, now) = readyBook(places: 2)
        let tokens = Tokens()
        let lazy = book.arrive(idle("idle"), connection: one, now: now, token: tokens.next)
        _ = book.settle(now: now, freePlaces: [1, 2])
        book.locked(lazy, by: one, now: now)
        _ = book.arrive(ask("busy"), connection: two, now: now, token: tokens.next)
        // A default run waits with a free place (a run outside took it a
        // moment ago and the probe saw it free): it needs no one's place.
        XCTAssertTrue(book.yields(now: now, freePlaces: [2]).isEmpty)
        book.hold()
        XCTAssertTrue(book.yields(now: now, freePlaces: []).isEmpty, "held")
        book.release()
        var fresh = LoadBook(places: 1)
        fresh.cycled(now: start)
        let held = fresh.reclaim(place: 1, token: Tokens.name(9), ask: idle("idle"), connection: one, now: start, token: tokens.next)
        _ = fresh.arrive(ask("busy"), connection: two, now: start, token: tokens.next)
        XCTAssertTrue(fresh.yields(now: start.addingTimeInterval(1), freePlaces: []).isEmpty, "in the grace")
        XCTAssertEqual(fresh.yields(now: start.addingTimeInterval(LoadBook.grace), freePlaces: []).map(\.token), [held])
    }

    func testTheIdleRunThatCameLatestGivesUpFirst() {
        var (book, now) = readyBook(places: 2)
        let tokens = Tokens()
        let first = book.arrive(idle("first"), connection: one, now: now, token: tokens.next)
        _ = book.settle(now: now, freePlaces: [1, 2])
        book.locked(first, by: one, now: now)
        let later = now.addingTimeInterval(60)
        let second = book.arrive(idle("second"), connection: two, now: later, token: tokens.next)
        _ = book.settle(now: later, freePlaces: [2])
        book.locked(second, by: two, now: later)
        _ = book.arrive(ask("busy"), connection: three, now: later, token: tokens.next)
        XCTAssertEqual(book.yields(now: later, freePlaces: []).map(\.token), [second])
    }
}
