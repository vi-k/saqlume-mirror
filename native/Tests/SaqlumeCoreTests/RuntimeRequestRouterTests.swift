import Foundation
import XCTest
@testable import SaqlumeCore

final class RuntimeRequestRouterTests: XCTestCase {
    /// The helper is not raised by a rebuild but by a registration cycle the owner
    /// runs by hand, so it falls behind the code on disk regularly — and the one
    /// thing that could say so was not on the wire. The file in the bundle cannot
    /// answer it: that is the helper he would get, not the one he has.
    func testTheHandshakeNamesTheMomentThisHelperWasBuilt() async throws {
        let built = Date(timeIntervalSince1970: 1_777_000_000)
        let router = RequestRouter(builtAt: built)

        let answer = await router.handle(try RequestEnvelope(
            requestID: "hello-1",
            type: "hello",
            payload: [:]
        ))

        let payload = try XCTUnwrap(answer.payload)
        XCTAssertEqual(payload["built_at"], JSONValue.string("2026-04-24T03:06:40.000Z"))
    }

    /// A helper too old to know its own moment says nothing about it rather than
    /// something wrong, and the panel then shows the line it can.
    func testTheHandshakeSaysNothingWhenTheMomentIsUnknown() async throws {
        let router = RequestRouter()

        let answer = await router.handle(try RequestEnvelope(
            requestID: "hello-1",
            type: "hello",
            payload: [:]
        ))

        let payload = try XCTUnwrap(answer.payload)
        XCTAssertNil(payload["built_at"])
        XCTAssertEqual(payload["protocol_version"], JSONValue.number(1))
    }

    /// Which release this helper is, so the application can tell that the one
    /// answering is not the one it shipped with.
    ///
    /// A reinstall leaves the old helper registered against a bundle that is
    /// gone, and the moment above cannot say so plainly: on the owner's own
    /// machine the helper is older than the window most of the time, and a
    /// difference that is almost always there means nothing. A version is
    /// different — it is one number for the application and the helper both,
    /// because they ship in one bundle.
    func testTheHandshakeNamesTheReleaseThisHelperIs() async throws {
        let router = RequestRouter(version: "0.1.0")

        let answer = await router.handle(try RequestEnvelope(
            requestID: "hello-1",
            type: "hello",
            payload: [:]
        ))

        let payload = try XCTUnwrap(answer.payload)
        XCTAssertEqual(payload["version"], JSONValue.string("0.1.0"))
    }

    /// A helper too old to name itself says nothing, and the application treats
    /// silence as «cannot tell» rather than as «different».
    func testTheHandshakeSaysNothingWhenTheVersionIsUnknown() async throws {
        let router = RequestRouter()

        let answer = await router.handle(try RequestEnvelope(
            requestID: "hello-1",
            type: "hello",
            payload: [:]
        ))

        XCTAssertNil(try XCTUnwrap(answer.payload)["version"])
    }

    func testRoutesEveryHelperOwnedRequestThroughTypedBoundedContracts() async throws {
        let handler = RecordingHelperRequestHandler()
        let router = RequestRouter(runtimeHandler: handler)
        let date = Date(timeIntervalSince1970: 1_777_000_000)
        let event = HookEvent(
            vendor: .codex,
            event: "PostToolUse",
            sessionID: "session-1",
            cwdBasename: "saqlume",
            timestamp: date
        )
        let cases: [(String, [String: JSONValue], HelperRouteKind)] = [
            ("hook_event", try ProtocolCodec.encodeDomain(HookEvent(
                vendor: .claude, event: "UserPromptSubmit", sessionID: "session-1",
                cwdBasename: "saqlume", timestamp: date, prompt: "да, делай через хуки"
            )), .hookEvent),
            // Whole, as the conversation keeps it: its lines as written, past
            // what the field keeps.
            ("hook_event", try ProtocolCodec.encodeDomain(HookEvent(
                vendor: .claude, event: "UserPromptSubmit", sessionID: "session-1",
                cwdBasename: "saqlume", timestamp: date,
                prompt: "две\n\n\n  строки " + String(repeating: "ж", count: SessionSummary.longestAsk)
            )), .hookEvent),
            ("hook_event", try ProtocolCodec.encodeDomain(HookEvent(
                vendor: .claude, event: "PostToolUse", sessionID: "session-1",
                cwdBasename: "saqlume", timestamp: date, scheduledPrompt: "Check the tests and report."
            )), .hookEvent),
            // Armed words come whole, past what the field keeps (task 132).
            ("hook_event", try ProtocolCodec.encodeDomain(HookEvent(
                vendor: .claude, event: "PostToolUse", sessionID: "session-1",
                cwdBasename: "saqlume", timestamp: date,
                scheduledPrompt: String(repeating: "ж", count: SessionSummary.longestAnswer)
            )), .hookEvent),
            // The bridge's own encoding, every key it may send: a key the
            // route did not list refused every `Stop` once (2026-11-09).
            ("hook_event", try ProtocolCodec.encodeDomain(HookEvent(
                vendor: .claude, event: "Stop", sessionID: "session-1",
                cwdBasename: "saqlume", timestamp: date, answer: "Сделал."
            )), .hookEvent),
            ("hook_event", try ProtocolCodec.encodeDomain(event), .hookEvent),
            ("update_settings", [
                "sleep_mode": .string("agents_only"),
                "monitoring_enabled": .bool(true),
                "telegram_enabled": .bool(false),
                "update_checks_enabled": .bool(false),
            ], .updateSettings),
            ("query_history", [
                "from": .string("2026-04-24T04:26:40Z"),
                "to": .string("2026-04-24T05:26:40Z"),
                "limit": .number(100),
            ], .queryHistory),
            ("query_host_series", [
                "from": .string("2026-04-23T05:26:40Z"),
                "to": .string("2026-04-24T05:26:40Z"),
                "buckets": .number(288),
            ], .queryHostSeries),
            ("query_incidents", [
                "from": .string("2026-04-23T05:26:40Z"),
                "to": .string("2026-04-24T05:26:40Z"),
                "limit": .number(200),
            ], .queryIncidents),
            ("describe_hooks", [:], .describeHooks),
            ("install_hook", ["vendor": .string("codex")], .installHook),
            ("remove_hook", ["vendor": .string("claude")], .removeHook),
            ("install_hook", ["vendor": .string("codex"), "folder": .string("/f/.codex-2")], .installHook),
            ("remove_hook", ["vendor": .string("claude"), "folder": .string("/f/.claude-2")], .removeHook),
            ("settle_hook_folder", [
                "vendor": .string("claude"), "folder": .string("/f/.claude-2"), "as": .string("told"),
            ], .settleHookFolder),
            ("set_telegram_token", ["token": .string("123456:fixture-token")], .setTelegramToken),
            ("begin_binding", [:], .beginBinding),
            ("prepare_stop", ["session_id": .string("session-1")], .prepareStop),
            ("confirm_stop", ["challenge_id": .string("challenge-1")], .confirmStop),
            ("prepare_force_stop", ["previous_result_id": .string("result-1")], .prepareForceStop),
            ("preview_diagnostics", [:], .previewDiagnostics),
            ("export_diagnostics", [
                "manifest_hash": .string(String(repeating: "a", count: 64)),
                "destination_path": .string("/tmp/saqlume-diagnostics"),
            ], .exportDiagnostics),
            ("check_for_updates", [:], .checkForUpdates),
            ("answer_update_checks", ["on": .bool(false)], .answerUpdateChecks),
            ("dismiss_release", ["version": .string("0.6.1")], .dismissRelease),
            ("prepare_uninstall", [:], .prepareUninstall),
            ("remove_integrations", [:], .removeIntegrations),
            ("shutdown", [:], .shutdownHelper),
            ("acknowledge_session", ["session_id": .string("session-1")], .acknowledgeSession),
            ("set_session_tracking", [
                "session_id": .string("session-1"),
                "muted": .bool(true),
            ], .setSessionTracking),
            ("set_sleep_choices", [
                "sleep_mode": .string("always"),
                "lid_hold_enabled": .bool(true),
            ], .setSleepChoices),
            // One field at a time, because the panel sends what he pressed.
            ("set_sleep_choices", ["sleep_mode": .string("off")], .setSleepChoices),
            ("set_sleep_choices", ["lid_hold_enabled": .bool(false)], .setSleepChoices),
            ("set_panel_fold", [
                "name": .string("agents_by_program"),
                "folded": .bool(true),
            ], .setPanelFold),
            ("set_device_pin", [
                "device": .string("Medium_Phone_API_36.1"),
                "pinned": .bool(true),
            ], .setDevicePin),
            ("set_folder_pin", [
                "folder": .string("~/development/my/enarche"),
                "pinned": .bool(true),
            ], .setFolderPin),
            ("set_agent_section", [
                "id": .string("s1"),
                "folder": .string("~/d/tez"),
                "name": .string("регресс"),
            ], .setAgentSection),
            ("set_agent_section", ["id": .string("s1"), "name": .null], .setAgentSection),
            ("set_session_section", [
                "session_id": .string("session-1"),
                "section_id": .string("s1"),
            ], .setSessionSection),
            ("set_session_section", [
                "session_id": .string("session-1"),
                "section_id": .null,
            ], .setSessionSection),
            ("set_section_order", [
                "names": .array([.string("agents_section:s1"), .string("agents_folder:85")]),
            ], .setSectionOrder),
            ("set_section_colour", [
                "name": .string("agents_folder:85"),
                "colour": .string("rose"),
            ], .setSectionColour),
            ("set_section_colour", [
                "name": .string("agents_folder:85"),
                "colour": .null,
            ], .setSectionColour),
            ("set_process_rows", ["rows": .number(7)], .setProcessRows),
            ("change_setting", ["key": .string("processes.rows"), "value": .number(7)], .changeSetting),
            ("change_setting", ["key": .string("processes.rows"), "reset": .bool(true)], .changeSetting),
            ("settle_window_settings", [
                "values": .object(["signs.move": .bool(false)]),
                "owed": .array([.object([
                    "key": .string("signs.move"), "value": .bool(false), "at_ms": .number(1_800_000_000_000),
                ])]),
            ], .settleWindowSettings),
            ("settle_window_settings", ["owed": .array([])], .settleWindowSettings),
            ("answer_setting_ask", ["id": .string("f-1"), "change": .bool(false)], .answerSettingAsk),
            ("remove_queue", ["project": .string("/p"), "name": .string("landing")], .removeQueue),
            ("remove_outside_queue", ["name": .string("cluster")], .removeOutsideQueue),
            ("answer_queue_proposal", ["id": .string("q-1"), "allow": .bool(true)], .answerQueueProposal),
            ("set_load_hold", [
                "held": .bool(true), "queue": .object(["project": .string("/p"), "name": .string("landing")]),
            ], .setLoadHold),
            ("set_owner_terminal", ["tty": .string("ttys041")], .setOwnerTerminal),
            ("set_owner_terminal", ["tty": .null], .setOwnerTerminal),
            ("set_owner_terminal", ["tty": .string("pts/3")], .setOwnerTerminal),
            ("describe_adb", [:], .describeAdb),
            ("describe_ios", [:], .describeIos),
            ("start_adb_server", [:], .startAdbServer),
            ("connect_device_over_wifi", [
                "serial": .string("RZCX61HDS1H"),
                "port": .number(5555),
            ], .connectDeviceOverWifi),
            ("connect_device_at_address", [
                "address": .string("192.168.14.184:5555"),
            ], .connectDeviceAtAddress),
            ("disconnect_device", [
                "address": .string("192.168.14.184:5555"),
            ], .disconnectDevice),
            // A phone on «Wireless debugging» is disconnected by the name its
            // service goes by: the server knows it by no address at all.
            ("disconnect_device", [
                "address": .string("adb-0I73C30I23101BED-xtsyJc._adb-tls-connect._tcp"),
            ], .disconnectDevice),
            ("forget_ios_device", [
                "udid": .string("00008110-001600DE0E0B801E"),
            ], .forgetIosDevice),
            // Forty hex digits, which is what a phone older than the iPhone XS
            // gives.
            ("forget_ios_device", [
                "udid": .string("a1b2c3d4e5f60718293a4b5c6d7e8f9012345678"),
            ], .forgetIosDevice),
            ("prepare_ios_device", [
                "udid": .string("00008110-001600DE0E0B801E"),
            ], .prepareIosDevice),
            ("pair_ios_device", [
                "udid": .string("00008101-001E74441E03001E"),
            ], .pairIosDevice),
            ("app_call_done", [
                "call_id": .string("6F1C2A0E-1B7D-4C55-9E0B-3D2A9F1E7C44"),
                "result": .object(["pid": .number(42)]),
            ], .appCallDone),
            ("app_call_done", [
                "call_id": .string("6F1C2A0E-1B7D-4C55-9E0B-3D2A9F1E7C44"),
                "error": .string("capture_failed"),
            ], .appCallDone),
            // Every field of a capture may be left to its default.
            ("capture_screen", [:], .captureScreen),
            ("capture_screen", [
                "app": .string("Simulator"),
                "title": .string("iPhone 16"),
                "scale": .number(2),
            ], .captureScreen),
            ("describe_app", [:], .describeApp),
            ("run_in_app", [
                "argv": .array([.string("flutter"), .string("run"), .string("-d"), .string("macos")]),
                "cwd": .string("/Users/owner/development/saqlume"),
                "reason": .string("See whether the panel draws the new row"),
            ], .runInApp),
            // Sixty-four arguments of the longest length, and a reason of the
            // longest length in letters that take two bytes each.
            ("run_in_app", [
                "argv": .array(Array(repeating: .string(String(repeating: "a", count: 4_096)), count: 64)),
                "cwd": .string("/"),
                "reason": .string(String(repeating: "ж", count: 300)),
            ], .runInApp),
            ("describe_run", ["run_id": .string("run-6F1C2A0E")], .describeRun),
            ("stop_run", ["run_id": .string("run-6F1C2A0E")], .stopRun),
            ("take_device", [:], .takeDevice),
            ("take_device", [
                "device": .string("192.168.1.5:5555"),
                "for": .string("90m"),
                "apps": .array([.string("com.example.app")]),
                "wait": .string("10m"),
                // An agent's tool, so Codex names the thread it is called for.
                "thread": .string("019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"),
            ], .takeDevice),
            ("drop_device", [:], .dropDevice),
            ("drop_device", ["device": .string("R5CX61HDS1H")], .dropDevice),
            ("describe_devices", [:], .describeDevices),
            ("set_summary", ["now": .string("reading the tests")], .setSummary),
            ("ready_to_end", [:], .readyToEnd),
            ("ask_picker", [
                "vendor": .string("claude"), "session_id": .string("0b6c1f0e-3a7d"), "pid": .number(4242),
                "questions": .array([.object([
                "question": .string("Which colour?\nPick one."), "header": .string("Colour"),
                "multi_select": .bool(false),
                "options": .array([.object(["label": .string("Red")]),
                                   .object(["label": .string("Blue"), "description": .string("Cold")])]),
            ])]),
            ], .askPicker),
            ("poll_limits", ["vendor": .string("codex")], .pollLimits),
            ("answer_picker", [
                "vendor": .string("claude"), "session_id": .string("0b6c1f0e-3a7d"),
                "id": .string("5F0B2C3D-0000-4000-8000-000000000000"), "answers": .array([.string("Red, Blue")]),
            ], .answerPicker),
            ("decline_picker", [
                "vendor": .string("claude"), "session_id": .string("0b6c1f0e-3a7d"),
                "id": .string("5F0B2C3D-0000-4000-8000-000000000000"),
            ], .declinePicker),
            ("ask_permission", [
                "vendor": .string("claude"), "session_id": .string("0b6c1f0e-3a7d"), "pid": .number(4242),
                "tool": .string("Bash"), "what": .string("rtk git log --oneline -5"),
                "options": .array([
                    .object(["kind": .string("allow")]),
                    .object(["kind": .string("rule"), "text": .string("rtk git *")]),
                    .object(["kind": .string("accept_edits")]),
                    .object(["kind": .string("deny")]),
                ]),
            ], .askPermission),
            ("ask_permission", [
                "vendor": .string("claude"), "session_id": .string("0b6c1f0e-3a7d"), "pid": .number(4242),
                "tool": .string("Read"), "asked_at": .string("2026-12-09T10:03:00.250Z"),
                "options": .array([.object(["kind": .string("allow")]), .object(["kind": .string("deny")])]),
            ], .askPermission),
            ("answer_permission", [
                "vendor": .string("claude"), "session_id": .string("0b6c1f0e-3a7d"),
                "id": .string("5F0B2C3D-0000-4000-8000-000000000000"), "option": .number(2),
            ], .answerPermission),
            ("ready_to_end", ["thread": .string("019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b")], .readyToEnd),
            ("describe_conversation", ["key": .string("claude:0b6c1f0e-3a7d")], .describeConversation),
            (
                "describe_conversation",
                ["key": .string("claude:0b6c1f0e-3a7d"), "since": .number(12), "run": .string("5F0B-2C")],
                .describeConversation
            ),
            ("set_summary", ["suggestions": .array([.string("run the checks"), .string("show it")])], .setSummary),
            ("set_summary", ["suggestions": .array([])], .setSummary),
            (
                "set_summary",
                [
                    "suggestions": .array([.string("run the checks"), .string("show it")]),
                    "recommended": .array([.number(2)]),
                ],
                .setSummary
            ),
            (
                "set_summary",
                [
                    "suggestions": .array([.string("run the checks"), .string("show branch <name>")]),
                    "drafts": .array([.number(2)]),
                ],
                .setSummary
            ),
            ("set_device_lease", ["device": .string("R5CX61HDS1H")], .setDeviceLease),
            ("drop_device_lease", ["device": .string("00008110-001600DE0E0B801E")], .dropDeviceLease),
            ("seize_device_lease", ["device": .string("R5CX61HDS1H")], .seizeDeviceLease),
            ("hand_over_device_lease", ["device": .string("R5CX61HDS1H"), "to": .string("queue")],
             .handOverDeviceLease),
            ("check_device_command", [
                "vendor": .string("claude"),
                "session_id": .string("0b6c1f0e-3a7d-4f5e-9a2b-8c1d2e3f4a5b"),
                "touches": .array([.object([
                    "what": .string("adb shell"), "device": .null,
                    "package_only": .bool(false), "app": .null,
                ])]),
            ], .checkDeviceCommand),
            ("check_heavy_run", [
                "vendor": .string("claude"), "session_id": .string("0b6c1f0e-3a7d-4f5e-9a2b-8c1d2e3f4a5b"),
            ], .checkHeavyRun),
            ("check_turn_end", [
                "vendor": .string("claude"), "session_id": .string("0b6c1f0e-3a7d-4f5e-9a2b-8c1d2e3f4a5b"),
                "at": .string("2026-12-26T04:00:00Z"),
            ], .checkTurnEnd),
            ("check_no_task", [
                "vendor": .string("claude"), "session_id": .string("0b6c1f0e-3a7d-4f5e-9a2b-8c1d2e3f4a5b"),
                "cwd": .string("/work/app"),
            ], .checkNoTask),
        ]

        for (index, item) in cases.enumerated() {
            let response = await router.handle(RequestEnvelope(
                requestID: "request-\(index)",
                type: item.0,
                payload: item.1
            ))
            XCTAssertNil(response.error, "Unexpected failure for \(item.0)")
            XCTAssertEqual(response.type, "handled")
        }

        let kinds = await handler.kinds()
        let routedHookEvent = await handler.lastHookEvent()
        XCTAssertEqual(kinds, cases.map(\.2))
        XCTAssertEqual(routedHookEvent, event)
    }

    /// «может, достаточно в recommended передавать номера, а не заново
    /// строки?» (the owner, 2026-11-13): the session names its marks, the
    /// recommended and the drafts, by number, counting from 1, and the helper
    /// keeps them as the ways' words.
    func testMarkedWaysAreNamedByNumberAndKeptAsTheirWords() throws {
        let request = try HelperRouteRequest.decode(kind: .setSummary, payload: [
            "suggestions": .array([.string("run the checks"), .string("show it"), .string("merge it")]),
            "recommended": .array([.number(3), .number(1)]),
            "drafts": .array([.number(2)]),
        ])
        guard case let .setSummary(_, _, suggestions, recommended, drafts, _, _, _, _) = request else {
            return XCTFail("not a summary: \(request)")
        }
        XCTAssertEqual(suggestions, ["run the checks", "show it", "merge it"])
        XCTAssertEqual(recommended, ["merge it", "run the checks"])
        XCTAssertEqual(drafts, ["show it"])
    }

    /// What a session waits for goes alone or beside its lines, with nothing
    /// this build cannot name (task 529).
    func testAWaitIsReadAsTheSessionWroteIt() throws {
        let wait: [String: JSONValue] = [
            "for": .string("own"), "what": .string("сборка"), "overdue_in": .string("30m"),
        ]
        let request = try HelperRouteRequest.decode(
            kind: .setSummary, payload: ["waiting": .object(wait), "knows_waiting": .bool(true)])
        XCTAssertEqual(request, .setSummary(
            overall: nil, now: nil, suggestions: nil,
            waiting: SessionWaitWord(whom: "own", what: "сборка", overdueIn: "30m"), knowsWaiting: true))
        let limited = try HelperRouteRequest.decode(kind: .setSummary, payload: [
            "waiting": .object(["for": .string("limit"), "what": .string("перевод")]), "knows_waiting": .bool(true),
            "knows_limit_waiting": .bool(true),
        ])
        XCTAssertEqual(limited, .setSummary(
            overall: nil, now: nil, suggestions: nil, waiting: SessionWaitWord(whom: "limit", what: "перевод"),
            knowsWaiting: true, knowsLimitWait: true))
        for payload: [String: JSONValue] in [
            ["knows_waiting": .bool(true)], ["waiting": .string("own")],
            ["waiting": .object(wait.merging(["mood": .string("calm")]) { $1 })],
        ] {
            XCTAssertThrowsError(try HelperRouteRequest.decode(kind: .setSummary, payload: payload), "\(payload)")
        }
    }

    /// The window's «Видел» names the episode the owner saw by its
    /// beginning, so a call that has gone on to another keeps it; an older
    /// window names none (task 403).
    func testSeeingASessionNamesTheEpisodeItSawWhenTheWindowGivesIt() throws {
        let with = try HelperRouteRequest.decode(kind: .acknowledgeSession, payload: [
            "session_id": .string("session-1"), "since": .string("2026-12-18T10:00:02.500Z"),
        ])
        guard case let .acknowledgeSession(id, since) = with else { return XCTFail("not seeing: \(with)") }
        XCTAssertEqual(id, "session-1")
        XCTAssertEqual(since?.timeIntervalSince1970 ?? 0, 1_797_588_002.5, accuracy: 0.001)
        let without = try HelperRouteRequest.decode(kind: .acknowledgeSession, payload: [
            "session_id": .string("session-1"),
        ])
        guard case let .acknowledgeSession(_, none) = without else { return XCTFail("not seeing: \(without)") }
        XCTAssertNil(none)
    }

    func testRejectsMalformedOrOversizedRuntimePayloadsBeforeHandler() async {
        let handler = RecordingHelperRequestHandler()
        let router = RequestRouter(runtimeHandler: handler)
        let malformed: [(String, [String: JSONValue])] = [
            // A field this build does not know is malformed only on a strict route;
            // an additive one accepts it, which ProtocolCodecTests asserts directly.
            ("confirm_stop", [
                "session_id": .string("session-1"),
                "unexpected": .bool(true),
            ]),
            ("set_telegram_token", ["token": .string(String(repeating: "x", count: 4_097))]),
            ("query_history", [
                "from": .string("2026-04-24T05:26:40Z"),
                "to": .string("2026-04-24T04:26:40Z"),
                "limit": .number(2_001),
            ]),
            ("query_host_series", [
                "from": .string("2026-04-23T05:26:40Z"),
                "to": .string("2026-04-24T05:26:40Z"),
                "buckets": .number(1_001),
            ]),
            ("query_incidents", [
                "from": .string("2026-04-23T05:26:40Z"),
                "to": .string("2026-04-24T05:26:40Z"),
                "limit": .number(0),
            ]),
            ("export_diagnostics", [
                "manifest_hash": .string("not-a-sha256"),
                "destination_path": .string("relative/path"),
            ]),
            ("prepare_stop", ["session_id": .string("")]),
            ("acknowledge_session", ["session_id": .string("../etc")]),
            ("acknowledge_session", ["session_id": .string("s"), "since": .string("yesterday")]),
            ("set_session_tracking", ["session_id": .string("s"), "muted": .string("yes")]),
            ("set_session_tracking", ["session_id": .string("s"), "muted": .bool(true), "extra": .bool(true)]),
            // The name of an AVD or the UDID of a simulator, nothing else.
            ("set_device_pin", ["device": .string("Pixel 4"), "pinned": .bool(true)]),
            ("set_device_pin", ["device": .string("../avd"), "pinned": .bool(true)]),
            ("set_device_pin", ["device": .string("Pixel_4"), "pinned": .string("yes")]),
            // A folder as the snapshot writes one, nothing else.
            ("set_folder_pin", ["folder": .string("development/my"), "pinned": .bool(true)]),
            ("set_folder_pin", ["folder": .string("~/a\nb"), "pinned": .bool(true)]),
            ("set_folder_pin", ["folder": .string("~/a"), "pinned": .string("yes")]),
            ("set_folder_pin", ["folder": .string("~/a"), "pinned": .bool(true), "extra": .bool(true)]),
            ("set_owner_terminal", [:]),
            ("set_owner_terminal", ["tty": .string("ttys04a")]),
            ("set_owner_terminal", ["tty": .string("/dev/ttys041")]),
            ("set_owner_terminal", ["tty": .string("pts/")]),
            ("set_owner_terminal", ["tty": .string("pts/3a")]),
            ("set_owner_terminal", ["tty": .string("/dev/pts/3")]),
            ("set_owner_terminal", ["tty": .bool(true)]),
            ("set_owner_terminal", ["tty": .string("ttys041"), "extra": .bool(true)]),
            // An address goes back out inside a service name, so anything that
            // could end a frame or name a second service is refused here.
            ("connect_device_at_address", ["address": .string("192.168.14.184")]),
            ("connect_device_at_address", ["address": .string("192.168.14.184:0")]),
            ("connect_device_at_address", ["address": .string("192.168.14.184:70000")]),
            ("connect_device_at_address", ["address": .string("phone.local:5555")]),
            ("connect_device_at_address", ["address": .string("192.168.14.184:5555 x")]),
            // A Codex thread is a UUID, and only an agent's tool route names one.
            ("describe_app", ["thread": .string("thread-b")]),
            ("describe_app", ["thread": .number(1)]),
            ("describe_caller", ["thread": .string("019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b")]),
            ("disconnect_device", ["address": .string(":5555")]),
            ("disconnect_device", ["address": .string("adb-RZ CX._adb-tls-connect._tcp")]),
            ("disconnect_device", ["address": .string("adb-RZCX._adb-tls-connect._tcp;x")]),
            ("disconnect_device", ["address": .string("adb-RZCX._adb-tls-pairing._tcp")]),
            ("disconnect_device", ["address": .string("adb-._adb-tls-connect._tcp")]),
            // Only a press that disconnects takes the service's name: no press
            // of the panel connects a phone by it, so none remembers it either.
            ("connect_device_at_address", [
                "address": .string("adb-0I73C30I23101BED-xtsyJc._adb-tls-connect._tcp"),
            ]),
            ("forget_adb_address", [
                "address": .string("adb-0I73C30I23101BED-xtsyJc._adb-tls-connect._tcp"),
            ]),
            ("connect_device_over_wifi", ["serial": .string("RZ 61"), "port": .number(5555)]),
            ("connect_device_over_wifi", ["serial": .string("RZCX"), "port": .number(0)]),
            ("connect_device_over_wifi", ["serial": .string("RZCX"), "port": .number(70000)]),
            ("connect_device_over_wifi", ["serial": .string("RZCX")]),
            ("describe_adb", ["extra": .bool(true)]),
            ("start_adb_server", ["extra": .bool(true)]),
            // The panel sends back only a UDID the helper gave it.
            ("forget_ios_device", [:]),
            ("forget_ios_device", ["udid": .string("")]),
            ("forget_ios_device", ["udid": .string("00008110 001600DE0E0B801E")]),
            ("forget_ios_device", ["udid": .string("../ios_device_names")]),
            ("forget_ios_device", ["udid": .string("00008110-001600DE0E0B801E'")]),
            ("forget_ios_device", ["udid": .number(8110)]),
            ("pair_ios_device", [:]),
            ("pair_ios_device", ["udid": .string("--device")]),
            ("pair_ios_device", ["udid": .string("00008101-001E74441E03001E --timeout 9")]),
            ("prepare_ios_device", [:]),
            ("prepare_ios_device", ["udid": .string("--device")]),
            ("prepare_ios_device", ["udid": .string("00008110-001600DE0E0B801E --json-output /tmp/x")]),
            ("prepare_ios_device", [
                "udid": .string("00008110-001600DE0E0B801E"),
                "extra": .bool(true),
            ]),
            ("forget_ios_device", [
                "udid": .string("00008110-001600DE0E0B801E"),
                "extra": .bool(true),
            ]),
            ("hook_event", [
                "vendor": .string("codex"),
                "event": .string("PostToolUse"),
                "session_id": .string("session-1"),
                "cwd_basename": .string("/private/project/saqlume"),
                "timestamp": .string("2026-04-24T04:26:40Z"),
            ]),
            // The owner's message comes as the bridge cut it: no control
            // character, not past the length an answer keeps.
            ("hook_event", [
                "vendor": .string("claude"),
                "event": .string("UserPromptSubmit"),
                "session_id": .string("session-1"),
                "cwd_basename": .string("saqlume"),
                "timestamp": .string("2026-04-24T04:26:40Z"),
                "prompt": .string("две\u{7}строки"),
            ]),
            ("hook_event", [
                "vendor": .string("claude"),
                "event": .string("UserPromptSubmit"),
                "session_id": .string("session-1"),
                "cwd_basename": .string("saqlume"),
                "timestamp": .string("2026-04-24T04:26:40Z"),
                "prompt": .string(String(repeating: "ж", count: SessionSummary.longestAnswer + 1)),
            ]),
            // Armed words come folded, as the bridge folds them, and no
            // longer than a message.
            ("hook_event", [
                "vendor": .string("claude"),
                "event": .string("PostToolUse"),
                "session_id": .string("session-1"),
                "cwd_basename": .string("saqlume"),
                "timestamp": .string("2026-04-24T04:26:40Z"),
                "scheduled_prompt": .string("две  строки"),
            ]),
            ("hook_event", [
                "vendor": .string("claude"),
                "event": .string("PostToolUse"),
                "session_id": .string("session-1"),
                "cwd_basename": .string("saqlume"),
                "timestamp": .string("2026-04-24T04:26:40Z"),
                "scheduled_prompt": .string(String(repeating: "ж", count: SessionSummary.longestAnswer + 1)),
            ]),
            ("describe_conversation", [:]),
            ("describe_conversation", ["key": .string("claude:a b")]),
            ("describe_conversation", ["key": .string("claude:a"), "extra": .bool(true)]),
            ("describe_conversation", ["key": .string("claude:a"), "since": .number(-1)]),
            ("describe_conversation", ["key": .string("claude:a"), "since": .number(1.5)]),
            ("describe_conversation", ["key": .string("claude:a"), "run": .string("a b")]),
            // A window answers a call with what it found or why it could not,
            // never both and never neither: either would leave the agent with
            // an answer the helper has to guess at.
            ("app_call_done", ["call_id": .string("call-1")]),
            ("app_call_done", [
                "call_id": .string("call-1"),
                "result": .object([:]),
                "error": .string("capture_failed"),
            ]),
            ("app_call_done", ["result": .object([:])]),
            ("app_call_done", ["call_id": .string("call 1"), "result": .object([:])]),
            ("app_call_done", ["call_id": .string("call-1"), "result": .array([])]),
            ("app_call_done", ["call_id": .string("call-1"), "error": .string("")]),
            ("app_call_done", ["call_id": .string("call-1"), "error": .number(1)]),
            ("app_call_done", [
                "call_id": .string("call-1"),
                "result": .object([:]),
                "extra": .bool(true),
            ]),
            // A capture is of the screen or of an app's window, at one pixel a
            // point or two; a title names a window only of an app.
            ("capture_screen", ["title": .string("iPhone")]),
            ("capture_screen", ["app": .string("")]),
            ("capture_screen", ["app": .number(1)]),
            ("capture_screen", ["scale": .number(3)]),
            ("capture_screen", ["scale": .number(1.5)]),
            ("capture_screen", ["scale": .string("2")]),
            ("capture_screen", ["extra": .bool(true)]),
            ("describe_app", ["extra": .bool(true)]),
            // A lease route is strict, and its durations are words.
            ("take_device", ["extra": .bool(true)]),
            ("take_device", ["for": .number(90)]),
            // Single inner spaces are an iPhone's own name; doubled ones are not.
            ("take_device", ["device": .string("R5CX  61")]),
            ("take_device", ["apps": .array(Array(repeating: .string("com.a"), count: 21))]),
            ("drop_device", ["device": .string("")]),
            ("describe_devices", ["extra": .bool(true)]),
            ("set_summary", [:]),
            ("ready_to_end", ["extra": .bool(true)]),
            // A picker is Claude Code's, its words clean, its answers one a question.
            ("ask_picker", ["vendor": .string("codex"), "session_id": .string("s1"), "pid": .number(4242), "questions": .array([.object([
                "question": .string("Which colour?\nPick one."), "header": .string("Colour"),
                "multi_select": .bool(false),
                "options": .array([.object(["label": .string("Red")]),
                                   .object(["label": .string("Blue"), "description": .string("Cold")])]),
            ])])]),
            ("ask_picker", ["vendor": .string("claude"), "session_id": .string("s1"), "pid": .number(4242), "questions": .array([])]),
            ("ask_picker", ["vendor": .string("claude"), "session_id": .string("s1"), "pid": .number(0), "questions": .array([.object([
                "question": .string("Which colour?\nPick one."), "header": .string("Colour"),
                "multi_select": .bool(false),
                "options": .array([.object(["label": .string("Red")]),
                                   .object(["label": .string("Blue"), "description": .string("Cold")])]),
            ])])]),
            ("ask_picker", ["vendor": .string("claude"), "session_id": .string("s1"), "pid": .number(4242), "questions": .array([.object([
                "question": .string("Which\u{7}?"), "multi_select": .bool(false), "options": .array([]),
            ])])]),
            ("ask_picker", ["vendor": .string("claude"), "session_id": .string("s1"), "pid": .number(4242), "questions": .array([.object([
                "question": .string("Which?"), "multi_select": .bool(false),
                "options": .array([.object(["label": .string("two\nlines")])]),
            ])])]),
            ("ask_picker", ["vendor": .string("claude"), "session_id": .string("s1"), "pid": .number(4242), "questions": .array([.object([
                "question": .string("Which colour?\nPick one."), "header": .string("Colour"),
                "multi_select": .bool(false),
                "options": .array([.object(["label": .string("Red")]),
                                   .object(["label": .string("Blue"), "description": .string("Cold")])]),
            ])]), "extra": .bool(true)]),
            ("answer_picker", [
                "vendor": .string("claude"), "session_id": .string("s1"), "id": .string("p1"), "answers": .array([]),
            ]),
            // A question unanswered is null, not a word of another kind.
            ("answer_picker", [
                "vendor": .string("claude"), "session_id": .string("s1"), "id": .string("p1"),
                "answers": .array([.null, .number(1)]),
            ]),
            // The owner's Esc names the picker and nothing else: answers with
            // it would be a word half answered, half taken back.
            ("decline_picker", ["vendor": .string("claude"), "session_id": .string("s1")]),
            ("decline_picker", [
                "vendor": .string("claude"), "session_id": .string("s1"), "id": .string("p1"),
                "answers": .array([.string("Red")]),
            ]),
            ("decline_picker", ["vendor": .string("codex"), "session_id": .string("s1"), "id": .string("p1")]),
            ("answer_picker", [
                "vendor": .string("claude"), "session_id": .string("s1"), "id": .string("p1"),
                "answers": .array([.string(String(repeating: "ж", count: PickerQuestion.longestAnswer + 1))]),
            ]),
            // A question of permission is Claude Code's, of a tool the
            // window answers, its line and its answers shown whole: yes
            // first, no last, each kind saying what it allows when it does.
            ("ask_permission", Self.permission { $0["vendor"] = .string("codex") }),
            ("ask_permission", Self.permission { $0["tool"] = .string("mcp__srv__tool") }),
            ("ask_permission", Self.permission { $0["tool"] = .string("AskUserQuestion") }),
            ("ask_permission", Self.permission { $0["pid"] = .number(0) }),
            ("ask_permission", Self.permission { $0["what"] = .string("git add a\ngit commit") }),
            ("ask_permission", Self.permission {
                $0["what"] = .string(String(repeating: "x", count: PermissionAsk.longestWhat + 1))
            }),
            ("ask_permission", Self.permission { $0["extra"] = .bool(true) }),
            ("ask_permission", Self.permission { $0["options"] = .array([.object(["kind": .string("allow")])]) }),
            ("ask_permission", Self.permission { $0["options"] = .array([
                .object(["kind": .string("deny")]), .object(["kind": .string("allow")]),
            ]) }),
            ("ask_permission", Self.permission { $0["options"] = .array([
                .object(["kind": .string("allow")]), .object(["kind": .string("deny")]), .object(["kind": .string("deny")]),
            ]) }),
            ("ask_permission", Self.permission { $0["options"] = .array([
                .object(["kind": .string("allow")]), .object(["kind": .string("bypass")]), .object(["kind": .string("deny")]),
            ]) }),
            ("ask_permission", Self.permission { $0["options"] = .array([
                .object(["kind": .string("allow")]), .object(["kind": .string("rule")]), .object(["kind": .string("deny")]),
            ]) }),
            ("ask_permission", Self.permission { $0["options"] = .array([
                .object(["kind": .string("allow")]), .object(["kind": .string("accept_edits"), "text": .string("x")]),
                .object(["kind": .string("deny")]),
            ]) }),
            ("ask_permission", Self.permission { $0["options"] = .array([
                .object(["kind": .string("allow")]), .object(["kind": .string("rule"), "text": .string("GH_TOKEN=abc *")]),
                .object(["kind": .string("deny")]),
            ]) }),
            ("ask_permission", Self.permission { $0["options"] = .array(
                [.object(["kind": .string("allow")])]
                    + Array(repeating: .object(["kind": .string("accept_edits")]), count: PermissionGuard.mostOptions - 1)
                    + [.object(["kind": .string("deny")])]
            ) }),
            ("answer_permission", [
                "vendor": .string("claude"), "session_id": .string("s1"), "id": .string("p1"), "option": .number(-1),
            ]),
            ("answer_permission", [
                "vendor": .string("claude"), "session_id": .string("s1"), "id": .string("p1"), "option": .number(1.5),
            ]),
            ("answer_permission", [
                "vendor": .string("claude"), "session_id": .string("s1"), "id": .string("p1"),
                "option": .number(Double(PermissionGuard.mostOptions)),
            ]),
            ("answer_permission", [
                "vendor": .string("codex"), "session_id": .string("s1"), "id": .string("p1"), "option": .number(0),
            ]),
            ("set_summary", ["now": .string(" \n ")]),
            ("set_summary", ["now": .string(String(repeating: "ж", count: 301))]),
            ("set_summary", ["overall": .number(1)]),
            ("set_summary", ["ask": .string("the owner's message comes by the hook")]),
            ("set_summary", ["now": .string("x"), "extra": .bool(true)]),
            ("set_summary", ["suggestions": .string("one, not a list")]),
            ("set_summary", ["suggestions": .array([.number(1)])]),
            ("set_summary", ["suggestions": .array([.string(" ")])]),
            ("set_summary", ["suggestions": .array([.string(String(repeating: "ж", count: 301))])]),
            ("set_summary", ["suggestions": .array([.string("show it"), .string("show  it")])]),
            ("set_summary", ["suggestions": .array((1...6).map { .string("way \($0)") })]),
            // A mark goes with the ways it marks, by the number of one of them.
            ("set_summary", ["now": .string("x"), "recommended": .array([.number(1)])]),
            ("set_summary", ["suggestions": .array([.string("show it")]), "recommended": .array([.number(2)])]),
            ("set_summary", ["suggestions": .array([.string("show it")]), "recommended": .array([.number(0)])]),
            ("set_summary", ["suggestions": .array([.string("show it")]), "recommended": .array([.number(1.5)])]),
            (
                "set_summary",
                ["suggestions": .array([.string("show it")]), "recommended": .array([.number(1), .number(1)])]
            ),
            (
                "set_summary",
                ["suggestions": .array([.string("show it")]), "recommended": .array([.string("show it")])]
            ),
            ("set_summary", ["suggestions": .array([.string("show it")]), "recommended": .number(1)]),
            ("set_summary", ["now": .string("x"), "drafts": .array([.number(1)])]),
            ("set_summary", ["suggestions": .array([.string("show it")]), "drafts": .array([.number(2)])]),
            ("set_summary", ["suggestions": .array([.string("show it")]), "drafts": .array([.string("show it")])]),
            ("set_device_lease", [:]),
            ("drop_device_lease", ["device": .string("R5CX61HDS1H"), "extra": .bool(true)]),
            ("seize_device_lease", [:]),
            ("hand_over_device_lease", ["device": .string("R5CX61HDS1H"), "to": .string("someone")]),
            // The guard's caller is the hook bridge, never a tool.
            ("check_device_command", [
                "vendor": .string("claude"),
                "session_id": .string("s"),
                "touches": .array([.object(["what": .string("adb shell"), "package_only": .bool(false)])]),
                "thread": .string("019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"),
            ]),
            ("check_device_command", ["vendor": .string("claude"), "session_id": .string("s"), "touches": .array([])]),
            // A command is a program and up to sixty-four arguments of up to
            // 4096 bytes, none carrying NUL, run in a whole path for a reason
            // the owner can read on one line.
            ("run_in_app", ["cwd": .string("/tmp"), "reason": .string("why")]),
            ("run_in_app", ["argv": .array([]), "cwd": .string("/tmp"), "reason": .string("why")]),
            ("run_in_app", [
                "argv": .array(Array(repeating: .string("a"), count: 65)),
                "cwd": .string("/tmp"),
                "reason": .string("why"),
            ]),
            ("run_in_app", [
                "argv": .array([.string(String(repeating: "a", count: 4_097))]),
                "cwd": .string("/tmp"),
                "reason": .string("why"),
            ]),
            ("run_in_app", ["argv": .array([.string("")]), "cwd": .string("/tmp"), "reason": .string("why")]),
            ("run_in_app", ["argv": .array([.number(1)]), "cwd": .string("/tmp"), "reason": .string("why")]),
            ("run_in_app", ["argv": .string("ls -la"), "cwd": .string("/tmp"), "reason": .string("why")]),
            ("run_in_app", [
                "argv": .array([.string("ls"), .string("a\u{0}b")]),
                "cwd": .string("/tmp"),
                "reason": .string("why"),
            ]),
            ("run_in_app", ["argv": .array([.string("ls")]), "cwd": .string("tmp"), "reason": .string("why")]),
            ("run_in_app", ["argv": .array([.string("ls")]), "cwd": .string(""), "reason": .string("why")]),
            ("run_in_app", ["argv": .array([.string("ls")]), "cwd": .string("/tmp"), "reason": .string("")]),
            ("run_in_app", ["argv": .array([.string("ls")]), "cwd": .string("/tmp"), "reason": .string("   ")]),
            ("run_in_app", [
                "argv": .array([.string("ls")]),
                "cwd": .string("/tmp"),
                "reason": .string(String(repeating: "a", count: 301)),
            ]),
            ("run_in_app", ["argv": .array([.string("ls")]), "cwd": .string("/tmp"), "reason": .string("one\ntwo")]),
            ("run_in_app", ["argv": .array([.string("ls")]), "cwd": .string("/tmp")]),
            ("run_in_app", [
                "argv": .array([.string("ls")]),
                "cwd": .string("/tmp"),
                "reason": .string("why"),
                "session_id": .string("someone-else"),
            ]),
            ("describe_run", [:]),
            ("describe_run", ["run_id": .string("../runs.json")]),
            ("describe_run", ["run_id": .string("run-1"), "extra": .bool(true)]),
            ("stop_run", ["run_id": .string("")]),
            ("stop_run", ["run_id": .number(1)]),
        ]

        for (index, item) in malformed.enumerated() {
            let response = await router.handle(RequestEnvelope(
                requestID: "malformed-\(index)",
                type: item.0,
                payload: item.1
            ))
            XCTAssertEqual(response.error?.code, "invalid_request", item.0)
        }
        let handledKinds = await handler.kinds()
        XCTAssertTrue(handledKinds.isEmpty)
    }

    /// A saqlume-mcp process lives as long as the agent's session and keeps the
    /// tool list it started with, so after an update it may still call a route
    /// the helper no longer has. On 2026-10-20 an agent asked for
    /// capture_window and heard only «Unknown saqlume request type». The old
    /// server's own words cannot change, so the helper's answer names the tool
    /// that took the route's place; the code stays the one the window reads as
    /// «the helper is older than this request».
    func testARetiredRouteNamesTheToolThatReplacedIt() async throws {
        let router = RequestRouter()

        let response = await router.handle(try RequestEnvelope(
            requestID: "capture-1",
            type: "capture_window",
            payload: [:]
        ))

        XCTAssertEqual(response.error?.code, "unknown_request")
        let message = try XCTUnwrap(response.error?.message)
        XCTAssertTrue(message.contains("capture_screen"), message)
        XCTAssertTrue(message.contains("restart"), message)
    }

    /// A saqlume-mcp started before task 393 asks by the routes' names of
    /// periodic tasks: each reaches the handler as the route of its new name,
    /// whole, through the router.
    func testARoutesFormerNameReachesTheRouteOfItsNewName() async throws {
        let handler = RecordingHelperRequestHandler()
        let router = RequestRouter(runtimeHandler: handler)
        // Every old route's name of task 393: a build before sends each.
        XCTAssertEqual(
            Set(HelperRouteKind.formerNames.keys),
            ["run_periodic", "periodic_run", "periodic_announced", "periodic_pause_run", "periodic_return_answer"])
        // Each with its fixture as a build before sent it, which stays
        // beside its new name's.
        let fixtures = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("protocol/fixtures/requests")
        for (former, kind) in HelperRouteKind.formerNames.sorted(by: { $0.key < $1.key }) {
            XCTAssertNil(HelperRouteKind(rawValue: former), "\(former) is no route's name now")
            let line = try String(contentsOf: fixtures.appendingPathComponent(former + ".jsonl"), encoding: .utf8)
            let request = try ProtocolCodec.decodeRequest(Data(line.trimmingCharacters(in: .whitespacesAndNewlines).utf8))
            XCTAssertEqual(request.type, former)
            let response = await router.handle(request)
            XCTAssertNil(response.error, former)
            let handled = await handler.kinds()
            XCTAssertEqual(handled.last, kind, former)
        }
    }

    /// A route that never was keeps the plain answer.
    func testAnUnknownRouteIsNotGivenAReplacement() async throws {
        let router = RequestRouter()

        let response = await router.handle(try RequestEnvelope(
            requestID: "nothing-1",
            type: "capture_everything",
            payload: [:]
        ))

        XCTAssertEqual(response.error?.code, "unknown_request")
        XCTAssertEqual(response.error?.message, "Unknown saqlume request type")
    }

    /// The other half of the sanitising above. A refusal that knows why it refused
    /// says so: enabling Telegram without a token used to read the same as a
    /// database that would not open, and the owner had nowhere to go from either.
    func testAKnownRefusalKeepsItsOwnNameAndSentence() async {
        let handler = RecordingHelperRequestHandler(
            error: LiveHelperDaemonError.telegramTokenMissing
        )
        let router = RequestRouter(runtimeHandler: handler)

        let response = await router.handle(RequestEnvelope(
            requestID: "integrations-1",
            type: "remove_integrations",
            payload: [:]
        ))

        XCTAssertEqual(response.error?.code, "telegram_token_missing")
        XCTAssertEqual(
            response.error?.message,
            "saqlume needs a Telegram bot token first. The owner saves it in saqlume's Settings, Telegram."
        )
    }

    /// The panel says why a move was refused in its own words, so the code is
    /// what has to come through: a section deleted meanwhile and a session in
    /// another folder are different things to tell the owner.
    func testARefusedSectionRequestSaysWhichRefusalItWas() async {
        let refusals: [(AgentSectionRefusal, String)] = [
            (.unknownSection, "agent_section_unknown"),
            (.anotherFolder, "agent_section_in_another_folder"),
            (.unknownSession, "agent_session_unknown"),
            (.full, "agent_sections_full"),
        ]
        for (refusal, code) in refusals {
            let router = RequestRouter(runtimeHandler: RecordingHelperRequestHandler(error: refusal))

            let response = await router.handle(RequestEnvelope(
                requestID: "section-1",
                type: "set_session_section",
                payload: ["session_id": .string("p1"), "section_id": .string("s1")]
            ))

            XCTAssertEqual(response.error?.code, code)
            XCTAssertEqual(response.error?.message, refusal.routeFailureMessage)
        }
    }

    func testARefusedUpdateCheckSaysWhatTheFeedAnswered() async {
        let handler = RecordingHelperRequestHandler(
            error: GitHubReleaseCheckerError.httpStatus(404)
        )
        let router = RequestRouter(runtimeHandler: handler)

        let response = await router.handle(RequestEnvelope(
            requestID: "updates-1",
            type: "check_for_updates",
            payload: [:]
        ))

        XCTAssertEqual(response.error?.code, "release_feed_empty")
        XCTAssertEqual(
            response.error?.message,
            "The GitHub release feed returned HTTP status 404."
        )
    }

    func testAToolRouteHandsTheThreadItNamesToTheHandlerAndNotToTheRoute() async {
        let handler = RecordingHelperRequestHandler()
        let router = RequestRouter(runtimeHandler: handler)

        let response = await router.handle(RequestEnvelope(
            requestID: "run-1",
            type: "describe_run",
            payload: [
                "run_id": .string("run-1"),
                "thread": .string("019A1B2C-3D4E-7F60-8A9B-0C1D2E3F4A5B"),
            ]
        ))

        XCTAssertNil(response.error)
        let threads = await handler.threads()
        XCTAssertEqual(threads, ["019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"])
    }

    /// `describe_load` is a tool of Codex's thread server too: the thread it
    /// names is the caller's, not a field of the route (task 149).
    func testDescribeLoadHandsTheThreadItNamesToTheHandler() async {
        let handler = RecordingHelperRequestHandler()
        let router = RequestRouter(runtimeHandler: handler)

        let response = await router.handle(RequestEnvelope(
            requestID: "load-1",
            type: "describe_load",
            payload: ["thread": .string("019A1B2C-3D4E-7F60-8A9B-0C1D2E3F4A5B")]
        ))

        XCTAssertNil(response.error)
        let threads = await handler.threads()
        XCTAssertEqual(threads, ["019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"])
    }

    func testRuntimeHandlerFailureReturnsSanitizedErrorWithoutEchoingPayload() async {
        let canary = "SECRET_TOKEN_CANARY"
        let handler = RecordingHelperRequestHandler(error: RouteFixtureError.failed(canary))
        let router = RequestRouter(runtimeHandler: handler)

        let response = await router.handle(RequestEnvelope(
            requestID: "token-1",
            type: "set_telegram_token",
            payload: ["token": .string(canary)]
        ))

        XCTAssertEqual(response.error?.code, "request_failed")
        XCTAssertEqual(response.error?.message, "The helper request could not be completed")
        XCTAssertFalse(String(describing: response).contains(canary))
    }

    /// A question of permission the route takes, with [change] made to it.
    private static func permission(_ change: (inout [String: JSONValue]) -> Void) -> [String: JSONValue] {
        var payload: [String: JSONValue] = [
            "vendor": .string("claude"), "session_id": .string("s1"), "pid": .number(4242),
            "tool": .string("Bash"), "what": .string("git add *"),
            "options": .array([.object(["kind": .string("allow")]), .object(["kind": .string("deny")])]),
        ]
        change(&payload)
        return payload
    }
}

private enum RouteFixtureError: Error {
    case failed(String)
}

private actor RecordingHelperRequestHandler: HelperRequestHandling {
    private var requests: [HelperRouteRequest] = []
    private let error: (any Error)?

    init(error: (any Error)? = nil) {
        self.error = error
    }

    private var contexts: [RequestContext] = []

    func handle(_ request: HelperRouteRequest, context: RequestContext) async throws -> HelperRouteResponse {
        requests.append(request)
        contexts.append(context)
        if let error { throw error }
        return HelperRouteResponse(type: "handled", payload: [:])
    }

    func threads() -> [String?] {
        contexts.map(\.thread)
    }

    func kinds() -> [HelperRouteKind] {
        requests.map(\.kind)
    }

    func lastHookEvent() -> HookEvent? {
        guard case let .hookEvent(event)? = requests.last(where: { $0.kind == .hookEvent }) else {
            return nil
        }
        return event
    }
}
