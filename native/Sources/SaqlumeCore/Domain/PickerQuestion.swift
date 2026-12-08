import Foundation

/// One question of Claude Code's picker (`AskUserQuestion`), as the picker
/// guard read it off the hook (`PickerGuard`) and the window shows it in a
/// session's conversation. See
/// `docs/records/2026-12-02-picker-in-conversation-design.md`.
struct PickerQuestion: Codable, Equatable, Sendable {
    /// The question whole, its lines as the agent broke them.
    let question: String
    /// Its short name, the chip over it in the picker; none when the agent
    /// gave none.
    let header: String?
    let options: [PickerOption]
    /// Whether more than one option may be picked; the answer then names
    /// them joined by ", ", as the picker itself answers.
    let multiSelect: Bool

    /// The most questions one picker may carry here: Claude Code asks at
    /// most four.
    static let most = 8

    /// The most options a question may carry here.
    static let mostOptions = 8

    /// The longest a question or an option's description is kept, in
    /// characters.
    static let longestText = 2000

    /// The longest a header or an option's label is kept, in characters.
    static let longestName = 300
}

/// An option of a [PickerQuestion]: what the answer says when it is picked,
/// and what the picker writes under it.
struct PickerOption: Codable, Equatable, Sendable {
    let label: String
    let description: String?
}

/// The picker a session waits on while the picker guard holds it
/// (`PickerDesk`): its own id, which the window's answer names, the session
/// that asked as its agent names it, when it was asked, and its questions.
struct PendingPicker: Codable, Equatable, Sendable {
    let id: String
    let sessionID: String
    let since: Date
    let questions: [PickerQuestion]

    /// Whether [answers] answer this picker: one each question, in its
    /// order, none empty, none longer than `PickerQuestion.longestText`.
    func isAnswered(by answers: [String]) -> Bool {
        answers.count == questions.count && answers.allSatisfy {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && $0.count <= PickerQuestion.longestText
        }
    }
}
