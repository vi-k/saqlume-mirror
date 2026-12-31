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
        for word in ["before your first edit", "describe_tracker", "suggestions", "trifle"] {
            XCTAssertTrue(en.contains(word), word)
        }
        for word in ["до первой правки", "describe_tracker", "suggestions", "Пустяк"] {
            XCTAssertTrue(ru.contains(word), word)
        }
    }

    /// An addition is cut to `longest` with the standard's text before it, so
    /// a standard that grows takes the last words of an addition that fitted
    /// (task 657). These are the lengths of the first text, of task 612.
    func testTheStandardLeavesAnAdditionItsRoom() throws {
        for (language, length) in [(AppLanguage.Resolved.en, 1_027), (.ru, 951)] {
            let base = TrackerWorkflowStandard.workflow(language)
            XCTAssertLessThanOrEqual(try XCTUnwrap(base.noTask).count, length, "\(language)")
            // The longest that fitted: the rest, less the empty line between.
            let room = TrackerNoTask.longest - length - 2
            let own = String(repeating: "a", count: room - 4) + " end"
            let workflow = try over(base, "# Without a task\n" + own + "\n")
            XCTAssertTrue(try XCTUnwrap(workflow.noTask).hasSuffix(own), "\(language)")
            XCTAssertEqual(workflow.warnings, [], "\(language)")
        }
    }

    /// The answers are named by what they mean, and the session writes them as
    /// the owner writes: given ready, they stood out among its other
    /// suggestions, capitals over an owner who uses none (task 657). The words
    /// for a deferred task alone are an example, one the desk counts.
    func testTheAnswersAreInTheOwnersManner() throws {
        let en = try XCTUnwrap(TrackerWorkflowStandard.workflow(.en).noTask)
        let ru = try XCTUnwrap(TrackerWorkflowStandard.workflow(.ru).noTask)
        for ready in ["\"Add a task\"", "\"Take #N\"", "\"Do it without a task\""] {
            XCTAssertFalse(en.contains(ready), ready)
        }
        for ready in ["«Заведи задачу»", "«Возьми #N»", "«Делай без задачи»"] {
            XCTAssertFalse(ru.contains(ready), ready)
        }
        for (text, manner, back) in [
            (en, "their words, their capitals or none", "#N back into the plan"),
            (ru, "его словами, с прописной или со строчной", "#N верни в план"),
        ] {
            let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            XCTAssertTrue(line.contains(manner), manner)
            XCTAssertTrue(line.contains(back), back)
            let said = back.replacingOccurrences(of: "#N", with: "#7")
            XCTAssertEqual(TrackerDesk.plainOrder(said), [7])
            XCTAssertEqual(TrackerDesk.plainOrder(said.uppercased()), [7])
        }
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
