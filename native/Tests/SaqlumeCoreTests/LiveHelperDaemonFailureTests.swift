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
}
