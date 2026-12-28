import Foundation

/// A session's own word about its work: the `set_summary` route behind the
/// MCP tool of the same name. Any session the helper can place may say it,
/// the owner's or not — it is only words in the field under its own console. See
/// `SessionSummary`.
extension LiveHelperDaemon {
    /// Where the summaries are kept: beside the settings, as the signatures.
    nonisolated static func summariesURL(in baseDirectory: URL) -> URL {
        baseDirectory.appendingPathComponent("summaries.json")
    }

    /// The conversations, a file each in a folder beside the summaries,
    /// always: «Беседу хранить всегда на диске» (the owner's task 296,
    /// 2026-12-13).
    nonisolated static func conversationBook(in baseDirectory: URL) -> SessionConversationBook {
        SessionConversationBook(
            folder: baseDirectory.appendingPathComponent("conversations", isDirectory: true), keptFor: nil)
    }

    func setSummary(
        overall: String?, now: String?, suggestions: [String]? = nil, recommended: [String]? = nil,
        drafts: [String]? = nil, folder: String? = nil, waiting: SessionWaitWord? = nil, knowsWaiting: Bool = false,
        context: RequestContext
    ) async throws -> HelperRouteResponse {
        let wait = try waiting.map(Self.wait)
        let holder: LeaseHolder
        do {
            holder = try await callerLeaseHolder(context)
        } catch let refusal as DeviceLeaseRefusal {
            throw SessionSummaryRefusal(refusal) ?? refusal
        }
        guard case let .session(vendor, sessionID) = holder else { throw SessionSummaryRefusal.notInASession }
        // A way the tracker would not count is refused before anything
        // changes (task 256).
        if let suggestions { try await checkSuggestedWords(suggestions, drafts: drafts ?? [], context: context) }
        // The copy it names is one before anything changes (task 453).
        if let folder {
            let root = await Task.detached {
                HookSanitizer.folder(folder).flatMap { ProjectGit.root(of: $0) }
            }.value
            guard let root else { throw SessionSummaryRefusal.folder(folder) }
            nameCopy(root, of: holder)
        }
        // The ways are no word that the session may be ended: the notice that
        // asks for it again stays (`takeBackReadiness`, task 530).
        if suggestions != nil,
           summaryDueBox?.read(vendor: vendor, sessionID: sessionID) != SummaryStopGuard.readyTurnMark {
            summaryDueBox?.remove(vendor: vendor, sessionID: sessionID)
        }
        let moment = dependencies.clock()
        if knowsWaiting || wait != nil {
            await noteWait(wait, vendor: vendor, sessionID: sessionID, at: moment)
        }
        var saved = true
        let summary: SessionSummary
        do {
            summary = try sessionSummaries.set(
                vendor: vendor, sessionID: sessionID, overall: overall, now: now,
                suggestions: suggestions, recommended: recommended, drafts: drafts, at: moment
            )
        } catch {
            saved = false
            summary = sessionSummaries.summary(vendor: vendor, ids: [sessionID])
                ?? SessionSummary(
                    overall: overall, now: now, suggestions: suggestions, recommended: recommended,
                    drafts: drafts, at: moment, suggestionsAt: moment
                )
        }
        if let overall {
            sessionConversations.addUnlessSaid(.task, text: overall, vendor: vendor, sessionID: sessionID, at: moment)
        }
        if let now {
            sessionConversations.addUnlessSaid(.now, text: now, vendor: vendor, sessionID: sessionID, at: moment)
        }
        // A turn the guard sent back has its answer in History already, and
        // its next `Stop` brings none when the session ends without a word,
        // as it is told to: the ways go under the answer now (task 437, the
        // review's finding 1).
        if let suggestions, !suggestions.isEmpty, turnAnswers["\(vendor.rawValue):\(sessionID)"]?.sentBack == true {
            sessionConversations.addUnlessSaid(
                .suggestions, text: suggestions.joined(separator: "\n"), vendor: vendor, sessionID: sessionID,
                at: moment, sinceAnswer: true
            )
        }
        let rowID = await show(summary, of: holder)
        var payload: [String: JSONValue] = ["shown": .bool(rowID != nil)]
        if let overall = summary.overall { payload["overall"] = .string(overall) }
        if let now = summary.now { payload["now"] = .string(now) }
        if let suggestions = summary.suggestions { payload["suggestions"] = .array(suggestions.map(JSONValue.string)) }
        if let recommended = summary.recommended { payload["recommended"] = .array(recommended.map(JSONValue.string)) }
        if let drafts = summary.drafts { payload["drafts"] = .array(drafts.map(JSONValue.string)) }
        if let wait {
            payload["waiting"] = .object([
                "for": .string(wait.whom.rawValue), "what": .string(wait.what),
            ])
        }
        if !saved { payload["saved"] = .bool(false) }
        if folder == nil, await isCopyUnsure(of: holder) {
            payload["folder_unsure"] = .bool(true)
            payload["folder_ask"] = .string(Self.folderAsk)
        }
        return HelperRouteResponse(type: "summary_set", payload: payload)
    }

    /// What a session in the main copy of a project with others is asked,
    /// once.
    nonisolated static let folderAsk =
        "Saqlume shows the owner your changes by the working copy you are in, and you stand in the project's main "
        + "copy, which has others beside it. If you work in one of them, call set_summary with folder, its full "
        + "path; if you do work here, with the path of this one."

    /// A session says it has wrapped up and may be ended: the `ready_to_end`
    /// route behind the MCP tool of the same name. Kept on its summary
    /// (`SessionSummary.readyToEndAt`) and shown on its row at once; once its
    /// turn is over the window asks the owner whether to end it. Any session
    /// may say it: one Saqlume did not tell it is ending offers its end
    /// itself, if nothing of its own is open (`offerRefused`, task 583), and
    /// is told when the owner will not be asked. Refused so, it stays an
    /// ordinary session, and what it owes at its turn's end stands.
    ///
    /// The session owes no suggestions after it: a turn the stop guard
    /// sent back for them held the end ten seconds (the tracker's probe of
    /// 2026-11-27, «удаляло почему-то долго»). And its stop is shown at the
    /// first cycle past the guard's second (`SessionTracker.reconcile`).
    func readyToEnd(context: RequestContext) async throws -> HelperRouteResponse {
        let holder: LeaseHolder
        let process: ProcessIdentity?
        do {
            (holder, process) = try await callerHolderAndProcess(context)
        } catch let refusal as DeviceLeaseRefusal {
            throw SessionSummaryRefusal(refusal) ?? refusal
        }
        guard case let .session(vendor, sessionID) = holder else { throw SessionSummaryRefusal.notInASession }
        func notAsked(_ why: EndNotAsked) -> HelperRouteResponse {
            HelperRouteResponse(type: "ready_to_end_set", payload: why.payload)
        }
        if sessionSummaries.summary(vendor: vendor, ids: [sessionID])?.ending == nil,
           let refused = await offerRefused(holder, process: process) {
            return notAsked(refused)
        }
        let moment = dependencies.clock()
        var saved = true
        let summary: SessionSummary
        do {
            guard let ready = try sessionSummaries.offerEnd(vendor: vendor, sessionID: sessionID, at: moment)
            else { return notAsked(.kept) }
            summary = ready
        } catch {
            saved = false
            summary = sessionSummaries.summary(vendor: vendor, ids: [sessionID])
                ?? SessionSummary(
                    overall: nil, now: nil, at: moment, readyToEndAt: moment, ending: .offered(at: moment))
        }
        summaryDueBox?.remove(vendor: vendor, sessionID: sessionID)
        feedDueBox?.remove(vendor: vendor, sessionID: sessionID)
        let rowID = await show(summary, of: holder)
        var payload: [String: JSONValue] = ["asks_owner": .bool(true), "shown": .bool(rowID != nil)]
        if !saved { payload["saved"] = .bool(false) }
        return HelperRouteResponse(type: "ready_to_end_set", payload: payload)
    }
}

extension LiveHelperDaemon {
    /// The owner's latest message to a session, from its hook: kept in memory
    /// beside what the session said of its work, never on disk. The owner's
    /// word of 2026-11-06, «да, делай через хуки».
    ///
    /// A session that has said a line before owes its suggestions by the end
    /// of the turn this message starts: the notice of it waits for the stop
    /// guard (`SummaryStopGuard`) until `setSummary` takes it away. A session
    /// that never said one may have no tool to say it with, and owes nothing.
    /// [answering]: it is the owner's answer to the session's picker.
    func noteOwnersMessage(
        _ prompt: String, whole: String? = nil, answering: Bool = false, vendor: AgentVendor, sessionID: String
    ) async {
        let summary = sessionSummaries.setAsk(
            vendor: vendor, sessionID: sessionID, ask: prompt, at: dependencies.clock(), answering: answering
        )
        if vendor != .agy, summary.overallAt != nil || summary.nowAt != nil {
            try? summaryDueBox?.put("due", vendor: vendor, sessionID: sessionID)
        } else {
            _ = summaryDueBox?.withdraw(SummaryStopGuard.readyTurnMark, vendor: vendor, sessionID: sessionID)
        }
        // The writing system the owner wrote in, for the stop guard to hold
        // the session's answer to; none when the message does not say one.
        // Read from the message whole: the field's cut may end inside a
        // quote, and a quote is not the owner's words (task 57's review).
        // A message mostly in Latin with words in another system keeps the
        // system held before (`WritingScript.owners`, task 154). A text the
        // owner pasted is not the owner's words, and the words beside it are
        // read as a message of them alone would be (task 313); a paste with
        // no letter of prose beside it leaves the system held, as a line of
        // the window does.
        let said = whole ?? prompt
        let own = Self.withoutPasted(said)
        if vendor != .agy, own == said || !WritingScript.letters(in: own).isEmpty {
            let held = ownerScriptBox?.read(vendor: vendor, sessionID: sessionID)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let script = WritingScript.owners(in: own, held: held) {
                try? ownerScriptBox?.put(script, vendor: vendor, sessionID: sessionID)
            } else {
                ownerScriptBox?.remove(vendor: vendor, sessionID: sessionID)
            }
        }
        // The language the hooks speak to sessions in, for the bridge.
        if let boxes = foundation?.paths.runURL {
            AgentNotices.write(resolvedLanguage(), boxes: boxes)
        }
        await show(summary, of: .session(vendor: vendor, sessionID: sessionID))
    }

    /// A turn the owner did not start: a notice of the agent's own program
    /// (`HookEvent.startedByNotice`) or a line the window typed into the
    /// session's console (`Saqlume: …`). The owner's word of 2026-12-01
    /// (task 57): a session that reports in such a turn owes its suggestions
    /// as well, but a line of the window is not the owner's message, and
    /// clears neither the session's suggestions nor its field.
    ///
    /// So the summary is left as it is, and a session that has said a line
    /// or passed suggestions, and so has the tool, is told to pass them, by
    /// a notice of its own kind
    /// (`SummaryStopGuard.noticeTurnMark`): the stop guard sends the turn back
    /// for it only if the session told the owner something in it. Its
    /// suggestions of the turn before do not stand for the report of this
    /// one (task 437: under «push the branch and open an MR?» stood «how is
    /// the review going?»), so they owe again too. A notice of the owner's
    /// message still waiting is kept.
    func noteNoticeTurn(vendor: AgentVendor, sessionID: String) {
        guard vendor != .agy,
              let summary = sessionSummaries.summary(vendor: vendor, ids: [sessionID]),
              summary.overallAt != nil || summary.nowAt != nil || summary.suggestionsAt != nil,
              // A session that said it may be ended owes nothing more.
              summary.readyToEndAt == nil,
              summaryDueBox?.read(vendor: vendor, sessionID: sessionID) == nil
        else { return }
        try? summaryDueBox?.put(SummaryStopGuard.noticeTurnMark, vendor: vendor, sessionID: sessionID)
    }

    /// A turn of a session that is ending and has said it may be ended
    /// began, whoever began it: the word was on the turn before (task 530).
    /// The stop guard asks for it again when the turn told the owner
    /// something (`SummaryStopGuard.readyTurnMark`). The owner's own message
    /// takes the end away altogether ([noteOwnersMessage]).
    func takeBackReadiness(vendor: AgentVendor, sessionID: String) async {
        guard let summary = sessionSummaries.turnBegan(vendor: vendor, sessionID: sessionID) else { return }
        if vendor != .agy {
            try? summaryDueBox?.put(SummaryStopGuard.readyTurnMark, vendor: vendor, sessionID: sessionID)
        }
        await showEnding(summary, of: .session(vendor: vendor, sessionID: sessionID))
    }

    /// The turn [event] ended said something to the owner, at its end or
    /// before a call, or was cut short, and the word [takeBackReadiness] took
    /// back stays so; one that said nothing leaves the session as it was
    /// before it.
    func settleReadiness(after event: HookEvent) async {
        let said = event.event != "Stop" || !SummaryStopGuard.saysNothing(event.answer)
            || sessionConversations.turnSoFar(vendor: event.vendor, sessionID: event.sessionID).contains {
                [.aside, .interim, .message, .answer].contains($0.kind) && !SummaryStopGuard.saysNothing($0.text)
            }
        if said {
            sessionSummaries.turnEndedWithWords(vendor: event.vendor, sessionID: event.sessionID)
        } else if let summary = sessionSummaries.turnEndedQuietly(vendor: event.vendor, sessionID: event.sessionID) {
            await showEnding(summary, of: .session(vendor: event.vendor, sessionID: event.sessionID))
        }
    }

    /// Whether [prompt] is a line the window typed into a session's console:
    /// a note of what the owner did in the tracker or with a phone, or an
    /// event of the tracker's stages, which the session follows, but which
    /// is not the owner's message to it. An event read as the owner's set
    /// the language the stop guard holds the session's answer to by its
    /// English, and sent a Russian answer back (task 64).
    nonisolated static func isWindowsLine(_ prompt: String) -> Bool {
        let line = unmarkPasted(prompt).trimmingCharacters(in: .whitespacesAndNewlines)
        return line.hasPrefix(windowsMark) || line.range(of: windowsEventMark, options: .regularExpression) != nil
    }

    /// What the window types before a line of its own into a console
    /// (`trackerToldMark` on its side).
    nonisolated static let windowsMark = "Saqlume: "

    /// How an event of the tracker's stages the window prints starts: its
    /// id, `<number>-<count>`, and a line of the window (`TrackerDesk`'s
    /// `event`), `[event 3-1] Saqlume: …`.
    nonisolated static let windowsEventMark = #"^\[event [0-9]+-[0-9]+\] "# + windowsMark

    /// The agent's answer of a turn, from its `Stop` hook: kept beside the
    /// owner's, and on disk with it. The owner's word of 2026-11-09,
    /// «возьми последнее сообщение. выведи в сводку». The answer is the
    /// whole text of the turn, [texts] written before its calls and the
    /// last, [answer], as History shows it, its short lines between calls
    /// left out: «давай показывать весь текст хода» (task 340). A turn the
    /// guard sent back goes on, and its next `Stop` gives the whole turn's
    /// answer in the place of this one: «ответов: N» counts turns.
    func noteAgentsAnswer(
        _ answer: String, texts: [String] = [], stoppedAt: Date? = nil, vendor: AgentVendor, sessionID: String
    ) async {
        let key = "\(vendor.rawValue):\(sessionID)"
        let before = turnAnswers[key]
        let sentBack = before?.sentBack == true
        let whole = ((sentBack ? [before?.text].compactMap { $0 } : []) + texts + [answer])
            .joined(separator: "\n\n")
        let summary = sessionSummaries.setAnswer(
            vendor: vendor, sessionID: sessionID, answer: whole, at: dependencies.clock(), replacingLast: sentBack
        )
        if turnAnswers.count >= Self.turnAnswersKept, before == nil { turnAnswers = [:] }
        turnAnswers[key] = TurnAnswer(
            stopAt: stoppedAt, text: whole,
            sentBack: stoppedAt.flatMap { stop in before?.sentBackAt.map { Self.pairs($0, stop) } } ?? false,
            startedAt: before?.startedAt
        )
        await show(summary, of: .session(vendor: vendor, sessionID: sessionID))
    }

    /// The guard sent back the turn its `Stop` stamped [stoppedAt] ended:
    /// the bridge says so beside the `Stop`, and either may come first
    /// (`HookEvent.stopSentBack`).
    func noteSentBack(stoppedAt: Date, vendor: AgentVendor, sessionID: String) {
        let key = "\(vendor.rawValue):\(sessionID)"
        var answer = turnAnswers[key] ?? TurnAnswer()
        if let stopAt = answer.stopAt, Self.pairs(stopAt, stoppedAt) {
            answer.sentBack = true
        } else {
            answer.sentBackAt = stoppedAt
        }
        if turnAnswers.count >= Self.turnAnswersKept, turnAnswers[key] == nil { turnAnswers = [:] }
        turnAnswers[key] = answer
    }

    /// A new turn of the session began, or one ended with no answer: what
    /// the turn before answered is not the next one's.
    func forgetTurnAnswer(vendor: AgentVendor, sessionID: String) {
        turnAnswers.removeValue(forKey: "\(vendor.rawValue):\(sessionID)")
    }

    /// A message began a turn of the session, the owner's or a notice's, at
    /// [at] as its hook stamped it.
    func noteTurnStart(at: Date, vendor: AgentVendor, sessionID: String) {
        let key = "\(vendor.rawValue):\(sessionID)"
        if turnAnswers.count >= Self.turnAnswersKept, turnAnswers[key] == nil { turnAnswers = [:] }
        turnAnswers[key] = TurnAnswer(startedAt: at)
    }

    /// Whether [summary]'s ways were passed in the turn going on: true when
    /// the helper did not hear it begin.
    func passedThisTurn(_ summary: SessionSummary, vendor: AgentVendor, sessionID: String) -> Bool {
        guard let started = turnAnswers["\(vendor.rawValue):\(sessionID)"]?.startedAt else { return true }
        return (summary.suggestionsAt ?? .distantPast) >= started
    }

    /// The last answer of a session's turn as the summary keeps it, and
    /// whether the guard sent that turn back.
    struct TurnAnswer {
        /// The stamp of the `Stop` that gave it.
        var stopAt: Date?
        var text: String?
        /// The guard sent the turn back: the next `Stop` is the same turn's.
        var sentBack = false
        /// The stamp of the `Stop` the guard said it sent back before that
        /// `Stop` came.
        var sentBackAt: Date?
        /// The hook's stamp of the message that began the turn.
        var startedAt: Date?
    }

    /// Where the turn of [event]'s session stands, for the texts read at it
    /// (`TurnMoment`).
    nonisolated static func turnMoment(of event: HookEvent) -> TurnMoment {
        switch event.event {
        case "Stop", "UserPromptSubmit": .answered
        case "Interrupt", "StopFailure": .cut
        default: .going
        }
    }

    /// The text of [turn], the book's entries since its last prompt or
    /// answer, that the summary's answer [answer] of the turn takes before
    /// it: the one right before it, written before a call, when it is the
    /// longer, as the page shows it white (`turnTextsInPlace` in
    /// `lib/core/model/conversation.dart`). None when it says the same as
    /// the answer, is the shorter or none was written, or a question, an
    /// error or a message sent mid-turn stands after it.
    nonisolated static func textsBefore(_ answer: String, in turn: [ConversationEntry]) -> [String] {
        guard let said = SessionSummary.answerText(answer)?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return []
        }
        for entry in turn.reversed() {
            switch entry.kind {
            case .question, .failure, .cut, .message: return []
            case .aside, .interim:
                let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
                return text != said && text.count > said.count ? [entry.text] : []
            default: continue
            }
        }
        return []
    }

    /// How many sessions' last answers are kept before all are let go.
    nonisolated static let turnAnswersKept = 512

    /// Whether the guard's word and a `Stop` stamped [a] and [b] are one pair
    /// (`SessionTracker.sentBackPairing`).
    nonisolated static func pairs(_ a: Date, _ b: Date) -> Bool {
        abs(a.timeIntervalSince(b)) <= SessionTracker.sentBackPairing
    }

    /// Puts a summary on its session's row at once rather than with the next
    /// cycle, the session's conversation as long as it is now with it; the
    /// row's id, or nothing when no row is the session's.
    @discardableResult
    func show(_ summary: SessionSummary, of holder: LeaseHolder) async -> String? {
        let rows = shared.snapshot()?.agents ?? []
        let rowID = leaseHolderNamer(rows: rows).view(holder).rowId
        // A Codex row shows its window's thread, and a thread the window
        // left by `/new`, still bound to its hooks, has its words off the
        // row: the cycle finds them only by the thread shown (task 308).
        if let rowID, let row = rows.first(where: { $0.id == rowID }), row.vendor == .codex,
           case let .session(_, sessionID) = holder,
           row.conversationId.map({ Self.same($0, sessionID) }) != true {
            return nil
        }
        if let rowID {
            let conversation: ConversationMark? = switch holder {
            case let .session(vendor, sessionID): sessionConversations.mark(vendor: vendor, ids: [sessionID])
            default: nil
            }
            await republishAgents {
                $0.id == rowID ? $0.with(summary: summary, conversation: conversation ?? $0.conversation) : $0
            }
        }
        return rowID
    }

    /// The commands the owner ran with `!` in the session since its
    /// conversation last said anything, which no hook tells of: in History
    /// as he typed them, the command alone. «делай, только команду» (the
    /// owner, 2026-11-27). On the actor with nothing awaited between the
    /// reading and the writing, so that a hook's event and a cycle reading
    /// the same file never put a command after what came later.
    ///
    /// The texts the agent wrote before the calls of its turn come the same
    /// way, in the file's order with the commands and at the moments the
    /// file gives: «давай показывать весь текст хода» (the owner's task
    /// 340). Each is an `aside`: the window shows the one right before the
    /// turn's answer as an answer when it is the longer (`turnTextsInPlace`
    /// in `lib/core/model/conversation.dart`); the last text of a turn
    /// [turn] cut short is its answer. What codex sent the owner while its
    /// turn went on is a `message` (task 400). A text the book already has
    /// from before a restart of the helper is not said again.
    ///
    /// [atEvent] says a hook of the session asks, not a cycle: a file not
    /// found before is looked for at once (`DarwinOwnerShellCommands.lookAgain`).
    func takeOwnerCommands(
        vendor: AgentVendor, sessionID: String, turn: TurnMoment = .going, atEvent: Bool = false
    ) {
        let floor = sessionConversations.lastSaid(
            vendor: vendor, sessionID: sessionID, of: [.prompt, .answer, .interim, .aside, .message]
        )
        let read = dependencies.ownerCommands.newSaid(
            vendor: vendor, sessionID: sessionID, after: floor, turn: turn, atEvent: atEvent
        )
        for said in read {
            let kind: ConversationEntryKind
            let text: String
            switch said.kind {
            case .pictures:
                // Codex's pictures, which its hook does not give, at the
                // prompt the hook wrote (task 405).
                let kept = sessionConversations.keepPictures(said.pictures, vendor: vendor, sessionID: sessionID)
                _ = sessionConversations.placePictures(
                    kept.map(\.name), made: kept.filter(\.made).map(\.name), words: said.text, at: said.at,
                    mayPrompt: !said.early, vendor: vendor, sessionID: sessionID
                )
                continue
            case .command:
                kind = .prompt
                text = "!" + said.text
            case .between:
                kind = .aside
                text = said.text
            case .unanswered:
                kind = .answer
                text = said.text
            case .message:
                kind = .message
                text = said.text
            }
            guard !sessionConversations.hasSaid(
                text, kind: kind, inTheSecondOf: said.at, vendor: vendor, sessionID: sessionID
            ) else { continue }
            sessionConversations.add(
                kind, text: text, vendor: vendor, sessionID: sessionID, at: said.at, asks: said.asks,
                ask: said.ask
            )
        }
    }

    /// The questions codex asked in the conversation [sessionID] that are
    /// still open (`SessionConversationBook.openQuestions`): the owner's
    /// message answers one, the window's line does not — Saqlume says it,
    /// not him (task 403).
    func openCodexQuestions(sessionID: String) -> [ConversationEntry] {
        sessionConversations.openQuestions(vendor: .codex, sessionID: sessionID) { !Self.isWindowsLine($0.text) }
    }

    /// The first line of a question codex asked, for the banner that calls
    /// the owner to it: its title, the ways under it left out, at most
    /// [questionWordsLimit] characters (task 403).
    nonisolated static func questionWords(_ text: String) -> String? {
        let line = text.split(whereSeparator: \.isNewline).lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
        return line.map { String($0.prefix(questionWordsLimit)) }
    }

    nonisolated static let questionWordsLimit = 200

    /// The end of the owner's compaction of Claude Code's session
    /// [sessionID], begun at [since], read from its conversation's file
    /// (`DarwinCompactionEnds`): the result of its `/compact`, whatever it
    /// says, ends it as its `PostCompact` would, and the session goes back
    /// to what it did before. «Not enough messages to compact» says
    /// `PreCompact` and no end, and the row stood «сжимает контекст» over a
    /// prompt held for the ten minutes of its word's freshness (the review
    /// of task 318, round 2; the owner chose «Кончать сжатие по строке
    /// результата /compact»). A result written up to [resultSlack] before
    /// the hook's stamp is this command's: Claude Code refuses at once, and
    /// the bridge stamps its event as it gets it; such a span ends a
    /// millisecond after its start. The tracker takes a session's events
    /// in their order, so the end is stamped after the last it took
    /// [lastEventAt]: a subagent's hook taken in the cycle before the
    /// result was read had it thrown away (the review of task 318, round
    /// 3, finding 2).
    func takeCompactionEnds(sessionID: String, since: Date, lastEventAt: Date?, cwdBasename: String) {
        let ends = dependencies.compactionEnds.newEnds(sessionID: sessionID)
        guard let end = ends.last(where: { $0.at >= since.addingTimeInterval(-Self.resultSlack) })
        else { return }
        _ = sessions?.acceptHookEvent(HookEvent(
            vendor: .claude, event: "PostCompact", sessionID: sessionID, cwdBasename: cwdBasename,
            timestamp: max(
                end.at,
                since.addingTimeInterval(0.001),
                (lastEventAt ?? since).addingTimeInterval(0.001)
            ),
            compaction: "manual"
        ))
    }

    /// How long before a compaction's start, as its hook stamps it, the
    /// result of its command may be written (`takeCompactionEnds`).
    nonisolated static let resultSlack: TimeInterval = 5

    /// The errors codex turns of the thread [threadID] ended on, read from
    /// its file (`DarwinCodexTurnFailures`), into its conversation as
    /// failures, of the moments codex wrote them: codex calls no hook on such
    /// a turn, where Claude Code's `StopFailure` brings its error («в Беседе
    /// codex нет ни строки с ошибкой», the owner's task 228). The window's
    /// ways under an error come with it (task 208). Read and written with no
    /// wait between, as the owner's commands are (`takeOwnerCommands`), and
    /// before them: an error read once is past, and the next reading of a
    /// file seen anew takes only those after the last prompt, answer or
    /// error, so the helper started again writes none twice. The book keeps
    /// whole seconds and codex writes fractions (task 239 kept it so): an
    /// error the conversation already ends on in the same second, in the
    /// same words, is the one read before the restart.
    ///
    /// The turn the error ended ends: its row waits for the owner, as after
    /// `Stop`, from the error's moment, and the summary's turn ends with it
    /// ([endTheTurn(_:)]). The row had stood working ten minutes, and the
    /// window's ways under the error with it, quiet and not sent at a click
    /// (the review of task 228, round 1). A `Stop`, not a `StopFailure`: the
    /// row's own mark of a failure is not this task's (task 153). A word of
    /// the session's after the error, its next prompt, is the newer one, and
    /// the tracker keeps it. [cwdBasename] is the session's, as its row or
    /// its event names it; [atEvent] is as in `takeOwnerCommands`.
    func takeCodexTurnFailures(threadID: String, cwdBasename: String, atEvent: Bool = false) {
        let floor = sessionConversations.lastSaid(
            vendor: .codex, sessionID: threadID, of: [.prompt, .answer, .failure]
        )
        let failures = dependencies.codexTurnFailures.newFailures(threadID: threadID, after: floor, atEvent: atEvent)
        for failure in failures where !sessionConversations.endsOn(
            failure.text, kind: .failure, inTheSecondOf: failure.at, vendor: .codex, sessionID: threadID
        ) {
            sessionConversations.add(.failure, text: failure.text, vendor: .codex, sessionID: threadID, at: failure.at)
        }
        guard let last = failures.last else { return }
        _ = sessions?.acceptHookEvent(HookEvent(
            vendor: .codex, event: "Stop", sessionID: threadID, cwdBasename: cwdBasename, timestamp: last.at
        ))
        endTheTurn(PermissionDesk.Key(vendor: .codex, sessionID: threadID))
    }

    /// A session's conversation as the window reads it, by the key its row
    /// carries: from the entry `since` on, when it is still the `run` the
    /// window read before (`SessionConversationBook.slice`). `from` says where
    /// the entries start in the whole conversation, `dropped` how many of its
    /// oldest went past the most, `more` that a page of them stopped short of
    /// the end; none of them, and no entries, when there is no such
    /// conversation. Each entry's moment to the millisecond, as the row's
    /// `suggestions_at` (`ProtocolCodec.wireMoment`): the window weighs the
    /// one against the other, and an error whose second was cut stood
    /// before ways given earlier in it (the review of task 208, round 4).
    func describeConversation(key: String, since: Int? = nil, run: String? = nil) -> HelperRouteResponse {
        let slice = sessionConversations.slice(key: key, since: since, run: run)
        // The pictures of an entry by their whole paths, which the window
        // draws (task 405); an entry of pictures with the place of its prompt.
        let folder = sessionConversations.picturesFolder(of: key)
        var payload: [String: JSONValue] = [
            "key": .string(key),
            "entries": .array((slice?.entries ?? []).map { entry in
                var fields: [String: JSONValue] = [
                    "kind": .string(entry.kind.rawValue),
                    "text": .string(entry.text),
                    "at": .string(ProtocolCodec.wireMoment(entry.at)),
                ]
                if let pictures = entry.pictures, !pictures.isEmpty, let folder {
                    fields["pictures"] = .array(pictures.map { .string(folder.appendingPathComponent($0).path) })
                }
                if let of = entry.of { fields["of"] = .number(Double(of)) }
                return .object(fields)
            }),
        ]
        if let slice {
            payload["run"] = .string(slice.run)
            payload["from"] = .number(Double(slice.from))
            payload["dropped"] = .number(Double(slice.dropped))
            if slice.more { payload["more"] = .bool(true) }
        }
        return HelperRouteResponse(type: "conversation", payload: payload)
    }
}

/// Why `set_summary` refused: the lease's reasons for not knowing the
/// caller, said about a summary.
enum SessionSummaryRefusal: Error, Equatable, Sendable {
    case notInASession
    case sessionNotNamed
    case monitoringOff
    /// The folder it named is in no copy of a repository.
    case folder(String)
    /// `waiting` says what a session may not say: which of it.
    case waiting(String)

    init?(_ refusal: DeviceLeaseRefusal) {
        switch refusal {
        case .notInASession: self = .notInASession
        case .sessionNotNamed: self = .sessionNotNamed
        case .monitoringOff: self = .monitoringOff
        default: return nil
        }
    }
}

extension SessionSummaryRefusal: HelperRouteFailure, DiagnosticallyNameable {
    var routeFailureCode: String {
        switch self {
        case .notInASession: "not_in_a_session"
        case .sessionNotNamed: "session_not_named"
        case .monitoringOff: "monitoring_off"
        case .folder: "summary_folder"
        case .waiting: "summary_waiting"
        }
    }

    var routeFailureMessage: String {
        switch self {
        case .notInASession:
            "A summary, and the word that a session may be ended, belong to an agent session, and "
                + "this caller is in none that saqlume sees."
        case .sessionNotNamed:
            "saqlume sees this session but has not learnt its id yet, as just after the helper "
                + "starts. Say it again after your next tool call: its hook names the session."
        case .monitoringOff:
            "Saqlume's monitoring is off, so it shows no sessions; the owner can turn it on"
        case let .folder(path):
            "folder is the full path of the working copy your work is in, and \(path) is in no git "
                + "repository. Leave it out when you work where you stand."
        case let .waiting(why):
            "waiting is not one saqlume keeps, and nothing changed: \(why)."
        }
    }

    var diagnosticReason: String { routeFailureCode }
}
