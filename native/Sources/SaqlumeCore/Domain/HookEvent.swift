import Foundation

struct HookEvent: Codable, Equatable, Sendable {
    let vendor: AgentVendor
    let event: String
    let sessionID: String
    let cwdBasename: String
    let timestamp: Date
    let permission: String?
    /// The reason the event names: Claude Code's and codex's `SessionEnd`
    /// (`clear`, `logout` and the rest), and Claude Code's `Interrupt`
    /// (2.1.335 and later: `stop`, `rewind`, `permission_denied`, `other`),
    /// whatever word it names there (`HookSanitizer.interruptWord`).
    let stopReason: String?
    let subagentID: String?
    let subagentType: String?
    /// The owner's message, whole as an answer is (`SessionSummary.answerText`):
    /// what they typed for `UserPromptSubmit`, the question's name and the
    /// answer they picked for Claude Code's `AskUserQuestion`. Nothing else in
    /// a hook carries it; the helper keeps it in the session's conversation
    /// (`SessionConversationBook`) and, cut, in its summary book.
    let prompt: String?
    /// The questions of Claude Code's picker (`AskUserQuestion`) the owner
    /// answered in [prompt], as the agent asked them, on its `PostToolUse`:
    /// Markdown, whole as an answer is (`HookSanitizer.pickerQuestions`).
    /// The helper keeps it in the session's conversation right before the
    /// answer: «сейчас в беседе мы показываем только ответы. нужен вопрос»
    /// (the owner's task 75, 2026-12-03). A picker sent with no answer
    /// brings it with no [prompt], and it stands alone
    /// (`HookSanitizer.answeredNothing`).
    let question: String?
    /// The words a Claude Code session armed its own scheduler with
    /// (`ScheduleWakeup`, `CronCreate`), cut as the field cuts [prompt]. When the turn
    /// fires, the program submits exactly these words through the same hook
    /// the owner's message comes by; the helper remembers them so as not to
    /// take that turn for the owner's.
    let scheduledPrompt: String?
    /// The agent's last message of its turn, from `Stop`'s
    /// `last_assistant_message`, cut (`SessionSummary.answerText`): the
    /// owner's word of 2026-11-09, «возьми последнее сообщение. выведи в
    /// сводку». Nothing else in a hook carries it, and the helper keeps it
    /// only in its summary book.
    let answer: String?
    /// The session took up a step of its own task list: Claude Code's
    /// `TaskUpdate` to `in_progress`, a `TodoWrite` or Codex's `update_plan`
    /// with a step in progress. True or nil; nothing of the list leaves the
    /// bridge. The helper reminds a session that says nothing of it
    /// (`SessionSummaryBook.staleStep`).
    let tookStep: Bool?
    /// The turn was started by a notice of the agent's own program, not by
    /// the owner: Claude Code's `<task-notification>` of a background task
    /// or `<agent-message>` of a subagent, on `UserPromptSubmit`. True or
    /// nil; nothing of the notice leaves the bridge. A session that tells
    /// the owner something in such a turn owes its suggestions too
    /// (`SummaryStopGuard`).
    let startedByNotice: Bool?
    /// The kind of the API error that ended the turn, from Claude Code's
    /// `StopFailure` (`error`: `server_error`, `rate_limit` and the rest),
    /// as the agent spelled it. The window names it in a few words (task
    /// 130).
    let failure: String?
    /// What Claude Code wrote of that error in the conversation, from
    /// `StopFailure`'s `last_assistant_message`, cut as an answer is
    /// (`SessionSummary.answerText`): «There's an issue with the selected
    /// model…», «API Error: Connection lost mid-response…». Claude Code's
    /// words, not the session's: History shows them as a failure, never as
    /// the turn's answer, and the summary does not take them. «мне было бы
    /// интересно увидеть саму ошибку в Беседе» (the owner, 2026-12-06).
    let failureText: String?
    /// The tool a question of permission is about, from `PermissionRequest`
    /// alone (`PermissionAsk.asked`): the window shows the question in the
    /// Conversation while the row waits on it (the owner's task 195). Not
    /// the picker's, whose question its card shows.
    let askedTool: String?
    /// What that tool is about to do, one line cut as the bridge cuts it
    /// (`PermissionAsk.what`): a command, a path, an address, its secrets
    /// masked; nothing where the bridge knows none of its input's keys.
    let askedWhat: String?
    /// Who began the compaction `PreCompact` and `PostCompact` say, as the
    /// agent spelled it: `manual` for the owner's `/compact`, `auto` for
    /// the agent's own — Claude Code's prepared in the background after an
    /// answer among them, which shuts no input. Claude Code and codex both
    /// drop what is typed while the owner's goes on, and the window holds a
    /// prompt of the Conversation until it ends (the owner's task 318).
    let compaction: String?
    /// The model the session named in this event, as the agent wrote it
    /// (Claude Code 2.1.345 and later on its tool, permission and `Stop`
    /// hooks, codex on nearly all), checked as a command line's model is
    /// (`DarwinEphemeralArgumentReader.sanitizedModel`). Never a subagent's:
    /// the bridge drops it on `SubagentStart`, `SubagentStop` and any event
    /// whose input names an `agent_id` (task 329).
    let model: String?
    /// Who cut the turn Claude Code's `Interrupt` (2.1.335 and later) says
    /// was cut, as it spelled it: `user` for the owner — Esc, a rewind, a
    /// stop from another app —, `session` for another session of Claude,
    /// `system` for Claude Code itself — another hook, a plugin, its check
    /// of permission. Any short word goes, one this build does not know
    /// among them; none from a Claude Code before it, nor ever from codex,
    /// whose `Interrupt` names nobody (task 189). The helper leaves it out
    /// of an interrupt it knows the owner's (`OwnersCuts`).
    var interruptSource: String?
    /// The pictures the owner sent with [prompt] in Claude Code's console:
    /// the absolute paths of the files it saved them in, in the order of
    /// their `[Image #N]`, from `UserPromptSubmit`'s `attachments` (2.1.348
    /// and later, `HookSanitizer.pictures`). Nil with none. The helper
    /// copies them beside the words, into every feed these go to (task 401).
    let pictures: [String]?
    /// The folder the session stands in, whole, where a turn begins and
    /// ends and where it goes into a worktree or out of one
    /// (`HookSanitizer.folder`): the helper tells by it which of the
    /// project's copies the session works in (task 453). [cwdBasename] does
    /// not name the copy. Never a subagent's.
    let cwd: String?
    /// The run of a Bash call, on its `PreToolUse`, as fingerprints: what the
    /// helper finds a run it noticed heavy by (task 463). There, and empty,
    /// for a call with no run or several; nil for any other tool. No word of
    /// the command is in it.
    let run: HeavyRunCall?
    /// The ids of the background tasks still out at the end of a turn, from
    /// Claude Code's `Stop` (`background_tasks`, 2.1.358): what a session
    /// that waits for its own work waits for (`SessionWait`, task 529).
    /// Nothing else of a task leaves the bridge. Nil with none.
    let outTasks: [String]?
    /// How many timers are to wake the session, from the same `Stop`
    /// (`session_crons`). Nil with none.
    let timers: Int?
    /// The turn told the owner nothing (`HookSanitizer.isSilent`): what the
    /// session said it waits for before it still stands. True or nil.
    let silent: Bool?
    /// The `Stop` ends a turn a stop hook had sent back (`stop_hook_active`):
    /// the turn of the `Stop` before it, not another. True or nil.
    let resumed: Bool?
    /// The names of codex's questions the owner answers in [prompt]
    /// (`CodexQuestionReply`), from codex's `UserPromptSubmit`; [question]
    /// has their words. Nil with none (task 518).
    let answeredQuestions: [String]?

    /// The process of the session the owner typed into, as its bridge found
    /// it above itself (`NoticeReader.session`), on `UserPromptSubmit`: the
    /// same id in another process is a conversation `/resume`d there, and
    /// the owner's words are not its (task 179). Nil when the bridge found
    /// none, under Codex's shared server among them.
    var process: Process?

    /// A process on the wire: its pid and start time, of the helper's user.
    struct Process: Codable, Equatable, Sendable {
        let pid: Int32
        let startTime: UInt64

        init(_ identity: ProcessIdentity) {
            pid = identity.pid
            startTime = identity.startTime
        }

        var identity: ProcessIdentity { ProcessIdentity(pid: pid, startTime: startTime, uid: getuid()) }
    }

    /// Saqlume's own event, not an agent's: the bridge's stop guard
    /// (`SummaryStopGuard`) sent the turn back, and the `Stop` beside it is
    /// not the turn's end. The agent runs its `Stop` hooks side by side, so
    /// the event sender says `Stop` whatever the guard answers, and the row
    /// stood «ждёт ввода» for as long as the rewritten turn ran — hidden by
    /// the ten seconds every wait was held for until the owner's word of
    /// 2026-12-03, «почини возврат хода сторожем».
    static let stopSentBack = "StopSentBack"

    init(
        vendor: AgentVendor,
        event: String,
        sessionID: String,
        cwdBasename: String,
        timestamp: Date,
        permission: String? = nil,
        stopReason: String? = nil,
        subagentID: String? = nil,
        subagentType: String? = nil,
        prompt: String? = nil,
        question: String? = nil,
        scheduledPrompt: String? = nil,
        answer: String? = nil,
        tookStep: Bool? = nil,
        startedByNotice: Bool? = nil,
        failure: String? = nil,
        failureText: String? = nil,
        askedTool: String? = nil,
        askedWhat: String? = nil,
        compaction: String? = nil,
        model: String? = nil,
        interruptSource: String? = nil,
        pictures: [String]? = nil,
        cwd: String? = nil,
        run: HeavyRunCall? = nil,
        outTasks: [String]? = nil,
        timers: Int? = nil,
        silent: Bool? = nil,
        resumed: Bool? = nil,
        answeredQuestions: [String]? = nil
    ) {
        self.vendor = vendor
        self.event = event
        self.sessionID = sessionID
        self.cwdBasename = cwdBasename
        self.timestamp = timestamp
        self.permission = permission
        self.stopReason = stopReason
        self.subagentID = subagentID
        self.subagentType = subagentType
        self.prompt = prompt
        self.question = question
        self.scheduledPrompt = scheduledPrompt
        self.answer = answer
        self.tookStep = tookStep == true ? true : nil
        self.startedByNotice = startedByNotice == true ? true : nil
        self.failure = failure
        self.failureText = failureText
        self.askedTool = askedTool
        self.askedWhat = askedWhat
        self.compaction = compaction
        self.model = model
        self.interruptSource = interruptSource
        self.pictures = pictures?.isEmpty == true ? nil : pictures
        self.cwd = cwd
        self.run = run
        self.outTasks = outTasks?.isEmpty == true ? nil : outTasks
        self.timers = timers == 0 ? nil : timers
        self.silent = silent == true ? true : nil
        self.resumed = resumed == true ? true : nil
        self.answeredQuestions = answeredQuestions?.isEmpty == true ? nil : answeredQuestions
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case vendor
        case event
        case sessionID = "sessionId"
        case cwdBasename
        case timestamp
        case permission
        case stopReason
        case subagentID = "subagentId"
        case subagentType
        case prompt
        case question
        case scheduledPrompt
        case answer
        case tookStep
        case startedByNotice
        case failure
        case failureText
        case askedTool
        case askedWhat
        case compaction
        case model
        case interruptSource
        case pictures
        case cwd
        case run
        case outTasks
        case timers
        case silent
        case resumed
        case answeredQuestions
        case process
    }
}

extension HookEvent {
    /// What a helper built before a field does with an event that carries
    /// it.
    enum FieldStanding: Sendable {
        /// Every helper that reads `ignorable` knows it.
        case known
        /// A helper that cannot name it may pass it over and read the rest.
        case ignorable
        /// A helper that cannot name it would read the event wrong.
        case essential
    }

    /// The payload's field that names the fields a helper built before them
    /// may pass over.
    static let ignorableKey = "ignorable"

    /// Every field of the event as it stands on the wire.
    static let wireFields = Set(CodingKeys.allCases.map(\.wireName))

    /// The fields among [keys] that [standing] calls ignorable, in order.
    static func ignorable(
        in keys: some Sequence<String>,
        standing: (CodingKeys) -> FieldStanding = { $0.standing }
    ) -> [String] {
        keys.filter { key in
            CodingKeys.allCases.first { $0.wireName == key }.map { standing($0) == .ignorable } ?? false
        }
    }

    /// The event as the bridge sends it: its fields, and beside them the
    /// names of those a helper built before them may pass over. The list
    /// goes only with a field on it, for a helper built before the list
    /// reads it as a field it cannot name and refuses the event.
    func payload() throws -> [String: JSONValue] {
        var payload = try ProtocolCodec.encodeDomain(self)
        let ignorable = Self.ignorable(in: payload.keys.sorted())
        if !ignorable.isEmpty {
            payload[Self.ignorableKey] = .array(ignorable.map(JSONValue.string))
        }
        return payload
    }
}

extension HookEvent {
    /// What the row says ended a turn Claude Code's `Interrupt` cut, when
    /// not the owner cut it (task 189), beside the kinds of an API error
    /// (`TrackedAgentSession.turnFailure`): Claude Code itself on a refused
    /// permission ([cutByPermission]), on anything else of its own
    /// ([cutByClaude]), another session ([cutBySession]). Nil for the
    /// owner's, for one by a word this build does not know, and for an
    /// interrupt that names nobody: they wait as the owner's did.
    var cutKind: String? {
        guard event == "Interrupt", vendor == .claude, subagentID == nil else { return nil }
        return switch interruptSource {
        case "system": stopReason == "permission_denied" ? Self.cutByPermission : Self.cutByClaude
        case "session": Self.cutBySession
        default: nil
        }
    }

    /// The kinds [cutKind] names, apart from Claude Code's own for an API
    /// error by their prefix: the window says each in its words.
    static let cutPrefix = "interrupt."
    static let cutByPermission = cutPrefix + "permission_denied"
    static let cutByClaude = cutPrefix + "other"
    static let cutBySession = cutPrefix + "session"
}

extension HookEvent.CodingKeys {
    /// The field's name on the wire: the encoder's snake case.
    var wireName: String {
        rawValue.reduce(into: "") { name, character in
            if character.isUppercase {
                name += "_" + character.lowercased()
            } else {
                name.append(character)
            }
        }
    }

    /// What a helper built before the field does with an event carrying it.
    /// A new field takes `.ignorable` when the helper may read the event
    /// without it, `.essential` when the event read without it would be
    /// read wrong; there is no default, so a field left unsaid does not
    /// build.
    var standing: HookEvent.FieldStanding {
        switch self {
        case .vendor, .event, .sessionID, .cwdBasename, .timestamp, .permission, .stopReason,
             .subagentID, .subagentType, .prompt, .question, .scheduledPrompt, .answer, .tookStep,
             .startedByNotice:
            .known
        // Only on `StopFailure`, an event a helper built before it refuses
        // by its name.
        case .failure, .failureText:
            .ignorable
        // On `PermissionRequest`, which a helper built before them reads for
        // the wait it says: it may pass the question's words over.
        case .askedTool, .askedWhat:
            .ignorable
        // A helper before task 179 reads the owner's words by the id alone,
        // as it did.
        case .process:
            .ignorable
        // A helper before task 318 reads a compaction as work, as it did.
        case .compaction:
            .ignorable
        // A helper before task 329 shows the command line's model, as it did.
        case .model:
            .ignorable
        // A helper before task 189 takes every interrupt for the owner's,
        // as it did.
        case .interruptSource:
            .ignorable
        // A helper before task 401 puts the words into the feeds without
        // their pictures, as it did.
        case .pictures:
            .ignorable
        // A helper before task 453 keeps no changes of sessions.
        case .cwd:
            .ignorable
        // A helper before task 463 measures no runs.
        case .run:
            .ignorable
        // A helper before task 529 keeps no waits of sessions.
        case .outTasks, .timers, .silent, .resumed:
            .ignorable
        // A helper before task 518 keeps no questions of codex's to answer.
        case .answeredQuestions:
            .ignorable
        }
    }
}
