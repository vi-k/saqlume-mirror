import Foundation
import XCTest

@testable import SaqlumeCore

/// A clock the test moves by hand.
private final class TrackerTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ date: Date) { current = date }

    var now: Date { lock.withLock { current } }

    func advance(_ seconds: TimeInterval) { lock.withLock { current += seconds } }
}

/// Holds what a hook saw, for the test to read after the call.
private final class HookBox: @unchecked Sendable {
    private let lock = NSLock()
    private var errors: [Error] = []
    private var calls = 0

    func record(_ error: Error?) {
        lock.withLock {
            calls += 1
            if let error { errors.append(error) }
        }
    }

    var refusals: [TrackerRefusal] { lock.withLock { errors.compactMap { $0 as? TrackerRefusal } } }
    var count: Int { lock.withLock { calls } }
}

final class TrackerDeskTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.saqlume/tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let start = ISO8601DateFormatter().date(from: "2026-11-19T10:40:00Z")!
    private var clock = TrackerTestClock(Date())

    override func setUp() {
        super.setUp()
        project = testTemporaryRoot + "/df-" + String(UUID().uuidString.prefix(8).lowercased())
        try? fm.createDirectory(atPath: project, withIntermediateDirectories: true)
        clock = TrackerTestClock(start)
    }

    override func tearDown() {
        try? fm.removeItem(atPath: project)
        super.tearDown()
    }

    // MARK: Helpers

    private func makeDesk() -> TrackerDesk {
        let clock = self.clock
        return TrackerDesk(project: project, clock: { clock.now }, zone: zone)
    }

    /// A desk over a tracker just created: a copy (`TrackerCreatedCopy`),
    /// or the case's own when its clock has moved.
    private func createdDesk() async throws -> TrackerDesk {
        guard clock.now == start else {
            let desk = makeDesk()
            _ = try await desk.apply(.create)
            return desk
        }
        return try await TrackerCreatedCopy.desk(in: project, now: start, zone: zone, make: makeDesk)
    }

    override class func tearDown() {
        TrackerCreatedCopy.removeAll()
        super.tearDown()
    }

    private func read(_ relative: String) -> String {
        (try? String(contentsOfFile: place(relative, in: tracker), encoding: .utf8)) ?? "<missing>"
    }

    /// A file of an archived item, as the commit its row names holds it.
    private func archived(_ index: TrackerIndex, _ number: Int, _ file: String) -> String {
        guard let row = index.archive?.row(number),
            let data = TrackerHistory.show(tracker, revision: row.commit, path: row.folder + "/" + file)
        else { return "<missing>" }
        return String(decoding: data, as: UTF8.self)
    }

    private func write(_ relative: String, _ text: String) {
        let path = place(relative, in: tracker)
        try? fm.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? text.write(toFile: path, atomically: false, encoding: .utf8)
    }

    /// Takes the stage mark off [file]: a task from before the stages, which
    /// hands over and closes by the rules these cases are about. The stages
    /// have their own cases in TrackerStagesTests.
    private func unmarked(_ desk: TrackerDesk, _ file: String) async {
        write(file, read(file).replacingOccurrences(of: "workflow: 1\n", with: ""))
        await desk.rescan()
    }

    private func link(_ relative: String) -> String? {
        try? fm.destinationOfSymbolicLink(atPath: place(relative, in: tracker))
    }

    private func isDirectory(_ relative: String) -> Bool {
        (try? fm.attributesOfItem(atPath: place(relative, in: tracker)))?[.type] as? FileAttributeType
            == .typeDirectory
    }

    private func names(_ relative: String) -> [String] {
        ((try? fm.contentsOfDirectory(atPath: place(relative, in: tracker))) ?? []).sorted()
    }

    private func refusal(
        _ body: () async throws -> TrackerIndex
    ) async -> TrackerRefusal? {
        do {
            _ = try await body()
            return nil
        } catch {
            return error as? TrackerRefusal
        }
    }

    @discardableResult
    private func addTask(
        _ desk: TrackerDesk, _ title: String, epic: Int? = nil, body: String? = nil,
        after: Int? = nil
    ) async throws -> TrackerIndex {
        try await desk.apply(.addTask(epic: epic, title: title, body: body, after: after))
    }

    private func file(_ path: String, bytes: Int) throws {
        fm.createFile(atPath: path, contents: nil)
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
        try handle.truncate(atOffset: UInt64(bytes))
        try handle.close()
    }

    // MARK: Create and add

    func testCreateMakesFolderAndNotes() async throws {
        let desk = makeDesk()
        let empty = await desk.index()
        XCTAssertFalse(empty.exists)
        let missing = await refusal { try await self.addTask(desk, "Задача") }
        XCTAssertEqual(missing, .noTracker)

        let index = try await desk.apply(.create)

        XCTAssertTrue(index.exists)
        XCTAssertEqual(index.notes, tracker + "/notes.md")
        XCTAssertEqual(read("notes.md"), "")
        XCTAssertEqual(names(""), [".last-number", "archive.jsonl", "notes.md"])
        let again = await refusal { try await desk.apply(.create) }
        XCTAssertEqual(again, .alreadyExists)
    }

    func testAddTaskNumbersAndSlugs() async throws {
        let desk = try await createdDesk()
        // Task 12 given out before: the number comes from `.last-number`.
        write("12-old/task.md", "---\ntitle: Old\norder: 1024\n---\n")
        write(".last-number", "12\n")

        let index = try await addTask(
            desk, "Лента задачи с картинками", body: "Хочу прикладывать картинки.")

        let item = try XCTUnwrap(index.item(13))
        XCTAssertEqual(item.folder, "13-lenta-zadachi-s-kartinkami")
        XCTAssertEqual(item.status, .open)
        XCTAssertEqual(item.order, 2048)
        XCTAssertEqual(
            read("13-lenta-zadachi-s-kartinkami/task.md"),
            """
            ---
            title: Лента задачи с картинками
            status: open
            order: 2048
            created: 2026-11-19T15:40:00+05:00
            closed:
            type: feature
            workflow: 1
            ---
            Хочу прикладывать картинки.

            ## 2026-11-19 15:40:00 +05:00 · note
            created

            """)

        let bare = try await addTask(desk, "!!!")
        XCTAssertEqual(bare.item(14)?.folder, "14")
        XCTAssertEqual(bare.item(14)?.title, "!!!")
        XCTAssertEqual(
            read("14/task.md"),
            """
            ---
            title: !!!
            status: open
            order: 3072
            created: 2026-11-19T15:40:00+05:00
            closed:
            type: feature
            workflow: 1
            ---

            ## 2026-11-19 15:40:00 +05:00 · note
            created

            """)
        XCTAssertEqual(bare.nextNumber(), 15)
    }

    /// «теги можно добавить сразу при создании» (the owner, 2026-12-01,
    /// task 50): the window's new task comes with its folder and tags.
    func testAddTaskTakesItsSlugAndTags() async throws {
        let desk = try await createdDesk()

        let index = try await desk.apply(
            .addTask(
                epic: nil, title: "Лента задачи", body: nil, after: nil, slug: "Feed",
                tags: ["#ui", " db ", "UI"]))

        XCTAssertEqual(index.item(1)?.folder, "1-feed")
        XCTAssertEqual(index.item(1)?.tags, ["ui", "db"])
        XCTAssertEqual(
            read("1-feed/task.md"),
            """
            ---
            title: Лента задачи
            status: open
            order: 1024
            created: 2026-11-19T15:40:00+05:00
            closed:
            tags: ui, db
            type: feature
            workflow: 1
            ---

            ## 2026-11-19 15:40:00 +05:00 · note
            created

            """)

        // A slug with nothing left takes the title's; no tags, no key.
        let bare = try await desk.apply(
            .addTask(epic: nil, title: "Платежи", body: nil, after: nil, slug: "!!!", tags: [" "]))
        XCTAssertEqual(bare.item(2)?.folder, "2-platezhi")
        XCTAssertFalse(read("2-platezhi/task.md").contains("tags:"))

        let epic = try await desk.apply(.addEpic(title: "Трекер", after: nil, slug: "board"))
        XCTAssertEqual(epic.item(3)?.folder, "3-board")
    }

    func testEpicTasksLiveInsideTheEpic() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Трекер", after: nil))
        let index = try await addTask(desk, "Хранилище", epic: 1, body: "Папка.")

        XCTAssertEqual(
            read("1-treker/epic.md"),
            """
            ---
            title: Трекер
            order: 1024
            created: 2026-11-19T15:40:00+05:00
            closed:
            workflow: 1
            ---

            ## 2026-11-19 15:40:00 +05:00 · note
            created

            """)
        let task = try XCTUnwrap(index.item(2))
        XCTAssertEqual(task.folder, "1-treker/2-khranilishche")
        XCTAssertEqual(task.epic, 1)
        XCTAssertEqual(task.order, 1024)
        XCTAssertTrue(index.item(1)?.isEpic ?? false)
        XCTAssertNil(index.item(1)?.status)

        let intoTask = await refusal { try await self.addTask(desk, "x", epic: 2) }
        XCTAssertEqual(intoTask, .notAnEpic(2))
        let intoNothing = await refusal { try await self.addTask(desk, "x", epic: 99) }
        XCTAssertEqual(intoNothing, .noSuchItem(99))
        XCTAssertEqual(names("1-treker"), ["2-khranilishche", "epic.md"])
    }

    // Review of task 163: an entry is written in the zone this Mac is in when
    // it is written, not the one it was in when the desk opened.
    func testAnEntryIsWrittenInTheZoneOfItsMoment() async throws {
        final class Zone: @unchecked Sendable { var now = TimeZone(identifier: "UTC")! }
        let here = Zone()
        let clock = self.clock
        let desk = TrackerDesk(
            project: project, clock: { clock.now }, zone: zone, currentZone: { here.now })
        _ = try await desk.apply(.create)
        try await addTask(desk, "Старое", body: "Запрос.")
        _ = try await desk.apply(.comment(number: 1, text: "Раз", images: []))
        here.now = TimeZone(secondsFromGMT: 3 * 3600)!
        _ = try await desk.apply(.comment(number: 1, text: "Два", images: []))
        let feed = TrackerFormat.parse(read("1-staroe/task.md"))
        XCTAssertEqual(
            feed.entries.suffix(2).map(\.at), ["2026-11-19 10:40:00 +00:00", "2026-11-19 13:40:00 +03:00"])
    }

    // MARK: Edits

    func testOutsideEditSurvivesAComment() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Старое", body: "Запрос.")
        let original = read("1-staroe/task.md")
        write(
            "1-staroe/task.md",
            original.replacingOccurrences(of: "title: Старое", with: "title: Новое"))
        clock.advance(60)

        let index = try await desk.apply(.comment(number: 1, text: "Смотри", images: []))

        let text = read("1-staroe/task.md")
        XCTAssertTrue(text.contains("title: Новое\n"), text)
        XCTAssertTrue(text.hasSuffix("created\n\n## 2026-11-19 15:41:00 +05:00 · owner\nСмотри\n"), text)
        XCTAssertEqual(index.item(1)?.title, "Новое")
        XCTAssertEqual(index.item(1)?.entries, 2)

        // A header change keeps what someone wrote below the header meanwhile.
        write("1-staroe/task.md", text.replacingOccurrences(of: "Запрос.", with: "Запрос снаружи."))
        _ = try await desk.apply(.edit(number: 1, title: "Третье", body: nil))
        let edited = read("1-staroe/task.md")
        XCTAssertTrue(edited.contains("title: Третье\n"), edited)
        XCTAssertTrue(edited.contains("---\nЗапрос снаружи.\n\n## 2026-11-19 15:40:00 +05:00 · note"), edited)
        XCTAssertTrue(edited.hasSuffix("Смотри\n"), edited)
    }

    func testEditReplacesTheRequestAndKeepsTheFeed() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Задача", body: "Было.")
        let crlf = read("1-zadacha/task.md").replacingOccurrences(of: "\n", with: "\r\n")
        write("1-zadacha/task.md", crlf)

        _ = try await desk.apply(
            .edit(number: 1, title: nil, body: "Стало.\n## 2026-01-01 10:00 · owner\nне запись"))

        let text = read("1-zadacha/task.md")
        XCTAssertEqual(
            text,
            "---\r\ntitle: Задача\r\nstatus: open\r\norder: 1024\r\n"
                + "created: 2026-11-19T15:40:00+05:00\r\nclosed:\r\ntype: feature\r\nworkflow: 1\r\n---\r\n"
                + "Стало.\r\n ## 2026-01-01 10:00 · owner\r\nне запись\r\n\r\n"
                + "## 2026-11-19 15:40:00 +05:00 · note\r\ncreated\r\n")
        let doc = TrackerFormat.parse(text)
        XCTAssertEqual(doc.entries.count, 1)
    }

    /// Done writes the closing date into the snapshot the archive keeps; the
    /// statuses that do not close write none (`TrackerArchivingTests` has
    /// the archive itself).
    func testDoneWritesClosedAndReopenClearsIt() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        try await addTask(desk, "Задача", epic: 1)
        try await addTask(desk, "Другая", epic: 1)
        clock.advance(3600)

        var index = try await desk.apply(.setStatus(number: 2, status: .done))
        XCTAssertNil(index.item(2))
        let row = try XCTUnwrap(index.archive?.row(2))
        XCTAssertEqual(row.closed, "2026-11-19T16:40:00+05:00")
        let snapshot = TrackerHistory.show(tracker, revision: row.commit, path: "1-epik/2-zadacha/task.md")
        XCTAssertTrue(snapshot.map { String(decoding: $0, as: UTF8.self) }?.contains("status: done\n") == true)

        index = try await desk.apply(.setStatus(number: 3, status: .working))
        XCTAssertNil(index.item(3)?.closed)
        index = try await desk.apply(.setStatus(number: 3, status: .open))
        XCTAssertEqual(index.item(3)?.status, .open)
        XCTAssertNil(index.item(3)?.closed)

        let review = await refusal { try await desk.apply(.setStatus(number: 1, status: .review)) }
        XCTAssertEqual(review, .badStatus(1))
        index = try await desk.apply(.setStatus(number: 3, status: .review))
        index = try await desk.apply(.setStatus(number: 1, status: .done))
        let epic = try XCTUnwrap(index.archive?.row(1))
        XCTAssertEqual(epic.closed, "2026-11-19T16:40:00+05:00")
        let epicFile = TrackerHistory.show(tracker, revision: epic.commit, path: "1-epik/epic.md")
        XCTAssertFalse(epicFile.map { String(decoding: $0, as: UTF8.self) }?.contains("status") ?? true)
        let nothing = await refusal { try await desk.apply(.setStatus(number: 7, status: .done)) }
        XCTAssertEqual(nothing, .noSuchItem(7))
    }

    func testBrokenHeaderRefusesEditButTakesComment() async throws {
        let desk = try await createdDesk()
        let broken = "---\ntitle: x\nнет закрытия\n"
        write("5-broken/task.md", broken)
        await desk.rescan()

        for change: TrackerChange in [
            .edit(number: 5, title: "y", body: nil),
            .edit(number: 5, title: nil, body: "z"),
            .setStatus(number: 5, status: .done),
            .place(number: 5, epic: nil, after: nil),
        ] {
            let refused = await refusal { try await desk.apply(change) }
            XCTAssertEqual(refused, .headerBroken(5), "\(change)")
            XCTAssertEqual(read("5-broken/task.md"), broken)
        }

        let index = try await desk.apply(.comment(number: 5, text: "Всё равно", images: []))
        XCTAssertEqual(
            read("5-broken/task.md"), broken + "\n## 2026-11-19 15:40:00 +05:00 · owner\nВсё равно\n")
        XCTAssertTrue(index.item(5)?.headerBroken ?? false)
    }

    func testLinkedTaskFileIsNeitherReadNorWritten() async throws {
        let desk = try await createdDesk()
        let outside = project + "/outside.md"
        let secret = "---\ntitle: Чужое\nstatus: open\n---\nСекрет.\n"
        try secret.write(toFile: outside, atomically: false, encoding: .utf8)
        try fm.createDirectory(atPath: tracker + "/5-link", withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: tracker + "/5-link/task.md", withDestinationPath: outside)
        await desk.rescan()

        for change: TrackerChange in [
            .edit(number: 5, title: "y", body: nil),
            .comment(number: 5, text: "Смотри", images: []),
        ] {
            let refused = await refusal { try await desk.apply(change) }
            XCTAssertEqual(refused, .writeFailed("5-link/task.md is not a regular file"), "\(change)")
            XCTAssertEqual(link("5-link/task.md"), outside, "\(change)")
            XCTAssertEqual(
                try String(contentsOfFile: outside, encoding: .utf8), secret, "\(change)")
        }
    }

    // MARK: Images

    func testCommentCopiesImagesAndLinksThem() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Картинки")
        let png = project + "/shot.png"
        let jpg = project + "/photo.jpg"
        try Data([1, 2, 3]).write(to: URL(fileURLWithPath: png))
        try Data([4, 5]).write(to: URL(fileURLWithPath: jpg))

        var index = try await desk.apply(.comment(number: 1, text: "Вот\n", images: [png, jpg]))

        XCTAssertEqual(fm.contents(atPath: tracker + "/1-kartinki/img-1.png"), Data([1, 2, 3]))
        XCTAssertEqual(fm.contents(atPath: tracker + "/1-kartinki/img-2.jpg"), Data([4, 5]))
        XCTAssertTrue(fm.fileExists(atPath: png))
        XCTAssertTrue(
            read("1-kartinki/task.md").hasSuffix(
                "## 2026-11-19 15:40:00 +05:00 · owner\nВот\n\n![](img-1.png)\n![](img-2.jpg)\n"))
        XCTAssertEqual(index.item(1)?.images, 2)

        index = try await desk.apply(.comment(number: 1, text: "", images: [png]))
        XCTAssertEqual(fm.contents(atPath: tracker + "/1-kartinki/img-3.png"), Data([1, 2, 3]))
        XCTAssertTrue(
            read("1-kartinki/task.md").hasSuffix("## 2026-11-19 15:40:00 +05:00 · owner\n![](img-3.png)\n"))
        XCTAssertEqual(
            names("1-kartinki"), ["img-1.png", "img-2.jpg", "img-3.png", "task.md"])

        // A tiff the comment takes is an image the scan counts.
        let tiff = project + "/scan.TIFF"
        try Data([6]).write(to: URL(fileURLWithPath: tiff))
        index = try await desk.apply(.comment(number: 1, text: "", images: [tiff]))
        XCTAssertEqual(fm.contents(atPath: tracker + "/1-kartinki/img-4.tiff"), Data([6]))
        XCTAssertEqual(index.item(1)?.images, 4)

        // A webp the window sends as a picture (`trackerPictureKinds`) is
        // one: the helper refused it, and the comment with it.
        let webp = project + "/clip.webp"
        try Data([7]).write(to: URL(fileURLWithPath: webp))
        index = try await desk.apply(.comment(number: 1, text: "", images: [webp]))
        XCTAssertEqual(fm.contents(atPath: tracker + "/1-kartinki/img-5.webp"), Data([7]))
        XCTAssertTrue(read("1-kartinki/task.md").hasSuffix("![](img-5.webp)\n"))
        XCTAssertEqual(index.item(1)?.images, 5)
    }

    /// A session's reading marks the owner's entries read; its own and the
    /// tracker's are not waited on, and the mark never goes back.
    func testMarkReadCountsTheOwnersEntries() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Прочтение")
        let file = "1-prochtenie/task.md"

        // Only the tracker's own entry: nothing of the owner's to mark.
        _ = try await desk.apply(.markRead(number: 1, entries: 1))
        XCTAssertFalse(read(file).contains("read:"))

        _ = try await desk.apply(.comment(number: 1, text: "Вопрос", images: []))
        let before = await desk.revision
        _ = try await desk.apply(.markRead(number: 1, entries: 2))
        XCTAssertTrue(read(file).contains("\nread: 2\n"))
        let after = await desk.revision
        XCTAssertGreaterThan(after, before, "the window reads the task again")
        let view = try await desk.task(1)
        XCTAssertEqual(view.read, 2)

        // Fewer is not a step back, more than there are is the count there is.
        _ = try await desk.apply(.markRead(number: 1, entries: 1))
        _ = try await desk.apply(.comment(number: 1, text: "Ещё", images: []))
        _ = try await desk.apply(.markRead(number: 1, entries: 99))
        XCTAssertTrue(read(file).contains("\nread: 3\n"))
        XCTAssertEqual(read(file).components(separatedBy: "read:").count, 2)
    }

    /// The owner's words to the session that holds an epic go into its feed
    /// as the owner's, read at once: the session has them. A comment the
    /// session has not read yet stays unread, and so does what follows it.
    /// «мои промпты можно было бы синхронизировать и пересылать в эпик»
    /// (the owner, 2026-11-28).
    func testTheOwnersWordsToTheHolderGoIntoItsFeedRead() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Лента", after: nil))
        let file = "1-lenta/epic.md"
        let lead = TrackerAgent(holder: "claude A", author: "session lead")
        _ = try await desk.apply(
            .agentStatus(number: 1, by: lead, status: .working, slug: nil, expecting: nil))

        var index = try await desk.apply(.ownerSaid(number: 1, holder: "claude A", text: "сделай шапку\n"))
        var doc = TrackerFormat.parse(read(file))
        XCTAssertEqual(doc.entries.last?.author, "owner")
        XCTAssertEqual(doc.entries.last?.text, "сделай шапку\n")
        XCTAssertEqual(doc.read, doc.entries.count)
        XCTAssertEqual(doc.typed, [doc.entries.count - 1])
        XCTAssertEqual(index.item(1)?.entries, doc.entries.count - 1, "the feed does not show them")

        // A comment the session has not read: it and the words after it wait.
        _ = try await desk.apply(.comment(number: 1, text: "Вопрос", images: []))
        let waiting = TrackerFormat.parse(read(file)).read
        index = try await desk.apply(.ownerSaid(number: 1, holder: "claude A", text: "и поле"))
        doc = TrackerFormat.parse(read(file))
        XCTAssertEqual(doc.entries.last?.text, "и поле\n")
        XCTAssertEqual(doc.read, waiting)

        // Another session's words, and an item no one holds, write nothing.
        let before = read(file)
        _ = try await desk.apply(.ownerSaid(number: 1, holder: "claude B", text: "чужое"))
        XCTAssertEqual(read(file), before)
        index = try await desk.apply(.addTask(epic: nil, title: "Без держателя", body: nil, after: nil))
        let loose = try XCTUnwrap(index.items.first { !$0.isEpic })
        let looseBefore = read(loose.folder + "/task.md")
        _ = try await desk.apply(.ownerSaid(number: loose.number, holder: "claude A", text: "ничьё"))
        XCTAssertEqual(read(loose.folder + "/task.md"), looseBefore)

        // A paste longer than an entry keeps ends in …
        _ = try await desk.apply(
            .ownerSaid(number: 1, holder: "claude A", text: String(repeating: "я", count: 25_000)))
        let long = try XCTUnwrap(TrackerFormat.parse(read(file)).entries.last?.text)
            .trimmingCharacters(in: .newlines)
        XCTAssertEqual(long.count, TrackerDesk.longestOwnersWords)
        XCTAssertTrue(long.hasSuffix("…"))
    }

    /// The pictures sent with the owner's words stand under them in the
    /// file, as a comment's do; one that cannot be copied is passed over,
    /// the words and the rest written all the same (task 401).
    func testTheOwnersWordsBringTheirPictures() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Картинки")
        let file = "1-kartinki/task.md"
        let agent = TrackerAgent(holder: "claude A", author: "session a")
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .working, slug: nil, expecting: nil))
        let png = project + "/shot.png"
        let jpg = project + "/photo.jpg"
        let gone = project + "/gone.png"
        let text = project + "/plan.txt"
        try Data([1, 2, 3]).write(to: URL(fileURLWithPath: png))
        try Data([4, 5]).write(to: URL(fileURLWithPath: jpg))
        try Data([6]).write(to: URL(fileURLWithPath: text))
        func last() throws -> String { try XCTUnwrap(TrackerFormat.parse(read(file)).entries.last?.text) }

        var index = try await desk.apply(
            .ownerSaid(
                number: 1, holder: "claude A", text: "как на [Image #2], а не [Image #1]\n", pictures: [png, jpg]))
        XCTAssertEqual(try last(), "как на [Image #2], а не [Image #1]\n\n![](img-1.png)\n![](img-2.jpg)\n")
        XCTAssertEqual(fm.contents(atPath: tracker + "/1-kartinki/img-1.png"), Data([1, 2, 3]))
        XCTAssertEqual(fm.contents(atPath: tracker + "/1-kartinki/img-2.jpg"), Data([4, 5]))
        XCTAssertTrue(fm.fileExists(atPath: png))
        XCTAssertEqual(index.item(1)?.images, 2)
        let doc = TrackerFormat.parse(read(file))
        XCTAssertEqual(doc.read, doc.entries.count)

        // One gone, one of another kind: the words and the good one stay.
        index = try await desk.apply(
            .ownerSaid(number: 1, holder: "claude A", text: "ещё [Image #3]", pictures: [gone, text, jpg]))
        XCTAssertEqual(try last(), "ещё [Image #3]\n\n![](img-3.jpg)\n")
        _ = try await desk.apply(
            .ownerSaid(number: 1, holder: "claude A", text: "[Image #4]", pictures: [gone]))
        XCTAssertEqual(try last(), "[Image #4]\n")

        // Words cut at their end keep the picture.
        _ = try await desk.apply(
            .ownerSaid(
                number: 1, holder: "claude A", text: String(repeating: "я", count: 25_000), pictures: [png]))
        XCTAssertTrue(try last().hasSuffix("я…\n\n![](img-4.png)\n"))

        // Another session's words bring nothing.
        let before = read(file)
        let files = names("1-kartinki")
        _ = try await desk.apply(.ownerSaid(number: 1, holder: "claude B", text: "чужое", pictures: [png]))
        XCTAssertEqual(read(file), before)
        XCTAssertEqual(names("1-kartinki"), files)
    }

    /// Words that cannot be written leave no picture of theirs behind. macOS
    /// holds the task's file by its immutable flag; Linux has no such flag a
    /// user may set, and a folder in the file's place refuses the rename.
    func testWordsNotWrittenLeaveNoPicture() async throws {
        let desk = try await agentDesk()
        write("1-zadacha/task.md", held("zadacha", status: "working", session: agent.holder))
        let png = project + "/shot.png"
        try Data([1]).write(to: URL(fileURLWithPath: png))
        let path = tracker + "/1-zadacha/task.md"
        let before = read("1-zadacha/task.md")
        #if os(macOS)
        XCTAssertEqual(chflags(path, UInt32(UF_IMMUTABLE)), 0)
        defer { chflags(path, 0) }
        #else
        let aside = project + "/task.md.aside"
        await desk.setHooks(
            TrackerDesk.Hooks(beforeCommit: { _, _ in
                XCTAssertEqual(rename(path, aside), 0)
                XCTAssertEqual(mkdir(path, 0o755), 0)
            }))
        #endif
        let refused = await refusal {
            try await desk.apply(
                .ownerSaid(number: 1, holder: self.agent.holder, text: "глянь [Image #1]", pictures: [png]))
        }
        #if !os(macOS)
        XCTAssertEqual(rmdir(path), 0)
        XCTAssertEqual(rename(aside, path), 0)
        #endif
        guard case .writeFailed = refused else { return XCTFail("\(String(describing: refused))") }
        XCTAssertEqual(names("1-zadacha"), ["task.md"])
        XCTAssertEqual(read("1-zadacha/task.md"), before)
    }

    /// The words that accept a task accept it with a picture beside them.
    func testTheOwnersWordsAcceptWithAPicture() async throws {
        let desk = try await agentDesk()
        write("1-zadacha/task.md", held("zadacha", status: "working", session: agent.holder))
        _ = try await desk.apply(.agentStatus(number: 1, by: agent, status: .review, slug: nil, expecting: nil))
        let png = project + "/shot.png"
        try Data([1]).write(to: URL(fileURLWithPath: png))
        _ = try await desk.apply(
            .ownerSaid(number: 1, holder: agent.holder, text: "[Image #1]\nЗадачу принимаю.", pictures: [png]))
        XCTAssertTrue(fm.fileExists(atPath: tracker + "/1-zadacha/img-1.png"))
        let index = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .done, slug: nil, expecting: nil))
        XCTAssertNil(index.item(1))
        XCTAssertEqual(TrackerFormat.parse(archived(index, 1, "task.md")).status, .done)
    }

    /// A picture's number is not given again once it is deleted: the window
    /// keeps pictures by their path and would show the old one under the new
    /// entry (task 401).
    func testADeletedPicturesNumberIsNotGivenAgain() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Номера")
        let file = "1-nomera/task.md"
        let agent = TrackerAgent(holder: "claude A", author: "session a")
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .working, slug: nil, expecting: nil))
        let png = project + "/shot.png"
        try Data([1]).write(to: URL(fileURLWithPath: png))

        _ = try await desk.apply(.comment(number: 1, text: "не та", images: [png]))
        let doc = TrackerFormat.parse(read(file))
        let wrong = try XCTUnwrap(doc.entries.last)
        _ = try await desk.apply(
            .editEntry(
                number: 1, entry: doc.entries.count - 1, at: wrong.at, author: wrong.author, text: nil,
                keep: [], images: []))
        XCTAssertEqual(names("1-nomera"), ["task.md"])
        _ = try await desk.apply(.ownerSaid(number: 1, holder: "claude A", text: "вот", pictures: [png]))
        XCTAssertEqual(names("1-nomera"), ["img-2.png", "task.md"])

        // One the owner put by hand, before this desk copied any, and
        // deleted from the files.
        try await addTask(desk, "Рукой")
        let folder = "2-rukoy"
        try Data([2]).write(to: URL(fileURLWithPath: tracker + "/\(folder)/img-7.png"))
        _ = try await desk.apply(.deleteFile(number: 2, name: "img-7.png"))
        _ = try await desk.apply(.comment(number: 2, text: "", images: [png]))
        XCTAssertEqual(names(folder), ["img-8.png", "task.md"])
    }

    /// «агент должен узнавать о том, что сообщение было отредактировано»
    /// (the owner's word of 2026-11-20 in TODO.md): an entry a session read
    /// and the owner then changed is named in the header's `edited`, until
    /// a session reads the task again. One not yet read needs no name.
    func testAnEntryEditedAfterItWasReadIsNamedUntilReadAgain() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Правка")
        let file = "1-pravka/task.md"
        _ = try await desk.apply(.comment(number: 1, text: "Первый", images: []))
        _ = try await desk.apply(.comment(number: 1, text: "Второй", images: []))
        _ = try await desk.apply(.markRead(number: 1, entries: 3))

        func edit(_ index: Int, _ text: String) async throws {
            let entry = TrackerFormat.parse(read(file)).entries[index]
            _ = try await desk.apply(
                .editEntry(
                    number: 1, entry: index, at: entry.at, author: entry.author, text: text,
                    keep: [], images: []))
        }
        try await edit(1, "Первый, иначе")
        try await edit(1, "Первый, ещё иначе")
        XCTAssertTrue(read(file).contains("\nedited: 1\n"))
        var view = try await desk.task(1)
        XCTAssertEqual(view.edited, [1])

        // Not yet read: the reading to come shows it anyway.
        _ = try await desk.apply(.comment(number: 1, text: "Третий", images: []))
        try await edit(3, "Третий, иначе")
        try await edit(2, "Второй, иначе")
        XCTAssertTrue(read(file).contains("\nedited: 1,2\n"))

        // Read: no entry is edited any more, and the key is gone.
        _ = try await desk.apply(.markRead(number: 1, entries: 4))
        XCTAssertFalse(read(file).contains("edited"))
        XCTAssertTrue(read(file).contains("\nread: 4\n"))
        view = try await desk.task(1)
        XCTAssertEqual(view.edited, [])

        // An edit alone is something to read: no new entry is needed.
        try await edit(2, "Второй, снова")
        let before = await desk.revision
        _ = try await desk.apply(.markRead(number: 1, entries: 4))
        XCTAssertFalse(read(file).contains("edited"))
        let after = await desk.revision
        XCTAssertGreaterThan(after, before, "the window takes its mark back")
    }

    /// An entry deleted takes its place out of `edited`, and the ones after
    /// it move up.
    func testDeletingAnEntryMovesTheEditedUp() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Сдвиг")
        let file = "1-sdvig/task.md"
        for text in ["Первый", "Второй", "Третий"] {
            _ = try await desk.apply(.comment(number: 1, text: text, images: []))
        }
        _ = try await desk.apply(.markRead(number: 1, entries: 4))
        for index in [2, 3] {
            let entry = TrackerFormat.parse(read(file)).entries[index]
            _ = try await desk.apply(
                .editEntry(
                    number: 1, entry: index, at: entry.at, author: entry.author, text: "иначе",
                    keep: [], images: []))
        }
        XCTAssertTrue(read(file).contains("\nedited: 2,3\n"))

        var entry = TrackerFormat.parse(read(file)).entries[1]
        _ = try await desk.apply(
            .deleteEntry(number: 1, entry: 1, at: entry.at, author: entry.author))
        XCTAssertTrue(read(file).contains("\nedited: 1,2\n"))

        // Emptied by the edit, the entry goes, and its name with it.
        entry = TrackerFormat.parse(read(file)).entries[1]
        _ = try await desk.apply(
            .editEntry(
                number: 1, entry: 1, at: entry.at, author: entry.author, text: "", keep: [],
                images: []))
        XCTAssertTrue(read(file).contains("\nedited: 1\n"))
        entry = TrackerFormat.parse(read(file)).entries[1]
        _ = try await desk.apply(
            .deleteEntry(number: 1, entry: 1, at: entry.at, author: entry.author))
        XCTAssertFalse(read(file).contains("edited"))
    }

    /// Task 156: a comment on a task is named in `commented`, and a deleted
    /// entry moves the names after it a place up.
    func testACommentOnATaskIsNamedAndMovesWithADeletion() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Сдвиг")
        let file = "1-sdvig/task.md"
        _ = try await desk.apply(.comment(number: 1, text: "Первый", images: []))
        _ = try await desk.apply(.comment(number: 1, text: "Второй #83", images: []))
        XCTAssertEqual(TrackerFormat.parse(read(file)).commented, [1, 2])
        let entry = TrackerFormat.parse(read(file)).entries[1]
        _ = try await desk.apply(.deleteEntry(number: 1, entry: 1, at: entry.at, author: entry.author))
        XCTAssertEqual(TrackerFormat.parse(read(file)).commented, [1])
    }

    /// Task 447: the owner's words to the session are kept in the feed's
    /// file and named `typed`; a comment to a live session is `sent` until
    /// it answers what it read as it stands, and a deletion moves the names.
    func testTheOwnersWordsToTheSessionAreNamed() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Сдвиг")
        let file = "1-sdvig/task.md"
        func doc() -> TrackerDocument { TrackerFormat.parse(read(file)) }
        func places() -> [[Int]] { [doc().typed, doc().sent, doc().seen] }
        let to = TrackerSentTo()

        // Nobody at work: a comment like any other.
        _ = try await desk.apply(.comment(number: 1, text: "Без сессии", images: [], to: to))
        XCTAssertEqual(places(), [[], [], []])
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .working, slug: nil, expecting: nil))
        let first = doc().entries.count
        _ = try await desk.apply(.ownerSaid(number: 1, holder: agent.holder, text: "из консоли"))
        _ = try await desk.apply(.comment(number: 1, text: "из ленты", images: [], to: to))
        XCTAssertEqual(places(), [[first], [first + 1], []])
        let listed = await desk.index().item(1)
        XCTAssertEqual(listed?.entries, first + 1, "the words to the session are not counted")

        // Another session's reading is not the one it was sent to.
        _ = try await desk.apply(.markRead(number: 1, entries: 99))
        _ = try await desk.apply(.post(number: 1, by: agent, text: "О другом."))
        XCTAssertEqual(places(), [[first], [first + 1], []])

        // Read, then changed: the answer was to what it said before.
        _ = try await desk.apply(.markRead(number: 1, entries: 99, addressee: true))
        XCTAssertEqual(doc().seen, [first + 1])
        let sent = doc().entries[first + 1]
        _ = try await desk.apply(.editEntry(
            number: 1, entry: first + 1, at: sent.at, author: "owner", text: "иначе", keep: [], images: []))
        XCTAssertEqual(places(), [[first], [first + 1], []])
        _ = try await desk.apply(.post(number: 1, by: agent, text: "По-старому."))
        XCTAssertEqual(doc().sent, [first + 1])

        // The place moves with a deletion before it, and the answer hides it.
        _ = try await desk.apply(.markRead(number: 1, entries: 99, addressee: true))
        let gone = doc().entries[1]
        _ = try await desk.apply(.deleteEntry(number: 1, entry: 1, at: gone.at, author: gone.author))
        XCTAssertEqual(places(), [[first - 1], [first], [first]])
        _ = try await desk.apply(.post(number: 1, by: agent, text: "Чужая.", foreign: true))
        XCTAssertEqual(doc().sent, [first], "another session answers nothing")
        _ = try await desk.apply(.post(number: 1, by: agent, text: "Сделал."))
        XCTAssertEqual(places(), [[first - 1, first], [], []])
    }

    /// Task 447: what the session did not answer is a comment again once
    /// another holds the item, or nobody; the words to it stay its.
    func testWhatWasSentGoesBackIntoTheFeedWithItsSession() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Смена")
        let file = "1-smena/task.md"
        func doc() -> TrackerDocument { TrackerFormat.parse(read(file)) }
        func hold(_ by: TrackerAgent) async throws {
            _ = try await desk.apply(.agentStatus(number: 1, by: by, status: .working, slug: nil, expecting: nil))
        }
        try await hold(agent)
        _ = try await desk.apply(.comment(number: 1, text: "раз", images: [], to: TrackerSentTo()))
        let place = doc().entries.count - 1
        _ = try await desk.apply(.rekeyHolder(from: agent.holder, to: "claude next"))
        XCTAssertEqual(doc().sent, [place], "the same session under another id")
        _ = try await desk.apply(.setStatus(number: 1, status: .open, seen: nil, workflow: nil))
        XCTAssertEqual([doc().typed, doc().sent], [[], []])
        XCTAssertEqual(doc().entries[place].text, "раз\n")
    }

    /// Task 447: a comment the session answered while the owner was changing
    /// it goes to the session again, changed; with none live it is a comment
    /// in the feed. The same words saved again change nothing (codex review,
    /// round 1, finding 1).
    func testACommentChangedAfterItsAnswerIsSentAgain() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Правка")
        let file = "1-pravka/task.md"
        func doc() -> TrackerDocument { TrackerFormat.parse(read(file)) }
        func places() -> [[Int]] { [doc().typed, doc().sent, doc().seen] }
        _ = try await desk.apply(.agentStatus(number: 1, by: agent, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(.comment(number: 1, text: "в пятницу", images: [], to: TrackerSentTo()))
        let place = doc().entries.count - 1, at = doc().entries[place].at
        func change(_ text: String, to: TrackerSentTo?) async throws {
            _ = try await desk.apply(.editEntry(
                number: 1, entry: place, at: at, author: "owner", text: text, keep: [], images: [], to: to))
        }
        func answered() async throws {
            _ = try await desk.apply(.markRead(number: 1, entries: 99, addressee: true))
            _ = try await desk.apply(.post(number: 1, by: agent, text: "Хорошо."))
            XCTAssertEqual(places(), [[place], [], []])
        }
        try await answered()
        try await change("в пятницу", to: TrackerSentTo())
        XCTAssertEqual(places(), [[place], [], []], "nothing changed")
        XCTAssertEqual(doc().edited, [], "nor to be read again")
        try await change("в четверг", to: TrackerSentTo())
        XCTAssertEqual(places(), [[], [place], []])
        XCTAssertEqual(doc().edited, [place])

        try await answered()
        try await change("в среду", to: nil)
        XCTAssertEqual(places(), [[], [], []], "nobody to send it to")
        XCTAssertEqual(doc().entries[place].text, "в среду\n")
    }

    /// Task 447: an epic's lead who takes a task none held takes what the
    /// owner sent it there; another session does not (codex review, round 1,
    /// finding 6).
    func testTheLeadTakesWhatWasSentToItWithTheTask() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        try await addTask(desk, "Своя", epic: 1)
        try await addTask(desk, "Чужая", epic: 1)
        func doc(_ file: String) -> TrackerDocument { TrackerFormat.parse(read(file)) }
        func hold(_ number: Int, _ by: TrackerAgent) async throws {
            _ = try await desk.apply(.agentStatus(number: number, by: by, status: .working, slug: nil, expecting: nil))
        }
        try await hold(1, agent)
        for number in [2, 3] {
            _ = try await desk.apply(.comment(number: number, text: "когда?", images: [], to: TrackerSentTo()))
            _ = try await desk.apply(.markRead(number: number, entries: 99, addressee: true))
        }
        let (own, other) = try await (folder(2, desk), folder(3, desk))
        let place = doc(own).entries.count - 1
        XCTAssertEqual([doc(own).sent, doc(own).seen], [[place], [place]])

        try await hold(2, agent)
        XCTAssertEqual([doc(own).sent, doc(own).seen], [[place], [place]])
        _ = try await desk.apply(.post(number: 2, by: agent, text: "Завтра."))
        XCTAssertEqual([doc(own).typed, doc(own).sent], [[place], []])

        try await hold(3, TrackerAgent(holder: "claude other", author: "session other"))
        XCTAssertEqual([doc(other).typed, doc(other).sent, doc(other).seen], [[], [], []])
    }

    /// Task 447: what a holder read and left unanswered is not the lead's
    /// who takes the task after it: the lead's first entry there answers it
    /// not (codex review, round 2, finding 1).
    func testTheLeadDoesNotTakeWhatWasSentToAHolderGone() async throws {
        let gone = TrackerAgent(holder: "claude gone", author: "session gone")
        let clock = self.clock
        let desk = TrackerDesk(
            project: project, clock: { clock.now }, zone: zone, isLive: { $0 != "claude gone" })
        _ = try await desk.apply(.create)
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        try await addTask(desk, "Чужая", epic: 1)
        func hold(_ number: Int, _ by: TrackerAgent, expecting: TrackerHeld? = nil) async throws {
            _ = try await desk.apply(
                .agentStatus(number: number, by: by, status: .working, slug: nil, expecting: expecting))
        }
        try await hold(1, agent)
        try await hold(2, gone)
        // Sent while the holder was live, as the window said it.
        _ = try await desk.apply(.comment(
            number: 2, text: "когда?", images: [],
            to: TrackerSentTo(typing: LiveHelperDaemon.trackerHolder("claude gone"))))
        _ = try await desk.apply(.markRead(number: 2, entries: 99, addressee: true))
        let file = try await folder(2, desk)
        func doc() -> TrackerDocument { TrackerFormat.parse(read(file)) }
        XCTAssertEqual(doc().seen, [doc().entries.count - 1])

        try await hold(2, agent, expecting: TrackerHeld(id: "claude gone"))
        _ = try await desk.apply(.post(number: 2, by: agent, text: "Взяла."))
        XCTAssertEqual([doc().typed, doc().sent, doc().seen], [[], [], []])
    }

    /// The task file of item `number`, under the tracker.
    private func folder(_ number: Int, _ desk: TrackerDesk) async throws -> String {
        let item = await desk.index().item(number)
        return try XCTUnwrap(item).folder + "/task.md"
    }

    /// Task 447: a line of the tracker saying what the owner's words decided
    /// answers the one it quotes, whole, and no other.
    func testTheLineTheWordsDecidedAnswersThem() {
        func file(_ said: String) -> String {
            "---\ntitle: Л\nstatus: working\nsent: 0,1\nseen: 0\n---\n"
                + "\n## 2026-12-23 10:00 · owner\n\n#1 план\nпринимаю\n"
                + "\n## 2026-12-23 10:01 · owner\n\nпринимаю\n"
                + "\n## 2026-12-23 10:02 · note\n\nstage plan accepted by a on the owner's word: \(said)\n"
        }
        func places(_ said: String) -> [[Int]] {
            let doc = TrackerFormat.parse(TrackerDesk.answeringByWord(file(said)))
            return [doc.typed, doc.sent, doc.seen]
        }
        XCTAssertEqual(places("#1 план принимаю"), [[0], [1], []])
        XCTAssertEqual(places("да: принимаю"), [[], [0, 1], [0]])
        XCTAssertEqual(places("принимаю"), [[1], [0], [0]])
    }

    /// Task 252: another session's entry is named in `foreign`, its own
    /// session's not, and a deleted entry moves the names after it a place
    /// up; the deleted one's name goes with it.
    func testAnotherSessionsEntryIsNamedAndMovesWithADeletion() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Сдвиг")
        let file = "1-sdvig/task.md"
        _ = try await desk.apply(.post(number: 1, by: agent, text: "Своя."))
        _ = try await desk.apply(.comment(number: 1, text: "Владелец", images: []))
        _ = try await desk.apply(.post(number: 1, by: agent, text: "Чужая.", foreign: true))
        _ = try await desk.apply(.post(number: 1, by: agent, text: "Ещё чужая.", foreign: true))
        XCTAssertEqual(TrackerFormat.parse(read(file)).foreign, [3, 4])
        var entry = TrackerFormat.parse(read(file)).entries[2]
        _ = try await desk.apply(.deleteEntry(number: 1, entry: 2, at: entry.at, author: entry.author))
        XCTAssertEqual(TrackerFormat.parse(read(file)).foreign, [2, 3])
        entry = TrackerFormat.parse(read(file)).entries[2]
        _ = try await desk.apply(.deleteEntry(number: 1, entry: 2, at: entry.at, author: entry.author))
        XCTAssertEqual(TrackerFormat.parse(read(file)).foreign, [2])
        XCTAssertTrue(read(file).contains("\nforeign: 2\n"), read(file))
    }

    /// A session reading the feed reads another session's entries as the
    /// owner's: the count of read entries moves past them (task 252).
    func testReadingReadsAnotherSessionsEntries() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Чтение")
        let file = "1-chtenie/task.md"
        _ = try await desk.apply(.post(number: 1, by: agent, text: "Своя."))
        let own = TrackerFormat.parse(read(file))
        _ = try await desk.apply(.markRead(number: 1, entries: own.entries.count))
        XCTAssertEqual(TrackerFormat.parse(read(file)).read, own.read)
        _ = try await desk.apply(.post(number: 1, by: agent, text: "Чужая.", foreign: true))
        let theirs = TrackerFormat.parse(read(file))
        XCTAssertEqual(LiveHelperDaemon.sessionsUnread(theirs), 1)
        _ = try await desk.apply(.markRead(number: 1, entries: theirs.entries.count))
        let after = TrackerFormat.parse(read(file))
        XCTAssertEqual(after.read, theirs.entries.count)
        XCTAssertEqual(LiveHelperDaemon.sessionsUnread(after), 0)
    }

    /// A deleted entry takes the pictures only it showed, and the count of
    /// read entries loses it when it was among them.
    func testDeleteEntryTakesItsOwnPictures() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Удаление")
        let file = "1-udalenie/task.md"
        let png = project + "/shot.png"
        try Data([1, 2, 3]).write(to: URL(fileURLWithPath: png))
        _ = try await desk.apply(.comment(number: 1, text: "Первый", images: [png, png]))
        _ = try await desk.apply(.comment(number: 1, text: "Второй", images: []))
        _ = try await desk.apply(.markRead(number: 1, entries: 3))
        XCTAssertTrue(read(file).contains("\nread: 3\n"))
        // The request shows the second picture too: it stays.
        _ = try await desk.apply(.edit(number: 1, title: nil, body: "Запрос ![](img-2.png)"))
        var doc = TrackerFormat.parse(read(file))
        XCTAssertEqual(doc.entries.count, 3)
        let first = doc.entries[1]

        // A heading other than the one the window saw is refused.
        let refused = await refusal {
            try await desk.apply(
                .deleteEntry(number: 1, entry: 1, at: first.at, author: "session x"))
        }
        XCTAssertEqual(refused, .entryChanged(1))
        XCTAssertEqual(TrackerRefusal.entryChanged(1).routeFailureCode, "tracker_entry_changed")

        let index = try await desk.apply(
            .deleteEntry(number: 1, entry: 1, at: first.at, author: first.author))
        doc = TrackerFormat.parse(read(file))
        XCTAssertEqual(doc.entries.map(\.text), [doc.entries[0].text, "Второй\n"])
        XCTAssertEqual(doc.read, 2)
        XCTAssertEqual(names("1-udalenie"), ["img-2.png", "task.md"])
        XCTAssertEqual(index.item(1)?.images, 1)

        // One not yet among the read: the count stays.
        _ = try await desk.apply(.comment(number: 1, text: "Третий", images: []))
        let last = TrackerFormat.parse(read(file)).entries[2]
        _ = try await desk.apply(
            .deleteEntry(number: 1, entry: 2, at: last.at, author: last.author))
        doc = TrackerFormat.parse(read(file))
        XCTAssertEqual(doc.entries.map(\.text).last, "Второй\n")
        XCTAssertEqual(doc.read, 2)
    }

    /// The owner's comment edited: new words, a picture taken away and one
    /// added; the one taken goes from the folder.
    func testEditEntryRewritesTheWordsAndPictures() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Правка")
        let file = "1-pravka/task.md"
        let png = project + "/shot.png"
        try Data([1, 2, 3]).write(to: URL(fileURLWithPath: png))
        _ = try await desk.apply(.comment(number: 1, text: "Было", images: [png, png]))
        _ = try await desk.apply(.comment(number: 1, text: "Потом", images: []))
        var doc = TrackerFormat.parse(read(file))
        let first = doc.entries[1]

        _ = try await desk.apply(
            .editEntry(
                number: 1, entry: 1, at: first.at, author: first.author, text: "Стало\n",
                keep: ["img-2.png"], images: [png]))
        doc = TrackerFormat.parse(read(file))
        XCTAssertEqual(doc.entries[1].text, "Стало\n\n![](img-2.png)\n![](img-3.png)\n")
        XCTAssertEqual(doc.entries[1].at, first.at)
        XCTAssertEqual(doc.entries[2].text, "Потом\n")
        XCTAssertEqual(names("1-pravka"), ["img-2.png", "img-3.png", "task.md"])

        // A heading the window did not see is refused, nothing copied.
        let refused = await refusal {
            try await desk.apply(
                .editEntry(
                    number: 1, entry: 5, at: first.at, author: "owner", text: "x", keep: [],
                    images: [png]))
        }
        XCTAssertEqual(refused, .entryChanged(1))
        XCTAssertEqual(names("1-pravka"), ["img-2.png", "img-3.png", "task.md"])

        // Nothing left: the entry goes.
        let edited = TrackerFormat.parse(read(file)).entries[1]
        _ = try await desk.apply(
            .editEntry(
                number: 1, entry: 1, at: edited.at, author: edited.author, text: "", keep: [],
                images: []))
        doc = TrackerFormat.parse(read(file))
        XCTAssertEqual(doc.entries.map(\.text).last, "Потом\n")
        XCTAssertEqual(doc.entries.count, 2)
        XCTAssertEqual(names("1-pravka"), ["task.md"])
    }

    /// A picture taken out of an entry of anyone's: its words stay as they
    /// were written.
    func testEditEntryWithoutWordsTakesOnlyThePictures() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Картинка")
        let file = "1-kartinka/task.md"
        write(
            file,
            read(file)
                + "\n## 2026-11-19 16:10 · session a\nГотово: ![](img-1.png) и ![](img-2.png)\n"
                + "Конец.\n")
        write("1-kartinka/img-1.png", "1")
        write("1-kartinka/img-2.png", "2")

        _ = try await desk.apply(
            .editEntry(
                number: 1, entry: 1, at: "2026-11-19 16:10", author: "session a", text: nil,
                keep: ["img-2.png"], images: []))
        XCTAssertTrue(
            read(file).hasSuffix("· session a\nГотово:  и ![](img-2.png)\nКонец.\n"))
        XCTAssertEqual(names("1-kartinka"), ["img-2.png", "task.md"])
    }

    func testReplyQuotesTheEntry() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Ответ")
        let file = "1-otvet/task.md"
        _ = try await desk.apply(.comment(number: 1, text: "Вопрос?\nПодробно.", images: []))
        let asked = TrackerFormat.parse(read(file)).entries[1]

        _ = try await desk.apply(
            .reply(
                number: 1, text: "Сам отвечу", images: [], entry: 1, at: asked.at,
                author: asked.author))
        let doc = TrackerFormat.parse(read(file))
        XCTAssertEqual(
            doc.entries[2].text,
            "> \(asked.at) · owner\n> Вопрос?\n> Подробно.\n\nСам отвечу\n")

        // Edited, the reply keeps its quote.
        let reply = doc.entries[2]
        _ = try await desk.apply(
            .editEntry(
                number: 1, entry: 2, at: reply.at, author: reply.author, text: "Иначе",
                keep: [], images: []))
        XCTAssertEqual(
            TrackerFormat.parse(read(file)).entries[2].text,
            "> \(asked.at) · owner\n> Вопрос?\n> Подробно.\n\nИначе\n")

        let refused = await refusal {
            try await desk.apply(
                .reply(number: 1, text: "x", images: [], entry: 5, at: asked.at, author: "owner"))
        }
        XCTAssertEqual(refused, .entryChanged(1))
    }

    /// An item closed outside, with its date, goes into the archive with
    /// that date: archiving is no new closing.
    func testClosingAgainKeepsTheFirstDate() async throws {
        let desk = try await createdDesk()
        write("1-epik/epic.md", "---\ntitle: Эпик\nclosed: 2026-11-01T10:00:00+05:00\n---\n")
        write(
            "1-epik/2-a/task.md",
            "---\ntitle: a\nstatus: dropped\nclosed: 2026-11-02T10:00:00+05:00\n---\n")
        write(".last-number", "2\n")
        clock.advance(3600)

        await desk.rescan()

        let index = await desk.index()
        XCTAssertTrue(index.items.isEmpty)
        XCTAssertEqual(index.archive?.row(1)?.closed, "2026-11-01T10:00:00+05:00")
        XCTAssertEqual(index.archive?.row(2)?.closed, "2026-11-02T10:00:00+05:00")
        XCTAssertEqual(index.archive?.row(2)?.status, .dropped)
    }

    func testDuplicateNumberRefusesEveryWrite() async throws {
        let desk = try await createdDesk()
        write("7-a/task.md", "---\ntitle: A\n---\n")
        write("7-b/task.md", "---\ntitle: B\n---\n")
        write(".last-number", "7\n")
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        let png = project + "/shot.png"
        try Data([1]).write(to: URL(fileURLWithPath: png))
        let index = await desk.index()
        XCTAssertEqual(index.items.filter(\.duplicate).map(\.number), [7, 7])

        for change: TrackerChange in [
            .edit(number: 7, title: "C", body: nil),
            .setStatus(number: 7, status: .done),
            .comment(number: 7, text: "a", images: [png]),
            .place(number: 7, epic: 8, after: nil),
            .place(number: 7, epic: nil, after: nil),
            .renameFolder(number: 7, slug: "c"),
        ] {
            let refused = await refusal { try await desk.apply(change) }
            XCTAssertEqual(refused, .duplicate(7), "\(change)")
        }
        XCTAssertEqual(read("7-a/task.md"), "---\ntitle: A\n---\n")
        XCTAssertEqual(read("7-b/task.md"), "---\ntitle: B\n---\n")
        XCTAssertEqual(names(""), [".last-number", "7-a", "7-b", "8-epik", "archive.jsonl", "notes.md"])
        XCTAssertEqual(TrackerRefusal.duplicate(7).routeFailureCode, "tracker_duplicate")
    }

    func testCommentRefusesNonImageAndHugeImage() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Картинки")
        let before = read("1-kartinki/task.md")
        let text = project + "/notes.txt"
        let huge = project + "/huge.png"
        let limit = project + "/limit.PNG"
        try Data("x".utf8).write(to: URL(fileURLWithPath: text))
        try file(huge, bytes: 20 * 1024 * 1024 + 1)
        try file(limit, bytes: 20 * 1024 * 1024)
        let png = project + "/ok.png"
        try Data([1]).write(to: URL(fileURLWithPath: png))

        let notImage = await refusal {
            try await desk.apply(.comment(number: 1, text: "a", images: [png, text]))
        }
        XCTAssertEqual(notImage, .notAnImage(text))
        let missing = await refusal {
            try await desk.apply(.comment(number: 1, text: "a", images: [project + "/gone.png"]))
        }
        XCTAssertEqual(missing, .notAnImage(project + "/gone.png"))
        let tooLarge = await refusal {
            try await desk.apply(.comment(number: 1, text: "a", images: [png, huge]))
        }
        XCTAssertEqual(tooLarge, .imageTooLarge(huge))
        XCTAssertEqual(read("1-kartinki/task.md"), before)
        XCTAssertEqual(names("1-kartinki"), ["task.md"])

        _ = try await desk.apply(.comment(number: 1, text: "a", images: [limit]))
        XCTAssertEqual(names("1-kartinki"), ["img-1.png", "task.md"])
    }

    // MARK: Files of a comment

    /// A file pasted into a comment is copied into the folder under its own
    /// name and shown by a link after the pictures: «файлы в комментарии»
    /// (the owner, 2026-11-30, task 44). The original stays where it was.
    func testCommentCopiesFilesUnderTheirNamesAndLinksThem() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Files")
        let notes = project + "/notes.md"
        let png = project + "/shot.png"
        let odd = project + "/My plan (v2)_draft.pdf"
        try Data("# notes".utf8).write(to: URL(fileURLWithPath: notes))
        try Data([1]).write(to: URL(fileURLWithPath: png))
        try Data([2]).write(to: URL(fileURLWithPath: odd))

        _ = try await desk.apply(
            .comment(number: 1, text: "Вот", images: [png], files: [notes, odd]))

        XCTAssertEqual(
            fm.contents(atPath: tracker + "/1-files/notes.md"), Data("# notes".utf8))
        XCTAssertEqual(fm.contents(atPath: tracker + "/1-files/My-plan-v2-_draft.pdf"), Data([2]))
        XCTAssertTrue(fm.fileExists(atPath: notes))
        XCTAssertTrue(
            read("1-files/task.md").hasSuffix(
                "## 2026-11-19 15:40:00 +05:00 · owner\nВот\n\n![](img-1.png)\n[notes.md](notes.md)\n"
                    + "[My-plan-v2-\\_draft.pdf](My-plan-v2-_draft.pdf)\n"))
        let view = try await desk.task(1)
        XCTAssertEqual(view.files, ["My-plan-v2-_draft.pdf", "img-1.png", "notes.md"])

        // The same name again, and a name the tracker keeps for its own: the
        // copy takes -2 before the extension; files alone need no words.
        let task = project + "/task.md"
        try Data("t".utf8).write(to: URL(fileURLWithPath: task))
        _ = try await desk.apply(.comment(number: 1, text: "", images: [], files: [notes, task]))
        XCTAssertTrue(
            read("1-files/task.md").hasSuffix(
                "## 2026-11-19 15:40:00 +05:00 · owner\n[notes-2.md](notes-2.md)\n[task-2.md](task-2.md)\n"))
        XCTAssertEqual(fm.contents(atPath: tracker + "/1-files/task-2.md"), Data("t".utf8))
    }

    /// A link to a file takes the file; a folder, a link to one, a file
    /// gone and one past 20 MB are refused, and nothing is written.
    func testCommentFilesRefusals() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Files")
        let target = project + "/real.txt"
        try Data("real".utf8).write(to: URL(fileURLWithPath: target))
        let link = project + "/alias.txt"
        try fm.createSymbolicLink(atPath: link, withDestinationPath: target)
        let folder = project + "/dir"
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let folderLink = project + "/dir-link"
        try fm.createSymbolicLink(atPath: folderLink, withDestinationPath: folder)
        let huge = project + "/huge.bin"
        try file(huge, bytes: 20 * 1024 * 1024 + 1)
        let before = read("1-files/task.md")

        for (path, expected) in [
            (folder, TrackerRefusal.notAFile), (folderLink, .notAFile),
            (project + "/gone.txt", .noSuchFile), (huge, .fileTooLarge),
            ("relative.txt", .noSuchFile),
        ] {
            let refused = await refusal {
                try await desk.apply(
                    .comment(number: 1, text: "a", images: [], files: [target, path]))
            }
            XCTAssertEqual(refused, expected, path)
        }
        XCTAssertEqual(read("1-files/task.md"), before)
        XCTAssertEqual(names("1-files"), ["task.md"])

        _ = try await desk.apply(.comment(number: 1, text: "a", images: [], files: [link]))
        XCTAssertEqual(fm.contents(atPath: tracker + "/1-files/alias.txt"), Data("real".utf8))
        var info = stat()
        XCTAssertEqual(lstat(tracker + "/1-files/alias.txt", &info), 0)
        XCTAssertEqual(info.st_mode & S_IFMT, S_IFREG)
    }

    /// A reply and an edit take files as a comment does; the window's ×
    /// deletes such a file, and the comment keeps its link.
    func testReplyAndEditTakeFilesAndDeleteFileTakesOne() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Files")
        let doc = project + "/a.txt"
        try Data("a".utf8).write(to: URL(fileURLWithPath: doc))
        _ = try await desk.apply(.comment(number: 1, text: "Первый", images: []))
        var entry = TrackerFormat.parse(read("1-files/task.md")).entries[1]
        _ = try await desk.apply(
            .reply(
                number: 1, text: "Ответ", images: [], entry: 1, at: entry.at,
                author: entry.author, files: [doc]))
        XCTAssertTrue(read("1-files/task.md").hasSuffix("Ответ\n\n[a.txt](a.txt)\n"))

        entry = TrackerFormat.parse(read("1-files/task.md")).entries[1]
        _ = try await desk.apply(
            .editEntry(
                number: 1, entry: 1, at: entry.at, author: entry.author, text: "Первый, иначе",
                keep: [], images: [], files: [doc]))
        let entries = TrackerFormat.parse(read("1-files/task.md")).entries
        XCTAssertEqual(entries[1].text, "Первый, иначе\n\n[a-2.txt](a-2.txt)\n")

        _ = try await desk.apply(.deleteFile(number: 1, name: "a.txt"))
        XCTAssertEqual(names("1-files"), ["a-2.txt", "task.md"])
        XCTAssertTrue(read("1-files/task.md").contains("[a.txt](a.txt)"))
    }

    func testOwnFileNames() {
        XCTAssertEqual(TrackerDesk.ownFileName("notes.md"), "notes.md")
        XCTAssertEqual(TrackerDesk.ownFileName("заметки к задаче.md"), "заметки-к-задаче.md")
        XCTAssertEqual(TrackerDesk.ownFileName(".env"), "env")
        XCTAssertEqual(TrackerDesk.ownFileName("a [b] <c>#d|e:f.txt"), "a-b-c-d-e-f.txt")
        XCTAssertEqual(TrackerDesk.ownFileName("..."), "file")
        // The scan would leave it out: the feed would call it deleted.
        XCTAssertEqual(TrackerDesk.ownFileName("proof.sb-deadbeef-ABC123"), "proof-sb-deadbeef-ABC123")
        XCTAssertEqual(TrackerDesk.ownFileName("proof.sb-deadbeef-ABC123.md"), "proof.sb-deadbeef-ABC123.md")
        let long = String(repeating: "я", count: 150) + ".pdf"
        let cut = TrackerDesk.ownFileName(long)
        XCTAssertLessThanOrEqual(cut.utf8.count, 200)
        XCTAssertTrue(cut.hasSuffix("я.pdf"))
        let taken: Set<String> = ["x.md", "x-2.md"]
        XCTAssertEqual(TrackerDesk.freeOwnFileName("x.md") { taken.contains($0) }, "x-3.md")
        XCTAssertEqual(TrackerDesk.freeOwnFileName("IMG-1.png") { _ in false }, "IMG-1-2.png")
        XCTAssertEqual(TrackerDesk.freeOwnFileName("Epic.md") { _ in false }, "Epic-2.md")
        XCTAssertEqual(TrackerDesk.freeOwnFileName("img-a.png") { _ in false }, "img-a.png")
        XCTAssertEqual(TrackerDesk.fileLink("a_b*c.md"), "[a\\_b\\*c.md](a_b*c.md)")
    }

    // MARK: Renames

    func testRenameLeavesARelativeSymlink() async throws {
        let desk = try await createdDesk()
        write("13-x/task.md", "---\ntitle: X\n---\n")
        write(".last-number", "13\n")
        try await addTask(desk, "Лента истории")
        let revision = await desk.revision

        let index = try await desk.apply(.renameFolder(number: 14, slug: "history-feed"))

        XCTAssertEqual(index.item(14)?.folder, "14-history-feed")
        XCTAssertEqual(link("14-lenta-istorii"), "14-history-feed")
        XCTAssertTrue(isDirectory("14-history-feed"))
        XCTAssertEqual(index.aliases, ["14-lenta-istorii": "14-history-feed"])
        XCTAssertEqual(index.items.filter { $0.number == 14 }.count, 1)
        XCTAssertEqual(index.nextNumber(), 15)
        let renamed = await desk.revision
        XCTAssertEqual(renamed, revision + 1)

        // A writer holding the old path lands in the new folder.
        let handle = try XCTUnwrap(
            FileHandle(forWritingAtPath: tracker + "/14-lenta-istorii/task.md"))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("снаружи\n".utf8))
        try handle.close()
        XCTAssertTrue(read("14-history-feed/task.md").hasSuffix("created\nснаружи\n"))
        _ = try await desk.apply(.comment(number: 14, text: "после", images: []))
        XCTAssertTrue(read("14-history-feed/task.md").hasSuffix("· owner\nпосле\n"))
        XCTAssertNil(link("14-history-feed/task.md"))

        // The same slug, or one with nothing left, changes nothing.
        let before = await desk.revision
        _ = try await desk.apply(.renameFolder(number: 14, slug: "History Feed"))
        _ = try await desk.apply(.renameFolder(number: 14, slug: "!!!"))
        let after = await desk.revision
        XCTAssertEqual(after, before)
        XCTAssertEqual(names(""), [".last-number", "13-x", "14-history-feed", "14-lenta-istorii", "archive.jsonl", "notes.md"])
        let nothing = await refusal { try await desk.apply(.renameFolder(number: 3, slug: "a")) }
        XCTAssertEqual(nothing, .noSuchItem(3))
    }

    func testRenameBackReplacesItsOwnTrace() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Лента истории")
        _ = try await desk.apply(.renameFolder(number: 1, slug: "history-feed"))
        _ = try await desk.apply(.renameFolder(number: 1, slug: "feed"))
        XCTAssertEqual(link("1-history-feed"), "1-feed")
        XCTAssertEqual(link("1-lenta-istorii"), "1-history-feed")

        // `1-lenta-istorii` leads here through two links: it gives way.
        let index = try await desk.apply(.renameFolder(number: 1, slug: "lenta-istorii"))

        XCTAssertEqual(index.item(1)?.folder, "1-lenta-istorii")
        XCTAssertTrue(isDirectory("1-lenta-istorii"))
        XCTAssertEqual(link("1-feed"), "1-lenta-istorii")
        XCTAssertEqual(link("1-history-feed"), "1-feed")
        XCTAssertEqual(index.items.count, 1)
        XCTAssertTrue(read("1-history-feed/task.md").contains("title: Лента истории"))
    }

    func testRenameOntoATakenNameIsRefused() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Первая")
        try await addTask(desk, "Вторая")
        // A folder, a stray file and a link elsewhere all hold the name.
        try fm.createDirectory(atPath: tracker + "/1-dir", withIntermediateDirectories: false)
        write("1-file", "x")
        try fm.createSymbolicLink(atPath: tracker + "/1-elsewhere", withDestinationPath: "2-vtoraya")
        try fm.createSymbolicLink(atPath: tracker + "/1-dangling", withDestinationPath: "nowhere")

        for slug in ["dir", "file", "elsewhere", "dangling"] {
            let refused = await refusal { try await desk.apply(.renameFolder(number: 1, slug: slug)) }
            XCTAssertEqual(refused, .writeFailed("1-\(slug) already exists"), slug)
        }

        XCTAssertTrue(isDirectory("1-pervaya"))
        XCTAssertEqual(names("1-dir"), [])
        XCTAssertEqual(link("1-elsewhere"), "2-vtoraya")
        XCTAssertEqual(link("1-dangling"), "nowhere")
        let index = await desk.index()
        XCTAssertEqual(index.item(1)?.folder, "1-pervaya")
    }

    func testRenameWhenTheOldSpotIsTakenWritesANote() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Лента")
        let squatter = tracker + "/1-lenta"
        await desk.setHooks(
            TrackerDesk.Hooks(afterMove: { _, old in
                guard old == "1-lenta" else { return }
                try? FileManager.default.createDirectory(
                    atPath: squatter, withIntermediateDirectories: false)
            }))

        let index = try await desk.apply(.renameFolder(number: 1, slug: "feed"))

        XCTAssertNil(link("1-lenta"))
        XCTAssertTrue(isDirectory("1-lenta"))
        XCTAssertEqual(index.item(1)?.folder, "1-feed")
        XCTAssertTrue(
            read("1-feed/task.md").hasSuffix(
                "## 2026-11-19 15:40:00 +05:00 · note\n"
                    + "Moved from 1-lenta to 1-feed. Something already took the old name, "
                    + "so no link to the new folder was left there.\n"),
            read("1-feed/task.md"))
    }

    func testMoveToAnotherEpicLeavesSymlinkAndKeepsNumber() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Эпик А", after: nil))
        _ = try await desk.apply(.addEpic(title: "Эпик Б", after: nil))
        try await addTask(desk, "Задача")
        try await addTask(desk, "Сосед", epic: 2)

        var index = try await desk.apply(.place(number: 3, epic: 1, after: nil))
        XCTAssertEqual(index.item(3)?.folder, "1-epik-a/3-zadacha")
        XCTAssertEqual(index.item(3)?.epic, 1)
        XCTAssertEqual(link("3-zadacha"), "1-epik-a/3-zadacha")

        index = try await desk.apply(.place(number: 3, epic: 2, after: 4))
        XCTAssertEqual(index.item(3)?.folder, "2-epik-b/3-zadacha")
        XCTAssertEqual(index.items.filter { $0.epic == 2 }.map(\.number), [4, 3])
        XCTAssertEqual(link("1-epik-a/3-zadacha"), "../2-epik-b/3-zadacha")
        // The first trace still leads here, through the second.
        XCTAssertTrue(read("3-zadacha/task.md").contains("title: Задача"))

        index = try await desk.apply(.place(number: 3, epic: nil, after: nil))
        XCTAssertEqual(index.item(3)?.folder, "3-zadacha")
        XCTAssertTrue(isDirectory("3-zadacha"))
        XCTAssertNil(index.item(3)?.epic)
        XCTAssertEqual(link("2-epik-b/3-zadacha"), "../3-zadacha")
        XCTAssertTrue(read("1-epik-a/3-zadacha/task.md").contains("title: Задача"))
        XCTAssertEqual(index.items.filter { $0.number == 3 }.count, 1)
        XCTAssertEqual(index.items.first?.number, 3)
        XCTAssertEqual(index.nextNumber(), 5)

        let epicInEpic = await refusal { try await desk.apply(.place(number: 1, epic: 2, after: nil)) }
        XCTAssertEqual(epicInEpic, .writeFailed("an epic cannot go inside another epic"))
        let intoTask = await refusal { try await desk.apply(.place(number: 3, epic: 4, after: nil)) }
        XCTAssertEqual(intoTask, .notAnEpic(4))
    }

    func testMovingAnEpicTakesItsTasksAlong() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        try await addTask(desk, "Задача", epic: 1)

        let index = try await desk.apply(.renameFolder(number: 1, slug: "epic"))

        XCTAssertEqual(index.item(2)?.folder, "1-epic/2-zadacha")
        XCTAssertEqual(link("1-epik"), "1-epic")
        XCTAssertTrue(read("1-epik/2-zadacha/task.md").contains("title: Задача"))
    }

    func testRenameRefusedWhileWriting() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        try await addTask(desk, "Задача", epic: 1)
        let box = HookBox()
        await desk.setHooks(
            TrackerDesk.Hooks(beforeCommit: { desk, folder in
                guard folder == "1-epik/2-zadacha" else { return }
                for change: TrackerChange in [
                    .renameFolder(number: 2, slug: "task"),
                    .place(number: 2, epic: nil, after: nil),
                    .agentPlace(
                        number: 2, epic: nil, after: nil,
                        by: TrackerAgent(holder: "claude A", author: "session lead")),
                    .renameFolder(number: 1, slug: "epic"),
                ] {
                    do {
                        _ = try desk.apply(change)
                        box.record(nil)
                    } catch {
                        box.record(error)
                    }
                }
            }))

        _ = try await desk.apply(.comment(number: 2, text: "пишу", images: []))

        XCTAssertEqual(box.count, 4)
        XCTAssertEqual(box.refusals, [.busy(2), .busy(2), .busy(2), .busy(1)])
        XCTAssertTrue(read("1-epik/2-zadacha/task.md").hasSuffix("· owner\nпишу\n"))
        XCTAssertEqual(names(""), [".last-number", "1-epik", "archive.jsonl", "notes.md"])

        // Once the write is over, the rename goes through.
        await desk.setHooks(TrackerDesk.Hooks())
        let index = try await desk.apply(.renameFolder(number: 2, slug: "task"))
        XCTAssertEqual(index.item(2)?.folder, "1-epik/2-task")
    }

    /// A closed task goes into the archive with the links of its old names.
    /// What stays closed in its place, as an epic closed outside while a
    /// task of it is open, loses its links a day after its closing; an open
    /// task keeps them.
    func testSweepRemovesAliasesOfClosedTasksAfterADay() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        try await addTask(desk, "Работа", epic: 1)
        try await addTask(desk, "Открытая")
        try await addTask(desk, "Закрытая")
        _ = try await desk.apply(.renameFolder(number: 1, slug: "closed"))
        _ = try await desk.apply(.renameFolder(number: 3, slug: "open"))
        _ = try await desk.apply(.renameFolder(number: 4, slug: "done"))
        _ = try await desk.apply(.setStatus(number: 4, status: .done))
        XCTAssertNil(link("4-zakrytaya"))
        XCTAssertFalse(fm.fileExists(atPath: tracker + "/4-done"))

        write("1-closed/epic.md", "---\ntitle: Эпик\nclosed: 2026-11-19T15:40:00+05:00\n---\n")
        await desk.rescan()
        XCTAssertTrue(isDirectory("1-closed"))
        await desk.sweepAliases(now: start + 23 * 3600)
        XCTAssertEqual(link("1-epik"), "1-closed")
        let revision = await desk.revision

        await desk.sweepAliases(now: start + 25 * 3600)

        XCTAssertNil(link("1-epik"))
        XCTAssertFalse(fm.fileExists(atPath: tracker + "/1-epik"))
        XCTAssertTrue(isDirectory("1-closed"))
        XCTAssertEqual(link("3-otkrytaya"), "3-open")
        let index = await desk.index()
        XCTAssertEqual(index.aliases, ["3-otkrytaya": "3-open"])
        let swept = await desk.revision
        XCTAssertEqual(swept, revision + 1)
    }

    // MARK: Remove

    func testRemoveTakesTheTaskFolderAway() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "A")
        try await addTask(desk, "B")

        let index = try await desk.apply(.remove(number: 1, withTasks: false))

        XCTAssertEqual(index.items.map(\.number), [2])
        XCTAssertEqual(names(""), [".last-number", "2-b", "archive.jsonl", "notes.md"])
    }

    /// A number the tracker gave out is not given again: its history and
    /// the sessions know the item by it.
    func testRemoveKeepsTheNumber() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "A")
        try await addTask(desk, "B")

        _ = try await desk.apply(.remove(number: 2, withTasks: false))
        XCTAssertEqual(read(".last-number"), "2\n")
        let index = try await addTask(desk, "C")

        XCTAssertEqual(index.items.map(\.number), [1, 3])
        XCTAssertEqual(index.item(3)?.folder, "3-c")
    }

    func testRemoveTakesTheLinksOfOldNamesAway() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        try await addTask(desk, "A")
        _ = try await desk.apply(.place(number: 2, epic: 1, after: nil))
        XCTAssertEqual(link("2-a"), "1-epik/2-a")

        let index = try await desk.apply(.remove(number: 2, withTasks: false))

        XCTAssertNil(link("2-a"))
        XCTAssertEqual(names(""), [".last-number", "1-epik", "archive.jsonl", "notes.md"])
        XCTAssertEqual(names("1-epik"), ["epic.md"])
        XCTAssertEqual(index.aliases, [:])
        XCTAssertEqual(index.items.map(\.number), [1])
    }

    func testRemoveAnEpicWithItsTasks() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        try await addTask(desk, "A", epic: 1)
        try await addTask(desk, "B")
        _ = try await desk.apply(.place(number: 3, epic: 1, after: 2))

        let index = try await desk.apply(.remove(number: 1, withTasks: true))

        XCTAssertEqual(index.items, [])
        XCTAssertEqual(index.aliases, [:])
        XCTAssertEqual(names(""), [".last-number", "archive.jsonl", "notes.md"])
        XCTAssertEqual(read(".last-number"), "3\n")
    }

    /// Only the epic goes: its tasks stand where it stood, in their order.
    func testRemoveOnlyTheEpicLetsItsTasksOut() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Loose")
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        try await addTask(desk, "A", epic: 2)
        try await addTask(desk, "B", epic: 2)
        _ = try await desk.apply(.addEpic(title: "Другой", after: nil))

        let index = try await desk.apply(.remove(number: 2, withTasks: false))

        XCTAssertEqual(index.items.filter { $0.epic == nil }.map(\.number), [1, 3, 4, 5])
        XCTAssertEqual(index.item(3)?.folder, "3-a")
        XCTAssertEqual(index.item(4)?.folder, "4-b")
        XCTAssertNil(index.item(2))
        XCTAssertEqual(index.aliases, [:])
        XCTAssertEqual(names(""), [".last-number", "1-loose", "3-a", "4-b", "5-drugoy", "archive.jsonl", "notes.md"])
    }

    /// An old name whose link runs through the epic's folder still finds its
    /// task once the folder is gone.
    func testRemoveOnlyTheEpicKeepsOldNamesThatRanThroughIt() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        try await addTask(desk, "A")
        _ = try await desk.apply(.place(number: 2, epic: 1, after: nil))
        _ = try await desk.apply(.renameFolder(number: 2, slug: "b"))
        XCTAssertEqual(link("2-a"), "1-epik/2-a")
        XCTAssertEqual(link("1-epik/2-a"), "2-b")

        let index = try await desk.apply(.remove(number: 1, withTasks: false))

        XCTAssertEqual(link("2-a"), "2-b")
        XCTAssertEqual(index.aliases, ["2-a": "2-b"])
        XCTAssertEqual(index.item(2)?.folder, "2-b")
        XCTAssertEqual(names(""), [".last-number", "2-a", "2-b", "archive.jsonl", "notes.md"])
    }

    /// An old name that leads to the task through another old name, of the
    /// epic, is kept too.
    func testRemoveOnlyTheEpicKeepsOldNamesThroughOldNames() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Old", after: nil))
        try await addTask(desk, "Old")
        _ = try await desk.apply(.place(number: 2, epic: 1, after: nil))
        _ = try await desk.apply(.renameFolder(number: 2, slug: "a"))
        _ = try await desk.apply(.renameFolder(number: 1, slug: "epik"))
        XCTAssertEqual(link("2-old"), "1-old/2-old")
        XCTAssertEqual(link("1-old"), "1-epik")

        let index = try await desk.apply(.remove(number: 1, withTasks: false))

        XCTAssertEqual(link("2-old"), "2-a")
        XCTAssertNil(link("1-old"))
        XCTAssertEqual(index.aliases, ["2-old": "2-a"])
        XCTAssertEqual(names(""), [".last-number", "2-a", "2-old", "archive.jsonl", "notes.md"])
    }

    /// The first item of the top level: its tasks go first.
    func testRemoveOnlyTheFirstEpicPutsItsTasksFirst() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        try await addTask(desk, "A", epic: 1)
        try await addTask(desk, "Loose")

        let index = try await desk.apply(.remove(number: 1, withTasks: false))

        XCTAssertEqual(index.items.map(\.number), [2, 3])
        XCTAssertEqual(index.item(2)?.epic, nil)
    }

    func testRemoveIsRefusedWhileWritingAndForATwin() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        try await addTask(desk, "Задача", epic: 1)
        let box = HookBox()
        await desk.setHooks(
            TrackerDesk.Hooks(beforeCommit: { desk, folder in
                guard folder == "1-epik/2-zadacha" else { return }
                for change: TrackerChange in [
                    .remove(number: 2, withTasks: false),
                    .remove(number: 1, withTasks: true),
                    .remove(number: 1, withTasks: false),
                ] {
                    do {
                        _ = try desk.apply(change)
                        box.record(nil)
                    } catch {
                        box.record(error)
                    }
                }
            }))
        _ = try await desk.apply(.comment(number: 2, text: "пишу", images: []))
        await desk.setHooks(TrackerDesk.Hooks())

        XCTAssertEqual(box.refusals, [.busy(2), .busy(1), .busy(1)])
        XCTAssertEqual(names("1-epik"), ["2-zadacha", "epic.md"])

        write("7-a/task.md", "---\ntitle: A\n---\n")
        write("7-b/task.md", "---\ntitle: B\n---\n")
        let twin = await refusal { try await desk.apply(.remove(number: 7, withTasks: false)) }
        XCTAssertEqual(twin, .duplicate(7))
        XCTAssertEqual(names(""), [".last-number", "1-epik", "7-a", "7-b", "archive.jsonl", "notes.md"])
    }

    /// A name a task would take at the top that something else holds: no task
    /// moves before the refusal.
    func testRemoveOnlyTheEpicIsRefusedForATakenName() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        try await addTask(desk, "A", epic: 1)
        try await addTask(desk, "B", epic: 1)
        write("3-b", "stray")

        let refused = await refusal { try await desk.apply(.remove(number: 1, withTasks: false)) }

        guard case .writeFailed = refused else { return XCTFail("\(String(describing: refused))") }
        XCTAssertNil(link("1-epik/2-a"), "the first task did not move")
        XCTAssertTrue(isDirectory("1-epik/2-a"))
        XCTAssertEqual(names(""), [".last-number", "1-epik", "3-b", "archive.jsonl", "notes.md"])
        XCTAssertEqual(names("1-epik"), ["2-a", "3-b", "epic.md"])
    }

    /// A task whose header cannot be read stays in an epic the owner asks to
    /// remove alone: nothing moves, nothing goes.
    func testRemoveOnlyTheEpicIsRefusedForABrokenTask() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        try await addTask(desk, "A", epic: 1)
        try await addTask(desk, "B", epic: 1)
        write("1-epik/3-b/task.md", "---\ntitle: x\nнет закрытия\n")

        let refused = await refusal { try await desk.apply(.remove(number: 1, withTasks: false)) }

        XCTAssertEqual(refused, .headerBroken(3))
        XCTAssertNil(link("1-epik/2-a"), "the first task did not move")
        XCTAssertEqual(names(""), [".last-number", "1-epik", "archive.jsonl", "notes.md"])
        XCTAssertEqual(names("1-epik"), ["2-a", "3-b", "epic.md"])
    }

    // MARK: Order

    func testPlaceBetweenNeighboursAndRenumberWhenTight() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "A")
        try await addTask(desk, "B")
        try await addTask(desk, "C")

        var index = try await desk.apply(.place(number: 3, epic: nil, after: 1))
        XCTAssertEqual(index.items.map(\.number), [1, 3, 2])
        XCTAssertEqual(index.items.map(\.order), [1024, 1536, 2048])

        index = try await desk.apply(.place(number: 2, epic: nil, after: nil))
        XCTAssertEqual(index.items.map(\.number), [2, 1, 3])
        XCTAssertEqual(index.items.map(\.order), [0, 1024, 1536])

        index = try await addTask(desk, "D", after: 2)
        XCTAssertEqual(index.items.map(\.number), [2, 4, 1, 3])
        XCTAssertEqual(index.items.map(\.order), [0, 512, 1024, 1536])

        // No room between 1 and 3: the whole list is laid out again.
        write("3-c/task.md", read("3-c/task.md").replacingOccurrences(of: "order: 1536", with: "order: 1025"))
        index = try await desk.apply(.place(number: 2, epic: nil, after: 1))
        XCTAssertEqual(index.items.map(\.number), [4, 1, 2, 3])
        XCTAssertEqual(index.items.map(\.order), [1024, 2048, 3072, 4096])
        XCTAssertTrue(read("3-c/task.md").contains("order: 4096\n"))

        let unknown = await refusal { try await desk.apply(.place(number: 2, epic: nil, after: 99)) }
        XCTAssertEqual(unknown, .noSuchItem(99))
    }

    func testImportKeepsOrderAndBodies() async throws {
        let desk = try await createdDesk()
        let revision = await desk.revision

        let index = try await desk.apply(
            .importTodo(
                epics: [
                    TrackerImportEpic(
                        title: "Первый раздел",
                        tasks: [
                            TrackerImportTask(title: "Раз", body: "Тело раз"),
                            TrackerImportTask(title: "Два", body: nil),
                        ]),
                    TrackerImportEpic(title: "Пустой раздел", tasks: []),
                ],
                tasks: [
                    TrackerImportTask(title: "Вольная", body: "Без раздела\nв две строки"),
                    TrackerImportTask(title: "Ещё", body: nil),
                ]))

        XCTAssertEqual(index.items.map(\.number), [1, 2, 3, 4, 5, 6])
        XCTAssertEqual(
            index.items.map(\.folder),
            [
                "1-volnaya", "2-eshche", "3-pervyy-razdel", "3-pervyy-razdel/4-raz",
                "3-pervyy-razdel/5-dva", "6-pustoy-razdel",
            ])
        XCTAssertEqual(index.items.map(\.isEpic), [false, false, true, false, false, true])
        XCTAssertEqual(
            TrackerFormat.parse(read("1-volnaya/task.md")).body, "Без раздела\nв две строки\n")
        XCTAssertEqual(TrackerFormat.parse(read("3-pervyy-razdel/4-raz/task.md")).body, "Тело раз\n")
        XCTAssertEqual(TrackerFormat.parse(read("3-pervyy-razdel/5-dva/task.md")).body, "")
        let imported = await desk.revision
        XCTAssertEqual(imported, revision + 1)
    }

    // MARK: Revision and writes

    func testRevisionGrowsAndChangesFires() async throws {
        let desk = makeDesk()
        var iterator = await desk.changes().makeAsyncIterator()
        let first = await desk.revision
        XCTAssertEqual(first, 0)

        _ = try await desk.apply(.create)
        var woke: Void? = await iterator.next()
        XCTAssertNotNil(woke)
        let created = await desk.revision
        XCTAssertEqual(created, 1)

        try await addTask(desk, "Задача")
        woke = await iterator.next()
        XCTAssertNotNil(woke)
        let added = await desk.revision
        XCTAssertEqual(added, 2)

        await desk.rescan()
        let still = await desk.revision
        XCTAssertEqual(still, 2)

        write("9-outside/task.md", "---\ntitle: Снаружи\n---\n")
        await desk.rescan()
        woke = await iterator.next()
        XCTAssertNotNil(woke)
        let outside = await desk.revision
        XCTAssertEqual(outside, 3)
        let index = await desk.index()
        XCTAssertEqual(index.item(9)?.title, "Снаружи")
    }

    func testWritesKeepTheModeAndLeaveNoTemporaryFile() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Задача")
        let path = tracker + "/1-zadacha/task.md"
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)

        _ = try await desk.apply(.comment(number: 1, text: "x", images: []))

        let mode = try fm.attributesOfItem(atPath: path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        XCTAssertEqual(names("1-zadacha"), ["task.md"])
        XCTAssertEqual(names(""), [".last-number", "1-zadacha", "archive.jsonl", "notes.md"])
    }

    // MARK: A session's changes

    private let agent = TrackerAgent(holder: "claude 4b1f9a2c-0000", author: "session app")

    private func agentDesk() async throws -> TrackerDesk {
        let desk = try await createdDesk()
        try await addTask(desk, "Задача", body: "Запрос.")
        return desk
    }

    func testAPostIsAnEntryOfTheSession() async throws {
        let desk = try await agentDesk()
        let before = TrackerFormat.parse(read("1-zadacha/task.md"))
        clock.advance(60)

        let index = try await desk.apply(.post(number: 1, by: agent, text: "Done."))

        let text = read("1-zadacha/task.md")
        XCTAssertTrue(text.hasSuffix("\n\n## 2026-11-19 15:41:00 +05:00 · session app\nDone.\n"), text)
        XCTAssertEqual(index.item(1)?.entries, 2)
        XCTAssertEqual(TrackerFormat.parse(text).read, before.read)
        XCTAssertEqual(TrackerFormat.parse(text).header, before.header)
    }

    /// Closing one task takes it into the archive and leaves the others as
    /// they were: a post still goes through to a live one, and none reaches
    /// the archived one.
    func testAPostStillGoesThroughBesideAnArchivedTask() async throws {
        let desk = try await agentDesk()
        _ = try await addTask(desk, "Вторая")
        _ = try await desk.apply(.setStatus(number: 2, status: .done))

        let index = try await desk.apply(.post(number: 1, by: agent, text: "Late."))

        XCTAssertNotNil(index.archive?.row(2))
        XCTAssertEqual(index.item(1)?.entries, 2)
        XCTAssertTrue(read("1-zadacha/task.md").hasSuffix("\nLate.\n"))
        let refused = await refusal { try await desk.apply(.post(number: 2, by: self.agent, text: "Late.")) }
        XCTAssertEqual(refused, .noSuchItem(2))
        // A session's write that finds it gone is told where it went.
        do {
            _ = try await desk.applyingForAgent(.post(number: 2, by: agent, text: "Late."), number: 2)
            XCTFail("a post reached the archive")
        } catch {
            XCTAssertEqual(error as? TrackerRefusal, .archived(2))
        }
    }

    func testTakingSetsWorkingTheHolderAndANote() async throws {
        let desk = try await agentDesk()

        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .working, slug: nil, expecting: nil))

        let doc = TrackerFormat.parse(read("1-zadacha/task.md"))
        XCTAssertEqual(doc.status, .working)
        XCTAssertEqual(doc.session, "claude 4b1f9a2c-0000")
        XCTAssertEqual(doc.entries.last?.author, "note")
        XCTAssertEqual(doc.entries.last?.text, "taken by app\n")
        let held = try await desk.holder(of: 1)
        XCTAssertEqual(held, "claude 4b1f9a2c-0000")
    }

    func testTakingWithASlugRenamesTheFolder() async throws {
        let desk = try await agentDesk()

        let index = try await desk.apply(
            .agentStatus(
                number: 1, by: agent, status: .working, slug: "login-form", expecting: nil))

        XCTAssertEqual(index.item(1)?.folder, "1-login-form")
        XCTAssertEqual(link("1-zadacha"), "1-login-form")
        XCTAssertTrue(read("1-login-form/task.md").contains("session: claude"))
    }

    func testAnotherHolderIsTaken() async throws {
        let desk = try await agentDesk()
        _ = try await desk.apply(
            .agentStatus(
                number: 1, by: TrackerAgent(holder: "codex X", author: "session other"),
                status: .working, slug: nil, expecting: nil))
        let before = read("1-zadacha/task.md")

        let refused = await refusal {
            try await desk.apply(
                .agentStatus(number: 1, by: self.agent, status: .working, slug: nil, expecting: nil))
        }

        XCTAssertEqual(refused, .taken(1))
        XCTAssertEqual(read("1-zadacha/task.md"), before)

        // The caller saw the holder dead: it expects it, and takes over.
        _ = try await desk.apply(
            .agentStatus(
                number: 1, by: agent, status: .working, slug: nil, expecting: TrackerHeld(id: "codex X")))
        let held = try await desk.holder(of: 1)
        XCTAssertEqual(held, "claude 4b1f9a2c-0000")
    }

    func testReviewKeepsTheHolderAndOpenReleasesIt() async throws {
        let desk = try await agentDesk()
        await unmarked(desk, "1-zadacha/task.md")
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .working, slug: nil, expecting: nil))

        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .review, slug: nil, expecting: nil))
        var doc = TrackerFormat.parse(read("1-zadacha/task.md"))
        XCTAssertEqual(doc.status, .review)
        XCTAssertEqual(doc.session, "claude 4b1f9a2c-0000")
        XCTAssertEqual(doc.entries.last?.text, "ready for review by app\n")

        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .open, slug: nil, expecting: nil))
        doc = TrackerFormat.parse(read("1-zadacha/task.md"))
        XCTAssertEqual(doc.status, .open)
        XCTAssertNil(doc.session)
        XCTAssertNil(doc.value("session"))
        XCTAssertEqual(doc.entries.last?.text, "released by app\n")
    }

    func testTheOwnersStatusesAreRefused() async throws {
        let desk = try await agentDesk()
        await unmarked(desk, "1-zadacha/task.md")
        for status in [TrackerStatus.done, .dropped, .returned] {
            let refused = await refusal {
                try await desk.apply(
                    .agentStatus(number: 1, by: self.agent, status: status, slug: nil, expecting: nil))
            }
            XCTAssertEqual(refused, .ownerOnlyStatus(1))
        }
        // A file git cannot read keeps the closed task in its folder.
        let tracker = self.tracker
        await desk.setHooks(
            .init(beforeSnapshotCheck: { _, folder in
                let path = tracker + "/" + folder + "/locked.txt"
                guard !FileManager.default.fileExists(atPath: path) else { return }
                FileManager.default.createFile(atPath: path, contents: Data("x".utf8))
                chmod(path, 0)
            }))
        let kept = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }
        guard case .gitFailed = kept else { return XCTFail("\(String(describing: kept))") }
        let closed = await refusal {
            try await desk.apply(
                .agentStatus(number: 1, by: self.agent, status: .working, slug: nil, expecting: nil))
        }
        XCTAssertEqual(closed, .closed(1))
        chmod(tracker + "/1-zadacha/locked.txt", 0o644)
    }

    private func epicDesk() async throws -> TrackerDesk {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        return desk
    }

    func testTakingAnEpicMakesTheLead() async throws {
        let desk = try await epicDesk()
        let before = TrackerFormat.parse(read("1-epik/epic.md"))

        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .working, slug: nil, expecting: nil))

        let doc = TrackerFormat.parse(read("1-epik/epic.md"))
        XCTAssertEqual(doc.session, "claude 4b1f9a2c-0000")
        XCTAssertEqual(doc.entries.last?.author, "note")
        XCTAssertEqual(doc.entries.last?.text, "led by app\n")
        XCTAssertEqual(doc.status, before.status)
        XCTAssertEqual(doc.closed, before.closed)
        XCTAssertNil(doc.value("status"))
    }

    func testAnotherLeadIsTaken() async throws {
        let desk = try await epicDesk()
        _ = try await desk.apply(
            .agentStatus(
                number: 1, by: TrackerAgent(holder: "codex X", author: "session other"),
                status: .working, slug: nil, expecting: nil))
        let before = read("1-epik/epic.md")

        let refused = await refusal {
            try await desk.apply(
                .agentStatus(number: 1, by: self.agent, status: .working, slug: nil, expecting: nil))
        }

        XCTAssertEqual(refused, .taken(1))
        XCTAssertEqual(read("1-epik/epic.md"), before)
    }

    func testAnEpicLetGoBySession() async throws {
        let desk = try await epicDesk()
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .working, slug: nil, expecting: nil))

        let refused = await refusal {
            try await desk.apply(
                .agentStatus(number: 1, by: self.agent, status: .review, slug: nil, expecting: nil))
        }
        // An epic hands over at a gate only: on no stage, at none.
        XCTAssertEqual(refused, .gate(1, "", kind: .epic))

        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .open, slug: nil, expecting: nil))
        let doc = TrackerFormat.parse(read("1-epik/epic.md"))
        XCTAssertNil(doc.value("session"))
        XCTAssertEqual(doc.entries.last?.text, "released by app\n")
    }

    func testSetTagsWritesTheKeyWithNoNote() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Задача")
        let file = "1-zadacha/task.md"
        let entries = TrackerFormat.parse(read(file)).entries

        var index = try await desk.apply(.setTags(number: 1, tags: [" ui ", "Pay", "UI", "", "a,b"]))
        var doc = TrackerFormat.parse(read(file))
        XCTAssertEqual(doc.value("tags"), "ui, Pay, a, b")
        XCTAssertEqual(doc.tags, ["ui", "Pay", "a", "b"])
        XCTAssertEqual(doc.entries, entries)
        XCTAssertEqual(index.item(1)?.tags, ["ui", "Pay", "a", "b"])

        // The same tags again write nothing.
        let before = read(file)
        _ = try await desk.apply(.setTags(number: 1, tags: ["ui", "Pay", "a", "b"]))
        XCTAssertEqual(read(file), before)

        index = try await desk.apply(.setTags(number: 1, tags: []))
        doc = TrackerFormat.parse(read(file))
        XCTAssertNil(doc.value("tags"))
        XCTAssertEqual(index.item(1)?.tags, [])
    }

    func testSetTagsRefusesAnEpic() async throws {
        let desk = try await epicDesk()
        do {
            _ = try await desk.apply(.setTags(number: 1, tags: ["ui"]))
            XCTFail("an epic took tags")
        } catch let refusal as TrackerRefusal {
            XCTAssertEqual(refusal, .isAnEpic(1))
        }
    }

    func testTagsAreReadAsWrittenByHand() {
        let doc = TrackerFormat.parse("---\ntitle: T\ntags: ui,  ,login , UI\n---\nBody\n")
        XCTAssertEqual(doc.tags, ["ui", "login"])
        XCTAssertEqual(TrackerFormat.tags([String(repeating: "x", count: 50)]), [String(repeating: "x", count: 40)])
        XCTAssertEqual(TrackerFormat.tags((0..<30).map { "t\($0)" }).count, 20)
    }

    // Codex's review of task 30 (2026-11-30): the window draws `#` before
    // each tag and sends what was typed, so the helper's list is the only one.
    func testATagLosesItsHashAndIsCutByCharacters() {
        XCTAssertEqual(TrackerFormat.tags("#ui, ## db,ui, #"), ["ui", "db"])
        XCTAssertEqual(TrackerFormat.tags(["\u{2028}x\u{2029}"]), ["x"])
        // Forty characters, whatever each is made of: no emoji cut in half.
        let smile = String(repeating: "a", count: 39) + "😀"
        XCTAssertEqual(TrackerFormat.tags([smile]), [smile])
        let faces = String(repeating: "😀", count: 41)
        XCTAssertEqual(TrackerFormat.tags([faces]), [String(repeating: "😀", count: 40)])
        let family = String(repeating: "👨‍👩‍👧", count: 41)
        XCTAssertEqual(TrackerFormat.tags([family]).first?.count, 40)
    }

    func testATagIsComposedSoItsTwinsAreOne() {
        let composed = "caf\u{E9}"
        let decomposed = "cafe\u{301}"
        let tags = TrackerFormat.tags([decomposed, composed])
        XCTAssertEqual(tags.count, 1)
        XCTAssertEqual(Array(tags[0].unicodeScalars), Array(composed.unicodeScalars))
    }

    func testTheTagsAHeaderHasAlreadyWriteNothing() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Задача")
        let file = "1-zadacha/task.md"
        _ = try await desk.apply(.setTags(number: 1, tags: ["ui", "db"]))
        write(file, read(file).replacingOccurrences(of: "tags: ui, db", with: "tags: ui,db"))
        await desk.rescan()
        let before = read(file)
        let revision = await desk.revision

        _ = try await desk.apply(.setTags(number: 1, tags: ["ui", "#db"]))
        XCTAssertEqual(read(file), before, "spelt by hand, the same list")
        let after = await desk.revision
        XCTAssertEqual(after, revision)
    }

    func testSetModeWritesTheKeyAndANote() async throws {
        let desk = try await epicDesk()
        try await addTask(desk, "Задача", epic: 1)

        _ = try await desk.apply(.setMode(number: 1, mode: .auto))
        var doc = TrackerFormat.parse(read("1-epik/epic.md"))
        XCTAssertEqual(doc.value("mode"), "auto")
        XCTAssertEqual(doc.mode, .auto)
        XCTAssertEqual(doc.entries.last?.text, "mode auto by owner\n")

        _ = try await desk.apply(.setMode(number: 2, mode: .auto))
        let taskFile = "1-epik/2-zadacha/task.md"
        doc = TrackerFormat.parse(read(taskFile))
        XCTAssertEqual(doc.value("mode"), "auto")
        XCTAssertEqual(doc.entries.last?.text, "mode auto by owner\n")

        let epicBefore = read("1-epik/epic.md")
        let taskBefore = read(taskFile)
        _ = try await desk.apply(.setMode(number: 1, mode: .auto))
        _ = try await desk.apply(.setMode(number: 2, mode: .auto))
        XCTAssertEqual(read("1-epik/epic.md"), epicBefore)
        XCTAssertEqual(read(taskFile), taskBefore)

        _ = try await desk.apply(.setMode(number: 1, mode: .interactive))
        XCTAssertEqual(
            TrackerFormat.parse(read("1-epik/epic.md")).entries.last?.text,
            "mode interactive by owner\n")
    }

    private func held(_ title: String, status: String, session: String) -> String {
        "---\ntitle: \(title)\nstatus: \(status)\nsession: \(session)\n---\nBody.\n"
    }

    func testReleaseLetsTheEpicAndItsTasksGo() async throws {
        let desk = try await epicDesk()
        write("1-epik/epic.md", "---\ntitle: Эпик\nsession: claude A\n---\n")
        write("1-epik/2-a/task.md", held("a", status: "working", session: "claude A"))
        write("1-epik/3-b/task.md", held("b", status: "review", session: "claude A"))
        write("1-epik/4-c/task.md", held("c", status: "working", session: "codex B"))
        let untouched = read("1-epik/4-c/task.md")

        let index = try await desk.apply(.letGo(epic: 1))

        XCTAssertEqual(index.item(1)?.session, nil)
        for file in ["1-epik/epic.md", "1-epik/2-a/task.md", "1-epik/3-b/task.md"] {
            let doc = TrackerFormat.parse(read(file))
            XCTAssertNil(doc.value("session"), file)
            XCTAssertEqual(doc.entries.last?.author, "note", file)
            XCTAssertEqual(doc.entries.last?.text, "released by owner\n", file)
        }
        XCTAssertEqual(TrackerFormat.parse(read("1-epik/2-a/task.md")).status, .open)
        XCTAssertEqual(TrackerFormat.parse(read("1-epik/3-b/task.md")).status, .review)
        XCTAssertEqual(read("1-epik/4-c/task.md"), untouched)
    }

    /// Task 193: the owner removed a session, and everything it held goes,
    /// as on the owner's release of an epic; what others hold stays.
    func testReleasingARemovedHolderLetsAllItHeldGo() async throws {
        let desk = try await epicDesk()
        let made = try await desk.apply(.newRelease(title: "0.6"))
        let release = try XCTUnwrap(made.items.first { $0.isRelease })
        let releaseFile = release.folder + "/release.md"
        write("1-epik/epic.md", "---\ntitle: Эпик\nsession: claude A\nat_gate: design\n---\n")
        write(releaseFile, "---\ntitle: 0.6\nsession: claude A\nat_gate: version\n---\n")
        write("1-epik/3-a/task.md", held("a", status: "working", session: "claude A"))
        write("1-epik/4-b/task.md", held("b", status: "review", session: "claude A"))
        write("1-epik/5-c/task.md", held("c", status: "working", session: "codex B"))
        write("6-d/task.md", held("d", status: "working", session: "claude A2"))
        // Spelled as a hand may: the window names it the row's all the same.
        write("7-e/task.md", held("e", status: "working", session: "claude  a"))
        await desk.rescan()
        let others = [read("1-epik/5-c/task.md"), read("6-d/task.md")]

        let index = try await desk.apply(.releaseHolder(holder: "claude A"))

        for number in [1, release.number, 3, 4, 7] {
            XCTAssertNil(index.item(number)?.session, "#\(number)")
        }
        for file in ["1-epik/epic.md", releaseFile, "1-epik/3-a/task.md", "1-epik/4-b/task.md", "7-e/task.md"] {
            let doc = TrackerFormat.parse(read(file))
            XCTAssertNil(doc.value("session"), file)
            XCTAssertNil(doc.value("at_gate"), file)
            XCTAssertEqual(doc.entries.last?.author, "note", file)
            XCTAssertEqual(doc.entries.last?.text, "session removed by owner\n", file)
        }
        XCTAssertEqual(TrackerFormat.parse(read("1-epik/3-a/task.md")).status, .open)
        XCTAssertEqual(TrackerFormat.parse(read("1-epik/4-b/task.md")).status, .review)
        XCTAssertEqual([read("1-epik/5-c/task.md"), read("6-d/task.md")], others)

        // Nothing left to release is no change: no file is written again.
        let after = read("1-epik/3-a/task.md")
        _ = try await desk.apply(.releaseHolder(holder: "claude A"))
        XCTAssertEqual(read("1-epik/3-a/task.md"), after)
    }

    /// The owner closes an epic once its tasks are done or wait on review
    /// (2026-11-23, «и то и другое»): the ones on review close with it.
    func testClosingAnEpicClosesItsTasksOnReview() async throws {
        let desk = try await epicDesk()
        write("1-epik/2-a/task.md", held("a", status: "review", session: "claude A"))
        write(
            "1-epik/3-b/task.md",
            "---\ntitle: b\nstatus: done\nclosed: 2026-11-01T10:00:00+05:00\n---\nBody.\n")
        write("1-epik/4-c/task.md", held("c", status: "dropped", session: "claude A"))
        let done = read("1-epik/3-b/task.md")
        let dropped = read("1-epik/4-c/task.md")

        let index = try await desk.apply(.setStatus(number: 1, status: .done))

        // The done and the dropped one went into the archive alone, as
        // they were; the one on review closed with the epic, holder gone.
        XCTAssertTrue(index.items.isEmpty)
        XCTAssertEqual(index.archive?.rows.map(\.number), [1, 2, 3, 4])
        XCTAssertNotNil(index.archive?.row(1)?.closed)
        XCTAssertEqual(index.archive?.row(2)?.status, .done)
        XCTAssertEqual(index.archive?.row(2)?.closed, index.archive?.row(1)?.closed)
        let task = TrackerFormat.parse(archived(index, 2, "task.md"))
        XCTAssertNil(task.session)
        XCTAssertEqual(task.entries.map(\.text), ["closed with epic 1\n"])
        XCTAssertEqual(archived(index, 3, "task.md"), done)
        XCTAssertEqual(archived(index, 4, "task.md"), dropped)
        XCTAssertEqual(index.archive?.row(4)?.status, .dropped)
    }

    /// An epic's lead closes the epic's tasks once the owner has approved
    /// them, in any mode: one task at a time in its feed, or several
    /// together in the epic's. Not before the owner has spoken, not in auto
    /// mode either (the owner's word of 2026-11-30), and dropped never.
    func testALeadClosesItsEpicsTasksOnTheOwnersWord() async throws {
        let desk = try await epicDesk()
        write("1-epik/epic.md", "---\ntitle: Эпик\nmode: auto\nsession: \(agent.holder)\n---\n")
        write("1-epik/2-a/task.md", held("a", status: "working", session: agent.holder))
        write("1-epik/3-b/task.md", held("b", status: "working", session: agent.holder))
        write("1-epik/4-c/task.md", held("c", status: "working", session: agent.holder))
        for number in [2, 3] {
            _ = try await desk.apply(
                .agentStatus(number: number, by: agent, status: .review, slug: nil, expecting: nil))
            let refused = await refusal {
                try await desk.apply(
                    .agentStatus(
                        number: number, by: self.agent, status: .done, slug: nil, expecting: nil))
            }
            XCTAssertEqual(refused, .ownerOnlyStatus(number), "before the owner's word: \(number)")
        }

        // A second after the handing over: the epic's words of its very
        // second accept nothing (the codex review of task 170).
        clock.advance(1)
        _ = try await desk.apply(.ownerSaid(number: 1, holder: agent.holder, text: "Обе принимаю."))
        for number in [2, 3] {
            let refused = await refusal {
                try await desk.apply(
                    .agentStatus(
                        number: number, by: self.agent, status: .done, slug: nil, expecting: nil,
                        quote: "Обе принимаю"))
            }
            XCTAssertEqual(refused, .ownerOnlyStatus(number), "words naming neither: \(number)")
        }
        _ = try await desk.apply(.ownerSaid(number: 1, holder: agent.holder, text: "#2 и #3 годятся, задачи принимаю."))
        let other = TrackerAgent(holder: "codex X", author: "session other")
        for (by, number, status) in [
            (other, 2, TrackerStatus.done), (agent, 2, .dropped), (agent, 4, .done),
        ] {
            let refused = await refusal {
                try await desk.apply(
                    .agentStatus(number: number, by: by, status: status, slug: nil, expecting: nil))
            }
            XCTAssertEqual(refused, .ownerOnlyStatus(number), "\(by.holder) \(number) \(status)")
        }
        // Closed, the tasks go into the archive as they were.
        for number in [2, 3] {
            let index = try await desk.apply(
                .agentStatus(
                    number: number, by: agent, status: .done, slug: nil, expecting: nil))
            XCTAssertNil(index.item(number), "\(number)")
            let doc = TrackerFormat.parse(archived(index, number, "task.md"))
            XCTAssertEqual(doc.status, .done, "\(number)")
            XCTAssertNotNil(doc.closed, "\(number)")
            XCTAssertNil(doc.session, "\(number)")
            XCTAssertEqual(doc.entries.last?.author, "note", "\(number)")
            XCTAssertEqual(
                doc.entries.last?.text, "done by app on the owner's word: #2 и #3 годятся, задачи принимаю.\n", "\(number)")
        }
    }

    /// The lead closing a task of its epic on the owner's word does not
    /// become its holder: one nobody holds closes with none in its row, one
    /// whose holder the lead found gone with that holder (the first review
    /// of task 182, finding 1: both rows named the lead).
    func testALeadClosingATaskItDoesNotHoldIsNotItsHolder() async throws {
        let desk = try await epicDesk()
        let gone = "claude gone"
        write("1-epik/epic.md", "---\ntitle: Эпик\nsession: \(agent.holder)\n---\n")
        write("1-epik/2-a/task.md", "---\ntitle: a\nstatus: working\n---\nBody.\n")
        write("1-epik/3-b/task.md", held("b", status: "working", session: gone))
        await desk.rescan()
        _ = try await desk.apply(
            .agentStatus(number: 2, by: agent, status: .review, slug: nil, expecting: nil))
        _ = try await desk.apply(
            .agentStatus(number: 3, by: agent, status: .review, slug: nil, expecting: TrackerHeld(id: gone)))
        clock.advance(1)
        _ = try await desk.apply(.ownerSaid(number: 1, holder: agent.holder, text: "#2 и #3 годятся, задачи принимаю."))

        _ = try await desk.apply(
            .agentStatus(number: 2, by: agent, status: .done, slug: nil, expecting: nil))
        let index = try await desk.apply(
            .agentStatus(number: 3, by: agent, status: .done, slug: nil, expecting: TrackerHeld(id: gone)))

        XCTAssertNotNil(index.archive?.row(2))
        XCTAssertNil(index.archive?.row(2)?.heldBy)
        XCTAssertEqual(index.archive?.row(3)?.heldBy, gone)
        XCTAssertNil(TrackerFormat.parse(archived(index, 2, "task.md")).heldBy)
    }

    /// A handing over whose time names no moment (February 31, written by
    /// hand) lets no word of the epic's count after it: the owner's words
    /// from before are no approval of it (review of task 163).
    func testAnEpicsWordsCountAfterNoHandingOverOfNoTime() async throws {
        let desk = try await epicDesk()
        write(
            "1-epik/epic.md",
            "---\ntitle: Эпик\nmode: auto\nsession: \(agent.holder)\n---\n\n## 2026-01-01 09:00 · owner\n#2 годится.\n")
        write(
            "1-epik/2-a/task.md",
            "---\ntitle: a\nstatus: review\nsession: \(agent.holder)\n---\nBody.\n\n"
                + "## 2026-02-31 10:00 · note\nready for review by app\n")
        let refused = await refusal {
            try await desk.apply(
                .agentStatus(
                    number: 2, by: self.agent, status: .done, slug: nil, expecting: nil, quote: "#2 годится"))
        }
        XCTAssertEqual(refused, .ownerOnlyStatus(2))
    }

    /// The session holding a loose task closes it once the owner has
    /// spoken after it was handed over for review, so the owner approves
    /// and need not close as well; in auto mode too, never before
    /// (the owner's word of 2026-11-30). Words of the owner's before the
    /// handing over do not count, and dropped stays the owner's.
    func testASessionClosesTheLooseTaskItHoldsOnTheOwnersWord() async throws {
        let desk = try await agentDesk()
        write(
            "1-zadacha/task.md",
            "---\ntitle: z\nstatus: working\nmode: auto\nsession: \(agent.holder)\n---\nBody.\n")
        _ = try await desk.apply(.ownerSaid(number: 1, holder: agent.holder, text: "Начинай."))
        for status in [TrackerStatus.done, .dropped] {
            let refused = await refusal {
                try await desk.apply(
                    .agentStatus(number: 1, by: self.agent, status: status, slug: nil, expecting: nil))
            }
            XCTAssertEqual(refused, .ownerOnlyStatus(1), "working: \(status)")
        }
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .review, slug: nil, expecting: nil))
        var refused = await refusal {
            try await desk.apply(
                .agentStatus(number: 1, by: self.agent, status: .done, slug: nil, expecting: nil))
        }
        XCTAssertEqual(refused, .ownerOnlyStatus(1), "the owner has not spoken since")

        _ = try await desk.apply(.ownerSaid(number: 1, holder: agent.holder, text: "Принято."))
        refused = await refusal {
            try await desk.apply(
                .agentStatus(number: 1, by: self.agent, status: .dropped, slug: nil, expecting: nil))
        }
        XCTAssertEqual(refused, .ownerOnlyStatus(1))
        // «Принято.» is no acceptance by its form, whatever the session
        // quotes (task 170).
        for quote in [nil, "Начинай.", "Принято.", "принимаю"] {
            refused = await refusal {
                try await desk.apply(
                    .agentStatus(number: 1, by: self.agent, status: .done, slug: nil, expecting: nil, quote: quote))
            }
            XCTAssertEqual(refused, .noAccept(1, nil, phrase: "#1 задачу принимаю"), "\(String(describing: quote))")
        }
        _ = try await desk.apply(.ownerSaid(number: 1, holder: agent.holder, text: "Задачу принимаю."))
        let index = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .done, slug: nil, expecting: nil))
        XCTAssertNil(index.item(1))
        let doc = TrackerFormat.parse(archived(index, 1, "task.md"))
        XCTAssertEqual(doc.status, .done)
        XCTAssertNotNil(doc.closed)
        XCTAssertEqual(doc.entries.last?.text, "done by app on the owner's word: Задачу принимаю.\n")
    }

    /// The owner's words count for the task they name; words that name no
    /// task at all count only for the one task of the session's on review,
    /// so «посмотри» to a session with two on review closes neither, and
    /// «#9 принимаю» closes no task but #9 (task 60).
    func testTheOwnersWordsCountForTheTaskTheyNameOrTheOnlyOneOnReview() async throws {
        let desk = try await agentDesk()
        for (number, slug) in [(1, "zadacha"), (2, "b"), (3, "c")] {
            write("\(number)-\(slug)/task.md", held(slug, status: "working", session: agent.holder))
        }
        for number in [1, 2] {
            _ = try await desk.apply(.agentStatus(number: number, by: agent, status: .review, slug: nil, expecting: nil))
        }
        func done(_ number: Int, _ quote: String? = nil) async -> TrackerRefusal? {
            await refusal {
                try await desk.apply(
                    .agentStatus(number: number, by: self.agent, status: .done, slug: nil, expecting: nil, quote: quote))
            }
        }
        // Two on review: words naming neither close neither.
        _ = try await desk.apply(.ownerSaid(number: 1, holder: agent.holder, text: "Посмотрел, принимаю."))
        var refused = await done(1, "принимаю")
        XCTAssertEqual(refused, .ownerOnlyStatus(1))
        // Words naming the other are no word on this one.
        _ = try await desk.apply(.ownerSaid(number: 1, holder: agent.holder, text: "#2 принимаю."))
        refused = await done(1, "#2 принимаю")
        XCTAssertEqual(refused, .ownerOnlyStatus(1))
        // Its number makes them its own; they accept by their form only.
        _ = try await desk.apply(.ownerSaid(number: 1, holder: agent.holder, text: "#1 тоже, как в #9."))
        refused = await done(1, "Посмотрел, принимаю")
        XCTAssertEqual(refused, .noAccept(1, nil, phrase: "#1 задачу принимаю"))
        _ = try await desk.apply(.ownerSaid(number: 1, holder: agent.holder, text: "#1 тоже, задачу принимаю"))
        var index = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .done, slug: nil, expecting: nil))
        XCTAssertNil(index.item(1))
        XCTAssertEqual(
            TrackerFormat.parse(archived(index, 1, "task.md")).entries.last?.text,
            "done by app on the owner's word: #1 тоже, задачу принимаю\n")

        // The one left on review: words naming any other task, its own or
        // not, do not count; nor does a reply's quote of the session's words.
        _ = try await desk.apply(.ownerSaid(number: 2, holder: agent.holder, text: "#3 ещё рано."))
        refused = await done(2, "#3 ещё рано")
        XCTAssertEqual(refused, .ownerOnlyStatus(2), "words naming another task of its own")
        _ = try await desk.apply(.ownerSaid(number: 2, holder: agent.holder, text: "#9 годится."))
        refused = await done(2, "годится")
        XCTAssertEqual(refused, .ownerOnlyStatus(2), "words naming a task of someone else's")
        _ = try await desk.apply(.comment(
            number: 2, text: "> 2026-12-02 10:00 · app\n> Жду «#2 принимаю».\n\nСначала исправь ошибку.",
            images: []))
        refused = await done(2, "#2 принимаю")
        XCTAssertEqual(refused, .noAccept(2, nil, phrase: "#2 задачу принимаю"), "the session's words quoted in a reply")
        _ = try await desk.apply(.ownerSaid(number: 2, holder: agent.holder, text: "Задачу принимаю"))
        index = try await desk.apply(
            .agentStatus(number: 2, by: agent, status: .done, slug: nil, expecting: nil))
        XCTAssertNil(index.item(2))
        XCTAssertEqual(
            TrackerFormat.parse(archived(index, 2, "task.md")).entries.last?.text,
            "done by app on the owner's word: Задачу принимаю\n")
    }

    /// The desk reads the owner's words in the user's language of the
    /// moment, asked anew at each call, and English; the quote a session
    /// still sends decides nothing: the owner's last entry does (task 170).
    func testTheOwnersAcceptanceIsReadInTheLanguageOfTheMoment() async throws {
        final class Language: @unchecked Sendable {
            var now: AppLanguage.Resolved = .ru
        }
        let language = Language()
        let clock = self.clock
        let desk = try await TrackerCreatedCopy.desk(in: project, now: start, zone: zone) {
            TrackerDesk(project: self.project, clock: { clock.now }, zone: self.zone, language: { language.now })
        }
        try await addTask(desk, "Задача", body: "Запрос.")
        write("1-zadacha/task.md", held("zadacha", status: "working", session: agent.holder))
        _ = try await desk.apply(.agentStatus(number: 1, by: agent, status: .review, slug: nil, expecting: nil))
        func done(quote: String? = nil) async throws -> TrackerIndex {
            try await desk.apply(
                .agentStatus(number: 1, by: agent, status: .done, slug: nil, expecting: nil, quote: quote))
        }

        _ = try await desk.apply(.ownerSaid(number: 1, holder: agent.holder, text: "Годится."))
        var refused = await refusal { try await done(quote: "Принимаю") }
        XCTAssertEqual(refused, .noAccept(1, nil, phrase: "#1 задачу принимаю"), "a quote the entry does not hold")

        _ = try await desk.apply(.ownerSaid(number: 1, holder: agent.holder, text: "Задачу принимаю."))
        language.now = .en
        refused = await refusal { try await done() }
        XCTAssertEqual(refused, .noAccept(1, nil, phrase: "#1 accept task"), "Russian words with English chosen")

        language.now = .ru
        let index = try await done(quote: "Годится")
        XCTAssertNil(index.item(1))
        XCTAssertEqual(
            TrackerFormat.parse(archived(index, 1, "task.md")).entries.last?.text,
            "done by app on the owner's word: Задачу принимаю.\n")
    }

    /// Words naming no task count only for the task they were said to when
    /// written (`addressed`): words to a session with two on review approve
    /// neither, even once one is closed; so do the words of a feed from
    /// before it kept whom they were said to, and words whose number the
    /// owner took out. A comment on a task is said to it. A deleted entry
    /// takes its place along (task 63).
    func testTheOwnersWordsCountForTheTaskTheyWereSaidTo() async throws {
        let desk = try await agentDesk()
        for (number, slug) in [(1, "zadacha"), (2, "b")] {
            write("\(number)-\(slug)/task.md", held(slug, status: "working", session: agent.holder))
        }
        for number in [1, 2] {
            _ = try await desk.apply(.agentStatus(number: number, by: agent, status: .review, slug: nil, expecting: nil))
        }
        func done(_ number: Int, _ quote: String) async throws -> TrackerIndex {
            try await desk.apply(
                .agentStatus(number: number, by: agent, status: .done, slug: nil, expecting: nil, quote: quote))
        }
        func refused(_ number: Int, _ quote: String) async -> TrackerRefusal? {
            await self.refusal { try await done(number, quote) }
        }
        let path = "1-zadacha/task.md"
        func feed() -> TrackerDocument { TrackerFormat.parse(read(path)) }

        // Words to both are said to neither; words naming a task are said
        // to nobody, their number says it.
        _ = try await desk.apply(.comment(number: 1, text: "про #2 позже", images: []))
        for number in [1, 2] {
            _ = try await desk.apply(.ownerSaid(number: number, holder: agent.holder, text: "Принимаю."))
        }
        let said = feed()
        XCTAssertEqual(said.addressed, [said.entries.count - 1: 0])
        var answer = await refused(2, "Принимаю")
        XCTAssertEqual(answer, .ownerOnlyStatus(2), "words said to neither of two on review")

        // The owner's comment in the task's own feed is said to it.
        _ = try await desk.apply(.comment(number: 2, text: "👍, задачу принимаю", images: []))
        let index = try await done(2, "👍")
        XCTAssertNil(index.item(2))
        XCTAssertEqual(
            TrackerFormat.parse(archived(index, 2, "task.md")).entries.last?.text,
            "done by app on the owner's word: 👍, задачу принимаю\n")

        // One left on review, the words said to neither still approve
        // nothing, also once an entry before them is deleted.
        let comment = try XCTUnwrap(said.entries.lastIndex { $0.text.hasPrefix("про #2") })
        _ = try await desk.apply(.deleteEntry(
            number: 1, entry: comment, at: said.entries[comment].at, author: "owner"))
        let moved = feed()
        XCTAssertEqual(moved.entries.last?.text, "Принимаю.\n")
        XCTAssertEqual(moved.addressed, [moved.entries.count - 1: 0])
        answer = await refused(1, "Принимаю")
        XCTAssertEqual(answer, .ownerOnlyStatus(1), "words said with two on review")

        // Deleted, the words take their place along: the entry written in
        // it next is said to whom it is said to.
        let words = moved.entries.count - 1
        _ = try await desk.apply(.deleteEntry(
            number: 1, entry: words, at: moved.entries[words].at, author: "owner"))
        XCTAssertEqual(feed().addressed, [:])

        // Words from before the feed kept whom they were said to.
        write(path, read(path) + "\n## 2026-11-19 15:41 · owner\nГодится.\n")
        XCTAssertEqual(feed().entries.last?.text, "Годится.\n")
        answer = await refused(1, "Годится")
        XCTAssertEqual(answer, .ownerOnlyStatus(1), "words from before the feed kept their addressee")

        // Words whose number the owner took out are said to none.
        _ = try await desk.apply(.ownerSaid(number: 1, holder: agent.holder, text: "#1 хорошо"))
        let named = feed().entries.count - 1
        XCTAssertNil(feed().addressed[named])
        _ = try await desk.apply(.editEntry(
            number: 1, entry: named, at: feed().entries[named].at, author: "owner", text: "хорошо",
            keep: [], images: []))
        answer = await refused(1, "хорошо")
        XCTAssertEqual(answer, .ownerOnlyStatus(1), "words whose number went")

        // Words said to the task close it, and every addressee is kept.
        _ = try await desk.apply(.ownerSaid(number: 1, holder: agent.holder, text: "Посмотрю.", addressee: 0))
        _ = try await desk.apply(.ownerSaid(number: 1, holder: agent.holder, text: "Теперь эту, задачу принимаю.", addressee: 1))
        let last = feed()
        XCTAssertEqual(last.addressed, [last.entries.count - 2: 0, last.entries.count - 1: 1])
        let closed = try await done(1, "теперь эту")
        XCTAssertNil(closed.item(1))
    }

    /// A comment on an epic is said to the one task of it on review, to
    /// none when there are more, and a quote pasted into it names no task.
    /// A task moved into the epic later, or handed over after the words,
    /// is no task they were said to. Words naming a task another session
    /// holds count for that session, while they stand (task 63).
    func testTheOwnersWordsInAnEpicCountForTheTaskTheyWereSaidTo() async throws {
        let desk = try await epicDesk()
        let other = TrackerAgent(holder: "codex B", author: "session other")
        write("1-epik/epic.md", "---\ntitle: Эпик\nsession: \(agent.holder)\n---\n")
        write("1-epik/2-a/task.md", held("a", status: "working", session: other.holder))
        write("1-epik/3-b/task.md", held("b", status: "working", session: agent.holder))
        write("4-c/task.md", held("c", status: "working", session: agent.holder))
        func done(_ number: Int, by: TrackerAgent? = nil, _ quote: String) async throws -> TrackerIndex {
            try await desk.apply(
                .agentStatus(number: number, by: by ?? agent, status: .done, slug: nil, expecting: nil, quote: quote))
        }
        func refused(_ number: Int, by: TrackerAgent? = nil, _ quote: String) async -> TrackerRefusal? {
            await self.refusal { try await done(number, by: by, quote) }
        }
        func epic() -> TrackerDocument { TrackerFormat.parse(read("1-epik/epic.md")) }
        func comment(_ text: String) async throws {
            _ = try await desk.apply(.comment(number: 1, text: text, images: []))
        }

        // Words before the handing over are no word on it.
        try await comment("#3 годится")
        clock.advance(60)
        for (number, by) in [(2, other), (3, agent), (4, agent)] {
            _ = try await desk.apply(.agentStatus(number: number, by: by, status: .review, slug: nil, expecting: nil))
        }
        var answer = await refused(3, "#3 годится")
        XCTAssertEqual(answer, .ownerOnlyStatus(3), "words before the handing over")

        // A comment naming a task another session holds counts for it, and
        // deleted, no longer does.
        // A second after the handing over: the epic's words of its very
        // second accept nothing (the codex review of task 170).
        clock.advance(1)
        try await comment("#2 задачу принимаю")
        answer = await refused(2, "#2 принимаю")
        XCTAssertEqual(answer, .taken(2))
        let named = epic().entries.count - 1
        XCTAssertNil(epic().addressed[named])
        _ = try await desk.apply(.deleteEntry(
            number: 1, entry: named, at: epic().entries[named].at, author: "owner"))
        answer = await refused(2, by: other, "#2 принимаю")
        XCTAssertEqual(answer, .ownerOnlyStatus(2), "a deleted word")
        try await comment("#2 задачу принимаю.")
        let closed = try await done(2, by: other, "#2 принимаю")
        XCTAssertNil(closed.item(2))

        // One of the epic on review: a comment naming none is said to it.
        try await comment("Годится, задачу принимаю.")
        XCTAssertEqual(epic().addressed[epic().entries.count - 1], 3)

        // A task moved into the epic after the words is not the one they
        // were said to.
        _ = try await desk.apply(.place(number: 4, epic: 1, after: nil))
        answer = await refused(4, "Годится")
        XCTAssertEqual(answer, .ownerOnlyStatus(4), "a task moved in after the words")

        // Two on review: a comment naming none, a pasted quote's number
        // aside, is said to neither.
        try await comment("> 2026-11-19 15:40:00 +05:00 · session app\n> Готова #3?\n\nПринимаю.")
        XCTAssertEqual(epic().addressed[epic().entries.count - 1], 0)
        // So is the request's, which the window quotes under `> request`.
        try await comment("> request\n> Сделай #3.\n\nПринимаю.")
        XCTAssertEqual(epic().addressed[epic().entries.count - 1], 0)
        answer = await refused(4, "Принимаю")
        XCTAssertEqual(answer, .ownerOnlyStatus(4), "a pasted quote names no task of the owner's")

        let three = try await done(3, "Годится")
        XCTAssertNil(three.item(3))
    }

    /// An entry with a quote the owner put into it (task 646) is edited
    /// whole, the quote a part of what the window sends: it stands once
    /// after, with a reply's own quote above it too.
    func testAnEditKeepsTheOwnersQuoteOnce() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Цитата")
        let file = "1-tsitata/task.md"
        let words = "> Готово?\n\nНет."
        func edit(_ place: Int, _ text: String) async throws -> String {
            let entry = TrackerFormat.parse(read(file)).entries[place]
            _ = try await desk.apply(
                .editEntry(
                    number: 1, entry: place, at: entry.at, author: entry.author, text: text, keep: [], images: []))
            return TrackerFormat.parse(read(file)).entries[place].text
        }
        _ = try await desk.apply(.comment(number: 1, text: words, images: []))
        let edited = try await edit(1, words + " Ещё нет.")
        XCTAssertEqual(edited, "> Готово?\n\nНет. Ещё нет.\n")
        let asked = TrackerFormat.parse(read(file)).entries[1]
        _ = try await desk.apply(
            .reply(number: 1, text: words, images: [], entry: 1, at: asked.at, author: asked.author))
        let reply = try await edit(2, "> Готово?\n\nДа.")
        // The reply's quote names the entry by its own words.
        XCTAssertEqual(reply, "> \(asked.at) · owner\n> Нет. Ещё нет.\n\n> Готово?\n\nДа.\n")
    }

    /// The note of closing shows the owner's whole entry the quote stands
    /// in, on one line, at most 300 characters of it with the quote's end.
    func testTheNoteOfClosingKeepsTheOwnersWordsOnOneLine() {
        let many = String(repeating: "да ", count: 200)
        let said = ["Принимаю.\n\nСпасибо!", "#48 пока не принимаю", many, "👍", "начало " + many]
        XCTAssertEqual(TrackerDesk.quoted("«👍»", in: said), "👍")
        XCTAssertEqual(TrackerDesk.quoted("принимаю. спасибо", in: said), "Принимаю. Спасибо!")
        XCTAssertEqual(TrackerDesk.quoted("„Принимаю.\n  Спасибо!“", in: said), "Принимаю. Спасибо!")
        XCTAssertEqual(TrackerDesk.quoted("не принимаю", in: said), "#48 пока не принимаю")
        XCTAssertNil(TrackerDesk.quoted("!", in: said))
        XCTAssertNil(TrackerDesk.quoted("нет", in: said))
        // A message quoted whole is that message, not an earlier one holding
        // it (the codex review of task 65, finding 4).
        XCTAssertEqual(TrackerDesk.quoted("«принимаю»", in: ["Пока не принимаю", "Принимаю"]), "Принимаю")
        let head = TrackerDesk.quoted("начало да", in: said)
        XCTAssertEqual(head?.count, 300)
        XCTAssertEqual(head.map { String($0.prefix(10)) }, "начало да ")
        XCTAssertEqual(head?.last, "…")
        let middle = TrackerDesk.quoted(String(repeating: "да ", count: 150), in: said)
        XCTAssertEqual(middle?.count, 300)
        XCTAssertEqual(middle?.first, "…")
        XCTAssertEqual(middle?.last, "…")
        let kept = middle.map { String($0.dropFirst().dropLast()) } ?? ""
        XCTAssertEqual(kept.count, 298)
        XCTAssertTrue(String(repeating: "да ", count: 150).dropLast().hasSuffix(kept), kept)
    }

    /// A number in a link's words, an autolink or a fenced block names no
    /// task, as the window links none there.
    func testANumberInALinkOrAFenceNamesNoTask() {
        let words = "Принимаю [тикет #48](https://example.org/48), <https://x/#5>, `#6`\n~~~\n#7\n~~~\n#9 и [Image #1]"
        XCTAssertEqual(TrackerDesk.namedTasks(in: words), [9])
    }

    func testRekeyMovesEveryHeldItem() async throws {
        let desk = try await epicDesk()
        write("1-epik/epic.md", "---\ntitle: Эпик\nsession: claude A\n---\n")
        write("1-epik/2-a/task.md", held("a", status: "working", session: "claude A"))
        write("1-epik/3-b/task.md", held("b", status: "working", session: "claude B"))

        _ = try await desk.apply(.rekeyHolder(from: "claude A", to: "claude C"))

        let epic = TrackerFormat.parse(read("1-epik/epic.md"))
        let first = TrackerFormat.parse(read("1-epik/2-a/task.md"))
        let second = TrackerFormat.parse(read("1-epik/3-b/task.md"))
        XCTAssertEqual(epic.session, "claude C")
        XCTAssertEqual(first.session, "claude C")
        XCTAssertEqual(second.session, "claude B")
        XCTAssertTrue(epic.entries.isEmpty)
        XCTAssertTrue(first.entries.isEmpty)
    }

    /// The process a session ran in before, and one that `/resume`d its
    /// conversation.
    private let leftIn = ProcessIdentity(pid: 10, startTime: 1, uid: 501)
    private let resumedIn = ProcessIdentity(pid: 20, startTime: 2, uid: 501)

    private func agent(in process: ProcessIdentity, as holder: String? = nil) -> TrackerAgent {
        TrackerAgent(holder: holder ?? agent.holder, author: agent.author, process: process)
    }

    /// A desk with a task whose processes run as [running] says, which the
    /// case changes on the way.
    private func processDesk(_ running: Running) async throws -> TrackerDesk {
        let clock = self.clock
        let desk = TrackerDesk(
            project: project, clock: { clock.now }, zone: zone, isRunning: { running.has($0) })
        _ = try await desk.apply(.create)
        try await addTask(desk, "Задача", body: "Запрос.")
        try await addTask(desk, "Вторая")
        return desk
    }

    /// The processes a case lets run.
    private final class Running: @unchecked Sendable {
        private let lock = NSLock()
        private var processes: Set<ProcessIdentity>
        init(_ processes: ProcessIdentity...) { self.processes = Set(processes) }
        func has(_ process: ProcessIdentity) -> Bool { lock.withLock { processes.contains(process) } }
        func set(_ processes: ProcessIdentity...) { lock.withLock { self.processes = Set(processes) } }
    }

    /// A tracker names a move when a holder there is written with the
    /// move's process under an id the process left before: `/clear` readies
    /// it, and the holder goes along. It was named by the id alone, and a
    /// tracker the helper had not opened kept the holder under the id it
    /// left (the review of the merge of task 179, finding 3).
    func testATrackerNamesAMoveByTheHoldersProcess() async throws {
        let desk = try await processDesk(Running(leftIn, resumedIn))
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent(in: leftIn), status: .working, slug: nil, expecting: nil))

        let move = TrackerRekey(from: "claude C", to: "claude D", process: leftIn)
        XCTAssertTrue(TrackerDesk.names(move, project: project))
        let other = TrackerRekey(from: "claude C", to: "claude D", process: resumedIn)
        XCTAssertFalse(TrackerDesk.names(other, project: project))
        XCTAssertFalse(TrackerDesk.names(TrackerRekey(from: "claude C", to: "claude D"), project: project))
    }

    /// The desk writes the holder's process beside its id, and `/clear` in
    /// that process renames the holder. A call under the id before, late
    /// after it, is the holder's still, and leaves the id the process goes
    /// by now (task 179).
    func testAProcessHoldsUnderEitherIdOfItsClear() async throws {
        let desk = try await processDesk(Running(leftIn, resumedIn))
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent(in: leftIn), status: .working, slug: nil, expecting: nil))
        XCTAssertEqual(TrackerFormat.parse(read("1-zadacha/task.md")).sessionProcess, leftIn)

        _ = try await desk.apply(.rekeyHolder(from: agent.holder, to: "claude C", process: leftIn))
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent(in: leftIn), status: .working, slug: nil, expecting: nil))

        let doc = TrackerFormat.parse(read("1-zadacha/task.md"))
        XCTAssertEqual(doc.held, TrackerHeld(id: "claude C", process: leftIn))
        let held = try await desk.held(of: 1)
        XCTAssertEqual(held, doc.held)
    }

    /// A take of a task nobody holds under an id its process left with
    /// `/clear`, late after the cycle's rename, stands under the id the
    /// process goes by now; the conversation `/resume`d under that id in
    /// another process keeps the id (task 179).
    func testATakeUnderAnIdTheProcessLeftStandsUnderItsNewId() async throws {
        let desk = try await processDesk(Running(leftIn, resumedIn))
        _ = try await desk.apply(.rekeyHolder(from: agent.holder, to: "claude C", process: leftIn))

        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent(in: leftIn), status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(
            .agentStatus(number: 2, by: agent(in: resumedIn), status: .working, slug: nil, expecting: nil))

        XCTAssertEqual(
            TrackerFormat.parse(read("1-zadacha/task.md")).held, TrackerHeld(id: "claude C", process: leftIn))
        XCTAssertEqual(
            TrackerFormat.parse(read("2-vtoraya/task.md")).held, TrackerHeld(id: agent.holder, process: resumedIn))
    }

    /// A call of the holder's process under the id it went on as, before
    /// the cycle renamed its task, is the holder's own: its old id does
    /// not join `held_before` as a holder let go of (tasks 179 and 182).
    /// One taken from another process gone does.
    func testATakeByTheHoldersOwnProcessLeavesNoHolderBefore() async throws {
        let running = Running(leftIn, resumedIn)
        let desk = try await processDesk(running)
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent(in: leftIn), status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(
            .agentStatus(number: 2, by: agent(in: resumedIn, as: "claude B"), status: .working, slug: nil,
                         expecting: nil))

        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent(in: leftIn, as: "claude C"), status: .working, slug: nil,
                         expecting: nil))
        running.set(leftIn)
        _ = try await desk.apply(
            .agentStatus(number: 2, by: agent(in: leftIn, as: "claude C"), status: .working, slug: nil,
                         expecting: TrackerHeld(id: "claude B", process: resumedIn)))

        XCTAssertEqual(TrackerFormat.parse(read("1-zadacha/task.md")).heldBefore, [])
        XCTAssertEqual(TrackerFormat.parse(read("2-vtoraya/task.md")).heldBefore, ["claude B"])
    }

    /// A ring of moves in one cycle: the process of A goes on as B and the
    /// process of B as A. Each holder goes with its process, and who held
    /// an item before is renamed once, so the two swap instead of both
    /// ending under one id (task 179, the fourth review).
    func testARingOfMovesSwapsWhoHeldBefore() async throws {
        let desk = try await processDesk(Running(leftIn, resumedIn))
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent(in: leftIn, as: "claude A"), status: .working, slug: nil,
                         expecting: nil))
        _ = try await desk.apply(.agentStatus(number: 1, by: agent(in: leftIn, as: "claude A"), status: .open,
                                              slug: nil, expecting: nil))
        _ = try await desk.apply(
            .agentStatus(number: 2, by: agent(in: resumedIn, as: "claude B"), status: .working, slug: nil,
                         expecting: nil))
        _ = try await desk.apply(.agentStatus(number: 2, by: agent(in: resumedIn, as: "claude B"), status: .open,
                                              slug: nil, expecting: nil))
        XCTAssertEqual(TrackerFormat.parse(read("1-zadacha/task.md")).heldBefore, ["claude A"])

        _ = try await desk.apply(
            .rekeyHolders([
                TrackerRekey(from: "claude A", to: "claude B", process: leftIn),
                TrackerRekey(from: "claude B", to: "claude A", process: resumedIn),
            ]))

        XCTAssertEqual(TrackerFormat.parse(read("1-zadacha/task.md")).heldBefore, ["claude B"])
        XCTAssertEqual(TrackerFormat.parse(read("2-vtoraya/task.md")).heldBefore, ["claude A"])
    }

    /// Who held an item before names no process. While another running
    /// process carries the id, or two processes leave the id in one cycle,
    /// nothing says whose it is, and it stays under the id (the fifth
    /// review of task 179).
    func testWhoHeldBeforeStaysUnderAnIdAnotherProcessCarries() async throws {
        let desk = try await processDesk(Running(leftIn, resumedIn))
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent(in: leftIn, as: "claude A"), status: .working, slug: nil,
                         expecting: nil))
        _ = try await desk.apply(.agentStatus(number: 1, by: agent(in: leftIn, as: "claude A"), status: .open,
                                              slug: nil, expecting: nil))

        _ = try await desk.apply(
            .rekeyHolders([TrackerRekey(from: "claude A", to: "claude C", process: leftIn, bare: false)]))
        let shared = TrackerFormat.parse(read("1-zadacha/task.md")).heldBefore
        _ = try await desk.apply(
            .rekeyHolders([
                TrackerRekey(from: "claude A", to: "claude C", process: leftIn),
                TrackerRekey(from: "claude A", to: "claude D", process: resumedIn),
            ]))
        let both = TrackerFormat.parse(read("1-zadacha/task.md")).heldBefore

        XCTAssertEqual(shared, ["claude A"])
        XCTAssertEqual(both, ["claude A"])
    }

    /// The owner deletes the row of one process: what another running
    /// process holds under the same id stays its own (task 179).
    func testDeletingARowKeepsWhatAnotherProcessUnderItsIdHolds() async throws {
        let desk = try await processDesk(Running(leftIn, resumedIn))
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent(in: leftIn), status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(
            .agentStatus(number: 2, by: agent(in: resumedIn), status: .working, slug: nil, expecting: nil))

        _ = try await desk.apply(.releaseHolder(holder: agent.holder, process: resumedIn))

        XCTAssertEqual(
            TrackerFormat.parse(read("1-zadacha/task.md")).held, TrackerHeld(id: agent.holder, process: leftIn))
        XCTAssertNil(TrackerFormat.parse(read("2-vtoraya/task.md")).held)
    }

    /// The holder's process closes its task late under the id before its
    /// `/clear`: the task remembers it by the id the desk has, the one the
    /// process goes by now (task 179, the fourth review).
    func testALateDoneOfTheHoldersProcessRemembersItsCurrentId() async throws {
        let desk = try await processDesk(Running(leftIn, resumedIn))
        // A task of no workflow: no stage stands between review and done.
        write(
            "1-zadacha/task.md",
            "---\ntitle: Задача\nstatus: working\nsession: \(agent.holder)\n"
                + "session_process: \(leftIn.written)\n---\nBody.\n")
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent(in: leftIn), status: .review, slug: nil, expecting: nil))
        _ = try await desk.apply(.rekeyHolder(from: agent.holder, to: "claude C", process: leftIn))
        _ = try await desk.apply(.ownerSaid(number: 1, holder: "claude C", text: "задачу принимаю"))

        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent(in: leftIn), status: .done, slug: nil, expecting: nil))

        let archived = await desk.index().archive?.row(1)
        XCTAssertEqual(archived?.heldBy, "claude C")
    }

    /// The lead of an epic closes a task of it nobody holds late under the
    /// id its process left with `/clear`: the task names no holder, neither
    /// the old id nor the new one. The lead closing a task nobody holds does
    /// not become its holder (the first review of task 182, finding 1); the
    /// fifth review of task 179 named the lead by its new id before that.
    func testALateDoneOfTheLeadOnATaskNobodyHoldsNamesNobody() async throws {
        let desk = try await processDesk(Running(leftIn, resumedIn))
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        let opened = await desk.index()
        let epic = try XCTUnwrap(opened.items.first { $0.isEpic }?.number)
        _ = try await desk.apply(.place(number: 1, epic: epic, after: nil))
        _ = try await desk.apply(
            .agentStatus(number: epic, by: agent(in: leftIn), status: .working, slug: nil, expecting: nil))
        let placed = await desk.index()
        let file = try XCTUnwrap(placed.item(1)?.folder) + "/task.md"
        write(file, read(file).replacingOccurrences(of: "workflow: 1\n", with: ""))
        await desk.rescan()
        // Its holder hands the task over and is gone: nobody holds it.
        let holder = agent(in: resumedIn, as: "claude B")
        _ = try await desk.apply(.agentStatus(number: 1, by: holder, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(.agentStatus(number: 1, by: holder, status: .review, slug: nil, expecting: nil))
        write(
            file,
            read(file).replacingOccurrences(of: "session: claude B\n", with: "")
                .replacingOccurrences(of: "session_process: \(resumedIn.written)\n", with: ""))
        await desk.rescan()
        let unheld = await desk.index()
        XCTAssertNil(unheld.item(1)?.session)
        _ = try await desk.apply(.rekeyHolder(from: agent.holder, to: "claude C", process: leftIn))
        _ = try await desk.apply(.comment(number: 1, text: "задачу принимаю", images: []))

        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent(in: leftIn), status: .done, slug: nil, expecting: nil))

        let archived = await desk.index().archive?.row(1)
        XCTAssertNotNil(archived)
        XCTAssertNil(archived?.heldBy)
    }

    /// A holder with no process, written by an older build, stays under
    /// its id when another running process carries that id: the process
    /// leaving the id does not take it along (task 179).
    func testABareHolderStaysWhenAnotherProcessCarriesItsId() async throws {
        let desk = try await processDesk(Running(leftIn, resumedIn))
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .working, slug: nil, expecting: nil))
        XCTAssertNil(TrackerFormat.parse(read("1-zadacha/task.md")).sessionProcess)

        _ = try await desk.apply(.rekeyHolder(from: agent.holder, to: "claude C", process: leftIn, bare: false))

        XCTAssertEqual(TrackerFormat.parse(read("1-zadacha/task.md")).session, agent.holder)
    }

    /// The owner's words typed into the console of a conversation
    /// `/resume`d in another process under the holder's id are not the
    /// holder's: they go into none of its feeds and accept nothing
    /// (task 179, the fourth review).
    func testTheOwnersWordsToAnotherProcessUnderTheIdAreNotTheHolders() async throws {
        let desk = try await processDesk(Running(leftIn, resumedIn))
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent(in: leftIn), status: .working, slug: nil, expecting: nil))
        let before = TrackerFormat.parse(read("1-zadacha/task.md")).entries.count

        _ = try await desk.apply(.ownerSaid(number: 1, holder: agent.holder, text: "принимаю", process: resumedIn))
        XCTAssertEqual(TrackerFormat.parse(read("1-zadacha/task.md")).entries.count, before)

        _ = try await desk.apply(.ownerSaid(number: 1, holder: agent.holder, text: "принимаю", process: leftIn))
        XCTAssertEqual(TrackerFormat.parse(read("1-zadacha/task.md")).entries.last?.text, "принимаю\n")
    }

    /// The conversation `/resume`d in another process while the holder's
    /// runs is not the holder: what it calls under the same id is `taken`.
    func testAConversationResumedBesideItsRunningProcessIsNotTheHolder() async throws {
        let desk = try await processDesk(Running(leftIn, resumedIn))
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent(in: leftIn), status: .working, slug: nil, expecting: nil))
        let before = read("1-zadacha/task.md")

        let refused = await refusal {
            try await desk.apply(
                .agentStatus(
                    number: 1, by: self.agent(in: self.resumedIn), status: .review, slug: nil, expecting: nil))
        }

        XCTAssertEqual(refused, .taken(1))
        XCTAssertEqual(read("1-zadacha/task.md"), before)
    }

    /// The holder's process is gone: the conversation opened again under
    /// its id takes up what it held, and the desk writes the new process.
    /// Another id does not, unless it found the holder gone (`expecting`).
    func testAConversationOpenedAgainAfterItsProcessTakesItUp() async throws {
        let running = Running(leftIn, resumedIn)
        let desk = try await processDesk(running)
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent(in: leftIn), status: .working, slug: nil, expecting: nil))
        running.set(resumedIn)

        let refused = await refusal {
            try await desk.apply(
                .agentStatus(
                    number: 1, by: self.agent(in: self.resumedIn, as: "claude other"), status: .working,
                    slug: nil, expecting: nil))
        }
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent(in: resumedIn), status: .working, slug: nil, expecting: nil))

        XCTAssertEqual(refused, .taken(1))
        XCTAssertEqual(
            TrackerFormat.parse(read("1-zadacha/task.md")).held,
            TrackerHeld(id: agent.holder, process: resumedIn))
    }

    /// The caller expects the holder it read, process and all: one that
    /// came between — the conversation opened again in another process — is
    /// `taken`, though it goes by the id read.
    func testTheHolderExpectedIsTheProcessReadToo() async throws {
        let running = Running(leftIn, resumedIn)
        let desk = try await processDesk(running)
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent(in: leftIn), status: .working, slug: nil, expecting: nil))
        running.set(resumedIn)
        let read = try await desk.held(of: 1)
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent(in: resumedIn), status: .working, slug: nil, expecting: nil))
        let before = self.read("1-zadacha/task.md")
        let other = TrackerAgent(
            holder: "claude other", author: "session other",
            process: ProcessIdentity(pid: 30, startTime: 3, uid: 501))

        let refused = await refusal {
            try await desk.apply(
                .agentStatus(number: 1, by: other, status: .working, slug: nil, expecting: read))
        }

        XCTAssertEqual(refused, .taken(1))
        XCTAssertEqual(self.read("1-zadacha/task.md"), before)
    }

    /// `/clear` renames what its process holds and what it heard, and
    /// nothing of another process under the same id — the conversation
    /// `/resume`d there. A holder written with no process goes by the id,
    /// and takes the process.
    func testRekeyRenamesWhatTheProcessHolds() async throws {
        let desk = try await processDesk(Running(leftIn, resumedIn))
        try await addTask(desk, "Третья")
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent(in: leftIn), status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(
            .agentStatus(number: 2, by: agent(in: resumedIn), status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(
            .agentStatus(number: 3, by: agent, status: .working, slug: nil, expecting: nil))

        _ = try await desk.apply(.rekeyHolder(from: agent.holder, to: "claude C", process: leftIn))

        func held(_ path: String) -> TrackerHeld? { TrackerFormat.parse(read(path)).held }
        XCTAssertEqual(held("1-zadacha/task.md"), TrackerHeld(id: "claude C", process: leftIn))
        XCTAssertEqual(held("2-vtoraya/task.md"), TrackerHeld(id: agent.holder, process: resumedIn))
        XCTAssertEqual(held("3-tretya/task.md"), TrackerHeld(id: "claude C", process: leftIn))
    }

    /// `describe_tracker` marks a session's own work by its process: what
    /// the conversation `/resume`d under the same id took is its, and not
    /// the session's that left the id with `/clear` (task 179).
    func testTheOwnWorkOfASessionIsMarkedByItsProcess() async throws {
        let desk = try await processDesk(Running(leftIn, resumedIn))
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent(in: leftIn), status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(.rekeyHolder(from: agent.holder, to: "claude C", process: leftIn))
        _ = try await desk.apply(
            .agentStatus(number: 2, by: agent(in: resumedIn), status: .working, slug: nil, expecting: nil))

        let theirs = await desk.listing(for: agent.holder, process: resumedIn).mine
        let ours = await desk.listing(for: "claude C", process: leftIn).mine
        let late = await desk.listing(for: agent.holder, process: leftIn).mine

        XCTAssertEqual(theirs, [2])
        XCTAssertEqual(ours, [1])
        XCTAssertEqual(late, [1])
    }

    func testAnAgentsTaskStartsWithItsNote() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Первая")

        let index = try await desk.apply(
            .agentAddTask(epic: nil, title: "Refund flow", body: "Text.", slug: "refunds", by: agent))

        XCTAssertEqual(index.items.map(\.number).max(), 2)
        XCTAssertEqual(index.item(2)?.folder, "2-refunds")
        let doc = TrackerFormat.parse(read("2-refunds/task.md"))
        XCTAssertEqual(doc.title, "Refund flow")
        XCTAssertEqual(doc.entries.count, 1)
        XCTAssertEqual(doc.entries[0].author, "note")
        XCTAssertEqual(doc.entries[0].text, "added by app\n")
        XCTAssertEqual(names(""), [".last-number", "1-pervaya", "2-refunds", "archive.jsonl", "notes.md"])
    }

    func testPutFileCopiesAndListsIt() async throws {
        let desk = try await agentDesk()
        let source = project + "/design.md"
        try "one".write(toFile: source, atomically: false, encoding: .utf8)

        _ = try await desk.apply(
            .putFile(number: 1, by: agent, name: "design.md", source: .copy(path: source)))
        XCTAssertEqual(read("1-zadacha/design.md"), "one")
        XCTAssertEqual(TrackerFormat.parse(read("1-zadacha/task.md")).agentFiles, ["design.md"])
        // The feed says every file put, by the name it got.
        let first = TrackerFormat.parse(read("1-zadacha/task.md"))
        XCTAssertEqual(first.entries.count, 2)
        XCTAssertEqual(first.entries.last?.author, "note")
        XCTAssertEqual(first.entries.last?.text, "file design.md by app\n")

        try "two".write(toFile: source, atomically: false, encoding: .utf8)
        _ = try await desk.apply(
            .putFile(number: 1, by: agent, name: "design.md", source: .copy(path: source)))
        XCTAssertEqual(read("1-zadacha/design.md"), "two")
        let doc = TrackerFormat.parse(read("1-zadacha/task.md"))
        XCTAssertEqual(doc.agentFiles, ["design.md"])
        XCTAssertEqual(doc.entries.last?.text, "file design.md by app\n")

        // A file someone put there from outside is not overwritten.
        write("1-zadacha/notes.txt", "mine")
        _ = try await desk.apply(
            .putFile(number: 1, by: agent, name: "notes.txt", source: .text("theirs")))
        XCTAssertEqual(read("1-zadacha/notes.txt"), "mine")
        XCTAssertEqual(read("1-zadacha/notes-2.txt"), "theirs")
        XCTAssertEqual(
            TrackerFormat.parse(read("1-zadacha/task.md")).agentFiles,
            ["design.md", "notes-2.txt"])

        // An overwrite moves the name to the end of the list.
        _ = try await desk.apply(
            .putFile(number: 1, by: agent, name: "design.md", source: .text("three")))
        XCTAssertEqual(
            TrackerFormat.parse(read("1-zadacha/task.md")).agentFiles,
            ["notes-2.txt", "design.md"])
    }

    /// «а как удалить файл из задачи?» (the owner, 2026-11-30): the file
    /// goes with its name in the header and every note of it in the feed.
    func testDeleteFileTakesItsNameAndNotesAlong() async throws {
        let desk = try await agentDesk()
        _ = try await desk.apply(
            .putFile(number: 1, by: agent, name: "design.md", source: .text("one")))
        _ = try await desk.apply(
            .putFile(number: 1, by: agent, name: "plan.md", source: .text("plan")))
        _ = try await desk.apply(
            .putFile(number: 1, by: agent, name: "design.md", source: .text("two")))
        _ = try await desk.apply(.deleteFile(number: 1, name: "design.md"))

        XCTAssertFalse(fm.fileExists(atPath: tracker + "/1-zadacha/design.md"))
        XCTAssertEqual(read("1-zadacha/plan.md"), "plan")
        let doc = TrackerFormat.parse(read("1-zadacha/task.md"))
        XCTAssertEqual(doc.agentFiles, ["plan.md"])
        XCTAssertEqual(doc.entries.map(\.text).filter { $0.hasPrefix("file ") }, ["file plan.md by app\n"])

        // The last one put: the key goes.
        _ = try await desk.apply(.deleteFile(number: 1, name: "plan.md"))
        let empty = TrackerFormat.parse(read("1-zadacha/task.md"))
        XCTAssertFalse(empty.header.contains { $0.key == "agent_files" })
        XCTAssertFalse(empty.entries.contains { $0.author == "note" && $0.text.hasPrefix("file ") })
        XCTAssertEqual(names("1-zadacha"), ["task.md"])
    }

    /// A file the owner put there, one already gone with its note left, and
    /// what is not the window's to delete.
    func testDeleteFileOfTheOwnersAndOfOneGone() async throws {
        let desk = try await agentDesk()
        write("1-zadacha/mine.txt", "mine")
        _ = try await desk.apply(.deleteFile(number: 1, name: "mine.txt"))
        XCTAssertEqual(names("1-zadacha"), ["task.md"])

        _ = try await desk.apply(
            .putFile(number: 1, by: agent, name: "gone.md", source: .text("x")))
        try fm.removeItem(atPath: tracker + "/1-zadacha/gone.md")
        _ = try await desk.apply(.deleteFile(number: 1, name: "gone.md"))
        let doc = TrackerFormat.parse(read("1-zadacha/task.md"))
        XCTAssertTrue(doc.agentFiles.isEmpty)
        XCTAssertFalse(doc.entries.contains { $0.text.hasPrefix("file gone.md") })

        let before = read("1-zadacha/task.md")
        let missing = await refusal {
            try await desk.apply(.deleteFile(number: 1, name: "nothing.md"))
        }
        XCTAssertEqual(missing, .noSuchFile)
        for name in ["task.md", "../1-zadacha/task.md", ".hidden", ""] {
            let refused = await refusal {
                try await desk.apply(.deleteFile(number: 1, name: name))
            }
            XCTAssertEqual(refused, .badFileName, name)
        }
        try fm.createDirectory(
            atPath: tracker + "/1-zadacha/dir", withIntermediateDirectories: true)
        let folder = await refusal {
            try await desk.apply(.deleteFile(number: 1, name: "dir"))
        }
        XCTAssertEqual(folder, .notAFile)
        XCTAssertEqual(read("1-zadacha/task.md"), before)
    }

    /// The read mark and the edited marks count the notes taken out on
    /// both sides of them (codex review 2026-11-30, finding 14).
    func testDeleteFileCountsTheNotesItTakesOut() async throws {
        let desk = try await agentDesk()
        _ = try await desk.apply(
            .putFile(number: 1, by: agent, name: "design.md", source: .text("one")))
        _ = try await desk.apply(.post(number: 1, by: agent, text: "Read."))
        _ = try await desk.apply(
            .putFile(number: 1, by: agent, name: "design.md", source: .text("two")))
        _ = try await desk.apply(.post(number: 1, by: agent, text: "New."))
        // Read up to the second note; the last post edited.
        var doc = TrackerFormat.parse(read("1-zadacha/task.md"))
        let texts = doc.entries.map(\.text)
        let last = texts.count - 1
        doc.set("read", String(last))
        doc.setEdited([last])
        write(
            "1-zadacha/task.md",
            TrackerFormat.replacingHeader(in: read("1-zadacha/task.md"), with: doc))

        _ = try await desk.apply(.deleteFile(number: 1, name: "design.md"))

        let after = TrackerFormat.parse(read("1-zadacha/task.md"))
        XCTAssertEqual(after.entries.map(\.text), texts.filter { !$0.hasPrefix("file design.md") })
        XCTAssertEqual(after.read, last - 2)
        XCTAssertEqual(after.edited, [last - 2])
        XCTAssertEqual(after.entries[after.edited[0]].text, "New.\n")
    }

    /// A file the owner put by hand, never committed, is in the history the
    /// dialog promises before it goes (codex review 2026-11-30, finding 1).
    func testDeleteFileKeepsAnOwnersFileInTheHistory() async throws {
        guard let git = TrackerHistory.git() else { throw XCTSkip("no git on this machine") }
        let desk = try await agentDesk()
        write("1-zadacha/mine.txt", "mine")

        _ = try await desk.apply(.deleteFile(number: 1, name: "mine.txt"))

        XCTAssertFalse(fm.fileExists(atPath: tracker + "/1-zadacha/mine.txt"))
        let process = Process()
        process.executableURL = URL(fileURLWithPath: git)
        process.arguments = ["log", "--all", "--format=%H", "--", "1-zadacha/mine.txt"]
        process.currentDirectoryURL = URL(fileURLWithPath: tracker)
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let commits = String(decoding: data, as: UTF8.self).split(separator: "\n")
        // Added, then deleted.
        XCTAssertEqual(commits.count, 2)
    }

    /// The task's own file by another spelling, on a volume that does not
    /// tell case (codex review 2026-11-30, finding 2).
    func testDeleteFileRefusesTheTasksFileInAnyCase() async throws {
        let desk = try await agentDesk()
        for name in ["Task.md", "TASK.MD", "Epic.md"] {
            let refused = await refusal {
                try await desk.apply(.deleteFile(number: 1, name: name))
            }
            XCTAssertEqual(refused, .badFileName, name)
        }
        XCTAssertNotEqual(read("1-zadacha/task.md"), "<missing>")
    }

    /// A file that will not go keeps its notes and its name, and the window
    /// hears so (codex review 2026-11-30, finding 4). macOS holds the file
    /// by its immutable flag; Linux has no such flag a user may set, and a
    /// folder closed to writing holds it there.
    func testDeleteFileThatWillNotGoKeepsItsNotes() async throws {
        let desk = try await agentDesk()
        _ = try await desk.apply(
            .putFile(number: 1, by: agent, name: "plan.md", source: .text("plan")))
        #if os(macOS)
        let path = tracker + "/1-zadacha/plan.md"
        XCTAssertEqual(chflags(path, UInt32(UF_IMMUTABLE)), 0)
        defer { chflags(path, 0) }
        #else
        let folder = tracker + "/1-zadacha"
        XCTAssertEqual(chmod(folder, 0o555), 0)
        defer { chmod(folder, 0o755) }
        #endif
        let before = read("1-zadacha/task.md")

        let refused = await refusal {
            try await desk.apply(.deleteFile(number: 1, name: "plan.md"))
        }

        XCTAssertEqual(refused, .writeFailed("could not delete plan.md"))
        XCTAssertEqual(read("1-zadacha/plan.md"), "plan")
        XCTAssertEqual(read("1-zadacha/task.md"), before)
    }

    /// A picture shown by any link the window draws, a caption and a name of
    /// its own too, stays (codex review 2026-11-30, finding 5).
    /// A file laid or taken away by hand changes the index: the open tab
    /// learns of it (codex review 2026-11-30, finding 6).
    func testAFileOfTheFolderLaidByHandIsAChange() async throws {
        let desk = try await agentDesk()
        let start = await desk.revision
        write("1-zadacha/mine.txt", "x")
        await desk.rescan()
        let laid = await desk.revision
        XCTAssertGreaterThan(laid, start)
        try fm.removeItem(atPath: tracker + "/1-zadacha/mine.txt")
        await desk.rescan()
        let taken = await desk.revision
        XCTAssertGreaterThan(taken, laid)
    }

    /// A folder that cannot be listed is a refusal, not a folder with no
    /// files: the feed would call every file of its notes deleted (codex
    /// review 2026-11-30, finding 6).
    func testAFolderThatCannotBeListedIsNotEmpty() async throws {
        let desk = try await agentDesk()
        _ = try await desk.apply(
            .putFile(number: 1, by: agent, name: "plan.md", source: .text("plan")))
        let index = await desk.index()
        let folder = tracker + "/1-zadacha"
        XCTAssertEqual(chmod(folder, 0o300), 0)
        defer { chmod(folder, 0o755) }
        XCTAssertThrowsError(try TrackerTaskView.read(index: index, number: 1))
    }

    /// A reply's quote does not show the picture it copied: the feed draws
    /// none there, and the file can go (codex review 2026-11-30,
    /// finding 11).
    func testDeleteFileTakesAPictureOnlyAQuoteLinks() async throws {
        let desk = try await agentDesk()
        _ = try await desk.apply(
            .putFile(number: 1, by: agent, name: "map.png", source: .text("png")))
        let text = read("1-zadacha/task.md")
        write(
            "1-zadacha/task.md",
            TrackerFormat.appending(
                TrackerEntry(
                    at: "2026-11-30 12:00", author: "owner",
                    text: "> 2026-11-30 11:00 · owner\n> ![](map.png)\n\nНе то.\n"),
                to: text))
        _ = try await desk.apply(.deleteFile(number: 1, name: "map.png"))
        XCTAssertFalse(fm.fileExists(atPath: tracker + "/1-zadacha/map.png"))
    }

    func testDeleteFileRefusesAPictureACaptionedLinkShows() async throws {
        let desk = try await agentDesk()
        _ = try await desk.apply(
            .putFile(number: 1, by: agent, name: "map.png", source: .text("png")))
        let text = read("1-zadacha/task.md")
        write(
            "1-zadacha/task.md",
            TrackerFormat.appending(
                TrackerEntry(at: "2026-11-30 12:00", author: "owner", text: "![Map](map.png)\n"),
                to: text))
        let refused = await refusal {
            try await desk.apply(.deleteFile(number: 1, name: "map.png"))
        }
        XCTAssertEqual(refused, .fileShown("map.png"))
        XCTAssertEqual(read("1-zadacha/map.png"), "png")
    }

    /// Only a note that says, all of it, that a session put this very file
    /// goes with it (codex review 2026-11-30, finding 7).
    func testDeleteFileTakesOnlyItsOwnNotes() async throws {
        let desk = try await agentDesk()
        var text = read("1-zadacha/task.md")
        for said in [
            "file plan.md by QA by Night\n", "file mine.txt by app\nAnd a word of the owner's.\n",
        ] {
            text = TrackerFormat.appending(
                TrackerEntry(at: "2026-11-30 12:00", author: "note", text: said), to: text)
        }
        write("1-zadacha/task.md", text)
        write("1-zadacha/plan.md by QA", "x")
        write("1-zadacha/mine.txt", "mine")

        _ = try await desk.apply(.deleteFile(number: 1, name: "plan.md by QA"))
        _ = try await desk.apply(.deleteFile(number: 1, name: "mine.txt"))

        XCTAssertEqual(read("1-zadacha/task.md"), text)
        XCTAssertEqual(names("1-zadacha"), ["task.md"])
    }

    /// A picture a comment shows goes with the comment, not on its own.
    func testDeleteFileRefusesAPictureACommentShows() async throws {
        let desk = try await agentDesk()
        write("1-zadacha/img-1.png", "png")
        let text = read("1-zadacha/task.md")
        write(
            "1-zadacha/task.md",
            TrackerFormat.appending(
                TrackerEntry(at: "2026-11-30 12:00", author: "owner", text: "![](img-1.png)\n"),
                to: text))
        let refused = await refusal {
            try await desk.apply(.deleteFile(number: 1, name: "img-1.png"))
        }
        XCTAssertEqual(refused, .fileShown("img-1.png"))
        XCTAssertEqual(read("1-zadacha/img-1.png"), "png")
    }

    func testPutFileRefusesBadNames() async throws {
        let desk = try await agentDesk()
        let before = read("1-zadacha/task.md")
        let long = String(repeating: "a", count: 101)
        for name in ["../x", ".hidden", "task.md", "epic.md", "notes.md", "img-3.png", "Epic.md", "TASK.md", "IMG-3.png", long, "a/b", "",
                     "proof.sb-deadbeef-ABC123", "proof.sb-DEADBEEF-A1b2C3"] {
            let refused = await refusal {
                try await desk.apply(
                    .putFile(number: 1, by: self.agent, name: name, source: .text("x")))
            }
            XCTAssertEqual(refused, .badFileName, name)
        }
        XCTAssertEqual(read("1-zadacha/task.md"), before)
        XCTAssertEqual(names("1-zadacha"), ["task.md"])
    }

    func testPutFileRefusesWhatIsNoFile() async throws {
        let desk = try await agentDesk()
        let directory = project + "/dir"
        try fm.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let real = project + "/real.txt"
        try "x".write(toFile: real, atomically: false, encoding: .utf8)
        let symlink = project + "/link.txt"
        try fm.createSymbolicLink(atPath: symlink, withDestinationPath: real)
        let big = project + "/big.bin"
        try file(big, bytes: 20 * 1024 * 1024 + 1)

        for path in [directory, symlink, project + "/missing"] {
            let refused = await refusal {
                try await desk.apply(
                    .putFile(number: 1, by: self.agent, name: "a.txt", source: .copy(path: path)))
            }
            XCTAssertEqual(refused, .notAFile, path)
        }
        let tooBig = await refusal {
            try await desk.apply(
                .putFile(number: 1, by: self.agent, name: "a.txt", source: .copy(path: big)))
        }
        XCTAssertEqual(tooBig, .fileTooLarge)
        let tooLong = await refusal {
            try await desk.apply(
                .putFile(
                    number: 1, by: self.agent, name: "a.txt",
                    source: .text(asciiRepeating("x", count: 1024 * 1024 + 1))))
        }
        XCTAssertEqual(tooLong, .fileTooLarge)
        XCTAssertEqual(names("1-zadacha"), ["task.md"])
    }

    func testAgentKeysKeepTheOwnersHeader() async throws {
        let desk = try await agentDesk()
        let original = read("1-zadacha/task.md")
        write(
            "1-zadacha/task.md",
            original.replacingOccurrences(
                of: "title: Задача\n", with: "title: Задача\nowner_note: x\n"))

        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .working, slug: nil, expecting: nil))
        _ = try await desk.apply(
            .putFile(number: 1, by: agent, name: "a.txt", source: .text("x")))

        let keys = TrackerFormat.parse(read("1-zadacha/task.md")).header.map(\.key)
        XCTAssertEqual(
            keys,
            ["title", "owner_note", "status", "order", "created", "closed", "type", "workflow", "session",
             "agent_files"])
    }

    // MARK: Stage keys

    /// The subjects of the tracker history's last `count` commits.
    private func historySubjects(_ count: Int) -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: TrackerHistory.git()!)
        process.arguments =
            ["--git-dir=\(history(tracker))/.git", "--work-tree=\(history(tracker))", "--no-optional-locks"]
            + ["log", "-\(count)", "--format=%s"]
        process.currentDirectoryURL = URL(fileURLWithPath: tracker)
        process.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    func testNewItemsCarryTheWorkflowMark() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Окно")
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        _ = try await desk.apply(
            .agentAddTask(epic: nil, title: "Refund flow", body: nil, slug: nil, by: agent))
        _ = try await desk.apply(
            .importTodo(
                epics: [
                    TrackerImportEpic(
                        title: "Раздел", tasks: [TrackerImportTask(title: "Раз", body: nil)])
                ],
                tasks: [TrackerImportTask(title: "Вольная", body: nil)]))

        let index = await desk.index()
        XCTAssertEqual(index.items.count, 6)
        for item in index.items {
            XCTAssertTrue(item.marked, item.folder)
            let file = item.folder + (item.isEpic ? "/epic.md" : "/task.md")
            XCTAssertEqual(TrackerFormat.parse(read(file)).value("workflow"), "1", file)
        }
        XCTAssertEqual(
            TrackerFormat.parse(read("1-okno/task.md")).header.map(\.key),
            ["title", "status", "order", "created", "closed", "type", "workflow"])
    }

    func testAnOutsideEditOfTheWorkflowFileCommitsAsChangedOutside() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Задача")
        let before = await desk.revision
        let last = historySubjects(1)

        write("workflow.md", "# Workflow\n")
        await desk.rescan()
        let created = await desk.revision
        XCTAssertGreaterThan(created, before)
        XCTAssertEqual(historySubjects(1), ["Changed outside saqlume"])
        XCTAssertNotEqual(historySubjects(1), last)

        write("workflow.md", "# Workflow\n\nMore.\n")
        await desk.rescan()
        XCTAssertEqual(historySubjects(2), ["Changed outside saqlume", "Changed outside saqlume"])

        // Nothing changed: nothing committed.
        await desk.rescan()
        XCTAssertEqual(historySubjects(2), ["Changed outside saqlume", "Changed outside saqlume"])
    }

    func testTwoHandOversInOneMinuteAreTwoWaits() async throws {
        let desk = try await agentDesk()
        await unmarked(desk, "1-zadacha/task.md")
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .working, slug: nil, expecting: nil))
        var index = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .review, slug: nil, expecting: nil))
        let first = try XCTUnwrap(index.item(1)?.waitSince)
        _ = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .working, slug: nil, expecting: nil))
        index = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .review, slug: nil, expecting: nil))
        XCTAssertEqual(index.item(1)?.waitSince, first + 1)
        XCTAssertEqual(TrackerFormat.parse(read("1-zadacha/task.md")).wait, first + 1)
        index = try await desk.apply(
            .agentStatus(number: 1, by: agent, status: .working, slug: nil, expecting: nil))
        XCTAssertNil(index.item(1)?.waitSince)
        XCTAssertEqual(TrackerFormat.parse(read("1-zadacha/task.md")).wait, first + 1)
    }

    func testReopenDropsAcceptedAndAtGateButKeepsTheStage() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Задача")
        let text = read("1-zadacha/task.md")
        write(
            "1-zadacha/task.md",
            text.replacingOccurrences(
                of: "workflow: 1\n",
                with: "workflow: 1\nstage: design\nentered: requirements, design\n"
                    + "skipped: ux\naccepted: requirements\nat_gate: design\n"))
        _ = try await desk.apply(.setStatus(number: 1, status: .done))
        let closed = await desk.index()
        XCTAssertNil(closed.item(1))

        let index = try await desk.apply(.reopen(number: 1))

        let item = try XCTUnwrap(index.item(1))
        XCTAssertEqual(item.stage, "design")
        XCTAssertEqual(item.entered, ["requirements", "design"])
        XCTAssertEqual(item.skipped, ["ux"])
        XCTAssertNil(item.accepted)
        XCTAssertNil(item.atGate)
        XCTAssertTrue(item.marked)
        let header = TrackerFormat.parse(read("1-zadacha/task.md"))
        XCTAssertEqual(header.value("stage"), "design")
        XCTAssertEqual(header.value("entered"), "requirements, design")
        XCTAssertEqual(header.value("skipped"), "ux")
        XCTAssertEqual(header.value("workflow"), "1")
        XCTAssertNil(header.value("accepted"))
        XCTAssertNil(header.value("at_gate"))
    }

    func testARowCarriesTheTasksRelease() {
        let task = TrackerItem(
            number: 9, folder: "9-t", isEpic: false, epic: nil, title: "t", status: .done, order: 1,
            created: nil, closed: nil, entries: 0, images: 0, headerBroken: false, duplicate: false,
            session: nil, mode: .interactive, release: 7)
        let row = TrackerDesk.row(for: task, commit: String(repeating: "a", count: 40), cycle: nil)
        XCTAssertEqual(row.release, 7)
        let text = String(decoding: TrackerArchive(rows: [row]).rendered(), as: UTF8.self)
        XCTAssertTrue(text.contains("\"epic\":null,\"release\":7,\"path\""), text)
    }

    // MARK: Deferred (task 76)

    /// A task at work with an acceptance and a gate, put off by the owner:
    /// what `open` drops goes, the stage stays.
    private func workingTaskAtAGate(_ desk: TrackerDesk) async throws {
        try await addTask(desk, "Задача")
        let text = read("1-zadacha/task.md")
        write(
            "1-zadacha/task.md",
            text.replacingOccurrences(of: "status: open\n", with: "status: working\nsession: claude A\n")
                .replacingOccurrences(
                    of: "workflow: 1\n",
                    with: "workflow: 1\nstage: design\nentered: design\naccepted: design\n"
                        + "heard: claude A\nat_gate: design\n"))
        await desk.rescan()
    }

    func testOwnerDefersAWorkingTask() async throws {
        let desk = try await createdDesk()
        try await workingTaskAtAGate(desk)

        let index = try await desk.apply(.setStatus(number: 1, status: .deferred))

        let item = try XCTUnwrap(index.item(1))
        XCTAssertEqual(item.status, .deferred)
        XCTAssertNil(item.session)
        XCTAssertNil(item.accepted)
        XCTAssertNil(item.heard)
        XCTAssertNil(item.atGate)
        XCTAssertNil(item.closed)
        XCTAssertEqual(item.stage, "design")
        XCTAssertEqual(item.entered, ["design"])
        let doc = TrackerFormat.parse(read("1-zadacha/task.md"))
        XCTAssertEqual(doc.entries.last?.author, "note")
        XCTAssertEqual(doc.entries.last?.text, "deferred by the owner\n")
    }

    func testOwnerPutsADeferredTaskBackInThePlan() async throws {
        let desk = try await createdDesk()
        try await workingTaskAtAGate(desk)
        _ = try await desk.apply(.setStatus(number: 1, status: .deferred))

        let index = try await desk.apply(.setStatus(number: 1, status: .open))

        let item = try XCTUnwrap(index.item(1))
        XCTAssertEqual(item.status, .open)
        XCTAssertNil(item.accepted, "an acceptance from before the deferral does not come back")
        XCTAssertEqual(item.stage, "design")
        let doc = TrackerFormat.parse(read("1-zadacha/task.md"))
        XCTAssertEqual(doc.entries.last?.text, "put back in the plan by the owner\n")
    }

    /// DeferredLeavesByOwner: into open, done or dropped, nothing else.
    func testADeferredTaskLeavesOnlyForOpenOrClosed() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Задача")
        _ = try await desk.apply(.setStatus(number: 1, status: .deferred))

        for status in [TrackerStatus.working, .review, .returned] {
            let refused = await refusal { try await desk.apply(.setStatus(number: 1, status: status)) }
            XCTAssertEqual(refused, .deferredStatus(1), "\(status)")
            XCTAssertEqual(refused?.routeFailureCode, "tracker_bad_status")
        }
        XCTAssertEqual(
            TrackerRefusal.deferredStatus(1).routeFailureMessage,
            "Task 1 is deferred: it goes back into the plan (open) or closes (done or dropped), nothing else.")
        let index = try await desk.apply(.setStatus(number: 1, status: .dropped))
        XCTAssertNil(index.item(1))
        XCTAssertEqual(index.archive?.row(1)?.status, .dropped)
    }

    func testAnEpicIsNotDeferred() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))

        let refused = await refusal { try await desk.apply(.setStatus(number: 1, status: .deferred)) }

        XCTAssertEqual(refused, .badStatus(1))
    }

    func testAnEpicWithADeferredTaskDoesNotClose() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        try await addTask(desk, "Задача", epic: 1)
        try await addTask(desk, "Другая", epic: 1)
        _ = try await desk.apply(.setStatus(number: 2, status: .done))
        _ = try await desk.apply(.setStatus(number: 3, status: .deferred))

        let refused = await refusal { try await desk.apply(.setStatus(number: 1, status: .done)) }

        XCTAssertEqual(refused, .epicNotFinished(1, 1))
    }

    /// A deferred task of a session's comes on the owner's words to it,
    /// quoted (task 167).
    func testAgentAddsADeferredTaskWithTypeAndTags() async throws {
        let desk = try await createdDesk()

        let index = try await desk.apply(
            .agentAddTask(
                epic: nil, title: "Refund flow", body: nil, slug: nil, type: .bug, tags: ["ui", "pay"],
                deferred: true, by: agent, quote: "заведи задачу на возвраты",
                heard: ["Заведи задачу на возвраты, отложенной"]))

        let item = try XCTUnwrap(index.item(1))
        XCTAssertEqual(item.status, .deferred)
        XCTAssertEqual(item.type, .bug)
        XCTAssertEqual(item.tags, ["ui", "pay"])
        let doc = TrackerFormat.parse(read("1-refund-flow/task.md"))
        XCTAssertEqual(doc.value("type"), "bug")
        XCTAssertEqual(doc.value("status"), "deferred")
    }

    /// The kind is a must (the owner, 2026-12-04, task 82: «да, тип
    /// обязателен», «по умолчанию - фича»).
    func testAnAgentsTaskWithoutAKindIsAFeature() async throws {
        let desk = try await createdDesk()

        let index = try await desk.apply(
            .agentAddTask(epic: nil, title: "Refund flow", body: nil, slug: nil, by: agent))

        let doc = TrackerFormat.parse(read("1-refund-flow/task.md"))
        XCTAssertEqual(doc.status, .open)
        XCTAssertEqual(doc.value("type"), "feature")
        XCTAssertNil(doc.value("tags"))
        XCTAssertEqual(index.item(1)?.type, .feature)
    }

    func testAnOwnersTaskWithoutAKindIsAFeature() async throws {
        let desk = try await createdDesk()

        let index = try await addTask(desk, "Задача")

        XCTAssertEqual(TrackerFormat.parse(read("1-zadacha/task.md")).value("type"), "feature")
        XCTAssertEqual(index.item(1)?.type, .feature)
    }

    func testImportedTasksAreFeatures() async throws {
        let desk = try await createdDesk()

        let index = try await desk.apply(
            .importTodo(
                epics: [TrackerImportEpic(title: "Раздел", tasks: [TrackerImportTask(title: "Раз", body: nil)])],
                tasks: [TrackerImportTask(title: "Вольная", body: nil)]))

        XCTAssertEqual(index.items.filter { !$0.isEpic }.map(\.type), [.feature, .feature])
        XCTAssertEqual(TrackerFormat.parse(read("2-razdel/3-raz/task.md")).value("type"), "feature")
        XCTAssertNil(TrackerFormat.parse(read("2-razdel/epic.md")).value("type"))
    }

    /// A release's is in `TrackerReleasesTests`, which turns releases on.
    func testAnEpicAndAReleaseStayWithoutAKind() async throws {
        let desk = try await createdDesk()

        let index = try await desk.apply(.addEpic(title: "Эпик", after: nil))

        XCTAssertNil(TrackerFormat.parse(read("1-epik/epic.md")).value("type"))
        XCTAssertNil(index.item(1)?.type)
    }

    func testWindowAddsATypedDeferredTask() async throws {
        let desk = try await createdDesk()

        let index = try await desk.apply(
            .addTask(epic: nil, title: "Задача", body: nil, after: nil, type: .feature, deferred: true))

        XCTAssertEqual(index.item(1)?.type, .feature)
        XCTAssertEqual(index.item(1)?.status, .deferred)
    }

    func testSetTypeWritesTheKey() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Задача")

        let index = try await desk.apply(.setType(number: 1, type: .debt))

        XCTAssertEqual(index.item(1)?.type, .debt)
        XCTAssertEqual(TrackerFormat.parse(read("1-zadacha/task.md")).value("type"), "debt")
    }

    func testTheKindIsNeverTakenAway() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Задача")
        let text = read("1-zadacha/task.md")
        let head = TrackerHistory.head(tracker)

        let refused = await refusal { try await desk.apply(.setType(number: 1, type: nil)) }

        XCTAssertEqual(refused, .badType(1, key: nil, offered: TrackerTypeKey.standard))
        XCTAssertEqual(refused?.routeFailureCode, "tracker_bad_type")
        XCTAssertEqual(refused?.routeFailureMessage, "Task 1 keeps a type: one of feature, bug, debt.")
        XCTAssertEqual(read("1-zadacha/task.md"), text)
        XCTAssertEqual(TrackerHistory.head(tracker), head)
    }

    func testTheSameTypeAgainWritesNothing() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Задача")
        _ = try await desk.apply(.setType(number: 1, type: .bug))
        let text = read("1-zadacha/task.md")
        let head = TrackerHistory.head(tracker)

        _ = try await desk.apply(.setType(number: 1, type: .bug))

        XCTAssertEqual(read("1-zadacha/task.md"), text)
        XCTAssertEqual(TrackerHistory.head(tracker), head)
    }

    /// A release's is in `TrackerReleasesTests`, which turns releases on.
    func testSetTypeOnAnEpicIsRefused() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))

        let refused = await refusal { try await desk.apply(.setType(number: 1, type: .bug)) }

        XCTAssertEqual(refused, .isAnEpic(1))
    }
}

// MARK: - The type of a new task (task 424)

extension TrackerDeskTests {
    private func typedChoice(_ workflow: String, _ types: [String: String]) throws -> TrackerWorkflowChoice {
        try TrackerTypedProject.choice(in: project + "/typed", workflow: workflow, types: types)
    }

    /// The files of the tracker but its git, and its history's head.
    private func trackerState() -> [String: String] {
        var files: [String: String] = ["HEAD": TrackerHistory.head(tracker) ?? ""]
        let enumerator = fm.enumerator(atPath: tracker)
        while let path = enumerator?.nextObject() as? String {
            guard !path.hasPrefix(".git") else { continue }
            var isDirectory: ObjCBool = false
            if fm.fileExists(atPath: tracker + "/" + path, isDirectory: &isDirectory), !isDirectory.boolValue {
                files[path] = read(path)
            }
        }
        return files
    }

    /// A new task is of the first type of the list that applies, the post
    /// here, wherever it is made; a type asked off the list is refused with
    /// the list.
    func testANewTaskTakesTheFirstTypeOfTheList() async throws {
        let choice = try typedChoice(TrackerTypedProject.list("post feature"), ["post": TrackerTypedProject.postFile])
        let desk = try await createdDesk()
        let agent = TrackerAgent(holder: "claude A", author: "session a")

        _ = try await desk.apply(.addTask(epic: nil, title: "A", body: nil, after: nil, workflow: choice))
        _ = try await desk.apply(
            .agentAddTask(epic: nil, title: "B", body: nil, slug: nil, by: agent, workflow: choice))
        _ = try await desk.apply(
            .offeredTask(title: "C", body: "Why.", note: .addedFromOffer(1, of: 9, project: "/x"), workflow: choice))
        let index = try await desk.apply(
            .importTodo(
                epics: [TrackerImportEpic(title: "E", tasks: [TrackerImportTask(title: "D", body: nil)])],
                tasks: [], workflow: choice))

        XCTAssertEqual(
            index.items.filter { !$0.isEpic }.map(\.type),
            Array(repeating: TrackerTypedProject.post, count: 4))
        let chore = try XCTUnwrap(TrackerTypeKey(rawValue: "chore"))
        let refused = await refusal {
            try await desk.apply(.addTask(epic: nil, title: "X", body: nil, after: nil, type: chore, workflow: choice))
        }
        XCTAssertEqual(refused, .badType(nil, key: chore, offered: [TrackerTypedProject.post, .feature]))
        XCTAssertEqual(refused?.routeFailureMessage, "The project has no type chore to choose: its types are post, feature.")
    }

    /// No type of the list applies: every place a task is made refuses
    /// `tracker_no_type`, saying which file to fix, before anything is
    /// written; an epic alone is still moved in from To Do.
    func testNoTypeThatAppliesMakesNoTask() async throws {
        let choice = try typedChoice(TrackerTypedProject.list("post"), ["post": TrackerTypedProject.brokenPost])
        let desk = try await createdDesk()
        let agent = TrackerAgent(holder: "claude A", author: "session a")
        try await addTask(desk, "Задача")
        write("1-zadacha/task.md", read("1-zadacha/task.md").replacingOccurrences(
            of: "status: open\n", with: "status: working\nsession: claude A\n"))
        await desk.rescan()
        _ = try await desk.apply(.agentOffer(number: 1, by: agent, title: "Later", text: "Not here."))
        let before = trackerState()

        for change: TrackerChange in [
            .addTask(epic: nil, title: "A", body: nil, after: nil, workflow: choice),
            .agentAddTask(epic: nil, title: "B", body: nil, slug: nil, by: agent, workflow: choice),
            .offeredTask(title: "C", body: "Why.", note: .addedFromOffer(1, of: 9, project: "/x"), workflow: choice),
            .decideOffer(number: 1, offer: 1, decision: .task, workflow: choice),
            .importTodo(epics: [], tasks: [TrackerImportTask(title: "D", body: nil)], workflow: choice),
            .importTodo(
                epics: [TrackerImportEpic(title: "E", tasks: [TrackerImportTask(title: "F", body: nil)])], tasks: [],
                workflow: choice),
        ] {
            let refused = await refusal { try await desk.apply(change) }
            XCTAssertEqual(refused?.routeFailureCode, "tracker_no_type", "\(change)")
            XCTAssertEqual(
                refused?.routeFailureMessage.hasPrefix(
                    "No type of the project's applies, so no task is added: post: types/post.md, line "),
                true, refused?.routeFailureMessage ?? "")
            XCTAssertEqual(
                refused?.routeFailureMessage.hasSuffix(
                    "Fix the list types of the task heading in .saqlume/tracker/workflow.md or the type's file in "
                        + ".saqlume/tracker/types."),
                true)
            XCTAssertEqual(trackerState(), before, "\(change)")
        }

        let index = try await desk.apply(
            .importTodo(epics: [TrackerImportEpic(title: "E", tasks: [])], tasks: [], workflow: choice))
        XCTAssertEqual(index.items.filter(\.isEpic).map(\.title), ["E"])
    }

    // MARK: Fields (task 425)

    /// A task closed keeps its fields in its row of the archive, as its
    /// header had them, a value no type would take too.
    func testClosingATaskKeepsItsFieldsInTheRow() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Пост")
        write(
            "1-post/task.md",
            read("1-post/task.md").replacingOccurrences(
                of: "type: feature\n", with: "type: feature\nfield.day: 2026-12-23\nfield.links: a, b: c\n"))
        await desk.rescan()
        let index = try await desk.apply(.setStatus(number: 1, status: .done))
        let row = try XCTUnwrap(index.archive?.row(1))
        XCTAssertEqual(row.fields, ["day": "2026-12-23", "links": "a, b: c"])
        XCTAssertTrue(
            read("archive.jsonl").contains(",\"fields\":{\"day\":\"2026-12-23\",\"links\":\"a, b: c\"}"),
            read("archive.jsonl"))
    }

    // MARK: The window's edit of fields (task 425, step 5)

    /// The post of the fixture beside the feature, as a project names them.
    private func postChoice(
        _ post: String = TrackerTypeFieldsFixture.typeFile, list: String = "post feature"
    ) throws -> TrackerWorkflowChoice {
        try TrackerTypedProject.choice(
            in: project + "/typed-" + String(UUID().uuidString.prefix(6).lowercased()),
            workflow: TrackerTypedProject.list(list), types: ["post": post])
    }

    /// Task 1, a post of [choice]; its file.
    @discardableResult
    private func postTask(_ desk: TrackerDesk, _ choice: TrackerWorkflowChoice) async throws -> String {
        try await addTask(desk, "Пост")
        _ = try await desk.apply(.setType(number: 1, type: TrackerTypedProject.post, workflow: choice))
        return "1-post/task.md"
    }

    /// The subjects of the tracker's history, the last first.
    private func subjects() -> [String] {
        String(decoding: TrackerHistory.run(["log", "--format=%s"], root: tracker).output, as: UTF8.self)
            .split(separator: "\n").map(String.init)
    }

    private func setFields(
        _ desk: TrackerDesk, _ values: [String: JSONValue], expected: [String: JSONValue]? = nil,
        number: Int = 1, by agent: TrackerAgent? = nil, workflow: TrackerWorkflowChoice?
    ) async throws -> TrackerIndex {
        try await desk.apply(.setFields(number: number, values: values, expected: expected, by: agent, workflow: workflow))
    }

    func testSetFieldsWritesOneCommit() async throws {
        let desk = try await createdDesk()
        let choice = try postChoice()
        let file = try await postTask(desk, choice)
        let before = subjects()
        let index = try await setFields(
            desk, ["day": .string("2026-12-23"), "channels": .array([.string("EN"), .string("ru")])],
            workflow: choice)
        let doc = TrackerFormat.parse(read(file))
        XCTAssertEqual(doc.value("field.day"), "2026-12-23")
        XCTAssertEqual(doc.value("field.channels"), "ru, en")
        XCTAssertEqual(index.item(1)?.fields, ["day": "2026-12-23", "channels": "ru, en"])
        let after = subjects()
        XCTAssertEqual(after.count, before.count + 1, "\(after)")
        XCTAssertEqual(after.first, "Fields of #1")
        // The owner's edit writes nothing into the feed, as tags.
        XCTAssertEqual(doc.entries.count, 1)
    }

    func testSetFieldsIsAllOrNothing() async throws {
        let desk = try await createdDesk()
        let choice = try postChoice()
        let file = try await postTask(desk, choice)
        let before = read(file)
        let unknown = await refusal {
            try await self.setFields(desk, ["day": .string("2026-12-23"), "mood": .string("x")], workflow: choice)
        }
        XCTAssertEqual(
            unknown, .badField(number: 1, key: "mood", declared: ["day", "time", "linkedin-day", "channels", "links"]))
        let bad = await refusal {
            try await self.setFields(
                desk, ["day": .string("2026-12-23"), "channels": .array([.string("tg")])], workflow: choice)
        }
        XCTAssertEqual(
            bad,
            .badFieldValue(
                number: 1, key: "channels", kind: .choices, options: ["ru", "en", "linkedin"], why: .notAnOption))
        let long = await refusal {
            try await self.setFields(desk, ["time": .string(String(repeating: "a", count: 201))], workflow: choice)
        }
        XCTAssertEqual(long, .badFieldValue(number: 1, key: "time", kind: .text, options: [], why: .tooLong))
        XCTAssertEqual(read(file), before)
    }

    func testTheSameValueWritesNothing() async throws {
        let desk = try await createdDesk()
        let choice = try postChoice()
        let file = try await postTask(desk, choice)
        _ = try await setFields(desk, ["channels": .array([.string("ru"), .string("en")])], workflow: choice)
        var before = read(file)
        var count = subjects().count
        _ = try await setFields(desk, ["channels": .array([.string("en"), .string("ru")])], workflow: choice)
        XCTAssertEqual(read(file), before)
        XCTAssertEqual(subjects().count, count)

        // A set written by hand in another order and spelling is the same.
        write(file, before.replacingOccurrences(of: "field.channels: ru, en\n", with: "field.channels: en,ru\n"))
        await desk.rescan()
        before = read(file)
        count = subjects().count
        _ = try await setFields(desk, ["channels": .array([.string("ru"), .string("en")]), "time": .null], workflow: choice)
        XCTAssertEqual(read(file), before)
        XCTAssertEqual(subjects().count, count)
    }

    /// Two `field.day` lines written by hand: an edit leaves one, in the
    /// place of the first (the plan's focus of review, 3).
    func testAnEditOfAFieldTwiceWrittenLeavesOneLine() async throws {
        let desk = try await createdDesk()
        let choice = try postChoice()
        let file = try await postTask(desk, choice)
        write(
            file,
            read(file).replacingOccurrences(
                of: "type: post\n", with: "type: post\nfield.day: 2026-12-21\nfield.day: 2026-12-22\n"))
        await desk.rescan()
        _ = try await setFields(
            desk, ["day": .string("2026-12-23")], expected: ["day": .string("2026-12-21")], workflow: choice)
        let text = read(file)
        XCTAssertTrue(text.contains("type: post\nfield.day: 2026-12-23\n"), text)
        XCTAssertEqual(text.components(separatedBy: "field.day").count, 2, text)
    }

    func testExpectedMismatchRefusesWithTheValuesNow() async throws {
        let desk = try await createdDesk()
        let choice = try postChoice()
        let file = try await postTask(desk, choice)
        _ = try await setFields(
            desk, ["day": .string("2026-12-23"), "channels": .array([.string("ru")])], workflow: choice)
        let before = read(file)
        let changed = await refusal {
            try await self.setFields(
                desk, ["day": .string("2026-12-24")], expected: ["day": .string("2026-12-22")], workflow: choice)
        }
        XCTAssertEqual(
            changed,
            .fieldChanged(number: 1, now: ["day": .string("2026-12-23"), "channels": .array([.string("ru")])]))
        XCTAssertEqual(read(file), before)
        // A field that has no value expected as none, and the set expected
        // in another order: the edit goes.
        _ = try await setFields(
            desk, ["day": .string("2026-12-24"), "time": .string("10:00")],
            expected: ["day": .string("2026-12-23"), "time": .null, "channels": .array([.string("RU")])],
            workflow: choice)
        XCTAssertEqual(TrackerFormat.parse(read(file)).value("field.day"), "2026-12-24")
        XCTAssertEqual(TrackerFormat.parse(read(file)).value("field.time"), "10:00")
        // A field set expected as none is refused.
        let unset = await refusal {
            try await self.setFields(desk, ["time": .string("11:00")], expected: ["time": .null], workflow: choice)
        }
        XCTAssertEqual(
            unset,
            .fieldChanged(
                number: 1,
                now: [
                    "day": .string("2026-12-24"), "time": .string("10:00"), "channels": .array([.string("ru")]),
                ]))
    }

    /// An option taken out of the type's file stays in the task's value:
    /// the window expects it as shown and sends the set without it, and
    /// the edit goes (the plan's focus of review, 5).
    func testAValueNoOptionHasAnyMoreIsExpectedAsWritten() async throws {
        let desk = try await createdDesk()
        let choice = try postChoice()
        let file = try await postTask(desk, choice)
        write(file, read(file).replacingOccurrences(of: "type: post\n", with: "type: post\nfield.channels: ru, tg\n"))
        await desk.rescan()
        _ = try await setFields(
            desk, ["channels": .array([.string("ru"), .string("en")])],
            expected: ["channels": .array([.string("ru"), .string("tg")])], workflow: choice)
        XCTAssertEqual(TrackerFormat.parse(read(file)).value("field.channels"), "ru, en")
    }

    func testTheHolderHearsTheOwnersFieldEdit() async throws {
        let desk = try await createdDesk()
        let choice = try postChoice()
        let file = try await postTask(desk, choice)
        write(file, read(file).replacingOccurrences(of: "type: post\n", with: "type: post\nsession: claude s1\n"))
        await desk.rescan()
        _ = try await setFields(desk, ["day": .string("2026-12-23")], workflow: choice)
        var events = await desk.lastEvents
        XCTAssertEqual(events.map(\.session), ["claude s1"])
        XCTAssertTrue(
            events.first?.text.hasSuffix("Saqlume: the owner set field \"День выхода\" of #1 to 2026-12-23") == true,
            "\(events)")
        _ = try await setFields(
            desk, ["day": .null, "channels": .array([.string("en"), .string("ru")])], workflow: choice)
        events = await desk.lastEvents
        XCTAssertTrue(
            events.first?.text.hasSuffix(
                "Saqlume: the owner removed field \"День выхода\" of #1; set field \"Каналы\" of #1 to ru, en")
                == true,
            "\(events)")
        // With nobody holding it nobody is told.
        write(file, read(file).replacingOccurrences(of: "session: claude s1\n", with: ""))
        await desk.rescan()
        _ = try await setFields(desk, ["day": .string("2026-12-25")], workflow: choice)
        events = await desk.lastEvents
        XCTAssertEqual(events, [])
    }

    /// A change of type leaves the values in the header: a field the new
    /// type has not is refused, and back on its type it is there again.
    func testAFieldOfAnotherTypeIsKeptAndRefused() async throws {
        let desk = try await createdDesk()
        let choice = try postChoice()
        let file = try await postTask(desk, choice)
        _ = try await setFields(desk, ["day": .string("2026-12-23")], workflow: choice)
        _ = try await desk.apply(.setType(number: 1, type: .feature, workflow: choice))
        XCTAssertEqual(TrackerFormat.parse(read(file)).value("field.day"), "2026-12-23")
        let refused = await refusal { try await self.setFields(desk, ["day": .null], workflow: choice) }
        XCTAssertEqual(refused, .badField(number: 1, key: "day", declared: []))
        let index = try await desk.apply(.setType(number: 1, type: TrackerTypedProject.post, workflow: choice))
        XCTAssertEqual(index.item(1)?.fields, ["day": "2026-12-23"])
    }

    func testDeferredTaskTakesFields() async throws {
        let desk = try await createdDesk()
        let choice = try postChoice()
        let file = try await postTask(desk, choice)
        _ = try await desk.apply(.setStatus(number: 1, status: .deferred))
        _ = try await setFields(desk, ["links": .string("https://t.me/x/1")], workflow: choice)
        XCTAssertEqual(TrackerFormat.parse(read(file)).value("field.links"), "https://t.me/x/1")
    }

    /// A task of no type takes the fields of the type it goes by: the first
    /// of the list when the feature is not on it (the plan's focus of
    /// review, 2).
    func testAnUntypedTaskTakesItsDefaultTypesFields() async throws {
        let desk = try await createdDesk()
        let choice = try postChoice(list: "post")
        try await addTask(desk, "Пост")
        let file = "1-post/task.md"
        write(file, read(file).replacingOccurrences(of: "type: feature\n", with: ""))
        await desk.rescan()
        _ = try await setFields(desk, ["day": .string("2026-12-23")], workflow: choice)
        XCTAssertEqual(TrackerFormat.parse(read(file)).value("field.day"), "2026-12-23")
    }

    func testSetFieldsRefusesWhatIsNoLiveTask() async throws {
        let desk = try await createdDesk()
        let choice = try postChoice()
        try await postTask(desk, choice)
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        let releases = try await desk.apply(.newRelease(title: "0.6"))
        let release = try XCTUnwrap(releases.items.first { $0.isRelease })
        try await addTask(desk, "Закрытая")
        _ = try await desk.apply(.setStatus(number: 4, status: .done))
        let day: [String: JSONValue] = ["day": .string("2026-12-23")]
        let epic = await refusal { try await self.setFields(desk, day, number: 2, workflow: choice) }
        XCTAssertEqual(epic, .badField(number: 2, key: "day", declared: [], epic: true))
        let ofRelease = await refusal { try await self.setFields(desk, day, number: release.number, workflow: choice) }
        XCTAssertEqual(ofRelease, .noSuchItem(release.number))
        let closed = await refusal { try await self.setFields(desk, day, number: 4, workflow: choice) }
        XCTAssertEqual(closed, .archived(4))
        let none = await refusal { try await self.setFields(desk, day, number: 40, workflow: choice) }
        XCTAssertEqual(none, .noSuchItem(40))

        write("9-broken/task.md", "---\ntitle: x\nнет закрытия\n")
        await desk.rescan()
        let broken = await refusal { try await self.setFields(desk, day, number: 9, workflow: choice) }
        XCTAssertEqual(broken, .headerBroken(9))

        // The post's file not applying, the task goes by no type.
        let off = try postChoice(TrackerTypedProject.brokenPost)
        let unknown = await refusal { try await self.setFields(desk, day, workflow: off) }
        guard case .typeUnknown(1, key: TrackerTypedProject.post, why: _)? = unknown else {
            return XCTFail("\(String(describing: unknown))")
        }
    }

    /// An epic takes the fields its workflow gives it, as a task its type's
    /// (task 492): by the owner and by a session, refused as a task's are,
    /// and found by them in the archive once closed.
    func testAnEpicTakesTheFieldsOfItsWorkflow() async throws {
        let desk = try await createdDesk()
        let choice = try TrackerTypedProject.choice(
            in: project + "/epic-fields",
            workflow: """
                <!-- saqlume-workflow: extends -->
                # Epic
                ### Tickets {field: tickets, text}
                ### Day {field: day, date, owner}
                """, types: [:])
        XCTAssertEqual(choice.workflow.epicFields.map(\.key), ["tickets", "day"])
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        try await addTask(desk, "Задача")
        let file = "1-epik/epic.md"
        let index = try await setFields(
            desk, ["tickets": .string("TT-3365, TT-3367"), "day": .string("2026-12-23")], workflow: choice)
        XCTAssertEqual(index.item(1)?.fields, ["tickets": "TT-3365, TT-3367", "day": "2026-12-23"])
        XCTAssertEqual(TrackerFormat.parse(read(file)).value("field.day"), "2026-12-23")
        XCTAssertEqual(subjects().first, "Fields of #1")

        let agent = TrackerAgent(holder: "claude s1", author: "session s1")
        let owners = await refusal {
            try await self.setFields(desk, ["day": .null], by: agent, workflow: choice)
        }
        XCTAssertEqual(owners, .fieldOwnerOnly(number: 1, name: "Day"))
        let stale = await refusal {
            try await self.setFields(
                desk, ["tickets": .string("TT-1")], expected: ["tickets": .null], by: agent, workflow: choice)
        }
        guard case .fieldChanged(1, now: _)? = stale else { return XCTFail("\(String(describing: stale))") }
        _ = try await setFields(
            desk, ["tickets": .string("TT-3367")], expected: ["tickets": .string("TT-3365, TT-3367")], by: agent,
            workflow: choice)
        let doc = TrackerFormat.parse(read(file))
        XCTAssertEqual(doc.fields["tickets"], "TT-3367")
        XCTAssertEqual(doc.entries.last?.author, "note")
        // A task has none of them.
        let ofTask = await refusal { try await self.setFields(desk, ["tickets": .string("x")], number: 2, workflow: choice) }
        XCTAssertEqual(ofTask, .badField(number: 2, key: "tickets", declared: []))
        // Closed, its row keeps them, and the archive's search finds it.
        let closed = try await desk.apply(.setStatus(number: 1, status: .done, workflow: choice))
        XCTAssertEqual(closed.archive?.row(1)?.fields, ["tickets": "TT-3367", "day": "2026-12-23"])
        XCTAssertEqual(
            closed.archive?.search("3367", limit: nil) { _ in choice.workflow.epicFields }.map(\.number), [1])
        let late = await refusal { try await self.setFields(desk, ["tickets": .null], workflow: choice) }
        XCTAssertEqual(late, .archived(1))
    }

    /// A field of the owner's alone is a session's to ask for, not to set.
    func testAnOwnersFieldIsRefusedToASession() async throws {
        let desk = try await createdDesk()
        let owned = TrackerTypedProject.postFile.replacingOccurrences(
            of: "About a post.\n", with: "About a post.\n\n### Day {field: day, date, owner}\n")
        let choice = try postChoice(owned)
        let file = try await postTask(desk, choice)
        let agent = TrackerAgent(holder: "claude s1", author: "session s1")
        let refused = await refusal {
            try await self.setFields(desk, ["day": .string("2026-12-23")], by: agent, workflow: choice)
        }
        XCTAssertEqual(refused, .fieldOwnerOnly(number: 1, name: "Day"))
        _ = try await setFields(desk, ["day": .string("2026-12-23")], workflow: choice)
        XCTAssertEqual(TrackerFormat.parse(read(file)).value("field.day"), "2026-12-23")
    }
}
