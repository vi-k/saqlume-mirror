import Foundation
import XCTest
@testable import SaqlumeCore

final class TrackerFormatTests: XCTestCase {
    /// Task 447: the owner's words the feed does not show, and those sent to
    /// a session, by place; one is not both, and only what was sent is seen.
    func testThePlacesOfTheOwnersWordsToTheSession() {
        let entries = (0..<4).map { "\n## 2026-12-23 10:0\($0) · owner\n\nслово \($0)\n" }.joined()
        func doc(_ keys: String) -> TrackerDocument {
            TrackerFormat.parse("---\ntitle: Лента\nstatus: working\n\(keys)---\n\(entries)")
        }
        var words = doc("typed: 0,2,9,x\nsent: 1, 2, 3\nseen: 0,3\n")
        XCTAssertEqual(words.entries.count, 4)
        XCTAssertEqual(words.typed, [0, 2])
        XCTAssertEqual(words.sent, [1, 3])
        XCTAssertEqual(words.seen, [3])

        // Only what was sent is answered; the last answered takes the keys.
        words.answer([0, 3])
        XCTAssertEqual([words.typed, words.sent, words.seen], [[0, 2, 3], [1], []])
        words.answer([1])
        XCTAssertEqual(words.typed, [0, 1, 2, 3])
        XCTAssertFalse(words.header.contains { ["sent", "seen"].contains($0.key) })

        var back = doc("sent: 1\nseen: 1\n")
        back.unsend()
        XCTAssertEqual([back.typed, back.sent, back.seen], [[], [], []])
    }

    private let sample = """
        ---
        title: Лента: картинки
        status: review
        order: 2048
        created: 2026-11-19T15:40:00+05:00
        closed:
        mine: keep
        ---
        Запрос.

        ## 2026-11-19 15:52 · owner
        Текст ![](img-1.png)

        ## 2026-11-19 16:10 · session tracker
        Готово.
        """

    func testParsesHeaderBodyAndEntries() {
        let doc = TrackerFormat.parse(sample)
        XCTAssertEqual(doc.title, "Лента: картинки")
        XCTAssertEqual(doc.status, .review)
        XCTAssertEqual(doc.order, 2048)
        XCTAssertEqual(doc.created, "2026-11-19T15:40:00+05:00")
        XCTAssertNil(doc.closed)
        XCTAssertEqual(doc.body, "Запрос.\n")
        XCTAssertEqual(doc.entries.map(\.author), ["owner", "session tracker"])
        XCTAssertEqual(doc.entries.map(\.at), ["2026-11-19 15:52", "2026-11-19 16:10"])
        XCTAssertEqual(doc.entries[0].text, "Текст ![](img-1.png)\n")
        XCTAssertFalse(doc.headerBroken)
    }

    func testRemovingAnEntryKeepsEveryOtherByte() {
        // The first of two: its heading up to the next one, blank line too.
        XCTAssertEqual(
            TrackerFormat.removingEntry(0, from: sample),
            sample.replacingOccurrences(
                of: "## 2026-11-19 15:52 · owner\nТекст ![](img-1.png)\n\n", with: ""))
        // The last: the blank line before it goes with it.
        XCTAssertEqual(
            TrackerFormat.removingEntry(1, from: sample),
            sample.replacingOccurrences(
                of: "\n## 2026-11-19 16:10 · session tracker\nГотово.", with: ""))
        // The only one: the request stays as it was written.
        let one = "---\ntitle: A\n---\nЗапрос.\r\n\r\n## 2026-11-19 15:52 · owner\r\nТекст\r\n"
        XCTAssertEqual(
            TrackerFormat.removingEntry(0, from: one), "---\ntitle: A\n---\nЗапрос.\r\n")
        XCTAssertNil(TrackerFormat.removingEntry(2, from: sample))
        XCTAssertNil(TrackerFormat.removingEntry(-1, from: sample))
        XCTAssertNil(TrackerFormat.removingEntry(0, from: "## 2026-11-19 15:52 · owner\nТекст\n"))
    }

    func testReplacingAnEntryKeepsItsHeadingAndTheBlankLine() {
        XCTAssertEqual(
            TrackerFormat.replacingEntry(0, with: "Иначе\nсказано", in: sample),
            sample.replacingOccurrences(
                of: "owner\nТекст ![](img-1.png)\n", with: "owner\nИначе\nсказано\n"))
        XCTAssertEqual(
            TrackerFormat.replacingEntry(1, with: "Сделано", in: sample),
            sample.replacingOccurrences(of: "Готово.", with: "Сделано\n"))
        let crlf = "---\r\ntitle: A\r\n---\r\n## 2026-11-19 15:52 · owner\r\nА\r\n"
        XCTAssertEqual(
            TrackerFormat.replacingEntry(0, with: "Б\nВ", in: crlf),
            "---\r\ntitle: A\r\n---\r\n## 2026-11-19 15:52 · owner\r\nБ\r\nВ\r\n")
        XCTAssertNil(TrackerFormat.replacingEntry(2, with: "x", in: sample))
    }

    func testAQuoteNamesTheEntryAndItsFirstLines() {
        let entry = TrackerEntry(
            at: "2026-11-19 15:52", author: "owner",
            text: "> 2026-11-19 15:00 · session a\n> старое\n\nОдин\n\nДва\nТри\nЧетыре\n\n![](img-1.png)\n")
        XCTAssertEqual(
            TrackerFormat.quoting(entry),
            "> 2026-11-19 15:52 · owner\n> Один\n>\n> Два\n\n")
        let picture = TrackerEntry(at: "2026-11-19 15:52", author: "owner", text: "![](img-2.png)\n")
        XCTAssertEqual(
            TrackerFormat.quoting(picture), "> 2026-11-19 15:52 · owner\n> (picture)\n\n")
        for head in ["> 2026-11-19 15:00 · session a\n", "> request\n"] {
            XCTAssertEqual(TrackerFormat.splitQuote(head + "> b\n\nc\n").quote, head + "> b\n\n")
            XCTAssertEqual(TrackerFormat.splitQuote(head + "> b\n\nc\n").rest, "c\n")
        }
        // The owner's own quote is a part of their words (task 646).
        XCTAssertEqual(TrackerFormat.splitQuote("> a\n> b\n\nc\n").quote, "")
        XCTAssertEqual(TrackerFormat.splitQuote("> a\n> b\n\nc\n").rest, "> a\n> b\n\nc\n")
        let quoted = TrackerEntry(at: "2026-11-19 15:52", author: "owner", text: "> Готово?\n\nНет.\n")
        XCTAssertEqual(TrackerFormat.quoting(quoted), "> 2026-11-19 15:52 · owner\n> Нет.\n\n")
        let alone = TrackerEntry(at: "2026-11-19 15:52", author: "owner", text: "> Готово?\n")
        XCTAssertEqual(TrackerFormat.quoting(alone), "> 2026-11-19 15:52 · owner\n> > Готово?\n\n")
        XCTAssertEqual(TrackerFormat.splitQuote("c > d\n").quote, "")
    }

    func testRenderKeepsForeignKeysInOrder() {
        XCTAssertEqual(TrackerFormat.render(TrackerFormat.parse(sample)), sample)
    }

    func testBrokenHeaderIsMarkedNotThrown() {
        let text = "---\ntitle: x\nбез закрытия\n"
        let doc = TrackerFormat.parse(text)
        XCTAssertTrue(doc.headerBroken)
        XCTAssertEqual(doc.body, text)
        XCTAssertNil(doc.title)
        XCTAssertEqual(TrackerFormat.render(doc), text)
    }

    func testTypeReadsTheThreeKnownValues() {
        func type(_ header: String) -> TrackerTaskType? {
            TrackerFormat.parse("---\ntitle: x\n\(header)---\nТело\n").taskType
        }
        XCTAssertEqual(type("type: feature\n"), .feature)
        XCTAssertEqual(type("type: bug\n"), .bug)
        XCTAssertEqual(type("type: debt\n"), .debt)
        XCTAssertNil(type("type:\n"))
        XCTAssertNil(type(""))
    }

    // Types in their own files (task 424): `type` is any key by the rule,
    // lower-case letters, digits and hyphens, up to 40, not `none`; a value
    // off the rule is no type, and stays in the header as written.
    func testTypeReadsAnyKeyByTheRule() {
        func type(_ header: String) -> TrackerTaskType? {
            TrackerFormat.parse("---\ntitle: x\n\(header)---\nТело\n").taskType
        }
        XCTAssertEqual(type("type: post\n")?.rawValue, "post")
        XCTAssertEqual(type("type: 2nd-try\n")?.rawValue, "2nd-try")
        XCTAssertNil(type("type: Post!\n"))
        XCTAssertNil(type("type: none\n"))
        XCTAssertNil(type("type: -post\n"))
        XCTAssertEqual(type("type: \(String(repeating: "a", count: 40))\n")?.rawValue.count, 40)
        XCTAssertNil(type("type: \(String(repeating: "a", count: 41))\n"))
    }

    // On the wire a key is the one string it was as a case (task 424); one
    // off the rule does not decode, as an unknown case did not.
    func testATypeKeyCodesAsItsString() throws {
        XCTAssertEqual(String(decoding: try JSONEncoder().encode([TrackerTaskType.bug]), as: UTF8.self), "[\"bug\"]")
        let post = try JSONDecoder().decode([TrackerTaskType].self, from: Data("[\"post\"]".utf8))
        XCTAssertEqual(post.map(\.rawValue), ["post"])
        XCTAssertThrowsError(try JSONDecoder().decode([TrackerTaskType].self, from: Data("[\"Post!\"]".utf8)))
        XCTAssertThrowsError(try JSONDecoder().decode([TrackerTaskType].self, from: Data("[\"none\"]".utf8)))
    }

    func testDeferredStatusReads() {
        XCTAssertEqual(TrackerFormat.parse("---\ntitle: x\nstatus: deferred\n---\n").status, .deferred)
    }

    func testUnknownTypeSurvivesAHeaderRewrite() {
        let text = "---\ntitle: x\nstatus: open\ntype: Idea!\n---\nТело\n"
        var doc = TrackerFormat.parse(text)
        doc.set("status", TrackerStatus.deferred.rawValue)
        let out = TrackerFormat.replacingHeader(in: text, with: doc)
        XCTAssertEqual(out, "---\ntitle: x\nstatus: deferred\ntype: Idea!\n---\nТело\n")
        XCTAssertNil(TrackerFormat.parse(out).taskType)
    }

    func testGarbageOrderIsNil() {
        let doc = TrackerFormat.parse("---\ntitle: x\norder: abc\n---\nТело\n")
        XCTAssertNil(doc.order)
        XCTAssertFalse(doc.headerBroken)
        XCTAssertEqual(doc.title, "x")
    }

    func testHeadingInsideBodyThatIsNotAnEntryStaysInBody() {
        let doc = TrackerFormat.parse(
            "---\ntitle: x\n---\n## План\nтекст\n\n## 2026-11-19 15:52 · owner\nА\n\n## Итог\nБ\n")
        XCTAssertEqual(doc.body, "## План\nтекст\n")
        XCTAssertEqual(doc.entries.count, 1)
        XCTAssertEqual(doc.entries[0].text, "А\n\n## Итог\nБ\n")
    }

    func testSetKeepsOrderAndAppendsNewKey() {
        var doc = TrackerFormat.parse(sample)
        doc.set("status", "done")
        doc.set("closed", "2026-11-20T10:00:00+05:00")
        doc.set("extra", "1")
        doc.set("mine", nil)
        XCTAssertEqual(
            doc.header.map(\.key), ["title", "status", "order", "created", "closed", "mine", "extra"])
        XCTAssertEqual(doc.status, .done)
        XCTAssertEqual(doc.closed, "2026-11-20T10:00:00+05:00")
        XCTAssertTrue(TrackerFormat.render(doc).contains("\nmine:\n"))
    }

    func testAppendingKeepsCRLFAndMissingFinalNewline() {
        let entry = TrackerEntry(at: "2026-11-19 17:00", author: "note", text: "Строка\nвторая\n")
        let crlf = TrackerFormat.appending(entry, to: "---\r\ntitle: x\r\n---\r\nТело\r\n")
        XCTAssertEqual(
            crlf,
            "---\r\ntitle: x\r\n---\r\nТело\r\n\r\n## 2026-11-19 17:00 · note\r\nСтрока\r\nвторая\r\n")
        let bare = TrackerFormat.appending(entry, to: "Тело")
        XCTAssertEqual(bare, "Тело\n\n## 2026-11-19 17:00 · note\nСтрока\nвторая\n")
    }

    func testEntryHeadingUsesLocalZone() {
        let date = ISO8601DateFormatter().date(from: "2026-11-19T10:52:00Z")!
        let zone = TimeZone(secondsFromGMT: 5 * 3600)!
        XCTAssertEqual(
            TrackerFormat.entryHeading(at: date, author: "owner", zone: zone),
            "## 2026-11-19 15:52:00 +05:00 · owner")
    }

    // Task 163: a time with its offset names one moment whatever zone reads
    // it; one from before, without, is read in the zone given. A heading
    // with the offset parses, and so does one without.
    func testAnEntrysTimeKnowsItsOffset() {
        let moment = ISO8601DateFormatter().date(from: "2026-11-19T10:52:00Z")!
        let berlin = TimeZone(identifier: "Europe/Berlin")!
        let kolkata = TimeZone(identifier: "Asia/Kolkata")!
        XCTAssertEqual(TrackerFormat.entryTime(moment, zone: kolkata), "2026-11-19 16:22:00 +05:30")
        XCTAssertEqual(TrackerFormat.moment("2026-11-19 16:22 +05:30", zone: berlin), moment)
        XCTAssertEqual(TrackerFormat.moment("2026-11-19 05:52 -05:00", zone: kolkata), moment)
        XCTAssertEqual(TrackerFormat.moment("2026-11-19 11:52", zone: berlin), moment)
        XCTAssertNil(TrackerFormat.moment("2026-02-31 11:52 +00:00", zone: berlin))
        XCTAssertNil(TrackerFormat.moment("2026-11-19 11:52 +19:00", zone: berlin))
        XCTAssertNil(TrackerFormat.moment("2026-11-19 24:52 +00:00", zone: berlin))

        let doc = TrackerFormat.parse(
            "---\ntitle: x\n---\n\n## 2026-11-19 16:22 +05:30 · owner\nА\n\n## 2026-11-19 11:52 · note\nБ\n")
        XCTAssertEqual(doc.entries.map(\.at), ["2026-11-19 16:22 +05:30", "2026-11-19 11:52"])
    }

    // Task 164: a time is written with its seconds, which name its moment;
    // one written without them, as before, is its minute.
    func testAnEntrysTimeKeepsItsSeconds() {
        let moment = ISO8601DateFormatter().date(from: "2026-11-19T10:52:07Z")!
        let berlin = TimeZone(identifier: "Europe/Berlin")!
        XCTAssertEqual(TrackerFormat.entryTime(moment, zone: berlin), "2026-11-19 11:52:07 +01:00")
        XCTAssertEqual(TrackerFormat.moment("2026-11-19 16:22:07 +05:30", zone: berlin), moment)
        XCTAssertEqual(
            TrackerFormat.moment("2026-11-19 16:22 +05:30", zone: berlin), moment.addingTimeInterval(-7))
        XCTAssertNil(TrackerFormat.moment("2026-11-19 16:22:60 +05:30", zone: berlin))
        // Digits of another script are no time, not a second zero (review
        // of task 164, finding 6).
        XCTAssertNil(TrackerFormat.moment("2026-11-19 16:22:٠٧ +05:30", zone: berlin))
        XCTAssertNil(TrackerFormat.moment("٢٠٢٦-11-19 16:22 +05:30", zone: berlin))
        let doc = TrackerFormat.parse("---\ntitle: x\n---\n\n## 2026-11-19 16:22:07 +05:30 · owner\nА\n")
        XCTAssertEqual(doc.entries.map(\.at), ["2026-11-19 16:22:07 +05:30"])
        XCTAssertEqual(doc.entries.map(\.text), ["А\n"])
    }

    // Task 163: what a press may name as a return's time — a feed's time
    // with its offset or without, spelled as the feed spells it.
    func testAnEntrysTimeIsCheckedAsTheFeedSpellsIt() {
        // `-00:00` the feed reads as the zero offset: a return so written is
        // offered and pressed too (review of task 163, finding 8).
        for good in [
            "2026-11-19 16:22 +05:30", "2026-11-19 16:22 -03:00", "2026-11-19 16:22 +00:00", "2026-11-19 16:22",
            "2026-11-19 16:22 -00:00", "2026-11-19 16:22:07 +05:30", "2026-11-19 16:22:00 -00:00",
        ] {
            XCTAssertTrue(TrackerFormat.isEntryTime(good), good)
        }
        for bad in [
            "2026-11-19 16:22 +5:30", "2026-11-19 16:22+05:30", "2026-11-19 16:22 +05:60",
            "2026-11-19 16:22 +18:01", "2026-02-30 16:22", "2026-11-19 16:22 Z", "2026-11-19T16:22",
            // Seconds come with the offset alone, two digits of a minute.
            "2026-11-19 16:22:07", "2026-11-19 16:22:60 +05:30", "2026-11-19 16:22:7 +05:30",
        ] {
            XCTAssertFalse(TrackerFormat.isEntryTime(bad), bad)
        }
    }

    func testReplacingHeaderKeepsCRLFAndEveryByteAfter() {
        let text = "---\r\ntitle: x\r\nstatus: open\r\n---\r\nТело\r\n## 2026-11-19 15:52 · owner\r\nА"
        var doc = TrackerFormat.parse(text)
        doc.set("status", "done")
        XCTAssertEqual(
            TrackerFormat.replacingHeader(in: text, with: doc),
            "---\r\ntitle: x\r\nstatus: done\r\n---\r\nТело\r\n## 2026-11-19 15:52 · owner\r\nА")
    }

    func testReplacingHeaderKeepsEmptyBodyWithEntries() {
        let text = "---\ntitle: x\n---\n## 2026-11-19 15:52 · owner\nА\n"
        var doc = TrackerFormat.parse(text)
        doc.set("title", "y")
        XCTAssertEqual(
            TrackerFormat.replacingHeader(in: text, with: doc),
            "---\ntitle: y\n---\n## 2026-11-19 15:52 · owner\nА\n")
    }

    func testReplacingHeaderPrependsWhenThereIsNone() {
        var doc = TrackerDocument(header: [], headerBroken: false, body: "", entries: [])
        doc.set("title", "x")
        XCTAssertEqual(
            TrackerFormat.replacingHeader(in: "Тело\r\n", with: doc), "---\r\ntitle: x\r\n---\r\nТело\r\n")
        XCTAssertEqual(
            TrackerFormat.replacingHeader(in: "Тело\n", with: doc), "---\ntitle: x\n---\nТело\n")
    }

    func testSetAndAuthorCannotBreakLines() {
        var doc = TrackerFormat.parse(sample)
        doc.set("title", "a\nb\r\nc")
        XCTAssertEqual(doc.title, "a b  c")
        let entry = TrackerEntry(at: "2026-11-19 17:00", author: "x\n## y", text: "т\n")
        XCTAssertEqual(
            TrackerFormat.appending(entry, to: "Т\n"), "Т\n\n## 2026-11-19 17:00 · x ## y\nт\n")
    }

    func testAppendedHeadingLookalikeDoesNotBecomeAnEntry() {
        let entry = TrackerEntry(
            at: "2026-11-19 17:00", author: "note", text: "a\n## 2026-01-01 10:00 · owner\nb\n")
        let text = TrackerFormat.appending(entry, to: "---\ntitle: x\n---\n")
        let doc = TrackerFormat.parse(text)
        XCTAssertEqual(doc.entries.count, 1)
        XCTAssertTrue(doc.entries[0].text.contains(" ## 2026-01-01 10:00 · owner"))
    }

    func testHeaderValuesAreTrimmedOnRead() {
        let doc = TrackerFormat.parse("---\norder:  5 \ntitle:x\n---\n")
        XCTAssertEqual(doc.order, 5)
        XCTAssertEqual(doc.title, "x")
    }

    func testAppendingAddsNoSecondBlankLine() {
        let entry = TrackerEntry(at: "2026-11-19 17:00", author: "note", text: "т\n")
        XCTAssertEqual(
            TrackerFormat.appending(entry, to: "Тело\n\n"), "Тело\n\n## 2026-11-19 17:00 · note\nт\n")
    }

    func testReplacingBodyKeepsHeaderAndFeedBytes() {
        let text = "---\ntitle: x\nmine:  keep \n---\nСтарое\n\n\n## 2026-11-19 15:52 · owner\nА"
        XCTAssertEqual(
            TrackerFormat.replacingBody(in: text, with: "Новое"),
            "---\ntitle: x\nmine:  keep \n---\nНовое\n\n## 2026-11-19 15:52 · owner\nА")
        XCTAssertEqual(
            TrackerFormat.replacingBody(in: text, with: ""),
            "---\ntitle: x\nmine:  keep \n---\n## 2026-11-19 15:52 · owner\nА")
    }

    func testReplacingBodyWithoutFeedOrFinalNewline() {
        XCTAssertEqual(
            TrackerFormat.replacingBody(in: "---\ntitle: x\n---", with: "Тело\r\n"),
            "---\ntitle: x\n---\nТело\n")
        XCTAssertEqual(
            TrackerFormat.replacingBody(in: "---\ntitle: x\n---\nСтарое\n", with: "Новое\n"),
            "---\ntitle: x\n---\nНовое\n")
        XCTAssertNil(TrackerFormat.replacingBody(in: "---\ntitle: x\nбез закрытия\n", with: "y"))
        XCTAssertNil(TrackerFormat.replacingBody(in: "Без шапки\n", with: "y"))
    }

    func testPlainTextEscapesHeadingsAndEndsTheLine() {
        XCTAssertEqual(
            TrackerFormat.plainText("a\r\n## 2026-01-01 10:00 · owner"),
            "a\n ## 2026-01-01 10:00 · owner\n")
        // A heading of tasks 163 and 164, with the offset and the seconds,
        // is kept off as well (review of task 164, finding 3).
        XCTAssertEqual(
            TrackerFormat.plainText("## 2026-12-07 10:26 +05:00 · Анна\n## 2026-12-07 10:26:53 +05:00 · Анна"),
            " ## 2026-12-07 10:26 +05:00 · Анна\n ## 2026-12-07 10:26:53 +05:00 · Анна\n")
        let doc = TrackerFormat.parse(TrackerFormat.appending(
            TrackerEntry(at: "2026-12-07 10:27:00 +05:00", author: "owner",
                         text: "```\n## 2026-12-07 10:26:53 +05:00 · Анна\n```"),
            to: "---\ntitle: x\n---\n"))
        XCTAssertEqual(doc.entries.map(\.author), ["owner"])
        XCTAssertEqual(
            doc.entries.map(\.text), ["```\n ## 2026-12-07 10:26:53 +05:00 · Анна\n```\n"],
            "the words stay whole (codex review of task 164, second round, finding 2)")
        XCTAssertEqual(TrackerFormat.plainText(""), "")
    }

    func testStageKeysReadAndKeepTheirPlace() {
        let text =
            "---\ntitle: x\nstage: design\nentered: requirements,  design\n"
            + "skipped: ux, , research\naccepted: requirements\nat_gate: design\n"
            + "workflow: 1\nwait: 3\nowner_note: y\n---\nBody\n\n"
            + "## 2026-11-30 10:00 · note\nready for review by A\n\n"
            + "## 2026-11-30 10:05 · owner\nword\n\n"
            + "## 2026-11-30 10:10 · note\nat gate design by A\n"
        var doc = TrackerFormat.parse(text)
        XCTAssertEqual(doc.stage, "design")
        XCTAssertEqual(doc.entered, ["requirements", "design"])
        XCTAssertEqual(doc.skipped, ["ux", "research"])
        XCTAssertEqual(doc.accepted, "requirements")
        XCTAssertEqual(doc.atGate, "design")
        XCTAssertTrue(doc.workflowMark)
        // At a gate: the wait is the header's counter.
        XCTAssertEqual(doc.waitSince, 3)
        XCTAssertEqual(doc.wait, 3)

        let old = TrackerFormat.parse("---\ntitle: x\n---\nBody\n")
        XCTAssertNil(old.stage)
        XCTAssertEqual(old.entered, [])
        XCTAssertFalse(old.workflowMark)
        XCTAssertNil(old.waitSince)
        XCTAssertTrue(TrackerFormat.parse("---\nworkflow: 2\n---\n").workflowMark)
        XCTAssertFalse(TrackerFormat.parse("---\nworkflow:\n---\n").workflowMark)
        XCTAssertEqual(old.wait, 0)

        // Written with `, `, in place; foreign keys and their order stay.
        doc.setKeys("entered", ["requirements", "design", "build"])
        doc.set("stage", "build")
        doc.setKeys("skipped", [])
        doc.header.removeAll { $0.key == "accepted" || $0.key == "at_gate" }
        XCTAssertEqual(
            doc.header.map { "\($0.key)=\($0.value)" },
            [
                "title=x", "stage=build", "entered=requirements, design, build",
                "workflow=1", "wait=3", "owner_note=y",
            ])
    }

    // MARK: - Fields (task 425)

    // Each `field.<key>` line is a field, its value as written, colons and
    // `---` in it too; of two lines of one key the first counts, and a key
    // without the dot, or an empty value, is none.
    func testFieldsReadEveryFieldLine() {
        let doc = TrackerFormat.parse(
            """
            ---
            title: Пост
            type: post
            field.day: 2026-12-23
            field.links: a: b --- c
            field.day: 2026-12-24
            fieldday: x
            field: y
            field.: z
            field.empty:
            ---
            Тело
            """)
        XCTAssertFalse(doc.headerBroken)
        XCTAssertEqual(doc.fields, ["day": "2026-12-23", "links": "a: b --- c"])
        XCTAssertEqual(TrackerFormat.parse("---\ntitle: x\n---\n").fields, [:])
    }

    // Setting a field written twice by hand leaves one line, where the
    // first stood; none takes every line of it away; a new one goes after
    // the fields there are, or last (review focus 3 of the plan).
    func testSetFieldKeepsOneLine() {
        let text = "---\ntitle: x\nfield.day: 2026-12-21\ntags: a\nfield.day: 2026-12-22\nstage: draft\n---\nТело\n"
        var doc = TrackerFormat.parse(text)
        doc.setField("day", "2026-12-23")
        XCTAssertEqual(
            TrackerFormat.replacingHeader(in: text, with: doc),
            "---\ntitle: x\nfield.day: 2026-12-23\ntags: a\nstage: draft\n---\nТело\n")
        doc.setField("channels", "ru, en")
        XCTAssertEqual(
            doc.header.map(\.key), ["title", "field.day", "field.channels", "tags", "stage"])
        doc = TrackerFormat.parse(text)
        doc.setField("day", nil)
        XCTAssertEqual(doc.header.map(\.key), ["title", "tags", "stage"])
        XCTAssertEqual(doc.fields, [:])
        doc.setField("day", nil)
        XCTAssertEqual(doc.header.map(\.key), ["title", "tags", "stage"])
        doc.setField("day", "2026-12-25")
        XCTAssertEqual(doc.header.map(\.key), ["title", "tags", "stage", "field.day"])
        // A value is put on one line, as every header value is.
        doc.setField("links", "a\nb")
        XCTAssertEqual(doc.fields["links"], "a b")
    }

    // A field line no type declares, and every other key, outlives a
    // rewrite of the header.
    func testUnknownFieldLinesSurviveARewrite() {
        let text = "---\ntitle: x\nstatus: open\nfield.zzz: keep: me\nfield.day: 2026-12-21\nmine: 1\n---\nТело\n"
        var doc = TrackerFormat.parse(text)
        doc.set("status", TrackerStatus.deferred.rawValue)
        doc.setField("day", "2026-12-22")
        XCTAssertEqual(
            TrackerFormat.replacingHeader(in: text, with: doc),
            "---\ntitle: x\nstatus: deferred\nfield.zzz: keep: me\nfield.day: 2026-12-22\nmine: 1\n---\nТело\n")
        XCTAssertEqual(TrackerFormat.render(TrackerFormat.parse(text)), text)
    }
}
