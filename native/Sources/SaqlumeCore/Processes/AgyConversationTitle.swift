#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import SQLite3

/// What an agy session calls itself, read from the summaries agy keeps.
///
/// `/rename` in agy writes the name into
/// `~/.gemini/antigravity-cli/conversation_summaries.db` — table
/// `conversation_summaries`, column `title` — keyed by the same conversation
/// identifier the presence lock beside it is named by. That closes the one gap
/// [AgyConversationReader] was written around: the identifier said which
/// conversation a process was having, and this says what the owner called it.
/// Measured on the owner's machine 2026-09-14, against agy 1.2.2.
///
/// The same column also holds the titles agy writes for itself — «Async Job
/// Design Review» and the like — and nothing in the row tells one from the
/// other: `source` is empty on every row there is. So both arrive here, by the
/// owner's word of 2026-09-14, on the grounds that a name the vendor shows for
/// a session is closer to it than the basename of the directory it started in.
///
/// The database belongs to agy and is read as such: read-only, one indexed
/// lookup, and no answer at all rather than a wait when it is busy.
final class AgyConversationTitleReader: @unchecked Sendable {
    typealias Stamping = @Sendable (URL) -> DarwinAgentSessionMetadataReader.Stamp?

    init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        stamp: @escaping Stamping = AgyConversationTitleReader.currentStamp
    ) {
        database = home.appendingPathComponent(
            ".gemini/antigravity-cli/conversation_summaries.db", isDirectory: false)
        self.stamp = stamp
    }

    private let database: URL
    private let stamp: Stamping
    private let lock = NSLock()
    private var databaseStamp: DarwinAgentSessionMetadataReader.Stamp?
    private var answers: [String: String?] = [:]
    private var lastRead: [String: String] = [:]

    /// What one read of the database can come back with.
    ///
    /// A row that says nothing and a database that says nothing are different
    /// answers: the first is a conversation without a name, the second is a
    /// question that was never put.
    private enum Reading {
        case title(String)
        case absent
        case unreadable
    }

    /// The name of one conversation, or nothing — which is also the answer when
    /// the row is not there or says something a name cannot be.
    ///
    /// A database that will not open is answered with the name last read instead.
    /// agy runs these summaries in write-ahead mode and checkpoints them, and in
    /// the moment after a checkpoint — journal and shared-memory file both gone —
    /// a read-only connection cannot open the database at all: it has no way to
    /// make the shared-memory file it would need. Measured 2026-09-14 on the
    /// owner's machine, and on a copy of his database taken cold: the open
    /// succeeds and the first statement fails with `SQLITE_CANTOPEN`, «unable to
    /// open database file», from Apple's own SQLite 3.51. The owner met it on the
    /// panel: a session named `agy` twenty minutes earlier stood as `user`, the
    /// name of the directory, until the journal came back.
    func title(for conversation: String) -> String? {
        guard let current = stamp(database) else {
            lock.withLock {
                databaseStamp = nil
                answers = [:]
            }
            return nil
        }
        if let remembered = lock.withLock({
            databaseStamp == current ? answers[conversation] : nil
        }) {
            return remembered
        }
        let reading = read(conversation)
        guard case let .title(text) = reading else {
            if case .unreadable = reading {
                // Nothing is remembered from a question that was never put: the
                // next cycle asks again, whatever the stamp says.
                return lock.withLock { lastRead[conversation] }
            }
            remember(nil, for: conversation, at: current)
            return nil
        }
        let title = DarwinAgentSessionMetadataReader.sanitized(name: text)
        remember(title, for: conversation, at: current)
        return title
    }

    private func remember(
        _ title: String?,
        for conversation: String,
        at current: DarwinAgentSessionMetadataReader.Stamp
    ) {
        lock.withLock {
            if databaseStamp != current {
                databaseStamp = current
                answers = [:]
            }
            if answers.count >= DarwinAgentSessionMetadataReader.cacheCapacity,
               answers[conversation] == nil {
                answers.removeValue(forKey: answers.keys.first ?? conversation)
            }
            answers[conversation] = title
            // The name outlives the stamp it was read under, and only a database
            // that answered can change it: a rename to nothing is a name gone,
            // a database that would not open is not.
            guard let title else {
                lastRead.removeValue(forKey: conversation)
                return
            }
            if lastRead.count >= DarwinAgentSessionMetadataReader.cacheCapacity,
               lastRead[conversation] == nil {
                lastRead.removeValue(forKey: lastRead.keys.first ?? conversation)
            }
            lastRead[conversation] = title
        }
    }

    private func read(_ conversation: String) -> Reading {
        var handle: OpaquePointer?
        // With no journal beside it there is nothing to recover, and the file is
        // opened as the immutable thing it is at that moment.
        //
        // agy runs these summaries in write-ahead mode and checkpoints them, and
        // a checkpoint takes the journal and the shared-memory file with it. A
        // plain read-only connection cannot then get at the database at all: it
        // needs a shared-memory file, and making one is not something a
        // read-only connection may do. On the owner's machine that came out as
        // «unable to open database file» every five seconds — and the session
        // stood under the name of its directory until agy wrote again, which is
        // what he met after a helper restart on 2026-09-22.
        //
        // The other half of the reason is manners. Where the open does manage it
        // — the same call in another process, on a writable directory — it
        // succeeds by making `-wal` and `-shm` inside agy's own directory, which
        // is not a monitor's business. `immutable=1` reads the file and leaves
        // nothing beside it.
        //
        // Only where there is no journal: with one, the journal holds writes the
        // database itself has not got yet, and `immutable=1` would not look at
        // it — the name would then be the one from before the last checkpoint.
        let cold = !FileManager.default.fileExists(atPath: database.path + "-wal")
        let opened = cold
            ? sqlite3_open_v2(
                Self.immutableURI(for: database),
                &handle,
                SQLITE_OPEN_READONLY | SQLITE_OPEN_URI,
                nil
            )
            : sqlite3_open_v2(database.path, &handle, SQLITE_OPEN_READONLY, nil)
        guard opened == SQLITE_OK, let handle else {
            if handle != nil { sqlite3_close_v2(handle) }
            return .unreadable
        }
        defer { sqlite3_close_v2(handle) }
        // A quarter of a second at the outside. This runs on the sampling cycle,
        // and a lock held by the agent writing its own summary is a reason to
        // answer nothing this time round, not a reason to hold the cycle up.
        sqlite3_busy_timeout(handle, 250)
        var statement: OpaquePointer?
        // Where a checkpointed database in write-ahead mode gives itself away:
        // the open succeeds and this is what fails.
        guard sqlite3_prepare_v2(
            handle,
            "SELECT title FROM conversation_summaries WHERE conversation_id = ? LIMIT 1",
            -1,
            &statement,
            nil
        ) == SQLITE_OK, let statement else {
            return .unreadable
        }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard sqlite3_bind_text(statement, 1, conversation, -1, transient) == SQLITE_OK else {
            return .unreadable
        }
        switch sqlite3_step(statement) {
        case SQLITE_ROW:
            guard let text = sqlite3_column_text(statement, 0) else { return .absent }
            return .title(String(cString: text))
        case SQLITE_DONE:
            return .absent
        default:
            // Busy, most often: the agent is writing its own summary, and this
            // round is not the round to wait it out.
            return .unreadable
        }
    }

    /// The path as SQLite reads a URI: it unescapes `%HH` in what follows
    /// `file:`, so the three characters that would change the meaning of the
    /// rest are escaped and nothing else is touched. An absolute path needs no
    /// authority — `file:/Users/...` is the whole of it.
    static func immutableURI(for database: URL) -> String {
        var escaped = ""
        for character in database.path.unicodeScalars {
            switch character {
            case "%": escaped += "%25"
            case "?": escaped += "%3f"
            case "#": escaped += "%23"
            default: escaped.unicodeScalars.append(character)
            }
        }
        return "file:\(escaped)?immutable=1"
    }

    /// The stamp of the summaries, which is the stamp of two files rather than
    /// one: the database runs in write-ahead mode, so a rename lands in the
    /// journal beside it and may not touch the database itself for hours. A
    /// reader watching only the database would go on saying the old name for
    /// exactly as long as that took.
    static let currentStamp: @Sendable (URL) -> DarwinAgentSessionMetadataReader.Stamp? = { url in
        func status(_ path: String) -> stat? {
            var found = stat()
            guard stat(path, &found) == 0, found.st_mode & S_IFMT == S_IFREG else { return nil }
            return found
        }
        guard let database = status(url.path) else { return nil }
        let journal = status(url.path + "-wal")
        let newest = [database, journal].compactMap { $0 }.max {
            ($0.st_mtimespec.tv_sec, $0.st_mtimespec.tv_nsec)
                < ($1.st_mtimespec.tv_sec, $1.st_mtimespec.tv_nsec)
        }
        guard let newest else { return nil }
        return DarwinAgentSessionMetadataReader.Stamp(
            modified: newest.st_mtimespec.tv_sec,
            nanoseconds: newest.st_mtimespec.tv_nsec,
            size: database.st_size + (journal?.st_size ?? 0)
        )
    }
}
