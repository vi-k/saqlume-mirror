import Foundation
import XCTest
@testable import SaqlumeCore

/// The errors codex turns ended on, read from the files of its threads for
/// History: codex calls no hook on such a turn (the owner's task 228). The
/// lines are codex's own, as 0.164 to 0.177 wrote them on the owner's
/// machine, their ids and the words of the conversation replaced.
final class CodexTurnFailuresTests: XCTestCase {
    private let thread = "01a178e8-e20e-7c23-b1d6-1b0c319a6aa6"
    private var root: URL!
    private var file: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("codex-turn-failures-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        file = root.appendingPathComponent("rollout-2026-10-26T20-51-29-\(thread).jsonl")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// The end of a turn an error ended gives its error, as codex wrote it,
    /// of the line's moment. The end of a turn that ended well, a turn the
    /// owner cut short, a retry codex lived through and an answer that
    /// speaks of an error give none.
    func testOnlyTheEndOfATurnAnErrorEndedGivesAFailure() throws {
        try write([
            Self.started(at: "2026-10-26T15:51:30.579Z"),
            Self.streamError(at: "2026-10-26T15:52:00.000Z"),
            Self.completed(at: "2026-10-26T15:52:30.100Z", answer: #"Нашёл: \"error\":{\"message\":\"x\"}"#),
            Self.aborted(at: "2026-10-26T15:53:10.000Z"),
            Self.started(at: "2026-10-26T15:54:00.000Z"),
            Self.failed(at: "2026-10-26T15:55:03.462Z"),
        ])
        let reader = reader()

        XCTAssertEqual(reader.newFailures(threadID: thread, after: nil), [
            CodexTurnFailure(
                text: "Selected model is at capacity. Please try a different model.",
                at: moment("2026-10-26T15:55:03.462Z"),
                info: CodexErrorInfo(kind: "server_overloaded")
            ),
        ])
        // Said once: the next reading starts where this one stopped.
        XCTAssertEqual(reader.newFailures(threadID: thread, after: nil), [])
    }

    /// The file is read on from where the last reading stopped: an error
    /// written since is read, and only it; a line codex is still writing is
    /// read once it is whole.
    func testAnErrorWrittenSinceIsReadOnItsOwn() throws {
        try write([Self.failed(at: "2026-12-07T17:06:52.076Z", message: Self.policy, kind: "cyber_policy")])
        let reader = reader()
        XCTAssertEqual(reader.newFailures(threadID: thread, after: nil).map(\.text), [Self.policy])

        let next = Self.failed(at: "2026-12-09T07:14:44.843Z", message: Self.limit, kind: "usage_limit_exceeded")
        let cut = next.index(next.startIndex, offsetBy: next.count / 2)
        try append(Self.started(at: "2026-12-09T07:14:40.000Z") + "\n" + String(next[..<cut]))
        XCTAssertEqual(reader.newFailures(threadID: thread, after: nil), [])

        try append(String(next[cut...]) + "\n")
        XCTAssertEqual(
            reader.newFailures(threadID: thread, after: nil),
            [CodexTurnFailure(
                text: Self.limit, at: moment("2026-12-09T07:14:44.843Z"),
                info: CodexErrorInfo(kind: "usage_limit_exceeded")
            )]
        )
    }

    /// What the thread said before is its past: a file seen the first time
    /// gives only the errors after [floor], or after the reader's own start
    /// when there is no floor.
    func testAFirstReadingGivesOnlyTheErrorsAfterTheFloor() throws {
        try write([
            Self.failed(at: "2026-12-09T07:14:44.843Z", message: Self.limit, kind: "usage_limit_exceeded"),
            Self.started(at: "2026-12-09T07:20:00.000Z"),
            Self.failed(at: "2026-12-09T07:20:05.000Z"),
        ])
        XCTAssertEqual(
            reader().newFailures(threadID: thread, after: moment("2026-12-09T07:14:44.843Z")).map(\.at),
            [moment("2026-12-09T07:20:05.000Z")]
        )
        let late = DarwinCodexTurnFailures(
            home: root, rollouts: { [thread, file] _ in [thread: file!] },
            clock: { Date(timeIntervalSince1970: 1_797_000_000) }
        )
        XCTAssertEqual(late.newFailures(threadID: thread, after: nil), [])
    }

    /// An event of the session finds at once a file the look before missed:
    /// its prompt would hide the error before it (the review of task 400,
    /// finding 2).
    func testAnEventFindsAFileTheFirstLookMissed() throws {
        let found = LockedBox<URL?>(nil)
        let reader = DarwinCodexTurnFailures(
            home: root,
            rollouts: { [thread] _ in found.value.map { [thread: $0] } ?? [:] },
            clock: { Date(timeIntervalSince1970: 0) }
        )
        XCTAssertEqual(reader.newFailures(threadID: thread, after: nil, atEvent: true), [])
        try write([Self.failed(at: "2026-10-26T15:55:03.462Z")])
        found.change { $0 = self.file }
        XCTAssertEqual(reader.newFailures(threadID: thread, after: nil), [], "a cycle waits")
        XCTAssertEqual(reader.newFailures(threadID: thread, after: nil, atEvent: true).count, 1)
    }

    /// The file is the one the table of threads names, asked for once; a
    /// thread the table has no file for is asked about again only a while
    /// later, and a file gone is looked for again.
    func testTheFileIsTheOneTheTableNames() throws {
        let asked = LockedBox(0)
        let now = LockedBox(Date(timeIntervalSince1970: 0))
        let found = LockedBox<URL?>(nil)
        let reader = DarwinCodexTurnFailures(
            home: root,
            rollouts: { [thread] _ in
                asked.change { $0 += 1 }
                return found.value.map { [thread: $0] } ?? [:]
            },
            clock: { now.value }
        )
        XCTAssertEqual(reader.newFailures(threadID: thread, after: nil), [])
        XCTAssertEqual(reader.newFailures(threadID: thread, after: nil), [])
        XCTAssertEqual(asked.value, 1)

        try write([Self.failed(at: "2026-10-26T15:55:03.462Z")])
        found.change { $0 = self.file }
        now.change { $0 = $0.addingTimeInterval(DarwinCodexTurnFailures.lookAgain) }
        XCTAssertEqual(reader.newFailures(threadID: thread, after: nil).count, 1)
        XCTAssertEqual(reader.newFailures(threadID: thread, after: nil), [])
        XCTAssertEqual(asked.value, 2)

        try FileManager.default.removeItem(at: file)
        XCTAssertEqual(reader.newFailures(threadID: thread, after: nil), [])
        try write([Self.failed(at: "2026-10-26T16:00:00.000Z")])
        XCTAssertEqual(reader.newFailures(threadID: thread, after: nil).count, 1)
        XCTAssertEqual(asked.value, 3)
    }

    /// An error's words are cut as an answer is, and an error with no words
    /// is none.
    func testAnErrorsWordsAreCutAsAnAnswer() {
        let long = String(repeating: "ж", count: SessionSummary.longestAnswer + 10)
        XCTAssertEqual(
            DarwinCodexTurnFailures.failure(Data(Self.failed(at: "2026-10-26T15:55:03Z", message: long).utf8))?
                .text.count,
            SessionSummary.longestAnswer
        )
        XCTAssertNil(DarwinCodexTurnFailures.failure(Data(Self.failed(at: "2026-10-26T15:55:03Z", message: " ").utf8)))
    }

    // MARK: - codex's lines

    private static let overloaded = "Selected model is at capacity. Please try a different model."
    private static let limit = "You’ve hit your usage limit. Visit https://chatgpt.com/settings/usage to purchase more "
        + "credits or try again at Dec 14th, 2026 8:48 AM."
    private static let policy = "This content was flagged for possible cybersecurity risk. If this seems wrong, try "
        + "rephrasing your request."

    private static func started(at: String) -> String {
        #"{"timestamp":"\#(at)","type":"event_msg","payload":{"type":"task_started","#
            + #""turn_id":"01a178e8-e20e-7c23-b1d6-1b0c319a6aa6","started_at":1793029890,"#
            + #""model_context_window":258400,"collaboration_mode_kind":"default"}}"#
    }

    private static func completed(at: String, answer: String) -> String {
        #"{"timestamp":"\#(at)","type":"event_msg","payload":{"type":"task_complete","#
            + #""root_turn_id":"01a178e8-e20e-7c23-b1d6-1b0c319a6aa6","#
            + #""turn_id":"01a178e8-e20e-7c23-b1d6-1b0c319a6aa6","last_agent_message":"\#(answer)","#
            + #""started_at":1793029890,"completed_at":1793029950,"duration_ms":60000,"#
            + #""time_to_first_token_ms":2033}}"#
    }

    private static func failed(at: String, message: String = overloaded, kind: String = "server_overloaded") -> String {
        #"{"timestamp":"\#(at)","ordinal":89,"type":"event_msg","payload":{"type":"task_complete","#
            + #""root_turn_id":"01a178e8-e20e-7c23-b1d6-1b0c319a6aa6","#
            + #""turn_id":"01a178e8-e20e-7c23-b1d6-1b0c319a6aa6","last_agent_message":null,"#
            + #""error":{"message":"\#(message)","codex_error_info":"\#(kind)"},"#
            + #""started_at":1793029890,"completed_at":1793030103,"duration_ms":212883,"#
            + #""time_to_first_token_ms":9951}}"#
    }

    private static func aborted(at: String) -> String {
        #"{"timestamp":"\#(at)","ordinal":27,"type":"event_msg","payload":{"type":"turn_aborted","#
            + #""root_turn_id":"01a1efd5-dfe0-7ac1-acbe-4026eed3b734","#
            + #""turn_id":"01a1efd5-dfe0-7ac1-acbe-4026eed3b734","reason":"interrupted","started_at":1795025133}}"#
    }

    /// A retry, its fields as codex's protocol names them
    /// (`StreamErrorEvent`), its words made up: codex 0.164 to 0.177 wrote
    /// none to the owner's files.
    private static func streamError(at: String) -> String {
        #"{"timestamp":"\#(at)","type":"event_msg","payload":{"type":"stream_error","#
            + #""message":"Reconnecting... 1/5","codex_error_info":{"response_stream_disconnected":"#
            + #"{"http_status_code":null}},"additional_details":"stream disconnected before completion"}}"#
    }

    // MARK: - Files

    private func reader() -> DarwinCodexTurnFailures {
        DarwinCodexTurnFailures(
            home: root, rollouts: { [thread, file] _ in [thread: file!] }, clock: { Date(timeIntervalSince1970: 0) }
        )
    }

    private func write(_ lines: [String]) throws {
        try Data(lines.map { $0 + "\n" }.joined().utf8).write(to: file)
    }

    private func append(_ text: String) throws {
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    private func moment(_ text: String) -> Date {
        DarwinOwnerShellCommands.moment(text)!
    }
}

private final class LockedBox<Value>: @unchecked Sendable {
    init(_ value: Value) { stored = value }
    private let lock = NSLock()
    private var stored: Value
    var value: Value { lock.withLock { stored } }
    func change(_ body: (inout Value) -> Void) { lock.withLock { body(&stored) } }
}
