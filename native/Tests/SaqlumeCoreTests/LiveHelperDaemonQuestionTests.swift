#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
@testable import SaqlumeCore
import XCTest

/// A question codex asked the owner while its turn goes on, through the
/// helper: read from its conversation, it calls him from the row with its
/// first line, and his «Видел» on that question answers it (task 403).
final class LiveHelperDaemonQuestionTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let thread = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5c"

    private static let codex = ProcessSnapshot(
        identity: ProcessIdentity(
            pid: 4_343,
            startTime: UInt64(now.addingTimeInterval(-3_600).timeIntervalSince1970 * 1_000_000),
            uid: getuid()
        ),
        parentPID: 1,
        resolvedExecutablePath: "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex",
        cwd: "/private/project",
        cpuPercent: MachineCPUShare(percent: 0),
        residentBytes: 1_024,
        basename: "codex"
    )

    func testACodexQuestionCallsFromTheRowUntilTheOwnerSawIt() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.codex]]
        )
        fixture.sessionMetadataByPID = [
            Self.codex.identity.pid: AgentSessionMetadata(name: "codex-a", reportedState: nil, sessionID: Self.thread),
        ]
        defer { fixture.remove() }
        let running = try await fixture.start()
        func row() async throws -> AgentSession {
            let current = await running.daemon.shared.snapshot()
            return try XCTUnwrap(current?.agents.first { $0.pid == Self.codex.identity.pid })
        }
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .codex, event: "PreToolUse", sessionID: Self.thread, cwdBasename: "project",
            timestamp: fixture.clock.now()
        )), context: .unknown)
        await running.daemon.runSamplingCycle()
        let quiet = try await row()
        XCTAssertNil(quiet.askedMidTurnSince)

        fixture.clock.advance(by: 2)
        let asked = fixture.clock.now()
        fixture.ownerCommands.wrote(
            .message, "Какой вид взять?\n- Короткий\n- Полный", at: asked, vendor: .codex, sessionID: Self.thread,
            asks: true
        )
        fixture.ownerCommands.wrote(
            .message, "Первая часть готова.", at: asked.addingTimeInterval(1), vendor: .codex,
            sessionID: Self.thread
        )
        fixture.clock.advance(by: 3)
        await running.daemon.runSamplingCycle()
        fixture.clock.advance(by: 5)
        await running.daemon.runSamplingCycle()
        let calling = try await row()
        XCTAssertEqual(calling.state, AgentSessionState.working.rawValue)
        XCTAssertEqual(calling.askedMidTurnSince, asked)
        XCTAssertEqual(calling.askedMidTurnText, "Какой вид взять?")
        XCTAssertEqual(calling.attention, SessionAttention.unseen.rawValue)

        _ = try await running.daemon.handle(.acknowledgeSession(calling.id, since: asked))
        let seen = try await row()
        XCTAssertEqual(seen.attention, SessionAttention.seen.rawValue)
        XCTAssertEqual(seen.askedMidTurnSince, asked, "seen, the question still stands")
        await running.runtime.shutdown()
    }

    /// The row carries codex's questions for the window to answer: an answer
    /// takes away the one it names, the owner's other words none, and Esc,
    /// which codex tells of with no word in the conversation, all of them
    /// (task 518). The answer stands in History as a picker's does.
    func testTheRowCarriesCodexsQuestionsTillTheyAreAnsweredOrTheTurnIsCut() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.codex]]
        )
        fixture.sessionMetadataByPID = [
            Self.codex.identity.pid: AgentSessionMetadata(name: "codex-a", reportedState: nil, sessionID: Self.thread),
        ]
        defer { fixture.remove() }
        let running = try await fixture.start()
        func asked() async throws -> [[String]] {
            fixture.clock.advance(by: 5)
            await running.daemon.runSamplingCycle()
            let current = await running.daemon.shared.snapshot()
            let row = try XCTUnwrap(current?.agents.first { $0.pid == Self.codex.identity.pid })
            return (row.codexQuestions ?? []).map { $0.questions.map(\.question) }
        }
        func hear(_ event: String, prompt: String? = nil, question: String? = nil, answered: [String]? = nil) async throws {
            fixture.clock.advance(by: 2)
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .codex, event: event, sessionID: Self.thread, cwdBasename: "project",
                timestamp: fixture.clock.now(), prompt: prompt, question: question, answeredQuestions: answered
            )), context: .unknown)
        }
        let ask = CodexAsk(
            id: "item", questions: [.init(title: "Какой вид?", options: ["Полный"]), .init(title: "Куда?", options: [])])
        try await hear("UserPromptSubmit", prompt: "сделай")
        let none = try await asked()
        XCTAssertEqual(none, [])
        fixture.ownerCommands.wrote(
            .message, "Какой вид?\nКуда?", at: fixture.clock.now(), vendor: .codex, sessionID: Self.thread, asks: true,
            ask: ask)
        let both = try await asked()
        XCTAssertEqual(both, [["Какой вид?", "Куда?"]])

        try await hear("UserPromptSubmit", prompt: "и поправь README")
        let still = try await asked()
        XCTAssertEqual(still, both)
        try await hear(
            "UserPromptSubmit", prompt: "\u{1C}Какой вид? →\u{1D} Полный", question: "Какой вид?",
            answered: [ask.name(0)])
        let left = try await asked()
        XCTAssertEqual(left, [["Куда?"]])
        let said = await running.daemon.sessionConversations.conversation(vendor: .codex, ids: [Self.thread])
        XCTAssertEqual(said?.entries.suffix(2).map(\.kind), [.question, .prompt])

        try await hear("Interrupt")
        let cut = try await asked()
        XCTAssertEqual(cut, [])
        await running.runtime.shutdown()
    }

    /// The banner's words and the episode «Видел» names come from one
    /// reading: a second question read in a cycle is said only with the
    /// moment the tracker knows of it, so «Видел» on the words shown sees
    /// the question they say (the review of task 403, round 1, finding 4).
    func testTheBannersWordsAreTheQuestionTheEpisodeKnows() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.codex]]
        )
        fixture.sessionMetadataByPID = [
            Self.codex.identity.pid: AgentSessionMetadata(name: "codex-a", reportedState: nil, sessionID: Self.thread),
        ]
        defer { fixture.remove() }
        let running = try await fixture.start()
        func row() async throws -> AgentSession {
            let current = await running.daemon.shared.snapshot()
            return try XCTUnwrap(current?.agents.first { $0.pid == Self.codex.identity.pid })
        }
        func cycle() async {
            fixture.clock.advance(by: 5)
            await running.daemon.runSamplingCycle()
        }
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .codex, event: "PreToolUse", sessionID: Self.thread, cwdBasename: "project",
            timestamp: fixture.clock.now()
        )), context: .unknown)
        await running.daemon.runSamplingCycle()
        let first = fixture.clock.now().addingTimeInterval(1)
        fixture.ownerCommands.wrote(.message, "Первый?", at: first, vendor: .codex, sessionID: Self.thread, asks: true)
        await cycle()
        await cycle()
        let asked = try await row()
        XCTAssertEqual(asked.askedMidTurnText, "Первый?")

        let second = fixture.clock.now().addingTimeInterval(1)
        fixture.ownerCommands.wrote(.message, "Второй?", at: second, vendor: .codex, sessionID: Self.thread, asks: true)
        await cycle()
        let shown = try await row()
        XCTAssertEqual(shown.askedMidTurnSince, first)
        XCTAssertEqual(shown.askedMidTurnText, "Первый?", "the second is not known to the episode yet")
        await cycle()
        let both = try await row()
        XCTAssertEqual(both.askedMidTurnText, "Второй?")
        XCTAssertEqual(both.attention, SessionAttention.unseen.rawValue)

        _ = try await running.daemon.handle(.acknowledgeSession(both.id, since: first))
        await cycle()
        let seen = try await row()
        XCTAssertEqual(seen.attention, SessionAttention.seen.rawValue, "he saw the words of the second")
        await running.runtime.shutdown()
    }
}
