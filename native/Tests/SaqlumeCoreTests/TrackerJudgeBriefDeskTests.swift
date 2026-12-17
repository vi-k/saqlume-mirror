import Foundation
import XCTest

@testable import SaqlumeCore

/// Task 389 on the desk: the judge's brief by the reviewer's report as it
/// lies in the task. The design is
/// `docs/records/2026-12-17-judge-brief-design.md`.
final class TrackerJudgeBriefDeskTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let now = ISO8601DateFormatter().date(from: "2026-12-17T10:40:00Z")!
    private let a = TrackerAgent(holder: "claude A", author: "session a")
    private let b = TrackerAgent(holder: "claude B", author: "session b")

    private let workflow: TrackerWorkflowChoice = {
        let text = """
            # Task

            ## Design {id: design, gate}
            Design it.

            ### Judge {judge}
            The design's bar.

            ## Build {id: build}
            Build it.

            ## Review {id: review, rounds: 3, findings}
            Review it.

            ### Reviewer {brief}
            Look at the logs.

            ### Judge {judge}
            The bar is docs/bar.md.

            ## Acceptance {id: acceptance, gate}
            Hand it over.
            """
        guard case let .success(parsed) = TrackerWorkflow.parse(text) else {
            fatalError("the test workflow does not parse")
        }
        return TrackerWorkflowChoice(workflow: parsed, origin: .project, files: [], standardIsNewer: false)
    }()

    override func setUpWithError() throws {
        project = testTemporaryRoot + "/sl-" + String(UUID().uuidString.prefix(8).lowercased())
        try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? fm.removeItem(atPath: project)
        super.tearDown()
    }

    // MARK: Helpers

    /// Task 1 working on [stage] in a project outside git, held by session
    /// a; task 2 deferred beside it.
    private func working(_ stage: String, entered: String, more: [(String, String)] = []) async throws -> TrackerDesk {
        let now = self.now
        let desk = TrackerDesk(project: project, clock: { now }, zone: zone, isLive: { _ in true })
        _ = try await desk.apply(.create)
        _ = try await desk.apply(.addTask(epic: nil, title: "Задача", body: nil, after: nil))
        _ = try await desk.apply(.addTask(epic: nil, title: "Другая", body: nil, after: nil))
        _ = try await desk.apply(.setStatus(number: 2, status: .deferred, workflow: workflow))
        let keys: [(String, String)] =
            [
                ("title", "Задача"), ("status", "working"), ("session", a.holder), ("mode", "interactive"),
                ("workflow", "1"), ("stage", stage), ("entered", entered),
            ].filter { key in !more.contains { $0.0 == key.0 } } + more
        let text = "---\n" + keys.map { "\($0.0): \($0.1)\n" }.joined() + "---\nBody.\n"
        try text.write(toFile: tracker + "/1-zadacha/task.md", atomically: false, encoding: .utf8)
        await desk.rescan()
        return desk
    }

    private func doc() -> TrackerDocument {
        TrackerFormat.parse((try? String(contentsOfFile: tracker + "/1-zadacha/task.md", encoding: .utf8)) ?? "")
    }

    private func notes() -> [String] {
        doc().entries.filter { $0.author == "note" }.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    private func put(_ name: String, _ text: String) {
        fm.createFile(atPath: tracker + "/1-zadacha/" + name, contents: Data(text.utf8))
    }

    private func package(_ n: Int) -> [String: Data] {
        TrackerDesk.files(under: tracker + "/1-zadacha/briefs/\(n)")
    }

    private func text(_ n: Int, _ path: String = "brief.md") -> String {
        String(decoding: package(n)[path] ?? Data(), as: UTF8.self)
    }

    private func reviewer(_ files: [String]? = nil) -> TrackerChange {
        .reviewBrief(number: 1, by: a, folder: project, files: files, workflow: workflow, language: .ru)
    }

    private func judge(_ report: String = "review-1.md", by: TrackerAgent? = nil) -> TrackerChange {
        .judgeBrief(number: 1, by: by ?? a, report: report, workflow: workflow, language: .ru)
    }

    private func step(_ key: String) -> TrackerChange {
        .agentStage(number: 1, by: a, stage: key, skip: nil, workflow: workflow, expecting: nil, rework: false)
    }

    private func hand() -> TrackerChange {
        .agentStatus(
            number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: workflow, reason: nil, files: nil)
    }

    /// Gives a reviewer's brief and puts the report by it as [name].
    private func reviewed(
        _ desk: TrackerDesk, files: [String]? = nil, as name: String = "review-1.md", says: String = "1. Находка."
    ) async throws -> TrackerBriefIssued {
        _ = try await desk.apply(reviewer(files))
        let issued = await desk.lastBrief
        let given = try XCTUnwrap(issued)
        put(name, "Задание \(given.id)\n\n\(says)\n")
        return given
    }

    private func refusal(_ desk: TrackerDesk, _ change: TrackerChange) async -> TrackerRefusal? {
        do {
            _ = try await desk.apply(change)
            return nil
        } catch {
            return error as? TrackerRefusal
        }
    }

    // MARK: The package

    func testTheJudgeGetsTheReportTheReviewersBriefWholeTheSummaryAndTheTasks() async throws {
        let desk = try await working("review", entered: "design, build, review")
        let given = try await reviewed(desk)
        _ = try await desk.apply(judge())
        let issued = await desk.lastBrief
        XCTAssertEqual(issued?.number, 2, "one row with the reviewer's")
        let files = package(2)
        XCTAssertTrue(TrackerBriefPackage.isWhole(files))
        XCTAssertEqual(
            Set(files.keys),
            [
                "brief.md", "about.md", "manifest.txt", "report.md", "tasks.md", "reviewer/brief.md",
                "reviewer/about.md", "reviewer/manifest.txt",
            ])
        XCTAssertEqual(text(2, "report.md"), "Задание \(given.id)\n\n1. Находка.\n")
        for (path, data) in package(1) { XCTAssertEqual(files["reviewer/" + path], data, path) }
        XCTAssertTrue(text(2).hasPrefix("# Задание судье 2: задача #1 «Задача», ревью работы, круг 1\n"), text(2))
        XCTAssertTrue(text(2).contains("Задание \(issued?.id ?? "-")."))
        XCTAssertTrue(text(2).hasSuffix("## Дополнения порядка работы\n\nThe bar is docs/bar.md.\n"), text(2))
        XCTAssertFalse(text(2).contains("Look at the logs."), "the reviewer's additions are the reviewer's")
        XCTAssertFalse(text(1).contains("docs/bar.md"), "and the judge's the judge's")
        XCTAssertTrue(text(2, "tasks.md").contains("- #2 отложена — Другая\n- #1 в работе — Задача"), text(2, "tasks.md"))
        XCTAssertEqual(doc().judgeBriefs, [TrackerJudgeBriefIssue(number: 2, on: 1)])
        XCTAssertEqual(doc().briefs.map(\.number), [1])
        XCTAssertEqual(notes().last, "judge brief 2 on brief 1 given to a")
    }

    /// A report changed after the brief was given is judged as it was.
    func testTheSameBriefAgainIsThatOneAndAReportChangedIsANewOne() async throws {
        let desk = try await working("review", entered: "design, build, review")
        let given = try await reviewed(desk)
        _ = try await desk.apply(judge())
        let entries = doc().entries.count
        _ = try await desk.apply(judge())
        let again = await desk.lastBrief
        XCTAssertEqual(again?.number, 2)
        XCTAssertEqual(doc().entries.count, entries, "nothing written")
        put("review-1.md", "Задание \(given.id)\n\nНаходок нет.\n")
        XCTAssertTrue(text(2, "report.md").contains("1. Находка."))
        _ = try await desk.apply(judge())
        let changed = await desk.lastBrief
        XCTAssertEqual(changed?.number, 3)
        XCTAssertTrue(text(3, "report.md").contains("Находок нет."))
        // The reviewer's next brief goes on from the judge's number.
        put("more.md", "x")
        _ = try await desk.apply(
            .agentStage(
                number: 1, by: a, stage: "design", skip: nil, workflow: workflow, expecting: nil, rework: false))
        _ = try await desk.apply(reviewer(["more.md"]))
        XCTAssertEqual(doc().briefs.map(\.number), [1, 4])
    }

    /// On design the judge gets the design a round before beside the one
    /// reviewed, to tell what a fix brought in.
    func testTheJudgeOfADesignGetsTheOneReviewedBefore() async throws {
        let desk = try await working("design", entered: "design")
        put("design.md", "первая")
        _ = try await reviewed(desk, files: ["design.md"])
        _ = try await desk.apply(judge())
        XCTAssertTrue(text(2).contains("ревью проектного решения\n"), text(2))
        XCTAssertTrue(text(2).contains("прошлой редакции решения нет"))
        XCTAssertEqual(text(2, "reviewer/subject/design.md"), "первая")
        XCTAssertTrue(text(2).hasSuffix("The design's bar.\n"))
        put("design.md", "вторая")
        _ = try await reviewed(desk, files: ["design.md"], as: "review-2.md")
        _ = try await desk.apply(judge("review-2.md"))
        XCTAssertEqual(text(4, "previous/design.md"), "первая")
        XCTAssertEqual(text(4, "reviewer/subject/design.md"), "вторая")
        XCTAssertTrue(text(4).contains("— в `previous/`"))
        XCTAssertEqual(doc().judgeBriefs.map(\.written), ["2=1", "4=3"])
    }

    // MARK: Refusals

    func testOnlyAReportByTheStagesLastBriefIsTaken() async throws {
        let desk = try await working("design", entered: "design")
        put("design.md", "решение")
        put("review-1.md", "Задание 000000000000\n")
        let none = await refusal(desk, judge())
        XCTAssertEqual(none, .judgeReport(1, "review-1.md", expected: nil))
        XCTAssertEqual(none?.routeFailureCode, "tracker_judge_report")

        let first = try await reviewed(desk, files: ["design.md"])
        put("words.md", "Ревьюер нашёл одну мелочь.\n")
        let retold = await refusal(desk, judge("words.md"))
        XCTAssertEqual(retold, .judgeReport(1, "words.md", expected: first))
        XCTAssertTrue(retold?.routeFailureMessage.contains(first.id) ?? false)
        put("empty.md", "")
        let empty = await refusal(desk, judge("empty.md"))
        XCTAssertEqual(empty, .judgeReport(1, "empty.md", expected: first))
        let missing = await refusal(desk, judge("no.md"))
        XCTAssertEqual(missing?.routeFailureCode, "tracker_no_gate_file")

        // The design changed, and a new reviewer's brief with it: the old
        // report is of the old design.
        put("design.md", "решение, правка")
        _ = try await reviewed(desk, files: ["design.md"], as: "review-2.md")
        let old = await refusal(desk, judge("review-1.md"))
        XCTAssertEqual(old?.routeFailureCode, "tracker_judge_report")
        XCTAssertEqual(doc().judgeBriefs, [])
        _ = try await desk.apply(judge("review-2.md"))
        XCTAssertEqual(doc().judgeBriefs, [TrackerJudgeBriefIssue(number: 3, on: 2)])
    }

    func testOnlyTheHolderIsGivenOneAndOnlyOnAStageOfReview() async throws {
        let desk = try await working("review", entered: "design, build, review")
        _ = try await reviewed(desk)
        let other = await refusal(desk, judge(by: b))
        XCTAssertEqual(other?.routeFailureCode, "tracker_taken")
        _ = try await desk.apply(step("build"))
        let off = await refusal(desk, judge())
        XCTAssertEqual(off?.routeFailureCode, "tracker_no_review_here")
    }

    /// A project without a history of versions has no commit to clone: the
    /// judge looks in place, as its reviewer did (review of task 389,
    /// finding 3).
    func testTheJudgeOfAProjectWithoutAHistoryLooksInPlace() async throws {
        let desk = try await working("review", entered: "design, build, review")
        _ = try await reviewed(desk)
        _ = try await desk.apply(judge())
        XCTAssertTrue(text(2, "reviewer/brief.md").contains("Проект без истории версий"))
        XCTAssertTrue(text(2).contains("Проект без истории версий: смотри его папку на месте"), text(2))
        for word in ["git rev-parse HEAD", "клон", "прошлый коммит"] {
            XCTAssertFalse(text(2).contains(word), word)
        }
    }

    // MARK: The round's result

    private let finding = TrackerFinding(title: "Находка", verdict: .notDefect, rule: nil, fate: .none)

    private func result(
        _ round: Int, brief: Int?, judge: Int?, findings: [TrackerFinding]? = nil, corrected: Bool = false
    ) -> TrackerChange {
        .agentReview(
            number: 1, by: a,
            review: TrackerReviewPost(
                round: round, reviewer: "codex", model: "m", findings: findings ?? [finding], corrected: corrected,
                brief: brief, judgeBrief: judge),
            workflow: workflow, expecting: nil)
    }

    private let mark = "result of stage review without the tracker's judge brief by a"

    func testAResultNamesItsJudgesBriefAndACorrectionKeepsIt() async throws {
        let desk = try await working("review", entered: "design, build, review", more: [("rounds", "review 1")])
        _ = try await reviewed(desk)
        _ = try await desk.apply(judge())
        _ = try await desk.apply(result(1, brief: 1, judge: 2))
        XCTAssertEqual(TrackerFormat.reviewResults(in: doc()).last?.judgeBrief, 2)
        XCTAssertFalse(notes().contains(mark), "\(notes())")
        _ = try await desk.apply(result(1, brief: nil, judge: nil, corrected: true))
        let kept = TrackerFormat.reviewResults(in: doc()).last
        XCTAssertEqual(kept?.brief, 1)
        XCTAssertEqual(kept?.judgeBrief, 2)
        XCTAssertEqual(kept?.findings, [finding])
        XCTAssertFalse(notes().contains(mark), "\(notes())")
        // Asked again for the round handed, the judge's brief names it, not
        // the one to come.
        put("review-1.md", text(2, "report.md") + "\n2. Ещё одна.\n")
        _ = try await desk.apply(judge())
        XCTAssertTrue(text(3).contains("ревью работы, круг 1\n"), text(3))
    }

    /// A result with no judge's brief is marked before it, and a clean one
    /// too: that the report held no findings is the session's word alone
    /// (review of task 389, finding 2).
    func testAResultWithNoJudgesBriefIsMarkedACleanOneToo() async throws {
        let desk = try await working("review", entered: "design, build, review", more: [("rounds", "review 1")])
        _ = try await reviewed(desk)
        _ = try await desk.apply(result(1, brief: 1, judge: nil, findings: []))
        XCTAssertEqual(notes().suffix(2).first, mark)
        _ = try await desk.apply(result(1, brief: 1, judge: nil, corrected: true))
        XCTAssertEqual(notes().suffix(2).first, mark)
        XCTAssertNotNil(TrackerFormat.reviewResult(in: try XCTUnwrap(doc().entries.last)), "the result stays the last")
    }

    func testAResultNamingAnotherJudgesBriefIsRefused() async throws {
        let desk = try await working("review", entered: "design, build, review", more: [("rounds", "review 1")])
        let first = try await reviewed(desk)
        _ = try await desk.apply(judge())
        for (brief, judge) in [(1, 7), (1, 1), (nil, 2)] as [(Int?, Int)] {
            let refused = await refusal(desk, result(1, brief: brief, judge: judge))
            XCTAssertEqual(refused?.routeFailureCode, "tracker_bad_review", "\(String(describing: brief)) \(judge)")
        }
        // The summary changed, so the reviewer's next brief is another; the
        // judge ruled on the report of the first.
        _ = try await desk.apply(.comment(number: 1, text: "ещё слово", images: [], workflow: workflow))
        _ = try await desk.apply(reviewer())
        XCTAssertEqual(doc().briefs.map(\.number), [1, 3])
        let refused = await refusal(desk, result(1, brief: 3, judge: 2))
        XCTAssertEqual(refused?.routeFailureCode, "tracker_bad_review")
        XCTAssertTrue(refused?.routeFailureMessage.contains("brief 1") ?? false)
        _ = try await desk.apply(result(1, brief: first.number, judge: 2))
        XCTAssertEqual(TrackerFormat.reviewResults(in: doc()).last?.judgeBrief, 2)
    }

    // MARK: Design handed over

    private let handed = "stage design handed without the tracker's judge brief by a"

    func testADesignHandedOverWithoutAJudgesBriefIsMarked() async throws {
        let desk = try await working("design", entered: "design")
        put("design.md", "решение")
        _ = try await reviewed(desk, files: ["design.md"])
        _ = try await desk.apply(hand())
        XCTAssertTrue(notes().contains(handed), "\(notes())")
        XCTAssertFalse(notes().contains { $0.hasPrefix("stage design handed without the tracker's brief") })
    }

    /// With one, not; given again after the owner's return, the same brief
    /// is noted anew and counts.
    func testADesignJudgedByABriefIsNotMarkedNorAfterAReturn() async throws {
        let desk = try await working("design", entered: "design")
        put("design.md", "решение")
        _ = try await reviewed(desk, files: ["design.md"])
        _ = try await desk.apply(judge())
        _ = try await desk.apply(hand())
        XCTAssertFalse(notes().contains(handed), "\(notes())")
        _ = try await desk.apply(.returnToStage(number: 1, stage: "design", text: nil, workflow: workflow))
        _ = try await desk.apply(.agentStatus(number: 1, by: a, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(judge())
        XCTAssertEqual(notes().last, "judge brief \(doc().judgeBriefs.last!.number) on brief 1 given to a")
        _ = try await desk.apply(hand())
        XCTAssertFalse(notes().contains(handed), "\(notes())")
    }

    func testADesignPassedInAutoWithoutAJudgesBriefIsMarked() async throws {
        let desk = try await working("design", entered: "design", more: [("mode", "auto")])
        put("design.md", "решение")
        _ = try await reviewed(desk, files: ["design.md"])
        _ = try await desk.apply(
            .agentStage(
                number: 1, by: a, stage: "build", skip: nil, workflow: workflow, expecting: nil, files: ["design.md"]))
        XCTAssertTrue(notes().contains(handed), "\(notes())")
    }
}
