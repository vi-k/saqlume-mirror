import Foundation
import XCTest

@testable import SaqlumeCore

/// Task 269: the answer of `tracker_analytics` stays under the line the
/// window takes, the newest of each list kept; the helpers it is made with
/// came of the stage figures (task 165).
final class TrackerAnalyticsPayloadTests: XCTestCase {
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let moment = Date(timeIntervalSince1970: 1_765_000_000)

    /// Analytics of [figures], with nothing else.
    private func analytics(_ figures: TrackerAnalyticsFigures, changes: [TrackerAnalyticsChange] = [])
        -> TrackerAnalytics
    {
        TrackerAnalytics(
            from: nil, to: moment, before: nil, step: .week, figures: figures, previous: nil,
            openOffers: TrackerAnalyticsCount(), rows: [], changes: changes, reviewers: [], gates: [],
            barKnown: true, barSince: moment, returns: [:])
    }

    private func field(_ value: JSONValue?, _ name: String) -> JSONValue? {
        if case let .object(fields)? = value { fields[name] } else { nil }
    }

    // The worst the answer may meet: a thousand findings, words and
    // offers, all of the longest and of joined emoji, a title for each of
    // two thousand items, ten rules of a stage, items behind every number.
    // The answer stays under the line, keeps the newest of each list and
    // says how many it leaves out.
    func testTheAnswerStaysUnderTheWindowsLineAtWorst() throws {
        let family = "👨‍👩‍👧‍👦"
        let heavy = String(repeating: family, count: 600)
        var figures = TrackerAnalyticsFigures()
        figures.findings = (1...1000).map {
            TrackerAnalyticsFinding(
                task: $0, round: 1, at: moment.addingTimeInterval(Double($0)),
                finding: TrackerFinding(title: heavy, verdict: .defect, rule: "Д1", fate: .fix))
        }
        figures.words = (1...1000).reversed().map {
            TrackerAnalyticsWords(
                stage: "trial", task: $0, at: moment.addingTimeInterval(Double($0)), nth: 1,
                stamp: "2026-12-07 10:00:00 +05:00", from: "trial", rework: true, words: heavy)
        }
        figures.decided = (1...1000).reversed().map {
            TrackerAnalyticsOffer(item: $0, offer: 1, title: heavy, decision: .task, advice: .task)
        }
        var many = TrackerAnalyticsCount()
        for item in 1...2000 { many.add(item) }
        figures.reviewed = many
        figures.closedAll = many
        figures.byRounds = [1: many, 2: many, 3: many]
        let titles = Dictionary(uniqueKeysWithValues: (1...2000).map { ($0, heavy) })
        let cycle = TrackerCycle(
            stages: [TrackerStage(id: "trial", name: "Trial", gate: true, optional: false, text: "", line: 1)],
            events: [:])
        var marks = TrackerWorkflowNotes.Marks()
        marks.rules = (1...10).map {
            .init(
                text: String(repeating: family, count: TrackerWorkflowNotes.maximumLength),
                key: .init(task: 5000 + $0, at: "2026-12-07 10:00:00 +05:00"), added: "2026-12-07 10:00:00 +05:00")
        }

        let payload = LiveHelperDaemon.analyticsPayload(
            analytics(figures), cycle: cycle, notes: ["trial": marks], titles: titles, zone: zone)

        let line = try JSONEncoder().encode(JSONValue.object(payload))
        XCTAssertLessThan(line.count, LiveHelperDaemon.stageAnswerBytes)
        for (list, more) in [("findings", "findings_more"), ("words", "words_more")] {
            guard case let .array(shown)? = payload[list], let newest = shown.first else {
                return XCTFail("no \(list)")
            }
            XCTAssertEqual(field(newest, "task"), .number(1000), list)
            XCTAssertEqual(payload[more], .number(Double(1000 - shown.count)), list)
            XCTAssertGreaterThan(1000, shown.count, list)
        }
        guard case let .array(offers)? = payload["offers_decided"], let offer = offers.first,
            case let .array(named)? = payload["titles"], let title = named.first,
            case let .array(rules)? = payload["rules"]
        else { return XCTFail("no offers, titles or rules") }
        XCTAssertEqual(field(offer, "item"), .number(1000))
        XCTAssertEqual(field(title, "item"), .number(2000))
        XCTAssertEqual(rules.count, 10)
        if case let .string(words)? = field(offer, "title") {
            XCTAssertLessThanOrEqual(
                try JSONEncoder().encode(JSONValue.string(words)).count, LiveHelperDaemon.stageCommentBytes)
            XCTAssertTrue(words.hasSuffix("…"))
        } else {
            XCTFail("no title")
        }

        // A few short ones all fit, and the answer says none is left out.
        var light = TrackerAnalyticsFigures()
        light.findings = Array(figures.findings.prefix(3)).map {
            TrackerAnalyticsFinding(
                task: $0.task, round: 1, at: $0.at,
                finding: TrackerFinding(title: "мало", verdict: .notDefect, rule: "Н1", fate: .none))
        }
        let small = LiveHelperDaemon.analyticsPayload(
            analytics(light), cycle: nil, notes: [:], titles: [1: "Задача"], zone: zone)
        guard case let .array(few)? = small["findings"] else { return XCTFail("no findings") }
        XCTAssertEqual(few.count, 3)
        XCTAssertEqual(small["findings_more"], .number(0))
        XCTAssertEqual(small["titles"], .array([.object(["item": .number(1), "title": .string("Задача")])]))
    }

    // Items behind numbers no archive can fit are cut to the newest: the
    // numbers stay whole and the lists still have room.
    func testAHugeArchiveKeepsItsNumbersAndTheNewestItems() throws {
        var figures = TrackerAnalyticsFigures()
        var many = TrackerAnalyticsCount()
        for item in 1...30_000 { many.add(item) }
        figures.reviewed = many
        figures.closedAll = many
        figures.firstRounds = many
        figures.byRounds = [1: many, 2: many, 3: many]
        figures.defectsByRound = [1: many, 2: many, 3: many]
        figures.findings = [
            TrackerAnalyticsFinding(
                task: 1, round: 1, at: moment, finding: TrackerFinding(title: "A", verdict: .defect, fate: .fix))
        ]

        let payload = LiveHelperDaemon.analyticsPayload(
            analytics(figures), cycle: nil, notes: [:], titles: [:], zone: zone)

        let line = try JSONEncoder().encode(JSONValue.object(payload))
        XCTAssertLessThan(line.count, LiveHelperDaemon.stageAnswerBytes)
        let reviewed = field(payload["figures"], "reviewed")
        XCTAssertEqual(field(reviewed, "count"), .number(30_000))
        guard case let .array(items)? = field(reviewed, "items") else { return XCTFail("no items") }
        XCTAssertEqual(items.first, .number(30_000))
        XCTAssertLessThan(items.count, 30_000)
        guard case let .array(findings)? = payload["findings"] else { return XCTFail("no findings") }
        XCTAssertEqual(findings.count, 1)
    }

    // The tasks behind every number go with it: closed with no type, the
    // medians', each point of the bar's by verdict; and since when the bar
    // is known (review of task 269, findings 9, 13 and 15).
    func testTheAnswerNamesTheTasksBehindEveryNumber() throws {
        var figures = TrackerAnalyticsFigures()
        figures.untyped.add(4)
        figures.timed.add(4)
        figures.timed.add(2)
        figures.byRule = ["Д1": [.defect: 2]]
        figures.ruleItems["Д1", default: [:]][.defect, default: TrackerAnalyticsCount()].add(3, 2)
        let payload = LiveHelperDaemon.analyticsPayload(
            analytics(figures), cycle: nil, notes: [:], titles: [:], zone: zone)
        let shown = payload["figures"]
        XCTAssertEqual(field(shown, "untyped"), .object(["count": .number(1), "items": .array([.number(4)])]))
        XCTAssertEqual(field(field(shown, "timed"), "items"), .array([.number(4), .number(2)]))
        XCTAssertEqual(
            field(field(field(shown, "rule_items"), "Д1"), "defect"),
            .object(["count": .number(2), "items": .array([.number(3)])]))
        XCTAssertEqual(payload["bar_since"], .string(ISO8601DateFormatter().string(from: moment)))
    }

    // Review of task 269, round 3: the results handed (finding 3) and the
    // reviewers of the period before (finding 4) go out too.
    func testTheAnswerHasTheResultsAndThePreviousReviewers() throws {
        var figures = TrackerAnalyticsFigures()
        figures.results.add(5)
        var shown = analytics(figures)
        var old = TrackerAnalyticsReviewer(model: "old-model xhigh")
        old.rounds = 1
        old.firstItems = [45]
        shown.previousReviewers = [old]
        let payload = LiveHelperDaemon.analyticsPayload(shown, cycle: nil, notes: [:], titles: [:], zone: zone)
        XCTAssertEqual(
            field(payload["figures"], "results"), .object(["count": .number(1), "items": .array([.number(5)])]))
        guard case let .array(before)? = payload["previous_reviewers"] else {
            return XCTFail("no reviewers of the period before")
        }
        XCTAssertEqual(field(before.first, "model"), .string("old-model xhigh"))
        XCTAssertEqual(field(before.first, "first_items"), .array([.number(45)]))
        XCTAssertEqual(
            LiveHelperDaemon.analyticsPayload(analytics(figures), cycle: nil, notes: [:], titles: [:], zone: zone)[
                "previous_reviewers"],
            .null)
    }

    // Codex review of task 165, round 4, finding 9; round 5, finding 8: a
    // stage's name is cut as a word is: eight characters, the last with ten
    // thousand combining marks, take no more than a word may. More of them,
    // and the standard with the name is past `TrackerWorkflow.maximumBytes`.
    func testAStagesNameIsCutAsAWordIs() throws {
        let name = "Buildin" + "g" + String(repeating: "\u{301}", count: 10_000)
        var text = TrackerWorkflowStandard.copyText(.en)
        let heading = try XCTUnwrap(text.range(of: "## Build {id: build}"))
        text.replaceSubrange(heading, with: "## \(name) {id: build}")
        let parsed = TrackerWorkflow.parse(text)
        guard case let .success(workflow) = parsed, let long = workflow.cycles[.task] else {
            return XCTFail("the workflow does not parse: \(text.utf8.count) bytes, \(parsed)")
        }
        let payload = LiveHelperDaemon.analyticsPayload(
            analytics(TrackerAnalyticsFigures()), cycle: long, notes: [:], titles: [:], zone: zone)
        guard case let .array(stages)? = payload["stages"],
            let build = stages.first(where: { field($0, "stage") == .string("build") }),
            case let .string(shown)? = field(build, "name")
        else { return XCTFail("no build stage: \(String(describing: payload["stages"]))") }
        XCTAssertLessThanOrEqual(
            try JSONEncoder().encode(JSONValue.string(shown)).count, LiveHelperDaemon.stageCommentBytes)
        XCTAssertTrue(shown.hasPrefix("Buildin"))
        XCTAssertTrue(shown.hasSuffix("…"))
    }

    // Codex review of task 165, round 2, finding 9: a cut text, its «…»
    // included, is no longer than the limits.
    // Codex review of task 165, round 3, finding 9: a character's bytes as
    // the answer's line has them, as `ProtocolCodec` encodes it, a plain
    // `JSONEncoder`: the plain escapes exactly, none fewer.
    func testACharactersBytesAreTheLinesBytes() throws {
        func encoded(_ character: Character) throws -> Int {
            try JSONEncoder().encode(JSONValue.string(String(character))).count - 2
        }
        for character: Character in ["\"", "\\", "/", "\n", "\t", "я", "a", "😀"] {
            XCTAssertEqual(LiveHelperDaemon.jsonBytes(character), try encoded(character), "\(character.unicodeScalars)")
        }
        for character: Character in ["\u{1}", "\u{8}", "\u{C}", "\u{1F}", "\u{7F}", "\u{2028}", "e\u{301}", "👩‍👩‍👧"] {
            XCTAssertGreaterThanOrEqual(
                LiveHelperDaemon.jsonBytes(character), try encoded(character), "\(character.unicodeScalars)")
        }
    }

    func testACutTextKeepsItsLimits() throws {
        for words in [
            String(repeating: "a", count: 501), String(repeating: "👨‍👩‍👧‍👦", count: 600),
            String(repeating: "\u{1}", count: 400), String(repeating: "a", count: 500),
        ] {
            let cut = LiveHelperDaemon.cutWords(words)
            XCTAssertLessThanOrEqual(cut.count, LiveHelperDaemon.stageCommentLength)
            XCTAssertLessThanOrEqual(
                try JSONEncoder().encode(JSONValue.string(cut)).count, LiveHelperDaemon.stageCommentBytes)
            XCTAssertEqual(cut == words, !cut.hasSuffix("…") || words.hasSuffix("…"))
        }
        XCTAssertEqual(LiveHelperDaemon.cutWords(String(repeating: "a", count: 500)).count, 500)
    }

    // Codex review of task 165, finding 5: one list shorter than its share
    // gives the rest to the others, and a list keeps its newest first.
    func testTheFillSharesWhatIsLeft() {
        let item = JSONValue.string(String(repeating: "a", count: 98))  // 100 bytes, 101 with its comma
        let kept = LiveHelperDaemon.fill(
            [Array(repeating: item, count: 1), Array(repeating: item, count: 10), []], budget: 1010)
        XCTAssertEqual(kept.map(\.count), [1, 9, 0])
        // A list whose first item fits takes it, though its turn's share
        // would not hold it (round 2, finding 8).
        let nine = JSONValue.string(String(repeating: "a", count: 6))  // 8 bytes, 9 with its comma
        let fourteen = JSONValue.string(String(repeating: "a", count: 11))
        XCTAssertEqual(LiveHelperDaemon.fill([[nine], [fourteen]], budget: 9).map(\.count), [1, 0])
        XCTAssertEqual(LiveHelperDaemon.fill([[nine], [fourteen]], budget: Int.min).map(\.count), [0, 0])
        XCTAssertEqual(LiveHelperDaemon.fill([[nine, nine], [fourteen]], budget: Int.max).map(\.count), [2, 1])
    }
}
