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

/// One way a command's tree goes out: TERM to the whole tree by a fresh
/// table, KILL to what still lives after the grace. A kill of the command's
/// group alone did not reach a child with a group of its own — the worlds of
/// a model checker run under `set -m` — and left it on every core.
final class RunTreeStopTests: XCTestCase {
    private var folder: String!
    private var runner: RoutineCommandRunner!
    private var strays: [pid_t] = []

    override func setUpWithError() throws {
        folder = NSTemporaryDirectory() + "run-tree-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder + "/project", withIntermediateDirectories: true)
        let path = TerminalPath(shell: "/bin/sh", patience: 1) { _, _, _ in TerminalPath.mark + "/usr/bin:/bin" }
        runner = RoutineCommandRunner(root: folder + "/logs", path: path, shell: "/bin/sh", keeper: { RoutineKeeperTests.keeper })
    }

    override func tearDownWithError() throws {
        for pid in strays { Libc.kill(pid, SIGKILL) }
        try? FileManager.default.removeItem(atPath: folder)
    }

    private func alive(_ pid: pid_t) -> Bool { ProcessIdentity.current(pid) != nil }

    private func waitFor(_ seconds: TimeInterval, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            usleep(50_000)
        }
        return condition()
    }

    func testAChildWithAGroupOfItsOwnGoesOutWithTheCommand() throws {
        let note = folder + "/child"
        let ended = expectation(description: "ended")
        // bash: Ubuntu's sh, dash, gives no groups without a terminal.
        let script = folder + "/groups.sh"
        try "set -m; (trap '' TERM; exec sleep 300) & echo $! > '\(note)'; wait"
            .write(toFile: script, atomically: true, encoding: .utf8)
        let command = "/bin/bash '\(script)'"
        let start = try XCTUnwrap(runner.start(
            RoutineCommandOrder(project: folder + "/project", owner: .routine(.of("tools")), id: "1-1", command: command)
        ) { _ in ended.fulfill() })
        XCTAssertTrue(waitFor(5) { (try? String(contentsOfFile: note, encoding: .utf8))?.isEmpty == false })
        let child = try XCTUnwrap(pid_t(String(contentsOfFile: note, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)))
        strays.append(child)
        XCTAssertTrue(alive(child))
        XCTAssertNotEqual(getpgid(child), start.pid, "the child has a group of its own")

        // The old kill of the command's group left this child alive and
        // holding the log's pipe: the run never ended.
        let stopped = Date()
        runner.stop(try XCTUnwrap(start.identity), grace: 1)
        usleep(300_000)
        let lives = alive(child)
        // On a loaded machine this thread may wake past the grace, with the
        // child rightly gone: then there is nothing to say of the grace.
        if Date().timeIntervalSince(stopped) < 1 {
            XCTAssertTrue(lives, "the child ignores TERM and lives through the grace")
        }
        wait(for: [ended], timeout: 5)
        XCTAssertTrue(waitFor(5) { !alive(child) }, "KILL after the grace reaches it")
    }

    /// A shell waiting on its child must hear its own TERM before the
    /// child's end: `wait` answers that end 0, and a stopped periodic run
    /// said it ended well. Every check goes before the first signal; a check
    /// made slow here, as reading `/proc` is under load on Linux, stood
    /// between the child's TERM and the shell's (task 109). The kernel may
    /// still run the shell between two signals sent back to back, about once
    /// in three thousand stops on Linux: one stop of three has to do.
    func testAShellWaitingOnItsChildHearsItsOwnTerm() throws {
        let ends = try (0..<3).map { try endOfAShellStoppedSlowly($0) }
        XCTAssertTrue(ends.contains(128 + SIGTERM), "the shell ended by its TERM, not by its wait: \(ends)")
    }

    /// The exit of a shell waiting on its child, its tree stopped with a
    /// slow check of each process.
    private func endOfAShellStoppedSlowly(_ attempt: Int) throws -> Int32? {
        let note = folder + "/child-\(attempt)"
        let null = open("/dev/null", O_WRONLY | O_CLOEXEC)
        defer { close(null) }
        let shell = try XCTUnwrap(SpawnedProcess.spawn(
            "/bin/sh", ["-c", "sleep 60 & echo $! > '\(note)'; wait"], folder: folder,
            environment: ["PATH": "/usr/bin:/bin"], output: null, errors: null))
        strays.append(shell)
        XCTAssertTrue(waitFor(5) { (try? String(contentsOfFile: note, encoding: .utf8))?.hasSuffix("\n") == true })
        let child = try XCTUnwrap(pid_t(String(contentsOfFile: note, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)))
        strays.append(child)
        let root = try XCTUnwrap(ProcessIdentity.current(shell))

        let slow = RunTreeStop.checked { identity in
            usleep(100_000)
            return ProcessIdentity.current(identity.pid) == identity
        }
        XCTAssertEqual(Set(slow.stop(root, grace: 30).map(\.pid)), [shell, child])
        let end = SpawnedProcess.wait(shell)
        XCTAssertTrue(waitFor(5) { !alive(child) })
        return end
    }

    // MARK: - The decision, over a table

    private func process(
        _ pid: Int32, parent: Int32, start: UInt64 = 10, group: Int32? = nil, stopped: Bool = false
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(pid: pid, startTime: start, uid: 501), parentPID: parent,
            resolvedExecutablePath: nil, cwd: nil, cpuPercent: MachineCPUShare(percent: 0), residentBytes: 0,
            basename: "x", stopped: stopped, processGroupID: group)
    }

    private final class Recorder: @unchecked Sendable {
        let lock = NSLock()
        var signals: [(Int32, Int32)] = []
        var table: [ProcessSnapshot] = []
        /// How many readings of the table fail from now on.
        var failures = 0
        var later: [@Sendable () -> Void] = []
    }

    private func stop(_ recorder: Recorder) -> RunTreeStop {
        RunTreeStop(
            table: {
                recorder.lock.withLock {
                    guard recorder.failures == 0 else {
                        recorder.failures -= 1
                        return nil
                    }
                    return recorder.table
                }
            },
            signal: { identity, signal in recorder.lock.withLock { recorder.signals.append((identity.pid, signal)) } },
            later: { _, work in recorder.lock.withLock { recorder.later.append(work) } })
    }

    func testTermGoesToTheWholeTreeAndKillOnlyToWhatLives() {
        let recorder = Recorder()
        let root = process(100, parent: 1, group: 100)
        recorder.table = [
            root, process(101, parent: 100, group: 100), process(102, parent: 101, group: 102),
            process(103, parent: 1, group: 100), process(200, parent: 1, group: 200),
        ]
        stop(recorder).stop(root.identity)
        XCTAssertEqual(Set(recorder.signals.map(\.0)), [100, 101, 102, 103], "the group's orphan too")
        XCTAssertTrue(recorder.signals.allSatisfy { $0.1 == SIGTERM })
        XCTAssertEqual(recorder.signals.first?.0, 102, "the deepest first")
        // After the grace: 101 and 100 went, 102 lives with a child of its own.
        recorder.signals = []
        recorder.table = [process(102, parent: 1, group: 102), process(104, parent: 102, group: 102), process(200, parent: 1)]
        recorder.later.first?()
        XCTAssertEqual(Set(recorder.signals.map(\.0)), [102, 104])
        XCTAssertTrue(recorder.signals.allSatisfy { $0.1 == SIGKILL })
    }

    func testARootNoLongerThereStopsNothing() {
        let recorder = Recorder()
        recorder.table = [process(200, parent: 1)]
        stop(recorder).stop(ProcessIdentity(pid: 100, startTime: 10, uid: 501))
        XCTAssertTrue(recorder.signals.isEmpty)
    }

    /// A stopped process hears TERM only once it goes on: CONT after it, so
    /// that its trap cleans up (task 152, R21). Both before the running ones
    /// hear theirs: a parent that died first left the group orphaned with a
    /// stopped process in it, and the kernel's HUP killed that one before its
    /// trap ran (#465).
    func testWhatStandsHearsTermAndGoesOnBeforeTheRestIsTold() {
        let recorder = Recorder()
        let root = process(100, parent: 1)
        recorder.table = [
            root, process(101, parent: 100, stopped: true), process(102, parent: 101, stopped: true),
        ]
        stop(recorder).stop(root.identity)
        XCTAssertEqual(recorder.signals.map(\.0), [102, 101, 102, 101, 100])
        XCTAssertEqual(recorder.signals.map(\.1), [SIGTERM, SIGTERM, SIGCONT, SIGCONT, SIGTERM])
    }

    /// A root that stands goes on as well, whatever runs below it.
    func testAStandingRootGoesOnThoughAChildRuns() {
        let recorder = Recorder()
        let root = process(100, parent: 1, stopped: true)
        recorder.table = [root, process(101, parent: 100, stopped: true), process(102, parent: 100)]
        stop(recorder).stop(root.identity)
        XCTAssertEqual(recorder.signals.filter { $0.1 == SIGCONT }.map(\.0), [101, 100])
        XCTAssertEqual(Set(recorder.signals.filter { $0.1 == SIGTERM }.map(\.0)), [100, 101, 102])
    }

    /// One process of the machine failing to be read fails the whole table:
    /// a stop reads it again, at once and after the grace (#465).
    func testATableThatFailsOnceIsReadAgain() {
        let recorder = Recorder()
        let root = process(100, parent: 1)
        recorder.table = [root]
        recorder.failures = RunTreeStop.reads - 1
        XCTAssertEqual(stop(recorder).stop(root.identity), [root.identity])
        recorder.failures = RunTreeStop.reads - 1
        recorder.later.first?()
        recorder.failures = RunTreeStop.reads - 1
        stop(recorder).kill(root.identity)
        XCTAssertEqual(recorder.signals.map(\.1), [SIGTERM, SIGKILL, SIGKILL])
    }

    /// The wrapper keeps the place and says why its command ended: spared by
    /// both signals. KILL reaches what is left though the root is gone.
    func testTheWrapperIsSparedAndADescendantIsKilledAfterItsRoot() {
        let recorder = Recorder()
        let root = process(100, parent: 1)
        recorder.table = [root, process(101, parent: 100), process(102, parent: 100)]
        stop(recorder).stop(root.identity, sparing: [ProcessIdentity(pid: 101, startTime: 10, uid: 501)])
        XCTAssertEqual(Set(recorder.signals.map(\.0)), [100, 102])
        recorder.signals = []
        recorder.table = [process(101, parent: 1), process(102, parent: 1)]
        recorder.later.first?()
        XCTAssertEqual(recorder.signals.map(\.0), [102])
        XCTAssertEqual(recorder.signals.map(\.1), [SIGKILL])
    }

    /// The keeper of a command in the owner's terminal has the end to write:
    /// it hears neither signal, and goes on if Ctrl+Z stopped it, after its
    /// command does (task 522).
    func testTheKeeperInATerminalIsSparedAndGoesOnLast() {
        let recorder = Recorder()
        let keeper = process(100, parent: 1, stopped: true)
        recorder.table = [keeper, process(101, parent: 100, stopped: true)]
        XCTAssertEqual(stop(recorder).stopInTerminal(keeper.identity).map(\.pid), [101])
        XCTAssertEqual(recorder.signals.map(\.0), [101, 101, 100])
        XCTAssertEqual(recorder.signals.map(\.1), [SIGTERM, SIGCONT, SIGCONT])
        recorder.signals = []
        recorder.later.first?()
        XCTAssertEqual(recorder.signals.map(\.0), [101])
        XCTAssertEqual(recorder.signals.map(\.1), [SIGKILL])
    }

    func testKillAtOnceWaitsForNoGrace() {
        let recorder = Recorder()
        let root = process(100, parent: 1, stopped: true)
        recorder.table = [root, process(101, parent: 100)]
        stop(recorder).kill(root.identity, sparing: [root.identity])
        XCTAssertEqual(recorder.signals.map(\.0), [101])
        XCTAssertEqual(recorder.signals.map(\.1), [SIGKILL])
        XCTAssertTrue(recorder.later.isEmpty)
    }
}
