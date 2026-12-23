import Foundation

/// What each Claude Code session's status line last said of its login's
/// limits, to tell a session's new answer from its idle repeat
/// (`RateLimitBook.apply`).
///
/// A status line says the numbers of its process's last answer, after every
/// answer and on its interval: an idle session says the same ones over and
/// over. A session whose numbers or context differ from its own last ones
/// has had a new answer, and its numbers are the login's now: a lower one
/// too, and a window it no longer says is one the login has no more. A
/// change of plan put c2's week from 98% to 0% with its reset where it was
/// and took its five-hour window away: «сбросились лимиты c2, но в статус
/// баре так и висит 98%», «я сменил тариф, и сейчас у меня нет 5-часового
/// лимита, а в статус баре он стоит» (the owner, 2026-12-10, task 262).
/// The repeat of an idle session says nothing new and is left out, or its
/// 98% would come back.
///
/// The context tells a new answer whose limits did not move: it changes with
/// every answer, and the week at 0% may stay there for hours.
///
/// Kept in a file beside the settings (`load(from:)`, `save(to:)`): every
/// show restarts the helper, and each idle session's first word after it
/// would otherwise be a session never heard of, merged as one
/// (`Hearing.first`).
struct SessionLimitsBook: Equatable, Sendable {
    /// The most sessions kept; past it the one heard from longest ago goes.
    /// Far more than a machine runs at once.
    static let capacity = 256

    /// How much earlier than the word kept a late one can be said, as
    /// `SessionContextBook.lateness` says it: a word older than this is not
    /// late but the clock moved back, and is the newer one.
    static let lateness: TimeInterval = SessionContextBook.lateness

    /// What a session's report is, against what it said before.
    enum Hearing: Equatable, Sendable {
        /// A session not heard of, or heard of under another login: whether
        /// its numbers are new or old is unknown. The book merges them as it
        /// always has, the larger number of a window winning.
        case first
        /// The session's windows changed since its last word: a number, a
        /// window it had none of come, or one it had dropped before its reset
        /// passed. A new answer's numbers: the book takes them as they are,
        /// and the windows it does not say are gone.
        case fresh
        /// Only the session's context changed: an answer went on, whose
        /// numbers are the ones of its start (`RateLimitBook.Source`).
        case freshContext
        /// The session's own numbers and context again, a window dropped once
        /// its reset passed aside — Claude Code drops such a window — or a
        /// report said before the last one heard and come late. It says
        /// nothing the book has not heard.
        case repeated
    }

    private struct Entry: Equatable, Sendable {
        var accountSlot: String?
        var windows: [RateLimitWindowKind: RateLimitWindow]
        var context: ContextWindow?
        var heardAt: Date
    }

    /// By the session's id in lower case: ids are compared without case, as
    /// the rows' are.
    private var entries: [String: Entry] = [:]

    /// Whether the book holds what its file does not yet.
    private(set) var unsaved = false

    /// How many sessions are kept.
    var count: Int { entries.count }

    /// Takes what `sessionID`'s status line said at `moment` of the limits of
    /// `accountSlot` — the windows it said, none when it said none, and its
    /// context, none when it said none — and says what it is (`Hearing`). A
    /// report with no windows is kept as well: a session before its first
    /// answer says none, and its first numbers are then a new answer's.
    mutating func hear(
        _ windows: [RateLimitWindowKind: RateLimitWindow],
        context: ContextWindow?,
        sessionID: String,
        accountSlot: String?,
        at moment: Date
    ) -> Hearing {
        let key = sessionID.lowercased()
        let kept = entries[key]
        if let kept, kept.accountSlot == accountSlot, kept.heardAt > moment,
           kept.heardAt.timeIntervalSince(moment) <= Self.lateness {
            return .repeated
        }
        entries[key] = Entry(accountSlot: accountSlot, windows: windows, context: context, heardAt: moment)
        unsaved = true
        if entries.count > Self.capacity,
           let gone = entries.filter({ $0.key != key }).min(by: { $0.value.heardAt < $1.value.heardAt })?.key {
            entries[gone] = nil
        }
        guard let kept, kept.accountSlot == accountSlot else { return .first }
        let windowsChanged = RateLimitWindowKind.allCases.contains { kind in
            switch (kept.windows[kind], windows[kind]) {
            case let (before, now?): before != now
            case let (before?, nil): !before.isOver(at: moment)
            case (nil, nil): false
            }
        }
        if windowsChanged { return .fresh }
        return context != nil && context != kept.context ? .freshContext : .repeated
    }

    // MARK: - The file

    private struct Record: Codable {
        let sessionID: String
        let accountSlot: String?
        let fiveHour: RateLimitWindow?
        let sevenDay: RateLimitWindow?
        let context: ContextWindow?
        let heardAt: Date
    }

    private struct File: Codable {
        let sessions: [Record]
    }

    /// The book its file holds; an empty one when there is no file or it
    /// cannot be read. Of more than `capacity` sessions the ones heard from
    /// last are kept.
    static func load(from url: URL) -> SessionLimitsBook {
        var book = SessionLimitsBook()
        guard let data = try? Data(contentsOf: url), data.count <= 1024 * 1024,
              let file = try? coder.decoder.decode(File.self, from: data) else { return book }
        let kept = file.sessions
            .filter { !$0.sessionID.isEmpty }
            .sorted { $0.heardAt > $1.heardAt }
            .prefix(capacity)
        for record in kept {
            let key = record.sessionID.lowercased()
            guard book.entries[key] == nil else { continue }
            var windows: [RateLimitWindowKind: RateLimitWindow] = [:]
            windows[.fiveHour] = record.fiveHour
            windows[.sevenDay] = record.sevenDay
            book.entries[key] = Entry(
                accountSlot: record.accountSlot, windows: windows, context: record.context,
                heardAt: record.heardAt)
        }
        return book
    }

    /// Writes the book to its file, readable by the owner alone, and marks it
    /// saved.
    mutating func save(to url: URL) throws {
        let records = entries
            .map {
                Record(
                    sessionID: $0.key, accountSlot: $0.value.accountSlot,
                    fiveHour: $0.value.windows[.fiveHour], sevenDay: $0.value.windows[.sevenDay],
                    context: $0.value.context, heardAt: $0.value.heardAt)
            }
            .sorted { ($0.heardAt, $0.sessionID) > ($1.heardAt, $1.sessionID) }
        try Self.coder.encoder.encode(File(sessions: records)).write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        unsaved = false
    }

    /// Moments as seconds, which keep a whole second of a reset exact: a
    /// repeat is told by equality.
    private static var coder: (encoder: JSONEncoder, decoder: JSONDecoder) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return (encoder, decoder)
    }
}
