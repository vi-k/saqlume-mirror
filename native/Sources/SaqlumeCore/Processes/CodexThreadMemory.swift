import Foundation

/// What the helper reads about a codex thread that no row carries any more.
/// Named as a seam so that a case does not read the codex of whoever runs it.
protocol CodexThreadFactsReading: Sendable {
    /// Where each thread works, whether it is archived and when it was last
    /// written; a thread codex has no row for is left out. Nothing when
    /// codex's table cannot be read.
    func facts(of threads: [String]) -> [String: CodexThreadTable.Facts]?

    /// The rows of some threads, for the parent a subagent names; a thread
    /// codex has no row for is left out. Nothing when the table cannot be read.
    func records(of threads: [String]) -> [String: CodexThreadTable.Record]?

    /// The name the owner gave the thread, from codex's index.
    func name(of thread: String) -> String?
}

/// The owner's codex, read from `~/.codex`: the state table for the facts and
/// the session index for the name, the same two files the rows read.
struct DarwinCodexThreadFacts: CodexThreadFactsReading {
    private let table: CodexThreadTable
    private let names: CodexSessionNameReader

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        table = CodexThreadTable(home: home)
        names = CodexSessionNameReader(home: home)
    }

    func facts(of threads: [String]) -> [String: CodexThreadTable.Facts]? {
        table.facts(of: threads)
    }

    func records(of threads: [String]) -> [String: CodexThreadTable.Record]? {
        table.records(of: threads)
    }

    func name(of thread: String) -> String? {
        names.name(ofSession: thread, vendor: .codex)
    }
}

/// The codex conversations the panel has shown as rows, kept so that a thread
/// codex's server let go stays in the panel as a grey row, as a background job
/// of Claude Code does when its supervisor takes the process away. The
/// owner's word of 2026-10-23, 00:44: «она должна остаться серым выгруженным
/// рядом как у Claude».
///
/// codex says nothing of which threads were the owner's work: its table holds
/// every thread it ever ran, two thousand on the owner's machine, and two
/// hundred of them interactive. What the panel showed is what the owner
/// worked in, so that is what is remembered: a thread a window showed, or a
/// thread a row stood for after its window went. A thread the helper never
/// saw as a row never stands grey.
///
/// A thread is unloaded when no row carries it two cycles running, as a job of
/// Claude Code is (`UnloadedJobWatch`): a window can be late to be told
/// apart. It is forgotten when codex has no row for it — `codex delete`, the
/// bin on its row — or has it archived, which takes it out of codex's own list
/// too. A table that cannot be read changes nothing: the last answer stands.
struct CodexThreadMemory: Sendable {
    struct Remembered: Codable, Equatable, Sendable {
        let id: String
        /// The last time a row carried it, written at most once a day.
        let seenAt: Date
    }

    /// A thread no row carries, with what codex says of it now.
    struct Unloaded: Equatable, Sendable {
        let id: String
        let facts: CodexThreadTable.Facts
    }

    /// As many as the panel shows of Claude Code's unloaded jobs.
    static let limit = 256
    static let touchAfter: TimeInterval = 86_400

    private(set) var threads: [Remembered]
    var pace = WatchPace()
    private var uncarriedFor: [String: Int] = [:]
    private var lastFacts: [String: CodexThreadTable.Facts] = [:]

    init(threads: [Remembered] = []) {
        self.threads = threads
    }

    /// One cycle: [carried] are the threads the rows carry now, and
    /// [conversations] every conversation a live row carries, which keeps a
    /// thread from standing grey beside its own row. Says which remembered
    /// threads stand unloaded, and whether the list changed and is to be
    /// written.
    mutating func cycle(
        carried: Set<String>,
        conversations: Set<String>,
        now: Date,
        facts read: ([String]) -> [String: CodexThreadTable.Facts]?
    ) -> (unloaded: [Unloaded], changed: Bool) {
        let asked = ask(carried: carried, conversations: conversations, now: now)
        let answered = settle(asked.candidates, read: asked.candidates.isEmpty ? nil : read(asked.candidates))
        return (answered.unloaded, asked.changed || answered.changed)
    }

    /// The first half of `cycle`: takes in what the rows carry and says which
    /// threads codex's table is to be asked about. The two halves are apart so
    /// that the table is read between them off the helper's actor: it lists
    /// `~/.codex` and opens a database, once 0.76 s on 2026-11-18 while every
    /// route waited.
    mutating func ask(
        carried: Set<String>,
        conversations: Set<String>,
        now: Date
    ) -> (candidates: [String], changed: Bool) {
        var changed = false
        let known = Set(threads.map(\.id))
        threads = threads.map { entry in
            guard carried.contains(entry.id), now.timeIntervalSince(entry.seenAt) >= Self.touchAfter
            else { return entry }
            changed = true
            return Remembered(id: entry.id, seenAt: now)
        }
        for thread in carried.sorted() where !known.contains(thread) && OwnSessionKey.isThread(thread) {
            threads.append(Remembered(id: thread, seenAt: now))
            changed = true
        }
        if threads.count > Self.limit {
            let kept = Set(threads.indices.sorted { threads[$0].seenAt > threads[$1].seenAt }.prefix(Self.limit))
            threads = threads.indices.filter(kept.contains).map { threads[$0] }
        }

        let uncarried = Set(threads.map(\.id)).subtracting(carried).subtracting(conversations)
        let left = pace.gone(uncarried, counted: &uncarriedFor)
        return (threads.map(\.id).filter(left.contains), changed)
    }

    /// The second half: what the table said of [candidates], `nil` when it
    /// could not be read, made into the threads that stand unloaded.
    mutating func settle(
        _ candidates: [String],
        read fresh: [String: CodexThreadTable.Facts]?
    ) -> (unloaded: [Unloaded], changed: Bool) {
        guard !candidates.isEmpty else {
            lastFacts = [:]
            return ([], false)
        }
        var changed = false
        let answer: [String: CodexThreadTable.Facts]
        if let fresh {
            answer = fresh
            let gone = Set(candidates.filter { fresh[$0]?.archived ?? true })
            if !gone.isEmpty {
                threads.removeAll { gone.contains($0.id) }
                changed = true
            }
            lastFacts = fresh.filter { !$0.value.archived }
        } else {
            answer = lastFacts
        }
        let unloaded = candidates.compactMap { id -> Unloaded? in
            guard let facts = answer[id], !facts.archived else { return nil }
            return Unloaded(id: id, facts: facts)
        }
        return (unloaded, changed)
    }

    /// The list as the file keeps it.
    private struct File: Codable {
        let threads: [Remembered]
    }

    /// The list written before, or nothing when there is no file or it is not
    /// one this build reads: then the panel starts remembering afresh.
    static func load(from url: URL) -> [Remembered] {
        guard let data = try? Data(contentsOf: url), data.count <= 1024 * 1024,
              let file = try? JSONDecoder().decode(File.self, from: data) else { return [] }
        return Array(file.threads.filter { OwnSessionKey.isThread($0.id) }.prefix(limit))
    }

    func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(File(threads: threads)).write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
