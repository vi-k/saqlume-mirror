import Foundation
import XCTest
@testable import SaqlumeCore

/// When a session's conversation began, which a resumed session's process
/// long postdates: «нужно и время от начала беседы» (the owner, 2026-11-07).
final class ConversationStartsTests: XCTestCase {
    private let conversation = "d74e168b-f22c-4004-aaca-f08c11b0fc3c"
    private let began = Date(timeIntervalSince1970: 1_793_944_154)
    private let now = Date(timeIntervalSince1970: 1_794_000_000)

    /// Claude Code writes a conversation into the folder of the working
    /// folder it was in, from the first message; the file is found in
    /// whichever folder holds it, and only its birth is looked at.
    func testAClaudeConversationBeganWhenItsFileWasMade() {
        let projects = URL(fileURLWithPath: "/home/.claude/projects", isDirectory: true)
        let folders = ["-Users-owner-a", "-Users-owner-b"].map {
            projects.appendingPathComponent($0, isDirectory: true)
        }
        let file = folders[1].appendingPathComponent(conversation + ".jsonl")
        let looked = LockedBox<[URL]>([])
        var starts = ConversationStarts(
            birth: { [began] url in
                looked.change { $0.append(url) }
                return url == file ? began : nil
            },
            folders: { folders },
            threads: { _ in XCTFail("no codex thread asked about"); return nil }
        )

        XCTAssertEqual(starts.starts(of: [(.claude, conversation)], now: now), [conversation: began])
        // Kept: a conversation does not begin twice.
        XCTAssertEqual(
            starts.starts(of: [(.claude, conversation)], now: now.addingTimeInterval(1)),
            [conversation: began]
        )
        XCTAssertEqual(looked.value.count, 2)
    }

    /// The file comes with the first message, not with the process: one not
    /// there is looked for again, but not every cycle.
    func testAConversationNotFoundIsLookedForAgainAWhileLater() {
        let folder = URL(fileURLWithPath: "/home/.claude/projects/-Users-owner", isDirectory: true)
        let made = LockedBox(false)
        let asked = LockedBox(0)
        var starts = ConversationStarts(
            birth: { [began] _ in
                asked.change { $0 += 1 }
                return made.value ? began : nil
            },
            folders: { [folder] },
            threads: { _ in nil }
        )

        XCTAssertEqual(starts.starts(of: [(.claude, conversation)], now: now), [:])
        made.change { $0 = true }
        XCTAssertEqual(starts.starts(of: [(.claude, conversation)], now: now.addingTimeInterval(10)), [:])
        XCTAssertEqual(asked.value, 1, "not every cycle")
        XCTAssertEqual(
            starts.starts(
                of: [(.claude, conversation)],
                now: now.addingTimeInterval(ConversationStarts.lookAgain)
            ),
            [conversation: began]
        )
    }

    /// A name that is not a conversation's never becomes part of a path, and
    /// agy is not asked.
    func testOnlyAConversationsIdentifierIsLookedFor() {
        var starts = ConversationStarts(
            birth: { _ in XCTFail("nothing looked at"); return nil },
            folders: { [URL(fileURLWithPath: "/home/.claude/projects/x")] },
            threads: { _ in XCTFail("nothing asked"); return nil }
        )

        XCTAssertEqual(
            starts.starts(of: [(.claude, "not-a-conversation/evil"), (.agy, conversation)], now: now),
            [:]
        )
    }

    /// A codex thread began when codex made it, as its table says.
    func testACodexThreadBeganWhenCodexMadeIt() {
        let asked = LockedBox<[[String]]>([])
        var starts = ConversationStarts(
            birth: { _ in nil },
            folders: { [] },
            threads: { [began] ids in
                asked.change { $0.append(ids) }
                return ["thread-a": began]
            }
        )

        XCTAssertEqual(
            starts.starts(of: [(.codex, "thread-a"), (.codex, "thread-b")], now: now),
            ["thread-a": began]
        )
        XCTAssertEqual(
            starts.starts(of: [(.codex, "thread-a")], now: now.addingTimeInterval(1)),
            ["thread-a": began]
        )
        XCTAssertEqual(asked.value, [["thread-a", "thread-b"]])
    }

    /// The birth of a real file, read without opening it.
    func testTheBirthOfAFileIsWhenItWasMade() throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".jsonl")
        let before = Date().addingTimeInterval(-1)
        try Data("{}".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        let birth = try XCTUnwrap(ConversationStarts.birth(file))
        XCTAssertGreaterThan(birth, before)
        XCTAssertLessThan(birth, Date().addingTimeInterval(1))
        XCTAssertNil(ConversationStarts.birth(file.appendingPathExtension("gone")))
        XCTAssertNil(
            ConversationStarts.birth(FileManager.default.temporaryDirectory),
            "a folder is no conversation"
        )
    }
}

private final class LockedBox<Value>: @unchecked Sendable {
    init(_ value: Value) { stored = value }
    private let lock = NSLock()
    private var stored: Value
    var value: Value { lock.withLock { stored } }
    func change(_ body: (inout Value) -> Void) { lock.withLock { body(&stored) } }
}
