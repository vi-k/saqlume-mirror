import Darwin
import Foundation
import XCTest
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
        root.appendingPathComponent("Library/Application Support/Saqlume/run", isDirectory: true)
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

        let run = start(["--", "sh", "-c", "touch '\(started.path)'; while [ ! -f '\(go.path)' ]; do sleep 0.05; done"])
        XCTAssertTrue(helper.wait { FileManager.default.fileExists(atPath: started.path) })
        helper.close(connection: 0)
        XCTAssertTrue(helper.wait { self.helper.requests("take_load_place").count == 2 })

        let take = helper.requests("take_load_place")[1]
        XCTAssertEqual(take.payload["holding"], .object(["place": .number(1), "token": .string(Self.token)]))
        XCTAssertNotNil(take.payload["since"])
        guard case let .takeLoadPlace(read) = try HelperRouteRequest.decode(kind: .takeLoadPlace, payload: take.payload)
        else { return XCTFail("not a take") }
        XCTAssertEqual(read.holding, LoadTake.Holding(place: 1, token: Self.token))
        XCTAssertNotNil(read.since)
        XCTAssertTrue(isLocked(place: 1), "the lock went with the connection")
        FileManager.default.createFile(atPath: go.path, contents: nil)
        XCTAssertEqual(run.finish(), 0)
        XCTAssertFalse(isLocked(place: 1))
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
        XCTAssertEqual(takes[1].payload["holding"], .object(["place": .number(1), "token": .string(Self.token)]))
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

    // MARK: - Through the file box

    /// A box of this case's own, in its private folder.
    private var boxPlace: LoadRunSettings.FileBox {
        LoadRunSettings.FileBox(parent: root.path, name: "box")
    }

    /// A sandbox keeps the run off the socket: it asks the box. Its request
    /// is a `.req` locked by the wrapper from its first line on, which names
    /// the wrapper's pid and the descriptor of that file; once granted, the
    /// place's file is locked and the lock reported on the same request. At
    /// its end the wrapper takes its files away (task 149).
    func testASandboxedRunTakesItsPlaceThroughTheFileBox() throws {
        let box = try LoadRunFileBoxDouble(box: root.appendingPathComponent("box"))
        defer { box.shutdown() }
        box.reply { request in
            switch request.type {
            case "take_load_place": return .payload(Self.granted(place: 1))
            case "load_place_locked": return .payload(["counted": .bool(true)])
            default: return .silence
            }
        }

        // Which descriptors the command was handed open for writing: the
        // request's must not be one, or its lock would outlive the wrapper.
        let fds = work.appendingPathComponent("fds").path
        let run = start([
            "--label", "unit", "--", "sh", "-c",
            "\(dumpEnvironment); n=3; while [ $n -lt 64 ]; do if { : >&$n; } 2>/dev/null; then echo $n >> '\(fds)'; fi; "
                + "n=$((n+1)); done; exit 0",
        ], box: boxPlace)

        XCTAssertEqual(run.finish(), 0)
        let take = try XCTUnwrap(box.requests("take_load_place").first, "no request in the box: \(run.lines)")
        XCTAssertTrue(take.locked, "the request's file was not locked by the wrapper")
        XCTAssertEqual(take.payload["peer_pid"], .number(Double(getpid())))
        if case let .number(fd)? = take.payload["peer_fd"] { XCTAssertGreaterThan(fd, 2) } else {
            XCTFail("no peer_fd in \(take.payload)")
        }
        XCTAssertEqual(take.payload["label"], .string("unit"))
        XCTAssertEqual(box.requests("load_place_locked").map(\.stem), [take.stem])
        if case let .number(fd)? = take.payload["peer_fd"] {
            let handed = (try? String(contentsOfFile: fds, encoding: .utf8)) ?? ""
            XCTAssertFalse(handed.split(separator: "\n").contains(Substring("\(Int(fd))")), "handed: \(handed)")
        }
        XCTAssertEqual(try environment()["SAQLUME_RUN_STATE"], "held")
        XCTAssertFalse(isLocked(place: 1), "the place's lock outlived the run")
        XCTAssertEqual(box.files, [], "the request's files outlived the run")
    }

    /// A helper that does not read the box — one older than it — answers
    /// nothing: after the patience the run goes at once and says why. With
    /// no live helper at the box (its lock free) it goes at once.
    func testAHelperThatDoesNotReadItsFileBoxLetsTheRunGo() throws {
        let folder = root.appendingPathComponent("box")
        XCTAssertEqual(mkdir(folder.path, 0o700), 0)

        let silent = start(["--", "true"], patience: 0.3, box: boxPlace)
        XCTAssertEqual(silent.finish(), 0)
        let gone = try LoadRunFileBoxDouble(box: folder, alive: false)
        defer { gone.shutdown() }
        let unheld = open(folder.appendingPathComponent("helper.lock").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        close(unheld)
        let dead = start(["--", "true"], patience: 0.3, box: boxPlace)
        XCTAssertEqual(dead.finish(), 0)

        XCTAssertTrue(
            silent.lines.contains("saqlume-run: not queued (the helper does not read its file box): running at once"),
            "\(silent.lines)")
        XCTAssertTrue(dead.lines.contains { $0.hasPrefix("saqlume-run: not queued (no helper") }, "\(dead.lines)")
        XCTAssertEqual(gone.files, [], "the request's files outlived the run")
    }

    /// `/tmp` is a link to a folder of root's that everyone may write in,
    /// with the sticky bit: the box is taken there. A box anyone else may
    /// read or write, or a link, is not: the run goes at once.
    func testTheFileBoxIsTakenOnlyWhereOnlyThisUserCanGetAtIt() throws {
        let name = "saqlume-load-test-\(UUID().uuidString.prefix(8))"
        let inTmp = try LoadRunFileBoxDouble(box: URL(fileURLWithPath: "/private/tmp").appendingPathComponent(name))
        defer {
            inTmp.shutdown()
            try? FileManager.default.removeItem(atPath: "/private/tmp/\(name)")
        }
        inTmp.reply { request in
            request.type == "take_load_place" ? .payload(Self.granted(place: 1)) : .payload(["counted": .bool(true)])
        }
        let fine = start(["--", "sh", "-c", "\(dumpEnvironment)"], box: LoadRunSettings.FileBox(parent: "/tmp", name: name))
        XCTAssertEqual(fine.finish(), 0)
        XCTAssertEqual(try environment()["SAQLUME_RUN_STATE"], "held", "\(fine.lines)")

        let widely = root.appendingPathComponent("open")
        XCTAssertEqual(mkdir(widely.path, 0o700), 0)
        chmod(widely.path, 0o755)
        let hidden = root.appendingPathComponent("private")
        XCTAssertEqual(mkdir(hidden.path, 0o700), 0)
        XCTAssertEqual(symlink(hidden.path, root.appendingPathComponent("linked").path), 0)
        for name in ["open", "linked"] {
            let run = start(["--", "true"], patience: 0.3, box: LoadRunSettings.FileBox(parent: root.path, name: name))
            XCTAssertEqual(run.finish(), 0)
            XCTAssertTrue(run.lines.contains { $0.contains("file box unsafe") }, "\(name): \(run.lines)")
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: hidden.path), [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: widely.path), [])
    }

    /// A new helper took the box over and says so (`hello`): a waiter asks it
    /// again on the same request with its `since`, a run holding its place
    /// with `holding`, as after a lost socket.
    func testANewHelperAtTheFileBoxIsAskedAgainWithSinceOrHolding() throws {
        let box = try LoadRunFileBoxDouble(box: root.appendingPathComponent("box"))
        defer { box.shutdown() }
        let asked = Counter()
        box.reply { request in
            guard request.type == "take_load_place" else { return .payload(["counted": .bool(true)]) }
            return asked.next() == 0 ? .payload(Self.queued(position: 1)) : .payload(Self.granted(place: 1))
        }
        let waiter = start(["--", "true"], box: boxPlace)
        XCTAssertTrue(box.wait { box.requests("take_load_place").count == 1 })
        let stem = try XCTUnwrap(box.requests.first?.stem)
        box.hello("1-2", to: stem)
        XCTAssertEqual(waiter.finish(), 0)
        let again = box.requests("take_load_place")
        XCTAssertEqual(again.count, 2)
        XCTAssertEqual(again.map(\.stem), [stem, stem])
        XCTAssertNotNil(again.last?.payload["since"])
        XCTAssertNil(again.last?.payload["holding"])

        let holderBox = try LoadRunFileBoxDouble(box: root.appendingPathComponent("box2"))
        defer { holderBox.shutdown() }
        let mark = work.appendingPathComponent("go")
        holderBox.reply { request in
            switch request.type {
            case "take_load_place":
                return request.payload["holding"] == nil
                    ? .payload(Self.granted(place: 1)) : .payload(Self.granted(place: 1, outcome: "holding"))
            default: return .payload(["counted": .bool(true)])
            }
        }
        let holder = start(
            ["--", "sh", "-c", "while [ ! -e '\(mark.path)' ]; do sleep 0.05; done"],
            box: LoadRunSettings.FileBox(parent: root.path, name: "box2"))
        XCTAssertTrue(holderBox.wait { holderBox.requests("load_place_locked").count == 1 })
        let held = try XCTUnwrap(holderBox.requests.first?.stem)
        holderBox.hello("3-4", to: held)
        XCTAssertTrue(holderBox.wait { holderBox.requests("take_load_place").count == 2 })
        FileManager.default.createFile(atPath: mark.path, contents: nil)
        XCTAssertEqual(holder.finish(), 0)
        let back = try XCTUnwrap(holderBox.requests("take_load_place").last)
        XCTAssertEqual(back.stem, held)
        XCTAssertEqual(back.payload["holding"], .object(["place": .number(1), "token": .string(Self.token)]))
    }

    /// The owner's stop comes into the box as it comes into the socket: the
    /// run ends as stopped, whatever its command's code.
    func testAStopInTheFileBoxEndsTheRunStopped() throws {
        let box = try LoadRunFileBoxDouble(box: root.appendingPathComponent("box"))
        defer { box.shutdown() }
        box.reply { request in
            request.type == "take_load_place" ? .payload(Self.granted(place: 1)) : .payload(["counted": .bool(true)])
        }

        let run = start(["--", "sh", "-c", "sleep 0.5; exit 0"], box: boxPlace)
        XCTAssertTrue(box.wait { box.requests("load_place_locked").count == 1 })
        box.send(event: ["outcome": .string("stop"), "by": .string("owner"), "kill": .bool(false)],
                 to: try XCTUnwrap(box.requests.first?.stem))

        XCTAssertEqual(run.finish(), LoadRunClient.stoppedCode)
        XCTAssertTrue(run.lines.contains("saqlume-run: stopped by the owner"), "\(run.lines)")
    }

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
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8), "saqlume-run: stopped by the owner\n")
        XCTAssertFalse(run.isFinished(after: 0.3), "the holder let go while its owner lived")

        ownerAlive.clear()
        XCTAssertEqual(run.finish(), 0)
        XCTAssertFalse(isLocked(place: 2))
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
        XCTAssertFalse(isLocked(place: 1), "the command holds the wrapper's lock")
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
            XCTAssertTrue(helper.wait(2) { !self.isLocked(place: 1) }, ending)
        }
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
        box: LoadRunSettings.FileBox? = nil
    ) -> Running {
        let options: LoadRunOptions
        do {
            options = try LoadRunOptions.parse(arguments)
        } catch {
            XCTFail(error.message)
            options = LoadRunOptions(label: nil, mode: .run(command: ["true"]))
        }
        return start(options, environment: extra, patience: patience, box: box)
    }

    /// The client on a thread of its own, every wait short.
    private func start(
        _ options: LoadRunOptions, environment extra: [String: String] = [:], patience: Double = 2,
        parentPID: @escaping @Sendable () -> pid_t = { getppid() }, box: LoadRunSettings.FileBox? = nil
    ) -> Running {
        let running = Running()
        let socket = helper.socketPath
        let placesPath = places.path
        var environment = ProcessInfo.processInfo.environment
        for name in environment.keys where name.hasPrefix("SAQLUME_RUN_") || name == "CODEX_THREAD_ID"
            || name == "CHECK_QUEUE_DIR" {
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
            settings.answerPatience = patience
            settings.retryEvery = 0.05
            settings.retryFor = 0.5
            settings.reconnectFor = 0.8
            settings.noteEvery = 0.2
            settings.ownerEvery = 0.05
            settings.parentPID = parentPID
            // A sandbox's refusal of the socket, as Codex's gives it: the run
            // goes to the file box.
            if let box {
                settings.connect = { _ in throw LoadRunLine.Failure.denied("Operation not permitted") }
                settings.fileBox = box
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
        Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("saqlume-run")
    }

    private var wrapperEnvironment: [String: String] {
        var environment = ProcessInfo.processInfo.environment
        for name in environment.keys where name.hasPrefix("SAQLUME_RUN_") || name == "CODEX_THREAD_ID" {
            environment[name] = nil
        }
        environment["CFFIXED_USER_HOME"] = root.path
        environment[SaqlumeRunMain.placesDirectoryVariable] = places.path
        environment["TMPDIR"] = temporary.path
        return environment
    }
}

/// A client's run, watched from the case.
private final class Running: @unchecked Sendable {
    let lines = Lines()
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
