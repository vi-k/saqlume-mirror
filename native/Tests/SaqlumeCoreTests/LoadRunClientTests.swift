#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import XCTest
#if canImport(os)
import os
#endif
@testable import SaqlumeCore

/// `saqlume-run` against a helper double on a real socket, with place files
/// in a folder of the case's own and a real `flock` on them (task 148,
/// «Обёртка» and «Сбои»). Most cases run the client in this process with
/// every wait made short; what only a process of its own can show — its
/// death by `kill -9`, the signals it passes on, a holder's owner and USR1
/// — runs the built `saqlume-run`.
final class LoadRunClientTests: XCTestCase {
    private var root: URL!
    private var helper: LoadRunHelperDouble!
    private var places: URL { root.appendingPathComponent("places") }
    private var temporary: URL { root.appendingPathComponent("tmp") }
    /// The command's own files: what it saw, and the marks it is moved by.
    private var work: URL { root.appendingPathComponent("work") }

    static let token = "0123456789abcdef0123456789abcdef"
    static let share: JSONValue = .object(["cpus": .number(7), "memory_mb": .number(16_384)])

    override func setUpWithError() throws {
        // Short: the socket's path has to fit `sun_path`, under the home the
        // built wrapper is given as well.
        root = URL(fileURLWithPath: "/tmp/lr-\(UUID().uuidString.prefix(8))", isDirectory: true)
        for folder in [root!, places, temporary, work, socketFolder] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        helper = try LoadRunHelperDouble(socketPath: socketFolder.appendingPathComponent("helper.sock").path)
    }

    override func tearDownWithError() throws {
        helper?.shutdown()
        helper = nil
        try? FileManager.default.removeItem(at: root)
    }

    /// Where the built wrapper finds the socket under `CFFIXED_USER_HOME`.
    private var socketFolder: URL {
        testSocketFolder(in: root)
    }

    // MARK: - A run with a place

    /// The command is found by `PATH`, starts only once the desk counted the
    /// lock, and runs with its place in its environment and a queue folder of
    /// its own, which goes with the run.
    func testACommandRunsInItsPlaceOnceTheLockIsCounted() throws {
        let started = work.appendingPathComponent("started")
        let startedEarly = Flag()
        helper.reply { request in
            switch request.type {
            case "take_load_place": return .payload(Self.granted(place: 1))
            case "load_place_locked":
                if FileManager.default.fileExists(atPath: started.path) { startedEarly.set() }
                return .payload(["counted": .bool(true)])
            default: return .silence
            }
        }

        let run = start(["--label", "unit", "--", "sh", "-c", "touch '\(started.path)'; \(dumpEnvironment); exit 0"])

        XCTAssertEqual(run.finish(), 0)
        XCTAssertFalse(startedEarly.isSet, "the command started before the lock was counted")
        let seen = try environment()
        XCTAssertEqual(seen["SAQLUME_RUN_STATE"], "held")
        XCTAssertNil(seen["SAQLUME_RUN_WHY"], "a run with a place went at once for no reason")
        XCTAssertEqual(seen["SAQLUME_RUN_PLACE"], Self.token)
        XCTAssertEqual(seen["SAQLUME_RUN_CPUS"], "7")
        XCTAssertEqual(seen["SAQLUME_RUN_MEMORY_MB"], "16384")
        let queue = temporary.appendingPathComponent("saqlume-run-\(getuid())/\(Self.token)").path
        XCTAssertEqual(seen["CHECK_QUEUE_DIR"], queue)
        XCTAssertEqual(try String(contentsOf: work.appendingPathComponent("queue"), encoding: .utf8), "empty\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: queue), "the run's queue folder outlived it")

        let take = try XCTUnwrap(helper.requests("take_load_place").first)
        XCTAssertEqual(take.payload["label"], .string("unit"))
        XCTAssertEqual(take.payload["command"]?.arrayValue?.prefix(2), [.string("sh"), .string("-c")])
        XCTAssertEqual(take.payload["cwd"], .string(FileManager.default.currentDirectoryPath))
        XCTAssertNil(take.payload["since"])
        XCTAssertNil(take.payload["holding"])
        XCTAssertNoThrow(try HelperRouteRequest.decode(kind: .takeLoadPlace, payload: take.payload), "the helper's reading")
        XCTAssertEqual(helper.requests("load_place_locked").first?.payload["token"], .string(Self.token))
        let label = try String(contentsOf: places.appendingPathComponent("1"), encoding: .utf8)
        XCTAssertTrue(label.hasPrefix("unit (pid \(getpid()), since "), label)
        XCTAssertTrue(run.lines.contains { $0.hasPrefix("saqlume-run: place 1 of 2 after 0m0") }, "\(run.lines)")
    }

    /// The wrapper's code is the command's, and `128 + n` for a command a
    /// signal ended, as a shell gives it.
    func testTheCodeIsTheCommandsAndASignalsIsAHundredAndTwentyEightAndIt() {
        helper.shutdown()
        XCTAssertEqual(start(["--", "sh", "-c", "exit 7"]).finish(), 7)
        XCTAssertEqual(start(["--", "sh", "-c", "kill -KILL $$"]).finish(), 128 + SIGKILL)
        XCTAssertEqual(start(["--", "no-such-command-of-saqlume"]).finish(), 127)
    }

    // MARK: - Going without the queue

    /// No helper: the command runs at once, says so, and goes the file
    /// queue's way: the queue folder it was given is left as it was.
    func testWithoutAHelperTheCommandRunsAtOnceInTheFileQueue() throws {
        helper.shutdown()

        let run = start(["--", "sh", "-c", dumpEnvironment], environment: ["CHECK_QUEUE_DIR": "/given"])

        XCTAssertEqual(run.finish(), 0)
        let seen = try environment()
        XCTAssertEqual(seen["SAQLUME_RUN_STATE"], "unqueued")
        XCTAssertEqual(seen["SAQLUME_RUN_WHY"], "no_answer")
        XCTAssertEqual(seen["CHECK_QUEUE_DIR"], "/given")
        XCTAssertNil(seen["SAQLUME_RUN_PLACE"])
        XCTAssertNil(seen["SAQLUME_RUN_CPUS"])
        XCTAssertTrue(run.lines.contains { $0.contains("not queued (no helper at") }, "\(run.lines)")
    }

    /// A helper older than the desk has no route for it, and one of another
    /// protocol refuses the envelope: the run goes at once all the same.
    func testAnOlderHelperLetsTheRunGoAtOnce() throws {
        for code in ["unknown_request", "incompatible_protocol"] {
            helper.reply { _ in .error(code) }

            let run = start(["--", "sh", "-c", dumpEnvironment])

            XCTAssertEqual(run.finish(), 0, code)
            XCTAssertEqual(try environment()["SAQLUME_RUN_STATE"], "unqueued", code)
            XCTAssertTrue(run.lines.contains { $0.contains("not queued (\(code))") }, "\(run.lines)")
        }
    }

    /// A helper that does not answer in time is no helper.
    func testAHelperThatDoesNotAnswerIsNoHelper() throws {
        helper.reply { _ in .silence }

        let run = start(["--", "sh", "-c", dumpEnvironment], patience: 0.3)

        XCTAssertEqual(run.finish(), 0)
        XCTAssertEqual(try environment()["SAQLUME_RUN_STATE"], "unqueued")
        XCTAssertEqual(try environment()["SAQLUME_RUN_WHY"], "no_answer")
    }

    /// Not a session of the window: the command runs at once, outside.
    func testARunOutsideTheWindowGoesAtOnce() throws {
        helper.reply { _ in .payload(["outcome": .string("outside"), "reason": .string("not_own")]) }

        let run = start(["--", "sh", "-c", dumpEnvironment])

        XCTAssertEqual(run.finish(), 0)
        let seen = try environment()
        XCTAssertEqual(seen["SAQLUME_RUN_STATE"], "outside")
        XCTAssertNil(seen["CHECK_QUEUE_DIR"])
        XCTAssertTrue(run.lines.contains("saqlume-run: outside the queue (not_own): running at once"), "\(run.lines)")
    }

    /// A helper still starting, or not yet knowing the session, is asked
    /// again; one that stays so lets the run go.
    func testAHelperStillStartingIsAskedAgain() throws {
        let asked = Counter()
        helper.reply { request in
            guard request.type == "take_load_place" else { return .payload(["counted": .bool(true)]) }
            return asked.next() < 2 ? .error("runtime_stage_unavailable") : .payload(Self.granted(place: 1))
        }

        XCTAssertEqual(start(["--", "sh", "-c", dumpEnvironment]).finish(), 0)
        XCTAssertEqual(helper.requests("take_load_place").count, 3)
        XCTAssertEqual(try environment()["SAQLUME_RUN_STATE"], "held")

        helper.reply { _ in .error("runtime_stage_unavailable") }
        let run = start(["--", "sh", "-c", dumpEnvironment])
        XCTAssertEqual(run.finish(), 0)
        XCTAssertEqual(try environment()["SAQLUME_RUN_STATE"], "unqueued")
        XCTAssertGreaterThan(helper.requests("take_load_place").count, 5)
        XCTAssertTrue(run.lines.contains { $0.contains("still starting") }, "\(run.lines)")
    }

    // MARK: - Waiting

    /// A waiter says where it stands and who holds the places, again while
    /// it waits, and runs once the desk grants it a place and counts the lock.
    func testAWaiterRunsOnceGranted() throws {
        let started = work.appendingPathComponent("started")
        helper.reply { request in
            switch request.type {
            case "take_load_place": return .payload(Self.queued(position: 2))
            case "load_place_locked": return .payload(["counted": .bool(true)])
            default: return .silence
            }
        }

        let run = start(["--", "sh", "-c", "touch '\(started.path)'"])

        XCTAssertTrue(helper.wait { run.lines.contains { $0.contains("still waiting for a place, 0 min") } })
        XCTAssertTrue(run.lines.contains(
            "saqlume-run: waiting for a place: taken by check.sh (session total review), swift test; 2nd in the queue"),
            "\(run.lines)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: started.path), "a waiter ran its command")
        helper.send(event: Self.granted(place: 2), to: 0)

        XCTAssertEqual(run.finish(), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: started.path))
        XCTAssertEqual(helper.requests.map(\.type), ["take_load_place", "load_place_locked"])
    }

    func testARunBeyondTheUsualNumberSaysSo() {
        helper.reply { request in
            request.type == "take_load_place" ? .payload(Self.granted(place: 3)) : .payload(["counted": .bool(true)])
        }
        let run = start(["--", "true"])
        XCTAssertEqual(run.finish(), 0)
        XCTAssertTrue(
            run.lines.contains { $0.contains("place 3, beyond the usual 2: the computer is free; after ") }, "\(run.lines)")
    }

    /// A file somebody outside the desk locked in the gap is reported
    /// missed, and the next grant is taken.
    func testAFileTakenInTheGapIsReportedMissed() throws {
        let outsider = open(places.appendingPathComponent("1").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        XCTAssertEqual(flock(outsider, LOCK_EX | LOCK_NB), 0)
        defer { close(outsider) }
        helper.reply { request in
            switch request.type {
            case "take_load_place": return .payload(Self.granted(place: 1))
            case "load_place_locked": return .payload(["counted": .bool(true)])
            default: return .payload(["counted": .bool(true)])
            }
        }

        let run = start(["--", "sh", "-c", dumpEnvironment])

        XCTAssertTrue(helper.wait { !self.helper.requests("load_place_missed").isEmpty })
        XCTAssertEqual(helper.requests("load_place_missed").first?.payload["token"], .string(Self.token))
        XCTAssertTrue(helper.requests("load_place_locked").isEmpty)
        helper.send(event: Self.granted(place: 2), to: 0)
        XCTAssertEqual(run.finish(), 0)
        XCTAssertEqual(try environment()["SAQLUME_RUN_STATE"], "held")
        XCTAssertTrue(try String(contentsOf: places.appendingPathComponent("2"), encoding: .utf8).contains("(pid "))
    }

    /// A waiter whose helper went away comes back with the moment it first
    /// stood in the queue, and is not asked for its session again.
    func testAWaiterThatLostItsHelperAsksAgainWithItsSince() throws {
        helper.reply { request in
            switch (request.type, request.connection) {
            case ("take_load_place", 0): return .payload(Self.queued(position: 1))
            case ("take_load_place", _): return .payload(Self.granted(place: 1))
            default: return .payload(["counted": .bool(true)])
            }
        }
        let before = Date()

        let run = start(["--", "sh", "-c", dumpEnvironment])
        XCTAssertTrue(helper.wait { run.lines.contains { $0.contains("waiting for a place") } })
        helper.close(connection: 0)

        XCTAssertEqual(run.finish(), 0)
        let takes = helper.requests("take_load_place")
        XCTAssertEqual(takes.count, 2)
        XCTAssertNil(takes[0].payload["since"])
        guard case let .string(since)? = takes[1].payload["since"], let moment = ProtocolCodec.moment(from: since) else {
            return XCTFail("no since: \(takes[1].payload)")
        }
        XCTAssertEqual(moment.timeIntervalSince(before), 0, accuracy: 2)
        XCTAssertNil(takes[1].payload["holding"])
        XCTAssertEqual(try environment()["SAQLUME_RUN_STATE"], "held")
    }

    /// A helper that hung with the connection open: it answered the request
    /// and then nothing. A waiter asks it now and then, and goes without the
    /// queue when neither it nor a new connection answers (task 498).
    func testAWaiterWhoseHelperHungRunsWithoutTheQueue() throws {
        let answered = OSAllocatedUnfairLock(initialState: false)
        helper.reply { request in
            let first = answered.withLock { said in
                defer { said = true }
                return !said
            }
            return first && request.type == "take_load_place" ? .payload(Self.queued(position: 1)) : .silence
        }

        let run = start(["--", "sh", "-c", dumpEnvironment], patience: 1, checkEvery: 0.2)

        XCTAssertEqual(run.finish(), 0)
        XCTAssertEqual(try environment()["SAQLUME_RUN_STATE"], "unqueued")
        XCTAssertTrue(run.lines.contains { $0.contains("not queued (lost the helper)") }, "\(run.lines)")
    }

    /// An honest queue is waited in for as long as it takes: a helper that
    /// answers is never left, an older one's refusal being an answer too.
    func testAWaiterStaysWithAHelperThatAnswers() throws {
        let refuses = OSAllocatedUnfairLock(initialState: false)
        helper.reply { request in
            if request.type == "take_load_place" { return .payload(Self.queued(position: 1)) }
            if request.payload["token"] == .string(Self.token) { return .payload(["counted": .bool(true)]) }
            return refuses.withLock { said in
                defer { said.toggle() }
                return said ? .error("unknown_request") : .payload(["counted": .bool(false)])
            }
        }

        let run = start(["--", "sh", "-c", dumpEnvironment], checkEvery: 0.05)
        XCTAssertTrue(helper.wait { self.helper.requests.count > 12 })
        XCTAssertEqual(helper.requests("take_load_place").count, 1, "it asked for its place again")
        XCTAssertFalse(FileManager.default.fileExists(atPath: work.appendingPathComponent("environment").path))
        helper.send(event: Self.granted(place: 1), to: 0)

        XCTAssertEqual(run.finish(), 0)
        XCTAssertEqual(try environment()["SAQLUME_RUN_STATE"], "held")
    }

    /// A paused run has only the helper to let it go on: one that hung is
    /// left as one that went away is, and the run goes on by itself.
    func testAPausedRunWhoseHelperHungGoesOn() throws {
        takesAndCounts()
        let run = start(counting, patience: 1, checkEvery: 0.2)
        let pid = try commandPID()
        kill(pid, SIGSTOP)
        helper.send(event: Self.pause("owner"), to: 0)
        XCTAssertTrue(helper.wait { helper.requests("load_place_paused").count == 1 })
        helper.hang()

        XCTAssertTrue(helper.wait(15) { run.lines.contains { $0.contains("went on") } }, "\(run.lines)")
        XCTAssertTrue(moves(within: 10))
        endCounting()
        XCTAssertEqual(run.finish(), 0)
    }

    /// A helper lost for good while waiting: the run goes without the queue.
    func testAWaiterWhoseHelperStaysGoneRunsWithoutTheQueue() throws {
        helper.reply { request in
            request.type == "take_load_place" && request.connection == 0 ? .payload(Self.queued(position: 1)) : .close
        }

        let run = start(["--", "sh", "-c", dumpEnvironment])
        XCTAssertTrue(helper.wait { run.lines.contains { $0.contains("waiting for a place") } })
        helper.close(connection: 0)

        XCTAssertEqual(run.finish(), 0)
        XCTAssertEqual(try environment()["SAQLUME_RUN_STATE"], "unqueued")
        XCTAssertGreaterThan(helper.requests("take_load_place").count, 2)
    }

    // MARK: - While the command runs

    /// The connection breaks while the command runs: the lock stays, the
    /// command goes on, and the wrapper finds the helper again holding its
    /// place under its token.
    func testARunThatLostItsHelperComesBackHoldingItsPlace() throws {
        let started = work.appendingPathComponent("started")
        let go = work.appendingPathComponent("go")
        helper.reply { request in
            switch (request.type, request.connection) {
            case ("take_load_place", 0): return .payload(Self.granted(place: 1))
            case ("take_load_place", _):
                return .payload(Self.granted(place: 1, outcome: "holding", token: "fedcba9876543210fedcba9876543210"))
            default: return .payload(["counted": .bool(true)])
            }
        }

        let before = Date()
        let run = start(["--", "sh", "-c", "touch '\(started.path)'; while [ ! -f '\(go.path)' ]; do sleep 0.05; done"])
        XCTAssertTrue(helper.wait { FileManager.default.fileExists(atPath: started.path) })
        let locked = Date()
        usleep(200_000)
        helper.close(connection: 0)
        XCTAssertTrue(helper.wait { self.helper.requests("take_load_place").count == 2 })

        let take = helper.requests("take_load_place")[1]
        XCTAssertTrue(isLocked(place: 1), "the lock went with the connection")
        FileManager.default.createFile(atPath: go.path, contents: nil)
        XCTAssertEqual(run.finish(), 0)
        XCTAssertTrue(isLetGo(place: 1))
        let held = try Self.holding(take)
        XCTAssertEqual(held.place, 1)
        XCTAssertEqual(held.token, Self.token)
        XCTAssertEqual(held.share, LoadShare(cpus: 7, memoryMB: 16_384))
        let since = try XCTUnwrap(held.heldSince, "the wrapper does not say when it took the place")
        XCTAssertGreaterThanOrEqual(since.timeIntervalSince(before), -0.01)
        XCTAssertLessThanOrEqual(since.timeIntervalSince(locked), 0.01, "the time it came back, not the lock's")
        XCTAssertNotNil(take.payload["since"])
        guard case let .takeLoadPlace(read) = try HelperRouteRequest.decode(kind: .takeLoadPlace, payload: take.payload)
        else { return XCTFail("not a take") }
        XCTAssertNotNil(read.since)
    }

    /// The connection breaks after the file is locked and before the lock is
    /// counted: the wrapper keeps the lock and comes back holding the place,
    /// not as a waiter.
    func testALockNotYetCountedComesBackHolding() throws {
        helper.reply { request in
            switch (request.type, request.connection) {
            case ("take_load_place", 0): return .payload(Self.granted(place: 1))
            case ("load_place_locked", _): return .close
            case ("take_load_place", _): return .payload(Self.granted(place: 1, outcome: "holding"))
            default: return .silence
            }
        }

        let run = start(["--", "sh", "-c", dumpEnvironment])

        XCTAssertEqual(run.finish(), 0)
        let takes = helper.requests("take_load_place")
        XCTAssertEqual(takes.count, 2)
        let held = try Self.holding(takes[1])
        XCTAssertEqual(held.place, 1)
        XCTAssertEqual(held.token, Self.token)
        XCTAssertNotNil(held.heldSince, "the lock was taken, counted or not")
        XCTAssertEqual(try environment()["SAQLUME_RUN_STATE"], "held")
    }

    /// The owner's stop comes before the TERM the helper sends; a command
    /// that ends with 0 on it ends the run as stopped all the same (к2.5).
    func testAStopBeforeTheCommandsEndEndsTheRunStopped() throws {
        let pidFile = work.appendingPathComponent("pid")
        helper.reply { request in
            request.type == "take_load_place" ? .payload(Self.granted(place: 1)) : .payload(["counted": .bool(true)])
        }

        let run = start([
            "--", "sh", "-c",
            "trap 'exit 0' TERM; echo $$ > '\(pidFile.path)'; while :; do sleep 0.05; done",
        ])
        XCTAssertTrue(helper.wait { (try? String(contentsOf: pidFile, encoding: .utf8))?.hasSuffix("\n") == true })
        let pid = try XCTUnwrap(Int32(String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .newlines)))
        // As the helper does it: the line written, then the signal.
        helper.send(event: ["outcome": .string("stop"), "by": .string("owner"), "kill": .bool(false)], to: 0)
        kill(pid, SIGTERM)

        XCTAssertEqual(run.finish(), LoadRunClient.stoppedCode)
        XCTAssertTrue(run.lines.contains("saqlume-run: stopped by the owner"), "\(run.lines)")
    }

    /// A stop that is not the owner's says why in the wrapper's log (task
    /// 152): a run of the idle class giving its place up, the owner back, the
    /// Mac on battery or hot; a reason this wrapper does not know is the
    /// helper's, never the owner's. The code is 143 for each.
    func testAStopSaysWhyItCameAndAnUnknownReasonIsTheHelpers() throws {
        let words: [(String, String)] = [
            ("yield", "saqlume-run: stopped to make room for a run that cannot wait"),
            ("owner_back", "saqlume-run: stopped: the owner is back"),
            ("on_battery", "saqlume-run: stopped: \(HostWords.current.theMachine) is on battery"),
            ("hot", "saqlume-run: stopped: \(HostWords.current.theMachine) is too hot"),
            ("later", "saqlume-run: stopped by the helper"),
        ]
        for (by, line) in words {
            let pidFile = work.appendingPathComponent("pid-\(by)")
            helper.reply { request in
                request.type == "take_load_place" ? .payload(Self.granted(place: 1)) : .payload(["counted": .bool(true)])
            }
            let run = start([
                "--", "sh", "-c",
                "trap 'exit 0' TERM; echo $$ > '\(pidFile.path)'; while :; do sleep 0.05; done",
            ])
            XCTAssertTrue(helper.wait { (try? String(contentsOf: pidFile, encoding: .utf8))?.hasSuffix("\n") == true })
            let pid = try XCTUnwrap(Int32(String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .newlines)))
            helper.send(event: ["outcome": .string("stop"), "by": .string(by), "kill": .bool(false)], to: 0)
            kill(pid, SIGTERM)

            XCTAssertEqual(run.finish(), LoadRunClient.stoppedCode, by)
            XCTAssertTrue(run.lines.contains(line), "\(by): \(run.lines)")
            XCTAssertFalse(run.lines.contains("saqlume-run: stopped by the owner"), by)
            helper.shutdown()
            helper = try LoadRunHelperDouble(socketPath: socketFolder.appendingPathComponent("helper.sock").path)
        }
    }

    // MARK: - A run stands (task 152)

    private static func pause(_ by: String, silent: Bool = false, token: String? = nil) -> [String: JSONValue] {
        var payload: [String: JSONValue] = [
            "outcome": .string("pause"), "by": .string(by), "silent": .bool(silent),
        ]
        payload["token"] = token.map(JSONValue.string)
        return payload
    }

    /// A command that counts on, one line a step, till its `stop` file is
    /// there, or the case's folder is gone: left by a case that failed, it
    /// would hold the suite's output open for good.
    private var counting: [String] {
        let steps = work.appendingPathComponent("steps").path
        let stop = work.appendingPathComponent("stop").path
        return [
            "--", "sh", "-c",
            "echo $$ > '\(work.path)/pid'; while [ -d '\(work.path)' ] && [ ! -e '\(stop)' ]; do "
                + "echo x >> '\(steps)'; sleep 0.02; done",
        ]
    }

    private func commandPID() throws -> Int32 {
        let file = work.appendingPathComponent("pid")
        // A busy machine started the command later than in the usual 5 s.
        XCTAssertTrue(helper.wait(15) { (try? String(contentsOf: file, encoding: .utf8))?.hasSuffix("\n") == true })
        return try XCTUnwrap(Int32(String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .newlines)))
    }

    /// The step's pid, once it runs its own program: a TERM that reaches it
    /// while it is still the shell's copy, with the shell's trap, is lost.
    private func stepPID(_ file: URL) throws -> Int32 {
        let child = try XCTUnwrap(Int32(String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .newlines)))
        let system = SystemServices.libprocSystem()
        XCTAssertTrue(
            helper.wait(15) { (try? system.processMetadata(pid: child))?.basename == "sleep" },
            "its step never started")
        return child
    }

    private var steps: Int {
        ((try? String(contentsOf: work.appendingPathComponent("steps"), encoding: .utf8)) ?? "").count
    }

    private func moves(within seconds: Double = 2) -> Bool {
        let before = steps
        return helper.wait(seconds) { steps > before + 1 }
    }

    private func endCounting() { FileManager.default.createFile(atPath: work.appendingPathComponent("stop").path, contents: nil) }

    /// What a wrapper that came back says of its place, as the helper reads it.
    private static func holding(_ take: LoadRunHelperDouble.Request) throws -> LoadTake.Holding {
        guard case let .takeLoadPlace(read) = try HelperRouteRequest.decode(kind: .takeLoadPlace, payload: take.payload)
        else { throw POSIXError(.EINVAL) }
        return try XCTUnwrap(read.holding, "\(take.payload)")
    }

    private func takesAndCounts() {
        helper.reply { request in
            request.type == "take_load_place" ? .payload(Self.granted(place: 1)) : .payload(["counted": .bool(true)])
        }
    }

    /// There and back: the lock goes and the desk is told; the second place
    /// given is locked and counted, and its tree is the helper's to wake.
    func testAPausedRunLetsItsLockGoAndTakesAnotherPlace() throws {
        takesAndCounts()
        let run = start(counting)
        let pid = try commandPID()
        XCTAssertEqual(helper.requests("take_load_place").first?.payload["pauses"], .bool(true))
        kill(pid, SIGSTOP)
        helper.send(event: Self.pause("owner"), to: 0)

        XCTAssertTrue(helper.wait { helper.requests("load_place_paused").count == 1 })
        XCTAssertEqual(helper.requests("load_place_paused").first?.payload, ["token": .string(Self.token)])
        XCTAssertTrue(isLetGo(place: 1))
        helper.send(event: Self.pause("yield"), to: 0)
        helper.send(event: Self.granted(place: 2), to: 0)
        XCTAssertTrue(helper.wait { helper.requests("load_place_locked").count == 2 })
        XCTAssertTrue(isLocked(place: 2))
        XCTAssertFalse(moves(), "the wrapper woke what the helper is to wake")
        kill(pid, SIGCONT)
        XCTAssertTrue(moves(within: 10))
        endCounting()

        XCTAssertEqual(run.finish(), 0)
        XCTAssertEqual(Array(run.lines.all.dropFirst()), [
            "saqlume-run: paused by the owner", "saqlume-run: may go on, waiting for a place",
            "saqlume-run: went on after 0m00s",
        ], "\(run.lines)")
        XCTAssertEqual(helper.requests("load_place_paused").count, 1, "its lock went once")
    }

    /// A run that stood is held since it took its second place, as the desk
    /// counts it (task 461).
    func testARunBackAfterAPauseSaysWhenItTookItsLastPlace() throws {
        takesAndCounts()
        let run = start(counting)
        let pid = try commandPID()
        kill(pid, SIGSTOP)
        helper.send(event: Self.pause("owner"), to: 0)
        XCTAssertTrue(helper.wait { helper.requests("load_place_paused").count == 1 })
        usleep(200_000)
        let between = Date()
        helper.send(event: Self.granted(place: 2), to: 0)
        XCTAssertTrue(helper.wait { helper.requests("load_place_locked").count == 2 })
        kill(pid, SIGCONT)
        XCTAssertTrue(helper.wait { run.lines.contains { $0.contains("went on") } })
        helper.reply { request in
            request.type == "take_load_place"
                ? .payload(Self.granted(place: 2, outcome: "holding")) : .payload(["counted": .bool(true)])
        }
        helper.close(connection: 0)
        XCTAssertTrue(helper.wait { helper.requests("take_load_place").count == 2 })

        endCounting()
        XCTAssertEqual(run.finish(), 0)
        let held = try Self.holding(XCTUnwrap(helper.requests("take_load_place").last))
        XCTAssertEqual(held.place, 2)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(held.heldSince).timeIntervalSince(between), -0.01)
    }

    /// The desk did not count the pause: to it the run held its place all
    /// along, and so the wrapper says.
    func testARunThatTookItsPlaceBackKeepsItsTime() throws {
        helper.reply { request in
            switch request.type {
            case "take_load_place": return .payload(Self.granted(place: 1))
            case "load_place_paused": return .payload(["counted": .bool(false)])
            default: return .payload(["counted": .bool(true)])
            }
        }
        let run = start(counting)
        _ = try commandPID()
        let locked = Date()
        usleep(200_000)
        helper.send(event: Self.pause("owner"), to: 0)
        XCTAssertTrue(helper.wait { run.lines.contains { $0.contains("went on") } })
        XCTAssertTrue(isLocked(place: 1))
        helper.reply { request in
            request.type == "take_load_place"
                ? .payload(Self.granted(place: 1, outcome: "holding")) : .payload(["counted": .bool(true)])
        }
        helper.close(connection: 0)
        XCTAssertTrue(helper.wait { helper.requests("take_load_place").count == 2 })

        endCounting()
        XCTAssertEqual(run.finish(), 0)
        let held = try Self.holding(XCTUnwrap(helper.requests("take_load_place").last))
        XCTAssertLessThanOrEqual(try XCTUnwrap(held.heldSince).timeIntervalSince(locked), 0.01)
    }

    /// A pause told before the lock was said to be counted is not lost, and
    /// a stop told then keeps the command from starting.
    func testWhatComesBeforeTheLockIsCountedIsHeard() throws {
        let double = helper!
        helper.reply { request in
            switch request.type {
            case "take_load_place": return .payload(Self.granted(place: 1))
            case "load_place_locked":
                double.send(event: Self.pause("hot"), to: 0)
                return .payload(["counted": .bool(true)])
            default: return .payload(["counted": .bool(true)])
            }
        }
        let run = start(counting)
        XCTAssertTrue(helper.wait { helper.requests("load_place_paused").count == 1 })
        XCTAssertTrue(isLetGo(place: 1))
        endCounting()
        XCTAssertEqual(run.finish(), 0)
        XCTAssertTrue(run.lines.contains("saqlume-run: paused: \(HostWords.current.theMachine) is too hot"), "\(run.lines)")
    }

    /// A paused run whose helper went quiet comes back parked and stands on:
    /// the double tells it so, as the real desk does, even where the case
    /// grants every take (task 418: a grant there locked the file again).
    func testAPausedRunThatComesBackParkedStandsOnItsLockLetGo() throws {
        takesAndCounts()
        let run = start(counting)
        kill(try commandPID(), SIGSTOP)
        helper.send(event: Self.pause("owner"), to: 0)
        XCTAssertTrue(helper.wait { helper.requests("load_place_paused").count == 1 })
        helper.close(connection: 0)

        XCTAssertTrue(helper.wait { helper.requests("take_load_place").count == 2 })
        XCTAssertNotNil(helper.requests("take_load_place").last?.payload["parked"])
        XCTAssertFalse(helper.wait(0.5) { self.isLocked(place: 1) }, "the run took back the place it let go")
        XCTAssertFalse(run.lines.contains { $0.contains("went on") }, "\(run.lines)")
        helper.send(event: Self.granted(place: 1), to: 1)
        XCTAssertTrue(helper.wait { helper.requests("load_place_locked").count == 2 })
        kill(try commandPID(), SIGCONT)
        endCounting()
        XCTAssertEqual(run.finish(), 0)
    }

    /// The helper's thread stood past the wrapper's patience, as under load:
    /// the run came back parked on a connection of its own, and what the
    /// case tells it still reaches it (task 418, review: the grant went to
    /// the connection it had left and was lost).
    func testWhatIsToldToARunThatCameBackReachesIt() throws {
        helper.reply { request in
            switch request.type {
            case "take_load_place": return .payload(Self.granted(place: 1))
            case "load_place_paused": return .silence
            default: return .payload(["counted": .bool(true)])
            }
        }
        let run = start(counting)
        let pid = try commandPID()
        kill(pid, SIGSTOP)
        helper.send(event: Self.pause("owner"), to: 0)
        XCTAssertTrue(helper.wait { helper.requests("take_load_place").count == 2 })
        XCTAssertNotNil(helper.requests("take_load_place").last?.payload["parked"])
        helper.send(event: Self.pause("yield"), to: 0)
        helper.send(event: Self.granted(place: 2), to: 0)
        XCTAssertTrue(helper.wait { helper.requests("load_place_locked").count == 2 }, "\(run.lines)")
        XCTAssertTrue(isLocked(place: 2))
        kill(pid, SIGCONT)
        endCounting()
        XCTAssertEqual(run.finish(), 0)
    }

    /// A periodic command's pause is silent, and a run of one that comes back
    /// parked is told so again: the wrapper keeps from waking it once the
    /// helper is gone (task 418, review).
    func testARoutineCommandThatCameBackParkedStaysSilent() throws {
        takesAndCounts()
        let run = start(counting)
        let pid = try commandPID()
        kill(pid, SIGSTOP)
        helper.send(event: Self.pause("hot", silent: true), to: 0)
        XCTAssertTrue(helper.wait { helper.requests("load_place_paused").count == 1 })
        helper.close(connection: 0)
        XCTAssertTrue(helper.wait { helper.requests("take_load_place").count == 2 })
        // The answer to that take is read before the helper goes.
        Thread.sleep(forTimeInterval: 0.3)
        helper.shutdown()
        XCTAssertFalse(moves())
        XCTAssertEqual(run.lines.all.count, 1, "\(run.lines)")
        kill(pid, SIGKILL)
        XCTAssertEqual(run.finish(), 128 + SIGKILL)
    }

    func testAWaiterToldToStopNeverStartsItsCommand() throws {
        let started = work.appendingPathComponent("started")
        helper.reply { _ in .payload(Self.queued(position: 1)) }
        let run = start(["--", "touch", started.path])
        XCTAssertTrue(helper.wait { run.lines.contains { $0.contains("waiting for a place") } })
        helper.send(event: ["outcome": .string("stop"), "by": .string("owner"), "kill": .bool(false)], to: 0)
        XCTAssertEqual(run.finish(), LoadRunClient.stoppedCode)
        XCTAssertFalse(FileManager.default.fileExists(atPath: started.path))
    }

    /// The helper restarts under a run that stands: it comes back with the
    /// last reason it heard, its token kept.
    func testAStandingRunComesBackParked() throws {
        takesAndCounts()
        let run = start(counting)
        kill(try commandPID(), SIGSTOP)
        helper.send(event: Self.pause("hot"), to: 0)
        helper.send(event: Self.pause("owner"), to: 0)
        XCTAssertTrue(helper.wait { run.lines.contains("saqlume-run: paused by the owner") })
        helper.reply { request in
            request.type == "take_load_place"
                ? .payload(Self.pause("owner", token: Self.token)) : .payload(["counted": .bool(true)])
        }
        helper.close(connection: 0)

        XCTAssertTrue(helper.wait { helper.requests("take_load_place").count == 2 })
        let back = try XCTUnwrap(helper.requests("take_load_place").last)
        XCTAssertNil(back.payload["holding"])
        guard case let .object(parked)? = back.payload["parked"] else { return XCTFail("\(back.payload)") }
        XCTAssertEqual(parked["token"], .string(Self.token))
        XCTAssertEqual(parked["by"], .string("owner"))
        XCTAssertEqual(parked["share"], Self.share)
        XCTAssertNoThrow(try HelperRouteRequest.decode(kind: .takeLoadPlace, payload: back.payload))
        XCTAssertFalse(moves())
        helper.send(event: Self.granted(place: 1), to: back.connection)
        XCTAssertTrue(helper.wait { helper.requests("load_place_locked").count == 2 })
        kill(try commandPID(), SIGCONT)
        endCounting()
        XCTAssertEqual(run.finish(), 0)
    }

    /// The helper stays gone: the run takes a free place by its file and
    /// goes on by itself, past one that is taken.
    func testAStandingRunWhoseHelperStaysGoneGoesOnByItself() throws {
        takesAndCounts()
        // Patient: on a loaded machine an answer later than two seconds is a
        // helper gone too, and the run takes the first place before this
        // case has it.
        let run = start(counting, patience: 60)
        kill(try commandPID(), SIGSTOP)
        helper.send(event: Self.pause("owner"), to: 0)
        XCTAssertTrue(helper.wait { helper.requests("load_place_paused").count == 1 })
        XCTAssertTrue(isLetGo(place: 1), "the pause left the place locked: \(run.lines)")
        let first = try takePlace(1), second = try takePlace(2)
        helper.shutdown()
        XCTAssertTrue(helper.wait { run.lines.contains { $0.contains("taking a place without it") } }, "\(run.lines)")
        XCTAssertFalse(moves(), "it went on without a place")

        close(second)
        XCTAssertTrue(moves(within: 10), "\(run.lines)")
        XCTAssertTrue(isLocked(place: 2))
        close(first)
        endCounting()
        XCTAssertEqual(run.finish(), 0)
    }

    /// The number of places went from three to two while the run stood, and
    /// the helper went: file 1 is free, and with runs in files 2 and 3 no
    /// place is (task 558).
    func testAStandingRunLeftAloneCountsTheRunsPastTheLastPlace() throws {
        takesAndCounts()
        let run = start(counting, patience: 60, placesNow: { 2 })
        kill(try commandPID(), SIGSTOP)
        helper.send(event: Self.pause("owner"), to: 0)
        XCTAssertTrue(helper.wait { helper.requests("load_place_paused").count == 1 })
        XCTAssertTrue(isLetGo(place: 1), "the pause left the place locked: \(run.lines)")
        let second = try takePlace(2), third = try takePlace(3)
        helper.shutdown()
        XCTAssertTrue(helper.wait { run.lines.contains { $0.contains("taking a place without it") } }, "\(run.lines)")
        XCTAssertFalse(moves(), "it went on, the third of two")

        close(third)
        XCTAssertTrue(moves(within: 10), "\(run.lines)")
        XCTAssertTrue(isLocked(place: 1))
        close(second)
        endCounting()
        XCTAssertEqual(run.finish(), 0)
    }

    /// The helper dies between counting the lock and waking the tree, and
    /// never comes back.
    func testARunTheHelperDidNotLiveToWakeWakesItself() throws {
        takesAndCounts()
        // Patient: a run that gives an answer up under load reconnects, and the
        // grant sent to the connection it left is never told again.
        let run = start(counting, patience: 60)
        kill(try commandPID(), SIGSTOP)
        helper.send(event: Self.pause("owner"), to: 0)
        XCTAssertTrue(helper.wait { helper.requests("load_place_paused").count == 1 })
        helper.send(event: Self.granted(place: 1), to: 0)
        XCTAssertTrue(helper.wait { run.lines.contains { $0.contains("went on") } })
        helper.shutdown()
        XCTAssertTrue(moves(within: 10), "\(run.lines)")
        endCounting()
        XCTAssertEqual(run.finish(), 0)
    }

    /// A periodic command is the helper's to end: the wrapper neither says
    /// anything nor wakes it, however long the helper is away.
    func testARoutineCommandWaitsForItsHelper() throws {
        takesAndCounts()
        let run = start(counting)
        let pid = try commandPID()
        kill(pid, SIGSTOP)
        helper.send(event: Self.pause("hot", silent: true), to: 0)
        XCTAssertTrue(helper.wait { helper.requests("load_place_paused").count == 1 })
        helper.shutdown()
        XCTAssertFalse(moves())
        XCTAssertEqual(run.lines.all.count, 1, "\(run.lines)")
        kill(pid, SIGKILL)
        XCTAssertEqual(run.finish(), 128 + SIGKILL)
    }

    /// The command goes on under the next helper (task 357): its wrapper
    /// holds the place and looks for that one past the time another gives up.
    func testInsideARoutineCommandTheNextHelperIsLookedForWithoutEnd() throws {
        try insideARoutine("SAQLUME_ROUTINE_RUN")
    }

    /// As the command of a helper before task 393 tells its run.
    func testInsideARoutineCommandOfBeforeTheNextHelperIsLookedForWithoutEnd() throws {
        try insideARoutine("SAQLUME_PERIODIC_RUN")
    }

    private func insideARoutine(_ variable: String) throws {
        takesAndCounts()
        let run = start(counting, environment: [variable: "84-1"])
        _ = try commandPID()
        XCTAssertTrue(helper.wait { helper.requests("load_place_locked").count == 1 })
        helper.shutdown()
        Thread.sleep(forTimeInterval: 2)
        XCTAssertFalse(run.lines.contains { $0.contains("lost the helper") }, "\(run.lines)")
        XCTAssertTrue(moves(within: 10))
        XCTAssertTrue(isLocked(place: 1))
        endCounting()
        XCTAssertEqual(run.finish(), 0)
    }

    /// The built wrapper told to end while its command stands, as an agent
    /// ends a command of its own: the command hears it and cleans up, though
    /// nobody else wakes it. Its step has a group of its own (`set -m`).
    func testTermToAStandingRunReachesItsCommand() throws {
        takesAndCounts()
        let cleaned = work.appendingPathComponent("cleaned")
        let step = work.appendingPathComponent("step")
        let process = try launch([
            "--", "bash", "-c",
            "set -m; trap 'touch \"\(cleaned.path)\"; kill %1; exit 5' TERM; sleep 60 & echo $! > '\(step.path)'; "
                + "echo $$ > '\(work.path)/pid'; while :; do sleep 0.05; done",
        ])
        let pid = try commandPID()
        let child = try stepPID(step)
        XCTAssertTrue(stopTillItStands(pid))
        XCTAssertTrue(stopTillItStands(child))
        helper.send(event: Self.pause("owner"), to: 0)
        XCTAssertTrue(helper.wait { helper.requests("load_place_paused").count == 1 })

        process.terminate()
        process.waitUntilExit()

        XCTAssertEqual(process.terminationStatus, 5)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cleaned.path))
        XCTAssertTrue(helper.wait(15) { kill(child, 0) != 0 }, "its step outlived the run")
    }

    /// The pause was on its way as the run was told to end (#465): its STOP
    /// comes after the wrapper woke the tree and let the desk go, and nobody
    /// else wakes it.
    func testAStandingRunToldToEndIsWokenAgainWhenAPauseOvertakesIt() throws {
        try endsThoughStopped { pid, child in
            self.helper.send(event: Self.pause("owner"), to: 0)
            XCTAssertTrue(self.helper.wait { self.helper.requests("load_place_paused").count == 1 })
            return {
                XCTAssertTrue(self.helper.wait { self.helper.isClosed(0) }, "it did not let the desk go")
                // Woken, and amid its clean-up.
                let begun = self.work.appendingPathComponent("begun").path
                XCTAssertTrue(self.helper.wait { FileManager.default.fileExists(atPath: begun) }, "it was not woken")
                kill(pid, SIGSTOP)
                kill(child, SIGSTOP)
            }
        }
    }

    /// The run is told to end after its tree was stopped and before the word
    /// of the pause reached its wrapper (#465).
    func testARunToldToEndBeforeItHeardOfItsPauseGoesOn() throws {
        try endsThoughStopped { _, _ in
            { self.helper.send(event: Self.pause("owner"), to: 0) }
        }
    }

    /// The command outlived the signal: a pause later than one on its way
    /// could be is a pause as any, and the run keeps its line in the queue
    /// (#465).
    func testAPauseLongAfterASignalTheRunOutlivedStands() throws {
        takesAndCounts()
        let process = try launch([
            "--", "bash", "-c", "trap : TERM; echo $$ > '\(work.path)/pid'; while :; do sleep 0.05; done",
        ])
        let pid = try commandPID()
        defer {
            kill(pid, SIGKILL)
            process.waitUntilExit()
        }
        process.terminate()
        Thread.sleep(forTimeInterval: 6)
        XCTAssertTrue(process.isRunning)
        kill(pid, SIGSTOP)
        helper.send(event: Self.pause("owner"), to: 0)
        XCTAssertTrue(helper.wait { helper.requests("load_place_paused").count == 1 })
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertFalse(helper.isClosed(0), "it left the queue")
    }

    /// The built wrapper over a command that cleans up on TERM, with a step
    /// in a group of its own, both stopped: [stand] is what the helper says
    /// before the wrapper hears TERM, and what it gives is done after.
    private func endsThoughStopped(_ stand: (pid_t, pid_t) throws -> () -> Void) throws {
        takesAndCounts()
        let cleaned = work.appendingPathComponent("cleaned")
        let begun = work.appendingPathComponent("begun")
        let step = work.appendingPathComponent("step")
        // The clean-up takes its time: what is stopped amid it is woken.
        let process = try launch([
            "--", "bash", "-c",
            "set -m; trap 'touch \"\(begun.path)\"; for i in $(seq 20); do sleep 0.1; done; touch \"\(cleaned.path)\"; "
                + "kill %1; exit 5' TERM; sleep 60 & echo $! > '\(step.path)'; "
                + "echo $$ > '\(work.path)/pid'; while :; do sleep 0.05; done",
        ])
        defer { if process.isRunning { process.terminate() } }
        let pid = try commandPID()
        let child = try stepPID(step)
        defer {
            kill(child, SIGKILL)
            kill(pid, SIGKILL)
        }
        XCTAssertTrue(stopTillItStands(pid))
        XCTAssertTrue(stopTillItStands(child))
        let after = try stand(pid, child)

        process.terminate()
        // The wrapper has heard it: the signal waits for the command.
        Thread.sleep(forTimeInterval: 0.3)
        after()

        XCTAssertTrue(helper.wait(15) { !process.isRunning }, "the run stands for good")
        guard !process.isRunning else { return }
        XCTAssertEqual(process.terminationStatus, 5)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cleaned.path))
        XCTAssertTrue(helper.wait(15) { kill(child, 0) != 0 }, "its step outlived the run")
    }

    /// The table of processes could not be read as the run went on: its
    /// steps are woken once it can (#465).
    func testATreeThatCouldNotBeWokenWholeIsWokenAgain() throws {
        takesAndCounts()
        let wakes = Counter()
        let run = start(counting, wakeTree: { pid in
            // Twice nothing but the root is told, and this case holds it back.
            guard wakes.next() >= 2 else { return false }
            return LoadRunCommand.wakeTree(pid)
        })
        kill(try commandPID(), SIGSTOP)
        helper.send(event: Self.pause("owner"), to: 0)
        XCTAssertTrue(helper.wait { helper.requests("load_place_paused").count == 1 })
        helper.shutdown()
        XCTAssertTrue(moves(within: 15), "\(run.lines)")
        XCTAssertEqual(wakes.value, 3)
        endCounting()
        XCTAssertEqual(run.finish(), 0)
        XCTAssertEqual(wakes.value, 3, "woken on though the whole tree was")
    }

    /// The class a run asks for: `--class`, else `SAQLUME_RUN_CLASS`, the
    /// flag the stronger; none asked, none sent (task 152).
    func testARunAsksForItsClassByFlagOrEnvironmentTheFlagFirst() throws {
        helper.reply { _ in .payload(["outcome": .string("outside"), "reason": .string("not_own")]) }

        XCTAssertEqual(start(["--class", "idle", "--", "true"]).finish(), 0)
        XCTAssertEqual(start(["--", "true"], environment: ["SAQLUME_RUN_CLASS": "idle"]).finish(), 0)
        XCTAssertEqual(start(["--class", "default", "--", "true"], environment: ["SAQLUME_RUN_CLASS": "idle"]).finish(), 0)
        XCTAssertEqual(start(["--", "true"]).finish(), 0)

        let classes = helper.requests("take_load_place").map { $0.payload["class"] }
        XCTAssertEqual(classes, [.string("idle"), .string("idle"), .string("default"), nil])
        XCTAssertEqual(try LoadRunOptions.parse(["--class", "idle", "--", "x"]).loadClass, "idle")
        XCTAssertThrowsError(try LoadRunOptions.parse(["--class"]))
    }

    /// Inside a run that holds a place, the desk says so and the command
    /// runs at once in the outer place's share, with a queue folder of its own.
    func testARunInsideARunGoesAtOnceInItsShare() throws {
        helper.reply { _ in .payload(["outcome": .string("nested"), "share": Self.share]) }

        let run = start(["--", "sh", "-c", dumpEnvironment], environment: ["SAQLUME_RUN_PLACE": "outer-token"])

        XCTAssertEqual(run.finish(), 0)
        XCTAssertEqual(helper.requests("take_load_place").first?.payload["inside"], .string("outer-token"))
        let seen = try environment()
        XCTAssertEqual(seen["SAQLUME_RUN_STATE"], "nested")
        XCTAssertEqual(seen["SAQLUME_RUN_PLACE"], "outer-token")
        XCTAssertEqual(seen["SAQLUME_RUN_CPUS"], "7")
        XCTAssertTrue(
            seen["CHECK_QUEUE_DIR"]?.hasPrefix(temporary.appendingPathComponent("saqlume-run-\(getuid())/").path)
                == true, "\(seen["CHECK_QUEUE_DIR"] ?? "none")")
        XCTAssertTrue(helper.requests("load_place_locked").isEmpty, "a nested run locks no file")
    }

    /// The number of places changed since the outer run began: the desk
    /// answers the share of a run begun now, and the inner one keeps to the
    /// one it is inside (task 558).
    func testARunInsideARunHasTheShareOfTheOuterOne() throws {
        helper.reply { _ in .payload(["outcome": .string("nested"), "share": Self.share]) }

        let run = start(["--", "sh", "-c", dumpEnvironment], environment: [
            "SAQLUME_RUN_PLACE": "outer-token", "SAQLUME_RUN_CPUS": "3", "SAQLUME_RUN_MEMORY_MB": "4000",
        ])

        XCTAssertEqual(run.finish(), 0)
        let seen = try environment()
        XCTAssertEqual(seen["SAQLUME_RUN_CPUS"], "3")
        XCTAssertEqual(seen["SAQLUME_RUN_MEMORY_MB"], "4000")
    }

    /// A Codex session under the shared server is told by its thread: the
    /// wrapper names it from `CODEX_THREAD_ID`, and only a thread the helper
    /// can read, so a spelling of it never keeps a run from the queue.
    func testTheWrapperNamesItsCodexThread() throws {
        helper.reply { _ in .payload(["outcome": .string("outside"), "reason": .string("not_own")]) }
        let thread = "019b1c2d-3e4f-7a8b-9c0d-1e2f3a4b5c6d"

        XCTAssertEqual(start(["--", "true"], environment: ["CODEX_THREAD_ID": thread]).finish(), 0)
        XCTAssertEqual(start(["--", "true"], environment: ["CODEX_THREAD_ID": "not-a-thread"]).finish(), 0)

        let takes = helper.requests("take_load_place")
        XCTAssertEqual(takes.first?.payload["thread"], .string(thread))
        XCTAssertNil(takes.last?.payload["thread"])
    }

    // MARK: - In a sandbox

    /// Why a run in Codex's sandbox goes at once, word for word (task 149).
    static let codexReason = "Codex sandbox; to queue, the owner sets sandbox_workspace_write.network_access = true, "
        + "all network, or the narrower, experimental unix_sockets: saqlume's README"
    static let codexLine = "saqlume-run: not queued (\(codexReason)): running at once"

    /// The line of any other sandbox: the socket it keeps the run off.
    static func socketLine(_ socket: String) -> String {
        "saqlume-run: not queued (a sandbox keeps it off \(socket); to queue, the owner allows that socket: "
            + "saqlume's README): running at once"
    }

    /// Codex's sandbox keeps the run off the socket: the run goes at once,
    /// as with no helper, and says in one line which setting of the owner's
    /// lets it queue. The socket is not tried again, and nothing is left
    /// on disk.
    func testARunCodexsSandboxKeepsOffTheSocketGoesAtOnceAndNamesTheSetting() throws {
        let run = start(
            ["--", "sh", "-c", "\(dumpEnvironment); exit 7"], environment: ["CODEX_SANDBOX": "seatbelt"],
            denied: true)

        XCTAssertEqual(run.finish(), 7)
        XCTAssertEqual(run.lines.all, [Self.codexLine])
        XCTAssertEqual(try environment()["SAQLUME_RUN_STATE"], "unqueued")
        XCTAssertEqual(try environment()["SAQLUME_RUN_WHY"], "sandbox")
        XCTAssertEqual(run.connects.value, 1, "the socket was tried again")
        XCTAssertEqual(try caseFiles(), [], "the run left files behind")
        XCTAssertTrue(helper.requests.isEmpty)
    }

    /// Any other sandbox, Claude Code's Bash among them, or a `CODEX_SANDBOX`
    /// left empty: the line names the socket the run was kept off.
    func testAnyOtherSandboxNamesTheSocketItKeepsTheRunOff() throws {
        let socket = LiveHelperDaemon.homeRelative(helper.socketPath, home: NSHomeDirectory())
        for environment in [[:], ["CODEX_SANDBOX": ""]] {
            let run = start(["--", "true"], environment: environment, denied: true)

            XCTAssertEqual(run.finish(), 0, "\(environment)")
            XCTAssertEqual(run.lines.all, [Self.socketLine(socket)], "\(environment)")
            XCTAssertEqual(try caseFiles(), [], "\(environment): the run left files behind")
        }
    }

    /// A holder a sandbox keeps off the socket says so in `ready`, as with
    /// no helper, and holds no place's file.
    func testAHolderASandboxKeepsOffTheSocketSaysUnqueuedInReady() throws {
        let ready = work.appendingPathComponent("ready")
        let options = LoadRunOptions(label: "check.sh", mode: .hold(.init(
            owner: 42, ready: ready.path, notes: work.appendingPathComponent("notes").path, log: nil,
            command: "check.sh")))

        let run = start(options, environment: ["CODEX_SANDBOX": "seatbelt"], parentPID: { 42 }, denied: true)

        XCTAssertEqual(run.finish(), 0)
        XCTAssertEqual(try String(contentsOf: ready, encoding: .utf8), "unqueued \(Self.codexReason)\n")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: places.path), [], "a place's file")
        XCTAssertEqual(run.connects.value, 1, "the socket was tried again")
    }

    #if os(macOS)
    /// The built wrapper under a real sandbox profile, as Codex applies it:
    /// the kernel's `EPERM` on `connect` is read as a sandbox's refusal.
    func testTheBuiltWrapperInARealSandboxGoesAtOnce() throws {
        let probe = try sandboxed(["/usr/bin/true"], profile: "(version 1)(allow default)")
        guard probe.code == 0 else {
            throw XCTSkip("sandbox-exec applies no profile here (in a sandbox already?): \(probe.lines)")
        }
        let profile = "(version 1)(allow default)(deny network-outbound (remote unix-socket))"

        let codex = try sandboxed(
            [builtWrapper.path, "--", "sh", "-c", "exit 7"], profile: profile,
            environment: ["CODEX_SANDBOX": "seatbelt"])
        XCTAssertEqual(codex.code, 7)
        XCTAssertEqual(codex.lines, [Self.codexLine])

        let other = try sandboxed([builtWrapper.path, "--", "true"], profile: profile)
        XCTAssertEqual(other.code, 0)
        XCTAssertEqual(other.lines, [Self.socketLine("~/Library/Application Support/Saqlume/run/helper.sock")])
        XCTAssertTrue(helper.requests.isEmpty, "the profile let the run through to the socket")
    }
    #endif

    // MARK: - A holder

    /// A holder answers its script in `ready` with the place, its token and
    /// its share, says its waiting in `notes`, and lets go once its owner is
    /// no longer its parent.
    func testAHolderWritesReadyAndLetsGoWhenItsOwnerGoes() throws {
        let ready = work.appendingPathComponent("ready")
        let notes = work.appendingPathComponent("notes")
        helper.reply { request in
            switch request.type {
            case "take_load_place": return .payload(Self.queued(position: 1))
            default: return .payload(["counted": .bool(true)])
            }
        }
        let log = work.appendingPathComponent("log")
        let ownerAlive = Flag(true)
        let options = LoadRunOptions(label: "check.sh (pid 42, since 10:00)", mode: .hold(.init(
            owner: 42, ready: ready.path, notes: notes.path, log: log.path, command: "scripts/check.sh --fast")))

        let run = start(options, parentPID: { ownerAlive.isSet ? 42 : 1 })
        XCTAssertTrue(helper.wait { (try? String(contentsOf: notes, encoding: .utf8))?.contains("waiting") == true })
        XCTAssertFalse(FileManager.default.fileExists(atPath: ready.path))
        helper.send(event: Self.granted(place: 2), to: 0)
        XCTAssertTrue(helper.wait { FileManager.default.fileExists(atPath: ready.path) })

        XCTAssertEqual(try String(contentsOf: ready, encoding: .utf8), "2\n\(Self.token)\n7\n16384\n")
        let take = try XCTUnwrap(helper.requests("take_load_place").first)
        XCTAssertEqual(take.payload["owner"], .number(42))
        guard case let .takeLoadPlace(read) = try HelperRouteRequest.decode(kind: .takeLoadPlace, payload: take.payload)
        else { return XCTFail("not a take") }
        XCTAssertEqual(read.owner, 42)
        XCTAssertEqual(take.payload["command"], .array([.string("scripts/check.sh"), .string("--fast")]))
        XCTAssertEqual(
            try String(contentsOf: places.appendingPathComponent("2"), encoding: .utf8),
            "check.sh (pid 42, since 10:00)\n")
        XCTAssertTrue(isLocked(place: 2))
        XCTAssertFalse(FileManager.default.fileExists(atPath: log.path), "waiting went to the log, not the notes")

        // The owner's stop reaches the script's stderr and its log (к2.5);
        // the holder lives on until its owner ends.
        helper.send(event: ["outcome": .string("stop"), "by": .string("owner"), "kill": .bool(false)], to: 0)
        XCTAssertTrue(helper.wait { run.lines.contains("saqlume-run: stopped by the owner") }, "\(run.lines)")
        // The line is said before it is written to the log: waited for there
        // too (the check of task 405, red once under load).
        XCTAssertTrue(helper.wait {
            (try? String(contentsOf: log, encoding: .utf8)) == "saqlume-run: stopped by the owner\n"
        }, (try? String(contentsOf: log, encoding: .utf8)) ?? "no log")
        XCTAssertFalse(run.isFinished(after: 0.3), "the holder let go while its owner lived")

        ownerAlive.clear()
        XCTAssertEqual(run.finish(), 0)
        XCTAssertTrue(isLetGo(place: 2))
    }

    /// Outside the queue, a holder says so in `ready` and holds nothing.
    func testAHolderOutsideTheQueueSaysSoInReady() throws {
        let ready = work.appendingPathComponent("ready")
        helper.reply { _ in .payload(["outcome": .string("outside"), "reason": .string("not_own")]) }
        let options = LoadRunOptions(label: "check.sh", mode: .hold(.init(
            owner: 42, ready: ready.path, notes: work.appendingPathComponent("notes").path, log: nil,
            command: "check.sh")))

        XCTAssertEqual(start(options, parentPID: { 42 }).finish(), 0)
        XCTAssertEqual(try String(contentsOf: ready, encoding: .utf8), "outside not_own\n")

        helper.shutdown()
        XCTAssertEqual(start(options, parentPID: { 42 }).finish(), 0)
        XCTAssertTrue(try String(contentsOf: ready, encoding: .utf8).hasPrefix("unqueued no helper at "))
    }

    // MARK: - The built wrapper

    /// `kill -9` of the wrapper while its command lives gives the place back
    /// at once: neither the socket nor the lock went to the command, so the
    /// helper sees the connection end and the next run can lock the file.
    func testKillingTheWrapperGivesThePlaceBackWhileItsCommandLives() throws {
        let pidFile = work.appendingPathComponent("pid")
        helper.reply { request in
            request.type == "take_load_place" ? .payload(Self.granted(place: 1)) : .payload(["counted": .bool(true)])
        }
        let wrapper = try launch(["--", "sh", "-c", "echo $$ > '\(pidFile.path)'; exec sleep 30"])
        XCTAssertTrue(helper.wait { (try? String(contentsOf: pidFile, encoding: .utf8))?.hasSuffix("\n") == true })
        let command = try XCTUnwrap(Int32(String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .newlines)))
        defer { kill(command, SIGKILL) }
        XCTAssertTrue(isLocked(place: 1))

        kill(wrapper.processIdentifier, SIGKILL)
        wrapper.waitUntilExit()

        XCTAssertEqual(kill(command, 0), 0, "the command died with its wrapper")
        XCTAssertTrue(helper.wait(2) { self.helper.isClosed(0) }, "the command holds the wrapper's socket")
        XCTAssertTrue(isLetGo(place: 1), "the command holds the wrapper's lock")
    }

    /// INT, TERM and HUP sent to the wrapper alone reach its command.
    func testTheWrapperPassesItsSignalsToItsCommand() throws {
        helper.shutdown()
        let ready = work.appendingPathComponent("ready")
        let wrapper = try launch([
            "--", "sh", "-c", "trap 'exit 7' TERM; touch '\(ready.path)'; while :; do sleep 0.05; done",
        ])
        XCTAssertTrue(helper.wait { FileManager.default.fileExists(atPath: ready.path) })

        kill(wrapper.processIdentifier, SIGTERM)
        wrapper.waitUntilExit()

        XCTAssertEqual(wrapper.terminationStatus, 7)
    }

    /// The file queue asks it (`scripts/check_queue.sh`), helper or none.
    func testTheBuiltWrapperSaysHowManyRunsGoAtOnce() throws {
        func asked(_ question: String = "--places") throws -> String {
            let process = Process()
            process.executableURL = builtWrapper
            process.arguments = [question]
            process.environment = wrapperEnvironment
            let output = Pipe()
            process.standardOutput = output
            try process.run()
            let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
            return text
        }
        XCTAssertEqual(try asked(), "2\n")
        XCTAssertEqual(try asked("--memory-share"), "50\n")
        #if os(macOS)
        let data = testApplicationSupport(in: root).appendingPathComponent("Saqlume")
        #else
        let data = testApplicationSupport(in: root).appendingPathComponent(HelperPlaces.linuxFolderName)
        #endif
        let file = data.appendingPathComponent(SettingsFile.name)
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("runs.at_once = 1\nruns.memory_share = 75\n".utf8).write(to: file)
        XCTAssertEqual(try asked(), "1\n")
        XCTAssertEqual(try asked("--memory-share"), "75\n")
    }

    /// A holder keeps the place through INT, TERM and HUP, as the perl
    /// holder does, and lets it go on USR1, `release_check_slot`'s word; and
    /// once its owner dies.
    func testTheBuiltHolderLetsGoOnUSR1AndWhenItsOwnerDies() throws {
        helper.reply { request in
            request.type == "take_load_place" ? .payload(Self.granted(place: 1)) : .payload(["counted": .bool(true)])
        }
        for ending in ["usr1", "owner"] {
            let ready = work.appendingPathComponent("ready-\(ending)")
            let holderFile = work.appendingPathComponent("holder-\(ending)")
            let owner = try launchOwner(ready: ready, holder: holderFile)
            XCTAssertTrue(helper.wait { FileManager.default.fileExists(atPath: ready.path) }, ending)
            XCTAssertTrue(try String(contentsOf: ready, encoding: .utf8).hasPrefix("1\n\(Self.token)\n"))
            let holder = try XCTUnwrap(
                Int32(String(contentsOf: holderFile, encoding: .utf8).trimmingCharacters(in: .newlines)))
            for signal in [SIGINT, SIGTERM, SIGHUP] { kill(holder, signal) }
            usleep(300_000)
            XCTAssertEqual(kill(holder, 0), 0, "a signal of the group let the place go")
            XCTAssertTrue(isLocked(place: 1))

            if ending == "usr1" {
                kill(holder, SIGUSR1)
                owner.waitUntilExit()
                XCTAssertEqual(owner.terminationStatus, 0)
            } else {
                kill(owner.processIdentifier, SIGKILL)
                owner.waitUntilExit()
                XCTAssertTrue(helper.wait(3) { kill(holder, 0) != 0 }, "the holder outlived its owner")
            }
            XCTAssertTrue(isLetGo(place: 1), ending)
        }
    }

    /// The holder told to end while its script stands: it goes, and the
    /// script goes on to hear what it was sent itself (task 152).
    func testAHolderOfAStandingScriptGoesOnASignalAndWakesIt() throws {
        takesAndCounts()
        let ready = work.appendingPathComponent("ready")
        let holderFile = work.appendingPathComponent("holder")
        let owner = try launchOwner(ready: ready, holder: holderFile)
        XCTAssertTrue(helper.wait { FileManager.default.fileExists(atPath: ready.path) })
        kill(owner.processIdentifier, SIGSTOP)
        helper.send(event: Self.pause("owner"), to: 0)
        XCTAssertTrue(helper.wait { helper.requests("load_place_paused").count == 1 })
        XCTAssertTrue(isLetGo(place: 1))

        let holder = try XCTUnwrap(
            Int32(String(contentsOf: holderFile, encoding: .utf8).trimmingCharacters(in: .newlines)))
        kill(holder, SIGTERM)

        owner.waitUntilExit()
        XCTAssertEqual(owner.terminationStatus, 0)
    }

    // MARK: - Parts

    /// Records the command's environment in `work/environment`, and whether
    /// its queue folder was there and empty in `work/queue`.
    private var dumpEnvironment: String {
        let file = work.appendingPathComponent("environment").path
        let queue = work.appendingPathComponent("queue").path
        return "env > '\(file)'; if [ -n \"$CHECK_QUEUE_DIR\" ] && [ -d \"$CHECK_QUEUE_DIR\" ] "
            + "&& [ -z \"$(ls -A \"$CHECK_QUEUE_DIR\")\" ]; then echo empty > '\(queue)'; fi"
    }

    private func environment() throws -> [String: String] {
        let text = try String(contentsOf: work.appendingPathComponent("environment"), encoding: .utf8)
        var found: [String: String] = [:]
        for line in text.split(separator: "\n") {
            guard let equals = line.firstIndex(of: "=") else { continue }
            found[String(line[..<equals])] = String(line[line.index(after: equals)...])
        }
        return found
    }

    /// What a run left in the case's folder beside the folders it starts
    /// with, and in the places' folder.
    private func caseFiles() throws -> [String] {
        let manager = FileManager.default
        // The socket's folder the case made: `Library` on macOS, `.run` on
        // Linux, and the data's, `.local`, there too.
        func top(_ url: URL) -> String { String(url.path.dropFirst(root.path.count + 1).split(separator: "/")[0]) }
        let made: Set = [top(testApplicationSupport(in: root)), top(testSocketFolder(in: root)), "places", "tmp", "work"]
        return try manager.contentsOfDirectory(atPath: root.path).filter { !made.contains($0) }.sorted()
            + manager.contentsOfDirectory(atPath: places.path).map { "places/\($0)" }.sorted()
    }

    /// `argv` under `/usr/bin/sandbox-exec -p profile`, with this case's
    /// home: its code and its stderr's lines.
    private func sandboxed(
        _ argv: [String], profile: String, environment extra: [String: String] = [:]
    ) throws -> (code: Int32, lines: [String]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
        process.arguments = ["-p", profile] + argv
        process.environment = wrapperEnvironment.merging(extra) { $1 }
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        let text = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (process.terminationStatus, text.split(separator: "\n").map(String.init))
    }

    /// A run outside the desk in place `place`, till its descriptor closes.
    private func takePlace(_ place: Int) throws -> Int32 {
        let descriptor = open(places.appendingPathComponent("\(place)").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard descriptor >= 0, flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { throw POSIXError(.EBUSY) }
        return descriptor
    }

    /// Whether the place's lock is gone, at once or a moment later: closed by
    /// the wrapper, the file was still taken for an instant on a loaded
    /// machine, in 2 runs of 96.
    private func isLetGo(place: Int) -> Bool { helper.wait(2) { !isLocked(place: place) } }

    private func isLocked(place: Int) -> Bool {
        let descriptor = open(places.appendingPathComponent("\(place)").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { return true }
        flock(descriptor, LOCK_UN)
        return false
    }

    static func granted(place: Int, outcome: String = "granted", token: String = token) -> [String: JSONValue] {
        [
            "outcome": .string(outcome), "token": .string(token), "place": .number(Double(place)),
            "places": .number(2), "share": share,
        ]
    }

    static func queued(position: Int) -> [String: JSONValue] {
        [
            "outcome": .string("queued"), "token": .string(token), "position": .number(Double(position)),
            "ahead": .array([]), "held": .bool(false),
            "holders": .array([
                .object([
                    "place": .number(1), "session": .string("process-claude-502-3744-1797175468642510"),
                    "session_name": .string("total review"), "label": .string("check.sh"), "command": .array([.string("scripts/check.sh")]),
                ]),
                .object(["place": .number(2), "command": .array([.string("swift"), .string("test")])]),
            ]),
        ]
    }

    private func start(
        _ arguments: [String], environment extra: [String: String] = [:], patience: Double = 2,
        denied: Bool = false, wakeTree: (@Sendable (pid_t) -> Bool)? = nil, checkEvery: Double? = nil,
        placesNow: (@Sendable () -> Int)? = nil
    ) -> Running {
        let options: LoadRunOptions
        do {
            options = try LoadRunOptions.parse(arguments)
        } catch {
            XCTFail(error.message)
            options = LoadRunOptions(label: nil, mode: .run(command: ["true"]))
        }
        return start(
            options, environment: extra, patience: patience, denied: denied, wakeTree: wakeTree,
            checkEvery: checkEvery, placesNow: placesNow)
    }

    /// The client on a thread of its own, every wait short.
    private func start(
        _ options: LoadRunOptions, environment extra: [String: String] = [:], patience: Double = 2,
        parentPID: @escaping @Sendable () -> pid_t = { getppid() }, denied: Bool = false,
        wakeTree: (@Sendable (pid_t) -> Bool)? = nil, checkEvery: Double? = nil,
        placesNow: (@Sendable () -> Int)? = nil
    ) -> Running {
        let running = Running()
        let socket = helper.socketPath
        let placesPath = places.path
        var environment = ProcessInfo.processInfo.environment
        for name in environment.keys where name.hasPrefix("SAQLUME_RUN_") || name == "CODEX_THREAD_ID"
            || name == "CHECK_QUEUE_DIR" || name == "SAQLUME_PERIODIC_RUN" || name == "SAQLUME_ROUTINE_RUN"
            || name == "CODEX_SANDBOX" {
            environment[name] = nil
        }
        environment["TMPDIR"] = temporary.path
        environment.merge(extra) { $1 }
        let finalEnvironment = environment
        Thread.detachNewThread {
            var settings = LoadRunSettings(
                socketPath: socket, environment: finalEnvironment, cwd: FileManager.default.currentDirectoryPath,
                say: { running.lines.append($0) })
            settings.placesDirectory = placesPath
            settings.settingsNow = placesNow.map { places in
                { SettingValues(catalog: SettingCatalog(), changed: [Setting.runsAtOnce.key: .integer(places())]) }
            }
            settings.answerPatience = patience
            settings.retryEvery = 0.05
            settings.retryFor = 0.5
            settings.reconnectFor = 0.8
            settings.noteEvery = 0.2
            if let checkEvery { settings.checkEvery = checkEvery }
            settings.ownerEvery = 0.05
            settings.parentPID = parentPID
            if let wakeTree { settings.wakeTree = wakeTree }
            // A sandbox's refusal of the socket, as Codex's gives it.
            if denied {
                settings.connect = { _ in
                    _ = running.connects.next()
                    throw LoadRunLine.Failure.denied("Operation not permitted")
                }
            }
            running.end(LoadRunClient(options: options, settings: settings).run())
        }
        return running
    }

    /// The built wrapper, beside the test bundle, with this case's home.
    private func launch(_ arguments: [String]) throws -> Process {
        let process = Process()
        process.executableURL = builtWrapper
        process.arguments = arguments
        process.environment = wrapperEnvironment
        process.standardError = FileHandle.nullDevice
        try process.run()
        return process
    }

    /// A shell that starts the built holder for itself, as `check_queue.sh`
    /// does, writes its pid, and waits for it.
    private func launchOwner(ready: URL, holder: URL) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c",
            "\"$0\" --hold --owner $$ --ready '\(ready.path)' --notes '\(work.appendingPathComponent("notes").path)' "
                + "--label 'check.sh' --command 'scripts/check.sh' & echo $! > '\(holder.path)'; wait $!",
            builtWrapper.path,
        ]
        process.environment = wrapperEnvironment
        process.standardError = FileHandle.nullDevice
        try process.run()
        return process
    }

    private var builtWrapper: URL {
        testProductsDirectory.appendingPathComponent("saqlume-run")
    }

    private var wrapperEnvironment: [String: String] {
        var environment = ProcessInfo.processInfo.environment
        for name in environment.keys where name.hasPrefix("SAQLUME_RUN_") || name == "CODEX_THREAD_ID"
            || name == "CODEX_SANDBOX" {
            environment[name] = nil
        }
        pointHome(of: &environment, at: root)
        environment[SaqlumeRunMain.placesDirectoryVariable] = places.path
        environment["TMPDIR"] = temporary.path
        return environment
    }
}

/// A client's run, watched from the case.
private final class Running: @unchecked Sendable {
    let lines = Lines()
    /// How often the socket was tried.
    let connects = Counter()
    private let done = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var code: Int32?

    func end(_ code: Int32) {
        lock.withLock { self.code = code }
        done.signal()
    }

    /// The exit code; nil if the run did not end in time.
    func finish(_ timeout: Double = 10) -> Int32? {
        guard done.wait(timeout: .now() + timeout) == .success else { return nil }
        done.signal()
        return lock.withLock { code }
    }

    func isFinished(after seconds: Double) -> Bool {
        finish(seconds) != nil
    }
}

private final class Lines: @unchecked Sendable {
    private let lock = NSLock()
    private var held: [String] = []

    func append(_ line: String) { lock.withLock { held.append(line) } }

    var all: [String] { lock.withLock { held } }

    func contains(_ line: String) -> Bool { lock.withLock { held.contains(line) } }

    func contains(where predicate: (String) -> Bool) -> Bool { lock.withLock { held.contains(where: predicate) } }
}

extension Lines: CustomStringConvertible {
    var description: String { lock.withLock { held.description } }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Bool

    init(_ value: Bool = false) {
        self.value = value
    }

    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
    func clear() { lock.withLock { value = false } }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int { lock.withLock { count } }

    /// The count before this call.
    func next() -> Int {
        lock.withLock {
            defer { count += 1 }
            return count
        }
    }
}

private extension JSONValue {
    var arrayValue: [JSONValue]? {
        if case let .array(values) = self { values } else { nil }
    }
}
