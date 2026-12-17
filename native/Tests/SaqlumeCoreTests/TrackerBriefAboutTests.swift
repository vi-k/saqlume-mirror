import Foundation
import XCTest

@testable import SaqlumeCore

/// The summary of a task a reviewer reads (task 388), on documents laid by
/// hand.
final class TrackerBriefAboutTests: XCTestCase {
    private let zone = TimeZone(identifier: "UTC")!

    private func entry(_ at: String, _ author: String, _ text: String) -> String {
        "## \(at) · \(author)\n\(text)\n\n"
    }

    private func document(_ header: String, body: String, _ entries: [String]) -> TrackerDocument {
        TrackerFormat.parse("---\n\(header)\n---\n\(body)\n\n" + entries.joined())
    }

    private func reading(
        blobs: [String: Data] = [:], current: [String: Data] = [:], pictures: [String: Data] = [:]
    ) -> TrackerBriefAbout.Reading {
        TrackerBriefAbout.Reading(
            picture: { pictures["\($0)/\($1)"] }, blob: { blobs[$0] }, current: { current[$0] },
            stageName: { ["requirements": "Требования", "design": "Проектирование", "trial": "Проба"][$0] ?? $0 },
            zone: zone)
    }

    private func hash(_ text: String) -> String {
        TrackerFolderContent.blobHash(Data(text.utf8), hashLength: 40)
    }

    func testTheRequestTheOwnersWordsAndNothingASessionSaid() {
        let edit = TrackerDesk.requestEditNote(by: "claude 1", reason: "так лучше, поверь", from: "Сделай A.", to: "Сделай A и B.")
        let task = document(
            "title: Задача\nstatus: open", body: "Сделай A и B. ![](img-1.png)",
            [
                entry("2026-12-16 10:00 +00:00", "session claude 1", "Я сделал всё идеально."),
                entry("2026-12-16 10:05 +00:00", "owner", "> 2026-12-16 10:00 +00:00 · session claude 1\n> Я сделал всё идеально.\n\nНет, ещё C. ![](img-2.png)"),
                entry("2026-12-16 10:06 +00:00", "note", edit),
                entry("2026-12-16 10:07 +00:00", "note", "file report.md by claude 1"),
            ])
        let epic = document(
            "title: Эпик", body: "Общая цель.",
            [
                entry("2026-12-16 10:02 +00:00", "owner", "#5 это не тебе"),
                entry("2026-12-16 10:03 +00:00", "owner", "всем: не спешить"),
            ])
        let summary = TrackerBriefAbout.summary(
            task: .init(number: 7, doc: task, folder: "task"), epic: .init(number: 3, doc: epic, folder: "epic"),
            language: .ru,
            reading: reading(pictures: ["task/img-1.png": Data([1]), "task/img-2.png": Data([2])]))
        let text = summary.text
        XCTAssertTrue(text.hasPrefix("# О задаче #7 «Задача»\n"))
        XCTAssertTrue(text.contains("## Запрос\n\nСделай A и B. ![](task/img-1.png)"), text)
        XCTAssertTrue(text.contains("Сессия claude 1 изменила запрос 2026-12-16 10:06 +00:00:\n\n```diff\n- Сделай A.\n+ Сделай A и B.\n```"), text)
        XCTAssertFalse(text.contains("поверь"), "a session's reason is no fact")
        XCTAssertFalse(text.contains("идеально"), "a session's words, and their quote, stay out")
        XCTAssertFalse(text.contains("report.md"))
        XCTAssertTrue(text.contains("## Запрос эпика #3 «Эпик»\n\nОбщая цель."))
        XCTAssertFalse(text.contains("это не тебе"), "the epic's words to another task")
        // In time: the epic's word to all between the task's.
        let all = text.range(of: "всем: не спешить")!.lowerBound
        let mine = text.range(of: "Нет, ещё C. ![](task/img-2.png)")!.lowerBound
        XCTAssertLessThan(all, mine)
        XCTAssertTrue(text.contains("### 2026-12-16 10:03 +00:00 · в эпике"))
        XCTAssertEqual(summary.files, ["task/img-1.png": Data([1]), "task/img-2.png": Data([2])])
    }

    func testQuestionsComeWithTheirAnswersAndOffersWithTheirDecisions() {
        func question(_ number: Int, _ title: String) -> String {
            TrackerFormat.questionNote(
                TrackerQuestion(
                    number: number, title: title, text: "Пояснение \(number).", by: "claude 1",
                    options: ["Да", "Нет"], recommended: 1, reason: "по мне лучше", verdict: "судья за"))
        }
        func end(_ number: Int, _ end: TrackerQuestionEnd) -> String {
            TrackerFormat.questionEndNote(TrackerQuestionOutcome(question: number, end: end))
        }
        let offer = "offer 4 by claude 1: Поправить окно\nrecommend: task: важно\nverdict: дефект\n\nТекст."
        let task = document(
            "title: Задача\noffers: 1=answered,2=answered,3=ask,4=task,5=open", body: "Запрос.",
            [
                entry("2026-12-16 10:00 +00:00", "note", question(1, "Первый?")),
                entry("2026-12-16 10:01 +00:00", "note", question(2, "Второй?")),
                entry("2026-12-16 10:02 +00:00", "note", question(3, "Третий?")),
                entry("2026-12-16 10:03 +00:00", "note", end(1, .option(2, "Нет"))),
                entry("2026-12-16 10:04 +00:00", "note", end(2, .onWord(by: "claude 1", answer: "пересказ", quote: "делай B"))),
                entry("2026-12-16 10:05 +00:00", "note", offer),
                entry("2026-12-16 10:06 +00:00", "note", TrackerFormat.offerDecisionNote(.init(offer: 4, state: .task, task: 9))),
                entry("2026-12-16 10:07 +00:00", "note", "offer 5 by claude 1: Ещё одно\n\nТекст."),
            ])
        let text = TrackerBriefAbout.summary(
            task: .init(number: 7, doc: task, folder: "task"), epic: nil, language: .ru, reading: reading()
        ).text
        XCTAssertTrue(text.contains("### Вопрос 1: Первый?\n\n1. Да\n2. Нет\n\nОтвет владельца: вариант 2 «Нет»."), text)
        XCTAssertTrue(text.contains("### Вопрос 2: Второй?"))
        XCTAssertTrue(text.contains("Словами владельца, закрыто сессией:\n\nделай B"))
        XCTAssertFalse(text.contains("пересказ"))
        XCTAssertTrue(text.contains("### Вопрос 3: Третий?\n\n1. Да\n2. Нет\n\nБез ответа."))
        // The question's text is the session's: it retells the rounds before
        // (review of task 388, round 1, finding 1).
        XCTAssertFalse(text.contains("Пояснение"), text)
        XCTAssertFalse(text.contains("по мне лучше"))
        XCTAssertFalse(text.contains("судья за"))
        XCTAssertTrue(text.contains("- Предложение 4 «Поправить окно»: завести задачу #9"), text)
        XCTAssertTrue(text.contains("- Предложение 5 «Ещё одно»: без решения"))
        XCTAssertFalse(text.contains("важно"))
        XCTAssertFalse(text.contains("дефект"))
    }

    /// The epic's questions put to the task come with their answers, as its
    /// words do; one put to another task does not (review of task 388,
    /// round 1, finding 2).
    func testTheEpicsQuestionsPutToTheTaskComeWithTheirAnswers() {
        func question(_ number: Int, _ title: String) -> String {
            TrackerFormat.questionNote(
                TrackerQuestion(
                    number: number, title: title, text: "", by: "claude 1", options: ["Да", "Нет"],
                    recommended: 1, reason: "r", verdict: "v"))
        }
        let epic = document(
            "title: Эпик\noffers: 1=answered,2=answered", body: "Эпик.",
            [
                entry("2026-12-16 10:00 +00:00", "note", question(1, "Всем задачам так?")),
                entry("2026-12-16 10:01 +00:00", "note", question(2, "А в #9 иначе?")),
                entry(
                    "2026-12-16 10:02 +00:00", "note",
                    TrackerFormat.questionEndNote(TrackerQuestionOutcome(question: 1, end: .option(1, "Да")))),
            ])
        let text = TrackerBriefAbout.summary(
            task: .init(number: 7, doc: document("title: Задача", body: "Запрос.", []), folder: "task"),
            epic: .init(number: 3, doc: epic, folder: "epic"), language: .ru, reading: reading()
        ).text
        XCTAssertTrue(
            text.contains("### Вопрос 1 в эпике: Всем задачам так?\n\n1. Да\n2. Нет\n\nОтвет владельца: вариант 1 «Да»."),
            text)
        XCTAssertFalse(text.contains("А в #9 иначе?"), text)
    }

    func testTheDocumentsAreTheTextsAcceptedWithTheirMarks() {
        var task = document(
            "title: Задача", body: "Запрос.",
            [
                entry("2026-12-16 10:00 +00:00", "note", "stage requirements accepted by owner"),
                entry("2026-12-16 10:01 +00:00", "note", "gate design passed: mode auto"),
                entry("2026-12-16 10:02 +00:00", "note", "stage trial accepted by claude 1 on the owner's word: «да»"),
            ])
        task.setAcceptedFiles(
            [TrackerAcceptedFile(stage: "requirements", name: "requirements.md", blob: hash("принятое"), byOwner: true)],
            of: "requirements")
        task.setAcceptedFiles(
            [TrackerAcceptedFile(stage: "design", name: "design.md", blob: hash("решение"), byOwner: false)],
            of: "design")
        let summary = TrackerBriefAbout.summary(
            task: .init(number: 7, doc: task, folder: "task"), epic: nil, language: .ru,
            reading: reading(
                blobs: [hash("принятое"): Data("принятое".utf8), hash("решение"): Data("решение".utf8)],
                current: ["requirements.md": Data("правка после".utf8), "design.md": Data("решение".utf8)]))
        let text = summary.text
        XCTAssertTrue(
            text.contains("- Этап «Требования»: `accepted/requirements/requirements.md` — файл с тех пор меняли"), text)
        XCTAssertTrue(text.contains("- Этап «Проектирование»: `accepted/design/design.md` — владелец не принимал\n"), text)
        XCTAssertTrue(text.contains("- Документы этапа «Проба» не названы"), text)
        XCTAssertEqual(summary.files["accepted/requirements/requirements.md"], Data("принятое".utf8))
        XCTAssertEqual(summary.files["accepted/design/design.md"], Data("решение".utf8))
    }

    /// A step from a gate in auto writes no note of passing it, only its
    /// documents.
    func testAGatePassedInAutoIsSeenByItsDocuments() {
        var task = document("title: Задача", body: "Запрос.", [])
        task.setAcceptedFiles(
            [TrackerAcceptedFile(stage: "design", name: "design.md", blob: hash("решение"), byOwner: false)],
            of: "design")
        let text = TrackerBriefAbout.summary(
            task: .init(number: 7, doc: task, folder: "task"), epic: nil, language: .en,
            reading: reading(blobs: [hash("решение"): Data("решение".utf8)], current: ["design.md": Data("решение".utf8)])
        ).text
        XCTAssertTrue(
            text.contains("- Stage “Проектирование”: `accepted/design/design.md` — the owner did not accept it\n"), text)
    }

    func testATaskWithNothingButItsRequestSaysSo() {
        let task = document("title: Пусто", body: "", [])
        let text = TrackerBriefAbout.summary(
            task: .init(number: 7, doc: task, folder: "task"), epic: nil, language: .en, reading: reading()
        ).text
        XCTAssertTrue(text.contains("## Request\n\n(empty)"))
        XCTAssertTrue(text.contains("## The owner's words\n\nNone."))
        XCTAssertFalse(text.contains("## Documents accepted"))
        XCTAssertFalse(text.contains("## Questions"))
    }
}
