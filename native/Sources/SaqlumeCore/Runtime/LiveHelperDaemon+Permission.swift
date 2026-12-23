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
        if taken, denied {
            ownersCuts.note(key)
            await cutTheTurn(key)
            endTheTurn(key)
        }
        return HelperRouteResponse(type: "permission_answer", payload: ["taken": .bool(taken)])
    }

    /// Says the row's turn of [key]'s session was cut, as Claude Code's own
    /// `Interrupt` says it: «Нет» from the window is `deny` with `interrupt`,
    /// and No or Esc in the terminal takes the hook away, and Claude Code
    /// says nothing more of either (the probe of 2026-12-09). The row waited
    /// for permission over a session that waited for the owner's prompt.
    /// Only while the row still says it waits for permission: a word of the
    /// session's since is the newer one, and a row standing in its file's
    /// `waitingInput` (a question lent after a restart, `PermissionAsk.shown`)
    /// needs none. [waits] says whether the row still waits on the question
    /// taken back: for the picker's Esc in the window
    /// (`declinePicker`), its card on the row as well. The row alone: what
    /// the turn owes the summary is [endTheTurn(_:)]'s. [waits] is
    /// `@Sendable`: [bridgeGone(_:_:)] calls this from outside the actor,
    /// and Swift 6.1 refuses to send the default closure there otherwise.
    func cutTheTurn(
        _ key: PermissionDesk.Key,
        waits: @Sendable (AgentSession) -> Bool = { $0.state == AgentSessionState.waitingPermission.rawValue }
    ) async {
        let rows = shared.snapshot()?.agents ?? []
        guard let rowID = leaseHolderNamer(rows: rows)
            .view(.session(vendor: key.vendor, sessionID: key.sessionID)).rowId,
            let row = rows.first(where: { $0.id == rowID }),
            waits(row)
        else { return }
        let event = HookEvent(
            vendor: key.vendor, event: "Interrupt", sessionID: key.sessionID, cwdBasename: row.cwdBasename,
            timestamp: dependencies.clock()
        )
        _ = sessions?.acceptHookEvent(event)
    }

    /// What the session's own `Interrupt` does besides (`route`): the turn
    /// of [key]'s session ends, and owes no summary. For «Нет» from the
    /// window, which the helper knows cut it, whatever the row says (the
    /// review of task 195, round 2, Minor-2); and at the next prompt after
    /// the bridge's end ([settleTheCutGuess(_:)]).
    func endTheTurn(_ key: PermissionDesk.Key) {
        sessionSummaries.turnEnded(vendor: key.vendor, sessionID: key.sessionID)
        summaryDueBox?.remove(vendor: key.vendor, sessionID: key.sessionID)
        feedDueBox?.remove(vendor: key.vendor, sessionID: key.sessionID)
    }

    /// The bridge gone with [key]'s question unanswered. Mostly No or Esc in
    /// the terminal, which Claude Code says nothing else of, not even
    /// `Stop`; but another hook may have decided first, or the guard's
    /// patience run out and the terminal asked. So the row's turn is cut at
    /// once ([cutTheTurn(_:waits:)]), and the summary's turn ends lazily: the
    /// guess is kept (`turnsLikelyCut`), and the session's next word
    /// settles it ([settleTheCutGuess(_:)]). Kept at the moment the bridge's
    /// end is heard, before the helper's actor takes the rest: a call's
    /// event right after it must find the guess to take away. Kept with the
    /// moment [question] was asked (`since`): only a word said since then
    /// settles it.
    nonisolated func bridgeGone(_ key: PermissionDesk.Key, _ question: PendingPermission) {
        turnsLikelyCut.guess(key, since: question.since)
        Task { await cutTheTurn(key) }
    }

    /// Settles the guess the bridge's end left for [event]'s session
    /// ([bridgeGone(_:_:)]), before the event's own work. A call of the
    /// session that ran (`PostToolUse`, `PostToolUseFailure`) says the turn
    /// went on, the question decided elsewhere; an end of the turn says it
    /// itself. Only a word stamped no earlier than the question settles it:
    /// the call's own `PreToolUse`, or the end of the call before it, may be
    /// read off the helper's queue after the bridge's end. A `PreToolUse`
    /// settles nothing at all: a call about to start is no call that ran
    /// (the review of task 195, round 3, Minor-1). The next
    /// `UserPromptSubmit` with the guess standing says
    /// the turn was cut: it ends for the summary ([endTheTurn(_:)]) before
    /// the prompt is kept, so the prompt is not glued to the cut turn's
    /// (`SessionSummaryBook.setAsk`) and the cut turn's summary is owed no
    /// more — under a turn of the scheduler or the window, with no prompt,
    /// as well. The review of task 195, round 2, P2-1: ending the turn at
    /// the bridge's end took a turn that went on for a new one (Minor-4 of
    /// round 1), and not ending it glued the next message to a cut turn.
    func settleTheCutGuess(_ event: HookEvent) {
        guard event.subagentID == nil else { return }
        let key = PermissionDesk.Key(vendor: event.vendor, sessionID: event.sessionID)
        switch event.event {
        case "PostToolUse", "PostToolUseFailure", "Stop", "StopFailure", "Interrupt", "SessionEnd":
            turnsLikelyCut.drop(key, at: event.timestamp)
        case "UserPromptSubmit":
            if turnsLikelyCut.drop(key, at: event.timestamp) { endTheTurn(key) }
        default:
            break
        }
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
    /// the guard is let go to end saying nothing — the probe of 2026-12-09)
    /// or failed (`PostToolUseFailure`, the review of task 195), the turn
    /// ended or was cut, the session ended, or the owner wrote to it. No or
    /// Esc in the terminal says nothing; the bridge's exit does
    /// (`QuestionDesk`), and the row's turn is cut (`bridgeGone`). A
    /// subagent's word is its own.
    nonisolated static func letsThePermissionGo(_ event: HookEvent) -> Bool {
        guard event.subagentID == nil else { return false }
        switch event.event {
        case "PostToolUse", "PostToolUseFailure", "Stop", "StopFailure", "SessionEnd", "UserPromptSubmit",
             "Interrupt": return true
        default: return false
        }
    }
}

/// The sessions whose turn the owner cut from the window — «Нет» to a
/// question of permission, Esc on the picker —, each until Claude Code's
/// own `Interrupt` of it comes, or the session's next turn or its end. The
/// guard answers both with `deny` and `interrupt`, and Claude Code 2.1.335
/// says the turn so cut was cut by itself, on a refused permission
/// (`system`, `permission_denied`): taken at its word, the owner's own
/// answer drew the row as a turn Claude Code broke off (the owner's task
/// 189). Noted while the helper's actor still holds the guard's answer,
/// so before Claude Code can say anything of it. Under a lock, as
/// [CutTurnGuesses]: it is read as each event comes.
final class OwnersCuts: @unchecked Sendable {
    private let lock = NSLock()
    private var cut = Set<PermissionDesk.Key>()

    func note(_ key: PermissionDesk.Key) {
        _ = lock.withLock { cut.insert(key) }
    }

    /// [event] as the helper takes it: Claude Code's `Interrupt` of a turn
    /// the owner cut from the window with no word of who cut it, so the
    /// owner's; any other as it came. The session's next prompt and its end
    /// say the cut turn is over without it: a Claude Code before 2.1.335,
    /// or with the event off, says nothing of it. A subagent's word is its
    /// own.
    func owned(_ event: HookEvent) -> HookEvent {
        guard event.subagentID == nil else { return event }
        let key = PermissionDesk.Key(vendor: event.vendor, sessionID: event.sessionID)
        switch event.event {
        case "Interrupt":
            guard lock.withLock({ cut.remove(key) }) != nil else { return event }
            var owners = event
            owners.interruptSource = nil
            return owners
        case "UserPromptSubmit", "SessionEnd":
            _ = lock.withLock { cut.remove(key) }
            return event
        default:
            return event
        }
    }
}

/// The sessions whose turn the bridge's end may have cut
/// (`LiveHelperDaemon.bridgeGone`), until their next word settles it, each
/// with the moment its question was asked. Under a lock, not on the
/// helper's actor: the desk says the bridge's end from a queue of its own,
/// and the guess must stand before the next event is read.
final class CutTurnGuesses: @unchecked Sendable {
    private let lock = NSLock()
    private var since: [PermissionDesk.Key: Date] = [:]

    func guess(_ key: PermissionDesk.Key, since moment: Date) {
        lock.withLock { since[key] = moment }
    }

    /// Takes the guess for [key] away by a word said at [moment]; whether
    /// there was one. A word said before the question was asked leaves it.
    @discardableResult
    func drop(_ key: PermissionDesk.Key, at moment: Date) -> Bool {
        lock.withLock {
            guard let asked = since[key], asked <= moment else { return false }
            since[key] = nil
            return true
        }
    }
}
