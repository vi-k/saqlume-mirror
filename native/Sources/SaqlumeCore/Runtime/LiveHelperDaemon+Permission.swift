import Foundation

/// The questions of permission Claude Code sessions wait on while the
/// permission guard holds them (`PermissionGuard`, route `ask_permission`):
/// one a session, answered once, a desk of questions (`QuestionDesk`) of its
/// own beside the picker's — what lets them go differs
/// (`LiveHelperDaemon.letsThePermissionGo`).
typealias PermissionDesk = QuestionDesk<PendingPermission>

/// The question of permission of a Claude Code session answered in the
/// window's Conversation: the guard's question (`ask_permission`) waits here
/// for the window's answer (`answer_permission`), and the session's row
/// offers its answers meanwhile. The owner's word on the trial of
/// 2026-12-09: «список с ответом из Беседы, как у пикера». See
/// `docs/records/2026-12-09-permission-ask-design.md`.
extension LiveHelperDaemon {
    /// The guard's question, answered with the number of the owner's answer,
    /// or with none when it was let go unanswered: the terminal answered,
    /// the turn ended, the bridge went away. None at once for a session the
    /// window cannot show it for — no row, or one a program started (`claude
    /// -p`): nobody would answer it, and the guard would hold the call. Once
    /// answered, the question leaves the desk: after «Нет» Claude Code says
    /// nothing more (the probe of 2026-12-09). `again` as the picker's
    /// (`askPicker`).
    func askPermission(_ ask: PermissionQuestionAsk) async -> HelperRouteResponse {
        let rows = shared.snapshot()?.agents ?? []
        let rowID = leaseHolderNamer(rows: rows).view(.session(vendor: ask.vendor, sessionID: ask.sessionID)).rowId
        guard let row = rows.first(where: { $0.id == rowID }), row.startedBy == AgentSessionOrigin.owner.rawValue else {
            return HelperRouteResponse(type: "permission_answered", payload: ["option": .null])
        }
        let key = PermissionDesk.Key(vendor: ask.vendor, sessionID: ask.sessionID)
        let question = PendingPermission(
            id: UUID().uuidString,
            sessionID: ask.sessionID,
            since: ask.since ?? dependencies.clock(),
            tool: ask.tool,
            what: ask.what,
            options: ask.options
        )
        let option = await permissionDesk.ask(key, question, askedBy: ask.pid)
        var payload: [String: JSONValue] = ["option": option.map { .number(Double($0)) } ?? .null]
        if option == nil, Task.isCancelled { payload["again"] = .bool(true) }
        return HelperRouteResponse(type: "permission_answered", payload: payload)
    }

    /// The window's answer to a session's question of permission. `taken`
    /// is false when the question no longer waits — the terminal was first
    /// —, the window did not see it — the last snapshot did not offer it —,
    /// or the number is none of its answers. A session answering its own
    /// question is refused: the answer is the owner's.
    func answerPermission(_ answer: PermissionAnswer, context: RequestContext) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else {
            throw LiveHelperDaemonError.ownerOnlySetting
        }
        let key = PermissionDesk.Key(vendor: answer.vendor, sessionID: answer.sessionID)
        let shown = (shared.snapshot()?.agents ?? []).contains {
            $0.vendor == answer.vendor && $0.permissionAsk?.id == answer.id
                && $0.permissionAsk?.options?.indices.contains(answer.option) == true
        }
        let denied = permissionDesk.question(key).map {
            $0.id == answer.id && $0.options.indices.contains(answer.option)
                && $0.options[answer.option].kind == .deny
        } ?? false
        let taken = shown && permissionDesk.answer(key, id: answer.id, with: answer.option)
        if taken, denied { await cutTheTurn(key) }
        return HelperRouteResponse(type: "permission_answer", payload: ["taken": .bool(taken)])
    }

    /// Says the turn of [key]'s session was cut, as Claude Code's own
    /// `Interrupt` says it: «Нет» from the window is `deny` with `interrupt`,
    /// and No or Esc in the terminal takes the hook away, and Claude Code
    /// says nothing more of either (the probe of 2026-12-09). The row waited
    /// for permission over a session that waited for the owner's prompt.
    /// Only while the row still says it waits for permission: a word of the
    /// session's since is the newer one.
    func cutTheTurn(_ key: PermissionDesk.Key) async {
        let rows = shared.snapshot()?.agents ?? []
        guard let rowID = leaseHolderNamer(rows: rows)
            .view(.session(vendor: key.vendor, sessionID: key.sessionID)).rowId,
            let row = rows.first(where: { $0.id == rowID }),
            row.state == AgentSessionState.waitingPermission.rawValue
        else { return }
        let event = HookEvent(
            vendor: key.vendor, event: "Interrupt", sessionID: key.sessionID, cwdBasename: row.cwdBasename,
            timestamp: dependencies.clock()
        )
        guard sessions?.acceptHookEvent(event) == true else { return }
        // What the session's own `Interrupt` does besides (`route`): the
        // turn ends, and owes no summary.
        sessionSummaries.turnEnded(vendor: key.vendor, sessionID: key.sessionID)
        summaryDueBox?.remove(vendor: key.vendor, sessionID: key.sessionID)
    }

    /// Puts the answers of the question [key] waits on, or none, on its row
    /// at once rather than with the next cycle.
    func showPermission(_ key: PermissionDesk.Key) async {
        guard let rowID = leaseHolderNamer(rows: shared.snapshot()?.agents ?? [])
            .view(.session(vendor: key.vendor, sessionID: key.sessionID)).rowId
        else { return }
        let pending = permissionDesk.question(key)
        await republishAgents { $0.id == rowID ? $0.with(permissionQuestion: pending) : $0 }
    }

    /// Whether [event] means the question of permission its session waits on
    /// is gone: the call ran (any `PostToolUse` of the session's own: after
    /// Yes in the terminal Claude Code leaves the hook to its timeout, and
    /// the guard is let go to end saying nothing — the probe of 2026-12-09),
    /// the turn ended or was cut, the session ended, or the owner wrote to
    /// it. No or Esc in the terminal says nothing; the bridge's exit does
    /// (`QuestionDesk`), and the turn is cut (`cutTheTurn`). A subagent's
    /// word is its own.
    nonisolated static func letsThePermissionGo(_ event: HookEvent) -> Bool {
        guard event.subagentID == nil else { return false }
        switch event.event {
        case "PostToolUse", "Stop", "StopFailure", "SessionEnd", "UserPromptSubmit", "Interrupt": return true
        default: return false
        }
    }
}
