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

    private func assistant(_ blocks: [[String: Any]], id: String? = nil, sidechain: Bool = false) -> String {
        var message: [String: Any] = ["role": "assistant", "content": blocks]
        if let id { message["id"] = id }
        return line(["type": "assistant", "isSidechain": sidechain, "message": message])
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
    /// give them; a text before a tool call is the turn's, a short line
    /// quiet, and not its answer (task 340).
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
        XCTAssertEqual(got.map(\.0), [.prompt, .aside, .answer, .prompt, .answer])
        XCTAssertEqual(got.map(\.1), ["почини панель", "Смотрю код.", "Починил.", "влей", "Влил."])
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
        XCTAssertEqual(got.map(\.0), [.prompt, .aside, .failure, .prompt, .answer])
        XCTAssertEqual(
            got.map(\.1),
            ["почини панель", "Смотрю код.", "API Error: Connection lost mid-response.", "продолжай", "Починил."]
        )
    }

    /// The text with no call the error came right after is the turn's
    /// answer: no `Stop` carries it, and it was lost to History. «Серый —
    /// не дефект, выпавший — дефект, чинить» (the owner's answer on task
    /// 340).
    func testTheTextAnErrorCameAfterIsTheTurnsAnswer() {
        let failed = line([
            "type": "assistant", "isApiErrorMessage": true,
            "message": ["id": "e", "role": "assistant", "content": [text("API Error: 529")]],
        ])
        let got = entries([
            user("почини"),
            assistant([text("Начинаю правку.")], id: "a"),
            failed,
        ])
        XCTAssertEqual(got.map(\.0), [.prompt, .answer, .failure])
        XCTAssertEqual(got.map(\.1), ["почини", "Начинаю правку.", "API Error: 529"])
    }

    /// A text with no call that another answer of the model follows is the
    /// answer of a `Stop` the guard sent back, the ways to go on under it;
    /// a text before a call, of the same answer though written on lines of
    /// its own, is the turn's, quiet in the book (`aside`): the page tells
    /// which to show as an answer.
    func testATurnTheGuardSentBackHasTwoAnswers() {
        let long = Array(repeating: "Развёрнутый ответ.", count: 10).joined(separator: " ")
        let got = entries([
            user("сделай"),
            assistant([text(long)], id: "a"),
            assistant([tool("mcp__saqlume__set_summary", ["suggestions": ["да"]])], id: "a"),
            result(),
            assistant([text("Сделал.")], id: "b"),
            user([text("Stop hook feedback: строка не обновлена")], ["isMeta": true]),
            assistant([text("Обновил.")], id: "c"),
        ])
        XCTAssertEqual(got.map(\.0), [.prompt, .aside, .answer, .suggestions, .answer, .suggestions])
        XCTAssertEqual(got.map(\.1), ["сделай", long, "Сделал.", "да", "Обновил.", "да"])
    }

    /// A turn that ended right after a call has its last text before the
    /// call for its answer, as its `Stop` brings it, once the owner's next
    /// message closes it; the file's end closes nothing, for the turn may
    /// be at work («последний всегда белый», the owner on the trial of task
    /// 340).
    func testATurnThatEndedOnACallHasItsLastTextForItsAnswer() {
        let lines: [String] = [
            user("сделай"),
            assistant([text("Сделал, вот итог.")], id: "a"),
            assistant([tool("mcp__saqlume__set_summary", ["suggestions": ["да"]])], id: "a"),
            result(),
        ]
        let open = entries(lines)
        XCTAssertEqual(open.map(\.0), [.prompt, .aside])
        let closed = entries(lines + [user("дальше")])
        XCTAssertEqual(closed.map(\.0), [.prompt, .aside, .answer, .suggestions, .prompt])
        XCTAssertEqual(closed.map(\.1), ["сделай", "Сделал, вот итог.", "Сделал, вот итог.", "да", "дальше"])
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
        XCTAssertEqual(got.map(\.1), ["сделай", "Беру скилл.", "Сделал.", "Фоновая задача кончилась."])
    }

    /// The owner's message that opens with a tag of a page, with a text they
    /// pasted or with a bare «<» is in the conversation read from the file,
    /// as the hook has it (task 620); a channel's message is not.
    func testTheOwnersMessageMayOpenWithATag() {
        let pasted = "<pasted_content id=\"1\">\nжурнал\n</pasted_content id=\"1\">\nпочини"
        let got = entries([
            user("<button>OK</button> — замени"),
            assistant([text("Заменил.")]),
            user(pasted),
            assistant([text("Починил.")]),
            user("<3 спасибо"),
            user("<channel source=\"slack\">\nчужое\n</channel>"),
            user("<bash-input>ls</bash-input>"),
        ])
        XCTAssertEqual(got.map(\.1), ["<button>OK</button> — замени", "Заменил.", pasted, "Починил.", "<3 спасибо"])
        XCTAssertEqual(got.map(\.0), [.prompt, .answer, .prompt, .answer, .prompt])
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
        let filler = assistant([text(asciiRepeating("x", count: 1024 * 1024))])
        let lines = [user("старое")] + Array(repeating: filler, count: 5)
            + [user("новое"), assistant([text("Ответ.")])]
        try Data(lines.joined(separator: "\n").utf8).write(to: url)

        let read = ClaudeTranscriptConversation.read(url)
        XCTAssertFalse(read.contains { $0.text == "старое" }, "past the end read")
        XCTAssertEqual(read.suffix(2).map(\.text), ["новое", "Ответ."])
        XCTAssertEqual(ClaudeTranscriptConversation.read(url.appendingPathExtension("gone")), [])
    }

    /// A prompt's pictures, blocks `image` of base64 in the order of their
    /// marks (2.1.351), come as `data:` addresses the book keeps; one of no
    /// kind the window draws is passed over; a message of pictures alone is a
    /// prompt with no words (task 405).
    func testAPromptsPicturesComeInTheirOrder() {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1])
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 2])
        func image(_ data: Data, as type: String = "image/png") -> [String: Any] {
            ["type": "image", "source": ["type": "base64", "media_type": type, "data": data.base64EncodedString()]]
        }
        let read = ClaudeTranscriptConversation.entries(in: Data([
            user([image(png), image(Data("<svg/>".utf8)), image(jpeg, as: "image/png"), text("[Image #1] [Image #2] вот")]),
            assistant([text("Вижу.")]),
            user([image(png)]),
        ].joined(separator: "\n").utf8), cut: false)

        XCTAssertEqual(read.map(\.kind), [.prompt, .answer, .prompt])
        XCTAssertEqual(read[0].text, "[Image #1] [Image #2] вот")
        XCTAssertEqual(read[0].pictures, [
            "data:image/png;base64," + png.base64EncodedString(), "data:image/jpg;base64," + jpeg.base64EncodedString(),
        ])
        XCTAssertNil(read[1].pictures)
        XCTAssertEqual(read[2].text, "")
        XCTAssertEqual(read[2].pictures?.count, 1)
    }
}
