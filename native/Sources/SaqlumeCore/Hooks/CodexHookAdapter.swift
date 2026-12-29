import Foundation

enum CodexHookAdapter {
    static let events = [
        "SessionStart",
        "UserPromptSubmit",
        "PreToolUse",
        "PostToolUse",
        "PermissionRequest",
        "SubagentStart",
        "SubagentStop",
        "Stop",
        // `/compact` typed between turns is work with no prompt and no `Stop`
        // around it, and these two are all codex says about it: 2026-09-29 the
        // owner watched a compaction run for a minute and forty-seven seconds
        // under the mark for «ждёт», the word of the turn before.
        "PreCompact",
        "PostCompact",
        // Codex says nothing else when a turn is cut short: measured
        // 2026-09-15, the row stood «working» for the whole twenty-six seconds
        // after «Conversation interrupted» and no `Stop` ever came. Without
        // this the owner reads a session that is waiting for him as one that is
        // working, for the ten minutes a hook's word stays fresh.
        "Interrupt",
        "SessionEnd",
    ]

    static func handler(event: String, command: String) -> [String: Any] {
        var handler: [String: Any] = [
            "type": "command",
            "command": command,
            "timeout": 1,
        ]
        if event != "SessionEnd" {
            handler["async"] = true
        }
        return handler
    }

    /// The event the device guard stands on, and the tool it stands behind.
    ///
    /// Claude's names. What the Codex 0.166 package itself shows is that it
    /// reads matcher groups (`MatcherGroup`: `matcher`, `hooks`) on
    /// `PreToolUse` and hands the hook `tool_name` and `tool_input` of any
    /// shape. That its shell tool is named `Bash` there, with the command
    /// line as the string `tool_input.command`, comes only from Saqlume's
    /// synthetic fixture (`Fixtures/hooks/codex/pre-tool-use.json`) and has
    /// not been checked on a live Codex. A name that turned out wrong would
    /// leave the guard unasked, and every command goes as it did without it.
    static let guardEvent = "PreToolUse"
    static let guardMatcher = "Bash"

    /// The device guard's group, in the shape Codex reads: a command handler
    /// with `timeout` and without `async`, so the command waits for its
    /// answer. A new handler is one Codex has not shown its owner, and it
    /// will not run until he trusts it in `/hooks` — the panel says so as of
    /// any other untrusted handler.
    static func guardEntry(command: String) -> [String: Any] {
        [
            "matcher": guardMatcher,
            "hooks": [["type": "command", "command": command, "timeout": 5]],
        ]
    }

    /// The tools the tracker guard stands behind, on [guardEvent] too: a
    /// session's notices ride along with its calls of them
    /// (`DeviceGuard.trackerTools`, task 509). A group of its own rather than
    /// more names in the device guard's matcher: Codex signs a handler
    /// together with its matcher, and one changed would not run, the phones
    /// unguarded, until its owner reviewed it again in `/hooks`.
    static let trackerGuardMatcher = DeviceGuard.trackerTools.joined(separator: "|")

    /// The tracker guard's group: the same line as the device guard's.
    static func trackerGuardEntry(command: String) -> [String: Any] {
        [
            "matcher": trackerGuardMatcher,
            "hooks": [["type": "command", "command": command, "timeout": 5]],
        ]
    }

    /// The tools the file guard stands behind, on [guardEvent] too: those
    /// that edit files, kept from the helper's own (`SettingsFileGuard`, task
    /// 579). A group of its own for the reason the tracker guard's is.
    static let fileGuardMatcher = DeviceGuard.editingTools(of: .codex).joined(separator: "|")

    /// The file guard's group: the same line as the device guard's.
    static func fileGuardEntry(command: String) -> [String: Any] {
        [
            "matcher": fileGuardMatcher,
            "hooks": [["type": "command", "command": command, "timeout": 5]],
        ]
    }

    /// The event the summary's stop guard stands on (`SummaryStopGuard`):
    /// the end of the session's turn, which has no matcher.
    static let stopGuardEvent = "Stop"

    /// The stop guard's group: the same line as the device guard's, and
    /// synchronous, so the turn waits for its word and goes on when told.
    static func stopGuardEntry(command: String) -> [String: Any] {
        ["hooks": [["type": "command", "command": command, "timeout": 5]]]
    }

    /// The event the guard of a session without a task stands on
    /// (`NoTaskGuard`, task 612): the owner's message, which has no matcher.
    /// A group beside the event's own handler, which stays asynchronous,
    /// as its owner trusted it in `/hooks`.
    static let taskGuardEvent = "UserPromptSubmit"

    /// The task guard's group: the same line as the device guard's, and
    /// synchronous, so the session begins with its words.
    static func taskGuardEntry(command: String) -> [String: Any] {
        ["hooks": [["type": "command", "command": command, "timeout": 5]]]
    }
}
