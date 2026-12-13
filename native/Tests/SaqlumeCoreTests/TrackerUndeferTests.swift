import Foundation
import XCTest

@testable import SaqlumeCore

/// A session puts a deferred task back into the plan on the owner's order
/// (task 187): `set_task open` with a quote of one line of theirs, said to
/// this session since the task was deferred, that names the task and says
/// to put it back (the owner's choices А1, Г1 and Д1).
final class TrackerUndeferTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let agent = TrackerAgent(holder: "claude A", author: "session app")
    private let lead = TrackerAgent(holder: "claude L", author: "session lead")
    private let start = ISO8601DateFormatter().date(from: "2026-12-06T05:00:00Z")!
    private final class Clock: @unchecked Sendable { var now = Date() }
    private let clock = Clock()

    override func setUp() {
        super.setUp()
        project = "/private/tmp/tu-" + String(UUID().uuidString.prefix(8).lowercased())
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
        _ desk: TrackerDesk, _ quote: String?, by: TrackerAgent? = nil, heard: [TrackerHeardWords] = []
    ) async throws -> TrackerIndex {
        try await desk.apply(.agentUndefer(number: 2, by: by ?? agent, quote: quote, heard: heard))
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
        guard case .undeferWord(2, _)? = refusal else {
            return XCTFail("refused with \(String(describing: refusal))", file: file, line: line)
        }
    }

    // MARK: Put back

    func testAnOrderInAFeedPutsItBackAndTheLeadHears() async throws {
        let desk = try await world()
        try await say(desk, "#2 верни в план")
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

    func testAnOrderHeardInTheConsolePutsItBack() async throws {
        let desk = try await world()
        let heard = [TrackerHeardWords(words: "#2 #4 back into the plan", at: clock.now)]
        _ = try await undefer(desk, "#2 #4 back into the plan", heard: heard)
        let back = await status(desk)
        XCTAssertEqual(back, .open)
    }

    func testAQuoteOfTheWholeEntryFindsItsLine() async throws {
        let desk = try await world()
        try await say(desk, "Посмотрел отложенные.\n#2 верни в план")
        _ = try await undefer(desk, "Посмотрел отложенные. #2 верни в план")
        let back = await status(desk)
        XCTAssertEqual(back, .open)
    }

    func testTheLeadItselfHearsNothing() async throws {
        let desk = try await world()
        try await say(desk, "#2 верни в план", on: 1)
        _ = try await undefer(desk, "#2 верни в план", by: lead)
        let back = await status(desk)
        XCTAssertEqual(back, .open)
        let events = await desk.lastEvents
        XCTAssertTrue(events.isEmpty)
    }

    // MARK: Not an order to put it back

    func testANumberOnAnotherLineDoesNotCount() async throws {
        let desk = try await world()
        try await say(desk, "#2 пока оставь отложенной\n#4 верни в план")
        refusedWord(await refusal { try await undefer(desk, "верни в план") })
        let kept = await status(desk)
        XCTAssertEqual(kept, .deferred)
    }

    func testANumberInABlockOfCodeDoesNotCount() async throws {
        let desk = try await world()
        try await say(desk, "Лог\n~~~\nупало на #2\n~~~\n#4 верни в план")
        refusedWord(await refusal { try await undefer(desk, "Лог ~~~ упало на #2 ~~~ #4 верни в план") })
        let kept = await status(desk)
        XCTAssertEqual(kept, .deferred)
    }

    func testALineThatKeepsItDeferredDoesNotCount() async throws {
        let desk = try await world()
        for line in ["#2 пока оставь отложенной", "#2 не возвращай в план", "#2 do not put it back into the plan"] {
            try await say(desk, line)
            refusedWord(await refusal { try await undefer(desk, line) })
        }
        let kept = await status(desk)
        XCTAssertEqual(kept, .deferred)
    }

    func testAnAnswerPressedIsNoOrderButOneTypedIs() async throws {
        let desk = try await world()
        _ = try await desk.apply(
            .agentAsk(
                number: 3, by: agent,
                question: TrackerQuestion(
                    number: 0, title: "Вернуть #2 в план?", text: "Она отложена.", by: "",
                    options: ["Оставь отложенной", "Верни"]),
                optional: false))
        tick()
        _ = try await desk.apply(.answerQuestion(number: 3, offer: 1, answer: .option(1)))
        tick()
        refusedWord(await refusal { try await undefer(desk, "Вернуть #2 в план? — Оставь отложенной") })
        refusedWord(await refusal { try await undefer(desk, "Вернуть #2 в план") })
        _ = try await desk.apply(
            .agentAsk(
                number: 3, by: agent,
                question: TrackerQuestion(number: 0, title: "А #2?", text: "", by: "", options: ["Да", "Нет"]),
                optional: false))
        tick()
        _ = try await desk.apply(.answerQuestion(number: 3, offer: 2, answer: .words("#2 верни в план")))
        tick()
        _ = try await undefer(desk, "#2 верни в план")
        let back = await status(desk)
        XCTAssertEqual(back, .open)
    }

    // MARK: Not said to this session since the deferral

    func testWordsBeforeTheDeferralDoNotCount() async throws {
        let desk = try await world()
        try await say(desk, "#2 верни в план")
        _ = try await undefer(desk, "#2 верни в план")
        // Deferred again: the order before it is spent.
        _ = try await desk.apply(.setStatus(number: 2, status: .deferred))
        tick()
        let heard = [TrackerHeardWords(words: "#2 верни в план", at: start)]
        refusedWord(await refusal { try await undefer(desk, "#2 верни в план", heard: heard) })
        let kept = await status(desk)
        XCTAssertEqual(kept, .deferred)
        try await say(desk, "#2 всё же верни в план")
        _ = try await undefer(desk, "#2 всё же верни в план")
        let back = await status(desk)
        XCTAssertEqual(back, .open)
    }

    func testWordsToTheEpicsLeadBeforeTheSessionTookItDoNotCount() async throws {
        let desk = try await world()
        try await say(desk, "#2 верни в план", on: 1)
        _ = try await desk.apply(.agentStatus(number: 1, by: lead, status: .open, slug: nil, expecting: nil))
        tick()
        _ = try await desk.apply(.agentStatus(number: 1, by: agent, status: .working, slug: nil, expecting: nil))
        tick()
        refusedWord(await refusal { try await undefer(desk, "#2 верни в план") })
        let kept = await status(desk)
        XCTAssertEqual(kept, .deferred)
    }

    // MARK: Refusals

    func testNoQuoteATaskNotDeferredAndAnEpicAreRefused() async throws {
        let desk = try await world()
        refusedWord(await refusal { try await undefer(desk, nil) })
        refusedWord(await refusal { try await undefer(desk, " «» ") })
        try await say(desk, "#2 верни в план")
        _ = try await undefer(desk, "#2 верни в план")
        let again = await refusal { try await self.undefer(desk, "#2 верни в план") }
        XCTAssertEqual(again, .notDeferred(2, .open))
        let epic = await refusal {
            try await desk.apply(.agentUndefer(number: 1, by: self.agent, quote: "#1 верни в план"))
        }
        XCTAssertEqual(epic, .badStatus(1))
    }

    func testTheRefusalSaysWhatIsMissing() async throws {
        let desk = try await world()
        try await say(desk, "#2 пока оставь")
        let refused = await refusal { try await undefer(desk, "#2 пока оставь") }
        XCTAssertEqual(refused?.routeFailureCode, "tracker_owner_word")
        let message = refused?.routeFailureMessage ?? ""
        XCTAssertTrue(message.contains("does not say to put it back"), message)
        XCTAssertTrue(message.contains("#2 верни в план"), message)
    }

    // MARK: The order's words

    func testOrdersBack() {
        for line in ["#2 верни в план", "#2 #3 вернуть в план", "#7 back into the plan", "#7 into the plan",
                     "верните #2"] {
            XCTAssertTrue(TrackerDesk.ordersBack(line), line)
        }
        for line in ["#2 пока оставь отложенной", "#2 не возвращай в план", "#2 keep it deferred", "#2 посмотри",
                     "#2 don't put it into the plan", "#2 есть в планах?", "#2 into the planning notes"] {
            XCTAssertFalse(TrackerDesk.ordersBack(line), line)
        }
    }
}
