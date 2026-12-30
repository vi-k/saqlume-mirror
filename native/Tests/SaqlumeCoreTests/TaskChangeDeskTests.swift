import Foundation
import XCTest

@testable import SaqlumeCore

/// The changes of a task kept at the boundaries of its work and told by
/// their stretches (task 452), on real repositories.
final class TaskChangeDeskTests: XCTestCase {
    private var repo: ChangeRepo!
    private var desk: TaskChangeDesk!
    private var documents: [String: Data] = [:]

    override func setUpWithError() throws {
        try XCTSkipIf(TrackerHistory.git() == nil, "no git on this machine")
        repo = try ChangeRepo()
        repo.write(ChangeRepo.lines(), "a")
        repo.commit("the first")
        desk = TaskChangeDesk(base: repo.folder + "/helper", project: repo.project)
        documents = [:]
    }

    override func tearDown() { repo?.remove() }

    private func moment(
        _ move: ChangeMoment.Move, _ root: String?, stage: String? = nil, round: Int? = nil, brief: Int? = nil,
        named: Bool = false, packet: Int? = nil
    ) -> ChangeMoment {
        repo.now += 60
        defer { repo.now += 60 }
        let taken = desk.capture(7, root: root, documents: documents)
        return ChangeMoment(
            move: move, stage: stage, round: round, brief: brief, packet: packet, at: repo.now, root: root,
            isNamed: named, capture: taken.capture, failed: taken.failed)
    }

    private func keep(
        _ kind: ChangeBoundaryKind, _ root: String?, stage: String? = nil, round: Int? = nil, brief: Int? = nil,
        named: Bool = false, old: OldTask? = nil
    ) throws {
        try desk.keep(moment(.boundary(kind), root, stage: stage, round: round, brief: brief, named: named), of: 7, old: old)
    }

    private func others(_ name: String = "o") {
        repo.write("others \(UUID().uuidString)\n", name)
        repo.commit("others")
    }

    private func said(_ files: [ChangedFile]) -> [String] {
        files.map { file in
            let sign = file.isLarge ? "large" : file.isBinary ? "binary" : "+\(file.added) −\(file.removed)"
            return "\(file.isDocument ? "doc " : "")\(file.oldPath.map { $0 + " → " } ?? "")\(file.path) "
                + "\(file.status.rawValue) \(sign)" + (file.isMixed ? " mixed" : "")
        }
    }

    /// Every stretch by the boundary it begins at, with its files, and the
    /// whole under `all`.
    private func told(_ live: String?, old: OldTask? = nil) throws -> [String: [String]] {
        let summary = try desk.summary(7, live: live.map { moment(.boundary(.end), $0) }, old: old)
        var out: [String: [String]] = [:]
        for stretch in summary.stretches {
            let name = "\(stretch.from.kind.rawValue) \(stretch.from.stage ?? "")\(stretch.from.round.map { " \($0)" } ?? "")"
            let files = try desk.files(7, .between(stretch.from.id, stretch.to?.id))
            XCTAssertEqual(files.count, stretch.count.files)
            XCTAssertEqual(files.map(\.added).reduce(0, +), stretch.count.added)
            out[name + (stretch.isJoined ? " joined" : "")] = said(files)
        }
        if let total = summary.total { out["all"] = said(try desk.files(7, .between(total.from.id, total.to?.id))) }
        return out
    }

    /// What was worked out last is given again with nothing taken anew, and
    /// after a boundary nobody has looked since as that boundary has it.
    func testWhatWasKnownIsGivenWithoutALook() throws {
        XCTAssertNil(try desk.kept(7))
        try keep(.start, repo.project)
        let copy = repo.worktree("t")
        repo.write("mine\n", "m", in: copy)
        try keep(.review, copy, stage: "design", round: 1, named: true)
        repo.write("mine\nmore\n", "m", in: copy)
        let looked = try desk.summary(7, live: moment(.boundary(.end), copy), old: nil)
        let record = desk.store(7).load()

        repo.write("later\n", "l", in: copy)
        repo.commit("later", in: copy)
        var kept = try XCTUnwrap(desk.kept(7))
        XCTAssertEqual(kept.stretches.map(\.count), looked.stretches.map(\.count))
        XCTAssertEqual(kept.total?.count, looked.total?.count)
        XCTAssertEqual(kept.uncommitted, looked.uncommitted)
        XCTAssertEqual(desk.store(7).load(), record)

        try keep(.rework, copy, stage: "trial")
        XCTAssertNil(desk.store(7).load()?.live)
        kept = try XCTUnwrap(desk.kept(7))
        XCTAssertEqual(kept.stretches.map(\.from.kind), [.start, .review, .rework])
        XCTAssertEqual(kept.stretches.last?.count, ChangeCount())
        XCTAssertNil(kept.uncommitted)
        let total = try XCTUnwrap(kept.total)
        XCTAssertNil(total.to)
        let files = try desk.files(7, .between(total.from.id, nil))
        XCTAssertEqual(said(files), ["l added +1 −0", "m added +2 −0"])
        XCTAssertEqual(files.count, total.count.files)
    }

    func testAWorkOfTwoRoundsAcrossARebaseAndAShow() throws {
        try keep(.start, repo.project)
        let copy = repo.worktree("t")
        repo.write("mine\n", "m", in: copy)
        repo.commit("one", in: copy)
        try keep(.review, copy, stage: "review", round: 1, brief: 1, named: true)
        repo.write("mine\nfixed\n", "m", in: copy)
        repo.commit("fix", in: copy)
        others()
        repo.git(["rebase", "-q", "main"], in: copy)
        try keep(.review, copy, stage: "review", round: 2, brief: 2, named: true)
        repo.git(["merge", "-q", "--ff-only", "t"])
        others()
        repo.git(["rebase", "-q", "main"], in: copy)
        try keep(.rework, copy, stage: "trial")
        repo.write("not committed\n", "u", in: copy)
        XCTAssertEqual(
            try told(copy),
            [
                "start ": ["m added +1 −0"], "review review 1": ["m modified +1 −0"], "review review 2": [],
                "rework trial": ["u added +1 −0"], "all": ["m added +2 −0", "u added +1 −0"],
            ])
        XCTAssertEqual(try desk.files(7, .uncommitted).map(\.path), ["u"])

        // Closed, its copy and branch gone and the project cleaned: the
        // same is told.
        repo.git(["add", "-A"], in: copy)
        repo.git(["commit", "-q", "-m", "last"], in: copy)
        try keep(.end, copy)
        repo.git(["worktree", "remove", "--force", copy])
        repo.git(["branch", "-D", "t"])
        repo.git(["reflog", "expire", "--expire=now", "--all"])
        repo.git(["gc", "-q", "--prune=now"])
        XCTAssertEqual(
            try told(nil),
            [
                "start ": ["m added +1 −0"], "review review 1": ["m modified +1 −0"], "review review 2": [],
                "rework trial": ["u added +1 −0"], "all": ["m added +2 −0", "u added +1 −0"],
            ])
    }

    /// The finding 9 of the design's review: the commit the work began on
    /// is in no branch any more and the project was cleaned.
    func testTheFirstCommitOutlivesACleaning() throws {
        let copy = repo.worktree("t")
        repo.write("before\n", "b", in: copy)
        repo.commit("the task before", in: copy)
        try keep(.start, copy)
        repo.write("mine\n", "m", in: copy)
        repo.commit("one", in: copy)
        others()
        repo.git(["rebase", "-q", "main"], in: copy)
        repo.git(["reflog", "expire", "--expire=never", "--expire-unreachable=now", "--all"])
        // A cleaning lets go of a journal of ninety days too, as the times
        // of a case are.
        repo.git(["-c", "gc.reflogExpire=never", "gc", "-q", "--prune=now"])
        try keep(.review, copy, stage: "review", round: 1, brief: 1)
        XCTAssertEqual(try told(copy)["start "], ["m added +1 −0"])
    }

    // MARK: The owner's comments (task 382)

    private func edges() -> [String] {
        (desk.store(7).load()?.boundaries ?? []).map { "\($0.kind.rawValue)\($0.packet.map { " \($0)" } ?? "")" }
    }

    func testAPacketOfCommentsPartsTheWorkOnce() throws {
        let copy = repo.worktree("t")
        try keep(.start, copy)
        repo.write("mine\n", "m", in: copy)
        try desk.keep(moment(.boundary(.rework), copy, stage: "trial", packet: 1), of: 7)
        // Sent again, its answer lost, and the session's step onto the gate
        // they were sent at.
        try desk.keep(moment(.boundary(.rework), copy, stage: "trial", packet: 1), of: 7)
        try keep(.rework, copy, stage: "trial")
        XCTAssertEqual(edges(), ["start", "rework 1"])
        repo.write("answered\n", "m", in: copy)
        // Asked in words after the work the comments asked for.
        try keep(.rework, copy, stage: "trial")
        try desk.keep(moment(.boundary(.rework), copy, stage: "trial", packet: 2), of: 7)
        XCTAssertEqual(edges(), ["start", "rework 1", "rework", "rework 2"])
    }

    /// What was done in the copy before the task was taken again is not of
    /// its work, and the comments part it from then.
    func testCommentsSentToNobodyWaitForTheTaskToBeTaken() throws {
        let copy = repo.worktree("t")
        try keep(.start, copy)
        repo.write("mine\n", "m", in: copy)
        repo.commit("one", in: copy)
        try desk.keep(moment(.release, copy), of: 7)
        for packet in [1, 2, 2] {
            try desk.keep(moment(.boundary(.rework), copy, stage: "trial", packet: packet), of: 7)
        }
        XCTAssertEqual(edges(), ["start"])
        repo.write("another's\n", "x", in: copy)
        repo.commit("another task", in: copy)
        try keep(.start, copy)
        XCTAssertEqual(edges(), ["start", "rework 2"])
        XCTAssertNil(desk.store(7).load()?.awaiting)
        repo.write("answered\n", "n", in: copy)
        XCTAssertEqual(
            try told(copy),
            [
                "start ": ["m added +1 −0"], "rework trial": ["n added +1 −0"],
                "all": ["m added +1 −0", "n added +1 −0"],
            ])
    }

    /// A record of a helper from before the comments reads as it did.
    func testARecordFromBeforeTheComments() throws {
        let copy = repo.worktree("t")
        try keep(.start, copy)
        try keep(.rework, copy, stage: "trial")
        let path = desk.store(7).folder + "/changes.json"
        let kept = try XCTUnwrap(FileManager.default.contents(atPath: path))
        for word in ["packet", "awaiting", "renames"] {
            XCTAssertFalse(String(decoding: kept, as: UTF8.self).contains(word), word)
        }
        XCTAssertEqual(edges(), ["start", "rework"])
    }

    func testFilesRenamedBetweenTheBoundaries() throws {
        repo.write(ChangeRepo.lines(40), "one")
        repo.write(ChangeRepo.lines(50, [3: "another"]), "ж \"x\"")
        repo.commit("files")
        let copy = repo.worktree("t")
        try keep(.start, copy)
        repo.git(["mv", "one", "two"], in: copy)
        try keep(.rework, copy, stage: "trial")
        try keep(.rework, copy, stage: "trial")
        repo.git(["mv", "two", "three"], in: copy)
        repo.git(["mv", "ж \"x\"", "с пробелом"], in: copy)
        // Counted, then kept, then counted for the copy as it is again.
        for _ in 0..<3 {
            _ = try desk.summary(7, live: moment(.boundary(.end), copy), old: nil)
            XCTAssertEqual(
                try desk.renames(7),
                [
                    .init(from: 1, to: 2, was: "one", now: "two"), .init(from: 3, to: nil, was: "two", now: "three"),
                    .init(from: 3, to: nil, was: "ж \"x\"", now: "с пробелом"),
                ])
        }
        XCTAssertEqual(desk.store(7).load()?.renames, ["1-2": [["one", "two"]], "2-3": []])
        XCTAssertEqual(try desk.renames(8), [])
    }

    /// The text a comment stands on, of the copy as the window looked at
    /// it, outlives the sweep of such looks.
    func testTheTextsOfCommentsAreKept() throws {
        let copy = repo.worktree("t")
        try keep(.start, copy)
        repo.write("said of\n", "m", in: copy)
        repo.write("not said of\n", "n", in: copy)
        _ = try desk.summary(7, live: moment(.boundary(.end), copy), old: nil)
        let blobs = Dictionary(uniqueKeysWithValues: try desk.files(7, .between(1, nil)).map { ($0.path, $0.new) })
        let said = try XCTUnwrap(blobs["m"] ?? nil), other = try XCTUnwrap(blobs["n"] ?? nil)
        let none = String(repeating: "a", count: 40)
        XCTAssertEqual(try desk.keepTexts(7, [none, said]), [none])
        desk.store(7).sweepLoose(olderThan: -1)
        XCTAssertEqual(try desk.keepTexts(7, [said, other]), [other])
        XCTAssertEqual(try desk.keepTexts(8, [said]), [said])
    }

    /// Nothing of the project's repository changes, its index too.
    func testTheProjectIsOnlyRead() throws {
        let copy = repo.worktree("t")
        repo.write("staged\n", "s", in: copy)
        repo.git(["add", "s"], in: copy)
        repo.write("not staged\n", "u", in: copy)
        let before = try repo.gitFolder()
        try keep(.start, copy)
        try keep(.review, copy, stage: "review", round: 1, brief: 1)
        _ = try told(copy)
        XCTAssertEqual(try repo.gitFolder(), before)
        let folder = desk.store(7).folder
        XCTAssertEqual(
            try FileManager.default.attributesOfItem(atPath: folder)[.posixPermissions] as? Int, 0o700)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder + "/scratch"), [])
    }

    func testWhatACopyKeeps() throws {
        repo.write("ignored\n", ".gitignore")
        repo.write("gone\n", "gone")
        repo.write(ChangeRepo.lines(40), "moved")
        repo.commit("files")
        let copy = repo.worktree("t")
        try keep(.start, copy)
        repo.write("no\n", "ignored", in: copy)
        repo.write("tracker\n", ".saqlume/tracker/1-a/task.md", in: copy)
        repo.delete("gone", in: copy)
        repo.write("odd\n", "с пробелом/ж \"x\"", in: copy)
        repo.write("a\u{0}b", "bin", in: copy)
        repo.git(["mv", "moved", "place"], in: copy)
        FileManager.default.createFile(
            atPath: copy + "/large", contents: Data(count: ChangeCapture.mostBytes + 1))
        XCTAssertEqual(
            try told(copy)["all"],
            [
                "bin added binary", "gone deleted +0 −1", "moved → place renamed +0 −0",
                "с пробелом/ж \"x\" added +1 −0", "large added large",
            ])
    }

    /// The copy in the middle of a merge has an index git makes no tree of.
    func testACopyWithAConflict() throws {
        let copy = repo.worktree("t")
        try keep(.start, copy)
        repo.write(ChangeRepo.lines(30, [3: "mine"]), "a", in: copy)
        repo.commit("one", in: copy)
        repo.write(ChangeRepo.lines(30, [3: "others"]), "a")
        repo.commit("others")
        repo.git(["merge", "-q", "main"], in: copy, fails: true)
        XCTAssertEqual(try told(copy)["all"]?.count, 1)
    }

    func testTheSameBriefAgainIsNoBoundary() throws {
        let copy = repo.worktree("t")
        try keep(.start, copy)
        try keep(.review, copy, stage: "review", round: 1, brief: 1)
        try keep(.review, copy, stage: "review", round: 1, brief: 1)
        XCTAssertEqual(desk.store(7).load()?.boundaries.map(\.kind), [.start, .review])
    }

    /// Taken again by another session, the work goes on; let go and taken,
    /// what was done between is not the task's.
    func testTakenAgain() throws {
        let copy = repo.worktree("t")
        try keep(.start, copy)
        repo.write("mine\n", "m", in: copy)
        repo.commit("one", in: copy)
        try keep(.start, copy)
        XCTAssertEqual(desk.store(7).load()?.spans.count, 1)
        try desk.keep(moment(.release, copy), of: 7)
        repo.write("another's\n", "x", in: copy)
        repo.commit("another task", in: copy)
        try keep(.start, copy)
        repo.write("mine\n", "n", in: copy)
        XCTAssertEqual(try told(copy), ["start ": ["m added +1 −0", "n added +1 −0"], "all": ["m added +1 −0", "n added +1 −0"]])
    }

    /// Opened again after its end the boundaries go on, and what another
    /// task did between is in no stretch.
    func testOpenedAgain() throws {
        let copy = repo.worktree("t")
        try keep(.start, copy)
        repo.write("mine\n", "m", in: copy)
        repo.commit("one", in: copy)
        try keep(.end, copy)
        repo.write("another's\n", "x", in: copy)
        repo.commit("another task", in: copy)
        try keep(.start, copy)
        repo.write("mine\n", "n", in: copy)
        let made = try desk.summary(7, live: moment(.boundary(.end), copy), old: nil)
        XCTAssertEqual(made.stretches.map(\.from.kind), [.start, .start])
        XCTAssertEqual(made.stretches.map(\.count.files), [1, 1])
        XCTAssertEqual(made.total?.count.files, 2)
    }

    /// A git that failed at a boundary leaves two stretches in one, told so.
    func testABoundaryWithNoState() throws {
        let copy = repo.worktree("t")
        try keep(.start, copy)
        repo.write("mine\n", "m", in: copy)
        var failed = moment(.boundary(.rework), copy, stage: "trial")
        failed.capture = nil
        failed.failed = "git status: outstayed its time"
        try desk.keep(failed, of: 7)
        repo.write("mine\n", "n", in: copy)
        XCTAssertEqual(try told(copy)["start  joined"], ["m added +1 −0", "n added +1 −0"])
    }

    /// The finding 3 of the design's review: the copy was named after a
    /// boundary, which the main copy others merge into had been taken at.
    func testACopyNamedLate() throws {
        try keep(.start, repo.project)
        let copy = repo.worktree("t")
        repo.write("plan\n", "p", in: copy)
        repo.commit("one", in: copy)
        others()
        try keep(.rework, repo.project, stage: "design")
        repo.write("mine\n", "m", in: copy)
        repo.commit("two", in: copy)
        try keep(.review, copy, stage: "review", round: 1, brief: 1, named: true)
        XCTAssertEqual(
            try told(copy),
            [
                "start ": ["p added +1 −0"], "rework design": ["m added +1 −0"], "review review 1": [],
                "all": ["m added +1 −0", "p added +1 −0"],
            ])
        XCTAssertEqual(desk.store(7).load()?.boundaries.map(\.isBare), [false, true, false])
    }

    func testDocuments() throws {
        let copy = repo.worktree("t")
        try keep(.start, copy)
        documents = ["requirements.md": Data("one\n".utf8)]
        try keep(.review, copy, stage: "design", round: 1, brief: 1)
        documents = ["requirements.md": Data("one\ntwo\n".utf8), "plan.md": Data("plan\n".utf8)]
        XCTAssertEqual(
            try told(copy),
            [
                "start ": ["doc requirements.md added +1 −0"],
                "review design 1": ["doc plan.md added +1 −0", "doc requirements.md modified +1 −0"],
                "all": ["doc plan.md added +1 −0", "doc requirements.md added +2 −0"],
            ])
    }

    /// Outside git there are the documents alone.
    func testAProjectWithoutGit() throws {
        let folder = repo.folder + "/plain"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        desk = TaskChangeDesk(base: repo.folder + "/helper", project: folder)
        try keep(.start, folder)
        documents = ["requirements.md": Data("one\n".utf8)]
        try keep(.rework, folder, stage: "requirements")
        documents = ["requirements.md": Data("two\n".utf8)]
        let made = try desk.summary(7, live: moment(.boundary(.end), folder), old: nil)
        XCTAssertFalse(made.hasCode)
        XCTAssertNil(made.uncommitted)
        XCTAssertEqual(made.stretches.map(\.count), [.init(files: 1, added: 1, removed: 0), .init(files: 1, added: 1, removed: 1)])
        XCTAssertEqual(
            TrackerHistory.runInFolder(
                ["cat-file", "blob", try XCTUnwrap(try desk.files(7, .between(2, nil)).first?.new)],
                folder: made.repository, seconds: 10,
                extra: ["GIT_OBJECT_DIRECTORY": made.objects, "GIT_ALTERNATE_OBJECT_DIRECTORIES": made.alternates]
            ).output, Data("two\n".utf8))
    }

    // MARK: What the first review of the code found

    /// Finding 3: the work began before the first commit, on files that lay
    /// there already.
    func testAWorkBegunBeforeTheFirstCommit() throws {
        let folder = repo.folder + "/empty"
        repo.git(["init", "-q", "-b", "main", folder])
        repo.git(["config", "user.name", "Test"], in: folder)
        repo.git(["config", "user.email", "test@localhost"], in: folder)
        desk = TaskChangeDesk(base: repo.folder + "/helper", project: folder)
        documents = ["requirements.md": Data("one\n".utf8)]
        repo.write("before\n", "b", in: folder)
        try keep(.start, folder)
        XCTAssertNil(desk.store(7).load()?.boundaries.first?.failed)
        repo.write("mine\n", "m", in: folder)
        XCTAssertEqual(try told(folder)["all"], ["m added +1 −0"])
        let before = try desk.summary(7, live: moment(.boundary(.end), folder), old: nil)
        XCTAssertTrue(before.hasCode)
        XCTAssertEqual(before.uncommitted?.files, 2)

        repo.commit("the first", in: folder)
        XCTAssertEqual(try told(folder)["all"], ["m added +1 −0"])
        XCTAssertEqual(try desk.files(7, .uncommitted), [])
        try keep(.review, folder, stage: "review", round: 1, brief: 1)
        repo.write("mine\nfixed\n", "m", in: folder)
        repo.commit("fix", in: folder)
        try keep(.end, folder)
        XCTAssertEqual(
            try told(nil),
            ["start ": ["m added +1 −0"], "review review 1": ["m modified +1 −0"], "all": ["m added +2 −0"]])
    }

    /// The same finding: the session makes the repository itself, and what
    /// lay in the folder before is not known.
    func testAWorkBegunBeforeTheRepository() throws {
        let folder = repo.folder + "/plain"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        desk = TaskChangeDesk(base: repo.folder + "/helper", project: folder)
        try keep(.start, folder)
        repo.git(["init", "-q", "-b", "main", folder])
        repo.git(["config", "user.name", "Test"], in: folder)
        repo.git(["config", "user.email", "test@localhost"], in: folder)
        repo.write("mine\n", "m", in: folder)
        repo.commit("the first", in: folder)
        XCTAssertEqual(try told(folder)["all"], ["m added +1 −0"])
        let made = try desk.summary(7, live: moment(.boundary(.end), folder), old: nil)
        XCTAssertEqual(made.total?.isBare, true)
        XCTAssertEqual(made.stretches.map(\.isBare), [true])
    }

    /// Git did not answer as the task was taken: the journal has where the
    /// copy stood.
    func testAStartNotTaken() throws {
        let copy = repo.worktree("t")
        repo.write("before\n", "b", in: copy)
        repo.commit("the task before", in: copy)
        var failed = moment(.boundary(.start), copy)
        failed.capture = nil
        failed.failed = "git status: outstayed its time"
        try desk.keep(failed, of: 7)
        repo.write("lost\n", "l", in: copy)
        repo.commit("one", in: copy)
        try keep(.review, copy, stage: "review", round: 1, brief: 1)
        repo.write("mine\n", "m", in: copy)
        XCTAssertEqual(try told(copy), ["review review 1": ["m added +1 −0"], "all": ["m added +1 −0"]])
        let made = try desk.summary(7, live: moment(.boundary(.end), copy), old: nil)
        XCTAssertEqual(made.total?.isCut, true)
        XCTAssertEqual(made.stretches.map(\.isCut), [false])
    }

    /// Finding 5: git did not give the last state of a closed task.
    func testAnEndNotTaken() throws {
        let copy = repo.worktree("t")
        try keep(.start, copy)
        repo.write("mine\n", "m", in: copy)
        try keep(.review, copy, stage: "review", round: 1, brief: 1)
        repo.write("mine\n", "n", in: copy)
        var failed = moment(.boundary(.end), copy)
        failed.capture = nil
        failed.failed = "git status: outstayed its time"
        try desk.keep(failed, of: 7)
        let made = try desk.summary(7, live: nil, old: nil)
        XCTAssertEqual(made.total?.isCut, true)
        XCTAssertEqual(made.stretches.map(\.isCut), [true])
        XCTAssertEqual(made.stretches.map(\.isJoined), [false])
        guard case let .object(total) = LiveHelperDaemon.changesPayload(made, project: repo.project, number: 7)["total"]
        else { return XCTFail("no total") }
        XCTAssertEqual(total["cut"], .bool(true))
    }

    /// The finding 6 of the second review: with one state kept there is no
    /// stretch to say so at, and the task was taken all the same.
    func testNothingButTheStartKept() throws {
        XCTAssertFalse(try desk.summary(7, live: nil, old: nil).isLost)
        let copy = repo.worktree("t")
        try keep(.start, copy)
        XCTAssertFalse(try desk.summary(7, live: moment(.copy, copy), old: nil).isLost)
        var failed = moment(.boundary(.end), copy)
        failed.capture = nil
        failed.failed = "git status: outstayed its time"
        try desk.keep(failed, of: 7)
        let made = try desk.summary(7, live: nil, old: nil)
        XCTAssertTrue(made.isLost)
        XCTAssertEqual(LiveHelperDaemon.changesPayload(made, project: repo.project, number: 7)["lost"], .bool(true))
    }

    /// The same of a copy git does not tell of as the window asks.
    func testACopyNotTaken() throws {
        let copy = repo.worktree("t")
        try keep(.start, copy)
        repo.write("mine\n", "m", in: copy)
        try keep(.review, copy, stage: "review", round: 1, brief: 1)
        var failed = moment(.copy, copy)
        failed.capture = nil
        XCTAssertEqual(try desk.summary(7, live: failed, old: nil).total?.isCut, true)
        XCTAssertEqual(try desk.summary(7, live: moment(.copy, copy), old: nil).total?.isCut, false)
    }

    /// Finding 2: the work carried into the main branch uncommitted is still
    /// the task's two boundaries on, and still said to be mixed.
    func testAnUncommittedWorkSquashedStays() throws {
        let copy = repo.worktree("t")
        try keep(.start, copy)
        repo.write("one\ntwo\nthree\n", "m", in: copy)
        try keep(.review, copy, stage: "review", round: 1, brief: 1)
        repo.write("one\ntwo\nanother\n", "m")
        repo.commit("the request (#1)")
        repo.delete("m", in: copy)
        repo.git(["reset", "-q", "--hard", "main"], in: copy)
        for round in 2...4 {
            try keep(.review, copy, stage: "review", round: round, brief: round)
            XCTAssertEqual(try told(copy)["all"], ["m added +3 −0 mixed"], "round \(round)")
        }
    }

    /// Finding 9: another session in the copy is told of what is not
    /// committed too.
    func testTheUncommittedIsShared() throws {
        let copy = repo.worktree("t")
        try keep(.start, copy)
        repo.write("mine\n", "m", in: copy)
        var live = moment(.copy, copy)
        XCTAssertFalse(try desk.summary(7, live: live, old: nil).isUncommittedShared)
        live.isShared = true
        let made = try desk.summary(7, live: live, old: nil)
        XCTAssertTrue(made.isUncommittedShared)
        let said = LiveHelperDaemon.changesPayload(made, project: repo.project, number: 7)["uncommitted"]
        XCTAssertEqual(
            said, .object(["files": .number(1), "added": .number(1), "removed": .number(0), "shared": .bool(true)]))
    }

    /// Finding 10: a file too large to keep is counted where it is listed.
    func testALargeFileIsCountedAsUncommitted() throws {
        let copy = repo.worktree("t")
        try keep(.start, copy)
        FileManager.default.createFile(
            atPath: copy + "/large", contents: Data(count: ChangeCapture.mostBytes + 1))
        XCTAssertEqual(try desk.summary(7, live: moment(.copy, copy), old: nil).uncommitted?.files, 1)
        XCTAssertEqual(try desk.files(7, .uncommitted).map(\.path), ["large"])
    }

    /// Many rounds leave one pack or a few, and all of them readable.
    func testManyBoundariesKeepFewPacks() throws {
        let copy = repo.worktree("t")
        try keep(.start, copy)
        for round in 1...6 {
            repo.write("round \(round)\n", "m\(round)", in: copy)
            repo.commit("round \(round)", in: copy)
            try keep(.review, copy, stage: "review", round: round, brief: round)
        }
        let packs = try FileManager.default.contentsOfDirectory(atPath: desk.store(7).objects + "/pack")
            .filter { $0.hasSuffix(".pack") }
        XCTAssertLessThanOrEqual(packs.count, TaskChangeStore.mostPacks)
        XCTAssertEqual(try told(copy)["review review 5"], ["m6 added +1 −0"])
        XCTAssertEqual(try told(copy)["all"]?.count, 6)
    }

    func testARecordThatCannotBeReadIsPutAside() throws {
        let store = desk.store(7)
        try store.prepare()
        FileManager.default.createFile(atPath: store.recordPath, contents: Data("{".utf8))
        XCTAssertNil(store.load())
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.recordPath + ".unread"))
    }

    // MARK: Old tasks

    private func oldTask(_ copy: String) -> OldTask {
        let started = repo.now
        repo.now += 60
        repo.write("mine\n", "m", in: copy)
        let one = repo.commit("one", in: copy)
        let first = repo.now
        repo.now += 60
        repo.write("mine\nfixed\n", "m", in: copy)
        others()
        repo.git(["add", "-A"], in: copy)
        repo.git(["commit", "-q", "-m", "fix"], in: copy)
        repo.git(["rebase", "-q", "main"], in: copy)
        let two = repo.head(in: copy)
        return OldTask(
            started: started,
            marks: [
                .init(kind: .review, stage: "review", round: 1, brief: 1, commit: one, at: first),
                .init(kind: .review, stage: "review", round: 2, brief: 2, commit: two, at: repo.now),
            ])
    }

    func testAnOldTaskWhoseCopyIsThere() throws {
        let copy = repo.worktree("t")
        let old = oldTask(copy)
        repo.write("last\n", "n", in: copy)
        XCTAssertEqual(
            try told(copy, old: old),
            [
                "start ": ["m added +1 −0"], "review review 1": ["m modified +1 −0"], "review review 2": ["n added +1 −0"],
                "all": ["m added +2 −0", "n added +1 −0"],
            ])
    }

    func testAnOldTaskWhoseCopyIsGone() throws {
        let copy = repo.worktree("t")
        let old = oldTask(copy)
        repo.git(["worktree", "remove", "--force", copy])
        let made = try desk.summary(7, live: nil, old: old)
        XCTAssertTrue(made.hasReviewsOnly)
        XCTAssertNil(made.total)
        XCTAssertEqual(try told(nil, old: old), ["review review 1": ["m modified +1 −0"]])
    }

    /// The finding 12 of the design's review: the main branch's journal is
    /// shorter than the task, and git answers with a tip that has the work.
    func testAnOldTaskPastTheJournal() throws {
        let copy = repo.worktree("t")
        let old = oldTask(copy)
        repo.git(["merge", "-q", "--ff-only", "t"])
        repo.git(["worktree", "remove", "--force", copy])
        try FileManager.default.removeItem(atPath: repo.project + "/.git/logs/refs/heads/main")
        let made = try desk.summary(7, live: nil, old: old)
        XCTAssertEqual(made.stretches, [])
        XCTAssertNil(desk.store(7).load(), "what could not be put together is not kept")
    }

    /// Seen on task 445: the feed an old task is told by has the note of the
    /// very change that is being kept, and its copy was thrown away.
    func testTheFirstBoundaryKeptOfAnOldTask() throws {
        for (kind, stage) in [(ChangeBoundaryKind.review, "review"), (.rework, "trial"), (.end, nil)] {
            let copy = repo.worktree("t-\(kind.rawValue)")
            var old = oldTask(copy)
            repo.write("not committed\n", "u", in: copy)
            let now = moment(
                .boundary(kind), copy, stage: stage, round: kind == .review ? 3 : nil, brief: kind == .review ? 3 : nil)
            old.marks.append(
                .init(kind: kind, stage: stage, round: now.round, brief: now.brief, commit: repo.head(in: copy), at: now.at - 1))
            try desk.keep(now, of: 7, old: old)

            let record = try XCTUnwrap(desk.store(7).load(), kind.rawValue)
            XCTAssertEqual(record.boundaries.map(\.kind), [.start, .review, .review, kind])
            XCTAssertEqual(record.boundaries.last?.capture.tree, now.capture?.tree, kind.rawValue)
            XCTAssertEqual(record.isOpen, kind != .end)
            repo.git(["worktree", "remove", "--force", copy])
            XCTAssertNotNil(try desk.summary(7, live: nil, old: old).total, "it outlives its copy")
            try FileManager.default.removeItem(atPath: desk.store(7).folder)
        }
    }

    /// Finding 4: one round was merged by its time, and the others still have
    /// their files.
    func testAnOldTaskWithARoundMerged() throws {
        let copy = repo.worktree("t")
        var old = oldTask(copy)
        repo.now += 60
        repo.git(["merge", "-q", "--ff-only", "t"])
        repo.now += 60
        old.marks.append(
            .init(kind: .review, stage: "review", round: 3, brief: 3, commit: repo.head(in: copy), at: repo.now))
        repo.git(["worktree", "remove", "--force", copy])
        XCTAssertEqual(try told(nil, old: old), ["review review 1": ["m modified +1 −0"]])
        XCTAssertEqual(try told(nil, old: old), ["review review 1": ["m modified +1 −0"]], "asked again")
        XCTAssertEqual(try desk.summary(7, live: nil, old: old).stretches.map(\.isCut), [true])
    }

    func testAnOldTaskWithNothingLeft() throws {
        let made = try desk.summary(
            7, live: nil,
            old: OldTask(started: 1, marks: [.init(kind: .review, commit: String(repeating: "1", count: 40), at: 2)]))
        XCTAssertEqual(made.stretches, [])
        XCTAssertTrue(made.isOld)
    }
}

final class TaskDocumentsTests: XCTestCase {
    private func note(_ text: String) -> TrackerEntry { TrackerEntry(at: "", author: "note", text: text + "\n") }

    func testWhatIsADocument() {
        let entries = [
            note("file requirements.md by sq#1"), note("file sheet.html by sq#1"), note("stage design by sq#1"),
            note("file design.md by sq#1"), note("file review-1.md by Saqlume"), note("file judge-2.md by sq#1"),
            TrackerEntry(at: "", author: "owner", text: "file words.md by me\n"), note("file gone.md by sq#1"),
            note("stage build by sq#1"), note("file report.md by sq#1"), note("file late.md by sq#1"),
            note("documents of stage trial by sq#1: late.md, sheet.html"),
        ]
        let files = [
            "design.md", "judge-2.md", "late.md", "report.md", "requirements.md", "review-1.md", "sheet.html", "words.md",
        ]
        XCTAssertEqual(
            TaskDocuments.names(files: files, entries: entries), ["design.md", "late.md", "requirements.md"])
        XCTAssertEqual(
            TaskDocuments.names(files: ["report.md"], entries: [note("file report.md by sq#1")]), ["report.md"])
    }
}
