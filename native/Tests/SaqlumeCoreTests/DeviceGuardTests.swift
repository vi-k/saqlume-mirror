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

/// The guard of the hook bridge: what it reads of Claude Code's PreToolUse
/// input, what alone it sends the helper, and what it prints back.
final class DeviceGuardTests: XCTestCase {
    private let session = "0b6c1f0e-3a7d-4f5e-9a2b-8c1d2e3f4a5b"

    func testNoDeviceCommandAsksNothing() {
        for command in [
            "ls -la",
            #"git commit -m "adb install x.apk""#,
            "grep adb install",
            "adb devices",
        ] {
            let line = StubDeviceGuardLine(answer: Self.deny("never"))
            let guardian = DeviceGuard(line: line, environment: [:])

            XCTAssertNil(guardian.answer(vendor: .claude, input: bash(command)), command)
            XCTAssertTrue(line.requests.isEmpty, "the helper was asked about `\(command)`")
        }
    }

    func testDenyBecomesClaudeOutput() throws {
        let line = StubDeviceGuardLine(answer: Self.deny("`adb shell`: phone R5CX is held by Codex until 23:10."))
        let guardian = DeviceGuard(line: line, environment: [:])

        let output = try XCTUnwrap(guardian.answer(vendor: .claude, input: bash("adb -s R5CX shell ls")))

        XCTAssertEqual(
            String(decoding: output, as: UTF8.self),
            #"{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","#
                + #""permissionDecisionReason":"saqlume: `adb shell`: phone R5CX is held by Codex until 23:10."}}"#
                + "\n"
        )
        XCTAssertEqual(line.requests.count, 1)
    }

    /// The reason is the helper's text, so it goes out as a JSON string: a
    /// quote, a backslash, a newline or a control cannot end it or break the
    /// object, and what Claude reads back is the reason as it was written.
    func testTheReasonIsAJSONString() throws {
        let reason = "say \"hi\" \\ C:\\x\n\ttab\r\u{08}\u{0C}\u{01}\u{1F} / é 🙂 \u{2028}"
        let output = DeviceGuard.claudeDenial(reason: reason)

        XCTAssertEqual(
            String(decoding: output, as: UTF8.self),
            #"{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","#
                + #""permissionDecisionReason":"saqlume: say \"hi\" \\ C:\\x\n\ttab\r\b\f\u0001\u001f / é 🙂 "#
                + "\u{2028}\"}}\n"
        )
        let printed = try XCTUnwrap(try JSONSerialization.jsonObject(with: output) as? [String: [String: String]])
        XCTAssertEqual(printed["hookSpecificOutput"]?["permissionDecisionReason"], "saqlume: " + reason)
    }

    func testAllowIsSilent() {
        let line = StubDeviceGuardLine(answer: .object(["verdict": .string("allow")]))
        let guardian = DeviceGuard(line: line, environment: [:])

        XCTAssertNil(guardian.answer(vendor: .claude, input: bash("adb -s R5CX shell ls")))
        XCTAssertEqual(line.requests.count, 1)
    }

    /// No helper, no answer in time and an answer that does not read are one
    /// and the same to the guard: the command goes, and nothing is printed.
    func testSilentHelperLetsCommandRun() {
        let answers: [JSONValue?] = [
            nil,
            .object([:]),
            .object(["verdict": .string("deny")]),
            .object(["verdict": .string("deny"), "reason": .string("")]),
            .object(["verdict": .string("deny"), "reason": .number(1)]),
            .object(["verdict": .string("maybe"), "reason": .string("x")]),
            .string("deny"),
        ]
        for answer in answers {
            let line = StubDeviceGuardLine(answer: answer)
            let guardian = DeviceGuard(line: line, environment: [:])

            XCTAssertNil(guardian.answer(vendor: .claude, input: bash("adb -s R5CX shell ls")), "\(String(describing: answer))")
            XCTAssertEqual(line.requests.count, 1)
        }
    }

    /// Only the outcome of the parse leaves the process: the four keys of
    /// each touch, under the three of the check. No word of the command
    /// line, no path, no directory.
    func testOnlyVerdictLeavesTheProcess() throws {
        let folder = try temporaryFolder()
        let bundle = try makeApp(in: folder, named: "Secret Runner.app", id: "com.example.runner")
        let command = """
        cd \(folder.path) && ANDROID_SERIAL=R5CX adb shell 'cat /sdcard/secret-note.txt' \
        && xcrun devicectl device install app --device 00008110-000A "\(bundle.lastPathComponent)" \
        && adb -s R5CX uninstall com.example.private --user 0
        """
        let line = StubDeviceGuardLine(answer: .object(["verdict": .string("allow")]))
        // A bridge that found no session above it: the process it would
        // name is the case below (`testTheQuestionNamesTheSessionsProcess`).
        let guardian = DeviceGuard(line: line, environment: ["HOME": "/Users/someone-secret"], reader: Self.noSession)

        XCTAssertNil(guardian.answer(vendor: .claude, input: bash(command, cwd: "/Users/someone-secret/project")))

        let request = try XCTUnwrap(line.requests.first)
        XCTAssertEqual(Set(request.keys), ["vendor", "session_id", "touches"])
        guard case let .array(touches)? = request["touches"] else { return XCTFail("no touches") }
        XCTAssertEqual(touches, [
            .object(["what": .string("adb shell"), "device": .string("R5CX"), "package_only": .bool(false), "app": .null]),
            .object([
                "what": .string("devicectl device install app"), "device": .string("00008110-000A"),
                "package_only": .bool(true), "app": .string("com.example.runner"),
            ]),
            .object([
                "what": .string("adb uninstall"), "device": .string("R5CX"),
                "package_only": .bool(true), "app": .string("com.example.private"),
            ]),
        ])
        let sent = String(decoding: try ProtocolCodec.encodeRequest(RequestEnvelope(
            requestID: "r", type: "check_device_command", payload: request
        )), as: UTF8.self)
        for secret in ["secret", "/sdcard", "Secret Runner", folder.path, "--user", "cat ", "/Users"] {
            XCTAssertFalse(sent.contains(secret), "`\(secret)` left the bridge: \(sent)")
        }
    }

    func testOtherToolIsIgnored() {
        for tool in ["Edit", "Write", "Task", "bash", ""] {
            let line = StubDeviceGuardLine(answer: Self.deny("never"))
            let guardian = DeviceGuard(line: line, environment: [:])

            XCTAssertNil(guardian.answer(vendor: .claude, input: bash("adb -s R5CX shell ls", tool: tool)), tool)
            XCTAssertTrue(line.requests.isEmpty, tool)
        }
    }

    func testMissingSessionOrCommandAsksNothing() throws {
        let inputs: [[String: Any]] = [
            ["cwd": "/tmp", "tool_name": "Bash", "tool_input": ["command": "adb shell ls"]],
            ["session_id": session, "cwd": "/tmp", "tool_name": "Bash", "tool_input": [:] as [String: Any]],
            ["session_id": session, "cwd": "/tmp", "tool_name": "Bash"],
            ["session_id": "has spaces", "cwd": "/tmp", "tool_name": "Bash", "tool_input": ["command": "adb shell ls"]],
            ["session_id": 7, "cwd": "/tmp", "tool_name": "Bash", "tool_input": ["command": "adb shell ls"]],
        ]
        for input in inputs {
            let line = StubDeviceGuardLine(answer: Self.deny("never"))
            let guardian = DeviceGuard(line: line, environment: [:])

            XCTAssertNil(guardian.answer(vendor: .claude, input: try JSONSerialization.data(withJSONObject: input)))
            XCTAssertTrue(line.requests.isEmpty, "\(input)")
        }
        let line = StubDeviceGuardLine(answer: Self.deny("never"))
        XCTAssertNil(DeviceGuard(line: line, environment: [:]).answer(vendor: .claude, input: Data("not json".utf8)))
        XCTAssertTrue(line.requests.isEmpty)
    }

    /// agy has no guard at all: its commands go, and the helper is not asked.
    func testAgyLetsTheCommandGo() {
        let line = StubDeviceGuardLine(answer: Self.deny("never"))
        let guardian = DeviceGuard(line: line, environment: [:])

        XCTAssertNil(guardian.answer(vendor: .agy, input: bash("adb -s R5CX shell ls")))
        XCTAssertTrue(line.requests.isEmpty)
    }

    /// Codex 0.166 reads the PreToolUse denial in Claude's form, byte for
    /// byte: its own schema for the hook's output is that object, and it
    /// refuses a deny without a reason. The helper is asked as Codex.
    func testDenyBecomesCodexOutput() throws {
        let line = StubDeviceGuardLine(answer: Self.deny("`adb shell`: phone R5CX is held by Claude until 23:10."))
        let guardian = DeviceGuard(line: line, environment: [:])

        let output = try XCTUnwrap(guardian.answer(vendor: .codex, input: bash("adb -s R5CX shell ls")))

        XCTAssertEqual(
            String(decoding: output, as: UTF8.self),
            #"{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","#
                + #""permissionDecisionReason":"saqlume: `adb shell`: phone R5CX is held by Claude until 23:10."}}"#
                + "\n"
        )
        XCTAssertEqual(output, DeviceGuard.codexDenial(reason: "`adb shell`: phone R5CX is held by Claude until 23:10."))
        XCTAssertEqual(line.requests.first?["vendor"], .string("codex"))
        XCTAssertEqual(line.requests.first?["session_id"], .string(session))
    }

    /// A reader that found no session above the bridge.
    private static let noSession: @Sendable (AgentVendor) -> NoticeReader = { _ in
        NoticeReader(ancestors: [], running: { _ in true })
    }

    /// The bridge names the process of its session in the question: the
    /// nearest agent above it (`NoticeReader.session`), so that the helper
    /// tells a conversation `/resume`d in another process apart (task 179).
    func testTheQuestionNamesTheSessionsProcess() throws {
        let line = StubDeviceGuardLine(answer: Self.deny("held"))
        let process = ProcessIdentity(pid: 4242, startTime: 7, uid: getuid())
        let guardian = DeviceGuard(
            line: line, environment: [:],
            reader: { _ in NoticeReader(ancestors: [process], running: { _ in true }, session: process) })

        _ = guardian.answer(vendor: .claude, input: bash("adb -s R5CX shell ls"))

        XCTAssertEqual(
            line.requests.first?["process"], .object(["pid": .number(4242), "start_time": .number(7)]))
    }

    /// Codex's other tools — `apply_patch`, an MCP tool — are not asked
    /// about, as Claude's are not; nor is a command Codex hands as anything
    /// but a string.
    func testCodexOtherToolIsIgnored() throws {
        for tool in ["apply_patch", "mcp__saqlume__take_device", "bash", ""] {
            let line = StubDeviceGuardLine(answer: Self.deny("never"))
            let guardian = DeviceGuard(line: line, environment: [:])

            XCTAssertNil(guardian.answer(vendor: .codex, input: bash("adb -s R5CX shell ls", tool: tool)), tool)
            XCTAssertTrue(line.requests.isEmpty, tool)
        }
        let line = StubDeviceGuardLine(answer: Self.deny("never"))
        let input = try JSONSerialization.data(withJSONObject: [
            "session_id": session, "cwd": "/tmp", "tool_name": "Bash",
            "tool_input": ["command": ["bash", "-lc", "adb -s R5CX shell ls"]],
        ] as [String: Any])
        XCTAssertNil(DeviceGuard(line: line, environment: [:]).answer(vendor: .codex, input: input))
        XCTAssertTrue(line.requests.isEmpty)
    }

    /// What the bridge sends is what the helper's route reads, field for
    /// field, with the keys of the route's fixture.
    func testWhatTheBridgeSendsDecodesAsTheRoute() throws {
        let line = StubDeviceGuardLine(answer: nil)
        let guardian = DeviceGuard(
            line: line, environment: ["ANDROID_SERIAL": "192.168.1.5:5555"], reader: Self.noSession)

        _ = guardian.answer(vendor: .claude, input: bash("adb uninstall com.example.app; adb shell ls; flutter run"))

        let request = try XCTUnwrap(line.requests.first)
        XCTAssertEqual(
            try HelperRouteRequest.decode(kind: .checkDeviceCommand, payload: request),
            .checkDeviceCommand(DeviceCommandCheck(vendor: .claude, sessionID: session, touches: [
                DeviceCommandTouch(what: "adb uninstall", device: "192.168.1.5:5555", packageOnly: true, app: "com.example.app"),
                DeviceCommandTouch(what: "adb shell", device: "192.168.1.5:5555", packageOnly: false, app: nil),
                DeviceCommandTouch(what: "flutter run", device: nil, packageOnly: false, app: nil),
            ]))
        )
        let fixture = try routeFixturePayload()
        XCTAssertEqual(Set(request.keys), Set(fixture.keys))
        guard case let .array(sent)? = request["touches"], case let .array(fixed)? = fixture["touches"],
              case let .object(first)? = sent.first, case let .object(fixedFirst)? = fixed.first
        else { return XCTFail("touches are not objects") }
        XCTAssertEqual(Set(first.keys), Set(fixedFirst.keys))
    }

    func testArtifactIsReadForItsIdAndDropped() throws {
        let folder = try temporaryFolder()
        _ = try makeApp(in: folder, named: "Runner.app", id: "com.example.runner")
        let line = StubDeviceGuardLine(answer: nil)
        let guardian = DeviceGuard(line: line, environment: [:])

        _ = guardian.answer(
            vendor: .claude,
            input: bash("xcrun devicectl device install app --device 00008110-000A Runner.app", cwd: folder.path)
        )

        let request = try XCTUnwrap(line.requests.first)
        XCTAssertEqual(request["touches"], .array([.object([
            "what": .string("devicectl device install app"), "device": .string("00008110-000A"),
            "package_only": .bool(true), "app": .string("com.example.runner"),
        ])]))
    }

    /// Two builds of one application installed on one phone are one touch
    /// once their paths are gone.
    func testTouchesTheSameAfterReadingAreSentOnce() throws {
        let folder = try temporaryFolder()
        _ = try makeApp(in: folder, named: "A.app", id: "com.example.same")
        _ = try makeApp(in: folder, named: "B.app", id: "com.example.same")
        let line = StubDeviceGuardLine(answer: nil)
        let guardian = DeviceGuard(line: line, environment: [:])

        _ = guardian.answer(vendor: .claude, input: bash(
            "xcrun devicectl device install app -d X A.app && xcrun devicectl device install app -d X B.app",
            cwd: folder.path
        ))

        guard case let .array(touches)? = line.requests.first?["touches"] else { return XCTFail("not asked") }
        XCTAssertEqual(touches.count, 1)
    }

    /// The bridge reads a build while the agent waits. A FIFO named like one
    /// would hold an open for ever, a directory is no archive, and neither is
    /// read through a symbolic link: each is an id unknown, at once.
    func testFifoOrDirectoryNamedLikeABuildGivesNoIdQuickly() throws {
        let folder = try temporaryFolder()
        let fifo = folder.appendingPathComponent("pipe.apk")
        XCTAssertEqual(mkfifo(fifo.path, 0o600), 0)
        let directory = folder.appendingPathComponent("folder.apk", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let app = try makeApp(in: folder, named: "Real.app", id: "com.example.real")
        let linkedPipe = folder.appendingPathComponent("linked-pipe.apk")
        try FileManager.default.createSymbolicLink(at: linkedPipe, withDestinationURL: fifo)
        let fileApp = folder.appendingPathComponent("File.app")
        try Data("not a bundle".utf8).write(to: fileApp)
        let fifoPlistApp = folder.appendingPathComponent("Fifo.app", isDirectory: true)
        try FileManager.default.createDirectory(at: fifoPlistApp, withIntermediateDirectories: false)
        XCTAssertEqual(mkfifo(fifoPlistApp.appendingPathComponent("Info.plist").path, 0o600), 0)

        let unread = [fifo, directory, linkedPipe, fileApp, fifoPlistApp, folder.appendingPathComponent("missing.apk")]
        let finished = expectation(description: "no read blocks")
        let results = Results()
        let guardian = DeviceGuard(line: StubDeviceGuardLine(answer: nil), environment: [:])
        DispatchQueue.global().async {
            for artifact in unread {
                let touch = DeviceTouch(what: "adb install", device: "R5CX", packageOnly: true, artifact: artifact, app: nil)
                let target = artifact.resolvingSymlinksInPath()
                results.append(DeviceGuard.isPlainArtifact(target), guardian.wireTouch(touch).app)
            }
            // The reader on its own, past the guard's check, does not block
            // on a FIFO either.
            results.append(false, AppIdentifierReader.identifier(of: fifo))
            results.append(false, AppIdentifierReader.identifier(of: fifoPlistApp))
            finished.fulfill()
        }
        wait(for: [finished], timeout: 2)

        for (plain, app) in results.all {
            XCTAssertFalse(plain)
            XCTAssertNil(app)
        }
        XCTAssertEqual(results.all.count, unread.count + 2)
        XCTAssertTrue(DeviceGuard.isPlainArtifact(app))
    }

    /// A build the agent names by a symbolic link is the build it points to,
    /// through a chain of links too (the review's «сборка по симлинку»,
    /// 2026-11-05). A link that points nowhere, or to no build, is an id
    /// unknown.
    func testABuildNamedByALinkIsReadWhereItPoints() throws {
        let folder = try temporaryFolder()
        let app = try makeApp(in: folder, named: "Real.app", id: "com.example.real")
        let linked = folder.appendingPathComponent("Linked.app")
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: app)
        let chained = folder.appendingPathComponent("Latest.app")
        try FileManager.default.createSymbolicLink(at: chained, withDestinationURL: linked)
        let dangling = folder.appendingPathComponent("Gone.app")
        try FileManager.default.createSymbolicLink(
            at: dangling, withDestinationURL: folder.appendingPathComponent("Missing.app"))
        let notes = folder.appendingPathComponent("notes.txt")
        try Data("not a build".utf8).write(to: notes)
        let named = folder.appendingPathComponent("named.apk")
        try FileManager.default.createSymbolicLink(at: named, withDestinationURL: notes)

        XCTAssertEqual(DeviceGuard.identifier(of: linked), "com.example.real")
        XCTAssertEqual(DeviceGuard.identifier(of: chained), "com.example.real")
        XCTAssertNil(DeviceGuard.identifier(of: dangling))
        XCTAssertNil(DeviceGuard.identifier(of: named))
        XCTAssertFalse(DeviceGuard.isPlainArtifact(linked), "the check takes what stands at the path")
    }

    /// A helper that takes the connection and says nothing costs the agent's
    /// command at most the second, connecting, writing and reading together.
    func testSilentSocketGivesNilWithinTheSecond() throws {
        let helper = try GuardSocket { _ in nil }
        let line = UnixSocketDeviceGuardLine(socketURL: helper.url)

        let started = Date()
        let answer = line.verdict(Self.request())
        let elapsed = Date().timeIntervalSince(started)

        XCTAssertNil(answer)
        XCTAssertLessThan(elapsed, 1.5)
        XCTAssertGreaterThan(elapsed, 0.9, "the line gave up before its second")
        XCTAssertEqual(helper.received?["type"] as? String, "check_device_command")
    }

    /// A helper that keeps writing a byte at a time and never ends the line
    /// resets any timeout kept per read; the second is one deadline for the
    /// whole exchange, so it still ends there.
    func testATricklingHelperIsCutAtTheSecond() throws {
        let helper = try GuardSocket(trickle: true) { _ in nil }
        let line = UnixSocketDeviceGuardLine(socketURL: helper.url)

        let started = Date()
        let answer = line.verdict(Self.request())
        let elapsed = Date().timeIntervalSince(started)

        XCTAssertNil(answer)
        XCTAssertLessThan(elapsed, 1.5)
    }

    /// Nothing before the helper's second bounds itself — a long line to
    /// parse, a build on a stalled mount — so the whole guard has one
    /// deadline, 1.5 s from the start of its path. A build that takes five
    /// seconds to read is not waited for, and the helper is never asked.
    func testASlowBuildIsCutAtTheOverallDeadline() throws {
        let line = StubDeviceGuardLine(answer: Self.deny("never"))
        let guardian = DeviceGuard(line: line, environment: [:], readIdentifier: { _ in
            Thread.sleep(forTimeInterval: 5)
            return "com.example.slow"
        })
        let started = DispatchTime.now()

        let answer = guardian.answer(
            vendor: .claude,
            input: bash("adb -s R5CX install app-debug.apk"),
            by: DeviceGuard.deadline(from: started)
        )

        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1e9
        XCTAssertNil(answer)
        XCTAssertGreaterThan(elapsed, 1.4, "the guard gave up before its deadline")
        XCTAssertLessThan(elapsed, 2.0)
        XCTAssertTrue(line.requests.isEmpty)
    }

    /// The deadline counts from where the guard's path began, not from where
    /// the work was handed over: a start already 1.5 s gone is no wait at all.
    func testTheOverallDeadlineCountsFromTheStart() {
        let line = StubDeviceGuardLine(answer: Self.deny("never"))
        let guardian = DeviceGuard(line: line, environment: [:], readIdentifier: { _ in
            Thread.sleep(forTimeInterval: 0.5)
            return nil
        })
        let started = DispatchTime.now()
        let long = DispatchTime(uptimeNanoseconds: started.uptimeNanoseconds - 1_500_000_000)

        XCTAssertNil(HookBridgeRunner().guardAnswer(
            arguments: ["--guard", "--vendor", "claude"],
            input: bash("adb -s R5CX install app-debug.apk"),
            guardian: guardian,
            startedAt: long
        ))
        XCTAssertLessThan(Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1e9, 0.3)
    }

    /// A guard that finishes in time answers through the deadline as it
    /// would without one.
    func testAnAnswerInTimeComesThroughTheDeadline() throws {
        let line = StubDeviceGuardLine(answer: Self.deny("held"))
        let guardian = DeviceGuard(line: line, environment: [:])

        let output = try XCTUnwrap(guardian.answer(
            vendor: .claude, input: bash("adb -s R5CX shell ls"), by: DeviceGuard.deadline(from: .now())
        ))
        XCTAssertTrue(String(decoding: output, as: UTF8.self).contains(#""saqlume: held""#))
    }

    // MARK: - Notices

    /// The helper's notice for this session rides on its next `Bash` call,
    /// whatever the command, and the helper is asked nothing for it.
    func testANoticeRidesOnAnyBashCall() throws {
        let box = try noticeBox()
        try box.post("Saqlume: the owner took the phone R5CX.", vendor: .claude, sessionID: session)
        let line = StubDeviceGuardLine(answer: Self.deny("never"))
        let guardian = DeviceGuard(line: line, environment: [:], notices: box)

        let output = try XCTUnwrap(guardian.answer(vendor: .claude, input: bash("ls -la")))

        XCTAssertEqual(
            String(decoding: output, as: UTF8.self),
            #"{"hookSpecificOutput":{"hookEventName":"PreToolUse","#
                + #""additionalContext":"Saqlume: the owner took the phone R5CX."}}"# + "\n"
        )
        XCTAssertTrue(line.requests.isEmpty)
        XCTAssertNil(guardian.answer(vendor: .claude, input: bash("ls -la")), "a notice is given once")
    }

    func testANoticeRidesWithADenial() throws {
        let box = try noticeBox()
        try box.post("finish calmly", vendor: .codex, sessionID: session)
        let guardian = DeviceGuard(line: StubDeviceGuardLine(answer: Self.deny("held")), environment: [:], notices: box)

        let output = try XCTUnwrap(guardian.answer(vendor: .codex, input: bash("adb -s R5CX shell ls")))

        let printed = try XCTUnwrap(try JSONSerialization.jsonObject(with: output) as? [String: [String: String]])
        XCTAssertEqual(printed["hookSpecificOutput"], [
            "hookEventName": "PreToolUse",
            "permissionDecision": "deny",
            "permissionDecisionReason": "saqlume: held",
            "additionalContext": "finish calmly",
        ])
    }

    /// A reminder of the session's line rides on the session's own call, with
    /// a lease's notice after it, and waits while a subagent of it calls: a
    /// subagent has no line of its own.
    func testAReminderOfTheLineRidesOnlyOnTheSessionsOwnCall() throws {
        let socket = try temporaryFolder().appendingPathComponent("run/helper.sock")
        let leases = LeaseNoticeBox(socketURL: socket)
        let lines = LeaseNoticeBox(socketURL: socket, folder: LeaseNoticeBox.summaryFolder)
        try lines.post("Saqlume: call set_summary.", vendor: .claude, sessionID: session)
        let guardian = DeviceGuard(
            line: StubDeviceGuardLine(answer: nil), environment: [:], notices: leases, summaryNotices: lines
        )
        var subagent = try XCTUnwrap(try JSONSerialization.jsonObject(with: bash("ls")) as? [String: Any])
        subagent["agent_id"] = "a1b2c3"

        XCTAssertNil(guardian.answer(vendor: .claude, input: try JSONSerialization.data(withJSONObject: subagent)))
        try leases.post("finish calmly", vendor: .claude, sessionID: session)
        let output = try XCTUnwrap(guardian.answer(vendor: .claude, input: bash("ls")))

        let printed = try XCTUnwrap(try JSONSerialization.jsonObject(with: output) as? [String: [String: String]])
        XCTAssertEqual(printed["hookSpecificOutput"]?["additionalContext"], "finish calmly\n\nSaqlume: call set_summary.")
        XCTAssertNil(guardian.answer(vendor: .claude, input: bash("ls")))
    }

    /// The note that a phone waited for is the session's rides only on the
    /// session's own call, before the lease's other notices, which a subagent
    /// that works with the phone reads too (task 468).
    func testTheNoteOfAGrantRidesOnlyOnTheSessionsOwnCall() throws {
        let socket = try temporaryFolder().appendingPathComponent("run/helper.sock")
        let leases = LeaseNoticeBox(socketURL: socket)
        let grants = LeaseNoticeBox(socketURL: socket, folder: LeaseNoticeBox.grantFolder)
        XCTAssertEqual(LeaseNoticeBox.grantFolder, "grant-notices")
        try grants.post("the phone is yours", vendor: .claude, sessionID: session)
        try leases.post("finish calmly", vendor: .claude, sessionID: session)
        let guardian = DeviceGuard(
            line: StubDeviceGuardLine(answer: nil), environment: [:], notices: leases, grantNotices: grants)
        var subagent = try XCTUnwrap(try JSONSerialization.jsonObject(with: bash("ls")) as? [String: Any])
        subagent["agent_id"] = "a1b2c3"
        func told(_ input: Data) throws -> String? {
            guard let output = guardian.answer(vendor: .claude, input: input) else { return nil }
            let printed = try JSONSerialization.jsonObject(with: output) as? [String: [String: String]]
            return printed?["hookSpecificOutput"]?["additionalContext"]
        }

        XCTAssertEqual(try told(try JSONSerialization.data(withJSONObject: subagent)), "finish calmly")
        try leases.post("finish calmly", vendor: .claude, sessionID: session)
        XCTAssertEqual(try told(bash("ls")), "the phone is yours\n\nfinish calmly")
        XCTAssertNil(try told(bash("ls")))
    }

    /// What the owner did in the tracker comes with the session's next command,
    /// after the other notices.
    func testTheTrackerNoticeComesWithTheNextCommand() throws {
        let socket = try temporaryFolder().appendingPathComponent("run/helper.sock")
        let leases = LeaseNoticeBox(socketURL: socket)
        let tracker = LeaseNoticeBox(socketURL: socket, folder: LeaseNoticeBox.trackerFolder)
        XCTAssertEqual(LeaseNoticeBox.trackerFolder, "tracker-notices")
        try leases.post("finish calmly", vendor: .claude, sessionID: session)
        try tracker.post("Saqlume: the owner closed task 2 \"Refunds\".", vendor: .claude, sessionID: session)
        let guardian = DeviceGuard(
            line: StubDeviceGuardLine(answer: nil), environment: [:], notices: leases, trackerNotices: tracker
        )

        let output = try XCTUnwrap(guardian.answer(vendor: .claude, input: bash("ls")))

        let printed = try XCTUnwrap(try JSONSerialization.jsonObject(with: output) as? [String: [String: String]])
        XCTAssertEqual(
            printed["hookSpecificOutput"]?["additionalContext"],
            "finish calmly\n\nSaqlume: the owner closed task 2 \"Refunds\"."
        )
        XCTAssertNil(guardian.answer(vendor: .claude, input: bash("ls")))
    }

    /// A note that wakes its session asleep (task 277) comes with the
    /// session's next command by the same words as any other.
    func testAWakingTrackerNoticeComesWithItsWords() throws {
        let socket = try temporaryFolder().appendingPathComponent("run/helper.sock")
        let tracker = LeaseNoticeBox(socketURL: socket, folder: LeaseNoticeBox.trackerFolder)
        try tracker.post("Saqlume: the owner closed task 2 \"Refunds\".", vendor: .claude, sessionID: session, wake: 2)
        let guardian = DeviceGuard(
            line: StubDeviceGuardLine(answer: nil), environment: [:], trackerNotices: tracker
        )

        let output = try XCTUnwrap(guardian.answer(vendor: .claude, input: bash("ls")))

        let printed = try XCTUnwrap(try JSONSerialization.jsonObject(with: output) as? [String: [String: String]])
        XCTAssertEqual(printed["hookSpecificOutput"]?["additionalContext"], "Saqlume: the owner closed task 2 \"Refunds\".")
        XCTAssertEqual(tracker.wakes(vendor: .claude, sessionID: session).count, 0)
    }

    /// A subagent has no item of the owner's to be told of: its call leaves
    /// the note for the session.
    func testASubagentDoesNotTakeTheTrackerNotice() throws {
        let socket = try temporaryFolder().appendingPathComponent("run/helper.sock")
        let tracker = LeaseNoticeBox(socketURL: socket, folder: LeaseNoticeBox.trackerFolder)
        try tracker.post("Saqlume: the owner closed task 2 \"Refunds\".", vendor: .claude, sessionID: session)
        let guardian = DeviceGuard(
            line: StubDeviceGuardLine(answer: nil), environment: [:], trackerNotices: tracker
        )
        var subagent = try XCTUnwrap(try JSONSerialization.jsonObject(with: bash("ls")) as? [String: Any])
        subagent["agent_id"] = "a1b2c3"

        XCTAssertNil(guardian.answer(vendor: .claude, input: try JSONSerialization.data(withJSONObject: subagent)))

        XCTAssertNotNil(guardian.answer(vendor: .claude, input: bash("ls")))
    }

    /// A lead that hands its work to subagents calls only the tracker, and
    /// heard the owner at its next command (task 509). Its calls of the
    /// tracker take every notice now, once, whichever kind of call is first.
    func testTheSessionsCallsOfTheTrackerTakeItsNotices() throws {
        for vendor in [AgentVendor.claude, .codex] {
            for name in ["describe_tracker", "take_task", "set_task", "post_task"] {
                let boxes = try everyBox()
                let line = StubDeviceGuardLine(answer: Self.deny("never asked"))
                let guardian = guardian(boxes, line: line)
                for box in boxes { try box.post(box.directory.lastPathComponent, vendor: vendor, sessionID: session) }

                let told = try told(guardian, vendor, tracker(name))
                XCTAssertEqual(
                    told, "grant-notices\n\nlease-notices\n\nsummary-notices\n\ntracker-notices\n\ncomment-notices",
                    "\(vendor) \(name)")
                XCTAssertNil(try self.told(guardian, vendor, bash("ls")), "taken once, \(vendor) \(name)")

                try boxes[3].post("again", vendor: vendor, sessionID: session)
                XCTAssertEqual(try self.told(guardian, vendor, bash("ls")), "again")
                XCTAssertNil(try self.told(guardian, vendor, tracker(name)), "nor the other way, \(vendor) \(name)")
                XCTAssertEqual(line.requests.count, 0, "nothing of a phone to ask")
            }
        }
    }

    /// The words are the session's: a subagent reading the tracker takes none
    /// of them, the lease's either, which it takes on a command.
    func testASubagentsCallOfTheTrackerTakesNothing() throws {
        let boxes = try everyBox()
        let guardian = guardian(boxes, line: StubDeviceGuardLine(answer: nil))
        for box in boxes { try box.post("words", vendor: .claude, sessionID: session) }

        for name in ["describe_tracker", "take_task", "set_task", "post_task"] {
            XCTAssertNil(try told(guardian, .claude, tracker(name, agent: "a1b2c3")), name)
        }
        for box in boxes {
            XCTAssertNotNil(box.read(vendor: .claude, sessionID: session), box.directory.lastPathComponent)
        }
    }

    /// No other tool takes them, nor one of the same name of another server.
    func testOtherToolsTakeNoNotice() throws {
        let boxes = try everyBox()
        let guardian = guardian(boxes, line: StubDeviceGuardLine(answer: nil))
        try boxes[3].post("words", vendor: .claude, sessionID: session)

        for name in ["mcp__saqlume__set_summary", "mcp__other__post_task", "post_task", "Read"] {
            XCTAssertNil(try told(guardian, .claude, bash("ls", tool: name)), name)
        }
        XCTAssertNotNil(boxes[3].read(vendor: .claude, sessionID: session))
    }

    /// The note about a place held for nothing is the session's: a subagent
    /// may not manage the run (task 552).
    func testTheNoteOfAPlaceRidesOnlyOnTheSessionsOwnCall() throws {
        let socket = try temporaryFolder().appendingPathComponent("run/helper.sock")
        let places = LeaseNoticeBox(socketURL: socket, folder: LeaseNoticeBox.placeFolder)
        XCTAssertEqual(LeaseNoticeBox.placeFolder, "place-notices")
        try places.post("the place", vendor: .claude, sessionID: session)
        let guardian = DeviceGuard(
            line: StubDeviceGuardLine(answer: nil), environment: [:], placeNotices: places)
        var subagent = try XCTUnwrap(try JSONSerialization.jsonObject(with: bash("ls")) as? [String: Any])
        subagent["agent_id"] = "a1b2c3"

        XCTAssertNil(try told(guardian, .claude, JSONSerialization.data(withJSONObject: subagent)))
        XCTAssertEqual(try told(guardian, .claude, bash("ls")), "the place")
        XCTAssertNil(try told(guardian, .claude, bash("ls")))
    }

    /// So is the owner's answer about a setting the session asked to change
    /// (task 560).
    func testTheAnswerAboutASettingRidesOnlyOnTheSessionsOwnCall() throws {
        let socket = try temporaryFolder().appendingPathComponent("run/helper.sock")
        let settings = LeaseNoticeBox(socketURL: socket, folder: LeaseNoticeBox.settingFolder)
        XCTAssertEqual(LeaseNoticeBox.settingFolder, "setting-notices")
        try settings.post("agreed", vendor: .claude, sessionID: session)
        let guardian = DeviceGuard(
            line: StubDeviceGuardLine(answer: nil), environment: [:], settingNotices: settings)
        var subagent = try XCTUnwrap(try JSONSerialization.jsonObject(with: bash("ls")) as? [String: Any])
        subagent["agent_id"] = "a1b2c3"

        XCTAssertNil(try told(guardian, .claude, JSONSerialization.data(withJSONObject: subagent)))
        XCTAssertEqual(try told(guardian, .claude, bash("ls")), "agreed")
        XCTAssertNil(try told(guardian, .claude, bash("ls")))
    }

    /// The boxes of a session, in the order their notices are told.
    private func everyBox() throws -> [LeaseNoticeBox] {
        let socket = try temporaryFolder().appendingPathComponent("run/helper.sock")
        return [
            LeaseNoticeBox.grantFolder, LeaseNoticeBox.leaseFolder, LeaseNoticeBox.summaryFolder,
            LeaseNoticeBox.trackerFolder, LeaseNoticeBox.commentFolder,
        ].map { LeaseNoticeBox(socketURL: socket, folder: $0) }
    }

    private func guardian(_ boxes: [LeaseNoticeBox], line: StubDeviceGuardLine) -> DeviceGuard {
        DeviceGuard(
            line: line, environment: [:], notices: boxes[1], grantNotices: boxes[0], summaryNotices: boxes[2],
            trackerNotices: boxes[3], commentNotices: boxes[4])
    }

    /// A call of the tracker's tool `name`, by the session or its subagent.
    private func tracker(_ name: String, agent: String? = nil) throws -> Data {
        var input: [String: Any] = [
            "session_id": session, "cwd": "/tmp/project", "hook_event_name": "PreToolUse",
            "tool_name": "mcp__saqlume__\(name)", "tool_input": ["task": 7, "text": "adb -s R5CX install a.apk"],
        ]
        input["agent_id"] = agent
        return try JSONSerialization.data(withJSONObject: input)
    }

    private func told(_ guardian: DeviceGuard, _ vendor: AgentVendor, _ input: Data) throws -> String? {
        guard let output = guardian.answer(vendor: vendor, input: input, by: DeviceGuard.deadline(from: .now()))
        else { return nil }
        let printed = try JSONSerialization.jsonObject(with: output) as? [String: [String: String]]
        XCTAssertNil(printed?["hookSpecificOutput"]?["permissionDecision"])
        return printed?["hookSpecificOutput"]?["additionalContext"]
    }

    /// The notice is taken before the helper is waited for, so a helper that
    /// misses the deadline loses the verdict, not the notice.
    func testANoticeOutlivesALateHelper() throws {
        let box = try noticeBox()
        try box.post("finish calmly", vendor: .claude, sessionID: session)
        let guardian = DeviceGuard(line: StubDeviceGuardLine(answer: Self.deny("never")), environment: [:],
                                   readIdentifier: { _ in
                                       Thread.sleep(forTimeInterval: 3)
                                       return nil
                                   }, notices: box)

        let output = try XCTUnwrap(guardian.answer(
            vendor: .claude, input: bash("adb -s R5CX install app-debug.apk"),
            by: DeviceGuard.deadline(from: .now())))

        let printed = try XCTUnwrap(try JSONSerialization.jsonObject(with: output) as? [String: [String: String]])
        XCTAssertEqual(printed["hookSpecificOutput"], [
            "hookEventName": "PreToolUse", "additionalContext": "finish calmly",
        ])
    }

    /// Another session's notice, another tool's call and agy take nothing.
    func testANoticeWaitsForItsOwnSessionsBashCall() throws {
        let box = try noticeBox()
        try box.post("for another", vendor: .claude, sessionID: "another-session")
        try box.post("mine", vendor: .agy, sessionID: session)
        try box.post("mine", vendor: .claude, sessionID: session)
        let guardian = DeviceGuard(line: StubDeviceGuardLine(answer: nil), environment: [:], notices: box)

        XCTAssertNil(guardian.answer(vendor: .agy, input: bash("ls")))
        XCTAssertNil(guardian.answer(vendor: .claude, input: bash("ls", tool: "Read")))
        XCTAssertNil(guardian.answer(vendor: .codex, input: bash("ls")))
        XCTAssertNotNil(guardian.answer(vendor: .claude, input: bash("ls")))
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "another-session"), "for another")
        XCTAssertEqual(box.take(vendor: .agy, sessionID: session), "mine")
    }

    /// The bridge reads the box beside the socket it asks.
    func testTheBridgeReadsTheBoxBesideTheSocket() throws {
        let folder = try temporaryFolder()
        let socket = folder.appendingPathComponent("run/helper.sock")
        try LeaseNoticeBox(socketURL: socket).post("hello", vendor: .claude, sessionID: session)

        let output = try XCTUnwrap(HookBridgeRunner().guardAnswer(
            arguments: ["--guard", "--vendor", "claude"], input: bash("ls"), socketURL: socket))

        XCTAssertTrue(String(decoding: output, as: UTF8.self).contains(#""additionalContext":"hello""#))
    }

    /// The bridge builds its guard with the tracker's box too.
    func testTheBridgeReadsTheTrackerBoxBesideTheSocket() throws {
        let socket = try temporaryFolder().appendingPathComponent("run/helper.sock")
        try LeaseNoticeBox(socketURL: socket, folder: LeaseNoticeBox.trackerFolder)
            .post("Saqlume: the owner dropped task 2 \"Refunds\".", vendor: .claude, sessionID: session)

        let output = try XCTUnwrap(HookBridgeRunner().guardAnswer(
            arguments: ["--guard", "--vendor", "claude"], input: bash("ls"), socketURL: socket))

        XCTAssertTrue(String(decoding: output, as: UTF8.self).contains("Saqlume: the owner dropped task 2"))
    }

    func testSocketAnswerIsTheVerdict() throws {
        let helper = try GuardSocket { id in
            #"{"protocol_version":1,"request_id":"\#(id)","type":"device_command_verdict","payload":{"verdict":"deny","reason":"held"}}"#
        }
        let line = UnixSocketDeviceGuardLine(socketURL: helper.url)

        XCTAssertEqual(line.verdict(Self.request()), .object(["verdict": .string("deny"), "reason": .string("held")]))
        let id = try XCTUnwrap(helper.received?["request_id"] as? String)
        XCTAssertTrue(id.hasPrefix("saqlume-hook-"), id)
        let payload = try XCTUnwrap(helper.received?["payload"] as? [String: Any])
        XCTAssertEqual(Set(payload.keys), ["vendor", "session_id", "touches"])
    }

    /// A helper from before task 179 refuses the session's process, a key
    /// it does not know: the bridge asks again without it, and the phone
    /// stays guarded by the id (the fifth review of task 179).
    func testAHelperRefusingTheProcessIsAskedWithoutIt() throws {
        let helper = try GuardSocket(connections: 2) { request in
            let id = request["request_id"] as? String ?? ""
            let payload = request["payload"] as? [String: Any] ?? [:]
            if payload["process"] != nil {
                return #"{"protocol_version":1,"request_id":"\#(id)","type":"check_device_command","error":{"code":"invalid_payload","message":"process"}}"#
            }
            return #"{"protocol_version":1,"request_id":"\#(id)","type":"device_command_verdict","payload":{"verdict":"deny","reason":"held"}}"#
        }
        let request = DeviceGuard.request(
            vendor: .claude, sessionID: "s", process: ProcessIdentity(pid: 10, startTime: 1, uid: 501),
            touches: [DeviceCommandTouch(what: "install", device: nil, packageOnly: false, app: nil)])

        let answer = UnixSocketDeviceGuardLine(socketURL: helper.url).verdict(request)

        XCTAssertEqual(answer, .object(["verdict": .string("deny"), "reason": .string("held")]))
    }

    func testSocketRefusalLetsTheCommandGo() throws {
        let helper = try GuardSocket { id in
            #"{"protocol_version":1,"request_id":"\#(id)","type":"check_device_command","error":{"code":"invalid_payload","message":"no"}}"#
        }
        XCTAssertNil(UnixSocketDeviceGuardLine(socketURL: helper.url).verdict(Self.request()))
    }

    func testNoSocketGivesNilAtOnce() {
        let path = URL(fileURLWithPath: "/tmp/guard-\(UUID().uuidString.prefix(8)).sock")
        let started = Date()

        XCTAssertNil(UnixSocketDeviceGuardLine(socketURL: path).verdict(Self.request()))
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.2)
    }

    // MARK: - Helpers

    private static func deny(_ reason: String) -> JSONValue {
        .object(["verdict": .string("deny"), "reason": .string(reason)])
    }

    private static func request() -> [String: JSONValue] {
        DeviceGuard.request(vendor: .claude, sessionID: "session-1", touches: [
            DeviceCommandTouch(what: "adb shell", device: "R5CX", packageOnly: false, app: nil),
        ])
    }

    // MARK: - The helper's own files

    private func keeping(_ data: URL, line: StubDeviceGuardLine) -> DeviceGuard {
        DeviceGuard(
            line: line, environment: [:],
            settingsFiles: SettingsFileGuard(data: data, environment: ["HOME": "/nowhere"], language: { .en }))
    }

    private func call(_ tool: String, _ input: [String: Any], agent: String? = nil) throws -> Data {
        var call: [String: Any] = [
            "session_id": session, "cwd": "/tmp/project", "hook_event_name": "PreToolUse", "tool_name": tool,
            "tool_input": input,
        ]
        call["agent_id"] = agent
        return try JSONSerialization.data(withJSONObject: call)
    }

    /// Each vendor's tools that edit are denied a guarded file, a subagent's
    /// too, and the helper is asked nothing: with none there the file is as
    /// guarded (task 579).
    func testAnEditOfTheSettingsFileIsDeniedWithoutTheHelper() throws {
        let data = try temporaryFolder()
        let file = data.appendingPathComponent("settings.conf").path
        let line = StubDeviceGuardLine(answer: nil)
        let guardian = keeping(data, line: line)
        let patch = "*** Begin Patch\n*** Update File: \(file)\n@@\n-a\n+b\n*** End Patch"
        let calls: [(AgentVendor, String, [String: Any])] = [
            (.claude, "Edit", ["file_path": file, "old_string": "a", "new_string": "b"]),
            (.claude, "MultiEdit", ["file_path": file, "edits": [["old_string": "a", "new_string": "b"]]]),
            (.claude, "Write", ["file_path": file, "content": "a"]),
            (.claude, "NotebookEdit", ["notebook_path": file, "new_source": "a"]),
            (.claude, "Bash", ["command": "echo a > '\(file)'"]),
            (.codex, "apply_patch", ["command": patch]),
            (.codex, "apply_patch", ["command": ["apply_patch", patch]]),
            (.codex, "Bash", ["command": "echo a > '\(file)'"]),
        ]
        for (vendor, tool, input) in calls {
            for agent in [nil, "agent-1"] {
                let output = try XCTUnwrap(
                    guardian.answer(vendor: vendor, input: try call(tool, input, agent: agent)), "\(vendor) \(tool)")
                let printed = try XCTUnwrap(try JSONSerialization.jsonObject(with: output) as? [String: [String: Any]])
                let specific = try XCTUnwrap(printed["hookSpecificOutput"])
                XCTAssertEqual(specific["permissionDecision"] as? String, "deny", tool)
                XCTAssertTrue(
                    (specific["permissionDecisionReason"] as? String)?.contains("Only Saqlume writes") == true, tool)
            }
        }
        XCTAssertTrue(line.requests.isEmpty)
    }

    /// Any other file goes in silence, and an input that does not read lets
    /// the call go.
    func testAnEditOfAnotherFileIsSilent() throws {
        let data = try temporaryFolder()
        let line = StubDeviceGuardLine(answer: Self.deny("never"))
        let guardian = keeping(data, line: line)
        for (vendor, tool, input) in [
            (AgentVendor.claude, "Edit", ["file_path": "/tmp/project/settings.conf"] as [String: Any]),
            (.claude, "Edit", ["file_path": 1]), (.claude, "Write", [:]), (.codex, "apply_patch", ["command": 1]),
            (.codex, "Edit", ["file_path": data.appendingPathComponent("settings.conf").path]),
            (.claude, "Read", ["file_path": data.appendingPathComponent("settings.conf").path]),
        ] {
            XCTAssertNil(guardian.answer(vendor: vendor, input: try call(tool, input)), tool)
        }
        XCTAssertTrue(line.requests.isEmpty)
    }

    private func bash(_ command: String, cwd: String = "/tmp/project", tool: String = "Bash") -> Data {
        let input: [String: Any] = [
            "session_id": session,
            "transcript_path": "/Users/someone/.claude/projects/p/\(session).jsonl",
            "cwd": cwd,
            "permission_mode": "default",
            "hook_event_name": "PreToolUse",
            "tool_name": tool,
            "tool_input": ["command": command, "description": "Run it"],
        ]
        return try! JSONSerialization.data(withJSONObject: input)
    }

    private func noticeBox() throws -> LeaseNoticeBox {
        LeaseNoticeBox(socketURL: try temporaryFolder().appendingPathComponent("run/helper.sock"))
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("device-guard-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder.resolvingSymlinksInPath()
    }

    private func makeApp(in folder: URL, named name: String, id: String) throws -> URL {
        let app = folder.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: false)
        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": id], format: .xml, options: 0
        )
        try plist.write(to: app.appendingPathComponent("Info.plist"))
        return app
    }

    private func routeFixturePayload() throws -> [String: JSONValue] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("protocol/fixtures/requests/check_device_command.jsonl")
        let text = try String(contentsOf: url, encoding: .utf8)
        let envelope = try ProtocolCodec.decodeRequest(Data(text.utf8.prefix { $0 != UInt8(ascii: "\n") }))
        return envelope.payload
    }
}

/// A line that answers what it was given and keeps every question.
final class StubDeviceGuardLine: DeviceGuardLine, @unchecked Sendable {
    private let lock = NSLock()
    private let answer: JSONValue?
    private var asked: [[String: JSONValue]] = []

    init(answer: JSONValue?) {
        self.answer = answer
    }

    var requests: [[String: JSONValue]] { lock.withLock { asked } }

    func verdict(_ request: [String: JSONValue]) -> JSONValue? {
        lock.withLock { asked.append(request) }
        return answer
    }
}

private final class Results: @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [(Bool, String?)] = []

    var all: [(Bool, String?)] { lock.withLock { kept } }

    func append(_ plain: Bool, _ app: String?) {
        lock.withLock { kept.append((plain, app)) }
    }
}

/// A listening Unix socket that takes one connection, reads its one line
/// and writes the answer `reply` makes for its request id, if any — then
/// holds the connection open, as a helper with no more to say does. Shared
/// with `HookBridgeRunnerTests`, which runs the built bridge against it.
///
/// The serving thread holds only `State`, never the socket object, and owns
/// both descriptors: when the object goes it says stop, and the thread —
/// waiting in `poll`, not in `accept` — closes them within 50 ms, whether or
/// not anything ever connected.
final class GuardSocket: @unchecked Sendable {
    private final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var request: [String: Any]?
        private var stopped = false

        var received: [String: Any]? { lock.withLock { request } }
        var isStopped: Bool { lock.withLock { stopped } }

        func keep(_ request: [String: Any]) {
            lock.withLock { self.request = request }
        }

        func stop() {
            lock.withLock { stopped = true }
        }

        /// Waits up to 50 ms for `descriptor` to read; false once stopped.
        func readable(_ descriptor: Int32) -> Bool {
            while !isStopped {
                var poller = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
                if poll(&poller, 1, 50) > 0 { return true }
            }
            return false
        }
    }

    let url: URL
    private let state = State()

    var received: [String: Any]? { state.received }

    /// `trickle`: after the reply, a space every 0.2 s for 3 s and never a
    /// newline, a helper that is always about to answer. `ending` follows
    /// the reply: without the newline the answer is a line never finished.
    convenience init(
        at socketPath: URL? = nil,
        trickle: Bool = false,
        ending: String = "\n",
        reply: @escaping @Sendable (String) -> String?
    ) throws {
        try self.init(at: socketPath, trickle: trickle, ending: ending, connections: 1) { request in
            reply(request["request_id"] as? String ?? "")
        }
    }

    /// [connections] taken one after another, each answered by [respond]
    /// from its whole request; all but the last closed once answered.
    init(
        at socketPath: URL? = nil,
        trickle: Bool = false,
        ending: String = "\n",
        connections: Int,
        respond: @escaping @Sendable ([String: Any]) -> String?
    ) throws {
        url = socketPath ?? URL(fileURLWithPath: "/tmp/guard-\(UUID().uuidString.prefix(8)).sock")
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = url.path
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: path.utf8)
            buffer[path.utf8.count] = 0
        }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, listen(listener, 1) == 0 else {
            close(listener)
            throw POSIXError(.EADDRINUSE)
        }
        let state = state
        Thread.detachNewThread {
            defer { close(listener) }
            for turn in 1...max(connections, 1) {
            guard state.readable(listener) else { return }
            let accepted = accept(listener, nil, nil)
            guard accepted >= 0 else { return }
            defer { close(accepted) }
            keepTestSocketFromSigPipe(accepted)
            var pending = Data()
            var byte: UInt8 = 0
            while state.readable(accepted), read(accepted, &byte, 1) == 1, byte != UInt8(ascii: "\n") {
                pending.append(byte)
            }
            let request = (try? JSONSerialization.jsonObject(with: pending)) as? [String: Any] ?? [:]
            state.keep(request)
            if let line = respond(request) {
                let frame = Data((line + ending).utf8)
                _ = frame.withUnsafeBytes { write(accepted, $0.baseAddress!, frame.count) }
            }
            if trickle {
                var space = UInt8(ascii: " ")
                for _ in 0..<15 where !state.isStopped {
                    guard write(accepted, &space, 1) == 1 else { break }
                    usleep(200_000)
                }
            }
            if turn < connections { continue }
            // Held open, saying nothing more, until the socket object goes.
            while !state.isStopped { usleep(50_000) }
            }
        }
    }

    deinit {
        state.stop()
        unlink(url.path)
    }
}
