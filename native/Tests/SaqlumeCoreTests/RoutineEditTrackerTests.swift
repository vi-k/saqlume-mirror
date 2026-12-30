import Foundation
import XCTest
@testable import SaqlumeCore

/// A session's edit of a periodic task on the tracker's desk (task 334,
/// step 2 of the plan): it waits for the owner, a newer one replaces it,
/// the owner's press or their words end it, a close or a delete takes it
/// away.
final class RoutineEditTrackerTests: XCTestCase {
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
    private let settings = RoutineSettings(rule: "every 30m", runner: .command, command: "tool/mail.sh", limit: 600)
    private let file = "routines/mail/routine.md"
    private let mail = RoutineKey.of("mail")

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

    private func read(_ relative: String) -> String? {
        try? String(contentsOfFile: place(relative, in: tracker), encoding: .utf8)
    }

    private var doc: TrackerDocument { TrackerFormat.parse(read(file) ?? "") }

    /// A tracker with routine `@mail`, `Почта`, run by a command, with a
    /// script when [script] is given.
    private func makeDesk(script: String? = nil) async throws -> TrackerDesk {
        let clock = self.clock
        let desk = TrackerDesk(project: project, clock: { clock.now }, zone: zone)
        _ = try await desk.apply(.create)
        _ = try await desk.apply(.addRoutine(key: "mail", title: "Почта", body: "Проверить почту.\n\nОтветить.", settings: settings))
        if let script { try script.write(toFile: tracker.parentPath + "/routines/mail/run.sh", atomically: true, encoding: .utf8) }
        await desk.rescan()
        return desk
    }

    private func proposal(
        text: String? = nil, title: String? = nil, settings: [String: String?] = [:], script: String? = nil,
        base: String? = nil
    ) -> RoutineEditProposal {
        RoutineEditProposal(
            reason: "findings go as tasks", verdict: "No defect: the text's accuracy", recommend: .accept,
            recommendReason: "fixes the first run", base: base, title: title, text: text, settings: settings,
            script: script)
    }

    private func propose(_ desk: TrackerDesk, _ proposal: RoutineEditProposal) async throws -> TrackerIndex {
        try await desk.apply(.agentProposeEdit(key: mail, by: agent, proposal: proposal))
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

    private func commits() -> Int {
        Int(String(decoding: TrackerHistory.run(["rev-list", "--count", "HEAD"], root: tracker).output, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)) ?? -1
    }

    private func base(_ desk: TrackerDesk) async throws -> String { try await desk.routineBase(mail) }

    private func edit(_ number: Int) -> RoutineEdit? {
        RoutineEdits.edits(in: doc).first { $0.number == number }
    }

    // MARK: - Proposing

    func testAnEditWaitsAndANewerOneReplacesIt() async throws {
        let desk = try await makeDesk()
        let first = try await propose(desk, proposal(text: "Проверить почту.\n\nОтветить коротко."))
        XCTAssertEqual(doc.offers, [1: .edit])
        XCTAssertEqual(first.routine(mail)?.offers.map { $0.map(\.state) }, [.edit], "the scan gives the edits")
        let written = try XCTUnwrap(edit(1))
        XCTAssertEqual(written.by, "app")
        XCTAssertEqual(written.session, "claude A")
        XCTAssertEqual(written.text?.now, "Проверить почту.\n\nОтветить коротко.")
        let now = try await base(desk)
        XCTAssertEqual(written.base, now)

        _ = try await propose(desk, proposal(settings: ["limit": "20m"]))
        XCTAssertEqual(doc.offers, [1: .replaced, 2: .edit])
        XCTAssertEqual(edit(2)?.settings, ["limit": RoutineEditChange(was: "10m", now: "20m")])
        let ends = doc.entries.compactMap(RoutineEdits.end(in:))
        XCTAssertEqual(ends, [RoutineEditOutcome(edit: 1, end: .replaced(by: 2))])
        XCTAssertEqual(doc.title, "Почта", "nothing applied")
        XCTAssertEqual(doc.routineLimit, 600)
    }

    func testAnEditOverAnOlderTextIsRefused() async throws {
        // Review bar, Д8: the session read the task before the owner's edit.
        let desk = try await makeDesk()
        let read = try await base(desk)
        _ = try await desk.apply(.routineFeed(key: mail, change: .edit(number: TrackerDesk.routineFeedNumber, title: nil, body: "Проверить почту и чат.")))
        let stale = await refusal { _ = try await self.propose(desk, self.proposal(text: "Другое.", base: read)) }
        XCTAssertEqual(stale, .routineEditStale(mail, nil))
        XCTAssertEqual(doc.offers, [:])
        _ = try await propose(desk, proposal(text: "Другое.", base: try await base(desk)))
        XCTAssertEqual(doc.offers, [1: .edit])
    }

    func testAnEditOfNothingAndBadSettingsAreRefused() async throws {
        let desk = try await makeDesk()
        let empty = await refusal {
            _ = try await self.propose(
                desk, self.proposal(text: "Проверить почту.\n\nОтветить.\n", title: "Почта", settings: ["limit": "10m"]))
        }
        XCTAssertEqual(empty, .routineEditEmpty(mail))
        let often = await refusal { _ = try await self.propose(desk, self.proposal(settings: ["rule": "every 1m"])) }
        XCTAssertEqual(often?.routeFailureCode, "routine_rule_too_often")
        let noDay = await refusal {
            _ = try await self.propose(desk, self.proposal(settings: ["rule": "at 09:00 monthly 0"]))
        }
        XCTAssertEqual(noDay?.routeFailureCode, "routine_rule_bad_month_day")
        XCTAssertEqual(
            noDay?.routeFailureMessage,
            "The day of the month is one whole number from 1 to 31, as in at 09:00 monthly 15. In a month without "
                + "that day it runs on the month's last one; two days of a month are two routines.")
        let unknown = await refusal { _ = try await self.propose(desk, self.proposal(settings: ["colour": "red"])) }
        XCTAssertEqual(unknown, .badRoutine("routine_bad_value"))
        let agentScript = await refusal {
            _ = try await self.propose(desk, self.proposal(settings: ["runner": "agent", "agent": "claude"], script: "x"))
        }
        XCTAssertEqual(agentScript, .badRoutine("routine_script_needs_command"))
        XCTAssertEqual(doc.offers, [:])
    }

    func testOnlyARoutineTaskTakesAnEditAndItTakesNoOffer() async throws {
        let desk = try await makeDesk()
        _ = try await desk.apply(.addTask(epic: nil, title: "Task", body: nil, after: nil))
        let none = await refusal {
            _ = try await desk.apply(.agentProposeEdit(key: .of("bank"), by: self.agent, proposal: self.proposal(title: "x")))
        }
        XCTAssertEqual(none, .notRoutine(.of("bank")))
        let offer = await refusal {
            _ = try await desk.apply(.routineFeed(
                key: self.mail,
                change: .agentOffer(number: TrackerDesk.routineFeedNumber, by: self.agent, title: "t", text: "x", verdict: "v")))
        }
        XCTAssertEqual(offer, .routineOwnerOnly(mail))
    }

    // MARK: - The owner's press

    func testAnAcceptedEditChangesTheTaskInOneCommit() async throws {
        let desk = try await makeDesk()
        _ = try await desk.apply(.routine(key: mail, change: .arm(now.addingTimeInterval(600))))
        _ = try await propose(
            desk,
            proposal(text: "Проверить почту.\n\nОтветить коротко.", title: "Почта и чат", settings: ["limit": "20m"]))
        let commits = commits()
        let written = try XCTUnwrap(edit(1))
        _ = try await desk.apply(.decideEdit(key: mail, edit: 1, decision: .accept, base: written.base))
        XCTAssertEqual(doc.title, "Почта и чат")
        XCTAssertEqual(TrackerTextDiff.lines(of: doc.body), ["Проверить почту.", "", "Ответить коротко."])
        XCTAssertEqual(doc.routineLimit, 1200)
        XCTAssertNotNil(doc.routineNext, "the same rule keeps the next run")
        XCTAssertEqual(doc.offers, [1: .accepted])
        XCTAssertEqual(doc.entries.compactMap(RoutineEdits.end(in:)).last, RoutineEditOutcome(edit: 1, end: .owner(.accept)))
        XCTAssertEqual(self.commits(), commits + 1)

        let again = await refusal {
            _ = try await desk.apply(.decideEdit(key: mail, edit: 1, decision: .reject, base: written.base))
        }
        XCTAssertEqual(again, .routineEditDecided(mail, 1))
    }

    /// An edit sets the condition (task 152) and takes it away; one the
    /// helper does not know is refused.
    func testAnEditSetsTheConditionAndTakesItAway() async throws {
        let desk = try await makeDesk()
        let bad = await refusal { _ = try await self.propose(desk, self.proposal(settings: ["when": "later"])) }
        XCTAssertEqual(bad, .badRoutine("routine_bad_value"))

        _ = try await propose(desk, proposal(settings: ["when": "away"]))
        let first = try XCTUnwrap(edit(1))
        XCTAssertEqual(first.settings["when"], RoutineEditChange(was: nil, now: "away"))
        _ = try await desk.apply(.decideEdit(key: mail, edit: 1, decision: .accept, base: first.base))
        XCTAssertEqual(doc.routineWhen, .away)

        _ = try await propose(desk, proposal(settings: ["when": nil]))
        let second = try XCTUnwrap(edit(2))
        _ = try await desk.apply(.decideEdit(key: mail, edit: 2, decision: .accept, base: second.base))
        XCTAssertNil(doc.routineWhen)
    }

    /// An edit sets what the run does once the owner is back, and takes it
    /// away.
    func testAnEditSetsTheWayOfAReturnAndTakesItAway() async throws {
        let desk = try await makeDesk()
        let bad = await refusal { _ = try await self.propose(desk, self.proposal(settings: ["on_return": "stop"])) }
        XCTAssertEqual(bad, .badRoutine("routine_bad_value"))

        _ = try await propose(desk, proposal(settings: ["on_return": "pause"]))
        let first = try XCTUnwrap(edit(1))
        _ = try await desk.apply(.decideEdit(key: mail, edit: 1, decision: .accept, base: first.base))
        XCTAssertEqual(doc.routineOnReturn, .pause)

        _ = try await propose(desk, proposal(settings: ["on_return": nil]))
        let second = try XCTUnwrap(edit(2))
        _ = try await desk.apply(.decideEdit(key: mail, edit: 2, decision: .accept, base: second.base))
        XCTAssertNil(doc.routineOnReturn)
    }

    func testANewRuleCountsTheNextRunAgain() async throws {
        let desk = try await makeDesk()
        _ = try await desk.apply(.routine(key: mail, change: .arm(now.addingTimeInterval(600))))
        _ = try await propose(desk, proposal(settings: ["rule": "every 1h"]))
        _ = try await desk.apply(.decideEdit(key: mail, edit: 1, decision: .accept, base: try XCTUnwrap(edit(1)).base))
        XCTAssertEqual(doc.routineRule, .every(seconds: 3600))
        XCTAssertEqual(doc.routineNext, now.addingTimeInterval(3600))
    }

    func testAnEditOfTheScriptIsAcceptedOnlyByAllowOfThatScript() async throws {
        let desk = try await makeDesk(script: "echo old\n")
        _ = try await propose(desk, proposal(script: "echo new\n"))
        let written = try XCTUnwrap(edit(1))
        XCTAssertEqual(written.script, "edit-1.sh")
        XCTAssertEqual(read("routines/mail/edit-1.sh"), "echo new\n")
        XCTAssertEqual(read("routines/mail/run.sh"), "echo old\n", "nothing runs it before the owner's Allow")

        let none = await refusal {
            _ = try await desk.apply(.decideEdit(key: mail, edit: 1, decision: .accept, base: written.base))
        }
        XCTAssertEqual(none, .routineEditNeedsAllow(mail, 1))
        let old = RoutineSettings.scriptPrint(Data("echo old\n".utf8))
        let wrong = await refusal {
            _ = try await desk.apply(
                .decideEdit(key: mail, edit: 1, decision: .accept, base: written.base, scriptPrint: old))
        }
        XCTAssertEqual(wrong, .routineEditNeedsAllow(mail, 1), "the print of the script it replaces is no Allow")
        let shown = RoutineSettings.scriptPrint(Data("echo new\n".utf8))
        let after = await desk.scriptPrint(after: written, folder: "routines/mail", doc: doc)
        XCTAssertEqual(after, shown)
        _ = try await desk.apply(
            .decideEdit(key: mail, edit: 1, decision: .accept, base: written.base, scriptPrint: shown))
        XCTAssertEqual(read("routines/mail/run.sh"), "echo new\n")
        XCTAssertEqual(doc.offers, [1: .accepted])
    }

    func testAnEditOfTheCommandWithTheScriptKeptAllowsThatScript() async throws {
        let desk = try await makeDesk(script: "echo old\n")
        _ = try await propose(desk, proposal(settings: ["command": "sh run.sh --quiet"]))
        let written = try XCTUnwrap(edit(1))
        XCTAssertTrue(written.touchesCommand)
        let kept = RoutineSettings.scriptPrint(Data("echo old\n".utf8))
        _ = try await desk.apply(
            .decideEdit(key: mail, edit: 1, decision: .accept, base: written.base, scriptPrint: kept))
        XCTAssertEqual(doc.routineCommand, "sh run.sh --quiet")
    }

    func testAnEditOfATaskChangedSinceIsOnlyRejected() async throws {
        let desk = try await makeDesk()
        _ = try await propose(desk, proposal(title: "Почта и чат"))
        let written = try XCTUnwrap(edit(1))
        _ = try await desk.apply(
            .routine(key: mail, change: .settings(RoutineSettings(
                rule: "every 30m", runner: .command, command: "tool/mail.sh", limit: 900))))
        let stale = await refusal {
            _ = try await desk.apply(.decideEdit(key: mail, edit: 1, decision: .accept, base: written.base))
        }
        XCTAssertEqual(stale, .routineEditStale(mail, 1))
        // A script changed past the window is a change too.
        try "echo x\n".write(toFile: tracker.parentPath + "/routines/mail/run.sh", atomically: true, encoding: .utf8)
        let changed = try await base(desk)
        XCTAssertNotEqual(changed, written.base)

        _ = try await desk.apply(.decideEdit(key: mail, edit: 1, decision: .reject, base: written.base))
        XCTAssertEqual(doc.offers, [1: .rejected])
        XCTAssertEqual(doc.title, "Почта")
        XCTAssertEqual(doc.entries.compactMap(RoutineEdits.end(in:)).last, RoutineEditOutcome(edit: 1, end: .owner(.reject)))
    }

    func testAPressOnAnotherEditsBaseIsRefused() async throws {
        let desk = try await makeDesk()
        _ = try await propose(desk, proposal(title: "Почта и чат"))
        let shown = await refusal {
            _ = try await desk.apply(.decideEdit(key: mail, edit: 1, decision: .accept, base: "0000000000000000"))
        }
        XCTAssertEqual(shown, .routineEditStale(mail, 1))
        let unknown = await refusal {
            _ = try await desk.apply(.decideEdit(key: mail, edit: 7, decision: .reject, base: "0000000000000000"))
        }
        XCTAssertEqual(unknown, .routineEditGone(mail, 7))
    }

    // MARK: - A close and a delete

    func testClosingTheTaskLapsesTheEditWaiting() async throws {
        let desk = try await makeDesk()
        _ = try await propose(desk, proposal(title: "Почта и чат"))
        let index = try await desk.apply(.routine(key: mail, change: .close(.dropped)))
        let row = try XCTUnwrap(index.routineArchive?.row(mail))
        let data = try XCTUnwrap(TrackerHistory.show(tracker, revision: row.commit, path: row.folder + "/routine.md"))
        let archived = TrackerFormat.parse(String(decoding: data, as: UTF8.self))
        XCTAssertEqual(archived.offers, [1: .lapsed])
        XCTAssertEqual(archived.entries.compactMap(RoutineEdits.end(in:)), [RoutineEditOutcome(edit: 1, end: .lapsed)])
    }

    func testADeletedEditIsTheOwnersRejection() async throws {
        let desk = try await makeDesk()
        _ = try await propose(desk, proposal(title: "Почта и чат"))
        let at = try XCTUnwrap(doc.entries.firstIndex { RoutineEdits.edit(in: $0) != nil })
        _ = try await desk.apply(.routineFeed(key: mail, change: .deleteEntry(number: TrackerDesk.routineFeedNumber, entry: at, at: doc.entries[at].at, author: "note")))
        XCTAssertEqual(doc.offers, [1: .rejected])
        XCTAssertEqual(doc.entries.compactMap(RoutineEdits.end(in:)), [RoutineEditOutcome(edit: 1, end: .owner(.reject))])
    }

    // MARK: - The owner's words

    func testASessionDecidesOnTheOwnersWordsSaidAfterTheEdit() async throws {
        let desk = try await makeDesk()
        _ = try await desk.apply(.routineFeed(key: mail, change: .comment(number: TrackerDesk.routineFeedNumber, text: "принимаю", images: [])))
        now = now.addingTimeInterval(5)
        _ = try await propose(desk, proposal(title: "Почта и чат"))
        // Said before the edit: no word on it (review bar, Д9).
        let before = await refusal {
            _ = try await desk.apply(
                .agentSetEdit(key: mail, by: self.agent, edit: 1, decision: .accept, quote: "принимаю"))
        }
        XCTAssertEqual(before, .editWord(mail, 1))
        let typedBefore = await refusal {
            _ = try await desk.apply(
                .agentSetEdit(
                    key: mail, by: self.agent, edit: 1, decision: .accept, quote: "бери правку",
                    heard: [TrackerHeardWords(words: "бери правку", at: self.now.addingTimeInterval(-60))]))
        }
        XCTAssertEqual(typedBefore, .editWord(mail, 1))
        now = now.addingTimeInterval(5)
        _ = try await desk.apply(
            .agentSetEdit(
                key: mail, by: agent, edit: 1, decision: .accept, quote: "бери правку",
                heard: [TrackerHeardWords(words: "да, бери правку", at: now)]))
        XCTAssertEqual(doc.title, "Почта и чат")
        XCTAssertEqual(doc.offers, [1: .accepted])
        XCTAssertEqual(
            doc.entries.compactMap(RoutineEdits.end(in:)).last,
            RoutineEditOutcome(edit: 1, end: .onWord(by: "app", .accept, quote: "да, бери правку")))
    }

    /// The periodic task's feed takes no question: the session asks of the
    /// edit in a task it holds, and the owner's press there after the edit
    /// is their word on it (task 412, round 1).
    func testAnAnswerInATaskOfTheSessionsIsTheOwnersWordOnTheEdit() async throws {
        let desk = try await makeDesk()
        _ = try await desk.apply(.addTask(epic: nil, title: "Разбор", body: nil, after: nil))
        _ = try await desk.apply(.agentStatus(number: 1, by: agent, status: .working, slug: nil, expecting: nil))
        func ask() async throws {
            _ = try await desk.apply(
                .agentAsk(
                    number: 1, by: agent,
                    question: TrackerQuestion(
                        number: 0, title: "Правка почты", text: "", by: "", options: ["Принять", "Отклонить"]),
                    optional: false))
        }
        try await ask()
        _ = try await desk.apply(.answerQuestion(number: 1, offer: 1, answer: .option(1)))
        now = now.addingTimeInterval(5)
        _ = try await propose(desk, proposal(title: "Почта и чат"))
        // Answered before the edit: no word on it (review bar, Д9).
        let before = await refusal {
            _ = try await desk.apply(
                .agentSetEdit(key: mail, by: self.agent, edit: 1, decision: .accept, quote: "Правка почты — Принять"))
        }
        XCTAssertEqual(before, .editWord(mail, 1))
        now = now.addingTimeInterval(5)
        try await ask()
        _ = try await desk.apply(.answerQuestion(number: 1, offer: 2, answer: .option(1)))
        _ = try await desk.apply(
            .agentSetEdit(key: mail, by: agent, edit: 1, decision: .accept, quote: "Правка почты — Принять"))
        XCTAssertEqual(doc.title, "Почта и чат")
        XCTAssertEqual(
            doc.entries.compactMap(RoutineEdits.end(in:)).last,
            RoutineEditOutcome(edit: 1, end: .onWord(by: "app", .accept, quote: "Правка почты — Принять")))
    }

    func testTheOwnersWordsAcceptNoEditOfTheCommand() async throws {
        let desk = try await makeDesk()
        _ = try await propose(desk, proposal(settings: ["command": "tool/other.sh"]))
        now = now.addingTimeInterval(5)
        _ = try await desk.apply(.routineFeed(key: mail, change: .comment(number: TrackerDesk.routineFeedNumber, text: "принимаю", images: [])))
        let press = await refusal {
            _ = try await desk.apply(
                .agentSetEdit(key: mail, by: self.agent, edit: 1, decision: .accept, quote: "принимаю"))
        }
        XCTAssertEqual(press, .routineEditNeedsPress(mail, 1))
        _ = try await desk.apply(.routineFeed(key: mail, change: .comment(number: TrackerDesk.routineFeedNumber, text: "нет, отклоняю", images: [])))
        _ = try await desk.apply(
            .agentSetEdit(key: mail, by: agent, edit: 1, decision: .reject, quote: "нет, отклоняю"))
        XCTAssertEqual(doc.offers, [1: .rejected])
        XCTAssertEqual(doc.routineCommand, "tool/mail.sh")
    }
}
