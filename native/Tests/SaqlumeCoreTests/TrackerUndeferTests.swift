import Foundation
import XCTest

@testable import SaqlumeCore

/// A session puts a deferred task back into the plan on the owner's order
/// (task 187): `set_task open` with a quote of one line they typed into its
/// console since the task was deferred, a plain order to put it back (the
/// owner's choices А1, Г1, Д1, and after the fourth review the strict form
/// and the console alone).
final class TrackerUndeferTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.saqlume/tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let agent = TrackerAgent(holder: "claude A", author: "session app")
    private let lead = TrackerAgent(holder: "claude L", author: "session lead")
    private let start = ISO8601DateFormatter().date(from: "2026-12-06T05:00:00Z")!
    private final class Clock: @unchecked Sendable { var now = Date() }
    private let clock = Clock()

    override func setUp() {
        super.setUp()
        project = testTemporaryRoot + "/tu-" + String(UUID().uuidString.prefix(8).lowercased())
        try? fm.createDirectory(atPath: project, withIntermediateDirectories: true)
        clock.now = start
    }

    override func tearDown() {
        try? fm.removeItem(atPath: project)
        super.tearDown()
    }

    // MARK: Helpers

    /// Epic 1 led by the lead, deferred task 2 of it (deferred by the owner
    /// at the start), and task 3 the session holds, a minute later.
    private func world() async throws -> TrackerDesk {
        let clock = self.clock
        let desk = TrackerDesk(
            project: project, clock: { clock.now }, zone: zone,
            isLive: { ["claude A", "claude L"].contains($0) })
        _ = try await desk.apply(.create)
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        _ = try await desk.apply(.agentStatus(number: 1, by: lead, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(.addTask(epic: 1, title: "Отложенная", body: nil, after: nil))
        _ = try await desk.apply(.setStatus(number: 2, status: .deferred))
        tick()
        _ = try await desk.apply(.addTask(epic: nil, title: "Работа", body: nil, after: nil))
        _ = try await desk.apply(.agentStatus(number: 3, by: agent, status: .working, slug: nil, expecting: nil))
        tick()
        return desk
    }

    private func tick(_ seconds: TimeInterval = 60) { clock.now = clock.now.addingTimeInterval(seconds) }

    private func say(_ desk: TrackerDesk, _ text: String, on number: Int = 3) async throws {
        _ = try await desk.apply(.comment(number: number, text: text, images: []))
        tick()
    }

    private func undefer(
        _ desk: TrackerDesk, _ quote: String?, by: TrackerAgent? = nil, heard: [TrackerHeardWords]? = nil
    ) async throws -> TrackerIndex {
        try await desk.apply(
            .agentPlan(
                number: 2, by: by ?? agent, move: .back, grounds: .order(quote: quote, heard: heard ?? [typed(quote ?? "")])))
    }

    /// [words] typed into the console now, as the helper heard them.
    private func typed(_ words: String, at moment: Date? = nil) -> TrackerHeardWords {
        TrackerHeardWords(words: words, at: moment ?? clock.now)
    }

    private func refusal(_ body: () async throws -> TrackerIndex) async -> TrackerRefusal? {
        do {
            _ = try await body()
            return nil
        } catch {
            return error as? TrackerRefusal
        }
    }

    private func status(_ desk: TrackerDesk, _ number: Int = 2) async -> TrackerStatus? {
        await desk.index().item(number)?.status
    }

    private func notes(_ desk: TrackerDesk, _ number: Int = 2) async throws -> [String] {
        let index = await desk.index()
        let item = try XCTUnwrap(index.item(number))
        let text = try String(contentsOfFile: tracker + "/" + item.folder + "/task.md", encoding: .utf8)
        return TrackerFormat.parse(text).entries.filter { $0.author == "note" }
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    private func refusedWord(_ refusal: TrackerRefusal?, _ file: StaticString = #filePath, line: UInt = #line) {
        guard case .planWord(2, _, _, _)? = refusal else {
            return XCTFail("refused with \(String(describing: refusal))", file: file, line: line)
        }
    }

    // MARK: Put back

    func testAnOrderTypedInTheConsolePutsItBackAndTheLeadHears() async throws {
        let desk = try await world()
        let index = try await undefer(desk, "#2 верни в план")
        XCTAssertEqual(index.item(2)?.status, .open)
        XCTAssertNil(index.item(2)?.held)
        let last = try await notes(desk).last
        XCTAssertEqual(last, "put back in the plan by app on the owner's word: #2 верни в план")
        let events = await desk.lastEvents
        XCTAssertEqual(events.map(\.session), ["claude L"])
        XCTAssertEqual(
            events.first?.text,
            "[event 2-1] Saqlume: app put task 2 \"Отложенная\" back in the plan on the owner's word. "
                + "It is open, nobody holds it: take it with take_task to go on.")
    }

    func testAListOfTasksInEnglishPutsItBack() async throws {
        let desk = try await world()
        _ = try await undefer(desk, "Put #2, #4 back into the plan, please.")
        let back = await status(desk)
        XCTAssertEqual(back, .open)
    }

    func testTheLeadPutsItBackWithNoEventToItself() async throws {
        let desk = try await world()
        _ = try await undefer(desk, "#2 верни в план", by: lead)
        let back = await status(desk)
        XCTAssertEqual(back, .open)
        let events = await desk.lastEvents
        XCTAssertTrue(events.isEmpty)
    }

    // MARK: The console alone

    /// Words in a feed put nothing back: a comment, a copy of a prompt, an
    /// answer typed to a question (the owner's choice after the fourth
    /// review of task 187: in a feed the window's Into the plan is at
    /// hand).
    func testWordsInAFeedPutNothingBack() async throws {
        let desk = try await world()
        try await say(desk, "#2 верни в план")
        _ = try await desk.apply(
            .ownerSaid(number: 3, holder: agent.holder, text: "#2 верни в план", addressee: nil, process: nil,
                       workflow: nil))
        tick()
        _ = try await desk.apply(
            .agentAsk(
                number: 3, by: agent,
                question: TrackerQuestion(number: 0, title: "А #2?", text: "", by: "", options: ["Да", "Нет"]),
                optional: false))
        tick()
        _ = try await desk.apply(.answerQuestion(number: 3, offer: 1, answer: .words("#2 верни в план")))
        tick()
        refusedWord(await refusal { try await undefer(desk, "#2 верни в план", heard: []) })
        let kept = await status(desk)
        XCTAssertEqual(kept, .deferred)
    }

    /// The quote stands whole on one line: a quote that runs over two
    /// lines is refused, one of the line alone is taken.
    func testAQuoteStandsOnOneLine() async throws {
        let desk = try await world()
        let heard = [typed("Посмотрел отложенные.\n#2 верни в план")]
        refusedWord(await refusal { try await undefer(desk, "Посмотрел отложенные. #2 верни в план", heard: heard) })
        _ = try await undefer(desk, "#2 верни в план", heard: heard)
        let back = await status(desk)
        XCTAssertEqual(back, .open)
    }

    /// The line the quote stands in is the one read, not another line of
    /// the same prompt that a part of it repeats (the codex review of task
    /// 187, finding 3).
    func testTheQuotedLineIsTheOneRead() async throws {
        let desk = try await world()
        let heard = [typed("#2 верни в план\nНе выполняй пример «#2 верни в план» без моего разрешения")]
        refusedWord(await refusal { try await undefer(desk, "Не выполняй пример", heard: heard) })
        let kept = await status(desk)
        XCTAssertEqual(kept, .deferred)
    }

    /// Others' words pasted as a quote, and a line in a block of code, are
    /// no order of the owner's.
    func testAPastedQuoteAndABlockOfCodeAreNoOrder() async throws {
        let desk = try await world()
        for words in ["> #2 верни в план\nЭто слова из ленты", "Лог\n~~~\n#2 верни в план\n~~~"] {
            refusedWord(await refusal { try await undefer(desk, "#2 верни в план", heard: [typed(words)]) })
        }
        let kept = await status(desk)
        XCTAssertEqual(kept, .deferred)
    }

    // MARK: The strict form

    /// What free words were misread as over four rounds of review orders
    /// nothing now: a question, a «не», a condition, a time, a choice
    /// among tasks, a pause, a sentence beside the order (task 187).
    func testOnlyAPlainOrderPutsItBack() async throws {
        let desk = try await world()
        for line in [
            "#2 вернуть в план?", "Не забудь #2 вернуть в план", "Не надо #2, #4 возвращать в план",
            "если #186 закроется, верни #2 в план", "по #2 и #4: верни в план только #4", "#2 вернём в план позже",
            "Вернуть #2 в план… или подождать?", "Верни #2 в план. Что с #4?", "#2 пока оставь отложенной",
            "#2 do not put it back into the plan", "Посмотри #2 и верни в план",
        ] {
            refusedWord(await refusal { try await undefer(desk, line) })
        }
        let kept = await status(desk)
        XCTAssertEqual(kept, .deferred)
    }

    /// An order in quote marks is an example of one, and a preposition out
    /// of the phrase of the plan moves a task elsewhere: neither puts it
    /// back (the review of task 187, round 5, findings 1 and 2).
    func testAQuotedExampleAndAMoveAreNoOrder() async throws {
        let desk = try await world()
        for line in ["«#2 верни в план!»", "\"#2 верни в план\"", "'#2 верни в план'", "Put #2 into #1.",
                     "верни #2 в #1", "put #2 in #1", "put #2 to #1"] {
            refusedWord(await refusal { try await undefer(desk, line) })
        }
        let heard = [typed("А как выглядела бы команда?\n«#2 верни в план!»")]
        refusedWord(await refusal { try await undefer(desk, "#2 верни в план!", heard: heard) })
        let kept = await status(desk)
        XCTAssertEqual(kept, .deferred)
    }

    func testTheRefusalSaysWhatIsMissing() async throws {
        let desk = try await world()
        let refused = await refusal { try await undefer(desk, "#2 пока оставь") }
        XCTAssertEqual(refused?.routeFailureCode, "tracker_owner_word")
        let message = refused?.routeFailureMessage ?? ""
        XCTAssertTrue(message.contains("no plain order to put #2 back"), message)
        XCTAssertTrue(message.contains("«#2 верни в план»"), message)
        let other = await refusal { try await undefer(desk, "#4 верни в план") }
        XCTAssertTrue((other?.routeFailureMessage ?? "").contains("names no #2"), other?.routeFailureMessage ?? "")
        let none = await refusal { try await undefer(desk, "#2 верни в план", heard: []) }
        XCTAssertTrue(
            (none?.routeFailureMessage ?? "").contains("typed into your console since it was deferred"),
            none?.routeFailureMessage ?? "")
    }

    func testPlainOrder() {
        let orders: [(String, Set<Int>)] = [
            ("#2 верни в план", [2]), ("#2 верни в план.", [2]), ("Верни #2, #4 в план!", [2, 4]),
            ("#2 и #4 верни в план", [2, 4]), ("#2 в план", [2]), ("верните #2 обратно в план, пожалуйста", [2]),
            ("put #7 back into the plan", [7]), ("#7 into the plan", [7]), ("undefer #7", [7]),
            ("#7 back to the plan", [7]), ("#2 верни в план!!", [2]), ("put #7 back", [7]),
            ("put #7 back in the plan", [7]), ("#2 обратно в план", [2]),
        ]
        for (line, tasks) in orders { XCTAssertEqual(TrackerDesk.plainOrder(line), tasks, line) }
        for line in [
            "#2", "верни в план", "#0 верни в план", "#2 вернуть в план?", "#2 есть в планах",
            "#2 into the planning notes", "#2 посмотри", "#2 in the plan", "#2 back", "#2 верни в план (срочно)",
            "#2 верни в план — #4 оставь", "#2x верни в план", "«#2 верни в план»", "put #2 into #1",
            "верни #2 в #186", "put #2 in #5", "put #12 to #10", "put #2", "#2 в #4 план",
        ] {
            XCTAssertEqual(TrackerDesk.plainOrder(line), [], line)
        }
    }

    // MARK: Typed since the deferral

    /// A prompt typed at the moment of the deferral or before it puts
    /// nothing back, nor once the task is deferred again; one a
    /// millisecond after does (the header's `plan_moved_at`).
    func testWordsBeforeTheDeferralDoNotCount() async throws {
        let desk = try await world()
        let atDeferral = typed("#2 верни в план", at: start)
        let refused = await refusal { try await undefer(desk, "#2 верни в план", heard: [atDeferral]) }
        XCTAssertTrue(
            (refused?.routeFailureMessage ?? "").contains("before it was deferred"), refused?.routeFailureMessage ?? "")
        let soon = typed("#2 верни в план", at: start.addingTimeInterval(0.001))
        _ = try await undefer(desk, "#2 верни в план", heard: [atDeferral, soon])
        _ = try await desk.apply(.setStatus(number: 2, status: .deferred))
        tick()
        refusedWord(await refusal { try await undefer(desk, "#2 верни в план", heard: [atDeferral, soon]) })
        _ = try await undefer(desk, "#2 верни в план", heard: [atDeferral, soon, typed("#2 верни в план")])
        let back = await status(desk)
        XCTAssertEqual(back, .open)
    }

    /// A note of the deferral deleted from the feed moves nothing: the
    /// moment is the header's (the codex review of task 187, finding 5).
    func testTheDeferralsMomentIsTheHeaders() async throws {
        let desk = try await world()
        let between = typed("#2 верни в план")
        _ = try await undefer(desk, "#2 верни в план", heard: [between])
        tick()
        _ = try await desk.apply(.setStatus(number: 2, status: .deferred))
        let deferred = clock.now
        let index = await desk.index()
        let file = tracker + "/" + (try XCTUnwrap(index.item(2))).folder + "/task.md"
        let text = try String(contentsOfFile: file, encoding: .utf8)
        let last = try XCTUnwrap(text.range(of: "deferred by the owner", options: .backwards))
        let heading = try XCTUnwrap(text.range(of: "\n## ", options: .backwards, range: text.startIndex..<last.lowerBound))
        try (String(text[..<heading.lowerBound]) + "\n").write(toFile: file, atomically: true, encoding: .utf8)
        await desk.rescan()
        tick()
        refusedWord(await refusal { try await undefer(desk, "#2 верни в план", heard: [between]) })
        _ = try await undefer(desk, "#2 верни в план", heard: [typed("#2 верни в план", at: deferred.addingTimeInterval(0.1))])
        let back = await status(desk)
        XCTAssertEqual(back, .open)
    }

    /// A task deferred before `plan_moved_at`: words count from the end of
    /// the second of the owner's last note of deferring, and deleting that
    /// note puts its moment into the header first (the codex review of
    /// task 187, round 2, finding 4).
    func testATaskDeferredBeforeTheKey() async throws {
        let desk = try await world()
        try await dropKey("plan_moved_at", of: 2, desk)
        refusedWord(await refusal {
            try await undefer(desk, "#2 верни в план", heard: [typed("#2 верни в план", at: start.addingTimeInterval(0.5))])
        })
        let old = try await feed(2, desk)
        let note = try XCTUnwrap(old.entries.lastIndex { $0.text.hasPrefix("deferred by the owner") })
        _ = try await desk.apply(.deleteEntry(number: 2, entry: note, at: old.entries[note].at, author: "note"))
        tick()
        refusedWord(await refusal {
            try await undefer(desk, "#2 верни в план", heard: [typed("#2 верни в план", at: start.addingTimeInterval(0.5))])
        })
        _ = try await undefer(desk, "#2 верни в план", heard: [typed("#2 верни в план", at: start.addingTimeInterval(1.5))])
        let back = await status(desk)
        XCTAssertEqual(back, .open)
    }

    // MARK: Refusals

    func testNoQuoteATaskNotDeferredAndAnEpicAreRefused() async throws {
        let desk = try await world()
        refusedWord(await refusal { try await undefer(desk, nil) })
        refusedWord(await refusal { try await undefer(desk, " «» ") })
        _ = try await undefer(desk, "#2 верни в план")
        let again = await refusal { try await self.undefer(desk, "#2 верни в план") }
        XCTAssertEqual(again, .notDeferred(2, .open))
        let epic = await refusal {
            try await desk.apply(
                .agentPlan(
                    number: 1, by: self.agent, move: .back,
                    grounds: .order(quote: "#1 верни в план", heard: [self.typed("#1 верни в план")])))
        }
        XCTAssertEqual(epic, .badStatus(1))
    }

    /// A header key taken out of item [number]'s file, as a tracker from
    /// before it has none.
    private func dropKey(_ key: String, of number: Int, _ desk: TrackerDesk) async throws {
        let index = await desk.index()
        let file = tracker + "/" + (try XCTUnwrap(index.item(number))).folder + "/task.md"
        let text = try String(contentsOfFile: file, encoding: .utf8)
        let kept = text.split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.hasPrefix(key + ":") }
        XCTAssertLessThan(kept.count, text.split(separator: "\n", omittingEmptySubsequences: false).count, key)
        try kept.joined(separator: "\n").write(toFile: file, atomically: true, encoding: .utf8)
        await desk.rescan()
    }

    private func feed(_ number: Int, _ desk: TrackerDesk) async throws -> TrackerDocument {
        let index = await desk.index()
        let file = tracker + "/" + (try XCTUnwrap(index.item(number))).folder + "/task.md"
        return TrackerFormat.parse(try String(contentsOfFile: file, encoding: .utf8))
    }
}
