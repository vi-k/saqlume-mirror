import Darwin
import Foundation
import XCTest
@testable import SaqlumeCore

/// The helper's schedule of periodic tasks (task 84, step 8 of the plan):
/// a tick through `PeriodicDesk` with a stand-in clock, commands and window,
/// written through a real `TrackerDesk`.
final class PeriodicDeskTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let start = ISO8601DateFormatter().date(from: "2026-12-13T10:00:00Z")!
    private var clock: Clock!
    private var commands: Commands!
    private var window: Window!
    private var prints: PeriodicPrints!
    private var trackerDesk: TrackerDesk!

    override func setUpWithError() throws {
        try super.setUpWithError()
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        project = "/private/tmp/pd-" + String(UUID().uuidString.prefix(8).lowercased())
        try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
        clock = Clock(wall: start, monotonic: 1000)
        commands = Commands()
        window = Window()
        prints = PeriodicPrints(url: nil)
    }

    override func tearDown() {
        try? fm.removeItem(atPath: project)
        super.tearDown()
    }

    // MARK: - Stand-ins

    final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var wallNow: Date
        private var monotonicNow: TimeInterval
        init(wall: Date, monotonic: TimeInterval) {
            wallNow = wall
            monotonicNow = monotonic
        }
        var wall: Date { lock.withLock { wallNow } }
        var monotonic: TimeInterval { lock.withLock { monotonicNow } }
        /// The Mac awake for [seconds].
        func pass(_ seconds: TimeInterval) {
            lock.withLock {
                wallNow += seconds
                monotonicNow += seconds
            }
        }
        /// The Mac asleep for [seconds]: the monotonic clock stands.
        func sleep(_ seconds: TimeInterval) { lock.withLock { wallNow += seconds } }
    }

    final class Commands: PeriodicCommandPort, @unchecked Sendable {
        private let lock = NSLock()
        private(set) var orders: [PeriodicCommandOrder] = []
        private(set) var killed: [pid_t] = []
        private var ends: [String: @Sendable (PeriodicCommandResult) -> Void] = [:]
        var alive: Set<pid_t> = []
        var refuse = false
        /// A command that ends as it starts, before its run is written.
        var endAtOnce: PeriodicCommandResult?
        /// Told of each start once the process is up, before the run is
        /// written: what its first child asks then.
        var onStart: (@Sendable (PeriodicCommandStart) -> Void)?

        func start(
            _ order: PeriodicCommandOrder, ended: @escaping @Sendable (PeriodicCommandResult) -> Void
        ) -> PeriodicCommandStart? {
            let started: PeriodicCommandStart? = lock.withLock {
                guard !refuse else { return nil }
                orders.append(order)
                if let endAtOnce {
                    ended(endAtOnce)
                } else {
                    ends[order.id] = ended
                }
                let pid = pid_t(5000 + orders.count)
                return PeriodicCommandStart(
                    pid: pid, identity: ProcessIdentity(pid: pid, startTime: 1, uid: 501), log: "/dev/null")
            }
            if let started, let onStart = lock.withLock({ self.onStart }) { onStart(started) }
            return started
        }

        func stop(_ identity: ProcessIdentity) { lock.withLock { killed.append(identity.pid) } }
        func running(_ identity: ProcessIdentity) -> Bool { lock.withLock { alive.contains(identity.pid) } }

        /// Ends run [id] as its runner's thread would.
        func end(_ id: String, _ result: PeriodicCommandResult) {
            let ended = lock.withLock { ends.removeValue(forKey: id) }
            ended?(result)
        }
    }

    final class Window: @unchecked Sendable {
        private let lock = NSLock()
        var open = false
        /// What the window answers a launch with.
        var refusal: PeriodicWhy?
        private(set) var launches: [PeriodicLaunch] = []
        private(set) var ends: [PeriodicSessionEnd] = []
        var port: PeriodicWindowPort {
            PeriodicWindowPort(
                isOpen: { self.lock.withLock { self.open } },
                launch: { order in
                    self.lock.withLock {
                        self.launches.append(order)
                        return self.refusal
                    }
                },
                end: { order in self.lock.withLock { self.ends.append(order) } })
        }
    }

    // MARK: - The world

    private func stamp(_ date: Date) -> String { PeriodicFormat.stamp(date, zone: zone) }

    /// Periodic task 1 in a tracker, its header lines [lines] after the
    /// title; its print saved unless [printed] is false.
    private func makeTask(_ lines: [String], printed: Bool = true) async throws -> PeriodicDesk {
        let clock = self.clock!
        let made = TrackerDesk(project: project, clock: { clock.wall }, zone: zone)
        _ = try await made.apply(.create)
        let header = (["---", "title: Почта", "order: 4096"] + lines + ["---", "Проверить почту.", ""])
            .joined(separator: "\n")
        try fm.createDirectory(atPath: tracker + "/1-mail", withIntermediateDirectories: true)
        try header.write(toFile: tracker + "/1-mail/periodic.md", atomically: false, encoding: .utf8)
        try "".write(toFile: tracker + "/1-mail/runs.jsonl", atomically: false, encoding: .utf8)
        try "1\n".write(toFile: tracker + "/.last-number", atomically: false, encoding: .utf8)
        await made.rescan()
        await made.ready()
        trackerDesk = made
        if printed {
            prints.set(project: project, number: 1, print: PeriodicSettings.print(runner: .command, command: "tool/mail.sh", script: nil))
        }
        let desk = PeriodicDesk(
            trackers: { _ in made }, commands: commands, window: window.port, prints: prints,
            clock: { clock.wall }, monotonic: { clock.monotonic }, zone: { [zone] in zone })
        await desk.refresh(project: project)
        return desk
    }

    private func commandTask(next: Date, extra: [String] = []) -> [String] {
        ["status: open", "rule: every 30m", "runner: command", "command: tool/mail.sh",
         "next: \(stamp(next))", "limit: 10m", "runs: 0"] + extra
    }

    private func header() -> TrackerDocument {
        TrackerFormat.parse((try? String(contentsOfFile: tracker + "/1-mail/periodic.md", encoding: .utf8)) ?? "")
    }

    private func runs() -> [PeriodicRunLine] {
        PeriodicFormat.runs(in: (try? String(contentsOfFile: tracker + "/1-mail/runs.jsonl", encoding: .utf8)) ?? "")
    }

    private func commits() -> Int {
        let output = TrackerHistory.run(["rev-list", "--count", "HEAD"], root: tracker).output
        return Int(String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    /// Waits for [condition], which a command's end on another thread makes
    /// true.
    private func eventually(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    // MARK: - Cases

    /// A Claude turn's end as the book reads it: an API error ends the run,
    /// the account's limit apart; an interrupt, whoever cut the turn, leaves
    /// it waiting as it did (task 189).
    func testOnlyAnAPIErrorIsATurnFailureOfTheRun() {
        XCTAssertEqual(PeriodicDesk.turnFailure("rate_limit"), .limit)
        XCTAssertEqual(PeriodicDesk.turnFailure("server_error"), .failed)
        XCTAssertEqual(PeriodicDesk.turnFailure("a_kind_of_tomorrow"), .failed)
        for kind in ["interrupt.permission_denied", "interrupt.other", "interrupt.session"] {
            XCTAssertNil(PeriodicDesk.turnFailure(kind), kind)
        }
    }

    func testADueCommandRunsAndEndsInOneCommit() async throws {
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(-30)))
        let ticked = await desk.tick(PeriodicTickFacts(windowOpen: false))
        XCTAssertTrue(ticked)
        XCTAssertEqual(commands.orders.map(\.id), ["1-1"])
        XCTAssertEqual(commands.orders.first?.command, "tool/mail.sh")
        XCTAssertEqual(commands.orders.first?.project, project)
        var doc = header()
        XCTAssertEqual(doc.periodicRun?.id, "1-1")
        XCTAssertEqual(doc.periodicRun?.by, .schedule)
        XCTAssertEqual(doc.periodicRunProcess?.pid, 5001)
        XCTAssertEqual(doc.periodicRuns, 1)

        // Not its minute yet: nothing more.
        clock.pass(30)
        let again = await desk.tick(PeriodicTickFacts(windowOpen: false))
        XCTAssertFalse(again)

        let before = commits()
        commands.end("1-1", PeriodicCommandResult(outcome: .found, report: "2 письма", state: Data(#"{"n":2}"#.utf8), log: "1-1"))
        await eventually { self.commits() > before }
        doc = header()
        XCTAssertNil(doc.periodicRun)
        XCTAssertNil(doc.periodicRunProcess)
        XCTAssertEqual(doc.periodicNext, start.addingTimeInterval(30 + 1800))
        XCTAssertEqual(runs().map(\.outcome), [.found])
        XCTAssertEqual(runs().first?.report, "2 письма")
        XCTAssertEqual(runs().first?.log, "1-1")
        XCTAssertEqual(doc.entries.last?.text, "run 1-1 found: 2 письма\n")
        XCTAssertEqual(try? String(contentsOfFile: tracker + "/1-mail/state.json", encoding: .utf8), #"{"n":2}"#)
        XCTAssertEqual(commits(), before + 1, "the end is one commit of the tracker")
    }

    /// A command of `command_then_agent` that found something leaves its
    /// memory to the session it hands the run to (review round 1).
    func testACommandThatHandsOverKeepsItsMemory() async throws {
        let lines = ["status: open", "rule: every 30m", "runner: command_then_agent", "command: tool/mail.sh",
                     "agent: claude", "next: \(stamp(start.addingTimeInterval(-30)))", "limit: 10m", "runs: 0"]
        let desk = try await makeTask(lines, printed: false)
        prints.set(
            project: project, number: 1,
            print: PeriodicSettings.print(runner: .commandThenAgent, command: "tool/mail.sh", script: nil))
        window.open = true
        _ = await desk.tick(PeriodicTickFacts(windowOpen: true))
        XCTAssertEqual(commands.orders.map(\.id), ["1-1"])
        let before = commits()
        commands.end("1-1", PeriodicCommandResult(
            outcome: .found, report: "2 письма", state: Data(#"{"seen":2}"#.utf8), log: "1-1"))
        await eventually { self.commits() > before }
        XCTAssertEqual(header().periodicRunReport?.report, "2 письма")
        XCTAssertEqual(
            try? String(contentsOfFile: tracker + "/1-mail/state.json", encoding: .utf8), #"{"seen":2}"#,
            "what the command saw is not found again")
    }

    /// A command that ends before its run is written ends that run, and
    /// not as a helper gone (review round 1).
    func testACommandEndingBeforeItsRunIsWrittenEndsTheRun() async throws {
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(-30)))
        commands.endAtOnce = PeriodicCommandResult(
            outcome: .found, report: "2 письма", state: Data(#"{"n":2}"#.utf8), log: "1-1")
        _ = await desk.tick(PeriodicTickFacts(windowOpen: false))
        await eventually { !self.runs().isEmpty }
        XCTAssertNil(header().periodicRun)
        XCTAssertEqual(runs().map(\.outcome), [.found])
        XCTAssertEqual(runs().first?.report, "2 письма")
        XCTAssertEqual(try? String(contentsOfFile: tracker + "/1-mail/state.json", encoding: .utf8), #"{"n":2}"#)
    }

    /// A session that fails after its command handed the run over keeps
    /// the command's report and log in the run's line (review round 2).
    func testASessionFailingAfterAHandOverKeepsTheCommandsReport() async throws {
        let lines = ["status: open", "rule: every 30m", "runner: command_then_agent", "command: tool/mail.sh",
                     "agent: claude", "next: \(stamp(start.addingTimeInterval(-30)))", "limit: 10m", "runs: 0"]
        let desk = try await makeTask(lines, printed: false)
        prints.set(
            project: project, number: 1,
            print: PeriodicSettings.print(runner: .commandThenAgent, command: "tool/mail.sh", script: nil))
        window.open = true
        window.refusal = .sessionNotStarted
        _ = await desk.tick(PeriodicTickFacts(windowOpen: true))
        commands.end("1-1", PeriodicCommandResult(
            outcome: .found, report: "2 письма", state: Data(#"{"seen":2}"#.utf8), log: "1-1"))
        await eventually { !self.runs().isEmpty }
        XCTAssertEqual(runs().map(\.outcome), [.failed])
        XCTAssertEqual(runs().first?.report, "2 письма", "what the command found is not lost")
        XCTAssertEqual(runs().first?.log, "1-1")
        XCTAssertTrue(header().entries.last?.text.contains("2 письма") == true)
    }

    func testATaskWithNoNextIsArmedByItsRule() async throws {
        var lines = commandTask(next: start)
        lines.removeAll { $0.hasPrefix("next:") }
        let desk = try await makeTask(lines)
        await desk.tick(PeriodicTickFacts(windowOpen: false))
        XCTAssertEqual(header().periodicNext, start.addingTimeInterval(1800))
        XCTAssertTrue(commands.orders.isEmpty)
    }

    func testASleepSeenByTheTickIsAMissedRunAsleep() async throws {
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(600)))
        await desk.tick(PeriodicTickFacts(windowOpen: false))
        XCTAssertTrue(commands.orders.isEmpty)
        clock.pass(60)
        clock.sleep(3 * 3600)
        await desk.tick(PeriodicTickFacts(windowOpen: false))
        XCTAssertEqual(runs().map(\.outcome), [.missed])
        XCTAssertEqual(runs().first?.why, "asleep")
        XCTAssertEqual(runs().first?.id, "1-1")
        XCTAssertEqual(header().periodicRun?.by, .catchUp)
        XCTAssertEqual(header().periodicRun?.id, "1-2")
        XCTAssertEqual(commands.orders.map(\.id), ["1-2"])
    }

    func testAHelperStartedAfterTheDueIsAMissedRunHelperDown() async throws {
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(-3600)))
        await desk.tick(PeriodicTickFacts(windowOpen: false))
        XCTAssertEqual(runs().first?.why, "helper down")
        XCTAssertEqual(header().periodicRun?.by, .catchUp)
    }

    func testARestartStopsTheCommandAHelperBeforeStarted() async throws {
        let begun = start.addingTimeInterval(-120)
        commands.alive = [4242]
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(1800), extra: [
            "run: 1-4 schedule \(stamp(begun)) \(stamp(begun)) command \(stamp(begun))",
            "run_process: 4242 7 501", "runs: 4",
        ]))
        await desk.tick(PeriodicTickFacts(windowOpen: false))
        XCTAssertEqual(commands.killed, [4242])
        XCTAssertEqual(runs().map(\.why), ["helper restarted"])
        XCTAssertNil(header().periodicRun)
        XCTAssertTrue(commands.orders.isEmpty)
    }

    func testACommandPastItsLimitIsKilledAsTimeout() async throws {
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(-30)))
        await desk.tick(PeriodicTickFacts(windowOpen: false))
        clock.pass(11 * 60)
        await desk.tick(PeriodicTickFacts(windowOpen: false))
        XCTAssertEqual(commands.killed, [5001])
        XCTAssertEqual(runs().map(\.why), ["timeout"])
        XCTAssertEqual(runs().first?.log, "1-1")
        // The killed command's end, heard after, changes nothing.
        commands.end("1-1", PeriodicCommandResult(outcome: .failed, report: "", why: "signal 9", log: "1-1"))
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(runs().count, 1)
    }

    func testACommandTheOwnerDidNotSaveDoesNotRun() async throws {
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(-30)), printed: false)
        let before = commits()
        await desk.tick(PeriodicTickFacts(windowOpen: false))
        XCTAssertTrue(commands.orders.isEmpty)
        XCTAssertEqual(runs().map(\.why), ["command changed"])
        XCTAssertEqual(header().periodicRuns, 1)
        XCTAssertNil(header().periodicRun)
        XCTAssertEqual(commits(), before + 1)
        // The window shows it changed past it, until the owner allows it.
        let changed = await desk.summary
        XCTAssertEqual(changed.first?.commandChanged, true)
        await desk.saved(project: project, number: 1, settings: PeriodicSettings(rule: "every 30m", runner: .command, command: "tool/mail.sh"))
        let allowed = await desk.summary
        XCTAssertEqual(allowed.first?.commandChanged, false)
    }

    /// A command a session set waits for the owner's Allow (task 84): its
    /// time passes with no run and no failed line; once allowed, it runs.
    func testACommandASessionSetWaitsQuietlyForTheOwnersAllow() async throws {
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(-30)), printed: false)
        await desk.awaitAllow(project: project, number: 1)
        await desk.tick(PeriodicTickFacts(windowOpen: false))
        XCTAssertTrue(commands.orders.isEmpty)
        XCTAssertTrue(runs().isEmpty, "no failed run for each time it waits")
        XCTAssertEqual(header().periodicRuns, 0)
        XCTAssertEqual(header().value("next"), stamp(start.addingTimeInterval(1800)), "its next time by the rule")
        let waiting = await desk.summary
        XCTAssertEqual(waiting.first?.commandChanged, true, "its tab shows Allow")

        await desk.saved(project: project, number: 1, settings: PeriodicSettings(rule: "every 30m", runner: .command, command: "tool/mail.sh"))
        clock.pass(1800)
        await desk.tick(PeriodicTickFacts(windowOpen: false))
        XCTAssertEqual(commands.orders.count, 1, "allowed, it runs at its time")
    }

    /// Settings saved on a task whose session's script waits, the script
    /// not read, keep it waiting quietly (review round 2).
    func testSettingsSavedWithTheScriptUnreadKeepItWaitingQuietly() async throws {
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(-30)), printed: false)
        try "echo hi\n".write(toFile: tracker + "/1-mail/run.sh", atomically: false, encoding: .utf8)
        await desk.awaitAllow(project: project, number: 1)
        let settings = PeriodicSettings(rule: "every 30m", runner: .command, command: "tool/mail.sh")
        await desk.saved(project: project, number: 1, settings: settings)
        XCTAssertTrue(prints.awaitsAllow(project: project, number: 1))
        await desk.tick(PeriodicTickFacts(windowOpen: false))
        XCTAssertTrue(runs().isEmpty, "no failed run for each time it waits")
        XCTAssertTrue(commands.orders.isEmpty)

        await desk.saved(
            project: project, number: 1, settings: settings,
            allowing: PeriodicSettings.scriptPrint(Data("echo hi\n".utf8)))
        XCTAssertFalse(prints.awaitsAllow(project: project, number: 1), "the script read is allowed")
    }

    func testAShellThatDoesNotStartFailsTheRun() async throws {
        commands.refuse = true
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(-30)))
        await desk.tick(PeriodicTickFacts(windowOpen: false))
        XCTAssertEqual(runs().map(\.why), ["exit 127"])
        XCTAssertNil(header().periodicRun)
    }

    func testAnAgentRunAsksTheOpenWindowOrWaitsForIt() async throws {
        let desk = try await makeTask([
            "status: open", "rule: every 1h", "runner: agent", "agent: claude", "model: opus",
            "next: \(stamp(start.addingTimeInterval(-30)))", "runs: 0",
        ])
        await desk.tick(PeriodicTickFacts(windowOpen: false))
        XCTAssertEqual(header().periodicRun?.phase, .waiting)
        XCTAssertTrue(window.launches.isEmpty)

        clock.pass(60)
        await desk.tick(PeriodicTickFacts(windowOpen: true))
        XCTAssertEqual(header().periodicRun?.phase, .launching)
        XCTAssertEqual(window.launches.map(\.run), ["1-1"])
        XCTAssertEqual(window.launches.first?.agent, "claude")
        XCTAssertEqual(window.launches.first?.model, "opus")
        XCTAssertEqual(window.launches.first?.prompt, PeriodicDesk.prompt(run: "1-1", number: 1))

        // No session took it in two minutes.
        clock.pass(180)
        await desk.tick(PeriodicTickFacts(windowOpen: true))
        XCTAssertEqual(runs().map(\.why), ["session not started"])
    }

    func testAFolderClaudeDoesNotTrustFailsTheRunAtOnce() async throws {
        let desk = try await makeTask([
            "status: open", "rule: every 1h", "runner: agent", "agent: claude",
            "next: \(stamp(start.addingTimeInterval(-30)))", "runs: 0",
        ])
        window.open = true
        window.refusal = .folderNotTrusted
        await desk.tick(PeriodicTickFacts(windowOpen: true))
        XCTAssertEqual(window.launches.map(\.run), ["1-1"])
        XCTAssertEqual(runs().map(\.why), ["folder not trusted"])
        XCTAssertNil(header().periodicRun)
        XCTAssertNotNil(header().value("next"), "the next run is armed")
    }

    func testTheWindowsRefusalOfALaunchIsReadAsItsWhy() {
        XCTAssertNil(LiveHelperDaemon.launchRefusal(nil))
        XCTAssertNil(LiveHelperDaemon.launchRefusal(["started": .bool(true)]))
        XCTAssertEqual(LiveHelperDaemon.launchRefusal(["refused": .string("folder_not_trusted")]), .folderNotTrusted)
        XCTAssertEqual(LiveHelperDaemon.launchRefusal(["refused": .string("no_agent")]), .sessionNotStarted)
    }

    func testASessionsBusyTimeIsItsLimit() async throws {
        let begun = start.addingTimeInterval(-60)
        let desk = try await makeTask([
            "status: open", "rule: every 1h", "runner: agent", "agent: claude", "limit: 2m",
            "next: \(stamp(start.addingTimeInterval(3600)))", "runs: 1",
            "run: 1-1 schedule \(stamp(begun)) \(stamp(begun)) agent \(stamp(begun))",
            "session: claude abc",
        ])
        let facts = PeriodicTickFacts(windowOpen: true) { _ in (true, true, nil) }
        let idle = PeriodicTickFacts(windowOpen: true) { _ in (true, false, nil) }
        let held = await desk.summary
        XCTAssertEqual(held.first?.session, "claude abc", "the window marks the row by its session")
        XCTAssertEqual(held.first?.commandChanged, false, "an agent has no command")
        await desk.tick(facts)
        clock.pass(60)
        await desk.tick(idle)
        clock.pass(60)
        await desk.tick(facts)
        XCTAssertTrue(runs().isEmpty, "two busy minutes are within the limit")
        clock.pass(60)
        await desk.tick(facts)
        XCTAssertEqual(runs().map(\.why), ["timeout"])
        XCTAssertEqual(runs().first?.session, "claude abc")
        XCTAssertEqual(window.ends.map(\.holder), ["claude abc"])
        XCTAssertEqual(window.ends.map(\.idle), [false], "a timeout cuts the turn off")
    }

    /// A Codex turn past its limit with no window waits for the window,
    /// which alone stops it (review round 1).
    func testACodexTurnPastItsLimitWaitsForTheWindow() async throws {
        let begun = start.addingTimeInterval(-60)
        let desk = try await makeTask([
            "status: open", "rule: every 1h", "runner: agent", "agent: codex", "limit: 1m",
            "next: \(stamp(start.addingTimeInterval(3600)))", "runs: 1",
            "run: 1-1 schedule \(stamp(begun)) \(stamp(begun)) agent \(stamp(begun))",
            "session: codex abc",
        ])
        let closed = PeriodicTickFacts(windowOpen: false) { _ in (true, true, nil) }
        for _ in 0..<3 {
            await desk.tick(closed)
            clock.pass(60)
        }
        XCTAssertTrue(runs().isEmpty, "the run waits for the window")
        XCTAssertNotNil(header().periodicRun)
        XCTAssertTrue(window.ends.isEmpty)
        await desk.tick(PeriodicTickFacts(windowOpen: true) { _ in (true, true, nil) })
        XCTAssertEqual(runs().map(\.why), ["timeout"])
        XCTAssertEqual(window.ends.map(\.holder), ["codex abc"])
        // Nothing stops a Codex turn: the feed says so (review round 2).
        XCTAssertTrue(header().entries.last?.text.contains(PeriodicDesk.codexGoesOn) == true)
    }

    func testASessionThatEndsItsRunWritesItsLine() async throws {
        let begun = start.addingTimeInterval(-60)
        let desk = try await makeTask([
            "status: open", "rule: every 1h", "runner: agent", "agent: claude",
            "runs: 1", "run: 1-1 schedule \(stamp(begun)) \(stamp(begun)) agent \(stamp(begun))",
            "session: claude abc",
        ])
        let end = PeriodicEnd(outcome: .nothing, report: "тихо", session: "claude abc", at: start)
        let done = try await desk.sessionFinished(project: project, number: 1, run: "1-1", end: end, state: nil)
        XCTAssertTrue(done)
        XCTAssertEqual(runs().map(\.outcome), [.nothing])
        // «Nothing»: the window ends the session once its turn is over.
        XCTAssertEqual(window.ends.map(\.holder), ["claude abc"])
        XCTAssertEqual(window.ends.map(\.idle), [true])
        XCTAssertNil(header().periodicRun)
        XCTAssertNil(header().session)
        do {
            _ = try await desk.sessionFinished(project: project, number: 1, run: "1-1", end: end, state: nil)
            XCTFail("a run ended twice")
        } catch let refusal as TrackerRefusal {
            XCTAssertEqual(refusal, .periodicNotRunning(1))
        }
    }

    func testAFindingLeavesTheSessionForTheOwner() async throws {
        let begun = start.addingTimeInterval(-60)
        let desk = try await makeTask([
            "status: open", "rule: every 1h", "runner: agent", "agent: claude",
            "runs: 1", "run: 1-1 schedule \(stamp(begun)) \(stamp(begun)) agent \(stamp(begun))",
            "session: claude abc",
        ])
        let end = PeriodicEnd(outcome: .found, report: "письмо", session: "claude abc", at: start)
        _ = try await desk.sessionFinished(project: project, number: 1, run: "1-1", end: end, state: nil)
        XCTAssertEqual(runs().map(\.outcome), [.found])
        XCTAssertTrue(window.ends.isEmpty)
    }

    func testTheSummaryDoesNotGrowWithTheFailures() async throws {
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(-30)))
        var history = ""
        for index in 1...40 {
            let line = PeriodicRunLine(
                id: "1-\(index)", started: "s", ended: "e", by: .schedule,
                outcome: index == 7 ? .found : .failed, report: "r\(index)", why: "exit 1")
            history = PeriodicFormat.appending(line, to: history)
        }
        try history.write(toFile: tracker + "/1-mail/runs.jsonl", atomically: false, encoding: .utf8)
        await desk.refresh(project: project)
        let summary = await desk.summary
        XCTAssertEqual(summary.count, 1)
        XCTAssertEqual(summary.first?.unannounced?.id, "1-7", "a found outranks every failure")
        XCTAssertEqual(summary.first?.unannouncedOthers, 39)
        XCTAssertEqual(summary.first?.last?.id, "1-40")
        let encoded = try JSONEncoder().encode(summary)
        XCTAssertLessThan(encoded.count, 1000)
        let changed = await desk.changedSummary()
        XCTAssertNotNil(changed)
        let same = await desk.changedSummary()
        XCTAssertNil(same)
    }

    func testAClosedTaskStopsItsCommandAndGoesIntoTheArchive() async throws {
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(-30)))
        await desk.tick(PeriodicTickFacts(windowOpen: false))
        _ = try await trackerDesk.apply(.periodic(number: 1, change: .close(.done)))
        await desk.refresh(project: project)
        clock.pass(60)
        await desk.tick(PeriodicTickFacts(windowOpen: false))
        XCTAssertEqual(commands.killed, [5001])
        let index = await trackerDesk.index()
        XCTAssertNil(index.item(1))
        XCTAssertEqual(index.archive?.row(1)?.status, .done)
        let summary = await desk.summary
        XCTAssertTrue(summary.isEmpty)
    }
}

/// The summary the window reads (task 84): the window's case reads the same
/// file, so a key renamed on either side fails one of them.
final class PeriodicSummaryFixtureTests: XCTestCase {
    func testTheSummaryIsWrittenAsTheFixtureSays() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("protocol/fixtures/periodic-summaries.json")
        let data = try Data(contentsOf: url)
        let read = try JSONDecoder().decode([PeriodicSummary].self, from: data)
        XCTAssertEqual(read.count, 2)
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let written = try JSONSerialization.jsonObject(with: try encoder.encode(read)) as? NSArray
        let fixture = try JSONSerialization.jsonObject(with: data) as? NSArray
        XCTAssertEqual(written, fixture)
    }
}

// MARK: - While the owner is away (task 152)

extension PeriodicDeskTests {
    private func awayTask(next: Date) -> [String] {
        ["status: open", "rule: every 30m", "runner: command", "command: tool/mail.sh",
         "next: \(stamp(next))", "limit: 10m", "runs: 0", "when: away"]
    }

    func testAShutGateInterruptsTheAwayRunAndItEndsQuietlyWithTheNextWaiting() async throws {
        let due = start.addingTimeInterval(-30)
        let desk = try await makeTask(awayTask(next: due))
        await desk.gate(nil, mayHold: true, facts: PeriodicTickFacts(windowOpen: false))
        await desk.tick(PeriodicTickFacts(windowOpen: false))
        XCTAssertEqual(commands.orders.map(\.id), ["1-1"])
        XCTAssertEqual(commands.orders.first?.idle, true, "a run for while away asks for the idle class")
        let wants = await desk.gate(.ownerHere, mayHold: true, facts: PeriodicTickFacts(windowOpen: false))
        XCTAssertTrue(wants)
        XCTAssertEqual(commands.killed, [5001])
        // Shut again: no second stop.
        await desk.gate(.ownerHere, mayHold: true, facts: PeriodicTickFacts(windowOpen: false))
        XCTAssertEqual(commands.killed, [5001])
        commands.end("1-1", PeriodicCommandResult(outcome: .failed, report: "", why: "signal 15", log: "1-1"))
        await eventually { !self.runs().isEmpty }
        let line = try XCTUnwrap(runs().last)
        XCTAssertEqual(line.outcome, .nothing, "not failed exit 143")
        XCTAssertEqual(line.why, "owner back")
        XCTAssertEqual(line.interrupted, 1)
        await eventually { self.header().periodicRun?.id == "1-2" }
        XCTAssertEqual(header().periodicRun?.phase, .away)
        XCTAssertEqual(header().periodicRun?.due.timeIntervalSince1970 ?? 0, due.timeIntervalSince1970, accuracy: 1)
        XCTAssertFalse(header().entries.contains { $0.text.contains("run 1-1") }, "no feed")
    }

    func testDueWhileTheOwnerIsHereWaitsAndTheGateOpeningStartsItAtOnce() async throws {
        let desk = try await makeTask(awayTask(next: start.addingTimeInterval(-30)))
        await desk.tick(PeriodicTickFacts(windowOpen: false))
        XCTAssertTrue(commands.orders.isEmpty)
        XCTAssertEqual(header().periodicRun?.phase, .away)
        XCTAssertNil(header().periodicNext)
        let wants = await desk.gate(.ownerHere, mayHold: true, facts: PeriodicTickFacts(windowOpen: false))
        XCTAssertTrue(wants, "a run waiting for the owner to go keeps the Mac from idle sleep")
        let onBattery = await desk.gate(.ownerHere, mayHold: false, facts: PeriodicTickFacts(windowOpen: false))
        XCTAssertFalse(onBattery)
        await desk.gate(nil, mayHold: true, facts: PeriodicTickFacts(windowOpen: false))
        XCTAssertEqual(commands.orders.map(\.id), ["1-1"], "not a minute later")
        XCTAssertEqual(header().periodicRun?.phase, .command)
    }

    func testRunNowGoesForAWaitingRunWithoutTheIdleClass() async throws {
        let desk = try await makeTask(awayTask(next: start.addingTimeInterval(-30)))
        await desk.tick(PeriodicTickFacts(windowOpen: false))
        let started = await desk.startNow(project: project, number: 1, by: .owner, windowOpen: false)
        XCTAssertTrue(started)
        XCTAssertEqual(commands.orders.map(\.id), ["1-1"])
        XCTAssertEqual(commands.orders.first?.idle, false)
        await desk.gate(.ownerHere, mayHold: true, facts: PeriodicTickFacts(windowOpen: false))
        XCTAssertTrue(commands.killed.isEmpty, "the owner's word is not interrupted")
    }

    func testWorkingTimeDoesNotGrowWhileARequestWaitsForAPlace() async throws {
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(-30)))
        let waiting = PeriodicTickFacts(windowOpen: false, waitsForPlace: { _ in true })
        await desk.tick(waiting)
        for _ in 0..<15 {
            clock.pass(60)
            await desk.tick(waiting)
        }
        XCTAssertTrue(commands.killed.isEmpty, "fifteen minutes in the queue are no timeout")
        clock.sleep(3600)
        clock.pass(60)
        await desk.tick(PeriodicTickFacts(windowOpen: false))
        XCTAssertTrue(commands.killed.isEmpty, "an hour asleep is no work")
        for _ in 0..<10 {
            clock.pass(60)
            await desk.tick(PeriodicTickFacts(windowOpen: false))
        }
        XCTAssertEqual(commands.killed, [5001])
        XCTAssertEqual(runs().map(\.why), ["timeout"])
    }

    func testTheRunOwningACallerIsFoundAmongItsAncestors() async throws {
        let desk = try await makeTask(awayTask(next: start.addingTimeInterval(-30)))
        await desk.gate(nil, mayHold: true, facts: PeriodicTickFacts(windowOpen: false))
        await desk.tick(PeriodicTickFacts(windowOpen: false))
        let root = ProcessIdentity(pid: 5001, startTime: 1, uid: 501)
        let other = ProcessIdentity(pid: 77, startTime: 1, uid: 501)
        let owner = await desk.runOwning(ancestry: [other, root])
        XCTAssertEqual(owner, PeriodicRunOwner(
            project: project, number: 1, title: "Почта", run: "1-1", by: .schedule, whenAway: true))
        XCTAssertEqual(owner?.isAway, true)
        let none = await desk.runOwning(ancestry: [other])
        XCTAssertNil(none)
    }

    /// A command's first request on the load desk comes while its run is
    /// still being written (review of task 152, finding 3): the desk knows
    /// the run and how it began from its start, not from the header.
    func testARequestWhileTheRunIsWrittenIsTheRunsAsItBegan() async throws {
        let desk = try await makeTask(awayTask(next: start.addingTimeInterval(-30)))
        let asked = RunBox<PeriodicRunOwner?>()
        let done = RunBox<Task<Void, Never>?>()
        commands.onStart = { started in
            let identity = started.identity!
            done.set(Task { asked.set(await desk.runOwning(ancestry: [identity])) })
        }
        await desk.gate(nil, mayHold: true, facts: PeriodicTickFacts(windowOpen: false))
        await desk.tick(PeriodicTickFacts(windowOpen: false))
        await done.get()??.value
        XCTAssertEqual(asked.get() ?? nil, PeriodicRunOwner(
            project: project, number: 1, title: "Почта", run: "1-1", by: .schedule, whenAway: true))
    }

    func testAWaitingRunIsNoRunGoingForTheGuards() {
        let doc = TrackerFormat.parse("""
            ---
            status: open
            runner: command
            when: away
            run: 1-1 schedule 2026-12-14T14:00:00+05:00 2026-12-14T14:00:40+05:00 away 2026-12-14T14:00:40+05:00
            ---
            """)
        let periodic = TrackerItemPeriodic(doc)
        XCTAssertEqual(periodic?.isRunning, false)
        XCTAssertEqual(periodic?.when, .away)
        XCTAssertNotNil(periodic?.due)
        var going = doc
        going.set("run", "1-1 schedule 2026-12-14T14:00:00+05:00 2026-12-14T14:00:40+05:00 command 2026-12-14T14:00:40+05:00")
        XCTAssertEqual(TrackerItemPeriodic(going)?.isRunning, true)
        XCTAssertNil(TrackerItemPeriodic(going)?.due)
    }
}

/// A value one task sets and another reads.
private final class RunBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value?
    func set(_ new: Value) { lock.withLock { value = new } }
    func get() -> Value? { lock.withLock { value } }
}
