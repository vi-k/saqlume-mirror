import Foundation
import XCTest
@testable import SaqlumeCore

/// A session's own conversation: the owner's messages and the agent's answers
/// one after another, kept by conversation, on disk while the owner keeps
/// them so. «сделать свою собственную историю переписки … по умолчанию
/// только в памяти, но можно включить сохранение, пока жива сессия. /clear
/// очищает» (the owner, 2026-11-12).
final class SessionConversationTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)

    private func folder() -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("conversations-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func files(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { !$0.hasPrefix(".") }
            .sorted()
    }

    func testTheOwnersMessagesAndTheAnswersStandInTurn() throws {
        let book = SessionConversationBook(folder: nil)
        book.add(.prompt, text: "почини панель", vendor: .claude, sessionID: "AAA", at: Self.now)
        book.add(.answer, text: "Починил.\n\n- ряд", vendor: .claude, sessionID: "AAA", at: Self.now + 60)
        book.add(.prompt, text: "влей", vendor: .claude, sessionID: "aaa", at: Self.now + 120)
        book.add(.prompt, text: "чужое", vendor: .claude, sessionID: "BBB", at: Self.now)

        let found = try XCTUnwrap(book.conversation(vendor: .claude, ids: [nil, "AAA"]))
        XCTAssertEqual(found.key, "claude:aaa")
        XCTAssertEqual(found.entries, [
            ConversationEntry(kind: .prompt, text: "почини панель", at: Self.now),
            ConversationEntry(kind: .answer, text: "Починил.\n\n- ряд", at: Self.now + 60),
            ConversationEntry(kind: .prompt, text: "влей", at: Self.now + 120),
        ])
        XCTAssertEqual(book.entries(key: "claude:aaa"), found.entries)
        XCTAssertNil(book.conversation(vendor: .codex, ids: ["AAA"]), "another vendor's")
        XCTAssertEqual(book.entries(key: "claude:nobody"), [])
    }

    /// The message the helper makes of a picker answer keeps the marks of its
    /// questions on the way to History, which inks them: «в истории и сводке
    /// в строке после пикера сделай вопрос со стрелкой другим цветом» (the
    /// owner, 2026-11-13). The book is the seam the window reads, and the
    /// first cut lost them here. What the agent says keeps no such mark.
    func testAPickerAnswerKeepsTheMarksOfItsQuestions() throws {
        let book = SessionConversationBook(folder: nil)
        let picked = "\u{1C}Фрукт →\u{1D} Яблоко; \u{1C}Цвет →\u{1D} Зелёный"
        book.add(.prompt, text: picked, vendor: .claude, sessionID: "AAA", at: Self.now)
        book.add(.answer, text: "\u{1C}Фрукт →\u{1D} ок", vendor: .claude, sessionID: "AAA", at: Self.now + 60)
        book.addUnlessSaid(.task, text: "\u{1C}Задача\u{1D}", vendor: .claude, sessionID: "AAA", at: Self.now + 60)

        let found = try XCTUnwrap(book.conversation(vendor: .claude, ids: ["AAA"]))
        XCTAssertEqual(found.entries.map(\.text), [picked, "Фрукт → ок", "Задача"])
    }

    /// `/clear` ends the conversation: its `SessionEnd`.
    func testAnEndedConversationGoesFromMemoryAndDisk() {
        let folder = folder()
        let book = SessionConversationBook(folder: folder)
        book.add(.prompt, text: "привет", vendor: .claude, sessionID: "AAA", at: Self.now)
        book.add(.prompt, text: "другая", vendor: .codex, sessionID: "t-1", at: Self.now)
        XCTAssertEqual(files(in: folder), ["claude-aaa.jsonl", "codex-t-1.jsonl"])

        book.drop(vendor: .claude, sessionID: "AAA")
        XCTAssertNil(book.conversation(vendor: .claude, ids: ["AAA"]))
        XCTAssertEqual(files(in: folder), ["codex-t-1.jsonl"])
    }

    func testAKeptConversationIsReadAgainAndAForgottenOneGoes() throws {
        let folder = folder()
        let book = SessionConversationBook(folder: folder)
        book.add(.prompt, text: "свежая", vendor: .claude, sessionID: "AAA", at: Self.now)
        book.add(.answer, text: "ответ", vendor: .claude, sessionID: "AAA", at: Self.now + 1)
        book.add(.prompt, text: "старая", vendor: .claude, sessionID: "OLD", at: Self.now - 4 * 24 * 3600)
        let mode = try FileManager.default
            .attributesOfItem(atPath: folder.appendingPathComponent("claude-aaa.jsonl").path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)

        let again = SessionConversationBook(folder: folder, now: Self.now)
        XCTAssertEqual(again.conversation(vendor: .claude, ids: ["AAA"])?.entries.map(\.text), ["свежая", "ответ"])
        XCTAssertNil(again.conversation(vendor: .claude, ids: ["OLD"]))
        XCTAssertEqual(files(in: folder), ["claude-aaa.jsonl"], "the forgotten one's file goes")
    }

    /// An agent that leaves keeps its conversation, which it may take up
    /// again; one nobody adds to goes when another is added to.
    func testAConversationNobodyAddsToGoesWhenAnotherIsAddedTo() {
        let folder = folder()
        let book = SessionConversationBook(folder: folder)
        book.add(.prompt, text: "старая", vendor: .claude, sessionID: "OLD", at: Self.now)
        book.add(.prompt, text: "свежая", vendor: .claude, sessionID: "AAA", at: Self.now + 60)
        let almost = Self.now + SessionConversationBook.keptFor - 1
        book.add(.answer, text: "ответ", vendor: .claude, sessionID: "AAA", at: almost)
        XCTAssertNotNil(book.conversation(vendor: .claude, ids: ["OLD"]), "not yet")

        book.add(.answer, text: "ещё", vendor: .claude, sessionID: "AAA", at: almost + 1)
        XCTAssertNil(book.conversation(vendor: .claude, ids: ["OLD"]))
        XCTAssertEqual(book.conversation(vendor: .claude, ids: ["AAA"])?.entries.count, 3)
        XCTAssertEqual(files(in: folder), ["claude-aaa.jsonl"])
    }

    /// «Беседу хранить всегда на диске» (the owner's task 296): a book with
    /// a folder writes the conversation there at its first message, and a
    /// book made later reads it back.
    func testAConversationIsWrittenToItsFolderAtOnce() {
        let folder = folder()
        let book = SessionConversationBook(folder: folder)
        book.add(.prompt, text: "привет", vendor: .claude, sessionID: "AAA", at: Self.now)
        XCTAssertEqual(files(in: folder), ["claude-aaa.jsonl"])
        XCTAssertEqual(
            SessionConversationBook(folder: folder, now: Self.now)
                .conversation(vendor: .claude, ids: ["AAA"])?.entries.count,
            1
        )
    }

    func testAnEntryIsCutAndTheOldestGoPastTheMost() throws {
        let book = SessionConversationBook(folder: nil)
        book.add(
            .prompt, text: String(repeating: "я", count: 20_001) + "\u{1B}", vendor: .claude, sessionID: "A",
            at: Self.now
        )
        let first = try XCTUnwrap(book.conversation(vendor: .claude, ids: ["A"])?.entries.first)
        XCTAssertEqual(first.text.count, 20_000)
        XCTAssertTrue(first.text.hasSuffix("…"))

        for index in 0 ..< SessionConversationBook.mostEntries {
            book.add(.answer, text: "\(index)", vendor: .claude, sessionID: "A", at: Self.now)
        }
        let entries = try XCTUnwrap(book.conversation(vendor: .claude, ids: ["A"])?.entries)
        XCTAssertEqual(entries.count, SessionConversationBook.mostEntries)
        XCTAssertEqual(entries.first?.text, "0")
        XCTAssertEqual(entries.last?.text, "\(SessionConversationBook.mostEntries - 1)")
        // Kept at its most, as long after one more: the mark changes all the
        // same, or the window reads nothing new in it.
        let full = book.mark(vendor: .claude, ids: ["A"])
        XCTAssertEqual(full?.length, SessionConversationBook.mostEntries)
        XCTAssertEqual(full?.dropped, 1)
        book.add(.answer, text: "ещё", vendor: .claude, sessionID: "A", at: Self.now)
        let after = book.mark(vendor: .claude, ids: ["A"])
        XCTAssertEqual(after?.length, SessionConversationBook.mostEntries)
        XCTAssertNotEqual(after, full)
        // A conversation under the most has none gone.
        book.add(.answer, text: "раз", vendor: .claude, sessionID: "B", at: Self.now)
        XCTAssertNil(book.mark(vendor: .claude, ids: ["B"])?.dropped)
    }

    /// «не слишком ли маленькое ограничение в 1000?» (the owner,
    /// 2026-11-26): a message is one more line at the end of its file, the
    /// file written whole only once the lines past the most are many; read
    /// again, the conversation is the same, its count of the gone with it.
    func testAMessageIsOneMoreLineAndTheFileIsWrittenWholeOnlyAtTimes() throws {
        let folder = folder()
        let book = SessionConversationBook(folder: folder)
        let url = folder.appendingPathComponent("claude-aaa.jsonl")
        func lines() throws -> [String] {
            try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init)
        }
        book.add(.prompt, text: "первая", vendor: .claude, sessionID: "AAA", at: Self.now)
        book.add(.answer, text: "вторая\nв две строки", vendor: .claude, sessionID: "AAA", at: Self.now + 1)
        let two = try lines()
        XCTAssertEqual(two.count, 3, "its head and a line a message")
        XCTAssertTrue(two[0].contains("\"version\":2"))
        XCTAssertTrue(two[2].contains("вторая\\nв две строки"))

        let most = SessionConversationBook.mostEntries
        for index in 0 ..< most {
            book.add(.answer, text: "\(index)", vendor: .claude, sessionID: "AAA", at: Self.now + 2)
        }
        // Past the most by two: the lines of the two gone are still there.
        XCTAssertEqual(try lines().count, 1 + most + 2)
        let again = SessionConversationBook(folder: folder, now: Self.now)
        XCTAssertEqual(again.entries(key: "claude:aaa"), book.entries(key: "claude:aaa"))
        XCTAssertEqual(again.mark(vendor: .claude, ids: ["AAA"]), book.mark(vendor: .claude, ids: ["AAA"]))
        XCTAssertEqual(again.mark(vendor: .claude, ids: ["AAA"])?.dropped, 2)
        XCTAssertEqual(try lines().count, 1 + most, "read again, written whole")

        for index in 0 ..< SessionConversationBook.compactPast {
            again.add(.answer, text: "ещё \(index)", vendor: .claude, sessionID: "AAA", at: Self.now + 3)
        }
        XCTAssertEqual(try lines().count, 1 + most + SessionConversationBook.compactPast)
        again.add(.answer, text: "последняя", vendor: .claude, sessionID: "AAA", at: Self.now + 4)
        XCTAssertEqual(try lines().count, 1 + most, "past the lines it may carry, written whole")
        let third = SessionConversationBook(folder: folder, now: Self.now)
        XCTAssertEqual(third.entries(key: "claude:aaa"), again.entries(key: "claude:aaa"))
        XCTAssertEqual(third.mark(vendor: .claude, ids: ["AAA"])?.dropped, 2 + SessionConversationBook.compactPast + 1)
    }

    /// A helper that stopped while writing a line leaves it cut short: the
    /// rest is read, and the file written again whole.
    func testALineCutShortIsLeftOut() throws {
        let folder = folder()
        let book = SessionConversationBook(folder: folder)
        book.add(.prompt, text: "раз", vendor: .claude, sessionID: "AAA", at: Self.now)
        book.add(.answer, text: "два", vendor: .claude, sessionID: "AAA", at: Self.now + 1)
        let url = folder.appendingPathComponent("claude-aaa.jsonl")
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"at\":\"2033-05-18T03:3".utf8))
        try handle.close()

        let again = SessionConversationBook(folder: folder, now: Self.now)
        XCTAssertEqual(again.entries(key: "claude:aaa").map(\.text), ["раз", "два"])
        again.add(.prompt, text: "три", vendor: .claude, sessionID: "AAA", at: Self.now + 2)
        let third = SessionConversationBook(folder: folder, now: Self.now)
        XCTAssertEqual(third.entries(key: "claude:aaa").map(\.text), ["раз", "два", "три"])
    }

    /// A file of the first form, one document of every message, is read and
    /// written again in lines.
    func testAFileOfTheFirstFormIsWrittenAgainInLines() throws {
        let folder = folder()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let first = """
        {"entries":[{"at":"2033-05-18T03:33:20Z","kind":"prompt","text":"старая"}],"key":"claude:aaa","version":1}
        """
        try Data(first.utf8).write(to: folder.appendingPathComponent("claude-aaa.json"))

        let book = SessionConversationBook(folder: folder, now: Self.now)
        XCTAssertEqual(book.entries(key: "claude:aaa").map(\.text), ["старая"])
        XCTAssertEqual(files(in: folder), ["claude-aaa.jsonl"])
        book.add(.answer, text: "новая", vendor: .claude, sessionID: "AAA", at: Self.now)
        let again = SessionConversationBook(folder: folder, now: Self.now)
        XCTAssertEqual(again.entries(key: "claude:aaa").map(\.text), ["старая", "новая"])
    }

    /// The window reads what it has not: the entries from where it stopped,
    /// counted over the whole conversation, while it is the same one.
    func testTheWindowReadsTheEntriesFromWhereItStopped() throws {
        let book = SessionConversationBook(folder: nil)
        XCTAssertNil(book.slice(key: "claude:a"))
        book.add(.prompt, text: "0", vendor: .claude, sessionID: "A", at: Self.now)
        book.add(.answer, text: "1", vendor: .claude, sessionID: "A", at: Self.now)
        let whole = try XCTUnwrap(book.slice(key: "claude:a"))
        XCTAssertEqual(whole.from, 0)
        XCTAssertEqual(whole.dropped, 0)
        XCTAssertEqual(whole.entries.map(\.text), ["0", "1"])

        book.add(.prompt, text: "2", vendor: .claude, sessionID: "A", at: Self.now)
        let more = try XCTUnwrap(book.slice(key: "claude:a", since: 2, run: whole.run))
        XCTAssertEqual(more.run, whole.run)
        XCTAssertEqual(more.from, 2)
        XCTAssertEqual(more.entries.map(\.text), ["2"])
        XCTAssertEqual(book.slice(key: "claude:a", since: 3, run: whole.run)?.entries, [])
        XCTAssertEqual(book.slice(key: "claude:a", since: 2, run: "another")?.from, 0, "another run: the whole")
        XCTAssertEqual(book.slice(key: "claude:a", since: 9, run: whole.run)?.from, 0, "past its end: the whole")

        // Past the most, the gone counted in: the window behind them reads
        // the whole of what is kept.
        for index in 3 ..< SessionConversationBook.mostEntries + 5 {
            book.add(.answer, text: "\(index)", vendor: .claude, sessionID: "A", at: Self.now)
        }
        let late = try XCTUnwrap(book.slice(key: "claude:a", since: 2, run: whole.run))
        XCTAssertEqual(late.dropped, 5)
        XCTAssertEqual(late.from, 5)
        XCTAssertEqual(late.entries.first?.text, "5")
        let tail = try XCTUnwrap(
            book.slice(key: "claude:a", since: SessionConversationBook.mostEntries + 3, run: whole.run)
        )
        XCTAssertEqual(tail.entries.map(\.text), ["\(SessionConversationBook.mostEntries + 3)",
                                                 "\(SessionConversationBook.mostEntries + 4)"])

        // Ended and begun again under the same id: another run.
        book.drop(vendor: .claude, sessionID: "A")
        book.add(.prompt, text: "снова", vendor: .claude, sessionID: "A", at: Self.now)
        let begun = try XCTUnwrap(book.slice(key: "claude:a", since: 0, run: whole.run))
        XCTAssertNotEqual(begun.run, whole.run)
        XCTAssertEqual(begun.entries.map(\.text), ["снова"])
    }

    /// A conversation larger than a page is answered a page at a time, each
    /// saying whether more follows: answered whole, a long one went past the
    /// line the window reads (1 MiB) and History stood empty (2026-11-26).
    func testALongConversationIsReadAPageAtATime() throws {
        let book = SessionConversationBook(folder: nil)
        let text = String(repeating: "я", count: 10_000)
        for _ in 0 ..< 40 {
            book.add(.answer, text: text, vendor: .claude, sessionID: "A", at: Self.now)
        }
        var since: Int?
        var run: String?
        var read: [ConversationEntry] = []
        var pages = 0
        while true {
            let page = try XCTUnwrap(book.slice(key: "claude:a", since: since, run: run))
            pages += 1
            XCTAssertEqual(page.from, read.count)
            XCTAssertFalse(page.entries.isEmpty)
            let bytes = page.entries.reduce(0) { $0 + $1.text.utf8.count }
            XCTAssertLessThanOrEqual(bytes, SessionConversationBook.pageBytes)
            read += page.entries
            (since, run) = (page.from + page.entries.count, page.run)
            guard page.more else { break }
        }
        XCTAssertGreaterThan(pages, 1)
        XCTAssertEqual(read.count, 40)

        // An entry larger than the page still comes, alone on its page.
        let small = SessionConversationBook(folder: nil)
        small.add(.answer, text: text, vendor: .claude, sessionID: "A", at: Self.now)
        small.add(.answer, text: "ещё", vendor: .claude, sessionID: "A", at: Self.now)
        let first = try XCTUnwrap(small.slice(key: "claude:a", pageBytes: 100))
        XCTAssertEqual(first.entries.count, 1)
        XCTAssertTrue(first.more)
        let second = try XCTUnwrap(small.slice(key: "claude:a", since: 1, run: first.run, pageBytes: 100))
        XCTAssertEqual(second.entries.map(\.text), ["ещё"])
        XCTAssertFalse(second.more)
    }

    func testEmptyWordsAreNotAnEntry() {
        let book = SessionConversationBook(folder: nil)
        book.add(.answer, text: " \n\n ", vendor: .claude, sessionID: "A", at: Self.now)
        XCTAssertNil(book.conversation(vendor: .claude, ids: ["A"]))
    }

    /// The session's own word of its work, «Задача» and «Сейчас» (the owner,
    /// 2026-11-12): a line goes in when it says something else than the last
    /// one of its kind, a prompt between them or not.
    func testASummaryLineGoesInOnlyWhenItSaysSomethingNew() throws {
        let book = SessionConversationBook(folder: nil)
        func say(_ kind: ConversationEntryKind, _ text: String, _ minute: Double) {
            book.addUnlessSaid(kind, text: text, vendor: .claude, sessionID: "A", at: Self.now + minute * 60)
        }
        say(.task, "Чиню панель", 0)
        say(.now, "читаю тесты", 1)
        say(.task, "Чиню панель", 2)
        book.add(.prompt, text: "дальше", vendor: .claude, sessionID: "A", at: Self.now + 180)
        say(.now, "читаю тесты", 4)
        say(.now, "пишу код", 5)
        say(.task, "Чиню окно", 6)

        let found = try XCTUnwrap(book.conversation(vendor: .claude, ids: ["A"]))
        XCTAssertEqual(found.entries, [
            ConversationEntry(kind: .task, text: "Чиню панель", at: Self.now),
            ConversationEntry(kind: .now, text: "читаю тесты", at: Self.now + 60),
            ConversationEntry(kind: .prompt, text: "дальше", at: Self.now + 180),
            ConversationEntry(kind: .now, text: "пишу код", at: Self.now + 300),
            ConversationEntry(kind: .task, text: "Чиню окно", at: Self.now + 360),
        ])
    }

    // MARK: Taken from the agent's own record

    /// A source whose entries are read only when asked, and counted.
    private final class Source: @unchecked Sendable {
        let lock = NSLock()
        var reads = 0
        var stamp = ConversationSource.Stamp(modified: 1, size: 10)
        var entries: [ConversationEntry]

        init(_ entries: [ConversationEntry]) { self.entries = entries }

        var source: ConversationSource {
            let entries = lock.withLock { self.entries }
            return ConversationSource(stamp: lock.withLock { stamp }, read: { [self] in
                lock.withLock { reads += 1 }
                return entries
            })
        }
    }

    private static let old = [
        ConversationEntry(kind: .prompt, text: "почини панель", at: now - 30 * 24 * 3600),
        ConversationEntry(kind: .answer, text: "Починил.", at: now - 30 * 24 * 3600 + 60),
    ]

    /// A sleeping job's conversation the book forgot is taken from Claude
    /// Code's transcript and shown as the book's own: «да, бери старые из
    /// журнала claude code» (the owner, 2026-11-29). Read again only when
    /// the transcript changed.
    func testAConversationTheBookHasNoneOfIsTakenFromItsRecord() throws {
        let folder = folder()
        let book = SessionConversationBook(folder: folder, now: Self.now)
        let source = Source(Self.old)

        book.borrow(vendor: .claude, sessionID: "AAA") { source.source }
        book.borrow(vendor: .claude, sessionID: "AAA") { source.source }

        XCTAssertEqual(source.reads, 1, "the same transcript is read once")
        XCTAssertEqual(book.mark(vendor: .claude, ids: ["aaa"]), ConversationMark(key: "claude:aaa", length: 2))
        XCTAssertEqual(book.entries(key: "claude:aaa"), Self.old)
        XCTAssertEqual(book.slice(key: "claude:aaa")?.entries, Self.old)
        XCTAssertEqual(files(in: folder), [], "not saved: it is the transcript's")

        source.lock.withLock { source.stamp = ConversationSource.Stamp(modified: 2, size: 20) }
        source.lock.withLock { source.entries.append(ConversationEntry(kind: .prompt, text: "ещё", at: Self.now)) }
        book.borrow(vendor: .claude, sessionID: "AAA") { source.source }
        XCTAssertEqual(source.reads, 2, "a changed transcript is read again")
        XCTAssertEqual(book.mark(vendor: .claude, ids: ["aaa"])?.length, 3)
    }

    /// The first message of the woken job goes on with the conversation
    /// taken, in the same run: the window keeps what it read and asks only
    /// for the new entry. Saved from then on, and kept as any other.
    func testAMessageGoesOnWithTheConversationTaken() throws {
        let folder = folder()
        let book = SessionConversationBook(folder: folder, now: Self.now)
        let source = Source(Self.old)
        book.borrow(vendor: .claude, sessionID: "AAA") { source.source }
        let run = try XCTUnwrap(book.slice(key: "claude:aaa")?.run)

        book.add(.prompt, text: "продолжай", vendor: .claude, sessionID: "AAA", at: Self.now)

        let slice = try XCTUnwrap(book.slice(key: "claude:aaa", since: 2, run: run))
        XCTAssertEqual(slice.run, run)
        XCTAssertEqual(slice.from, 2)
        XCTAssertEqual(slice.entries.map(\.text), ["продолжай"])
        XCTAssertEqual(files(in: folder), ["claude-aaa.jsonl"])
        let again = SessionConversationBook(folder: folder, now: Self.now)
        XCTAssertEqual(again.entries(key: "claude:aaa").map(\.text), ["почини панель", "Починил.", "продолжай"])

        book.borrow(vendor: .claude, sessionID: "AAA") { XCTFail("the book has its own"); return nil }
    }

    /// A transcript with nothing said in it, or gone, gives no
    /// conversation; `/clear` drops a taken one as it drops the book's own.
    func testANoRecordOrAnEmptyOneGivesNoConversation() {
        let book = SessionConversationBook(folder: nil)
        let source = Source(Self.old)
        book.borrow(vendor: .claude, sessionID: "AAA") { source.source }
        book.borrow(vendor: .claude, sessionID: "AAA") { nil }
        XCTAssertNil(book.mark(vendor: .claude, ids: ["AAA"]), "the transcript is gone")

        book.borrow(vendor: .claude, sessionID: "BBB") { Source([]).source }
        XCTAssertNil(book.mark(vendor: .claude, ids: ["BBB"]), "nothing said")

        book.borrow(vendor: .claude, sessionID: "CCC") { source.source }
        book.drop(vendor: .claude, sessionID: "CCC")
        XCTAssertNil(book.mark(vendor: .claude, ids: ["CCC"]))
    }

    /// A question codex asked while its turn goes on stays open until the
    /// owner's message or the turn's end comes after it, by the moment and
    /// not by the place in the book: the window's line answers nothing, and
    /// an error of the turn may be written before a question asked earlier
    /// (task 403). The mark of a question outlives the book's file.
    func testACodexQuestionIsOpenUntilAnAnswerOrTheTurnsEndComesAfterIt() throws {
        let folder = folder()
        let book = SessionConversationBook(folder: folder)
        func open(_ book: SessionConversationBook) -> [String] {
            book.openQuestions(vendor: .codex, sessionID: "T") { !$0.text.hasPrefix("Saqlume:") }.map(\.text)
        }
        book.add(.prompt, text: "сделай", vendor: .codex, sessionID: "T", at: Self.now)
        book.add(.message, text: "Пишу.", vendor: .codex, sessionID: "T", at: Self.now + 5)
        book.add(.message, text: "Какой вид?", vendor: .codex, sessionID: "T", at: Self.now + 10, asks: true)
        XCTAssertEqual(open(book), ["Какой вид?"], "a message is no question")
        book.add(.prompt, text: "Saqlume: строка окна", vendor: .codex, sessionID: "T", at: Self.now + 20)
        book.add(.message, text: "Куда класть?", vendor: .codex, sessionID: "T", at: Self.now + 30, asks: true)
        XCTAssertEqual(open(book), ["Какой вид?", "Куда класть?"], "the window's line answers nothing")
        XCTAssertEqual(
            open(SessionConversationBook(folder: folder, now: Self.now + 31)), ["Какой вид?", "Куда класть?"],
            "read again from its file"
        )
        book.add(.prompt, text: "короткий", vendor: .codex, sessionID: "T", at: Self.now + 40)
        XCTAssertEqual(open(book), [])

        book.add(.message, text: "Ещё вопрос?", vendor: .codex, sessionID: "T", at: Self.now + 50, asks: true)
        book.add(.answer, text: "Готово.", vendor: .codex, sessionID: "T", at: Self.now + 60)
        XCTAssertEqual(open(book), [], "the turn's answer ends it")

        // The error is written first, and it came later than the question.
        book.add(.failure, text: "rate_limit", vendor: .codex, sessionID: "T", at: Self.now + 80)
        book.add(.message, text: "Поздний?", vendor: .codex, sessionID: "T", at: Self.now + 75, asks: true)
        XCTAssertEqual(open(book), [])
    }

    // MARK: Pictures (task 405)

    private static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 7, 7])

    /// A picture file of its own content [tail], beside the book's folder.
    private func picture(_ tail: UInt8, named name: String = "shot.png") throws -> String {
        let source = folder()
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let path = source.appendingPathComponent(name).path
        XCTAssertTrue(FileManager.default.createFile(atPath: path, contents: Self.png + Data([tail])))
        return path
    }

    private func pictures(of book: SessionConversationBook, key: String) -> [String] {
        guard let folder = book.picturesFolder(of: key) else { return [] }
        return files(in: folder)
    }

    /// «картинка стоит в Беседе у своего сообщения» (requirement 1): the
    /// prompt keeps copies of its pictures, read again with it; the
    /// conversation's end takes them away (requirement 5).
    func testAPromptKeepsCopiesOfItsPicturesWhileItLives() throws {
        let folder = folder()
        let book = SessionConversationBook(folder: folder)
        let first = try picture(1)
        let second = try picture(2)
        let names = book.keepPictures(copiesOf: [first, second, first + ".gone.png"], vendor: .claude, sessionID: "AAA")
        XCTAssertEqual(names.count, 2, "the one that cannot be is passed over")
        book.add(.prompt, text: "[Image #1] [Image #2] вот", vendor: .claude, sessionID: "AAA", at: Self.now, pictures: names)

        XCTAssertEqual(files(in: folder), ["claude-aaa.jsonl", "claude-aaa.pictures"])
        XCTAssertEqual(pictures(of: book, key: "claude:aaa"), names.sorted())
        try FileManager.default.removeItem(atPath: first)
        let again = SessionConversationBook(folder: folder, now: Self.now)
        XCTAssertEqual(again.entries(key: "claude:aaa").first?.pictures, names)
        XCTAssertEqual(pictures(of: again, key: "claude:aaa"), names.sorted(), "a copy, not the file it came from")

        again.drop(vendor: .claude, sessionID: "AAA")
        XCTAssertEqual(files(in: folder), [])
    }

    /// A message of pictures alone (requirement 4) is a prompt with no words;
    /// no words and no pictures are still no entry.
    func testAPromptOfPicturesAloneIsKeptWithNoWords() throws {
        let book = SessionConversationBook(folder: folder())
        let names = book.keepPictures(copiesOf: [try picture(1)], vendor: .codex, sessionID: "T")
        book.add(.prompt, text: " \n", vendor: .codex, sessionID: "T", at: Self.now, pictures: names)
        book.add(.prompt, text: " ", vendor: .codex, sessionID: "T", at: Self.now + 1)
        book.add(.answer, text: "", vendor: .codex, sessionID: "T", at: Self.now + 2, pictures: names)

        XCTAssertEqual(book.entries(key: "codex:t"), [
            ConversationEntry(kind: .prompt, text: "", at: Self.now, pictures: names),
        ])
    }

    /// One picture is one file, sent twice or under two names; a book in
    /// memory keeps none.
    func testOnePictureIsOneFileAndABookInMemoryKeepsNone() throws {
        let book = SessionConversationBook(folder: folder())
        let once = book.keepPictures(copiesOf: [try picture(1, named: "a.png")], vendor: .claude, sessionID: "A")
        let twice = book.keepPictures(copiesOf: [try picture(1, named: "b.PNG")], vendor: .claude, sessionID: "A")
        XCTAssertEqual(once, twice)
        XCTAssertEqual(pictures(of: book, key: "claude:a").count, 1)

        let memory = SessionConversationBook(folder: nil)
        XCTAssertEqual(memory.keepPictures(copiesOf: [try picture(1)], vendor: .claude, sessionID: "A"), [])
        XCTAssertNil(memory.picturesFolder(of: "claude:a"))
    }

    /// A conversation forgotten, or one whose file is gone, takes its pictures
    /// with it: when another is added to, and when the book is made.
    func testAForgottenConversationTakesItsPictures() throws {
        let folder = folder()
        let book = SessionConversationBook(folder: folder)
        let old = book.keepPictures(copiesOf: [try picture(1)], vendor: .claude, sessionID: "OLD")
        book.add(.prompt, text: "старая", vendor: .claude, sessionID: "OLD", at: Self.now, pictures: old)
        let lost = book.keepPictures(copiesOf: [try picture(2)], vendor: .claude, sessionID: "LOST")
        book.add(.prompt, text: "потерянная", vendor: .claude, sessionID: "LOST", at: Self.now, pictures: lost)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("claude-lost.jsonl"))
        XCTAssertEqual(files(in: folder), ["claude-lost.pictures", "claude-old.jsonl", "claude-old.pictures"])

        let again = SessionConversationBook(folder: folder, now: Self.now)
        XCTAssertEqual(files(in: folder), ["claude-old.jsonl", "claude-old.pictures"], "no file, no pictures")
        again.add(.prompt, text: "свежая", vendor: .claude, sessionID: "NEW", at: Self.now + SessionConversationBook.keptFor)
        XCTAssertEqual(files(in: folder), ["claude-new.jsonl"])
    }

    /// The pictures of messages gone past the most go with them, the file
    /// written whole or not (the owner's answer to question 5 of task 405);
    /// those still named stay.
    func testPicturesOfMessagesPastTheMostGoWithTheirLines() throws {
        let folder = folder()
        let book = SessionConversationBook(folder: folder)
        let gone = book.keepPictures(copiesOf: [try picture(1)], vendor: .claude, sessionID: "A")
        book.add(.prompt, text: "первая", vendor: .claude, sessionID: "A", at: Self.now, pictures: gone)
        let stays = book.keepPictures(copiesOf: [try picture(2)], vendor: .claude, sessionID: "A")
        book.add(.prompt, text: "вторая", vendor: .claude, sessionID: "A", at: Self.now, pictures: stays)
        for index in 0 ..< SessionConversationBook.mostEntries - 1 {
            book.add(.answer, text: "\(index)", vendor: .claude, sessionID: "A", at: Self.now)
        }
        XCTAssertEqual(pictures(of: book, key: "claude:a"), stays, "gone with its message")

        let again = SessionConversationBook(folder: folder, now: Self.now)
        XCTAssertEqual(again.entries(key: "claude:a").first?.pictures, stays)
        XCTAssertEqual(pictures(of: again, key: "claude:a"), stays, "written whole, the first one's goes")
    }

    /// A copy made for a prompt not written yet is not taken for one no
    /// entry names, when the file is written whole meanwhile.
    func testAPictureOfAPromptToComeStaysWhenTheFileIsWrittenWhole() throws {
        let folder = folder()
        let book = SessionConversationBook(folder: folder)
        let names = book.keepPictures(copiesOf: [try picture(1)], vendor: .claude, sessionID: "A")
        book.add(.task, text: "задача", vendor: .claude, sessionID: "A", at: Self.now)
        XCTAssertEqual(pictures(of: book, key: "claude:a"), names, "the first line writes the file whole")
        book.add(.prompt, text: "вот", vendor: .claude, sessionID: "A", at: Self.now, pictures: names)
        XCTAssertEqual(book.entries(key: "claude:a").last?.pictures, names)

        let unnamed = book.keepPictures(copiesOf: [try picture(2)], vendor: .claude, sessionID: "B")
        book.letGo(unnamed, vendor: .claude, sessionID: "B")
        book.add(.task, text: "задача", vendor: .claude, sessionID: "B", at: Self.now)
        XCTAssertEqual(pictures(of: book, key: "claude:b"), [], "let go, it is one no entry names")
    }

    /// A line that reached its file neither appended nor written whole: the
    /// next message writes the file whole, so after the helper starts again
    /// each entry stands at the place it had (the review of task 405,
    /// round 3, finding 2: a place names a prompt).
    func testAMessageThatMissedItsFileHasTheNextWriteItWhole() throws {
        let folder = folder()
        let book = SessionConversationBook(folder: folder)
        let url = folder.appendingPathComponent("claude-a.jsonl")
        book.add(.prompt, text: "раз", vendor: .claude, sessionID: "A", at: Self.now)
        book.add(.answer, text: "два", vendor: .claude, sessionID: "A", at: Self.now)
        let manager = FileManager.default
        try manager.setAttributes([.posixPermissions: 0o400], ofItemAtPath: url.path)
        try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        book.add(.prompt, text: "пропала", vendor: .claude, sessionID: "A", at: Self.now)
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        book.add(.answer, text: "четыре", vendor: .claude, sessionID: "A", at: Self.now)

        let again = SessionConversationBook(folder: folder, now: Self.now)
        XCTAssertEqual(again.entries(key: "claude:a").map(\.text), ["раз", "два", "пропала", "четыре"])
    }

    /// The window gets each picture by its whole path, and a page counts it
    /// (the review of task 405, round 2, finding 8).
    func testAPageCountsThePathsOfItsPictures() throws {
        let book = SessionConversationBook(folder: folder())
        let names = book.keepPictures(copiesOf: [try picture(1)], vendor: .claude, sessionID: "A")
        let many = Array(repeating: names[0], count: 64)
        book.add(.prompt, text: "раз", vendor: .claude, sessionID: "A", at: Self.now, pictures: many)
        book.add(.prompt, text: "два", vendor: .claude, sessionID: "A", at: Self.now, pictures: many)
        let path = try XCTUnwrap(book.picturesFolder(of: "claude:a")).path.utf8.count + 1 + names[0].utf8.count

        let page = try XCTUnwrap(book.slice(key: "claude:a", pageBytes: 64 * path + 10))
        XCTAssertEqual(page.entries.map(\.text), ["раз"])
        XCTAssertTrue(page.more)
    }

    // MARK: Codex's pictures, read after their prompt (task 405)

    private func codexPictures(
        _ book: SessionConversationBook, _ tail: UInt8, words: String, at moment: Date, mayPrompt: Bool = true
    ) -> (place: SessionConversationBook.PicturesPlace, names: [String]) {
        let kept = book.keepPictures([(Self.png + Data([tail]), "png")], vendor: .codex, sessionID: "T")
        let place = book.placePictures(
            kept.map(\.name), made: kept.filter(\.made).map(\.name), words: words, at: moment,
            mayPrompt: mayPrompt, vendor: .codex, sessionID: "T"
        )
        return (place, kept.map(\.name))
    }

    /// The pictures codex's file gives stand at the prompt its hook wrote
    /// before them, by its place; another prompt with the same words keeps
    /// its own, and one read after the next prompt still finds its own.
    func testCodexPicturesStandAtTheirOwnPrompt() throws {
        let book = SessionConversationBook(folder: folder())
        book.add(.prompt, text: "[Image #1] посмотри", vendor: .codex, sessionID: "T", at: Self.now)
        book.add(.answer, text: "Смотрю.", vendor: .codex, sessionID: "T", at: Self.now + 3)
        book.add(.prompt, text: "посмотри", vendor: .codex, sessionID: "T", at: Self.now + 10)
        book.add(.prompt, text: "посмотри", vendor: .codex, sessionID: "T", at: Self.now + 20)

        let first = codexPictures(book, 1, words: "посмотри", at: Self.now + 0.1)
        let third = codexPictures(book, 3, words: "посмотри", at: Self.now + 20.1)
        let second = codexPictures(book, 2, words: "  посмотри\n", at: Self.now + 10.2)
        XCTAssertEqual([first.place, second.place, third.place], [.put, .put, .put])

        let pictures = book.entries(key: "codex:t").filter { $0.kind == .pictures }
        XCTAssertEqual(pictures.map(\.of), [0, 3, 2])
        XCTAssertEqual(pictures.map(\.pictures), [first.names, third.names, second.names])
        XCTAssertEqual(pictures.map(\.text), ["", "", ""])
    }

    /// Pictures read again stand once: after the helper started again too,
    /// when the book keeps whole seconds and the next prompt has the same
    /// words in the same second (the review of task 405, round 3,
    /// finding 1). Their files stay.
    func testCodexPicturesReadAgainStandOnce() throws {
        let folder = folder()
        let book = SessionConversationBook(folder: folder)
        book.add(.prompt, text: "ещё раз", vendor: .codex, sessionID: "T", at: Self.now + 0.1)
        book.add(.prompt, text: "ещё раз", vendor: .codex, sessionID: "T", at: Self.now + 0.6)
        let put = codexPictures(book, 1, words: "ещё раз", at: Self.now + 0.2)
        XCTAssertEqual(put.place, .put)

        let again = SessionConversationBook(folder: folder, now: Self.now)
        let read = codexPictures(again, 1, words: "ещё раз", at: Self.now + 0.2)
        XCTAssertEqual(read.place, .there)
        XCTAssertEqual(again.entries(key: "codex:t").filter { $0.kind == .pictures }.count, 1)
        XCTAssertEqual(pictures(of: again, key: "codex:t"), put.names)
    }

    /// Pictures read again after the helper started stand once though many
    /// entries came after them in that second (the review of task 405,
    /// stage review, round 1, finding 2).
    func testCodexPicturesReadAgainStandOnceBehindManyEntries() throws {
        let folder = folder()
        let book = SessionConversationBook(folder: folder)
        book.add(.prompt, text: "ещё раз", vendor: .codex, sessionID: "T", at: Self.now + 0.1)
        book.add(.prompt, text: "ещё раз", vendor: .codex, sessionID: "T", at: Self.now + 0.6)
        XCTAssertEqual(codexPictures(book, 1, words: "ещё раз", at: Self.now + 0.2).place, .put)
        for index in 0 ..< 70 {
            book.add(.answer, text: "\(index)", vendor: .codex, sessionID: "T", at: Self.now + 0.7)
        }

        let again = SessionConversationBook(folder: folder, now: Self.now)
        XCTAssertEqual(codexPictures(again, 1, words: "ещё раз", at: Self.now + 0.2).place, .there)
        XCTAssertEqual(again.entries(key: "codex:t").filter { $0.kind == .pictures }.count, 1)
    }

    /// One picture sent twice in a message no prompt is of: the file this
    /// reading made goes all the same (the review of task 405, stage review,
    /// round 1, finding 9).
    func testCodexPicturesOfNoPromptGoWhenSentTwice() throws {
        let book = SessionConversationBook(folder: folder())
        book.add(.prompt, text: "другое", vendor: .codex, sessionID: "T", at: Self.now)
        let kept = book.keepPictures(
            [(Self.png + Data([9]), "png"), (Self.png + Data([9]), "png")], vendor: .codex, sessionID: "T"
        )
        let place = book.placePictures(
            kept.map(\.name), made: kept.filter(\.made).map(\.name), words: "не то", at: Self.now + 0.1,
            mayPrompt: true, vendor: .codex, sessionID: "T"
        )
        XCTAssertEqual(place, .none)
        XCTAssertEqual(pictures(of: book, key: "codex:t"), [])
    }

    /// Words that are no prompt's put the pictures nowhere, and the files
    /// this reading made go; a message of pictures alone, which the hook
    /// wrote no prompt of, is a prompt of them, unless read late.
    func testCodexPicturesOfNoPromptGoAndPicturesAloneAreAPrompt() throws {
        let book = SessionConversationBook(folder: folder())
        book.add(.prompt, text: "другое", vendor: .codex, sessionID: "T", at: Self.now)
        let none = codexPictures(book, 1, words: "не то", at: Self.now + 0.1)
        XCTAssertEqual(none.place, .none)
        XCTAssertEqual(pictures(of: book, key: "codex:t"), [])

        let late = codexPictures(book, 2, words: "", at: Self.now + 5, mayPrompt: false)
        XCTAssertEqual(late.place, .none)
        let alone = codexPictures(book, 2, words: " ", at: Self.now + 5)
        XCTAssertEqual(alone.place, .prompt)
        XCTAssertEqual(book.entries(key: "codex:t").last, ConversationEntry(
            kind: .prompt, text: "", at: Self.now + 5, pictures: alone.names
        ))
    }

    /// The hook's words are cut at 20 000 characters, the file's are not:
    /// cut alike, they are one message's.
    func testCodexPicturesFindAPromptCutShort() throws {
        let book = SessionConversationBook(folder: folder())
        let long = String(repeating: "я", count: 25_000)
        book.add(.prompt, text: long, vendor: .codex, sessionID: "T", at: Self.now)
        XCTAssertEqual(codexPictures(book, 1, words: long, at: Self.now + 0.1).place, .put)
    }

    /// The hook's words cut short with the mark of a picture in them, the
    /// file's without it: one message's still (the review of task 405,
    /// stage review, round 1, finding 5).
    func testCodexPicturesFindAPromptCutShortWithItsMark() throws {
        let book = SessionConversationBook(folder: folder())
        let long = String(repeating: "я", count: 25_000)
        book.add(.prompt, text: "[Image #1] " + long, vendor: .codex, sessionID: "T", at: Self.now)
        XCTAssertEqual(codexPictures(book, 1, words: long, at: Self.now + 0.1).place, .put)
        book.add(.prompt, text: "так…", vendor: .codex, sessionID: "T", at: Self.now + 5)
        XCTAssertEqual(
            codexPictures(book, 2, words: "так… и ещё", at: Self.now + 5.1).place, .none,
            "a short message ending with … is not cut"
        )
    }

    /// A conversation taken from its record keeps its pictures as the book's
    /// own; let go, it takes them away, unless it became the book's own
    /// (task 405).
    func testAConversationTakenFromItsRecordKeepsItsPicturesWhileHeld() throws {
        let folder = folder()
        let book = SessionConversationBook(folder: folder, now: Self.now)
        let address = "data:image/png;base64," + (Self.png + Data([5])).base64EncodedString()
        let source = Source([
            ConversationEntry(kind: .prompt, text: "[Image #1] вот", at: Self.now - 30 * 24 * 3600, pictures: [address]),
            ConversationEntry(kind: .prompt, text: "", at: Self.now - 30 * 24 * 3600, pictures: ["data:image/png;base64,AAAA"]),
        ])
        book.borrow(vendor: .claude, sessionID: "AAA") { source.source }
        let entries = book.entries(key: "claude:aaa")
        XCTAssertEqual(entries.map(\.text), ["[Image #1] вот"], "a prompt of no picture kept says nothing")
        let names = try XCTUnwrap(entries.first?.pictures)
        XCTAssertEqual(pictures(of: book, key: "claude:aaa"), names)

        book.borrow(vendor: .claude, sessionID: "AAA") { nil }
        XCTAssertEqual(files(in: folder), [], "let go, its pictures go")

        book.borrow(vendor: .claude, sessionID: "BBB") { source.source }
        book.add(.prompt, text: "продолжай", vendor: .claude, sessionID: "BBB", at: Self.now)
        book.borrow(vendor: .claude, sessionID: "BBB") { nil }
        XCTAssertEqual(pictures(of: book, key: "claude:bbb"), names, "the book's own keeps them")
        XCTAssertEqual(SessionConversationBook(folder: folder, now: Self.now).entries(key: "claude:bbb").first?.pictures, names)
    }

    /// The copies of a message gone past the most the book keeps go with it,
    /// unless a message kept names them too (the owner's answer to question
    /// 5 of task 405).
    func testThePicturesOfMessagesGonePastTheMostGoWithThem() throws {
        let book = SessionConversationBook(folder: folder(), now: Self.now)
        let names = book.keepPictures([(Self.png + Data([7]), "png")], vendor: .claude, sessionID: "P").map(\.name)
        book.add(.prompt, text: "раз", vendor: .claude, sessionID: "P", at: Self.now, pictures: names)
        book.add(.prompt, text: "два", vendor: .claude, sessionID: "P", at: Self.now, pictures: names)
        for index in 0 ..< SessionConversationBook.mostEntries - 1 {
            book.add(.answer, text: "\(index)", vendor: .claude, sessionID: "P", at: Self.now)
        }
        XCTAssertEqual(pictures(of: book, key: "claude:p"), names, "the second names them still")
        book.add(.answer, text: "ещё", vendor: .claude, sessionID: "P", at: Self.now)
        XCTAssertEqual(pictures(of: book, key: "claude:p"), [], "gone with the second")
    }
}
