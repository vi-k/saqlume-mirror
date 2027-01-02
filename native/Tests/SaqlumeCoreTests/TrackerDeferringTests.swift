import Foundation
import XCTest

@testable import SaqlumeCore

/// A session defers a task and puts it back on what the owner's setting
/// `agents.defer_tasks` asks (task 665): its own decision with a reason, the
/// owner's words, or a plain order of theirs. Putting back on a plain order
/// is `TrackerUndeferTests`'.
final class TrackerDeferringTests: XCTestCase {
    private var project = ""
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let agent = TrackerAgent(holder: "claude A", author: "session app")
    private let lead = TrackerAgent(holder: "claude L", author: "session lead")
    private let gone = TrackerAgent(holder: "claude G", author: "session gone")
    private let start = ISO8601DateFormatter().date(from: "2026-12-06T05:00:00Z")!
    private final class Clock: @unchecked Sendable { var now = Date() }
    private let clock = Clock()

    override func setUp() {
        super.setUp()
        project = testTemporaryRoot + "/td-" + String(UUID().uuidString.prefix(8).lowercased())
        try? fm.createDirectory(atPath: project, withIntermediateDirectories: true)
        clock.now = start
    }

    override func tearDown() {
        try? fm.removeItem(atPath: project)
        super.tearDown()
    }

    // MARK: Helpers

    /// Epic 1 led by the lead with tasks 2 and 3 of it, both open, and task 4
    /// outside it that the session holds.
    private func world() async throws -> TrackerDesk {
        let clock = self.clock
        let desk = TrackerDesk(
            project: project, clock: { clock.now }, zone: zone,
            isLive: { ["claude A", "claude L"].contains($0) })
        _ = try await desk.apply(.create)
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        _ = try await desk.apply(.agentStatus(number: 1, by: lead, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(.addTask(epic: 1, title: "Чеки", body: nil, after: nil))
        _ = try await desk.apply(.addTask(epic: 1, title: "Возвраты", body: nil, after: nil))
        _ = try await desk.apply(.addTask(epic: nil, title: "Своя", body: nil, after: nil))
        _ = try await desk.apply(.agentStatus(number: 4, by: agent, status: .working, slug: nil, expecting: nil))
        tick()
        return desk
    }

    private func tick(_ seconds: TimeInterval = 60) { clock.now = clock.now.addingTimeInterval(seconds) }

    private func typed(_ words: String, at moment: Date? = nil) -> TrackerHeardWords {
        TrackerHeardWords(words: words, at: moment ?? clock.now)
    }

    @discardableResult
    private func move(
        _ desk: TrackerDesk, _ number: Int, _ move: TrackerPlanMove, _ grounds: TrackerPlanGrounds,
        by: TrackerAgent? = nil, expecting: TrackerHeld? = nil
    ) async throws -> TrackerIndex {
        let index = try await desk.apply(
            .agentPlan(number: number, by: by ?? agent, move: move, grounds: grounds, expecting: expecting))
        tick()
        return index
    }

    /// Defers task [number].
    @discardableResult
    private func putOff(
        _ desk: TrackerDesk, _ number: Int = 2, on grounds: TrackerPlanGrounds, by: TrackerAgent? = nil,
        expecting: TrackerHeld? = nil
    ) async throws -> TrackerIndex {
        try await move(desk, number, .putOff, grounds, by: by, expecting: expecting)
    }

    private func refusal(_ body: () async throws -> Void) async -> TrackerRefusal? {
        do {
            try await body()
            return nil
        } catch {
            return error as? TrackerRefusal
        }
    }

    private func refusedWord(
        _ desk: TrackerDesk, _ number: Int = 2, on grounds: TrackerPlanGrounds, saying why: String,
        file: StaticString = #filePath, line: UInt = #line
    ) async {
        let refused = await refusal { try await move(desk, number, .putOff, grounds) }
        XCTAssertEqual(refused?.routeFailureCode, "tracker_owner_word", file: file, line: line)
        let message = refused?.routeFailureMessage ?? ""
        XCTAssertTrue(message.contains(why), message, file: file, line: line)
        let status = await desk.index().item(number)?.status
        XCTAssertNotEqual(status, .deferred, file: file, line: line)
    }

    private func document(_ desk: TrackerDesk, _ number: Int = 2) async throws -> TrackerDocument {
        let index = await desk.index()
        return TrackerFormat.parse(try String(contentsOfFile: try file(index, number), encoding: .utf8))
    }

    private func file(_ index: TrackerIndex, _ number: Int) throws -> String {
        project + "/.saqlume/tracker/" + (try XCTUnwrap(index.item(number))).folder + (number == 1 ? "/epic.md" : "/task.md")
    }

    private func lastNote(_ desk: TrackerDesk, _ number: Int = 2) async throws -> String? {
        let notes = try await document(desk, number).entries.filter { $0.author == "note" }
        return notes.last?.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The owner's answer to a question titled [title] in the feed of
    /// [number]: the first option pressed, or [words].
    private func answer(
        _ desk: TrackerDesk, on number: Int, by: TrackerAgent, title: String, option: String = "Отложить",
        words: String? = nil
    ) async throws {
        _ = try await desk.apply(
            .agentAsk(
                number: number, by: by,
                question: TrackerQuestion(number: 0, title: title, text: "", by: "", options: [option, "Делать"]),
                optional: true))
        tick()
        let doc = try await document(desk, number)
        let asked = try XCTUnwrap(doc.offers.keys.max())
        _ = try await desk.apply(
            .answerQuestion(number: number, offer: asked, answer: words.map { .words($0) } ?? .option(1)))
        tick()
    }

    // MARK: Its own decision

    func testBySelfWithAReasonAndTheLeadHears() async throws {
        let desk = try await world()
        var index = try await putOff(desk, on: .itself(reason: "ждёт решения\n о чеках"))
        XCTAssertEqual(index.item(2)?.status, .deferred)
        var note = try await lastNote(desk)
        XCTAssertEqual(note, "deferred by app: ждёт решения о чеках")
        var events = await desk.lastEvents
        XCTAssertEqual(events.map(\.session), ["claude L"])
        XCTAssertEqual(
            events.first?.text,
            "[event 2-1] Saqlume: app deferred task 2 \"Чеки\": ждёт решения о чеках. "
                + "Nobody works on it until it is back in the plan.")
        index = try await move(desk, 2, .back, .itself(reason: "чеки решены."))
        XCTAssertEqual(index.item(2)?.status, .open)
        note = try await lastNote(desk)
        XCTAssertEqual(note, "put back in the plan by app: чеки решены.")
        events = await desk.lastEvents
        XCTAssertEqual(
            events.first?.text,
            "[event 2-2] Saqlume: app put task 2 \"Чеки\" back in the plan: чеки решены. "
                + "It is open, nobody holds it: take it with take_task to go on.")
        try await putOff(desk, on: .itself(reason: "снова"), by: lead)
        let own = await desk.lastEvents
        XCTAssertTrue(own.isEmpty, "the lead knows what it did")
    }

    func testBySelfWithNoReasonIsRefused() async throws {
        let desk = try await world()
        for reason in [nil, " \n "] {
            let refused = await refusal { try await putOff(desk, on: .itself(reason: reason)) }
            XCTAssertEqual(refused, .planReason(2, .putOff))
            XCTAssertEqual(refused?.routeFailureCode, "tracker_reason_needed")
        }
    }

    /// What the owner put off themselves a session may put back too (the
    /// owner accepted it, requirements of task 665).
    func testWhatTheOwnerPutOffComesBack() async throws {
        let desk = try await world()
        _ = try await desk.apply(.setStatus(number: 2, status: .deferred))
        let index = try await move(desk, 2, .back, .itself(reason: "пора"))
        XCTAssertEqual(index.item(2)?.status, .open)
    }

    // MARK: Whose task

    func testAnothersLiveTaskIsNotDeferred() async throws {
        let desk = try await world()
        let refused = await refusal { try await putOff(desk, 4, on: .itself(reason: "рано"), by: lead) }
        XCTAssertEqual(refused, .taken(4, by: "app"))
        XCTAssertTrue(refused?.routeFailureMessage.hasPrefix("The live session \"app\" works on task 4.") == true)
        let index = try await putOff(desk, 4, on: .itself(reason: "рано"))
        XCTAssertEqual(index.item(4)?.status, .deferred)
        XCTAssertNil(index.item(4)?.held)
    }

    /// A holder gone is let go of, once the caller saw it gone.
    func testAGoneHoldersTaskIsDeferred() async throws {
        let desk = try await world()
        _ = try await desk.apply(.agentStatus(number: 2, by: gone, status: .working, slug: nil, expecting: nil))
        let unseen = await refusal { try await putOff(desk, on: .itself(reason: "рано")) }
        XCTAssertEqual(unseen, .taken(2, by: "gone"))
        let index = try await putOff(desk, on: .itself(reason: "рано"), expecting: gone.held)
        XCTAssertEqual(index.item(2)?.status, .deferred)
        XCTAssertNil(index.item(2)?.held)
    }

    func testAnEpicAClosedAndADeferredTaskAreRefused() async throws {
        let desk = try await world()
        let epic = await refusal { try await putOff(desk, 1, on: .itself(reason: "рано"), by: lead) }
        XCTAssertEqual(epic, .badStatus(1))
        try await putOff(desk, on: .itself(reason: "рано"))
        let again = await refusal { try await putOff(desk, on: .itself(reason: "рано")) }
        XCTAssertEqual(again, .deferredAlready(2))
        XCTAssertEqual(again?.routeFailureCode, "tracker_deferred")
        let open = await refusal { try await move(desk, 3, .back, .itself(reason: "пора")) }
        XCTAssertEqual(open, .notDeferred(3, .open))
    }

    /// A task waiting on others is put off, and waits no more.
    func testAWaitingTaskIsDeferred() async throws {
        let desk = try await world()
        _ = try await desk.apply(
            .agentStatus(number: 4, by: agent, status: .waiting, slug: nil, expecting: nil, waits: [3]))
        let index = try await putOff(desk, 4, on: .itself(reason: "рано"))
        XCTAssertEqual(index.item(4)?.status, .deferred)
        XCTAssertEqual(index.item(4)?.waits, [])
    }

    // MARK: Lifting a wait (task 668)

    /// Task 2 of the epic waits on 3 by the owner's press.
    private func waiting(_ number: Int = 2) async throws -> TrackerDesk {
        let desk = try await world()
        _ = try await desk.apply(.setWaits(number: number, waits: [3]))
        tick()
        return desk
    }

    private func refusedLift(
        _ desk: TrackerDesk, on grounds: TrackerPlanGrounds, saying why: String, file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        let refused = await refusal { try await move(desk, 2, .lift, grounds) }
        let message = refused?.routeFailureMessage ?? ""
        XCTAssertTrue(message.hasPrefix("Task 2 still waits: "), message, file: file, line: line)
        XCTAssertTrue(message.contains(why), message, file: file, line: line)
        let item = await desk.index().item(2)
        XCTAssertEqual(item?.status, .waiting, file: file, line: line)
        XCTAssertEqual(item?.waits, [3], file: file, line: line)
    }

    /// The owner's wait too (requirement 13): open, nobody's, the lead hears,
    /// and the moment of the wait goes with it.
    func testBySelfAWaitIsLiftedAndTheLeadHears() async throws {
        let desk = try await waiting()
        await refusedLift(desk, on: .itself(reason: " "), saying: "say why in reason")
        let index = try await move(desk, 2, .lift, .itself(reason: "#3 не нужна"))
        XCTAssertEqual(index.item(2)?.status, .open)
        XCTAssertEqual(index.item(2)?.waits, [])
        let doc = try await document(desk)
        XCTAssertNil(doc.nonEmpty("waits_at"))
        XCTAssertNil(doc.nonEmpty("plan_moved_at"), "a wait is no move of the plan")
        XCTAssertNil(doc.woke)
        let note = try await lastNote(desk)
        XCTAssertEqual(note, "wait lifted by app: #3 не нужна")
        let events = await desk.lastEvents
        XCTAssertEqual(events.map(\.session), ["claude L"])
        XCTAssertEqual(
            events.first?.text,
            "[event 2-1] Saqlume: app lifted the wait of task 2 \"Чеки\": #3 не нужна. "
                + "It is open, nobody holds it: take it with take_task to go on.")
        _ = try await desk.apply(.setWaits(number: 2, waits: [3]))
        try await move(desk, 2, .lift, .itself(reason: "снова"), by: lead)
        let own = await desk.lastEvents
        XCTAssertTrue(own.isEmpty, "the lead knows what it did")
    }

    /// The header says what open means when it is written: the caller may
    /// have read the task before its wait began or ended.
    func testOpenGoesByWhatTheTaskIsNow() async throws {
        let desk = try await waiting()
        try await move(desk, 2, .back, .itself(reason: "ждать нечего"))
        let note = try await lastNote(desk)
        XCTAssertEqual(note, "wait lifted by app: ждать нечего")
        let open = await refusal { try await move(desk, 2, .lift, .itself(reason: "ждать нечего")) }
        XCTAssertEqual(open, .notDeferred(2, .open))
        try await putOff(desk, on: .itself(reason: "рано"))
        try await move(desk, 2, .lift, .itself(reason: "пора"))
        let back = try await lastNote(desk)
        XCTAssertEqual(back, "put back in the plan by app: пора")
    }

    /// The owner's words lift a wait only said since it was set: those it
    /// was set on do not, and a new list asks new words.
    func testWordsLiftAWaitOnlySaidSinceItWasSet() async throws {
        let desk = try await world()
        let before = typed("#2 пусть ждёт #3")
        tick()
        _ = try await desk.apply(.setWaits(number: 2, waits: [3]))
        let same = typed("#2 больше не ждёт")
        await refusedLift(desk, on: .word(quote: "#2 пусть ждёт #3", heard: [before]), saying: "before it was set to wait")
        await refusedLift(desk, on: .word(quote: same.words, heard: [same]), saying: "before it was set to wait")
        tick()
        let other = typed("#3 больше не ждёт")
        await refusedLift(desk, on: .word(quote: other.words, heard: [other]), saying: "not said of #2")
        let after = typed("#2 больше не ждёт, делай")
        tick()
        _ = try await desk.apply(.setWaits(number: 2, waits: [3]))
        tick()
        await refusedLift(desk, on: .word(quote: after.words, heard: [after]), saying: "before it was set to wait")
        let index = try await move(desk, 2, .lift, .word(quote: "#2 больше не ждёт", heard: [typed(after.words)]))
        XCTAssertEqual(index.item(2)?.status, .open)
        let note = try await lastNote(desk)
        XCTAssertEqual(note, "wait lifted by app on the owner's word: #2 больше не ждёт, делай")
    }

    func testAnAnswerLiftsAWait() async throws {
        let desk = try await waiting()
        try await answer(desk, on: 1, by: lead, title: "Ждать ли #2 дальше?", option: "Не ждать")
        let index = try await move(desk, 2, .lift, .word(quote: "Не ждать", heard: []))
        XCTAssertEqual(index.item(2)?.status, .open)
    }

    func testAPlainOrderLiftsAWait() async throws {
        let desk = try await waiting()
        for words in ["#2 верни в план", "#2 больше не ждёт", "#2 сними ожидание #3"] {
            await refusedLift(
                desk, on: .order(quote: words, heard: [typed(words)]), saying: "no plain order to lift the wait of #2")
        }
        let index = try await move(
            desk, 2, .lift, .order(quote: "#2 сними ожидание", heard: [typed("#2 сними ожидание")]))
        XCTAssertEqual(index.item(2)?.status, .open)
    }

    func testThePlainOrderOfLifting() {
        for line in [
            "#2 сними ожидание", "#2, снимите ожидание, пожалуйста.", "#2 снять ожидание!", "сними ожидание с #2",
            "#2 lift the wait", "lift the wait of #2", "please lift the wait from #2",
        ] { XCTAssertEqual(TrackerDesk.plainOrder(line, .lift), [2], line) }
        for line in ["#2 и #4 сними ожидание", "снять ожидание с #2, #4", "#2, #4 lift the wait"] {
            XCTAssertEqual(TrackerDesk.plainOrder(line, .lift), [2, 4], line)
        }
        for line in [
            "#2 сними ожидание #4", "сними ожидание #2", "#2 сними ожидание с #4", "#2 сними", "#2 ожидание",
            "#2 не снимай ожидание", "#2 сними ожидание?", "«#2 сними ожидание»", "#2 верни в план", "#2 отложи",
            "#2 lift the wait on #4", "lift #2 the wait", "сними ожидание", "с #2 сними ожидание",
        ] { XCTAssertEqual(TrackerDesk.plainOrder(line, .lift), [], line) }
        XCTAssertEqual(TrackerDesk.plainOrder("#2 сними ожидание"), [])
        XCTAssertEqual(TrackerDesk.plainOrder("#2 сними ожидание", .putOff), [])
    }

    /// The moment of a wait outlives its notes, and a wait of an earlier
    /// build has it from its note; with neither no word counts.
    func testTheMomentOfAWaitOutlivesItsNotes() async throws {
        for deleting in [true, false] {
            try? fm.removeItem(atPath: project)
            try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
            let desk = try await world()
            let before = typed("#2 больше не ждёт")
            tick()
            _ = try await desk.apply(.setWaits(number: 2, waits: [3]))
            tick()
            let index = await desk.index()
            let path = try file(index, 2)
            var doc = try await document(desk)
            doc.header.removeAll { $0.key == "waits_at" }
            let note = try XCTUnwrap(doc.entries.lastIndex { $0.text.hasPrefix("waits on ") })
            let text = try String(contentsOfFile: path, encoding: .utf8)
            let left = TrackerFormat.replacingHeader(in: text, with: doc)
            let gone = deleting ? left : try XCTUnwrap(TrackerFormat.removingEntry(note, from: left))
            try gone.write(toFile: path, atomically: true, encoding: .utf8)
            await desk.rescan()
            if deleting {
                _ = try await desk.apply(
                    .deleteEntry(number: 2, entry: note, at: doc.entries[note].at, author: "note"))
            }
            let after = typed(before.words)
            await refusedLift(
                desk, on: .word(quote: before.words, heard: [before]), saying: "before it was set to wait")
            if deleting {
                try await move(desk, 2, .lift, .word(quote: after.words, heard: [after]))
            } else {
                await refusedLift(
                    desk, on: .word(quote: after.words, heard: [after]), saying: "before it was set to wait")
            }
        }
    }

    /// Lifted, it stands at the gate it waited at, nothing accepted, and what
    /// the owner stopped stays stopped.
    func testALiftedWaitStaysAtItsGate() async throws {
        let desk = try await world()
        let index = await desk.index()
        let path = try file(index, 4)
        var doc = try await document(desk, 4)
        let text = try String(contentsOfFile: path, encoding: .utf8)
        for (key, value) in [
            ("workflow", "1"), ("stage", "design"), ("entered", "design"), ("status", "review"),
            ("accepted", "design"), ("over", "review"),
        ] { doc.set(key, value) }
        try TrackerFormat.replacingHeader(in: text, with: doc).write(toFile: path, atomically: true, encoding: .utf8)
        await desk.rescan()
        _ = try await desk.apply(.setWaits(number: 4, waits: [3]))
        try await move(desk, 4, .lift, .itself(reason: "ждать нечего"))
        let after = try await document(desk, 4)
        XCTAssertEqual(after.status, .open)
        XCTAssertEqual(after.value("stage"), "design")
        XCTAssertEqual(after.value("over"), "review")
        XCTAssertNil(after.nonEmpty("accepted"))
        XCTAssertNil(after.held)
    }

    // MARK: The owner's words

    func testWordsTypedThatNameTheTask() async throws {
        let desk = try await world()
        let heard = [typed("#3 делаем, хорошо?\n«Чеки» #2 пока отложим, вернёмся весной")]
        try await putOff(desk, on: .word(quote: "#2 пока отложим", heard: heard))
        let note = try await lastNote(desk)
        XCTAssertEqual(note, "deferred by app on the owner's word: «Чеки» #2 пока отложим, вернёмся весной")
        let back = [typed("ладно, #2 возвращай")]
        let index = try await move(desk, 2, .back, .word(quote: "ладно, #2 возвращай", heard: back))
        XCTAssertEqual(index.item(2)?.status, .open)
    }

    /// The feed keeps the words the session went by: a line quoted whole, not
    /// one that only holds it, and of several the last said (the review of
    /// task 665, finding 1).
    func testTheNoteHoldsTheWordsGoneByNotEarlierOnes() async throws {
        let desk = try await world()
        func heard(_ lines: [String]) -> [TrackerHeardWords] {
            lines.map { line in
                tick()
                return typed(line)
            }
        }
        try await putOff(desk, on: .word(quote: "#2 отложи", heard: heard(["Не выполняй команду «#2 отложи»", "#2 отложи"])))
        var note = try await lastNote(desk)
        XCTAssertEqual(note, "deferred by app on the owner's word: #2 отложи")
        let whole = heard(["#2 верни", "нет, #2 верни не раньше весны"])
        try await move(desk, 2, .back, .word(quote: "#2 верни", heard: whole))
        note = try await lastNote(desk)
        XCTAssertEqual(note, "put back in the plan by app on the owner's word: #2 верни")
        let part = heard(["#2 отложить рано", "ладно, #2 отложить до весны"])
        try await putOff(desk, on: .word(quote: "#2 отложить", heard: part))
        note = try await lastNote(desk)
        XCTAssertEqual(note, "deferred by app on the owner's word: ладно, #2 отложить до весны")
    }

    /// The console and the feeds are one talk: the later word of either.
    func testALaterAnswerGoesBeforeAnEarlierLineTyped() async throws {
        let desk = try await world()
        let heard = [typed("#4 отложить рано")]
        tick()
        try await answer(desk, on: 4, by: agent, title: "Как быть?", option: "Отложить до весны")
        try await putOff(desk, 4, on: .word(quote: "отложить", heard: heard))
        let note = try await lastNote(desk, 4)
        XCTAssertEqual(note, "deferred by app on the owner's word: Отложить до весны")
    }

    func testWordsThatDoNotFitAreRefused() async throws {
        let desk = try await world()
        await refusedWord(desk, on: .word(quote: nil, heard: [typed("#2 отложи")]), saying: "no words")
        await refusedWord(desk, on: .word(quote: "#2 отложи", heard: []), saying: "stands whole in no line")
        await refusedWord(desk, on: .word(quote: "отложи её", heard: [typed("отложи её")]), saying: "not said of #2")
        await refusedWord(desk, on: .word(quote: "отложи", heard: [typed("#3 отложи")]), saying: "not said of #2")
        await refusedWord(
            desk, on: .word(quote: "#2 отложи", heard: [typed("пример:\n```\n#2 отложи\n```")]), saying: "in no line")
        await refusedWord(
            desk, on: .word(quote: "#2 отложи", heard: [typed("#2 отложи", at: start.addingTimeInterval(-1))]),
            saying: "before it was added")
    }

    /// One word moves a task once: put back since, it is the owner's to say
    /// again, and a button's move counts as a session's.
    func testAWordServesOnce() async throws {
        let desk = try await world()
        let heard = [typed("#2 отложи")]
        try await putOff(desk, on: .word(quote: "#2 отложи", heard: heard))
        _ = try await desk.apply(.setStatus(number: 2, status: .open))
        tick()
        await refusedWord(desk, on: .word(quote: "#2 отложи", heard: heard), saying: "before it was put back")
        try await putOff(desk, on: .word(quote: "#2 отложи", heard: heard + [typed("#2 отложи")]))
        let status = await desk.index().item(2)?.status
        XCTAssertEqual(status, .deferred)
    }

    func testAnAnswerInTheTasksOwnFeed() async throws {
        let desk = try await world()
        try await answer(desk, on: 4, by: agent, title: "Делать ли сейчас?", option: "А. Отложить")
        // Let go of by then: the feed is read itself.
        _ = try await desk.apply(.agentStatus(number: 4, by: agent, status: .open, slug: nil, expecting: nil))
        tick()
        try await putOff(desk, 4, on: .word(quote: "А. Отложить", heard: []))
        let note = try await lastNote(desk, 4)
        XCTAssertEqual(note, "deferred by app on the owner's word: А. Отложить")
    }

    /// The title is the session's words, not the owner's.
    func testTheQuestionsTitleIsNoWordOfTheOwners() async throws {
        let desk = try await world()
        try await answer(desk, on: 4, by: agent, title: "#4 отложить?", option: "Нет, делаем")
        await refusedWord(desk, 4, on: .word(quote: "#4 отложить?", heard: []), saying: "in no line")
    }

    func testAnAnswerInTheEpicsFeedGoesToTheTasksItNames() async throws {
        let desk = try await world()
        try await answer(desk, on: 1, by: lead, title: "Что с #2?")
        await refusedWord(desk, 3, on: .word(quote: "Отложить", heard: []), saying: "not said of #3")
        try await putOff(desk, on: .word(quote: "Отложить", heard: []))
        let status = await desk.index().item(2)?.status
        XCTAssertEqual(status, .deferred)
    }

    /// Each line of an answer is said of the tasks it names, not of those
    /// its neighbour does (the review of the design, finding 2).
    func testANeighbouringLineIsNotSaidOfTheTask() async throws {
        let desk = try await world()
        try await answer(desk, on: 1, by: lead, title: "Что с #2 и #3?", words: "#3 отложи\n#2 оставь в работе")
        await refusedWord(desk, on: .word(quote: "#3 отложи", heard: []), saying: "not said of #2")
        try await putOff(desk, 3, on: .word(quote: "#3 отложи", heard: []))
        let status = await desk.index().item(3)?.status
        XCTAssertEqual(status, .deferred)
    }

    /// An answer's time is its second: one of the second of the last move
    /// does not count.
    func testAnAnswerOfTheSameSecondDoesNotCount() async throws {
        let desk = try await world()
        clock.now = start.addingTimeInterval(600.2)
        try await putOff(desk, 4, on: .itself(reason: "рано"))
        clock.now = start.addingTimeInterval(700.2)
        try await move(desk, 4, .back, .itself(reason: "пора"))
        _ = try await desk.apply(.agentStatus(number: 4, by: agent, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(
            .agentAsk(
                number: 4, by: agent,
                question: TrackerQuestion(number: 0, title: "Как?", text: "", by: "", options: ["Отложить", "Делать"]),
                optional: true))
        clock.now = start.addingTimeInterval(700.9)
        _ = try await desk.apply(.answerQuestion(number: 4, offer: 1, answer: .option(1)))
        tick()
        await refusedWord(desk, 4, on: .word(quote: "Отложить", heard: []), saying: "before it was put back")
    }

    // MARK: A plain order

    func testAPlainOrderDefers() async throws {
        let desk = try await world()
        try await putOff(desk, on: .order(quote: "#2 отложи", heard: [typed("#2 отложи")]))
        let note = try await lastNote(desk)
        XCTAssertEqual(note, "deferred by app on the owner's word: #2 отложи")
        await refusedWord(
            desk, 3, on: .order(quote: "#3 пока отложим", heard: [typed("#3 пока отложим")]), saying: "no plain order to defer #3")
        // An answer in a feed is no order.
        try await answer(desk, on: 1, by: lead, title: "Что с #3?", option: "#3 отложи")
        await refusedWord(desk, 3, on: .order(quote: "#3 отложи", heard: []), saying: "typed into your console")
    }

    func testThePlainOrderOfDeferring() {
        let orders: [(String, Set<Int>)] = [
            ("#2 отложи", [2]), ("отложи #2, #4!", [2, 4]), ("#2 и #4 отложить, пожалуйста", [2, 4]),
            ("отложите #2.", [2]), ("defer #7", [7]), ("#7 defer, please", [7]), ("put off #7 and #8", [7, 8]),
            ("put #7 off", [7]), ("#7 put off", [7]),
        ]
        for (line, tasks) in orders { XCTAssertEqual(TrackerDesk.plainOrder(line, .putOff), tasks, line) }
        for line in [
            "#2", "отложи", "#2 не отложи", "#2 отложить?", "#2 отложи до весны", "«#2 отложи»", "off #7 put", "put #7",
            "#2 верни в план", "#2 отложи, #4 верни в план", "defer off #7", "#2 отложи отложи",
        ] {
            XCTAssertEqual(TrackerDesk.plainOrder(line, .putOff), [], line)
        }
        for line in ["#2 отложи", "defer #7", "put off #7", "#2 отложи, #4 верни в план"] {
            XCTAssertEqual(TrackerDesk.plainOrder(line, .back), [], line)
        }
    }

    // MARK: What stays

    /// Out and back, the task stands where it stood, its gate not passed:
    /// the handing over and the acceptance are gone, and a review the owner
    /// stopped stays stopped.
    func testTheStageStaysAndNothingIsAccepted() async throws {
        let desk = try await world()
        let index = await desk.index()
        let path = try file(index, 4)
        var doc = try await document(desk, 4)
        let text = try String(contentsOfFile: path, encoding: .utf8)
        for (key, value) in [
            ("workflow", "1"), ("stage", "design"), ("entered", "design"), ("status", "review"),
            ("accepted", "design"), ("over", "review"),
        ] { doc.set(key, value) }
        try TrackerFormat.replacingHeader(in: text, with: doc).write(toFile: path, atomically: true, encoding: .utf8)
        await desk.rescan()
        try await putOff(desk, 4, on: .itself(reason: "рано"))
        try await move(desk, 4, .back, .itself(reason: "пора"))
        let after = try await document(desk, 4)
        XCTAssertEqual(after.status, .open)
        XCTAssertEqual(after.value("stage"), "design")
        XCTAssertEqual(after.value("over"), "review")
        XCTAssertNil(after.nonEmpty("accepted"))
        XCTAssertNil(after.held)
    }

    /// The moment of the last move stands in the header, or in the notes of
    /// a task from before it, and a deleted note takes none of it away.
    func testTheMomentOutlivesTheNotes() async throws {
        let desk = try await world()
        let before = typed("#2 отложи")
        tick()
        _ = try await desk.apply(.setStatus(number: 2, status: .deferred))
        tick()
        _ = try await desk.apply(.setStatus(number: 2, status: .open))
        // As an earlier build left it: no moment in the header.
        let index = await desk.index()
        let path = try file(index, 2)
        var doc = try await document(desk)
        doc.header.removeAll { $0.key == "plan_moved_at" }
        let text = try String(contentsOfFile: path, encoding: .utf8)
        try TrackerFormat.replacingHeader(in: text, with: doc).write(toFile: path, atomically: true, encoding: .utf8)
        await desk.rescan()
        await refusedWord(desk, on: .word(quote: "#2 отложи", heard: [before]), saying: "before it was put back")
        for prefix in ["put back in the plan by ", "deferred by "] {
            let now = try await document(desk)
            let note = try XCTUnwrap(now.entries.lastIndex { $0.text.hasPrefix(prefix) })
            _ = try await desk.apply(.deleteEntry(number: 2, entry: note, at: now.entries[note].at, author: "note"))
        }
        await refusedWord(desk, on: .word(quote: "#2 отложи", heard: [before]), saying: "before it was")
        tick()
        try await putOff(desk, on: .word(quote: "#2 отложи", heard: [typed("#2 отложи")]))
    }
}
