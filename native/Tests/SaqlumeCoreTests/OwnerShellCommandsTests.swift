import Foundation
import XCTest
@testable import SaqlumeCore

/// The commands the owner ran with `!`, read from the agents' files of their
/// conversations, for History: «делай, только команду» (the owner,
/// 2026-11-27). The lines are the agents' own, as Claude Code 2.1.332 and
/// codex 0.172.0 wrote them that day.
final class OwnerShellCommandsTests: XCTestCase {
    private let conversation = "c9a709d3-417a-4a02-bda8-bb7f75f0c3d2"
    private let thread = "01a1ce4a-56c6-7df0-ac85-24477c99646c"
    private let born = Date(timeIntervalSince1970: 1_795_900_000)
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("owner-commands-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// Claude Code writes the command as the owner's message in the
    /// conversation's file, its output in the next; the command alone is
    /// read, with its moment. A subagent's line and a message of other words
    /// are not commands.
    func testAClaudeCommandIsReadAloneFromItsConversation() throws {
        let file = try claudeFile(in: "-Users-owner-solo")
        try write([
            claudeLine("<bash-input> git push origin main</bash-input>", at: "2026-11-27T15:24:40.327Z"),
            claudeLine("<bash-stdout>Everything up-to-date</bash-stdout><bash-stderr></bash-stderr>",
                       at: "2026-11-27T15:24:41.100Z"),
            claudeLine("<bash-input>ls</bash-input>", at: "2026-11-27T15:25:00.000Z", sidechain: true),
            claudeLine("а что за <bash-input>?", at: "2026-11-27T15:26:00.000Z"),
        ], to: file)
        let reader = reader()

        XCTAssertEqual(
            reader.newCommands(vendor: .claude, sessionID: conversation, after: nil),
            [OwnerShellCommand(text: "git push origin main", at: moment("2026-11-27T15:24:40.327Z"))]
        )
        // Said once: the next reading starts where this one stopped.
        XCTAssertEqual(reader.newCommands(vendor: .claude, sessionID: conversation, after: nil), [])
    }

    /// A file is read on from its last whole line: a line the agent is still
    /// writing is read the next time, whole.
    func testALineBeingWrittenIsReadOnceItIsWhole() throws {
        let file = try claudeFile(in: "-Users-owner-solo")
        try write([claudeLine("<bash-input>make</bash-input>", at: "2026-11-27T16:00:00Z")], to: file)
        let reader = reader()
        XCTAssertEqual(reader.newCommands(vendor: .claude, sessionID: conversation, after: nil).map(\.text), ["make"])

        let half = claudeLine("<bash-input>make test</bash-input>", at: "2026-11-27T16:01:00Z")
        let cut = half.index(half.startIndex, offsetBy: half.count / 2)
        try append(String(half[..<cut]), to: file)
        XCTAssertEqual(reader.newCommands(vendor: .claude, sessionID: conversation, after: nil), [])

        try append(String(half[cut...]) + "\n", to: file)
        XCTAssertEqual(
            reader.newCommands(vendor: .claude, sessionID: conversation, after: nil).map(\.text), ["make test"]
        )
    }

    /// What the conversation said before the helper knew it is its past: a
    /// file seen the first time gives only what came after [floor], or after
    /// the reader's own start when there is no floor.
    func testAFirstReadingGivesOnlyWhatCameAfterTheFloor() throws {
        let file = try claudeFile(in: "-Users-owner-solo")
        try write([
            claudeLine("<bash-input>old</bash-input>", at: "2026-11-27T09:00:00Z"),
            claudeLine("<bash-input>new</bash-input>", at: "2026-11-27T11:00:00Z"),
        ], to: file)
        XCTAssertEqual(
            reader().newCommands(vendor: .claude, sessionID: conversation, after: moment("2026-11-27T10:00:00Z"))
                .map(\.text),
            ["new"]
        )
        let late = DarwinOwnerShellCommands(
            home: root, rollouts: { _ in [:] }, clock: { [born] in born }
        )
        XCTAssertEqual(late.newCommands(vendor: .claude, sessionID: conversation, after: nil), [])
    }

    /// A long file is read from its end the first time, and the line the
    /// reading starts inside is left out rather than taken apart.
    func testALongFileIsReadFromItsEnd() throws {
        let file = try claudeFile(in: "-Users-owner-solo")
        let filler = claudeLine(String(repeating: "ж", count: 400), at: "2026-11-27T12:00:00Z")
        let count = DarwinOwnerShellCommands.firstLook / filler.utf8.count + 8
        try write(
            [claudeLine("<bash-input>far</bash-input>", at: "2026-11-27T12:00:00Z")]
                + Array(repeating: filler, count: count)
                + [claudeLine("<bash-input>near</bash-input>", at: "2026-11-27T12:00:00Z")],
            to: file
        )
        XCTAssertEqual(
            reader().newCommands(vendor: .claude, sessionID: conversation, after: nil).map(\.text), ["near"]
        )
    }

    /// codex writes the command as an item from the owner, its output after
    /// it in the same words; its file is the one the table of threads names.
    func testACodexCommandIsReadFromTheFileItsTableNames() throws {
        let file = root.appendingPathComponent("rollout-2026-11-12T10-45-40-\(thread).jsonl")
        let words = "<user_shell_command>\n<command>\nls -la\n</command>\n<result>\nExit code: 0\nOutput:\n1\nmy\n\n"
            + "</result>\n</user_shell_command>"
        try write([
            codexLine(type: "event_msg", payload: ["type": "task_started"], at: "2026-11-27T18:38:11.563Z"),
            codexLine(type: "response_item", payload: [
                "type": "message", "role": "user",
                "content": [["type": "input_text", "text": words]],
            ], at: "2026-11-27T18:38:11.641Z"),
            codexLine(type: "response_item", payload: [
                "type": "message", "role": "user",
                "content": [["type": "input_text", "text": "почини <user_shell_command>"]],
            ], at: "2026-11-27T18:39:00Z"),
        ], to: file)
        let asked = LockedBox<[[String]]>([])
        let reader = DarwinOwnerShellCommands(
            home: root, folders: { [] },
            rollouts: { [thread] ids in
                asked.change { $0.append(ids) }
                return [thread: file]
            },
            clock: { Date(timeIntervalSince1970: 0) }
        )

        XCTAssertEqual(
            reader.newCommands(vendor: .codex, sessionID: thread, after: nil),
            [OwnerShellCommand(text: "ls -la", at: moment("2026-11-27T18:38:11.641Z"))]
        )
        XCTAssertEqual(reader.newCommands(vendor: .codex, sessionID: thread, after: nil), [])
        // The file once found is not asked for again.
        XCTAssertEqual(asked.value, [[thread]])
    }

    /// A thread the table has no file for is asked about again only a while
    /// later: each question is a reading of codex's table.
    func testACodexThreadWithoutAFileIsLookedForAgainAWhileLater() {
        let asked = LockedBox(0)
        let now = LockedBox(Date(timeIntervalSince1970: 0))
        let reader = DarwinOwnerShellCommands(
            home: root, folders: { [] },
            rollouts: { _ in
                asked.change { $0 += 1 }
                return [:]
            },
            clock: { now.value }
        )
        XCTAssertEqual(reader.newCommands(vendor: .codex, sessionID: thread, after: nil), [])
        XCTAssertEqual(reader.newCommands(vendor: .codex, sessionID: thread, after: nil), [])
        XCTAssertEqual(asked.value, 1)
        now.change { $0 = $0.addingTimeInterval(DarwinOwnerShellCommands.lookAgain) }
        XCTAssertEqual(reader.newCommands(vendor: .codex, sessionID: thread, after: nil), [])
        XCTAssertEqual(asked.value, 2)
    }

    /// A cycle asks about every session of Claude Code (task 568): one with
    /// no file yet is looked for again only a while later, each look going
    /// through all the folders; its own event looks at once, and finds it.
    func testAClaudeConversationWithoutAFileIsLookedForAgainAWhileLater() throws {
        let looked = LockedBox(0)
        let now = LockedBox(Date(timeIntervalSince1970: 0))
        let folder = root.appendingPathComponent(".claude/projects/-Users-owner-solo", isDirectory: true)
        let reader = DarwinOwnerShellCommands(
            home: root,
            folders: {
                looked.change { $0 += 1 }
                return [folder]
            },
            rollouts: { _ in nil },
            clock: { now.value }
        )
        XCTAssertEqual(reader.newCommands(vendor: .claude, sessionID: conversation, after: nil), [])
        XCTAssertEqual(reader.newCommands(vendor: .claude, sessionID: conversation, after: nil), [])
        XCTAssertEqual(looked.value, 1)
        now.change { $0 = $0.addingTimeInterval(DarwinOwnerShellCommands.lookAgain) }
        XCTAssertEqual(reader.newCommands(vendor: .claude, sessionID: conversation, after: nil), [])
        XCTAssertEqual(looked.value, 2)

        let file = try claudeFile(in: "-Users-owner-solo")
        try write([claudeAnswer("A", [text("Читаю."), call()], at: "2026-12-14T13:00:01Z")], to: file)
        XCTAssertEqual(
            reader.newSaid(vendor: .claude, sessionID: conversation, after: nil, turn: .going, atEvent: true),
            [ConversationSaid(kind: .between, text: "Читаю.", at: moment("2026-12-14T13:00:01Z"))]
        )
        XCTAssertEqual(looked.value, 3)
    }

    /// Only a conversation's own id becomes part of a path, and agy has no
    /// such commands.
    func testOnlyAConversationsIdentifierIsLookedFor() {
        let looked = LockedBox(0)
        let reader = DarwinOwnerShellCommands(
            home: root,
            folders: {
                looked.change { $0 += 1 }
                return []
            },
            rollouts: { _ in XCTFail("no codex thread asked about"); return nil },
            clock: { Date(timeIntervalSince1970: 0) }
        )
        XCTAssertEqual(reader.newCommands(vendor: .claude, sessionID: "../../etc/passwd", after: nil), [])
        XCTAssertEqual(reader.newCommands(vendor: .agy, sessionID: conversation, after: nil), [])
        XCTAssertEqual(looked.value, 0)
    }

    // MARK: - The texts of the agent's turn

    /// A text the agent wrote before a tool call of its answer is said, in
    /// the file's order among the owner's commands; the answer's last text,
    /// with no call after it, is the one its `Stop` carries and is not.
    /// «давай показывать весь текст хода» (the owner's task 340).
    func testAClaudeTextBeforeACallIsSaidAndTheLastIsNot() throws {
        let file = try claudeFile(in: "-Users-owner-solo")
        try write([
            claudeAnswer("A", [text("Читаю трекер."), call()], at: "2026-12-14T13:00:01Z"),
            claudeLine("<bash-input>ls</bash-input>", at: "2026-12-14T13:00:02Z"),
            claudeAnswer("B", [text("Ответ до вызова.")], at: "2026-12-14T13:00:03Z"),
            claudeAnswer("B", [call()], at: "2026-12-14T13:00:04Z"),
            claudeAnswer("C", [thinking(), text("Жду решения.")], at: "2026-12-14T13:00:05Z"),
        ], to: file)
        let reader = reader()

        XCTAssertEqual(reader.newSaid(vendor: .claude, sessionID: conversation, after: nil, turn: .answered), [
            ConversationSaid(kind: .between, text: "Читаю трекер.", at: moment("2026-12-14T13:00:01Z")),
            ConversationSaid(kind: .command, text: "ls", at: moment("2026-12-14T13:00:02Z")),
            ConversationSaid(kind: .between, text: "Ответ до вызова.", at: moment("2026-12-14T13:00:03Z")),
        ])
        // The last text went with the turn's answer: an Esc of the next turn
        // does not say it.
        XCTAssertEqual(reader.newSaid(vendor: .claude, sessionID: conversation, after: nil, turn: .cut), [])
    }

    /// The call of a text may be written after the reading that found the
    /// text: the text waits for it, under its answer's id.
    func testAClaudeTextWaitsForItsCallAcrossReadings() throws {
        let file = try claudeFile(in: "-Users-owner-solo")
        try write([claudeAnswer("A", [text("Смотрю код.")], at: "2026-12-14T13:00:01Z")], to: file)
        let reader = reader()
        XCTAssertEqual(reader.newSaid(vendor: .claude, sessionID: conversation, after: nil, turn: .going), [])

        try append(claudeAnswer("A", [call()], at: "2026-12-14T13:00:02Z") + "\n", to: file)
        XCTAssertEqual(
            reader.newSaid(vendor: .claude, sessionID: conversation, after: nil, turn: .going),
            [ConversationSaid(kind: .between, text: "Смотрю код.", at: moment("2026-12-14T13:00:01Z"))]
        )
    }

    /// A text with no call that another answer of the model follows is the
    /// answer of a `Stop` the guard sent back: its `Stop` carried it.
    func testAClaudeTextAnotherAnswerFollowsIsNotSaid() throws {
        let file = try claudeFile(in: "-Users-owner-solo")
        try write([
            claudeAnswer("A", [text("Первый ответ.")], at: "2026-12-14T13:00:01Z"),
            claudeAnswer("B", [text("Второй ответ.")], at: "2026-12-14T13:00:02Z"),
        ], to: file)
        XCTAssertEqual(reader().newSaid(vendor: .claude, sessionID: conversation, after: nil, turn: .answered), [])
    }

    /// The last text of a turn an error of the API or the owner's Esc ended
    /// is said as its answer: no `Stop` carries it, and it was lost to
    /// History. «Серый — не дефект, выпавший — дефект, чинить» (the owner's
    /// answer on task 340).
    func testTheLastClaudeTextOfACutTurnIsSaidUnanswered() throws {
        let file = try claudeFile(in: "-Users-owner-solo")
        try write([
            claudeAnswer("A", [text("Начинаю правку.")], at: "2026-12-14T13:00:01Z"),
            claudeAnswer("E", [text("API Error: 529 Overloaded")], at: "2026-12-14T13:00:02Z", apiError: true),
            claudeAnswer("B", [text("Ещё текст.")], at: "2026-12-14T13:00:03Z"),
        ], to: file)
        let reader = reader()
        XCTAssertEqual(reader.newSaid(vendor: .claude, sessionID: conversation, after: nil, turn: .going), [
            ConversationSaid(kind: .unanswered, text: "Начинаю правку.", at: moment("2026-12-14T13:00:01Z")),
        ])
        XCTAssertEqual(reader.newSaid(vendor: .claude, sessionID: conversation, after: nil, turn: .cut), [
            ConversationSaid(kind: .unanswered, text: "Ещё текст.", at: moment("2026-12-14T13:00:03Z")),
        ])
    }

    /// The line of the text an Esc cut and the `Interrupt` come of one Esc,
    /// in either order: written after the event, the text is said as the
    /// cut turn's answer at the next prompt, not taken for one a `Stop`
    /// carried (the review of task 340, finding 8; Д11).
    func testATextWrittenAfterTheEscIsStillTheCutTurnsAnswer() throws {
        let file = try claudeFile(in: "-Users-owner-solo")
        try write([claudeLine("правь", at: "2026-12-14T13:00:00Z")], to: file)
        let reader = reader()
        XCTAssertEqual(reader.newSaid(vendor: .claude, sessionID: conversation, after: nil, turn: .cut), [])

        try append(claudeAnswer("A", [text("Начинаю правку.")], at: "2026-12-14T13:00:01Z") + "\n", to: file)
        XCTAssertEqual(reader.newSaid(vendor: .claude, sessionID: conversation, after: nil, turn: .answered), [
            ConversationSaid(kind: .unanswered, text: "Начинаю правку.", at: moment("2026-12-14T13:00:01Z")),
        ])
        // The next turn's last text is its `Stop`'s again.
        try append(claudeAnswer("B", [text("Поправил.")], at: "2026-12-14T13:00:03Z") + "\n", to: file)
        XCTAssertEqual(reader.newSaid(vendor: .claude, sessionID: conversation, after: nil, turn: .answered), [])
    }

    /// Claude Code writes the agent's words between calls as a `thinking`
    /// block too, its signature saying `narration`: they are the turn's text
    /// as a `text` block is. A thought is not, though its words were there
    /// (the trial of task 340). The signatures' heads are Claude Code
    /// 2.1.346's.
    func testANarrationBlockIsATextAndAThoughtIsNot() throws {
        let file = try claudeFile(in: "-Users-owner-solo")
        try write([
            claudeAnswer("A", [thought("Думаю, что дальше.", narration: false)], at: "2026-12-14T13:00:01Z"),
            claudeAnswer("A", [thought("Сейчас окно показывает другую сессию.", narration: true)],
                         at: "2026-12-14T13:00:01.500Z"),
            claudeAnswer("A", [call()], at: "2026-12-14T13:00:02Z"),
        ], to: file)
        XCTAssertEqual(
            reader().newSaid(vendor: .claude, sessionID: conversation, after: nil, turn: .going),
            [ConversationSaid(
                kind: .between, text: "Сейчас окно показывает другую сессию.",
                at: moment("2026-12-14T13:00:01.500Z")
            )]
        )
    }

    /// A subagent's texts are not the conversation's.
    func testASubagentsTextIsNotSaid() throws {
        let file = try claudeFile(in: "-Users-owner-solo")
        try write([
            claudeAnswer("A", [text("Ищу файлы."), call()], at: "2026-12-14T13:00:01Z", sidechain: true),
        ], to: file)
        XCTAssertEqual(reader().newSaid(vendor: .claude, sessionID: conversation, after: nil, turn: .going), [])
    }

    /// codex writes a text between the steps of its turn as an item of the
    /// phase `commentary`, and the same words as an event: the item alone is
    /// said. Its last text, `final_answer`, its `Stop` carries.
    func testACodexCommentaryIsSaidOnce() throws {
        let file = root.appendingPathComponent("rollout-2026-12-14T10-45-40-\(thread).jsonl")
        func said(_ text: String, phase: String) -> [String: Any] {
            ["type": "message", "role": "assistant", "phase": phase,
             "content": [["type": "output_text", "text": text]]]
        }
        try write([
            codexLine(type: "event_msg", payload: [
                "type": "item_completed", "item": ["type": "AgentMessage", "phase": "commentary",
                                                   "content": [["type": "Text", "text": "Читаю правила."]]],
            ], at: "2026-12-14T13:00:01Z"),
            codexLine(type: "response_item", payload: said("Читаю правила.", phase: "commentary"),
                      at: "2026-12-14T13:00:01.100Z"),
            codexLine(type: "response_item", payload: said("Готово.", phase: "final_answer"),
                      at: "2026-12-14T13:00:09Z"),
        ], to: file)
        let reader = DarwinOwnerShellCommands(
            home: root, folders: { [] }, rollouts: { [thread] _ in [thread: file] },
            clock: { Date(timeIntervalSince1970: 0) }
        )
        XCTAssertEqual(
            reader.newSaid(vendor: .codex, sessionID: thread, after: nil, turn: .answered),
            [ConversationSaid(kind: .between, text: "Читаю правила.", at: moment("2026-12-14T13:00:01.100Z"))]
        )
    }

    /// What codex sends the owner while its turn goes on, a message or a
    /// question with its ways (`send_message_to_user_async`,
    /// `request_user_input_async`), it writes as an event alone, `delivery`
    /// `async`: each is said once, with the ways, and neither the texts
    /// beside it nor the turn's answer is said twice (task 400). The lines
    /// are codex 0.166.0's and 0.174.0's, their words and ids replaced. The
    /// question is told from the message by the questions beside its text,
    /// for it calls the owner (task 403).
    func testWhatCodexSendsTheOwnerMidTurnIsSaidOnce() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/codex/rollout-async-messages.jsonl")
        XCTAssertEqual(codexReader(file).newSaid(vendor: .codex, sessionID: thread, after: nil, turn: .answered), [
            ConversationSaid(kind: .between, text: "Читаю правила.", at: moment("2026-11-05T06:09:22.403Z")),
            ConversationSaid(kind: .message, text: "Какой вид взять?\n- Короткий\n- Полный",
                             at: moment("2026-11-05T06:09:24.344Z"), asks: true,
                             ask: CodexAsk(id: "0000", questions: [
                                 .init(title: "Какой вид взять?", options: ["Короткий", "Полный"]),
                             ])),
            ConversationSaid(kind: .message, text: "Первая часть готова, продолжаю.",
                             at: moment("2026-12-07T06:29:32.354Z")),
        ])
    }

    /// A thread of codex's older history (`legacy`) has the same message as
    /// an `agent_message` event, its words in `message`; an event of the
    /// same kind without `delivery` is a text its item says too (the shape
    /// is `AgentMessageEvent`'s of codex 0.178.0).
    func testAnOlderHistorysMessageIsSaidAndItsPlainEventIsNot() throws {
        let file = root.appendingPathComponent("rollout-2026-12-17T10-45-40-\(thread).jsonl")
        func event(_ text: String, phase: String, async: Bool) -> [String: Any] {
            var payload: [String: Any] = [
                "type": "agent_message", "message": text, "phase": phase, "memory_citation": NSNull(),
            ]
            if async { payload["delivery"] = "async" }
            return payload
        }
        try write([
            codexLine(type: "event_msg", payload: event("Читаю.", phase: "commentary", async: false),
                      at: "2026-12-17T10:00:01Z"),
            codexLine(type: "event_msg", payload: event("Нужен доступ.", phase: "final_answer", async: true),
                      at: "2026-12-17T10:00:02Z"),
            codexLine(type: "event_msg", payload: event(" \n", phase: "final_answer", async: true),
                      at: "2026-12-17T10:00:03Z"),
            // A question carries its questions beside the words (task 403);
            // an empty list is none.
            codexLine(type: "event_msg", payload: event("Какой?", phase: "final_answer", async: true)
                .merging(["questions": [["title": "Какой?", "options": ["А", "Б"]]]]) { $1 },
                      at: "2026-12-17T10:00:03.500Z"),
            codexLine(type: "event_msg", payload: event("Пусто.", phase: "final_answer", async: true)
                .merging(["questions": [Any]()]) { $1 },
                      at: "2026-12-17T10:00:03.700Z"),
            // The owner's words with the mark in them are not codex's.
            codexLine(type: "event_msg", payload: ["type": "user_message", "message": "где", "delivery": "async"],
                      at: "2026-12-17T10:00:04Z"),
            codexLine(type: "event_msg", payload: event("Готово.", phase: "final_answer", async: false),
                      at: "2026-12-17T10:00:09Z"),
        ], to: file)
        XCTAssertEqual(
            codexReader(file).newSaid(vendor: .codex, sessionID: thread, after: nil, turn: .going),
            [
                ConversationSaid(kind: .message, text: "Нужен доступ.", at: moment("2026-12-17T10:00:02Z")),
                ConversationSaid(kind: .message, text: "Какой?", at: moment("2026-12-17T10:00:03.500Z"), asks: true),
                ConversationSaid(kind: .message, text: "Пусто.", at: moment("2026-12-17T10:00:03.700Z")),
            ]
        )
    }

    /// codex names a new thread's file only after its first hook, and the
    /// next event of the session finds it at once: a turn of ten seconds,
    /// whose answer would hide what was said before it, keeps its message
    /// (the review of task 400, finding 2).
    func testAnEventFindsAFileTheFirstLookMissed() throws {
        let file = root.appendingPathComponent("rollout-2026-12-17T10-00-00-\(thread).jsonl")
        let found = LockedBox<URL?>(nil)
        let start = moment("2026-12-17T10:00:00Z")
        let now = LockedBox(start)
        let reader = DarwinOwnerShellCommands(
            home: root, folders: { [] },
            rollouts: { [thread] _ in found.value.map { [thread: $0] } ?? [:] },
            clock: { now.value }
        )
        func said(_ turn: TurnMoment, atEvent: Bool) -> [String] {
            reader.newSaid(vendor: .codex, sessionID: thread, after: start, turn: turn, atEvent: atEvent).map(\.text)
        }
        XCTAssertEqual(said(.answered, atEvent: true), [])
        try write([
            codexLine(type: "event_msg", payload: [
                "type": "agent_message", "message": "Нужен доступ.", "phase": "final_answer", "delivery": "async",
            ], at: "2026-12-17T10:00:02Z"),
        ], to: file)
        found.change { $0 = file }
        now.change { $0 = start.addingTimeInterval(5) }
        XCTAssertEqual(said(.going, atEvent: false), [], "a cycle waits")
        now.change { $0 = start.addingTimeInterval(10) }
        XCTAssertEqual(said(.answered, atEvent: true), ["Нужен доступ."])
    }

    // MARK: Codex's pictures (task 405)

    private static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 3, 1, 4])

    /// An item from the owner with pictures, as `codex exec -i` 0.179.0
    /// wrote it: each picture between blocks of its name and path.
    private func codexPictureLine(_ pictures: [Data], words: String, at: String) -> String {
        var content: [[String: Any]] = []
        for (index, picture) in pictures.enumerated() {
            content.append(["type": "input_text", "text": "<image name=[Image #\(index + 1)] path=\"red.png\">"])
            content.append(["type": "input_image", "image_url": "data:image/png;base64," + picture.base64EncodedString()])
            content.append(["type": "input_text", "text": "</image>"])
        }
        content.append(["type": "input_text", "text": words])
        return codexLine(type: "response_item", payload: ["type": "message", "role": "user", "content": content], at: at)
    }

    /// codex's hook gives no pictures: they are read from its file, with the
    /// words without the blocks around them; a picture of no kind the window
    /// draws is passed over, and a message with none gives nothing new.
    func testCodexPicturesAreReadWithTheWordsOfTheirMessage() throws {
        let file = root.appendingPathComponent("rollout-\(thread).jsonl")
        try write([
            codexPictureLine([Self.png, Data("<svg/>".utf8)], words: "Какого цвета?", at: "2026-12-21T15:19:15.402Z"),
            codexPictureLine([], words: "без картинок", at: "2026-12-21T15:19:16Z"),
        ], to: file)

        let said = codexReader(file).newSaid(vendor: .codex, sessionID: thread, after: nil, turn: .going)
        XCTAssertEqual(said.map(\.kind), [.pictures])
        XCTAssertEqual(said.first?.text, "Какого цвета?")
        XCTAssertEqual(said.first?.pictures.map(\.data), [Self.png])
        XCTAssertEqual(said.first?.pictures.map(\.ext), ["png"])
        XCTAssertEqual(said.first?.at, moment("2026-12-21T15:19:15.402Z"))
    }

    /// Pictures come though they are no later than the floor: their prompt,
    /// which the hook wrote, is (the review of task 405, round 1, finding 2).
    func testCodexPicturesPassTheFloorAndSaySo() throws {
        let file = root.appendingPathComponent("rollout-\(thread).jsonl")
        try write([codexPictureLine([Self.png], words: "вот", at: "2026-12-21T15:19:15Z")], to: file)

        let said = codexReader(file).newSaid(
            vendor: .codex, sessionID: thread, after: moment("2026-12-21T15:19:20Z"), turn: .going
        )
        XCTAssertEqual(said.map(\.kind), [.pictures])
        XCTAssertEqual(said.first?.early, true)
    }

    /// A line of pictures is their base64 whole, megabytes: a reading that
    /// starts inside it, the first one or one after the file grew past the
    /// most, still reads it whole (the review of task 405, round 2,
    /// finding 2: its mark stands before the base64).
    func testALineOfPicturesLongerThanTheReadingIsReadWhole() throws {
        let file = root.appendingPathComponent("rollout-\(thread).jsonl")
        let large = Self.png + Data(repeating: 0x55, count: DarwinOwnerShellCommands.mostRead)
        try write([
            codexLine(type: "event_msg", payload: ["type": "task_started"], at: "2026-12-21T15:19:14Z"),
            codexPictureLine([large], words: "первая", at: "2026-12-21T15:19:15Z"),
        ], to: file)
        let reader = codexReader(file)

        let first = reader.newSaid(vendor: .codex, sessionID: thread, after: nil, turn: .going)
        XCTAssertEqual(first.map(\.text), ["первая"], "the first look is a megabyte")
        XCTAssertEqual(first.first?.pictures.first?.data, large)

        try append(codexPictureLine([large], words: "вторая", at: "2026-12-21T15:20:15Z") + "\n", to: file)
        let second = reader.newSaid(vendor: .codex, sessionID: thread, after: nil, turn: .going)
        XCTAssertEqual(second.map(\.text), ["вторая"], "grown past the most read at once")
    }

    /// A line longer than the most read whole is passed over, and the lines
    /// after it are read.
    func testALineLongerThanTheMostReadWholeIsPassedOver() throws {
        let file = root.appendingPathComponent("tail.jsonl")
        let mark = Array(#""input_image""#.utf8)
        let long = #"{"type":"input_image","data":""# + String(repeating: "A", count: 4000) + "\"}"
        try write(["{\"n\":0}", long, #"{"type":"input_image","n":2}"#], to: file)

        let near = try XCTUnwrap(ConversationTail.markedLines(
            file, from: nil, marks: [mark], firstLook: 100, mostRead: 100, whole: (mark, 8000)
        ))
        XCTAssertEqual(near.lines.map { String(decoding: $0, as: UTF8.self) }, [long, #"{"type":"input_image","n":2}"#])
        let far = try XCTUnwrap(ConversationTail.markedLines(
            file, from: nil, marks: [mark], firstLook: 100, mostRead: 100, whole: (mark, 1000)
        ))
        XCTAssertEqual(far.lines.map { String(decoding: $0, as: UTF8.self) }, [#"{"type":"input_image","n":2}"#])
        let plain = try XCTUnwrap(ConversationTail.markedLines(
            file, from: nil, marks: [mark], firstLook: 100, mostRead: 100
        ))
        XCTAssertEqual(plain.lines.count, 1, "without whole, the line begun before is left out, as before")
    }

    private func codexReader(_ file: URL) -> DarwinOwnerShellCommands {
        DarwinOwnerShellCommands(
            home: root, folders: { [] }, rollouts: { [thread] _ in [thread: file] },
            clock: { Date(timeIntervalSince1970: 0) }
        )
    }

    private func claudeAnswer(
        _ id: String, _ blocks: [[String: Any]], at: String, sidechain: Bool = false, apiError: Bool = false
    ) -> String {
        var object: [String: Any] = [
            "parentUuid": "3a27b03f-294e-4d4a-94b7-bebc148d3f11", "isSidechain": sidechain, "type": "assistant",
            "message": ["id": "msg_\(id)", "type": "message", "role": "assistant", "content": blocks],
            "timestamp": at, "sessionId": conversation, "version": "2.1.332",
        ]
        if apiError { object["isApiErrorMessage"] = true }
        return line(object)
    }

    private func text(_ words: String) -> [String: Any] { ["type": "text", "text": words] }
    private func call() -> [String: Any] { ["type": "tool_use", "id": "toolu_1", "name": "Bash", "input": [:]] }
    private func thinking() -> [String: Any] { ["type": "thinking", "thinking": "…"] }
    private func thought(_ words: String, narration: Bool) -> [String: Any] {
        ["type": "thinking", "thinking": words, "signature": narration
            ? "CAQS2AYKEQgUGAI4AUIJbmFycmF0aW9uEgw4Ad0b9me3I5t9mYwaDADVI8nD3uunAAAA"
            : "CAQSzgUKEAgUGAI4AUIIdGhpbmtpbmcSDGWPp3mnwdSrjhQdSxoM/SFaPmDTKwErAAAA"]
    }

    private func reader() -> DarwinOwnerShellCommands {
        DarwinOwnerShellCommands(home: root, rollouts: { _ in [:] }, clock: { Date(timeIntervalSince1970: 0) })
    }

    private func claudeFile(in folder: String) throws -> URL {
        let projects = root.appendingPathComponent(".claude/projects/\(folder)", isDirectory: true)
        try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
        return projects.appendingPathComponent(conversation + ".jsonl")
    }

    private func claudeLine(_ content: String, at: String, sidechain: Bool = false) -> String {
        line([
            "parentUuid": "3a27b03f-294e-4d4a-94b7-bebc148d3f11", "isSidechain": sidechain, "type": "user",
            "message": ["role": "user", "content": content], "timestamp": at, "sessionId": conversation,
            "version": "2.1.332",
        ])
    }

    private func codexLine(type: String, payload: [String: Any], at: String) -> String {
        line(["timestamp": at, "type": type, "payload": payload])
    }

    private func line(_ object: [String: Any]) -> String {
        // swiftlint:disable:next force_try
        String(decoding: try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
    }

    private func write(_ lines: [String], to file: URL) throws {
        try Data(lines.map { $0 + "\n" }.joined().utf8).write(to: file)
    }

    private func append(_ text: String, to file: URL) throws {
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    private func moment(_ text: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = text.contains(".")
            ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
        return formatter.date(from: text)!
    }
}

private final class LockedBox<Value>: @unchecked Sendable {
    init(_ value: Value) { stored = value }
    private let lock = NSLock()
    private var stored: Value
    var value: Value { lock.withLock { stored } }
    func change(_ body: (inout Value) -> Void) { lock.withLock { body(&stored) } }
}
