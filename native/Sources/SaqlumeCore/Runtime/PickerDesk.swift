import Foundation

/// The pickers Claude Code sessions wait on while the picker guard holds
/// them (`PickerGuard`, route `ask_picker`): one a session, answered once,
/// a desk of questions (`QuestionDesk`).
///
/// The window answers one (`answer_picker`) and the guard prints the answers
/// for Claude Code. Otherwise it is let go unanswered, and the picker in the
/// terminal decides as it always did: when the terminal answered (the
/// picker's `PostToolUse`), the turn ended, the session asked again, or the
/// bridge that asked went away (`LiveHelperDaemon.letsThePickerGo`). See
/// `docs/records/2026-12-02-picker-in-conversation-design.md`.
typealias PickerDesk = QuestionDesk<PendingPicker>

extension PendingPicker: DeskQuestion {}

extension QuestionDesk where Question == PendingPicker {
    /// Waits for the answers to [questions], one each in their order; nil
    /// when the picker is let go unanswered or the waiting task is
    /// cancelled (`ask(_:_:askedBy:)`). [moment] is when the guard first
    /// asked.
    func ask(
        _ key: Key,
        questions: [PickerQuestion],
        askedBy pid: Int32?,
        at moment: Date,
        id: String = UUID().uuidString
    ) async -> [String]? {
        await ask(
            key,
            PendingPicker(id: id, sessionID: key.sessionID, since: moment, questions: questions),
            askedBy: pid
        )
    }

    /// The window's answers to the picker [id] of [key]; false when that
    /// picker no longer waits or the answers do not answer it.
    @discardableResult
    func answer(_ key: Key, id: String, answers: [String]) -> Bool {
        answer(key, id: id, with: answers)
    }

    /// The picker [key] waits on, if any.
    func picker(_ key: Key) -> PendingPicker? { question(key) }

    /// The picker any of [ids] of [vendor] waits on, the first found.
    func picker(vendor: AgentVendor, ids: [String?]) -> PendingPicker? {
        question(vendor: vendor, ids: ids)
    }
}
