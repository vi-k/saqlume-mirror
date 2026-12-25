import Foundation
import XCTest

@testable import SaqlumeCore

/// The changes of a task whose copy was named late, in a project of two
/// repositories (task 469): what was kept before is told anew by the journal
/// of the right copy, and nothing of another repository is left in it.
final class SecondRepositoryDeskTests: XCTestCase {
    private var app: ChangeRepo!
    private var api: ChangeRepo!
    private var desk: TaskChangeDesk!

    override func setUpWithError() throws {
        try XCTSkipIf(TrackerHistory.git() == nil, "no git on this machine")
        app = try ChangeRepo()
        app.write("app\n", "a")
        app.commit("the app")
        api = try ChangeRepo()
        api.write(ChangeRepo.lines(), "s")
        api.commit("the api")
        desk = made(listed: true)
    }

    override func tearDown() {
        app?.remove()
        api?.remove()
    }

    private func made(listed: Bool) -> TaskChangeDesk {
        let rows = TrackerRepositories(rows: [.init(line: 1, path: api.project, main: "main")], line: 1)
        return TaskChangeDesk(
            base: app.folder + "/helper", project: app.project,
            repositories: ProjectRepositories(project: app.project, listed: listed ? rows : nil))
    }

    private func moment(_ move: ChangeMoment.Move, _ root: String?, stage: String? = nil, named: Bool = false) -> ChangeMoment {
        api.now += 60
        defer { api.now += 60 }
        app.now = api.now
        let taken = desk.capture(7, root: root, documents: ["design.md": Data("the design\n".utf8)])
        return ChangeMoment(
            move: move, stage: stage, round: stage == nil ? nil : 1, at: api.now, root: root, isNamed: named,
            capture: taken.capture, failed: taken.failed)
    }

    private func files(live: String?, named: Bool = true, old: OldTask? = nil) throws -> [String: [String]] {
        let summary = try desk.summary(7, live: live.map { moment(.copy, $0, named: named) }, old: old)
        var out: [String: [String]] = [:]
        func names(_ one: TaskChangeSummary.Stretch) throws -> [String] {
            try desk.files(7, .between(one.from.id, one.to?.id)).filter { !$0.isDocument }.map(\.path)
        }
        for one in summary.stretches { out[one.from.kind.rawValue + (one.isBare ? " bare" : "")] = try names(one) }
        if let total = summary.total { out["all"] = try names(total) }
        return out
    }

    /// Kept with its documents alone, a task has no copy till one is named.
    func testATaskWithNoCopyIsKeptByItsDocuments() throws {
        XCTAssertEqual(desk.copy(7, named: nil, kept: nil, cwd: app.worktree("t"), isStart: true), .init(root: nil, isGuess: true))
        try desk.keep(moment(.boundary(.start), nil), of: 7)
        var summary = try desk.summary(7, live: moment(.copy, nil), old: nil)
        XCTAssertTrue(summary.isUnnamed)
        XCTAssertFalse(summary.hasCode)

        let copy = api.worktree("w")
        api.write("price\n", "p", in: copy)
        try desk.keep(moment(.boundary(.review), copy, stage: "review", named: true), of: 7)
        XCTAssertEqual(desk.copy(7, named: nil, kept: nil, cwd: app.project, isStart: true), .init(root: copy, isNamed: true))
        // The copy was made after the task was taken: nothing was in it then.
        XCTAssertEqual(try files(live: copy), ["start": ["p"], "review": [], "all": ["p"]])
        summary = try desk.summary(7, live: moment(.copy, copy, named: true), old: nil)
        XCTAssertFalse(summary.isUnnamed)
        XCTAssertEqual(desk.store(7).load()?.repository, .init(folder: api.project, main: "main"))
    }

    /// The boundaries of a guess, with commits of the wrong repository among
    /// the task's own, told anew: git here has none of its objects.
    func testAGuessIsToldAnewByTheCopyNamed() throws {
        let copy = api.worktree("w")
        desk = made(listed: false)
        let guess = app.worktree("t")
        try desk.keep(moment(.boundary(.start), guess), of: 7)
        app.write("another's\n", "x", in: guess)
        app.commit("another's", in: guess)
        api.write("price\n", "p", in: copy)
        api.commit("the price", in: copy)
        try desk.keep(moment(.boundary(.review), guess, stage: "review"), of: 7)
        XCTAssertEqual(try files(live: guess, named: false)["all"], ["x"])
        XCTAssertFalse(desk.store(7).load()?.own.isEmpty ?? true)

        desk = made(listed: true)
        api.write("price\nmore\n", "p", in: copy)
        XCTAssertEqual(try files(live: copy), ["start bare": ["p"], "review bare": ["p"], "all": ["p"]])
        XCTAssertNil(desk.store(7).load()?.boundaries.first { $0.root != copy })
    }

    /// One put together from the tracker's records is told anew as any other.
    func testAnOldTaskIsToldAnewToo() throws {
        let copy = api.worktree("w")
        let guess = app.worktree("t")
        desk = made(listed: false)
        let old = OldTask(started: app.now, marks: [])
        app.now += 60
        api.now = app.now
        app.write("another's\n", "x", in: guess)
        app.commit("another's", in: guess)
        api.write("price\n", "p", in: copy)
        api.commit("the price", in: copy)
        _ = try desk.summary(7, live: moment(.copy, guess), old: old)
        XCTAssertEqual(desk.store(7).load()?.isOld, true)

        desk = made(listed: true)
        XCTAssertEqual(try files(live: copy)["all"], ["p"])
    }

    /// Of a task whose copy was not known the rounds alone were kept, and of
    /// commits the tracker's repository does not have none: it is put
    /// together again by the copy named.
    func testRoundsAloneArePutTogetherAgain() throws {
        let copy = api.worktree("w")
        let started = api.now
        api.now += 60
        api.write("price\n", "p", in: copy)
        let one = api.commit("the price", in: copy)
        let old = OldTask(
            started: started, marks: [.init(kind: .review, stage: "review", round: 1, brief: 1, commit: one, at: api.now)])
        api.now += 60
        desk = made(listed: false)
        try desk.keep(moment(.copy, app.project), of: 7, old: old)
        XCTAssertEqual(desk.store(7).load()?.hasReviewsOnly, true)

        desk = made(listed: true)
        XCTAssertFalse(desk.needsPast(7, copy: .init(root: app.project, isGuess: true)))
        XCTAssertTrue(desk.needsPast(7, copy: .init(root: copy, isNamed: true)))
        XCTAssertEqual(try files(live: copy, old: old)["all"], ["p"])
        XCTAssertEqual(desk.store(7).load()?.hasReviewsOnly, false)
        XCTAssertFalse(desk.needsPast(7, copy: .init(root: copy, isNamed: true)))
    }

    /// Git keeps no journal there: where the copy stood is not known, and it
    /// is said so instead of showing the whole repository as the task's.
    func testWithNoJournalNothingIsMadeUp() throws {
        try desk.keep(moment(.boundary(.start), nil), of: 7)
        api.git(["config", "core.logAllRefUpdates", "false"])
        let copy = api.worktree("w")
        try? FileManager.default.removeItem(atPath: api.project + "/.git/worktrees/w/logs")
        api.write("price\n", "p", in: copy)
        api.commit("the price", in: copy)
        let shown = try files(live: copy)
        XCTAssertFalse(shown.values.joined().contains("s"), "\(shown)")
        XCTAssertNotNil(desk.store(7).load()?.boundaries.first?.failed)
    }

    /// The copy named and gone is told by the main clone of its repository.
    func testACopyGoneIsToldByItsMainClone() throws {
        let copy = api.worktree("w")
        try desk.keep(moment(.boundary(.start), copy, named: true), of: 7)
        api.git(["worktree", "remove", "--force", copy])
        XCTAssertEqual(
            desk.copy(7, named: nil, kept: nil, cwd: app.project, isStart: false), .init(root: api.project, isGuess: true))
        // The list no more names it: the record still does.
        desk = made(listed: false)
        XCTAssertEqual(desk.repository(try XCTUnwrap(desk.store(7).load())).folder, api.project)
    }
}
