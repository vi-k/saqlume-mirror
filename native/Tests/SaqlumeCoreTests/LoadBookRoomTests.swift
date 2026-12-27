import XCTest

@testable import SaqlumeCore

/// How many runs go when the machine is free, and when it is busy with others
/// (task 570).
final class LoadBookRoomTests: XCTestCase {
    private static let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let now = LoadBookRoomTests.start.addingTimeInterval(LoadBook.grace)
    private let usual = LoadShare(cpus: 7, memoryMB: 9216)
    private let less = LoadShare(cpus: 4, memoryMB: 5000)
    private var issued: UInt64 = 0

    private func ready(places: Int = 2, extra: Int = 1) -> LoadBook {
        var book = LoadBook(places: places)
        book.setExtra(extra)
        book.cycled(now: Self.start)
        return book
    }

    /// A request on a connection of its own, by its token.
    private func arrive(
        _ book: inout LoadBook, _ loadClass: LoadClass = .default, pauses: Bool = true, root: ProcessIdentity? = nil
    ) -> String {
        issued += 1
        let number = issued
        let ask = LoadAsk(label: "r\(number)", root: root, loadClass: loadClass, pauses: pauses)
        return book.arrive(ask, connection: LoadConnection(number), now: now) { String(format: "%032x", number) }
    }

    private func settle(_ book: inout LoadBook, outside: Set<Int> = []) -> [Int] {
        let given = book.settle(
            now: now, freePlaces: (1...book.places).filter { !outside.contains($0) },
            beyond: outside.filter { $0 > book.places }, share: usual)
        for grant in given { book.locked(grant.token, by: grant.connection, now: now) }
        return given.map(\.place)
    }

    private func leave(_ book: inout LoadBook, _ token: String) {
        guard let entry = book.entries[token] else { return XCTFail("no such run") }
        _ = book.leave(entry.connection)
    }

    /// `going` runs with a place each.
    private func book(going: Int, places: Int = 2, extra: Int = 1, _ loadClass: LoadClass = .default) -> (LoadBook, [String]) {
        var book = ready(places: max(places, going), extra: extra)
        let tokens = (0..<going).map { _ in arrive(&book, loadClass) }
        XCTAssertEqual(settle(&book).count, going)
        book.setPlaces(places)
        return (book, tokens)
    }

    // MARK: - A free machine

    func testAThirdRunGoesOnAFreeMachineAndNoFourth() {
        var (book, _) = book(going: 2)
        let third = arrive(&book)
        _ = arrive(&book)
        XCTAssertEqual(settle(&book), [])
        book.machine = .free(less)
        XCTAssertEqual(settle(&book), [3])
        XCTAssertEqual(book.entries[third]?.share, less)
        XCTAssertEqual(book.entries[third]?.placesThen, 2)
        XCTAssertNotNil(book.entries[third]?.extraSince)
        XCTAssertEqual(book.machine, .usual, "it is no longer as free as it was measured")
        book.machine = .free(less)
        XCTAssertEqual(settle(&book), [])
    }

    func testUsualPlacesAreGivenFirstAndWhole() {
        var book = ready()
        let tokens = (0..<3).map { _ in arrive(&book) }
        book.machine = .free(less)
        XCTAssertEqual(settle(&book), [1, 2])
        XCTAssertEqual(book.entries[tokens[0]]?.share, usual)
        XCTAssertNil(book.entries[tokens[1]]?.extraSince)
    }

    func testTwoBeyondGoOneAtATime() {
        var (book, _) = book(going: 2, extra: 2)
        for _ in 0..<3 { _ = arrive(&book) }
        book.machine = .free(less)
        XCTAssertEqual(settle(&book), [3])
        XCTAssertEqual(settle(&book), [])
        book.machine = .free(less)
        XCTAssertEqual(settle(&book), [4])
        book.machine = .free(less)
        XCTAssertEqual(settle(&book), [])
    }

    func testNoneGoesBeyondWithNoneAllowed() {
        var (book, _) = book(going: 2, extra: 0)
        _ = arrive(&book)
        book.machine = .free(less)
        XCTAssertEqual(settle(&book), [])
    }

    /// A run past the desk holds the third file: it is the one beyond.
    func testARunOfTheFileQueueCounts() {
        var (book, _) = book(going: 2)
        _ = arrive(&book)
        book.machine = .free(less)
        XCTAssertEqual(settle(&book, outside: [3]), [])
        book.setExtra(2)
        XCTAssertEqual(settle(&book, outside: [3]), [4])
    }

    func testAnIdleRunDoesNotGoBeyond() {
        var (book, _) = book(going: 2)
        _ = arrive(&book, .idle)
        book.machine = .free(less)
        XCTAssertEqual(settle(&book), [])
    }

    func testAnIdleRunThatCanGiveItsPlaceUpGoesFirst() {
        var book = ready()
        let root = ProcessIdentity(pid: 7, startTime: 1, uid: 501)
        _ = arrive(&book)
        _ = arrive(&book, .idle, root: root)
        XCTAssertEqual(settle(&book), [1, 2])
        _ = arrive(&book)
        book.machine = .free(less)
        XCTAssertEqual(settle(&book), [])
        book.setBusy([root])
        XCTAssertEqual(settle(&book), [3], "it stands in a project's queue and gives nothing up")
    }

    /// With three going of two places one given up makes no room, and nobody
    /// asks for it: the fourth goes beyond.
    func testAnIdleRunNobodyAsksForItsPlaceKeepsNoneBack() {
        var book = ready(extra: 2)
        let root = ProcessIdentity(pid: 7, startTime: 1, uid: 501)
        _ = arrive(&book)
        _ = arrive(&book, .idle, root: root)
        XCTAssertEqual(settle(&book), [1, 2])
        book.setBusy([root])
        _ = arrive(&book)
        book.machine = .free(less)
        XCTAssertEqual(settle(&book), [3])
        book.setBusy([])
        _ = arrive(&book)
        XCTAssertEqual(book.yields(now: now, freePlaces: []), [])
        XCTAssertFalse(book.entries.values.contains(where: \.stands))
        book.machine = .free(less)
        XCTAssertEqual(settle(&book), [4])
    }

    func testTheHoldAndTheGraceAreStronger() {
        var (book, _) = book(going: 2)
        _ = arrive(&book)
        book.machine = .free(less)
        book.hold()
        XCTAssertEqual(settle(&book), [])
        book.release()
        XCTAssertEqual(book.settle(now: Self.start, freePlaces: []), [])
    }

    // MARK: - The mark of a run beyond

    func testTheMarkGoesWithTheRunsPastTheNumber() {
        var (book, first) = book(going: 2, extra: 2)
        let extra = (0..<2).map { _ in arrive(&book) }
        for _ in 0..<2 {
            book.machine = .free(less)
            _ = settle(&book)
        }
        func marked() -> [Bool] { extra.map { book.entries[$0]?.extraSince != nil } }
        XCTAssertEqual(marked(), [true, true])
        leave(&book, first[0])
        _ = settle(&book, outside: [])
        XCTAssertEqual(marked(), [false, true])
        leave(&book, first[1])
        _ = settle(&book)
        XCTAssertEqual(marked(), [false, false])
    }

    func testMorePlacesTakeTheMarksAway() {
        var (book, _) = book(going: 2)
        let third = arrive(&book)
        book.machine = .free(less)
        _ = settle(&book)
        book.setPlaces(3)
        _ = settle(&book)
        XCTAssertNil(book.entries[third]?.extraSince)
    }

    func testFewerPlacesWithThreeGoing() {
        var (book, tokens) = book(going: 2)
        _ = arrive(&book)
        book.machine = .free(less)
        XCTAssertEqual(settle(&book), [3])
        book.setPlaces(1)
        _ = arrive(&book)
        leave(&book, tokens[0])
        book.machine = .free(less)
        XCTAssertEqual(settle(&book), [], "two go where one is usual and one beyond")
        leave(&book, tokens[1])
        book.machine = .free(less)
        XCTAssertEqual(settle(&book), [1], "the free file first")
    }

    // MARK: - A busy machine

    func testABusyMachineKeepsThePlaceBackButForTheOnlyRun() {
        var book = ready()
        _ = arrive(&book)
        _ = arrive(&book)
        book.machine = .busy(.cores(9))
        XCTAssertEqual(settle(&book), [1])
        XCTAssertEqual(settle(&book), [])
        XCTAssertEqual(book.keptBack(freePlaces: [2], now: now), .cores(9))
        book.machine = .usual
        XCTAssertNil(book.keptBack(freePlaces: [2], now: now))
        XCTAssertEqual(settle(&book), [2])
    }

    func testARunThatDoesNoWorkIsNotTheOnlyOne() {
        var (book, tokens) = book(going: 1)
        _ = arrive(&book)
        book.machine = .busy(.memory)
        XCTAssertEqual(settle(&book), [])
        book.quiet = [tokens[0]]
        XCTAssertEqual(settle(&book), [2])
    }

    func testAQuietRunOfTheFileQueueIsNotTheOnlyOne() {
        var book = ready()
        _ = arrive(&book)
        book.machine = .busy(.cores(9))
        XCTAssertEqual(settle(&book, outside: [1]), [])
        book.quietPlaces = [1]
        XCTAssertEqual(settle(&book, outside: [1]), [2])
    }

    func testNoPlaceIsKeptBackWhenAllAreTaken() {
        var (book, tokens) = book(going: 2)
        _ = arrive(&book)
        book.machine = .busy(.cores(9))
        book.quiet = Set(tokens)
        XCTAssertEqual(settle(&book), [])
        XCTAssertNil(book.keptBack(freePlaces: [], now: now))
    }

    func testAQueueHeldByTheOwnerIsNotKeptBackByTheMachine() {
        var (book, _) = book(going: 1)
        _ = arrive(&book)
        book.machine = .busy(.cores(9))
        book.hold()
        XCTAssertNil(book.keptBack(freePlaces: [2], now: now))
    }

    /// An idle run gives its place up on a busy machine too, and one waiter
    /// has it.
    func testAPlaceGivenUpGoesToOneOnABusyMachine() {
        var (book, tokens) = book(going: 1, .idle)
        book.machine = .busy(.cores(9))
        let waiting = [arrive(&book), arrive(&book)]
        XCTAssertEqual(settle(&book), [])
        XCTAssertEqual(book.yields(now: now, freePlaces: [2]), [])
        XCTAssertEqual(book.entries[tokens[0]]?.stands, true)
        XCTAssertEqual(settle(&book), [], "its lock is not let go yet")
        XCTAssertTrue(book.parked(tokens[0], by: book.entries[tokens[0]]!.connection))
        XCTAssertEqual(settle(&book), [1])
        XCTAssertEqual(book.entries[waiting[0]]?.isWaiting, false)
        XCTAssertEqual(settle(&book), [])
    }

    func testAnIdleRunThatEndsToGiveItsPlaceUpLeavesItToOne() {
        var book = ready()
        _ = arrive(&book)
        let idle = arrive(&book, .idle, pauses: false)
        XCTAssertEqual(settle(&book), [1, 2])
        book.machine = .busy(.cores(9))
        _ = arrive(&book)
        _ = arrive(&book)
        XCTAssertEqual(book.yields(now: now, freePlaces: []).map(\.token), [idle])
        leave(&book, idle)
        XCTAssertEqual(settle(&book), [2])
        XCTAssertEqual(settle(&book), [])
    }

    /// Nobody waits for it any more: the next to come finds the place kept back.
    func testAPlaceGivenUpIsForgottenWithTheWaiters() {
        var book = ready()
        _ = arrive(&book)
        let idle = arrive(&book, .idle)
        XCTAssertEqual(settle(&book), [1, 2])
        book.machine = .busy(.cores(9))
        let waiter = arrive(&book)
        _ = book.yields(now: now, freePlaces: [])
        XCTAssertTrue(book.parked(idle, by: book.entries[idle]!.connection))
        leave(&book, waiter)
        XCTAssertEqual(settle(&book), [])
        _ = arrive(&book)
        XCTAssertEqual(settle(&book), [])
    }

    // MARK: - The watch of idle places

    func testWhetherAPlaceMoreWouldServeSomebody() {
        var (book, tokens) = book(going: 2)
        XCTAssertTrue(book.wouldServe(freePlaces: []))
        book.machine = .busy(.cores(9))
        book.quiet = [tokens[0]]
        XCTAssertFalse(book.wouldServe(freePlaces: []), "the other one is at work")
        book.quiet = Set(tokens)
        XCTAssertTrue(book.wouldServe(freePlaces: []))
        book.setPlaces(1)
        XCTAssertFalse(book.wouldServe(freePlaces: []), "more go than there are places")
    }
}
