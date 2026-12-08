import XCTest
@testable import SaqlumeCore

final class LidDisplayMonitorTests: XCTestCase {
    func testTheSharedWireVocabularyMatchesPhysicalObservations() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("protocol/fixtures/lid-display-states.json")
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
        for row in rows {
            let closed = try XCTUnwrap(row["lid_closed"] as? Bool)
            let on = try XCTUnwrap(row["screen_on"] as? Bool)
            let monitor = LidDisplayMonitor(lid: LidReadings([closed, closed]), displays: Displays(readings: [.init(isBuiltIn: true, isAsleep: !on)]))
            XCTAssertEqual(monitor.read()?.rawValue, row["wire"] as? Int)
        }
        XCTAssertEqual(rows.count, LidDisplayState.allCases.count)
    }

    func testAllFourJointStatesIgnoreExternalDisplaySleep() {
        for closed in [false, true] {
            for asleep in [false, true] {
                let monitor = LidDisplayMonitor(
                    lid: LidReadings([closed, closed]),
                    displays: Displays(readings: [
                        .init(isBuiltIn: false, isAsleep: !asleep),
                        .init(isBuiltIn: true, isAsleep: asleep)
                    ])
                )
                XCTAssertEqual(monitor.read(), LidDisplayState(lidClosed: closed, screenOn: !asleep))
            }
        }
    }

    func testMissingDisplayUnknownLidAndQueryFailuresAreUnknown() {
        for displays in [Displays(readings: []), Displays(readings: [.init(isBuiltIn: false, isAsleep: false)]), Displays(readings: [], fails: true)] {
            XCTAssertNil(LidDisplayMonitor(lid: LidReadings([true, true]), displays: displays).read())
        }
        XCTAssertNil(LidDisplayMonitor(lid: LidReadings([nil]), displays: Displays(readings: [.init(isBuiltIn: true, isAsleep: false)])).read())
    }

    func testLidTransitionDuringDisplayReadDoesNotCreateAnAlarm() {
        XCTAssertNil(LidDisplayMonitor(lid: LidReadings([false, true]), displays: Displays(readings: [.init(isBuiltIn: true, isAsleep: false)])).read())
    }
}

private final class LidReadings: ClamshellStateReading, @unchecked Sendable {
    var values: [Bool?]
    init(_ values: [Bool?]) { self.values = values }
    func isClosed() -> Bool? { values.removeFirst() }
}

private struct Displays: DisplaySleepManaging {
    let readings: [DisplaySleepState]
    var fails = false
    func onlineDisplays() throws -> [DisplaySleepState] {
        if fails { throw DisplaySleepError.queryFailed(1) }
        return readings
    }
    func sleepDisplays() throws { XCTFail("Monitoring must never sleep a display") }
}
