import Foundation
import XCTest

@testable import SaqlumeCore

/// Task 269: the note of a round's result in the feed, written and read
/// back, and the fields `post_review` takes.
final class TrackerReviewTests: XCTestCase {
    private func note(_ text: String) -> TrackerEntry { TrackerEntry(at: "", author: "note", text: text) }

    private let result = TrackerReviewResult(
        round: 2, stage: "review", by: "sq-#207", reviewer: "codex",
        models: TrackerReviewModels(
            reviewer: "gpt-6.2-sol", effort: "xhigh", judge: "claude-opus-5-5", author: "claude-opus-5-5"),
        bar: ["Н1", "Н6", "Д1"],
        findings: [
            TrackerFinding(title: "Задача в эпике нарисована цветом эпика", verdict: .defect, rule: "Д1", fate: .fix),
            TrackerFinding(title: "Выпуск: серый", verdict: .notDefect, rule: "Н6", fate: .none),
            TrackerFinding(title: "Карточка закрывается сама", verdict: .unconfirmed, rule: nil, fate: .none),
        ])

    func testTheNoteIsWrittenAndReadBack() {
        let text = TrackerFormat.reviewNote(result)
        XCTAssertEqual(
            text,
            """
            findings of round 2 at stage review by sq-#207: codex
            models: reviewer gpt-6.2-sol xhigh, judge claude-opus-5-5, author claude-opus-5-5
            bar: Н1 Н6 Д1
            - defect Д1 fix: Задача в эпике нарисована цветом эпика
            - not_defect Н6 none: Выпуск: серый
            - unconfirmed - none: Карточка закрывается сама

            """)
        XCTAssertEqual(TrackerFormat.reviewResult(in: note(text)), result)
        var corrected = result
        corrected.corrected = true
        let again = TrackerFormat.reviewNote(corrected)
        XCTAssertTrue(again.hasPrefix("findings corrected of round 2 at stage review by sq-#207: codex\n"))
        XCTAssertEqual(TrackerFormat.reviewResult(in: note(again)), corrected)
    }

    // Task 322: a defect's severity and the mark of a fix that brought it in
    // follow the fate; a line written before them still reads, and a title
    // whose words look like them stays the title.
    func testASeverityAndFromFixAreWrittenAndReadBack() {
        var rated = result
        rated.findings = [
            TrackerFinding(title: "Счёт врёт", verdict: .defect, rule: "Д1", fate: .fix, severity: .critical),
            TrackerFinding(title: "minor: заголовок", verdict: .defect, rule: nil, fate: .offer, severity: .important,
                fromFix: true),
            TrackerFinding(title: "Мелочь", verdict: .defect, rule: "Д1", fate: .task, severity: .minor),
            TrackerFinding(title: "Без тяжести", verdict: .defect, rule: "Д1", fate: .fix, fromFix: true),
            TrackerFinding(title: "Ниже планки", verdict: .notDefect, rule: "Н6", fate: .none),
        ]
        let text = TrackerFormat.reviewNote(rated)
        XCTAssertTrue(text.hasSuffix(
            """
            - defect Д1 fix critical: Счёт врёт
            - defect - offer important from-fix: minor: заголовок
            - defect Д1 task minor: Мелочь
            - defect Д1 fix from-fix: Без тяжести
            - not_defect Н6 none: Ниже планки

            """), text)
        XCTAssertEqual(TrackerFormat.reviewResult(in: note(text)), rated)
        let old = TrackerFormat.reviewResult(in: note(
            "findings of round 1 at stage review by a: codex\nmodels: reviewer x\n- defect Д1 fix: Старая\n"))
        XCTAssertEqual(old?.findings, [TrackerFinding(title: "Старая", verdict: .defect, rule: "Д1", fate: .fix)])
    }

    // The scale before the owner's «бери critical/important/minor»
    // (2026-12-14): a line written with P1, P2, Minor reads as critical,
    // important, minor, and the route takes p1 and p2 from a session whose
    // schema was read before the change.
    func testTheScaleBeforeReadsAsTheNewOne() {
        let before = TrackerFormat.reviewResult(in: note(
            "findings of round 1 at stage review by a: codex\nmodels: reviewer x\n"
                + "- defect Д1 fix P1: Один\n- defect - offer P2 from-fix: Два\n- defect Д6 fix Minor: Три\n"))
        XCTAssertEqual(before?.findings.map(\.severity), [.critical, .important, .minor])
        XCTAssertEqual(before?.findings.map(\.title), ["Один", "Два", "Три"])
        XCTAssertEqual(TrackerFindingSeverity(reading: "p1"), .critical)
        XCTAssertEqual(TrackerFindingSeverity(reading: "p2"), .important)
        XCTAssertNil(TrackerFindingSeverity(reading: "p3"))
        XCTAssertNil(TrackerFindingSeverity(reading: "Critical"))
    }

    // A title that begins with a word of the scale and «: » is the title:
    // the fate takes no colon, and the line before severities read so.
    func testATitleBeginningWithASeverityStaysTheTitle() {
        let read = TrackerFormat.reviewResult(in: note(
            "findings of round 1 at stage review by a: codex\nmodels: reviewer x\n"
                + "- defect - fix: P1: карта исчезает\n- not_defect Н5 none: minor: обсуждение\n"
                + "- defect - fix critical: minor: третья\n"))
        XCTAssertEqual(read?.findings.map(\.title), ["P1: карта исчезает", "minor: обсуждение", "minor: третья"])
        XCTAssertEqual(read?.findings.map(\.fate), [.fix, .none, .fix])
        XCTAssertEqual(read?.findings.map(\.severity), [nil, nil, .critical])
        // A point of the bar with a colon, as post_review takes it.
        let pointed = TrackerFormat.reviewResult(in: note(
            "findings of round 1 at stage review by a: codex\nmodels: reviewer x\nbar: UI:1 D1\n"
                + "- defect UI:1 fix minor: Счёт\n- defect D1 fix: Два\n"))
        XCTAssertEqual(pointed?.findings.map(\.rule), ["UI:1", "D1"])
    }

    // A clean round with only the reviewer's model, unknown too, and no bar.
    func testACleanRoundReadsWithItsModelAlone() {
        let clean = TrackerReviewResult(
            round: 1, stage: "review", by: "a", reviewer: "человек",
            models: TrackerReviewModels(reviewer: "unknown"), bar: [], findings: [])
        let text = TrackerFormat.reviewNote(clean)
        XCTAssertEqual(text, "findings of round 1 at stage review by a: человек\nmodels: reviewer unknown\n")
        XCTAssertEqual(TrackerFormat.reviewResult(in: note(text)), clean)
    }

    // A `: ` in the session's name becomes ` - `: the name ends at the first.
    func testAColonInTheNameDoesNotTakeTheReviewer() {
        var named = result
        named.by = "one: two"
        let read = TrackerFormat.reviewResult(in: note(TrackerFormat.reviewNote(named)))
        XCTAssertEqual(read?.by, "one - two")
        XCTAssertEqual(read?.reviewer, "codex")
        XCTAssertEqual(
            TrackerFormat.noRoundNote(stage: "review", by: "x: y", reason: "мелочь\nзакрыта тестом"),
            "no round at stage review by x - y: мелочь закрыта тестом")
        XCTAssertEqual(
            TrackerFormat.noRound(in: note("no round at stage review by x - y: мелочь закрыта тестом")),
            TrackerNoRound(stage: "review", by: "x - y", reason: "мелочь закрыта тестом"))
    }

    // A line the reading does not know is passed over, and the result still
    // counts; another note is no result; the owner's words are none either.
    func testTheReadingIsStrictButKeepsTheResult() {
        let text = """
            findings of round 3 at stage review by a: claude
            models: reviewer claude-opus-5-5
            something new: 1
            - defect Д1 fix: Годится
            - odd Д1 fix: Вердикт не тот
            - defect Д1 later: Судьба не та
            -defect Д1 fix: Нет пробела
            """
        let read = TrackerFormat.reviewResult(in: note(text))
        XCTAssertEqual(read?.round, 3)
        XCTAssertEqual(read?.findings.map(\.title), ["Годится"])
        XCTAssertNil(TrackerFormat.reviewResult(in: note("findings of round 0 at stage review by a: x")))
        XCTAssertNil(TrackerFormat.reviewResult(in: note("offer 1 by a: x")))
        XCTAssertNil(
            TrackerFormat.reviewResult(
                in: TrackerEntry(at: "", author: "owner", text: "findings of round 1 at stage review by a: x")))
        XCTAssertNil(TrackerFormat.noRound(in: note("no round at stage review by a: x\nmore")))
    }

    // A corrected result stands in for the last one before it.
    func testACorrectedResultStandsInForTheLast() {
        var first = result
        first.round = 1
        var corrected = first
        corrected.corrected = true
        corrected.findings = []
        var text = "---\nstatus: working\n---\nbody\n"
        for result in [first, result, corrected] {
            text = TrackerFormat.appending(
                TrackerEntry(at: "2026-12-12 10:00:00 +05:00", author: "note", text: TrackerFormat.reviewNote(result)),
                to: text)
        }
        let doc = TrackerFormat.parse(text)
        XCTAssertEqual(TrackerFormat.reviewResults(in: doc).map(\.round), [1, 1])
        XCTAssertEqual(TrackerFormat.reviewResults(in: doc).last?.findings, [])
    }

    private func feed(_ notes: [String]) -> TrackerDocument {
        notes.reduce(into: TrackerFormat.parse("---\nstatus: working\nbriefs: 1=review:aaa, 3=review:bbb\n---\nbody\n")) {
            $0.entries.append(TrackerEntry(at: "2026-12-12 10:00:00 +05:00", author: "note", text: $1))
        }
    }

    // MARK: What the app's result says more (task 390)

    func testWhatStandsUnderAFindingIsWrittenAndReadBack() {
        var judged = result
        judged.findings = [
            TrackerFinding(
                title: "Теряется черновик", verdict: .defect, rule: "Д1", fate: .task, severity: .minor, number: 4,
                task: 12, reason: "покрыта: #12", judge: .fix, why: "там уже чинят"),
            TrackerFinding(
                title: "Мигает", verdict: .notDefect, fate: .none, reason: "планка молчит",
                ask: TrackerFindingAsk(text: "когда сеть: пропала", severity: .important, question: 7)),
            TrackerFinding(
                title: "Пусто", verdict: .defect, fate: .fix, severity: .minor,
                ask: TrackerFindingAsk(text: "когда пусто", severity: .minor), byOwner: true),
        ]
        let text = TrackerFormat.reviewNote(judged)
        XCTAssertTrue(
            text.hasSuffix(
                """
                - defect Д1 task minor: Теряется черновик
                  number: 4
                  task: 12
                  reason: покрыта: #12
                  judge: fix
                  why: там уже чинят
                - not_defect - none: Мигает
                  reason: планка молчит
                  ask important 7: когда сеть: пропала
                - defect - fix minor: Пусто
                  ask minor: когда пусто
                  by: owner

                """), text)
        XCTAssertEqual(TrackerFormat.reviewResult(in: note(text)), judged)
        XCTAssertEqual(judged.number(at: 0), 4)
        XCTAssertEqual(judged.number(at: 1), 2)
        XCTAssertEqual(judged.place(of: 4), 0)
        XCTAssertNil(judged.place(of: 1))
    }

    /// The owner's answer on the bar may come after the next round: the
    /// correction it makes stands in for the round it names, and the delta
    /// and the unchecked fix go on by the last one.
    func testACorrectionStandsInForTheRoundItNames() throws {
        func round(_ round: Int, brief: Int?, _ severity: TrackerFindingSeverity?, corrected: Bool = false) -> String {
            var result = self.result
            result.round = round
            result.brief = brief
            result.corrected = corrected
            result.findings = severity.map { [TrackerFinding(title: "x", verdict: .defect, fate: .fix, severity: $0)] } ?? []
            return TrackerFormat.reviewNote(result)
        }
        let cycle = try XCTUnwrap(
            TrackerWorkflow.parse(
                "# Task\n## Build {id: build}\nB.\n## Review {id: review, rounds: 3, findings}\nR.\n## A {id: a, gate}\nA.\n"
            ).get().cycles[.task])

        var doc = feed([round(1, brief: 1, .minor), round(2, brief: 3, nil), round(1, brief: 1, .important, corrected: true)])
        XCTAssertEqual(TrackerFormat.reviewResults(in: doc).map(\.brief), [1, 3])
        XCTAssertEqual(TrackerFormat.reviewResults(in: doc)[0].findings[0].severity, .important)
        XCTAssertNil(TrackerFormat.uncheckedFix(in: doc, at: "review"))
        XCTAssertEqual(TrackerDesk.previousCommit(doc, stage: "review", cycle: cycle), "bbb")

        // Of the last round it counts as before.
        doc = feed([round(1, brief: 1, .minor), round(1, brief: 1, .important, corrected: true)])
        XCTAssertEqual(TrackerFormat.uncheckedFix(in: doc, at: "review"), TrackerUncheckedFix(round: 1, since: 1))
        XCTAssertEqual(TrackerDesk.previousCommit(doc, stage: "review", cycle: cycle), "aaa")

        // An earlier round's takes the last one's unchecked fix nowhere.
        doc = feed([round(1, brief: 1, .minor), round(2, brief: 3, .important), round(1, brief: 1, nil, corrected: true)])
        XCTAssertEqual(TrackerFormat.uncheckedFix(in: doc, at: "review"), TrackerUncheckedFix(round: 2, since: 1))

        // One written before that names no brief of theirs corrects the last.
        doc = feed([round(1, brief: 1, .minor), round(2, brief: nil, .important), round(2, brief: nil, nil, corrected: true)])
        XCTAssertEqual(TrackerFormat.reviewResults(in: doc).map(\.findings.count), [1, 0])
        XCTAssertNil(TrackerFormat.uncheckedFix(in: doc, at: "review"))
    }

    /// After a return the rounds count anew: the brief tells two rounds 1
    /// apart.
    func testACorrectionIsToldByTheBriefNotTheRound() {
        func round(brief: Int, findings: [TrackerFinding], corrected: Bool = false) -> String {
            var result = self.result
            result.round = 1
            result.brief = brief
            result.corrected = corrected
            result.findings = findings
            return TrackerFormat.reviewNote(result)
        }
        let found = [TrackerFinding(title: "x", verdict: .notDefect, fate: .none)]
        let doc = feed([
            "stage review by a", round(brief: 1, findings: found), "returned to stage review by owner",
            round(brief: 3, findings: found), round(brief: 1, findings: [], corrected: true),
        ])
        XCTAssertEqual(TrackerFormat.reviewResults(in: doc).map(\.findings.count), [0, 1])
        let journey = TrackerStageJourney.read(doc.entries, order: ["build", "review"], zone: TimeZone(secondsFromGMT: 0)!)
        XCTAssertEqual(journey.visits.flatMap(\.rounds).compactMap(\.result).map(\.findings.count), [0, 1])
        let facts = TrackerAnalytics.Facts(
            TrackerAnalyticsItem(number: 1, entries: doc.entries), cycle: nil, zone: TimeZone(secondsFromGMT: 0)!)
        XCTAssertEqual(facts.results.map(\.result.findings.count), [0, 1])
        XCTAssertEqual(facts.results.map(\.series), [0, 1])
    }
}
