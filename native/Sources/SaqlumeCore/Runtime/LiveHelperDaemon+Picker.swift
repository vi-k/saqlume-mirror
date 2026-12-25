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
    /// question, `null` for one he left unanswered — a guard of a build
    /// before it reads no answers then and leaves the picker to the
    /// terminal —, or with none when the picker was let go unanswered: the
    /// terminal answered, the turn ended, the bridge went away. `declined`
    /// says the owner pressed Esc on its card in the window: the guard
    /// takes the question back from the session, and a guard of a build
    /// before it, which knows no such word, reads no answers and leaves the
    /// picker to the terminal. `again` says the helper stopped waiting for
    /// its own sake — it is stopping — and the guard asks the next helper:
    /// the picker still waits in the terminal, and its card would go from
    /// the window with this helper.
    func askPicker(_ ask: PickerAsk) async -> HelperRouteResponse {
        let reply = await pickerDesk.ask(
            PickerDesk.Key(vendor: ask.vendor, sessionID: ask.sessionID),
            questions: ask.questions,
            askedBy: ask.pid,
            at: ask.since ?? dependencies.clock()
        )
        var payload: [String: JSONValue]
        switch reply {
        case let .answers(answers)?:
            payload = ["answers": .array(answers.map { $0.map(JSONValue.string) ?? .null })]
        case .declined?:
            payload = ["answers": .null, "declined": .bool(true)]
        case nil:
            payload = ["answers": .null]
            if Task.isCancelled { payload["again"] = .bool(true) }
        }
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

    /// The owner's Esc on a session's picker in the window: the guard takes
    /// the question back from the session with Claude Code's `deny` and
    /// `interrupt`, which stops the turn as Esc in the terminal does, and
    /// Claude Code says nothing more of it (the probe of 2026-12-09, on a
    /// question of permission). So the helper ends the turn itself: the
    /// row's, while it still waits on the picker ([cutTheTurn(_:waits:)]),
    /// and the summary's ([endTheTurn(_:)]). `taken` is false when the
    /// picker no longer waits — the terminal, the turn's end or the
    /// window's answer was first —, and the turn is left as it is. A
    /// session taking back its own picker is refused: the Esc is the
    /// owner's.
    func declinePicker(_ decline: PickerDecline, context: RequestContext) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else {
            throw LiveHelperDaemonError.ownerOnlySetting
        }
        let taken = pickerDesk.decline(
            PickerDesk.Key(vendor: decline.vendor, sessionID: decline.sessionID),
            id: decline.id
        )
        if taken {
            let key = PermissionDesk.Key(vendor: decline.vendor, sessionID: decline.sessionID)
            ownersCuts.note(key)
            // Read before the desk's change reaches the row: the row still
            // carries the picker taken back.
            await cutTheTurn(key) { row in
                row.state == AgentSessionState.waitingPermission.rawValue || row.picker?.id == decline.id
            }
            endTheTurn(key)
        }
        return HelperRouteResponse(type: "picker_decline", payload: ["taken": .bool(taken)])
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

    /// The questions each row's console asks with no guard holding them, by
    /// the row: what the cycle at [now] shows of its [sessions].
    func readConsoleQuestions(
        of sessions: some Sequence<TrackedAgentSession>, jobs: [String: String], at now: Date
    ) -> [String: [PickerQuestion]] {
        consoleQuestionWatch.look(at: now, sessions.compactMap { session in
            guard session.vendor == .claude, let askingSince = session.askingSince,
                  let job = jobs[session.id].flatMap(dependencies.claudeJobs.job(id:))
            else { return nil }
            let ids = [session.agentSessionID]
            return ConsoleQuestionWatch.Sight(
                row: session.id, questions: job.questions, writtenAt: job.updatedAt, askingSince: askingSince,
                held: pickerDesk.picker(vendor: .claude, ids: ids) != nil
                    || permissionDesk.question(vendor: .claude, ids: ids) != nil
            )
        })
    }

    /// Takes the question in the console of [key] off its row at the event
    /// that ends it, rather than with the next cycle.
    func dropConsoleQuestions(_ key: PickerDesk.Key) async {
        guard let agents = shared.snapshot()?.agents, agents.contains(where: { $0.consoleQuestions != nil }),
              let rowID = leaseHolderNamer(rows: agents)
              .view(.session(vendor: key.vendor, sessionID: key.sessionID)).rowId
        else { return }
        await republishAgents { $0.id == rowID ? $0.withoutConsoleQuestions() : $0 }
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

/// The pickers that stand in the consoles of Claude Code's background jobs
/// while no guard holds them for the window: a hook that did not run, a
/// bridge that died. The guard asks once, when the picker opens, so a picker
/// that went past it never comes to the desk; the owner saw «ждёт ввода»
/// over a question he was not shown (task 481, 2026-12-25).
///
/// The job's file names the questions (`ClaudeJob.questions`), and the
/// session's own file says whether a question stands on the screen now. Both
/// must say it: a process killed under its picker leaves the first behind.
/// And a picker no guard holds yet may be one whose guard is on its way — it
/// has just opened, or the helper has just started and every guard asks it
/// again within a second —, so it is shown only once it has stood so for
/// [patience]: the owner is not shown for a moment a card he cannot press.
struct ConsoleQuestionWatch: Sendable {
    /// What a cycle sees of one row whose console asks something.
    struct Sight {
        let row: String
        let questions: [PickerQuestion]
        /// When the job's file was written.
        let writtenAt: Date?
        /// Since when the session's file says a question stands.
        let askingSince: Date
        /// Whether a guard holds the session's question, the picker's or one
        /// of permission.
        let held: Bool
    }

    /// How long a picker stands with no guard before the row names it.
    static let patience: TimeInterval = 3

    /// The questions without a guard, by the row, and when each was first
    /// seen so.
    private var seen: [String: (askingSince: Date, at: Date)] = [:]

    /// The questions to show, by the row, for the cycle at [now]. A row not
    /// among [sights] asks nothing.
    mutating func look(at now: Date, _ sights: [Sight]) -> [String: [PickerQuestion]] {
        var standing: [String: (askingSince: Date, at: Date)] = [:]
        var shown: [String: [PickerQuestion]] = [:]
        for sight in sights where !sight.held && !sight.questions.isEmpty {
            // Written before the question on the screen was asked, it is a
            // picker of before.
            guard let writtenAt = sight.writtenAt,
                  writtenAt >= sight.askingSince.addingTimeInterval(-PermissionAsk.pairing) else { continue }
            let first = seen[sight.row].flatMap { $0.askingSince == sight.askingSince ? $0.at : nil } ?? now
            standing[sight.row] = (sight.askingSince, first)
            if now.timeIntervalSince(first) >= Self.patience { shown[sight.row] = sight.questions }
        }
        seen = standing
        return shown
    }
}
