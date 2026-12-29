import Foundation

/// Tells a session that holds no task, before it answers the owner's message,
/// to offer them one (task 612): the owner's word of 2026-12-29, after a
/// session did what they asked and made the task only once told «надо было
/// задачу завести и выполнить».
///
/// The helper knows who holds what and by which workflow, so the guard asks
/// it (`check_no_task`) and prints the words it answers, or nothing.
///
/// It stands on the same line as the device guard (`--guard`), in a group of
/// its own on `UserPromptSubmit`, and synchronous: what the asynchronous
/// sender of the event says beside the message (`HookBridgeRunner.beside`)
/// comes after the session's first calls, ten times of 633 before them
/// (measured 2026-12-29), and by then a file may be changed. It forbids
/// nothing, and every doubt is silence.
struct NoTaskGuard: Sendable {
    /// The line to the helper that waits at most the time given.
    let line: @Sendable (Duration) -> any DeviceGuardLine

    /// How long the owner's message may be held, from the bridge's start.
    static let patience: Duration = .seconds(1)

    static let event = "UserPromptSubmit"

    /// The raw input: before the projection of `HookSanitizer`, which leaves
    /// out the `agent_id` of a prompt inside a Codex subagent.
    private struct Prompt: Decodable {
        let hookEventName: String?
        let cwd: String?
        let agentID: String?

        enum CodingKeys: String, CodingKey {
            case hookEventName = "hook_event_name"
            case cwd
            case agentID = "agent_id"
        }
    }

    /// Whether [input] is a message to a session, which no other guard
    /// answers.
    static func isPrompt(_ input: Data) -> Bool {
        (try? JSONDecoder().decode(Prompt.self, from: input))?.hookEventName == event
    }

    /// What to print for [input], a message to a session of [process], nil
    /// for nothing. [startedAt] is where the bridge began.
    func answer(
        vendor: AgentVendor, input: Data, process: () -> ProcessIdentity?, startedAt: DispatchTime
    ) -> Data? {
        guard vendor != .agy,
              let raw = try? JSONDecoder().decode(Prompt.self, from: input), raw.hookEventName == Self.event,
              raw.agentID == nil, let cwd = raw.cwd, cwd.hasPrefix("/"),
              let event = try? HookSanitizer.sanitize(vendor: vendor, input: input, receivedAt: Date()),
              let prompt = event.prompt,
              !LiveHelperDaemon.isWindowsLine(prompt), !RoutineDesk.isPrompt(prompt)
        else { return nil }
        var request: [String: JSONValue] = [
            "vendor": .string(vendor.rawValue), "session_id": .string(event.sessionID), "cwd": .string(cwd),
        ]
        if let process = process() { request["process"] = DeviceGuard.wire(process) }
        if let armed = SessionSummary.armedText(prompt) { request["armed"] = .string(armed) }
        let deadline = startedAt + .nanoseconds(nanoseconds(Self.patience))
        let now = DispatchTime.now()
        guard now < deadline else { return nil }
        let left: Duration = .nanoseconds(Int64(deadline.uptimeNanoseconds - now.uptimeNanoseconds))
        guard case let .object(answer)? = line(left).verdict(request),
              case let .string(words)? = answer["words"], !words.isEmpty else { return nil }
        return HookBridgeRunner.beside([words])
    }
}
