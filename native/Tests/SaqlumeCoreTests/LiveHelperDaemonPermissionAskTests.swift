import Foundation
@testable import SaqlumeCore
import XCTest

/// A question of permission, through the helper: it lives on the row while
/// the row waits on it and nowhere else — not in the session's
/// Conversation, which is kept on disk and takes nothing back, nor in its
/// summary. The owner's task 195.
final class LiveHelperDaemonPermissionAskTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let session = "0b6c1f0e-3a7d-4c2e-9f10-1a2b3c4d5e71"

    func testAQuestionOfPermissionIsWrittenNowhere() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()

        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "PermissionRequest", sessionID: Self.session, cwdBasename: "project",
            timestamp: Self.now, askedTool: "Bash", askedWhat: "git push origin main"
        )), context: .unknown)

        XCTAssertEqual(running.daemon.sessionConversations.entries(key: "claude:\(Self.session)"), [])
        XCTAssertNil(running.daemon.sessionSummaries.summary(vendor: .claude, ids: [Self.session]))
        await running.runtime.shutdown()
    }
}
