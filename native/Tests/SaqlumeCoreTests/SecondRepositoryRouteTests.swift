import Foundation
import XCTest

@testable import SaqlumeCore

/// A project of two repositories (task 469), end to end through a running
/// daemon: the tracker lies in `app`, and tasks are done in `app` or in
/// `api`, whose main clone stands on a branch of somebody's and whose work
/// comes to `develop`.
final class SecondRepositoryRouteTests: XCTestCase {
    private var app: ChangeRepo!
    private var api: ChangeRepo!
    /// A working copy of `api` from `develop`.
    private var copy: String!
    private var fixture: DaemonFixture!
    private var running: RunningDaemon!

    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let claude = "/private/home/.local/share/claude/versions/2.1.300"
    private static let window = process(7_171, 1, DaemonFixture.windowPath, "saqlume")
    private static let script = process(4_142, 4_141, "/usr/bin/python3", "python3")
    private static let secondScript = process(4_344, 4_343, "/usr/bin/python3", "python3")
    private static let windowCaller = RequestContext(callerIdentity: window.identity)
    private static let sessionCaller = RequestContext(callerIdentity: script.identity)
    private static let secondCaller = RequestContext(callerIdentity: secondScript.identity)

    private static func process(
        _ pid: Int32, _ parent: Int32, _ path: String, _ name: String, cwd: String = "/private/project"
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(
                pid: pid, startTime: UInt64(now.addingTimeInterval(-600).timeIntervalSince1970 * 1_000_000), uid: getuid()),
            parentPID: parent, resolvedExecutablePath: path, cwd: cwd, cpuPercent: MachineCPUShare(percent: 0),
            residentBytes: 1_024, basename: name)
    }

    override func setUp() async throws {
        try XCTSkipIf(TrackerHistory.git() == nil, "no git on this machine")
        app = try ChangeRepo()
        app.write(".saqlume/tracker/\n", ".gitignore")
        app.write(ChangeRepo.lines(), "a")
        app.commit("the app")
        api = try ChangeRepo()
        api.write(ChangeRepo.lines(), "s")
        api.commit("the api")
        api.git(["branch", "develop"])
        api.write("released\n", "r")
        api.commit("only in main")
        api.git(["checkout", "-q", "-b", "somebodys"])
        copy = api.worktree("w", from: "develop")
        fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true), processes: [processes(at: app.project)])
        fixture.sessionMetadataByPID = [
            4_141: AgentSessionMetadata(name: "one", reportedState: nil, sessionID: "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"),
            4_343: AgentSessionMetadata(name: "two", reportedState: nil, sessionID: "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5c"),
        ]
        running = try await fixture.start()
        try await owner(["kind": .string("create")])
        try await owner(["kind": .string("add_task"), "title": .string("Give the price")])
        try await owner(["kind": .string("add_task"), "title": .string("Show the price")])
        try list("- \(api.project) {main: develop}")
        await running.daemon.runSamplingCycle()
    }

    override func tearDown() async throws {
        await running?.runtime.shutdown()
        fixture?.remove()
        app?.remove()
        api?.remove()
    }

    /// Writes the project's workflow, [rows] its other repositories; none
    /// for the project as it was before it listed any.
    private func list(_ rows: String?) throws {
        let stages = """
            # Task
            ## Build {id: build}
            Build.
            ## Review {id: review, rounds: 3, findings}
            Review.
            ## Acceptance {id: acceptance, gate}
            Hand over.

            """
        try (stages + (rows.map { "\n# Repositories\n\n\($0)\n" } ?? ""))
            .write(toFile: app.project + "/.saqlume/tracker/workflow.md", atomically: true, encoding: .utf8)
    }

    private func processes(at folder: String, second: String? = nil) -> [ProcessSnapshot] {
        [Self.window, Self.process(4_141, 1, Self.claude, "claude", cwd: folder), Self.script]
            + (second.map { [Self.process(4_343, 1, Self.claude, "claude", cwd: $0), Self.secondScript] } ?? [])
    }

    private func stand(at folder: String, second: String? = nil) async {
        fixture.processProvider.list(processes(at: folder, second: second))
        await running.daemon.runSamplingCycle()
    }

    private func pass() {
        fixture.clock.advance(by: 60)
        app.now = Int(fixture.clock.now().timeIntervalSince1970)
        api.now = app.now
    }

    @discardableResult
    private func ask(
        _ kind: HelperRouteKind, _ payload: [String: JSONValue], _ caller: RequestContext = sessionCaller
    ) async throws -> HelperRouteResponse {
        pass()
        defer { pass() }
        return try await running.daemon.handle(try HelperRouteRequest.decode(kind: kind, payload: payload), context: caller)
    }

    @discardableResult
    private func owner(_ change: [String: JSONValue]) async throws -> HelperRouteResponse {
        try await ask(.trackerChange, ["project": .string(app.project), "change": .object(change)], Self.windowCaller)
    }

    @discardableResult
    private func take(_ number: Int = 1, _ folder: String? = nil, _ caller: RequestContext = sessionCaller) async throws
        -> [String: JSONValue]
    {
        var payload: [String: JSONValue] = ["task": .number(Double(number))]
        if let folder { payload["folder"] = .string(folder) }
        return try await ask(.takeTask, payload, caller).payload
    }

    @discardableResult
    private func step(_ stage: String, _ folder: String? = nil, task: Int = 1) async throws -> [String: JSONValue] {
        var payload: [String: JSONValue] = [
            "task": .number(Double(task)), "stage": .string(stage), "folder_known": .bool(true),
        ]
        if let folder { payload["folder"] = .string(folder) }
        return try await ask(.setStage, payload).payload
    }

    private func refusal(_ body: () async throws -> Void) async -> (code: String, said: String)? {
        do {
            try await body()
            return nil
        } catch {
            let failure = error as? any HelperRouteFailure
            return (failure?.routeFailureCode ?? "\(error)", failure?.routeFailureMessage ?? "")
        }
    }

    private func changes(_ number: Int = 1) async throws -> [String: JSONValue] {
        try await ask(
            .describeTaskChanges, ["project": .string(app.project), "number": .number(Double(number))], Self.windowCaller
        ).payload
    }

    /// The files of the whole task.
    private func files(_ number: Int = 1) async throws -> [String] {
        guard case let .object(total)? = try await changes(number)["total"] else { return [] }
        let made = try await ask(
            .taskChangesFiles,
            [
                "project": .string(app.project), "number": .number(Double(number)), "from": total["from"] ?? .null,
                "to": total["to"] ?? .null,
            ], Self.windowCaller)
        guard case let .array(files)? = made.payload["files"] else { return [] }
        return files.compactMap { file in
            guard case let .object(file) = file, case let .string(path)? = file["path"], file["document"] == nil else {
                return nil
            }
            return path
        }.sorted()
    }

    private func header(_ key: String, of number: Int = 1) async throws -> String? {
        let row = try await running.daemon.trackerDesk(for: app.project).task(number)
        return row.doc?.header.first { $0.key == key }?.value
    }

    // MARK: Which copy

    /// The session's folder says nothing, a worktree either: the copy is
    /// asked for once, when the work begins, and is then the task's.
    func testTheCopyIsNotGuessedAndIsAskedOnce() async throws {
        let mine = app.worktree("t")
        for folder in [app.project, mine] {
            await stand(at: folder)
            let taken = try await take()
            XCTAssertNil(taken["working_copy"], folder)
            XCTAssertNil(taken["copy_note"], folder)
            let told = try await changes()
            XCTAssertEqual(told["unnamed"], .bool(true))
            XCTAssertEqual(told["code"], .bool(false))
        }
        let refused = await refusal { try await self.step("build") }
        XCTAssertEqual(refused?.code, "tracker_copy_unnamed")
        XCTAssertTrue(refused?.said.contains(api.project) ?? false, refused?.said ?? "")
        try await step("build", copy)
        api.write("price\n", "p", in: copy)
        let told = try await changes()
        XCTAssertNil(told["unnamed"])
        XCTAssertEqual(told["copy"], .string(copy))
        let shown = try await files()
        XCTAssertEqual(shown, ["p"])
        // Another session takes it: nobody is asked again.
        try await ask(.setTask, ["task": .number(1), "status": .string("open")])
        await stand(at: app.project, second: mine)
        let again = try await take(1, nil, Self.secondCaller)
        XCTAssertEqual(again["working_copy"], .string(copy))
    }

    /// The main branch is the listed one: what comes from it is not the
    /// task's, and the work starts from its tip.
    func testTheWorkIsToldOverTheListedBranch() async throws {
        let tip = api.head(in: copy)
        try await take(1, copy)
        try await step("build")
        let start = try await header("start")
        XCTAssertEqual(start, tip)
        api.write("price\n", "p", in: copy)
        api.commit("the price", in: copy)
        let other = api.worktree("other", from: "develop")
        api.write("theirs\n", "o", in: other)
        api.commit("theirs", in: other)
        api.git(["branch", "-f", "develop", "other"])
        api.git(["merge", "-q", "--no-edit", "develop"], in: copy)
        var shown = try await files()
        XCTAssertEqual(shown, ["p"])
        // The copy is gone: the main clone of its repository tells it.
        try await owner(["kind": .string("set_status"), "number": .number(1), "status": .string("dropped")])
        api.git(["worktree", "remove", "--force", copy])
        try list(nil)
        shown = try await files()
        XCTAssertEqual(shown, ["p"])
    }

    /// Tasks of before the list were told by a guess, the worktree of the
    /// app their session stood in: named, they are told anew.
    func testATaskOfBeforeTheListIsToldAnew() async throws {
        try list(nil)
        let mine = app.worktree("t")
        await stand(at: mine)
        let taken = try await take()
        XCTAssertEqual(taken["working_copy"], .string(mine))
        app.write("another's\n", "x", in: mine)
        app.commit("another's", in: mine)
        try await step("build")
        var shown = try await files()
        XCTAssertEqual(shown, ["x"])

        try list("- \(api.project) {main: develop}")
        api.write("price\n", "p", in: copy)
        api.commit("the price", in: copy)
        let refused = await refusal { try await self.step("review") }
        XCTAssertEqual(refused?.code, "tracker_copy_unnamed")
        try await step("review", copy)
        shown = try await files()
        XCTAssertEqual(shown, ["p"])
    }

    // MARK: One repository

    func testATaskWithWorkStaysInItsRepository() async throws {
        let mine = app.worktree("t")
        try await take(2, copy)
        api.write("price\n", "p", in: copy)
        var refused = await refusal { try await self.take(2, mine) }
        XCTAssertEqual(refused?.code, "tracker_other_repository")
        XCTAssertTrue(refused?.said.contains("not committed: p") ?? false, refused?.said ?? "")
        XCTAssertTrue(refused?.said.contains("the reviewer does not get them") ?? false, refused?.said ?? "")
        api.git(["clean", "-fdq"], in: copy)
        try await take(2, mine)

        // Nothing done there yet.
        try await take(1, mine)
        try await take(1, copy)
        try await take(1, mine)
        try await take(1, copy)
        try await step("build")
        api.write("price\n", "p", in: copy)
        api.commit("the price", in: copy)
        refused = await refusal { try await self.step("build", mine) }
        XCTAssertEqual(refused?.code, "tracker_other_repository")
        XCTAssertTrue(refused?.said.contains("the price") ?? false, refused?.said ?? "")
        // Another copy of the same repository is no other.
        let second = api.worktree("w2", from: "w")
        try await take(1, second)
        // The copy gone, its branch still has the commit the record knows.
        try await take(1, copy)
        let shown = try await files()
        XCTAssertEqual(shown, ["p"])
        api.git(["worktree", "remove", "--force", copy])
        refused = await refusal { try await self.take(1, mine) }
        XCTAssertEqual(refused?.code, "tracker_other_repository")
    }

    /// Taken out of the copy, a mistake holds nothing.
    func testAMistakeTakenOutLetsTheTaskGo() async throws {
        let mine = app.worktree("t")
        try await take(1, mine)
        app.write("wrong\n", "x", in: mine)
        app.commit("wrong", in: mine)
        let refused = await refusal { try await self.take(1, self.copy) }
        XCTAssertEqual(refused?.code, "tracker_other_repository")
        app.git(["reset", "-q", "--hard", "HEAD~1"], in: mine)
        try await take(1, copy)
        api.write("price\n", "p", in: copy)
        let shown = try await files()
        XCTAssertEqual(shown, ["p"])
    }

    /// In the main clone everybody works, and in a copy something may have
    /// lain before the task: neither holds it.
    func testAnothersWorkDoesNotHoldATask() async throws {
        try await take(1, api.project)
        api.write("theirs\n", "o")
        api.commit("theirs")
        api.write("not committed\n", "n")
        try await take(1, app.project)
        app.write("theirs\n", "o")
        api.write("left before\n", "b", in: copy)
        try await take(1, copy)
        try await take(1, app.project)
    }

    /// Named by mistake where another task is done, the copy has that task's
    /// commits: they hold this one no more than what lies there uncommitted.
    func testAnotherTasksCommitsDoNotHoldATask() async throws {
        let theirs = app.worktree("t")
        await stand(at: app.project, second: theirs)
        try await take(2, theirs, Self.secondCaller)
        try await take(1, theirs)
        app.write("theirs\n", "x", in: theirs)
        app.commit("work of task 2", in: theirs)
        try await take(1, copy)
        let shown = try await files(2)
        XCTAssertEqual(shown, ["x"])
    }

    /// The other session in the copy may have left what is not committed.
    func testWhatAnotherSessionLeftDoesNotHoldATask() async throws {
        await stand(at: app.project, second: copy)
        try await take(1, copy)
        api.write("theirs\n", "o", in: copy)
        try await take(1, app.project)
    }

    // MARK: A copy gone

    /// The copy of a task at work is gone, and others work in the main clone
    /// of its repository: the tab stays with what was seen of the task last,
    /// says a part may be missing, and the session is asked for the copy.
    func testACopyGoneShowsNobodyElsesWork() async throws {
        try await take(1, copy)
        try await step("build")
        api.write("price\n", "p", in: copy)
        api.commit("the price", in: copy)
        var shown = try await files()
        XCTAssertEqual(shown, ["p"])
        api.git(["worktree", "remove", "--force", copy])
        api.write("theirs\n", "theirs-committed")
        api.commit("theirs")
        api.write("theirs\n", "theirs-uncommitted")
        shown = try await files()
        XCTAssertEqual(shown, ["p"])
        let told = try await changes()
        guard case let .object(total)? = told["total"] else { return XCTFail("no total") }
        XCTAssertEqual(total["cut"], .bool(true))
        XCTAssertNil(told["unnamed"])

        let refused = await refusal { try await self.step("review") }
        XCTAssertEqual(refused?.code, "tracker_copy_unnamed")
        XCTAssertTrue(refused?.said.contains(copy) ?? false, refused?.said ?? "")
        let taken = try await take()
        XCTAssertNil(taken["working_copy"])

        let second = api.worktree("w2", from: "w")
        try await step("review", second)
        api.write("more\n", "q", in: second)
        shown = try await files()
        XCTAssertEqual(shown, ["p", "q"])
    }

    /// Closed with its copy gone, a task is told as it was seen last.
    func testATaskClosedAfterItsCopyIsToldAsItWasSeen() async throws {
        try await take(1, copy)
        try await step("build")
        api.write("price\n", "p", in: copy)
        api.commit("the price", in: copy)
        _ = try await files()
        api.git(["worktree", "remove", "--force", copy])
        api.write("theirs\n", "o")
        api.commit("theirs")
        try await owner(["kind": .string("set_status"), "number": .number(1), "status": .string("dropped")])
        let shown = try await files()
        XCTAssertEqual(shown, ["p"])
    }

    // MARK: Refusals

    func testAStrangersCopyIsRefusedWithTheRowsThatDoNotDo() async throws {
        let stranger = try ChangeRepo()
        defer { stranger.remove() }
        stranger.commit("theirs")
        var refused = await refusal { try await self.take(1, stranger.project) }
        XCTAssertEqual(refused?.code, "tracker_brief_folder")
        XCTAssertTrue(refused?.said.contains("# Repositories") ?? false)
        try list("- \(api.project)x {main: develop}")
        refused = await refusal { try await self.take(1, self.copy) }
        XCTAssertEqual(refused?.code, "tracker_brief_folder")
        XCTAssertTrue(refused?.said.contains("There is no folder \(api.project)x") ?? false, refused?.said ?? "")
        try list("- \(api.project) {main: nowhere}")
        refused = await refusal { try await self.take(1, self.copy) }
        XCTAssertEqual(refused?.code, "tracker_repository_broken")
    }

    // MARK: Sessions

    /// One that took the task after another stands in a copy of its own.
    func testASessionInAnotherCopyIsToldOfIt() async throws {
        let first = app.worktree("t")
        try await take(1, copy)
        try await ask(.setTask, ["task": .number(1), "status": .string("open")])
        let second = app.worktree("t2")
        await stand(at: app.project, second: second)
        // Of another repository: a session of `api` stands in the app.
        let other = try await take(1, nil, Self.secondCaller)
        XCTAssertNil(other["copy_note"])
        try await take(1, first, Self.secondCaller)
        let taken = try await take(1, nil, Self.secondCaller)
        guard case let .string(note)? = taken["copy_note"] else { return XCTFail("no note") }
        XCTAssertTrue(note.contains(first) && note.contains(second), note)
        let named = try await take(1, second, Self.secondCaller)
        XCTAssertNil(named["copy_note"])
        XCTAssertEqual(named["working_copy"], .string(second))
    }

    /// Work on two repositories is two tasks of one session: each has a copy
    /// of its own, and neither has the other's edits.
    func testTwoTasksInTwoRepositoriesShareNothing() async throws {
        func isShared(_ number: Int) async throws -> Bool {
            guard case let .object(total)? = try await changes(number)["total"] else { return false }
            return total["shared"] == .bool(true)
        }
        let mine = app.worktree("t")
        try await take(1, copy)
        try await take(2, mine)
        api.write("price\n", "p", in: copy)
        app.write("shown\n", "x", in: mine)
        for number in [1, 2] {
            let shared = try await isShared(number)
            XCTAssertFalse(shared, "\(number)")
        }
        // One whose copy is not named yet has no work to mix in.
        try await owner(["kind": .string("add_task"), "title": .string("Say the price")])
        try await take(3, nil)
        let besideUnnamed = try await isShared(1)
        XCTAssertFalse(besideUnnamed)
        let unnamed = try await changes(3)
        guard case let .array(stretches)? = unnamed["stretches"] else { return XCTFail("no stretches") }
        XCTAssertEqual(unnamed["unnamed"], .bool(true))
        XCTAssertFalse(
            ([unnamed["total"] ?? .null] + stretches).contains { one in
                if case let .object(one) = one { one["shared"] == .bool(true) } else { false }
            }, "\(unnamed)")
        // In one copy they do, as ever.
        app.git(["clean", "-fdq"], in: mine)
        try await take(2, copy)
        let shared = try await isShared(2)
        XCTAssertTrue(shared)
    }

    // MARK: From the copy to the review

    /// The whole of a task done in `api`: its copy named once, the review
    /// asked of no folder but that one, its brief of that repository, and the
    /// tab parted by the round.
    func testATaskGoesFromItsCopyToItsReview() async throws {
        let tip = api.git(["rev-parse", "develop"])
        try await take(1, copy)
        try await step("build")
        api.write("price\n", "p", in: copy)
        let head = api.commit("the price", in: copy)
        try await step("review")
        try await ask(.startReview, ["task": .number(1), "folder": .string(copy)])
        let issued = try await header("briefs")
        XCTAssertEqual(issued, "1=review:\(head)")
        let folder = try XCTUnwrap(
            FileManager.default.contentsOfDirectory(atPath: app.project + "/.saqlume/tracker").first { $0.hasPrefix("1-") })
        let brief = try String(
            contentsOfFile: "\(app.project)/.saqlume/tracker/\(folder)/briefs/1/brief.md", encoding: .utf8)
        XCTAssertTrue(brief.contains("`git diff \(tip) \(head)`"), brief)
        XCTAssertTrue(brief.contains("`\(app.project)`"), brief)

        api.write("fixed\n", "f", in: copy)
        let shown = try await files()
        XCTAssertEqual(shown, ["f", "p"])
        guard case let .array(stretches)? = try await changes()["stretches"] else { return XCTFail("no stretches") }
        XCTAssertEqual(stretches.count, 2)

        // The main clone of the app is a copy of the project too, and its
        // work is not this task's.
        let refused = await refusal {
            try await self.ask(.startReview, ["task": .number(1), "folder": .string(self.app.project)])
        }
        XCTAssertEqual(refused?.code, "tracker_other_repository")
    }

    // MARK: The window

    /// The card of the workflow says what is wrong with the list by the disk,
    /// at its line of the file.
    func testTheOwnerSeesWhatIsWrongWithTheList() async throws {
        func warnings() async throws -> [String] {
            let made = try await ask(
                .trackerWorkflow, ["action": .string("describe"), "project": .string(app.project)], Self.windowCaller
            ).payload
            guard case let .array(files)? = made["files"] else { return ["no files"] }
            var out: [String] = []
            for case let .object(file) in files {
                guard case let .array(warnings)? = file["warnings"], case let .string(origin)? = file["origin"] else { continue }
                for case let .object(one) in warnings {
                    guard case let .number(line)? = one["line"], case let .string(message)? = one["message"], line > 1
                    else { continue }
                    out.append("\(origin) \(Int(line)): \(message)")
                }
            }
            return out
        }
        var said = try await warnings()
        XCTAssertEqual(said, [])
        try list("- \(api.project) {main: nosuch}\n- /nowhere/api {main: main}")
        said = try await warnings()
        XCTAssertEqual(said.count, 2, "\(said)")
        XCTAssertTrue(said.first?.hasPrefix("project 11: ") ?? false, "\(said)")
        XCTAssertTrue(said.first?.contains("nosuch") ?? false, "\(said)")
        XCTAssertTrue(said.last?.contains("/nowhere/api") ?? false, "\(said)")
    }

    /// A task closed with no copy named: none will be.
    func testAClosedTaskNeverNamedSaysSo() async throws {
        try await take()
        var told = try await changes()
        XCTAssertEqual(told["unnamed"], .bool(true))
        XCTAssertNil(told["closed"])
        try await owner(["kind": .string("set_status"), "number": .number(1), "status": .string("dropped")])
        told = try await changes()
        XCTAssertEqual(told["unnamed"], .bool(true))
        XCTAssertEqual(told["closed"], .bool(true))
    }

    // MARK: The session

    private static let session = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"

    private func settled() async {
        await running.daemon.sessionChanges.sessions["claude-" + Self.session]?.written?.value
    }

    private func hook(_ event: String, _ prompt: String? = nil) async throws {
        pass()
        let event = HookEvent(
            vendor: .claude, event: event, sessionID: Self.session, cwdBasename: "project",
            timestamp: fixture.clock.now(), prompt: prompt, cwd: app.project)
        _ = try await running.daemon.handle(.hookEvent(event), context: RequestContext(callerIdentity: nil))
        await settled()
        pass()
    }

    /// What the window shows of the session: the project of its tasks, and
    /// every stretch by its words or its tasks with its files.
    private func told() async throws -> (project: JSONValue?, copy: JSONValue?, stretches: [String]) {
        let made = try await ask(.describeTaskChanges, ["session": .string("claude-" + Self.session)], Self.windowCaller)
            .payload
        guard case let .array(stretches)? = made["stretches"] else { return (made["project"], made["copy"], []) }
        var out: [String] = []
        for case let .object(one) in stretches {
            var line = ""
            if case let .string(words)? = one["said"] { line = words }
            if case let .array(tasks)? = one["tasks"] {
                line += tasks.map { if case let .number(number) = $0 { "#\(Int(number))" } else { "?" } }.joined()
            }
            let files = try await ask(
                .taskChangesFiles,
                [
                    "session": .string("claude-" + Self.session), "record": made["record"] ?? .null,
                    "from": one["from"] ?? .null, "to": one["to"] ?? .null,
                ], Self.windowCaller
            ).payload
            guard case let .array(rows)? = files["files"] else { continue }
            let paths = rows.compactMap { row in
                if case let .object(row) = row, case let .string(path)? = row["path"] { path } else { nil }
            }
            out.append(line + " → " + paths.sorted().joined(separator: " "))
        }
        return (made["project"], made["copy"], out)
    }

    /// The copy named for the task is the session's: what it does there is
    /// the task's, whose number is of the project with the tracker.
    func testTheSessionsWorkThereIsItsTasks() async throws {
        try await hook("UserPromptSubmit", "do it")
        try await take(1, copy)
        try await step("build")
        await settled()
        api.write("price\n", "p", in: copy)
        var shown = try await told()
        XCTAssertEqual(shown.project, .string(app.project))
        XCTAssertEqual(shown.copy, .string(copy))
        XCTAssertEqual(shown.stretches, ["#1 → p"])

        // Another task's work comes by the listed branch.
        let other = api.worktree("other", from: "develop")
        api.write("theirs\n", "o", in: other)
        api.commit("theirs", in: other)
        api.git(["branch", "-f", "develop", "other"])
        api.commit("the price", in: copy)
        api.git(["merge", "-q", "--no-edit", "develop"], in: copy)
        // Each command of git takes a minute here.
        fixture.clock.advance(by: 1_200)
        shown = try await told()
        XCTAssertEqual(shown.stretches, ["#1 → p"])

        // The helper started anew knows where the work is by its record.
        try await hook("Stop")
        await running.runtime.shutdown()
        running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        await running.daemon.sweepSessionChanges()
        try await hook("UserPromptSubmit", "and more")
        api.write("more\n", "m", in: copy)
        shown = try await told()
        XCTAssertEqual(shown.project, .string(app.project))
        XCTAssertEqual(shown.copy, .string(copy))
        XCTAssertEqual(shown.stretches, ["#1 → m p"])
    }

    /// Work brought by a merge of another task's branch, which is not in the
    /// listed branch yet, is that task's by its record.
    func testAnotherTasksCommitsThereAreNotTheSessions() async throws {
        await stand(at: app.project, second: app.project)
        let other = api.worktree("other", from: "develop")
        try await take(2, other, Self.secondCaller)
        api.write("theirs\n", "o", in: other)
        api.commit("theirs", in: other)
        _ = try await changes(2)

        try await hook("UserPromptSubmit", "do it")
        try await take(1, copy)
        try await step("build")
        await settled()
        api.write("price\n", "p", in: copy)
        api.commit("the price", in: copy)
        api.git(["merge", "-q", "--no-edit", "other"], in: copy)
        fixture.clock.advance(by: 1_200)
        let shown = try await told()
        XCTAssertEqual(shown.stretches, ["#1 → p"])
    }

    /// With no task the session names its copy by itself.
    func testASessionWithNoTaskNamesItsCopy() async throws {
        try await hook("UserPromptSubmit", "look there")
        _ = try await ask(.setSummary, ["now": .string("there"), "folder": .string(copy)])
        await settled()
        api.write("price\n", "p", in: copy)
        let shown = try await told()
        XCTAssertEqual(shown.project, .string(app.project))
        XCTAssertEqual(shown.stretches, ["look there → p"])
    }
}
