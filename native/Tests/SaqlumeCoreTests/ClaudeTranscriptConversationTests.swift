import Foundation
import XCTest
@testable import SaqlumeCore

/// The end of a conversation as Claude Code's transcript holds it, in the
/// entries the hooks give the book: «да, бери старые из журнала claude code»
/// (the owner, 2026-11-29). The lines are of the shape Claude Code 2.1.332
/// writes, with only the fields that matter.
final class ClaudeTranscriptConversationTests: XCTestCase {
    private static let start = Date(timeIntervalSince1970: 2_000_000_000)

    private var second = 0

    private func line(_ object: [String: Any]) -> String {
        second += 1
        var object = object
        object["timestamp"] = ProtocolCodec.wireMoment(Self.start + TimeInterval(second))
        object["isSidechain"] = object["isSidechain"] ?? false
        let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    private func user(_ content: Any, _ flags: [String: Any] = [:]) -> String {
        line(flags.merging(["type": "user", "message": ["role": "user", "content": content]]) { $1 })
    }

    private func assistant(_ blocks: [[String: Any]], sidechain: Bool = false) -> String {
        line(["type": "assistant", "isSidechain": sidechain, "message": ["role": "assistant", "content": blocks]])
    }

    private func text(_ words: String) -> [String: Any] { ["type": "text", "text": words] }

    private func tool(_ name: String, _ input: [String: Any] = [:]) -> [String: Any] {
        ["type": "tool_use", "id": "t", "name": name, "input": input]
    }

    private func result() -> String {
        user([["type": "tool_result", "tool_use_id": "t", "content": "a long output"]], ["toolUseResult": "x"])
    }

    private func entries(_ lines: [String], cut: Bool = false) -> [(ConversationEntryKind, String)] {
        ClaudeTranscriptConversation.entries(in: Data(lines.joined(separator: "\n").utf8), cut: cut)
            .map { ($0.kind, $0.text) }
    }

    /// The owner's message and the last text of each turn, as the hooks
    /// give them: the texts between tool calls are not the answer.
    func testThePromptsAndTheLastTextOfEachTurn() {
        let got = entries([
            #"{"type":"custom-title","customTitle":"hisbible"}"#,
            user("почини панель"),
            assistant([["type": "thinking", "thinking": "hm"]]),
            assistant([text("Смотрю код."), tool("Bash")]),
            result(),
            assistant([text("Починил.")]),
            user("влей"),
            assistant([text("Влил.")]),
        ])
        XCTAssertEqual(got.map(\.0), [.prompt, .answer, .prompt, .answer])
        XCTAssertEqual(got.map(\.1), ["почини панель", "Починил.", "влей", "Влил."])
    }

    /// The error an API failure ended the turn on, as Claude Code 2.1.337
    /// writes it: an assistant's line of the model `<synthetic>` marked
    /// `isApiErrorMessage`. A failure, and the words before the turn's tool
    /// no answer, as the hooks give the book: the turn's `StopFailure`
    /// carries none. The next prompt follows as ever. «мне было бы
    /// интересно увидеть саму ошибку в Беседе» (the owner, 2026-12-06).
    func testTheErrorThatEndedATurnIsAFailureAfterItsAnswer() {
        let failed = line([
            "type": "assistant", "isApiErrorMessage": true, "error": "server_error",
            "message": [
                "role": "assistant", "model": "<synthetic>",
                "content": [text("API Error: Connection lost mid-response.")],
            ],
        ])
        let got = entries([
            user("почини панель"),
            assistant([text("Смотрю код."), tool("Bash")]),
            result(),
            failed,
            user("продолжай"),
            assistant([text("Починил.")]),
        ])
        XCTAssertEqual(got.map(\.0), [.prompt, .failure, .prompt, .answer])
        XCTAssertEqual(
            got.map(\.1),
            ["почини панель", "API Error: Connection lost mid-response.", "продолжай", "Починил."]
        )
    }

    /// What is not the owner's is no prompt: a command, a background task's
    /// notice, the summary after a compaction, the words of a skill or a
    /// hook. The notice ends a turn, as its answer ends with a Stop; the
    /// words Claude Code puts in come inside one. A subagent's lines are
    /// its own.
    func testWhatIsNotTheOwnersIsNoPrompt() {
        let got = entries([
            user("<command-name>/rename</command-name>"),
            user("This session is being continued", ["isCompactSummary": true, "isVisibleInTranscriptOnly": true]),
            user("сделай"),
            assistant([text("Беру скилл."), tool("Skill")]),
            result(),
            user([text("Base directory for this skill")], ["isMeta": true]),
            assistant([text("Сделал.")]),
            user("<task-notification>done</task-notification>"),
            assistant([text("Фоновая задача кончилась.")]),
            assistant([text("subagent's words")], sidechain: true),
        ])
        XCTAssertEqual(got.map(\.1), ["сделай", "Сделал.", "Фоновая задача кончилась."])
    }

    /// `set_summary` gives the task and «Сейчас» where it was called, a line
    /// unless it says the same again, and its ways to go on under each
    /// answer until the owner's next message, as the book has them.
    func testWhatTheSessionSaysOfItsWork() {
        let got = entries([
            user("почини"),
            assistant([tool("mcp__saqlume__set_summary", ["overall": "Чиню окно", "now": "читаю код"])]),
            result(),
            assistant([tool("mcp__saqlume__set_summary", ["overall": "Чиню окно", "now": "пишу"])]),
            result(),
            assistant([tool("mcp__saqlume__set_summary", ["suggestions": ["да", "нет"]])]),
            result(),
            assistant([text("Готово?")]),
            user("<task-notification>done</task-notification>"),
            assistant([text("Проверка зелёная.")]),
            user("да"),
            assistant([text("Влил.")]),
        ])
        XCTAssertEqual(got.map(\.0), [
            .prompt, .task, .now, .now, .answer, .suggestions, .answer, .suggestions, .prompt, .answer,
        ])
        XCTAssertEqual(got.map(\.1), [
            "почини", "Чиню окно", "читаю код", "пишу", "Готово?", "да\nнет", "Проверка зелёная.", "да\nнет",
            "да", "Влил.",
        ])
    }

    /// The end is read from inside a line: that line is left out, and a
    /// broken one is passed over.
    func testACutLineIsLeftOut() {
        let whole = user("начало")
        let cut = String(whole.dropFirst(10))
        let got = entries([cut, "{broken", user("конец"), assistant([text("Ок.")])], cut: true)
        XCTAssertEqual(got.map(\.1), ["конец", "Ок."])
    }

    /// The reader takes the last bytes of the file alone.
    func testTheReaderTakesTheEndOfTheFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("transcript-\(UUID()).jsonl")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let filler = assistant([text(String(repeating: "x", count: 1024 * 1024))])
        let lines = [user("старое")] + Array(repeating: filler, count: 5)
            + [user("новое"), assistant([text("Ответ.")])]
        try Data(lines.joined(separator: "\n").utf8).write(to: url)

        let read = ClaudeTranscriptConversation.read(url)
        XCTAssertFalse(read.contains { $0.text == "старое" }, "past the end read")
        XCTAssertEqual(read.suffix(2).map(\.text), ["новое", "Ответ."])
        XCTAssertEqual(ClaudeTranscriptConversation.read(url.appendingPathExtension("gone")), [])
    }
}
