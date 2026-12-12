import Foundation
import XCTest

@testable import SaqlumeCore

/// Task 269: the analytics of a project's tracker, read from feeds made
/// the way the desk writes them.
final class TrackerAnalyticsTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    private let now = ISO8601DateFormatter().date(from: "2026-12-12T12:00:00Z")!

    private let cycle: TrackerCycle = {
        let text = """
            # Task

            ## Build {id: build}
            Build it.

            ## Review {id: review, rounds: 3, findings}
            Review it.

            ## Trial {id: trial, gate}
            Try it.

            ## Verify {id: verify}
            Check it.

            ## Acceptance {id: acceptance, gate}
            Hand it over.
            """
        guard case let .success(parsed) = TrackerWorkflow.parse(text), let cycle = parsed.cycles[.task] else {
            fatalError("the test workflow does not parse")
        }
        return cycle
    }()

    // MARK: Feeds

    /// A feed written step by step, an hour apart from [start] days before
    /// now unless a step says its own hour.
    private struct Feed {
        let zone: TimeZone
        var at: Date
        var entries: [TrackerEntry] = []

        mutating func note(_ text: String, after hours: Double = 1) {
            at = at.addingTimeInterval(hours * 3_600)
            entries.append(TrackerEntry(at: TrackerFormat.entryTime(at, zone: zone), author: "note", text: text))
        }

        mutating func owner(_ text: String, after hours: Double = 1) {
            at = at.addingTimeInterval(hours * 3_600)
            entries.append(TrackerEntry(at: TrackerFormat.entryTime(at, zone: zone), author: "owner", text: text))
        }

        mutating func result(
            _ round: Int, _ findings: [TrackerFinding] = [], bar: [String] = [], model: String = "gpt-6.2-sol",
            effort: String? = "xhigh", judge: String? = "claude-opus-5-5", corrected: Bool = false
        ) {
            note(
                TrackerFormat.reviewNote(
                    TrackerReviewResult(
                        round: round, stage: "review", by: "a", reviewer: "codex",
                        models: TrackerReviewModels(reviewer: model, effort: effort, judge: judge, author: "claude-opus-5-5"),
                        bar: bar, findings: findings, corrected: corrected)))
        }
    }

    private func feed(daysAgo: Double) -> Feed {
        Feed(zone: utc, at: now.addingTimeInterval(-daysAgo * 86_400))
    }

    private func defect(_ title: String, _ rule: String? = nil) -> TrackerFinding {
        TrackerFinding(title: title, verdict: .defect, rule: rule, fate: .fix)
    }

    private func notDefect(_ title: String, _ rule: String) -> TrackerFinding {
        TrackerFinding(title: title, verdict: .notDefect, rule: rule, fate: .none)
    }

    /// A task taken, built, reviewed in [rounds] (each the findings given),
    /// tried, verified, accepted and closed, [daysAgo] days before now.
    private func closedTask(
        _ number: Int, daysAgo: Double, rounds: [[TrackerFinding]], bar: [String] = ["Н1", "Д1", "Д2"],
        type: TrackerTaskType = .feature, model: String = "gpt-6.2-sol"
    ) -> TrackerAnalyticsItem {
        var feed = feed(daysAgo: daysAgo)
        feed.note("taken by a")
        feed.note("stage build by a")
        feed.note("stage review by a")
        for (place, findings) in rounds.enumerated() {
            if place > 0 { feed.note("round \(place + 1) of stage review by a") }
            feed.result(place + 1, findings, bar: bar, model: model)
        }
        feed.note("stage trial by a")
        feed.note("ready for review by a")
        feed.note("stage trial accepted by owner", after: 2)
        feed.note("stage verify by a")
        feed.note("stage acceptance by a")
        feed.note("ready for review by a")
        feed.note("closed by the owner", after: 2)
        return TrackerAnalyticsItem(number: number, title: "Задача \(number)", type: type, entries: feed.entries)
    }

    private func count(
        _ items: [TrackerAnalyticsItem], _ period: TrackerAnalyticsPeriod = .days(30),
        rules: [TrackerAnalyticsRule] = []
    ) -> TrackerAnalytics {
        TrackerAnalytics.count(items, cycle: cycle, rules: rules, period: period, now: now, zone: utc)
    }

    // MARK: Review and the bar

    func testAClosedTaskCountsItsRoundsDefectsAndBar() {
        let task = closedTask(
            1, daysAgo: 3,
            rounds: [[defect("Счёт врёт", "Д1"), defect("Карточка"), notDefect("Серый", "Н1")], []])
        let analytics = count([task])
        let figures = analytics.figures
        XCTAssertEqual(analytics.gates, ["trial", "acceptance"])
        XCTAssertEqual(figures.reviewed.count, 1)
        XCTAssertEqual(figures.byRounds[2]?.items, [1])
        XCTAssertNil(figures.byRounds[1])
        XCTAssertEqual(figures.defectsByRound[1]?.count, 2)
        XCTAssertNil(figures.defectsByRound[2])
        XCTAssertEqual(figures.firstRounds.count, 1)
        XCTAssertEqual(figures.byVerdict[.defect]?.count, 2)
        XCTAssertEqual(figures.byVerdict[.notDefect]?.count, 1)
        XCTAssertEqual(figures.byRule["Д1"], [.defect: 1])
        XCTAssertEqual(figures.silent.count, 1)
        XCTAssertEqual(figures.withBar, 3)
        XCTAssertEqual(figures.unused, ["Д2"])
        XCTAssertTrue(analytics.barKnown)
        XCTAssertEqual(figures.gates.map(\.firstTime.hits), [1, 1])
        XCTAssertEqual(figures.gates.map(\.handed.count), [1, 1])
        XCTAssertEqual(figures.closed[.feature]?.count, 1)
        // Taken to closed: twelve steps of an hour, two of them two hours.
        XCTAssertEqual(figures.hours, 14)
        // Waited for the owner two hours at each gate.
        XCTAssertEqual(figures.waitShare ?? 0, 4.0 / 14, accuracy: 0.0001)
    }

    // The owner's Return, and a step back from a gate after the review
    // stage, begin a new series: the review of new work, not a round more.
    // A step back from a stage without a gate does not.
    func testASeriesBreaksOnTheOwnersReturnAndAStepBackFromAGate() {
        var feed = feed(daysAgo: 5)
        feed.note("taken by a")
        feed.note("stage build by a")
        feed.note("stage review by a")
        feed.result(1, [defect("A")])
        feed.note("stage trial by a")
        feed.note("stage verify by a")
        feed.note("stage build by a")
        feed.note("stage review by a")
        feed.result(2, [defect("B")])
        feed.note("stage trial by a")
        feed.note("stage verify by a")
        feed.note("stage acceptance by a")
        feed.note("ready for review by a")
        feed.owner("переделай кнопку")
        feed.note("stage build by a")
        feed.note("stage review by a")
        feed.result(3, [defect("C")])
        feed.note("returned to stage review by owner")
        feed.result(1, [defect("D")])
        feed.result(1, [], corrected: true)
        let item = TrackerAnalyticsItem(number: 7, entries: feed.entries)
        let facts = TrackerAnalytics.Facts(item, cycle: cycle, zone: utc)
        XCTAssertEqual(facts.results.map(\.nth), [1, 2, 1, 1])
        XCTAssertEqual(facts.results.map(\.series), [0, 0, 1, 2])
        XCTAssertEqual(facts.results.last?.defects, 0)
        XCTAssertEqual(facts.longestSeries, 2)
        let figures = count([item]).figures
        XCTAssertEqual(figures.defectsByRound[1]?.count, 2)
        XCTAssertEqual(figures.defectsByRound[2]?.count, 1)
        XCTAssertEqual(figures.firstRounds.count, 3)
    }

    // A result met the limit: the task counts among the limited.
    func testATaskThatMetTheLimitIsCounted() {
        var task = closedTask(2, daysAgo: 2, rounds: [[defect("A")], [defect("B")], [defect("C")]])
        task.entries.insert(
            TrackerEntry(
                at: task.entries[8].at, author: "note",
                text: "ready for review by a: stage review reached its limit of 3 rounds"),
            at: 9)
        let figures = count([task]).figures
        XCTAssertEqual(figures.limited.items, [2])
        XCTAssertEqual(figures.byRounds[3]?.items, [2])
        XCTAssertEqual(figures.defectsByRound[3]?.count, 1)
    }

    // A dropped task counts in the bar and the offers, not in review, what
    // reached the owner or the times.
    func testADroppedTaskCountsOnlyInTheBarAndTheOffers() {
        var feed = feed(daysAgo: 2)
        feed.note("taken by a")
        feed.note("stage build by a")
        feed.note("stage review by a")
        feed.result(1, [defect("A", "Д1")], bar: ["Д1"])
        feed.note("offer 1 by a: Экспорт\nrecommend: task\n\nТекст.")
        feed.note("offer 1 decided by the owner: dropped")
        feed.note("dropped by the owner")
        let figures = count([TrackerAnalyticsItem(number: 3, entries: feed.entries)]).figures
        XCTAssertEqual(figures.byVerdict[.defect]?.count, 1)
        XCTAssertEqual(figures.offers[.drop]?.count, 1)
        XCTAssertEqual(figures.advised.hits, 0)
        XCTAssertEqual(figures.advised.cases, 1)
        XCTAssertEqual(figures.reviewed.count, 0)
        XCTAssertEqual(figures.closedAll.count, 0)
        XCTAssertEqual(figures.gates.map(\.handed.count), [0, 0])
    }

    // An epic's offers count; open ones do not.
    func testAnEpicsOffersCount() {
        var feed = feed(daysAgo: 1)
        feed.note("offer 1 by lead: Разделить\nrecommend: fix\n\nТекст.")
        feed.note("offer 2 by lead: Ещё\n\nТекст.")
        feed.note("offer 1 decided by the owner: fix it here")
        let epic = TrackerAnalyticsItem(number: 9, isEpic: true, entries: feed.entries)
        let analytics = count([epic])
        let figures = analytics.figures
        XCTAssertEqual(analytics.openOffers, TrackerAnalyticsCount(count: 1, items: [9]))
        XCTAssertEqual(figures.offers[.fix]?.items, [9])
        XCTAssertEqual(figures.advised.hits, 1)
        XCTAssertEqual(figures.decided.map(\.offer), [1])
    }

    // MARK: What reached the owner

    // The owner's change asked at a gate and made there, and a step back
    // from it: neither is acceptance at the first handing over.
    func testAChangeAtTheGateIsNoFirstAcceptance() {
        var feed = feed(daysAgo: 4)
        feed.note("taken by a")
        feed.note("stage build by a")
        feed.note("stage review by a")
        feed.result(1)
        feed.note("stage trial by a")
        feed.note("ready for review by a")
        feed.owner("сделай кнопку синей")
        feed.note("review withdrawn for rework by a")
        feed.note("ready for review by a")
        feed.note("stage trial accepted by owner")
        let figures = count([TrackerAnalyticsItem(number: 4, entries: feed.entries)]).figures
        let trial = figures.gates[0]
        XCTAssertEqual(trial.stage, "trial")
        XCTAssertEqual(trial.reworks.count, 1)
        XCTAssertEqual(trial.firstTime.cases, 1)
        XCTAssertEqual(trial.firstTime.hits, 0)
        XCTAssertEqual(figures.words.map(\.words), ["сделай кнопку синей"])
        XCTAssertEqual(figures.words.first?.stage, "trial")
        XCTAssertEqual(figures.words.first?.rework, true)
    }

    // A rework reads apart from the returns, numbered after the returns of
    // its minute: a rule's marks name the returns they named before.
    func testAReworkGoesAfterTheReturnsOfItsMinute() {
        let stamp = "2026-12-10 10:00:00 +00:00"
        let entries = [
            TrackerEntry(at: stamp, author: "note", text: "stage trial by a"),
            TrackerEntry(at: stamp, author: "note", text: "ready for review by a"),
            TrackerEntry(at: stamp, author: "owner", text: "поправь"),
            TrackerEntry(at: stamp, author: "note", text: "review withdrawn for rework by a"),
            TrackerEntry(at: stamp, author: "note", text: "stage build by a"),
            TrackerEntry(at: stamp, author: "note", text: "stage trial by a"),
            TrackerEntry(at: stamp, author: "note", text: "returned to stage trial by owner"),
        ]
        let journey = TrackerStageJourney.read(entries, cycle: cycle, zone: utc)
        XCTAssertEqual(journey.returns(to: "trial").map(\.nth), [1])
        XCTAssertEqual(journey.reworks.map(\.to), ["trial"])
        XCTAssertEqual(journey.reworks.first?.words, ["поправь"])
        XCTAssertEqual(journey.returnsAndReworks(to: "trial").map(\.nth), [1, 2])
        // The owner's words ended the wait; the rework is the session's
        // taking them up, told apart by its note.
        XCTAssertEqual(journey.visits.first?.waits.first?.end, .word)
    }

    // MARK: Periods

    // A period counts what happened in it, the one before it what happened
    // as long before; all time has none before.
    func testThePeriodBeforeIsAsLong() {
        let recent = closedTask(1, daysAgo: 3, rounds: [[]])
        let older = closedTask(2, daysAgo: 10, rounds: [[defect("A")]])
        let week = count([recent, older], .days(7))
        XCTAssertEqual(week.figures.reviewed.items, [1])
        XCTAssertEqual(week.previous?.reviewed.items, [2])
        XCTAssertEqual(week.before, now.addingTimeInterval(-14 * 86_400))
        let all = count([recent, older], .all)
        XCTAssertNil(all.previous)
        XCTAssertEqual(Set(all.figures.reviewed.items), [1, 2])
        let since = count([recent, older], .since(now.addingTimeInterval(-5 * 86_400)))
        XCTAssertEqual(since.figures.reviewed.items, [1])
        XCTAssertEqual(since.previous?.reviewed.items, [2])
    }

    // MARK: Rows

    // Seven days go by days, thirty by weeks; a step with no cases is a
    // gap, a point carries what it came of.
    func testRowsGoByStepsWithGaps() {
        let task = closedTask(1, daysAgo: 2, rounds: [[]])
        let week = count([task], .days(7))
        XCTAssertEqual(week.step, .day)
        let pass = try! XCTUnwrap(week.rows.first { $0.key == "first_pass" })
        XCTAssertEqual(pass.points.count, 7)
        XCTAssertEqual(pass.points.compactMap(\.value), [1])
        let hit = try! XCTUnwrap(pass.points.first { $0.value != nil })
        XCTAssertEqual(hit.hits, 1)
        XCTAssertEqual(hit.cases, 1)
        XCTAssertEqual(hit.items, [1])
        XCTAssertEqual(
            week.rows.map(\.key),
            ["first_pass", "first_defects", "defect_share", "bar_silent", "gate_first:trial",
             "gate_first:acceptance", "advised", "hours"])
        let month = count([task], .days(30))
        XCTAssertEqual(month.step, .week)
        XCTAssertEqual(month.rows[0].points.count, 5)
        XCTAssertEqual(month.rows[0].points.last.map { $0.start.addingTimeInterval(7 * 86_400) }, now)
    }

    // MARK: Changes

    // A model three results running is a change, marked at the first of
    // the three; a one-off stand-in is none. A point new to the bar is a
    // change; one left out is none. A rule's moment is one.
    func testChangesNeedThreeResultsRunning() {
        let tasks = [
            closedTask(1, daysAgo: 20, rounds: [[]], bar: ["Н1"]),
            closedTask(2, daysAgo: 18, rounds: [[]], model: "claude-opus-5-5"),
            closedTask(3, daysAgo: 16, rounds: [[]], bar: ["Н1"]),
            closedTask(4, daysAgo: 14, rounds: [[]], bar: ["Н1", "Н2"], model: "claude-opus-5-5"),
            closedTask(5, daysAgo: 12, rounds: [[]], bar: ["Н1"], model: "claude-opus-5-5"),
            closedTask(6, daysAgo: 10, rounds: [[]], model: "claude-opus-5-5"),
        ]
        let rule = TrackerAnalyticsRule(stage: "trial", text: "Снимок обеих тем", added: now.addingTimeInterval(-86_400))
        let changes = count(tasks, .all, rules: [rule]).changes
        let reviewer = changes.filter { $0.kind == .reviewer }
        XCTAssertEqual(reviewer.map(\.task), [4])
        XCTAssertEqual(reviewer.first?.what, "claude-opus-5-5 xhigh")
        XCTAssertEqual(reviewer.first?.was, "gpt-6.2-sol xhigh")
        XCTAssertEqual(changes.filter { $0.kind == .bar }.map(\.what), ["Д1 Д2", "Н2"])
        XCTAssertEqual(changes.filter { $0.kind == .bar }.map(\.task), [2, 4])
        XCTAssertEqual(changes.filter { $0.kind == .rule }.map(\.stage), ["trial"])
        XCTAssertTrue(changes.filter { $0.kind == .judge || $0.kind == .author }.isEmpty)
    }

    // MARK: Reviewers

    // The results by the reviewer's model and effort: rounds, defects of
    // the first rounds, and how often the next round of a series found more.
    func testReviewersAreCountedByModel() {
        let tasks = [
            closedTask(1, daysAgo: 3, rounds: [[defect("A"), defect("B")], [defect("C")], []]),
            closedTask(2, daysAgo: 2, rounds: [[]], model: "claude-opus-5-5"),
        ]
        let reviewers = count(tasks).reviewers
        XCTAssertEqual(reviewers.map(\.model), ["gpt-6.2-sol xhigh", "claude-opus-5-5 xhigh"])
        let codex = reviewers[0]
        XCTAssertEqual(codex.rounds, 3)
        XCTAssertEqual(codex.firstRounds, 1)
        XCTAssertEqual(codex.firstDefects, 2)
        XCTAssertEqual(codex.defects, 3)
        XCTAssertEqual(codex.followed, 2)
        XCTAssertEqual(codex.foundMore, 1)
    }
}
