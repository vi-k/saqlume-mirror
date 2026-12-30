import Foundation
import XCTest

@testable import SaqlumeCore

/// The core of a reviewer's brief (task 388), on facts laid by hand.
final class TrackerBriefTests: XCTestCase {
    private func facts(_ change: (inout TrackerBrief.Facts) -> Void = { _ in }) -> TrackerBrief.Facts {
        var facts = TrackerBrief.Facts(
            task: 388, title: "Задание ревьюеру", stage: "review", number: 4, round: 2,
            repository: "/work/copy", branch: "work", commit: "c0ffee", base: "ba5e",
            about: "about.md")
        change(&facts)
        return facts
    }

    func testAFullReviewNamesTheCloneTheRangeAndTheSummary() {
        let text = TrackerBrief.text(facts { $0.round = 1 }, additions: "", language: .ru)
        XCTAssertTrue(text.hasPrefix("# Задание ревьюеру 4: задача #388 «Задание ревьюеру», ревью работы, круг 1\n"))
        XCTAssertTrue(text.contains("Задание {{id}}. Его выдал трекер Saqlume"))
        XCTAssertTrue(text.contains("Репозиторий `/work/copy`, ветка `work`"))
        XCTAssertTrue(text.contains("его готовый клон на коммите `c0ffee`"))
        XCTAssertTrue(text.contains("Другого клона не делай"))
        XCTAssertTrue(text.contains("`git diff ba5e c0ffee`"))
        XCTAssertTrue(text.contains("Ревью полное"))
        XCTAssertTrue(text.contains("выжимку `about.md`"))
        XCTAssertTrue(text.contains("папку `.saqlume/tracker` проекта не открывай"))
        XCTAssertTrue(text.contains("Первая строка отчёта — «Задание {{id}}»"))
        XCTAssertTrue(text.contains("«Сверх задания»"))
        XCTAssertFalse(text.contains("Дополнения порядка работы"))
    }

    func testTheFingerprintGoesInLast() {
        let marked = TrackerBrief.text(facts(), additions: "Не трогай {{id}}.", language: .en)
        let given = TrackerBrief.text(facts(), additions: "Не трогай {{id}}.", language: .en, id: "1234abcd5678")
        XCTAssertTrue(given.contains("Brief 1234abcd5678. The Saqlume tracker gave it"))
        XCTAssertTrue(given.contains("The report's first line is “Brief 1234abcd5678”"))
        // The additions are as written: a `{{…}}` of theirs is no fact.
        XCTAssertTrue(given.hasSuffix("## Additions of the workflow\n\nНе трогай {{id}}.\n"))
        XCTAssertEqual(given, marked.replacingOccurrences(of: "Brief {{id}}", with: "Brief 1234abcd5678"))
    }

    func testARoundOnTheDeltaComparesWithTheLastRound() {
        let text = TrackerBrief.text(facts { $0.previousCommit = "01d" }, additions: "", language: .ru)
        XCTAssertTrue(text.contains("круг по дельте"))
        XCTAssertTrue(text.contains("`git diff 01d c0ffee`"))
        XCTAssertFalse(text.contains("Ревью полное"))
    }

    func testARebasedBranchIsComparedByRangeDiff() {
        let text = TrackerBrief.text(
            facts {
                $0.previousCommit = "01d"
                $0.previousIsAncestor = false
            }, additions: "", language: .en)
        XCTAssertTrue(text.contains("`git range-diff ba5e..01d ba5e..c0ffee`"))
    }

    func testMergedWorkIsListedAndAMissingStartIsSaid() {
        let text = TrackerBrief.text(
            facts {
                $0.merged = [.init(commit: "5h0w", subject: "feat: shown")]
                $0.noStart = true
            }, additions: "", language: .ru)
        XCTAssertTrue(text.contains("  - `5h0w` feat: shown"))
        XCTAssertTrue(text.contains("Начальная точка работы не записана"))
    }

    func testADesignReviewNamesItsFilesAndLooksForWhatCostsLater() {
        let text = TrackerBrief.text(
            facts {
                $0.stage = "design"
                $0.round = nil
                $0.base = nil
                $0.files = ["design.md"]
            }, additions: "Планка — docs/review-bar.md.", language: .ru)
        XCTAssertTrue(text.contains("ревью проектного решения\n"))
        XCTAssertTrue(text.contains("Проектное решение — файлы этого задания: `design.md`."))
        XCTAssertTrue(text.contains("дорого исправить потом"))
        XCTAssertFalse(text.contains("git diff"))
        XCTAssertTrue(text.hasSuffix("## Дополнения порядка работы\n\nПланка — docs/review-bar.md.\n"))
    }

    func testAProjectWithoutHistoryIsLookedAtInPlace() {
        let text = TrackerBrief.text(
            facts {
                $0.commit = nil
                $0.branch = nil
                $0.base = nil
            }, additions: "", language: .en)
        XCTAssertTrue(text.contains("A project without a history of versions: look at the folder `/work/copy`"))
        XCTAssertFalse(text.contains("a clone of it"))
    }

    /// The list the brief shows is the one the program reads (task 390).
    func testTheListShownIsReadByTheProgram() throws {
        for language in [AppLanguage.Resolved.ru, .en] {
            let text = TrackerBrief.text(facts(), additions: "", language: language, id: "1234abcd5678")
            let block = try XCTUnwrap(ReviewReports.lastBlock(text))
            let report = (language == .ru ? "Задание" : "Brief") + " 1234abcd5678\n\n```json\n\(block)\n```"
            XCTAssertEqual(try ReviewReports.reviewer(report, id: "1234abcd5678").get().map(\.finding), [1, 2])
            XCTAssertTrue(text.contains(TrackerBrief.wholeReport(ru: language == .ru)))
        }
    }

    func testTheLineSaysNothingButTheFile() {
        XCTAssertEqual(
            TrackerBrief.line(path: "/b/brief.md", language: .ru),
            "Прочти задание в файле /b/brief.md и выполни его. Других указаний нет.")
    }
}
