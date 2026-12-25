import Foundation
import XCTest

@testable import SaqlumeCore

/// The changes of a session parted by the owner's messages (task 453), on
/// real repositories.
final class SessionChangeDeskTests: XCTestCase {
    private var repo: ChangeRepo!
    private var desk: SessionChangeDesk!
    private let session = "claude-one"
    /// The folder the session stands in.
    private var copy = ""

    override func setUpWithError() throws {
        try XCTSkipIf(TrackerHistory.git() == nil, "no git on this machine")
        repo = try ChangeRepo()
        repo.write(ChangeRepo.lines(), "a")
        repo.commit("the first")
        desk = SessionChangeDesk(base: repo.folder + "/helper", project: repo.project)
        copy = repo.project
    }

    override func tearDown() { repo?.remove() }

    // MARK: What happens

    private func moment(
        _ move: SessionMoment.Move, tasks: [Int] = [], shared: Bool = false, left: String? = nil,
        session: String? = nil, in root: String? = nil
    ) -> SessionMoment {
        repo.now += 60
        defer { repo.now += 60 }
        let session = session ?? self.session, root = root ?? copy
        let taken = desk.capture(session, root: root)
        return SessionMoment(
            move: move, at: repo.now, root: root, capture: taken.capture, failed: taken.failed,
            left: left.flatMap { desk.capture(session, root: $0).capture }, tasks: tasks, isShared: shared)
    }

    private func say(_ words: String, tasks: [Int] = [], shared: Bool = false) throws {
        try desk.keep(moment(.message(said: words, of: nil, packet: nil), tasks: tasks, shared: shared), of: session)
    }

    private func begin(tasks: [Int] = []) throws { try desk.keep(moment(.begin, tasks: tasks), of: session) }
    private func stop(tasks: [Int] = []) throws { try desk.keep(moment(.end, tasks: tasks), of: session) }

    /// The session goes to work in another copy, from the one it is in.
    private func go(to root: String) throws {
        let from = FileManager.default.fileExists(atPath: copy) ? copy : nil
        copy = root
        try desk.keep(moment(.look, left: from), of: session)
    }

    // MARK: What is told

    private func said(_ files: [ChangedFile]) -> [String] {
        files.map { file in
            "\(file.oldPath.map { $0 + " → " } ?? "")\(file.path) +\(file.added) −\(file.removed)" + (file.isMixed ? " mixed" : "")
        }
    }

    /// Every stretch by the words it begins with, and the whole of the work
    /// under `all`, with the copy where there are several.
    private func told(_ message: String = "", line: UInt = #line) throws -> [String: [String]] {
        let summary = try XCTUnwrap(desk.summary(session, live: moment(.look)), message, line: line)
        var out: [String: [String]] = [:]
        func files(_ one: SessionChangeSummary.Stretch) throws -> [String] {
            XCTAssertFalse(one.isLost, "\(one.from.said ?? "?") is lost", line: line)
            let files = try desk.files(session, .between(one.from.id, one.to?.id))
            XCTAssertEqual(TaskChangeDesk.count(files), one.count, line: line)
            return said(files)
        }
        for one in summary.stretches {
            let name = one.from.tasks.isEmpty ? one.from.said ?? "?" : one.from.tasks.map { "#\($0)" }.joined(separator: " ")
            let key = name + (one.from.isContinued ? " in \((one.root as NSString).lastPathComponent)" : "")
                + (one.isShared ? " shared" : "") + (one.isJoined ? " joined" : "")
            XCTAssertNil(out[key], "two of \(key)", line: line)
            out[key] = try files(one)
        }
        for one in summary.totals {
            out[summary.totals.count == 1 ? "all" : "all \((one.root as NSString).lastPathComponent)"] = try files(one)
        }
        return out
    }

    // MARK: Messages

    func testMessagesPartTheWork() throws {
        try say("one")
        repo.write("1\n", "x")
        try say("two")
        repo.write("1\n2\n", "x")
        repo.commit("mine")
        try stop()
        XCTAssertEqual(try told(), ["one": ["x +1 −0"], "two": ["x +1 −0"], "all": ["x +2 −0"]])
        try say("three")
        XCTAssertEqual(try told(), ["one": ["x +1 −0"], "two": ["x +1 −0"], "three": [], "all": ["x +2 −0"]])
    }

    func testNothingIsKeptBeforeTheOwnersWords() throws {
        try begin()
        try stop()
        XCTAssertNil(try desk.summary(session, live: nil))
        XCTAssertNil(try desk.kept(session))
        XCTAssertFalse(desk.has(session))
    }

    func testWhatLayInTheCopyIsNotTheSessions() throws {
        repo.write("owner's\n", "o")
        repo.write(ChangeRepo.lines(30, [3: "owner's"]), "a")
        try say("one")
        repo.write(ChangeRepo.lines(30, [3: "owner's", 20: "mine"]), "a")
        XCTAssertEqual(try told(), ["one": ["a +1 −1"], "all": ["a +1 −1"]])
    }

    // MARK: Others between the turns

    func testWhatIsDoneBetweenTheTurnsIsOthers() throws {
        try say("one")
        repo.write(ChangeRepo.lines(30, [10: "mine"]), "a")
        try stop()
        // The owner: another file, another line of the same, and a commit
        // of all of it.
        repo.write("owner's\n", "o")
        repo.write(ChangeRepo.lines(30, [10: "mine", 25: "owner's"]), "a")
        XCTAssertEqual(try told(), ["one": ["a +1 −1"], "all": ["a +1 −1"]])
        repo.commit("the owner's, with the session's in it")
        try begin()
        repo.write(ChangeRepo.lines(30, [5: "more", 10: "mine", 25: "owner's"]), "a")
        try stop()
        XCTAssertEqual(try told(), ["one": ["a +2 −2"], "all": ["a +2 −2"]])
        try say("two")
        repo.write("mine\n", "o")
        XCTAssertEqual(
            try told(), ["one": ["a +2 −2"], "two": ["o +1 −1"], "all": ["a +2 −2", "o +1 −1"]])
    }

    func testTheSameLineChangedByTheOwnerIsMixedAndNothingIsHidden() throws {
        try say("one")
        repo.write(ChangeRepo.lines(30, [10: "mine"]), "a")
        try stop()
        repo.write(ChangeRepo.lines(30, [10: "owner's"]), "a")
        XCTAssertEqual(try told(), ["one": ["a +1 −1 mixed"], "all": ["a +1 −1 mixed"]])
    }

    func testAChangeTheOwnerTookBackIsNowhere() throws {
        try say("one")
        repo.write(ChangeRepo.lines(30, [10: "mine"]), "a")
        repo.write("new\n", "n")
        try stop()
        repo.write(ChangeRepo.lines(), "a")
        repo.delete("n")
        try say("two")
        XCTAssertEqual(try told()["all"], [])
    }

    func testAFileTheOwnerRenamedKeepsTheSessionsLines() throws {
        try say("one")
        repo.write(ChangeRepo.lines(30, [10: "mine"]), "a")
        repo.write(ChangeRepo.lines(30, [1: "new"]), "n")
        try stop()
        repo.git(["mv", "a", "b"])
        repo.delete("n")
        repo.write(ChangeRepo.lines(30, [1: "new"]), "m")
        try say("two")
        repo.write(ChangeRepo.lines(30, [10: "mine", 20: "more"]), "b")
        let seen = try told()
        XCTAssertEqual(seen["one"], ["b +1 −1", "m +30 −0"])
        XCTAssertEqual(seen["two"], ["b +1 −1"])
        XCTAssertEqual(seen["all"], ["b +2 −2", "m +30 −0"])
    }

    func testARebaseOfTheOwnersBetweenTheTurns() throws {
        copy = repo.worktree("w")
        try say("one")
        repo.write(ChangeRepo.lines(30, [10: "mine"]), "a", in: copy)
        repo.commit("mine", in: copy)
        try stop()
        repo.write(ChangeRepo.lines(30, [25: "others'"]), "a")
        repo.write("others'\n", "o")
        repo.commit("others'")
        repo.git(["rebase", "-q", "main"], in: copy)
        try say("two")
        XCTAssertEqual(try told(), ["one": ["a +1 −1"], "two": [], "all": ["a +1 −1"]])
    }

    // MARK: Others within a turn

    func testMainMergedByTheSessionIsOthers() throws {
        copy = repo.worktree("w")
        try say("one")
        repo.write(ChangeRepo.lines(30, [10: "mine"]), "a", in: copy)
        repo.commit("mine", in: copy)
        repo.write(ChangeRepo.lines(30, [25: "others'"]), "a")
        repo.write("others'\n", "o")
        repo.commit("others'")
        repo.git(["merge", "-q", "--no-edit", "main"], in: copy)
        repo.write("after\n", "n", in: copy)
        XCTAssertEqual(try told("open"), ["one": ["a +1 −1", "n +1 −0"], "all": ["a +1 −1", "n +1 −0"]])
        try stop()
        XCTAssertEqual(try told("over"), ["one": ["a +1 −1", "n +1 −0"], "all": ["a +1 −1", "n +1 −0"]])
    }

    func testARebaseByTheSessionOfWhatItDidInTurnsBefore() throws {
        copy = repo.worktree("w")
        try say("one")
        repo.write(ChangeRepo.lines(30, [10: "mine"]), "a", in: copy)
        repo.commit("mine", in: copy)
        try stop()
        repo.write(ChangeRepo.lines(30, [25: "others'"]), "a")
        repo.commit("others'")
        try say("two")
        repo.git(["rebase", "-q", "main"], in: copy)
        repo.write("after\n", "n", in: copy)
        try say("three")
        XCTAssertEqual(
            try told(), ["one": ["a +1 −1"], "two": ["n +1 −0"], "three": [], "all": ["a +1 −1", "n +1 −0"]])
    }

    func testASquashOfWhatItDidInTurnsBeforeChangesNothing() throws {
        copy = repo.worktree("w")
        try say("one")
        for name in ["x", "y"] {
            repo.write("mine\n", name, in: copy)
            repo.commit(name, in: copy)
        }
        try stop()
        try say("two")
        repo.git(["reset", "-q", "--soft", "main"], in: copy)
        repo.commit("both", in: copy)
        XCTAssertEqual(try told(), ["one": ["x +1 −0", "y +1 −0"], "two": [], "all": ["x +1 −0", "y +1 −0"]])
    }

    func testItsOwnCommitDroppedIsItsChange() throws {
        copy = repo.worktree("w")
        try say("one")
        repo.write("mine\n", "x", in: copy)
        repo.commit("x", in: copy)
        try stop()
        try say("two")
        repo.git(["reset", "-q", "--hard", "main"], in: copy)
        XCTAssertEqual(try told(), ["one": ["x +1 −0"], "two": ["x +0 −1"], "all": []])
    }

    func testAnothersBranchMergedIsNotTheSessions() throws {
        let other = repo.worktree("other")
        try desk.keep(moment(.message(said: "do", of: nil, packet: nil), session: "claude-two", in: other), of: "claude-two")
        repo.write("two's\n", "t", in: other)
        repo.commit("two's", in: other)
        try desk.keep(moment(.end, session: "claude-two", in: other), of: "claude-two")

        copy = repo.worktree("w")
        try say("one")
        repo.write("mine\n", "x", in: copy)
        repo.commit("mine", in: copy)
        repo.git(["merge", "-q", "--no-edit", "other"], in: copy)
        try stop()
        // Told by what was kept as the turn ended.
        try FileManager.default.removeItem(atPath: desk.store("claude-two").folder)
        XCTAssertEqual(try told()["all"], ["x +1 −0"])
    }

    // MARK: Copies

    func testACleanWorktreeAndBackWithAMergeIsOneWork() throws {
        try say("one")
        let work = repo.worktree("w")
        try go(to: work)
        repo.write("mine\n", "x", in: work)
        repo.commit("mine", in: work)
        XCTAssertEqual(try told("in the worktree"), ["one": ["x +1 −0"], "all": ["x +1 −0"]])
        try say("two")
        repo.write("more\n", "y", in: work)
        repo.commit("more", in: work)
        // Others meanwhile, over whom it is rebased.
        repo.write("others'\n", "o")
        repo.commit("others'")
        repo.git(["rebase", "-q", "main"], in: work)
        try go(to: repo.project)
        repo.git(["merge", "-q", "--ff-only", "w"])
        XCTAssertEqual(
            try told("merged"), ["one": ["x +1 −0"], "two": ["y +1 −0"], "all": ["x +1 −0", "y +1 −0"]])
        try stop()
        repo.git(["worktree", "remove", "--force", work])
        try say("three")
        XCTAssertEqual(
            try told("the copy gone"),
            ["one": ["x +1 −0"], "two": ["y +1 −0"], "three": [], "all": ["x +1 −0", "y +1 −0"]])
    }

    /// The session goes back from a copy it took away itself: what it did
    /// there last was never taken.
    private func back(from work: String, _ move: SessionMoment.Move) throws {
        repo.git(["worktree", "remove", "--force", work])
        copy = repo.project
        try desk.keep(moment(move), of: session)
    }

    func testACopyMergedAndTakenAwayBeforeTheTurnEnds() throws {
        let other = repo.worktree("other")
        try desk.keep(moment(.message(said: "do", of: nil, packet: nil), session: "claude-two", in: other), of: "claude-two")
        repo.write("two's\n", "t", in: other)
        repo.commit("two's", in: other)
        try desk.keep(moment(.end, session: "claude-two", in: other), of: "claude-two")

        try say("one")
        let work = repo.worktree("w")
        try go(to: work)
        // In the main copy meanwhile: another session's work merged, and
        // the owner's not committed.
        repo.git(["merge", "-q", "--ff-only", "other"])
        repo.write("owner's\n", "o")
        repo.write("mine\n", "x", in: work)
        repo.commit("mine", in: work)
        repo.git(["rebase", "-q", "main"], in: work)
        repo.git(["merge", "-q", "--ff-only", "w"])
        try back(from: work, .end)
        let seen = ["one": ["x +1 −0"], "all": ["x +1 −0"]]
        XCTAssertEqual(try told("stopped"), seen)
        XCTAssertEqual(try desk.summary(session, live: nil)?.stretches.map(\.isCut), [false])
        try say("two")
        repo.write("more\n", "y")
        XCTAssertEqual(try told("then"), ["one": ["x +1 −0"], "two": ["y +1 −0"], "all": ["x +1 −0", "y +1 −0"]])
    }

    func testACopyTakenAwayAfterSomeOfItsWorkWasSeen() throws {
        for (name, move) in [("w", SessionMoment.Move.end), ("v", .look)] {
            try say("one \(name)")
            let work = repo.worktree(name)
            try go(to: work)
            repo.write("1\n", name, in: work)
            try say("two \(name)")
            repo.write("1\n2\n", name, in: work)
            repo.commit("mine", in: work)
            repo.git(["merge", "-q", "--no-ff", "--no-edit", name])
            try back(from: work, move)
            let seen = try told(name)
            XCTAssertEqual(seen["one \(name)"], ["\(name) +1 −0"])
            XCTAssertEqual(seen["two \(name)"], ["\(name) +1 −0"])
            XCTAssertTrue(try XCTUnwrap(seen["all"]).contains("\(name) +2 −0"))
        }
    }

    func testACopyTakenAwayWithNothingMergedIsSaid() throws {
        try say("one")
        let work = repo.worktree("w")
        try go(to: work)
        repo.write("mine\n", "x", in: work)
        repo.commit("mine", in: work)
        try back(from: work, .end)
        try say("two")
        let summary = try XCTUnwrap(desk.summary(session, live: moment(.look)))
        XCTAssertEqual(summary.stretches.map(\.isCut), [true, false])
        XCTAssertEqual(summary.totals.map(\.isCut), [true])
    }

    func testOthersInACopyTakenAwayAreSaid() throws {
        try say("one")
        let work = repo.worktree("w")
        copy = work
        try desk.keep(moment(.look, shared: true, left: repo.project), of: session)
        repo.write("mine\n", "x", in: work)
        repo.commit("mine", in: work)
        repo.git(["merge", "-q", "--ff-only", "w"])
        try back(from: work, .end)
        XCTAssertEqual(try told()["one shared"], ["x +1 −0"])
    }

    func testWorkNotMergedStaysInItsCopy() throws {
        try say("one")
        let work = repo.worktree("w")
        try go(to: work)
        repo.write(ChangeRepo.lines(30, [10: "mine"]), "a", in: work)
        try go(to: repo.project)
        // The same file in another place hides nothing.
        repo.write(ChangeRepo.lines(30, [25: "here"]), "a")
        // The first copy had nothing of the work: it went into the second
        // whole.
        let seen = [
            "one": ["a +1 −1"], "one in project": ["a +1 −1"], "all project": ["a +1 −1"], "all w": ["a +1 −1"],
        ]
        XCTAssertEqual(try told("open"), seen)
        try say("two")
        XCTAssertEqual(try told("then"), seen.merging(["two": []]) { $1 })
    }

    func testALookIntoAnotherCopyPartsNothing() throws {
        let work = repo.worktree("w")
        copy = work
        try say("one")
        for number in 1...3 {
            repo.write(ChangeRepo.lines(30, [number: "mine"]), "a", in: work)
            try go(to: repo.project)
            // Looked at from there, the work is in the copy it was left in.
            let left = ["a +1 −1"] + (1..<number).map { "n\($0) +1 −0" }
            XCTAssertEqual(try told("there")["all w"], left)
            try go(to: work)
            repo.write("after\n", "n\(number)", in: work)
            let files = left + ["n\(number) +1 −0"]
            XCTAssertEqual(try told("back"), ["one": files, "all": files])
        }
        // Others wrote there meanwhile: whose it is is not known.
        try go(to: repo.project)
        repo.write("others'\n", "o")
        try go(to: work)
        XCTAssertEqual(try told("written there")["all project"], ["o +1 −0"])
    }

    func testWorkGoesOnOverTheMergedLinesAtOnce() throws {
        let work = repo.worktree("w")
        copy = work
        try say("one")
        repo.write(ChangeRepo.lines(30, [10: "mine"]), "a", in: work)
        repo.commit("mine", in: work)
        try go(to: repo.project)
        repo.git(["merge", "-q", "--ff-only", "w"])
        repo.write(ChangeRepo.lines(30, [10: "mine again"]), "a")
        try say("two")
        XCTAssertEqual(try told(), ["one": ["a +1 −1"], "two": [], "all": ["a +1 −1"]])
    }

    // MARK: Tasks

    func testATaskIsOneStretch() throws {
        try say("one")
        repo.write("1\n", "x")
        try desk.keep(moment(.look, tasks: [7]), of: session)
        repo.write("1\n", "y")
        try say("about the task", tasks: [7])
        repo.write("1\n2\n", "y")
        try stop(tasks: [7])
        XCTAssertEqual(try told(), ["one": ["x +1 −0"], "#7": ["y +2 −0"], "all": ["x +1 −0", "y +2 −0"]])
        // Closed as the owner said something: the session goes on by it.
        try begin(tasks: [7])
        try desk.keep(moment(.look), of: session)
        repo.write("1\n", "z")
        XCTAssertEqual(
            try told(),
            [
                "one": ["x +1 −0"], "#7": ["y +2 −0"], "about the task": ["z +1 −0"],
                "all": ["x +1 −0", "y +2 −0", "z +1 −0"],
            ])
    }

    // MARK: Ends

    func testSentBackTheWorkGoesOn() throws {
        try say("one")
        repo.write("1\n", "x")
        try stop()
        repo.write("1\n2\n", "x")
        try desk.keep(moment(.sentBack), of: session)
        repo.write("1\n2\n3\n", "x")
        try stop()
        XCTAssertEqual(try told(), ["one": ["x +3 −0"], "all": ["x +3 −0"]])
    }

    func testAStateNotTakenHidesNothing() throws {
        try say("one")
        repo.write("1\n", "x")
        try stop()
        try desk.keep(
            SessionMoment(
                move: .message(said: "two", of: nil, packet: nil), at: repo.now, root: copy, failed: "too long"),
            of: session)
        repo.write("1\n2\n", "x")
        try stop()
        XCTAssertEqual(try told(), ["one joined": ["x +2 −0"], "all": ["x +2 −0"]])
    }

    /// The project's git dropped what no branch has: the stretches it stood
    /// in say so, and the others are as they were.
    func testWhatGitThrewAwayIsLost() throws {
        try say("one")
        repo.write("1\n", "one")
        repo.commit("dropped")
        try say("two")
        repo.git(["reset", "-q", "--hard", "HEAD~1"])
        try say("three")
        repo.write("3\n", "three")
        repo.git(["reflog", "expire", "--expire=now", "--all"])
        repo.git(["gc", "-q", "--prune=now"])
        let summary = try XCTUnwrap(desk.summary(session, live: moment(.look)))
        XCTAssertEqual(summary.stretches.map(\.isLost), [true, true, false])
        XCTAssertEqual(summary.stretches.last?.count.files, 1)
        XCTAssertThrowsError(
            try desk.files(session, .between(summary.stretches[0].from.id, summary.stretches[0].to?.id)))
    }

    func testAnotherSessionInTheCopyIsSaid() throws {
        try say("one", shared: true)
        repo.write("1\n", "x")
        try say("two")
        try stop()
        try say("three")
        XCTAssertEqual(Set(try told().keys), ["one shared", "two", "three", "all"])
    }

    /// Nothing changed between the turns, and they are one: others are said
    /// where they worked, and not in the stretch beside it.
    func testOthersAreSaidOnlyWhereTheyWorked() throws {
        try say("one")
        repo.write("1\n", "x")
        try stop()
        try say("two", shared: true)
        repo.write("1\n2\n", "x")
        try stop()
        try say("three")
        repo.write("1\n2\n3\n", "x")
        XCTAssertEqual(Set(try told().keys), ["one", "two shared", "three", "all"])
        // One that came and went in the middle of a turn.
        try say("four")
        try desk.keep(SessionMoment(move: .shared, at: repo.now, root: copy), of: session)
        repo.write("4\n", "x")
        try say("five")
        repo.write("5\n", "x")
        XCTAssertEqual(Set(try told().keys), ["one", "two shared", "three", "four shared", "five", "all"])
    }

    /// The state a turn ended on goes as the turn goes on, and what it said
    /// of others does not.
    func testOthersAreSaidOfATurnThatGoesOn() throws {
        try say("one")
        try desk.keep(SessionMoment(move: .shared, at: repo.now, root: copy), of: session)
        repo.write("1\n", "x")
        try stop()
        try begin()
        XCTAssertEqual(Set(try told().keys), ["one shared", "all"])
    }

    /// A record of before each state said it: its turn's word is theirs.
    func testARecordOfBeforeKeepsItsWordOfOthers() throws {
        try say("one", shared: true)
        repo.write("1\n", "x")
        try say("two")
        var record = try XCTUnwrap(desk.load(session))
        for place in record.snaps.indices { record.snaps[place].isShared = nil }
        record.turns[0].isShared = true
        try desk.store(session).save(record)
        repo.write("1\n2\n", "x")
        XCTAssertEqual(Set(try told().keys), ["one shared", "two shared", "all"])
        try say("three")
        repo.write("1\n2\n3\n", "x")
        XCTAssertEqual(Set(try told().keys), ["one shared", "two shared", "three", "all"])
    }

    // MARK: What cannot be told

    private func sayUnseen(_ words: String, tasks: [Int] = []) throws {
        repo.now += 60
        try desk.keep(
            SessionMoment(
                move: .message(said: words, of: nil, packet: nil), at: repo.now, root: copy, failed: "too long",
                tasks: tasks),
            of: session)
    }

    func testAFirstStateNotTakenIsSaid() throws {
        try sayUnseen("one")
        repo.write("1\n", "x")
        var summary = try XCTUnwrap(desk.summary(session, live: nil))
        XCTAssertTrue(summary.isMissed)
        XCTAssertEqual(summary.stretches, [])

        try say("two")
        repo.write("1\n2\n", "x")
        try say("three")
        summary = try XCTUnwrap(desk.summary(session, live: moment(.look)))
        XCTAssertFalse(summary.isMissed)
        XCTAssertEqual(summary.stretches.map(\.from.said), ["two", "three"])
        XCTAssertEqual(summary.stretches.map(\.isMissed), [true, false])
        XCTAssertEqual(summary.stretches.map(\.isJoined), [false, false])
        XCTAssertEqual(summary.totals.map(\.isMissed), [true])
    }

    func testAFirstStateNotTakenWithinATaskIsSaid() throws {
        try sayUnseen("one", tasks: [7])
        repo.write("1\n", "x")
        XCTAssertTrue(try XCTUnwrap(desk.summary(session, live: nil)).isMissed)

        try say("two", tasks: [7])
        repo.write("1\n2\n", "x")
        // Within the task the owner's words part nothing, taken or not.
        try sayUnseen("three", tasks: [7])
        let summary = try XCTUnwrap(desk.summary(session, live: moment(.look, tasks: [7])))
        XCTAssertFalse(summary.isMissed)
        XCTAssertEqual(summary.stretches.map(\.from.tasks), [[7]])
        XCTAssertEqual(summary.stretches.map(\.isMissed), [true])
        XCTAssertEqual(summary.stretches.map(\.isJoined), [false])
        XCTAssertEqual(summary.totals.map(\.isMissed), [true])
    }

    func testNothingWaitsToBeCommittedInACopyGone() throws {
        let work = repo.worktree("w")
        copy = work
        try say("one")
        repo.write("1\n", "x", in: work)
        try stop()
        XCTAssertEqual(try desk.summary(session, live: nil)?.uncommitted?.files, 1)
        repo.git(["worktree", "remove", "--force", work])
        let summary = try XCTUnwrap(desk.summary(session, live: nil))
        XCTAssertNil(summary.uncommitted)
        XCTAssertEqual(summary.stretches.map(\.count.files), [1])
        XCTAssertNil(try desk.kept(session)?.uncommitted)
    }

    // MARK: Later is the same as at once

    func testWorkedOutLaterItIsTheSame() throws {
        func work(looks: Bool) throws -> [String: [String]] {
            tearDown()
            try setUpWithError()
            func look() throws { if looks { _ = try told() } }
            try say("one")
            let work = repo.worktree("w")
            try go(to: work)
            try look()
            repo.write(ChangeRepo.lines(30, [10: "mine"]), "a", in: work)
            repo.commit("mine", in: work)
            try stop()
            try look()
            repo.write(ChangeRepo.lines(30, [25: "others'"]), "a")
            repo.commit("others'")
            try say("two")
            repo.git(["rebase", "-q", "main"], in: work)
            repo.write("two\n", "t", in: work)
            repo.commit("two", in: work)
            try look()
            try go(to: repo.project)
            repo.git(["merge", "-q", "--ff-only", "w"])
            repo.git(["worktree", "remove", "--force", work])
            repo.git(["branch", "-q", "-D", "w"])
            try look()
            try stop()
            repo.write("owner's\n", "o")
            try say("three")
            repo.write("three\n", "h")
            try stop()
            return try told()
        }
        let atOnce = try work(looks: true)
        XCTAssertEqual(
            atOnce,
            [
                "one": ["a +1 −1"], "two": ["t +1 −0"], "three": ["h +1 −0"], "all": ["a +1 −1", "h +1 −0", "t +1 −0"],
            ])
        XCTAssertEqual(try work(looks: false), atOnce)
    }

    func testWhatWasToldLastIsGivenWithNothingTaken() throws {
        try say("one")
        repo.write("1\n", "x")
        let looked = try XCTUnwrap(desk.summary(session, live: moment(.look)))
        let record = desk.load(session)
        repo.write("1\n2\n", "x")
        let kept = try XCTUnwrap(desk.kept(session))
        XCTAssertEqual(kept.stretches, looked.stretches)
        XCTAssertEqual(kept.totals, looked.totals)
        XCTAssertEqual(desk.load(session), record)
    }

    /// Nothing is written into the project's repository.
    func testTheRepositoryIsNotTouched() throws {
        repo.write("1\n", "x")
        let before = try repo.gitFolder()
        try say("one")
        repo.write("2\n", "x")
        try stop()
        _ = try told()
        XCTAssertEqual(try repo.gitFolder(), before)
    }

    func testAnOwnersFolderIsAPlainName() {
        XCTAssertEqual(ChangeOwner.session(vendor: .claude, id: "AB-1")?.folder, "claude-ab-1")
        for id in ["", "../x", "a/b", ".", "a b"] { XCTAssertNil(ChangeOwner.session(vendor: .claude, id: id), id) }
        XCTAssertFalse(ChangeOwner.isSession("12"))
    }
}
