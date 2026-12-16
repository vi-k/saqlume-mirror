import Foundation
import XCTest
#if canImport(os)
import os
#endif
@testable import SaqlumeCore

final class PeriodicCommandRunnerTests: XCTestCase {
    private var folder: String!
    private var project: String!
    private var runner: PeriodicCommandRunner!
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
        runner = PeriodicCommandRunner(root: folder + "/logs", path: path, shell: "/bin/sh", keeper: { PeriodicKeeperTests.keeper })
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(atPath: folder)
    }

    private func run(
        _ command: String, id: String = "84-1", state: Data? = nil, folder: String? = nil,
        timeout: TimeInterval = 10
    ) throws -> (PeriodicCommandStart, PeriodicCommandResult) {
        let done = expectation(description: "ended")
        let box = OSAllocatedUnfairLock<PeriodicCommandResult?>(initialState: nil)
        let start = try XCTUnwrap(runner.start(
            PeriodicCommandOrder(project: project, number: 84, id: id, command: command, state: state, folder: folder)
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
        var order = PeriodicCommandOrder(project: project, number: 84, id: "84-1", command: command)
        order.idle = true
        order.runBinary = "/opt/saqlume-run"
        let done = expectation(description: "ended")
        let box = OSAllocatedUnfairLock<PeriodicCommandResult?>(initialState: nil)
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

    func testAQuietCommandFindsNothingAndReportsItsLastLine() throws {
        let (start, result) = try run("echo first; echo; echo '  12 моделей, все зелёные  '; echo")
        XCTAssertEqual(result.outcome, .nothing)
        XCTAssertEqual(result.report, "12 моделей, все зелёные")
        XCTAssertNil(result.why)
        XCTAssertEqual(result.log, "84-1")
        XCTAssertEqual(start.log, runner.log(project: project, number: 84, id: "84-1"))
        let log = try String(contentsOfFile: start.log, encoding: .utf8)
        XCTAssertTrue(log.hasPrefix("first\n"))
        #if os(macOS)
        // Linux reads no process identity yet (task 109).
        XCTAssertEqual(start.identity?.pid, start.pid)
        #endif
    }

    /// A session's script (question 20 of task 84): `SAQLUME_PERIODIC_FOLDER`
    /// names the task's folder, and the script's command runs `run.sh` there.
    func testTheScriptsCommandRunsTheScriptInTheTasksFolder() throws {
        let task = folder + "/project/.tracker/84-mail"
        try FileManager.default.createDirectory(atPath: task, withIntermediateDirectories: true)
        try "echo \"script in $SAQLUME_PERIODIC_FOLDER\"\n".write(
            toFile: task + "/run.sh", atomically: false, encoding: .utf8)
        let (_, result) = try run(PeriodicFormat.scriptCommand, folder: task)
        XCTAssertEqual(result.report, "script in " + task)
    }

    func testRunsInTheProjectWithItsVariablesAndTheTerminalsPath() throws {
        let (start, _) = try run(
            "pwd; echo \"$PATH\"; echo \"$SAQLUME_PERIODIC_TASK $SAQLUME_PERIODIC_RUN\"; "
                + "case \"$SAQLUME_PERIODIC_RESULT\" in */result) echo result-ok;; esac")
        let lines = try String(contentsOfFile: start.log, encoding: .utf8).split(separator: "\n")
        let real = try XCTUnwrap(realpath(project, nil).map { String(cString: $0) })
        XCTAssertEqual(lines.first.map(String.init), real)
        XCTAssertEqual(lines.dropFirst().first, "/usr/bin:/bin")
        XCTAssertEqual(lines.dropFirst(2).first, "84 84-1")
        XCTAssertEqual(lines.dropFirst(3).first, "result-ok")
    }

    func testTheResultFileSaysTheOutcome() throws {
        let next = PeriodicFormat.stamp(Date().addingTimeInterval(3600), zone: .current)
        let (_, result) = try run("""
            printf 'outcome: found\\nreport: 2 новых issue\\nnext: \(next)\\nreason: ночью тихо\\n' \
              > "$SAQLUME_PERIODIC_RESULT"; echo noise
            """)
        XCTAssertEqual(result.outcome, .found)
        XCTAssertEqual(result.report, "2 новых issue")
        XCTAssertEqual(result.next.map { PeriodicFormat.stamp($0, zone: .current) }, next)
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

    #if os(macOS)
    func testStoppingTheTreeEndsACommandAndWhatItStarted() throws {
        let done = expectation(description: "ended")
        let box = OSAllocatedUnfairLock<PeriodicCommandResult?>(initialState: nil)
        let marker = folder + "/child"
        let start = try XCTUnwrap(runner.start(
            PeriodicCommandOrder(
                project: project, number: 84, id: "84-1",
                command: "sleep 60 & echo $! > \(marker); wait")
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
        XCTAssertTrue(PeriodicCommandRunner.running(try XCTUnwrap(start.identity)))
        runner.stop(try XCTUnwrap(start.identity), grace: 1)
        wait(for: [done], timeout: 10)
        XCTAssertEqual(box.withLock { $0 }?.why, "signal 15")
        XCTAssertFalse(PeriodicCommandRunner.running(try XCTUnwrap(start.identity)))
        var gone = false
        for _ in 0..<100 where !gone {
            gone = kill(child, 0) != 0
            if !gone { usleep(20_000) }
        }
        XCTAssertTrue(gone, "the command's child outlived the stop")
    }
    #endif

    func testMacOSRefusingSomethingIsSeenInTheOutput() throws {
        let (_, result) = try run("echo 'ls: Documents: Operation not permitted' >&2; exit 1")
        XCTAssertTrue(result.denied)
        let (_, plain) = try run("exit 1", id: "84-2")
        XCTAssertFalse(plain.denied)
    }

    func testTheLogKeepsItsHeadAndItsTail() throws {
        let path = folder + "/capped.log"
        let log = try XCTUnwrap(PeriodicLog(path: path, head: 10, tail: 6))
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
        let log = try XCTUnwrap(PeriodicLog(path: path))
        log.write(Data("half".utf8))
        PeriodicLog.note("paused by the owner", path: path)
        PeriodicLog.note("went on after 1m00s", path: path)
        log.write(Data("done\n".utf8))
        log.close()
        log.write(Data("late\n".utf8))
        PeriodicLog.note("no log there", path: path + ".gone")
        XCTAssertFalse(FileManager.default.fileExists(atPath: path + ".gone"))
        XCTAssertEqual(
            try String(contentsOfFile: path, encoding: .utf8),
            "half\nsaqlume: paused by the owner\nsaqlume: went on after 1m00s\ndone\n")
    }

    func testADenialSplitAcrossWritesIsSeen() throws {
        let log = try XCTUnwrap(PeriodicLog(path: folder + "/split.log"))
        log.write(Data("Operation not".utf8))
        XCTAssertFalse(log.sawDenial)
        log.write(Data(" permitted\n".utf8))
        XCTAssertTrue(log.sawDenial)
        log.close()
    }

    func testATaskKeepsItsThirtyNewestLogs() throws {
        let logs = runner.folder(project: project, number: 84)
        try FileManager.default.createDirectory(atPath: logs, withIntermediateDirectories: true)
        for index in 1...33 {
            let file = logs + "/84-\(index).log"
            FileManager.default.createFile(atPath: file, contents: Data())
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: TimeInterval(1_000_000 + index))],
                ofItemAtPath: file)
        }
        PeriodicCommandRunner.prune(logs)
        let left = try FileManager.default.contentsOfDirectory(atPath: logs).sorted()
        XCTAssertEqual(left.count, 30)
        XCTAssertFalse(left.contains("84-1.log"))
        XCTAssertFalse(left.contains("84-3.log"))
        XCTAssertTrue(left.contains("84-4.log"))
    }
}
