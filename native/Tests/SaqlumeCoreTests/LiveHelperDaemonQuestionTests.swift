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
}
