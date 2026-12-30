import Foundation
import XCTest

@testable import SaqlumeCore

/// The changes of a session by its messages (task 453), from the events of
/// its hook to the window's questions, end to end through a running daemon
/// on a real repository.
final class SessionChangesRouteTests: XCTestCase {
    private var repo: ChangeRepo!
    private var fixture: DaemonFixture!
    private var running: RunningDaemon!

    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let claude = "/private/home/.local/share/claude/versions/2.1.300"
    private static let window = process(7_171, 1, DaemonFixture.windowPath, "saqlume")
    private static let script = process(4_142, 4_141, "/usr/bin/python3", "python3")
    private static let shell = process(4_342, 4_141, "/bin/zsh", "zsh")
    private static let windowCaller = RequestContext(callerIdentity: window.identity)
    private static let sessionCaller = RequestContext(callerIdentity: script.identity)
    private static let one = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"
    private static let two = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5c"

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
        repo.write(".saqlume/tracker/\n.claude/\n", ".gitignore")
        repo.write(ChangeRepo.lines(), "a")
        repo.commit("the first")
        fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true), processes: [processes()])
        fixture.sessionMetadataByPID = [
            4_141: AgentSessionMetadata(name: "one", reportedState: nil, sessionID: Self.one),
            4_343: AgentSessionMetadata(name: "two", reportedState: nil, sessionID: Self.two),
        ]
        running = try await fixture.start()
        await running.daemon.runSamplingCycle()
    }

    override func tearDown() async throws {
        await running?.runtime.shutdown()
        fixture?.remove()
        repo?.remove()
    }

    /// The first session with its shell, and the second under [parent] when
    /// it is there.
    private func processes(second parent: Int32? = nil) -> [ProcessSnapshot] {
        [Self.window, Self.process(4_141, 1, Self.claude, "claude", cwd: repo.project), Self.script, Self.shell]
            + (parent.map { [Self.process(4_343, $0, Self.claude, "claude", cwd: repo.project)] } ?? [])
    }

    private func pass() {
        fixture.clock.advance(by: 60)
        repo.now = Int(fixture.clock.now().timeIntervalSince1970)
    }

    /// Waits till everything taken of the session is written.
    private func settled(_ session: String = one) async {
        await running.daemon.sessionChanges.sessions["claude-" + session]?.written?.value
    }

    private func hook(
        _ event: String, _ prompt: String? = nil, session: String = one, cwd: String? = nil, reason: String? = nil,
        process: ProcessSnapshot? = nil
    ) async throws {
        pass()
        var event = HookEvent(
            vendor: .claude, event: event, sessionID: session, cwdBasename: "project", timestamp: fixture.clock.now(),
            stopReason: reason, prompt: prompt, cwd: cwd)
        event.process = process.map { HookEvent.Process($0.identity) }
        _ = try await running.daemon.handle(.hookEvent(event), context: RequestContext(callerIdentity: nil))
        await settled(session)
        pass()
    }

    private func say(_ words: String, session: String = one, cwd: String? = nil) async throws {
        try await hook("UserPromptSubmit", words, session: session, cwd: cwd ?? repo.project)
    }

    @discardableResult
    private func ask(
        _ kind: HelperRouteKind, _ payload: [String: JSONValue], _ caller: RequestContext = windowCaller
    ) async throws -> [String: JSONValue] {
        pass()
        defer { pass() }
        let answer = try await running.daemon.handle(
            try HelperRouteRequest.decode(kind: kind, payload: payload), context: caller
        ).payload
        await settled()
        return answer
    }

    private func owner(_ change: [String: JSONValue]) async throws {
        try await ask(.trackerChange, ["project": .string(repo.project), "change": .object(change)])
    }

    private func refusal(_ body: () async throws -> Void) async -> String? {
        do {
            try await body()
            return nil
        } catch { return (error as? any HelperRouteFailure)?.routeFailureCode ?? "\(error)" }
    }

    /// Every stretch by what it begins with, and the whole of the work, each
    /// with its files.
    private func told(_ session: String = one) async throws -> [String] {
        let made = try await ask(.describeTaskChanges, ["session": .string("claude-" + session)])
        guard case let .array(stretches)? = made["stretches"], case let .array(totals)? = made["totals"] else { return [] }
        var out: [String] = []
        for case let .object(one) in stretches + totals {
            var line = "all"
            if case let .string(words)? = one["said"] { line = words }
            if case let .array(tasks)? = one["tasks"] {
                line = tasks.map { if case let .number(number) = $0 { "#\(Int(number))" } else { "?" } }.joined(separator: " ")
            }
            if one["shared"] == .bool(true) { line += " shared" }
            if one["joined"] == .bool(true) { line += " joined" }
            if one["continued"] == .bool(true) { line += " continued" }
            if case let .string(folder)? = one["folder"] { line += " in " + (folder as NSString).lastPathComponent }
            let files = try await ask(
                .taskChangesFiles,
                [
                    "session": .string("claude-" + session), "record": made["record"] ?? .null, "from": one["from"] ?? .null,
                    "to": one["to"] ?? .null,
                ])
            guard case let .array(rows)? = files["files"] else { return [] }
            out.append(
                line + " → "
                    + rows.compactMap { row in
                        guard case let .object(row) = row, case let .string(path)? = row["path"] else { return nil }
                        return path
                    }.joined(separator: ", "))
        }
        return out
    }

    private func kept() -> [String] {
        let changes = fixture.root.path + "/changes"
        return ((try? FileManager.default.subpathsOfDirectory(atPath: changes)) ?? []).filter { $0.contains("claude-") }
    }

    /// Waits till what is kept of the sessions is taken away.
    private func isGone() async throws -> Bool {
        for _ in 0..<100 where !kept().isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        return kept().isEmpty
    }

    // MARK: The turns

    func testTheOwnersMessagesPartTheWork() async throws {
        try await say("first")
        repo.write("1\n", "one")
        // Read by the session later, it parts the work as it is sent.
        try await say("second")
        repo.write("2\n", "two")
        try await hook("Stop", cwd: repo.project)
        repo.write("mine\n", "owners")
        try await hook("UserPromptSubmit", "Saqlume: the owner accepted the stage", cwd: repo.project)
        repo.write("2\n3\n", "two")
        try await hook("Stop", cwd: repo.project)
        try await say("third")
        repo.write("4\n", "four")

        let said = try await told()
        XCTAssertEqual(said, ["first → one", "second → two", "third → four", "all → four, one, two"])
        let row = await running.daemon.shared.snapshot()?.agents.first { $0.pid == 4_141 }
        XCTAssertEqual(row?.changes, 3)

        let made = try await ask(.describeTaskChanges, ["session": .string("claude-" + Self.one)])
        guard case let .array(stretches)? = made["stretches"], case let .object(last)? = stretches.last else {
            return XCTFail("no stretches")
        }
        XCTAssertEqual(last["said_of"], .number(3), "its place in the Conversation, the window's line counted")
        let times = stretches.map { stretch -> Int in
            guard case let .object(one) = stretch, case let .number(at)? = one["at"] else { return 0 }
            return Int(at) - Int(Self.now.timeIntervalSince1970)
        }
        // A hook comes a minute after what was before it, and so does that.
        XCTAssertEqual(times, [60, 180, 660], "when each was said")
        XCTAssertEqual(made["late"], .bool(false))
        XCTAssertEqual(made["line_comments"], .bool(true), "the owner may comment on them")
        // At once, and as it was told last.
        repo.write("5\n", "five")
        let known = try await ask(.describeTaskChanges, ["session": .string("claude-" + Self.one), "kept": .bool(true)])
        XCTAssertEqual(known["kept"], .bool(true))
        XCTAssertEqual(known["stretches"], made["stretches"])
    }

    /// The process gone with no word of its hook ends the turn, and what
    /// comes after is not the session's.
    func testAGoneProcessEndsTheTurn() async throws {
        try await say("first")
        repo.write("1\n", "one")
        fixture.processProvider.list([Self.window])
        for _ in 0..<3 {
            pass()
            await running.daemon.runSamplingCycle()
            await settled()
        }
        repo.write("mine\n", "owners")
        let said = try await told()
        XCTAssertEqual(said, ["first → one", "all → one"])
        let record = SessionChangeDesk.kept(base: fixture.root.path, session: "claude-" + Self.one).first?
            .load("claude-" + Self.one)
        XCTAssertEqual(record?.isOpen, false)
    }

    /// A session an agent runs does that agent's work.
    func testASessionAnotherRunsHasNoneOfItsOwn() async throws {
        try await say("first")
        try await hook("Stop", cwd: repo.project)
        fixture.processProvider.list(processes(second: 4_342))
        // Before a cycle sees it, by the process its bridge names.
        try await hook(
            "UserPromptSubmit", "review it", session: Self.two, cwd: repo.project,
            process: Self.process(4_343, 4_342, Self.claude, "claude"))
        try await say("and again", session: Self.two)
        let made = try await ask(.describeTaskChanges, ["session": .string("claude-" + Self.two)])
        XCTAssertEqual(made["record"], .null)
        XCTAssertEqual(made["code"], .bool(true))
        for _ in 0..<100 where kept().contains(where: { $0.contains(Self.two) }) {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertFalse(kept().contains { $0.contains(Self.two) })
    }

    /// A bridge that names no process: its row says whose it is.
    func testASessionFoundToBeAnothersIsForgotten() async throws {
        fixture.processProvider.list(processes(second: 4_342))
        try await say("review it", session: Self.two)
        XCTAssertNotEqual(kept(), [])
        pass()
        await running.daemon.runSamplingCycle()
        let isGone = try await isGone()
        XCTAssertTrue(isGone)
        try await say("and again", session: Self.two)
        XCTAssertEqual(kept(), [])
    }

    /// The brief of a review is not the owner's words.
    func testAReviewerOfTheHelpersHasNone() async throws {
        let runs = await LiveHelperDaemon.reviewRuns(baseDirectory: running.daemon.baseDirectory)
        let clone = runs + "/one/55/review-1/clone"
        try FileManager.default.createDirectory(
            atPath: (clone as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        repo.git(["clone", "-q", repo.project, clone])
        try await say("read the brief", session: Self.two, cwd: clone)
        try await hook("Stop", session: Self.two, cwd: clone)
        XCTAssertEqual(kept(), [])
    }

    /// What a service of a session starts is no work of that session's: its
    /// row stands by itself, and its changes are its own.
    func testASessionGrownUnderAServiceHasItsOwn() async throws {
        fixture.processProvider.list(processes(second: 4_142))
        try await hook(
            "UserPromptSubmit", "review it", session: Self.two, cwd: repo.project,
            process: Self.process(4_343, 4_142, Self.claude, "claude"))
        await running.daemon.runSamplingCycle()
        try await say("and again", session: Self.two)
        let said = try await told(Self.two)
        XCTAssertEqual(said, ["review it → ", "and again → ", "all → "])
    }

    func testAFolderOutsideGitKeepsNothing() async throws {
        let folder = repo.folder + "/plain"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try await say("first", cwd: folder)
        XCTAssertEqual(kept(), [])
        let made = try await ask(.describeTaskChanges, ["session": .string("claude-" + Self.one)])
        XCTAssertEqual(made["code"], .bool(false))
    }

    /// A bridge from before the field: the folder is the process's.
    func testAnEventWithNoFolderGoesByTheProcess() async throws {
        try await hook("UserPromptSubmit", "first")
        repo.write("1\n", "one")
        let said = try await told()
        XCTAssertEqual(said, ["first → one", "all → one"])
    }

    // MARK: Copies

    func testASessionGoesIntoAWorktreeAndBack() async throws {
        try await say("first")
        let copy = repo.worktree("w")
        try await hook("PostToolUse", cwd: copy)
        repo.write("1\n", "one", in: copy)
        repo.commit("one", in: copy)
        // The open tab goes after it.
        let row = await running.daemon.shared.snapshot()?.agents.first { $0.pid == 4_141 }
        XCTAssertEqual(row?.changes, 2)
        try await say("second", cwd: copy)
        repo.write("2\n", "two", in: copy)
        repo.commit("two", in: copy)
        repo.git(["merge", "-q", "--ff-only", "w"])
        try await hook("PostToolUse", cwd: repo.project)
        try await hook("Stop", cwd: repo.project)
        let said = try await told()
        XCTAssertEqual(said, ["first → one", "second → two", "all → one, two"])
    }

    func testMainMergedByTheSessionIsOthers() async throws {
        let copy = repo.worktree("w")
        try await say("first", cwd: copy)
        repo.write("1\n", "one", in: copy)
        repo.commit("one", in: copy)
        repo.write("theirs\n", "main")
        repo.commit("theirs")
        repo.git(["merge", "-q", "--no-edit", "main"], in: copy)
        // Each command of git takes a minute here.
        fixture.clock.advance(by: 600)
        try await hook("Stop", cwd: copy)
        let said = try await told()
        XCTAssertEqual(said, ["first → one", "all → one"])
    }

    /// A turn the owner's words did not begin: nothing is taken for it.
    func testACopyEnteredBeforeTheOwnersWordsKeepsNothing() async throws {
        let copy = repo.worktree("w")
        // A notice of a background task: its bridge sends no words.
        try await hook("UserPromptSubmit", cwd: repo.project)
        try await hook("PostToolUse", cwd: copy)
        try await hook("Stop", cwd: copy)
        XCTAssertEqual(kept(), [])
    }

    /// Codex makes its worktree with a command and stands where it stood.
    func testASessionNamesItsCopy() async throws {
        let copy = repo.worktree("w")
        try await say("first")
        let asked = try await ask(.setSummary, ["now": .string("reading")], Self.sessionCaller)
        XCTAssertEqual(asked["folder_unsure"], .bool(true))
        let again = try await ask(.setSummary, ["now": .string("still reading")], Self.sessionCaller)
        XCTAssertNil(again["folder_unsure"], "asked once")
        let code = await refusal {
            _ = try await self.ask(.setSummary, ["folder": .string("/nowhere/at/all")], Self.sessionCaller)
        }
        XCTAssertEqual(code, "summary_folder")

        try await ask(.setSummary, ["folder": .string(copy + "/")], Self.sessionCaller)
        repo.write("1\n", "one", in: copy)
        repo.write("mine\n", "owners")
        try await hook("Stop", cwd: repo.project)
        // It is where it said while it stands where it stood.
        try await say("second")
        repo.write("2\n", "two", in: copy)
        var said = try await told()
        XCTAssertEqual(said, ["first → one", "second → two", "all → one, two"])

        let other = repo.worktree("x")
        try await say("third", cwd: other)
        repo.write("3\n", "three", in: other)
        said = try await told()
        XCTAssertEqual(
            said,
            ["first in w → one", "second in w → two", "third in x → three", "all in w → one, two", "all in x → three"])
    }

    /// The copy it named merged and taken away before the turn ends.
    func testASessionTakesItsCopyAway() async throws {
        let copy = repo.worktree("w")
        try await say("first")
        try await ask(.setSummary, ["folder": .string(copy)], Self.sessionCaller)
        repo.write("1\n", "one", in: copy)
        repo.commit("mine", in: copy)
        repo.git(["merge", "-q", "--ff-only", "w"])
        repo.git(["worktree", "remove", "--force", copy])
        // Every command of git took a minute.
        fixture.clock.advance(by: Double(repo.now) - fixture.clock.now().timeIntervalSince1970)
        try await hook("Stop", cwd: repo.project)
        let said = try await told()
        XCTAssertEqual(said, ["first → one", "all → one"])
    }

    func testASessionInTheOnlyCopyIsNotAsked() async throws {
        try await say("first")
        let asked = try await ask(.setSummary, ["now": .string("reading")], Self.sessionCaller)
        XCTAssertNil(asked["folder_unsure"])
    }

    /// Another session's turn between two messages: both did what changed.
    func testTwoSessionsAtWorkInOneCopy() async throws {
        fixture.processProvider.list(processes(second: 1))
        await running.daemon.runSamplingCycle()
        try await say("first")
        try await hook("Stop", cwd: repo.project)
        try await say("second")
        repo.write("1\n", "one")
        try await say("theirs", session: Self.two)
        repo.write("2\n", "two")
        try await hook("Stop", session: Self.two, cwd: repo.project)
        try await say("third")
        let mine = try await told()
        XCTAssertEqual(mine, ["first → ", "second shared → one, two", "third → ", "all shared → one, two"])
        let theirs = try await told(Self.two)
        XCTAssertEqual(theirs, ["theirs shared → two", "all shared → two"])
    }

    /// An agent the helper hears nothing of may be at work while it stands
    /// in the copy.
    func testAnAgentWithNoHooksInTheCopy() async throws {
        fixture.processProvider.list(processes(second: 1))
        await running.daemon.runSamplingCycle()
        try await say("first")
        repo.write("1\n", "one")
        let said = try await told()
        XCTAssertEqual(said, ["first shared → one", "all shared → one"])
    }

    /// It is there as the session takes a task, and may come after that.
    func testAnAgentWithNoHooksWhileATaskIsTaken() async throws {
        try await owner(["kind": .string("create")])
        try await owner(["kind": .string("add_task"), "title": .string("Fix the login")])
        fixture.processProvider.list(processes(second: 1))
        await running.daemon.runSamplingCycle()
        try await say("first")
        try await ask(.takeTask, ["task": .number(1), "folder": .string(repo.project)], Self.sessionCaller)
        repo.write("1\n", "one")
        try await hook("Stop", cwd: repo.project)
        let said = try await told()
        XCTAssertEqual(said, ["first → ", "#1 shared → one", "all shared → one"])
    }

    func testAnAgentWithNoHooksComeInTheMiddleOfATurn() async throws {
        try await say("first")
        fixture.processProvider.list(processes(second: 1))
        await running.daemon.runSamplingCycle()
        repo.write("1\n", "one")
        try await hook("Stop", cwd: repo.project)
        let said = try await told()
        XCTAssertEqual(said, ["first shared → one", "all shared → one"])
    }

    /// A copy whose taking did not end in time is left alone for a while:
    /// the messages meanwhile part nothing.
    func testACopyTooLargeIsLeftAlone() async throws {
        try await say("first")
        repo.write("1\n", "one")
        await running.daemon.leaveAlone(repo.project, until: fixture.clock.now().addingTimeInterval(170))
        try await say("second")
        repo.write("2\n", "two")
        try await say("third")
        repo.write("3\n", "three")
        let said = try await told()
        XCTAssertEqual(said, ["first joined → one, two", "third → three", "all → one, three, two"])
    }

    // MARK: Tasks

    /// The conversation begun by `/clear` in the middle of a task goes on
    /// with it.
    func testClearInTheMiddleOfATask() async throws {
        try await owner(["kind": .string("create")])
        try await owner(["kind": .string("add_task"), "title": .string("Fix the login")])
        try await say("first")
        try await ask(.takeTask, ["task": .number(1), "folder": .string(repo.project)], Self.sessionCaller)
        repo.write("1\n", "one")
        try await hook("SessionEnd", reason: "clear")
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "one", reportedState: nil, sessionID: Self.two), pid: 4_141)
        try await hook("SessionStart", session: Self.two, cwd: repo.project, process: processes()[1])
        await running.daemon.runSamplingCycle()
        try await say("go on", session: Self.two)
        repo.write("2\n", "two")
        let said = try await told(Self.two)
        XCTAssertEqual(said, ["#1 → two", "all → two"])
    }

    func testATaskIsAStretchOfItsOwn() async throws {
        try await owner(["kind": .string("create")])
        for title in ["Fix the login", "Fix the logout"] {
            try await owner(["kind": .string("add_task"), "title": .string(title)])
        }
        try await say("first")
        repo.write("1\n", "one")
        try await ask(.takeTask, ["task": .number(1), "folder": .string(repo.project)], Self.sessionCaller)
        repo.write("2\n", "two")
        try await say("in the task")
        repo.write("3\n", "three")
        try await ask(.takeTask, ["task": .number(2), "folder": .string(repo.project)], Self.sessionCaller)
        repo.write("4\n", "four")
        for number in 1...2 {
            try await owner(["kind": .string("set_status"), "number": .number(Double(number)), "status": .string("done")])
        }
        repo.write("5\n", "five")
        let said = try await told()
        XCTAssertEqual(
            said,
            [
                "first → one", "#1 → three, two", "#1 #2 → four", "#2 → ", "in the task → five",
                "all → five, four, one, three, two",
            ])
    }

    // MARK: How long it is kept

    func testClearTakesTheChangesAway() async throws {
        try await say("first")
        repo.write("1\n", "one")
        XCTAssertNotEqual(kept(), [])
        try await hook("SessionEnd", reason: "clear")
        let isGone = try await isGone()
        XCTAssertTrue(isGone)
        let made = try await ask(.describeTaskChanges, ["session": .string("claude-" + Self.one)])
        XCTAssertEqual(made["stretches"], .array([]))
    }

    /// A helper started anew goes on from what is kept, and takes away what
    /// is of no conversation any more.
    func testAHelperStartedAnewGoesOn() async throws {
        try await say("first")
        repo.write("1\n", "one")
        await running.runtime.shutdown()
        // Another's, whose conversation is forgotten.
        let desk = SessionChangeDesk(base: fixture.root.path, project: repo.project)
        let taken = desk.capture("claude-gone", root: repo.project)
        try desk.keep(
            SessionMoment(
                move: .message(said: "old", of: 0, packet: nil), at: 1, root: repo.project, capture: taken.capture),
            of: "claude-gone")
        running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        await running.daemon.sweepSessionChanges()
        XCTAssertFalse(kept().contains { $0.contains("claude-gone") })
        XCTAssertTrue(kept().contains { $0.contains(Self.one) })
        await running.daemon.runSamplingCycle()
        let row = await running.daemon.shared.snapshot()?.agents.first { $0.pid == 4_141 }
        XCTAssertEqual(row?.changes, 1)
        // The turn goes on.
        repo.write("2\n", "two")
        try await hook("Stop", cwd: repo.project)
        repo.write("mine\n", "owners")
        let said = try await told()
        XCTAssertEqual(said, ["first → one, two", "all → one, two"])
    }

    func testMessagesBeforeTheChangesWereKept() async throws {
        try await say("before")
        try await hook("Stop", cwd: repo.project)
        for desk in SessionChangeDesk.kept(base: fixture.root.path, session: "claude-" + Self.one) {
            desk.forget("claude-" + Self.one)
        }
        try await say("after")
        let made = try await ask(.describeTaskChanges, ["session": .string("claude-" + Self.one)])
        XCTAssertEqual(made["late"], .bool(true))
    }

    /// What is under the owner's comments outlives the sweep of what the
    /// window's looks left.
    func testTheSweepLeavesWhatIsStoodOn() async throws {
        try await say("first")
        for number in 1...5 {
            repo.write("\(number)\n", "one")
            _ = try await told()
        }
        let session = "claude-" + Self.one
        let desk = try XCTUnwrap(SessionChangeDesk.kept(base: fixture.root.path, session: session).first)
        let git = try desk.store(session).git(root: repo.project).git
        func blob(_ text: String) throws -> String { try git.line(["hash-object", "--stdin"], input: Data(text.utf8)) }
        func isThere(_ blob: String) throws -> Bool { try git.attempt(["cat-file", "-e", blob]).status == 0 }
        let (old, dropped, last) = (try blob("2\n"), try blob("3\n"), try blob("5\n"))
        let missing = try await ask(
            .keepChangeTexts,
            [
                "session": .string(session), "record": .string(try XCTUnwrap(desk.load(session)?.id)),
                "blobs": .array([.string(old), .string(String(repeating: "a", count: 40))]),
            ])
        XCTAssertEqual(missing["missing"], .array([.string(String(repeating: "a", count: 40))]))
        XCTAssertTrue(try isThere(dropped))
        try desk.sweepObjects(session, most: 0, olderThan: -1)
        XCTAssertEqual(try [old, dropped, last].map(isThere), [true, false, true])
        let said = try await told()
        XCTAssertEqual(said, ["first → one", "all → one"])
    }

    // MARK: The owner's comments

    private func record(_ session: String = one) throws -> String {
        let key = "claude-" + session
        return try XCTUnwrap(SessionChangeDesk.kept(base: fixture.root.path, session: key).first?.load(key)?.id)
    }

    /// Sends the first session comments on its changes.
    @discardableResult
    private func comment(
        _ id: String, _ texts: [String] = ["why?"], words: String = "", record: String? = nil, typed: Bool = true,
        process: ProcessSnapshot? = nil
    ) async throws -> [String: JSONValue] {
        let place: JSONValue = .object([
            "file": .string("one"), "at": .number(1), "code": .array([.string("+1")]),
            "lines": .object(["new": .object(["blob": .string("bb"), "from": .number(1), "to": .number(1)])]),
        ])
        let comments = texts.enumerated().map {
            JSONValue.object(["id": .string("\(id)-\($0)"), "place": place, "text": .string($1)])
        }
        var payload: [String: JSONValue] = [
            "session": .string("claude-" + Self.one), "record": .string(try record ?? self.record()),
            "typed": .bool(typed),
            "packet": .object(["id": .string(id), "words": .string(words), "comments": .array(comments)]),
        ]
        if let process { payload["process"] = LiveHelperDaemon.processObject(process.identity) }
        return try await ask(.sendSessionComments, payload)
    }

    private func word(_ answer: [String: JSONValue]) -> String? {
        guard case let .object(word)? = answer["word"], case let .string(id)? = word["id"] else { return nil }
        return id
    }

    private func say(_ kind: HelperRouteKind, _ word: String) async throws -> [String: JSONValue] {
        try await ask(kind, ["project": .string(repo.project), "ids": .array([.string(word)])])
    }

    private func packets() async throws -> [TrackerLineComments.Packet] {
        let made = try await ask(
            .sessionComments, ["session": .string("claude-" + Self.one), "record": .string(try record())])
        let data = try JSONEncoder().encode(made["line_comments"])
        return try XCTUnwrap(TrackerLineComments(data)).packets
    }

    private func notices() async -> String? {
        await running.daemon.commentNoticeBox?.read(vendor: .claude, sessionID: Self.one)
    }

    private func owed() async -> String? {
        await running.daemon.feedDueBox?.read(vendor: .claude, sessionID: Self.one)
    }

    private func cycle() async throws {
        await running.daemon.runSamplingCycle()
        // What it found taken is written beside it.
        for _ in 0..<50 { try await Task.sleep(for: .milliseconds(2)) }
    }

    /// A packet parts the work as it is sent, and the line the window types
    /// does not part it again.
    func testCommentsPartTheWorkOnce() async throws {
        try await say("first")
        repo.write("1\n", "one")
        let sent = try await comment("a", ["why?", "drop it"])
        XCTAssertEqual(sent["packet"], .number(1))
        guard case let .string(text)? = sent["text"] else { return XCTFail("no text") }
        repo.write("2\n", "two")
        try await hook("UserPromptSubmit", text, cwd: repo.project)
        repo.write("3\n", "three")
        // Its answer was lost.
        try await comment("a", ["why?", "drop it"])

        let made = try await ask(.describeTaskChanges, ["session": .string("claude-" + Self.one)])
        guard case let .array(stretches)? = made["stretches"], stretches.count == 2, case let .object(last) = stretches[1]
        else { return XCTFail("\(made)") }
        XCTAssertEqual(last["packet"], .number(1))
        XCTAssertEqual(last["comments"], .number(2))
        XCTAssertNil(last["said"])
        let said = try await told()
        XCTAssertEqual(said, ["first → one", "all → three, two", "all → one, three, two"])
        // The owner's words before it are still the last.
        try await hook("Stop", cwd: repo.project)
        let kept = SessionChangeDesk.kept(base: fixture.root.path, session: "claude-" + Self.one).first?
            .load("claude-" + Self.one)
        XCTAssertEqual(kept?.said, "first")
    }

    func testCommentsTypedAreDeliveredAndAnswered() async throws {
        try await say("first")
        let sent = try await comment("a", ["why?", "drop it"])
        let word = try XCTUnwrap(word(sent))
        var left = await notices()
        XCTAssertNil(left, "the window is to type it")
        let waits = try await say(.trackerEventsWait, word)
        XCTAssertEqual(waits["gone"], .array([]))
        _ = try await say(.trackerEventsSeen, word)
        left = await notices()
        XCTAssertNil(left)
        var delivered = try await packets()
        XCTAssertNotNil(delivered.first?.delivered)
        var due = await owed()
        XCTAssertEqual(due, "comments " + (try record()))
        let again = try await comment("a", ["why?", "drop it"])
        XCTAssertNil(again["word"], "it has them")

        func answer(_ number: Int) -> JSONValue {
            .array([.object(["comment": .number(Double(number)), "packet": .number(1), "fixed": .bool(true)])])
        }
        let first = try await ask(
            .answerComments, ["changes": .string(try record()), "answers": answer(1)], Self.sessionCaller)
        XCTAssertEqual(first["open_comments"], .array([.number(2)]))
        due = await owed()
        XCTAssertNotNil(due)
        try await ask(.answerComments, ["changes": .string(try record()), "answers": answer(2)], Self.sessionCaller)
        due = await owed()
        XCTAssertNil(due, "all of them answered")
        delivered = try await packets()
        XCTAssertEqual(delivered.count, 1)
    }

    /// Not typed, they are left as a notice, and the packet is delivered
    /// once that is taken.
    func testCommentsNotTypedWaitAsANotice() async throws {
        try await say("first")
        let sent = try await comment("a")
        _ = try await say(.trackerEventsMissed, try XCTUnwrap(word(sent)))
        let left = await notices()
        XCTAssertEqual(
            left,
            "Saqlume: the owner sent you 1 comment on your changes \(try record()), packet 1. Read it with "
                + "answer_comments, answers empty and nothing else, and answer it with the same tool.")
        let late = try await say(.trackerEventsWait, try XCTUnwrap(word(sent)))
        XCTAssertEqual(late["gone"], .array([.string(try XCTUnwrap(word(sent)))]), "typed now it would come twice")
        try await cycle()
        var known = try await packets()
        XCTAssertNil(known.first?.delivered)

        let box = await running.daemon.commentNoticeBox
        XCTAssertNotNil(box?.take(vendor: .claude, sessionID: Self.one))
        try await cycle()
        known = try await packets()
        XCTAssertNotNil(known.first?.delivered)
        let due = await owed()
        XCTAssertNotNil(due)
    }

    /// No console in the window: a notice at once. Sent again to one that
    /// has come up, it is typed, and the notice goes.
    func testCommentsWithNowhereToTypeThem() async throws {
        try await say("first")
        let sent = try await comment("a", typed: false, process: Self.process(4_141, 1, Self.claude, "claude"))
        XCTAssertNil(sent["word"])
        let name = await running.daemon.commentNoticeBox?.names().first
        XCTAssertEqual(LeaseNoticeBox.process(ofNotice: name ?? "")?.pid, 4_141, "that console's alone")
        let again = try await comment("a", process: Self.process(4_141, 1, Self.claude, "claude"))
        XCTAssertNotNil(again["word"])
        let left = await notices()
        XCTAssertNil(left)
    }

    func testClearTakesTheNoticeAway() async throws {
        try await say("first")
        repo.write("1\n", "one")
        try await comment("a", typed: false)
        let held = try await comment("b")
        try await hook("SessionEnd", reason: "clear")
        let isGone = try await isGone()
        XCTAssertTrue(isGone)
        _ = try await say(.trackerEventsMissed, try XCTUnwrap(word(held)))
        let names = await running.daemon.commentNoticeBox?.names()
        XCTAssertEqual(names, [])
    }

    /// The helper went before the window said what became of a packet.
    func testAHelperStartedAnewLeavesTheNotice() async throws {
        try await say("first")
        try await comment("a")
        await running.runtime.shutdown()
        fixture.trackerEventPatience = .milliseconds(20)
        running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        await running.daemon.sweepSessionChanges()
        var left: String?
        for _ in 0..<100 where left == nil {
            try await Task.sleep(for: .milliseconds(20))
            left = await notices()
        }
        XCTAssertNotNil(left)
    }

    func testASessionReadsWhatWaits() async throws {
        try await say("first")
        try await comment("a", ["why?", "and this?"], words: "In general fine.", typed: false)
        let key = "claude-" + Self.one
        let old = try record()
        // Another repository, and changes of their own.
        let second = try ChangeRepo()
        defer { second.remove() }
        second.write("1\n", "a")
        second.commit("the first")
        try await say("second", cwd: second.project)
        let new = try XCTUnwrap(
            SessionChangeDesk.kept(base: fixture.root.path, session: key).compactMap { $0.load(key)?.id }.first { $0 != old })
        try await comment("b", ["and here"], record: new)
        // On the changes in the repository it left: nothing parts here.
        try await comment("c", ["once more"], record: old)

        let read = try await ask(.answerComments, ["answers": .array([])], Self.sessionCaller)
        guard case let .array(rows)? = read["comments"] else { return XCTFail("\(read)") }
        let told = rows.compactMap { row -> String? in
            guard case let .object(row) = row, case let .string(changes)? = row["changes"],
                case let .string(words)? = row["words"], case let .string(lines)? = row["lines"]
            else { return nil }
            XCTAssertEqual(row["code"], .array([.string("+1")]))
            return "\(changes == old ? "old" : "new") \(lines) \(words)"
        }
        XCTAssertEqual(
            Set(told), ["old line 1 why?", "old line 1 and this?", "old line 1 once more", "new line 1 and here"])
        XCTAssertEqual(
            read["packets"],
            .array([
                .object(["changes": .string(old), "packet": .number(1), "words": .string("In general fine.")])
            ]), "once, and only of a packet with words of its own")
        let left = await notices()
        XCTAssertNil(left, "read, it is told no more")
        let bounds = SessionChangeDesk.kept(base: fixture.root.path, session: key).first { $0.load(key)?.id == new }?
            .load(key)?.boundaries.compactMap(\.packet)
        XCTAssertEqual(bounds, [1])

        let answers: JSONValue = .array([.object(["comment": .number(1), "packet": .number(1), "fixed": .bool(true)])])
        let unnamed = await refusal { try await self.ask(.answerComments, ["answers": answers], Self.sessionCaller) }
        XCTAssertEqual(unnamed, "changes_unnamed")
        let wrong = await refusal {
            try await self.ask(.answerComments, ["changes": .string("zzzzzzzz"), "answers": answers], Self.sessionCaller)
        }
        XCTAssertEqual(wrong, "changes_not_yours")
        try await ask(.answerComments, ["changes": .string(new), "answers": answers], Self.sessionCaller)
        let mine = try await ask(.answerComments, ["changes": .string(old), "answers": .array([])], Self.sessionCaller)
        guard case let .array(waiting)? = mine["comments"] else { return XCTFail("\(mine)") }
        XCTAssertEqual(waiting.count, 3, "its number is of its own changes alone")
    }

    /// Closed before the session heard of it, there is nothing to tell.
    func testACommentClosedIsNotTold() async throws {
        try await say("first")
        try await comment("a", typed: false)
        try await ask(
            .closeSessionComment,
            [
                "session": .string("claude-" + Self.one), "record": .string(try record()), "comment": .number(1),
                "closed": .bool(true),
            ])
        let left = await notices()
        XCTAssertNil(left)
    }

    // MARK: The wire

    func testOnlyTheWindowSendsComments() async throws {
        try await say("first")
        let of: [String: JSONValue] = ["session": .string("claude-" + Self.one), "record": .string(try record())]
        let packet: JSONValue = .object([
            "id": .string("a"),
            "comments": .array([
                .object([
                    "id": .string("a-1"), "text": .string("why?"),
                    "place": .object(["file": .string("one"), "at": .number(1)]),
                ])
            ]),
        ])
        for (kind, more) in [
            (HelperRouteKind.sessionComments, [:]),
            (.sendSessionComments, ["typed": .bool(true), "packet": packet]),
            (.closeSessionComment, ["comment": .number(1), "closed": .bool(true)]),
        ] as [(HelperRouteKind, [String: JSONValue])] {
            let payload = of.merging(more) { $1 }
            let refused = await refusal { try await self.ask(kind, payload, Self.sessionCaller) }
            XCTAssertEqual(refused, TrackerRouteRefusal.ownerOnly.routeFailureCode, "\(kind)")
            XCTAssertThrowsError(try HelperRouteRequest.decode(kind: kind, payload: more), "\(kind)")
            let gone = await refusal {
                try await self.ask(kind, payload.merging(["record": .string("zzzzzzzz")]) { $1 })
            }
            XCTAssertEqual(gone, "session_changes_gone", "\(kind)")
        }
    }

    func testOnlyTheWindowIsAnswered() async throws {
        let session = JSONValue.string("claude-" + Self.one)
        let refused = await refusal { _ = try await self.ask(.describeTaskChanges, ["session": session], Self.sessionCaller) }
        XCTAssertEqual(refused, TrackerRouteRefusal.ownerOnly.routeFailureCode)
        let wrong: [(HelperRouteKind, [String: JSONValue])] = [
            (.describeTaskChanges, ["session": session, "project": .string("/app"), "number": .number(1)]),
            (.describeTaskChanges, ["session": session, "record": .string("abcdefgh")]),
            (.describeTaskChanges, ["session": .string("../claude-one")]),
            (.describeTaskChanges, ["session": .string("12")]),
            (.taskChangesFiles, ["session": session, "from": .number(1), "to": .null]),
            (.keepChangeTexts, ["session": session, "blobs": .array([.string(String(repeating: "a", count: 40))])]),
        ]
        for (kind, payload) in wrong {
            XCTAssertThrowsError(try HelperRouteRequest.decode(kind: kind, payload: payload), "\(payload)")
        }
    }

    /// An answer is a line with a limit: long words are cut, all alike.
    func testLongWordsAreCut() {
        func payload(_ count: Int, _ length: Int) -> [JSONValue] {
            var summary = SessionChangeSummary(id: "abcdefgh")
            summary.stretches = (1...count).map {
                .init(
                    from: SessionBoundary(id: $0, kind: .message, at: $0, said: String(repeating: "ж", count: length)),
                    to: nil, root: "/app")
            }
            guard case let .array(all)? = LiveHelperDaemon.sessionChangesPayload(
                summary, session: "claude-one", project: "/app")["stretches"]
            else { return [] }
            return all
        }
        func said(_ row: JSONValue?) -> (count: Int, isCut: Bool) {
            guard case let .object(row)? = row, case let .string(words)? = row["said"] else { return (-1, false) }
            return (words.count, row["said_cut"] == .bool(true))
        }
        XCTAssertTrue(said(payload(10, 20_000).last) == (20_000, false))
        XCTAssertTrue(said(payload(11, 20_000).last) == (600, true))
        XCTAssertTrue(said(payload(1_000, 20_000).last) == (200, true))
        XCTAssertTrue(said(payload(5_000, 20_000).last) == (0, true))
    }
}

extension LiveHelperDaemon {
    /// As a taking of [root] that did not end in time leaves it.
    fileprivate func leaveAlone(_ root: String, until: Date) { sessionChanges.quiet[root] = until }
}
