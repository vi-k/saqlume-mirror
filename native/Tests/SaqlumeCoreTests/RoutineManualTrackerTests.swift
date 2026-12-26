import Foundation
import XCTest
@testable import SaqlumeCore

/// A manual routine on the tracker's desk (task 522): it has no next run, no
/// pause and no condition, and a rule becoming manual opens it.
final class RoutineManualTrackerTests: XCTestCase {
    private var project = ""
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "UTC")!
    private let now = ISO8601DateFormatter().date(from: "2026-12-13T10:00:00Z")!
    private let serve = RoutineKey.of("serve")
    private let agent = TrackerAgent(holder: "claude A", author: "session app")

    override func setUpWithError() throws {
        try super.setUpWithError()
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        project = testTemporaryRoot + "/pm-" + String(UUID().uuidString.prefix(8).lowercased())
        try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? fm.removeItem(atPath: project)
        super.tearDown()
    }

    var doc: TrackerDocument {
        TrackerFormat.parse(
            (try? String(contentsOfFile: project + "/.tracker/routines/serve/routine.md", encoding: .utf8)) ?? "")
    }

    func settings(_ rule: String, when: String? = nil) -> RoutineSettings {
        RoutineSettings(rule: rule, zone: "UTC", runner: .command, command: "tool/serve.sh", when: when)
    }

    private func makeDesk(_ settings: RoutineSettings) async throws -> TrackerDesk {
        let now = self.now
        let desk = TrackerDesk(project: project, clock: { now }, zone: zone)
        _ = try await desk.apply(.create)
        _ = try await desk.apply(.addRoutine(key: "serve", title: "Сервер", body: nil, settings: settings))
        return desk
    }

    private func change(_ desk: TrackerDesk, _ change: RoutineChange) async throws {
        _ = try await desk.apply(.routine(key: serve, change: change))
    }

    private func refusal(_ body: () async throws -> Void) async -> TrackerRefusal? {
        do {
            try await body()
            return nil
        } catch {
            return error as? TrackerRefusal
        }
    }

    func testANewOneHasNoNextNoZoneAndNoCondition() async throws {
        let desk = try await makeDesk(settings("manual", when: "away"))
        XCTAssertEqual(doc.nonEmpty("rule"), "manual")
        XCTAssertEqual(doc.nonEmpty("status"), "open")
        for key in ["next", "zone", "when", "on_return"] { XCTAssertNil(doc.nonEmpty(key), key) }
        let index = await desk.listing().index
        let entry = try XCTUnwrap(index.routine(serve)?.routine)
        XCTAssertNil(entry.next)
    }

    func testItsScheduleIsNotChanged() async throws {
        let desk = try await makeDesk(settings("manual"))
        let later = now.addingTimeInterval(3600)
        let once = await refusal { try await self.change(desk, .nextOnce(later, reason: nil)) }
        XCTAssertEqual(once, .badRoutine("routine_manual"))
        let pause = await refusal { try await self.change(desk, .pause) }
        XCTAssertEqual(pause, .badRoutine("routine_manual"))
        XCTAssertEqual(doc.nonEmpty("status"), "open")
    }

    func testARuleBecomingManualOpensItAndDropsWhatAScheduleKept() async throws {
        let desk = try await makeDesk(settings("every 2h", when: "away"))
        XCTAssertEqual(doc.nonEmpty("when"), "away")
        try await change(desk, .pause)
        XCTAssertEqual(doc.nonEmpty("status"), "paused")
        // The window of a build before says no condition at all.
        try await change(desk, .settings(settings("manual")))
        XCTAssertEqual(doc.nonEmpty("status"), "open")
        for key in ["next", "next_reason", "when", "on_return"] { XCTAssertNil(doc.nonEmpty(key), key) }
        // Back to a schedule it counts from now.
        try await change(desk, .settings(settings("every 2h")))
        XCTAssertEqual(doc.nonEmpty("next"), "2026-12-13T12:00:00+00:00")
    }

    func testASessionsEditToManualNamesTheConditionItTakes() async throws {
        let desk = try await makeDesk(settings("every 2h", when: "away"))
        let proposal = RoutineEditProposal(
            reason: "только по нажатию", verdict: "верно", recommend: .accept, settings: ["rule": "manual"])
        _ = try await desk.apply(.agentProposeEdit(key: serve, by: agent, proposal: proposal))
        let views = try await desk.routineEdits(serve).edits
        let edit = try XCTUnwrap(views.first?.edit)
        XCTAssertEqual(edit.settings["rule"], RoutineEditChange(was: "every 2h", now: "manual"))
        XCTAssertEqual(edit.settings["when"], RoutineEditChange(was: "away", now: nil))
        XCTAssertFalse(edit.touchesCommand)
    }
}

/// Where a manual routine's command runs, `place` (task 522): who may name
/// it, what keeps it and what the owner's Allow covers.
extension RoutineManualTrackerTests {
    private func placed(_ place: String?, rule: String = "manual", runner: RoutineRunner = .command) -> RoutineSettings {
        RoutineSettings(
            rule: rule, zone: "UTC", runner: runner, command: runner == .agent ? nil : "tool/serve.sh",
            agent: runner == .command ? nil : "claude", place: place, setsPlace: true)
    }

    private func print(_ place: String?) -> String {
        RoutineSettings.print(runner: .command, command: "tool/serve.sh", script: nil, place: place)
    }

    func testOnlyAManualCommandNamesAPlace() {
        XCTAssertNil(placed("bottom").refusal)
        XCTAssertNil(placed("terminal").refusal)
        XCTAssertNil(placed(nil, rule: "every 2h").refusal)
        XCTAssertEqual(placed("window").refusal, "routine_bad_value")
        for settings in [
            placed("bottom", rule: "every 2h"), placed("terminal", runner: .agent),
            placed("terminal", runner: .commandThenAgent),
        ] {
            XCTAssertEqual(settings.refusal, "routine_place_needs_manual_command")
        }
    }

    func testThePrintKeepsTheAllowOfTheBackgroundAndTellsATerminalFromIt() {
        XCTAssertEqual(print(nil), "command\ntool/serve.sh", "as every build before wrote it")
        XCTAssertNotEqual(print("bottom"), print(nil))
        XCTAssertEqual(print("bottom"), print("terminal"))
        XCTAssertNotEqual(print("window"), print("terminal"))
        XCTAssertNotEqual(print("window"), print(nil))
    }

    func testAWindowOfABuildBeforeLeavesThePlaceAndTheNewOneTakesItAway() async throws {
        let desk = try await makeDesk(placed("bottom"))
        XCTAssertEqual(doc.nonEmpty("place"), "bottom")
        let older = settings("manual")
        XCTAssertFalse(older.setsPlace)
        try await change(desk, .settings(older))
        XCTAssertEqual(doc.nonEmpty("place"), "bottom")
        XCTAssertEqual(older.place(keeping: "bottom"), "bottom", "its print names the place kept")
        try await change(desk, .settings(placed(nil)))
        XCTAssertNil(doc.nonEmpty("place"))
        XCTAssertNil(placed(nil).place(keeping: "bottom"))
        // A schedule and a session take it away, said or not.
        try await change(desk, .settings(placed("terminal")))
        try await change(desk, .settings(settings("every 2h")))
        XCTAssertNil(doc.nonEmpty("place"))
        XCTAssertNil(settings("every 2h").place(keeping: "terminal"))
    }

    func testASessionsEditOfThePlaceWaitsForThePress() async throws {
        let desk = try await makeDesk(placed(nil))
        let base = RoutineEdits.base(doc, script: nil)
        let proposal = RoutineEditProposal(
            reason: "нужен ввод", verdict: "верно", recommend: .accept, settings: ["place": "terminal"])
        _ = try await desk.apply(.agentProposeEdit(key: serve, by: agent, proposal: proposal))
        let views = try await desk.routineEdits(serve).edits
        let edit = try XCTUnwrap(views.first?.edit)
        XCTAssertEqual(edit.settings, ["place": RoutineEditChange(was: nil, now: "terminal")])
        XCTAssertTrue(edit.touchesCommand)
        XCTAssertEqual(edit.base, base)
        let unread = await refusal {
            _ = try await desk.apply(.decideEdit(key: self.serve, edit: 1, decision: .accept, base: base))
        }
        XCTAssertEqual(unread, .routineEditNeedsAllow(serve, 1))
        _ = try await desk.apply(.decideEdit(key: serve, edit: 1, decision: .accept, base: base, scriptPrint: ""))
        XCTAssertEqual(doc.nonEmpty("place"), "terminal")
        XCTAssertNotEqual(RoutineEdits.base(doc, script: nil), base)
    }

    func testAnEditToAScheduleTakesThePlaceQuietlyAndNamesNoneWithIt() async throws {
        let desk = try await makeDesk(placed("terminal"))
        func propose(_ settings: [String: String?]) async throws {
            let proposal = RoutineEditProposal(
                reason: "по сроку", verdict: "верно", recommend: .accept, settings: settings)
            _ = try await desk.apply(.agentProposeEdit(key: serve, by: agent, proposal: proposal))
        }
        try await propose(["rule": "every 2h"])
        let views = try await desk.routineEdits(serve).edits
        let edit = try XCTUnwrap(views.first?.edit)
        XCTAssertEqual(edit.settings["place"], RoutineEditChange(was: "terminal", now: nil))
        let both = await refusal { try await propose(["rule": "every 2h", "place": "bottom"]) }
        XCTAssertEqual(both, .badRoutine("routine_place_needs_manual_command"))
        let unknown = await refusal { try await propose(["place": "window"]) }
        XCTAssertEqual(unknown, .badRoutine("routine_bad_value"))
    }

    /// A word a later build wrote: this one leaves it, runs the command in
    /// the background and asks for the Allow.
    func testAnUnknownPlaceIsLeftAndIsNoTerminal() async throws {
        let desk = try await makeDesk(placed("terminal"))
        let path = project + "/.tracker/routines/serve/routine.md"
        let text = try String(contentsOfFile: path, encoding: .utf8)
        try text.replacingOccurrences(of: "place: terminal", with: "place: window")
            .write(toFile: path, atomically: true, encoding: .utf8)
        XCTAssertNil(doc.routineTerminalPlace)
        XCTAssertEqual(doc.routinePrint(script: nil), print("window"))
        let proposal = RoutineEditProposal(
            reason: "дольше", verdict: "верно", recommend: .accept, settings: ["limit": "1h"])
        _ = try await desk.apply(.agentProposeEdit(key: serve, by: agent, proposal: proposal))
        let views = try await desk.routineEdits(serve).edits
        let edit = try XCTUnwrap(views.first?.edit)
        XCTAssertEqual(Array(edit.settings.keys), ["limit"])
        XCTAssertEqual(try XCTUnwrap(RoutineSettings(doc)).place(keeping: doc.routinePlace), "window")
    }
}
