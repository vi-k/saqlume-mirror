import Foundation
import XCTest
@testable import SaqlumeCore

/// The section of the workflow a session without a task is told (task 612):
/// in a full file, in an addition over another, and written back.
final class TrackerNoTaskTests: XCTestCase {
    private let task = "# Task\n\n## Build {id: build, gate}\nDo it.\n\n# Epic\n\n## Work {id: work, gate}\n\n"

    private func full(_ section: String) throws -> TrackerWorkflow {
        try TrackerWorkflow.parse(task + section).get()
    }

    private func over(_ base: TrackerWorkflow, _ section: String) throws -> TrackerWorkflow {
        try TrackerWorkflowOverlay.parse(TrackerWorkflowDocument.extendsMark + "\n" + section).get()
            .applied(to: base).get()
    }

    func testTheStandardSaysItInBothLanguages() throws {
        let en = try XCTUnwrap(TrackerWorkflowStandard.workflow(.en).noTask)
        let ru = try XCTUnwrap(TrackerWorkflowStandard.workflow(.ru).noTask)
        for word in ["before your first edit", "describe_tracker", "Add a task", "Do it without a task", "trifle"] {
            XCTAssertTrue(en.contains(word), word)
        }
        for word in ["до первой правки", "describe_tracker", "Заведи задачу", "Делай без задачи", "Пустяк"] {
            XCTAssertTrue(ru.contains(word), word)
        }
        for text in [en, ru] { XCTAssertLessThanOrEqual(text.count, TrackerNoTask.longest) }
    }

    func testAFullFileSaysItsOwn() throws {
        let silent = try full("")
        XCTAssertNil(silent.noTask, "the standard's applies")
        for heading in ["# Without a task", "# Без задачи", "# WITHOUT A TASK {replace}", "# Прочее {no-task}"] {
            let workflow = try full(heading + "\nAdd one.\n")
            XCTAssertEqual(workflow.noTask, "Add one.", heading)
            XCTAssertEqual(workflow.warnings, [], heading)
        }
        XCTAssertEqual(try full("# Without a task {drop}\n").noTask, "")
        let empty = try full("# Without a task\n")
        XCTAssertNil(empty.noTask)
        XCTAssertEqual(empty.warnings.map(\.line), [10])
    }

    func testAnAdditionAddsReplacesOrDrops() throws {
        let base = try full("# Without a task\nOffer one.\n")
        XCTAssertEqual(try over(base, "").noTask, "Offer one.")
        XCTAssertEqual(try over(base, "# Without a task\n").noTask, "Offer one.")
        XCTAssertEqual(try over(base, "# Without a task\n").warnings, [], "the template's heading")
        let added = try XCTUnwrap(try over(base, "# Without a task\nIn English.").noTask)
        XCTAssertTrue(added.hasPrefix("Offer one."), added)
        XCTAssertTrue(added.hasSuffix("In English."), added)
        XCTAssertEqual(try over(base, "# Без задачи {replace}\nAdd one.").noTask, "Add one.")
        XCTAssertEqual(try over(base, "# Without a task {drop}").noTask, "")
        // One over a dropped one speaks again.
        XCTAssertEqual(try over(try over(base, "# Without a task {drop}"), "# Without a task\nAsk.").noTask, "Ask.")
    }

    func testWhatIsWrongIsSaidAndSkipped() throws {
        let base = try full("# Without a task\nOffer one.\n")
        let cases: [(String, String?, String)] = [
            ("# Without a task {replace, drop}\nX", "Offer one.", "do not go together"),
            ("# Without a task {replace}", "Offer one.", "no text to replace with"),
            ("# Without a task {drop}\nX", "", "its text is ignored"),
            ("# Without a task {replace, loud}\nX", "X", "Unknown tag \"loud\""),
            ("# Without a task {replace}\nX\n# Без задачи\nY", "X", "described twice"),
            ("# Without a task {replace}\nX\n## Build {id: build}\nY", "X", "has no sections"),
        ]
        for (section, expected, warning) in cases {
            let workflow = try over(base, section)
            XCTAssertEqual(workflow.noTask, expected, section)
            XCTAssertEqual(workflow.warnings.count, 1, "\(section): \(workflow.warnings)")
            XCTAssertTrue(workflow.warnings.first?.message.contains(warning) == true, "\(workflow.warnings)")
            XCTAssertEqual(workflow.cycles[.task]?.stages.map(\.text), ["Do it."], section)
        }
    }

    func testATextTooLongIsCutAtAWord() throws {
        let long = String(repeating: "слово ", count: 400)
        for workflow in [
            try full("# Without a task\n\(long)\n"),
            try over(try full("# Without a task\nOffer one.\n"), "# Without a task\n\(long)"),
        ] {
            let text = try XCTUnwrap(workflow.noTask)
            XCTAssertLessThanOrEqual(text.count, TrackerNoTask.longest)
            XCTAssertTrue(text.hasSuffix("слово…"), String(text.suffix(20)))
            XCTAssertEqual(workflow.warnings.count, 1)
        }
    }

    func testItIsWrittenBackAsItWasRead() throws {
        for language in AppLanguage.Resolved.allCases {
            for section in ["# Without a task\nOffer one.\n\n\\# Not a heading\n", "# Without a task {drop}\n", ""] {
                let workflow = try full(section)
                let again = try TrackerWorkflow.parse(
                    TrackerWorkflowMarkdown.render(workflow, language: language, note: nil)).get()
                XCTAssertEqual(again.noTask, workflow.noTask, "\(language): \(section)")
                XCTAssertEqual(again.warnings, [], "\(language): \(section)")
            }
        }
    }
}
