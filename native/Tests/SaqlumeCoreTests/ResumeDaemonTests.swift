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

/// A session an error stopped goes on by itself (task 642), through the
/// helper: what it hears, whom it asks, and what it asks of the window.
/// When a session is told is `ResumeBookTests`'.
final class ResumeDaemonTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let conversation = "0b6c1f0e-3a7d-4c2e-9f10-1a2b3c4d5e70"
    private static let job = "a1b2c3d4"
    private static let lost = "API Error: Connection lost mid-response."
    private static let limit = "You've hit your session limit · resets 8pm (UTC)"

    private var fixture: DaemonFixture!
    private var running: RunningDaemon!
    private var window: FixtureWindow!
    private var vendor = AgentVendor.claude

    override func tearDown() async throws {
        await window?.close()
        await running?.runtime.shutdown()
        fixture?.remove()
    }

    func testASessionGoesOnOnceTheServerAnswers() async throws {
        try await start()
        try await fails("server_error", Self.lost)
        try await cycle(after: 6)
        XCTAssertEqual(fixture.resumeServers.asked, ["claude"])
        var calls = await window.calls
        XCTAssertEqual(calls, [])

        fixture.resumeServers.answer(for: "claude")
        try await cycle(after: 20)
        try await cycle(after: 1)
        calls = await window.calls
        XCTAssertEqual(calls.map(\.name), ["session_go_on"])
        XCTAssertEqual(calls.first?.arguments["holder"], .string("claude \(Self.conversation)"))
        XCTAssertEqual(
            calls.first?.arguments["text"],
            .string("Saqlume: the connection is back. Go on from where you stopped."))
        guard case .string? = calls.first?.arguments["episode"] else { return XCTFail("\(calls)") }

        // Its own words begin the turn; it is not told again.
        try await hook("UserPromptSubmit", prompt: "Saqlume: the connection is back.")
        try await cycle(after: 200)
        try await hook("Stop")
        try await cycle(after: 200)
        let after = await window.calls
        XCTAssertEqual(after.count, 1)
        let left = await running.daemon.resumeState.book?.saved.entries
        XCTAssertEqual(left, [:])
    }

    func testNobodyIsToldWhileItIsOff() async throws {
        try await start(on: false)
        fixture.resumeServers.answer(for: "claude")
        try await fails("server_error", Self.lost)
        for _ in 0..<5 { try await cycle(after: 60) }
        // Turned on later, an error from before is left alone.
        try await turn(on: true)
        for _ in 0..<5 { try await cycle(after: 60) }
        let calls = await window.calls
        XCTAssertEqual(calls, [])
        XCTAssertEqual(fixture.resumeServers.asked, [])
    }

    /// Turned off while it waits, it calls at once and is told nothing.
    func testTurnedOffItWaitsNoMore() async throws {
        try await start()
        try await fails("server_error", Self.lost)
        try await cycle(after: 1)
        try await turn(on: false)
        let row = await running.daemon.shared.snapshot()?.agents.first
        XCTAssertNil(try XCTUnwrap(row).resuming)
        let left = await running.daemon.resumeState.book?.saved.entries
        XCTAssertEqual(left, [:])
        fixture.resumeServers.answer(for: "claude")
        for _ in 0..<5 { try await cycle(after: 60) }
        let calls = await window.calls
        XCTAssertEqual(calls, [])
    }

    func testTheOwnersMessageEndsTheWait() async throws {
        try await start()
        try await fails("server_error", Self.lost)
        try await cycle(after: 1)
        try await hook("UserPromptSubmit", prompt: "попробуй ещё раз")
        try await hook("Interrupt")
        fixture.resumeServers.answer(for: "claude")
        for _ in 0..<5 { try await cycle(after: 60) }
        let calls = await window.calls
        XCTAssertEqual(calls, [])
    }

    /// An error of a subagent, and one nobody sees the end of.
    func testOtherErrorsAreNotWaitedFor() async throws {
        try await start()
        fixture.resumeServers.answer(for: "claude")
        try await hook("StopFailure", failure: "server_error", text: Self.lost, subagent: "a1")
        try await fails("invalid_request", "API Error: 400 prompt is too long")
        for _ in 0..<5 { try await cycle(after: 60) }
        let calls = await window.calls
        XCTAssertEqual(calls, [])
    }

    /// When the limit resets is in the error's record in the conversation.
    func testALimitIsWaitedForTillTheResetItsRecordNames() async throws {
        try await start()
        let resets = Self.now.addingTimeInterval(7_200)
        let transcript = fixture.root.appendingPathComponent("conversation.jsonl")
        let line = #"{"type":"assistant","isApiErrorMessage":true,"timestamp":"\#(ProtocolCodec.wireMoment(fixture.clock.now()))","quotaLimits":{"status":"rejected","resetsAt":\#(Int(resets.timeIntervalSince1970))}}"#
        try (line + "\n").write(to: transcript, atomically: true, encoding: .utf8)
        fixture.claudeJobs.set(files: [Self.job: transcript])
        try await fails("rate_limit", Self.limit)
        try await cycle(after: 1)
        let entry = await running.daemon.resumeState.book?.entry("claude \(Self.conversation)")
        XCTAssertEqual(entry?.resetsAt, resets)

        try await cycle(after: 7_140)
        var calls = await window.calls
        XCTAssertEqual(calls, [], "told before the reset")
        try await cycle(after: 200)
        try await cycle(after: 1)
        calls = await window.calls
        XCTAssertEqual(
            calls.map { $0.arguments["text"] },
            [.string("Saqlume: the limit has reset. Go on from where you stopped.")])
    }

    func testACodexThreadGoesOnToo() async throws {
        vendor = .codex
        try await start()
        fixture.resumeServers.answer(for: "codex")
        try await hook("UserPromptSubmit", prompt: "собери")
        fixture.clock.advance(by: 5)
        fixture.codexTurnFailures.failed(
            "stream disconnected", at: fixture.clock.now(), threadID: Self.conversation,
            info: CodexErrorInfo(kind: "response_stream_disconnected"))
        for _ in 0..<4 { try await cycle(after: 10) }
        let calls = await window.calls
        XCTAssertEqual(calls.map(\.name), ["session_go_on"])
        XCTAssertEqual(calls.first?.arguments["holder"], .string("codex \(Self.conversation)"))
    }

    /// The window that could not is asked again a minute later.
    func testAWindowThatRefusesIsAskedAgain() async throws {
        try await start(refusing: true)
        fixture.resumeServers.answer(for: "claude")
        try await fails("server_error", Self.lost)
        try await cycle(after: 6)
        try await cycle(after: 1)
        try await cycle(after: 20)
        var calls = await window.calls
        XCTAssertEqual(calls.count, 1)
        try await cycle(after: 61)
        calls = await window.calls
        XCTAssertEqual(calls.count, 2)
    }

    /// Asleep, nobody is told; a minute after it woke, they are.
    func testTheMacsSleepIsWaitedOut() async throws {
        try await start()
        try await fails("server_error", Self.lost)
        fixture.resumeServers.answer(for: "claude")
        fixture.clock.sleep(for: 3_600)
        try await cycle(after: 1)
        try await cycle(after: 20)
        var calls = await window.calls
        XCTAssertEqual(calls, [])
        try await cycle(after: 45)
        try await cycle(after: 1)
        calls = await window.calls
        XCTAssertEqual(calls.count, 1)
    }

    /// The words are on disk as sent before the window is asked, so a
    /// helper started anew does not say them twice.
    func testAWaitIsKeptOnDisk() async throws {
        try await start()
        try await fails("server_error", Self.lost)
        try await cycle(after: 1)
        let folder = try await running.daemon.requireFoundation().paths.baseDirectory
        var saved = try XCTUnwrap(try ResumeFile(folder: folder).read())
        XCTAssertEqual(saved.entries["claude \(Self.conversation)"]?.phase, .armed)
        fixture.resumeServers.answer(for: "claude")
        try await cycle(after: 20)
        try await cycle(after: 1)
        saved = try XCTUnwrap(try ResumeFile(folder: folder).read())
        XCTAssertEqual(saved.entries["claude \(Self.conversation)"]?.phase, .sent)
    }

    /// A child or a session of another terminal is not told.
    func testASessionThatIsNotSaqlumesIsNotTold() async throws {
        try await start(own: false)
        fixture.resumeServers.answer(for: "claude")
        try await fails("server_error", Self.lost)
        for _ in 0..<5 { try await cycle(after: 60) }
        let calls = await window.calls
        XCTAssertEqual(calls, [])
    }

    /// The row says at once that it goes on by itself, and no more once the
    /// turn begins; a question on its screen calls all the same.
    func testTheRowSaysWhatItWaitsFor() async throws {
        try await start()
        func mark() async -> ResumeMark? { await running.daemon.shared.snapshot()?.agents.first?.resuming }
        var said = await mark()
        XCTAssertNil(said)
        try await fails("server_error", Self.lost)
        try await cycle(after: 1)
        said = await mark()
        XCTAssertEqual(said?.why, "connection")
        let row = await running.daemon.shared.snapshot()?.agents.first
        XCTAssertEqual(row?.turnFailure, "server_error")
        let marks = try ["claude \(Self.conversation)": XCTUnwrap(said)]
        XCTAssertNotNil(row?.marked(reviewing: [], resuming: marks).resuming)
        XCTAssertNil(row?.marked(reviewing: []).resuming)

        fixture.resumeServers.answer(for: "claude")
        for _ in 0..<2 { try await cycle(after: 10) }
        said = await mark()
        XCTAssertEqual(said?.why, "connection", "its words went, no turn yet")
        try await hook("UserPromptSubmit", prompt: "Saqlume: the connection is back.")
        try await cycle(after: 1)
        said = await mark()
        XCTAssertNil(said)
    }

    func testAnUnloadedRowSaysItToo() {
        let mark = ResumeMark(episode: "e", why: "limit")
        func row(_ vendor: AgentVendor, thread: String?, conversation: String?) -> UnloadedSession {
            UnloadedSession(
                id: "a", vendor: vendor, jobId: "a", threadId: thread, conversationId: conversation, name: nil,
                cwd: "/p", cwdBasename: "p", jobState: "done", unloadedAt: Self.now, own: false)
        }
        let marks = ["claude one": mark, "codex two": mark]
        XCTAssertEqual(row(.claude, thread: nil, conversation: "ONE").marked(changes: [:], resuming: marks).resuming, mark)
        let codex = row(.codex, thread: "two", conversation: nil).marked(changes: [:], resuming: marks)
        XCTAssertEqual(codex.resuming, mark)
        XCTAssertEqual(codex.with(own: true).resuming, mark)
        XCTAssertNil(row(.codex, thread: "one", conversation: nil).marked(changes: [:], resuming: marks).resuming)
    }

    func testTheWordsAreInTheWindowsLanguage() {
        XCTAssertEqual(
            LiveHelperDaemon.resumeWords(.limit, in: .ru),
            "лимит сбросился. Продолжи с того места, где остановилась.")
        XCTAssertEqual(
            LiveHelperDaemon.resumeWords(.newLogin, in: .en),
            "the session is under another login. Go on from where you stopped.")
    }

    // MARK: - Parts

    private func start(on: Bool = true, own: Bool = true, refusing: Bool = false) async throws {
        let codex = vendor == .codex
        let agent = ProcessSnapshot(
            identity: ProcessIdentity(
                pid: 4_242, startTime: UInt64((Self.now.timeIntervalSince1970 - 60) * 1_000_000), uid: getuid()),
            parentPID: 1,
            resolvedExecutablePath: codex
                ? "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex"
                : "/private/home/.local/share/claude/versions/2.1.300",
            cwd: "/private/project", cpuPercent: MachineCPUShare(percent: 0), residentBytes: 1_024,
            basename: codex ? "codex" : "claude")
        fixture = try DaemonFixture(
            clock: FixtureClock(Self.now), settings: Settings(sleepMode: .off, monitoringEnabled: true, language: .en),
            processes: [[agent]], signalsRetireProcesses: false)
        fixture.sessionMetadataByPID[4_242] = AgentSessionMetadata(
            name: "task-642", reportedState: nil, sessionIDs: [Self.conversation], jobID: codex ? nil : Self.job)
        if !codex {
            fixture.claudeJobs.set([ClaudeJob(
                id: Self.job, name: "task-642", cwd: "/private/project", state: "working", updatedAt: Self.now,
                sessionID: Self.conversation)])
        }
        running = try await fixture.start()
        window = try await FixtureWindow.open(on: running.daemon, answering: [:], refusing: refusing)
        try await cycle(after: 1)
        if !on { try await turn(on: false) }
        let drawn = await running.daemon.shared.snapshot()?.agents.first
        let row = try XCTUnwrap(drawn)
        _ = try await running.daemon.handle(.setSessionOwn(.session(row.id), own: own), context: .inProcess)
        try await cycle(after: 1)
    }

    /// As a session does at the owner's word, or the owner in the window.
    private func turn(on: Bool) async throws {
        _ = try await running.daemon.handle(
            .changeSetting(SettingChangeRequest(key: "sessions.go_on_after_errors", value: .bool(on))),
            context: .inProcess)
        try await cycle(after: 1)
    }

    private func fails(_ kind: String, _ text: String) async throws {
        try await hook("UserPromptSubmit", prompt: "собери")
        fixture.clock.advance(by: 5)
        try await hook("StopFailure", failure: kind, text: text)
    }

    private func hook(
        _ event: String, prompt: String? = nil, failure: String? = nil, text: String? = nil,
        subagent: String? = nil
    ) async throws {
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: vendor, event: event, sessionID: Self.conversation, cwdBasename: "project",
            timestamp: fixture.clock.now(), subagentID: subagent, prompt: prompt, failure: failure,
            failureText: text)), context: .inProcess)
    }

    /// A cycle [seconds] later, with what it asked of the servers and the
    /// window answered.
    private func cycle(after seconds: TimeInterval) async throws {
        fixture.clock.advance(by: seconds)
        await running.daemon.runSamplingCycle()
        await running.daemon.settleResumes()
    }
}
