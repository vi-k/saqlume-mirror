import Foundation
import XCTest

@testable import SaqlumeCore

/// A clock the test moves by hand.
private final class StagesTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ date: Date) { current = date }

    var now: Date { lock.withLock { current } }

    func advance(_ seconds: TimeInterval) { lock.withLock { current += seconds } }
}

/// Stages and gates on the desk, on the disk. Each case names the property
/// of `tool/tracker_model/TrackerStages.tla` it pins, or the design's rule.
/// Whether the daemon would call a holder live, changed by a case midway.
/// The one process running, for a case to change between calls.
private final class ProcessNow: @unchecked Sendable {
    private let lock = NSLock()
    private var current: ProcessIdentity
    init(_ process: ProcessIdentity) { current = process }
    var value: ProcessIdentity {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }
}

private final class LiveFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var alive = true
    var value: Bool {
        get { lock.withLock { alive } }
        set { lock.withLock { alive = newValue } }
    }
}

final class TrackerStagesTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.saqlume/tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let start = ISO8601DateFormatter().date(from: "2026-11-19T10:40:00Z")!
    private var clock = StagesTestClock(Date())

    private let a = TrackerAgent(holder: "claude A", author: "session a")
    private let b = TrackerAgent(holder: "codex B", author: "session b")

    /// A short workflow whose texts the cases can find.
    private let workflow: TrackerWorkflowChoice = {
        let text = """
            First thing.

            # Task

            ## Requirements {id: requirements, gate, optional}
            Ask.

            ## Design {id: design, gate, optional}
            Design it.

            ## Plan {id: plan, optional}
            Plan it.

            ## Build {id: build}
            Build it.

            ## Verify {id: verify}
            Check it.

            ## Acceptance {id: acceptance, gate}
            Hand it over.

            ## Returned {on: returned}
            RETURNED-TEXT

            ## Done {on: done}
            DONE-TEXT

            ## Dropped {on: dropped}
            DROPPED-TEXT

            # Epic

            ## Plan {id: plan, gate}
            Plan the epic.

            ## Work {id: work}
            Work.

            ## Summary {id: summary, gate}
            Sum up.

            ## Done {on: done}
            EPIC-DONE-TEXT
            """
        guard case let .success(parsed) = TrackerWorkflow.parse(text) else {
            fatalError("the test workflow does not parse")
        }
        return TrackerWorkflowChoice(
            workflow: parsed, origin: .project, files: [], standardIsNewer: false)
    }()

    override func setUp() {
        super.setUp()
        project = testTemporaryRoot + "/st-" + String(UUID().uuidString.prefix(8).lowercased())
        try? fm.createDirectory(atPath: project, withIntermediateDirectories: true)
        clock = StagesTestClock(start)
    }

    override func tearDown() {
        try? fm.removeItem(atPath: project)
        super.tearDown()
    }

    // MARK: Helpers

    /// `isLive` says which holders a live session holds; all by default.
    private func createdDesk(
        isLive: @escaping @Sendable (String) -> Bool = { _ in true },
        isAsleep: @escaping @Sendable (String) -> Bool = { _ in false },
        isRunning: @escaping @Sendable (ProcessIdentity) -> Bool = { _ in true },
        processUnder: @escaping @Sendable (String) -> ProcessIdentity? = { _ in nil },
        names: TrackerMentions = .bare
    ) async throws -> TrackerDesk {
        let clock = self.clock
        let make = {
            TrackerDesk(
                project: self.project, clock: { clock.now }, zone: self.zone, isLive: isLive, isAsleep: isAsleep,
                isRunning: isRunning, processUnder: processUnder, names: { names })
        }
        guard clock.now == start else {
            let desk = make()
            _ = try await desk.apply(.create)
            return desk
        }
        // A copy (`TrackerCreatedCopy`) while the clock has not moved.
        return try await TrackerCreatedCopy.desk(in: project, now: start, zone: zone, make: make)
    }

    override class func tearDown() {
        TrackerCreatedCopy.removeAll()
        super.tearDown()
    }

    private func read(_ relative: String) -> String {
        (try? String(contentsOfFile: place(relative, in: tracker), encoding: .utf8)) ?? "<missing>"
    }

    private func doc(_ relative: String) -> TrackerDocument { TrackerFormat.parse(read(relative)) }

    private func write(_ relative: String, _ text: String) {
        let path = place(relative, in: tracker)
        try? fm.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? text.write(toFile: path, atomically: false, encoding: .utf8)
    }

    /// A task or epic file with [keys] in its header, in order. A task on
    /// design has its design reviewed (task 390): the gates are the cases'
    /// point, not the review.
    private func item(_ keys: KeyValuePairs<String, String>, feed: String = "") -> String {
        let reviewed = keys.contains { $0 == ("stage", "design") }
            ? "\n## 2026-12-01 10:00:00 +05:00 · note\n"
                + TrackerFormat.reviewNote(
                    TrackerReviewResult(
                        round: 1, stage: "design", by: TrackerDesk.app, reviewer: "codex",
                        models: TrackerReviewModels(reviewer: "gpt-6.3"), bar: [], findings: [])) + "\n"
            : ""
        return "---\n" + keys.map { "\($0.key): \($0.value)\n" }.joined() + "---\nBody.\n" + reviewed + feed
    }

    /// A file of an archived item, as the commit its row names holds it.
    private func archived(_ index: TrackerIndex, _ number: Int, _ file: String) -> String {
        guard let row = index.archive?.row(number),
            let data = TrackerHistory.show(tracker, revision: row.commit, path: row.folder + "/" + file)
        else { return "<missing>" }
        return String(decoding: data, as: UTF8.self)
    }

    private func notes(_ doc: TrackerDocument) -> [String] {
        doc.entries.filter { $0.author == "note" }.map {
            $0.text.trimmingCharacters(in: .newlines)
        }
    }

    private func refusal(_ body: () async throws -> TrackerIndex) async -> TrackerRefusal? {
        do {
            _ = try await body()
            return nil
        } catch {
            return error as? TrackerRefusal
        }
    }

    private func stage(
        _ number: Int, _ key: String, by: TrackerAgent? = nil, skip: String? = nil,
        expecting: TrackerHeld? = nil
    ) -> TrackerChange {
        .agentStage(
            number: number, by: by ?? a, stage: key, skip: skip, workflow: workflow, expecting: expecting)
    }

    private func status(
        _ number: Int, _ status: TrackerStatus, by: TrackerAgent? = nil, expecting: TrackerHeld? = nil,
        quote: String? = nil
    ) -> TrackerChange {
        .agentStatus(
            number: number, by: by ?? a, status: status, slug: nil, expecting: expecting,
            workflow: workflow, quote: quote)
    }

    /// Every file of the tracker and its history's head: what a refusal
    /// must leave as it was.
    private func snapshot() -> [String: String] {
        var files: [String: String] = [:]
        let enumerator = fm.enumerator(atPath: tracker)
        while let path = enumerator?.nextObject() as? String {
            if path.hasPrefix(".git") { continue }
            var isDirectory: ObjCBool = false
            if fm.fileExists(atPath: tracker + "/" + path, isDirectory: &isDirectory),
                !isDirectory.boolValue
            {
                files[path] = read(path)
            }
        }
        files["HEAD"] = TrackerHistory.show(tracker, revision: "HEAD", path: ".last-number")
            .map { String(decoding: $0, as: UTF8.self) } ?? ""
        files["log"] = historyHead()
        return files
    }

    private func historyHead() -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: TrackerHistory.git()!)
        process.arguments =
            ["--git-dir=\(history(tracker))/.git", "--work-tree=\(history(tracker))", "--no-optional-locks"]
            + ["rev-parse", "HEAD"]
        process.currentDirectoryURL = URL(fileURLWithPath: tracker)
        process.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "" }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    /// A desk with task 1 laid by hand with [keys].
    private func taskDesk(
        _ keys: KeyValuePairs<String, String>, feed: String = "",
        isLive: @escaping @Sendable (String) -> Bool = { _ in true },
        isAsleep: @escaping @Sendable (String) -> Bool = { _ in false },
        isRunning: @escaping @Sendable (ProcessIdentity) -> Bool = { _ in true },
        processUnder: @escaping @Sendable (String) -> ProcessIdentity? = { _ in nil },
        names: TrackerMentions = .bare
    ) async throws -> TrackerDesk {
        let desk = try await createdDesk(
            isLive: isLive, isAsleep: isAsleep, isRunning: isRunning, processUnder: processUnder, names: names)
        _ = try await desk.apply(.addTask(epic: nil, title: "Задача", body: nil, after: nil))
        write("1-zadacha/task.md", item(keys, feed: feed))
        // Into the history now, so a later snapshot sees only the change.
        await desk.rescan()
        return desk
    }

    /// A desk with epic 1 and its tasks 2 and 3, all laid by hand.
    private func epicDesk(
        _ epic: KeyValuePairs<String, String>, _ two: KeyValuePairs<String, String>,
        _ three: KeyValuePairs<String, String>? = nil,
        isLive: @escaping @Sendable (String) -> Bool = { _ in true },
        names: TrackerMentions = .bare
    ) async throws -> TrackerDesk {
        let desk = try await createdDesk(isLive: isLive, names: names)
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        _ = try await desk.apply(.addTask(epic: 1, title: "a", body: nil, after: nil))
        write("1-epik/epic.md", item(epic))
        write("1-epik/2-a/task.md", item(two))
        if let three {
            _ = try await desk.apply(.addTask(epic: 1, title: "b", body: nil, after: nil))
            write("1-epik/3-b/task.md", item(three))
        }
        await desk.rescan()
        return desk
    }

    // MARK: Closing by a session

    // AgentDoneOnlyAtLast: a session closes a task with the mark on its last
    // stage only, the owner's word or not (review, finding 3). The session
    // hands the task over on a gate and the owner speaks after it, so the
    // owner's word holds and only the stage refuses.
    func testANewTaskCannotBeClosedByItsAgentOffItsLastStage() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addTask(epic: nil, title: "Задача", body: nil, after: nil))
        XCTAssertTrue(doc("1-zadacha/task.md").workflowMark)
        _ = try await desk.apply(status(1, .working))
        // Handing over a task on no stage is refused: no gate holds there.
        var refused = await refusal { try await desk.apply(self.status(1, .review)) }
        XCTAssertEqual(refused, .gate(1, ""))
        _ = try await desk.apply(stage(1, "requirements"))
        _ = try await desk.apply(status(1, .review))
        XCTAssertEqual(notes(doc("1-zadacha/task.md")).last, "ready for review by a")
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "Годится."))
        let before = snapshot()

        refused = await refusal { try await desk.apply(self.status(1, .done)) }

        XCTAssertEqual(refused, .stageNotLast(1))
        XCTAssertEqual(snapshot(), before)
    }

    // AcceptOnTheLastStage, CanClose of the model: "Accept" on the last
    // stage is the owner's word by itself (Accept sets spoke), also when
    // the owner put the task on review and no session handed it over.
    // Acceptance is one action of the owner's (ruling 24).
    func testAcceptOnTheLastStageAfterTheOwnersReviewLetsTheSessionClose() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "acceptance", "entered": "acceptance",
        ])
        var index = try await desk.apply(.setStatus(number: 1, status: .review))
        XCTAssertFalse(doc("1-zadacha/task.md").entries.contains {
            $0.text.hasPrefix("ready for review by ")
        })
        // The owner's review alone is no word: nothing says the work is good.
        let early = await refusal { try await desk.apply(self.status(1, .done)) }
        XCTAssertEqual(early, .ownerOnlyStatus(1))
        let wait = try XCTUnwrap(index.item(1)?.waitSince)

        _ = try await desk.apply(
            .acceptStage(number: 1, stage: "acceptance", since: wait, workflow: workflow))
        let told = await desk.lastEvents
        XCTAssertEqual(told.map(\.session), [a.holder])
        XCTAssertTrue(told.first?.text.contains("set_task done") == true)
        index = try await desk.apply(status(1, .done))

        XCTAssertNil(index.item(1))
        let closed = TrackerFormat.parse(archived(index, 1, "task.md"))
        XCTAssertEqual(closed.status, .done)
        XCTAssertEqual(notes(closed).suffix(2), ["stage acceptance accepted by owner", "done by a"])
    }

    // Review of the model: a new wait takes the owner's words before it
    // away, the owner's review too (coupling note 17). An Accept on the last
    // stage counts in the wait it was pressed in: back to working and on
    // review again by the owner, the session may not close on it, and a
    // fresh Accept lets it.
    func testAStaleAcceptOnTheLastStageDoesNotLetTheSessionClose() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "acceptance", "entered": "acceptance",
        ])
        var index = try await desk.apply(status(1, .review))
        var wait = try XCTUnwrap(index.item(1)?.waitSince)
        _ = try await desk.apply(
            .acceptStage(number: 1, stage: "acceptance", since: wait, workflow: workflow))
        XCTAssertEqual(doc("1-zadacha/task.md").accepted, "acceptance")
        _ = try await desk.apply(.setStatus(number: 1, status: .working))
        XCTAssertEqual(doc("1-zadacha/task.md").accepted, "acceptance")
        index = try await desk.apply(.setStatus(number: 1, status: .review))
        XCTAssertNil(doc("1-zadacha/task.md").value("accepted"))
        let before = snapshot()

        let refused = await refusal { try await desk.apply(self.status(1, .done)) }

        XCTAssertEqual(refused, .ownerOnlyStatus(1))
        XCTAssertEqual(snapshot(), before)
        wait = try XCTUnwrap(index.item(1)?.waitSince)
        _ = try await desk.apply(
            .acceptStage(number: 1, stage: "acceptance", since: wait, workflow: workflow))
        index = try await desk.apply(status(1, .done))
        XCTAssertNil(index.item(1))
        XCTAssertEqual(TrackerFormat.parse(archived(index, 1, "task.md")).status, .done)
    }

    // Ruling 25: only the desk's own note `stage <key> accepted by owner`
    // is an acceptance. A note that only ends so is not: neither the skips
    // a session writes, nor one standing after the handing over with
    // `accepted` on the last stage written into the header by hand, where a
    // match on the ending would let the session close.
    func testASkipReasonEndingLikeAnAcceptanceIsNoAcceptance() async throws {
        // In auto: in interactive no reason passes a gate (task 116).
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1", "mode": "auto",
        ])
        let forged = "no need. stage acceptance accepted by owner"
        _ = try await desk.apply(stage(1, "build", skip: forged))
        _ = try await desk.apply(stage(1, "verify"))
        _ = try await desk.apply(stage(1, "acceptance"))
        let skips = doc("1-zadacha/task.md").entries.filter { $0.text.contains(" skipped by a: ") }
        XCTAssertEqual(skips.count, 3)
        for skip in skips {
            XCTAssertTrue(skip.text.hasSuffix(" accepted by owner\n"), skip.text)
            XCTAssertNil(TrackerDesk.acceptedStage(skip), skip.text)
        }
        _ = try await desk.apply(status(1, .review))
        XCTAssertEqual(notes(doc("1-zadacha/task.md")).last, "ready for review by a")
        // After the handing over: a note ending like an acceptance, and the
        // header's acceptance of the last stage.
        var text = read("1-zadacha/task.md")
        text = text.replacingOccurrences(
            of: "stage: acceptance\n", with: "stage: acceptance\naccepted: acceptance\n")
        text = TrackerFormat.appending(
            TrackerEntry(at: skips[0].at, author: "note", text: "stage acceptance skipped by a: \(forged)\n"),
            to: text)
        write("1-zadacha/task.md", text)
        await desk.rescan()
        let after = doc("1-zadacha/task.md")
        XCTAssertEqual(after.status, .review)
        XCTAssertEqual(after.accepted, "acceptance")
        XCTAssertEqual(after.entries.last?.author, "note")
        XCTAssertTrue(after.entries.last?.text.hasSuffix(" accepted by owner\n") == true)
        let before = snapshot()

        let refused = await refusal { try await desk.apply(self.status(1, .done)) }

        XCTAssertEqual(refused, .ownerOnlyStatus(1))
        XCTAssertEqual(snapshot(), before)
        // The desk's own note is one; a session's post saying so is not.
        let note = TrackerEntry(
            at: skips[0].at, author: "note", text: "stage acceptance accepted by owner\n")
        XCTAssertEqual(TrackerDesk.acceptedStage(note), "acceptance")
        let post = TrackerEntry(at: note.at, author: "session a", text: note.text)
        XCTAssertNil(TrackerDesk.acceptedStage(post))
    }

    // An epic's status is its tasks': its session leads it, lets it go or
    // hands it over at a gate, and closes it on the owner's verdict on its
    // last stage (task 233); dropped and returned are refused badStatus,
    // done off the last stage tracker_stage_not_last, and nothing is
    // written.
    func testAnEpicsSessionCannotDropOrReturnIt() async throws {
        let desk = try await epicDesk(
            ["title": "Эпик", "session": a.holder, "workflow": "1", "stage": "plan", "entered": "plan"],
            ["title": "a", "status": "open", "workflow": "1"])
        let before = snapshot()
        for status in [TrackerStatus.dropped, .returned] {
            let refused = await refusal { try await desk.apply(self.status(1, status)) }
            XCTAssertEqual(refused, .badStatus(1), "\(status)")
        }
        let done = await refusal { try await desk.apply(self.status(1, .done)) }
        XCTAssertEqual(done?.routeFailureCode, "tracker_stage_not_last")
        XCTAssertEqual(snapshot(), before)
    }

    // AgentDoneOnlyOnOwnersWord for an old task: without the mark it closes
    // on review after the owner's word as before the stages, by its holder
    // or by its epic's lead on a word in the epic's feed.
    func testAnOldTaskWithoutTheMarkClosesAsBefore() async throws {
        let desk = try await taskDesk(["title": "z", "status": "working", "session": a.holder])
        _ = try await desk.apply(status(1, .review))
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "Задачу принимаю."))
        var index = try await desk.apply(status(1, .done))
        XCTAssertNil(index.item(1))
        XCTAssertEqual(
            notes(TrackerFormat.parse(archived(index, 1, "task.md"))).last, "done by a on the owner's word: Задачу принимаю.")
        let told = await desk.lastEvents
        XCTAssertEqual(told, [])

        // The epic's lead closes an old task of its epic on a word in the
        // epic's feed.
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        _ = try await desk.apply(.addTask(epic: 2, title: "a", body: nil, after: nil))
        write("2-epik/epic.md", item(["title": "Эпик", "session": a.holder]))
        write("2-epik/3-a/task.md", item(["title": "a", "status": "working", "session": a.holder]))
        _ = try await desk.apply(status(3, .review))
        // A second after the handing over: the epic's words of its very
        // second accept nothing (the codex review of task 170).
        clock.advance(1)
        _ = try await desk.apply(.ownerSaid(number: 2, holder: a.holder, text: "Обе годятся, задачу принимаю."))
        index = try await desk.apply(status(3, .done))
        XCTAssertNil(index.item(3))
        XCTAssertEqual(TrackerFormat.parse(archived(index, 3, "task.md")).status, .done)
    }

    // MoveTo of the model: the first set_stage writes the mark, and the task
    // lives by the stage rules from then on.
    func testTheFirstSetStageWritesTheMark() async throws {
        // In auto: in interactive no reason passes a gate (task 116).
        let desk = try await taskDesk(["title": "z", "status": "working", "session": a.holder, "mode": "auto"])
        XCTAssertFalse(doc("1-zadacha/task.md").workflowMark)

        let index = try await desk.apply(stage(1, "build", skip: "  a typo  "))

        let after = doc("1-zadacha/task.md")
        XCTAssertEqual(after.value("workflow"), "1")
        XCTAssertEqual(after.stage, "build")
        XCTAssertEqual(after.entered, ["build"])
        XCTAssertEqual(after.skipped, ["requirements", "design", "plan"])
        XCTAssertEqual(
            notes(after),
            [
                "stage requirements skipped by a: a typo", "stage design skipped by a: a typo",
                "stage plan skipped by a: a typo", "stage build by a",
            ])
        XCTAssertEqual(index.item(1)?.stage, "build")
        XCTAssertTrue(index.item(1)?.marked == true)
        // Now marked: build is no gate, so no handing over there.
        let refused = await refusal { try await desk.apply(self.status(1, .review)) }
        XCTAssertEqual(refused, .gate(1, "build"))
    }

    // MayMove of the model: the holder moves a task; an epic's live lead
    // moves one nobody else holds; a free one is taken first.
    func testSetStageNeedsTheHolderOrTheLiveLead() async throws {
        // In auto: in interactive no reason passes a gate (task 116).
        let desk = try await epicDesk(
            ["title": "Эпик", "session": a.holder, "workflow": "1", "mode": "auto"],
            ["title": "a", "status": "working", "workflow": "1"],
            ["title": "b", "status": "working", "session": b.holder, "workflow": "1"])
        // The lead moves the task nobody holds.
        _ = try await desk.apply(stage(2, "build", skip: "small"))
        XCTAssertEqual(doc("1-epik/2-a/task.md").stage, "build")
        // Another session's task is that session's.
        var refused = await refusal { try await desk.apply(self.stage(3, "build", skip: "small")) }
        XCTAssertEqual(refused, .taken(3))
        _ = try await desk.apply(stage(3, "build", by: b, skip: "small"))
        XCTAssertEqual(doc("1-epik/3-b/task.md").stage, "build")
        // A holder the daemon found gone leaves the task to the lead, not to
        // anyone else, who takes it first.
        let c = TrackerAgent(holder: "claude C", author: "session c")
        refused = await refusal {
            try await desk.apply(self.stage(3, "verify", by: c, expecting: self.b.held))
        }
        XCTAssertEqual(refused, .notHeld(3))
        _ = try await desk.apply(stage(3, "verify", expecting: b.held))
        XCTAssertEqual(doc("1-epik/3-b/task.md").stage, "verify")
        XCTAssertEqual(doc("1-epik/3-b/task.md").session, b.holder)

        // A loose task nobody holds is taken first.
        _ = try await desk.apply(.addTask(epic: nil, title: "Free", body: nil, after: nil))
        refused = await refusal { try await desk.apply(self.stage(4, "build", skip: "small")) }
        XCTAssertEqual(refused, .notHeld(4))
        _ = try await desk.apply(status(4, .working))
        _ = try await desk.apply(stage(4, "requirements"))
        XCTAssertEqual(doc("4-free/task.md").stage, "requirements")
    }

    // HandOverHeld of the model: a session hands over only a task it holds,
    // or the epic's live lead one nobody else holds, as set_stage moves it,
    // from work or review; an open or a returned task, an old one without the
    // sign too, takes take_task first (the owner's word of 2026-12-03).
    func testReviewNeedsTheHolderOrTheLiveLead() async throws {
        let desk = try await epicDesk(
            ["title": "Эпик", "session": a.holder, "workflow": "1"],
            ["title": "a", "status": "working", "workflow": "1", "stage": "acceptance", "entered": "acceptance"],
            [
                "title": "b", "status": "working", "session": b.holder, "workflow": "1",
                "stage": "acceptance", "entered": "acceptance",
            ])
        let c = TrackerAgent(holder: "claude C", author: "session c")
        // Nobody holds task 2: only the lead hands it over.
        var before = snapshot()
        var refused = await refusal { try await desk.apply(self.status(2, .review, by: c)) }
        XCTAssertEqual(refused, .notHeld(2))
        XCTAssertEqual(snapshot(), before)
        _ = try await desk.apply(status(2, .review))
        XCTAssertEqual(doc("1-epik/2-a/task.md").status, .review)
        // A holder the daemon found gone leaves the task to the lead, not to
        // anyone else; the holder stays.
        before = snapshot()
        refused = await refusal {
            try await desk.apply(self.status(3, .review, by: c, expecting: self.b.held))
        }
        XCTAssertEqual(refused, .notHeld(3))
        XCTAssertEqual(snapshot(), before)
        _ = try await desk.apply(status(3, .review, expecting: b.held))
        XCTAssertEqual(doc("1-epik/3-b/task.md").status, .review)
        XCTAssertEqual(doc("1-epik/3-b/task.md").session, b.holder)

        // A loose old task without the sign: open, then returned to its
        // holder, it is handed over only after take_task.
        _ = try await desk.apply(.addTask(epic: nil, title: "Free", body: nil, after: nil))
        write("4-free/task.md", item(["title": "Free", "status": "open"]))
        await desk.rescan()
        before = snapshot()
        refused = await refusal { try await desk.apply(self.status(4, .review)) }
        XCTAssertEqual(refused, .notHeld(4))
        XCTAssertEqual(snapshot(), before)
        _ = try await desk.apply(status(4, .working))
        _ = try await desk.apply(.setStatus(number: 4, status: .returned))
        XCTAssertEqual(doc("4-free/task.md").session, a.holder)
        before = snapshot()
        refused = await refusal { try await desk.apply(self.status(4, .review)) }
        XCTAssertEqual(refused, .notHeld(4))
        XCTAssertEqual(snapshot(), before)
        _ = try await desk.apply(status(4, .working))
        _ = try await desk.apply(status(4, .review))
        XCTAssertEqual(doc("4-free/task.md").status, .review)
    }

    // The model's SetStageBegin/SetStageEnd: the desk checks the holder the
    // call read in the same turn it writes; one let go or changed meanwhile
    // is refused with nothing written (review, findings 7 and 25).
    func testAHolderReleasedMidCallIsRefusedWithoutWriting() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
        ])
        // The owner sets it open between the call's read and its write.
        _ = try await desk.apply(.setStatus(number: 1, status: .open))
        var before = snapshot()
        var refused = await refusal {
            try await desk.apply(self.stage(1, "build", skip: "small", expecting: self.a.held))
        }
        XCTAssertEqual(refused, .notHeld(1))
        XCTAssertEqual(snapshot(), before)
        // Another session took it meanwhile.
        _ = try await desk.apply(status(1, .working, by: b))
        before = snapshot()
        refused = await refusal {
            try await desk.apply(self.stage(1, "build", skip: "small", expecting: self.a.held))
        }
        XCTAssertEqual(refused, .taken(1))
        XCTAssertEqual(snapshot(), before)
        // The epic's lead let go meanwhile: its task nobody holds is not its.
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        _ = try await desk.apply(.addTask(epic: 2, title: "a", body: nil, after: nil))
        write("2-epik/epic.md", item(["title": "Эпик", "session": a.holder, "workflow": "1"]))
        write("2-epik/3-a/task.md", item(["title": "a", "status": "working", "workflow": "1"]))
        _ = try await desk.apply(.letGo(epic: 2))
        before = snapshot()
        refused = await refusal { try await desk.apply(self.stage(3, "build", skip: "small")) }
        XCTAssertEqual(refused, .notHeld(3))
        XCTAssertEqual(snapshot(), before)
    }

    // TakeTask of the model: on review the holder changes and review stays;
    // the holder's own working on review is refused (design, "Status and
    // stage").
    func testTakeTaskOnReviewKeepsReview() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "review", "session": a.holder, "workflow": "1",
            "stage": "acceptance", "entered": "build, verify, acceptance", "wait": "4",
        ])
        // The daemon found A gone: B takes it over.
        let index = try await desk.apply(status(1, .working, by: b, expecting: a.held))
        let after = doc("1-zadacha/task.md")
        XCTAssertEqual(after.status, .review)
        XCTAssertEqual(after.session, b.holder)
        XCTAssertEqual(after.wait, 4)
        XCTAssertEqual(index.item(1)?.waitSince, 4)
        XCTAssertEqual(notes(after).last, "taken by b")
        let before = snapshot()
        let refused = await refusal { try await desk.apply(self.status(1, .working, by: self.b)) }
        XCTAssertEqual(refused, .gate(1, "acceptance"))
        XCTAssertEqual(snapshot(), before)
    }

    // GiveUp of the model: set_task open keeps the stage and entered; review
    // and accepted go.
    func testGivingUpKeepsTheStage() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "review", "session": a.holder, "workflow": "1",
            "stage": "design", "entered": "requirements, design", "skipped": "",
            "accepted": "design",
        ])
        _ = try await desk.apply(status(1, .open))
        let after = doc("1-zadacha/task.md")
        XCTAssertEqual(after.status, .open)
        XCTAssertNil(after.session)
        XCTAssertEqual(after.stage, "design")
        XCTAssertEqual(after.entered, ["requirements", "design"])
        XCTAssertNil(after.value("accepted"))
        XCTAssertEqual(notes(after).last, "released by a")
    }

    // Accept of the model, AcceptEndsTheWait: "Accept stage" counts only on
    // the gate the task waits at on review; it writes accepted and working,
    // and the holder hears it.
    func testAcceptingAStageOnlyCountsAtTheGateUnderReview() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "design", "entered": "design", "skipped": "requirements",
        ])
        // Not on review: nothing waits.
        var refused = await refusal {
            try await desk.apply(.acceptStage(number: 1, stage: "design", since: 0, workflow: self.workflow))
        }
        XCTAssertEqual(refused, .stageStale(1))
        let index = try await desk.apply(status(1, .review))
        let wait = try XCTUnwrap(index.item(1)?.waitSince)
        // Another key is not the wait.
        refused = await refusal {
            try await desk.apply(
                .acceptStage(number: 1, stage: "requirements", since: wait, workflow: self.workflow))
        }
        XCTAssertEqual(refused, .stageStale(1))
        // set_stage forward is held at the gate.
        refused = await refusal { try await desk.apply(self.stage(1, "plan")) }
        XCTAssertEqual(refused, .gate(1, "design"))

        _ = try await desk.apply(
            .acceptStage(number: 1, stage: "design", since: wait, workflow: workflow))

        let after = doc("1-zadacha/task.md")
        XCTAssertEqual(after.status, .working)
        XCTAssertEqual(after.accepted, "design")
        XCTAssertEqual(notes(after).last, "stage design accepted by owner")
        let events = await desk.lastEvents
        XCTAssertEqual(events.map(\.session), [a.holder])
        XCTAssertEqual(events.map(\.number), [1])
        XCTAssertTrue(events[0].text.contains("[event \(events[0].id)]"), events[0].text)
        _ = try await desk.apply(stage(1, "plan"))
        XCTAssertEqual(doc("1-zadacha/task.md").stage, "plan")
        XCTAssertNil(doc("1-zadacha/task.md").accepted)
    }

    // Task 65: the owner's words since the handing over pass the gate as
    // their Accept stage does, in the same write as the step, and the note
    // shows them. Task 170: the tracker reads them by their form, not the
    // session; the last entry decides. Words before the handing over and
    // words naming another task pass nothing; words that do not accept, or
    // an acceptance a later entry takes back, are refused and write nothing.
    func testTheOwnersWordsLetTheHolderPassAGate() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "design", "entered": "design", "skipped": "requirements",
        ])
        _ = try await desk.apply(.comment(number: 1, text: "design принимаю", images: []))
        let index = try await desk.apply(status(1, .review))
        let wait = try XCTUnwrap(index.item(1)?.waitSince)
        func step() async -> TrackerRefusal? {
            await refusal { try await desk.apply(self.stage(1, "build", skip: "ясно")) }
        }
        var refused = await step()
        XCTAssertEqual(refused, .gate(1, "design"), "words before the handing over")
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "#7 design принимаю"))
        refused = await step()
        XCTAssertEqual(refused, .gate(1, "design"), "words naming another task")

        _ = try await desk.apply(
            .ownerSaid(number: 1, holder: a.holder, text: "Дизайн #1 годится, план   не пиши."))
        let held = snapshot()
        refused = await step()
        XCTAssertEqual(refused, .noAccept(1, "design", phrase: "#1 design принимаю"), "words that do not accept")
        XCTAssertEqual(snapshot(), held, "a refusal writes nothing")
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "Дизайн #1 годится, design принимаю"))
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "#1 хотя подожди"))
        refused = await step()
        XCTAssertEqual(refused, .noAccept(1, "design", phrase: "#1 design принимаю"), "an acceptance taken back")

        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "#1 вариант Б, design принимаю"))
        _ = try await desk.apply(stage(1, "build", skip: "план не нужен"))
        let after = doc("1-zadacha/task.md")
        XCTAssertEqual(after.status, .working)
        XCTAssertEqual(after.stage, "build")
        XCTAssertNil(after.accepted)
        XCTAssertEqual(after.skipped, ["requirements", "plan"])
        XCTAssertEqual(notes(after).suffix(3), [
            "stage design accepted by a on the owner's word: #1 вариант Б, design принимаю",
            "stage plan skipped by a: план не нужен",
            "stage build by a",
        ])
        // The owner's press on the wait that ended is stale.
        refused = await refusal {
            try await desk.apply(.acceptStage(number: 1, stage: "design", since: wait, workflow: self.workflow))
        }
        XCTAssertEqual(refused, .stageStale(1))
    }

    // Tasks 127 and 170: the step that leaves a gate on the owner's words
    // passes over the stages ahead their skip names, and the note of the
    // skip shows the entry. An acceptance with no skip holds the next gate
    // and writes nothing.
    func testTheOwnersWordsSkipTheGateTheyName() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "requirements", "entered": "requirements",
        ])
        _ = try await desk.apply(status(1, .review))
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "Requirements fine, accept requirements."))
        let held = snapshot()
        var refused = await refusal { try await desk.apply(self.stage(1, "build", skip: "no plan")) }
        XCTAssertEqual(refused, .gateSkip(1, "design"), "an acceptance naming no gate ahead")
        XCTAssertEqual(snapshot(), held, "a refusal writes nothing")

        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "Accept requirements, skip the design"))
        refused = await refusal { try await desk.apply(self.stage(1, "build", skip: "no plan")) }
        XCTAssertEqual(
            refused, .noAccept(1, "requirements", phrase: "#1 requirements принимаю", near: true), "«the» names no stage")
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "Accept requirements, skip design."))
        _ = try await desk.apply(stage(1, "build", skip: "no plan"))
        let after = doc("1-zadacha/task.md")
        XCTAssertEqual(after.status, .working)
        XCTAssertEqual(after.stage, "build")
        XCTAssertEqual(after.skipped, ["design", "plan"])
        XCTAssertEqual(notes(after).suffix(4), [
            "stage requirements accepted by a on the owner's word: Accept requirements, skip design.",
            "stage design skipped by a on the owner's word: Accept requirements, skip design.",
            "stage plan skipped by a: no plan",
            "stage build by a",
        ])
    }

    // A session's name may have a «: » or end with a colon, and a note reads
    // a reason after the first «: » past the name: the desk writes none in
    // it (the review of task 361, findings 2 and 6).
    func testANameWithAColonIsNotReadAsAReason() async throws {
        let start: KeyValuePairs = [
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "requirements", "entered": "requirements",
        ]
        let desk = try await taskDesk(start)
        for (title, name) in [
            ("QA: чат", "QA - чат"), ("QA:", "QA -"), ("QA:: чат", "QA - чат"), ("QA : чат", "QA - чат"),
            (":", "-"), ("12:30", "12:30"),
        ] {
            let by = TrackerAgent(holder: a.holder, author: "session " + title)
            write("1-zadacha/task.md", item(start))
            await desk.rescan()
            _ = try await desk.apply(status(1, .review, by: by))
            XCTAssertEqual(notes(doc("1-zadacha/task.md")).last, "ready for review by \(name)", title)
            let words = "Accept requirements, skip design."
            _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: words))
            _ = try await desk.apply(stage(1, "build", by: by, skip: "no plan"))
            let entries = doc("1-zadacha/task.md").entries
            let skip = try XCTUnwrap(entries.first { $0.text.hasPrefix("stage design skipped") })
            XCTAssertEqual(
                skip.text.trimmingCharacters(in: .newlines),
                "stage design skipped by \(name) on the owner's word: \(words)", title)
            XCTAssertEqual(LiveHelperDaemon.skipper(skip), name, title)
            XCTAssertEqual(LiveHelperDaemon.skipReason(skip)?.reason, words, title)
            // The entries the session signs and what holds the task keep the
            // name and the id as they are.
            _ = try await desk.apply(.post(number: 1, by: by, text: "Done."))
            XCTAssertEqual(doc("1-zadacha/task.md").entries.last?.author, "session " + title)
            XCTAssertEqual(doc("1-zadacha/task.md").session, a.holder)
        }
    }

    // The codex review of task 127, findings 2, 4 and 6, as task 170 reads
    // them: a skip names whole stages, «redesign» none, and the note of a
    // long entry keeps it whole, the word and the skip at its end.
    func testASkipNamesWholeStagesAndALongNoteKeepsItWhole() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "requirements", "entered": "requirements",
        ])
        _ = try await desk.apply(status(1, .review))
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "Accept requirements, skip redesign"))
        let held = snapshot()
        let refused = await refusal { try await desk.apply(self.stage(1, "plan", skip: "no plan")) }
        XCTAssertEqual(
            refused, .noAccept(1, "requirements", phrase: "#1 requirements принимаю", near: true), "a word that is no name")
        XCTAssertEqual(snapshot(), held, "a refusal writes nothing")

        let long = String(repeating: "Continue as discussed. ", count: 16) + "Accept requirements, skip design."
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: long))
        _ = try await desk.apply(stage(1, "plan", skip: "no plan"))
        let skip = try XCTUnwrap(notes(doc("1-zadacha/task.md")).first { $0.hasPrefix("stage design skipped") })
        XCTAssertEqual(skip, "stage design skipped by a on the owner's word: " + long)
    }

    // Task 170, the owner's word of 2026-12-07: a stage the task entered by
    // mistake and stepped back from (task 168's design) is passed over on
    // the owner's words that name it, and the session alone cannot.
    func testTheOwnersWordsSkipAStageTheTaskEnteredBefore() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "requirements", "entered": "requirements, design",
        ])
        _ = try await desk.apply(status(1, .review))
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "requirements принимаю"))
        let refused = await refusal { try await desk.apply(self.stage(1, "build", skip: "no plan")) }
        XCTAssertEqual(refused, .stageSkip(1, "design"), "not named, entered before")
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "requirements принимаю, пропусти design"))
        _ = try await desk.apply(stage(1, "build", skip: "no plan"))
        let after = doc("1-zadacha/task.md")
        XCTAssertEqual(after.stage, "build")
        XCTAssertEqual(after.skipped, ["design", "plan"])
        XCTAssertEqual(notes(after).suffix(4), [
            "stage requirements accepted by a on the owner's word: requirements принимаю, пропусти design",
            "stage design skipped by a on the owner's word: requirements принимаю, пропусти design",
            "stage plan skipped by a: no plan",
            "stage build by a",
        ])
    }

    // Task 188: the trial the owner accepted is written into cleared as the
    // task leaves it, and once the task is back from further on the session
    // passes over it with a reason, its note saying so. Sent back from the
    // trial itself, the task goes through it again.
    func testATrialTheOwnerAcceptedIsSkippedAgainFromBuild() async throws {
        // The standard workflow: this one's short cycle has no trial.
        let standard = TrackerWorkflowChoice.standard(.en)
        func stage(_ key: String, skip: String? = nil) -> TrackerChange {
            .agentStage(number: 1, by: a, stage: key, skip: skip, workflow: standard, expecting: nil)
        }
        func review() -> TrackerChange {
            .agentStatus(
                number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: standard, quote: nil)
        }
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "trial", "entered": "requirements, design, build, trial", "skipped": "plan",
        ])
        _ = try await desk.apply(review())
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "trial принимаю"))
        _ = try await desk.apply(stage("review"))
        XCTAssertEqual(doc("1-zadacha/task.md").value("cleared"), "trial")
        _ = try await desk.apply(stage("build"))
        _ = try await desk.apply(stage("review", skip: "only tests changed"))
        let after = doc("1-zadacha/task.md")
        XCTAssertEqual(after.stage, "review")
        XCTAssertEqual(after.skipped, ["plan", "trial"])
        XCTAssertEqual(after.value("cleared"), "trial")
        XCTAssertEqual(notes(after).suffix(2), [
            "stage trial skipped as accepted before by a: only tests changed",
            "stage review by a",
        ])

        // Into the trial again: it waits for a new word, and leaves cleared.
        _ = try await desk.apply(stage("build"))
        _ = try await desk.apply(stage("trial"))
        XCTAssertNil(doc("1-zadacha/task.md").value("cleared"))
        _ = try await desk.apply(review())
        // Sent back from it: the session cannot pass it over again.
        _ = try await desk.apply(stage("build"))
        let refused = await refusal { try await desk.apply(stage("review", skip: "fixed")) }
        XCTAssertEqual(refused, .stageSkip(1, "trial"))
        XCTAssertNil(doc("1-zadacha/task.md").value("cleared"))
    }

    // Task 127: a step from work passes over no gate, whatever the owner
    // said: only the step that leaves a gate on their words reads them.
    func testTheOwnersWordsSkipNoGateOnAStepFromWork() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "requirements", "entered": "requirements", "accepted": "requirements",
        ])
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "Accept requirements, skip design."))
        let refused = await refusal { try await desk.apply(self.stage(1, "build", skip: "no plan")) }
        XCTAssertEqual(refused, .gateSkip(1, "design"))
    }

    // Task 65: after the owner's words a step back is still a withdrawal,
    // with no acceptance asked for and none written.
    func testAStepBackAfterTheOwnersWordsWithdrawsTheReview() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "design", "entered": "design", "skipped": "requirements",
        ])
        _ = try await desk.apply(status(1, .review))
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "#1 переделай дизайн"))
        _ = try await desk.apply(stage(1, "requirements"))
        let after = doc("1-zadacha/task.md")
        XCTAssertEqual(after.status, .working)
        XCTAssertEqual(after.stage, "requirements")
        XCTAssertEqual(notes(after).suffix(2), ["review withdrawn by a", "stage requirements by a"])
    }

    // Task 65: the epic's lead passes the gate of a task nobody holds on
    // the owner's words in the epic's feed, said to that task; a step back
    // from the gate stays a withdrawal, and the last stage is closed, not
    // passed.
    func testTheLeadPassesATasksGateOnTheOwnersWordsInTheEpic() async throws {
        let handed = "\n## 2026-11-19 15:39 · note\nready for review by b\n"
        let desk = try await epicDesk(
            ["title": "Эпик", "session": a.holder, "workflow": "1", "stage": "work", "entered": "work"],
            ["title": "a", "status": "review", "workflow": "1", "stage": "design", "entered": "design"])
        write("1-epik/2-a/task.md", item(
            ["title": "a", "status": "review", "workflow": "1", "stage": "design", "entered": "design"],
            feed: handed))
        await desk.rescan()
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "design принимаю", addressee: 2))
        XCTAssertEqual(doc("1-epik/epic.md").addressed.values.sorted(), [2])
        _ = try await desk.apply(stage(2, "plan"))
        let after = doc("1-epik/2-a/task.md")
        XCTAssertEqual(after.status, .working)
        XCTAssertEqual(after.stage, "plan")
        XCTAssertEqual(notes(after).suffix(2), [
            "stage design accepted by a on the owner's word: design принимаю", "stage plan by a",
        ])
    }

    // Task 256, review finding 1 and 2: the owner's words typed into the
    // lead's console go to the epic's feed, and acceptance reads them
    // there; words there that mean to accept the task's gate and do not
    // are marked in the epic's feed, named by the task, and the refusal
    // names the press under them only while there is one.
    func testNearWordsInTheEpicAreMarkedThereForTheTask() async throws {
        let handed = "\n## 2026-11-19 15:39 · note\nready for review by a\n"
        let desk = try await epicDesk(
            ["title": "Эпик", "session": a.holder, "workflow": "1", "stage": "work", "entered": "work"],
            ["title": "a", "status": "review", "workflow": "1", "stage": "design", "entered": "design"])
        write("1-epik/2-a/task.md", item(
            ["title": "a", "status": "review", "workflow": "1", "stage": "design", "entered": "design"],
            feed: handed))
        await desk.rescan()
        func marks(_ number: Int, _ file: String) async throws -> [TrackerNearAcceptance] {
            let index = await desk.index()
            let item = try XCTUnwrap(index.item(number))
            return await desk.nearAcceptances(of: item, doc: doc(file), workflow: workflow)
        }
        func step() async -> TrackerRefusal? { await refusal { try await desk.apply(self.stage(2, "plan")) } }
        clock.advance(60)
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "#2 принимаю"))
        let place = doc("1-epik/epic.md").entries.count - 1
        var marked = try await marks(1, "1-epik/epic.md")
        XCTAssertEqual(marked, [TrackerNearAcceptance(entry: place, stage: "design", item: 2)], "in the epic's feed")
        marked = try await marks(2, "1-epik/2-a/task.md")
        XCTAssertEqual(marked, [], "none in the task's own feed")
        var refused = await step()
        XCTAssertEqual(refused, .noAccept(2, "design", phrase: "#2 design принимаю", near: true))
        XCTAssertTrue(refused?.routeFailureMessage.contains("press Accept under their own words") ?? false)
        // Words of the owner's that do not mean to accept: no mark, and the
        // refusal names Accept and the phrase alone.
        for said in ["#2 ок, дальше", "#2 design не принимаю, переделай", "#2 что я тут принимаю?"] {
            clock.advance(60)
            _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: said))
            marked = try await marks(1, "1-epik/epic.md")
            XCTAssertEqual(marked, [], said)
            refused = await step()
            XCTAssertEqual(refused, .noAccept(2, "design", phrase: "#2 design принимаю"), said)
            let message = refused?.routeFailureMessage ?? ""
            XCTAssertFalse(message.contains("under their own words"), said)
            XCTAssertTrue(message.contains("press Accept, or write «#2 design принимаю»"), message)
        }
        // The phrase passes the gate, and the mark is gone.
        clock.advance(60)
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "#2 design принимаю"))
        _ = try await desk.apply(stage(2, "plan"))
        XCTAssertEqual(doc("1-epik/2-a/task.md").stage, "plan")
        marked = try await marks(1, "1-epik/epic.md")
        XCTAssertEqual(marked, [])
    }

    // Task 65, codex review finding 2: as for closing (task 63), the
    // holder of the epic's task, not the lead, passes its gate on words in
    // the epic's feed that name the task.
    func testTheHolderPassesAGateOnWordsInTheEpicNamingTheTask() async throws {
        let handed = "\n## 2026-11-19 15:39 · note\nready for review by b\n"
        let desk = try await epicDesk(
            ["title": "Эпик", "session": a.holder, "workflow": "1", "stage": "work", "entered": "work"],
            ["title": "a", "status": "review", "session": b.holder, "workflow": "1", "stage": "design",
             "entered": "design"])
        write("1-epik/2-a/task.md", item(
            ["title": "a", "status": "review", "session": b.holder, "workflow": "1", "stage": "design",
             "entered": "design"],
            feed: handed))
        await desk.rescan()
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "#2 дизайн годится, design принимаю"))
        _ = try await desk.apply(stage(2, "plan", by: b))
        let after = doc("1-epik/2-a/task.md")
        XCTAssertEqual(after.stage, "plan")
        XCTAssertEqual(notes(after).suffix(2), [
            "stage design accepted by b on the owner's word: #2 дизайн годится, design принимаю", "stage plan by b",
        ])
    }

    // Task 170: the last entry of the task's feed and of its epic's decides,
    // by time; an entry in either takes back an acceptance in the other, and
    // two that may be of one moment hold the gate unless both accept.
    func testTheLastWordOfTheTwoFeedsDecides() async throws {
        let handed = "\n## 2026-11-19 15:39 · note\nready for review by b\n"
        let desk = try await epicDesk(
            ["title": "Эпик", "session": a.holder, "workflow": "1", "stage": "work", "entered": "work"],
            ["title": "a", "status": "review", "session": b.holder, "workflow": "1", "stage": "design",
             "entered": "design"])
        write("1-epik/2-a/task.md", item(
            ["title": "a", "status": "review", "session": b.holder, "workflow": "1", "stage": "design",
             "entered": "design"],
            feed: handed))
        await desk.rescan()
        func step() async -> TrackerRefusal? {
            await refusal { try await desk.apply(self.stage(2, "plan", by: self.b)) }
        }
        // An acceptance in the task's feed, a word in the epic's a minute
        // later: taken back.
        clock.advance(60)
        _ = try await desk.apply(.ownerSaid(number: 2, holder: b.holder, text: "design принимаю"))
        clock.advance(60)
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "#2 нет, стоп"))
        var refused = await step()
        XCTAssertEqual(refused, .noAccept(2, "design", phrase: "#2 design принимаю"), "taken back in the epic")
        // The same second in both feeds: one accepts, one does not.
        clock.advance(60)
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "#2 design принимаю"))
        _ = try await desk.apply(.ownerSaid(number: 2, holder: b.holder, text: "погоди"))
        refused = await step()
        XCTAssertEqual(refused, .noAccept(2, "design", phrase: "#2 design принимаю"), "one moment, one does not accept")
        // A second later in the task's feed: it decides.
        clock.advance(1)
        _ = try await desk.apply(.ownerSaid(number: 2, holder: b.holder, text: "design принимаю"))
        _ = try await desk.apply(stage(2, "plan", by: b))
        XCTAssertEqual(doc("1-epik/2-a/task.md").stage, "plan")
    }

    // Task 65, codex review finding 1: the epic's feed is stamped to the
    // minute. Words of the minute the task passed its last gate and was
    // handed over again may be the ones that passed it: they open no next
    // gate, and words a minute later do.
    func testAnEpicWordOfTheMinuteTheTaskMovedOpensNoNextGate() async throws {
        let handed = """

            ## 2026-11-19 15:40 · note
            stage requirements accepted by a on the owner's word: принимаю

            ## 2026-11-19 15:40 · note
            ready for review by a

            """
        let desk = try await epicDesk(
            ["title": "Эпик", "session": a.holder, "workflow": "1", "stage": "work", "entered": "work"],
            ["title": "a", "status": "review", "workflow": "1", "stage": "design", "entered": "design"])
        write("1-epik/2-a/task.md", item(
            ["title": "a", "status": "review", "workflow": "1", "stage": "design",
             "entered": "requirements, design", "accepted": "requirements"],
            feed: handed))
        await desk.rescan()
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "design принимаю", addressee: 2))
        let refused = await refusal { try await desk.apply(stage(2, "plan")) }
        XCTAssertEqual(refused?.routeFailureCode, "tracker_gate")
        XCTAssertEqual(doc("1-epik/2-a/task.md").stage, "design")

        clock.advance(60)
        _ = try await desk.apply(
            .ownerSaid(number: 1, holder: a.holder, text: "дизайн годится, design принимаю", addressee: 2))
        _ = try await desk.apply(stage(2, "plan"))
        let after = doc("1-epik/2-a/task.md")
        XCTAssertEqual(after.stage, "plan")
        XCTAssertEqual(notes(after).suffix(2), [
            "stage design accepted by a on the owner's word: дизайн годится, design принимаю", "stage plan by a",
        ])
    }

    // Review of task 164, finding 2, and of task 170, finding 1: the
    // epic's words of the minute the task was handed over in may be from
    // before it, a file put or not: the tracker, reading the acceptance
    // itself, takes them for none, and words a minute later accept.
    func testAnEpicWordOfTheMinuteOfAFileAndAHandingOverAcceptsNothing() async throws {
        let handed = """

            ## 2026-11-19 15:40 · note
            file result.md by a

            ## 2026-11-19 15:40 · note
            ready for review by a

            """
        let desk = try await epicDesk(
            ["title": "Эпик", "session": a.holder, "workflow": "1", "stage": "work", "entered": "work"],
            ["title": "a", "status": "review", "workflow": "1", "stage": "design", "entered": "design"])
        write("1-epik/2-a/task.md", item(
            ["title": "a", "status": "review", "workflow": "1", "stage": "design",
             "entered": "requirements, design", "accepted": "requirements"],
            feed: handed))
        await desk.rescan()
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "design принимаю", addressee: 2))
        let refused = await refusal { try await desk.apply(stage(2, "plan")) }
        XCTAssertEqual(refused?.routeFailureCode, "tracker_gate")
        clock.advance(60)
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "design принимаю", addressee: 2))
        _ = try await desk.apply(stage(2, "plan"))
        XCTAssertEqual(doc("1-epik/2-a/task.md").stage, "plan")
    }

    // The codex review of task 170, finding 1: the owner's words in the
    // epic of the very second the task is handed over may come before it:
    // they accept nothing; a second later they do.
    func testAnEpicWordOfTheSecondOfTheHandingOverAcceptsNothing() async throws {
        let desk = try await epicDesk(
            ["title": "Эпик", "session": a.holder, "workflow": "1", "stage": "work", "entered": "work"],
            ["title": "a", "status": "working", "session": b.holder, "mode": "interactive", "workflow": "1",
             "stage": "design", "entered": "design"])
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "#2 design принимаю"))
        _ = try await desk.apply(status(2, .review, by: b))
        let refused = await refusal { try await desk.apply(self.stage(2, "plan", by: self.b)) }
        XCTAssertEqual(refused?.routeFailureCode, "tracker_gate")
        XCTAssertEqual(doc("1-epik/2-a/task.md").stage, "design")
        clock.advance(1)
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "#2 design принимаю"))
        _ = try await desk.apply(stage(2, "plan", by: b))
        XCTAssertEqual(doc("1-epik/2-a/task.md").stage, "plan")
    }

    // The codex review of task 170, round 2: the owner's «принимаю» in the
    // task's feed and «#2 подожди» in the epic's, both in the second of the
    // handing over, are told apart by nothing: the gate holds, and a word a
    // second later decides.
    func testAWaitInTheEpicOfTheSecondOfTheHandingOverHoldsTheGate() async throws {
        let desk = try await epicDesk(
            ["title": "Эпик", "session": a.holder, "workflow": "1", "stage": "work", "entered": "work"],
            ["title": "a", "status": "working", "session": b.holder, "mode": "interactive", "workflow": "1",
             "stage": "design", "entered": "design"])
        _ = try await desk.apply(status(2, .review, by: b))
        _ = try await desk.apply(.ownerSaid(number: 2, holder: b.holder, text: "design принимаю"))
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "#2 подожди"))
        let refused = await refusal { try await desk.apply(self.stage(2, "plan", by: self.b)) }
        XCTAssertEqual(refused, .noAccept(2, "design", phrase: "#2 design принимаю"))
        clock.advance(1)
        _ = try await desk.apply(.ownerSaid(number: 2, holder: b.holder, text: "design принимаю"))
        _ = try await desk.apply(stage(2, "plan", by: b))
        XCTAssertEqual(doc("1-epik/2-a/task.md").stage, "plan")
    }

    // The owner's word of 2026-12-08: each line of an entry is said by
    // itself. «принимаю» on one line and «бери #143» on the next accept
    // the task the entry was said to; the line naming #143 is not its.
    func testALineNamingAnotherTaskLeavesTheAcceptance() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "design", "entered": "design", "skipped": "requirements",
        ])
        _ = try await desk.apply(status(1, .review))
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "design принимаю\nбери #143"))
        XCTAssertEqual(doc("1-zadacha/task.md").addressed.values.sorted(), [1])
        _ = try await desk.apply(stage(1, "plan"))
        let after = doc("1-zadacha/task.md")
        XCTAssertEqual(after.stage, "plan")
        XCTAssertEqual(notes(after).suffix(2), [
            "stage design accepted by a on the owner's word: design принимаю бери #143", "stage plan by a",
        ])
    }

    // Task 530: the order to take the next task on the acceptance's own
    // line. The task it names is not accepted by it.
    func testTheNextTaskOnTheLineOfTheAcceptance() async throws {
        try await acceptance("#1 design принимаю, бери #2", leavesOn: "plan")
    }

    func testTheTaskToTakeNextIsNotAccepted() async throws {
        try await acceptance("#2 design принимаю, бери #1", leavesOn: "design")
    }

    private func acceptance(_ text: String, leavesOn stage: String) async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "design", "entered": "design", "skipped": "requirements",
        ])
        _ = try await desk.apply(status(1, .review))
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: text))
        _ = try? await desk.apply(self.stage(1, "plan"))
        XCTAssertEqual(doc("1-zadacha/task.md").stage, stage)
    }

    // Task 156: a comment the owner writes in the task's own feed is said
    // to it whole. Another task's number in it is a reference, not an
    // address: «… оставь это задаче #83» accepted nothing on task 130.
    func testACommentInTheTasksFeedNamingAnotherTaskIsItsOwn() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "design", "entered": "design", "skipped": "requirements",
        ])
        _ = try await desk.apply(status(1, .review))
        _ = try await desk.apply(.comment(number: 1, text: "разберись сам или оставь это задаче #83, design принимаю", images: []))
        _ = try await desk.apply(stage(1, "plan"))
        XCTAssertEqual(doc("1-zadacha/task.md").stage, "plan")
    }

    // Task 156: a comment in task 3's feed naming task 2 accepts nothing on
    // task 2, which hears its own feed and its epic's.
    func testACommentNamingAnotherTaskAcceptsNothingThere() async throws {
        let desk = try await epicDesk(
            ["title": "Эпик", "session": a.holder, "workflow": "1", "stage": "work", "entered": "work"],
            ["title": "a", "status": "working", "session": b.holder, "mode": "interactive", "workflow": "1",
             "stage": "design", "entered": "design"],
            ["title": "b", "status": "working", "session": a.holder, "mode": "interactive", "workflow": "1",
             "stage": "design", "entered": "design"])
        _ = try await desk.apply(status(2, .review, by: b))
        _ = try await desk.apply(.comment(number: 3, text: "#2 design принимаю", images: []))
        let refused = await refusal { try await desk.apply(self.stage(2, "plan", by: self.b)) }
        XCTAssertEqual(refused?.routeFailureCode, "tracker_gate")
    }

    // Task 156: the same words typed into the session's console are said
    // to the task they name: a console serves every task the session holds.
    func testConsoleWordsNamingAnotherTaskStayItsOwn() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "design", "entered": "design", "skipped": "requirements",
        ])
        _ = try await desk.apply(status(1, .review))
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "#83 design принимаю"))
        let refused = await refusal { try await desk.apply(self.stage(1, "plan")) }
        XCTAssertEqual(refused?.routeFailureCode, "tracker_gate")
    }

    // Task 646: what the owner quotes from a page is not their word. A
    // session's line that would accept quoted with a question under it
    // accepts nothing, in the console and in the feed, and takes no mark of
    // words that meant to; the owner's own line under a quote counts as
    // without it, right under it too.
    func testQuotedWordsAcceptNothing() async throws {
        let quote = "> #1 design принимаю"
        for comment in [false, true] {
            for said in [quote, quote + "\n\nчто это значит?", "смотри:\n\n" + quote + "\n"] {
                let passed = try await passes(said, comment: comment, names: .bare)
                XCTAssertFalse(passed, "\(comment) \(said)")
                let clock = self.clock
                let desk = TrackerDesk(project: project, clock: { clock.now }, zone: zone, isLive: { _ in true })
                let index = await desk.index()
                let marked = await desk.nearAcceptances(
                    of: try XCTUnwrap(index.item(1)), doc: doc("1-zadacha/task.md"), workflow: workflow)
                XCTAssertEqual(marked, [], "\(comment) \(said)")
            }
            for said in ["> Какой вид?\n\ndesign принимаю", "> переделать?\n#1 design принимаю"] {
                let passed = try await passes(said, comment: comment, names: .bare)
                XCTAssertTrue(passed, "\(comment) \(said)")
            }
            // A quote after the acceptance takes nothing back from it.
            let kept = try await passes("design принимаю\n\n> не принимаю", comment: comment, names: .bare)
            XCTAssertTrue(kept)
        }
        // A `>` in a block of code is the code's, and the block closed after
        // a quote with a fence of its own leaves the words after it alone.
        XCTAssertEqual(
            TrackerDesk.ownWords("> ```\n> a\n\n```\n> b\n```\n> c\nd"), "\n```\n> b\n```\nd")
        // A fence inside a longer one is the code's (the review of task 646).
        let nested = "````\n```dart\n````\n"
        XCTAssertEqual(TrackerDesk.ownWords(nested + "> one list, I think\ntabs"), nested + "tabs")
        XCTAssertEqual(TrackerDesk.ownWords("```a```\n> b\nc"), "```a```\nc")
    }

    // Task 646: a number in a quote names nobody: the words go to the task
    // on review, and into the feeds of all the session holds.
    func testANumberInAQuoteNamesNoTask() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "design", "entered": "design", "skipped": "requirements",
        ])
        _ = try await desk.apply(.addTask(epic: nil, title: "Вторая", body: nil, after: nil))
        _ = try await desk.apply(.agentStatus(number: 2, by: a, status: .working, slug: nil, expecting: nil))
        let quoted = "> #2 готова\n\n#1 посмотрю"
        let feeds = await LiveHelperDaemon.feeds(of: desk, heldBy: a.holder, words: quoted, by: .bare)
        XCTAssertEqual(feeds, [1])
        let both = await LiveHelperDaemon.feeds(of: desk, heldBy: a.holder, words: "> #2 готова\n\nда", by: .bare)
        XCTAssertEqual(both.sorted(), [1, 2])
        XCTAssertEqual(TrackerDesk.saidTo(quoted, addressee: nil, by: .bare), [1])
        // Code in a line opens no block, here as in `saidTo` (the review of
        // task 646, round 2).
        let second = await LiveHelperDaemon.feeds(
            of: desk, heldBy: a.holder, words: "#1 проверь\n```код```\n\n> да\n\n#2 задачу принимаю", by: .bare)
        XCTAssertEqual(second.sorted(), [1, 2])
        XCTAssertFalse(TrackerDesk.everyLineNamesATask("> #2 готова\n\nда", by: .bare))
    }

    /// A project called sq beside tez, which has tasks 1 to 41 (task 527).
    private static let besideTez = TrackerMentions(
        own: ["sq", "saqlume"],
        others: [
            TrackerNeighbour(
                project: "/w/tez-taxi-monorepo", names: ["tez", "tez-taxi-monorepo"],
                numbers: TrackerNumberSet(1...41), routines: [])
        ])

    /// Task 1 handed over at `design`, the owner's [said] typed into its
    /// console, or written as a comment in its feed: whether the next stage
    /// is open.
    private func passes(
        _ said: String, then after: String? = nil, comment: Bool = false, names: TrackerMentions
    ) async throws -> Bool {
        try? fm.removeItem(atPath: project + "/.saqlume/tracker")
        let desk = try await taskDesk(
            [
                "title": "z", "status": "working", "session": a.holder, "workflow": "1",
                "stage": "design", "entered": "design", "skipped": "requirements",
            ], names: names)
        _ = try await desk.apply(status(1, .review))
        for words in [said, after].compactMap({ $0 }) {
            clock.advance(1)
            _ = try await desk.apply(
                comment
                    ? .comment(number: 1, text: words, images: [])
                    : .ownerSaid(number: 1, holder: a.holder, text: words))
        }
        return await refusal { try await desk.apply(self.stage(1, "plan")) } == nil
    }

    // Task 527: words that name another project's task are no word on this
    // one, whether its number is the task's own here (`tez #1`) or not, and
    // in the task's own feed, whose comments count whole, the phrase with it
    // accepts nothing.
    func testWordsOnAnotherProjectsTaskAcceptNothingHere() async throws {
        for said in ["tez#41 design принимаю", "tez #41 design принимаю", "tez #1 design принимаю", "tez#1 design принимаю"] {
            let typed = try await passes(said, names: Self.besideTez)
            XCTAssertFalse(typed, "typed: \(said)")
            let written = try await passes(said, comment: true, names: Self.besideTez)
            XCTAssertFalse(written, "in the feed: \(said)")
        }
        // Said after the acceptance, words on another project's task take
        // nothing back.
        for later in ["tez#41 погоди", "tez #1 погоди"] {
            let stands = try await passes("design принимаю", then: later, names: Self.besideTez)
            XCTAssertTrue(stands, later)
        }
        let taken = try await passes("design принимаю", then: "sq#1 погоди", names: Self.besideTez)
        XCTAssertFalse(taken, "words on this one do")
        // On a line of its own it takes nothing from the acceptance.
        let beside = try await passes("design принимаю\nкак в tez #41", names: Self.besideTez)
        XCTAssertTrue(beside)
        let remark = try await passes("сделай как в tez#41, design принимаю", comment: true, names: Self.besideTez)
        XCTAssertTrue(remark, "a remark before the phrase, in the task's own feed")
    }

    // Task 527: the own project's name before the number is a part of the
    // number: the phrase accepts, in the console and in the feed.
    func testTheOwnProjectsNameBeforeTheNumberAccepts() async throws {
        for said in ["sq#1 design принимаю", "sq #1 design принимаю", "saqlume#1 design принимаю"] {
            let typed = try await passes(said, names: Self.besideTez)
            XCTAssertTrue(typed, "typed: \(said)")
            let written = try await passes(said, comment: true, names: Self.besideTez)
            XCTAssertTrue(written, "in the feed: \(said)")
        }
        let other = try await passes("sq#7 design принимаю", names: Self.besideTez)
        XCTAssertFalse(other, "another task of the project")
        let unknown = try await passes("#941 design принимаю", names: Self.besideTez)
        XCTAssertFalse(unknown, "a number nobody has is no word on the one at hand")
    }

    // Task 527: in an epic's feed a line on another project's task is said
    // to none here: neither to the epic at its gate nor to its task on
    // review, though the numbers are theirs.
    func testAnotherProjectsTaskInAnEpicsFeedIsSaidToNone() async throws {
        let desk = try await epicDesk(
            ["title": "Эпик", "session": a.holder, "workflow": "1", "stage": "plan", "entered": "plan"],
            ["title": "a", "status": "open", "workflow": "1"], names: Self.besideTez)
        _ = try await desk.apply(
            .agentStatus(number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: workflow))
        for said in ["tez #1 plan принимаю", "tez#1 plan принимаю", "tez #2 plan принимаю"] {
            clock.advance(1)
            _ = try await desk.apply(.comment(number: 1, text: said, images: []))
            let refused = await refusal { try await desk.apply(self.stage(1, "work")) }
            XCTAssertNotNil(refused, said)
            XCTAssertNil(doc("1-epik/epic.md").addressed[doc("1-epik/epic.md").entries.count - 1].flatMap { $0 > 0 ? $0 : nil }, said)
        }
        clock.advance(1)
        _ = try await desk.apply(.comment(number: 1, text: "sq #1 plan принимаю", images: []))
        _ = try await desk.apply(stage(1, "work"))
        XCTAssertEqual(doc("1-epik/epic.md").stage, "work")
    }

    // The codex review of task 170, round 4: a line of nothing but Claude
    // Code's mark of a picture is said to no one, and takes no acceptance
    // back.
    func testAPicturesMarkOnItsLineTakesNothingBack() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "design", "entered": "design", "skipped": "requirements",
        ])
        _ = try await desk.apply(status(1, .review))
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "design принимаю"))
        clock.advance(1)
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "бери #143\n[Image #1]"))
        _ = try await desk.apply(stage(1, "plan"))
        XCTAssertEqual(doc("1-zadacha/task.md").stage, "plan")
    }

    // The same, in reverse: a line naming the task accepts it though the
    // entry was said to none, and a line of another task's acceptance
    // accepts nothing here.
    func testALineNamingTheTaskAcceptsItAlone() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "design", "entered": "design", "skipped": "requirements",
        ])
        _ = try await desk.apply(status(1, .review))
        _ = try await desk.apply(
            .ownerSaid(number: 1, holder: a.holder, text: "#7 design принимаю\nпогоди", addressee: 0))
        let refused = await refusal { try await desk.apply(self.stage(1, "plan")) }
        XCTAssertEqual(refused?.routeFailureCode, "tracker_gate", "no line is said to task 1")
        clock.advance(1)
        _ = try await desk.apply(
            .ownerSaid(number: 1, holder: a.holder, text: "погоди\n#1 design принимаю", addressee: 0))
        _ = try await desk.apply(stage(1, "plan"))
        XCTAssertEqual(doc("1-zadacha/task.md").stage, "plan")
    }

    // The codex review of task 170: the note of the acceptance shows the
    // owner's entry whole, however long, its remarks first.
    func testTheNoteShowsALongAcceptanceWhole() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "design", "entered": "design", "skipped": "requirements",
        ])
        _ = try await desk.apply(status(1, .review))
        let long = "Исправь заголовок. " + String(repeating: "очень длинная поправка ", count: 20) + "\ndesign принимаю"
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: long))
        _ = try await desk.apply(stage(1, "plan"))
        let note = try XCTUnwrap(notes(doc("1-zadacha/task.md")).dropLast().last)
        XCTAssertTrue(note.hasPrefix("stage design accepted by a on the owner's word: Исправь заголовок."), note)
        XCTAssertTrue(note.hasSuffix(" design принимаю"), note)
    }

    // StaleClickWritesNothing: a press on a wait that has ended writes
    // nothing and tells nobody (review, findings 6 and 29): another key, or
    // the same point waited at again.
    func testAStaleAcceptWritesNothing() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "design", "entered": "design", "skipped": "requirements",
        ])
        var index = try await desk.apply(status(1, .review))
        let first = try XCTUnwrap(index.item(1)?.waitSince)
        // Returned to design by the owner, taken again and handed over on
        // design again, in the same minute.
        _ = try await desk.apply(
            .returnToStage(number: 1, stage: "design", text: nil, workflow: workflow))
        _ = try await desk.apply(status(1, .working))
        try await ReviewFlow.layDesignReviewed(tracker + "/1-zadacha/task.md", zone: zone, desk: desk)
        index = try await desk.apply(status(1, .review))
        let second = try XCTUnwrap(index.item(1)?.waitSince)
        XCTAssertNotEqual(first, second)
        let before = snapshot()

        for (key, since) in [("design", first), ("requirements", second)] {
            let refused = await refusal {
                try await desk.apply(
                    .acceptStage(number: 1, stage: key, since: since, workflow: self.workflow))
            }
            XCTAssertEqual(refused, .stageStale(1), "\(key) \(since)")
            XCTAssertEqual(snapshot(), before, "\(key) \(since)")
            let told = await desk.lastEvents
            XCTAssertEqual(told, [], "\(key) \(since)")
        }
        _ = try await desk.apply(
            .acceptStage(number: 1, stage: "design", since: second, workflow: workflow))
        XCTAssertEqual(doc("1-zadacha/task.md").accepted, "design")
    }

    // Task 647: the pictures and files of the owner's comment go with the
    // return; refused, it leaves the task and its folder as they were.
    func testReturnToStageTakesPicturesAndFiles() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "review", "session": a.holder, "workflow": "1",
            "stage": "verify", "entered": "build, verify", "skipped": "requirements, design, plan",
            "accepted": "verify",
        ])
        let png = project + "/shot.png"
        let notes = project + "/notes.txt"
        try Data([1, 2]).write(to: URL(fileURLWithPath: png))
        try Data([3]).write(to: URL(fileURLWithPath: notes))
        let folder = tracker + "/1-zadacha"
        let before = try FileManager.default.contentsOfDirectory(atPath: folder).sorted()
        let was = doc("1-zadacha/task.md")
        do {
            _ = try await desk.apply(
                .returnToStage(
                    number: 1, stage: "acceptance", text: "Смотри", images: [png], files: [notes],
                    workflow: workflow))
            XCTFail("a stage ahead is not returned to")
        } catch {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder).sorted(), before)
        XCTAssertEqual(doc("1-zadacha/task.md").entries.count, was.entries.count)

        _ = try await desk.apply(
            .returnToStage(
                number: 1, stage: "build", text: nil, images: [png], files: [notes], workflow: workflow))
        let after = doc("1-zadacha/task.md")
        XCTAssertEqual(after.status, .returned)
        XCTAssertEqual(after.entries.suffix(2).first?.author, "owner")
        // The number the refused one took is not given again.
        XCTAssertEqual(after.entries.suffix(2).first?.text, "![](img-2.png)\n[notes.txt](notes.txt)\n")
        XCTAssertEqual(FileManager.default.contents(atPath: folder + "/img-2.png"), Data([1, 2]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: png))
    }

    // ReturnTo of the model: the current stage or one before it, a skipped
    // one too; never one ahead. The owner's comment comes first, the holder
    // hears the cycle's text of `returned`.
    func testReturnToStageAcceptsSkippedAndCurrentAndRefusesAhead() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "review", "session": a.holder, "workflow": "1",
            "stage": "verify", "entered": "build, verify", "skipped": "requirements, design, plan",
            "accepted": "verify",
        ])
        _ = try await desk.apply(
            .returnToStage(number: 1, stage: "verify", text: "Тесты падают.", workflow: workflow))
        var after = doc("1-zadacha/task.md")
        XCTAssertEqual(after.status, .returned)
        XCTAssertEqual(after.stage, "verify")
        XCTAssertNil(after.accepted)
        XCTAssertEqual(after.session, a.holder)
        XCTAssertEqual(after.entries.suffix(2).map(\.author), ["owner", "note"])
        XCTAssertEqual(after.entries.suffix(2).first?.text, "Тесты падают.\n")
        XCTAssertEqual(notes(after).last, "returned to stage verify by owner")
        let events = await desk.lastEvents
        XCTAssertEqual(events.map(\.session), [a.holder])
        XCTAssertTrue(events.first?.text.contains("RETURNED-TEXT") == true)

        _ = try await desk.apply(status(1, .working))
        _ = try await desk.apply(
            .returnToStage(number: 1, stage: "design", text: nil, workflow: workflow))
        after = doc("1-zadacha/task.md")
        XCTAssertEqual(after.stage, "design")
        XCTAssertEqual(after.entered, ["build", "verify", "design"])
        XCTAssertEqual(after.skipped, ["requirements"])

        _ = try await desk.apply(status(1, .working))
        let before = snapshot()
        var refused = await refusal {
            try await desk.apply(.returnToStage(number: 1, stage: "build", text: nil, workflow: self.workflow))
        }
        XCTAssertEqual(refused, .stageStale(1))
        refused = await refusal {
            try await desk.apply(.returnToStage(number: 1, stage: "ux", text: nil, workflow: self.workflow))
        }
        XCTAssertEqual(refused, .noSuchStage(1, "ux"))
        XCTAssertEqual(snapshot(), before)
    }

    // ReturnTo of the model for the epic: the stage and no at_gate.
    func testReturningAnEpicClearsAtGate() async throws {
        let desk = try await epicDesk(
            [
                "title": "Эпик", "session": a.holder, "workflow": "1", "stage": "summary",
                "entered": "plan, work, summary", "at_gate": "summary", "wait": "2",
            ],
            ["title": "a", "status": "done", "workflow": "1"])
        _ = try await desk.apply(
            .returnToStage(number: 1, stage: "work", text: "Ещё рано.", workflow: workflow))
        let after = doc("1-epik/epic.md")
        XCTAssertNil(after.atGate)
        XCTAssertEqual(after.stage, "work")
        XCTAssertNil(after.status)
        XCTAssertEqual(after.session, a.holder)
        XCTAssertEqual(notes(after).last, "returned to stage work by owner")
        let told = await desk.lastEvents
        XCTAssertEqual(told.map(\.session), [a.holder])
    }

    // Release of the model: the epic loses its lead and at_gate.
    func testReleasingAnEpicClearsAtGate() async throws {
        let desk = try await epicDesk(
            [
                "title": "Эпик", "session": a.holder, "workflow": "1", "stage": "plan",
                "entered": "plan", "at_gate": "plan", "wait": "1",
            ],
            ["title": "a", "status": "open", "workflow": "1"])
        let index = try await desk.apply(.letGo(epic: 1))
        XCTAssertNil(doc("1-epik/epic.md").atGate)
        XCTAssertNil(doc("1-epik/epic.md").session)
        XCTAssertEqual(doc("1-epik/epic.md").stage, "plan")
        XCTAssertNil(index.item(1)?.waitSince)
    }

    // Close of the model: the owner closes on any stage; the stage stays as
    // it is and the feed says where it stopped.
    func testClosingMidwayWritesWhereItStopped() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "build", "entered": "build", "accepted": "build",
        ])
        var index = try await desk.apply(.setStatus(number: 1, status: .done, workflow: workflow))
        var closed = TrackerFormat.parse(archived(index, 1, "task.md"))
        XCTAssertEqual(closed.status, .done)
        XCTAssertEqual(closed.stage, "build")
        XCTAssertEqual(Array(notes(closed).suffix(2)), ["closed by the owner", "closed at stage build"])
        XCTAssertEqual(index.archive?.row(1)?.status, .done)

        // On the last stage nothing more is said.
        _ = try await desk.apply(.addTask(epic: nil, title: "Second", body: nil, after: nil))
        write(
            "2-second/task.md",
            item([
                "title": "v", "status": "review", "session": a.holder, "workflow": "1",
                "stage": "acceptance", "entered": "acceptance",
            ]))
        index = try await desk.apply(.setStatus(number: 2, status: .done, workflow: workflow))
        closed = TrackerFormat.parse(archived(index, 2, "task.md"))
        XCTAssertFalse(notes(closed).contains { $0.hasPrefix("closed at stage") })
    }

    // The design's "Closing an epic with tasks at gates": the window sends
    // the tasks on review it asked about; another list on the desk is stale.
    func testClosingAnEpicRefusesAChangedListOfWaitingTasks() async throws {
        let desk = try await epicDesk(
            ["title": "Эпик", "workflow": "1", "stage": "summary", "entered": "summary"],
            [
                "title": "a", "status": "review", "session": a.holder, "workflow": "1",
                "stage": "build", "entered": "build",
            ],
            [
                "title": "b", "status": "review", "session": b.holder, "workflow": "1",
                "stage": "acceptance", "entered": "acceptance",
            ])
        let before = snapshot()
        for seen in [[2], [2, 3, 4], []] {
            let refused = await refusal {
                try await desk.apply(
                    .setStatus(number: 1, status: .done, seen: seen, workflow: self.workflow))
            }
            XCTAssertEqual(refused, .stageStale(1), "\(seen)")
            XCTAssertEqual(snapshot(), before, "\(seen)")
        }
        let index = try await desk.apply(
            .setStatus(number: 1, status: .done, seen: [3, 2], workflow: workflow))
        XCTAssertNil(index.item(1))
        let two = TrackerFormat.parse(archived(index, 2, "task.md"))
        XCTAssertEqual(Array(notes(two).suffix(2)), ["closed with epic 1", "closed at stage build"])
        let three = TrackerFormat.parse(archived(index, 3, "task.md"))
        XCTAssertEqual(notes(three).last, "closed with epic 1")
    }

    // Mode of the model, AutoNoMiddleWait, ModeKeepsAcceptance: a change to
    // auto lets intermediate gates go, not as the owner's acceptance; the
    // last stage keeps waiting.
    func testModeToAutoReleasesWaitingGates() async throws {
        let desk = try await epicDesk(
            [
                "title": "Эпик", "session": a.holder, "workflow": "1", "stage": "plan",
                "entered": "plan", "at_gate": "plan", "wait": "1",
            ],
            [
                "title": "a", "status": "review", "session": b.holder, "workflow": "1",
                "stage": "design", "entered": "design", "wait": "1",
            ],
            [
                "title": "b", "status": "review", "session": b.holder, "workflow": "1",
                "stage": "acceptance", "entered": "acceptance", "wait": "1",
            ])

        _ = try await desk.apply(.setMode(number: 1, mode: .auto, workflow: workflow))

        let epic = doc("1-epik/epic.md")
        XCTAssertNil(epic.atGate)
        XCTAssertNil(epic.accepted)
        XCTAssertEqual(Array(notes(epic).suffix(2)), ["mode auto by owner", "gate plan passed: mode auto"])
        let two = doc("1-epik/2-a/task.md")
        XCTAssertEqual(two.status, .working)
        XCTAssertNil(two.accepted)
        XCTAssertEqual(notes(two).last, "gate design passed: mode auto")
        XCTAssertFalse(notes(two).contains { $0.contains("accepted by owner") })
        let three = doc("1-epik/3-b/task.md")
        XCTAssertEqual(three.status, .review)
        XCTAssertEqual(three.wait, 1)
        let events = await desk.lastEvents
        XCTAssertEqual(Set(events.map(\.number)), [1, 2])
        XCTAssertEqual(events.first { $0.number == 1 }?.session, a.holder)
        XCTAssertEqual(events.first { $0.number == 2 }?.session, b.holder)

        // The task goes on past the gate in auto.
        _ = try await desk.apply(stage(2, "plan", by: b))
        XCTAssertEqual(doc("1-epik/2-a/task.md").stage, "plan")

        // A loose task too.
        _ = try await desk.apply(.addTask(epic: nil, title: "Own", body: nil, after: nil))
        write(
            "4-own/task.md",
            item([
                "title": "s", "status": "review", "session": a.holder, "workflow": "1",
                "stage": "requirements", "entered": "requirements", "wait": "1",
            ]))
        _ = try await desk.apply(.setMode(number: 4, mode: .auto, workflow: workflow))
        XCTAssertEqual(doc("4-own/task.md").status, .working)
    }

    // Review of the model for the epic: at_gate on a gate, a new wait;
    // forward is held until "Accept stage"; WaitOnlyAfterHandingOver.
    func testAnEpicWaitsAtItsGateWithAtGate() async throws {
        let desk = try await epicDesk(
            ["title": "Эпик", "session": a.holder, "workflow": "1"],
            ["title": "a", "status": "open", "workflow": "1"])
        _ = try await desk.apply(stage(1, "plan"))
        var index = try await desk.apply(status(1, .review))
        var epic = doc("1-epik/epic.md")
        XCTAssertEqual(epic.atGate, "plan")
        XCTAssertEqual(epic.wait, 1)
        XCTAssertEqual(notes(epic).last, "at gate plan by a")
        XCTAssertEqual(index.item(1)?.waitSince, 1)
        XCTAssertEqual(index.item(1)?.atGate, "plan")

        // Its first gate: no way back either, and the refusal says so.
        var refused = await refusal { try await desk.apply(self.stage(1, "work")) }
        XCTAssertEqual(refused, .noWayBack(1, "plan", kind: .epic))
        refused = await refusal { try await desk.apply(self.status(1, .review)) }
        XCTAssertEqual(refused, .gate(1, "plan", kind: .epic))
        // Only the lead hands it over.
        refused = await refusal { try await desk.apply(self.status(1, .review, by: self.b)) }
        XCTAssertEqual(refused, .taken(1))

        index = try await desk.apply(
            .acceptStage(number: 1, stage: "plan", since: 1, workflow: workflow))
        epic = doc("1-epik/epic.md")
        XCTAssertNil(epic.atGate)
        XCTAssertEqual(epic.accepted, "plan")
        XCTAssertEqual(notes(epic).last, "stage plan accepted by owner")
        XCTAssertNil(index.item(1)?.waitSince)
        let told = await desk.lastEvents
        XCTAssertEqual(told.map(\.session), [a.holder])

        _ = try await desk.apply(stage(1, "work"))
        // work is no gate.
        refused = await refusal { try await desk.apply(self.status(1, .review)) }
        XCTAssertEqual(refused, .gate(1, "work", kind: .epic))
    }

    // Task 213: the owner's words in the epic's feed (the lead's console
    // writes there) since the epic was handed over at its gate pass the
    // gate as their Accept stage does, read by the tracker as a task's
    // (task 170): the last entry said to the epic decides, by its form.
    // Words before the handing over, words naming a task of it and words
    // that do not accept pass nothing; the note shows the entry. On the
    // epic's first stage the gate's refusal is noWayBack, tracker_gate on
    // the wire as gate is.
    func testTheOwnersWordsInTheEpicPassItsGate() async throws {
        let desk = try await epicDesk(
            ["title": "Эпик", "session": a.holder, "workflow": "1"],
            ["title": "a", "status": "open", "workflow": "1"])
        _ = try await desk.apply(stage(1, "plan"))
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "plan принимаю"))
        let index = try await desk.apply(status(1, .review))
        let wait = try XCTUnwrap(index.item(1)?.waitSince)
        func step() async -> TrackerRefusal? {
            await refusal { try await desk.apply(self.stage(1, "work")) }
        }
        var refused = await step()
        XCTAssertEqual(refused, .noWayBack(1, "plan", kind: .epic), "words before the handing over")
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "#2 plan принимаю"))
        refused = await step()
        XCTAssertEqual(refused, .noWayBack(1, "plan", kind: .epic), "words naming a task of the epic")

        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "план годится"))
        let held = snapshot()
        refused = await step()
        XCTAssertEqual(refused, .noAccept(1, "plan", phrase: "#1 plan принимаю", kind: .epic), "words that do not accept")
        XCTAssertEqual(snapshot(), held, "a refusal writes nothing")
        // A later entry naming a task leaves the epic's last word as it is.
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "план годится, plan принимаю"))
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "#2 подожди"))
        _ = try await desk.apply(stage(1, "work"))
        let epic = doc("1-epik/epic.md")
        XCTAssertEqual(epic.stage, "work")
        XCTAssertNil(epic.atGate)
        XCTAssertNil(epic.accepted)
        XCTAssertNil(epic.status, "an epic's status comes from its tasks")
        XCTAssertEqual(notes(epic).suffix(2), [
            "stage plan accepted by a on the owner's word: план годится, plan принимаю", "stage work by a",
        ])
        // The owner's press on the wait that ended is stale.
        refused = await refusal {
            try await desk.apply(.acceptStage(number: 1, stage: "plan", since: wait, workflow: self.workflow))
        }
        XCTAssertEqual(refused, .stageStale(1))
    }

    // Task 213: words naming the epic count for it, and a comment of the
    // owner's in the epic's feed naming no task is said to the epic at its
    // gate, as words in the lead's console are.
    func testACommentOrWordsNamingTheEpicPassItsGate() async throws {
        let desk = try await epicDesk(
            ["title": "Эпик", "session": a.holder, "workflow": "1"],
            ["title": "a", "status": "open", "workflow": "1"])
        _ = try await desk.apply(stage(1, "plan"))
        _ = try await desk.apply(status(1, .review))
        _ = try await desk.apply(.comment(number: 1, text: "plan Принимаю", images: []))
        XCTAssertEqual(doc("1-epik/epic.md").addressed.values.sorted(), [1])
        _ = try await desk.apply(stage(1, "work"))
        XCTAssertEqual(doc("1-epik/epic.md").stage, "work")

        _ = try await desk.apply(stage(1, "plan"))
        _ = try await desk.apply(status(1, .review))
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "#1 план годится, plan принимаю", addressee: 0))
        _ = try await desk.apply(stage(1, "work"))
        XCTAssertEqual(doc("1-epik/epic.md").stage, "work")
    }

    // Task 213: words naming no task, while the epic waits at its gate and
    // a task of it the lead may close waits on review too, are said to the
    // one whose gate they accept by their form (the first review of task
    // 233): «plan принимаю» is the epic's, and the task keeps its gate.
    func testWordsNamingNoneGoToTheOneOfTheEpicAndItsTaskOnReviewTheyFit() async throws {
        let handed = "\n## 2026-11-19 15:39 · note\nready for review by a\n"
        let desk = try await epicDesk(
            ["title": "Эпик", "session": a.holder, "workflow": "1"],
            ["title": "a", "status": "review", "workflow": "1", "stage": "design", "entered": "design"])
        write("1-epik/2-a/task.md", item(
            ["title": "a", "status": "review", "workflow": "1", "stage": "design", "entered": "design"],
            feed: handed))
        await desk.rescan()
        _ = try await desk.apply(stage(1, "plan"))
        _ = try await desk.apply(status(1, .review))
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "plan принимаю"))
        _ = try await desk.apply(.comment(number: 1, text: "plan принимаю", images: []))
        XCTAssertEqual(doc("1-epik/epic.md").addressed.values.sorted(), [1, 1])
        _ = try await desk.apply(stage(1, "work"))
        XCTAssertEqual(doc("1-epik/epic.md").stage, "work")
        let refused = await refusal { try await desk.apply(self.stage(2, "plan")) }
        XCTAssertEqual(refused, .gate(2, "design"), "words of the epic's gate are not the task's")
    }

    // Task 213, the review's P2-1: the epic is among those words naming no
    // task are said to only where the owner's words pass it, at a gate of
    // its cycle. Since task 233 its last stage is one: the owner's verdict
    // on the summary is their words too, and with a task of it on review
    // there words naming none go to the one whose gate they accept by
    // their form (the first review of task 233): «задачу принимаю» to the
    // task, which the lead closes on it; a bare «принимаю», fitting both,
    // to neither.
    func testWordsNamingNoneGoByTheirFormWhileTheEpicWaitsOnItsLastStage() async throws {
        let handed = "\n## 2026-11-19 15:39 · note\nready for review by a\n"
        let task: KeyValuePairs<String, String> = [
            "title": "a", "status": "review", "workflow": "1", "stage": "acceptance",
            "entered": "acceptance", "wait": "1",
        ]
        let desk = try await summaryDesk(task)
        write("1-epik/2-a/task.md", item(task, feed: handed))
        await desk.rescan()
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "принимаю", workflow: workflow))
        XCTAssertEqual(doc("1-epik/epic.md").addressed.values.sorted(), [0], "words fitting both")
        var refused = await refusal { try await desk.apply(self.status(2, .done)) }
        XCTAssertNotNil(refused, "words naming none and fitting both are neither's")

        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "задачу принимаю", workflow: workflow))
        _ = try await desk.apply(.comment(number: 1, text: "задачу Принимаю", images: [], workflow: workflow))
        XCTAssertEqual(doc("1-epik/epic.md").addressed.values.sorted(), [0, 2, 2])
        refused = await refusal { try await desk.apply(self.status(2, .done)) }
        XCTAssertNil(refused, "the lead closes the task the words fit")
    }

    // The same at a key the epic's cycle no longer has as a gate: the
    // workflow changed under the epic waiting there.
    func testWordsNamingNoneGoToTheTaskWhileTheEpicWaitsWhereNoGateHolds() async throws {
        try await wordsGoToTheTask(epicAt: ["stage": "work", "entered": "plan, work", "at_gate": "work"])
    }

    /// Epic 1, led by `a`, waiting at the stage [epicAt] names, and its task
    /// 2 on review on its last stage held by nobody: the owner's «принимаю»
    /// in the lead's console and in a comment on the epic go to the task,
    /// and the lead closes it.
    private func wordsGoToTheTask(epicAt: [String: String]) async throws {
        let handed = "\n## 2026-11-19 15:39 · note\nready for review by a\n"
        let task: KeyValuePairs<String, String> = [
            "title": "a", "status": "review", "workflow": "1", "stage": "acceptance",
            "entered": "acceptance", "wait": "1",
        ]
        let desk = try await epicDesk(
            [
                "title": "Эпик", "session": a.holder, "workflow": "1", "stage": epicAt["stage"]!,
                "entered": epicAt["entered"]!, "at_gate": epicAt["at_gate"]!, "wait": "2",
            ],
            task)
        write("1-epik/2-a/task.md", item(task, feed: handed))
        await desk.rescan()
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "задачу принимаю"))
        _ = try await desk.apply(.comment(number: 1, text: "задачу Принимаю", images: []))
        XCTAssertEqual(doc("1-epik/epic.md").addressed.values.sorted(), [2, 2])
        let refused = await refusal { try await desk.apply(self.status(2, .done)) }
        XCTAssertNil(refused, "the lead closes the task on the owner's words")
    }

    // Task 213, the review's Minor-1: the refusals at an epic's gate say
    // «Epic», and that the owner's words pass its gate before the last
    // stage, as a task's.
    func testAnEpicsGateRefusalsNameAnEpic() async throws {
        let desk = try await epicDesk(
            ["title": "Эпик", "session": a.holder, "workflow": "1"],
            ["title": "a", "status": "open", "workflow": "1"])
        _ = try await desk.apply(stage(1, "plan"))
        _ = try await desk.apply(status(1, .review))
        var refused = await refusal { try await desk.apply(self.stage(1, "work")) }
        var said = refused?.routeFailureMessage ?? ""
        XCTAssertTrue(said.hasPrefix("Epic 1 waits for the owner at stage plan, its first"), said)
        XCTAssertTrue(said.contains("it goes on on their last words since the handing over"), said)
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "план годится"))
        refused = await refusal { try await desk.apply(self.stage(1, "work")) }
        said = refused?.routeFailureMessage ?? ""
        XCTAssertTrue(said.hasPrefix("Epic 1 waits at the gate plan"), said)

        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "plan принимаю"))
        _ = try await desk.apply(stage(1, "work"))
        _ = try await desk.apply(stage(1, "summary"))
        _ = try await desk.apply(status(1, .review))
        refused = await refusal { try await desk.apply(self.status(1, .review)) }
        said = refused?.routeFailureMessage ?? ""
        XCTAssertTrue(said.hasPrefix("Epic 1 cannot do that at stage summary"), said)
        XCTAssertTrue(said.contains("at a gate before the last stage, their last words"), said)
    }

    // Task 213: the skip after the accepting word names the epic's stages
    // ahead, as a task's (tasks 127 and 170): an optional stage the epic
    // entered before is passed over only on such words.
    func testTheOwnersWordsSkipAnEpicsStageTheyName() async throws {
        let text = """
            First thing.

            # Task

            ## Build {id: build}
            Build it.

            ## Acceptance {id: acceptance, gate}
            Hand it over.

            # Epic

            ## Plan {id: plan, gate}
            Plan the epic.

            ## Research {id: research, optional}
            Look around.

            ## Work {id: work}
            Work.

            ## Summary {id: summary, gate}
            Sum up.
            """
        guard case let .success(parsed) = TrackerWorkflow.parse(text) else {
            return XCTFail("the workflow does not parse")
        }
        let flow = TrackerWorkflowChoice(workflow: parsed, origin: .project, files: [], standardIsNewer: false)
        func stage(_ key: String, skip: String? = nil) -> TrackerChange {
            .agentStage(number: 1, by: a, stage: key, skip: skip, workflow: flow, expecting: nil)
        }
        let desk = try await epicDesk(
            ["title": "Эпик", "session": a.holder, "workflow": "1", "stage": "plan",
             "entered": "plan, research"],
            ["title": "a", "status": "open", "workflow": "1"])
        _ = try await desk.apply(
            .agentStatus(
                number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: flow, quote: nil))
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "plan принимаю"))
        let refused = await refusal { try await desk.apply(stage("work", skip: "known")) }
        XCTAssertEqual(refused, .stageSkip(1, "research"), "not named, entered before")
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "plan принимаю, пропусти research"))
        _ = try await desk.apply(stage("work", skip: "known"))
        let epic = doc("1-epik/epic.md")
        XCTAssertEqual(epic.stage, "work")
        XCTAssertEqual(epic.skipped, ["research"])
        XCTAssertEqual(notes(epic).suffix(3), [
            "stage plan accepted by a on the owner's word: plan принимаю, пропусти research",
            "stage research skipped by a on the owner's word: plan принимаю, пропусти research",
            "stage work by a",
        ])
    }

    // The design's "Events": the text and the one to hear it are chosen in
    // the change, by the workflow given and by the holder before closing.
    func testEventsNameTheHolderBeforeClosingAndTheTextOfTheCycle() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "review", "session": a.holder, "workflow": "1",
            "stage": "acceptance", "entered": "acceptance", "wait": "1",
        ])
        _ = try await desk.apply(.setStatus(number: 1, status: .done, workflow: workflow))
        var events = await desk.lastEvents
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.number, 1)
        XCTAssertEqual(events.first?.session, a.holder)
        XCTAssertTrue(events.first?.text.contains("DONE-TEXT") == true, events.first?.text ?? "")
        XCTAssertTrue(events.first?.text.hasPrefix("[event 1-") == true, events.first?.text ?? "")

        _ = try await desk.apply(.addTask(epic: nil, title: "Second", body: nil, after: nil))
        write(
            "2-second/task.md",
            item([
                "title": "v", "status": "working", "session": b.holder, "workflow": "1",
                "stage": "build", "entered": "build",
            ]))
        _ = try await desk.apply(.setStatus(number: 2, status: .dropped, workflow: workflow))
        events = await desk.lastEvents
        XCTAssertEqual(events.map(\.session), [b.holder])
        XCTAssertTrue(events.first?.text.contains("DROPPED-TEXT") == true)

        // A session that closes on the owner's word hears the text in its
        // answer: the event is addressed to itself.
        _ = try await desk.apply(.addTask(epic: nil, title: "Third", body: nil, after: nil))
        write(
            "3-third/task.md",
            item([
                "title": "t", "status": "working", "session": a.holder, "workflow": "1",
                "stage": "acceptance", "entered": "acceptance",
            ]))
        _ = try await desk.apply(status(3, .review))
        _ = try await desk.apply(.ownerSaid(number: 3, holder: a.holder, text: "Задачу принимаю."))
        let write = try await desk.applyingForAgent(status(3, .done), number: 3)
        XCTAssertTrue(write.archived)
        XCTAssertEqual(write.events.map(\.session), [a.holder])
        XCTAssertTrue(write.events.first?.text.contains("DONE-TEXT") == true)
    }

    // The design's "Events": closing an epic gives an event to each task's
    // holder and one to the epic's lead, gathered before the archive takes
    // them. A gone holder's text stays in its task's feed; a task nobody
    // holds has nobody to clean up after it and keeps only its notes (task
    // 118, the owner's word on its second offer).
    func testClosingAnEpicGivesAnEventPerTask() async throws {
        let gone = "claude Gone"
        let desk = try await epicDesk(
            ["title": "Эпик", "session": a.holder, "workflow": "1", "stage": "summary"],
            [
                "title": "a", "status": "review", "session": b.holder, "workflow": "1",
                "stage": "acceptance", "entered": "acceptance",
            ],
            ["title": "b", "status": "review", "workflow": "1", "stage": "build"],
            isLive: { $0 != gone })
        _ = try await desk.apply(.addTask(epic: 1, title: "c", body: nil, after: nil))
        write(
            "1-epik/4-c/task.md",
            item([
                "title": "c", "status": "review", "session": gone, "workflow": "1",
                "stage": "acceptance", "entered": "acceptance",
            ]))
        await desk.rescan()

        let index = try await desk.apply(.setStatus(number: 1, status: .done, workflow: workflow))

        let events = await desk.lastEvents
        XCTAssertEqual(events.map(\.number).sorted(), [1, 2, 3, 4])
        XCTAssertEqual(events.first { $0.number == 1 }?.session, a.holder)
        XCTAssertTrue(events.first { $0.number == 1 }?.text.contains("EPIC-DONE-TEXT") == true)
        XCTAssertEqual(events.first { $0.number == 2 }?.session, b.holder)
        XCTAssertTrue(events.first { $0.number == 2 }?.text.contains("DONE-TEXT") == true)
        let two = TrackerFormat.parse(archived(index, 2, "task.md"))
        XCTAssertFalse(notes(two).contains("DONE-TEXT"))
        // Nobody held task 3: the notes of the close, no text of done.
        let three = archived(index, 3, "task.md")
        XCTAssertEqual(
            Array(notes(TrackerFormat.parse(three)).suffix(2)), ["closed with epic 1", "closed at stage build"])
        XCTAssertFalse(three.contains("DONE-TEXT"), three)
        let told = try XCTUnwrap(events.first { $0.number == 3 })
        XCTAssertNil(told.session)
        XCTAssertFalse(told.text.contains("DONE-TEXT"), told.text)
        // The holder of task 4 is gone: the text waits in its feed.
        let four = TrackerFormat.parse(archived(index, 4, "task.md"))
        XCTAssertEqual(Array(notes(four).suffix(2)), ["closed with epic 1", "DONE-TEXT"])
        XCTAssertNil(events.first { $0.number == 4 }?.session)
    }

    // MARK: The rest of the session's work (task 173)

    /// A loose task laid by hand on [desk], into the index at once: the
    /// event reads the session's other work from it.
    private func addLoose(
        _ desk: TrackerDesk, title: String, folder: String, _ keys: KeyValuePairs<String, String>
    ) async throws {
        _ = try await desk.apply(.addTask(epic: nil, title: title, body: nil, after: nil))
        write(folder + "/task.md", item(keys))
        await desk.rescan()
    }

    /// The line an event of a close of [closed] carries for a session whose
    /// other work is [rest], before a text of the workflow.
    private func otherWork(_ rest: String, closed kind: String, _ number: Int) -> String {
        "You still have other work here: \(rest). What follows is about \(kind) \(number) alone: do it "
            + "for that \(kind), go on with the rest, and keep the session and whatever that work uses. "
            + "Your work here ends when that work is closed, not before: until then do not run or offer the "
            + "owner a command or skill that ends or clears the session, and do not say it may be closed, "
            + "whatever follows says: clean up only after \(kind) \(number)."
    }

    // Task 173: the session dropped one task of two hears the cycle's text
    // as about that task alone, the other named between the head and the
    // text, so a text such as "run /end" does not end its other work. So
    // does a task the owner closes.
    func testAClosingEventNamesTheSessionsOtherWorkBeforeTheText() async throws {
        let desk = try await taskDesk([
            "title": "Проба", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "build", "entered": "build",
        ])
        try await addLoose(
            desk, title: "Main", folder: "2-main",
            [
                "title": "Основная", "status": "working", "session": a.holder, "workflow": "1",
                "stage": "verify", "entered": "verify",
            ])
        try await addLoose(
            desk, title: "Third", folder: "3-third",
            [
                "title": "Третья", "status": "review", "session": a.holder, "workflow": "1",
                "stage": "acceptance", "entered": "acceptance",
            ])
        _ = try await desk.apply(.setStatus(number: 1, status: .dropped, workflow: workflow))
        var text = await desk.lastEvents.first?.text ?? ""
        XCTAssertEqual(
            text,
            "[event 1-1] Saqlume: the owner dropped task 1 \"Проба\".\n\n"
                + otherWork(
                    "task 2 \"Основная\" (stage verify), task 3 \"Третья\" (stage acceptance)",
                    closed: "task", 1)
                + "\n\nDROPPED-TEXT")

        _ = try await desk.apply(.setStatus(number: 3, status: .done, workflow: workflow))
        text = await desk.lastEvents.first?.text ?? ""
        XCTAssertEqual(
            text,
            "[event 3-1] Saqlume: the owner closed task 3 \"Третья\".\n\n"
                + otherWork("task 2 \"Основная\" (stage verify)", closed: "task", 3) + "\n\nDONE-TEXT")
    }

    // Task 173: with nothing else held the event is as it was; another
    // session's work is not this one's.
    func testAClosingEventOfTheOnlyWorkNamesNoOther() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "build", "entered": "build",
        ])
        try await addLoose(
            desk, title: "Other", folder: "2-other",
            ["title": "v", "status": "working", "session": b.holder, "workflow": "1", "stage": "build"])
        _ = try await desk.apply(.setStatus(number: 1, status: .done, workflow: workflow))
        let text = await desk.lastEvents.first?.text ?? ""
        XCTAssertEqual(text, "[event 1-1] Saqlume: the owner closed task 1 \"z\".\n\nDONE-TEXT")
    }

    // Task 173, codex review: deferred and waiting tasks have no holder to
    // go on with them, whatever stale `session` their header keeps.
    func testDeferredAndWaitingTasksAreNoOtherWork() async throws {
        let desk = try await taskDesk([
            "title": "First", "status": "working", "session": a.holder, "workflow": "1", "stage": "build",
        ])
        try await addLoose(
            desk, title: "Deferred", folder: "2-deferred",
            ["title": "Deferred", "status": "deferred", "session": a.holder, "workflow": "1"])
        try await addLoose(desk, title: "Blocker", folder: "3-blocker", ["title": "Blocker", "status": "open"])
        try await addLoose(
            desk, title: "Waiting", folder: "4-waiting",
            ["title": "Waiting", "status": "waiting", "waits": "3", "session": a.holder, "workflow": "1"])
        _ = try await desk.apply(.setStatus(number: 1, status: .dropped, workflow: workflow))
        let text = await desk.lastEvents.first?.text ?? ""
        XCTAssertEqual(text, "[event 1-1] Saqlume: the owner dropped task 1 \"First\".\n\nDROPPED-TEXT")
    }

    // Task 173, codex review: a workflow with no text for the event still
    // names the other work, and says the close is about the item alone.
    func testAClosingEventWithNoTextStillNamesTheOtherWork() async throws {
        let desk = try await taskDesk([
            "title": "First", "status": "working", "session": a.holder, "workflow": "1", "stage": "build",
        ])
        try await addLoose(
            desk, title: "Other", folder: "2-other",
            ["title": "Other", "status": "working", "session": a.holder, "stage": "build"])
        guard case let .success(parsed) = TrackerWorkflow.parse("# Task\n\n## Build {id: build, gate}\nBuild it.\n")
        else { return XCTFail("the workflow does not parse") }
        let noText = TrackerWorkflowChoice(workflow: parsed, origin: .project, files: [], standardIsNewer: false)
        _ = try await desk.apply(.setStatus(number: 1, status: .dropped, workflow: noText))
        let told = await desk.lastEvents
        let event = try XCTUnwrap(told.first)
        XCTAssertEqual(event.session, a.holder)
        XCTAssertEqual(
            event.text,
            "[event 1-1] Saqlume: the owner dropped task 1 \"First\".\n\n"
                + "You still have other work here: task 2 \"Other\" (stage build). This close is about task 1 "
                + "alone: go on with the rest, and keep the session and whatever that work uses. Your work "
                + "here ends when that work is closed, not before: until then do not run or offer the owner a "
                + "command or skill that ends or clears the session, and do not say it may be closed: clean up "
                + "only after task 1.")
    }

    // Task 173: an epic the session leads is its work too, named for a task
    // of it closed by the owner; a returned task names nothing, as it
    // stays, by either way back.
    func testAClosingEventNamesTheEpicTheSessionLeads() async throws {
        let desk = try await epicDesk(
            ["title": "Эпик", "session": a.holder, "workflow": "1", "stage": "work"],
            [
                "title": "a", "status": "review", "session": a.holder, "workflow": "1",
                "stage": "acceptance", "entered": "acceptance",
            ],
            [
                "title": "b", "status": "review", "session": a.holder, "workflow": "1",
                "stage": "acceptance", "entered": "acceptance",
            ])
        _ = try await desk.apply(.setStatus(number: 2, status: .returned, workflow: workflow))
        var text = await desk.lastEvents.first?.text ?? ""
        XCTAssertEqual(text, "[event 2-1] Saqlume: the owner returned task 2 \"a\".\n\nRETURNED-TEXT")
        _ = try await desk.apply(
            .returnToStage(number: 3, stage: "build", text: nil, workflow: workflow))
        text = await desk.lastEvents.first?.text ?? ""
        XCTAssertFalse(text.contains("other work"), text)
        XCTAssertTrue(text.hasSuffix("\n\nRETURNED-TEXT"), text)

        _ = try await desk.apply(.setStatus(number: 2, status: .done, workflow: workflow))
        text = await desk.lastEvents.first?.text ?? ""
        XCTAssertEqual(
            text,
            "[event 2-2] Saqlume: the owner closed task 2 \"a\".\n\n"
                + otherWork("epic 1 \"Эпик\" (stage work), task 3 \"b\" (stage build)", closed: "task", 2)
                + "\n\nDONE-TEXT")
    }

    // Task 173: an epic closed with its tasks names none of them to one
    // another, only the work that stays, each holder its own; a task of it
    // with no holder hears of no other work and keeps no text of done in
    // its feed (task 118).
    func testAnEpicClosedWithItsTasksNamesOnlyWorkThatStays() async throws {
        let desk = try await epicDesk(
            ["title": "Эпик", "session": a.holder, "workflow": "1", "stage": "summary"],
            [
                "title": "a", "status": "review", "session": b.holder, "workflow": "1",
                "stage": "acceptance", "entered": "acceptance",
            ],
            ["title": "b", "status": "review", "workflow": "1", "stage": "acceptance"])
        try await addLoose(
            desk, title: "OutsideA", folder: "4-outsidea",
            ["title": "A work", "status": "working", "session": a.holder, "stage": "build"])
        try await addLoose(
            desk, title: "OutsideB", folder: "5-outsideb",
            ["title": "B work", "status": "working", "session": b.holder, "stage": "verify"])
        let index = try await desk.apply(.setStatus(number: 1, status: .done, workflow: workflow))
        let events = await desk.lastEvents
        XCTAssertEqual(events.map(\.number).sorted(), [1, 2, 3])
        let epic = try XCTUnwrap(events.first { $0.number == 1 })
        XCTAssertEqual(epic.session, a.holder)
        XCTAssertEqual(
            epic.text,
            "[event 1-1] Saqlume: the owner closed epic 1 \"Эпик\".\n\n"
                + otherWork("task 4 \"A work\" (stage build)", closed: "epic", 1) + "\n\nEPIC-DONE-TEXT")
        let two = try XCTUnwrap(events.first { $0.number == 2 })
        XCTAssertEqual(two.session, b.holder)
        XCTAssertEqual(
            two.text,
            "[event 2-1] Saqlume: the owner closed epic 1, and task 2 \"a\" with it.\n\n"
                + otherWork("task 5 \"B work\" (stage verify)", closed: "task", 2) + "\n\nDONE-TEXT")
        let three = try XCTUnwrap(events.first { $0.number == 3 })
        XCTAssertNil(three.session)
        XCTAssertFalse(three.text.contains("other work"), three.text)
        XCTAssertFalse(notes(TrackerFormat.parse(archived(index, 3, "task.md"))).contains("DONE-TEXT"))
    }

    // Task 173: a session closing its task on the owner's word hears the
    // same in its answer, a release it leads named too, after the desk
    // handed its holder on to a new id (codex review).
    func testASessionClosingItsTaskHearsOfItsOtherWork() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "acceptance", "entered": "acceptance",
        ])
        try await addLoose(
            desk, title: "Main", folder: "2-main",
            ["title": "Основная", "status": "working", "session": a.holder, "workflow": "1", "stage": "design"])
        write("3-version/release.md", item(["title": "Version", "session": a.holder, "stage": "ship", "workflow": "1"]))
        await desk.rescan()
        _ = try await desk.apply(.rekeyHolder(from: a.holder, to: b.holder))
        _ = try await desk.apply(status(1, .review, by: b))
        _ = try await desk.apply(.ownerSaid(number: 1, holder: b.holder, text: "Задачу принимаю."))
        let write = try await desk.applyingForAgent(status(1, .done, by: b), number: 1)
        let event = try XCTUnwrap(write.events.first)
        XCTAssertEqual(event.session, b.holder)
        XCTAssertEqual(
            event.text,
            "[event 1-1] Saqlume: task 1 \"z\" is closed.\n\n"
                + otherWork(
                    "task 2 \"Основная\" (stage design), release 3 \"Version\" (stage ship)", closed: "task", 1)
                + "\n\nDONE-TEXT")
    }

    // Task 173, codex review: two ids of one session, as the daemon joins
    // them before the desk follows a `/clear`, are one holder's work.
    func testTheDaemonsWordJoinsTwoIdsOfOneSession() async throws {
        let joined: @Sendable (String, String) -> Bool = { one, other in
            one == other || Set([one, other]) == Set(["claude A", "codex B"])
        }
        let clock = self.clock
        let desk = TrackerDesk(
            project: project, clock: { clock.now }, zone: zone, sameSession: joined)
        _ = try await desk.apply(.create)
        _ = try await desk.apply(.addTask(epic: nil, title: "Задача", body: nil, after: nil))
        write("1-zadacha/task.md", item(["title": "z", "status": "working", "session": b.holder, "workflow": "1", "stage": "build"]))
        await desk.rescan()
        try await addLoose(
            desk, title: "Old", folder: "2-old",
            ["title": "Old", "status": "working", "session": a.holder, "workflow": "1", "stage": "verify"])
        _ = try await desk.apply(.setStatus(number: 1, status: .dropped, workflow: workflow))
        let told = await desk.lastEvents
        let event = try XCTUnwrap(told.first)
        XCTAssertEqual(event.session, b.holder)
        XCTAssertEqual(
            event.text,
            "[event 1-1] Saqlume: the owner dropped task 1 \"z\".\n\n"
                + otherWork("task 2 \"Old\" (stage verify)", closed: "task", 1) + "\n\nDROPPED-TEXT")
    }

    // Task 118, the owner's word on its first offer: a task nobody holds,
    // closed by the owner, has nobody to clean up after it. Its feed keeps
    // the notes of the close, without the text of `done`.
    func testADoneOfATaskNobodyHoldsLeavesOnlyItsNotesInTheFeed() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "returned", "workflow": "1", "stage": "build",
            "entered": "build",
        ])
        let index = try await desk.apply(.setStatus(number: 1, status: .done, workflow: workflow))
        let file = archived(index, 1, "task.md")
        XCTAssertEqual(
            Array(notes(TrackerFormat.parse(file)).suffix(2)), ["closed by the owner", "closed at stage build"])
        XCTAssertFalse(file.contains("DONE-TEXT"), file)
        let events = await desk.lastEvents
        XCTAssertEqual(events.map(\.session), [nil])
        XCTAssertFalse(events.first?.text.contains("DONE-TEXT") ?? true)
    }

    // The design's "Events": a holder gone still held the task, and the text
    // goes into its feed as a note in the commit that closes, before the
    // archive's snapshot.
    func testADeadHoldersDoneTextGoesToTheFeedInTheSameCommit() async throws {
        let holder = a.holder
        let desk = try await taskDesk(
            [
                "title": "z", "status": "returned", "session": a.holder, "workflow": "1",
                "stage": "build", "entered": "build",
            ], isLive: { $0 != holder })
        let index = try await desk.apply(.setStatus(number: 1, status: .done, workflow: workflow))
        let closed = TrackerFormat.parse(archived(index, 1, "task.md"))
        XCTAssertEqual(
            Array(notes(closed).suffix(3)),
            ["closed by the owner", "closed at stage build", "DONE-TEXT"])
        let events = await desk.lastEvents
        XCTAssertEqual(events.count, 1)
        XCTAssertNil(events.first?.session)
    }

    // Task 118: a task no session took has nobody to stop or clean up after
    // it. Dropped, its feed says only that the owner dropped it, without
    // the text of `dropped`, which is the holder's word.
    func testADropOfATaskNobodyTookLeavesOnlyItsNoteInTheFeed() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "open", "workflow": "1", "stage": "build", "entered": "build",
        ])
        let index = try await desk.apply(.setStatus(number: 1, status: .dropped, workflow: workflow))
        let closed = archived(index, 1, "task.md")
        XCTAssertEqual(index.archive?.row(1)?.status, .dropped)
        XCTAssertEqual(notes(TrackerFormat.parse(closed)).last, "dropped by the owner")
        XCTAssertFalse(closed.contains("DROPPED-TEXT"), closed)
        let events = await desk.lastEvents
        XCTAssertEqual(events.map(\.session), [nil])
        XCTAssertFalse(events.first?.text.contains("DROPPED-TEXT") ?? true)
    }

    // Review of task 118, finding 2: what counts is the header at the drop,
    // not the status the task stood at. A task taken, then deferred, holds no
    // session any more, and its drop too leaves only the note.
    func testADropOfADeferredTaskLeavesOnlyItsNoteInTheFeed() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "build", "entered": "build",
        ])
        _ = try await desk.apply(.setStatus(number: 1, status: .deferred, workflow: workflow))
        let index = try await desk.apply(.setStatus(number: 1, status: .dropped, workflow: workflow))
        let closed = archived(index, 1, "task.md")
        XCTAssertEqual(index.archive?.row(1)?.status, .dropped)
        XCTAssertEqual(notes(TrackerFormat.parse(closed)).filter { $0 == "dropped by the owner" }.count, 1)
        XCTAssertEqual(notes(TrackerFormat.parse(closed)).last, "dropped by the owner")
        XCTAssertFalse(closed.contains("DROPPED-TEXT"), closed)
        let events = await desk.lastEvents
        XCTAssertEqual(events.map(\.session), [nil])
        XCTAssertFalse(events.first?.text.contains("DROPPED-TEXT") ?? true)
    }

    // Task 118: a holder that is gone still held the task: its feed keeps
    // the text of `dropped` for it, as before.
    func testADropOfATaskADeadHolderHeldKeepsTheTextInTheFeed() async throws {
        let holder = a.holder
        let desk = try await taskDesk(
            [
                "title": "z", "status": "working", "session": a.holder, "workflow": "1",
                "stage": "build", "entered": "build",
            ], isLive: { $0 != holder })
        let index = try await desk.apply(.setStatus(number: 1, status: .dropped, workflow: workflow))
        XCTAssertEqual(
            Array(notes(TrackerFormat.parse(archived(index, 1, "task.md"))).suffix(2)),
            ["dropped by the owner", "DROPPED-TEXT"])
        let events = await desk.lastEvents
        XCTAssertEqual(events.map(\.session), [nil])
    }

    // Task 179: a holder lives by its process. After `/clear`, before the
    // cycle renames the holder, no session goes by its id, and the process
    // still runs: the holder hears the drop. With the process gone and no
    // session under the id, the feed keeps the text.
    func testAHolderLivesByItsProcess() async throws {
        let heard = try await dropHeardBy(processRunning: true)
        XCTAssertEqual(heard, [a.holder])
    }

    func testAHolderOfAProcessGoneLivesByItsId() async throws {
        let heard = try await dropHeardBy(processRunning: false)
        XCTAssertEqual(heard, [nil])
    }

    /// Who hears the owner's drop of a task whose holder's id no session
    /// goes by, while its process runs or not.
    private func dropHeardBy(processRunning runs: Bool) async throws -> [String?] {
        let holder = a.holder
        let process = ProcessIdentity(pid: 10, startTime: 1, uid: 501)
        let desk = try await taskDesk(
            [
                "title": "z", "status": "working", "session": a.holder,
                "session_process": process.written, "workflow": "1", "stage": "build", "entered": "build",
            ], isLive: { $0 != holder }, isRunning: { _ in runs })
        _ = try await desk.apply(.setStatus(number: 1, status: .dropped, workflow: workflow))
        return await desk.lastEvents.map(\.session)
    }

    // Every refusal of the stage rules leaves the tracker as it was.
    func testEveryStageRefusalWritesNothing() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "plan", "entered": "plan", "skipped": "requirements, design",
        ])
        _ = try await desk.apply(.addTask(epic: nil, title: "Second", body: nil, after: nil))
        let before = snapshot()
        let cases: [(TrackerChange, TrackerRefusal)] = [
            (status(1, .review), .gate(1, "plan")),
            (stage(1, "verify", skip: "why"), .stageSkip(1, "build")),
            (status(1, .done), .stageNotLast(1)),
            (stage(1, "ux"), .noSuchStage(1, "ux")),
            (stage(2, "build", skip: "small"), .notHeld(2)),
            (.acceptStage(number: 1, stage: "plan", since: 0, workflow: workflow), .stageStale(1)),
            (status(1, .review, by: b), .taken(1)),
        ]
        for (change, expected) in cases {
            let refused = await refusal { try await desk.apply(change) }
            XCTAssertEqual(refused, expected, "\(change)")
            XCTAssertEqual(snapshot(), before, "\(change)")
            let told = await desk.lastEvents
            XCTAssertEqual(told, [], "\(change)")
        }
    }

    // Task 116: in interactive a skip over a gate is refused whatever the
    // reason, and the refusal writes nothing.
    func testAGateSkipInInteractiveWritesNothing() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
        ])
        let before = snapshot()
        let refused = await refusal { try await desk.apply(self.stage(1, "plan", skip: "asked already")) }
        XCTAssertEqual(refused, .gateSkip(1, "requirements"))
        XCTAssertEqual(refused?.routeFailureCode, "tracker_gate_skip")
        XCTAssertEqual(snapshot(), before)
        let told = await desk.lastEvents
        XCTAssertEqual(told, [])
    }

    // Task 116: a stage behind the task it never went through (the file
    // changed) and that is not optional holds the step forward, writing
    // nothing; going back to it is open.
    func testAMissedStageHoldsTheStepAndWritesNothing() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "verify", "entered": "verify", "skipped": "requirements, design, plan",
        ])
        let before = snapshot()
        let refused = await refusal { try await desk.apply(self.stage(1, "acceptance")) }
        XCTAssertEqual(refused, .stageMissed(1, "build"))
        XCTAssertEqual(refused?.routeFailureCode, "tracker_stage_missed")
        XCTAssertEqual(snapshot(), before)
        _ = try await desk.apply(stage(1, "build"))
        XCTAssertEqual(doc("1-zadacha/task.md").stage, "build")
    }

    // Header key `wait` (design, "Header keys"): every new wait counts, a
    // repeated handing over and the owner's review too.
    func testARepeatedReviewAndTheOwnersReviewAreNewWaits() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "acceptance", "entered": "acceptance",
        ])
        _ = try await desk.apply(status(1, .review))
        XCTAssertEqual(doc("1-zadacha/task.md").wait, 1)
        _ = try await desk.apply(status(1, .review))
        XCTAssertEqual(doc("1-zadacha/task.md").wait, 2)
        XCTAssertEqual(
            notes(doc("1-zadacha/task.md")).suffix(2), ["ready for review by a", "ready for review by a"])
        _ = try await desk.apply(.setStatus(number: 1, status: .working))
        _ = try await desk.apply(.setStatus(number: 1, status: .review))
        XCTAssertEqual(doc("1-zadacha/task.md").wait, 3)
        // Review again from review is no new wait of the owner's.
        _ = try await desk.apply(.setStatus(number: 1, status: .review))
        XCTAssertEqual(doc("1-zadacha/task.md").wait, 3)
        // A count beyond reason is held, so one more cannot overflow.
        write(
            "1-zadacha/task.md",
            item(["title": "z", "status": "working", "wait": String(Int.max)]))
        XCTAssertEqual(doc("1-zadacha/task.md").wait, 1 << 40)
    }

    // The design's "Gates": "Accept" on the last stage with a session alive
    // is the owner's word, and the session closes; with none it closes.
    func testAcceptOnTheLastStageLetsTheSessionCloseOrCloses() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "acceptance", "entered": "acceptance",
        ])
        var index = try await desk.apply(status(1, .review))
        let wait = try XCTUnwrap(index.item(1)?.waitSince)
        _ = try await desk.apply(
            .acceptStage(number: 1, stage: "acceptance", since: wait, workflow: workflow))
        XCTAssertEqual(doc("1-zadacha/task.md").status, .review)
        XCTAssertEqual(doc("1-zadacha/task.md").accepted, "acceptance")
        let told = await desk.lastEvents
        XCTAssertEqual(told.map(\.session), [a.holder])
        index = try await desk.apply(status(1, .done))
        XCTAssertNil(index.item(1))

        _ = try await desk.apply(.addTask(epic: nil, title: "Second", body: nil, after: nil))
        write(
            "2-second/task.md",
            item([
                "title": "v", "status": "review", "workflow": "1", "stage": "acceptance",
                "entered": "acceptance", "wait": "3",
            ]))
        index = try await desk.apply(
            .acceptStage(number: 2, stage: "acceptance", since: 3, workflow: workflow))
        XCTAssertNil(index.item(2))
        let closed = TrackerFormat.parse(archived(index, 2, "task.md"))
        XCTAssertEqual(closed.status, .done)
        XCTAssertTrue(notes(closed).contains("stage acceptance accepted by owner"))
        // Nobody held it: no text of done to clean up after it (task 118).
        XCTAssertEqual(notes(closed).last, "closed by the owner")
        XCTAssertFalse(archived(index, 2, "task.md").contains("DONE-TEXT"))
    }

    // Note 15 of the coupling: a done task the archive left live, set open
    // by the owner, drops accepted and at_gate as a reopen does.
    func testOpeningALiveDoneTaskDropsAcceptedAndAtGate() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "review", "workflow": "1", "stage": "acceptance",
            "entered": "acceptance", "accepted": "acceptance", "at_gate": "acceptance",
        ])
        // A repository of its own keeps the folder out of the archive.
        write("1-zadacha/example/notes.txt", "example\n")
        try TrackerHistory.start(tracker + "/1-zadacha/example")
        let closed = try await desk.apply(.setStatus(number: 1, status: .done))
        XCTAssertEqual(closed.item(1)?.status, .done)
        XCTAssertEqual(doc("1-zadacha/task.md").accepted, "acceptance")

        _ = try await desk.apply(.setStatus(number: 1, status: .open))
        let after = doc("1-zadacha/task.md")
        XCTAssertEqual(after.status, .open)
        XCTAssertEqual(after.stage, "acceptance")
        XCTAssertNil(after.value("accepted"))
        XCTAssertNil(after.value("at_gate"))
    }
}

// Task 6 of the plan: what the daemon's delivery leans on (coupling after the
// archive, rulings 18, 23 and 24).
extension TrackerStagesTests {
    /// A session acknowledges an event by its id, so no id comes twice: a
    /// feed shortened by a deleted entry would give the length it had before
    /// (ruling 23). The header counts the events.
    func testAnEventIDIsNeverGivenTwice() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "build", "entered": "build", "skipped": "requirements, design, plan",
        ])
        _ = try await desk.apply(.post(number: 1, by: a, text: "one"))
        _ = try await desk.apply(.post(number: 1, by: a, text: "two"))
        _ = try await desk.apply(.returnToStage(number: 1, stage: "build", text: nil, workflow: workflow))
        let told = await desk.lastEvents
        let first = try XCTUnwrap(told.first)
        _ = try await desk.apply(status(1, .working))
        for _ in 0..<2 {
            let entry = doc("1-zadacha/task.md").entries[0]
            _ = try await desk.apply(.deleteEntry(number: 1, entry: 0, at: entry.at, author: entry.author))
        }

        _ = try await desk.apply(.returnToStage(number: 1, stage: "build", text: nil, workflow: workflow))

        let toldAgain = await desk.lastEvents
        let second = try XCTUnwrap(toldAgain.first)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(first.id, "1-1")
        XCTAssertEqual(second.id, "1-2")
        XCTAssertTrue(second.text.hasPrefix("[event 1-2] "), second.text)
        XCTAssertEqual(doc("1-zadacha/task.md").value("events"), "2")
    }

    /// git refusing the commit leaves the change on the disk, and the next
    /// preparation commits it: the change stands, and its events with it
    /// (ruling 28, which turned ruling 24 over).
    func testAGitRefusalKeepsTheEvents() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "build", "entered": "build", "skipped": "requirements, design, plan",
        ])
        _ = try await desk.apply(.post(number: 1, by: a, text: "one"))
        let lock = tracker.parentPath + "/.git/index.lock"
        XCTAssertTrue(fm.createFile(atPath: lock, contents: Data()))
        defer { try? fm.removeItem(atPath: lock) }

        let refused = await refusal {
            try await desk.apply(.returnToStage(number: 1, stage: "build", text: nil, workflow: self.workflow))
        }

        XCTAssertNotNil(refused)
        let events = await desk.lastEvents
        XCTAssertEqual(events.map(\.session), [a.holder])
        XCTAssertTrue(events.first?.text.contains("RETURNED-TEXT") ?? false)
        XCTAssertEqual(doc("1-zadacha/task.md").value("events"), "1")
    }

    /// The session closing its own task is alive by its call, whatever the
    /// registry knows of it (a Codex thread it shows only as a row): the
    /// text of done is its event, not a note in the feed.
    func testOwnDoneIsToldToACallerTheRegistryDoesNotKnow() async throws {
        let alive = LiveFlag()
        let desk = try await taskDesk(
            [
                "title": "z", "status": "working", "session": a.holder, "workflow": "1",
                "stage": "acceptance", "entered": "acceptance",
            ], isLive: { _ in alive.value })
        let index = try await desk.apply(status(1, .review))
        let wait = try XCTUnwrap(index.item(1)?.waitSince)
        _ = try await desk.apply(
            .acceptStage(number: 1, stage: "acceptance", since: wait, workflow: workflow))
        alive.value = false

        let closed = try await desk.apply(status(1, .done))

        let events = await desk.lastEvents
        XCTAssertEqual(events.map(\.session), [a.holder])
        XCTAssertTrue(events.first?.text.contains("DONE-TEXT") ?? false)
        XCTAssertFalse(archived(closed, 1, "task.md").contains("DONE-TEXT"))
    }

    /// The desk hears from the daemon which holders are live: a dead
    /// holder's event goes into the feed in the same write, as if nobody held
    /// the item (ruling 18).
    func testADeadHoldersEventGoesIntoTheFeed() async throws {
        let holder = a.holder
        let desk = try await taskDesk(
            [
                "title": "z", "status": "working", "session": a.holder, "workflow": "1",
                "stage": "build", "entered": "build", "skipped": "requirements, design, plan",
            ], isLive: { $0 != holder })

        _ = try await desk.apply(.returnToStage(number: 1, stage: "build", text: nil, workflow: workflow))

        let events = await desk.lastEvents
        XCTAssertEqual(events.count, 1)
        XCTAssertNil(events.first?.session)
        XCTAssertTrue(notes(doc("1-zadacha/task.md")).contains("RETURNED-TEXT"))
    }

    /// The owner's Accept on the last stage of a task whose holder is dead
    /// closes it now, with the text of done in its feed, and keeps no
    /// holder in the archive.
    func testAnAcceptWithADeadHolderClosesTheTask() async throws {
        let holder = a.holder
        let desk = try await taskDesk(
            [
                "title": "z", "status": "review", "session": a.holder, "workflow": "1",
                "stage": "acceptance", "entered": "build, verify, acceptance",
                "skipped": "requirements, design, plan", "wait": "1",
            ], isLive: { $0 != holder })

        let index = try await desk.apply(
            .acceptStage(number: 1, stage: "acceptance", since: 1, workflow: workflow))

        XCTAssertEqual(index.archive?.row(1)?.status, .done)
        let events = await desk.lastEvents
        XCTAssertEqual(events.map(\.session), [nil])
        let file = archived(index, 1, "task.md")
        XCTAssertTrue(file.contains("DONE-TEXT"), file)
        XCTAssertFalse(file.contains("session:"), file)
    }

    /// A change to auto tells a dead holder nothing.
    func testAModeChangeTellsNoDeadHolder() async throws {
        let holder = a.holder
        let desk = try await taskDesk(
            [
                "title": "z", "status": "review", "session": a.holder, "workflow": "1",
                "stage": "design", "entered": "design", "skipped": "requirements", "wait": "1",
            ], isLive: { $0 != holder })

        _ = try await desk.apply(.setMode(number: 1, mode: .auto, workflow: workflow))

        XCTAssertEqual(doc("1-zadacha/task.md").status, .working)
        let events = await desk.lastEvents
        XCTAssertEqual(events, [])
    }
}

// The whole-branch review of the stages plan (2026-12-02).
extension TrackerStagesTests {
    /// I1: "Accept" on a task's last stage, pressed again while the session
    /// it went to lives, is stale: no second note, no second event. The
    /// session closes the task; the owner said so once.
    func testASecondAcceptOnTheLastStageIsStaleWhileTheSessionLives() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "acceptance", "entered": "acceptance",
        ])
        let index = try await desk.apply(status(1, .review))
        let wait = try XCTUnwrap(index.item(1)?.waitSince)
        _ = try await desk.apply(
            .acceptStage(number: 1, stage: "acceptance", since: wait, workflow: workflow))
        let told = await desk.lastEvents
        XCTAssertEqual(told.map(\.session), [a.holder])
        let before = snapshot()

        let refused = await refusal {
            try await desk.apply(
                .acceptStage(number: 1, stage: "acceptance", since: wait, workflow: self.workflow))
        }

        XCTAssertEqual(refused, .stageStale(1))
        XCTAssertEqual(snapshot(), before)
        let toldAgain = await desk.lastEvents
        XCTAssertEqual(toldAgain, [])
        XCTAssertEqual(
            notes(doc("1-zadacha/task.md")).filter { $0 == "stage acceptance accepted by owner" }.count, 1)
    }

    /// I1: with the session gone since the first "Accept", a second one
    /// closes the task now, as one with no live session does: the owner
    /// keeps a way to close it. The acceptance is not noted twice.
    func testASecondAcceptOnTheLastStageClosesOnceTheSessionIsGone() async throws {
        let alive = LiveFlag()
        let desk = try await taskDesk(
            [
                "title": "z", "status": "working", "session": a.holder, "workflow": "1",
                "stage": "acceptance", "entered": "acceptance",
            ], isLive: { _ in alive.value })
        var index = try await desk.apply(status(1, .review))
        let wait = try XCTUnwrap(index.item(1)?.waitSince)
        _ = try await desk.apply(
            .acceptStage(number: 1, stage: "acceptance", since: wait, workflow: workflow))
        alive.value = false

        index = try await desk.apply(
            .acceptStage(number: 1, stage: "acceptance", since: wait, workflow: workflow))

        XCTAssertNil(index.item(1))
        XCTAssertEqual(index.archive?.row(1)?.status, .done)
        let closed = TrackerFormat.parse(archived(index, 1, "task.md"))
        XCTAssertEqual(closed.status, .done)
        XCTAssertEqual(notes(closed).filter { $0 == "stage acceptance accepted by owner" }.count, 1)
        XCTAssertEqual(Array(notes(closed).suffix(2)), ["closed by the owner", "DONE-TEXT"])
        let events = await desk.lastEvents
        XCTAssertEqual(events.map(\.session), [nil])
        // The session gone held it at the close (task 182): its row says so.
        XCTAssertNil(closed.session)
        XCTAssertNil(closed.heard)
        XCTAssertEqual(closed.heldBy, a.holder)
        XCTAssertEqual(index.archive?.row(1)?.heldBy, a.holder)
    }

    /// N1 (re-review of the fix wave): the holder that heard "Accept" on the
    /// last stage is gone, the epic's lead lives. A second "Accept" tells the
    /// lead, who never heard it, with no second acceptance in the feed; while
    /// the holder lived, the same press was stale and wrote nothing. The
    /// header's `heard` names who heard it, the holder and then the lead, and
    /// a third press is stale while the lead lives (review of N1/N2).
    func testASecondAcceptWithTheHolderGoneTellsTheLiveLead() async throws {
        let holder = b.holder
        let alive = LiveFlag()
        let desk = try await epicDesk(
            ["title": "Эпик", "session": a.holder, "workflow": "1", "stage": "work"],
            [
                "title": "a", "status": "review", "session": holder, "workflow": "1",
                "stage": "acceptance", "entered": "acceptance", "wait": "1",
            ],
            isLive: { $0 != holder || alive.value })
        _ = try await desk.apply(
            .acceptStage(number: 2, stage: "acceptance", since: 1, workflow: workflow))
        var told = await desk.lastEvents
        XCTAssertEqual(told.map(\.session), [holder])
        XCTAssertEqual(doc("1-epik/2-a/task.md").heard, holder, "the header names who heard it")
        let before = snapshot()

        let refused = await refusal {
            try await desk.apply(
                .acceptStage(number: 2, stage: "acceptance", since: 1, workflow: self.workflow))
        }
        XCTAssertEqual(refused, .stageStale(2), "the holder lives: the word is with it")
        XCTAssertEqual(snapshot(), before)

        alive.value = false
        let index = try await desk.apply(
            .acceptStage(number: 2, stage: "acceptance", since: 1, workflow: workflow))

        told = await desk.lastEvents
        XCTAssertEqual(told.map(\.session), [a.holder])
        XCTAssertTrue(told.first?.text.contains("close it with set_task done") == true)
        let task = doc("1-epik/2-a/task.md")
        XCTAssertEqual(task.status, .review, "the lead closes it, not the press")
        XCTAssertEqual(notes(task).filter { $0 == "stage acceptance accepted by owner" }.count, 1)
        XCTAssertNotNil(index.item(2))
        XCTAssertEqual(task.heard, a.holder, "the lead heard it now")
        XCTAssertEqual(task.session, holder, "the press takes the task from nobody")

        let heard = snapshot()
        let again = await refusal {
            try await desk.apply(
                .acceptStage(number: 2, stage: "acceptance", since: 1, workflow: self.workflow))
        }
        XCTAssertEqual(again, .stageStale(2), "the lead lives: the word is with it")
        XCTAssertEqual(snapshot(), heard)
        let toldAgain = await desk.lastEvents
        XCTAssertEqual(toldAgain, [])
    }

    /// The process that heard the owner's "Accept" is gone, and another
    /// process lives under the same id: it never heard the word, and a
    /// second press tells it instead of being stale (the fifth review of
    /// task 179).
    func testASecondAcceptWithTheProcessThatHeardItGoneTellsTheOneLeft() async throws {
        let holder = a.holder
        let process = ProcessIdentity(pid: 10, startTime: 1, uid: 501)
        let runs = LiveFlag()
        let desk = try await taskDesk(
            [
                "title": "z", "status": "review", "session": holder, "session_process": process.written,
                "workflow": "1", "stage": "acceptance", "entered": "acceptance", "wait": "1",
            ], isRunning: { _ in runs.value })
        _ = try await desk.apply(
            .acceptStage(number: 1, stage: "acceptance", since: 1, workflow: workflow))
        XCTAssertEqual(doc("1-zadacha/task.md").heardProcess, process)

        runs.value = false
        let again = await refusal {
            try await desk.apply(
                .acceptStage(number: 1, stage: "acceptance", since: 1, workflow: self.workflow))
        }

        XCTAssertNil(again)
        let told = await desk.lastEvents
        XCTAssertEqual(told.map(\.session), [holder])
        // Told by the id, not by the process gone (the sixth review).
        XCTAssertEqual(told.map(\.process), [nil])
        XCTAssertNil(doc("1-zadacha/task.md").heardProcess)
    }

    /// The process that heard the owner's "Accept" is gone and its
    /// conversation sleeps: the one that wakes heard it, and a second press
    /// is stale (task 277, «Одно правило»). Another process running under
    /// the id is not the sleeper: it never heard it, and is told.
    func testASecondAcceptWhileTheProcessThatHeardItSleepsIsStale() async throws {
        let holder = a.holder
        let process = ProcessIdentity(pid: 10, startTime: 1, uid: 501)
        let other = ProcessIdentity(pid: 20, startTime: 2, uid: 501)
        let now = ProcessNow(process)
        let runs = LiveFlag()
        let desk = try await taskDesk(
            [
                "title": "z", "status": "review", "session": holder, "session_process": process.written,
                "workflow": "1", "stage": "acceptance", "entered": "acceptance", "wait": "1",
            ], isAsleep: { _ in !runs.value }, isRunning: { runs.value && $0 == now.value },
            processUnder: { _ in runs.value ? now.value : nil })
        _ = try await desk.apply(
            .acceptStage(number: 1, stage: "acceptance", since: 1, workflow: workflow))
        XCTAssertEqual(doc("1-zadacha/task.md").heardProcess, process)

        runs.value = false
        let asleep = await refusal {
            try await desk.apply(
                .acceptStage(number: 1, stage: "acceptance", since: 1, workflow: self.workflow))
        }
        XCTAssertEqual(asleep, .stageStale(1), "the sleeper heard it")

        now.value = other
        runs.value = true
        let elsewhere = await refusal {
            try await desk.apply(
                .acceptStage(number: 1, stage: "acceptance", since: 1, workflow: self.workflow))
        }
        XCTAssertNil(elsewhere)
        let told = await desk.lastEvents
        XCTAssertEqual(told.map(\.process), [other])
    }

    /// The conversation is opened again twice: each process under the id
    /// hears the owner's "Accept" by its own process, and once it is gone
    /// the next one is told in turn, not refused as stale (the seventh
    /// review of task 179).
    func testEachProcessTheConversationIsOpenedInHearsTheAcceptInTurn() async throws {
        let holder = a.holder
        let first = ProcessIdentity(pid: 10, startTime: 1, uid: 501)
        let second = ProcessIdentity(pid: 20, startTime: 2, uid: 501)
        let third = ProcessIdentity(pid: 30, startTime: 3, uid: 501)
        let now = ProcessNow(first)
        let desk = try await taskDesk(
            [
                "title": "z", "status": "review", "session": holder, "session_process": first.written,
                "workflow": "1", "stage": "acceptance", "entered": "acceptance", "wait": "1",
            ], isRunning: { now.value == $0 }, processUnder: { _ in now.value })
        _ = try await desk.apply(
            .acceptStage(number: 1, stage: "acceptance", since: 1, workflow: workflow))

        now.value = second
        let toSecond = await refusal {
            try await desk.apply(
                .acceptStage(number: 1, stage: "acceptance", since: 1, workflow: self.workflow))
        }
        let told = await desk.lastEvents.map(\.process)
        let heard = doc("1-zadacha/task.md").heardProcess
        now.value = third
        let toThird = await refusal {
            try await desk.apply(
                .acceptStage(number: 1, stage: "acceptance", since: 1, workflow: self.workflow))
        }

        XCTAssertNil(toSecond)
        XCTAssertEqual(told, [second])
        XCTAssertEqual(heard, second)
        XCTAssertNil(toThird)
        XCTAssertEqual(doc("1-zadacha/task.md").heardProcess, third)
    }

    /// Review of N1/N2 (2026-12-02): with the holder gone before the first
    /// "Accept", the lead hears it and `heard` names the lead, on the list
    /// too. While the lead lives a second press is stale and tells nobody,
    /// where it told the lead on every press; with the lead gone as well, a
    /// press closes the task, which keeps nobody's ear.
    func testAnAcceptTheLeadHeardIsStaleWhileTheLeadLives() async throws {
        let lead = a.holder
        let leadAlive = LiveFlag()
        let desk = try await epicDesk(
            ["title": "Эпик", "session": lead, "workflow": "1", "stage": "work"],
            [
                "title": "a", "status": "review", "session": b.holder, "workflow": "1",
                "stage": "acceptance", "entered": "acceptance", "wait": "1",
            ],
            isLive: { $0 == lead && leadAlive.value })
        var index = try await desk.apply(
            .acceptStage(number: 2, stage: "acceptance", since: 1, workflow: workflow))
        let told = await desk.lastEvents
        XCTAssertEqual(told.map(\.session), [lead])
        XCTAssertEqual(doc("1-epik/2-a/task.md").heard, lead)
        XCTAssertEqual(index.item(2)?.heard, lead, "the window reads who heard it from the list")
        let before = snapshot()

        let refused = await refusal {
            try await desk.apply(
                .acceptStage(number: 2, stage: "acceptance", since: 1, workflow: self.workflow))
        }
        XCTAssertEqual(refused, .stageStale(2))
        XCTAssertEqual(snapshot(), before)
        let toldAgain = await desk.lastEvents
        XCTAssertEqual(toldAgain, [])

        leadAlive.value = false
        index = try await desk.apply(
            .acceptStage(number: 2, stage: "acceptance", since: 1, workflow: workflow))

        let events = await desk.lastEvents
        XCTAssertEqual(events.map(\.session), [nil])
        let closed = index.item(2) == nil
            ? TrackerFormat.parse(archived(index, 2, "task.md")) : doc("1-epik/2-a/task.md")
        XCTAssertEqual(closed.status, .done)
        XCTAssertNil(closed.heard, "a closed task keeps nobody's ear")
        XCTAssertEqual(notes(closed).filter { $0 == "stage acceptance accepted by owner" }.count, 1)
    }

    /// `heard` belongs to the acceptance: a new handing over, a new wait,
    /// drops it with `accepted`, and so does a return.
    func testHeardGoesWithTheAcceptance() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "review", "session": a.holder, "workflow": "1",
            "stage": "acceptance", "entered": "acceptance", "wait": "1",
        ])
        _ = try await desk.apply(
            .acceptStage(number: 1, stage: "acceptance", since: 1, workflow: workflow))
        XCTAssertEqual(doc("1-zadacha/task.md").heard, a.holder)

        _ = try await desk.apply(status(1, .review))
        var task = doc("1-zadacha/task.md")
        XCTAssertNil(task.accepted)
        XCTAssertNil(task.heard, "a new wait: nobody heard an acceptance in it")

        let wait = try XCTUnwrap(task.waitSince)
        _ = try await desk.apply(
            .acceptStage(number: 1, stage: "acceptance", since: wait, workflow: workflow))
        XCTAssertEqual(doc("1-zadacha/task.md").heard, a.holder)
        _ = try await desk.apply(
            .returnToStage(number: 1, stage: "acceptance", text: nil, workflow: workflow))
        task = doc("1-zadacha/task.md")
        XCTAssertNil(task.accepted)
        XCTAssertNil(task.heard)
    }

    /// `/clear` moves the lead's id: the acceptance it heard goes with it, as
    /// the epic it holds does, and the task's own holder stays.
    func testARekeyedLeadKeepsTheAcceptanceItHeard() async throws {
        let gone = b.holder
        let desk = try await epicDesk(
            ["title": "Эпик", "session": a.holder, "workflow": "1", "stage": "work"],
            [
                "title": "a", "status": "review", "session": gone, "workflow": "1",
                "stage": "acceptance", "entered": "acceptance", "wait": "1",
            ],
            isLive: { $0 != gone })
        _ = try await desk.apply(
            .acceptStage(number: 2, stage: "acceptance", since: 1, workflow: workflow))
        XCTAssertEqual(doc("1-epik/2-a/task.md").heard, a.holder)

        let index = try await desk.apply(.rekeyHolder(from: a.holder, to: "claude A2"))

        XCTAssertEqual(doc("1-epik/epic.md").session, "claude A2")
        let task = doc("1-epik/2-a/task.md")
        XCTAssertEqual(task.heard, "claude A2")
        XCTAssertEqual(task.session, gone)
        XCTAssertEqual(index.item(2)?.heard, "claude A2")
    }

    /// I2: "Accept" on an epic's last stage (its summary, a gate in auto
    /// too) is the owner's verdict, as on a task's last stage (task 233,
    /// the owner's word 2026-12-14 «давай как советуешь»): the live lead
    /// hears to close the epic with set_task done, whose answer says what to
    /// clean up, as a task's holder does (task 358), and the epic stays open
    /// until it does; there is no next stage to go on to.
    func testAcceptOnAnEpicsLastStageTellsTheLeadToCloseIt() async throws {
        let desk = try await epicDesk(
            [
                "title": "Эпик", "session": a.holder, "workflow": "1", "stage": "summary",
                "entered": "plan, work, summary", "at_gate": "summary", "wait": "2",
            ],
            ["title": "a", "status": "done", "workflow": "1"])

        let index = try await desk.apply(
            .acceptStage(number: 1, stage: "summary", since: 2, workflow: workflow))

        XCTAssertNotNil(index.item(1), "the epic stays open for its lead to close")
        let epic = doc("1-epik/epic.md")
        XCTAssertNil(epic.atGate)
        XCTAssertNil(epic.closed)
        XCTAssertEqual(notes(epic).last, "stage summary accepted by owner")
        let told = await desk.lastEvents
        XCTAssertEqual(told.map(\.session), [a.holder])
        let text = try XCTUnwrap(told.first?.text)
        XCTAssertFalse(text.contains("set_stage"), text)
        XCTAssertFalse(text.contains("next stage"), text)
        XCTAssertFalse(text.contains("the owner closes the epic"), text)
        XCTAssertTrue(text.contains("epic 1 \"Эпик\""), text)
        XCTAssertFalse(text.contains("Clean up after yourself"), text)
        XCTAssertTrue(text.contains("close it with set_task done; its answer says what to clean up"), text)
        XCTAssertTrue(text.contains("do not end, clear or leave it"), text)
    }

    // MARK: The epic's summary and its close (task 233)

    /// A workflow as the owner's of epic #105: the text of a task's close
    /// runs /end.
    private var endingWorkflow: TrackerWorkflowChoice {
        let text = """
            # Task

            ## Build {id: build}
            Build it.

            ## Acceptance {id: acceptance, gate}
            Hand it over.

            ## Done {on: done}
            Убери за собой. Запусти /end.

            # Epic

            ## Plan {id: plan, gate}
            Plan the epic.

            ## Work {id: work}
            Work.

            ## Summary {id: summary, gate}
            Sum up.

            ## Done {on: done}
            EPIC-DONE-TEXT
            """
        guard case let .success(parsed) = TrackerWorkflow.parse(text) else {
            fatalError("the test workflow does not parse")
        }
        return TrackerWorkflowChoice(workflow: parsed, origin: .project, files: [], standardIsNewer: false)
    }

    /// The epic of case #105, led by `a` and waiting at its summary, with
    /// [two] its task 2 and [three] its task 3.
    private func summaryDesk(
        _ two: KeyValuePairs<String, String>, _ three: KeyValuePairs<String, String>? = nil,
        isLive: @escaping @Sendable (String) -> Bool = { _ in true }
    ) async throws -> TrackerDesk {
        try await epicDesk(
            [
                "title": "Эпик", "session": a.holder, "workflow": "1", "stage": "summary",
                "entered": "plan, work, summary", "at_gate": "summary", "wait": "2",
            ],
            two, three, isLive: isLive)
    }

    // Task 233, the case of epic #105: the lead closes the epic's last task
    // on the owner's word while the epic waits at its summary, and the
    // text of the task's close, the user's own, says to run a skill that
    // ends the session. The answer says the epic is still the lead's work,
    // that the work ends with its close, and that no command or skill
    // ending or clearing the session is run or offered while it is open,
    // whatever the text says.
    func testTheLastTaskClosedAtTheEpicsSummaryForbidsEndingTheSession() async throws {
        let desk = try await summaryDesk([
            "title": "a", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "acceptance", "entered": "build, acceptance",
        ])
        let handed = try await desk.apply(
            .agentStatus(
                number: 2, by: a, status: .review, slug: nil, expecting: nil, workflow: endingWorkflow))
        let wait = try XCTUnwrap(handed.item(2)?.waitSince)
        _ = try await desk.apply(
            .acceptStage(number: 2, stage: "acceptance", since: wait, workflow: endingWorkflow))

        let write = try await desk.applyingForAgent(
            .agentStatus(number: 2, by: a, status: .done, slug: nil, expecting: nil, workflow: endingWorkflow),
            number: 2)

        let event = try XCTUnwrap(write.events.first)
        XCTAssertEqual(event.session, a.holder)
        XCTAssertTrue(
            event.text.hasSuffix(
                otherWork("epic 1 \"Эпик\" (stage summary)", closed: "task", 2)
                    + "\n\nУбери за собой. Запусти /end."),
            event.text)
        XCTAssertTrue(event.text.contains("Your work here ends when that work is closed, not before"), event.text)
        XCTAssertTrue(event.text.contains("do not run or offer the owner a command or skill that ends"), event.text)
        XCTAssertTrue(event.text.contains("clean up only after task 2"), event.text)
        XCTAssertNotNil(write.index.item(1), "the epic is still open")
    }

    // Task 233: the owner accepts the summary with Accept, and the lead
    // closes the epic itself with set_task done: the epic and its
    // tasks waiting on review close and go into the archive, and the lead
    // hears the text of the epic's close, its work over.
    func testTheLeadClosesTheEpicAfterTheOwnersAcceptOnItsSummary() async throws {
        let desk = try await summaryDesk(
            ["title": "a", "status": "done", "workflow": "1"],
            [
                "title": "b", "status": "review", "session": a.holder, "workflow": "1",
                "stage": "acceptance", "entered": "acceptance",
            ])
        _ = try await desk.apply(.acceptStage(number: 1, stage: "summary", since: 2, workflow: workflow))

        let write = try await desk.applyingForAgent(status(1, .done), number: 1)

        XCTAssertNil(write.index.item(1))
        XCTAssertNil(write.index.item(3))
        XCTAssertEqual(write.index.archive?.row(1)?.status, .closed)
        XCTAssertEqual(write.index.archive?.row(3)?.status, .done)
        let epic = TrackerFormat.parse(archived(write.index, 1, "epic.md"))
        XCTAssertEqual(notes(epic).suffix(2), ["stage summary accepted by owner", "done by a"])
        XCTAssertNotNil(epic.closed)
        let three = TrackerFormat.parse(archived(write.index, 3, "task.md"))
        XCTAssertTrue(notes(three).contains("closed with epic 1"), "\(notes(three))")
        let told = try XCTUnwrap(write.events.first { $0.number == 1 })
        XCTAssertEqual(told.session, a.holder)
        XCTAssertTrue(told.text.contains("epic 1 \"Эпик\" is closed"), told.text)
        XCTAssertTrue(told.text.hasSuffix("\n\nEPIC-DONE-TEXT"), told.text)
        XCTAssertFalse(told.text.contains("other work"), told.text)
    }

    // Task 233: the owner's words in the epic's feed accept its summary as
    // their Accept does, said to the epic (a comment naming no task while
    // no task of it waits on review) or naming it: the lead closes it on
    // them, the note quoting them.
    func testTheLeadClosesTheEpicOnTheOwnersWordsOnItsSummary() async throws {
        let desk = try await epicDesk(
            ["title": "Эпик", "session": a.holder, "workflow": "1", "stage": "work", "entered": "plan, work"],
            ["title": "a", "status": "done", "workflow": "1"])
        _ = try await desk.apply(stage(1, "summary"))
        _ = try await desk.apply(status(1, .review))
        XCTAssertEqual(doc("1-epik/epic.md").atGate, "summary")
        let index = await desk.index()
        XCTAssertTrue(TrackerDesk.waitsOnWords(try XCTUnwrap(index.item(1)), in: workflow))
        _ = try await desk.apply(.comment(number: 1, text: "Хорошо вышло. Эпик принимаю", images: [], workflow: workflow))
        XCTAssertEqual(doc("1-epik/epic.md").addressed.values.sorted(), [1])

        let write = try await desk.applyingForAgent(status(1, .done), number: 1)

        XCTAssertEqual(write.index.archive?.row(1)?.status, .closed)
        let epic = TrackerFormat.parse(archived(write.index, 1, "epic.md"))
        XCTAssertEqual(notes(epic).last, "done by a on the owner's word: Хорошо вышло. Эпик принимаю")
    }

    // Task 233: the owner's words in the lead's console naming the epic
    // and its summary's name («#1 summary принимаю») accept it too.
    func testTheOwnersWordsNamingTheEpicsSummaryLetTheLeadCloseIt() async throws {
        let desk = try await summaryDesk(["title": "a", "status": "done", "workflow": "1"])
        write("1-epik/epic.md", item(
            [
                "title": "Эпик", "session": a.holder, "workflow": "1", "stage": "summary",
                "entered": "plan, work, summary", "at_gate": "summary", "wait": "2",
            ],
            feed: "\n## 2026-11-19 15:39 · note\nat gate summary by a\n"))
        await desk.rescan()
        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "#1 summary принимаю", addressee: 0))

        let index = try await desk.apply(status(1, .done))

        XCTAssertEqual(index.archive?.row(1)?.status, .closed)
    }

    // Task 233: the lead closes the epic only on the owner's verdict on its
    // summary, and only its lead does: off the last stage, with no word
    // since the handing over, with words that do not accept, with a task
    // not finished or as another session, nothing is written.
    func testTheLeadClosesTheEpicOnlyOnTheOwnersVerdictOnItsSummary() async throws {
        let desk = try await epicDesk(
            ["title": "Эпик", "session": a.holder, "workflow": "1", "stage": "work", "entered": "plan, work"],
            ["title": "a", "status": "done", "workflow": "1"],
            ["title": "b", "status": "open", "workflow": "1"])
        var before = snapshot()
        var refused = await refusal { try await desk.apply(self.status(1, .done)) }
        XCTAssertEqual(refused?.routeFailureCode, "tracker_stage_not_last")
        XCTAssertTrue(refused?.routeFailureMessage.hasPrefix("Epic 1 ") ?? false, "\(String(describing: refused))")
        XCTAssertEqual(snapshot(), before)

        _ = try await desk.apply(stage(1, "summary"))
        before = snapshot()
        refused = await refusal { try await desk.apply(self.status(1, .done)) }
        XCTAssertEqual(refused?.routeFailureCode, "tracker_gate", "not handed over")
        XCTAssertEqual(snapshot(), before)

        _ = try await desk.apply(status(1, .review))
        before = snapshot()
        refused = await refusal { try await desk.apply(self.status(1, .done)) }
        XCTAssertEqual(refused?.routeFailureCode, "tracker_gate", "the owner has said nothing")
        XCTAssertTrue(refused?.routeFailureMessage.contains("«#1 эпик принимаю»") ?? false, "\(String(describing: refused))")
        // The close comes first, the cleaning up after it (task 358).
        XCTAssertTrue(
            refused?.routeFailureMessage.contains(
                "set_task done on the epic, whose answer says what to clean up") ?? false,
            "\(String(describing: refused))")
        XCTAssertFalse(
            refused?.routeFailureMessage.contains("clean up after yourself") ?? true, "\(String(describing: refused))")

        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "#1 подожди", addressee: 0))
        before = snapshot()
        refused = await refusal { try await desk.apply(self.status(1, .done)) }
        XCTAssertEqual(refused?.routeFailureCode, "tracker_no_accept")
        XCTAssertEqual(snapshot(), before)

        _ = try await desk.apply(.ownerSaid(number: 1, holder: a.holder, text: "#1 эпик принимаю", addressee: 0))
        before = snapshot()
        refused = await refusal { try await desk.apply(self.status(1, .done, by: self.b)) }
        XCTAssertEqual(refused, .notHeld(1), "only its lead")
        refused = await refusal { try await desk.apply(self.status(1, .done)) }
        XCTAssertEqual(refused, .epicNotFinished(1, 1))
        XCTAssertEqual(snapshot(), before)
    }

    // Task 233: with no live lead, the owner's Accept on the summary closes
    // the epic at once, with its tasks waiting on review.
    func testAcceptOnTheSummaryWithNoLiveLeadClosesTheEpic() async throws {
        let desk = try await summaryDesk(
            ["title": "a", "status": "done", "workflow": "1"],
            [
                "title": "b", "status": "review", "session": b.holder, "workflow": "1",
                "stage": "acceptance", "entered": "acceptance",
            ],
            isLive: { _ in false })

        let index = try await desk.apply(.acceptStage(number: 1, stage: "summary", since: 2, workflow: workflow))

        XCTAssertNil(index.item(1))
        XCTAssertEqual(index.archive?.row(1)?.status, .closed)
        XCTAssertEqual(index.archive?.row(3)?.status, .done)
        let epic = TrackerFormat.parse(archived(index, 1, "epic.md"))
        XCTAssertEqual(
            notes(epic).suffix(3), ["stage summary accepted by owner", "closed by the owner", "EPIC-DONE-TEXT"])
    }

    /// [summaryDesk] with the epic handed over at its summary by its lead,
    /// none of whose sessions is live.
    private func handedSummaryDesk(
        _ two: KeyValuePairs<String, String>, _ three: KeyValuePairs<String, String>? = nil
    ) async throws -> TrackerDesk {
        let desk = try await summaryDesk(two, three, isLive: { _ in false })
        write("1-epik/epic.md", item(
            [
                "title": "Эпик", "session": a.holder, "workflow": "1", "stage": "summary",
                "entered": "plan, work, summary", "at_gate": "summary", "wait": "2",
            ],
            feed: "\n## 2026-11-19 15:39 · note\nat gate summary by a\n"))
        await desk.rescan()
        return desk
    }

    // Task 233, the first review's P2: with no live lead, the owner's
    // phrase on the summary closes the epic as their Accept does, with its
    // tasks waiting on review: a comment in the epic's feed.
    func testTheOwnersPhraseOnTheSummaryWithNoLiveLeadClosesTheEpic() async throws {
        try await phraseClosesTheEpicWithNoLiveLead(
            .comment(number: 1, text: "#1 эпик принимаю", images: [], workflow: workflow))
    }

    // The same, the words typed into the lead's console.
    func testTheOwnersPhraseTypedOnTheSummaryWithNoLiveLeadClosesTheEpic() async throws {
        try await phraseClosesTheEpicWithNoLiveLead(
            .ownerSaid(number: 1, holder: a.holder, text: "#1 эпик принимаю", addressee: 0, workflow: workflow))
    }

    private func phraseClosesTheEpicWithNoLiveLead(_ change: TrackerChange) async throws {
        let desk = try await handedSummaryDesk(
            ["title": "a", "status": "done", "workflow": "1"],
            [
                "title": "b", "status": "review", "session": b.holder, "workflow": "1",
                "stage": "acceptance", "entered": "acceptance",
            ])

        let index = try await desk.apply(change)

        XCTAssertNil(index.item(1))
        XCTAssertNil(index.item(3))
        XCTAssertEqual(index.archive?.row(1)?.status, .closed)
        XCTAssertEqual(index.archive?.row(3)?.status, .done)
        let epic = TrackerFormat.parse(archived(index, 1, "epic.md"))
        XCTAssertEqual(
            epic.entries.last { $0.author == "owner" }?.text.trimmingCharacters(in: .whitespacesAndNewlines),
            "#1 эпик принимаю")
        XCTAssertTrue(notes(epic).contains("closed by the owner"), "\(notes(epic))")
    }

    // Task 233, the first review's P2: refused as the owner's close is, a
    // task of the epic not finished, the phrase stays in the feed and the
    // epic open.
    func testTheOwnersPhraseOnTheSummaryWithNoLiveLeadKeepsAnUnfinishedEpicOpen() async throws {
        let desk = try await handedSummaryDesk(["title": "a", "status": "open", "workflow": "1"])

        let index = try await desk.apply(.comment(number: 1, text: "#1 эпик принимаю", images: [], workflow: workflow))

        XCTAssertNotNil(index.item(1))
        XCTAssertEqual(
            doc("1-epik/epic.md").entries.last?.text.trimmingCharacters(in: .whitespacesAndNewlines),
            "#1 эпик принимаю")
        XCTAssertEqual(doc("1-epik/epic.md").atGate, "summary")
    }

    // Task 233, the second review's P2: a verdict refused while a task of
    // the epic was at work is no verdict once the task is on review: a
    // later word of the owner's in the epic's feed or the lead's console
    // closes nothing unless it accepts the summary itself.
    func testARefusedVerdictIsNotTakenUpByTheOwnersNextWordsToATaskInTheFeed() async throws {
        try await staleVerdictClosesNothing(typed: false, "#2 переделай")
    }

    func testARefusedVerdictIsNotTakenUpByTheOwnersNextWordsInTheFeed() async throws {
        try await staleVerdictClosesNothing(typed: false, "пока не закрывай эпик")
    }

    func testARefusedVerdictIsNotTakenUpByTheOwnersAcceptanceOfATaskInTheFeed() async throws {
        try await staleVerdictClosesNothing(typed: false, "#2 задачу принимаю")
    }

    func testARefusedVerdictIsNotTakenUpByTheOwnersNextWordsInTheConsole() async throws {
        try await staleVerdictClosesNothing(typed: true, "#2 переделай")
    }

    func testARefusedVerdictIsNotTakenUpByTheOwnersWordsNamingNoneInTheConsole() async throws {
        try await staleVerdictClosesNothing(typed: true, "пока не закрывай эпик")
    }

    private func staleVerdictClosesNothing(typed: Bool, _ next: String) async throws {
        let desk = try await handedSummaryDesk(["title": "a", "status": "working", "workflow": "1"])
        func said(_ text: String) -> TrackerChange {
            typed
                ? .ownerSaid(number: 1, holder: a.holder, text: text, addressee: nil, workflow: workflow)
                : .comment(number: 1, text: text, images: [], workflow: workflow)
        }
        var index = try await desk.apply(said("#1 эпик принимаю"))
        XCTAssertNotNil(index.item(1), "a task at work: refused")
        write("1-epik/2-a/task.md", item(["title": "a", "status": "review", "workflow": "1"]))
        await desk.rescan()

        index = try await desk.apply(said(next))

        XCTAssertNotNil(index.item(1), "the epic stays open: \(next)")
        XCTAssertEqual(index.item(2)?.status, .review, next)
        XCTAssertNil(index.archive?.row(2), next)
        XCTAssertEqual(doc("1-epik/epic.md").atGate, "summary", next)
    }

    // Words that do not accept close nothing.
    func testTheOwnersWordsNotAcceptingTheSummaryWithNoLiveLeadKeepTheEpicOpen() async throws {
        let desk = try await handedSummaryDesk(["title": "a", "status": "done", "workflow": "1"])

        let index = try await desk.apply(.comment(number: 1, text: "#1 подожди", images: [], workflow: workflow))

        XCTAssertNotNil(index.item(1))
        XCTAssertEqual(doc("1-epik/epic.md").atGate, "summary")
    }

    // Task 233: with a task of the epic not finished, the owner's Accept
    // on the summary with no live lead is refused as their close is, and
    // writes nothing.
    func testAcceptOnTheSummaryWithNoLiveLeadKeepsAnUnfinishedEpicOpen() async throws {
        let desk = try await summaryDesk(
            ["title": "a", "status": "open", "workflow": "1"], isLive: { _ in false })
        let before = snapshot()

        let refused = await refusal {
            try await desk.apply(.acceptStage(number: 1, stage: "summary", since: 2, workflow: self.workflow))
        }

        XCTAssertEqual(refused, .epicNotFinished(1, 1))
        XCTAssertEqual(snapshot(), before)
    }

    // Task 233: the epic's summary is a gate the owner's words pass, and
    // the phrase that accepts it names the epic.
    func testTheEpicsSummaryWaitsOnTheOwnersWords() async throws {
        let desk = try await summaryDesk(["title": "a", "status": "done", "workflow": "1"])
        let index = await desk.index()
        let epic = try XCTUnwrap(index.item(1))
        XCTAssertTrue(TrackerDesk.waitsOnWords(epic, in: workflow))
        XCTAssertEqual(
            TrackerDesk.acceptPhrase(epic, stage: "summary", workflow: workflow, language: .ru), "#1 эпик принимаю")
    }

    /// M9: the session the last stage's "Accept" goes to has not read the
    /// text of done yet: it comes in the answer to set_task done. The event
    /// says so, not "as its workflow says".
    func testAcceptOnATasksLastStageSaysTheAnswerToDoneSaysWhatToCleanUp() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1",
            "stage": "acceptance", "entered": "acceptance",
        ])
        let index = try await desk.apply(status(1, .review))
        let wait = try XCTUnwrap(index.item(1)?.waitSince)

        _ = try await desk.apply(
            .acceptStage(number: 1, stage: "acceptance", since: wait, workflow: workflow))

        let told = await desk.lastEvents
        let text = try XCTUnwrap(told.first?.text)
        XCTAssertTrue(text.contains("close it with set_task done"), text)
        XCTAssertTrue(text.contains("its answer says what to clean up"), text)
        XCTAssertFalse(text.contains("as its workflow says"), text)
    }

    /// M3: "Return" tells the task's live holder, else its epic's live lead,
    /// as "Accept" does: a task whose holder is gone is the lead's to move.
    func testReturnOnATaskWithAGoneHolderTellsTheLiveLead() async throws {
        let gone = b.holder
        let desk = try await epicDesk(
            ["title": "Эпик", "session": a.holder, "workflow": "1", "stage": "work"],
            [
                "title": "a", "status": "review", "session": b.holder, "workflow": "1",
                "stage": "verify", "entered": "build, verify",
                "skipped": "requirements, design, plan", "wait": "1",
            ],
            isLive: { $0 != gone })

        _ = try await desk.apply(
            .returnToStage(number: 2, stage: "build", text: nil, workflow: workflow))

        let told = await desk.lastEvents
        XCTAssertEqual(told.map(\.session), [a.holder])
        XCTAssertTrue(told.first?.text.contains("RETURNED-TEXT") == true)
        // Told to a live session, the text is not left in the feed besides.
        XCTAssertFalse(notes(doc("1-epik/2-a/task.md")).contains("RETURNED-TEXT"))
    }

    /// M1: set_stage on a task on review that is on no stage yet: there is
    /// no stage to step back to, and the refusal says so rather than
    /// telling the session to call set_stage.
    func testSetStageOnReviewWithNoStageSaysThereIsNoWayBack() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "review", "session": a.holder, "workflow": "1", "wait": "1",
        ])
        let before = snapshot()

        let refused = await refusal { try await desk.apply(self.stage(1, "design", skip: "asked")) }

        XCTAssertEqual(refused, .noWayBack(1, ""))
        XCTAssertEqual(refused?.routeFailureCode, "tracker_gate")
        let message = refused?.routeFailureMessage ?? ""
        XCTAssertFalse(message.contains("set_stage first"), message)
        XCTAssertTrue(message.contains("no stage yet"), message)
        XCTAssertEqual(snapshot(), before)
    }

    /// The owner's word 2026-12-10: set_stage to the stage the item waits
    /// on withdraws the handing over, as a step back does, and the item is
    /// at work there again: what the owner asks to redo at a gate (the
    /// trial above all) is redone on it, not by way of an earlier stage.
    /// The acceptance goes with the wait, the wait number stays, and a
    /// forward step from the first stage while it waits still has no way
    /// back to offer.
    func testSetStageToTheStageItWaitsOnWithdrawsTheHandingOver() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "review", "session": a.holder, "workflow": "1",
            "stage": "design", "entered": "design", "skipped": "requirements", "wait": "1",
            "accepted": "requirements",
        ])
        _ = try await desk.apply(stage(1, "design"))
        var task = doc("1-zadacha/task.md")
        XCTAssertEqual(task.status, .working)
        XCTAssertEqual(task.stage, "design")
        XCTAssertEqual(task.entered, ["design"])
        XCTAssertEqual(task.skipped, ["requirements"])
        XCTAssertNil(task.accepted)
        XCTAssertEqual(task.wait, 1)
        XCTAssertEqual(notes(task).last, "review withdrawn by a")
        // At work, the same step again is nothing, as before.
        let before = snapshot()
        _ = try await desk.apply(stage(1, "design"))
        XCTAssertEqual(snapshot(), before)
        // Handed over again, it goes on only once the owner accepts.
        _ = try await desk.apply(status(1, .review))
        let refused = await refusal { try await desk.apply(self.stage(1, "plan", skip: "x")) }
        XCTAssertEqual(refused, .gate(1, "design"))
        task = doc("1-zadacha/task.md")
        XCTAssertEqual(task.status, .review)

        // On the first stage too.
        _ = try await desk.apply(.addTask(epic: nil, title: "Second", body: nil, after: nil))
        write(
            "2-second/task.md",
            item([
                "title": "v", "status": "review", "session": a.holder, "workflow": "1",
                "stage": "requirements", "entered": "requirements", "wait": "1",
            ]))
        await desk.rescan()
        let held = snapshot()
        let ahead = await refusal { try await desk.apply(self.stage(2, "design")) }
        XCTAssertEqual(ahead, .noWayBack(2, "requirements"))
        XCTAssertEqual(snapshot(), held)
        let message = ahead?.routeFailureMessage ?? ""
        XCTAssertTrue(message.contains("set_stage to requirements"), message)
        _ = try await desk.apply(stage(2, "requirements"))
        XCTAssertEqual(doc("2-second/task.md").status, .working)
        XCTAssertEqual(notes(doc("2-second/task.md")).last, "review withdrawn by a")
        let advice = SaqlumeTools.advice(for: "tracker_gate") ?? ""
        XCTAssertTrue(advice.contains("set_stage to the gate a task or an epic waits on"), advice)

        // Not on the last stage: a redo there goes back, so the review and
        // the checks come again after it (the review of 2026-12-10, round 2).
        _ = try await desk.apply(.addTask(epic: nil, title: "Third", body: nil, after: nil))
        write(
            "3-third/task.md",
            item([
                "title": "w", "status": "review", "session": a.holder, "workflow": "1",
                "stage": "acceptance", "entered": "build, review, verify, acceptance",
                "skipped": "requirements, design, plan, trial", "wait": "1",
            ]))
        await desk.rescan()
        let last = snapshot()
        let onLast = await refusal { try await desk.apply(self.stage(3, "acceptance")) }
        XCTAssertEqual(onLast, .gate(3, "acceptance"))
        XCTAssertEqual(snapshot(), last)
    }

    /// The same for the epic: at its first gate, set_stage to it withdraws
    /// at_gate; ahead there is no way back to offer.
    func testAnEpicAtItsGateTakesItBackBySetStageToIt() async throws {
        let desk = try await epicDesk(
            [
                "title": "Эпик", "session": a.holder, "workflow": "1", "stage": "plan",
                "entered": "plan", "at_gate": "plan", "wait": "1",
            ],
            ["title": "a", "status": "open", "workflow": "1"])
        let before = snapshot()
        let refused = await refusal { try await desk.apply(self.stage(1, "work")) }
        XCTAssertEqual(refused, .noWayBack(1, "plan", kind: .epic))
        XCTAssertEqual(snapshot(), before)
        _ = try await desk.apply(stage(1, "plan"))
        let epic = doc("1-epik/epic.md")
        XCTAssertNil(epic.atGate)
        XCTAssertEqual(epic.stage, "plan")
        XCTAssertEqual(notes(epic).last, "review withdrawn by a")
    }

    /// M2: an at_gate on a key that is no longer a gate of the workflow
    /// (the file changed) holds nothing, and the next step drops it
    /// (design, "Файл сменили посреди работы").
    func testAnAtGateOnAKeyNoLongerAGateHoldsNothing() async throws {
        let desk = try await epicDesk(
            [
                "title": "Эпик", "session": a.holder, "workflow": "1", "stage": "work",
                "entered": "plan, work", "at_gate": "work", "wait": "1",
            ],
            ["title": "a", "status": "open", "workflow": "1"])

        _ = try await desk.apply(stage(1, "summary"))

        let epic = doc("1-epik/epic.md")
        XCTAssertEqual(epic.stage, "summary")
        XCTAssertNil(epic.value("at_gate"))
    }

    /// The owner's word of 2026-12-03: an epic handed in at a gate the file
    /// then made no gate still waits for the owner, as a task on review at
    /// such a stage does, and "Accept stage" lets its lead go on.
    func testTheOwnerStillAcceptsAnEpicWaitingAtAKeyNoLongerAGate() async throws {
        let desk = try await epicDesk(
            [
                "title": "Эпик", "session": a.holder, "workflow": "1", "stage": "work",
                "entered": "plan, work", "at_gate": "work", "wait": "1",
            ],
            ["title": "a", "status": "open", "workflow": "1"])

        let index = try await desk.apply(
            .acceptStage(number: 1, stage: "work", since: 1, workflow: workflow))

        let epic = doc("1-epik/epic.md")
        XCTAssertNil(epic.atGate)
        XCTAssertEqual(epic.accepted, "work")
        XCTAssertEqual(notes(epic).last, "stage work accepted by owner")
        XCTAssertNil(index.item(1)?.waitSince)
        let told = await desk.lastEvents
        XCTAssertEqual(told.map(\.session), [a.holder])
    }

    /// AcceptEndsTheWait with task 104: a task handed over on a stage its
    /// cycle no longer has (its type took the stage out, or the file
    /// changed) still waits for the owner, and "Accept stage" lets it go on
    /// as at an intermediate gate, not stale with the button left.
    func testTheOwnerAcceptsATaskWaitingOnAStageItsCycleLacks() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "review", "session": a.holder, "workflow": "1",
            "stage": "sketch", "entered": "sketch", "wait": "1",
        ])

        _ = try await desk.apply(
            .acceptStage(number: 1, stage: "sketch", since: 1, workflow: workflow))

        let task = doc("1-zadacha/task.md")
        XCTAssertEqual(task.status, .working)
        XCTAssertEqual(task.accepted, "sketch")
        XCTAssertEqual(notes(task).last, "stage sketch accepted by owner")
        let told = await desk.lastEvents
        XCTAssertEqual(told.map(\.session), [a.holder])
    }

    /// AutoNoMiddleWait with task 104: a change to auto lets a task waiting
    /// on a stage its cycle lacks go on, as at an intermediate gate; once its
    /// type gives the stage back, it would wait at a gate auto passes.
    func testAutoLetsGoOfATaskWaitingOnAStageItsCycleLacks() async throws {
        let desk = try await taskDesk([
            "title": "z", "status": "review", "session": a.holder, "workflow": "1",
            "stage": "sketch", "entered": "sketch", "wait": "1",
        ])

        _ = try await desk.apply(.setMode(number: 1, mode: .auto, workflow: workflow))

        let task = doc("1-zadacha/task.md")
        XCTAssertEqual(task.status, .working)
        XCTAssertEqual(notes(task).last, "gate sketch passed: mode auto")
    }

    /// M2 with the ledger's task 5 deferred 7: the lead letting the epic go
    /// itself leaves nobody waiting at the gate, as the owner's release
    /// does (design, "Эпик и выпуск у ворот": the epic's release drops it).
    func testTheLeadLettingTheEpicGoDropsAtGate() async throws {
        let desk = try await epicDesk(
            [
                "title": "Эпик", "session": a.holder, "workflow": "1", "stage": "plan",
                "entered": "plan", "at_gate": "plan", "wait": "1",
            ],
            ["title": "a", "status": "open", "workflow": "1"])

        let index = try await desk.apply(status(1, .open))

        let epic = doc("1-epik/epic.md")
        XCTAssertNil(epic.session)
        XCTAssertNil(epic.value("at_gate"))
        XCTAssertEqual(epic.stage, "plan")
        XCTAssertNil(index.item(1)?.waitSince)
    }

    // MARK: Stages by type (task 104)

    /// Design is no bug's, verify no debt's; build has a text for bugs.
    private static let typedChoice: TrackerWorkflowChoice = {
        let text = """
            # Task
            ## Requirements {id: requirements}
            ## Design {id: design, optional, except: bug}
            Design it.
            ## Build {id: build}
            Build it.
            ### Bug {type: bug}
            Red first.
            ## Verify {id: verify, except: debt}
            ## Trial {id: trial, optional}
            ## Acceptance {id: acceptance, gate}
            # Epic
            ## Work {id: work}
            """
        guard case let .success(parsed) = TrackerWorkflow.parse(text) else {
            fatalError("the typed workflow does not parse")
        }
        return TrackerWorkflowChoice(
            workflow: parsed, origin: .project, files: [], standardIsNewer: false)
    }()

    private var typed: TrackerWorkflowChoice { Self.typedChoice }

    private func typedStage(_ number: Int, _ key: String, skip: String? = nil) -> TrackerChange {
        .agentStage(
            number: number, by: a, stage: key, skip: skip, workflow: typed, expecting: nil)
    }

    /// A bug goes by its cycle: design is not in it, so the step over it
    /// needs no reason and the stage cannot be set; a feature's step over
    /// the same design does. The session reads build's text with the bug's.
    func testABugGoesWithoutTheStagesItsTypeLeavesOut() async throws {
        let desk = try await taskDesk([
            "title": "z", "type": "feature", "status": "working", "session": a.holder,
            "workflow": "1", "stage": "requirements", "entered": "requirements",
        ])
        // A feature needs a reason to pass design over.
        let skip = await refusal { try await desk.apply(self.typedStage(1, "build")) }
        XCTAssertEqual(skip, .stageSkip(1, "design"))
        _ = try await desk.apply(.setType(number: 1, type: .bug))

        let refused = await refusal { try await desk.apply(self.typedStage(1, "design")) }
        XCTAssertEqual(refused, .noSuchStage(1, "design"))

        let index = try await desk.apply(typedStage(1, "build"))

        XCTAssertEqual(doc("1-zadacha/task.md").stage, "build")
        XCTAssertEqual(doc("1-zadacha/task.md").skipped, [])
        let item = try XCTUnwrap(index.item(1))
        let fields = LiveHelperDaemon.stageFields(of: item, by: typed)
        XCTAssertEqual(fields["stage_text"], .string("Build it.\n\nRed first."))
        guard case .array(let stages)? = fields["stages"] else { return XCTFail("no stages") }
        XCTAssertEqual(
            stages.compactMap { stage -> String? in
                guard case .object(let marks) = stage, case .string(let id)? = marks["id"] else {
                    return nil
                }
                return id
            },
            ["requirements", "build", "verify", "trial", "acceptance"])

        // An archived bug answers by the cycle its row keeps, design and all,
        // as the window draws it (review of task 104, finding 3).
        let went = ["requirements", "design", "build", "acceptance"].map {
            TrackerArchiveStage(id: $0, name: $0, gate: false, optional: false)
        }
        guard
            case .array(let kept)? = LiveHelperDaemon.stageFields(
                of: item, by: typed, texts: false, went: went)["stages"]
        else { return XCTFail("no stages") }
        XCTAssertEqual(
            kept.compactMap { stage -> String? in
                guard case .object(let marks) = stage, case .string(let id)? = marks["id"] else {
                    return nil
                }
                return id
            },
            ["requirements", "design", "build", "acceptance"])

        // The window gets the common cycle and the types each stage is not for.
        guard case .object(let summary) = LiveHelperDaemon.workflowSummary(typed),
            case .object(let cycles)? = summary["cycles"],
            case .array(let task)? = cycles["task"],
            case .object(let design)? = task.dropFirst().first
        else { return XCTFail("no summary") }
        XCTAssertEqual(task.count, 6)
        XCTAssertEqual(design["except"], .array([.string("bug")]))
        XCTAssertNil(task.first.flatMap { stage -> JSONValue? in
            guard case .object(let marks) = stage else { return nil }
            return marks["except"]
        })
    }

    /// The type changes at any moment, and the task goes by the new type's
    /// cycle at once: a debt past build is on trial without verify; made a
    /// feature, verify is behind it and never gone through, and the step on
    /// is refused until the task goes back through it.
    func testANewTypeTakesItsStagesAtOnce() async throws {
        let desk = try await taskDesk([
            "title": "z", "type": "debt", "status": "working", "session": a.holder,
            "workflow": "1", "stage": "build", "entered": "requirements, build",
        ])
        _ = try await desk.apply(typedStage(1, "trial"))
        XCTAssertEqual(doc("1-zadacha/task.md").stage, "trial")

        _ = try await desk.apply(.setType(number: 1, type: .feature))

        let missed = await refusal { try await desk.apply(self.typedStage(1, "acceptance")) }
        XCTAssertEqual(missed, .stageMissed(1, "verify"))
        _ = try await desk.apply(typedStage(1, "verify"))
        _ = try await desk.apply(typedStage(1, "trial"))
        _ = try await desk.apply(typedStage(1, "acceptance"))
        XCTAssertEqual(doc("1-zadacha/task.md").stage, "acceptance")
    }

    // MARK: Deferred (task 76)

    // DeferredHeldByNobody: no call of a session's takes or moves a
    // deferred task; its feed stays open to a post.
    func testASessionLeavesADeferredTaskAlone() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addTask(epic: nil, title: "a", body: nil, after: nil))
        write("1-a/task.md", item(
            ["title": "a", "status": "deferred", "workflow": "1", "stage": "design", "entered": "design"]))
        await desk.rescan()
        let before = snapshot()

        // Done and deferred too, before the stages or the owner's approval
        // say otherwise (review of task 76, finding 2 of the helper's side).
        for change in [
            status(1, .working), status(1, .review), status(1, .open), status(1, .done), status(1, .deferred),
            stage(1, "build"),
        ] {
            let refused = await refusal { try await desk.apply(change) }
            XCTAssertEqual(refused, .deferred(1), "\(change)")
            XCTAssertEqual(refused?.routeFailureCode, "tracker_deferred")
        }
        XCTAssertEqual(snapshot(), before)

        _ = try await desk.apply(.post(number: 1, by: a, text: "Noted."))
        XCTAssertEqual(doc("1-a/task.md").status, .deferred)
        XCTAssertNil(doc("1-a/task.md").session)
    }

    // The lead moves a task of its epic nobody holds, never a deferred one.
    func testTheLeadCannotMoveADeferredTaskOfItsEpic() async throws {
        let desk = try await epicDesk(
            ["title": "Эпик", "session": a.holder, "workflow": "1", "stage": "work", "entered": "work"],
            ["title": "a", "status": "deferred", "workflow": "1", "stage": "design", "entered": "design"])

        let refused = await refusal { try await desk.apply(self.stage(2, "build")) }

        XCTAssertEqual(refused, .deferred(2))
    }

    // MARK: A closed item's stages (task 122)

    /// The stages a session's answer gives [item], each as `<id> <state>`.
    private func marks(_ item: TrackerItem) -> [String] {
        guard case let .array(stages)? = LiveHelperDaemon.stageFields(of: item, by: workflow)["stages"]
        else { return [] }
        return stages.compactMap { stage in
            guard case let .object(fields) = stage, case let .string(id)? = fields["id"],
                  case let .string(state)? = fields["state"] else { return nil }
            return id + " " + state
        }
    }

    private func taskOnAcceptance(
        _ status: TrackerStatus, closed: String? = "2026-12-05 15:00"
    ) -> TrackerItem {
        TrackerItem(
            number: 1, folder: "1-a", isEpic: false, epic: nil, title: "a", status: status, order: 1,
            created: nil, closed: closed, entries: 0, images: 0,
            headerBroken: false, duplicate: false, session: nil, mode: .interactive,
            stage: "acceptance", entered: ["requirements", "build", "verify", "acceptance"],
            skipped: ["design", "plan"])
    }

    // «в выполненных задач этап приёмки выделен жирным, будто он до сих пор
    // выполняется»: the stage a done task closed on is passed, the one a
    // dropped task stopped on ahead; one on review is still current. A
    // task is done by its status, with a closing stamp or without: the desk
    // archives it by the status alone.
    func testAClosedTaskHasNoCurrentStage() {
        let before = ["requirements passed", "design skipped", "plan skipped", "build passed", "verify passed"]

        XCTAssertEqual(marks(taskOnAcceptance(.done)), before + ["acceptance passed"])
        XCTAssertEqual(marks(taskOnAcceptance(.done, closed: nil)), before + ["acceptance passed"])
        XCTAssertEqual(marks(taskOnAcceptance(.dropped)), before + ["acceptance ahead"])
        XCTAssertEqual(marks(taskOnAcceptance(.review, closed: nil)), before + ["acceptance current"])
    }

    // Task 508: a deferred task is not at work on the stage it reached; back
    // in the plan, it stands on it again.
    func testADeferredTaskHasNoCurrentStage() {
        let before = ["requirements passed", "design skipped", "plan skipped", "build passed", "verify passed"]

        XCTAssertEqual(marks(taskOnAcceptance(.deferred, closed: nil)), before + ["acceptance ahead"])
        XCTAssertEqual(marks(taskOnAcceptance(.open, closed: nil)), before + ["acceptance current"])
    }

    // An epic and a release have no status: closed, they carry `closed`
    // alone, and the stage they closed on is passed.
    func testAClosedEpicOrReleaseHasNoCurrentStage() {
        func epic(closed: String?) -> TrackerItem {
            TrackerItem(
                number: 2, folder: "2-e", isEpic: true, epic: nil, title: "e", status: nil, order: 1,
                created: nil, closed: closed, entries: 0, images: 0, headerBroken: false, duplicate: false,
                session: nil, mode: .interactive, stage: "summary", entered: ["plan", "work", "summary"])
        }
        let before = ["plan passed", "work passed"]

        XCTAssertEqual(marks(epic(closed: "2026-12-05 15:00")), before + ["summary passed"])
        XCTAssertEqual(marks(epic(closed: nil)), before + ["summary current"])

        guard case let .success(standard) = TrackerWorkflow.parse(TrackerWorkflowStandard.copyText(.en)) else {
            return XCTFail("the standard workflow does not parse")
        }
        let choice = TrackerWorkflowChoice(workflow: standard, origin: .standard, files: [], standardIsNewer: false)
        let cycle = standard.cycles[.release]?.stages.map(\.id) ?? []
        XCTAssertFalse(cycle.isEmpty)
        /// The state of the release's last stage, with the release on it.
        func last(closed: String?) -> String? {
            let item = TrackerItem(
                number: 3, folder: "3-r", isEpic: false, isRelease: true, epic: nil, title: "r", status: nil,
                order: 1, created: nil, closed: closed, entries: 0, images: 0, headerBroken: false,
                duplicate: false, session: nil, mode: .interactive, stage: cycle.last, entered: cycle)
            guard case let .array(stages)? = LiveHelperDaemon.stageFields(of: item, by: choice)["stages"],
                  case let .object(fields)? = stages.last, case let .string(state)? = fields["state"]
            else { return nil }
            return state
        }
        XCTAssertEqual(last(closed: "2026-12-05 15:00"), "passed")
        XCTAssertEqual(last(closed: nil), "current")
    }
}

// MARK: - A task by its type's own file (task 424)

extension TrackerStagesTests {
    /// The choice of a project laid beside the tracker, in a folder of its
    /// own: `TrackerTypedProject`.
    private func typedChoice(_ workflow: String, _ types: [String: String]) throws -> TrackerWorkflowChoice {
        try TrackerTypedProject.choice(in: project + "/typed", workflow: workflow, types: types)
    }

    private func at(_ number: Int, _ key: String, in choice: TrackerWorkflowChoice) -> TrackerChange {
        .agentStage(number: number, by: a, stage: key, skip: nil, workflow: choice, expecting: nil)
    }

    private func status(_ number: Int, _ status: TrackerStatus, in choice: TrackerWorkflowChoice) -> TrackerChange {
        .agentStatus(number: number, by: a, status: status, slug: nil, expecting: nil, workflow: choice)
    }

    /// A post of a project whose list is `post` goes by the stages of its own
    /// file, and a task with no type there by the post's: the feature is not
    /// on the list.
    func testAPostGoesByItsOwnStages() async throws {
        let choice = try typedChoice(TrackerTypedProject.list("post"), ["post": TrackerTypedProject.postFile])
        let desk = try await taskDesk([
            "title": "z", "type": "post", "status": "working", "session": a.holder,
            "workflow": "1", "stage": "draft", "entered": "draft",
        ])

        let refused = await refusal { try await desk.apply(self.at(1, "build", in: choice)) }
        XCTAssertEqual(refused, .noSuchStage(1, "build"))
        _ = try await desk.apply(at(1, "out", in: choice))

        XCTAssertEqual(doc("1-zadacha/task.md").stage, "out")
        XCTAssertEqual(
            TrackerDesk.cycle(of: .task, type: nil, in: choice)?.stages.map(\.id), ["draft", "out"])
        XCTAssertEqual(
            TrackerDesk.cycle(of: .task, type: TrackerTypedProject.post, in: choice)?.stages.map(\.id),
            ["draft", "out"])
    }

    /// The post's file broken, a task of the post is taken, moved, handed
    /// over and closed by no session, nor accepted or returned by the
    /// owner: `tracker_type_unknown`, saying why, and nothing is written.
    /// Letting go of it goes by no stage: its session lets it go, its stage
    /// kept, and takes it no more. A task with no type there goes by none
    /// either. The owner still drops it: the way out.
    func testABrokenTypeRefusesWhatGoesByStagesAndWritesNothing() async throws {
        let choice = try typedChoice(TrackerTypedProject.list("post"), ["post": TrackerTypedProject.brokenPost])
        let desk = try await taskDesk([
            "title": "z", "type": "post", "status": "working", "session": a.holder,
            "workflow": "1", "stage": "draft", "entered": "draft",
        ])
        let before = snapshot()

        for change in [
            status(1, .working, in: choice), at(1, "out", in: choice), status(1, .review, in: choice),
            status(1, .done, in: choice),
            .acceptStage(number: 1, stage: "draft", since: 0, composition: nil, workflow: choice),
            .returnToStage(number: 1, stage: "draft", text: nil, workflow: choice),
        ] {
            let refused = await refusal { try await desk.apply(change) }
            XCTAssertEqual(refused?.routeFailureCode, "tracker_type_unknown", "\(change)")
            let said = refused?.routeFailureMessage ?? ""
            XCTAssertTrue(said.hasPrefix("Task 1 is of type post, and no stages go with it here: "), said)
            XCTAssertTrue(said.contains("types/post.md, line "), said)
            XCTAssertTrue(said.hasSuffix("Change its type with set_type, or bring the type's file back."), said)
        }
        XCTAssertEqual(snapshot(), before)

        _ = try await desk.apply(status(1, .open, in: choice))
        let released = doc("1-zadacha/task.md")
        XCTAssertEqual(released.status, .open)
        XCTAssertNil(released.session)
        XCTAssertEqual(released.stage, "draft")
        let retaken = await refusal { try await desk.apply(self.status(1, .working, in: choice)) }
        XCTAssertEqual(retaken?.routeFailureCode, "tracker_type_unknown")

        write("1-zadacha/task.md", item([
            "title": "z", "status": "working", "session": a.holder, "workflow": "1", "stage": "draft",
            "entered": "draft",
        ]))
        await desk.rescan()
        let untyped = await refusal { try await desk.apply(self.at(1, "out", in: choice)) }
        XCTAssertEqual(untyped?.routeFailureCode, "tracker_type_unknown")
        XCTAssertTrue(
            untyped?.routeFailureMessage.hasPrefix(
                "Task 1 has no type, and the project has no type that applies: post: types/post.md, line ")
                == true,
            untyped?.routeFailureMessage ?? "")

        let index = try await desk.apply(.setStatus(number: 1, status: .dropped, workflow: choice))
        XCTAssertEqual(index.archive?.row(1)?.cycle, [])
    }

    /// A type taken off the project's list keeps its file: a task of it
    /// goes on by its stages (review point 4 of the plan).
    func testATypeOffTheListGoesOn() async throws {
        let choice = try typedChoice(TrackerTypedProject.list("feature"), ["post": TrackerTypedProject.postFile])
        let desk = try await taskDesk([
            "title": "z", "type": "post", "status": "working", "session": a.holder,
            "workflow": "1", "stage": "draft", "entered": "draft",
        ])

        _ = try await desk.apply(at(1, "out", in: choice))
        _ = try await desk.apply(status(1, .review, in: choice))

        XCTAssertEqual(doc("1-zadacha/task.md").stage, "out")
        XCTAssertEqual(doc("1-zadacha/task.md").status, .review)
        XCTAssertEqual(choice.type(TrackerTypedProject.post)?.offered, false)
    }

    /// set_type onto the post, which the list names, writes it; onto a key
    /// the project has not, or off its list, is refused with the list. The
    /// type the task has already is no change, off the list too.
    func testSetTypeTakesATypeOfTheProjectsList() async throws {
        let posts = try typedChoice(TrackerTypedProject.list("post feature"), ["post": TrackerTypedProject.postFile])
        let desk = try await taskDesk([
            "title": "z", "type": "feature", "status": "working", "session": a.holder,
            "workflow": "1", "stage": "requirements", "entered": "requirements",
        ])
        let chore = try XCTUnwrap(TrackerTypeKey(rawValue: "chore"))
        let before = snapshot()

        let refused = await refusal { try await desk.apply(.setType(number: 1, type: chore, workflow: posts)) }
        let off = await refusal { try await desk.apply(.setType(number: 1, type: .bug, workflow: posts)) }

        XCTAssertEqual(refused, .badType(1, key: chore, offered: [TrackerTypedProject.post, .feature]))
        XCTAssertEqual(refused?.routeFailureCode, "tracker_bad_type")
        XCTAssertEqual(
            refused?.routeFailureMessage, "The project has no type chore for task 1 to choose: its types are post, feature.")
        XCTAssertEqual(off, .badType(1, key: .bug, offered: [TrackerTypedProject.post, .feature]))
        XCTAssertEqual(snapshot(), before)

        _ = try await desk.apply(.setType(number: 1, type: TrackerTypedProject.post, workflow: posts))
        XCTAssertEqual(doc("1-zadacha/task.md").taskType, TrackerTypedProject.post)
        let onlyFeature = try typedChoice(TrackerTypedProject.list("feature"), ["post": TrackerTypedProject.postFile])
        let kept = snapshot()
        _ = try await desk.apply(.setType(number: 1, type: TrackerTypedProject.post, workflow: onlyFeature))
        XCTAssertEqual(snapshot(), kept)
    }
}

// MARK: - What the window and the sessions see of the types (task 424, step 7b)

extension TrackerStagesTests {
    /// A task of [type] on [stage], before its first stage with nil.
    private func typedItem(_ type: TrackerTypeKey?, stage: String? = nil) -> TrackerItem {
        TrackerItem(
            number: 1, folder: "1-a", isEpic: false, epic: nil, title: "a", status: .working, order: 1,
            created: nil, closed: nil, entries: 0, images: 0, headerBroken: false, duplicate: false,
            session: nil, mode: .interactive, type: type, stage: stage, entered: stage.map { [$0] } ?? [])
    }

    private func object(_ value: JSONValue?) -> [String: JSONValue]? {
        guard case .object(let fields)? = value else { return nil }
        return fields
    }

    private func array(_ value: JSONValue?) -> [JSONValue] {
        guard case .array(let items)? = value else { return [] }
        return items
    }

    /// Task 425: the summary carries each type's fields as built, as the
    /// fixture both sides read has them; a type without, an empty list.
    func testWorkflowSummaryCarriesTheTypesFields() throws {
        let choice = try typedChoice(
            TrackerTypedProject.list("post feature"), ["post": TrackerTypeFieldsFixture.typeFile])
        let summary = try XCTUnwrap(object(LiveHelperDaemon.workflowSummary(choice, language: .en)))
        let listed = array(summary["types"]).compactMap { object($0) }
        let post = try XCTUnwrap(listed.first { $0["key"] == .string("post") })
        XCTAssertEqual(post["fields"], TrackerTypeFieldsFixture.summaryFields)
        let feature = try XCTUnwrap(listed.first { $0["key"] == .string("feature") })
        XCTAssertEqual(feature["fields"], .array([]))
    }

    /// The window's summary names the project's types in its list's order,
    /// then the others a file gives: each with its look, whether it is in
    /// the choice, its problem and its built cycle, a gate with the phrase
    /// that accepts it; the default is the first of the choice. The task
    /// cycle stays the feature's for the window of before. An icon of its
    /// own is its path and stamp; one that does not pass keeps its name as
    /// the heading has it, with no icon.
    func testTheSummaryNamesTheProjectsTypesWithTheirCycles() throws {
        let types = project + "/typed/.saqlume/tracker/types"
        try FileManager.default.createDirectory(atPath: types, withIntermediateDirectories: true)
        let svg = "<svg xmlns=\"http://www.w3.org/2000/svg\"/>\n"
        try Data(svg.utf8).write(to: URL(fileURLWithPath: types + "/megaphone.svg"))
        let post = TrackerTypedProject.postFile.replacingOccurrences(of: "sign: comment", with: "sign: megaphone.svg")
        let gone = "# Idea {sign: gone.svg, colour: violet}\n## Out {id: out, gate}\n"
        let choice = try typedChoice(
            TrackerTypedProject.list("post feature idea"), ["post": post, "idea": gone])

        let summary = try XCTUnwrap(object(LiveHelperDaemon.workflowSummary(choice, language: .en)))

        XCTAssertEqual(summary["default_type"], .string("post"))
        let listed = array(summary["types"]).compactMap { object($0) }
        XCTAssertEqual(
            listed.map { $0["key"] }, ["post", "feature", "idea", "bug", "debt"].map(JSONValue.string))
        XCTAssertEqual(listed.map { $0["offered"] }, [true, true, true, false, false].map(JSONValue.bool))
        let first = try XCTUnwrap(listed.first)
        XCTAssertEqual(first["name"], .string("Post"))
        XCTAssertEqual(first["sign"], .string("megaphone.svg"))
        XCTAssertEqual(first["colour"], .string("orange"))
        XCTAssertEqual(first["problem"], .null)
        let icon = try XCTUnwrap(object(first["icon"]))
        let path = try XCTUnwrap(choice.type(TrackerTypedProject.post)?.icon?.path)
        XCTAssertEqual(icon["path"], .string(path))
        XCTAssertTrue(path.hasSuffix("/.saqlume/tracker/types/megaphone.svg"), path)
        XCTAssertEqual(icon["size"], .number(Double(svg.utf8.count)))
        let modified = try XCTUnwrap(
            (try FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date)?
                .timeIntervalSince1970)
        guard case .number(let stamp)? = icon["modified"] else { return XCTFail("no stamp: \(icon)") }
        XCTAssertEqual(stamp, modified, accuracy: 0.001)
        let cycle = array(first["cycle"]).compactMap { object($0) }
        XCTAssertEqual(cycle.map { $0["id"] }, [.string("draft"), .string("out")])
        XCTAssertEqual(cycle.map { $0["gate"] }, [.bool(false), .bool(true)])
        XCTAssertNil(cycle.first?["accept"])
        let postCycle = choice.type(TrackerTypedProject.post)?.cycle
        XCTAssertEqual(
            cycle.last?["accept"],
            .string(TrackerAcceptance.phrase(gate: TrackerAcceptance.Gate("out", of: postCycle), language: .en)))

        let feature = listed[1]
        XCTAssertEqual(feature["name"], .string("Feature"))
        XCTAssertEqual(feature["sign"], .string("sparkles"))
        XCTAssertEqual(feature["icon"], .null)
        XCTAssertEqual(feature["colour"], .string("sky"))
        XCTAssertEqual(
            array(feature["cycle"]).compactMap { object($0)?["id"] },
            (choice.type(.feature)?.cycle?.stages ?? []).map { .string($0.id) })
        let idea = listed[2]
        XCTAssertEqual(idea["sign"], .string("gone.svg"))
        XCTAssertEqual(idea["icon"], .null)
        XCTAssertEqual(idea["problem"], .null, "the type applies, its icon aside")
        // The bug's cycle is its own: the feature's without what it leaves out.
        let bug = listed[3]
        XCTAssertEqual(
            array(bug["cycle"]).compactMap { object($0)?["id"] },
            (choice.type(.bug)?.cycle?.stages ?? []).map { .string($0.id) })
        XCTAssertNil(array(bug["cycle"]).compactMap { object($0)?["except"] }.first)

        let task = array(object(summary["cycles"])?["task"]).compactMap { object($0) }
        XCTAssertEqual(task.map { $0["id"] }, (choice.workflow.cycles[.task]?.stages ?? []).map { .string($0.id) })
        XCTAssertFalse(task.isEmpty)
    }

    /// Each type says what its top file lies over (step 12): nothing for a
    /// full file, the key an addition `extends <key>` names, `below` for an
    /// addition over the type below; the standard bug is an addition over
    /// the feature.
    func testTheSummaryNamesWhatEachTypeLiesOver() throws {
        let hotfix = "<!-- saqlume-workflow: extends bug -->\n# Hotfix {colour: orange}\n"
        let debt = "<!-- saqlume-workflow: extends -->\n# Debt {sign: pin}\n"
        let choice = try typedChoice(
            TrackerTypedProject.list("post hotfix feature bug debt"),
            ["post": TrackerTypedProject.postFile, "hotfix": hotfix, "debt": debt])

        let summary = try XCTUnwrap(object(LiveHelperDaemon.workflowSummary(choice, language: .en)))

        let listed = array(summary["types"]).compactMap { object($0) }
        let bases = Dictionary(
            uniqueKeysWithValues: listed.compactMap { type -> (String, JSONValue)? in
                guard case .string(let key)? = type["key"] else { return nil }
                return (key, type["base"] ?? .string("absent"))
            })
        XCTAssertEqual(
            bases,
            [
                "post": .null, "hotfix": .string("bug"), "feature": .null, "bug": .string("feature"),
                "debt": .string("below"),
            ])
    }

    /// Each type names the level of its top file, null for a key of the
    /// list no file gives: the window tells a type it may make from one
    /// there is, as «New type…» does, by it and not by the words of its
    /// problem.
    func testTheSummaryNamesTheLevelOfEachTypesFile() throws {
        let choice = try typedChoice(
            TrackerTypedProject.list("post ghost feature bug"),
            ["post": TrackerTypedProject.postFile, "bug": "<!-- saqlume-workflow: extends -->\n# Bug {sign: pin}\n"])

        let summary = try XCTUnwrap(object(LiveHelperDaemon.workflowSummary(choice, language: .en)))

        let origins = Dictionary(
            uniqueKeysWithValues: array(summary["types"]).compactMap { object($0) }.compactMap {
                type -> (String, JSONValue)? in
                guard case .string(let key)? = type["key"] else { return nil }
                return (key, type["origin"] ?? .string("absent"))
            })
        XCTAssertEqual(
            origins,
            [
                "post": .string("project"), "ghost": .null, "feature": .string("standard"),
                "bug": .string("project"), "debt": .string("standard"),
            ])
    }

    /// Each type says what look it would take were «Sign and colour…» to
    /// take the tags off the file it changes (step 12a): an addition, its
    /// base's; a full file, the default sign and grey; a type of no file of
    /// the project, its own, as the addition the action writes is of no
    /// tag; the feature of the task heading of a full `workflow.md`, the
    /// standard feature's.
    func testTheSummaryNamesTheLookATypeWouldInherit() throws {
        func inherited(_ choice: TrackerWorkflowChoice) throws -> [String: JSONValue] {
            let summary = try XCTUnwrap(object(LiveHelperDaemon.workflowSummary(choice, language: .en)))
            return Dictionary(
                uniqueKeysWithValues: array(summary["types"]).compactMap { object($0) }.compactMap {
                    type -> (String, JSONValue)? in
                    guard case .string(let key)? = type["key"] else { return nil }
                    return (key, type["inherited"] ?? .string("absent"))
                })
        }
        func look(_ sign: String?, _ colour: String) -> JSONValue {
            .object(["sign": sign.map(JSONValue.string) ?? .null, "icon": .null, "colour": .string(colour)])
        }

        // The standard bug with no file of the project: its own look, not
        // the feature's it lies over.
        let plain = try TrackerTypedProject.choice(
            in: project + "/plain", workflow: TrackerTypedProject.list("feature bug debt"), types: [:])
        XCTAssertEqual(
            try inherited(plain),
            ["feature": look("sparkles", "sky"), "bug": look("bug", "red"), "debt": look("debt", "yellow")])

        let bug = "<!-- saqlume-workflow: extends -->\n# Bug {sign: pencil}\n"
        let hotfix = "<!-- saqlume-workflow: extends bug -->\n# Hotfix {colour: orange}\n"
        let debt = "<!-- saqlume-workflow: extends -->\n# Debt {sign: pin, colour: green}\n"
        let typed = try TrackerTypedProject.choice(
            in: project + "/typed", workflow: TrackerTypedProject.list("post hotfix feature bug debt"),
            types: ["post": TrackerTypedProject.postFile, "bug": bug, "hotfix": hotfix, "debt": debt])
        XCTAssertEqual(typed.type(.bug)?.sign, .set("pencil"))
        XCTAssertEqual(
            try inherited(typed),
            [
                "post": look(nil, "grey"), "hotfix": look("pencil", "red"), "feature": look("sparkles", "sky"),
                "bug": look("bug", "red"), "debt": look("debt", "yellow"),
            ])

        // The feature whose file is the task heading of a full workflow.md.
        let full = TrackerTypeChoiceFixtures.nePishuKod.replacingOccurrences(
            of: "\n# Задача\n", with: "\n# Задача {sign: pencil}\n")
        XCTAssertNotEqual(full, TrackerTypeChoiceFixtures.nePishuKod)
        let tagged = try TrackerTypedProject.choice(in: project + "/full", workflow: full, types: [:])
        XCTAssertEqual(tagged.type(.feature)?.sign, .set("pencil"))
        XCTAssertEqual(try inherited(tagged)["feature"], look("sparkles", "sky"))
    }

    /// Each type names the tags of sign and colour the file «Sign and
    /// colour…» changes has of its own: one that says what its base does
    /// too, the digest's sign of the post's, the window keeps (review of
    /// task 424, round 2, finding 4). A type of no file of the project
    /// names none; the feature of the task heading of a full `workflow.md`,
    /// that heading's.
    func testTheSummaryNamesTheTagsATypesOwnFileHas() throws {
        func own(_ choice: TrackerWorkflowChoice) throws -> [String: JSONValue] {
            let summary = try XCTUnwrap(object(LiveHelperDaemon.workflowSummary(choice, language: .en)))
            return Dictionary(
                uniqueKeysWithValues: array(summary["types"]).compactMap { object($0) }.compactMap {
                    type -> (String, JSONValue)? in
                    guard case .string(let key)? = type["key"] else { return nil }
                    return (key, type["own"] ?? .string("absent"))
                })
        }
        func tags(_ words: String...) -> JSONValue { .array(words.map(JSONValue.string)) }

        let digest = "<!-- saqlume-workflow: extends post -->\n# Digest {colour: green, sign: comment}\n"
        let hotfix = "<!-- saqlume-workflow: extends bug -->\n# Hotfix {colour: orange}\n"
        let typed = try TrackerTypedProject.choice(
            in: project + "/typed", workflow: TrackerTypedProject.list("post digest hotfix feature bug"),
            types: ["post": TrackerTypedProject.postFile, "digest": digest, "hotfix": hotfix])
        XCTAssertEqual(typed.type(TrackerTypeKey(rawValue: "digest")!)?.inherited?.sign, .set("comment"))
        XCTAssertEqual(
            try own(typed),
            [
                "post": tags("sign", "colour"), "digest": tags("sign", "colour"), "hotfix": tags("colour"),
                "feature": tags(), "bug": tags(), "debt": tags(),
            ])

        let full = TrackerTypeChoiceFixtures.nePishuKod.replacingOccurrences(
            of: "\n# Задача\n", with: "\n# Задача {sign: pencil}\n")
        let tagged = try TrackerTypedProject.choice(in: project + "/full", workflow: full, types: [:])
        XCTAssertEqual(try own(tagged)["feature"], tags("sign"))
    }

    /// With no feature that applies the task cycle is null, and a type that
    /// does not apply has no cycle and says why; with no type in the choice
    /// there is no default.
    func testTheSummaryOfATypeThatDoesNotApply() throws {
        let orphan = "<!-- saqlume-workflow: extends nowhere -->\n# Feature\n"
        let choice = try typedChoice(
            TrackerTypedProject.list("post"), ["post": TrackerTypedProject.brokenPost, "feature": orphan])

        let summary = try XCTUnwrap(object(LiveHelperDaemon.workflowSummary(choice)))

        XCTAssertEqual(object(summary["cycles"])?["task"], .null)
        XCTAssertEqual(summary["default_type"], .null)
        let post = try XCTUnwrap(array(summary["types"]).compactMap { object($0) }.first)
        XCTAssertEqual(post["key"], .string("post"))
        XCTAssertEqual(post["offered"], .bool(false))
        XCTAssertEqual(post["cycle"], .null)
        XCTAssertEqual(post["sign"], .null)
        guard case .string(let problem)? = post["problem"] else { return XCTFail("no problem: \(post)") }
        XCTAssertTrue(problem.contains("types/post.md, line "), problem)
    }

    /// A session's answer on a post goes by the post's cycle, and before its
    /// first stage reads the workflow's first thing, then the post's intro.
    func testAPostsFirstThingEndsWithItsIntro() throws {
        let choice = try typedChoice(
            TrackerTypedProject.list("post feature"), ["post": TrackerTypedProject.postFile])
        let common = choice.workflow.firstThing.trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertFalse(common.isEmpty)

        let fields = LiveHelperDaemon.stageFields(of: typedItem(TrackerTypedProject.post), by: choice)

        XCTAssertEqual(fields["first_thing"], .string(common + "\n\nAbout a post."))
        XCTAssertEqual(array(fields["stages"]).compactMap { object($0)?["id"] }, [.string("draft"), .string("out")])
        XCTAssertNil(fields["type_problem"])
        // A feature has no intro of its own: the first thing as it was.
        let feature = LiveHelperDaemon.stageFields(of: typedItem(.feature), by: choice)
        XCTAssertEqual(feature["first_thing"], .string(common))
        // On a stage the cycle no longer has, the intro still follows.
        let moved = LiveHelperDaemon.stageFields(of: typedItem(TrackerTypedProject.post, stage: "build"), by: choice)
        guard case .string(let pointer)? = moved["first_thing"] else { return XCTFail("no first_thing: \(moved)") }
        XCTAssertTrue(pointer.hasPrefix("Stage build is no longer in the workflow"), pointer)
        XCTAssertTrue(pointer.hasSuffix(common + "\n\nAbout a post."), pointer)
    }

    /// A task whose type's file is broken has no stages, and its answer
    /// says why and what to do, the words of the refusal of its stages.
    func testATaskOfABrokenTypeSaysWhyItHasNoStages() throws {
        let choice = try typedChoice(
            TrackerTypedProject.list("post feature"), ["post": TrackerTypedProject.brokenPost])
        let item = typedItem(TrackerTypedProject.post, stage: "draft")

        let fields = LiveHelperDaemon.stageFields(of: item, by: choice)

        XCTAssertEqual(fields["stages"], .array([]))
        XCTAssertEqual(
            fields["type_problem"],
            .string(TrackerDesk.typeUnknown(1, type: TrackerTypedProject.post, in: choice).routeFailureMessage))
        guard case .string(let said)? = fields["type_problem"] else { return XCTFail("no type_problem") }
        XCTAssertTrue(said.hasSuffix("Change its type with set_type, or bring the type's file back."), said)
        // A task of a type that applies has none, nor one whose answer has no texts.
        XCTAssertNil(LiveHelperDaemon.stageFields(of: typedItem(.feature), by: choice)["type_problem"])
        XCTAssertNil(LiveHelperDaemon.stageFields(of: item, by: choice, texts: false)["type_problem"])
    }
}
