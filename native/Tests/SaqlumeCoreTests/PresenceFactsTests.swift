import Foundation
import XCTest
@testable import SaqlumeCore

/// The facts of presence are read from the system through thin calls; what
/// those calls say is read here, where a table of cases can stand in for a Mac.
final class PresenceFactsTests: XCTestCase {
    private let onWall = """
        System-wide power settings:
         SleepDisabled\t\t0
        Currently in use:
         standby              1
         Sleep On Power Button 1
         hibernatefile        /var/vm/sleepimage
         powernap             1
         networkoversleep     0
         disksleep            10
         sleep                1 (sleep prevented by caffeinate, powerd, SaqlumeHelper)
         hibernatemode        3
         ttyskeepawake        1
         displaysleep         30
         tcpkeepalive         1
         powermode            0
         womp                 1
        """

    private let onBattery = """
        Currently in use:
         standby              1
         lowpowermode         0
         sleep                1
         displaysleep         2 (display sleep prevented by Amphetamine)
         disksleep            10
        """

    // MARK: - pmset

    func testDisplaySleepIsReadInSecondsFromTheProfileInUse() {
        XCTAssertEqual(PmsetDisplaySleep.seconds(from: onWall), 1800)
        XCTAssertEqual(PmsetDisplaySleep.seconds(from: onBattery), 120)
    }

    func testDisplaySleepNeverOrMissingIsNoThreshold() {
        XCTAssertNil(PmsetDisplaySleep.seconds(from: " displaysleep         0\n"))
        XCTAssertNil(PmsetDisplaySleep.seconds(from: " sleep 1\n disksleep 10\n"))
        XCTAssertNil(PmsetDisplaySleep.seconds(from: ""))
        XCTAssertNil(PmsetDisplaySleep.seconds(from: " displaysleep         soon\n"))
    }

    // MARK: - The threshold

    func testTheThresholdIsTheShorterOfTheTwoThatAreSet() {
        XCTAssertEqual(SystemIdleThreshold.combine(displaySleep: 1800, screenSaver: 300), 300)
        XCTAssertEqual(SystemIdleThreshold.combine(displaySleep: 600, screenSaver: 1200), 600)
        XCTAssertEqual(SystemIdleThreshold.combine(displaySleep: nil, screenSaver: 1200), 1200)
        XCTAssertEqual(SystemIdleThreshold.combine(displaySleep: 1800, screenSaver: 0), 1800)
        XCTAssertEqual(SystemIdleThreshold.combine(displaySleep: 1800, screenSaver: nil), 1800)
        XCTAssertNil(SystemIdleThreshold.combine(displaySleep: nil, screenSaver: 0))
        XCTAssertNil(SystemIdleThreshold.combine(displaySleep: nil, screenSaver: nil))
    }

    // MARK: - The session dictionary

    func testTheSessionDictionaryNamesALockedScreenAndTheConsole() {
        let locked = SessionPresence(dictionary: [
            "CGSSessionScreenIsLocked": true, "kCGSSessionOnConsoleKey": true,
        ])
        XCTAssertEqual(locked.locked, true)
        XCTAssertEqual(locked.onConsole, true)
        let open = SessionPresence(dictionary: ["kCGSSessionOnConsoleKey": false])
        XCTAssertEqual(open.locked, false, "no lock key is an unlocked screen")
        XCTAssertEqual(open.onConsole, false)
        let none = SessionPresence(dictionary: nil)
        XCTAssertNil(none.locked)
        XCTAssertNil(none.onConsole)
        XCTAssertNil(SessionPresence(dictionary: [:]).onConsole)
    }

    // MARK: - The reader

    private final class Sources: @unchecked Sendable {
        var pmsetCalls = 0
        var pmset: String? = nil
        var screenSaver: Double? = nil
        var session: [String: Any]? = ["kCGSSessionOnConsoleKey": true]
        var idle: Double? = 10
        var lid: Bool? = false
        var external: Bool? = false
        var uptime: TimeInterval = 100
    }

    private func reader(_ sources: Sources) -> MacPresenceFacts {
        MacPresenceFacts(
            pmset: {
                sources.pmsetCalls += 1
                return sources.pmset
            },
            screenSaverIdle: { sources.screenSaver },
            session: { sources.session },
            hidIdle: { sources.idle },
            lidClosed: { sources.lid },
            externalDisplay: { sources.external },
            uptime: { sources.uptime }
        )
    }

    func testTheReaderPutsTheFactsTogether() {
        let sources = Sources()
        sources.pmset = onWall
        sources.screenSaver = 600
        sources.lid = true
        sources.external = true
        let facts = reader(sources).read(onWallPower: true)
        XCTAssertEqual(
            facts,
            PresenceFacts(
                locked: false, onConsole: true, lidClosed: true,
                externalDisplay: true, idleSeconds: 10, threshold: 600
            )
        )
    }

    func testPmsetIsAskedOnceAMinuteAndWhenThePowerSourceChanges() {
        let sources = Sources()
        sources.pmset = onWall
        let facts = reader(sources)
        XCTAssertEqual(facts.read(onWallPower: true).threshold, 1800)
        sources.uptime += 5
        sources.pmset = onBattery
        XCTAssertEqual(facts.read(onWallPower: true).threshold, 1800)
        XCTAssertEqual(sources.pmsetCalls, 1)
        sources.uptime += 5
        XCTAssertEqual(facts.read(onWallPower: false).threshold, 120, "the charger came out")
        XCTAssertEqual(sources.pmsetCalls, 2)
        sources.uptime += 30
        _ = facts.read(onWallPower: false)
        XCTAssertEqual(sources.pmsetCalls, 2)
        sources.uptime += 31
        _ = facts.read(onWallPower: false)
        XCTAssertEqual(sources.pmsetCalls, 3)
    }

    func testAPmsetThatWouldNotAnswerLeavesTheScreenSaverAlone() {
        let sources = Sources()
        sources.pmset = nil
        sources.screenSaver = 900
        XCTAssertEqual(reader(sources).read(onWallPower: nil).threshold, 900)
    }
}
