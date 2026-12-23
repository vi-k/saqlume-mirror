import Foundation
import XCTest

@testable import SaqlumeCore

/// The boundaries of a task's work as its session and the owner make them,
/// and the window's two questions of its changes (task 452), end to end
/// through a running daemon on a real repository.
final class TaskChangesRouteTests: XCTestCase {
    private var repo: ChangeRepo!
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
        repo = try ChangeRepo()
        repo.write(".tracker/\n.claude/\n", ".gitignore")
        repo.write(ChangeRepo.lines(), "a")
        repo.commit("the first")
        fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true), processes: [processes(at: repo.project)])
        fixture.sessionMetadataByPID = [
            4_141: AgentSessionMetadata(name: "one", reportedState: nil, sessionID: "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"),
        ]
        running = try await fixture.start()
        _ = try await owner(["kind": .string("create")])
        _ = try await owner(["kind": .string("add_task"), "title": .string("Fix the login")])
        try """
            # Task
            ## Design {id: design, gate}
            Design.
            ## Build {id: build}
            Build.
            ## Trial {id: trial, gate}
            Show.
            ## Acceptance {id: acceptance, gate}
            Hand over.
            """.write(toFile: repo.project + "/.tracker/workflow.md", atomically: true, encoding: .utf8)
        await running.daemon.runSamplingCycle()
    }

    override func tearDown() async throws {
        await running?.runtime.shutdown()
        fixture?.remove()
        repo?.remove()
    }

    private func processes(at folder: String, second: String? = nil) -> [ProcessSnapshot] {
        [Self.window, Self.process(4_141, 1, Self.claude, "claude", cwd: folder), Self.script]
            + (second.map { [Self.process(4_343, 1, Self.claude, "claude", cwd: $0), Self.secondScript] } ?? [])
    }

    /// The clock of the helper and of the commits go together.
    private func pass() {
        fixture.clock.advance(by: 60)
        repo.now = Int(fixture.clock.now().timeIntervalSince1970)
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
        try await ask(.trackerChange, ["project": .string(repo.project), "change": .object(change)], Self.windowCaller)
    }

    private func refusal(_ body: () async throws -> HelperRouteResponse) async -> String? {
        do {
            _ = try await body()
            return nil
        } catch { return (error as? any HelperRouteFailure)?.routeFailureCode ?? "\(error)" }
    }

    /// The stretches by what they begin with, each with its files.
    private func told() async throws -> [String] {
        let made = try await ask(
            .describeTaskChanges, ["project": .string(repo.project), "number": .number(1)], Self.windowCaller)
        guard case let .array(stretches)? = made.payload["stretches"] else { return [] }
        var out: [String] = []
        for case let .object(one) in stretches {
            var line = ""
            for key in ["kind", "stage", "round"] {
                switch one[key] {
                case let .string(word)?: line += word + " "
                case let .number(number)?: line += "\(Int(number)) "
                default: break
                }
            }
            for key in ["returned", "shared", "bare", "joined"] where one[key] == .bool(true) { line += key + " " }
            out.append(line + "→ " + (try await files(from: one["from"], to: one["to"])).joined(separator: ", "))
        }
        return out
    }

    private func files(from: JSONValue?, to: JSONValue?) async throws -> [String] {
        let made = try await ask(
            .taskChangesFiles,
            ["project": .string(repo.project), "number": .number(1), "from": from ?? .null, "to": to ?? .null],
            Self.windowCaller)
        guard case let .array(files)? = made.payload["files"] else { return [] }
        return files.compactMap { file in
            guard case let .object(file) = file, case let .string(path)? = file["path"] else { return nil }
            return path
        }
    }

    private func toBuild(_ more: [String: JSONValue] = [:]) async throws {
        try await ask(.setStage, ["task": .number(1), "stage": .string("design")])
        try await ask(.putFile, ["task": .number(1), "name": .string("design.md"), "text": .string("one\n")])
        try await ask(
            .startReview,
            ["task": .number(1), "folder": .string(repo.project), "files": .array([.string("design.md")])])
        let path = try taskFile()
        try TrackerFormat.appending(
            TrackerEntry(
                at: TrackerFormat.entryTime(fixture.clock.now(), zone: .current), author: "note",
                text: TrackerFormat.reviewNote(
                    TrackerReviewResult(
                        round: 1, stage: "design", by: TrackerDesk.app, reviewer: "codex",
                        models: TrackerReviewModels(reviewer: "gpt-6.3"), bar: [], findings: []))),
            to: String(contentsOfFile: path, encoding: .utf8)
        ).replacingOccurrences(of: #"(?m)^review_run: .*\n"#, with: "", options: .regularExpression)
            .write(toFile: path, atomically: false, encoding: .utf8)
        try await ask(.setTask, ["task": .number(1), "status": .string("review")])
        let since = try XCTUnwrap(TrackerFormat.parse(String(contentsOfFile: path, encoding: .utf8)).waitSince)
        try await owner([
            "kind": .string("accept_stage"), "number": .number(1), "stage": .string("design"),
            "since": .number(Double(since)),
        ])
        try await ask(
            .setStage,
            ["task": .number(1), "stage": .string("build")].merging(more) { $1 })
    }

    private func taskFile() throws -> String {
        let folder = try XCTUnwrap(
            FileManager.default.contentsOfDirectory(atPath: repo.project + "/.tracker").first { $0.hasPrefix("1-") })
        return repo.project + "/.tracker/\(folder)/task.md"
    }

    /// A task from its taking to its closing: a review of its design, the
    /// owner's return and their asking in words, and the archive.
    func testATasksWholeWay() async throws {
        let copy = repo.worktree("t")
        let taken = try await ask(.takeTask, ["task": .number(1), "folder": .string(copy)])
        XCTAssertEqual(taken.payload["working_copy"], .string(copy))
        try await toBuild()
        repo.write("mine\n", "m", in: copy)
        repo.commit("one", in: copy)
        try await ask(.setStage, ["task": .number(1), "stage": .string("trial")])
        try await ask(.setTask, ["task": .number(1), "status": .string("review")])
        repo.write("others\n", "o")
        repo.commit("others")
        try await owner([
            "kind": .string("return_to_stage"), "number": .number(1), "stage": .string("build"), "text": .string("Redo"),
        ])
        // Written the moment the return is answered.
        repo.write("mine\nredone\n", "m", in: copy)
        var said = try await told()
        XCTAssertEqual(said, ["start → design.md", "review design 1 → m", "rework trial returned → m"])

        repo.commit("two", in: copy)
        try await ask(.setTask, ["task": .number(1), "status": .string("working")])
        try await ask(.setStage, ["task": .number(1), "stage": .string("trial")])
        try await ask(.setTask, ["task": .number(1), "status": .string("review")])
        try await owner(["kind": .string("comment"), "number": .number(1), "text": .string("Move it left")])
        try await ask(.setStage, ["task": .number(1), "stage": .string("trial"), "rework": .bool(true)])
        repo.write("left\n", "l", in: copy)
        repo.commit("three", in: copy)
        said = try await told()
        XCTAssertEqual(
            said, ["start → design.md", "review design 1 → m", "rework trial returned → m", "rework trial → l"])

        try await owner(["kind": .string("set_status"), "number": .number(1), "status": .string("done")])
        repo.git(["worktree", "remove", "--force", copy])
        said = try await told()
        XCTAssertEqual(
            said, ["start → design.md", "review design 1 → m", "rework trial returned → m", "rework trial → l"])
        let whole = try await ask(
            .describeTaskChanges, ["project": .string(repo.project), "number": .number(1)], Self.windowCaller)
        guard case let .object(total)? = whole.payload["total"] else { return XCTFail("no whole task") }
        let all = try await files(from: total["from"], to: total["to"])
        XCTAssertEqual(all, ["design.md", "l", "m"])
        XCTAssertEqual(whole.payload["uncommitted"], .null)
        let marks = await running.daemon.trackerEntries.first?.changes ?? 0
        XCTAssertGreaterThanOrEqual(marks, 5)
    }

    /// The finding 5 of the code's second review: one session at work on two
    /// tasks in one copy has the edits of both there.
    func testTwoTasksOfOneSessionShareTheCopy() async throws {
        _ = try await owner(["kind": .string("add_task"), "title": .string("Fix the logout")])
        try await ask(.takeTask, ["task": .number(1)])
        repo.write("mine\n", "m")
        func shared() async throws -> [Bool] {
            let made = try await ask(
                .describeTaskChanges, ["project": .string(repo.project), "number": .number(1)], Self.windowCaller)
            return ["uncommitted", "total"].map {
                guard case let .object(part)? = made.payload[$0] else { return false }
                return part["shared"] == .bool(true)
            }
        }
        var said = try await shared()
        XCTAssertEqual(said, [false, false])
        try await ask(.takeTask, ["task": .number(2)])
        said = try await shared()
        XCTAssertEqual(said, [true, true])
    }

    /// A session whose folder stays the main copy is asked where it works,
    /// once, when the work begins, and only by a server of MCP that has the
    /// field.
    func testACopyIsAskedOnce() async throws {
        let copy = repo.worktree("t")
        let taken = try await ask(.takeTask, ["task": .number(1)])
        XCTAssertEqual(taken.payload["working_copy"], .string(repo.project))
        let known: [String: JSONValue] = ["folder_known": .bool(true)]
        var code = await refusal {
            try await toBuild(known)
            return HelperRouteResponse(type: "", payload: [:])
        }
        XCTAssertEqual(code, "tracker_copy_unnamed")
        let elsewhere = repo.folder
        code = await refusal { try await ask(.takeTask, ["task": .number(1), "folder": .string(elsewhere)]) }
        XCTAssertEqual(code, "tracker_brief_folder")
        try await ask(.takeTask, ["task": .number(1), "folder": .string(copy)])
        try await ask(.setStage, ["task": .number(1), "stage": .string("build")].merging(known) { $1 })
        repo.write("mine\n", "m", in: copy)
        repo.write("others\n", "o")
        // Named later than the work began: what was not committed there by
        // then is not known, and the stretches say so.
        let said = try await told()
        XCTAssertEqual(said, ["start bare → design.md", "review design 1 bare → m"])
    }

    /// The main copy named is an answer as good, and one started before the
    /// field is not stopped.
    func testTheMainCopyNamedIsAnAnswer() async throws {
        _ = repo.worktree("t")
        try await ask(.takeTask, ["task": .number(1)])
        try await toBuild(["folder_known": .bool(true), "folder": .string(repo.project)])
        try await ask(
            .setStage, ["task": .number(1), "stage": .string("trial"), "folder_known": .bool(true)])
    }

    func testASessionOfAnOldServerIsNotAsked() async throws {
        _ = repo.worktree("t")
        try await ask(.takeTask, ["task": .number(1)])
        try await toBuild()
    }

    func testAProjectOfOneCopyIsNotAsked() async throws {
        try await ask(.takeTask, ["task": .number(1)])
        try await toBuild(["folder_known": .bool(true)])
    }

    /// The session's folder is a worktree, then the main copy where it went
    /// to merge: the task stays in the worktree. The main copy of another
    /// session is not shared with it, its own worktree is.
    func testTheSessionsFolderAndWhoSharesIt() async throws {
        let copy = repo.worktree("t")
        fixture.processProvider.list(processes(at: copy))
        await running.daemon.runSamplingCycle()
        try await ask(.takeTask, ["task": .number(1)])
        fixture.processProvider.list(processes(at: repo.project))
        repo.write("mine\n", "m", in: copy)
        var said = try await told()
        XCTAssertEqual(said, ["start → m"])

        // One whose id is not known yet.
        fixture.processProvider.list(processes(at: copy, second: repo.project))
        await running.daemon.runSamplingCycle()
        said = try await told()
        XCTAssertEqual(said, ["start → m"])
        fixture.processProvider.list(processes(at: copy, second: copy + "/deeper"))
        repo.write("x\n", "deeper/x", in: copy)
        said = try await told()
        XCTAssertEqual(said, ["start shared → deeper/x, m"])
    }

    /// An agent the task's session runs does the task's work: it shares
    /// nothing.
    func testAnAgentOfTheSessionIsNoOther() {
        let own = LeaseHolder.session(vendor: .claude, sessionID: "one")
        let places = [
            SessionPlace(holder: own, folder: "/t", pid: 10, above: [2]),
            SessionPlace(holder: nil, folder: "/t/run", pid: 30, above: [2, 10, 20]),
            SessionPlace(holder: .session(vendor: .codex, sessionID: "two"), folder: "/u", pid: 40, above: [2]),
        ]
        XCTAssertEqual(places.folders(besides: own), ["/u"])
        XCTAssertEqual(places.folder(of: own), "/t")
        XCTAssertEqual(places.folders(besides: nil).count, 3)
    }

    /// Let go, the task keeps what was done by then, and nothing after.
    func testATaskLetGo() async throws {
        let copy = repo.worktree("t")
        try await ask(.takeTask, ["task": .number(1), "folder": .string(copy)])
        repo.write("mine\n", "m", in: copy)
        try await ask(.setTask, ["task": .number(1), "status": .string("open")])
        repo.write("another's\n", "x", in: copy)
        var said = try await told()
        XCTAssertEqual(said, ["start → m"])
        try await owner(["kind": .string("set_status"), "number": .number(1), "status": .string("dropped")])
        said = try await told()
        XCTAssertEqual(said, ["start → m"])
    }

    /// A git that does not answer leaves the tracker as it is.
    func testABrokenCopyDoesNotStopTheTracker() async throws {
        let copy = repo.worktree("t")
        try await ask(.takeTask, ["task": .number(1), "folder": .string(copy)])
        try "broken".write(toFile: repo.project + "/.git/worktrees/t/index", atomically: true, encoding: .utf8)
        try await ask(.setTask, ["task": .number(1), "status": .string("open")])
        let taken = try await ask(.takeTask, ["task": .number(1)])
        XCTAssertEqual(taken.payload["status"], .string("working"))
    }

    func testATaskNobodyTookHasNoChanges() async throws {
        let said = try await told()
        XCTAssertEqual(said, [])
    }

    func testOnlyTheWindowAsks() async throws {
        for (kind, more) in [
            (HelperRouteKind.describeTaskChanges, [:]), (.taskChangesFiles, ["uncommitted": JSONValue.bool(true)]),
        ] as [(HelperRouteKind, [String: JSONValue])] {
            let code = await refusal {
                try await ask(kind, ["project": .string(repo.project), "number": .number(1)].merging(more) { $1 })
            }
            XCTAssertEqual(code, "owner_only")
        }
    }

    /// A long list comes in pages.
    func testPagesOfFiles() async throws {
        let copy = repo.worktree("t")
        try await ask(.takeTask, ["task": .number(1), "folder": .string(copy)])
        for number in 0..<620 { repo.write("x\n", "many/\(number)", in: copy) }
        _ = try await told()
        var offset = 0.0
        var found: Set<String> = []
        var pages = 0
        repeat {
            let page = try await ask(
                .taskChangesFiles,
                [
                    "project": .string(repo.project), "number": .number(1), "uncommitted": .bool(true),
                    "offset": .number(offset),
                ], Self.windowCaller)
            guard case let .array(files)? = page.payload["files"] else { return XCTFail("no files") }
            for case let .object(file) in files { if case let .string(path)? = file["path"] { found.insert(path) } }
            pages += 1
            if case let .number(next)? = page.payload["next"] { offset = next } else { offset = 0 }
        } while offset > 0
        XCTAssertEqual(found.count, 620)
        XCTAssertEqual(pages, 2)
    }

    /// What is kept of a task goes with it.
    func testARemovedTaskLeavesNothing() async throws {
        try await ask(.takeTask, ["task": .number(1)])
        _ = try await told()
        let store = TaskChangeStore(base: fixture.root.path, project: repo.project, number: 1)
        let base = await running.daemon.baseDirectory.path
        let folder = TaskChangeStore(base: base, project: repo.project, number: 1).folder
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder), store.folder)
        try await owner(["kind": .string("remove"), "number": .number(1)])
        try await owner(["kind": .string("add_task"), "title": .string("Another")])
        for _ in 0..<100 where FileManager.default.fileExists(atPath: folder) {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder))
    }
}
