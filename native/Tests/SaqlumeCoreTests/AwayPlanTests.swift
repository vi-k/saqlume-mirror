import Foundation
import XCTest

@testable import SaqlumeCore

/// R19 and R20: what a run for while the owner is away does when they are
/// back, the Mac is hot or runs on its battery.
final class AwayPlanTests: XCTestCase {
    private func plan(
        _ way: AwayReturn, here: Bool, battery: Bool = false, hot: Bool = false, _ say: AwayRunSay = AwayRunSay()
    ) -> AwayPlan {
        .away(way, AwayFacts(ownerHere: here, onBattery: battery, hot: hot), say)
    }

    func testWithTheOwnerAwayOnlyBatteryAndHeatStopIt() {
        for way in AwayReturn.allCases {
            XCTAssertEqual(plan(way, here: false), AwayPlan(), "\(way)")
            XCTAssertEqual(plan(way, here: false, battery: true), AwayPlan(reasons: [.onBattery]), "\(way)")
            XCTAssertEqual(plan(way, here: false, hot: true), AwayPlan(reasons: [.hot]), "\(way)")
            XCTAssertEqual(
                plan(way, here: false, battery: true, hot: true), AwayPlan(reasons: [.onBattery, .hot]), "\(way)")
        }
    }

    func testGoingOnStopsForTheBatteryAlone() {
        XCTAssertEqual(plan(.goOn, here: true), AwayPlan())
        XCTAssertEqual(plan(.goOn, here: true, hot: true), AwayPlan())
        XCTAssertEqual(plan(.goOn, here: true, battery: true, hot: true), AwayPlan(reasons: [.onBattery]))
    }

    func testLoweredItStopsForBatteryAndHeat() {
        XCTAssertEqual(plan(.lower, here: true), AwayPlan(lowered: true))
        XCTAssertEqual(
            plan(.lower, here: true, battery: true, hot: true),
            AwayPlan(reasons: [.onBattery, .hot], lowered: true))
    }

    /// Linux, task 397: a run outside its own scope cannot be lowered, and
    /// is paused rather than going on as if nobody were back; away, it goes.
    func testARunThatCannotBeLoweredIsPausedInstead() {
        let here = AwayFacts(ownerHere: true, hot: true)
        XCTAssertEqual(AwayPlan.away(.lower, here, AwayRunSay(), canLower: false), AwayPlan(reasons: [.ownerBack]))
        XCTAssertEqual(AwayPlan.away(.lower, here, AwayRunSay(), canLower: true), AwayPlan(reasons: [.hot], lowered: true))
        XCTAssertEqual(
            AwayPlan.away(.lower, AwayFacts(ownerHere: false), AwayRunSay(), canLower: false), AwayPlan())
        var answered = AwayRunSay()
        answered.reply(.lower)
        XCTAssertEqual(
            AwayPlan.away(.ask, AwayFacts(ownerHere: true), answered, canLower: false), AwayPlan(reasons: [.ownerBack]))
    }

    func testPausedItStands() {
        XCTAssertEqual(plan(.pause, here: true), AwayPlan(reasons: [.ownerBack]))
        XCTAssertEqual(plan(.pause, here: true, hot: true), AwayPlan(reasons: [.ownerBack]))
    }

    func testAskedItGoesOnTillTheAnswer() {
        XCTAssertEqual(plan(.ask, here: true, hot: true), AwayPlan(asks: true))
        XCTAssertEqual(plan(.ask, here: true, battery: true), AwayPlan(reasons: [.onBattery]), "it does not go")
        var say = AwayRunSay()
        say.reply(.ask)
        XCTAssertTrue(plan(.ask, here: true, say).asks, "no answer")
        for answer in [AwayReturn.goOn, .lower, .pause] {
            say.reply(answer)
            for (battery, hot) in [(false, false), (true, false), (false, true), (true, true)] {
                XCTAssertEqual(
                    plan(.ask, here: true, battery: battery, hot: hot, say),
                    plan(answer, here: true, battery: battery, hot: hot), "\(answer)")
            }
        }
    }

    /// An answer is to this return; the next one asks again.
    func testTheAnswerHoldsTillTheOwnerLeaves() {
        var say = AwayRunSay()
        say.reply(.pause)
        say.see(AwayFacts(ownerHere: true))
        XCTAssertEqual(plan(.ask, here: true, say).reasons, [.ownerBack])
        say.see(AwayFacts(ownerHere: false))
        XCTAssertTrue(plan(.ask, here: true, say).asks)
    }

    func testTheHandStopsAnyRun() {
        var say = AwayRunSay()
        say.pause()
        for way in AwayReturn.allCases {
            XCTAssertEqual(plan(way, here: false, say).reasons, [.owner], "\(way)")
            XCTAssertFalse(plan(way, here: true, say).asks, "\(way)")
        }
        XCTAssertEqual(AwayPlan.hand(say), AwayPlan(reasons: [.owner]))
        say.goOn(past: [.owner])
        XCTAssertEqual(AwayPlan.hand(say), AwayPlan())
    }

    /// «Continue» puts aside what stops the run now, and only that; a reason
    /// put aside is back once it has passed.
    func testContinuePutsAsideWhatActsTillItPasses() {
        var say = AwayRunSay()
        say.pause()
        let hot = AwayFacts(ownerHere: false, hot: true)
        say.goOn(past: plan(.lower, here: false, hot: true, say).reasons)
        say.see(hot)
        XCTAssertEqual(AwayPlan.away(.lower, hot, say), AwayPlan())
        XCTAssertEqual(plan(.lower, here: false, battery: true, hot: true, say).reasons, [.onBattery])

        say.see(AwayFacts(ownerHere: false))
        say.see(hot)
        XCTAssertEqual(AwayPlan.away(.lower, hot, say).reasons, [.hot], "it passed, and is back")
    }

    func testContinueUnderPauseHoldsTillTheNextReturn() {
        var say = AwayRunSay()
        say.goOn(past: [.ownerBack])
        say.see(AwayFacts(ownerHere: true))
        XCTAssertEqual(plan(.pause, here: true, say), AwayPlan())
        say.see(AwayFacts(ownerHere: false))
        say.see(AwayFacts(ownerHere: true))
        XCTAssertEqual(plan(.pause, here: true, say).reasons, [.ownerBack])
    }

    func testTheFactsAreReadApart() {
        let here = PresenceReading(away: false, why: nil, since: Date(timeIntervalSince1970: 0))
        let away = PresenceReading(away: true, why: .locked, since: Date(timeIntervalSince1970: 0))
        let battery = BatteryReading(percent: 80, isCharging: false, isOnWallPower: false)
        XCTAssertEqual(
            AwayFacts(here, thermal: .critical, battery: battery), AwayFacts(ownerHere: true, onBattery: true, hot: true))
        XCTAssertEqual(AwayFacts(away, thermal: .fair, battery: nil), AwayFacts(ownerHere: false))
        XCTAssertEqual(AwayFacts(nil, thermal: .serious, battery: nil), AwayFacts(ownerHere: true, hot: true))
    }

    /// The setting (R19): a settings file from before it, and a word of a
    /// newer window, are the lowered run; the owner's word is kept.
    func testTheSettingIsReadSoftlyAndKept() throws {
        func disk(_ fields: String) throws -> AwayReturn {
            try JSONDecoder().decode(Settings.self, from: Data("{\"sleepMode\":\"off\"\(fields)}".utf8)).awayReturn
        }
        XCTAssertEqual(try disk(""), .lower)
        XCTAssertEqual(try disk(",\"awayReturn\":\"later_build\""), .lower)
        XCTAssertEqual(try disk(",\"awayReturn\":\"go_on\""), .goOn)
        let wire = try ProtocolCodec.decodeDomain(
            Settings.self, from: ["sleep_mode": .string("off"), "away_return": .string("ask")])
        XCTAssertEqual(wire.awayReturn, .ask)
        XCTAssertEqual(try ProtocolCodec.encodeDomain(wire)["away_return"], .string("ask"))
    }
}
