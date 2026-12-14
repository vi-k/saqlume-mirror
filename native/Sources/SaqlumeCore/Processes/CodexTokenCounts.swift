import Foundation

/// Where the helper hears codex's counts of tokens and limits.
protocol CodexTokenCountReading: Sendable {
    /// The last counts each of [threads] wrote to its conversation's file,
    /// by thread as asked; a thread whose file is not found, or says no
    /// count yet, is left out. Asked about once a cycle, for the codex rows
    /// of the cycle: a thread not asked about is forgotten.
    func tokenCounts(of threads: [String]) -> [String: CodexTokenCount]
}

/// codex's `token_count` events read from the files of its threads, the file
/// the table of its threads names (`rollout_path`), as the owner's commands
/// are (`DarwinOwnerShellCommands`): each file read on from where the last
/// reading stopped, a file seen for the first time from its last
/// [firstLook] bytes. Of each event only the numbers are kept
/// (`CodexTokenCount`); the rest of the line, and of the conversation, goes
/// no further than the read.
///
/// The limits' moment is the start of the request their numbers came from
/// (`CodexTokenCount.Limits.at`): the later of the thread's previous
/// `token_count`, after which its next request starts, and its turn's last
/// `task_started`, the turn's first request. Both are kept from one
/// reading to the next; a `token_count` with neither before it in what was
/// read, as the first in the last megabyte, keeps the line's own moment.
///
/// The cycle asks every five seconds; a file nobody wrote since is opened
/// and found no longer, which reads nothing. codex writes the event after
/// each answer of the model, as Claude Code runs its status line after each
/// message: the numbers come no later than the cycle after that.
final class DarwinCodexTokenCounts: CodexTokenCountReading, @unchecked Sendable {
    /// The files of some codex threads; nothing when the table cannot be read.
    typealias Rollouts = @Sendable ([String]) -> [String: URL]?

    /// How much of a file's end is read the first time it is. codex writes
    /// the event after each answer of the model, so the last megabyte holds
    /// one unless the last answer wrote more than that; such a thread says
    /// its numbers again at its next answer.
    static let firstLook = DarwinOwnerShellCommands.firstLook
    /// The most read at once: a file grown more since is read from that much
    /// before its end.
    static let mostRead = DarwinOwnerShellCommands.mostRead
    /// How long a thread whose file was not found waits before it is looked
    /// for again: each look is a question to codex's table.
    static let lookAgain = DarwinOwnerShellCommands.lookAgain

    /// What marks a line worth taking apart, as codex writes it, without a
    /// space after the colon: an event of the counts, and the start of a
    /// turn.
    static let marks = [
        Array(#""type":"token_count""#.utf8),
        Array(#""type":"task_started""#.utf8),
    ]

    private let rollouts: Rollouts
    private let clock: @Sendable () -> Date
    private let lock = NSLock()
    private var places: [String: Place] = [:]
    private var missed: [String: Date] = [:]

    private struct Place {
        let url: URL
        /// Where the next reading starts; none before the first.
        var offset: UInt64?
        /// What the file said so far.
        var count = CodexTokenCount()
        /// When the thread's last `token_count` was written.
        var lastCount: Date?
        /// When the thread's last turn started.
        var lastTurn: Date?

        /// Takes one line of the file, in the file's order.
        mutating func take(_ line: CodexTokenCount.Line) {
            switch line {
            case let .turnStarted(at):
                lastTurn = at
            case let .count(said, written):
                let started = min([lastCount, lastTurn].compactMap { $0 }.max() ?? written, written)
                count.take(said.numbered(at: started))
                lastCount = written
            }
        }
    }

    init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        rollouts: Rollouts? = nil,
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        let table = CodexThreadTable(home: home)
        self.rollouts = rollouts ?? { table.rolloutPaths(of: $0) }
        self.clock = clock
    }

    func tokenCounts(of threads: [String]) -> [String: CodexTokenCount] {
        lock.withLock {
            let asked = Set(threads.map { $0.lowercased() })
            // Only the threads asked about are kept: the cycle asks about
            // its rows, so what is kept goes with them.
            places = places.filter { asked.contains($0.key) }
            missed = missed.filter { asked.contains($0.key) }
            locate(threads.filter { places[$0.lowercased()] == nil })
            var counts: [String: CodexTokenCount] = [:]
            for thread in threads {
                let key = thread.lowercased()
                guard var place = places[key] else { continue }
                guard let read = ConversationTail.markedLines(
                    place.url, from: place.offset, marks: Self.marks,
                    firstLook: Self.firstLook, mostRead: Self.mostRead
                ) else {
                    // Gone: moved, or taken by `codex delete`. Looked for again.
                    places.removeValue(forKey: key)
                    continue
                }
                place.offset = read.next
                for line in read.lines {
                    if let said = CodexTokenCount.line(line) { place.take(said) }
                }
                places[key] = place
                if place.count != CodexTokenCount() { counts[thread] = place.count }
            }
            return counts
        }
    }

    /// The files of [threads], not read yet, in one question to the table.
    /// Under the lock.
    private func locate(_ threads: [String]) {
        let now = clock()
        let looking = threads.filter { thread in
            guard let looked = missed[thread.lowercased()] else { return true }
            return now.timeIntervalSince(looked) >= Self.lookAgain
        }
        guard !looking.isEmpty else { return }
        // A table that cannot be read now is asked again next time.
        guard let found = rollouts(looking) else { return }
        for thread in looking {
            let key = thread.lowercased()
            if let url = found[thread], ConversationTail.isFile(url) {
                missed.removeValue(forKey: key)
                places[key] = Place(url: url)
            } else {
                missed[key] = now
            }
        }
    }
}
