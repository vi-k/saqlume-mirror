import Foundation
import XCTest
@testable import SaqlumeCore

/// agy keeps what `/rename` was told in a database of its own, keyed by the same
/// conversation identifier the presence lock is named by. Every case here is
/// about reading that database as somebody else's — read-only, and silent when
/// it says nothing a name can be.
final class AgyConversationTitleTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: home.appendingPathComponent(".gemini/antigravity-cli", isDirectory: true),
            withIntermediateDirectories: true
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    func testTheTitleIsWhatRenameWrote() async throws {
        try await write(title: "agy", for: "c96917a4-37df-4533-9154-6c7ffcfb973c")

        XCTAssertEqual(
            AgyConversationTitleReader(home: home)
                .title(for: "c96917a4-37df-4533-9154-6c7ffcfb973c"),
            "agy"
        )
    }

    /// The rows agy titles for itself arrive the same way, by the owner's word:
    /// nothing in a row tells a rename from a title the agent wrote, and a name
    /// the vendor shows still beats the basename of a directory.
    func testATitleTheAgentWroteItselfIsAlsoAName() async throws {
        try await write(title: "Async Job Design Review", for: "a61e6de4-de4f")

        XCTAssertEqual(
            AgyConversationTitleReader(home: home).title(for: "a61e6de4-de4f"),
            "Async Job Design Review"
        )
    }

    func testAConversationTheSummariesDoNotHaveHasNoTitle() async throws {
        try await write(title: "agy", for: "c96917a4-37df")

        XCTAssertNil(AgyConversationTitleReader(home: home).title(for: "9842e147-fe9f"))
    }

    /// Which is what a row carries before anything has named it: the column
    /// defaults to the empty string rather than to nothing.
    func testAnEmptyTitleIsNoName() async throws {
        try await write(title: "   ", for: "c96917a4-37df")

        XCTAssertNil(AgyConversationTitleReader(home: home).title(for: "c96917a4-37df"))
    }

    func testNoSummariesAtAllIsNoTitle() {
        XCTAssertNil(AgyConversationTitleReader(home: home).title(for: "c96917a4-37df"))
    }

    /// The answer holds while the file does. A rename is a write, a write moves
    /// the file, and that is the whole of when this reads again — the sampling
    /// cycle comes round every five seconds and must not open a database each
    /// time to be told the same thing.
    func testTheAnswerIsReadAgainOnlyWhenTheSummariesMove() async throws {
        try await write(title: "agy", for: "c96917a4-37df")
        let stamps = TitleStampBox(DarwinAgentSessionMetadataReader.Stamp(modified: 7, size: 3))
        let reader = AgyConversationTitleReader(home: home, stamp: { _ in stamps.value })

        XCTAssertEqual(reader.title(for: "c96917a4-37df"), "agy")
        try await write(title: "renamed again", for: "c96917a4-37df")
        XCTAssertEqual(reader.title(for: "c96917a4-37df"), "agy", "the same file is the same name")

        stamps.value = DarwinAgentSessionMetadataReader.Stamp(modified: 8, size: 4)

        XCTAssertEqual(reader.title(for: "c96917a4-37df"), "renamed again")
    }

    /// The case a reader watching one file would fail: agy runs its summaries in
    /// write-ahead mode, so a rename lands in the journal beside the database and
    /// the database itself may not move for hours.
    func testTheStampItShipsWithFollowsTheJournal() async throws {
        try await write(title: "agy", for: "c96917a4-37df")
        let database = home.appendingPathComponent(
            ".gemini/antigravity-cli/conversation_summaries.db")
        let before = AgyConversationTitleReader.currentStamp(database)
        XCTAssertNotNil(before)

        try Data("journal".utf8).write(to: URL(fileURLWithPath: database.path + "-wal"))

        XCTAssertNotEqual(AgyConversationTitleReader.currentStamp(database), before)
        XCTAssertNil(
            AgyConversationTitleReader.currentStamp(
                home.appendingPathComponent(".gemini/antigravity-cli", isDirectory: true)
            ),
            "a directory is not what this reader watches"
        )
    }

    /// agy runs these summaries in write-ahead mode and checkpoints them, and in
    /// the moment after a checkpoint — journal and shared-memory file both gone —
    /// a read-only connection cannot open the database at all. Measured on the
    /// owner's machine 2026-09-14, and reproduced on a cold copy of it: the open
    /// succeeds, the first statement fails with «unable to open database file».
    /// A name that was read a moment ago does not stop being the session's name
    /// because the file has stopped answering; the row was left standing under
    /// the name of its directory instead.
    func testANameSurvivesADatabaseThatWillNotOpen() async throws {
        try await write(title: "agy", for: "c96917a4-37df")
        let stamps = TitleStampBox(DarwinAgentSessionMetadataReader.Stamp(modified: 7, size: 3))
        let reader = AgyConversationTitleReader(home: home, stamp: { _ in stamps.value })
        XCTAssertEqual(reader.title(for: "c96917a4-37df"), "agy")
        let database = home.appendingPathComponent(
            ".gemini/antigravity-cli/conversation_summaries.db")

        try FileManager.default.setAttributes(
            [.posixPermissions: 0], ofItemAtPath: database.path)
        stamps.value = DarwinAgentSessionMetadataReader.Stamp(modified: 8, size: 4)

        XCTAssertEqual(
            reader.title(for: "c96917a4-37df"), "agy",
            "a database that will not open says nothing about the name")

        try FileManager.default.setAttributes(
            [.posixPermissions: 0o644], ofItemAtPath: database.path)
        try await write(title: "renamed while it was shut", for: "c96917a4-37df")
        stamps.value = DarwinAgentSessionMetadataReader.Stamp(modified: 9, size: 5)

        XCTAssertEqual(reader.title(for: "c96917a4-37df"), "renamed while it was shut")
    }

    /// And the other side of it: a database that answered is believed. A name
    /// taken away is taken away, and the last one read does not stand in for it.
    func testANameTheDatabaseNoLongerCarriesIsGone() async throws {
        let stamps = TitleStampBox(DarwinAgentSessionMetadataReader.Stamp(modified: 7, size: 3))
        let reader = AgyConversationTitleReader(home: home, stamp: { _ in stamps.value })
        try await write(title: "agy", for: "c96917a4-37df")
        XCTAssertEqual(reader.title(for: "c96917a4-37df"), "agy")

        try await write(title: "   ", for: "c96917a4-37df")
        stamps.value = DarwinAgentSessionMetadataReader.Stamp(modified: 8, size: 4)

        XCTAssertNil(reader.title(for: "c96917a4-37df"))
    }

    /// The case the owner met on 2026-09-22, an hour after a helper restart:
    /// the agy row stood under the name of its directory, and the helper's log
    /// said «unable to open database file» every five seconds.
    ///
    /// agy keeps these summaries in write-ahead mode, and a checkpoint takes the
    /// journal and the shared-memory file with it — which is the state a cleanly
    /// closed database is left in. A read-only connection cannot get at it then:
    /// it needs a shared-memory file and may not make one. Where it does manage
    /// to, it manages by writing `-wal` and `-shm` into agy's own directory,
    /// which is the second half of what this case holds: reading somebody
    /// else's database leaves nothing beside it.
    func testACheckpointedDatabaseIsReadAndNothingIsLeftBesideIt() async throws {
        try await write(
            title: "Обзор блока видимости",
            for: "c96917a4-37df",
            writeAhead: true,
            checkpoint: true
        )
        // What a checkpoint leaves behind, made here by hand: everything the
        // journal held goes into the database and the two files beside it go
        // away. That is the state agy's own checkpoint leaves, and the state
        // the owner's database was in.
        let directory = home.appendingPathComponent(
            ".gemini/antigravity-cli", isDirectory: true)
        let database = directory.appendingPathComponent("conversation_summaries.db")
        for sidecar in ["-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: database.path + sidecar)
        }
        let cold = try FileManager.default
            .contentsOfDirectory(atPath: directory.path).sorted()
        XCTAssertEqual(
            cold, ["conversation_summaries.db"],
            "a database closed cleanly keeps no journal: that is the state this is about")

        XCTAssertEqual(
            AgyConversationTitleReader(home: home).title(for: "c96917a4-37df"),
            "Обзор блока видимости"
        )

        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted(),
            cold,
            "nothing of ours belongs in agy's directory"
        )
    }

    /// And the journal is not ignored when there is one: `immutable=1` would not
    /// look at it, and a rename that has not reached the database itself yet
    /// lives there. So that reading takes the ordinary road.
    func testAnUncheckpointedRenameIsStillTheName() async throws {
        try await write(title: "before", for: "c96917a4-37df", writeAhead: true)
        let database = home.appendingPathComponent(
            ".gemini/antigravity-cli/conversation_summaries.db")
        let live = try SQLiteConnection(at: database)
        try await live.executeScript("PRAGMA journal_mode=WAL;")
        try await live.execute(
            "UPDATE conversation_summaries SET title = ? WHERE conversation_id = ?",
            parameters: [.text("after"), .text("c96917a4-37df")]
        )
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: database.path + "-wal"),
            "the journal is what this case is about"
        )

        XCTAssertEqual(
            AgyConversationTitleReader(home: home).title(for: "c96917a4-37df"),
            "after"
        )
        await live.close()
    }

    private func write(
        title: String,
        for conversation: String,
        writeAhead: Bool = false,
        checkpoint: Bool = false
    ) async throws {
        let connection = try SQLiteConnection(
            at: home.appendingPathComponent(
                ".gemini/antigravity-cli/conversation_summaries.db")
        )
        if writeAhead {
            try await connection.executeScript("PRAGMA journal_mode=WAL;")
        }
        try await connection.execute(
            """
            CREATE TABLE IF NOT EXISTS conversation_summaries (
                conversation_id text PRIMARY KEY,
                title text NOT NULL DEFAULT ""
            )
            """
        )
        try await connection.execute(
            "INSERT OR REPLACE INTO conversation_summaries (conversation_id, title) VALUES (?, ?)",
            parameters: [.text(conversation), .text(title)]
        )
        if checkpoint {
            try await connection.executeScript("PRAGMA wal_checkpoint(TRUNCATE);")
        }
        await connection.close()
    }
}

private final class TitleStampBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: DarwinAgentSessionMetadataReader.Stamp

    init(_ stamp: DarwinAgentSessionMetadataReader.Stamp) {
        stored = stamp
    }

    var value: DarwinAgentSessionMetadataReader.Stamp {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
