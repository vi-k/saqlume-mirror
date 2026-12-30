import Foundation
import XCTest

@testable import SaqlumeCore

/// Task 388 on the desk, in a project that is a git repository: what the
/// tracker records for a reviewer's brief as the task goes. The design is
/// `docs/records/2026-12-16-review-brief-design.md`.
final class TrackerReviewBriefDeskTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.saqlume/tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let now = ISO8601DateFormatter().date(from: "2026-12-16T10:40:00Z")!
    private let a = TrackerAgent(holder: "claude A", author: "session a")

    private let workflow: TrackerWorkflowChoice = {
        let text = """
            # Task

            ## Plan {id: plan}
            Plan it.

            ## Build {id: build}
            Build it.

            ## Review {id: review, rounds: 3, findings}
            Review it.

            ## Acceptance {id: acceptance, gate}
            Hand it over.
            """
        guard case let .success(parsed) = TrackerWorkflow.parse(text) else {
            fatalError("the test workflow does not parse")
        }
        return TrackerWorkflowChoice(workflow: parsed, origin: .project, files: [], standardIsNewer: false)
    }()

    private static let noReleases: TrackerWorkflowChoice = {
        let text = TrackerWorkflowStandard.copyText(.en)
            .replacingOccurrences(of: "{releases: accumulate}", with: "{releases: none}")
        guard case let .success(parsed) = TrackerWorkflow.parse(text), parsed.releases == .none else {
            fatalError("the workflow without releases does not parse")
        }
        return TrackerWorkflowChoice(workflow: parsed, origin: .project, files: [], standardIsNewer: false)
    }()

    override func setUpWithError() throws {
        try XCTSkipIf(TrackerHistory.git() == nil, "no git on this machine")
        project = testTemporaryRoot + "/sl-" + String(UUID().uuidString.prefix(8).lowercased())
        try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
        git(["init", "-q", "-b", "main"])
        commit("first")
    }

    override func tearDown() {
        try? fm.removeItem(atPath: project)
        super.tearDown()
    }

    // MARK: Helpers

    @discardableResult
    private func git(_ arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: TrackerHistory.git()!)
        process.arguments = ["-c", "user.name=Test", "-c", "user.email=test@localhost"] + arguments
        process.currentDirectoryURL = URL(fileURLWithPath: project)
        process.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try? process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A commit of the project's own, the tracker's folder left out.
    @discardableResult
    private func commit(_ name: String) -> String {
        fm.createFile(atPath: "\(project)/\(name).txt", contents: Data("\(name)\n".utf8))
        git(["add", "--", "\(name).txt"])
        git(["commit", "-q", "-m", name])
        return git(["rev-parse", "HEAD"])
    }

    private func taskFile() -> String {
        let names = (try? fm.contentsOfDirectory(atPath: tracker)) ?? []
        let folder = names.first { $0.hasPrefix("1-") } ?? "1-zadacha"
        return tracker + "/" + folder + "/task.md"
    }

    private func doc() -> TrackerDocument {
        TrackerFormat.parse((try? String(contentsOfFile: taskFile(), encoding: .utf8)) ?? "")
    }

    /// Task 1 working on [stage], the stages [entered] entered before.
    private func working(_ stage: String, entered: String, more: [(String, String)] = []) async throws
        -> TrackerDesk
    {
        try? fm.removeItem(atPath: tracker.parentPath)
        let now = self.now
        let desk = TrackerDesk(project: project, clock: { now }, zone: zone, isLive: { _ in true })
        _ = try await desk.apply(.create)
        _ = try await desk.apply(.addTask(epic: nil, title: "Задача", body: nil, after: nil))
        let keys: [(String, String)] =
            [
                ("title", "Задача"), ("status", "working"), ("session", a.holder), ("mode", "interactive"),
                ("workflow", "1"),
                ("stage", stage), ("entered", entered),
            ].filter { key in !more.contains { $0.0 == key.0 } } + more
        let text = "---\n" + keys.map { "\($0.0): \($0.1)\n" }.joined() + "---\nBody.\n"
        try text.write(toFile: tracker + "/1-zadacha/task.md", atomically: false, encoding: .utf8)
        await desk.rescan()
        return desk
    }

    private func step(_ key: String) -> TrackerChange {
        .agentStage(number: 1, by: a, stage: key, skip: nil, workflow: workflow, expecting: nil, rework: false)
    }

    // MARK: Where the work began

    func testTheFirstStepOntoBuildRecordsTheMainBranchsTip() async throws {
        let tip = git(["rev-parse", "HEAD"])
        let desk = try await working("plan", entered: "plan")
        _ = try await desk.apply(step("build"))
        XCTAssertEqual(doc().start, tip)
    }

    /// The work is shown into the main branch, the task goes back and on
    /// again: the start stays where the work began, or the base would cut
    /// the shown work out of the review (design, round 3, finding 1).
    func testAStepOntoBuildAgainKeepsTheStart() async throws {
        let tip = git(["rev-parse", "HEAD"])
        let desk = try await working("plan", entered: "plan")
        _ = try await desk.apply(step("build"))
        commit("shown")
        _ = try await desk.apply(step("plan"))
        _ = try await desk.apply(step("build"))
        XCTAssertEqual(doc().start, tip)
    }

    func testTheOwnersReturnKeepsTheStart() async throws {
        let tip = git(["rev-parse", "HEAD"])
        let desk = try await working("plan", entered: "plan")
        _ = try await desk.apply(step("build"))
        _ = try await desk.apply(step("review"))
        commit("shown")
        _ = try await desk.apply(.returnToStage(number: 1, stage: "build", text: "переделай", workflow: workflow))
        XCTAssertEqual(doc().start, tip)
        _ = try await desk.apply(.agentStatus(number: 1, by: a, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(step("review"))
        XCTAssertEqual(doc().start, tip)
    }

    /// A task on the build stage before this build has none, and gets none
    /// stepping onto it again: its brief says what that costs.
    func testATaskThatEnteredBuildBeforeGetsNoStart() async throws {
        let desk = try await working("plan", entered: "plan, build")
        _ = try await desk.apply(step("build"))
        XCTAssertNil(doc().start)
    }

    func testAProjectOutsideGitHasNoStart() async throws {
        try fm.removeItem(atPath: project + "/.git")
        let desk = try await working("plan", entered: "plan")
        _ = try await desk.apply(step("build"))
        XCTAssertNil(doc().start)
    }

    /// Done and opened again: new work on what is merged already, from the
    /// main branch's tip now. Dropped and opened again: the same work, its
    /// start kept (design, round 4, finding 2).
    func testAReopenedDoneTaskStartsAnewAndADroppedOneKeepsItsStart() async throws {
        let first = git(["rev-parse", "HEAD"])
        var desk = try await working("plan", entered: "plan")
        _ = try await desk.apply(step("build"))
        _ = try await desk.apply(.setStatus(number: 1, status: .done, workflow: Self.noReleases))
        let later = commit("later")
        _ = try await desk.apply(.reopen(number: 1))
        XCTAssertEqual(doc().start, later)
        XCTAssertNotEqual(first, later)

        desk = try await working("plan", entered: "plan")
        _ = try await desk.apply(step("build"))
        let kept = doc().start
        _ = try await desk.apply(.setStatus(number: 1, status: .dropped, workflow: Self.noReleases))
        commit("after")
        _ = try await desk.apply(.reopen(number: 1))
        XCTAssertEqual(doc().start, kept)
    }

    // MARK: The header

    /// A judge's briefs (task 389) share the numbers of the reviewer's, and
    /// an item that does not read is passed over.
    func testTheJudgesBriefsShareTheNumbers() {
        var doc = TrackerFormat.parse("---\nstatus: working\nbriefs: 1=review:abc, 3=review:def\n---\n")
        doc.setJudgeBriefs([TrackerJudgeBriefIssue(number: 2, on: 1), TrackerJudgeBriefIssue(number: 4, on: 3)])
        let read = TrackerFormat.parse(TrackerFormat.replacingHeader(in: "---\n---\n", with: doc))
        XCTAssertEqual(read.value("judge_briefs"), "2=1, 4=3")
        XCTAssertEqual(read.judgeBriefs.map(\.on), [1, 3])
        XCTAssertEqual(read.briefs.map(\.number), [1, 3])
        XCTAssertEqual(read.nextBriefNumber, 5)
        let broken = TrackerFormat.parse("---\njudge_briefs: 2, 0=1, 3=x, 6=5\n---\n")
        XCTAssertEqual(broken.judgeBriefs, [TrackerJudgeBriefIssue(number: 6, on: 5)])
    }

    func testTheHeaderKeysReadBackAsWritten() {
        var doc = TrackerFormat.parse("---\nstatus: working\n---\n")
        doc.setBriefs([
            TrackerBriefIssue(number: 1, stage: "design", commit: "abc"),
            TrackerBriefIssue(number: 2, stage: "review", commit: nil),
        ])
        doc.setAcceptedFiles(
            [TrackerAcceptedFile(stage: "requirements", name: "req.md", blob: "a1", byOwner: true)],
            of: "requirements")
        doc.setAcceptedFiles(
            [TrackerAcceptedFile(stage: "design", name: "design.md", blob: "b2", byOwner: false)], of: "design")
        doc.setAcceptedFiles(
            [TrackerAcceptedFile(stage: "design", name: "design.md", blob: "c3", byOwner: true)], of: "design")
        let read = TrackerFormat.parse(TrackerFormat.replacingHeader(in: "---\n---\n", with: doc))
        XCTAssertEqual(read.value("briefs"), "1=design:abc, 2=review:")
        XCTAssertEqual(read.briefs.map(\.commit), ["abc", nil])
        XCTAssertEqual(read.nextBriefNumber, 3)
        XCTAssertEqual(read.value("accepted_files"), "requirements:req.md=a1, design:design.md=c3")
        XCTAssertEqual(
            TrackerAcceptedFile(written: "design:design.md=b2:auto"),
            TrackerAcceptedFile(stage: "design", name: "design.md", blob: "b2", byOwner: false))
        // Broken by hand: read as missing, never as something else.
        XCTAssertNil(TrackerBriefIssue(written: "x=review:abc"))
        XCTAssertNil(TrackerBriefIssue(written: "0=review:abc"))
        XCTAssertNil(TrackerAcceptedFile(written: "design.md=zz"))
    }

    // MARK: The documents of a gate

    private let gated: TrackerWorkflowChoice = {
        let text = """
            # Task

            ## Design {id: design, gate}
            Design it.

            ## Plan {id: plan}
            Plan it.

            ## Acceptance {id: acceptance, gate}
            Hand it over.
            """
        guard case let .success(parsed) = TrackerWorkflow.parse(text) else {
            fatalError("the gated workflow does not parse")
        }
        return TrackerWorkflowChoice(workflow: parsed, origin: .project, files: [], standardIsNewer: false)
    }()

    private func put(_ name: String, _ text: String) {
        fm.createFile(atPath: tracker + "/1-zadacha/" + name, contents: Data(text.utf8))
    }

    private func hand(_ files: [String]?, reason: String? = nil) -> TrackerChange {
        .agentStatus(
            number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: gated, reason: reason,
            files: files)
    }

    private func blob(_ text: String) -> String {
        TrackerFolderContent.blobHash(Data(text.utf8), hashLength: 40)
    }

    /// The owner accepts by the press the documents as handed over; a
    /// change after it is no part of what they accepted.
    func testTheDocumentsHandedOverAreRecordedAsThePressAcceptsThem() async throws {
        let desk = try await working("design", entered: "design")
        put("design.md", "решение")
        put("sheet.html", "<p>лист</p>")
        try await ReviewFlow.layDesignReviewed(taskFile(), zone: zone, desk: desk)
        _ = try await desk.apply(hand(["design.md", "sheet.html", "design.md"]))
        XCTAssertEqual(doc().gateFiles, ["design.md", "sheet.html"])
        XCTAssertTrue(
            doc().entries.contains {
                $0.text.trimmingCharacters(in: .newlines) == "documents of stage design by a: design.md, sheet.html"
            },
            "\(doc().entries.map(\.text))")
        _ = try await desk.apply(.acceptStage(number: 1, stage: "design", since: doc().wait, workflow: gated))
        put("design.md", "правка после принятия")
        _ = try await desk.apply(
            .agentStage(number: 1, by: a, stage: "plan", skip: nil, workflow: gated, expecting: nil))
        XCTAssertEqual(
            doc().acceptedFiles,
            [
                TrackerAcceptedFile(stage: "design", name: "design.md", blob: blob("решение"), byOwner: true),
                TrackerAcceptedFile(stage: "design", name: "sheet.html", blob: blob("<p>лист</p>"), byOwner: true),
            ])
        XCTAssertEqual(doc().gateFiles, [], "the next gate names its own")
        XCTAssertEqual(doc().stage, "plan")
    }

    func testANameThatIsNoFileOfTheTaskIsRefusedAndNothingWritten() async throws {
        let desk = try await working("design", entered: "design")
        put("design.md", "решение")
        try await ReviewFlow.layDesignReviewed(taskFile(), zone: zone, desk: desk)
        let before = try String(contentsOfFile: taskFile(), encoding: .utf8)
        for name in ["missing.md", "task.md", "../design.md", "a,b.md"] {
            do {
                _ = try await desk.apply(hand(["design.md", name]))
                XCTFail("\(name) taken")
            } catch let TrackerRefusal.noGateFile(number, refused) {
                XCTAssertEqual(number, 1)
                XCTAssertEqual(refused, name)
            }
        }
        XCTAssertEqual(try String(contentsOfFile: taskFile(), encoding: .utf8), before)
        XCTAssertEqual(TrackerRefusal.noGateFile(1, "x").routeFailureCode, "tracker_no_gate_file")
    }

    /// In auto the session names the documents stepping on from the gate:
    /// recorded at once, marked as never accepted (the owner's choice 2A).
    func testInAutoTheStepFromTheGateRecordsTheDocumentsAsNotAccepted() async throws {
        let desk = try await working("design", entered: "design", more: [("mode", "auto")])
        put("design.md", "решение")
        try await ReviewFlow.layDesignReviewed(taskFile(), zone: zone, desk: desk)
        _ = try await desk.apply(
            .agentStage(
                number: 1, by: a, stage: "plan", skip: nil, workflow: gated, expecting: nil, files: ["design.md"]))
        XCTAssertEqual(
            doc().acceptedFiles,
            [TrackerAcceptedFile(stage: "design", name: "design.md", blob: blob("решение"), byOwner: false)])
        XCTAssertTrue(
            doc().entries.contains {
                $0.text.trimmingCharacters(in: .newlines) == "documents of stage design by a: design.md"
            })
    }

    /// A handing over again names its documents anew: none named, none
    /// kept from the last one; a call with a reason leaves them.
    func testAHandingOverWithoutDocumentsTakesTheOldListAway() async throws {
        let desk = try await working("design", entered: "design")
        put("design.md", "решение")
        try await ReviewFlow.layDesignReviewed(taskFile(), zone: zone, desk: desk)
        _ = try await desk.apply(hand(["design.md"]))
        _ = try await desk.apply(hand(nil, reason: "нужен ответ"))
        XCTAssertEqual(doc().gateFiles, ["design.md"])
        _ = try await desk.apply(hand(nil))
        XCTAssertEqual(doc().gateFiles, [])
    }

    // MARK: Giving a brief

    private func brief(
        _ folder: String? = nil, files: [String]? = ["design.md"], workflow: TrackerWorkflowChoice? = nil
    ) -> TrackerChange {
        .startReview(
            number: 1, by: a,
            start: ReviewStart(
                folder: folder ?? project, files: files, id: ReviewFlow.newID(),
                reviewer: .run(ReviewFlow.reviewer, out: []), judge: .run(ReviewFlow.judge, out: [])),
            workflow: workflow ?? gated, language: .ru)
    }

    /// The round asked for with `brief` comes back with no findings.
    private func clean(_ desk: TrackerDesk, workflow: TrackerWorkflowChoice? = nil) async throws {
        try await ReviewFlow(desk: desk, by: a, folder: project, workflow: workflow ?? gated).reviewed([])
    }

    /// The owner stops the round asked for, and lets it go again.
    private func again(_ desk: TrackerDesk, _ files: [String]) async throws {
        let flow = ReviewFlow(desk: desk, by: a, folder: project, workflow: gated)
        try await flow.change(.stopped)
        _ = try await desk.apply(.comment(number: 1, text: "ещё раз", images: [], workflow: gated))
        _ = try await desk.apply(flow.start(files: files, quote: "ещё раз"))
    }

    private func package(_ n: Int) -> [String: Data] {
        TrackerDesk.files(under: tracker + "/1-zadacha/briefs/\(n)")
    }

    private func text(_ n: Int, _ path: String = "brief.md") -> String {
        String(decoding: package(n)[path] ?? Data(), as: UTF8.self)
    }

    func testADesignBriefIsAPackageInTheTaskWithItsNumberAndNote() async throws {
        let head = git(["rev-parse", "HEAD"])
        let desk = try await working("design", entered: "design")
        put("design.md", "решение")
        _ = try await desk.apply(brief())
        let last = await desk.lastBrief
        let given = try XCTUnwrap(last)
        XCTAssertEqual(given.number, 1)
        XCTAssertEqual(given.folder, "1-zadacha/briefs/1")
        let files = package(1)
        XCTAssertEqual(Set(files.keys), ["brief.md", "about.md", "manifest.txt", "subject/design.md"])
        XCTAssertTrue(TrackerBriefPackage.isWhole(files))
        XCTAssertEqual(
            given.id,
            String(TrackerBriefPackage.sha256(files["manifest.txt"]!).prefix(12)), "the owner can count it")
        let brief = text(1)
        XCTAssertTrue(brief.hasPrefix("# Задание ревьюеру 1: задача #1 «Задача», ревью проектного решения\n"), brief)
        XCTAssertTrue(brief.contains("Задание \(given.id)."))
        XCTAssertTrue(brief.contains("его готовый клон на коммите `\(head)`"))
        XCTAssertTrue(brief.contains("`subject/design.md`"))
        XCTAssertEqual(doc().briefs, [TrackerBriefIssue(number: 1, stage: "design", commit: head)])
        XCTAssertTrue(
            doc().entries.contains { $0.text.trimmingCharacters(in: .newlines) == "brief 1 of stage design given to Saqlume" },
            "\(doc().entries.map(\.text))")
    }

    /// The session hears what the reviewer gets (task 575): a file put into
    /// the task is none of it, and an accepted document goes as accepted.
    func testTheSessionIsToldWhatTheReviewerGets() async throws {
        let desk = try await working("design", entered: "design", more: [("mode", "auto")])
        put("design.md", "решение")
        put("sheet.html", "лист")
        try await ReviewFlow.layDesignReviewed(taskFile(), zone: zone, desk: desk)
        func gets(_ n: Int) async throws -> ReviewerGets {
            let index = await desk.index()
            let item = try XCTUnwrap(index.item(1))
            return await desk.reviewerGets(n, of: item, doc: doc())
        }
        _ = try await desk.apply(
            .agentStage(
                number: 1, by: a, stage: "plan", skip: nil, workflow: gated, expecting: nil,
                files: ["design.md", "sheet.html"]))
        for stage in ["build", "review"] {
            _ = try await desk.apply(
                .agentStage(number: 1, by: a, stage: stage, skip: nil, workflow: workflow, expecting: nil))
        }
        put("sheet.html", "лист, правка")
        put("other-repository.patch", "+ строка")
        let head = commit("work")
        _ = try await desk.apply(brief(files: nil, workflow: workflow))

        let given = try await gets(1)
        XCTAssertEqual(
            given,
            ReviewerGets(
                commit: head, subject: [],
                accepted: [
                    .init(stage: "design", name: "design.md", changed: false),
                    .init(stage: "design", name: "sheet.html", changed: true),
                ]))
        XCTAssertTrue(given.text.contains(head.prefix(12)), given.text)
        XCTAssertTrue(
            given.text.contains(
                "of the files put into the task only design.md as accepted at stage design; sheet.html as accepted at "
                    + "stage design, without what was changed in it since."), given.text)
        XCTAssertFalse(given.text.contains("other-repository.patch"))

        // A round that goes on after its gate is passed anew, with the sheet
        // as it is now and a document of another name: its package is as it
        // was, and so is the answer.
        var anew = doc()
        anew.setAcceptedFiles(
            [
                TrackerAcceptedFile(stage: "design", name: "sheet.html", blob: blob("лист, правка"), byOwner: true),
                TrackerAcceptedFile(stage: "design", name: "other.md", blob: blob("другое"), byOwner: true),
            ], of: "design")
        let index = await desk.index()
        let after = await desk.reviewerGets(1, of: try XCTUnwrap(index.item(1)), doc: anew)
        XCTAssertEqual(
            after.accepted,
            [
                .init(stage: "design", name: "sheet.html", changed: true),
                .init(stage: "design", name: "design.md", changed: false),
            ])
    }

    func testOnDesignTheReviewerGetsTheFilesNamed() async throws {
        let desk = try await working("design", entered: "design")
        put("design.md", "решение")
        put("notes.txt", "черновик")
        _ = try await desk.apply(brief())
        let index = await desk.index()
        let item = try XCTUnwrap(index.item(1))
        let given = await desk.reviewerGets(1, of: item, doc: doc())
        XCTAssertEqual(given.subject, ["design.md"])
        XCTAssertEqual(given.accepted, [])
    }

    /// The owner's words since are in the summary of the task, so the brief
    /// asked for anew is another, and the one before stays as it was.
    func testABriefAskedForAnewIsAnotherAndTheOldOneStays() async throws {
        let desk = try await working("design", entered: "design")
        put("design.md", "решение")
        _ = try await desk.apply(brief())
        put("design.md", "решение, правка")
        try await again(desk, ["design.md"])
        let changed = await desk.lastBrief
        XCTAssertEqual(changed?.number, 2)
        XCTAssertEqual(String(decoding: package(2)["subject/design.md"]!, as: UTF8.self), "решение, правка")
        XCTAssertEqual(String(decoding: package(1)["subject/design.md"]!, as: UTF8.self), "решение", "kept")
    }

    /// Handed over without files, design's documents are those its last
    /// brief reviewed.
    func testDesignHandedOverWithoutFilesNamesTheFilesOfItsLastBrief() async throws {
        let desk = try await working("design", entered: "design")
        put("design.md", "решение")
        put("sheet.html", "лист")
        _ = try await desk.apply(brief(files: ["sheet.html", "design.md"]))
        try await clean(desk)
        _ = try await desk.apply(hand(nil))
        XCTAssertEqual(doc().gateFiles, ["design.md", "sheet.html"])
    }

    func testABriefIsRefusedOffItsStagesWithoutItsFilesAndOnWorkNotCommitted() async throws {
        let desk = try await working("plan", entered: "design, plan")
        put("design.md", "решение")
        await XCTAssertThrowsAsync(try await desk.apply(brief())) {
            XCTAssertEqual(($0 as? TrackerRefusal)?.routeFailureCode, "tracker_no_review_here")
        }
        let design = try await working("design", entered: "design")
        put("design.md", "решение")
        await XCTAssertThrowsAsync(try await design.apply(brief(files: nil))) {
            XCTAssertEqual(($0 as? TrackerRefusal)?.routeFailureCode, "tracker_brief_files")
        }
        fm.createFile(atPath: project + "/loose.txt", contents: Data("x".utf8))
        await XCTAssertThrowsAsync(try await design.apply(brief())) {
            guard case let TrackerRefusal.uncommitted(number, paths, more)? = $0 as? TrackerRefusal else {
                return XCTFail("\($0)")
            }
            XCTAssertEqual(number, 1)
            XCTAssertEqual(paths, ["loose.txt"])
            XCTAssertEqual(more, 0)
        }
        XCTAssertEqual(doc().briefs, [])
    }

    /// A folder inside a worktree names its root and branch; a folder of
    /// another repository is refused.
    func testAWorktreeIsNamedByItsRootAndAnotherRepositoryIsRefused() async throws {
        let copy = project + "-wt"
        git(["worktree", "add", "-q", "-b", "work", copy])
        defer { try? fm.removeItem(atPath: copy) }
        try fm.createDirectory(atPath: copy + "/sub", withIntermediateDirectories: true)
        let desk = try await working("design", entered: "design")
        put("design.md", "решение")
        // Refused first: once begun, the review going is the refusal.
        let other = project + "-other"
        try fm.createDirectory(atPath: other, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: other) }
        _ = TrackerHistory.runInFolder(["init", "-q"], folder: other, seconds: 10)
        await XCTAssertThrowsAsync(try await desk.apply(brief(other))) {
            XCTAssertEqual(($0 as? TrackerRefusal)?.routeFailureCode, "tracker_brief_folder")
        }
        XCTAssertNil(doc().reviewRun)

        _ = try await desk.apply(brief(copy + "/sub"))
        let root = try XCTUnwrap(ProjectGit.root(of: copy))
        XCTAssertTrue(text(1).contains("Репозиторий `\(root)`, ветка `work`"), text(1))
    }

    /// A review of the work: the base from the start, what the main branch
    /// took since, the round open.
    func testAReviewBriefCountsFromTheStartAndNamesWhatTheMainBranchTook() async throws {
        let desk = try await working("plan", entered: "plan")
        _ = try await desk.apply(step("build"))
        let start = try XCTUnwrap(doc().start)
        git(["checkout", "-q", "-b", "work"])
        let mine = commit("mine")
        git(["checkout", "-q", "main"])
        let shown = commit("shown")
        git(["checkout", "-q", "work"])
        git(["rebase", "-q", "main"])
        git(["checkout", "-q", "main"])
        let copy = project + "-wt"
        git(["worktree", "add", "-q", copy, "work"])
        defer { try? fm.removeItem(atPath: copy) }
        _ = try await desk.apply(step("review"))
        _ = try await desk.apply(brief(copy, files: nil, workflow: workflow))
        let brief = text(1)
        XCTAssertTrue(brief.contains("ревью работы, круг 1\n"), brief)
        XCTAssertTrue(brief.contains("`git diff \(start) "), brief)
        XCTAssertTrue(brief.contains("  - `\(shown)` shown"), brief)
        XCTAssertFalse(brief.contains(mine), "the rebased commit is the range's own")
        XCTAssertTrue(brief.contains("Ревью полное"))
    }

    func testAProjectOutsideGitIsLookedAtInPlace() async throws {
        try fm.removeItem(atPath: project + "/.git")
        let desk = try await working("design", entered: "design")
        put("design.md", "решение")
        _ = try await desk.apply(brief("/nowhere"))
        XCTAssertTrue(text(1).contains("Проект без истории версий: смотри папку `\(project)`"), text(1))
        XCTAssertEqual(doc().briefs, [TrackerBriefIssue(number: 1, stage: "design", commit: nil)])
    }

    /// The reviewer's copy outside the tracker is laid whole, and laid anew
    /// when it is missing a file or differs by a byte.
    func testTheCopyIsLaidAnewWhenItIsNotWhole() async throws {
        let desk = try await working("design", entered: "design")
        put("design.md", "решение")
        _ = try await desk.apply(brief())
        let source = tracker + "/1-zadacha/briefs/1"
        let copy = LiveHelperDaemon.briefCopy(base: project + "-helper", project: project, task: 1, brief: 1)
        defer { try? fm.removeItem(atPath: project + "-helper") }
        try LiveHelperDaemon.layBriefCopy(from: source, to: copy)
        XCTAssertEqual(TrackerDesk.files(under: copy), package(1))
        try Data("подмена".utf8).write(to: URL(fileURLWithPath: copy + "/about.md"))
        try fm.removeItem(atPath: copy + "/subject/design.md")
        try LiveHelperDaemon.layBriefCopy(from: source, to: copy)
        XCTAssertEqual(TrackerDesk.files(under: copy), package(1))
    }

    // MARK: The brief of a round's result

    private func notes() -> [String] {
        doc().entries.filter { $0.author == "note" }.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// The next round counts its delta from the commit of the last one's
    /// brief; the owner's Return makes the review a full one again.
    func testARoundsBriefNamesItsDeltaAndAReturnMakesItFull() async throws {
        let desk = try await working("plan", entered: "plan")
        _ = try await desk.apply(step("build"))
        let first = commit("w1")
        _ = try await desk.apply(step("review"))
        _ = try await desk.apply(brief(files: nil, workflow: workflow))
        XCTAssertTrue(text(1).contains("Ревью полное"), text(1))
        try await clean(desk, workflow: workflow)
        XCTAssertEqual(TrackerFormat.reviewResults(in: doc()).last?.brief, 1)

        let second = commit("w2")
        _ = try await desk.apply(brief(files: nil, workflow: workflow))
        XCTAssertTrue(text(2).contains("круг 2\n"), text(2))
        XCTAssertTrue(text(2).contains("`git diff \(first) \(second)`"), text(2))
        try await clean(desk, workflow: workflow)

        _ = try await desk.apply(.returnToStage(number: 1, stage: "build", text: "переделай", workflow: workflow))
        _ = try await desk.apply(.agentStatus(number: 1, by: a, status: .working, slug: nil, expecting: nil))
        commit("w3")
        _ = try await desk.apply(step("review"))
        _ = try await desk.apply(brief(files: nil, workflow: workflow))
        XCTAssertTrue(text(3).contains("Ревью полное"), text(3))
    }

    /// A branch rebased since the last round is compared by `range-diff`.
    func testARebasedBranchIsComparedByRangeDiff() async throws {
        let desk = try await working("plan", entered: "plan")
        _ = try await desk.apply(step("build"))
        let start = try XCTUnwrap(doc().start)
        git(["checkout", "-q", "-b", "work"])
        let before = commit("w1")
        git(["checkout", "-q", "main"])
        let copy = project + "-wt"
        git(["worktree", "add", "-q", copy, "work"])
        defer { try? fm.removeItem(atPath: copy) }
        _ = try await desk.apply(step("review"))
        _ = try await desk.apply(brief(copy, files: nil, workflow: workflow))
        try await clean(desk, workflow: workflow)
        commit("other")
        let rebase = Process()
        rebase.executableURL = URL(fileURLWithPath: TrackerHistory.git()!)
        rebase.arguments = ["-c", "user.name=Test", "-c", "user.email=test@localhost", "rebase", "-q", "main"]
        rebase.currentDirectoryURL = URL(fileURLWithPath: copy)
        rebase.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        try rebase.run()
        rebase.waitUntilExit()
        XCTAssertEqual(rebase.terminationStatus, 0)
        let after = git(["rev-parse", "work"])
        XCTAssertNotEqual(after, before)
        _ = try await desk.apply(step("review"))
        _ = try await desk.apply(brief(copy, files: nil, workflow: workflow))
        XCTAssertTrue(text(2).contains("`git range-diff \(start)..\(before) \(start)..\(after)`"), text(2))
    }

    /// A task that entered build before starts were recorded counts from
    /// the main branch's tip when it did, by its note's time: a show merged
    /// the work into the tip since, and the range from the tip now would be
    /// empty (trial of task 388).
    func testATaskWithNoStartCountsFromTheMainBranchWhenItEnteredBuild() async throws {
        let before = commit("before")
        try await Task.sleep(nanoseconds: 1_100_000_000)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss xxx"
        let entered = formatter.string(from: Date())
        try await Task.sleep(nanoseconds: 1_100_000_000)
        let work = commit("work")
        let desk = try await working("review", entered: "plan, build, review", more: [("rounds", "review 1"), ("reviewed", "review 0")])
        let path = tracker + "/1-zadacha/task.md"
        let header = try String(contentsOfFile: path, encoding: .utf8)
        try (header + "\n## \(entered) · note\nstage build by a\n").write(
            toFile: path, atomically: false, encoding: .utf8)
        await desk.rescan()
        _ = try await desk.apply(brief(files: nil, workflow: workflow))
        XCTAssertTrue(text(1).contains("`git diff \(before) \(work)`"), text(1))
        XCTAssertTrue(text(1).contains("когда задача вошла на «Реализацию», по времени в ленте"), text(1))
    }

    /// A correction handed after the owner's return does not bring the
    /// delta back, nor does a done task opened again keep its old one
    /// (review of task 388, round 1, findings 4 and 5).
    func testNeitherACorrectionNorAReopeningBringsTheDeltaBack() throws {
        let cycle = try XCTUnwrap(TrackerDesk.cycle(of: .task, type: nil, in: workflow))
        func doc(_ notes: [String]) -> TrackerDocument {
            TrackerFormat.parse(
                "---\ntitle: Задача\nbriefs: 1=review:abc\n---\nТело.\n\n"
                    + notes.enumerated().map { "## 2026-12-16 10:0\($0.offset):00 +00:00 · note\n\($0.element)\n\n" }
                    .joined())
        }
        let result = "findings of round 1 at stage review by a: codex\nmodels: reviewer m\nbrief: 1\n"
        let corrected = "findings corrected of round 1 at stage review by a: codex\nmodels: reviewer m\n"
        XCTAssertEqual(TrackerDesk.previousCommit(doc([result]), stage: "review", cycle: cycle), "abc")
        XCTAssertNil(
            TrackerDesk.previousCommit(
                doc([result, "returned to stage build by owner", corrected]), stage: "review", cycle: cycle))
        XCTAssertEqual(
            TrackerDesk.previousCommit(doc([result, corrected]), stage: "review", cycle: cycle), "abc",
            "a correction keeps the brief of the result it corrects")
        XCTAssertNil(TrackerDesk.previousCommit(doc([result, "reopened by the owner"]), stage: "review", cycle: cycle))
    }
}

private func XCTAssertThrowsAsync<T>(
    _ expression: @autoclosure () async throws -> T, file: StaticString = #filePath, line: UInt = #line,
    _ check: (Error) -> Void = { _ in }
) async {
    do {
        _ = try await expression()
        XCTFail("no error", file: file, line: line)
    } catch {
        check(error)
    }
}
