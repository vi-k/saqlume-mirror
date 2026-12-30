#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import XCTest

@testable import SaqlumeCore

/// `saqlume-run --queue` with a helper (task 543): the built wrapper, a real
/// socket and the helper's own route behind it, or a double where the helper
/// is to misbehave.
final class QueueRunClientTests: XCTestCase {
    private var stand: QueueRunStand!

    override func setUpWithError() throws {
        stand = try QueueRunStand()
        stand.patience = 60
    }

    override func tearDown() async throws {
        await stand.stopHelpers()
        stand = nil
    }

    private func lines(_ name: String) -> [String] { stand.text(name).split(separator: "\n").map(String.init) }
    private func touch(_ name: String) { FileManager.default.createFile(atPath: stand.file(name).path, contents: nil) }

    /// The helper knows nothing of the project till its wrapper is refused, and
    /// the owner is asked from then on (task 616).
    func testARefusedCommandTellsTheHelperOfItsProject() async throws {
        let helper = try await stand.startHelper()
        try QueueFile.make(
            .queue(name: "landing", QueueFile.Queue(name: "landing", places: 2, purpose: "for the case")), in: stand.key)
        let before = await helper.running.daemon.queueProposalsShown
        XCTAssertNil(before)
        let run = try stand.run("true")
        try await stand.waits { !run.process.isRunning }
        XCTAssertEqual(run.finish(), 75, run.said)
        let asked = await helper.running.daemon.queueProposalsShown
        XCTAssertEqual(asked?.map(\.places), [2])
        XCTAssertEqual(asked?.first?.fromFile, true)
    }

    // MARK: - Order

    func testWaitersGoInTheOrderTheyCame() async throws {
        try stand.add("landing")
        let helper = try await stand.startHelper()
        let holder = try stand.run("while [ ! -e \"$T/go\" ]; do sleep 0.02; done")
        try await stand.waits { stand.files("landing").record(1)?.command != nil }
        var runs: [QueueRunStand.Run] = []
        for number in 1...4 {
            runs.append(try stand.run("echo \(number) >> \"$T/log\""))
            try await stand.waits { await stand.state(helper)?.waiting.count == number }
        }
        touch("go")
        for run in [holder] + runs { XCTAssertEqual(run.finish(), 0, run.said) }
        XCTAssertEqual(lines("log"), ["1", "2", "3", "4"])
        XCTAssertTrue(runs[0].said.contains("place 1 of the queue landing after"), runs[0].said)
    }

    /// Who waits is told who holds the place and who stands ahead, not the
    /// number alone: a terminal has no other way to ask.
    func testAWaiterIsToldWhoStandsAhead() async throws {
        try stand.add("landing")
        let helper = try await stand.startHelper()
        func start(_ label: String, _ script: String) throws -> QueueRunStand.Run {
            try stand.run(arguments: ["--queue", "landing", "--label", label, "--", "sh", "-c", script])
        }
        let holder = try start("merge 1", "while [ ! -e \"$T/go\" ]; do sleep 0.02; done")
        try await stand.waits { stand.files("landing").record(1)?.command != nil }
        let second = try start("merge 2", "true")
        try await stand.waits { await stand.state(helper)?.waiting.count == 1 }
        let third = try start("merge 3", "true")
        try await stand.waits { third.said.contains("in the queue") }
        XCTAssertTrue(
            third.said.contains("waiting for a place: taken by merge 1; behind merge 2; 2nd in the queue"), third.said)
        XCTAssertTrue(second.said.contains("taken by merge 1; 1st in the queue"), second.said)
        touch("go")
        for run in [holder, second, third] { XCTAssertEqual(run.finish(), 0, run.said) }
    }

    /// The free place is kept back while the computer is busy (task 570); a
    /// reason this wrapper does not know leaves the line as it was.
    func testTheReasonAFreePlaceIsNotGivenIsSaid() {
        for (busy, said) in [
            (["cores": .number(9), "of": .number(14)], "the computer is busy beside the runs, 9 of 14 cores"),
            (["memory": .bool(true)], "the computer is short of memory"),
            (["heat": .bool(true)], "taken by m0"), (["cores": .number(9)], "taken by m0"),
        ] as [([String: JSONValue], String)] {
            XCTAssertEqual(
                LoadRunClient.waitingLine([
                    "position": .number(1), "holders": .array([.object(["label": .string("m0")])]), "busy": .object(busy),
                ]),
                "waiting for a place: \(said); 1st in the queue")
        }
    }

    /// A long queue names the nearest alone, and the queue of the machine's
    /// runs says what it said.
    func testALongQueueIsNamedInPart() {
        let ahead = (1...7).map { JSONValue.object(["label": .string("m\($0)")]) }
        let payload: [String: JSONValue] = [
            "position": .number(8), "holders": .array([.object(["label": .string("m0")])]), "ahead": .array(ahead),
        ]
        XCTAssertEqual(
            LoadRunClient.waitingLine(payload, namingAhead: true),
            "waiting for a place: taken by m0; behind m1, m2, m3, m4, m5 and 2 more; 8th in the queue")
        XCTAssertEqual(LoadRunClient.waitingLine(payload), "waiting for a place: taken by m0; 8th in the queue")
    }

    /// The helper goes and another comes: the holder keeps its place, and
    /// those who wait come back in their order.
    func testAHelperStartedAgainFindsTheHolderAndTheOrder() async throws {
        try stand.add("landing")
        let first = try await stand.startHelper()
        let holder = try stand.run("while [ ! -e \"$T/go\" ]; do sleep 0.02; done; echo held >> \"$T/log\"")
        try await stand.waits { await stand.state(first)?.holders.first?.heldSince != nil }
        var runs: [QueueRunStand.Run] = []
        for number in 1...3 {
            runs.append(try stand.run("echo \(number) >> \"$T/log\""))
            try await stand.waits { await stand.state(first)?.waiting.count == number }
        }
        let token = await stand.state(first)?.holders.first?.token
        await stand.stopHelpers()

        let second = try await stand.startHelper(graceOver: false)
        try await stand.waits { await stand.state(second)?.holders.count == 1 }
        try await stand.waits { await stand.state(second)?.waiting.count == 3 }
        let back = await stand.state(second)?.holders.first?.token
        XCTAssertNotNil(token)
        XCTAssertEqual(back, token, "the holder came back under another name")
        second.fixture.clock.advance(by: LoadBook.grace + 1)
        touch("go")
        for run in [holder] + runs { XCTAssertEqual(run.finish(), 0, run.said) }
        XCTAssertEqual(lines("log"), ["held", "1", "2", "3"])
    }

    /// Half of them never see the helper, and it goes and comes meanwhile:
    /// whatever the order, no two are in the place at once.
    func testNoTwoAreInAPlaceWhateverBecomesOfTheHelper() async throws {
        try stand.add("landing")
        _ = try await stand.startHelper()
        let alone = "mkdir \"$T/in\" || echo overlap >> \"$T/log\"; sleep 0.05; rmdir \"$T/in\"; echo done >> \"$T/log\""
        let runs = try (0..<20).map { number in
            try stand.run(alone, environment: number % 2 == 0 ? [:] : try stand.homeWithoutHelper())
        }
        try await stand.waits(30) { self.lines("log").count >= 4 }
        await stand.stopHelpers()
        _ = try await stand.startHelper()
        try await stand.waits(60) { runs.allSatisfy { !$0.process.isRunning } }
        for run in runs { XCTAssertEqual(run.finish(1), 0, run.said) }
        XCTAssertEqual(lines("log"), Array(repeating: "done", count: 20))
    }

    /// A place taken with no helper is a place the helper that comes counts.
    func testAPlaceTakenAloneIsToldToTheHelperThatComes() async throws {
        try stand.add("landing")
        stand.patience = 0
        let holder = try stand.run("while [ ! -e \"$T/go\" ]; do sleep 0.02; done")
        try await stand.waits { stand.files("landing").record(1)?.command != nil }
        let helper = try await stand.startHelper()
        try await stand.waits { await stand.state(helper)?.holders.first?.label == "landing" }
        let token = await stand.state(helper)?.holders.first?.token
        XCTAssertEqual(token, stand.files("landing").record(1)?.token)
        touch("go")
        XCTAssertEqual(holder.finish(), 0)
    }

    func testACommandInItsPlaceCallsAnotherAndLeavesTheQueueAlone() async throws {
        try stand.add("landing")
        let helper = try await stand.startHelper()
        let run = try stand.run("\"$RUN\" --queue landing -- sh -c 'exit 6'")
        XCTAssertEqual(run.finish(), 6, run.said)
        try await stand.waits { await stand.state(helper)?.holders.isEmpty == true }
    }

    // MARK: - A helper that is not itself

    /// An older helper knows no such route: the wrapper does not look for
    /// another for a minute.
    func testAnOlderHelperIsPassedByAtOnce() throws {
        try stand.add("landing")
        let double = try LoadRunHelperDouble(socketPath: stand.socketPath)
        double.reply { _ in .error("unknown_request") }
        let run = try stand.run("exit 3")
        XCTAssertEqual(run.finish(), 3, run.said)
        XCTAssertTrue(run.said.contains("it is older than the queues"), run.said)
        XCTAssertEqual(double.requests.count, 1)
    }

    func testARefusalOfTheHelperIsSaidAndNothingRuns() throws {
        try stand.add("landing")
        let double = try LoadRunHelperDouble(socketPath: stand.socketPath)
        double.reply { _ in .payload(["outcome": .string("refused"), "reason": .string("a circle")]) }
        let run = try stand.run("echo ran >> \"$T/log\"")
        XCTAssertEqual(run.finish(), 75)
        XCTAssertEqual(run.said, "saqlume-run: refused: a circle\n")
        XCTAssertEqual(lines("log"), [])
    }

    /// The desk gave a place whose file somebody took past it: said so, and
    /// the wrapper waits for the next word.
    func testAGrantOfATakenFileIsGivenBack() async throws {
        try stand.add("landing", places: 2)
        guard case let .locked(lock) = stand.files("landing").take(1, label: "past", token: LoadToken.random()) else {
            return XCTFail("no lock")
        }
        let double = try LoadRunHelperDouble(socketPath: stand.socketPath)
        let token = String(repeating: "ab", count: 16)
        double.reply { request in
            switch request.type {
            case "take_queue_place":
                .payload(["outcome": .string("granted"), "token": .string(token), "place": .number(1), "places": .number(2)])
            default: .payload(["counted": .bool(true)])
            }
        }
        let run = try stand.run("exit 4")
        try await stand.waits { double.requests("load_place_missed").count == 1 }
        XCTAssertTrue(run.process.isRunning)
        double.send(
            event: ["outcome": .string("granted"), "token": .string(token), "place": .number(2), "places": .number(2)],
            to: 0)
        XCTAssertEqual(run.finish(), 4, run.said)
        XCTAssertEqual(double.requests("load_place_locked").count, 1)
        lock.finish()
    }

    func testTheOwnersStopIsSaidAndHasItsCode() async throws {
        try stand.add("landing")
        let double = try LoadRunHelperDouble(socketPath: stand.socketPath)
        let token = String(repeating: "ab", count: 16)
        double.reply { request in
            request.type == "take_queue_place"
                ? .payload(["outcome": .string("granted"), "token": .string(token), "place": .number(1), "places": .number(1)])
                : .payload(["counted": .bool(true)])
        }
        let run = try stand.run("echo $$ > \"$T/pid\"; exec sleep 30")
        try await stand.waits { !stand.text("pid").isEmpty }
        double.send(event: ["outcome": .string("stop"), "by": .string("owner"), "kill": .bool(false)], to: 0)
        try await stand.waits { run.said.contains("stopped by the owner") }
        kill(try XCTUnwrap(Int32(stand.text("pid").trimmingCharacters(in: .newlines))), SIGTERM)
        XCTAssertEqual(run.finish(), 143, run.said)
    }

    /// What the helper is told, and what it is not: the label, the folder,
    /// the project, and the places the caller stands inside.
    func testTheRequestSaysWhereItStands() async throws {
        try stand.add("landing")
        try stand.add("stand")
        let double = try LoadRunHelperDouble(socketPath: stand.socketPath)
        double.reply { _ in .payload(["outcome": .string("refused"), "reason": .string("enough")]) }
        stand.patience = 0
        let place = "\(QueueInside.queue(project: stand.key, name: "stand"))=\(String(repeating: "cd", count: 16))"
        let run = try stand.run("true", environment: [
            QueueInside.variable: place, "SAQLUME_RUN_PLACE": String(repeating: "ef", count: 16),
            "CODEX_THREAD_ID": "019A1B2C-3D4E-7F60-8A9B-0C1D2E3F4A5B",
        ])
        XCTAssertEqual(run.finish(), 75)
        let asked = try XCTUnwrap(double.requests("take_queue_place").first).payload
        XCTAssertEqual(asked["project"], .string(stand.key))
        XCTAssertEqual(asked["queue"], .string("landing"))
        XCTAssertEqual(asked["label"], .string("landing"))
        XCTAssertEqual(asked["command"], .array([.string("sh"), .string("-c"), .string("true")]))
        XCTAssertEqual(asked["within"], .array([
            .string(String(repeating: "cd", count: 16)), .string(String(repeating: "ef", count: 16)),
        ]))
        XCTAssertEqual(asked["thread"], .string("019A1B2C-3D4E-7F60-8A9B-0C1D2E3F4A5B"))
        XCTAssertNil(asked["inside"])
        XCTAssertNil(asked["waits_owner"])
    }

    func testTheRequestSaysThatItsCommandWaitsForTheOwner() throws {
        try stand.add("show")
        let double = try LoadRunHelperDouble(socketPath: stand.socketPath)
        double.reply { _ in .payload(["outcome": .string("refused"), "reason": .string("enough")]) }
        for (waits, said) in [("owner", JSONValue.bool(true)), ("none", nil)] {
            let run = try stand.run(arguments: ["--queue", "show", "--waits", waits, "--", "true"])
            XCTAssertEqual(run.finish(), 75, run.said)
            XCTAssertEqual(double.requests("take_queue_place").last?.payload["waits_owner"], said)
        }
    }
}
