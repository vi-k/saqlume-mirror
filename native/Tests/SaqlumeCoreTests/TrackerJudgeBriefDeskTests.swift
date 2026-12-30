import Foundation
import XCTest

@testable import SaqlumeCore

/// Task 389 on the desk: the judge's brief by the reviewer's report as it
/// lies in the task. The design is
/// `docs/records/2026-12-17-judge-brief-design.md`.
final class TrackerJudgeBriefDeskTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.saqlume/tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let now = ISO8601DateFormatter().date(from: "2026-12-17T10:40:00Z")!
    private let a = TrackerAgent(holder: "claude A", author: "session a")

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

    private func flow(_ desk: TrackerDesk) -> ReviewFlow {
        ReviewFlow(desk: desk, by: a, folder: project, workflow: workflow)
    }

    /// Asks for a review, and has its reviewer's report come with a finding:
    /// the judge gets its brief.
    private func judging(
        _ desk: TrackerDesk, files: [String]? = nil, reason: String? = nil
    ) async throws -> (report: String, brief: TrackerBriefIssued) {
        let flow = flow(desk)
        _ = try await desk.apply(flow.start(files: files, reason: reason))
        let report = ReviewFlow.report(try await flow.work().brief.id, ["Находка."])
        try await flow.reviewed(["Находка."])
        return (report, try await flow.work().brief)
    }

    // MARK: The package

    func testTheJudgeGetsTheReportTheReviewersBriefWholeTheSummaryAndTheTasks() async throws {
        let desk = try await working("review", entered: "design, build, review", more: [("rounds", "review 1"), ("reviewed", "review 0")])
        let (report, issued) = try await judging(desk)
        XCTAssertEqual(issued.number, 2, "one row with the reviewer's")
        let files = package(2)
        XCTAssertTrue(TrackerBriefPackage.isWhole(files))
        XCTAssertEqual(
            Set(files.keys),
            [
                "brief.md", "about.md", "manifest.txt", "report.md", "tasks.md", "reviewer/brief.md",
                "reviewer/about.md", "reviewer/manifest.txt",
            ])
        XCTAssertEqual(text(2, "report.md"), report)
        for (path, data) in package(1) { XCTAssertEqual(files["reviewer/" + path], data, path) }
        XCTAssertTrue(text(2).hasPrefix("# Задание судье 2: задача #1 «Задача», ревью работы, круг 1\n"), text(2))
        XCTAssertTrue(text(2).contains("Задание \(issued.id)."))
        XCTAssertTrue(text(2).hasSuffix("## Дополнения порядка работы\n\nThe bar is docs/bar.md.\n"), text(2))
        XCTAssertFalse(text(2).contains("Look at the logs."), "the reviewer's additions are the reviewer's")
        XCTAssertFalse(text(1).contains("docs/bar.md"), "and the judge's the judge's")
        XCTAssertTrue(text(2, "tasks.md").contains("- #2 отложена — Другая\n- #1 в работе — Задача"), text(2, "tasks.md"))
        XCTAssertEqual(doc().judgeBriefs, [TrackerJudgeBriefIssue(number: 2, on: 1)])
        XCTAssertEqual(doc().briefs.map(\.number), [1])
        XCTAssertTrue(notes().contains("judge brief 2 on brief 1 given to Saqlume"), "\(notes())")
    }

    /// On design the judge gets the design a round before beside the one
    /// reviewed, to tell what a fix brought in.
    func testTheJudgeOfADesignGetsTheOneReviewedBefore() async throws {
        let desk = try await working("design", entered: "design")
        put("design.md", "первая")
        _ = try await judging(desk, files: ["design.md"])
        XCTAssertTrue(text(2).contains("ревью проектного решения\n"), text(2))
        XCTAssertTrue(text(2).contains("прошлой редакции решения нет"))
        XCTAssertEqual(text(2, "reviewer/subject/design.md"), "первая")
        XCTAssertTrue(text(2).hasSuffix("The design's bar.\n"))
        try await flow(desk).judged([TrackerFinding(title: "Находка.", verdict: .notDefect, fate: .none)])
        put("design.md", "вторая")
        _ = try await judging(desk, files: ["design.md"], reason: "иначе")
        XCTAssertEqual(text(4, "previous/design.md"), "первая")
        XCTAssertEqual(text(4, "reviewer/subject/design.md"), "вторая")
        XCTAssertTrue(text(4).contains("— в `previous/`"))
        XCTAssertEqual(doc().judgeBriefs.map(\.written), ["2=1", "4=3"])
    }

    /// A project without a history of versions has no commit to clone: the
    /// judge looks in place, as its reviewer did (review of task 389,
    /// finding 3).
    func testTheJudgeOfAProjectWithoutAHistoryLooksInPlace() async throws {
        let desk = try await working("review", entered: "design, build, review", more: [("rounds", "review 1"), ("reviewed", "review 0")])
        _ = try await judging(desk)
        XCTAssertTrue(text(2, "reviewer/brief.md").contains("Проект без истории версий"))
        XCTAssertTrue(text(2).contains("Проект без истории версий: смотри его папку на месте"), text(2))
        for word in ["git rev-parse HEAD", "клон", "прошлый коммит"] {
            XCTAssertFalse(text(2).contains(word), word)
        }
    }
}
