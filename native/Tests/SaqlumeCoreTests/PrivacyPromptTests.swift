#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import XCTest
@testable import SaqlumeCore

/// The prompts macOS shows in the app's name: the line `tccd` logs, and what
/// the helper tells the window of it — the session and the command that made
/// macOS ask (the owner's words of 2026-11-27, «не знаю, что за сессия
/// просит и куда»).
final class PrivacyPromptTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)

    /// The wording of 2026-11-27, from the owner's Mac, its paths made up.
    private static let message = """
        AUTHREQ_PROMPTING: msgID=87968.187, service=kTCCServiceSystemPolicyAppData, \
        subject=Sub:{com.saqlume.Saqlume}Resp:{TCCDProcess: identifier=com.saqlume.Saqlume, \
        pid=15424, auid=502, euid=502, \
        responsible_path=/Applications/Saqlume.app/Contents/MacOS/saqlume, binary_path=/bin/rm},
        """

    func testAPromptSaysItsPermissionWhomItNamesAndTheProcessThatWaits() {
        XCTAssertEqual(
            PrivacyPrompt(eventMessage: Self.message),
            PrivacyPrompt(
                request: "87968.187",
                service: "kTCCServiceSystemPolicyAppData",
                subject: "com.saqlume.Saqlume",
                pid: 15_424
            )
        )
    }

    /// `log stream --style ndjson` writes a sentence about its filter first,
    /// and the prompts and answers as one JSON object a line.
    func testTheStreamsLinesOfAPromptAndAnAnswerAreReadAndNoOtherLineIs() throws {
        let object: [String: Any] = [
            "subsystem": "com.apple.TCC",
            "eventMessage": Self.message,
            "processImagePath": "/System/Library/PrivateFrameworks/TCC.framework/Support/tccd",
        ]
        let line = try XCTUnwrap(String(
            data: try JSONSerialization.data(withJSONObject: object), encoding: .utf8
        ))
        XCTAssertEqual(PrivacyPromptEvent(logLine: line), .asked(PrivacyPrompt(
            request: "87968.187", service: "kTCCServiceSystemPolicyAppData",
            subject: "com.saqlume.Saqlume", pid: 15_424
        )))
        // The answer, as `tccd` worded it on 2026-11-27.
        XCTAssertEqual(
            PrivacyPromptEvent(logLine: #"{"eventMessage":"AUTHREQ_RESULT: msgID=87968.187, authValue=0, "#
                + #"authReason=2, authVersion=1, desired_auth=2, error=(null),"}"#),
            .answered(request: "87968.187")
        )

        let others = [
            #"Filtering the log data using "subsystem == "com.apple.TCC"""#,
            #"{"count":1,"finished":1}"#,
            "",
            #"{"eventMessage":"AUTHREQ_RESULT: authValue=0,"}"#,
            #"{"eventMessage":"AUTHREQ_SUBJECT: msgID=87968.187, subject=com.saqlume.Saqlume,"}"#,
        ]
        for other in others {
            XCTAssertNil(PrivacyPromptEvent(logLine: other), other)
        }
        // A prompt that names no process waiting for it names no one.
        XCTAssertNil(PrivacyPrompt(eventMessage: """
            AUTHREQ_PROMPTING: msgID=1.2, service=kTCCServiceSystemPolicyAppData, \
            subject=Sub:{com.saqlume.Saqlume},
            """))
        XCTAssertNil(PrivacyPrompt(eventMessage: Self.message.replacingOccurrences(
            of: "pid=15424", with: "pid=none"
        )))
    }

    func testTheOwnersHomeIsWrittenAsATildeWhereverItBegins() {
        let home = "/Users/someone"
        XCTAssertEqual(
            LiveHelperDaemon.homeShortened("/Users/someone/Library/Containers/x", home: home),
            "~/Library/Containers/x"
        )
        XCTAssertEqual(
            LiveHelperDaemon.homeShortened(#"D="/Users/someone/Library"; rm -rf "$D/a""#, home: home + "/"),
            #"D="~/Library"; rm -rf "$D/a""#
        )
        XCTAssertEqual(LiveHelperDaemon.homeShortened("/Users/someone", home: home), "~")
        XCTAssertEqual(LiveHelperDaemon.homeShortened("/Users/someone2/x", home: home), "/Users/someone2/x")
        XCTAssertEqual(LiveHelperDaemon.homeShortened("-rf", home: home), "-rf")
    }

    /// The `rm` an agent runs: the window hears its session, its command with
    /// the home written short, and the permission.
    func testThePromptOfAnAgentsCommandNamesItsSessionAndItsCommand() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.remove]]
        )
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        fixture.commandLines = [Self.remove.identity.pid: ["rm", "-rf", home + "/Library/Containers/x"]]
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let drawn = await running.daemon.shared.snapshot()?.agents.first
        let row = try XCTUnwrap(drawn)
        let window = try await FixtureWindow.open(on: running.daemon, answering: [:])

        await running.daemon.tellWindow(about: Self.prompt(pid: Self.remove.identity.pid))

        let calls = await window.calls
        XCTAssertEqual(calls, [FixtureWindowCall(name: "privacy_prompt", arguments: [
            "request": .string("1.1"),
            "service": .string("kTCCServiceSystemPolicyAppData"),
            "command": .array([.string("rm"), .string("-rf"), .string("~/Library/Containers/x")]),
            "program": .string("/bin/rm"),
            // As a run's session is named: the folder as the snapshot writes it.
            "session": .object([
                "id": .string(row.id),
                "name": row.name.map(JSONValue.string) ?? .null,
                "cwd": .string("/private/project"),
                "vendor": .string("codex"),
            ]),
        ])])
        await window.close()
        await running.runtime.shutdown()

        // The journal says which permission, and that a session was found and
        // the window heard; never the command.
        let journal = try String(
            contentsOf: fixture.root.appendingPathComponent("logs/saqlume.log"),
            encoding: .utf8
        )
        let line = try XCTUnwrap(journal.split(separator: "\n").last { $0.contains("privacy.prompt") })
        let fields = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
        )
        XCTAssertEqual(fields["service"] as? String, "kTCCServiceSystemPolicyAppData")
        XCTAssertEqual(fields["in_session"] as? Bool, true)
        XCTAssertEqual(fields["told"] as? Bool, true)
        XCTAssertFalse(line.contains("Containers"), String(line))
    }

    /// A command in no session is still told, with no session: the owner
    /// learns what asks, if not whose it is.
    func testThePromptOfACommandInNoSessionSaysTheCommandAlone() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.stranger]]
        )
        fixture.commandLines = [Self.stranger.identity.pid: ["du", "-sh", "/private/x"]]
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let window = try await FixtureWindow.open(on: running.daemon, answering: [:])

        await running.daemon.tellWindow(about: Self.prompt(pid: Self.stranger.identity.pid))

        let calls = await window.calls
        XCTAssertEqual(calls.map(\.name), ["privacy_prompt"])
        XCTAssertEqual(calls.first?.arguments["session"], .null)
        XCTAssertEqual(calls.first?.arguments["command"], .array([
            .string("du"), .string("-sh"), .string("/private/x"),
        ]))
        await window.close()
        await running.runtime.shutdown()
    }

    /// The window's own prompts are the owner's business with the app, and a
    /// pid that is no process now names no one: neither is told.
    func testTheWindowsOwnPromptAndAGonePidAreNotTold() async throws {
        let ownWindow = Self.process(
            pid: 7_171, parentPID: 1, startedAgo: 60, path: DaemonFixture.windowPath, basename: "saqlume"
        )
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, ownWindow]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let window = try await FixtureWindow.open(on: running.daemon, answering: [:])

        await running.daemon.tellWindow(about: Self.prompt(pid: ownWindow.identity.pid))
        await running.daemon.tellWindow(about: Self.prompt(pid: 9_999))

        let calls = await window.calls
        XCTAssertEqual(calls, [])
        await window.close()
        await running.runtime.shutdown()
    }

    /// The watch takes the prompts that name the app and no others: another
    /// application's prompt is that application's.
    func testTheWatchTellsThePromptsInTheAppsNameAlone() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: false),
            processes: [[Self.stranger]]
        )
        let source = FixturePrivacyPrompts()
        fixture.privacyPrompts = source
        defer { fixture.remove() }
        let running = try await fixture.start()
        let window = try await FixtureWindow.open(on: running.daemon, answering: [:])

        source.send(.asked(PrivacyPrompt(
            request: "1.1", service: "kTCCServiceCamera", subject: "com.other.App", pid: 6_161
        )))
        source.send(.asked(Self.prompt(pid: Self.stranger.identity.pid)))

        let told = await DaemonFixture.poll { await window.calls.count >= 1 }
        XCTAssertTrue(told)
        try await Task.sleep(for: .milliseconds(50))
        let calls = await window.calls
        XCTAssertEqual(calls.map { $0.arguments["service"] }, [.string("kTCCServiceSystemPolicyAppData")])
        await window.close()
        await running.runtime.shutdown()
    }

    /// The answer to a prompt the window heard of takes its plaque away; an
    /// answer to any other request — `tccd` answers many nobody was asked
    /// about — and a second answer to the same one tell the window nothing.
    func testTheAnswerToAToldPromptIsToldOnceAndNoOtherAnswerIs() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: false),
            processes: [[Self.stranger]]
        )
        let source = FixturePrivacyPrompts()
        fixture.privacyPrompts = source
        defer { fixture.remove() }
        let running = try await fixture.start()
        let window = try await FixtureWindow.open(on: running.daemon, answering: [:])

        source.send(.answered(request: "1.1"))
        source.send(.asked(Self.prompt(pid: Self.stranger.identity.pid, request: "2.7")))
        source.send(.answered(request: "3.3"))
        source.send(.answered(request: "2.7"))
        source.send(.answered(request: "2.7"))

        let told = await DaemonFixture.poll { await window.calls.count >= 2 }
        XCTAssertTrue(told)
        try await Task.sleep(for: .milliseconds(50))
        let calls = await window.calls
        XCTAssertEqual(calls.map(\.name), ["privacy_prompt", "privacy_prompt_done"])
        XCTAssertEqual(calls.last?.arguments, ["request": .string("2.7")])
        await window.close()
        await running.runtime.shutdown()
    }

    private static func prompt(pid: Int32, request: String = "1.1") -> PrivacyPrompt {
        PrivacyPrompt(
            request: request,
            service: "kTCCServiceSystemPolicyAppData",
            subject: DaemonFixture.appIdentifier,
            pid: pid
        )
    }

    private static let agent = process(
        pid: 4_242,
        parentPID: 1,
        startedAgo: 3_600,
        path: "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex",
        basename: "codex"
    )

    /// What the agent runs, waiting for the owner's answer.
    private static let remove = process(
        pid: 5_151, parentPID: 4_242, startedAgo: 1, path: "/bin/rm", basename: "rm"
    )

    /// A program of the owner's in no session at all.
    private static let stranger = process(
        pid: 6_161, parentPID: 1, startedAgo: 60, path: "/usr/bin/du", basename: "du"
    )

    private static func process(
        pid: Int32,
        parentPID: Int32,
        startedAgo: TimeInterval,
        path: String,
        basename: String
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(
                pid: pid,
                startTime: UInt64(now.addingTimeInterval(-startedAgo).timeIntervalSince1970 * 1_000_000),
                uid: getuid()
            ),
            parentPID: parentPID,
            resolvedExecutablePath: path,
            cwd: "/private/project",
            cpuPercent: MachineCPUShare(percent: 0),
            residentBytes: 1_024,
            basename: basename
        )
    }
}

/// The prompts a case sends, one at a time, on a stream that stays open as
/// `log stream` does while nothing happens. One reader, as the helper has.
final class FixturePrivacyPrompts: PrivacyPromptSource, @unchecked Sendable {
    private let stream: AsyncStream<PrivacyPromptEvent>
    private let continuation: AsyncStream<PrivacyPromptEvent>.Continuation

    init() {
        var made: AsyncStream<PrivacyPromptEvent>.Continuation?
        stream = AsyncStream { made = $0 }
        continuation = made!
    }

    func events() -> AsyncStream<PrivacyPromptEvent> { stream }

    func send(_ event: PrivacyPromptEvent) { continuation.yield(event) }
}
