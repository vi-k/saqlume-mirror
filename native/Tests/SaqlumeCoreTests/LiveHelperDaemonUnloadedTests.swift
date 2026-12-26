import Foundation
import XCTest
@testable import SaqlumeCore

/// A conversation Claude Code keeps after its supervisor took the process away,
/// as the helper publishes it: a row of its own beside the rows that are
/// processes. See
/// `docs/records/2026-10-15-every-claude-background-session-in-the-panel-design.md`.
final class LiveHelperDaemonUnloadedTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)

    /// `dartboard` on the owner's machine 2026-10-15: retired at 08:15:21 after
    /// eight hours idle, its file left behind with `state: done`.
    private static let job = ClaudeJob(
        id: "bb0b8993",
        name: "dartboard",
        cwd: "/private/dartboard",
        state: "done",
        updatedAt: Date(timeIntervalSince1970: 1_792_034_122.246),
        sessionID: "conversation-1"
    )

    private static func job(login: ClaudeLogin) -> ClaudeJob {
        ClaudeJob(
            id: job.id, name: job.name, cwd: job.cwd, state: job.state,
            updatedAt: job.updatedAt, sessionID: job.sessionID, login: login
        )
    }

    private static var rowID: String { "job-claude-\(getuid())-bb0b8993" }

    /// `format` on the owner's machine 2026-10-15, as its file said it and the
    /// reader reads it: the conversation moved on at 17:08, and `sessionId`
    /// still named the one the job was made with.
    private static var movedOnJob: ClaudeJob {
        let file = try! JSONSerialization.data(withJSONObject: [
            "name": "dartboard",
            "cwd": "/private/dartboard",
            "state": "done",
            "updatedAt": "2026-10-15T03:15:22.246Z",
            "sessionId": "conversation-0",
            "resumeSessionId": "conversation-1",
        ])
        return DarwinClaudeJobReader.job(id: "bb0b8993", in: file)!
    }

    /// The background process that runs the job, as the supervisor starts it:
    /// a version file of Claude Code with no terminal.
    private static func process(pid: Int32, startedSecondsAgo: TimeInterval) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(
                pid: pid,
                startTime: UInt64(now.addingTimeInterval(-startedSecondsAgo).timeIntervalSince1970 * 1_000_000),
                uid: getuid()
            ),
            parentPID: 1,
            resolvedExecutablePath: "/private/home/.local/share/claude/versions/2.1.300",
            cwd: "/private/dartboard",
            cpuPercent: MachineCPUShare(percent: 0),
            residentBytes: 1_024,
            basename: "claude"
        )
    }

    private static func running(sessionIDs: [String] = []) -> AgentSessionMetadata {
        AgentSessionMetadata(
            name: "dartboard",
            reportedState: .waitingInput,
            sessionIDs: sessionIDs,
            jobID: "bb0b8993"
        )
    }

    private static let monitoring = Settings(sleepMode: .off, monitoringEnabled: true)

    func testAJobNoProcessNamesIsARowFromTheSecondCycle() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring, processes: [[]])
        defer { fixture.remove() }
        fixture.claudeJobs.set([Self.job])
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        let first = await running.daemon.shared.snapshot()
        XCTAssertEqual(first?.unloadedSessions, [], "a spare takes a conversation within seconds")

        await running.daemon.runSamplingCycle()
        let second = await running.daemon.shared.snapshot()
        XCTAssertEqual(second?.unloadedSessions, [UnloadedSession(
            id: Self.rowID,
            jobId: "bb0b8993",
            // What a tracker names the conversation's holder by (task 193).
            conversationId: "conversation-1",
            name: "dartboard",
            cwd: "/private/dartboard",
            cwdBasename: "dartboard",
            jobState: "done",
            unloadedAt: Date(timeIntervalSince1970: 1_792_034_122.246),
            own: false
        )])
        XCTAssertEqual(second?.agents, [], "it is not a process, and not a session row")
        await running.runtime.shutdown()
    }

    /// The conversation the job goes on with, as the row of the process that
    /// wakes it will carry it: History opened over a sleeping job showed
    /// nothing till Claude Code had woken it, «нужна быстрая загрузка беседы,
    /// хотя бы последних строк, чтобы сразу показать на экране при
    /// возобновлении сессии» (the owner, 2026-11-27). By `resumeSessionId`,
    /// the one it moved on to.
    func testAnUnloadedJobCarriesItsConversation() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring, processes: [[]])
        defer { fixture.remove() }
        fixture.claudeJobs.set([Self.movedOnJob])
        let running = try await fixture.start()
        let book = running.daemon.sessionConversations
        book.add(.prompt, text: "an old one", vendor: .claude, sessionID: "conversation-0", at: Self.now)
        book.add(.prompt, text: "go on", vendor: .claude, sessionID: "conversation-1", at: Self.now)
        book.add(.answer, text: "gone on", vendor: .claude, sessionID: "conversation-1", at: Self.now)

        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()
        let unloaded = await running.daemon.shared.snapshot()?.unloadedSessions
        XCTAssertEqual(unloaded?.map(\.conversation), [
            ConversationMark(key: "claude:conversation-1", length: 2),
        ])
        await running.runtime.shutdown()
    }

    /// A job whose conversation the book forgot carries the end of it from
    /// Claude Code's transcript: «да, бери старые из журнала claude code»
    /// (the owner, 2026-11-29). The book's own goes first.
    func testAnUnloadedJobTheBookForgotCarriesItsTranscript() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring, processes: [[]])
        defer { fixture.remove() }
        fixture.claudeJobs.set([Self.movedOnJob])
        let said = [
            ConversationEntry(kind: .prompt, text: "go on", at: Self.now - 30 * 24 * 3600),
            ConversationEntry(kind: .answer, text: "gone on", at: Self.now - 30 * 24 * 3600 + 60),
            ConversationEntry(kind: .prompt, text: "and on", at: Self.now - 30 * 24 * 3600 + 120),
        ]
        fixture.claudeJobs.set(transcripts: [Self.movedOnJob.id: said])
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()
        var unloaded = await running.daemon.shared.snapshot()?.unloadedSessions
        XCTAssertEqual(unloaded?.map(\.conversation), [
            ConversationMark(key: "claude:conversation-1", length: 3),
        ])
        XCTAssertEqual(running.daemon.sessionConversations.entries(key: "claude:conversation-1"), said)

        running.daemon.sessionConversations.add(
            .prompt, text: "back", vendor: .claude, sessionID: "conversation-1", at: Self.now
        )
        await running.daemon.runSamplingCycle()
        unloaded = await running.daemon.shared.snapshot()?.unloadedSessions
        XCTAssertEqual(unloaded?.first?.conversation?.length, 4, "goes on from the transcript's")
        await running.runtime.shutdown()
    }

    /// A job with nothing said in it carries no conversation, as a session row
    /// before its first message.
    func testAnUnloadedJobWithNothingSaidCarriesNoConversation() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring, processes: [[]])
        defer { fixture.remove() }
        fixture.claudeJobs.set([Self.job])
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()
        let unloaded = await running.daemon.shared.snapshot()?.unloadedSessions
        XCTAssertEqual(unloaded?.count, 1)
        XCTAssertNil(unloaded?.first?.conversation)
        await running.runtime.shutdown()
    }

    /// An unloaded conversation is the owner's by its job, as the process that
    /// brings it back will be: the window asks before it shows a foreign one.
    /// «что нового?» on 2026-10-20 had no word and opened without the
    /// question, and the console closed once its process came back foreign.
    func testAnUnloadedJobIsOwnByItsJob() async throws {
        let mine = OwnSessionEntry(key: "job:bb0b8993", seenAt: Self.now)
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true, ownSessions: [mine]),
            processes: [[]]
        )
        defer { fixture.remove() }
        fixture.claudeJobs.set([Self.job])
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()

        let row = await running.daemon.shared.snapshot()?.unloadedSessions.first
        XCTAssertEqual(row?.own, true)
        await running.runtime.shutdown()
    }

    /// The window's press on an unloaded row names the row: the mark goes on
    /// its job, the key the process that brings it back is known by, and the
    /// row says so at once.
    func testMarkingAnUnloadedRowMarksItsJob() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring, processes: [[]])
        defer { fixture.remove() }
        fixture.claudeJobs.set([Self.job])
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()

        _ = try await running.daemon.handle(.setSessionOwn(.session(Self.rowID), own: true), context: .inProcess)

        let kept = await running.daemon.shared.settings()
        XCTAssertEqual(kept.ownSessions.map(\.key), ["job:bb0b8993"])
        let row = await running.daemon.shared.snapshot()?.unloadedSessions.first
        XCTAssertEqual(row?.own, true)

        _ = try await running.daemon.handle(.setSessionOwn(.session(Self.rowID), own: false), context: .inProcess)

        let left = await running.daemon.shared.settings()
        XCTAssertEqual(left.ownSessions, [])
        let foreign = await running.daemon.shared.snapshot()?.unloadedSessions.first
        XCTAssertEqual(foreign?.own, false)
        await running.runtime.shutdown()
    }

    /// Named by the job alone: the process says which job it runs and nothing
    /// about the conversation, so only the job's name can take the row away.
    func testTheRowGoesOnTheCycleAProcessNamesTheJob() async throws {
        let fixture = try DaemonFixture(
            settings: Self.monitoring,
            processes: [[], [], [Self.process(pid: 5_151, startedSecondsAgo: 5)]],
            sessionMetadata: Self.running()
        )
        defer { fixture.remove() }
        fixture.claudeJobs.set([Self.job])
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()
        let unloaded = await running.daemon.shared.snapshot()?.unloadedSessions.map(\.id)
        XCTAssertEqual(unloaded, [Self.rowID])

        await running.daemon.runSamplingCycle()
        let brought = await running.daemon.shared.snapshot()
        XCTAssertEqual(brought?.unloadedSessions, [], "gone the cycle the process is there")
        XCTAssertEqual(brought?.agents.map(\.name), ["dartboard"])
        await running.runtime.shutdown()
    }

    /// `claude stop` from the row's card: the session says `SessionEnd` and its
    /// process goes. The row closes on that word the first cycle the process is
    /// missing, so the job's row stands on the same cycle. Waiting the second
    /// cycle the watch waits for a silent absence left the conversation with no
    /// row at all: hisbible on 2026-10-27 at 17:39:54, «во время выгрузки
    /// сессии она на время пропадает».
    func testAJobWhoseSessionSaidItsEndIsARowTheCycleItsRowCloses() async throws {
        let clock = FixtureClock(Self.now)
        let fixture = try DaemonFixture(
            clock: clock,
            settings: Self.monitoring,
            processes: [[Self.process(pid: 5_151, startedSecondsAgo: 60)], []],
            sessionMetadata: Self.running(sessionIDs: ["conversation-1"])
        )
        defer { fixture.remove() }
        fixture.claudeJobs.set([Self.job])
        let running = try await fixture.start()
        try await Self.hook("UserPromptSubmit", to: running.daemon, at: clock.now())

        await running.daemon.runSamplingCycle()
        let live = await running.daemon.shared.snapshot()
        XCTAssertEqual(live?.agents.map(\.name), ["dartboard"])
        XCTAssertEqual(live?.unloadedSessions, [])

        clock.advance(by: 4)
        try await Self.hook("SessionEnd", to: running.daemon, at: clock.now())
        clock.advance(by: 1)
        await running.daemon.runSamplingCycle()
        let stopped = await running.daemon.shared.snapshot()
        XCTAssertEqual(stopped?.agents, [], "closed on its own word")
        XCTAssertEqual(stopped?.unloadedSessions.map(\.id), [Self.rowID])
        await running.runtime.shutdown()
    }

    /// `SessionEnd` runs about a second before the agent exits, and a cycle can
    /// fall in that second: the process is still in the scan and keeps its row.
    /// The job's row takes over the cycle the process is missing, though the
    /// job was named the cycle before.
    func testAJobWhoseSessionSaidItsEndIsARowAfterItsProcessLingers() async throws {
        let clock = FixtureClock(Self.now)
        let process = Self.process(pid: 5_151, startedSecondsAgo: 60)
        let fixture = try DaemonFixture(
            clock: clock,
            settings: Self.monitoring,
            processes: [[process], [process], []],
            sessionMetadata: Self.running(sessionIDs: ["conversation-1"])
        )
        defer { fixture.remove() }
        fixture.claudeJobs.set([Self.job])
        let running = try await fixture.start()
        try await Self.hook("UserPromptSubmit", to: running.daemon, at: clock.now())
        await running.daemon.runSamplingCycle()

        clock.advance(by: 4)
        try await Self.hook("SessionEnd", to: running.daemon, at: clock.now())
        clock.advance(by: 1)
        await running.daemon.runSamplingCycle()
        let lingering = await running.daemon.shared.snapshot()
        XCTAssertEqual(lingering?.agents.map(\.name), ["dartboard"])
        XCTAssertEqual(lingering?.unloadedSessions, [])

        clock.advance(by: 5)
        await running.daemon.runSamplingCycle()
        let gone = await running.daemon.shared.snapshot()
        XCTAssertEqual(gone?.agents, [])
        XCTAssertEqual(gone?.unloadedSessions.map(\.id), [Self.rowID])
        await running.runtime.shutdown()
    }

    private static func hook(_ event: String, to daemon: LiveHelperDaemon, at date: Date) async throws {
        _ = try await daemon.handle(HelperRouteRequest.hookEvent(HookEvent(
            vendor: .claude,
            event: event,
            sessionID: "conversation-1",
            cwdBasename: "dartboard",
            timestamp: date,
            // As the bridge says it: asked of the processes otherwise, which
            // takes a scan of those the case lines up.
            cwd: "/private/dartboard"
        )))
    }

    /// `claude -r` brings the same conversation back in a window, and the window
    /// names no job: the conversation it carries is what says the job is not
    /// unloaded.
    func testAConversationALiveRowCarriesIsNoUnloadedRow() async throws {
        let fixture = try DaemonFixture(
            settings: Self.monitoring,
            processes: [[Self.process(pid: 5_151, startedSecondsAgo: 60)]],
            sessionMetadata: AgentSessionMetadata(
                name: "dartboard", reportedState: .waitingInput, sessionIDs: ["conversation-1"]
            )
        )
        defer { fixture.remove() }
        fixture.claudeJobs.set([Self.job])
        let running = try await fixture.start()

        for _ in 0..<3 {
            await running.daemon.runSamplingCycle()
        }

        let snapshot = await running.daemon.shared.snapshot()
        XCTAssertEqual(snapshot?.unloadedSessions, [])
        XCTAssertEqual(snapshot?.agents.count, 1)
        await running.runtime.shutdown()
    }

    /// The place the owner gave the conversation follows it: from the process
    /// to the job's row when the supervisor takes the process away, and to the
    /// new process when the conversation is brought back.
    func testThePlaceGoesFromTheProcessToTheJobAndBack() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(
                sleepMode: .off,
                monitoringEnabled: true,
                agentSections: [AgentSectionChoice(id: "s1", folder: "/private/dartboard", name: "р")]
            ),
            processes: [
                [Self.process(pid: 5_151, startedSecondsAgo: 3_600)],
                [],
                [],
                [Self.process(pid: 6_262, startedSecondsAgo: 5)],
            ],
            sessionMetadata: Self.running(sessionIDs: ["conversation-1"])
        )
        defer { fixture.remove() }
        fixture.claudeJobs.set([Self.job])
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        let drawn = await running.daemon.shared.snapshot()?.agents.first
        let live = try XCTUnwrap(drawn)
        _ = try await running.daemon.handle(.setSessionSection(sessionID: live.id, sectionID: "s1"))

        // The tracker keeps a root that left the scan for one cycle more, and
        // the job's row takes over on the cycle it goes, with no cycle between
        // them that has neither.
        await running.daemon.runSamplingCycle()
        let held = await running.daemon.shared.snapshot()
        XCTAssertEqual(held?.agents.map(\.id), [live.id])
        XCTAssertEqual(held?.unloadedSessions, [])
        await running.daemon.runSamplingCycle()
        let handed = await running.daemon.shared.snapshot()
        XCTAssertEqual(handed?.agents, [])
        XCTAssertEqual(handed?.unloadedSessions.map(\.id), [Self.rowID])
        XCTAssertEqual(try fixture.savedSettings().sessionSections, [Self.rowID: "s1"])

        // And back on the cycle a process names the job again.
        await running.daemon.runSamplingCycle()
        let back = await running.daemon.shared.snapshot()
        XCTAssertEqual(back?.unloadedSessions, [])
        let brought = try XCTUnwrap(back?.agents.first)
        XCTAssertNotEqual(brought.id, live.id)
        XCTAssertEqual(try fixture.savedSettings().sessionSections, [brought.id: "s1"])
        await running.runtime.shutdown()
    }

    /// The silence goes the way the place does, and on the same cycles: the
    /// job's row stands silenced the cycle the process's goes, and so does the
    /// process the owner brings it back in.
    func testTheSilenceGoesFromTheProcessToTheJobAndBack() async throws {
        let fixture = try DaemonFixture(
            settings: Self.monitoring,
            processes: [
                [Self.process(pid: 5_151, startedSecondsAgo: 3_600)],
                [],
                [],
                [Self.process(pid: 6_262, startedSecondsAgo: 5)],
            ],
            sessionMetadata: Self.running(sessionIDs: ["conversation-1"])
        )
        defer { fixture.remove() }
        fixture.claudeJobs.set([Self.job])
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        let drawn = await running.daemon.shared.snapshot()?.agents.first
        let live = try XCTUnwrap(drawn)
        _ = try await running.daemon.handle(.setSessionTracking(sessionID: live.id, muted: true))

        await running.daemon.runSamplingCycle()
        XCTAssertEqual(try fixture.savedSettings().mutedSessions, [live.id])
        await running.daemon.runSamplingCycle()
        let handed = await running.daemon.shared.snapshot()
        XCTAssertEqual(handed?.unloadedSessions.map(\.id), [Self.rowID])
        XCTAssertEqual(handed?.settings.mutedSessions, [Self.rowID], "what the panel draws it by")
        XCTAssertEqual(try fixture.savedSettings().mutedSessions, [Self.rowID])

        await running.daemon.runSamplingCycle()
        let back = await running.daemon.shared.snapshot()
        let brought = try XCTUnwrap(back?.agents.first)
        XCTAssertNotEqual(brought.id, live.id)
        XCTAssertEqual(try fixture.savedSettings().mutedSessions, [brought.id])
        await running.runtime.shutdown()
    }

    /// The owner's own case, 2026-10-15: they silenced `format` while it was
    /// unloaded and opened it in the console, and the row the console brought
    /// stood among the waiting. Twice missed: the job's row named the
    /// conversation the job was made with, and a silence given between two
    /// cycles had no conversation yet when the job's row went on the next.
    func testASilenceGivenAnUnloadedRowGoesToTheProcessItIsOpenedIn() async throws {
        let fixture = try DaemonFixture(
            settings: Self.monitoring,
            processes: [[], [], [Self.process(pid: 6_262, startedSecondsAgo: 1)]],
            sessionMetadata: Self.running(sessionIDs: ["conversation-1"])
        )
        defer { fixture.remove() }
        fixture.claudeJobs.set([Self.movedOnJob])
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(.setSessionTracking(sessionID: Self.rowID, muted: true))

        await running.daemon.runSamplingCycle()
        let opened = await running.daemon.shared.snapshot()
        XCTAssertEqual(opened?.unloadedSessions, [])
        let brought = try XCTUnwrap(opened?.agents.first)
        XCTAssertEqual(try fixture.savedSettings().mutedSessions, [brought.id])
        await running.runtime.shutdown()
    }

    /// The place goes the same way, from the same press.
    func testAPlaceGivenAnUnloadedRowGoesToTheProcessItIsOpenedIn() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(
                sleepMode: .off,
                monitoringEnabled: true,
                agentSections: [AgentSectionChoice(id: "s1", folder: "/private/dartboard", name: "р")]
            ),
            processes: [[], [], [Self.process(pid: 6_262, startedSecondsAgo: 1)]],
            sessionMetadata: Self.running(sessionIDs: ["conversation-1"])
        )
        defer { fixture.remove() }
        fixture.claudeJobs.set([Self.movedOnJob])
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(.setSessionSection(sessionID: Self.rowID, sectionID: "s1"))

        await running.daemon.runSamplingCycle()
        let opened = await running.daemon.shared.snapshot()
        XCTAssertEqual(opened?.unloadedSessions, [])
        let brought = try XCTUnwrap(opened?.agents.first)
        XCTAssertEqual(try fixture.savedSettings().sessionSections, [brought.id: "s1"])
        await running.runtime.shutdown()
    }

    func testAnUnloadedRowMovesOnlyIntoASectionOfItsFolder() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring, processes: [[]])
        defer { fixture.remove() }
        fixture.claudeJobs.set([Self.job])
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(.setAgentSection(
            AgentSectionChoice(id: "mine", folder: "/private/dartboard", name: "р")
        ))
        _ = try await running.daemon.handle(.setAgentSection(
            AgentSectionChoice(id: "theirs", folder: "~/d/my", name: "р")
        ))

        do {
            _ = try await running.daemon.handle(.setSessionSection(sessionID: Self.rowID, sectionID: "theirs"))
            XCTFail("a section of another folder took the row")
        } catch {
            XCTAssertEqual(error as? AgentSectionRefusal, .anotherFolder)
        }
        _ = try await running.daemon.handle(.setSessionSection(sessionID: Self.rowID, sectionID: "mine"))
        XCTAssertEqual(try fixture.savedSettings().sessionSections, [Self.rowID: "mine"])

        for _ in 0..<3 {
            await running.daemon.runSamplingCycle()
        }
        XCTAssertEqual(try fixture.savedSettings().sessionSections, [Self.rowID: "mine"])
        await running.runtime.shutdown()
    }

    /// A conversation unloaded in a worktree is a row of its checkout's
    /// sections too, as the process that ran it was.
    func testAnUnloadedRowInAWorktreeMovesIntoASectionOfItsCheckout() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("worktree-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let main = root.appendingPathComponent("monorepo").path
        let worktree = main + "/.claude/worktrees/TT-2740"
        let own = main + "/.git/worktrees/TT-2740"
        try FileManager.default.createDirectory(atPath: own, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: worktree, withIntermediateDirectories: true)
        try "../..\n".write(toFile: own + "/commondir", atomically: true, encoding: .utf8)
        try "gitdir: \(own)\n".write(toFile: worktree + "/.git", atomically: true, encoding: .utf8)
        let fixture = try DaemonFixture(settings: Self.monitoring, processes: [[]])
        defer { fixture.remove() }
        fixture.claudeJobs.set([ClaudeJob(
            id: Self.job.id, name: Self.job.name, cwd: worktree, state: Self.job.state,
            updatedAt: Self.job.updatedAt, sessionID: Self.job.sessionID
        )])
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()
        let unloaded = await running.daemon.shared.snapshot()?.unloadedSessions.first
        XCTAssertEqual(unloaded?.project, main)
        _ = try await running.daemon.handle(.setAgentSection(
            AgentSectionChoice(id: "sprint", folder: main, name: "спринт")
        ))

        _ = try await running.daemon.handle(.setSessionSection(sessionID: Self.rowID, sectionID: "sprint"))
        XCTAssertEqual(try fixture.savedSettings().sessionSections, [Self.rowID: "sprint"])
        await running.runtime.shutdown()
    }

    /// A row that is there keeps its silence, and an unloaded conversation is
    /// there for as long as its job is.
    func testASilenceOnAnUnloadedRowStands() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring, processes: [[]])
        defer { fixture.remove() }
        fixture.claudeJobs.set([Self.job])
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(.setSessionTracking(sessionID: Self.rowID, muted: true))

        for _ in 0..<4 {
            await running.daemon.runSamplingCycle()
        }

        let settings = await running.daemon.shared.settings()
        XCTAssertEqual(settings.mutedSessions, [Self.rowID])

        fixture.claudeJobs.set([])
        for _ in 0..<2 {
            await running.daemon.runSamplingCycle()
        }
        let afterCleanup = await running.daemon.shared.settings()
        XCTAssertEqual(afterCleanup.mutedSessions, [], "a job Claude Code cleaned up is gone")
        await running.runtime.shutdown()
    }

    /// TT-2375 on the owner's machine 2026-10-17: the spare that runs the job
    /// was born under a supervisor of the day before and carries `c2`, the job
    /// saved `c1`, and `/usage` in the conversation said `c1`. Claude Code lays
    /// the job's saved login over the spare's when it hands the job over, so
    /// the row says the job's.
    func testARowThatRunsAJobSaysTheLoginTheJobSaved() async throws {
        let fixture = try DaemonFixture(
            settings: Self.monitoring,
            processes: [[Self.process(pid: 5_151, startedSecondsAgo: 86_400)]],
            sessionMetadata: Self.running()
        )
        defer { fixture.remove() }
        fixture.argumentReader = LoginArgumentReader(logins: [
            5_151: ClaudeLogin(storage: "/private/home/.claude-auth-2"),
        ])
        fixture.claudeJobs.set([Self.job(login: ClaudeLogin(storage: "/private/home/.claude-auth-1"))])
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()

        let agents = await running.daemon.shared.snapshot()?.agents
        XCTAssertEqual(agents?.map(\.jobId), ["bb0b8993"])
        XCTAssertEqual(agents?.map(\.accountSlot), ["c1"])
        await running.runtime.shutdown()
    }

    /// `solo` the same day: a job saved from a plain `claude` names no login,
    /// and the spare's own is what it signs in with.
    func testARowWhoseJobSavedNoLoginSaysItsProcesss() async throws {
        let fixture = try DaemonFixture(
            settings: Self.monitoring,
            processes: [[Self.process(pid: 5_151, startedSecondsAgo: 60)]],
            sessionMetadata: Self.running()
        )
        defer { fixture.remove() }
        fixture.argumentReader = LoginArgumentReader(logins: [
            5_151: ClaudeLogin(storage: "/private/home/.claude-auth-2"),
        ])
        fixture.claudeJobs.set([Self.job])
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()

        let slots = await running.daemon.shared.snapshot()?.agents.map(\.accountSlot)
        XCTAssertEqual(slots, ["c2"])
        await running.runtime.shutdown()
    }

    /// The conversation goes on with the login the job saved when the owner
    /// brings it back, so its row says that login while it has no process.
    func testAnUnloadedRowSaysTheLoginTheJobSaved() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring, processes: [[]])
        defer { fixture.remove() }
        fixture.claudeJobs.set([Self.job(login: ClaudeLogin(storage: "/private/home/.claude-auth-1"))])
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()

        let slots = await running.daemon.shared.snapshot()?.unloadedSessions.map(\.accountSlot)
        XCTAssertEqual(slots, ["c1"])
        await running.runtime.shutdown()
    }

    /// `f7276d63` on 2026-10-17: renamed `saqlume-2` in a window and sent to
    /// the background, its job's file named it nothing and its process went by
    /// the job's digits. Both of its rows carry the name its transcript holds,
    /// beside the name Claude Code goes by.
    func testARowWhoseJobForgotItsNameSaysTheNameItWasGiven() async throws {
        let fixture = try DaemonFixture(
            settings: Self.monitoring,
            processes: [[Self.process(pid: 5_151, startedSecondsAgo: 60)], [], []],
            sessionMetadata: Self.running()
        )
        defer { fixture.remove() }
        fixture.claudeJobs.set([Self.unnamedJob])
        fixture.claudeJobs.set(forgotten: ["bb0b8993": "saqlume-2"])
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        let live = await running.daemon.shared.snapshot()?.agents
        XCTAssertEqual(live?.map(\.forgottenName), ["saqlume-2"])

        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()
        let unloaded = await running.daemon.shared.snapshot()?.unloadedSessions
        XCTAssertEqual(unloaded?.map(\.name), [nil])
        XCTAssertEqual(unloaded?.map(\.forgottenName), ["saqlume-2"])
        await running.runtime.shutdown()
    }

    private static var unnamedJob: ClaudeJob {
        ClaudeJob(
            id: job.id, name: nil, cwd: job.cwd, state: job.state,
            updatedAt: job.updatedAt, sessionID: job.sessionID
        )
    }

    /// A republish between two cycles — the owner's press, a new incident —
    /// carries the rows the cycle found rather than dropping them.
    func testARepublishCarriesTheUnloadedRows() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring, processes: [[]])
        defer { fixture.remove() }
        fixture.claudeJobs.set([Self.job])
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()

        await running.daemon.publishIncidentSnapshot()
        let afterIncident = await running.daemon.shared.snapshot()?.unloadedSessions.map(\.id)
        XCTAssertEqual(afterIncident, [Self.rowID])

        await running.daemon.republishAgents { $0 }
        let afterAgents = await running.daemon.shared.snapshot()?.unloadedSessions.map(\.id)
        XCTAssertEqual(afterAgents, [Self.rowID])

        await running.daemon.republishConsumerRows()
        let afterConsumers = await running.daemon.shared.snapshot()?.unloadedSessions.map(\.id)
        XCTAssertEqual(afterConsumers, [Self.rowID])
        await running.runtime.shutdown()
    }

    /// Every republish carries the stamp of the hook files the cycle read: one
    /// left empty is a change to the window, which then asks for the hooks
    /// again, twice for each republish.
    func testEveryRepublishCarriesTheHookStamp() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring, processes: [[]])
        defer { fixture.remove() }
        fixture.hookEditor.seed(installed: [.claude])
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let first = await running.daemon.shared.snapshot()?.hookConfigurationStamp
        let stamp = try XCTUnwrap(first)
        XCTAssertFalse(stamp.isEmpty)

        await running.daemon.publishIncidentSnapshot()
        let afterIncident = await running.daemon.shared.snapshot()?.hookConfigurationStamp
        XCTAssertEqual(afterIncident, stamp)
        await running.daemon.republishAgents { $0 }
        let afterAgents = await running.daemon.shared.snapshot()?.hookConfigurationStamp
        XCTAssertEqual(afterAgents, stamp)
        await running.daemon.republishConsumerRows()
        let afterConsumers = await running.daemon.shared.snapshot()?.hookConfigurationStamp
        XCTAssertEqual(afterConsumers, stamp)
        await running.runtime.shutdown()
    }
}

/// A window that sent its conversation to the background is a viewer of the
/// supervisor and no row; the conversation is a row of its own process. See
/// `docs/records/2026-10-15-what-a-claude-viewer-shows-design.md`.
final class LiveHelperDaemonViewerWindowTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)

    private static func process(
        pid: Int32, startedSecondsAgo: TimeInterval, tty: String, stopped: Bool = false
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(
                pid: pid,
                startTime: UInt64(now.addingTimeInterval(-startedSecondsAgo).timeIntervalSince1970 * 1_000_000),
                uid: getuid()
            ),
            parentPID: 1,
            resolvedExecutablePath: "/private/home/.local/share/claude/versions/2.1.300",
            cwd: "/private/tt-2375",
            cpuPercent: MachineCPUShare(percent: 0),
            residentBytes: 1_024,
            basename: "claude",
            tty: tty,
            stopped: stopped
        )
    }

    /// The rule came with a rebuild, on 2026-10-15. `TT-2375` stood in a
    /// section of the owner's as the row of its window, and the helper that
    /// came up with the rule never saw that row: by then the window was a
    /// viewer. Its place goes to the conversation's row on the first cycle all
    /// the same — two cycles of waiting would have had nothing to wait for and
    /// forgotten it.
    func testThePlaceOfAWindowThatBecameAViewerGoesToItsConversation() async throws {
        let window = Self.process(pid: 4_100, startedSecondsAgo: 86_400, tty: "ttys004")
        let job = Self.process(pid: 4_200, startedSecondsAgo: 3_600, tty: "ttys023")
        let windowRow = "process-claude-\(getuid())-4100-\(window.identity.startTime)"
        let fixture = try DaemonFixture(
            settings: Settings(
                sleepMode: .off,
                monitoringEnabled: true,
                agentSections: [AgentSectionChoice(id: "s1", folder: "/private/tt-2375", name: "основная работа")],
                sessionSections: [windowRow: "s1"]
            ),
            processes: [[window, job]]
        )
        defer { fixture.remove() }
        fixture.argumentClassifier = BackgroundSessionClassifier(pid: 4_200)
        fixture.sessionMetadataByPID = [
            4_100: AgentSessionMetadata(
                name: "TT-2375", reportedState: .working,
                sessionIDs: ["window-session"], shownJobID: "a1b2c3d4"
            ),
            4_200: AgentSessionMetadata(
                name: "TT-2375", reportedState: .waitingInput,
                sessionIDs: ["conversation-1"], jobID: "a1b2c3d4"
            ),
        ]
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()

        let rows = await running.daemon.shared.snapshot()?.agents
        let conversation = try XCTUnwrap(rows?.first)
        XCTAssertEqual(rows?.map(\.id), [conversation.id], "the window is no row")
        XCTAssertNotEqual(conversation.id, windowRow)
        XCTAssertEqual(conversation.jobId, "a1b2c3d4", "what the panel's own console opens it by")
        XCTAssertEqual(try fixture.savedSettings().sessionSections, [conversation.id: "s1"])
        await running.runtime.shutdown()
    }

    /// The silence of such a window goes the same way, on the first cycle.
    func testTheSilenceOfAWindowThatBecameAViewerGoesToItsConversation() async throws {
        let window = Self.process(pid: 4_100, startedSecondsAgo: 86_400, tty: "ttys004")
        let job = Self.process(pid: 4_200, startedSecondsAgo: 3_600, tty: "ttys023")
        let windowRow = "process-claude-\(getuid())-4100-\(window.identity.startTime)"
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true, mutedSessions: [windowRow]),
            processes: [[window, job]]
        )
        defer { fixture.remove() }
        fixture.argumentClassifier = BackgroundSessionClassifier(pid: 4_200)
        fixture.sessionMetadataByPID = [
            4_100: AgentSessionMetadata(
                name: "TT-2375", reportedState: .working,
                sessionIDs: ["window-session"], shownJobID: "a1b2c3d4"
            ),
            4_200: AgentSessionMetadata(
                name: "TT-2375", reportedState: .waitingInput,
                sessionIDs: ["conversation-1"], jobID: "a1b2c3d4"
            ),
        ]
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()

        let rows = await running.daemon.shared.snapshot()?.agents
        let conversation = try XCTUnwrap(rows?.first)
        XCTAssertEqual(rows?.map(\.id), [conversation.id], "the window is no row")
        XCTAssertEqual(try fixture.savedSettings().mutedSessions, [conversation.id])
        await running.runtime.shutdown()
    }

    /// The same window seen as a row before it sent its conversation away: the
    /// helper remembers the agent session the window's row carried, and the
    /// conversation goes on under another one. The one the window names as a
    /// viewer wins, so its place and its silence go to the conversation's row.
    /// The place used to wait for a row carrying the window's own and was
    /// forgotten on the second cycle — found 2026-10-15 by a one-off case, in
    /// `docs/records/2026-10-15-a-silence-follows-its-conversation-design.md`.
    ///
    /// The cycles are driven by hand: a fixture's process says one thing about
    /// itself for the whole case, and a window that became a viewer is never
    /// a row at all.
    func testThePlaceAndTheSilenceOfAWindowSeenAsARowGoToItsConversation() async throws {
        let windowRow = "process-claude-\(getuid())-4100-1"
        let jobRow = "process-claude-\(getuid())-4200-1"
        let fixture = try DaemonFixture(settings: Settings(
            sleepMode: .off,
            monitoringEnabled: true,
            mutedSessions: [windowRow],
            agentSections: [AgentSectionChoice(id: "s1", folder: "/private/tt-2375", name: "основная работа")],
            sessionSections: [windowRow: "s1"]
        ))
        defer { fixture.remove() }
        let running = try await fixture.start()
        let asARow = [Self.row(windowRow, conversation: "window-session", pid: 4_100)]
        await running.daemon.handTheSilencesToTheirConversations(asARow)
        await running.daemon.forgetTheSectionsOfWhatIsGone(asARow)

        for _ in 0..<3 {
            let conversation = [Self.row(jobRow, conversation: "conversation-1", pid: 4_200)]
            let viewed = [windowRow: "conversation-1"]
            await running.daemon.handTheSilencesToTheirConversations(conversation, viewed: viewed)
            await running.daemon.forgetTheSectionsOfWhatIsGone(conversation, viewed: viewed)
        }

        let saved = try fixture.savedSettings()
        XCTAssertEqual(saved.sessionSections, [jobRow: "s1"])
        XCTAssertEqual(saved.mutedSessions, [jobRow])
        await running.runtime.shutdown()
    }

    /// An heir silenced already keeps the silence it has, and the one that
    /// came looking for it simply goes.
    func testASilenceWhoseHeirIsSilencedAlreadyGoes() async throws {
        let firstRow = "process-claude-\(getuid())-4100-1"
        let heirRow = "process-claude-\(getuid())-4200-1"
        let fixture = try DaemonFixture(settings: Settings(
            sleepMode: .off, monitoringEnabled: true, mutedSessions: [firstRow, heirRow]
        ))
        defer { fixture.remove() }
        let running = try await fixture.start()

        await running.daemon.handTheSilencesToTheirConversations(
            [Self.row(firstRow, conversation: "conversation-1", pid: 4_100)]
        )
        await running.daemon.handTheSilencesToTheirConversations(
            [Self.row(heirRow, conversation: "conversation-1", pid: 4_200)]
        )

        XCTAssertEqual(try fixture.savedSettings().mutedSessions, [heirRow])
        await running.runtime.shutdown()
    }

    /// A window the owner opened on a silenced thread, `codex resume`, is
    /// silenced from its first cycle, beside the thread's row, which stands a
    /// cycle longer. It used to be heard for those seconds — the owner's
    /// question of 2026-10-27, after a restart of the window. Measured the
    /// same day: the window carried the thread from its first snapshot, as
    /// the server names it; before the server, its command line does.
    func testAWindowResumingASilencedThreadIsSilencedFromItsFirstCycle() async throws {
        for namedBy in ["the server", "the command line"] {
            let threadRow = "process-codex-\(getuid())-0-1"
            let window = "process-codex-\(getuid())-4300-1"
            let since = Date(timeIntervalSince1970: 1_777_000_000)
            let fixture = try DaemonFixture(settings: Settings(
                sleepMode: .off, monitoringEnabled: true, mutedSessions: [threadRow],
                mutedSince: [threadRow: since]
            ))
            defer { fixture.remove() }
            let running = try await fixture.start()
            let alone = [Self.row(threadRow, conversation: "thread-1", pid: 0)]
            await running.daemon.handTheSilencesToTheirConversations(alone)
            await running.daemon.rememberTheConversationsOfTheRows(alone)

            let byServer = namedBy == "the server"
            await running.daemon.handTheSilencesToTheirConversations(
                alone + [Self.row(window, conversation: byServer ? "thread-1" : nil, pid: 4_300)],
                resumed: byServer ? [:] : [window: "thread-1"]
            )
            let lent = try fixture.savedSettings()
            XCTAssertEqual(lent.mutedSessions, [threadRow, window], namedBy)
            XCTAssertEqual(lent.mutedSince[window], since, namedBy)

            await running.daemon.handTheSilencesToTheirConversations(
                [Self.row(window, conversation: "thread-1", pid: 4_300)]
            )
            let shown = try fixture.savedSettings()
            XCTAssertEqual(shown.mutedSessions, [window], namedBy)
            XCTAssertEqual(shown.mutedSince[window], since, namedBy)
            await running.runtime.shutdown()
        }
    }

    /// The window lent the silence is the owner's to unsilence: it is not
    /// silenced again while the thread's row stands, nor handed the silence
    /// when that row goes.
    func testAWindowUnsilencedAfterTheLendStaysHeard() async throws {
        let threadRow = "process-codex-\(getuid())-0-1"
        let window = "process-codex-\(getuid())-4300-1"
        let fixture = try DaemonFixture(settings: Settings(
            sleepMode: .off, monitoringEnabled: true, mutedSessions: [threadRow]
        ))
        defer { fixture.remove() }
        let running = try await fixture.start()
        let both = [
            Self.row(threadRow, conversation: "thread-1", pid: 0), Self.row(window, conversation: "thread-1", pid: 4_300),
        ]
        await running.daemon.rememberTheConversationsOfTheRows(Array(both.prefix(1)))
        await running.daemon.handTheSilencesToTheirConversations(both)
        await running.daemon.rememberTheConversationsOfTheRows(both)
        let heard = await running.daemon.shared.settings().withSession(window, muted: false)
        await running.daemon.shared.set(settings: heard)

        await running.daemon.handTheSilencesToTheirConversations(both)
        let stillHeard = await running.daemon.shared.settings()
        XCTAssertEqual(stillHeard.mutedSessions, [threadRow])
        await running.daemon.handTheSilencesToTheirConversations(
            [Self.row(window, conversation: "thread-1", pid: 4_300)]
        )

        XCTAssertEqual(try fixture.savedSettings().mutedSessions, [])
        await running.runtime.shutdown()
    }

    /// Only a row new to the conversation is lent the silence: one the owner
    /// left heard beside a silenced one stays heard, whether the helper saw
    /// the two stand together a cycle before or comes up beside them.
    func testARowLeftHeardBesideASilencedOneStaysHeard() async throws {
        for helperJustCameUp in [false, true] {
            let silenced = "process-claude-\(getuid())-4100-1"
            let heard = "process-claude-\(getuid())-4200-1"
            let fixture = try DaemonFixture(settings: Settings(
                sleepMode: .off, monitoringEnabled: true, mutedSessions: [silenced]
            ))
            defer { fixture.remove() }
            let running = try await fixture.start()
            let both = [
                Self.row(silenced, conversation: "conversation-1", pid: 4_100),
                Self.row(heard, conversation: "conversation-1", pid: 4_200),
            ]
            if !helperJustCameUp {
                await running.daemon.rememberTheConversationsOfTheRows(both)
            }

            await running.daemon.handTheSilencesToTheirConversations(both)

            let settings = await running.daemon.shared.settings()
            XCTAssertEqual(settings.mutedSessions, [silenced], "helper just came up: \(helperJustCameUp)")
            await running.runtime.shutdown()
        }
    }

    /// A row as the tracker hands it to a cycle, for the cases that drive the
    /// cycle by hand.
    private static func row(_ id: String, conversation: String?, pid: Int32) -> TrackedAgentSession {
        TrackedAgentSession(
            id: id, agentSessionID: conversation, vendor: .claude,
            rootIdentity: ProcessIdentity(pid: pid, startTime: 1, uid: getuid()),
            state: .waitingInput, stateSource: .hook, cwdBasename: "tt-2375", lastSeenAt: now
        )
    }
}

extension LiveHelperDaemonViewerWindowTests {
    /// The window that sent its conversation away is a viewer, and with no
    /// trace to say it is in a conversation it stands in its list: a row of
    /// its own, `claude agents`, beside the conversation's.
    func testAWindowThatBecameAViewerIsAViewerRow() async throws {
        let window = Self.process(pid: 4_100, startedSecondsAgo: 86_400, tty: "ttys004")
        let job = Self.process(pid: 4_200, startedSecondsAgo: 3_600, tty: "ttys023")
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[window, job]]
        )
        defer { fixture.remove() }
        fixture.argumentClassifier = BackgroundSessionClassifier(pid: 4_200)
        fixture.sessionMetadataByPID = [
            4_100: AgentSessionMetadata(
                name: "TT-2375", reportedState: .working,
                sessionIDs: ["window-session"], shownJobID: "a1b2c3d4"
            ),
            4_200: AgentSessionMetadata(
                name: "TT-2375", reportedState: .waitingInput,
                sessionIDs: ["conversation-1"], jobID: "a1b2c3d4"
            ),
        ]
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()

        let published = await running.daemon.shared.snapshot()
        let snapshot = try XCTUnwrap(published)
        XCTAssertEqual(snapshot.agents.map(\.pid), [4_200])
        XCTAssertEqual(snapshot.viewers, [ViewerSession(
            id: "viewer-claude-\(getuid())-4100-\(window.identity.startTime)",
            name: "claude agents",
            pid: 4_100,
            startedAt: window.identity.startDate,
            tty: "ttys004",
            cwd: "/private/tt-2375",
            cwdBasename: "tt-2375",
            inConversation: false
        )])
        await running.runtime.shutdown()
    }

    /// A viewer started under `c2` says so, as a session row does: the owner's
    /// word of 2026-10-21, «да, напиши на ряду», asked whose `claude agents`
    /// it is.
    func testAViewerSaysTheLoginItWasStartedWith() async throws {
        let window = Self.process(pid: 4_100, startedSecondsAgo: 86_400, tty: "ttys004")
        let job = Self.process(pid: 4_200, startedSecondsAgo: 3_600, tty: "ttys023")
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[window, job]]
        )
        defer { fixture.remove() }
        fixture.argumentClassifier = BackgroundSessionClassifier(pid: 4_200)
        fixture.argumentReader = LoginArgumentReader(logins: [
            4_100: ClaudeLogin(storage: "/private/home/.claude-auth-2"),
        ])
        fixture.sessionMetadataByPID = [
            4_100: AgentSessionMetadata(
                name: "TT-2375", reportedState: .working,
                sessionIDs: ["window-session"], shownJobID: "a1b2c3d4"
            ),
            4_200: AgentSessionMetadata(
                name: "TT-2375", reportedState: .waitingInput,
                sessionIDs: ["conversation-1"], jobID: "a1b2c3d4"
            ),
        ]
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()

        let published = await running.daemon.shared.snapshot()
        let snapshot = try XCTUnwrap(published)
        XCTAssertEqual(snapshot.viewers.map(\.pid), [4_100])
        XCTAssertEqual(snapshot.viewers.map(\.accountSlot), ["c2"])
        await running.runtime.shutdown()
    }

    /// Ctrl+Z in its tab stops the viewer, and the snapshot says so: the
    /// panel shows the word, and nothing else about the row changes.
    func testAStoppedViewerTravelsStopped() async throws {
        let window = Self.process(pid: 4_100, startedSecondsAgo: 86_400, tty: "ttys004", stopped: true)
        let job = Self.process(pid: 4_200, startedSecondsAgo: 3_600, tty: "ttys023")
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[window, job]]
        )
        defer { fixture.remove() }
        fixture.argumentClassifier = BackgroundSessionClassifier(pid: 4_200)
        fixture.sessionMetadataByPID = [
            4_100: AgentSessionMetadata(
                name: "TT-2375", reportedState: .working,
                sessionIDs: ["window-session"], shownJobID: "a1b2c3d4"
            ),
            4_200: AgentSessionMetadata(
                name: "TT-2375", reportedState: .waitingInput,
                sessionIDs: ["conversation-1"], jobID: "a1b2c3d4"
            ),
        ]
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()

        let published = await running.daemon.shared.snapshot()
        let snapshot = try XCTUnwrap(published)
        XCTAssertEqual(snapshot.viewers.map(\.pid), [4_100])
        XCTAssertEqual(snapshot.viewers.map(\.stopped), [true])
        await running.runtime.shutdown()
    }
}

/// A background session is started as the path of the version file, which
/// says nothing to tell it from a tool; its own file does.
private struct BackgroundSessionClassifier: EphemeralArgumentClassifying {
    let pid: pid_t

    func classify(
        identity: ProcessIdentity,
        resolvedExecutablePath: String
    ) throws -> EphemeralArgumentVerdict? {
        EphemeralArgumentVerdict(vendor: nil, invocation: identity.pid == pid ? .tool : .session)
    }
}

/// The environment each process was started with, as far as the login goes.
private struct LoginArgumentReader: EphemeralArgumentReading {
    let logins: [Int32: ClaudeLogin]

    func arguments(of identity: ProcessIdentity) throws -> EphemeralArguments {
        EphemeralArguments(login: logins[identity.pid] ?? .unnamed)
    }
}

private extension DaemonFixture {
    func savedSettings() throws -> Settings {
        try JSONDecoder().decode(
            Settings.self,
            from: Data(contentsOf: root.appendingPathComponent("settings.json"))
        )
    }
}

/// The wire spelling, which the panel reads and the shared fixture holds.
final class UnloadedSessionWireTests: XCTestCase {
    func testItTravelsUnderTheNamesThePanelReads() throws {
        let wire = try ProtocolCodec.encodeDomain(Snapshot(
            capturedAt: Date(timeIntervalSince1970: 1_792_034_200),
            host: try HostSample(
                capturedAt: Date(timeIntervalSince1970: 1_792_034_200),
                cpuPercent: MachineCPUShare(percent: 0),
                memoryUsedBytes: 1,
                memoryTotalBytes: 2
            ),
            agents: [],
            incidents: [],
            settings: Settings(sleepMode: .off),
            unloadedSessions: [UnloadedSession(
                id: "job-claude-501-bb0b8993",
                jobId: "bb0b8993",
                name: "dartboard",
                cwd: "~/development/my/dartboard",
                cwdBasename: "dartboard",
                jobState: "done",
                unloadedAt: Date(timeIntervalSince1970: 1_792_034_122.246),
                accountSlot: "c1",
                cliVersion: "2.1.312"
            )],
            trackerWorkflowMark: 0, trackerDirectoryMark: 0
        ))

        guard case let .array(rows)? = wire["unloaded_sessions"], case let .object(row)? = rows.first else {
            return XCTFail("no unloaded_sessions on the wire")
        }
        XCTAssertEqual(
            Set(row.keys),
            [
                "id", "vendor", "job_id", "name", "cwd", "cwd_basename", "job_state", "unloaded_at", "account_slot",
                "cli_version",
            ]
        )
        XCTAssertEqual(row["job_id"], .string("bb0b8993"))
        XCTAssertEqual(row["cli_version"], .string("2.1.312"))
        XCTAssertEqual(row["account_slot"], .string("c1"))
        XCTAssertEqual(row["unloaded_at"], .string("2026-10-15T03:15:22.246Z"))
        let back = try ProtocolCodec.decodeDomain(Snapshot.self, from: wire)
        XCTAssertEqual(back.unloadedSessions.first?.jobId, "bb0b8993")
    }

    /// A helper that predates the list sends none, and that is a panel with no
    /// such rows rather than a snapshot that cannot be read.
    func testAHelperThatSendsNoneHasNone() throws {
        var wire = try ProtocolCodec.encodeDomain(Snapshot(
            capturedAt: Date(timeIntervalSince1970: 1_792_034_200),
            host: try HostSample(
                capturedAt: Date(timeIntervalSince1970: 1_792_034_200),
                cpuPercent: MachineCPUShare(percent: 0),
                memoryUsedBytes: 1,
                memoryTotalBytes: 2
            ),
            agents: [],
            incidents: [],
            settings: Settings(sleepMode: .off),
            trackerWorkflowMark: 0, trackerDirectoryMark: 0
        ))
        wire.removeValue(forKey: "unloaded_sessions")

        XCTAssertEqual(try ProtocolCodec.decodeDomain(Snapshot.self, from: wire).unloadedSessions, [])
    }
}

/// The wire spelling of a viewer's row.
final class ViewerSessionWireTests: XCTestCase {
    private func snapshot(viewers: [ViewerSession]) throws -> Snapshot {
        Snapshot(
            capturedAt: Date(timeIntervalSince1970: 1_792_034_200),
            host: try HostSample(
                capturedAt: Date(timeIntervalSince1970: 1_792_034_200),
                cpuPercent: MachineCPUShare(percent: 0),
                memoryUsedBytes: 1,
                memoryTotalBytes: 2
            ),
            agents: [],
            incidents: [],
            settings: Settings(sleepMode: .off),
            viewers: viewers,
            trackerWorkflowMark: 0, trackerDirectoryMark: 0
        )
    }

    func testItTravelsUnderTheNamesThePanelReads() throws {
        let wire = try ProtocolCodec.encodeDomain(snapshot(viewers: [ViewerSession(
            id: "viewer-claude-501-51840-1792034400000000",
            name: "claude agents",
            pid: 51_840,
            startedAt: Date(timeIntervalSince1970: 1_792_034_400),
            tty: "ttys012",
            ttyLeader: 51_102,
            cwd: "~/development/my/saqlume",
            cwdBasename: "saqlume",
            inConversation: true,
            stopped: true,
            accountSlot: "c2"
        )]))

        guard case let .array(rows)? = wire["viewers"], case let .object(row)? = rows.first else {
            return XCTFail("no viewers on the wire")
        }
        XCTAssertEqual(
            Set(row.keys),
            [
                "id", "vendor", "name", "pid", "started_at", "tty", "tty_leader", "cwd", "cwd_basename",
                "in_conversation", "stopped", "account_slot",
            ]
        )
        XCTAssertEqual(row["in_conversation"], .bool(true))
        XCTAssertEqual(row["stopped"], .bool(true))
        XCTAssertEqual(row["account_slot"], .string("c2"))
        let back = try ProtocolCodec.decodeDomain(Snapshot.self, from: wire)
        XCTAssertEqual(back.viewers.first?.name, "claude agents")
    }

    /// A helper that predates the list sends none, and that is a panel with no
    /// such rows rather than a snapshot that cannot be read.
    func testAHelperThatSendsNoneHasNone() throws {
        var wire = try ProtocolCodec.encodeDomain(snapshot(viewers: []))
        wire.removeValue(forKey: "viewers")

        XCTAssertEqual(try ProtocolCodec.decodeDomain(Snapshot.self, from: wire).viewers, [])
    }
}

/// The two-cycle rule on its own.
final class UnloadedJobWatchTests: XCTestCase {
    private let job = ClaudeJob(
        id: "bb0b8993", name: "dartboard", cwd: "/private/dartboard",
        state: "done", updatedAt: nil, sessionID: "conversation-1"
    )

    func testAJobIsUnloadedOnTheSecondCycleNobodyNamesIt() {
        var watch = UnloadedJobWatch()

        XCTAssertEqual(watch.unloaded(jobs: [job], named: [], conversations: []), [])
        XCTAssertEqual(watch.unloaded(jobs: [job], named: [], conversations: []), [job])
        XCTAssertEqual(watch.unloaded(jobs: [job], named: [], conversations: []), [job])
    }

    /// A job a spare took for a cycle and let go starts counting again, so an
    /// unrecognised cycle between two named ones never draws a row.
    func testANamedCycleStartsTheCountAgain() {
        var watch = UnloadedJobWatch()

        _ = watch.unloaded(jobs: [job], named: [], conversations: [])
        XCTAssertEqual(watch.unloaded(jobs: [job], named: ["bb0b8993"], conversations: []), [])
        XCTAssertEqual(watch.unloaded(jobs: [job], named: [], conversations: []), [])
        XCTAssertEqual(watch.unloaded(jobs: [job], named: [], conversations: []), [job])
    }

    func testAJobWhoseConversationALiveRowCarriesIsNotUnloaded() {
        var watch = UnloadedJobWatch()

        for _ in 0..<3 {
            XCTAssertEqual(watch.unloaded(jobs: [job], named: [], conversations: ["conversation-1"]), [])
        }
    }

    /// The row the tracker still holds for a process that just left carries
    /// the conversation for that one cycle, and the job's row stands the cycle
    /// it goes: the conversation is never without a row.
    func testTheJobsRowStandsTheCycleTheHeldRowGoes() {
        var watch = UnloadedJobWatch()

        XCTAssertEqual(watch.unloaded(jobs: [job], named: ["bb0b8993"], conversations: ["conversation-1"]), [])
        XCTAssertEqual(watch.unloaded(jobs: [job], named: [], conversations: ["conversation-1"]), [])
        XCTAssertEqual(watch.unloaded(jobs: [job], named: [], conversations: []), [job])
    }

    /// A row that closed on the session's own word is not held for a cycle,
    /// so its job is unloaded the cycle it closes and stays so.
    func testAJobWhoseRowEndedOnItsWordIsUnloadedAtOnce() {
        var watch = UnloadedJobWatch()

        XCTAssertEqual(watch.unloaded(jobs: [job], named: ["bb0b8993"], conversations: ["conversation-1"]), [])
        XCTAssertEqual(watch.unloaded(jobs: [job], named: [], conversations: [], ended: ["bb0b8993"]), [job])
        XCTAssertEqual(watch.unloaded(jobs: [job], named: [], conversations: []), [job])
    }

    /// A spare that takes the conversation the same cycle names the job, and
    /// the job is not unloaded whatever the old row said.
    func testANamedJobIsNotUnloadedByAnEndedRow() {
        var watch = UnloadedJobWatch()

        _ = watch.unloaded(jobs: [job], named: ["bb0b8993"], conversations: [])
        XCTAssertEqual(watch.unloaded(jobs: [job], named: ["bb0b8993"], conversations: [], ended: ["bb0b8993"]), [])
    }
}
