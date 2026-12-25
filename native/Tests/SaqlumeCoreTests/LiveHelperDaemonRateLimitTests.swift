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
    /// are written and published.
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
            Self.report(Self.session, fiveHour: 33, sevenDay: 57, at: third))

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

    /// codex has no status line: the cycle reads the files of its rows'
    /// threads (task 79), and the snapshot it publishes says the latest
    /// event's limits as `codex_rate_limits`, apart from Claude's logins.
    /// The file keeps them over a restart of the helper, with no codex
    /// session running then.
    func testTheCycleReadsCodexLimitsFromItsThreadsFiles() async throws {
        let thread = "019b2c3d-4e5f-7a6b-8c7d-9e0f1a2b3c4d"
        let fixture = try DaemonFixture(
            settings: Self.monitoring,
            processes: [[Self.codexProcess(pid: 6_363)]],
            sessionMetadata: AgentSessionMetadata(name: "codex", reportedState: nil, sessionIDs: [thread])
        )
        defer { fixture.remove() }
        let week = RateLimitWindow(usedPercentage: 34, resetsAt: Self.now.addingTimeInterval(3 * 86_400))
        fixture.codexTokenCounts.say(
            CodexTokenCount(limits: .init(windows: [.sevenDay: week], at: Self.now.addingTimeInterval(-30))),
            thread: thread)
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()

        XCTAssertEqual(fixture.codexTokenCounts.readings.last, [thread])
        let expected = LoginRateLimits(
            accountSlot: nil, windows: [.sevenDay: week], receivedAt: Self.now.addingTimeInterval(-30))
        let snapshot = await running.daemon.shared.snapshot()
        XCTAssertEqual(snapshot?.codexRateLimits, expected)
        XCTAssertEqual(snapshot?.rateLimits, [], "not one of Claude's logins")
        let wire = try ProtocolCodec.encodeDomain(XCTUnwrap(snapshot))
        guard case let .object(codex)? = wire["codex_rate_limits"] else {
            return XCTFail("no codex_rate_limits in \(wire.keys.sorted())")
        }
        XCTAssertEqual(Set(codex.keys), ["seven_day", "checked_at", "received_at"])
        await running.runtime.shutdown()

        // No codex session now: the numbers are the file's.
        fixture.codexTokenCounts.say(CodexTokenCount(), thread: thread)
        let after = try await fixture.start()
        await Self.show([], in: after.daemon)
        await after.daemon.publishIncidentSnapshot()
        let restored = await after.daemon.shared.snapshot()?.codexRateLimits
        XCTAssertEqual(restored, expected)
        await after.runtime.shutdown()
    }

    /// The same reading gives a codex row its context (task 197), as a status
    /// line gives a Claude row its: the row of the thread carries codex's
    /// own share used, its tokens and its window in `context_window`. A file
    /// that says no tokens any more, as one of a thread no longer found,
    /// takes the number off at the next cycle.
    func testTheCycleGivesACodexRowItsThreadsContext() async throws {
        let thread = "019b2c3d-4e5f-7a6b-8c7d-9e0f1a2b3c4d"
        let fixture = try DaemonFixture(
            settings: Self.monitoring,
            processes: [[Self.codexProcess(pid: 6_363)]],
            sessionMetadata: AgentSessionMetadata(name: "codex", reportedState: nil, sessionIDs: [thread])
        )
        defer { fixture.remove() }
        fixture.codexTokenCounts.say(
            CodexTokenCount(usage: .init(
                contextWindow: 258_400,
                last: .init(input: 148_514, cachedInput: 148_352, output: 47, reasoningOutput: 14, total: 148_561),
                at: Self.now.addingTimeInterval(-30))),
            thread: thread)
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()

        let snapshot = await running.daemon.shared.snapshot()
        let row = try XCTUnwrap(snapshot?.agents.first)
        XCTAssertEqual(row.vendor, .codex)
        XCTAssertEqual(
            row.contextWindow,
            ContextWindow(usedPercentage: 55, totalInputTokens: 148_561, contextWindowSize: 258_400))
        let wire = try ProtocolCodec.encodeDomain(row)
        guard case let .object(context)? = wire["context_window"] else {
            return XCTFail("no context_window in \(wire.keys.sorted())")
        }
        XCTAssertEqual(context["used_percentage"], .number(55))

        fixture.codexTokenCounts.say(CodexTokenCount(), thread: thread)
        await running.daemon.runSamplingCycle()
        let after = await running.daemon.shared.snapshot()
        XCTAssertEqual(after?.agents.count, 1)
        XCTAssertNil(after?.agents.first?.contextWindow)
        await running.runtime.shutdown()
    }

    /// After `/new` a window onto codex's shared server shows a thread no
    /// turn has named yet, while its row still holds the binding of the
    /// thread it was on: the line says no context until the new thread's
    /// first turn, and not the old thread's number (the first review of task
    /// 197).
    func testANewThreadShowsNoContextOfTheOldOne() async throws {
        let old = "019b2c3d-4e5f-7a6b-8c7d-9e0f1a2b3c4d"
        let new = "019b2c3d-4e5f-7a6b-8c7d-9e0f1a2b3c4e"
        let window: Int32 = 8_998
        let fixture = try DaemonFixture(
            settings: Self.monitoring,
            processes: [[Self.codexProcess(pid: window, age: 100), Self.codexProcess(pid: 8_999, age: 500)]]
        )
        defer { fixture.remove() }
        let arguments = SharedServerArguments(server: 8_999)
        fixture.argumentClassifier = SubcommandArgumentClassifier(reader: arguments)
        fixture.argumentReader = arguments
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: nil, reportedState: nil, sessionIDs: [], sessionsKeptElsewhere: true),
            pid: window)
        let oldThread = LoadedAgentThread(
            id: old, cwd: "/private/saqlume", loadedAt: Self.now.addingTimeInterval(-97), name: "old")
        fixture.sessionMetadataNow.set(loaded: [oldThread])
        fixture.codexTokenCounts.say(
            CodexTokenCount(usage: .init(
                contextWindow: 258_400,
                last: .init(input: 148_561, cachedInput: 0, output: 0, reasoningOutput: 0, total: 148_561),
                at: Self.now)),
            thread: old)
        let running = try await fixture.start()
        let turn = HookEvent(
            vendor: .codex, event: "UserPromptSubmit", sessionID: old,
            cwdBasename: "saqlume", timestamp: fixture.clock.now())
        _ = try await running.daemon.handle(HelperRouteRequest.decode(
            kind: .hookEvent, payload: ProtocolCodec.encodeDomain(turn)))
        await running.daemon.runSamplingCycle()
        let before = await running.daemon.shared.snapshot()?.agents.first { $0.pid == window }
        XCTAssertEqual(before?.conversationId, old)
        XCTAssertEqual(before?.contextWindow?.usedPercentage, 55)

        // `/new`: the server loads a thread with no folder and no name yet.
        fixture.clock.advance(by: 5)
        fixture.sessionMetadataNow.set(loaded: [
            oldThread,
            LoadedAgentThread(id: new, cwd: nil, loadedAt: Self.now.addingTimeInterval(5), name: nil),
        ])
        await running.daemon.runSamplingCycle()
        let moved = await running.daemon.shared.snapshot()?.agents.first { $0.pid == window }
        await running.runtime.shutdown()
        XCTAssertNotNil(moved)
        XCTAssertNil(moved?.name, "the new thread has no name yet")
        XCTAssertNil(moved?.contextWindow, "the old thread's number")
    }

    /// After `/new` the only window onto the shared server is on the thread
    /// that came in while it was alone: its row names that thread, and
    /// nothing of the one it left — no summary, no Conversation, no file of
    /// it read yet. What the window holds stays under the thread it left
    /// (`previous_thread_id`) until the cycle hands it on. A late `Stop` of
    /// the old thread puts its answer on no row. «после /new в codex и до
    /// первого запроса ряд держит прежнюю беседу» (task 308).
    func testAfterNewTheWindowShowsItsNewThreadAndNothingOfTheOld() async throws {
        let (fixture, running) = try await Self.startOnAThread()
        defer { fixture.remove() }
        let before = await Self.window(running)
        XCTAssertEqual(before?.conversationId, Self.oldThread)
        XCTAssertNotNil(before?.summary)

        await Self.new(fixture, running)
        let moved = await Self.window(running)
        XCTAssertEqual(moved?.conversationId, Self.newThread)
        XCTAssertNil(moved?.summary, "the old thread's summary")
        XCTAssertNil(moved?.conversation, "the old thread's Conversation")
        XCTAssertNil(moved?.conversationStartedAt)
        XCTAssertEqual(moved?.previousThreadId, Self.oldThread)
        XCTAssertFalse(
            fixture.codexTokenCounts.readings.joined().contains { $0.lowercased() == Self.newThread },
            "a thread nothing names yet has no file to read: \(fixture.codexTokenCounts.readings)")

        await running.daemon.noteAgentsAnswer("A late answer", vendor: .codex, sessionID: Self.oldThread)
        let late = await Self.window(running)
        XCTAssertFalse(
            late?.summary?.answers?.contains { $0.text == "A late answer" } ?? false,
            "the old thread's late Stop, before the next cycle: \(String(describing: late?.summary))")
        await running.daemon.runSamplingCycle()
        let next = await Self.window(running)
        XCTAssertNil(next?.summary, "the old thread's late Stop, at the next cycle")

        // The first turn on the new thread, its session started as codex
        // starts it, and the server letting the old one go: the window's own
        // from now on, what it held handed on.
        try await Self.prompt(Self.newThread, fixture, running, event: "SessionStart")
        try await Self.prompt(Self.newThread, fixture, running)
        await running.daemon.runSamplingCycle()
        let turned = await Self.window(running)
        XCTAssertEqual(turned?.conversationId, Self.newThread)
        fixture.sessionMetadataNow.set(loaded: [Self.written(Self.newThread)])
        await running.daemon.runSamplingCycle()
        let alone = await Self.window(running)
        await running.runtime.shutdown()
        XCTAssertEqual(alone?.conversationId, Self.newThread)
        XCTAssertNil(alone?.previousThreadId)
    }

    /// `/rename` after `/new` writes the new thread down while the hooks
    /// are still on the old one: the row shows the new thread and its name,
    /// and nothing of the old one's words, while the window still holds
    /// under the old thread — the server keeps both and nothing has moved.
    /// When the thread began is read once it is written down, not 30
    /// seconds later: nothing asked about it before (task 308).
    func testARenameAfterNewShowsTheNewThreadAndKeepsTheOldHoldings() async throws {
        let (fixture, running) = try await Self.startOnAThread()
        defer { fixture.remove() }
        let created = Self.now.addingTimeInterval(5)
        let table = CodexCreatedAt()
        await running.daemon.setConversationStarts(ConversationStarts(
            folders: { [] }, threads: { table.createdAt(of: $0) }))
        await Self.new(fixture, running)
        let moved = await Self.window(running)
        XCTAssertEqual(moved?.previousThreadId, Self.oldThread)

        fixture.clock.advance(by: 5)
        table.write(Self.newThread, at: created)
        fixture.sessionMetadataNow.set(loaded: [Self.loadedOld, Self.written(Self.newThread)])
        await running.daemon.runSamplingCycle()
        let renamed = await Self.window(running)
        await running.runtime.shutdown()
        XCTAssertEqual(renamed?.name, "fresh")
        XCTAssertEqual(renamed?.conversationId, Self.newThread)
        XCTAssertNil(renamed?.summary, "the old thread's summary")
        XCTAssertEqual(renamed?.previousThreadId, Self.oldThread)
        XCTAssertEqual(renamed?.conversationStartedAt, created)
    }

    /// A thread that came in while a second window was onto the server is
    /// neither's: the row of the first, once on a thread unknown, names
    /// none — not the one it left — and still holds under the one it left
    /// (task 308).
    func testANewThreadBesideASecondWindowIsNamedOnNoRow() async throws {
        let other: Int32 = 8_997
        let (fixture, running) = try await Self.startOnAThread()
        defer { fixture.remove() }
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: nil, reportedState: nil, sessionIDs: [], sessionsKeptElsewhere: true),
            pid: other)
        fixture.processProvider.list(Self.processes + [Self.codexProcess(pid: other, age: 50)])
        await running.daemon.runSamplingCycle()

        // The second window's `/new`, seen while it is there, then it goes.
        await Self.new(fixture, running)
        let beside = await Self.window(running)
        XCTAssertEqual(beside?.conversationId, Self.oldThread, "a minute of the old one, as the name")
        fixture.processProvider.list(Self.processes)
        fixture.clock.advance(by: 5)
        await running.daemon.runSamplingCycle()
        let left = await Self.window(running)
        await running.runtime.shutdown()
        XCTAssertNil(left?.conversationId)
        XCTAssertNil(left?.summary)
        XCTAssertEqual(left?.previousThreadId, Self.oldThread)
    }

    /// A second window that made `/new` and closed between two answers of
    /// the server left its thread to nobody, not to the window left alone
    /// (task 308).
    func testANewThreadOfAWindowGoneBetweenTwoAnswersIsNamedOnNoRow() async throws {
        let other: Int32 = 8_997
        let (fixture, running) = try await Self.startOnAThread()
        defer { fixture.remove() }
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: nil, reportedState: nil, sessionIDs: [], sessionsKeptElsewhere: true),
            pid: other)
        fixture.processProvider.list(Self.processes + [Self.codexProcess(pid: other, age: 50)])
        await running.daemon.runSamplingCycle()

        fixture.processProvider.list(Self.processes)
        await Self.new(fixture, running)
        let left = await Self.window(running)
        await running.runtime.shutdown()
        XCTAssertNil(left?.conversationId)
        XCTAssertEqual(left?.previousThreadId, Self.oldThread)
    }

    /// The thread a window left is not its to let go of once another window
    /// names it: `codex resume` of it in a second window, while the first
    /// one's hooks are still on it (task 308).
    func testAThreadResumedInAnotherWindowIsNotTheFirstOnesToLetGo() async throws {
        let other: Int32 = 8_997
        let (fixture, running) = try await Self.startOnAThread(resumed: [other: Self.oldThread])
        defer { fixture.remove() }
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: nil, reportedState: nil, sessionIDs: [], sessionsKeptElsewhere: true),
            pid: other)
        await Self.new(fixture, running)
        let moved = await Self.window(running)
        XCTAssertEqual(moved?.previousThreadId, Self.oldThread)

        // In a folder of its own: the first window is still the only one in
        // its folder, on its new thread, its hooks still on the old one.
        fixture.processProvider.list(Self.processes + [Self.codexProcess(pid: other, age: 1, cwd: "/private/other")])
        await running.daemon.runSamplingCycle()
        let snapshot = await running.daemon.shared.snapshot()
        await running.runtime.shutdown()
        let resumer = snapshot?.agents.first { $0.pid == other }
        XCTAssertEqual(resumer?.conversationId, Self.oldThread, "the second window is on the old thread")
        let first = snapshot?.agents.first { $0.pid == Self.windowPID }
        XCTAssertEqual(first?.conversationId, Self.newThread)
        XCTAssertNil(first?.previousThreadId)
    }

    private static let oldThread = "019b2c3d-4e5f-7a6b-8c7d-9e0f1a2b3c4d"
    private static let newThread = "019b2c3d-4e5f-7a6b-8c7d-9e0f1a2b3c4e"
    private static let windowPID: Int32 = 8_998
    private static let processes = [codexProcess(pid: windowPID, age: 100), codexProcess(pid: 8_999, age: 500)]
    private static let loadedOld = LoadedAgentThread(
        id: oldThread, cwd: "/private/saqlume", loadedAt: now.addingTimeInterval(-97), name: "old")

    /// [thread] as codex writes it down at its first turn or `/rename`.
    private static func written(_ thread: String) -> LoadedAgentThread {
        LoadedAgentThread(id: thread, cwd: "/private/saqlume", loadedAt: now.addingTimeInterval(5), name: "fresh")
    }

    /// A codex window onto its shared server, on [oldThread] by its first
    /// turn, over by now, and the cycle after it, with a summary of the
    /// thread's: a thread left mid-turn goes on without its window (task 450).
    private static func startOnAThread(
        resumed: [Int32: String] = [:]
    ) async throws -> (DaemonFixture, RunningDaemon) {
        let fixture = try DaemonFixture(settings: Self.monitoring, processes: [processes])
        let arguments = SharedServerArguments(server: 8_999, resumed: resumed)
        fixture.argumentClassifier = SubcommandArgumentClassifier(reader: arguments)
        fixture.argumentReader = arguments
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: nil, reportedState: nil, sessionIDs: [], sessionsKeptElsewhere: true),
            pid: windowPID)
        fixture.sessionMetadataNow.set(loaded: [loadedOld])
        let running = try await fixture.start()
        try await prompt(oldThread, fixture, running)
        await running.daemon.runSamplingCycle()
        await running.daemon.noteAgentsAnswer("The old answer", vendor: .codex, sessionID: oldThread)
        fixture.clock.advance(by: 1)
        try await prompt(oldThread, fixture, running, event: "Stop")
        await running.daemon.runSamplingCycle()
        return (fixture, running)
    }

    /// The owner's message to [thread], from its hook, or another [event].
    private static func prompt(
        _ thread: String, _ fixture: DaemonFixture, _ running: RunningDaemon, event: String = "UserPromptSubmit"
    ) async throws {
        let turn = HookEvent(
            vendor: .codex, event: event, sessionID: thread,
            cwdBasename: "saqlume", timestamp: fixture.clock.now())
        _ = try await running.daemon.handle(HelperRouteRequest.decode(
            kind: .hookEvent, payload: ProtocolCodec.encodeDomain(turn)))
    }

    /// `/new`: the server loads a thread with no folder and no name yet, and
    /// a cycle sees it.
    private static func new(_ fixture: DaemonFixture, _ running: RunningDaemon) async {
        fixture.clock.advance(by: 5)
        fixture.sessionMetadataNow.set(loaded: [
            loadedOld,
            LoadedAgentThread(id: newThread, cwd: nil, loadedAt: now.addingTimeInterval(5), name: nil),
        ])
        await running.daemon.runSamplingCycle()
    }

    /// The row of the window of these cases in the snapshot now.
    private static func window(_ running: RunningDaemon) async -> AgentSession? {
        await running.daemon.shared.snapshot()?.agents.first { $0.pid == windowPID }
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

    /// Anthropic resets a week early and leaves its reset where it was: the
    /// working session's next answer says 0% of the same week, while an idle
    /// one goes on saying its 98% every second. The new answer is the
    /// login's number now, and the idle repeat does not bring the 98% back,
    /// after a restart of the helper either. «сбросились лимиты c2, но в
    /// статус баре так и висит 98%» (the owner, 2026-12-10, task 262).
    func testAnEarlyResetLowersTheNumberAndAnIdleRepeatDoesNotRaiseIt() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring)
        defer { fixture.remove() }
        let idle = "0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"
        let rows = [
            Self.row(conversation: Self.session, login: "c2"),
            Self.row(id: "row-2", conversation: idle, login: "c2"),
        ]
        let before = try await fixture.start()
        await Self.show(rows, in: before.daemon)
        _ = try await before.daemon.handle(Self.report(Self.session, fiveHour: 40, sevenDay: 98))
        _ = try await before.daemon.handle(
            Self.report(idle, fiveHour: 40, sevenDay: 98, at: Self.now.addingTimeInterval(1)))

        let reset = Self.now.addingTimeInterval(2)
        _ = try await before.daemon.handle(Self.report(Self.session, fiveHour: 1, sevenDay: 0, at: reset))
        _ = try await before.daemon.handle(
            Self.report(idle, fiveHour: 40, sevenDay: 98, at: Self.now.addingTimeInterval(3)))

        let lowered = LoginRateLimits(
            accountSlot: "c2", windows: Self.windows(fiveHour: 1, sevenDay: 0), receivedAt: reset)
        let book = await before.daemon.rateLimitBook
        XCTAssertEqual(book.entries, [lowered], "the new answer's 0%, the idle 98% left out")
        let stored = try await before.daemon.requireStore().persistence.rateLimits()
        XCTAssertEqual(stored, [lowered])
        await before.runtime.shutdown()

        let after = try await fixture.start()
        await Self.show(rows, in: after.daemon)
        _ = try await after.daemon.handle(
            Self.report(idle, fiveHour: 40, sevenDay: 98, at: Self.now.addingTimeInterval(10)))

        let restarted = await after.daemon.rateLimitBook
        XCTAssertEqual(restarted.entries, [lowered], "the idle session is known after the restart")
        await after.runtime.shutdown()
    }

    /// The plan changed: the week went to 0% and the five-hour window is no
    /// more. The session's new answer says the week alone, and the bar loses
    /// the five hours. «я сменил тариф, и сейчас у меня нет 5-часового
    /// лимита, а в статус баре он стоит» (the owner, 2026-12-10, task 262).
    /// The helper restarted between: each session's first word after it is
    /// merged by the larger number, and its next answer — its context grown,
    /// its week still at 0% — is the one that is taken.
    func testANewPlanWithoutTheFiveHoursTakesThemAway() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring)
        defer { fixture.remove() }
        let running = try await fixture.start()
        await Self.show([Self.row(conversation: Self.session, login: "c2")], in: running.daemon)
        let persistence = try await running.daemon.requireStore().persistence
        try await persistence.saveRateLimits(LoginRateLimits(
            accountSlot: "c2", windows: Self.windows(fiveHour: 1, sevenDay: 98), receivedAt: Self.now))
        await running.daemon.restoreRateLimits(from: persistence)

        _ = try await running.daemon.handle(
            Self.report(Self.session, fiveHour: nil, sevenDay: 0, context: 40_000, at: Self.now.addingTimeInterval(1)))
        let first = await running.daemon.rateLimitBook.entries
        XCTAssertEqual(
            first.first?.windows, Self.windows(fiveHour: 1, sevenDay: 98),
            "a first word is not known to be new")

        let answer = Self.now.addingTimeInterval(2)
        _ = try await running.daemon.handle(
            Self.report(Self.session, fiveHour: nil, sevenDay: 0, context: 42_000, at: answer))

        let taken = LoginRateLimits(
            accountSlot: "c2", windows: Self.windows(fiveHour: nil, sevenDay: 0), receivedAt: answer)
        let book = await running.daemon.rateLimitBook
        XCTAssertEqual(book.entries, [taken])
        let stored = try await running.daemon.requireStore().persistence.rateLimits()
        XCTAssertEqual(stored, [taken])
        await running.runtime.shutdown()
    }

    /// Claude Code takes the numbers at the start of an answer and the
    /// context at its end. Two sessions at work: A's answer starts and says
    /// 61%, B's starts later and says 63%, then A's ends — its context grown,
    /// its numbers still those of its start. The number stays B's 63%, and
    /// goes on with B's own end. The review's first finding of task 262: the
    /// end of A's answer took the five hours back to 61%.
    func testAnAnswerThatEndsDoesNotRollBackNewerNumbers() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring)
        defer { fixture.remove() }
        let running = try await fixture.start()
        let other = "0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"
        await Self.show(
            [Self.row(conversation: Self.session, login: "c2"), Self.row(id: "row-2", conversation: other, login: "c2")],
            in: running.daemon
        )
        func say(_ session: String, _ fiveHour: Double, context: Int, at second: Double) async throws {
            _ = try await running.daemon.handle(Self.report(
                session, fiveHour: fiveHour, sevenDay: 50, context: context,
                at: Self.now.addingTimeInterval(second)))
        }
        try await say(Self.session, 60, context: 10_000, at: 0)
        try await say(other, 60, context: 10_000, at: 1)
        try await say(Self.session, 61, context: 10_000, at: 5)
        try await say(other, 63, context: 10_000, at: 20)
        try await say(Self.session, 61, context: 30_000, at: 30)

        var fiveHours = await running.daemon.rateLimitBook.entries.first?.windows[.fiveHour]?.usedPercentage
        XCTAssertEqual(fiveHours, 63, "the end of an older answer is not newer numbers")

        try await say(other, 63, context: 20_000, at: 40)
        try await say(Self.session, 64, context: 30_000, at: 50)
        fiveHours = await running.daemon.rateLimitBook.entries.first?.windows[.fiveHour]?.usedPercentage
        XCTAssertEqual(fiveHours, 64, "A's next answer's numbers are taken")
        await running.runtime.shutdown()
    }

    /// A login with a week alone, reset early. B's answer says 0%; A's answer,
    /// begun before the reset, says its 98% after it, and is taken as new
    /// numbers. B goes on at 0% with only its context growing: its words are
    /// held off while A's numbers are newer than `newNumbersHold`, and taken
    /// after it, so the 98% does not stand for hours. The second review
    /// round of task 262.
    func testLateOldNumbersHoldNoLongerThanTheHold() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring)
        defer { fixture.remove() }
        let running = try await fixture.start()
        let other = "0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"
        await Self.show(
            [Self.row(conversation: Self.session, login: "c2"), Self.row(id: "row-2", conversation: other, login: "c2")],
            in: running.daemon
        )
        func say(_ session: String, _ week: Double, context: Int, at second: Double) async throws {
            _ = try await running.daemon.handle(Self.report(
                session, fiveHour: nil, sevenDay: week, context: context,
                at: Self.now.addingTimeInterval(second)))
        }
        try await say(Self.session, 97, context: 10_000, at: 0)
        try await say(other, 97, context: 10_000, at: 1)
        try await say(other, 0, context: 10_000, at: 10)
        try await say(Self.session, 98, context: 20_000, at: 20)
        try await say(other, 0, context: 20_000, at: 30)

        var week = await running.daemon.rateLimitBook.entries.first?.windows[.sevenDay]?.usedPercentage
        XCTAssertEqual(week, 98, "within the hold another session's new numbers stand")

        try await say(other, 0, context: 30_000, at: 20 + RateLimitBook.newNumbersHold + 1)
        week = await running.daemon.rateLimitBook.entries.first?.windows[.sevenDay]?.usedPercentage
        XCTAssertEqual(week, 0, "past the hold B's word is taken")
        await running.runtime.shutdown()
    }

    /// A session before its first answer says no limits; the numbers of its
    /// first answer are then new, and a lower one is taken over the book's.
    func testTheFirstNumbersAfterNoneAreNew() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring)
        defer { fixture.remove() }
        let running = try await fixture.start()
        let fresh = "5e6f7a8b-9c0d-4e1f-8a2b-3c4d5e6f7a8b"
        await Self.show(
            [Self.row(conversation: Self.session, login: "c2"), Self.row(id: "row-2", conversation: fresh, login: "c2")],
            in: running.daemon
        )
        _ = try await running.daemon.handle(Self.report(Self.session, fiveHour: 40, sevenDay: 98))
        _ = try await running.daemon.handle(
            Self.report(fresh, fiveHour: nil, sevenDay: nil, at: Self.now.addingTimeInterval(1)))
        _ = try await running.daemon.handle(
            Self.report(fresh, fiveHour: 1, sevenDay: 0, at: Self.now.addingTimeInterval(2)))

        let windows = await running.daemon.rateLimitBook.entries.first?.windows
        XCTAssertEqual(windows, Self.windows(fiveHour: 1, sevenDay: 0))
        await running.runtime.shutdown()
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
        _ sessionID: String, fiveHour: Double?, sevenDay: Double?, context tokens: Int? = nil,
        at moment: Date = now, login: ClaudeLogin? = nil
    ) -> HelperRouteRequest {
        .rateLimits(RateLimitReport(
            sessionID: sessionID, windows: windows(fiveHour: fiveHour, sevenDay: sevenDay), timestamp: moment,
            context: tokens.map {
                ContextWindow(usedPercentage: 20, totalInputTokens: $0, contextWindowSize: 1_000_000)
            },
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
            agents: rows, incidents: [], settings: monitoring, trackerWorkflowMark: 0, trackerDirectoryMark: 0))
    }

    /// How many snapshots have been published so far.
    private static func generation(_ daemon: LiveHelperDaemon) async -> UInt64 {
        await daemon.shared.numberedSnapshot()?.generation ?? 0
    }

    /// codex as Homebrew installs it.
    private static func codexProcess(
        pid: Int32, age: TimeInterval = 600, cwd: String = "/private/saqlume"
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(
                pid: pid, startTime: UInt64(now.addingTimeInterval(-age).timeIntervalSince1970 * 1_000_000),
                uid: getuid()),
            parentPID: 1,
            resolvedExecutablePath: "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex",
            cwd: cwd,
            cpuPercent: MachineCPUShare(percent: 0),
            residentBytes: 1_024,
            basename: "codex"
        )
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

/// The shared server of codex as `codex app-server daemon`, and every other
/// codex a window onto it.
private struct SharedServerArguments: EphemeralArgumentReading {
    let server: Int32
    /// The windows started as `codex resume <thread>`, by pid.
    var resumed: [Int32: String] = [:]

    func arguments(of identity: ProcessIdentity) throws -> EphemeralArguments {
        if identity.pid == server { return EphemeralArguments(first: "app-server", second: "daemon") }
        if let thread = resumed[identity.pid] { return EphemeralArguments(first: "resume", second: thread) }
        return EphemeralArguments()
    }
}

/// codex's table of threads as far as when each was made: a thread is in it
/// once codex writes it down. What it was asked about, by each reading.
private final class CodexCreatedAt: @unchecked Sendable {
    private let lock = NSLock()
    private var made: [String: Date] = [:]

    func write(_ thread: String, at moment: Date) { lock.withLock { made[thread] = moment } }

    func createdAt(of threads: [String]) -> [String: Date] {
        lock.withLock { made.filter { threads.contains($0.key) } }
    }
}

extension LiveHelperDaemon {
    /// The beginnings of conversations read from [starts] from now on.
    fileprivate func setConversationStarts(_ starts: ConversationStarts) {
        conversationStarts = starts
    }
}
