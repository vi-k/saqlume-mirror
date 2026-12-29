import Foundation
import XCTest
@testable import SaqlumeCore

final class TrackerWorkflowMarkdownTests: XCTestCase {
    private func standard(_ language: AppLanguage.Resolved) throws -> TrackerWorkflow {
        try TrackerWorkflow.parse(TrackerWorkflowStandard.copyText(language)).get()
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
                    "\($0.limits)", $0.acceptName ?? "",
                ]
            }
        }
        for (kind, cycle) in a.cycles {
            let other = b.cycles[kind]
            XCTAssertEqual(shape(cycle), shape(other), "\(kind)", file: file, line: line)
            XCTAssertEqual(cycle.events, other?.events, "\(kind)", file: file, line: line)
        }
    }

    // Task 424: a written file keeps the list of types of its task heading,
    // with stages or without.
    func testTheTypesOfTheTaskHeadingAreWritten() throws {
        let post = TrackerTypeKey(rawValue: "post")!
        for (language, heading) in [(AppLanguage.Resolved.ru, "# Задача"), (.en, "# Task")] {
            let staged = try TrackerWorkflow.parse("# Task {types: post feature}\n## A {id: a, gate}\n").get()
            let text = TrackerWorkflowMarkdown.render(staged, language: language, note: nil)
            XCTAssertTrue(text.contains(heading + " {types: post feature}\n"), text)
            let back = try TrackerWorkflow.parse(text).get()
            XCTAssertEqual(back.offered, [post, .feature])
            assertSame(back, staged)

            let bare = try TrackerWorkflow.parse("# Task {types: post}\n# Epic\n## P {id: p, gate}\n").get()
            let written = TrackerWorkflowMarkdown.render(bare, language: language, note: nil)
            XCTAssertTrue(written.contains(heading + " {types: post}\n"), written)
            let read = try TrackerWorkflow.parse(written).get()
            XCTAssertEqual(read.offered, [post])
            XCTAssertNil(read.cycles[.task])
            assertSame(read, bare)
        }
        // No list, no tag.
        let plain = try TrackerWorkflow.parse("# Task\n## A {id: a, gate}\n").get()
        XCTAssertFalse(TrackerWorkflowMarkdown.render(plain, language: .en, note: nil).contains("types"))
    }

    // Task 424: a written file keeps the feature's sign and colour on its
    // task heading, beside the list or alone; a wrong one is not written.
    func testTheLookOfTheTaskHeadingIsWritten() throws {
        for (language, heading) in [(AppLanguage.Resolved.ru, "# Задача"), (.en, "# Task")] {
            let both = try TrackerWorkflow.parse(
                "# Task {types: feature bug, sign: pencil, colour: green}\n## A {id: a, gate}\n").get()
            let text = TrackerWorkflowMarkdown.render(both, language: language, note: nil)
            XCTAssertTrue(text.contains(heading + " {types: feature bug, sign: pencil, colour: green}\n"), text)
            let back = try TrackerWorkflow.parse(text).get()
            XCTAssertEqual(back.taskLook, both.taskLook)
            XCTAssertEqual(back.offered, both.offered)
            assertSame(back, both)

            let icon = try TrackerWorkflow.parse("# Task {sign: feature.png}\n## A {id: a, gate}\n").get()
            let written = TrackerWorkflowMarkdown.render(icon, language: language, note: nil)
            XCTAssertTrue(written.contains(heading + " {sign: feature.png}\n"), written)
            XCTAssertEqual(try TrackerWorkflow.parse(written).get().taskLook, icon.taskLook)
        }
        let wrong = try TrackerWorkflow.parse("# Task {sign: rocket, colour: sky}\n## A {id: a, gate}\n").get()
        XCTAssertTrue(
            TrackerWorkflowMarkdown.render(wrong, language: .en, note: nil).contains("# Task {colour: sky}\n"))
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
            XCTAssertTrue(text.contains(" {id: review, rounds: 3, limit: 4h, findings}\n"), "\(language)")
        }
    }

    // Task 256: a gate's `accept` is written back and read as it was.
    func testTheFormOfAcceptIsWrittenBack() throws {
        let workflow = try TrackerWorkflow.parse(
            """
            # Задача
            ## Ревью кода {id: code, gate, optional, accept: Кодревью, rounds: 2}
            ## Приёмка {id: acceptance, gate}
            """
        ).get()
        let text = TrackerWorkflowMarkdown.render(workflow, language: .ru, note: nil)
        XCTAssertTrue(text.contains("## Ревью кода {id: code, gate, optional, accept: Кодревью, rounds: 2}\n"), text)
        let read = try TrackerWorkflow.parse(text).get()
        XCTAssertEqual(read.warnings, workflow.warnings)
        XCTAssertEqual(
            TrackerAcceptance.phrase(number: 9, gate: .init("code", of: read.cycles[.task]), language: .ru),
            "#9 кодревью принимаю")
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
                 Сессии без задачи:  # Без задачи
                                     под ним — что ей сказать ещё; с {replace} —
                                     вместо прежнего («заводи задачу сразу»),
                                     с {drop} — не говорить ничего.
                 Имена сессий:       # Сессии {name: имя, field: ключ-поля}
                                     краткое имя проекта вместо папки и поля
                                     задачи, по которым зовут её сессию.
                 Другие репозитории: # Репозитории
                                     и под ним по строке на каждый:
                                     - ../папка {main: основная-ветка}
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

    /// Task 169: an addition's last stage whose code block runs to its
    /// file's end is written with the block closed, so the stages and
    /// events of the base after it read back as they were.
    func testAnOpenCodeBlockOfAStageIsClosedInTheFullFile() throws {
        let base = try standard(.ru)
        let body = "# Задача\n## Демо {id: demo, after: verify}\nСобери так:\n```sh\nmake demo"
        let composed = try TrackerWorkflowOverlay
            .parse(TrackerWorkflowDocument.extendsMark + "\n" + body).get().applied(to: base).get()
        let demo = try XCTUnwrap(composed.cycles[.task]?.stage("demo"))
        XCTAssertEqual(demo.text, "Собери так:\n```sh\nmake demo")
        let text = TrackerWorkflowMarkdown.render(composed, language: .ru, note: nil)
        let read = try TrackerWorkflow.parse(text).get()
        XCTAssertEqual(read.warnings, [])
        let cycle = try XCTUnwrap(read.cycles[.task])
        XCTAssertEqual(cycle.stage("demo")?.text, demo.text + "\n```")
        XCTAssertEqual(cycle.stages.map(\.id), composed.cycles[.task]?.stages.map(\.id))
        for stage in composed.cycles[.task]?.stages ?? [] where stage.id != "demo" {
            XCTAssertEqual(cycle.stage(stage.id)?.text, stage.text, stage.id)
        }
        XCTAssertEqual(cycle.events, composed.cycles[.task]?.events)
        XCTAssertEqual(read.cycles[.epic]?.stages.map(\.id), composed.cycles[.epic]?.stages.map(\.id))
    }

    /// Task 169: a type text with its code block open is written closed,
    /// and the type texts after it stay their own.
    func testAnOpenCodeBlockOfATypeTextIsClosedInTheFullFile() throws {
        let base = try standard(.ru)
        let body = "# Задача\n## Реализация {id: build}\n### Баг {type: bug}\nСлучай:\n```\nred"
        let composed = try TrackerWorkflowOverlay
            .parse(TrackerWorkflowDocument.extendsMark + "\n" + body).get().applied(to: base).get()
        let build = try XCTUnwrap(composed.cycles[.task]?.stage("build"))
        let bug = try XCTUnwrap(build.typeTexts[.bug])
        XCTAssertTrue(bug.hasSuffix("Случай:\n```\nred"), bug)
        XCTAssertGreaterThan(build.typeTexts.count, 1)
        let text = TrackerWorkflowMarkdown.render(composed, language: .ru, note: nil)
        let read = try TrackerWorkflow.parse(text).get()
        let readBuild = try XCTUnwrap(read.cycles[.task]?.stage("build"))
        XCTAssertEqual(readBuild.typeTexts[.bug], bug + "\n```")
        for (type, typed) in build.typeTexts where type != .bug {
            XCTAssertEqual(readBuild.typeTexts[type], typed, type.rawValue)
        }
        XCTAssertEqual(readBuild.text, build.text)
        XCTAssertEqual(read.cycles[.task]?.stages.map(\.id), composed.cycles[.task]?.stages.map(\.id))
        XCTAssertEqual(read.cycles[.task]?.events, composed.cycles[.task]?.events)
    }

    /// Task 169, by the way: an opening comment mark a text keeps as text,
    /// with no closing mark after it in its own file, must not take a
    /// closing mark of a later text in the full file for its end.
    func testAnOpenCommentMarkDoesNotSwallowTheStagesAfterIt() throws {
        let base = try TrackerWorkflow.parse("# Task\n## Build {id: build, gate}\nArrows --> point on.\n").get()
        let addition = TrackerWorkflowDocument.extendsMark + "\n# Task\n## Note {id: note, before: build}\nKeep <!-- this\n"
        let composed = try TrackerWorkflowOverlay.parse(addition).get().applied(to: base).get()
        XCTAssertEqual(composed.cycles[.task]?.stages.map(\.id), ["note", "build"])
        XCTAssertEqual(composed.cycles[.task]?.stage("note")?.text, "Keep <!-- this")
        let text = TrackerWorkflowMarkdown.render(composed, language: .en, note: nil)
        let read = try TrackerWorkflow.parse(text).get()
        XCTAssertEqual(read.cycles[.task]?.stages.map(\.id), ["note", "build"], text)
        // The opening mark is written as Markdown shows it, and nothing
        // after it changes.
        XCTAssertEqual(read.cycles[.task]?.stage("note")?.text, "Keep <!\\-- this")
        XCTAssertEqual(read.cycles[.task]?.stage("build")?.text, "Arrows --> point on.")
    }

    /// Task 169's review, round 3: an addition's text after a base's that
    /// leaves a code block open is its own: its closed example stays code,
    /// in the order as composed and in the file written of it.
    func testAnAdditionAfterAnOpenCodeBlockStaysItsOwn() throws {
        let base = try TrackerWorkflow.parse("# Task\n## Build {id: build, gate}\n```\nopen\n").get()
        let addition = TrackerWorkflowDocument.extendsMark
            + "\n# Task\n## Build {id: build}\n```\n## Example {id: example, gate}\n```\n"
        let composed = try TrackerWorkflowOverlay.parse(addition).get().applied(to: base).get()
        XCTAssertEqual(
            composed.cycles[.task]?.stage("build")?.text,
            "```\nopen\n```\n\n```\n## Example {id: example, gate}\n```")
        let text = TrackerWorkflowMarkdown.render(composed, language: .en, note: nil)
        let read = try TrackerWorkflow.parse(text).get()
        XCTAssertEqual(read.cycles[.task]?.stages.map(\.id), ["build"], text)
    }

    /// Task 169's review, round 3: a name as long as a name may be, with a
    /// `<!--` the file writes escaped, still reads back.
    func testANameAtItsLongestWithAnOpenCommentMarkReadsBack() throws {
        let name = String(repeating: "a", count: 55) + " <!--"
        XCTAssertEqual(name.count, TrackerWorkflow.longestName)
        let workflow = try TrackerWorkflow.parse("# Task\n## \(name) {id: build, gate}\nB.\n").get()
        let text = TrackerWorkflowMarkdown.render(workflow, language: .en, note: nil)
        let read = try TrackerWorkflow.parse(text).get()
        XCTAssertEqual(read.cycles[.task]?.stage("build")?.name, String(repeating: "a", count: 55) + " <!\\--")
        // A name longer than that as shown is still too long.
        if case .success = TrackerWorkflow.parse("# Task\n## a\(name) {id: build, gate}\nB.\n") {
            XCTFail("a name of 61 characters as shown reads")
        }
    }

    /// Task 169's review, round 2: a `<!--` in a stage's name is written
    /// escaped too, so a `-->` after it in the file takes no tags away.
    func testAnOpenCommentMarkInAStageNameKeepsItsTags() throws {
        let base = try TrackerWorkflow.parse(
            "Keep <!-- example\n# Task\n## Build <!-- example {id: build, gate}\nBuild.\n").get()
        XCTAssertEqual(base.cycles[.task]?.stage("build")?.name, "Build <!-- example")
        let addition = TrackerWorkflowDocument.extendsMark + "\n# Task\n## Build {id: build}\nArrow --> stays.\n"
        let composed = try TrackerWorkflowOverlay.parse(addition).get().applied(to: base).get()
        let text = TrackerWorkflowMarkdown.render(composed, language: .en, note: nil)
        let read = try TrackerWorkflow.parse(text).get()
        let build = try XCTUnwrap(read.cycles[.task]?.stage("build"))
        XCTAssertEqual(build.name, "Build <!\\-- example")
        XCTAssertTrue(build.gate)
        XCTAssertEqual(build.text, "Build.\n\nArrow --> stays.")
    }

    /// Task 169's review, round 2: a file written from what the written
    /// file reads is the same file, its type sections grouped as before.
    func testAFileWrittenFromItsOwnReadingIsTheSame() throws {
        let workflow = try TrackerWorkflow.parse(
            "# Task\n## Build {id: build, gate}\nB.\n### Bug {type: bug}\nKeep <!\\-- this\n"
                + "### Feature {type: feature}\nKeep <!-- this\n").get()
        let once = TrackerWorkflowMarkdown.render(workflow, language: .en, note: nil)
        let twice = TrackerWorkflowMarkdown.render(try TrackerWorkflow.parse(once).get(), language: .en, note: nil)
        XCTAssertEqual(twice, once)
        XCTAssertEqual(once.components(separatedBy: "{type:").count, 2, once)
    }

    /// Task 169's review, finding 1: a closing mark inside a code block
    /// after a kept opening mark ends no comment, and the code stays.
    func testAnOpenCommentMarkLeavesACodeBlockAfterItAlone() throws {
        let base = try TrackerWorkflow.parse(
            "# Task\n## Build {id: build, gate}\nRun:\n```text\n-->\n```\nUse `-->`.\n").get()
        let addition = TrackerWorkflowDocument.extendsMark + "\nKeep <!-- this\n# Task\n"
        let composed = try TrackerWorkflowOverlay.parse(addition).get().applied(to: base).get()
        XCTAssertTrue(composed.firstThing.hasSuffix("Keep <!-- this"), composed.firstThing)
        let text = TrackerWorkflowMarkdown.render(composed, language: .en, note: nil)
        let read = try TrackerWorkflow.parse(text).get()
        XCTAssertTrue(read.firstThing.hasSuffix("Keep <!\\-- this"), read.firstThing)
        XCTAssertEqual(read.cycles[.task]?.stage("build")?.text, "Run:\n```text\n-->\n```\nUse `-->`.")
    }

    /// Task 169's review, finding 5: one type's text joined of the base's
    /// and the addition's keeps both, though together they look like a
    /// comment.
    func testATypeTextJoinedOfTwoFilesKeepsItsMarks() throws {
        let base = try TrackerWorkflow.parse(
            "# Task\n## Build {id: build, gate}\nBuild.\n### Feature {type: feature}\nKeep <!-- this\n").get()
        let addition = TrackerWorkflowDocument.extendsMark
            + "\n# Task\n## Build {id: build}\n### Feature {type: feature}\nArrows --> point on.\n"
        let composed = try TrackerWorkflowOverlay.parse(addition).get().applied(to: base).get()
        // Joined, the base's part is said as its own file says it (round 3).
        XCTAssertEqual(
            composed.cycles[.task]?.stage("build")?.typeTexts[.feature], "Keep <!\\-- this\n\nArrows --> point on.")
        let text = TrackerWorkflowMarkdown.render(composed, language: .en, note: nil)
        let read = try TrackerWorkflow.parse(text).get()
        XCTAssertEqual(
            read.cycles[.task]?.stage("build")?.typeTexts[.feature], "Keep <!\\-- this\n\nArrows --> point on.")
    }

    /// Task 169's review, finding 2: a type section several types share,
    /// its code block left open, is still written once: each type on its
    /// own would make the file longer than a file may be.
    func testASharedTypeTextWithAnOpenBlockIsWrittenOnce() throws {
        let body = String(repeating: "a", count: 24_000)
        let workflow = try TrackerWorkflow.parse(
            "# Task\n## Build {id: build, gate}\nBuild.\n### All {type: feature bug debt}\n```\n" + body + "\n").get()
        XCTAssertEqual(workflow.cycles[.task]?.stage("build")?.typeTexts.count, 3)
        let text = TrackerWorkflowMarkdown.render(workflow, language: .en, note: nil)
        XCTAssertLessThan(text.utf8.count, TrackerWorkflow.maximumBytes)
        let read = try TrackerWorkflow.parse(text).get()
        XCTAssertEqual(read.cycles[.task]?.stage("build")?.typeTexts[.bug], "```\n" + body + "\n```")
    }

    // MARK: - Additions to a reviewer's brief (task 388)

    func testABriefSectionIsWrittenBackAndReadsAsItWas() throws {
        let workflow = try TrackerWorkflow.parse(
            """
            # Task
            ## Review {id: review, rounds: 3, findings}
            Review it.
            ### Bug {type: bug}
            Red first.
            ### Mine {brief}
            Read the bar.
            ### His {judge}
            Judge by the bar.
            ### Who {agents}
            reviewer: codex gpt-6 high, claude
            writes: ~/fvm
            ## Accept {id: accept, gate}
            """
        ).get()
        for language in [AppLanguage.Resolved.en, .ru] {
            let text = TrackerWorkflowMarkdown.render(workflow, language: language, note: nil)
            XCTAssertEqual(occurrences("Read the bar.", in: text), 1, text)
            XCTAssertTrue(text.contains(language == .ru ? "### Задание ревьюеру {brief}" : "### Reviewer's brief {brief}"), text)
            let read = try TrackerWorkflow.parse(text).get()
            XCTAssertEqual(read.cycles[.task]?.stage("review")?.brief, "Read the bar.")
            XCTAssertTrue(text.contains(language == .ru ? "### Задание судье {judge}" : "### Judge's brief {judge}"), text)
            XCTAssertEqual(read.cycles[.task]?.stage("review")?.judge, "Judge by the bar.")
            XCTAssertTrue(text.contains(language == .ru ? "### Кто ревьюит {agents}" : "### Who reviews {agents}"), text)
            XCTAssertEqual(read.cycles[.task]?.stage("review")?.agents, workflow.cycles[.task]?.stage("review")?.agents)
            XCTAssertEqual(read.cycles[.task]?.stage("review")?.agents.writes, ["~/fvm"])
            assertSame(read, workflow)
        }
    }

    // Task 425: show_effective writes a type's fields after its intro as
    // the sections that declare them, and they read back the same.
    func testEffectiveTypeSectionWritesItsFields() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("protocol/fixtures/tracker-type-fields.json"))
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let typeFile = try XCTUnwrap(object["type_file"] as? String)
        let post = TrackerTypeKey(rawValue: "post")!
        let file = try TrackerTypeFile.parse(typeFile, key: post).get()
        guard case .full(let workflow) = file.document else { return XCTFail("not a full file") }
        let owned = TrackerTypeField(
            key: "note", name: "Заметка", kind: .text, options: [], important: false, owner: true,
            hint: "", line: 0)
        let fields = file.fields + [owned]
        for language in AppLanguage.Resolved.allCases {
            let text = TrackerWorkflowMarkdown.typeSection(
                name: "Пост", key: post, from: [nil], intro: file.intro, fields: fields,
                cycle: workflow.cycles[.task], problem: nil, language: language)
            XCTAssertTrue(text.contains("### День выхода {field: day, date, important}\n"), text)
            XCTAssertTrue(text.contains("### Каналы {field: channels, choices, important}\n- ru: ru\n"), text)
            XCTAssertTrue(text.contains("{field: note, text, owner}"), text)
            let read = try TrackerTypeFile.parse(text, key: post).get()
            func shape(_ field: TrackerTypeField) -> [String] {
                [
                    field.key, field.name, field.kind.rawValue, "\(field.options)", "\(field.important)", "\(field.owner)",
                    field.hint,
                ]
            }
            XCTAssertEqual(read.fields.map(shape), fields.map(shape), "\(language)")
            XCTAssertFalse(read.intro.contains("{field:"), read.intro)
            XCTAssertTrue(read.intro.contains("Задача здесь — один пост."), read.intro)
        }
    }
}
