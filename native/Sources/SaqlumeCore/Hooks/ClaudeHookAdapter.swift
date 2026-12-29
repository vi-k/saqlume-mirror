import Foundation

enum ClaudeHookAdapter {
    /// Codex's twelve, `StopFailure` and `PostToolUseFailure`, written out
    /// rather than borrowed.
    ///
    /// The two lists were one until Codex was asked for `Interrupt`, which
    /// Claude had no event of that name for then — and a handler on a name a
    /// vendor does not know is a line written into the owner's configuration
    /// that nothing will ever run. Claude Code has its own `Interrupt` since
    /// (2.1.337), and `StopFailure` and `PostToolUseFailure`, which Codex
    /// has not. What the two share is a coincidence of vocabulary, not a
    /// rule, so they are kept apart.
    static let events = [
        "SessionStart",
        "UserPromptSubmit",
        "PreToolUse",
        "PostToolUse",
        // A call that failed, in place of its `PostToolUse`: after Yes in
        // the terminal it lets the question of permission go (the review of
        // task 195). Codex has no such event.
        "PostToolUseFailure",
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
        // A turn cut short, with no `Stop` after it, as Codex's. Since
        // 2.1.335 it says who cut it — the owner, another session, Claude
        // Code itself — and why (`HookEvent.interruptSource`, task 189).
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
    static let fileGuardMatcher = DeviceGuard.editingTools(of: .claude).joined(separator: "|")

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
    /// A group beside the event's own handler, which stays asynchronous.
    static let taskGuardEvent = "UserPromptSubmit"

    /// The task guard's group: the same line as the device guard's, and
    /// synchronous, so the session begins with its words.
    static func taskGuardEntry(command: String) -> [String: Any] {
        ["hooks": [["type": "command", "command": command, "timeout": 5]]]
    }

    /// The event the question guards stand on, the picker's (`PickerGuard`)
    /// and the question of permission's (`PermissionGuard`), and the tools
    /// they stand behind: the picker, which Claude Code 2.1.334 answers with
    /// the hook's `answers` while its own picker stays live in the terminal,
    /// and the tools whose question the window answers, which 2.1.340 lets
    /// the hook decide while its dialog stays live in the terminal.
    static let questionGuardEvent = PickerGuard.event
    static let questionGuardMatcher = ([PickerGuard.tool] + PermissionGuard.tools).joined(separator: "|")

    /// How long a question guard may hold the question, in seconds: a day.
    /// The owner does not keep a question waiting longer, and a hook taken
    /// away at its timeout leaves the question in the terminal as it was.
    static let questionGuardTimeout: Int64 = 86_400

    /// The question guards' group: the same line as the device guard's,
    /// synchronous, so its answer is the owner's, behind the picker and the
    /// tools the window answers alone.
    static func questionGuardEntry(command: String) -> [String: Any] {
        [
            "matcher": questionGuardMatcher,
            "hooks": [["type": "command", "command": command, "timeout": questionGuardTimeout]],
        ]
    }
}
