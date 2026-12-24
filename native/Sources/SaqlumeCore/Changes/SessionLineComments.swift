import Foundation

/// Where the owner's comments on the lines a session changed lie: the folder
/// of the session's record in the store (task 453).
struct SessionCommentPlace: Equatable, Sendable {
    /// The session by its name in the store, and the name of its record.
    let session: String
    let record: String
    let folder: String

    /// The place of the record of [session] at [desk]; nil when it has none.
    init?(_ session: String, _ desk: SessionChangeDesk) {
        guard let record = desk.load(session)?.id else { return nil }
        self.session = session
        self.record = record
        folder = desk.store(session).folder
    }
}

/// Why nothing was done with the comments on a session's changes. The codes
/// the comments on a task's changes have too are the same.
enum SessionCommentRefusal: Error, Equatable, HelperRouteFailure, DiagnosticallyNameable {
    /// The changes are no longer kept, or begun anew.
    case gone
    case unread
    case noSuch(comment: Int?)
    case unsaid(comment: Int)
    case tooMany(fits: Int)
    /// A session answered with neither `task` nor `changes`.
    case unnamed
    case notYours(record: String)

    var routeFailureCode: String {
        switch self {
        case .gone: "session_changes_gone"
        case .unread: "tracker_line_comments_unread"
        case .noSuch: "tracker_no_comment"
        case .unsaid: "tracker_comment_answer_unsaid"
        case .tooMany: "tracker_too_many_comments"
        case .unnamed: "changes_unnamed"
        case .notYours: "changes_not_yours"
        }
    }

    var routeFailureMessage: String {
        let list = "answer_comments with an empty answers alone names those that wait."
        return switch self {
        case .gone: "The changes these comments are on are no longer kept. Nothing was written."
        case .unread:
            "The comments on the changes of this session cannot be read: \(TrackerLineComments.file) is broken or "
                + "written by a later Saqlume. Nothing was written."
        case let .noSuch(comment):
            "There is no comment \(comment.map(String.init) ?? "with this number") on these changes: " + list
                + " Nothing was written."
        case let .unsaid(comment):
            "Say in text why comment \(comment) is not done: the owner reads it under the comment. Nothing was written."
        case let .tooMany(fits):
            "Too many comments on the changes of a session at once: the first \(fits) fit. Send them, then the rest."
        case .unnamed:
            "Say whose comments these answer: task, a number, or changes, the name of your changes the owner's packet "
                + "has in its first line. " + list
        case let .notYours(record):
            "There are no changes \(record) of this session's: " + list
        }
    }

    var diagnosticReason: String { routeFailureCode }
}

/// Keeps the owner's comments on the lines sessions changed, one after
/// another: `line-comments.json` beside the record, of the same form as a
/// task's.
actor SessionCommentDesk {
    /// The longest text of a packet, in bytes: it is typed into a console.
    static let longestText = 60 * 1024

    struct Sent: Equatable, Sendable {
        let packet: TrackerLineComments.Packet
        /// What the session is told, whole.
        let text: String
        let count: Int
    }

    nonisolated func read(_ place: SessionCommentPlace) throws -> TrackerLineComments {
        do {
            return try TrackerLineComments.read(in: place.folder) ?? TrackerLineComments()
        } catch { throw SessionCommentRefusal.unread }
    }

    private func write(_ comments: TrackerLineComments, _ place: SessionCommentPlace) throws {
        // Forgotten meanwhile, its folder does not come back.
        guard FileManager.default.fileExists(atPath: place.folder + "/changes.json") else {
            throw SessionCommentRefusal.gone
        }
        try comments.data().write(to: URL(fileURLWithPath: place.folder + "/" + TrackerLineComments.file), options: .atomic)
    }

    /// Takes in the owner's [packet] for the session's [process]. One here
    /// already, by its `id`, is a send again of one whose answer was lost:
    /// nothing is written.
    func send(
        _ packet: TrackerLinePacket, to place: SessionCommentPlace, process: ProcessIdentity?, at: Int
    ) throws -> Sent {
        let before = try read(place)
        if let known = before.packet(packet.id) { return Self.sent(known, in: before, of: place.record) }
        var comments = before
        guard let taken = comments.add(packet, at: at, stage: nil, returned: false) else {
            throw SessionCommentRefusal.noSuch(comment: nil)
        }
        guard Self.fits(comments, taken, of: place.record) else {
            throw SessionCommentRefusal.tooMany(fits: Self.fitting(packet, over: before, of: place.record))
        }
        comments.packets[comments.packets.count - 1].process = process
        try write(comments, place)
        return Self.sent(comments.packets[comments.packets.count - 1], in: comments, of: place.record)
    }

    /// Takes a session's answers in; gives the comments as they are then. A
    /// packet it answers has reached it, whatever was heard of that.
    func answer(
        _ answers: [TrackerCommentAnswer], in place: SessionCommentPlace, by: String, at: Int
    ) throws -> TrackerLineComments {
        if let unsaid = answers.first(where: { !$0.fixed && $0.text.isEmpty }) {
            throw SessionCommentRefusal.unsaid(comment: unsaid.comment)
        }
        let before = try read(place)
        var comments = before
        if let unknown = comments.answer(answers, at: at, by: by) { throw SessionCommentRefusal.noSuch(comment: unknown) }
        for index in comments.packets.indices where comments.packets[index].delivered == nil {
            guard comments.isAnswered(packet: comments.packets[index].number, by: answers) else { continue }
            comments.packets[index].delivered = at
            comments.packets[index].notice = nil
        }
        if comments != before { try write(comments, place) }
        return comments
    }

    func close(_ comment: Int, closed: Bool, in place: SessionCommentPlace) throws -> TrackerLineComments {
        var comments = try read(place)
        guard let index = comments.comments.firstIndex(where: { $0.number == comment }) else {
            throw SessionCommentRefusal.noSuch(comment: comment)
        }
        if comments.comments[index].closed != closed {
            comments.comments[index].closed = closed
            try write(comments, place)
        }
        return comments
    }

    /// Changes packet [number] by [change]; false when it is not there or
    /// stays as it was.
    @discardableResult
    func change(
        _ number: Int, in place: SessionCommentPlace, _ change: @Sendable (inout TrackerLineComments.Packet) -> Void
    ) -> Bool {
        guard var comments = try? read(place), let index = comments.packets.firstIndex(where: { $0.number == number })
        else { return false }
        let before = comments.packets[index]
        change(&comments.packets[index])
        guard comments.packets[index] != before else { return false }
        return (try? write(comments, place)) != nil
    }

    // MARK: Words

    private static func sent(
        _ packet: TrackerLineComments.Packet, in comments: TrackerLineComments, of record: String
    ) -> Sent {
        Sent(
            packet: packet, text: text(of: packet.number, in: comments, record: record),
            count: comments.said(in: packet.number).count)
    }

    /// What the session is told of packet [number]. It begins as every line
    /// of the window's does: it is no message of the owner's and accepts
    /// nothing.
    static func text(of number: Int, in comments: TrackerLineComments, record: String) -> String {
        let count = comments.said(in: number).count
        return comments.entry(
            of: number,
            head: "Saqlume: the owner sent \(count == 1 ? "1 comment" : "\(count) comments") on your changes \(record), "
                + "packet \(number). Answer \(count == 1 ? "it" : "each") with answer_comments.")
    }

    /// What a session that did not get the packet itself is told of it.
    static func note(of number: Int, count: Int, record: String) -> String {
        "Saqlume: the owner sent you \(count == 1 ? "1 comment" : "\(count) comments") on your changes \(record), "
            + "packet \(number). Read \(count == 1 ? "it" : "them") with answer_comments, answers empty and nothing "
            + "else, and answer \(count == 1 ? "it" : "each") with the same tool."
    }

    private static func fits(
        _ comments: TrackerLineComments, _ packet: TrackerLineComments.Packet, of record: String
    ) -> Bool {
        text(of: packet.number, in: comments, record: record).utf8.count <= longestText
    }

    /// How many of the first comments of [packet] make a text that fits.
    private static func fitting(_ packet: TrackerLinePacket, over before: TrackerLineComments, of record: String) -> Int {
        packet.fitting { part in
            var comments = before
            return comments.add(part, at: 0, stage: nil, returned: false).map { fits(comments, $0, of: record) } ?? false
        }
    }
}
