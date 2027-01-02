import Foundation
import XCTest

@testable import SaqlumeCore

/// Titles sessions give tasks and epics on the desk (`set_title`, task 669):
/// when one changes at once, when it goes to the owner, and what takes a
/// proposal away.
final class TrackerTitlesTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.saqlume/tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let agent = TrackerAgent(holder: "claude A", author: "session app")
    private let other = TrackerAgent(holder: "claude B", author: "session other")
    private let workflow = TrackerWorkflowChoice.standard(.en)
    private let clock = Ticks()

    /// A clock a second later on each reading.
    private final class Ticks: @unchecked Sendable {
        private let lock = NSLock()
        private var now = ISO8601DateFormatter().date(from: "2027-01-02T05:00:00Z")!
        func next() -> Date {
            lock.withLock {
                now += 1
                return now
            }
        }
    }

    override func setUp() {
        super.setUp()
        project = testTemporaryRoot + "/tt-" + String(UUID().uuidString.prefix(8).lowercased())
        try? fm.createDirectory(atPath: project, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? fm.removeItem(atPath: project)
        super.tearDown()
    }

    // MARK: Helpers

    private func desk() async throws -> TrackerDesk {
        let clock = clock
        let desk = TrackerDesk(
            project: project, clock: { clock.next() }, zone: zone, isLive: { ["claude A", "claude B"].contains($0) })
        _ = try await desk.apply(.create)
        return desk
    }

    private func read(_ file: String) -> TrackerDocument {
        TrackerFormat.parse((try? String(contentsOfFile: place(file, in: tracker), encoding: .utf8)) ?? "")
    }

    private func rewrite(_ desk: TrackerDesk, _ file: String, _ old: String, _ new: String) async throws {
        let path = place(file, in: tracker)
        let text = try String(contentsOfFile: path, encoding: .utf8)
        XCTAssertTrue(text.contains(old), "no «\(old)» in \(file)")
        try text.replacingOccurrences(of: old, with: new).write(toFile: path, atomically: false, encoding: .utf8)
        await desk.rescan()
    }

    /// A new task «Login», its header's status replaced by [lines].
    private func task(_ desk: TrackerDesk, epic: Int? = nil, _ lines: String = "status: open\n") async throws
        -> (number: Int, file: String)
    {
        let index = try await desk.apply(.addTask(epic: epic, title: "Login", body: nil, after: nil))
        let item = try XCTUnwrap(index.items.first { $0.title == "Login" })
        let file = item.folder + "/task.md"
        try await rewrite(desk, file, "status: open\n", lines)
        return (item.number, file)
    }

    private func epic(_ desk: TrackerDesk, auto: Bool = false) async throws -> (number: Int, file: String) {
        let index = try await desk.apply(.addEpic(title: "Money", body: nil, after: nil))
        let item = try XCTUnwrap(index.items.first { $0.title == "Money" })
        let file = item.folder + "/epic.md"
        if auto { try await rewrite(desk, file, "title: Money\n", "title: Money\nmode: auto\n") }
        return (item.number, file)
    }

    private static let held = "status: working\nsession: claude A\nstage: build\nentered: requirements,design,plan,build\n"

    @discardableResult
    private func title(
        _ desk: TrackerDesk, _ number: Int, _ title: String = "Sign in", from: String = "Login", quote: String? = nil,
        heard: [String] = [], by: TrackerAgent? = nil, language: AppLanguage.Resolved = .en
    ) async throws -> Bool {
        _ = try await desk.apply(
            .agentTitle(
                number: number, by: by ?? agent,
                wish: TrackerTitleWish(
                    from: from, title: title, reason: "it is wider now", quote: quote, heard: heard, language: language),
                expecting: nil))
        return await desk.lastWrote
    }

    private func refusal(_ body: () async throws -> Void) async -> TrackerRefusal? {
        do {
            try await body()
            return nil
        } catch {
            return error as? TrackerRefusal
        }
    }

    private func notes(_ file: String) -> [String] {
        read(file).entries.filter { $0.author == "note" }.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    private func press(_ desk: TrackerDesk, _ number: Int, _ answer: TrackerOwnersAnswer, on offer: Int = 1)
        async throws
    {
        _ = try await desk.apply(.answerQuestion(number: number, offer: offer, answer: answer, workflow: workflow))
    }

    // MARK: At once, or proposed

    func testATitleGoesToTheOwnerAndTheirPressRenames() async throws {
        let desk = try await desk()
        let (number, file) = try await task(desk, Self.held)
        try await title(desk, number)
        XCTAssertEqual(read(file).title, "Login")
        XCTAssertEqual(read(file).offers, [1: .title])
        let question = try XCTUnwrap(TrackerDesk.titleProposal(in: read(file)))
        XCTAssertEqual(question.title, "Rename the task to “Sign in”?")
        XCTAssertEqual(question.options, ["Rename", "Keep"])
        XCTAssertEqual(question.text, "it is wider now")
        XCTAssertEqual(question.retitle, TrackerRetitle(from: "Login", to: "Sign in"))

        try await press(desk, number, .option(1))
        XCTAssertEqual(read(file).title, "Sign in")
        XCTAssertEqual(read(file).offers, [1: .answered])
        XCTAssertEqual(
            notes(file).suffix(2),
            [
                "question 1 answered by the owner: option 1: Rename",
                "renamed by the owner: question 1\n- Login\n+ Sign in",
            ])
        XCTAssertEqual(read(file).entries.filter { $0.text.hasPrefix("renamed ") }.count, 1)
        let folder = await desk.index().item(number)?.folder
        XCTAssertEqual(folder.map { $0 + "/task.md" }, file, "the folder keeps its name")
    }

    func testKeepLeavesTheTitleAndIsRemembered() async throws {
        let desk = try await desk()
        let (number, file) = try await task(desk, Self.held)
        try await title(desk, number)
        XCTAssertNil(TrackerDesk.declinedTitle(in: read(file)))
        try await press(desk, number, .option(2))
        XCTAssertEqual(read(file).title, "Login")
        XCTAssertEqual(TrackerDesk.declinedTitle(in: read(file)), "Sign in")
        XCTAssertTrue(TrackerDesk.titleCheck(read(file), isEpic: false, number: number, mode: .interactive).contains("«Sign in» was proposed"))
    }

    func testAutoRenamesAtOnce() async throws {
        let desk = try await desk()
        let (number, file) = try await task(desk, Self.held + "mode: auto\n")
        try await title(desk, number, "  Sign\n in ")
        XCTAssertEqual(read(file).title, "Sign in")
        XCTAssertTrue(read(file).offers.isEmpty)
        XCTAssertEqual(notes(file).last, "renamed by app: it is wider now\n- Login\n+ Sign in")
    }

    /// The task works in its epic's mode, whatever its own header says.
    func testATaskOfAnEpicGoesByTheEpicsMode() async throws {
        let desk = try await desk()
        let asking = try await epic(desk)
        let (first, firstFile) = try await task(desk, epic: asking.number, Self.held + "mode: auto\n")
        try await title(desk, first)
        XCTAssertEqual(read(firstFile).title, "Login")
        XCTAssertEqual(read(firstFile).offers, [1: .title])

        try await rewrite(desk, asking.file, "title: Money\n", "title: Money\nmode: auto\n")
        try await rewrite(desk, firstFile, "mode: auto\n", "mode: interactive\n")
        try await title(desk, first, "Sign on")
        XCTAssertEqual(read(firstFile).title, "Sign on")
        XCTAssertEqual(read(firstFile).offers, [1: .lapsed])
    }

    func testAnEpicIsRenamedToo() async throws {
        let desk = try await desk()
        let (number, file) = try await epic(desk)
        try await title(desk, number, "Платежи", from: "Money", language: .ru)
        XCTAssertEqual(TrackerDesk.titleProposal(in: read(file))?.title, "Переименовать эпик в «Платежи»?")
        XCTAssertEqual(TrackerDesk.titleProposal(in: read(file))?.options, ["Переименовать", "Оставить"])
        try await press(desk, number, .option(1))
        XCTAssertEqual(read(file).title, "Платежи")
    }

    // MARK: The owner's words

    func testTheOwnersWordsRenameAtOnce() async throws {
        let desk = try await desk()
        let (number, file) = try await task(desk, Self.held)
        try await title(desk, number, quote: "call it Sign in", heard: ["fine, call it Sign in"])
        XCTAssertEqual(read(file).title, "Sign in")
        XCTAssertEqual(
            notes(file).last, "renamed by app on the owner's word: fine, call it Sign in\n- Login\n+ Sign in")

        _ = try await desk.apply(.comment(number: number, text: "better: Entry", images: []))
        try await title(desk, number, "Entry", from: "Sign in", quote: "better: Entry")
        XCTAssertEqual(read(file).title, "Entry")
    }

    func testWordsTheOwnerDidNotSayAreRefused() async throws {
        let desk = try await desk()
        let (number, file) = try await task(desk, Self.held)
        let refused = await refusal { try await self.title(desk, number, quote: "call it Sign in", heard: ["go on"]) }
        XCTAssertEqual(refused, .titleWord(number))
        XCTAssertEqual(refused?.routeFailureCode, "tracker_owner_word")
        XCTAssertEqual(read(file).title, "Login")
        XCTAssertTrue(read(file).offers.isEmpty)
    }

    /// Words in the epic's feed count for the task they are said to, with no
    /// question asked before; another task's do not.
    func testWordsInTheEpicsFeedCountForTheTaskTheyName() async throws {
        let desk = try await desk()
        let lead = try await epic(desk)
        let (number, file) = try await task(desk, epic: lead.number, Self.held)
        _ = try await desk.apply(.comment(number: lead.number, text: "#99 call it Entry", images: []))
        let refused = await refusal { try await self.title(desk, number, "Entry", quote: "call it Entry") }
        XCTAssertEqual(refused, .titleWord(number))
        _ = try await desk.apply(.comment(number: lead.number, text: "#\(number) call it Sign in", images: []))
        try await title(desk, number, quote: "call it Sign in")
        XCTAssertEqual(read(file).title, "Sign in")
    }

    /// A session that leads the epic or holds its other tasks hears them all,
    /// and words said to one of them name no other (the review, finding 1).
    func testWordsSaidToAnotherTaskOfTheSessionAreNoWordOnThisOne() async throws {
        let desk = try await desk()
        let lead = try await epic(desk)
        try await rewrite(desk, lead.file, "title: Money\n", "title: Money\nsession: claude A\n")
        let (number, file) = try await task(desk, epic: lead.number, Self.held)
        let index = try await desk.apply(.addTask(epic: lead.number, title: "Doors", body: nil, after: nil))
        let other = try XCTUnwrap(index.items.first { $0.title == "Doors" })
        try await rewrite(desk, other.folder + "/task.md", "status: open\n", Self.held)

        _ = try await desk.apply(
            .comment(number: lead.number, text: "#\(other.number) call it Entry\n#\(number) go on", images: []))
        _ = try await desk.apply(.comment(number: other.number, text: "no, call it Gate", images: []))
        for (quote, heard) in [
            ("call it Entry", []), ("call it Gate", []), ("call it Hall", ["#\(other.number) call it Hall"]),
        ] {
            let refused = await refusal {
                try await self.title(desk, number, "Entry", quote: quote, heard: heard)
            }
            XCTAssertEqual(refused, .titleWord(number), quote)
        }
        XCTAssertEqual(read(file).title, "Login")

        _ = try await desk.apply(.comment(number: other.number, text: "and #\(number) call it Sign in", images: []))
        try await title(desk, number, quote: "call it Sign in")
        XCTAssertEqual(read(file).title, "Sign in")
        try await title(desk, number, "Entry", from: "Sign in", quote: "call it Entry", heard: ["call it Entry"])
        XCTAssertEqual(read(file).title, "Entry")
    }

    /// An answer in words closes the proposal and is the quote of the title
    /// it asks for; a press is no word of the owner's.
    func testAnAnswerInWordsIsQuoted() async throws {
        let desk = try await desk()
        let (number, file) = try await task(desk, Self.held)
        try await title(desk, number)
        try await press(desk, number, .words("better: Entry"))
        XCTAssertEqual(read(file).title, "Login")
        try await title(desk, number, "Entry", quote: "better: Entry")
        XCTAssertEqual(read(file).title, "Entry")

        try await title(desk, number, "Gate", from: "Entry")
        try await press(desk, number, .option(2), on: 2)
        let refused = await refusal { try await self.title(desk, number, "Gate", from: "Entry", quote: "Rename the task") }
        XCTAssertEqual(refused, .titleWord(number))
    }

    // MARK: What stands

    func testATitleChangedMeanwhileStands() async throws {
        let desk = try await desk()
        let (number, file) = try await task(desk, Self.held)
        try await title(desk, number)
        try await press(desk, number, .words("better: Entry"))
        _ = try await desk.apply(.edit(number: number, title: "Mine", body: nil))
        let late = await refusal { try await self.title(desk, number, "Entry", quote: "better: Entry") }
        XCTAssertEqual(late, .titleChanged(number, "Mine"))
        XCTAssertEqual(late?.routeFailureCode, "tracker_title_changed")
        XCTAssertEqual(read(file).title, "Mine")
    }

    func testTheOwnersEditTakesTheProposalAway() async throws {
        let desk = try await desk()
        let (number, file) = try await task(desk, Self.held)
        try await title(desk, number)
        _ = try await desk.apply(.edit(number: number, title: "Login", body: "New request."))
        XCTAssertEqual(read(file).offers, [1: .title], "the request alone leaves it")
        _ = try await desk.apply(.edit(number: number, title: "Mine", body: nil))
        XCTAssertEqual(read(file).offers, [1: .lapsed])
        XCTAssertEqual(notes(file).last, "question 1 lapsed: title changed")
        let gone = await refusal { try await self.press(desk, number, .option(1)) }
        XCTAssertEqual(gone, .questionEnded(number, 1))
        XCTAssertEqual(read(file).title, "Mine")
    }

    /// The header edited by hand, past the window: the press writes nothing
    /// over it.
    func testAPressOnATitleGoneLeavesTheNewOne() async throws {
        let desk = try await desk()
        let (number, file) = try await task(desk, Self.held)
        try await title(desk, number)
        try await rewrite(desk, file, "title: Login\n", "title: By hand\n")
        try await press(desk, number, .option(1))
        XCTAssertEqual(read(file).title, "By hand")
        XCTAssertEqual(read(file).offers, [1: .lapsed])
    }

    func testAnotherProposalReplacesTheOneWaiting() async throws {
        let desk = try await desk()
        let (number, file) = try await task(desk, Self.held)
        let first = try await title(desk, number)
        let again = try await title(desk, number)
        XCTAssertTrue(first)
        XCTAssertFalse(again, "the same title again writes nothing")
        try await title(desk, number, "Entry")
        XCTAssertEqual(read(file).offers, [1: .lapsed, 2: .title])
        XCTAssertTrue(notes(file).contains("question 1 lapsed: another title proposed"))
        let same = try await title(desk, number, "Login")
        XCTAssertFalse(same, "the title it has is no proposal")
        XCTAssertTrue(
            TrackerDesk.titleCheck(read(file), isEpic: false, number: number, mode: .interactive).contains("«Entry» proposed, question 2"))
    }

    // MARK: Who may

    func testAnotherLiveSessionsTaskIsLeftToIt() async throws {
        let desk = try await desk()
        let (number, _) = try await task(desk, Self.held)
        let taken = await refusal { try await self.title(desk, number, by: self.other) }
        XCTAssertEqual(taken, .taken(number))
    }

    func testAFreeAndADeferredTaskTakeAProposal() async throws {
        let desk = try await desk()
        for lines in ["status: open\n", "status: deferred\n"] {
            let (number, file) = try await task(desk, lines)
            try await title(desk, number, "Sign in \(number)")
            XCTAssertNil(read(file).session)
            try await press(desk, number, .option(1))
            XCTAssertEqual(read(file).title, "Sign in \(number)")
            try await title(desk, number, "Entry", from: "Sign in \(number)")
            _ = try await desk.apply(
                .agentEndQuestion(number: number, by: agent, offer: 2, end: .withdraw("it fits"), workflow: workflow))
            XCTAssertEqual(read(file).offers[2], .withdrawn)
        }
    }

    func testAClosedTaskAndAReleaseAreRefused() async throws {
        let desk = try await desk()
        let (number, _) = try await task(desk, "status: done\n")
        let closed = await refusal { try await self.title(desk, number) }
        XCTAssertEqual(closed, .noSuchItem(number), "the archive took it")
        let index = try await desk.apply(.newRelease(title: "1.0"))
        let release = try XCTUnwrap(index.items.first { $0.isRelease }).number
        let refused = await refusal { try await self.title(desk, release, from: "1.0") }
        XCTAssertEqual(refused, .noSuchItem(release))
    }

    func testSetQuestionOnlyTakesAProposalBack() async throws {
        let desk = try await desk()
        let (number, file) = try await task(desk, Self.held)
        try await title(desk, number)
        _ = try await desk.apply(.comment(number: number, text: "yes", images: []))
        let refused = await refusal {
            _ = try await desk.apply(
                .agentEndQuestion(
                    number: number, by: self.agent, offer: 1, end: .answer("Rename", quote: "yes"),
                    workflow: self.workflow))
        }
        XCTAssertEqual(refused, .titleQuestion(number, 1))
        XCTAssertEqual(read(file).offers, [1: .title])
    }

    // MARK: What it holds

    /// A proposal holds no stage, outlives an acceptance, leaves the handing
    /// over as it is, and goes when the task closes.
    func testAProposalOutlivesTheStagesAndGoesWithTheTask() async throws {
        let desk = try await desk()
        let (number, file) = try await task(
            desk, "status: working\nsession: claude A\nstage: requirements\nentered: requirements\n")
        func status(_ status: TrackerStatus) async throws {
            _ = try await desk.apply(
                .agentStatus(number: number, by: agent, status: status, slug: nil, expecting: nil, workflow: workflow))
        }
        try await title(desk, number)
        try await status(.review)
        _ = try await desk.apply(
            .acceptStage(number: number, stage: "requirements", since: read(file).waitSince ?? 0, workflow: workflow))
        _ = try await desk.apply(
            .agentStage(number: number, by: agent, stage: "design", skip: nil, workflow: workflow))
        XCTAssertEqual(read(file).stage, "design")
        XCTAssertEqual(read(file).offers, [1: .title], "the acceptance leaves it")
        try await press(desk, number, .option(1))
        XCTAssertEqual(read(file).title, "Sign in")
        XCTAssertEqual(read(file).status, .working)

        try await title(desk, number, "Entry", from: "Sign in")
        let index = try await desk.apply(.setStatus(number: number, status: .dropped, workflow: workflow))
        let row = try XCTUnwrap(index.archive?.row(number))
        let data = try XCTUnwrap(TrackerHistory.show(tracker, revision: row.commit, path: row.folder + "/task.md"))
        XCTAssertEqual(TrackerFormat.parse(String(decoding: data, as: UTF8.self)).value("offers"), "1=answered,2=lapsed")
    }

    /// The owner's press after the handing over leaves the task waiting.
    func testAPressLeavesTheHandingOver() async throws {
        let desk = try await desk()
        let (number, file) = try await task(
            desk, "status: working\nsession: claude A\nstage: requirements\nentered: requirements\n")
        _ = try await desk.apply(
            .putFile(number: number, by: agent, name: "requirements.md", source: .text("R"), fromAnotherProject: false))
        try await title(desk, number)
        _ = try await desk.apply(
            .agentStatus(
                number: number, by: agent, status: .review, slug: nil, expecting: nil, workflow: workflow,
                files: ["requirements.md"]))
        try await press(desk, number, .option(1))
        XCTAssertEqual(read(file).status, .review)
        XCTAssertEqual(read(file).gateFiles, ["requirements.md"])
        XCTAssertTrue(TrackerDesk.waitsForTheOwner(after: read(file).entries))
    }
}
