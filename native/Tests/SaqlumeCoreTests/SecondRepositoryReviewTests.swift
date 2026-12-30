import Foundation
import XCTest

@testable import SaqlumeCore

/// The review of a task done in another repository of the project (task
/// 469): its commit, base and delta are that repository's, and the briefs
/// say where the project's rules lie.
final class SecondRepositoryReviewTests: XCTestCase {
    private var app: ChangeRepo!
    private var api: ChangeRepo!
    /// A working copy of `api` from `develop`.
    private var copy: String!
    private var workflow: TrackerWorkflowChoice!
    private let a = TrackerAgent(holder: "claude A", author: "session a")

    private static func workflow(_ rows: String?) -> TrackerWorkflowChoice {
        let text = """
            # Task

            ## Design {id: design, gate}
            Design it.

            ## Build {id: build}
            Build it.

            ## Review {id: review, rounds: 3, findings}
            Review it.

            ## Acceptance {id: acceptance, gate}
            Hand it over.

            """ + (rows.map { "\n# Repositories\n\n\($0)\n" } ?? "")
        guard case let .success(parsed) = TrackerWorkflow.parse(text) else { fatalError("no workflow") }
        return TrackerWorkflowChoice(workflow: parsed, origin: .project, files: [], standardIsNewer: false)
    }

    override func setUpWithError() throws {
        try XCTSkipIf(TrackerHistory.git() == nil, "no git on this machine")
        app = try ChangeRepo()
        app.write(".saqlume/tracker/\n", ".gitignore")
        app.write("app\n", "a")
        app.commit("the app")
        api = try ChangeRepo()
        api.write("api\n", "s")
        api.commit("the api")
        api.git(["branch", "develop"])
        api.git(["checkout", "-q", "-b", "somebodys"])
        api.write("somebody's\n", "z")
        api.commit("somebody's")
        copy = api.worktree("w", from: "develop")
        workflow = Self.workflow("- \(api.project) {main: develop}")
    }

    override func tearDown() {
        app?.remove()
        api?.remove()
    }

    /// Task 1 on [stage], its review asked of [folder].
    private func working(_ stage: String, _ folder: String, more: String = "") async throws -> ReviewFlow {
        try? FileManager.default.removeItem(atPath: app.project + "/.saqlume/tracker")
        let now = Date(timeIntervalSince1970: TimeInterval(api.now + 600))
        let desk = TrackerDesk(
            project: app.project, clock: { now }, zone: TimeZone(identifier: "UTC")!, isLive: { _ in true },
            language: { .ru })
        _ = try await desk.apply(.create)
        _ = try await desk.apply(.addTask(epic: nil, title: "Задача", body: nil, after: nil))
        let text = "---\ntitle: Задача\nstatus: working\nsession: \(a.holder)\nmode: interactive\nworkflow: 1\n"
            + "stage: \(stage)\nentered: design\(stage == "design" ? "" : ", build, review")\n\(more)---\nBody.\n"
        let task = app.project + "/.saqlume/tracker/1-zadacha"
        try text.write(toFile: task + "/task.md", atomically: false, encoding: .utf8)
        try "решение".write(toFile: task + "/design.md", atomically: false, encoding: .utf8)
        await desk.rescan()
        return ReviewFlow(desk: desk, by: a, folder: folder, workflow: workflow)
    }

    private func brief(_ flow: ReviewFlow) async throws -> String {
        let folder = try await flow.work().brief.folder
        return try String(contentsOfFile: app.project + "/.saqlume/tracker/" + folder + "/brief.md", encoding: .utf8)
    }

    private func commit(_ flow: ReviewFlow) async throws -> String? { try await flow.work().commit }

    // MARK: The design

    /// The main clone stands on somebody's branch with somebody's work not
    /// committed: the design is read against the branch the list names.
    func testADesignIsReadAgainstTheListedBranch() async throws {
        api.write("not committed\n", "u")
        let flow = try await working("design", api.project)
        _ = try await flow.desk.apply(flow.start(files: ["design.md"]))
        let given = try await commit(flow)
        XCTAssertEqual(given, api.git(["rev-parse", "develop"]))
        let text = try await brief(flow)
        XCTAssertTrue(text.contains("Репозиторий `\(api.project)`, ветка `develop`"), text)
        XCTAssertTrue(text.contains("трекер лежит в `\(app.project)`"), text)
    }

    /// The session named the main clone for its work: what lies there not
    /// committed is the task's own.
    func testANamedMainCloneIsTakenAsItStands() async throws {
        api.write("not committed\n", "u")
        let flow = try await working("design", api.project)
        var start = ReviewStart(
            folder: api.project, isNamed: true, files: ["design.md"], id: ReviewFlow.newID(),
            reviewer: .run(ReviewFlow.reviewer, out: []), judge: .run(ReviewFlow.judge, out: []))
        do {
            _ = try await flow.desk.apply(
                .startReview(number: 1, by: a, start: start, workflow: workflow, language: .ru))
            XCTFail("taken with work not committed")
        } catch let TrackerRefusal.uncommitted(_, paths, _) {
            XCTAssertEqual(paths, ["u"])
        }
        let head = api.commit("the task's")
        start.id = ReviewFlow.newID()
        _ = try await flow.desk.apply(.startReview(number: 1, by: a, start: start, workflow: workflow, language: .ru))
        let given = try await commit(flow)
        XCTAssertEqual(given, head)
    }

    // MARK: The work

    func testTheWorkIsReviewedFromItsOwnMainBranch() async throws {
        let start = api.git(["rev-parse", "develop"])
        api.write("price\n", "p", in: copy)
        let head = api.commit("the price", in: copy)
        let flow = try await working("review", copy, more: "start: \(start)\n")
        _ = try await flow.desk.apply(flow.start())
        let given = try await commit(flow)
        XCTAssertEqual(given, head)
        let text = try await brief(flow)
        XCTAssertTrue(text.contains("`git diff \(start) \(head)`"), text)
        XCTAssertFalse(text.contains("не записана"), text)
        XCTAssertTrue(text.contains("трекер лежит в `\(app.project)`"), text)

        try await flow.reviewed(["Падает"])
        let judge = try await brief(flow)
        XCTAssertTrue(judge.contains("# Задание судье"), judge)
        XCTAssertTrue(judge.contains("трекер лежит в `\(app.project)`"), judge)
        XCTAssertTrue(judge.contains("в правилах проекта в клоне, а нет её там — в правилах папки `\(app.project)`"), judge)
    }

    /// The start was written of the tracker's repository before the project
    /// listed this one: git here has no such commit.
    func testAStartOfAnotherRepositoryIsAsNone() async throws {
        let base = api.git(["rev-parse", "develop"])
        api.write("price\n", "p", in: copy)
        let head = api.commit("the price", in: copy)
        let flow = try await working("review", copy, more: "start: \(app.git(["rev-parse", "main"]))\n")
        _ = try await flow.desk.apply(flow.start())
        let text = try await brief(flow)
        XCTAssertTrue(text.contains("`git diff \(base) \(head)`"), text)
        XCTAssertTrue(text.contains("не записана (в этом репозитории её нет)"), text)
    }

    /// The round before was of a commit of another repository: no delta can
    /// be counted from it, and the review is a full one.
    func testARoundOfAnotherRepositoryGivesNoDelta() async throws {
        let flow = try await working("review", app.project)
        try await flow.round([])
        api.write("price\n", "p", in: copy)
        api.commit("the price", in: copy)
        let next = ReviewFlow(desk: flow.desk, by: a, folder: copy, workflow: workflow)
        _ = try await next.desk.apply(next.start(reason: "Другой репозиторий"))
        let text = try await brief(next)
        XCTAssertTrue(text.contains("Ревью полное"), text)
        XCTAssertFalse(text.contains("круг по дельте"), text)
    }

    /// The tracker's own repository, in a project with a list: as before.
    func testTheTrackersOwnRepositoryIsSaidNothingOf() async throws {
        let mine = app.worktree("t")
        app.write("x\n", "x", in: mine)
        app.commit("mine", in: mine)
        let flow = try await working("review", mine, more: "start: \(app.git(["rev-parse", "main"]))\n")
        _ = try await flow.desk.apply(flow.start())
        let text = try await brief(flow)
        XCTAssertFalse(text.contains("другой репозиторий проекта"), text)
        try await flow.reviewed(["Падает"])
        let judge = try await brief(flow)
        XCTAssertFalse(judge.contains("другой репозиторий проекта"), judge)
        XCTAssertTrue(judge.contains("поищи её в правилах проекта в клоне (`AGENTS.md`, `CLAUDE.md`)"), judge)
    }

    func testAStrangersRepositoryIsRefused() async throws {
        workflow = Self.workflow(nil)
        let flow = try await working("review", copy)
        do {
            _ = try await flow.desk.apply(flow.start())
            XCTFail("taken")
        } catch let refusal as TrackerRefusal {
            XCTAssertEqual(refusal.routeFailureCode, "tracker_brief_folder")
        }
    }
}
