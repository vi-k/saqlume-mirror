import Foundation
@testable import SaqlumeCore
import XCTest

/// The questions codex asks while its turn goes on, answered from the
/// Conversation (task 518): their names, codex's reply to them, and which
/// of them are open.
final class CodexQuestionsTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let way = #"["request_user_input_async","item",0]"#
    private static let place = #"["request_user_input_async","item",1]"#

    private let ask = CodexAsk(
        id: "item",
        questions: [.init(title: "Какой вид?", options: ["Короткий", "Полный"]), .init(title: "Куда?", options: [])])

    private func envelope(_ json: String) -> String {
        "<send_user_message_question_reply>\n\(json)\n</send_user_message_question_reply>"
    }

    private func answer(_ name: String, _ question: String, _ answer: String) -> String {
        let fields = ["questionItemId": name, "question": question, "answer": answer]
        return String(decoding: try! JSONSerialization.data(withJSONObject: fields), as: UTF8.self)
    }

    // MARK: Read from codex's log

    /// The names are the ones of codex's own cases
    /// (`answered_question_tests.rs`, `state_tests.rs`, 0.180.0).
    func testAQuestionIsNamedAsCodexNamesIt() {
        XCTAssertEqual(ask.name(1), Self.place)
        let odd = CodexAsk(id: #"a/"b"é"#, questions: ask.questions)
        XCTAssertEqual(odd.name(0), #"["request_user_input_async","a/\"b\"é",0]"#)
    }

    func testTheQuestionsAreReadAsCodexShowsThem() {
        let given: [Any] = [
            ["title": "Какой вид?", "options": ["Короткий", String(repeating: "x", count: 513), "Полный"]],
            ["title": "Куда?", "options": NSNull()],
        ]
        XCTAssertEqual(CodexAsk(item: "item", questions: given), ask)
        XCTAssertNil(CodexAsk(item: nil, questions: given), "an older history's event has no id")
        XCTAssertNil(CodexAsk(item: "item", questions: []))
        XCTAssertNil(CodexAsk(item: "item", questions: NSNull()))
        XCTAssertNil(CodexAsk(item: "item", questions: [["text": "?"], given[1]]), "a place would name another")
    }

    /// Only questions no turn asks are left out, the earliest first.
    func testQuestionsPastTheRowsRoomLeaveTheEarliestOut() {
        let long = String(repeating: "x", count: 100_000)
        let asked = (1...3).compactMap {
            PendingCodexQuestion(
                CodexAsk(id: "n\($0)", questions: [.init(title: long, options: [])]),
                sessionID: "T", at: Self.now, answered: [])
        }
        XCTAssertEqual(PendingCodexQuestion.fitting(asked).map(\.id), ["n2:0", "n3:0"])
    }

    // MARK: The reply

    func testAReplyIsReadAsCodexReadsIt() {
        let one = answer(Self.way, "Какой вид?", "Полный"), two = answer(Self.place, "Куда?", "в docs\nи в README")
        let both = CodexQuestionReply(envelope("[\(one),\(two)]"))
        XCTAssertEqual(both?.answers.map(\.name), [Self.way, Self.place])
        XCTAssertEqual(both?.answers.last?.answer, "в docs\nи в README")
        XCTAssertEqual(CodexQuestionReply(envelope(one))?.answers.count, 1, "an answer alone, in no list")
        XCTAssertNotNil(CodexQuestionReply(
            "# Context from my IDE setup:\n- a.swift\n\n## My request for Codex:\n" + envelope("[\(one)]")))
        for broken in [envelope("[]"), envelope("[\(one)"), envelope(#"[{"answer":"да"}]"#), envelope("[\(one)]") + " ещё", "да"] {
            XCTAssertNil(CodexQuestionReply(broken), broken)
        }
    }

    /// Through the bridge, which drops a text that opens with a tag: the
    /// reply comes as the picker's answer does, its question beside it, and
    /// a broken one as it was sent.
    func testTheBridgeSendsTheReplyAsAnAnsweredQuestion() throws {
        func event(_ prompt: String) throws -> HookEvent {
            try HookSanitizer.sanitize(
                vendor: .codex,
                input: try JSONSerialization.data(withJSONObject: [
                    "session_id": "T", "cwd": "/tmp/project", "hook_event_name": "UserPromptSubmit",
                    "permission_mode": "default", "prompt": prompt,
                ]),
                receivedAt: Self.now)
        }
        let one = answer(Self.way, "Какой вид?", "Полный"), two = answer(Self.place, "Куда?", "в docs")
        let read = try event(envelope("[\(one),\(two)]"))
        XCTAssertEqual(read.answeredQuestions, [Self.way, Self.place])
        XCTAssertEqual(read.question, "Какой вид?\n\nКуда?")
        XCTAssertEqual(read.prompt, "\u{1C}Какой вид? →\u{1D} Полный; \u{1C}Куда? →\u{1D} в docs")

        // As the helper takes it over its socket.
        let encoded = try ProtocolCodec.encodeDomain(read)
        guard case let .hookEvent(taken) = try HelperRouteRequest.decode(kind: .hookEvent, payload: encoded) else {
            return XCTFail("not a hook event")
        }
        XCTAssertEqual(taken.answeredQuestions, [Self.way, Self.place])
        XCTAssertEqual(taken.question, read.question)
        XCTAssertEqual(taken.prompt, read.prompt)
        // Only codex's message names what it answers.
        for (key, value) in [("vendor", "claude"), ("event", "Stop")] {
            var other = encoded
            other[key] = .string(value)
            XCTAssertThrowsError(try HelperRouteRequest.decode(kind: .hookEvent, payload: other), value)
        }

        let broken = envelope("[\(one)")
        XCTAssertEqual(try event(broken).prompt, broken)
        XCTAssertNil(try event(broken).answeredQuestions)
        XCTAssertNil(try event("обычные слова").answeredQuestions)
        XCTAssertNil(try event("<task-notification>x</task-notification>").prompt, "still no words of the owner's")
    }

    // MARK: Which are open

    /// A question is open until an answer names it or the turn ends, by the
    /// book read again from its file as by the one that wrote it; no other
    /// message of the owner's takes it away.
    func testAQuestionIsOpenUntilItsAnswerOrTheTurnsEnd() {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("codex-questions-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let book = SessionConversationBook(folder: folder)
        func say(_ kind: ConversationEntryKind, _ text: String, _ after: TimeInterval, ask: CodexAsk? = nil, answers: [String]? = nil) {
            book.add(
                kind, text: text, vendor: .codex, sessionID: "T", at: Self.now + after, asks: ask != nil, ask: ask,
                answers: answers)
        }
        func open(_ after: TimeInterval, line: UInt = #line) -> [[String]] {
            let names = book.openAsks(sessionID: "T")
            XCTAssertEqual(
                SessionConversationBook(folder: folder, now: Self.now + after).openAsks(sessionID: "T"), names,
                "read again", line: line)
            return names.map(\.names)
        }
        say(.prompt, "сделай", 0)
        say(.message, "Какой вид?", 10.4, ask: ask)
        XCTAssertEqual(open(11), [[Self.way, Self.place]])
        say(.prompt, "и поправь README", 12)
        let later = CodexAsk(id: "later", questions: [.init(title: "Пушить?", options: ["Да"])])
        say(.message, "Пушить?", 14, ask: later)
        XCTAssertEqual(open(15), [[Self.way, Self.place], [later.name(0)]])

        let before = book.openAsks(sessionID: "T")[0]
        say(.prompt, "Полный", 16, answers: [Self.way])
        XCTAssertEqual(open(17), [[Self.place], [later.name(0)]])
        let left = book.openAsks(sessionID: "T")[0]
        XCTAssertNotEqual(left.id, before.id, "a card of its own for those left")
        XCTAssertEqual(left.questions.map(\.question), ["Куда?"])
        say(.prompt, "Да", 18, answers: ["later"])
        XCTAssertEqual(open(19), [[Self.place]], "named by its item, as older codex did")

        say(.answer, "Готово.", 20)
        XCTAssertEqual(open(21), [])

        // Cut by the owner: nothing in the book but that the turn stopped,
        // said once, a question asked before it and read after it too.
        say(.message, "Какой вид?", 30, ask: CodexAsk(id: "third", questions: ask.questions))
        XCTAssertEqual(open(31).count, 1)
        book.turnStopped(vendor: .codex, sessionID: "T", cut: true, at: Self.now + 33)
        book.turnStopped(vendor: .codex, sessionID: "T", cut: true, at: Self.now + 34)
        say(.message, "Поздно?", 32, ask: CodexAsk(id: "fourth", questions: ask.questions))
        XCTAssertEqual(open(35), [])
        let entries = book.conversation(vendor: .codex, ids: ["T"])?.entries ?? []
        XCTAssertEqual(entries.filter { $0.kind == .stopped }.count, 1)

        // Leaving a turn that has ended says nothing new; one that has not,
        // that it is over.
        say(.answer, "Готово.", 40)
        say(.suggestions, "влей", 40)
        book.turnStopped(vendor: .codex, sessionID: "T", cut: false, at: Self.now + 41)
        XCTAssertEqual(book.conversation(vendor: .codex, ids: ["T"])?.entries.last?.kind, .suggestions)
        say(.message, "Какой вид?", 42, ask: CodexAsk(id: "fifth", questions: ask.questions))
        book.turnStopped(vendor: .codex, sessionID: "T", cut: false, at: Self.now + 43)
        XCTAssertEqual(open(44), [])

        // More than eight at once stand all the same (the review of task
        // 518, finding 8).
        for number in 1...12 {
            say(.message, "\(number)?", 50 + Double(number), ask: CodexAsk(id: "n\(number)", questions: ask.questions))
        }
        XCTAssertEqual(open(70).count, 12)
        XCTAssertEqual(open(70).first?.first, CodexAsk(id: "n1", questions: []).name(0))

        book.turnStopped(vendor: .codex, sessionID: "none", cut: true, at: Self.now)
        XCTAssertNil(book.conversation(vendor: .codex, ids: ["none"]))
    }
}
