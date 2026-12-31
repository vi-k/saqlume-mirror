import Foundation
import XCTest

@testable import SaqlumeCore

/// The desk of reviews (task 390): programs started for the header's
/// `review_run`, their ends written into the task, the next one when one
/// falls, the wait, the owner's stop and the helper after this one. The
/// programs are stand-ins: a case ends them with what a program leaves.
final class ReviewDeskTests: XCTestCase {
    private var project = ""
    private var runs: String { project + "-runs" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let a = TrackerAgent(holder: "claude A", author: "session a")
    private let clocks = Clocks()

    private var workflow = ReviewDeskTests.workflow()

    private static func workflow(_ more: String = "") -> TrackerWorkflowChoice {
        let text = """
            # Task

            ## Build {id: build}
            Build it.

            ## Review {id: review, rounds: 3, findings}
            Review it.

            ## Acceptance {id: acceptance, gate}
            Hand it over.

            """ + more
        guard case let .success(parsed) = TrackerWorkflow.parse(text) else { fatalError("no workflow") }
        return TrackerWorkflowChoice(workflow: parsed, origin: .project, files: [], standardIsNewer: false)
    }

    private static let codex = ReviewAgent(vendor: .codex, model: "gpt-6.3", effort: "high")
    private static let claude = ReviewAgent(vendor: .claude, model: "opus", effort: "high")

    override func setUpWithError() throws {
        project = testTemporaryRoot + "/sl-rd-" + String(UUID().uuidString.prefix(8).lowercased())
        try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? fm.removeItem(atPath: project)
        try? fm.removeItem(atPath: runs)
        super.tearDown()
    }

    // MARK: A round

    func testARoundGoesFromTheReviewerToTheJudgeAndTheSessionHearsTheResult() async throws {
        let (flow, desk, commands, said) = try await begun()
        let first = try XCTUnwrap(commands.started.first)
        XCTAssertTrue(first.command.contains("exec codex exec"), first.command)
        XCTAssertTrue(first.command.contains("-m gpt-6.3"), first.command)
        XCTAssertTrue(first.command.contains("mcp_servers.saqlume.enabled=false"), first.command)
        XCTAssertEqual(first.project, project)
        let folder = commands.folder(project: project, owner: "1") + "/review-" + first.id
        let briefFolder = try await flow.work().brief.folder
        XCTAssertEqual(
            try String(contentsOfFile: folder + "/request", encoding: .utf8),
            TrackerBrief.line(path: project + "/.saqlume/tracker/" + briefFolder + "/brief.md", language: .ru) + "\n")
        // Outside git it reads the project in place.
        XCTAssertTrue(first.command.contains("--skip-git-repo-check"), first.command)

        // Its holder waits for the review, not for the owner.
        await desk.refresh(project: project)
        let holders = await desk.holders
        XCTAssertEqual(holders, ["claude a"])

        let reviewerBrief = try await flow.work().brief.id
        commands.end(first.id, code: 0, answer: ReviewFlow.report(reviewerBrief, ["Счёт врёт"]))
        try await until { commands.started.count == 2 }
        let judge = commands.started[1]
        XCTAssertTrue(judge.command.contains("exec claude -p"), judge.command)
        let phase = try await flow.work().run.phase
        XCTAssertEqual(phase, .judge)
        XCTAssertFalse(fm.fileExists(atPath: folder), "the reviewer's folder goes")

        let judgeBrief = try await flow.work().brief.id
        let report = ReviewFlow.judgement(
            judgeBrief,
            [TrackerFinding(title: "Счёт врёт", verdict: .defect, rule: nil, fate: .fix, severity: .important)])
        commands.end(judge.id, code: 0, answer: Self.claudeAnswer(report))
        try await until { said.texts.count == 1 }
        XCTAssertTrue(
            said.texts[0].contains("the review of task 1, round 1 of stage review, is judged: defects 1 important"),
            said.texts[0])
        try await until { self.header("review_run") == nil }
        await desk.refresh(project: project)
        let after = await desk.holders
        XCTAssertEqual(after, [])
        XCTAssertTrue(feed().contains("findings of round 1 at stage review by Saqlume: codex"), feed())
        let goingCount = await desk.goingCount
        XCTAssertEqual(goingCount, 0)
    }

    func testAReportThatDoesNotReadPutsTheNextReviewerToIt() async throws {
        let (_, desk, commands, _) = try await begun()
        defer { withExtendedLifetime(desk) {} }
        commands.end(commands.started[0].id, code: 0, answer: "Отчёт без задания и таблицы.")
        try await until { commands.started.count == 2 }
        XCTAssertTrue(commands.started[1].command.contains("exec claude -p"), commands.started[1].command)
        XCTAssertTrue(feed().contains("reviewer codex gpt-6.3 high out: bad_report: no_id"), feed())
        // Its folder goes, and the log the bar opens says why.
        let log = commands.folder(project: project, owner: "1") + "/\(commands.started[0].id).log"
        XCTAssertEqual(commands.noted.map(\.log), [log])
        XCTAssertTrue(
            commands.noted[0].line.hasPrefix("codex gpt-6.3 high is out: bad_report: no_id"), commands.noted[0].line)
        // With nobody left the last log is the one the bar has: it says both.
        commands.end(commands.started[1].id, code: 1, answer: #"{"is_error":true,"result":"API Error: 500"}"#)
        try await until { commands.noted.count == 3 }
        XCTAssertEqual(
            Set(commands.noted.suffix(2).map(\.log)),
            [commands.folder(project: project, owner: "1") + "/\(commands.started[1].id).log"])
        XCTAssertTrue(commands.noted[1].line.hasPrefix("codex gpt-6.3 high is out: bad_report"), commands.noted[1].line)
        XCTAssertEqual(commands.noted[2].line, "claude opus high is out: crashed: API Error: 500")
    }

    func testAProgramThatDoesNotStartPutsTheNextToIt() async throws {
        let (_, desk, commands, _) = try await begun(refusing: 1)
        defer { withExtendedLifetime(desk) {} }
        XCTAssertEqual(commands.started.count, 1)
        XCTAssertTrue(commands.started[0].command.contains("exec claude -p"), commands.started[0].command)
        XCTAssertTrue(feed().contains("reviewer codex gpt-6.3 high out: crashed: its program could not be started"), feed())
        XCTAssertEqual(
            try fm.contentsOfDirectory(atPath: commands.folder(project: project, owner: "1")),
            ["review-" + commands.started[0].id], "the refused one's folder goes")
    }

    // MARK: Nobody left

    func testWithBothOutTheReviewWaitsForTheLimitAndStartsByItself() async throws {
        let back = clocks.wall.addingTimeInterval(3600)
        let (flow, desk, commands, said) = try await begun(backAt: [.codex: back])
        // codex's limit spent at the start: claude went first.
        XCTAssertTrue(commands.started[0].command.contains("exec claude -p"), commands.started[0].command)
        commands.end(commands.started[0].id, code: 1, answer: #"{"is_error":true,"result":"API Error: 500"}"#)
        try await until { said.texts.count == 1 }
        XCTAssertTrue(said.texts[0].contains("the review of task 1 waits: nobody can review now"), said.texts[0])
        XCTAssertTrue(said.texts[0].contains("by itself at"), said.texts[0])
        let phase = try await flow.work().run.phase
        XCTAssertEqual(phase, .waiting)
        XCTAssertTrue(feed().contains("reviewer claude opus high out: crashed: API Error: 500"), feed())

        // The session heard of the wait: it stands as any other.
        await desk.refresh(project: project)
        let waiting = await desk.holders
        XCTAssertEqual(waiting, [])

        // Told once.
        await desk.tick()
        XCTAssertEqual(said.texts.count, 1)
        // The limit is back.
        clocks.advance(3601)
        await desk.tick()
        try await until { commands.started.count == 2 }
        XCTAssertTrue(commands.started[1].command.contains("exec codex exec"), commands.started[1].command)
    }

    // MARK: The owner

    func testTheOwnerStopsTheProgramAndBeginsItAgain() async throws {
        let (flow, desk, commands, said) = try await begun()
        try await desk.stop(project: project, number: 1)
        XCTAssertEqual(commands.stopped.count, 1)
        let phase = try await flow.work().run.phase
        XCTAssertEqual(phase, .stopped)
        // The stopped program's end writes nothing.
        commands.end(commands.started[0].id, code: 143, answer: nil)
        try await until { said.texts.count == 1 }
        XCTAssertTrue(said.texts[0].contains("the owner stopped the review of task 1"), said.texts[0])
        let phase2 = try await flow.work().run.phase
        XCTAssertEqual(phase2, .stopped)

        try await desk.again(project: project, number: 1)
        try await until { commands.started.count == 2 }
        let phase3 = try await flow.work().run.phase
        XCTAssertEqual(phase3, .reviewer)
        XCTAssertTrue(feed().contains("review asked again by the owner"), feed())
    }

    func testAReviewThatIsGoneStopsItsProgram() async throws {
        let (flow, desk, commands, _) = try await begun()
        _ = try await flow.desk.apply(
            .returnToStage(number: 1, stage: "build", text: nil, workflow: workflow))
        await desk.refresh(project: project)
        XCTAssertEqual(commands.stopped.count, 1)
        commands.end(commands.started[0].id, code: 143, answer: nil)
        try await until { await desk.goingCount == 0 }
        XCTAssertNil(header("review_run"))
        XCTAssertEqual(commands.started.count, 1)
    }

    /// saqlume removed: nobody is left to stop a review later, and the review
    /// itself waits in its task for a helper set up again (task 640).
    func testRemovingTheAppStopsTheProgramAndLeavesTheReviewToBeginAnew() async throws {
        let (flow, desk, commands, said) = try await begun()
        await desk.stopAll(grace: 0)
        XCTAssertEqual(commands.stopped.count, 1)
        commands.end(commands.started[0].id, code: 143, answer: nil)
        try await until { await desk.goingCount == 0 }
        let run = try await flow.work().run
        XCTAssertEqual(run.phase, .reviewer, "the stop is not the review's end")
        XCTAssertEqual(said.texts, [])
        XCTAssertEqual(commands.started.count, 1)

        await desk.refresh(project: project)
        try await until { commands.started.count == 2 }
        XCTAssertEqual(commands.started[1].id, run.id, "the same review, begun anew")
    }

    /// Only the removal stops it: a helper that stops for any other reason
    /// leaves the program to the one after it.
    func testTheHelperStopsItsReviewsForTheRemovalAlone() async throws {
        for removed in [true, false] {
            let (_, desk, commands, _) = try await begun()
            let fixture = try DaemonFixture(processes: [[]])
            defer { fixture.remove() }
            let running = try await fixture.start()
            await running.daemon.standIn(desk)
            if removed { _ = try await running.daemon.handle(HelperRouteRequest.removeIntegrations) }

            await running.runtime.shutdown()

            XCTAssertEqual(commands.stopped.count, removed ? 1 : 0, "removed: \(removed)")
            try? fm.removeItem(atPath: project)
            try? fm.removeItem(atPath: runs)
            try setUpWithError()
        }
    }

    // MARK: Sleep and silence

    func testAProgramTheMacCutOffGoesOnceMoreThenTheNext() async throws {
        let (_, desk, commands, _) = try await begun()
        clocks.sleep(7200)
        await desk.tick()
        commands.end(commands.started[0].id, code: 1, answer: nil, lastLine: "connection reset")
        try await until { commands.started.count == 2 }
        XCTAssertTrue(commands.started[1].command.contains("exec codex exec"), "the same once more")
        XCTAssertTrue(feed().contains("reviewer codex gpt-6.3 high started again on brief"), feed())
        // Cut off again: the next one goes.
        clocks.sleep(7200)
        await desk.tick()
        commands.end(commands.started[1].id, code: 1, answer: nil, lastLine: "connection reset")
        try await until { commands.started.count == 3 }
        XCTAssertTrue(commands.started[2].command.contains("exec claude -p"), commands.started[2].command)
    }

    func testAProgramSilentPastItsPatienceIsStoppedAndTheNextGoes() async throws {
        let (_, desk, commands, _) = try await begun()
        clocks.advance(ReviewBook.patience + 1)
        await desk.tick()
        XCTAssertEqual(commands.stopped.count, 1)
        commands.end(commands.started[0].id, code: 143, answer: nil)
        try await until { commands.started.count == 2 }
        XCTAssertTrue(feed().contains("reviewer codex gpt-6.3 high out: silent"), feed())
    }

    // MARK: The helper after

    func testTheNextHelperWritesAnEndTheOneBeforeDidNot() async throws {
        let (flow, _, commands, _) = try await begun()
        let order = commands.started[0]
        let brief = try await flow.work().brief.id
        // This helper went before the program ended; its answer lies in the
        // folder.
        commands.write(order.id, answer: ReviewFlow.report(brief, []))
        let next = Commands(root: runs)
        next.keptOrders = [
            RoutineRunOrder(
                project: project, number: 1, title: "", id: order.id, shell: "/bin/sh", command: order.command,
                log: "", boot: nil)
        ]
        next.adoption[order.id] = .ended(
            RoutineCommandResult(outcome: .nothing, report: "", log: order.id, code: 0), nil)
        let said = Said()
        // A folder nobody's: its helper went before it was taken away.
        let orphan = next.folder(project: project, owner: "7") + "/review-gone"
        try fm.createDirectory(atPath: orphan, withIntermediateDirectories: true)
        let desk = makeDesk(commands: next, said: said)
        await desk.adopt()
        try await until { said.texts.count == 1 }
        XCTAssertTrue(said.texts[0].contains("is judged: no findings"), said.texts[0])
        XCTAssertEqual(next.forgotten, [order.id])
        XCTAssertFalse(fm.fileExists(atPath: orphan))
        XCTAssertFalse(fm.fileExists(atPath: next.folder(project: project, owner: "1") + "/review-" + order.id))
    }

    // A word that did not go (a draft in the console, the window closed)
    // goes at a later tick; the result's key stays till then.
    func testAWordThatDidNotGoGoesAtALaterTick() async throws {
        let (flow, desk, commands, said) = try await begun()
        said.refusing = 2
        commands.end(commands.started[0].id, code: 0, answer: ReviewFlow.report(try await flow.work().brief.id, []))
        try await until { said.tries == 1 }
        XCTAssertEqual(header("review_run")?.contains("judged"), true)
        var holders = await desk.holders
        XCTAssertEqual(holders.count, 1)
        // Not for a while now: the review holds the session no more.
        said.answer = .unheard
        try await until {
            if said.tries < 2 { await desk.tick() }
            return self.header("review_run")?.contains("unheard=1") == true
        }
        XCTAssertEqual(said.tries, 2)
        XCTAssertEqual(header("review_run")?.contains("judged"), true)
        await desk.refresh(project: project)
        holders = await desk.holders
        XCTAssertEqual(holders, [])
        let unheard = await desk.unheard
        XCTAssertEqual(unheard, [ReviewHearers(holder: a.holder, lead: nil)])
        try await until {
            await desk.tick()
            return self.header("review_run") == nil
        }
        XCTAssertEqual(said.texts.count, 1)
    }

    /// The window may type for as long as a console makes it wait: the
    /// helper's cycle, whose tick this is, goes on.
    func testATickDoesNotWaitForTheWordsToGo() async throws {
        let (flow, desk, commands, said) = try await begun()
        said.refusing = 1
        commands.end(commands.started[0].id, code: 0, answer: ReviewFlow.report(try await flow.work().brief.id, []))
        try await until { said.tries == 1 }
        said.holding = true
        // Else a tick that waits for the words would wait for ever.
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            said.holding = false
        }
        try await until {
            if said.tries < 2 { await desk.tick() }
            return said.tries == 2
        }
        await desk.tick()
        XCTAssertTrue(said.holding, "the tick waited for the window")
        XCTAssertEqual(said.tries, 2, "asked once while it types")
        said.holding = false
        try await until { self.header("review_run") == nil }
    }

    func testTheNextHelperStopsAProgramWhoseReviewIsGone() async throws {
        let (_, _, commands, _) = try await begun()
        let order = commands.started[0]
        let next = Commands(root: runs)
        next.keptOrders = [
            RoutineRunOrder(
                project: project, number: 1, title: "", id: "another", shell: "/bin/sh", command: order.command,
                log: "", boot: nil)
        ]
        let desk = makeDesk(commands: next, said: Said())
        await desk.adopt()
        XCTAssertEqual(next.forgotten, ["another"])
        XCTAssertEqual(next.started.count, 0)
    }

    // MARK: Another repository of the project (task 469)

    /// The clone is of the repository the commit is in; with the commit in
    /// none any more, the review says so and waits, and starts nothing.
    func testTheCloneIsOfTheRepositoryWithTheCommit() async throws {
        try XCTSkipIf(TrackerHistory.git() == nil, "no git on this machine")
        let app = try ChangeRepo(), api = try ChangeRepo()
        defer {
            app.remove()
            api.remove()
        }
        app.write(".saqlume/tracker/\n", ".gitignore")
        app.commit("the app")
        api.write("api\n", "s")
        api.commit("the api")
        let copy = api.worktree("w")
        api.write("price\n", "p", in: copy)
        let head = api.commit("the price", in: copy)
        project = app.project
        workflow = Self.workflow("\n# Repositories\n\n- \(api.project) {main: main}\n")

        let (_, _, commands, _) = try await begun(of: copy)
        let command = try XCTUnwrap(commands.started.first?.command)
        XCTAssertTrue(command.contains("--no-checkout \(api.project) "), command)
        XCTAssertTrue(command.contains(head), command)

        workflow = Self.workflow()
        let after = Commands(root: runs)
        let desk = makeDesk(commands: after, said: Said())
        await desk.refresh(project: project)
        XCTAssertEqual(after.started.count, 0)
        XCTAssertTrue(header("review_run")?.contains("wait") ?? false, header("review_run") ?? "none")
    }

    // MARK: Helpers

    /// Task 1 on review with its round open, the review begun by the
    /// session and its first program started by the desk.
    private func begun(backAt: [AgentVendor: Date] = [:], refusing: Int = 0, of folder: String? = nil) async throws
        -> (ReviewFlow, ReviewDesk, Commands, Said)
    {
        let clock = clocks
        let tracker = TrackerDesk(
            project: project, clock: { clock.wall }, zone: zone, isLive: { _ in true }, language: { .ru })
        _ = try await tracker.apply(.create)
        _ = try await tracker.apply(.addTask(epic: nil, title: "Задача", body: nil, after: nil))
        let text = "---\ntitle: Задача\nstatus: working\nsession: \(a.holder)\nmode: interactive\nworkflow: 1\n"
            + "stage: review\nentered: build, review\nrounds: review 1\nreviewed: review 0\n---\nBody.\n"
        try text.write(toFile: project + "/.saqlume/tracker/1-zadacha/task.md", atomically: false, encoding: .utf8)
        await tracker.rescan()
        let flow = ReviewFlow(desk: tracker, by: a, folder: folder ?? project, workflow: workflow)
        let reviewer: ReviewStep = ReviewBook.next(
            [Self.codex, Self.claude], out: [], now: clocks.wall, backAt: { backAt[$0] })
        _ = try await tracker.apply(flow.start(reviewer: reviewer))
        self.tracker = tracker
        let commands = Commands(root: runs)
        commands.refusing = refusing
        let said = Said()
        let desk = makeDesk(commands: commands, said: said, backAt: backAt)
        await desk.refresh(project: project)
        XCTAssertEqual(commands.started.count, 1)
        return (flow, desk, commands, said)
    }

    private var tracker: TrackerDesk?

    private func makeDesk(commands: Commands, said: Said, backAt: [AgentVendor: Date] = [:]) -> ReviewDesk {
        let workflow = workflow
        let clock = clocks
        let project = project
        let tracker = self.tracker
        return ReviewDesk(
            trackers: { asked in
                guard asked == project, let tracker else { throw TrackerRefusal.notAProject }
                return tracker
            },
            commands: commands,
            port: ReviewPort(
                workflow: { _ in workflow },
                candidates: { _, _ in
                    ReviewCandidates(reviewers: [Self.codex, Self.claude], judges: [Self.claude, Self.codex])
                },
                language: { .ru }, backAt: { vendor, _ in backAt[vendor].flatMap { $0 > clock.wall ? $0 : nil } },
                login: { _, _ in .unnamed }, mcpServers: { ["saqlume"] }, briefCopy: { _, _, _, source in source },
                runBinary: { nil }, tell: { _, telling in
                    let went = said.add(telling.text)
                    while said.holding { try? await Task.sleep(nanoseconds: 10_000_000) }
                    return went ? .heard : said.answer
                }),
            clock: { clock.wall }, monotonic: { clock.monotonic },
            zone: { TimeZone(identifier: "Asia/Yekaterinburg")! })
    }

    private func header(_ key: String) -> String? {
        let text = (try? String(contentsOfFile: project + "/.saqlume/tracker/1-zadacha/task.md", encoding: .utf8)) ?? ""
        return TrackerFormat.parse(text).nonEmpty(key)
    }

    private func feed() -> String {
        (try? String(contentsOfFile: project + "/.saqlume/tracker/1-zadacha/task.md", encoding: .utf8)) ?? ""
    }

    private static func claudeAnswer(_ result: String) -> String {
        let object: [String: Any] = ["type": "result", "is_error": false, "result": result]
        return String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    /// Waits for [condition]: an end is written by a task of its own.
    private func until(
        _ condition: @escaping () async throws -> Bool, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        for _ in 0..<500 {
            if try await condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("never came", file: file, line: line)
    }
}

/// The two clocks of a case: the wall's and the monotonic one, which the
/// Mac's sleep stops.
private final class Clocks: @unchecked Sendable {
    private let lock = NSLock()
    private var wallNow = ISO8601DateFormatter().date(from: "2026-12-17T10:40:00Z")!
    private var monotonicNow: TimeInterval = 1_000

    var wall: Date { lock.withLock { wallNow } }
    var monotonic: TimeInterval { lock.withLock { monotonicNow } }

    func advance(_ seconds: TimeInterval) {
        lock.withLock {
            wallNow += seconds
            monotonicNow += seconds
        }
    }

    func sleep(_ seconds: TimeInterval) { lock.withLock { wallNow += seconds } }
}

/// What the sessions were told.
private final class Said: @unchecked Sendable {
    private let lock = NSLock()
    private var said: [String] = []
    private var tried = 0
    /// How many words to refuse first, as a console with a draft does.
    var refusing: Int {
        get { lock.withLock { refused } }
        set { lock.withLock { refused = newValue } }
    }
    private var refused = 0
    /// Whether the window types on.
    var holding: Bool {
        get { lock.withLock { held } }
        set { lock.withLock { held = newValue } }
    }
    private var held = false
    /// What a refusal answers.
    var answer: ReviewHearing {
        get { lock.withLock { answered } }
        set { lock.withLock { answered = newValue } }
    }
    private var answered = ReviewHearing.notYet
    var texts: [String] { lock.withLock { said } }
    var tries: Int { lock.withLock { tried } }

    func add(_ text: String) -> Bool {
        lock.withLock {
            tried += 1
            if refused > 0 {
                refused -= 1
                return false
            }
            said.append(text)
            return true
        }
    }
}

/// The runner standing in: it starts nothing, and a case ends its programs.
private final class Commands: ReviewCommandPort, @unchecked Sendable {
    let root: String
    private let lock = NSLock()
    private var startedOrders: [RoutineCommandOrder] = []
    private var ends: [String: @Sendable (RoutineCommandResult) -> Void] = [:]
    private var stops: [ProcessIdentity] = []
    private var forgot: [String] = []
    private var notes: [(line: String, log: String)] = []
    var keptOrders: [RoutineRunOrder] = []
    /// How many starts to refuse first.
    var refusing = 0
    var adoption: [String: RoutineAdoption] = [:]

    init(root: String) { self.root = root }

    var started: [RoutineCommandOrder] { lock.withLock { startedOrders } }
    var stopped: [ProcessIdentity] { lock.withLock { stops } }
    var forgotten: [String] { lock.withLock { forgot } }
    var noted: [(line: String, log: String)] { lock.withLock { notes } }

    func folder(project: String, owner: String) -> String { root + "/project/\(owner)" }

    func start(_ order: RoutineCommandOrder, ended: @escaping @Sendable (RoutineCommandResult) -> Void)
        -> RoutineCommandStart?
    {
        lock.withLock {
            if refusing > 0 {
                refusing -= 1
                return nil
            }
            startedOrders.append(order)
            ends[order.id] = ended
            return RoutineCommandStart(
                pid: Int32(startedOrders.count),
                identity: ProcessIdentity(pid: Int32(startedOrders.count), startTime: 1, uid: 501), log: "")
        }
    }

    /// The program's answer laid as it leaves it.
    func write(_ id: String, answer: String) {
        fm.createFile(atPath: folder(project: "", owner: "1") + "/review-" + id + "/answer", contents: Data(answer.utf8))
    }

    private let fm = FileManager.default

    /// Program [id] ends with [code], having left [answer].
    func end(_ id: String, code: Int32, answer: String?, lastLine: String = "") {
        if let answer { write(id, answer: answer) }
        let ended = lock.withLock { ends[id] }
        ended?(RoutineCommandResult(outcome: code == 0 ? .nothing : .failed, report: lastLine, log: id, code: code))
    }

    @discardableResult
    func stop(_ identity: ProcessIdentity, grace: TimeInterval) -> Set<ProcessIdentity> {
        lock.withLock { stops.append(identity) }
        return [identity]
    }

    func running(_ identity: ProcessIdentity) -> Bool { true }
    func note(_ line: String, log: String) { lock.withLock { notes.append((line, log)) } }
    func kept() -> [RoutineRunOrder] { keptOrders }

    func adopt(_ order: RoutineRunOrder, ended: @escaping @Sendable (RoutineCommandResult) -> Void) -> RoutineAdoption {
        lock.withLock { ends[order.id] = ended }
        return adoption[order.id] ?? .ended(RoutineCommandResult(outcome: .failed, report: "", log: order.id), nil)
    }

    func going(_ order: RoutineRunOrder) -> RoutineRunStarted? { nil }
    func isBusy(project: String, owner: String) -> Bool { false }
    func remember(_ memory: RoutineRunMemory, project: String, owner: String, id: String) {}
    func forget(project: String, owner: String, id: String) { lock.withLock { forgot.append(id) } }
}

extension LiveHelperDaemon {
    /// The desk a case watches in the place of the helper's own.
    fileprivate func standIn(_ desk: ReviewDesk) { trackerState.review = desk }
}
