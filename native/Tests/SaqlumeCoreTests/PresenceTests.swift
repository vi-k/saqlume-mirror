import Foundation
import XCTest
@testable import SaqlumeCore

/// Whether the owner is at the Mac is decided from what the system says and
/// from nothing else: the threshold is the system's, and a fact that cannot be
/// read keeps him at the Mac. A false start is worse than a missed idle spell.
final class PresenceTests: XCTestCase {
    private func facts(
        locked: Bool? = false,
        onConsole: Bool? = true,
        lidClosed: Bool? = false,
        externalDisplay: Bool? = false,
        idleSeconds: Double? = 0,
        threshold: Double? = 1800,
        screensOff: Bool? = nil
    ) -> PresenceFacts {
        PresenceFacts(
            locked: locked,
            onConsole: onConsole,
            lidClosed: lidClosed,
            externalDisplay: externalDisplay,
            idleSeconds: idleSeconds,
            threshold: threshold,
            screensOff: screensOff
        )
    }

    /// Linux (task 397): Plasma turning every screen off is its own idle
    /// threshold reached, with no input time to read; screens on, or not
    /// read, keep the owner here. The rules before it come first.
    func testEveryScreenTurnedOffIsTheOwnerIdle() {
        let linux = { (screensOff: Bool?) in
            self.facts(idleSeconds: nil, threshold: nil, screensOff: screensOff)
        }
        XCTAssertEqual(Presence.decide(linux(true)), PresenceVerdict(away: true, why: .idle))
        XCTAssertFalse(Presence.decide(linux(false)).away)
        XCTAssertFalse(Presence.decide(linux(nil)).away)
        XCTAssertEqual(Presence.decide(facts(locked: true, screensOff: true)).why, .locked)
        XCTAssertEqual(Presence.decide(facts(lidClosed: true, screensOff: true)).why, .lid)
    }

    func testAnOwnerAtAnOpenUnlockedMacIsHere() {
        XCTAssertEqual(Presence.decide(facts()), PresenceVerdict(away: false, why: nil))
    }

    func testEachSignOnItsOwnSendsTheOwnerAway() {
        XCTAssertEqual(Presence.decide(facts(locked: true)).why, .locked)
        XCTAssertEqual(Presence.decide(facts(onConsole: false)).why, .console)
        XCTAssertEqual(Presence.decide(facts(lidClosed: true, externalDisplay: false)).why, .lid)
        XCTAssertEqual(Presence.decide(facts(idleSeconds: 1800, threshold: 1800)).why, .idle)
        for verdict in [
            Presence.decide(facts(locked: true)),
            Presence.decide(facts(onConsole: false)),
            Presence.decide(facts(lidClosed: true)),
            Presence.decide(facts(idleSeconds: 4000)),
        ] {
            XCTAssertTrue(verdict.away)
        }
    }

    func testAClosedLidWithAnExternalDisplayIsAnOwnerAtTheDesk() {
        XCTAssertFalse(Presence.decide(facts(lidClosed: true, externalDisplay: true)).away)
        // The external display cannot be read: the lid alone does not send him away.
        XCTAssertFalse(Presence.decide(facts(lidClosed: true, externalDisplay: nil)).away)
    }

    func testIdleShortOfTheThresholdIsNotAway() {
        XCTAssertFalse(Presence.decide(facts(idleSeconds: 1799, threshold: 1800)).away)
    }

    func testASystemThatSaysNeverLeavesTheOtherThreeSigns() {
        XCTAssertFalse(Presence.decide(facts(idleSeconds: 1_000_000, threshold: nil)).away)
        XCTAssertTrue(Presence.decide(facts(locked: true, idleSeconds: 1_000_000, threshold: nil)).away)
        XCTAssertTrue(Presence.decide(facts(lidClosed: true, threshold: nil)).away)
    }

    func testAFactThatCannotBeReadKeepsTheOwnerAtTheMac() {
        let unknown = facts(
            locked: nil, onConsole: nil, lidClosed: nil,
            externalDisplay: nil, idleSeconds: nil, threshold: nil
        )
        XCTAssertFalse(Presence.decide(unknown).away)
        XCTAssertFalse(Presence.decide(facts(idleSeconds: nil, threshold: 1)).away)
        XCTAssertFalse(Presence.decide(facts(locked: nil)).away)
        XCTAssertFalse(Presence.decide(facts(onConsole: nil)).away)
        XCTAssertFalse(Presence.decide(facts(lidClosed: nil)).away)
    }

    func testTheFirstReasonInOrderIsNamed() {
        let all = facts(locked: true, onConsole: false, lidClosed: true, idleSeconds: 9000)
        XCTAssertEqual(Presence.decide(all).why, .locked)
        XCTAssertEqual(
            Presence.decide(facts(onConsole: false, lidClosed: true, idleSeconds: 9000)).why,
            .console
        )
        XCTAssertEqual(Presence.decide(facts(lidClosed: true, idleSeconds: 9000)).why, .lid)
    }

    /// The night of 2026-12-10: a notification lit the display for half a
    /// minute three times. Input idle time is not reset by a lit display, and
    /// the screen stays locked: the owner is still away.
    func testANotificationAtNightDoesNotBringTheOwnerBack() {
        let lit = facts(locked: true, idleSeconds: 12, threshold: 1800)
        XCTAssertEqual(Presence.decide(lit), PresenceVerdict(away: true, why: .locked))
    }

    func testInputOnTheLockScreenDoesNotBringTheOwnerBack() {
        XCTAssertTrue(Presence.decide(facts(locked: true, idleSeconds: 0)).away)
    }

    func testSinceMovesOnlyWhenTheAnswerChanges() {
        let t0 = Date(timeIntervalSince1970: 1000)
        let t1 = t0.addingTimeInterval(5)
        let t2 = t1.addingTimeInterval(5)
        let first = Presence.next(facts(), previous: nil, now: t0)
        XCTAssertEqual(first, PresenceReading(away: false, why: nil, since: t0))
        let same = Presence.next(facts(), previous: first, now: t1)
        XCTAssertEqual(same.since, t0)
        let gone = Presence.next(facts(locked: true), previous: same, now: t2)
        XCTAssertEqual(gone, PresenceReading(away: true, why: .locked, since: t2))
        // Another reason while still away is not a new spell.
        let other = Presence.next(facts(locked: true, onConsole: false), previous: gone, now: t2 + 5)
        XCTAssertEqual(other.since, t2)
        XCTAssertEqual(other.why, .locked)
        let idle = Presence.next(facts(idleSeconds: 4000), previous: gone, now: t2 + 10)
        XCTAssertEqual(idle.since, t2)
        XCTAssertEqual(idle.why, .idle)
    }

    /// R2: no idle threshold of saqlume's own. The rule file holds no number.
    func testTheRuleHoldsNoThresholdOfItsOwn() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/SaqlumeCore/Domain/Presence.swift")
        let code = try String(contentsOf: source, encoding: .utf8)
            .split(separator: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
        XCTAssertNil(code.range(of: "(?<![$\\w])[0-9]", options: .regularExpression), "a number in the rule")
    }
}
