import Foundation
import XCTest
#if canImport(os)
import os
#endif
@testable import SaqlumeCore

final class RoutineCommandRunnerTests: XCTestCase {
    private var folder: String!
    private var project: String!
    private var runner: RoutineCommandRunner!
    private var path: TerminalPath!
    private let asked = OSAllocatedUnfairLock(initialState: 0)

    override func setUpWithError() throws {
        folder = NSTemporaryDirectory() + "periodic-runner-\(UUID().uuidString)"
        project = folder + "/project"
        try FileManager.default.createDirectory(atPath: project, withIntermediateDirectories: true)
        let asked = self.asked
        path = TerminalPath(shell: "/bin/sh", patience: 1) { _, _, _ in
            asked.withLock { $0 += 1 }
            return TerminalPath.mark + "/usr/bin:/bin"
        }
        runner = RoutineCommandRunner(root: folder + "/logs", path: path, shell: "/bin/sh", keeper: { RoutineKeeperTests.keeper })
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(atPath: folder)
    }

    private func run(
        _ command: String, id: String = "84-1", state: Data? = nil, folder: String? = nil,
        timeout: TimeInterval = 10
    ) throws -> (RoutineCommandStart, RoutineCommandResult) {
        let done = expectation(description: "ended")
        let box = OSAllocatedUnfairLock<RoutineCommandResult?>(initialState: nil)
        let start = try XCTUnwrap(runner.start(
            RoutineCommandOrder(project: project, owner: .routine(.of("mail")), id: id, command: command, state: state, folder: folder)
        ) { result in
            box.withLock { $0 = result }
            done.fulfill()
        })
        wait(for: [done], timeout: timeout)
        return (start, try XCTUnwrap(box.withLock { $0 }))
    }

    /// Task 152: a run for while the owner is away asks the load desk for
    /// the idle class, and any command finds the wrapper the helper published.
    func testARunForWhileAwayAsksForTheIdleClassAndFindsTheWrapper() throws {
        let command = "echo \"[${SAQLUME_RUN_CLASS-none}] ${SAQLUME_RUN_BIN-none}\""
        var order = RoutineCommandOrder(project: project, owner: .routine(.of("mail")), id: "84-1", command: command)
        order.idle = true
        order.runBinary = "/opt/saqlume-run"
        let done = expectation(description: "ended")
        let box = OSAllocatedUnfairLock<RoutineCommandResult?>(initialState: nil)
        _ = try XCTUnwrap(runner.start(order) { result in
            box.withLock { $0 = result }
            done.fulfill()
        })
        wait(for: [done], timeout: 10)
        XCTAssertEqual(box.withLock { $0 }?.report, "[idle] /opt/saqlume-run")
        setenv("SAQLUME_RUN_CLASS", "idle", 1)
        defer { unsetenv("SAQLUME_RUN_CLASS") }
        // A session the window started is told SAQLUME_RUN_BIN itself; the
        // helper, which launchd starts, is not, and neither is this case.
        let inherited = ProcessInfo.processInfo.environment["SAQLUME_RUN_BIN"]
        unsetenv("SAQLUME_RUN_BIN")
        defer { if let inherited { setenv("SAQLUME_RUN_BIN", inherited, 1) } }
        let (_, plain) = try run(command, id: "84-2")
        XCTAssertEqual(plain.report, "[none] none", "the owner's run asks for no class, whatever the helper had")
    }

    /// What the run is for, under both names (task 383).
    func testACommandIsToldItsEvents() throws {
        var order = RoutineCommandOrder(
            project: project, owner: .routine(.of("mail")), id: "84-1",
            command: "echo \"$(cat \"$SAQLUME_ROUTINE_EVENTS\") $SAQLUME_ROUTINE_EVENT\"; "
                + "[ \"$SAQLUME_PERIODIC_EVENTS$SAQLUME_PERIODIC_EVENT\" "
                + "= \"$SAQLUME_ROUTINE_EVENTS$SAQLUME_ROUTINE_EVENT\" ]")
        order.events = Data(#"{"dropped":0}"#.utf8)
        order.event = "low_power_mode:ended"
        let done = expectation(description: "ended")
        let box = OSAllocatedUnfairLock<RoutineCommandResult?>(initialState: nil)
        _ = try XCTUnwrap(runner.start(order) { result in
            box.withLock { $0 = result }
            done.fulfill()
        })
        wait(for: [done], timeout: 10)
        XCTAssertEqual(box.withLock { $0 }?.report, #"{"dropped":0} low_power_mode:ended"#)
        XCTAssertEqual(box.withLock { $0 }?.outcome, .nothing)
    }

    func testAQuietCommandFindsNothingAndReportsItsLastLine() throws {
        let (start, result) = try run("echo first; echo; echo '  12 моделей, все зелёные  '; echo")
        XCTAssertEqual(result.outcome, .nothing)
        XCTAssertEqual(result.report, "12 моделей, все зелёные")
        XCTAssertNil(result.why)
        XCTAssertEqual(result.log, "84-1")
        XCTAssertEqual(start.log, runner.log(project: project, owner: "mail", id: "84-1"))
        let log = try String(contentsOfFile: start.log, encoding: .utf8)
        XCTAssertTrue(log.hasPrefix("first\n"))
        #if os(macOS)
        // Linux reads no process identity yet (task 109).
        XCTAssertEqual(start.identity?.pid, start.pid)
        #endif
    }

    /// A session's script (question 20 of task 84): `SAQLUME_ROUTINE_FOLDER`
    /// names the task's folder, and the script's command runs `run.sh` there.
    /// The command a routine was given before task 393 names the folder by
    /// `SAQLUME_PERIODIC_FOLDER`, and runs as before.
    func testTheScriptsCommandRunsTheScriptInTheTasksFolder() throws {
        let task = folder + "/project/.saqlume/tracker/84-mail"
        try FileManager.default.createDirectory(atPath: task, withIntermediateDirectories: true)
        try "echo \"script in $SAQLUME_ROUTINE_FOLDER\"\n".write(
            toFile: task + "/run.sh", atomically: false, encoding: .utf8)
        XCTAssertEqual(RoutineFormat.scriptCommand, #"sh "$SAQLUME_ROUTINE_FOLDER/run.sh""#)
        let (_, result) = try run(RoutineFormat.scriptCommand, folder: task)
        XCTAssertEqual(result.report, "script in " + task)
        let (_, before) = try run(#"sh "$SAQLUME_PERIODIC_FOLDER/run.sh""#, id: "84-2", folder: task)
        XCTAssertEqual(before.report, "script in " + task)
    }

    func testRunsInTheProjectWithItsVariablesAndTheTerminalsPath() throws {
        let (start, _) = try run(
            "pwd; echo \"$PATH\"; echo \"$SAQLUME_ROUTINE_KEY $SAQLUME_ROUTINE_RUN ${SAQLUME_ROUTINE_TASK-none}\"; "
                + "case \"$SAQLUME_ROUTINE_RESULT\" in */result) echo result-ok;; esac; "
                // Each under its name before task 393 too, the same.
                + "[ \"$SAQLUME_PERIODIC_KEY $SAQLUME_PERIODIC_RUN $SAQLUME_PERIODIC_RESULT $SAQLUME_PERIODIC_STATE\" = "
                + "\"$SAQLUME_ROUTINE_KEY $SAQLUME_ROUTINE_RUN $SAQLUME_ROUTINE_RESULT $SAQLUME_ROUTINE_STATE\" ] "
                + "&& echo former-ok")
        let lines = try String(contentsOfFile: start.log, encoding: .utf8).split(separator: "\n")
        let real = try XCTUnwrap(realpath(project, nil).map { String(cString: $0) })
        XCTAssertEqual(lines.first.map(String.init), real)
        XCTAssertEqual(lines.dropFirst().first, "/usr/bin:/bin")
        XCTAssertEqual(lines.dropFirst(2).first, "mail 84-1 none", "the key, no number (task 426)")
        XCTAssertEqual(lines.dropFirst(3).first, "result-ok")
        XCTAssertEqual(lines.dropFirst(4).first, "former-ok")
    }

    func testTheResultFileSaysTheOutcome() throws {
        let next = RoutineFormat.stamp(Date().addingTimeInterval(3600), zone: .current)
        let (_, result) = try run("""
            printf 'outcome: found\\nreport: 2 новых issue\\nnext: \(next)\\nreason: ночью тихо\\n' \
              > "$SAQLUME_PERIODIC_RESULT"; echo noise
            """)
        XCTAssertEqual(result.outcome, .found)
        XCTAssertEqual(result.report, "2 новых issue")
        XCTAssertEqual(result.next.map { RoutineFormat.stamp($0, zone: .current) }, next)
        XCTAssertEqual(result.reason, "ночью тихо")
    }

    func testASlipInTheResultFileFailsTheRun() throws {
        let (_, misspelt) = try run("echo 'outcom: found' > \"$SAQLUME_PERIODIC_RESULT\"; echo last")
        XCTAssertEqual(misspelt.outcome, .failed)
        XCTAssertEqual(misspelt.why, "bad result")
        XCTAssertEqual(misspelt.report, "last")
        let (_, past) = try run(
            "echo 'next: 2020-01-01T00:00:00+00:00' > \"$SAQLUME_PERIODIC_RESULT\"", id: "84-2")
        XCTAssertEqual(past.why, "bad result", "a shift into the past")
    }

    func testAnExitOrASignalIsAFailure() throws {
        let (_, exited) = try run("echo broke; exit 3")
        XCTAssertEqual(exited.outcome, .failed)
        XCTAssertEqual(exited.why, "exit 3")
        XCTAssertEqual(exited.report, "broke")
        let (_, killed) = try run("kill -9 $$", id: "84-2")
        XCTAssertEqual(killed.why, "signal 9")
    }

    /// A review's runner (task 390): its commands are told their run under
    /// a family of their own, with no periodic task's, get the variables
    /// of their order, and the result says the exit.
    func testARunnerOfItsOwnFamilyGivesTheOrdersVariablesAndTheExit() throws {
        runner = RoutineCommandRunner(
            root: folder + "/review-runs", path: path, shell: "/bin/sh", keeper: { RoutineKeeperTests.keeper },
            families: ["SAQLUME_REVIEW_"])
        var order = RoutineCommandOrder(
            project: project, owner: .task(84), id: "84-1",
            command: "echo \"$SAQLUME_REVIEW_TASK ${SAQLUME_REVIEW_KEY-none} ${SAQLUME_ROUTINE_TASK-none} "
                + "${SAQLUME_PERIODIC_TASK-none} $LOGIN\"; exit 4")
        order.environment = ["LOGIN": "/вход"]
        let done = expectation(description: "ended")
        let box = OSAllocatedUnfairLock<RoutineCommandResult?>(initialState: nil)
        let start = try XCTUnwrap(runner.start(order) { result in
            box.withLock { $0 = result }
            done.fulfill()
        })
        wait(for: [done], timeout: 10)
        let result = try XCTUnwrap(box.withLock { $0 })
        XCTAssertEqual(result.code, 4)
        XCTAssertEqual(result.report, "84 none none none /вход")
        XCTAssertTrue(start.log.hasPrefix(folder + "/review-runs/"), start.log)
        let (_, ok) = try run("true", id: "84-2")
        XCTAssertEqual(ok.code, 0)
    }

    func testACommandNotFoundAsksForThePathAgain() throws {
        _ = try run("true")
        XCTAssertEqual(asked.withLock { $0 }, 1)
        _ = try run("no-such-tool-\(UUID().uuidString)", id: "84-2")
        _ = try run("true", id: "84-3")
        XCTAssertEqual(asked.withLock { $0 }, 2, "asked again after exit 127")
    }

    func testTheCommandGetsTheMemoryAndGivesItBack() throws {
        let (_, result) = try run(
            "cat \"$SAQLUME_PERIODIC_STATE\"; echo '{\"seen\":[1,2]}' > \"$SAQLUME_PERIODIC_STATE\"",
            state: Data(#"{"seen":[1]}"#.utf8))
        XCTAssertEqual(result.report, #"{"seen":[1]}"#)
        XCTAssertEqual(result.state.map { String(decoding: $0, as: UTF8.self) }, "{\"seen\":[1,2]}\n")
        let (_, broken) = try run("echo nope > \"$SAQLUME_PERIODIC_STATE\"", id: "84-2")
        XCTAssertNil(broken.state, "memory that is no JSON is not taken back")
    }

    /// The shell waits on its child by pid: should it hear the child's end
    /// before its own TERM, that answers 143 too, where a bare `wait` says 0
    /// (RunTreeStopTests keeps the order of the two).
    func testStoppingTheTreeEndsACommandAndWhatItStarted() throws {
        let done = expectation(description: "ended")
        let box = OSAllocatedUnfairLock<RoutineCommandResult?>(initialState: nil)
        let marker = folder + "/child"
        let start = try XCTUnwrap(runner.start(
            RoutineCommandOrder(
                project: project, owner: .routine(.of("mail")), id: "84-1",
                command: "sleep 60 & echo $! > \(marker); wait $!")
        ) { result in
            box.withLock { $0 = result }
            done.fulfill()
        })
        var child: pid_t = 0
        for _ in 0..<200 where child == 0 {
            child = (try? String(contentsOfFile: marker, encoding: .utf8))
                .flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0
            if child == 0 { usleep(20_000) }
        }
        XCTAssertGreaterThan(child, 0)
        XCTAssertTrue(RoutineCommandRunner.running(try XCTUnwrap(start.identity)))
        runner.stop(try XCTUnwrap(start.identity), grace: 1)
        wait(for: [done], timeout: 10)
        XCTAssertEqual(box.withLock { $0 }?.why, "signal 15")
        XCTAssertFalse(RoutineCommandRunner.running(try XCTUnwrap(start.identity)))
        var gone = false
        for _ in 0..<100 where !gone {
            gone = kill(child, 0) != 0
            if !gone { usleep(20_000) }
        }
        XCTAssertTrue(gone, "the command's child outlived the stop")
    }

    func testMacOSRefusingSomethingIsSeenInTheOutput() throws {
        let (_, result) = try run("echo 'ls: Documents: Operation not permitted' >&2; exit 1")
        XCTAssertTrue(result.denied)
        let (_, plain) = try run("exit 1", id: "84-2")
        XCTAssertFalse(plain.denied)
    }

    func testTheLogKeepsItsHeadAndItsTail() throws {
        let path = folder + "/capped.log"
        let log = try XCTUnwrap(RoutineLog(path: path, head: 10, tail: 6))
        log.write(Data("0123456789".utf8))
        log.write(Data("abcdefgh".utf8))
        log.write(Data("XYZ".utf8))
        log.close()
        XCTAssertEqual(
            try String(contentsOfFile: path, encoding: .utf8),
            "0123456789\n… 5 bytes left out …\nfghXYZ")
    }

    /// The helper's own line stands on a line of its own, and is nothing of
    /// the command's.
    func testTheHelpersNoteIsALineOfItsOwn() throws {
        let path = folder + "/note.log"
        let log = try XCTUnwrap(RoutineLog(path: path))
        log.write(Data("half".utf8))
        RoutineLog.note("paused by the owner", path: path)
        RoutineLog.note("went on after 1m00s", path: path)
        log.write(Data("done\n".utf8))
        log.close()
        log.write(Data("late\n".utf8))
        RoutineLog.note("no log there", path: path + ".gone")
        XCTAssertFalse(FileManager.default.fileExists(atPath: path + ".gone"))
        XCTAssertEqual(
            try String(contentsOfFile: path, encoding: .utf8),
            "half\nsaqlume: paused by the owner\nsaqlume: went on after 1m00s\ndone\n")
    }

    func testADenialSplitAcrossWritesIsSeen() throws {
        let log = try XCTUnwrap(RoutineLog(path: folder + "/split.log"))
        log.write(Data("Operation not".utf8))
        XCTAssertFalse(log.sawDenial)
        log.write(Data(" permitted\n".utf8))
        XCTAssertTrue(log.sawDenial)
        log.close()
    }

    func testATaskKeepsItsThirtyNewestLogs() throws {
        let logs = runner.folder(project: project, owner: "mail")
        try FileManager.default.createDirectory(atPath: logs, withIntermediateDirectories: true)
        for index in 1...33 {
            let file = logs + "/84-\(index).log"
            FileManager.default.createFile(atPath: file, contents: Data())
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: TimeInterval(1_000_000 + index))],
                ofItemAtPath: file)
        }
        RoutineCommandRunner.prune([logs])
        let left = try FileManager.default.contentsOfDirectory(atPath: logs).sorted()
        XCTAssertEqual(left.count, 30)
        XCTAssertFalse(left.contains("84-1.log"))
        XCTAssertFalse(left.contains("84-3.log"))
        XCTAssertTrue(left.contains("84-4.log"))
    }

    // MARK: - The logs of before task 393

    /// A runner whose root is named as the helper's, and its folder of task
    /// 84 under the root of before task 393.
    private func runnerBeside() throws -> (RoutineCommandRunner, old: String, new: String) {
        let made = RoutineCommandRunner(
            root: folder + "/" + RoutineCommandRunner.rootName, path: path, shell: "/bin/sh",
            keeper: { RoutineKeeperTests.keeper })
        XCTAssertEqual(made.formerRoot, folder + "/periodic-runs")
        let new = made.folder(project: project, owner: "mail")
        let old = new.replacingOccurrences(of: made.root, with: try XCTUnwrap(made.formerRoot))
        try FileManager.default.createDirectory(atPath: old, withIntermediateDirectories: true)
        return (made, old, new)
    }

    private func text(_ path: String) -> String? { try? String(contentsOfFile: path, encoding: .utf8) }

    func testTheLogsOfBeforeAreFoundThenMovedAndTheirRootGoes() throws {
        let (runner, old, new) = try runnerBeside()
        try "one\n".write(toFile: old + "/84-1.log", atomically: false, encoding: .utf8)
        try "two\n".write(toFile: old + "/84-2.log", atomically: false, encoding: .utf8)
        XCTAssertEqual(runner.log(project: project, owner: "mail", id: "84-1"), old + "/84-1.log")
        XCTAssertEqual(runner.log(project: project, owner: "mail", id: "84-9"), new + "/84-9.log", "a new one's place")
        runner.moveFormerLogs()
        XCTAssertEqual(text(new + "/84-1.log"), "one\n")
        XCTAssertEqual(text(new + "/84-2.log"), "two\n")
        XCTAssertEqual(runner.log(project: project, owner: "mail", id: "84-1"), new + "/84-1.log")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder + "/periodic-runs"), "the empty root goes")
        // A root of another name has none.
        XCTAssertNil(self.runner.formerRoot)
    }

    /// A run's folder stays with its log, held or not: its keeper writes by
    /// the path its order names. Its log is found there, the task is busy
    /// while it goes, and once the run is forgotten its log moves.
    func testARunsFolderOfBeforeStaysWithItsLogAndIsFound() throws {
        let (runner, old, new) = try runnerBeside()
        for id in ["84-1", "84-3", "84-4"] {
            try "\(id)\n".write(toFile: old + "/\(id).log", atomically: false, encoding: .utf8)
        }
        let going = RoutineRunFolder(path: old + "/" + RoutineRunFolder.prefix + "84-3")
        let ended = RoutineRunFolder(path: old + "/" + RoutineRunFolder.prefix + "84-4")
        for work in [going, ended] { try FileManager.default.createDirectory(atPath: work.path, withIntermediateDirectories: true) }
        let held = try XCTUnwrap(going.hold())
        defer { close(held) }
        going.write(RoutineRunOrder(
            project: project, owner: .routine(.of("mail")), title: "Почта", id: "84-3", shell: "/bin/sh", command: "true",
            log: old + "/84-3.log", boot: nil))
        XCTAssertEqual(runner.kept().map(\.id), ["84-3"], "a helper's start takes it up")
        runner.moveFormerLogs()
        XCTAssertEqual(text(new + "/84-1.log"), "84-1\n")
        XCTAssertEqual(text(old + "/84-3.log"), "84-3\n")
        XCTAssertEqual(text(old + "/84-4.log"), "84-4\n")
        XCTAssertEqual(runner.log(project: project, owner: "mail", id: "84-3"), old + "/84-3.log")
        XCTAssertTrue(runner.isBusy(project: project, owner: "mail"))

        runner.forget(project: project, owner: "mail", id: "84-4")
        XCTAssertFalse(FileManager.default.fileExists(atPath: ended.path))
        runner.moveFormerLogs()
        XCTAssertEqual(text(new + "/84-4.log"), "84-4\n")
        XCTAssertTrue(FileManager.default.fileExists(atPath: old), "the run going keeps its folder")
    }

    func testATasksLogsAreCountedUnderBothRoots() throws {
        let (runner, old, new) = try runnerBeside()
        try FileManager.default.createDirectory(atPath: new, withIntermediateDirectories: true)
        for index in 1...33 {
            let file = (index <= 20 ? old : new) + "/84-\(index).log"
            FileManager.default.createFile(atPath: file, contents: Data())
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: TimeInterval(1_000_000 + index))], ofItemAtPath: file)
        }
        runner.prune(project: project, owner: "mail")
        let left = try FileManager.default.contentsOfDirectory(atPath: old).count
            + FileManager.default.contentsOfDirectory(atPath: new).count
        XCTAssertEqual(left, 30)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old + "/84-3.log"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: old + "/84-4.log"))
    }

    /// The prints of before task 393 are read while the new file is not
    /// there: a command the owner allowed is not asked again. The first
    /// write takes the new file, and the old goes.
    func testThePrintsOfBeforeAreReadUntilTheNewFileIsWritten() throws {
        let new = URL(fileURLWithPath: folder + "/routine-prints.json")
        let old = URL(fileURLWithPath: folder + "/periodic-prints.json")
        let before = RoutinePrints(url: old)
        before.set(project: project, routineKey: .of("mail"), print: "mail")
        var prints = RoutinePrints(url: new, formerURL: old)
        XCTAssertTrue(prints.matches(project: project, routineKey: .of("mail"), print: "mail"))
        prints.set(project: project, routineKey: .of("bank"), print: "bank")
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        prints = RoutinePrints(url: new, formerURL: old)
        XCTAssertTrue(prints.matches(project: project, routineKey: .of("mail"), print: "mail"), "carried into the new file")
        XCTAssertTrue(prints.matches(project: project, routineKey: .of("bank"), print: "bank"))

        // With the new file there, an old one beside it is not read.
        RoutinePrints(url: old).set(project: project, routineKey: .of("old"), print: "stale")
        prints = RoutinePrints(url: new, formerURL: old)
        XCTAssertFalse(prints.matches(project: project, routineKey: .of("old"), print: "stale"))
    }
}
