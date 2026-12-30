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

/// A manual routine's command in the owner's terminal from the press to its
/// line in the runs (task 522, step 4): the desk with the real runner, the
/// real `saqlume-run`, and a shell on a pty for the window's terminal.
final class RoutineTerminalDeskTests: XCTestCase {
    private var folder = ""
    private var project = ""
    private var root: String { folder + "/routine-runs" }
    private var tracker: String { project + "/.saqlume/tracker" }
    private let key = RoutineKey.of("serve")
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private var clock: RoutineDeskTests.Clock!
    private var window: Window!
    private var prints: RoutinePrints!
    private var trackerDesk: TrackerDesk!
    private var terminals: [TestTerminal] = []

    /// The window: what it was asked, and whether it types it at once.
    private final class Window: @unchecked Sendable {
        private let lock = NSLock()
        private var asked: [RoutineTerminalOrder] = []
        private var taken: [String] = []
        private var refusing = false
        private var typing: TestTerminal?
        var orders: [RoutineTerminalOrder] { lock.withLock { asked } }
        var ended: [String] { lock.withLock { taken } }
        func refuse() { lock.withLock { refusing = true } }
        func type(into terminal: TestTerminal?) { lock.withLock { typing = terminal } }

        static func line(_ order: RoutineTerminalOrder) -> String {
            "'\(order.keeper)' --terminal=ru \(order.address)\r"
        }

        var port: RoutineWindowPort {
            RoutineWindowPort(
                isOpen: { true }, launch: { _ in nil }, end: { _ in true }, say: { _ in true },
                terminal: { order in
                    let terminal: TestTerminal? = self.lock.withLock {
                        self.asked.append(order)
                        return self.typing
                    }
                    terminal?.type(Self.line(order))
                    return self.lock.withLock { !self.refusing }
                },
                terminalEnd: { key, _ in self.lock.withLock { self.taken.append(key.run) } })
        }
    }

    override func setUpWithError() throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        folder = testTemporaryRoot + "/td-" + String(UUID().uuidString.prefix(8).lowercased())
        project = folder + "/project"
        try FileManager.default.createDirectory(atPath: project, withIntermediateDirectories: true)
        project = URL(fileURLWithPath: project).resolvingSymlinksInPath().path
        clock = .init(wall: Date(), monotonic: 1000)
        window = Window()
        prints = RoutinePrints(url: nil)
    }

    override func tearDown() {
        for terminal in terminals { terminal.end() }
        for line in text(folder + "/pids").split(separator: "\n") {
            if let pid = pid_t(line) { Libc.kill(pid, SIGKILL) }
        }
        try? FileManager.default.removeItem(atPath: folder)
    }

    // MARK: - The world

    private func text(_ path: String) -> String { (try? String(contentsOfFile: path, encoding: .utf8)) ?? "" }

    private func openTerminal() throws -> TestTerminal {
        let shell = TestTerminal.shells[0]
        let terminal = try XCTUnwrap(TestTerminal(
            shell.path, shell.arguments, environment: [SaqlumeRunMain.runsDirectoryVariable: root], folder: folder))
        terminals.append(terminal)
        terminal.settle()
        return terminal
    }

    /// A desk over routine `@serve` running [command]: the first makes the
    /// tracker, a later one is the helper after it.
    private func makeDesk(_ command: String = "") async throws -> RoutineDesk {
        let clock = self.clock!
        if trackerDesk == nil {
            let made = TrackerDesk(project: project, clock: { clock.wall }, zone: zone)
            _ = try await made.apply(.create)
            let header = [
                "---", "title: Сервер", "order: 4096", "status: open", "rule: manual", "runner: command",
                "command: \(command)", "place: terminal", "limit: 10m", "runs: 0", "---", "Поднять сервер.", "",
            ].joined(separator: "\n")
            try FileManager.default.createDirectory(
                atPath: tracker.parentPath + "/routines/serve", withIntermediateDirectories: true)
            try header.write(toFile: tracker.parentPath + "/routines/serve/routine.md", atomically: false, encoding: .utf8)
            try "".write(toFile: tracker.parentPath + "/routines/serve/runs.jsonl", atomically: false, encoding: .utf8)
            await made.rescan()
            await made.ready()
            trackerDesk = made
            prints.set(
                project: project, routineKey: key,
                print: RoutineSettings.print(runner: .command, command: command, script: nil, place: "terminal"))
        }
        let trackerDesk = self.trackerDesk!
        let runner = RoutineCommandRunner(
            root: root, path: TerminalPath(shell: "/bin/sh"), shell: "/bin/sh", keeper: { RoutineKeeperTests.keeper })
        let desk = RoutineDesk(
            trackers: { _ in trackerDesk }, commands: runner, window: window.port, prints: prints,
            clock: { clock.wall }, monotonic: { clock.monotonic }, zone: { [zone] in zone })
        await desk.refresh(project: project)
        return desk
    }

    private func press(_ desk: RoutineDesk) async {
        let began = await desk.startNow(project: project, routineKey: key, by: .owner, windowOpen: true)
        XCTAssertTrue(began)
    }

    private func header() -> TrackerDocument { TrackerFormat.parse(text(tracker.parentPath + "/routines/serve/routine.md")) }
    private func runs() -> [RoutineRunLine] { RoutineFormat.runs(in: text(tracker.parentPath + "/routines/serve/runs.jsonl")) }
    private var run: RoutineRunFolder {
        RoutineRunFolder(
            path: RoutineCommandRunner.folder(in: root, project: project, owner: key.value) + "/.work-serve-1")
    }

    private func waitFor(_ seconds: TimeInterval = 15, _ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    /// The line of the first run, once its end is written whole.
    private func written() async -> RoutineRunLine? {
        _ = await waitFor { !self.runs().isEmpty && self.header().routineRun == nil }
        return runs().last
    }

    private func gone(_ pid: String.SubSequence) -> Bool { pid_t(pid).map { Libc.kill($0, 0) != 0 } ?? true }

    // MARK: - Cases

    func testThePressTypesTheLineAndTheEndIsWritten() async throws {
        let command = #"echo "run=$SAQLUME_ROUTINE_RUN key=$SAQLUME_ROUTINE_KEY"; "#
            + #"echo '{"n":1}' > "$SAQLUME_ROUTINE_STATE"; read line; "#
            + #"printf 'outcome: found\nreport: %s\n' "$line" > "$SAQLUME_ROUTINE_RESULT""#
        let desk = try await makeDesk(command)
        let terminal = try openTerminal()
        window.type(into: terminal)
        await press(desk)
        XCTAssertEqual(header().routineRun?.phase, .command, "its begin is written before the window is asked")
        let typed = await waitFor { terminal.text.contains("run=serve-1 key=serve") }
        XCTAssertTrue(typed, terminal.text)
        let order = try XCTUnwrap(window.orders.first)
        XCTAssertEqual(order.project, project)
        XCTAssertEqual(order.routineKey, key)
        XCTAssertEqual(order.title, "Сервер")
        XCTAssertEqual(order.run, "serve-1")
        XCTAssertEqual(order.place, .terminal)
        XCTAssertEqual(order.by, .owner)
        terminal.type("готово\r")
        let line = await written()
        XCTAssertEqual(line?.outcome, .found)
        XCTAssertEqual(line?.report, "готово")
        XCTAssertEqual(line?.place, RoutineRunLine.terminalPlace)
        XCTAssertNil(line?.log)
        XCTAssertTrue(text(tracker.parentPath + "/routines/serve/state.json").contains(#""n":1"#))
        let cleared = await waitFor { !FileManager.default.fileExists(atPath: self.run.path) }
        XCTAssertTrue(cleared)
        XCTAssertEqual(window.ended, [])
    }

    func testCtrlCAndAClosedTerminalAreQuietEnds() async throws {
        let desk = try await makeDesk("echo up; sleep 60")
        let stops: [(why: String, stop: (TestTerminal) -> Void)] = [
            ("stopped by owner", { $0.type(TestTerminal.interrupt) }),
            ("terminal closed", { $0.close() }),
        ]
        for one in stops {
            let terminal = try openTerminal()
            window.type(into: terminal)
            let before = runs().count
            await press(desk)
            let up = await waitFor { terminal.text.contains("up\r\n") }
            XCTAssertTrue(up, terminal.text)
            one.stop(terminal)
            let ended = await waitFor { self.runs().count > before && self.header().routineRun == nil }
            XCTAssertTrue(ended, one.why)
            XCTAssertEqual(runs().last?.outcome, .nothing)
            XCTAssertEqual(runs().last?.why, one.why)
            XCTAssertEqual(runs().last?.place, RoutineRunLine.terminalPlace)
        }
    }

    func testAFailureSaysItsExit() async throws {
        let desk = try await makeDesk("exit 3")
        window.type(into: try openTerminal())
        await press(desk)
        let line = await written()
        XCTAssertEqual(line?.outcome, .failed)
        XCTAssertEqual(line?.why, "exit 3")
    }

    func testAWindowWithNoTerminalEndsTheRunAtOnce() async throws {
        let desk = try await makeDesk("true")
        window.refuse()
        await press(desk)
        let line = await written()
        XCTAssertEqual(line?.outcome, .failed)
        XCTAssertEqual(line?.why, "terminal not started")
        XCTAssertFalse(FileManager.default.fileExists(atPath: run.path))
    }

    /// The shell read its files for longer than the run waits: the line it
    /// reads after starts nothing, and the window was told to take it back.
    func testALineTooLateStartsNothing() async throws {
        let marks = folder + "/marks"
        let desk = try await makeDesk("echo one >> '\(marks)'")
        await press(desk)
        let asked = await waitFor { !self.window.orders.isEmpty }
        XCTAssertTrue(asked)
        clock.pass(RoutineDesk.terminalPatience - 1)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(runs(), [])
        clock.pass(2)
        let line = await written()
        XCTAssertEqual(line?.why, "terminal not started")
        XCTAssertEqual(line?.place, RoutineRunLine.terminalPlace)
        let told = await waitFor { self.window.ended == ["serve-1"] }
        XCTAssertTrue(told)
        let terminal = try openTerminal()
        terminal.type(Window.line(window.orders[0]))
        let refused = await waitFor { terminal.text.contains("уже закончился") }
        XCTAssertTrue(refused, terminal.text)
        XCTAssertEqual(text(marks), "")
    }

    // MARK: - Another helper

    func testANewHelperWaitsForALineNotReadYet() async throws {
        let first = try await makeDesk("echo up; exit 0")
        await press(first)
        let asked = await waitFor { !self.window.orders.isEmpty }
        XCTAssertTrue(asked)
        clock.pass(5)
        let second = try await makeDesk()
        await second.adopt()
        await second.tick(RoutineTickFacts(windowOpen: true))
        XCTAssertNotNil(header().routineRun, "the tick takes it for nobody's run")
        try openTerminal().type(Window.line(window.orders[0]))
        let line = await written()
        XCTAssertEqual(line?.outcome, .nothing)
        XCTAssertNil(line?.why)
    }

    func testANewHelperEndsARunWhoseTimeWasOver() async throws {
        let first = try await makeDesk("true")
        await press(first)
        clock.sleep(RoutineDesk.terminalPatience + 1)
        let second = try await makeDesk()
        await second.adopt()
        let line = await written()
        XCTAssertEqual(line?.why, "terminal not started")
    }

    func testANewHelperGoesOnWithACommandAndItsEnd() async throws {
        let first = try await makeDesk("echo up; read line; exit 4")
        let terminal = try openTerminal()
        window.type(into: terminal)
        await press(first)
        let up = await waitFor { terminal.text.contains("up\r\n") }
        XCTAssertTrue(up)
        let second = try await makeDesk()
        await second.adopt()
        // No limit is its: `flutter run` goes all day.
        clock.pass(3 * 3600)
        await second.tick(RoutineTickFacts(windowOpen: true))
        XCTAssertNotNil(header().routineRun)
        let pausable = await second.canPause(RunKey(project: project, run: "serve-1"))
        XCTAssertFalse(pausable)
        terminal.type("\r")
        let line = await written()
        XCTAssertEqual(line?.why, "exit 4")
    }

    /// The keeper killed: the command it left goes too, and the run is no
    /// line that never began.
    func testAKeeperKilledMidwayIsACommandGone() async throws {
        let pids = folder + "/pids"
        let desk = try await makeDesk("echo $$ >> '\(pids)'; trap '' HUP; echo up; while :; do sleep 0.2; done")
        let terminal = try openTerminal()
        window.type(into: terminal)
        await press(desk)
        let up = await waitFor { terminal.text.contains("up\r\n") && self.run.started?.command != nil }
        XCTAssertTrue(up)
        Libc.kill(try XCTUnwrap(run.started).pid, SIGKILL)
        let line = await written()
        XCTAssertEqual(line?.why, "command gone")
        let pid = try XCTUnwrap(text(pids).split(separator: "\n").first)
        let stopped = await waitFor { self.gone(pid) }
        XCTAssertTrue(stopped)
    }

    // MARK: - The owner closes it

    private func close(_ desk: RoutineDesk) async throws {
        _ = try await trackerDesk.apply(.routine(key: key, change: .close(.done)))
        await desk.decideNow(project: project, routineKey: key, facts: RoutineTickFacts(windowOpen: true))
    }

    /// With a child of its own left behind, and a next step after `;` that
    /// is not to begin.
    func testClosingStopsTheTreeAndNotTheNextStep() async throws {
        let pids = folder + "/pids"
        let marks = folder + "/marks"
        let desk = try await makeDesk(
            "(sleep 90 & echo $! >> '\(pids)'); echo up; sleep 80; echo next >> '\(marks)'")
        let terminal = try openTerminal()
        window.type(into: terminal)
        await press(desk)
        let up = await waitFor { terminal.text.contains("up\r\n") && self.run.started?.command != nil }
        XCTAssertTrue(up)
        let held = run
        try await close(desk)
        let over = await waitFor { !held.isHeld }
        XCTAssertTrue(over, "its keeper lets go")
        let orphan = try XCTUnwrap(text(pids).split(separator: "\n").first)
        let stopped = await waitFor { self.gone(orphan) }
        XCTAssertTrue(stopped)
        XCTAssertEqual(text(marks), "")
    }

    func testClosingACommandStoppedByCtrlZLetsItsKeeperGo() async throws {
        let desk = try await makeDesk("echo up; sleep 80")
        let terminal = try openTerminal()
        window.type(into: terminal)
        await press(desk)
        let up = await waitFor { terminal.text.contains("up\r\n") && self.run.started?.command != nil }
        XCTAssertTrue(up)
        let keeper = try XCTUnwrap(run.started?.identity)
        terminal.type(TestTerminal.suspend)
        terminal.settle()
        let held = run
        XCTAssertTrue(held.isHeld)
        try await close(desk)
        let over = await waitFor { !held.isHeld && ProcessIdentity.current(keeper.pid) != keeper }
        XCTAssertTrue(over, "it stands no more")
    }

    func testClosingBeforeTheLineIsReadStartsNothing() async throws {
        let marks = folder + "/marks"
        let desk = try await makeDesk("echo one >> '\(marks)'")
        await press(desk)
        let asked = await waitFor { !self.window.orders.isEmpty }
        XCTAssertTrue(asked)
        try await close(desk)
        XCTAssertFalse(FileManager.default.fileExists(atPath: run.path))
        let told = await waitFor { self.window.ended == ["serve-1"] }
        XCTAssertTrue(told)
        let terminal = try openTerminal()
        terminal.type(Window.line(window.orders[0]))
        let refused = await waitFor { terminal.text.contains("уже закончился") }
        XCTAssertTrue(refused, terminal.text)
        XCTAssertEqual(text(marks), "")
    }

    // MARK: - The load desk

    /// `saqlume-run` as the command's first word asks for its place before
    /// the look at the folder came round.
    func testARequestOfTheCommandFindsItsRunAtOnce() async throws {
        let desk = try await makeDesk("sleep 60")
        await press(desk)
        let asked = await waitFor { !self.window.orders.isEmpty }
        XCTAssertTrue(asked)
        let held = try XCTUnwrap(run.hold())
        let keeper = try XCTUnwrap(ProcessIdentity.current(getpid()))
        run.write(RoutineRunStarted(pid: keeper.pid, identity: keeper))
        let owner = await desk.runOwning(ancestry: [keeper])
        XCTAssertEqual(owner?.run, "serve-1")
        XCTAssertEqual(owner?.routineKey, key)
        run.write(RoutineRunEnd(code: 0, lastLine: nil, denied: false, at: Date()))
        Libc.close(held)
        let line = await written()
        XCTAssertEqual(line?.outcome, .nothing)
    }
}
