import XCTest

@testable import SaqlumeCore

/// A run with somebody of its tree in a project's queue is not made to stand
/// and gives no place up (task 543): its place in the queue would stand with it.
final class QueuePauseTests: XCTestCase {
    private var stand: QueueRunStand!
    private let one = LoadConnection(1), two = LoadConnection(2), three = LoadConnection(3)
    private let now = Date(timeIntervalSince1970: 2_000_000_000)

    override func tearDown() async throws {
        await stand?.stopHelpers()
        stand = nil
    }

    // MARK: - The book

    private func process(_ pid: Int32) -> ProcessIdentity { ProcessIdentity(pid: pid, startTime: 1, uid: 501) }

    /// Two idle runs with both places, `first` of them the earlier.
    private func book(pauses: Bool) -> LoadBook {
        var book = LoadBook(places: 2)
        book.cycled(now: .distantPast)
        for (number, connection) in [(1, one), (2, two)] {
            let token = "\(number)"
            _ = book.arrive(
                LoadAsk(label: token, root: process(Int32(number)), loadClass: .idle, pauses: pauses),
                connection: connection, now: now, token: { token })
            _ = book.settle(now: now, freePlaces: [number])
            book.locked(token, by: connection, now: now.addingTimeInterval(Double(number)))
        }
        return book
    }

    func testTheOwnersPauseIsRefusedAndAnotherReasonWaits() {
        var book = book(pauses: true)
        XCTAssertTrue(book.setBusy([process(1)]))
        XCTAssertFalse(book.setBusy([process(1)]), "it is no news")
        XCTAssertFalse(book.pause("1", true))
        XCTAssertTrue(book.pause("2", true))
        XCTAssertEqual(book.stand(now: now), ["2"])

        // Paused first, busy a moment later: it goes on, its tree not seen
        // stopped yet, and stands once it is busy no more.
        book.setBusy([process(2)])
        XCTAssertEqual(book.entries["2"]?.stands, false)
        XCTAssertEqual(book.stand(now: now), [])
        book.setBusy([])
        XCTAssertEqual(book.stand(now: now), ["2"])
    }

    func testAnotherIdleRunGivesItsPlaceUpInstead() {
        var book = book(pauses: false)
        _ = book.arrive(LoadAsk(label: "new"), connection: three, now: now, token: { "new" })
        // The later one goes first, and it is busy.
        book.setBusy([process(2)])
        XCTAssertEqual(book.yields(now: now, freePlaces: []).map(\.token), ["1"])
        book.setBusy([process(1), process(2)])
        XCTAssertEqual(
            book.yields(now: now.addingTimeInterval(LoadBook.yieldPatience + 1), freePlaces: []), [],
            "a KILL to a run that is busy by now")
        book.setBusy([])
        XCTAssertEqual(
            book.yields(now: now.addingTimeInterval(LoadBook.yieldPatience + 2), freePlaces: []).map(\.stop), [.kill])
    }

    // MARK: - Real commands

    /// An idle run holds the project's queue inside: pressed to stand, and
    /// with a run that cannot wait at the door, it goes on till it is out of
    /// the queue, and then stands and lets the other by.
    func testARunInTheQueueGoesOnTillItIsOutAndThenGivesItsPlaceUp() async throws {
        stand = try QueueRunStand()
        // A terminal's run comes to the desk only inside a queue: each has
        // one of its own around it.
        for name in ["landing", "night", "day"] { try stand.add(name) }
        let helper = try await stand.startHelper(live: true)
        let desk = try XCTUnwrap(helper.running.daemon.loadDeskWiring.desk)
        let outside = try stand.shell(
            ". \"$CHECK\"; SAQLUME_RUN_BIN= take_check_slot outside; touch \"$T/out\"; "
                + "while [ ! -e \"$T/go-out\" ]; do sleep 0.02; done")
        try await stand.waits { FileManager.default.fileExists(atPath: self.stand.file("out").path) }

        let night = try stand.run(
            "exec \"$RUN\" --class idle --label night -- bash -c '"
                + "\"$RUN\" --queue landing -- bash -c \"touch $T/in; while [ ! -e $T/go ]; do sleep 0.02; done\"; "
                + "while [ ! -e \"$T/end\" ]; do echo >> \"$T/steps\"; sleep 0.02; done'",
            in: "night")
        try await stand.waits { FileManager.default.fileExists(atPath: self.stand.file("in").path) }
        try await stand.waits { await desk.state().holders.count == 1 }
        let held = await desk.state().holders.first
        let token = try XCTUnwrap(held?.token)
        let day = try stand.run("exec \"$RUN\" --label day -- sh -c 'echo day >> \"$T/log\"'", in: "day")
        try await stand.waits { await desk.state().waiting.count == 1 }

        let pressed = await desk.pause(token, true)
        XCTAssertEqual(pressed, .cannot)
        await desk.poll()
        await helper.running.daemon.settleFreeze()
        let kept = await desk.state()
        XCTAssertEqual(kept.holders.map(\.token), [token])
        XCTAssertNil(kept.holders.first?.pausing)

        FileManager.default.createFile(atPath: stand.file("go").path, contents: nil)
        XCTAssertEqual(day.finish(), 0, day.said)
        XCTAssertEqual(stand.text("log"), "day\n")
        for name in ["end", "go-out"] { FileManager.default.createFile(atPath: stand.file(name).path, contents: nil) }
        XCTAssertEqual(night.finish(), 0, night.said)
        XCTAssertEqual(outside.finish(), 0)
    }
}
