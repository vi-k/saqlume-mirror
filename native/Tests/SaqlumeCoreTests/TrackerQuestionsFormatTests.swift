import XCTest

@testable import SaqlumeCore

/// A session's question as the task's file keeps it (task 267): files users
/// keep, so each shape is spelled out here.
final class TrackerQuestionsFormatTests: XCTestCase {
    private func note(_ text: String) -> TrackerEntry { TrackerEntry(at: "", author: "note", text: text) }

    func testAQuestionIsWrittenAndReadBack() {
        let question = TrackerQuestion(
            number: 3, title: "Which look: tabs or a list?", text: "Tabs are there already.", by: "app: one",
            options: ["Tabs: as now", "One list"], recommended: 1, reason: "findings look so")
        let said = TrackerFormat.questionNote(question)
        XCTAssertEqual(
            said,
            """
            question 3 by app - one: Which look: tabs or a list?
            option: Tabs: as now
            option: One list
            recommend: 1: findings look so

            Tabs are there already.

            """)
        let read = TrackerFormat.question(in: note(said))
        XCTAssertEqual(read?.by, "app - one")
        XCTAssertEqual(read?.title, question.title)
        XCTAssertEqual(read?.options, question.options)
        XCTAssertEqual(read?.recommended, 1)
        XCTAssertEqual(read?.reason, "findings look so")
        XCTAssertEqual(read?.text, question.text)
        XCTAssertNil(TrackerFormat.offer(in: note(said)))
        XCTAssertNil(TrackerFormat.questionEnd(in: note(said)))
    }

    func testAJudgedQuestionKeepsItsVerdict() {
        // Task 266: the judge's words are the header's last line, after the
        // recommendation, and right after the title with no options.
        let question = TrackerQuestion(
            number: 2, title: "Which?", text: "Text.", by: "app", options: ["A", "B"], recommended: 2,
            reason: "the judge's", verdict: "the owner's: the rules leave it open")
        let said = TrackerFormat.questionNote(question)
        XCTAssertEqual(
            said,
            "question 2 by app: Which?\noption: A\noption: B\nrecommend: 2: the judge's\n"
                + "verdict: the owner's: the rules leave it open\n\nText.\n")
        XCTAssertEqual(TrackerFormat.question(in: note(said)), question)
        let bare = TrackerQuestion(number: 1, title: "What name?", text: "", by: "app", verdict: "the owner's")
        XCTAssertEqual(
            TrackerFormat.questionNote(bare), "question 1 by app: What name?\nverdict: the owner's\n\n\n")
        XCTAssertEqual(TrackerFormat.question(in: note(TrackerFormat.questionNote(bare))), bare)
    }

    func testABodyThatOpensWithVerdictIsTheBody() {
        // A question asked before task 266: the blank line keeps its text.
        let read = TrackerFormat.question(in: note("question 1 by app: Q\noption: A\n\nverdict: mine\n"))
        XCTAssertNil(read?.verdict)
        XCTAssertEqual(read?.text, "verdict: mine")
    }

    func testAQuestionWithNoOptionsAndNoText() {
        let question = TrackerQuestion(number: 1, title: "What name?", text: "", by: "app")
        XCTAssertEqual(TrackerFormat.question(in: note(TrackerFormat.questionNote(question))), question)
    }

    /// A proposal of a title (task 669) carries both titles; a text that
    /// opens as their lines do is text.
    func testAProposalOfATitleIsReadBack() {
        let question = TrackerQuestion(
            number: 2, title: "Rename the task to “B: c”?", text: "why", by: "app", options: ["Rename", "Keep"],
            retitle: TrackerRetitle(from: "A", to: "B: c"))
        let written = TrackerFormat.questionNote(question)
        XCTAssertEqual(
            written,
            "question 2 by app: Rename the task to “B: c”?\noption: Rename\noption: Keep\n"
                + "title from: A\ntitle to: B: c\n\nwhy\n")
        XCTAssertEqual(TrackerFormat.question(in: note(written)), question)
        let text = TrackerFormat.question(in: note("question 2 by app: Q\n\ntitle from: A\ntitle to: B\n"))
        XCTAssertNil(text?.retitle)
        XCTAssertEqual(text?.text, "title from: A\ntitle to: B")
    }

    func testAProposalOfATitleHoldsNothing() {
        var doc = TrackerDocument(header: [], headerBroken: false, body: "", entries: [])
        doc.setOffers([1: .title, 2: .may])
        XCTAssertTrue(TrackerOfferState.title.isQuestion && TrackerOfferState.title.isOpen)
        XCTAssertTrue(doc.openOffers.isEmpty)
        XCTAssertTrue(doc.openQuestions.isEmpty)
        XCTAssertEqual(doc.optionalQuestions, [2])
        XCTAssertEqual(doc.titleProposals, [1])
    }

    func testARecommendationOfNoOptionIsNone() {
        let read = TrackerFormat.question(in: note("question 1 by app: Q\noption: A\nrecommend: 4: no\n\nText\n"))
        XCTAssertNil(read?.recommended)
        XCTAssertNil(read?.reason)
        XCTAssertEqual(read?.text, "Text")
    }

    func testOnlyANoteAsks() {
        XCTAssertNil(TrackerFormat.question(in: TrackerEntry(at: "", author: "owner", text: "question 1 by app: Q")))
    }

    func testEachEndIsWrittenAndReadBack() {
        let ends: [(TrackerQuestionEnd, String, TrackerOfferState)] = [
            (.option(1, "Tabs: as now"), "question 3 answered by the owner: option 1: Tabs: as now", .answered),
            (.words("tabs,\nbut later"), "question 3 answered by the owner in words:\ntabs,\nbut later", .answered),
            (.onWord(by: "app", answer: "Tabs", quote: "let it be tabs"),
             "question 3 answered by app on the owner's word: Tabs\nlet it be tabs", .answered),
            (.withdrawn(by: "app", reason: "found it myself"), "question 3 withdrawn by app: found it myself",
             .withdrawn),
            (.lapsed(.accepted(stage: "trial")), "question 3 lapsed: stage trial accepted", .lapsed),
            (.lapsed(.closed), "question 3 lapsed: closed", .lapsed),
            (.lapsed(.deleted), "question 3 lapsed: deleted", .lapsed),
            (.lapsed(.retitled), "question 3 lapsed: title changed", .lapsed),
            (.lapsed(.replaced), "question 3 lapsed: another title proposed", .lapsed),
        ]
        for (end, said, state) in ends {
            let outcome = TrackerQuestionOutcome(question: 3, end: end)
            XCTAssertEqual(TrackerFormat.questionEndNote(outcome), said)
            XCTAssertEqual(TrackerFormat.questionEnd(in: note(said + "\n")), outcome)
            XCTAssertEqual(end.state, state)
        }
    }

    func testTheHeaderTellsQuestionsFromFindings() {
        var doc = TrackerDocument(header: [], headerBroken: false, body: "", entries: [])
        doc.setOffers([1: .open, 2: .ask, 3: .may, 4: .answered, 5: .task])
        XCTAssertEqual(doc.header.first { $0.key == "offers" }?.value, "1=open,2=ask,3=may,4=answered,5=task")
        XCTAssertEqual(doc.openOffers, [1])
        XCTAssertEqual(doc.openQuestions, [2])
        XCTAssertEqual(doc.optionalQuestions, [3])
        doc.setOffers([:])
        XCTAssertTrue(doc.openQuestions.isEmpty)
    }

    func testAnUnknownStateIsAnOpenFinding() {
        var doc = TrackerDocument(header: [], headerBroken: false, body: "", entries: [])
        doc.set("offers", "1=later,2=ask")
        XCTAssertEqual(doc.openOffers, [1])
        XCTAssertEqual(doc.openQuestions, [2])
    }

    func testAPressedOptionIsTheOwnersWordWithItsQuestion() {
        var doc = TrackerDocument(header: [], headerBroken: false, body: "", entries: [])
        doc.entries = [note(TrackerFormat.questionNote(
            TrackerQuestion(number: 1, title: "A task of its own?", text: "", by: "app", options: ["Yes", "No"])))]
        XCTAssertEqual(
            TrackerFormat.ownersAnswer(in: note("question 1 answered by the owner: option 1: Yes"), of: doc),
            "A task of its own? — Yes")
        XCTAssertEqual(
            TrackerFormat.ownersAnswer(in: note("question 1 answered by the owner in words:\nlater"), of: doc), "later")
        // What they quote in it is not theirs (the review of task 646).
        XCTAssertEqual(
            TrackerFormat.ownersAnswer(
                in: note("question 1 answered by the owner in words:\n> landing on\nlater"), of: doc), "later")
        XCTAssertNil(TrackerFormat.ownersAnswer(
            in: note("question 1 answered by app on the owner's word: Yes\nyes"), of: doc))
    }
}
