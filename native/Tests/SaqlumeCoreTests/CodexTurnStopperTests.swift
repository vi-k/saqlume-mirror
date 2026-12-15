import Foundation
import XCTest
@testable import SaqlumeCore

/// Stopping a codex thread's turn through codex's shared server (task 321).
final class CodexTurnStopperTests: XCTestCase {
    private func stop(
        _ server: CodexServerDouble, thread: String = "root", patience: TimeInterval = 10
    ) async -> CodexTurnStop {
        defer { server.stop() }
        return await CodexTurnStopper(socketURL: URL(fileURLWithPath: server.path), patience: patience)
            .stopTurns(ofThread: thread)
    }

    /// The thread's turn and its subagents' turns, theirs too; another
    /// thread's turn is not touched.
    func testTheTurnAndItsSubagentsTurnsAreInterrupted() async throws {
        let server = try CodexServerDouble([
            "root": .init(turn: "t1"), "child": .init(parent: "root", turn: "t2"),
            "a-grandchild": .init(parent: "child", turn: "t3"), "idle": .init(parent: "root"),
            "other": .init(turn: "t4"), "others-child": .init(parent: "other", turn: "t5"),
        ])
        let outcome = await stop(server)
        XCTAssertEqual(outcome, .stopped)
        XCTAssertEqual(server.interrupted, ["root", "child", "a-grandchild"], "parents first")
        XCTAssertEqual(server.going, ["other", "others-child"])
    }

    /// The tracker writes a holder's id as it came; codex's are lower case.
    func testTheThreadIsFoundWhateverItsCase() async throws {
        let server = try CodexServerDouble(["root": .init(turn: "t1")])
        let outcome = await stop(server, thread: "ROOT")
        XCTAssertEqual(outcome, .stopped)
        XCTAssertEqual(server.interrupted, ["root"])
    }

    /// The main turn over, a subagent still spends the limit.
    func testASubagentOfAnIdleThreadIsInterrupted() async throws {
        let server = try CodexServerDouble(["root": .init(), "child": .init(parent: "root", turn: "t2")])
        let outcome = await stop(server)
        XCTAssertEqual(outcome, .stopped)
        XCTAssertEqual(server.interrupted, ["child"])
    }

    func testASubagentBornMeanwhileIsInterruptedToo() async throws {
        let server = try CodexServerDouble(["root": .init(turn: "t1")]) { id, threads in
            if id == "root" { threads["late"] = .init(parent: "root", turn: "t2") }
        }
        let outcome = await stop(server)
        XCTAssertEqual(outcome, .stopped)
        XCTAssertEqual(server.interrupted, ["root", "late"])
    }

    func testAThreadWithNoTurnIsStopped() async throws {
        let server = try CodexServerDouble(["root": .init(), "other": .init(turn: "t4")])
        let outcome = await stop(server)
        XCTAssertEqual(outcome, .stopped)
        XCTAssertTrue(server.interrupted.isEmpty)
    }

    func testAThreadTheServerDoesNotHaveIsAbsent() async throws {
        let server = try CodexServerDouble(["other": .init(turn: "t4")])
        let outcome = await stop(server)
        XCTAssertEqual(outcome, .absent)
        XCTAssertEqual(server.going, ["other"])
    }

    /// A turn that begins again each time is not said to be stopped.
    func testATurnThatGoesOnIsAFailure() async throws {
        let server = try CodexServerDouble(["root": .init(turn: "t1")]) { id, threads in
            threads[id]?.turn = "again"
        }
        let outcome = await stop(server)
        XCTAssertEqual(outcome, .failed("a turn goes on after 5 interrupts"))
    }

    /// Notifications, the server's own requests, pings and fragments between
    /// an answer and its question.
    func testAnAnswerIsFoundAmongTheServersOtherWords() async throws {
        let server = try CodexServerDouble(["root": .init(turn: "t1")], manner: .talkative)
        let outcome = await stop(server)
        XCTAssertEqual(outcome, .stopped)
        XCTAssertEqual(server.interrupted, ["root"])
        XCTAssertTrue(server.pong)
    }

    func testASilentServerIsGivenUpInTime() async throws {
        let began = Date()
        let outcome = await stop(try CodexServerDouble([:], manner: .silent), patience: 0.3)
        XCTAssertEqual(outcome, .failed(CodexServerFailure.overdue.words))
        XCTAssertLessThan(Date().timeIntervalSince(began), 5)
    }

    func testAServerThatHangsUpIsAFailure() async throws {
        let outcome = await stop(try CodexServerDouble(["root": .init(turn: "t1")], manner: .hangsUp(on: "turn/interrupt")))
        XCTAssertEqual(outcome, .failed(CodexServerFailure.closed.words))
    }

    /// codex calls the protocol experimental: an answer of another shape is
    /// never read as a turn stopped.
    func testAChangedProtocolIsAFailure() async throws {
        for method in ["thread/loaded/list", "thread/read", "thread/turns/list"] {
            let outcome = await stop(try CodexServerDouble(["root": .init(turn: "t1")], manner: .changed(method)))
            XCTAssertEqual(outcome, .failed(CodexServerFailure.unread(method).words), method)
        }
    }

    /// A thread the server will not tell of may be one that goes on: what is
    /// left of the family is interrupted, and nothing is said to be stopped
    /// or not there.
    func testAThreadItCannotReadIsNotSaidToBeStopped() async throws {
        let unreadable: [(CodexServerDouble.Thread, String)] = [
            (.init(parent: "root", turn: "t2", refusal: "internal error"), "thread/read: internal error"),
            (.init(parent: "root", turn: "t2", status: "running"), CodexServerFailure.unread("thread/read").words),
            (.init(parent: "root", turn: "t2", namesParent: false), CodexServerFailure.unread("thread/read").words),
        ]
        for (child, words) in unreadable {
            let server = try CodexServerDouble(["child": child, "root": .init(turn: "t1")])
            let outcome = await stop(server)
            XCTAssertEqual(outcome, .failed(words), "\(child)")
            XCTAssertEqual(server.interrupted, ["root"], "\(child)")
        }
        let whole = try CodexServerDouble(["root": .init(turn: "t1", refusal: "unknown variant")])
        let outcome = await stop(whole)
        XCTAssertEqual(outcome, .failed("thread/read: unknown variant"), "not absent")
    }

    /// One the server let go between the list and the reading runs nothing.
    func testAThreadLetGoMeanwhileIsPassedOver() async throws {
        let server = try CodexServerDouble([
            "gone": .init(refusal: "thread not loaded: gone"), "root": .init(turn: "t1"),
        ])
        let outcome = await stop(server)
        XCTAssertEqual(outcome, .stopped)
    }

    func testNoServerIsAFailure() async {
        let nowhere = URL(fileURLWithPath: NSTemporaryDirectory() + "no-such.sock")
        let outcome = await CodexTurnStopper(socketURL: nowhere, patience: 1).stopTurns(ofThread: "root")
        XCTAssertEqual(outcome, .failed(CodexServerFailure.noServer.words))
    }
}
