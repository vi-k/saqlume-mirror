import Foundation
import XCTest
@testable import SaqlumeCore

/// The end of a session whose work is over (task 530): who is marked as
/// ending and who is not, what it is told, when its word stands, and what the
/// owner's «Keep it» does (task 583).
final class SessionEndingTests: XCTestCase {
    private typealias Stand = TrackerSleepingHolderTests
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let ending = SessionEnding(
        project: "/p/app", kind: .task, number: 7, title: "Fix the login", outcome: .done, at: now)

    // MARK: - The book

    func testTheEndIsKeptOnDiskForNinetyDays() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ending-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("summaries.json")
        let book = SessionSummaryBook(url: url, now: Self.now)
        try book.set(vendor: .claude, sessionID: "plain", overall: "Чиню панель", now: nil, at: Self.now)
        try book.set(vendor: .claude, sessionID: "AAA", overall: "Чиню панель", now: nil, at: Self.now)
        book.setEnding(Self.ending, vendor: .claude, sessionID: "AAA", at: Self.now)
        _ = try book.offerEnd(vendor: .claude, sessionID: "AAA", at: Self.now)

        let later = SessionSummaryBook(url: url, now: Self.now.addingTimeInterval(89 * 86_400))
        let kept = try XCTUnwrap(later.summary(vendor: .claude, ids: ["aaa"]))
        XCTAssertEqual(kept.ending, Self.ending)
        XCTAssertEqual(kept.readyToEndAt, Self.now)
        XCTAssertEqual(kept.overall, "Чиню панель")
        XCTAssertNil(later.summary(vendor: .claude, ids: ["plain"]), "one not ending goes in three days")
        let past = SessionSummaryBook(url: url, now: Self.now.addingTimeInterval(91 * 86_400))
        XCTAssertNil(past.summary(vendor: .claude, ids: ["aaa"]))
    }

    func testTheOwnersMessageTakesTheEndAway() throws {
        let book = SessionSummaryBook(url: nil, now: Self.now)
        book.setEnding(Self.ending, vendor: .claude, sessionID: "aaa", at: Self.now)
        _ = try book.offerEnd(vendor: .claude, sessionID: "aaa", at: Self.now)
        let summary = book.setAsk(vendor: .claude, sessionID: "aaa", ask: "ещё одно", at: Self.now)
        XCTAssertNil(summary.ending)
        XCTAssertNil(summary.readyToEndAt)
    }

    func testAWordSaidBeforeTheEndIsNotAboutIt() throws {
        let book = SessionSummaryBook(url: nil, now: Self.now)
        let offered = try book.offerEnd(vendor: .claude, sessionID: "aaa", at: Self.now)
        XCTAssertEqual(offered?.ending, .offered(at: Self.now))
        XCTAssertEqual(offered?.readyToEndAt, Self.now)
        let summary = book.setEnding(Self.ending, vendor: .claude, sessionID: "aaa", at: Self.now)
        XCTAssertEqual(summary?.ending, Self.ending)
        XCTAssertNil(summary?.readyToEndAt)
    }

    /// Kept, it offers no end till the owner writes, over a restart and the
    /// words it says meanwhile; the end of an item asks all the same.
    func testAKeptSessionOffersNoEndTillTheOwnerWrites() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("kept-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("summaries.json")
        let first = SessionSummaryBook(url: url, now: Self.now)
        XCTAssertNil(first.keep(vendor: .claude, sessionID: "aaa", at: Self.now), "nothing to keep it from")
        _ = try first.offerEnd(vendor: .claude, sessionID: "aaa", at: Self.now)
        let kept = first.keep(vendor: .claude, sessionID: "aaa", at: Self.now)
        XCTAssertNil(kept?.ending)
        XCTAssertNil(kept?.readyToEndAt)

        let book = SessionSummaryBook(url: url, now: Self.now)
        try book.set(vendor: .claude, sessionID: "aaa", overall: "Чиню", now: nil, at: Self.now)
        book.setAnswer(vendor: .claude, sessionID: "aaa", answer: "Готово.", at: Self.now)
        XCTAssertNil(try book.offerEnd(vendor: .claude, sessionID: "aaa", at: Self.now))
        XCTAssertNil(book.summary(vendor: .claude, ids: ["aaa"])?.readyToEndAt)

        book.setEnding(Self.ending, vendor: .claude, sessionID: "aaa", at: Self.now)
        XCTAssertEqual(try book.offerEnd(vendor: .claude, sessionID: "aaa", at: Self.now)?.ending, Self.ending)
        book.keep(vendor: .claude, sessionID: "aaa", at: Self.now)
        book.setAsk(vendor: .claude, sessionID: "aaa", ask: "ещё одно", at: Self.now)
        XCTAssertNotNil(try book.offerEnd(vendor: .claude, sessionID: "aaa", at: Self.now)?.ending)
    }

    /// A book the helper before task 583 wrote says who was seen.
    func testABookWithTheSeenMarkReads() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("seen-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("summaries.json")
        let book = SessionSummaryBook(url: url, now: Self.now)
        book.setEnding(Self.ending, vendor: .claude, sessionID: "aaa", at: Self.now)
        _ = try book.offerEnd(vendor: .claude, sessionID: "aaa", at: Self.now)
        let text = try String(contentsOf: url, encoding: .utf8)
        let old = text.replacingOccurrences(of: "\"outcome\"", with: "\"seen\":true,\"outcome\"")
        XCTAssertNotEqual(old, text)
        try old.write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(
            SessionSummaryBook(url: url, now: Self.now).summary(vendor: .claude, ids: ["aaa"])?.ending, Self.ending)
    }

    // MARK: - Who is ending

    func testTheLastClosedTaskEndsItsSessionOnce() async throws {
        let (project, fixture, running) = try await Stand.heldByLiveJob()
        defer { Stand.removeProject(project); fixture.remove() }

        try await Stand.owner(project, running, Self.close(1))

        let summary = try await Self.summary(running)
        XCTAssertEqual(
            summary?.ending.map { [$0.kind?.rawValue, $0.number.map(String.init), $0.title, $0.outcome.rawValue] },
            ["task", "1", "Fix the login", "done"])
        XCTAssertNil(summary?.readyToEndAt)
        let heard = await Stand.notice(running, session: Stand.claudeSession)
        let note = try XCTUnwrap(heard)
        XCTAssertEqual(note.components(separatedBy: LiveHelperDaemon.endingText).count, 2, note)
        XCTAssertTrue(note.contains("task 1 \"Fix the login\""), note)
        await running.runtime.shutdown()
    }

    func testADroppedTaskSaysSo() async throws {
        let (project, fixture, running) = try await Stand.heldByLiveJob()
        defer { Stand.removeProject(project); fixture.remove() }
        try await Stand.owner(project, running, Self.close(1, "dropped"))
        let summary = try await Self.summary(running)
        XCTAssertEqual(summary?.ending?.outcome, .dropped)
        await running.runtime.shutdown()
    }

    func testASessionNotTheOwnersIsNotEnding() async throws {
        let (project, fixture, running) = try await Stand.heldByLiveJob(own: false)
        defer { Stand.removeProject(project); fixture.remove() }
        try await Stand.owner(project, running, Self.close(1))
        let summary = try await Self.summary(running)
        XCTAssertNil(summary?.ending)
        let note = await Stand.notice(running, session: Stand.claudeSession)
        XCTAssertFalse(note?.contains(LiveHelperDaemon.endingText) ?? false, note ?? "")
        await running.runtime.shutdown()
    }

    func testOpenWorkKeepsTheSessionAndNewWorkTakesTheEndAway() async throws {
        let (project, fixture, running) = try await Stand.heldByLiveJob()
        defer { Stand.removeProject(project); fixture.remove() }
        for title in ["Fix the logout", "Fix the menu"] {
            try await Stand.owner(
                project, running, ["kind": .string("add_task"), "title": .string(title)], delivered: nil)
        }
        _ = try await running.daemon.handle(
            try Stand.agent(.takeTask, ["task": .number(2)]), context: Stand.sessionCaller)

        try await Stand.owner(project, running, Self.close(1))
        var summary = try await Self.summary(running)
        XCTAssertNil(summary?.ending, "task 2 is open")
        // What it agreed on for after the close is read by nothing later.
        let heard = await Stand.notice(running, session: Stand.claudeSession)
        XCTAssertTrue(heard?.contains("in the feed of task 1 you would do after its close") == true, heard ?? "")

        try await Stand.owner(project, running, Self.close(2))
        summary = try await Self.summary(running)
        XCTAssertEqual(summary?.ending?.number, 2)

        _ = try await running.daemon.handle(
            try Stand.agent(.takeTask, ["task": .number(3)]), context: Stand.sessionCaller)
        summary = try await Self.summary(running)
        XCTAssertNil(summary?.ending, "it took the next one")
        await running.runtime.shutdown()
    }

    func testWorkInAnotherProjectKeepsTheSession() async throws {
        let (project, fixture, running) = try await Stand.heldByLiveJob()
        let other = try Stand.projectPath()
        defer { Stand.removeProject(project); Stand.removeProject(other); fixture.remove() }
        for fields: [String: JSONValue] in [
            ["kind": .string("create")], ["kind": .string("add_task"), "title": .string("Port the fix")],
        ] {
            try await Stand.owner(other, running, fields, delivered: nil)
        }
        let desk = try await Stand.desk(other, running)
        _ = try await desk.apply(.agentStatus(
            number: 1, by: TrackerAgent(holder: "claude \(Stand.claudeSession)", author: "session tracker"),
            status: .working, slug: nil, expecting: nil))

        try await Stand.owner(project, running, Self.close(1))
        var summary = try await Self.summary(running)
        XCTAssertNil(summary?.ending)
        let heard = await Stand.notice(running, session: Stand.claudeSession)
        let note = try XCTUnwrap(heard)
        XCTAssertTrue(note.contains("app task 1 \"Port the fix\""), note)
        XCTAssertTrue(note.contains("in the feed of task 1 you would do after its close"), note)
        XCTAssertFalse(note.contains(LiveHelperDaemon.endingText), note)

        try await Stand.owner(other, running, Self.close(1))
        summary = try await Self.summary(running)
        XCTAssertEqual(summary?.ending?.title, "Port the fix")
        await running.runtime.shutdown()
    }

    func testASleepersEndStandsOnItsGreyRow() async throws {
        let (project, fixture, running) = try await Stand.heldBySleeper()
        defer { Stand.removeProject(project); fixture.remove() }
        try await Stand.owner(project, running, Self.close(1))
        let row = await running.daemon.shared.snapshot()?.unloadedSessions.first
        XCTAssertEqual(row?.ending?.number, 1)
        XCTAssertNil(row?.readyToEndAt)
        await running.runtime.shutdown()
    }

    // MARK: - Ready, and seen

    func testATurnTakesTheWordBackAndAQuietOneGivesItAgain() async throws {
        let (project, fixture, running) = try await Stand.heldByLiveJob()
        defer { Stand.removeProject(project); fixture.remove() }
        try await Stand.owner(project, running, Self.close(1))
        _ = try await running.daemon.handle(.readyToEnd, context: Stand.sessionCaller)
        var summary = try await Self.summary(running)
        XCTAssertNotNil(summary?.readyToEndAt)

        try await Self.event("UserPromptSubmit", running, fixture)
        summary = try await Self.summary(running)
        XCTAssertNil(summary?.readyToEndAt, "a turn goes on")
        XCTAssertNotNil(summary?.ending)
        try await Self.event("Stop", running, fixture)
        summary = try await Self.summary(running)
        XCTAssertNotNil(summary?.readyToEndAt, "it said nothing")

        try await Self.event("UserPromptSubmit", running, fixture)
        try await Self.event("Stop", running, fixture, answer: "Какой вариант выбрать?")
        summary = try await Self.summary(running)
        XCTAssertNil(summary?.readyToEndAt, "it asked the owner")
        XCTAssertNotNil(summary?.ending)

        try await Self.event("UserPromptSubmit", running, fixture, prompt: "второй")
        summary = try await Self.summary(running)
        XCTAssertNil(summary?.ending, "the owner goes on with it")
        await running.runtime.shutdown()
    }

    /// A session wrapping up asks what to clean up with a picker, and the
    /// answer came as the owner's message: every end was called off (the
    /// trial of 2026-12-26, the sessions of tasks 535 and 536).
    func testAnAnswerToItsQuestionKeepsTheEndAndTakesTheWordBack() async throws {
        let (project, fixture, running) = try await Stand.heldByLiveJob()
        defer { Stand.removeProject(project); fixture.remove() }
        try await Stand.owner(project, running, Self.close(1))
        try await Self.event("PostToolUse", running, fixture, prompt: "Уборка → всё")
        var summary = try await Self.summary(running)
        XCTAssertNotNil(summary?.ending)
        XCTAssertEqual(summary?.ask, "Уборка → всё")
        _ = try await running.daemon.handle(.readyToEnd, context: Stand.sessionCaller)
        try await Self.event("Stop", running, fixture, answer: "Убрал.")
        summary = try await Self.summary(running)
        XCTAssertNotNil(summary?.readyToEndAt)

        try await Self.event("UserPromptSubmit", running, fixture)
        try await Self.event("PostToolUse", running, fixture, prompt: "Отправка → нет")
        try await Self.event("Stop", running, fixture)
        summary = try await Self.summary(running)
        XCTAssertNotNil(summary?.ending)
        XCTAssertNil(summary?.readyToEndAt, "said before the answer, it is not about it")
        await running.runtime.shutdown()
    }

    func testTheGuardAsksForTheWordAgainAfterATurnThatSaidSomething() async throws {
        let (project, fixture, running) = try await Stand.heldByLiveJob()
        defer { Stand.removeProject(project); fixture.remove() }
        try await Stand.owner(project, running, Self.close(1))
        _ = try await running.daemon.handle(.readyToEnd, context: Stand.sessionCaller)
        try await Self.event("UserPromptSubmit", running, fixture)
        let socket = try await running.daemon.requireFoundation().paths.socketURL
        let due = LeaseNoticeBox(socketURL: socket, folder: LeaseNoticeBox.summaryDueFolder)
        XCTAssertEqual(due.read(vendor: .claude, sessionID: Stand.claudeSession), SummaryStopGuard.readyTurnMark)

        try await Self.event("UserPromptSubmit", running, fixture, prompt: "второй")
        XCTAssertNotEqual(due.read(vendor: .claude, sessionID: Stand.claudeSession), SummaryStopGuard.readyTurnMark)
        await running.runtime.shutdown()
    }

    /// Every turn ends with the ways to go on, an empty list too: they took
    /// the notice away, and the session stayed for good.
    func testTheWaysToGoOnDoNotStandForTheWord() async throws {
        let (project, fixture, running) = try await Stand.heldByLiveJob()
        defer { Stand.removeProject(project); fixture.remove() }
        try await Stand.owner(project, running, Self.close(1))
        _ = try await running.daemon.handle(.readyToEnd, context: Stand.sessionCaller)
        try await Self.event("UserPromptSubmit", running, fixture)
        let socket = try await running.daemon.requireFoundation().paths.socketURL
        let due = LeaseNoticeBox(socketURL: socket, folder: LeaseNoticeBox.summaryDueFolder)
        for ways in [[], ["покажи"]] {
            _ = try await running.daemon.handle(
                .setSummary(overall: nil, now: nil, suggestions: ways), context: Stand.sessionCaller)
            XCTAssertEqual(
                due.read(vendor: .claude, sessionID: Stand.claudeSession), SummaryStopGuard.readyTurnMark, "\(ways)")
        }
        _ = try await running.daemon.handle(.readyToEnd, context: Stand.sessionCaller)
        XCTAssertNil(due.read(vendor: .claude, sessionID: Stand.claudeSession))
        await running.runtime.shutdown()
    }

    /// A command, a number or an address alone is for the owner to read.
    func testAnAnswerWithNoProseIsNotSilence() async throws {
        let (project, fixture, running) = try await Stand.heldByLiveJob()
        defer { Stand.removeProject(project); fixture.remove() }
        try await Stand.owner(project, running, Self.close(1))
        for answer in ["#15?", "`git push`?", "https://example.com/a", "👍"] {
            _ = try await running.daemon.handle(.readyToEnd, context: Stand.sessionCaller)
            try await Self.event("UserPromptSubmit", running, fixture)
            try await Self.event("Stop", running, fixture, answer: answer)
            let summary = try await Self.summary(running)
            XCTAssertNil(summary?.readyToEndAt, answer)
            XCTAssertNotNil(summary?.ending, answer)
        }
        await running.runtime.shutdown()
    }

    // MARK: - A session that offers its end

    private static func offer(_ running: RunningDaemon) async throws -> [String: JSONValue] {
        try await running.daemon.handle(.readyToEnd, context: Stand.sessionCaller).payload
    }

    private static func keep(_ running: RunningDaemon) async throws -> JSONValue? {
        try await running.daemon.handle(
            .keepSession(vendor: .claude, sessionID: Stand.claudeSession), context: Stand.windowCaller
        ).payload["changed"]
    }

    /// Open work refuses it and leaves the session as it was; with none it
    /// is ending with no item, and work it takes takes that away.
    func testASessionWithNoOpenWorkOffersItsEnd() async throws {
        let (project, fixture, running) = try await Stand.heldByLiveJob()
        defer { Stand.removeProject(project); fixture.remove() }
        let refused = try await Self.offer(running)
        XCTAssertEqual(refused["asks_owner"], .bool(false))
        XCTAssertEqual(refused["why"], .string("open_work"))
        guard case let .array(open)? = refused["open"], case let .string(name)? = open.first else {
            return XCTFail("\(refused)")
        }
        XCTAssertTrue(name.hasSuffix("task 1 \"Fix the login\""), name)
        var summary = try await Self.summary(running)
        XCTAssertNil(summary?.readyToEndAt)

        try await Stand.owner(project, running, Self.close(1))
        try await Self.event("UserPromptSubmit", running, fixture, prompt: "почему упал CI?")
        try await Self.event("Stop", running, fixture, answer: "Кончилось место.")
        let asked = try await Self.offer(running)
        XCTAssertEqual(asked["asks_owner"], .bool(true))
        summary = try await Self.summary(running)
        XCTAssertEqual(summary?.ending?.outcome, .offered)
        XCTAssertNil(summary?.ending?.number)
        XCTAssertNotNil(summary?.readyToEndAt)

        try await Stand.owner(
            project, running, ["kind": .string("add_task"), "title": .string("Fix the logout")], delivered: nil)
        summary = try await Self.summary(running)
        XCTAssertNotNil(summary?.ending, "a task nobody holds")
        // The close made the next release, number 2.
        _ = try await running.daemon.handle(
            try Stand.agent(.takeTask, ["task": .number(3)]), context: Stand.sessionCaller)
        summary = try await Self.summary(running)
        XCTAssertNil(summary?.ending, "it took one")
        await running.runtime.shutdown()
    }

    func testAKeptSessionIsToldSoTillTheOwnerWrites() async throws {
        let (project, fixture, running) = try await Stand.heldByLiveJob()
        defer { Stand.removeProject(project); fixture.remove() }
        try await Stand.owner(project, running, Self.close(1))
        _ = try await Self.offer(running)
        let first = try await Self.keep(running)
        XCTAssertEqual(first, .bool(true))
        var summary = try await Self.summary(running)
        XCTAssertNil(summary?.ending)
        XCTAssertNil(summary?.readyToEndAt)
        let second = try await Self.keep(running)
        XCTAssertEqual(second, .bool(false))

        let kept = try await Self.offer(running)
        XCTAssertEqual(kept, ["asks_owner": .bool(false), "why": .string("kept")])
        try await Self.event("UserPromptSubmit", running, fixture, prompt: "ещё одно")
        let again = try await Self.offer(running)
        XCTAssertEqual(again["asks_owner"], .bool(true))
        summary = try await Self.summary(running)
        XCTAssertEqual(summary?.ending?.outcome, .offered)

        let code = await Stand.failureCode {
            try await running.daemon.handle(
                .keepSession(vendor: .claude, sessionID: Stand.claudeSession), context: Stand.sessionCaller)
        }
        XCTAssertEqual(code, "owner_only")
        await running.runtime.shutdown()
    }

    /// What the session owes at the end of its turn stands when the owner is
    /// not asked.
    func testASessionNotTheOwnersOffersNothing() async throws {
        let (project, fixture, running) = try await Stand.heldByLiveJob(own: false)
        defer { Stand.removeProject(project); fixture.remove() }
        try await Stand.owner(project, running, Self.close(1))
        let socket = try await running.daemon.requireFoundation().paths.socketURL
        let due = LeaseNoticeBox(socketURL: socket, folder: LeaseNoticeBox.summaryDueFolder)
        try due.put("due", vendor: .claude, sessionID: Stand.claudeSession)
        let answer = try await Self.offer(running)
        XCTAssertEqual(answer, ["asks_owner": .bool(false), "why": .string("not_owners")])
        XCTAssertEqual(due.read(vendor: .claude, sessionID: Stand.claudeSession), "due")
        let summary = try await Self.summary(running)
        XCTAssertNil(summary?.readyToEndAt)
        await running.runtime.shutdown()
    }

    // MARK: - What a session is told by its own calls

    /// Handed over on the last stage, its only task: it is told to leave
    /// word of what it does next. Its own close then answers with the end.
    func testTheLastHandoverAndTheOwnCloseSayWhatComesNext() async throws {
        let (project, fixture, running) = try await Stand.heldByLiveJob()
        defer { Stand.removeProject(project); fixture.remove() }
        try await Self.lay("stage: requirements\nentered: requirements\n", project, running)
        let status: (String) throws -> HelperRouteRequest = {
            try Stand.agent(.setTask, ["task": .number(1), "status": .string($0)])
        }
        let gate = try await running.daemon.handle(try status("review"), context: Stand.sessionCaller)
        XCTAssertNil(gate.payload["after_close"], "a gate, not the last stage")

        try await Self.lay("stage: acceptance\nentered: acceptance\n", project, running)
        let last = try await running.daemon.handle(try status("review"), context: Stand.sessionCaller)
        XCTAssertEqual(last.payload["after_close"], .string(LiveHelperDaemon.afterCloseText))

        try await Stand.owner(
            project, running,
            ["kind": .string("comment"), "number": .number(1), "text": .string("Accept task #1.")], delivered: true)
        _ = await Stand.notice(running, session: Stand.claudeSession)
        let closed = try await running.daemon.handle(try status("done"), context: Stand.sessionCaller)
        guard case let .string(text)? = closed.payload["event_text"] else {
            return XCTFail("no event in \(closed.payload)")
        }
        XCTAssertTrue(text.contains(LiveHelperDaemon.endingText), text)
        let left = await Stand.notice(running, session: Stand.claudeSession)
        XCTAssertNil(left, "the answer said it")
        let summary = try await Self.summary(running)
        XCTAssertEqual(summary?.ending?.number, 1)
        await running.runtime.shutdown()
    }

    /// Any of the tasks a session has open may be the last to close, so
    /// each handed over asks for the word; a task of an epic it leads does
    /// not, for the epic goes on.
    func testEachTaskHandedOverAsksWhatComesNext() async throws {
        let (project, fixture, running) = try await Stand.heldByLiveJob()
        defer { Stand.removeProject(project); fixture.remove() }
        try await Stand.owner(
            project, running, ["kind": .string("add_task"), "title": .string("Fix the logout")], delivered: nil)
        try await Stand.owner(
            project, running, ["kind": .string("add_epic"), "title": .string("Login")], delivered: nil)
        _ = try await running.daemon.handle(
            try Stand.agent(.takeTask, ["task": .number(2)]), context: Stand.sessionCaller)
        func handOver() async throws -> JSONValue? {
            try await running.daemon.handle(
                try Stand.agent(.setTask, ["task": .number(1), "status": .string("review")]),
                context: Stand.sessionCaller).payload["after_close"]
        }

        try await Self.lay("stage: acceptance\nentered: acceptance\n", project, running)
        let beside = try await handOver()
        XCTAssertEqual(beside, .string(LiveHelperDaemon.afterCloseText))

        let desk = try await Stand.desk(project, running)
        _ = try await desk.apply(.agentStatus(
            number: 3, by: TrackerAgent(holder: "claude \(Stand.claudeSession)", author: "session tracker"),
            status: .working, slug: nil, expecting: nil))
        _ = try await running.daemon.handle(
            try Stand.agent(.moveTask, ["task": .number(1), "epic": .number(3)]), context: Stand.sessionCaller)
        try await Self.lay("stage: acceptance\nentered: acceptance\n", project, running)
        let ofItsEpic = try await handOver()
        XCTAssertNil(ofItsEpic)
        _ = await Stand.notice(running, session: Stand.claudeSession)
        try await Stand.owner(project, running, Self.close(1))
        let heard = await Stand.notice(running, session: Stand.claudeSession)
        XCTAssertFalse(heard?.contains("you would do after its close") == true, heard ?? "")
        await running.runtime.shutdown()
    }

    // MARK: - The window's word

    /// The word to a lead asked to end is born of no change of the
    /// tracker's: the snapshot's mark moves, and the window reads the list
    /// that carries it. Without it a lead waiting for the owner never heard.
    func testTheWordToALeadMovesTheSnapshotsMark() async throws {
        let project = try Stand.projectPath()
        let (fixture, running) = try await Stand.start(agentCwd: project, eventPatience: .seconds(600))
        defer { Stand.removeProject(project); fixture.remove() }
        for fields: [String: JSONValue] in [
            ["kind": .string("create")], ["kind": .string("add_epic"), "title": .string("Login")],
        ] {
            try await Stand.owner(project, running, fields, delivered: nil)
        }
        await running.daemon.runSamplingCycle()
        let row = await running.daemon.shared.snapshot()?.agents.first
        _ = try await running.daemon.handle(.setSessionOwn(.session(try XCTUnwrap(row?.id)), own: true), context: .inProcess)
        let desk = try await Stand.desk(project, running)
        _ = try await desk.apply(.agentStatus(
            number: 1, by: TrackerAgent(holder: "claude \(Stand.claudeSession)", author: "session tracker"),
            status: .working, slug: nil, expecting: nil))
        let revision = await desk.revision
        let caughtUp = await DaemonFixture.poll {
            await running.daemon.shared.snapshot()?.trackers.first?.revision == revision
        }
        XCTAssertTrue(caughtUp)
        let before = await running.daemon.shared.snapshot()?.trackers.first
        XCTAssertNil(before?.words)

        _ = try await running.daemon.handle(
            try Stand.agent(.trackerEndSession, [
                "project": .string(project), "number": .number(1), "action": .string("ask"),
            ]),
            context: Stand.windowCaller)
        let marked = await DaemonFixture.poll {
            await running.daemon.shared.snapshot()?.trackers.first?.words != nil
        }
        XCTAssertTrue(marked)
        let after = await running.daemon.shared.snapshot()?.trackers.first
        XCTAssertEqual(after?.revision, before?.revision)
        await running.daemon.runSamplingCycle()
        let kept = await running.daemon.shared.snapshot()?.trackers.first
        XCTAssertEqual(kept, after, "a cycle keeps the mark")
        await running.runtime.shutdown()
    }

    func testTheOwnerEndsALeadAndKeepsIt() async throws {
        let (project, fixture, running) = try await Stand.heldByLiveJob()
        defer { Stand.removeProject(project); fixture.remove() }
        try await Stand.owner(
            project, running, ["kind": .string("add_epic"), "title": .string("Login")], delivered: nil)
        let desk = try await Stand.desk(project, running)
        _ = try await desk.apply(.agentStatus(
            number: 2, by: TrackerAgent(holder: "claude \(Stand.claudeSession)", author: "session tracker"),
            status: .working, slug: nil, expecting: nil))
        func say(_ number: Int, _ action: String) async throws -> JSONValue? {
            try await running.daemon.handle(
                try Stand.agent(.trackerEndSession, [
                    "project": .string(project), "number": .number(Double(number)), "action": .string(action),
                ]),
                context: Stand.windowCaller).payload["changed"]
        }

        let ofTask = try await say(1, "ask")
        XCTAssertEqual(ofTask, .bool(false), "a task has no such press")
        let asked = try await say(2, "ask")
        XCTAssertEqual(asked, .bool(true))
        var summary = try await Self.summary(running)
        XCTAssertEqual(summary?.ending?.outcome, .asked)
        let note = await Stand.notice(running, session: Stand.claudeSession)
        XCTAssertTrue(note?.contains("the owner is ending this session, the lead of epic 2") ?? false, note ?? "")

        let off = try await Self.keep(running)
        XCTAssertEqual(off, .bool(true))
        summary = try await Self.summary(running)
        XCTAssertNil(summary?.ending)
        let again = try await Self.keep(running)
        XCTAssertEqual(again, .bool(false))

        let code = await Stand.failureCode {
            try await running.daemon.handle(
                .trackerEndSession(project: project, number: 2, action: .ask), context: Stand.sessionCaller)
        }
        XCTAssertEqual(code, "owner_only")
        await running.runtime.shutdown()
    }

    func testTheEndSessionFixtureReads() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("protocol/fixtures/requests/tracker_end_session.jsonl")
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 1)
        let request = try ProtocolCodec.decodeRequest(Data(lines[0].utf8))
        XCTAssertEqual(
            try HelperRouteRequest.decode(kind: .trackerEndSession, payload: request.payload),
            .trackerEndSession(project: "/Users/owner/dev/app", number: 530, action: .ask))
        let keep = try String(
            contentsOf: url.deletingLastPathComponent().appendingPathComponent("keep_session.jsonl"), encoding: .utf8)
        let kept = try ProtocolCodec.decodeRequest(Data(keep.split(separator: "\n")[0].utf8))
        XCTAssertEqual(
            try HelperRouteRequest.decode(kind: .keepSession, payload: kept.payload),
            .keepSession(vendor: .claude, sessionID: "2f1c0f5e-7d0b-4a52-9a53-0a2f6f1b8c11"))
        var bad = request.payload
        bad["action"] = .string("later")
        XCTAssertThrowsError(try HelperRouteRequest.decode(kind: .trackerEndSession, payload: bad))
    }

    // MARK: - Support

    /// Lays [lines] into the header of task 1, at work, in an epic's folder
    /// or out of one.
    private static func lay(_ lines: String, _ project: String, _ running: RunningDaemon) async throws {
        let folder = try XCTUnwrap(
            try FileManager.default.subpathsOfDirectory(atPath: project + "/.tracker").first {
                ($0 as NSString).lastPathComponent.hasPrefix("1-")
            })
        let path = project + "/.tracker/" + folder + "/task.md"
        let kept = try String(contentsOfFile: path, encoding: .utf8).components(separatedBy: "\n")
        var header = true
        let text = kept.enumerated().compactMap { at, line -> String? in
            if at > 0, line == "---" { header = false }
            guard header else { return line }
            if ["stage:", "entered:", "wait:", "files:"].contains(where: line.hasPrefix) { return nil }
            return line.hasPrefix("status:") ? "status: working\n" + lines.dropLast() : line
        }.joined(separator: "\n")
        try text.write(toFile: path, atomically: false, encoding: .utf8)
        try await Stand.desk(project, running).rescan()
    }

    private static func close(_ number: Int, _ status: String = "done") -> [String: JSONValue] {
        ["kind": .string("set_status"), "number": .number(Double(number)), "status": .string(status)]
    }

    private static func summary(_ running: RunningDaemon) async throws -> SessionSummary? {
        let current = await running.daemon.shared.snapshot()
        let snapshot = try XCTUnwrap(current)
        return try XCTUnwrap(snapshot.agents.first { $0.conversationId == Stand.claudeSession }).summary
    }

    private static func event(
        _ name: String, _ running: RunningDaemon, _ fixture: DaemonFixture, prompt: String? = nil,
        answer: String? = nil
    ) async throws {
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: name, sessionID: Stand.claudeSession, cwdBasename: "app",
            timestamp: fixture.clock.now(), prompt: prompt, answer: answer
        )), context: .unknown)
    }
}
