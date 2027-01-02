import Foundation
import XCTest

@testable import SaqlumeCore

/// A session's questions to the owner on the desk (task 267): who asks,
/// who answers, and what an open question holds, a case for each row of
/// «Что держит вопрос» of
/// `docs/records/2026-12-12-awaiting-decision-design.md`.
final class TrackerQuestionsTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.saqlume/tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let agent = TrackerAgent(holder: "claude A", author: "session app")
    private let other = TrackerAgent(holder: "claude B", author: "session other")
    private let lead = TrackerAgent(holder: "claude L", author: "session lead")
    private let workflow = TrackerWorkflowChoice.standard(.en)
    private let clock = Ticks()

    /// A clock a second later on each reading, or still while [stops]: the
    /// feeds tell what came first by their times.
    private final class Ticks: @unchecked Sendable {
        private let lock = NSLock()
        private var now = ISO8601DateFormatter().date(from: "2026-12-12T05:00:00Z")!
        private var still = false
        func next() -> Date {
            lock.withLock {
                if !still { now += 1 }
                return now
            }
        }
        func stops(_ stops: Bool) { lock.withLock { still = stops } }
    }

    override func setUp() {
        super.setUp()
        project = testTemporaryRoot + "/tq-" + String(UUID().uuidString.prefix(8).lowercased())
        try? fm.createDirectory(atPath: project, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? fm.removeItem(atPath: project)
        super.tearDown()
    }

    // MARK: Helpers

    private func desk(live: Set<String> = ["claude A", "claude B", "claude L"]) async throws -> TrackerDesk {
        let clock = clock
        let desk = TrackerDesk(project: project, clock: { clock.next() }, zone: zone, isLive: { live.contains($0) })
        _ = try await desk.apply(.create)
        return desk
    }

    private func path(_ relative: String) -> String { place(relative, in: tracker) }

    private func doc(_ file: String) -> TrackerDocument {
        TrackerFormat.parse((try? String(contentsOfFile: path(file), encoding: .utf8)) ?? "")
    }

    /// Task 1 of the tracker, its header's status replaced by [lines].
    private func task(_ desk: TrackerDesk, epic: Int? = nil, _ lines: String) async throws -> String {
        let index = try await desk.apply(.addTask(epic: epic, title: "Login", body: nil, after: nil))
        let file = try XCTUnwrap(index.items.first { $0.title == "Login" }?.folder) + "/task.md"
        let text = try String(contentsOfFile: path(file), encoding: .utf8)
        try text.replacingOccurrences(of: "status: open\n", with: lines)
            .write(toFile: path(file), atomically: false, encoding: .utf8)
        await desk.rescan()
        return file
    }

    /// A task of the agent's on [stage], entered as the rules leave it.
    private func taskOn(_ stage: String, _ desk: TrackerDesk) async throws -> String {
        let order = ["requirements", "design", "plan", "build", "trial", "review", "verify", "acceptance"]
        let entered = order[...order.firstIndex(of: stage)!].joined(separator: ",")
        return try await task(
            desk, "status: working\nsession: claude A\nstage: \(stage)\nentered: \(entered)\n")
    }

    private func refusal(_ body: () async throws -> TrackerIndex) async -> TrackerRefusal? {
        do {
            _ = try await body()
            return nil
        } catch {
            return error as? TrackerRefusal
        }
    }

    /// The `offers` of archived task [number], as its archive keeps them.
    private func archivedOffers(_ index: TrackerIndex, _ number: Int) throws -> String? {
        let row = try XCTUnwrap(index.archive?.row(number))
        let data = try XCTUnwrap(TrackerHistory.show(tracker, revision: row.commit, path: row.folder + "/task.md"))
        return TrackerFormat.parse(String(decoding: data, as: UTF8.self)).value("offers")
    }

    private func notes(_ file: String) -> [String] {
        doc(file).entries.filter { $0.author == "note" }
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    @discardableResult
    private func ask(
        _ desk: TrackerDesk, _ number: Int = 1, by: TrackerAgent? = nil, optional: Bool = false
    ) async throws -> TrackerIndex {
        try await desk.apply(
            .agentAsk(
                number: number, by: by ?? agent,
                question: TrackerQuestion(
                    number: 0, title: "Which look?", text: "Tabs are there.", by: "", options: ["Tabs", "One list"],
                    recommended: 1, reason: "as now"),
                optional: optional))
    }

    @discardableResult
    private func answer(_ desk: TrackerDesk, _ offer: Int = 1, _ answer: TrackerOwnersAnswer = .option(1))
        async throws -> TrackerIndex
    {
        try await desk.apply(.answerQuestion(number: 1, offer: offer, answer: answer))
    }

    private func end(_ desk: TrackerDesk, _ end: TrackerSessionsEnd, by: TrackerAgent? = nil) async throws
        -> TrackerIndex
    {
        try await desk.apply(.agentEndQuestion(number: 1, by: by ?? agent, offer: 1, end: end))
    }

    private func stage(_ desk: TrackerDesk, _ key: String, skip: String? = nil) async throws -> TrackerIndex {
        try await desk.apply(.agentStage(number: 1, by: agent, stage: key, skip: skip, workflow: workflow))
    }

    private func status(
        _ desk: TrackerDesk, _ status: TrackerStatus, advice: TrackerStageAdvice? = nil
    ) async throws -> TrackerIndex {
        try await desk.apply(
            .agentStatus(
                number: 1, by: agent, status: status, slug: nil, expecting: nil, workflow: workflow,
                advice: advice))
    }

    private func accept(_ desk: TrackerDesk, _ key: String, _ file: String, skip: String? = nil) async throws
        -> TrackerIndex
    {
        try await desk.apply(
            .acceptStage(
                number: 1, stage: key, since: doc(file).waitSince ?? 0, workflow: workflow, skip: skip))
    }

    private func say(_ desk: TrackerDesk, _ words: String, on number: Int = 1) async throws {
        _ = try await desk.apply(.comment(number: number, text: words, images: []))
    }

    // MARK: Asking and answering

    func testAQuestionStandsAmongTheOffersUnderTheNextNumber() async throws {
        let desk = try await desk()
        let file = try await taskOn("build", desk)
        _ = try await desk.apply(.agentOffer(number: 1, by: agent, title: "A finding", text: "Text."))
        try await ask(desk)
        let index = try await ask(desk, optional: true)
        XCTAssertEqual(doc(file).value("offers"), "1=open,2=ask,3=may")
        XCTAssertEqual(index.item(1)?.openOffers, [1])
        let questions = TrackerFormat.questions(in: doc(file))
        XCTAssertEqual(questions.map(\.number), [2, 3])
        XCTAssertEqual(questions.first?.by, "app")
        XCTAssertEqual(questions.first?.options, ["Tabs", "One list"])
    }

    func testOnlyTheHolderAsks() async throws {
        let desk = try await desk()
        _ = try await taskOn("build", desk)
        let taken = await refusal { try await self.ask(desk, by: self.other) }
        XCTAssertEqual(taken, .taken(1))
    }

    func testTheOwnersAnswerStandsOnce() async throws {
        let desk = try await desk()
        let file = try await taskOn("build", desk)
        try await ask(desk)
        let none = await refusal { try await self.answer(desk, 1, .option(3)) }
        XCTAssertEqual(none, .stageStale(1))
        try await answer(desk, 1, .option(2))
        XCTAssertEqual(doc(file).value("offers"), "1=answered")
        XCTAssertEqual(notes(file).last, "question 1 answered by the owner: option 2: One list")
        let again = await refusal { try await self.answer(desk) }
        XCTAssertEqual(again, .questionEnded(1, 1))
    }

    func testAFindingTakesNoAnswerAndAQuestionNoDecision() async throws {
        let desk = try await desk()
        _ = try await taskOn("build", desk)
        _ = try await desk.apply(.agentOffer(number: 1, by: agent, title: "A finding", text: "Text."))
        try await ask(desk)
        let answered = await refusal { try await self.answer(desk, 1, .words("no")) }
        XCTAssertEqual(answered, .stageStale(1))
        let decided = await refusal {
            try await desk.apply(.decideOffer(number: 1, offer: 2, decision: .drop))
        }
        XCTAssertEqual(decided, .stageStale(1))
    }

    /// Only words said after the question count, in the task's feed.
    func testTheSessionClosesItOnTheOwnersWordsSaidAfterIt() async throws {
        let desk = try await desk()
        let file = try await taskOn("build", desk)
        try await say(desk, "let it be tabs")
        try await ask(desk)
        let before = await refusal { try await self.end(desk, .answer("Tabs", quote: "let it be tabs")) }
        XCTAssertEqual(before, .ownerAnswer(1, 1))
        try await say(desk, "one list, I think")
        _ = try await end(desk, .answer("One list", quote: "one list"))
        XCTAssertEqual(doc(file).value("offers"), "1=answered")
        XCTAssertEqual(
            notes(file).last, "question 1 answered by app on the owner's word: One list\none list, I think")
    }

    /// A line they quoted is not their answer (task 646).
    func testAQuotedLineIsNoAnswer() async throws {
        let desk = try await desk()
        let file = try await taskOn("build", desk)
        try await ask(desk)
        try await say(desk, "> one list, I think\n\ntabs")
        let quoted = await refusal { try await self.end(desk, .answer("One list", quote: "one list")) }
        XCTAssertEqual(quoted, .ownerAnswer(1, 1))
        _ = try await end(desk, .answer("Tabs", quote: "tabs"))
        XCTAssertEqual(notes(file).last, "question 1 answered by app on the owner's word: Tabs\ntabs")
    }

    func testTheOwnersWordsInTheEpicsFeedCountToo() async throws {
        let desk = try await desk()
        _ = try await desk.apply(.addEpic(title: "Payments", after: nil))
        let file = try await task(desk, epic: 1, "status: working\nsession: claude A\nstage: build\nentered: build\n")
        try await say(desk, "early: one list", on: 1)
        _ = try await desk.apply(
            .agentAsk(
                number: 2, by: agent, question: TrackerQuestion(number: 0, title: "Which?", text: "", by: ""),
                optional: false))
        func end(_ quote: String) async throws -> TrackerIndex {
            try await desk.apply(
                .agentEndQuestion(number: 2, by: self.agent, offer: 1, end: .answer("One", quote: quote)))
        }
        let early = await refusal { try await end("early: one list") }
        XCTAssertEqual(early, .ownerAnswer(2, 1))
        try await say(desk, "#2 one list", on: 1)
        _ = try await end("#2 one list")
        XCTAssertEqual(doc(file).value("offers"), "1=answered")
    }

    /// Task 2 of epic 1 at work with a question of its session's, and the
    /// epic led by `lead`, who asks the owner [title] with [options]; the
    /// owner answers it with [answer]. The epic's feed, for `answeredTo`.
    private func epicAnswered(
        _ title: String, text: String = "", options: [String] = ["Tabs", "One list"],
        _ answer: TrackerOwnersAnswer = .option(1)
    ) async throws -> (desk: TrackerDesk, task: String, epic: String) {
        let desk = try await desk()
        let index = try await desk.apply(.addEpic(title: "Payments", after: nil))
        let epic = try XCTUnwrap(index.items.first { $0.isEpic }?.folder) + "/epic.md"
        let file = try await task(desk, epic: 1, "status: working\nsession: claude A\nstage: build\nentered: build\n")
        _ = try await desk.apply(.agentStatus(number: 1, by: lead, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(
            .agentAsk(
                number: 2, by: agent, question: TrackerQuestion(number: 0, title: "Which?", text: "", by: ""),
                optional: false))
        _ = try await desk.apply(
            .agentAsk(
                number: 1, by: lead,
                question: TrackerQuestion(
                    number: 0, title: title, text: text, by: "", options: options, recommended: 1, reason: "r"),
                optional: false))
        _ = try await desk.apply(.answerQuestion(number: 1, offer: 1, answer: answer))
        return (desk, file, epic)
    }

    private func endOnWord(_ desk: TrackerDesk, _ quote: String) async -> TrackerRefusal? {
        await refusal {
            try await desk.apply(
                .agentEndQuestion(number: 2, by: self.agent, offer: 1, end: .answer("One", quote: quote)))
        }
    }

    /// The owner's press on a question of the epic's whose title names the
    /// task is that task's word (task 414): they answer what they were asked.
    func testAPressOnTheEpicsQuestionNamingTheTaskIsItsWord() async throws {
        let (desk, file, _) = try await epicAnswered("#2: which look?")
        let refused = await endOnWord(desk, "Tabs")
        XCTAssertNil(refused)
        XCTAssertEqual(doc(file).value("offers"), "1=answered")
    }

    func testWordsWithoutANumberToTheEpicsQuestionNamingTheTaskAreItsWord() async throws {
        let (desk, file, _) = try await epicAnswered("#2: which look?", .words("one list, I think"))
        let refused = await endOnWord(desk, "one list")
        XCTAssertNil(refused)
        XCTAssertEqual(doc(file).value("offers"), "1=answered")
    }

    /// Words of the answer whose every line names another task are theirs,
    /// whatever the title names.
    func testAnAnswerNamingAnotherTaskIsTheirsAlone() async throws {
        let (desk, file, epic) = try await epicAnswered("#2: which look?", .words("no, this is for #3"))
        let refused = await endOnWord(desk, "this is for #3")
        XCTAssertEqual(refused, .ownerAnswer(2, 1))
        XCTAssertEqual(doc(file).value("offers"), "1=ask")
        let answer = try XCTUnwrap(doc(epic).entries.last)
        XCTAssertEqual(TrackerDesk.answeredTo(answer, of: doc(epic)), [3])
    }

    /// A question of the epic's that names no task is the epic's alone: its
    /// answer is no task's word (the judge of task 412, offer 2).
    func testAnAnswerToTheEpicsQuestionNamingNoTaskIsNoTasksWord() async throws {
        let (desk, file, _) = try await epicAnswered("Which look?")
        let refused = await endOnWord(desk, "Tabs")
        XCTAssertEqual(refused, .ownerAnswer(2, 1))
        XCTAssertEqual(doc(file).value("offers"), "1=ask")
    }

    /// The question's text below the title is where other tasks are cited:
    /// a number there names nobody.
    func testANumberInTheEpicsQuestionsTextNamesNoTask() async throws {
        let (desk, _, epic) = try await epicAnswered("Which look?", text: "As in #2.")
        let refused = await endOnWord(desk, "Tabs")
        XCTAssertEqual(refused, .ownerAnswer(2, 1))
        let answer = try XCTUnwrap(doc(epic).entries.last)
        XCTAssertEqual(TrackerDesk.answeredTo(answer, of: doc(epic)), [])
    }

    func testAPressIsTheWordOfEveryTaskTheTitleNames() async throws {
        let (desk, _, epic) = try await epicAnswered("#2 and #3: one look?")
        let answer = try XCTUnwrap(doc(epic).entries.last)
        XCTAssertEqual(TrackerDesk.answeredTo(answer, of: doc(epic)), [2, 3])
        let refused = await endOnWord(desk, "Tabs")
        XCTAssertNil(refused)
    }

    /// An option that names a task itself goes to that task, as a line of
    /// the owner's words naming one does.
    func testAnOptionNamingATaskIsThatTasksWord() async throws {
        let (desk, _, epic) = try await epicAnswered("#2: which look?", options: ["#3 — tabs", "One list"])
        let answer = try XCTUnwrap(doc(epic).entries.last)
        XCTAssertEqual(TrackerDesk.answeredTo(answer, of: doc(epic)), [3])
        let refused = await endOnWord(desk, "#3 — tabs")
        XCTAssertEqual(refused, .ownerAnswer(2, 1))
    }

    /// An answer to the epic's question given before the task's question
    /// was asked answers nothing of it.
    func testAnEpicsAnswerBeforeTheTasksQuestionAnswersNothing() async throws {
        let desk = try await desk()
        _ = try await desk.apply(.addEpic(title: "Payments", after: nil))
        let file = try await task(desk, epic: 1, "status: working\nsession: claude A\nstage: build\nentered: build\n")
        _ = try await desk.apply(.agentStatus(number: 1, by: lead, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(
            .agentAsk(
                number: 1, by: lead,
                question: TrackerQuestion(
                    number: 0, title: "#2: which look?", text: "", by: "", options: ["Tabs", "One list"],
                    recommended: 1, reason: "r"),
                optional: false))
        _ = try await desk.apply(.answerQuestion(number: 1, offer: 1, answer: .option(1)))
        _ = try await desk.apply(
            .agentAsk(
                number: 2, by: agent, question: TrackerQuestion(number: 0, title: "Which?", text: "", by: ""),
                optional: false))
        let refused = await endOnWord(desk, "Tabs")
        XCTAssertEqual(refused, .ownerAnswer(2, 1))
        XCTAssertEqual(doc(file).value("offers"), "1=ask")
    }

    /// Words in the epic's feed that name another task answer nothing
    /// here (the review of task 204, round 1).
    func testTheEpicsWordsToAnotherTaskAnswerNothing() async throws {
        let desk = try await desk()
        _ = try await desk.apply(.addEpic(title: "Payments", after: nil))
        let file = try await task(desk, epic: 1, "status: working\nsession: claude A\nstage: build\nentered: build\n")
        _ = try await desk.apply(
            .agentAsk(
                number: 2, by: agent, question: TrackerQuestion(number: 0, title: "Which?", text: "", by: ""),
                optional: false))
        func end(_ quote: String) async throws -> TrackerIndex {
            try await desk.apply(
                .agentEndQuestion(number: 2, by: self.agent, offer: 1, end: .answer("One", quote: quote)))
        }
        try await say(desk, "#3 one list", on: 1)
        let theirs = await refusal { try await end("#3 one list") }
        XCTAssertEqual(theirs, .ownerAnswer(2, 1))
        try await say(desk, "one list, then", on: 1)
        _ = try await end("one list, then")
        XCTAssertEqual(doc(file).value("offers"), "1=answered")
    }

    /// The epic's feed keeps its times to the second: words of the owner's
    /// there in the second the question was asked may stand before it, and
    /// answer nothing (codex review of task 267, finding 2).
    func testTheEpicsWordsOfTheQuestionsSecondAnswerNothing() async throws {
        let desk = try await desk()
        _ = try await desk.apply(.addEpic(title: "Payments", after: nil))
        let file = try await task(desk, epic: 1, "status: working\nsession: claude A\nstage: build\nentered: build\n")
        clock.stops(true)
        try await say(desk, "#2 one list", on: 1)
        _ = try await desk.apply(
            .agentAsk(
                number: 2, by: agent, question: TrackerQuestion(number: 0, title: "Which?", text: "", by: ""),
                optional: false))
        clock.stops(false)
        let same = await refusal {
            try await desk.apply(
                .agentEndQuestion(number: 2, by: self.agent, offer: 1, end: .answer("One", quote: "#2 one list")))
        }
        XCTAssertEqual(same, .ownerAnswer(2, 1))
        XCTAssertEqual(doc(file).value("offers"), "1=ask")
    }

    func testTheSessionTakesItsQuestionBack() async throws {
        let desk = try await desk()
        let file = try await taskOn("build", desk)
        try await ask(desk)
        _ = try await end(desk, .withdraw("found it in the code"))
        XCTAssertEqual(doc(file).value("offers"), "1=withdrawn")
        XCTAssertEqual(notes(file).last, "question 1 withdrawn by app: found it in the code")
    }

    func testAPressedAnswerIsTheOwnersWord() async throws {
        let desk = try await desk()
        _ = try await taskOn("build", desk)
        try await ask(desk)
        try await answer(desk)
        let words = await desk.ownersWords(heardBy: "claude A")
        XCTAssertEqual(words, ["Which look? — Tabs"])
    }

    /// The steps that need the owner's quote take their answer to a
    /// question too, pressed or in the question's field (task 412): here
    /// `set_offer`, which reads the words as start_review and set_edit do.
    func testAnAnswerToAQuestionIsTheOwnersWordForAStepThatQuotes() async throws {
        let desk = try await desk()
        let file = try await taskOn("build", desk)
        _ = try await desk.apply(.agentOffer(number: 1, by: agent, title: "A finding", text: "Text."))
        try await ask(desk)
        func decide(_ quote: String) async throws -> TrackerIndex {
            try await desk.apply(.agentDecideOffer(number: 1, by: self.agent, offer: 1, task: nil, quote: quote))
        }
        let unsaid = await refusal { try await decide("Tabs") }
        XCTAssertEqual(unsaid, .offerWord(1, 1))
        try await answer(desk, 2, .option(1))
        _ = try await decide("Tabs")
        XCTAssertEqual(doc(file).value("offers"), "1=task,2=answered")
        XCTAssertTrue(notes(file).contains { $0.hasSuffix("Which look? — Tabs") })
    }

    /// An answer in the question's field counts as the owner's words do,
    /// and only one given after what wants the word (task 412).
    func testAnAnswerInWordsCountsAndOnlyAfterWhatWantsTheWord() async throws {
        let desk = try await desk()
        let file = try await taskOn("build", desk)
        try await ask(desk)
        try await answer(desk, 1, .words("make it a task later"))
        _ = try await desk.apply(.agentOffer(number: 1, by: agent, title: "A finding", text: "Text."))
        let before = await refusal {
            try await desk.apply(
                .agentDecideOffer(number: 1, by: self.agent, offer: 2, task: nil, quote: "make it a task later"))
        }
        XCTAssertEqual(before, .offerWord(1, 2))
        try await ask(desk)
        try await answer(desk, 3, .words("yes, the finding: a task for later"))
        _ = try await desk.apply(
            .agentDecideOffer(number: 1, by: agent, offer: 2, task: nil, quote: "a task for later"))
        XCTAssertEqual(doc(file).value("offers"), "1=answered,2=task,3=answered")
    }

    func testDeletingTheQuestionTakesItAway() async throws {
        let desk = try await desk()
        let file = try await taskOn("build", desk)
        try await ask(desk)
        let entries = doc(file).entries
        let place = try XCTUnwrap(entries.firstIndex { TrackerFormat.question(in: $0) != nil })
        _ = try await desk.apply(
            .deleteEntry(number: 1, entry: place, at: entries[place].at, author: entries[place].author))
        XCTAssertEqual(doc(file).value("offers"), "1=lapsed")
        XCTAssertEqual(notes(file).last, "question 1 lapsed: deleted")
    }

    // MARK: What an open question holds

    func testAQuestionHoldsTheStepForwardAndNotTheStepBack() async throws {
        let desk = try await desk()
        _ = try await taskOn("build", desk)
        try await ask(desk)
        let forward = await refusal { try await self.stage(desk, "trial") }
        XCTAssertEqual(forward, .questionOpen(1, [1]))
        _ = try await stage(desk, "plan")
        let again = await refusal { try await self.stage(desk, "build") }
        XCTAssertEqual(again, .questionOpen(1, [1]))
        try await answer(desk)
        let index = try await stage(desk, "build")
        XCTAssertEqual(index.item(1)?.stage, "build")
    }

    func testAnOptionalQuestionHoldsNothing() async throws {
        let desk = try await desk()
        let file = try await taskOn("build", desk)
        try await ask(desk, optional: true)
        let index = try await stage(desk, "trial")
        XCTAssertEqual(index.item(1)?.stage, "trial")
        XCTAssertEqual(doc(file).value("offers"), "1=may")
    }

    /// The stage is handed over with the question open, and neither way to
    /// accept it passes until the owner answers.
    func testAQuestionHoldsTheAcceptanceButNotTheHandover() async throws {
        let desk = try await desk()
        let file = try await taskOn("design", desk)
        try await ReviewFlow.layDesignReviewed(path(file), zone: zone, desk: desk)
        try await ask(desk)
        _ = try await status(desk, .review)
        let pressed = await refusal { try await self.accept(desk, "design", file) }
        XCTAssertEqual(pressed, .questionOpen(1, [1]))
        try await say(desk, "accept design")
        let worded = await refusal { try await self.stage(desk, "plan") }
        XCTAssertEqual(worded, .questionOpen(1, [1]))
        // The press answers the question alone: the words stand.
        try await answer(desk)
        let index = try await stage(desk, "plan")
        XCTAssertEqual(index.item(1)?.stage, "plan")
    }

    /// The owner's later words take an acceptance back, an answer too; said
    /// in one message with it, they accept.
    func testAnAnswerInWordsAfterTheAcceptanceTakesItBack() async throws {
        let desk = try await desk()
        let file = try await taskOn("design", desk)
        try await ReviewFlow.layDesignReviewed(path(file), zone: zone, desk: desk)
        try await ask(desk)
        _ = try await status(desk, .review)
        try await say(desk, "accept design")
        try await say(desk, "tabs")
        _ = try await end(desk, .answer("Tabs", quote: "tabs"))
        let held = await refusal { try await self.stage(desk, "plan") }
        guard case .noAccept = held else { return XCTFail("\(String(describing: held))") }
        XCTAssertEqual(doc(file).value("stage"), "design")
        try await say(desk, "tabs, accept design")
        let index = try await stage(desk, "plan")
        XCTAssertEqual(index.item(1)?.stage, "plan")
    }

    func testAQuestionHoldsTheSessionsClose() async throws {
        let desk = try await desk()
        _ = try await taskOn("acceptance", desk)
        try await ask(desk)
        _ = try await status(desk, .review)
        try await say(desk, "accept task")
        let held = await refusal { try await self.status(desk, .done) }
        XCTAssertEqual(held, .questionOpen(1, [1]))
        try await answer(desk)
        let index = try await status(desk, .done)
        XCTAssertNil(index.item(1))
    }

    // MARK: Optional questions lapse

    func testAnAcceptanceByPressTakesOptionalQuestionsAway() async throws {
        let desk = try await desk()
        let file = try await taskOn("trial", desk)
        try await ask(desk, optional: true)
        _ = try await status(desk, .review)
        _ = try await accept(desk, "trial", file)
        XCTAssertEqual(doc(file).value("offers"), "1=lapsed")
        XCTAssertTrue(notes(file).contains("question 1 lapsed: stage trial accepted"))
    }

    func testAnAcceptanceByWordsTakesOptionalQuestionsAway() async throws {
        let desk = try await desk()
        let file = try await taskOn("trial", desk)
        try await ask(desk, optional: true)
        _ = try await status(desk, .review)
        try await say(desk, "accept trial")
        _ = try await stage(desk, "review")
        XCTAssertEqual(doc(file).value("offers"), "1=lapsed")
        XCTAssertTrue(notes(file).contains("question 1 lapsed: stage trial accepted"))
    }

    func testTheOwnersCloseTakesEveryQuestionAway() async throws {
        for status in [TrackerStatus.done, .dropped] {
            let desk = try await desk()
            _ = try await taskOn("build", desk)
            try await ask(desk)
            try await ask(desk, optional: true)
            let index = try await desk.apply(.setStatus(number: 1, status: status, workflow: workflow))
            XCTAssertNil(index.item(1), "\(status)")
            XCTAssertEqual(try archivedOffers(index, 1), "1=lapsed,2=lapsed")
            try fm.removeItem(atPath: tracker.parentPath)
        }
    }

    func testTheEpicsCloseTakesTheQuestionsOfItsTasksAway() async throws {
        let desk = try await desk()
        _ = try await desk.apply(.addEpic(title: "Payments", after: nil))
        _ = try await task(desk, epic: 1, "status: review\nsession: claude A\nstage: build\nentered: build\n")
        _ = try await desk.apply(
            .agentAsk(
                number: 2, by: agent, question: TrackerQuestion(number: 0, title: "Which?", text: "", by: ""),
                optional: false))
        let index = try await desk.apply(.setStatus(number: 1, status: .done, seen: [2], workflow: workflow))
        XCTAssertEqual(try archivedOffers(index, 2), "1=lapsed")
    }

    // MARK: Accept and skip

    func testTheOwnerLetsTheNextOptionalStagePass() async throws {
        let desk = try await desk()
        let file = try await taskOn("requirements", desk)
        _ = try await status(desk, .review)
        _ = try await accept(desk, "requirements", file, skip: "design")
        XCTAssertEqual(doc(file).acceptedSkips, ["design"])
        XCTAssertTrue(notes(file).contains("stage design may be skipped, by owner"))
        // The design is a gate: without their word no session passes it.
        let index = try await stage(desk, "plan", skip: "the owner let it pass")
        XCTAssertEqual(index.item(1)?.stage, "plan")
        XCTAssertEqual(doc(file).acceptedSkips, [])
        XCTAssertTrue(notes(file).contains("stage design skipped by app on the owner's word: accept and skip"))
    }

    func testOnlyTheNextOptionalStageIsLetPass() async throws {
        let desk = try await desk()
        let file = try await taskOn("design", desk)
        try await ReviewFlow.layDesignReviewed(path(file), zone: zone, desk: desk)
        _ = try await status(desk, .review)
        for skip in ["build", "trial", "design", "nothing"] {
            let refused = await refusal { try await self.accept(desk, "design", file, skip: skip) }
            XCTAssertEqual(refused, .stageStale(1), skip)
        }
        _ = try await accept(desk, "design", file)
        XCTAssertEqual(doc(file).acceptedSkips, [])
    }

    func testTheSkipGoesWithTheAcceptance() async throws {
        let desk = try await desk()
        let file = try await taskOn("requirements", desk)
        _ = try await status(desk, .review)
        _ = try await accept(desk, "requirements", file, skip: "design")
        _ = try await status(desk, .review)
        XCTAssertEqual(doc(file).acceptedSkips, [])
        _ = try await accept(desk, "requirements", file)
        let held = await refusal { try await self.stage(desk, "plan", skip: "no need") }
        XCTAssertEqual(held, .gateSkip(1, "design"))
    }

    func testTheSkipDoesNotOutliveTheArchive() async throws {
        let desk = try await desk()
        let file = try await taskOn("requirements", desk)
        _ = try await status(desk, .review)
        _ = try await accept(desk, "requirements", file, skip: "design")
        _ = try await desk.apply(.setStatus(number: 1, status: .done, workflow: workflow))
        let index = try await desk.apply(.reopen(number: 1))
        let back = try XCTUnwrap(index.item(1)?.folder) + "/task.md"
        XCTAssertEqual(doc(back).acceptedSkips, [])
    }

    // MARK: The session's advice on the acceptance

    func testTheSessionAdvisesTheAcceptanceItHandsOver() async throws {
        let desk = try await desk()
        let file = try await taskOn("requirements", desk)
        var index = try await status(
            desk, .review, advice: TrackerStageAdvice(choice: .accept, reason: "as written"))
        XCTAssertEqual(doc(file).advice, TrackerStageAdvice(choice: .accept, reason: "as written"))
        XCTAssertEqual(index.item(1)?.advice, "accept")
        XCTAssertEqual(index.item(1)?.adviceReason, "as written")
        // Handed over again without it, the advice was the earlier wait's.
        index = try await status(desk, .review)
        XCTAssertNil(doc(file).advice)
        XCTAssertNil(index.item(1)?.advice)
        let advice = TrackerStageAdvice(choice: .accept, reason: "as written")
        // The owner's acceptance answers it (codex review of task 267, round
        // 2): a second «Accept» offers none.
        _ = try await status(desk, .review, advice: advice)
        _ = try await accept(desk, "requirements", file)
        XCTAssertNil(doc(file).advice)
        // So does a withdrawal onto the same stage, and the owner's return
        // to it.
        _ = try await stage(desk, "design")
        try await ReviewFlow.layDesignReviewed(path(file), zone: zone, desk: desk)
        _ = try await status(desk, .review, advice: advice)
        _ = try await stage(desk, "design")
        XCTAssertNil(doc(file).advice)
        _ = try await status(desk, .review, advice: advice)
        _ = try await desk.apply(.returnToStage(number: 1, stage: "design", text: nil, workflow: workflow))
        XCTAssertNil(doc(file).advice)
    }

    func testAnAdviceNoWindowKnowsReadsAsNone() async throws {
        let desk = try await desk()
        let file = try await task(
            desk,
            "status: review\nsession: claude A\nstage: design\nentered: requirements,design\n"
                + "advice: skip\nadvice_reason: small\n")
        XCTAssertNil(doc(file).advice)
        let index = await desk.index()
        XCTAssertNil(index.item(1)?.advice)
    }

    func testTheEpicsLeadAdvisesAtItsGate() async throws {
        let desk = try await desk()
        _ = try await desk.apply(.addEpic(title: "Payments", after: nil))
        _ = try await desk.apply(.agentStatus(number: 1, by: lead, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(.agentStage(number: 1, by: lead, stage: "plan", skip: nil, workflow: workflow))
        let index = try await desk.apply(
            .agentStatus(
                number: 1, by: lead, status: .review, slug: nil, expecting: nil, workflow: workflow,
                advice: TrackerStageAdvice(choice: .accept, reason: "the tasks are listed")))
        XCTAssertEqual(index.item(1)?.advice, "accept")
        XCTAssertEqual(index.item(1)?.adviceReason, "the tasks are listed")
    }
}
