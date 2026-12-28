import Foundation
import XCTest
@testable import SaqlumeCore

/// What the owner is called about when the limits of Claude and codex run out
/// and reset, and that each is said once (task 446).
final class LimitCallBookTests: XCTestCase {
    private static let hour: TimeInterval = 3_600
    private static let day: TimeInterval = 86_400
    private let medium = LimitBand(low: 90, critical: 100)
    private let c1 = LimitAccount(vendor: .claude, slot: "c1")
    /// 23 December 2026, 09:00 UTC.
    private let start = Date(timeIntervalSince1970: 1_798_016_400)

    /// A book on a clock the case moves by hand; a number is checked at the
    /// cycle that hears it unless the case says when.
    private struct Desk {
        var book = LimitCallBook()
        var now: Date
        var band: LimitBand?
        var last = LimitStandings()
        var slack = LimitCallBook.slack
        private var seen: Set<String> = []

        init(at now: Date, band: LimitBand?) {
            self.now = now
            self.band = band
        }

        /// One cycle; what it has to say that no cycle said before.
        mutating func hear(_ readings: [LimitReading], after wait: TimeInterval = 5) -> [LimitCall] {
            now += wait
            let readings = readings.map { reading in
                guard reading.at == .distantPast else { return reading }
                return LimitReading(
                    account: reading.account, kind: reading.kind, login: reading.login, used: reading.used,
                    resetsAt: reading.resetsAt, at: now)
            }
            last = book.step(readings, band: band, slack: slack, now: now)
            let fresh = book.calls.filter { !$0.announced && !seen.contains($0.id) }
            seen.formUnion(fresh.map(\.id))
            return fresh
        }
    }

    private func desk(_ band: LimitBand? = nil, off: Bool = false) -> Desk {
        Desk(at: start, band: off ? nil : band ?? medium)
    }

    private func week(
        _ used: Int, until: Date?, at: Date? = nil, _ account: LimitAccount? = nil
    ) -> LimitReading {
        number(.sevenDay, used, until: until, at: at, account)
    }

    private func number(
        _ kind: LimitKind, _ used: Int, until: Date?, at: Date? = nil, _ account: LimitAccount? = nil
    ) -> LimitReading {
        let account = account ?? c1
        return LimitReading(
            account: account, kind: kind, login: account.slot ?? "Codex", used: used, resetsAt: until,
            at: at ?? .distantPast)
    }

    private func said(_ calls: [LimitCall]) -> [String] {
        calls.map { call in
            "\(call.kind.rawValue): " + call.facts.map {
                RulePhrasebook.sentence($0.reason, measurements: $0.measurements, language: .en)
                    .components(separatedBy: ", resets").first ?? ""
            }.joined(separator: "; ")
        }
    }

    // MARK: - The marks

    func testEachMarkIsSaidOnceAndTheSecondAlone() {
        var desk = desk()
        let term = start + 3 * Self.day
        XCTAssertEqual(said(desk.hear([week(89, until: term)])), [])
        XCTAssertEqual(said(desk.hear([week(90, until: term)])), ["low: c1: the weekly limit is 90% used"])
        XCTAssertEqual(said(desk.hear([week(94, until: term)])), [])
        XCTAssertEqual(said(desk.hear([week(100, until: term)])), ["critical: c1: the weekly limit is 100% used"])
        XCTAssertEqual(desk.book.calls.count, 1, "the second warning takes the first one's place")
        XCTAssertEqual(desk.last.standing.map(\.severity), [.critical])
    }

    /// 100% is said on every step: where the second mark comes before it, as a
    /// third call.
    func testAnEarlySecondMarkIsFollowedByOneOfTheLimitUsedUp() {
        var desk = desk(DefaultRules.limitBand(.high))
        let term = start + 3 * Self.day
        XCTAssertEqual(said(desk.hear([week(80, until: term)])), ["low: c1: the weekly limit is 80% used"])
        XCTAssertEqual(said(desk.hear([week(95, until: term)])), ["critical: c1: the weekly limit is 95% used"])
        XCTAssertEqual(desk.hear([week(99, until: term)]), [])
        XCTAssertEqual(said(desk.hear([week(100, until: term)])), ["critical: c1: the weekly limit is 100% used"])
        XCTAssertEqual(desk.book.calls.count, 1)
        XCTAssertEqual(desk.last.standing.map(\.severity), [.critical])
        XCTAssertEqual(desk.hear([week(100, until: term)]), [])

        var leap = self.desk(DefaultRules.limitBand(.high))
        XCTAssertEqual(leap.hear([week(100, until: term)]).count, 1, "all three passed at once are one call")
    }

    func testBothMarksPassedAtOnceAreOneCall() {
        var desk = desk()
        let term = start + 3 * Self.hour
        _ = desk.hear([number(.fiveHour, 70, until: term)])
        XCTAssertEqual(
            said(desk.hear([number(.fiveHour, 100, until: term)])),
            ["critical: c1: the five-hour limit is 100% used"])
    }

    /// Two sessions at work roll the percent back and forth.
    func testAPercentRolledBackAndForthIsNotSaidTwice() {
        var desk = desk()
        let term = start + 3 * Self.day
        XCTAssertEqual(desk.hear([week(90, until: term)]).count, 1)
        for used in [89, 90, 86, 90] {
            XCTAssertEqual(said(desk.hear([week(used, until: term)])), [])
        }
        XCTAssertEqual(desk.last.standing.count, 1)

        // Five points under the mark it is over, without a word; past the mark
        // again it is news.
        XCTAssertEqual(said(desk.hear([week(85, until: term)])), [])
        XCTAssertEqual(desk.last.standing, [])
        XCTAssertEqual(desk.last.closed.map(\.fact.reason.code), [.limitEased])
        XCTAssertEqual(desk.hear([week(91, until: term)]).count, 1)
    }

    /// How far back a percent has to go is the owner's (`limits.step_back`,
    /// task 562).
    func testAPercentIsSaidAgainOnceItWentAsFarBackAsTheOwnerSet() {
        func said(stepBack: Int) -> Int {
            var desk = desk()
            desk.slack = stepBack
            let term = start + 5 * Self.day
            return [91, 88, 91].map { desk.hear([week($0, until: term)]).count }.reduce(0, +)
        }
        XCTAssertEqual(said(stepBack: 5), 1)
        XCTAssertEqual(said(stepBack: 2), 2)
    }

    func testDownFromTheSecondMarkTheFirstOneStandsWithoutAWord() {
        var desk = desk()
        let term = start + 3 * Self.day
        _ = desk.hear([week(100, until: term)])
        XCTAssertEqual(said(desk.hear([week(95, until: term)])), [])
        XCTAssertEqual(desk.last.standing.map(\.severity), [.warning])
        XCTAssertEqual(desk.book.calls.map(\.announced), [true])
        XCTAssertEqual(desk.book.calls.map(\.telegram), [true])
    }

    func testANumberHoursOldIsNotCalledBy() {
        var desk = desk()
        let term = start + 3 * Self.day
        let old = start - 2 * Self.hour
        XCTAssertEqual(said(desk.hear([week(95, until: term, at: old)])), [])
        XCTAssertEqual(said(desk.hear([week(95, until: term)])), ["low: c1: the weekly limit is 95% used"])
        // Grown old, it closes nothing.
        XCTAssertEqual(said(desk.hear([week(95, until: term, at: start)], after: 3 * Self.hour)), [])
        XCTAssertEqual(desk.last.standing.count, 1)
    }

    // MARK: - The reset by the clock

    func testAResetNeedsNoNumbers() {
        var desk = desk()
        let term = start + Self.hour
        let old = week(97, until: term)
        _ = desk.hear([old])
        XCTAssertEqual(
            said(desk.hear([old], after: Self.hour)), ["reset: c1: the weekly limit has reset, it was 97% used"])
        XCTAssertEqual(desk.last.standing, [])
        XCTAssertEqual(desk.last.closed.map(\.fact.reason.code), [.limitReset])
        XCTAssertEqual(desk.last.closed.first?.fact.measurements.first?.number, 97)
        XCTAssertEqual(said(desk.hear([old])), [], "the books keep the old window till the next answer")
        // Another session names the same term three seconds later.
        XCTAssertEqual(said(desk.hear([week(98, until: term + 3 + Self.hour / 2)])), [])
        XCTAssertEqual(desk.last.standing, [])
        XCTAssertEqual(said(desk.hear([week(2, until: term + 7 * Self.day)])), [])
    }

    /// From any number the week, from 100% alone the five hours (the owner,
    /// 2026-12-23).
    func testTheFiveHoursResetIsNewsOnlyWhenTheyRanOut() {
        for (used, calls) in [(99, 0), (100, 1)] {
            var desk = desk()
            let term = start + Self.hour
            _ = desk.hear([number(.fiveHour, used, until: term)])
            XCTAssertEqual(desk.hear([], after: 2 * Self.hour).count, 0, "gone from the numbers, it is not told")
            var other = self.desk()
            let reading = number(.fiveHour, used, until: term)
            _ = other.hear([reading])
            XCTAssertEqual(other.hear([reading], after: 2 * Self.hour).count, calls, "\(used)%")
        }
        var desk = desk()
        let one = week(1, until: start + Self.hour)
        _ = desk.hear([one])
        XCTAssertEqual(desk.hear([one], after: Self.hour).count, 1)
        var unused = self.desk()
        let none = week(0, until: start + Self.hour)
        _ = unused.hear([none])
        XCTAssertEqual(unused.hear([none], after: Self.hour).count, 0)
    }

    /// Two sessions roll the percent back: the hours ran out all the same.
    func testHoursUsedUpAreNewsWhenTheyResetFromAPercentLess() {
        let term = start + 3 * Self.hour
        for (last, calls) in [(99, ["reset: c1: the five-hour limit has reset, it was 100% used"]), (95, [])] {
            var desk = desk()
            _ = desk.hear([number(.fiveHour, 100, until: term)])
            let rolled = number(.fiveHour, last, until: term)
            _ = desk.hear([rolled])
            XCTAssertEqual(said(desk.hear([rolled], after: 3 * Self.hour)), calls, "\(last)%")
        }
    }

    func testLimitsOfOneTermAreOneCall() {
        var desk = desk()
        let term = start + Self.hour
        let readings = [
            week(97, until: term),
            number(.model("Fable"), 82, until: term + 3),
            week(40, until: term, LimitAccount(vendor: .claude, slot: "c2")),
        ]
        _ = desk.hear(readings)
        XCTAssertEqual(
            said(desk.hear(readings, after: Self.hour - 5)),
            [
                "reset: c1: the weekly limit has reset, it was 97% used; "
                    + "c1: the weekly limit of Fable has reset, it was 82% used",
                "reset: c2: the weekly limit has reset, it was 40% used",
            ])
        XCTAssertEqual(desk.hear(readings, after: 10), [])
    }

    /// A reset the helper slept through is told, and one of days ago is not.
    func testAResetOfDaysAgoIsNotNews() {
        for (away, calls) in [(Self.day / 2, 1), (3 * Self.day, 0)] {
            var desk = desk()
            let reading = week(50, until: start + Self.hour)
            _ = desk.hear([reading])
            XCTAssertEqual(desk.hear([reading], after: away).count, calls)
        }
    }

    // MARK: - The reset ahead of its term

    /// Every time codex's week fell or its term went on, in the files of its
    /// conversations of 24 October to 23 December 2026: thirteen resets and,
    /// on 30 October, one change of plan.
    func testCodexsSixtyDays() {
        let codex = LimitAccount(vendor: .codex, slot: nil)
        let shifts: [(before: Int, after: Int, hours: Double)] = [
            (6, 0, 36.8), (4, 0, 24.1), (21, 0, 48.7), (99, 50, 0), (100, 0, 168), (26, 0, 168.1), (23, 0, 170.5),
            (18, 3, 173.1), (97, 1, 159.7), (34, 2, 25.5), (100, 5, 91.6), (100, 0, 126.3), (60, 1, 66.3),
            (72, 3, 117.5),
        ]
        var resets = 0
        for shift in shifts {
            var desk = desk()
            let term = start + 2 * Self.day
            _ = desk.hear([week(shift.before, until: term, codex)])
            let calls = desk.hear([week(shift.after, until: term + shift.hours * Self.hour, codex)])
            resets += calls.filter { $0.kind == .reset }.count
            XCTAssertEqual(calls.count, shift.hours > 0 ? 1 : 0, "\(shift)")
            XCTAssertEqual(desk.last.standing, [], "\(shift)")
        }
        XCTAssertEqual(resets, 13)
    }

    /// c2's week went from 98% to 0% with its term where it was (task 262).
    func testAWeekThatFellToNothingInItsTermReset() {
        var desk = desk()
        let term = start + 2 * Self.day
        _ = desk.hear([week(98, until: term)])
        XCTAssertEqual(
            said(desk.hear([week(0, until: term)])), ["reset: c1: the weekly limit has reset, it was 98% used"])
        XCTAssertEqual(said(desk.hear([week(1, until: term)])), [])
        XCTAssertEqual(desk.hear([week(90, until: term)]).count, 1, "the same term still counts")
    }

    func testAFewPercentGoneAreAResetOnlyWhenTheyStayGone() {
        var desk = desk()
        let term = start + 2 * Self.day
        _ = desk.hear([week(1, until: term)])
        for used in [0, 1, 0, 1] { XCTAssertEqual(desk.hear([week(used, until: term)], after: 60), []) }

        _ = desk.hear([week(4, until: term)])
        XCTAssertEqual(desk.hear([week(0, until: nil)]), [])
        XCTAssertEqual(desk.hear([week(0, until: nil)], after: 100), [])
        XCTAssertEqual(
            said(desk.hear([week(0, until: nil)], after: 30)),
            ["reset: c1: the weekly limit has reset, it was 4% used"])
        XCTAssertEqual(desk.hear([week(0, until: nil)], after: 300), [])
    }

    /// The term of a window nobody has worked in may slide with each answer.
    func testATermThatSlidesAtNothingUsedIsNotAReset() {
        var desk = desk()
        for hours in 0..<6 {
            let term = start + 7 * Self.day + Double(hours) * 2 * Self.hour
            XCTAssertEqual(desk.hear([week(0, until: term)], after: 2 * Self.hour), [])
        }
        XCTAssertEqual(desk.hear([week(92, until: start + 8 * Self.day)]).count, 1)
    }

    // MARK: - The week from a session, the model from a poll

    private func weekAndModel(_ desk: inout Desk, term: Date) -> (polledAt: Date, reset: [LimitCall]) {
        let polledAt = desk.now
        _ = desk.hear([week(97, until: term), number(.model("Fable"), 82, until: term, at: polledAt)])
        let reset = desk.hear([
            week(1, until: term + 5 * Self.day),
            number(.model("Fable"), 82, until: term, at: polledAt),
        ])
        return (polledAt, reset)
    }

    func testAModelHeardLaterJoinsTheCallAboutItsWeek() throws {
        var desk = desk()
        let term = start + 2 * Self.day
        let (polledAt, reset) = weekAndModel(&desk, term: term)
        XCTAssertEqual(said(reset), ["reset: c1: the weekly limit has reset, it was 97% used"])
        let id = try XCTUnwrap(reset.first?.id)
        desk.book.announced([id])
        desk.book.toldTelegram(id)

        // Told by both channels, the call waits for the model's number.
        let next = term + 5 * Self.day
        _ = desk.hear([
            week(1, until: next), number(.model("Fable"), 82, until: term, at: polledAt),
        ], after: 300)
        XCTAssertEqual(desk.book.calls.map(\.id), [id])

        let calls = desk.hear([week(1, until: next), number(.model("Fable"), 0, until: next)], after: 300)
        XCTAssertEqual(calls, [], "the same call, not a second one")
        let call = try XCTUnwrap(desk.book.calls.first)
        XCTAssertEqual(call.id, id)
        XCTAssertEqual(call.facts.map(\.reason.limit), ["seven_day", "model:Fable"])
        XCTAssertTrue(call.quiet && !call.announced && call.telegram)

        desk.book.announced([id])
        _ = desk.hear([week(1, until: next), number(.model("Fable"), 0, until: next)])
        XCTAssertEqual(desk.book.calls, [])
    }

    func testAModelThatDidNotResetGoesOnAlone() throws {
        var desk = desk()
        let term = start + 2 * Self.day
        let (_, reset) = weekAndModel(&desk, term: term)
        desk.book.announced(Set(reset.map(\.id)))
        desk.book.toldTelegram(try XCTUnwrap(reset.first?.id))
        let next = term + 5 * Self.day
        let readings = [week(1, until: next), number(.model("Fable"), 82, until: term)]
        XCTAssertEqual(desk.hear(readings), [])
        XCTAssertEqual(desk.book.calls, [], "nothing waits for it any more")
        XCTAssertEqual(
            said(desk.hear(readings, after: 2 * Self.day)),
            ["reset: c1: the weekly limit of Fable has reset, it was 82% used"])
    }

    func testAModelWhoseTermCameBeforeItsNumbersIsACallOfItsOwn() {
        var desk = desk()
        let term = start + 2 * Self.day
        let (polledAt, _) = weekAndModel(&desk, term: term)
        let readings = [
            week(1, until: term + 5 * Self.day),
            number(.model("Fable"), 82, until: term, at: polledAt),
        ]
        XCTAssertEqual(
            said(desk.hear(readings, after: 2 * Self.day)),
            ["reset: c1: the weekly limit of Fable has reset, it was 82% used"])
    }

    // MARK: - Gone from the numbers, off, other marks

    func testALimitGoneFromTheNumbersClosesWithoutAWordAndComesBackWithoutOne() {
        var desk = desk()
        let term = start + 3 * Self.hour
        _ = desk.hear([number(.fiveHour, 95, until: term)])
        XCTAssertEqual(desk.hear([]), [])
        XCTAssertEqual(desk.last.closed.map(\.fact.reason.code), [.limitEased])
        XCTAssertEqual(desk.hear([number(.fiveHour, 95, until: term)], after: 60), [])
        XCTAssertEqual(desk.last.standing.count, 1)
    }

    func testOffSaysNothingAndOnAgainSaysWhatStands() {
        var desk = desk()
        let term = start + 3 * Self.day
        _ = desk.hear([week(92, until: term)])
        desk.band = nil
        XCTAssertEqual(desk.hear([week(92, until: term)]), [])
        XCTAssertEqual(desk.book.calls, [])
        XCTAssertEqual(desk.last, LimitStandings())
        XCTAssertEqual(desk.hear([week(40, until: term + 5 * Self.day)]), [], "a reset is not told either")
        desk.band = medium
        XCTAssertEqual(desk.hear([week(40, until: term + 5 * Self.day)]), [])
        XCTAssertEqual(desk.hear([week(92, until: term + 5 * Self.day)]).count, 1)
    }

    func testOtherMarksAreJudgedAtOnce() {
        var desk = desk(LimitBand(low: 95, critical: 100))
        let term = start + 3 * Self.day
        XCTAssertEqual(desk.hear([week(92, until: term)]), [])
        desk.band = medium
        XCTAssertEqual(desk.hear([week(92, until: term)]).count, 1)
        desk.band = LimitBand(low: 95, critical: 100)
        XCTAssertEqual(desk.hear([week(92, until: term)]), [])
        XCTAssertEqual(desk.last.standing, [], "the slack is for a number that moves, not for marks that did")
        desk.band = LimitBand(low: 80, critical: 95)
        XCTAssertEqual(desk.hear([week(96, until: term)]).map(\.kind), [.critical])
    }

    /// The week began anew, so its model's few percent are gone for good and
    /// need no two minutes to be believed.
    func testAFewPercentOfAModelGoneWithItsWeekAreOneCall() {
        let term = start + 3 * Self.day
        for waited in [false, true] {
            var desk = desk()
            _ = desk.hear([week(92, until: term), number(.model("Fable"), 3, until: term + 2)])
            if waited {
                XCTAssertEqual(desk.hear([week(92, until: term), number(.model("Fable"), 0, until: term)]), [])
            }
            let gone = [week(0, until: term), number(.model("Fable"), 0, until: term)]
            XCTAssertEqual(
                said(desk.hear(gone)),
                [
                    "reset: c1: the weekly limit has reset, it was 92% used; "
                        + "c1: the weekly limit of Fable has reset, it was 3% used"
                ])
            XCTAssertEqual(desk.hear(gone, after: 125), [])
            XCTAssertEqual(desk.hear(gone, after: 125), [])
        }
    }

    /// There and back: the high step's 95% was said, and the number has not
    /// moved.
    func testAStepTurnedAwayAndBackSaysNothingAgain() {
        let term = start + 3 * Self.day
        for (step, used) in [(RuleSensitivity.Active.high, 96), (.high, 100), (.medium, 92), (.medium, 87)] {
            for other in RuleSensitivity.Active.allCases where other != step {
                var desk = desk(DefaultRules.limitBand(RuleGrade(step)))
                _ = desk.hear([week(max(used, 90), until: term)])
                _ = desk.hear([week(used, until: term)])
                desk.band = DefaultRules.limitBand(RuleGrade(other))
                let away = desk.hear([week(used, until: term)])
                XCTAssertEqual(away.filter { $0.kind == .reset }, [])
                desk.book.announced(Set(desk.book.calls.map(\.id)))
                desk.band = DefaultRules.limitBand(RuleGrade(step))
                _ = desk.hear([week(used, until: term)])
                XCTAssertEqual(desk.book.calls.map(\.announced), [true], "\(step) \(used)% by \(other)")
                XCTAssertEqual(desk.last.standing.count, 1)
            }
        }
        // Eased and grown anew, it is said anew.
        var desk = desk(DefaultRules.limitBand(.high))
        _ = desk.hear([week(96, until: term)])
        _ = desk.hear([week(84, until: term)])
        XCTAssertEqual(desk.hear([week(96, until: term)]).map(\.kind), [.critical])
    }

    /// The owner turns the step while a warning stands: a mark they were called
    /// about is not said again for its place among the new ones.
    func testAMarkAlreadySaidIsNotSaidAgainByAnotherStep() {
        let term = start + 3 * Self.day
        for (first, used, next) in [
            (RuleSensitivity.Active.medium, 100, RuleSensitivity.Active.high), (.high, 100, .low), (.low, 96, .high),
        ] {
            var desk = desk(DefaultRules.limitBand(RuleGrade(first)))
            let call = desk.hear([week(used, until: term)])
            XCTAssertEqual(call.count, 1)
            desk.book.announced(Set(call.map(\.id)))
            desk.book.toldTelegram(call[0].id)
            desk.band = DefaultRules.limitBand(RuleGrade(next))
            _ = desk.hear([week(used, until: term)])
            XCTAssertEqual(desk.book.calls.map(\.announced), [true], "\(first) to \(next)")
            XCTAssertEqual(desk.book.calls.map(\.telegram), [true], "\(first) to \(next)")
        }
        var desk = desk()
        _ = desk.hear([week(96, until: term)])
        desk.band = DefaultRules.limitBand(.high)
        XCTAssertEqual(desk.hear([week(96, until: term)]).map(\.kind), [.critical], "95% was not said")
    }

    func testTheFirstStepEverSaysWhatIsTrueNow() {
        var desk = desk()
        XCTAssertEqual(desk.hear([week(92, until: start + Self.day)]).count, 1)
        var late = self.desk()
        XCTAssertEqual(late.hear([week(92, until: start - 60)]), [], "a window it never knew")
    }

    // MARK: - The channels and the file

    func testAWarningStaysWhileItStandsAndAResetTillBothToldIt() throws {
        var desk = desk()
        let term = start + Self.hour
        let reading = week(95, until: term)
        let warning = try XCTUnwrap(desk.hear([reading]).first)
        desk.book.announced([warning.id])
        desk.book.toldTelegram(warning.id)
        _ = desk.hear([reading])
        XCTAssertEqual(desk.book.calls.map(\.id), [warning.id])

        let reset = try XCTUnwrap(desk.hear([reading], after: Self.hour).first)
        desk.book.announced([reset.id])
        _ = desk.hear([reading])
        XCTAssertEqual(desk.book.calls.map(\.telegram), [false], "Telegram has not taken it")
        desk.book.toldTelegram(reset.id)
        _ = desk.hear([reading])
        XCTAssertEqual(desk.book.calls, [])
    }

    func testAResetNobodyShowedIsDroppedInADay() {
        var desk = desk()
        let reading = week(95, until: start + Self.hour)
        _ = desk.hear([reading])
        XCTAssertEqual(desk.hear([reading], after: Self.hour).count, 1)
        _ = desk.hear([reading], after: Self.day + 60)
        XCTAssertEqual(desk.book.calls, [])
    }

    /// The helper restarts at each show and each update; whatever stands is
    /// neither said again nor forgotten.
    func testARestartSaysNothingAgain() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("limit-calls-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        for used in [50, 91, 100] {
            var desk = desk()
            let term = start + 2 * Self.hour
            let reading = week(used, until: term)
            _ = desk.hear([reading])
            desk.book.announced(Set(desk.book.calls.map(\.id)))
            let calls = desk.book.calls
            XCTAssertTrue(desk.book.unsaved)
            try desk.book.save(to: url)
            XCTAssertFalse(desk.book.unsaved)

            desk.book = LimitCallBook.load(from: url)
            XCTAssertEqual(desk.hear([reading]), [], "\(used)%")
            XCTAssertEqual(desk.book.calls.map(\.id), calls.map(\.id))
            XCTAssertEqual(desk.last.standing.count, used > 90 ? 1 : 0)
            XCTAssertFalse(desk.book.unsaved, "a cycle that changed nothing writes nothing")

            XCTAssertEqual(desk.hear([reading], after: 2 * Self.hour).map(\.kind), [.reset])
            try desk.book.save(to: url)
            desk.book = LimitCallBook.load(from: url)
            XCTAssertEqual(desk.hear([reading]), [])
            XCTAssertEqual(desk.book.calls.count, 1, "not told yet, it waits through a restart")
        }
        let rights = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(rights, 0o600)
        try Data("{".utf8).write(to: url)
        XCTAssertEqual(LimitCallBook.load(from: url), LimitCallBook())
    }

    // MARK: - Whose numbers

    func testTheReadingsNameTheirLogins() {
        let term = start + Self.day
        func login(_ slot: String?, _ used: Double) -> LoginRateLimits {
            LoginRateLimits(
                accountSlot: slot, windows: [.sevenDay: RateLimitWindow(usedPercentage: used, resetsAt: term)],
                receivedAt: start,
                polled: PolledLimits(
                    at: start + 60, models: [.init(name: "Fable", usedPercentage: 81.6, resetsAt: term)]))
        }
        var book = RateLimitBook()
        book.restore(login("c1", 89.5))
        let one = LimitReading.readings(claude: book, codex: CodexRateLimitBook())
        XCTAssertEqual(one.map(\.login), ["Claude", "Claude"])
        XCTAssertEqual(one.map(\.used), [90, 82], "as the bar rounds them")
        XCTAssertEqual(one.map(\.at), [start, start + 60])
        XCTAssertEqual(one.map(\.target), ["claude:c1/seven_day", "claude:c1/model:Fable"])

        book.restore(login(nil, 10))
        XCTAssertEqual(
            LimitReading.readings(claude: book, codex: CodexRateLimitBook()).map(\.login), [nil, nil, "c1", "c1"])

        var codex = CodexRateLimitBook()
        _ = codex.apply(poll: [.sevenDay: RateLimitWindow(usedPercentage: 5, resetsAt: term)], polled: PolledLimits(at: start))
        let readings = LimitReading.readings(claude: RateLimitBook(), codex: codex)
        XCTAssertEqual(readings.map(\.login), ["Codex"])
        XCTAssertEqual(readings.map(\.target), ["codex/seven_day"])
    }
}
