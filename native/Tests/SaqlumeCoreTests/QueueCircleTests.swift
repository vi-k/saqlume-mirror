import XCTest

@testable import SaqlumeCore

/// Waiting that would never end (task 543): the rule over a world drawn by
/// hand, then real commands, with `scripts/check_queue.sh` as it is.
final class QueueCircleTests: XCTestCase {
    private var stand: QueueRunStand!

    override func setUpWithError() throws { stand = try QueueRunStand() }

    override func tearDown() async throws {
        await stand.stopHelpers()
        stand = nil
    }

    // MARK: - The rule

    private static let a = QueueKey.project(root: "/p", name: "a")
    private static let b = QueueKey.project(root: "/p", name: "b")
    private static let c = QueueKey.project(root: "/p", name: "c")

    private func line(_ held: [Int: String], free: Bool = false) -> QueueCircle.Line { .init(held: held, free: free) }

    private func waiter(
        _ token: String, _ queue: QueueKey, at: Double, in places: [(QueueKey, Int)] = [], yields: Bool = true
    ) -> QueueCircle.Waiter {
        .init(
            token: token, queue: queue, since: Date(timeIntervalSince1970: at),
            inside: Set(places.map { QueueCircle.Holder(queue: $0.0, place: $0.1) }), yields: yields)
    }

    func testTheLastToComeOfACircleIsTurnedAway() {
        let circle = QueueCircle(lines: [Self.a: line([1: "one"]), Self.b: line([1: "two"])], waiters: [
            waiter("x", Self.b, at: 1, in: [(Self.a, 1)]), waiter("y", Self.a, at: 2, in: [(Self.b, 1)]),
        ])
        let victim = circle.victim()
        XCTAssertEqual(victim?.token, "y")
        XCTAssertEqual(
            victim?.reason,
            "it would wait for ever: the queue a is held by «one», which waits for the queue b, held by «two», "
                + "which this command is part of")
    }

    /// Those who only wait behind a circle, inside a place of their own or in
    /// none, came later and are left alone.
    func testWhoWaitsBehindACircleIsNotOfIt() {
        let circle = QueueCircle(
            lines: [Self.a: line([1: "one"]), Self.b: line([1: "two"]), Self.c: line([1: "three"])],
            waiters: [
                waiter("x", Self.b, at: 1, in: [(Self.a, 1)]), waiter("y", Self.a, at: 2, in: [(Self.b, 1)]),
                waiter("behind", Self.a, at: 3, in: [(Self.c, 1)]), waiter("outside", Self.b, at: 4),
            ])
        XCTAssertEqual(circle.victim()?.token, "y")
    }

    func testAPlaceThatWillBeFreeIsNoCircle() {
        let waiters = [waiter("x", Self.b, at: 1, in: [(Self.a, 1)]), waiter("y", Self.a, at: 2, in: [(Self.b, 1)])]
        for other in [line([1: "two", 2: "a stranger"]), line([1: "two"], free: true)] {
            XCTAssertNil(QueueCircle(lines: [Self.a: line([1: "one"]), Self.b: other], waiters: waiters).victim())
        }
        // Both places of b wait for a: neither will be free.
        let both = QueueCircle(
            lines: [Self.a: line([1: "one"]), Self.b: line([1: "two", 2: "three"])],
            waiters: waiters + [waiter("z", Self.a, at: 3, in: [(Self.b, 2)])])
        XCTAssertEqual(both.victim()?.token, "z")
    }

    func testARoundOfThreeAndOneThatCannotYield() {
        let lines = [Self.a: line([1: "one"]), Self.b: line([1: "two"]), Self.c: line([1: "three"])]
        func world(_ yields: Bool) -> QueueCircle {
            QueueCircle(lines: lines, waiters: [
                waiter("x", Self.b, at: 1, in: [(Self.a, 1)]), waiter("y", Self.c, at: 2, in: [(Self.b, 1)]),
                waiter("z", Self.a, at: 3, in: [(Self.c, 1)], yields: yields),
            ])
        }
        XCTAssertEqual(world(true).victim()?.token, "z")
        XCTAssertEqual(world(true).victim()?.round.count, 3)
        XCTAssertEqual(world(false).victim()?.token, "y")
    }

    // MARK: - Real commands

    private func inside(_ other: String, _ name: String) -> String {
        "touch \"$T/\(name)\"; while [ ! -e \"$T/go-\(name)\" ]; do sleep 0.02; done; "
            + "\"$RUN\" --queue \(other) --label \(name)-inner -- sh -c 'exit 0'; echo \"\(name) $?\" >> \"$T/log\""
    }

    private func touch(_ name: String) { FileManager.default.createFile(atPath: stand.file(name).path, contents: nil) }
    private func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: stand.file(name).path) }
    private func lines(_ name: String) -> [String] { stand.text(name).split(separator: "\n").map(String.init) }

    func testTwoCommandsThatWaitForEachOtherAndTheLaterIsRefused() async throws {
        try stand.add("landing")
        try stand.add("stand")
        let helper = try await stand.startHelper(live: true)
        let first = try stand.run(inside("stand", "first"), in: "landing")
        let second = try stand.run(inside("landing", "second"), in: "stand")
        try await stand.waits { self.exists("first") && self.exists("second") }
        touch("go-first")
        try await stand.waits { await stand.state(helper, "stand")?.waiting.count == 1 }
        // The stand's clock stands, and who came last is told by it.
        helper.fixture.clock.advance(by: 1)
        touch("go-second")
        XCTAssertEqual(second.finish(), 0)
        XCTAssertEqual(first.finish(), 0)
        XCTAssertEqual(lines("log"), ["second 75", "first 0"])
        XCTAssertTrue(second.said.contains(
            "refused: it would wait for ever: the queue landing is held by «landing», which waits for the queue stand"),
            second.said)
    }

    /// The circle closes while no helper is there to see it: the next one
    /// finds it as they come back, in whatever order they do.
    func testACircleClosedWithNoHelperIsFoundByTheNext() async throws {
        try stand.add("landing")
        try stand.add("stand")
        stand.patience = 60
        _ = try await stand.startHelper(live: true)
        let first = try stand.run(inside("stand", "first"), in: "landing")
        let second = try stand.run(inside("landing", "second"), in: "stand")
        try await stand.waits { self.exists("first") && self.exists("second") }
        await stand.stopHelpers()
        touch("go-first")
        touch("go-second")
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(lines("log"), [])

        _ = try await stand.startHelper(live: true)
        XCTAssertEqual(first.finish(), 0)
        XCTAssertEqual(second.finish(), 0)
        XCTAssertEqual(lines("log").map { $0.suffix(2) }.sorted(), [" 0", "75"], "\(lines("log"))")
    }

    private let slot = ". \"$CHECK\"; take_check_slot \"$NAME\"; "

    /// Two runs of a terminal have both places, in the perl of
    /// `check_queue.sh`, and wait for the queue; the check of the command in
    /// it closes the circle, and goes at once: a run is never put off.
    func testARunThatClosesTheCircleGoesAtOnce() async throws {
        try stand.add("landing")
        let helper = try await stand.startHelper(live: true)
        let runs = try (1...2).map { try startRun("run\($0)") }
        try await stand.waits(20) { self.exists("run1") && self.exists("run2") }
        let landing = try stand.run(
            "touch \"$T/landing\"; while [ ! -e \"$T/go-landing\" ]; do sleep 0.02; done; "
                + "exec bash -c '\(slot)echo \"check $SAQLUME_RUN_STATE\" >> \"$T/log\"'",
            environment: ["NAME": "landing check"])
        try await stand.waits { self.exists("landing") }
        touch("go-run1")
        touch("go-run2")
        try await stand.waits { await stand.state(helper)?.waiting.count == 2 }
        helper.fixture.clock.advance(by: 1)
        touch("go-landing")
        XCTAssertEqual(landing.finish(), 0, landing.said)
        for run in runs { XCTAssertEqual(run.finish(), 0, run.said) }
        XCTAssertEqual(lines("log").first, "check nested")
        XCTAssertEqual(lines("log").dropFirst().sorted(), ["run1 0", "run2 0"])
    }

    /// The same circle with the runs' places given by the desk to `--hold`: the
    /// holder is a process beside the script's commands, so the place is the
    /// script's, and that is by the desk's word alone.
    func testARunHeldForItsScriptIsOfTheCircle() async throws {
        for name in ["landing", "night1", "night2"] { try stand.add(name) }
        let helper = try await stand.startHelper(live: true)
        let runs = try (1...2).map { number in
            // A terminal's run comes to the desk only from inside a queue.
            try stand.run(
                arguments: [
                    "--queue", "night\(number)", "--label", "night\(number)", "--", "bash", "-c",
                    "\(slot)echo \"$SAQLUME_RUN_STATE\" >> \"$T/states\"; " + inside("landing", "run\(number)"),
                ], environment: ["NAME": "run\(number)"])
        }
        try await stand.waits(20) { self.exists("run1") && self.exists("run2") }
        XCTAssertEqual(lines("states"), ["held", "held"])
        let desk = helper.running.daemon.loadDeskWiring.desk
        let held = await desk?.state()
        XCTAssertEqual(held?.holders.count, 2)
        XCTAssertEqual(held?.outside, [])
        let landing = try stand.run(
            "touch \"$T/landing\"; while [ ! -e \"$T/go-landing\" ]; do sleep 0.02; done; "
                + "exec bash -c '\(slot)echo \"check $SAQLUME_RUN_STATE\" >> \"$T/log\"'",
            environment: ["NAME": "landing check"])
        try await stand.waits { self.exists("landing") }
        touch("go-run1")
        touch("go-run2")
        try await stand.waits { await stand.state(helper)?.waiting.count == 2 }
        helper.fixture.clock.advance(by: 1)
        touch("go-landing")
        XCTAssertEqual(landing.finish(), 0, landing.said)
        for run in runs { XCTAssertEqual(run.finish(), 0, run.said) }
        XCTAssertEqual(lines("log").first, "check nested")
        XCTAssertEqual(lines("log").dropFirst().sorted(), ["run1 0", "run2 0"])
    }

    /// The helper is away as the check in the queue asks for its place: the
    /// check waits for the helper and not for the files, where the next helper
    /// would not see it wait and the circle would stand for good.
    func testACheckThatAskedWithNoHelperIsSeenByTheNext() async throws {
        try stand.add("landing")
        stand.patience = 60
        _ = try await stand.startHelper(live: true)
        let runs = try (1...2).map { try startRun("run\($0)") }
        try await stand.waits(20) { self.exists("run1") && self.exists("run2") }
        let landing = try stand.run(
            "touch \"$T/landing\"; while [ ! -e \"$T/go-landing\" ]; do sleep 0.02; done; "
                + "exec bash -c '\(slot)echo \"check $SAQLUME_RUN_STATE\" >> \"$T/log\"' > \"$T/notes\" 2>&1",
            environment: ["NAME": "landing check"])
        try await stand.waits { self.exists("landing") }
        await stand.stopHelpers()
        touch("go-landing")
        try await stand.waits { stand.text("notes").contains("waiting for the helper") }

        let helper = try await stand.startHelper(live: true)
        let desk = helper.running.daemon.loadDeskWiring.desk
        try await stand.waits { await desk?.state().waiting.count == 1 }
        helper.fixture.clock.advance(by: 1)
        touch("go-run1")
        touch("go-run2")
        for run in runs { XCTAssertEqual(run.finish(), 0, run.said) }
        XCTAssertEqual(landing.finish(), 0, landing.said)
        XCTAssertEqual(lines("log").filter { $0.hasPrefix("check") }.count, 1, "\(lines("log"))")
    }

    /// No helper came: the check goes at once, for in the file queue it would
    /// wait for runs that wait for the place it is inside, and for good.
    func testACheckInAQueueGoesAtOnceWhenNoHelperComes() async throws {
        try stand.add("landing")
        stand.patience = 0.3
        let runs = try (1...2).map { try startRun("run\($0)") }
        try await stand.waits(20) { self.exists("run1") && self.exists("run2") }
        let landing = try stand.run(
            "exec bash -c '\(slot)echo \"check $SAQLUME_RUN_STATE\" >> \"$T/log\"'",
            environment: ["NAME": "landing check"])
        XCTAssertEqual(landing.finish(), 0, landing.said)
        XCTAssertEqual(lines("log"), ["check nested"])
        for number in 1...2 {
            touch("go-run\(number)")
            XCTAssertEqual(runs[number - 1].finish(), 0, runs[number - 1].said)
        }
        XCTAssertEqual(lines("log"), ["check nested", "run1 0", "run2 0"])
    }

    /// The same circle closed from the other side: the one that comes last
    /// waits for the queue, and is refused.
    func testARunInsideWhichTheQueueIsAskedLastIsRefused() async throws {
        try stand.add("landing")
        let helper = try await stand.startHelper(live: true)
        let runs = try (1...2).map { try startRun("run\($0)") }
        try await stand.waits(20) { self.exists("run1") && self.exists("run2") }
        let landing = try stand.run(
            "exec bash -c '\(slot)echo \"check $SAQLUME_RUN_STATE\" >> \"$T/log\"'",
            environment: ["NAME": "landing check"])
        let desk = helper.running.daemon.loadDeskWiring.desk
        try await stand.waits { await desk?.state().waiting.count == 1 }
        touch("go-run1")
        try await stand.waits { await stand.state(helper)?.waiting.count == 1 }
        XCTAssertEqual(lines("log"), [], "one of the places will be free: it is no circle yet")
        helper.fixture.clock.advance(by: 1)
        touch("go-run2")
        XCTAssertEqual(runs[1].finish(), 0, runs[1].said)
        XCTAssertEqual(landing.finish(), 0, landing.said)
        XCTAssertEqual(runs[0].finish(), 0, runs[0].said)
        XCTAssertEqual(lines("log"), ["run2 75", "check held", "run1 0"])
    }

    /// A check of a terminal's: it takes a place of the machine's, waits for
    /// the word and then asks for the project's queue.
    private func startRun(_ name: String) throws -> QueueRunStand.Run {
        try stand.shell(
            "\(slot)" + inside("landing", name), environment: ["NAME": name])
    }
}
