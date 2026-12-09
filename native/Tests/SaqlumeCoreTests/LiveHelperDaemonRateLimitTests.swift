import Foundation
import XCTest
@testable import SaqlumeCore

/// What the helper does with the limits a Claude Code status line sends it
/// (`rate_limits`): keeps them by the login of the session, writes and
/// publishes only a change, and has them again after a restart. See
/// `docs/records/2026-12-03-status-bar-limits-design.md`, «Helper».
final class LiveHelperDaemonRateLimitTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let session = "8f6c2d1e-5b4a-4c3d-9e8f-7a6b5c4d3e2f"
    private static let monitoring = Settings(sleepMode: .off, monitoringEnabled: true)

    /// The session's row says `c2`, so the numbers are `c2`'s. The status
    /// line names the session in upper case here: ids are compared without
    /// case.
    func testTheLimitsGoToTheLoginOfTheSessionsRow() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring)
        defer { fixture.remove() }
        let running = try await fixture.start()
        await Self.show([Self.row(conversation: Self.session, login: "c2")], in: running.daemon)
        let before = await Self.generation(running.daemon)

        _ = try await running.daemon.handle(Self.report(Self.session.uppercased(), fiveHour: 32.5, sevenDay: 57))

        let expected = LoginRateLimits(
            accountSlot: "c2", windows: Self.windows(fiveHour: 32.5, sevenDay: 57), receivedAt: Self.now)
        let book = await running.daemon.rateLimitBook
        XCTAssertEqual(book.entries, [expected])
        let stored = try await running.daemon.requireStore().persistence.rateLimits()
        XCTAssertEqual(stored, [expected])
        let published = await Self.generation(running.daemon)
        XCTAssertEqual(published, before + 1, "a change is published out of cycle")
        await running.runtime.shutdown()
    }

    /// The login the status line's own process names is the numbers' login,
    /// whatever the row says: a job moved from `c1` to `c2` has its next
    /// status line run under `c2` before the cycle reads the job's saved
    /// login again, and its row still says `c1`. Task 246, 2026-12-09: `c2`'s
    /// week at 52% took the place of `c1`'s at 100%. A process naming no
    /// login is the shared one's, the row's `c1` notwithstanding.
    func testTheLimitsGoToTheLoginTheReportNamesOverTheRows() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring)
        defer { fixture.remove() }
        let running = try await fixture.start()
        let other = "0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"
        await Self.show(
            [
                Self.row(conversation: Self.session, login: "c1"),
                Self.row(id: "row-2", conversation: other, login: "c1"),
            ],
            in: running.daemon
        )

        _ = try await running.daemon.handle(Self.report(
            Self.session, fiveHour: 36, sevenDay: 52, login: ClaudeLogin(storage: "/private/home/.claude-auth-2")))
        _ = try await running.daemon.handle(Self.report(other, fiveHour: nil, sevenDay: 7, login: .unnamed))

        let book = await running.daemon.rateLimitBook
        XCTAssertEqual(book.entries, [
            LoginRateLimits(accountSlot: nil, windows: Self.windows(fiveHour: nil, sevenDay: 7), receivedAt: Self.now),
            LoginRateLimits(accountSlot: "c2", windows: Self.windows(fiveHour: 36, sevenDay: 52), receivedAt: Self.now),
        ])
        let stored = try await running.daemon.requireStore().persistence.rateLimits()
        XCTAssertEqual(stored, book.entries)
        await running.runtime.shutdown()
    }

    /// A status line with `refreshInterval: 1` says the same numbers every
    /// second: nothing moves, in memory or in the database, both keeping the
    /// moment the numbers last changed, and no snapshot goes out. New numbers
    /// are written and published; a window the report leaves out is kept.
    func testTheSameNumbersAgainWriteNothingAndPublishNothing() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring)
        defer { fixture.remove() }
        let running = try await fixture.start()
        await Self.show([Self.row(conversation: Self.session, login: "c2")], in: running.daemon)
        _ = try await running.daemon.handle(Self.report(Self.session, fiveHour: 32.5, sevenDay: 57))
        let afterFirst = await Self.generation(running.daemon)

        let second = Self.now.addingTimeInterval(1)
        _ = try await running.daemon.handle(
            Self.report(Self.session, fiveHour: 32.5, sevenDay: 57, at: second))

        let heard = await running.daemon.rateLimitBook.entries.map(\.receivedAt)
        XCTAssertEqual(heard, [Self.now], "memory keeps the moment of the change")
        let stored = try await running.daemon.requireStore().persistence.rateLimits()
        XCTAssertEqual(stored.map(\.receivedAt), [Self.now], "the database is not written")
        let published = await Self.generation(running.daemon)
        XCTAssertEqual(published, afterFirst, "nothing is published")

        let third = Self.now.addingTimeInterval(2)
        _ = try await running.daemon.handle(
            Self.report(Self.session, fiveHour: 33, sevenDay: nil, at: third))

        let changed = LoginRateLimits(
            accountSlot: "c2", windows: Self.windows(fiveHour: 33, sevenDay: 57), receivedAt: third)
        let written = try await running.daemon.requireStore().persistence.rateLimits()
        XCTAssertEqual(written, [changed])
        let republished = await Self.generation(running.daemon)
        XCTAssertEqual(republished, afterFirst + 1)
        await running.runtime.shutdown()
    }

    /// Two sessions of one login, one working and one idle since its last
    /// answer, each saying the numbers of its own last answer every second.
    /// The idle one's lower number and the fresh one's empty report before
    /// its first answer change nothing: one write, one publish.
    func testTwoSessionsOfOneLoginTakingTurnsWriteOnce() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring)
        defer { fixture.remove() }
        let running = try await fixture.start()
        let idle = "0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"
        let fresh = "5e6f7a8b-9c0d-4e1f-8a2b-3c4d5e6f7a8b"
        await Self.show(
            [
                Self.row(conversation: Self.session, login: "c2"),
                Self.row(id: "row-2", conversation: idle, login: "c2"),
                Self.row(id: "row-3", conversation: fresh, login: "c2"),
            ],
            in: running.daemon
        )
        let before = await Self.generation(running.daemon)

        for second in 0..<6 {
            let moment = Self.now.addingTimeInterval(Double(second))
            let (sessionID, fiveHour, sevenDay): (String, Double?, Double?) = switch second % 3 {
            case 0: (Self.session, 40, 60)
            case 1: (idle, 30, nil)
            default: (fresh, nil, nil)
            }
            _ = try await running.daemon.handle(
                Self.report(sessionID, fiveHour: fiveHour, sevenDay: sevenDay, at: moment))
        }

        let first = LoginRateLimits(
            accountSlot: "c2", windows: Self.windows(fiveHour: 40, sevenDay: 60), receivedAt: Self.now)
        let book = await running.daemon.rateLimitBook
        XCTAssertEqual(book.entries, [first], "the moment of the first report, the only change")
        let stored = try await running.daemon.requireStore().persistence.rateLimits()
        XCTAssertEqual(stored, [first], "written once, by the first report")
        let published = await Self.generation(running.daemon)
        XCTAssertEqual(published, before + 1)
        await running.runtime.shutdown()
    }

    /// A session neither the snapshot nor the registry knows yet: the numbers
    /// are not anybody's, and the next answer of the model sends them again.
    func testASessionTheHelperDoesNotKnowChangesNothing() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring)
        defer { fixture.remove() }
        let running = try await fixture.start()
        await Self.show([Self.row(conversation: Self.session, login: "c2")], in: running.daemon)
        let before = await Self.generation(running.daemon)

        _ = try await running.daemon.handle(
            Self.report("0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d", fiveHour: 10, sevenDay: 20))

        let book = await running.daemon.rateLimitBook
        XCTAssertEqual(book, RateLimitBook())
        let stored = try await running.daemon.requireStore().persistence.rateLimits()
        XCTAssertEqual(stored, [])
        let published = await Self.generation(running.daemon)
        XCTAssertEqual(published, before)
        await running.runtime.shutdown()
    }

    /// The status line runs before the cycle has published the session's row:
    /// the report is skipped, though the registry tracks the session — its
    /// process's login, `c3` here, lacks the saved login a background job's
    /// row lays over it, and a merge keeps a wrong login's larger number up
    /// to a week. The next answer of the model sends the numbers again.
    func testASessionWithoutARowIsSkippedThoughTheRegistryTracksIt() async throws {
        let fixture = try DaemonFixture(
            settings: Self.monitoring,
            processes: [[Self.claudeProcess(pid: 5_252)]],
            sessionMetadata: AgentSessionMetadata(
                name: "limits", reportedState: .waitingInput, sessionIDs: [Self.session])
        )
        defer { fixture.remove() }
        fixture.argumentReader = LoginReader(logins: [5_252: ClaudeLogin(storage: "/private/home/.claude-auth-3")])
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let rows = await running.daemon.shared.snapshot()?.agents
        XCTAssertEqual(rows?.map(\.conversationId), [Self.session])
        XCTAssertEqual(rows?.map(\.accountSlot), ["c3"])
        await Self.show([], in: running.daemon)

        let registry = await running.daemon.sessionRegistry
        XCTAssertEqual(registry.sessionsAndShape().sessions.map(\.accountSlot), ["c3"], "the registry knows it")

        _ = try await running.daemon.handle(Self.report(Self.session, fiveHour: 5, sevenDay: 6))
        // A login the report names does not stand in for the row: the row
        // is what says the helper knows the session at all.
        _ = try await running.daemon.handle(
            Self.report(
                Self.session, fiveHour: 7, sevenDay: 8,
                login: ClaudeLogin(storage: "/private/home/.claude-auth-3")))

        let entries = await running.daemon.rateLimitBook.entries
        XCTAssertEqual(entries, [])
        await running.runtime.shutdown()
    }

    /// The helper restarts with every rebuild: the book it starts with is the
    /// one it kept, the shared login with it.
    func testTheBookOutlivesARestartOfTheHelper() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring)
        defer { fixture.remove() }
        let other = "0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"
        let before = try await fixture.start()
        await Self.show(
            [Self.row(conversation: Self.session, login: "c2"), Self.row(id: "row-2", conversation: other, login: nil)],
            in: before.daemon
        )
        _ = try await before.daemon.handle(Self.report(Self.session, fiveHour: 32.5, sevenDay: 57))
        _ = try await before.daemon.handle(Self.report(other, fiveHour: nil, sevenDay: 12.25))
        let kept = await before.daemon.rateLimitBook
        await before.runtime.shutdown()

        let after = try await fixture.start()

        let restored = await after.daemon.rateLimitBook
        XCTAssertEqual(restored, kept)
        XCTAssertEqual(restored.entries.map(\.accountSlot), [nil, "c2"])
        await after.runtime.shutdown()
    }

    // MARK: - Support

    private static func windows(fiveHour: Double?, sevenDay: Double?) -> [RateLimitWindowKind: RateLimitWindow] {
        var windows: [RateLimitWindowKind: RateLimitWindow] = [:]
        if let fiveHour {
            windows[.fiveHour] = RateLimitWindow(
                usedPercentage: fiveHour, resetsAt: now.addingTimeInterval(3 * 3_600))
        }
        if let sevenDay {
            windows[.sevenDay] = RateLimitWindow(
                usedPercentage: sevenDay, resetsAt: now.addingTimeInterval(4 * 86_400))
        }
        return windows
    }

    private static func report(
        _ sessionID: String, fiveHour: Double?, sevenDay: Double?, at moment: Date = now,
        login: ClaudeLogin? = nil
    ) -> HelperRouteRequest {
        .rateLimits(RateLimitReport(
            sessionID: sessionID, windows: windows(fiveHour: fiveHour, sevenDay: sevenDay), timestamp: moment,
            login: login))
    }

    private static func row(id: String = "row-1", conversation: String, login: String?) -> AgentSession {
        AgentSession(
            id: id, vendor: .claude, state: "working", cwdBasename: "saqlume",
            startedAt: now.addingTimeInterval(-600), conversationId: conversation, pid: 4_242,
            accountSlot: login)
    }

    /// Puts `rows` in the last published snapshot, as a cycle would have.
    private static func show(_ rows: [AgentSession], in daemon: LiveHelperDaemon) async {
        await daemon.shared.set(snapshot: Snapshot(
            capturedAt: now,
            host: try! HostSample(
                capturedAt: now, cpuPercent: MachineCPUShare(percent: 1), memoryUsedBytes: 1, memoryTotalBytes: 2),
            agents: rows, incidents: [], settings: monitoring, trackerWorkflowMark: 0))
    }

    /// How many snapshots have been published so far.
    private static func generation(_ daemon: LiveHelperDaemon) async -> UInt64 {
        await daemon.shared.numberedSnapshot()?.generation ?? 0
    }

    /// Claude Code as a terminal runs it: a version file.
    private static func claudeProcess(pid: Int32) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(
                pid: pid, startTime: UInt64(now.addingTimeInterval(-600).timeIntervalSince1970 * 1_000_000),
                uid: getuid()),
            parentPID: 1,
            resolvedExecutablePath: "/private/home/.local/share/claude/versions/2.1.335",
            cwd: "/private/saqlume",
            cpuPercent: MachineCPUShare(percent: 0),
            residentBytes: 1_024,
            basename: "claude"
        )
    }
}

private struct LoginReader: EphemeralArgumentReading {
    let logins: [Int32: ClaudeLogin]

    func arguments(of identity: ProcessIdentity) throws -> EphemeralArguments {
        EphemeralArguments(login: logins[identity.pid] ?? .unnamed)
    }
}
