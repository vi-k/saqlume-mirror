import Foundation
import XCTest
@testable import SaqlumeCore

final class ClosedLidDisplaySleepTests: XCTestCase {
    func testClosedLidRequestsDisplaySleepWithoutWaitingForAnIdleTimeout() throws {
        let f = DisplaySleepFixture()

        XCTAssertTrue(try f.controller.update())

        XCTAssertEqual(f.displays.sleepRequests, 1)
    }

    func testOpenOrUnknownLidDoesNotEvenQueryDisplays() throws {
        for closed: Bool? in [false, nil] {
            let f = DisplaySleepFixture()
            f.lid.closed = closed

            XCTAssertFalse(try f.controller.update())

            XCTAssertEqual(f.displays.queries, 0)
            XCTAssertEqual(f.displays.sleepRequests, 0)
        }
    }

    func testExternalDisplayEvenWhenAsleepPreventsTheGlobalSleepRequest() throws {
        for asleep in [false, true] {
            let f = DisplaySleepFixture()
            f.displays.states.append(DisplaySleepState(isBuiltIn: false, isAsleep: asleep))

            XCTAssertFalse(try f.controller.update())

            XCTAssertEqual(f.displays.sleepRequests, 0)
        }
    }

    func testMissingOrAlreadySleepingDisplayNeedsNoRequest() throws {
        for states: [DisplaySleepState] in [[], [.init(isBuiltIn: true, isAsleep: true)]] {
            let f = DisplaySleepFixture()
            f.displays.states = states

            XCTAssertFalse(try f.controller.update())

            XCTAssertEqual(f.displays.sleepRequests, 0)
        }
    }

    func testLidOpeningDuringTheDisplayQueryCancelsTheRequest() throws {
        let f = DisplaySleepFixture()
        f.displays.onQuery = { f.lid.closed = false }

        XCTAssertFalse(try f.controller.update())

        XCTAssertEqual(f.displays.sleepRequests, 0)
    }

    func testAcceptedRequestIsRetriedIfTheDisplayHasNotActuallySlept() throws {
        let f = DisplaySleepFixture()
        XCTAssertTrue(try f.controller.update())

        f.clock.now = 1
        XCTAssertFalse(try f.controller.update())
        f.clock.now = 4.9
        XCTAssertFalse(try f.controller.update())
        XCTAssertEqual(f.displays.sleepRequests, 1)
        f.clock.now = 5
        XCTAssertTrue(try f.controller.update())
        XCTAssertEqual(f.displays.sleepRequests, 2)

        f.displays.states = [.init(isBuiltIn: true, isAsleep: true)]
        f.clock.now = 10
        XCTAssertFalse(try f.controller.update())
        XCTAssertEqual(f.displays.sleepRequests, 2)
    }

    func testRequestFailureRetriesAfterTheCooldown() throws {
        let f = DisplaySleepFixture()
        f.displays.failSleep = true
        XCTAssertThrowsError(try f.controller.update())
        f.clock.now = 1
        XCTAssertFalse(try f.controller.update())

        f.displays.failSleep = false
        f.clock.now = 5
        XCTAssertTrue(try f.controller.update())
        XCTAssertEqual(f.displays.sleepRequests, 2)
    }

    func testUnknownDisplayInventoryNeverSleepsAndCanRecover() throws {
        let f = DisplaySleepFixture()
        f.displays.failQuery = true
        XCTAssertThrowsError(try f.controller.update())
        XCTAssertEqual(f.displays.sleepRequests, 0)

        f.clock.now = 1
        XCTAssertFalse(try f.controller.update())
        XCTAssertEqual(f.displays.queries, 1)
        f.displays.failQuery = false
        f.clock.now = 5
        XCTAssertTrue(try f.controller.update())
    }

    func testNewCloseDoesNotInheritThePreviousClosesCooldown() throws {
        let f = DisplaySleepFixture()
        XCTAssertTrue(try f.controller.update())
        f.clock.now = 0.5
        f.lid.closed = false
        XCTAssertFalse(try f.controller.update())
        f.lid.closed = true
        f.clock.now = 1

        XCTAssertTrue(try f.controller.update())
        XCTAssertEqual(f.displays.sleepRequests, 2)
    }

    func testDisconnectingExternalDisplayAllowsSleepOnTheNextTick() throws {
        let f = DisplaySleepFixture()
        f.displays.states.append(.init(isBuiltIn: false, isAsleep: false))
        XCTAssertFalse(try f.controller.update())
        f.displays.states.removeLast()
        f.clock.now = 1

        XCTAssertTrue(try f.controller.update())
    }

    func testReleasingAndRetakingHoldStartsANewAttempt() throws {
        let f = DisplaySleepFixture()
        XCTAssertTrue(try f.controller.update())
        f.controller.reset()
        f.clock.now = 1

        XCTAssertTrue(try f.controller.update())
        XCTAssertEqual(f.displays.sleepRequests, 2)
    }
}

private struct DisplaySleepFixture {
    let lid = DisplayTestLid()
    let displays = DisplayTestManager()
    let clock = DisplayTestClock()
    let controller: ClosedLidDisplaySleep

    init() {
        let clock = clock
        controller = ClosedLidDisplaySleep(lid: lid, displays: displays, now: { clock.now })
    }
}

private final class DisplayTestLid: ClamshellStateReading, @unchecked Sendable {
    var closed: Bool? = true
    func isClosed() -> Bool? { closed }
}

private final class DisplayTestClock: @unchecked Sendable {
    var now: TimeInterval = 0
}

private final class DisplayTestManager: DisplaySleepManaging, @unchecked Sendable {
    enum Failure: Error { case query, sleep }
    var states = [DisplaySleepState(isBuiltIn: true, isAsleep: false)]
    var queries = 0
    var sleepRequests = 0
    var failQuery = false
    var failSleep = false
    var onQuery: (() -> Void)?

    func onlineDisplays() throws -> [DisplaySleepState] {
        queries += 1
        onQuery?()
        if failQuery { throw Failure.query }
        return states
    }

    func sleepDisplays() throws {
        sleepRequests += 1
        if failSleep { throw Failure.sleep }
    }
}
