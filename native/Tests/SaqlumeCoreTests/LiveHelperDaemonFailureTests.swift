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

/// A turn an API error ended, through the helper: the error goes into the
/// session's History as Claude Code wrote it, as a failure and not the
/// turn's answer. «мне было бы интересно увидеть саму ошибку в Беседе» (the
/// owner's task 130, 2026-12-06).
final class LiveHelperDaemonFailureTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let session = "0b6c1f0e-3a7d-4c2e-9f10-1a2b3c4d5e70"

    func testTheErrorThatEndedATurnGoesIntoHistoryAsAFailure() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()

        func hook(_ event: HookEvent) async throws {
            _ = try await running.daemon.handle(.hookEvent(event), context: .unknown)
        }
        try await hook(HookEvent(
            vendor: .claude, event: "Stop", sessionID: Self.session, cwdBasename: "project",
            timestamp: Self.now, answer: "Смотрю код."
        ))
        try await hook(HookEvent(
            vendor: .claude, event: "StopFailure", sessionID: Self.session, cwdBasename: "project",
            timestamp: Self.now.addingTimeInterval(1), failure: "server_error",
            failureText: "API Error: Connection lost mid-response."
        ))
        // A subagent's failure is the subagent's.
        try await hook(HookEvent(
            vendor: .claude, event: "StopFailure", sessionID: Self.session, cwdBasename: "project",
            timestamp: Self.now.addingTimeInterval(2), subagentID: "a1", failure: "rate_limit",
            failureText: "API Error: Rate limit reached."
        ))

        let entries = running.daemon.sessionConversations.entries(key: "claude:\(Self.session)")
        XCTAssertEqual(entries.map(\.kind), [.answer, .failure])
        XCTAssertEqual(entries.map(\.text), ["Смотрю код.", "API Error: Connection lost mid-response."])
        await running.runtime.shutdown()
    }

    /// The error's moment reaches the window to the millisecond, spelled as
    /// the row's `suggestions_at` is: the window weighs the one against the
    /// other, and with its second cut the error stood before the ways the
    /// session gave earlier in that second (the review of task 208, round
    /// 4, finding 3).
    func testTheErrorsMomentGoesToTheWindowToTheMillisecond() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        fixture.clock.advance(by: 0.8)
        let moment = fixture.clock.now()
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "StopFailure", sessionID: Self.session, cwdBasename: "project",
            timestamp: moment, failure: "server_error", failureText: "API Error: Overloaded."
        )), context: .unknown)

        let answer = try await running.daemon.handle(.describeConversation(key: "claude:\(Self.session)"))
        guard case let .array(entries)? = answer.payload["entries"],
              case let .object(failure)? = entries.first,
              case let .string(at)? = failure["at"] else {
            return XCTFail("no error in the conversation")
        }
        XCTAssertEqual(at, ProtocolCodec.wireMoment(moment))
        XCTAssertTrue(at.hasSuffix(".800Z"), at)
        await running.runtime.shutdown()
    }

    /// The error a codex turn ended on goes into History at the next
    /// cycle, as codex wrote it and of the moment it wrote it, the row's
    /// mark grown with it: codex calls no hook on such a turn, and the
    /// window's ways under it come with it (the owner's task 228).
    func testTheErrorACodexTurnEndedOnGoesIntoHistoryAtTheNextCycle() async throws {
        let fixture = try Self.codexFixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let key = "codex:\(Self.thread)"
        let text = "Selected model is at capacity. Please try a different model."
        let moment = Self.now.addingTimeInterval(5.25)

        fixture.codexTurnFailures.failed(text, at: moment, threadID: Self.thread)
        await running.daemon.runSamplingCycle()

        let entries = running.daemon.sessionConversations.entries(key: key)
        XCTAssertEqual(entries, [ConversationEntry(kind: .failure, text: text, at: moment)])
        let current = await running.daemon.shared.snapshot()
        let row = try XCTUnwrap(current?.agents.first { $0.pid == Self.codex.identity.pid })
        XCTAssertEqual(row.conversation, ConversationMark(key: key, length: 1))
        await running.runtime.shutdown()
    }

    /// An error read at the session's next event stands before the prompt
    /// that event brings, as the turn it ended came before: the prompt
    /// typed within the cycle would have taken the error for the past.
    /// A subagent's event reads nothing.
    func testACodexErrorStandsBeforeThePromptAfterIt() async throws {
        let fixture = try Self.codexFixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        func hook(_ name: String, prompt: String? = nil, subagent: String? = nil) async throws {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .codex, event: name, sessionID: Self.thread, cwdBasename: "project",
                timestamp: fixture.clock.now(), subagentID: subagent, prompt: prompt
            )), context: .unknown)
        }
        try await hook("UserPromptSubmit", prompt: "почини")
        fixture.clock.advance(by: 5)
        fixture.codexTurnFailures.failed(
            "You’ve hit your usage limit.", at: fixture.clock.now(), threadID: Self.thread
        )
        fixture.clock.advance(by: 1)
        try await hook("PreToolUse", subagent: "a1")
        XCTAssertEqual(running.daemon.sessionConversations.entries(key: "codex:\(Self.thread)").count, 1)
        try await hook("UserPromptSubmit", prompt: "продолжи")

        let entries = running.daemon.sessionConversations.entries(key: "codex:\(Self.thread)")
        XCTAssertEqual(entries.map(\.kind), [.prompt, .failure, .prompt])
        XCTAssertEqual(entries.map(\.text), ["почини", "You’ve hit your usage limit.", "продолжи"])
        await running.runtime.shutdown()
    }

    /// The turn an error ended ends: the codex row waits for the owner from
    /// the error on, as after `Stop`, and the window's ways under the error
    /// are sent at a click; it had stood working ten minutes (the review of
    /// task 228, round 1). The owner's next prompt is the newer word, and
    /// the row works again.
    func testAfterACodexErrorItsRowWaitsTillTheNextPrompt() async throws {
        let fixture = try Self.codexFixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let started = fixture.clock.now()
        func prompt(_ text: String) async throws {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .codex, event: "UserPromptSubmit", sessionID: Self.thread, cwdBasename: "project",
                timestamp: fixture.clock.now(), prompt: text
            )), context: .unknown)
        }
        func state() async -> String? {
            await running.daemon.shared.snapshot()?.agents.first { $0.pid == Self.codex.identity.pid }?.state
        }
        try await prompt("собери")
        await running.daemon.runSamplingCycle()
        let state0 = await state()
        XCTAssertEqual(state0, "working")

        fixture.codexTurnFailures.failed(
            "Selected model is at capacity.", at: started.addingTimeInterval(3), threadID: Self.thread
        )
        fixture.clock.advance(by: started.addingTimeInterval(10).timeIntervalSince(fixture.clock.now()))
        await running.daemon.runSamplingCycle()
        // The cycle that reads the error offers its end to the tracker, as a
        // hook offers its events: the next cycle takes it.
        fixture.clock.advance(by: 5)
        await running.daemon.runSamplingCycle()
        let state1 = await state()
        XCTAssertEqual(state1, "waitingInput")

        fixture.clock.advance(by: started.addingTimeInterval(20).timeIntervalSince(fixture.clock.now()))
        try await prompt("продолжи")
        await running.daemon.runSamplingCycle()
        let state2 = await state()
        XCTAssertEqual(state2, "working")
        await running.runtime.shutdown()
    }

    /// The prompt after a codex error starts a turn of its own: the summary
    /// does not take the one before the error for the same turn's, and the
    /// row works (the review of task 228, round 1).
    func testThePromptAfterACodexErrorStandsAlone() async throws {
        let fixture = try Self.codexFixture()
        defer { fixture.remove() }
        let running = try await fixture.start()
        func prompt(_ text: String) async throws {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .codex, event: "UserPromptSubmit", sessionID: Self.thread, cwdBasename: "project",
                timestamp: fixture.clock.now(), prompt: text
            )), context: .unknown)
        }
        try await prompt("собери")
        fixture.clock.advance(by: 5)
        fixture.codexTurnFailures.failed(
            "Selected model is at capacity.", at: fixture.clock.now(), threadID: Self.thread
        )
        fixture.clock.advance(by: 1)
        try await prompt("продолжи")

        let summary = running.daemon.sessionSummaries.summary(vendor: .codex, ids: [Self.thread])
        XCTAssertEqual(summary?.ask, "продолжи")
        XCTAssertNil(summary?.askBefore)
        // The error's end and the prompt after it reach the tracker in one
        // cycle: the prompt is the newer word.
        fixture.clock.advance(by: 1)
        await running.daemon.runSamplingCycle()
        let row = await running.daemon.shared.snapshot()?.agents.first { $0.pid == Self.codex.identity.pid }
        XCTAssertEqual(row?.state, "working")
        await running.runtime.shutdown()
    }

    /// The helper started again reads the thread's file anew and finds the
    /// error it showed: the conversation kept it to the whole second, codex
    /// wrote it to the millisecond, and it stands once (the review of task
    /// 228, round 1).
    func testACodexErrorShownBeforeARestartStandsOnce() async throws {
        let fixture = try Self.codexFixture()
        defer { fixture.remove() }
        let key = "codex:\(Self.thread)"
        let text = "Selected model is at capacity. Please try a different model."
        let moment = Self.now.addingTimeInterval(3.462)
        let first = try await fixture.start()
        await first.daemon.runSamplingCycle()
        fixture.codexTurnFailures.failed(text, at: moment, threadID: Self.thread)
        await first.daemon.runSamplingCycle()
        XCTAssertEqual(first.daemon.sessionConversations.entries(key: key).count, 1)
        await first.runtime.shutdown()

        let again = try await fixture.start()
        fixture.codexTurnFailures.failed(text, at: moment, threadID: Self.thread)
        await again.daemon.runSamplingCycle()
        XCTAssertEqual(again.daemon.sessionConversations.entries(key: key).map(\.kind), [.failure])
        await again.runtime.shutdown()
    }

    /// The prompt after Esc is a new turn's, not the cut one's: Claude
    /// Code's `Interrupt` ends the turn as a `Stop` does (the codex review
    /// of task 130, 2026-12-06). A subagent's end is the subagent's.
    func testThePromptAfterAnInterruptStandsAlone() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        func hook(_ name: String, _ second: TimeInterval, prompt: String? = nil, subagent: String? = nil) async throws {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .claude, event: name, sessionID: Self.session, cwdBasename: "project",
                timestamp: Self.now.addingTimeInterval(second), subagentID: subagent, prompt: prompt
            )), context: .unknown)
        }
        func asked() -> String? {
            running.daemon.sessionSummaries.summary(vendor: .claude, ids: [Self.session])?.askBefore
        }
        try await hook("UserPromptSubmit", 0, prompt: "A")
        try await hook("Interrupt", 1)
        try await hook("UserPromptSubmit", 2, prompt: "B")
        XCTAssertNil(asked(), "B stands alone")

        try await hook("StopFailure", 3, subagent: "a1")
        try await hook("UserPromptSubmit", 4, prompt: "C")
        XCTAssertEqual(asked(), "B", "the turn of B went on past its subagent's error")
        await running.runtime.shutdown()
    }

    /// A turn Claude Code cut itself stays in History where it was cut,
    /// the next prompt after it: the book keeps who cut it as its code,
    /// and the window says it in its language (task 344). The owner's own
    /// cut and another session's stop leave no entry, as before.
    func testATurnClaudeCodeCutStaysInHistoryWithItsReason() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        func hook(
            _ name: String, _ second: TimeInterval, prompt: String? = nil, answer: String? = nil,
            source: String? = nil, reason: String? = nil, subagent: String? = nil
        ) async throws {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .claude, event: name, sessionID: Self.session, cwdBasename: "project",
                timestamp: Self.now.addingTimeInterval(second), stopReason: reason, subagentID: subagent,
                prompt: prompt, answer: answer, interruptSource: source
            )), context: .unknown)
        }
        try await hook("UserPromptSubmit", 0, prompt: "почини")
        try await hook("Interrupt", 1, source: "system", reason: "permission_denied")
        try await hook("UserPromptSubmit", 2, prompt: "дальше")
        try await hook("Interrupt", 3, source: "system", reason: "other")
        try await hook("UserPromptSubmit", 4, prompt: "ещё")
        try await hook("Interrupt", 5, source: "user", reason: "stop")
        try await hook("UserPromptSubmit", 6, prompt: "и ещё")
        try await hook("Interrupt", 7, source: "session", reason: "stop")
        try await hook("Interrupt", 8)

        let entries = running.daemon.sessionConversations.entries(key: "claude:\(Self.session)")
        XCTAssertEqual(
            entries.map(\.kind.rawValue), ["prompt", "cut", "prompt", "cut", "prompt", "prompt"]
        )
        XCTAssertEqual(
            entries.map(\.text),
            ["почини", "interrupt.permission_denied", "дальше", "interrupt.other", "ещё", "и ещё"]
        )
        await running.runtime.shutdown()
    }

    /// The helper started again keeps the cut it wrote, once: the book is
    /// on disk, and nothing reads the cut again (task 344).
    func testATurnClaudeCodeCutStandsOnceAfterARestart() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[]]
        )
        defer { fixture.remove() }
        let key = "claude:\(Self.session)"
        let first = try await fixture.start()
        _ = try await first.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "Interrupt", sessionID: Self.session, cwdBasename: "project",
            timestamp: Self.now, stopReason: "permission_denied", interruptSource: "system"
        )), context: .unknown)
        XCTAssertEqual(first.daemon.sessionConversations.entries(key: key).map(\.kind.rawValue), ["cut"])
        await first.runtime.shutdown()

        let again = try await fixture.start()
        _ = try await again.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "UserPromptSubmit", sessionID: Self.session, cwdBasename: "project",
            timestamp: Self.now.addingTimeInterval(5), prompt: "дальше"
        )), context: .unknown)
        XCTAssertEqual(again.daemon.sessionConversations.entries(key: key).map(\.kind.rawValue), ["cut", "prompt"])
        await again.runtime.shutdown()
    }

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

    /// A helper whose cycle sees one codex session, of [thread].
    private static func codexFixture() throws -> DaemonFixture {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[codex]]
        )
        fixture.sessionMetadataByPID = [
            codex.identity.pid: AgentSessionMetadata(name: "codex-a", reportedState: nil, sessionID: thread),
        ]
        return fixture
    }
}
