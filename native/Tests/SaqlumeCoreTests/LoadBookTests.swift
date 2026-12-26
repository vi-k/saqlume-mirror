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

    // MARK: - The owner's order (task 526)

    /// [names] in the queue of [book], each a second after the last, by name.
    private func line(
        _ names: [String], in book: inout LoadBook, from now: Date, tokens: Tokens, idle: Set<String> = []
    ) -> [String: String] {
        var found: [String: String] = [:]
        for (index, name) in names.enumerated() {
            var asked = ask(name)
            asked.keeper = keeper(name)
            if idle.contains(name) { asked.loadClass = .idle }
            found[name] = book.arrive(
                asked, connection: LoadConnection(UInt64(100 + index)),
                now: now.addingTimeInterval(TimeInterval(index)), token: tokens.next)
        }
        return found
    }

    private func keeper(_ name: String) -> ProcessIdentity {
        ProcessIdentity(pid: Int32(name.unicodeScalars.first!.value), startTime: 7, uid: 501)
    }

    private func names(_ book: LoadBook) -> [String] { book.queue.map(\.ask.label) }

    func testTheOwnerPutsTheWaitingInHisOrderAndTheFirstGetsThePlace() {
        var (book, now) = readyBook()
        let tokens = Tokens()
        let t = line(["a", "b", "c"], in: &book, from: now, tokens: tokens)
        XCTAssertTrue(book.order([t["c"]!, t["a"]!, t["b"]!]))
        XCTAssertEqual(names(book), ["c", "a", "b"])
        XCTAssertEqual(book.entries[t["c"]!]?.since, now.addingTimeInterval(2), "how long it waits is as it was")
        XCTAssertFalse(book.order([t["c"]!, t["a"]!, t["b"]!]), "it stands so already")
        XCTAssertEqual(book.settle(now: now.addingTimeInterval(9), freePlaces: [1]).map(\.token), [t["c"]!])
    }

    func testOnlyTheNamedChangeTurnsAndWhoeverComesLaterIsLast() {
        var (book, now) = readyBook()
        let tokens = Tokens()
        let t = line(["a", "b", "c", "d"], in: &book, from: now, tokens: tokens)
        XCTAssertTrue(book.order([t["d"]!, "nobody", t["b"]!, t["d"]!]))
        XCTAssertEqual(names(book), ["a", "d", "c", "b"])
        _ = book.arrive(ask("e"), connection: one, now: now.addingTimeInterval(5), token: tokens.next)
        XCTAssertEqual(names(book), ["a", "d", "c", "b", "e"])
    }

    func testTheOwnersOrderKeepsTheClassesApart() {
        var (book, now) = readyBook()
        let t = line(["a", "b", "i", "j"], in: &book, from: now, tokens: Tokens(), idle: ["i", "j"])
        XCTAssertTrue(book.order([t["j"]!, t["i"]!, t["b"]!, t["a"]!]))
        XCTAssertEqual(names(book), ["b", "a", "j", "i"])
    }

    func testTheOwnersOrderKeepsThosePassedByBehind() {
        var (book, now) = readyBook()
        let tokens = Tokens()
        let away = LoadRoutine(project: "/p", key: .of("models"), title: "K", run: "k-1", away: true)
        var t = line(["i"], in: &book, from: now, tokens: tokens, idle: ["i"])
        for (index, name) in ["p", "q"].enumerated() {
            var asked = ask(name)
            asked.loadClass = .idle
            asked.routine = away
            t[name] = book.arrive(
                asked, connection: LoadConnection(UInt64(200 + index)), now: now.addingTimeInterval(1),
                token: tokens.next)
        }
        book.setRun(RunKey(project: "/p", run: "k-1"), LoadRunWord(ownerHere: true))
        XCTAssertEqual(book.admitted.map(\.ask.label), ["i"])
        XCTAssertTrue(book.order([t["q"]!, t["p"]!, t["i"]!]))
        XCTAssertEqual(names(book), ["i", "q", "p"])
        book.setRun(RunKey(project: "/p", run: "k-1"), LoadRunWord())
        XCTAssertEqual(names(book), ["i", "q", "p"], "let go, it did not jump ahead")
    }

    func testARunOnPauseOrWithAPlaceIsNotMovedAndKeepsItsTurn() {
        var (book, now) = readyBook()
        let tokens = Tokens()
        var paused = ask("i")
        paused.loadClass = .idle
        paused.pauses = true
        let i = book.arrive(paused, connection: one, now: now, token: tokens.next)
        XCTAssertEqual(book.settle(now: now, freePlaces: [1]).map(\.token), [i])
        XCTAssertTrue(book.locked(i, by: one, now: now))
        let t = line(["j", "k"], in: &book, from: now, tokens: tokens, idle: ["j", "k"])
        book.pause(i, true)
        XCTAssertEqual(book.stand(now: now), [i])
        XCTAssertFalse(book.order([t["k"]!, i]), "one waiter has nobody to change with")
        XCTAssertTrue(book.order([t["k"]!, i, t["j"]!]))
        XCTAssertTrue(book.parked(i, by: one))
        book.pause(i, false)
        XCTAssertEqual(names(book), ["i", "k", "j"])
    }

    func testARunThatMissedItsPlaceIsFirstWhateverTheOrder() {
        var (book, now) = readyBook()
        let t = line(["a", "b", "c"], in: &book, from: now, tokens: Tokens())
        XCTAssertEqual(book.settle(now: now, freePlaces: [1]).map(\.token), [t["a"]!])
        XCTAssertTrue(book.order([t["c"]!, t["b"]!, t["a"]!]))
        XCTAssertTrue(book.missed(t["a"]!, by: LoadConnection(100)))
        XCTAssertEqual(names(book), ["a", "c", "b"])
    }

    func testTheOwnersOrderOutlivesTheHelper() {
        var (book, now) = readyBook()
        let t = line(["a", "b", "c"], in: &book, from: now, tokens: Tokens())
        XCTAssertEqual(book.turns, [:], "nobody moved: nothing to remember")
        XCTAssertTrue(book.order([t["c"]!, t["b"]!, t["a"]!]))
        var next = LoadBook(turns: book.turns)
        let tokens = Tokens()
        // Each says the time it first asked at, before the book took it.
        for (index, name) in ["a", "b", "c"].enumerated() {
            var asked = ask(name)
            asked.keeper = keeper(name)
            _ = next.arrive(
                asked, connection: LoadConnection(UInt64(index)), since: now.addingTimeInterval(-30), now: now,
                token: tokens.next)
        }
        _ = next.arrive(ask("d"), connection: one, since: now.addingTimeInterval(2), now: now.addingTimeInterval(9), token: tokens.next)
        XCTAssertEqual(names(next), ["c", "b", "a", "d"], "one of the last one's second is behind it")
    }

    func testARunBackOnPauseOrAtItsPlaceKeepsTheTurnItWasDealt() {
        let now = start
        var asked = ask("i")
        asked.keeper = keeper("i")
        let turn = LoadTurn(at: now.addingTimeInterval(-60), seq: 4)
        var book = LoadBook(turns: [keeper("i"): turn])
        let tokens = Tokens()
        let parked = book.park(
            token: Tokens.name(90), ask: asked, connection: one, by: .owner, since: now, stoodAt: now, now: now,
            token: tokens.next)
        XCTAssertEqual(book.entries[parked]?.turn, turn)
        book = LoadBook(turns: [keeper("i"): turn])
        let back = book.reclaim(
            place: 1, token: Tokens.name(91), ask: asked, connection: one, since: now, now: now, token: tokens.next)
        XCTAssertEqual(book.entries[back]?.turn, turn)
        XCTAssertEqual(book.entries[back]?.seq, 5, "numbers go on past those remembered")
    }

    func testTheTurnsOfDeadProcessesAreForgotten() {
        var (book, now) = readyBook()
        let t = line(["a", "b", "c"], in: &book, from: now, tokens: Tokens())
        XCTAssertFalse(book.forgetTurns(butOf: []))
        XCTAssertTrue(book.order([t["b"]!, t["a"]!]))
        XCTAssertFalse(book.forgetTurns(butOf: []), "a request here has a process, whatever an older table says")
        _ = book.leave(LoadConnection(100))
        _ = book.leave(LoadConnection(101))
        XCTAssertTrue(book.forgetTurns(butOf: [keeper("a")]))
        XCTAssertEqual(Set(book.turns.keys), [keeper("a"), keeper("c")])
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

    /// A new helper counts a run's time from when its wrapper took the lock,
    /// not from when it found the helper (task 461).
    func testReclaimKeepsTheTimeTheWrapperTookItsLock() {
        var book = LoadBook()
        let now = start.addingTimeInterval(600)
        let told = start.addingTimeInterval(120)
        func back(_ place: Int, _ heldSince: Date?) -> LoadEntryState? {
            let token = book.reclaim(
                place: place, token: Tokens.name(10 + place), ask: ask("run"), connection: one,
                since: start, heldSince: heldSince, now: now, token: Tokens().next)
            return book.entries[token]?.state
        }
        XCTAssertEqual(back(1, told), .holding(place: 1, since: told))
        XCTAssertEqual(back(2, nil), .holding(place: 2, since: now), "a wrapper that does not say")
        XCTAssertEqual(back(3, now.addingTimeInterval(60)), .holding(place: 3, since: now), "a clock set back since")
        XCTAssertEqual(
            back(4, start.addingTimeInterval(-60)), .holding(place: 4, since: start), "not before it stood in the queue")
    }

    /// A run back is looked for till its session and the session's name are
    /// known; what is known stays, and a periodic run goes by its task.
    func testARunBackIsUnnamedTillItsSessionAndNameAreKnown() {
        var (book, now) = readyBook()
        let keeper = ProcessIdentity(pid: 7, startTime: 7, uid: 501)
        let tokens = Tokens()
        let run = book.arrive(LoadAsk(label: "run", keeper: keeper), connection: one, now: now, token: tokens.next)
        let daily = LoadRoutine(project: "/p", key: .of("tools"), title: "t", run: "1-1", away: false)
        _ = book.arrive(LoadAsk(label: "daily", routine: daily, keeper: keeper), connection: two, now: now, token: tokens.next)
        XCTAssertEqual(book.sought.map(\.token), [run])
        book.name(run, session: "claude 1", sessionName: nil)
        XCTAssertEqual(book.sought.map(\.token), [run], "its row is not drawn yet")
        book.name(run, session: "claude 2", sessionName: "other")
        XCTAssertEqual(book.entries[run]?.ask.session, "claude 1")
        XCTAssertNil(book.entries[run]?.ask.sessionName)
        book.name(run, session: "claude 1", sessionName: "solo")
        XCTAssertEqual(book.entries[run]?.ask.sessionName, "solo")
        XCTAssertEqual(book.sought, [])
    }

    /// A Codex thread's run goes to the row its thread is shown on, and the
    /// name of the row before does not go with it (task 464).
    func testARunOfAThreadGoesToTheRowOfItsThread() {
        var (book, now) = readyBook()
        let keeper = ProcessIdentity(pid: 7, startTime: 7, uid: 501)
        let run = book.arrive(
            LoadAsk(label: "run", session: "codex 1", sessionName: "one", keeper: keeper, thread: "t"),
            connection: one, now: now, token: Tokens().next)
        XCTAssertEqual(book.sought.map(\.token), [run])
        book.name(run, session: "codex 2", sessionName: nil)
        XCTAssertEqual(book.entries[run]?.ask.session, "codex 2")
        XCTAssertNil(book.entries[run]?.ask.sessionName)
        book.name(run, session: "codex 2", sessionName: "two")
        XCTAssertEqual(book.entries[run]?.ask.sessionName, "two")
    }

    /// Back in the same helper, what the book saw counts; a grant whose lock
    /// it did not hear of is held since the wrapper says.
    func testReclaimInTheSameHelperKeepsTheBooksTimeAndTakesTheWrappersForAGrant() {
        var (book, now) = readyBook()
        let tokens = Tokens()
        let held = book.arrive(ask("held"), connection: one, now: now, token: tokens.next)
        let granted = book.arrive(ask("granted"), connection: one, now: now, token: tokens.next)
        _ = book.settle(now: now, freePlaces: [1, 2])
        book.locked(held, by: one, now: now)
        let told = now.addingTimeInterval(1)
        let later = now.addingTimeInterval(5)
        for (token, place) in [(held, 1), (granted, 2)] {
            _ = book.reclaim(
                place: place, token: token, ask: ask("back"), connection: two, heldSince: told, now: later,
                token: tokens.next)
        }
        XCTAssertEqual(book.entries[held]?.state, .holding(place: 1, since: now))
        XCTAssertEqual(book.entries[granted]?.state, .holding(place: 2, since: told))
    }

    /// The idle run that took its place last gives it up first, in whatever
    /// order the wrappers found the new helper.
    func testAfterARestartTheIdleRunThatCameLatestStillGivesUpFirst() {
        var (book, now) = readyBook(places: 2)
        let tokens = Tokens()
        let late = book.reclaim(
            place: 2, token: Tokens.name(12), ask: idle("late"), connection: two, since: start,
            heldSince: start.addingTimeInterval(9), now: now, token: tokens.next)
        _ = book.reclaim(
            place: 1, token: Tokens.name(11), ask: idle("early"), connection: one, since: start,
            heldSince: start.addingTimeInterval(1), now: now.addingTimeInterval(1), token: tokens.next)
        now = now.addingTimeInterval(2)
        _ = book.arrive(ask("busy"), connection: three, now: now, token: tokens.next)
        XCTAssertEqual(book.yields(now: now, freePlaces: []).map(\.token), [late])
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

    // MARK: - Another number of places (task 558)

    /// Runs in files 1…n, each on a connection of its own: their tokens.
    private func fill(
        _ book: inout LoadBook, _ asks: [LoadAsk], now: Date, tokens: Tokens
    ) -> [String] {
        let runs = asks.enumerated().map { index, ask in
            book.arrive(ask, connection: LoadConnection(UInt64(100 + index)), now: now, token: tokens.next)
        }
        let given = book.settle(now: now, freePlaces: Array(1...asks.count))
        XCTAssertEqual(given.map(\.token), runs)
        for (index, run) in runs.enumerated() {
            book.locked(run, by: LoadConnection(UInt64(100 + index)), now: now)
        }
        return runs
    }

    func testMorePlacesLetTheNextGoAtOnce() {
        var (book, now) = readyBook(places: 2)
        let tokens = Tokens()
        _ = fill(&book, [ask("a"), ask("b")], now: now, tokens: tokens)
        let next = book.arrive(ask("c"), connection: one, now: now, token: tokens.next)
        XCTAssertTrue(book.settle(now: now, freePlaces: []).isEmpty)
        XCTAssertTrue(book.setPlaces(3))
        XCTAssertFalse(book.setPlaces(3))
        XCTAssertEqual(
            book.settle(now: now, freePlaces: [3]), [LoadGrant(token: next, connection: one, place: 3)])
    }

    /// Three places became two with runs in files 1 and 3 going: file 2 is
    /// free, and no place is.
    func testAFreeFileIsNoPlaceWhileAsManyGoAsThereArePlaces() {
        var (book, now) = readyBook(places: 3)
        let tokens = Tokens()
        _ = fill(&book, [ask("a"), ask("b"), ask("c")], now: now, tokens: tokens)
        _ = book.arrive(ask("d"), connection: one, now: now, token: tokens.next)
        book.setPlaces(2)
        _ = book.leave(LoadConnection(101))
        XCTAssertEqual(book.counted, [1, 3])
        XCTAssertEqual(book.room(freePlaces: [2]), 0)
        XCTAssertTrue(book.settle(now: now, freePlaces: [2]).isEmpty)
        _ = book.leave(LoadConnection(102))
        XCTAssertEqual(book.settle(now: now, freePlaces: [2]).map(\.place), [2])
    }

    func testARunOutsideInAFilePastTheLastPlaceTakesRoom() {
        var (book, now) = readyBook(places: 2)
        let tokens = Tokens()
        _ = book.arrive(ask("a"), connection: one, now: now, token: tokens.next)
        _ = book.arrive(ask("b"), connection: two, now: now, token: tokens.next)
        XCTAssertEqual(book.settle(now: now, freePlaces: [1, 2], beyond: [3]).map(\.place), [1])
        XCTAssertTrue(book.settle(now: now, freePlaces: [2], beyond: [3]).isEmpty)
        XCTAssertEqual(book.settle(now: now, freePlaces: [2]).map(\.place), [2])
    }

    func testARunBackInAFilePastTheLastPlaceIsCounted() {
        var (book, now) = readyBook(places: 2)
        let tokens = Tokens()
        let back = book.reclaim(place: 3, token: Tokens.name(9), ask: ask("back"), connection: one, now: now, token: tokens.next)
        XCTAssertEqual(book.entries[back]?.place, 3)
        _ = book.arrive(ask("a"), connection: two, now: now, token: tokens.next)
        _ = book.arrive(ask("b"), connection: three, now: now, token: tokens.next)
        XCTAssertEqual(book.settle(now: now, freePlaces: [1, 2]).map(\.place), [1])
    }

    /// Three runs go and one place is left: for one waiter all but its own
    /// place have to come free.
    func testIdleRunsGiveUpAsManyPlacesAsTheWaiterLacks() {
        var (book, now) = readyBook(places: 3)
        let tokens = Tokens()
        let runs = fill(&book, [ask("a"), idle("i"), idle("k")], now: now, tokens: tokens)
        book.setPlaces(2)
        XCTAssertTrue(book.yields(now: now, freePlaces: []).isEmpty, "nobody waits")
        _ = book.arrive(ask("new"), connection: one, now: now, token: tokens.next)
        XCTAssertEqual(Set(book.yields(now: now, freePlaces: []).map(\.token)), Set(runs.dropFirst()))
        XCTAssertTrue(book.yields(now: now, freePlaces: []).isEmpty, "told once")
    }

    /// Stopped, the one idle run would lose its work and let nobody go.
    func testNoIdleRunGivesUpAPlaceThatWouldBeNoOnes() {
        var (book, now) = readyBook(places: 3)
        let tokens = Tokens()
        let runs = fill(&book, [ask("a"), ask("b"), idle("i")], now: now, tokens: tokens)
        book.setPlaces(1)
        _ = book.arrive(ask("new"), connection: one, now: now, token: tokens.next)
        XCTAssertTrue(book.yields(now: now, freePlaces: []).isEmpty)
        _ = book.leave(LoadConnection(100))
        XCTAssertTrue(book.yields(now: now, freePlaces: [1]).isEmpty)
        _ = book.leave(LoadConnection(101))
        XCTAssertEqual(book.yields(now: now, freePlaces: [1]).map(\.token), [runs[2]])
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

    // MARK: - A run stands (task 152, R18)

    private func able(_ label: String, idle: Bool = true, run: String? = nil) -> LoadAsk {
        LoadAsk(
            label: label, command: ["models"], cwd: "/w", session: nil,
            root: ProcessIdentity(pid: 10, startTime: 10, uid: 501), loadClass: idle ? .idle : .default,
            routine: run.map { LoadRoutine(project: "/p", key: .of("tools"), title: "t", run: $0, away: idle) }, pauses: true)
    }

    /// Puts a request of [asked] on a place.
    private func hold(
        _ asked: LoadAsk, _ connection: LoadConnection, place: Int = 1, in book: inout LoadBook, at now: Date,
        _ tokens: Tokens
    ) -> String {
        let token = book.arrive(asked, connection: connection, now: now, token: tokens.next)
        XCTAssertEqual(book.settle(now: now, freePlaces: [place]).map(\.token), [token])
        XCTAssertTrue(book.locked(token, by: connection, now: now))
        return token
    }

    func testTheOwnersPauseStandsARunAndItsPlaceGoesOn() {
        var (book, now) = readyBook(places: 1)
        let tokens = Tokens()
        let night = hold(able("night"), one, in: &book, at: now, tokens)
        let busy = book.arrive(ask("busy"), connection: two, now: now, token: tokens.next)
        XCTAssertTrue(book.pause(night, true))
        XCTAssertEqual(book.stand(now: now), [night])
        XCTAssertEqual(book.stand(now: now), [], "stands already")
        XCTAssertEqual(book.entries[night]?.place, 1, "its wrapper holds the lock still")
        XCTAssertFalse(book.parked(night, by: two), "another's connection")
        XCTAssertTrue(book.parked(night, by: one))
        XCTAssertNil(book.entries[night]?.place)
        XCTAssertEqual(book.entries[night]?.stoodAt, now)
        XCTAssertEqual(book.settle(now: now, freePlaces: [1]).map(\.token), [busy])
        _ = book.leave(two)
        XCTAssertTrue(book.settle(now: now, freePlaces: [1]).isEmpty, "the owner's hand")
        XCTAssertTrue(book.pause(night, false))
        XCTAssertEqual(book.settle(now: now, freePlaces: [1]).map(\.token), [night])
        XCTAssertTrue(book.entries[night]!.stands, "till it has the lock")
        XCTAssertTrue(book.locked(night, by: one, now: now))
        XCTAssertFalse(book.entries[night]!.stands)
        XCTAssertNil(book.entries[night]?.stoodAt)
    }

    func testOnlyARunThatCanStandIsPausedByHand() {
        var (book, now) = readyBook(places: 2)
        let tokens = Tokens()
        var old = able("old")
        old.pauses = false
        let token = hold(old, one, in: &book, at: now, tokens)
        let tests = hold(able("tests", idle: false), two, place: 2, in: &book, at: now, tokens)
        XCTAssertFalse(book.pause(token, true), "an older wrapper")
        XCTAssertFalse(book.pause(tests, true), "tests would fail by their own limits")
        XCTAssertFalse(book.pause("nobody", true))
        _ = book.leave(two)
        let daily = hold(able("daily", idle: false, run: "1-1"), three, place: 2, in: &book, at: now, tokens)
        XCTAssertTrue(book.entries[daily]!.canPause, "a periodic task's run of any class")
    }

    func testPausedAgainWhileItsPlaceIsGivenItStandsAtOnce() {
        var (book, now) = readyBook(places: 1)
        let tokens = Tokens()
        let night = hold(able("night"), one, in: &book, at: now, tokens)
        book.pause(night, true)
        _ = book.stand(now: now)
        book.parked(night, by: one)
        book.pause(night, false)
        _ = book.settle(now: now, freePlaces: [1])
        XCTAssertTrue(book.pause(night, true))
        XCTAssertEqual(book.stand(now: now), [], "its lock is not told of yet")
        book.locked(night, by: one, now: now)
        XCTAssertEqual(book.stand(now: now), [night])
    }

    func testTheReasonsOfARoutineRunLieOnItsRequestsAsTheyCome() {
        var (book, now) = readyBook(places: 2)
        let tokens = Tokens()
        let run = RunKey(project: "/p", run: "1-1")
        let first = hold(able("first", run: "1-1"), one, in: &book, at: now, tokens)
        XCTAssertTrue(book.setRun(run, LoadRunWord(reasons: [.hot])))
        XCTAssertFalse(book.setRun(run, LoadRunWord(reasons: [.hot])), "no news")
        XCTAssertEqual(book.stand(now: now), [first])
        let second = book.arrive(able("second", run: "1-1"), connection: two, now: now, token: tokens.next)
        XCTAssertTrue(book.settle(now: now, freePlaces: [2]).isEmpty)
        book.parked(first, by: one)
        book.setRun(run, LoadRunWord())
        XCTAssertEqual(book.settle(now: now, freePlaces: [1, 2]).map(\.token), [first, second])
    }

    /// The owner at the Mac: a run for while he is away is given no first
    /// place, but the next step of one that had a place is.
    func testARunIsNotBegunWhileTheOwnerIsHere() {
        var (book, now) = readyBook(places: 1)
        let tokens = Tokens()
        let run = RunKey(project: "/p", run: "1-1")
        book.setRun(run, LoadRunWord(ownerHere: true))
        let first = book.arrive(able("first", run: "1-1"), connection: one, now: now, token: tokens.next)
        let busy = book.arrive(idle("other"), connection: two, now: now, token: tokens.next)
        XCTAssertEqual(book.settle(now: now, freePlaces: [1]).map(\.token), [busy], "passed by")
        _ = book.leave(two)
        book.setRun(run, LoadRunWord())
        XCTAssertEqual(book.settle(now: now, freePlaces: [1]).map(\.token), [first])
        book.locked(first, by: one, now: now)
        book.setRun(run, LoadRunWord(ownerHere: true))
        _ = book.leave(one)
        let next = book.arrive(able("next", run: "1-1"), connection: three, now: now, token: tokens.next)
        XCTAssertEqual(book.settle(now: now, freePlaces: [1]).map(\.token), [next])
        book.forgetRun(run)
        XCTAssertNil(book.runs[run])
    }

    /// It had its place under the helper before (task 357): the next step is
    /// not a first one.
    func testARunBegunUnderTheHelperBeforeHasItsNextStepsPlace() {
        var (book, now) = readyBook(places: 1)
        let tokens = Tokens()
        let run = RunKey(project: "/p", run: "1-1")
        book.setRun(run, LoadRunWord(ownerHere: true, begun: true))
        let next = book.arrive(able("next", run: "1-1"), connection: one, now: now, token: tokens.next)
        XCTAssertEqual(book.settle(now: now, freePlaces: [1]).map(\.token), [next])
        XCTAssertTrue(book.hadPlace(run))
    }

    func testAnIdleRunThatCanStandGivesItsPlaceUpByStanding() {
        var (book, now) = readyBook(places: 1)
        let tokens = Tokens()
        let night = hold(able("night"), one, in: &book, at: now, tokens)
        let busy = book.arrive(ask("busy"), connection: two, now: now, token: tokens.next)
        XCTAssertTrue(book.yields(now: now, freePlaces: []).isEmpty, "no TERM")
        XCTAssertTrue(book.entries[night]!.stands)
        XCTAssertEqual(book.entries[night]?.stops, 0)
        book.parked(night, by: one)
        XCTAssertEqual(book.settle(now: now, freePlaces: [1]).map(\.token), [busy])
        _ = book.leave(two)
        XCTAssertEqual(book.settle(now: now, freePlaces: [1]).map(\.token), [night], "its turn, no reason left")
    }

    /// A wrapper that does not let its lock go within the patience is told
    /// to stop as before: the waiting run must not wait for ever.
    func testAStandingRunThatKeepsItsPlaceIsStopped() {
        var (book, now) = readyBook(places: 1)
        let tokens = Tokens()
        let night = hold(able("night"), one, in: &book, at: now, tokens)
        _ = book.arrive(ask("busy"), connection: two, now: now, token: tokens.next)
        _ = book.yields(now: now, freePlaces: [])
        XCTAssertTrue(book.yields(now: now.addingTimeInterval(29), freePlaces: []).isEmpty)
        XCTAssertEqual(
            book.yields(now: now.addingTimeInterval(30), freePlaces: []),
            [LoadYield(token: night, connection: one, stop: .term, by: .yield)])
        XCTAssertFalse(book.entries[night]!.stands, "what is stopped does not stand")
        XCTAssertEqual(
            book.yields(now: now.addingTimeInterval(60), freePlaces: []).map(\.stop), [.kill])
    }

    /// A run that stood for long and has just been given its place is no
    /// late one: till it says it locked the file, the place is on its way.
    func testARunGivenItsPlaceAfterALongPauseIsNotStopped() {
        var (book, now) = readyBook(places: 1)
        let tokens = Tokens()
        let night = hold(able("night"), one, in: &book, at: now, tokens)
        book.pause(night, true)
        _ = book.stand(now: now)
        book.froze(night, memoryMB: 1)
        book.parked(night, by: one)
        book.pause(night, false)
        let later = now.addingTimeInterval(3600)
        XCTAssertEqual(book.settle(now: later, freePlaces: [1]).map(\.token), [night])
        _ = book.arrive(ask("busy"), connection: two, now: later, token: tokens.next)
        XCTAssertEqual(book.yields(now: later, freePlaces: []), [])
        XCTAssertEqual(book.entries[night]?.stops, 0)
        book.locked(night, by: one, now: later)
        XCTAssertEqual(book.yields(now: later, freePlaces: []), [])
        XCTAssertTrue(book.entries[night]!.stands, "asked to stand again once it has the lock")
    }

    /// The run ended or is being stopped: every request of it that stands
    /// goes on to clean up, and none is given a place.
    func testTheRequestsOfAnEndedRunStandNoMore() {
        var (book, now) = readyBook(places: 2)
        let tokens = Tokens()
        let run = RunKey(project: "/p", run: "1-1")
        let first = hold(able("first", run: "1-1"), one, in: &book, at: now, tokens)
        let second = hold(able("second", run: "1-1"), two, place: 2, in: &book, at: now, tokens)
        book.setRun(run, LoadRunWord(reasons: [.hot]))
        XCTAssertEqual(book.stand(now: now), [first, second])
        for token in [first, second] { book.froze(token, memoryMB: 1) }
        book.parked(first, by: one)
        book.setRuns([:])
        for token in [first, second] {
            XCTAssertFalse(book.entries[token]!.stands, token)
            XCTAssertEqual(book.entries[token]?.stops, 1)
        }
        XCTAssertEqual(book.entries[first]?.stoodAt, now, "its row says what it was")
        XCTAssertTrue(book.settle(now: now, freePlaces: [1]).isEmpty)
        XCTAssertEqual(book.stand(now: now), [])
        XCTAssertTrue(book.parked(second, by: two), "its lock goes as it was told")
        XCTAssertEqual(book.stop(first), .kill, "the owner's press after it")
    }

    /// A place already being given up is not asked of a second run, whether
    /// its run stands or is stopped by the owner.
    func testAPlaceOnItsWayIsNotAskedTwice() {
        var (book, now) = readyBook(places: 2)
        let tokens = Tokens()
        let first = hold(able("first"), one, in: &book, at: now, tokens)
        let second = hold(able("second"), two, place: 2, in: &book, at: now, tokens)
        XCTAssertEqual(book.stop(second), .term)
        _ = book.arrive(ask("busy"), connection: three, now: now, token: tokens.next)
        XCTAssertTrue(book.yields(now: now, freePlaces: []).isEmpty)
        XCTAssertFalse(book.entries[first]!.stands)
        _ = book.arrive(ask("busy too"), connection: LoadConnection(4), now: now, token: tokens.next)
        XCTAssertTrue(book.yields(now: now, freePlaces: []).isEmpty)
        XCTAssertTrue(book.entries[first]!.stands)
    }

    func testARunThatMayNotGoAsksNobodysPlace() {
        var (book, now) = readyBook(places: 1)
        let tokens = Tokens()
        let night = hold(able("night"), one, in: &book, at: now, tokens)
        let run = RunKey(project: "/p", run: "2-1")
        book.setRun(run, LoadRunWord(reasons: [.owner]))
        _ = book.arrive(able("daily", idle: false, run: "2-1"), connection: two, now: now, token: tokens.next)
        XCTAssertTrue(book.yields(now: now, freePlaces: []).isEmpty)
        XCTAssertFalse(book.entries[night]!.stands)
    }

    /// Standing runs hold their memory: another idle run does not begin
    /// while one stands, and a request of the same run does.
    func testNoOtherIdleRunBeginsWhileOneStands() {
        var (book, now) = readyBook(places: 2)
        let tokens = Tokens()
        let night = hold(able("night", run: "1-1"), one, in: &book, at: now, tokens)
        book.setRun(RunKey(project: "/p", run: "1-1"), LoadRunWord(reasons: [.owner], idle: true))
        _ = book.stand(now: now)
        book.parked(night, by: one)
        _ = book.arrive(idle("other"), connection: two, now: now, token: tokens.next)
        XCTAssertTrue(book.settle(now: now, freePlaces: [1, 2]).isEmpty)
        let busy = book.arrive(ask("busy"), connection: three, now: now, token: tokens.next)
        XCTAssertEqual(book.settle(now: now, freePlaces: [1, 2]).map(\.token), [busy], "the others go past")
        // Between two of its places the run has no request, and stands all the same.
        _ = book.leave(one)
        XCTAssertTrue(book.settle(now: now, freePlaces: [2]).isEmpty)
        book.forgetRun(RunKey(project: "/p", run: "1-1"))
        XCTAssertEqual(book.settle(now: now, freePlaces: [2]).count, 1)
    }

    func testARunInsideAStandingOneIsNested() {
        var (book, now) = readyBook(places: 1)
        let tokens = Tokens()
        let night = hold(able("night"), one, in: &book, at: now, tokens)
        book.pause(night, true)
        _ = book.stand(now: now)
        book.parked(night, by: one)
        XCTAssertTrue(book.nests(inside: night, ancestry: [ProcessIdentity(pid: 10, startTime: 10, uid: 501)]))
    }

    func testAStandingRunIsStoppedAndGivenNoPlaceMeanwhile() {
        var (book, now) = readyBook(places: 1)
        let tokens = Tokens()
        let night = hold(able("night"), one, in: &book, at: now, tokens)
        book.pause(night, true)
        _ = book.stand(now: now)
        book.parked(night, by: one)
        XCTAssertEqual(book.stop(night), .term)
        XCTAssertFalse(book.entries[night]!.stands)
        XCTAssertTrue(book.settle(now: now, freePlaces: [1]).isEmpty)
        XCTAssertEqual(book.stand(now: now), [])
        XCTAssertEqual(book.stop(night), .kill)
    }

    func testAStandingRunComesBackUnderItsToken() {
        var (book, now) = readyBook(places: 1)
        let tokens = Tokens()
        let shown = Tokens.name(7)
        let token = book.park(
            token: shown, ask: able("night"), connection: one, by: .owner, since: start, stoodAt: start, now: now,
            token: tokens.next)
        XCTAssertEqual(token, shown, "its command knows its inner runs by it")
        XCTAssertTrue(book.entries[shown]!.stands)
        XCTAssertEqual(book.entries[shown]?.stoodAt, start)
        XCTAssertEqual(book.entries[shown]?.reasons, [.owner])
        XCTAssertTrue(book.settle(now: now, freePlaces: [1]).isEmpty, "the owner's hand is whole")
        // On a new connection before the old one is seen to close.
        XCTAssertEqual(
            book.park(
                token: shown, ask: able("night"), connection: two, by: .yield, since: start, stoodAt: start, now: now,
                token: tokens.next), shown)
        XCTAssertTrue(book.leave(one).isEmpty)
        XCTAssertEqual(book.entries[shown]?.reasons, [.owner], "what the book knows wins")
        // A reason of a periodic run is its desk's to say, not the wrapper's.
        let daily = book.park(
            token: Tokens.name(8), ask: able("daily", run: "1-1"), connection: three, by: .owner, since: start,
            stoodAt: start, now: now, token: tokens.next)
        XCTAssertEqual(book.entries[daily]?.reasons, [])
    }

    func testARunBackWithItsPlaceDoesNotStand() {
        var (book, now) = readyBook(places: 1)
        let tokens = Tokens()
        let night = hold(able("night"), one, in: &book, at: now, tokens)
        book.pause(night, true)
        _ = book.stand(now: now)
        XCTAssertEqual(
            book.reclaim(place: 1, token: night, ask: able("night"), connection: two, now: now, token: tokens.next), night)
        XCTAssertFalse(book.entries[night]!.stands)
        XCTAssertEqual(book.stand(now: now), [night], "and is told again")
    }

    func testARefusedFreezeLetsTheRunGoOnAndIsNotTriedAgain() {
        var (book, now) = readyBook(places: 1)
        let tokens = Tokens()
        let night = hold(able("night"), one, in: &book, at: now, tokens)
        book.pause(night, true)
        _ = book.stand(now: now)
        book.refused(night)
        XCTAssertFalse(book.entries[night]!.stands)
        XCTAssertFalse(book.entries[night]!.canPause)
        XCTAssertEqual(book.stand(now: now), [])
        _ = book.arrive(ask("busy"), connection: two, now: now, token: tokens.next)
        XCTAssertEqual(book.yields(now: now, freePlaces: []).map(\.stop), [.term], "the old way")
    }
}
