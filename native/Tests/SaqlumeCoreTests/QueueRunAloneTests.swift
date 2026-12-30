#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import XCTest

@testable import SaqlumeCore

/// `saqlume-run --queue` with no helper: the built wrapper, real processes and
/// real locks (task 543). Its places are never more than the queue has.
final class QueueRunAloneTests: XCTestCase {
    private var stand: QueueRunStand!

    override func setUpWithError() throws { stand = try QueueRunStand() }
    override func tearDownWithError() throws { stand = nil }

    /// A command that says when another is in its place beside it.
    private let alone = "mkdir \"$T/in\" || echo overlap >> \"$T/log\"; sleep 0.02; rmdir \"$T/in\"; echo done >> \"$T/log\""

    private func lines(_ name: String) -> [String] { stand.text(name).split(separator: "\n").map(String.init) }

    // MARK: - The limit

    func testTwentyAtOnceGoOneByOne() throws {
        try stand.add("landing")
        let runs = try (0..<20).map { _ in try stand.run(alone, environment: ["SAQLUME_QUEUE_HELPER_PATIENCE": "0"]) }
        for run in runs { XCTAssertEqual(run.finish(50), 0, run.said) }
        XCTAssertEqual(lines("log"), Array(repeating: "done", count: 20))
    }

    func testAQueueOfTwoPlacesLetsInTwoAndNoThird() throws {
        try stand.add("stand", places: 2)
        let held = "echo in >> \"$T/log\"; while [ ! -e \"$T/go\" ]; do sleep 0.02; done"
        let runs = try (0..<3).map { _ in try stand.run(held, in: "stand") }
        XCTAssertTrue(stand.wait { lines("log").count == 2 })
        XCTAssertTrue(stand.wait { runs.contains { $0.said.contains("waiting for a place: taken by stand (pid ") } })
        XCTAssertEqual(lines("log").count, 2)
        FileManager.default.createFile(atPath: stand.file("go").path, contents: nil)
        for run in runs { XCTAssertEqual(run.finish(), 0, run.said) }
        XCTAssertEqual(lines("log").count, 3)
    }

    /// `kill -9` of the wrapper takes its lock and leaves its command, which
    /// goes on merging: its place is not free till it ends.
    func testAPlaceIsTakenWhileTheCommandOfAKilledWrapperRuns() throws {
        try stand.add("landing")
        let first = try stand.run("echo $$ > \"$T/pid\"; exec sleep 30")
        XCTAssertTrue(stand.wait { stand.files("landing").record(1)?.command != nil && !stand.text("pid").isEmpty })
        let command = try XCTUnwrap(Int32(stand.text("pid").trimmingCharacters(in: .newlines)))
        defer { kill(command, SIGKILL) }
        kill(first.process.processIdentifier, SIGKILL)
        first.process.waitUntilExit()

        let second = try stand.run("echo second >> \"$T/log\"")
        XCTAssertTrue(stand.wait { second.said.contains("taken by landing (pid ") })
        usleep(1_200_000)
        XCTAssertEqual(lines("log"), [])
        kill(command, SIGKILL)
        XCTAssertEqual(second.finish(), 0, second.said)
        XCTAssertEqual(lines("log"), ["second"])
    }

    /// What the owner allowed is the only thing that lets a command in: one
    /// waiting when the file changed is refused too, and the description back
    /// as it was needs no new word (task 616).
    func testAQueueChangedPastTheOwnerLetsNobodyIn() throws {
        try stand.add("landing")
        let holder = try stand.run("echo in >> \"$T/log\"; while [ ! -e \"$T/go\" ]; do sleep 0.02; done")
        XCTAssertTrue(stand.wait { lines("log").count == 1 })
        let waiter = try stand.run("echo waiter >> \"$T/log\"")
        XCTAssertTrue(stand.wait { waiter.said.contains("taken by landing (pid ") })
        try QueueFile.make(
            .queue(name: "landing", QueueFile.Queue(name: "landing", places: 9, purpose: "for the case")), in: stand.key)
        FileManager.default.createFile(atPath: stand.file("go").path, contents: nil)
        XCTAssertEqual(holder.finish(), 0, holder.said)
        XCTAssertEqual(waiter.finish(), 75, waiter.said)
        let late = try stand.run("echo late >> \"$T/log\"")
        XCTAssertEqual(late.finish(), 75, late.said)
        XCTAssertEqual(lines("log"), ["in"])

        try stand.add("landing")
        let back = try stand.run("echo back >> \"$T/log\"")
        XCTAssertEqual(back.finish(), 0, back.said)
        XCTAssertEqual(lines("log"), ["in", "back"])
    }

    /// A command with no way to the helper goes by the files alone: the
    /// owner's hold is one of them (the design of task 544, round 1, finding 1).
    func testAQueueTheOwnerHoldsLetsNobodyIn() async throws {
        try stand.add("landing")
        try await stand.hold("landing", true)
        let run = try stand.run("echo in >> \"$T/log\"")
        XCTAssertTrue(stand.wait { run.said.contains("waiting for a place: the owner holds the queue") }, run.said)
        usleep(1_200_000)
        XCTAssertEqual(lines("log"), [])
        XCTAssertNil(stand.files("landing").record(1)?.command)

        try await stand.hold("landing", false)
        XCTAssertEqual(run.finish(), 0, run.said)
        XCTAssertEqual(lines("log"), ["in"])
    }

    func testAKilledWaiterKeepsNobodyBack() throws {
        try stand.add("landing")
        let holder = try stand.run("while [ ! -e \"$T/go\" ]; do sleep 0.02; done")
        XCTAssertTrue(stand.wait { stand.files("landing").record(1)?.command != nil })
        let waiter = try stand.run("true")
        XCTAssertTrue(stand.wait { waiter.said.contains("waiting for a place") })
        kill(waiter.process.processIdentifier, SIGKILL)
        FileManager.default.createFile(atPath: stand.file("go").path, contents: nil)
        XCTAssertEqual(holder.finish(), 0)
        XCTAssertEqual(try stand.run("true").finish(), 0)
    }

    // MARK: - The command

    func testTheCodeIsTheCommands() throws {
        try stand.add("landing")
        XCTAssertEqual(try stand.run("exit 7").finish(), 7)
        XCTAssertEqual(try stand.run("kill -KILL $$").finish(), 128 + SIGKILL)
        XCTAssertEqual(try stand.run(arguments: ["--queue", "landing", "--", "no-such-command-of-saqlume"]).finish(), 127)
        XCTAssertEqual(stand.files("landing").probe([1]).free, [1])
    }

    /// The place of a project's queue is no place of a run: a check started in
    /// it queues for the machine as any (`scripts/check_queue.sh`).
    func testTheCommandIsNotToldOfAPlaceOfARun() throws {
        try stand.add("landing")
        XCTAssertEqual(try stand.run("env > \"$T/env\"").finish(), 0)
        XCTAssertTrue(lines("env").contains { $0.hasPrefix("\(QueueInside.variable)=") })
        func ofRuns(_ name: String) -> Bool { name.hasPrefix("SAQLUME_RUN_") || name == "CHECK_QUEUE_DIR" }
        let told = Set(lines("env").compactMap { $0.split(separator: "=").first.map(String.init) }.filter(ofRuns))
        XCTAssertEqual(told, Set(stand.environment.keys.filter(ofRuns)), "nothing but what the wrapper itself was given")
    }

    func testAProcessTheCommandLeftDoesNotKeepThePlace() throws {
        try stand.add("landing")
        XCTAssertEqual(try stand.run("sleep 20 >/dev/null 2>&1 & echo $! > \"$T/pid\"").finish(5), 0)
        defer { _ = Int32(stand.text("pid").trimmingCharacters(in: .newlines)).map { kill($0, SIGKILL) } }
        XCTAssertEqual(try stand.run("true").finish(5), 0)
    }

    func testTermReachesTheCommandAndFreesThePlace() throws {
        try stand.add("landing")
        let run = try stand.run("trap 'exit 9' TERM; echo up > \"$T/up\"; while :; do sleep 0.02; done")
        XCTAssertTrue(stand.wait { !stand.text("up").isEmpty })
        run.process.terminate()
        XCTAssertEqual(run.finish(), 9)
        XCTAssertEqual(stand.files("landing").probe([1]).free, [1])
    }

    // MARK: - Inside

    func testACommandInItsPlaceCallsAnotherInTheSameQueue() throws {
        try stand.add("landing")
        let run = try stand.run("\"$RUN\" --queue landing -- sh -c 'echo inner >> \"$T/log\"; exit 4'")
        XCTAssertEqual(run.finish(), 4, run.said)
        XCTAssertEqual(lines("log"), ["inner"])
    }

    func testTheCommandOfAKilledWrapperIsStillInItsPlace() throws {
        try stand.add("landing")
        let run = try stand.run(
            "while [ ! -e \"$T/go\" ]; do sleep 0.02; done; \"$RUN\" --queue landing -- true; echo $? > \"$T/code\"")
        XCTAssertTrue(stand.wait { stand.files("landing").record(1)?.command != nil })
        kill(run.process.processIdentifier, SIGKILL)
        run.process.waitUntilExit()
        FileManager.default.createFile(atPath: stand.file("go").path, contents: nil)
        XCTAssertTrue(stand.wait { !stand.text("code").isEmpty })
        XCTAssertEqual(stand.text("code"), "0\n")
    }

    /// A process that only inherited the place's token, its parent gone, is
    /// not inside it: it waits for the place, and goes once it is free.
    func testAProcessTheCommandLeftIsNotInItsPlace() throws {
        try stand.add("landing")
        let left = "(sh -c 'while [ $(ps -o ppid= -p $$) -ne 1 ]; do sleep 0.02; done; "
            + "\"$RUN\" --queue landing -- sh -c \"echo left >> \\\"$T/log\\\"\" 2> \"$T/left\"' &) ; "
        let run = try stand.run(left + "while [ ! -e \"$T/go\" ]; do sleep 0.02; done; echo first >> \"$T/log\"")
        XCTAssertTrue(stand.wait { !stand.text("left").isEmpty })
        usleep(300_000)
        XCTAssertEqual(lines("log"), [])
        FileManager.default.createFile(atPath: stand.file("go").path, contents: nil)
        XCTAssertEqual(run.finish(), 0)
        XCTAssertTrue(stand.wait { lines("log").count == 2 }, stand.text("left"))
        XCTAssertEqual(lines("log"), ["first", "left"])
    }

    func testInsideAnotherPlaceABusyOneIsRefusedWithNoHelperToTellACircle() throws {
        try stand.add("landing")
        try stand.add("stand")
        let holder = try stand.run("while [ ! -e \"$T/go\" ]; do sleep 0.02; done", in: "stand")
        XCTAssertTrue(stand.wait { stand.files("stand").record(1)?.command != nil })
        let run = try stand.run("\"$RUN\" --queue stand -- true")
        XCTAssertEqual(run.finish(), 75)
        XCTAssertTrue(run.said.contains("no helper to tell a wait from a circle"), run.said)
        FileManager.default.createFile(atPath: stand.file("go").path, contents: nil)
        XCTAssertEqual(holder.finish(), 0)
        XCTAssertEqual(try stand.run("\"$RUN\" --queue stand -- sh -c 'exit 3'").finish(), 3)
    }

    // MARK: - Refusals

    func testAQueueThatIsNotThereIsRefusedByNames() throws {
        let none = try stand.run("echo ran >> \"$T/log\"")
        XCTAssertEqual(none.finish(), 75)
        XCTAssertTrue(none.said.contains("refused: \(stand.key) has no queues"), none.said)
        try stand.add("stand")
        try stand.add("deploy")
        let other = try stand.run("echo ran >> \"$T/log\"")
        XCTAssertEqual(other.finish(), 75)
        XCTAssertTrue(other.said.contains("has no queue landing; its queues: deploy, stand"), other.said)
        XCTAssertEqual(lines("log"), [])
    }

    func testAPlaceThatCannotBeHadIsRefused() throws {
        try stand.add("landing")
        try Data().write(to: URL(fileURLWithPath: stand.placesRoot))
        let run = try stand.run("echo ran >> \"$T/log\"")
        XCTAssertEqual(run.finish(), 75)
        XCTAssertTrue(run.said.contains("is not a folder"), run.said)
        XCTAssertEqual(lines("log"), [])
    }

    func testAQueueRemovedUnderAWaiterRefusesIt() throws {
        try stand.add("landing")
        let holder = try stand.run("while [ ! -e \"$T/go\" ]; do sleep 0.02; done")
        XCTAssertTrue(stand.wait { stand.files("landing").record(1)?.command != nil })
        let waiter = try stand.run("true")
        XCTAssertTrue(stand.wait { waiter.said.contains("waiting for a place") })
        try stand.store.remove(project: stand.key, name: "landing")
        XCTAssertEqual(waiter.finish(), 75)
        FileManager.default.createFile(atPath: stand.file("go").path, contents: nil)
        XCTAssertEqual(holder.finish(), 0)
    }

    func testAWorktreeStandsInTheQueueOfItsProject() throws {
        try stand.add("landing")
        let own = stand.project.appendingPathComponent(".git/worktrees/copy")
        let copy = stand.file("copy")
        for folder in [own, copy] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try "../..\n".write(to: own.appendingPathComponent("commondir"), atomically: true, encoding: .utf8)
        try "gitdir: \(own.path)\n".write(to: copy.appendingPathComponent(".git"), atomically: true, encoding: .utf8)
        XCTAssertEqual(try stand.run("exit 5", at: copy).finish(), 5)
    }

    func testTheOptionGoesWithACommandAlone() {
        for arguments in [["--queue", "landing"], ["--queue", "Landing", "--", "true"], ["--queue", "a", "--class", "idle", "--", "true"]] {
            XCTAssertThrowsError(try LoadRunOptions.parse(arguments), "\(arguments)")
        }
        XCTAssertEqual(try LoadRunOptions.parse(["--queue", "a", "--", "true"]).queue, "a")
    }

    func testWhatACommandWaitsForIsSaidOfAQueueAlone() throws {
        XCTAssertNil(try LoadRunOptions.parse(["--queue", "a", "--", "true"]).waits)
        for waits in [LoadRunOptions.Waits.owner, .none] {
            for queue in ["a", "@main"] {
                XCTAssertEqual(
                    try LoadRunOptions.parse(["--queue", queue, "--waits", waits.rawValue, "--", "true"]).waits, waits)
            }
        }
        for arguments in [
            ["--waits", "none", "--", "true"], ["--land", "fix", "--waits", "none"], ["--queue", "a", "--waits"],
            ["--queue", "a", "--waits", "me", "--", "true"],
        ] { XCTAssertThrowsError(try LoadRunOptions.parse(arguments), "\(arguments)") }
        XCTAssertTrue(LoadRunOptions.usage.contains("--waits owner|none"), "the scripts tell a new wrapper by it")
    }
}
