import Foundation
import XCTest

@testable import SaqlumeCore

/// Task 382 on the desk: the owner's comments on the lines a task changed
/// come in one entry of the feed and in the task's file of them, once, and
/// decide nothing.
final class TrackerDeskLineCommentTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.saqlume/tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let a = TrackerAgent(holder: "claude A", author: "session a")
    private let workflow = TrackerWorkflowChoice.standard(.en)
    private let clock = Ticks()

    /// A clock a second later on each reading.
    private final class Ticks: @unchecked Sendable {
        private let lock = NSLock()
        private var now = ISO8601DateFormatter().date(from: "2026-12-23T05:00:00Z")!
        func next() -> Date {
            lock.withLock {
                now += 1
                return now
            }
        }
    }

    override func setUp() {
        super.setUp()
        project = testTemporaryRoot + "/lc-" + String(UUID().uuidString.prefix(8).lowercased())
        try? fm.createDirectory(atPath: project, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? fm.removeItem(atPath: project)
        super.tearDown()
    }

    // MARK: Helpers

    private var folder: String { tracker + "/1-zadacha" }
    private var file: String { folder + "/task.md" }
    private var kept: String { folder + "/" + TrackerLineComments.file }

    private func read() -> String { (try? String(contentsOfFile: file, encoding: .utf8)) ?? "<missing>" }

    private func doc() -> TrackerDocument { TrackerFormat.parse(read()) }

    private func value(_ key: String) -> String? { doc().header.first { $0.key == key }?.value }

    private func comments(file at: StaticString = #filePath, line: UInt = #line) throws -> TrackerLineComments {
        try XCTUnwrap(fm.contents(atPath: kept).flatMap(TrackerLineComments.init), file: at, line: line)
    }

    private func history() -> Int {
        TrackerHistory.runInFolder(["log", "--format=%h"], folder: tracker, seconds: 30).output
            .split(separator: UInt8(ascii: "\n")).count
    }

    /// A desk with task 1 on the trial, a gate: at work, or on review.
    private func desk(_ status: String = "working", session: String? = "claude A") async throws -> TrackerDesk {
        let clock = clock
        let desk = TrackerDesk(project: project, clock: { clock.next() }, zone: zone, isLive: { _ in true })
        _ = try await desk.apply(.create)
        _ = try await desk.apply(.addTask(epic: nil, title: "Задача", body: nil, after: nil))
        let text = "---\nstatus: \(status)\n" + (session.map { "session: \($0)\n" } ?? "")
            + "mode: interactive\nworkflow: 1\nstage: trial\nentered: requirements, design, plan, build, trial\n"
            + "---\nBody.\n"
        try text.write(toFile: file, atomically: false, encoding: .utf8)
        await desk.rescan()
        return desk
    }

    /// The same handed over at the trial.
    private func handedOver() async throws -> TrackerDesk {
        let desk = try await desk()
        _ = try await desk.apply(
            .agentStatus(
                number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: workflow,
                advice: TrackerStageAdvice(choice: .accept, reason: "готово")))
        XCTAssertEqual(value("status"), "review")
        return desk
    }

    private func place(_ path: String = "lib/a.dart", code: [String] = ["-one", "+two"]) -> TrackerLinePlace {
        var place = TrackerLinePlace(file: path, at: 1_800_000_000)
        place.old = .init(blob: "aaaa", from: 4, to: 4)
        place.now = .init(blob: "bbbb", from: 4, to: 5)
        place.code = code
        place.from = 2
        return place
    }

    private func new(_ id: String, _ text: String, _ at: TrackerLinePlace? = nil) -> TrackerLinePacket.Words {
        .init(what: .new(id: id, place: at ?? place()), text: text)
    }

    private func send(
        _ id: String, words: String = "", _ comments: [TrackerLinePacket.Words], returning: String? = nil,
        to: TrackerSentTo? = nil
    ) -> TrackerChange {
        .lineComments(
            number: 1, packet: TrackerLinePacket(id: id, words: words, comments: comments), returning: returning,
            starts: [2: "After code review 1"], workflow: workflow, to: to)
    }

    private func refusal(_ desk: TrackerDesk, _ change: TrackerChange) async -> TrackerRefusal? {
        do {
            _ = try await desk.apply(change)
            return nil
        } catch {
            return error as? TrackerRefusal
        }
    }

    // MARK: The packet

    func testAPacketIsOneEntryAndTheFileOfTheTask() async throws {
        let desk = try await desk()
        var removed = place()
        removed.now = nil
        removed.code = ["-a ``` b"]
        let whole = TrackerLinePlace(file: "task:plan.md", at: 1_800_000_000)
        _ = try await desk.apply(
            send(
                "p1", words: "Начни со второго.",
                [new("c1", "Почему два?"), new("c2", "Верни.", removed), new("c3", "Коротко.", whole)],
                to: TrackerSentTo(typing: nil)))

        let doc = doc()
        XCTAssertEqual(doc.entries.count, 1)
        XCTAssertEqual(doc.entries[0].author, "owner")
        XCTAssertEqual(
            doc.entries[0].text.trimmingCharacters(in: .newlines),
            """
            3 comments on the changes, packet 1. Answer each with answer_comments.

            Начни со второго.

            ### Comment 1 · `lib/a.dart` · lines 4–5 · After code review 1

            ```diff
            -one
            +two
            ```

            Почему два?

            ### Comment 2 · `lib/a.dart` · old line 4 · After code review 1

            ````diff
            -a ``` b
            ````

            Верни.

            ### Comment 3 · `plan.md` of the task · the whole file

            Коротко.
            """)
        XCTAssertEqual(doc.packets, [0: 1])
        XCTAssertEqual(doc.commented, [0])
        XCTAssertEqual(doc.sent, [0], "sent to the session at work, as a comment is")

        let comments = try comments()
        XCTAssertEqual(comments.packets.map(\.number), [1])
        XCTAssertEqual(comments.packets.first?.stage, "trial")
        XCTAssertEqual(comments.comments.map(\.number), [1, 2, 3])
        XCTAssertEqual(comments.comments[0].place.json, place().json)
        XCTAssertEqual(comments.comments.map(\.isDue), [true, true, true])
    }

    func testAPacketSentAgainIsTheSame() async throws {
        let desk = try await desk()
        let change = send("p1", [new("c1", "Раз")])
        _ = try await desk.apply(change)
        let (feed, file, commits) = (read(), fm.contents(atPath: kept), history())
        _ = try await desk.apply(change)
        XCTAssertEqual(read(), feed)
        XCTAssertEqual(fm.contents(atPath: kept), file)
        XCTAssertEqual(history(), commits)
    }

    /// The file was written and the feed was not: sent again, the packet
    /// gets its entry under the numbers it has.
    func testAPacketWrittenHalfwayIsFinished() async throws {
        let desk = try await desk()
        let before = read()
        _ = try await desk.apply(send("p1", [new("c1", "Раз")]))
        try before.write(toFile: file, atomically: false, encoding: .utf8)
        await desk.rescan()
        _ = try await desk.apply(send("p1", [new("c1", "Раз")]))
        XCTAssertEqual(doc().packets, [0: 1])
        XCTAssertEqual(try comments().comments.count, 1)
    }

    func testWordsAddedToACommentOpenItAgain() async throws {
        let desk = try await desk()
        _ = try await desk.apply(send("p1", [new("c1", "Раз"), new("c2", "Два")]))
        _ = try await desk.apply(.closeLineComment(number: 1, comment: 1, closed: true))
        XCTAssertEqual(try comments().comments.map(\.isDue), [false, true])
        var open = await desk.index().item(1)?.openComments
        XCTAssertEqual(open, 1)
        _ = try await desk.apply(.closeLineComment(number: 1, comment: 2, closed: true))
        open = await desk.index().item(1)?.openComments
        XCTAssertNil(open)
        _ = try await desk.apply(send("p2", [.init(what: .more(comment: 1), text: "Ещё"), new("c3", "Три")]))
        let comments = try comments()
        XCTAssertEqual(comments.comments.map(\.number), [1, 2, 3])
        XCTAssertEqual(comments.comments[0].thread.map(\.text), ["Раз", "Ещё"])
        XCTAssertEqual(comments.comments[0].asked, 2)
        XCTAssertFalse(comments.comments[0].closed)
        let said = doc().entries[1].text
        XCTAssertTrue(said.contains("### Comment 1, more · `lib/a.dart` · lines 4–5 · After code review 1\n\nЕщё"), said)
        XCTAssertFalse(said.contains("Раз"))
        let refused = await refusal(desk, send("p3", [.init(what: .more(comment: 9), text: "Ещё")]))
        XCTAssertEqual(refused, .noSuchLineComment(1))
    }

    func testClosingIsKeptAndSaidNowhere() async throws {
        let desk = try await desk()
        _ = try await desk.apply(send("p1", [new("c1", "Раз")]))
        let feed = read()
        _ = try await desk.apply(.closeLineComment(number: 1, comment: 1, closed: true))
        XCTAssertTrue(try comments().comments[0].closed)
        let commits = history()
        _ = try await desk.apply(.closeLineComment(number: 1, comment: 1, closed: true))
        XCTAssertEqual(history(), commits, "closed already")
        _ = try await desk.apply(.closeLineComment(number: 1, comment: 1, closed: false))
        XCTAssertFalse(try comments().comments[0].closed)
        XCTAssertEqual(read(), feed)
        let refused = await refusal(desk, .closeLineComment(number: 1, comment: 2, closed: true))
        XCTAssertEqual(refused, .noSuchLineComment(1))
    }

    func testReturningIsOneChange() async throws {
        let desk = try await handedOver()
        let commits = history()
        _ = try await desk.apply(send("p1", [new("c1", "Раз")], returning: "build"))
        XCTAssertEqual(history(), commits + 1)
        XCTAssertEqual(value("status"), "returned")
        XCTAssertEqual(value("stage"), "build")
        let last = doc().entries.suffix(2).map(\.author)
        XCTAssertEqual(last, ["owner", "note"])
        XCTAssertEqual(doc().packets, [doc().entries.count - 2: 1])
        XCTAssertEqual(try comments().packets.first?.returned, true)
        let event = await desk.lastEvents.first?.text ?? ""
        XCTAssertTrue(event.contains("answer_comments"), event)
    }

    // MARK: The session's answers

    private func answers(_ given: [TrackerCommentAnswer], by: TrackerAgent? = nil) -> TrackerChange {
        .answerLineComments(number: 1, by: by ?? a, answers: given, expecting: nil)
    }

    private func due() throws -> [Int] { try comments().due().map(\.number) }

    func testAnAnswerIsOneNoteAndStandsUnderItsComment() async throws {
        let desk = try await desk()
        _ = try await desk.apply(send("p1", [new("c1", "Раз"), new("c2", "Два")], to: TrackerSentTo(typing: nil)))
        _ = try await desk.apply(.markRead(number: 1, entries: 1, addressee: true))
        XCTAssertEqual(doc().seen, [0])
        // A word said on the way answers no comment.
        _ = try await desk.apply(.post(number: 1, by: a, text: "Смотрю."))
        XCTAssertEqual(doc().seen, [0])
        XCTAssertEqual(doc().typed, [])

        let commits = history()
        _ = try await desk.apply(answers([.init(comment: 1, packet: 1, fixed: true, text: "")]))
        XCTAssertEqual(history(), commits + 1)
        XCTAssertEqual(try due(), [2])
        XCTAssertEqual(doc().sent, [0], "one still waits")
        _ = try await desk.apply(answers([.init(comment: 2, packet: 1, fixed: false, text: "Так\nпринято.")]))
        XCTAssertEqual(try due(), [])
        XCTAssertEqual(doc().sent, [])
        XCTAssertEqual(doc().typed, [], "the card stays in the feed")
        XCTAssertEqual(doc().packets, [0: 1])
        let last = try XCTUnwrap(doc().entries.last)
        XCTAssertEqual(last.author, "note")
        XCTAssertEqual(
            last.text.trimmingCharacters(in: .newlines), "comment 2 answered by a:\n2 not done: Так принято.")
        let said = try XCTUnwrap(comments().comment(2)?.thread.last)
        XCTAssertEqual(said.text, "Так\nпринято.")
        XCTAssertEqual(said.answer?.fixed, false)

        // The same once more writes nothing; another word is added.
        let feed = read()
        _ = try await desk.apply(answers([.init(comment: 1, packet: 1, fixed: true, text: "")]))
        XCTAssertEqual(read(), feed)
        _ = try await desk.apply(answers([.init(comment: 1, packet: 1, fixed: true, text: "И рядом.")]))
        XCTAssertEqual(try comments().comment(1)?.thread.count, 3)
    }

    /// The owner added words the session had not read: its answer stands, and
    /// the comment waits on.
    func testAnAnswerToThePacketBeforeLeavesTheCommentWaiting() async throws {
        let desk = try await desk()
        _ = try await desk.apply(send("p1", [new("c1", "Раз")]))
        _ = try await desk.apply(send("p2", [.init(what: .more(comment: 1), text: "И ещё")]))
        _ = try await desk.apply(answers([.init(comment: 1, packet: 1, fixed: true, text: "")]))
        XCTAssertEqual(try due(), [1])
        XCTAssertEqual(try comments().comment(1)?.words(after: 1), "И ещё")
        // A packet yet to come is not read.
        _ = try await desk.apply(answers([.init(comment: 1, packet: 9, fixed: true, text: "")]))
        XCTAssertEqual(try due(), [])
        _ = try await desk.apply(send("p3", [.init(what: .more(comment: 1), text: "Нет")]))
        XCTAssertEqual(try due(), [1])
    }

    func testAnAnswerToAClosedCommentLeavesItClosed() async throws {
        let desk = try await desk()
        _ = try await desk.apply(send("p1", [new("c1", "Раз")]))
        _ = try await desk.apply(.closeLineComment(number: 1, comment: 1, closed: true))
        _ = try await desk.apply(answers([.init(comment: 1, packet: 1, fixed: true, text: "")]))
        XCTAssertEqual(try comments().comment(1)?.closed, true)
    }

    func testAnAnswerRefusedWritesNothing() async throws {
        let desk = try await desk()
        _ = try await desk.apply(send("p1", [new("c1", "Раз")]))
        let feed = read(), file = try comments()
        let done = TrackerCommentAnswer(comment: 1, packet: 1, fixed: true, text: "")
        let other = TrackerAgent(holder: "claude B", author: "session b")
        for (change, code) in [
            (answers([done, .init(comment: 7, packet: 1, fixed: true, text: "")]), TrackerRefusal.noSuchLineComment(1, comment: 7)),
            (answers([.init(comment: 1, packet: 1, fixed: false, text: "")]), .commentAnswerUnsaid(1, comment: 1)),
            (answers([done], by: other), .taken(1)),
        ] {
            let refused = await refusal(desk, change)
            XCTAssertEqual(refused, code)
        }
        XCTAssertEqual(read(), feed)
        XCTAssertEqual(try comments(), file)
        _ = try await desk.apply(.setStatus(number: 1, status: .open, seen: nil))
        let refused = await refusal(desk, answers([done]))
        XCTAssertEqual(refused, .notHeld(1))
    }

    // MARK: Refusals

    func testARefusedPacketLeavesNothing() async throws {
        let desk = try await desk()
        let feed = read()
        // A stage ahead: the return is refused after the file was written.
        let refused = await refusal(desk, send("p1", [new("c1", "Раз")], returning: "acceptance"))
        XCTAssertNotNil(refused)
        XCTAssertEqual(read(), feed)
        XCTAssertFalse(fm.fileExists(atPath: kept))
    }

    func testAPacketTooLongSaysHowManyFit() async throws {
        let desk = try await desk()
        let words = String(repeating: "я", count: TrackerLineComments.longestWords)
        let refused = await refusal(desk, send("p1", (1...12).map { new("c\($0)", words) }))
        XCTAssertEqual(refused, .tooManyLineComments(1, fits: 10))
        XCTAssertFalse(fm.fileExists(atPath: kept))
        _ = try await desk.apply(send("p1", (1...10).map { new("c\($0)", words) }))
    }

    func testAClosedOrDeferredTaskTakesNone() async throws {
        for (status, refused) in [("done", TrackerRefusal.closed(1)), ("deferred", .deferred(1))] {
            let desk = try await desk(status, session: nil)
            let said = await refusal(desk, send("p1", [new("c1", "Раз")]))
            XCTAssertEqual(said, refused)
            try fm.removeItem(atPath: project)
            try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
        }
    }

    func testAFileThatCannotBeReadIsNotWrittenOver() async throws {
        let desk = try await desk()
        for text in ["{", #"{"version": 2, "packets": [], "comments": []}"#, #"{"version": 1, "packets": [{}], "comments": []}"#] {
            try text.write(toFile: kept, atomically: false, encoding: .utf8)
            let refused = await refusal(desk, send("p1", [new("c1", "Раз")]))
            XCTAssertEqual(refused, .lineCommentsUnread(1), text)
            XCTAssertEqual(try String(contentsOfFile: kept, encoding: .utf8), text)
        }
    }

    func testKeysNotKnownStay() async throws {
        let desk = try await desk()
        let text = """
            {"version": 1, "later": 7, "packets": [{"number": 1, "id": "p0", "at": 5, "mood": "good"}],
             "comments": [{"number": 1, "id": "c0", "colour": "red", "thread": [{"packet": 1, "text": "Раз", "x": 1}],
              "place": {"file": "a", "at": 5, "shape": "round"}}]}
            """
        try text.write(toFile: kept, atomically: false, encoding: .utf8)
        _ = try await desk.apply(send("p1", [new("c1", "Два")]))
        let after = try String(contentsOfFile: kept, encoding: .utf8)
        for key in [#""later" : 7"#, #""mood" : "good""#, #""colour" : "red""#, #""x" : 1"#, #""shape" : "round""#] {
            XCTAssertTrue(after.contains(key), key)
        }
        XCTAssertEqual(try comments().packets.map(\.number), [1, 2])
    }

    func testTheEntryIsNeitherChangedNorDeleted() async throws {
        let desk = try await desk()
        _ = try await desk.apply(.comment(number: 1, text: "Слово", images: []))
        _ = try await desk.apply(send("p1", [new("c1", "Раз")]))
        let entry = doc().entries[1]
        for change in [
            TrackerChange.deleteEntry(number: 1, entry: 1, at: entry.at, author: "owner"),
            .editEntry(number: 1, entry: 1, at: entry.at, author: "owner", text: "Иначе", keep: [], images: []),
            .editEntry(number: 1, entry: 1, at: entry.at, author: "owner", text: "", keep: [], images: []),
        ] {
            let refused = await refusal(desk, change)
            XCTAssertEqual(refused, .packetKept(1))
        }
        // One deleted before it moves its place.
        let first = doc().entries[0]
        _ = try await desk.apply(.deleteEntry(number: 1, entry: 0, at: first.at, author: "owner"))
        XCTAssertEqual(doc().packets, [0: 1])
        XCTAssertEqual(doc().entries[0], entry)
    }

    func testTheFileIsTheDesks() async throws {
        let desk = try await desk()
        _ = try await desk.apply(send("p1", [new("c1", "Раз")]))
        let refused = await refusal(desk, .deleteFile(number: 1, name: TrackerLineComments.file))
        XCTAssertEqual(refused, .badFileName)
        let view = try await desk.task(1)
        XCTAssertFalse(view.files.contains(TrackerLineComments.file))
    }

    // MARK: It decides nothing

    private let deciding = [
        "принимаю", "#1 пробу принимаю", "accept trial", "#1 accept trial", "продолжай", "continue", "задачу принимаю",
    ]

    /// Wherever the words stand, in a comment, over them all or in the
    /// code, the gate holds, and no quote of them passes.
    func testWordsOfAcceptanceInAPacketAcceptNothing() async throws {
        let desk = try await handedOver()
        for (index, words) in deciding.enumerated() {
            _ = try await desk.apply(
                send("p\(index)", words: words, [new("c\(index)", words, place(code: ["+" + words, words]))]))
        }
        let step = await refusal(
            desk, .agentStage(number: 1, by: a, stage: "review", skip: nil, workflow: workflow, expecting: nil))
        XCTAssertNotNil(step)
        XCTAssertEqual(value("stage"), "trial")
        XCTAssertEqual(value("status"), "review")
        let done = await refusal(
            desk,
            .agentStatus(
                number: 1, by: a, status: .done, slug: nil, expecting: nil, workflow: workflow, quote: "принимаю"))
        XCTAssertNotNil(done)
        XCTAssertEqual(value("status"), "review")
        let item = await desk.index().item(1)
        let near = await desk.nearAcceptances(of: try XCTUnwrap(item), doc: doc(), workflow: workflow)
        XCTAssertEqual(near, [])
        let doc = doc()
        XCTAssertEqual(
            doc.entries.indices.filter { doc.entries[$0].author == "owner" }.compactMap {
                TrackerDesk.ownersWord(at: $0, of: doc)
            }, [])
    }

    /// The owner said «accept», then commented on the lines: they have more
    /// to say, as after any comment.
    func testAPacketTakesBackAnAcceptanceNotUsedYet() async throws {
        for packet in [false, true] {
            let desk = try await handedOver()
            _ = try await desk.apply(.comment(number: 1, text: "#1 accept trial", images: []))
            if packet { _ = try await desk.apply(send("p1", [new("c1", "Раз")])) }
            let refused = await refusal(
                desk,
                .agentStage(
                    number: 1, by: a, stage: "review", skip: nil, workflow: workflow, expecting: nil,
                    outcome: .unasked))
            XCTAssertEqual(refused == nil, !packet)
            XCTAssertEqual(value("stage"), packet ? "trial" : "review")
            try fm.removeItem(atPath: project)
            try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
        }
    }

    /// A task the session stopped with a call goes on by «continue» of a
    /// comment, and not by one in a packet.
    func testAStopHoldsUnderAPacket() async throws {
        for packet in [true, false] {
            let desk = try await desk()
            _ = try await desk.apply(
                .agentStatus(
                    number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: workflow,
                    reason: "не знаю, как дальше"))
            XCTAssertEqual(value("over"), "trial stuck")
            _ = try await desk.apply(
                packet
                    ? send("p1", words: "#1 continue", [new("c1", "continue")])
                    : .comment(number: 1, text: "#1 continue", images: []))
            let refused = await refusal(
                desk, .agentStage(number: 1, by: a, stage: "trial", skip: nil, workflow: workflow, expecting: nil))
            XCTAssertEqual(refused != nil, packet, "\(String(describing: refused))")
            XCTAssertEqual(value("over") != nil, packet)
            try fm.removeItem(atPath: project)
            try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
        }
    }

    /// Whoever reads the owner's entries as words that decide asks whether
    /// the entry is a packet: a new reader is looked at here.
    func testTheReadersOfTheOwnersWordsAreKnown() throws {
        let core = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/SaqlumeCore")
        var found: [String: Int] = [:]
        let files = try XCTUnwrap(fm.enumerator(at: core, includingPropertiesForKeys: nil))
        for case let file as URL in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            let count = text.components(separatedBy: #"author == "owner""#).count - 1
            if count > 0 { found[file.lastPathComponent] = count }
        }
        XCTAssertEqual(
            found,
            [
                // Counts of what is unread, and marks of what is new.
                "LiveHelperDaemon+TrackerAgent.swift": 1, "LiveHelperDaemon+Tracker.swift": 1,
                // The epic's feed, which has no packets, three times; what is
                // read, twice; `ownersEntries`, which passes a packet by.
                "TrackerDesk.swift": 6,
                // The epic's feed, and `ownersWord`, which passes one by.
                "TrackerDesk+Questions.swift": 2,
                // The time of the last entry; the figures of the stages; the
                // words a reviewer reads.
                "LiveHelperDaemon+TrackerPrompt.swift": 1, "LiveHelperDaemon+TrackerAnalytics.swift": 2,
                "TrackerStageJourney.swift": 2, "TrackerBriefAbout.swift": 1,
            ], "an entry of `isPacket` decides nothing (task 382)")
    }
}
