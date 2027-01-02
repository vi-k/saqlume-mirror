import Foundation

/// The guard at the end of a session's turn: a session that has not passed
/// its suggestions to `set_summary` since the owner's last message is sent
/// back once to pass them. The owner's question of 2026-11-16, «как сделать
/// так, что бы при сбое set_summary, сессии пробовали снова?», and their word
/// «Делай хук Stop для set_summary».
///
/// The helper cannot speak to a session, so it leaves a notice
/// (`LeaseNoticeBox.summaryDueFolder`) at the owner's message to a session
/// that has a line to keep, and takes it away when the session's
/// suggestions come. What is left at the end of the turn is a summary still
/// due: a call that failed, or one never made. The guard takes the notice as
/// it answers, so a session is sent back for it at most once a message. A
/// notice at the end of a turn sent back already, by this guard or another
/// hook, was left since: a background task's notice, a line of the window or
/// the owner's message came into that turn, and the report after it is
/// another, so the turn goes back once more for it (task 569). For all the
/// rest the vendor's own `stop_hook_active` stops a second round.
///
/// It stands on the same line as the device guard (`--guard`), in a group of
/// its own on `Stop`, synchronous, so the turn waits for its word. Nothing
/// here fails the hook: every doubt is silence, and silence ends the turn.
///
/// It also holds the session to the owner's language: an answer whose prose
/// is mostly in another writing system than the owner's last message
/// (`WritingScript`) is sent back to be written again — the owner's word of
/// 2026-11-20, «все три», after a session answered in English for eight
/// lines. The owner's system is left by the helper at each message
/// (`LeaseNoticeBox.ownerScriptFolder`) and read, not taken: every turn is
/// held to it until the next message, and the vendor's `stop_hook_active`
/// lets the rewritten turn end. Both reasons, when both hold, go back in
/// one word, so that neither is lost to the second round's silence.
///
/// A turn the owner did not start — a background task's notice, a line the
/// window typed — leaves a notice of its own kind ([noticeTurnMark]): the
/// owner's word of 2026-12-01 (task 57); its suggestions of the turn before
/// owe again, for they were for the report before (task 437). Such a turn
/// is sent back only when its last message tells the owner something
/// ([fewestNoticeTurnLetters]) and it passed none; a quiet one ends as it
/// is.
///
/// And it reminds the session of what it owes the tracker's feeds
/// (`FeedDue`, task 447), once, as of its suggestions.
///
/// And it asks what the session waits for, when its turn ends with something
/// left to wake it and no word of it (`SessionWait`, task 529). By a question
/// to the helper, not a notice: the answer goes by the queues, the reviews
/// and the word of this very moment. And once a note of Claude Code's that
/// its limit is reached, whether it has work left for after the reset
/// (`ResumeBook.Note`, task 666).
struct SummaryStopGuard: Sendable {
    /// The box of the summaries due; nil says nothing.
    let due: LeaseNoticeBox?

    /// The box of the owner's writing systems; nil holds no answer to one.
    var owners: LeaseNoticeBox? = nil

    /// The box of what the session owes the tracker's feeds; nil asks
    /// nothing of it.
    var feeds: LeaseNoticeBox? = nil

    /// The box of the owner's comments on the session's changes the window
    /// did not type (`LeaseNoticeBox.commentFolder`): a session that ran no
    /// command hears of them here. Each is taken as it is told, so that it
    /// sends back a turn sent back already too.
    var comments: LeaseNoticeBox? = nil

    /// Whose notices of [comments] this bridge takes.
    var reader: @Sendable (AgentVendor) -> NoticeReader = NoticeReader.own(vendor:)

    /// The language the session is told in.
    var language: AppLanguage.Resolved = .en

    /// The guard of the owner's messages in the middle of a turn
    /// (`MidTurnAnswerGuard`): a turn that never answered one is sent back
    /// too; nil asks nothing of it.
    var answer: MidTurnAnswerGuard? = nil

    /// The line to the helper to ask by whether the turn owes a word of its
    /// wait; nil asks nothing.
    var waits: (any DeviceGuardLine)? = nil

    /// The owner's settings, read only for an answer that is judged.
    var tuned: SettingsInForce = { .untouched }

    /// The fewest letters of prose an answer must have to be held to the
    /// owner's writing system: a word or two in another is no drift.
    static let fewestAnswerLetters = 40

    /// The least share of the owner's writing system an answer keeps before
    /// it is sent back. Low, so that names, terms and quotes in another
    /// system never send one back.
    static let leastShare = 0.3

    /// The notice the helper leaves for a turn the owner did not start
    /// (`LiveHelperDaemon.noteNoticeTurn`); any other is the owner's message.
    static let noticeTurnMark = "notice"

    /// The notice the helper leaves for a turn that began after its session,
    /// which is ending, said it may be ended (`takeBackReadiness`, task 530).
    static let readyTurnMark = "ready"

    /// The fewest letters a turn the owner did not start must say before it
    /// owes suggestions: a line such as «the check is still running» is not
    /// a report.
    static let fewestNoticeTurnLetters = 40

    /// The answer for the agent's CLI to the end of a turn, or `nil` for a
    /// payload that is not the end of a turn, a turn sent back already with
    /// no comments come since, or one with nothing to send it back for.
    ///
    /// [askedAt] is the moment the bridge stamps the `Stop` with when the
    /// input has none, as the event's sender does.
    func answer(vendor: AgentVendor, input: Data, askedAt: Date = Date()) -> Data? {
        guard vendor != .agy,
              let stop = try? JSONDecoder().decode(Stop.self, from: input),
              stop.hookEventName == "Stop",
              let sessionID = stop.sessionID, !sessionID.isEmpty
        else { return nil }
        let commented = comments?.takeAtHand(vendor: vendor, sessionID: sessionID, reader: reader)
        guard stop.stopHookActive != true else {
            // A notice at hand came after the turn was sent back, and a
            // message of the owner's may have come with it: asked of the
            // answer only then, so once.
            let mark = due?.take(vendor: vendor, sessionID: sessionID)
            let unanswered = mark == nil ? nil : answer?.reasonAtTurnsEnd(
                vendor: vendor, transcript: stop.transcriptPath, lastMessage: stop.lastAssistantMessage)
            let again = [unanswered, summaryOwed(mark, stop, answered: unanswered == nil), commented]
                .compactMap { $0 }
            return again.isEmpty ? nil : Self.sendBack(again.joined(separator: "\n\n"))
        }
        var reasons: [String] = []
        var answered = true
        if let unanswered = answer?.reasonAtTurnsEnd(
            vendor: vendor, transcript: stop.transcriptPath, lastMessage: stop.lastAssistantMessage
        ) {
            reasons.append(unanswered)
            answered = false
        }
        if drifted(stop, vendor: vendor, sessionID: sessionID) {
            reasons.append(AgentNotices.languageDrift(in: language))
        }
        let owed = feeds?.take(vendor: vendor, sessionID: sessionID).map(FeedDue.read) ?? []
        if !owed.isEmpty {
            reasons.append(AgentNotices.feedDue(owed, answered: answered, in: language))
        }
        var summary = summaryOwed(due?.take(vendor: vendor, sessionID: sessionID), stop, answered: answered)
        if let wait = waitDue(vendor: vendor, input: input, askedAt: askedAt) {
            // One reason for the two fields: one call of the tool.
            let asked = wait.ofLimit
                ? AgentNotices.limitWaitDue(beside: summary != nil, answered: answered, in: language)
                : AgentNotices.waitingDue(
                    before: wait.before, beside: summary != nil, answered: answered, in: language)
            summary = [summary, asked].compactMap { $0 }.joined(separator: " ")
        }
        if let summary { reasons.append(summary) }
        if let commented { reasons.append(commented) }
        guard !reasons.isEmpty else { return nil }
        return Self.sendBack(reasons.joined(separator: "\n\n"))
    }

    /// What the turn is sent back with for the suggestions due by the notice
    /// [mark]. [answered]: it owes no answer to a message of the owner's.
    private func summaryOwed(_ mark: String?, _ stop: Stop, answered: Bool) -> String? {
        guard let mark else { return nil }
        // Owed an answer as well: it is the turn's last message.
        guard answered else { return AgentNotices.summaryDueWithAnswer(in: language) }
        switch mark {
        case Self.readyTurnMark:
            return Self.saysNothing(stop.lastAssistantMessage) ? nil : AgentNotices.readyAgain(in: language)
        case Self.noticeTurnMark:
            return Self.quiet(stop.lastAssistantMessage) ? nil : AgentNotices.summaryDueAfterNotice(in: language)
        default:
            return AgentNotices.summaryDue(in: language)
        }
    }

    private struct WaitDue {
        let before: String?
        /// Under a note of the limit, whether it has work left (task 666).
        let ofLimit: Bool
    }

    /// Whether the turn owes a word of what its session waits for, and the
    /// word it said before. Nothing when the helper is not there, is slow,
    /// or knows no such question.
    private func waitDue(vendor: AgentVendor, input: Data, askedAt: Date) -> WaitDue? {
        guard let waits, let ended = try? HookSanitizer.sanitize(vendor: vendor, input: input, receivedAt: askedAt),
              ended.event == "Stop", ended.subagentID == nil,
              case let .object(answer)? = waits.verdict([
                  "vendor": .string(vendor.rawValue), "session_id": .string(ended.sessionID),
                  "at": .string(ProtocolCodec.wireMoment(ended.timestamp)),
                  "tasks": .number(Double(ended.outTasks?.count ?? 0)),
                  "timers": .number(Double(ended.timers ?? 0)), "silent": .bool(ended.silent == true),
              ]),
              answer["ask"] == .bool(true) else { return nil }
        let before: String? = if case let .string(said)? = answer["what"] { said } else { nil }
        return WaitDue(before: before, ofLimit: answer["limit"] == .bool(true))
    }

    /// Whether the turn's last message has left the writing system of the
    /// owner's last message.
    private func drifted(_ stop: Stop, vendor: AgentVendor, sessionID: String) -> Bool {
        guard let said = stop.lastAssistantMessage,
              let script = owners?.read(vendor: vendor, sessionID: sessionID)?
                  .trimmingCharacters(in: .whitespacesAndNewlines),
              !script.isEmpty
        else { return false }
        let (share, letters) = WritingScript.share(of: script, in: said)
        let values = tuned()
        return letters >= values[.languageLetters] && share < values.share(.languageShare)
    }

    /// Whether [message] tells the owner nothing a turn the owner did not
    /// start owes suggestions for ([fewestNoticeTurnLetters]).
    static func quiet(_ message: String?) -> Bool {
        letters(in: message) < fewestNoticeTurnLetters
    }

    /// Whether [message] has nothing for the owner to read: no more than
    /// marks and spaces, or Claude Code's stand-in for no words. A short one
    /// may be a question to them or the answer they wait for, and so may one
    /// of code, a number or an address alone.
    static func saysNothing(_ message: String?) -> Bool {
        guard let message, !HookSanitizer.saysNothing(message) else { return true }
        return message.unicodeScalars.allSatisfy(marks.contains)
    }

    private static let marks = CharacterSet.whitespacesAndNewlines
        .union(.punctuationCharacters).union(.controlCharacters)

    /// The letters of [message], code and quotes left out as the writing
    /// system's share leaves them (`WritingScript.prose`).
    private static func letters(in message: String?) -> Int {
        guard let message else { return 0 }
        return WritingScript.prose(message).unicodeScalars.filter(CharacterSet.letters.contains).count
    }

    /// What the session is told: the shape Claude Code and Codex 0.169 both
    /// read from a `Stop` hook, a reason given back to the agent in place of
    /// the turn's end, and a newline.
    static func sendBack(_ reason: String) -> Data {
        Data((#"{"decision":"block","reason":"# + DeviceGuard.jsonString(reason) + "}\n").utf8)
    }

    /// The fields of the end of a turn read here; the rest is ignored.
    private struct Stop: Decodable {
        let hookEventName: String?
        let sessionID: String?
        let stopHookActive: Bool?
        let lastAssistantMessage: String?
        let transcriptPath: String?

        enum CodingKeys: String, CodingKey {
            case hookEventName = "hook_event_name"
            case sessionID = "session_id"
            case stopHookActive = "stop_hook_active"
            case lastAssistantMessage = "last_assistant_message"
            case transcriptPath = "transcript_path"
        }
    }
}
