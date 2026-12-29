import Foundation

enum HookSanitizationError: Error, Equatable, Sendable {
    case emptyPayload
    case payloadTooLarge
    case invalidJSON
    case invalidPayload
    case unsupportedEvent
}

extension HookSanitizationError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .emptyPayload:
            "Hook payload is empty."
        case .payloadTooLarge:
            "Hook payload exceeds the size limit."
        case .invalidJSON:
            "Hook payload is not valid JSON."
        case .invalidPayload:
            "Hook payload does not match the supported schema."
        case .unsupportedEvent:
            "Hook event is not supported."
        }
    }
}

enum HookSanitizer {
    static let maximumInputByteCount = 1_048_576

    static func sanitize(vendor: AgentVendor, input: Data) throws -> HookEvent {
        try sanitize(vendor: vendor, input: input, receivedAt: Date())
    }

    /// `declaredEvent` is the event the handler was installed for, which matters
    /// only for the vendor whose payload does not carry the name itself.
    static func sanitize(
        vendor: AgentVendor,
        input: Data,
        receivedAt: Date,
        declaredEvent: String? = nil,
        home: String = NSHomeDirectory()
    ) throws -> HookEvent {
        guard !input.isEmpty else { throw HookSanitizationError.emptyPayload }
        guard input.count <= maximumInputByteCount else {
            throw HookSanitizationError.payloadTooLarge
        }

        let decoded: Any
        do {
            decoded = try JSONSerialization.jsonObject(with: input)
        } catch {
            throw HookSanitizationError.invalidJSON
        }
        guard let object = decoded as? [String: Any] else {
            throw HookSanitizationError.invalidPayload
        }
        if vendor == .agy {
            return try agyEvent(object, declaredEvent: declaredEvent, receivedAt: receivedAt)
        }
        guard let sessionID = requiredString("session_id", in: object),
              isSafeToken(sessionID, maximumByteCount: 256),
              let cwd = requiredString("cwd", in: object),
              let event = requiredString("hook_event_name", in: object) else {
            throw HookSanitizationError.invalidPayload
        }
        guard supportedEvents(for: vendor).contains(event) else {
            throw HookSanitizationError.unsupportedEvent
        }

        let projection = projection(vendor: vendor, event: event)
        let permission = try projectedEnum(
            "permission_mode",
            in: object,
            allowedValues: projection.permissionModes
        )
        // Claude Code's interrupt says who cut the turn and why (2.1.335,
        // task 189), in words that grow: any short one goes, and a field
        // out of shape is left behind alone. Codex's names nobody.
        let interrupt = vendor == .claude && event == "Interrupt"
        let stopReason = interrupt
            ? interruptWord("reason", in: object)
            : try projectedEnum("reason", in: object, allowedValues: projection.stopReasons)
        let interruptSource = interrupt ? interruptWord("source", in: object) : nil
        let subagentID = try projectedToken(
            "agent_id",
            in: object,
            maximumByteCount: projection.includesAgentContext ? 256 : nil
        )
        let subagentType = try projectedToken(
            "agent_type",
            in: object,
            maximumByteCount: projection.includesAgentContext ? 128 : nil
        )
        // The kind of the API error alone: its details are free text, and
        // the failed turn's last message is the error's, not the agent's.
        let failure = try projectedToken(
            "error",
            in: object,
            maximumByteCount: event == "StopFailure" ? maximumFailureByteCount : nil
        )
        // Who began a compaction, from its own two events alone.
        let compaction = try projectedEnum(
            "trigger",
            in: object,
            allowedValues: compactionEvents.contains(event) ? compactionTriggers : nil
        )
        let timestamp = try parsedTimestamp(in: object) ?? receivedAt
        let basename = try cwdBasename(cwd)
        let model = sessionsModel(event: event, in: object)
        // The owner's answers to codex's questions come in a tag of codex's
        // own (task 518).
        let reply = vendor == .codex && event == "UserPromptSubmit"
            ? (object["prompt"] as? String).flatMap(CodexQuestionReply.init) : nil
        let prompt: String? = switch (vendor, event) {
        case (.codex, "UserPromptSubmit") where reply != nil: reply.flatMap(repliedAnswers)
        case (_, "UserPromptSubmit"):
            isScheduledTurn(object) ? nil : ownersWords(object["prompt"] as? String)
        case (.claude, "PostToolUse"): pickedAnswer(object)
        default: nil
        }
        // The pictures beside the owner's words, never without them.
        let pictures = vendor == .claude && event == "UserPromptSubmit" && prompt != nil
            ? Self.pictures(object) : nil
        // The picker's questions with the answer to them, and only once it
        // is sent: sent with none, they come alone (`answeredNothing`).
        let question = vendor == .claude && event == "PostToolUse" && (prompt != nil || answeredNothing(object))
            ? pickerQuestions(object) : reply.flatMap(repliedQuestions)
        let scheduledPrompt = vendor == .claude && event == "PostToolUse" ? armedWords(object) : nil
        let tookStep = event == "PostToolUse" && takesStep(object) ? true : nil
        let startedByNotice = event == "UserPromptSubmit" && !isScheduledTurn(object)
            && startsWithNotice(object["prompt"] as? String) ? true : nil
        // The turn's last message, from the event that ends the turn: a
        // subagent's own `SubagentStop` says what the subagent said, not what
        // the session told the owner.
        let answer = event == "Stop"
            ? (object["last_assistant_message"] as? String)
                .flatMap { SessionSummary.answerText($0) }
                .flatMap { vendor == .claude && Self.saysNothing($0) ? nil : $0 }
            : nil
        // What Claude Code wrote of the error that ended the turn: its
        // words, not the session's, so never the turn's answer.
        let failureText = event == "StopFailure"
            ? (object["last_assistant_message"] as? String).flatMap { SessionSummary.answerText($0) }
            : nil
        // The question of permission: its tool and a line of what it does,
        // from known keys of its input alone (the owner's task 195).
        let asked = event == "PermissionRequest"
            ? PermissionAsk.asked(vendor: vendor, payload: object, home: home) : nil

        return HookEvent(
            vendor: vendor,
            event: event,
            sessionID: sessionID,
            cwdBasename: basename,
            timestamp: timestamp,
            permission: permission,
            stopReason: stopReason,
            subagentID: subagentID,
            subagentType: subagentType,
            prompt: prompt,
            question: question,
            scheduledPrompt: scheduledPrompt,
            answer: answer,
            tookStep: tookStep,
            startedByNotice: startedByNotice,
            failure: failure,
            failureText: failureText,
            askedTool: asked?.tool,
            askedWhat: asked?.what,
            compaction: compaction,
            model: model,
            interruptSource: interruptSource,
            pictures: pictures,
            cwd: subagentID == nil && tellsTheFolder(event: event, in: object) ? folder(cwd) : nil,
            run: bashRun(event: event, in: object, cwd: cwd, home: home),
            outTasks: vendor == .claude && event == "Stop" ? outTasks(object) : nil,
            timers: vendor == .claude && event == "Stop" ? timers(object) : nil,
            silent: event == "Stop" && isSilent(object["last_assistant_message"] as? String),
            resumed: event == "Stop" && object["stop_hook_active"] as? Bool == true,
            answeredQuestions: reply?.answers.map(\.name)
        )
    }

    /// The most background tasks of one `Stop` taken, and the longest id.
    static let maximumOutTasks = 32
    static let maximumTaskIDByteCount = 64

    /// The most timers of one `Stop` counted.
    static let maximumTimers = 99

    /// The ids of the tasks a `Stop` of Claude Code's names as still out
    /// (`background_tasks`): one out of shape is passed over. A task with a
    /// status that is not `running` is not out.
    static func outTasks(_ object: [String: Any]) -> [String] {
        var ids: [String] = []
        for case let task as [String: Any] in object["background_tasks"] as? [Any] ?? [] {
            guard let id = task["id"] as? String, isSafeToken(id, maximumByteCount: maximumTaskIDByteCount),
                  (task["status"] as? String).map({ $0 == "running" }) ?? true, !ids.contains(id) else { continue }
            ids.append(id)
            if ids.count == maximumOutTasks { break }
        }
        return ids
    }

    /// How many timers a `Stop` of Claude Code's names (`session_crons`).
    static func timers(_ object: [String: Any]) -> Int {
        min((object["session_crons"] as? [Any])?.count ?? 0, maximumTimers)
    }

    /// Whether a turn that ended on [said] told the owner nothing: no letter
    /// and no digit, or the stand-in Claude Code gives such a turn. Not the
    /// guard's measure of a report (`SummaryStopGuard.quiet`): «Пушить?» is
    /// shorter than one, and it is a question (task 529).
    static func isSilent(_ said: String?) -> Bool {
        guard let said, !saysNothing(said) else { return true }
        return !said.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains)
    }

    /// The run of a Bash call that is about to start (`HookEvent.run`), a
    /// subagent's too: its processes are the session's.
    static func bashRun(event: String, in object: [String: Any], cwd: String, home: String) -> HeavyRunCall? {
        guard event == "PreToolUse", object["tool_name"] as? String == "Bash" else { return nil }
        guard let command = (object["tool_input"] as? [String: Any])?["command"] as? String else {
            return HeavyRunCall(nil)
        }
        return HeavyRunCall(command: command, cwd: cwd, home: home)
    }

    /// The model the session itself named in its event (task 329), checked
    /// as a command line's model is: one that does not pass is dropped and
    /// the event read without it. Never a subagent's: not on its start and
    /// stop, nor on an event whose raw input names an `agent_id` — read
    /// before the projection, which takes codex's `agent_id` on its tool
    /// events alone while its prompt and compaction events carry one inside
    /// a subagent too (codex 0.177.4, `hooks/src/schema.rs`).
    static func sessionsModel(event: String, in object: [String: Any]) -> String? {
        guard !subagentEvents.contains(event), object["agent_id"] is NSNull || object["agent_id"] == nil,
              let model = object["model"] as? String else { return nil }
        return DarwinEphemeralArgumentReader.sanitizedModel(model)
    }

    /// A subagent's own start and stop.
    static let subagentEvents: Set<String> = ["SubagentStart", "SubagentStop"]

    /// The events that say a compaction and who began it.
    static let compactionEvents: Set<String> = ["PreCompact", "PostCompact"]

    /// Who may begin a compaction, as claude and codex spell it
    /// (`HookEvent.compaction`).
    static let compactionTriggers: Set<String> = ["manual", "auto"]

    /// The longest kind of an API error taken: Claude Code's are a word or
    /// three.
    static let maximumFailureByteCount = 64

    /// The longest word of an interrupt taken, who cut the turn or why:
    /// Claude Code's are a word or two.
    static let maximumInterruptWordByteCount = 64

    /// [key]'s word of Claude Code's `Interrupt`, any word in the letters
    /// of an id: one this build does not know goes on, and one out of shape
    /// — not a string, too long, letters of its own — is no word, the
    /// event read without it.
    static func interruptWord(_ key: String, in object: [String: Any]) -> String? {
        guard let word = object[key] as? String,
              isSafeToken(word, maximumByteCount: maximumInterruptWordByteCount) else { return nil }
        return word
    }

    /// The most pictures of one message taken, as many as a comment and the
    /// field of the Conversation take.
    static let maximumPictures = 64

    /// The longest path of a picture taken.
    static let maximumPicturePathByteCount = 1024

    /// The files of the pictures sent with the owner's message, in the order
    /// of their `[Image #N]`: Claude Code's `attachments` on
    /// `UserPromptSubmit` (2.1.348 and later), records of `type`,
    /// `media_type` and `file_path`. A document, a picture Claude Code could
    /// not save, which has no path, and a record out of shape are passed
    /// over one by one; nil when none is left (task 401).
    static func pictures(_ object: [String: Any]) -> [String]? {
        let paths = (object["attachments"] as? [Any] ?? []).lazy.compactMap { record -> String? in
            guard let record = record as? [String: Any], record["type"] as? String == "image",
                  let path = record["file_path"] as? String, isPicturePath(path) else { return nil }
            return path
        }
        let taken = Array(paths.prefix(maximumPictures))
        return taken.isEmpty ? nil : taken
    }

    /// Whether [path] may name a picture's file: absolute, not too long, no
    /// control character in it. What the file is the tracker's desk looks at
    /// as it copies it. The helper's door asks the same.
    static func isPicturePath(_ path: String) -> Bool {
        path.hasPrefix("/") && path.utf8.count <= maximumPicturePathByteCount
            && !path.unicodeScalars.contains { $0.properties.generalCategory == .control }
    }

    /// The tools a session keeps its task list with, and what each says when
    /// a step is taken up: Claude Code's `TaskUpdate` with the status
    /// `in_progress` (seen on 2.1.x, `{"taskId", "status"}`), its older
    /// `TodoWrite` and Codex's `update_plan` with a step `in_progress` among
    /// theirs. Codex's name and shape come from its tool's schema and have
    /// not been checked on a live Codex hook.
    static func takesStep(_ object: [String: Any]) -> Bool {
        guard let tool = object["tool_name"] as? String,
              let input = object["tool_input"] as? [String: Any] else { return false }
        func anyInProgress(_ list: Any?) -> Bool {
            (list as? [[String: Any]])?.contains { $0["status"] as? String == "in_progress" } ?? false
        }
        return switch tool {
        case "TaskUpdate": input["status"] as? String == "in_progress"
        case "TodoWrite": anyInProgress(input["todos"])
        case "update_plan": anyInProgress(input["plan"])
        default: false
        }
    }

    /// What Claude Code names, in the hook's `source`, the turns its own
    /// scheduler starts: a `ScheduleWakeup` firing, any other scheduled task
    /// (`CronCreate`, the notice of missed ones), a poll. Its documentation
    /// says the hook carries them; 2.1.319 builds the field out, so the words
    /// the session armed its scheduler with ([armedWords]) are what tells such
    /// a turn today. The owner's word of 2026-11-09, on a wakeup the field
    /// showed as his: «посмотри текущий промпт в salume-4. я не писал такого».
    static let scheduledSources: Set<String> = ["loop_wakeup", "schedule_wakeup", "poll_event"]

    static func isScheduledTurn(_ object: [String: Any]) -> Bool {
        (object["source"] as? String).map(scheduledSources.contains) ?? false
    }

    /// The words a session armed its scheduler with, from the tool that took
    /// them: the turn that fires later submits exactly these. Any other tool
    /// says nothing here.
    static func armedWords(_ object: [String: Any]) -> String? {
        guard let tool = object["tool_name"] as? String, ["ScheduleWakeup", "CronCreate"].contains(tool),
              let words = (object["tool_input"] as? [String: Any])?["prompt"] as? String else { return nil }
        return SessionSummary.armedText(words)
    }

    /// Whether a turn's last message of Claude Code is the stand-in it gives
    /// a turn that ended in tool calls with no words to the owner. Written as
    /// an answer, it stood in the conversation as «⏺ (no content)»
    /// (2026-12-03, `2026-12-03-picker-question-review-report.md`).
    static func saysNothing(_ said: String) -> Bool {
        said.trimmingCharacters(in: .whitespacesAndNewlines) == "(no content)"
    }

    /// What the owner typed, whole, its lines as written
    /// (`SessionSummary.answerText`), as the conversation keeps it. A turn
    /// the agent's own program starts — a background task's notice, a
    /// caveat about a local command — fires the same hook with a text that
    /// opens with a tag of its own, `<task-notification>`, and a subagent's
    /// report handed back opens with one that carries attributes,
    /// `<agent-message from="…">`; that is not the owner's, and the line
    /// before it stays. The owner's word of 2026-11-06, on a report shown
    /// as his: «посмотри на промпт соседней сессии. что это?». A text
    /// the owner pasted first is his, though Claude Code wraps it in a tag
    /// too, `<pasted_content id="…">` ([pastedTag]): «#48 принимаю» pasted
    /// so went into no feed (task 58's review). So is an answer to codex's
    /// question whose tag is broken: read whole, it is [repliedAnswers].
    /// And so is one that opens with a tag of a page or of code,
    /// «<button>OK</button> — замени» ([isPrograms], task 620).
    static func ownersWords(_ text: String?) -> String? {
        guard let text, !isPrograms(text) else { return nil }
        return SessionSummary.answerText(text)
    }

    /// Whether [text] is the agent's program's own by how it opens: with one
    /// of [noticeMarks], or with a tag that is not the owner's. A tag is the
    /// program's when it is one of [programsTags], names where its text came
    /// from ([namesSource]), or has a name of several words, as nearly all of
    /// Claude Code's and codex's have: with `_` always, with `-` unless it is
    /// an element of the owner's page ([isPagesElement]). One of the last
    /// that may be either is held for the program's: the owner's words
    /// accept a stage, and another's must not be taken for them.
    static func isPrograms(_ text: String) -> Bool {
        if opensWithNoticeMark(text) { return true }
        guard let tag = openingTag(text), tag != pastedTag, tag != CodexQuestionReply.tag else { return false }
        if programsTags.contains(String(tag)) || tag.contains("_") || namesSource(text, after: tag) { return true }
        return tag.contains("-") && !isPagesElement(text, tag)
    }

    /// The tags Claude Code opens a text of its own or of someone outside
    /// with (2.1.358), however it closes them: those of one word, none of
    /// them an element of HTML, and those with `-`, which a page's own
    /// element has too. One with `_` needs no place here.
    static let programsTags: Set<String> = noticeTags.union([
        "channel", "wake", "relay", "tick",
        "command-name", "command-message", "command-args",
        "local-command-caveat", "local-command-stdout", "local-command-stderr",
        "bash-input", "bash-stdout", "bash-stderr",
        "system-reminder", "system-note", "cross-session-message", "user-prompt-submit-hook",
        "user-memory-input", "remote-review", "fork-boilerplate", "artifact-content-authored-by-others",
    ])

    /// Whether [tag], unknown and with `-` in its name, opens an element of
    /// the owner's page, `<ion-button>OK</ion-button> — замени`: it is not
    /// closed, or words follow on the line that closes it. A program closes
    /// what it wraps and says nothing more on that line: so did all 14 677
    /// such texts of Claude Code on the owner's Mac (2026-12-29). The words
    /// may stand after the elements beside it, `<a-b>x</a-b><i>y</i> — …`.
    /// The last closing tag of the name counts: a text inside a notice
    /// cannot end it early.
    private static func isPagesElement(_ text: String, _ tag: Substring) -> Bool {
        guard let end = lastClosing(tag, in: text) else { return true }
        let line = text[end...].drop { $0 != ">" }.dropFirst().prefix { !$0.isNewline }
        let after = line.drop { $0.isWhitespace }
        if after.first != "<" { return !after.isEmpty }
        return after.lastIndex(of: ">").map { !after[$0...].dropFirst().allSatisfy(\.isWhitespace) } ?? true
    }

    /// Where the name ends in the last tag of [text] that closes [tag]
    /// itself, not one whose longer name begins with it: `</ion-card>`, not
    /// `</ion-card-content>`.
    private static func lastClosing(_ tag: Substring, in text: String) -> String.Index? {
        var end = text.endIndex
        while let found = text.range(of: "</\(tag)", options: .backwards, range: text.startIndex..<end) {
            let next = text[found.upperBound...].first
            if next == nil || next == ">" || next?.isWhitespace == true { return found.upperBound }
            end = found.lowerBound
        }
        return nil
    }

    /// Whether the opening [tag] of [text] has an attribute `source="…"`,
    /// as Claude Code marks what came from outside, a plugin's
    /// `<input source="…">` too. No element of HTML has one; a component of
    /// code, `<Image source={logo}>`, opens with a capital or no quote. The
    /// attributes are read without their values: `title="Для source='a'"`
    /// has none.
    private static func namesSource(_ text: String, after tag: Substring) -> Bool {
        guard tag.first?.isLowercase == true else { return false }
        var names = ""
        var quote: Character?
        for character in text[tag.endIndex...] {
            if let open = quote {
                guard character == open else { continue }
                quote = nil
            } else if character == ">" {
                break
            } else if character == "\"" || character == "'" {
                quote = character
            }
            names.append(character)
        }
        return names.range(of: #"\ssource\s*=\s*["']"#, options: .regularExpression) != nil
    }

    /// The tag Claude Code puts round a text the owner pasted.
    static let pastedTag = "pasted_content"

    /// The tags that open a notice the agent's program hands the session in
    /// a turn of its own: a background task done, a subagent's report.
    static let noticeTags: Set<String> = ["task-notification", "agent-message"]

    /// The marks that open a notice of the agent's program with no tag:
    /// Claude Code's word that a session another one asked about went idle,
    /// or sent no sign of it, `[Cross-session idle notice] "…", which you
    /// asked to be notified about, is idle now…` (2.1.337, 2026-12-07). Its
    /// transcript keeps it as Claude Code's own (`isMeta`), but its hook
    /// says nothing of the kind: read as the owner's, it held the owner's
    /// writing system to Latin and stood in a task's feed as the owner's
    /// words (task 311).
    static let noticeMarks = ["[Cross-session idle notice] "]

    /// Whether [text] is one of those notices ([noticeTags], [noticeMarks]),
    /// not the owner's words nor another text of the program's, such as a
    /// caveat about a local command.
    static func startsWithNotice(_ text: String?) -> Bool {
        guard let text else { return false }
        if opensWithNoticeMark(text) { return true }
        guard let tag = openingTag(text) else { return false }
        return noticeTags.contains(String(tag))
    }

    /// Whether [text] opens with one of [noticeMarks], after any whitespace.
    private static func opensWithNoticeMark(_ text: String) -> Bool {
        let start = text.drop { $0.isWhitespace }
        return noticeMarks.contains { start.hasPrefix($0) }
    }

    /// The name of the tag [text] opens with, after any whitespace: `<name>`
    /// or `<name attribute…>`; nil when it opens otherwise.
    private static func openingTag(_ text: String) -> Substring? {
        let start = text.drop { $0.isWhitespace }
        guard start.first == "<" else { return nil }
        let name = start.dropFirst().prefix { $0.isLetter || $0 == "-" || $0 == "_" }
        let after = start.dropFirst(1 + name.count).first
        guard !name.isEmpty, after == ">" || after?.isWhitespace == true, start.contains(">") else {
            return nil
        }
        return name
    }

    /// The owner's answer to Claude Code's picker, `AskUserQuestion`: each
    /// question by its short name, an arrow, the option they picked. The
    /// owner's word of 2026-11-06, «да, допиши про пикер», then «да, делай
    /// через хуки». Any other tool says nothing here. The question and its
    /// arrow stand between `SessionSummary.questionStart` and
    /// `questionEnd`, for the window to grey them.
    static func pickedAnswer(_ object: [String: Any]) -> String? {
        guard object["tool_name"] as? String == "AskUserQuestion",
              let response = object["tool_response"] as? [String: Any],
              let answers = response["answers"] as? [String: Any] else { return nil }
        let questions = ((object["tool_input"] as? [String: Any])?["questions"] as? [[String: Any]])
            ?? (response["questions"] as? [[String: Any]]) ?? []
        var said: [String] = []
        var named = Set<String>()
        for question in questions {
            guard let text = question["question"] as? String,
                  let answer = answers[text] as? String else { continue }
            named.insert(text)
            let name = (question["header"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? text
            said.append(picked(name, answer))
        }
        for (text, answer) in answers.sorted(by: { $0.key < $1.key }) where !named.contains(text) {
            if let answer = answer as? String { said.append(picked(text, answer)) }
        }
        return said.isEmpty
            ? nil
            : SessionSummary.askText(said.joined(separator: "; "), keepingQuestions: true)
    }

    /// Whether Claude Code's picker was sent with no question answered: its
    /// `PostToolUse` with `answers` empty, as **Submit** with nothing chosen
    /// sends it, and the session reads «The user did not answer the
    /// questions.» (the owner's measure, 2026-12-10). The conversation keeps
    /// its questions then with no answer after them, for the window to say
    /// so: «сейчас в ленте во втором вопросе непонятно, что я не ответил»
    /// (the owner's task 209, 2026-12-10). A question taken back with Esc
    /// comes with no `answers` at all, and says nothing here.
    static func answeredNothing(_ object: [String: Any]) -> Bool {
        guard object["tool_name"] as? String == "AskUserQuestion",
              let answers = (object["tool_response"] as? [String: Any])?["answers"] as? [String: Any]
        else { return false }
        return !answers.values.contains { $0 is String }
    }

    /// The questions of Claude Code's picker as the agent asked them, for
    /// the conversation to show before the owner's answer: «сейчас в беседе
    /// мы показываем только ответы. нужен вопрос» (the owner's task 75,
    /// 2026-12-03). Markdown, as the agent's answer is: each question under
    /// its short name in bold, when it has one other than the question, and
    /// its options a line each, the label and what it means; a blank line
    /// between the questions. Each folded to a line first. Any other tool
    /// says nothing here.
    static func pickerQuestions(_ object: [String: Any]) -> String? {
        guard object["tool_name"] as? String == "AskUserQuestion" else { return nil }
        let questions = ((object["tool_input"] as? [String: Any])?["questions"] as? [[String: Any]])
            ?? ((object["tool_response"] as? [String: Any])?["questions"] as? [[String: Any]]) ?? []
        func line(_ value: Any?) -> String? { (value as? String).flatMap { SessionSummary.line($0) } }
        var said: [String] = []
        for question in questions {
            guard let text = line(question["question"]) else { continue }
            var lines: [String] = []
            if let header = line(question["header"]), header != text { lines.append("**\(header)**") }
            lines.append(text)
            for option in question["options"] as? [[String: Any]] ?? [] {
                guard let label = line(option["label"]) else { continue }
                lines.append("- " + label + (line(option["description"]).map { " — " + $0 } ?? ""))
            }
            said.append(lines.joined(separator: "\n"))
        }
        return said.isEmpty ? nil : SessionSummary.answerText(said.joined(separator: "\n\n"))
    }

    /// The owner's answers to codex's questions, as [pickedAnswer] says
    /// those to Claude Code's picker, and no shorter than he wrote them.
    static func repliedAnswers(_ reply: CodexQuestionReply) -> String? {
        SessionSummary.answerText(
            reply.answers.map { picked($0.question, $0.answer) }.joined(separator: "; "), keepingQuestions: true)
    }

    /// The questions they answer, as [pickerQuestions] says a picker's.
    static func repliedQuestions(_ reply: CodexQuestionReply) -> String? {
        SessionSummary.answerText(
            reply.answers.compactMap { SessionSummary.line($0.question) }.joined(separator: "\n\n"))
    }

    /// One question and the answer picked for it, the question and its
    /// arrow between the marks; each folded to a line first, so neither
    /// brings a mark of its own.
    private static func picked(_ question: String, _ answer: String) -> String {
        let start = String(SessionSummary.questionStart), end = String(SessionSummary.questionEnd)
        let question = SessionSummary.line(question) ?? "", answer = SessionSummary.line(answer) ?? ""
        return "\(start)\(question) →\(end) \(answer)"
    }

    /// Exactly what Saqlume asks the agents to send, and nothing else.
    ///
    /// Derived rather than written out again. It used to be its own list of the
    /// same eight words, and the day one of them was added to what the helper
    /// asks for, this gate went on refusing it: the bridge dropped the event,
    /// nothing recorded the refusal, and the panel simply kept showing the state
    /// from before. A gate that says «only what we asked for» is the same
    /// sentence either way, and this way there is one place to be wrong.
    /// agy names neither the event nor the directory, so both come from
    /// somewhere else: the event from the handler this ran under, the directory
    /// from the process — which the tracker finds by the conversation named here,
    /// the same one the live process holds a lock open for. Nothing else in the
    /// payload is read: the tool call in it carries the owner's command line.
    private static func agyEvent(
        _ object: [String: Any],
        declaredEvent: String?,
        receivedAt: Date
    ) throws -> HookEvent {
        guard let declaredEvent else { throw HookSanitizationError.invalidPayload }
        guard supportedEvents(for: .agy).contains(declaredEvent) else {
            throw HookSanitizationError.unsupportedEvent
        }
        guard let conversation = requiredString("conversationId", in: object),
              isSafeToken(conversation, maximumByteCount: 256) else {
            throw HookSanitizationError.invalidPayload
        }
        return HookEvent(
            vendor: .agy,
            event: declaredEvent,
            sessionID: conversation,
            cwdBasename: "",
            timestamp: receivedAt
        )
    }

    /// Asked of the vendor the event arrived for rather than of all of them at
    /// once: a vendor Saqlume installs no hook for asked for nothing, and an
    /// event claiming to be its own is refused as the unsupported event it is.
    private static func supportedEvents(for vendor: AgentVendor) -> Set<String> {
        Set(HookConfigurationEditor.supportedEvents(for: vendor))
    }

    private struct Projection {
        let permissionModes: Set<String>?
        let stopReasons: Set<String>?
        let includesAgentContext: Bool
    }

    private static func permissionModes(for vendor: AgentVendor) -> Set<String> {
        switch vendor {
        case .codex: codexPermissionModes
        case .claude: claudePermissionModes
        // agy has no event about permission at all: what it asks the owner it
        // asks inside itself, and a hook hears about a tool either side of it.
        case .agy: []
        }
    }

    private static let codexPermissionModes: Set<String> = [
        "default", "acceptEdits", "plan", "dontAsk", "bypassPermissions",
    ]
    private static let claudePermissionModes: Set<String> = [
        "default", "acceptEdits", "plan", "auto", "dontAsk", "bypassPermissions",
    ]

    private static func projection(vendor: AgentVendor, event: String) -> Projection {
        let permissionEvents: Set<String>
        switch vendor {
        case .codex:
            permissionEvents = [
                "SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest",
                "SubagentStart", "SubagentStop", "Stop",
            ]
        case .claude:
            permissionEvents = [
                "PreToolUse", "PostToolUse", "PermissionRequest", "SubagentStop", "Stop",
            ]
        // agy's payload is read by its own walk above and never reaches this
        // projection, which is built out of fields agy does not send.
        case .agy:
            permissionEvents = []
        }
        let permissionModes = permissionEvents.contains(event)
            ? Self.permissionModes(for: vendor)
            : nil
        let stopReasons: Set<String>? = switch (vendor, event) {
        case (.codex, "SessionEnd"):
            ["other"]
        case (.claude, "SessionEnd"):
            ["clear", "resume", "logout", "prompt_input_exit", "other"]
        default:
            nil
        }
        let codexAgentEvents: Set<String> = [
            "PreToolUse", "PostToolUse", "PermissionRequest",
            "SubagentStart", "SubagentStop",
        ]
        return Projection(
            permissionModes: permissionModes,
            stopReasons: stopReasons,
            includesAgentContext: vendor == .claude || codexAgentEvents.contains(event)
        )
    }

    private static func requiredString(_ key: String, in object: [String: Any]) -> String? {
        object[key] as? String
    }

    private static func optionalString(
        _ key: String,
        in object: [String: Any]
    ) throws -> String? {
        guard let value = object[key] else { return nil }
        if value is NSNull { return nil }
        guard let string = value as? String else {
            throw HookSanitizationError.invalidPayload
        }
        return string
    }

    private static func projectedEnum(
        _ key: String,
        in object: [String: Any],
        allowedValues: Set<String>?
    ) throws -> String? {
        guard let allowedValues else { return nil }
        guard let value = try optionalString(key, in: object) else { return nil }
        guard allowedValues.contains(value) else {
            throw HookSanitizationError.invalidPayload
        }
        return value
    }

    private static func projectedToken(
        _ key: String,
        in object: [String: Any],
        maximumByteCount: Int?
    ) throws -> String? {
        guard let maximumByteCount else { return nil }
        guard let value = try optionalString(key, in: object) else { return nil }
        guard isSafeToken(value, maximumByteCount: maximumByteCount) else {
            throw HookSanitizationError.invalidPayload
        }
        return value
    }

    /// An id the helper takes: letters and digits of ASCII and `-._:`,
    /// shared with the status line's bridge (`StatusLineBridge`).
    static func isSafeToken(_ value: String, maximumByteCount: Int) -> Bool {
        guard !value.isEmpty, value.utf8.count <= maximumByteCount else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            switch scalar.value {
            case 48...57, 65...90, 97...122,
                 45, 46, 58, 95:
                true
            default:
                false
            }
        }
    }

    private static func parsedTimestamp(in object: [String: Any]) throws -> Date? {
        guard let raw = try optionalString("timestamp", in: object) else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: raw) { return date }
        let wholeSeconds = ISO8601DateFormatter()
        wholeSeconds.formatOptions = [.withInternetDateTime]
        guard let date = wholeSeconds.date(from: raw) else {
            throw HookSanitizationError.invalidPayload
        }
        return date
    }

    /// Whether the event says where the session stands (`HookEvent.cwd`): a
    /// turn begins or ends, or Claude Code goes into a worktree or out of
    /// it. Any other event may name a folder the session looked into for one
    /// command.
    private static func tellsTheFolder(event: String, in object: [String: Any]) -> Bool {
        event == "UserPromptSubmit" || event == "Stop"
            || event == "PostToolUse" && ["EnterWorktree", "ExitWorktree"].contains(object["tool_name"] as? String)
    }

    /// [path] as `HookEvent.cwd` carries it: whole, with no step back in it
    /// and nothing that is not seen; nil for any other.
    static func folder(_ path: String) -> String? {
        guard path.hasPrefix("/"), path.utf8.count <= 4_096,
              !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
        else { return nil }
        return path
    }

    private static func cwdBasename(_ cwd: String) throws -> String {
        guard !cwd.isEmpty else { return "" }
        if cwd.allSatisfy({ $0 == "/" }) { return "/" }
        guard cwd.hasPrefix("/") else { throw HookSanitizationError.invalidPayload }
        let components = cwd.split(separator: "/", omittingEmptySubsequences: true)
        guard !components.contains(where: { $0 == "." || $0 == ".." }) else {
            throw HookSanitizationError.invalidPayload
        }
        let basename = NSString(string: cwd).lastPathComponent
            .precomposedStringWithCanonicalMapping
        guard !basename.isEmpty,
              basename != ".",
              basename != "..",
              basename.utf8.count <= 255,
              basename.unicodeScalars.allSatisfy(isSafeBasenameScalar) else {
            throw HookSanitizationError.invalidPayload
        }
        return basename
    }

    private static func isSafeBasenameScalar(_ scalar: UnicodeScalar) -> Bool {
        if CharacterSet.controlCharacters.contains(scalar) { return false }
        switch scalar.properties.generalCategory {
        case .lineSeparator, .paragraphSeparator:
            return false
        default:
            break
        }
        switch scalar.value {
        case 0x202A...0x202E, 0x2066...0x2069,
             0x002F, 0x005C, 0x2044, 0x2215, 0x29F8, 0xFE68, 0xFF0F, 0xFF3C:
            return false
        default:
            break
        }
        let value = scalar.value
        return !(0xFDD0...0xFDEF).contains(value)
            && value & 0xFFFF != 0xFFFE
            && value & 0xFFFF != 0xFFFF
    }
}
