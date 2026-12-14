import Foundation

/// The last limits of the codex subscription heard from any of its
/// conversations' files (`CodexTokenCount`), one entry for the account
/// codex signs in with: the helper reads codex's own folder alone, `~/.codex`
/// (`CodexThreadTable`), so it knows one.
///
/// Each event's limits carry the moment of the request their numbers came
/// from (`CodexTokenCount.Limits.at`), not of the line, which codex writes
/// when the turn's tools are done, minutes or hours later. So of the
/// threads' events the one of the latest request says the account's
/// numbers, taken as they are: a lower number too, as a week reset early or
/// a change of plan, from any thread; an event of a request no later than
/// the latest heard (`heardAt`) changes nothing, a repeat included. Two
/// review rounds of task 79 measured the moment of the line on the owner's
/// files of 40 days: 71 roll-backs by a thread that wrote late, which the
/// request's moment leaves none of.
///
/// A window the event does not say stays. Of a window it says, a reset
/// earlier than the one on file by more than
/// `RateLimitBook.sameWindowTolerance` is a window gone by and leaves the
/// one on file; a later one is the next window, taken whole.
///
/// `receivedAt` is the moment of the event that changed the numbers, never
/// one before the moment on file, as in Claude's book: a thread at work
/// saying the same numbers after each answer does not move it, and the bar
/// fades numbers that did not change for an hour. Kept in its file beside
/// the settings, so that a restart of the helper with no codex session
/// running shows the numbers it showed; read back, `heardAt` is that
/// moment.
struct CodexRateLimitBook: Equatable, Sendable {
    /// The account's numbers, with no `accountSlot`; none before any thread
    /// said them.
    private(set) var entry: LoginRateLimits?

    /// The moment of the latest request heard, which may be later than
    /// `receivedAt` when it repeated the numbers.
    private(set) var heardAt: Date?

    /// Whether the book holds numbers its file does not. A repeat moves
    /// `heardAt` alone and is not written: what the file keeps is the last
    /// change.
    private(set) var unsaved = false

    enum Outcome: Equatable, Sendable {
        /// The numbers became other ones, or the first.
        case changed
        /// Nothing the snapshot says moved.
        case confirmed
    }

    /// Takes the limits one thread's file last said.
    mutating func apply(_ limits: CodexTokenCount.Limits) -> Outcome {
        if let heardAt, limits.at <= heardAt { return .confirmed }
        heardAt = limits.at
        let stored = entry?.windows ?? [:]
        var merged = stored
        for (kind, incoming) in limits.windows {
            merged[kind] = Self.merged(stored[kind], incoming)
        }
        guard merged != stored || entry == nil else { return .confirmed }
        entry = LoginRateLimits(
            accountSlot: nil, windows: merged,
            receivedAt: max(entry?.receivedAt ?? limits.at, limits.at))
        unsaved = true
        return .changed
    }

    /// Takes the limits of each of the threads' files, keyed by thread, the
    /// earlier request before the later; changed when any of them changed
    /// the numbers.
    mutating func apply(_ counts: [String: CodexTokenCount]) -> Outcome {
        let heard = counts.values.compactMap(\.limits).sorted { $0.at < $1.at }
        var outcome = Outcome.confirmed
        for limits in heard where apply(limits) == .changed {
            outcome = .changed
        }
        return outcome
    }

    /// One window after the latest request said [incoming] of it: taken as
    /// it is, unless its reset is earlier than the one on file by more than
    /// the tolerance, a window gone by.
    private static func merged(_ stored: RateLimitWindow?, _ incoming: RateLimitWindow) -> RateLimitWindow {
        guard let stored,
              incoming.resetsAt.timeIntervalSince(stored.resetsAt) <= -RateLimitBook.sameWindowTolerance
        else { return incoming }
        return stored
    }

    // MARK: - The file

    private struct File: Codable {
        let fiveHour: RateLimitWindow?
        let sevenDay: RateLimitWindow?
        let receivedAt: Date
    }

    /// The book its file holds; an empty one when there is no file or it
    /// cannot be read.
    static func load(from url: URL) -> CodexRateLimitBook {
        var book = CodexRateLimitBook()
        guard let data = try? Data(contentsOf: url), data.count <= 64 * 1024,
              let file = try? coder.decoder.decode(File.self, from: data) else { return book }
        var windows: [RateLimitWindowKind: RateLimitWindow] = [:]
        windows[.fiveHour] = file.fiveHour
        windows[.sevenDay] = file.sevenDay
        guard !windows.isEmpty else { return book }
        book.entry = LoginRateLimits(accountSlot: nil, windows: windows, receivedAt: file.receivedAt)
        book.heardAt = file.receivedAt
        return book
    }

    /// Writes the book to its file, readable by the owner alone, and marks it
    /// saved. A book with nothing in it writes nothing.
    mutating func save(to url: URL) throws {
        guard let entry else {
            unsaved = false
            return
        }
        let file = File(
            fiveHour: entry.windows[.fiveHour], sevenDay: entry.windows[.sevenDay],
            receivedAt: entry.receivedAt)
        try Self.coder.encoder.encode(file).write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        unsaved = false
    }

    /// Moments as seconds, which keep a whole second of a reset exact.
    private static var coder: (encoder: JSONEncoder, decoder: JSONDecoder) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return (encoder, decoder)
    }
}
