import XCTest

@testable import SaqlumeCore

/// What the program reads of the reports of a review it runs (task 390).
final class ReviewReportsTests: XCTestCase {
    private let id = "1234abcd5678"

    private func report(_ json: String, first: String = "Задание 1234abcd5678") -> String {
        "\(first)\n\nСверх задания: нет.\n\n```json\n[\"не то\"]\n```\n\n1. Находка\n\n```json\n\(json)\n```\n"
    }

    private func fault<T>(_ result: Result<T, ReviewReportFault>) -> String? {
        if case .failure(let fault) = result { return fault.written }
        return nil
    }

    // MARK: The reviewer's

    func testTheReviewersListIsTheLastBlock() throws {
        let read = try ReviewReports.reviewer(
            report(#"[{"finding": 1, "title": "  Теряется\nчерновик "}, {"finding": "2", "title": "Два"}]"#), id: id
        ).get()
        XCTAssertEqual(read, [ReviewHeadline(finding: 1, title: "Теряется черновик"), ReviewHeadline(finding: 2, title: "Два")])
        XCTAssertEqual(try ReviewReports.reviewer(report("[]"), id: id).get(), [])
    }

    /// An agent may say a line before its report: the brief it read is named
    /// all the same.
    func testTheFingerprintIsFoundPastAFirstLineOfTheAgents() {
        XCTAssertNil(fault(ReviewReports.reviewer("Готово, отчёт ниже.\n\n" + report("[]", first: "# **Brief `1234abcd5678`**"), id: id)))
        XCTAssertEqual(fault(ReviewReports.reviewer(report("[]", first: "Задание 999"), id: id)), "no_id")
        XCTAssertEqual(fault(ReviewReports.reviewer("", id: id)), "no_id")
    }

    func testAReportWithNoListIsNone() {
        XCTAssertEqual(fault(ReviewReports.reviewer("Задание \(id)\n\nНаходок нет.", id: id)), "no_table")
        for json in [
            "{}", "[1]", #"[{"finding": 0, "title": "A"}]"#, #"[{"finding": 1, "title": " "}]"#, #"[{"title": "A"}]"#,
            #"[{"finding": 1, "title": "A"}, {"finding": 1, "title": "B"}]"#, "[", #"[{"finding": true, "title": "A"}]"#,
        ] {
            XCTAssertEqual(fault(ReviewReports.reviewer(report(json), id: id)), "bad_table", json)
        }
    }

    func testALongTitleIsCut() throws {
        let long = String(repeating: "я", count: 300)
        let read = try ReviewReports.reviewer(report(#"[{"finding": 1, "title": "\#(long)"}]"#), id: id).get()
        XCTAssertEqual(read[0].title.count, TrackerReviewPost.longestTitle)
        XCTAssertTrue(read[0].title.hasSuffix("…"))
    }

    // MARK: The judge's

    func testTheJudgesTableReadsWhole() throws {
        let read = try ReviewReports.judge(
            report(
                #"""
                {"bar": ["Д1", "Н2"], "findings": [
                  {"finding": 2, "verdict": "not_defect", "rule": "Н2", "severity": null, "from_fix": false,
                   "fate": "none", "task": null, "reason": "редко", "ask": null},
                  {"finding": 1, "verdict": "defect", "rule": "Д1", "severity": "important", "from_fix": true,
                   "fate": "task", "task": 12, "reason": "покрыта", "ask": null}
                ]}
                """#), id: id, findings: [1, 2]
        ).get()
        XCTAssertEqual(read.bar, ["Д1", "Н2"])
        // In the order of the reviewer's list, whatever the judge's.
        XCTAssertEqual(
            read.rows,
            [
                JudgeRow(
                    finding: 1, verdict: .defect, rule: "Д1", severity: .important, fromFix: true, fate: .task, task: 12,
                    reason: "покрыта"),
                JudgeRow(finding: 2, verdict: .notDefect, rule: "Н2", fate: .none, reason: "редко"),
            ])
    }

    func testEveryFindingIsJudgedOnce() {
        func row(_ finding: Int) -> String {
            #"{"finding": \#(finding), "verdict": "not_defect", "fate": "none", "reason": "нет"}"#
        }
        func judged(_ rows: [Int], of findings: [Int]) -> String? {
            fault(
                ReviewReports.judge(
                    report(#"{"bar": [], "findings": [\#(rows.map(row).joined(separator: ","))]}"#), id: id, findings: findings))
        }
        XCTAssertNil(judged([1, 3], of: [1, 3]))
        XCTAssertEqual(judged([1], of: [1, 2, 3]), "missing 2 3")
        XCTAssertEqual(judged([1, 1], of: [1]), "bad_table")
        XCTAssertEqual(judged([1, 4], of: [1]), "bad_table")
        // The table of a day before this one is nobody's.
        XCTAssertEqual(fault(ReviewReports.judge(report("[\(row(1))]"), id: id, findings: [1])), "bad_table")
    }

    func testADefectHasItsSeverityAndARowItsWords() {
        for row in [
            #"{"finding": 1, "verdict": "defect", "fate": "fix", "reason": "a"}"#,
            #"{"finding": 1, "verdict": "wrong", "fate": "fix", "reason": "a"}"#,
            #"{"finding": 1, "verdict": "not_defect", "fate": "later", "reason": "a"}"#,
            // Asked of the owner: their «a defect» has to have a severity.
            #"{"finding": 1, "verdict": "not_defect", "fate": "none", "reason": "a", "ask": "когда сеть пропала"}"#,
        ] {
            XCTAssertEqual(
                fault(ReviewReports.judge(report(#"{"bar": [], "findings": [\#(row)]}"#), id: id, findings: [1])), "bad_table", row)
        }
    }

    /// What a slip of the judge's leaves clear is taken so: a run costs
    /// more than it.
    func testSlipsThatLeaveTheMeaningClearAreTaken() throws {
        func one(_ row: String, bar: String = "[]") throws -> (bar: [String], row: JudgeRow) {
            let read = try ReviewReports.judge(
                report(#"{"bar": \#(bar), "findings": [\#(row)]}"#), id: id, findings: [1]
            ).get()
            return (read.bar, read.rows[0])
        }
        // A point its own list leaves out, a point with words after it.
        let pointed = try one(
            #"{"finding": 1, "verdict": "defect", "rule": "Д5, потеря", "severity": "minor", "fate": "fix", "reason": "a"}"#,
            bar: #"["Д1", "Д1", "Н2 редкое"]"#)
        XCTAssertEqual(pointed.bar, ["Д1", "Н2", "Д5"])
        XCTAssertEqual(pointed.row.rule, "Д5")
        // «A task has it» with no number names none: it is the owner's.
        let unnamed = try one(#"{"finding": 1, "verdict": "defect", "severity": "minor", "fate": "task", "reason": "a"}"#)
        XCTAssertEqual(unnamed.row.fate, .offer)
        // A severity of what is no defect says nothing with nothing asked.
        XCTAssertNil(
            try one(#"{"finding": 1, "verdict": "not_defect", "severity": "minor", "fate": "none", "reason": "a"}"#).row.severity)
        // Nothing is asked of what was not confirmed.
        XCTAssertNil(
            try one(#"{"finding": 1, "verdict": "unconfirmed", "fate": "none", "reason": "a", "ask": "когда"}"#).row.ask)
        let asked = try one(
            #"{"finding": 1, "verdict": "not_defect", "severity": "minor", "fate": "none", "reason": "a", "ask": "когда\nсеть"}"#)
        XCTAssertEqual(asked.row.ask, "когда сеть")
        XCTAssertEqual(asked.row.severity, .minor)
    }

    // MARK: The blocks

    func testABlockIsClosedByAFenceAsLong() {
        XCTAssertEqual(ReviewReports.lastBlock("````json\n{\"a\": \"```\"}\n````"), "{\"a\": \"```\"}")
        XCTAssertEqual(ReviewReports.lastBlock("~~~ JSON\n[]\n~~~\n```sh\nls\n```"), "[]")
        XCTAssertEqual(ReviewReports.lastBlock("  ```json\n  []\n  ```"), "  []")
        XCTAssertNil(ReviewReports.lastBlock("```json\n[]"))
        XCTAssertNil(ReviewReports.lastBlock("[]"))
    }
}
