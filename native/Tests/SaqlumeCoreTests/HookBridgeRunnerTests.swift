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

final class HookBridgeRunnerTests: XCTestCase {
    func testRunnerSanitizesBeforeSendingOneExactHookEventJSONLFrame() throws {
        let input = try fixture(vendor: .codex, name: "pre-tool-use")
        let transport = RecordingHookBridgeTransport()
        let receivedAt = Date(timeIntervalSince1970: 1_787_318_055)
        let runner = HookBridgeRunner(
            receivedAt: { receivedAt },
            requestID: { "hook-request-1" }
        )

        let exitCode = runner.run(
            arguments: ["--vendor", "codex"],
            input: input,
            transport: transport
        )

        XCTAssertEqual(exitCode, 0)
        XCTAssertEqual(transport.frames.count, 1)
        let frame = try XCTUnwrap(transport.frames.first)
        XCTAssertEqual(frame.last, 0x0A)
        XCTAssertEqual(frame.dropLast().filter { $0 == 0x0A }.count, 0)
        let request = try ProtocolCodec.decodeRequest(Data(frame.dropLast()))
        XCTAssertEqual(request.requestID, "hook-request-1")
        XCTAssertEqual(request.type, "hook_event")
        let event = try ProtocolCodec.decodeDomain(HookEvent.self, from: request.payload)
        XCTAssertEqual(event.vendor, .codex)
        XCTAssertEqual(event.event, "PreToolUse")
        XCTAssertEqual(event.sessionID, "codex-pre-tool")
        XCTAssertEqual(event.cwdBasename, "saqlume")
        XCTAssertEqual(event.timestamp, receivedAt)

        let source = try XCTUnwrap(
            JSONSerialization.jsonObject(with: input) as? [String: Any]
        )
        let canaries = try XCTUnwrap(source["synthetic_test_canaries"] as? [String])
        for canary in canaries {
            XCTAssertFalse(frame.range(of: Data(canary.utf8)) != nil)
        }
        XCTAssertFalse(frame.range(of: input) != nil)
    }

    func testRunnerReturnsZeroAndSendsNothingForEveryRejectedInputPath() {
        let runner = HookBridgeRunner()
        let envelopeOverflowInput = Data(
            ("{\"session_id\":\"" + String(
                repeating: "s",
                count: HookSanitizer.maximumInputByteCount - 100
            ) + "\",\"cwd\":\"/tmp/p\",\"hook_event_name\":\"SessionStart\"}").utf8
        )
        XCTAssertLessThanOrEqual(
            envelopeOverflowInput.count,
            HookSanitizer.maximumInputByteCount
        )
        let cases: [([String], Data)] = [
            ([], validInput()),
            (["codex"], validInput()),
            (["--vendor", "unknown"], validInput()),
            (["--vendor", "codex", "extra"], validInput()),
            (["--vendor", "codex", "--vendor", "claude"], validInput()),
            (["--event", "PreToolUse"], validInput()),
            (["--event"], validInput()),
            (["--mode", "quiet", "--vendor", "codex"], validInput()),
            (["--vendor", "codex"], Data()),
            (["--vendor", "codex"], Data("not-json".utf8)),
            (["--vendor", "codex"], Data(repeating: 0x20,
                                           count: HookSanitizer.maximumInputByteCount + 1)),
            (["--vendor", "codex"], envelopeOverflowInput),
        ]

        for (arguments, input) in cases {
            let transport = RecordingHookBridgeTransport()
            XCTAssertEqual(
                runner.run(arguments: arguments, input: input, transport: transport),
                0
            )
            XCTAssertTrue(transport.frames.isEmpty)
        }
    }

    /// agy hands its hook a conversation and a tool call and never the name of
    /// the moment, so the handler that runs carries it. The vendor stays last in
    /// the command line whatever else grows in front of it: that is the suffix by
    /// which the configuration recognises a handler as Saqlume's.
    func testTheEventMayBeNamedOnTheCommandLineForTheVendorThatSendsItNoName() throws {
        let transport = RecordingHookBridgeTransport()
        let payload = Data(#"{"conversationId":"f4269583-6961-4e8b-b796-8ad3ceaddaa2"}"#.utf8)

        let exitCode = HookBridgeRunner(
            receivedAt: { Date(timeIntervalSince1970: 1_777_000_000) },
            requestID: { "request-1" }
        ).run(
            arguments: ["--event", "Stop", "--vendor", "agy"],
            input: payload,
            transport: transport
        )

        XCTAssertEqual(exitCode, 0)
        let frame = try XCTUnwrap(transport.frames.first)
        let envelope = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: frame) as? [String: Any]
        )
        let sent = try XCTUnwrap(envelope["payload"] as? [String: Any])
        XCTAssertEqual(sent["vendor"] as? String, "agy")
        XCTAssertEqual(sent["event"] as? String, "Stop")
        XCTAssertEqual(sent["session_id"] as? String, "f4269583-6961-4e8b-b796-8ad3ceaddaa2")
        XCTAssertEqual(sent["cwd_basename"] as? String, "")
    }

    /// The guard's command line is `… saqlume-hook --guard --vendor claude`:
    /// the one flag without a value in front, the vendor last as in every
    /// hook command Saqlume writes. The forms without it read as before.
    func testGuardFlagStandsBeforeTheVendorAndOldFormsStillRead() throws {
        let guarded = try XCTUnwrap(HookBridgeRunner.invocation(arguments: ["--guard", "--vendor", "claude"]))
        XCTAssertEqual(guarded.vendor, .claude)
        XCTAssertEqual(guarded.mode, .guard)
        XCTAssertTrue(HookBridgeRunner.isGuard(arguments: ["--guard", "--vendor", "claude"]))
        XCTAssertTrue(HookBridgeRunner.isGuard(arguments: ["--vendor", "codex", "--guard"]))

        let plain = try XCTUnwrap(HookBridgeRunner.invocation(arguments: ["--vendor", "claude"]))
        XCTAssertEqual(plain.mode, .event(nil))
        XCTAssertFalse(HookBridgeRunner.isGuard(arguments: ["--vendor", "claude"]))
        let named = try XCTUnwrap(HookBridgeRunner.invocation(arguments: ["--event", "Stop", "--vendor", "agy"]))
        XCTAssertEqual(named.mode, .event("Stop"))

        for refused in [
            ["--guard"],
            ["--guard", "--guard", "--vendor", "claude"],
            ["--guard", "claude"],
            ["--guard", "yes", "--vendor", "claude"],
            ["--vendor", "--guard", "claude"],
        ] {
            XCTAssertNil(HookBridgeRunner.invocation(arguments: refused), "\(refused)")
            XCTAssertFalse(HookBridgeRunner.isGuard(arguments: refused), "\(refused)")
        }
    }

    /// The status line's command is `… saqlume-hook --status-line --then
    /// '<the user's line>' --vendor claude`: one more flag without a value,
    /// the user's command one word of argv whatever it holds — spaces, `--`,
    /// a `--vendor claude` of its own — and the vendor last. `--then` belongs
    /// to the status line alone, and the status line goes with neither the
    /// guard nor an event.
    func testTheStatusLineFlagCarriesTheUsersCommandAsOneWord() throws {
        let bare = try XCTUnwrap(HookBridgeRunner.invocation(arguments: ["--status-line", "--vendor", "claude"]))
        XCTAssertEqual(bare.vendor, .claude)
        XCTAssertEqual(bare.mode, .statusLine(then: nil))

        let users = "x --vendor claude"
        let wrapped = try XCTUnwrap(HookBridgeRunner.invocation(
            arguments: ["--status-line", "--then", users, "--vendor", "claude"]
        ))
        XCTAssertEqual(wrapped.vendor, .claude)
        XCTAssertEqual(wrapped.mode, .statusLine(then: users))
        let flagLike = ["--status-line", "--then", "--guard", "--vendor", "claude"]
        XCTAssertEqual(HookBridgeRunner.invocation(arguments: flagLike)?.mode, .statusLine(then: "--guard"))
        XCTAssertFalse(HookBridgeRunner.isGuard(arguments: flagLike))
        XCTAssertEqual(
            HookBridgeRunner.invocation(arguments: ["--status-line", "--then", "", "--vendor", "claude"])?.mode,
            .statusLine(then: "")
        )

        for refused in [
            ["--then", "x", "--vendor", "claude"],
            ["--status-line", "--guard", "--vendor", "claude"],
            ["--guard", "--status-line", "--then", "x", "--vendor", "claude"],
            ["--status-line", "--event", "Stop", "--vendor", "claude"],
            ["--event", "Stop", "--then", "x", "--vendor", "claude"],
            ["--status-line", "--status-line", "--vendor", "claude"],
            ["--status-line", "--then", "x", "--then", "y", "--vendor", "claude"],
            ["--status-line", "--vendor", "claude", "--then"],
            ["--status-line", "yes", "--vendor", "claude"],
            ["--status-line"],
        ] {
            XCTAssertNil(HookBridgeRunner.invocation(arguments: refused), "\(refused)")
            XCTAssertFalse(HookBridgeRunner.isGuard(arguments: refused), "\(refused)")
        }

        // Nor is the status line an event: the event sender sends nothing for it.
        let transport = RecordingHookBridgeTransport()
        XCTAssertEqual(
            HookBridgeRunner().run(
                arguments: ["--status-line", "--vendor", "claude"],
                input: try fixture(vendor: .claude, name: "stop"),
                transport: transport
            ),
            0
        )
        XCTAssertEqual(transport.attemptCount, 0)
    }

    /// `--guard` with `--event` is two configurations mixed up. The bridge
    /// does neither: it is not the guard, so it prints nothing, and it sends
    /// no event, so a line it cannot read counts nothing.
    func testTheGuardWithAnEventIsNeitherGuardNorEvent() throws {
        let arguments = ["--guard", "--event", "Stop", "--vendor", "agy"]
        XCTAssertNil(HookBridgeRunner.invocation(arguments: arguments))
        XCTAssertFalse(HookBridgeRunner.isGuard(arguments: arguments))
        XCTAssertNil(HookBridgeRunner.invocation(arguments: ["--event", "Stop", "--guard", "--vendor", "claude"]))

        let transport = RecordingHookBridgeTransport()
        let payload = Data(#"{"conversationId":"f4269583-6961-4e8b-b796-8ad3ceaddaa2"}"#.utf8)
        XCTAssertEqual(HookBridgeRunner().run(arguments: arguments, input: payload, transport: transport), 0)
        XCTAssertEqual(transport.attemptCount, 0)

        let line = StubDeviceGuardLine(answer: .object(["verdict": .string("deny"), "reason": .string("held")]))
        let input = try JSONSerialization.data(withJSONObject: [
            "session_id": "session-1", "cwd": "/tmp/project",
            "tool_name": "Bash", "tool_input": ["command": "adb -s R5CX shell ls"],
        ] as [String: Any])
        XCTAssertNil(HookBridgeRunner().guardAnswer(
            arguments: ["--guard", "--event", "PreToolUse", "--vendor", "claude"],
            input: input, line: line, environment: [:]
        ))
        XCTAssertTrue(line.requests.isEmpty)
    }

    /// The guard sends no event: the events go by the asynchronous hook as
    /// before, and a guard that sent one too would count every command twice.
    func testTheGuardSendsNoEvent() throws {
        let transport = RecordingHookBridgeTransport()
        let input = try fixture(vendor: .codex, name: "pre-tool-use")

        XCTAssertEqual(
            HookBridgeRunner().run(arguments: ["--guard", "--vendor", "codex"], input: input, transport: transport),
            0
        )
        XCTAssertEqual(transport.attemptCount, 0)
        XCTAssertTrue(transport.frames.isEmpty)
    }

    func testTheGuardAnswersOnlyUnderItsFlag() throws {
        let input = try JSONSerialization.data(withJSONObject: [
            "session_id": "session-1", "cwd": "/tmp/project", "hook_event_name": "PreToolUse",
            "tool_name": "Bash", "tool_input": ["command": "adb -s R5CX shell ls"],
        ] as [String: Any])
        let deny = JSONValue.object(["verdict": .string("deny"), "reason": .string("held")])

        let line = StubDeviceGuardLine(answer: deny)
        let output = try XCTUnwrap(HookBridgeRunner().guardAnswer(
            arguments: ["--guard", "--vendor", "claude"], input: input, line: line, environment: [:]
        ))
        let printed = try XCTUnwrap(try JSONSerialization.jsonObject(with: output) as? [String: Any])
        let specific = try XCTUnwrap(printed["hookSpecificOutput"] as? [String: Any])
        XCTAssertEqual(specific["permissionDecision"] as? String, "deny")
        XCTAssertEqual(specific["permissionDecisionReason"] as? String, "saqlume: held")
        XCTAssertEqual(line.requests.count, 1)

        let unguarded = StubDeviceGuardLine(answer: deny)
        for arguments in [["--vendor", "claude"], ["--guard"], []] {
            XCTAssertNil(HookBridgeRunner().guardAnswer(
                arguments: arguments, input: input, line: unguarded, environment: [:]
            ))
        }
        XCTAssertTrue(unguarded.requests.isEmpty)
    }

    /// The end of a turn under the guard's flag is the stop guard's
    /// (`SummaryStopGuard`): a summary the helper left due sends the turn
    /// back once, in the shape Claude Code and Codex both read from `Stop`.
    /// Nothing due and agy, which has no guard, let it end.
    func testTheStopGuardSendsTheTurnBackOnceWhenTheSummaryIsDue() throws {
        let run = FileManager.default.temporaryDirectory
            .appendingPathComponent("stop-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: run) }
        let socket = run.appendingPathComponent("helper.sock")
        let due = LeaseNoticeBox(socketURL: socket, folder: LeaseNoticeBox.summaryDueFolder)
        func stop(_ vendor: AgentVendor, active: Bool = false, flag: Bool = true) throws -> Data? {
            let input = try JSONSerialization.data(withJSONObject: [
                "session_id": "session-1", "cwd": "/tmp/project", "hook_event_name": "Stop",
                "stop_hook_active": active,
            ] as [String: Any])
            return HookBridgeRunner().guardAnswer(
                arguments: (flag ? ["--guard"] : []) + ["--vendor", vendor.rawValue], input: input, socketURL: socket
            )
        }

        for vendor in [AgentVendor.claude, .codex] {
            XCTAssertNil(try stop(vendor), "nothing due, \(vendor)")

            try due.put("due", vendor: vendor, sessionID: "session-1")
            XCTAssertNil(try stop(vendor, flag: false), "the event handler's line, \(vendor)")
            let output = try XCTUnwrap(try stop(vendor), "\(vendor)")
            XCTAssertEqual(output.last, 0x0A)
            let printed = try XCTUnwrap(try JSONSerialization.jsonObject(with: output) as? [String: Any])
            XCTAssertEqual(Set(printed.keys), ["decision", "reason"], "\(vendor)")
            XCTAssertEqual(printed["decision"] as? String, "block", "\(vendor)")
            let reason = try XCTUnwrap(printed["reason"] as? String)
            XCTAssertTrue(reason.hasPrefix("Saqlume: you have not passed suggestions in set_summary"), reason)
            XCTAssertNil(try stop(vendor), "once a message, \(vendor)")
        }

        try due.put("due", vendor: .agy, sessionID: "session-1")
        XCTAssertNil(try stop(.agy))
    }

    /// Task 569: a turn sent back already goes back once more when a notice
    /// was left since, as by a background task that ended in it: the report
    /// after it had no suggestions of its own. The notice is taken, so it
    /// goes back no third time, and a quiet end of it is let be.
    func testATurnSentBackGoesBackAgainForANoticeLeftSince() throws {
        let run = FileManager.default.temporaryDirectory
            .appendingPathComponent("again-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: run) }
        let due = LeaseNoticeBox(
            socketURL: run.appendingPathComponent("helper.sock"), folder: LeaseNoticeBox.summaryDueFolder)
        let stopGuard = SummaryStopGuard(due: due)
        func stop(_ vendor: AgentVendor, said: String, active: Bool) throws -> String? {
            let input = try JSONSerialization.data(withJSONObject: [
                "session_id": "s", "hook_event_name": "Stop", "stop_hook_active": active,
                "last_assistant_message": said,
            ] as [String: Any])
            return stopGuard.answer(vendor: vendor, input: input).map { String(decoding: $0, as: UTF8.self) }
        }
        let report = "The full check has passed, and the branch is ready to be landed on main."
        for vendor in [AgentVendor.claude, .codex] {
            try due.put("due", vendor: vendor, sessionID: "s")
            XCTAssertNotNil(try stop(vendor, said: report, active: false), "\(vendor)")
            XCTAssertNil(try stop(vendor, said: report, active: true), "nothing left since, \(vendor)")

            try due.put(SummaryStopGuard.noticeTurnMark, vendor: vendor, sessionID: "s")
            let again = try XCTUnwrap(stop(vendor, said: report, active: true), "\(vendor)")
            XCTAssertTrue(again.contains("in a turn they did not start"), again)
            XCTAssertNil(try stop(vendor, said: report, active: true), "once a notice, \(vendor)")

            try due.put(SummaryStopGuard.noticeTurnMark, vendor: vendor, sessionID: "s")
            XCTAssertNil(try stop(vendor, said: "Still running.", active: true), "quiet, \(vendor)")
            XCTAssertNil(due.read(vendor: vendor, sessionID: "s"), "\(vendor)")

            try due.put("due", vendor: vendor, sessionID: "s")
            let asked = try XCTUnwrap(stop(vendor, said: report, active: true), "the owner's message, \(vendor)")
            XCTAssertTrue(asked.contains("since the owner's last message"), asked)
        }
    }

    /// Task 447: what the session owes the tracker's feeds comes in the same
    /// one word as its suggestions, once; a turn of the vendor's second round
    /// leaves it.
    func testTheStopGuardAsksOnceForWhatTheFeedIsOwed() throws {
        let run = FileManager.default.temporaryDirectory
            .appendingPathComponent("feed-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: run) }
        let socket = run.appendingPathComponent("helper.sock")
        let feeds = LeaseNoticeBox(socketURL: socket, folder: LeaseNoticeBox.feedDueFolder)
        let due = LeaseNoticeBox(socketURL: socket, folder: LeaseNoticeBox.summaryDueFolder)
        let input = try JSONSerialization.data(withJSONObject: [
            "session_id": "session-1", "cwd": "/tmp/project", "hook_event_name": "Stop", "stop_hook_active": false,
        ] as [String: Any])
        for vendor in [AgentVendor.claude, .codex] {
            func stop() throws -> String? {
                let answer = HookBridgeRunner().guardAnswer(
                    arguments: ["--guard", "--vendor", vendor.rawValue], input: input, socketURL: socket)
                guard let answer else { return nil }
                return (try JSONSerialization.jsonObject(with: answer) as? [String: Any])?["reason"] as? String
            }
            try feeds.post(FeedDue.words.notice, vendor: vendor, sessionID: "session-1")
            var reason = try XCTUnwrap(try stop())
            XCTAssertTrue(reason.contains("If the owner's words to you changed a decision"), reason)
            XCTAssertFalse(reason.contains("from the tracker's feed"), reason)
            XCTAssertNil(try stop(), "once")

            try feeds.post(FeedDue.answer("task 7").notice, vendor: vendor, sessionID: "session-1")
            try feeds.post(FeedDue.words.notice, vendor: vendor, sessionID: "session-1")
            try due.put("due", vendor: vendor, sessionID: "session-1")
            reason = try XCTUnwrap(try stop())
            XCTAssertTrue(reason.contains("from the tracker's feed (task 7)"), reason)
            XCTAssertTrue(reason.contains("If the owner's words to you changed a decision"), reason)
            XCTAssertTrue(reason.contains("you have not passed suggestions"), reason)
            XCTAssertNil(try stop(), "one word for all")
        }
    }

    /// A turn the stop guard sends back is told to the helper
    /// (`HookEvent.stopSentBack`): the `Stop` the event sender says beside it
    /// is not the turn's end. A turn the guard lets end says nothing, and the
    /// helper's door takes the word only from a vendor with a guard.
    func testATurnSentBackIsToldToTheHelper() throws {
        let run = FileManager.default.temporaryDirectory
            .appendingPathComponent("sent-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: run) }
        let due = LeaseNoticeBox(
            socketURL: run.appendingPathComponent("helper.sock"), folder: LeaseNoticeBox.summaryDueFolder
        )
        let moment = Date(timeIntervalSince1970: 1_787_318_055)
        let runner = HookBridgeRunner(
            receivedAt: { moment }, requestID: { "hook-request-1" }, report: { XCTFail("\($0)") }
        )
        let input = try JSONSerialization.data(withJSONObject: [
            "session_id": "session-1", "cwd": "/tmp/project", "hook_event_name": "Stop",
            "stop_hook_active": false,
        ] as [String: Any])
        func stop(_ vendor: AgentVendor) -> (answer: Data?, frames: [Data]) {
            let transport = RecordingHookBridgeTransport()
            let answer = runner.guardAnswer(
                arguments: ["--guard", "--vendor", vendor.rawValue], input: input,
                guardian: DeviceGuard(line: StubDeviceGuardLine(answer: .object([:])), environment: [:]),
                stopGuard: SummaryStopGuard(due: due), startedAt: .now(), events: transport
            )
            return (answer, transport.frames)
        }

        let ended = stop(.claude)
        XCTAssertNil(ended.answer)
        XCTAssertTrue(ended.frames.isEmpty, "a turn that ends says nothing")
        for vendor in [AgentVendor.claude, .codex] {
            try due.put("due", vendor: vendor, sessionID: "session-1")
            let (answer, frames) = stop(vendor)
            XCTAssertNotNil(answer, "\(vendor)")
            XCTAssertEqual(frames.count, 1, "\(vendor)")
            let frame = try XCTUnwrap(frames.first)
            XCTAssertEqual(frame.last, 0x0A)
            let request = try ProtocolCodec.decodeRequest(Data(frame.dropLast()))
            XCTAssertEqual(request.type, "hook_event")
            let event = try ProtocolCodec.decodeDomain(HookEvent.self, from: request.payload)
            XCTAssertEqual(event.vendor, vendor)
            XCTAssertEqual(event.event, HookEvent.stopSentBack)
            XCTAssertEqual(event.sessionID, "session-1")
            XCTAssertEqual(event.cwdBasename, "project")
            XCTAssertEqual(event.timestamp, moment)
            XCTAssertNoThrow(try HelperRouteRequest.decode(kind: .hookEvent, payload: request.payload), "\(vendor)")
            var agy = request.payload
            agy["vendor"] = .string("agy")
            XCTAssertThrowsError(try HelperRouteRequest.decode(kind: .hookEvent, payload: agy))
        }

        // The agent's own moment, when the input has one, is the word's as
        // it is the stop's: the sender stamps its `Stop` with it.
        let said = moment.addingTimeInterval(-2)
        let stamped = try JSONSerialization.data(withJSONObject: [
            "session_id": "session-1", "cwd": "/tmp/project", "hook_event_name": "Stop",
            "stop_hook_active": false, "timestamp": ProtocolCodec.wireMoment(said),
        ] as [String: Any])
        try due.put("due", vendor: .codex, sessionID: "session-1")
        let transport = RecordingHookBridgeTransport()
        XCTAssertNotNil(runner.guardAnswer(
            arguments: ["--guard", "--vendor", "codex"], input: stamped,
            guardian: DeviceGuard(line: StubDeviceGuardLine(answer: .object([:])), environment: [:]),
            stopGuard: SummaryStopGuard(due: due), startedAt: .now(), events: transport
        ))
        let request = try ProtocolCodec.decodeRequest(Data(try XCTUnwrap(transport.frames.first).dropLast()))
        XCTAssertEqual(try ProtocolCodec.decodeDomain(HookEvent.self, from: request.payload).timestamp, said)

        // With none, the word carries the moment the guard was asked, as the
        // sender's `Stop` does — not the moment its thought was over. Found
        // by the second codex review of 2026-12-03.
        let thought = moment.addingTimeInterval(2)
        let thinking = HookBridgeRunner(
            receivedAt: { due.read(vendor: .claude, sessionID: "session-1") == nil ? thought : moment },
            requestID: { "hook-request-2" }, report: { XCTFail("\($0)") }
        )
        try due.put("due", vendor: .claude, sessionID: "session-1")
        let told = RecordingHookBridgeTransport()
        XCTAssertNotNil(thinking.guardAnswer(
            arguments: ["--guard", "--vendor", "claude"], input: input,
            guardian: DeviceGuard(line: StubDeviceGuardLine(answer: .object([:])), environment: [:]),
            stopGuard: SummaryStopGuard(due: due), startedAt: .now(), events: told
        ))
        let word = try ProtocolCodec.decodeRequest(Data(try XCTUnwrap(told.frames.first).dropLast()))
        XCTAssertEqual(try ProtocolCodec.decodeDomain(HookEvent.self, from: word.payload).timestamp, moment)
    }

    /// The guard an agent runs is the one with the helper's socket, and it
    /// is that one that has to tell the helper: a word sent back through a
    /// listening socket arrives there. Found missing by the codex review of
    /// 2026-12-03 — the guard's door without its transport passed every case.
    func testTheInstalledGuardTellsTheHelperThroughItsSocket() throws {
        let listener = try HookTestListener()
        defer { listener.close() }
        let due = LeaseNoticeBox(socketURL: listener.socketURL, folder: LeaseNoticeBox.summaryDueFolder)
        try due.put("due", vendor: .claude, sessionID: "session-1")
        let input = try JSONSerialization.data(withJSONObject: [
            "session_id": "session-1", "cwd": "/tmp/project", "hook_event_name": "Stop",
            "stop_hook_active": false,
        ] as [String: Any])

        XCTAssertNotNil(HookBridgeRunner().guardAnswer(
            arguments: ["--guard", "--vendor", "claude"], input: input, socketURL: listener.socketURL
        ))

        var received = Data()
        let deadline = Date().addingTimeInterval(5)
        while received.filter({ $0 == 0x0A }).count < 2, Date() < deadline {
            received = listener.receive(byteCount: received.count + 1, timeout: 0.1) ?? received
        }
        let requests = try received.split(separator: 0x0A).map { try ProtocolCodec.decodeRequest(Data($0)) }
        // It asks whether the turn owes a word of its wait (task 529), and
        // a helper that does not answer costs only that.
        XCTAssertEqual(requests.map(\.type), ["check_turn_end", "hook_event"])
        let request = try XCTUnwrap(requests.last, "nothing reached the helper")
        let event = try ProtocolCodec.decodeDomain(HookEvent.self, from: request.payload)
        XCTAssertEqual(event.event, HookEvent.stopSentBack)
        XCTAssertEqual(event.sessionID, "session-1")
    }

    /// A command too long to read is one the guard lets go, and no event of
    /// the guard's was lost: nothing is reported.
    func testAnInputTooLargeForTheGuardIsNotReported() {
        var reported: [HookDeliveryFailure] = []
        let runner = HookBridgeRunner(
            receivedAt: { Date(timeIntervalSince1970: 1_787_318_055) },
            requestID: { "hook-request-1" },
            report: { reported.append($0) }
        )

        runner.reportInputTooLarge(arguments: ["--guard", "--vendor", "claude"])

        XCTAssertTrue(reported.isEmpty)
    }

    /// «сессии, как я вижу, и ты в том числе, забывают обновлять
    /// set_summary» (the owner, 2026-11-07): the owner's message is answered
    /// with a word that reminds the session of its summary, in the shape both
    /// Claude Code and Codex 0.167 read (`user-prompt-submit.command.output`).
    func testTheOwnersMessageIsAnsweredWithAReminderOfTheSummary() throws {
        func answer(_ vendor: AgentVendor, _ input: Data, transport: RecordingHookBridgeTransport) -> Data {
            var said = Data()
            HookBridgeRunner().run(
                arguments: ["--vendor", vendor.rawValue],
                input: input,
                transport: transport,
                output: { said.append($0) }
            )
            return said
        }

        for vendor in [AgentVendor.claude, .codex] {
            let said = answer(
                vendor, try fixture(vendor: vendor, name: "user-prompt-submit"),
                transport: RecordingHookBridgeTransport()
            )
            XCTAssertEqual(said.last, 0x0A, "\(vendor)")
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: said) as? [String: Any])
            XCTAssertEqual(Set(object.keys), ["hookSpecificOutput"])
            let specific = try XCTUnwrap(object["hookSpecificOutput"] as? [String: Any])
            XCTAssertEqual(Set(specific.keys), ["hookEventName", "additionalContext"])
            XCTAssertEqual(specific["hookEventName"] as? String, "UserPromptSubmit")
            XCTAssert((specific["additionalContext"] as? String)?.contains("set_summary") == true)
        }

        // Nothing for another event, for a turn the program began, or when
        // the helper did not hear it: no summary could be shown then.
        XCTAssert(answer(
            .codex, try fixture(vendor: .codex, name: "pre-tool-use"),
            transport: RecordingHookBridgeTransport()
        ).isEmpty)
        var notice = try XCTUnwrap(JSONSerialization.jsonObject(
            with: try fixture(vendor: .claude, name: "user-prompt-submit")
        ) as? [String: Any])
        notice["prompt"] = "<task-notification> <task-id>b1</task-id>"
        XCTAssert(answer(
            .claude, try JSONSerialization.data(withJSONObject: notice),
            transport: RecordingHookBridgeTransport()
        ).isEmpty)
        XCTAssert(answer(
            .claude, try fixture(vendor: .claude, name: "user-prompt-submit"),
            transport: RecordingHookBridgeTransport(error: HookBridgeFixtureError.unavailable)
        ).isEmpty)
    }

    func testRunnerReturnsZeroWhenTransportFailsWithoutEchoingRawInput() {
        let transport = RecordingHookBridgeTransport(error: HookBridgeFixtureError.unavailable)

        let exitCode = HookBridgeRunner().run(
            arguments: ["--vendor", "claude"],
            input: validInput(),
            transport: transport
        )

        XCTAssertEqual(exitCode, 0)
        XCTAssertEqual(transport.attemptCount, 1)
        XCTAssertTrue(transport.frames.isEmpty)
    }

    /// A lost event used to leave no trace anywhere: the hook swallowed the
    /// error, exited zero, and the helper had nothing to miss. The owner met the
    /// cost of that on 2026-09-11 — thirteen events of one session never
    /// arrived, and the only way to find out was to time the row's ten-minute
    /// expiry backwards. Saying it out loud is what turns that into a glance.
    func testALostEventIsSaidOutLoudRatherThanSwallowed() throws {
        let input = try fixture(vendor: .codex, name: "pre-tool-use")
        var reported: [HookDeliveryFailure] = []
        let runner = HookBridgeRunner(
            receivedAt: { Date(timeIntervalSince1970: 1_787_318_055) },
            requestID: { "hook-request-1" },
            report: { reported.append($0) }
        )

        let lost = runner.run(
            arguments: ["--vendor", "codex"],
            input: input,
            transport: RecordingHookBridgeTransport(error: HookBridgeFixtureError.unavailable)
        )

        XCTAssertEqual(lost, 0, "the agent is never held up by this, whatever happened")
        XCTAssertEqual(reported.count, 1)
        let failure = try XCTUnwrap(reported.first)
        XCTAssertEqual(failure.event, "PreToolUse")
        XCTAssertEqual(failure.vendor, "codex")
        XCTAssertEqual(failure.sessionID, "codex-pre-tool")
        XCTAssertFalse(failure.reason.isEmpty, "and why, so the next one is not guessed at")

        reported.removeAll()
        let delivered = runner.run(
            arguments: ["--vendor", "codex"],
            input: input,
            transport: RecordingHookBridgeTransport()
        )

        XCTAssertEqual(delivered, 0)
        XCTAssertTrue(reported.isEmpty, "an event that arrived is not news")
    }

    func testBoundedInputReaderAcceptsTheLimitAndRejectsTheNextByte() throws {
        let accepted = Data(repeating: 0x61, count: 16)
        XCTAssertEqual(try readThroughPipe(accepted, maximumByteCount: 16), accepted)

        let oversized = Data(repeating: 0x62, count: 17)
        XCTAssertNil(try readThroughPipe(oversized, maximumByteCount: 16))
    }

    /// The agent is on the other end of this pipe, still writing.
    ///
    /// A payload larger than the limit used to end the reading there and then:
    /// the hook exited with the rest of the input still in flight, and whatever
    /// the agent made of a pipe whose far end had gone was the agent's business.
    /// Codex writes a hook's input before it reads the hook's answer and does
    /// not count that phase against the hook's timeout, so the one refusal we
    /// have is also the one moment we hand the agent a surprise — and it is
    /// `SessionEnd`, the hook it waits for, that would pay. Dropping the input
    /// is the decision; leaving it unread is not part of it.
    func testInputPastTheLimitIsDrainedRatherThanLeftInThePipe() throws {
        var descriptors = [Int32](repeating: -1, count: 2)
        guard Libc.pipe(&descriptors) == 0 else { throw HookBridgeFixtureError.pipeFailed }
        defer { Libc.close(descriptors[0]) }
        _ = keepPipeFromSigPipe(descriptors[1])

        // Past the pipe's own buffer, so the writer really does have to wait for
        // a reader: a payload that fits in the buffer proves nothing.
        let payload = Data(repeating: 0x63, count: 256 * 1024)
        let writing = descriptors[1]
        let written = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            payload.withUnsafeBytes { bytes in
                var offset = 0
                while offset < bytes.count {
                    let count = Libc.write(
                        writing,
                        bytes.baseAddress!.advanced(by: offset),
                        bytes.count - offset
                    )
                    if count <= 0 { break }
                    offset += count
                }
            }
            Libc.close(writing)
            written.signal()
        }

        let outcome = BoundedHookInputReader.read(
            descriptor: descriptors[0],
            maximumByteCount: 16
        )

        XCTAssertEqual(outcome, .tooLarge)
        XCTAssertEqual(
            written.wait(timeout: .now() + 5),
            .success,
            "the agent finished writing rather than standing at a pipe nobody reads"
        )
    }

    /// The status line hands the user's line what fits of an input past its
    /// limit, and reads the rest all the same: Claude Code is the writer, and
    /// a pipe nobody reads would hold it as it would hold an agent. Within
    /// the limit, the input whole.
    func testTheStatusLineKeepsTheFirstBytesAndDrainsTheRest() throws {
        var descriptors = [Int32](repeating: -1, count: 2)
        guard Libc.pipe(&descriptors) == 0 else { throw HookBridgeFixtureError.pipeFailed }
        defer { Libc.close(descriptors[0]) }
        _ = keepPipeFromSigPipe(descriptors[1])
        let payload = Data((0..<(256 * 1024)).map { UInt8(truncatingIfNeeded: $0) })
        let writing = descriptors[1]
        let written = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            payload.withUnsafeBytes { bytes in
                var offset = 0
                while offset < bytes.count {
                    let count = Libc.write(
                        writing,
                        bytes.baseAddress!.advanced(by: offset),
                        bytes.count - offset
                    )
                    if count <= 0 { break }
                    offset += count
                }
            }
            Libc.close(writing)
            written.signal()
        }

        let kept = BoundedHookInputReader.readPrefix(
            descriptor: descriptors[0], maximumByteCount: 20_000, by: .now() + .seconds(5)
        )

        XCTAssertEqual(kept, .ended(payload.prefix(20_000)))
        XCTAssertEqual(
            written.wait(timeout: .now() + 5),
            .success,
            "Claude Code finished writing rather than standing at a pipe nobody reads"
        )

        let whole = Data(repeating: 0x64, count: 16)
        var small = [Int32](repeating: -1, count: 2)
        guard Libc.pipe(&small) == 0 else { throw HookBridgeFixtureError.pipeFailed }
        defer { Libc.close(small[0]) }
        XCTAssertEqual(whole.withUnsafeBytes { Libc.write(small[1], $0.baseAddress, $0.count) }, 16)
        Libc.close(small[1])
        XCTAssertEqual(
            BoundedHookInputReader.readPrefix(descriptor: small[0], maximumByteCount: 16, by: nil),
            .ended(whole)
        )
    }

    /// An input still open at the deadline is what was read of it by then,
    /// nothing included, and the status line still has its user's line run
    /// on it; the guard, reading the same way, finds such an input
    /// unreadable.
    func testAnInputStillOpenAtTheDeadlineIsWhatWasReadOfIt() throws {
        for written in [Data(#"{"session_id""#.utf8), Data()] {
            var ends = [Int32](repeating: -1, count: 2)
            guard Libc.pipe(&ends) == 0 else { throw HookBridgeFixtureError.pipeFailed }
            defer {
                Libc.close(ends[0])
                Libc.close(ends[1])
            }
            XCTAssertEqual(written.withUnsafeBytes { Libc.write(ends[1], $0.baseAddress, $0.count) }, written.count)

            XCTAssertEqual(
                BoundedHookInputReader.readPrefix(
                    descriptor: ends[0], maximumByteCount: 1_024, by: .now() + .milliseconds(100)
                ),
                .open(written)
            )
            XCTAssertEqual(
                BoundedHookInputReader.read(descriptor: ends[0], by: .now() + .milliseconds(100)),
                .unreadable
            )
        }
    }

    /// The same silence the delivery failures were given a voice for.
    ///
    /// An input past the limit is an event that did not arrive, and it used to
    /// leave even less behind than a failed send: the hook returned nothing to
    /// run and nothing was said. The event name cannot be known — it is inside
    /// the payload that was refused — but the vendor is on the command line,
    /// and a vendor with a time is enough to go looking.
    func testAnInputPastTheLimitIsSaidOutLoudRatherThanSwallowed() throws {
        var reported: [HookDeliveryFailure] = []
        let runner = HookBridgeRunner(
            receivedAt: { Date(timeIntervalSince1970: 1_787_318_055) },
            requestID: { "hook-request-1" },
            report: { reported.append($0) }
        )

        runner.reportInputTooLarge(arguments: ["--vendor", "codex"])

        XCTAssertEqual(reported.count, 1)
        let failure = try XCTUnwrap(reported.first)
        XCTAssertEqual(failure.vendor, "codex")
        XCTAssertFalse(failure.reason.isEmpty, "and why, so the next one is not guessed at")

        reported.removeAll()
        runner.reportInputTooLarge(arguments: ["--nonsense", "codex"])

        XCTAssertTrue(reported.isEmpty, "nothing is said about a hook this build cannot name")
    }

    func testSocketTransportHandlesPartialAndWouldBlockWritesWithinDeadline() throws {
        let operations = FakeHookSocketOperations(
            connectResults: [.connected],
            writeResults: [.written(3), .wouldBlock, .written(4)]
        )
        let transport = UnixSocketHookTransport(
            socketURL: URL(fileURLWithPath: "/tmp/helper.sock"),
            connectTimeoutMilliseconds: 150,
            writeTimeoutMilliseconds: 150,
            operations: operations,
            nowNanoseconds: { 1_000_000_000 }
        )

        try transport.send(Data("1234567".utf8))

        XCTAssertEqual(operations.writeOffsets, [0, 3, 3])
        XCTAssertEqual(operations.waitTimeouts.count, 1)
        XCTAssertGreaterThan(try XCTUnwrap(operations.waitTimeouts.first), 0)
        XCTAssertLessThanOrEqual(try XCTUnwrap(operations.waitTimeouts.first), 150)
        XCTAssertEqual(operations.closeCount, 1)
    }

    func testSocketTransportBoundsConnectAndWriteWaitsTo150Milliseconds() throws {
        let connectOperations = FakeHookSocketOperations(
            connectResults: [.inProgress],
            waitResults: [false]
        )
        let connectTransport = UnixSocketHookTransport(
            socketURL: URL(fileURLWithPath: "/tmp/helper.sock"),
            connectTimeoutMilliseconds: 500,
            writeTimeoutMilliseconds: 500,
            operations: connectOperations,
            nowNanoseconds: { 2_000_000_000 }
        )

        XCTAssertThrowsError(try connectTransport.send(Data("x".utf8)))
        XCTAssertEqual(connectOperations.waitTimeouts, [150])
        XCTAssertTrue(connectOperations.writeOffsets.isEmpty)

        let writeOperations = FakeHookSocketOperations(
            connectResults: [.connected],
            writeResults: [.wouldBlock],
            waitResults: [false]
        )
        let writeTransport = UnixSocketHookTransport(
            socketURL: URL(fileURLWithPath: "/tmp/helper.sock"),
            connectTimeoutMilliseconds: 500,
            writeTimeoutMilliseconds: 500,
            operations: writeOperations,
            nowNanoseconds: { 3_000_000_000 }
        )

        XCTAssertThrowsError(try writeTransport.send(Data("x".utf8)))
        XCTAssertEqual(writeOperations.waitTimeouts, [150])
    }

    func testSocketTransportRejectsZeroProgressAndExpiredDeadlines() {
        let zeroWrite = FakeHookSocketOperations(
            connectResults: [.connected],
            writeResults: [.written(0)]
        )
        XCTAssertThrowsError(try makeTransport(operations: zeroWrite).send(Data("x".utf8)))

        var instants: [UInt64] = [0, 0, 151_000_000]
        let expired = FakeHookSocketOperations(
            connectResults: [.connected],
            writeResults: [.interrupted]
        )
        let transport = UnixSocketHookTransport(
            socketURL: URL(fileURLWithPath: "/tmp/helper.sock"),
            connectTimeoutMilliseconds: 150,
            writeTimeoutMilliseconds: 150,
            operations: expired,
            nowNanoseconds: { instants.removeFirst() }
        )
        XCTAssertThrowsError(try transport.send(Data("x".utf8)))
    }

    func testMissingHelperReturnsZeroWellInsideHookBudget() {
        let missingSocket = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("helper.sock")
        let start = Date()

        let exitCode = HookBridgeRunner().run(
            arguments: ["--vendor", "codex"],
            input: validInput(),
            transport: UnixSocketHookTransport(socketURL: missingSocket)
        )

        XCTAssertEqual(exitCode, 0)
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.4)
    }

    /// The frame every hook event takes, through the system calls that actually
    /// carry it. Every other case here replaces those calls with a double, so the
    /// one path an agent's hook really runs was exercised only by spawning the hook
    /// binary — which measures the built product rather than this code.
    ///
    /// Returning without throwing is the whole contract: the transport raises
    /// `deadlineExceeded` rather than blocking, so a send that came back is a send
    /// that stayed inside the hook's budget.
    func testAFrameGoesThroughTheRealSystemCallsToAListeningHelper() throws {
        let listener = try HookTestListener()
        defer { listener.close() }
        let frame = Data(#"{"event":"SessionStart"}"#.utf8) + Data([0x0A])

        try UnixSocketHookTransport(socketURL: listener.socketURL).send(frame)

        XCTAssertEqual(listener.receive(byteCount: frame.count), frame)
    }

    /// An empty frame is not written at all: opening a socket to say nothing would
    /// cost the agent a connection on every event the sanitizer rejected.
    func testAnEmptyFrameOpensNoSocketAtAll() throws {
        let listener = try HookTestListener()
        defer { listener.close() }

        try UnixSocketHookTransport(socketURL: listener.socketURL).send(Data())

        XCTAssertNil(
            listener.receive(byteCount: 1, timeout: 0.2),
            "an empty frame still reached the helper"
        )
    }

    /// A system that will not give the hook a socket, or will not make it
    /// non-blocking, has to fail the send at once. A blocking descriptor is the one
    /// way this code could hang, and hanging is the failure that costs the agent
    /// rather than Saqlume.
    func testASocketTheSystemWillNotGiveOrMakeNonblockingFailsTheSendAtOnce() {
        let refused = FakeHookSocketOperations(connectResults: [], descriptor: -1)
        let blocking = FakeHookSocketOperations(
            connectResults: [],
            nonblockingSucceeds: false
        )

        for operations in [refused, blocking] {
            let transport = UnixSocketHookTransport(
                socketURL: URL(fileURLWithPath: testTemporaryRoot + "/unused.sock"),
                operations: operations,
                nowNanoseconds: { 0 }
            )
            XCTAssertThrowsError(try transport.send(Data([0x7B, 0x7D, 0x0A])))
        }

        XCTAssertEqual(refused.closeCount, 0, "a socket that was never opened was closed")
        XCTAssertEqual(blocking.closeCount, 1, "the opened socket was left behind")
    }

    func testExecutableConsumesStdinAndStaysSilentWhenHelperIsMissing() throws {
        let nativeRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let executable = nativeRoot.appendingPathComponent(".build/debug/saqlume-hook")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: executable.path))

        let isolatedHome = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: isolatedHome, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: isolatedHome) }
        let missingSocket = testSocketFolder(in: isolatedHome).appendingPathComponent("helper.sock")
        XCTAssertFalse(FileManager.default.fileExists(atPath: missingSocket.path))

        var environment = ProcessInfo.processInfo.environment
        pointHome(of: &environment, at: isolatedHome)
        // The first exec of a freshly linked file waits on the system's check
        // of it: 0.65 to 1.35 s against 0.01 s for every later one, measured on
        // a copy of this very binary (2026-10-30). That is the build's cost, not
        // the bridge's, so one run goes first, untimed.
        let warmUp = try runChildProcess(
            executable: executable,
            arguments: ["--vendor", "codex"],
            environment: environment,
            input: validInput(),
            watchdogTimeout: 10.0
        )
        XCTAssertEqual(warmUp.termination, .exited(0))
        // The fastest of three: a bridge that waits for a helper is slow in
        // each, a loaded machine in one (0.414 s on a Linux stand under six
        // shards).
        let results = try (0..<3).map { _ in
            try runChildProcess(
                executable: executable,
                arguments: ["--vendor", "codex"],
                environment: environment,
                input: validInput(),
                watchdogTimeout: 1.0
            )
        }
        for result in results {
            XCTAssertFalse(result.watchdogTimedOut)
            XCTAssertEqual(result.termination, .exited(0))
            XCTAssertEqual(result.standardOutput, Data())
            XCTAssertEqual(result.standardError, Data())
        }
        let result = try XCTUnwrap(results.min { $0.totalElapsed < $1.totalElapsed })
        let elapsed = result.totalElapsed
        let launchElapsed = result.launchElapsed
        let stdinToExit = result.stdinToExitElapsed
        let timing = "total=\(elapsed)s launch=\(launchElapsed)s stdin-to-exit=\(stdinToExit)s"

        XCTAssertLessThan(elapsed, 0.4, timing)
        XCTAssertLessThan(stdinToExit, 0.4, timing)
    }

    /// The built bridge in `--guard` mode, end to end: with no helper it
    /// prints nothing and exits 0 at once; with a helper that denies it prints
    /// Claude's denial on stdout, still exits 0, and writes nothing to stderr.
    func testExecutableGuardPrintsTheDenialOrNothing() throws {
        let executable = builtBridge()
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: executable.path))

        // Short, so that the socket's path fits `sun_path`.
        let home = URL(fileURLWithPath: "/tmp/g-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let run = testSocketFolder(in: home)
        try FileManager.default.createDirectory(at: run, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        var environment = ProcessInfo.processInfo.environment
        pointHome(of: &environment, at: home)
        environment["ANDROID_SERIAL"] = nil
        let input = try JSONSerialization.data(withJSONObject: [
            "session_id": "session-1", "cwd": "/tmp/project", "hook_event_name": "PreToolUse",
            "tool_name": "Bash", "tool_input": ["command": "adb -s R5CX shell ls"],
        ] as [String: Any])
        let arguments = ["--guard", "--vendor", "claude"]

        // Untimed first exec, as in the case above: the system's check of a
        // freshly linked file is the build's cost.
        let warmUp = try runChildProcess(
            executable: executable, arguments: arguments, environment: environment,
            input: input, watchdogTimeout: 10.0
        )
        XCTAssertEqual(warmUp.termination, .exited(0))
        let missing = try runChildProcess(
            executable: executable, arguments: arguments, environment: environment,
            input: input, watchdogTimeout: 2.0
        )
        XCTAssertEqual(missing.termination, .exited(0))
        XCTAssertEqual(missing.standardOutput, Data())
        XCTAssertEqual(missing.standardError, Data())
        XCTAssertLessThan(missing.totalElapsed, 0.4)

        let helper = try GuardSocket(at: run.appendingPathComponent("helper.sock")) { id in
            #"{"protocol_version":1,"request_id":"\#(id)","type":"device_command_verdict","payload":{"verdict":"deny","reason":"held"}}"#
        }
        let denied = try runChildProcess(
            executable: executable, arguments: arguments, environment: environment,
            input: input, watchdogTimeout: 2.0
        )
        XCTAssertEqual(denied.termination, .exited(0))
        XCTAssertEqual(denied.standardError, Data())
        let printed = try XCTUnwrap(try JSONSerialization.jsonObject(with: denied.standardOutput) as? [String: Any])
        let specific = try XCTUnwrap(printed["hookSpecificOutput"] as? [String: Any])
        XCTAssertEqual(specific["permissionDecisionReason"] as? String, "saqlume: held")
        XCTAssertEqual(helper.received?["type"] as? String, "check_device_command")
    }

    /// The built bridge denies an edit of the settings file with no helper
    /// there, by the data folder of its own home, and lets another file go
    /// (task 579).
    func testExecutableGuardKeepsTheSettingsFileWithoutAHelper() throws {
        let executable = builtBridge()
        let home = URL(fileURLWithPath: "/tmp/g-\(UUID().uuidString.prefix(8))", isDirectory: true)
        #if os(macOS)
        let data = testApplicationSupport(in: home).appendingPathComponent("Saqlume", isDirectory: true)
        #else
        let data = testApplicationSupport(in: home).appendingPathComponent("saqlume", isDirectory: true)
        #endif
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        var environment = ProcessInfo.processInfo.environment
        pointHome(of: &environment, at: home)
        func run(_ file: String) throws -> Data {
            let result = try runChildProcess(
                executable: executable, arguments: ["--guard", "--vendor", "claude"], environment: environment,
                input: try JSONSerialization.data(withJSONObject: [
                    "session_id": "session-1", "cwd": "/tmp/project", "hook_event_name": "PreToolUse",
                    "tool_name": "Edit", "tool_input": ["file_path": file],
                ] as [String: Any]), watchdogTimeout: 10.0)
            XCTAssertEqual(result.termination, .exited(0))
            XCTAssertEqual(result.standardError, Data())
            return result.standardOutput
        }

        let denied = try run(data.appendingPathComponent("settings.conf").path)

        XCTAssertTrue(String(decoding: denied, as: UTF8.self).contains(#""permissionDecision":"deny""#))
        XCTAssertEqual(try run("/tmp/project/settings.conf"), Data())
    }

    /// A helper that starts its answer and never finishes the line: the
    /// built bridge gives up inside its deadline, prints nothing and exits 0.
    func testExecutableGuardLetsTheCommandGoOnAHalfAnswer() throws {
        let executable = builtBridge()
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: executable.path))
        let home = URL(fileURLWithPath: "/tmp/g-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let run = testSocketFolder(in: home)
        try FileManager.default.createDirectory(at: run, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        var environment = ProcessInfo.processInfo.environment
        pointHome(of: &environment, at: home)
        let input = try JSONSerialization.data(withJSONObject: [
            "session_id": "session-1", "cwd": "/tmp/project", "hook_event_name": "PreToolUse",
            "tool_name": "Bash", "tool_input": ["command": "adb -s R5CX shell ls"],
        ] as [String: Any])
        let arguments = ["--guard", "--vendor", "claude"]
        let warmUp = try runChildProcess(
            executable: executable, arguments: arguments, environment: environment,
            input: input, watchdogTimeout: 10.0
        )
        XCTAssertEqual(warmUp.termination, .exited(0))

        let helper = try GuardSocket(at: run.appendingPathComponent("helper.sock"), ending: "") { id in
            #"{"protocol_version":1,"request_id":"\#(id)","type":"device_command_verdict","payload":{"verdict":"de"#
        }
        let result = try runChildProcess(
            executable: executable, arguments: arguments, environment: environment,
            input: input, watchdogTimeout: 3.0
        )

        XCTAssertFalse(result.watchdogTimedOut)
        XCTAssertEqual(result.termination, .exited(0))
        XCTAssertEqual(result.standardOutput, Data())
        XCTAssertEqual(result.standardError, Data())
        XCTAssertLessThanOrEqual(result.totalElapsed, 2.0)
        XCTAssertEqual(helper.received?["type"] as? String, "check_device_command")
    }

    /// The built bridge reads a build an install names by a child of its
    /// own (`--app-identifier`), through a symbolic link, and the id reaches
    /// the helper.
    func testExecutableGuardReadsTheBuildByAChildOfItsOwn() throws {
        let executable = builtBridge()
        let home = URL(fileURLWithPath: "/tmp/g-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let run = testSocketFolder(in: home)
        try FileManager.default.createDirectory(at: run, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let app = home.appendingPathComponent("Real.app", isDirectory: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: false)
        try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": "com.example.real"], format: .xml, options: 0
        ).write(to: app.appendingPathComponent("Info.plist"))
        let linked = home.appendingPathComponent("Linked.app")
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: app)
        var environment = ProcessInfo.processInfo.environment
        pointHome(of: &environment, at: home)
        let input = try JSONSerialization.data(withJSONObject: [
            "session_id": "session-1", "cwd": home.path, "hook_event_name": "PreToolUse",
            "tool_name": "Bash", "tool_input": ["command": "xcrun devicectl device install app -d X Linked.app"],
        ] as [String: Any])
        let arguments = ["--guard", "--vendor", "claude"]
        let warmUp = try runChildProcess(
            executable: executable, arguments: arguments, environment: environment,
            input: input, watchdogTimeout: 10.0
        )
        XCTAssertEqual(warmUp.termination, .exited(0))

        let helper = try GuardSocket(at: run.appendingPathComponent("helper.sock")) { id in
            #"{"protocol_version":1,"request_id":"\#(id)","type":"device_command_verdict","payload":{"verdict":"allow"}}"#
        }
        let result = try runChildProcess(
            executable: executable, arguments: arguments, environment: environment,
            input: input, watchdogTimeout: 3.0
        )
        XCTAssertEqual(result.termination, .exited(0))
        XCTAssertEqual(result.standardOutput, Data())
        let payload = try XCTUnwrap(helper.received?["payload"] as? [String: Any])
        let touches = try XCTUnwrap(payload["touches"] as? [[String: Any]])
        XCTAssertEqual(touches.first?["app"] as? String, "com.example.real", "\(touches)")
    }

    /// The guard's input is read within its deadline: an agent that never
    /// closes stdin costs its command the guard's patience, not the hook's
    /// timeout (the review's «stdin читается до срока», 2026-11-05).
    func testExecutableGuardReadsItsInputWithinItsDeadline() throws {
        let executable = builtBridge()
        let home = URL(fileURLWithPath: "/tmp/g-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        var environment = ProcessInfo.processInfo.environment
        pointHome(of: &environment, at: home)
        let arguments = ["--guard", "--vendor", "claude"]
        let warmUp = try runChildProcess(
            executable: executable, arguments: arguments, environment: environment,
            input: Data(), watchdogTimeout: 10.0
        )
        XCTAssertEqual(warmUp.termination, .exited(0))

        let result = try runChildProcess(
            executable: executable, arguments: arguments, environment: environment,
            input: Data(#"{"session_id":"session-1","tool_name":"Bash""#.utf8), watchdogTimeout: 4.0,
            keepInputOpen: true
        )
        XCTAssertFalse(result.watchdogTimedOut)
        XCTAssertEqual(result.termination, .exited(0))
        XCTAssertEqual(result.standardOutput, Data())
        XCTAssertLessThan(result.totalElapsed, 2.5)
    }

    /// A reader of a build that never answers — a mount that stopped
    /// answering, here a child asleep — costs the guard no more than its
    /// deadline, and holds none of the bridge's descriptors open, so the
    /// agent's pipes close when the bridge exits. A child held in the kernel
    /// outlives `SIGKILL`; here a grandchild stands for it, which the kill
    /// does not reach.
    func testABuildReaderThatNeverAnswersCostsTheDeadlineAndHoldsNoPipe() throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("reader-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sleeper = folder.appendingPathComponent("sleeper")
        try Data("#!/bin/sh\n[ \"$1\" = warm ] && exit 0\n/bin/sleep 3 &\nexec /bin/sleep 5\n".utf8).write(to: sleeper)
        XCTAssertEqual(chmod(sleeper.path, 0o755), 0)
        // Untimed first exec: the system's check of a file just written
        // takes longer than the deadline, and the grandchild must be born
        // before the kill.
        let warm = Process()
        warm.executableURL = sleeper
        warm.arguments = ["warm"]
        try warm.run()
        warm.waitUntilExit()
        var agent: [Int32] = [-1, -1]
        XCTAssertEqual(Libc.pipe(&agent), 0)
        defer { Libc.close(agent[0]) }

        let started = Date()
        let id = DeviceGuard.identifier(
            of: folder.appendingPathComponent("A.app"), readBy: sleeper, by: .now() + .seconds(1)
        )
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertNil(id)
        XCTAssertLessThan(elapsed, 1.6)
        XCTAssertGreaterThan(elapsed, 0.95)

        Libc.close(agent[1])
        var entry = pollfd(fd: agent[0], events: Int16(POLLIN), revents: 0)
        XCTAssertEqual(poll(&entry, 1, 200), 1, "a child holds the agent's pipe open")
    }

    /// The built bridge as the status line, with no helper to tell: the
    /// user's line reads the input byte for byte, and what it prints, its
    /// exit code and its silence on stderr are its own, as if the bridge had
    /// not been there. Without a line of the user's, nothing and 0.
    func testExecutableStatusLineHandsOverToTheUsersLine() throws {
        let executable = builtBridge()
        let (home, _, environment) = try statusLineHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let input = try fixture(vendor: .claude, name: "status-line")
        let bare = ["--status-line", "--vendor", "claude"]
        let warmUp = try runChildProcess(
            executable: executable, arguments: bare, environment: environment,
            input: Data(), watchdogTimeout: 10.0
        )
        XCTAssertEqual(warmUp.termination, .exited(0))

        let result = try runChildProcess(
            executable: executable,
            arguments: ["--status-line", "--then", #"cat; echo " $?"; exit 3"#, "--vendor", "claude"],
            environment: environment, input: input, watchdogTimeout: 3.0
        )
        XCTAssertFalse(result.watchdogTimedOut)
        XCTAssertEqual(result.termination, .exited(3))
        XCTAssertEqual(result.standardOutput, input + Data(" 0\n".utf8))
        XCTAssertEqual(result.standardError, Data())

        let alone = try runChildProcess(
            executable: executable, arguments: bare, environment: environment,
            input: input, watchdogTimeout: 3.0
        )
        XCTAssertEqual(alone.termination, .exited(0))
        XCTAssertEqual(alone.standardOutput, Data())
        XCTAssertEqual(alone.standardError, Data())
    }

    /// An input larger than a pipe holds reaches the user's line whole, and
    /// the bridge does not hang writing it to a pipe only its child reads.
    func testExecutableStatusLinePassesAnInputLargerThanAPipe() throws {
        let executable = builtBridge()
        let (home, _, environment) = try statusLineHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let arguments = ["--status-line", "--then", "wc -c", "--vendor", "claude"]
        let warmUp = try runChildProcess(
            executable: executable, arguments: arguments, environment: environment,
            input: Data(), watchdogTimeout: 10.0
        )
        XCTAssertEqual(warmUp.termination, .exited(0))

        let result = try runChildProcess(
            executable: executable, arguments: arguments, environment: environment,
            input: Data(repeating: 0x61, count: 200 * 1024), watchdogTimeout: 3.0
        )
        XCTAssertFalse(result.watchdogTimedOut)
        XCTAssertEqual(result.termination, .exited(0))
        XCTAssertEqual(
            String(decoding: result.standardOutput, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines),
            "204800"
        )
        XCTAssertEqual(result.standardError, Data())
    }

    /// An input its writer has not closed by the guard's deadline does not
    /// cost the user his line: it runs all the same, past the deadline, over
    /// what was read by then or over nothing read at all.
    func testExecutableStatusLineRunsTheUsersLineOverAnInputLeftOpen() throws {
        let executable = builtBridge()
        let (home, _, environment) = try statusLineHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let arguments = ["--status-line", "--then", "printf ok", "--vendor", "claude"]
        let warmUp = try runChildProcess(
            executable: executable, arguments: arguments, environment: environment,
            input: Data(), watchdogTimeout: 10.0
        )
        XCTAssertEqual(warmUp.termination, .exited(0))

        for input in [Data(#"{"session_id":"session-1""#.utf8), Data()] {
            let result = try runChildProcess(
                executable: executable, arguments: arguments, environment: environment,
                input: input, watchdogTimeout: 5.0, keepInputOpen: true
            )
            XCTAssertFalse(result.watchdogTimedOut, "\(input.count) bytes read")
            XCTAssertEqual(result.termination, .exited(0), "\(input.count) bytes read")
            XCTAssertEqual(result.standardOutput, Data("ok".utf8), "\(input.count) bytes read")
            XCTAssertEqual(result.standardError, Data(), "\(input.count) bytes read")
            XCTAssertLessThan(result.totalElapsed, 3.5, "\(input.count) bytes read")
        }
    }

    /// What the writer sends past the deadline reaches the user's line behind
    /// what the bridge read before it, and the writer's end is the line's
    /// end: a line that echoes its stdin echoes the input whole, once, and
    /// ends with it. With nothing read by the deadline the line reads the
    /// writer itself.
    func testExecutableStatusLineHandsTheUsersLineTheRestOfAnInputLeftOpen() throws {
        let executable = builtBridge()
        let (home, _, environment) = try statusLineHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let arguments = ["--status-line", "--then", "cat", "--vendor", "claude"]
        let warmUp = try runChildProcess(
            executable: executable, arguments: arguments, environment: environment,
            input: Data(), watchdogTimeout: 10.0
        )
        XCTAssertEqual(warmUp.termination, .exited(0))

        let rest = Data(#","model":{"id":"claude"}}"#.utf8)
        for first in [Data(#"{"session_id":"session-1""#.utf8), Data()] {
            let result = try runChildProcess(
                executable: executable, arguments: arguments, environment: environment,
                input: first, watchdogTimeout: 6.0, lateInput: (after: 2.5, data: rest)
            )
            XCTAssertFalse(result.watchdogTimedOut, "\(first.count) bytes read")
            XCTAssertEqual(result.termination, .exited(0), "\(first.count) bytes read")
            XCTAssertEqual(result.standardOutput, first + rest, "\(first.count) bytes read")
            XCTAssertEqual(result.standardError, Data(), "\(first.count) bytes read")
            XCTAssertLessThan(result.totalElapsed, 4.0, "\(first.count) bytes read")
        }
    }

    /// The user's line runs in the environment it had without the bridge:
    /// without the owner's mark the bridge was started under, and with a
    /// broken pipe killing a writer rather than failing its writes — the
    /// bridge ignores `SIGPIPE` for itself, and an ignored signal outlives
    /// `exec`.
    func testExecutableStatusLineGivesTheUsersLineItsOwnEnvironment() throws {
        let executable = builtBridge()
        let (home, _, isolated) = try statusLineHome()
        defer { try? FileManager.default.removeItem(at: home) }
        var environment = isolated
        environment["SAQLUME_HOOK_OWNER"] = "saqlume-v1"
        environment["SAQLUME_STATUS_LINE_PROBE"] = "kept"
        let input = try fixture(vendor: .claude, name: "status-line")
        func line(_ command: String) throws -> ChildProcessResult {
            try runChildProcess(
                executable: executable,
                arguments: ["--status-line", "--then", command, "--vendor", "claude"],
                environment: environment, input: input, watchdogTimeout: 10.0
            )
        }
        XCTAssertEqual(try line("true").termination, .exited(0))

        let owner = try line("printenv SAQLUME_HOOK_OWNER || echo none")
        XCTAssertEqual(String(decoding: owner.standardOutput, as: UTF8.self), "none\n")
        let kept = try line("printenv SAQLUME_STATUS_LINE_PROBE")
        XCTAssertEqual(String(decoding: kept.standardOutput, as: UTF8.self), "kept\n")
        let piped = try line("yes | head -n 1")
        XCTAssertEqual(String(decoding: piped.standardOutput, as: UTF8.self), "y\n")
        XCTAssertEqual(String(decoding: piped.standardError, as: UTF8.self), "")
    }

    /// With a helper listening, one frame reaches it, and it is the limits:
    /// the session, the windows and the login of the bridge's own
    /// environment, nothing else of the line. The login is the one the
    /// process names, not the test runner's own (task 246: the whole fix
    /// rides on `run` reading it).
    func testExecutableStatusLineTellsTheHelperOnce() throws {
        let executable = builtBridge()
        var (home, run, environment) = try statusLineHome()
        environment["CLAUDE_SECURESTORAGE_CONFIG_DIR"] = home.appendingPathComponent(".claude-auth-7").path
        defer { try? FileManager.default.removeItem(at: home) }
        let input = try fixture(vendor: .claude, name: "status-line")
        let arguments = ["--status-line", "--then", "cat", "--vendor", "claude"]
        // Before the helper listens: it takes one connection, and the
        // warm-up is not the one this case counts.
        let warmUp = try runChildProcess(
            executable: executable, arguments: arguments, environment: environment,
            input: Data(), watchdogTimeout: 10.0
        )
        XCTAssertEqual(warmUp.termination, .exited(0))
        let listener = try HookTestListener(directory: run)
        defer { listener.close() }

        let result = try runChildProcess(
            executable: executable, arguments: arguments, environment: environment,
            input: input, watchdogTimeout: 3.0
        )
        XCTAssertEqual(result.termination, .exited(0))
        XCTAssertEqual(result.standardOutput, input)

        var received = Data()
        let deadline = Date().addingTimeInterval(5)
        while !received.contains(0x0A), Date() < deadline {
            received = listener.receive(byteCount: received.count + 1, timeout: 0.1) ?? received
        }
        let lines = received.split(separator: 0x0A)
        XCTAssertEqual(lines.count, 1, String(decoding: received, as: UTF8.self))
        let request = try ProtocolCodec.decodeRequest(Data(try XCTUnwrap(lines.first)))
        XCTAssertEqual(request.type, "rate_limits")
        XCTAssertEqual(request.payload["session_id"], .string("claude-status-line"))
        XCTAssertEqual(
            request.payload["login"],
            .object(["storage": .string(home.appendingPathComponent(".claude-auth-7").path)])
        )
        let source = try XCTUnwrap(JSONSerialization.jsonObject(with: input) as? [String: Any])
        for canary in try XCTUnwrap(source["synthetic_test_canaries"] as? [String]) {
            XCTAssertNil(received.range(of: Data(canary.utf8)), canary)
        }
    }

    func testExecutableHarnessTerminatesHungChildWithinBound() throws {
        let result = try runChildProcess(
            executable: URL(fileURLWithPath: "/bin/sleep"),
            arguments: ["2"],
            environment: ProcessInfo.processInfo.environment,
            input: Data(),
            watchdogTimeout: 0.1
        )

        XCTAssertTrue(result.watchdogTimedOut)
        XCTAssertEqual(result.termination, .signaled(SIGKILL))
        XCTAssertLessThan(
            result.totalElapsed,
            0.5,
            "watchdog did not terminate and reap child promptly: \(result.totalElapsed)s"
        )
    }

    private func makeTransport(
        operations: FakeHookSocketOperations
    ) -> UnixSocketHookTransport {
        UnixSocketHookTransport(
            socketURL: URL(fileURLWithPath: "/tmp/helper.sock"),
            operations: operations,
            nowNanoseconds: { 1_000_000_000 }
        )
    }

    /// The bridge this very build made: it lies beside the test bundle,
    /// whatever the build directory is called.
    private func builtBridge() -> URL {
        testProductsDirectory.appendingPathComponent("saqlume-hook")
    }

    /// A home of its own for the built bridge — short, so that the socket's
    /// path fits `sun_path` — with the helper's folder made and no socket in
    /// it, and the environment that points the bridge there. The login the
    /// tests run under is not the bridge's: a case names one when it needs it.
    private func statusLineHome() throws -> (home: URL, run: URL, environment: [String: String]) {
        let home = URL(fileURLWithPath: "/tmp/s-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let run = testSocketFolder(in: home)
        try FileManager.default.createDirectory(at: run, withIntermediateDirectories: true)
        var environment = ProcessInfo.processInfo.environment
        pointHome(of: &environment, at: home)
        environment["SAQLUME_HOOK_OWNER"] = nil
        environment["CLAUDE_SECURESTORAGE_CONFIG_DIR"] = nil
        environment["CLAUDE_CONFIG_DIR"] = nil
        return (home, run, environment)
    }

    private func validInput() -> Data {
        Data(
            "{\"session_id\":\"session-1\",\"cwd\":\"/tmp/project\",\"hook_event_name\":\"SessionStart\"}".utf8
        )
    }

    /// The owner's words carry the process of the session above the bridge,
    /// and no other event does (task 179).
    func testTheOwnersWordsCarryTheSessionsProcess() throws {
        let process = ProcessIdentity(pid: 4242, startTime: 7, uid: getuid())
        let runner = HookBridgeRunner(
            receivedAt: { Date(timeIntervalSince1970: 1_787_318_055) }, requestID: { "r" },
            sessionProcess: { _ in process })
        func sent(_ name: String) throws -> HookEvent {
            let transport = RecordingHookBridgeTransport()
            _ = runner.run(
                arguments: ["--vendor", "claude"], input: try fixture(vendor: .claude, name: name),
                transport: transport)
            let frame = try XCTUnwrap(transport.frames.first)
            let request = try ProtocolCodec.decodeRequest(Data(frame.dropLast()))
            return try ProtocolCodec.decodeDomain(HookEvent.self, from: request.payload)
        }

        XCTAssertEqual(try sent("user-prompt-submit").process?.identity, process)
        XCTAssertNil(try sent("pre-tool-use").process)
    }

    private func fixture(vendor: AgentVendor, name: String) throws -> Data {
        let directory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/hooks")
            .appendingPathComponent(vendor.rawValue)
        return try Data(contentsOf: directory.appendingPathComponent("\(name).json"))
    }

    private func readThroughPipe(
        _ data: Data,
        maximumByteCount: Int
    ) throws -> Data? {
        var descriptors = [Int32](repeating: -1, count: 2)
        guard Libc.pipe(&descriptors) == 0 else { throw HookBridgeFixtureError.pipeFailed }
        defer { Libc.close(descriptors[0]) }
        let written = data.withUnsafeBytes { bytes in
            Libc.write(descriptors[1], bytes.baseAddress, bytes.count)
        }
        Libc.close(descriptors[1])
        guard written == data.count else { throw HookBridgeFixtureError.pipeFailed }
        guard case let .read(input) = BoundedHookInputReader.read(
            descriptor: descriptors[0],
            maximumByteCount: maximumByteCount
        ) else { return nil }
        return input
    }

    private func runChildProcess(
        executable: URL,
        arguments: [String],
        environment: [String: String],
        input: Data,
        watchdogTimeout: TimeInterval,
        keepInputOpen: Bool = false,
        lateInput: (after: TimeInterval, data: Data)? = nil
    ) throws -> ChildProcessResult {
        var stdinRead: Int32 = -1
        var stdinWrite: Int32 = -1
        var stdoutRead: Int32 = -1
        var stdoutWrite: Int32 = -1
        var stderrRead: Int32 = -1
        var stderrWrite: Int32 = -1
        defer {
            closeDescriptor(&stdinRead)
            closeDescriptor(&stdinWrite)
            closeDescriptor(&stdoutRead)
            closeDescriptor(&stdoutWrite)
            closeDescriptor(&stderrRead)
            closeDescriptor(&stderrWrite)
        }

        (stdinRead, stdinWrite) = try makeChildPipe()
        (stdoutRead, stdoutWrite) = try makeChildPipe()
        (stderrRead, stderrWrite) = try makeChildPipe()

        var fileActions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&fileActions) == 0 else {
            throw ChildProcessHarnessError.fileActions
        }
        defer { posix_spawn_file_actions_destroy(&fileActions) }
        let actions = [
            posix_spawn_file_actions_adddup2(&fileActions, stdinRead, STDIN_FILENO),
            posix_spawn_file_actions_adddup2(&fileActions, stdoutWrite, STDOUT_FILENO),
            posix_spawn_file_actions_adddup2(&fileActions, stderrWrite, STDERR_FILENO),
            posix_spawn_file_actions_addclose(&fileActions, stdinRead),
            posix_spawn_file_actions_addclose(&fileActions, stdinWrite),
            posix_spawn_file_actions_addclose(&fileActions, stdoutRead),
            posix_spawn_file_actions_addclose(&fileActions, stdoutWrite),
            posix_spawn_file_actions_addclose(&fileActions, stderrRead),
            posix_spawn_file_actions_addclose(&fileActions, stderrWrite),
        ]
        guard actions.allSatisfy({ $0 == 0 }) else {
            throw ChildProcessHarnessError.fileActions
        }

        let argumentValues = [executable.path] + arguments
        let environmentValues = environment
            .map { "\($0.key)=\($0.value)" }
            .sorted()
        var childPID = pid_t()
        let started = DispatchTime.now().uptimeNanoseconds
        let spawnStatus = try withMutableCStringArray(argumentValues) { argumentVector in
            try withMutableCStringArray(environmentValues) { environmentVector in
                executable.path.withCString { path in
                    posix_spawn(
                        &childPID,
                        path,
                        &fileActions,
                        nil,
                        argumentVector,
                        environmentVector
                    )
                }
            }
        }
        guard spawnStatus == 0 else {
            throw ChildProcessHarnessError.spawn(spawnStatus)
        }
        let launched = DispatchTime.now().uptimeNanoseconds

        closeDescriptor(&stdinRead)
        closeDescriptor(&stdoutWrite)
        closeDescriptor(&stderrWrite)

        let outputCapture = ChildPipeCapture(descriptor: stdoutRead)
        stdoutRead = -1
        let errorCapture = ChildPipeCapture(descriptor: stderrRead)
        stderrRead = -1
        let captureGroup = DispatchGroup()
        for capture in [outputCapture, errorCapture] {
            captureGroup.enter()
            DispatchQueue.global(qos: .utility).async {
                capture.drain()
                captureGroup.leave()
            }
        }

        let watchdog = ChildProcessWatchdog(pid: childPID)
        watchdog.start(timeout: watchdogTimeout)
        var inputError: ChildProcessHarnessError?
        if keepPipeFromSigPipe(stdinWrite) == -1 {
            inputError = .write(errno)
        } else if let writeError = writeAll(input, to: stdinWrite) {
            inputError = .write(writeError)
        }
        // A late writer has the input's last word: it writes `lateInput` a
        // while after the child has started and closes the input then. It
        // owns a copy of the write end, so that nothing else closes it.
        let lateWriting = DispatchGroup()
        if let lateInput, inputError == nil {
            let writer = dup(stdinWrite)
            closeDescriptor(&stdinWrite)
            if writer < 0 || keepPipeFromSigPipe(writer) == -1 {
                inputError = .write(errno)
                if writer >= 0 { Libc.close(writer) }
            } else {
                lateWriting.enter()
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + lateInput.after) {
                    // A child gone by then leaves the pipe without a reader,
                    // and the case says what it got.
                    _ = writeAll(lateInput.data, to: writer)
                    Libc.close(writer)
                    lateWriting.leave()
                }
            }
        } else if !keepInputOpen {
            closeDescriptor(&stdinWrite)
        }
        let inputClosed = DispatchTime.now().uptimeNanoseconds

        let waitResult = try watchdog.reapSynchronously()
        let exitObserved = DispatchTime.now().uptimeNanoseconds
        guard watchdog.join(timeout: 0.5) else {
            throw ChildProcessHarnessError.watchdogJoin
        }
        guard lateWriting.wait(timeout: .now() + (lateInput?.after ?? 0) + 1) == .success else {
            throw ChildProcessHarnessError.lateInputJoin
        }
        guard captureGroup.wait(timeout: .now() + 0.5) == .success else {
            throw ChildProcessHarnessError.captureJoin
        }
        if let error = inputError { throw error }
        if let errorNumber = watchdog.killError {
            throw ChildProcessHarnessError.kill(errorNumber)
        }
        if let errorNumber = outputCapture.errorNumber ?? errorCapture.errorNumber {
            throw ChildProcessHarnessError.read(errorNumber)
        }

        return ChildProcessResult(
            termination: childTermination(from: waitResult),
            watchdogTimedOut: watchdog.timedOut,
            standardOutput: outputCapture.data,
            standardError: errorCapture.data,
            started: started,
            launched: launched,
            inputClosed: inputClosed,
            exitObserved: exitObserved
        )
    }
}

private struct ChildProcessResult {
    enum Termination: Equatable {
        case exited(Int32)
        case signaled(Int32)
    }

    let termination: Termination
    let watchdogTimedOut: Bool
    let standardOutput: Data
    let standardError: Data
    let started: UInt64
    let launched: UInt64
    let inputClosed: UInt64
    let exitObserved: UInt64

    var totalElapsed: TimeInterval {
        Double(exitObserved - started) / 1_000_000_000
    }

    var launchElapsed: TimeInterval {
        Double(launched - started) / 1_000_000_000
    }

    var stdinToExitElapsed: TimeInterval {
        Double(exitObserved - inputClosed) / 1_000_000_000
    }
}

private final class ChildProcessWatchdog: @unchecked Sendable {
    private let pid: pid_t
    private let lock = NSLock()
    private let completion = DispatchSemaphore(value: 0)
    private let group = DispatchGroup()
    private var reaped = false
    private(set) var timedOut = false
    private(set) var killError: Int32?

    init(pid: pid_t) {
        self.pid = pid
    }

    func start(timeout: TimeInterval) {
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let deadline = DispatchTime.now() + timeout
            let didTimeOut = completion.wait(timeout: deadline) == .timedOut
            lock.lock()
            defer {
                lock.unlock()
                group.leave()
            }
            if didTimeOut, !reaped {
                timedOut = true
                if Libc.kill(pid, SIGKILL) == -1, errno != ESRCH {
                    killError = errno
                }
            }
        }
    }

    func reapSynchronously() throws -> Int32 {
        while true {
            lock.lock()
            var status = Int32()
            let result = Libc.waitpid(pid, &status, WNOHANG)
            if result == pid {
                reaped = true
                lock.unlock()
                completion.signal()
                return status
            }
            let waitError = errno
            if result == -1 {
                if waitError == EINTR {
                    lock.unlock()
                    continue
                }
                reaped = true
                lock.unlock()
                completion.signal()
                throw waitError == ECHILD
                    ? ChildProcessHarnessError.noChild
                    : ChildProcessHarnessError.wait(waitError)
            }
            lock.unlock()
            usleep(1_000)
        }
    }

    func join(timeout: TimeInterval) -> Bool {
        group.wait(timeout: .now() + timeout) == .success
    }
}

private final class ChildPipeCapture: @unchecked Sendable {
    private var descriptor: Int32
    private(set) var data = Data()
    private(set) var errorNumber: Int32?

    init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    deinit {
        closeDescriptor(&descriptor)
    }

    func drain() {
        defer { closeDescriptor(&descriptor) }
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while true {
            let count = buffer.withUnsafeMutableBytes { bytes in
                Libc.read(descriptor, bytes.baseAddress, bytes.count)
            }
            if count > 0 {
                data.append(contentsOf: buffer.prefix(count))
            } else if count == 0 {
                return
            } else if errno != EINTR {
                errorNumber = errno
                return
            }
        }
    }
}

private enum ChildProcessHarnessError: Error {
    case pipe(Int32)
    case fileActions
    case spawn(Int32)
    case write(Int32)
    case wait(Int32)
    case noChild
    case kill(Int32)
    case watchdogJoin
    case captureJoin
    case lateInputJoin
    case read(Int32)
}

private func makeChildPipe() throws -> (Int32, Int32) {
    var descriptors = [Int32](repeating: -1, count: 2)
    guard Libc.pipe(&descriptors) == 0 else {
        throw ChildProcessHarnessError.pipe(errno)
    }
    return (descriptors[0], descriptors[1])
}

private func closeDescriptor(_ descriptor: inout Int32) {
    if descriptor >= 0 {
        Libc.close(descriptor)
        descriptor = -1
    }
}

private func writeAll(_ data: Data, to descriptor: Int32) -> Int32? {
    var offset = 0
    while offset < data.count {
        let written = data.withUnsafeBytes { bytes in
            Libc.write(
                descriptor,
                bytes.baseAddress?.advanced(by: offset),
                bytes.count - offset
            )
        }
        if written > 0 {
            offset += written
        } else if written == -1, errno == EINTR {
            continue
        } else {
            return errno
        }
    }
    return nil
}

private func childTermination(from status: Int32) -> ChildProcessResult.Termination {
    let signal = status & 0x7f
    if signal == 0 {
        return .exited((status >> 8) & 0xff)
    }
    return .signaled(signal)
}

private func withMutableCStringArray<Result>(
    _ values: [String],
    body: (UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) throws -> Result
) throws -> Result {
    var pointers: [UnsafeMutablePointer<CChar>] = []
    defer { pointers.forEach { free($0) } }
    for value in values {
        guard let pointer = strdup(value) else {
            throw ChildProcessHarnessError.fileActions
        }
        pointers.append(pointer)
    }
    var optionalPointers = pointers.map(Optional.some) + [nil]
    return try optionalPointers.withUnsafeMutableBufferPointer { buffer in
        try body(buffer.baseAddress!)
    }
}

private final class RecordingHookBridgeTransport: HookBridgeTransport {
    private let error: Error?
    private(set) var frames: [Data] = []
    private(set) var attemptCount = 0

    init(error: Error? = nil) {
        self.error = error
    }

    func send(_ frame: Data) throws {
        attemptCount += 1
        if let error { throw error }
        frames.append(frame)
    }
}

/// A helper that is only a listening socket: it accepts one connection and hands
/// back what was written to it. The socket lives under a short path on purpose —
/// `sun_path` holds 104 bytes, and a deep temporary directory does not fit.
private final class HookTestListener: @unchecked Sendable {
    let socketURL: URL
    private let directory: URL
    private let descriptor: Int32
    private let queue = DispatchQueue(label: "hook-test-listener")
    private let lock = NSLock()
    private var received = Data()

    /// Listening in `directory` when one is given — the built bridge finds
    /// its helper under its home — and otherwise in a folder of its own.
    init(directory: URL? = nil) throws {
        self.directory = directory ?? URL(fileURLWithPath: testTemporaryRoot)
            .appendingPathComponent("hs-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
        socketURL = self.directory.appendingPathComponent("helper.sock")

        descriptor = Libc.socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw HookTestListenerError.socketFailed(errno) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = socketURL.path
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        let length = socklen_t(
            MemoryLayout.offset(of: \sockaddr_un.sun_path)! + path.utf8.count + 1
        )
        address.sun_len = UInt8(length)
        path.withCString { pathPointer in
            withUnsafeMutablePointer(to: &address.sun_path) { sunPath in
                sunPath.withMemoryRebound(to: CChar.self, capacity: capacity) {
                    _ = strlcpy($0, pathPointer, capacity)
                }
            }
        }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Libc.bind(descriptor, $0, length)
            }
        }
        guard bound == 0, Libc.listen(descriptor, 4) == 0 else {
            let code = errno
            Libc.close(descriptor)
            throw HookTestListenerError.socketFailed(code)
        }
        queue.async { [self] in accept() }
    }

    /// One connection after another, as the guard asks first and tells after.
    private func accept() {
        while true {
            let connection = Libc.accept(descriptor, nil, nil)
            guard connection >= 0 else { return }
            read(connection)
        }
    }

    private func read(_ connection: Int32) {
        defer { Libc.close(connection) }
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while true {
            let count = buffer.withUnsafeMutableBytes {
                Libc.read(connection, $0.baseAddress, $0.count)
            }
            guard count > 0 else { return }
            lock.withLock { received.append(contentsOf: buffer.prefix(count)) }
        }
    }

    /// What arrived, once at least this many bytes have. Polling rather than one
    /// read: the write is one call on the sending side but not necessarily one on
    /// this one.
    func receive(byteCount: Int, timeout: TimeInterval = 5) -> Data? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let complete = lock.withLock({ received.count >= byteCount ? received : nil }) {
                return complete
            }
            usleep(1_000)
        }
        return lock.withLock { received.isEmpty ? nil : received }
    }

    func close() {
        Libc.close(descriptor)
        try? FileManager.default.removeItem(at: directory)
    }
}

private enum HookTestListenerError: Error {
    case socketFailed(Int32)
}

private final class FakeHookSocketOperations: HookSocketOperating {
    private var connectResults: [HookSocketConnectResult]
    private var writeResults: [HookSocketWriteResult]
    private var waitResults: [Bool]
    private let descriptor: Int32
    private let nonblockingSucceeds: Bool
    private(set) var writeOffsets: [Int] = []
    private(set) var waitTimeouts: [Int32] = []
    private(set) var closeCount = 0

    init(
        connectResults: [HookSocketConnectResult],
        writeResults: [HookSocketWriteResult] = [],
        waitResults: [Bool] = [],
        descriptor: Int32 = 17,
        nonblockingSucceeds: Bool = true
    ) {
        self.connectResults = connectResults
        self.writeResults = writeResults
        self.waitResults = waitResults
        self.descriptor = descriptor
        self.nonblockingSucceeds = nonblockingSucceeds
    }

    func openSocket() -> Int32 { descriptor }
    func configureNonblocking(descriptor: Int32) -> Bool { nonblockingSucceeds }

    func connect(descriptor: Int32, path: String) -> HookSocketConnectResult {
        connectResults.removeFirst()
    }

    func waitUntilWritable(descriptor: Int32, timeoutMilliseconds: Int32) -> Bool {
        waitTimeouts.append(timeoutMilliseconds)
        return waitResults.isEmpty ? true : waitResults.removeFirst()
    }

    func pendingSocketError(descriptor: Int32) -> Int32 { 0 }

    func write(descriptor: Int32, data: Data, offset: Int) -> HookSocketWriteResult {
        writeOffsets.append(offset)
        return writeResults.removeFirst()
    }

    func closeSocket(descriptor: Int32) {
        closeCount += 1
    }
}

private enum HookBridgeFixtureError: Error {
    case unavailable
    case pipeFailed
}
