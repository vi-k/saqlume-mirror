import Foundation
import XCTest

@testable import SaqlumeCore

/// A daemon with two sessions of one project, the second in a worktree of it, a
/// terminal and the window: what the queues' routes are asked by (tasks 543,
/// 544).
class QueueDaemonCase: XCTestCase {
    static let now = Date(timeIntervalSince1970: 2_000_000_000)
    static let first = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"
    static let second = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a66"

    var project = ""
    var fixture: DaemonFixture!
    var running: RunningDaemon!
    var nextConnection: UInt64 = 5_000

    override func setUp() async throws {
        project = testTemporaryRoot + "/sq-" + UUID().uuidString.prefix(8).lowercased() + "/app"
        // The second session stands in a worktree of the same project.
        let copy = project + "/.claude/worktrees/w"
        let own = project + "/.git/worktrees/w"
        for folder in [own, copy] {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        }
        try "../..\n".write(toFile: own + "/commondir", atomically: true, encoding: .utf8)
        try "gitdir: \(own)\n".write(toFile: copy + "/.git", atomically: true, encoding: .utf8)

        fixture = try DaemonFixture(
            clock: FixtureClock(Self.now), settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [machine()], signalsRetireProcesses: false)
        fixture.sessionMetadataByPID = [
            4_141: AgentSessionMetadata(name: "lead", reportedState: nil, sessionID: Self.first),
            4_343: AgentSessionMetadata(name: "second", reportedState: nil, sessionID: Self.second),
        ]
        running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        fixture.clock.advance(by: LoadBook.grace + 1)
    }

    override func tearDown() async throws {
        await running?.runtime.shutdown()
        fixture?.remove()
        try? FileManager.default.removeItem(atPath: (project as NSString).deletingLastPathComponent)
    }

    // MARK: - Parts

    /// Everybody there is at the start.
    func machine() -> [ProcessSnapshot] {
        let claude = "/private/home/.local/share/claude/versions/2.1.300"
        let copy = project + "/.claude/worktrees/w"
        return [
            Self.process(4_141, 1, claude, project), Self.process(4_142, 4_141, "/bin/python3", project),
            Self.process(4_343, 1, claude, copy), Self.process(4_344, 4_343, "/bin/python3", copy),
            Self.process(700, 1, "/bin/zsh", project), Self.process(7_171, 1, DaemonFixture.windowPath, "/"),
        ]
    }

    var key: String { QueueProject.root(of: project) }
    var store: QueueStore { QueueStore(data: fixture.root) }

    func hear(_ words: String) async throws {
        fixture.clock.advance(by: 5)
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "UserPromptSubmit", sessionID: Self.first, cwdBasename: "app",
            timestamp: fixture.clock.now(), prompt: words)), context: .unknown)
        fixture.clock.advance(by: 5)
    }

    @discardableResult
    func set(
        _ name: String, places: Int? = 1, purpose: String = "Merges, one at a time", quote: String? = nil,
        by pid: Int32 = 4_142
    ) async throws -> HelperRouteResponse {
        try await running.daemon.handle(
            .setQueue(QueueChangeRequest(name: name, places: places, purpose: purpose, quote: quote)),
            context: caller(pid))
    }

    @discardableResult
    func remove(_ name: String, quote: String) async throws -> HelperRouteResponse {
        try await running.daemon.handle(
            .setQueue(QueueChangeRequest(name: name, remove: true, quote: quote)), context: caller(4_142))
    }

    func describe(_ pid: Int32) async throws -> HelperRouteResponse {
        try await running.daemon.handle(.describeQueues, context: caller(pid))
    }

    func take(_ context: RequestContext) async throws -> HelperRouteResponse {
        try await running.daemon.handle(
            .takeQueuePlace(QueuePlaceRequest(
                project: key, queue: "landing", label: "land", command: ["true"], cwd: project)),
            context: context)
    }

    func refused(
        _ code: String, line: UInt = #line, _ body: () async throws -> HelperRouteResponse
    ) async throws {
        do {
            let answer = try await body()
            XCTFail("not refused: \(answer.payload)", line: line)
        } catch let refusal as any HelperRouteFailure {
            XCTAssertEqual(refusal.routeFailureCode, code, line: line)
        }
    }

    func caller(_ pid: Int32) -> RequestContext { RequestContext(callerIdentity: Self.identity(pid)) }

    func connected(_ pid: Int32) -> RequestContext {
        nextConnection += 1
        running.daemon.connectionOpened(nextConnection)
        return RequestContext(callerIdentity: Self.identity(pid), connection: nextConnection)
    }

    static func identity(_ pid: Int32) -> ProcessIdentity {
        ProcessIdentity(
            pid: pid, startTime: UInt64(now.addingTimeInterval(-600).timeIntervalSince1970 * 1_000_000), uid: getuid())
    }

    static func process(_ pid: Int32, _ parent: Int32, _ path: String, _ cwd: String) -> ProcessSnapshot {
        let name = path.contains("/claude/") ? "claude" : (path as NSString).lastPathComponent
        return ProcessSnapshot(
            identity: identity(pid), parentPID: parent, resolvedExecutablePath: path, cwd: cwd,
            cpuPercent: MachineCPUShare(percent: 0), residentBytes: 1_024, basename: name)
    }

    /// Makes the first session, or both, the owner's.
    func own(_ name: String) async throws {
        let rows = await running.daemon.shared.snapshot()?.agents ?? []
        let row = try XCTUnwrap(rows.first { $0.name == name }, "\(rows.map(\.name))")
        _ = try await running.daemon.handle(.setSessionOwn(.session(row.id), own: true), context: .inProcess)
    }

    func said() async {
        for saying in await running.daemon.answerSaying.values { await saying.value }
    }

    /// The session's next call takes the note.
    func note(_ session: String = QueueDaemonCase.first) async -> String? {
        await running.daemon.settingNoticeBox?.take(vendor: .claude, sessionID: session)
    }
}
