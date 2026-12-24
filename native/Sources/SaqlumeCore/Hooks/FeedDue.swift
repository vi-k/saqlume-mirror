import Foundation

/// What a session owes the feeds of the tracker at the end of a turn (task
/// 447): the feed no longer shows the owner's words to its console, and the
/// history of the work is what the session itself writes. The helper leaves
/// it as a notice of `LeaseNoticeBox.feedDueFolder`, and `SummaryStopGuard`
/// sends the turn back for it once.
enum FeedDue: Equatable, Sendable {
    /// The owner said something to the session at work on an item: if it
    /// changed the work, the item's feed is to say so. Any write of the
    /// session's into the tracker pays it.
    case words

    /// The session read what the owner sent it from the feed of this item,
    /// «task 12», and is to answer there. Its entry in that feed pays it.
    case answer(String)

    /// The session read the owner's comments on its changes, the name of
    /// their record, and is to answer each (task 453).
    case comments(String)

    /// The debt as a notice says it.
    var notice: String {
        switch self {
        case .words: "words"
        case let .answer(item): "answer \(item)"
        case let .comments(record): "comments \(record)"
        }
    }

    /// The debts the notices of a box, taken together, say; what is none is
    /// passed over.
    static func read(_ notices: String) -> [FeedDue] {
        notices.split(whereSeparator: \.isNewline).compactMap { line in
            if line == "words" { return .words }
            if line.hasPrefix("comments ") { return .comments(String(line.dropFirst("comments ".count))) }
            return line.hasPrefix("answer ") ? .answer(String(line.dropFirst("answer ".count))) : nil
        }
    }
}
