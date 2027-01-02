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

/// The five routes an agent asks the window through, from the helper's side:
/// what it checks before the window hears of a request, and what it adds to
/// the call it makes.
final class AgentDeskRouteTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)

    /// A picture of the screen is the owner's whole desk, and a program in
    /// no session would take it with Saqlume's right to record the screen:
    /// it is refused before the window hears, «always allow» or not.
    func testACaptureFromOutsideEverySessionIsRefused() async throws {
        let fixture = try DaemonFixture(settings: Settings(
            sleepMode: .off,
            monitoringEnabled: false,
            agentCapturePolicy: .allow
        ))
        defer { fixture.remove() }
        let running = try await fixture.start()
        let window = try await FixtureWindow.open(on: running.daemon, answering: Self.picture)

        let code = await Self.failureCode {
            try await running.daemon.handle(.captureScreen(.screen, scale: 1))
        }

        XCTAssertEqual(code, "not_an_agent_session")
        let calls = await window.calls
        XCTAssertEqual(calls, [])
        await window.close()
        await running.runtime.shutdown()
    }

    func testACaptureAsksTheWindowWithTheDefaults() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.script]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        try await Self.makeFirstSessionOwn(running.daemon)
        let window = try await FixtureWindow.open(on: running.daemon, answering: Self.picture)
        let script = RequestContext(callerIdentity: Self.script.identity)

        let screen = try HelperRouteRequest.decode(kind: .captureScreen, payload: [:])
        let answer = try await running.daemon.handle(screen, context: script)
        let simulator = try HelperRouteRequest.decode(kind: .captureScreen, payload: [
            "app": .string("Simulator"), "title": .string("iPhone 16"), "scale": .number(2),
        ])
        _ = try await running.daemon.handle(simulator, context: script)

        let calls = await window.calls
        XCTAssertEqual(calls.map(\.name), ["capture", "capture"])
        let asked = calls.map { call in call.arguments.filter { $0.key != "caller" } }
        XCTAssertEqual(asked, [
            ["scale": .number(1), "ask": .bool(true)],
            [
                "app": .string("Simulator"), "title": .string("iPhone 16"),
                "scale": .number(2), "ask": .bool(true),
            ],
        ])
        XCTAssertEqual(answer.type, "captured")
        XCTAssertEqual(answer.payload, Self.picture)
        await window.close()
        await running.runtime.shutdown()
    }

    /// The screen with nothing named, a window by its app and perhaps a part
    /// of its title; a title alone names nothing.
    func testACaptureReadsWhatItIsOf() throws {
        let read: [([String: JSONValue], HelperRouteRequest)] = [
            ([:], .captureScreen(.screen, scale: 1)),
            (["scale": .number(2)], .captureScreen(.screen, scale: 2)),
            (["app": .string("Simulator")], .captureScreen(.window(app: "Simulator", title: nil), scale: 1)),
            (
                ["app": .string("com.apple.iphonesimulator"), "title": .string("iPhone")],
                .captureScreen(.window(app: "com.apple.iphonesimulator", title: "iPhone"), scale: 1)
            ),
        ]
        for (payload, expected) in read {
            XCTAssertEqual(try HelperRouteRequest.decode(kind: .captureScreen, payload: payload), expected)
        }
        for payload: [String: JSONValue] in [
            ["title": .string("iPhone")],
            ["app": .string("")],
            ["app": .string(String(repeating: "a", count: 201))],
            ["app": .string("Sim\nulator")],
            ["app": .number(1)],
            ["app": .string("Simulator"), "title": .string("")],
            ["app": .string("Simulator"), "title": .string(String(repeating: "t", count: 201))],
            ["scale": .number(3)],
            ["surface": .string("window")],
        ] {
            XCTAssertThrowsError(
                try HelperRouteRequest.decode(kind: .captureScreen, payload: payload),
                "\(payload)"
            )
        }
    }

    /// Linux's window starts no command as itself (task 111): a run, a
    /// question about one and its stop are refused in those words, the
    /// agent's own session's too, and the window hears nothing.
    func testRunsAreRefusedWhereTheWindowStartsNone() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.script, Self.stranger]]
        )
        fixture.windowStartsRuns = false
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let window = try await FixtureWindow.open(on: running.daemon, answering: Self.started)

        let routes: [HelperRouteRequest] = [
            .runInApp(Self.run), .describeRun(runID: "run-1"), .stopRun(runID: "run-1"),
        ]
        for context in [RequestContext(callerIdentity: Self.script.identity), .unknown] {
            for route in routes {
                let code = await Self.failureCode {
                    try await running.daemon.handle(route, context: context)
                }
                XCTAssertEqual(code, "unsupported_on_this_system", "\(route.kind) \(context)")
            }
        }

        let calls = await window.calls
        XCTAssertEqual(calls, [])
        await window.close()
        await running.runtime.shutdown()
    }

    /// Any program of the owner's can open the socket, and a run lends it the
    /// application's permissions. One that stands outside every session — or
    /// that the kernel would not name — is refused before the window hears.
    func testARunFromOutsideAnySessionIsRefused() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.script, Self.stranger]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let window = try await FixtureWindow.open(on: running.daemon, answering: Self.started)

        let routes: [HelperRouteRequest] = [
            .runInApp(Self.run), .describeRun(runID: "run-1"), .stopRun(runID: "run-1"),
        ]
        for context in [RequestContext(callerIdentity: Self.stranger.identity), .unknown] {
            for route in routes {
                let code = await Self.failureCode {
                    try await running.daemon.handle(route, context: context)
                }
                XCTAssertEqual(code, "not_an_agent_session", "\(route.kind) \(context)")
            }
        }

        let calls = await window.calls
        XCTAssertEqual(calls, [])
        await window.close()
        await running.runtime.shutdown()
    }

    /// With monitoring off no cycle refreshes the sessions, so the ones still
    /// in the registry are the last the helper saw — perhaps hours ago, and
    /// their processes perhaps gone. What the helper no longer watches it does
    /// not vouch for: every run route is refused, as the skill and the README
    /// promise, even for a caller that was inside a session when it was seen.
    func testARunIsRefusedWhileMonitoringIsOff() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.script]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(.updateSettings(Settings(
            sleepMode: .off,
            monitoringEnabled: false
        )), context: .inProcess)
        let window = try await FixtureWindow.open(on: running.daemon, answering: Self.started)

        let caller = RequestContext(callerIdentity: Self.script.identity)
        for route: HelperRouteRequest in [
            .runInApp(Self.run), .describeRun(runID: "run-1"), .stopRun(runID: "run-1"),
        ] {
            let code = await Self.failureCode {
                try await running.daemon.handle(route, context: caller)
            }
            XCTAssertEqual(code, "not_an_agent_session", "\(route.kind)")
        }

        let calls = await window.calls
        XCTAssertEqual(calls, [])
        await window.close()
        await running.runtime.shutdown()
    }

    /// The window names the session on the plaque, keeps the owner's answer for
    /// it and writes it in the journal, so the helper tells it which session
    /// the caller runs in — found from the process, never from the payload.
    func testARunCarriesTheCallersSession() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.script, Self.stranger]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let row = try await Self.makeFirstSessionOwn(running.daemon)
        let window = try await FixtureWindow.open(on: running.daemon, answering: Self.started)

        let answer = try await running.daemon.handle(
            .runInApp(Self.run),
            context: RequestContext(callerIdentity: Self.script.identity)
        )

        let calls = await window.calls
        let call = try XCTUnwrap(calls.first)
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(call.name, "run")
        XCTAssertEqual(call.arguments["argv"], .array([.string("flutter"), .string("test")]))
        XCTAssertEqual(call.arguments["cwd"], .string("/private/project"))
        XCTAssertEqual(call.arguments["reason"], .string("Check the new route"))
        guard case let .object(session)? = call.arguments["session"] else {
            return XCTFail("the call to the window names no session")
        }
        XCTAssertEqual(session["id"], .string(row.id))
        XCTAssertEqual(session["vendor"], .string("codex"))
        XCTAssertEqual(session["cwd"], .string("/private/project"))
        XCTAssertEqual(answer.type, "run_started")
        XCTAssertEqual(answer.payload, Self.started)
        await window.close()
        await running.runtime.shutdown()
    }

    /// The helper keeps the contract of each answer itself rather than trust
    /// the window with it: a key the window adds by mistake — a path of the
    /// owner's, a session of someone else's — never reaches the agent. The
    /// window here answers every call with every key there is, and one more.
    func testAnAgentHearsOnlyTheKeysOfItsAnswer() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.script, Self.stranger]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        try await Self.makeFirstSessionOwn(running.daemon)
        var everything: [String: JSONValue] = ["owner_note": .string("not for agents")]
        for key in [
            "path", "width", "height", "taken_at", "app_started", "app_build",
            "pid", "started_at", "build_at", "version",
            "run_id", "status", "exit_code", "output_path", "ended_at", "message",
        ] {
            everything[key] = .string(key)
        }
        let window = try await FixtureWindow.open(on: running.daemon, answering: everything)
        let caller = RequestContext(callerIdentity: Self.script.identity)

        let heard: [(String, HelperRouteResponse)] = [
            ("capture", try await running.daemon.handle(.captureScreen(.screen, scale: 1), context: caller)),
            ("describe_app", try await running.daemon.handle(.describeApp, context: caller)),
            ("run", try await running.daemon.handle(.runInApp(Self.run), context: caller)),
            ("describe_run", try await running.daemon.handle(.describeRun(runID: "run-1"), context: caller)),
            ("stop_run", try await running.daemon.handle(.stopRun(runID: "run-1"), context: caller)),
        ]

        let expected: [String: Set<String>] = [
            "capture": ["path", "width", "height", "taken_at", "app_started", "app_build"],
            "describe_app": ["pid", "started_at", "build_at", "version"],
            "run": ["run_id", "status"],
            "describe_run": [
                "run_id", "status", "exit_code", "output_path", "started_at", "ended_at", "message",
            ],
            "stop_run": [
                "run_id", "status", "exit_code", "output_path", "started_at", "ended_at", "message",
            ],
        ]
        for (call, answer) in heard {
            XCTAssertEqual(Set(answer.payload.keys), expected[call], call)
            for (key, value) in answer.payload {
                XCTAssertEqual(value, everything[key], "\(call).\(key)")
            }
        }
        await window.close()
        await running.runtime.shutdown()
    }

    /// An agent's script is often younger than the last sampling cycle, so the
    /// caller is looked for in a table read for the request: here the cycle saw
    /// only the agent, and the script that calls appears in the next table.
    func testACallerYoungerThanTheLastCycleIsFoundInAFreshTable() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent], [Self.agent, Self.script]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let row = try await Self.makeFirstSessionOwn(running.daemon)
        let window = try await FixtureWindow.open(on: running.daemon, answering: Self.started)

        let answer = try await running.daemon.handle(
            .runInApp(Self.run),
            context: RequestContext(callerIdentity: Self.script.identity)
        )

        XCTAssertEqual(answer.type, "run_started")
        let calls = await window.calls
        XCTAssertEqual(calls.map(\.name), ["run"])
        guard case let .object(session)? = calls.first?.arguments["session"] else {
            return XCTFail("the call to the window names no session")
        }
        XCTAssertEqual(session["id"], .string(row.id))
        await window.close()
        await running.runtime.shutdown()
    }

    /// The window keeps one session's runs from another's, so a question about
    /// a run goes with the session of whoever asks it.
    func testAQuestionAboutARunCarriesTheCallersSession() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.script, Self.stranger]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let row = try await Self.makeFirstSessionOwn(running.daemon)
        let window = try await FixtureWindow.open(on: running.daemon, answering: Self.started)
        let caller = RequestContext(callerIdentity: Self.script.identity)

        let described = try await running.daemon.handle(.describeRun(runID: "run-1"), context: caller)
        let stopped = try await running.daemon.handle(.stopRun(runID: "run-1"), context: caller)
        let refused = await Self.failureCode {
            try await running.daemon.handle(
                .stopRun(runID: "run-1"),
                context: RequestContext(callerIdentity: Self.stranger.identity)
            )
        }

        let calls = await window.calls
        XCTAssertEqual(calls.map(\.name), ["describe_run", "stop_run"])
        for call in calls {
            XCTAssertEqual(call.arguments["run_id"], .string("run-1"))
            guard case let .object(session)? = call.arguments["session"] else {
                return XCTFail("\(call.name) names no session")
            }
            XCTAssertEqual(session["id"], .string(row.id))
        }
        XCTAssertEqual(described.type, "run_facts")
        XCTAssertEqual(stopped.type, "run_facts")
        XCTAssertEqual(refused, "not_an_agent_session")
        await window.close()
        await running.runtime.shutdown()
    }

    /// The window has no folder of the agent's for a relative path to mean
    /// anything in, so one is refused at the door, before anyone is asked.
    func testARelativeFolderIsMalformed() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.script]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let started = await running.daemon.socket
        let socket = try XCTUnwrap(started)
        let window = try await FixtureWindow.open(on: running.daemon, answering: Self.started)

        let response = await socket.router.handle(
            try RequestEnvelope(requestID: "run-1", type: "run_in_app", payload: [
                "argv": .array([.string("flutter"), .string("test")]),
                "cwd": .string("project"),
                "reason": .string("Check the new route"),
            ]),
            context: RequestContext(callerIdentity: Self.script.identity)
        )

        XCTAssertEqual(response.error?.code, "invalid_request")
        let calls = await window.calls
        XCTAssertEqual(calls, [])
        await window.close()
        await running.runtime.shutdown()
    }

    /// The run policy is the first of the two locks on `run_in_app`, and the
    /// process it gates must not be the one to open it: a caller inside a
    /// session that sends «allow» is refused, and nothing is written.
    func testASessionCannotLetItsOwnRunsThrough() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.script, Self.stranger]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let caller = RequestContext(callerIdentity: Self.script.identity)

        for policy: AgentRunPolicy in [.allow, .deny] {
            let code = await Self.failureCode {
                try await running.daemon.handle(.updateSettings(Settings(
                    sleepMode: .off,
                    monitoringEnabled: true,
                    agentRunPolicy: policy
                )), context: caller)
            }
            XCTAssertEqual(code, "owner_only_setting", "\(policy)")
        }

        let kept = await running.daemon.shared.settings()
        XCTAssertEqual(kept.agentRunPolicy, .ask)
        let written = try Settings.kept(in: fixture.root)
        XCTAssertEqual(written.agentRunPolicy, .ask)
        await running.runtime.shutdown()
    }

    /// The capture policy is the owner's to move, either way, as the run
    /// policy is: a session that sends any other one is refused whole.
    func testASessionCannotChangeTheCapturePolicy() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.script]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()

        for policy in [AgentRunPolicy.allow, .deny] {
            let code = await Self.failureCode {
                try await running.daemon.handle(.updateSettings(Settings(
                    sleepMode: .off,
                    monitoringEnabled: true,
                    agentCapturePolicy: policy
                )), context: RequestContext(callerIdentity: Self.script.identity))
            }
            XCTAssertEqual(code, "owner_only_setting", "\(policy)")
        }

        let kept = await running.daemon.shared.settings()
        XCTAssertEqual(kept.agentCapturePolicy, .ask)
        await running.runtime.shutdown()
    }

    /// The list of the owner's sessions is written by the helper alone, on
    /// his press: settings sent whole by a window keep the list it holds.
    func testTheWindowCannotWriteOwnSessions() async throws {
        let mine = OwnSessionEntry(key: "job:0123abcd", seenAt: Self.now)
        let fixture = try DaemonFixture(settings: Settings(
            sleepMode: .off,
            monitoringEnabled: true,
            ownSessions: [mine]
        ))
        defer { fixture.remove() }
        let running = try await fixture.start()

        _ = try await running.daemon.handle(.updateSettings(Settings(
            sleepMode: .always,
            monitoringEnabled: true,
            ownSessions: [OwnSessionEntry(key: "session:stranger", seenAt: Self.now)]
        )), context: .inProcess)

        let kept = await running.daemon.shared.settings()
        XCTAssertEqual(kept.sleepMode, .always)
        XCTAssertEqual(kept.ownSessions, [mine])
        let written = try Settings.kept(in: fixture.root)
        XCTAssertEqual(written.ownSessions, [mine])
        await running.runtime.shutdown()
    }

    /// Monitoring off closes every run route, so it is a lock too. The
    /// sessions left in the registry are the last ones seen, and with
    /// monitoring off they still count here: the door that monitoring closed
    /// must not open on the word of a session it no longer watches.
    func testASessionCannotTurnMonitoringBackOn() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.script]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(.updateSettings(Settings(
            sleepMode: .off,
            monitoringEnabled: false
        )), context: .inProcess)

        let code = await Self.failureCode {
            try await running.daemon.handle(.updateSettings(Settings(
                sleepMode: .off,
                monitoringEnabled: true
            )), context: RequestContext(callerIdentity: Self.script.identity))
        }

        XCTAssertEqual(code, "owner_only_setting")
        let kept = await running.daemon.shared.settings()
        XCTAssertFalse(kept.monitoringEnabled)
        await running.runtime.shutdown()
    }

    /// A window of an earlier build sends the settings whole and knows nothing
    /// of on what a session defers a task: the owner's choice stays (task 665).
    func testAnOldWindowLeavesOnWhatASessionDefers() async throws {
        let fixture = try DaemonFixture(settings: Settings(sleepMode: .off, monitoringEnabled: true), processes: [[]])
        defer { fixture.remove() }
        let running = try await fixture.start()
        _ = try await running.daemon.handle(
            .changeSetting(SettingChangeRequest(key: HelperSettings.deferTasks, value: .string("order"))),
            context: .inProcess)
        _ = try await running.daemon.handle(
            .updateSettings(Settings(sleepMode: .always, monitoringEnabled: true)), context: .inProcess)
        let kept = await running.daemon.shared.settings()
        XCTAssertEqual(kept.sleepMode, .always)
        XCTAssertEqual(kept.deferPolicy, .order)
        await running.runtime.shutdown()
    }

    /// A session changes a setting with `set_setting`, on the owner's words:
    /// the window's route would lay the change on the owner.
    func testASessionDoesNotChangeSettingsAsTheWindow() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.script]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()

        for request: HelperRouteRequest in [
            .updateSettings(Settings(sleepMode: .always, monitoringEnabled: true)),
            .changeSetting(SettingChangeRequest(key: "sleep.prevent", value: .string("always"))),
            .setSleepChoices(mode: .always, lidHoldEnabled: nil), .setProcessRows(rows: 9),
            .setTelegramToken("100000:token"), .beginBinding,
        ] {
            do {
                _ = try await running.daemon.handle(
                    request, context: RequestContext(callerIdentity: Self.script.identity))
                XCTFail("\(request) was heard")
            } catch { XCTAssertEqual(error as? LiveHelperDaemonError, .ownerOnlySetting) }
        }
        let kept = await running.daemon.shared.settings()
        XCTAssertEqual(kept.sleepMode, .off)
        let changes = try await running.daemon.requireFoundation().settings.journal.changes
        XCTAssertEqual(changes.map(\.by), [.moved])
        await running.runtime.shutdown()
    }

    /// The window's settings page keeps working, and so does a caller the
    /// kernel would not name.
    func testTheWindowMayChangeThePolicy() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.script, Self.window]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()

        _ = try await running.daemon.handle(.updateSettings(Settings(
            sleepMode: .off,
            monitoringEnabled: true,
            agentRunPolicy: .allow
        )), context: RequestContext(callerIdentity: Self.window.identity))
        let allowed = await running.daemon.shared.settings()
        XCTAssertEqual(allowed.agentRunPolicy, .allow)

        _ = try await running.daemon.handle(.updateSettings(Settings(
            sleepMode: .off,
            monitoringEnabled: true,
            agentRunPolicy: .deny
        )), context: .inProcess)
        let denied = await running.daemon.shared.settings()
        XCTAssertEqual(denied.agentRunPolicy, .deny)
        await running.runtime.shutdown()
    }

    /// A change of the policy waits for the helper to name its caller, and a
    /// silence the owner made meanwhile in the panel stays: what is kept from
    /// the helper's own settings is read after the wait, not before it.
    func testASilenceMadeWhileThePolicyWaitsIsKept() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.script, Self.window]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let held = fixture.processProvider.holdNextScan()

        let daemon = running.daemon
        let window = RequestContext(callerIdentity: Self.window.identity)
        let change = Task {
            try await daemon.handle(.updateSettings(Settings(
                sleepMode: .off,
                monitoringEnabled: true,
                agentRunPolicy: .allow
            )), context: window)
        }
        await withCheckedContinuation { scanning in
            DispatchQueue.global().async {
                held.entered.wait()
                scanning.resume()
            }
        }
        _ = try await running.daemon.handle(
            .setSessionTracking(sessionID: "session-9", muted: true),
            context: .inProcess
        )
        held.open.signal()
        _ = try await change.value

        let settings = await running.daemon.shared.settings()
        XCTAssertEqual(settings.agentRunPolicy, .allow)
        XCTAssertEqual(settings.mutedSessions, ["session-9"])
        XCTAssertEqual(settings.mutedSince, ["session-9": fixture.clock.now()])
        await running.runtime.shutdown()
    }

    /// The owner's locks are the window's only, by the owner's choice of
    /// 2026-10-20 («Только окно»): a program in no session, a command the
    /// window ran for an agent, and an agent's script while the helper has
    /// not yet found a session since it started are all refused.
    func testOnlyTheWindowPassesTheOwnersLocks() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.script, Self.stranger, Self.window, Self.windowsRun]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        let loosen = HelperRouteRequest.updateSettings(Settings(
            sleepMode: .off, monitoringEnabled: true, agentRunPolicy: .allow
        ))
        let mark = HelperRouteRequest.setSessionOwn(.job("0123abcd"), own: true)

        // No cycle yet: the registry is empty, and the script is in no session
        // the helper knows of. A peer the kernel would not name is no one's
        // either: every request comes through the socket, and the socket still
        // answers it.
        let callers = [Self.script, Self.stranger, Self.windowsRun].map {
            RequestContext(callerIdentity: $0.identity)
        } + [.unknown]
        for context in callers {
            for request in [loosen, mark] {
                let code = await Self.failureCode {
                    try await running.daemon.handle(request, context: context)
                }
                XCTAssertEqual(code, "owner_only_setting", "\(context) \(request)")
            }
        }

        let kept = await running.daemon.shared.settings()
        XCTAssertEqual(kept.agentRunPolicy, Settings(sleepMode: .off).agentRunPolicy)
        XCTAssertEqual(kept.ownSessions, [])
        _ = try await running.daemon.handle(
            mark, context: RequestContext(callerIdentity: Self.window.identity)
        )
        let marked = await running.daemon.shared.settings()
        XCTAssertEqual(marked.ownSessions.map(\.key), ["job:0123abcd"])
        await running.runtime.shutdown()
    }

    /// The window, by the app's binary.
    private static let window = process(
        pid: 7_171,
        parentPID: 1,
        startedAgo: 600,
        path: DaemonFixture.windowPath,
        basename: "saqlume"
    )

    /// What the window ran for an agent through `run_in_app`: its child, in no
    /// session.
    private static let windowsRun = process(
        pid: 7_272,
        parentPID: 7_171,
        startedAgo: 30,
        path: "/usr/bin/python3",
        basename: "python3"
    )

    private static let picture: [String: JSONValue] = [
        "path": .string("/Users/owner/Library/Application Support/Saqlume/captures/1.png"),
        "width": .number(1_280),
        "height": .number(800),
    ]

    private static let started: [String: JSONValue] = [
        "run_id": .string("run-1"),
        "status": .string("awaiting_owner"),
    ]

    private static let run = AgentRunRequest(
        argv: ["flutter", "test"],
        cwd: "/private/project",
        reason: "Check the new route"
    )

    /// A Codex session, recognised by the fixture's signature provider.
    private static let agent = process(
        pid: 4_242,
        parentPID: 1,
        startedAgo: 3_600,
        path: "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex",
        basename: "codex"
    )

    /// What the agent started a minute ago, and the one that calls.
    private static let script = process(
        pid: 5_151,
        parentPID: 4_242,
        startedAgo: 60,
        path: "/usr/bin/python3",
        basename: "python3"
    )

    /// A program of the owner's in no session at all.
    private static let stranger = process(
        pid: 6_161,
        parentPID: 1,
        startedAgo: 60,
        path: "/usr/bin/python3",
        basename: "python3"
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

    /// The owner's press on the first row, as the run routes need it.
    @discardableResult
    private static func makeFirstSessionOwn(_ daemon: LiveHelperDaemon) async throws -> AgentSession {
        let drawn = await daemon.shared.snapshot()?.agents.first
        let row = try XCTUnwrap(drawn)
        _ = try await daemon.handle(.setSessionOwn(.session(row.id), own: true), context: .inProcess)
        return row
    }

    private static func failureCode(
        _ body: () async throws -> HelperRouteResponse
    ) async -> String? {
        do {
            _ = try await body()
            return nil
        } catch {
            return (error as? any HelperRouteFailure)?.routeFailureCode ?? "\(error)"
        }
    }
}

/// The owner's press that makes a session Saqlume's, or foreign again, and
/// the window's mark on a session it launched.
extension AgentDeskRouteTests {
    func testTheOwnerMakesASessionOwn() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.script]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let first = await running.daemon.shared.snapshot()?.agents.first
        let id = try XCTUnwrap(first?.id)
        XCTAssertEqual(first?.own, false)

        let answer = try await running.daemon.handle(
            try HelperRouteRequest.decode(kind: .setSessionOwn, payload: [
                "session_id": .string(id), "own": .bool(true),
            ]),
            context: .inProcess
        )

        XCTAssertEqual(answer.type, "session_own_set")
        let kept = await running.daemon.shared.settings()
        XCTAssertEqual(kept.ownSessions.map(\.key), ["session:\(id)"])
        let republished = await running.daemon.shared.snapshot()?.agents.first
        XCTAssertEqual(republished?.own, true, "not republished")
        await running.daemon.runSamplingCycle()
        let next = await running.daemon.shared.snapshot()?.agents.first
        XCTAssertEqual(next?.own, true, "lost on the next cycle")
        let written = try Settings.kept(in: fixture.root)
        XCTAssertEqual(written.ownSessions.map(\.key), ["session:\(id)"])
        await running.runtime.shutdown()
    }

    func testTheOwnerMakesASessionForeign() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.script]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let first = await running.daemon.shared.snapshot()?.agents.first
        let id = try XCTUnwrap(first?.id)
        _ = try await running.daemon.handle(.setSessionOwn(.session(id), own: true), context: .inProcess)

        _ = try await running.daemon.handle(.setSessionOwn(.session(id), own: false), context: .inProcess)

        let kept = await running.daemon.shared.settings()
        XCTAssertEqual(kept.ownSessions, [])
        let row = await running.daemon.shared.snapshot()?.agents.first
        XCTAssertEqual(row?.own, false)
        await running.runtime.shutdown()
    }

    /// The window marks the job `claude --bg` said as soon as it is read,
    /// before the helper has a row of it.
    func testAWindowMarksALaunchedJob() async throws {
        let fixture = try DaemonFixture(settings: Settings(sleepMode: .off, monitoringEnabled: true))
        defer { fixture.remove() }
        let running = try await fixture.start()

        _ = try await running.daemon.handle(
            try HelperRouteRequest.decode(kind: .setSessionOwn, payload: [
                "job_id": .string("0123abcd"), "own": .bool(true),
            ]),
            context: .inProcess
        )
        _ = try await running.daemon.handle(.setSessionOwn(.job("0123abcd"), own: true), context: .inProcess)

        let kept = await running.daemon.shared.settings()
        XCTAssertEqual(kept.ownSessions.map(\.key), ["job:0123abcd"])
        await running.runtime.shutdown()
    }

    /// A mark on a full list lets the one seen longest ago go.
    func testAMarkOnAFullListLetsTheOldestGo() async throws {
        let limit = OwnSessionUpkeep.limit
        let full = (0..<limit).map { index in
            OwnSessionEntry(
                key: String(format: "job:%08x", index),
                seenAt: Date(timeIntervalSince1970: 1_000_000 + Double(index))
            )
        }
        let fixture = try DaemonFixture(settings: Settings(
            sleepMode: .off, monitoringEnabled: true, ownSessions: full
        ))
        defer { fixture.remove() }
        let running = try await fixture.start()

        _ = try await running.daemon.handle(.setSessionOwn(.job("ffffffff"), own: true), context: .inProcess)

        let kept = await running.daemon.shared.settings().ownSessions.map(\.key)
        XCTAssertEqual(kept.count, limit)
        XCTAssertFalse(kept.contains("job:00000000"), "the oldest stayed")
        XCTAssertEqual(kept.last, "job:ffffffff")
        await running.runtime.shutdown()
    }

    func testABadSetSessionOwnIsRefused() {
        for payload: [String: JSONValue] in [
            ["job_id": .string("xyz"), "own": .bool(true)],
            ["job_id": .string("0123ABCD"), "own": .bool(true)],
            ["session_id": .string("a"), "job_id": .string("0123abcd"), "own": .bool(true)],
            ["own": .bool(true)],
            ["session_id": .string("a")],
            ["session_id": .string("a"), "own": .bool(true), "extra": .bool(true)],
        ] {
            XCTAssertThrowsError(
                try HelperRouteRequest.decode(kind: .setSessionOwn, payload: payload),
                "\(payload)"
            )
        }
    }

    /// An agent cannot make itself, or anyone, Saqlume's: the list is the
    /// owner's, as the policies are.
    func testASessionCannotMarkAnySession() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.script]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let first = await running.daemon.shared.snapshot()?.agents.first
        let id = try XCTUnwrap(first?.id)
        let caller = RequestContext(callerIdentity: Self.script.identity)

        for request: HelperRouteRequest in [
            .setSessionOwn(.session(id), own: true), .setSessionOwn(.job("0123abcd"), own: true),
        ] {
            let code = await Self.failureCode {
                try await running.daemon.handle(request, context: caller)
            }
            XCTAssertEqual(code, "owner_only_setting")
        }

        let kept = await running.daemon.shared.settings()
        XCTAssertEqual(kept.ownSessions, [])
        await running.runtime.shutdown()
    }
}

/// Saqlume lends what it lends an agent to its own sessions only. A session
/// the owner has not made Saqlume's is refused before the window hears of it;
/// a program in no session at all may still ask which build runs, and since
/// 2026-10-20 no more: a picture is of the whole screen now.
extension AgentDeskRouteTests {
    func testAForeignSessionCannotCapture() async throws {
        try await Self.refuseAForeignSession([.captureScreen(.screen, scale: 1)])
    }

    func testAForeignSessionCannotDescribeTheApp() async throws {
        try await Self.refuseAForeignSession([.describeApp])
    }

    func testAForeignSessionCannotRun() async throws {
        try await Self.refuseAForeignSession([.runInApp(Self.run)])
    }

    /// What a session may not do by a command of its own it may not do by the
    /// window: the refusal says the way, and the window hears nothing (task
    /// 579).
    func testACommandThatWritesTheSettingsFileIsNotRun() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.script]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        _ = try await Self.makeFirstSessionOwn(running.daemon)
        let window = try await FixtureWindow.open(on: running.daemon, answering: Self.started)
        let file = await running.daemon.places.data.appendingPathComponent(SettingsFile.name).path
        let context = RequestContext(callerIdentity: Self.script.identity)

        for argv in [["rm", file], ["sh", "-c", "echo a > '\(file)'"]] {
            let code = await Self.failureCode {
                try await running.daemon.handle(
                    .runInApp(AgentRunRequest(argv: argv, cwd: "/private/project", reason: "x")), context: context)
            }
            XCTAssertEqual(code, "settings_file_guarded", argv[0])
        }
        let calls = await window.calls
        XCTAssertEqual(calls, [])
        _ = try await running.daemon.handle(
            .runInApp(AgentRunRequest(argv: ["cat", file], cwd: "/private/project", reason: "x")), context: context)
        let after = await window.calls
        XCTAssertEqual(after.count, 1)
        await window.close()
        await running.runtime.shutdown()
    }

    func testAForeignSessionCannotDescribeOrStopARun() async throws {
        try await Self.refuseAForeignSession([.describeRun(runID: "run-1"), .stopRun(runID: "run-1")])
    }

    func testAnOwnSessionCaptures() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.script]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let row = try await Self.makeFirstSessionOwn(running.daemon)
        let window = try await FixtureWindow.open(on: running.daemon, answering: Self.picture)

        let answer = try await running.daemon.handle(
            .captureScreen(.screen, scale: 1),
            context: RequestContext(callerIdentity: Self.script.identity)
        )

        XCTAssertEqual(answer.type, "captured")
        let calls = await window.calls
        guard case let .object(caller)? = calls.first?.arguments["caller"],
              case let .object(session)? = caller["session"] else {
            return XCTFail("the capture names no caller: \(calls)")
        }
        XCTAssertEqual(caller["standing"], .string("own"))
        XCTAssertEqual(session["id"], .string(row.id))
        XCTAssertEqual(session["vendor"], .string("codex"))
        await window.close()
        await running.runtime.shutdown()
    }

    func testAnOutsiderDescribesButCannotCapture() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.script, Self.stranger]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let window = try await FixtureWindow.open(on: running.daemon, answering: Self.picture)
        let outsider = RequestContext(callerIdentity: Self.stranger.identity)

        let captured = await Self.failureCode {
            try await running.daemon.handle(.captureScreen(.screen, scale: 1), context: outsider)
        }
        let described = try await running.daemon.handle(.describeApp, context: outsider)

        XCTAssertEqual(captured, "not_an_agent_session")
        XCTAssertEqual(described.type, "app_facts")
        let calls = await window.calls
        XCTAssertEqual(calls.map(\.name), ["describe_app"])
        await window.close()
        await running.runtime.shutdown()
    }

    func testAnOutsiderStillCannotRun() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.script, Self.stranger]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        try await Self.makeFirstSessionOwn(running.daemon)
        let window = try await FixtureWindow.open(on: running.daemon, answering: Self.started)

        let code = await Self.failureCode {
            try await running.daemon.handle(
                .runInApp(Self.run),
                context: RequestContext(callerIdentity: Self.stranger.identity)
            )
        }

        XCTAssertEqual(code, "not_an_agent_session")
        let calls = await window.calls
        XCTAssertEqual(calls, [])
        await window.close()
        await running.runtime.shutdown()
    }

    /// «Never» is read before the window is asked, for an own session too.
    func testDenyRefusesACaptureWithoutTheWindow() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true, agentCapturePolicy: .deny),
            processes: [[Self.agent, Self.script]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        try await Self.makeFirstSessionOwn(running.daemon)
        let window = try await FixtureWindow.open(on: running.daemon, answering: Self.picture)

        let code = await Self.failureCode {
            try await running.daemon.handle(
                .captureScreen(.screen, scale: 1),
                context: RequestContext(callerIdentity: Self.script.identity)
            )
        }

        XCTAssertEqual(code, "capture_disabled")
        let calls = await window.calls
        XCTAssertEqual(calls, [])
        await window.close()
        await running.runtime.shutdown()
    }

    /// Under «ask» the window waits up to two minutes for the owner, so the
    /// helper waits a little longer than that; under «allow» nobody is asked.
    /// On Linux the owner picks the picture in KDE's dialog under «allow»
    /// too, so the helper waits for him as long as under «ask» (task 112).
    func testAskWaitsForTheOwnerLongerThanAllow() async throws {
        for (policy, chooses, seconds) in [
            (AgentRunPolicy.ask, false, 125.0), (.allow, false, 5.0), (.allow, true, 125.0),
        ] {
            let fixture = try DaemonFixture(
                settings: Settings(sleepMode: .off, monitoringEnabled: true, agentCapturePolicy: policy),
                processes: [[Self.agent, Self.script]]
            )
            fixture.ownerChoosesCaptures = chooses
            defer { fixture.remove() }
            let running = try await fixture.start()
            await running.daemon.runSamplingCycle()
            try await Self.makeFirstSessionOwn(running.daemon)
            let window = try await FixtureWindow.open(on: running.daemon, answering: Self.picture)
            let before = Date().timeIntervalSince1970 * 1000

            _ = try await running.daemon.handle(
                .captureScreen(.screen, scale: 1),
                context: RequestContext(callerIdentity: Self.script.identity)
            )

            let after = Date().timeIntervalSince1970 * 1000
            let calls = await window.calls
            let expiries = await window.expiries
            let expiresAt = try XCTUnwrap(expiries.first, "\(policy)")
            XCTAssertEqual(calls.first?.arguments["ask"], .bool(policy == .ask), "\(policy)")
            XCTAssertGreaterThanOrEqual(expiresAt, before + seconds * 1000 - 1, "\(policy)")
            XCTAssertLessThanOrEqual(expiresAt, after + seconds * 1000 + 1, "\(policy)")
            await window.close()
            await running.runtime.shutdown()
        }
    }

    /// The question the skill and the MCP server start with: may I, and as
    /// which session.
    func testDescribeCallerSaysOwnForeignOutside() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.script, Self.stranger]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let script = RequestContext(callerIdentity: Self.script.identity)

        let outside = try await running.daemon.handle(
            try HelperRouteRequest.decode(kind: .describeCaller, payload: [:]),
            context: RequestContext(callerIdentity: Self.stranger.identity)
        )
        let foreign = try await running.daemon.handle(.describeCaller, context: script)
        let row = try await Self.makeFirstSessionOwn(running.daemon)
        let own = try await running.daemon.handle(.describeCaller, context: script)

        XCTAssertEqual(outside.type, "caller")
        XCTAssertEqual(Self.standing(outside), ["standing": .string("outside")])
        XCTAssertEqual(foreign.payload["standing"], .string("foreign"))
        XCTAssertEqual(own.payload["standing"], .string("own"))
        for answer in [foreign, own] {
            guard case let .object(session)? = answer.payload["session"] else {
                return XCTFail("no session in \(answer.payload)")
            }
            XCTAssertEqual(session["id"], .string(row.id))
            XCTAssertEqual(session["cwd"], .string("/private/project"))
        }
        XCTAssertThrowsError(try HelperRouteRequest.decode(kind: .describeCaller, payload: ["x": .bool(true)]))
        await running.runtime.shutdown()
    }

    /// Before its first cycle the helper knows no session, and on 2026-10-20 a
    /// foreign one asked `describe_app` in those seconds and was answered as a
    /// program in none. Until a cycle has filled the registry nobody is said
    /// to stand anywhere: the routes that depend on it say the helper is still
    /// starting, and `describe_caller` says settling, so the MCP server asks
    /// again instead of keeping an own session without its tools.
    func testNoStandingIsGivenBeforeTheFirstCycle() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: false),
            processes: [[Self.agent, Self.script]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        _ = try await running.daemon.handle(.updateSettings(Settings(
            sleepMode: .off,
            monitoringEnabled: true
        )), context: .inProcess)
        let window = try await FixtureWindow.open(on: running.daemon, answering: Self.started)
        let script = RequestContext(callerIdentity: Self.script.identity)

        let early = try await running.daemon.handle(.describeCaller, context: script)
        var refusals: [String?] = []
        for route: HelperRouteRequest in [.describeApp, .runInApp(Self.run), .captureScreen(.screen, scale: 1)] {
            refusals.append(await Self.failureCode {
                try await running.daemon.handle(route, context: script)
            })
        }
        let calls = await window.calls
        await running.daemon.runSamplingCycle()
        let known = try await running.daemon.handle(.describeCaller, context: script)
        let described = await Self.failureCode {
            try await running.daemon.handle(.describeApp, context: script)
        }

        XCTAssertEqual(Self.standing(early), ["standing": .string("outside"), "settling": .bool(true)])
        XCTAssertEqual(refusals, Array(repeating: "runtime_stage_unavailable", count: 3))
        XCTAssertEqual(calls, [], "the window hears nothing before the first cycle")
        XCTAssertEqual(known.payload["standing"], .string("foreign"))
        XCTAssertNil(known.payload["settling"])
        XCTAssertEqual(described, "foreign_session")
        await window.close()
        await running.runtime.shutdown()
    }

    /// Codex 0.163 starts a thread's MCP servers under its shared server, and
    /// names the thread only in each tool call: such a caller is told it
    /// speaks for threads, and a call naming the thread of an own window is
    /// that window's.
    func testAServerUnderCodexsSharedServerSpeaksForTheThreadItNames() async throws {
        let server = Self.process(
            pid: 4_300, parentPID: 4_242, startedAgo: 3_000, path: "/usr/bin/node", basename: "node"
        )
        let mcp = Self.process(
            pid: 4_400, parentPID: 4_300, startedAgo: 60, path: "/usr/bin/saqlume-mcp", basename: "saqlume-mcp"
        )
        let thread = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, server, mcp]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let registry = await running.daemon.sessionRegistry
        registry.replace(with: registry.sessionsAndShape().sessions, shape: ProcessTreeShape(
            detached: [server.identity],
            threadServers: [server.identity],
            rootByThread: [thread: Self.agent.identity]
        ))
        let unnamed = RequestContext(callerIdentity: mcp.identity)
        let named = unnamed.naming(thread: thread)
        let stranger = unnamed.naming(thread: "9d7c1f3e-0000-4000-8000-000000000000")

        let asked = try await running.daemon.handle(.describeCaller, context: unnamed)
        let foreignCode = await Self.failureCode {
            try await running.daemon.handle(.describeApp, context: named)
        }
        let row = try await Self.makeFirstSessionOwn(running.daemon)
        let own = try await running.daemon.handle(.describeCaller, context: named)
        let strangerCode = await Self.failureCode {
            try await running.daemon.handle(.describeApp, context: stranger)
        }

        XCTAssertEqual(Self.standing(asked), ["standing": .string("outside"), "for_threads": .bool(true)])
        XCTAssertEqual(foreignCode, "foreign_session")
        XCTAssertEqual(own.payload["standing"], .string("own"))
        guard case let .object(session)? = own.payload["session"] else {
            return XCTFail("no session in \(own.payload)")
        }
        XCTAssertEqual(session["id"], .string(row.id))
        XCTAssertEqual(strangerCode, "foreign_session", "a thread no window shows is nobody's own")
        // The help by the thread that asks, and through the tool Codex has.
        let ofOwn = try await running.daemon.handle(.describeHelp(HelpQuestion()), context: named)
        let ofStranger = try await running.daemon.handle(.describeHelp(HelpQuestion()), context: stranger)
        XCTAssertTrue(String(describing: ofOwn.payload["text"]).contains("describe_help {topic: <key>}"))
        XCTAssertTrue(String(describing: ofStranger.payload["text"]).contains("Answer of yourself alone"))
        await running.runtime.shutdown()
    }

    /// The help on Saqlume (task 624), asked with no topic: an own session is
    /// told to speak of both and what to say of Saqlume, one that is not the
    /// owner's to speak of itself alone. Any session reads the topics.
    func testTheHelpSaysWhatToTellByWhoseSessionAsks() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true), processes: [[Self.agent, Self.script]],
            preferredLanguages: ["ru-RU"])
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let script = RequestContext(callerIdentity: Self.script.identity)
        func read(_ topic: String?, _ context: RequestContext = script) async throws -> String {
            let answer = try await running.daemon.handle(.describeHelp(HelpQuestion(topic: topic)), context: context)
            guard case let .string(text)? = answer.payload["text"] else { return "" }
            return text
        }

        let foreign = try await read(nil)
        let foreignOverview = try await read("overview")
        XCTAssertTrue(foreign.contains("Answer of yourself alone"))
        XCTAssertFalse(foreign.contains("**Следит за агентами.**"))
        XCTAssertTrue(foreignOverview.contains("**Следит за агентами.**"))
        XCTAssertTrue(foreignOverview.contains("- explorer: Explorer"))

        try await Self.makeFirstSessionOwn(running.daemon)
        for topic in [nil, "start"] {
            let own = try await read(topic)
            XCTAssertTrue(own.hasPrefix(HelpAnswer.ownStart))
            XCTAssertTrue(own.hasSuffix(foreignOverview))
        }
        let topic = try await read("keeps-the-mac-awake", .unknown)
        XCTAssertTrue(topic.hasPrefix("# Не даёт Mac заснуть"), String(topic.prefix(80)))
        let code = await Self.failureCode {
            try await running.daemon.handle(.describeHelp(HelpQuestion(topic: "none")), context: script)
        }
        XCTAssertEqual(code, "help_no_topic")
        await running.runtime.shutdown()
    }

    func testAHelperBuiltWithNoHelpSaysSo() async throws {
        let fixture = try DaemonFixture(settings: Settings(sleepMode: .off, monitoringEnabled: false))
        fixture.helpFolder = nil
        defer { fixture.remove() }
        let running = try await fixture.start()
        let code = await Self.failureCode {
            try await running.daemon.handle(.describeHelp(HelpQuestion(topic: "overview")))
        }
        XCTAssertEqual(code, "help_missing")
        await running.runtime.shutdown()
    }

    /// A background job of Claude Code that the window launched starts its
    /// MCP server before the window has read its job and marked it: on
    /// 2026-10-20 the job was made at 03:51:58.3Z, the server asked at
    /// 58.8 and the mark landed at 59.1. A foreign job made under a minute
    /// ago is said to be settling, so that the server asks again; an older
    /// one, or a foreign session with no job, is just foreign.
    func testDescribeCallerSaysAYoungForeignJobIsSettling() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.script]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let script = RequestContext(callerIdentity: Self.script.identity)
        let unmarked = try await running.daemon.handle(.describeCaller, context: script)
        await running.daemon.republishAgents { row in
            AgentSession(
                id: row.id, vendor: row.vendor, state: row.state, cwdBasename: row.cwdBasename,
                startedAt: row.startedAt, pid: row.pid, cwd: row.cwd, jobId: "0123abcd", own: false
            )
        }

        fixture.claudeJobs.set([Self.job(madeAgo: 5)])
        let young = try await running.daemon.handle(.describeCaller, context: script)
        fixture.claudeJobs.set([Self.job(madeAgo: 61)])
        let old = try await running.daemon.handle(.describeCaller, context: script)
        let row = try await Self.makeFirstSessionOwn(running.daemon)
        fixture.claudeJobs.set([Self.job(madeAgo: 5)])
        let own = try await running.daemon.handle(.describeCaller, context: script)

        XCTAssertEqual(unmarked.payload["standing"], .string("foreign"))
        XCTAssertNil(unmarked.payload["settling"], "no job, nothing to wait for")
        XCTAssertEqual(young.payload["standing"], .string("foreign"))
        XCTAssertEqual(young.payload["settling"], .bool(true))
        XCTAssertNil(old.payload["settling"])
        XCTAssertEqual(own.payload["standing"], .string("own"), "\(row.id)")
        XCTAssertNil(own.payload["settling"])
        await running.runtime.shutdown()
    }

    /// The row the helper published last is the cycle's before the launch: a
    /// spare that claimed the job is still a row with no job then. On
    /// 2026-10-20 the session file of `saqlume-ai-4` named job `6c05ef8a` at
    /// 04:14:40.976Z, the MCP server asked at 41.0 and the window's mark
    /// landed at 41.2 — and the answer was foreign, not settling, until the
    /// poll half a minute later. The job is read from the session file when
    /// asked, and the mark counts at once.
    func testDescribeCallerReadsTheJobFromTheSessionFileWhenAsked() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.script]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let script = RequestContext(callerIdentity: Self.script.identity)
        fixture.sessionFiles.set(
            AgentSessionMetadata(name: nil, reportedState: nil, sessionIDs: [], jobID: "0123abcd"),
            pid: Self.agent.identity.pid
        )
        fixture.claudeJobs.set([Self.job(madeAgo: 1)])

        let claimed = try await running.daemon.handle(.describeCaller, context: script)
        _ = try await running.daemon.handle(.setSessionOwn(.job("0123abcd"), own: true), context: .inProcess)
        let marked = try await running.daemon.handle(.describeCaller, context: script)
        let row = await running.daemon.shared.snapshot()?.agents.first

        XCTAssertNil(row?.jobId, "the row is still the cycle's before the launch")
        XCTAssertEqual(claimed.payload["standing"], .string("foreign"))
        XCTAssertEqual(claimed.payload["settling"], .bool(true))
        XCTAssertEqual(marked.payload["standing"], .string("own"))
        XCTAssertNil(marked.payload["settling"])
        await running.runtime.shutdown()
    }

    /// Claude Code hands a job to a spare it started beforehand, and a spare
    /// is no session until the cycle after it took the job. On 2026-11-17 the
    /// window launched job `10280865`: the spare took it at 18:03:23.436Z, its
    /// MCP server asked at 23.45, was told outside, listed nothing, and the
    /// first turn went without `set_summary` until the poll half a minute
    /// later. A caller younger than a minute that stands outside is said to be
    /// settling, so that the server asks again each second; an older one, or
    /// any caller while monitoring is off, is just outside.
    func testDescribeCallerSaysAYoungCallerOutsideIsSettling() async throws {
        let young = Self.process(
            pid: 6_262, parentPID: 1, startedAgo: 1, path: "/usr/bin/saqlume-mcp", basename: "saqlume-mcp"
        )
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.script, Self.stranger, young]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()

        let fresh = try await running.daemon.handle(
            .describeCaller, context: RequestContext(callerIdentity: young.identity)
        )
        let old = try await running.daemon.handle(
            .describeCaller, context: RequestContext(callerIdentity: Self.stranger.identity)
        )
        _ = try await running.daemon.handle(.updateSettings(Settings(
            sleepMode: .off,
            monitoringEnabled: false
        )), context: .inProcess)
        let unwatched = try await running.daemon.handle(
            .describeCaller, context: RequestContext(callerIdentity: young.identity)
        )

        XCTAssertEqual(Self.standing(fresh), ["standing": .string("outside"), "settling": .bool(true)])
        XCTAssertEqual(Self.standing(old), ["standing": .string("outside")])
        XCTAssertEqual(Self.standing(unwatched), ["standing": .string("outside")])
        await running.runtime.shutdown()
    }

    /// An agent started from a session's shell after the last cycle: a
    /// session the next cycle places, listed what a foreign one is meanwhile
    /// and asked again. Said to stand outside, it was listed nothing on
    /// 2026-11-21, and the probe's agent read the tracker's files.
    func testDescribeCallerSaysAnAgentTheCycleDidNotSeeIsSettling() async throws {
        let shell = Self.process(
            pid: 6_363, parentPID: Self.script.identity.pid, startedAgo: 2, path: "/bin/zsh", basename: "zsh"
        )
        let inner = Self.process(
            pid: 6_364, parentPID: 6_363, startedAgo: 2,
            path: "/private/home/.local/share/claude/versions/2.1.300", basename: "claude"
        )
        let mcp = Self.process(
            pid: 6_365, parentPID: 6_364, startedAgo: 1, path: "/usr/bin/saqlume-mcp", basename: "saqlume-mcp"
        )
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.script]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        fixture.processProvider.list([Self.agent, Self.script, shell, inner, mcp])

        let caller = try await running.daemon.handle(
            .describeCaller, context: RequestContext(callerIdentity: mcp.identity)
        )

        XCTAssertEqual(Self.standing(caller), ["standing": .string("foreign"), "settling": .bool(true)])
        await running.runtime.shutdown()
    }

    /// A cycle knows a new session from its start and says whose it is only
    /// with the rows it publishes, half a second later. On 2026-12-30 a
    /// `claude -p` an own session started asked in between, was told foreign
    /// and not settling, and kept a foreign session's instructions for good:
    /// asked what it can do, it said nothing of saqlume (task 624).
    func testDescribeCallerSaysASessionWithNoRowYetIsSettling() async throws {
        let shell = Self.process(
            pid: 6_363, parentPID: Self.agent.identity.pid, startedAgo: 2, path: "/bin/zsh", basename: "zsh"
        )
        let inner = Self.process(
            pid: 6_364, parentPID: 6_363, startedAgo: 2,
            path: "/private/home/.local/share/claude/versions/2.1.300", basename: "claude"
        )
        let mcp = Self.process(
            pid: 6_365, parentPID: 6_364, startedAgo: 1, path: "/usr/bin/saqlume-mcp", basename: "saqlume-mcp"
        )
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.script]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        _ = try await Self.makeFirstSessionOwn(running.daemon)
        let beforeRows = await running.daemon.shared.snapshot()
        let before = try XCTUnwrap(beforeRows)
        fixture.processProvider.list([Self.agent, Self.script, shell, inner, mcp])
        await running.daemon.runSamplingCycle()
        let afterRows = await running.daemon.shared.snapshot()
        let after = try XCTUnwrap(afterRows)

        await running.daemon.publish(before)
        let early = try await running.daemon.handle(
            .describeCaller, context: RequestContext(callerIdentity: mcp.identity)
        )
        await running.daemon.publish(after)
        let placed = try await running.daemon.handle(
            .describeCaller, context: RequestContext(callerIdentity: mcp.identity)
        )

        XCTAssertEqual(early.payload["standing"], .string("foreign"))
        XCTAssertEqual(early.payload["settling"], .bool(true))
        XCTAssertEqual(placed.payload["standing"], .string("own"))
        XCTAssertNil(placed.payload["settling"])
        await running.runtime.shutdown()
    }

    private static func job(madeAgo seconds: TimeInterval) -> ClaudeJob {
        ClaudeJob(
            id: "0123abcd", name: nil, cwd: "/private/project", state: "working",
            updatedAt: now, sessionID: nil, createdAt: now.addingTimeInterval(-seconds)
        )
    }

    private static func refuseAForeignSession(
        _ routes: [HelperRouteRequest],
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.agent, Self.script]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let window = try await FixtureWindow.open(on: running.daemon, answering: Self.started)

        for route in routes {
            let code = await Self.failureCode {
                try await running.daemon.handle(
                    route,
                    context: RequestContext(callerIdentity: Self.script.identity)
                )
            }
            XCTAssertEqual(code, "foreign_session", "\(route.kind)", file: file, line: line)
        }

        let calls = await window.calls
        XCTAssertEqual(calls, [], file: file, line: line)
        await window.close()
        await running.runtime.shutdown()
    }
}

extension AgentDeskRouteTests {
    /// What `describe_caller` says of the caller's standing: its answer
    /// without the tracker's fields, which every answer names (task 322).
    static func standing(_ response: HelperRouteResponse) -> [String: JSONValue] {
        XCTAssertEqual(response.payload["tracker_fields"], LiveHelperDaemon.trackerFields)
        var payload = response.payload
        payload["tracker_fields"] = nil
        return payload
    }
}
