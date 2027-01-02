import Foundation
import XCTest

@testable import SaqlumeCore

/// `set_queue` and `describe_queues` (task 543): a queue is made, changed and
/// removed on the owner's words alone, and only empty.
final class SetQueueTests: QueueDaemonCase {
    // MARK: - Words

    func testTheQueueIsNamedOnlyAsAWordOfItsOwn() {
        for text in ["landing", "Заводи Landing.", "очередь «landing»", "landing-очередь, одно место", "landing-2, landing"] {
            XCTAssertTrue(QueuePermission.names("landing", in: text), text)
        }
        for text in ["landing-2", "landings", "scripts/landing", "landing.sh", "my-landing", "_landing", "заводи", ""] {
            XCTAssertFalse(QueuePermission.names("landing", in: text), text)
        }
    }

    func testWithNoWordsNothingIsMadeAndTheAnswerToTheProposalMakesIt() async throws {
        try await hear("да, заводи")
        try await refused("queue_owner_word") { try await self.set("landing") }
        // Said before it was proposed: of something else.
        try await refused("queue_owner_word") { try await self.set("landing", quote: "да, заводи") }
        XCTAssertEqual(store.all(), [])

        try await hear("да,\nно побыстрее")
        try await refused("queue_owner_word") { try await self.set("landing", quote: "да, конечно") }
        let made = try await set("landing", quote: "да")
        XCTAssertEqual(made.payload["changed"], .bool(true))
        XCTAssertEqual(made.payload["run"], .string(QueueWords.command("landing")))
        let queue = try XCTUnwrap(store.queues(of: key).first)
        XCTAssertEqual(queue.places, 1)
        XCTAssertEqual(queue.allowed.words, "да,\nно побыстрее", "the message is kept whole")
        XCTAssertEqual(queue.allowed.session, "lead")
    }

    func testAnAnswerToAnotherProposalMakesNothing() async throws {
        try await refused("queue_owner_word") { try await self.set("landing", places: 1) }
        try await hear("да")
        try await refused("queue_owner_word") { try await self.set("landing", places: 3, quote: "да") }
        try await refused("queue_owner_word") { try await self.set("stand", quote: "да") }
        // The first is not on the table any more: the owner saw the last one.
        try await refused("queue_owner_word") { try await self.set("landing", places: 1, quote: "да") }
        XCTAssertEqual(store.all(), [])
    }

    func testWordsThatNameTheQueueNeedNoProposalAndAreOneSessions() async throws {
        try await hear("заводи landing на одно место")
        try await refused("queue_owner_word") { try await self.set("stand", quote: "заводи landing") }
        try await refused("queue_owner_word") {
            try await self.set("landing", quote: "заводи landing", by: 4_344)
        }
        _ = try await set("landing", quote: "заводи landing")
        XCTAssertEqual(store.all().map(\.name), ["landing"])
        // The same again changes nothing and asks for nothing.
        let again = try await set("landing")
        XCTAssertEqual(again.payload["changed"], .bool(false))
    }

    /// A proposal of the session's that the owner quotes is not their word
    /// (task 646).
    func testAQuotedProposalMakesNothing() async throws {
        try await hear("> заводи landing на одно место\n\nзачем?")
        try await refused("queue_owner_word") { try await self.set("landing", quote: "заводи landing") }
        XCTAssertTrue(store.all().isEmpty)
    }

    /// The owner answers in the feed of the task the session holds, or with a
    /// button there.
    func testTheOwnersWordsInTheTrackerCount() async throws {
        let window = RequestContext(callerIdentity: Self.identity(7_171))
        func change(_ fields: [String: JSONValue]) async throws {
            _ = try await running.daemon.handle(
                try HelperRouteRequest.decode(
                    kind: .trackerChange, payload: ["project": .string(project), "change": .object(fields)]),
                context: window)
        }
        try await change(["kind": .string("create")])
        try await change(["kind": .string("add_task"), "title": .string("Fix the login")])
        _ = try await running.daemon.handle(
            try HelperRouteRequest.decode(kind: .takeTask, payload: ["task": .number(1)]), context: caller(4_142))
        try await refused("queue_owner_word") { try await self.set("landing") }
        fixture.clock.advance(by: 5)
        try await change([
            "kind": .string("comment"), "number": .number(1), "text": .string("давай, согласен"), "delivered": .bool(false),
        ])
        _ = try await set("landing", quote: "согласен")
        XCTAssertEqual(store.all().map(\.allowed.words), ["давай, согласен"])
    }

    // MARK: - The project's file

    /// The queue is written into the project's `.saqlume`, in a commit; one
    /// changed there past the owner is told as not allowed, goes by nothing,
    /// and is set back only by the owner's word: the edit may be theirs.
    func testTheProjectSaysTheQueueAndTheOwnerAllowsIt() async throws {
        try await hear("заводи landing")
        _ = try await set("landing", quote: "заводи landing")
        guard case let .contents(said) = QueueFile.read(key) else { return XCTFail("no file") }
        XCTAssertEqual(said.queues.map(\.name), ["landing"])
        XCTAssertEqual(
            String(decoding: TrackerHistory.run(["log", "-1", "--format=%s"], root: SaqlumeFolder.history(key)).output, as: UTF8.self),
            "Set queue landing\n")

        try QueueFile.make(.queue(name: "landing", QueueFile.Queue(name: "landing", places: 9, purpose: "wide")), in: key)
        try QueueFile.make(.queue(name: "stand", QueueFile.Queue(name: "stand", places: 1, purpose: "new")), in: key)
        let read = try await running.daemon.handle(.describeQueues, context: caller(4_142)).payload
        guard case let .array(rows)? = read["queues"] else { return XCTFail("\(read)") }
        let shown = rows.compactMap { row -> [JSONValue?]? in
            guard case let .object(fields) = row else { return nil }
            return [fields["name"], fields["places"], fields["allowed"]]
        }
        XCTAssertEqual(shown, [
            [.string("landing"), .number(9), .bool(false)], [.string("stand"), .number(1), .bool(false)],
        ])

        try await refused("queue_owner_word") { try await self.set("landing") }
        guard case let .contents(left) = QueueFile.read(key) else { return XCTFail("no file") }
        XCTAssertEqual(left.queue("landing")?.places, 9, "the edit stands")
        let shownAsks = await running.daemon.shared.snapshot()?.queueProposals ?? []
        let ask = try XCTUnwrap(shownAsks.first { $0.sessionName != nil })
        XCTAssertEqual([ask.places, ask.placesWas], [1, 9], "the owner sees what goes")
        XCTAssertEqual(ask.purposeWas, "wide")
        try await hear("да, верни landing")
        let back = try await set("landing", quote: "верни landing")
        XCTAssertEqual(back.payload["changed"], .bool(true))
        guard case .queue = store.read(project: key, name: "landing") else { return XCTFail("not back") }
        try await refused("queue_owner_word") { try await self.set("stand") }
    }

    /// The file put back by hand while a session asks for it: nothing is
    /// left to ask.
    func testAnAskToSetTheFileBackGoesWithTheFile() async throws {
        try await hear("заводи landing")
        _ = try await set("landing", quote: "заводи landing")
        guard case let .contents(said) = QueueFile.read(key), let kept = said.queue("landing") else {
            return XCTFail("no file")
        }
        try QueueFile.make(.queue(name: "landing", QueueFile.Queue(name: "landing", places: 9, purpose: "wide")), in: key)
        try await refused("queue_owner_word") { try await self.set("landing") }
        let before = await running.daemon.queueAsks.all.count
        XCTAssertEqual(before, 1)
        try QueueFile.make(.queue(name: "landing", kept), in: key)
        try await cycleLooks()
        let after = await running.daemon.queueAsks.all
        XCTAssertEqual(after, [])
    }

    /// The cycle's look at the projects' files, to its end.
    private func cycleLooks() async throws {
        await running.daemon.queueFileLook?.value
        await running.daemon.noticeQueueFiles()
        await running.daemon.queueFileLook?.value
    }

    /// The owner's own edit after the session asked is newer than the ask:
    /// the press on it writes nothing over, and it goes, an ask to set the
    /// file back and one for another thing alike.
    func testAPressWritesNothingOverALaterEditOfTheFile() async throws {
        try await hear("заводи landing")
        _ = try await set("landing", quote: "заводи landing")
        func edit(_ places: Int) throws {
            try QueueFile.make(
                .queue(name: "landing", QueueFile.Queue(name: "landing", places: places, purpose: "wide")), in: key)
        }
        for (before, asked) in [(9, 1), (8, 3)] {
            try edit(before)
            try await refused("queue_owner_word") { try await self.set("landing", places: asked) }
            let asks = await running.daemon.queueAsks.all
            XCTAssertEqual(asks.count, 1)
            try edit(4)
            let id = try XCTUnwrap(asks.first?.id)
            try await refused("queue_proposal_gone") {
                try await self.running.daemon.handle(
                    .answerQueueProposal(id: id, allow: true),
                    context: RequestContext(callerIdentity: Self.identity(7_171)))
            }
            XCTAssertEqual(store.said(project: key, name: "landing")?.places, 4, "\(asked)")
            let left = await running.daemon.queueAsks.all
            XCTAssertEqual(left, [], "\(asked)")

            // The cycle takes it away as well, with no press.
            try edit(before)
            try await refused("queue_owner_word") { try await self.set("landing", places: asked) }
            try edit(5)
            try await cycleLooks()
            let settled = await running.daemon.queueAsks.all
            XCTAssertEqual(settled, [], "\(asked)")
            let shown = await running.daemon.shared.snapshot()?.queueProposals ?? []
            XCTAssertEqual(shown.map(\.sessionName), [nil], "\(asked): what the file asks alone")
        }

        // Declined, it is kept through the edit: the words before the refusal
        // allow nothing over it.
        try await refused("queue_owner_word") { try await self.set("landing", places: 3) }
        let open = await running.daemon.queueAsks.all
        fixture.clock.advance(by: 5)
        _ = try await running.daemon.handle(
            .answerQueueProposal(id: try XCTUnwrap(open.first?.id), allow: false),
            context: RequestContext(callerIdentity: Self.identity(7_171)))
        try edit(6)
        try await cycleLooks()
        try await refused("queue_declined") { try await self.set("landing", places: 3, quote: "заводи landing") }
        XCTAssertEqual(store.said(project: key, name: "landing")?.places, 6)
    }

    /// Nor do the owner's words: an answer to an ask is of the file as the ask
    /// showed it, and words that name the queue are older than the edit.
    func testWordsWriteNothingOverALaterEditOfTheFile() async throws {
        func edit(_ places: Int) throws {
            try QueueFile.make(
                .queue(name: "landing", QueueFile.Queue(name: "landing", places: places, purpose: "wide")), in: key)
        }
        try await hear("заводи landing")
        _ = try await set("landing", quote: "заводи landing")
        for words in ["да", "да, landing на три места"] {
            try await refused("queue_owner_word") { try await self.set("landing", places: 3) }
            try await hear(words)
            try edit(4)
            try await refused("queue_owner_word") { try await self.set("landing", places: 3, quote: words) }
            XCTAssertEqual(store.said(project: key, name: "landing")?.places, 4, words)
            // Asked of the file as it is now, the same words do.
            try await hear(words)
            _ = try await set("landing", places: 3, quote: words)
            XCTAssertEqual(store.said(project: key, name: "landing")?.places, 3, words)
            _ = try await set("landing", quote: "заводи landing")
        }

        // Never asked, and the owner allowed their own edit with a press.
        try await hear("landing на пять мест")
        try edit(6)
        _ = try await describe(4_142)
        let shown = await running.daemon.shared.snapshot()?.queueProposals ?? []
        _ = try await running.daemon.handle(
            .answerQueueProposal(id: try XCTUnwrap(shown.first?.id), allow: true),
            context: RequestContext(callerIdentity: Self.identity(7_171)))
        try await refused("queue_owner_word") {
            try await self.set("landing", places: 5, quote: "landing на пять мест")
        }
        XCTAssertEqual(store.said(project: key, name: "landing")?.places, 6)
    }

    /// The first queue of a project the window never asked of: its folder is
    /// followed from then on, and the window hears of it by a revision.
    func testAFirstQueueHasTheFolderFollowed() async throws {
        try await hear("заводи landing")
        let before = await running.daemon.trackerState.watches[key] == nil
        XCTAssertTrue(before)
        _ = try await set("landing", quote: "заводи landing")
        let after = await running.daemon.trackerState.watches[key] != nil
        XCTAssertTrue(after)
        var revision = 0
        for _ in 0..<300 where revision == 0 {
            revision = await running.daemon.trackerState.revisions[key] ?? 0
            if revision == 0 { try await Task.sleep(for: .milliseconds(10)) }
        }
        XCTAssertGreaterThan(revision, 0)
    }

    // MARK: - Only an empty one

    func testAQueueSomebodyStandsInIsLeftAsItIs() async throws {
        try await hear("заводи landing, потом landing на два места, потом убери landing")
        let quote = "заводи landing"
        _ = try await set("landing", quote: quote)
        let made = store.all()

        let holder = connected(700)
        let granted = try await take(holder)
        XCTAssertEqual(granted.payload["outcome"], .string("granted"), "it is served at once")
        try await refused("queue_busy") { try await self.set("landing", places: 2, quote: quote) }
        try await refused("queue_busy") { try await self.remove("landing", quote: quote) }
        await running.daemon.connectionClosed(try XCTUnwrap(holder.connection))

        // Taken past the helper, and a command left by a wrapper that is dead.
        let files = QueuePlaceFiles(project: key, name: "landing", root: fixture.root.appendingPathComponent("queue-places").path)
        guard case let .locked(lock) = files.take(1, label: "alone", token: "t") else { return XCTFail("no lock") }
        try await refused("queue_busy") { try await self.remove("landing", quote: quote) }
        lock.runs(try XCTUnwrap(ProcessIdentity.current(getpid())))
        lock.letGo()
        try await refused("queue_busy") { try await self.remove("landing", quote: quote) }
        XCTAssertEqual(store.all(), made)

        guard case .busy = files.lock(1) else { return XCTFail("the command does not hold the place") }
        try FileManager.default.removeItem(atPath: files.path(1))
        _ = try await set("landing", places: 2, quote: quote)
        let one = try await take(connected(700)), two = try await take(connected(4_344))
        XCTAssertEqual([one, two].map { $0.payload["outcome"] }, [.string("granted"), .string("granted")])
    }

    func testARemovedQueueIsNoQueueAndItsPlacesAreFree() async throws {
        try await hear("landing: заводи")
        _ = try await set("landing", quote: "заводи")
        let gone = try await remove("landing", quote: "landing")
        XCTAssertEqual(gone.payload["removed"], .bool(true))
        let answer = try await take(connected(700))
        XCTAssertEqual(answer.payload["outcome"], .string("refused"))
        try await refused("queue_unknown") { try await self.remove("landing", quote: "landing") }
        let files = QueuePlaceFiles(project: key, name: "landing", root: fixture.root.appendingPathComponent("queue-places").path)
        guard case .locked = files.lock(16)
        else { return XCTFail("a place was left locked") }
    }

    func testWhatIsNoQueueIsSaidInWords() async throws {
        try await hear("runs landing")
        try await refused("queue_bad_name") { try await self.set("../landing", quote: "landing") }
        try await refused("queue_bad_places") { try await self.set("landing", places: 17, quote: "landing") }
        try await refused("queue_bad_places") { try await self.set("landing", places: nil, quote: "landing") }
        try await refused("queue_bad_purpose") { try await self.set("landing", purpose: " \n", quote: "landing") }
        // A name of the machine's own queue is a project's like any other.
        _ = try await set("runs", quote: "runs")
        let runs = await running.daemon.loadDeskWiring.desk?.state()
        XCTAssertEqual(runs?.holders, [])
    }

    // MARK: - Reading

    /// The server of MCP is told of the queues as it asks who it serves: a
    /// session of the project, whichever copy, and nobody else.
    func testTheCallerIsToldOfItsProjectsQueues() async throws {
        func told(_ pid: Int32) async throws -> JSONValue? {
            try await running.daemon.handle(.describeCaller, context: caller(pid)).payload["queues"]
        }
        let before = try await told(4_344)
        XCTAssertNil(before)
        try await hear("заводи landing")
        _ = try await set("landing", quote: "заводи landing")
        let after = try await told(4_344)
        XCTAssertEqual(after, QueueWords.paragraph(store.all()).map(JSONValue.string))
        let terminal = try await told(700)
        XCTAssertNil(terminal)
    }

    func testAnotherSessionOfTheProjectSeesWhoStandsWhere() async throws {
        let none = try await describe(4_142)
        XCTAssertEqual(none.payload["queues"], .array([]))
        try await hear("заводи landing")
        _ = try await set("landing", quote: "заводи landing")
        _ = try await take(connected(700))
        _ = try await take(connected(4_344))

        let read = try await describe(4_344)
        guard case let .array(queues)? = read.payload["queues"], case let .object(queue)? = queues.first,
              case let .array(holders)? = queue["holders"], case let .array(waiting)? = queue["waiting"],
              case let .object(waiter)? = waiting.first, case let .object(you)? = queue["you"],
              case let .array(mine)? = you["waiting"], case let .object(allowed)? = queue["allowed"]
        else { return XCTFail("\(read.payload)") }
        XCTAssertEqual(queues.count, 1)
        XCTAssertEqual(queue["name"], .string("landing"))
        XCTAssertEqual(queue["purpose"], .string("Merges, one at a time"))
        XCTAssertEqual(allowed["words"], .string("заводи landing"))
        XCTAssertEqual(holders.count, 1)
        XCTAssertEqual(waiter["session_name"], .string("second"))
        XCTAssertEqual(waiter["yours"], .bool(true))
        XCTAssertEqual(mine.count, 1)
    }
}
