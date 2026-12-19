import Foundation
import XCTest
@testable import SaqlumeCore

/// The helper asking the window for something only the window can do, and
/// waiting for its answer.
///
/// An agent's capture, its question about the app and its runs all go this way,
/// so what is measured here is what the agent is told when the window is not
/// there, says nothing, answers late, or answers twice.
final class AppCallBrokerTests: XCTestCase {
    /// On Linux the window starts no command as itself (task 111): the run
    /// routes say so in their own words, not that the caller is in no session.
    func testRunsAreRefusedAsUnsupportedOnLinuxOnly() {
        XCTAssertThrowsError(try LiveHelperDaemon.refuseRunsWhereTheWindowStartsNone(onLinux: true)) { error in
            let failure = error as? AppCallFailure
            XCTAssertEqual(failure?.routeFailureCode, "unsupported_on_this_system")
            XCTAssertEqual(failure?.routeFailureMessage, "This is not supported on this system.")
        }
        XCTAssertNoThrow(try LiveHelperDaemon.refuseRunsWhereTheWindowStartsNone(onLinux: false))
        #if os(Linux)
        XCTAssertTrue(LiveHelperDaemon.isLinux)
        #else
        XCTAssertFalse(LiveHelperDaemon.isLinux)
        #endif
    }

    /// No window subscribed means nobody will ever answer, so the agent is told
    /// at once rather than after the whole wait.
    func testACallWithNoWindowSaysSo() async throws {
        let broker = AppCallBroker(publish: { _ in 0 })
        let started = ContinuousClock.now

        let failure = await Self.failure { try await broker.call("capture", arguments: [:]) }

        XCTAssertEqual(failure?.routeFailureCode, "no_window")
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(1))
    }

    /// The route that asked is cancelled — the helper is stopping and its
    /// connection with it — so the call ends at once rather than at the end
    /// of its wait, which for a capture is two minutes.
    func testACancelledCallEndsAtOnce() async throws {
        let window = WindowDouble()
        let broker = AppCallBroker(
            publish: { await window.receive($0) },
            timeout: .seconds(30)
        )
        let started = ContinuousClock.now
        let asking = Task { try await broker.call("capture", arguments: [:]) }
        _ = await window.nextCall()

        asking.cancel()
        let outcome = await asking.result

        XCTAssertThrowsError(try outcome.get()) { error in
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(1))
    }

    func testASilentWindowTimesOut() async throws {
        let window = WindowDouble()
        let broker = AppCallBroker(
            publish: { await window.receive($0) },
            timeout: .milliseconds(50)
        )

        let failure = await Self.failure { try await broker.call("describe_app", arguments: [:]) }

        XCTAssertEqual(failure?.routeFailureCode, "app_timeout")
    }

    /// The window is told when the call expires, and the helper keeps the
    /// same moment: a publication that takes its time comes out of the wait,
    /// not on top of it.
    func testASlowPublicationComesOutOfTheWait() async throws {
        let broker = AppCallBroker(
            publish: { _ in
                try? await Task.sleep(for: .milliseconds(800))
                return 1
            },
            timeout: .milliseconds(600)
        )
        let started = ContinuousClock.now

        let failure = await Self.failure { try await broker.call("describe_app", arguments: [:]) }

        XCTAssertEqual(failure?.routeFailureCode, "app_timeout")
        // The publication alone is 800 ms; the old wait came on top: 1400 ms.
        // The bound sits halfway, 300 ms from each: a busy runner took 561 ms
        // over a 400 ms publication when the bound stood 150 ms above it
        // (2026-11-26).
        XCTAssertLessThan(ContinuousClock.now - started, .milliseconds(1100))
    }

    func testAnAnswerReachesTheCaller() async throws {
        let window = WindowDouble()
        let broker = AppCallBroker(publish: { await window.receive($0) })

        async let answer = broker.call("capture", arguments: ["scale": .number(2)])
        let event = await window.nextCall()
        XCTAssertEqual(event.type, "app_call")
        XCTAssertEqual(event.payload["name"], .string("capture"))
        XCTAssertEqual(event.payload["arguments"], .object(["scale": .number(2)]))
        await broker.complete(
            callID: try Self.callID(of: event),
            result: ["path": .string("/captures/1.png")],
            error: nil
        )

        let result = try await answer
        XCTAssertEqual(result, ["path": .string("/captures/1.png")])
    }

    /// The event says until when it is worth answering. A window that stops
    /// reading keeps a queue of calls whose agents were told «timed out» long
    /// ago, and without the moment on the call it would act on every one of
    /// them the instant it caught up.
    func testTheEventNamesTheMomentTheWaitEnds() async throws {
        let window = WindowDouble()
        let broker = AppCallBroker(
            publish: { await window.receive($0) },
            timeout: .seconds(3)
        )
        let before = Date().timeIntervalSince1970 * 1000

        let call = Task { try await broker.call("describe_app", arguments: [:]) }
        let event = await window.nextCall()
        let after = Date().timeIntervalSince1970 * 1000
        await broker.complete(callID: try Self.callID(of: event), result: [:], error: nil)
        _ = try await call.value

        guard case let .number(expiresAt)? = event.payload["expires_at"] else {
            return XCTFail("the call names no expiry: \(event)")
        }
        XCTAssertEqual(expiresAt, expiresAt.rounded(), "milliseconds are whole")
        XCTAssertGreaterThanOrEqual(expiresAt, before + 3000 - 1)
        XCTAssertLessThanOrEqual(expiresAt, after + 3000 + 1)
    }

    /// A capture under «ask» waits for the owner, far longer than any other
    /// call: the wait is the call's own, and so is its moment on the event.
    func testACallTimesOutOnItsOwnTimeout() async throws {
        let window = WindowDouble()
        let broker = AppCallBroker(
            publish: { await window.receive($0) },
            timeout: .seconds(60)
        )
        let started = ContinuousClock.now

        let failure = await Self.failure {
            try await broker.call("capture", arguments: [:], timeout: .milliseconds(50))
        }

        XCTAssertEqual(failure?.routeFailureCode, "app_timeout")
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(5))
    }

    func testExpiresAtFollowsTheCallsTimeout() async throws {
        let window = WindowDouble()
        let broker = AppCallBroker(
            publish: { await window.receive($0) },
            timeout: .seconds(3)
        )
        let before = Date().timeIntervalSince1970 * 1000

        let call = Task { try await broker.call("capture", arguments: [:], timeout: .seconds(125)) }
        let event = await window.nextCall()
        let after = Date().timeIntervalSince1970 * 1000
        await broker.complete(callID: try Self.callID(of: event), result: [:], error: nil)
        _ = try await call.value

        guard case let .number(expiresAt)? = event.payload["expires_at"] else {
            return XCTFail("the call names no expiry: \(event)")
        }
        XCTAssertGreaterThanOrEqual(expiresAt, before + 125_000 - 1)
        XCTAssertLessThanOrEqual(expiresAt, after + 125_000 + 1)
    }

    /// An answer that comes after the agent was told «timed out» belongs to
    /// nobody. It must not fail, and it must not be taken for the answer to
    /// the next call.
    func testALateAnswerIsIgnored() async throws {
        let window = WindowDouble()
        let broker = AppCallBroker(
            publish: { await window.receive($0) },
            timeout: .milliseconds(50)
        )
        let timedOut = await Self.failure { try await broker.call("describe_app", arguments: [:]) }
        XCTAssertEqual(timedOut?.routeFailureCode, "app_timeout")
        let late = try Self.callID(of: await window.nextCall())

        await broker.complete(callID: late, result: ["late": .bool(true)], error: nil)

        async let next = broker.call("describe_app", arguments: [:])
        let current = try Self.callID(of: await window.nextCall())
        await broker.complete(callID: late, result: ["late": .bool(true)], error: nil)
        await broker.complete(callID: current, result: ["late": .bool(false)], error: nil)
        let result = try await next
        XCTAssertEqual(result, ["late": .bool(false)])
    }

    /// Two windows can be subscribed — the panel and the dashboard — and both
    /// may answer. The first answer is the one the agent gets; the second is
    /// one more late answer.
    func testTheFirstOfTwoWindowsWins() async throws {
        let window = WindowDouble(windows: 2)
        let broker = AppCallBroker(publish: { await window.receive($0) })

        async let answer = broker.call("describe_app", arguments: [:])
        let callID = try Self.callID(of: await window.nextCall())
        await broker.complete(callID: callID, result: ["window": .string("first")], error: nil)
        await broker.complete(callID: callID, result: ["window": .string("second")], error: nil)

        let result = try await answer
        XCTAssertEqual(result, ["window": .string("first")])
    }

    /// The window's own refusal reaches the agent by its code when it is one
    /// of the words the agent routes promise; anything else is the generic
    /// failure of that call, so a word the window made up never reaches the
    /// agent as if it were part of the contract.
    func testAWindowErrorReachesTheAgentByItsCode() async throws {
        let cases: [(name: String, sent: String, expected: String)] = [
            ("capture", "capture_disabled", "capture_disabled"),
            ("run", "run_denied", "run_denied"),
            ("describe_run", "unknown_run", "unknown_run"),
            ("capture", "renderer_lost", "capture_failed"),
            ("describe_app", "renderer_lost", "request_failed"),
            // The window's cap on a session's waiting runs: the skill tells
            // agents it arrives as `request_failed`, so it stays generic.
            ("run", "too_many_waiting", "request_failed"),
        ]
        for item in cases {
            let window = WindowDouble()
            let broker = AppCallBroker(publish: { await window.receive($0) })

            let answer = Task { try await broker.call(item.name, arguments: [:]) }
            let callID = try Self.callID(of: await window.nextCall())
            await broker.complete(callID: callID, result: nil, error: item.sent)

            let failure = await Self.failure { try await answer.value }
            XCTAssertEqual(failure?.routeFailureCode, item.expected, "\(item)")
        }
    }

    /// The owner's «no» and his silence are the window's to say, and the
    /// agent hears each by its own word and sentence.
    func testTheWindowsCaptureRefusalsPassThrough() async throws {
        let cases: [(code: String, message: String)] = [
            ("capture_denied", "The owner refused this capture."),
            ("awaiting_owner", "The owner has not answered yet."),
            ("no_such_window", "No window of that app is on the screen."),
            ("screen_recording_needed", "saqlume may not record the screen."),
        ]
        for item in cases {
            let window = WindowDouble()
            let broker = AppCallBroker(publish: { await window.receive($0) })

            let answer = Task { try await broker.call("capture", arguments: [:]) }
            let callID = try Self.callID(of: await window.nextCall())
            await broker.complete(callID: callID, result: nil, error: item.code)

            let failure = await Self.failure { try await answer.value }
            XCTAssertEqual(failure?.routeFailureCode, item.code)
            XCTAssertEqual(failure?.routeFailureMessage, item.message)
        }
    }

    /// The whole way in the helper: the call goes out on the router's stream,
    /// and the window's `app_call_done` comes back through the daemon's route.
    func testTheWindowsAnswerReachesTheCallThroughTheDaemon() async throws {
        let fixture = try DaemonFixture(settings: Settings(sleepMode: .off, monitoringEnabled: false))
        addTeardownBlock { fixture.remove() }
        let running = try await fixture.start()
        // Here and not at the end: a case that fails halfway still stops it.
        addTeardownBlock { await running.runtime.shutdown() }
        let started = await running.daemon.socket
        let socket = try XCTUnwrap(started)
        var events = await socket.router.appCallEvents().makeAsyncIterator()

        async let answer = socket.appCalls.call("describe_app", arguments: [:])
        let next = await events.next()
        let event = try XCTUnwrap(next)
        let response = try await running.daemon.handle(.appCallDone(
            callID: try Self.callID(of: event),
            result: ["pid": .number(42)],
            error: nil
        ))

        XCTAssertEqual(response.type, "app_call_noted")
        let result = try await answer
        XCTAssertEqual(result, ["pid": .number(42)])
    }

    /// A call too large for a frame reaches no window, but a window is there:
    /// the agent hears that its request is too large, not that nothing is
    /// open. Sixty-four words of control characters, which JSON writes six
    /// bytes each, pass the route's own bounds and do not fit.
    func testACallTooLargeForAFrameSaysSoWithAWindowThere() async throws {
        let fixture = try DaemonFixture(settings: Settings(sleepMode: .off, monitoringEnabled: false))
        addTeardownBlock { fixture.remove() }
        let running = try await fixture.start()
        // Here and not at the end: a case that fails halfway still stops it.
        addTeardownBlock { await running.runtime.shutdown() }
        let started = await running.daemon.socket
        let socket = try XCTUnwrap(started)
        let events = await socket.router.appCallEvents()
        let word = JSONValue.string(String(repeating: "\u{1}", count: 4_096))

        let failure = await Self.failure {
            try await socket.appCalls.call("run", arguments: [
                "argv": .array(Array(repeating: word, count: 64)),
            ])
        }

        XCTAssertEqual(failure?.routeFailureCode, "request_too_large")
        XCTAssertEqual(
            failure?.routeFailureMessage,
            "The request is too large to hand to the saqlume window."
        )
        // The window stays subscribed the whole call.
        withExtendedLifetime(events) {}
    }

    func testTheEventFixtureIsAnAppCallBothSidesCanRead() throws {
        let line = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("protocol/fixtures/app-call-event.jsonl"),
            encoding: .utf8
        ).trimmingCharacters(in: .whitespacesAndNewlines)

        let event = try ProtocolCodec.decodeEvent(Data(line.utf8))

        XCTAssertEqual(event.type, "app_call")
        XCTAssertFalse(try Self.callID(of: event).isEmpty)
        XCTAssertEqual(event.payload["name"], .string("capture"))
        guard case .object? = event.payload["arguments"] else {
            return XCTFail("the arguments of a call are an object")
        }
        guard case .number? = event.payload["expires_at"] else {
            return XCTFail("a call names the moment its wait ends")
        }
    }

    private static func callID(of event: ServerEventEnvelope) throws -> String {
        guard case let .string(callID)? = event.payload["call_id"], !callID.isEmpty else {
            return try XCTUnwrap(nil as String?, "the event names no call: \(event)")
        }
        return callID
    }

    private static func failure(
        of call: () async throws -> [String: JSONValue]
    ) async -> (any HelperRouteFailure)? {
        do {
            let result = try await call()
            XCTFail("expected a failure, got \(result)")
            return nil
        } catch let failure as any HelperRouteFailure {
            return failure
        } catch {
            XCTFail("expected a route failure, got \(error)")
            return nil
        }
    }
}

/// Windows that take every call and answer none on their own: the case answers
/// for them, through the broker, once it has seen what was asked.
private actor WindowDouble {
    private let windows: Int
    private var calls: [ServerEventEnvelope] = []
    private var waiters: [CheckedContinuation<ServerEventEnvelope, Never>] = []

    init(windows: Int = 1) {
        self.windows = windows
    }

    func receive(_ event: ServerEventEnvelope) -> Int {
        if waiters.isEmpty {
            calls.append(event)
        } else {
            waiters.removeFirst().resume(returning: event)
        }
        return windows
    }

    func nextCall() async -> ServerEventEnvelope {
        if !calls.isEmpty { return calls.removeFirst() }
        return await withCheckedContinuation { waiters.append($0) }
    }
}
