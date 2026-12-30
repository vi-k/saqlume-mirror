import Foundation
import XCTest
@testable import SaqlumeCore

/// A routine of one run on the tracker's desk (task 393, steps 3 to 5 of
/// `docs/records/2026-12-16-routines-plan.md`): a moment in the past is
/// refused only when the rule changes, nothing found closes it as the
/// owner's Close does, a new moment is a change of its own, and the archive
/// gives it back as it ran.
final class RoutineOnceTrackerTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.saqlume/tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var moment = ISO8601DateFormatter().date(from: "2026-12-13T10:00:00Z")!
        var now: Date {
            get { lock.withLock { moment } }
            set { lock.withLock { moment = newValue } }
        }
    }

    private let clock = Clock()
    private var now: Date {
        get { clock.now }
        set { clock.now = newValue }
    }
    private let agent = TrackerAgent(holder: "claude A", author: "session app")
    /// 2026-12-13T12:00:00Z: two hours after the clock's start.
    private let ahead = "once 2026-12-13 12:00"
    private var moment: Date { ISO8601DateFormatter().date(from: "2026-12-13T12:00:00Z")! }
    private let file = "routines/mail/routine.md"
    private let mail = RoutineKey.of("mail")

    override func setUpWithError() throws {
        try super.setUpWithError()
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        project = testTemporaryRoot + "/po-" + String(UUID().uuidString.prefix(8).lowercased())
        try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? fm.removeItem(atPath: project)
        super.tearDown()
    }

    private func read(_ relative: String) -> String? {
        try? String(contentsOfFile: place(relative, in: tracker), encoding: .utf8)
    }

    private var doc: TrackerDocument { TrackerFormat.parse(read(file) ?? "") }

    private func settings(_ rule: String, command: String = "tool/mail.sh", limit: Int = 600) -> RoutineSettings {
        RoutineSettings(rule: rule, zone: "UTC", runner: .command, command: command, limit: limit)
    }

    /// A tracker with routine `@mail`, `Почта`, of [rule].
    private func makeDesk(_ rule: String? = nil) async throws -> TrackerDesk {
        let clock = self.clock
        let desk = TrackerDesk(project: project, clock: { clock.now }, zone: zone)
        _ = try await desk.apply(.create)
        _ = try await desk.apply(
            .addRoutine(key: "mail", title: "Почта", body: "Проверить почту.", settings: settings(rule ?? ahead)))
        return desk
    }

    private func change(_ desk: TrackerDesk, _ change: RoutineChange) async throws -> TrackerIndex {
        try await desk.apply(.routine(key: mail, change: change))
    }

    private func refusal(_ body: () async throws -> Void) async -> TrackerRefusal? {
        do {
            try await body()
            return nil
        } catch let refusal as TrackerRefusal {
            return refusal
        } catch {
            XCTFail("\(error)")
            return nil
        }
    }

    private func run(_ phase: RoutinePhase = .command, by: RoutineTrigger = .schedule) -> RoutineRunState {
        RoutineRunState(id: "mail-1", by: by, due: moment, started: moment, phase: phase, phaseStarted: moment)
    }

    /// The desk at the moment, with run mail-1 begun in [phase].
    private func running(_ desk: TrackerDesk, _ phase: RoutinePhase = .command) async throws {
        now = moment.addingTimeInterval(10)
        _ = try await change(desk, .begin(RoutineBegin(run: run(phase), runs: 1, missed: nil), process: nil))
    }

    /// Run mail-1 ends with [outcome], as the book decides it.
    private func finish(_ desk: TrackerDesk, _ outcome: RoutineOutcome) async throws -> TrackerIndex {
        now = moment.addingTimeInterval(60)
        let task = try XCTUnwrap(RoutineTask(doc, key: mail))
        let end = RoutineEnd(outcome: outcome, report: "отчёт", at: now)
        let finish = try XCTUnwrap(RoutineBook.finish(task, end, zone: zone))
        return try await change(desk, .finish(run: "mail-1", finish, state: nil, note: nil))
    }

    // MARK: - A moment in the past

    func testANewRoutineTakesItsMomentAsItsNextAndRefusesOnePassed() async throws {
        let desk = try await makeDesk()
        XCTAssertEqual(doc.routineRule?.text, ahead)
        XCTAssertEqual(doc.value("zone"), "UTC")
        XCTAssertEqual(doc.routineNext, moment)
        let refused = await refusal {
            _ = try await desk.apply(.addRoutine(key: "pp", title: "P", body: nil, settings: settings("once 2026-12-13 10:00")))
        }
        XCTAssertEqual(refused, .badRoutine("routine_rule_past"))
    }

    func testSettingsThatKeepAPassedRuleStillSave() async throws {
        let desk = try await makeDesk()
        try await running(desk)
        _ = try await finish(desk, .found)
        XCTAssertEqual(doc.routineStatus, .stopped)
        now = moment.addingTimeInterval(3600)
        // The owner's Allow of a new command, and a new limit: the rule
        // stays, long past.
        _ = try await change(desk, .settings(settings(ahead, command: "tool/mail2.sh", limit: 900)))
        XCTAssertEqual(doc.routineCommand, "tool/mail2.sh")
        XCTAssertEqual(doc.routineLimit, 900)
        XCTAssertEqual(doc.routineStatus, .stopped)
        // A new rule in the past is refused.
        let refused = await refusal { _ = try await change(desk, .settings(settings("once 2026-12-13 11:00"))) }
        XCTAssertEqual(refused, .badRoutine("routine_rule_past"))
    }

    func testANewMomentInSettingsOpensAStoppedOneAgain() async throws {
        let desk = try await makeDesk("every 30m")
        _ = try await change(desk, .nextOnce(now.addingTimeInterval(600), reason: "позже"))
        XCTAssertNotNil(doc.routineNextReason)
        _ = try await change(desk, .settings(settings(ahead)))
        XCTAssertEqual(doc.routineNext, moment, "the moment, not the shift set for the rule before")
        XCTAssertNil(doc.routineNextReason)
        try await running(desk)
        _ = try await finish(desk, .failed)
        XCTAssertEqual(doc.routineStatus, .stopped)
        _ = try await change(desk, .settings(settings("once 2026-12-14 09:00")))
        XCTAssertEqual(doc.routineStatus, .open)
        XCTAssertEqual(doc.routineNext, ISO8601DateFormatter().date(from: "2026-12-14T09:00:00Z"))
    }

    func testANewRuleUnderARunGoingIsRefused() async throws {
        let desk = try await makeDesk()
        try await running(desk)
        let refused = await refusal { _ = try await change(desk, .settings(settings("once 2026-12-14 09:00"))) }
        XCTAssertEqual(refused, .routineRunning(mail))
        let kept = await refusal { _ = try await change(desk, .settings(settings(ahead, limit: 900))) }
        XCTAssertNil(kept, "the same rule saves under a run")
    }

    func testANewRuleTakesARunWaitingForTheOwnersAbsence() async throws {
        let desk = try await makeDesk()
        try await running(desk, .away)
        _ = try await change(desk, .settings(settings("once 2026-12-14 09:00")))
        XCTAssertNil(doc.routineRun)
        XCTAssertEqual(doc.routineNext, ISO8601DateFormatter().date(from: "2026-12-14T09:00:00Z"))
    }

    func testASessionsEditOfAPassedMomentIsRefused() async throws {
        let desk = try await makeDesk()
        let proposal = RoutineEditProposal(
            reason: "раньше", verdict: "v", recommend: .accept, recommendReason: "r", base: nil, title: nil,
            text: nil, settings: ["rule": "once 2026-12-13 09:00"], script: nil)
        let refused = await refusal { _ = try await desk.apply(.agentProposeEdit(key: mail, by: agent, proposal: proposal)) }
        XCTAssertEqual(refused, .badRoutine("routine_rule_past"))
        // Taken while ahead, passed while it waited: its acceptance is refused.
        var later = proposal
        later.settings = ["rule": "once 2026-12-13 11:00"]
        _ = try await desk.apply(.agentProposeEdit(key: mail, by: agent, proposal: later))
        now = moment
        let base = try await desk.routineBase(mail)
        let accepted = await refusal {
            _ = try await desk.apply(.decideEdit(key: mail, edit: 1, decision: .accept, base: base))
        }
        XCTAssertEqual(accepted, .badRoutine("routine_rule_past"))
    }

    // MARK: - The run's end

    func testNothingFoundClosesItIntoTheArchiveAsTheOwnersCloseDoes() async throws {
        let desk = try await makeDesk()
        let proposal = RoutineEditProposal(
            reason: "лимит", verdict: "v", recommend: .accept, recommendReason: "r", base: nil, title: "Почта и чат",
            text: nil, settings: [:], script: nil)
        _ = try await desk.apply(.agentProposeEdit(key: mail, by: agent, proposal: proposal))
        try await running(desk)
        let index = try await finish(desk, .nothing)
        XCTAssertNil(index.routine(mail))
        let row = try XCTUnwrap(index.routineArchive?.row(mail))
        XCTAssertEqual(row.status, .done)
        XCTAssertTrue(row.once)
        XCTAssertTrue(read("routines/archive.jsonl")?.contains("\"once\":true") == true)
        let data = try XCTUnwrap(TrackerHistory.show(tracker, revision: row.commit, path: row.folder + "/routine.md"))
        let archived = TrackerFormat.parse(String(decoding: data, as: UTF8.self))
        XCTAssertEqual(archived.routineStatus, .done)
        XCTAssertNotNil(archived.value("closed"))
        XCTAssertNil(archived.routineNext)
        XCTAssertEqual(archived.offers, [1: .lapsed], "the edit waiting goes with it")
        XCTAssertEqual(
            archived.entries.compactMap(RoutineEdits.end(in:)), [RoutineEditOutcome(edit: 1, end: .lapsed)])
    }

    func testAnythingElseLeavesItStoppedInTheList() async throws {
        let desk = try await makeDesk()
        try await running(desk)
        let index = try await finish(desk, .found)
        XCTAssertNotNil(index.routine(mail))
        XCTAssertNil(index.routineArchive?.row(mail))
        XCTAssertEqual(doc.routineStatus, .stopped)
        XCTAssertNil(doc.routineNext)
        XCTAssertNil(doc.routineRun)
    }

    func testAPausePressedDuringTheRunGivesWayToItsOutcome() async throws {
        let desk = try await makeDesk()
        try await running(desk)
        _ = try await change(desk, .pause)
        let index = try await finish(desk, .nothing)
        XCTAssertNil(index.routine(mail))
        XCTAssertEqual(index.routineArchive?.row(mail)?.status, .done)
    }

    // MARK: - The owner's buttons

    func testItsMomentIsItsRuleNotAShift() async throws {
        let desk = try await makeDesk()
        let refused = await refusal { _ = try await change(desk, .nextOnce(moment.addingTimeInterval(600), reason: nil)) }
        XCTAssertEqual(refused, .badRoutine("routine_once_is_rule"))
    }

    func testAStoppedOneGoesOnOnlyAtANewMoment() async throws {
        let desk = try await makeDesk()
        try await running(desk)
        _ = try await finish(desk, .found)
        let refused = await refusal { _ = try await change(desk, .resume(next: nil)) }
        XCTAssertEqual(refused, .badRoutine("routine_once_needs_time"))
        let past = await refusal { _ = try await change(desk, .onceAt(rule: "once 2026-12-13 11:00", zone: "UTC")) }
        XCTAssertEqual(past, .badRoutine("routine_rule_past"))
        let notOnce = await refusal { _ = try await change(desk, .onceAt(rule: "every 30m", zone: nil)) }
        XCTAssertEqual(notOnce, .badRoutine("routine_not_once"))
        _ = try await change(desk, .onceAt(rule: "once 2026-12-14 09:00", zone: "UTC"))
        XCTAssertEqual(doc.routineStatus, .open)
        XCTAssertEqual(doc.routineRule?.text, "once 2026-12-14 09:00")
        XCTAssertEqual(doc.routineNext, ISO8601DateFormatter().date(from: "2026-12-14T09:00:00Z"))
        XCTAssertEqual(doc.routineCommand, "tool/mail.sh")
    }

    func testANewMomentWaitsForNoRunAndOnlyForARoutineOfOneRun() async throws {
        let desk = try await makeDesk()
        try await running(desk)
        let going = await refusal { _ = try await change(desk, .onceAt(rule: "once 2026-12-14 09:00", zone: "UTC")) }
        XCTAssertEqual(going, .routineRunning(mail))
        _ = try await desk.apply(.addRoutine(key: "chat", title: "Чат", body: nil, settings: settings("every 30m")))
        let repeating = await refusal {
            _ = try await desk.apply(.routine(key: .of("chat"), change: .onceAt(rule: "once 2026-12-14 09:00", zone: "UTC")))
        }
        XCTAssertEqual(repeating, .badRoutine("routine_not_once"))
    }

    func testAPausedOneGoesOnAtItsMomentOrNow() async throws {
        let desk = try await makeDesk()
        _ = try await change(desk, .pause)
        _ = try await change(desk, .resume(next: nil))
        XCTAssertEqual(doc.routineNext, moment)
        _ = try await change(desk, .pause)
        now = moment.addingTimeInterval(3600)
        _ = try await change(desk, .resume(next: nil))
        XCTAssertEqual(doc.routineStatus, .open)
        XCTAssertEqual(doc.routineNext, now, "its pause put the run off")
    }

    // MARK: - Back from the archive

    func testOneThatRanComesBackStopped() async throws {
        let desk = try await makeDesk()
        try await running(desk)
        _ = try await finish(desk, .nothing)
        let index = try await desk.apply(.reopenRoutine(key: mail))
        let item = try XCTUnwrap(index.routine(mail))
        let back = TrackerFormat.parse(try XCTUnwrap(read(item.folder + "/routine.md")))
        XCTAssertEqual(back.routineStatus, .stopped)
        XCTAssertNil(back.routineNext)
    }

    func testOneThatNeverRanComesBackToItsMomentOrStopped() async throws {
        let desk = try await makeDesk()
        _ = try await change(desk, .close(.dropped))
        var index = try await desk.apply(.reopenRoutine(key: mail))
        var back = TrackerFormat.parse(try XCTUnwrap(read(try XCTUnwrap(index.routine(mail)).folder + "/routine.md")))
        XCTAssertEqual(back.routineStatus, .open)
        XCTAssertEqual(back.routineNext, moment)
        _ = try await change(desk, .close(.dropped))
        now = moment.addingTimeInterval(60)
        index = try await desk.apply(.reopenRoutine(key: mail))
        back = TrackerFormat.parse(try XCTUnwrap(read(try XCTUnwrap(index.routine(mail)).folder + "/routine.md")))
        XCTAssertEqual(back.routineStatus, .stopped)
        XCTAssertNil(back.routineNext)
    }

    func testARowOfARuleThatRepeatsIsNoRowOfOneRun() async throws {
        let desk = try await makeDesk("every 30m")
        let index = try await change(desk, .close(.done))
        let row = try XCTUnwrap(index.routineArchive?.row(mail))
        XCTAssertFalse(row.once)
        XCTAssertFalse(read("routines/archive.jsonl")?.contains("once") == true)
    }
}
