import Foundation
import XCTest

@testable import SaqlumeCore

/// The owner's comments on the lines a session changed (task 453) as its
/// store keeps them, and the three ways a session hears of those the window
/// did not type.
final class SessionLineCommentTests: XCTestCase {
    private static let session = "claude-one"
    private static let own = ProcessIdentity(pid: 10, startTime: 1, uid: 501)
    private static let other = ProcessIdentity(pid: 20, startTime: 2, uid: 501)
    private var root: URL!
    private var place: SessionCommentPlace!
    private let desk = SessionCommentDesk()

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: "\(testTemporaryRoot)/sl-comments-\(UUID().uuidString)")
        let changes = SessionChangeDesk(base: root.path, project: "/private/app")
        let store = changes.store(Self.session)
        try FileManager.default.createDirectory(atPath: store.folder, withIntermediateDirectories: true)
        try store.save(SessionChangeRecord(project: "/private/app", session: Self.session, id: "k3f9x2ab"))
        place = try XCTUnwrap(SessionCommentPlace(Self.session, changes))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private static func at(_ file: String = "lib/a.dart", code: [String] = ["-one", "+two"]) -> TrackerLinePlace {
        var place = TrackerLinePlace(file: file, at: 1_800_000_000)
        place.now = .init(blob: "bbbb", from: 4, to: 5)
        place.code = code
        return place
    }

    private static func packet(_ id: String, _ texts: [String], words: String = "", code: [String] = ["-one", "+two"])
        -> TrackerLinePacket
    {
        TrackerLinePacket(
            id: id, words: words,
            comments: texts.enumerated().map { .init(what: .new(id: "\(id)-\($0)", place: at(code: code)), text: $1) })
    }

    private func file() -> Data? { FileManager.default.contents(atPath: place.folder + "/" + TrackerLineComments.file) }

    private func refusal(_ body: () async throws -> Void) async -> SessionCommentRefusal? {
        do {
            try await body()
            return nil
        } catch { return error as? SessionCommentRefusal }
    }

    // MARK: Kept

    func testAPacketIsToldWhole() async throws {
        let sent = try await desk.send(
            Self.packet("a", ["why?", "drop it"], words: "In general fine."), to: place, process: Self.own, at: 7)
        XCTAssertEqual(
            sent.text,
            """
            Saqlume: the owner sent 2 comments on your changes k3f9x2ab, packet 1. Answer each with answer_comments.

            In general fine.

            ### Comment 1 · `lib/a.dart` · lines 4–5

            ```diff
            -one
            +two
            ```

            why?

            ### Comment 2 · `lib/a.dart` · lines 4–5

            ```diff
            -one
            +two
            ```

            drop it
            """)
        // The window's line: no message of the owner's.
        XCTAssertTrue(LiveHelperDaemon.isWindowsLine(sent.text))
        XCTAssertNil(SessionTurns.ownersWords(sent.text))
        let kept = try desk.read(place)
        XCTAssertEqual(kept.packets.first?.process?.pid, 10)
        XCTAssertNil(kept.packets.first?.delivered)
    }

    func testAPacketSentAgainWritesNothing() async throws {
        let first = try await desk.send(Self.packet("a", ["why?"]), to: place, process: nil, at: 7)
        let before = file()
        let again = try await desk.send(Self.packet("a", ["why?"]), to: place, process: Self.own, at: 9)
        XCTAssertEqual(again.text, first.text)
        XCTAssertEqual(again.packet.number, 1)
        XCTAssertEqual(file(), before)
    }

    /// It is typed into a console: 60 KB, and what fits is said.
    func testAPacketTooLongSaysHowManyFit() async throws {
        let long = String(repeating: "я", count: 4_500)
        let refused = await refusal {
            _ = try await self.desk.send(Self.packet("a", Array(repeating: long, count: 9)), to: self.place, process: nil, at: 7)
        }
        XCTAssertEqual(refused, .tooMany(fits: 6))
        XCTAssertNil(file())
        let sent = try await desk.send(Self.packet("a", Array(repeating: long, count: 6)), to: place, process: nil, at: 7)
        XCTAssertLessThanOrEqual(sent.text.utf8.count, SessionCommentDesk.longestText)
    }

    func testChangesForgottenTakeNoComments() async throws {
        try FileManager.default.removeItem(atPath: place.folder)
        let refused = await refusal {
            _ = try await self.desk.send(Self.packet("a", ["why?"]), to: self.place, process: nil, at: 7)
        }
        XCTAssertEqual(refused, .gone)
        XCTAssertFalse(FileManager.default.fileExists(atPath: place.folder), "nothing comes back")
    }

    func testAFileNotReadIsLeftAlone() async throws {
        let path = place.folder + "/" + TrackerLineComments.file
        try Data("{".utf8).write(to: URL(fileURLWithPath: path))
        let refused = await refusal {
            _ = try await self.desk.send(Self.packet("a", ["why?"]), to: self.place, process: nil, at: 7)
        }
        XCTAssertEqual(refused, .unread)
        XCTAssertEqual(file(), Data("{".utf8))
    }

    func testAnswers() async throws {
        _ = try await desk.send(Self.packet("a", ["why?", "drop it"]), to: place, process: nil, at: 7)
        let unsaid = await refusal {
            _ = try await self.desk.answer(
                [.init(comment: 1, packet: 1, fixed: false, text: "")], in: self.place, by: "one", at: 8)
        }
        XCTAssertEqual(unsaid, .unsaid(comment: 1))
        let unknown = await refusal {
            _ = try await self.desk.answer(
                [.init(comment: 1, packet: 1, fixed: true, text: ""), .init(comment: 3, packet: 1, fixed: true, text: "")],
                in: self.place, by: "one", at: 8)
        }
        XCTAssertEqual(unknown, .noSuch(comment: 3))
        XCTAssertEqual(try desk.read(place).due().map(\.number), [1, 2], "all of them or none")
        let after = try await desk.answer(
            [.init(comment: 1, packet: 1, fixed: true, text: "")], in: place, by: "one", at: 8)
        XCTAssertEqual(after.due().map(\.number), [2])
    }

    func testAPacketAnsweredHasReachedTheSession() async throws {
        _ = try await desk.send(Self.packet("a", ["why?"]), to: place, process: nil, at: 7)
        _ = try await desk.send(Self.packet("b", ["and this?"]), to: place, process: nil, at: 8)
        XCTAssertEqual(try desk.read(place).packets.map(\.delivered), [nil, nil])
        _ = try await desk.answer([.init(comment: 1, packet: 1, fixed: true, text: "")], in: place, by: "one", at: 9)
        XCTAssertEqual(try desk.read(place).packets.map(\.delivered), [9, nil])
    }

    // MARK: Heard of

    /// The bridge of a session of process [process].
    private func runner(_ process: ProcessIdentity) -> HookBridgeRunner {
        HookBridgeRunner(
            receivedAt: { Date(timeIntervalSince1970: 1_787_318_055) }, requestID: { "request" }, report: { _ in },
            noticeReader: { _ in NoticeReader(ancestors: [process], running: { _ in true }, session: process) })
    }

    private var boxes: URL { root.appendingPathComponent("run", isDirectory: true) }
    private var box: LeaseNoticeBox { LeaseNoticeBox(boxes: boxes, folder: LeaseNoticeBox.commentFolder) }

    private enum Way: CaseIterable {
        case command, end, message
    }

    /// What a session of [process] hears of an event, whole.
    private func heard(
        _ way: Way, _ vendor: AgentVendor, _ process: ProcessIdentity = own, session: String = "one", again: Bool = false,
        subagent: Bool = false
    ) throws -> String {
        var event: [String: Any] = ["session_id": session, "cwd": "/tmp"]
        if subagent { event["agent_id"] = "sub" }
        switch way {
        case .command:
            event["hook_event_name"] = "PreToolUse"
            event["tool_name"] = "Bash"
            event["tool_input"] = ["command": "ls"]
        case .end:
            event["hook_event_name"] = "Stop"
            event["stop_hook_active"] = again
        case .message:
            event["hook_event_name"] = "UserPromptSubmit"
            event["prompt"] = "go on"
        }
        let input = try JSONSerialization.data(withJSONObject: event)
        var out = Data()
        if way == .message {
            struct Silent: HookBridgeTransport { func send(_ data: Data) throws {} }
            runner(process).run(
                arguments: ["--vendor", vendor.rawValue, "--event", "UserPromptSubmit"], input: input, transport: Silent(), languageIn: boxes,
                output: { out += $0 })
        } else {
            out = runner(process).guardAnswer(
                arguments: ["--guard", "--vendor", vendor.rawValue], input: input,
                socketURL: boxes.appendingPathComponent("helper.sock"), boxes: boxes) ?? Data()
        }
        return String(decoding: out, as: UTF8.self)
    }

    func testANoticeIsHeardOnceWhateverComesFirst() throws {
        for vendor in [AgentVendor.claude, .codex] {
            for way in Way.allCases {
                try box.post("comments here", vendor: vendor, sessionID: "one", process: Self.own)
                XCTAssertTrue(try heard(way, vendor).contains("comments here"), "\(vendor) \(way)")
                for next in Way.allCases {
                    XCTAssertFalse(try heard(next, vendor).contains("comments here"), "\(vendor) \(way), then \(next)")
                }
            }
        }
    }

    /// One conversation in two consoles: the one the packet was sent to.
    func testTheOtherConsoleDoesNotHear() throws {
        try box.post("comments here", vendor: .claude, sessionID: "one", process: Self.own)
        for way in Way.allCases {
            XCTAssertFalse(try heard(way, .claude, Self.other).contains("comments here"), "\(way)")
        }
        XCTAssertTrue(try heard(.end, .claude).contains("comments here"))
    }

    /// After /clear the process goes on under another id, and the changes
    /// are gone.
    func testTheNextConversationDoesNotHear() throws {
        try box.post("comments here", vendor: .claude, sessionID: "one", process: Self.own)
        for way in Way.allCases {
            XCTAssertFalse(try heard(way, .claude, session: "two").contains("comments here"), "\(way)")
        }
    }

    /// A turn sent back once hears of comments come since: each is told
    /// once, so it cannot go round. A subagent's command does not take them.
    func testATurnSentBackHearsStill() throws {
        try box.post("comments here", vendor: .claude, sessionID: "one", process: Self.own)
        XCTAssertFalse(try heard(.command, .claude, subagent: true).contains("comments here"))
        XCTAssertTrue(try heard(.end, .claude, again: true).contains("comments here"))
        XCTAssertEqual(try heard(.end, .claude, again: true), "")
    }

    func testTheReminderNamesTheChanges() {
        XCTAssertEqual(FeedDue.read(FeedDue.comments("k3f9x2ab").notice), [.comments("k3f9x2ab")])
        for language in [AppLanguage.Resolved.en, .ru] {
            let said = AgentNotices.feedDue([.comments("k3f9x2ab")], answered: true, in: language)
            XCTAssertTrue(said.contains("k3f9x2ab") && said.contains("answer_comments"), said)
            XCTAssertFalse(said.contains("post_task"), said)
        }
    }
}
