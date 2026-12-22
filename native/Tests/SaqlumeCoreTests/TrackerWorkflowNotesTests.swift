import Foundation
import XCTest

@testable import SaqlumeCore

/// The owner's notes of a stage written into a workflow file (task 103).
final class TrackerWorkflowNotesTests: XCTestCase {
    private func standard(_ language: AppLanguage.Resolved) -> TrackerWorkflow {
        guard
            case .success(let workflow) = TrackerWorkflow.parse(TrackerWorkflowStandard.copyText(language))
        else { fatalError("the standard workflow does not parse") }
        return workflow
    }

    private func stage(_ id: String, _ language: AppLanguage.Resolved = .ru) -> TrackerStage {
        standard(language).cycles[.task]!.stage(id)!
    }

    private func addition(_ language: AppLanguage.Resolved = .ru) -> String {
        TrackerWorkflowMarkdown.overlayTemplate(
            over: standard(language), forProject: true, language: language)
    }

    /// The task cycle [file] gives over the standard.
    private func cycle(_ file: String, _ language: AppLanguage.Resolved = .ru) -> TrackerCycle {
        switch TrackerWorkflowDocument.parse(file) {
        case .success(.full(let workflow)):
            return workflow.cycles[.task]!
        case .success(.overlay(let overlay)):
            guard case .success(let workflow) = overlay.applied(to: standard(language)) else {
                XCTFail("the addition does not apply")
                return standard(language).cycles[.task]!
            }
            return workflow.cycles[.task]!
        case .failure(let issue):
            XCTFail("the file does not parse: \(issue)")
            return standard(language).cycles[.task]!
        }
    }

    private let key = TrackerWorkflowNotes.Key(task: 125, at: "2026-12-05 10:20")
    private let added = "2026-12-06 17:30"

    // In an addition from the template: the rule goes under a new notes
    // heading of the stage's section, and a session reads it as the stage's
    // text without the comment; the other stages keep their own.
    func testARuleInAnAdditionIsTheStagesText() throws {
        let file = try TrackerWorkflowNotes.adding(
            "Кнопки диалога —\n справа.", key: key, added: added, stage: stage("build"), to: addition(),
            language: .ru)
        XCTAssertTrue(
            file.contains(
                "## Реализация {id: build}\n\n### Замечания владельца\n"
                    + "- Кнопки диалога — справа. <!-- rule #125 2026-12-05 10:20, added 2026-12-06 17:30 -->\n"
            ))
        let build = cycle(file).stage("build")!
        XCTAssertTrue(
            build.text.hasSuffix("### Замечания владельца\n- Кнопки диалога — справа."), build.text)
        XCTAssertFalse(build.text.contains("<!--"))
        XCTAssertEqual(cycle(file).stage("design")?.text, stage("design").text)
        // A bug's variant reads it too.
        XCTAssertTrue(
            cycle(file).variant(for: .bug).stage("build")!.text.contains("- Кнопки диалога — справа."))
        XCTAssertEqual(
            TrackerWorkflowNotes.marks(in: file, stage: stage("build")).rules,
            [TrackerWorkflowNotes.Rule(text: "Кнопки диалога — справа.", key: key, added: added)])
    }

    // A second rule goes under the first; a return that is a rule already
    // is not made one again.
    func testASecondRuleGoesLast() throws {
        let other = TrackerWorkflowNotes.Key(task: 131, at: "2026-12-06 09:02")
        var file = try TrackerWorkflowNotes.adding(
            "первое", key: key, added: added, stage: stage("build"), to: addition(), language: .ru)
        file = try TrackerWorkflowNotes.adding(
            "второе", key: other, added: added, stage: stage("build"), to: file, language: .ru)
        XCTAssertEqual(
            TrackerWorkflowNotes.marks(in: file, stage: stage("build")).rules.map(\.text),
            ["первое", "второе"])
        XCTAssertTrue(
            cycle(file).stage("build")!.text.hasSuffix("### Замечания владельца\n- первое\n- второе"))
        XCTAssertEqual(file.components(separatedBy: "### Замечания владельца").count, 2)
        XCTAssertThrowsError(
            try TrackerWorkflowNotes.adding(
                "третье", key: other, added: added, stage: stage("build"), to: file, language: .ru)
        ) { XCTAssertEqual($0 as? TrackerRefusal, .workflowChanged) }
    }

    func testAStageKeepsTenRules() throws {
        var file = addition()
        for task in 1...TrackerWorkflowNotes.maximum {
            file = try TrackerWorkflowNotes.adding(
                "правило \(task)", key: .init(task: task, at: "2026-12-05 10:00"), added: added,
                stage: stage("build"), to: file, language: .ru)
        }
        XCTAssertThrowsError(
            try TrackerWorkflowNotes.adding(
                "лишнее", key: key, added: added, stage: stage("build"), to: file, language: .ru)
        ) { XCTAssertEqual($0 as? TrackerRefusal, .stageNotesFull("build")) }
        // Another stage has room.
        XCTAssertNoThrow(
            try TrackerWorkflowNotes.adding(
                "о пробе", key: key, added: added, stage: stage("trial"), to: file, language: .ru))
    }

    // A rule taken out leaves its return let go, and the heading with
    // nothing under it goes: the stage's text is the standard's again.
    func testARuleDroppedIsLetGo() throws {
        let file = try TrackerWorkflowNotes.adding(
            "первое", key: key, added: added, stage: stage("build"), to: addition(), language: .ru)
        let dropped = try TrackerWorkflowNotes.dropping(key, stage: stage("build"), from: file)
        let marks = TrackerWorkflowNotes.marks(in: dropped, stage: stage("build"))
        XCTAssertEqual(marks.rules, [])
        XCTAssertEqual(marks.dismissed, [key])
        XCTAssertTrue(marks.knows(key))
        XCTAssertFalse(dropped.contains("Замечания владельца"))
        XCTAssertEqual(cycle(dropped).stage("build")?.text, stage("build").text)
        XCTAssertThrowsError(
            try TrackerWorkflowNotes.dropping(key, stage: stage("build"), from: dropped)
        ) {
            XCTAssertEqual($0 as? TrackerRefusal, .workflowChanged)
        }
    }

    // Of two rules one taken out: the heading stays over the other.
    func testARuleDroppedOfTwoKeepsTheHeading() throws {
        let other = TrackerWorkflowNotes.Key(task: 131, at: "2026-12-06 09:02")
        var file = try TrackerWorkflowNotes.adding(
            "первое", key: key, added: added, stage: stage("build"), to: addition(), language: .ru)
        file = try TrackerWorkflowNotes.adding(
            "второе", key: other, added: added, stage: stage("build"), to: file, language: .ru)
        let dropped = try TrackerWorkflowNotes.dropping(key, stage: stage("build"), from: file)
        XCTAssertEqual(
            TrackerWorkflowNotes.marks(in: dropped, stage: stage("build")).rules.map(\.text), ["второе"])
        XCTAssertTrue(
            cycle(dropped).stage("build")!.text.hasSuffix("### Замечания владельца\n- второе"))
    }

    // A return let go is a comment alone: the stage's text does not change,
    // and letting it go again changes nothing.
    func testAReturnLetGoChangesNoText() throws {
        let file = try TrackerWorkflowNotes.dismissing(
            key, stage: stage("build"), in: addition(), language: .ru)
        XCTAssertEqual(TrackerWorkflowNotes.marks(in: file, stage: stage("build")).dismissed, [key])
        XCTAssertEqual(cycle(file).stage("build")?.text, stage("build").text)
        XCTAssertEqual(
            try TrackerWorkflowNotes.dismissing(key, stage: stage("build"), in: file, language: .ru), file
        )
        XCTAssertThrowsError(
            try TrackerWorkflowNotes.adding(
                "поздно", key: key, added: added, stage: stage("build"), to: file, language: .ru)
        ) { XCTAssertEqual($0 as? TrackerRefusal, .workflowChanged) }
    }

    // A full file: the rule goes after the stage's type sections, and the
    // plain heading closes them, so every type reads it.
    func testARuleInAFullFileFollowsTheTypeSections() throws {
        let full = TrackerWorkflowStandard.copyText(.ru)
        XCTAssertFalse(stage("build").typeTexts.isEmpty)
        let file = try TrackerWorkflowNotes.adding(
            "общее", key: key, added: added, stage: stage("build"), to: full, language: .ru)
        let build = cycle(file).stage("build")!
        XCTAssertTrue(build.text.hasSuffix("### Замечания владельца\n- общее"), build.text)
        XCTAssertEqual(build.typeTexts, stage("build").typeTexts)
        for type in TrackerTaskType.standard {
            XCTAssertTrue(
                cycle(file).variant(for: type).stage("build")!.text.contains("- общее"), "\(type)")
        }
    }

    // An addition without the stage's section gets one at the end of the
    // task cycle; one without a task cycle, the cycle too.
    func testAnAdditionWithoutTheSectionGetsOne() throws {
        let bare =
            TrackerWorkflowDocument.extendsMark
            + "\n\n# Задача\n\n## Проектирование {id: design}\n\n# Эпик\n"
        let file = try TrackerWorkflowNotes.adding(
            "правило", key: key, added: added, stage: stage("build"), to: bare, language: .ru)
        XCTAssertTrue(
            file.contains("## Проектирование {id: design}\n\n## Реализация {id: build}\n\n### Замечания"))
        XCTAssertTrue(cycle(file).stage("build")!.text.hasSuffix("- правило"))
        let empty = TrackerWorkflowDocument.extendsMark + "\n"
        let made = try TrackerWorkflowNotes.adding(
            "правило", key: key, added: added, stage: stage("build"), to: empty, language: .ru)
        XCTAssertTrue(cycle(made).stage("build")!.text.hasSuffix("- правило"))
    }

    // A section found by its name, without a key; the English heading is
    // read as well as the Russian one.
    func testASectionByNameAndAnEnglishHeading() throws {
        let file =
            TrackerWorkflowDocument.extendsMark + "\n\n# Task\n\n## Build\n\n### Owner's notes\n"
            + "- keep it short <!-- rule #7 2026-12-01 09:00, added 2026-12-02 10:00 -->\n"
        let build = stage("build", .en)
        XCTAssertEqual(
            TrackerWorkflowNotes.marks(in: file, stage: build).rules.map(\.text), ["keep it short"])
        let more = try TrackerWorkflowNotes.adding(
            "and clear", key: key, added: added, stage: build, to: file, language: .ru)
        XCTAssertTrue(
            cycle(more, .en).stage("build")!.text.hasSuffix(
                "### Owner's notes\n- keep it short\n- and clear"))
    }

    func testARuleIsOneLineWithoutCommentMarks() throws {
        XCTAssertEqual(try TrackerWorkflowNotes.note("  один\n\nдва  три "), "один два три")
        for bad in ["", " \n ", "a <!-- b", "a --> b", String(repeating: "я", count: 501)] {
            XCTAssertThrowsError(try TrackerWorkflowNotes.note(bad)) {
                XCTAssertEqual($0 as? TrackerRefusal, .badNote)
            }
        }
        XCTAssertNoThrow(try TrackerWorkflowNotes.note(String(repeating: "я", count: 500)))
    }

    // Review of task 103, findings 1 and 23: a task cycle with no lines,
    // last in the file or followed by another cycle, gets the section
    // inside it; the eleventh rule is refused, ten being the most.
    func testAnEmptyTaskCycleGetsTheSection() throws {
        for bare in [
            TrackerWorkflowDocument.extendsMark + "\n\n# Задача\n# Эпик\n",
            TrackerWorkflowDocument.extendsMark + "\n\n# Задача",
        ] {
            let file = try TrackerWorkflowNotes.adding(
                "правило", key: key, added: added, stage: stage("build"), to: bare, language: .ru)
            XCTAssertTrue(cycle(file).stage("build")!.text.hasSuffix("- правило"), file)
            XCTAssertTrue(file.hasPrefix(TrackerWorkflowDocument.extendsMark + "\n\n# Задача\n\n## Реализация"), file)
        }
        XCTAssertEqual(TrackerWorkflowNotes.maximum, 10)
    }

    // Finding 5: of two sections of the stage the later is written to, as
    // a `replace` there would cover the earlier; both are read.
    func testARuleGoesToTheLastSectionOfTheStage() throws {
        let file =
            TrackerWorkflowDocument.extendsMark
            + "\n\n# Задача\n\n## Реализация {id: build}\n\nпервое\n\n"
            + "## Реализация {id: build, replace}\n\nсвоё\n"
        let other = TrackerWorkflowNotes.Key(task: 131, at: "2026-12-06 09:02")
        var more = try TrackerWorkflowNotes.adding(
            "правило", key: key, added: added, stage: stage("build"), to: file, language: .ru)
        XCTAssertEqual(cycle(more).stage("build")?.text, "своё\n\n### Замечания владельца\n- правило")
        more = try TrackerWorkflowNotes.dismissing(other, stage: stage("build"), in: more, language: .ru)
        let early = more.replacingOccurrences(
            of: "первое", with: "первое\n<!-- dismissed #7 2026-12-01 09:00 -->")
        let marks = TrackerWorkflowNotes.marks(in: early, stage: stage("build"))
        XCTAssertEqual(marks.rules.map(\.key), [key])
        XCTAssertEqual(marks.dismissed, [other, .init(task: 7, at: "2026-12-01 09:00")])
        let dropped = try TrackerWorkflowNotes.dropping(key, stage: stage("build"), from: more)
        XCTAssertEqual(cycle(dropped).stage("build")?.text, "своё")
    }

    // Finding 8: a heading in a code block or indented is no heading to a
    // session, and none to the notes either.
    func testANotesHeadingInACodeBlockIsNone() throws {
        let file =
            TrackerWorkflowDocument.extendsMark
            + "\n\n# Задача\n\n## Реализация {id: build}\n\nпример:\n\n```\n### Замечания владельца\n```\n"
            + "\n   ### Замечания владельца\n"
        let more = try TrackerWorkflowNotes.adding(
            "правило", key: key, added: added, stage: stage("build"), to: file, language: .ru)
        XCTAssertTrue(more.contains("```\n### Замечания владельца\n```\n"), more)
        XCTAssertTrue(more.hasSuffix("\n\n### Замечания владельца\n- правило <!-- rule #125 2026-12-05 10:20, added 2026-12-06 17:30 -->\n"), more)
        XCTAssertTrue(cycle(more).stage("build")!.text.hasSuffix("### Замечания владельца\n- правило"))
        // A rule's line in a code block is no rule.
        let shown = file.replacingOccurrences(
            of: "```\n### Замечания владельца\n```",
            with: "```\n- старое <!-- rule #7 2026-12-01 09:00, added 2026-12-02 10:00 -->\n```")
        XCTAssertEqual(TrackerWorkflowNotes.marks(in: shown, stage: stage("build")).rules, [])
    }

    // Finding 19: under a notes heading before the type sections the rule
    // goes under it, and the type sections keep their text.
    func testARuleUnderAHeadingBeforeTheTypeSections() throws {
        let file =
            TrackerWorkflowDocument.extendsMark
            + "\n\n# Задача\n\n## Реализация {id: build}\n\nобщее\n\n### Замечания владельца\n"
            + "- старое <!-- rule #7 2026-12-01 09:00, added 2026-12-02 10:00 -->\n\n"
            + "### Баг {type: bug}\n\nсначала тест\n"
        let more = try TrackerWorkflowNotes.adding(
            "новое", key: key, added: added, stage: stage("build"), to: file, language: .ru)
        let build = cycle(more).stage("build")!
        XCTAssertTrue(build.text.hasSuffix("общее\n\n### Замечания владельца\n- старое\n- новое"), build.text)
        XCTAssertEqual(build.typeTexts, cycle(file).stage("build")!.typeTexts)
        XCTAssertFalse(build.typeTexts.isEmpty)
    }

    // Finding 13: the text of a rule leaves out other comments; a let-go
    // mark after the rule's on its line keeps the rule a rule and stays
    // when it is taken out.
    func testOtherCommentsOnARulesLine() throws {
        let other = TrackerWorkflowNotes.Key(task: 9, at: "2026-12-03 08:00")
        let file =
            TrackerWorkflowDocument.extendsMark
            + "\n\n# Задача\n\n## Реализация {id: build}\n\n### Замечания владельца\n"
            + "- коротко <!-- моё --> <!-- rule #125 2026-12-05 10:20, added 2026-12-06 17:30 -->"
            + " <!-- dismissed #9 2026-12-03 08:00 -->\n"
        let marks = TrackerWorkflowNotes.marks(in: file, stage: stage("build"))
        XCTAssertEqual(marks.rules, [.init(text: "коротко", key: key, added: added)])
        XCTAssertEqual(marks.dismissed, [other])
        let dropped = try TrackerWorkflowNotes.dropping(key, stage: stage("build"), from: file)
        let left = TrackerWorkflowNotes.marks(in: dropped, stage: stage("build"))
        XCTAssertEqual(left.rules, [])
        XCTAssertEqual(left.dismissed, [other, key])
    }

    // Finding 14: a file with CRLF stays one.
    func testAFileKeepsItsLineBreaks() throws {
        let file = addition().replacingOccurrences(of: "\n", with: "\r\n")
        let more = try TrackerWorkflowNotes.adding(
            "правило", key: key, added: added, stage: stage("build"), to: file, language: .ru)
        XCTAssertEqual(more.replacingOccurrences(of: "\r\n", with: "").contains("\n"), false)
        XCTAssertTrue(more.hasSuffix("\r\n"))
        XCTAssertEqual(TrackerWorkflowNotes.marks(in: more, stage: stage("build")).rules.map(\.key), [key])
        let dropped = try TrackerWorkflowNotes.dropping(key, stage: stage("build"), from: more)
        XCTAssertEqual(dropped.replacingOccurrences(of: "\r\n", with: "").contains("\n"), false)
    }

    // Review of task 164, finding 5: a key names its return by the moment
    // when its time says the offset, however spelled.
    func testAKeyIsTheMomentItNames() {
        typealias Key = TrackerWorkflowNotes.Key
        let feed = Key(task: 2, at: "2026-12-05 10:20 +00:00", nth: 2)
        for same in ["2026-12-05 10:20:00 +00:00", "2026-12-05 13:20 +03:00", "2026-12-05 10:20:00 -00:00"] {
            XCTAssertEqual(Key(task: 2, at: same, nth: 2), feed, same)
            XCTAssertEqual(Set([Key(task: 2, at: same, nth: 2)]).contains(feed), true, same)
        }
        XCTAssertNotEqual(Key(task: 2, at: "2026-12-05 10:20:01 +00:00", nth: 2), feed)
        XCTAssertNotEqual(Key(task: 2, at: "2026-12-05 10:20 +00:00"), feed)
        XCTAssertNotEqual(Key(task: 3, at: "2026-12-05 10:20 +00:00", nth: 2), feed)
        // Without an offset a time is a moment only in a zone: alike as written.
        XCTAssertNotEqual(Key(task: 2, at: "2026-12-05 10:20", nth: 2), feed)
        XCTAssertEqual(Key(task: 2, at: "2026-12-05 10:20"), Key(task: 2, at: "2026-12-05 10:20"))
        var marks = TrackerWorkflowNotes.Marks()
        marks.dismissed.insert(Key(task: 2, at: "2026-12-05 10:20:00 +00:00", nth: 2))
        XCTAssertTrue(marks.knows(feed))
    }

    func testAStampIsTheFeedsTime() {
        let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
        let date = TrackerStageJourney.time("2026-12-05 10:20", zone: zone)!
        XCTAssertEqual(TrackerWorkflowNotes.stamp(date, zone: zone), "2026-12-05 10:20:00 +05:00")
        XCTAssertEqual(TrackerStageJourney.time("2026-12-05 10:20 +05:00", zone: .gmt), date)
    }

    // Task 163: marks with their times' offsets are read back as written,
    // beside one from before, without.
    func testAMarkKeepsItsTimesOffset() throws {
        let stamp = "2026-12-06 17:30 +05:00"
        let own = TrackerWorkflowNotes.Key(task: 125, at: stamp, nth: 2)
        var file = try TrackerWorkflowNotes.adding(
            "правило", key: own, added: stamp, seen: [own, .init(task: 7, at: stamp)], stage: stage("build"),
            to: addition(), language: .ru)
        file = try TrackerWorkflowNotes.dismissing(
            .init(task: 8, at: stamp), stage: stage("build"), in: file, language: .ru)
        file = try TrackerWorkflowNotes.dismissing(key, stage: stage("build"), in: file, language: .ru)
        XCTAssertTrue(file.contains("<!-- rule #125 \(stamp)/2, added \(stamp), seen #7 #125/2 -->"), file)
        let marks = TrackerWorkflowNotes.marks(in: file, stage: stage("build"))
        XCTAssertEqual(
            marks.rules,
            [TrackerWorkflowNotes.Rule(text: "правило", key: own, added: stamp, seen: [own, .init(task: 7, at: stamp)])])
        XCTAssertTrue(marks.knows(.init(task: 8, at: stamp)))
        XCTAssertTrue(marks.knows(key))
        XCTAssertFalse(marks.knows(.init(task: 8, at: "2026-12-06 17:30")))
    }

    // Task 163: two returns of one task to a stage in one minute are two
    // marks. Letting the second go leaves the first offered, and the second
    // is written with its number in the minute.
    func testTwoReturnsOfAMinuteAreTwoMarks() throws {
        let second = TrackerWorkflowNotes.Key(task: 125, at: "2026-12-05 10:20", nth: 2)
        let file = try TrackerWorkflowNotes.dismissing(second, stage: stage("build"), in: addition(), language: .ru)
        XCTAssertTrue(file.contains("<!-- dismissed #125 2026-12-05 10:20/2 -->"), file)
        let marks = TrackerWorkflowNotes.marks(in: file, stage: stage("build"))
        XCTAssertTrue(marks.knows(second))
        XCTAssertFalse(marks.knows(key))

        let rule = try TrackerWorkflowNotes.adding(
            "правило", key: key, added: added, stage: stage("build"), to: file, language: .ru)
        XCTAssertTrue(rule.contains("<!-- rule #125 2026-12-05 10:20, added 2026-12-06 17:30 -->"), rule)
        let both = TrackerWorkflowNotes.marks(in: rule, stage: stage("build"))
        XCTAssertEqual(both.rules.map(\.key), [key])
        XCTAssertEqual(both.dismissed, [second])
        let dropped = try TrackerWorkflowNotes.dropping(key, stage: stage("build"), from: rule)
        XCTAssertEqual(TrackerWorkflowNotes.marks(in: dropped, stage: stage("build")).dismissed, [key, second])
    }

    // Task 163: a mark from before the numbers is the first return of its
    // minute, as it was; a rule of the second return is written and read
    // with its number.
    func testAMarkWithoutANumberIsTheFirstOfItsMinute() throws {
        // The first of a minute is written as every mark was before.
        let file = try TrackerWorkflowNotes.dismissing(key, stage: stage("build"), in: addition(), language: .ru)
        XCTAssertTrue(file.contains("<!-- dismissed #125 2026-12-05 10:20 -->"), file)
        var marks = TrackerWorkflowNotes.marks(in: file, stage: stage("build"))
        XCTAssertEqual(marks.dismissed, [key])
        let second = TrackerWorkflowNotes.Key(task: 125, at: "2026-12-05 10:20", nth: 2)
        let rule = try TrackerWorkflowNotes.adding(
            "правило", key: second, added: added, stage: stage("build"), to: file, language: .ru)
        XCTAssertTrue(rule.contains("<!-- rule #125 2026-12-05 10:20/2, added 2026-12-06 17:30 -->"), rule)
        marks = TrackerWorkflowNotes.marks(in: rule, stage: stage("build"))
        XCTAssertEqual(marks.rules.map(\.key), [second])
        XCTAssertEqual(marks.dismissed, [key])
    }

    // Task 163: a rule keeps the returns its minute had when it was written,
    // and reads them back; one from before keeps none.
    func testARuleKeepsTheReturnsItsMinuteHad() throws {
        let seen: Set<TrackerWorkflowNotes.Key> = [
            .init(task: 125, at: added), .init(task: 7, at: added, nth: 2),
        ]
        let file = try TrackerWorkflowNotes.adding(
            "правило", key: key, added: added, seen: seen, stage: stage("build"), to: addition(), language: .ru)
        XCTAssertTrue(
            file.contains("<!-- rule #125 2026-12-05 10:20, added 2026-12-06 17:30, seen #7/2 #125 -->"), file)
        XCTAssertEqual(TrackerWorkflowNotes.marks(in: file, stage: stage("build")).rules.first?.seen, seen)

        let old = try TrackerWorkflowNotes.adding(
            "правило", key: key, added: added, stage: stage("build"), to: addition(), language: .ru)
        XCTAssertTrue(old.contains("<!-- rule #125 2026-12-05 10:20, added 2026-12-06 17:30 -->"), old)
        let rule = try XCTUnwrap(TrackerWorkflowNotes.marks(in: old, stage: stage("build")).rules.first)
        XCTAssertEqual(rule.key, key)
        XCTAssertEqual(rule.seen, [])
    }

    // Task 163: a return in the rule's minute counts as after it when the
    // rule did not see it, and its own return never does; an earlier minute
    // never, a later one always.
    func testAReturnOfTheRulesMinuteNotSeenIsAfter() {
        let zone = TimeZone(identifier: "UTC")!
        let at = TrackerStageJourney.time(added, zone: zone)!
        let rule = TrackerWorkflowNotes.Rule(
            text: "правило", key: .init(task: 125, at: added), added: added,
            seen: [.init(task: 125, at: added), .init(task: 7, at: added)])
        XCTAssertFalse(rule.isAfter(.init(task: 125, at: added), at: at, added: at))
        XCTAssertFalse(rule.isAfter(.init(task: 7, at: added), at: at, added: at))
        XCTAssertTrue(rule.isAfter(.init(task: 7, at: added, nth: 2), at: at, added: at))
        XCTAssertTrue(rule.isAfter(.init(task: 8, at: added), at: at, added: at))
        XCTAssertFalse(rule.isAfter(.init(task: 8, at: added), at: at - 60, added: at))
        XCTAssertTrue(rule.isAfter(.init(task: 8, at: added), at: at + 60, added: at))
        // A return of the rule's moment written at another offset is the
        // one the rule saw when its task and number say so.
        let east = "2026-12-06 22:30 +05:00"
        let there = "2026-12-06 20:30 +03:00"
        let moved = TrackerWorkflowNotes.Rule(
            text: "правило", key: .init(task: 125, at: east), added: east, seen: [.init(task: 7, at: east)])
        let moment = TrackerStageJourney.time(there, zone: zone)!
        XCTAssertEqual(moment, TrackerStageJourney.time(east, zone: zone))
        XCTAssertFalse(moved.isAfter(.init(task: 7, at: there), at: moment, added: moment))
        XCTAssertTrue(moved.isAfter(.init(task: 8, at: there), at: moment, added: moment))
        // A mark from before task 163 saw nothing: its own return is still
        // not after it.
        let old = TrackerWorkflowNotes.Rule(text: "правило", key: .init(task: 125, at: added), added: added)
        XCTAssertFalse(old.isAfter(.init(task: 125, at: added), at: at, added: at))
    }

    // Review of task 163, finding 3: a rule written with its offset in one
    // zone, its feed read after a restart in a zone further west. The old
    // times, its own return's among them, now read later than the rule, yet
    // were written before it; one that says its offset is read as it is.
    func testAReturnWithoutItsOffsetIsNotAfterARuleWithOne() {
        let west = TimeZone(identifier: "America/New_York")!
        let added = "2026-12-05 10:21 +00:00"
        let then = TrackerStageJourney.time(added, zone: west)!
        let rule = TrackerWorkflowNotes.Rule(text: "правило", key: key, added: added)
        let read = TrackerStageJourney.time(key.at, zone: west)!
        XCTAssertGreaterThan(read, then)
        XCTAssertFalse(rule.isAfter(key, at: read, added: then))
        XCTAssertFalse(rule.isAfter(.init(task: 7, at: "2026-12-05 10:15"), at: read, added: then))
        XCTAssertTrue(rule.isAfter(.init(task: 7, at: "2026-12-05 10:22 +00:00"), at: then + 60, added: then))
        // Its own return is never after it.
        let own = TrackerWorkflowNotes.Key(task: 125, at: "2026-12-05 10:22 +00:00")
        let ruleOfItsMinute = TrackerWorkflowNotes.Rule(text: "правило", key: own, added: added)
        XCTAssertFalse(ruleOfItsMinute.isAfter(own, at: then + 60, added: then))
    }

    // Review of task 163, finding 10: a mark's numbers as long as the route
    // lets a press have, `Int32.max`, are read back.
    func testAMarkReadsNumbersOfTenDigits() throws {
        let big = Int(Int32.max)
        let stamp = "2026-12-06 17:30 +05:00"
        let own = TrackerWorkflowNotes.Key(task: big, at: stamp, nth: big)
        let gone = TrackerWorkflowNotes.Key(task: big, at: stamp, nth: big - 1)
        var file = try TrackerWorkflowNotes.adding(
            "правило", key: own, added: stamp, seen: [own], stage: stage("build"), to: addition(), language: .ru)
        file = try TrackerWorkflowNotes.dismissing(gone, stage: stage("build"), in: file, language: .ru)
        let marks = TrackerWorkflowNotes.marks(in: file, stage: stage("build"))
        XCTAssertEqual(marks.rules, [TrackerWorkflowNotes.Rule(text: "правило", key: own, added: stamp, seen: [own])])
        XCTAssertTrue(marks.knows(gone), file)
    }

    /// Task 169: a rule written after a code block that runs to the file's
    /// end closes the block first, so it is read as a rule.
    func testARuleAfterAnOpenCodeBlockIsARule() throws {
        let file = TrackerWorkflowDocument.extendsMark
            + "\n# Задача\n## Реализация {id: build}\nСобери:\n```sh\nmake\n"
        let after = try TrackerWorkflowNotes.adding(
            "правило", key: key, added: added, stage: stage("build"), to: file, language: .ru)
        let build = cycle(after).stage("build")!
        XCTAssertTrue(build.text.contains("Собери:\n```sh\nmake\n```\n"), build.text)
        XCTAssertTrue(build.text.hasSuffix("### Замечания владельца\n- правило"), build.text)
        XCTAssertEqual(TrackerWorkflowNotes.marks(in: after, stage: stage("build")).rules.count, 1)
    }

    /// Task 169's review, finding 3: a rule written after a `<!--` left as
    /// text does not end it as a comment: the rule and the stage's code stay.
    func testARuleAfterAnOpenCommentMarkKeepsTheTextBefore() throws {
        let file = "# Task\n## Build {id: build, gate}\nKeep <!-- this\n```sh\nmake\n"
        let workflow = try TrackerWorkflow.parse(file).get()
        let build = try XCTUnwrap(workflow.cycles[.task]?.stage("build"))
        let after = try TrackerWorkflowNotes.adding(
            "rule", key: key, added: added, stage: build, to: file, language: .en)
        XCTAssertEqual(TrackerWorkflowNotes.marks(in: after, stage: build).rules.count, 1)
        let read = try TrackerWorkflow.parse(after).get().cycles[.task]?.stage("build")?.text
        XCTAssertEqual(read, "Keep <!\\-- this\n```sh\nmake\n```\n\n### Owner's notes\n- rule")
    }

    /// Task 169's review, round 2: every `<!--` left as text on a line is
    /// written escaped, not only the first: the second would hide the rule.
    func testTwoOpenCommentMarksOnALineKeepTheRule() throws {
        let file = "# Task\n## Build {id: build}\nCheck <!-- one and <!-- two\n## Verify {id: verify, gate}\n"
        let workflow = try TrackerWorkflow.parse(file).get()
        let build = try XCTUnwrap(workflow.cycles[.task]?.stage("build"))
        let after = try TrackerWorkflowNotes.adding(
            "rule", key: key, added: added, stage: build, to: file, language: .en)
        XCTAssertEqual(TrackerWorkflowNotes.marks(in: after, stage: build).rules.count, 1, after)
        XCTAssertTrue(after.contains("Check <!\\-- one and <!\\-- two\n"), after)
    }

    /// Task 169's review, round 2: a stage whose last text a comment
    /// follows over several lines gets its rule after the comment, not
    /// inside it.
    func testARuleGoesPastACommentOverSeveralLines() throws {
        let file = "# Task\n## Build {id: build}\nDescribe <!-- note\nfor the editor\n-->\n## Verify {id: verify, gate}\n"
        let workflow = try TrackerWorkflow.parse(file).get()
        let build = try XCTUnwrap(workflow.cycles[.task]?.stage("build"))
        let after = try TrackerWorkflowNotes.adding(
            "rule", key: key, added: added, stage: build, to: file, language: .en)
        XCTAssertEqual(TrackerWorkflowNotes.marks(in: after, stage: build).rules.count, 1, after)
        let read = try TrackerWorkflow.parse(after).get().cycles[.task]?.stage("build")?.text
        XCTAssertEqual(read, "Describe\n\n\n\n### Owner's notes\n- rule")
    }

    /// Task 169's review, round 3: a comment that ends on the next stage's
    /// heading line keeps the rule in its own stage: the heading goes to a
    /// line of its own, and the file reads the same.
    func testARuleStaysInItsStageWhenACommentEndsOnTheNextHeading() throws {
        let file = "# Task\n## Build {id: build}\nDescribe <!-- note\n-->## Verify {id: verify, gate}\n"
        let workflow = try TrackerWorkflow.parse(file).get()
        let build = try XCTUnwrap(workflow.cycles[.task]?.stage("build"))
        let verify = try XCTUnwrap(workflow.cycles[.task]?.stage("verify"))
        let after = try TrackerWorkflowNotes.adding(
            "rule", key: key, added: added, stage: build, to: file, language: .en)
        XCTAssertEqual(TrackerWorkflowNotes.marks(in: after, stage: build).rules.count, 1, after)
        XCTAssertEqual(TrackerWorkflowNotes.marks(in: after, stage: verify).rules.count, 0, after)
        let read = try TrackerWorkflow.parse(after).get()
        XCTAssertEqual(read.cycles[.task]?.stages.map(\.id), ["build", "verify"])
        XCTAssertEqual(read.cycles[.task]?.stage("verify")?.text, "")
    }

    /// Task 169: a stage's new section made at the cycle's end, after a
    /// code block that runs to the file's end, is a section.
    func testANewSectionAfterAnOpenCodeBlockIsASection() throws {
        let file = TrackerWorkflowDocument.extendsMark
            + "\n# Задача\n## Реализация {id: build}\nСобери:\n```sh\nmake\n"
        let after = try TrackerWorkflowNotes.adding(
            "правило", key: key, added: added, stage: stage("design"), to: file, language: .ru)
        XCTAssertTrue(cycle(after).stage("design")!.text.hasSuffix("- правило"), after)
        XCTAssertTrue(cycle(after).stage("build")!.text.hasSuffix("```sh\nmake\n```"), after)
    }
}

// MARK: - A type's own file (task 424, step 6)

extension TrackerWorkflowNotesTests {
    private func postStage(_ id: String) throws -> TrackerStage {
        guard case .success(let file) = TrackerTypeFile.parse(TrackerTypedProject.postFile, key: TrackerTypedProject.post),
            case .full(let workflow) = file.document, let stage = workflow.cycles[.task]?.stage(id)
        else { throw XCTSkip("the post's file does not read") }
        return stage
    }

    // In a type's file every `##` is a stage of its cycle: its `#` heading
    // is the type's, not a task heading. Read as a workflow file, it has no
    // section of the stage.
    func testARuleInATypesFileStandsUnderItsStage() throws {
        let draft = try postStage("draft")
        let key = TrackerWorkflowNotes.Key(task: 7, at: "2026-12-05 10:20")
        let file = try TrackerWorkflowNotes.adding(
            "Short lines.", key: key, added: "2026-12-06 17:30", stage: draft, to: TrackerTypedProject.postFile,
            kind: .type, language: .en)
        XCTAssertTrue(
            file.contains(
                "## Draft {id: draft}\nWrite it.\n\n### Owner's notes\n"
                    + "- Short lines. <!-- rule #7 2026-12-05 10:20, added 2026-12-06 17:30 -->\n\n## Out"), file)
        guard case .success(let read) = TrackerTypeFile.parse(file, key: TrackerTypedProject.post),
            case .full(let workflow) = read.document
        else { return XCTFail("the file does not read: \(file)") }
        XCTAssertTrue(workflow.cycles[.task]?.stage("draft")?.text.hasSuffix("- Short lines.") ?? false)
        XCTAssertEqual(TrackerWorkflowNotes.marks(in: file, stage: draft, kind: .type).rules.map(\.key), [key])
        XCTAssertTrue(TrackerWorkflowNotes.hasSection(of: draft, in: TrackerTypedProject.postFile, kind: .type))
        XCTAssertFalse(TrackerWorkflowNotes.hasSection(of: draft, in: TrackerTypedProject.postFile))
        XCTAssertThrowsError(
            try TrackerWorkflowNotes.adding(
                "Short lines.", key: key, added: "2026-12-06 17:30", stage: draft, to: TrackerTypedProject.postFile,
                language: .en))
        // Taken out, the rule is let go in its place.
        let dropped = try TrackerWorkflowNotes.dropping(key, stage: draft, from: file, kind: .type)
        XCTAssertFalse(dropped.contains("Short lines."), dropped)
        XCTAssertTrue(TrackerWorkflowNotes.marks(in: dropped, stage: draft, kind: .type).dismissed.contains(key))
    }

    // An addition of a type without the stage's section gets one at its
    // end, with no task heading made: it reads as the type's file.
    func testATypesAdditionGetsTheSectionAtItsEnd() throws {
        let draft = try postStage("draft")
        let key = TrackerWorkflowNotes.Key(task: 7, at: "2026-12-05 10:20")
        let file = try TrackerWorkflowNotes.adding(
            "Short lines.", key: key, added: "2026-12-06 17:30", stage: draft,
            to: TrackerWorkflowDocument.extendsMark + "\n", kind: .type, language: .en)
        XCTAssertEqual(
            file,
            TrackerWorkflowDocument.extendsMark + "\n\n## Draft {id: draft}\n\n### Owner's notes\n"
                + "- Short lines. <!-- rule #7 2026-12-05 10:20, added 2026-12-06 17:30 -->\n")
        guard case .success(let read) = TrackerTypeFile.parse(file, key: TrackerTypedProject.post) else {
            return XCTFail("the file does not read: \(file)")
        }
        XCTAssertEqual(read.base, .below)
        let over = "<!-- saqlume-workflow: extends post -->\n# Digest\n"
        let made = try TrackerWorkflowNotes.dismissing(key, stage: draft, in: over, kind: .type, language: .en)
        XCTAssertEqual(made, over + "\n## Draft {id: draft}\n<!-- dismissed #7 2026-12-05 10:20 -->\n")
    }
}
