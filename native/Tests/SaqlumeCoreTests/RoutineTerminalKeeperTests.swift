#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import XCTest
@testable import SaqlumeCore

/// The keeper of a routine's command in the owner's terminal (task 522), the
/// real `saqlume-run --terminal=` typed into a real shell on a pty.
final class RoutineTerminalKeeperTests: XCTestCase {
    private var folder: String!
    private var project: String!
    private var terminals: [TestTerminal] = []
    private var strays: [String] = []
    private let key = RoutineKey.of("serve")

    override func setUpWithError() throws {
        folder = NSTemporaryDirectory() + "terminal-keeper-\(UUID().uuidString.prefix(8))"
        project = folder + "/project"
        try FileManager.default.createDirectory(atPath: project, withIntermediateDirectories: true)
        project = URL(fileURLWithPath: project).resolvingSymlinksInPath().path
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: RoutineKeeperTests.keeper))
    }

    override func tearDownWithError() throws {
        for terminal in terminals { terminal.end() }
        for path in strays {
            for line in text(path).split(separator: "\n") { if let pid = pid_t(line) { Libc.kill(pid, SIGKILL) } }
        }
        try? FileManager.default.removeItem(atPath: folder)
    }

    private func text(_ path: String) -> String { (try? String(contentsOfFile: path, encoding: .utf8)) ?? "" }

    private func waitFor(_ seconds: TimeInterval = 15, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            usleep(20_000)
        }
        return condition()
    }

    /// Run [id] made ready as the helper makes it.
    private func ready(_ command: String, id: String = "serve-1", terminal: Date? = Date()) throws -> RoutineRunFolder {
        let run = RoutineRunFolder(
            path: RoutineCommandRunner.folder(in: folder + "/runs", project: project, owner: key.value) + "/"
                + RoutineRunFolder.prefix + id)
        try FileManager.default.createDirectory(atPath: run.path, withIntermediateDirectories: true)
        XCTAssertTrue(run.write(RoutineRunOrder(
            project: project, owner: .routine(key), title: "Сервер", id: id, shell: "/bin/sh", command: command,
            log: "", boot: nil, environment: ["SAQLUME_ROUTINE_RUN": id], terminal: terminal)))
        return run
    }

    private func open(_ shell: (name: String, path: String, arguments: [String])) throws -> TestTerminal {
        let terminal = try XCTUnwrap(TestTerminal(
            shell.path, shell.arguments, environment: [SaqlumeRunMain.runsDirectoryVariable: folder + "/runs"],
            folder: folder))
        terminals.append(terminal)
        terminal.settle()
        return terminal
    }

    private func line(_ id: String = "serve-1", language: String = "ru") -> String {
        "'\(RoutineKeeperTests.keeper)' --terminal=\(language) "
            + RoutineTerminalKeeper.address(project: project, key: key, id: id) + "\r"
    }

    /// Types the line of a run of [command] into each shell of the machine,
    /// each its own run, and hands [body] the terminal and the run.
    private func inEachShell(
        _ command: String, _ body: (_ shell: String, TestTerminal, RoutineRunFolder) throws -> Void
    ) throws {
        for (index, shell) in TestTerminal.shells.enumerated() {
            let id = "serve-\(index + 1)"
            let run = try ready(command, id: id)
            let terminal = try open(shell)
            terminal.type(line(id))
            XCTAssertTrue(waitFor { run.started?.command != nil || run.end != nil }, "\(shell.name): \(terminal.text)")
            try body(shell.name, terminal, run)
        }
    }

    func testTheCommandRunsInTheForegroundWithTheTerminalItself() throws {
        try inEachShell(
            #"test -t 0 && test -t 1 && test -t 2 && pwd && echo "run=$SAQLUME_ROUTINE_RUN" && read line && echo "got=$line"; exit 3"#
        ) { shell, terminal, run in
            XCTAssertTrue(waitFor { terminal.text.contains("run=\(self.id(run))") }, "\(shell): \(terminal.text)")
            XCTAssertTrue(terminal.text.contains("@serve · test -t 0"), shell)
            XCTAssertTrue(terminal.text.contains(self.project), shell)
            XCTAssertTrue(run.isHeld, shell)
            let started = try XCTUnwrap(run.started)
            XCTAssertEqual(getpgid(started.pid), started.pid, "\(shell): the keeper leads the job")
            XCTAssertEqual(getpgid(try XCTUnwrap(started.command).pid), started.pid, shell)
            terminal.type("привет\r")
            XCTAssertTrue(waitFor { run.end != nil }, "\(shell): \(terminal.text)")
            XCTAssertTrue(terminal.text.contains("got=привет"), shell)
            let end = try XCTUnwrap(run.end)
            XCTAssertEqual(end.code, 3, shell)
            XCTAssertNil(end.interrupted, shell)
            XCTAssertNil(end.hungUp, shell)
            XCTAssertTrue(waitFor { !run.isHeld }, shell)
        }
    }

    private func id(_ run: RoutineRunFolder) -> String {
        String((run.path as NSString).lastPathComponent.dropFirst(RoutineRunFolder.prefix.count))
    }

    func testCtrlCStopsItAndSaysSo() throws {
        try inEachShell("echo up; sleep 60") { shell, terminal, run in
            XCTAssertTrue(waitFor { terminal.text.contains("up\r\n") }, shell)
            terminal.type(TestTerminal.interrupt)
            XCTAssertTrue(waitFor { run.end != nil }, "\(shell): \(terminal.text)")
            XCTAssertEqual(run.end?.code, 130, shell)
            XCTAssertEqual(run.end?.interrupted, true, shell)
            // The terminal is the owner's again.
            terminal.type("echo ba''ck\r")
            XCTAssertTrue(waitFor { terminal.text.contains("back") }, shell)
        }
    }

    /// A server that takes a while to go and ends with a code of its own; one
    /// that ends well; one that reads Ctrl+C as a byte.
    func testCtrlCOfCommandsThatEndInTheirOwnWay() throws {
        let shell = TestTerminal.shells[0]
        let cases: [(command: String, code: Int32, interrupted: Bool?)] = [
            ("trap 'sleep 1; exit 1' INT; echo up; while :; do sleep 0.1; done", 1, true),
            ("trap 'exit 0' INT; echo up; while :; do sleep 0.1; done", 0, nil),
            ("stty -isig -icanon min 1; echo up; dd bs=1 count=1 >/dev/null 2>&1; stty sane; exit 130", 130, true),
        ]
        for (index, one) in cases.enumerated() {
            let id = "serve-\(index + 1)"
            let run = try ready(one.command, id: id)
            let terminal = try open(shell)
            terminal.type(line(id))
            XCTAssertTrue(waitFor { terminal.text.contains("up\r\n") }, terminal.text)
            terminal.type(TestTerminal.interrupt)
            XCTAssertTrue(waitFor { run.end != nil }, terminal.text)
            XCTAssertEqual(run.end?.code, one.code, one.command)
            XCTAssertEqual(run.end?.interrupted, one.interrupted, one.command)
        }
    }

    func testCtrlZKeepsTheRunGoingAndFgGoesOnWithIt() throws {
        try inEachShell("echo up; read line; echo got=$line") { shell, terminal, run in
            XCTAssertTrue(waitFor { terminal.text.contains("up\r\n") }, shell)
            terminal.type(TestTerminal.suspend)
            // What is typed before the shell is back goes with the key.
            terminal.settle()
            terminal.type("echo ba''ck\r")
            XCTAssertTrue(waitFor { terminal.text.contains("back") }, "\(shell): \(terminal.text)")
            XCTAssertTrue(run.isHeld, "\(shell): stopped, it still goes")
            XCTAssertNil(run.end, shell)
            terminal.type("fg\r")
            usleep(300_000)
            terminal.type("on\r")
            XCTAssertTrue(waitFor { run.end != nil }, "\(shell): \(terminal.text)")
            XCTAssertEqual(run.end?.code, 0, shell)
        }
    }

    func testAClosedTerminalEndsIt() throws {
        try inEachShell("echo up; sleep 60") { shell, terminal, run in
            XCTAssertTrue(waitFor { terminal.text.contains("up\r\n") }, shell)
            terminal.close()
            XCTAssertTrue(waitFor { run.end != nil }, shell)
            XCTAssertEqual(run.end?.hungUp, true, shell)
            XCTAssertNil(run.end?.interrupted, shell)
            XCTAssertTrue(waitFor { !run.isHeld }, shell)
        }
    }

    /// Opened by a thread that blocks the signals, as Dispatch's workers do
    /// on Linux: the shell hears its terminal go all the same.
    func testAClosedTerminalEndsItWhoeverOpenedIt() throws {
        var blocked = sigset_t()
        var before = sigset_t()
        sigemptyset(&blocked)
        sigaddset(&blocked, SIGHUP)
        pthread_sigmask(SIG_BLOCK, &blocked, &before)
        defer { pthread_sigmask(SIG_SETMASK, &before, nil) }
        try inEachShell("echo up; sleep 60") { shell, terminal, run in
            XCTAssertTrue(waitFor { terminal.text.contains("up\r\n") }, shell)
            terminal.close()
            XCTAssertTrue(waitFor(5) { run.end != nil }, shell)
            XCTAssertEqual(run.end?.hungUp, true, shell)
        }
    }

    /// Deaf to the hangup, with a child of its own: both are stopped, or the
    /// run would go on for good.
    func testACommandDeafToTheHangupIsStoppedWithItsGroup() throws {
        let pids = folder + "/pids"
        strays.append(pids)
        let run = try ready(
            "trap '' HUP; sh -c 'echo $$ >> \"\(pids)\"; exec sleep 90' & echo $$ >> '\(pids)'; echo up; while :; do sleep 0.2; done")
        let terminal = try open(TestTerminal.shells[0])
        terminal.type(line())
        XCTAssertTrue(waitFor { terminal.text.contains("up\r\n") && self.text(pids).split(separator: "\n").count == 2 })
        let closed = Date()
        terminal.close()
        XCTAssertTrue(waitFor(25) { run.end != nil })
        XCTAssertGreaterThan(Date().timeIntervalSince(closed), RoutineTerminalKeeper.hangupPatience - 1)
        XCTAssertTrue(waitFor(5) { !run.isHeld }, "its end waits for no kill")
        XCTAssertEqual(run.end?.hungUp, true)
        for line in text(pids).split(separator: "\n") {
            let pid = try XCTUnwrap(pid_t(line))
            XCTAssertTrue(waitFor { Libc.kill(pid, 0) != 0 }, "\(pid) goes on")
        }
    }

    // MARK: - A line with nothing to start

    /// The arrow up, and the line a slow shell read too late.
    func testALineWhoseRunIsOverStartsNothing() throws {
        let marks = folder + "/marks"
        let run = try ready("echo one >> '\(marks)'")
        let terminal = try open(TestTerminal.shells[0])
        terminal.type(line())
        XCTAssertTrue(waitFor { run.end != nil })
        terminal.type(line())
        XCTAssertTrue(waitFor { terminal.text.contains("уже закончился") }, terminal.text)
        run.remove()
        terminal.type(line(language: "en"))
        XCTAssertTrue(waitFor { terminal.text.contains("is over or did not start") }, terminal.text)
        XCTAssertEqual(text(marks), "one\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: run.path), "it makes no folder")
    }

    /// The helper gave the run up while the keeper waited for its lock: the
    /// lock of a folder removed is still given.
    func testARunRemovedWhileTheKeeperWaitedStartsNothing() throws {
        let marks = folder + "/marks"
        let run = try ready("echo one >> '\(marks)'")
        let held = try XCTUnwrap(run.hold())
        let terminal = try open(TestTerminal.shells[0])
        terminal.type(line())
        usleep(700_000)
        run.remove()
        Libc.close(held)
        XCTAssertTrue(waitFor { terminal.text.contains("уже закончился") }, terminal.text)
        XCTAssertEqual(text(marks), "")
    }

    func testOnlyARunMadeForATerminalStarts() throws {
        let marks = folder + "/marks"
        _ = try ready("echo one >> '\(marks)'", terminal: nil)
        let terminal = try open(TestTerminal.shells[0])
        terminal.type(line())
        XCTAssertTrue(waitFor { terminal.text.contains("уже закончился") }, terminal.text)
        XCTAssertEqual(text(marks), "")
    }

    func testAnAddressIsOfOneRun() {
        let keeper = RoutineTerminalKeeper(root: "/r", language: "ru")
        XCTAssertEqual(
            keeper.folder("0123456789abcdef/serve/serve-3")?.path, "/r/0123456789abcdef/serve/.work-serve-3")
        for address in [
            "", "serve", "0123456789abcdef/serve", "0123456789abcdef/../serve-3", "0123456789abcde/serve/serve-3",
            "0123456789abcdef/serve/other-3", "0123456789abcdef/serve/serve-0", "0123456789abcdef/serve/serve-3/x",
            "/0123456789abcdef/serve/serve-3", "0123456789abcdef/serve/../../serve-3",
        ] {
            XCTAssertNil(keeper.folder(address), address)
        }
    }
}
