#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import XCTest

@testable import SaqlumeCore

/// Place files a case sets by hand: which places runs outside the desk hold,
/// and whether the folder is there at all.
private final class HandPlaceFiles: LoadPlaceFiles, @unchecked Sendable {
    private let lock = NSLock()
    private var outside: [Int: String?] = [:]
    private var seen = true

    func take(_ place: Int, label: String?) { lock.withLock { outside[place] = label } }

    func free(_ place: Int) { lock.withLock { _ = outside.removeValue(forKey: place) } }

    func vanish() { lock.withLock { seen = false } }

    func beyond(_ places: Int) -> [Int] { lock.withLock { outside.keys.filter { $0 > places }.sorted() } }

    func probe(_ places: [Int]) -> LoadPlaceProbe {
        lock.withLock {
            guard seen else { return .unavailable }
            let sorted = places.sorted()
            return LoadPlaceProbe(
                available: true, free: sorted.filter { outside[$0] == nil },
                taken: sorted.compactMap { place in
                    outside[place].map { LoadTakenPlace(place: place, label: $0) }
                })
        }
    }
}

private final class HandClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ start: Date) { current = start }

    var now: Date { lock.withLock { current } }

    func advance(_ seconds: TimeInterval) { lock.withLock { current += seconds } }
}

private final class HandTokens: @unchecked Sendable {
    private let lock = NSLock()
    private var issued = 0

    func next() -> String {
        lock.withLock {
            issued += 1
            return Self.name(issued)
        }
    }

    static func name(_ n: Int) -> String { String(format: "%032x", n) }
}

/// A sleep that ends only when the case lets it, so no case waits a second.
private actor HandSleeper {
    private var pending: [Int: CheckedContinuation<Void, Error>] = [:]
    private var cancelledEarly: Set<Int> = []
    private var nextID = 0

    func sleep(_ duration: Duration) async throws {
        let id = nextID
        nextID += 1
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

    var sleeping: Bool { !pending.isEmpty }
}

final class LoadDeskTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let one = LoadConnection(1)
    private let two = LoadConnection(2)
    private let three = LoadConnection(3)
    private let share = LoadShare(cpus: 4, memoryMB: 4096)
    private var folder: URL!
    private var clock: HandClock!
    private var sleeper: HandSleeper!
    private var tokens: HandTokens!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("load-desk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        clock = HandClock(start)
        sleeper = HandSleeper()
        tokens = HandTokens()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeDesk(files: any LoadPlaceFiles, state: URL? = nil) -> LoadDesk {
        let clock = self.clock!
        let sleeper = self.sleeper!
        let tokens = self.tokens!
        return LoadDesk(
            files: files, stateDirectory: state ?? folder.appendingPathComponent("helper"),
            ncpu: 8, memsize: 16 << 30, clock: { clock.now },
            sleeper: { try await sleeper.sleep($0) }, makeToken: { tokens.next() })
    }

    /// A desk past its grace.
    private func readyDesk(files: any LoadPlaceFiles = HandPlaceFiles()) async -> LoadDesk {
        let desk = makeDesk(files: files)
        await desk.cycle()
        clock.advance(LoadBook.grace)
        return desk
    }

    private func ask(_ label: String, root: ProcessIdentity? = nil) -> LoadAsk {
        LoadAsk(
            label: label, command: ["scripts/check.sh", label], cwd: "/w/\(label)",
            session: "claude \(label)", root: root)
    }

    /// Everything the connection was told after its first answer: the
    /// connection leaves, which ends its stream.
    private func told(
        _ desk: LoadDesk, _ connection: LoadConnection, _ events: AsyncStream<LoadEvent>
    ) async -> [LoadEvent] {
        await desk.leave(connection)
        var all: [LoadEvent] = []
        for await event in events { all.append(event) }
        return all
    }

    private func granted(_ n: Int, place: Int) -> LoadGranted {
        LoadGranted(token: HandTokens.name(n), place: place, places: 2, share: share)
    }

    // MARK: - Granting

    func testAFreePlaceIsGrantedInTheFirstAnswer() async {
        let desk = await readyDesk()
        let (answer, events) = await desk.take(LoadTake(ask: ask("a")), connection: one)
        XCTAssertEqual(answer, .granted(granted(1, place: 1)))
        let lockedByOther = await desk.locked(HandTokens.name(1), connection: two)
        XCTAssertFalse(lockedByOther)
        let locked = await desk.locked(HandTokens.name(1), connection: one)
        XCTAssertTrue(locked)
        let state = await desk.state()
        XCTAssertEqual(state.holders.map(\.token), [HandTokens.name(1)])
        XCTAssertEqual(state.holders.first?.command, ["scripts/check.sh", "a"])
        XCTAssertEqual(state.holders.first?.heldSince, clock.now)
        let rest = await told(desk, one, events)
        XCTAssertEqual(rest, [], "the grant went as the answer, not again as an event")
    }

    /// How many would go were a place free (task 552): nobody in the grace,
    /// on the owner's hold, or while more places are taken than there are.
    func testTheDeskSaysHowManyWouldTakeAPlace() async throws {
        let desk = makeDesk(files: HandPlaceFiles())
        _ = await desk.take(LoadTake(ask: ask("a")), connection: one)
        await desk.cycle()
        var watched = await desk.watched()
        XCTAssertEqual(watched.wouldGo, 0)
        clock.advance(LoadBook.grace)
        await desk.poll()
        for (label, connection) in [("b", two), ("c", three), ("d", LoadConnection(4))] {
            _ = await desk.take(LoadTake(ask: ask(label)), connection: connection)
        }
        watched = await desk.watched()
        XCTAssertEqual(watched.holders.map(\.ask.label), ["a", "b"])
        XCTAssertEqual(watched.waiting.map(\.ask.label), ["c", "d"])
        XCTAssertEqual(watched.wouldGo, 2)

        await desk.setPlaces(1)
        watched = await desk.watched()
        XCTAssertEqual(watched.wouldGo, 0, "one of two ends and nobody goes")
        await desk.leave(one)
        watched = await desk.watched()
        XCTAssertEqual(watched.wouldGo, 2)
        _ = try await desk.setHeld(true)
        watched = await desk.watched()
        XCTAssertEqual(watched.wouldGo, 0)
    }

    // MARK: - The machine (task 570)

    /// Looks every five seconds for `seconds`, each of the runs that have a
    /// place as it is taken: so many cores theirs, so many the others'.
    private func watch(
        _ desk: LoadDesk, _ seconds: Int = 185, runs: Double = 0, others: Double, pressure: MemoryPressureLevel = .normal
    ) async {
        for _ in 0..<(seconds / 5) {
            let since = clock.now
            clock.advance(5)
            let measured = await desk.toMeasure()
            await desk.look(
                MachineLook(
                    at: clock.now, cores: runs + others, runs: .init(since: since, used: runs * 5), pressure: pressure,
                    availableMemory: 16 << 30),
                of: measured.lineup, quiet: LoadQuiet())
        }
    }

    private func take(_ desk: LoadDesk, _ labels: [String]) async -> [AsyncStream<LoadEvent>] {
        var streams: [AsyncStream<LoadEvent>] = []
        for label in labels {
            let connection = LoadConnection(UInt64(label.unicodeScalars.first!.value))
            let (answer, events) = await desk.take(LoadTake(ask: ask(label)), connection: connection)
            if case .granted(let given) = answer { await desk.locked(given.token, connection: connection) }
            streams.append(events)
        }
        return streams
    }

    /// The line says why the free place is not given, once for one reason, and
    /// the number of cores in it stays what it was.
    func testAWaiterIsToldTheMachineIsBusy() async throws {
        let desk = await readyDesk()
        await watch(desk, others: 6)
        let streams = await take(desk, ["a", "b"])
        await watch(desk, 30, others: 7)
        var state = await desk.state()
        XCTAssertEqual(state.holders.map(\.label), ["a"])
        XCTAssertEqual(state.busy, LoadBusy(.cores(6), of: 8))
        await watch(desk, 180, others: 7)
        state = await desk.state()
        XCTAssertEqual(state.busy, LoadBusy(.cores(7), of: 8))
        await watch(desk, 5, others: 7, pressure: .critical)
        await watch(desk, 250, others: 1)
        state = await desk.state()
        XCTAssertNil(state.busy)
        XCTAssertEqual(state.holders.map(\.label), ["a", "b"])

        let events = await told(desk, LoadConnection(98), streams[1])
        let reasons = events.map { event -> LoadBusy?? in
            if case .queued(let line) = event { line.busy } else { nil }
        }
        XCTAssertEqual(
            reasons, [.some(LoadBusy(.memory, of: 8)), .some(LoadBusy(.cores(5), of: 8)), nil],
            "the memory for a minute after, then what the others still take on average")
        guard case .granted? = events.last else { return XCTFail("\(events)") }
    }

    func testTheFirstLineOfAWaiterSaysTheMachineIsBusy() async throws {
        let desk = await readyDesk()
        await watch(desk, others: 6)
        _ = await take(desk, ["a"])
        let (answer, _) = await desk.take(LoadTake(ask: ask("b")), connection: two)
        guard case .queued(let line) = answer else { return XCTFail("\(answer)") }
        XCTAssertEqual(line.busy, LoadBusy(.cores(6), of: 8))
        let standings = await desk.standings()
        XCTAssertTrue(standings.free, "the place is there: nobody waits for it for ever")
        _ = try await desk.setHeld(true)
        let state = await desk.state()
        XCTAssertNil(state.busy, "it is the owner who keeps it")
    }

    func testAMachineNobodyLooksAtGoesByThePlaces() async throws {
        let desk = await readyDesk()
        await watch(desk, others: 6)
        _ = await take(desk, ["a", "b"])
        clock.advance(31)
        await desk.poll()
        let state = await desk.state()
        XCTAssertEqual(state.holders.map(\.label), ["a", "b"])
        XCTAssertNil(state.busy)
    }

    func testAThirdRunGoesOnAFreeMachineWithWhatIsFree() async throws {
        let desk = await readyDesk()
        await desk.setExtra(1)
        _ = await take(desk, ["a", "b"])
        await watch(desk, runs: 3, others: 2)
        var (answer, _) = await desk.take(LoadTake(ask: ask("c")), connection: three)
        XCTAssertEqual(
            answer, .granted(LoadGranted(
                token: HandTokens.name(3), place: 3, places: 2, share: LoadShare(cpus: 3, memoryMB: 4096))))
        var state = await desk.state()
        XCTAssertEqual(state.extra, 1)
        XCTAssertEqual(state.holders.map(\.extra), [nil, nil, true])
        await watch(desk, others: 0)
        (answer, _) = await desk.take(LoadTake(ask: ask("d")), connection: LoadConnection(4))
        guard case .queued = answer else { return XCTFail("a fourth went: \(answer)") }
        await desk.setExtra(2)
        state = await desk.state()
        XCTAssertEqual(state.holders.map(\.place), [1, 2, 3, 4])
    }

    /// A run of the file queue began after the last look: the machine is no
    /// longer free for one more.
    func testARunPastTheDeskTakesWhatWasFree() async throws {
        let files = HandPlaceFiles()
        let desk = await readyDesk(files: files)
        await desk.setExtra(2)
        _ = await take(desk, ["a", "b"])
        await watch(desk, others: 1)
        files.take(3, label: "perl")
        let (answer, _) = await desk.take(LoadTake(ask: ask("c")), connection: three)
        guard case .queued = answer else { return XCTFail("\(answer)") }
        await watch(desk, others: 1)
        let state = await desk.state()
        XCTAssertEqual(state.holders.map(\.place), [1, 2, 4])
    }

    /// A cycle is often the first to see one: the window hears of it.
    func testARunOfTheFileQueueSeenByACycleIsShown() async throws {
        let files = HandPlaceFiles()
        let desk = await readyDesk(files: files)
        for taken in [true, false] {
            var changes = await desk.changes().makeAsyncIterator()
            if taken { files.take(1, label: "perl") } else { files.free(1) }
            await watch(desk, 5, others: 1)
            let outside = await desk.state().outside.count
            XCTAssertEqual(outside, taken ? 1 : 0)
            // Asking again ends the stream, with what is in it read first.
            _ = await desk.changes()
            let woke: Void? = await changes.next()
            XCTAssertNotNil(woke, taken ? "one came" : "one went")
        }
    }

    /// A run of the file queue did no work, and another has its place since:
    /// it is at work till it shows otherwise.
    func testANewRunOfTheFileQueueIsNotAsQuietAsTheOneBefore() async throws {
        let files = HandPlaceFiles()
        let desk = await readyDesk(files: files)
        files.take(1, label: "perl, first")
        await watch(desk, others: 6)
        func measured(_ meanwhile: () -> Void) async {
            let since = clock.now
            clock.advance(5)
            let measured = await desk.toMeasure()
            meanwhile()
            await desk.look(
                MachineLook(
                    at: clock.now, cores: 6, runs: .init(since: since, used: 0), pressure: .normal,
                    availableMemory: 16 << 30),
                of: measured.lineup, quiet: LoadQuiet(places: [1]))
        }
        await measured {}
        var quiet = await desk.book.quietPlaces
        XCTAssertEqual(quiet, [1])
        files.take(1, label: "perl, second")
        let (answer, _) = await desk.take(LoadTake(ask: ask("a")), connection: one)
        guard case .queued(let line) = answer else { return XCTFail("\(answer)") }
        XCTAssertNotNil(line.busy)
        await measured { files.take(1, label: "perl, third") }
        quiet = await desk.book.quietPlaces
        XCTAssertEqual(quiet, [], "it was the second that was measured")
    }

    /// Whoever came or went while the cycle read the processes, or since the
    /// one before, has some of its time in the others'.
    func testALookOfOtherRunsIsNotMeasured() async throws {
        let files = HandPlaceFiles()
        let desk = await readyDesk(files: files)
        await watch(desk, 20, others: 1)
        func looks() async -> Int { await desk.room.looks }
        var before = await looks()
        XCTAssertEqual(before, 3, "the first is the beginning")
        files.take(1, label: "perl")
        await watch(desk, 5, others: 1)
        var after = await looks()
        XCTAssertEqual(after, before, "one came since the last look")
        await watch(desk, 5, others: 1)
        before = await looks()
        XCTAssertEqual(before, after + 1)

        let measured = await desk.toMeasure()
        files.free(1)
        let since = clock.now
        clock.advance(5)
        await desk.look(
            MachineLook(at: clock.now, cores: 1, runs: .init(since: since, used: 0), pressure: .normal, availableMemory: nil),
            of: measured.lineup)
        after = await looks()
        XCTAssertEqual(after, before, "one went while the processes were read")
    }

    /// The wrapper says nothing of the mark, and the number is by the files.
    func testARunBeyondComesBackToANewHelper() async throws {
        let desk = makeDesk(files: HandPlaceFiles())
        await desk.setExtra(1)
        for place in 1...3 {
            var take = LoadTake(ask: ask("r\(place)"))
            take.holding = .init(place: place, token: HandTokens.name(90 + place))
            _ = await desk.take(take, connection: LoadConnection(UInt64(place)))
        }
        await desk.cycle()
        clock.advance(LoadBook.grace)
        await watch(desk, others: 0)
        let (answer, _) = await desk.take(LoadTake(ask: ask("d")), connection: LoadConnection(4))
        guard case .queued = answer else { return XCTFail("\(answer)") }
        let state = await desk.state()
        XCTAssertEqual(state.holders.map(\.place), [1, 2, 3])
        XCTAssertEqual(state.holders.map(\.extra), [nil, nil, nil])
    }

    /// The roots of every run the desk counts, by token (task 150): the
    /// holder's, the waiter's, and a `--hold` holder's, which is its owner.
    /// A run re-registered with no root names none.
    func testTheDeskNamesTheRootsOfItsRuns() async {
        let desk = await readyDesk()
        let wrapper = ProcessIdentity(pid: 500, startTime: 1, uid: 501)
        let script = ProcessIdentity(pid: 600, startTime: 2, uid: 501)
        let waiter = ProcessIdentity(pid: 700, startTime: 3, uid: 501)
        _ = await desk.take(LoadTake(ask: ask("a", root: wrapper)), connection: one)
        _ = await desk.take(LoadTake(ask: ask("hold", root: script)), connection: two)
        _ = await desk.take(LoadTake(ask: ask("c", root: waiter)), connection: three)
        _ = await desk.take(LoadTake(ask: ask("d")), connection: LoadConnection(4))

        let roots = await desk.roots()

        XCTAssertEqual(roots, [
            HandTokens.name(1): wrapper, HandTokens.name(2): script, HandTokens.name(3): waiter,
        ])
    }

    func testAWaiterIsToldWhoIsAheadAndIsGrantedWhenAPlaceGoes() async {
        let files = HandPlaceFiles()
        files.take(2, label: "perl run")
        let desk = await readyDesk(files: files)
        _ = await desk.take(LoadTake(ask: ask("a")), connection: one)
        await desk.locked(HandTokens.name(1), connection: one)
        let (answer, events) = await desk.take(LoadTake(ask: ask("b")), connection: two)
        XCTAssertEqual(answer, .queued(LoadQueued(
            token: HandTokens.name(2), position: 1, ahead: [],
            holders: [
                LoadParty(place: 1, session: "claude a", label: "a", command: ["scripts/check.sh", "a"]),
                LoadParty(place: 2, session: nil, label: "perl run", command: []),
            ],
            held: false)))
        let (third, _) = await desk.take(LoadTake(ask: ask("c")), connection: three)
        guard case .queued(let line) = third else { return XCTFail("\(third)") }
        XCTAssertEqual(line.position, 2)
        XCTAssertEqual(line.ahead.map(\.label), ["b"])
        let state = await desk.state()
        XCTAssertEqual(state.waiting.map(\.position), [1, 2])
        XCTAssertEqual(state.outside, [LoadTakenPlace(place: 2, label: "perl run")])

        await desk.leave(one)
        let seen = await told(desk, two, events)
        XCTAssertEqual(seen, [.granted(granted(2, place: 1))])
    }

    func testAMissedLockIsGrantedAgainAndToldEvenForTheSameFile() async {
        let files = HandPlaceFiles()
        let desk = await readyDesk(files: files)
        let (answer, events) = await desk.take(LoadTake(ask: ask("a")), connection: one)
        XCTAssertEqual(answer, .granted(granted(1, place: 1)))
        // Perl took file 1 in the gap and let it go again before the desk
        // heard of the miss: the same file is granted again, and said again.
        let missed = await desk.missed(HandTokens.name(1), connection: one)
        XCTAssertTrue(missed)
        // Now perl holds file 1: the next grant is file 2.
        files.take(1, label: "perl")
        await desk.missed(HandTokens.name(1), connection: one)
        let seen = await told(desk, one, events)
        XCTAssertEqual(seen, [.granted(granted(1, place: 1)), .granted(granted(1, place: 2))])
    }

    func testFilesNotSeenAreNoReasonToWait() async {
        let files = HandPlaceFiles()
        files.vanish()
        let desk = await readyDesk(files: files)
        let (answer, _) = await desk.take(LoadTake(ask: ask("a")), connection: one)
        XCTAssertEqual(answer, .granted(granted(1, place: 1)))
        let state = await desk.state()
        XCTAssertFalse(state.files)
    }

    func testTheShareIsThisMachinesDividedByThePlaces() async {
        let desk = makeDesk(files: HandPlaceFiles())
        let share = await desk.share
        XCTAssertEqual(share, self.share)
    }

    // MARK: - Grace and the poll

    func testNothingIsGrantedWithinTheGraceAndThePollGrantsAfterIt() async throws {
        let sleeper = self.sleeper!
        let desk = makeDesk(files: HandPlaceFiles())
        let (answer, events) = await desk.take(LoadTake(ask: ask("a")), connection: one)
        guard case .queued = answer else { return XCTFail("\(answer)") }
        await desk.cycle()
        clock.advance(LoadBook.grace - 1)
        await desk.poll()
        clock.advance(1)
        // The poll sleeps for a second while anyone waits; let it wake.
        try await waitUntil { await sleeper.sleeping }
        await sleeper.releaseAll()
        try await waitUntil { await desk.pollTurns >= 1 }
        let seen = await told(desk, one, events)
        XCTAssertEqual(seen, [.granted(granted(1, place: 1))])
    }

    func testThePollEndsWhenNobodyWaits() async throws {
        let sleeper = self.sleeper!
        let desk = await readyDesk()
        _ = await desk.take(LoadTake(ask: ask("a")), connection: one)
        let sleeping = await sleeper.sleeping
        XCTAssertFalse(sleeping, "a grant at once leaves nobody waiting")
        _ = await desk.take(LoadTake(ask: ask("b")), connection: two)
        _ = await desk.take(LoadTake(ask: ask("c")), connection: three)
        try await waitUntil { await sleeper.sleeping }
        await desk.leave(two)
        await desk.leave(three)
        await sleeper.releaseAll()
        try await waitUntil { await desk.pollTurns >= 1 }
        try await Task.sleep(for: .milliseconds(50))
        let again = await sleeper.sleeping
        XCTAssertFalse(again)
    }

    // MARK: - Another number of places (task 558)

    /// The next in line goes within the call, in the new share; those who run
    /// keep the one they were started with, and the desk shows both.
    func testMorePlacesLetTheNextGoAtOnceInTheNewShare() async {
        let desk = await readyDesk()
        for (index, connection) in [one, two].enumerated() {
            _ = await desk.take(LoadTake(ask: ask("run \(index)")), connection: connection)
            await desk.locked(HandTokens.name(index + 1), connection: connection)
        }
        let (answer, events) = await desk.take(LoadTake(ask: ask("next")), connection: three)
        guard case .queued = answer else { return XCTFail("\(answer)") }

        await desk.setPlaces(4)

        let less = LoadShare(cpus: 2, memoryMB: 2048)
        let state = await desk.state()
        XCTAssertEqual(state.places, 4)
        XCTAssertEqual(state.share, less)
        XCTAssertEqual(state.holders.map(\.share), [share, share, less])
        let heard = await told(desk, three, events)
        XCTAssertEqual(heard, [.granted(LoadGranted(token: HandTokens.name(3), place: 3, places: 4, share: less))])
    }

    /// A run told its place and not back with the lock yet is not told again
    /// for the change: its command starts with what it was told.
    func testAGrantOnItsWayStaysWhatItWas() async {
        let desk = await readyDesk()
        let (answer, events) = await desk.take(LoadTake(ask: ask("a")), connection: one)
        XCTAssertEqual(answer, .granted(granted(1, place: 1)))
        await desk.setPlaces(1)
        let heard = await told(desk, one, events)
        XCTAssertEqual(heard, [])
    }

    /// Fewer places stop nobody: a run in file 3 goes on past the last place,
    /// and the next waits though file 1 is free.
    func testFewerPlacesStopNobodyAndTheNextWaitsForRoom() async {
        let files = HandPlaceFiles()
        files.take(3, label: "perl run")
        let desk = await readyDesk(files: files)
        await desk.setPlaces(4)
        for (index, connection) in [one, two].enumerated() {
            _ = await desk.take(LoadTake(ask: ask("run \(index)")), connection: connection)
            await desk.locked(HandTokens.name(index + 1), connection: connection)
        }
        await desk.setPlaces(2)
        await desk.leave(one)
        let (answer, events) = await desk.take(LoadTake(ask: ask("next")), connection: three)
        guard case .queued(let line) = answer else { return XCTFail("\(answer)") }
        XCTAssertEqual(line.holders.map(\.place), [2, 3])
        let state = await desk.state()
        XCTAssertEqual(state.outside, [LoadTakenPlace(place: 3, label: "perl run")])
        let standings = await desk.standings()
        XCTAssertFalse(standings.free)

        files.free(3)
        await desk.poll()
        let heard = await told(desk, three, events)
        XCTAssertEqual(heard, [.granted(granted(3, place: 1))])
    }

    /// After a restart of the helper the run says its share itself; one that
    /// does not, of an older wrapper, is shown with none.
    func testARunBackAtANewDeskKeepsTheShareItNames() async {
        let desk = await readyDesk()
        let own = LoadShare(cpus: 8, memoryMB: 8192)
        let token = HandTokens.name(40)
        let (answer, _) = await desk.take(
            LoadTake(ask: ask("a"), holding: .init(place: 1, token: token, share: own)), connection: one)
        XCTAssertEqual(answer, .holding(LoadGranted(token: token, place: 1, places: 2, share: own)))
        _ = await desk.take(
            LoadTake(ask: ask("old"), holding: .init(place: 2, token: HandTokens.name(41))), connection: two)
        let state = await desk.state()
        XCTAssertEqual(state.holders.map(\.share), [own, nil])
    }

    /// Paused, a run gives its place up and goes on in another with the share
    /// its command has: to this desk and to the next.
    func testAStandingRunGoesOnInItsOwnShare() async {
        let desk = await readyDesk()
        let (_, events) = await desk.take(LoadTake(ask: night()), connection: one)
        let token = HandTokens.name(1)
        await desk.locked(token, connection: one)
        _ = await desk.pause(token, true)
        await freeze(desk)
        await desk.parked(token, connection: one)
        await desk.setPlaces(4)
        _ = await desk.pause(token, false)
        let heard = await told(desk, one, events)
        XCTAssertEqual(
            heard.last, .granted(LoadGranted(token: token, place: 1, places: 4, share: share)))

        let own = LoadShare(cpus: 1, memoryMB: 100)
        let (_, later) = await desk.take(
            LoadTake(
                ask: night(), since: start,
                parked: LoadTake.Parked(token: HandTokens.name(40), by: .yield, since: start, share: own)),
            connection: two)
        let back = await told(desk, two, later)
        XCTAssertEqual(back.compactMap { if case let .granted(given) = $0 { given.share } else { nil } }, [own])
    }

    // MARK: - Reclaim and restart

    func testAHoldingRunKeepsItsTokenAndItsPlace() async {
        let files = HandPlaceFiles()
        let desk = makeDesk(files: files)
        let shown = String(repeating: "a", count: 32)
        let root = ProcessIdentity(pid: 4242, startTime: 7, uid: 501)
        let (answer, _) = await desk.take(
            LoadTake(ask: ask("run", root: root), holding: .init(place: 1, token: shown)),
            connection: one)
        XCTAssertEqual(answer, .holding(LoadGranted(token: shown, place: 1, places: 2, share: share)))
        let (nested, _) = await desk.take(
            LoadTake(ask: ask("model"), inside: shown, ancestry: [root]), connection: two)
        XCTAssertEqual(nested, .nested(share))
        let (stranger, _) = await desk.take(
            LoadTake(ask: ask("other"), inside: shown, ancestry: []), connection: three)
        guard case .queued = stranger else { return XCTFail("\(stranger)") }
        let state = await desk.state()
        XCTAssertEqual(state.holders.map(\.token), [shown])
        XCTAssertEqual(state.waiting.map(\.label), ["other"])
    }

    /// A new desk on the same files is a helper restart: the run holding
    /// file 1 keeps its lock, a newcomer waits out the grace and gets file 2,
    /// and the run comes back under its own token.
    func testANewDeskOnTheSameFilesHandsOutOnlyWhatIsFree() async throws {
        let directory = folder.appendingPathComponent("slots")
        let files = DirectoryLoadPlaceFiles(directory: directory.path)
        let before = await readyDesk(files: files)
        let (answer, _) = await before.take(LoadTake(ask: ask("a")), connection: one)
        guard case .granted(let given) = answer else { return XCTFail("\(answer)") }
        let lock = open(directory.appendingPathComponent("\(given.place)").path, O_RDWR)
        defer { close(lock) }
        XCTAssertEqual(flock(lock, LOCK_EX | LOCK_NB), 0)
        _ = "a\n".withCString { write(lock, $0, 2) }
        await before.locked(given.token, connection: one)

        let after = makeDesk(files: files)
        let (newcomer, events) = await after.take(LoadTake(ask: ask("b")), connection: two)
        guard case .queued = newcomer else { return XCTFail("\(newcomer)") }
        await after.cycle()
        clock.advance(LoadBook.grace)
        await after.poll()
        var state = await after.state()
        XCTAssertEqual(state.outside, [LoadTakenPlace(place: 1, label: "a")])
        XCTAssertEqual(state.holders.map(\.place), [2])

        let (back, _) = await after.take(
            LoadTake(ask: ask("a"), holding: .init(place: 1, token: given.token)), connection: three)
        XCTAssertEqual(back, .holding(given))
        state = await after.state()
        XCTAssertEqual(state.outside, [])
        XCTAssertEqual(state.holders.map(\.token), [given.token, HandTokens.name(2)])
        let seen = await told(after, two, events)
        XCTAssertEqual(seen, [.granted(granted(2, place: 2))])
    }

    func testAWaiterBackWithItsSinceIsServedBeforeLaterComers() async {
        let desk = makeDesk(files: HandPlaceFiles())
        _ = await desk.take(LoadTake(ask: ask("late")), connection: one)
        _ = await desk.take(
            LoadTake(ask: ask("early"), since: start.addingTimeInterval(-120)), connection: two)
        let state = await desk.state()
        XCTAssertEqual(state.waiting.map(\.label), ["early", "late"])
    }

    // MARK: - The owner's hand

    func testTheHoldOutlivesTheDeskAndHoldsBackNewPlaces() async throws {
        let first = await readyDesk()
        let changed = try await first.setHeld(true)
        XCTAssertTrue(changed)
        let again = try await first.setHeld(true)
        XCTAssertFalse(again)

        let desk = makeDesk(files: HandPlaceFiles())
        var state = await desk.state()
        XCTAssertTrue(state.held, "read from load-desk.json")
        await desk.cycle()
        clock.advance(LoadBook.grace)
        let (answer, events) = await desk.take(LoadTake(ask: ask("a")), connection: one)
        guard case .queued(let line) = answer else { return XCTFail("\(answer)") }
        XCTAssertTrue(line.held)
        try await desk.setHeld(false)
        state = await desk.state()
        XCTAssertFalse(state.held)
        let seen = await told(desk, one, events)
        XCTAssertEqual(seen, [.granted(granted(1, place: 1))])
        let third = makeDesk(files: HandPlaceFiles())
        let held = await third.state().held
        XCTAssertFalse(held)
    }

    private func keeper(_ pid: Int32) -> ProcessIdentity { ProcessIdentity(pid: pid, startTime: 7, uid: 501) }

    /// The wrapper of [pid], asking for the first time or back with its [since].
    private func back(_ label: String, _ pid: Int32, since: Date? = nil) -> LoadTake {
        var asked = ask(label)
        asked.keeper = keeper(pid)
        return LoadTake(ask: asked, since: since)
    }

    /// Requests a, b and c waiting behind two runs outside the desk; the
    /// streams of the three.
    private func threeWait(_ desk: LoadDesk) async -> [AsyncStream<LoadEvent>] {
        var streams: [AsyncStream<LoadEvent>] = []
        for (index, name) in ["a", "b", "c"].enumerated() {
            streams.append(await desk.take(
                back(name, Int32(10 + index)), connection: LoadConnection(UInt64(1 + index))).events)
            clock.advance(1)
        }
        return streams
    }

    private func takenFiles() -> HandPlaceFiles {
        let files = HandPlaceFiles()
        files.take(1, label: nil)
        files.take(2, label: nil)
        return files
    }

    func testTheOwnersOrderIsToldToEveryWaiterAndShown() async throws {
        let files = takenFiles()
        let desk = await readyDesk(files: files)
        let streams = await threeWait(desk)
        let names = (1...3).map(HandTokens.name)
        let before = await desk.state()
        XCTAssertEqual(before.orders, 0)
        let moved = try await desk.order([names[2], names[0], names[1]])
        XCTAssertTrue(moved)
        let again = try await desk.order([names[2], names[0], names[1]])
        XCTAssertFalse(again)
        let state = await desk.state()
        XCTAssertEqual(state.waiting.map(\.label), ["c", "a", "b"])
        XCTAssertEqual(state.waiting.map(\.position), [1, 2, 3])
        XCTAssertEqual(state.waiting.map(\.passedBy), [nil, nil, nil])
        XCTAssertEqual(state.orders, 1, "the order that changed nothing is not counted")
        files.free(2)
        await desk.poll()
        let seen = await told(desk, three, streams[2])
        guard seen.count == 2, case .queued(let line) = seen[0], case .granted(let given) = seen[1]
        else { return XCTFail("\(seen)") }
        XCTAssertEqual(line.position, 1)
        XCTAssertEqual(line.ahead, [])
        XCTAssertEqual(given.place, 2)
    }

    func testTheOwnersOrderAndTheHoldOutliveTheDeskTogether() async throws {
        let before = await readyDesk(files: takenFiles())
        _ = await threeWait(before)
        try await before.order([HandTokens.name(3), HandTokens.name(2), HandTokens.name(1)])
        try await before.setHeld(true)

        let after = makeDesk(files: takenFiles())
        for (index, name) in ["a", "b", "c"].enumerated() {
            _ = await after.take(
                back(name, Int32(10 + index), since: start), connection: LoadConnection(UInt64(1 + index)))
        }
        var state = await after.state()
        XCTAssertTrue(state.held, "the order did not write the hold away")
        XCTAssertEqual(state.waiting.map(\.label), ["c", "b", "a"])

        // Those that ended leave the file; those here stay, whatever the
        // table of the cycle says.
        await after.leave(two)
        await after.forgetTurns(butOf: [])
        try await after.setHeld(false)
        let third = makeDesk(files: takenFiles())
        let turns = await third.book.turns
        XCTAssertEqual(Set(turns.keys), [keeper(10), keeper(12)])
        state = await third.state()
        XCTAssertFalse(state.held)
    }

    func testAFileWithNoTurnsOrBrokenOnesStillHolds() async throws {
        let state = folder.appendingPathComponent("helper")
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
        for text in [#"{"held":true}"#, #"{"held":true,"turns":[{"keeper":3}]}"#] {
            try Data(text.utf8).write(to: state.appendingPathComponent(LoadDesk.stateFileName))
            let desk = makeDesk(files: HandPlaceFiles())
            let book = await desk.book
            XCTAssertTrue(book.held, text)
            XCTAssertEqual(book.turns, [:], text)
        }
    }

    func testAnOrderThatWasNotWrittenStandsTillTheRestart() async throws {
        let file = folder.appendingPathComponent("not-a-folder")
        try Data().write(to: file)
        let desk = makeDesk(files: takenFiles(), state: file)
        _ = await threeWait(desk)
        do {
            try await desk.order([HandTokens.name(2), HandTokens.name(1)])
            XCTFail("written into a file for a folder")
        } catch {}
        let state = await desk.state()
        XCTAssertEqual(state.waiting.map(\.label), ["b", "a", "c"])
    }

    func testStopTellsTheHolderTermThenKill() async {
        let desk = await readyDesk()
        let (_, events) = await desk.take(LoadTake(ask: ask("a")), connection: one)
        await desk.locked(HandTokens.name(1), connection: one)
        _ = await desk.take(LoadTake(ask: ask("b")), connection: two)
        _ = await desk.take(LoadTake(ask: ask("c")), connection: three)
        let waiter = await desk.stop(HandTokens.name(3))
        XCTAssertNil(waiter)
        let first = await desk.stop(HandTokens.name(1))
        let second = await desk.stop(HandTokens.name(1))
        XCTAssertEqual([first, second], [.term, .kill])
        let stopping = await desk.state().holders.first { $0.token == HandTokens.name(1) }?.stopping
        XCTAssertEqual(stopping, true)
        let seen = await told(desk, one, events)
        XCTAssertEqual(seen, [.stop(kill: false), .stop(kill: true)])
    }

    // MARK: - The idle class (task 152)

    /// Both places held by runs of the idle class and a `default` run comes:
    /// the later of the two hears it gives its place up, the daemon hears it
    /// to signal, the snapshot shows why; after the patience, KILL.
    func testAnIdleHolderGivesItsPlaceUpToADefaultWaiterTermThenKill() async throws {
        let sleeper = self.sleeper!
        let desk = await readyDesk()
        let yields = await desk.yieldings()
        var yielded = yields.makeAsyncIterator()
        var idle = ask("a")
        idle.loadClass = .idle
        let (_, early) = await desk.take(LoadTake(ask: idle), connection: one)
        await desk.locked(HandTokens.name(1), connection: one)
        clock.advance(1)
        idle.label = "b"
        let (_, late) = await desk.take(LoadTake(ask: idle), connection: two)
        await desk.locked(HandTokens.name(2), connection: two)
        let (answer, _) = await desk.take(LoadTake(ask: ask("c")), connection: three)
        guard case .queued = answer else { return XCTFail("\(answer)") }

        let first = await yielded.next()
        XCTAssertEqual(first?.stop, .term)
        XCTAssertEqual(first?.by, .yield)
        XCTAssertEqual(first?.connection, two)
        let shown = await desk.state()
        let b = shown.holders.first { $0.token == HandTokens.name(2) }
        XCTAssertEqual(b?.class, .idle)
        XCTAssertEqual(b?.stoppingBy, .yield)
        XCTAssertNil(shown.holders.first { $0.token == HandTokens.name(1) }?.stoppingBy)

        clock.advance(LoadBook.yieldPatience + 1)
        try await waitUntil { await sleeper.sleeping }
        await sleeper.releaseAll()
        let second = await yielded.next()
        XCTAssertEqual(second?.stop, .kill)
        XCTAssertEqual(second?.connection, two)
        let heardLate = await told(desk, two, late)
        XCTAssertEqual(heardLate, [.stop(kill: false, by: .yield), .stop(kill: true, by: .yield)])
        let heardEarly = await told(desk, one, early)
        XCTAssertEqual(heardEarly, [])
    }

    /// An interrupted periodic run: each of its requests, holding or waiting,
    /// hears why once; another run's are not told, and a second stop tells
    /// nobody. Its waiting request is what `waitingRuns` names.
    func testARoutineRunsStopTellsEachOfItsRequestsOnce() async {
        let desk = await readyDesk()
        let run = LoadRoutine(project: "/p", key: .of("models"), title: "Models", run: "152-3")
        var mine = ask("p1")
        mine.routine = run
        mine.loadClass = .idle
        mine.sessionName = "#152 Models"
        let (_, other) = await desk.take(LoadTake(ask: ask("x")), connection: one)
        let (_, holding) = await desk.take(LoadTake(ask: mine), connection: two)
        mine.label = "p2"
        let (_, waiting) = await desk.take(LoadTake(ask: mine), connection: three)
        let runs = await desk.waitingRuns()
        XCTAssertEqual(runs, [RunKey(project: "/p", run: "152-3")])
        let shown = await desk.state()
        XCTAssertEqual(shown.waiting.first?.routine, run)
        XCTAssertEqual(shown.waiting.first?.class, .idle)
        XCTAssertEqual(shown.holders.first { $0.token == HandTokens.name(2) }?.routine, run)
        XCTAssertNil(shown.holders.first { $0.token == HandTokens.name(1) }?.class)

        let stopped = await desk.stop(project: "/p", run: "152-3", by: .ownerBack)
        let again = await desk.stop(project: "/p", run: "152-3", by: .ownerBack)

        XCTAssertEqual(stopped.map(\.connection), [two, three])
        XCTAssertEqual(stopped.map(\.by), [.ownerBack, .ownerBack])
        XCTAssertEqual(again, [])
        let heardHolding = await told(desk, two, holding)
        XCTAssertEqual(heardHolding, [.stop(kill: false, by: .ownerBack)])
        let heardWaiting = await told(desk, three, waiting)
        XCTAssertEqual(heardWaiting.filter { if case .stop = $0 { true } else { false } }, [.stop(kill: false, by: .ownerBack)])
        let heardOther = await told(desk, one, other)
        XCTAssertEqual(heardOther, [])
    }

    // MARK: - A run stands (task 152)

    private func night(_ label: String = "night", pid: Int32 = 10, run: String? = nil) -> LoadAsk {
        LoadAsk(
            label: label, command: ["models"], cwd: "/w",
            root: ProcessIdentity(pid: pid, startTime: 1, uid: 501), loadClass: .idle,
            routine: run.map { LoadRoutine(project: "/p", key: .of("tools"), title: "t", run: $0, away: true) },
            pauses: true, keeper: ProcessIdentity(pid: pid + 1, startTime: 1, uid: 501))
    }

    /// The helper's hand: what is to stand is stopped, and the desk hears it.
    private func freeze(_ desk: LoadDesk, megabytes: UInt64 = 7) async {
        let world = await desk.freezeWorld()
        await desk.settled(FreezeOutcome(
            memory: Dictionary(uniqueKeysWithValues: world.standing.map { ($0.want, megabytes << 20) })))
    }

    private func pauses(_ events: [LoadEvent]) -> [LoadEvent] {
        events.filter { if case .queued = $0 { false } else { true } }
    }

    /// The whole way there and back: the tree first, then the lock, then
    /// the place to the next; the same place granted again is told again.
    func testAPausedRunLetsItsPlaceGoAndTakesItAgain() async {
        let files = HandPlaceFiles()
        files.take(2, label: "perl")
        let desk = await readyDesk(files: files)
        let (_, events) = await desk.take(LoadTake(ask: night()), connection: one)
        let token = HandTokens.name(1)
        await desk.locked(token, connection: one)
        let worlds = await desk.freezings()
        var woken = worlds.makeAsyncIterator()
        let done = await desk.pause(token, true)
        XCTAssertEqual(done, .done)
        let woke: Void? = await woken.next()
        XCTAssertNotNil(woke)
        var shown = await desk.state()
        XCTAssertEqual(shown.holders.first?.pausing, true)
        XCTAssertEqual(shown.holders.first?.pausable, true)
        let world = await desk.freezeWorld()
        XCTAssertEqual(world.standing, [.init(want: .entry(token), root: ProcessIdentity(pid: 10, startTime: 1, uid: 501))])
        XCTAssertEqual(world.keepers, [ProcessIdentity(pid: 11, startTime: 1, uid: 501)])

        await freeze(desk)
        let parked = await desk.parked(token, connection: one)
        XCTAssertTrue(parked)
        shown = await desk.state()
        XCTAssertEqual(shown.holders, [])
        XCTAssertEqual(shown.waiting, [])
        XCTAssertEqual(shown.standing.map(\.by), [[.owner]])
        XCTAssertNil(shown.standing.first?.position)
        XCTAssertEqual(shown.standing.first?.memoryMB, 7)
        XCTAssertEqual(shown.standing.first?.stoodAt, clock.now)

        _ = await desk.pause(token, false)
        shown = await desk.state()
        XCTAssertEqual(shown.holders.map(\.token), [token])
        await desk.locked(token, connection: one)
        let after = await desk.freezeWorld()
        XCTAssertEqual(after.standing, [])
        let heard = await told(desk, one, events)
        XCTAssertEqual(heard, [.pause(by: .owner, silent: false), .granted(granted(1, place: 1))])
    }

    /// Paused while it waits for its first place, a periodic run stands as
    /// its whole command does: the desk shows it on pause, not as a waiter
    /// with a number; let go on, it waits again.
    func testAWaitersPauseIsShown() async {
        let files = HandPlaceFiles()
        files.take(1, label: "perl")
        files.take(2, label: "perl")
        let desk = await readyDesk(files: files)
        let run = RunKey(project: "/p", run: "1-1")
        await desk.setRun(run, LoadRunWord(reasons: [], idle: true))
        _ = await desk.take(LoadTake(ask: night(run: "1-1")), connection: one)
        let token = HandTokens.name(1)
        var shown = await desk.state()
        XCTAssertEqual(shown.waiting.map(\.token), [token])
        let paused = clock.now

        await desk.setRun(run, LoadRunWord(reasons: [.owner], idle: true))
        clock.advance(60)
        await desk.poll()

        shown = await desk.state()
        XCTAssertEqual(shown.waiting, [])
        XCTAssertEqual(shown.standing.map(\.token), [token])
        XCTAssertEqual(shown.standing.map(\.by), [[.owner]])
        XCTAssertEqual(shown.standing.map(\.stoodAt), [paused])
        XCTAssertNil(shown.standing.first?.position)
        let world = await desk.freezeWorld()
        XCTAssertEqual(world.standing, [], "its desk stands the command whole")

        await desk.setRun(run, LoadRunWord(reasons: [], idle: true))
        shown = await desk.state()
        XCTAssertEqual(shown.standing, [])
        XCTAssertEqual(shown.waiting.map(\.token), [token])
    }

    /// A row on pause has «Stop»: of a waiter too it is the whole run's.
    func testAPausedWaiterIsStoppedAsAStandingRun() async {
        let files = HandPlaceFiles()
        files.take(1, label: "perl")
        files.take(2, label: "perl")
        let desk = await readyDesk(files: files)
        _ = await desk.take(LoadTake(ask: night(run: "1-1")), connection: one)
        let token = HandTokens.name(1)
        await desk.setRun(RunKey(project: "/p", run: "1-1"), LoadRunWord(reasons: [.owner], idle: true))

        let stopping = await desk.stopping(token)

        XCTAssertEqual(stopping?.stood, true)
        XCTAssertEqual(stopping?.routine?.run, "1-1")
        let shown = await desk.state()
        XCTAssertEqual(shown.standing.map(\.stopping), [true])
        XCTAssertEqual(shown.waiting, [])
    }

    func testAWrapperIsNotToldToLetGoBeforeItsTreeIsSeenStopped() async {
        let desk = await readyDesk()
        let (_, events) = await desk.take(LoadTake(ask: night()), connection: one)
        let token = HandTokens.name(1)
        await desk.locked(token, connection: one)
        _ = await desk.pause(token, true)
        await desk.poll()
        // Refused: it goes on, and its wrapper hears nothing.
        await desk.settled(FreezeOutcome(refused: [.entry(token)]))
        let shown = await desk.state()
        XCTAssertNil(shown.holders.first?.pausing)
        XCTAssertNil(shown.holders.first?.pausable)
        let again = await desk.pause(token, true)
        XCTAssertEqual(again, .cannot)
        let heard = await told(desk, one, events)
        XCTAssertEqual(heard, [])
    }

    func testAnIdleRunStandsForAUsualOneAndComesBackAfterIt() async {
        let files = HandPlaceFiles()
        files.take(2, label: "perl")
        let desk = await readyDesk(files: files)
        let (_, events) = await desk.take(LoadTake(ask: night()), connection: one)
        let token = HandTokens.name(1)
        await desk.locked(token, connection: one)
        _ = await desk.take(LoadTake(ask: ask("busy")), connection: two)
        await freeze(desk)
        await desk.parked(token, connection: one)
        var shown = await desk.state()
        XCTAssertEqual(shown.holders.map(\.token), [HandTokens.name(2)])
        XCTAssertEqual(shown.standing.map(\.by), [[]])
        XCTAssertEqual(shown.standing.map(\.position), [1])
        await desk.leave(two)
        shown = await desk.state()
        XCTAssertEqual(shown.holders.map(\.token), [token])
        let heard = await told(desk, one, events)
        XCTAssertEqual(heard, [.pause(by: .yield, silent: false), .granted(granted(1, place: 1))])
    }

    /// A run that stands while the reason changes says the new one; the
    /// wrapper brings the last it heard to a new helper.
    func testAChangedReasonIsToldAndARoutineRunIsSilent() async {
        let desk = await readyDesk()
        let run = RunKey(project: "/p", run: "1-1")
        let (_, events) = await desk.take(LoadTake(ask: night(run: "1-1")), connection: one)
        let token = HandTokens.name(1)
        await desk.locked(token, connection: one)
        let hand = await desk.pause(token, true)
        XCTAssertEqual(hand, .routine(LoadRoutine(project: "/p", key: .of("tools"), title: "t", run: "1-1", away: true)))
        await desk.setRun(run, LoadRunWord(reasons: [.hot], idle: true))
        await freeze(desk)
        await desk.parked(token, connection: one)
        await desk.setRun(run, LoadRunWord(reasons: [.hot, .owner], idle: true))
        let shown = await desk.state()
        XCTAssertEqual(shown.standing.first?.by, [.owner, .hot])
        let waiting = await desk.waitingRuns()
        XCTAssertEqual(waiting, [run], "its limit does not count it")
        let heard = await told(desk, one, events)
        XCTAssertEqual(heard, [.pause(by: .hot, silent: true), .pause(by: .owner, silent: true)])
    }

    func testAStandingRunComesBackToANewHelper() async {
        let desk = await readyDesk()
        let token = HandTokens.name(40)
        let (answer, _) = await desk.take(
            LoadTake(
                ask: night(), since: start,
                parked: LoadTake.Parked(token: token, by: .owner, since: start.addingTimeInterval(1))),
            connection: one)
        XCTAssertEqual(answer, .paused(token: token, by: .owner, silent: false))
        let shown = await desk.state()
        XCTAssertEqual(shown.standing.map(\.by), [[.owner]])
        XCTAssertEqual(shown.standing.first?.stoodAt, start.addingTimeInterval(1))
        // A run inside it is known by the token it was started with.
        let inner = await desk.take(
            LoadTake(
                ask: ask("inner"), inside: token, ancestry: [ProcessIdentity(pid: 10, startTime: 1, uid: 501)]),
            connection: two)
        XCTAssertEqual(inner.answer, .nested(share))
    }

    /// The connection ends and the wrapper may live: its tree is left as it
    /// is, till it is back or dead.
    func testAPartedRunIsToldOfTillItsWrapperIsBackOrDead() async {
        let desk = await readyDesk()
        _ = await desk.take(LoadTake(ask: night()), connection: one)
        let token = HandTokens.name(1)
        await desk.locked(token, connection: one)
        _ = await desk.pause(token, true)
        await freeze(desk)
        await desk.leave(one)
        let parted = PartedRun(
            root: ProcessIdentity(pid: 10, startTime: 1, uid: 501), keeper: ProcessIdentity(pid: 11, startTime: 1, uid: 501))
        var world = await desk.freezeWorld()
        XCTAssertEqual(world, FreezeWorld(parted: [parted]))
        _ = await desk.take(
            LoadTake(ask: night(), parked: LoadTake.Parked(token: token, by: .owner, since: start)), connection: two)
        world = await desk.freezeWorld()
        XCTAssertEqual(world.parted, [])
        XCTAssertEqual(world.standing.count, 1)
        await desk.leave(two)
        await desk.settled(FreezeOutcome(gone: [parted]))
        world = await desk.freezeWorld()
        XCTAssertEqual(world, FreezeWorld())
    }

    func testAStandingRunToldToStopStandsNoMore() async {
        let desk = await readyDesk()
        let (_, events) = await desk.take(LoadTake(ask: night()), connection: one)
        let token = HandTokens.name(1)
        await desk.locked(token, connection: one)
        _ = await desk.pause(token, true)
        await freeze(desk)
        await desk.parked(token, connection: one)
        let stopping = await desk.stopping(token)
        XCTAssertEqual(stopping?.stood, true)
        XCTAssertEqual(stopping?.stop, .term)
        let world = await desk.freezeWorld()
        XCTAssertEqual(world.standing, [], "frozen again, it would not clean up")
        let shown = await desk.state()
        XCTAssertEqual(shown.standing.first?.stopping, true)
        XCTAssertEqual(shown.holders, [], "given no place meanwhile")
        let heard = await told(desk, one, events)
        XCTAssertEqual(heard, [.pause(by: .owner, silent: false), .stop(kill: false)])
    }

    /// A command of the helper before this one is stopped by its tree: its
    /// wrapper, back with no run of a periodic task to its name, stands no
    /// more, whether it came before the stop or after.
    func testAStandingRunWhoseTreeIsStoppedStandsNoMore() async {
        let keeper = ProcessIdentity(pid: 11, startTime: 1, uid: 501)
        let other = ProcessIdentity(pid: 12, startTime: 1, uid: 501)
        for comesFirst in [true, false] {
            let desk = await readyDesk()
            let back = LoadTake(
                ask: night(), since: start,
                parked: LoadTake.Parked(token: HandTokens.name(40), by: .owner, since: start))
            if comesFirst {
                _ = await desk.take(back, connection: one)
                await desk.treesStopped([other])
                let stands = await desk.freezeWorld().standing.count
                XCTAssertEqual(stands, 1, "another's tree")
            }
            await desk.treesStopped([keeper, other])
            if !comesFirst { _ = await desk.take(back, connection: one) }
            let world = await desk.freezeWorld()
            XCTAssertEqual(world.standing, [], "comes first: \(comesFirst)")
            let shown = await desk.state()
            XCTAssertEqual(shown.standing.map(\.stopping), [true])
            XCTAssertEqual(shown.holders, [])
            // It goes: nothing is left to stand as it was.
            await desk.leave(one)
            let after = await desk.freezeWorld()
            XCTAssertEqual(after.parted, [])
        }
    }

    func testTheWordsOfAPauseOnTheWire() throws {
        XCTAssertEqual(
            LoadPlaceWire.payload(.pause(by: .ownerBack, silent: true)),
            ["outcome": .string("pause"), "by": .string("owner_back"), "silent": .bool(true)])
        XCTAssertEqual(
            LoadPlaceWire.payload(.paused(token: "t", by: .yield, silent: false)),
            ["outcome": .string("pause"), "by": .string("yield"), "silent": .bool(false), "token": .string("t")])
    }

    // MARK: - Light runs (task 463)

    private let keeper = ProcessIdentity(pid: 900, startTime: 9, uid: 501)
    private let run = HeavyRunFingerprint(run: String(repeating: "a", count: 32), words: String(repeating: "b", count: 32))

    /// A run that holds a place, locked; its token.
    private func holding(
        _ desk: LoadDesk, holding: LoadTake.Holding? = nil, pauses: Bool = false
    ) async -> String {
        var ask = ask("a", root: keeper)
        ask.keeper = keeper
        ask.heavyRun = run
        if pauses {
            ask.pauses = true
            ask.loadClass = .idle
        }
        let (answer, _) = await desk.take(LoadTake(ask: ask, holding: holding), connection: one)
        switch answer {
        case let .granted(given):
            await desk.locked(given.token, connection: one)
            return given.token
        case let .holding(given): return given.token
        default:
            XCTFail("\(answer)")
            return ""
        }
    }

    func testARunOverInTheQueueInLessThanTwoMinutesIsLight() async {
        let desk = await readyDesk()
        _ = await holding(desk)
        clock.advance(HeavyRunMemory.lightLimit - 1)
        await desk.leave(one)
        let ended = await desk.endedLight(running: [])
        XCTAssertEqual(ended, [run])
        let again = await desk.endedLight(running: [])
        XCTAssertEqual(again, [])

        _ = await holding(desk)
        clock.advance(HeavyRunMemory.lightLimit)
        await desk.leave(one)
        let long = await desk.endedLight(running: [])
        XCTAssertEqual(long, [], "as long as a heavy one is watched")
    }

    func testAWaiterThatLeavesSaysNothing() async {
        let files = HandPlaceFiles()
        files.take(1, label: nil)
        files.take(2, label: nil)
        let desk = await readyDesk(files: files)
        var ask = ask("a")
        ask.keeper = keeper
        ask.heavyRun = run
        _ = await desk.take(LoadTake(ask: ask), connection: one)
        await desk.leave(one)
        let ended = await desk.endedLight(running: [])
        XCTAssertEqual(ended, [])
    }

    func testAStoppedRunAndOneThatStoodSayNothing() async throws {
        let desk = await readyDesk()
        let token = await holding(desk)
        _ = await desk.stop(token)
        await desk.leave(one)
        let stopped = await desk.endedLight(running: [])
        XCTAssertEqual(stopped, [])

        let idle = await holding(desk, pauses: true)
        let paused = await desk.pause(idle, true)
        XCTAssertEqual(paused, .done)
        _ = await desk.pause(idle, false)
        await desk.leave(one)
        let stood = await desk.endedLight(running: [])
        XCTAssertEqual(stood, [])
    }

    /// A connection that broke ends no run: the wrapper alive a cycle later
    /// runs on, and one that came back is measured no more, its time told by
    /// itself.
    func testABrokenConnectionIsNoEnd() async {
        let desk = await readyDesk()
        _ = await holding(desk)
        await desk.leave(one)
        for running: Set<ProcessIdentity> in [[keeper], [keeper], []] {
            let ended = await desk.endedLight(running: running)
            XCTAssertEqual(ended, [])
        }

        // On its way out as the table was read: gone by the next.
        _ = await holding(desk)
        await desk.leave(one)
        _ = await desk.endedLight(running: [keeper])
        let gone = await desk.endedLight(running: [])
        XCTAssertEqual(gone, [run])

        let token = await holding(desk)
        await desk.leave(one)
        _ = await holding(desk, holding: LoadTake.Holding(place: 1, token: token))
        let back = await desk.endedLight(running: [])
        XCTAssertEqual(back, [], "the run goes on")
        await desk.leave(one)
        let ended = await desk.endedLight(running: [])
        XCTAssertEqual(ended, [])
    }

    func testARunThatQueuesInsideIsLightHoweverLong() async {
        let desk = await readyDesk()
        let token = await holding(desk)
        let (inner, _) = await desk.take(
            LoadTake(ask: ask("inner"), inside: token, ancestry: [keeper]), connection: two)
        XCTAssertEqual(inner, .nested(share))
        clock.advance(3_600)
        await desk.leave(one)
        let ended = await desk.endedLight(running: [])
        XCTAssertEqual(ended, [run])
    }

    // MARK: - Streams and changes

    /// The route writes the first answer after `take` returns; what happens
    /// in between waits in the stream and comes after the answer.
    func testAnEventBornBeforeTheFirstAnswerIsWrittenWaitsInTheStream() async {
        let desk = await readyDesk()
        _ = await desk.take(LoadTake(ask: ask("a")), connection: one)
        _ = await desk.take(LoadTake(ask: ask("b")), connection: two)
        let (answer, events) = await desk.take(LoadTake(ask: ask("c")), connection: three)
        guard case .queued(let line) = answer else { return XCTFail("\(answer)") }
        XCTAssertEqual(line.position, 1)
        // Before anyone reads the stream, a place goes.
        await desk.leave(one)
        var iterator = events.makeAsyncIterator()
        let first = await iterator.next()
        XCTAssertEqual(first, .granted(granted(3, place: 1)))
    }

    func testChangesWakeOnAChangeAndNotOnAPollThatChangesNothing() async {
        let desk = await readyDesk()
        let changes = await desk.changes()
        var iterator = changes.makeAsyncIterator()
        _ = await desk.take(LoadTake(ask: ask("a")), connection: one)
        let woke: Void? = await iterator.next()
        XCTAssertNotNil(woke)
        await desk.poll()
        await desk.leave(one)
        let next: Void? = await iterator.next()
        XCTAssertNotNil(next)
        // A poll that changes nothing leaves nothing in the stream, which
        // asking for changes again ends.
        await desk.poll()
        _ = await desk.changes()
        let none: Void? = await iterator.next()
        XCTAssertNil(none)
    }

    // MARK: - Helpers

    private func waitUntil(
        _ condition: @escaping @Sendable () async -> Bool, file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !(await condition()) {
            guard Date() < deadline else {
                XCTFail("never came", file: file, line: line)
                return
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}
