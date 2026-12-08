import Foundation

enum ClaudeHookAdapter {
    /// Codex's twelve and `StopFailure`, written out rather than borrowed.
    ///
    /// The two lists were one until Codex was asked for `Interrupt`, which
    /// Claude had no event of that name for then — and a handler on a name a
    /// vendor does not know is a line written into the owner's configuration
    /// that nothing will ever run. Claude Code has its own `Interrupt` since
    /// (2.1.337), and `StopFailure`, which Codex has not. What the two share
    /// is a coincidence of vocabulary, not a rule, so they are kept apart.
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
        // around it: 2026-09-29 one ran forty-one seconds under «ждёт».
        "PreCompact",
        "PostCompact",
        // A turn an API error ended — the connection lost, a limit reached —
        // ends with this in place of `Stop` (Claude Code 2.1.337): without it
        // the row stood «работает» for the ten minutes a hook's word lasts,
        // the owner's task 130 of 2026-12-05.
        "StopFailure",
        // A turn the owner cut short, with no `Stop` after it, as Codex's.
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
    static let guardEvent = "PreToolUse"
    static let guardMatcher = "Bash"

    /// The device guard's group: the one handler of ours that answers.
    ///
    /// Synchronous, so the command waits for its denial: an asynchronous
    /// handler speaks after the command has run. Behind `Bash`, so no other
    /// tool waits for it. Five seconds is the vendor's bound and never the
    /// one that cuts: the bridge gives the whole guard a second and a half
    /// and lets the command go past it.
    static func guardEntry(command: String) -> [String: Any] {
        [
            "matcher": guardMatcher,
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

    /// The event the picker guard stands on (`PickerGuard`), and the tool it
    /// stands behind: the picker's permission request, which Claude Code
    /// 2.1.334 answers with the hook's `answers` while its own picker stays
    /// live in the terminal.
    static let pickerGuardEvent = PickerGuard.event
    static let pickerGuardMatcher = PickerGuard.tool

    /// How long the picker guard may hold the picker, in seconds: a day. The
    /// owner does not keep a picker waiting longer, and a hook taken away at
    /// its timeout leaves the picker in the terminal as it was.
    static let pickerGuardTimeout: Int64 = 86_400

    /// The picker guard's group: the same line as the device guard's,
    /// synchronous, so its answer is the picker's, behind the picker alone.
    static func pickerGuardEntry(command: String) -> [String: Any] {
        [
            "matcher": pickerGuardMatcher,
            "hooks": [["type": "command", "command": command, "timeout": pickerGuardTimeout]],
        ]
    }
}
