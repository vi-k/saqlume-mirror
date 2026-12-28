#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import XCTest
@testable import SaqlumeCore

/// What a session says about its own work through `set_summary`: kept by
/// session, shown on its row at once and every cycle after, and still there
/// when the helper restarts.
final class SessionSummaryTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let sessionA = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"

    // MARK: - The answer as written

    /// An answer keeps its lines as the agent wrote them: Markdown reads its
    /// indents and spaces. The owner's word of 2026-11-10, «предел подними»,
    /// and the text view of `docs/records/2026-11-10-md-grid-design.md`.
    func testAnAnswerKeepsItsLinesAsWritten() {
        let text = "\n\n- пункт\n  - вложенный\n\n```\nif a {\n    b()\n}\n```\nстрока  \nдальше\n\n\n\nконец\n\n"
        XCTAssertEqual(
            SessionSummary.answerText(text),
            "- пункт\n  - вложенный\n\n```\nif a {\n    b()\n}\n```\nстрока  \nдальше\n\n\n\nконец"
        )
    }

    func testAnAnswerLosesControlCharactersButTabs() {
        XCTAssertEqual(SessionSummary.answerText("a\u{1B}[31mb\tc\r\nd"), "a[31mb\tc\nd")
    }

    /// U+200D joins the parts of an emoji and U+200C keeps the letters of a
    /// Persian word apart: without them an emoji fell into two (task 502).
    /// The other characters of format go, those that turn the way of the
    /// text among them.
    func testJoinersStayInAnAnswerAndInALine() {
        let said = "готово \u{1F469}\u{200D}\u{1F4BB} \u{1F937}\u{200D}\u{2642}\u{FE0F} می\u{200C}روم"
        XCTAssertEqual(SessionSummary.answerText(said), said)
        XCTAssertEqual(SessionSummary.line(said), said)
        XCTAssertEqual(SessionSummary.askText(said), said)
        XCTAssertEqual(DarwinClaudeJobReader.detail(said), said)
        XCTAssertEqual(SessionSummary.answerText("a\u{202E}b\u{200B}c\u{FEFF}"), "abc")
        XCTAssertEqual(SessionSummary.line("a\u{202E}b"), "a b")
    }

    /// Joiners with nothing to join are no words.
    func testJoinersAloneAreNothing() {
        XCTAssertNil(SessionSummary.answerText("\u{200D}\n \u{200C}\n"))
        XCTAssertNil(SessionSummary.line(" \u{200D}\u{200C} "))
        XCTAssertNil(DarwinClaudeJobReader.detail("\u{200D}"))
        XCTAssertEqual(SessionSummary.answerText("\u{200D}\nслово\n\u{200C}"), "слово")
    }

    /// What the window may answer for is shown whole, and a joiner is not
    /// seen: an address with one is not answered from the window.
    func testWhatHidesAJoinerIsNotShownWhole() {
        XCTAssertTrue(PermissionGuard.isShownWhole("https://example.com"))
        XCTAssertFalse(PermissionGuard.isShownWhole("https://exam\u{200D}ple.com"))
    }

    func testAnAnswerIsCutPastTwentyThousand() throws {
        let long = String(repeating: "я", count: 20_001)
        let cut = try XCTUnwrap(SessionSummary.answerText(long))
        XCTAssertEqual(cut.count, 20_000)
        XCTAssertTrue(cut.hasSuffix("…"))
        XCTAssertEqual(SessionSummary.answerText(String(repeating: "я", count: 20_000))?.count, 20_000)
    }

    /// The summary's answer takes the text right before the turn's last
    /// when it is the longer, as the page shows it white: «последний всегда
    /// белый. если перед ним ответ больше его по длине, то тоже белый» (the
    /// owner on the trial of task 340). Not when it says the same, is the
    /// shorter, or a question or an error stands after it; only the last
    /// text before the answer, whatever came before it.
    func testTheTextBeforeTheAnswerIsTakenWhenItIsTheLonger() {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        func entry(_ kind: ConversationEntryKind, _ text: String) -> ConversationEntry {
            ConversationEntry(kind: kind, text: text, at: at)
        }
        let long = "Сделал оба варианта и сравнил: второй вдвое быстрее."
        XCTAssertEqual(
            LiveHelperDaemon.textsBefore("Жду решения.", in: [entry(.aside, "Читаю."), entry(.aside, long)]),
            [long]
        )
        XCTAssertEqual(
            LiveHelperDaemon.textsBefore(
                "Жду решения.", in: [entry(.aside, long), entry(.aside, "Читаю."), entry(.now, "жду")]
            ),
            [],
            "the shorter last text before it"
        )
        XCTAssertEqual(LiveHelperDaemon.textsBefore("Жду.", in: [entry(.interim, long)]), [long])
        XCTAssertEqual(LiveHelperDaemon.textsBefore(long, in: [entry(.aside, long)]), [], "the same")
        XCTAssertEqual(LiveHelperDaemon.textsBefore(long, in: [entry(.aside, "Читаю.")]), [], "shorter")
        XCTAssertEqual(
            LiveHelperDaemon.textsBefore("Жду.", in: [entry(.aside, long), entry(.question, "Как?")]), []
        )
        XCTAssertEqual(
            LiveHelperDaemon.textsBefore("Жду.", in: [entry(.aside, long), entry(.failure, "API Error")]), []
        )
        XCTAssertEqual(LiveHelperDaemon.textsBefore("Жду.", in: []), [])
    }

    func testTheOwnersMessageIsStillFolded() {
        XCTAssertEqual(SessionSummary.askText("a   b\n  c"), "a b\nc")
    }

    // MARK: - The book

    func testABookOnDiskIsReadAgainAndForgetsWhatNobodyRenewed() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("summaries-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("summaries.json")

        let book = SessionSummaryBook(url: url, now: Self.now)
        try book.set(vendor: .claude, sessionID: "AAA", overall: "Чиню панель", now: nil, at: Self.now)
        try book.set(
            vendor: .codex, sessionID: "bbb", overall: nil, now: "читаю тесты",
            at: Self.now.addingTimeInterval(-4 * 24 * 3600)
        )

        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        let again = SessionSummaryBook(url: url, now: Self.now)
        XCTAssertEqual(
            again.summary(vendor: .claude, ids: [nil, "aaa"]),
            SessionSummary(overall: "Чиню панель", now: nil, at: Self.now, overallAt: Self.now)
        )
        XCTAssertNil(again.summary(vendor: .codex, ids: ["bbb"]), "four days without a word is forgotten")
        XCTAssertNil(again.summary(vendor: .codex, ids: ["aaa"]), "a session is its vendor and its id")
    }

    func testALineLeftOutKeepsWhatWasSaid() throws {
        let book = SessionSummaryBook(url: nil)
        try book.set(vendor: .claude, sessionID: "a", overall: "Чиню панель", now: "читаю код", at: Self.now)

        let later = Self.now.addingTimeInterval(60)
        let summary = try book.set(vendor: .claude, sessionID: "a", overall: nil, now: "пишу тест", at: later)

        // Each line keeps the moment it was said: «время сообщений! добавь
        // отдельной колонкой справа».
        XCTAssertEqual(summary, SessionSummary(
            overall: "Чиню панель", now: "пишу тест", at: later, overallAt: Self.now, nowAt: later
        ))
    }

    /// The ways a session offers the owner to go on: «сделать свои
    /// promptSuggestion через set_summary», «можно предложить несколько
    /// вариантов» (the owner, 2026-11-12). Kept through the session's other
    /// words and its answer, replaced by the next ones, taken away by an
    /// empty list and by the owner's next message: they answered the turn he
    /// ended.
    func testSuggestionsStandUntilTheOwnersNextMessage() throws {
        let book = SessionSummaryBook(url: nil)
        let ways = ["собери и покажи", "прогони проверку"]
        let given = try book.set(
            vendor: .claude, sessionID: "a", overall: "Чиню панель", now: nil, suggestions: ways, at: Self.now
        )
        XCTAssertEqual(given.suggestions, ways)
        XCTAssertEqual(given.suggestionsAt, Self.now)

        let later = Self.now.addingTimeInterval(60)
        let step = try book.set(vendor: .claude, sessionID: "a", overall: nil, now: "жду", at: later)
        XCTAssertEqual(step.suggestions, ways, "a line left out keeps them")
        XCTAssertEqual(step.suggestionsAt, Self.now, "and their moment")
        let answered = book.setAnswer(vendor: .claude, sessionID: "a", answer: "Готово.", at: later)
        XCTAssertEqual(answered.suggestions, ways, "the agent's answer keeps them")

        let other = try book.set(
            vendor: .claude, sessionID: "a", overall: nil, now: nil, suggestions: ["влей"], at: later
        )
        XCTAssertEqual(other.suggestions, ["влей"], "the next ones replace them")
        XCTAssertEqual(other.suggestionsAt, later)
        let none = try book.set(vendor: .claude, sessionID: "a", overall: nil, now: nil, suggestions: [], at: later)
        XCTAssertNil(none.suggestions, "an empty list takes them away")
        XCTAssertNil(none.suggestionsAt)

        try book.set(vendor: .claude, sessionID: "a", overall: nil, now: nil, suggestions: ways, at: later)
        let asked = book.setAsk(vendor: .claude, sessionID: "a", ask: "собери и покажи, но без тестов", at: later)
        XCTAssertNil(asked.suggestions, "the owner's next message clears them")
        XCTAssertEqual(asked.overall, "Чиню панель")
    }

    /// «в подсказках нужно сделать рекомендуемые. агент сам отмечает
    /// рекомендуемые» (the owner in TODO.md, 2026-11-13). The marks go with
    /// the ways they mark: given with them, kept through the session's other
    /// words, replaced with them and cleared by the owner's next message. A
    /// mark on no way is not kept.
    func testRecommendedWaysStandWithTheirWays() throws {
        let book = SessionSummaryBook(url: nil)
        let ways = ["собери и покажи", "прогони проверку", "влей"]
        let given = try book.set(
            vendor: .claude, sessionID: "a", overall: nil, now: nil, suggestions: ways,
            recommended: ["прогони проверку"], at: Self.now
        )
        XCTAssertEqual(given.suggestions, ways, "the session's order stands")
        XCTAssertEqual(given.recommended, ["прогони проверку"])

        let step = try book.set(vendor: .claude, sessionID: "a", overall: nil, now: "жду", at: Self.now)
        XCTAssertEqual(step.recommended, ["прогони проверку"], "a line left out keeps them")
        let answered = book.setAnswer(vendor: .claude, sessionID: "a", answer: "Готово.", at: Self.now)
        XCTAssertEqual(answered.recommended, ["прогони проверку"])

        let other = try book.set(
            vendor: .claude, sessionID: "a", overall: nil, now: nil, suggestions: ways, at: Self.now
        )
        XCTAssertNil(other.recommended, "new ways without marks have none")

        try book.set(
            vendor: .claude, sessionID: "a", overall: nil, now: nil, suggestions: ways,
            recommended: ["влей"], at: Self.now
        )
        let asked = book.setAsk(vendor: .claude, sessionID: "a", ask: "влей", at: Self.now)
        XCTAssertNil(asked.recommended, "the owner's next message clears them")

        let stray = SessionSummary(
            overall: nil, now: nil, suggestions: ["влей"], recommended: ["влей", "покажи"], at: Self.now
        )
        XCTAssertEqual(stray.recommended, ["влей"])
        XCTAssertNil(SessionSummary(overall: nil, now: nil, recommended: ["влей"], at: Self.now).recommended)
    }

    /// «в подсказках добавь возможность агенту сообщить, что промпт требует
    /// исправления пользователем» (the owner in TODO.md, 2026-11-13). The
    /// marks of a draft live as the recommended ones do, beside them.
    func testDraftWaysStandWithTheirWays() throws {
        let book = SessionSummaryBook(url: nil)
        let ways = ["влей в main", "покажи ветку <имя>"]
        let given = try book.set(
            vendor: .claude, sessionID: "a", overall: nil, now: nil, suggestions: ways,
            recommended: ["влей в main"], drafts: ["покажи ветку <имя>"], at: Self.now
        )
        XCTAssertEqual(given.drafts, ["покажи ветку <имя>"])
        XCTAssertEqual(given.recommended, ["влей в main"], "the two marks stand apart")

        let step = try book.set(vendor: .claude, sessionID: "a", overall: nil, now: "жду", at: Self.now)
        XCTAssertEqual(step.drafts, ["покажи ветку <имя>"], "a line left out keeps them")
        let answered = book.setAnswer(vendor: .claude, sessionID: "a", answer: "Готово.", at: Self.now)
        XCTAssertEqual(answered.drafts, ["покажи ветку <имя>"])

        let other = try book.set(
            vendor: .claude, sessionID: "a", overall: nil, now: nil, suggestions: ways, at: Self.now
        )
        XCTAssertNil(other.drafts, "new ways without marks have none")

        try book.set(
            vendor: .claude, sessionID: "a", overall: nil, now: nil, suggestions: ways,
            drafts: ["влей в main"], at: Self.now
        )
        let asked = book.setAsk(vendor: .claude, sessionID: "a", ask: "влей", at: Self.now)
        XCTAssertNil(asked.drafts, "the owner's next message clears them")

        let stray = SessionSummary(
            overall: nil, now: nil, suggestions: ["влей"], drafts: ["влей", "покажи"], at: Self.now
        )
        XCTAssertEqual(stray.drafts, ["влей"])
    }

    /// A session's word that it has wrapped up and may be ended: «да,
    /// делай сигнал от сессии, и удаляй после него» (the owner,
    /// 2026-11-27). Kept through its other words and its answer, and on
    /// disk; taken back by the owner's next message.
    func testTheWordThatASessionMayBeEndedStandsUntilTheOwnersNextMessage() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("summaries-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("summaries.json")
        let book = SessionSummaryBook(url: url, now: Self.now)
        try book.set(vendor: .claude, sessionID: "a", overall: "Чиню панель", now: nil, at: Self.now)
        XCTAssertNil(book.summary(vendor: .claude, ids: ["a"])?.readyToEndAt)

        let later = Self.now.addingTimeInterval(60)
        let ready = try XCTUnwrap(book.offerEnd(vendor: .claude, sessionID: "a", at: later))
        XCTAssertEqual(ready.readyToEndAt, later)
        XCTAssertEqual(ready.overall, "Чиню панель", "its other words stay")
        let step = try book.set(vendor: .claude, sessionID: "a", overall: nil, now: "закругляюсь", at: later)
        XCTAssertEqual(step.readyToEndAt, later, "a line said keeps it")
        let answered = book.setAnswer(vendor: .claude, sessionID: "a", answer: "Убрал за собой.", at: later)
        XCTAssertEqual(answered.readyToEndAt, later, "so does its answer")
        XCTAssertEqual(
            SessionSummaryBook(url: url, now: later).summary(vendor: .claude, ids: ["a"])?.readyToEndAt, later,
            "kept on disk"
        )

        let asked = book.setAsk(vendor: .claude, sessionID: "a", ask: "погоди, ещё одно", at: later)
        XCTAssertNil(asked.readyToEndAt, "the owner's next message takes it back")

        let fresh = try XCTUnwrap(book.offerEnd(vendor: .codex, sessionID: "b", at: later))
        XCTAssertEqual(fresh.readyToEndAt, later, "a session that said nothing before may say it")
    }

    func testSuggestionsAreKeptOnDisk() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("summaries-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("summaries.json")
        try SessionSummaryBook(url: url, now: Self.now).set(
            vendor: .claude, sessionID: "a", overall: nil, now: "жду", suggestions: ["покажи"],
            recommended: ["покажи"], drafts: ["покажи"], at: Self.now
        )
        let again = SessionSummaryBook(url: url, now: Self.now).summary(vendor: .claude, ids: ["a"])
        XCTAssertEqual(again?.suggestions, ["покажи"])
        XCTAssertEqual(again?.recommended, ["покажи"])
        XCTAssertEqual(again?.drafts, ["покажи"])
        XCTAssertEqual(again?.suggestionsAt, Self.now)
    }

    func testTheOwnersMessageIsKeptUntilTheNextOne() throws {
        let book = SessionSummaryBook(url: nil)
        try book.set(vendor: .claude, sessionID: "a", overall: "Чиню панель", now: nil, at: Self.now)
        book.setAsk(vendor: .claude, sessionID: "a", ask: "сделай у левой минимум 260", at: Self.now)

        let later = Self.now.addingTimeInterval(60)
        let summary = try book.set(vendor: .claude, sessionID: "a", overall: nil, now: "пишу тест", at: later)

        XCTAssertEqual(summary.ask, "сделай у левой минимум 260", "a step does not lose the message")
        XCTAssertEqual(summary.askAt, Self.now, "nor its moment")
        XCTAssertEqual(summary.nowAt, later)
    }

    /// «что делать, когда несколько промптов друг за другом? возможно их
    /// как-то склеивать до тех пор, пока сессия не придёт в состояние ожидания
    /// ввода?» (the owner, 2026-11-06): the messages of one turn are kept
    /// together, at the moment of the last; the latest apart from the ones
    /// before it, «последний промпт всегда показывай с начала» (2026-11-10).
    func testTheOwnersMessagesOfOneTurnAreGlued() {
        let book = SessionSummaryBook(url: nil)
        let later = Self.now.addingTimeInterval(30)
        book.setAsk(vendor: .claude, sessionID: "a", ask: "сделай склейку", at: Self.now)
        let glued = book.setAsk(vendor: .claude, sessionID: "a", ask: "и время\nсиним", at: later)
        XCTAssertEqual(glued.ask, "и время\nсиним")
        XCTAssertEqual(glued.askBefore, "сделай склейку")
        XCTAssertEqual(glued.askAt, later)
        let third = book.setAsk(vendor: .claude, sessionID: "a", ask: "и тесты", at: later)
        XCTAssertEqual(third.ask, "и тесты")
        // Each apart by the record separator, not a paragraph: «промпты между
        // собой фоном не объединяй. пусть будет видно, что это разные промпты»
        // (the owner, 2026-11-11).
        XCTAssertEqual(third.askBefore, "сделай склейку\u{1E}и время\nсиним")
        // Each with its own time: «у промптов - время у каждого» (the owner
        // in TODO.md, 2026-11-13).
        XCTAssertEqual(third.askBeforeAt, [Self.now, later])
        let step = try? book.set(vendor: .claude, sessionID: "a", overall: nil, now: "жду", at: later)
        XCTAssertEqual(step?.askBeforeAt, [Self.now, later], "the session's words keep them")

        // Another session's turn is its own.
        let other = book.setAsk(vendor: .claude, sessionID: "b", ask: "проверь поиск", at: later)
        XCTAssertEqual(other.ask, "проверь поиск")

        // The session waits for the owner again: the next message is new.
        book.turnEnded(vendor: .claude, sessionID: "a")
        let next = book.setAsk(vendor: .claude, sessionID: "a", ask: "дальше", at: later)
        XCTAssertEqual(next.ask, "дальше")
        XCTAssertNil(next.askBefore)
        XCTAssertNil(next.askBeforeAt)
        XCTAssertEqual(
            book.setAsk(vendor: .claude, sessionID: "a", ask: "ещё", at: later).askBefore, "дальше"
        )
    }

    /// A turn the helper did not see begin is not glued to: the message kept
    /// from before a restart may be from any turn.
    func testAMessageKeptFromBeforeARestartIsNotGluedTo() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("summaries-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        SessionSummaryBook(url: url, now: Self.now)
            .setAsk(vendor: .claude, sessionID: "a", ask: "давнее", at: Self.now)

        let kept = SessionSummaryBook(url: url, now: Self.now)
        XCTAssertEqual(kept.setAsk(vendor: .claude, sessionID: "a", ask: "новое", at: Self.now).ask, "новое")
    }

    /// «был вопрос, как найти ответ, который убежал», «возможно это будет
    /// ряд блоков: [ответ 1], [ответ 2], [ответ 3]» (the owner, 2026-11-09):
    /// each answer since his last message kept apart, the oldest first, and
    /// his next message clears them. They stay on disk with the rest.
    func testTheAgentsAnswersSinceTheOwnersLastMessageAreKeptApart() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("summaries-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let book = SessionSummaryBook(url: url, now: Self.now)
        let later = Self.now.addingTimeInterval(30)
        book.setAsk(vendor: .claude, sessionID: "a", ask: "сделай", at: Self.now)
        book.setAnswer(vendor: .claude, sessionID: "a", answer: "Сделал.", at: Self.now)
        book.turnEnded(vendor: .claude, sessionID: "a")
        // A background task's notice starts a turn of the program's own.
        let two = book.setAnswer(vendor: .claude, sessionID: "a", answer: "Проверка\nпрошла.", at: later)
        XCTAssertEqual(two.answers, [
            SessionAnswer(text: "Сделал.", at: Self.now),
            SessionAnswer(text: "Проверка\nпрошла.", at: later),
        ])
        XCTAssertEqual(two.ask, "сделай", "the owner's message stays")

        // A step said meanwhile keeps them.
        let step = try book.set(vendor: .claude, sessionID: "a", overall: nil, now: "жду", at: later)
        XCTAssertEqual(step.answers, two.answers)

        let again = SessionSummaryBook(url: url, now: Self.now)
        XCTAssertEqual(again.summary(vendor: .claude, ids: ["a"])?.answers, two.answers)

        // His next message: he has read them.
        XCTAssertNil(book.setAsk(vendor: .claude, sessionID: "a", ask: "дальше", at: later).answers)
        XCTAssertEqual(
            book.setAnswer(vendor: .claude, sessionID: "a", answer: "Готово.", at: later).answers,
            [SessionAnswer(text: "Готово.", at: later)]
        )
    }

    /// «почему случился недосмотр с set_summary и что сделать, чтобы такое
    /// не повторилось?», «делай напоминание хука о старой сводке» (the owner,
    /// 2026-11-15): a session working on under a line that stands still is
    /// reminded once in `staleAfter`, counted from the line, the owner's
    /// message or the last reminder; a session that never said it, never.
    func testAWorkingSessionWhoseLineStandsStillIsReminded() throws {
        let book = SessionSummaryBook(url: nil)
        func call(_ after: TimeInterval) -> StaleStep? {
            book.staleStep(vendor: .claude, sessionID: "a", tookStep: false, at: Self.now.addingTimeInterval(after))
        }
        XCTAssertNil(call(3_600), "no line said, maybe no tool")
        try book.set(vendor: .claude, sessionID: "a", overall: "Чиню", now: "читаю", at: Self.now)
        XCTAssertNil(call(9 * 60))
        XCTAssertEqual(call(10 * 60), .unchanged(since: Self.now))
        XCTAssertNil(call(11 * 60), "once")
        XCTAssertEqual(call(20 * 60), .unchanged(since: Self.now))
        // The owner's message brought its own reminder.
        book.setAsk(vendor: .claude, sessionID: "a", ask: "дальше", at: Self.now.addingTimeInterval(25 * 60))
        XCTAssertNil(call(34 * 60))
        XCTAssertEqual(call(35 * 60), .unchanged(since: Self.now))
    }

    /// A step of the task list taken up and not said in `stepGrace` is
    /// reminded of; one taken beside the line just said is said.
    func testASessionThatTakesAStepAndSaysNothingIsReminded() throws {
        let book = SessionSummaryBook(url: nil)
        func call(_ after: TimeInterval, step: Bool = false) -> StaleStep? {
            book.staleStep(vendor: .claude, sessionID: "a", tookStep: step, at: Self.now.addingTimeInterval(after))
        }
        try book.set(vendor: .claude, sessionID: "a", overall: "Чиню", now: "читаю", at: Self.now)
        XCTAssertNil(call(30, step: true), "beside the line")
        XCTAssertNil(call(5 * 60))
        XCTAssertNil(call(6 * 60, step: true))
        XCTAssertNil(call(6 * 60 + 59), "a minute to say it")
        XCTAssertEqual(call(7 * 60), .stepTaken)
        XCTAssertNil(call(8 * 60), "once")

        try book.set(vendor: .claude, sessionID: "a", overall: nil, now: "пишу", at: Self.now.addingTimeInterval(9 * 60))
        XCTAssertNil(call(9 * 60 + 20, step: true))
        XCTAssertNil(call(12 * 60))
        XCTAssertNil(call(13 * 60, step: true))
        XCTAssertEqual(call(14 * 60), .stepTaken)
    }

    /// Past `mostAnswers`, the oldest answers go.
    func testAnswersPastTheMostLoseTheOldest() {
        let book = SessionSummaryBook(url: nil)
        for index in 0...SessionSummary.mostAnswers {
            book.setAnswer(vendor: .codex, sessionID: "a", answer: "ответ \(index)", at: Self.now)
        }
        let answers = book.summary(vendor: .codex, ids: ["a"])?.answers ?? []

        XCTAssertEqual(answers.count, SessionSummary.mostAnswers)
        XCTAssertEqual(answers.first?.text, "ответ 1")
        XCTAssertEqual(answers.last?.text, "ответ \(SessionSummary.mostAnswers)")
    }

    /// Glued past `longestAsk`, the oldest words go: the latest say most.
    func testGluedMessagesPastTheLongestLoseTheirStart() {
        let book = SessionSummaryBook(url: nil)
        let long = String(repeating: "а", count: SessionSummary.longestAsk)
        let second = Self.now.addingTimeInterval(10)
        book.setAsk(vendor: .claude, sessionID: "a", ask: "первое", at: Self.now)
        book.setAsk(vendor: .claude, sessionID: "a", ask: long, at: Self.now.addingTimeInterval(5))
        book.setAsk(vendor: .claude, sessionID: "a", ask: "предпоследнее", at: second)
        let glued = book.setAsk(vendor: .claude, sessionID: "a", ask: "последнее", at: Self.now)

        XCTAssertEqual(glued.ask, "последнее")
        XCTAssertEqual(glued.askBefore?.count, SessionSummary.longestAsk)
        XCTAssertEqual(glued.askBefore?.first, "…")
        XCTAssert(glued.askBefore?.hasSuffix("а\u{1E}предпоследнее") == true, glued.askBefore ?? "")
        XCTAssertEqual(
            glued.askBeforeAt, [Self.now.addingTimeInterval(5), second], "the times of the messages kept"
        )
    }

    /// «посмотри на промпт соседней сессии. что это?»: a subagent's report an
    /// older helper kept as the owner's message is let go on load.
    func testAReportKeptAsTheOwnersMessageIsLetGo() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("summaries-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let book = SessionSummaryBook(url: url, now: Self.now)
        try book.set(vendor: .claude, sessionID: "a", overall: "Чиню поиск", now: nil, at: Self.now)
        book.setAsk(vendor: .claude, sessionID: "a", ask: "<agent-message from=\"a8\"> report", at: Self.now)
        book.setAsk(vendor: .claude, sessionID: "b", ask: "проверь поиск", at: Self.now)

        let kept = SessionSummaryBook(url: url, now: Self.now)
        let a = kept.summary(vendor: .claude, ids: ["a"])
        XCTAssertNil(a?.ask)
        XCTAssertEqual(a?.overall, "Чиню поиск")
        XCTAssertEqual(kept.summary(vendor: .claude, ids: ["b"])?.ask, "проверь поиск")
    }

    /// Words a session armed its scheduler with are its own, each session's
    /// apart, and stay its own however often the turn fires.
    func testTheWordsASessionArmedItsSchedulerWithAreItsOwn() {
        let book = SessionSummaryBook(url: nil)
        book.armed("Check the tests and report.", vendor: .claude, sessionID: "a")

        XCTAssertTrue(book.isArmed("Check the tests and report.", vendor: .claude, sessionID: "A"))
        XCTAssertTrue(book.isArmed("Check the tests and report.", vendor: .claude, sessionID: "a"))
        XCTAssertFalse(book.isArmed("Check the tests and report.", vendor: .claude, sessionID: "b"))
        XCTAssertFalse(book.isArmed("Check the tests and report.", vendor: .codex, sessionID: "a"))
        XCTAssertFalse(book.isArmed("Check the tests", vendor: .claude, sessionID: "a"))

        // Only the latest are kept.
        for index in 0..<SessionSummaryBook.armedKept {
            book.armed("wake \(index)", vendor: .claude, sessionID: "a")
        }
        XCTAssertFalse(book.isArmed("Check the tests and report.", vendor: .claude, sessionID: "a"))
        XCTAssertTrue(book.isArmed("wake 0", vendor: .claude, sessionID: "a"))
    }

    /// A restarted helper still knows the words a session armed its
    /// scheduler with: task 132, a `CronCreate` summary that fired every five
    /// minutes after a restart and went into the conversation as the owner's.
    func testArmedWordsOutliveARestart() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("summaries-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let book = SessionSummaryBook(url: url)
        book.armed("Сводка владельцу раз в 5 минут", vendor: .claude, sessionID: "a")

        let restarted = SessionSummaryBook(url: url)
        XCTAssertTrue(restarted.isArmed("Сводка владельцу раз в 5 минут", vendor: .claude, sessionID: "a"))
        XCTAssertFalse(restarted.isArmed("Сводка владельцу раз в 5 минут", vendor: .claude, sessionID: "b"))

        // The latest sixteen, as the book in memory keeps them.
        for index in 0..<16 {
            book.armed("wake \(index)", vendor: .claude, sessionID: "a")
        }
        let full = SessionSummaryBook(url: url)
        XCTAssertFalse(full.isArmed("Сводка владельцу раз в 5 минут", vendor: .claude, sessionID: "a"))
        XCTAssertTrue(full.isArmed("wake 0", vendor: .claude, sessionID: "a"))
        XCTAssertTrue(full.isArmed("wake 15", vendor: .claude, sessionID: "a"))
    }

    /// Armed words outlive the longest life of a job that fires them, then
    /// a restarted helper lets them go; arming them again renews them.
    func testArmedWordsAreLetGoPastTheLongestJob() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("summaries-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let book = SessionSummaryBook(url: url, now: Self.now)
        let later = Self.now.addingTimeInterval(10 * 24 * 3600)
        book.armed("old", vendor: .claude, sessionID: "a", at: Self.now)
        book.armed("renewed", vendor: .claude, sessionID: "a", at: Self.now)
        book.armed("renewed", vendor: .claude, sessionID: "a", at: later)
        try? book.set(vendor: .claude, sessionID: "b", overall: "Чиню", now: nil, at: Self.now)

        let within = SessionSummaryBook(url: url, now: Self.now.addingTimeInterval(SessionSummaryBook.armedKeptFor - 1))
        XCTAssertTrue(within.isArmed("old", vendor: .claude, sessionID: "a"))
        // A recurring `CronCreate` job lives thirty days: its words outlive it.
        let lastFiring = SessionSummaryBook(url: url, now: Self.now.addingTimeInterval(30 * 24 * 3600 + 60))
        XCTAssertTrue(lastFiring.isArmed("old", vendor: .claude, sessionID: "a"))

        let past = SessionSummaryBook(url: url, now: Self.now.addingTimeInterval(SessionSummaryBook.armedKeptFor + 1))
        XCTAssertFalse(past.isArmed("old", vendor: .claude, sessionID: "a"))
        XCTAssertTrue(past.isArmed("renewed", vendor: .claude, sessionID: "a"))
    }

    /// A summary written after the words were armed keeps them in the book,
    /// and a book an older helper wrote, without them, still reads.
    func testSummariesAndArmedWordsShareTheBook() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("summaries-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let book = SessionSummaryBook(url: url, now: Self.now)
        try book.set(vendor: .claude, sessionID: "a", overall: "Чиню", now: nil, at: Self.now)
        book.armed("wake", vendor: .claude, sessionID: "a", at: Self.now)
        book.setAsk(vendor: .claude, sessionID: "b", ask: "проверь", at: Self.now)
        book.armed("tick", vendor: .claude, sessionID: "c", at: Self.now)

        let kept = SessionSummaryBook(url: url, now: Self.now)
        XCTAssertTrue(kept.isArmed("wake", vendor: .claude, sessionID: "a"))
        XCTAssertTrue(kept.isArmed("tick", vendor: .claude, sessionID: "c"))
        XCTAssertEqual(kept.summary(vendor: .claude, ids: ["a"])?.overall, "Чиню", "the words kept the summary")
        XCTAssertEqual(kept.summary(vendor: .claude, ids: ["b"])?.ask, "проверь")

        // A book an older helper wrote: version 1, no armed words.
        let at = ISO8601DateFormatter().string(from: Self.now)
        try Data(#"{"version":1,"summaries":{"claude:a":{"overall":"Старое","at":"\#(at)"}}}"#.utf8).write(to: url)
        let older = SessionSummaryBook(url: url, now: Self.now)
        XCTAssertFalse(older.isArmed("wake", vendor: .claude, sessionID: "a"))
        XCTAssertEqual(older.summary(vendor: .claude, ids: ["a"])?.overall, "Старое")

        // Armed words that do not read lose no summary, on load or on the
        // next write (task 132's review).
        try Data(#"""
        {"version":1,"summaries":{"claude:a":{"overall":"Старое","at":"\#(at)"}},
         "armed":{"claude:b":[{"words":"wake","at":"вчера"}]}}
        """#.utf8).write(to: url)
        let broken = SessionSummaryBook(url: url, now: Self.now)
        XCTAssertEqual(broken.summary(vendor: .claude, ids: ["a"])?.overall, "Старое")
        broken.armed("tick", vendor: .claude, sessionID: "c", at: Self.now)
        let mended = SessionSummaryBook(url: url, now: Self.now)
        XCTAssertEqual(mended.summary(vendor: .claude, ids: ["a"])?.overall, "Старое")
        XCTAssertTrue(mended.isArmed("tick", vendor: .claude, sessionID: "c"))
    }

    func testALongMessageIsCutNotRefused() {
        let long = String(repeating: "слово ", count: 200)
        let line = SessionSummary.askText(long)

        XCTAssertEqual(line?.count, SessionSummary.longestAsk)
        XCTAssertEqual(line?.last, "…")
        XCTAssertNil(SessionSummary.askText(" \n "))
    }

    /// «а надо ли соединять промпт в одну строку?»: the lines stay as the
    /// owner broke them, a run of empty ones kept as one.
    func testTheOwnersLinesStayBroken() {
        XCTAssertEqual(
            SessionSummary.askText("\n- собери заголовки  в колонку\r\n\n\n\n- Промпт\tвыдели\n\n"),
            "- собери заголовки в колонку\n\n- Промпт выдели"
        )
        let cut = SessionSummary.askText(String(repeating: "строка\n", count: 200))
        XCTAssertEqual(cut?.count, SessionSummary.longestAsk)
        XCTAssertEqual(SessionSummary.askText(cut ?? ""), cut, "what is kept passes again as it is")
    }

    func testALineIsOneLine() {
        XCTAssertEqual(SessionSummary.line("  первая\nвторая\t\u{1B}третья  "), "первая вторая третья")
        XCTAssertNil(SessionSummary.line(" \n\t "))
    }

    // MARK: - The route

    func testASessionSaysItsSummaryAndItsRowShowsIt() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()

        let answer = try await running.daemon.handle(
            .setSummary(overall: "Чиню панель агентов", now: "читаю тесты", suggestions: nil), context: Self.callerA
        )
        // The ways to go on reach the row and the wire, by the name the panel
        // reads, and the owner's message below clears them.
        let offered = try await running.daemon.handle(
            .setSummary(
                overall: nil, now: nil, suggestions: ["покажи", "прогони проверку"], recommended: ["прогони проверку"],
                drafts: ["покажи"]
            ),
            context: Self.callerA
        )
        XCTAssertEqual(offered.payload["suggestions"], .array([.string("покажи"), .string("прогони проверку")]))
        XCTAssertEqual(offered.payload["recommended"], .array([.string("прогони проверку")]))
        XCTAssertEqual(offered.payload["drafts"], .array([.string("покажи")]))
        let offeredRows = await running.daemon.shared.snapshot()
        let offeredWire = try ProtocolCodec.encodeDomain(try XCTUnwrap(offeredRows))
        guard case let .array(offeredAgents)? = offeredWire["agents"],
              case let .object(offeredRow)? = offeredAgents.first(where: {
                  if case let .object(row) = $0 { return row["pid"] == .number(Double(Self.agentA.identity.pid)) }
                  return false
              }),
              case let .object(offeredSummary)? = offeredRow["summary"] else {
            return XCTFail("no summary on the wire")
        }
        XCTAssertEqual(offeredSummary["suggestions"], .array([.string("покажи"), .string("прогони проверку")]))
        XCTAssertNotNil(offeredSummary["suggestions_at"])
        XCTAssertEqual(offeredSummary["recommended"], .array([.string("прогони проверку")]))
        XCTAssertEqual(offeredSummary["drafts"], .array([.string("покажи")]))
        // The owner's message, from the session's hook.
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .codex, event: "UserPromptSubmit", sessionID: Self.sessionA,
            cwdBasename: "project", timestamp: Self.now, prompt: "добавь промпт"
        )), context: .unknown)

        XCTAssertEqual(answer.type, "summary_set")
        XCTAssertEqual(answer.payload["shown"], .bool(true))
        XCTAssertEqual(answer.payload["overall"], .string("Чиню панель агентов"))
        XCTAssertNil(answer.payload["saved"])
        let shown = try await Self.summary(of: running)
        XCTAssertEqual(shown, SessionSummary(
            overall: "Чиню панель агентов", now: "читаю тесты", ask: "добавь промпт", at: Self.now,
            overallAt: Self.now, nowAt: Self.now, askAt: Self.now
        ))

        // And on the wire, by the names the panel reads.
        let current = await running.daemon.shared.snapshot()
        let snapshot = try XCTUnwrap(current)
        let wire = try ProtocolCodec.encodeDomain(snapshot)
        guard case let .array(agents)? = wire["agents"],
              case let .object(row)? = agents.first(where: {
                  if case let .object(row) = $0 { return row["pid"] == .number(Double(Self.agentA.identity.pid)) }
                  return false
              }),
              case let .object(summary)? = row["summary"] else {
            return XCTFail("no summary on the wire")
        }
        XCTAssertEqual(summary["overall"], .string("Чиню панель агентов"))
        XCTAssertEqual(summary["now"], .string("читаю тесты"))
        XCTAssertEqual(summary["ask"], .string("добавь промпт"))
        for key in ["overall_at", "now_at", "ask_at"] {
            XCTAssertNotNil(summary[key], key)
        }

        // The next cycle builds the rows again, and the summary is still there.
        _ = try await running.daemon.handle(.setSummary(overall: nil, now: "пишу код", suggestions: nil), context: Self.callerA)
        await running.daemon.runSamplingCycle()
        let after = try await Self.summary(of: running)
        XCTAssertEqual(after?.overall, "Чиню панель агентов")
        XCTAssertEqual(after?.now, "пишу код")

        // And a helper started again reads it from beside the settings.
        let kept = SessionSummaryBook(url: LiveHelperDaemon.summariesURL(in: fixture.root), now: Self.now)
        XCTAssertEqual(kept.summary(vendor: .codex, ids: [Self.sessionA])?.now, "пишу код")
        // The owner's message as well, with its moment: «может, нам всё-таки
        // сохранять его на время рестарта?».
        XCTAssertEqual(kept.summary(vendor: .codex, ids: [Self.sessionA])?.ask, "добавь промпт")
        XCTAssertEqual(kept.summary(vendor: .codex, ids: [Self.sessionA])?.askAt, Self.now)

        // A second message in the same turn is glued to the first; once the
        // turn is over, the next one stands alone.
        func say(_ words: String) async throws {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .codex, event: "UserPromptSubmit", sessionID: Self.sessionA,
                cwdBasename: "project", timestamp: Self.now, prompt: words
            )), context: .unknown)
        }
        try await say("и проверь")
        let glued = try await Self.summary(of: running)
        XCTAssertEqual(glued?.ask, "и проверь")
        XCTAssertEqual(glued?.askBefore, "добавь промпт")
        let gluedSnapshot = await running.daemon.shared.snapshot()
        let gluedWire = try ProtocolCodec.encodeDomain(try XCTUnwrap(gluedSnapshot))
        guard case let .array(gluedAgents)? = gluedWire["agents"],
              case let .object(gluedRow)? = gluedAgents.first(where: {
                  if case let .object(row) = $0 { return row["pid"] == .number(Double(Self.agentA.identity.pid)) }
                  return false
              }),
              case let .object(gluedSummary)? = gluedRow["summary"] else {
            return XCTFail("no summary on the wire")
        }
        XCTAssertEqual(gluedSummary["ask_before"], .string("добавь промпт"), "the name the panel reads")
        guard case let .array(gluedTimes)? = gluedSummary["ask_before_at"] else {
            return XCTFail("no times of the messages before on the wire")
        }
        XCTAssertEqual(gluedTimes.count, 1)
        XCTAssertEqual(gluedTimes.first, gluedSummary["ask_at"], "the first message's moment, said as the latest's")
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .codex, event: "Stop", sessionID: Self.sessionA,
            cwdBasename: "project", timestamp: Self.now
        )), context: .unknown)
        try await say("дальше")
        let alone = try await Self.summary(of: running)
        XCTAssertEqual(alone?.ask, "дальше")
        XCTAssertNil(alone?.askBefore)

        // The words the session armed its scheduler with come back through
        // the same hook when the turn fires, and are not the owner's: «я не
        // писал такого».
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .codex, event: "PostToolUse", sessionID: Self.sessionA,
            cwdBasename: "project", timestamp: Self.now, scheduledPrompt: "Check the tests and report."
        )), context: .unknown)
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .codex, event: "Stop", sessionID: Self.sessionA,
            cwdBasename: "project", timestamp: Self.now
        )), context: .unknown)
        try await say("Check the tests and report.")
        let woken = try await Self.summary(of: running)
        XCTAssertEqual(woken?.ask, "дальше")

        // Long words are told apart whole, not as the field cuts them: an
        // owner's message that parts from them past the cut is his (task
        // 132's review).
        let long = String(repeating: "a", count: SessionSummary.longestAsk + 100)
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .codex, event: "PostToolUse", sessionID: Self.sessionA,
            cwdBasename: "project", timestamp: Self.now, scheduledPrompt: long + " A"
        )), context: .unknown)
        try await say(long + " B")
        let parted = try await Self.summary(of: running)
        XCTAssertEqual(parted?.ask, SessionSummary.askText(long + " B"))
        XCTAssertNotEqual(parted?.ask, "дальше")
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .codex, event: "Stop", sessionID: Self.sessionA,
            cwdBasename: "project", timestamp: Self.now
        )), context: .unknown)
        try await say("ещё")
        try await say(long + " A")
        let armedLong = try await Self.summary(of: running)
        XCTAssertEqual(armedLong?.ask, "ещё", "the armed long words are not his")

        // A picker's answer is his, whatever words the scheduler was armed
        // with: the scheduler fires typed messages only (task 132's second
        // review).
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .codex, event: "PostToolUse", sessionID: Self.sessionA,
            cwdBasename: "project", timestamp: Self.now, prompt: long + " A"
        )), context: .unknown)
        let picked = try await Self.summary(of: running)
        XCTAssertEqual(picked?.ask, SessionSummary.askText(long + " A"), "a picker's answer")
        await running.runtime.shutdown()
    }

    /// A command the owner ran with `!`, which no hook tells of, stands in
    /// the conversation as he typed it, before what the session's next event
    /// brings, and once: «делай, только команду» (the owner, 2026-11-27).
    func testACommandTheOwnerRanStandsBeforeTheNextMessage() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        func hook(_ event: String, prompt: String? = nil, answer: String? = nil) async throws {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .codex, event: event, sessionID: Self.sessionA,
                cwdBasename: "project", timestamp: Self.now, prompt: prompt, answer: answer
            )), context: .unknown)
        }
        let key = "codex:\(Self.sessionA.lowercased())"
        func said() async throws -> [JSONValue] {
            let answer = try await running.daemon.handle(.describeConversation(key: key))
            guard case let .array(entries)? = answer.payload["entries"] else { return [] }
            return entries.map {
                guard case let .object(entry) = $0 else { return .null }
                return .array([entry["kind"] ?? .null, entry["text"] ?? .null])
            }
        }

        fixture.ownerCommands.ran(
            "ls", at: Self.now.addingTimeInterval(-30), vendor: .codex, sessionID: Self.sessionA
        )
        try await hook("UserPromptSubmit", prompt: "почини")
        fixture.ownerCommands.ran(
            "git status", at: Self.now.addingTimeInterval(5), vendor: .codex, sessionID: Self.sessionA
        )
        // One older than what the conversation last said is its past.
        fixture.ownerCommands.ran(
            "make", at: Self.now.addingTimeInterval(-60), vendor: .codex, sessionID: Self.sessionA
        )
        try await hook("Stop", answer: "Починил.")
        try await hook("Stop", answer: "Ещё раз.")

        let entries = try await said()
        XCTAssertEqual(entries, [
            .array([.string("prompt"), .string("!ls")]),
            .array([.string("prompt"), .string("почини")]),
            .array([.string("prompt"), .string("!git status")]),
            .array([.string("answer"), .string("Починил.")]),
            .array([.string("answer"), .string("Ещё раз.")]),
        ])
        await running.runtime.shutdown()
    }

    /// The texts the agent wrote before the calls of its turn stand in the
    /// conversation at the moments of its file, read at the turn's events,
    /// each an `aside`: the window tells which to show as an answer. The
    /// summary's answer takes the one right before the turn's last when it
    /// is the longer. «давай показывать весь текст хода» (the owner's task
    /// 340). An answer that is the text said right before a call still
    /// stands as the turn's end; the summary takes it once.
    func testTheTextsOfATurnStandBeforeItsAnswer() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let long = Array(repeating: "Развёрнутый ответ.", count: 10).joined(separator: " ")
        func hook(_ event: String, prompt: String? = nil, answer: String? = nil, at: TimeInterval = 0) async throws {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .claude, event: event, sessionID: Self.sessionA,
                cwdBasename: "project", timestamp: Self.now.addingTimeInterval(at), prompt: prompt, answer: answer
            )), context: .unknown)
        }
        try await hook("UserPromptSubmit", prompt: "сколько задач?")
        fixture.ownerCommands.wrote(
            .between, "Читаю трекер.", at: Self.now.addingTimeInterval(1), vendor: .claude, sessionID: Self.sessionA
        )
        try await hook("PreToolUse", at: 1)
        fixture.ownerCommands.wrote(
            .between, long, at: Self.now.addingTimeInterval(2), vendor: .claude, sessionID: Self.sessionA
        )
        try await hook("PreToolUse", at: 2)
        try await hook("Stop", answer: "Жду решения.", at: 3)

        let entries = try await said(running)
        XCTAssertEqual(entries, [
            [.string("prompt"), .string("сколько задач?")],
            [.string("aside"), .string("Читаю трекер.")],
            [.string("aside"), .string(long)],
            [.string("answer"), .string("Жду решения.")],
        ])
        XCTAssertEqual(fixture.ownerCommands.turns.suffix(4), [.answered, .going, .going, .answered])
        XCTAssertEqual(answers(running), [long + "\n\nЖду решения."])

        // A turn that ended right after a call: its answer the text before it.
        try await hook("UserPromptSubmit", prompt: "а сколько открыто?", at: 4)
        fixture.ownerCommands.wrote(
            .between, long, at: Self.now.addingTimeInterval(5), vendor: .claude, sessionID: Self.sessionA
        )
        try await hook("PreToolUse", at: 5)
        try await hook("Stop", answer: long, at: 6)
        let again = try await said(running)
        XCTAssertEqual(Array(again.suffix(3)), [
            [.string("prompt"), .string("а сколько открыто?")],
            [.string("aside"), .string(long)],
            [.string("answer"), .string(long)],
        ])
        XCTAssertEqual(answers(running), [long])
        await running.runtime.shutdown()
    }

    /// Claude Code writes the text before a tool call into its file seconds
    /// after the call's `PreToolUse`, and no hook comes till the tool ends: a
    /// cycle reads it meanwhile, and the row's mark tells the window of it.
    /// «я только сейчас увидел твои сообщения в Беседе, а в консоли они
    /// появлись давно» (the owner's task 568, 2026-12-26). The turn's answer
    /// after it stands once, with the text once before it.
    func testAClaudeTextWrittenAfterItsHookStandsAtTheNextCycle() async throws {
        let claude = Self.process(
            pid: 7_373, parentPID: 1, startedAgo: 3_600,
            path: "/private/home/.local/share/claude/versions/2.1.300", basename: "claude"
        )
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true), processes: [[claude]]
        )
        defer { fixture.remove() }
        fixture.sessionMetadataByPID = [
            claude.identity.pid: AgentSessionMetadata(name: "claude-a", reportedState: nil, sessionID: Self.sessionA),
        ]
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        func hook(_ event: String, prompt: String? = nil, answer: String? = nil, at: TimeInterval) async throws {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .claude, event: event, sessionID: Self.sessionA, cwdBasename: "project",
                timestamp: Self.now.addingTimeInterval(at), prompt: prompt, answer: answer
            )), context: .unknown)
        }
        try await hook("UserPromptSubmit", prompt: "прогони тесты", at: 0)
        try await hook("PreToolUse", at: 1)
        fixture.ownerCommands.wrote(
            .between, "Запускаю тесты.", at: Self.now.addingTimeInterval(0.5), vendor: .claude,
            sessionID: Self.sessionA
        )
        await running.daemon.runSamplingCycle()

        let going: [[JSONValue]] = [
            [.string("prompt"), .string("прогони тесты")],
            [.string("aside"), .string("Запускаю тесты.")],
        ]
        let during = try await said(running)
        XCTAssertEqual(during, going, "while the tool runs")
        XCTAssertEqual(fixture.ownerCommands.turns.last, .going)
        XCTAssertEqual(fixture.ownerCommands.atEvents.last, false)
        let current = await running.daemon.shared.snapshot()
        let row = try XCTUnwrap(current?.agents.first { $0.pid == claude.identity.pid })
        XCTAssertEqual(row.conversation?.length, 2, "the window is told of it")

        // The hooks after it read the same file on, and say nothing twice.
        try await hook("PostToolUse", at: 20)
        try await hook("Stop", answer: "Зелёные.", at: 21)
        await running.daemon.runSamplingCycle()
        let after = try await said(running)
        XCTAssertEqual(after, going + [[.string("answer"), .string("Зелёные.")]])
        await running.runtime.shutdown()
    }

    /// A text the book has from before the helper restarted, in whole
    /// seconds, is not said again when the agent's file is read anew; the
    /// last text of a turn the owner's Esc cut is its answer.
    func testATextReadAgainIsNotSaidTwiceAndACutTurnsLastIsItsAnswer() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        func hook(_ event: String, prompt: String? = nil, at: TimeInterval) async throws {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .claude, event: event, sessionID: Self.sessionA,
                cwdBasename: "project", timestamp: Self.now.addingTimeInterval(at), prompt: prompt
            )), context: .unknown)
        }
        try await hook("UserPromptSubmit", prompt: "правь", at: 0)
        let written = Self.now.addingTimeInterval(1.5)
        fixture.ownerCommands.wrote(.between, "Правлю.", at: written, vendor: .claude, sessionID: Self.sessionA)
        try await hook("PreToolUse", at: 2)
        // Read again, as after a restart, a second earlier than kept.
        fixture.ownerCommands.wrote(.between, "Правлю.", at: written, vendor: .claude, sessionID: Self.sessionA)
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "PostToolUse", sessionID: Self.sessionA, cwdBasename: "project",
            timestamp: Self.now.addingTimeInterval(3)
        )), context: .unknown)
        fixture.ownerCommands.wrote(
            .unanswered, "Начинаю вторую правку.", at: Self.now.addingTimeInterval(4), vendor: .claude,
            sessionID: Self.sessionA
        )
        try await hook("Interrupt", at: 5)

        let entries = try await said(running)
        XCTAssertEqual(entries, [
            [.string("prompt"), .string("правь")],
            [.string("aside"), .string("Правлю.")],
            [.string("answer"), .string("Начинаю вторую правку.")],
        ])
        XCTAssertEqual(fixture.ownerCommands.turns.last, .cut)
        await running.runtime.shutdown()
    }

    /// A command the owner ran with `!` that is still the last thing said is
    /// not said again when the helper restarts and a cycle reads the agent's
    /// file anew: the book kept its moment in whole seconds, and the file has
    /// it later by a part of one (the review of task 568). The same command
    /// run again later stands again.
    func testACommandReadAgainAfterARestartIsNotSaidTwice() async throws {
        let claude = Self.process(
            pid: 7_374, parentPID: 1, startedAgo: 3_600,
            path: "/private/home/.local/share/claude/versions/2.1.300", basename: "claude"
        )
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true), processes: [[claude]]
        )
        defer { fixture.remove() }
        fixture.sessionMetadataByPID = [
            claude.identity.pid: AgentSessionMetadata(name: "claude-a", reportedState: nil, sessionID: Self.sessionA),
        ]
        func ran(at: TimeInterval) {
            fixture.ownerCommands.ran(
                "ls", at: Self.now.addingTimeInterval(at), vendor: .claude, sessionID: Self.sessionA
            )
        }
        let first = try await fixture.start()
        await first.daemon.runSamplingCycle()
        ran(at: 5.5)
        await first.daemon.runSamplingCycle()
        let once: [[JSONValue]] = [[.string("prompt"), .string("!ls")]]
        let before = try await said(first)
        XCTAssertEqual(before, once)
        await first.runtime.shutdown()

        let again = try await fixture.start()
        ran(at: 5.5)
        await again.daemon.runSamplingCycle()
        let readAgain = try await said(again)
        XCTAssertEqual(readAgain, once)

        ran(at: 9)
        await again.daemon.runSamplingCycle()
        let ranAgain = try await said(again)
        XCTAssertEqual(ranAgain, once + once)
        await again.runtime.shutdown()
    }

    /// What codex sent the owner while its turn went on stands in the
    /// conversation as a `message`, read in a cycle, before any hook; read
    /// again, as after a restart, it is not said twice; and it ends no turn:
    /// the summary's answer is the `Stop`'s alone, and the text before the
    /// message is not the one right before the answer (task 400).
    func testACodexMessageMidTurnStandsInTheConversationAndEndsNoTurn() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        func hook(_ event: String, prompt: String? = nil, answer: String? = nil, at: TimeInterval) async throws {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .codex, event: event, sessionID: Self.sessionA,
                cwdBasename: "project", timestamp: Self.now.addingTimeInterval(at), prompt: prompt, answer: answer
            )), context: .unknown)
        }
        func wrote(_ kind: ConversationSaid.Kind, _ text: String, at: TimeInterval) {
            fixture.ownerCommands.wrote(
                kind, text, at: Self.now.addingTimeInterval(at), vendor: .codex, sessionID: Self.sessionA
            )
        }
        let long = "Проверил обе сборки, теперь сравниваю их размеры."
        let asked = "Какой вид взять?\n- Короткий\n- Полный"
        try await hook("UserPromptSubmit", prompt: "собери", at: 0)
        wrote(.between, long, at: 1)
        wrote(.message, asked, at: 2.5)
        await running.daemon.takeOwnerCommands(vendor: .codex, sessionID: Self.sessionA)
        let before = running.daemon.sessionSummaries.summary(vendor: .codex, ids: [Self.sessionA])?.answers
        XCTAssertEqual(before?.count ?? 0, 0, "no answer yet")
        wrote(.message, asked, at: 2.5)
        XCTAssertEqual(fixture.ownerCommands.atEvents.last, false)
        try await hook("Stop", answer: "Готово.", at: 4)
        // The hook's own readings look for a file missed before at once.
        XCTAssertEqual(fixture.ownerCommands.atEvents.last, true)
        XCTAssertEqual(fixture.codexTurnFailures.atEvents.last, true)

        let answer = try await running.daemon.handle(
            .describeConversation(key: "codex:\(Self.sessionA.lowercased())")
        )
        guard case let .array(entries)? = answer.payload["entries"] else { return XCTFail("no entries") }
        XCTAssertEqual(entries.map { entry -> [JSONValue?] in
            guard case let .object(entry) = entry else { return [] }
            return [entry["kind"], entry["text"]]
        }, [
            [.string("prompt"), .string("собери")],
            [.string("aside"), .string(long)],
            [.string("message"), .string(asked)],
            [.string("answer"), .string("Готово.")],
        ])
        XCTAssertEqual(
            running.daemon.sessionSummaries.summary(vendor: .codex, ids: [Self.sessionA])?.answers?.map(\.text),
            ["Готово."]
        )
        await running.runtime.shutdown()
    }

    /// A turn the guard sent back is one turn with the one that follows:
    /// its next `Stop` gives the summary the whole turn's answer in the place
    /// of the first, whichever of the `Stop` and the guard's word came
    /// first, and «ответов: N» counts turns (the review of task 340's
    /// design, finding 1). Both answers stay in the conversation.
    func testATurnTheGuardSentBackIsOneAnswer() async throws {
        for wordFirst in [false, true] {
            let fixture = try Self.fixture()
            defer { fixture.remove() }
            let running = try await fixture.start()
            await running.daemon.runSamplingCycle()
            func hook(_ event: String, prompt: String? = nil, answer: String? = nil, at: TimeInterval) async throws {
                _ = try await running.daemon.handle(.hookEvent(HookEvent(
                    vendor: .claude, event: event, sessionID: Self.sessionA,
                    cwdBasename: "project", timestamp: Self.now.addingTimeInterval(at), prompt: prompt, answer: answer
                )), context: .unknown)
            }
            try await hook("UserPromptSubmit", prompt: "сделай", at: 0)
            if wordFirst { try await hook(HookEvent.stopSentBack, at: 2) }
            try await hook("Stop", answer: "Сделал.", at: 2)
            if !wordFirst { try await hook(HookEvent.stopSentBack, at: 2) }
            fixture.ownerCommands.wrote(
                .between, "Пишу.", at: Self.now.addingTimeInterval(3), vendor: .claude,
                sessionID: Self.sessionA
            )
            try await hook("PreToolUse", at: 3)
            try await hook("Stop", answer: "Готово.", at: 4)
            // The text between calls, shorter than the last, is not in it.
            XCTAssertEqual(answers(running), ["Сделал.\n\nГотово."], "word first: \(wordFirst)")
            // The next turn's answer is its own.
            try await hook("UserPromptSubmit", prompt: "дальше", at: 5)
            try await hook("Stop", answer: "Дальше.", at: 6)
            XCTAssertEqual(answers(running), ["Дальше."], "word first: \(wordFirst)")
            let entries = try await said(running)
            XCTAssertEqual(entries.filter { $0.first == .string("answer") }, [
                [.string("answer"), .string("Сделал.")],
                [.string("answer"), .string("Готово.")],
                [.string("answer"), .string("Дальше.")],
            ])
            await running.runtime.shutdown()
        }
    }

    /// The same without an owner's message between: the turn sent back is
    /// one answer, the whole turn's.
    func testATurnSentBackGivesTheWholeTurnsAnswer() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        func hook(_ event: String, prompt: String? = nil, answer: String? = nil, at: TimeInterval) async throws {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .claude, event: event, sessionID: Self.sessionA,
                cwdBasename: "project", timestamp: Self.now.addingTimeInterval(at), prompt: prompt, answer: answer
            )), context: .unknown)
        }
        try await hook("UserPromptSubmit", prompt: "сделай", at: 0)
        try await hook("Stop", answer: "Сделал.", at: 2)
        try await hook(HookEvent.stopSentBack, at: 2)
        try await hook("Stop", answer: "Готово.", at: 4)
        // A turn not sent back is a turn of its own.
        try await hook("Stop", answer: "Ещё.", at: 6)

        XCTAssertEqual(answers(running), ["Сделал.\n\nГотово.", "Ещё."])
        await running.runtime.shutdown()
    }

    /// The answers the summary of the session A in Claude Code keeps.
    private func answers(_ running: RunningDaemon) -> [String]? {
        running.daemon.sessionSummaries.summary(vendor: .claude, ids: [Self.sessionA])?.answers?.map(\.text)
    }

    /// The kinds and words of the session A's conversation in Claude Code.
    private func said(_ running: RunningDaemon) async throws -> [[JSONValue]] {
        let key = "claude:\(Self.sessionA.lowercased())"
        let answer = try await running.daemon.handle(.describeConversation(key: key))
        guard case let .array(entries)? = answer.payload["entries"] else { return [] }
        return entries.map { entry -> [JSONValue] in
            guard case let .object(entry) = entry else { return [] }
            return [entry["kind"] ?? .null, entry["text"] ?? .null]
        }
    }

    /// The picker's question stands in the conversation right before the
    /// owner's answer to it, the agent's words: «сейчас в беседе мы
    /// показываем только ответы. нужен вопрос» (the owner's task 75,
    /// 2026-12-03).
    func testAPickersQuestionStandsBeforeTheOwnersAnswer() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let picked = "\u{1C}Имя →\u{1D} Worktree"
        // The scheduler armed with the answer's words, its marks folded
        // away, hides neither the question nor the answer (task 132's
        // second review).
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "PostToolUse", sessionID: Self.sessionA,
            cwdBasename: "project", timestamp: Self.now, scheduledPrompt: "Имя → Worktree"
        )), context: .unknown)
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "UserPromptSubmit", sessionID: Self.sessionA,
            cwdBasename: "project", timestamp: Self.now, prompt: "назови блок"
        )), context: .unknown)
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "PostToolUse", sessionID: Self.sessionA,
            cwdBasename: "project", timestamp: Self.now, prompt: picked,
            question: "**Имя**\nКак назвать блок?\n- Worktree"
        )), context: .unknown)

        let key = "claude:\(Self.sessionA.lowercased())"
        let answer = try await running.daemon.handle(.describeConversation(key: key))
        guard case let .array(entries)? = answer.payload["entries"] else { return XCTFail("no entries") }
        XCTAssertEqual(entries.map { entry -> [JSONValue] in
            guard case let .object(entry) = entry else { return [] }
            return [entry["kind"] ?? .null, entry["text"] ?? .null]
        }, [
            [.string("prompt"), .string("назови блок")],
            [.string("question"), .string("**Имя**\nКак назвать блок?\n- Worktree")],
            [.string("prompt"), .string(picked)],
        ])
        await running.runtime.shutdown()
    }

    /// A picker sent with no question answered leaves its questions in the
    /// conversation alone, with no prompt after them: «сейчас в ленте во
    /// втором вопросе непонятно, что я не ответил» (the owner's task 209,
    /// 2026-12-10).
    func testAPickerSentUnansweredLeavesItsQuestionsAlone() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "UserPromptSubmit", sessionID: Self.sessionA,
            cwdBasename: "project", timestamp: Self.now, prompt: "спроси меня"
        )), context: .unknown)
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "PostToolUse", sessionID: Self.sessionA,
            cwdBasename: "project", timestamp: Self.now, question: "**Имя**\nКак назвать блок?\n- Worktree"
        )), context: .unknown)

        let key = "claude:\(Self.sessionA.lowercased())"
        let answer = try await running.daemon.handle(.describeConversation(key: key))
        guard case let .array(entries)? = answer.payload["entries"] else { return XCTFail("no entries") }
        XCTAssertEqual(entries.map { entry -> [JSONValue] in
            guard case let .object(entry) = entry else { return [] }
            return [entry["kind"] ?? .null, entry["text"] ?? .null]
        }, [
            [.string("prompt"), .string("спроси меня")],
            [.string("question"), .string("**Имя**\nКак назвать блок?\n- Worktree")],
        ])
        await running.runtime.shutdown()
    }

    /// A command the owner ran with `!` in codex, whose turn calls no hook at
    /// all, stands in the conversation at the next cycle, the row's mark
    /// grown with it: «в codex !ls появляется только, когда после него я
    /// пишу обычный промпт» (the owner, 2026-11-28).
    func testACodexCommandStandsAtTheNextCycleWithoutAHook() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let key = "codex:\(Self.sessionA.lowercased())"

        fixture.ownerCommands.ran(
            "ls", at: Self.now.addingTimeInterval(-5), vendor: .codex, sessionID: Self.sessionA
        )
        await running.daemon.runSamplingCycle()

        let row = try await Self.row(of: running)
        XCTAssertEqual(row.conversation, ConversationMark(key: key, length: 1))
        let answer = try await running.daemon.handle(.describeConversation(key: key))
        guard case let .array(entries)? = answer.payload["entries"],
              case let .object(entry)? = entries.first
        else { return XCTFail("no entries") }
        XCTAssertEqual(entry["kind"], .string("prompt"))
        XCTAssertEqual(entry["text"], .string("!ls"))
        await running.runtime.shutdown()
    }

    /// The session's own conversation: the owner's messages whole and the
    /// answers, one after another, on its row by key and length, kept in a
    /// file while the owner keeps them so, gone when `/clear` ends it.
    /// «сделать свою собственную историю переписки» (the owner, 2026-11-12).
    func testTheConversationKeepsTheMessagesWholeAndTheAnswers() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        func hook(
            _ event: String, vendor: AgentVendor = .codex, reason: String? = nil, prompt: String? = nil,
            answer: String? = nil
        ) async throws {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: vendor, event: event, sessionID: Self.sessionA,
                cwdBasename: "project", timestamp: Self.now, stopReason: reason, prompt: prompt, answer: answer
            )), context: .unknown)
        }
        let long = "почини\n\n\n  панель " + String(repeating: "ж", count: SessionSummary.longestAsk)

        try await hook("UserPromptSubmit", prompt: long)
        try await hook("Stop", answer: "Починил.\n\n- ряд")

        // The field keeps its own cut.
        let summary = try await Self.summary(of: running)
        XCTAssertEqual(summary?.ask, SessionSummary.askText(long))
        let key = "codex:\(Self.sessionA.lowercased())"
        let row = try await Self.row(of: running)
        XCTAssertEqual(row.conversation, ConversationMark(key: key, length: 2))
        let wire = try ProtocolCodec.encodeDomain(row)
        XCTAssertEqual(wire["conversation"], .object(["key": .string(key), "length": .number(2)]))

        let answer = try await running.daemon.handle(.describeConversation(key: key))
        XCTAssertEqual(answer.type, "conversation")
        guard case let .array(entries)? = answer.payload["entries"] else { return XCTFail("no entries") }
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries.first, .object([
            "kind": .string("prompt"), "text": .string(long), "at": .string("2033-05-18T03:33:20.000Z"),
        ]))
        guard case let .object(said)? = entries.last else { return XCTFail("no answer") }
        XCTAssertEqual(said["kind"], .string("answer"))
        XCTAssertEqual(said["text"], .string("Починил.\n\n- ряд"))
        XCTAssertEqual(answer.payload["from"], .number(0))
        XCTAssertEqual(answer.payload["dropped"], .number(0))
        // Asked again from where it stopped, the window reads what it has not.
        guard case let .string(run)? = answer.payload["run"] else { return XCTFail("no run") }
        let tail = try await running.daemon.handle(.describeConversation(key: key, since: 1, run: run))
        XCTAssertEqual(tail.payload["from"], .number(1))
        guard case let .array(rest)? = tail.payload["entries"] else { return XCTFail("no entries") }
        XCTAssertEqual(rest, [entries[1]])

        // The next cycle builds the row again with it.
        await running.daemon.runSamplingCycle()
        let again = try await Self.row(of: running)
        XCTAssertEqual(again.conversation?.length, 2)

        // On disk always («Беседу хранить всегда на диске», the owner's
        // task 296, 2026-12-13), and an update of the settings keeps it.
        let file = fixture.root.appendingPathComponent("conversations/codex-\(Self.sessionA.lowercased()).jsonl")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        let settings = await running.daemon.shared.settings()
        _ = try await running.daemon.handle(.updateSettings(settings), context: .inProcess)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))

        // The agent leaving keeps it: it may take the conversation up again
        // under the same id, as `--resume` does («старых записей нет», the
        // owner, 2026-11-25).
        try await hook("SessionEnd", reason: "other")
        let left = try await running.daemon.handle(.describeConversation(key: key))
        guard case let .array(still)? = left.payload["entries"] else { return XCTFail("no entries") }
        XCTAssertEqual(still.count, 2)

        // `/clear` ends Claude Code's conversation, and it goes.
        let claude = "claude:\(Self.sessionA.lowercased())"
        try await hook("UserPromptSubmit", vendor: .claude, prompt: "привет")
        for reason in ["prompt_input_exit", "other", "logout", "resume"] {
            try await hook("SessionEnd", vendor: .claude, reason: reason)
            let kept = try await running.daemon.handle(.describeConversation(key: claude))
            guard case let .array(said)? = kept.payload["entries"] else { return XCTFail("no entries") }
            XCTAssertEqual(said.count, 1, reason)
        }
        try await hook("SessionEnd", vendor: .claude, reason: "clear")
        let gone = try await running.daemon.handle(.describeConversation(key: claude))
        XCTAssertEqual(gone.payload["entries"], .array([]))
        await running.runtime.shutdown()
    }

    /// The pictures sent with the owner's words stand with them in History,
    /// copies of the helper's own the window reads by their whole paths; one
    /// that cannot be is passed over, the words written all the same (task
    /// 405, requirements 1, 5 and 6).
    func testThePicturesOfAPromptStandWithItInTheConversation() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        let shot = fixture.root.appendingPathComponent("shot.png")
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2])
        try png.write(to: shot)
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "UserPromptSubmit", sessionID: Self.sessionA, cwdBasename: "project",
            timestamp: Self.now, prompt: "[Image #1] [Image #2] вот так",
            pictures: [shot.path, fixture.root.appendingPathComponent("gone.png").path]
        )), context: .unknown)
        try FileManager.default.removeItem(at: shot)

        let key = "claude:\(Self.sessionA.lowercased())"
        let answer = try await running.daemon.handle(.describeConversation(key: key))
        guard case let .array(entries)? = answer.payload["entries"], case let .object(prompt)? = entries.first
        else { return XCTFail("no prompt") }
        XCTAssertEqual(prompt["text"], .string("[Image #1] [Image #2] вот так"))
        guard case let .array(pictures)? = prompt["pictures"], case let .string(path)? = pictures.first
        else { return XCTFail("no pictures") }
        XCTAssertEqual(pictures.count, 1)
        XCTAssertTrue(path.hasPrefix(fixture.root.appendingPathComponent("conversations").path + "/"))
        XCTAssertEqual(FileManager.default.contents(atPath: path), png, "a copy, there after the file went")
        XCTAssertNil(prompt["of"])
        await running.runtime.shutdown()
    }

    /// codex's hook gives no pictures: its file does, read at the session's
    /// next event, and they stand at the prompt the hook wrote, by its place,
    /// which the window is told (task 405).
    func testCodexPicturesStandAtTheirPromptByItsPlace() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        func hook(_ event: String, prompt: String? = nil) async throws {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .codex, event: event, sessionID: Self.sessionA, cwdBasename: "project",
                timestamp: Self.now, prompt: prompt
            )), context: .unknown)
        }
        try await hook("UserPromptSubmit", prompt: "Какого цвета?")
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 9])
        fixture.ownerCommands.wrote(
            ConversationSaid(
                kind: .pictures, text: "Какого цвета?", at: fixture.clock.now().addingTimeInterval(0.1),
                pictures: [(png, "png")]
            ),
            vendor: .codex, sessionID: Self.sessionA
        )
        try await hook("PreToolUse")

        let key = "codex:\(Self.sessionA.lowercased())"
        let answer = try await running.daemon.handle(.describeConversation(key: key))
        guard case let .array(entries)? = answer.payload["entries"], entries.count == 2,
              case let .object(pictures) = entries[1] else { return XCTFail("no pictures: \(answer.payload)") }
        XCTAssertEqual(pictures["kind"], .string("pictures"))
        XCTAssertEqual(pictures["of"], .number(0))
        guard case let .array(paths)? = pictures["pictures"], case let .string(path)? = paths.first
        else { return XCTFail("no paths") }
        XCTAssertEqual(FileManager.default.contents(atPath: path), png)
        await running.runtime.shutdown()
    }

    /// The reminder reaches the session through the box its guard reads,
    /// from its own calls of tools, not a subagent's, and not the lease's box.
    func testAWorkingSessionIsRemindedOfItsLineAtItsNextCommand() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        func say(_ now: String) async throws {
            _ = try await running.daemon.handle(
                .setSummary(overall: "Чиню панель", now: now, suggestions: nil), context: Self.callerA
            )
        }
        func tool(_ event: String, tookStep: Bool = false, subagent: String? = nil) async throws {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .codex, event: event, sessionID: Self.sessionA, cwdBasename: "project",
                timestamp: fixture.clock.now(), subagentID: subagent, tookStep: tookStep
            )), context: .unknown)
        }
        let socket = try await running.daemon.requireFoundation().paths.socketURL
        let box = LeaseNoticeBox(socketURL: socket, folder: LeaseNoticeBox.summaryFolder)
        try await say("читаю тесты")

        fixture.clock.advance(by: 2 * 60)
        try await tool("PostToolUse", tookStep: true)
        fixture.clock.advance(by: 60)
        try await tool("PreToolUse", subagent: "agent-1")
        XCTAssertNil(box.take(vendor: .codex, sessionID: Self.sessionA), "a subagent's call")
        try await tool("PreToolUse")
        let step = try XCTUnwrap(box.take(vendor: .codex, sessionID: Self.sessionA))
        XCTAssertTrue(step.hasPrefix("Saqlume: you took up a step of your task list"), step)
        XCTAssertNil(LeaseNoticeBox(socketURL: socket).take(vendor: .codex, sessionID: Self.sessionA))

        try await say("пишу код")
        fixture.clock.advance(by: 9 * 60)
        try await tool("PreToolUse")
        XCTAssertNil(box.take(vendor: .codex, sessionID: Self.sessionA))
        fixture.clock.advance(by: 60)
        try await tool("PostToolUse")
        let still = try XCTUnwrap(box.take(vendor: .codex, sessionID: Self.sessionA))
        XCTAssertTrue(still.contains(#"line "now" was last said 10 minutes ago"#), still)
        await running.runtime.shutdown()
    }

    /// The owner's message leaves the session's suggestions due, for the
    /// stop guard to send its turn back once (`SummaryStopGuard`); the
    /// suggestions take the notice away, an empty list as much as any. A
    /// session that never said a line owes none: it may have no tool to say
    /// it with.
    func testTheOwnersMessageLeavesSuggestionsDueUntilTheyCome() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        func prompt() async throws {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .codex, event: "UserPromptSubmit", sessionID: Self.sessionA,
                cwdBasename: "project", timestamp: fixture.clock.now(), prompt: "почини"
            )), context: .unknown)
        }
        func say(now: String?, suggestions: [String]?) async throws {
            _ = try await running.daemon.handle(
                .setSummary(overall: "Чиню панель", now: now, suggestions: suggestions), context: Self.callerA
            )
        }
        let socket = try await running.daemon.requireFoundation().paths.socketURL
        let due = LeaseNoticeBox(socketURL: socket, folder: LeaseNoticeBox.summaryDueFolder)

        try await prompt()
        XCTAssertNil(due.take(vendor: .codex, sessionID: Self.sessionA), "no line said yet")

        try await say(now: "читаю тесты", suggestions: nil)
        try await prompt()
        try await say(now: "пишу код", suggestions: nil)
        XCTAssertNotNil(due.take(vendor: .codex, sessionID: Self.sessionA), "a line without the suggestions")

        try await prompt()
        try await say(now: nil, suggestions: ["покажи"])
        XCTAssertNil(due.take(vendor: .codex, sessionID: Self.sessionA), "the suggestions came")

        try await prompt()
        try await say(now: nil, suggestions: [])
        XCTAssertNil(due.take(vendor: .codex, sessionID: Self.sessionA), "none to suggest is an answer too")
        await running.runtime.shutdown()
    }

    /// A turn the owner did not start leaves the suggestions due from a
    /// session that has said a line, in a notice of its own kind, and with
    /// suggestions of the turn before too: they were for the report before
    /// (task 437, after task 57 asked them only of a session with none). A
    /// line of the window clears neither the suggestions nor the owner's
    /// message on the field (task 57).
    func testATurnTheOwnerDidNotStartLeavesSuggestionsDue() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        func event(prompt: String? = nil, notice: Bool = false, subagent: String? = nil) async throws {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .codex, event: "UserPromptSubmit", sessionID: Self.sessionA,
                cwdBasename: "project", timestamp: fixture.clock.now(), subagentID: subagent,
                prompt: prompt, startedByNotice: notice
            )), context: .unknown)
        }
        func say(suggestions: [String]?) async throws {
            _ = try await running.daemon.handle(
                .setSummary(overall: "Чиню панель", now: "пишу код", suggestions: suggestions), context: Self.callerA
            )
        }
        let socket = try await running.daemon.requireFoundation().paths.socketURL
        let due = LeaseNoticeBox(socketURL: socket, folder: LeaseNoticeBox.summaryDueFolder)
        let window = "Saqlume: Владелец закрыл задачу 56 «Сессии не видят инструкцию»."
        // An event of the tracker's stages is the window's line too (task 64).
        let stageEvent = "[event 56-1] Saqlume: the owner accepted stage \"Design\" of task 56 "
            + "\"Sessions miss the instruction\": go on to the next stage with set_stage."

        try await event(notice: true)
        try await event(prompt: window)
        XCTAssertNil(due.read(vendor: .codex, sessionID: Self.sessionA), "nothing said at all")
        // The owner's message makes a summary, and still no line is said.
        try await event(prompt: "посмотри")
        try await event(notice: true)
        try await event(prompt: window)
        XCTAssertNil(due.read(vendor: .codex, sessionID: Self.sessionA), "no line said yet")
        // Suggestions alone say that the session has the tool.
        _ = try await running.daemon.handle(
            .setSummary(overall: nil, now: nil, suggestions: ["покажи"]), context: Self.callerA)
        try await event(notice: true)
        XCTAssertEqual(due.take(vendor: .codex, sessionID: Self.sessionA), SummaryStopGuard.noticeTurnMark)

        try await event(prompt: "почини")
        try await say(suggestions: ["покажи"])
        try await event(notice: true)
        XCTAssertEqual(
            due.take(vendor: .codex, sessionID: Self.sessionA), SummaryStopGuard.noticeTurnMark,
            "the suggestions were for the report before")
        try await event(prompt: window)
        XCTAssertEqual(
            due.take(vendor: .codex, sessionID: Self.sessionA), SummaryStopGuard.noticeTurnMark,
            "the window's line is no message")
        try await event(prompt: stageEvent)
        XCTAssertEqual(
            due.take(vendor: .codex, sessionID: Self.sessionA), SummaryStopGuard.noticeTurnMark,
            "an event of the stages is no message")
        let kept = try await Self.summary(of: running)
        XCTAssertEqual(kept?.suggestions, ["покажи"])
        XCTAssertEqual(kept?.ask, "почини")

        try await say(suggestions: [])
        try await event(notice: true, subagent: "agent-1")
        XCTAssertNil(due.read(vendor: .codex, sessionID: Self.sessionA), "a subagent's turn")
        try await event(notice: true)
        XCTAssertEqual(due.read(vendor: .codex, sessionID: Self.sessionA), SummaryStopGuard.noticeTurnMark)
        try await say(suggestions: ["дальше"])
        XCTAssertNil(due.read(vendor: .codex, sessionID: Self.sessionA), "the suggestions came")

        try await say(suggestions: [])
        try await event(prompt: window)
        XCTAssertEqual(due.take(vendor: .codex, sessionID: Self.sessionA), SummaryStopGuard.noticeTurnMark)
        try await event(prompt: stageEvent)
        XCTAssertEqual(due.take(vendor: .codex, sessionID: Self.sessionA), SummaryStopGuard.noticeTurnMark)

        // The owner's message waiting is not made a notice's.
        try await event(prompt: "проверь")
        try await event(notice: true)
        try await event(prompt: window)
        XCTAssertEqual(due.take(vendor: .codex, sessionID: Self.sessionA), "due")

        // A turn of the session's own scheduler takes away a notice left
        // before it, as one heard after its turn ended, and leaves the owner's.
        try await event(notice: true)
        XCTAssertEqual(due.read(vendor: .codex, sessionID: Self.sessionA), SummaryStopGuard.noticeTurnMark)
        try await event()
        XCTAssertNil(due.read(vendor: .codex, sessionID: Self.sessionA), "a scheduled turn")
        try await event(prompt: "ещё")
        try await event()
        XCTAssertEqual(due.read(vendor: .codex, sessionID: Self.sessionA), "due")
        // A turn the owner cut short owes nothing.
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .codex, event: "Interrupt", sessionID: Self.sessionA,
            cwdBasename: "project", timestamp: fixture.clock.now()
        )), context: .unknown)
        XCTAssertNil(due.read(vendor: .codex, sessionID: Self.sessionA), "interrupted")
        // Words that only look like the window's are the owner's.
        try await event(prompt: "Saqlume:почему нет подсказок?")
        XCTAssertEqual(due.take(vendor: .codex, sessionID: Self.sessionA), "due")
        // A session that said it may be ended owes no suggestions, only the
        // word again after a turn that took it back.
        try await Self.own(running)
        _ = try await running.daemon.handle(.readyToEnd, context: Self.callerA)
        try await event(notice: true)
        try await event(prompt: window)
        XCTAssertEqual(
            due.read(vendor: .codex, sessionID: Self.sessionA), SummaryStopGuard.readyTurnMark, "ready to end")

        // The owner's writing system is read from the message whole: the
        // field's cut ends inside the quote.
        let rule = String(repeating: "Before you end a turn, pass suggestions to set_summary. ", count: 15)
        try await event(prompt: "Объясни простыми словами следующую инструкцию: «\(rule)»")
        let owners = LeaseNoticeBox(socketURL: socket, folder: LeaseNoticeBox.ownerScriptFolder)
        XCTAssertEqual(owners.read(vendor: .codex, sessionID: Self.sessionA), "Cyrillic")
        await running.runtime.shutdown()
    }

    /// A session that says `ready_to_end` owes no suggestions: the window
    /// ends it once its turn is over, and a turn sent back for ways to go
    /// on held its end for ten seconds (the tracker's probe of 2026-11-27,
    /// «удаляло почему-то долго»).
    func testReadyToEndTakesTheSuggestionsDueAway() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(
            .setSummary(overall: "Веду эпик", now: "жду владельца", suggestions: nil), context: Self.callerA
        )
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .codex, event: "UserPromptSubmit", sessionID: Self.sessionA,
            cwdBasename: "project", timestamp: fixture.clock.now(), prompt: "закругляйся"
        )), context: .unknown)
        let socket = try await running.daemon.requireFoundation().paths.socketURL
        let due = LeaseNoticeBox(socketURL: socket, folder: LeaseNoticeBox.summaryDueFolder)
        XCTAssertNotNil(due.read(vendor: .codex, sessionID: Self.sessionA), "the message left them due")
        try await Self.own(running)

        _ = try await running.daemon.handle(.readyToEnd, context: Self.callerA)
        XCTAssertNil(due.take(vendor: .codex, sessionID: Self.sessionA))
        await running.runtime.shutdown()
    }

    /// What the session says of its work goes into its conversation too,
    /// «Задача» and «Сейчас» (the owner, 2026-11-12), a line once.
    func testTheSessionsSummaryGoesIntoItsConversation() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()

        _ = try await running.daemon.handle(
            .setSummary(overall: "Чиню панель", now: "читаю тесты", suggestions: nil), context: Self.callerA
        )
        _ = try await running.daemon.handle(.setSummary(overall: nil, now: "пишу код", suggestions: nil), context: Self.callerA)
        _ = try await running.daemon.handle(
            .setSummary(overall: "Чиню панель", now: "пишу код", suggestions: nil), context: Self.callerA
        )

        let key = "codex:\(Self.sessionA.lowercased())"
        let row = try await Self.row(of: running)
        XCTAssertEqual(row.conversation, ConversationMark(key: key, length: 3))
        let answer = try await running.daemon.handle(.describeConversation(key: key))
        guard case let .array(entries)? = answer.payload["entries"] else { return XCTFail("no entries") }
        let said = entries.map { entry -> [JSONValue?] in
            guard case let .object(fields) = entry else { return [] }
            return [fields["kind"], fields["text"]]
        }
        XCTAssertEqual(said, [
            [.string("task"), .string("Чиню панель")],
            [.string("now"), .string("читаю тесты")],
            [.string("now"), .string("пишу код")],
        ])
        await running.runtime.shutdown()
    }

    /// The ways to go on the session gave go into its conversation after
    /// the answer that ends its turn, a line each: «добавь подсказки
    /// в историю» (the owner, 2026-11-26). Under each answer they go with,
    /// not once: «не вижу подсказок» (the owner, 2026-11-27).
    func testTheSuggestionsGoIntoTheConversationAfterTheAnswer() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        func stop(_ answer: String) async throws {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .codex, event: "Stop", sessionID: Self.sessionA,
                cwdBasename: "project", timestamp: Self.now, answer: answer
            )), context: .unknown)
        }

        _ = try await running.daemon.handle(
            .setSummary(overall: nil, now: nil, suggestions: ["да, собери", "почини тесты"]),
            context: Self.callerA
        )
        try await stop("Готово.")
        // The same ways under the next answer too.
        try await stop("Ещё готово.")
        _ = try await running.daemon.handle(
            .setSummary(overall: nil, now: nil, suggestions: ["закоммить"]), context: Self.callerA
        )
        try await stop("Проверил.")

        let key = "codex:\(Self.sessionA.lowercased())"
        let answer = try await running.daemon.handle(.describeConversation(key: key))
        guard case let .array(entries)? = answer.payload["entries"] else { return XCTFail("no entries") }
        let said = entries.map { entry -> [JSONValue?] in
            guard case let .object(fields) = entry else { return [] }
            return [fields["kind"], fields["text"]]
        }
        XCTAssertEqual(said, [
            [.string("answer"), .string("Готово.")],
            [.string("suggestions"), .string("да, собери\nпочини тесты")],
            [.string("answer"), .string("Ещё готово.")],
            [.string("suggestions"), .string("да, собери\nпочини тесты")],
            [.string("answer"), .string("Проверил.")],
            [.string("suggestions"), .string("закоммить")],
        ])
        await running.runtime.shutdown()
    }

    /// A turn a notice began writes no ways of the turn before under its
    /// answer: they were for the report before. The ways the session passes
    /// once the guard sent the turn back go under the answer at once, for
    /// the next `Stop` brings none when it ends without a word (task 437,
    /// the review's finding 1: under the new report stood the old ways).
    func testTheWaysOfAnotherTurnStayOffANoticeTurnsAnswer() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        func event(_ name: String, notice: Bool = false, answer: String? = nil) async throws {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .codex, event: name, sessionID: Self.sessionA,
                cwdBasename: "project", timestamp: fixture.clock.now(), answer: answer,
                startedByNotice: notice
            )), context: .unknown)
        }
        func say(_ ways: [String]) async throws {
            _ = try await running.daemon.handle(
                .setSummary(overall: "Чиню панель", now: nil, suggestions: ways), context: Self.callerA
            )
        }

        try await say(["что там с ревью?"])
        try await event("Stop", answer: "Ревью идёт.")
        fixture.clock.advance(by: 60)
        try await event("UserPromptSubmit", notice: true)
        fixture.clock.advance(by: 1)
        try await event("Stop", answer: "Ревью чистое, находок нет, ветка готова к вливанию. Запушить ветку?")
        try await event(HookEvent.stopSentBack)
        fixture.clock.advance(by: 1)
        try await say(["запушь"])
        // The session ends as it is told, without a word: no answer.
        try await event("Stop")

        // A notice's turn whose ways come before its end has them under it.
        fixture.clock.advance(by: 60)
        try await event("UserPromptSubmit", notice: true)
        fixture.clock.advance(by: 1)
        try await say(["влей"])
        try await event("Stop", answer: "Запушено.")

        // A quiet turn of a line of the window keeps the ways under its
        // answer: its prompt spends those above (round 2, finding 1).
        fixture.clock.advance(by: 60)
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .codex, event: "UserPromptSubmit", sessionID: Self.sessionA,
            cwdBasename: "project", timestamp: fixture.clock.now(),
            prompt: "Saqlume: Владелец закрыл задачу 56 «Сессии не видят инструкцию»."
        )), context: .unknown)
        fixture.clock.advance(by: 1)
        try await event("Stop", answer: "Принято.")

        let key = "codex:\(Self.sessionA.lowercased())"
        let answer = try await running.daemon.handle(.describeConversation(key: key))
        guard case let .array(entries)? = answer.payload["entries"] else { return XCTFail("no entries") }
        let said = entries.compactMap { entry -> [JSONValue?]? in
            guard case let .object(fields) = entry, fields["kind"] != .string("task") else { return nil }
            return [fields["kind"], fields["text"]]
        }
        XCTAssertEqual(said, [
            [.string("answer"), .string("Ревью идёт.")],
            [.string("suggestions"), .string("что там с ревью?")],
            [.string("answer"), .string("Ревью чистое, находок нет, ветка готова к вливанию. Запушить ветку?")],
            [.string("suggestions"), .string("запушь")],
            [.string("answer"), .string("Запушено.")],
            [.string("suggestions"), .string("влей")],
            [.string("prompt"), .string("Saqlume: Владелец закрыл задачу 56 «Сессии не видят инструкцию».")],
            [.string("answer"), .string("Принято.")],
            [.string("suggestions"), .string("влей")],
        ])
        await running.runtime.shutdown()
    }

    /// `ready_to_end` reaches the session's row and the wire, by the name
    /// the window reads.
    func testASessionSaysItMayBeEndedAndItsRowShowsIt() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        try await Self.own(running)

        let answer = try await running.daemon.handle(.readyToEnd, context: Self.callerA)

        XCTAssertEqual(answer.type, "ready_to_end_set")
        XCTAssertEqual(answer.payload["asks_owner"], .bool(true))
        XCTAssertEqual(answer.payload["shown"], .bool(true))
        XCTAssertNil(answer.payload["saved"])
        let rows = await running.daemon.shared.snapshot()
        let wire = try ProtocolCodec.encodeDomain(try XCTUnwrap(rows))
        guard case let .array(agents)? = wire["agents"],
              case let .object(row)? = agents.first(where: {
                  if case let .object(row) = $0 { return row["pid"] == .number(Double(Self.agentA.identity.pid)) }
                  return false
              }),
              case let .object(summary)? = row["summary"] else {
            return XCTFail("no summary on the wire")
        }
        XCTAssertNotNil(summary["ready_to_end_at"])
        await running.runtime.shutdown()
    }

    func testACallerOutsideEverySessionIsRefused() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()

        for context in [RequestContext(callerIdentity: Self.stranger.identity), .unknown] {
            for request in [HelperRouteRequest.setSummary(overall: "x", now: nil, suggestions: nil), .readyToEnd] {
                do {
                    _ = try await running.daemon.handle(request, context: context)
                    XCTFail("a word from nowhere went: \(request)")
                } catch let failure as any HelperRouteFailure {
                    XCTAssertEqual(failure.routeFailureCode, "not_in_a_session")
                    XCTAssertTrue(failure.routeFailureMessage.contains("summary"), failure.routeFailureMessage)
                }
            }
        }
        await running.runtime.shutdown()
    }

    // MARK: - Fixture

    private static func row(of running: RunningDaemon) async throws -> AgentSession {
        let current = await running.daemon.shared.snapshot()
        let snapshot = try XCTUnwrap(current)
        return try XCTUnwrap(snapshot.agents.first { $0.pid == agentA.identity.pid })
    }

    private static func summary(of running: RunningDaemon) async throws -> SessionSummary? {
        let current = await running.daemon.shared.snapshot()
        let snapshot = try XCTUnwrap(current)
        let row = try XCTUnwrap(snapshot.agents.first { $0.pid == agentA.identity.pid })
        return row.summary
    }

    private static func fixture() throws -> DaemonFixture {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[agentA, scriptA, stranger]]
        )
        fixture.sessionMetadataByPID = [
            agentA.identity.pid: AgentSessionMetadata(name: "summary-a", reportedState: nil, sessionID: sessionA),
        ]
        return fixture
    }

    /// The owner made the session theirs: only theirs offers its end (task
    /// 583).
    private static func own(_ running: RunningDaemon) async throws {
        let rows = await running.daemon.shared.snapshot()?.agents
        let row = try XCTUnwrap(rows?.first { $0.pid == agentA.identity.pid })
        _ = try await running.daemon.handle(.setSessionOwn(.session(row.id), own: true), context: .inProcess)
    }

    private static let callerA = RequestContext(callerIdentity: scriptA.identity)

    private static let agentA = process(
        pid: 4_242, parentPID: 1, startedAgo: 3_600,
        path: "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex",
        basename: "codex"
    )
    private static let scriptA = process(
        pid: 5_151, parentPID: 4_242, startedAgo: 60, path: "/usr/bin/python3", basename: "python3"
    )
    private static let stranger = process(
        pid: 6_161, parentPID: 1, startedAgo: 60, path: "/usr/bin/python3", basename: "python3"
    )

    private static func process(
        pid: Int32, parentPID: Int32, startedAgo: TimeInterval, path: String, basename: String
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(
                pid: pid,
                startTime: UInt64(now.addingTimeInterval(-startedAgo).timeIntervalSince1970 * 1_000_000),
                uid: getuid()
            ),
            parentPID: parentPID,
            resolvedExecutablePath: path,
            cwd: "/private/project",
            cpuPercent: MachineCPUShare(percent: 0),
            residentBytes: 1_024,
            basename: basename
        )
    }
}
