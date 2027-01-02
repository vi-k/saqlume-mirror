import Foundation
import XCTest
@testable import SaqlumeCore

/// A routine on events on the tracker's desk (task 383).
final class RoutineEventTrackerTests: XCTestCase {
    private var project = ""
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "UTC")!
    private let now = ISO8601DateFormatter().date(from: "2027-01-02T10:00:00Z")!
    private let key = RoutineKey.of("clean")
    private let onDisk = "on low_disk_space:began"

    override func setUpWithError() throws {
        try super.setUpWithError()
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        project = testTemporaryRoot + "/pe-" + String(UUID().uuidString.prefix(8).lowercased())
        try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? fm.removeItem(atPath: project)
        super.tearDown()
    }

    private var file: String { project + "/.saqlume/routines/clean/routine.md" }

    private var doc: TrackerDocument {
        TrackerFormat.parse((try? String(contentsOfFile: file, encoding: .utf8)) ?? "")
    }

    private func settings(_ rule: String, runner: RoutineRunner = .command) -> RoutineSettings {
        RoutineSettings(
            rule: rule, zone: "UTC", runner: runner, command: runner == .agent ? nil : "tool/clean.sh",
            agent: runner == .command ? nil : "claude")
    }

    private func makeDesk(_ settings: RoutineSettings) async throws -> TrackerDesk {
        let now = self.now
        let desk = TrackerDesk(project: project, clock: { now }, zone: zone)
        _ = try await desk.apply(.create)
        _ = try await desk.apply(.addRoutine(key: "clean", title: "Очистка", body: nil, settings: settings))
        return desk
    }

    private func change(_ desk: TrackerDesk, _ change: RoutineChange) async throws {
        _ = try await desk.apply(.routine(key: key, change: change))
    }

    private func refusal(_ body: () async throws -> Void) async -> TrackerRefusal? {
        do {
            try await body()
            return nil
        } catch {
            return error as? TrackerRefusal
        }
    }

    private func begin(_ phase: RoutinePhase, by: RoutineTrigger = .event) -> RoutineChange {
        .begin(
            RoutineBegin(
                run: RoutineRunState(id: "clean-1", by: by, due: now, started: now, phase: phase, phaseStarted: now),
                runs: 1, missed: nil),
            process: nil)
    }

    func testANewOneWaitsWithNoNextRun() async throws {
        _ = try await makeDesk(settings("on  low_disk_space:began,began"))
        XCTAssertEqual(doc.nonEmpty("rule"), onDisk)
        XCTAssertEqual(doc.nonEmpty("status"), "open")
        for key in ["next", "zone"] { XCTAssertNil(doc.nonEmpty(key), key) }
    }

    func testAnIntervalShorterThanTheSettingIsRefused() async throws {
        let desk = try await makeDesk(settings(onDisk))
        let refused = await refusal { try await self.change(desk, .settings(self.settings(self.onDisk + " apart 1m"))) }
        XCTAssertEqual(refused, .routineTooOften(least: 300))
    }

    /// A moment asked for with a reason outlives other changes of the rule.
    func testBecomingOneDropsTheNextRunAskedForWithAReason() async throws {
        let desk = try await makeDesk(settings("every 2h"))
        try await change(desk, .nextOnce(now.addingTimeInterval(3600), reason: "проверить"))
        XCTAssertNotNil(doc.nonEmpty("next_reason"))
        try await change(desk, .settings(settings(onDisk)))
        XCTAssertNil(doc.nonEmpty("next"))
        XCTAssertNil(doc.nonEmpty("next_reason"))
        // Asked for again, it goes with the next rule on events too, and a
        // schedule after it counts its own.
        try await change(desk, .nextOnce(now.addingTimeInterval(3600), reason: "проверить"))
        try await change(desk, .settings(settings("on battery_low:began")))
        XCTAssertNil(doc.nonEmpty("next"))
        try await change(desk, .settings(settings("every 2h")))
        XCTAssertEqual(doc.nonEmpty("next"), "2027-01-02T12:00:00+00:00")
    }

    /// A moment a run asked for goes with the events it asked about (review
    /// of task 383, finding 5).
    func testAScheduleAfterEventsCountsItsOwnNextRun() async throws {
        let desk = try await makeDesk(settings(onDisk))
        try await change(desk, .nextOnce(now.addingTimeInterval(3600), reason: "проверить"))
        XCTAssertNotNil(doc.nonEmpty("next_reason"))
        try await change(desk, .settings(settings("every 2h")))
        XCTAssertEqual(doc.nonEmpty("next"), "2027-01-02T12:00:00+00:00")
        XCTAssertNil(doc.nonEmpty("next_reason"))
        // Of a schedule changed for another it stays.
        try await change(desk, .nextOnce(now.addingTimeInterval(3600), reason: "проверить"))
        try await change(desk, .settings(settings("every 3h")))
        XCTAssertEqual(doc.nonEmpty("next"), "2027-01-02T11:00:00+00:00")
    }

    func testAPauseTakesARunThatWaitsForTheWindow() async throws {
        let desk = try await makeDesk(settings(onDisk, runner: .agent))
        try await change(desk, begin(.waiting))
        XCTAssertNotNil(doc.routineRun)
        try await change(desk, .pause)
        XCTAssertNil(doc.routineRun)
        XCTAssertEqual(doc.nonEmpty("status"), "paused")
    }

    /// Its command did its part already: the session has what it found.
    func testAPauseLeavesARunItsCommandHandedOver() async throws {
        let desk = try await makeDesk(settings(onDisk, runner: .commandThenAgent))
        try await change(desk, begin(.command))
        let waiting = RoutineBegin(
            run: RoutineRunState(
                id: "clean-1", by: .event, due: now, started: now, phase: .waiting, phaseStarted: now),
            runs: 1, missed: nil)
        try await change(desk, .handOver(waiting, RoutineCommandReport(report: "нашёл"), state: nil))
        try await change(desk, .pause)
        XCTAssertEqual(doc.routineRun?.phase, .waiting)
    }

    func testANewRuleTakesARunNotBegunAndIsRefusedUnderOneThatWorks() async throws {
        let desk = try await makeDesk(settings(onDisk, runner: .agent))
        try await change(desk, begin(.waiting))
        try await change(desk, .settings(settings("on battery_low:began", runner: .agent)))
        XCTAssertNil(doc.routineRun)
        try await change(desk, begin(.agent))
        let refused = await refusal { try await self.change(desk, .settings(self.settings("every 2h", runner: .agent))) }
        XCTAssertEqual(refused, .routineRunning(key))
    }
}
