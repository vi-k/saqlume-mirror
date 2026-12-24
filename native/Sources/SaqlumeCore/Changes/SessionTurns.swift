import Foundation

/// What an event of a session's hook, or a cycle of the helper, says of its
/// turns (task 453): the time between two is not the session's, and the
/// owner's words part what is. A turn of a subagent, and one of a session
/// another started, are of the turn that started them and are not asked
/// about here.
struct SessionTurns: Equatable, Sendable {
    /// Whether the session is at work.
    private(set) var isOpen = false
    /// When it last stopped, by the event's own time.
    private var stoppedAt: Date?
    /// A word of the stop guard that came before the stop it answers.
    private var sentBackAt: Date?

    enum Word: Equatable, Sendable {
        /// The owner's words, whole.
        case message(String)
        case begin
        case end
        case sentBack
        /// It may stand in another copy.
        case look
    }

    init(isOpen: Bool = false) { self.isOpen = isOpen }

    /// What [event] says, nil for nothing. [isScheduled] says its words are
    /// those the session armed its own scheduler with.
    mutating func take(_ event: HookEvent, isScheduled: Bool = false) -> Word? {
        guard event.vendor != .agy, event.subagentID == nil else { return nil }
        switch event.event {
        case "UserPromptSubmit":
            open()
            return isScheduled ? .begin : event.prompt.flatMap(Self.ownersWords).map(Word.message) ?? .begin
        case "PostToolUse" where event.prompt != nil:
            // The answer to Claude Code's picker.
            open()
            return .message(SessionSummary.withoutQuestionMarks(event.prompt ?? ""))
        case "PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionRequest", "PreCompact", "PostCompact":
            if isOpen { return event.cwd == nil ? nil : .look }
            // One that came after the stop it was before.
            if let stoppedAt, event.timestamp <= stoppedAt { return nil }
            open()
            return .begin
        case "Stop", "StopFailure", "Interrupt", "SessionEnd":
            if event.event == "Stop", let back = sentBackAt, SessionTracker.pairs(event.timestamp, back) {
                sentBackAt = nil
                return nil
            }
            guard isOpen else { return nil }
            isOpen = false
            stoppedAt = event.timestamp
            return .end
        case HookEvent.stopSentBack:
            guard let stop = stoppedAt, !isOpen, SessionTracker.pairs(event.timestamp, stop) else {
                sentBackAt = event.timestamp
                return nil
            }
            open()
            return .sentBack
        default: return nil
        }
    }

    /// What the owner's comments on the changes say, sent as they are and
    /// read by the session when it may.
    mutating func takeComments() -> Word {
        open()
        return .message("")
    }

    /// What the session's row says, whose words are later than the events:
    /// a subagent or a job of the shell works on after the stop, and a turn
    /// may end with no event at all. [state] is nil when its process is gone.
    mutating func take(state: AgentSessionState?, isAsking: Bool = false) -> Word? {
        switch state {
        case .runningSubagents, .backgroundJob:
            guard !isOpen, stoppedAt != nil else { return nil }
            open()
            return .sentBack
        case .waitingInput, .ended, nil:
            // A question of its picker: the turn goes on by the answer.
            guard isOpen, !isAsking else { return nil }
            isOpen = false
            return .end
        default: return nil
        }
    }

    private mutating func open() {
        isOpen = true
        sentBackAt = nil
        stoppedAt = nil
    }

    /// The owner's words in [prompt] as the owner wrote them; nil for a line
    /// the window typed and a command of the agent's program or the shell. A
    /// skill they called is their words.
    static func ownersWords(_ prompt: String) -> String? {
        let words = LiveHelperDaemon.unmarkPasted(prompt).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, !LiveHelperDaemon.isWindowsLine(words), !words.hasPrefix("!") else { return nil }
        if words.hasPrefix("/") {
            let name = words.dropFirst().prefix { !$0.isWhitespace }.lowercased()
            if commands.contains(name) { return nil }
        }
        return words
    }

    /// The commands of Claude Code and codex that do nothing to the files:
    /// neither says them to its hooks today.
    private static let commands: Set<String> = [
        "agents", "approvals", "bashes", "buddy", "bug", "clear", "color", "compact", "config", "context", "copy", "cost",
        "doctor", "effort", "exit", "export", "fast", "feedback", "fork", "help", "hooks", "ide", "keybindings", "login",
        "logout", "mcp", "memory", "mention", "model", "new", "output-style", "permissions", "personality", "plugin",
        "privacy-settings", "ps", "quit", "release-notes", "remote-control", "rename", "resume", "rewind", "skills",
        "stats", "status", "statusline", "tasks", "terminal-setup", "theme", "title", "upgrade", "usage", "vim",
    ]
}
