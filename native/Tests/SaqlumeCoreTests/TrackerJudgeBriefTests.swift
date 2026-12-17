import Foundation
import XCTest

@testable import SaqlumeCore

/// The core of a judge's brief (task 389), on facts laid by hand.
final class TrackerJudgeBriefTests: XCTestCase {
    private func facts(_ change: (inout TrackerJudgeBrief.Facts) -> Void = { _ in }) -> TrackerJudgeBrief.Facts {
        var facts = TrackerJudgeBrief.Facts(
            task: 389, title: "Судья", stage: "review", number: 5, on: 4, round: 2)
        change(&facts)
        return facts
    }

    func testTheJudgeOfAReviewGetsTheReportTheReviewersBriefAndTheTasks() {
        let text = TrackerJudgeBrief.text(facts(), additions: "", language: .ru)
        XCTAssertTrue(text.hasPrefix("# Задание судье 5: задача #389 «Судья», ревью работы, круг 2\n"), text)
        XCTAssertTrue(text.contains("Задание {{id}}. Его выдал трекер Saqlume"))
        XCTAssertTrue(text.contains("отчёт `report.md`"))
        XCTAssertTrue(text.contains("его задание № 4, `reviewer/brief.md`"))
        XCTAssertTrue(text.contains("папку `.tracker` проекта не открывай"))
        XCTAssertTrue(text.contains("`tasks.md`"))
        XCTAssertTrue(text.contains("прошлый коммит называет задание ревьюеру"))
        XCTAssertTrue(text.contains("проверь `git rev-parse HEAD`"))
        XCTAssertTrue(text.contains("Первая строка отчёта — «Задание {{id}}»"))
        XCTAssertTrue(text.contains("«Сверх задания»"))
        XCTAssertFalse(text.contains("`previous/`"))
        XCTAssertFalse(text.contains("reviewer/subject/"))
        XCTAssertFalse(text.contains("Дополнения порядка работы"))
    }

    func testTheJudgeOfADesignComparesWithTheOneBeforeWhenThereIsOne() {
        let design = facts {
            $0.stage = "design"
            $0.round = nil
        }
        let first = TrackerJudgeBrief.text(design, additions: "", language: .ru)
        XCTAssertTrue(first.contains("«Судья», ревью проектного решения\n"))
        XCTAssertTrue(first.contains("`reviewer/subject/`"))
        XCTAssertTrue(first.contains("прошлой редакции решения нет"))
        XCTAssertFalse(first.contains("`previous/`"))
        var second = design
        second.hasPrevious = true
        XCTAssertTrue(TrackerJudgeBrief.text(second, additions: "", language: .ru).contains("— в `previous/`"))
        XCTAssertTrue(TrackerJudgeBrief.text(second, additions: "", language: .en).contains("is in `previous/`"))
    }

    /// A closed task covers nothing: the workflow offers the finding to the
    /// owner, naming it (review of task 389, finding 5).
    func testAFindingOfAClosedTaskIsOffered() {
        let ru = TrackerJudgeBrief.text(facts(), additions: "", language: .ru)
        XCTAssertTrue(ru.contains("`task` — вне рамок этой задачи и покрыта открытой или отложенной из `tasks.md`"), ru)
        XCTAssertTrue(ru.contains("`offer` — вне рамок, и задачи нет или она закрыта"), ru)
        let en = TrackerJudgeBrief.text(facts(), additions: "", language: .en)
        XCTAssertTrue(en.contains("`task`, beyond this task and covered by an open or a deferred one of `tasks.md`"), en)
        XCTAssertTrue(en.contains("`offer`, beyond it, with no task or a closed one"), en)
    }

    func testTheFingerprintGoesInLastAndTheAdditionsStayAsWritten() {
        let marked = TrackerJudgeBrief.text(facts(), additions: "The bar, {{id}}.\n", language: .en)
        let given = TrackerJudgeBrief.text(facts(), additions: "The bar, {{id}}.\n", language: .en, id: "1234abcd5678")
        XCTAssertTrue(given.hasSuffix("## Additions of the workflow\n\nThe bar, {{id}}.\n"))
        XCTAssertEqual(given, marked.replacingOccurrences(of: "Brief {{id}}", with: "Brief 1234abcd5678"))
    }

    /// The table the brief shows is the one the program reads later (task
    /// 390): its words are those of a finding of `post_review`.
    func testTheTableShownReadsAsFindings() throws {
        for language in [AppLanguage.Resolved.ru, .en] {
            let text = TrackerJudgeBrief.text(facts(), additions: "", language: language)
            let start = try XCTUnwrap(text.range(of: "```json\n"))
            let end = try XCTUnwrap(text.range(of: "\n```", range: start.upperBound..<text.endIndex))
            let rows = try XCTUnwrap(
                JSONSerialization.jsonObject(with: Data(text[start.upperBound..<end.lowerBound].utf8)) as? [[String: Any]])
            XCTAssertEqual(rows.map { $0["finding"] as? Int }, [1, 2])
            for row in rows {
                XCTAssertEqual(
                    Set(row.keys),
                    ["finding", "verdict", "rule", "severity", "from_fix", "fate", "task", "reason"])
                XCTAssertNotNil((row["verdict"] as? String).flatMap(TrackerFindingVerdict.init(rawValue:)))
                XCTAssertNotNil((row["fate"] as? String).flatMap(TrackerFindingFate.init(rawValue:)))
            }
            XCTAssertNotNil((rows[0]["severity"] as? String).flatMap(TrackerFindingSeverity.init(rawValue:)))
            for word in TrackerFindingVerdict.allCases.map(\.rawValue) + TrackerFindingFate.allCases.map(\.rawValue)
                + TrackerFindingSeverity.allCases.map(\.rawValue)
            {
                XCTAssertTrue(text.contains("`\(word)`"), word)
            }
        }
    }

    func testAReportsFirstLineNamesItsBriefWhateverMarksStandAround() {
        for line in [
            "Задание 09c6447c75f1", "# Задание 09c6447c75f1", "**Brief `09c6447c75f1`**", "«Задание 09c6447c75f1».",
            "\n  \nЗадание 09c6447c75f1\r\n\r\nСверх задания: нет", "\u{FEFF}Задание 09c6447c75f1\nдальше",
        ] {
            XCTAssertEqual(TrackerJudgeBrief.fingerprint(ofReport: line), "09c6447c75f1", line)
        }
        for line in ["", "\n\n", "Отчёт\nЗадание 09c6447c75f1", "Задание", "Задание 09c6447c75f1 и ещё"] {
            XCTAssertNil(TrackerJudgeBrief.fingerprint(ofReport: line), line)
        }
    }

    func testTheTasksListTheLiveOnesFirstAndTheNewestFirst() {
        let rows: [TrackerJudgeBrief.Row] = [
            .init(number: 3, isEpic: false, status: .done, title: "Старая"),
            .init(number: 5, isEpic: true, status: .working, title: "Эпик"),
            .init(number: 7, isEpic: false, status: .dropped, title: "Снятая"),
            .init(number: 9, isEpic: false, status: .deferred, title: "На потом"),
        ]
        XCTAssertEqual(
            TrackerJudgeBrief.tasks(rows, language: .ru),
            """
            # Задачи трекера

            Только номера, состояния и заголовки: чтобы назвать задачу, которая покрывает находку.

            ## Открытые

            - #9 отложена — На потом
            - #5 эпик, в работе — Эпик

            ## Закрытые

            - #7 снята — Снятая
            - #3 выполнена — Старая

            """)
        XCTAssertTrue(TrackerJudgeBrief.tasks([], language: .en).contains("## Open\n\nNone."))
    }
}
