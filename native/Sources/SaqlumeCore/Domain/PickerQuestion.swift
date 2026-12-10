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

    /// The longest an answer of the owner's may be, in characters: his own
    /// words, as long as `longestText`, after every option of a question
    /// of several choices, joined by «, » as the card joins them. «все
    /// варианты стираются, когда я пишу свой вариант. так не должно быть»
    /// (the owner, 2026-12-10): of several choices his words go beside
    /// the options marked, and an answer of them all is his too.
    static let longestAnswer = longestText + mostOptions * (longestName + ", ".count)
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
    /// order, none empty, none longer than `PickerQuestion.longestAnswer`.
    /// A question left unanswered is `nil`, any of them or all: the owner's
    /// «Submit» sends so, as the terminal's does, «кнопка отправки ...
    /// должна быть активна и должна отправлять» (the owner, 2026-12-10).
    func isAnswered(by answers: [String?]) -> Bool {
        answers.count == questions.count && answers.allSatisfy { answer in
            answer.map {
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && $0.count <= PickerQuestion.longestAnswer
            } ?? true
        }
    }

    /// Whether [reply] settles this picker: answers that answer it, or the
    /// owner's refusal, which settles any.
    func isAnswered(by reply: PickerReply) -> Bool {
        switch reply {
        case let .answers(answers): isAnswered(by: answers)
        case .declined: true
        }
    }
}

/// What the window settles a picker with on the desk (`PickerDesk`): the
/// owner's answers, one a question, `nil` for one he left unanswered, or
/// his Esc in the window's card
/// (`decline_picker`), the question taken back from the session as Esc in
/// the terminal takes it. The first of them, or of the terminal's own
/// answer, wins. The owner's task 209, 2026-12-08: Esc in the picker
/// «снимает вопрос в самой сессии».
enum PickerReply: Equatable, Sendable {
    case answers([String?])
    case declined
}
