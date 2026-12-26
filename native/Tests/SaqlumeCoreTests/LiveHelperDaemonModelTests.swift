import Foundation
import XCTest
@testable import SaqlumeCore

/// The model a session's hooks name goes on its row as the session's own
/// word, over its command line and the vendor's setting, and stays until a
/// hook names another — only a word said since the row's process took the
/// conversation. Task 329, `docs/records/2026-12-14-model-from-hooks-design.md`.
final class LiveHelperDaemonModelTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let session = "8f6c2d1e-5b4a-4c3d-9e8f-7a6b5c4d3e2f"
    private static let monitoring = Settings(sleepMode: .off, monitoringEnabled: true)

    /// `--model haiku` and then `/model opus`: the card said the command
    /// line's word for the rest of the session. The hook's name goes on the
    /// row at once, out of cycle, and stays through the cycles and through
    /// a hook that names none.
    func testTheModelAHookNamesGoesOnTheRowAndStays() async throws {
        let fixture = try DaemonFixture(
            settings: Self.monitoring,
            processes: [[Self.claudeProcess(pid: 4_242)]],
            sessionMetadata: AgentSessionMetadata(name: nil, reportedState: nil, sessionIDs: [Self.session])
        )
        defer { fixture.remove() }
        fixture.argumentReader = ModelNamedArguments(model: "haiku")
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let before = try await Self.row(running.daemon)
        XCTAssertEqual(before.model, "haiku")
        XCTAssertEqual(before.modelSource, "reported")
        let generation = await Self.generation(running.daemon)

        try await Self.hook("PreToolUse", model: "claude-opus-5-5", at: fixture.clock.now(), to: running.daemon)

        let heard = try await Self.row(running.daemon)
        XCTAssertEqual(heard.model, "claude-opus-5-5")
        XCTAssertEqual(heard.modelSource, "reported")
        let published = await Self.generation(running.daemon)
        XCTAssertEqual(published, generation + 1, "the change goes out of cycle")

        fixture.clock.advance(by: 5)
        try await Self.hook("UserPromptSubmit", model: nil, at: fixture.clock.now(), to: running.daemon)
        await running.daemon.runSamplingCycle()
        let after = try await Self.row(running.daemon)
        XCTAssertEqual(after.model, "claude-opus-5-5", "a hook naming none takes nothing away")

        fixture.clock.advance(by: 5)
        try await Self.hook("Stop", model: "claude-haiku-5-5", at: fixture.clock.now(), to: running.daemon)
        await running.daemon.runSamplingCycle()
        let again = try await Self.row(running.daemon)
        XCTAssertEqual(again.model, "claude-haiku-5-5")
        await running.runtime.shutdown()
    }

    /// The vendor's setting is the weaker word: a hook's name stands over
    /// it as the session's own.
    func testTheHooksModelStandsOverTheVendorsSetting() async throws {
        let fixture = try DaemonFixture(
            settings: Self.monitoring,
            processes: [[Self.claudeProcess(pid: 4_242)]],
            sessionMetadata: AgentSessionMetadata(name: nil, reportedState: nil, sessionIDs: [Self.session])
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let before = try await Self.row(running.daemon)
        XCTAssertNotEqual(before.modelSource, "reported")

        try await Self.hook("PostToolUse", model: "claude-sonnet-5-5", at: fixture.clock.now(), to: running.daemon)
        await running.daemon.runSamplingCycle()

        let row = try await Self.row(running.daemon)
        XCTAssertEqual(row.model, "claude-sonnet-5-5")
        XCTAssertEqual(row.modelSource, "reported")
        await running.runtime.shutdown()
    }

    /// `claude --resume` of a conversation whose last run switched models:
    /// the word the conversation said before this process began is that
    /// run's, and the row keeps its command line (the judge of the design's
    /// first round).
    func testAModelNamedBeforeTheProcessBeganIsAPastRuns() async throws {
        let fixture = try DaemonFixture(
            settings: Self.monitoring,
            processes: [[Self.claudeProcess(pid: 4_242)]],
            sessionMetadata: AgentSessionMetadata(name: nil, reportedState: nil, sessionIDs: [Self.session])
        )
        defer { fixture.remove() }
        fixture.argumentReader = ModelNamedArguments(model: "sonnet")
        let running = try await fixture.start()

        try await Self.hook(
            "Stop", model: "claude-haiku-5-5", at: Self.now.addingTimeInterval(-700), to: running.daemon)
        await running.daemon.runSamplingCycle()

        let row = try await Self.row(running.daemon)
        XCTAssertEqual(row.model, "sonnet")
        await running.runtime.shutdown()
    }

    /// A spare process Claude Code's supervisor keeps warm takes a job it
    /// wakes long after it began, and its file names the minute it took it:
    /// a word between the two is the job's past run's (the judge of the
    /// design's second round).
    func testASpareProcessTakesNoModelNamedBeforeItTookTheJob() async throws {
        let took = Self.now.addingTimeInterval(-60)
        var metadata = AgentSessionMetadata(name: nil, reportedState: nil, sessionIDs: [Self.session])
        metadata.takenAt = took
        let fixture = try DaemonFixture(
            settings: Self.monitoring,
            processes: [[Self.claudeProcess(pid: 4_242)]],
            sessionMetadata: metadata
        )
        defer { fixture.remove() }
        let running = try await fixture.start()

        try await Self.hook(
            "Stop", model: "claude-haiku-5-5", at: took.addingTimeInterval(-120), to: running.daemon)
        await running.daemon.runSamplingCycle()
        let before = try await Self.row(running.daemon)
        XCTAssertNotEqual(before.model, "claude-haiku-5-5")

        try await Self.hook("PreToolUse", model: "claude-opus-5-5", at: took.addingTimeInterval(30), to: running.daemon)
        await running.daemon.runSamplingCycle()
        let after = try await Self.row(running.daemon)
        XCTAssertEqual(after.model, "claude-opus-5-5")
        XCTAssertEqual(after.modelSource, "reported")
        await running.runtime.shutdown()
    }

    /// The file of a spare process names the minute it took its job as its
    /// start, beside the start of the process itself: that minute is when
    /// the conversation was taken. A process that began with its
    /// conversation took it at its start, and says no such minute.
    func testTheFileOfASpareProcessSaysWhenItTookTheJob() throws {
        let began = Self.now.addingTimeInterval(-86_400)
        let identity = ProcessIdentity(
            pid: 4_242, startTime: UInt64(began.timeIntervalSince1970 * 1_000_000), uid: getuid())
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        func file(startedAt: Date) throws -> Data {
            try JSONSerialization.data(withJSONObject: [
                "pid": 4_242, "sessionId": Self.session,
                "startedAt": startedAt.timeIntervalSince1970 * 1_000,
                "procStart": formatter.string(from: began),
            ])
        }

        let spare = DarwinAgentSessionMetadataReader.metadata(in: try file(startedAt: Self.now), matching: identity)
        XCTAssertEqual(spare?.takenAt, Self.now)
        let own = DarwinAgentSessionMetadataReader.metadata(in: try file(startedAt: began), matching: identity)
        XCTAssertNotNil(own)
        XCTAssertNil(own?.takenAt)
    }

    /// codex names its model on nearly every event, and the row of its
    /// thread shows it.
    func testACodexRowShowsTheModelItsThreadNamed() async throws {
        let thread = "019b2c3d-4e5f-7a6b-8c7d-9e0f1a2b3c4d"
        let fixture = try DaemonFixture(
            settings: Self.monitoring,
            processes: [[Self.codexProcess(pid: 6_363)]],
            sessionMetadata: AgentSessionMetadata(name: "codex", reportedState: nil, sessionIDs: [thread])
        )
        defer { fixture.remove() }
        let running = try await fixture.start()

        try await Self.hook(
            "UserPromptSubmit", vendor: .codex, session: thread, model: "gpt-5.5",
            at: fixture.clock.now(), to: running.daemon)
        await running.daemon.runSamplingCycle()

        let row = try await Self.row(running.daemon)
        XCTAssertEqual(row.vendor, .codex)
        XCTAssertEqual(row.model, "gpt-5.5")
        XCTAssertEqual(row.modelSource, "reported")
        await running.runtime.shutdown()
    }

    /// After `/new` a window onto codex's shared server shows a thread no
    /// turn has named yet, while its row may still be on the thread before:
    /// that thread's model is not said to be the new one's.
    func testANewThreadShowsNoModelOfTheOldOne() async throws {
        let old = "019b2c3d-4e5f-7a6b-8c7d-9e0f1a2b3c4d"
        let new = "019b2c3d-4e5f-7a6b-8c7d-9e0f1a2b3c4e"
        let window: Int32 = 8_998
        let fixture = try DaemonFixture(
            settings: Self.monitoring,
            processes: [[Self.codexProcess(pid: window, age: 100), Self.codexProcess(pid: 8_999, age: 500)]]
        )
        defer { fixture.remove() }
        let arguments = ModelSharedServerArguments(server: 8_999)
        fixture.argumentClassifier = SubcommandArgumentClassifier(reader: arguments)
        fixture.argumentReader = arguments
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: nil, reportedState: nil, sessionIDs: [], sessionsKeptElsewhere: true),
            pid: window)
        let oldThread = LoadedAgentThread(
            id: old, cwd: "/private/saqlume", loadedAt: Self.now.addingTimeInterval(-97), name: "old")
        fixture.sessionMetadataNow.set(loaded: [oldThread])
        let running = try await fixture.start()
        try await Self.hook(
            "UserPromptSubmit", vendor: .codex, session: old, model: "gpt-5.5",
            at: fixture.clock.now(), to: running.daemon)
        await running.daemon.runSamplingCycle()
        let before = await running.daemon.shared.snapshot()?.agents.first { $0.pid == window }
        XCTAssertEqual(before?.conversationId, old)
        XCTAssertEqual(before?.model, "gpt-5.5")

        fixture.clock.advance(by: 5)
        fixture.sessionMetadataNow.set(loaded: [
            oldThread,
            LoadedAgentThread(id: new, cwd: nil, loadedAt: Self.now.addingTimeInterval(5), name: nil),
        ])
        await running.daemon.runSamplingCycle()
        let moved = await running.daemon.shared.snapshot()?.agents.first { $0.pid == window }
        await running.runtime.shutdown()
        XCTAssertNotNil(moved)
        XCTAssertNotEqual(moved?.model, "gpt-5.5", "the old thread's model")
    }

    /// codex's shared server is no session's orphan, whoever claimed it before
    /// (task 535): idle it is not in the list of processes, busy it stands
    /// there with no session, says why it is never stopped, and its claim is
    /// let go of. Three cycles, for a list composed anew each time.
    func testTheSharedServerASessionClaimedIsAProcessOfItsOwn() async throws {
        let window = Self.codexProcess(pid: 8_998, age: 100)
        let idle = Self.codexProcess(pid: 8_999, age: 500)
        let busy = Self.codexProcess(pid: 8_999, age: 500, percent: 5)
        let fixture = try DaemonFixture(
            settings: Self.monitoring, processes: [[window, idle], [window, busy]])
        defer { fixture.remove() }
        let arguments = ModelSharedServerArguments(server: 8_999)
        fixture.argumentClassifier = SubcommandArgumentClassifier(reader: arguments)
        fixture.argumentReader = arguments
        let running = try await fixture.start()
        await running.daemon.claim(idle.identity, for: "session-a")

        await running.daemon.runSamplingCycle()
        let quiet = await running.daemon.shared.snapshot()
        XCTAssertEqual(try XCTUnwrap(quiet).topConsumers.map(\.pid), [])
        for _ in 0..<3 {
            fixture.clock.advance(by: 5)
            await running.daemon.runSamplingCycle()
            let snapshot = await running.daemon.shared.snapshot()
            let rows = try XCTUnwrap(snapshot).topConsumers
            XCTAssertEqual(rows.map(\.pid), [8_999])
            XCTAssertNil(rows.first?.orphaned)
            XCTAssertNil(rows.first?.sessionID)
            XCTAssertEqual(rows.first?.stopProtection, "service")
        }
        let claimed = await running.daemon.descendantMembership.count
        XCTAssertEqual(claimed, 0)
        await running.runtime.shutdown()
    }

    // MARK: - Helpers

    private static func hook(
        _ event: String, vendor: AgentVendor = .claude, session: String = LiveHelperDaemonModelTests.session,
        model: String?, at moment: Date, to daemon: LiveHelperDaemon
    ) async throws {
        let hook = HookEvent(
            vendor: vendor, event: event, sessionID: session, cwdBasename: "saqlume", timestamp: moment,
            model: model)
        _ = try await daemon.handle(HelperRouteRequest.decode(
            kind: .hookEvent, payload: ProtocolCodec.encodeDomain(hook)))
    }

    private static func row(_ daemon: LiveHelperDaemon) async throws -> AgentSession {
        let rows = await daemon.shared.snapshot()?.agents ?? []
        XCTAssertEqual(rows.count, 1)
        return try XCTUnwrap(rows.first)
    }

    private static func generation(_ daemon: LiveHelperDaemon) async -> UInt64 {
        await daemon.shared.numberedSnapshot()?.generation ?? 0
    }

    private static func codexProcess(pid: Int32, age: TimeInterval = 600, percent: Double = 0) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(
                pid: pid, startTime: UInt64(now.addingTimeInterval(-age).timeIntervalSince1970 * 1_000_000),
                uid: getuid()),
            parentPID: 1,
            resolvedExecutablePath: "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex",
            cwd: "/private/saqlume",
            cpuPercent: MachineCPUShare(percent: percent),
            residentBytes: 1_024,
            basename: "codex"
        )
    }

    private static func claudeProcess(pid: Int32) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(
                pid: pid, startTime: UInt64(now.addingTimeInterval(-600).timeIntervalSince1970 * 1_000_000),
                uid: getuid()),
            parentPID: 1,
            resolvedExecutablePath: "/private/home/.local/share/claude/versions/2.1.346",
            cwd: "/private/saqlume",
            cpuPercent: MachineCPUShare(percent: 0),
            residentBytes: 1_024,
            basename: "claude"
        )
    }
}

/// codex's shared server, known by its command line.
private struct ModelSharedServerArguments: EphemeralArgumentReading {
    let server: Int32

    func arguments(of identity: ProcessIdentity) throws -> EphemeralArguments {
        identity.pid == server ? EphemeralArguments(first: "app-server", second: "daemon") : EphemeralArguments()
    }
}

/// A command line that names its model.
private struct ModelNamedArguments: EphemeralArgumentReading {
    let model: String

    func arguments(of identity: ProcessIdentity) throws -> EphemeralArguments {
        EphemeralArguments(model: model)
    }
}

private extension LiveHelperDaemon {
    /// A claim as a helper before task 535 wrote it down.
    func claim(_ process: ProcessIdentity, for session: String) {
        descendantMembership.remember(sessionID: session, label: "codex", descendants: [process])
    }
}
