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

/// A periodic command's keeper (task 357), the real `saqlume-run --keep`:
/// the run outlives whoever started it, and the next one to look finds it
/// going or ended as it ended.
final class RoutineKeeperTests: XCTestCase {
    static var keeper: String {
        testProductsDirectory.appendingPathComponent("saqlume-run").path
    }

    private var folder: String!
    private var project: String!
    private var strays: [pid_t] = []

    override func setUpWithError() throws {
        folder = NSTemporaryDirectory() + "periodic-keeper-\(UUID().uuidString)"
        project = folder + "/project"
        try FileManager.default.createDirectory(atPath: project, withIntermediateDirectories: true)
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: Self.keeper), "\(Self.keeper) is not built")
    }

    override func tearDownWithError() throws {
        for pid in strays { Libc.kill(pid, SIGKILL) }
        try? FileManager.default.removeItem(atPath: folder)
    }

    /// A runner as each helper makes one.
    private func makeRunner(shell: String = "/bin/sh", boot: String? = "boot-1") -> RoutineCommandRunner {
        RoutineCommandRunner(
            root: folder + "/logs",
            path: TerminalPath(shell: "/bin/sh", patience: 1) { _, _, _ in TerminalPath.mark + "/usr/bin:/bin" },
            shell: shell, keeper: { Self.keeper }, boot: { boot })
    }

    private func order(_ command: String, id: String = "84-1") -> RoutineCommandOrder {
        RoutineCommandOrder(project: project, owner: .routine(.of("mail")), id: id, command: command, title: "Почта")
    }

    private func work(_ runner: RoutineCommandRunner, id: String = "84-1") -> RoutineRunFolder {
        RoutineRunFolder(
            path: runner.folder(project: project, owner: "mail") + "/" + RoutineRunFolder.prefix + id)
    }

    private func waitFor(_ seconds: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            usleep(20_000)
        }
        return condition()
    }

    private func text(_ path: String) -> String { (try? String(contentsOfFile: path, encoding: .utf8)) ?? "" }

    /// The keeper's pid: the parent of the command.
    private func parent(of pid: pid_t) throws -> pid_t {
        #if os(macOS)
        let processes = try LibprocProcessProvider().snapshot()
        return try XCTUnwrap(processes.first { $0.identity.pid == pid }?.parentPID)
        #else
        // The helper reads no process table on Linux yet (task 109); the
        // case reads the parent itself: the fourth field of `stat`, past the
        // name in parentheses.
        let stat = try String(contentsOfFile: "/proc/\(pid)/stat", encoding: .utf8)
        let fields = try XCTUnwrap(stat.range(of: ")", options: .backwards)).upperBound
        return try XCTUnwrap(pid_t(stat[fields...].split(separator: " ")[1]))
        #endif
    }

    // MARK: - The next helper

    /// The run goes on, and the runner of the next helper finds it, watches
    /// it and has its end.
    func testTheNextRunnerTakesUpARunThatGoes() throws {
        let first = makeRunner()
        let gate = folder + "/gate"
        let started = try XCTUnwrap(first.start(
            order("echo before; while [ ! -e '\(gate)' ]; do sleep 0.05; done; echo after; exit 3")) { _ in })
        strays.append(started.pid)
        let memory = RoutineRunMemory(
            by: .owner, whenAway: true, say: AwayRunSay(), plan: AwayPlan(), pausedAt: nil, saidBy: nil,
            stoodAt: nil, cannotStand: false, stopping: false, interrupting: nil, begun: true, worked: 7,
            workedTo: 100, counting: true)
        first.remember(memory, project: project, owner: "mail", id: "84-1")

        let second = makeRunner()
        let kept = second.kept()
        XCTAssertEqual(kept.map(\.id), ["84-1"])
        let found = try XCTUnwrap(kept.first)
        XCTAssertEqual(found.title, "Почта")
        XCTAssertEqual(found.project, project)
        XCTAssertTrue(second.isBusy(project: project, owner: "mail"))

        let done = expectation(description: "ended")
        let box = OSAllocatedUnfairLock<RoutineCommandResult?>(initialState: nil)
        let adoption = second.adopt(found) { result in
            box.withLock { $0 = result }
            done.fulfill()
        }
        XCTAssertEqual(adoption, .going(started, memory))
        XCTAssertTrue(waitFor { self.text(found.log) == "before\n" })
        second.note(RoutineDesk.tookOver, log: found.log)
        FileManager.default.createFile(atPath: gate, contents: nil)
        wait(for: [done], timeout: 10)
        let result = try XCTUnwrap(box.withLock { $0 })
        XCTAssertEqual(result.why, "exit 3")
        XCTAssertEqual(result.report, "after")
        XCTAssertNotNil(result.at)
        XCTAssertEqual(text(found.log), "before\nsaqlume: a new helper took the run over\nafter\n")
        XCTAssertFalse(second.isBusy(project: project, owner: "mail"))

        // The end stays in the folder until the tracker has it.
        XCTAssertEqual(second.kept().map(\.id), ["84-1"])
        second.forget(project: project, owner: "mail", id: "84-1")
        XCTAssertEqual(second.kept(), [])
        XCTAssertEqual(text(found.log).isEmpty, false, "the log outlives the folder")
    }

    /// Ended with no helper there: the result is the command's own, at the
    /// time it ended.
    func testACommandThatEndedWithNoHelperHasItsOwnEnd() throws {
        let first = makeRunner()
        let done = expectation(description: "ended")
        _ = try XCTUnwrap(first.start(order("""
            printf 'outcome: found\\nreport: 2 письма\\n' > "$SAQLUME_PERIODIC_RESULT"
            echo '{"n":2}' > "$SAQLUME_PERIODIC_STATE"
            """)) { _ in done.fulfill() })
        wait(for: [done], timeout: 10)
        let ended = try XCTUnwrap(work(first).end?.at)
        usleep(300_000)

        let second = makeRunner()
        guard case let .ended(result, _) = second.adopt(try XCTUnwrap(second.kept().first), ended: { _ in }) else {
            return XCTFail("a run that ended is not going")
        }
        XCTAssertEqual(result.outcome, .found)
        XCTAssertEqual(result.report, "2 письма")
        XCTAssertEqual(result.state.map { String(decoding: $0, as: UTF8.self) }, "{\"n\":2}\n")
        XCTAssertEqual(result.at, ended)
    }

    /// A keeper killed from outside took the command's end with it: what is
    /// left of the command is stopped, and the run says so.
    func testAKilledKeeperFailsTheRunAndItsCommandGoes() throws {
        let first = makeRunner()
        let done = expectation(description: "ended")
        let box = OSAllocatedUnfairLock<RoutineCommandResult?>(initialState: nil)
        let started = try XCTUnwrap(first.start(order("exec sleep 300")) { result in
            box.withLock { $0 = result }
            done.fulfill()
        })
        strays.append(started.pid)
        Libc.kill(try parent(of: started.pid), SIGKILL)
        wait(for: [done], timeout: 10)
        XCTAssertEqual(box.withLock { $0 }?.outcome, .failed)
        XCTAssertEqual(box.withLock { $0 }?.why, "command gone")
        XCTAssertTrue(waitFor { ProcessIdentity.current(started.pid) == nil }, "the command was left behind")
    }

    /// The Mac restarted: nothing is stopped — another process may have the
    /// pid now — and the run says why.
    func testARunOfAnotherBootIsLostWithTheMac() throws {
        let runner = makeRunner(boot: "boot-2")
        let work = work(runner)
        try FileManager.default.createDirectory(atPath: work.path, withIntermediateDirectories: true)
        let stranger = try XCTUnwrap(SpawnedProcess.spawn(
            "/bin/sleep", ["300"], folder: "/", environment: [:], output: STDOUT_FILENO, errors: STDERR_FILENO))
        strays.append(stranger)
        work.write(RoutineRunOrder(
            project: project, owner: .routine(.of("mail")), title: "Почта", id: "84-1", shell: "/bin/sh", command: "true",
            log: runner.log(project: project, owner: "mail", id: "84-1"), boot: "boot-1"))
        work.write(RoutineRunStarted(pid: stranger, identity: ProcessIdentity.current(stranger)))
        guard case let .ended(result, _) = runner.adopt(try XCTUnwrap(runner.kept().first), ended: { _ in }) else {
            return XCTFail("no run outlives the boot")
        }
        XCTAssertEqual(result.why, "mac restarted")
        #if os(macOS)
        XCTAssertNotNil(ProcessIdentity.current(stranger))
        #else
        // No process identity on Linux yet (task 109): the stranger, a child
        // of this process, has not ended.
        var status: Int32 = 0
        XCTAssertEqual(waitpid(stranger, &status, WNOHANG), 0)
        #endif
    }

    /// A folder written by a build whose format this one does not know is
    /// not read by guess.
    func testAFolderOfAnotherVersionIsNoRun() throws {
        let runner = makeRunner()
        let work = work(runner)
        try FileManager.default.createDirectory(atPath: work.path, withIntermediateDirectories: true)
        var order = RoutineRunOrder(
            project: project, owner: .routine(.of("mail")), title: "", id: "84-1", shell: "/bin/sh", command: "true", log: "",
            boot: nil)
        order.version = RoutineRunOrder.version + 1
        work.write(order)
        XCTAssertEqual(runner.kept(), [])
    }

    // MARK: - The keeper

    /// What the command left behind goes on after it: its output has where to
    /// go, and the run does not wait for it.
    func testWhatTheCommandLeftBehindIsNotKilledByItsOutput() throws {
        let runner = makeRunner()
        let note = folder + "/left"
        let done = expectation(description: "ended")
        let begun = Date()
        _ = try XCTUnwrap(runner.start(
            order("(sleep 4; echo late; echo later; echo alive > '\(note)') & echo done")) { _ in done.fulfill() })
        wait(for: [done], timeout: 10)
        XCTAssertLessThan(Date().timeIntervalSince(begun), 3.9, "the end waited for what was left behind")
        XCTAssertEqual(work(runner).end?.lastLine, "done")
        XCTAssertTrue(waitFor { self.text(note) == "alive\n" }, "its output ended it")
        XCTAssertEqual(text(runner.log(project: project, owner: "mail", id: "84-1")), "done\n")
    }

    /// One keeper per folder: a second leaves it as it is.
    func testASecondKeeperOfAFolderDoesNothing() throws {
        let runner = makeRunner()
        let started = try XCTUnwrap(runner.start(order("exec sleep 300")) { _ in })
        strays.append(started.pid)
        let before = work(runner).started
        let second = try XCTUnwrap(SpawnedProcess.spawn(
            Self.keeper, ["--keep", work(runner).path], folder: "/", environment: [:], output: STDOUT_FILENO,
            errors: STDERR_FILENO))
        XCTAssertEqual(SpawnedProcess.wait(second), 1)
        XCTAssertEqual(work(runner).started, before)
        XCTAssertTrue(work(runner).isHeld)
    }

    func testAShellThatIsNotThereStartsNothingAndLeavesNoFolder() {
        let runner = makeRunner(shell: "/no/such/shell")
        XCTAssertNil(runner.start(order("true")) { _ in XCTFail("nothing started") })
        XCTAssertFalse(FileManager.default.fileExists(atPath: work(runner).path))
    }

    /// The keeper is no part of the run's tree: a stop from the command down
    /// leaves it to write how the command ended.
    func testTheKeeperIsInAGroupOfItsOwn() throws {
        let runner = makeRunner()
        let started = try XCTUnwrap(runner.start(order("exec sleep 300")) { _ in })
        strays.append(started.pid)
        let keeper = try parent(of: started.pid)
        XCTAssertEqual(getpgid(keeper), keeper)
        XCTAssertEqual(getpgid(started.pid), started.pid)
        XCTAssertNotEqual(keeper, getpid())
    }
}
