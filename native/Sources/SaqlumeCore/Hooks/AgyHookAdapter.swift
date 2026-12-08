import Foundation

/// What Saqlume asks agy for, and the shape agy's own configuration takes.
///
/// Four events rather than the five agy offers. `PostInvocation` says nothing
/// this build does not already hear a moment later from `PreToolUse` or `Stop`,
/// and agy runs its hooks synchronously: every handler installed stands inside
/// the agent's own loop, so an event nobody reads is a delay nobody asked for.
///
/// Two shapes, and they are the vendor's own: the tool events group their
/// handlers behind a matcher, the rest list handlers directly. Measured against
/// agy 1.2.2 on 2026-09-13 —
/// `docs/records/2026-09-13-agy-hooks-measured-report.md`.
enum AgyHookAdapter {
    static let events = ["PreInvocation", "PreToolUse", "PostToolUse", "Stop"]

    /// The one key of agy's configuration Saqlume writes, and the only one it
    /// takes back out. Everything beside it belongs to somebody else: agy merges
    /// named hooks from every source it finds, and a name is how they stay apart.
    static let hookName = "saqlume"

    /// Tool events carry a matcher and wrap their handlers; the others do not.
    /// A handler written in the wrong shape is not read by agy at all.
    static func isGrouped(event: String) -> Bool {
        event == "PreToolUse" || event == "PostToolUse"
    }

    /// One second, as for both other vendors — but here it is the agent's own
    /// turn that waits it out, because agy runs its hooks synchronously.
    static func handler(command: String) -> [String: Any] {
        ["type": "command", "command": command, "timeout": 1]
    }

    static func entry(event: String, command: String) -> Any {
        guard isGrouped(event: event) else { return handler(command: command) }
        return ["matcher": "*", "hooks": [handler(command: command)]]
    }
}
