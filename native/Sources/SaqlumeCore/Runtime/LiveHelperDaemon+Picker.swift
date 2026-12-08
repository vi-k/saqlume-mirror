import Foundation

/// The picker of a Claude Code session in the window's conversation: the
/// guard's question (`ask_picker`) waits here for the window's answer
/// (`answer_picker`), and the session's row carries it meanwhile. The
/// owner's word of 2026-12-02, «можем мы ловить вопросы пикера с вариантами
/// ответов и показывать сами в Беседе?», then «заведи задачу: показ и ответ
/// пикера в беседе». See `PickerDesk` and
/// `docs/records/2026-12-02-picker-in-conversation-design.md`.
extension LiveHelperDaemon {
    /// The guard's question, answered with the owner's answers, one a
    /// question, or with none when the picker was let go unanswered: the
    /// terminal answered, the turn ended, the bridge went away. `again`
    /// says the helper stopped waiting for its own sake — it is stopping —
    /// and the guard asks the next helper: the picker still waits in the
    /// terminal, and its card would go from the window with this helper.
    func askPicker(_ ask: PickerAsk) async -> HelperRouteResponse {
        let answers = await pickerDesk.ask(
            PickerDesk.Key(vendor: ask.vendor, sessionID: ask.sessionID),
            questions: ask.questions,
            askedBy: ask.pid,
            at: ask.since ?? dependencies.clock()
        )
        var payload: [String: JSONValue] = ["answers": answers.map { .array($0.map(JSONValue.string)) } ?? .null]
        if answers == nil, Task.isCancelled { payload["again"] = .bool(true) }
        return HelperRouteResponse(type: "picker_answered", payload: payload)
    }

    /// The window's answer to a session's picker. `taken` is false when the
    /// picker no longer waits — the terminal was first — or the answers do
    /// not answer it. A session answering its own picker is refused: the
    /// answer is the owner's.
    func answerPicker(_ answer: PickerAnswer, context: RequestContext) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else {
            throw LiveHelperDaemonError.ownerOnlySetting
        }
        let taken = pickerDesk.answer(
            PickerDesk.Key(vendor: answer.vendor, sessionID: answer.sessionID),
            id: answer.id,
            answers: answer.answers
        )
        return HelperRouteResponse(type: "picker_answer", payload: ["taken": .bool(taken)])
    }

    /// Puts the picker [key] waits on, or none, on its row at once rather
    /// than with the next cycle.
    func showPicker(_ key: PickerDesk.Key) async {
        guard let rowID = leaseHolderNamer(rows: shared.snapshot()?.agents ?? [])
            .view(.session(vendor: key.vendor, sessionID: key.sessionID)).rowId
        else { return }
        let picker = pickerDesk.picker(key)
        await republishAgents { $0.id == rowID ? $0.with(picker: picker) : $0 }
    }

    /// Whether [event] means the picker its session waits on is gone: the
    /// picker answered (its `PostToolUse`, the only one that carries the
    /// owner's words), the turn ended, the session ended, or the owner wrote
    /// to it. Esc in the picker says nothing; the bridge's exit does
    /// (`PickerDesk`).
    nonisolated static func letsThePickerGo(_ event: HookEvent) -> Bool {
        guard event.subagentID == nil else { return false }
        switch event.event {
        case "Stop", "StopFailure", "SessionEnd", "UserPromptSubmit", "Interrupt": return true
        case "PostToolUse": return event.prompt != nil
        default: return false
        }
    }
}
