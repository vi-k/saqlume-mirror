import Foundation
import XCTest
@testable import SaqlumeCore

/// The rule that turns the warnings of `LimitCallBook` into incidents
/// (task 446).
final class LimitRuleTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_798_016_400)

    /// The owner's marks, 2026-12-23; the page and the book read one table.
    func testTheMarksOfTheThreeSteps() {
        let expected: [(RuleSensitivity.Active, Double, Double, Double?)] = [
            (.low, 95, 100, nil), (.medium, 90, 100, nil), (.high, 80, 95, 100),
        ]
        for (sensitivity, low, critical, again) in expected {
            let thresholds = DefaultRules.limitLow.thresholds(RuleGrade(sensitivity), RuleSettings(Settings(sleepMode: .off)))
            XCTAssertEqual(thresholds.first { $0.role == .opens }?.number, low)
            XCTAssertEqual(thresholds.first { $0.role == .opensCritical }?.number, critical)
            XCTAssertEqual(thresholds.first { $0.role == .callsAgain }?.number, again)
            XCTAssertEqual(DefaultRules.limitBand(RuleGrade(sensitivity)), LimitBand(low: Int(low), critical: Int(critical)))
        }
        let description = RuleEngine().descriptions(settings: RuleSettings(Settings(sleepMode: .off))).first { $0.id == "limit_low" }
        XCTAssertEqual(description?.cooldownSeconds, 0, "it repeats nothing, whatever the owner chose for Telegram")
        XCTAssertEqual(description?.sensitivity, .medium)
    }

    /// The incidents of a week that ran out and reset, none of whose
    /// transitions goes to Telegram: the book tells it.
    func testAnIncidentOpensEscalatesAndSaysWhatEndedIt() throws {
        let run = Run(at: base)
        let term = base.addingTimeInterval(3_600)
        XCTAssertEqual(try run.hear(90, until: term).map(\.kind), [.opened])
        XCTAssertEqual(try run.hear(90, until: term).map(\.kind), [], "nothing moved")
        XCTAssertEqual(try run.hear(90, until: term.addingTimeInterval(3)).map(\.kind), [], "the same term")
        XCTAssertEqual(try run.hear(93, until: term).map(\.kind), [.updated])
        XCTAssertEqual(try run.hear(100, until: term).map(\.kind), [.escalated])
        let closed = try XCTUnwrap(run.hear(100, until: term, after: 3_600).first)
        XCTAssertEqual(closed.kind, .recovered)
        XCTAssertEqual(closed.reason?.code, .limitReset)
        XCTAssertEqual(closed.message, "c1: the weekly limit has reset, it was 100% used")
        XCTAssertEqual(closed.openedReason?.until, term.timeIntervalSince1970)
        XCTAssertFalse(run.said.contains(where: \.isAnnounced))
    }

    func testADropIsNotCalledAReset() throws {
        let run = Run(at: base)
        let term = base.addingTimeInterval(86_400)
        _ = try run.hear(99, until: term)
        XCTAssertEqual(
            try run.hear(50, until: term).map(\.message), ["c1: the weekly limit is no longer near its end"])
    }

    /// After a restart the engine knows no incident, and the book's warning
    /// opens it again with the day it began, though nothing moved.
    func testAfterARestartTheIncidentIsOpenedWithItsOwnBeginning() throws {
        let run = Run(at: base)
        let term = base.addingTimeInterval(86_400)
        let first = try XCTUnwrap(run.hear(92, until: term).first)
        run.engine = RuleEngine(rules: [DefaultRules.limitLow])
        let again = try XCTUnwrap(run.hear(92, until: term, after: 7_200).first)
        XCTAssertEqual(again.kind, .opened)
        XCTAssertEqual(again.heldSince, first.heldSince)
    }

    /// A cycle that did not step the book leaves the incident; a warning the
    /// book no longer knows closes it.
    func testNoStepIsNoNewsAndALostWarningIsClosed() throws {
        let run = Run(at: base)
        _ = try run.hear(92, until: base.addingTimeInterval(86_400))
        XCTAssertEqual(try run.evaluate(nil), [])
        let closed = try run.evaluate(LimitStandings())
        XCTAssertEqual(closed.map(\.kind), [.recovered])
        XCTAssertEqual(closed.map(\.message), ["c1: the weekly limit is no longer near its end"])
    }

    private final class Run {
        var engine = RuleEngine(rules: [DefaultRules.limitLow])
        private var book = LimitCallBook()
        private var now: Date
        private(set) var said: [RuleTransition] = []

        init(at now: Date) { self.now = now }

        func hear(_ used: Int, until: Date, after wait: TimeInterval = 5) throws -> [RuleTransition] {
            now += wait
            let standings = book.step(
                [LimitReading(
                    account: LimitAccount(vendor: .claude, slot: "c1"), kind: .sevenDay, login: "c1",
                    used: used, resetsAt: until, at: now)],
                band: DefaultRules.limitBand(.medium), now: now)
            return try evaluate(standings)
        }

        func evaluate(_ limits: LimitStandings?) throws -> [RuleTransition] {
            now += 1
            let transitions = engine.evaluate(
                input: RuleInput(
                    host: try HostSample(
                        capturedAt: now, cpuPercent: MachineCPUShare(percent: 0), memoryUsedBytes: 0, memoryTotalBytes: 1),
                    swapGrowthBytesInLastFiveMinutes: nil, newProcessCountInLastTwoMinutes: nil, agents: nil,
                    limits: limits, sensitivities: [DefaultRules.limitLow.id: .medium]),
                at: now)
            said += transitions
            return transitions
        }
    }
}
