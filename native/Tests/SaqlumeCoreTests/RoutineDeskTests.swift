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

/// The helper's schedule of periodic tasks (task 84, step 8 of the plan):
/// a tick through `RoutineDesk` with a stand-in clock, commands and window,
/// written through a real `TrackerDesk`.
final class RoutineDeskTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.saqlume/tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let start = ISO8601DateFormatter().date(from: "2026-12-13T10:00:00Z")!
    private var clock: Clock!
    private var commands: Commands!
    private var window: Window!
    private var prints: RoutinePrints!
    private var trackerDesk: TrackerDesk!

    override func setUpWithError() throws {
        try super.setUpWithError()
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        project = testTemporaryRoot + "/pd-" + String(UUID().uuidString.prefix(8).lowercased())
        try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
        clock = Clock(wall: start, monotonic: 1000)
        commands = Commands()
        window = Window()
        prints = RoutinePrints(url: nil)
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

    final class Commands: RoutineCommandPort, @unchecked Sendable {
        private let lock = NSLock()
        private(set) var orders: [RoutineCommandOrder] = []
        private(set) var killed: [pid_t] = []
        private var ends: [String: @Sendable (RoutineCommandResult) -> Void] = [:]
        var alive: Set<pid_t> = []
        var refuse = false
        /// A command that ends as it starts.
        var endAtOnce: RoutineCommandResult?
        /// Told of each start once the process is up, before the desk knows of
        /// it: what its first child asks then.
        var onStart: (@Sendable (RoutineCommandStart) -> Void)?

        func start(
            _ order: RoutineCommandOrder, ended: @escaping @Sendable (RoutineCommandResult) -> Void
        ) -> RoutineCommandStart? {
            let started: RoutineCommandStart? = lock.withLock {
                guard !refuse else { return nil }
                orders.append(order)
                if let endAtOnce {
                    ended(endAtOnce)
                } else {
                    ends[order.id] = ended
                }
                let pid = pid_t(5000 + orders.count)
                return RoutineCommandStart(
                    pid: pid, identity: ProcessIdentity(pid: pid, startTime: 1, uid: 501), log: "/dev/null")
            }
            if let started, let onStart = lock.withLock({ self.onStart }) { onStart(started) }
            return started
        }

        /// The runs on disk and how each is found (task 357).
        var folders: [RoutineRunOrder] = []
        var found: [String: RoutineAdoption] = [:]
        /// Whether a run can be lowered: false is a Linux run outside its
        /// own scope (task 397).
        var lowers = true
        func canLower(_ identity: ProcessIdentity) -> Bool { lock.withLock { lowers } }
        private(set) var memories: [String: RoutineRunMemory] = [:]
        private(set) var forgotten: [String] = []

        func kept() -> [RoutineRunOrder] { lock.withLock { folders } }
        func adopt(
            _ order: RoutineRunOrder, ended: @escaping @Sendable (RoutineCommandResult) -> Void
        ) -> RoutineAdoption {
            lock.withLock {
                ends[order.id] = ended
                return found[order.id]!
            }
        }
        func going(_ order: RoutineRunOrder) -> RoutineRunStarted? {
            lock.withLock {
                guard case let .going(start, _)? = found[order.id] else { return nil }
                return RoutineRunStarted(pid: start.pid, identity: start.identity)
            }
        }
        func isBusy(project: String, owner: String) -> Bool {
            kept().contains { $0.folderOwner == owner && going($0) != nil }
        }
        func remember(_ memory: RoutineRunMemory, project: String, owner: String, id: String) {
            lock.withLock { memories[id] = memory }
        }
        func forget(project: String, owner: String, id: String) {
            lock.withLock {
                forgotten.append(id)
                folders.removeAll { $0.id == id }
            }
        }

        func stop(_ identity: ProcessIdentity, grace: TimeInterval) -> Set<ProcessIdentity> {
            lock.withLock { killed.append(identity.pid) }
            return [identity, ProcessIdentity(pid: identity.pid + 1000, startTime: 1, uid: 501)]
        }
        func running(_ identity: ProcessIdentity) -> Bool { lock.withLock { alive.contains(identity.pid) } }
        private var said: [String] = []
        var notes: [String] { lock.withLock { said } }
        func note(_ line: String, log: String) { lock.withLock { said.append(line) } }

        /// Ends run [id] as its runner's thread would.
        func end(_ id: String, _ result: RoutineCommandResult) {
            let ended = lock.withLock { ends.removeValue(forKey: id) }
            ended?(result)
        }
    }

    final class Window: @unchecked Sendable {
        private let lock = NSLock()
        var open = false
        /// What the window answers a launch with.
        var refusal: RoutineWhy?
        /// Whether a session ended has its turn stopped.
        var stops = true
        private(set) var launches: [RoutineLaunch] = []
        private(set) var ends: [RoutineSessionEnd] = []
        /// Whether the words for a session go into its console.
        var says = true
        private(set) var said: [RoutineSay] = []
        var port: RoutineWindowPort {
            RoutineWindowPort(
                isOpen: { self.lock.withLock { self.open } },
                launch: { order in
                    self.lock.withLock {
                        self.launches.append(order)
                        return self.refusal
                    }
                },
                end: { order in
                    self.lock.withLock {
                        self.ends.append(order)
                        return self.stops
                    }
                },
                say: { order in
                    self.lock.withLock {
                        self.said.append(order)
                        return self.says
                    }
                })
        }
    }

    // MARK: - The world

    private func stamp(_ date: Date) -> String { RoutineFormat.stamp(date, zone: zone) }

    /// Routine `@mail` in a tracker, its header lines [lines] after the
    /// title; its print saved unless [printed] is false; in a `.saqlume` with
    /// no tracker unless [tracked]; [hooks], the tracker's.
    private func makeTask(
        _ lines: [String], printed: Bool = true, tracked: Bool = true, hooks: TrackerDesk.Hooks? = nil,
        events: URL? = nil
    ) async throws -> RoutineDesk {
        let clock = self.clock!
        let made = TrackerDesk(project: project, clock: { clock.wall }, zone: zone)
        if let hooks { await made.setHooks(hooks) }
        if tracked { _ = try await made.apply(.create) }
        let header = (["---", "title: Почта", "order: 4096"] + lines + ["---", "Проверить почту.", ""])
            .joined(separator: "\n")
        try fm.createDirectory(atPath: tracker.parentPath + "/routines/mail", withIntermediateDirectories: true)
        try header.write(toFile: tracker.parentPath + "/routines/mail/routine.md", atomically: false, encoding: .utf8)
        try "".write(toFile: tracker.parentPath + "/routines/mail/runs.jsonl", atomically: false, encoding: .utf8)
        await made.rescan()
        await made.ready()
        trackerDesk = made
        if printed {
            prints.set(project: project, routineKey: .of("mail"), print: RoutineSettings.print(runner: .command, command: "tool/mail.sh", script: nil, place: nil))
        }
        let desk = RoutineDesk(
            trackers: { _ in made }, commands: commands, window: window.port, prints: prints, eventsURL: events,
            clock: { clock.wall }, monotonic: { clock.monotonic }, zone: { [zone] in zone })
        await desk.refresh(project: project)
        return desk
    }

    private func commandTask(next: Date, extra: [String] = []) -> [String] {
        ["status: open", "rule: every 30m", "runner: command", "command: tool/mail.sh",
         "next: \(stamp(next))", "limit: 10m", "runs: 0"] + extra
    }

    private func header() -> TrackerDocument {
        TrackerFormat.parse((try? String(contentsOfFile: tracker.parentPath + "/routines/mail/routine.md", encoding: .utf8)) ?? "")
    }

    private func runs() -> [RoutineRunLine] {
        RoutineFormat.runs(in: (try? String(contentsOfFile: tracker.parentPath + "/routines/mail/runs.jsonl", encoding: .utf8)) ?? "")
    }

    /// File [name] of the task as its closing left it: the archive takes the
    /// folder away in the commit after.
    private func archived(_ name: String) -> String {
        let path = "routines/mail/" + name
        let found = TrackerHistory.run(
            ["log", "-1", "--format=%H", "--diff-filter=AM", "--", path], root: tracker).output
        let commit = String(decoding: found, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return TrackerHistory.show(tracker, revision: commit, path: path).map { String(decoding: $0, as: UTF8.self) } ?? ""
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

    /// Waits for a run's end to be written whole: its line of the history
    /// goes before the header and the feed.
    private func runWritten() async {
        await eventually { !self.runs().isEmpty && self.header().routineRun == nil }
    }

    // MARK: - Cases

    /// A Claude turn's end as the book reads it: an API error ends the run,
    /// the account's limit apart; an interrupt, whoever cut the turn, leaves
    /// it waiting as it did (task 189).
    func testOnlyAnAPIErrorIsATurnFailureOfTheRun() {
        XCTAssertEqual(RoutineDesk.turnFailure("rate_limit"), .limit)
        for kind in [
            "authentication_failed", "oauth_org_not_allowed", "verification_required", "cloud_credential_error",
            "account_on_hold",
        ] {
            XCTAssertEqual(RoutineDesk.turnFailure(kind), .login, kind)
        }
        XCTAssertEqual(RoutineDesk.turnFailure("server_error"), .failed)
        XCTAssertEqual(RoutineDesk.turnFailure("a_kind_of_tomorrow"), .failed)
        for kind in ["interrupt.permission_denied", "interrupt.other", "interrupt.session"] {
            XCTAssertNil(RoutineDesk.turnFailure(kind), kind)
        }
    }

    func testADueCommandRunsAndEndsInOneCommit() async throws {
        try await runADueCommand(tracked: true)
    }

    /// The same where the project has routines and no tracker (task 616).
    func testADueCommandRunsWithoutATracker() async throws {
        try await runADueCommand(tracked: false)
        XCTAssertFalse(fm.fileExists(atPath: tracker))
    }

    private func runADueCommand(tracked: Bool) async throws {
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(-30)), tracked: tracked)
        let ticked = await desk.tick(RoutineTickFacts(windowOpen: false))
        XCTAssertTrue(ticked)
        XCTAssertEqual(commands.orders.map(\.id), ["mail-1"])
        XCTAssertEqual(commands.orders.first?.command, "tool/mail.sh")
        XCTAssertEqual(commands.orders.first?.project, project)
        var doc = header()
        XCTAssertEqual(doc.routineRun?.id, "mail-1")
        XCTAssertEqual(doc.routineRun?.by, .schedule)
        XCTAssertNil(doc.routineRunProcess, "the begin is written before there is one (task 383)")
        XCTAssertEqual(doc.routineRuns, 1)

        // Not its minute yet: nothing more.
        clock.pass(30)
        let again = await desk.tick(RoutineTickFacts(windowOpen: false))
        XCTAssertFalse(again)

        let before = commits()
        commands.end("mail-1", RoutineCommandResult(outcome: .found, report: "2 письма", state: Data(#"{"n":2}"#.utf8), log: "mail-1"))
        await eventually { self.commits() > before }
        doc = header()
        XCTAssertNil(doc.routineRun)
        XCTAssertNil(doc.routineRunProcess)
        XCTAssertEqual(doc.routineNext, start.addingTimeInterval(30 + 1800))
        XCTAssertEqual(runs().map(\.outcome), [.found])
        XCTAssertEqual(runs().first?.report, "2 письма")
        XCTAssertEqual(runs().first?.log, "mail-1")
        XCTAssertEqual(doc.entries.last?.text, "run mail-1 found: 2 письма\n")
        XCTAssertEqual(try? String(contentsOfFile: tracker.parentPath + "/routines/mail/state.json", encoding: .utf8), #"{"n":2}"#)
        XCTAssertEqual(commits(), before + 1, "the end is one commit of the tracker")
    }

    /// A command of `command_then_agent` that found something leaves its
    /// memory to the session it hands the run to (review round 1).
    func testACommandThatHandsOverKeepsItsMemory() async throws {
        let lines = ["status: open", "rule: every 30m", "runner: command_then_agent", "command: tool/mail.sh",
                     "agent: claude", "next: \(stamp(start.addingTimeInterval(-30)))", "limit: 10m", "runs: 0"]
        let desk = try await makeTask(lines, printed: false)
        prints.set(
            project: project, routineKey: .of("mail"),
            print: RoutineSettings.print(runner: .commandThenAgent, command: "tool/mail.sh", script: nil, place: nil))
        window.open = true
        _ = await desk.tick(RoutineTickFacts(windowOpen: true))
        XCTAssertEqual(commands.orders.map(\.id), ["mail-1"])
        let before = commits()
        commands.end("mail-1", RoutineCommandResult(
            outcome: .found, report: "2 письма", state: Data(#"{"seen":2}"#.utf8), log: "mail-1"))
        await eventually { self.commits() > before }
        XCTAssertEqual(header().routineRunReport?.report, "2 письма")
        XCTAssertEqual(
            try? String(contentsOfFile: tracker.parentPath + "/routines/mail/state.json", encoding: .utf8), #"{"seen":2}"#,
            "what the command saw is not found again")
    }

    /// A command that ends before its run is written ends that run, and
    /// not as a helper gone (review round 1).
    func testACommandEndingAsItStartsEndsTheRun() async throws {
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(-30)))
        commands.endAtOnce = RoutineCommandResult(
            outcome: .found, report: "2 письма", state: Data(#"{"n":2}"#.utf8), log: "mail-1")
        _ = await desk.tick(RoutineTickFacts(windowOpen: false))
        await runWritten()
        XCTAssertNil(header().routineRun)
        XCTAssertEqual(runs().map(\.outcome), [.found])
        XCTAssertEqual(runs().first?.report, "2 письма")
        XCTAssertEqual(try? String(contentsOfFile: tracker.parentPath + "/routines/mail/state.json", encoding: .utf8), #"{"n":2}"#)
    }

    /// A session that fails after its command handed the run over keeps
    /// the command's report and log in the run's line (review round 2).
    func testASessionFailingAfterAHandOverKeepsTheCommandsReport() async throws {
        let lines = ["status: open", "rule: every 30m", "runner: command_then_agent", "command: tool/mail.sh",
                     "agent: claude", "next: \(stamp(start.addingTimeInterval(-30)))", "limit: 10m", "runs: 0"]
        let desk = try await makeTask(lines, printed: false)
        prints.set(
            project: project, routineKey: .of("mail"),
            print: RoutineSettings.print(runner: .commandThenAgent, command: "tool/mail.sh", script: nil, place: nil))
        window.open = true
        window.refusal = .sessionNotStarted
        _ = await desk.tick(RoutineTickFacts(windowOpen: true))
        commands.end("mail-1", RoutineCommandResult(
            outcome: .found, report: "2 письма", state: Data(#"{"seen":2}"#.utf8), log: "mail-1"))
        await runWritten()
        XCTAssertEqual(runs().map(\.outcome), [.failed])
        XCTAssertEqual(runs().first?.report, "2 письма", "what the command found is not lost")
        XCTAssertEqual(runs().first?.log, "mail-1")
        XCTAssertTrue(header().entries.last?.text.contains("2 письма") == true)
    }

    func testATaskWithNoNextIsArmedByItsRule() async throws {
        var lines = commandTask(next: start)
        lines.removeAll { $0.hasPrefix("next:") }
        let desk = try await makeTask(lines)
        await desk.tick(RoutineTickFacts(windowOpen: false))
        XCTAssertEqual(header().routineNext, start.addingTimeInterval(1800))
        XCTAssertTrue(commands.orders.isEmpty)
    }

    /// A time of day that comes between the save and the first tick is this
    /// run's, not the next day's or month's (task 335, review round 1). 10:00
    /// UTC is 15:00 in the zone, the last day of a month that lacks the 31st.
    func testATimeThatComesBeforeTheFirstTickIsNotPassedOver() async throws {
        let due = ISO8601DateFormatter().date(from: "2027-02-28T10:00:00Z")!
        let monthly = RoutineSettings(
            rule: "at 15:00 monthly 31", zone: zone.identifier, runner: .command, command: "tool/mail.sh", limit: 600)
        let edit = RoutineEditProposal(
            reason: "once a month is enough", verdict: "No defect", recommend: .accept, recommendReason: "less noise",
            base: nil, title: nil, text: nil, settings: ["rule": monthly.rule, "zone": monthly.zone], script: nil)
        let saves: [(String, (TrackerDesk) async throws -> Void)] = [
            ("settings", { _ = try await $0.apply(.routine(key: .of("mail"), change: .settings(monthly))) }),
            ("an edit accepted", { desk in
                _ = try await desk.apply(.agentProposeEdit(
                    key: .of("mail"), by: TrackerAgent(holder: "claude A", author: "session app"), proposal: edit))
                let base = try XCTUnwrap(RoutineEdits.edits(in: self.header()).first).base
                _ = try await desk.apply(.decideEdit(key: .of("mail"), edit: 1, decision: .accept, base: base))
            }),
            ("back from the archive", { desk in
                _ = try await desk.apply(.routine(key: .of("mail"), change: .settings(monthly)))
                _ = try await desk.apply(.routine(key: .of("mail"), change: .close(.done)))
                _ = try await desk.apply(.reopenRoutine(key: .of("mail")))
            }),
            ("a new task", { desk in
                _ = try await desk.apply(.routine(key: .of("mail"), change: .pause))
                _ = try await desk.apply(.addRoutine(key: "bill", title: "Bill", body: nil, settings: monthly))
            }),
        ]
        var begun: [String: [String]] = [:]
        for (index, (name, save)) in saves.enumerated() {
            if index > 0 { try fm.removeItem(atPath: tracker) }
            commands = Commands()
            clock = Clock(wall: due.addingTimeInterval(-30), monotonic: 1000)
            let desk = try await makeTask(commandTask(next: due.addingTimeInterval(86_400)))
            prints.set(
                project: project, routineKey: .of("bill"),
                print: RoutineSettings.print(runner: .command, command: "tool/mail.sh", script: nil, place: nil))
            try await save(trackerDesk)
            await desk.refresh(project: project)
            clock.pass(40)
            await desk.tick(RoutineTickFacts(windowOpen: false))
            begun[name] = commands.orders.map(\.id)
        }
        XCTAssertEqual(begun, [
            "settings": ["mail-1"], "an edit accepted": ["mail-1"], "back from the archive": ["mail-1"], "a new task": ["bill-1"],
        ])
    }

    func testASleepSeenByTheTickIsAMissedRunAsleep() async throws {
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(600)))
        await desk.tick(RoutineTickFacts(windowOpen: false))
        XCTAssertTrue(commands.orders.isEmpty)
        clock.pass(60)
        clock.sleep(3 * 3600)
        await desk.tick(RoutineTickFacts(windowOpen: false))
        XCTAssertEqual(runs().map(\.outcome), [.missed])
        XCTAssertEqual(runs().first?.why, "asleep")
        XCTAssertEqual(runs().first?.id, "mail-1")
        XCTAssertEqual(header().routineRun?.by, .catchUp)
        XCTAssertEqual(header().routineRun?.id, "mail-2")
        XCTAssertEqual(commands.orders.map(\.id), ["mail-2"])
    }

    func testAHelperStartedAfterTheDueIsAMissedRunHelperDown() async throws {
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(-3600)))
        await desk.tick(RoutineTickFacts(windowOpen: false))
        XCTAssertEqual(runs().first?.why, "helper down")
        XCTAssertEqual(header().routineRun?.by, .catchUp)
    }

    func testARestartStopsTheCommandAHelperBeforeStarted() async throws {
        let begun = start.addingTimeInterval(-120)
        commands.alive = [4242]
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(1800), extra: [
            "run: mail-4 schedule \(stamp(begun)) \(stamp(begun)) command \(stamp(begun))",
            "run_process: 4242 7 501", "runs: 4",
        ]))
        let told = RunBox<Set<ProcessIdentity>>()
        await desk.setTreesStopped { told.set($0) }
        await desk.tick(RoutineTickFacts(windowOpen: false))
        XCTAssertEqual(commands.killed, [4242])
        XCTAssertEqual(told.get()?.map(\.pid).sorted(), [4242, 5242], "the load desk hears whose requests stand no more")
        XCTAssertEqual(runs().map(\.why), ["helper restarted"])
        XCTAssertNil(header().routineRun)
        XCTAssertTrue(commands.orders.isEmpty)
    }

    // MARK: - Runs of the helper before (task 357)

    /// Routine `@mail` with its run [run] in its command, as the helper
    /// before left it, and the run's folder: of version 1, by number, when
    /// [former] (a helper before task 426).
    private func leftRun(
        found: RoutineAdoption, limit: String = "10m", begun: TimeInterval = -120, run: String = "mail-4",
        former: Bool = false
    ) async throws -> (RoutineDesk, RunKey) {
        let begun = start.addingTimeInterval(begun)
        commands.folders = [former ? formerFolder(run, number: 84) : folder(run)]
        commands.found = [run: found]
        let desk = try await makeTask([
            "status: open", "rule: every 30m", "runner: command", "command: tool/mail.sh",
            "next: \(stamp(start.addingTimeInterval(1800)))", "limit: \(limit)",
            "run: \(run) schedule \(stamp(begun)) \(stamp(begun)) command \(stamp(begun))",
            "run_process: 4242 7 501", "runs: 4",
        ])
        return (desk, RunKey(project: project, run: run))
    }

    private func folder(_ id: String) -> RoutineRunOrder {
        RoutineRunOrder(
            project: project, owner: .routine(.of("mail")), title: "Почта", id: id, shell: "/bin/sh",
            command: "tool/mail.sh", log: "/dev/null", boot: nil)
    }

    /// A run's order as a helper before task 426 wrote it: version 1, its
    /// routine's number.
    private func formerFolder(_ id: String, number: Int) -> RoutineRunOrder {
        RoutineRunOrder(
            project: project, number: number, title: "Почта", id: id, shell: "/bin/sh", command: "tool/mail.sh",
            log: "/dev/null", boot: nil)
    }

    private static let left = ProcessIdentity(pid: 4242, startTime: 7, uid: 501)
    private static let leftStart = RoutineCommandStart(pid: 4242, identity: left, log: "/dev/null")

    private func memory(_ change: (inout RoutineRunMemory) -> Void = { _ in }) -> RoutineRunMemory {
        var memory = RoutineRunMemory(
            by: .schedule, whenAway: false, say: AwayRunSay(), plan: AwayPlan(), pausedAt: nil, saidBy: nil,
            stoodAt: nil, cannotStand: false, stopping: false, interrupting: nil, begun: false, worked: 0,
            workedTo: 1000, counting: true)
        change(&memory)
        return memory
    }

    func testARunThatGoesIsTakenUpAndEndsAsItsOwn() async throws {
        let (desk, key) = try await leftRun(found: .going(Self.leftStart, memory()))
        await desk.adopt()
        let going = await desk.goingRuns
        XCTAssertEqual(going, [key])
        XCTAssertEqual(commands.notes, [RoutineDesk.tookOver])
        let owner = await desk.runOwning(ancestry: [Self.left])
        XCTAssertEqual(owner?.run, "mail-4", "the wrappers inside find their run")
        await desk.tick(RoutineTickFacts(windowOpen: false))
        XCTAssertTrue(commands.killed.isEmpty)
        XCTAssertEqual(header().routineRun?.id, "mail-4")
        XCTAssertEqual(commands.notes.count, 1, "taken up once")

        let before = commits()
        commands.end("mail-4", RoutineCommandResult(outcome: .found, report: "2 письма", log: "mail-4"))
        await eventually { self.commits() > before }
        await eventually { !self.commands.forgotten.isEmpty }
        XCTAssertEqual(runs().map(\.outcome), [.found])
        XCTAssertEqual(commands.forgotten, ["mail-4"])
    }

    /// A run a helper before task 426 left, its order by the routine's
    /// number, is taken up by the run its routine's header holds (Т23), not
    /// ended as nobody's.
    func testARunOfAHelperBeforeRoutinesWentApartIsTakenUp() async throws {
        let (desk, key) = try await leftRun(found: .going(Self.leftStart, memory()), run: "84-4", former: true)
        await desk.adopt()
        let going = await desk.goingRuns
        XCTAssertEqual(going, [key])
        XCTAssertTrue(commands.killed.isEmpty, "not dismissed")
        XCTAssertEqual(commands.notes, [RoutineDesk.tookOver])
        let before = commits()
        commands.end("84-4", RoutineCommandResult(outcome: .nothing, report: "тихо", log: "84-4"))
        await eventually { self.commits() > before }
        XCTAssertEqual(runs().map(\.outcome), [.nothing])
        XCTAssertNil(header().routineRun)
    }

    /// An order of version 1 no routine's header holds is nobody's: it is
    /// stopped and forgotten.
    func testARunOfAHelperBeforeThatNoRoutineHoldsIsDismissed() async throws {
        let (desk, _) = try await leftRun(found: .going(Self.leftStart, memory()))
        commands.folders = [formerFolder("85-2", number: 85)]
        commands.found["85-2"] = .ended(RoutineCommandResult(outcome: .nothing, report: "", log: "85-2"), nil)
        await desk.adopt()
        let going = await desk.goingRuns
        XCTAssertEqual(going, [])
        XCTAssertEqual(commands.forgotten, ["85-2"])
    }

    /// Its tracker's routines not moved apart yet (the move failed as the
    /// helper started): an order of version 1 no header holds waits, its
    /// command neither stopped nor forgotten, where it is nobody's once
    /// they moved (task 426, «Когда»).
    func testARunOfVersion1WaitsForTheMoveApart() async throws {
        let (desk, _) = try await leftRun(found: .going(Self.leftStart, memory()))
        commands.folders = [formerFolder("85-2", number: 85)]
        commands.found["85-2"] = .ended(RoutineCommandResult(outcome: .nothing, report: "", log: "85-2"), nil)
        await desk.setAwaitingMove([project])
        await desk.adopt()
        XCTAssertEqual(commands.forgotten, [], "it waits for the move")

        await desk.setAwaitingMove([])
        await desk.adopt()
        XCTAssertEqual(commands.forgotten, ["85-2"])
    }

    /// The limit counts what was worked under both helpers, the time between
    /// them included.
    func testTheLimitGoesOnFromWhereItWas() async throws {
        let (desk, _) = try await leftRun(found: .going(Self.leftStart, memory {
            $0.worked = 400
            $0.workedTo = 900
        }))
        await desk.adopt()
        await desk.tick(RoutineTickFacts(windowOpen: false))
        XCTAssertTrue(commands.killed.isEmpty, "500 of 600 seconds")
        clock.pass(60)
        await desk.tick(RoutineTickFacts(windowOpen: false))
        XCTAssertTrue(commands.killed.isEmpty)
        clock.pass(60)
        await desk.tick(RoutineTickFacts(windowOpen: false))
        XCTAssertEqual(commands.killed, [4242])
        XCTAssertEqual(runs().map(\.why), ["timeout"])
    }

    /// The owner's pause holds over a restart, and so do the other words.
    func testARunPausedByTheOwnerIsStillPaused() async throws {
        let (desk, key) = try await leftRun(found: .going(Self.leftStart, memory {
            $0.say.pause()
            $0.plan.reasons = [.owner]
            $0.begun = true
            $0.counting = false
        }))
        await desk.adopt()
        let standing = await desk.standing
        XCTAssertEqual(standing, [.init(want: .run(key), root: Self.left)])
        let words = await desk.words
        XCTAssertEqual(words[key]?.begun, true)
        let adopted = await desk.adopted
        XCTAssertEqual(adopted, [key: AdoptedTree(root: Self.left, lowered: false)])
    }

    /// A run that ended while no helper was there: its own report at its own
    /// time, and the next run counted from now, or the time without a helper
    /// would be missed runs.
    func testARunThatEndedMeanwhileIsWrittenAsItEnded() async throws {
        let ended = start.addingTimeInterval(-3600)
        var result = RoutineCommandResult(outcome: .found, report: "2 письма", log: "mail-4")
        result.at = ended
        let (desk, _) = try await leftRun(found: .ended(result, memory()), limit: "1m", begun: -7200)
        await desk.adopt()
        XCTAssertEqual(runs().map(\.outcome), [.found], "an end is no timeout, however late it is read")
        XCTAssertEqual(runs().first?.report, "2 письма")
        XCTAssertEqual(runs().first?.ended, stamp(ended))
        XCTAssertNil(header().routineRun)
        XCTAssertEqual(header().routineNext, start.addingTimeInterval(1800))
        XCTAssertEqual(commands.forgotten, ["mail-4"])
    }

    /// The header has no such run: the task was closed or went on to another
    /// while no helper was there. The command goes, then its folder.
    func testARunNoHeaderHasIsStoppedAndThenForgotten() async throws {
        let (desk, _) = try await leftRun(found: .going(Self.leftStart, memory()))
        commands.folders = [folder("mail-3")]
        commands.found = ["mail-3": .going(Self.leftStart, memory())]
        await desk.adopt()
        XCTAssertEqual(commands.killed, [4242])
        XCTAssertEqual(commands.forgotten, [])
        let going = await desk.goingRuns
        XCTAssertEqual(going, [])
        let started = await desk.startNow(project: project, routineKey: .of("mail"), by: .owner, windowOpen: false)
        XCTAssertFalse(started, "not beside a command still going out")
        commands.found = ["mail-3": .ended(RoutineCommandResult(outcome: .nothing, report: "", log: "mail-3"), nil)]
        await desk.adopt()
        XCTAssertEqual(commands.forgotten, ["mail-3"])
        XCTAssertTrue(runs().isEmpty)
    }

    /// A tracker on a disk that is away says nothing of its tasks: the
    /// command goes on, and so does one this helper started itself.
    func testACommandGoesOnWhileItsTrackerIsAway() async throws {
        let (desk, key) = try await leftRun(found: .going(Self.leftStart, memory()))
        try fm.moveItem(atPath: tracker.parentPath, toPath: project + "/away")
        await desk.adopt()
        await desk.refresh(project: project)
        var going = await desk.goingRuns
        XCTAssertEqual(going, [key])
        await desk.adopt()
        XCTAssertTrue(commands.killed.isEmpty)
        try fm.moveItem(atPath: project + "/away", toPath: tracker.parentPath)
        await desk.adopt()
        going = await desk.goingRuns
        XCTAssertEqual(going, [key])
        XCTAssertTrue(commands.killed.isEmpty)
    }

    /// The end of a run whose tracker is away is kept in its folder and
    /// written once the tracker is back.
    func testAnEndWaitsForItsTracker() async throws {
        let (desk, _) = try await leftRun(found: .going(Self.leftStart, memory()))
        await desk.adopt()
        try fm.moveItem(atPath: tracker.parentPath, toPath: project + "/away")
        let result = RoutineCommandResult(outcome: .found, report: "2 письма", log: "mail-4")
        commands.end("mail-4", result)
        for _ in 0..<200 where await !desk.goingRuns.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        commands.found = ["mail-4": .ended(result, memory())]
        await desk.adopt()
        XCTAssertEqual(commands.forgotten, [])
        try fm.moveItem(atPath: project + "/away", toPath: tracker.parentPath)
        await desk.adopt()
        XCTAssertEqual(runs().map(\.outcome), [.found])
        XCTAssertEqual(commands.forgotten, ["mail-4"])
    }

    /// An end the tracker refused once is still the run's: the tick that
    /// refused it does not fail the run as one whose helper went, and the
    /// next writes it (review round 1 of task 357).
    func testAnEndRefusedOnceIsWrittenAtTheNextTick() async throws {
        let result = RoutineCommandResult(outcome: .found, report: "2 письма", log: "mail-4")
        _ = try await leftRun(found: .ended(result, memory()))
        let once = RefuseOnce(), made = trackerDesk!, clock = clock!
        let desk = RoutineDesk(
            trackers: { _ in try await once.apply(made) }, commands: commands, window: window.port,
            prints: prints, clock: { clock.wall }, monotonic: { clock.monotonic }, zone: { [zone] in zone })
        await desk.refresh(project: project)
        await desk.tick(RoutineTickFacts(windowOpen: false))
        XCTAssertEqual(commands.forgotten, [])
        clock.pass(60)
        await desk.tick(RoutineTickFacts(windowOpen: false))
        XCTAssertEqual(runs().map(\.report), ["2 письма"])
        XCTAssertEqual(commands.forgotten, ["mail-4"])
    }

    fileprivate actor RefuseOnce {
        var first = true
        func apply(_ desk: TrackerDesk) throws -> TrackerDesk {
            if first {
                first = false
                throw CocoaError(.fileWriteUnknown)
            }
            return desk
        }
    }

    /// The owner stopped it, or it was being interrupted, as the helper
    /// before went: the KILL that was to come went with it.
    func testAStopBegunBeforeIsCarriedThrough() async throws {
        let (desk, _) = try await leftRun(found: .going(Self.leftStart, memory { $0.interrupting = .yielded }))
        await desk.adopt()
        XCTAssertEqual(commands.killed, [4242])
        let before = commits()
        commands.end("mail-4", RoutineCommandResult(outcome: .failed, report: "", why: "signal 15", log: "mail-4"))
        await eventually { self.commits() > before }
        XCTAssertNotEqual(runs().map(\.outcome), [.failed], "an interruption is no failure")
    }

    /// What the next helper needs is written as it changes.
    func testTheOwnersWordIsWrittenDownAtOnce() async throws {
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(-30)))
        await desk.tick(RoutineTickFacts(windowOpen: false))
        XCTAssertEqual(commands.memories["mail-1"]?.by, .schedule)
        _ = await desk.pause(RunKey(project: project, run: "mail-1"), true)
        XCTAssertEqual(commands.memories["mail-1"]?.say.paused, true)
        clock.pass(60)
        await desk.tick(RoutineTickFacts(windowOpen: false, hadPlace: { _ in true }))
        XCTAssertEqual(commands.memories["mail-1"]?.begun, true)
        XCTAssertEqual(commands.memories["mail-1"]?.workedTo, clock.monotonic)
    }

    /// saqlume removed: nobody is left to stop a command later.
    func testRemovingTheAppStopsEveryCommand() async throws {
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(-30)))
        await desk.tick(RoutineTickFacts(windowOpen: false))
        await desk.stopAll(grace: 0)
        XCTAssertEqual(commands.killed, [5001])
    }

    func testACommandPastItsLimitIsKilledAsTimeout() async throws {
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(-30)))
        await desk.tick(RoutineTickFacts(windowOpen: false))
        clock.pass(11 * 60)
        await desk.tick(RoutineTickFacts(windowOpen: false))
        XCTAssertEqual(commands.killed, [5001])
        XCTAssertEqual(runs().map(\.why), ["timeout"])
        XCTAssertEqual(runs().first?.log, "mail-1")
        // The killed command's end, heard after, changes nothing.
        commands.end("mail-1", RoutineCommandResult(outcome: .failed, report: "", why: "signal 9", log: "mail-1"))
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(runs().count, 1)
    }

    func testACommandTheOwnerDidNotSaveDoesNotRun() async throws {
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(-30)), printed: false)
        let before = commits()
        await desk.tick(RoutineTickFacts(windowOpen: false))
        XCTAssertTrue(commands.orders.isEmpty)
        XCTAssertEqual(runs().map(\.why), ["command changed"])
        XCTAssertEqual(header().routineRuns, 1)
        XCTAssertNil(header().routineRun)
        XCTAssertEqual(commits(), before + 1)
        // The window shows it changed past it, until the owner allows it.
        let changed = await desk.summary
        XCTAssertEqual(changed.first?.commandChanged, true)
        await desk.saved(project: project, routineKey: .of("mail"), settings: RoutineSettings(rule: "every 30m", runner: .command, command: "tool/mail.sh"))
        let allowed = await desk.summary
        XCTAssertEqual(allowed.first?.commandChanged, false)
    }

    /// A command a session set waits for the owner's Allow (task 84): its
    /// time passes with no run and no failed line; once allowed, it runs.
    func testACommandASessionSetWaitsQuietlyForTheOwnersAllow() async throws {
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(-30)), printed: false)
        await desk.awaitAllow(project: project, routineKey: .of("mail"))
        await desk.tick(RoutineTickFacts(windowOpen: false))
        XCTAssertTrue(commands.orders.isEmpty)
        XCTAssertTrue(runs().isEmpty, "no failed run for each time it waits")
        XCTAssertEqual(header().routineRuns, 0)
        XCTAssertEqual(header().value("next"), stamp(start.addingTimeInterval(1800)), "its next time by the rule")
        let waiting = await desk.summary
        XCTAssertEqual(waiting.first?.commandChanged, true, "its tab shows Allow")

        await desk.saved(project: project, routineKey: .of("mail"), settings: RoutineSettings(rule: "every 30m", runner: .command, command: "tool/mail.sh"))
        clock.pass(1800)
        await desk.tick(RoutineTickFacts(windowOpen: false))
        XCTAssertEqual(commands.orders.count, 1, "allowed, it runs at its time")
    }

    /// A new moment of a routine of one run that ran leaves its command's
    /// Allow as it was (task 393): allowed, it runs at the new moment;
    /// waiting for the Allow, it waits still.
    func testANewMomentLeavesTheAllowAsItWas() async throws {
        let once = { (stamp: String) in
            ["status: stopped", "rule: once \(stamp)", "zone: UTC", "runner: command",
             "command: tool/mail.sh", "limit: 10m", "runs: 1"]
        }
        let desk = try await makeTask(once("2026-12-13 09:00"))
        _ = try await trackerDesk.apply(.routine(key: .of("mail"), change: .onceAt(rule: "once 2026-12-13 11:00", zone: "UTC")))
        await desk.rearm(project: project, routineKey: .of("mail"))
        XCTAssertFalse(prints.awaitsAllow(project: project, routineKey: .of("mail")))
        clock.pass(3600)
        await desk.tick(RoutineTickFacts(windowOpen: false))
        XCTAssertEqual(commands.orders.count, 1, "the allowed command runs at the new moment")
        XCTAssertNil(runs().first { $0.why == RoutineWhy.commandChanged.rawValue })
    }

    func testANewMomentKeepsACommandWaitingForTheAllow() async throws {
        let desk = try await makeTask(
            ["status: stopped", "rule: once 2026-12-13 09:00", "zone: UTC", "runner: command",
             "command: tool/mail.sh", "limit: 10m", "runs: 1"], printed: false)
        await desk.awaitAllow(project: project, routineKey: .of("mail"))
        _ = try await trackerDesk.apply(.routine(key: .of("mail"), change: .onceAt(rule: "once 2026-12-13 11:00", zone: "UTC")))
        await desk.rearm(project: project, routineKey: .of("mail"))
        XCTAssertTrue(prints.awaitsAllow(project: project, routineKey: .of("mail")))
        clock.pass(3600)
        await desk.tick(RoutineTickFacts(windowOpen: false))
        XCTAssertTrue(commands.orders.isEmpty)
        XCTAssertTrue(runs().isEmpty, "no failed run while it waits")
        XCTAssertEqual(header().routineStatus, .open)
    }

    /// A routine of one run whose session's command the owner allows ten
    /// minutes past its moment runs late, and no missed line says the
    /// helper was down: it was up and waited for them (the review of task
    /// 393, finding 4).
    func testAMomentAllowedLateRunsWithNoMissedLine() async throws {
        let desk = try await makeTask(
            ["status: open", "rule: once 2026-12-13 09:55", "zone: UTC", "runner: command",
             "command: tool/mail.sh", "next: \(stamp(start.addingTimeInterval(-300)))", "limit: 10m", "runs: 0"],
            printed: false)
        await desk.awaitAllow(project: project, routineKey: .of("mail"))
        await desk.tick(RoutineTickFacts(windowOpen: false))
        XCTAssertTrue(commands.orders.isEmpty, "it waits for the Allow")
        clock.pass(300)
        await desk.saved(
            project: project, routineKey: .of("mail"),
            settings: RoutineSettings(rule: "once 2026-12-13 09:55", zone: "UTC", runner: .command, command: "tool/mail.sh"))
        await desk.tick(RoutineTickFacts(windowOpen: false))
        XCTAssertEqual(commands.orders.count, 1, "allowed, it runs at once")
        XCTAssertNil(runs().first { $0.outcome == .missed }, "the helper was up: nothing was missed")
        XCTAssertEqual(header().routineRun?.by, .catchUp)
    }

    /// Settings saved on a task whose session's script waits, the script
    /// not read, keep it waiting quietly (review round 2).
    func testSettingsSavedWithTheScriptUnreadKeepItWaitingQuietly() async throws {
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(-30)), printed: false)
        try "echo hi\n".write(toFile: tracker.parentPath + "/routines/mail/run.sh", atomically: false, encoding: .utf8)
        await desk.awaitAllow(project: project, routineKey: .of("mail"))
        let settings = RoutineSettings(rule: "every 30m", runner: .command, command: "tool/mail.sh")
        await desk.saved(project: project, routineKey: .of("mail"), settings: settings)
        XCTAssertTrue(prints.awaitsAllow(project: project, routineKey: .of("mail")))
        await desk.tick(RoutineTickFacts(windowOpen: false))
        XCTAssertTrue(runs().isEmpty, "no failed run for each time it waits")
        XCTAssertTrue(commands.orders.isEmpty)

        await desk.saved(
            project: project, routineKey: .of("mail"), settings: settings,
            allowing: RoutineSettings.scriptPrint(Data("echo hi\n".utf8)))
        XCTAssertFalse(prints.awaitsAllow(project: project, routineKey: .of("mail")), "the script read is allowed")
    }

    func testAShellThatDoesNotStartFailsTheRun() async throws {
        commands.refuse = true
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(-30)))
        await desk.tick(RoutineTickFacts(windowOpen: false))
        XCTAssertEqual(runs().map(\.why), ["exit 127"])
        XCTAssertNil(header().routineRun)
    }

    func testAnAgentRunAsksTheOpenWindowOrWaitsForIt() async throws {
        let desk = try await makeTask([
            "status: open", "rule: every 1h", "runner: agent", "agent: claude", "model: opus",
            "next: \(stamp(start.addingTimeInterval(-30)))", "runs: 0",
        ])
        await desk.tick(RoutineTickFacts(windowOpen: false))
        XCTAssertEqual(header().routineRun?.phase, .waiting)
        XCTAssertTrue(window.launches.isEmpty)

        clock.pass(60)
        await desk.tick(RoutineTickFacts(windowOpen: true))
        XCTAssertEqual(header().routineRun?.phase, .launching)
        XCTAssertEqual(window.launches.map(\.run), ["mail-1"])
        XCTAssertEqual(window.launches.first?.agent, "claude")
        XCTAssertEqual(window.launches.first?.model, "opus")
        XCTAssertEqual(window.launches.first?.prompt, RoutineDesk.prompt(run: "mail-1", routineKey: .of("mail")))

        // No session took it in two minutes.
        clock.pass(180)
        await desk.tick(RoutineTickFacts(windowOpen: true))
        XCTAssertEqual(runs().map(\.why), ["session not started"])
    }

    /// The session of a run that never takes it (task 366): its first turn
    /// cannot sign in, and the run ends with that at the next tick, its
    /// session with it. The tracker names no holder for such a run.
    func testASessionThatCannotSignInEndsItsRunAtTheNextTick() async throws {
        let session = RoutineStartedSession(
            holder: "claude abc", process: ProcessIdentity(pid: 77, startTime: 1, uid: 501),
            turnFailure: "authentication_failed")
        let desk = try await makeTask(handedRun(startedAgo: 30))
        var facts = RoutineTickFacts(windowOpen: true)
        facts.started = { RoutineLaunch.sessionTail(run: $0.run) == "@mail·1" && $0.agent == "claude" ? session : nil }
        await desk.tick(facts)
        XCTAssertEqual(runs().map(\.why), ["login failed"])
        XCTAssertEqual(runs().map(\.session), ["claude abc"])
        await desk.refresh(project: project)
        let holders = await desk.runHolders()
        XCTAssertEqual(holders, ["claude abc"], "nobody else brings it back (task 642)")
        XCTAssertEqual(runs().map(\.report), ["2 новых письма"], "what the command found stays")
        XCTAssertEqual(window.ends.map(\.holder), ["claude abc"])
        XCTAssertEqual(window.ends.map(\.process), [session.process])
        XCTAssertEqual(window.ends.map(\.idle), [false])
        XCTAssertNil(header().routineRun)
    }

    /// Silent for its two minutes, a session is ended with its run: it would
    /// go on with a run that is over.
    func testASilentSessionIsEndedWithItsRun() async throws {
        let desk = try await makeTask(handedRun(startedAgo: 90))
        var facts = RoutineTickFacts(windowOpen: true)
        facts.started = { _ in RoutineStartedSession(holder: "claude abc", process: nil, turnFailure: nil) }
        await desk.tick(facts)
        await desk.settleNudges()
        XCTAssertTrue(runs().isEmpty, "it is still on its way")
        for _ in 1...3 {
            clock.pass(60)
            await desk.tick(facts)
            await desk.settleNudges()
        }
        XCTAssertEqual(window.said.count, 1)
        XCTAssertEqual(runs().map(\.why), ["run not taken"])
        XCTAssertEqual(window.ends.map(\.holder), ["claude abc"])
    }

    /// Codex's error of a turn no one tells the desk of: its turn is over
    /// when it is busy no more, and it hears its first words again, as the
    /// window's. Words that did not go are tried at the next tick.
    func testACodexSessionAtRestHearsItsFirstWordsAgain() async throws {
        let desk = try await makeTask(handedRun(startedAgo: 30))
        let holder = "codex 01a164ad"
        func facts(busy: Bool) -> RoutineTickFacts {
            var facts = RoutineTickFacts(windowOpen: true) { [holder] in (true, busy && $0 == holder, nil) }
            facts.started = { [holder] _ in RoutineStartedSession(holder: holder, process: nil, turnFailure: nil) }
            return facts
        }
        await desk.tick(facts(busy: true))
        clock.pass(60)
        await desk.tick(facts(busy: true))
        await desk.settleNudges()
        XCTAssertEqual(window.said, [])
        clock.sleep(600)
        await cycle(desk, 10, facts(busy: true))
        window.says = false
        await cycle(desk, 110, facts(busy: false))
        await desk.settleNudges()
        XCTAssertEqual(window.said.map(\.holder), [holder])
        XCTAssertEqual(
            window.said.first?.text, "Saqlume: " + RoutineDesk.prompt(run: "mail-1", routineKey: .of("mail")))
        XCTAssertTrue(LiveHelperDaemon.isWindowsLine(window.said.first?.text ?? ""))
        XCTAssertTrue(runs().isEmpty)
        // They go on not going: the run ends in its time.
        await cycle(desk, 120, facts(busy: false))
        await desk.settleNudges()
        XCTAssertEqual(runs().map(\.why), ["run not taken"])
    }

    /// A first turn over in its second minute: the tick comes a little later
    /// than each minute, the one after the turn past the two, and the session
    /// hears its first words again before its run is given up.
    func testASessionDoneInItsSecondMinuteHearsItsFirstWordsAgain() async throws {
        let desk = try await makeTask(handedRun(startedAgo: 1))
        let holder = "claude abc"
        func facts(busy: Bool) -> RoutineTickFacts {
            var facts = RoutineTickFacts(windowOpen: true) { _ in (true, busy, nil) }
            facts.started = { [holder] _ in RoutineStartedSession(holder: holder, process: nil, turnFailure: nil) }
            return facts
        }
        await desk.tick(facts(busy: true))
        clock.pass(61)
        await desk.tick(facts(busy: true))
        clock.pass(61)
        await desk.tick(facts(busy: false))
        await desk.settleNudges()
        XCTAssertEqual(window.said.count, 1)
        XCTAssertTrue(runs().isEmpty)
        clock.pass(61)
        await desk.tick(facts(busy: false))
        XCTAssertTrue(runs().isEmpty, "two minutes from the words it heard")
        clock.pass(61)
        await desk.tick(facts(busy: false))
        XCTAssertEqual(runs().map(\.why), ["run not taken"])
        XCTAssertEqual(window.said.count, 1)
    }

    /// The window is closed, or the owner's words stand in the prompt, for
    /// longer than an error is taken for the sleep's: the one the sleep made
    /// stays its own, and the run waits for the words to go.
    func testATurnCutBySleepWaitsForItsWordsToGo() async throws {
        let begun = start.addingTimeInterval(-60)
        let desk = try await makeTask([
            "status: open", "rule: every 1h", "runner: agent", "agent: claude",
            "next: \(stamp(start.addingTimeInterval(36000)))", "runs: 1",
            "run: mail-1 schedule \(stamp(begun)) \(stamp(begun)) agent \(stamp(begun))",
            "session: claude abc",
        ])
        let going = RoutineTickFacts(windowOpen: true) { _ in (true, true, nil) }
        let cut = RoutineTickFacts(windowOpen: true) { _ in (true, false, "server_error") }
        await cycle(desk, 60, going)
        clock.sleep(900)
        window.says = false
        for _ in 1...15 {
            await cycle(desk, 60, cut)
            await desk.settleNudges()
        }
        XCTAssertTrue(runs().isEmpty)
        let tried = window.said.count
        window.says = true
        await cycle(desk, 60, cut)
        await desk.settleNudges()
        XCTAssertEqual(window.said.count, tried + 1)
        await cycle(desk, 60, going)
        XCTAssertTrue(runs().isEmpty)
        await cycle(desk, 60, cut)
        XCTAssertEqual(runs().map(\.why), ["turn failed"], "a new error, with no sleep")
    }

    /// A run its session took, its turn cut by the Mac's sleep: told to go
    /// on once the Mac has been awake for a minute, once for the sleep.
    func testATurnCutBySleepIsToldToGoOn() async throws {
        let begun = start.addingTimeInterval(-60)
        let desk = try await makeTask([
            "status: open", "rule: every 1h", "runner: agent", "agent: claude",
            "next: \(stamp(start.addingTimeInterval(36000)))", "runs: 1",
            "run: mail-1 schedule \(stamp(begun)) \(stamp(begun)) agent \(stamp(begun))",
            "session: claude abc",
        ])
        let going = RoutineTickFacts(windowOpen: true) { _ in (true, true, nil) }
        let cut = RoutineTickFacts(windowOpen: true) { _ in (true, false, "server_error") }
        await cycle(desk, 60, going)
        clock.sleep(900)
        await cycle(desk, 45, cut)
        clock.sleep(27)
        await cycle(desk, 55, cut)
        await desk.settleNudges()
        XCTAssertEqual(window.said, [], "a short sleep starts the minute anew")
        XCTAssertTrue(runs().isEmpty)
        await cycle(desk, 60, cut)
        await desk.settleNudges()
        XCTAssertEqual(window.said.map(\.text), [RoutineDesk.words(
            RoutineNudge(
                run: "mail-1", session: RoutineStartedSession(holder: "claude abc", process: nil, turnFailure: nil),
                kind: .goOn),
            routineKey: .of("mail"))])
        await cycle(desk, 300, going)
        XCTAssertEqual(window.said.count, 1)
        XCTAssertTrue(runs().isEmpty)
        await cycle(desk, 60, cut)
        XCTAssertEqual(runs().map(\.why), ["turn failed"], "an error with no sleep")
    }

    /// The command's end between two looks of the cycle sees the sleep too.
    func testACommandEndingOnAMacJustAwakeLeavesItsSessionWaiting() async throws {
        let desk = try await makeTask([
            "status: open", "rule: every 1h", "runner: command_then_agent", "command: tool/mail.sh", "agent: claude",
            "next: \(stamp(start.addingTimeInterval(-30)))", "runs: 0",
        ])
        prints.set(
            project: project, routineKey: .of("mail"),
            print: RoutineSettings.print(runner: .commandThenAgent, command: "tool/mail.sh", script: nil, place: nil))
        window.open = true
        let facts = RoutineTickFacts(windowOpen: true)
        await desk.tick(facts)
        XCTAssertEqual(commands.orders.map(\.id), ["mail-1"])
        clock.sleep(600)
        await desk.commandEnded(
            key: RunKey(project: project, run: "mail-1"), routineKey: .of("mail"),
            result: RoutineCommandResult(outcome: .found, report: "2 письма", log: "mail-1"))
        XCTAssertEqual(header().routineRun?.phase, .waiting)
        XCTAssertEqual(window.launches, [])
        await cycle(desk, 125, facts)
        XCTAssertEqual(window.launches.map(\.run), ["mail-1"])
        XCTAssertEqual(runs().map(\.why), [])
    }

    /// Run mail-1, handed over by its command and asked of the window
    /// [startedAgo] seconds before.
    private func handedRun(startedAgo: TimeInterval) -> [String] {
        let begun = stamp(start.addingTimeInterval(-startedAgo))
        return [
            "status: open", "rule: every 1h", "runner: command_then_agent", "command: tool/mail.sh",
            "agent: claude", "runs: 1", "run: mail-1 schedule \(begun) \(begun) launching \(begun)",
            "run_report: {\"report\":\"2 новых письма\"}",
        ]
    }

    // MARK: - The Mac's sleep and a run's session (task 399)

    /// The sampling cycle for [seconds] of the Mac awake: a look every five.
    private func cycle(_ desk: RoutineDesk, _ seconds: TimeInterval, _ facts: RoutineTickFacts) async {
        var left = seconds
        while left > 0 {
            let step = min(5, left)
            clock.pass(step)
            left -= step
            await desk.tick(facts)
        }
    }

    /// The morning of 2026-12-17, as the Mac's power log has it: the lid is
    /// shut, the Mac wakes for less than a minute at a time, and the session
    /// started in one such moment goes on with its request after the next.
    /// The run was ended there as `session not started`, its session alive.
    func testARunIsNotStartedWhileTheMacWakesForMoments() async throws {
        let due = start.addingTimeInterval(600)
        let desk = try await makeTask([
            "status: open", "rule: every 96h", "runner: agent", "agent: claude", "next: \(stamp(due))", "runs: 0",
        ])
        window.open = true
        var facts = RoutineTickFacts(windowOpen: true) { _ in (true, true, nil) }
        facts.started = { _ in RoutineStartedSession(holder: "claude abc", process: nil, turnFailure: nil) }
        await cycle(desk, 60, facts)
        // Asleep over the due moment; awake 45 s, asleep 9 min 33 s.
        clock.sleep(1067)
        await cycle(desk, 45, facts)
        XCTAssertEqual(window.launches.map(\.run), [])
        clock.sleep(573)
        for nap in [130.0, 170, 200] {
            await cycle(desk, 27, facts)
            clock.sleep(nap)
        }
        await cycle(desk, 55, facts)
        XCTAssertEqual(window.launches.map(\.run), [], "not a minute without sleep yet")
        XCTAssertEqual(runs().map(\.why), [])
        await cycle(desk, 70, facts)
        XCTAssertEqual(window.launches.map(\.run), ["mail-2"])
        XCTAssertEqual(runs().map(\.why), ["asleep"])
        XCTAssertEqual(header().routineRun?.phase, .launching)
    }

    /// The session of a launch among the rows: the run's agent, its project
    /// and the name the window gave it, all three.
    func testTheSessionOfALaunchIsFoundByItsNameFolderAndAgent() {
        // A run begun before routines went apart (task 426) keeps its
        // number in its name; a run by key, the key.
        let launch = RoutineLaunch(
            project: "/Users/owner/work/mail", routineKey: .of("check"), run: "7-3", agent: "claude", login: nil,
            model: nil, prompt: "")
        // As `agent_desk_test.dart` has it of the window.
        XCTAssertEqual(RoutineLaunch.sessionTail(run: "7-3"), "#7·3")
        XCTAssertEqual(RoutineLaunch.sessionTail(run: "check-3"), "@check·3")
        func row(
            _ id: String, _ name: String, vendor: AgentVendor = .claude, cwd: String = "~/work/mail",
            project: String? = nil, failure: String? = nil
        ) -> AgentSession {
            AgentSession(
                id: id, vendor: vendor, state: "waitingInput", cwdBasename: "mail", startedAt: start,
                conversationId: "talk-\(id)", pid: 77, cwd: cwd, project: project, name: name, turnFailure: failure)
        }
        func found(_ rows: [AgentSession]) -> RoutineStartedSession? {
            LiveHelperDaemon.startedSession(of: launch, sessions: [], rows: rows, home: "/Users/owner")
        }
        let own = row("a", "mail#7·3", failure: "rate_limit")
        let others = [
            row("b", "mail#7·30"), row("c", "mail#7"), row("d", "mail#7·3", vendor: .codex),
            row("e", "mail#7·3", cwd: "~/home/mail"),
        ]
        XCTAssertNil(found(others))
        XCTAssertEqual(
            found(others + [own]),
            RoutineStartedSession(holder: "claude talk-a", process: nil, turnFailure: "rate_limit"))
        XCTAssertEqual(
            found([row("f", "mail#7·3", cwd: "~/work/mail/.claude/worktrees/x", project: "~/work/mail")])?.holder,
            "claude talk-f", "in a worktree of the project")
        XCTAssertNil(found([own, row("g", "mail#7·3")]), "two under one name: which is the run's nobody knows")
        // The project took a short name while the run went (task 496): the
        // end of the name tells the session, whatever stands before it.
        XCTAssertEqual(found([row("h", "m#7·3")])?.holder, "claude talk-h")
        XCTAssertNil(found([row("i", "#7·3")]), "a name of the end alone is nobody's")
        XCTAssertNil(found([own, row("j", "m#7·3")]))
        let keyed = RoutineLaunch(
            project: "/Users/owner/work/mail", routineKey: .of("check"), run: "check-3", agent: "claude", login: nil,
            model: nil, prompt: "")
        let near = [row("k", "mail@check·31"), row("l", "mail@precheck·3"), row("m", "mail@check·3")]
        XCTAssertEqual(
            LiveHelperDaemon.startedSession(of: keyed, sessions: [], rows: near, home: "/Users/owner")?.holder,
            "claude talk-m")
    }

    func testAFolderClaudeDoesNotTrustFailsTheRunAtOnce() async throws {
        let desk = try await makeTask([
            "status: open", "rule: every 1h", "runner: agent", "agent: claude",
            "next: \(stamp(start.addingTimeInterval(-30)))", "runs: 0",
        ])
        window.open = true
        window.refusal = .folderNotTrusted
        await desk.tick(RoutineTickFacts(windowOpen: true))
        XCTAssertEqual(window.launches.map(\.run), ["mail-1"])
        XCTAssertEqual(runs().map(\.why), ["folder not trusted"])
        XCTAssertNil(header().routineRun)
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
            "run: mail-1 schedule \(stamp(begun)) \(stamp(begun)) agent \(stamp(begun))",
            "session: claude abc",
        ])
        let facts = RoutineTickFacts(windowOpen: true) { _ in (true, true, nil) }
        let idle = RoutineTickFacts(windowOpen: true) { _ in (true, false, nil) }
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

    private func codexRun(_ extra: [String] = []) -> [String] {
        let begun = stamp(start.addingTimeInterval(-60))
        return [
            "rule: every 1h", "runner: agent", "agent: codex", "limit: 1m", "runs: 1",
            "run: mail-1 schedule \(begun) \(begun) agent \(begun)", "session: codex abc",
        ] + extra
    }

    /// A Codex turn past its limit is stopped with the window closed too,
    /// and the feed says nothing of a turn that goes on (task 321).
    func testACodexTurnPastItsLimitIsStoppedWithoutTheWindow() async throws {
        let desk = try await makeTask(codexRun(["status: open"]))
        let closed = RoutineTickFacts(windowOpen: false) { _ in (true, true, nil) }
        await desk.tick(closed)
        XCTAssertTrue(window.ends.isEmpty, "a busy minute is within the limit")
        clock.pass(60)
        await desk.tick(closed)
        XCTAssertEqual(runs().map(\.why), ["timeout"])
        XCTAssertNil(header().routineRun)
        XCTAssertEqual(window.ends.map(\.holder), ["codex abc"])
        XCTAssertEqual(window.ends.map(\.idle), [false])
        let said = try XCTUnwrap(header().entries.last?.text)
        XCTAssertFalse(said.contains(RoutineRunNote.codexTurnGoesOn), said)
    }

    /// One that could not be stopped is said so, whatever ended its run: the
    /// limit, or the owner's closing of the task.
    func testACodexTurnNotStoppedIsSaidInTheFeed() async throws {
        window.stops = false
        let desk = try await makeTask(codexRun(["status: open"]))
        let facts = RoutineTickFacts(windowOpen: true) { _ in (true, true, nil) }
        await desk.tick(facts)
        clock.pass(60)
        await desk.tick(facts)
        XCTAssertEqual(runs().map(\.why), ["timeout"], "the run ends all the same")
        XCTAssertTrue(header().entries.last?.text.contains(RoutineRunNote.codexTurnGoesOn) == true)
    }

    func testClosingTheTaskStopsItsCodexTurn() async throws {
        for stops in [true, false] {
            window = Window()
            window.stops = stops
            try? fm.removeItem(atPath: tracker)
            let desk = try await makeTask(codexRun(["status: dropped"]))
            await desk.decideNow(
                project: project, routineKey: .of("mail"), facts: RoutineTickFacts(windowOpen: false) { _ in (true, true, nil) })
            XCTAssertEqual(window.ends.map(\.holder), ["codex abc"])
            let said = TrackerFormat.parse(archived("routine.md")).entries.last?.text ?? ""
            XCTAssertTrue(said.contains("closed by owner"), said)
            XCTAssertEqual(said.contains(RoutineRunNote.codexTurnGoesOn), !stops, said)
        }
    }

    /// Before the helper's first look at the sessions none lives for it: a
    /// run going is not failed for that, and one the owner closed is ended
    /// all the same (task 321).
    func testARunIsNotGoneBeforeTheSessionsWereSeen() async throws {
        let desk = try await makeTask(codexRun(["status: open"]))
        var unseen = RoutineTickFacts(windowOpen: true)
        unseen.sessionsSeen = false
        await desk.tick(unseen)
        XCTAssertTrue(runs().isEmpty)
        XCTAssertNotNil(header().routineRun)
        clock.pass(60)
        await desk.tick(RoutineTickFacts(windowOpen: true))
        XCTAssertEqual(runs().map(\.why), ["session gone"])

        try fm.removeItem(atPath: tracker)
        let closed = try await makeTask(codexRun(["status: done"]))
        await closed.decideNow(project: project, routineKey: .of("mail"), facts: unseen)
        XCTAssertEqual(RoutineFormat.runs(in: archived("runs.jsonl")).map(\.why), ["closed by owner"])
    }

    func testASessionThatEndsItsRunWritesItsLine() async throws {
        let begun = start.addingTimeInterval(-60)
        let desk = try await makeTask([
            "status: open", "rule: every 1h", "runner: agent", "agent: claude",
            "runs: 1", "run: mail-1 schedule \(stamp(begun)) \(stamp(begun)) agent \(stamp(begun))",
            "session: claude abc",
        ])
        let holders = await desk.runHolders()
        XCTAssertEqual(holders, ["claude abc"])
        let end = RoutineEnd(outcome: .nothing, report: "тихо", session: "claude abc", at: start)
        let done = try await desk.sessionFinished(project: project, routineKey: .of("mail"), run: "mail-1", end: end, state: nil)
        XCTAssertTrue(done)
        XCTAssertEqual(runs().map(\.outcome), [.nothing])
        // «Nothing»: the window ends the session once its turn is over.
        XCTAssertEqual(window.ends.map(\.holder), ["claude abc"])
        XCTAssertEqual(window.ends.map(\.idle), [true])
        XCTAssertNil(header().routineRun)
        XCTAssertNil(header().session)
        do {
            _ = try await desk.sessionFinished(project: project, routineKey: .of("mail"), run: "mail-1", end: end, state: nil)
            XCTFail("a run ended twice")
        } catch let refusal as TrackerRefusal {
            XCTAssertEqual(refusal, .routineNotRunning(.of("mail")))
        }
    }

    func testAFindingLeavesTheSessionForTheOwner() async throws {
        let begun = start.addingTimeInterval(-60)
        let desk = try await makeTask([
            "status: open", "rule: every 1h", "runner: agent", "agent: claude",
            "runs: 1", "run: mail-1 schedule \(stamp(begun)) \(stamp(begun)) agent \(stamp(begun))",
            "session: claude abc",
        ])
        let end = RoutineEnd(outcome: .found, report: "письмо", session: "claude abc", at: start)
        _ = try await desk.sessionFinished(project: project, routineKey: .of("mail"), run: "mail-1", end: end, state: nil)
        XCTAssertEqual(runs().map(\.outcome), [.found])
        XCTAssertTrue(window.ends.isEmpty)
    }

    func testTheSummaryDoesNotGrowWithTheFailures() async throws {
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(-30)))
        var history = ""
        for index in 1...40 {
            let line = RoutineRunLine(
                id: "mail-\(index)", started: "s", ended: "e", by: .schedule,
                outcome: index == 7 ? .found : .failed, report: "r\(index)", why: "exit 1")
            history = RoutineFormat.appending(line, to: history)
        }
        try history.write(toFile: tracker.parentPath + "/routines/mail/runs.jsonl", atomically: false, encoding: .utf8)
        await desk.refresh(project: project)
        let summary = await desk.summary
        XCTAssertEqual(summary.count, 1)
        XCTAssertEqual(summary.first?.unannounced?.id, "mail-7", "a found outranks every failure")
        XCTAssertEqual(summary.first?.unannouncedOthers, 39)
        XCTAssertEqual(summary.first?.last?.id, "mail-40")
        let encoded = try JSONEncoder().encode(summary)
        XCTAssertLessThan(encoded.count, 1000)
        let changed = await desk.changedSummary()
        XCTAssertNotNil(changed)
        let same = await desk.changedSummary()
        XCTAssertNil(same)
    }

    func testAClosedTaskStopsItsCommandAndGoesIntoTheArchive() async throws {
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(-30)))
        await desk.tick(RoutineTickFacts(windowOpen: false))
        _ = try await trackerDesk.apply(.routine(key: .of("mail"), change: .close(.done)))
        await desk.refresh(project: project)
        clock.pass(60)
        await desk.tick(RoutineTickFacts(windowOpen: false))
        XCTAssertEqual(commands.killed, [5001])
        let index = await trackerDesk.index()
        XCTAssertNil(index.routine(.of("mail")))
        XCTAssertEqual(index.routineArchive?.row(.of("mail"))?.status, .done)
        let summary = await desk.summary
        XCTAssertTrue(summary.isEmpty)
    }
}

/// The summary the window reads (task 84): the window's case reads the same
/// file, so a key renamed on either side fails one of them.
final class RoutineSummaryFixtureTests: XCTestCase {
    func testTheSummaryIsWrittenAsTheFixtureSays() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("protocol/fixtures/periodic-summaries.json")
        let data = try Data(contentsOf: url)
        let read = try JSONDecoder().decode([RoutineSummary].self, from: data)
        XCTAssertEqual(read.count, 5)
        XCTAssertEqual(read[2].paused?.by, [.owner, .hot])
        XCTAssertNil(read[0].once)
        XCTAssertEqual(read[3].once, true)
        XCTAssertEqual(read[4].deaf, ["lid_hold_ending": .notHere])
        XCTAssertEqual(read[4].last?.events?.map(\.moment), [.began, .ended])
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let written = try JSONSerialization.jsonObject(with: try encoder.encode(read)) as? NSArray
        let fixture = try JSONSerialization.jsonObject(with: data) as? NSArray
        XCTAssertEqual(written, fixture)
    }
}

// MARK: - While the owner is away (task 152)

extension RoutineDeskTests {
    private func awayTask(next: Date) -> [String] {
        ["status: open", "rule: every 30m", "runner: command", "command: tool/mail.sh",
         "next: \(stamp(next))", "limit: 10m", "runs: 0", "when: away"]
    }

    /// The cycle's word: the owner away or here, with what keeps a start.
    private func world(
        here: Bool, battery: Bool = false, hot: Bool = false, _ way: AwayReturn = .lower, mayHold: Bool = true
    ) -> AwayWorld {
        AwayWorld(
            hold: here ? .ownerHere : hot ? .hot : battery ? .onBattery : nil,
            facts: AwayFacts(ownerHere: here, onBattery: battery, hot: hot), way: way, mayHold: mayHold)
    }

    private static let root = ProcessIdentity(pid: 5001, startTime: 1, uid: 501)
    private var closed: RoutineTickFacts { RoutineTickFacts(windowOpen: false) }

    /// A run for while the owner is away, going.
    private func awayRun(onReturn: String? = nil) async throws -> (RoutineDesk, RunKey) {
        let desk = try await makeTask(
            awayTask(next: start.addingTimeInterval(-30)) + (onReturn.map { ["on_return: \($0)"] } ?? []))
        await desk.gate(world(here: false), facts: closed)
        await desk.tick(closed)
        XCTAssertEqual(commands.orders.map(\.id), ["mail-1"])
        return (desk, RunKey(project: project, run: "mail-1"))
    }

    /// The tree of the run was seen standing, or could not be stopped.
    private func stood(_ key: RunKey) -> FreezeOutcome { FreezeOutcome(memory: [.run(key): 1]) }
    private func refused(_ key: RunKey) -> FreezeOutcome { FreezeOutcome(refused: [.run(key)]) }

    func testTheOwnerBackLowersTheRunAndTheirLeavingGivesThePriorityBack() async throws {
        let (desk, key) = try await awayRun()
        await desk.gate(world(here: true), facts: closed)
        var lowered = await desk.lowered
        XCTAssertEqual(lowered, [Self.root])
        var words = await desk.words
        XCTAssertEqual(words, [key: LoadRunWord(reasons: [], ownerHere: true, idle: true)])
        XCTAssertTrue(commands.killed.isEmpty)
        await desk.gate(world(here: false), facts: closed)
        lowered = await desk.lowered
        XCTAssertEqual(lowered, [])
        words = await desk.words
        XCTAssertEqual(words[key]?.ownerHere, false)
        XCTAssertEqual(commands.notes, [
            "the owner is back: going on at a lower priority", "back to the usual priority",
        ])
    }

    /// Linux, task 397: a run that cannot be lowered stands while the owner
    /// is back, rather than going on at full speed, and goes on once they
    /// leave.
    func testARunThatCannotBeLoweredStandsWhileTheOwnerIsBack() async throws {
        let (desk, key) = try await awayRun()
        commands.lowers = false
        await desk.gate(world(here: true), facts: closed)
        let lowered = await desk.lowered
        XCTAssertEqual(lowered, [])
        var standing = await desk.standing
        XCTAssertEqual(standing, [.init(want: .run(key), root: Self.root)])
        let words = await desk.words
        XCTAssertEqual(words[key]?.reasons, [.ownerBack])
        await desk.gate(world(here: false), facts: closed)
        standing = await desk.standing
        XCTAssertEqual(standing, [])
    }

    func testHeatStandsTheRunAndItGoesOnOnceItPasses() async throws {
        let (desk, key) = try await awayRun()
        await desk.gate(world(here: false, hot: true), facts: closed)
        var standing = await desk.standing
        XCTAssertEqual(standing, [.init(want: .run(key), root: Self.root)])
        let words = await desk.words
        XCTAssertEqual(words[key]?.reasons, [.hot])
        XCTAssertEqual(commands.notes, [], "not before it stands")
        await desk.settled(stood(key))
        await desk.settled(stood(key))
        clock.pass(192)
        await desk.gate(world(here: false, battery: true), facts: closed)
        await desk.gate(world(here: false), facts: closed)
        standing = await desk.standing
        XCTAssertEqual(standing, [])
        XCTAssertEqual(commands.notes, [
            "paused: \(HostWords.current.theMachine) is too hot", "paused: \(HostWords.current.theMachine) is on battery", "went on after 3m12s",
        ])
    }

    /// The log of a run says where its time went: its wrapper is silent of a
    /// pause, the place it gave up or waits for included.
    func testTheLogSaysThePlaceTheRunGaveUpAndWaitsFor() async throws {
        let (desk, key) = try await awayRun()
        let stands = RoutineTickFacts(windowOpen: false, standsForPlace: { $0 == key })
        await desk.gate(world(here: false), facts: stands)
        await desk.gate(world(here: false), facts: stands)
        let paused = await desk.summary.first?.paused
        XCTAssertNil(paused, "no reason of its own")
        clock.pass(60)
        await desk.gate(world(here: false, hot: true), facts: stands)
        await desk.settled(stood(key))
        clock.pass(60)
        await desk.gate(world(here: false), facts: stands)
        await desk.gate(world(here: false), facts: stands)
        XCTAssertEqual(commands.notes, [
            "paused to make room for a run that cannot wait", "paused: \(HostWords.current.theMachine) is too hot",
            "may go on, waiting for a place",
        ])
        clock.pass(72)
        await desk.gate(world(here: false), facts: closed)
        XCTAssertEqual(commands.notes.last, "went on after 3m12s")
        XCTAssertEqual(commands.notes.count, 4)

        _ = await desk.pause(key, true)
        await desk.settled(stood(key))
        _ = await desk.pause(key, false)
        XCTAssertEqual(commands.notes.last, "paused by the owner", "not before it has its place")
        await desk.gate(world(here: false), facts: stands)
        XCTAssertEqual(commands.notes.last, "may go on, waiting for a place")
    }

    /// «Continue» on a run the heat stopped puts the heat aside.
    func testTheOwnersHandThereAndBack() async throws {
        let (desk, key) = try await awayRun()
        let paused = await desk.pause(key, true)
        XCTAssertTrue(paused)
        let wants = await desk.gate(world(here: false, hot: true), facts: closed)
        XCTAssertFalse(wants, "a run the owner paused keeps no Mac awake")
        var words = await desk.words
        XCTAssertEqual(words[key]?.reasons, [.owner, .hot])
        _ = await desk.pause(key, false)
        await desk.gate(world(here: false, hot: true), facts: closed)
        words = await desk.words
        XCTAssertEqual(words[key]?.reasons, [])
        let nobody = await desk.pause(RunKey(project: project, run: "mail-9"), true)
        XCTAssertFalse(nobody)
    }

    /// A command with somebody of its tree in a project's queue (task 543) is
    /// neither paused nor interrupted till they leave it, and then it is.
    func testARunBusyInAQueueStandsOnlyOnceItIsNotBusy() async throws {
        let (desk, key) = try await awayRun()
        await desk.gate(world(here: false), facts: closed)
        await desk.setBusy([Self.root])
        let pressed = await desk.pause(key, true)
        XCTAssertFalse(pressed)
        await desk.gate(world(here: false, hot: true), facts: closed)
        var words = await desk.words
        var standing = await desk.standing
        XCTAssertEqual(words[key]?.reasons, [])
        XCTAssertEqual(standing, [])

        await desk.setBusy([])
        words = await desk.words
        standing = await desk.standing
        XCTAssertEqual(words[key]?.reasons, [.hot])
        XCTAssertEqual(standing.map(\.root), [Self.root])

        await desk.setBusy([Self.root])
        standing = await desk.standing
        XCTAssertEqual(standing, [], "one that stood as its request came goes on")
    }

    /// A run of any task is the owner's to pause; nothing else stops one
    /// that does not wait for them to be away.
    func testARunOfAnyTaskIsPausedOnlyByHand() async throws {
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(-30)))
        await desk.tick(closed)
        let key = RunKey(project: project, run: "mail-1")
        await desk.gate(world(here: true, battery: true, hot: true, .pause), facts: closed)
        var words = await desk.words
        XCTAssertEqual(words, [key: LoadRunWord()])
        _ = await desk.pause(key, true)
        words = await desk.words
        XCTAssertEqual(words[key]?.reasons, [.owner])
    }

    /// What the window draws and presses by.
    func testTheSummarySaysWhatTheRunDoes() async throws {
        let (desk, key) = try await awayRun()
        var row = await desk.summary.first
        XCTAssertEqual(row?.run, "mail-1")
        XCTAssertEqual(row?.pausable, true)
        XCTAssertNil(row?.paused)
        XCTAssertNil(row?.lowered)
        _ = await desk.pause(key, true)
        clock.pass(60)
        await desk.gate(world(here: false, hot: true), facts: closed)
        row = await desk.summary.first
        XCTAssertEqual(row?.paused, RoutinePause(by: [.owner, .hot], since: stamp(start)))
        _ = await desk.pause(key, false)
        await desk.gate(world(here: true), facts: closed)
        row = await desk.summary.first
        XCTAssertNil(row?.paused)
        XCTAssertEqual(row?.lowered, true)
        await desk.interrupt(key, why: .yielded)
        row = await desk.summary.first
        XCTAssertNil(row?.run, "being stopped, it takes no presses")
    }

    func testTheAnswerHoldsForThisReturn() async throws {
        let (desk, key) = try await awayRun()
        await desk.gate(world(here: true, .ask), facts: closed)
        let asks = await desk.summary.first?.asks
        XCTAssertEqual(asks, true)
        let answered = await desk.answer(key, .pause)
        XCTAssertTrue(answered)
        var words = await desk.words
        XCTAssertEqual(words[key]?.reasons, [.ownerBack])
        await desk.gate(world(here: false, .ask), facts: closed)
        await desk.gate(world(here: true, .ask), facts: closed)
        words = await desk.words
        XCTAssertEqual(words[key]?.reasons, [])
    }

    /// The task's own way goes before the settings', and one changed while
    /// the run goes holds from the next look.
    func testTheTasksOwnWayGoesBeforeTheSettings() async throws {
        let (desk, key) = try await awayRun(onReturn: "pause")
        await desk.gate(world(here: true, .goOn), facts: closed)
        var words = await desk.words
        XCTAssertEqual(words[key]?.reasons, [.ownerBack])
        let said = await desk.summary.first?.onReturn
        XCTAssertEqual(said, "pause")
        let path = tracker.parentPath + "/routines/mail/routine.md"
        try String(contentsOfFile: path, encoding: .utf8)
            .replacingOccurrences(of: "on_return: pause", with: "on_return: lower")
            .write(toFile: path, atomically: true, encoding: .utf8)
        await desk.refresh(project: project)
        await desk.gate(world(here: true, .goOn), facts: closed)
        words = await desk.words
        XCTAssertEqual(words[key]?.reasons, [])
        let lowered = await desk.lowered
        XCTAssertFalse(lowered.isEmpty)
    }

    /// Standing and lowered time is no work: a working day of the owner's
    /// would end a night's run by its limit.
    func testStandingAndLoweredTimeIsNotWork() async throws {
        let (desk, key) = try await awayRun()
        for world in [world(here: true), world(here: false, hot: true)] {
            await desk.gate(world, facts: closed)
            for _ in 0..<30 {
                clock.pass(60)
                await desk.gate(world, facts: closed)
                await desk.tick(closed)
            }
        }
        XCTAssertTrue(commands.killed.isEmpty)
        await desk.gate(world(here: false), facts: closed)
        for _ in 0..<11 {
            clock.pass(60)
            await desk.tick(closed)
        }
        XCTAssertEqual(commands.killed, [5001])
        let words = await desk.words
        XCTAssertNil(words[key])
    }

    /// A tree that cannot be stopped: from the owner's hand it goes on, and
    /// for any other reason it is interrupted, as every run was.
    func testARunThatCannotStandGoesOnFromTheHandAndIsInterruptedByHeat() async throws {
        let (desk, key) = try await awayRun()
        _ = await desk.pause(key, true)
        await desk.settled(refused(key))
        var can = await desk.canPause(key)
        XCTAssertFalse(can)
        let standing = await desk.standing
        XCTAssertEqual(standing, [])
        XCTAssertTrue(commands.killed.isEmpty)
        let again = await desk.pause(key, true)
        XCTAssertFalse(again)
        await desk.gate(world(here: false, hot: true), facts: closed)
        XCTAssertEqual(commands.killed, [5001])
        can = await desk.canPause(key)
        XCTAssertFalse(can)
        let words = await desk.words
        XCTAssertEqual(words, [:], "what is stopped is not made to stand")
    }

    func testTheOwnersStopOfAStandingRunStopsItsWholeCommand() async throws {
        let (desk, key) = try await awayRun()
        _ = await desk.pause(key, true)
        let stopped = await desk.stop(key)
        XCTAssertTrue(stopped)
        XCTAssertEqual(commands.killed, [5001])
        let standing = await desk.standing
        XCTAssertEqual(standing, [])
        commands.end("mail-1", RoutineCommandResult(outcome: .failed, report: "", why: "signal 15", log: "mail-1"))
        await runWritten()
        let line = try XCTUnwrap(runs().last)
        XCTAssertEqual(line.outcome, .nothing, "the owner's stop is no failure of the command")
        XCTAssertEqual(line.why, "stopped by owner")
        XCTAssertNil(line.interrupted)
        XCTAssertFalse(header().entries.contains { $0.text.contains("run mail-1") }, "no feed, no banner")
        XCTAssertNotEqual(header().routineRun?.phase, .away, "the next run waits for its time, not at once")
    }

    /// The owner stops a step of a run that goes: a failure the command
    /// ends with after it is their stop, and a command that goes on to
    /// its end says what it found.
    func testAFailureAfterTheOwnerStoppedAStepIsTheirStop() async throws {
        let (desk, key) = try await awayRun()
        await desk.stoppedStep(key)
        commands.end("mail-1", RoutineCommandResult(outcome: .failed, report: "", why: "exit 143", log: "mail-1"))
        await eventually { !self.runs().isEmpty }
        let line = try XCTUnwrap(runs().last)
        XCTAssertEqual(line.outcome, .nothing)
        XCTAssertEqual(line.why, "stopped by owner")
    }

    func testACommandThatGoesOnPastAStoppedStepSaysWhatItFound() async throws {
        let (desk, key) = try await awayRun()
        await desk.stoppedStep(key)
        commands.end("mail-1", RoutineCommandResult(outcome: .nothing, report: "all green", log: "mail-1"))
        await eventually { !self.runs().isEmpty }
        let line = try XCTUnwrap(runs().last)
        XCTAssertEqual(line.outcome, .nothing)
        XCTAssertNil(line.why)
        XCTAssertEqual(line.report, "all green")
    }

    /// The condition taken off midway: the gate is read while the run goes.
    func testTheGateIsReadWhileARunGoes() async throws {
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(-30)))
        var needs = await desk.needsGate
        XCTAssertFalse(needs)
        await desk.tick(closed)
        needs = await desk.needsGate
        XCTAssertTrue(needs)
    }

    func testAnInterruptedRunEndsQuietlyWithTheNextWaiting() async throws {
        let due = start.addingTimeInterval(-30)
        let desk = try await makeTask(awayTask(next: due))
        await desk.gate(world(here: false), facts: closed)
        await desk.tick(RoutineTickFacts(windowOpen: false))
        XCTAssertEqual(commands.orders.map(\.id), ["mail-1"])
        XCTAssertEqual(commands.orders.first?.idle, true, "a run for while away asks for the idle class")
        let key = RunKey(project: project, run: "mail-1")
        await desk.interrupt(key, why: .yielded)
        await desk.gate(world(here: true), facts: closed)
        await desk.interrupt(key, why: .yielded)
        XCTAssertEqual(commands.killed, [5001], "no second stop")
        commands.end("mail-1", RoutineCommandResult(outcome: .failed, report: "", why: "signal 15", log: "mail-1"))
        await eventually { !self.runs().isEmpty }
        let line = try XCTUnwrap(runs().last)
        XCTAssertEqual(line.outcome, .nothing, "not failed exit 143")
        XCTAssertEqual(line.why, "yielded")
        XCTAssertEqual(line.interrupted, 1)
        await eventually { self.header().routineRun?.id == "mail-2" }
        XCTAssertEqual(header().routineRun?.phase, .away)
        XCTAssertEqual(header().routineRun?.due.timeIntervalSince1970 ?? 0, due.timeIntervalSince1970, accuracy: 1)
        XCTAssertFalse(header().entries.contains { $0.text.contains("run mail-1") }, "no feed")
    }

    func testDueWhileTheOwnerIsHereWaitsAndTheGateOpeningStartsItAtOnce() async throws {
        let desk = try await makeTask(awayTask(next: start.addingTimeInterval(-30)))
        await desk.tick(RoutineTickFacts(windowOpen: false))
        XCTAssertTrue(commands.orders.isEmpty)
        XCTAssertEqual(header().routineRun?.phase, .away)
        XCTAssertNil(header().routineNext)
        let wants = await desk.gate(world(here: true), facts: closed)
        XCTAssertTrue(wants, "a run waiting for the owner to go keeps the Mac from idle sleep")
        let onBattery = await desk.gate(world(here: true, mayHold: false), facts: closed)
        XCTAssertFalse(onBattery)
        await desk.gate(world(here: false), facts: closed)
        XCTAssertEqual(commands.orders.map(\.id), ["mail-1"], "not a minute later")
        XCTAssertEqual(header().routineRun?.phase, .command)
    }

    func testRunNowGoesForAWaitingRunWithoutTheIdleClass() async throws {
        let desk = try await makeTask(awayTask(next: start.addingTimeInterval(-30)))
        await desk.tick(RoutineTickFacts(windowOpen: false))
        let started = await desk.startNow(project: project, routineKey: .of("mail"), by: .owner, windowOpen: false)
        XCTAssertTrue(started)
        XCTAssertEqual(commands.orders.map(\.id), ["mail-1"])
        XCTAssertEqual(commands.orders.first?.idle, false)
        await desk.gate(world(here: true, hot: true, .pause), facts: closed)
        let standing = await desk.standing
        XCTAssertEqual(standing, [], "the owner's word waits for no idle spell")
    }

    func testWorkingTimeDoesNotGrowWhileARequestWaitsForAPlace() async throws {
        let desk = try await makeTask(commandTask(next: start.addingTimeInterval(-30)))
        let waiting = RoutineTickFacts(windowOpen: false, waitsForPlace: { _ in true })
        await desk.tick(waiting)
        for _ in 0..<15 {
            clock.pass(60)
            await desk.tick(waiting)
        }
        XCTAssertTrue(commands.killed.isEmpty, "fifteen minutes in the queue are no timeout")
        clock.sleep(3600)
        clock.pass(60)
        await desk.tick(RoutineTickFacts(windowOpen: false))
        XCTAssertTrue(commands.killed.isEmpty, "an hour asleep is no work")
        for _ in 0..<10 {
            clock.pass(60)
            await desk.tick(RoutineTickFacts(windowOpen: false))
        }
        XCTAssertEqual(commands.killed, [5001])
        XCTAssertEqual(runs().map(\.why), ["timeout"])
    }

    func testTheRunOwningACallerIsFoundAmongItsAncestors() async throws {
        let desk = try await makeTask(awayTask(next: start.addingTimeInterval(-30)))
        await desk.gate(world(here: false), facts: closed)
        await desk.tick(RoutineTickFacts(windowOpen: false))
        let root = ProcessIdentity(pid: 5001, startTime: 1, uid: 501)
        let other = ProcessIdentity(pid: 77, startTime: 1, uid: 501)
        let owner = await desk.runOwning(ancestry: [other, root])
        XCTAssertEqual(owner, RoutineRunOwner(
            project: project, routineKey: .of("mail"), title: "Почта", run: "mail-1", by: .schedule, whenAway: true,
            word: LoadRunWord(idle: true)))
        XCTAssertEqual(owner?.isAway, true)
        let none = await desk.runOwning(ancestry: [other])
        XCTAssertNil(none)
    }

    /// A command's first request on the load desk comes while its run is
    /// still being written (review of task 152, finding 3): the desk knows
    /// the run and how it began from its start, not from the header.
    func testARequestWhileTheRunIsWrittenIsTheRunsAsItBegan() async throws {
        let desk = try await makeTask(awayTask(next: start.addingTimeInterval(-30)))
        let asked = RunBox<RoutineRunOwner?>()
        let done = RunBox<Task<Void, Never>?>()
        commands.onStart = { started in
            let identity = started.identity!
            done.set(Task { asked.set(await desk.runOwning(ancestry: [identity])) })
        }
        await desk.gate(world(here: false), facts: closed)
        await desk.tick(RoutineTickFacts(windowOpen: false))
        await done.get()??.value
        XCTAssertEqual(asked.get() ?? nil, RoutineRunOwner(
            project: project, routineKey: .of("mail"), title: "Почта", run: "mail-1", by: .schedule, whenAway: true,
            word: LoadRunWord(idle: true)))
    }

    func testAWaitingRunIsNoRunGoingForTheGuards() {
        let doc = TrackerFormat.parse("""
            ---
            status: open
            runner: command
            when: away
            run: mail-1 schedule 2026-12-14T14:00:00+05:00 2026-12-14T14:00:40+05:00 away 2026-12-14T14:00:40+05:00
            ---
            """)
        let routine = TrackerItemRoutine(doc)
        XCTAssertEqual(routine?.isRunning, false)
        XCTAssertEqual(routine?.when, .away)
        XCTAssertNotNil(routine?.due)
        var going = doc
        going.set("run", "mail-1 schedule 2026-12-14T14:00:00+05:00 2026-12-14T14:00:40+05:00 command 2026-12-14T14:00:40+05:00")
        XCTAssertEqual(TrackerItemRoutine(going)?.isRunning, true)
        XCTAssertNil(TrackerItemRoutine(going)?.due)
    }
}

/// A value one task sets and another reads.
private final class RunBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value?
    func set(_ new: Value) { lock.withLock { value = new } }
    func get() -> Value? { lock.withLock { value } }
}

// MARK: - On events (task 383)

extension RoutineDeskTests {
    private func eventTask(_ extra: [String] = []) -> [String] {
        ["status: open", "rule: on low_power_mode:began,ended apart 10m", "runner: command", "command: tool/mail.sh",
         "limit: 10m", "runs: 0"] + extra
    }

    private func event(_ moment: RoutineMoment, _ kind: String = "low_power_mode") -> RoutineEvent {
        RoutineEvent(id: UUID().uuidString, kind: kind, moment: moment, at: clock.wall, source: "\(kind)@1")
    }

    private var eventsURL: URL { URL(fileURLWithPath: project + "/routine-events.json") }

    /// What waits in the file, as the next helper would read it.
    private func waiting() -> [String] {
        RoutineEventFile(url: eventsURL).book[project, .of("mail")]?.waiting.map(\.word) ?? []
    }

    /// The desk of the helper after this one, over the same tracker.
    private func nextDesk(_ trackers: (@Sendable () async throws -> TrackerDesk)? = nil) async -> RoutineDesk {
        let made = trackerDesk!, clock = clock!
        let desk = RoutineDesk(
            trackers: { _ in try await trackers?() ?? made }, commands: commands, window: window.port, prints: prints,
            eventsURL: eventsURL, clock: { clock.wall }, monotonic: { clock.monotonic }, zone: { [zone] in zone })
        await desk.refresh(project: project)
        return desk
    }

    private func told(_ order: RoutineCommandOrder?) throws -> [String] {
        let data = try XCTUnwrap(order?.events)
        guard case let .object(file) = try JSONDecoder().decode(JSONValue.self, from: data),
            case let .array(events)? = file["events"]
        else { return ["unreadable"] }
        return events.map { event in
            guard case let .object(fields) = event, case let .string(kind)? = fields["kind"],
                case let .string(moment)? = fields["moment"]
            else { return "unreadable" }
            return "\(kind):\(moment)" + (fields["over"] == .bool(true) ? " over" : "")
        }
    }

    func testAnEventRunsItsRoutineAtOnceAndOnce() async throws {
        let desk = try await makeTask(eventTask(), events: eventsURL)
        let other = await desk.happened([event(.began, "network_gone")])
        XCTAssertFalse(other, "nobody waits for it")
        let heard = await desk.happened([event(.began)])
        XCTAssertTrue(heard)
        await desk.decideOnEvents(closed)
        XCTAssertEqual(commands.orders.map(\.id), ["mail-1"])
        XCTAssertEqual(commands.orders.first?.event, "low_power_mode:began")
        XCTAssertEqual(try told(commands.orders.first), ["low_power_mode:began over"])
        XCTAssertEqual(header().routineRun?.by, .event)
        XCTAssertEqual(waiting(), [])

        // What comes while it runs is the next one's, after the interval.
        clock.pass(5)
        await desk.happened([event(.ended)])
        await desk.decideOnEvents(closed)
        XCTAssertEqual(commands.orders.count, 1)
        commands.end("mail-1", RoutineCommandResult(outcome: .nothing, report: "", log: "mail-1"))
        await runWritten()
        XCTAssertEqual(runs().first?.events?.map(\.moment), [.began])
        XCTAssertEqual(waiting(), ["low_power_mode:ended"])
        // The end is in the file a moment before the desk has read it back.
        var next: String?
        for _ in 0..<500 where next == nil {
            next = await desk.summary.first?.next
            if next == nil { try await Task.sleep(for: .milliseconds(10)) }
        }
        XCTAssertEqual(next, stamp(clock.wall.addingTimeInterval(600)))
        clock.pass(540)
        await desk.tick(closed)
        XCTAssertEqual(commands.orders.count, 1)
        clock.pass(60)
        await desk.tick(closed)
        XCTAssertEqual(commands.orders.map(\.id), ["mail-1", "mail-2"])
        XCTAssertEqual(commands.orders.last?.event, "low_power_mode:ended")
    }

    /// The end of a run is on the disk a moment before the desk has read it
    /// back: what happens right then still waits out the interval, and is not
    /// told with what the run before was for.
    func testAnEventAsARunEndsIsForTheNextOneAlone() async throws {
        let desk = try await makeTask(eventTask(), events: eventsURL)
        await desk.happened([event(.began)])
        await desk.decideOnEvents(closed)
        commands.end("mail-1", RoutineCommandResult(outcome: .nothing, report: "", log: "mail-1"))
        await runWritten()
        await desk.happened([event(.ended)])
        await desk.decideOnEvents(closed)
        XCTAssertEqual(commands.orders.map(\.id), ["mail-1"])
        clock.pass(600)
        await desk.tick(closed)
        XCTAssertEqual(commands.orders.map(\.id), ["mail-1", "mail-2"])
        XCTAssertEqual(try told(commands.orders.last), ["low_power_mode:ended"])
    }

    /// The whole way from the cycle's reading, with no base in it.
    func testAnIncidentOfTheCycleReachesItsRoutine() async throws {
        func input(_ lowPower: Bool) throws -> RuleInput {
            RuleInput(
                host: try HostSample(
                    capturedAt: clock.wall, cpuPercent: MachineCPUShare(percent: 0), memoryUsedBytes: 0,
                    memoryTotalBytes: 1, memoryPressure: .normal, diskFreeBytes: 500 << 30, diskFreePercent: 50),
                swapGrowthBytesInLastFiveMinutes: nil, newProcessCountInLastTwoMinutes: nil, agents: nil,
                lowPowerMode: lowPower, monotonicTime: clock.monotonic)
        }
        let desk = try await makeTask(eventTask(), events: eventsURL)
        let quiet = await desk.observe([try input(false)])
        XCTAssertFalse(quiet)
        clock.pass(5)
        let heard = await desk.observe([try input(true)])
        XCTAssertTrue(heard)
        await desk.decideOnEvents(closed)
        XCTAssertEqual(try told(commands.orders.first), ["low_power_mode:began"], "it stands")
        // The helper after this one knows what is open.
        let next = await nextDesk()
        clock.pass(5)
        let again = await next.observe([try input(true)])
        XCTAssertFalse(again)
    }

    /// The owner turned the watching off: whether it is over nobody knows
    /// (review of task 383, finding 8).
    func testWhatIsWatchedNoMoreIsNotSaidToBeOver() async throws {
        func input(_ lowPower: Bool, off: Bool = false) throws -> RuleInput {
            RuleInput(
                host: try HostSample(
                    capturedAt: clock.wall, cpuPercent: MachineCPUShare(percent: 0), memoryUsedBytes: 0,
                    memoryTotalBytes: 1, memoryPressure: .normal, diskFreeBytes: 500 << 30, diskFreePercent: 50),
                swapGrowthBytesInLastFiveMinutes: nil, newProcessCountInLastTwoMinutes: nil, agents: nil,
                lowPowerMode: lowPower, monotonicTime: clock.monotonic,
                sensitivities: off ? ["low_power_mode": .off] : [:])
        }
        let desk = try await makeTask(eventTask(), events: eventsURL)
        _ = await desk.observe([try input(true)])
        clock.pass(5)
        _ = await desk.observe([try input(true, off: true)])
        await desk.decideOnEvents(closed)
        XCTAssertEqual(try told(commands.orders.first), ["low_power_mode:began"])
        commands.end("mail-1", RoutineCommandResult(outcome: .nothing, report: "", log: "mail-1"))
        await runWritten()

        // Watched again, it is seen to end.
        clock.pass(5)
        _ = await desk.observe([try input(true)])
        clock.pass(5)
        _ = await desk.observe([try input(false)])
        clock.pass(600)
        await desk.tick(closed)
        XCTAssertEqual(
            try told(commands.orders.last), ["low_power_mode:began over", "low_power_mode:ended"])
    }

    /// Nor does a run that opened and waited for the owner to go hide why it
    /// does not start (review of task 383, finding 10).
    func testARunWaitingForTheOwnerToGoSaysWhyItCannotBegin() async throws {
        let first = try await makeTask(eventTask(["when: away"]), events: eventsURL)
        await first.gate(world(here: true), facts: closed)
        await first.happened([event(.began)])
        await first.decideOnEvents(closed)
        XCTAssertEqual(header().routineRun?.phase, .away)
        let once = RefuseOnce(), made = trackerDesk!
        let desk = await nextDesk { try await once.apply(made) }
        await desk.adopt()
        await desk.gate(world(here: false), facts: closed)
        XCTAssertEqual(header().routineRun?.phase, .away)
        XCTAssertEqual(commands.orders, [])
        let refused = await desk.summary.first
        XCTAssertNotNil(refused?.notWritten)
        clock.pass(60)
        await desk.tick(closed)
        XCTAssertEqual(commands.orders.map(\.id), ["mail-1"])
        let begun = await desk.summary.first
        XCTAssertNil(begun?.notWritten)
    }

    /// A full disk: the command it may be there to clean is not killed
    /// midway, it is not started, and what happened waits.
    func testABeginThatCannotBeWrittenStartsNothingAndLosesNothing() async throws {
        _ = try await makeTask(eventTask(), events: eventsURL)
        let once = RefuseOnce(), made = trackerDesk!
        let desk = await nextDesk { try await once.apply(made) }
        await desk.happened([event(.began)])
        await desk.decideOnEvents(closed)
        XCTAssertEqual(commands.orders, [])
        XCTAssertNil(header().routineRun)
        XCTAssertEqual(waiting(), ["low_power_mode:began"])
        let refused = await desk.summary.first
        XCTAssertNotNil(refused?.notWritten)
        clock.pass(60)
        await desk.tick(closed)
        XCTAssertEqual(commands.orders.map(\.event), ["low_power_mode:began"])
        XCTAssertEqual(commands.killed, [])
        let written = await desk.summary.first
        XCTAssertNil(written?.notWritten)
    }

    /// Git refuses what the disk already has: the run is begun all the same.
    func testABeginGitWouldNotCommitIsBegun() async throws {
        let desk = try await makeTask(eventTask(), events: eventsURL)
        let lock = tracker.parentPath + "/.git/index.lock"
        XCTAssertTrue(fm.createFile(atPath: lock, contents: nil))
        await desk.happened([event(.began)])
        await desk.decideOnEvents(closed)
        XCTAssertEqual(header().routineRun?.id, "mail-1")
        XCTAssertEqual(commands.orders.map(\.id), ["mail-1"])
        try fm.removeItem(atPath: lock)
        clock.pass(60)
        await desk.tick(closed)
        XCTAssertEqual(commands.orders.count, 1)
        commands.end("mail-1", RoutineCommandResult(outcome: .found, report: "готово", log: "mail-1"))
        await runWritten()
        XCTAssertEqual(runs().map(\.report), ["готово"])
    }

    /// The helper fell between taking the events and writing the begin.
    func testEventsOfARunNeverBegunComeBack() async throws {
        _ = try await makeTask(eventTask(), events: eventsURL)
        let file = RoutineEventFile(url: eventsURL)
        file.book.hear(event(.began), project: project, key: .of("mail"), rule: "on low_power_mode:began,ended apart 10m")
        file.book.take(project: project, key: .of("mail"), run: "mail-1", streak: 1)
        file.save()
        let desk = await nextDesk()
        XCTAssertEqual(waiting(), ["low_power_mode:began"])
        await desk.tick(closed)
        XCTAssertEqual(commands.orders.map(\.event), ["low_power_mode:began"])
    }

    /// It fell after the begin and before the command: the run is over, and
    /// the second try has what it was for.
    func testARunWhoseHelperFellIsTriedAgainWithItsEvents() async throws {
        let desk = try await makeTask(eventTask(), events: eventsURL)
        await desk.happened([event(.began)])
        await desk.decideOnEvents(closed)
        let next = await nextDesk()
        await next.adopt()
        await next.tick(closed)
        XCTAssertEqual(runs().map(\.why), ["helper restarted"])
        XCTAssertEqual(header().routineAttempt, 2)
        clock.pass(600)
        await next.tick(closed)
        XCTAssertEqual(commands.orders.map(\.id), ["mail-1", "mail-2"])
        XCTAssertEqual(commands.orders.last?.event, "low_power_mode:began")
    }

    func testAPauseLetsWhatWaitsGo() async throws {
        let desk = try await makeTask(eventTask(), events: eventsURL)
        await desk.happened([event(.began)])
        XCTAssertEqual(waiting(), ["low_power_mode:began"])
        _ = try await trackerDesk.apply(.routine(key: .of("mail"), change: .pause))
        await desk.refresh(project: project)
        XCTAssertEqual(waiting(), [])
        let heard = await desk.happened([event(.ended)])
        XCTAssertFalse(heard, "a paused one hears nothing")
        await desk.decideOnEvents(closed)
        XCTAssertEqual(commands.orders, [])
    }

    func testARunByHandTakesWhatWaits() async throws {
        let desk = try await makeTask(eventTask(), events: eventsURL)
        await desk.happened([event(.began)])
        let started = await desk.startNow(project: project, routineKey: .of("mail"), by: .owner, windowOpen: false)
        XCTAssertTrue(started)
        XCTAssertEqual(commands.orders.map(\.event), ["low_power_mode:began"])
        XCTAssertEqual(waiting(), [])
    }

    func testTheRowSaysWhatItsRoutineNeverHears() async throws {
        let desk = try await makeTask(eventTask(), events: eventsURL)
        let isOnEvents = await desk.isOnEvents
        XCTAssertTrue(isOnEvents)
        await desk.hear(nothingOf: ["low_power_mode": .notHere, "network_gone": .off])
        let row = await desk.summary.first
        XCTAssertEqual(row?.deaf, ["low_power_mode": .notHere])
    }
}
