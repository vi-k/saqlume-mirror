import Foundation
import XCTest

@testable import SaqlumeCore

/// What the events of a session's hook and its row say of its turns (task
/// 453).
final class SessionTurnsTests: XCTestCase {
    private static let begun = Date(timeIntervalSince1970: 1_796_360_400)

    private func event(
        _ name: String, _ prompt: String? = nil, at second: TimeInterval = 0, vendor: AgentVendor = .claude,
        subagent: String? = nil, notice: Bool? = nil, cwd: String? = nil
    ) -> HookEvent {
        HookEvent(
            vendor: vendor, event: name, sessionID: "one", cwdBasename: "app",
            timestamp: Self.begun.addingTimeInterval(second), subagentID: subagent, prompt: prompt,
            startedByNotice: notice, cwd: cwd)
    }

    /// Whose words a prompt is.
    func testTheOwnersWordsAreAMessage() {
        let cases: [(HookEvent, Bool, SessionTurns.Word?)] = [
            (event("UserPromptSubmit", "Move it left"), false, .message("Move it left")),
            (event("UserPromptSubmit", "Move it left", vendor: .codex), false, .message("Move it left")),
            (event("UserPromptSubmit", "/end now"), false, .message("/end now")),
            (event("UserPromptSubmit", "/Users/me/a is odd"), false, .message("/Users/me/a is odd")),
            (event("PostToolUse", "Tea"), false, .message("Tea")),
            (event("UserPromptSubmit", "/compact keep the plan"), false, .begin),
            (event("UserPromptSubmit", "/model"), false, .begin),
            (event("UserPromptSubmit", "!ls"), false, .begin),
            (event("UserPromptSubmit", "Check the build"), true, .begin),
            (event("UserPromptSubmit", "Saqlume: the owner accepted the stage"), false, .begin),
            (event("UserPromptSubmit", notice: true), false, .begin),
            (event("UserPromptSubmit", "Look around", subagent: "a"), false, nil),
            (event("UserPromptSubmit", "Move it left", vendor: .agy), false, nil),
            (event("SessionStart"), false, nil),
            (event("Notification"), false, nil),
        ]
        for (event, isScheduled, word) in cases {
            var turns = SessionTurns()
            XCTAssertEqual(turns.take(event, isScheduled: isScheduled), word, "\(event.event) \(event.prompt ?? "")")
            XCTAssertEqual(turns.isOpen, word != nil, "\(event.event) \(event.prompt ?? "")")
        }
    }

    func testATurnEndsOnceByAnyOfItsEnds() {
        for end in ["Stop", "StopFailure", "Interrupt", "SessionEnd"] {
            var turns = SessionTurns()
            XCTAssertNil(turns.take(event(end)), "nothing to end")
            _ = turns.take(event("UserPromptSubmit", "Go"))
            XCTAssertNil(turns.take(event("PreToolUse", at: 1)))
            XCTAssertNil(turns.take(event(end, at: 2, subagent: "a")), "a subagent's")
            XCTAssertEqual(turns.take(event(end, at: 3)), .end)
            XCTAssertNil(turns.take(event(end, at: 4)))
            XCTAssertNil(turns.take(event("PostToolUse", at: 2)), "of before the end")
            XCTAssertEqual(turns.take(event("PreToolUse", at: 5)), .begin, "it works again")
        }
    }

    /// The bridge sends the guard's word and the stop at once, and either
    /// may come first.
    func testATurnTheGuardSentBackGoesOn() {
        var turns = SessionTurns()
        _ = turns.take(event("UserPromptSubmit", "Go"))
        XCTAssertEqual(turns.take(event("Stop", at: 10)), .end)
        XCTAssertEqual(turns.take(event("StopSentBack", at: 10.2)), .sentBack)
        XCTAssertTrue(turns.isOpen)
        XCTAssertEqual(turns.take(event("Stop", at: 20)), .end)

        _ = turns.take(event("UserPromptSubmit", "Go on", at: 30))
        XCTAssertNil(turns.take(event("StopSentBack", at: 40)))
        XCTAssertNil(turns.take(event("Stop", at: 40.2)), "the stop it answered")
        XCTAssertTrue(turns.isOpen)
        XCTAssertEqual(turns.take(event("Stop", at: 50)), .end, "a stop of its own")
    }

    func testAStepIntoAnotherCopyIsALook() {
        var turns = SessionTurns()
        _ = turns.take(event("UserPromptSubmit", "Go", cwd: "/app"))
        XCTAssertEqual(turns.take(event("PostToolUse", at: 1, cwd: "/app/w")), .look)
        XCTAssertNil(turns.take(event("PostToolUse", at: 2)))
    }

    func testTheRowSaysWhatNoEventDoes() {
        var turns = SessionTurns()
        XCTAssertNil(turns.take(state: .runningSubagents), "it has not begun")
        _ = turns.take(event("UserPromptSubmit", "Go"))
        for state: AgentSessionState in [.working, .waitingPermission, .idleInferred, .possiblyStuck, .runningSubagents] {
            XCTAssertNil(turns.take(state: state), state.rawValue)
        }
        XCTAssertNil(turns.take(state: .waitingInput, isAsking: true), "its picker is open")
        // Its subagents and its shell work on.
        for state: AgentSessionState in [.runningSubagents, .backgroundJob] {
            XCTAssertEqual(turns.take(event("Stop", at: 5)), .end)
            XCTAssertEqual(turns.take(state: state), .sentBack)
            XCTAssertNil(turns.take(state: state))
            XCTAssertEqual(turns.take(state: .waitingInput), .end)
            XCTAssertNil(turns.take(state: .waitingInput))
            _ = turns.take(event("UserPromptSubmit", "Go on", at: 4))
        }
        // Its process is gone.
        XCTAssertEqual(turns.take(state: nil), .end)
        XCTAssertNil(turns.take(state: nil))
    }
}
