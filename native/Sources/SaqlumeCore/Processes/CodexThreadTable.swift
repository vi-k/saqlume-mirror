#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import SQLite3

/// Where a codex thread was started and whether the owner started it, read from
/// the table codex keeps of its threads.
///
/// A window onto codex's shared server holds no thread of its own, and until
/// its first turn nothing it sends says which thread it shows. codex's state
/// database does know: `~/.codex/state_<N>.sqlite`, table `threads`, has a row
/// for a thread from the second it is started — before any turn — with the
/// directory it was started in and where it came from. Measured on the owner's
/// machine 2026-09-27 against codex 0.157.1; the design record is
/// `docs/records/2026-09-27-a-codex-session-behind-the-shared-server-design.md`.
///
/// Three columns and nothing else: the identifier, the directory and the
/// origin. The same row carries the title and the owner's first message, and
/// those are exactly what must not be read. The database belongs to codex and
/// is read as such — read-only, one lookup by primary key, nothing left beside
/// it, and no answer rather than a wait when it is busy.
final class CodexThreadTable: @unchecked Sendable {
    /// What one row says about a thread.
    struct Record: Equatable, Sendable {
        let cwd: String
        /// Started by the owner rather than by an agent: a subagent and a
        /// guardian review carry an object for their origin —
        /// `{"subagent":…}` — and the directory of their parent, and are no
        /// window's thread.
        let isTopLevel: Bool
        /// The thread that spawned this one, for a subagent
        /// (`source.subagent.thread_spawn.parent_thread_id`); nil for any
        /// other origin, a guardian review and an unreadable one included.
        let parent: String?

        init(cwd: String, isTopLevel: Bool, parent: String? = nil) {
            self.cwd = cwd
            self.isTopLevel = isTopLevel
            self.parent = parent
        }
    }

    /// What a thread the panel remembers is now, for its grey row once
    /// codex's server has let it go.
    struct Facts: Equatable, Sendable {
        let cwd: String
        /// Archived by the owner — `codex archive`, or the command center —
        /// which takes it out of codex's own list, and so out of the panel's.
        let archived: Bool
        /// When codex last wrote the thread, which for a thread no server holds
        /// is about when it was let go.
        let updatedAt: Date?
    }

    typealias Stamping = @Sendable (URL) -> DarwinAgentSessionMetadataReader.Stamp?

    init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        codexHome: URL? = nil,
        stamp: @escaping Stamping = AgyConversationTitleReader.currentStamp
    ) {
        directory = codexHome ?? home.appendingPathComponent(".codex", isDirectory: true)
        self.stamp = stamp
    }

    private let directory: URL
    private let stamp: Stamping
    private let lock = NSLock()
    private var answeredDatabase: URL?
    private var answeredStamp: DarwinAgentSessionMetadataReader.Stamp?
    private var answers: [String: Record?] = [:]
    private var factsAsked: (database: URL, stamp: DarwinAgentSessionMetadataReader.Stamp, identifiers: [String])?
    private var factsAnswer: [String: Facts] = [:]

    /// The rows of the threads asked about, keyed by identifier; a thread the
    /// table has no row for is left out. Nothing at all when the table cannot
    /// be read — no database, a layout this build does not know, a database
    /// busy being written — which is a different answer from an empty one.
    ///
    /// An answer stands while the database does not move. A thread is asked
    /// about the moment the server takes its lock, and its row may land a
    /// moment later: a thread the table did not have is asked about again as
    /// soon as the database or its journal changes.
    func records(of identifiers: [String]) -> [String: Record]? {
        guard let database = Self.database(in: directory),
              let current = stamp(database) else { return nil }
        let unanswered: [String] = lock.withLock {
            if answeredDatabase != database || answeredStamp != current {
                answeredDatabase = database
                answeredStamp = current
                answers = [:]
            }
            return identifiers.filter { answers.index(forKey: $0) == nil }
        }
        var read: [String: Record] = [:]
        if !unanswered.isEmpty {
            guard let fresh = Self.read(
                unanswered,
                from: database,
                columns: "id, cwd, source",
                row: { statement -> Record? in
                    guard let cwd = sqlite3_column_text(statement, 1) else { return nil }
                    let directory = String(cString: cwd)
                    guard !directory.isEmpty else { return nil }
                    // An origin that is an object is an agent's; a word, or
                    // none, is the owner's.
                    let source = sqlite3_column_text(statement, 2).map { String(cString: $0) } ?? ""
                    return Record(
                        cwd: directory, isTopLevel: !source.hasPrefix("{"),
                        parent: Self.parentThread(inSource: source))
                }
            ) else { return nil }
            read = fresh
            lock.withLock {
                guard answeredDatabase == database, answeredStamp == current else { return }
                if answers.count + unanswered.count > DarwinAgentSessionMetadataReader.cacheCapacity {
                    answers = [:]
                }
                for identifier in unanswered { answers[identifier] = .some(fresh[identifier]) }
            }
        }
        return lock.withLock {
            var records = read
            for identifier in identifiers where records[identifier] == nil {
                if case let .some(.some(record)) = answers[identifier] { records[identifier] = record }
            }
            return records
        }
    }

    /// Where each of some threads works, whether it is archived and when it
    /// was last written; a thread the table has no row for is left out, and
    /// that is how a thread `codex delete` took is known. Nothing at all when
    /// the table cannot be read, or has no such columns.
    ///
    /// Its own question rather than more columns on [records(of:)]: a table
    /// without `archived` must not cost the windows their threads. The same
    /// answer stands while the database does not move and the same threads
    /// are asked about.
    func facts(of identifiers: [String]) -> [String: Facts]? {
        guard let database = Self.database(in: directory),
              let current = stamp(database) else { return nil }
        guard !identifiers.isEmpty else { return [:] }
        let kept: [String: Facts]? = lock.withLock {
            guard let asked = factsAsked, asked.database == database, asked.stamp == current,
                  asked.identifiers == identifiers else { return nil }
            return factsAnswer
        }
        if let kept { return kept }
        guard let fresh = Self.read(
            identifiers,
            from: database,
            columns: "id, cwd, archived, updated_at",
            row: { statement -> Facts? in
                guard let cwd = sqlite3_column_text(statement, 1) else { return nil }
                let directory = String(cString: cwd)
                guard !directory.isEmpty else { return nil }
                let seconds = sqlite3_column_type(statement, 3) == SQLITE_NULL
                    ? nil : sqlite3_column_int64(statement, 3)
                return Facts(
                    cwd: directory,
                    archived: sqlite3_column_int64(statement, 2) != 0,
                    updatedAt: seconds.flatMap { $0 > 0 ? Date(timeIntervalSince1970: TimeInterval($0)) : nil }
                )
            }
        ) else { return nil }
        lock.withLock {
            factsAsked = (database, current, identifiers)
            factsAnswer = fresh
        }
        return fresh
    }

    /// When each of some threads was made, from `created_at`; a thread the
    /// table has no row for is left out, and nothing at all when the table
    /// cannot be read. One more column of the same row and nothing else: the
    /// title and the first message beside it are not read. A thread is made
    /// once, so the answer is not kept here but by whoever asks
    /// (`ConversationStarts`).
    func createdAt(of identifiers: [String]) -> [String: Date]? {
        guard !identifiers.isEmpty else { return [:] }
        guard let database = Self.database(in: directory) else { return nil }
        return Self.read(
            identifiers,
            from: database,
            columns: "id, created_at",
            row: { statement -> Date? in
                guard sqlite3_column_type(statement, 1) != SQLITE_NULL else { return nil }
                let seconds = sqlite3_column_int64(statement, 1)
                return seconds > 0 ? Date(timeIntervalSince1970: TimeInterval(seconds)) : nil
            }
        )
    }

    /// The file each of some threads is written to, from `rollout_path`; a
    /// thread the table has no row for, or no such path, is left out, and
    /// nothing at all when the table cannot be read. One more column of the
    /// same row, for the commands the owner ran in it with `!`
    /// (`DarwinOwnerShellCommands`): the file is what says them.
    func rolloutPaths(of identifiers: [String]) -> [String: URL]? {
        guard !identifiers.isEmpty else { return [:] }
        guard let database = Self.database(in: directory) else { return nil }
        return Self.read(
            identifiers,
            from: database,
            columns: "id, rollout_path",
            row: { statement -> URL? in
                guard let text = sqlite3_column_text(statement, 1) else { return nil }
                let path = String(cString: text)
                guard path.hasPrefix("/"), path.hasSuffix(".jsonl") else { return nil }
                return URL(fileURLWithPath: path, isDirectory: false)
            }
        )
    }

    /// The thread a subagent was spawned from, out of the origin text; nil
    /// for anything that is not that shape, so a layout this build does not
    /// know costs the link and nothing else.
    static func parentThread(inSource source: String) -> String? {
        guard source.hasPrefix("{"),
              let object = try? JSONSerialization.jsonObject(with: Data(source.utf8)) as? [String: Any],
              let subagent = object["subagent"] as? [String: Any],
              let spawn = subagent["thread_spawn"] as? [String: Any],
              let parent = spawn["parent_thread_id"] as? String, !parent.isEmpty
        else { return nil }
        return parent
    }

    /// The newest of codex's state databases. codex numbers the file and moves
    /// to a new number when it changes the layout — the owner's machine holds
    /// `state_5.sqlite` — so the highest number is the one it writes, and an
    /// older file left beside it is history.
    static func database(in directory: URL) -> URL? {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path)
        else { return nil }
        var newest: (number: Int, name: String)?
        for name in names where name.hasPrefix("state_") && name.hasSuffix(".sqlite") {
            let digits = name.dropFirst("state_".count).dropLast(".sqlite".count)
            guard !digits.isEmpty, digits.allSatisfy(\.isASCII), digits.allSatisfy(\.isNumber),
                  let number = Int(digits) else { continue }
            if let current = newest, current.number >= number { continue }
            newest = (number, name)
        }
        return newest.map { directory.appendingPathComponent($0.name, isDirectory: false) }
    }

    /// The rows of [identifiers], each made by [row] from the columns
    /// [columns] name, the identifier first; a row it makes nothing of is
    /// left out.
    private static func read<Answer>(
        _ identifiers: [String],
        from database: URL,
        columns: String,
        row: (OpaquePointer) -> Answer?
    ) -> [String: Answer]? {
        var handle: OpaquePointer?
        // The same two roads as agy's summaries, for the same two reasons. With
        // no journal the file is read as the immutable thing it is: a plain
        // read-only connection cannot open a checkpointed database in
        // write-ahead mode, and where it can it does so by making files in
        // codex's own directory. With a journal it is read the ordinary way,
        // because a thread loaded a second ago lives in the journal and
        // `immutable=1` would not look there.
        let cold = !FileManager.default.fileExists(atPath: database.path + "-wal")
        let opened = cold
            ? sqlite3_open_v2(
                AgyConversationTitleReader.immutableURI(for: database),
                &handle,
                SQLITE_OPEN_READONLY | SQLITE_OPEN_URI,
                nil
            )
            : sqlite3_open_v2(database.path, &handle, SQLITE_OPEN_READONLY, nil)
        guard opened == SQLITE_OK, let handle else {
            if handle != nil { sqlite3_close_v2(handle) }
            return nil
        }
        defer { sqlite3_close_v2(handle) }
        // A quarter of a second at the outside: this runs on the sampling cycle,
        // and codex writing its own table is a reason to answer nothing this
        // time round.
        sqlite3_busy_timeout(handle, 250)
        let placeholders = Array(repeating: "?", count: identifiers.count).joined(separator: ", ")
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(
            handle,
            "SELECT \(columns) FROM threads WHERE id IN (\(placeholders))",
            -1,
            &statement,
            nil
        ) == SQLITE_OK, let statement else {
            return nil
        }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, identifier) in identifiers.enumerated() {
            guard sqlite3_bind_text(statement, Int32(offset + 1), identifier, -1, transient)
                == SQLITE_OK else { return nil }
        }
        var records: [String: Answer] = [:]
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                guard let id = sqlite3_column_text(statement, 0),
                      let answer = row(statement) else { continue }
                records[String(cString: id)] = answer
            case SQLITE_DONE:
                return records
            default:
                // Busy, most often: codex is writing its own table, and this
                // round is not the round to wait it out.
                return nil
            }
        }
    }
}
