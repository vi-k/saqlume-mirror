import Foundation

/// Why a call to the window ended without the window's answer.
///
/// The codes are the ones the agent routes promise, and each sentence is a
/// fixed literal for the reason `HelperRouteFailure` gives: what the window
/// sends back as an error is a word to look up here, never text to pass on.
struct AppCallFailure: HelperRouteFailure, DiagnosticallyNameable, Equatable {
    let routeFailureCode: String

    /// No window is subscribed, so nobody would ever answer.
    static let noWindow = AppCallFailure(routeFailureCode: "no_window")

    /// A window was there and said nothing for the whole wait.
    static let timedOut = AppCallFailure(routeFailureCode: "app_timeout")

    /// The call does not fit a frame, so no window could be handed it.
    static let tooLarge = AppCallFailure(routeFailureCode: "request_too_large")

    /// The owner turned captures off, so the window is not asked at all.
    static let captureDisabled = AppCallFailure(routeFailureCode: "capture_disabled")

    /// The caller is no process of any session the helper tracks, so nothing
    /// is lent to it and the window is not asked.
    static let notAnAgentSession = AppCallFailure(routeFailureCode: "not_an_agent_session")

    /// The window of this system cannot do what was asked: on Linux it starts
    /// no command as itself (`run_in_app`, `describe_run`, `stop_run`; task 111).
    static let unsupportedOnThisSystem = AppCallFailure(routeFailureCode: "unsupported_on_this_system")

    /// The caller runs in a session the owner has not made Saqlume's, and
    /// Saqlume lends nothing to sessions that are not its own.
    static let foreignSession = AppCallFailure(routeFailureCode: "foreign_session")

    /// The words a window may refuse with and have the agent hear as they are.
    /// Anything else it sends is the generic failure of the call it answered.
    /// `capture_denied` and `awaiting_owner` are the owner's «no» to a picture
    /// and his silence for the whole of the window's wait.
    private static let passedThrough: Set<String> = [
        "no_window", "app_timeout", "capture_disabled", "capture_failed",
        "capture_denied", "awaiting_owner", "no_such_window", "screen_recording_needed",
        "not_an_agent_session", "run_denied", "unknown_run",
    ]

    /// The window's own refusal, by the name of the call it refused.
    init(windowError code: String?, call name: String) {
        if let code, Self.passedThrough.contains(code) {
            routeFailureCode = code
        } else {
            routeFailureCode = name == "capture" ? "capture_failed" : "request_failed"
        }
    }

    private init(routeFailureCode: String) {
        self.routeFailureCode = routeFailureCode
    }

    var routeFailureMessage: String {
        switch routeFailureCode {
        case "no_window": "The saqlume window is not open."
        case "app_timeout": "The saqlume window did not answer in time."
        case "request_too_large": "The request is too large to hand to the saqlume window."
        case "capture_disabled": "The owner has turned screen pictures off."
        case "capture_failed": "The picture could not be taken."
        case "capture_denied": "The owner refused this capture."
        case "awaiting_owner": "The owner has not answered yet."
        case "no_such_window": "No window of that app is on the screen."
        case "screen_recording_needed": "saqlume may not record the screen."
        case "not_an_agent_session": "The caller is not running in an agent session."
        case "foreign_session": "The owner has not made this session one of saqlume's."
        case "run_denied": "The owner did not allow this command."
        case "unknown_run": "There is no such run."
        case "unsupported_on_this_system": "This is not supported on this system."
        default: "The helper request could not be completed"
        }
    }

    var diagnosticReason: String { routeFailureCode }
}

/// Calls from the helper to the window, and the wait for each answer.
///
/// Some of what an agent asks for only the window can do — draw itself into a
/// file, say which build it runs, start a command as the owner's application
/// rather than as a daemon — so the helper asks it with an `app_call` event and
/// waits for the `app_call_done` route that answers it. The window is a
/// subscriber like any other, so there may be none (then nobody would answer,
/// and the agent hears so at once) or two, the panel and the dashboard (then
/// the first answer is the one, and the other is a late answer like any).
actor AppCallBroker {
    private typealias Outcome = Result<[String: JSONValue], any Error>

    private struct Waiter {
        let name: String
        let continuation: CheckedContinuation<Outcome, Never>
        var deadline: Task<Void, Never>?
    }

    private let publish: @Sendable (ServerEventEnvelope) async -> Int?
    private let timeout: Duration
    private var waiting: [String: Waiter] = [:]

    /// `publish` hands the event to every subscribed window and says how many
    /// took it, or nil when it is too large to hand to any.
    init(
        publish: @escaping @Sendable (ServerEventEnvelope) async -> Int?,
        timeout: Duration = .seconds(5)
    ) {
        self.publish = publish
        self.timeout = timeout
    }

    /// `timeout` is this call's wait when it is not the broker's: a capture
    /// the owner is asked about waits for him.
    func call(
        _ name: String,
        arguments: [String: JSONValue],
        timeout: Duration? = nil
    ) async throws -> [String: JSONValue] {
        let callID = UUID().uuidString
        let wait = timeout ?? self.timeout
        // One moment for both: the window is told when the call expires, and
        // the helper gives up then too, however long the publication takes.
        let deadline = ContinuousClock.now + wait
        let event = try ServerEventEnvelope(type: "app_call", payload: [
            "call_id": .string(callID),
            "name": .string(name),
            "arguments": .object(arguments),
            "expires_at": .number(Self.expiryMilliseconds(after: wait)),
        ])
        // The waiter stands before the event leaves: a window quick enough to
        // answer while the publication is still being awaited must find it.
        // A route cancelled meanwhile — the helper stopping, and the agent's
        // connection with it — ends the call at once: the answer has nowhere
        // to go, and a capture would hold the stop for two minutes. The
        // cancellation reaches the actor after the waiter stands, so it is
        // never lost, even when it came first.
        let outcome = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                waiting[callID] = Waiter(name: name, continuation: continuation)
                waiting[callID]?.deadline = Task {
                    await self.send(event, callID: callID, until: deadline)
                }
            }
        } onCancel: {
            Task { await self.finish(callID, with: .failure(CancellationError())) }
        }
        return try outcome.get()
    }

    /// When the agent stops waiting, in whole milliseconds since the Unix epoch.
    ///
    /// The queue behind a window that stopped reading holds calls whose agents
    /// were told «timed out» long ago; the moment on each call is how the window
    /// tells those from the live one when it catches up.
    private static func expiryMilliseconds(after wait: Duration) -> Double {
        let (seconds, attoseconds) = wait.components
        let wait = Double(seconds) * 1000 + Double(attoseconds) / 1e15
        return (Date().timeIntervalSince1970 * 1000 + wait).rounded()
    }

    /// The window's answer. One for a call that has already ended — timed out,
    /// or answered by the other window — belongs to nobody and is dropped.
    func complete(callID: String, result: [String: JSONValue]?, error: String?) {
        guard let name = waiting[callID]?.name else { return }
        if let result {
            finish(callID, with: .success(result))
        } else {
            finish(callID, with: .failure(AppCallFailure(windowError: error, call: name)))
        }
    }

    private func send(
        _ event: ServerEventEnvelope,
        callID: String,
        until deadline: ContinuousClock.Instant
    ) async {
        switch await publish(event) {
        case nil:
            finish(callID, with: .failure(AppCallFailure.tooLarge))
            return
        case 0?:
            finish(callID, with: .failure(AppCallFailure.noWindow))
            return
        default:
            break
        }
        do {
            try await Task.sleep(until: deadline, clock: .continuous)
        } catch {
            return
        }
        finish(callID, with: .failure(AppCallFailure.timedOut))
    }

    private func finish(_ callID: String, with outcome: Outcome) {
        guard let waiter = waiting.removeValue(forKey: callID) else { return }
        waiter.deadline?.cancel()
        waiter.continuation.resume(returning: outcome)
    }
}
