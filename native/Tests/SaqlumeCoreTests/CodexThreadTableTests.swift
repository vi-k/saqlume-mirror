import Foundation
import XCTest
@testable import SaqlumeCore

/// codex keeps a table of its threads in a database of its own, and a window
/// onto the shared server learns from it where its thread was started. Every
/// case here reads a real database, as somebody else's: read-only, nothing
/// left beside it, and no answer rather than a wrong one when it will not say.
final class CodexThreadTableTests: XCTestCase {
    private var home: URL!
    private var codex: URL { home.appendingPathComponent(".codex", isDirectory: true) }

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: codex, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    /// The directory a thread was started in, and whether the owner started
    /// it. A subagent carries its parent's directory and an object for its
    /// origin — `{"subagent":…}`, measured on the owner's table 2026-09-27 —
    /// while a thread of the owner's says where it came from in a word.
    func testARecordSaysWhereAThreadStartedAndWhetherTheOwnerStartedIt() async throws {
        try await write([
            ("thread-a", "/Users/owner/development", "vscode"),
            ("thread-b", "/Users/owner/development/my", "cli"),
            ("thread-sub", "/Users/owner/development",
             #"{"subagent":{"thread_spawn":{"parent_thread_id":"thread-a","depth":1}}}"#),
            ("thread-guardian", "/Users/owner/development", #"{"subagent":{"other":"guardian"}}"#),
        ])

        let records = CodexThreadTable(home: home)
            .records(of: ["thread-a", "thread-b", "thread-sub", "thread-guardian", "thread-companion"])

        XCTAssertEqual(records, [
            "thread-a": .init(cwd: "/Users/owner/development", isTopLevel: true),
            "thread-b": .init(cwd: "/Users/owner/development/my", isTopLevel: true),
            "thread-sub": .init(cwd: "/Users/owner/development", isTopLevel: false, parent: "thread-a"),
            "thread-guardian": .init(cwd: "/Users/owner/development", isTopLevel: false),
        ])
    }

    /// A subagent names the thread that spawned it; a guardian review, a
    /// top-level thread and an origin that is no JSON name none.
    func testARecordKnowsItsParent() async throws {
        try await write([
            ("thread-sub", "/tmp", #"{"subagent":{"thread_spawn":{"parent_thread_id":"P","depth":1}}}"#),
            ("thread-guardian", "/tmp", #"{"subagent":{"other":"guardian"}}"#),
            ("thread-exec", "/tmp", "exec"),
            ("thread-broken", "/tmp", #"{"subagent":{"thread_spawn":"#),
            ("thread-odd", "/tmp", #"{"subagent":{"thread_spawn":{"parent_thread_id":7}}}"#),
        ])

        let records = try XCTUnwrap(CodexThreadTable(home: home).records(
            of: ["thread-sub", "thread-guardian", "thread-exec", "thread-broken", "thread-odd"]))

        XCTAssertEqual(records["thread-sub"]?.parent, "P")
        for other in ["thread-guardian", "thread-exec", "thread-broken", "thread-odd"] {
            XCTAssertNil(records[other]?.parent, other)
            XCTAssertNotNil(records[other], other)
        }
    }

    /// codex numbers the database and moves to a new number when its layout
    /// changes, so the newest number is the one it writes. Nothing that only
    /// looks like one counts.
    func testTheNewestStateDatabaseIsTheOneRead() async throws {
        try await write([("thread-a", "/old", "cli")], number: 5)
        try await write([("thread-a", "/new", "cli")], number: 12)
        for decoy in ["state_40.sqlite-wal", "state_x.sqlite", "state_50.sqlite.bak", "logs_90.sqlite"] {
            try Data().write(to: codex.appendingPathComponent(decoy))
        }

        XCTAssertEqual(
            CodexThreadTable(home: home).records(of: ["thread-a"])?["thread-a"]?.cwd, "/new")
    }

    /// No database, or a table this build does not know, is no answer at all —
    /// not an empty one — so the window goes on as it did before.
    func testAMissingOrUnknownTableIsNoAnswer() async throws {
        XCTAssertNil(CodexThreadTable(home: home).records(of: ["thread-a"]))

        let connection = try SQLiteConnection(at: codex.appendingPathComponent("state_5.sqlite"))
        try await connection.execute("CREATE TABLE threads (id TEXT PRIMARY KEY, title TEXT)")
        await connection.close()

        XCTAssertNil(CodexThreadTable(home: home).records(of: ["thread-a"]))
    }

    /// codex keeps the table in write-ahead mode, and a thread loaded a second
    /// ago lives in the journal, not yet in the database: the reading that
    /// ignores the journal would not know the window's thread for minutes.
    func testAThreadStillInTheJournalIsFound() async throws {
        try await write([("thread-a", "/Users/owner/development", "cli")], writeAhead: true)
        let database = codex.appendingPathComponent("state_5.sqlite")
        let live = try SQLiteConnection(at: database)
        try await live.executeScript("PRAGMA journal_mode=WAL;")
        try await live.execute(
            "INSERT INTO threads (id, cwd, source) VALUES (?, ?, ?)",
            parameters: [.text("thread-b"), .text("/Users/owner/development/my"), .text("cli")]
        )
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: database.path + "-wal"),
            "the journal is what this case is about")

        XCTAssertEqual(
            CodexThreadTable(home: home).records(of: ["thread-b"])?["thread-b"]?.cwd,
            "/Users/owner/development/my")
        await live.close()
    }

    /// A database closed cleanly keeps no journal, and a read-only connection
    /// cannot open it then without making one — in codex's own directory, which
    /// is not a monitor's business. The same lesson the agy summaries taught.
    func testACheckpointedDatabaseIsReadAndNothingIsLeftBesideIt() async throws {
        try await write(
            [("thread-a", "/Users/owner/development", "cli")], writeAhead: true, checkpoint: true)
        let database = codex.appendingPathComponent("state_5.sqlite")
        for sidecar in ["-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: database.path + sidecar)
        }
        let cold = try FileManager.default.contentsOfDirectory(atPath: codex.path).sorted()
        XCTAssertEqual(cold, ["state_5.sqlite"])

        XCTAssertEqual(
            CodexThreadTable(home: home).records(of: ["thread-a"])?["thread-a"]?.cwd,
            "/Users/owner/development")
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: codex.path).sorted(), cold,
            "nothing of ours belongs in codex's directory")
    }

    /// A thread the table did not have yet is asked about again once the
    /// database moves: the server takes the lock the moment it loads a thread,
    /// and the row may land a moment later. Asked three times, with the world
    /// changing in between, because an answer kept for good would hide it.
    func testAThreadTheTableLearnsLaterIsFoundOnceTheDatabaseMoves() async throws {
        try await write([("thread-a", "/Users/owner/development", "cli")])
        let table = CodexThreadTable(home: home)

        XCTAssertEqual(table.records(of: ["thread-a", "thread-b"])?.keys.sorted(), ["thread-a"])
        XCTAssertEqual(table.records(of: ["thread-a", "thread-b"])?.keys.sorted(), ["thread-a"])

        try await write([("thread-b", "/Users/owner/development/my", "cli")])

        XCTAssertEqual(
            table.records(of: ["thread-a", "thread-b"])?.keys.sorted(), ["thread-a", "thread-b"])
    }

    /// What a remembered thread is now: where it works, whether the owner
    /// archived it and when codex last wrote it, in seconds as codex keeps
    /// them. A thread `codex delete` took has no row and is left out. The
    /// windows' own question is not touched by a table without the columns.
    func testFactsSayWhetherAThreadIsArchivedAndWhenItWasWritten() async throws {
        let connection = try SQLiteConnection(at: codex.appendingPathComponent("state_5.sqlite"))
        try await connection.execute(
            """
            CREATE TABLE threads (
                id TEXT PRIMARY KEY, cwd TEXT NOT NULL, source TEXT NOT NULL,
                updated_at INTEGER NOT NULL, archived INTEGER NOT NULL DEFAULT 0
            )
            """
        )
        for (id, archived) in [("thread-a", 0), ("thread-b", 1)] {
            try await connection.execute(
                "INSERT INTO threads (id, cwd, source, updated_at, archived) VALUES (?, ?, 'cli', ?, ?)",
                parameters: [.text(id), .text("/Users/owner/\(id)"), .int(1_792_000_000), .int(Int64(archived))]
            )
        }
        await connection.close()

        let table = CodexThreadTable(home: home)
        let written = Date(timeIntervalSince1970: 1_792_000_000)
        XCTAssertEqual(table.facts(of: ["thread-a", "thread-b", "thread-gone"]), [
            "thread-a": .init(cwd: "/Users/owner/thread-a", archived: false, updatedAt: written),
            "thread-b": .init(cwd: "/Users/owner/thread-b", archived: true, updatedAt: written),
        ])
        XCTAssertEqual(table.facts(of: []), [:])
    }

    /// When a thread was made, for the heading under a session's console:
    /// «нужно и время от начала беседы» (the owner, 2026-11-07). A thread
    /// with no moment, or none the table has, is left out.
    func testCreatedAtSaysWhenEachThreadWasMade() async throws {
        let connection = try SQLiteConnection(at: codex.appendingPathComponent("state_5.sqlite"))
        try await connection.execute(
            "CREATE TABLE threads (id TEXT PRIMARY KEY, cwd TEXT NOT NULL, created_at INTEGER)"
        )
        for (id, made) in [("thread-a", 1_792_000_000), ("thread-b", 0)] {
            try await connection.execute(
                "INSERT INTO threads (id, cwd, created_at) VALUES (?, '/Users/owner', ?)",
                parameters: [.text(id), .int(Int64(made))]
            )
        }
        await connection.close()

        let table = CodexThreadTable(home: home)
        XCTAssertEqual(
            table.createdAt(of: ["thread-a", "thread-b", "thread-gone"]),
            ["thread-a": Date(timeIntervalSince1970: 1_792_000_000)]
        )
        XCTAssertEqual(table.createdAt(of: []), [:])
    }

    func testFactsFromATableWithoutTheColumnsAreNoAnswer() async throws {
        try await write([("thread-a", "/Users/owner/development", "cli")])
        let table = CodexThreadTable(home: home)

        XCTAssertNil(table.facts(of: ["thread-a"]))
        XCTAssertEqual(table.records(of: ["thread-a"])?["thread-a"]?.cwd, "/Users/owner/development")
    }

    private func write(
        _ rows: [(id: String, cwd: String, source: String)],
        number: Int = 5,
        writeAhead: Bool = false,
        checkpoint: Bool = false
    ) async throws {
        let connection = try SQLiteConnection(
            at: codex.appendingPathComponent("state_\(number).sqlite"))
        if writeAhead {
            try await connection.executeScript("PRAGMA journal_mode=WAL;")
        }
        try await connection.execute(
            """
            CREATE TABLE IF NOT EXISTS threads (
                id TEXT PRIMARY KEY,
                rollout_path TEXT,
                created_at INTEGER,
                source TEXT NOT NULL,
                cwd TEXT NOT NULL,
                title TEXT,
                first_user_message TEXT
            )
            """
        )
        for row in rows {
            try await connection.execute(
                "INSERT OR REPLACE INTO threads (id, cwd, source) VALUES (?, ?, ?)",
                parameters: [.text(row.id), .text(row.cwd), .text(row.source)]
            )
        }
        if checkpoint {
            try await connection.executeScript("PRAGMA wal_checkpoint(TRUNCATE);")
        }
        await connection.close()
    }
}
