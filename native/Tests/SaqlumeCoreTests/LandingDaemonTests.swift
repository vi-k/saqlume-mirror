import Foundation
import XCTest

@testable import SaqlumeCore

/// The helper's side of landing (task 545): what allows it, and the queues of
/// the branches, which come and go by themselves.
final class LandingDaemonTests: QueueDaemonCase {
    override func setUp() async throws {
        try await super.setUp()
        let git = try LandingStand(at: URL(fileURLWithPath: project))
        for branch in ["epic", "fix/a=b"] { git.git("branch", branch) }
    }

    // MARK: - Allowed

    func testOnlyWordsSaidAfterTheProposalAllowIt() async throws {
        try await hear("разрешаю landing в main")
        try await refused("queue_owner_word") { try await self.landing(quote: "разрешаю landing в main") }
        XCTAssertEqual(store.landing(of: key), .none)
        let asked = try await proposedOne()
        XCTAssertEqual([asked.name, asked.kind.rawValue], ["@", "make"])
        XCTAssertEqual(asked.landing, LandingShape(into: "main", by: .rebase, check: "make"))
        XCTAssertNil(asked.places)
        XCTAssertNil(asked.landingWas)

        try await hear("да")
        try await refused("queue_owner_word") { try await self.landing(check: "rm -rf build", quote: "да") }
        try await hear("давай")
        let made = try await landing(check: "rm -rf build", quote: "давай")
        XCTAssertEqual(made.payload["changed"], .bool(true))
        guard case let .rule(rule) = store.landing(of: key) else { return XCTFail("no rule") }
        XCTAssertEqual(rule.shape, LandingShape(into: "main", by: .rebase, check: "rm -rf build"))
        XCTAssertEqual([rule.allowed.words, rule.allowed.session], ["давай", "lead"])
        let again = try await landing(check: "rm -rf build")
        XCTAssertEqual(again.payload["changed"], .bool(false))
    }

    func testAPressAllowsChangesAndEndsIt() async throws {
        try await allow()
        let told = await note()
        XCTAssertTrue(told?.contains("branches are landed into main unless another is named, by rebase, checked with `make`") == true, told ?? "nil")
        let main = try await shown(["@main"])[0]
        XCTAssertEqual(main.landing, LandingShape(into: "main", by: .rebase, check: "make"))
        XCTAssertEqual(main.places, 1)

        try await refused("queue_owner_word") { try await self.landing(into: "epic", by: "merge", check: nil) }
        let asked = try await proposedOne()
        XCTAssertEqual(asked.kind, .change)
        XCTAssertEqual(asked.landingWas, main.landing)
        XCTAssertEqual(asked.landing, LandingShape(into: "epic", by: .merge, check: nil))
        _ = try await press(.answerQueueProposal(id: asked.id, allow: true))
        await running.daemon.runSamplingCycle()
        let epic = try await shown(["@epic"])[0]
        XCTAssertEqual(epic.landing?.into, "epic")

        try await refused("queue_owner_word") { try await self.end() }
        let end = try await proposedOne()
        XCTAssertEqual(end.kind, .remove)
        _ = try await press(.answerQueueProposal(id: end.id, allow: true))
        try await shown([])
        XCTAssertEqual(store.landing(of: key), .none)
        try await refused("queue_unknown") { try await self.end() }
    }

    /// The rule edited in the project's file is set back by the owner's word
    /// alone: the edit may be theirs.
    func testAnEditOfTheFileIsNotSetBackWithoutTheOwner() async throws {
        try await allow()
        let mine = LandingShape(into: "epic", by: .merge, check: nil)
        try QueueFile.make(.landing(mine), in: key)
        try await refused("queue_owner_word") { try await self.landing() }
        XCTAssertEqual(store.said(project: key, name: LandingRule.askName)?.landing, mine)
        let all = await proposals()
        let asked = try XCTUnwrap(all.first { $0.sessionName != nil })
        XCTAssertEqual(asked.landingWas, mine)
        _ = try await press(.answerQueueProposal(id: asked.id, allow: true))
        guard case let .rule(rule) = store.landing(of: key) else { return XCTFail("not back") }
        XCTAssertEqual(rule.shape, LandingShape(into: "main", by: .rebase, check: "make"))
        let left = await proposals()
        XCTAssertEqual(left, [])
    }

    /// An answer in words is of the rule as the ask showed it.
    func testWordsWriteNothingOverALaterEditOfTheRule() async throws {
        try await allow()
        try await refused("queue_owner_word") { try await self.landing(check: "make all") }
        try await hear("да")
        let mine = LandingShape(into: "epic", by: .merge, check: nil)
        try QueueFile.make(.landing(mine), in: key)
        try await refused("queue_owner_word") { try await self.landing(check: "make all", quote: "да") }
        XCTAssertEqual(store.said(project: key, name: LandingRule.askName)?.landing, mine)
        try await hear("да")
        _ = try await landing(check: "make all", quote: "да")
        XCTAssertEqual(store.said(project: key, name: LandingRule.askName)?.landing?.check, "make all")
    }

    func testADeclinedAskAllowsNothing() async throws {
        try await refused("queue_owner_word") { try await self.landing() }
        fixture.clock.advance(by: 5)
        _ = try await press(.answerQueueProposal(id: try await proposedOne().id, allow: false))
        try await refused("queue_declined") { try await self.landing() }
        XCTAssertEqual(store.landing(of: key), .none)
    }

    func testWhatDoesNotDoIsRefusedInWords() async throws {
        for (into, by, check, code) in [
            (nil, "rebase", nil, "landing_bad_branch"), ("Main", "rebase", nil, "landing_bad_branch"),
            ("none", "rebase", nil, "landing_bad_branch"), ("a..b", "rebase", nil, "landing_bad_branch"),
            ("main", "squash", nil, "landing_bad_way"), ("main", nil, nil, "landing_bad_way"),
            ("main", "merge", String(repeating: "x", count: 501), "landing_bad_check"),
        ] as [(String?, String?, String?, String)] {
            try await refused(code) { try await self.landing(into: into, by: by, check: check) }
        }
        let none = await proposals()
        XCTAssertEqual(none, [])
        // No project makes a queue of a branch itself.
        try await refused("queue_bad_name") { try await self.set("@main") }
    }

    /// Those who stand go where they stood for.
    func testItIsChangedWhileSomebodyStandsAndEndedOnlyWithNobody() async throws {
        try await allow()
        let holder = connected(700)
        _ = try await stand("@epic", holder)
        try await shown(["@epic", "@main"])
        try await refused("queue_busy") { try await self.press(.removeQueue(project: self.key, name: "@main")) }
        try await refused("queue_owner_word") { try await self.landing(check: "make all") }
        _ = try await press(.answerQueueProposal(id: try await proposedOne().id, allow: true))
        try await refused("queue_goes_by_itself") { try await self.press(.removeQueue(project: self.key, name: "@epic")) }
        await running.daemon.connectionClosed(try XCTUnwrap(holder.connection))
        _ = try await press(.removeQueue(project: key, name: "@main"))
        try await shown([])
        XCTAssertEqual(store.branches(of: key), [])
    }

    // MARK: - The branches' queues

    func testABranchWithNoLandingsHasNoQueue() async throws {
        let answer = try await stand("@main", connected(700))
        XCTAssertEqual(answer.payload["outcome"], .string("refused"), "\(answer.payload)")
        XCTAssertEqual(store.branches(of: key), [])
    }

    func testItComesWithTheFirstAndGoesWithTheLast() async throws {
        try await allow()
        let (one, two) = (connected(700), connected(4_344))
        let first = try await stand("@fix/a=b", one)
        XCTAssertEqual(first.payload["outcome"], .string("granted"), "\(first.payload)")
        let second = try await stand("@fix/a=b", two)
        XCTAssertEqual(second.payload["outcome"], .string("queued"), "\(second.payload)")
        let queue = try await shown(["@fix/a=b", "@main"])[0]
        XCTAssertNil(queue.landing)
        XCTAssertEqual(Set(store.branches(of: key)), ["main", "fix/a=b"])

        await running.daemon.connectionClosed(try XCTUnwrap(one.connection))
        await cycle()
        try await shown(["@fix/a=b", "@main"])
        await running.daemon.connectionClosed(try XCTUnwrap(two.connection))
        await cycle()
        try await shown(["@main"])
        XCTAssertEqual(store.branches(of: key), ["main"])
        // And comes again.
        _ = try await stand("@fix/a=b", connected(700))
        try await shown(["@fix/a=b", "@main"])
    }

    func testOneTheOwnerHoldsStays() async throws {
        try await allow()
        let holder = connected(700)
        _ = try await stand("@epic", holder)
        _ = try await press(.setLoadHold(held: true, queue: .project(root: key, name: "@epic")))
        await running.daemon.connectionClosed(try XCTUnwrap(holder.connection))
        await cycle()
        try await shown(["@epic", "@main"])
        try await again()
        let epic = try await shown(["@epic", "@main"])[0]
        XCTAssertTrue(epic.desk.held)
        _ = try await press(.setLoadHold(held: false, queue: .project(root: key, name: "@epic")))
        await cycle()
        try await shown(["@main"])
    }

    /// Those who stood at the helper before come back to their places: a new
    /// one waits for them.
    func testANewHelperWaitsForThoseWhoStood() async throws {
        try await allow()
        _ = try await stand("@epic", connected(700))
        try await again()
        await running.daemon.runSamplingCycle()
        XCTAssertEqual(Set(store.branches(of: key)), ["main", "epic"])
        let newcomer = try await stand("@epic", connected(4_344))
        XCTAssertEqual(newcomer.payload["outcome"], .string("queued"), "\(newcomer.payload)")
        // Nor is the queue of nobody taken away till then.
        fixture.clock.advance(by: LoadBook.grace + 1)
        await cycle()
        try await shown(["@epic", "@main"]) { $0[0].desk.holders.map(\.sessionName) == ["second"] }
    }

    /// A branch's queue is made long after the start: it goes by what the
    /// owner has set by then, as those made before it do (task 562).
    func testABranchsQueueGoesByTheOwnersSettings() async throws {
        try await allow()
        let url = fixture.root.appendingPathComponent(SettingsFile.name)
        let own = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        fixture.clock.advance(by: 60)
        try Data((own + "runs.memory_share = 75\n").utf8).write(to: url)
        await cycle()
        _ = try await stand("@epic", connected(700))
        let host = ProcessInfo.processInfo
        let share = LoadShare.of(
            ncpu: host.processorCount, memsize: host.physicalMemory, places: 1, memoryPercent: 75)
        for name in ["@main", "@epic"] {
            let desk = await running.daemon.loadDeskWiring.hall?.desk(.project(root: key, name: name))
            let has = await desk?.share
            XCTAssertEqual(has, share, name)
        }
    }

    /// `epic` on its way into `main`: it is seen in `main`'s queue, and has a
    /// section of its own once somebody lands into it.
    func testABranchBeingLandedIsShownWhereItGoes() async throws {
        try await allow()
        _ = try await stand("@epic", connected(700), onward: "@main")
        await cycle()
        try await shown(["@main"])
        XCTAssertEqual(Set(store.branches(of: key)), ["main", "epic"], "it is there all the same")
        _ = try await stand("@epic", connected(4_344))
        let epic = try await shown(["@epic", "@main"])[0]
        XCTAssertEqual(epic.desk.waiting.count, 1)
    }

    // MARK: - What sessions are told

    func testASessionReadsHowToLandAndWhoDoes() async throws {
        try await allow()
        _ = try await stand("@epic", connected(4_344))
        let read = try await describe(4_142)
        guard case let .object(landing)? = read.payload["landing"], case let .array(rows)? = read.payload["queues"]
        else { return XCTFail("\(read.payload)") }
        XCTAssertEqual(landing["into"], .string("main"))
        XCTAssertEqual(landing["check"], .string("make"))
        XCTAssertEqual(landing["run"], .string(QueueWords.landCommand))
        XCTAssertNotNil(landing["allowed"])
        let names = rows.map { row -> JSONValue? in if case let .object(fields) = row { fields["name"] } else { nil } }
        XCTAssertEqual(names, [.string("@epic"), .string("@main")])

        let caller = try await running.daemon.handle(.describeCaller, context: caller(4_142))
        XCTAssertEqual(caller.payload["queues"], .string(QueueWords.landing(into: "main")))
    }

    func testTheWordsKeepTheirMeasure() {
        for language in AppLanguage.Resolved.allCases {
            for branch in ["main", String(repeating: "b", count: 200)] {
                let words = QueueWords.landing(into: branch, in: language)
                XCTAssertLessThanOrEqual(words.count, QueueWords.maximumLanding, words)
                XCTAssertTrue(words.contains(QueueWords.landCommand), words)
            }
            XCTAssertTrue(QueueWords.landing(into: "main", in: language).contains("main)"))
        }
    }

    func testARequestSaysThatItsCommandWaitsForTheOwner() throws {
        var payload: [String: JSONValue] = [
            "project": .string("/p"), "queue": .string("show"), "label": .string("show"),
            "command": .array([.string("true")]), "cwd": .string("/p"), "waits_owner": .bool(true),
        ]
        XCTAssertEqual(
            try HelperRouteRequest.decode(kind: .takeQueuePlace, payload: payload),
            .takeQueuePlace(QueuePlaceRequest(
                project: "/p", queue: "show", label: "show", command: ["true"], cwd: "/p", waitsOwner: true)))
        payload["waits_owner"] = .string("yes")
        XCTAssertThrowsError(try HelperRouteRequest.decode(kind: .takeQueuePlace, payload: payload))
    }

    func testARequestOfABranchIsRead() throws {
        var payload: [String: JSONValue] = [
            "project": .string("/p"), "queue": .string("@fix/a=b"), "label": .string("→ main"),
            "command": .array([.string("true")]), "cwd": .string("/p"), "onward": .string("@main"),
        ]
        XCTAssertEqual(
            try HelperRouteRequest.decode(kind: .takeQueuePlace, payload: payload),
            .takeQueuePlace(QueuePlaceRequest(
                project: "/p", queue: "@fix/a=b", label: "→ main", command: ["true"], cwd: "/p", onward: "@main")))
        for bad in ["@", "@a b", "@../x", "Main"] {
            payload["onward"] = .string(bad)
            XCTAssertThrowsError(try HelperRouteRequest.decode(kind: .takeQueuePlace, payload: payload), bad)
        }
    }

    // MARK: - Parts

    @discardableResult
    private func landing(
        into: String? = "main", by: String? = "rebase", check: String? = "make", quote: String? = nil
    ) async throws -> HelperRouteResponse {
        try await running.daemon.handle(
            .setLanding(LandingChangeRequest(into: into, by: by, check: check, quote: quote)), context: caller(4_142))
    }

    private func end() async throws -> HelperRouteResponse {
        try await running.daemon.handle(.setLanding(LandingChangeRequest(remove: true)), context: caller(4_142))
    }

    /// Into `main`, by rebase, checked with `make`, by the owner's press.
    private func allow() async throws {
        try await refused("queue_owner_word") { try await self.landing() }
        _ = try await press(.answerQueueProposal(id: try await proposedOne().id, allow: true))
    }

    private func press(_ request: HelperRouteRequest) async throws -> HelperRouteResponse {
        try await running.daemon.handle(request, context: caller(7_171))
    }

    private func stand(
        _ queue: String, _ context: RequestContext, onward: String? = nil
    ) async throws -> HelperRouteResponse {
        try await running.daemon.handle(
            .takeQueuePlace(QueuePlaceRequest(
                project: key, queue: queue, label: "land", command: ["true"], cwd: project, onward: onward)),
            context: context)
    }

    private func cycle() async {
        fixture.clock.advance(by: 2)
        await running.daemon.runSamplingCycle()
    }

    private func again() async throws {
        await running.runtime.shutdown()
        running = try await fixture.start()
    }

    private func proposals() async -> [QueueProposalShown] {
        await running.daemon.shared.snapshot()?.queueProposals ?? []
    }

    private func proposedOne(line: UInt = #line) async throws -> QueueProposalShown {
        let all = await proposals()
        XCTAssertEqual(all.count, 1, line: line)
        return try XCTUnwrap(all.first, line: line)
    }

    /// The snapshot once it shows these queues, and them as `are` says: the
    /// one before a change may have the same names.
    @discardableResult
    private func shown(
        _ names: [String], line: UInt = #line, are: ([ProjectQueueState]) -> Bool = { _ in true }
    ) async throws -> [ProjectQueueState] {
        for _ in 0..<300 {
            if let all = await running.daemon.shared.snapshot()?.queues, all.map(\.name) == names, are(all) { return all }
            try await Task.sleep(for: .milliseconds(10))
        }
        let last = await running.daemon.shared.snapshot()?.queues
        XCTFail("not \(names): \(String(describing: last))", line: line)
        throw XCTSkip("no such queues")
    }
}
