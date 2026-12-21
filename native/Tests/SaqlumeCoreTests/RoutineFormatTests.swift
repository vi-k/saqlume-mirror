import Foundation
import XCTest
@testable import SaqlumeCore

final class RoutineFormatTests: XCTestCase {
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
        XCTAssertEqual(doc.routineStatus, .paused)
        XCTAssertEqual(doc.routineRule, .at(hour: 3, minute: 0,
            days: .week(Set(RoutineWeekday.allCases)), zone: "Asia/Almaty"))
        XCTAssertEqual(doc.routineNext, date("2026-12-13T22:00:00Z"))
        XCTAssertEqual(doc.routineNextReason, "ждём релиз")
        XCTAssertEqual(doc.routineRunner, .commandThenAgent)
        XCTAssertEqual(doc.routineCommand, "tool/run.sh --nightly")
        XCTAssertEqual(doc.routineAgent, "claude")
        XCTAssertEqual(doc.routineLogin, "work")
        XCTAssertEqual(doc.routineModel, "opus")
        XCTAssertEqual(doc.routineLimit, 5400)
        XCTAssertEqual(doc.routineRun, RoutineRunState(
            id: "84-217", by: .catchUp, due: date("2026-12-12T22:00:00Z"),
            started: date("2026-12-13T02:12:00Z"), phase: .launching,
            phaseStarted: date("2026-12-13T02:12:00Z")))
        XCTAssertEqual(doc.routineRunProcess?.pid, 4242)
        XCTAssertEqual(doc.routineRunReport, RoutineCommandReport(
            report: "2 письма", next: "2026-12-13T09:00:00+05:00", reason: "почта молчит"))
        XCTAssertEqual(doc.routineRuns, 217)
    }

    func testAHeaderWithoutTheKeysHasTheirDefaults() {
        let doc = TrackerFormat.parse("---\ntitle: A\nlimit: 30h\nrule: every 1m\n---\n")
        XCTAssertNil(doc.routineStatus)
        XCTAssertNil(doc.routineRule, "a rule under five minutes is none")
        XCTAssertNil(doc.routineNext)
        XCTAssertNil(doc.routineRun)
        XCTAssertEqual(doc.routineLimit, RoutineFormat.defaultLimit, "past a day is no limit")
        XCTAssertEqual(doc.routineRuns, 0)
    }

    func testARunStateGoesRoundTheHeader() {
        let run = RoutineRunState(
            id: "7-3", by: .schedule, due: date("2026-12-13T22:00:00Z"),
            started: date("2026-12-13T22:00:40Z"), phase: .waiting,
            phaseStarted: date("2026-12-13T22:00:40Z"))
        let written = run.written(zone: zone)
        XCTAssertEqual(
            written,
            "7-3 schedule 2026-12-14T03:00:00+05:00 2026-12-14T03:00:40+05:00 waiting 2026-12-14T03:00:40+05:00")
        XCTAssertEqual(RoutineRunState(written: written), run)
        let launched = run.entering(.launching, at: date("2026-12-14T01:00:00Z"))
        XCTAssertEqual(launched.started, run.started)
        XCTAssertEqual(launched.phase, .launching)
        XCTAssertNil(RoutineRunState(written: written.replacingOccurrences(of: "waiting", with: "sleeping")))
        XCTAssertNil(RoutineRunState(written: "7-3"))
    }

    func testTheConditionIsAKeyOfTheHeader() {
        XCTAssertEqual(TrackerFormat.parse("---\ntitle: A\nwhen: away\n---\n").routineWhen, .away)
        XCTAssertNil(TrackerFormat.parse("---\ntitle: A\n---\n").routineWhen, "no key, no condition")
        XCTAssertNil(TrackerFormat.parse("---\ntitle: A\nwhen: night\n---\n").routineWhen)
    }

    func testARunWaitingTillTheOwnerIsAwayGoesRoundTheHeader() {
        let written =
            "152-19 schedule 2026-12-14T14:00:00+05:00 2026-12-14T14:00:40+05:00 away 2026-12-14T14:00:40+05:00"
        let run = RoutineRunState(written: written)
        XCTAssertEqual(run?.phase, .away)
        XCTAssertEqual(run?.due, date("2026-12-14T09:00:00Z"))
        XCTAssertEqual(run?.written(zone: zone), written)
    }

    func testALineCountsTheInterruptionsInARow() {
        let line = RoutineRunLine(
            id: "152-20", started: "2026-12-14T02:00:00+05:00",
            ended: "2026-12-14T02:31:00+05:00", by: .schedule, outcome: .nothing,
            report: "", why: RoutineInterruption.ownerBack.rawValue, interrupted: 3)
        let history = RoutineFormat.appending(line, to: "")
        XCTAssertTrue(history.contains("\"interrupted\":3"))
        XCTAssertTrue(history.contains("\"why\":\"owner back\""))
        XCTAssertEqual(RoutineFormat.runs(in: history), [line])
        let old = #"{"announced":false,"by":"schedule","ended":"x","id":"1-1","outcome":"nothing","report":"","started":"x"}"#
        XCTAssertEqual(RoutineRunLine(written: old)?.interrupted, nil)
        XCTAssertFalse(RoutineRunLine(written: old)!.written.contains("interrupted"))
        XCTAssertEqual(
            RoutineInterruption.allCases.map(\.rawValue),
            ["owner back", "yielded", "on battery", "hot"])
    }

    func testLimitsAreMinutesOrHoursWithinADay() {
        XCTAssertEqual(RoutineFormat.limit("1m"), 60)
        XCTAssertEqual(RoutineFormat.limit("2h"), 7200)
        XCTAssertEqual(RoutineFormat.limit("24h"), 86_400)
        XCTAssertNil(RoutineFormat.limit("25h"))
        XCTAssertNil(RoutineFormat.limit("0m"))
        XCTAssertNil(RoutineFormat.limit("2d"))
        XCTAssertEqual(RoutineFormat.limitText(5400), "90m")
        XCTAssertEqual(RoutineFormat.limitText(7200), "2h")
    }

    func testALineOfHistoryGoesRoundTheFile() {
        let line = RoutineRunLine(
            id: "84-217", started: "2026-12-13T03:00:00+05:00",
            ended: "2026-12-13T03:41:00+05:00", by: .catchUp, outcome: .found,
            report: "нарушение в мире wide", why: nil, log: "84-217",
            session: "claude 4c81", next: "2026-12-14T03:00:00+05:00",
            nextReason: "после релиза")
        let history = RoutineFormat.appending(line, to: "")
        XCTAssertTrue(history.hasSuffix("\n"))
        XCTAssertTrue(history.contains("\"by\":\"catch_up\""))
        XCTAssertTrue(history.contains("\"next_reason\":\"после релиза\""))
        XCTAssertEqual(RoutineFormat.runs(in: history), [line])
    }

    func testHistoryKeepsTheLastFiveHundred() {
        var history = ""
        for count in 1...503 {
            history = RoutineFormat.appending(RoutineRunLine(
                id: "1-\(count)", started: "s", ended: "e", by: .schedule,
                outcome: .nothing, report: "ok"), to: history)
        }
        let runs = RoutineFormat.runs(in: history)
        XCTAssertEqual(runs.count, 500)
        XCTAssertEqual(runs.first?.id, "1-4")
        XCTAssertEqual(runs.last?.id, "1-503")
    }

    func testAnUnreadableLineIsPassedOverNotTheFile() {
        let good = RoutineRunLine(
            id: "1-1", started: "s", ended: "e", by: .owner, outcome: .failed,
            report: "exit 3", why: "exit 3")
        let history = "{broken\n" + good.written + "\n"
        XCTAssertEqual(RoutineFormat.runs(in: history), [good])
    }

    func testMemoryIsJSONWithinItsLimit() {
        XCTAssertTrue(RoutineFormat.isState(Data(#"{"seen":[1,2]}"#.utf8)))
        XCTAssertTrue(RoutineFormat.isState(Data("[]".utf8)))
        XCTAssertFalse(RoutineFormat.isState(Data("not json".utf8)))
        let big = "\"" + String(repeating: "x", count: RoutineFormat.stateLimit) + "\""
        XCTAssertFalse(RoutineFormat.isState(Data(big.utf8)))
    }

    func testAResultFileSaysItsKeys() {
        let result = RoutineResult.parse("""
            outcome: found
            report: новых issues: 2
            next: 2026-12-14T10:00:00+05:00
            reason: выходной у сервера
            """)
        XCTAssertEqual(result, RoutineResult(
            outcome: .found, report: "новых issues: 2",
            next: date("2026-12-14T05:00:00Z"), reason: "выходной у сервера"))
        XCTAssertEqual(RoutineResult.parse(""), RoutineResult())
        XCTAssertEqual(RoutineResult.parse("\n  \n"), RoutineResult())
        XCTAssertEqual(RoutineResult.parse("outcome: stopped")?.outcome, .stopped)
    }

    func testASlipInTheResultFileIsNoResult() {
        XCTAssertNil(RoutineResult.parse("outcom: found"))
        XCTAssertNil(RoutineResult.parse("outcome: failed"), "a failure is the helper's word")
        XCTAssertNil(RoutineResult.parse("outcome: maybe"))
        XCTAssertNil(RoutineResult.parse("next: tomorrow"))
        XCTAssertNil(RoutineResult.parse("found"))
    }

    func testAReportIsOneLineWithinItsLimit() {
        let long = String(repeating: "а", count: 250)
        let report = RoutineResult.parse("report: \(long)")?.report
        XCTAssertEqual(report?.count, RoutineFormat.reportLimit)
        XCTAssertEqual(report?.last, "…")
        XCTAssertEqual(RoutineFormat.line(" a\nb \n", limit: 10), "a b")
    }

    func testATaskAddedByARunNamesTheRoutineByKey() {
        // By key since task 426; a number is the move's to read.
        XCTAssertEqual(TrackerFormat.parse("---\ntitle: A\nroutine: check-mail\n---\n").routineOrigin, .of("check-mail"))
        XCTAssertNil(TrackerFormat.parse("---\ntitle: A\nroutine: 84\n---\n").routineOrigin)
        XCTAssertNil(TrackerFormat.parse("---\ntitle: A\nroutine: Check_Mail\n---\n").routineOrigin)
        // `routine`, and `periodic` as a build before task 393 wrote it.
        for key in ["routine", "periodic"] {
            XCTAssertEqual(TrackerFormat.parse("---\ntitle: A\n\(key): 84\n---\n").formerRoutineOrigin, 84, key)
            XCTAssertNil(TrackerFormat.parse("---\ntitle: A\n\(key): 0\n---\n").formerRoutineOrigin, key)
        }
        XCTAssertNil(TrackerFormat.parse("---\ntitle: A\nroutine: check-mail\n---\n").formerRoutineOrigin)
    }
}
