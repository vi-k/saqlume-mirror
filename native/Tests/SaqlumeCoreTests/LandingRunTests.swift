#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import XCTest

@testable import SaqlumeCore

/// `saqlume-run --land` with no helper (task 545): the built wrapper, a real
/// repository and real locks.
final class LandingRunTests: XCTestCase {
    private var stand: QueueRunStand!
    private var git: LandingStand!

    override func setUpWithError() throws {
        stand = try QueueRunStand()
        git = try LandingStand(at: stand.project)
    }
    override func tearDownWithError() throws { (git, stand) = (nil, nil) }

    private func allow(by: LandingRule.Way = .rebase, check: String? = nil) throws {
        try stand.store.write(git.rule(by: by, check: check))
    }

    private func land(_ arguments: String..., at folder: URL? = nil) throws -> QueueRunStand.Run {
        try stand.run(arguments: ["--land"] + arguments, at: folder, environment: Self.git, output: true)
    }

    private static let git = ["GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"]

    @discardableResult
    private func branch(_ name: String, from: String = "main") -> URL {
        let copy = git.branch(name, from: from)
        git.commit(["\(name.replacingOccurrences(of: "/", with: "-")).txt": "\(name)\n"], name, in: copy)
        return copy
    }

    private func isIn(_ branch: String, _ target: String) -> Bool {
        git.git("rev-list", "\(target)..\(branch)") == ""
    }

    private func taken(_ branch: String) -> QueuePlaceRecord? {
        let files = stand.files("@\(branch)")
        return files.probe([1]).free.isEmpty ? files.record(1) : nil
    }

    /// Waits for `$T/go`, and says it is here.
    private let gate = "echo $SAQLUME_LANDING_BRANCH >> \"$T/in\"; while [ ! -e \"$T/go\" ]; do sleep 0.02; done"

    private func open() { FileManager.default.createFile(atPath: stand.file("go").path, contents: nil) }

    // MARK: - One by one

    func testTheBranchCheckedOutHereGoesWhereTheProjectSays() throws {
        try allow()
        let copy = branch("fix/login=1")
        git.commit(["c.txt": "theirs\n"], "theirs")
        let run = try land(at: copy)
        XCTAssertEqual(run.finish(), 0, run.said)
        XCTAssertEqual(git.tip("main"), git.tip("fix/login=1"))
        XCTAssertTrue(run.said.contains("fix/login=1 is landed: main is at "), run.said)
        XCTAssertNil(taken("main"))
        XCTAssertNil(taken("fix/login=1"))
    }

    func testLandingsIntoOneBranchGoOneByOne() throws {
        try allow(check: "mkdir \"$T/one\" || echo overlap >> \"$T/log\"; sleep 0.05; rmdir \"$T/one\"; echo done >> \"$T/log\"")
        let names = (0..<5).map { "fix-\($0)" }
        for name in names { branch(name) }
        let runs = try names.map { try land($0) }
        for run in runs { XCTAssertEqual(run.finish(60), 0, run.said) }
        XCTAssertEqual(stand.text("log"), String(repeating: "done\n", count: 5), "each is checked once, on all before it")
        for name in names { XCTAssertTrue(isIn(name, "main")) }
        XCTAssertEqual(git.git("rev-list", "--count", "main"), "6")
    }

    func testLandingsIntoDifferentBranchesDoNotWait() throws {
        git.git("branch", "release")
        try allow(check: "touch \"$T/$SAQLUME_LANDING_INTO\"; while [ ! -e \"$T/main\" ] || [ ! -e \"$T/release\" ]; do sleep 0.02; done")
        branch("one")
        branch("two", from: "release")
        let runs = try [land("one"), land("two", "--into", "release")]
        for run in runs { XCTAssertEqual(run.finish(), 0, run.said) }
    }

    /// Nobody lands into a branch on its way itself.
    func testABranchOnItsWayTakesNobodyIn() throws {
        try allow(check: gate)
        branch("epic")
        branch("task", from: "epic")
        let epic = try land("epic")
        XCTAssertTrue(stand.wait { stand.text("in") == "epic\n" }, epic.said)
        XCTAssertEqual(taken("epic")?.landing, .onward(LandingBranch.folder("@main")))
        XCTAssertEqual(taken("main")?.landing, .last)
        let task = try land("task", "--into", "epic")
        XCTAssertTrue(stand.wait { task.said.contains("waiting for a place: taken by → main") }, task.said)
        open()
        XCTAssertEqual(epic.finish(), 0, epic.said)
        XCTAssertEqual(task.finish(), 0, task.said)
        XCTAssertFalse(isIn("task", "main"))
        XCTAssertTrue(isIn("task", "epic"))
    }

    // MARK: - With no helper, inside its own place

    private func hold(_ branch: String, _ landing: QueuePlaceRecord.Landing?) throws -> QueuePlaceLock {
        guard case let .locked(lock) = stand.files("@\(branch)").take(1, label: "holder", token: LoadToken.random(), landing: landing)
        else { throw XCTSkip("the place is not free") }
        return lock
    }

    func testItWaitsForLandingsThatEnd() throws {
        try allow()
        for name in ["a", "b", "c"] { branch(name) }
        // `b` is on its way into `c`, which another landing has.
        let locks = try [hold("b", .onward(LandingBranch.folder("@c"))), hold("c", .last)]
        let run = try land("a", "--into", "b")
        XCTAssertTrue(stand.wait { run.said.contains("waiting for a place: taken by holder") }, run.said)
        usleep(300_000)
        XCTAssertTrue(run.process.isRunning, run.said)
        locks.forEach { $0.finish() }
        XCTAssertEqual(run.finish(), 0, run.said)
    }

    func testItDoesNotWaitForOneThatWaitsForIt() throws {
        try allow()
        for name in ["a", "b", "c"] { branch(name) }
        let locks = try [
            hold("b", .onward(LandingBranch.folder("@c"))), hold("c", .onward(LandingBranch.folder("@a"))),
        ]
        let run = try land("a", "--into", "b")
        XCTAssertEqual(run.finish(), 75, run.said)
        XCTAssertTrue(run.said.contains("it would wait for ever"), run.said)
        locks.forEach { $0.finish() }
    }

    func testOfACommandItDoesNotKnow() throws {
        try allow()
        branch("fix")
        let lock = try hold("main", nil)
        let run = try land("fix")
        XCTAssertEqual(run.finish(), 75, run.said)
        XCTAssertTrue(run.said.contains("no helper to tell a wait from a circle"), run.said)
        lock.finish()
    }

    // MARK: - With no helper, a show around its build

    /// A command of the queue `show` that takes the place of `main` inside it.
    private func build(_ line: String) throws -> QueueRunStand.Run {
        try stand.run(
            arguments: [
                "--queue", "show", "--waits", "owner", "--", "sh", "-c",
                "\"$RUN\" --queue @main --waits none -- sh -c '\(line)'",
            ], environment: Self.git, output: true)
    }

    func testABuildInsideAShowWaitsForALanding() throws {
        try allow(check: gate)
        try stand.add("show")
        branch("fix")
        let landing = try land("fix")
        XCTAssertTrue(stand.wait { stand.text("in") == "fix\n" }, landing.said)
        let show = try build("git log -1 --format=%s >> \"$T/log\"")
        XCTAssertTrue(stand.wait { show.said.contains("waiting for a place: taken by fix") }, show.said)
        open()
        XCTAssertEqual(landing.finish(), 0, landing.said)
        XCTAssertEqual(show.finish(), 0, show.said)
        XCTAssertEqual(stand.text("log"), "fix\n", "what it waited for is in")
    }

    func testALandingWaitsForABuildInsideAShow() throws {
        try allow()
        try stand.add("show")
        branch("fix")
        let show = try build("touch \"$T/in\"; while [ ! -e \"$T/go\" ]; do sleep 0.02; done; git rev-list --count main > \"$T/log\"")
        XCTAssertTrue(stand.wait { FileManager.default.fileExists(atPath: stand.file("in").path) }, show.said)
        XCTAssertEqual(taken("main")?.landing, .last)
        XCTAssertNil(stand.files("show").record(1)?.landing, "it waits for the build")
        let landing = try land("fix")
        XCTAssertTrue(stand.wait { landing.said.contains("waiting for a place: taken by") }, landing.said)
        open()
        XCTAssertEqual(show.finish(), 0, show.said)
        XCTAssertEqual(landing.finish(), 0, landing.said)
        XCTAssertEqual(stand.text("log"), "1\n")
    }

    func testABuildInsideAShowDoesNotWaitForWhatItDoesNotKnow() throws {
        try allow()
        try stand.add("show")
        for (landing, words) in [
            (nil, "no helper to tell a wait from a circle"), (.onward("show"), "it would wait for ever"),
        ] as [(QueuePlaceRecord.Landing?, String)] {
            let lock = try hold("main", landing)
            let show = try build("true")
            XCTAssertEqual(show.finish(), 75, show.said)
            XCTAssertTrue(show.said.contains(words), show.said)
            lock.finish()
        }
    }

    // MARK: - A command of one's own

    func testACommandHasTheBranchStandStill() throws {
        try allow()
        branch("fix")
        branch("other")
        let command = try stand.run(
            arguments: [
                "--queue", "@main", "--", "sh", "-c",
                "touch \"$T/in\"; while [ ! -e \"$T/go\" ]; do sleep 0.02; done; \"$RUN\" --land fix && echo mine > \"$T/log\"",
            ], environment: Self.git)
        XCTAssertTrue(stand.wait { FileManager.default.fileExists(atPath: stand.file("in").path) }, command.said)
        open()
        XCTAssertEqual(command.finish(), 0, command.said)
        XCTAssertEqual(stand.text("log"), "mine\n", "its own landing goes in its place")
        XCTAssertTrue(isIn("fix", "main"))
    }

    func testWhatIsNotThereIsRefused() throws {
        branch("fix")
        let early = try land("fix")
        XCTAssertEqual(early.finish(), 75)
        XCTAssertTrue(early.said.contains("it is allowed with set_landing"), early.said)
        try allow()
        for arguments in [["--queue", "@Main", "--", "true"], ["--land", "Fix"], ["--land", "fix", "--into", "none"]] {
            let run = try stand.run(arguments: arguments, environment: Self.git, output: true)
            XCTAssertEqual(run.finish(), 2, run.said)
            XCTAssertTrue(run.said.contains("there is no branch"), run.said)
        }
    }

    // MARK: - Stopped

    /// Every process of the tree gets the signal, as at the owner's stop.
    private func stop(_ run: QueueRunStand.Run, _ signal: Int32) throws {
        let table = try LibprocProcessProvider().snapshot()
        let top = try XCTUnwrap(table.first { $0.identity.pid == run.process.processIdentifier })
        for process in RunTreeStop.tree(of: top.identity, in: table) { kill(process.pid, signal) }
    }

    func testAStopInTheRebasePutsTheBranchBack() throws {
        try allow()
        let copy = git.branch("fix")
        let mine = git.commit(["a.txt": "mine\n"], "mine", in: copy)
        git.commit(["a.txt": "theirs\n", ".gitattributes": "a.txt merge=slow\n"], "theirs")
        git.git("config", "merge.slow.driver", "touch '\(stand.file("in").path)'; sleep 30")
        for (all, code) in [(false, 143), (true, 143)] as [(Bool, Int32)] {
            try? FileManager.default.removeItem(at: stand.file("in"))
            let run = try land("fix")
            XCTAssertTrue(stand.wait { FileManager.default.fileExists(atPath: stand.file("in").path) }, run.said)
            if all { try stop(run, SIGTERM) } else { kill(run.process.processIdentifier, SIGTERM) }
            XCTAssertEqual(run.finish(8), code, run.said)
            XCTAssertEqual(git.tip("fix"), mine)
            XCTAssertEqual(git.git("symbolic-ref", "--short", "HEAD", in: copy), "fix")
            XCTAssertEqual(git.text("a.txt", in: copy), "mine\n")
        }
        XCTAssertNil(taken("main"))
    }

    func testAStopInTheCheckLandsNothing() throws {
        try allow(check: "touch \"$T/in\"; sleep 30")
        branch("fix")
        let main = git.tip("main")
        let run = try land("fix")
        XCTAssertTrue(stand.wait { FileManager.default.fileExists(atPath: stand.file("in").path) }, run.said)
        try stop(run, SIGTERM)
        XCTAssertEqual(run.finish(8), 143, run.said)
        XCTAssertEqual(git.tip("main"), main)
    }

    /// The last step cannot be cut short: half of it would be left in the
    /// owner's copy.
    func testAStopInTheLastStepComesTooLate() throws {
        try allow()
        branch("fix")
        let hook = git.main.appendingPathComponent(".git/hooks/post-merge")
        try FileManager.default.createDirectory(at: hook.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#!/bin/sh\ntouch '\(stand.file("in").path)'\nsleep 1\ntouch '\(stand.file("out").path)'\n"
            .write(to: hook, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
        let run = try land("fix")
        XCTAssertTrue(stand.wait { FileManager.default.fileExists(atPath: stand.file("in").path) }, run.said)
        try stop(run, SIGTERM)
        XCTAssertEqual(run.finish(), 0, run.said)
        XCTAssertTrue(FileManager.default.fileExists(atPath: stand.file("out").path))
        XCTAssertTrue(run.said.contains("fix is landed"), run.said)
        XCTAssertEqual(git.git("status", "--porcelain"), "")
    }
}

/// The words of `--land` and of a branch's queue.
final class LandingOptionsTests: XCTestCase {
    private func land(_ arguments: String...) throws -> LoadRunOptions.Land? {
        try LoadRunOptions.parse(["--land"] + arguments).land
    }

    func testItIsRead() throws {
        XCTAssertEqual(try land(), .init())
        XCTAssertEqual(try land("fix"), .init(branch: "fix"))
        XCTAssertEqual(try land("--into", "epic", "fix", "--by", "merge"), .init(branch: "fix", into: "epic", by: .merge))
        XCTAssertEqual(try LoadRunOptions.parse(["--label", "L", "--land", "fix"]).label, "L")
        XCTAssertEqual(try LoadRunOptions.parse(["--queue", "@fix/a", "--", "true"]).queue, "@fix/a")
    }

    func testWhatGoesTogether() {
        for arguments in [
            ["--land", "a", "b"], ["--land", "--", "true"], ["--land", "--queue", "q"], ["--land", "--class", "idle"],
            ["--land", "--hold"], ["--land", "--by", "squash"], ["--land", "--into", "a..b"], ["--into", "a", "--", "true"],
            ["--queue", "@", "--", "true"], ["--queue", "@a b", "--", "true"], ["--queue", "Main", "--", "true"],
        ] { XCTAssertThrowsError(try LoadRunOptions.parse(arguments), "\(arguments)") }
    }
}

/// The rule and the branches' queues on disk.
final class LandingStoreTests: XCTestCase {
    private var root: URL!
    private var project: String { root.appendingPathComponent("p").path }
    private var store: QueueStore { QueueStore(data: root) }
    private let allowed = QueueDescription.Allowed(words: "yes", at: Date(timeIntervalSince1970: 1_798_000_000), session: "s")

    override func setUp() { root = URL(fileURLWithPath: "/tmp/lt-\(UUID().uuidString.prefix(8))", isDirectory: true) }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func rule(_ into: String = "main", check: String? = "make  test") throws -> LandingRule {
        try XCTUnwrap(LandingRule(project: project, into: into, by: .rebase, check: check, allowed: allowed))
    }

    func testTheRuleGivesEveryBranchAQueueOfOnePlace() throws {
        XCTAssertEqual(store.read(project: project, name: "@main"), .none)
        let rule = try rule()
        try store.write(rule)
        XCTAssertEqual(store.landing(of: project), .rule(rule))
        XCTAssertEqual(store.landings(), [rule])
        guard case let .queue(queue) = store.read(project: project, name: "@fix/a=b") else { return XCTFail("no queue") }
        XCTAssertEqual([queue.name, "\(queue.places)", queue.purpose], ["@fix/a=b", "1", "landings into fix/a=b"])
        XCTAssertEqual(store.read(project: "/other", name: "@main"), .none)
        XCTAssertEqual(store.all(), [], "a session is told of the queues the project made")

        try store.noteBranch("fix/a=b", project: project)
        XCTAssertEqual(store.branches(of: project), ["fix/a=b"])
        try QueueFile.make(.landing(nil), in: project)
        try store.removeLanding(of: project)
        XCTAssertEqual(store.read(project: project, name: "@main"), .none)
        XCTAssertEqual(store.branches(of: project), [])
    }

    func testAPermissionThatDoesNotReadAllowsNothing() throws {
        try store.write(try rule())
        let folder = store.folder(project: project, name: "@x").deletingLastPathComponent()
        try Data("{".utf8).write(to: folder.appendingPathComponent("landing.json"))
        XCTAssertEqual(store.landing(of: project), .unallowed(try rule().shape, allowed: nil))
        guard case .unallowed = store.read(project: project, name: "@main") else { return XCTFail("allowed") }
    }

    func testLimits() throws {
        XCTAssertNil(LandingRule(project: project, into: "a b", by: .merge, check: nil, allowed: allowed))
        XCTAssertNil(LandingRule(
            project: project, into: "main", by: .merge, check: String(repeating: "x", count: 501), allowed: allowed))
        XCTAssertNil(try rule(check: "  \n").check)
        for name in ["", "-a", "a..b", "a b", "a~1", "a.lock", "a/.b", "a//b", "/a", "a/", "a.", "HEAD", "@", "a@{1}", "a\nb"] {
            XCTAssertFalse(LandingBranch.isBranch(name), name)
        }
        for name in ["main", "fix/a=b", "ветка", "a@b", "v1.2", "A"] { XCTAssertTrue(LandingBranch.isBranch(name), name) }
        XCTAssertNotEqual(LandingBranch.folder("@Epic"), LandingBranch.folder("@epic"))
        XCTAssertEqual(LandingBranch.folder("landing"), "landing")
    }

    func testThePlaceSaysWhereItsLandingGoes() {
        let command = ProcessIdentity(written: "12 34 56")
        for landing in [nil, .last, .onward("@0123")] as [QueuePlaceRecord.Landing?] {
            for command in [nil, command] {
                let record = QueuePlaceRecord(label: "l", token: "t", command: command, landing: landing)
                XCTAssertEqual(QueuePlaceRecord(text: record.text), record)
            }
        }
    }
}
