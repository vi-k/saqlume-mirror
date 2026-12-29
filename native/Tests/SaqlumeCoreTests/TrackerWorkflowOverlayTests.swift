import Foundation
import XCTest
@testable import SaqlumeCore

final class TrackerWorkflowOverlayTests: XCTestCase {
    private let mark = TrackerWorkflowDocument.extendsMark

    private func standard(_ language: AppLanguage.Resolved) throws -> TrackerWorkflow {
        try TrackerWorkflow.parse(TrackerWorkflowStandard.copyText(language)).get()
    }

    private func compose(_ body: String, over base: TrackerWorkflow) throws
        -> Result<TrackerWorkflow, TrackerWorkflowIssue>
    {
        try TrackerWorkflowOverlay.parse(mark + "\n" + body).get().applied(to: base)
    }

    private func ids(_ workflow: TrackerWorkflow, _ kind: TrackerCycleKind = .task) -> [String] {
        workflow.cycles[kind]?.stages.map(\.id) ?? []
    }

    /// The stages without their lines, which point into another file.
    private func shape(_ cycle: TrackerCycle?) -> [[String]] {
        (cycle?.stages ?? []).map {
            [
                $0.id, $0.name, "\($0.gate)", "\($0.gateOnEntry)", "\($0.optional)", $0.text,
                "\($0.except.map(\.rawValue).sorted())",
                "\($0.typeTexts.map { "\($0.key.rawValue): \($0.value)" }.sorted())",
                "\($0.limits)", $0.acceptName ?? "",
            ]
        }
    }

    func testAnEmptyOverlayIsItsBase() throws {
        for language in AppLanguage.Resolved.allCases {
            let base = try standard(language)
            var text = ""
            for kind in [TrackerCycleKind.task, .epic, .release] {
                text += "# \(kind.rawValue)\n"
                for stage in base.cycles[kind]?.stages ?? [] {
                    text += "## \(stage.name) {id: \(stage.id)}\n"
                }
                let events = base.cycles[kind]?.events.keys.sorted { $0.rawValue < $1.rawValue }
                for event in events ?? [] {
                    text += "## \(event.rawValue) {on: \(event.rawValue)}\n"
                }
            }
            let overlay = try TrackerWorkflowOverlay.parse(mark + "\n" + text).get()
            XCTAssertEqual(overlay.warnings, [])
            let composed = try overlay.applied(to: base).get()
            for kind in [TrackerCycleKind.task, .epic, .release] {
                XCTAssertEqual(shape(composed.cycles[kind]), shape(base.cycles[kind]))
                XCTAssertEqual(composed.cycles[kind]?.events, base.cycles[kind]?.events)
            }
            XCTAssertEqual(composed.firstThing, base.firstThing)
            XCTAssertEqual(composed.releases, base.releases)
            XCTAssertEqual(composed.version, base.version)
            XCTAssertEqual(composed.warnings, [])
        }
    }

    func testASectionAddsToItsStage() throws {
        let base = try standard(.ru)
        let composed = try compose("# Задача\n\n## Ревью {id: review}\nЕщё строка.\n", over: base)
            .get()
        let old = try XCTUnwrap(base.cycles[.task]?.stage("review"))
        let new = try XCTUnwrap(composed.cycles[.task]?.stage("review"))
        XCTAssertEqual(new.text, old.text + "\n\n" + "Ещё строка.")
        XCTAssertEqual(
            [new.name, "\(new.gate)", "\(new.optional)"],
            [old.name, "\(old.gate)", "\(old.optional)"])
        XCTAssertEqual(new.line, 4)
    }

    // Task 72: a section sets, changes or clears a stage's limits without
    // replace; replace takes the section's own; a new stage has its own; an
    // epic's section warns.
    func testASectionSetsChangesAndClearsLimits() throws {
        let base = try standard(.ru)
        let body = """
            # Задача
            ## Ревью {id: review, rounds: 5}
            ## Реализация {id: build, limit: 3h}
            ## Проверка {id: verify, replace}
            ## Демо {id: demo, after: verify, rounds: 1}
            # Эпик
            ## Работа {id: work, rounds: 2}
            """
        let composed = try compose(body, over: base).get()
        let task = try XCTUnwrap(composed.cycles[.task])
        // The section changes the rounds and keeps the standard's time.
        let time = try XCTUnwrap(base.cycles[.task]?.stage("review")?.limits.seconds)
        XCTAssertEqual(
            task.stage("review")?.limits, TrackerStageLimit(rounds: 5, seconds: time, findings: true))
        XCTAssertEqual(task.stage("build")?.limits, TrackerStageLimit(rounds: nil, seconds: 10800))
        XCTAssertEqual(task.stage("verify")?.limits, TrackerStageLimit.none)
        XCTAssertEqual(task.stage("demo")?.limits, TrackerStageLimit(rounds: 1, seconds: nil))
        XCTAssertTrue(
            composed.warnings.contains {
                $0.message == "rounds, limit and findings are read in the task cycle alone; ignored."
            })

        let cleared = try compose("# Задача\n## Ревью {id: review, limit: none}\n", over: base)
            .get()
        XCTAssertEqual(
            cleared.cycles[.task]?.stage("review")?.limits,
            TrackerStageLimit(rounds: 3, seconds: nil, findings: true))
        let replaced = try compose("# Задача\n## Ревью {id: review, replace}\n", over: base).get()
        XCTAssertEqual(replaced.cycles[.task]?.stage("review")?.limits, TrackerStageLimit.none)

        // Task 269: a section sets findings on a stage of its own or on the
        // base's without replace; it cannot take them off, replace does.
        let findings = try compose(
            "# Задача\n## Проверка {id: verify, findings}\n## Демо {id: demo, after: verify, findings}\n",
            over: base
        ).get()
        XCTAssertEqual(findings.cycles[.task]?.stage("verify")?.limits, TrackerStageLimit(findings: true))
        XCTAssertEqual(findings.cycles[.task]?.stage("demo")?.limits, TrackerStageLimit(findings: true))
        XCTAssertEqual(findings.cycles[.task]?.stage("review")?.limits.findings, true)
    }

    // Task 256: `accept` goes as a limit does: a section sets it without
    // replace, replace takes it or drops it, a new stage has its own, and on
    // a stage that is no gate it warns and does nothing.
    func testASectionSetsTheFormOfAccept() throws {
        let base = try standard(.ru)
        let body = """
            # Задача
            ## Приёмка {id: acceptance, accept: приёмочку}
            ## Проба {id: trial, replace, gate, accept: пробу руками}
            ## Демо {id: demo, after: verify, gate, accept: показ демо}
            ## Реализация {id: build, accept: сборку}
            ## Разведка {id: scout, before: requirements, accept: разведку}
            """
        let composed = try compose(body, over: base).get()
        func phrase(_ workflow: TrackerWorkflow, _ key: String) -> String {
            TrackerAcceptance.phrase(
                number: 9, gate: .init(key, of: workflow.cycles[.task]), language: .ru)
        }
        XCTAssertEqual(phrase(composed, "trial"), "#9 пробу руками принимаю")
        XCTAssertEqual(phrase(composed, "demo"), "#9 показ демо принимаю")
        let acceptance = TrackerAcceptance.Gate("acceptance", of: composed.cycles[.task])
        XCTAssertNotNil(TrackerAcceptance.parse("приёмочку принимаю", language: .ru, gate: acceptance, ahead: []))
        XCTAssertEqual(
            composed.warnings.map { "\($0.line): \($0.message)" },
            ["6: accept is read at a gate alone; ignored.", "7: accept is read at a gate alone; ignored."])
        // Over that, a section without the tag keeps it, replace without it
        // drops it.
        let again = try compose(
            "# Задача\n## Проба {id: trial}\nЕщё.\n## Демо {id: demo, replace, gate}\n", over: composed
        ).get()
        XCTAssertEqual(phrase(again, "trial"), "#9 пробу руками принимаю")
        XCTAssertEqual(phrase(again, "demo"), "#9 демо принимаю")
    }

    func testReplaceDropAndNewStages() throws {
        let base = try standard(.ru)
        let body = """
            # Задача
            ## Взгляд {id: review, replace}
            ## Проба {id: trial, drop}
            ## Демо {id: demo, after: verify, gate: entered, optional}
            ## Разведка {id: scout, before: requirements}
            """
        let composed = try compose(body, over: base).get()
        // A new stage keeps its gate that holds once entered (task 121's
        // review).
        let demo = try XCTUnwrap(composed.cycles[.task]?.stage("demo"))
        XCTAssertEqual([demo.gate, demo.gateOnEntry, demo.optional], [true, true, true])
        XCTAssertEqual(
            ids(composed),
            [
                "scout", "requirements", "design", "plan", "build", "review", "verify", "demo",
                "acceptance",
            ])
        let review = try XCTUnwrap(composed.cycles[.task]?.stage("review"))
        XCTAssertEqual(review.name, "Взгляд")
        XCTAssertEqual(review.text, "")
        XCTAssertEqual(review.line, 3)
        XCTAssertEqual(composed.cycles[.task]?.stage("demo")?.line, 5)
        XCTAssertEqual(composed.cycles[.task]?.stage("scout")?.line, 6)
        // Untouched stages point at the heading of their cycle, or at line 1.
        XCTAssertEqual(composed.cycles[.task]?.stage("plan")?.line, 2)
        XCTAssertEqual(composed.cycles[.epic]?.stages.first?.line, 1)
    }

    func testEventsAndFirstThingAdd() throws {
        let base = try standard(.ru)
        let body = """
            Ещё первое.

            # Задача
            ## Готово {on: done}
            Добавка.
            ## Вернули {on: returned, replace}
            Новое.
            """
        let composed = try compose(body, over: base).get()
        let done = try XCTUnwrap(base.cycles[.task]?.events[.done])
        XCTAssertFalse(done.isEmpty)
        XCTAssertEqual(composed.cycles[.task]?.events[.done], done + "\n\n" + "Добавка.")
        XCTAssertEqual(composed.cycles[.task]?.events[.returned], "Новое.")
        XCTAssertEqual(composed.firstThing, base.firstThing + "\n\n" + "Ещё первое.")
    }

    func testAStageIsFoundByIdThenNameThenSlug() throws {
        let base = try standard(.en)
        let body = """
            # Task
            ## review
            A
            ## REVIEW!
            B
            ## Ревью
            C
            ## Ревью {id: review}
            D
            """
        let overlay = try TrackerWorkflowOverlay.parse(mark + "\n" + body).get()
        let composed = try overlay.applied(to: base).get()
        let old = try XCTUnwrap(base.cycles[.task]?.stage("review")).text
        XCTAssertEqual(composed.cycles[.task]?.stage("review")?.text, old + "\n\nA\n\nB\n\nD")
        XCTAssertEqual(
            composed.warnings,
            [
                TrackerWorkflowIssue(
                    line: 7, message: "The base has no stage Ревью; the section is skipped.")
            ])
    }

    func testTagsOnAnAddingSectionAreIgnored() throws {
        let base = try standard(.ru)
        let composed = try compose(
            "# Задача\n## Ревью {id: review, gate, optional}\nX\n", over: base
        ).get()
        XCTAssertEqual(
            composed.warnings.map(\.message),
            [
                "Only replace changes a stage's tags; gate is ignored.",
                "Only replace changes a stage's tags; optional is ignored.",
            ])
        XCTAssertEqual(composed.warnings.map(\.line), [3, 3])
        let old = try XCTUnwrap(base.cycles[.task]?.stage("review"))
        let new = try XCTUnwrap(composed.cycles[.task]?.stage("review"))
        XCTAssertEqual([new.gate, new.optional], [old.gate, old.optional])
    }

    // `gate: entered` is a tag as `gate` is (task 121): only replace sets or
    // takes it away, and an adding section keeps the base's.
    func testOnlyReplaceChangesGateEntered() throws {
        let base = try standard(.ru)
        XCTAssertEqual(base.cycles[.task]?.stage("trial")?.gateOnEntry, true)

        let added = try compose("# Задача\n## Проба {id: trial, gate}\nX\n", over: base).get()
        XCTAssertEqual(
            added.warnings.map(\.message), ["Only replace changes a stage's tags; gate is ignored."])
        let kept = try XCTUnwrap(added.cycles[.task]?.stage("trial"))
        XCTAssertEqual([kept.gate, kept.gateOnEntry, kept.optional], [true, true, true])
        XCTAssertTrue(kept.text.hasSuffix("X"), kept.text)

        let full = try compose(
            "# Задача\n## Проба {id: trial, replace, gate, optional}\nX\n", over: base
        ).get()
        let gate = try XCTUnwrap(full.cycles[.task]?.stage("trial"))
        XCTAssertEqual([gate.gate, gate.gateOnEntry, gate.optional], [true, false, true])

        let review = try compose(
            "# Задача\n## Ревью {id: review, replace, gate: entered, optional}\nX\n", over: base
        ).get()
        let onEntry = try XCTUnwrap(review.cycles[.task]?.stage("review"))
        XCTAssertEqual([onEntry.gate, onEntry.gateOnEntry, onEntry.optional], [true, true, true])
        XCTAssertEqual(review.warnings, [])
    }

    func testMissingAnchorSkipsTheNewStage() throws {
        let base = try standard(.ru)
        let composed = try compose(
            "# Задача\n## Демо {id: demo, after: nowhere}\n", over: base
        ).get()
        XCTAssertEqual(
            composed.warnings,
            [
                TrackerWorkflowIssue(
                    line: 3, message: "The base has no stage nowhere; demo is not added.")
            ])
        XCTAssertEqual(ids(composed), ids(base))
    }

    /// Task 503: a section above the cycle it is meant for, and a new stage
    /// given two places, act as before, and say what of them does not.
    func testASectionBeforeTheFirstCycleOfAnOverlayWarns() throws {
        let base = try standard(.ru)
        let composed = try compose(
            "## Ревью {id: review}\nДва раза.\n## План {id: plan}\n# Задача\n", over: base
        ).get()
        XCTAssertEqual(
            composed.warnings,
            [
                TrackerWorkflowIssue(
                    line: 2, message: "The section \"Ревью\" stands before the first cycle; skipped.")
            ])
        XCTAssertEqual(shape(composed.cycles[.task]), shape(base.cycles[.task]))
    }

    func testANewStageWithTwoPlacesTakesTheFirstAndWarns() throws {
        let base = try standard(.ru)
        let composed = try compose(
            "# Задача\n## Демо {id: demo, before: plan, after: build}\nПокажи.\n", over: base
        ).get()
        XCTAssertEqual(
            composed.warnings,
            [
                TrackerWorkflowIssue(
                    line: 3, message: "after and before do not go together; before is ignored.")
            ])
        let stages = try XCTUnwrap(composed.cycles[.task]?.stages.map(\.id))
        XCTAssertEqual(stages.firstIndex(of: "demo"), stages.firstIndex(of: "build").map { $0 + 1 })
        // Its place is not there: that alone is said.
        let lost = try compose(
            "# Задача\n## Демо {id: demo, before: plan, after: nowhere}\nПокажи.\n", over: base
        ).get()
        XCTAssertEqual(
            lost.warnings.map(\.message), ["The base has no stage nowhere; demo is not added."])
    }

    func testReplaceAndDropTogetherSkip() throws {
        let base = try standard(.ru)
        let composed = try compose(
            "# Задача\n## Ревью {id: review, replace, drop}\n"
                + "## План {id: plan, replace, after: build}\nНовый.\n",
            over: base
        ).get()
        XCTAssertEqual(
            composed.warnings,
            [
                TrackerWorkflowIssue(
                    line: 3,
                    message: "replace and drop do not go together; the section is skipped."),
                TrackerWorkflowIssue(
                    line: 4, message: "after and before go only with a new stage; ignored."),
            ])
        XCTAssertEqual(ids(composed), ids(base))
        XCTAssertEqual(composed.cycles[.task]?.stage("plan")?.text, "Новый.")
        XCTAssertEqual(
            composed.cycles[.task]?.stage("review")?.text,
            base.cycles[.task]?.stage("review")?.text)
    }

    func testACycleTheBaseLacksIsDescribedWhole() throws {
        let base = try TrackerWorkflow.parse(
            "<!-- saqlume-workflow: 1 -->\n# Task\n## Only {id: only, gate}\n"
        ).get()
        let body = """
            # Release {releases: none}
            ## A {id: a, replace}
            ## Gate {id: g, gate}
            ## Last {id: l}
            Closes it.
            """
        let composed = try compose(body, over: base).get()
        XCTAssertEqual(ids(composed, .release), ["a", "g", "l"])
        XCTAssertEqual(composed.releases, .none)
        XCTAssertEqual(
            composed.warnings,
            [
                TrackerWorkflowIssue(
                    line: 3, message: "The base has no release cycle; replace is ignored.")
            ])

        let ru = try standard(.ru)
        let over = try compose("# Выпуск {releases: none}\n", over: ru).get()
        XCTAssertEqual(over.releases, .none)
        XCTAssertEqual(ids(over, .release), ids(ru, .release))
        let kept = try compose("# Задача\n", over: ru).get()
        XCTAssertEqual(kept.releases, ru.releases)
    }

    // Task 424: the list of types of an addition's task heading lies over
    // the base's; without one, the base's stands. The list alone changes no
    // stage.
    func testTheTypesOfAnAdditionLieOverTheBase() throws {
        let post = TrackerTypeKey(rawValue: "post")!
        let ru = try standard(.ru)
        let listed = try TrackerWorkflowOverlay.parse(mark + "\n# Задача {types: post feature}\n").get()
        XCTAssertEqual(listed.offered, [post, .feature])
        let over = try listed.applied(to: ru).get()
        XCTAssertEqual(over.offered, [post, .feature])
        XCTAssertEqual(shape(over.cycles[.task]), shape(ru.cycles[.task]))

        let base = try TrackerWorkflow.parse("# Task {types: bug debt}\n## A {id: a, gate}\n").get()
        XCTAssertEqual(try compose("# Task\n## A {id: a}\nMore.\n", over: base).get().offered, [.bug, .debt])
        XCTAssertEqual(try listed.applied(to: base).get().offered, [post, .feature])

        // Over a base with no task cycle, the list alone adds none.
        let bare = try TrackerWorkflow.parse("# Task {types: bug}\n# Epic\n## P {gate}\n").get()
        let kept = try listed.applied(to: bare).get()
        XCTAssertNil(kept.cycles[.task])
        XCTAssertEqual(kept.offered, [post, .feature])

        // Only a task has types.
        let epic = try TrackerWorkflowOverlay.parse(mark + "\n# Epic {types: post}\n").get()
        XCTAssertNil(epic.offered)
        XCTAssertEqual(epic.warnings.map(\.message), ["The types tag is read on the task cycle alone; ignored."])
    }

    // Task 424: an addition's task heading takes the feature's sign and
    // colour; composed, a tag it names stands over the base's, one it does
    // not name is the base's, and a wrong one is no base's.
    func testTheLookOfAnAdditionLiesOverTheBase() throws {
        let base = try TrackerWorkflow.parse("# Task {sign: bug, colour: red}\n## A {id: a, gate}\n").get()
        let look = try TrackerWorkflowOverlay.parse(mark + "\n# Задача {sign: pencil}\n## A {id: a}\nMore.\n").get()
        XCTAssertEqual(look.taskLook, TrackerTypeHeader(name: nil, sign: .set("pencil"), colour: nil, line: 2))
        let over = try look.applied(to: base).get()
        XCTAssertEqual(over.taskLook?.sign, .set("pencil"))
        XCTAssertEqual(over.taskLook?.colour, "red")

        let wrong = try TrackerWorkflowOverlay.parse(mark + "\n# Task {colour: beige}\n").get()
        XCTAssertEqual(wrong.warnings.map(\.message), ["\"beige\" is not a colour of the palette; the type is grey."])
        let composed = try wrong.applied(to: base).get()
        XCTAssertEqual(composed.taskLook?.sign, .set("bug"))
        XCTAssertNil(composed.taskLook?.colour)
        XCTAssertEqual(composed.taskLook?.colourInvalid, true)

        XCTAssertEqual(try compose("# Task\n## A {id: a}\nMore.\n", over: base).get().taskLook, base.taskLook)
    }

    /// The base without one cycle, as the owner leaves it by editing the file.
    private func standard(_ language: AppLanguage.Resolved, without kind: TrackerCycleKind)
        throws -> TrackerWorkflow
    {
        let base = try standard(language)
        var cycles = base.cycles
        cycles[kind] = nil
        return TrackerWorkflow(
            version: base.version, firstThing: base.firstThing, cycles: cycles,
            releases: kind == .release ? .none : base.releases, warnings: [], noTask: base.noTask)
    }

    func testTheTemplateOverABaseWithoutACycleAddsNoCycle() throws {
        for language in AppLanguage.Resolved.allCases {
            let full = try standard(language)
            let template = TrackerWorkflowMarkdown.overlayTemplate(
                over: full, forProject: true, language: language)
            let overlay = try TrackerWorkflowOverlay.parse(template).get()
            for kind in [TrackerCycleKind.epic, .release] {
                let base = try standard(language, without: kind)
                let composed = try overlay.applied(to: base).get()
                XCTAssertNil(composed.cycles[kind], "\(language) \(kind)")
                XCTAssertEqual(composed.warnings, [], "\(language) \(kind)")
                for other in [TrackerCycleKind.task, .epic, .release] where other != kind {
                    XCTAssertEqual(shape(composed.cycles[other]), shape(base.cycles[other]))
                }
            }
        }
    }

    func testANonEmptySectionStillBuildsACycleTheBaseLacks() throws {
        let base = try standard(.ru, without: .epic)
        let composed = try compose("# Эпик\n## Разбор {id: split}\nТекст.\n", over: base).get()
        XCTAssertEqual(ids(composed, .epic), ["split"])
    }

    func testAnEmptySectionOverAMissingStageIsSilent() throws {
        let base = try standard(.ru)
        let composed = try compose("# Задача\n## Нет {id: missing}\n", over: base).get()
        XCTAssertEqual(composed.warnings, [])
        XCTAssertEqual(ids(composed), ids(base))
    }

    func testAnIdAloneFindsTheStage() throws {
        let base = try standard(.ru)
        let composed = try compose("# Задача\n## Ревью {id: reveiw}\nТекст.\n", over: base)
            .get()
        XCTAssertEqual(
            composed.warnings,
            [
                TrackerWorkflowIssue(
                    line: 3, message: "The base has no stage reveiw; the section is skipped.")
            ])
        XCTAssertEqual(
            composed.cycles[.task]?.stage("review")?.text,
            base.cycles[.task]?.stage("review")?.text)
    }

    func testEventMarksInAnExistingCycleWarn() throws {
        let base = try standard(.ru)
        let composed = try compose(
            "# Задача\n## Закрыли {on: done, drop, after: plan}\nТекст.\n", over: base
        ).get()
        XCTAssertEqual(
            composed.warnings.map(\.message),
            [
                "The base has the task cycle; drop is ignored.",
                "The base has the task cycle; after is ignored.",
            ])
        XCTAssertEqual(composed.warnings.map(\.line), [3, 3])
    }

    func testTheComposedCycleObeysTheRules() throws {
        let base = try standard(.ru)
        guard
            case .failure(let lastGate) = try compose(
                "# Задача\n## Приёмка {id: acceptance, drop}\n", over: base)
        else { return XCTFail("expected a failure") }
        XCTAssertEqual(lastGate.message, "The last stage of the task cycle must be a gate.")
        XCTAssertEqual(lastGate.line, 2)

        var many = "# Задача\n"
        for index in 0..<13 { many += "## Новый \(index) {id: n\(index), before: acceptance}\n" }
        guard case .failure(let tooMany) = try compose(many, over: base)
        else { return XCTFail("expected a failure") }
        XCTAssertEqual(tooMany.message, "A cycle has more than 20 stages.")
        XCTAssertEqual(tooMany.line, 15)

        guard
            case .failure(let twice) = try compose(
                "# Задача\n## Новый {id: review, before: acceptance}\n", over: base)
        else { return XCTFail("expected a failure") }
        XCTAssertEqual(twice.message, "Two stages of a cycle have the id review.")
        XCTAssertEqual(twice.line, 3)
    }

    func testTheOverlayRefusesWhatTheFullFileRefuses() {
        func failure(_ body: String) -> TrackerWorkflowIssue? {
            if case .failure(let issue) = TrackerWorkflowOverlay.parse(mark + "\n" + body) {
                return issue
            }
            return nil
        }
        XCTAssertEqual(failure("# Task\n# Задача\n")?.line, 3)
        XCTAssertEqual(failure("# Task\n## A {on: done}\n## B {on: done}\n")?.line, 4)
        XCTAssertEqual(failure("# Task\n## A {id: Bad Id}\n")?.line, 3)
        XCTAssertEqual(failure("# Task\n## !!! {after: x}\n")?.line, 3)
        XCTAssertEqual(
            failure("# Task\n## " + String(repeating: "x", count: 61) + "\n")?.line, 3)
    }

    // Task 104: an addition adds to the base's except and to its texts for a
    // type; replace takes both, as every tag and text; a stage it does not
    // touch keeps them.
    func testAnAdditionAddsToTheTypeMarks() throws {
        let base = try TrackerWorkflow.parse(
            """
            # Task
            ## Design {id: design, gate, optional, except: bug}
            Sketch it.
            ### Bug {type: bug}
            Say what breaks.
            ## Plan {id: plan, optional, except: debt}
            ### Debt {type: debt}
            Keep it short.
            ## Build {id: build}
            Do it.
            ### Bug {type: bug}
            Red first.
            ## Accept {id: accept, gate}
            # Epic
            ## Work {id: work}
            """
        ).get()
        let composed = try compose(
            """
            # Task
            ## Design {id: design, except: debt}
            ### Bug {type: bug}
            And where.
            ### Feature {type: feature}
            Show it.
            ## Plan {id: plan, optional, replace}
            Plan it.
            ## Build {id: build}
            ## Probe {id: probe, after: build, except: feature}
            ### Bug {type: bug}
            Try the case.
            # Epic
            ## Work {id: work, except: bug}
            ### Bug {type: bug}
            No type here.
            """, over: base
        ).get()
        let task = try XCTUnwrap(composed.cycles[.task])
        let design = try XCTUnwrap(task.stage("design"))
        XCTAssertEqual(design.except, [.bug, .debt])
        XCTAssertEqual(design.typeTexts, [.bug: "Say what breaks.\n\nAnd where.", .feature: "Show it."])
        let plan = try XCTUnwrap(task.stage("plan"))
        XCTAssertEqual(plan.except, [])
        XCTAssertEqual(plan.typeTexts, [:])
        XCTAssertEqual(plan.text, "Plan it.")
        XCTAssertEqual(task.stage("build")?.typeTexts, [.bug: "Red first."])
        XCTAssertEqual(task.stage("probe")?.except, [.feature])
        XCTAssertEqual(task.stage("probe")?.typeTexts, [.bug: "Try the case."])
        XCTAssertEqual(task.stage("accept")?.except, [])
        let work = try XCTUnwrap(composed.cycles[.epic]?.stage("work"))
        XCTAssertEqual(work.except, [])
        XCTAssertEqual(work.text, "### Bug {type: bug}\nNo type here.")
        XCTAssertEqual(composed.warnings.map(\.line), [15, 16])

        // An except an addition puts on the last stage breaks the result.
        guard
            case .failure(let issue) = try compose(
                "# Task\n## Accept {id: accept, except: bug}\n", over: base)
        else { return XCTFail("expected a failure") }
        XCTAssertEqual(issue.line, 3)

        // A type section before the first stage goes to no stage, and warns
        // (review of task 104, finding 7).
        let loose = try compose(
            "# Task\n### Loose {type: bug}\nLost.\n## Build {id: build}\n", over: base
        ).get()
        XCTAssertEqual(loose.warnings.map(\.line), [3])
        XCTAssertEqual(
            loose.warnings.first?.message,
            "A type section belongs under a stage of the task cycle; ignored.")
        XCTAssertEqual(loose.cycles[.task]?.stage("build")?.typeTexts, [.bug: "Red first."])
    }

    func testTheDocumentTellsAnOverlayFromAFullFile() throws {
        guard case .overlay = try TrackerWorkflowDocument.parse("  " + mark + "  \n# Task\n").get()
        else { return XCTFail("expected an overlay") }
        guard
            case .full = try TrackerWorkflowDocument.parse(TrackerWorkflowStandard.copyText(.ru))
                .get()
        else { return XCTFail("expected a full file") }
        guard
            case .failure(let issue) = TrackerWorkflowDocument.parse(
                "<!-- saqlume-workflow: 1 -->\n# Epic\n")
        else { return XCTFail("expected a failure") }
        XCTAssertEqual(issue.line, 2)
    }

    // MARK: - Additions to a reviewer's brief (task 388)

    // An addition's brief section goes after the base's; a stage it replaces
    // keeps only the addition's: the core of the brief is the app's, and no
    // `replace` reaches it.
    func testAnAdditionAddsToTheBriefAndReplaceTakesOnlyTheAdditions() throws {
        let base = try TrackerWorkflow.parse(
            """
            # Task
            ## Design {id: design, gate}
            Sketch it.
            ### Brief {brief}
            The owner's line.
            ## Review {id: review, rounds: 3, findings}
            Review it.
            ### Brief {brief}
            Read the bar.
            ## Accept {id: accept, gate}
            """
        ).get()
        let composed = try compose(
            """
            # Task
            ## Design {id: design}
            ### Brief {brief}
            The project's line.
            ## Review {id: review, rounds: 3, findings, replace}
            Review it here.
            ### Brief {brief}
            Only this.
            """, over: base
        ).get()
        let task = try XCTUnwrap(composed.cycles[.task])
        XCTAssertEqual(task.stage("design")?.brief, "The owner's line.\n\nThe project's line.")
        XCTAssertEqual(task.stage("design")?.text, "Sketch it.")
        XCTAssertEqual(task.stage("review")?.brief, "Only this.")
        XCTAssertEqual(task.stage("review")?.text, "Review it here.")
    }

    // The judge's section goes the same way (task 389).
    func testAnAdditionAddsToTheJudgesBriefAndReplaceTakesOnlyTheAdditions() throws {
        let base = try TrackerWorkflow.parse(
            """
            # Task
            ## Design {id: design, gate}
            Sketch it.
            ### Judge {judge}
            The owner's line.
            ## Review {id: review, rounds: 3, findings}
            Review it.
            ### Judge {judge}
            Read the bar.
            ## Accept {id: accept, gate}
            """
        ).get()
        let composed = try compose(
            """
            # Task
            ## Design {id: design}
            ### Judge {judge}
            The project's line.
            ## Review {id: review, rounds: 3, findings, replace}
            Review it here.
            ### Judge {judge}
            Only this.
            """, over: base
        ).get()
        let task = try XCTUnwrap(composed.cycles[.task])
        XCTAssertEqual(task.stage("design")?.judge, "The owner's line.\n\nThe project's line.")
        XCTAssertEqual(task.stage("design")?.text, "Sketch it.")
        XCTAssertEqual(task.stage("design")?.brief, "")
        XCTAssertEqual(task.stage("review")?.judge, "Only this.")
    }

    // Who reviews is a setting, not a text: a key an addition names stands in
    // for the base's, and one it does not name stays (task 390).
    func testAnAdditionNamesWhoReviewsInPlaceOfTheBase() throws {
        let base = try TrackerWorkflow.parse(
            """
            # Task
            ## Review {id: review, rounds: 3, findings}
            Review it.
            ### Who {agents}
            reviewer: codex
            judge: claude opus high
            ## Accept {id: accept, gate}
            """
        ).get()
        let composed = try compose(
            """
            # Task
            ## Review {id: review}
            ### Who {agents}
            reviewer: claude, codex gpt-6 low
            """, over: base
        ).get()
        let review = try XCTUnwrap(composed.cycles[.task]?.stage("review"))
        XCTAssertEqual(review.agents.text, "reviewer: claude, codex gpt-6 low\njudge: claude opus high")
        XCTAssertEqual(review.text, "Review it.")
        XCTAssertEqual(composed.cycles[.task]?.reviewAgents, review.agents)
        XCTAssertEqual(composed.cycles[.task]?.variant(for: .bug).stage("review")?.agents, review.agents)
    }
}
