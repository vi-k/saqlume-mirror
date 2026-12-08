import Foundation
import XCTest
@testable import SaqlumeCore

final class TrackerWorkflowMarkdownTests: XCTestCase {
    private func standard(_ language: AppLanguage.Resolved) throws -> TrackerWorkflow {
        try TrackerWorkflow.parse(TrackerWorkflowStandard.text(language)).get()
    }

    /// Everything but `line` and `warnings`, which point into another file.
    private func assertSame(
        _ a: TrackerWorkflow, _ b: TrackerWorkflow, file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(a.version, b.version, file: file, line: line)
        XCTAssertEqual(a.firstThing, b.firstThing, file: file, line: line)
        XCTAssertEqual(a.releases, b.releases, file: file, line: line)
        XCTAssertEqual(Set(a.cycles.keys), Set(b.cycles.keys), file: file, line: line)
        func shape(_ cycle: TrackerCycle?) -> [[String]] {
            (cycle?.stages ?? []).map {
                [
                    $0.id, $0.name, "\($0.gate)", "\($0.gateOnEntry)", "\($0.optional)", $0.text,
                    "\($0.except.map(\.rawValue).sorted())",
                    "\($0.typeTexts.map { "\($0.key.rawValue): \($0.value)" }.sorted())",
                    "\($0.limits)",
                ]
            }
        }
        for (kind, cycle) in a.cycles {
            let other = b.cycles[kind]
            XCTAssertEqual(shape(cycle), shape(other), "\(kind)", file: file, line: line)
            XCTAssertEqual(cycle.events, other?.events, "\(kind)", file: file, line: line)
        }
    }

    func testTheStandardRendersBackToItself() throws {
        for language in AppLanguage.Resolved.allCases {
            let base = try standard(language)
            let text = TrackerWorkflowMarkdown.render(base, language: language, note: "x")
            XCTAssertTrue(text.hasSuffix("\n") && !text.hasSuffix("\n\n"))
            assertSame(try TrackerWorkflow.parse(text).get(), base)
        }
    }

    func testTheLimitsAreWrittenBack() throws {
        for language in AppLanguage.Resolved.allCases {
            let text = TrackerWorkflowMarkdown.render(
                try standard(language), language: language, note: nil)
            XCTAssertTrue(text.contains(" {id: review, rounds: 3, limit: 2h}\n"), "\(language)")
        }
    }

    func testAComposedWorkflowRendersBackToItself() throws {
        let base = try standard(.ru)
        let body = """
            # Задача
            ## Взгляд {id: review, replace}
            ## Проба {id: trial, drop}
            ## Демо {id: demo, after: verify}
            ## Разведка {id: scout, before: requirements}
            ## Требования {id: requirements, except: bug debt}
            ## Реализация {id: build}
            ### Баг {type: bug}
            Сначала красный случай.
            ### Техдолг {type: debt}
            Поведение не меняется.
            """
        let composed = try TrackerWorkflowOverlay
            .parse(TrackerWorkflowDocument.extendsMark + "\n" + body).get().applied(to: base).get()
        // Task 104: both marks are written back and read as they were.
        XCTAssertEqual(composed.cycles[.task]?.stage("requirements")?.except, [.bug, .debt])
        XCTAssertEqual(composed.cycles[.task]?.stage("build")?.typeTexts.count, 2)
        let text = TrackerWorkflowMarkdown.render(composed, language: .ru, note: nil)
        XCTAssertTrue(text.contains("{id: requirements, gate, optional, except: bug debt}"), text)
        // The standard's text for a bug, then the addition's.
        XCTAssertTrue(text.contains("### Баг {type: bug}\nНачни со случая"), text)
        XCTAssertTrue(text.contains("зелёный.\n\nСначала красный случай.\n"), text)
        assertSame(try TrackerWorkflow.parse(text).get(), composed)
    }

    func testTheTemplateChangesNothing() throws {
        for language in AppLanguage.Resolved.allCases {
            let base = try standard(language)
            for forProject in [true, false] {
                let text = TrackerWorkflowMarkdown.overlayTemplate(
                    over: base, forProject: forProject, language: language)
                guard case .overlay(let overlay) = try TrackerWorkflowDocument.parse(text).get()
                else { return XCTFail("not an addition") }
                let applied = try overlay.applied(to: base).get()
                XCTAssertEqual(applied.warnings, [], "\(language) \(forProject)")
                assertSame(applied, base)
            }
        }
    }

    func testAClosingMarkInAStageNameStaysInsideTheHint() throws {
        let base = try TrackerWorkflow.parse(
            "# Task\n## A --> B {id: a}\n## C {id: c, gate}\n").get()
        let template = TrackerWorkflowMarkdown.overlayTemplate(
            over: base, forProject: true, language: .en)
        guard case .overlay(let overlay) = try TrackerWorkflowDocument.parse(template).get()
        else { return XCTFail("not an addition") }
        XCTAssertEqual(try overlay.applied(to: base).get().firstThing, base.firstThing)
        XCTAssertEqual(try overlay.applied(to: base).get().warnings, [])
    }

    func testTheTemplateHintNamesRealStages() throws {
        let template = TrackerWorkflowMarkdown.overlayTemplate(
            over: try standard(.ru), forProject: true, language: .ru)
        let expected = """
            <!-- saqlume-workflow: extends -->
            <!-- Дополнение к общему порядку работы. Агенты этот комментарий не видят.
                 Всё, о чём файл молчит, берётся из общего порядка, и его правки
                 приходят сюда сами. Пустой раздел ничего не меняет.

                 Дописать к этапу:   текст под его заголовком.
                 Заменить этап:      ## Проверка {id: verify, replace}
                                     и под ним новый текст целиком.
                 Убрать этап:        ## Проба {id: trial, drop}
                 Новый этап:         ## Демо {id: demo, after: build}
                 Новый первый этап:  ## Разведка {id: scout, before: requirements}
                 Этапа нет у типа:   ## Требования {id: requirements, except: bug}
                 Текст для типа:     ### Баг {type: bug}
                                     под заголовком этапа, а под ним — текст
                                     для задач этого типа.
                 Ключ (id) — строчная латиница, цифры и дефис. -->

            # Задача

            ## Требования {id: requirements}
            """
        XCTAssertTrue(template.hasPrefix(expected), template)

        // Stages a, b {gate}: every example falls back to a, the first.
        let small = try TrackerWorkflow.parse("# Task\n## A {id: a}\n## B {id: b, gate}").get()
        let text = TrackerWorkflowMarkdown.overlayTemplate(
            over: small, forProject: true, language: .en)
        let examples = text.components(separatedBy: "\n").filter {
            $0.hasPrefix("     ") && $0.contains("## ") && $0.contains("{id:")
        }
        XCTAssertEqual(examples.count, 5, examples.joined(separator: "\n"))
        XCTAssertTrue(examples[0].hasSuffix("## A {id: a, replace}"))
        XCTAssertTrue(examples[1].hasSuffix("## A {id: a, drop}"))
        XCTAssertTrue(examples[2].hasSuffix("## Demo {id: demo, after: a}"))
        XCTAssertTrue(examples[3].hasSuffix("## Scout {id: scout, before: a}"))
        // The last stage is every type's: the example leaves out a, not b.
        XCTAssertTrue(examples[4].hasSuffix("## A {id: a, except: bug}"))
        // The type section's example ends its line, so the line copied whole
        // is a type section (review of task 104, finding 10).
        let typed = try XCTUnwrap(
            text.components(separatedBy: "\n").first { $0.contains("{type: bug}") })
        let copied = typed.drop { $0 != "#" }
        XCTAssertEqual(copied, "### Bug {type: bug}")
        let read = try TrackerWorkflow.parse("# Task\n## A {id: a}\n\(copied)\nRed.\n## B {gate}").get()
        XCTAssertEqual(read.cycles[.task]?.stage("a")?.typeTexts, [.bug: "Red."])
        let hint = text.components(separatedBy: "\n\n# Task")[0]
        for key in ["review", "trial", "verify", "requirements"] {
            XCTAssertFalse(hint.contains(key), key)
        }
        // The skeleton still lists both stages.
        XCTAssertTrue(text.contains("## B {id: b}"))
    }

    // MARK: - Texts several types share (task 161)

    private func occurrences(_ part: String, in text: String) -> Int {
        text.components(separatedBy: part).count - 1
    }

    func testATextEveryTypeSharesIsWrittenOnce() throws {
        let workflow = try TrackerWorkflow.parse(
            """
            # Task
            ## Build {id: build, gate}
            Do it.
            ### Shared {type: feature bug debt}
            One rule for all.
            """
        ).get()
        let text = TrackerWorkflowMarkdown.render(workflow, language: .en, note: nil)
        XCTAssertEqual(occurrences("One rule for all.", in: text), 1, text)
        XCTAssertTrue(
            text.contains("### Feature, Bug, Debt {type: feature bug debt}\nOne rule for all."),
            text)
        assertSame(try TrackerWorkflow.parse(text).get(), workflow)
    }

    func testASharedBeginningComesOutOnceBeforeAType_sOwnText() throws {
        let shared = String(repeating: "A long rule every type keeps. ", count: 40)
        let workflow = try TrackerWorkflow.parse(
            """
            # Task
            ## Build {id: build, gate}
            Do it.
            ### Shared {type: feature bug debt}
            \(shared)

            Second paragraph for all.
            ### Bug {type: bug}
            Start with a red case.
            """
        ).get()
        let text = TrackerWorkflowMarkdown.render(workflow, language: .en, note: nil)
        XCTAssertEqual(occurrences(shared, in: text), 1, text)
        XCTAssertEqual(occurrences("Second paragraph for all.", in: text), 1, text)
        XCTAssertTrue(
            text.contains(
                "Second paragraph for all.\n\n### Bug {type: bug}\nStart with a red case.\n"),
            text)
        assertSame(try TrackerWorkflow.parse(text).get(), workflow)
    }

    func testTypesWithTheSameWholeTextShareASection() throws {
        let workflow = try TrackerWorkflow.parse(
            """
            # Task
            ## Build {id: build, gate}
            ### Feature {type: feature debt}
            Keep the behaviour.
            ### Bug {type: bug}
            Start with a red case.
            """
        ).get()
        let text = TrackerWorkflowMarkdown.render(workflow, language: .ru, note: nil)
        XCTAssertTrue(text.contains("### Фича, Техдолг {type: feature debt}\nKeep the behaviour."), text)
        XCTAssertTrue(text.contains("### Баг {type: bug}\nStart with a red case."), text)
        assertSame(try TrackerWorkflow.parse(text).get(), workflow)
    }

    /// A shared beginning that would cut a code block in two is not taken
    /// out: the texts are written whole, and read back as they were.
    func testABeginningThatCutsACodeBlockIsNotTakenOut() throws {
        let workflow = try TrackerWorkflow.parse(
            """
            # Task
            ## Build {id: build, gate}
            ### Feature {type: feature}
            ```
            same

            feature
            ```
            ### Bug {type: bug}
            ```
            same

            bug
            ```
            """
        ).get()
        XCTAssertEqual(workflow.cycles[.task]?.stage("build")?.typeTexts.count, 2)
        let text = TrackerWorkflowMarkdown.render(workflow, language: .en, note: nil)
        assertSame(try TrackerWorkflow.parse(text).get(), workflow)
        XCTAssertFalse(text.contains("{type: feature bug}"), text)
    }

    func testARestTwoTypesShareComesOutOnce() throws {
        let workflow = try TrackerWorkflow.parse(
            """
            # Task
            ## Build {id: build, gate}
            ### Common {type: feature bug debt}
            Read this.
            ### Keep {type: feature debt}
            Keep this.
            ### Fix {type: bug}
            Fix this.
            """
        ).get()
        let text = TrackerWorkflowMarkdown.render(workflow, language: .en, note: nil)
        XCTAssertEqual(occurrences("Read this.", in: text), 1, text)
        XCTAssertEqual(occurrences("Keep this.", in: text), 1, text)
        XCTAssertTrue(text.contains("### Feature, Debt {type: feature debt}\nKeep this."), text)
        assertSame(try TrackerWorkflow.parse(text).get(), workflow)
    }

    /// The review of task 161: when the shared beginning cannot be taken out
    /// on one stage, the types of one text still share a section on every
    /// stage, or the file grows past what a file may be.
    func testABeginningNotTakenOutStillWritesOneTextOnce() throws {
        let workflow = try TrackerWorkflow.parse(
            "# Task\n## Build {id: build}\n### Scripts {type: feature debt}\n"
                + "```sh\nset -eu\n\nmake full\n```\n### Bug {type: bug}\n"
                + "```sh\nset -eu\n\nmake fix\n```\n## End {id: end, gate}\n"
                + "### Checklist {type: feature bug debt}\n"
                + String(repeating: "Run the release checklist.\n", count: 900)
        ).get()
        let text = TrackerWorkflowMarkdown.render(workflow, language: .en, note: nil)
        XCTAssertEqual(occurrences("Run the release checklist.", in: text), 900)
        XCTAssertEqual(occurrences("make full", in: text), 1, text)
        XCTAssertTrue(text.contains("### Feature, Debt {type: feature debt}\n```sh"), text)
        assertSame(try TrackerWorkflow.parse(text).get(), workflow)
    }

    /// A file near the limit whose shared beginning is shorter than the
    /// heading it would take is written whole and still reads.
    func testABeginningThatWouldOutgrowTheLimitIsNotTakenOut() throws {
        let head = "# Task\n\n## Build {id: build, gate}\n\n### Feature {type: feature}\nGo.\n\n"
        let tail = "\n\n### Bug {type: bug}\nGo.\n\nFix.\n"
        let room = 65_530 - head.utf8.count - tail.utf8.count
        let rows = String(repeating: "Run all checks.\n", count: (room - 1) / 16)
        let source = head + rows + String(repeating: "x", count: room - rows.utf8.count) + tail
        let workflow = try TrackerWorkflow.parse(source).get()
        let text = TrackerWorkflowMarkdown.render(workflow, language: .en, note: nil)
        XCTAssertLessThanOrEqual(text.utf8.count, TrackerWorkflow.maximumBytes)
        assertSame(try TrackerWorkflow.parse(text).get(), workflow)
    }

    /// Two spellings of one letter are two texts: written as one, a file
    /// name in a command would change its bytes.
    func testTextsTheSameOnlyToTheEyeKeepTheirBytes() throws {
        let composed = "Check the fixture `caf\u{E9}.txt`."
        let decomposed = "Check the fixture `cafe\u{301}.txt`."
        let workflow = try TrackerWorkflow.parse(
            "# Task\n## Build {id: build, gate}\n### Feature {type: feature}\n\(composed)\n"
                + "### Bug {type: bug}\n\(decomposed)\n"
        ).get()
        let text = TrackerWorkflowMarkdown.render(workflow, language: .en, note: nil)
        let read = try TrackerWorkflow.parse(text).get()
        let bug = try XCTUnwrap(read.cycles[.task]?.stage("build")?.typeTexts[.bug])
        XCTAssertEqual(Array(bug.utf8), Array(decomposed.utf8))
        let feature = try XCTUnwrap(read.cycles[.task]?.stage("build")?.typeTexts[.feature])
        XCTAssertEqual(Array(feature.utf8), Array(composed.utf8))
    }
}
