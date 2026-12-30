import Foundation
import XCTest

@testable import SaqlumeCore

/// The Queues tab's side of the helper (task 544): what the snapshot shows of
/// the projects' queues, and what the owner's presses do.
final class QueuePressTests: QueueDaemonCase {
    // MARK: - The snapshot

    func testTheSnapshotShowsTheQueuesAndWhoStandsInThem() async throws {
        let before = await queues()
        XCTAssertEqual(before, [], "none yet is not a helper that shows none")
        try await make()
        let made = try await shownOne()
        XCTAssertEqual([made.project, made.name, made.purpose], [key, "landing", "Merges, one at a time"])
        XCTAssertEqual(made.places, 1)
        XCTAssertEqual(made.allowed.words, "заводи landing")
        XCTAssertEqual(made.allowed.sessionName, "lead")
        XCTAssertEqual(made.desk.holders, [])

        let holder = connected(700)
        _ = try await take(holder)
        _ = try await take(connected(4_344))
        try await eventually { $0.desk.holders.count == 1 && $0.desk.waiting.map(\.sessionName) == ["second"] }
        await running.daemon.connectionClosed(try XCTUnwrap(holder.connection))
        try await eventually { $0.desk.holders.map(\.sessionName) == ["second"] && $0.desk.waiting.isEmpty }
    }

    /// An empty queue changes nothing by itself: the helper shows it before
    /// anything does.
    func testAHelperStartedAgainShowsAQueueNobodyStandsIn() async throws {
        try await make()
        _ = try await press(.setLoadHold(held: true, queue: queueKey))
        await running.runtime.shutdown()
        running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let shown = try await shownOne()
        XCTAssertEqual(shown.name, "landing")
        XCTAssertTrue(shown.desk.held)
    }

    func testWhatIsAsItWasIsNotShownAgain() async throws {
        try await make()
        let told = Told()
        let hall = QueueHall(
            store: store, placesRoot: fixture.root.appendingPathComponent("other-places").path,
            runs: LoadDesk(
                files: DirectoryLoadPlaceFiles(directory: fixture.root.appendingPathComponent("other-runs").path),
                stateDirectory: fixture.root.appendingPathComponent("other-state")),
            clock: { Date(timeIntervalSince1970: 2_000_000_000) }, describe: QueueFile.bare)
        await hall.watch({ _ in }, runs: { _ in }, show: { await told.hear($0) })
        for _ in 0..<3 { await hall.cycle() }
        try await hall.desk(queueKey)?.setHeld(true)
        for _ in 0..<200 where await told.all.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        for _ in 0..<3 { await hall.cycle() }
        try await Task.sleep(for: .milliseconds(100))
        let all = await told.all
        XCTAssertEqual(all.map { $0.map(\.desk.held) }, [[false], [true]])
    }

    private actor Told {
        private(set) var all: [[ProjectQueueState]] = []
        func hear(_ queues: [ProjectQueueState]) { all.append(queues) }
    }

    // MARK: - The desk

    func testAPressOnAQueueLeavesTheRunsAlone() async throws {
        try await make()
        let held = try await press(.setLoadHold(held: true, queue: queueKey))
        XCTAssertEqual(held.payload["changed"], .bool(true))
        try await eventually { $0.desk.held }
        let runs = await running.daemon.loadDeskWiring.desk?.state().held
        XCTAssertEqual(runs, false)
        _ = try await take(connected(700))
        try await eventually { $0.desk.holders.isEmpty && $0.desk.waiting.count == 1 }
        let read = try await describe(4_142)
        guard case let .array(rows)? = read.payload["queues"], case let .object(row)? = rows.first
        else { return XCTFail("\(read.payload)") }
        XCTAssertEqual(row["held_by_owner"], .bool(true))

        _ = try await take(connected(4_344))
        try await eventually { $0.desk.waiting.count == 2 }
        let tokens = try await shownOne().desk.waiting.map(\.token)
        _ = try await press(.setLoadOrder(tokens: tokens.reversed(), queue: queueKey))
        try await eventually { $0.desk.waiting.map(\.token) == tokens.reversed() }

        _ = try await press(.setLoadHold(held: false, queue: queueKey))
        try await eventually { $0.desk.holders.map(\.token) == [tokens[1]] }
        try await refused("unknown_load_run") { try await self.press(.stopLoadRun(token: tokens[1])) }
        _ = try await press(.stopLoadRun(token: tokens[1], queue: queueKey))
        try await eventually { $0.desk.holders.map(\.stopping) == [true] }
        try await refused("queue_unknown") {
            try await self.press(.setLoadHold(held: true, queue: .project(root: self.key, name: "stand")))
        }
    }

    /// A project may name its queue `runs`: it is a queue of the project's, and
    /// the machine's knows nothing of it, held, removed or not.
    func testAProjectsQueueNamedRunsIsNotTheMachines() async throws {
        try await hear("заводи runs")
        _ = try await set("runs", quote: "заводи runs")
        let own = QueueKey.project(root: key, name: "runs")
        _ = try await press(.setLoadHold(held: true, queue: own))
        let desk = await running.daemon.loadDeskWiring.desk
        var machine = await desk?.state().held
        XCTAssertEqual(machine, false)
        _ = try await press(.setLoadHold(held: false, queue: own))
        _ = try await press(.setLoadHold(held: true))
        let ofProject = await running.daemon.loadDeskWiring.hall?.desk(own)?.state().held
        XCTAssertEqual(ofProject, false)
        _ = try await press(.removeQueue(project: key, name: "runs"))
        machine = await desk?.state().held
        XCTAssertEqual(machine, true)
        let still = await running.daemon.loadDeskWiring.hall?.desk(.runs)
        XCTAssertTrue(still === desk)
    }

    func testOnlyTheWindowPresses() async throws {
        try await make()
        try await refused("queue_owner_word") { try await self.set("stand") }
        let id = try await proposedOne().id
        for pid in [Int32(4_142), 700] {
            for request in [
                HelperRouteRequest.setLoadHold(held: true, queue: queueKey),
                .setLoadOrder(tokens: [], queue: queueKey), .stopLoadRun(token: "t", queue: queueKey),
                .removeQueue(project: key, name: "landing"), .answerQueueProposal(id: id, allow: true),
            ] {
                do {
                    _ = try await running.daemon.handle(request, context: caller(pid))
                    XCTFail("\(request) by \(pid)")
                } catch is any HelperRouteFailure {}
            }
        }
        XCTAssertEqual(store.all().map(\.name), ["landing"])
    }

    func testTheOwnerRemovesAnEmptyQueue() async throws {
        try await make()
        let holder = connected(700)
        _ = try await take(holder)
        try await refused("queue_busy") { try await self.press(.removeQueue(project: self.key, name: "landing")) }
        await running.daemon.connectionClosed(try XCTUnwrap(holder.connection))
        _ = try await press(.removeQueue(project: key, name: "landing"))
        XCTAssertEqual(store.all(), [])
        try await queues(0)
        try await refused("queue_unknown") { try await self.press(.removeQueue(project: self.key, name: "landing")) }
    }

    // MARK: - What the project's file asks (task 616)

    private func say(_ places: Int?, of name: String = "landing", in other: String? = nil) throws {
        try QueueFile.make(
            .queue(name: name, places.flatMap { QueueFile.Queue(name: name, places: $0, purpose: "as in the file") }),
            in: other ?? key)
    }

    /// A session asks of the queues: the helper knows the project from then on.
    private func known() async throws {
        _ = try await running.daemon.handle(.describeQueues, context: caller(4_142))
    }

    /// What is asked once the look of a cycle has read the files.
    private func asked(_ count: Int, line: UInt = #line) async throws -> [QueueProposalShown] {
        for _ in 0..<300 {
            await running.daemon.runSamplingCycle()
            let all = await proposals()
            if all.count == count { return all }
            try await Task.sleep(for: .milliseconds(10))
        }
        let last = await proposals()
        XCTFail("not \(count): \(last)", line: line)
        return []
    }

    /// The file is changed by nobody's session: the owner is asked, a press
    /// allows what they saw and nothing else, and the file is left alone.
    func testAChangeOfTheFileIsPutToTheOwner() async throws {
        try await make()
        try say(4)
        let first = try await XCTUnwrapLast(asked(1))
        XCTAssertEqual([first.fromFile, first.foreign], [true, nil])
        XCTAssertEqual(first.kind, .change)
        XCTAssertEqual([first.places, first.placesWas], [4, 1])
        XCTAssertEqual([first.session, first.sessionName], [nil, nil])
        XCTAssertEqual(store.all(), [], "it waits for the owner")

        // Changed again before the press: that one is not on the table.
        try say(5)
        try await refused("queue_proposal_gone") { try await self.answer(first, true) }
        let second = try await XCTUnwrapLast(asked(1))
        XCTAssertEqual(second.places, 5)
        XCTAssertNotEqual(second.id, first.id)
        let before = FileManager.default.contents(atPath: QueueFile.path(of: key))
        _ = try await answer(second, true)
        XCTAssertEqual(store.all().map(\.places), [5])
        XCTAssertEqual(store.all().first?.allowed.pressed, true)
        XCTAssertEqual(FileManager.default.contents(atPath: QueueFile.path(of: key)), before)
        let none = await proposals()
        XCTAssertEqual(none, [])
    }

    func testAnAskOfTheFileGoesWithWhatItSays() async throws {
        try await make()
        let allowed = try XCTUnwrap(store.all().first)
        try say(4)
        _ = try await asked(1)
        // Back to what is allowed, and then gone from the file.
        try QueueFile.make(.queue(name: "landing", QueueFile.Queue(name: "landing", places: 1, purpose: allowed.purpose)), in: key)
        _ = try await asked(0)
        XCTAssertEqual(store.all(), [allowed])
        try say(2, of: "stand")
        let made = try await XCTUnwrapLast(asked(1))
        XCTAssertEqual(made.kind, .make)
        try say(nil, of: "stand")
        _ = try await asked(0)
    }

    /// Declined, the same is not asked again, by a new helper either; another
    /// thing is.
    func testADeclinedFileIsAskedOfAgainOnlyWhenItSaysAnotherThing() async throws {
        try say(2)
        try await known()
        _ = try await answer(try await XCTUnwrapLast(asked(1)), false)
        _ = try await asked(0)
        try await startAgain()
        try await known()
        _ = try await asked(0)
        XCTAssertEqual(store.all(), [])
        try say(3)
        let other = try await XCTUnwrapLast(asked(1))
        _ = try await answer(other, true)
        XCTAssertEqual(store.all().map(\.places), [3])
        XCTAssertEqual(store.declined(in: key), [:])
    }

    /// A session asks for what the file says already: the owner sees one ask,
    /// the session's, and what they decline is declined of the file too.
    func testASessionsAskStandsInPlaceOfTheFiles() async throws {
        try QueueFile.make(
            .queue(name: "landing", QueueFile.Queue(name: "landing", places: 1, purpose: "Merges, one at a time")), in: key)
        try await known()
        _ = try await asked(1)
        try await refused("queue_owner_word") { try await self.set("landing") }
        let one = try await XCTUnwrapLast(asked(1))
        XCTAssertNil(one.fromFile)
        XCTAssertEqual(one.sessionName, "lead")
        _ = try await answer(one, false)
        _ = try await asked(0)
    }

    func testTheLandingsOfTheFileAreAskedOfToo() async throws {
        let shape = LandingShape(into: "main", by: .rebase, check: "make test")
        try QueueFile.make(.landing(shape), in: key)
        try await known()
        let one = try await XCTUnwrapLast(asked(1))
        XCTAssertEqual(one.landing, shape)
        XCTAssertNil(one.places)
        _ = try await answer(one, true)
        guard case let .rule(rule) = store.landing(of: key) else { return XCTFail("not allowed") }
        XCTAssertEqual(rule.shape, shape)
    }

    // MARK: - Proposals

    func testAPressAllowsWhatASessionAsked() async throws {
        try await own("lead")
        // In a turn, so that the answer comes as a note.
        fixture.clock.advance(by: 5)
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "PreToolUse", sessionID: Self.first, cwdBasename: "app",
            timestamp: fixture.clock.now())), context: .inProcess)
        await running.daemon.runSamplingCycle()
        try await refused("queue_owner_word") { try await self.set("landing", places: 2) }
        var asked = try await proposedOne()
        XCTAssertEqual(asked.kind, .make)
        XCTAssertEqual([asked.name, asked.purpose, asked.sessionName], ["landing", "Merges, one at a time", "lead"])
        XCTAssertEqual([asked.places, asked.placesWas], [2, nil])
        XCTAssertNil(asked.foreign)
        // The same again is the same ask.
        try await refused("queue_owner_word") { try await self.set("landing", places: 2) }
        let again = try await proposedOne()
        XCTAssertEqual(again, asked)

        _ = try await answer(asked, true)
        let queue = try XCTUnwrap(store.all().first)
        XCTAssertEqual([queue.allowed.words, queue.allowed.session], ["", "lead"])
        XCTAssertEqual(queue.allowed.pressed, true)
        let told = await note()
        XCTAssertTrue(told?.contains("the owner allowed it: queue landing is made, 2 places.") == true, told ?? "nil")
        let none = await proposals()
        XCTAssertEqual(none, [])
        let shown = try await shownOne()
        XCTAssertNil(shown.allowed.words)

        try await refused("queue_owner_word") { try await self.set("landing", places: 1) }
        asked = try await proposedOne()
        XCTAssertEqual(asked.kind, .change)
        XCTAssertEqual([asked.places, asked.placesWas], [1, 2])
        _ = try await answer(asked, true)
        XCTAssertEqual(store.all().map(\.places), [1])

        try await refused("queue_owner_word") { try await self.remove("landing", quote: "нет таких слов") }
        asked = try await proposedOne()
        XCTAssertEqual(asked.kind, .remove)
        XCTAssertEqual(asked.placesWas, 1)
        XCTAssertEqual(asked.purposeWas, "Merges, one at a time")
        _ = try await answer(asked, true)
        XCTAssertEqual(store.all(), [])
    }

    /// Two sessions speak of one queue: the owner allows one, and the other's
    /// words are of a queue that is no more (the design of task 544, round 1,
    /// finding 2).
    func testAPressDoesNotUndoWhatTheOwnerAllowedSince() async throws {
        try await make()
        try await refused("queue_owner_word") { try await self.remove("landing", quote: "нет таких слов") }
        let removal = try await proposedOne()
        try await refused("queue_owner_word") { try await self.set("landing", places: 3, by: 4_344) }
        let change = try await XCTUnwrapLast(proposals())
        _ = try await answer(change, true)
        try await refused("queue_proposal_gone") { try await self.answer(removal, true) }
        XCTAssertEqual(store.all().map(\.places), [3])
        let told = await note()
        XCTAssertTrue(told?.contains("has changed since you proposed") == true, told ?? "nil")
    }

    func testAnAskOfABusyQueueWaitsOn() async throws {
        try await make()
        let holder = connected(700)
        _ = try await take(holder)
        try await refused("queue_owner_word") { try await self.set("landing", places: 2) }
        let asked = try await proposedOne()
        try await refused("queue_busy") { try await self.answer(asked, true) }
        let still = try await proposedOne()
        XCTAssertEqual(still, asked)
        await running.daemon.connectionClosed(try XCTUnwrap(holder.connection))
        _ = try await answer(asked, true)
        XCTAssertEqual(store.all().map(\.places), [2])
    }

    func testADeclinedAskIsNotRepeatedTillTheOwnerWrites() async throws {
        try await hear("landing бы нам завести когда-нибудь")
        try await refused("queue_owner_word") { try await self.set("landing") }
        fixture.clock.advance(by: 5)
        _ = try await answer(try await proposedOne(), false)
        let told = await note()
        XCTAssertTrue(told?.contains("the owner declined") == true, told ?? "nil")
        let none = await proposals()
        XCTAssertEqual(none, [])
        try await refused("queue_declined") { try await self.set("landing") }
        // What the owner said before they declined allows nothing.
        try await refused("queue_declined") { try await self.set("landing", quote: "landing бы нам завести") }
        // Another shape is another ask, and does not bring the first back.
        try await refused("queue_owner_word") { try await self.set("landing", places: 2, quote: "landing бы нам") }
        XCTAssertEqual(store.all(), [])
        try await refused("queue_declined") { try await self.set("landing") }

        try await hear("ладно, заводи")
        try await refused("queue_owner_word") { try await self.set("landing") }
        try await hear("да")
        _ = try await set("landing", quote: "да")
        XCTAssertEqual(store.all().map(\.name), ["landing"])
    }

    /// The window types into no session that is not the owner's: it is told to
    /// ask for words, and the press is left for its next call.
    func testASessionTheWindowCannotWakeIsToldSo() async throws {
        do {
            _ = try await set("landing")
        } catch let refusal as any HelperRouteFailure {
            XCTAssertTrue(refusal.routeFailureMessage.contains("does not wake this session"), refusal.routeFailureMessage)
        }
        let asked = try await proposedOne()
        XCTAssertEqual(asked.foreign, true)
        let window = try await FixtureWindow.open(on: running.daemon, answering: [:])
        _ = try await answer(asked, true)
        await running.daemon.runSamplingCycle()
        await said()
        let calls = await window.calls
        XCTAssertEqual(calls.map(\.name), [])
        await window.close()
        let told = await note()
        XCTAssertNotNil(told)
        await running.daemon.runSamplingCycle()
        let left = await running.daemon.ownerAnswers
        XCTAssertEqual(left, [])
        // Its call again finds the queue there.
        let again = try await set("landing")
        XCTAssertEqual(again.payload["changed"], .bool(false))
    }

    func testAnOwnSessionIsToldThePressComesByItself() async throws {
        try await own("lead")
        do {
            _ = try await set("landing")
        } catch let refusal as any HelperRouteFailure {
            XCTAssertTrue(refusal.routeFailureMessage.contains("comes to you by itself"), refusal.routeFailureMessage)
        }
        XCTAssertNil(SaqlumeTools.advice(for: "queue_owner_word"), "the refusal says what to do itself")
    }

    func testAnAskGoesWithItsSession() async throws {
        try await refused("queue_owner_word") { try await self.set("landing", by: 4_344) }
        let asked = await proposals()
        XCTAssertEqual(asked.map(\.sessionName), ["second"])
        fixture.processProvider.list(machine().filter { $0.identity.pid != 4_343 && $0.identity.pid != 4_344 })
        for _ in 0..<8 {
            fixture.clock.advance(by: 30)
            await running.daemon.runSamplingCycle()
        }
        let left = await proposals()
        XCTAssertEqual(left, [])
    }

    /// The console started the session anew: the same conversation in another
    /// process, with a cycle between that saw neither.
    func testAnAskGoesOnWithItsConversationInAnotherProcess() async throws {
        try await refused("queue_owner_word") { try await self.set("landing") }
        let asked = try await proposedOne()
        try await hear("да, заводи")
        try await moveFirst(to: 5_151, 5_152)
        let left = try await proposedOne()
        XCTAssertEqual([left.id, left.sessionName], [asked.id, "lead"])
        XCTAssertNotEqual(left.session, asked.session, "the row of the new process")
        // The words were said after the ask, whichever process heard them.
        _ = try await set("landing", quote: "да, заводи", by: 5_152)
        XCTAssertEqual(store.all().map(\.name), ["landing"])
        let none = await proposals()
        XCTAssertEqual(none, [])
    }

    func testWhatWasDeclinedStaysSoInAnotherProcess() async throws {
        try await refused("queue_owner_word") { try await self.set("landing") }
        _ = try await answer(try await proposedOne(), false)
        try await moveFirst(to: 5_151, 5_152)
        try await refused("queue_declined") { try await self.set("landing", by: 5_152) }
    }

    /// `/clear` gave the conversation another id, and that id is what the new
    /// process has.
    func testAnAskGoesOnAfterAClearAndAnotherProcess() async throws {
        try await refused("queue_owner_word") { try await self.set("landing") }
        let asked = try await proposedOne()
        let cleared = AgentSessionMetadata(
            name: "lead", reportedState: nil, sessionID: "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a77")
        fixture.sessionMetadataNow.set(cleared, pid: 4_141)
        for _ in 0..<2 {
            fixture.clock.advance(by: 5)
            await running.daemon.runSamplingCycle()
        }
        try await moveFirst(to: 5_151, 5_152, as: cleared)
        let left = try await proposedOne()
        XCTAssertEqual(left.id, asked.id)
    }

    /// The first session's process goes, and a cycle later the same
    /// conversation is in `pid`, with a tool of its in `tool`.
    private func moveFirst(
        to pid: Int32, _ tool: Int32, as session: AgentSessionMetadata? = nil
    ) async throws {
        let rest = machine().filter { $0.identity.pid != 4_141 && $0.identity.pid != 4_142 }
        fixture.processProvider.list(rest)
        fixture.clock.advance(by: 5)
        await running.daemon.runSamplingCycle()
        fixture.sessionMetadataNow.set(try XCTUnwrap(session ?? fixture.sessionMetadataByPID[4_141]), pid: pid)
        let claude = try XCTUnwrap(machine().first?.resolvedExecutablePath)
        fixture.processProvider.list(rest + [
            Self.process(pid, 1, claude, project), Self.process(tool, pid, "/bin/python3", project),
        ])
        for _ in 0..<2 {
            fixture.clock.advance(by: 5)
            await running.daemon.runSamplingCycle()
        }
    }

    // MARK: - Asks across helpers

    /// `meanwhile` runs with no helper there.
    private func startAgain(_ meanwhile: () throws -> Void = {}) async throws {
        await running.runtime.shutdown()
        try meanwhile()
        fixture.clock.advance(by: 5)
        running = try await fixture.start()
        await running.daemon.runSamplingCycle()
    }

    /// A session told that its ask stands waits for the press.
    func testAnAskOutlivesItsHelper() async throws {
        try await refused("queue_owner_word") { try await self.set("landing") }
        try await refused("queue_owner_word") { try await self.set("stand") }
        let asked = await proposals()
        XCTAssertEqual(asked.map(\.name), ["landing", "stand"])
        try await startAgain()
        let left = await proposals()
        XCTAssertEqual(left, asked)
        _ = try await answer(asked[0], true)
        try await hear("да")
        _ = try await set("stand", quote: "да")
        XCTAssertEqual(Set(store.all().map(\.name)), ["landing", "stand"])
        try await startAgain()
        let none = await proposals()
        XCTAssertEqual(none, [])
    }

    func testWhatWasDeclinedStaysSo() async throws {
        try await refused("queue_owner_word") { try await self.set("landing") }
        _ = try await answer(try await proposedOne(), false)
        try await startAgain()
        try await refused("queue_declined") { try await self.set("landing") }
        let none = await proposals()
        XCTAssertEqual(none, [])
    }

    func testAnAskOfNobodyOrOfAnotherQueueIsNotKept() async throws {
        try await refused("queue_owner_word") { try await self.set("landing") }
        try await refused("queue_owner_word") { try await self.set("stand", by: 4_344) }
        try await startAgain {
            fixture.processProvider.list(machine().filter { $0.identity.pid != 4_343 && $0.identity.pid != 4_344 })
            try store.write(XCTUnwrap(QueueDescription(
                project: key, name: "landing", places: 2, purpose: "made since",
                allowed: .init(words: "yes", at: fixture.clock.now(), session: nil))))
        }
        for _ in 0..<8 {
            fixture.clock.advance(by: 30)
            await running.daemon.runSamplingCycle()
        }
        let left = await proposals()
        XCTAssertEqual(left, [])
    }

    func testAFileOfAsksThatDoesNotReadIsNone() async throws {
        try await refused("queue_owner_word") { try await self.set("landing") }
        try await startAgain {
            try Data("{".utf8).write(to: fixture.root.appendingPathComponent(QueueAsksFile.name))
        }
        let none = await proposals()
        XCTAssertEqual(none, [])
        try await refused("queue_owner_word") { try await self.set("landing") }
        try await startAgain()
        _ = try await proposedOne()
    }

    func testTheFileKeepsTheTimesWholeAndNobodysAskOut() throws {
        let now = Date(timeIntervalSinceReferenceDate: 820_000_000.123_456)
        var asks = QueueAsks()
        for (row, name) in [("r", "landing"), (nil, "stand")] {
            asks.propose(
                QueueProposal(project: "/p", name: name, shape: .init(places: 1, purpose: "x")), was: nil,
                by: QueueAsk.Session(
                    row: row, name: "lead", holder: "claude \(name)", process: Self.identity(4_141), own: true), at: now)
        }
        let file = QueueAsksFile(folder: fixture.root)
        try file.write(asks.kept)
        XCTAssertEqual(try file.read().all, [asks.all[0]])
    }

    // MARK: - Parts

    private var queueKey: QueueKey { .project(root: key, name: "landing") }

    private func make() async throws {
        try await hear("заводи landing")
        _ = try await set("landing", quote: "заводи landing")
    }

    @discardableResult
    private func press(_ request: HelperRouteRequest) async throws -> HelperRouteResponse {
        try await running.daemon.handle(request, context: caller(7_171))
    }

    @discardableResult
    private func answer(_ asked: QueueProposalShown, _ allow: Bool) async throws -> HelperRouteResponse {
        try await press(.answerQueueProposal(id: asked.id, allow: allow))
    }

    private func queues() async -> [ProjectQueueState]? { await running.daemon.shared.snapshot()?.queues }
    private func proposals() async -> [QueueProposalShown] {
        await running.daemon.shared.snapshot()?.queueProposals ?? []
    }

    /// The snapshot once it shows so many: a telling under way takes the next
    /// change with it, a moment after the route has answered.
    @discardableResult
    private func queues(_ count: Int, line: UInt = #line) async throws -> [ProjectQueueState] {
        for _ in 0..<300 {
            if let all = await queues(), all.count == count { return all }
            try await Task.sleep(for: .milliseconds(10))
        }
        let last = await queues()
        XCTFail("not \(count): \(String(describing: last))", line: line)
        return []
    }

    private func shownOne(line: UInt = #line) async throws -> ProjectQueueState {
        let all = try await queues(1, line: line)
        return try XCTUnwrap(all.first, line: line)
    }

    private func proposedOne(line: UInt = #line) async throws -> QueueProposalShown {
        let all = await proposals()
        XCTAssertEqual(all.count, 1, line: line)
        return try XCTUnwrap(all.first, line: line)
    }

    private func XCTUnwrapLast(_ all: [QueueProposalShown]) async throws -> QueueProposalShown {
        try XCTUnwrap(all.last)
    }

    /// The desk's change reaches the snapshot by a stream of its own.
    private func eventually(line: UInt = #line, _ holds: (ProjectQueueState) -> Bool) async throws {
        for _ in 0..<300 {
            if let one = await queues()?.first, holds(one) { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        let last = await queues()
        XCTFail("\(String(describing: last))", line: line)
    }
}
