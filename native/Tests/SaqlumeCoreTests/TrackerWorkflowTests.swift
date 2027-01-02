import Foundation
import XCTest
@testable import SaqlumeCore

final class TrackerWorkflowTests: XCTestCase {
    private let example = """
        <!-- saqlume-workflow: 1 -->
        Первым делом: прочти правила проекта (AGENTS.md, CLAUDE.md) — проверки,
        ревью и уборку проект описывает там.

        # Задача

        ## Требования {id: requirements, gate, optional}
        Выясни у владельца, чего он хочет и зачем. …

        ## Дизайн {id: design, gate, optional}
        …

        ## План {id: plan, optional}
        …

        ## Реализация {id: build}
        …

        ## Проверка {id: verify}
        Прогони проверки проекта. …

        ## Проба {id: trial, optional}
        Попробуй работу сам на стенде или устройстве, как её встретит
        пользователь. …

        ## Ревью {id: review}
        Проверь свою работу ревью до сдачи. …

        ## Приёмка {id: acceptance, gate}
        Сдай работу владельцу и жди вердикта.

        ## Вернули {on: returned}
        …

        ## Закрыли {on: done}
        Убери за собой: worktree, ветку, временные файлы.

        ## Сняли {on: dropped}
        …

        # Эпик

        ## План {id: plan, gate}
        ## Работа {id: work}
        ## Итог {id: summary, gate}
        ## Закрыли {on: done}

        # Выпуск {releases: accumulate}

        ## Изменения {id: changes}
        ## Версия {id: version}
        ## Проверка {id: verify}
        ## Сборка {id: build}
        ## Проба {id: trial, optional}
        ## Приёмка {id: acceptance, gate}
        ## Публикация {id: publish}
        """

    private func parsed(_ text: String, file: StaticString = #filePath, line: UInt = #line)
        -> TrackerWorkflow
    {
        switch TrackerWorkflow.parse(text) {
        case .success(let workflow): return workflow
        case .failure(let issue):
            XCTFail("broken: \(issue)", file: file, line: line)
            return TrackerWorkflow(
                version: nil, firstThing: "", cycles: [:], releases: .none, warnings: [], noTask: nil)
        }
    }

    private func broken(_ text: String, file: StaticString = #filePath, line: UInt = #line)
        -> TrackerWorkflowIssue?
    {
        switch TrackerWorkflow.parse(text) {
        case .success:
            XCTFail("expected a broken file", file: file, line: line)
            return nil
        case .failure(let issue): return issue
        }
    }

    func testTheExampleOfTheDesignParses() {
        let workflow = parsed(example)
        XCTAssertEqual(workflow.version, 1)
        XCTAssertEqual(
            workflow.firstThing,
            "Первым делом: прочти правила проекта (AGENTS.md, CLAUDE.md) — проверки,\nревью и уборку проект описывает там.")
        XCTAssertEqual(workflow.releases, .accumulate)
        XCTAssertEqual(workflow.warnings, [])
        let task = workflow.cycles[.task]!
        XCTAssertEqual(
            task.stages.map(\.id),
            ["requirements", "design", "plan", "build", "verify", "trial", "review", "acceptance"])
        XCTAssertEqual(task.stage("requirements")?.gate, true)
        XCTAssertEqual(task.stage("requirements")?.optional, true)
        XCTAssertEqual(task.stage("plan")?.gate, false)
        XCTAssertEqual(task.stage("plan")?.optional, true)
        XCTAssertEqual(task.stage("acceptance")?.gate, true)
        XCTAssertEqual(task.stage("acceptance")?.optional, false)
        XCTAssertEqual(task.stage("acceptance")?.name, "Приёмка")
        XCTAssertEqual(task.stage("acceptance")?.text, "Сдай работу владельцу и жди вердикта.")
        XCTAssertEqual(task.stage("requirements")?.line, 7)
        XCTAssertEqual(task.index(of: "build"), 3)
        XCTAssertEqual(task.last.id, "acceptance")
        XCTAssertEqual(Set(task.events.keys), [.returned, .done, .dropped])
        XCTAssertEqual(
            task.events[.done], "Убери за собой: worktree, ветку, временные файлы.")
        let epic = workflow.cycles[.epic]!
        XCTAssertEqual(epic.stages.map(\.id), ["plan", "work", "summary"])
        XCTAssertEqual(Set(epic.events.keys), [.done])
        XCTAssertEqual(
            workflow.cycles[.release]!.stages.map(\.id),
            ["changes", "version", "verify", "build", "trial", "acceptance", "publish"])
    }

    /// A section before the first cycle is nobody's: it does not act, and
    /// its line says so (task 503). An empty one loses nothing.
    func testASectionBeforeTheFirstCycleWarns() {
        let workflow = parsed(
            "First thing.\n## Демо {id: demo}\nПокажи.\n## Пустой\n## Готово {on: done}\nУбери.\n"
                + "## Ворота {gate}\n# Task\n## A {gate}\n# Epic\n## B\n")
        XCTAssertEqual(
            workflow.warnings,
            [("Демо", 2), ("Готово", 5), ("Ворота", 7)].map { name, line in
                TrackerWorkflowIssue(
                    line: line, message: "The section \"\(name)\" stands before the first cycle; skipped.")
            })
        XCTAssertEqual(workflow.firstThing, "First thing.")
        XCTAssertEqual(workflow.cycles[.task]?.stages.map(\.id), ["a"])
    }

    func testHeadingsAreFoundByTagOrByNameInEitherLanguage() {
        for heading in ["# Задача", "# Task", "# Работа {task}", "#  task  "] {
            let workflow = parsed("\(heading)\n## A {gate}\n")
            XCTAssertNotNil(workflow.cycles[.task], heading)
        }
        for heading in ["# Эпик", "# Epic", "# Дело {epic}"] {
            let workflow = parsed("# Task\n## A {gate}\n\(heading)\n## B\n")
            XCTAssertNotNil(workflow.cycles[.epic], heading)
        }
        for heading in ["# Выпуск", "# Release", "# Релиз {release}"] {
            let workflow = parsed(
                "# Task\n## A {gate}\n\(heading)\n## B {gate}\n## C\n")
            XCTAssertNotNil(workflow.cycles[.release], heading)
        }
        let workflow = parsed("# Task\n## A {gate}\n# Работа\n## B\n")
        XCTAssertEqual(workflow.cycles.count, 1)
        XCTAssertTrue(workflow.warnings.contains { $0.line == 3 })
    }

    func testAStageWithoutAnIdTakesTheSlugOfItsName() {
        let workflow = parsed("# Task\n## Code Review\n## Приёмка {gate}\n")
        let stages = workflow.cycles[.task]!.stages
        XCTAssertEqual(stages[0].id, "code-review")
        XCTAssertEqual(stages[1].id, TrackerSlug.make("Приёмка"))
        XCTAssertEqual(stages[1].name, "Приёмка")
    }

    func testTheSameIdInTwoCyclesIsFine() {
        let workflow = parsed(
            "# Task\n## Verify {id: verify}\n## Done {gate}\n"
                + "# Release\n## Verify {id: verify}\n## Ok {gate}\n## Go\n")
        XCTAssertNotNil(workflow.cycles[.task]?.stage("verify"))
        XCTAssertNotNil(workflow.cycles[.release]?.stage("verify"))
    }

    func testFencedHeadingsAndDeeperHeadingsStayInTheText() {
        let text = """
            # Task
            ## Work
            Before.
            ```
            ## Not a stage
            # Not a cycle
            ```
            ~~~
            ## Nor this
            ~~~
            ### Step
            After.
            ## Accept {gate}
            """
        let task = parsed(text).cycles[.task]!
        XCTAssertEqual(task.stages.map(\.id), ["work", "accept"])
        let body = task.stages[0].text
        XCTAssertTrue(body.contains("## Not a stage"))
        XCTAssertTrue(body.contains("## Nor this"))
        XCTAssertTrue(body.contains("### Step"))
        XCTAssertTrue(body.hasSuffix("After."))
        XCTAssertTrue(body.hasPrefix("Before."))
    }

    func testNoEpicCycleMeansEpicsWithoutStages() {
        let workflow = parsed("# Task\n## A {gate}\n")
        XCTAssertNil(workflow.cycles[.epic])
        XCTAssertFalse(workflow.warnings.isEmpty)
    }

    func testUnknownTagsWarnAndDoNotBreak() {
        let text = """
            # Task {releases: none, shiny}
            ## A {color: red, gate}
            ## Back {on: returned, gate}
            ## Strange {on: sideways}
            ## B {gate}
            """
        let workflow = parsed(text)
        XCTAssertEqual(workflow.cycles[.task]?.stages.map(\.id), ["a", "b"])
        let lines = Set(workflow.warnings.map(\.line))
        XCTAssertTrue(lines.isSuperset(of: [1, 2, 3, 4]), "\(lines)")
        XCTAssertNil(workflow.cycles[.task]?.stage("back"))
    }

    // `gate: entered` (task 121): a gate that holds only once entered. A gate
    // with another value warns and reads as a full gate: stricter, not
    // looser. `entered` alone is no tag.
    func testGateEnteredIsAGateThatHoldsOnEntry() {
        let text = """
            # Task
            ## A {id: a, gate: entered, optional}
            ## B {id: b, gate: sometimes, optional}
            ## C {id: c, entered}
            ## D {id: d, gate}
            ## E {id: e, gate: entered, gate: typo, optional}
            ## F {id: f, gate: typo, gate: entered, optional}
            ## G {id: g, gate, gate: entered, optional}
            """
        let workflow = parsed(text)
        let stages = workflow.cycles[.task]?.stages ?? []
        XCTAssertEqual(stages.map(\.gate), [true, true, false, true, true, true, true])
        // Any other gate tag on the heading makes the gate a full one, in
        // either order: the warning promises a gate (task 121's review).
        XCTAssertEqual(
            stages.map(\.gateOnEntry), [true, false, false, false, false, false, false])
        // Line 1: the file has no epic cycle.
        XCTAssertEqual(workflow.warnings.map(\.line), [3, 4, 6, 7, 1])
        XCTAssertEqual(
            workflow.warnings.first?.message,
            "The gate tag takes no value or entered; \"sometimes\" is read as a gate.")
        // Without gate there is nothing to hold on entry.
        XCTAssertFalse(
            TrackerStage(
                id: "x", name: "X", gate: false, optional: true, gateOnEntry: true, text: "",
                line: 1
            ).gateOnEntry)
    }

    func testNoReleaseSectionMeansNone() {
        XCTAssertEqual(parsed("# Task\n## A {gate}\n").releases, .none)
        let text = "# Task\n## A {gate}\n# Release {releases: none}\n## B {gate}\n## C\n"
        XCTAssertEqual(parsed(text).releases, .none)
    }

    func testNoTaskCycleIsBroken() {
        XCTAssertEqual(broken("# Epic\n## A\n")?.line, 1)
        XCTAssertEqual(broken("just text")?.line, 1)
    }

    func testACycleWithoutStagesIsBroken() {
        XCTAssertEqual(broken("# Task\n## A {gate}\n\n# Epic\ntext only\n")?.line, 4)
    }

    func testTwoSectionsOfOneCycleAreBroken() {
        XCTAssertEqual(broken("# Task\n## A {gate}\n# Задача\n## B {gate}\n")?.line, 3)
    }

    func testTheTaskCyclesLastStageMustBeAGate() {
        XCTAssertEqual(broken("# Task\n## A {gate}\n## B\n")?.line, 3)
    }

    func testTwoStagesWithOneIdInACycleAreBroken() {
        XCTAssertEqual(broken("# Task\n## A {id: x}\n## B {id: x, gate}\n")?.line, 3)
        XCTAssertEqual(broken("# Task\n## Same\n## Same {gate}\n")?.line, 3)
    }

    func testTwoSectionsOfOneEventInACycleAreBroken() {
        let text = "# Task\n## A {gate}\n## X {on: done}\n## Y {on: done}\n"
        XCTAssertEqual(broken(text)?.line, 4)
    }

    func testAReleaseNeedsAMandatoryGateBeforeItsLastStage() {
        let head = "# Task\n## A {gate}\n# Release\n"
        XCTAssertEqual(broken(head + "## B\n## C\n")?.line, 4)
        XCTAssertEqual(broken(head + "## B {gate, optional}\n## C\n")?.line, 4)
        XCTAssertEqual(broken(head + "## C\n")?.line, 3)
        _ = parsed(head + "## B {gate}\n## C\n")
    }

    func testAnEmptyIdIsBroken() {
        XCTAssertEqual(broken("# Task\n## A {id}\n## B {gate}\n")?.line, 2)
        XCTAssertEqual(broken("# Task\n## A {id: }\n## B {gate}\n")?.line, 2)
        XCTAssertEqual(broken("# Task\n## !!! {gate}\n")?.line, 2)
        XCTAssertEqual(broken("# Task\n## A {id: Not Valid}\n## B {gate}\n")?.line, 2)
    }

    func testLimitsAreEnforced() {
        let big = "# Task\n## A {gate}\n" + String(repeating: "x", count: 65_536)
        XCTAssertEqual(broken(big)?.line, 1)
        let edge = "# Task\n## A {gate}\n"
        _ = parsed(edge + String(repeating: "x", count: 65_536 - edge.utf8.count))

        func stages(_ count: Int) -> String {
            "# Task\n"
                + (1...count).map { "## S\($0)\(($0 == count) ? " {gate}" : "")\n" }.joined()
        }
        _ = parsed(stages(20))
        XCTAssertEqual(broken(stages(21))?.line, 22)

        let name60 = String(repeating: "n", count: 60)
        _ = parsed("# Task\n## \(name60) {id: a, gate}\n")
        let name61 = String(repeating: "n", count: 61)
        XCTAssertEqual(broken("# Task\n## \(name61) {id: a, gate}\n")?.line, 2)
    }

    func testTheVersionLineIsOptionalAndOnlyTheFirstLineCounts() {
        let plain = parsed("Hello.\n\n# Task\n## A {gate}\n")
        XCTAssertNil(plain.version)
        XCTAssertEqual(plain.firstThing, "Hello.")
        let late = parsed("Hello.\n<!-- saqlume-workflow: 3 -->\n# Task\n## A {gate}\n")
        XCTAssertNil(late.version)
        let lead = parsed("\n<!-- saqlume-workflow: 3 -->\n\n# Task\n## A {gate}\n")
        XCTAssertEqual(lead.version, 3)
        XCTAssertEqual(lead.firstThing, "")
    }

    func testCommentsDropOutOfTextsAndHideHeadings() {
        let text = """
            # Task

            ## Build {id: build}
            Do it. <!-- note -->
            <!--
            ## Fake {id: fake}
            still a comment
            -->
            ```
            <!-- kept -->
            ```

            ## Done {id: done, gate}
            Hand over.
            """
        let task = parsed(text).cycles[.task]!
        XCTAssertNil(task.stage("fake"))
        let build = task.stage("build")!
        XCTAssertFalse(build.text.contains("note"))
        XCTAssertTrue(build.text.contains("<!-- kept -->"))
        XCTAssertFalse(build.text.contains("still a comment"))
        XCTAssertEqual(task.stage("done")?.line, 13)
    }

    func testACommentInsideInlineCodeStaysText() {
        func body(_ line: String) -> String {
            parsed("# Task\n## Build {id: build, gate}\n\(line)\n").cycles[.task]!
                .stage("build")!.text
        }
        XCTAssertEqual(
            body("Do not leave `<!-- TODO -->` in the code."),
            "Do not leave `<!-- TODO -->` in the code.")
        XCTAssertEqual(body("`a` <!-- c --> `b`"), "`a`  `b`")
        XCTAssertEqual(body("an `open <!-- c --> tick"), "an `open  tick")
        XCTAssertEqual(body("``a ` <!-- c -->`` x <!-- d -->"), "``a ` <!-- c -->`` x")
    }

    func testManyUnclosedCommentsParse() {
        let text = "# Task\n## Build {id: build, gate}\n"
            + String(repeating: "<!-- x\n", count: 5_000)
        let workflow = parsed(text)
        XCTAssertEqual(workflow.cycles[.task]?.stage("build")?.text.isEmpty, false)
        XCTAssertEqual(workflow.warnings.filter { $0.message.hasPrefix("A comment") }.count, 5_000)
    }

    func testAnUnclosedCommentStaysText() {
        let workflow = parsed("Intro.\n<!-- forgot\n# Task\n## Build {id: build, gate}\nDo it.\n")
        XCTAssertTrue(workflow.firstThing.contains("<!-- forgot"))
        XCTAssertNotNil(workflow.cycles[.task]?.stage("build"))
        XCTAssertEqual(
            workflow.warnings.first,
            TrackerWorkflowIssue(
                line: 2, message: "A comment is not closed; it stays in the text."))
        XCTAssertEqual(workflow.warnings.count, 2)  // plus the missing epic cycle
    }

    func testTheVersionMarkIsReadBeforeCommentsGo() {
        XCTAssertEqual(parsed("<!-- saqlume-workflow: 3 -->\n# Task\n## A {gate}\n").version, 3)
        XCTAssertEqual(
            TrackerWorkflowScan("\n  <!-- saqlume-workflow: extends -->  \n# Task\n").mark,
            .extends(nil))
        XCTAssertEqual(
            TrackerWorkflowScan("<!-- saqlume-workflow: 3 -->\nHi\n# Task\n").mark, .version(3))
        XCTAssertEqual(
            TrackerWorkflowScan("<!-- saqlume-workflow: 3 -->\nHi\n# Task\n").preamble, ["Hi"])
    }

    func testAnExtendsFileIsNotAFullWorkflow() {
        let issue = broken("<!-- saqlume-workflow: extends -->\n# Task\n## A {gate}\n")
        XCTAssertEqual(issue?.line, 1)
        XCTAssertEqual(
            issue?.message, "The file extends another workflow; it is read over its base.")
    }

    // Task 424: `extends feature` is the mark of a type's file over another
    // type; a word off the key rule marks nothing and warns.
    func testTheExtendsMarkCarriesATypesKey() {
        XCTAssertEqual(
            TrackerWorkflowScan("<!-- saqlume-workflow: extends feature -->\n# Bug\n").mark,
            .extends(.feature))
        XCTAssertEqual(
            TrackerWorkflowScan("<!-- saqlume-workflow:   extends    post  -->\n").mark,
            .extends(TrackerTypeKey(rawValue: "post")!))
        let off = TrackerWorkflowScan("<!-- saqlume-workflow: extends Post! -->\n# Task\n")
        XCTAssertNil(off.mark)
        XCTAssertEqual(
            off.warnings,
            [TrackerWorkflowIssue(line: 1, message: "\"Post!\" is not a task type key; the line marks nothing.")])
    }

    // A key in the mark has a meaning in a type's own file alone: the
    // workflow file it marks is broken.
    func testAWorkflowFileExtendingATypeIsBroken() {
        let text = "<!-- saqlume-workflow: extends feature -->\n# Task\n## A {gate}\n"
        let read = TrackerWorkflowDocument.read(text)
        XCTAssertTrue(read.extends)
        guard case .failure(let issue) = read.document else { return XCTFail("read: \(read.document)") }
        XCTAssertEqual(issue.line, 1)
        XCTAssertEqual(
            issue.message,
            "The file extends the type feature; a type's base is named in the type's own file alone.")
        XCTAssertEqual(broken(text)?.message, "The file extends another workflow; it is read over its base.")
    }

    // Task 424: `types` on the task cycle's heading lists the project's
    // types in order; with it, the task cycle may have no stages, and then
    // the file has none to read.
    func testTheTypesOfATaskHeadingNeedNoStages() {
        let feature = TrackerTypeKey.feature
        let post = TrackerTypeKey(rawValue: "post")!
        let workflow = parsed("Вступление.\n\n# Задача {types: post feature}\n\n# Эпик\n## План {id: plan, gate}\n")
        XCTAssertEqual(workflow.offered, [post, feature])
        XCTAssertNil(workflow.cycles[.task])
        XCTAssertEqual(workflow.cycles[.epic]?.stages.map(\.id), ["plan"])
        XCTAssertEqual(workflow.firstThing, "Вступление.")
        XCTAssertEqual(workflow.warnings, [])

        let alone = parsed("# Task {types: post}\n")
        XCTAssertEqual(alone.offered, [post])
        XCTAssertEqual(alone.cycles.count, 0)

        // With stages the cycle reads as ever, and the list beside it.
        let staged = parsed("# Task {types: bug}\n## A {gate}\n")
        XCTAssertEqual(staged.offered, [.bug])
        XCTAssertEqual(staged.cycles[.task]?.stages.map(\.id), ["a"])
        XCTAssertNil(parsed(example).offered)
    }

    func testTheTypesTagWarnsOfWhatItCannotRead() {
        let workflow = parsed("# Task {types: post Post! none post FEATURE}\n# Epic\n## A {gate}\n")
        XCTAssertEqual(workflow.offered, [TrackerTypeKey(rawValue: "post")!, .feature])
        XCTAssertEqual(
            workflow.warnings.map(\.message),
            ["\"post!\" is not a task type key; ignored.", "\"none\" is not a task type key; ignored."])

        // No key the list can keep is no list.
        let empty = parsed("# Task {types:}\n## A {gate}\n# Epic\n## B {gate}\n")
        XCTAssertNil(empty.offered)
        XCTAssertEqual(empty.warnings.map(\.message), ["The types tag names no task type."])

        // Only a task has types.
        let epic = parsed("# Task\n## A {gate}\n# Epic {types: post}\n## B {gate}\n")
        XCTAssertNil(epic.offered)
        XCTAssertEqual(epic.warnings, [TrackerWorkflowIssue(line: 3, message: "The types tag is read on the task cycle alone; ignored.")])
    }

    // Task 424: the task heading, the feature's file of its level, takes the
    // feature's sign and colour as a type's heading does; a wrong one warns
    // and is told from none. On an epic or a release they warn.
    func testTheTaskHeadingTakesTheFeaturesSignAndColour() {
        let workflow = parsed("# Задача {types: feature bug, sign: Pencil, colour: GREEN}\n## A {gate}\n# Эпик\n## B {gate}\n")
        XCTAssertEqual(
            workflow.taskLook,
            TrackerTypeHeader(name: nil, sign: .set("pencil"), colour: "green", line: 1))
        XCTAssertEqual(workflow.offered, [.feature, .bug])
        XCTAssertEqual(workflow.warnings, [])

        let icon = parsed("# Task {sign: post.svg}\n## A {gate}\n# Epic\n## B {gate}\n")
        XCTAssertEqual(icon.taskLook, TrackerTypeHeader(name: nil, sign: .file("post.svg"), colour: nil, line: 1))
        XCTAssertNil(parsed("# Task {types: post}\n# Epic\n## B {gate}\n").taskLook)

        let wrong = parsed("# Task {sign: rocket, colour: beige}\n## A {gate}\n# Epic\n## B {gate}\n")
        XCTAssertEqual(
            wrong.taskLook,
            TrackerTypeHeader(name: nil, sign: nil, colour: nil, line: 1, signInvalid: true, colourInvalid: true))
        XCTAssertEqual(
            wrong.warnings.map(\.message),
            [
                "\"rocket\" is not a sign of the set; the default sign is drawn.",
                "\"beige\" is not a colour of the palette; the type is grey.",
            ])
        let path = parsed("# Task {sign: ../x.png}\n## A {gate}\n# Epic\n## B {gate}\n")
        XCTAssertEqual(path.taskLook?.signInvalid, true)
        XCTAssertEqual(path.warnings.count, 1)

        let epic = parsed("# Task\n## A {gate}\n# Epic {sign: pencil, colour: green}\n## B {gate}\n")
        XCTAssertNil(epic.taskLook)
        XCTAssertEqual(
            epic.warnings,
            [
                TrackerWorkflowIssue(line: 3, message: "The sign tag is read on the task cycle alone; ignored."),
                TrackerWorkflowIssue(line: 3, message: "The colour tag is read on the task cycle alone; ignored."),
            ])
    }

    // Without `types`, a task cycle with no stages is broken as ever, and so
    // is one with `types` and events but no stage to hold them.
    func testATaskCycleWithoutStagesNeedsTypes() {
        XCTAssertEqual(broken("# Задача\n# Эпик\n## A {gate}\n")?.message, "This cycle has no stages.")
        XCTAssertEqual(broken("# Task {types:}\n")?.message, "This cycle has no stages.")
        XCTAssertEqual(
            broken("# Task {types: post}\n## Вернули {on: returned}\nТекст.\n")?.message, "This cycle has no stages.")
        // A second task heading is a second task cycle even when the first
        // had no stages.
        XCTAssertEqual(broken("# Task {types: post}\n# Задача\n## B {gate}\n")?.line, 2)
    }

    func testCycleProblemsComeInOrder() {
        func stage(_ id: String, gate: Bool = false, optional: Bool = false, line: Int)
            -> TrackerStage
        {
            TrackerStage(
                id: id, name: id, gate: gate, optional: optional, text: "", line: line)
        }
        XCTAssertEqual(
            TrackerCycle.problem(.task, stages: [], line: 5),
            TrackerWorkflowIssue(line: 5, message: "This cycle has no stages."))
        let many = (1...21).map { stage("s\($0)", gate: true, line: $0 + 10) }
        XCTAssertEqual(
            TrackerCycle.problem(.task, stages: many, line: 1),
            TrackerWorkflowIssue(line: 31, message: "A cycle has more than 20 stages."))
        let twice = [
            stage("build", line: 3), stage("build", line: 4), stage("end", gate: true, line: 5),
        ]
        XCTAssertEqual(
            TrackerCycle.problem(.task, stages: twice, line: 1),
            TrackerWorkflowIssue(line: 4, message: "Two stages of a cycle have the id build."))
        let open = [stage("a", gate: true, line: 3), stage("b", line: 4)]
        XCTAssertEqual(
            TrackerCycle.problem(.task, stages: open, line: 1),
            TrackerWorkflowIssue(
                line: 4, message: "The last stage of the task cycle must be a gate."))
        XCTAssertNil(TrackerCycle.problem(.epic, stages: open, line: 1))
        let release = [stage("a", line: 3), stage("b", line: 4)]
        XCTAssertEqual(
            TrackerCycle.problem(.release, stages: release, line: 1),
            TrackerWorkflowIssue(
                line: 3,
                message:
                    "The stage before the last of a release must be a gate and not optional."))
        XCTAssertEqual(
            TrackerCycle.problem(.release, stages: [stage("a", line: 3)], line: 2),
            TrackerWorkflowIssue(
                line: 2, message: "A release needs a gate before its last stage."))
        XCTAssertNil(
            TrackerCycle.problem(
                .release, stages: [stage("a", gate: true, line: 3), stage("b", line: 4)],
                line: 1))
    }

    // Task 104: `except` names the task types a stage is not for, by space;
    // a word off the key rule warns and is left out, and the case does not
    // matter. A key by the rule stays (task 424): which keys a project has
    // the build of its types says, and it warns of the rest.
    func testAStageLeavesOutTheTypesItsExceptNames() {
        let text = """
            # Task
            ## Design {id: design, gate, optional, except: bug DEBT}
            ## Build {id: build, except: bug chore}
            ## Look {id: look, except}
            ## Accept {id: accept, gate}
            # Epic
            ## Plan {id: plan, except: bug}
            ## Done {on: done, except: bug}
            """
        let workflow = parsed(text)
        let task = workflow.cycles[.task]!
        XCTAssertEqual(task.stage("design")?.except, [.bug, .debt])
        XCTAssertEqual(task.stage("build")?.except, [.bug, TrackerTaskType(rawValue: "chore")!])
        XCTAssertEqual(task.stage("look")?.except, [])
        XCTAssertEqual(task.stage("accept")?.except, [])
        // An epic and its events have no type: the mark warns and does nothing.
        XCTAssertEqual(workflow.cycles[.epic]?.stage("plan")?.except, [])
        XCTAssertEqual(workflow.warnings.map(\.line), [4, 7, 8])
        XCTAssertEqual(workflow.warnings.first?.message, "The except tag names no task type.")
    }

    // Task 424: `except: chore` keeps the key `chore` on the stage, and so
    // does `### … {type: chore}` its text; a word off the key rule, `none`
    // among them, warns and is left out.
    func testExceptAndATypeSectionKeepAnyKeyByTheRule() {
        let text = """
            # Task
            ## Build {id: build, except: chore Post! none}
            Work.
            ### Chore {type: chore}
            Sweep.
            ## Accept {id: accept, gate}
            """
        let workflow = parsed(text)
        let chore = TrackerTaskType(rawValue: "chore")!
        let build = workflow.cycles[.task]!.stage("build")!
        XCTAssertEqual(build.except, [chore])
        XCTAssertEqual(build.text, "Work.")
        XCTAssertEqual(build.typeTexts, [chore: "Sweep."])
        XCTAssertEqual(
            workflow.warnings.filter { $0.line == 2 }.map(\.message),
            ["\"post!\" is not a task type key; ignored.", "\"none\" is not a task type key; ignored."])
    }

    // A key beyond the standard three on the last stage's `except` reads
    // (`testExceptOnTheLastStageIsBroken`), but a task of the key still has
    // the last stage to close on (task 424): the build of the project's
    // types is what refuses such a file.
    func testAVariantKeepsTheLastStageWhateverItsExcept() throws {
        let workflow = try TrackerWorkflow.parse("# Task\n## A {id: a, gate}\n## B {id: b, gate, except: chore}\n").get()
        let variant = workflow.cycles[.task]!.variant(for: TrackerTaskType(rawValue: "chore")!)
        XCTAssertEqual(variant.stages.map(\.id), ["a", "b"])
    }

    // Task 72: `rounds` and `limit` are a stage's limits; `none` is no limit,
    // a value out of range warns and does nothing, and outside the task cycle
    // the tags warn and do nothing.
    func testAStageCarriesItsLimits() {
        let text = """
            # Task
            ## Build {id: build, limit: 1h30m}
            ## Review {id: review, rounds: 3, limit: 2h}
            ## Look {id: look, rounds: none, limit: 45M}
            ## Odd {id: odd, rounds: 0, limit: 30s}
            ## Wide {id: wide, rounds: 100, limit: 25h}
            ## Accept {id: accept, gate}
            ## Done {on: done, rounds: 2}
            # Epic
            ## Plan {id: plan, rounds: 2, limit: 1h}
            """
        let workflow = parsed(text)
        let task = workflow.cycles[.task]!
        XCTAssertEqual(task.stage("build")?.limits, TrackerStageLimit(rounds: nil, seconds: 5400))
        XCTAssertEqual(task.stage("review")?.limits, TrackerStageLimit(rounds: 3, seconds: 7200))
        XCTAssertEqual(task.stage("look")?.limits, TrackerStageLimit(rounds: nil, seconds: 2700))
        XCTAssertEqual(task.stage("odd")?.limits, TrackerStageLimit.none)
        XCTAssertEqual(task.stage("wide")?.limits, TrackerStageLimit.none)
        XCTAssertEqual(task.stage("accept")?.limits, TrackerStageLimit.none)
        XCTAssertEqual(workflow.cycles[.epic]?.stage("plan")?.limits, TrackerStageLimit.none)
        XCTAssertEqual(
            workflow.warnings.map { "\($0.line): \($0.message)" },
            [
                "5: The rounds tag takes a number from 1 to 99 or none; ignored.",
                "5: The limit tag takes a time from 1m to 24h, such as 2h or 1h30m, or none; ignored.",
                "6: The rounds tag takes a number from 1 to 99 or none; ignored.",
                "6: The limit tag takes a time from 1m to 24h, such as 2h or 1h30m, or none; ignored.",
                "8: Stage tags on an event section are ignored.",
                "10: rounds, limit and findings are read in the task cycle alone; ignored.",
            ])
    }

    // Task 269: `findings` asks a result of each round of review. It is a
    // limit of the task cycle: alone it makes the stage count its rounds,
    // a value warns and is read as the tag, and outside the task cycle it
    // warns and is gone.
    func testAStageCarriesFindings() {
        let text = """
            # Task
            ## Review {id: review, rounds: 3, findings}
            ## Look {id: look, findings}
            ## Odd {id: odd, findings: yes}
            ## Build {id: build}
            ## Accept {id: accept, gate}
            # Epic
            ## Plan {id: plan, findings}
            """
        let workflow = parsed(text)
        let task = workflow.cycles[.task]!
        XCTAssertEqual(
            task.stage("review")?.limits, TrackerStageLimit(rounds: 3, seconds: nil, findings: true))
        XCTAssertEqual(task.stage("look")?.limits, TrackerStageLimit(findings: true))
        XCTAssertEqual(task.stage("look")?.limits.isEmpty, false)
        XCTAssertEqual(task.stage("odd")?.limits, TrackerStageLimit(findings: true))
        XCTAssertEqual(task.stage("build")?.limits.isEmpty, true)
        XCTAssertEqual(workflow.cycles[.epic]?.stage("plan")?.limits, TrackerStageLimit.none)
        XCTAssertEqual(
            workflow.warnings.map { "\($0.line): \($0.message)" },
            [
                "4: The findings tag takes no value; it is read as findings.",
                "8: rounds, limit and findings are read in the task cycle alone; ignored.",
            ])
    }

    func testALimitReadsHoursThenMinutes() {
        XCTAssertEqual(TrackerWorkflowReading.seconds("2h"), 7200)
        XCTAssertEqual(TrackerWorkflowReading.seconds("90m"), 5400)
        XCTAssertEqual(TrackerWorkflowReading.seconds("1h30m"), 5400)
        for bad in ["", "h", "m", "30m1h", "1h30", "1.5h", "-1h", "+1h", "1d", "\u{FF11}h", "12345h"] {
            XCTAssertNil(TrackerWorkflowReading.seconds(bad), bad)
        }
        XCTAssertEqual(TrackerStageLimit.duration(7200), "2h")
        XCTAssertEqual(TrackerStageLimit.duration(2700), "45m")
        XCTAssertEqual(TrackerStageLimit.duration(5400), "1h30m")
    }

    // Task 256: `accept` is a gate's name as the word of acceptance says it,
    // its spaces collapsed, which the phrase takes first; an empty or too
    // long one, one on a stage that is no gate and one on an event warn and
    // do nothing.
    func testAGateCarriesTheFormOfItsAccept() {
        let text = """
            # Задача
            ## Проверка руками {id: manual, gate, accept:  Ручную   проверку }
            ## Сборка {id: build, accept: сборку}
            ## Пусто {id: empty, gate, accept:}
            ## Голо {id: bare, gate, accept}
            ## Длинно {id: long, gate, accept: \(String(repeating: "а", count: 61))}
            ## Приёмка {id: acceptance, gate}
            ## Закрыли {on: done, accept: закрытие}
            # Эпик
            ## План {id: plan, gate, accept: план работ}
            ## Итог {id: summary, gate}
            """
        let workflow = parsed(text)
        func phrase(_ kind: TrackerCycleKind, _ key: String, _ language: AppLanguage.Resolved = .ru) -> String {
            TrackerAcceptance.phrase(
                number: 9, gate: .init(key, of: workflow.cycles[kind], kind: kind), language: language)
        }
        XCTAssertEqual(phrase(.task, "manual"), "#9 ручную проверку принимаю")
        XCTAssertEqual(phrase(.task, "manual", .en), "#9 accept ручную проверку")
        XCTAssertEqual(phrase(.task, "empty"), "#9 пусто принимаю")
        XCTAssertEqual(phrase(.epic, "plan"), "#9 план работ принимаю")
        XCTAssertEqual(
            workflow.warnings.map { "\($0.line): \($0.message)" },
            [
                "3: accept is read at a gate alone; ignored.",
                "4: The accept tag needs the gate's name as the word of acceptance says it; ignored.",
                "5: The accept tag needs the gate's name as the word of acceptance says it; ignored.",
                "6: The accept tag takes at most 60 characters; ignored.",
                "8: Stage tags on an event section are ignored.",
            ])
    }

    // The standard review stops at three rounds (the owner's word
    // 2026-12-07) and four hours (the owner's word 2026-12-09, up from
    // two); no other stage of the standard has a limit.
    func testTheStandardReviewHasItsLimits() throws {
        for language in AppLanguage.Resolved.allCases {
            let workflow = try TrackerWorkflow.parse(TrackerWorkflowStandard.copyText(language)).get()
            for (kind, cycle) in workflow.cycles {
                for stage in cycle.stages {
                    let expected =
                        kind == .task && stage.id == "review"
                        ? TrackerStageLimit(rounds: 3, seconds: 14400, findings: true) : .none
                    XCTAssertEqual(stage.limits, expected, "\(language) \(kind) \(stage.id)")
                }
            }
        }
    }

    // A task that changes what a user sees carries a mockup at Design and is
    // held against it at Trial, in both languages, and a copy hears of it by
    // the new version (the owner's word 2026-12-09): details of the look the
    // owner missed at the trial came back at acceptance.
    //
    // The trial holds the work against the mockup from Design, not an
    // approved one: in auto the session passes the Design gate itself, and
    // a condition on the owner's approval left the trial out there (review
    // of 2026-12-09, round 1, finding P2).
    func testTheStandardAsksForAMockupOfWhatAUserSees() throws {
        XCTAssertGreaterThanOrEqual(TrackerWorkflowStandard.version, 10)
        struct Words {
            let mockup: String
            let design: [String]
            let trial: [String]
            let acceptance: String
        }
        let words: [AppLanguage.Resolved: Words] = [
            .en: Words(
                mockup: "mockup",
                design: [
                    "a popup or a tooltip", "does not skip this stage",
                    // Task 605: the sheet is a page, and the mockup is on it.
                    "its design carries a mockup, which stands on the sheet",
                    "otherwise laid out on the page itself or as a drawing",
                ],
                trial: [
                    "When the task has a mockup from Design,",
                    "put a sheet \"mockup | made\" into the task with put_file, as a picture",
                    "Take the mockup from the sheet: a picture embedded in the page out of it",
                    "not in how the mockup was drawn", "A difference you can mend you mend before the showing",
                    "in interactive mode at this gate, in auto at acceptance", "\"before | after\"",
                    "the states the fix changes or touches", "taken from the old code",
                ],
                acceptance: "the differences from the mockup the trial left to the owner"),
            .ru: Words(
                mockup: "макет",
                design: [
                    "всплывающее окно или подсказку", "этот этап не пропускает",
                    "её проектное решение несёт макет: он стоит на листе",
                    "иначе вёрсткой на самой странице или рисунком",
                ],
                trial: [
                    "Если у задачи есть макет с Проектирования,",
                    "положи через put_file картинкой лист «макет | сделано»",
                    "Макет возьми с листа: картинку, вшитую в страницу, достань из неё",
                    "а не по способу рисования", "Расхождение, которое можно исправить, исправь до показа",
                    "в интерактивном режиме на этих воротах, в авто — на приёмке", "«было | стало»",
                    "по состояниям, которые правка меняет или задевает", "снимай со старого кода",
                ],
                acceptance: "расхождения с макетом, которые проба оставила владельцу"),
        ]
        // A stage's text breaks its lines where the file does.
        func flat(_ text: String) -> String {
            text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        for language in AppLanguage.Resolved.allCases {
            let word = try XCTUnwrap(words[language])
            let workflow = try TrackerWorkflow.parse(TrackerWorkflowStandard.copyText(language)).get()
            let task = try XCTUnwrap(workflow.cycles[.task])
            for stage in task.stages {
                let says = stage.text.lowercased().contains(word.mockup)
                XCTAssertEqual(
                    says, ["design", "trial", "acceptance"].contains(stage.id), "\(language) \(stage.id)")
            }
            let design = flat(try XCTUnwrap(task.stages.first { $0.id == "design" }).text)
            for phrase in word.design {
                XCTAssertTrue(design.contains(phrase), "\(language) design: \(phrase)")
            }
            let trial = flat(try XCTUnwrap(task.stages.first { $0.id == "trial" }).text)
            for phrase in word.trial {
                XCTAssertTrue(trial.contains(phrase), "\(language) trial: \(phrase)")
            }
            // The owner is asked of a showing by a question they may leave,
            // and the trial is handed over at once (task 267): a copy hears of
            // it by the version after task 266's.
            XCTAssertGreaterThanOrEqual(TrackerWorkflowStandard.version, 19)
            for phrase in [
                .en: ["ask for it here with ask_owner {show: true}", "hand over at once"],
                .ru: ["спроси его здесь же через ask_owner {show: true}", "и сразу сдай"],
            ][language] ?? [] {
                XCTAssertTrue(trial.contains(phrase), "\(language) trial: \(phrase)")
            }
            // In auto the owner decides what the trial left at acceptance, and
            // a session gets the text of its own stage alone (round 2, Minor-1).
            let acceptance = flat(try XCTUnwrap(task.stages.first { $0.id == "acceptance" }).text)
            XCTAssertTrue(acceptance.contains(word.acceptance), "\(language) acceptance")
        }
    }

    // Every question to the owner is judged as an offer is, but the one
    // whether to show the change, and a stage is proposed to be skipped by
    // a judged question (task 266, the owner's words 2026-12-12: «после
    // задачи #267 нужно, чтобы судья смотрел на все предложения», option Б
    // of question 6): a copy hears of it by the version after task 267's.
    func testEveryQuestionIsJudgedButTheShow() throws {
        XCTAssertGreaterThanOrEqual(TrackerWorkflowStandard.version, 21)
        for language in AppLanguage.Resolved.allCases {
            let text = TrackerWorkflowStandard.copyText(language)
            let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let phrases: [String] = switch language {
            case .en: [
                "So too every question you ask the owner with ask_owner",
                "Only whether to show the change goes unjudged: ask it with show: true alone.",
                "propose to the owner to skip it with ask_owner, optional, the reason and the judge's verdict",
                "and, when it has options, recommend, the option it advises.",
                "skipping the next stage, ask them with ask_owner, optional, and the judge's verdict",
            ]
            case .ru: [
                "Так же и каждый вопрос владельцу через ask_owner",
                "Без судьи — только вопрос о показе правки: его задают одним show: true.",
                "предложи владельцу пропустить его через ask_owner с optional, причиной и вердиктом судьи",
                "а с вариантами и с recommend — вариант, который он советует.",
                "Пропустить следующий этап советуй вопросом через ask_owner с optional и вердиктом судьи",
            ]
            }
            for phrase in phrases {
                XCTAssertTrue(flat.contains(phrase), "\(language): \(phrase)")
            }
            XCTAssertEqual(flat.components(separatedBy: phrases[2]).count - 1, 2, "\(language): both gates")
            XCTAssertFalse(flat.contains("Show it\", \"Not now"), "\(language)")
        }
    }

    // A task that came to mean something else gets a title that says so: both
    // stages that change its meaning send the session to set_title (task 669).
    func testRequirementsAndDesignProposeANewTitle() throws {
        XCTAssertGreaterThanOrEqual(TrackerWorkflowStandard.version, 46)
        for language in AppLanguage.Resolved.allCases {
            let workflow = TrackerWorkflowChoice.standard(language).workflow
            let cycle = try XCTUnwrap(workflow.cycles[.task])
            for key in ["requirements", "design"] {
                let stage = try XCTUnwrap(cycle.stage(key), "\(language), \(key)")
                XCTAssertTrue(stage.text.contains("set_title"), "\(language), \(key)")
            }
        }
    }

    // On what a session defers a task and puts it back is the owner's
    // setting, which its answers say (`deferring`, task 665): the text names
    // no one way; a copy hears of it by version 45, and of lifting a wait
    // (task 668) by version 47.
    func testASessionDefersAsTheOwnersSettingLetsIt() throws {
        XCTAssertGreaterThanOrEqual(TrackerWorkflowStandard.version, 47)
        for language in AppLanguage.Resolved.allCases {
            let flat = TrackerWorkflowStandard.copyText(language).split(whereSeparator: \.isWhitespace)
                .joined(separator: " ")
            let (phrases, gone): ([String], String) = switch language {
            case .en: ([
                "deferring in the answers of take_task and describe_tracker says what set_task asks for it",
                "What the owner says of a task goes before your own decision.",
                "Do not defer what you are stuck on: for that call the owner.",
                "Lift a wait when there is nothing left to wait for",
                "one the owner asked for only on their word.",
            ], "words of putting back alone")
            case .ru: ([
                "deferring в ответах take_task и describe_tracker говорит, что для этого нужно в set_task",
                "Сказанное владельцем о задаче сильнее твоего решения.",
                "Не откладывай то, на чём застрял: для этого есть зов владельца.",
                "Ожидание снимай, когда ждать больше нечего",
                "велел ждать владелец — только по его слову.",
            ], "слов возврата")
            }
            for phrase in phrases { XCTAssertTrue(flat.contains(phrase), "\(language): \(phrase)") }
            XCTAssertFalse(flat.contains(gone), "\(language)")
        }
    }

    // The judge gets the tracker's tasks with the findings, and an offer the
    // tasks its finder found, so a finding a task already covers is named by
    // that task (the owner's word 2026-12-13: of the 19 past findings every
    // judge decided against the owner, 4 had a task already); a copy hears
    // of it by the version after task 266's.
    func testTheJudgeSeesTheTrackersTasks() throws {
        XCTAssertGreaterThanOrEqual(TrackerWorkflowStandard.version, 23)
        for language in AppLanguage.Resolved.allCases {
            let text = TrackerWorkflowStandard.copyText(language)
            let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let phrases: [String] = switch language {
            case .en: [
                "(describe_tracker: open, deferred, archive) and give the judge what you found.",
            ]
            case .ru: [
                "(describe_tracker: открытые, отложенные, архив) и дай судье, что нашёл.",
            ]
            }
            for phrase in phrases {
                XCTAssertTrue(flat.contains(phrase), "\(language): \(phrase)")
            }
        }
    }

    // The release's acceptance names both ways the owner accepts it, the
    // press on its card and the phrase set_task review answers, and that
    // their words accept only the composition handed over (task 290: the
    // owner's word 2026-12-13 after release 7 of hisbible waited on their
    // words twice); a copy hears of it by version 27.
    func testTheReleasesAcceptanceNamesThePressAndThePhrase() throws {
        XCTAssertGreaterThanOrEqual(TrackerWorkflowStandard.version, 27)
        let words: [AppLanguage.Resolved: (said: [String], old: String)] = [
            .en: (["with Accept on the release's card in the window or with the phrase set_task review answers",
                   "\"#7 accept release\"", "hand the release over again"],
                  "not with words"),
            .ru: (["кнопкой «Принять» в карточке выпуска в окне или фразой из ответа set_task review",
                   "«#7 выпуск принимаю»", "сдай выпуск заново"],
                  "а не словами"),
        ]
        for language in AppLanguage.Resolved.allCases {
            let workflow = try TrackerWorkflow.parse(TrackerWorkflowStandard.copyText(language)).get()
            let release = try XCTUnwrap(workflow.cycles[.release])
            let acceptance = try XCTUnwrap(release.stages.first { $0.id == "acceptance" }).text
            let flat = acceptance.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let expected = try XCTUnwrap(words[language])
            for said in expected.said { XCTAssertTrue(flat.contains(said), "\(language): \(said) in \(flat)") }
            XCTAssertFalse(flat.contains(expected.old), "\(language): \(flat)")
        }
    }

    // The epic's summary waits for the owner's verdict with the session
    // alive, and nothing ends, clears or leaves it before the epic closes;
    // the verdict is their Accept or the phrase set_task review answers,
    // and the lead closes the epic itself; the close ends the lead's work,
    // the cleaning up after it (task 358) the last of it (task 233: epic #105's lead offered the end of
    // its session while its summary waited for the owner); a copy hears of
    // it by version 28. The texts name no command of the user's own, such
    // as a skill, by version 29 (task 343).
    func testTheEpicsSummaryWaitsForTheVerdictWithTheSessionAlive() throws {
        XCTAssertGreaterThanOrEqual(TrackerWorkflowStandard.version, 29)
        let words: [AppLanguage.Resolved: (summary: [String], done: [String])] = [
            .en: (["wait for the owner's verdict as a live session", "their Accept on the epic or the phrase",
                   "accept_word", "ends with the epic's close, not before", "do not end, clear or leave the session",
                   "a command or skill that does",
                   "close the epic with set_task done"],
                  ["your work as its lead is over", "end the session as the project's rules say"]),
            .ru: (["жди вердикта владельца живой сессией", "его «Принять» на эпике или фразу", "accept_word",
                   "кончается закрытием эпика, не раньше", "не очищай сессию и не выходи из неё",
                   "команд и скиллов, которые это делают",
                   "закрой эпик через set_task done"],
                  ["работа ведущей окончена", "заверши сессию по правилам проекта"]),
        ]
        for language in AppLanguage.Resolved.allCases {
            let workflow = try TrackerWorkflow.parse(TrackerWorkflowStandard.copyText(language)).get()
            let epic = try XCTUnwrap(workflow.cycles[.epic])
            let flat = { (text: String) in text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            let summary = flat(try XCTUnwrap(epic.stages.first { $0.id == "summary" }).text)
            let done = flat(try XCTUnwrap(epic.events[.done]))
            let expected = try XCTUnwrap(words[language])
            for said in expected.summary { XCTAssertTrue(summary.contains(said), "\(language): \(said) in \(summary)") }
            for said in expected.done { XCTAssertTrue(done.contains(said), "\(language): \(said) in \(done)") }
            // Only the built-in commands of the agents may be named: no
            // command or skill of one user's own (task 343).
            XCTAssertFalse(TrackerWorkflowStandard.copyText(language).contains("/end"), "\(language)")
        }
    }

    // An epic is cleaned up after once it is closed, as a task is (task
    // 358, the owner's word 2026-12-15 «уборка эпика — после закрытия, как
    // у задачи»): the lead of epic #316 removed its copies and branches on
    // the summary's text, the epic still open. The last stage of a task and
    // of an epic says nothing of it, and the text of the close says it all;
    // a copy hears of it by version 31.
    func testTheCleanUpComesWithTheCloseAlone() throws {
        XCTAssertGreaterThanOrEqual(TrackerWorkflowStandard.version, 31)
        let words: [AppLanguage.Resolved: (summary: [String], cleaning: [String], done: [String], epic: [String])] = [
            .en: (["Once they accept, post what came of it into the epic's feed and close the epic with set_task done"],
                  ["clean up", "clean-up", "worktree", "branch", "temporary files"],
                  ["Clean up after yourself", "worktree", "branch", "temporary files"],
                  ["and after its tasks", "your work's notes"]),
            .ru: (["Принял — напиши в ленту эпика, чем кончилось, и закрой эпик через set_task done"],
                  ["убери", "убор", "worktree", "ветк", "временные файлы"],
                  ["Убери за собой", "worktree", "ветк", "временные файлы"],
                  ["и за его задачами", "записи своей работы"]),
        ]
        let flat = { (text: String) in text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        for language in AppLanguage.Resolved.allCases {
            let workflow = try TrackerWorkflow.parse(TrackerWorkflowStandard.copyText(language)).get()
            let expected = try XCTUnwrap(words[language])
            for kind in [TrackerCycleKind.task, .epic] {
                let cycle = try XCTUnwrap(workflow.cycles[kind])
                let last = flat(cycle.last.text)
                for said in expected.cleaning {
                    XCTAssertFalse(last.lowercased().contains(said), "\(language) \(kind): \(said) in \(last)")
                }
                let done = flat(try XCTUnwrap(cycle.events[.done]))
                for said in expected.done + (kind == .epic ? expected.epic : []) {
                    XCTAssertTrue(done.contains(said), "\(language) \(kind): \(said) in \(done)")
                }
            }
            let summary = flat(try XCTUnwrap(workflow.cycles[.epic]?.stage("summary")).text)
            for said in expected.summary { XCTAssertTrue(summary.contains(said), "\(language): \(said) in \(summary)") }
        }
    }

    // What an accepted document named to do the moment it is accepted the
    // session does at once and the plan puts first (task 436: task 426's
    // design asked the owner to rename two folders on its acceptance, and
    // the request waited two days, held by nothing but the session's
    // memory); the stages it reads on the way say so, and the answer to a
    // gate's question takes the hand-over back by itself since task 435. A
    // copy hears of it by version 41.
    func testWhatAnAcceptanceNamesIsDoneAtOnceAndPlannedFirst() throws {
        XCTAssertGreaterThanOrEqual(TrackerWorkflowStandard.version, 41)
        let words: [AppLanguage.Resolved: [String: (said: [String], gone: [String])]] = [
            .en: [
                "design": ([
                    "First do what the accepted requirements named to do the moment they were accepted: a request to the owner, some preparation.",
                    "Wait for the last answer, then put them all in and hand the stage over again: an answer takes the hand-over back by itself;",
                ], ["take the hand-over back (set_stage to this stage)"]),
                "plan": ([
                    "First do what the accepted documents named to do the moment they were accepted and that is not done yet.",
                    "The plan's first step is those actions, with a check that they were done.",
                ], []),
                "build": ([
                    "When the plan was skipped, begin with what the accepted documents named to do the moment they were accepted and that is not done yet, and check it was done.",
                ], []),
            ],
            .ru: [
                "design": ([
                    "Сначала сделай действия, которые принятые требования назначили на миг своего принятия: просьбу владельцу, подготовку.",
                    "Дождись последнего ответа, внеси все разом и сдай этап снова: ответ сам снимает сдачу;",
                ], ["сдачу отзывай (set_stage на этот же этап)"]),
                "plan": ([
                    "Сначала сделай ещё не сделанные действия, которые принятые документы назначили на миг своего принятия.",
                    "Первый шаг плана — эти действия с проверкой, что они сделаны.",
                ], []),
                "build": ([
                    "Если план пропущен, начни с ещё не сделанных действий, которые принятые документы назначили на миг своего принятия, и проверь, что они сделаны.",
                ], []),
            ],
        ]
        for language in AppLanguage.Resolved.allCases {
            let workflow = try TrackerWorkflow.parse(TrackerWorkflowStandard.copyText(language)).get()
            for (stage, expected) in try XCTUnwrap(words[language]) {
                let text = try XCTUnwrap(workflow.cycles[.task]?.stage(stage)).text
                let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                for said in expected.said { XCTAssertTrue(flat.contains(said), "\(language), \(stage): \(said)") }
                for gone in expected.gone { XCTAssertFalse(flat.contains(gone), "\(language), \(stage): \(gone)") }
            }
        }
    }

    // Tasks of one epic or one session are checked as a group, by one run
    // (task 585, the owner's word 2026-12-27: sessions ran the full tests or a
    // stand for every task): the epic's plan names the groups, its lead runs
    // the check, and Verify says how a group waits, what is checked by itself
    // and how the task to blame is found. A copy hears of it by version 42.
    func testTasksAreCheckedAsAGroupByOneRun() throws {
        XCTAssertGreaterThanOrEqual(TrackerWorkflowStandard.version, 42)
        let words: [AppLanguage.Resolved: (plan: [String], work: [String], verify: [String])] = [
            .en: (
                ["Sort the tasks into groups for the full check, three to five in each as a rule, a small epic whole"],
                ["The full check of a group is yours to run, once, when its tasks have come to Verify."],
                [
                    "are checked as a group, by one run, unless the project's rules say otherwise",
                    "a session with several tasks and no epic makes them itself, three to five tasks as a rule, those that change the same thing or depend on each other in one group",
                    "repeat without it what failed and the checks of the tasks that depended on it",
                    "A group does not wait for a task that is stuck",
                    "Checked by itself is a task that is urgent, one that is risky",
                    "repeat what failed once",
                    "takes it alone back to Review",
                    "Write into the feed of each task of the group what was run",
                ]),
            .ru: (
                ["Раздели задачи на группы для полной проверки, обычно по три–пять, маленький эпик — целиком"],
                ["Полную проверку группы гоняешь ты, один раз, когда её задачи дошли до «Проверки»."],
                [
                    "проверяют группой, одним прогоном, если правила проекта не велят иного",
                    "сессия с несколькими задачами без эпика составляет их сама, обычно по три–пять задач, а те, что правят одно и то же или зависят друг от друга, держит в одной группе",
                    "повтори без неё упавшее и проверки задач, которые от неё зависели",
                    "Группа не ждёт задачу, которая встала",
                    "Отдельно проверяют задачу срочную, рискованную",
                    "повтори упавшее один раз",
                    "возвращает на «Ревью» только её",
                    "В ленту каждой задачи группы напиши, что прогнали",
                ]),
        ]
        let flat = { (text: String) in text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        for language in AppLanguage.Resolved.allCases {
            let workflow = try TrackerWorkflow.parse(TrackerWorkflowStandard.copyText(language)).get()
            let expected = try XCTUnwrap(words[language])
            let epic = try XCTUnwrap(workflow.cycles[.epic])
            let task = try XCTUnwrap(workflow.cycles[.task])
            for (stage, said) in [
                (epic.stage("plan"), expected.plan), (epic.stage("work"), expected.work),
                (task.stage("verify"), expected.verify),
            ] {
                let text = flat(try XCTUnwrap(stage).text)
                for words in said { XCTAssertTrue(text.contains(words), "\(language): \(words) in \(text)") }
            }
        }
    }

    // A critical or important defect's fix is checked by a round, however
    // few its lines, and the tracker holds the stage till it is (task 332:
    // task 280 passed review with such a fix of its last round unchecked);
    // the rounds spent, the owner gives one past the limit or changes the
    // approach, and lets it go unchecked only of their own accord. A copy
    // hears of it by version 32.
    func testAGraveFixIsCheckedByARound() throws {
        XCTAssertGreaterThanOrEqual(TrackerWorkflowStandard.version, 33)
        let words: [AppLanguage.Resolved: (said: [String], gone: [String])] = [
            .en: ([
                "The fix of a critical or important defect is checked by a new round, even a fix of a few lines",
                "the tracker holds the task on this stage until a round comes out clean of such defects, and no_round does not stand in for it",
                "A fix of a minor defect is closed by a test that fails on the old code, with no new round",
                "post the table of the rounds into the feed and call the owner with set_task review with reason",
                "a round past the limit or a change of approach",
                "Their \"continue\" gives one round past the limit",
                "If the stage's time ran out too, the first \"continue\" gives more time, the second the round",
                "Only the owner lets the task go with the fix unchecked",
            ], ["or the fix with no review", "a fix of a few lines is checked by a test"]),
            .ru: ([
                "Правку критичного или важного дефекта проверяет новый круг, даже правку в несколько строк",
                "трекер держит задачу на этапе, пока круг не окажется чистым по таким дефектам, и no_round его не заменяет",
                "Правку мелкого дефекта закрывает тест, падающий на старом коде, без нового круга",
                "напиши в ленту таблицу кругов и позови владельца через set_task review с reason",
                "круг сверх предела или смена подхода",
                "Его «продолжай» даёт один круг сверх предела",
                "Если время этапа тоже вышло, первое «продолжай» даёт время, второе — круг",
                "Отпустить задачу с непроверенной правкой может только сам владелец",
            ], ["правка без ревью", "в несколько строк проверяет тест"]),
        ]
        for language in AppLanguage.Resolved.allCases {
            let workflow = try TrackerWorkflow.parse(TrackerWorkflowStandard.copyText(language)).get()
            let review = try XCTUnwrap(workflow.cycles[.task]?.stage("review")).text
            let flat = review.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let expected = try XCTUnwrap(words[language])
            for said in expected.said { XCTAssertTrue(flat.contains(said), "\(language): \(said)") }
            for gone in expected.gone { XCTAssertFalse(flat.contains(gone), "\(language): \(gone)") }
        }
    }

    // A large fix on the last round the limit allows goes to the owner
    // before it, and the table of rounds carries the judge's severity and
    // what the fixes of earlier rounds brought in (the owner's word
    // 2026-12-13, task 285: in task 187 the third round's fix changed a
    // record's format and nobody reviewed it, and the report said the
    // findings grew finer with important ones on every round); a copy hears
    // of it by the version after task 251's judge of tasks.
    func testALargeFixOnTheLastRoundGoesToTheOwner() throws {
        XCTAssertGreaterThanOrEqual(TrackerWorkflowStandard.version, 29)
        let words: [AppLanguage.Resolved: [String]] = [
            .en: [
                "A large fix on that round goes to the owner before it too.",
                "(a record's format, a data schema, the order of parsing)",
                "brings findings of its own, and no round is left to find them.",
                "a row a round, with columns critical, important, minor, below the bar, and how many of the round's findings the fixes of earlier rounds brought in; the severity is the judge's.",
                "are a sign of the approach, not of loose ends: say so beside the table and offer the owner a change of approach as an option of yours.",
                "Write that the findings grow finer only if their severity falls.",
            ],
            .ru: [
                "Крупная правка на этом круге — тоже до правки к владельцу.",
                "(формат записи, схему данных, порядок разбора)",
                "вносит свои находки, а круга, который их найдёт, уже не будет.",
                "строка на круг, колонки критичные, важные, мелкие, ниже планки и сколько находок круга внесли правки прошлых кругов; тяжесть — от судьи.",
                "признак подхода, а не недочистки: скажи это рядом с таблицей и предложи владельцу смену подхода своим вариантом.",
                "«Находки становятся тоньше» пиши, только если тяжесть падает.",
            ],
        ]
        for language in AppLanguage.Resolved.allCases {
            let workflow = try TrackerWorkflow.parse(TrackerWorkflowStandard.copyText(language)).get()
            let task = try XCTUnwrap(workflow.cycles[.task])
            let review = try XCTUnwrap(task.stages.first { $0.id == "review" }).text
            let flat = review.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            for phrase in try XCTUnwrap(words[language]) {
                XCTAssertTrue(flat.contains(phrase), "\(language): \(phrase)")
            }
            // The scale before «бери critical/important/minor» (the
            // owner, 2026-12-14) is gone from the stage's words.
            for old in ["P1", "P2", "Minor"] {
                XCTAssertFalse(flat.contains(old), "\(language): \(old)")
            }
            // The old table, findings above and below the bar alone, is gone.
            let old = language == .en ? "findings above and below the bar" : "находки выше и ниже планки"
            XCTAssertFalse(flat.contains(old), "\(language): \(old)")
        }
    }

    // A third agent judges the findings by a bar before the code is checked,
    // in both languages, and a copy hears of it by the new version (the
    // owner's word 2026-12-09, task 251): a finding that sounds grave is
    // often a very rare one, and the owner could not tell which. The bar is
    // the project's own and the standard carries none (the owner's word
    // 2026-12-10): an app's bar would wave away the races a library of
    // cancellation lives by.
    func testTheStandardJudgesFindingsByTheProjectsBar() throws {
        XCTAssertGreaterThanOrEqual(TrackerWorkflowStandard.version, 15)
        let words: [AppLanguage.Resolved: [String: [String]]] = [
            .en: [
                "review": [
                    "then a fresh judge, neither of them you",
                    "The project's rules set the bar",
                    "Saqlume asks the owner \"Is it a defect when …?\" itself",
                    "Write it into the project's rules as a point of the bar",
                    "neither fixed nor offered",
                    "Rounds after the first go on the delta: only the fix and what it touched",
                    "with no new round",
                    "call the owner before you fix it",
                    "follows the judge until they answer",
                    "unless the point of the bar says otherwise",
                    "if it is archived or there is none, offer_task",
                    "finish what is running and start no new round",
                    "say so with post_review: the finding by its number in the result, its fate and why",
                    "the verdict, the point of the bar and the severity stay the judge's",
                    "says why in no_round",
                ],
                "trial": ["with rework: true when the owner asked for a change"],
                "build": ["you do not weigh yourself", "give it to a fresh judge of its own"],
                "verify": ["all of them green but for failures not yours", "it is not yours",
                           "if that task is archived, give the failure to a fresh judge"],
            ],
            .ru: [
                "review": [
                    "а за ним свежему судье — не тебе",
                    "Планку задают правила проекта",
                    "Saqlume сам спросит владельца «Считать ли дефектом, когда …?»",
                    "Запиши его пунктом планки в правила проекта",
                    "не чинят и не предлагают",
                    "Круги после первого — по дельте: только правка и то, что она задела",
                    "без нового круга",
                    "зови владельца до правки",
                    "до ответа поступает по совету судьи",
                    "если пункт планки не велит иного",
                    "в архиве или нет её — offer_task",
                    "доведи начатое и нового круга не начинай",
                    "скажи это через post_review: находку её номером в итоге, судьбу и почему",
                    "вердикт, пункт планки и тяжесть остаются судьи",
                    "no_round с причиной",
                ],
                "trial": ["с rework: true, когда владелец просил изменить"],
                "build": ["сам не меряй", "отдай своему свежему судье"],
                "verify": ["все они зелёные, кроме чужих падений", "оно чужое",
                           "если она в архиве — отдай падение свежему судье"],
            ],
        ]
        // What only one project's bar says, the author reviewing their own
        // work (the owner's word 2026-12-10: with no other agent to run, the
        // app is of no use either), and a rule of rounds past the limit that
        // the tracker's stop already keeps, wrongly too: the owner may give
        // one more round or count the stage anew.
        let projectBar: [AppLanguage.Resolved: [String]] = [
            .en: ["Not a defect:", "microseconds", "how it looks", "very rare", "review it yourself", "one word for one round"],
            .ru: ["Не дефект:", "микросекунд", "внешний вид", "крайне редка", "сделай ревью сам", "одно слово — один круг"],
        ]
        // A stage's text breaks its lines where the file does.
        func flat(_ text: String) -> String {
            text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        for language in AppLanguage.Resolved.allCases {
            let workflow = try TrackerWorkflow.parse(TrackerWorkflowStandard.copyText(language)).get()
            let task = try XCTUnwrap(workflow.cycles[.task])
            for (stage, phrases) in try XCTUnwrap(words[language]) {
                let text = flat(try XCTUnwrap(task.stages.first { $0.id == stage }).text)
                for phrase in phrases {
                    XCTAssertTrue(text.contains(phrase), "\(language) \(stage): \(phrase)")
                }
            }
            let standard = flat(TrackerWorkflowStandard.copyText(language))
            for phrase in try XCTUnwrap(projectBar[language]) {
                XCTAssertFalse(standard.contains(phrase), "\(language): \(phrase)")
            }
        }
    }

    // What the trial finds it mends in place, and what the owner looks at
    // gets its tests at the end of the trial, in both languages, and a copy
    // hears of it by the new version (the owner's word 2026-12-10): the owner
    // often sent a shown change back, each redo went to Build and back, the
    // tests written for the rejected look were lost, and sessions took to
    // showing at Build to get round it.
    func testTheTrialMendsWhatItFindsInPlace() throws {
        XCTAssertGreaterThanOrEqual(TrackerWorkflowStandard.version, 16)
        let says: [AppLanguage.Resolved: [String: [String]]] = [
            .en: [
                "build": [
                    "The stage ends with the change made and working",
                    "gets its tests at the end of the trial",
                    "Showing the work to the owner is the trial's, not Build's",
                ],
                "trial": [
                    "Mend what the trial finds here, without going back to Build",
                    "Go back to Build only when the redo changes the approach",
                    "A request to redo is no acceptance: redo it here",
                    "A task handed over goes back to work by set_stage to this same stage",
                    "Before you leave the trial, cover with tests",
                ],
                "acceptance": ["A redo asked for here goes back to Build"],
            ],
            .ru: [
                "build": [
                    "Итог этапа — изменение сделано и работает",
                    "покрывай тестами в конце пробы",
                    "Показ владельцу — дело пробы, а не реализации",
                ],
                "trial": [
                    "Найденное на пробе исправляй здесь же, не возвращаясь к реализации",
                    "К реализации возвращайся, только когда переделка меняет подход",
                    "Просьба переделать — не принятие: переделай здесь же",
                    "Сданную задачу возвращают в работу шагом set_stage на этот же этап",
                    "Перед уходом с пробы покрой тестами",
                ],
                "acceptance": ["Переделка, о которой просят здесь, идёт назад на реализацию"],
            ],
        ]
        // The old way back for every redo is gone.
        let gone: [AppLanguage.Resolved: [String]] = [
            .en: ["go back to Build, redo", "A failure goes back to Build", "goes back to Build before the showing"],
            .ru: ["вернись к реализации, переделай", "Не работает — вернись к реализации", "возврат к реализации до показа"],
        ]
        // A stage's text breaks its lines where the file does.
        func flat(_ text: String) -> String {
            text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        for language in AppLanguage.Resolved.allCases {
            let workflow = try TrackerWorkflow.parse(TrackerWorkflowStandard.copyText(language)).get()
            let task = try XCTUnwrap(workflow.cycles[.task])
            for (stage, phrases) in try XCTUnwrap(says[language]) {
                let text = flat(try XCTUnwrap(task.stages.first { $0.id == stage }).text)
                for phrase in phrases {
                    XCTAssertTrue(text.contains(phrase), "\(language) \(stage): \(phrase)")
                }
            }
            let standard = flat(TrackerWorkflowStandard.copyText(language))
            for phrase in try XCTUnwrap(gone[language]) {
                XCTAssertFalse(standard.contains(phrase), "\(language): \(phrase)")
            }
        }
    }

    // A design is reviewed and judged before its gate, and the owner gets a
    // sheet, not the design: what to choose with the judge's advice, what was
    // decided without them, what cannot be undone, the steps "before | after"
    // (the owner's word 2026-12-10, task 255). A session gets the text of its
    // own stage alone, so Design spells the review out instead of pointing at
    // Review, and the two keep the same words for the three lines and the
    // question of the bar; in auto the choices made for the owner are named
    // at acceptance (review of 2026-12-10, findings 1 and 2).
    func testTheDesignIsReviewedAndTheOwnerGetsASheet() throws {
        XCTAssertGreaterThanOrEqual(TrackerWorkflowStandard.version, 43)
        struct Words {
            let design: [String]
            let sheet: [String]
            let shared: [String]
            let acceptance: String
            let gone: String
        }
        let words: [AppLanguage.Resolved: Words] = [
            .en: Words(
                design: [
                    "Before the gate, have the design reviewed",
                    // Task 390: Saqlume runs the reviewer and the judge.
                    "call start_review with folder, the copy of the work, and files, the design's documents; then end your turn",
                    "name the design's documents in files of set_task review",
                    "A check of the design the project's rules ask for is the review below",
                    "The fates and the bar go as at Review",
                    "The owner's questions with their options another fresh judge judges",
                    "for each question it advises an option and a line why",
                    "Fix the defects before the gate",
                    "A second round only when the fixes changed the approach, with reason, how; a third on the owner's word, with quote",
                    "Proposing to skip the stage, do no review",
                    // Task 605: a page, not a picture.
                    "put a sheet for the owner into the task with put_file: an HTML page",
                    "its pictures embedded as `data:` addresses, nothing from the net",
                    "it reads in the light and the dark theme",
                    "Put it as a file, by path: text takes 1 MB at most",
                    "Make the sheet a picture only when the project's rules or the owner ask for one",
                    "The feed shows a page as a link to it, and PNG, JPEG, GIF and WebP as pictures",
                    "The sheet does not retell the design",
                    "print the steps in the console too: they do not go on the sheet",
                    "ask each with ask_owner too, the same options, the judge's verdict and its advice as recommend, then hand over",
                    "In auto still put the sheet into the task and follow the judge's advice",
                    // A choice it cannot make nor undo it still asks (codex
                    // review of task 267, finding 8).
                    "ask with ask_owner only a choice you can neither make yourself nor undo",
                    "under the same letters as in \"Your choice\"",
                ],
                sheet: [
                    "\"Your choice\"", "\"Decided without you\"", "\"What cannot be undone later\"",
                    "the mockup, when the task changes what a user sees", "\"Step by step\"",
                ],
                shared: ["start_review with folder, the copy of the work", "end your turn"],
                acceptance: "In auto name the choices you made for the owner at Design",
                gone: "Options the owner is to choose from go here too"),
            .ru: Words(
                design: [
                    "До ворот отдай проектное решение на ревью",
                    "позови start_review с folder — копией работы — и files — документами решения, затем кончи ход",
                    "назови документы решения в files у set_task review",
                    "Проверка проектного решения, которой просят правила проекта, — это ревью ниже",
                    "Судьбы находок и планка — как на «Ревью»",
                    "Вопросы владельцу с вариантами судит другой свежий судья",
                    "По каждому вопросу он советует вариант и строку почему",
                    "Дефекты исправь до ворот",
                    "Второй круг — только если правки сменили подход, с reason — чем; третий — по слову владельца, с quote",
                    "Предлагая пропустить этап, ревью не делай",
                    "Владельцу на воротах положи через put_file лист — страницу HTML",
                    "картинки вшиты адресами `data:`, из сети ничего",
                    "читается в светлой и тёмной теме",
                    "Клади его файлом, через path: у text предел 1 МБ",
                    "Картинкой лист делай, только если её просят правила проекта или владелец",
                    "Запись о странице лента показывает ссылкой, PNG, JPEG, GIF и WebP — картинкой",
                    "не пересказывает проектное решение",
                    "шаги напечатай ещё и в консоли: на лист она не идёт",
                    "каждый задай ещё и через ask_owner, с теми же вариантами, вердиктом судьи и его советом в recommend, и сдай этап",
                    "В авто лист всё равно положи в задачу и иди по совету судьи",
                    "через ask_owner спроси только выбор, который не можешь ни сделать сам, ни отменить",
                    "под теми же буквами, что в «Тебе выбрать»",
                ],
                sheet: [
                    "«Тебе выбрать»", "«Решено без тебя»", "«Что потом не отменить»",
                    "макет, если задача меняет то, что видит пользователь", "«По шагам»",
                ],
                shared: ["start_review с folder — копией работы", "кончи ход"],
                acceptance: "В авто назови и выборы, которые ты сделал за владельца на проектировании",
                gone: "Варианты, из которых выбирает владелец, тоже здесь"),
        ]
        // A stage's text breaks its lines where the file does.
        func flat(_ text: String) -> String {
            text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        for language in AppLanguage.Resolved.allCases {
            let word = try XCTUnwrap(words[language])
            let workflow = try TrackerWorkflow.parse(TrackerWorkflowStandard.copyText(language)).get()
            let task = try XCTUnwrap(workflow.cycles[.task])
            func text(_ id: String) throws -> String {
                flat(try XCTUnwrap(task.stages.first { $0.id == id }).text)
            }
            let design = try text("design")
            for phrase in word.design {
                XCTAssertTrue(design.contains(phrase), "\(language) design: \(phrase)")
            }
            // The sheet's parts come top to bottom in this order.
            let places = word.sheet.map { design.range(of: $0)?.lowerBound }
            XCTAssertFalse(places.contains(nil), "\(language) sheet: \(places)")
            let found = places.compactMap { $0 }
            XCTAssertEqual(found, found.sorted(), "\(language) sheet order")
            let review = try text("review")
            for phrase in word.shared {
                XCTAssertTrue(design.contains(phrase), "\(language) design: \(phrase)")
                XCTAssertTrue(review.contains(phrase), "\(language) review: \(phrase)")
            }
            XCTAssertTrue(try text("acceptance").contains(word.acceptance), "\(language) acceptance")
            XCTAssertFalse(flat(TrackerWorkflowStandard.copyText(language)).contains(word.gone), "\(language)")
        }
    }

    // Task 390: the review and the design call start_review and end the
    // turn; the briefs, the judge and the result are Saqlume's, and a
    // copy hears of it by version 36. The gate of requirements names its
    // document (task 388).
    func testTheStagesHaveSaqlumeReview() throws {
        let words: [AppLanguage.Resolved: [String: [String]]] = [
            .en: [
                "review": [
                    "have Saqlume review it: start_review with folder, the copy of the work; then end your turn",
                    "It tells you when the round is judged, or why the review waits",
                    "A finding advised offer you offer with offer_task with finding",
                    "It begins with set_stage onto this same stage and start_review",
                ],
                "requirements": ["name the requirements' document in files of set_task review"],
            ],
            .ru: [
                "review": [
                    "отдай её на ревью Saqlume: start_review с folder — копией работы, затем кончи ход",
                    "Когда круг рассужен или почему ревью ждёт, Saqlume скажет тебе сам",
                    "Находку с советом offer предложи через offer_task с finding",
                    "Начинает его set_stage на этот же этап и start_review",
                ],
                "requirements": ["назови документ требований в files у set_task review"],
            ],
        ]
        for language in AppLanguage.Resolved.allCases {
            let workflow = try TrackerWorkflow.parse(TrackerWorkflowStandard.copyText(language)).get()
            XCTAssertEqual(workflow.warnings, [], "\(language)")
            let task = try XCTUnwrap(workflow.cycles[.task])
            for (id, phrases) in try XCTUnwrap(words[language]) {
                let text = try XCTUnwrap(task.stages.first { $0.id == id }).text
                    .split(whereSeparator: \.isWhitespace).joined(separator: " ")
                for phrase in phrases {
                    XCTAssertTrue(text.contains(phrase), "\(language) \(id): \(phrase)")
                }
                // The session neither takes the briefs nor hands verdicts.
                for gone in ["review_brief", "judge_brief", "corrected: true", "findings: []"] {
                    XCTAssertFalse(text.contains(gone), "\(language) \(id): \(gone)")
                }
            }
            // Who reviews and judges is the standard's own, and it is what
            // the app takes with nothing named.
            let review = try XCTUnwrap(task.stages.first { $0.id == "review" })
            XCTAssertEqual(review.agents, ReviewAgents.standard, "\(language)")
            XCTAssertFalse(review.text.contains("reviewer:"), "\(language)")
        }
        XCTAssertGreaterThanOrEqual(TrackerWorkflowStandard.version, 38)
    }

    // The release's changes tell its lead to sort the tasks itself when the
    // project's rules split releases, with the tools that do it, and that
    // the owner accepts the composition at the gate (task 419).
    func testTheStandardTellsTheLeadToSortReleases() throws {
        let words: [AppLanguage.Resolved: [String]] = [
            .en: [
                "If the project's rules split releases", "sort the tasks yourself",
                "add a missing release with add_release", "move a task with move_task {task, release}",
                "put it into one more beside its releases with move_task {task, release, add: true}",
                "Before you hand the release over, check the releases of each of its tasks",
                "The owner accepts the composition that ships at the gate",
            ],
            .ru: [
                "Если правила проекта делят выпуски", "разложи задачи сама",
                "недостающий выпуск заведи add_release", "задачу перенеси move_task {task, release}",
                "в ещё один выпуск рядом с её выпусками положи move_task {task, release, add: true}",
                "Перед сдачей проверь выпуски каждой задачи",
                "Состав, который выйдет, владелец примет на воротах",
            ],
        ]
        for language in AppLanguage.Resolved.allCases {
            let workflow = try TrackerWorkflow.parse(TrackerWorkflowStandard.copyText(language)).get()
            let release = try XCTUnwrap(workflow.cycles[.release])
            let changes = try XCTUnwrap(release.stages.first { $0.id == "changes" }).text
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            for phrase in try XCTUnwrap(words[language]) {
                XCTAssertTrue(changes.contains(phrase), "\(language): \(phrase) in \(changes)")
            }
        }
    }

    // A grave defect the check finds after the last round goes back to
    // review, and review's text calls the owner for its fix as for one a
    // round found (task 407): one way, the one the tracker's answers give.
    func testTheStandardSendsAGraveDefectOfTheCheckBackToReview() throws {
        let words: [AppLanguage.Resolved: [String: [String]]] = [
            .en: [
                "verify": ["A critical or important defect found here, after the review", "go back to Review",
                           "a minor one its test closes"],
                "review": ["or the check did after the last round, do not go on", "set_task review with reason"],
            ],
            .ru: [
                "verify": ["Критичный или важный дефект, найденный здесь, после ревью", "вернись на «Ревью»",
                           "мелкий закрывает тест"],
                "review": ["после последнего круга, например на «Проверке», — дальше не иди",
                           "set_task review с reason"],
            ],
        ]
        for language in AppLanguage.Resolved.allCases {
            let workflow = try TrackerWorkflow.parse(TrackerWorkflowStandard.copyText(language)).get()
            let task = try XCTUnwrap(workflow.cycles[.task])
            for (id, phrases) in try XCTUnwrap(words[language]) {
                let text = try XCTUnwrap(task.stages.first { $0.id == id }).text
                    .split(whereSeparator: \.isWhitespace).joined(separator: " ")
                for phrase in phrases {
                    XCTAssertTrue(text.contains(phrase), "\(language) \(id): \(phrase)")
                }
            }
        }
    }

    // The last stage is every type's: a task closes there, so a type without
    // it would have nowhere to close.
    func testExceptOnTheLastStageIsBroken() {
        let issue = broken("# Task\n## A {gate}\n## B {gate, except: bug}\n")
        XCTAssertEqual(issue?.line, 3)
        XCTAssertEqual(
            issue?.message,
            "The last stage of the task cycle is every type's; except cannot leave it out.")
        // An unknown type alone leaves out nothing.
        XCTAssertNotNil(try? TrackerWorkflow.parse("# Task\n## A {gate, except: chore}\n").get())
    }

    // A `### … {type: …}` section under a stage of the task cycle is the
    // text a task of the types it names gets after the stage's own; any other
    // `###` stays in the text, as it did, and so does one in a code block.
    func testATypeSectionGoesToItsTypesAlone() {
        let text = """
            # Task
            ## Build {id: build}
            Do the work.
            ### Step
            One step.
            ### Bug {type: bug}
            Red first.
            ### Both {type: bug debt}
            Keep it small.
            ```
            ### Not one {type: feature}
            ```
            ### Bug again {type: Bug}
            And name it.
            ## Accept {id: accept, gate}
            Hand it over.
            """
        let workflow = parsed(text)
        let build = workflow.cycles[.task]!.stage("build")!
        XCTAssertEqual(build.text, "Do the work.\n### Step\nOne step.")
        XCTAssertEqual(
            build.typeTexts[.bug],
            "Red first.\n\nKeep it small.\n```\n### Not one {type: feature}\n```\n\nAnd name it.")
        XCTAssertEqual(build.typeTexts[.debt], "Keep it small.\n```\n### Not one {type: feature}\n```")
        XCTAssertNil(build.typeTexts[.feature])
        XCTAssertEqual(workflow.cycles[.task]!.stage("accept")?.typeTexts, [:])
        XCTAssertEqual(workflow.warnings.map(\.line), [1], "only: no epic cycle")
    }

    // Outside a stage of the task cycle, or with no key by the rule, a type
    // section warns and its lines stay in the text they stand in.
    func testATypeSectionOutsideATaskStageStaysInTheText() {
        let text = """
            First.
            ### Early {type: bug}
            Before any cycle.
            # Task
            ### Loose {type: bug}
            ## Build {id: build}
            Work.
            ### Chore {type: chore!}
            Sweep.
            ### Nothing {type}
            Empty.
            ### Shiny {type: bug, shiny}
            Shine.
            ## Accept {gate}
            ## Back {on: returned}
            Again.
            ### Bug {type: bug}
            Red.
            # Epic
            ## Plan {id: plan}
            Plan it.
            ### Bug {type: bug}
            No type here.
            """
        let workflow = parsed(text)
        XCTAssertEqual(workflow.firstThing, "First.\n### Early {type: bug}\nBefore any cycle.")
        let build = workflow.cycles[.task]!.stage("build")!
        XCTAssertEqual(
            build.text,
            "Work.\n### Chore {type: chore!}\nSweep.\n### Nothing {type}\nEmpty.")
        // A known type with an unknown tag beside it still counts.
        XCTAssertEqual(build.typeTexts, [.bug: "Shine."])
        XCTAssertEqual(
            workflow.cycles[.task]!.events[.returned], "Again.\n### Bug {type: bug}\nRed.")
        let plan = workflow.cycles[.epic]!.stage("plan")!
        XCTAssertEqual(plan.text, "Plan it.\n### Bug {type: bug}\nNo type here.")
        XCTAssertEqual(plan.typeTexts, [:])
        XCTAssertEqual(workflow.warnings.map(\.line), [2, 5, 8, 10, 12, 17, 22])
        XCTAssertEqual(
            workflow.warnings.first?.message,
            "A type section belongs under a stage of the task cycle; it stays in the text.")
        // A cycle's own lines go to no stage, and the warning says so.
        XCTAssertEqual(
            workflow.warnings[1].message,
            "A type section belongs under a stage of the task cycle; ignored.")
    }

    /// The warning of a field declared outside a type's file (task 425).
    private let strayField =
        "A field is declared under the # heading of a type's file, types/<key>.md, or under # Epic of the "
        + "workflow, before the first stage; it stays in the text."

    // A field is declared in a type's own file alone: before any heading and
    // among the task cycle's own lines of `workflow.md` it warns, and its
    // lines stay where they stand (task 425).
    func testAFieldInTheTaskSectionWarns() {
        let text = """
            First.
            ### Early {field: day, date}
            Before any cycle.
            # Task
            Own lines.
            ### Day {field: day, date, important}
            A day.
            ## Build {id: build}
            Work.
            ## Accept {gate}
            # Epic
            ## Plan {id: plan}
            """
        let workflow = parsed(text)
        XCTAssertEqual(workflow.firstThing, "First.\n### Early {field: day, date}\nBefore any cycle.")
        XCTAssertEqual(workflow.cycles[.task]!.stage("build")!.text, "Work.")
        XCTAssertEqual(workflow.warnings.map(\.line), [2, 6])
        XCTAssertEqual(workflow.warnings.map(\.message), [strayField, strayField])

        // The addition's task section warns so too.
        let overlay = """
            <!-- saqlume-workflow: extends -->
            # Task
            ### Day {field: day, date}
            A day.
            ## Build {id: build}
            More work.
            """
        guard case .success(let read) = TrackerWorkflowOverlay.parse(overlay) else {
            return XCTFail("the addition is broken")
        }
        XCTAssertEqual(read.warnings.map(\.line), [3])
        XCTAssertEqual(read.warnings.map(\.message), [strayField])
    }

    // The sections of fields before the first stage of the epic cycle are an
    // epic's fields, and show_effective writes them back (task 492).
    func testTheEpicCycleDeclaresTheFieldsOfAnEpic() throws {
        let text = """
            # Task
            ## Build {id: build}
            Work.
            ## Accept {gate}
            # Epic
            ### Tickets {field: tickets, text, important}
            - TT-{n}: https://jira.example/browse/TT-{n}
            The keys, a comma between.
            ### Links {field: links, drop}
            ### Again {field: tickets, date}
            ## Plan {id: plan}
            Plan it.
            """
        let workflow = parsed(text)
        XCTAssertEqual(workflow.epicFields.map(\.key), ["tickets"])
        let field = try XCTUnwrap(workflow.epicFields.first)
        XCTAssertEqual(field.kind, .text)
        XCTAssertTrue(field.important)
        XCTAssertEqual(
            field.links, [.init(pattern: "TT-{n}", address: "https://jira.example/browse/TT-{n}")])
        XCTAssertEqual(field.hint, "The keys, a comma between.")
        XCTAssertEqual(workflow.cycles[.epic]!.stage("plan")!.text, "Plan it.")
        XCTAssertEqual(workflow.warnings.map(\.line).sorted(), [9, 10], "\(workflow.warnings)")

        for language in AppLanguage.Resolved.allCases {
            let written = TrackerWorkflowMarkdown.render(workflow, language: language, note: nil)
            let read = parsed(written)
            XCTAssertEqual(read.epicFields.map(\.key), ["tickets"], written)
            XCTAssertEqual(read.epicFields.first?.links, field.links, written)
            XCTAssertEqual(read.epicFields.first?.hint, field.hint, written)
            XCTAssertEqual(read.warnings, [], written)
        }
    }

    // An addition's fields of an epic lie over the base's as a type's do:
    // one of a base's key stands in its place, `drop` takes one away, a new
    // one goes last; without a word of them the base's stand (task 492).
    func testAnAdditionLaysItsFieldsOfAnEpicOverTheBases() throws {
        let base = parsed(
            """
            # Task
            ## Build {id: build, gate}
            # Epic
            ### Tickets {field: tickets, text}
            ### Day {field: day, date}
            ## Plan {id: plan}
            """)
        func over(_ epic: String, _ base: TrackerWorkflow) throws -> TrackerWorkflow {
            try TrackerWorkflowOverlay.parse("<!-- saqlume-workflow: extends -->\n" + epic).get().applied(to: base).get()
        }
        let laid = try over(
            """
            # Epic
            ### MR {field: mr, text, important}
            ### Keys {field: tickets, text, owner}
            ### {field: day, drop}
            ### {field: none, drop}
            """, base)
        XCTAssertEqual(laid.epicFields.map(\.key), ["tickets", "mr"])
        XCTAssertEqual(laid.epicFields.map(\.name), ["Keys", "MR"])
        XCTAssertTrue(laid.epicFields[0].owner)
        XCTAssertEqual(laid.warnings.map(\.line), [6], "\(laid.warnings)")
        XCTAssertEqual(laid.cycles[.epic]!.stages.map(\.id), ["plan"])
        XCTAssertEqual(try over("# Task\n## Build {id: build}\nMore.\n", base).epicFields.map(\.key), ["tickets", "day"])
    }

    // A field under a stage, of the task cycle or another, is no type
    // section: it warns and stays in the stage's text; a type section after
    // it still counts (task 425).
    func testAFieldUnderAStageStaysInItsText() {
        let text = """
            # Task
            ## Build {id: build}
            Work.
            ### Day {field: day, date}
            A day.
            ### Bug {type: bug}
            Red.
            ## Accept {gate}
            # Epic
            ## Plan {id: plan}
            Plan it.
            ### Day {field: day, date, important}
            Not here either.
            """
        let workflow = parsed(text)
        let build = workflow.cycles[.task]!.stage("build")!
        XCTAssertEqual(build.text, "Work.\n### Day {field: day, date}\nA day.")
        XCTAssertEqual(build.typeTexts, [.bug: "Red."])
        let plan = workflow.cycles[.epic]!.stage("plan")!
        XCTAssertEqual(plan.text, "Plan it.\n### Day {field: day, date, important}\nNot here either.")
        XCTAssertEqual(workflow.warnings.map(\.line), [4, 12])
        XCTAssertEqual(workflow.warnings.map(\.message), [strayField, strayField])
    }

    // A plain `###` closes the type section before it: what follows is the
    // stage's own text again, for every type (review of task 104, finding 8).
    func testAPlainSubheadingEndsATypeSection() {
        let text = """
            # Task
            ## Build {id: build}
            Do the work.
            ### Bug {type: bug}
            Red.
            #### Note
            Still the bug's.
            ### Checklist
            All users.
            ## Accept {id: accept, gate}
            """
        let build = parsed(text).cycles[.task]!.stage("build")!
        XCTAssertEqual(build.text, "Do the work.\n### Checklist\nAll users.")
        XCTAssertEqual(build.typeTexts, [.bug: "Red.\n#### Note\nStill the bug's."])
    }

    // A stage with no text of its own gives a task of the type its type
    // section alone (review of task 104, finding 12).
    func testATypeTextStandsAloneWhenTheStageHasNone() {
        let text = """
            # Task
            ## Verify {id: verify}
            ### Debt {type: debt}
            Debt only.
            ## Accept {id: accept, gate}
            """
        let cycle = parsed(text).cycles[.task]!
        XCTAssertEqual(cycle.stage("verify")?.text, "")
        XCTAssertEqual(cycle.variant(for: .debt).stage("verify")?.text, "Debt only.")
        XCTAssertEqual(cycle.variant(for: .bug).stage("verify")?.text, "")
        XCTAssertEqual(cycle.variant(for: nil).stage("verify")?.text, "")
    }

    // A workflow file decoded with its byte order mark kept, as macOS 15's
    // Foundation keeps it: the mark on the first line is still read.
    func testAnAdditionWhoseTextKeepsAByteOrderMarkIsAnAddition() {
        let text = "\u{FEFF}" + TrackerWorkflowDocument.extendsMark + "\n"
        XCTAssertEqual(TrackerWorkflowScan(text).mark, .extends(nil))
        guard case .success(.overlay) = TrackerWorkflowDocument.parse(text) else {
            return XCTFail("not an addition: \(TrackerWorkflowDocument.parse(text))")
        }
    }

    /// Task 169's review, finding 4: a file the open block makes broken
    /// names the block in its problem, a full file and an addition alike.
    func testABrokenFileNamesItsOpenCodeBlock() throws {
        let note = " A code block opened on line 3 is not closed; the rest of the file reads as code."
        let full = broken("# Task\n## Build {id: build}\n```\n## Verify {id: verify, gate}\n")
        XCTAssertEqual(full?.message, "The last stage of the task cycle must be a gate." + note)
        let base = try TrackerWorkflow.parse("# Task\n## Build {id: build, gate}\n").get()
        let addition = try TrackerWorkflowOverlay.parse(
            TrackerWorkflowDocument.extendsMark + "\n# Task\n```\n## Verify {id: verify, gate, after: build}\n").get()
        XCTAssertEqual(addition.warnings.map(\.line), [3])
        // The addition reads; it is the composing that fails, at the base's
        // stages, which an addition with no sections keeps as they are.
        XCTAssertNoThrow(try addition.applied(to: base).get())
        // A composing that fails leaves the block to the addition's warning,
        // shown beside the problem: the problem does not say it twice.
        let replacing = try TrackerWorkflowOverlay.parse(
            TrackerWorkflowDocument.extendsMark + "\n# Task\n## Build {id: build, replace}\n```\n## B {gate}\n").get()
        XCTAssertEqual(replacing.warnings.map(\.line), [4])
        guard case .failure(let issue) = replacing.applied(to: base) else {
            return XCTFail("expected a broken composing")
        }
        XCTAssertEqual(issue.message, "The last stage of the task cycle must be a gate.")
        // An addition that does not read has no warnings to show: its
        // problem names the block.
        let unread = TrackerWorkflowOverlay.parse(
            TrackerWorkflowDocument.extendsMark
                + "\n# Task\n## Done {on: done}\nA.\n## Done {on: done}\nB.\n```\n")
        guard case .failure(let twice) = unread else { return XCTFail("expected a broken addition") }
        XCTAssertTrue(
            twice.message.hasSuffix(" A code block opened on line 7 is not closed; the rest of the file reads as code."),
            twice.message)
    }

    /// Task 169: a code block left open runs to the end of the file, as in
    /// Markdown, and the reading says so where it opens.
    func testAnOpenCodeBlockRunsToTheEndAndWarns() throws {
        let workflow = try TrackerWorkflow.parse(
            "# Task\n## A {id: a, gate}\nRun:\n```sh\nmake\n## B {id: b}\nB's text.\n").get()
        XCTAssertEqual(workflow.cycles[.task]?.stages.map(\.id), ["a"])
        XCTAssertEqual(workflow.cycles[.task]?.stage("a")?.text, "Run:\n```sh\nmake\n## B {id: b}\nB's text.")
        XCTAssertTrue(
            workflow.warnings.contains(
                TrackerWorkflowIssue(line: 4, message: "A code block is not closed; the rest of the file reads as code.")),
            "\(workflow.warnings)")
    }

    // MARK: - Additions to a reviewer's brief (task 388)

    // A `### … {brief}` section holds what the owner and the project add to
    // the core of a reviewer's brief: never the stage's text, whatever a
    // type section around it says; a plain `###` ends it.
    func testABriefSectionIsTheStagesAdditionsAndNotItsText() {
        let text = """
            # Task
            ## Review {id: review, rounds: 3, findings}
            Review it.
            ### Reviewer's brief {brief}
            Read the bar first.
            ### Bug {type: bug}
            Red first.
            ### Задание ревьюеру {brief, type: bug}
            And the logs.
            ### Step
            One step.
            ## Accept {id: accept, gate}
            Hand it over.
            """
        let workflow = parsed(text)
        let review = workflow.cycles[.task]!.stage("review")!
        XCTAssertEqual(review.text, "Review it.\n### Step\nOne step.")
        XCTAssertEqual(review.brief, "Read the bar first.\n\nAnd the logs.")
        XCTAssertEqual(review.typeTexts, [.bug: "Red first."])
        XCTAssertEqual(workflow.cycles[.task]!.variant(for: .bug).stage("review")?.brief, review.brief)
        XCTAssertEqual(workflow.cycles[.task]!.stage("accept")?.brief, "")
        // Its type tag is no tag of a brief section.
        XCTAssertTrue(workflow.warnings.contains { $0.line == 8 }, "\(workflow.warnings)")
    }

    func testABriefSectionOutsideATaskStageStaysInTheText() {
        let workflow = parsed(
            """
            # Task
            ## Accept {id: accept, gate}
            Do it.
            # Epic
            ## Work {id: work}
            Work.
            ### Brief {brief}
            Stays.
            """)
        let work = workflow.cycles[.epic]!.stage("work")!
        XCTAssertEqual(work.text, "Work.\n### Brief {brief}\nStays.")
        XCTAssertEqual(work.brief, "")
    }

    // A `### … {judge}` section is the same for a judge's brief (task 389),
    // and the two never mix.
    func testAJudgeSectionIsApartFromTheBriefAndTheText() {
        let workflow = parsed(
            """
            # Task
            ## Review {id: review, rounds: 3, findings}
            Review it.
            ### Reviewer's brief {brief}
            Look at the logs.
            ### Judge's brief {judge}
            The bar is docs/bar.md.
            ### Bug {type: bug}
            Red first.
            ### Judge again {judge, type: bug}
            And its last point.
            ## Accept {id: accept, gate}
            """)
        let review = workflow.cycles[.task]!.stage("review")!
        XCTAssertEqual(review.text, "Review it.")
        XCTAssertEqual(review.brief, "Look at the logs.")
        XCTAssertEqual(review.judge, "The bar is docs/bar.md.\n\nAnd its last point.")
        XCTAssertEqual(workflow.cycles[.task]!.variant(for: .bug).stage("review")?.judge, review.judge)
        XCTAssertEqual(workflow.cycles[.task]!.stage("accept")?.judge, "")
        // Only its type tag warns.
        XCTAssertEqual(workflow.warnings.filter { $0.line > 1 }.map(\.line), [10], "\(workflow.warnings)")
    }
}
