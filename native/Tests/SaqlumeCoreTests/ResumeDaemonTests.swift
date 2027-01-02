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

    /// The review of task 642, finding 2: off and on again before the helper
    /// looks.
    func testTurnedOffAndOnAtOnceItWaitsNoMoreEither() async throws {
        try await start()
        try await fails("server_error", Self.lost)
        try await cycle(after: 1)
        fixture.clock.advance(by: 1)
        for on in [false, true] { try await say(on: on) }
        let left = await running.daemon.resumeState.book?.saved
        XCTAssertEqual(left?.entries, [:])
        XCTAssertEqual(left?.enabledSince, fixture.clock.now())
        fixture.resumeServers.answer(for: "claude")
        for _ in 0..<5 { try await cycle(after: 60) }
        let calls = await window.calls
        XCTAssertEqual(calls, [])
    }

    /// Finding 1: the red stop square on a session that waits.
    func testTheOwnersStopEndsTheWait() async throws {
        try await start()
        try await fails("server_error", Self.lost)
        try await cycle(after: 1)
        _ = try await running.daemon.handle(
            .endSessionWait(vendor: .claude, sessionID: Self.conversation), context: .inProcess)
        let row = await running.daemon.shared.snapshot()?.agents.first
        XCTAssertNil(try XCTUnwrap(row).resuming, "its row says so at once")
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
        try await waitsForTheReset(saying: Self.limit)
    }

    /// Finding 9: the record says it is a limit where the words do not.
    func testARecordWithAResetIsALimitWhateverTheWords() async throws {
        try await waitsForTheReset(saying: "API Error: Request rejected (429)")
    }

    /// Written only after the hook.
    func testARecordReadLateIsALimitToo() async throws {
        try await waitsForTheReset(saying: "API Error: Request rejected (429)", late: true)
    }

    /// The second review, finding 4: a limit of the turn before says nothing
    /// of this one's error.
    func testAnErrorOfTheNextTurnTakesNoResetFromTheRecordBefore() async throws {
        for (kind, text) in [("overloaded", "API Error: Overloaded"), ("rate_limit", "API Error: Request rejected (429)")] {
            try await start()
            fixture.claudeJobs.set(files: [Self.job: try record(resets: Self.now.addingTimeInterval(7_200))])
            try await fails("rate_limit", "You've hit your session limit")
            fixture.clock.advance(by: 20)
            try await hook("UserPromptSubmit", prompt: "продолжи")
            fixture.clock.advance(by: 15)
            try await fails(kind, text)
            try await cycle(after: 1)
            let entry = await running.daemon.resumeState.book?.entry("claude \(Self.conversation)")
            XCTAssertEqual(entry?.cause, .overload, kind)
            XCTAssertNil(entry?.resetsAt, kind)
            try await tearDown()
        }
        try await start()
    }

    private func record(resets: Date) throws -> URL {
        let transcript = fixture.root.appendingPathComponent("conversation.jsonl")
        let line = #"{"type":"assistant","isApiErrorMessage":true,"timestamp":"\#(ProtocolCodec.wireMoment(fixture.clock.now()))","quotaLimits":{"status":"rejected","resetsAt":\#(Int(resets.timeIntervalSince1970))}}"#
        try (line + "\n").write(to: transcript, atomically: true, encoding: .utf8)
        return transcript
    }

    private func waitsForTheReset(saying text: String, late: Bool = false) async throws {
        try await start()
        let resets = Self.now.addingTimeInterval(7_200)
        let transcript = try record(resets: resets)
        if !late { fixture.claudeJobs.set(files: [Self.job: transcript]) }
        try await fails("rate_limit", text)
        if late { fixture.claudeJobs.set(files: [Self.job: transcript]) }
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

    // MARK: - Claude Code's note of the limit (task 666)

    /// hb#121, the night of 2027-01-02: the note ends the turn with no
    /// error, and the background work that ends later wakes the session time
    /// after time.
    func testASessionTheNoteOfTheLimitStoppedGoesOnAfterTheReset() async throws {
        try await start()
        try await hook("UserPromptSubmit", prompt: "переводи")
        try await note("wrap_up")
        try await hook("Stop")
        try await cycle(after: 1)
        for _ in 0..<6 {
            fixture.clock.advance(by: 30)
            try await hook("UserPromptSubmit", notice: true)
            fixture.clock.advance(by: 5)
            try await hook("Stop")
            try await cycle(after: 1)
        }
        try await limits(used: 100, resets: 2_400)
        for _ in 0..<5 { try await cycle(after: 60) }
        var calls = await window.calls
        XCTAssertEqual(calls, [], "the limit has not reset")
        let waits = await running.daemon.shared.snapshot()?.agents.first?.resuming
        XCTAssertEqual(waits?.why, "limit")

        try await limits(used: 0, resets: 20_000)
        try await cycle(after: 1)
        try await cycle(after: 1)
        calls = await window.calls
        XCTAssertEqual(
            calls.map { $0.arguments["text"] },
            [.string("Saqlume: the limit has reset. Go on from where you stopped.")])

        // The note is spent, whether the file says so or not.
        try await hook("UserPromptSubmit", prompt: "Saqlume: the limit has reset.")
        try await cycle(after: 60)
        try await hook("Stop")
        for _ in 0..<5 { try await cycle(after: 60) }
        let after = await window.calls
        XCTAssertEqual(after.count, 1)
    }

    /// hb#126: all was done, and the session said so when asked. It calls,
    /// and is told nothing.
    func testASessionWithNothingLeftIsNotToldToGoOn() async throws {
        try await start()
        try await sets(nil)
        try await hook("UserPromptSubmit", prompt: "переведи главу")
        try await sets(SessionWaitWord(whom: "owner", what: "твою приёмку"))
        try await note("wrap_up")
        // The `Stop` is heard before the guard asks.
        try await hook("Stop")
        let first = try await asks()
        XCTAssertEqual(first, ["ask": .bool(true), "limit": .bool(true)])
        try await hook(HookEvent.stopSentBack)
        try await sets(SessionWaitWord(whom: "owner", what: "твою приёмку"))
        fixture.clock.advance(by: 20)
        try await hook("Stop")
        try await cycle(after: 1)
        let row = await running.daemon.shared.snapshot()?.agents.first
        XCTAssertNil(try XCTUnwrap(row).resuming)
        XCTAssertEqual(row?.waiting?.what, "твою приёмку")
        XCTAssertEqual(row?.attention, SessionAttention.unseen.rawValue)

        // Asked once a note, whatever ends later.
        try await hook("UserPromptSubmit", notice: true)
        fixture.clock.advance(by: 20)
        let second = try await asks()
        XCTAssertNil(second["limit"])
        try await hook("Stop")
        try await cycle(after: 70)
        try await limits(used: 0, resets: 20_000)
        for _ in 0..<5 { try await cycle(after: 60) }
        let calls = await window.calls
        XCTAssertEqual(calls, [])
    }

    /// It said that work is left: the row says the limit and not the owner.
    func testASessionThatSaysItWaitsForTheLimitCallsNobody() async throws {
        try await start()
        try await sets(nil)
        try await hook("UserPromptSubmit", prompt: "переводи")
        try await note("wrap_up")
        try await sets(SessionWaitWord(whom: "limit", what: "вторую группу"))
        let asked = try await asks()
        XCTAssertNil(asked["limit"], "it has said so")
        try await hook("Stop")
        try await cycle(after: 1)
        var row = await running.daemon.shared.snapshot()?.agents.first
        XCTAssertEqual(row?.resuming?.why, "limit")
        XCTAssertNil(row?.waiting)

        // Turned off, it waits for the owner to let it go on.
        try await turn(on: false)
        row = await running.daemon.shared.snapshot()?.agents.first
        XCTAssertNil(try XCTUnwrap(row).resuming)
        XCTAssertEqual(row?.waiting?.for, "owner")
        XCTAssertEqual(row?.waiting?.what, "вторую группу")
    }

    /// The note is let go at the beginning of a turn a line of the window
    /// began, and the turn then writes more than is read at once: 44 MB in
    /// one turn of a conversation of 2026-12-31.
    func testANoteLetGoBeforeALongTurnHoldsNoMore() async throws {
        try await start()
        try await hook("UserPromptSubmit", prompt: "переводи")
        try await note("wrap_up")
        try await hook("Stop")
        try await cycle(after: 1)
        fixture.clock.advance(by: 30)
        try await hook("UserPromptSubmit", prompt: "Saqlume: the review is in.")
        try await note("release")
        try await hook("PostToolUse")
        let transcript = fixture.root.appendingPathComponent("conversation.jsonl")
        let file = try FileHandle(forWritingTo: transcript)
        try file.seekToEnd()
        let line = Data((#"{"type":"assistant","text":""# + String(repeating: "a", count: 1 << 20) + "\"}\n").utf8)
        for _ in 0...DarwinClaudeLimitNotes.mostRead >> 20 { try file.write(contentsOf: line) }
        try file.close()
        fixture.clock.advance(by: 30)
        try await hook("Stop")
        try await cycle(after: 70)
        try await limits(used: 0, resets: 20_000)
        for _ in 0..<2 { try await cycle(after: 1) }
        let calls = await window.calls
        XCTAssertEqual(calls, [])
        let row = await running.daemon.shared.snapshot()?.agents.first
        XCTAssertNil(try XCTUnwrap(row).resuming)
    }

    /// Nobody is asked whom saqlume would not tell to go on, nor one whose
    /// tool has no such word.
    func testOnlyASessionThatWouldGoOnIsAskedOfTheLimit() async throws {
        for (own, on, knows) in [(true, true, true), (false, true, true), (true, false, true), (true, true, false)] {
            try await start(on: on, own: own)
            try await sets(nil, knowsLimit: knows)
            try await hook("UserPromptSubmit", prompt: "переводи")
            try await note("wrap_up")
            let asked = try await asks()
            XCTAssertEqual(asked["limit"] == .bool(true), own && on && knows, "\(own) \(on) \(knows)")
            try await hook("Stop")
            try await cycle(after: 70)
            try await limits(used: 0, resets: 20_000)
            for _ in 0..<2 { try await cycle(after: 1) }
            let calls = await window.calls
            XCTAssertEqual(calls.count, own && on ? 1 : 0, "\(own) \(on) \(knows)")
            await window.close()
            await running.runtime.shutdown()
            fixture.remove()
        }
    }

    /// The session's own call of `set_summary`.
    private func sets(_ waiting: SessionWaitWord?, knowsLimit: Bool = true) async throws {
        fixture.clock.advance(by: 1)
        _ = try await running.daemon.handle(
            .setSummary(
                overall: nil, now: "перевожу", suggestions: nil, waiting: waiting, knowsWaiting: true,
                knowsLimitWait: knowsLimit),
            context: RequestContext(callerIdentity: ProcessIdentity(
                pid: 4_242, startTime: UInt64((Self.now.timeIntervalSince1970 - 60) * 1_000_000), uid: getuid())))
        fixture.clock.advance(by: 1)
    }

    /// The stop guard's question.
    private func asks() async throws -> [String: JSONValue] {
        try await running.daemon.handle(
            .checkTurnEnd(TurnEndCheck(
                vendor: .claude, sessionID: Self.conversation, at: fixture.clock.now(), tasks: 0, timers: 0,
                silent: false)), context: .unknown).payload
    }

    /// A line of the conversation as Claude Code 2.1.358 writes its note.
    private func note(_ kind: String) async throws {
        fixture.clock.advance(by: 1)
        let transcript = fixture.root.appendingPathComponent("conversation.jsonl")
        let line = #"{"type":"user","message":{"role":"user","content":"[…]"},"isMeta":true,"turnCompanion":true,"usageLimitNote":"\#(kind)","timestamp":"\#(ProtocolCodec.wireMoment(fixture.clock.now()))"}"# + "\n"
        let before = (try? Data(contentsOf: transcript)) ?? Data()
        try (before + Data(line.utf8)).write(to: transcript)
        fixture.claudeJobs.set(files: [Self.job: transcript])
        fixture.clock.advance(by: 1)
    }

    /// What a poll of the session's login says now.
    private func limits(used: Double, resets: TimeInterval) async throws {
        fixture.limits.say(.limits(LimitsNumbers(windows: [
            .fiveHour: RateLimitWindow(usedPercentage: used, resetsAt: Self.now.addingTimeInterval(resets)),
        ])))
        _ = try await running.daemon.handle(.pollLimits(.claude(storage: "")), context: .inProcess)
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

    /// Finding 10: the window types nothing into another program's terminal.
    func testACodexOfAnotherTerminalCalls() async throws {
        vendor = .codex
        try await start(inWindow: false)
        fixture.resumeServers.answer(for: "codex")
        try await hook("UserPromptSubmit", prompt: "собери")
        fixture.clock.advance(by: 5)
        fixture.codexTurnFailures.failed(
            "stream disconnected", at: fixture.clock.now(), threadID: Self.conversation,
            info: CodexErrorInfo(kind: "response_stream_disconnected"))
        for _ in 0..<4 { try await cycle(after: 10) }
        let calls = await window.calls
        XCTAssertEqual(calls, [])
        let entry = await running.daemon.resumeState.book?.entry("codex \(Self.conversation)")
        XCTAssertEqual(entry?.outOfReach, true)
        let row = await running.daemon.shared.snapshot()?.agents.first
        XCTAssertNil(try XCTUnwrap(row).resuming)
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

    private func start(on: Bool = true, own: Bool = true, refusing: Bool = false, inWindow: Bool = true) async throws {
        let codex = vendor == .codex
        let app = ProcessSnapshot(
            identity: ProcessIdentity(
                pid: 7_171, startTime: UInt64((Self.now.timeIntervalSince1970 - 600) * 1_000_000), uid: getuid()),
            parentPID: 1, resolvedExecutablePath: DaemonFixture.windowPath, cwd: "/",
            cpuPercent: MachineCPUShare(percent: 0), residentBytes: 1_024, basename: "saqlume")
        let agent = ProcessSnapshot(
            identity: ProcessIdentity(
                pid: 4_242, startTime: UInt64((Self.now.timeIntervalSince1970 - 60) * 1_000_000), uid: getuid()),
            parentPID: codex && inWindow ? 7_171 : 1,
            resolvedExecutablePath: codex
                ? "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex"
                : "/private/home/.local/share/claude/versions/2.1.300",
            cwd: "/private/project", cpuPercent: MachineCPUShare(percent: 0), residentBytes: 1_024,
            basename: codex ? "codex" : "claude")
        fixture = try DaemonFixture(
            clock: FixtureClock(Self.now), settings: Settings(sleepMode: .off, monitoringEnabled: true, language: .en),
            processes: [[app, agent]], signalsRetireProcesses: false)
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
        try await say(on: on)
        try await cycle(after: 1)
    }

    private func say(on: Bool) async throws {
        _ = try await running.daemon.handle(
            .changeSetting(SettingChangeRequest(key: "sessions.go_on_after_errors", value: .bool(on))),
            context: .inProcess)
    }

    private func fails(_ kind: String, _ text: String) async throws {
        try await hook("UserPromptSubmit", prompt: "собери")
        fixture.clock.advance(by: 5)
        try await hook("StopFailure", failure: kind, text: text)
    }

    private func hook(
        _ event: String, prompt: String? = nil, failure: String? = nil, text: String? = nil,
        subagent: String? = nil, notice: Bool? = nil
    ) async throws {
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: vendor, event: event, sessionID: Self.conversation, cwdBasename: "project",
            timestamp: fixture.clock.now(), subagentID: subagent, prompt: prompt,
            startedByNotice: notice, failure: failure, failureText: text)), context: .inProcess)
    }

    /// A cycle [seconds] later, with what it asked of the servers and the
    /// window answered.
    private func cycle(after seconds: TimeInterval) async throws {
        fixture.clock.advance(by: seconds)
        await running.daemon.runSamplingCycle()
        await running.daemon.settleResumes()
    }
}
