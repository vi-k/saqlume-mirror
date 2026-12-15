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

    // MARK: Fields

    private func post(
        round: Int? = 1, model: String? = "gpt-6.2-sol", findings: [TrackerFinding]? = [],
        bar: [String]? = nil
    ) -> TrackerReviewPost {
        TrackerReviewPost(round: round, reviewer: "codex", model: model, findings: findings, bar: bar)
    }

    private func refusal(_ review: TrackerReviewPost, lastBar: [String] = []) -> TrackerRefusal? {
        do {
            _ = try TrackerDesk.checked(review, lastBar: lastBar)
            return nil
        } catch {
            return error as? TrackerRefusal
        }
    }

    func testTheFieldsAreChecked() {
        let rule = [TrackerFinding(title: "x", verdict: .defect, rule: "Д1", fate: .fix)]
        XCTAssertNil(refusal(post(findings: rule, bar: ["Д1"])))
        // The rule is checked against the last bar handed when none is given.
        XCTAssertNil(refusal(post(findings: rule), lastBar: ["Д1"]))
        XCTAssertEqual(refusal(post(findings: rule)), .badReview("bar", "is missing: a finding names a rule"))
        XCTAssertEqual(
            refusal(post(findings: rule, bar: ["Д2"])), .badReview("findings[0].rule", "Д1 is not a point of the bar"))
        XCTAssertEqual(refusal(post(round: nil)), .badReview("round", "is a number from 1"))
        XCTAssertEqual(
            refusal(post(model: nil)), .badReview("model", "is missing: the reviewer's model, or unknown"))
        XCTAssertEqual(refusal(post(model: "gpt 6")), .badReview("model", "has a space in it"))
        XCTAssertEqual(refusal(post(findings: nil)), .badReview("findings", "is missing: [] for a clean round"))
        let long = [TrackerFinding(title: String(repeating: "я", count: 201), verdict: .defect, fate: .fix)]
        XCTAssertEqual(
            refusal(post(findings: long)), .badReview("findings[0].title", "is longer than 200 characters"))
        let many = Array(repeating: TrackerFinding(title: "x", verdict: .defect, fate: .fix), count: 101)
        XCTAssertEqual(refusal(post(findings: many)), .badReview("findings", "has more than 100"))
        XCTAssertEqual(
            refusal(TrackerReviewPost(round: 1, noRound: "мелочь")),
            .badReview("no_round", "goes alone, with task only"))
        XCTAssertEqual(refusal(TrackerReviewPost(noRound: "  ")), .badReview("no_round", "is empty"))
        XCTAssertNil(refusal(TrackerReviewPost(noRound: "мелочь закрыта тестом")))
        XCTAssertEqual(
            refusal(post(findings: rule, bar: ["Д1"]))?.routeFailureCode, nil)
        XCTAssertEqual(refusal(post(round: 0))?.routeFailureCode, "tracker_bad_review")
    }
}
