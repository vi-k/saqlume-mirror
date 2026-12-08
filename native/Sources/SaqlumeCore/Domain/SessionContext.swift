import Foundation

/// How full a session's context is, as its Claude Code status line says it
/// (`context_window`).
///
/// `usedPercentage` is of the window before the compaction, as `/context`
/// counts it (Claude Code 2.1.336 and later); `totalInputTokens` are the
/// tokens in the context now and `contextWindowSize` the model's whole
/// window. `Codable` is for the snapshot, whose key strategy writes the
/// names as the status line spells them; the `rate_limits` route reads them
/// by hand.
struct ContextWindow: Codable, Equatable, Sendable {
    var usedPercentage: Double
    var totalInputTokens: Int
    var contextWindowSize: Int

    /// The most tokens a context or a window is taken to hold: a thousand
    /// times the largest window of 2026. A number past it is one misread.
    static let maximumTokens = 1_000_000_000
}

/// The last context each conversation's status line said, for the rows of
/// the snapshot (`AgentSession.contextWindow`).
///
/// Kept in a file beside the settings (`load(from:)`, `save(to:)`), so that
/// a helper that restarts still has the numbers: Claude Code runs the line
/// when a session does something, and an idle one says nothing until its
/// next turn. The owner's word of 2026-12-07, after a show restarted the
/// helper: «контекст показывает только у твоей сессии. в других нет». A
/// context does not change while its session idles, so the number kept is
/// the right one. Kept by conversation and not by row: the line can speak
/// before the cycle has the session's row, and the row that comes takes it
/// then. See task 94, `design.md`.
struct SessionContextBook: Equatable, Sendable {
    /// The most conversations kept; past it one with no number goes first,
    /// then the one heard from longest ago. Far more than a machine runs at
    /// once.
    static let capacity = 256

    /// How much earlier than the word kept a late one can be said. A report
    /// reaches the helper within the bridge's deadlines (150 ms to connect,
    /// 150 to write) and its queue; a word older than this is not late but
    /// the clock moved back, and is the newer one.
    static let lateness: TimeInterval = 10

    /// How long after the last word heard a conversation's file may still be
    /// written by the same turn: Claude Code appends the lines that end a
    /// turn — its hooks' words, the turn's length — after the line it last
    /// ran. A file written later than this did something the helper did not
    /// hear of. See `forget(outrunBy:)`.
    static let turnTail: TimeInterval = 60

    private struct Key: Hashable, Sendable {
        let vendor: AgentVendor
        let sessionID: String

        init(vendor: AgentVendor, sessionID: String) {
            self.vendor = vendor
            // Ids are compared without case, as the rows' are.
            self.sessionID = sessionID.lowercased()
        }
    }

    private struct Entry: Equatable, Sendable {
        /// None once the line said it has no number: after `/compact`,
        /// whose conversation has had no answer since.
        var window: ContextWindow?
        var heardAt: Date
    }

    private var entries: [Key: Entry] = [:]

    /// Whether the book holds what its file does not yet: a word taken — a
    /// number, a none, or the same number heard later — or a conversation
    /// let go since the last `save(to:)`. The moment goes to the file too:
    /// the rule of the late word and `forget(outrunBy:)` read it.
    private(set) var unsaved = false

    /// How many conversations are kept.
    var count: Int { entries.count }

    /// Takes what a conversation's line said at `moment` — its numbers, or
    /// `nil` for none — and says whether that changed what is kept for it.
    /// A word said before the one kept, within `lateness`, changes nothing:
    /// reports come on connections of their own, and a late one is not the
    /// newer. A `nil` is kept for a conversation never heard of too, so that
    /// a number said before it and come late stays out; it changes nothing
    /// shown.
    @discardableResult
    mutating func apply(_ window: ContextWindow?, vendor: AgentVendor, sessionID: String, at moment: Date) -> Bool {
        let key = Key(vendor: vendor, sessionID: sessionID)
        if let kept = entries[key], kept.heardAt > moment,
           kept.heardAt.timeIntervalSince(moment) <= Self.lateness {
            return false
        }
        let changed = entries[key]?.window != window
        entries[key] = Entry(window: window, heardAt: moment)
        unsaved = true
        if entries.count > Self.capacity, let gone = evicted(keeping: key) {
            entries[gone] = nil
            unsaved = true
            if gone == key { return false }
        }
        return changed
    }

    /// The conversation that goes when the book is past its size: of those
    /// with no number but the one just heard, then of all, the one heard
    /// from longest ago. The none just heard stays: it is what keeps a late
    /// number out.
    private func evicted(keeping heard: Key) -> Key? {
        let blank = entries.filter { $0.value.window == nil && $0.key != heard }
        return (blank.isEmpty ? entries : blank).min(by: { $0.value.heardAt < $1.value.heardAt })?.key
    }

    /// The context of the first of `ids` the book has heard of, for a row
    /// that goes by several; none when the line last said it has none.
    func window(vendor: AgentVendor, ids: [String?]) -> ContextWindow? {
        for case let id? in ids {
            if let entry = entries[Key(vendor: vendor, sessionID: id)] { return entry.window }
        }
        return nil
    }

    // MARK: - The file

    private struct Record: Codable {
        let vendor: AgentVendor
        let sessionID: String
        let window: ContextWindow?
        let heardAt: Date
    }

    private struct File: Codable {
        let conversations: [Record]
    }

    /// Lets go of each conversation of Claude Code whose file was written
    /// more than `turnTail` after the word kept: it did something while the
    /// helper was not listening — a `/compact` whose none never reached it —
    /// and its number may be one it no longer has. It shows none until its
    /// line speaks again, as before the book was kept on disk. Read at the
    /// start, before any word of this helper. Task 94, the fourth review
    /// round.
    mutating func forget(outrunBy lastWritten: ([String]) -> [String: Date]) {
        let claude = entries.keys.filter { $0.vendor == .claude }
        guard !claude.isEmpty else { return }
        let written = lastWritten(claude.map(\.sessionID))
        for key in claude {
            guard let entry = entries[key], let moment = written[key.sessionID],
                  moment.timeIntervalSince(entry.heardAt) > Self.turnTail else { continue }
            entries[key] = nil
            unsaved = true
        }
    }

    /// The book its file holds; an empty one when there is no file or it
    /// cannot be read. A conversation with numbers no line says is left out,
    /// and of more than `capacity` the ones heard from last are kept.
    static func load(from url: URL) -> SessionContextBook {
        var book = SessionContextBook()
        guard let data = try? Data(contentsOf: url), data.count <= 1024 * 1024,
              let file = try? decoder.decode(File.self, from: data) else { return book }
        let kept = file.conversations
            .filter { !$0.sessionID.isEmpty && $0.window.map(isSayable) != false }
            .sorted { $0.heardAt > $1.heardAt }
            .prefix(capacity)
        for record in kept {
            let key = Key(vendor: record.vendor, sessionID: record.sessionID)
            if book.entries[key] == nil {
                book.entries[key] = Entry(window: record.window, heardAt: record.heardAt)
            }
        }
        return book
    }

    /// Writes the book to its file, readable by the owner alone, and marks it
    /// saved.
    mutating func save(to url: URL) throws {
        let records = entries
            .map { Record(vendor: $0.key.vendor, sessionID: $0.key.sessionID, window: $0.value.window, heardAt: $0.value.heardAt) }
            .sorted { ($0.heardAt, $0.sessionID) > ($1.heardAt, $1.sessionID) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        try encoder.encode(File(conversations: records)).write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        unsaved = false
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }

    /// Numbers the bridge can say (`StatusLineBridge`): a share of 0 to
    /// 100, some tokens — none is no number, sent as `"context": null` — and
    /// a window, within `ContextWindow.maximumTokens`.
    private static func isSayable(_ window: ContextWindow) -> Bool {
        (0...100).contains(window.usedPercentage)
            && (1...ContextWindow.maximumTokens).contains(window.totalInputTokens)
            && (1...ContextWindow.maximumTokens).contains(window.contextWindowSize)
    }
}
