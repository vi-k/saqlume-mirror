#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import XCTest

@testable import SaqlumeCore

/// The rule of heavy runs past the queue over made-up trees (task 150,
/// design §1 and §10): which processes are a session's runs, whose each one
/// is, why it went past the queue, and when it is heavy.
final class LoadRunWatchTests: XCTestCase {
    private static let base = Date(timeIntervalSince1970: 2_000_000_000)
    private static let cwd = "/Users/me/development/my/saqlume/.claude/worktrees/runs-outside"

    // MARK: - The machine

    /// A process started [ago] seconds before `base`.
    private static func process(
        _ pid: Int32, parent: Int32, ago: TimeInterval, path: String, cwd: String = cwd
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: identity(pid, ago: ago), parentPID: parent, resolvedExecutablePath: path, cwd: cwd,
            cpuPercent: MachineCPUShare(percent: 0), residentBytes: 0,
            basename: URL(fileURLWithPath: path).lastPathComponent)
    }

    private static func identity(_ pid: Int32, ago: TimeInterval) -> ProcessIdentity {
        ProcessIdentity(
            pid: pid, startTime: UInt64((base.timeIntervalSince1970 - ago) * 1_000_000), uid: getuid())
    }

    private static let claudePath = "/Users/me/.local/share/claude/versions/2.1.346"
    private static let codexPath = "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex"

    private static let claude = process(100, parent: 1, ago: 3_600, path: claudePath)
    private static let claudeRow = LoadRunSession(
        id: "claude-100", vendor: .claude, root: claude.identity, conversation: "conv-claude", name: "saqlume-150")

    /// A window onto codex's shared server, the server and a session of the
    /// direct mode.
    private static let window = process(200, parent: 1, ago: 3_600, path: codexPath)
    private static let windowRow = LoadRunSession(
        id: "codex-200", vendor: .codex, root: window.identity, conversation: "thread-w", name: "codex window")
    private static let server = process(300, parent: 200, ago: 3_500, path: codexPath)
    private static let direct = process(400, parent: 1, ago: 3_000, path: codexPath)
    private static let directRow = LoadRunSession(
        id: "codex-400", vendor: .codex, root: direct.identity, conversation: "thread-d", name: "codex exec")

    /// Claude Code's form of a command, measured on this session 2026-12-14.
    private static func claudeLine(_ command: String) -> [String] {
        let quoted = command.replacingOccurrences(of: "'", with: #"'"'"'"#)
        return [
            "/bin/zsh", "-c",
            "source /Users/me/.claude/shell-snapshots/snapshot-zsh-1797238424567-gskq7e.sh 2>/dev/null || true"
                + #" && \builtin setopt NO_EXTENDED_GLOB 2>/dev/null || true && { \builtin unalias -- 'which'; } "#
                + #">/dev/null 2>&1 || true && eval '\#(quoted)' < /dev/null && pwd -P >| /tmp/claude-9367-cwd"#,
        ]
    }

    /// What a case's machine does: which processes run when, how many cores
    /// each burns then, what their environments and command lines say, and
    /// what the shape and the desk say.
    private struct Machine {
        var ncpu = 14
        var sessions: [LoadRunSession] = [claudeRow]
        var table: (TimeInterval) -> [ProcessSnapshot] = { _ in [] }
        var rates: (Int32, TimeInterval) -> Double = { _, _ in 0 }
        var reaped: (Int32, TimeInterval) -> Double = { _, _ in 0 }
        /// The cores each was ready for and did not get.
        var waits: (Int32, TimeInterval) -> Double = { _, _ in 0 }
        var shape: (TimeInterval) -> ProcessTreeShape = { _ in .plain }
        var deskRoots: Set<ProcessIdentity> = []
        var holders: [String: ProcessIdentity] = [:]
        var environments: [Int32: RunEnvironment] = [:]
        var commandLines: [Int32: [String]] = [:]
        var placeHolders: Set<Int32> = []
    }

    /// What a watch of a machine gave, cycle by cycle.
    private struct Watched {
        var verdicts: [(at: TimeInterval, verdict: LoadRunVerdict)] = []
        var holders: [String: Double] = [:]
        var placeQuestions: [Int32] = []
        var book = LoadRunBook()

        var last: LoadRunVerdict { verdicts.last?.verdict ?? LoadRunVerdict() }

        /// The first moment a row stood.
        var noticed: TimeInterval? { verdicts.first { !$0.verdict.rows.isEmpty }?.at }
    }

    /// Cycles of the watch every five seconds from `base` up to [seconds],
    /// each told what the machine is then; a process's time grows by its
    /// rate over the cycle before.
    private func watch(_ machine: Machine, for seconds: TimeInterval, from start: TimeInterval = 0) -> Watched {
        var watched = Watched()
        var own: [Int32: Double] = [:]
        var reaped: [Int32: Double] = [:]
        var waited: [Int32: Double] = [:]
        var readings = RunEnvironmentReadings()
        let cpus = LoadShare.of(ncpu: machine.ncpu, memsize: 32 << 30, places: 2).cpus
        var t = start
        while t <= seconds + 0.001 {
            let table = machine.table(t)
            for process in table {
                own[process.identity.pid, default: 0] += machine.rates(process.identity.pid, t) * 5
                reaped[process.identity.pid, default: 0] += machine.reaped(process.identity.pid, t) * 5
                waited[process.identity.pid, default: 0] += machine.waits(process.identity.pid, t) * 5
            }
            let shape = machine.shape(t)
            let reader = FixedEnvironments(machine.environments)
            let runs = LoadRunWatch.runs(
                processes: table, sessions: machine.sessions,
                sessionRoots: Set(machine.sessions.map(\.root)),
                shape: shape, deskRoots: machine.deskRoots,
                environment: { readings.environment(of: $0, reader: reader) },
                commandLine: { machine.commandLines[$0.identity.pid] ?? [$0.resolvedExecutablePath ?? ""] })
            readings.forgetUnread()
            var times: [ProcessIdentity: RunTimes] = [:]
            for process in table {
                times[process.identity] = RunTimes(
                    own: own[process.identity.pid] ?? 0, reaped: reaped[process.identity.pid] ?? 0,
                    waiting: waited[process.identity.pid] ?? 0)
            }
            let running = Set(table.map(\.identity))
            let now = Self.base.addingTimeInterval(t)
            var asked: [Int32] = []
            let verdict = watched.book.cycle(
                runs: runs, times: times, running: running, at: now, placeCPUs: cpus,
                sessions: Dictionary(uniqueKeysWithValues: machine.sessions.map { ($0.id, $0) }),
                holdsPlace: { identity in
                    asked.append(identity.pid)
                    return machine.placeHolders.contains(identity.pid)
                })
            watched.placeQuestions += asked
            let kernel = ProcessTreeBuilder(processes: table)
            var trees: [String: (root: ProcessIdentity, members: [ProcessIdentity])] = [:]
            for (token, root) in machine.holders {
                trees[token] = (root, kernel.aggregate(root: root)?.identities ?? [])
            }
            watched.holders = watched.book.holders(trees, times: times, running: running, at: now)
            watched.verdicts.append((t, verdict))
            t += 5
        }
        return watched
    }

    /// A Claude Code session running `flutter test` under its shell, the
    /// tester burning [cores].
    private func claudeRun(cores: Double, ncpu: Int = 14) -> Machine {
        let shell = Self.process(110, parent: 100, ago: 1, path: "/bin/zsh")
        let tester = Self.process(111, parent: 110, ago: 0, path: "/Users/me/fvm/bin/cache/flutter_tester")
        var machine = Machine()
        machine.ncpu = ncpu
        machine.table = { _ in [Self.claude, shell, tester] }
        machine.rates = { pid, _ in pid == 111 ? cores : 0 }
        machine.commandLines = [110: Self.claudeLine("flutter test")]
        return machine
    }

    // MARK: - Heavy

    /// A run over the threshold for two minutes is noticed, and its row
    /// says whose it is, what it runs, what it uses and why it went past.
    func testAHeavyRunIsNoticedAfterTwoMinutes() throws {
        let watched = watch(claudeRun(cores: 8), for: 130)

        XCTAssertEqual(watched.noticed, 120)
        let row = try XCTUnwrap(watched.last.rows.first)
        XCTAssertEqual(row.key, "110-\(Self.identity(110, ago: 1).startTime)")
        XCTAssertEqual(row.session, "claude-100")
        XCTAssertEqual(row.sessionName, "saqlume-150")
        XCTAssertEqual(row.command, ["flutter", "test"])
        XCTAssertEqual(row.cwd, Self.cwd)
        XCTAssertEqual(row.why, .noWrapper)
        XCTAssertEqual(row.cores, 8, accuracy: 0.01)
        XCTAssertEqual(row.since, Self.base.addingTimeInterval(-1))
        XCTAssertEqual(row.noticedAt, Self.base.addingTimeInterval(120))
        XCTAssertFalse(row.told)
        XCTAssertEqual(watched.last.notes.map(\.naming), [LoadRunNaming(session: "claude-100", thread: nil)])
    }

    /// A minute of the whole machine is over the threshold on average over
    /// two minutes, but only on half the cycles: no row.
    func testAMinutesBurstOfTheWholeMachineIsNotNoticed() {
        var machine = claudeRun(cores: 14)
        machine.rates = { pid, t in pid == 111 && t <= 60 ? 14 : 0 }

        XCTAssertNil(watch(machine, for: 240).noticed)
    }

    /// A suite that dips between its files on a quarter of the cycles is
    /// heavy all the same.
    func testARunThatDipsBetweenItsFilesIsNoticed() {
        var machine = claudeRun(cores: 8)
        machine.rates = { pid, t in pid == 111 ? (Int(t / 5) % 4 == 3 ? 2 : 8) : 0 }

        XCTAssertEqual(watch(machine, for: 130).noticed, 120)
    }

    // MARK: - A busy machine (task 462)

    /// A full suite on a Mac whose cores are all taken gets a core and a
    /// half and stands in line for five more: it is heavy by what it would
    /// take, and its row says what it gets.
    func testASuiteABusyMachineStarvesIsNoticed() throws {
        var machine = claudeRun(cores: 1.5)
        machine.waits = { pid, _ in pid == 111 ? 5 : 0 }
        let watched = watch(machine, for: 130)

        XCTAssertEqual(watched.noticed, 120)
        let row = try XCTUnwrap(watched.last.rows.first)
        XCTAssertEqual(row.cores, 1.5, accuracy: 0.01)
        XCTAssertEqual(watched.last.notes.count, 1)
    }

    /// A light command waits on a busy machine too: one test with its
    /// compiler would take two or three cores, and is not heavy.
    func testALightCommandOnABusyMachineIsNotNoticed() {
        var machine = claudeRun(cores: 0.7)
        machine.waits = { pid, _ in pid == 111 ? 2.3 : 0 }

        XCTAssertNil(watch(machine, for: 400).noticed)
    }

    /// The same light command on every machine: on a small one its three
    /// cores are over a place's share, and it is still one test.
    func testALightCommandIsNotNoticedOnABusySmallMachine() {
        for ncpu in [2, 4, 6, 8, 10] {
            var machine = claudeRun(cores: 0.7, ncpu: ncpu)
            machine.waits = { pid, _ in pid == 111 ? 2.3 : 0 }
            XCTAssertNil(watch(machine, for: 400).noticed, "\(ncpu)")
        }
    }

    /// A full suite, a job a core, is noticed on a busy small machine.
    func testAStarvedSuiteIsNoticedOnASmallMachine() {
        for ncpu in [4, 6, 8] {
            var machine = claudeRun(cores: 1, ncpu: ncpu)
            machine.waits = { pid, _ in pid == 111 ? Double(ncpu) - 1 : 0 }
            XCTAssertEqual(watch(machine, for: 130).noticed, 120, "\(ncpu)")
        }
    }

    /// One thread starved for minutes would take one core, no more.
    func testOneStarvedThreadIsNeverHeavy() {
        for ncpu in [2, 4, 14] {
            var machine = claudeRun(cores: 0.2, ncpu: ncpu)
            machine.waits = { pid, _ in pid == 111 ? 0.8 : 0 }
            XCTAssertNil(watch(machine, for: 300).noticed, "\(ncpu)")
        }
    }

    /// The same run, now with the cores it asks for and now starved, for
    /// four minutes each: it is noticed once and its row stands throughout.
    func testARowStandsWhileTheMachineIsBusyAndFreeInTurn() {
        var machine = claudeRun(cores: 0)
        machine.rates = { pid, t in pid == 111 ? (Int(t / 240) % 2 == 0 ? 6.5 : 1.5) : 0 }
        machine.waits = { pid, t in pid == 111 ? (Int(t / 240) % 2 == 0 ? 0 : 5) : 0 }
        let watched = watch(machine, for: 1_200)

        XCTAssertEqual(watched.noticed, 120)
        XCTAssertTrue(watched.verdicts.filter { $0.at >= 120 }.allSatisfy { $0.verdict.rows.count == 1 })
    }

    /// One busy thread is heavy on no machine.
    func testOneBusyCoreIsNeverHeavy() {
        for ncpu in [2, 4, 14] {
            XCTAssertNil(watch(claudeRun(cores: 1, ncpu: ncpu), for: 200).noticed, "\(ncpu)")
        }
    }

    /// The threshold is three quarters of a place's share, at least a core
    /// and a half: a run on all cores and one on half of them (`dart test`'s
    /// default) are heavy on every machine, one of four threads only on
    /// small ones.
    func testTheThresholdScalesWithTheMachine() {
        for ncpu in [4, 8, 14, 64] {
            XCTAssertEqual(watch(claudeRun(cores: Double(ncpu), ncpu: ncpu), for: 125).noticed, 120, "all of \(ncpu)")
            XCTAssertEqual(
                watch(claudeRun(cores: Double(ncpu / 2), ncpu: ncpu), for: 125).noticed, 120, "half of \(ncpu)")
        }
        XCTAssertEqual(watch(claudeRun(cores: 4, ncpu: 4), for: 125).noticed, 120)
        XCTAssertEqual(watch(claudeRun(cores: 4, ncpu: 8), for: 125).noticed, 120)
        XCTAssertNil(watch(claudeRun(cores: 4, ncpu: 14), for: 200).noticed)
        XCTAssertNil(watch(claudeRun(cores: 4, ncpu: 64), for: 200).noticed)
        XCTAssertEqual(LoadRunWatch.threshold(cpus: 7), 5.25)
        XCTAssertEqual(LoadRunWatch.threshold(cpus: 1), 1.5)
    }

    /// A noticed run stays through a lighter minute and goes after three
    /// minutes at or below half the threshold.
    func testALightMinuteKeepsTheRowAndThreeMinutesLetItGo() {
        var machine = claudeRun(cores: 8)
        machine.rates = { pid, t in pid == 111 ? (t <= 150 || (t > 210 && t <= 240) ? 8 : 1) : 0 }
        let watched = watch(machine, for: 520)

        func shown(at t: TimeInterval) -> Bool {
            !(watched.verdicts.first { $0.at == t }?.verdict.rows.isEmpty ?? true)
        }
        XCTAssertTrue(shown(at: 200), "a minute's lighter step")
        XCTAssertTrue(shown(at: 240))
        XCTAssertTrue(shown(at: 400))
        XCTAssertFalse(shown(at: 520), "three minutes at a core")
    }

    /// A row comes with a note owed until the book is told it went, and
    /// never again while the root lives, noticed again or not.
    func testOneNoteARunWhileItsRootLives() {
        var machine = claudeRun(cores: 8)
        machine.rates = { pid, t in pid == 111 ? (t <= 150 || t > 400 ? 8 : 0) : 0 }
        var watched = watch(machine, for: 125)
        XCTAssertEqual(watched.last.notes.count, 1)
        let key = Self.identity(110, ago: 1)
        watched.book.told(key)
        var book = watched.book
        // The same book on: the run fades and is noticed again.
        let rest = watchOn(machine, book: &book, from: 130, to: 700)
        XCTAssertTrue(rest.contains { !$0.rows.isEmpty && $0.rows[0].told }, "noticed again, told")
        XCTAssertTrue(rest.allSatisfy { $0.notes.isEmpty }, "a second note")
        XCTAssertTrue(rest.contains { $0.rows.isEmpty }, "it faded between")
    }

    /// The same cycles as `watch`, on a book a case already has.
    private func watchOn(
        _ machine: Machine, book: inout LoadRunBook, from start: TimeInterval, to end: TimeInterval
    ) -> [LoadRunVerdict] {
        var verdicts: [LoadRunVerdict] = []
        var own: [Int32: Double] = [:]
        // The tester's time before `start`, as `watch` grew it.
        var t: TimeInterval = 0
        while t < start {
            for process in machine.table(t) { own[process.identity.pid, default: 0] += machine.rates(process.identity.pid, t) * 5 }
            t += 5
        }
        let cpus = LoadShare.of(ncpu: machine.ncpu, memsize: 32 << 30, places: 2).cpus
        while t <= end {
            let table = machine.table(t)
            for process in table { own[process.identity.pid, default: 0] += machine.rates(process.identity.pid, t) * 5 }
            let runs = LoadRunWatch.runs(
                processes: table, sessions: machine.sessions, sessionRoots: Set(machine.sessions.map(\.root)),
                shape: .plain, deskRoots: [], environment: { _ in .unread },
                commandLine: { machine.commandLines[$0.identity.pid] ?? [] })
            var times: [ProcessIdentity: RunTimes] = [:]
            for process in table { times[process.identity] = RunTimes(own: own[process.identity.pid] ?? 0, reaped: 0) }
            verdicts.append(book.cycle(
                runs: runs, times: times, running: Set(table.map(\.identity)), at: Self.base.addingTimeInterval(t),
                placeCPUs: cpus, sessions: Dictionary(uniqueKeysWithValues: machine.sessions.map { ($0.id, $0) }),
                holdsPlace: { _ in false }))
            t += 5
        }
        return verdicts
    }

    /// No more than eight rows, the heaviest first.
    func testAtMostEightRowsTheHeaviestFirst() {
        var machine = Machine()
        machine.ncpu = 64
        var table = [Self.claude]
        for index in 0..<10 {
            let shell = Int32(110 + index * 2)
            table.append(Self.process(shell, parent: 100, ago: 1, path: "/bin/zsh"))
            table.append(Self.process(shell + 1, parent: shell, ago: 0, path: "/usr/bin/swift"))
        }
        machine.table = { _ in table }
        machine.rates = { pid, _ in pid % 2 == 1 ? 25 + Double(pid - 111) : 0 }

        let rows = watch(machine, for: 125).last.rows

        XCTAssertEqual(rows.count, 8)
        XCTAssertEqual(rows.first?.key.hasPrefix("128-"), true)
        XCTAssertEqual(rows.map(\.cores), rows.map(\.cores).sorted(by: >))
    }

    // MARK: - Claude Code

    /// A shell under the session is a run, through wrappers too; a program
    /// it starts by name is a service. A session inside a run is no member
    /// of it, and neither is the desk's run.
    func testClaudesRunsAreItsShellsLessOtherSessionsAndTheDesk() {
        let shell = Self.process(110, parent: 100, ago: 10, path: "/bin/zsh")
        let rtk = Self.process(120, parent: 100, ago: 10, path: "/opt/homebrew/bin/rtk")
        let rtkShell = Self.process(121, parent: 120, ago: 9, path: "/bin/bash")
        let mcp = Self.process(130, parent: 100, ago: 3_000, path: "/opt/homebrew/bin/node")
        let caffeinate = Self.process(131, parent: 100, ago: 3_000, path: "/usr/bin/caffeinate")
        let child = Self.process(112, parent: 110, ago: 8, path: Self.claudePath)
        let childTool = Self.process(113, parent: 112, ago: 7, path: "/usr/bin/swift")
        let holder = Self.process(114, parent: 110, ago: 6, path: "/bin/bash")
        let holderStep = Self.process(115, parent: 114, ago: 5, path: "/usr/bin/swift")
        let own = Self.process(116, parent: 110, ago: 5, path: "/usr/bin/java")
        let table = [Self.claude, shell, rtk, rtkShell, mcp, caffeinate, child, childTool, holder, holderStep, own]
        let childRow = LoadRunSession(id: "claude-112", vendor: .claude, root: child.identity)

        let runs = LoadRunWatch.runs(
            processes: table, sessions: [Self.claudeRow], sessionRoots: [Self.claude.identity, childRow.root],
            shape: .plain, deskRoots: [holder.identity], environment: { _ in .unread }, commandLine: { _ in [] })

        XCTAssertEqual(runs.map(\.key.pid).sorted(), [110, 120])
        let first = runs.first { $0.key.pid == 110 }
        XCTAssertEqual(first?.members.map(\.pid).sorted(), [110, 116])
        XCTAssertEqual(runs.first { $0.key.pid == 120 }?.members.map(\.pid), [120, 121])
    }

    /// agy is not judged, and nothing of a session the owner did not make
    /// Saqlume's is asked: only the sessions handed in are.
    func testAgyIsNotJudged() {
        let agy = Self.process(500, parent: 1, ago: 100, path: "/Applications/Antigravity.app/agy")
        let shell = Self.process(510, parent: 500, ago: 10, path: "/bin/zsh")
        let runs = LoadRunWatch.runs(
            processes: [agy, shell], sessions: [LoadRunSession(id: "agy-500", vendor: .agy, root: agy.identity)],
            sessionRoots: [agy.identity], shape: .plain, deskRoots: [], environment: { _ in .unread },
            commandLine: { _ in [] })
        XCTAssertEqual(runs, [])
    }

    /// The run ends with its root: a process it let go under launchd is no
    /// member, and with the root gone the row goes.
    func testARunEndsWithItsRoot() {
        let shell = Self.process(110, parent: 100, ago: 1, path: "/bin/zsh")
        let tester = Self.process(111, parent: 110, ago: 0, path: "/usr/bin/swift")
        let detached = Self.process(112, parent: 1, ago: 0, path: "/usr/bin/java")
        var machine = Machine()
        machine.table = { t in t <= 130 ? [Self.claude, shell, tester, detached] : [Self.claude, detached] }
        machine.rates = { pid, _ in pid == 111 || pid == 112 ? 8 : 0 }

        let watched = watch(machine, for: 135)

        XCTAssertEqual(watched.noticed, 120)
        XCTAssertEqual(watched.last.rows, [], "the root went")
    }

    // MARK: - Codex's shared server

    /// A shared server's window, its server with an MCP server, the host of
    /// code mode, and one command of the window's thread; [commands] are the
    /// command's processes under the server, the first its root.
    private func sharedServer(
        _ commands: [ProcessSnapshot], adopted: [Int32: String], environments: [Int32: RunEnvironment] = [:]
    ) -> Machine {
        let mcp = Self.process(310, parent: 300, ago: 3_000, path: "/opt/homebrew/bin/node")
        let host = Self.process(311, parent: 300, ago: 3_000, path: "/opt/homebrew/bin/codex-code-mode-host")
        var machine = Machine()
        machine.sessions = [Self.windowRow]
        let table = [Self.window, Self.server, mcp, host] + commands
        machine.table = { _ in table }
        var read: [ProcessIdentity: RunEnvironment] = [mcp.identity: RunEnvironment(carries: true)]
        var adoptions: [ProcessIdentity: ProcessIdentity] = [:]
        for process in commands {
            if let thread = adopted[process.identity.pid] {
                adoptions[process.identity] = Self.window.identity
                read[process.identity] = RunEnvironment(carries: true, thread: thread)
            } else if let environment = environments[process.identity.pid] {
                read[process.identity] = environment
            } else {
                read[process.identity] = .unread
            }
        }
        let shape = ProcessTreeShape(
            detached: [Self.server.identity], adoptions: adoptions, threadServers: [Self.server.identity],
            rootByThread: ["thread-w": Self.window.identity], environments: read)
        machine.shape = { _ in shape }
        return machine
    }

    /// `swift test` after zsh's `exec` is the command's root itself, and it
    /// names the window's thread.
    func testACodexCommandAfterExecIsARunOfTheWindowsThread() throws {
        let swift = Self.process(320, parent: 300, ago: 1, path: "/usr/bin/swift")
        var machine = sharedServer([swift], adopted: [320: "thread-w"])
        machine.rates = { pid, _ in pid == 320 ? 8 : 0 }
        machine.commandLines = [320: ["swift", "test", "--parallel"]]

        let watched = watch(machine, for: 120)

        let row = try XCTUnwrap(watched.last.rows.first)
        XCTAssertEqual(row.session, "codex-200")
        XCTAssertEqual(row.command, ["swift", "test", "--parallel"])
        XCTAssertEqual(watched.last.notes.first?.naming, LoadRunNaming(session: "codex-200", thread: "thread-w"))
    }

    /// A script whose shell hands over no environment, with three branches
    /// each naming the thread, is one run: the branches add up, and the
    /// session is the first branch's (R2-1).
    func testAScriptWithThreeBranchesIsOneRun() throws {
        let bash = Self.process(320, parent: 300, ago: 2, path: "/bin/bash")
        let branches = (0..<3).map { Self.process(321 + Int32($0), parent: 320, ago: 1, path: "/usr/bin/java") }
        var machine = sharedServer([bash] + branches, adopted: [321: "thread-w", 322: "thread-w", 323: "thread-w"])
        machine.rates = { pid, _ in pid > 320 && pid < 324 ? 2 : 0 }
        machine.commandLines = [320: ["/bin/bash", "build.sh"]]

        let watched = watch(machine, for: 120)

        XCTAssertEqual(watched.last.rows.count, 1)
        let row = try XCTUnwrap(watched.last.rows.first)
        XCTAssertEqual(row.cores, 6, accuracy: 0.01)
        XCTAssertEqual(row.command, ["/bin/bash", "build.sh"])
    }

    /// `check.sh` through the wrapper is the desk's run under the command's
    /// root: it leaves with its whole tree, no row stands, and the holder's
    /// use is the sum of its branches (R2-2).
    func testTheDesksRunUnderACommandIsNoRowAndItsHolderUsesItsTree() {
        let zsh = Self.process(320, parent: 300, ago: 3, path: "/bin/zsh")
        let check = Self.process(321, parent: 320, ago: 2, path: "/bin/bash")
        let build = Self.process(322, parent: 321, ago: 1, path: "/usr/bin/swift-build")
        let dart = Self.process(323, parent: 321, ago: 1, path: "/opt/homebrew/bin/dart")
        var machine = sharedServer([zsh, check, build, dart], adopted: [322: "thread-w", 323: "thread-w"])
        machine.deskRoots = [check.identity]
        machine.holders = ["token-1": check.identity]
        machine.rates = { pid, _ in pid == 322 ? 4 : pid == 323 ? 3 : 0 }

        let watched = watch(machine, for: 200)

        XCTAssertNil(watched.noticed)
        XCTAssertEqual(watched.holders["token-1"] ?? 0, 7, accuracy: 0.01)
    }

    /// A run of the file queue — its perl holder locks a place's file under
    /// the command's root — is never noticed, and its members are asked once.
    func testARunHoldingAPlacesFileIsNotNoticed() {
        let zsh = Self.process(320, parent: 300, ago: 3, path: "/bin/zsh")
        let perl = Self.process(321, parent: 320, ago: 2, path: "/usr/bin/perl")
        let tests = Self.process(322, parent: 320, ago: 1, path: "/opt/homebrew/bin/dart")
        var machine = sharedServer([zsh, perl, tests], adopted: [322: "thread-w"])
        machine.rates = { pid, _ in pid == 322 ? 8 : 0 }
        machine.placeHolders = [321]

        let watched = watch(machine, for: 200)

        XCTAssertNil(watched.noticed)
        XCTAssertEqual(Set(watched.placeQuestions), [320, 321])
        XCTAssertEqual(watched.placeQuestions.count, 2, "asked once each")
    }

    /// A command no process of which names a thread is no session's: it is
    /// not judged.
    func testACommandNothingOfWhichNamesAThreadIsNotJudged() {
        let bash = Self.process(320, parent: 300, ago: 2, path: "/bin/bash")
        let make = Self.process(321, parent: 320, ago: 1, path: "/usr/bin/make")
        var machine = sharedServer([bash, make], adopted: [:])
        machine.rates = { pid, _ in pid == 321 ? 8 : 0 }

        XCTAssertNil(watch(machine, for: 200).noticed)
    }

    /// An MCP server whose environment names no thread, and the host of code
    /// mode by its name, are services: no runs.
    func testServicesUnderTheServerAreNoRuns() {
        let machine = sharedServer([], adopted: [:])
        let runs = LoadRunWatch.runs(
            processes: machine.table(0), sessions: machine.sessions, sessionRoots: [Self.window.identity],
            shape: machine.shape(0), deskRoots: [], environment: { _ in .unread }, commandLine: { _ in [] })
        XCTAssertEqual(runs, [])
    }

    /// `saqlume-run` as the command's root: the desk's run when the desk
    /// counts it, a run with a wrapper when it does not.
    func testTheWrapperAsTheRootIsTheDesksOrARunWithAWrapper() {
        let wrapper = Self.process(320, parent: 300, ago: 2, path: "/Users/me/Library/Application Support/Saqlume/bin/saqlume-run")
        let swift = Self.process(321, parent: 320, ago: 1, path: "/usr/bin/swift")
        var machine = sharedServer(
            [wrapper, swift], adopted: [321: "thread-w"],
            environments: [320: RunEnvironment(carries: true, thread: nil)])
        machine.shape = { [shape = machine.shape(0)] _ in
            var environments = shape.environments
            environments[wrapper.identity] = RunEnvironment(carries: true, thread: "thread-w")
            environments[swift.identity] = RunEnvironment(carries: true, thread: "thread-w", runWhy: "no_answer")
            return ProcessTreeShape(
                detached: shape.detached, adoptions: [wrapper.identity: Self.window.identity],
                threadServers: shape.threadServers, rootByThread: shape.rootByThread, environments: environments)
        }
        let shape = machine.shape(0)
        func runs(desk: Set<ProcessIdentity>, line: [String] = []) -> [LoadRunCandidate] {
            LoadRunWatch.runs(
                processes: machine.table(0), sessions: machine.sessions, sessionRoots: [Self.window.identity],
                shape: shape, deskRoots: desk, environment: { _ in .unread },
                commandLine: { $0.identity == wrapper.identity ? line : [] })
        }

        XCTAssertEqual(runs(desk: [wrapper.identity]), [])
        XCTAssertEqual(runs(desk: []).map(\.why), [.notQueued])
        // In a project's queue it asked for no place among the runs (task 543).
        let landing = runs(desk: [], line: ["saqlume-run", "--queue", "landing", "--", "swift", "test"])
        XCTAssertEqual(landing.map(\.why), [.noWrapper])
        XCTAssertEqual(landing.map(\.queuesItself), [false])
        let queued = runs(desk: [], line: ["saqlume-run", "--", "tool", "--queue", "landing"])
        XCTAssertEqual(queued.map(\.queuesItself), [true])
        XCTAssertEqual(runs(desk: []).first?.naming, LoadRunNaming(session: "codex-200", thread: "thread-w"))
    }

    /// The session and its thread are kept from the first time a process
    /// named them while the root lives: on a light step only `sh` and
    /// `sleep` stand under the root, and the row stays with its measure
    /// (R3-3). A command never named is not judged.
    func testTheSessionIsKeptFromTheFirstNamingWhileTheRootLives() throws {
        let bash = Self.process(320, parent: 300, ago: 2, path: "/bin/bash")
        let java = Self.process(321, parent: 320, ago: 1, path: "/usr/bin/java")
        let sh = Self.process(322, parent: 320, ago: 1, path: "/bin/sh")
        let sleep = Self.process(323, parent: 322, ago: 1, path: "/bin/sleep")
        var machine = sharedServer([bash, java, sh, sleep], adopted: [321: "thread-w"])
        let named = machine.shape(0)
        let unnamed = ProcessTreeShape(
            detached: named.detached, threadServers: named.threadServers, rootByThread: named.rootByThread,
            environments: named.environments)
        machine.table = { [all = machine.table(0)] t in t <= 5 ? all : all.filter { $0.identity.pid != 321 } }
        machine.shape = { t in t <= 5 ? named : unnamed }
        machine.rates = { pid, t in (pid == 321 && t <= 5) || (pid == 323 && t > 5) ? 8 : 0 }
        machine.reaped = { _, _ in 0 }

        let watched = watch(machine, for: 125)

        let row = try XCTUnwrap(watched.last.rows.first)
        XCTAssertEqual(row.session, "codex-200")
        XCTAssertEqual(watched.last.notes.first?.naming.thread, "thread-w")
        XCTAssertEqual(row.cores, 8, accuracy: 0.01, "the measure went on")

        var never = sharedServer([bash, sh, sleep], adopted: [:])
        never.rates = { pid, _ in pid == 323 ? 8 : 0 }
        XCTAssertNil(watch(never, for: 200).noticed)
    }

    /// Another window took the thread up (`codex resume`) while its command
    /// ran: the row goes with the thread, its measure and its note's word
    /// kept (task 464).
    func testANoticedRunGoesWithItsThreadToAnotherWindow() throws {
        let swift = Self.process(320, parent: 300, ago: 1, path: "/usr/bin/swift")
        var machine = sharedServer([swift, Self.direct], adopted: [320: "thread-w"])
        machine.sessions = [Self.windowRow, Self.directRow]
        let before = machine.shape(0)
        let after = ProcessTreeShape(
            detached: before.detached, adoptions: [swift.identity: Self.direct.identity],
            threadServers: before.threadServers, rootByThread: ["thread-w": Self.direct.identity],
            environments: before.environments)
        machine.shape = { t in t <= 130 ? before : after }
        machine.rates = { pid, _ in pid == 320 ? 8 : 0 }

        XCTAssertEqual(watch(machine, for: 130).last.rows.map(\.session), ["codex-200"])
        let moved = try XCTUnwrap(watch(machine, for: 140).last.rows.first)
        XCTAssertEqual(moved.session, "codex-400")
        XCTAssertEqual(moved.sessionName, "codex exec")
        XCTAssertEqual(moved.cores, 8, accuracy: 0.01)
    }

    /// `/new` in the window amid the thread's turn: the thread has a row of
    /// its own, under no process, and the run goes there (task 464).
    func testANoticedRunGoesToItsThreadsOwnRow() throws {
        let swift = Self.process(320, parent: 300, ago: 1, path: "/usr/bin/swift")
        var machine = sharedServer([swift], adopted: [320: "thread-w"])
        let own = LoadRunSession(
            id: "codex-thread-w", vendor: .codex, root: ProcessIdentity(pid: 0, startTime: 7, uid: getuid()),
            conversation: "thread-w", name: "left behind")
        machine.sessions = [Self.windowRow, own]
        let before = machine.shape(0)
        let after = ProcessTreeShape(
            detached: before.detached, threadServers: before.threadServers,
            rootByThread: ["thread-x": Self.window.identity], rowByThread: ["thread-w": own.root],
            environments: before.environments)
        machine.shape = { t in t <= 130 ? before : after }
        machine.rates = { pid, _ in pid == 320 ? 8 : 0 }

        XCTAssertEqual(watch(machine, for: 130).last.rows.map(\.session), ["codex-200"])
        let moved = try XCTUnwrap(watch(machine, for: 140).last.rows.first)
        XCTAssertEqual(moved.session, "codex-thread-w")
        XCTAssertEqual(moved.sessionName, "left behind")
        XCTAssertEqual(moved.cores, 8, accuracy: 0.01)
    }

    // MARK: - Codex's direct mode

    /// A child of a session's own `codex` is a run of that session; its MCP
    /// server, which hands over an environment with no thread, is not.
    func testADirectSessionsChildIsItsRun() {
        let zsh = Self.process(410, parent: 400, ago: 2, path: "/bin/zsh")
        let mcp = Self.process(411, parent: 400, ago: 2_000, path: "/opt/homebrew/bin/node")
        var environments: [Int32: RunEnvironment] = [411: RunEnvironment(carries: true)]
        environments[410] = .unread
        let runs = LoadRunWatch.runs(
            processes: [Self.direct, zsh, mcp], sessions: [Self.directRow], sessionRoots: [Self.direct.identity],
            shape: .plain, deskRoots: [], environment: { environments[$0.identity.pid] ?? .unread },
            commandLine: { _ in ["/bin/zsh", "-lc", "make -j8 'all tests'"] })

        XCTAssertEqual(runs.map(\.key.pid), [410])
        XCTAssertEqual(runs.first?.naming, LoadRunNaming(session: "codex-400", thread: nil))
        XCTAssertEqual(runs.first?.command, ["make", "-j8", "all tests"])
    }

    /// The shared server and a session of the direct mode in one table: the
    /// direct session's children are read whatever the shape (R3-2), its MCP
    /// server is no run, and the server under the window that started it is
    /// no run of the window.
    func testTheSharedServerAndADirectSessionInOneTable() {
        let swift = Self.process(320, parent: 300, ago: 1, path: "/usr/bin/swift")
        var machine = sharedServer([swift], adopted: [320: "thread-w"])
        let zsh = Self.process(410, parent: 400, ago: 2, path: "/bin/zsh")
        let mcp = Self.process(411, parent: 400, ago: 2_000, path: "/opt/homebrew/bin/node")
        let table = machine.table(0) + [Self.direct, zsh, mcp]
        machine.sessions = [Self.windowRow, Self.directRow]
        let environments: [Int32: RunEnvironment] = [411: RunEnvironment(carries: true)]

        let runs = LoadRunWatch.runs(
            processes: table, sessions: machine.sessions, sessionRoots: [Self.window.identity, Self.direct.identity],
            shape: machine.shape(0), deskRoots: [], environment: { environments[$0.identity.pid] ?? .unread },
            commandLine: { _ in [] })

        XCTAssertEqual(runs.map(\.key.pid).sorted(), [320, 410])
        XCTAssertEqual(runs.first { $0.key.pid == 410 }?.naming?.session, "codex-400")
        XCTAssertEqual(runs.first { $0.key.pid == 320 }?.naming?.session, "codex-200")
    }

    // MARK: - Why

    /// What the wrapper said, read breadth first at the first process under
    /// it that hands over its environment (R3-5): through `/bin/bash` to
    /// `java`. Without its word, an older wrapper's `CODEX_SANDBOX`; with
    /// nothing readable under it, nothing to say.
    func testWhyIsWhatTheWrapperSaidReadBreadthFirst() {
        let zsh = Self.process(110, parent: 100, ago: 4, path: "/bin/zsh")
        let wrapper = Self.process(111, parent: 110, ago: 3, path: "/Users/me/Library/Application Support/Saqlume/bin/saqlume-run")
        let bash = Self.process(112, parent: 111, ago: 2, path: "/bin/bash")
        let java = Self.process(113, parent: 112, ago: 1, path: "/usr/bin/java")
        let table = [Self.claude, zsh, wrapper, bash, java]
        func why(_ environments: [Int32: RunEnvironment]) -> LoadRunWhy? {
            LoadRunWatch.runs(
                processes: table, sessions: [Self.claudeRow], sessionRoots: [Self.claude.identity], shape: .plain,
                deskRoots: [], environment: { environments[$0.identity.pid] ?? .unread }, commandLine: { _ in [] }
            ).first?.why
        }

        XCTAssertEqual(why([113: RunEnvironment(carries: true, runWhy: "sandbox")]), .sandbox)
        XCTAssertEqual(why([113: RunEnvironment(carries: true, runWhy: "no_answer")]), .notQueued)
        XCTAssertEqual(why([113: RunEnvironment(carries: true, runWhy: "a_newer_word")]), .notQueued)
        XCTAssertEqual(
            why([111: RunEnvironment(carries: true, codexSandbox: true), 113: RunEnvironment(carries: true)]), .sandbox,
            "an older wrapper in Codex's sandbox")
        XCTAssertEqual(why([113: RunEnvironment(carries: true)]), .notQueued, "an older wrapper anywhere else")
        XCTAssertEqual(why([:]), .notQueued, "nothing readable under the wrapper")
        XCTAssertEqual(
            LoadRunWatch.runs(
                processes: [Self.claude, zsh, Self.process(114, parent: 110, ago: 1, path: "/usr/bin/swift")],
                sessions: [Self.claudeRow], sessionRoots: [Self.claude.identity], shape: .plain, deskRoots: [],
                environment: { _ in .unread }, commandLine: { _ in [] }
            ).first?.why, .noWrapper)
    }

    // MARK: - Command

    /// What the agent typed: Claude Code's `eval` body, codex's `-lc`, the
    /// root itself after `exec`, cut as the desk cuts a command.
    func testTheCommandIsWhatTheAgentTyped() {
        XCTAssertEqual(LoadRunWatch.command(of: Self.claudeLine("flutter test test/core")), ["flutter", "test", "test/core"])
        XCTAssertEqual(
            LoadRunWatch.command(of: Self.claudeLine("echo 'a b' \"c d\" && grep -n x\nnext line")),
            ["echo", "a b", "c d", "&&", "grep", "-n", "x\nnext", "line"])
        XCTAssertEqual(LoadRunWatch.command(of: ["/bin/zsh", "-lc", "swift test --filter 'A|B'"]),
                       ["swift", "test", "--filter", "A|B"])
        XCTAssertEqual(LoadRunWatch.command(of: ["swift-test", "--parallel"]), ["swift-test", "--parallel"])
        XCTAssertEqual(
            LoadRunWatch.command(of: Self.claudeLine("L=/tmp/x; split -n l/3 $L/all; for p in a b; do (flutter test $(cat $p)) & done")),
            ["flutter", "test", "$(cat", "$p)"], "the heavy run, not what the line begins with")
        XCTAssertEqual(LoadRunWatch.command(of: ["/bin/bash", "scripts/check.sh"]), ["/bin/bash", "scripts/check.sh"])
        let long = LoadRunWatch.command(of: ["x"] + Array(repeating: String(repeating: "y", count: 300), count: 30))
        XCTAssertEqual(long.count, 20)
        XCTAssertEqual(long[1].count, 200)
    }

    // MARK: - Build daemons

    /// A build daemon is measured with the run (task 338) and is nothing
    /// else of it: whether the run holds a place's file is not asked of it.
    func testADaemonIsMeasuredAndNotAskedAboutPlaces() {
        let root = Self.process(700, parent: 100, ago: 30, path: "/bin/zsh")
        let daemon = Self.process(800, parent: 1, ago: 9_000, path: "/opt/jdk/bin/java")
        var run = LoadRunCandidate(
            root: root, members: [root.identity], naming: LoadRunNaming(session: Self.claudeRow.id, thread: nil),
            why: .noWrapper, command: ["./gradlew", "assembleDebug"])
        run.daemons = [daemon.identity]
        var book = LoadRunBook()
        var asked: [Int32] = []
        var last = LoadRunVerdict()
        for cycle in 0...26 {
            let t = TimeInterval(cycle) * 5
            last = book.cycle(
                runs: [run],
                times: [root.identity: RunTimes(own: 0, reaped: 0),
                        daemon.identity: RunTimes(own: 9_000 + t * 9, reaped: 0)],
                running: [root.identity, daemon.identity], at: Self.base.addingTimeInterval(t), placeCPUs: 7,
                sessions: [Self.claudeRow.id: Self.claudeRow],
                holdsPlace: { asked.append($0.pid); return $0.pid == 800 })
        }
        XCTAssertEqual(last.rows.first?.cores ?? 0, 9, accuracy: 0.01)
        XCTAssertEqual(asked, [700])
    }
}

/// Environments a case sets by pid; the rest hand over none.
private struct FixedEnvironments: EphemeralArgumentReading {
    let environments: [Int32: RunEnvironment]

    init(_ environments: [Int32: RunEnvironment]) { self.environments = environments }

    func arguments(of identity: ProcessIdentity) throws -> EphemeralArguments {
        let found = environments[identity.pid] ?? .unread
        return EphemeralArguments(
            codexThreadID: found.thread, carriesEnvironment: found.carries, runWhy: found.runWhy,
            codexSandbox: found.codexSandbox)
    }
}
