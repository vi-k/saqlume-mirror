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
        repo.write(".saqlume/tracker/\n.claude/\n", ".gitignore")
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
            """.write(toFile: repo.project + "/.saqlume/tracker/workflow.md", atomically: true, encoding: .utf8)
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
            for key in ["kind", "stage", "round", "packet"] {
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
            FileManager.default.contentsOfDirectory(atPath: repo.project + "/.saqlume/tracker").first { $0.hasPrefix("1-") })
        return repo.project + "/.saqlume/tracker/\(folder)/task.md"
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

    // MARK: The owner's comments on the lines (task 382)

    private func comment(_ id: String, returning: String? = nil) async throws -> HelperRouteResponse {
        var change: [String: JSONValue] = [
            "kind": .string("line_comments"), "number": .number(1),
            "packet": .object([
                "id": .string(id),
                "comments": .array([
                    .object([
                        "id": .string("c-" + id), "text": .string("Why so?"),
                        "place": .object([
                            "file": .string("m"), "at": .number(1_766_500_000), "from": .number(1),
                            "lines": .object([
                                "new": .object([
                                    "blob": .string(String(repeating: "a", count: 40)), "from": .number(1),
                                    "to": .number(1),
                                ]),
                            ]),
                            "code": .array([.string("+mine")]),
                        ]),
                    ]),
                ]),
            ]),
        ]
        if let returning { change["returning"] = .string(returning) }
        return try await owner(change)
    }

    /// The packets of the feed's entries, and whether the words of each such
    /// entry were left to the comments themselves.
    private func packets(_ kind: HelperRouteKind) async throws -> [Int] {
        let made = try await ask(
            kind, ["project": .string(repo.project), "number": .number(1)], Self.windowCaller)
        guard case let .array(entries)? = made.payload["entries"], case .object? = made.payload["line_comments"]
        else { return [] }
        return entries.compactMap { entry in
            guard case let .object(entry) = entry, case let .number(packet)? = entry["packet"] else { return nil }
            XCTAssertEqual(entry["text"], .string(""))
            return Int(packet)
        }
    }

    /// Sent, sent again, returned with, sent to nobody, and read in the
    /// archive: each packet begins one stretch.
    func testTheOwnersCommentsPartTheWork() async throws {
        let copy = repo.worktree("t")
        try await ask(.takeTask, ["task": .number(1), "folder": .string(copy)])
        try await toBuild()
        repo.write("mine\n", "m", in: copy)
        for _ in 0..<2 { _ = try await comment("one") }
        repo.write("mine\nanswered\n", "m", in: copy)
        try await ask(.setStage, ["task": .number(1), "stage": .string("trial")])
        try await ask(.setTask, ["task": .number(1), "status": .string("review")])
        _ = try await comment("two", returning: "build")
        repo.write("two\n", "n", in: copy)
        var said = try await told()
        XCTAssertEqual(
            said,
            ["start → design.md", "review design 1 → m", "rework build 1 → m", "rework trial 2 returned → n"])

        try await ask(.setTask, ["task": .number(1), "status": .string("open")])
        _ = try await comment("three")
        repo.write("another's\n", "x", in: copy)
        repo.commit("another task", in: copy)
        said = try await told()
        XCTAssertEqual(said.count, 4)
        try await ask(.takeTask, ["task": .number(1), "folder": .string(copy)])
        repo.write("three\n", "o", in: copy)
        said = try await told()
        XCTAssertEqual(said.last, "rework build 3 → o")
        XCTAssertEqual(said.count, 5)
        let live = try await packets(.trackerTask)
        XCTAssertEqual(live, [1, 2, 3])

        try await owner(["kind": .string("set_status"), "number": .number(1), "status": .string("done")])
        let archived = try await packets(.trackerArchivedTask)
        XCTAssertEqual(archived, [1, 2, 3])
        said = try await told()
        XCTAssertEqual(said.last, "rework build 3 → o")
    }

    /// Comments git did not commit stand on the disk, where the window finds
    /// them and takes them for sent: they part the work, and the session
    /// hears of them, once.
    func testCommentsGitDidNotCommitReachTheSession() async throws {
        func notice() async -> String? {
            await running.daemon.trackerNoticeBox?.take(
                vendor: .claude, sessionID: "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b")
        }
        let copy = repo.worktree("t")
        try await ask(.takeTask, ["task": .number(1), "folder": .string(copy)])
        try await toBuild()
        repo.write("mine\n", "m", in: copy)
        while await notice() != nil {}
        let lock = repo.project + "/.saqlume/.git/index.lock"
        XCTAssertTrue(FileManager.default.createFile(atPath: lock, contents: Data()))
        defer { try? FileManager.default.removeItem(atPath: lock) }

        let code = await refusal { try await self.comment("one") }
        XCTAssertEqual(code, "tracker_git_failed")
        let sent = try await packets(.trackerTask)
        XCTAssertEqual(sent, [1])
        let told = await notice()
        XCTAssertTrue(told?.contains("the owner sent you 1 comment on the changes of task 1") ?? false, told ?? "nil")
        // Sent again, it is there already.
        _ = await refusal { try await self.comment("one") }
        try FileManager.default.removeItem(atPath: lock)
        _ = try await comment("one")
        let again = await notice()
        XCTAssertFalse(again?.contains("the owner sent you 1 comment") ?? false, again ?? "nil")

        repo.write("mine\nanswered\n", "n", in: copy)
        let said = try await self.told()
        XCTAssertEqual(said, ["start → design.md", "review design 1 → m", "rework build 1 → n"])
    }

    /// Read, answered and owed: the session's side of the comments.
    func testTheSessionAnswersTheOwnersComments() async throws {
        let feeds = await running.daemon.feedDueBox
        let box = try XCTUnwrap(feeds)
        func owed() -> [FeedDue] {
            box.read(vendor: .claude, sessionID: "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b").map(FeedDue.read) ?? []
        }
        func told() async throws -> JSONValue? {
            try await ask(.describeTracker, ["task": .number(1)]).payload["line_comments"]
        }
        func answers(_ packet: Int, fixed: Bool = true, text: String? = nil) async throws -> HelperRouteResponse {
            var one: [String: JSONValue] = [
                "comment": .number(1), "packet": .number(Double(packet)), "fixed": .bool(fixed),
            ]
            one["text"] = text.map(JSONValue.string)
            return try await ask(.answerComments, ["task": .number(1), "answers": .array([.object(one)])])
        }
        let copy = repo.worktree("t")
        try await ask(.takeTask, ["task": .number(1), "folder": .string(copy)])
        try await toBuild()
        let none = try await told()
        XCTAssertNil(none)
        _ = try await comment("one")
        XCTAssertEqual(owed(), [], "not read yet")
        var open = try await told()
        XCTAssertEqual(
            open,
            .object([
                "comments": .array([
                    .object([
                        "comment": .number(1), "packet": .number(1), "file": .string("m"), "lines": .string("line 1"),
                        "words": .string("Why so?"), "answered": .bool(false),
                    ]),
                ]),
            ]))
        XCTAssertEqual(owed(), [.answer("task 1")])
        try await ask(.postTask, ["task": .number(1), "text": .string("Looking.")])
        XCTAssertEqual(owed(), [.answer("task 1")], "an entry answers no comment")
        let on = try await ask(.setStage, ["task": .number(1), "stage": .string("trial")])
        XCTAssertEqual(on.payload["open_comments"], .array([.number(1)]))
        let over = try await ask(.setTask, ["task": .number(1), "status": .string("review")])
        XCTAssertEqual(over.payload["open_comments"], .array([.number(1)]))

        let unsaid = await refusal { try await answers(1, fixed: false) }
        XCTAssertEqual(unsaid, "tracker_comment_answer_unsaid")
        _ = try await owner([
            "kind": .string("line_comments"), "number": .number(1),
            "packet": .object([
                "id": .string("two"),
                "comments": .array([.object(["comment": .number(1), "text": .string("And here.")])]),
            ]),
        ])
        var answered = try await answers(1, fixed: false, text: "The bar.")
        XCTAssertEqual(answered.payload["open_comments"], .array([.number(1)]))
        XCTAssertEqual(
            answered.payload["owner_added"],
            .array([.object(["comment": .number(1), "packet": .number(2), "words": .string("And here.")])]))
        open = try await told()
        XCTAssertEqual(owed(), [.answer("task 1")])
        answered = try await answers(2)
        XCTAssertNil(answered.payload["open_comments"])
        XCTAssertNil(answered.payload["owner_added"])
        XCTAssertEqual(owed(), [])
        open = try await told()
        guard case let .object(all)? = open, case let .array(list)? = all["comments"], case let .object(first)? = list.first
        else { return XCTFail("\(String(describing: open))") }
        XCTAssertEqual(first["answered"], .bool(true))
        XCTAssertEqual(first["words"], .string("Why so?\n\nAnd here."))
        XCTAssertEqual(owed(), [], "read again")

        // Closed by the owner, it is owed no more and told no more.
        _ = try await comment("three")
        _ = try await told()
        XCTAssertEqual(owed(), [.answer("task 1")])
        for number in 1...2 {
            _ = try await owner([
                "kind": .string("line_comment_closed"), "number": .number(1), "comment": .number(Double(number)),
                "closed": .bool(true),
            ])
        }
        XCTAssertEqual(owed(), [])
        open = try await told()
        XCTAssertNil(open)
    }

    func testAnswersAreStrictlyRead() {
        func decodes(_ answers: [JSONValue]) -> Bool {
            (try? HelperRouteRequest.decode(kind: .answerComments, payload: [
                "task": .number(1), "answers": .array(answers),
            ])) != nil
        }
        let right: [String: JSONValue] = ["comment": .number(1), "packet": .number(1), "fixed": .bool(true)]
        XCTAssertTrue(decodes([.object(right)]))
        XCTAssertFalse(decodes([]))
        XCTAssertFalse(decodes([.object(right), .object(right)]), "one comment answered twice")
        XCTAssertFalse(decodes([.object(right.merging(["mood": .string("x")]) { $1 })]))
        for key in right.keys { XCTAssertFalse(decodes([.object(right.filter { $0.key != key })]), key) }
    }

    /// What a comment's entry says of the part of the work it was put on.
    func testAPartOfTheWorkIsNamedByWhatItBeganWith() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        func said(_ kind: ChangeBoundaryKind, _ stage: String?, returned: Bool = false, packet: Int? = nil) -> String {
            LiveHelperDaemon.changeStart(
                ChangeBoundary(
                    id: 2, kind: kind, stage: stage, returned: returned, packet: packet, at: 1_766_500_000),
                zone: zone)
        }
        XCTAssertTrue(said(.rework, "trial", packet: 3).hasPrefix("after comments of packet 3 at stage trial"))
        XCTAssertTrue(said(.rework, "trial", returned: true).hasPrefix("after the owner asked for changes at stage trial"))
        XCTAssertFalse(said(.start, nil).contains("packet"))
    }

    func testRenamesAndTextsAreForTheComments() async throws {
        repo.write(ChangeRepo.lines(40), "b")
        repo.commit("a file")
        let copy = repo.worktree("t")
        try await ask(.takeTask, ["task": .number(1), "folder": .string(copy)])
        repo.git(["mv", "b", "c"], in: copy)
        let about: [String: JSONValue] = ["project": .string(repo.project), "number": .number(1)]
        let plain = try await ask(.describeTaskChanges, about, Self.windowCaller)
        XCTAssertEqual(plain.payload["line_comments"], .bool(true))
        XCTAssertNil(plain.payload["renames"])
        let asked = try await ask(.describeTaskChanges, about.merging(["renames": .bool(true)]) { $1 }, Self.windowCaller)
        XCTAssertEqual(
            asked.payload["renames"],
            .array([.object(["from": .number(1), "to": .null, "was": .string("b"), "now": .string("c")])]))
        let none = JSONValue.string(String(repeating: "a", count: 40))
        let texts = about.merging(["blobs": .array([none])]) { $1 }
        let kept = try await ask(.keepChangeTexts, texts, Self.windowCaller)
        XCTAssertEqual(kept.type, "change_texts_kept")
        XCTAssertEqual(kept.payload["missing"], .array([none]))
        let refused = await refusal { try await self.ask(.keepChangeTexts, texts) }
        XCTAssertEqual(refused, "owner_only")
        for bad: [JSONValue] in [[], [.string("m")], [.string(String(repeating: "g", count: 40))]] {
            XCTAssertThrowsError(
                try HelperRouteRequest.decode(
                    kind: .keepChangeTexts, payload: about.merging(["blobs": .array(bad)]) { $1 }))
        }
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

    /// Asked what it knew, the helper says so, or that there is nothing.
    func testWhatWasKnownIsAskedApart() async throws {
        let about: [String: JSONValue] = ["project": .string(repo.project), "number": .number(1)]
        let known = about.merging(["kept": .bool(true)]) { $1 }
        let none = try await ask(.describeTaskChanges, known, Self.windowCaller)
        XCTAssertEqual(none.payload, ["kept": .bool(false)])
        let copy = repo.worktree("t")
        try await ask(.takeTask, ["task": .number(1), "folder": .string(copy)])
        repo.write("mine\n", "m", in: copy)
        let looked = try await ask(.describeTaskChanges, about, Self.windowCaller)
        repo.write("later\n", "l", in: copy)
        let kept = try await ask(.describeTaskChanges, known, Self.windowCaller)
        XCTAssertNil(looked.payload["kept"])
        XCTAssertEqual(kept.payload, looked.payload.merging(["kept": .bool(true)]) { $1 })
        let refused = await refusal { try await self.ask(.describeTaskChanges, known) }
        XCTAssertEqual(refused, "owner_only")
        XCTAssertThrowsError(
            try HelperRouteRequest.decode(
                kind: .describeTaskChanges, payload: known.merging(["renames": .bool(true)]) { $1 }))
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
        let store = TaskChangeStore(base: fixture.root.path, project: repo.project, owner: .task(1))
        let base = await running.daemon.baseDirectory.path
        let folder = TaskChangeStore(base: base, project: repo.project, owner: .task(1)).folder
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder), store.folder)
        try await owner(["kind": .string("remove"), "number": .number(1)])
        try await owner(["kind": .string("add_task"), "title": .string("Another")])
        for _ in 0..<100 where FileManager.default.fileExists(atPath: folder) {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder))
    }
}
