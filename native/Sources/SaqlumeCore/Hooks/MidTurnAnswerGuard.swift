import Foundation

/// The guard that holds a session to answering in the chat a message the
/// owner sent while its turn went on (task 131): the owner's word of
/// 2026-12-05 and the requirements accepted 2026-12-07, «принимаю».
///
/// At the end of the turn, a turn that has written the owner no text since
/// such a message (`OwnersLastMessage`) is sent back (`SummaryStopGuard`).
/// Not before: a line the session wrote between its calls after such a
/// message reached the owner only retold, as thinking, and a refusal of its
/// next call did not change that — the trials of 2026-12-07 and the owner's
/// word then, «отвечай в конце хода, отказ перед вызовом убери». Claude Code
/// only: what Codex writes for a message in the middle of its turn was not
/// measured. Every doubt is silence.
struct MidTurnAnswerGuard: Sendable {
    /// The language the session is told in.
    var language: AppLanguage.Resolved = .en

    /// The time zone the message's time is told in: the owner's.
    var timeZone: TimeZone = .current

    /// Reads the owner's last message from a transcript.
    /// Reads the owner's last message from a transcript, and the model's
    /// texts before it when asked.
    var read: @Sendable (URL, Bool) -> OwnersLastMessage? = {
        OwnersLastMessage.read(transcript: $0, textsBefore: $1)
    }

    /// The reason to send back the turn whose `Stop` names [transcript]
    /// and [lastMessage], or nil.
    ///
    /// The turn's last message, as `Stop` gives it, answers too: Claude Code
    /// writes it to the transcript after the hook may have read the file
    /// (2026-12-07 15:09: the answer stamped 10:09:05.325 UTC was not there
    /// when the turn was sent back at 10:09:07.621, and was a moment later).
    /// It is the text of the last entry of the model's in Claude Code's
    /// history, trimmed, none when it holds no text (Claude Code 2.1.337,
    /// `findLast(type == "assistant")`). The model's replies after the
    /// message may drop out of that history — two empty replies in a row,
    /// or thinking it wrote and then left out — and then it is a text from
    /// before the message (the third and fourth reviews of 2026-12-07). So
    /// a last message that says what the model wrote before the message in
    /// the turn, or last in the turn before, answers nothing, nor one whose
    /// texts before lie past the most read
    /// (`OwnersLastMessage.mayBeTheTextBefore`). A real answer of the same
    /// words that the transcript does not hold yet gives the hook the same
    /// input to the byte: it is sent back too, once, which costs a message
    /// where the other way costs the answer. Claude Code's stand-in for a
    /// turn with no words, «(no content)», is no answer
    /// (`HookSanitizer.saysNothing`).
    func reasonAtTurnsEnd(vendor: AgentVendor, transcript: String?, lastMessage: String? = nil) -> String? {
        let said = lastMessage.flatMap { OwnersLastMessage.says($0) ? $0 : nil }
        guard vendor == .claude, let message = unanswered(transcript: transcript, textsBefore: said != nil)
        else { return nil }
        if let said, !message.mayBeTheTextBefore(said) {
            return nil
        }
        return AgentNotices.unansweredOwner(at: time(message.at), said: message.text, in: language)
    }

    /// The owner's last message in [transcript], when it came in the middle
    /// of a turn and has had no text since.
    private func unanswered(transcript: String?, textsBefore: Bool) -> OwnersLastMessage? {
        guard let transcript, transcript.hasPrefix("/"),
              let message = read(URL(fileURLWithPath: transcript, isDirectory: false), textsBefore),
              message.midTurn, !message.answered
        else { return nil }
        return message
    }

    private func time(_ at: Date?) -> String? {
        guard let at else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: at)
    }

}
