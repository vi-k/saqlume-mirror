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

    /// Beside a task whose copy is only a guess of before the list: that copy
    /// has both tasks' work in it, no other has.
    func testAGuessIsInTheWayOnlyWhereItStands() throws {
        let guessed = app.worktree("t")
        XCTAssertFalse(desk.isShared(guessed, with: [7], named: [:]), "nothing kept")
        try made(listed: false).keep(moment(.boundary(.start), guessed), of: 7)
        XCTAssertFalse(desk.isShared(api.worktree("w"), with: [7], named: [:]))
        XCTAssertTrue(desk.isShared(guessed, with: [7], named: [:]))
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

    /// The copy named and gone is nobody's guess to replace: the session is
    /// asked for another, after the tab was looked at and a new start of the
    /// helper too.
    func testACopyGoneIsAskedFor() throws {
        let copy = api.worktree("w")
        try desk.keep(moment(.boundary(.start), copy, named: true), of: 7)
        api.git(["worktree", "remove", "--force", copy])
        for _ in 1...2 {
            let now = desk.copy(7, named: nil, kept: nil, cwd: app.project, isStart: false)
            XCTAssertEqual(now, .init(root: copy, isGuess: true, isGone: true))
            _ = try desk.summary(7, live: moment(.copy, now.root, named: now.isNamed), old: nil)
        }
        // The list no more names it: the record still does.
        desk = made(listed: false)
        XCTAssertEqual(desk.repository(try XCTUnwrap(desk.store(7).load())).folder, api.project)
    }

    /// While the list cannot be read the copy named of another repository
    /// stays the task's, whatever worktree a session takes it from.
    func testWithNoListTheCopyNamedStays() throws {
        let copy = api.worktree("w")
        try desk.keep(moment(.boundary(.start), copy, named: true), of: 7)
        let unread = made(listed: false)
        XCTAssertEqual(
            unread.copy(7, named: nil, kept: nil, cwd: app.worktree("t"), isStart: true), .init(root: copy, isNamed: true))
    }

    /// Let go, and the copy removed after it: what was seen stays.
    func testALetGoTaskOutlivesItsCopy() throws {
        let copy = api.worktree("w")
        try desk.keep(moment(.boundary(.start), copy, named: true), of: 7)
        api.write("price\n", "p", in: copy)
        api.commit("the price", in: copy)
        XCTAssertEqual(try files(live: copy)["all"], ["p"])
        try desk.keep(moment(.release, copy, named: true), of: 7)
        XCTAssertEqual(try files(live: nil)["all"], ["p"])
        api.git(["worktree", "remove", "--force", copy])
        XCTAssertEqual(try files(live: nil)["all"], ["p"])
    }

    /// Closed long after its copy was removed, a task still has what was
    /// seen of it last, committed or not: the looks themselves are swept away.
    func testATaskClosedAfterItsCopyKeepsWhatWasSeen() throws {
        for isLetGo in [false, true] {
            let name = isLetGo ? "w2" : "w"
            let copy = api.worktree(name)
            try desk.keep(moment(.boundary(.start), copy, named: true), of: 7)
            api.write("price\n", "p", in: copy)
            api.commit("the price", in: copy)
            api.write("not committed\n", "u", in: copy)
            XCTAssertEqual(try files(live: copy)["all"], ["p", "u"])
            if isLetGo {
                try desk.keep(moment(.release, copy, named: true), of: 7)
                _ = try files(live: nil)
            }
            api.git(["worktree", "remove", "--force", copy])
            let objects = desk.store(7).objects
            let long = Date(timeIntervalSinceNow: -7_200)
            for case let file as String in try XCTUnwrap(FileManager.default.enumerator(atPath: objects))
            where !file.hasPrefix("pack") {
                try FileManager.default.setAttributes([.modificationDate: long], ofItemAtPath: objects + "/" + file)
            }
            try desk.keep(moment(.boundary(.end), copy, named: true), of: 7)
            XCTAssertEqual(try files(live: nil)["all"], ["p", "u"], name)
            try FileManager.default.removeItem(atPath: desk.store(7).folder)
        }
    }

    /// Let go and its copy removed with nobody having looked, a task keeps
    /// what was done in it, and is held by it.
    func testALetGoTaskNobodyLookedAtOutlivesItsCopy() throws {
        let copy = api.worktree("w")
        try desk.keep(moment(.boundary(.start), copy, named: true), of: 7)
        api.write("price\n", "p", in: copy)
        api.commit("the price", in: copy)
        try desk.keep(moment(.release, copy, named: true), of: 7)
        api.git(["worktree", "remove", "--force", copy])
        XCTAssertEqual(try desk.workDone(7, others: [])?.found.count, 1)
        let told = try desk.summary(7, live: nil, old: nil)
        XCTAssertFalse(told.isLost)
        XCTAssertEqual(told.total?.isCut, false)
        XCTAssertEqual(try files(live: nil)["all"], ["p"])
    }

    /// Work done after the last look at a copy gone is not in what is told,
    /// and that is said of every part it is missing from, closed or not.
    func testWhatWasNotSeenOfACopyGoneIsSaidToBeMissing() throws {
        let copy = api.worktree("w")
        try desk.keep(moment(.boundary(.start), copy, named: true), of: 7)
        api.write("price\n", "p", in: copy)
        api.commit("the price", in: copy)
        XCTAssertEqual(try desk.summary(7, live: moment(.copy, copy, named: true), old: nil).total?.isCut, false)
        api.write("more\n", "q", in: copy)
        api.commit("more", in: copy)
        api.git(["worktree", "remove", "--force", copy])
        var told = try desk.summary(7, live: moment(.copy, copy), old: nil)
        XCTAssertEqual(told.total?.isCut, true)
        XCTAssertEqual(told.stretches.last?.isCut, true)
        try desk.keep(moment(.boundary(.end), copy), of: 7)
        told = try desk.summary(7, live: nil, old: nil)
        XCTAssertEqual(told.total?.isCut, true)
        XCTAssertEqual(told.stretches.last?.isCut, true)
    }

    /// A folder made again where the copy was, or a copy of another
    /// repository there, is not the task's copy.
    func testAnotherFolderInThePlaceOfTheCopyIsNotIt() throws {
        for isRepository in [false, true] {
            let name = isRepository ? "w2" : "w"
            let copy = api.worktree(name)
            try desk.keep(moment(.boundary(.start), copy, named: true), of: 7)
            api.write("price\n", "p", in: copy)
            api.commit("the price", in: copy)
            XCTAssertEqual(try files(live: copy)["all"], ["p"])
            api.git(["worktree", "remove", "--force", copy])
            if isRepository {
                app.git(["worktree", "add", "-q", "-b", "stranger", copy])
            } else {
                try FileManager.default.createDirectory(atPath: copy + "/build", withIntermediateDirectories: true)
            }
            let now = desk.copy(7, named: nil, kept: nil, cwd: nil, isStart: false)
            XCTAssertEqual(now.root, copy, name)
            XCTAssertTrue(now.isGuess, name)
            XCTAssertEqual(try files(live: copy, named: false)["all"], ["p"], name)
            XCTAssertEqual(try desk.workDone(7, others: [])?.found.count, 1, name)
            // Its worktree put back, the work goes on there.
            try FileManager.default.removeItem(atPath: copy)
            app.git(["worktree", "prune"])
            api.git(["worktree", "add", "-q", copy, name])
            XCTAssertTrue(desk.copy(7, named: nil, kept: nil, cwd: nil, isStart: false).isNamed, name)
            api.write("more\n", "q", in: copy)
            XCTAssertEqual(try files(live: copy)["all"], ["p", "q"], name)
            try FileManager.default.removeItem(atPath: desk.store(7).folder)
        }
    }

    /// Merged into the copy of another task, a commit is still the work of
    /// the task it was made for, its copy there or gone.
    func testACommitMergedIntoAnotherTaskHoldsItsOwn() throws {
        let copy = api.worktree("w"), other = api.worktree("w2")
        try desk.keep(moment(.boundary(.start), copy, named: true), of: 7)
        try desk.keep(moment(.boundary(.start), other, named: true), of: 8)
        api.write("price\n", "p", in: copy)
        api.commit("the price", in: copy)
        _ = try files(live: copy)
        api.now += 60
        api.git(["merge", "-q", "--ff-only", "w"], in: other)
        XCTAssertEqual(try desk.workDone(7, others: [])?.found.count, 1)
        api.git(["worktree", "remove", "--force", copy])
        XCTAssertEqual(try desk.workDone(7, others: [])?.found.count, 1)
    }

    /// The other way round: merged from another task's copy, it holds
    /// nobody but that task, its copy there or gone.
    func testACommitMergedFromAnotherTaskHoldsNothing() throws {
        let copy = api.worktree("w"), other = api.worktree("w2")
        try desk.keep(moment(.boundary(.start), copy, named: true), of: 7)
        try desk.keep(moment(.boundary(.start), other, named: true), of: 8)
        api.write("price\n", "p", in: other)
        api.commit("the price", in: other)
        _ = try desk.summary(8, live: moment(.copy, other, named: true), old: nil)
        api.now += 60
        api.git(["merge", "-q", "--ff-only", "w2"], in: copy)
        XCTAssertNil(try desk.workDone(7, others: []))
        api.git(["worktree", "remove", "--force", other])
        XCTAssertNil(try desk.workDone(7, others: []))
    }

    /// Let go is looked at once more, and what others leave in the copy
    /// before it is taken again is still not the task's.
    func testWhatWasLeftWhileATaskWasLetGoIsNotItsOwn() throws {
        let copy = api.worktree("w")
        try desk.keep(moment(.boundary(.start), copy, named: true), of: 7)
        api.write("price\n", "p", in: copy)
        try desk.keep(moment(.release, copy, named: true), of: 7)
        api.write("theirs\n", "o", in: copy)
        try desk.keep(moment(.boundary(.start), copy, named: true), of: 7)
        XCTAssertEqual(try files(live: copy)["all"], ["p"])
    }
}
