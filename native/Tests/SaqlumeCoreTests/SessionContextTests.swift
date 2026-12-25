import Foundation
import XCTest
@testable import SaqlumeCore

/// How full each session's context is: what the status line says of it
/// (`context_window`), kept by the helper per conversation and put on the
/// session's row. Task 94, `design.md`.
final class SessionContextTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let session = "8f6c2d1e-5b4a-4c3d-9e8f-7a6b5c4d3e2f"
    private static let monitoring = Settings(sleepMode: .off, monitoringEnabled: true)

    // MARK: - The book

    /// A first word about a conversation is a change, the same word again is
    /// not, and new numbers are; the conversation is found by any of the ids
    /// a row goes by, without case.
    func testTheBookSaysAChangeOnlyWhenTheNumbersMove() {
        var book = SessionContextBook()
        let first = ContextWindow(usedPercentage: 31, totalInputTokens: 61_234, contextWindowSize: 200_000)

        XCTAssertTrue(book.apply(first, vendor: .claude, sessionID: Self.session, at: Self.now))
        XCTAssertFalse(book.apply(first, vendor: .claude, sessionID: Self.session, at: Self.now.addingTimeInterval(1)))
        let second = ContextWindow(usedPercentage: 33, totalInputTokens: 65_000, contextWindowSize: 200_000)
        XCTAssertTrue(book.apply(second, vendor: .claude, sessionID: Self.session, at: Self.now.addingTimeInterval(2)))

        XCTAssertEqual(book.window(vendor: .claude, ids: [nil, Self.session.uppercased()]), second)
        XCTAssertNil(book.window(vendor: .codex, ids: [Self.session]), "another vendor's conversation")
        XCTAssertNil(book.window(vendor: .claude, ids: ["0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"]))
    }

    /// The tokens or the window moving alone is a change too: the card says
    /// them, and a percentage that rounds the same would hide them.
    func testTheBookSaysAChangeOfTheTokensOrTheWindowAlone() {
        var book = SessionContextBook()
        let first = ContextWindow(usedPercentage: 31, totalInputTokens: 61_234, contextWindowSize: 200_000)
        book.apply(first, vendor: .claude, sessionID: Self.session, at: Self.now)

        let tokens = ContextWindow(usedPercentage: 31, totalInputTokens: 61_900, contextWindowSize: 200_000)
        XCTAssertTrue(book.apply(tokens, vendor: .claude, sessionID: Self.session, at: Self.now.addingTimeInterval(1)))
        let window = ContextWindow(usedPercentage: 31, totalInputTokens: 61_900, contextWindowSize: 1_000_000)
        XCTAssertTrue(book.apply(window, vendor: .claude, sessionID: Self.session, at: Self.now.addingTimeInterval(2)))
        XCTAssertEqual(book.window(vendor: .claude, ids: [Self.session]), window)
    }

    /// A line without a number takes the conversation's off — after
    /// `/compact` — and is no change for one never heard of; a word said
    /// before the one kept changes nothing, the numbers or their going,
    /// the first word a `nil` too.
    func testTheBookTakesTheNumberOffAndLetsALateWordBe() {
        var book = SessionContextBook()
        let high = ContextWindow(usedPercentage: 90, totalInputTokens: 180_000, contextWindowSize: 200_000)
        let low = ContextWindow(usedPercentage: 12, totalInputTokens: 24_000, contextWindowSize: 200_000)

        XCTAssertFalse(book.apply(nil, vendor: .claude, sessionID: "fresh", at: Self.now.addingTimeInterval(2)))
        XCTAssertFalse(
            book.apply(high, vendor: .claude, sessionID: "fresh", at: Self.now.addingTimeInterval(1)),
            "a number said before the first word, a none, come late")
        XCTAssertNil(book.window(vendor: .claude, ids: ["fresh"]))

        book.apply(high, vendor: .claude, sessionID: Self.session, at: Self.now)
        XCTAssertTrue(book.apply(nil, vendor: .claude, sessionID: Self.session, at: Self.now.addingTimeInterval(2)))
        XCTAssertNil(book.window(vendor: .claude, ids: [Self.session]))
        XCTAssertFalse(
            book.apply(high, vendor: .claude, sessionID: Self.session, at: Self.now.addingTimeInterval(1)),
            "the number before the compaction, come late")
        XCTAssertNil(book.window(vendor: .claude, ids: [Self.session]))

        XCTAssertTrue(book.apply(low, vendor: .claude, sessionID: Self.session, at: Self.now.addingTimeInterval(4)))
        XCTAssertFalse(book.apply(high, vendor: .claude, sessionID: Self.session, at: Self.now.addingTimeInterval(3)))
        XCTAssertEqual(book.window(vendor: .claude, ids: [Self.session]), low)
    }

    /// A word older than a late one can be is the clock moved back: the
    /// newer, taken, or the book would refuse every word until the clock
    /// caught up again.
    func testTheBookTakesAWordOlderThanALateOneCanBe() {
        var book = SessionContextBook()
        let high = ContextWindow(usedPercentage: 90, totalInputTokens: 180_000, contextWindowSize: 200_000)
        let low = ContextWindow(usedPercentage: 12, totalInputTokens: 24_000, contextWindowSize: 200_000)
        book.apply(high, vendor: .claude, sessionID: Self.session, at: Self.now)

        XCTAssertTrue(book.apply(
            low, vendor: .claude, sessionID: Self.session,
            at: Self.now.addingTimeInterval(-SessionContextBook.lateness - 50)))
        XCTAssertEqual(book.window(vendor: .claude, ids: [Self.session]), low)
    }

    /// Past its size the book lets go of a conversation with no number
    /// before one with a number, however long ago either was heard; and a
    /// number that goes as it comes is no change.
    func testTheBookLetsGoOfANoneBeforeANumber() {
        var book = SessionContextBook()
        let window = ContextWindow(usedPercentage: 1, totalInputTokens: 1, contextWindowSize: 10)
        book.apply(window, vendor: .claude, sessionID: "s-old", at: Self.now)
        for index in 1..<SessionContextBook.capacity {
            book.apply(window, vendor: .claude, sessionID: "s-\(index)", at: Self.now.addingTimeInterval(Double(index)))
        }
        book.apply(nil, vendor: .claude, sessionID: "s-1", at: Self.now.addingTimeInterval(1_000))

        book.apply(window, vendor: .claude, sessionID: "s-new", at: Self.now.addingTimeInterval(1_001))

        XCTAssertEqual(book.count, SessionContextBook.capacity)
        XCTAssertNotNil(book.window(vendor: .claude, ids: ["s-old"]), "the oldest number stays")
        XCTAssertNotNil(book.window(vendor: .claude, ids: ["s-new"]))

        XCTAssertFalse(
            book.apply(window, vendor: .claude, sessionID: "s-older", at: Self.now.addingTimeInterval(-1)),
            "the oldest of all, gone at once")
        XCTAssertNil(book.window(vendor: .claude, ids: ["s-older"]))
    }

    /// A full book of numbers keeps the none it has just heard: it lets go
    /// of the oldest number, and a number said before the none and come
    /// late stays out.
    func testAFullBookKeepsTheNoneItHasJustHeard() {
        var book = SessionContextBook()
        let window = ContextWindow(usedPercentage: 1, totalInputTokens: 1, contextWindowSize: 10)
        for index in 0..<SessionContextBook.capacity {
            book.apply(window, vendor: .claude, sessionID: "s-\(index)", at: Self.now.addingTimeInterval(Double(index)))
        }
        let high = ContextWindow(usedPercentage: 90, totalInputTokens: 180_000, contextWindowSize: 200_000)

        book.apply(nil, vendor: .claude, sessionID: "compacted", at: Self.now.addingTimeInterval(1_002))
        XCTAssertFalse(book.apply(high, vendor: .claude, sessionID: "compacted", at: Self.now.addingTimeInterval(1_001)))

        XCTAssertNil(book.window(vendor: .claude, ids: ["compacted"]))
        XCTAssertNil(book.window(vendor: .claude, ids: ["s-0"]), "the oldest number goes")
        XCTAssertEqual(book.count, SessionContextBook.capacity)
    }

    /// The book does not grow without end: past its size the conversation
    /// heard from longest ago goes first.
    func testTheBookForgetsTheConversationHeardFromLongestAgo() {
        var book = SessionContextBook()
        let window = ContextWindow(usedPercentage: 1, totalInputTokens: 1, contextWindowSize: 10)
        for index in 0..<SessionContextBook.capacity {
            book.apply(window, vendor: .claude, sessionID: "s-\(index)", at: Self.now.addingTimeInterval(Double(index)))
        }
        // Heard again, the oldest is the newest now.
        book.apply(window, vendor: .claude, sessionID: "s-0", at: Self.now.addingTimeInterval(10_000))

        book.apply(window, vendor: .claude, sessionID: "s-new", at: Self.now.addingTimeInterval(10_001))

        XCTAssertEqual(book.count, SessionContextBook.capacity)
        XCTAssertNotNil(book.window(vendor: .claude, ids: ["s-0"]))
        XCTAssertNil(book.window(vendor: .claude, ids: ["s-1"]), "the one heard from longest ago")
        XCTAssertNotNil(book.window(vendor: .claude, ids: ["s-new"]))
    }

    /// The book outlives the helper: written beside the settings, read
    /// back as it was, a none included, the late-word rule with it. A file
    /// this build does not read is a fresh start, and numbers no line says
    /// are left out.
    func testTheBookIsWrittenAndReadBack() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("session-context.json")
        let window = ContextWindow(usedPercentage: 41, totalInputTokens: 123_000, contextWindowSize: 1_000_000)
        let cleared = "1b2c3d4e-0000-4000-8000-000000000001"
        var book = SessionContextBook()
        XCTAssertFalse(book.unsaved)
        book.apply(window, vendor: .claude, sessionID: Self.session.uppercased(), at: Self.now)
        book.apply(window, vendor: .claude, sessionID: cleared, at: Self.now)
        book.apply(nil, vendor: .claude, sessionID: cleared, at: Self.now.addingTimeInterval(1))
        XCTAssertTrue(book.unsaved)

        try book.save(to: url)

        XCTAssertFalse(book.unsaved)
        var read = SessionContextBook.load(from: url)
        XCTAssertEqual(read.count, 2)
        XCTAssertEqual(read.window(vendor: .claude, ids: [Self.session]), window)
        XCTAssertNil(read.window(vendor: .claude, ids: [cleared]))
        XCTAssertNil(read.window(vendor: .codex, ids: [Self.session]))
        XCTAssertFalse(read.apply(
            ContextWindow(usedPercentage: 90, totalInputTokens: 900_000, contextWindowSize: 1_000_000),
            vendor: .claude, sessionID: cleared, at: Self.now
        ), "a late number stays out after a restart too")
        XCTAssertNil(read.window(vendor: .claude, ids: [cleared]))
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o600)

        let odd = #"""
        {"conversations":[
          {"vendor":"claude","sessionID":"a","heardAt":2000000000,
           "window":{"usedPercentage":10,"totalInputTokens":-1,"contextWindowSize":200000}},
          {"vendor":"claude","sessionID":"b","heardAt":2000000000,
           "window":{"usedPercentage":10,"totalInputTokens":20000,"contextWindowSize":0}},
          {"vendor":"claude","sessionID":"d","heardAt":2000000000,
           "window":{"usedPercentage":101,"totalInputTokens":20000,"contextWindowSize":200000}},
          {"vendor":"claude","sessionID":"e","heardAt":2000000000,
           "window":{"usedPercentage":10,"totalInputTokens":0,"contextWindowSize":200000}},
          {"vendor":"claude","sessionID":"","heardAt":2000000000},
          {"vendor":"claude","sessionID":"c","heardAt":2000000000,
           "window":{"usedPercentage":10,"totalInputTokens":20000,"contextWindowSize":200000}}
        ]}
        """#
        try Data(odd.utf8).write(to: url)
        let sane = SessionContextBook.load(from: url)
        XCTAssertEqual(sane.count, 1)
        XCTAssertNotNil(sane.window(vendor: .claude, ids: ["c"]))

        try Data("not json".utf8).write(to: url)
        XCTAssertEqual(SessionContextBook.load(from: url).count, 0)
        XCTAssertEqual(SessionContextBook.load(from: directory.appendingPathComponent("missing.json")).count, 0)
    }

    /// Every word taken goes to the file, the moment with it: the same
    /// number heard later moves the moment the late-word rule reads, and a
    /// none for a conversation never heard of keeps a late number out after
    /// a restart too. Task 94, the fourth review round.
    func testEveryWordTakenGoesToTheFile() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("session-context.json")
        let high = ContextWindow(usedPercentage: 90, totalInputTokens: 180_000, contextWindowSize: 200_000)
        let low = ContextWindow(usedPercentage: 12, totalInputTokens: 24_000, contextWindowSize: 200_000)
        let fresh = "1b2c3d4e-0000-4000-8000-000000000002"
        var book = SessionContextBook()
        book.apply(high, vendor: .claude, sessionID: Self.session, at: Self.now)
        try book.save(to: url)

        XCTAssertFalse(book.apply(high, vendor: .claude, sessionID: Self.session, at: Self.now.addingTimeInterval(2)))
        XCTAssertTrue(book.unsaved, "the same number heard later moves the moment")
        try book.save(to: url)
        XCTAssertFalse(book.apply(nil, vendor: .claude, sessionID: fresh, at: Self.now))
        XCTAssertTrue(book.unsaved, "a none for a conversation never heard of")
        try book.save(to: url)

        var read = SessionContextBook.load(from: url)
        XCTAssertFalse(read.apply(low, vendor: .claude, sessionID: Self.session, at: Self.now.addingTimeInterval(1)),
                       "a word older than the moment kept stays out after a restart")
        XCTAssertEqual(read.window(vendor: .claude, ids: [Self.session]), high)
        XCTAssertFalse(read.apply(low, vendor: .claude, sessionID: fresh, at: Self.now.addingTimeInterval(-1)))
        XCTAssertNil(read.window(vendor: .claude, ids: [fresh]))
    }

    /// A conversation whose file was written well after the word kept did
    /// something the helper did not hear — a `/compact` while it was down —
    /// and its number goes; one written within a turn's tail of it stays, as
    /// does one whose file is not found. Task 94, the fourth review round.
    func testAConversationWrittenAfterItsWordIsForgotten() {
        let window = ContextWindow(usedPercentage: 90, totalInputTokens: 180_000, contextWindowSize: 200_000)
        let tail = "1b2c3d4e-0000-4000-8000-000000000003"
        let unknown = "1b2c3d4e-0000-4000-8000-000000000004"
        var book = SessionContextBook()
        for id in [Self.session, tail, unknown] {
            book.apply(window, vendor: .claude, sessionID: id, at: Self.now)
        }
        var asked: [String] = []

        book.forget(outrunBy: { ids in
            asked = ids
            return [
                Self.session: Self.now.addingTimeInterval(SessionContextBook.turnTail + 1),
                tail: Self.now.addingTimeInterval(SessionContextBook.turnTail - 1),
            ]
        })

        XCTAssertEqual(Set(asked), [Self.session, tail, unknown])
        XCTAssertNil(book.window(vendor: .claude, ids: [Self.session]))
        XCTAssertEqual(book.window(vendor: .claude, ids: [tail]), window)
        XCTAssertEqual(book.window(vendor: .claude, ids: [unknown]), window)
        XCTAssertEqual(book.count, 2)
        XCTAssertTrue(book.unsaved)
    }

    /// The conversations' files are looked at where Claude Code keeps them,
    /// the last write of any folder's; an id that is no conversation's is
    /// never made a path.
    func testTheLastWriteIsReadFromClaudeCodesFolders() throws {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let projects = home.appendingPathComponent(".claude/projects", isDirectory: true)
        let first = projects.appendingPathComponent("-a", isDirectory: true)
        let second = projects.appendingPathComponent("-b", isDirectory: true)
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        let older = first.appendingPathComponent(Self.session + ".jsonl")
        let newer = second.appendingPathComponent(Self.session + ".jsonl")
        try Data("{}\n".utf8).write(to: older)
        try Data("{}\n".utf8).write(to: newer)
        try FileManager.default.setAttributes([.modificationDate: Self.now], ofItemAtPath: older.path)
        let later = Self.now.addingTimeInterval(300)
        try FileManager.default.setAttributes([.modificationDate: later], ofItemAtPath: newer.path)
        try Data("{}\n".utf8).write(to: first.appendingPathComponent("missing-id.jsonl"))

        let written = DarwinConversationWrites(home: home)
            .lastWritten(ofClaude: [Self.session, "missing-id", "1b2c3d4e-0000-4000-8000-00000000ffff"])

        XCTAssertEqual(written.keys.sorted(), [Self.session])
        XCTAssertEqual(written[Self.session]?.timeIntervalSince1970 ?? 0, later.timeIntervalSince1970, accuracy: 1)
    }

    /// A file of more conversations than the book keeps gives back the ones
    /// heard from last.
    func testAFileOfTooManyKeepsTheLastHeard() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("session-context.json")
        let records = (0...SessionContextBook.capacity).map { index in
            #"{"vendor":"claude","sessionID":"s\#(index)","heardAt":\#(2_000_000_000 + index),"#
                + #""window":{"usedPercentage":1,"totalInputTokens":1000,"contextWindowSize":200000}}"#
        }
        try Data(("{\"conversations\":[" + records.joined(separator: ",") + "]}").utf8).write(to: url)

        let book = SessionContextBook.load(from: url)

        XCTAssertEqual(book.count, SessionContextBook.capacity)
        XCTAssertNil(book.window(vendor: .claude, ids: ["s0"]), "the one heard from first goes")
        XCTAssertNotNil(book.window(vendor: .claude, ids: ["s\(SessionContextBook.capacity)"]))
    }

    // MARK: - The helper

    /// The status line's context goes on the row of its conversation at
    /// once, published out of cycle; the same numbers again publish nothing.
    func testTheContextGoesOnTheRowAndIsPublishedOnAChange() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring)
        defer { fixture.remove() }
        let running = try await fixture.start()
        await Self.show([Self.row(conversation: Self.session)], in: running.daemon)
        let before = await Self.generation(running.daemon)
        let window = ContextWindow(usedPercentage: 41, totalInputTokens: 123_000, contextWindowSize: 1_000_000)

        _ = try await running.daemon.handle(Self.report(Self.session.uppercased(), context: window))

        let rows = await running.daemon.shared.snapshot()?.agents
        XCTAssertEqual(rows?.map(\.contextWindow), [window])
        let published = await Self.generation(running.daemon)
        XCTAssertEqual(published, before + 1)

        _ = try await running.daemon.handle(
            Self.report(Self.session, context: window, at: Self.now.addingTimeInterval(1)))

        let again = await Self.generation(running.daemon)
        XCTAssertEqual(again, published, "the same numbers again publish nothing")
        await running.runtime.shutdown()
    }

    /// After `/compact` the line says no number until the next answer: the
    /// number before it leaves the row at once.
    func testANullContextTakesTheNumberOffTheRow() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring)
        defer { fixture.remove() }
        let running = try await fixture.start()
        await Self.show([Self.row(conversation: Self.session)], in: running.daemon)
        let window = ContextWindow(usedPercentage: 90, totalInputTokens: 180_000, contextWindowSize: 200_000)
        _ = try await running.daemon.handle(Self.report(Self.session, context: window))
        let before = await Self.generation(running.daemon)

        _ = try await running.daemon.handle(.rateLimits(RateLimitReport(
            sessionID: Self.session, windows: [:], timestamp: Self.now.addingTimeInterval(1), contextCleared: true)))

        let rows = await running.daemon.shared.snapshot()?.agents
        XCTAssertEqual(rows?.map(\.contextWindow), [nil])
        let published = await Self.generation(running.daemon)
        XCTAssertEqual(published, before + 1)
        await running.runtime.shutdown()
    }

    /// A report whose context the last snapshot already says — another
    /// report published it while this one waited — publishes nothing more.
    func testAContextTheSnapshotAlreadySaysPublishesNothing() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring)
        defer { fixture.remove() }
        let running = try await fixture.start()
        let window = ContextWindow(usedPercentage: 41, totalInputTokens: 123_000, contextWindowSize: 1_000_000)
        var row = Self.row(conversation: Self.session)
        row = row.with(contextWindow: window)
        await Self.show([row], in: running.daemon)
        let before = await Self.generation(running.daemon)

        _ = try await running.daemon.handle(Self.report(Self.session, context: window))

        let after = await Self.generation(running.daemon)
        XCTAssertEqual(after, before)
        await running.runtime.shutdown()
    }

    /// A cycle builds its rows, then waits for its turn to publish; a line
    /// heard in that wait is newer than the rows, and the cycle publishes
    /// it, not the number it built with.
    func testACycleDoesNotPublishAnOlderContextOverANewer() async throws {
        let fixture = try DaemonFixture(
            settings: Self.monitoring,
            processes: [[Self.claudeProcess(pid: 5_252)], [Self.claudeProcess(pid: 5_252)]],
            sessionMetadata: AgentSessionMetadata(
                name: "context", reportedState: .waitingInput, sessionIDs: [Self.session])
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        let high = ContextWindow(usedPercentage: 90, totalInputTokens: 180_000, contextWindowSize: 200_000)
        let low = ContextWindow(usedPercentage: 12, totalInputTokens: 24_000, contextWindowSize: 200_000)
        _ = try await running.daemon.handle(Self.report(Self.session, context: high))
        await running.daemon.runSamplingCycle()

        // The cycle builds its rows with 90%, then waits for the turn the
        // test holds; the line says 12% meanwhile.
        _ = await running.daemon.takeLeaseTurn()
        fixture.clock.advance(by: 5)
        let cycle = Task { await running.daemon.runSamplingCycle() }
        let waiting = await DaemonFixture.poll { await !running.daemon.leaseTurnWaiters.isEmpty }
        XCTAssertTrue(waiting, "the cycle never reached the turn")
        _ = try await running.daemon.handle(
            Self.report(Self.session, context: low, at: Self.now.addingTimeInterval(1)))
        await running.daemon.releaseLeaseTurn()
        await cycle.value

        let rows = await running.daemon.shared.snapshot()?.agents
        XCTAssertEqual(rows?.map(\.contextWindow), [low])
        await running.runtime.shutdown()
    }

    /// A key login has no limits and still a context: the report carries the
    /// context alone, and no empty entry of limits is made for the login.
    func testAContextWithoutLimitsMakesNoEntryOfLimits() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring)
        defer { fixture.remove() }
        let running = try await fixture.start()
        await Self.show([Self.row(conversation: Self.session)], in: running.daemon)
        let window = ContextWindow(usedPercentage: 12, totalInputTokens: 24_000, contextWindowSize: 200_000)

        _ = try await running.daemon.handle(Self.report(Self.session, context: window))

        let limits = await running.daemon.rateLimitBook.entries
        XCTAssertEqual(limits, [])
        let stored = try await running.daemon.requireStore().persistence.rateLimits()
        XCTAssertEqual(stored, [])
        let rows = await running.daemon.shared.snapshot()?.agents
        XCTAssertEqual(rows?.map(\.contextWindow), [window])
        await running.runtime.shutdown()
    }

    /// The status line may run before the cycle has a row for the session:
    /// the number is kept all the same, and the cycle that makes the row
    /// puts it there.
    func testAContextHeardBeforeTheRowReachesItWithTheCycle() async throws {
        let fixture = try DaemonFixture(
            settings: Self.monitoring,
            processes: [[Self.claudeProcess(pid: 5_252)]],
            sessionMetadata: AgentSessionMetadata(
                name: "context", reportedState: .waitingInput, sessionIDs: [Self.session])
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        let window = ContextWindow(usedPercentage: 64, totalInputTokens: 192_000, contextWindowSize: 1_000_000)

        _ = try await running.daemon.handle(Self.report(Self.session, context: window))
        await running.daemon.runSamplingCycle()

        let rows = await running.daemon.shared.snapshot()?.agents
        XCTAssertEqual(rows?.map(\.conversationId), [Self.session])
        XCTAssertEqual(rows?.map(\.contextWindow), [window])
        await running.runtime.shutdown()
    }

    /// A helper that restarts still has the numbers of a session that has
    /// said nothing since: the helper writes what it heard — here its last
    /// pass on the way out, the loop's own `sampleOnce()` and not the cases'
    /// `runSamplingCycle()` — and the next helper reads it. The owner's word of 2026-12-07: «контекст показывает
    /// только у твоей сессии. в других нет».
    func testTheContextOutlivesTheHelper() async throws {
        let window = ContextWindow(usedPercentage: 64, totalInputTokens: 192_000, contextWindowSize: 1_000_000)
        let first = try DaemonFixture(settings: Self.monitoring)
        defer { first.remove() }
        let earlier = try await first.start()
        _ = try await earlier.daemon.handle(Self.report(Self.session, context: window))
        await earlier.runtime.shutdown()
        let kept = SessionContextBook.load(from: LiveHelperDaemon.sessionContextURL(in: first.root))
        XCTAssertEqual(kept.window(vendor: .claude, ids: [Self.session]), window)

        let fixture = try DaemonFixture(
            settings: Self.monitoring,
            processes: [[Self.claudeProcess(pid: 5_252)]],
            sessionMetadata: AgentSessionMetadata(
                name: "context", reportedState: .waitingInput, sessionIDs: [Self.session])
        )
        defer { fixture.remove() }
        var book = kept
        try book.save(to: LiveHelperDaemon.sessionContextURL(in: fixture.root))
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()

        let rows = await running.daemon.shared.snapshot()?.agents
        XCTAssertEqual(rows?.map(\.contextWindow), [window])
        await running.runtime.shutdown()
    }

    /// At the start, a number whose conversation was written well after it
    /// was heard is not put on the row: the helper missed what the
    /// conversation did meanwhile, a `/compact` say. Task 94, the fourth
    /// review round.
    func testANumberTheConversationOutranStaysOffTheRow() async throws {
        let window = ContextWindow(usedPercentage: 90, totalInputTokens: 180_000, contextWindowSize: 200_000)
        let fixture = try DaemonFixture(
            settings: Self.monitoring,
            processes: [[Self.claudeProcess(pid: 5_252)]],
            sessionMetadata: AgentSessionMetadata(
                name: "context", reportedState: .waitingInput, sessionIDs: [Self.session])
        )
        defer { fixture.remove() }
        var book = SessionContextBook()
        book.apply(window, vendor: .claude, sessionID: Self.session, at: Self.now.addingTimeInterval(-600))
        try book.save(to: LiveHelperDaemon.sessionContextURL(in: fixture.root))
        fixture.conversationWrites.wrote(Self.session, at: Self.now.addingTimeInterval(-60))
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()

        let rows = await running.daemon.shared.snapshot()?.agents
        XCTAssertEqual(rows?.map(\.contextWindow), [nil])
        await running.runtime.shutdown()
    }

    // MARK: - Support

    private static func report(
        _ sessionID: String, context: ContextWindow?, at moment: Date = now
    ) -> HelperRouteRequest {
        .rateLimits(RateLimitReport(sessionID: sessionID, windows: [:], timestamp: moment, context: context))
    }

    private static func row(id: String = "row-1", conversation: String) -> AgentSession {
        AgentSession(
            id: id, vendor: .claude, state: "working", cwdBasename: "saqlume",
            startedAt: now.addingTimeInterval(-600), conversationId: conversation, pid: 4_242,
            accountSlot: "c2")
    }

    /// Puts `rows` in the last published snapshot, as a cycle would have.
    private static func show(_ rows: [AgentSession], in daemon: LiveHelperDaemon) async {
        await daemon.shared.set(snapshot: Snapshot(
            capturedAt: now,
            host: try! HostSample(
                capturedAt: now, cpuPercent: MachineCPUShare(percent: 1), memoryUsedBytes: 1, memoryTotalBytes: 2),
            agents: rows, incidents: [], settings: monitoring, trackerWorkflowMark: 0, trackerDirectoryMark: 0))
    }

    /// How many snapshots have been published so far.
    private static func generation(_ daemon: LiveHelperDaemon) async -> UInt64 {
        await daemon.shared.numberedSnapshot()?.generation ?? 0
    }

    /// Claude Code as a terminal runs it: a version file.
    private static func claudeProcess(pid: Int32) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(
                pid: pid, startTime: UInt64(now.addingTimeInterval(-600).timeIntervalSince1970 * 1_000_000),
                uid: getuid()),
            parentPID: 1,
            resolvedExecutablePath: "/private/home/.local/share/claude/versions/2.1.337",
            cwd: "/private/saqlume",
            cpuPercent: MachineCPUShare(percent: 0),
            residentBytes: 1_024,
            basename: "claude"
        )
    }
}
