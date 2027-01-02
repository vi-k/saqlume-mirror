import Foundation
import XCTest
@testable import SaqlumeCore

/// The kinds of events and the rule on them (task 383).
final class RoutineEventTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Kind: Decodable {
            let kind: String
            let moments: [RoutineMoment]
        }
        let kinds: [Kind]
    }

    private func rule(_ text: String) -> Result<RoutineRule, RoutineRuleError> { RoutineRule.parse(text, zone: nil) }

    private func refused(_ text: String) -> RoutineRuleError? {
        if case .failure(let error) = rule(text) { error } else { nil }
    }

    func testTheKindsAreThoseOfTheFixture() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("protocol/fixtures/routine-events.json")
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        XCTAssertEqual(
            RoutineEventKind.all, fixture.kinds.map { RoutineEventKind(name: $0.kind, moments: $0.moments) })
    }

    /// A rule added to the alerts starts routines too, or this says so.
    func testEveryAlertIsAnEvent() {
        XCTAssertEqual(Set(RoutineEventKind.all.map(\.name)), Set(DefaultRules.all.map(\.id)))
        XCTAssertEqual(RoutineEventKind.all.count, DefaultRules.all.count)
    }

    func testReadsAndWritesARule() throws {
        let text = "on low_disk_space:began low_power_mode:began,ended apart 1h"
        let read = try rule(text).get()
        XCTAssertEqual(read.text, text)
        XCTAssertEqual(read.events?.apart, 3600)
        XCTAssertNil(read.zone)
        XCTAssertNil(read.next(after: Date()))
        XCTAssertFalse(read.isManual)
        XCTAssertFalse(read.isOnce)
        // In the list's order, each kind once.
        XCTAssertEqual(
            try rule("on low_power_mode:ended  low_disk_space:began low_power_mode:began apart 60m").get(), read)
    }

    func testSaysWhatIsWrong() {
        XCTAssertEqual(refused("on"), .noEvent)
        XCTAssertEqual(refused("on apart 1h"), .noEvent)
        XCTAssertEqual(refused("on task_closed:happened"), .unknownEvent)
        XCTAssertEqual(refused("on low_power_mode"), .badMoment)
        XCTAssertEqual(refused("on low_power_mode:"), .badMoment)
        XCTAssertEqual(refused("on low_power_mode:began,"), .badMoment)
        XCTAssertEqual(refused("on low_power_mode:worse"), .badMoment)
        XCTAssertEqual(refused("on helper_stalled:began"), .badMoment)
        XCTAssertEqual(refused("on low_power_mode:began apart"), .unreadable)
        XCTAssertEqual(refused("on low_power_mode:began apart 1w"), .unreadable)
        XCTAssertEqual(refused("on low_power_mode:began apart 1h low_disk_space:began"), .unreadable)
    }

    func testItsIntervalIsNoShorterThanTheSetting() throws {
        XCTAssertTrue(try rule("on low_power_mode:began apart 4m").get().isMoreOften(than: 300))
        XCTAssertFalse(try rule("on low_power_mode:began apart 5m").get().isMoreOften(than: 300))
        XCTAssertFalse(try rule("on low_power_mode:began").get().isMoreOften(than: 300))
    }

    /// The window may choose every event with every moment: what it sends is
    /// read (review of task 383, finding 6).
    func testARuleOnEverythingIsReadFromTheWindow() throws {
        let rule = "on " + RoutineEventKind.all.map { kind in
            kind.name + ":" + kind.moments.map(\.rawValue).joined(separator: ",")
        }.joined(separator: " ") + " apart 12h"
        XCTAssertGreaterThan(rule.utf8.count, 256)
        XCTAssertNoThrow(try RoutineRule.parse(rule, zone: nil).get())
        XCTAssertNoThrow(
            try HelperRouteRequest.decode(
                kind: .trackerChange,
                payload: [
                    "project": .string("/Users/owner/dev/app"),
                    "change": .object([
                        "kind": .string("routine"), "routine": .string("mail"), "action": .string("settings"),
                        "settings": .object([
                            "rule": .string(rule), "runner": .string("command"), "command": .string("tool/mail.sh"),
                        ]),
                    ]),
                ]))
    }

    func testWaitsForItsMomentsAlone() throws {
        let events = try XCTUnwrap(try rule("on low_power_mode:ended").get().events)
        func event(_ kind: String, _ moment: RoutineMoment) -> RoutineEvent {
            RoutineEvent(id: "1", kind: kind, moment: moment, at: Date())
        }
        XCTAssertTrue(events.wait(for: event("low_power_mode", .ended)))
        XCTAssertFalse(events.wait(for: event("low_power_mode", .began)))
        XCTAssertFalse(events.wait(for: event("battery_low", .ended)))
    }
}
