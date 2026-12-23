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
/// running shows the numbers it showed; read back, `heardAt` is the last
/// moment they were known to be right (`LoginRateLimits.checkedAt`).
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
        /// The same numbers, known to be right at a later moment.
        case checked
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
        guard merged != stored || entry == nil else {
            // A window gone by, left out above, says nothing of the one on file.
            guard limits.windows.allSatisfy({ merged[$0.key] == $0.value }), entry?.check(at: limits.at) == true
            else { return .confirmed }
            unsaved = true
            return .checked
        }
        entry = LoginRateLimits(
            accountSlot: nil, windows: merged,
            receivedAt: max(entry?.receivedAt ?? limits.at, limits.at),
            checkedAt: max(entry?.checkedAt ?? limits.at, limits.at), polled: entry?.polled)
        unsaved = true
        return .changed
    }

    /// Takes a poll's answer (task 385), asked at `polled.at`: one more
    /// request heard, whose windows are the account's as they are. A thread's
    /// request later than it has the newer windows, and the answer gives only
    /// what a thread does not say.
    mutating func apply(poll windows: [RateLimitWindowKind: RateLimitWindow], polled: PolledLimits) -> Outcome {
        unsaved = true
        if let heardAt, heardAt > polled.at, entry != nil {
            entry?.polled = polled
            return .checked
        }
        heardAt = polled.at
        let changed = entry?.windows != windows
        entry = LoginRateLimits(
            accountSlot: nil, windows: windows,
            receivedAt: changed ? polled.at : entry?.receivedAt ?? polled.at,
            checkedAt: polled.at, polled: polled)
        return changed ? .changed : .checked
    }

    /// Takes the limits of each of the threads' files, keyed by thread, the
    /// earlier request before the later; changed when any of them changed
    /// the numbers.
    mutating func apply(_ counts: [String: CodexTokenCount]) -> Outcome {
        let heard = counts.values.compactMap(\.limits).sorted { $0.at < $1.at }
        var outcome = Outcome.confirmed
        for limits in heard {
            switch apply(limits) {
            case .changed: outcome = .changed
            case .checked: if outcome == .confirmed { outcome = .checked }
            case .confirmed: break
            }
        }
        return outcome
    }

    /// One window after the latest request said [incoming] of it: taken as
    /// it is, unless its reset is earlier than the one on file by more than
    /// the tolerance, a window gone by.
    private static func merged(_ stored: RateLimitWindow?, _ incoming: RateLimitWindow) -> RateLimitWindow {
        guard let stored, let known = stored.resetsAt, let next = incoming.resetsAt,
              next.timeIntervalSince(known) <= -RateLimitBook.sameWindowTolerance
        else { return incoming }
        return stored
    }

    // MARK: - The file

    private struct File: Codable {
        let fiveHour: RateLimitWindow?
        let sevenDay: RateLimitWindow?
        let receivedAt: Date
        /// Absent from a file an older helper wrote.
        let checkedAt: Date?
        let polled: PolledLimits?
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
        guard !windows.isEmpty || file.polled != nil else { return book }
        let entry = LoginRateLimits(
            accountSlot: nil, windows: windows, receivedAt: file.receivedAt,
            checkedAt: file.checkedAt, polled: file.polled)
        book.entry = entry
        // The last check, not the last change: a poll that only confirmed the
        // numbers still holds off an event of an earlier request, which codex
        // may write hours late.
        book.heardAt = max(entry.receivedAt, entry.checkedAt)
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
            receivedAt: entry.receivedAt, checkedAt: entry.checkedAt, polled: entry.polled)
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
