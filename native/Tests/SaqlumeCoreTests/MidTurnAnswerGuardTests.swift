import Foundation
import XCTest

@testable import SaqlumeCore

/// Task 131: a message the owner sends while a session's turn goes on is
/// answered in the chat. The transcript's entries here have the shape
/// Claude Code 2.1.337 wrote them in on 2026-12-07 (`OwnersLastMessage`).
final class MidTurnAnswerGuardTests: XCTestCase {
    // MARK: The transcript's entries

    private static func json(_ object: [String: Any]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
    }

    /// A message that starts a turn.
    private static func prompt(_ text: String, uuid: String = "prompt-1", meta: Bool = false) -> String {
        var entry: [String: Any] = [
            "type": "user", "uuid": uuid, "timestamp": "2026-12-05T08:32:00.000Z",
            "message": ["role": "user", "content": text],
        ]
        if meta { entry["isMeta"] = true } else { entry["origin"] = ["kind": "human"] }
        return json(entry)
    }

    /// A message the owner sent while the turn went on.
    private static func queued(
        _ text: String, id: String = "queued-1", kind: String = "human", mode: String = "prompt",
        at stamp: String = "2026-12-05T08:32:54.498Z"
    ) -> String {
        json([
            "type": "attachment", "uuid": "attachment-\(id)", "timestamp": stamp,
            "attachment": [
                "type": "queued_command", "prompt": text, "source_uuid": id, "commandMode": mode,
                "origin": ["kind": kind], "timestamp": stamp, "humanTurn": true,
            ],
        ])
    }

    private static func say(_ text: String, sidechain: Bool = false) -> String {
        json([
            "type": "assistant", "uuid": UUID().uuidString, "isSidechain": sidechain,
            "message": ["role": "assistant", "content": [["type": "text", "text": text]]],
        ])
    }

    /// An entry of the model's with [blocks], as one reply not streamed
    /// writes them.
    private static func reply(_ blocks: [[String: Any]]) -> String {
        json([
            "type": "assistant", "uuid": UUID().uuidString,
            "message": ["role": "assistant", "content": blocks],
        ])
    }

    private static func think() -> String {
        json([
            "type": "assistant", "uuid": UUID().uuidString,
            "message": ["role": "assistant", "content": [["type": "thinking", "thinking": "семь задач, пять готовы"]]],
        ])
    }

    private static func call(_ name: String = "Bash") -> String {
        json([
            "type": "assistant", "uuid": UUID().uuidString,
            "message": ["role": "assistant", "content": [
                ["type": "tool_use", "id": "toolu_1", "name": name, "input": ["command": "ls"]],
            ]],
        ])
    }

    private static func result() -> String {
        json([
            "type": "user", "uuid": UUID().uuidString,
            "message": ["role": "user", "content": [
                ["type": "tool_result", "tool_use_id": "toolu_1", "content": "ok"],
            ]],
        ])
    }

    /// The summary Claude Code writes when it compacts the context: an entry
    /// `user` with text, flagged, of no origin.
    private static func compacted() -> String {
        json([
            "type": "user", "uuid": UUID().uuidString, "isCompactSummary": true,
            "isVisibleInTranscriptOnly": true,
            "message": ["role": "user", "content": "This session is being continued from a previous conversation."],
        ])
    }

    /// A message the owner sent mid-turn with a picture, its prompt blocks.
    private static func queuedBlocks(_ blocks: [[String: Any]], id: String = "queued-1") -> String {
        json([
            "type": "attachment", "uuid": "attachment-\(id)", "timestamp": "2026-12-05T08:32:54.498Z",
            "attachment": [
                "type": "queued_command", "prompt": blocks, "source_uuid": id, "commandMode": "prompt",
                "origin": ["kind": "human"], "timestamp": "2026-12-05T08:32:54.498Z",
            ],
        ])
    }

    /// A message that starts a turn, of blocks.
    private static func promptBlocks(_ blocks: [[String: Any]], uuid: String) -> String {
        json([
            "type": "user", "uuid": uuid, "timestamp": "2026-12-05T08:40:00.000Z", "origin": ["kind": "human"],
            "message": ["role": "user", "content": blocks],
        ])
    }

    private static var picture: [String: Any] { [
        "type": "image", "source": ["type": "base64", "media_type": "image/png", "data": "iVBORw0KGgo="],
    ] }

    /// A tool's result of [size] characters.
    private static func result(size: Int) -> String {
        json([
            "type": "user", "uuid": UUID().uuidString,
            "message": ["role": "user", "content": [
                ["type": "tool_result", "tool_use_id": "toolu_1", "content": asciiRepeating("r", count: size)],
            ]],
        ])
    }

    private static func read(_ lines: [String]) -> OwnersLastMessage? {
        OwnersLastMessage.read(lines: lines.map { Data($0.utf8) })
    }

    // MARK: Reading the transcript

    /// The case of solo, 2026-12-05: «сколько всего задач?» in the middle of
    /// a turn, answered only by thinking and the summary's line.
    func testAMessageInTheMiddleOfATurnAnsweredOnlyByThinkingIsUnanswered() {
        let message = Self.read([
            Self.prompt("разбери пул задач"), Self.say("Начинаю."), Self.call(), Self.result(),
            Self.queued("сколько всего задач?"), Self.think(), Self.call("mcp__saqlume__set_summary"),
            Self.result(), Self.call(),
        ])
        XCTAssertEqual(message?.id, "queued-1")
        XCTAssertEqual(message?.text, "сколько всего задач?")
        XCTAssertEqual(message?.midTurn, true)
        XCTAssertEqual(message?.answered, false)
        XCTAssertEqual(message?.at, Date(timeIntervalSince1970: 1_796_459_574.498))
    }

    func testTextAfterTheMessageAnswersIt() {
        let message = Self.read([
            Self.prompt("разбери пул задач"), Self.call(), Self.result(),
            Self.queued("сколько всего задач?"), Self.say("Семь, пять готовы."), Self.call(),
        ])
        XCTAssertEqual(message?.midTurn, true)
        XCTAssertEqual(message?.answered, true)
    }

    /// A subagent's text is not the session's answer, and a line of no
    /// letters is none.
    func testASubagentsTextOrAnEmptyLineIsNoAnswer() {
        let message = Self.read([
            Self.prompt("разбери"), Self.queued("сколько?"), Self.say("seven", sidechain: true),
            Self.say(" \n"), Self.call(),
        ])
        XCTAssertEqual(message?.answered, false)
    }

    /// A text of any sign answers: «ответь ✅» is answered by «✅» (the
    /// review of 2026-12-07); a line of white space is not.
    func testATextOfAnySignAnswers() {
        for said in ["✅", "7", "…"] {
            let message = Self.read([Self.prompt("разбери"), Self.queued("сколько?"), Self.say(said), Self.call()])
            XCTAssertEqual(message?.answered, true, said)
        }
    }

    /// The summary of a compaction is not a turn's first message: the
    /// question before it stays unanswered (the review of 2026-12-07, on the
    /// transcript of solo's case).
    func testACompactionsSummaryIsNoMessage() {
        let message = Self.read([
            Self.prompt("разбери"), Self.queued("сколько всего задач?"), Self.think(), Self.call(),
            Self.result(), Self.compacted(), Self.call(),
        ])
        XCTAssertEqual(message?.id, "queued-1")
        XCTAssertEqual(message?.midTurn, true)
        XCTAssertEqual(message?.answered, false)
    }

    /// A message with a picture is a message, its words read from its text
    /// blocks; one of a picture alone asks an answer too, and a turn begun by
    /// one ends the search.
    func testAMessageWithAPictureIsAMessage() {
        let worded = Self.read([
            Self.prompt("разбери"),
            Self.queuedBlocks([Self.picture, ["type": "text", "text": "Что на снимке?"]]), Self.call(),
        ])
        XCTAssertEqual(worded?.text, "Что на снимке?")
        XCTAssertEqual(worded?.midTurn, true)
        XCTAssertEqual(worded?.answered, false)

        let bare = Self.read([Self.prompt("разбери"), Self.queuedBlocks([Self.picture]), Self.call()])
        XCTAssertEqual(bare?.text, "[Image]")
        XCTAssertEqual(bare?.midTurn, true)

        // Claude Code may put an empty caption beside a picture pasted alone.
        for caption in ["", " ", "\n"] {
            let empty = Self.read([
                Self.prompt("разбери"), Self.queuedBlocks([["type": "text", "text": caption], Self.picture]), Self.call(),
            ])
            XCTAssertEqual(empty?.text, "[Image]", "caption \(caption.debugDescription)")
            XCTAssertEqual(empty?.midTurn, true)
        }

        let begun = Self.read([
            Self.prompt("разбери"), Self.queued("сколько?"), Self.call(), Self.result(),
            Self.promptBlocks([Self.picture], uuid: "prompt-2"), Self.call(),
        ])
        XCTAssertEqual(begun?.id, "prompt-2")
        XCTAssertEqual(begun?.midTurn, false)
    }

    /// A message that starts a turn is not in the middle of one, and the
    /// search ends at it: a message queued in a turn before is over.
    func testAMessageThatStartsATurnIsNotInTheMiddle() {
        let message = Self.read([
            Self.queued("сколько?"), Self.prompt("дальше", uuid: "prompt-2"), Self.call(),
        ])
        XCTAssertEqual(message?.id, "prompt-2")
        XCTAssertEqual(message?.midTurn, false)
    }

    /// Claude Code's own words to the model, a command, a line the window
    /// typed, a background task's notice and the transcript's other entries
    /// are not the owner's message.
    func testWhatIsNotTheOwnersMessageIsPassedBy() {
        let message = Self.read([
            Self.prompt("разбери"), Self.queued("сколько?"),
            Self.prompt("Stop hook feedback: …", uuid: "meta-1", meta: true),
            Self.queued("/rename epic", id: "queued-2"),
            Self.queued("Saqlume: the owner commented task 12", id: "queued-3"),
            Self.queued("[event 186-1] Saqlume: the owner accepted stage", id: "queued-4"),
            Self.queued("<task-notification>", id: "queued-5", kind: "task-notification"),
            Self.queued("ls", id: "queued-6", mode: "bash"),
            #"{"type":"queue-operation","operation":"enqueue","content":"сколько?"}"#,
            #"{"type":"custom-title","customTitle":"epic"}"#,
            "not json at all",
            Self.call(),
        ])
        XCTAssertEqual(message?.id, "queued-1")
        XCTAssertEqual(message?.answered, false)
    }

    /// Lines in Claude Code's own order are passed by undecoded — a tool's
    /// result, a call, thinking, a copy of the request — and the owner's
    /// words that quote those pieces are still read: in them the quotes are
    /// escaped.
    func testLinesPassedByUndecodedAreNotTheOwnersWords() {
        let quoting = #"почему в журнале "content":[{"tool_use_id" и {"type":"api-request-blob"?"#
        let message = Self.read([
            Self.prompt("разбери"),
            Self.queued(quoting),
            #"{"type":"api-request-blob","message":{"role":"assistant","content":[{"type":"text","text":"ответ"}]}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"thinking","thinking":"ответ","text":"ответ"}]}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","text":"ответ"}]}}"#,
            #"{"type":"user","origin":{"kind":"human"},"message":{"content":[{"tool_use_id":"t","type":"text","text":"дальше"}]}}"#,
        ])
        XCTAssertEqual(message?.text, quoting)
        XCTAssertEqual(message?.answered, false)

        // A block that names a tool call is its result, whatever its words.
        let named = Self.read([
            Self.prompt("разбери"), Self.queued("сколько?"),
            #"{"type":"user","origin":{"kind":"human"},"message":{"content":[{"tool_use_id":"t","type":"text","text":"assistant"}]}}"#,
        ])
        XCTAssertEqual(named?.text, "сколько?")
        XCTAssertEqual(named?.midTurn, true)
    }

    /// A window's line that starts a turn ends the search as the owner's
    /// message would, and asks nothing.
    func testAWindowsLineThatStartsATurnAsksNothing() {
        XCTAssertNil(Self.read([
            Self.queued("сколько?"), Self.prompt("Saqlume: the owner commented task 12"), Self.call(),
        ]))
        XCTAssertNil(Self.read([]))
    }

    /// The file is read from its end, window by window, until the message:
    /// a message further back than the first window is found, up to [most]
    /// bytes (the review of 2026-12-07: 65 results of 64 KiB hid it).
    func testAMessageFurtherBackThanTheFirstWindowIsFound() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("transcript-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("session.jsonl")
        var lines = [Self.prompt("разбери"), Self.queued("сколько?")]
        for _ in 0..<6 { lines += [Self.call(), Self.result(size: 1000)] }
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)

        let found = OwnersLastMessage.read(transcript: url, tail: 1024, most: 1 << 20)
        XCTAssertEqual(found?.id, "queued-1")
        XCTAssertEqual(found?.answered, false)
        XCTAssertNil(OwnersLastMessage.read(transcript: url, tail: 1024, most: 2048), "past the most read")
        XCTAssertNil(OwnersLastMessage.read(transcript: url, tail: 1 << 20, most: 2048), "a first window past the most")
    }

    /// The running reader looks further back than its first four megabytes:
    /// a question followed by sixty-five tools' results of 64 KiB is found
    /// by the guard as it runs (the first review's case of 2026-12-07).
    func testTheRunningReaderLooksPastFourMegabytes() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("transcript-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("session.jsonl")
        var lines = [Self.prompt("разбери"), Self.queued("сколько?")]
        for _ in 0..<65 { lines += [Self.call(), Self.result(size: 64 << 10)] }
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        XCTAssertGreaterThan(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0, 4 << 20)

        XCTAssertNotNil(MidTurnAnswerGuard(language: .ru).reasonAtTurnsEnd(vendor: .claude, transcript: url.path))

        // And past sixteen: the third window.
        lines = [Self.prompt("разбери"), Self.queued("сколько?")]
        for _ in 0..<17 { lines += [Self.call(), Self.result(size: 1 << 20)] }
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        XCTAssertGreaterThan(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0, 17 << 20)
        XCTAssertNotNil(MidTurnAnswerGuard(language: .ru).reasonAtTurnsEnd(vendor: .claude, transcript: url.path))
    }

    /// The file is read from its end: a tail that starts inside a line drops
    /// that line, one that starts at a line's first byte keeps it, and a file
    /// that is not there is nothing.
    func testTheTranscriptIsReadFromItsTail() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("transcript-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("session.jsonl")
        let lines = [Self.prompt("разбери"), String(repeating: "x", count: 5000), Self.queued("сколько?"), Self.call()]
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)

        XCTAssertEqual(OwnersLastMessage.read(transcript: url)?.id, "queued-1")
        let tail = lines[2].utf8.count + lines[3].utf8.count + 2
        XCTAssertEqual(OwnersLastMessage.read(transcript: url, tail: tail + 10, most: tail + 10)?.id, "queued-1")
        XCTAssertEqual(OwnersLastMessage.read(transcript: url, tail: tail, most: tail)?.id, "queued-1", "at a line's start")
        XCTAssertEqual(
            OwnersLastMessage.read(transcript: url, tail: tail + 1, most: tail + 1)?.id, "queued-1", "at its newline"
        )
        let inside = lines[3].utf8.count + 1
        XCTAssertNil(OwnersLastMessage.read(transcript: url, tail: inside, most: inside))
        XCTAssertNil(OwnersLastMessage.read(transcript: folder.appendingPathComponent("none.jsonl")))
    }

    // MARK: The guard

    private struct Run {
        let folder: URL
        let transcript: URL

        init() throws {
            folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("answer-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            transcript = folder.appendingPathComponent("session.jsonl")
        }

        func write(_ lines: [String]) throws {
            try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: transcript)
        }

        func input(
            tool: String = "Bash", agent: String? = nil, event: String = "PreToolUse", said: String? = nil,
            active: Bool = false
        ) throws -> Data {
            var object: [String: Any] = [
                "session_id": "session-1", "cwd": "/tmp/project", "hook_event_name": event,
                "transcript_path": transcript.path, "tool_name": tool, "tool_input": ["command": "ls"],
            ]
            if event == "Stop" {
                object["stop_hook_active"] = active
                if let said { object["last_assistant_message"] = said }
            }
            if let agent { object["agent_id"] = agent }
            return try JSONSerialization.data(withJSONObject: object)
        }
    }

    /// Codex and agy, a message that started the turn and a transcript that
    /// is not there send no turn back.
    func testWhatTheTurnsEndLetsGo() throws {
        let run = try Run()
        defer { try? FileManager.default.removeItem(at: run.folder) }
        let guardian = MidTurnAnswerGuard()
        try run.write([Self.prompt("разбери"), Self.queued("сколько?"), Self.call()])

        XCTAssertNil(guardian.reasonAtTurnsEnd(vendor: .codex, transcript: run.transcript.path))
        XCTAssertNil(guardian.reasonAtTurnsEnd(vendor: .agy, transcript: run.transcript.path))
        XCTAssertNil(guardian.reasonAtTurnsEnd(vendor: .claude, transcript: nil))
        XCTAssertNotNil(guardian.reasonAtTurnsEnd(vendor: .claude, transcript: run.transcript.path))

        try run.write([Self.prompt("сколько?"), Self.call()])
        XCTAssertNil(guardian.reasonAtTurnsEnd(vendor: .claude, transcript: run.transcript.path), "the turn's first message")

        try FileManager.default.removeItem(at: run.transcript)
        XCTAssertNil(guardian.reasonAtTurnsEnd(vendor: .claude, transcript: run.transcript.path))
    }

    /// A `Bash` call goes whatever the owner's message: an answer between
    /// calls reached the owner only retold, and a refusal did not change
    /// that (the trials of 2026-12-07). The other guards' notices come.
    func testABashCallIsNotRefusedForAnUnansweredMessage() throws {
        let run = try Run()
        defer { try? FileManager.default.removeItem(at: run.folder) }
        let notices = LeaseNoticeBox(socketURL: run.folder.appendingPathComponent("helper.sock"))
        try notices.put("the phone is yours", vendor: .claude, sessionID: "session-1")
        try run.write([Self.prompt("разбери"), Self.queued("сколько?"), Self.call()])
        let line = StubDeviceGuardLine(answer: .object([:]))
        let next = try XCTUnwrap(HookBridgeRunner().guardAnswer(
            arguments: ["--guard", "--vendor", "claude"], input: try run.input(),
            guardian: DeviceGuard(line: line, environment: [:], notices: notices),
            stopGuard: SummaryStopGuard(due: nil, answer: MidTurnAnswerGuard()), startedAt: .now()
        ))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: next) as? [String: Any])
        let specific = try XCTUnwrap(object["hookSpecificOutput"] as? [String: Any])
        XCTAssertNil(specific["permissionDecision"])
        XCTAssertEqual(specific["additionalContext"] as? String, "the phone is yours")
    }

    /// A turn that ends with the message still unanswered is sent back, in
    /// one word with the stop guard's other reasons; an answered one ends.
    func testATurnThatNeverAnsweredIsSentBack() throws {
        let run = try Run()
        defer { try? FileManager.default.removeItem(at: run.folder) }
        let due = LeaseNoticeBox(socketURL: run.folder.appendingPathComponent("helper.sock"), folder: LeaseNoticeBox.summaryDueFolder)
        let stopGuard = SummaryStopGuard(
            due: due, language: .ru,
            answer: MidTurnAnswerGuard(language: .ru, timeZone: TimeZone(identifier: "UTC")!)
        )
        func reason(active: Bool = false) throws -> String? {
            guard let output = stopGuard.answer(
                vendor: .claude, input: try run.input(event: "Stop", active: active)) else { return nil }
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: output) as? [String: Any])
            XCTAssertEqual(object["decision"] as? String, "block")
            return object["reason"] as? String
        }

        try run.write([Self.prompt("разбери"), Self.queued("сколько всего задач?"), Self.call(), Self.result()])
        try due.put("due", vendor: .claude, sessionID: "session-1")
        let both = try XCTUnwrap(try reason())
        XCTAssertTrue(
            both.hasPrefix(
                "Saqlume: на сообщение владельца в 08:32 («сколько всего задач?») в чате так и нет твоего ответа. "
                    + "Если ты уже ответил, ответ ушёл в размышления: владелец видит их только пересказом. "
                    + "Ответь ему обычным текстом сейчас: строка set_summary и размышления — не ответ."
            ),
            both
        )
        XCTAssertTrue(both.contains("suggestions"), both)
        // Asked to answer, not to end the turn without a word (the review
        // of 2026-12-07).
        XCTAssertFalse(both.contains("ни слова"), both)
        XCTAssertTrue(both.contains("Ответ владельцу напиши после этого вызова, последним сообщением хода."), both)

        // Another message while the turn sent back goes on: its end asks for
        // the answer too, once.
        try due.put("due", vendor: .claude, sessionID: "session-1")
        let again = try XCTUnwrap(try reason(active: true))
        XCTAssertTrue(again.contains("в чате так и нет твоего ответа"), again)
        XCTAssertFalse(again.contains("ни слова"), again)
        XCTAssertTrue(again.contains("suggestions"), again)
        XCTAssertNil(try reason(active: true))

        try run.write([Self.prompt("разбери"), Self.queued("сколько?"), Self.say("Семь.")])
        XCTAssertNil(try reason())
    }

    /// The bridge as it runs sends back a turn that left the message
    /// unanswered, once: the second `Stop` of it goes (the review of
    /// 2026-12-07: taking the guard off the bridge, or the once, failed no
    /// case).
    func testTheRunningBridgeSendsTheTurnBackOnce() throws {
        let run = try Run()
        defer { try? FileManager.default.removeItem(at: run.folder) }
        try run.write([Self.prompt("разбери"), Self.queued("сколько?"), Self.call(), Self.result()])
        let socket = run.folder.appendingPathComponent("helper.sock")
        func stop(active: Bool) throws -> Data? {
            HookBridgeRunner().guardAnswer(
                arguments: ["--guard", "--vendor", "claude"], input: try run.input(event: "Stop", active: active),
                socketURL: socket
            )
        }

        let output = try XCTUnwrap(try stop(active: false))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: output) as? [String: Any])
        XCTAssertEqual(object["decision"] as? String, "block")
        XCTAssertTrue((object["reason"] as? String)?.contains("сколько?") == true, "\(object)")
        XCTAssertNil(try stop(active: true))
    }

    /// The turn's last message answers when the transcript does not hold it
    /// yet: Claude Code wrote it to the file after the `Stop` hook had read
    /// the file (2026-12-07 15:09, the answer at 10:09:05.325 UTC, the turn
    /// sent back at 10:09:07.621). A last message that is the text written
    /// before the owner's message answers nothing.
    func testTheTurnsLastMessageAnswersBeforeTheTranscriptHoldsIt() throws {
        let run = try Run()
        defer { try? FileManager.default.removeItem(at: run.folder) }
        let stopGuard = SummaryStopGuard(due: nil, language: .ru, answer: MidTurnAnswerGuard(language: .ru))
        try run.write([Self.prompt("разбери"), Self.queued("сколько?"), Self.call(), Self.result()])

        XCTAssertNil(stopGuard.answer(vendor: .claude, input: try run.input(event: "Stop", said: "Семь задач.")))
        XCTAssertNotNil(stopGuard.answer(vendor: .claude, input: try run.input(event: "Stop", said: "")))
        XCTAssertNotNil(stopGuard.answer(vendor: .claude, input: try run.input(event: "Stop", said: " \n ")))
        XCTAssertNotNil(
            stopGuard.answer(vendor: .claude, input: try run.input(event: "Stop", said: "(no content)")),
            "Claude Code's stand-in for a turn with no words"
        )
        XCTAssertNotNil(stopGuard.answer(vendor: .claude, input: try run.input(event: "Stop", said: " (no content)\n")))
        XCTAssertNil(stopGuard.answer(vendor: .claude, input: try run.input(event: "Stop", said: "Text. (no content)")))

        // The same words as before the message, «повтори», may be the old
        // text Claude Code kept: the turn is sent back once, a message
        // where the other way would cost the answer.
        try run.write([
            Self.prompt("разбери"), Self.say("yes"), Self.call(), Self.result(),
            Self.queued("повтори"), Self.call(), Self.result(),
        ])
        XCTAssertNotNil(stopGuard.answer(vendor: .claude, input: try run.input(event: "Stop", said: "yes")))
        XCTAssertNotNil(stopGuard.answer(vendor: .claude, input: try run.input(event: "Stop", said: "\u{FEFF}yes")))
        XCTAssertNil(stopGuard.answer(vendor: .claude, input: try run.input(event: "Stop", said: "yes, again")))

        // The stand-in written as text is no answer either.
        try run.write([
            Self.prompt("разбери"), Self.queued("сколько?"), Self.call(), Self.result(), Self.say("(no content)"),
        ])
        XCTAssertNotNil(stopGuard.answer(vendor: .claude, input: try run.input(event: "Stop")))
    }

    /// A turn's last message that says a text the model wrote before the
    /// message answers nothing, whatever the model wrote after it: replies
    /// after the message may drop out of Claude Code's history — two empty
    /// replies in a row, or thinking left out — and `Stop` then carries an
    /// old text (the third and fourth reviews of 2026-12-07).
    func testATextFromBeforeTheMessageIsNoAnswer() throws {
        let run = try Run()
        defer { try? FileManager.default.removeItem(at: run.folder) }
        let stopGuard = SummaryStopGuard(due: nil, language: .ru, answer: MidTurnAnswerGuard(language: .ru))
        func sentBack(_ said: String) throws -> Bool {
            stopGuard.answer(vendor: .claude, input: try run.input(event: "Stop", said: said)) != nil
        }
        let before = Self.reply([
            ["type": "text", "text": " A"], ["type": "text", "text": " "], ["type": "text", "text": "B "],
            ["type": "tool_use", "id": "toolu_1", "name": "Read", "input": ["file_path": "/a"]],
        ])
        try run.write([Self.prompt("разбери"), before, Self.result(), Self.queued("Question?")])
        XCTAssertTrue(try sentBack("A\n \nB"), "the blocks joined as Claude Code joins them")
        XCTAssertTrue(try sentBack("A\n \nB\n"))
        XCTAssertFalse(try sentBack("AB"))
        XCTAssertFalse(try sentBack("After"))

        // Thinking after the message, left out of the history, changes nothing.
        try run.write([Self.prompt("разбери"), before, Self.result(), Self.queued("Question?"), Self.think()])
        XCTAssertTrue(try sentBack("A\n \nB"))
        XCTAssertFalse(try sentBack("After"))

        // Any text of the turn before the message, not only the newest.
        try run.write([
            Self.prompt("разбери"), Self.say("First"), Self.call(), Self.result(),
            Self.say("Second"), Self.call(), Self.result(), Self.queued("Question?"),
        ])
        XCTAssertTrue(try sentBack("First"))
        XCTAssertTrue(try sentBack("Second"))
        XCTAssertFalse(try sentBack("Third"))

        // The last text of the turn before, and none older.
        try run.write([
            Self.prompt("один"), Self.say("Older"), Self.say("Last"),
            Self.prompt("разбери", uuid: "prompt-2"), Self.queued("Question?"),
        ])
        XCTAssertTrue(try sentBack("Last"))
        XCTAssertFalse(try sentBack("Older"))

        // Trimmed as JavaScript trims: U+FEFF goes, U+0085 stays.
        try run.write([Self.prompt("разбери"), Self.say("\u{FEFF}Before"), Self.call(), Self.result(), Self.queued("Q?")])
        XCTAssertTrue(try sentBack("Before"))
        XCTAssertFalse(try sentBack("\u{0085}Before"))
    }

    /// The model's texts before the message are looked for further back
    /// than the window the message was found in; past the most read they
    /// are not known, and a turn's last message may be one of them.
    func testTheTextsBeforeAreFoundPastTheFirstWindow() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("transcript-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("session.jsonl")
        let lines = [
            Self.prompt("разбери"), Self.say("Before"), Self.result(size: 8000), Self.queued("Question?"),
        ]
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)

        let found = OwnersLastMessage.read(transcript: url, tail: 1024, most: 1 << 20, textsBefore: true)
        XCTAssertEqual(found?.id, "queued-1")
        XCTAssertEqual(found?.textsBefore, ["Before"])
        XCTAssertEqual(found?.mayBeTheTextBefore("Before"), true)
        XCTAssertEqual(found?.mayBeTheTextBefore("After"), false)
        XCTAssertNil(OwnersLastMessage.read(transcript: url, tail: 1024, most: 1 << 20)?.textsBefore, "not asked")

        let far = OwnersLastMessage.read(transcript: url, tail: 1024, most: 2048, textsBefore: true)
        XCTAssertEqual(far?.id, "queued-1")
        XCTAssertNil(far?.textsBefore, "past the most")
        XCTAssertEqual(far?.mayBeTheTextBefore("After"), true)
    }

    /// A text that says nothing once trimmed as Claude Code trims it is no
    /// answer, a lone U+FEFF or one before the stand-in; and the texts
    /// before the message are read only for a `Stop` with a last message.
    func testWhatSaysNothingIsNoAnswer() throws {
        let run = try Run()
        defer { try? FileManager.default.removeItem(at: run.folder) }
        let stopGuard = SummaryStopGuard(due: nil, language: .ru, answer: MidTurnAnswerGuard(language: .ru))
        for said in [
            "\u{FEFF}(no content)", "\u{FEFF}", "\u{FEFF} \n", "(no content)\u{FEFF}",
            "\u{0085}\u{FEFF}\u{0085}", "\u{0085}\u{FEFF}(no content)",
        ] {
            let reply = #"{"type":"assistant","uuid":"a-1","message":{"role":"assistant","content":"#
                + #"[{"type":"thinking","thinking":"x"},{"text":""# + said.replacingOccurrences(of: "\n", with: "\\n")
                + #"","type":"text"}]}}"#
            try run.write([Self.prompt("разбери"), Self.queued("сколько?"), reply])
            XCTAssertNotNil(
                stopGuard.answer(vendor: .claude, input: try run.input(event: "Stop")), said.debugDescription
            )
            XCTAssertNotNil(
                stopGuard.answer(vendor: .claude, input: try run.input(event: "Stop", said: said)),
                said.debugDescription
            )
        }
        XCTAssertTrue(OwnersLastMessage.says("\u{FEFF}✅\u{FEFF}"))
        XCTAssertTrue(OwnersLastMessage.says("\u{0085}7\u{0085}"))
        let pairs = String(repeating: "\u{0085}\u{FEFF}", count: 4096)
        XCTAssertFalse(OwnersLastMessage.says(pairs + "(no content)" + pairs))
        XCTAssertTrue(OwnersLastMessage.says(pairs + "Да" + pairs))

        // A `Stop` with no last message does not ask for the texts before.
        let question = OwnersLastMessage(id: "q", text: "сколько?", at: nil, midTurn: true, answered: false)
        var sparing = MidTurnAnswerGuard(language: .ru)
        sparing.read = { _, textsBefore in textsBefore ? nil : question }
        XCTAssertNotNil(sparing.reasonAtTurnsEnd(vendor: .claude, transcript: "/a.jsonl"))
        XCTAssertNotNil(sparing.reasonAtTurnsEnd(vendor: .claude, transcript: "/a.jsonl", lastMessage: "(no content)"))
        var asking = MidTurnAnswerGuard(language: .ru)
        asking.read = { _, textsBefore in textsBefore ? question : nil }
        XCTAssertNotNil(asking.reasonAtTurnsEnd(vendor: .claude, transcript: "/a.jsonl", lastMessage: "Семь."))
    }

    /// A line is passed by on its bytes only when the shape is its own: a
    /// tool call's arguments holding a tool's result, or a subagent's flag,
    /// and a space before a key's colon do not hide the model's text.
    func testWhatATextLooksLikeInsideAnotherDoesNotHideIt() throws {
        let run = try Run()
        defer { try? FileManager.default.removeItem(at: run.folder) }
        let stopGuard = SummaryStopGuard(due: nil, language: .ru, answer: MidTurnAnswerGuard(language: .ru))
        let lines = [
            #"{"uuid":"a-0","type" : "assistant","message":{"role" : "assistant","content":[{"type":"text","text":"Zero"},"#
                + #"{"type":"tool_use","id":"t","name":"mcp__x","input":{"record":{"content":[{"tool_use_id":"id","#
                + #""type":"tool_result","content":"ok"}]}}}]}}"#,
            #"{"type":"assistant","uuid":"a-1","message":{"role":"assistant","content":[{"type":"text","text":"Before"},"#
                + #"{"type":"tool_use","id":"t","name":"mcp__x","input":{"record":{"content":[{"tool_use_id":"id","#
                + #""type":"tool_result","content":"ok"}]}}}]}}"#,
            #"{"type":"assistant","uuid":"a-2","message":{"role":"assistant","content":[{"type":"text","text":"Second"},"#
                + #"{"type":"tool_use","id":"t","name":"mcp__x","input":{"record":{"isSidechain":true}}}]}}"#,
            #"{"type":"assistant","uuid":"a-3","message":{"role":"assistant","content":[{"type":"thinking","thinking":"x"},"#
                + #"{"type":"text","text" :"Third"},{"type":"tool_use","id":"t","name":"Read","input":{}}]}}"#,
        ]
        try run.write([Self.prompt("разбери")] + lines + [Self.result(), Self.queued("Question?")])
        for said in ["Zero", "Before", "Second", "Third"] {
            XCTAssertNotNil(
                stopGuard.answer(vendor: .claude, input: try run.input(event: "Stop", said: said)), said
            )
        }
        XCTAssertNil(stopGuard.answer(vendor: .claude, input: try run.input(event: "Stop", said: "Fourth")))
    }

    /// The running limit of the reading, as `docs/architecture.md` names it.
    func testTheReadingStopsAtSixtyFourMegabytes() {
        XCTAssertEqual(OwnersLastMessage.tailBytes, 4 << 20)
        XCTAssertEqual(OwnersLastMessage.mostBytes, 64 << 20)
    }

    /// An entry of the model's holds all its blocks when its reply was not
    /// streamed: the answer after thinking, or after a stand-in, is read.
    func testAnAnswerAmongAnEntrysBlocksIsRead() {
        // As Claude Code writes it: compact, the block's type first.
        let compact = #"{"type":"assistant","uuid":"a-1","message":{"role":"assistant","content":"#
            + #"[{"type":"thinking","thinking":"x"},{"type":"text","text":"Yes"},"#
            + #"{"type":"tool_use","id":"toolu_1","name":"Read","input":{}}]}}"#
        let thought = Self.read([Self.prompt("разбери"), Self.queued("сколько?"), compact, Self.result()])
        XCTAssertEqual(thought?.answered, true)

        let thinkingAlone = #"{"type":"assistant","uuid":"a-2","message":{"role":"assistant","content":"#
            + #"[{"type":"thinking","thinking":"x"}]}}"#
        let silent = Self.read([Self.prompt("разбери"), Self.queued("сколько?"), thinkingAlone])
        XCTAssertEqual(silent?.answered, false)

        // A text block with its keys in another order.
        let reordered = #"{"type":"assistant","uuid":"a-3","message":{"role":"assistant","content":"#
            + #"[{"type":"thinking","thinking":"x"},{"text":"Yes","type":"text"}]}}"#
        XCTAssertEqual(Self.read([Self.prompt("разбери"), Self.queued("сколько?"), reordered])?.answered, true)

        let standIn = Self.read([
            Self.prompt("разбери"), Self.queued("сколько?"),
            Self.reply([["type": "text", "text": "(no content)"], ["type": "text", "text": "OK"]]),
        ])
        XCTAssertEqual(standIn?.answered, true)
    }

    /// The file is read up to the end it had when the reading began: an
    /// answer written meanwhile is not read.
    func testTheTranscriptIsReadUpToItsEndAtTheStart() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("transcript-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("session.jsonl")
        let lines = [Self.prompt("разбери"), Self.queued("сколько?"), Self.call(), Self.result()]
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        let end = UInt64(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0)
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((Self.say("Семь.") + "\n").utf8))
        try handle.close()

        XCTAssertEqual(OwnersLastMessage.read(transcript: url, end: end)?.answered, false)
        XCTAssertEqual(OwnersLastMessage.read(transcript: url, tail: 64, end: end)?.answered, false)
        XCTAssertEqual(OwnersLastMessage.read(transcript: url)?.answered, true)
    }

    /// The words of a long message are cut, and a message with no time says
    /// none.
    func testTheRefusalQuotesTheMessageShort() {
        let long = String(repeating: "слово ", count: 30)
        let said = AgentNotices.unansweredOwner(at: nil, said: long, in: .en)
        XCTAssertTrue(said.hasPrefix("Saqlume: there is still no answer of yours in the chat to the owner's message (\""), said)
        XCTAssertTrue(said.contains("…\")"), said)
    }

    // MARK: The reminder and the tool

    /// The reminder beside the owner's message starts with the answer, not
    /// with the line under the console, and asks for one mid-turn by the
    /// turn's last message.
    func testTheReminderStartsWithTheAnswer() {
        XCTAssertTrue(AgentNotices.summaryReminder(in: .ru).hasPrefix(
            "Saqlume: на сообщение владельца отвечай текстом в чат: строка set_summary под консолью "
                + "и твои размышления — не ответ."
        ))
        XCTAssertTrue(AgentNotices.summaryReminder(in: .en).hasPrefix(
            "Saqlume: answer the owner's message with text in the chat: the set_summary line under the "
                + "console and your thinking are not an answer."
        ))
        XCTAssertTrue(AgentNotices.summaryReminder(in: .ru).contains(
            "Если оно пришло посреди хода, ответь на него текстом не позже последнего сообщения хода"
        ))
        XCTAssertTrue(AgentNotices.summaryReminder(in: .en).contains(
            "answer it with text in your turn's last message at the latest"
        ))
    }
}
