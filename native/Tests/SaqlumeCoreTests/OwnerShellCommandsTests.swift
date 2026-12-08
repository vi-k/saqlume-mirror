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
