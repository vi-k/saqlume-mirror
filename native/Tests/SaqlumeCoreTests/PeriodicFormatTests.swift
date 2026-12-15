import Foundation
import XCTest
@testable import SaqlumeCore

final class PeriodicFormatTests: XCTestCase {
    private let zone = TimeZone(identifier: "Asia/Almaty")!

    private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    func testReadsEveryKeyOfTheHeader() {
        let doc = TrackerFormat.parse("""
            ---
            title: Ночной прогон
            status: paused
            rule: at 03:00 daily
            zone: Asia/Almaty
            next: 2026-12-14T03:00:00+05:00
            next_reason: ждём релиз
            runner: command_then_agent
            command: tool/run.sh --nightly
            agent: claude
            login: work
            model: opus
            limit: 90m
            run: 84-217 catch_up 2026-12-13T03:00:00+05:00 2026-12-13T07:12:00+05:00 launching 2026-12-13T07:12:00+05:00
            run_process: 4242 1765580000 501
            run_report: {"next":"2026-12-13T09:00:00+05:00","reason":"почта молчит","report":"2 письма"}
            runs: 217
            ---
            Проверить модели.
            """)
        XCTAssertEqual(doc.periodicStatus, .paused)
        XCTAssertEqual(doc.periodicRule, .at(hour: 3, minute: 0,
            days: .week(Set(PeriodicWeekday.allCases)), zone: "Asia/Almaty"))
        XCTAssertEqual(doc.periodicNext, date("2026-12-13T22:00:00Z"))
        XCTAssertEqual(doc.periodicNextReason, "ждём релиз")
        XCTAssertEqual(doc.periodicRunner, .commandThenAgent)
        XCTAssertEqual(doc.periodicCommand, "tool/run.sh --nightly")
        XCTAssertEqual(doc.periodicAgent, "claude")
        XCTAssertEqual(doc.periodicLogin, "work")
        XCTAssertEqual(doc.periodicModel, "opus")
        XCTAssertEqual(doc.periodicLimit, 5400)
        XCTAssertEqual(doc.periodicRun, PeriodicRunState(
            id: "84-217", by: .catchUp, due: date("2026-12-12T22:00:00Z"),
            started: date("2026-12-13T02:12:00Z"), phase: .launching,
            phaseStarted: date("2026-12-13T02:12:00Z")))
        XCTAssertEqual(doc.periodicRunProcess?.pid, 4242)
        XCTAssertEqual(doc.periodicRunReport, PeriodicCommandReport(
            report: "2 письма", next: "2026-12-13T09:00:00+05:00", reason: "почта молчит"))
        XCTAssertEqual(doc.periodicRuns, 217)
    }

    func testAHeaderWithoutTheKeysHasTheirDefaults() {
        let doc = TrackerFormat.parse("---\ntitle: A\nlimit: 30h\nrule: every 1m\n---\n")
        XCTAssertNil(doc.periodicStatus)
        XCTAssertNil(doc.periodicRule, "a rule under five minutes is none")
        XCTAssertNil(doc.periodicNext)
        XCTAssertNil(doc.periodicRun)
        XCTAssertEqual(doc.periodicLimit, PeriodicFormat.defaultLimit, "past a day is no limit")
        XCTAssertEqual(doc.periodicRuns, 0)
    }

    func testARunStateGoesRoundTheHeader() {
        let run = PeriodicRunState(
            id: "7-3", by: .schedule, due: date("2026-12-13T22:00:00Z"),
            started: date("2026-12-13T22:00:40Z"), phase: .waiting,
            phaseStarted: date("2026-12-13T22:00:40Z"))
        let written = run.written(zone: zone)
        XCTAssertEqual(
            written,
            "7-3 schedule 2026-12-14T03:00:00+05:00 2026-12-14T03:00:40+05:00 waiting 2026-12-14T03:00:40+05:00")
        XCTAssertEqual(PeriodicRunState(written: written), run)
        let launched = run.entering(.launching, at: date("2026-12-14T01:00:00Z"))
        XCTAssertEqual(launched.started, run.started)
        XCTAssertEqual(launched.phase, .launching)
        XCTAssertNil(PeriodicRunState(written: written.replacingOccurrences(of: "waiting", with: "sleeping")))
        XCTAssertNil(PeriodicRunState(written: "7-3"))
    }

    func testTheConditionIsAKeyOfTheHeader() {
        XCTAssertEqual(TrackerFormat.parse("---\ntitle: A\nwhen: away\n---\n").periodicWhen, .away)
        XCTAssertNil(TrackerFormat.parse("---\ntitle: A\n---\n").periodicWhen, "no key, no condition")
        XCTAssertNil(TrackerFormat.parse("---\ntitle: A\nwhen: night\n---\n").periodicWhen)
    }

    func testARunWaitingTillTheOwnerIsAwayGoesRoundTheHeader() {
        let written =
            "152-19 schedule 2026-12-14T14:00:00+05:00 2026-12-14T14:00:40+05:00 away 2026-12-14T14:00:40+05:00"
        let run = PeriodicRunState(written: written)
        XCTAssertEqual(run?.phase, .away)
        XCTAssertEqual(run?.due, date("2026-12-14T09:00:00Z"))
        XCTAssertEqual(run?.written(zone: zone), written)
    }

    func testALineCountsTheInterruptionsInARow() {
        let line = PeriodicRunLine(
            id: "152-20", started: "2026-12-14T02:00:00+05:00",
            ended: "2026-12-14T02:31:00+05:00", by: .schedule, outcome: .nothing,
            report: "", why: PeriodicInterruption.ownerBack.rawValue, interrupted: 3)
        let history = PeriodicFormat.appending(line, to: "")
        XCTAssertTrue(history.contains("\"interrupted\":3"))
        XCTAssertTrue(history.contains("\"why\":\"owner back\""))
        XCTAssertEqual(PeriodicFormat.runs(in: history), [line])
        let old = #"{"announced":false,"by":"schedule","ended":"x","id":"1-1","outcome":"nothing","report":"","started":"x"}"#
        XCTAssertEqual(PeriodicRunLine(written: old)?.interrupted, nil)
        XCTAssertFalse(PeriodicRunLine(written: old)!.written.contains("interrupted"))
        XCTAssertEqual(
            PeriodicInterruption.allCases.map(\.rawValue),
            ["owner back", "yielded", "on battery", "hot"])
    }

    func testLimitsAreMinutesOrHoursWithinADay() {
        XCTAssertEqual(PeriodicFormat.limit("1m"), 60)
        XCTAssertEqual(PeriodicFormat.limit("2h"), 7200)
        XCTAssertEqual(PeriodicFormat.limit("24h"), 86_400)
        XCTAssertNil(PeriodicFormat.limit("25h"))
        XCTAssertNil(PeriodicFormat.limit("0m"))
        XCTAssertNil(PeriodicFormat.limit("2d"))
        XCTAssertEqual(PeriodicFormat.limitText(5400), "90m")
        XCTAssertEqual(PeriodicFormat.limitText(7200), "2h")
    }

    func testALineOfHistoryGoesRoundTheFile() {
        let line = PeriodicRunLine(
            id: "84-217", started: "2026-12-13T03:00:00+05:00",
            ended: "2026-12-13T03:41:00+05:00", by: .catchUp, outcome: .found,
            report: "нарушение в мире wide", why: nil, log: "84-217",
            session: "claude 4c81", next: "2026-12-14T03:00:00+05:00",
            nextReason: "после релиза")
        let history = PeriodicFormat.appending(line, to: "")
        XCTAssertTrue(history.hasSuffix("\n"))
        XCTAssertTrue(history.contains("\"by\":\"catch_up\""))
        XCTAssertTrue(history.contains("\"next_reason\":\"после релиза\""))
        XCTAssertEqual(PeriodicFormat.runs(in: history), [line])
    }

    func testHistoryKeepsTheLastFiveHundred() {
        var history = ""
        for count in 1...503 {
            history = PeriodicFormat.appending(PeriodicRunLine(
                id: "1-\(count)", started: "s", ended: "e", by: .schedule,
                outcome: .nothing, report: "ok"), to: history)
        }
        let runs = PeriodicFormat.runs(in: history)
        XCTAssertEqual(runs.count, 500)
        XCTAssertEqual(runs.first?.id, "1-4")
        XCTAssertEqual(runs.last?.id, "1-503")
    }

    func testAnUnreadableLineIsPassedOverNotTheFile() {
        let good = PeriodicRunLine(
            id: "1-1", started: "s", ended: "e", by: .owner, outcome: .failed,
            report: "exit 3", why: "exit 3")
        let history = "{broken\n" + good.written + "\n"
        XCTAssertEqual(PeriodicFormat.runs(in: history), [good])
    }

    func testMemoryIsJSONWithinItsLimit() {
        XCTAssertTrue(PeriodicFormat.isState(Data(#"{"seen":[1,2]}"#.utf8)))
        XCTAssertTrue(PeriodicFormat.isState(Data("[]".utf8)))
        XCTAssertFalse(PeriodicFormat.isState(Data("not json".utf8)))
        let big = "\"" + String(repeating: "x", count: PeriodicFormat.stateLimit) + "\""
        XCTAssertFalse(PeriodicFormat.isState(Data(big.utf8)))
    }

    func testAResultFileSaysItsKeys() {
        let result = PeriodicResult.parse("""
            outcome: found
            report: новых issues: 2
            next: 2026-12-14T10:00:00+05:00
            reason: выходной у сервера
            """)
        XCTAssertEqual(result, PeriodicResult(
            outcome: .found, report: "новых issues: 2",
            next: date("2026-12-14T05:00:00Z"), reason: "выходной у сервера"))
        XCTAssertEqual(PeriodicResult.parse(""), PeriodicResult())
        XCTAssertEqual(PeriodicResult.parse("\n  \n"), PeriodicResult())
        XCTAssertEqual(PeriodicResult.parse("outcome: stopped")?.outcome, .stopped)
    }

    func testASlipInTheResultFileIsNoResult() {
        XCTAssertNil(PeriodicResult.parse("outcom: found"))
        XCTAssertNil(PeriodicResult.parse("outcome: failed"), "a failure is the helper's word")
        XCTAssertNil(PeriodicResult.parse("outcome: maybe"))
        XCTAssertNil(PeriodicResult.parse("next: tomorrow"))
        XCTAssertNil(PeriodicResult.parse("found"))
    }

    func testAReportIsOneLineWithinItsLimit() {
        let long = String(repeating: "а", count: 250)
        let report = PeriodicResult.parse("report: \(long)")?.report
        XCTAssertEqual(report?.count, PeriodicFormat.reportLimit)
        XCTAssertEqual(report?.last, "…")
        XCTAssertEqual(PeriodicFormat.line(" a\nb \n", limit: 10), "a b")
    }

    func testATaskAddedByARunNamesThePeriodicTask() {
        XCTAssertEqual(TrackerFormat.parse("---\ntitle: A\nperiodic: 84\n---\n").periodicOrigin, 84)
        XCTAssertNil(TrackerFormat.parse("---\ntitle: A\nperiodic: 0\n---\n").periodicOrigin)
    }
}
