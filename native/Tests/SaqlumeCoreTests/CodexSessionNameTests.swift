import XCTest

@testable import SaqlumeCore

/// The name of a codex session: which thread a process is writing, which line of
/// the index answers for it, and what happens when either is missing.
///
/// Both live parts are seams — the descriptors a process holds and the bytes of
/// the index — so none of this needs codex, or a process, or a home directory.
final class CodexSessionNameTests: XCTestCase {
    private let home = URL(fileURLWithPath: "/home/owner")
    private var locks: URL { home.appendingPathComponent(".codex/thread-writer-locks") }

    private func lockPath(_ identifier: String) -> String {
        locks.appendingPathComponent("\(identifier).lock").path
    }

    private func line(_ identifier: String, _ name: String?, _ updatedAt: String) -> String {
        var object: [String: Any] = ["id": identifier, "updated_at": updatedAt]
        if let name { object["thread_name"] = name }
        let data = try! JSONSerialization.data(withJSONObject: object)
        return String(data: data, encoding: .utf8)!
    }

    private func reader(
        open: [String],
        index: String,
        stamp: DarwinAgentSessionMetadataReader.Stamp? = .init(modified: 1, size: 1),
        reads: (@Sendable () -> Void)? = nil,
        records: CodexSessionNameReader.ThreadRecords? = nil
    ) -> CodexSessionNameReader {
        CodexSessionNameReader(
            home: home,
            openFiles: { _ in open },
            contents: { _ in
                reads?()
                return index.data(using: .utf8)
            },
            stamp: { _ in stamp },
            threadRecords: records)
    }

    private let identity = ProcessIdentity(pid: 4_242, startTime: 1_000, uid: 501)

    /// The whole of it: the process holds a lock, the index knows that thread by
    /// name, and the name is what the owner typed.
    func testTheNameComesFromTheThreadTheProcessIsWriting() {
        let reader = reader(
            open: [testTemporaryRoot + "/unrelated", lockPath("thread-a")],
            index: line("thread-a", "codex", "2026-09-08T09:25:23Z"))

        XCTAssertEqual(reader.metadata(for: identity, vendor: .codex)?.name, "codex")
    }

    /// The name and the threads, and nothing else. The state goes on being
    /// inferred from processor use: the index says nothing about what the agent
    /// is doing right now.
    func testTheNameAndTheThreadsAreClaimedAndNothingElse() throws {
        let reader = reader(
            open: [lockPath("thread-a")],
            index: line("thread-a", "codex", "2026-09-08T09:25:23Z"))

        let metadata = try XCTUnwrap(reader.metadata(for: identity, vendor: .codex))

        XCTAssertEqual(metadata.sessionIDs, ["thread-a"])
        XCTAssertNil(metadata.reportedState)
        XCTAssertNil(metadata.stateReportedAt)
        XCTAssertEqual(metadata.origin, .owner)
    }

    /// Every lock the process holds, not only the one the name came from: an
    /// event naming either thread came from this process, and nothing outside
    /// the events says which of the two a turn belongs to.
    func testEveryThreadTheProcessIsWritingIsClaimed() throws {
        let reader = reader(
            open: [lockPath("thread-unnamed"), lockPath("thread-a")],
            index: line("thread-a", "codex", "2026-09-08T09:25:23Z"))

        let metadata = try XCTUnwrap(reader.metadata(for: identity, vendor: .codex))

        XCTAssertEqual(metadata.name, "codex")
        XCTAssertEqual(Set(metadata.sessionIDs), ["thread-unnamed", "thread-a"])
    }

    /// The run that went wrong on 2026-09-14: `codex exec` names none of its
    /// threads, so the index had never heard of it. There is no name to show and
    /// the row keeps the one it draws today — but its events still have to find
    /// their way home, and the thread it is writing is what takes them there.
    func testAThreadTheIndexNeverHeardOfIsStillClaimed() throws {
        let reader = reader(
            open: [lockPath("thread-z")],
            index: line("thread-a", "codex", "2026-09-08T09:25:23Z"))

        let metadata = try XCTUnwrap(reader.metadata(for: identity, vendor: .codex))

        XCTAssertNil(metadata.name)
        XCTAssertEqual(metadata.sessionIDs, ["thread-z"])
    }

    /// The measured case. The owner's own session held two locks and only one of
    /// them was in the index at all, while both files carried the same
    /// modification time to the second — so the index decides and the filesystem
    /// cannot.
    func testATwoLockProcessTakesTheThreadTheIndexKnows() {
        let reader = reader(
            open: [lockPath("thread-unnamed"), lockPath("thread-a")],
            index: line("thread-a", "codex", "2026-09-08T09:25:23Z"))

        XCTAssertEqual(reader.metadata(for: identity, vendor: .codex)?.name, "codex")
    }

    /// And when both are named, the newer line wins.
    func testTheNewerOfTwoNamedThreadsWins() {
        let reader = reader(
            open: [lockPath("thread-a"), lockPath("thread-b")],
            index: [
                line("thread-a", "older", "2026-09-08T09:00:00Z"),
                line("thread-b", "newer", "2026-09-08T09:25:23Z"),
            ].joined(separator: "\n"))

        XCTAssertEqual(reader.metadata(for: identity, vendor: .codex)?.name, "newer")
    }

    /// `codex exec` holds the lock of its own thread and of the guardian
    /// review it starts for its approvals, and codex names only the guardian:
    /// on 2026-11-21 every entry the probes' `codex exec` wrote to the tracker
    /// was signed «Guardian review». An agent's thread names no session.
    func testAGuardiansNameIsNotTheSessions() {
        let records: CodexSessionNameReader.ThreadRecords = { _ in [
            "thread-exec": .init(cwd: "/private/project", isTopLevel: true),
            "thread-guardian": .init(cwd: "/private/project", isTopLevel: false),
        ] }
        let unnamed = reader(
            open: [lockPath("thread-exec"), lockPath("thread-guardian")],
            index: line("thread-guardian", "Guardian review", "2026-11-21T08:14:25Z"),
            records: records)
        let named = reader(
            open: [lockPath("thread-exec"), lockPath("thread-guardian")],
            index: [
                line("thread-exec", "probe", "2026-11-21T08:14:20Z"),
                line("thread-guardian", "Guardian review", "2026-11-21T08:14:25Z"),
            ].joined(separator: "\n"),
            records: records)

        let metadata = unnamed.metadata(for: identity, vendor: .codex)
        XCTAssertNil(metadata?.name)
        XCTAssertEqual(metadata?.sessionIDs, ["thread-exec", "thread-guardian"])
        XCTAssertEqual(named.metadata(for: identity, vendor: .codex)?.name, "probe")
    }

    /// A thread renamed twice appears twice: the file is appended to, and the
    /// later line is the answer.
    func testTheLastLineAboutAThreadIsTheOneThatCounts() {
        let reader = reader(
            open: [lockPath("thread-a")],
            index: [
                line("thread-a", "first", "2026-09-08T09:00:00Z"),
                line("thread-a", "second", "2026-09-08T09:25:23Z"),
            ].joined(separator: "\n"))

        XCTAssertEqual(reader.metadata(for: identity, vendor: .codex)?.name, "second")
    }

    /// Everything that can be missing, missing. None of it is an error: a name
    /// that cannot be found leaves the row exactly as it is drawn today, and the
    /// thread the process is writing is claimed all the same.
    func testAnythingUnreadableLeavesTheRowWithoutAName() {
        let named = line("thread-a", "codex", "2026-09-08T09:25:23Z")
        let long = String(repeating: "п", count: 200)
        let nameless: [(String, CodexSessionNameReader)] = [
            // A lock whose thread the index has never heard of.
            ("a thread outside the index", reader(open: [lockPath("thread-z")], index: named)),
            // An empty index.
            ("an empty index", reader(open: [lockPath("thread-a")], index: "")),
            // A half-written last line, which is an ordinary thing in an
            // append-only log somebody else is writing.
            (
                "a half-written line",
                reader(open: [lockPath("thread-a")], index: "{\"id\": \"thread-a\", \"thre")
            ),
            // A name of nothing but spaces.
            (
                "a name of spaces",
                reader(
                    open: [lockPath("thread-a")],
                    index: line("thread-a", "   ", "2026-09-08T09:25:23Z"))
            ),
            // A name too long to be a name.
            (
                "a name too long",
                reader(
                    open: [lockPath("thread-a")],
                    index: line("thread-a", long, "2026-09-08T09:25:23Z"))
            ),
            // No index file at all.
            ("no index at all", reader(open: [lockPath("thread-a")], index: named, stamp: nil)),
        ]

        for (what, reader) in nameless {
            let metadata = reader.metadata(for: identity, vendor: .codex)
            XCTAssertNil(metadata?.name, "\(what) is not a name")
            XCTAssertEqual(metadata?.sessionIDs.count, 1, "\(what) still names a thread")
        }

        // Nothing open that could be read: nothing to say and nothing to claim.
        XCTAssertNil(reader(open: [], index: named).metadata(for: identity, vendor: .codex))
    }

    /// A window onto codex's shared server holds no thread of its own. Since
    /// 0.157.1 the server keeps every lock and the window keeps a terminal and
    /// a socket to it — measured on the owner's `enarche` 2026-09-27: a
    /// terminal, `/dev/null` and a lock of codex's own launcher, nothing under
    /// the thread locks. It says so rather than nothing, because what an end
    /// means depends on it; and it claims nothing, because it holds nothing.
    func testAWindowOntoTheSharedServerSaysItsThreadsAreKeptElsewhere() throws {
        let reader = reader(
            open: [
                "/dev/ttys010",
                "/dev/null",
                home.appendingPathComponent(".codex/tmp/arg0/codex-arg06vf7i0/.lock").path,
            ],
            index: line("thread-a", "codex", "2026-09-08T09:25:23Z"))

        let metadata = try XCTUnwrap(reader.metadata(for: identity, vendor: .codex))

        XCTAssertTrue(metadata.sessionsKeptElsewhere)
        XCTAssertEqual(metadata.sessionIDs, [])
        XCTAssertNil(metadata.name)
        XCTAssertFalse(
            try XCTUnwrap(
                self.reader(open: [lockPath("thread-a")], index: "")
                    .metadata(for: identity, vendor: .codex)
            ).sessionsKeptElsewhere,
            "a process holding its own thread keeps it here")
    }

    /// A thread is named by its identifier alone, for the window that holds no
    /// thread and learns which one it is from an event. The same index and the
    /// same rules: the last line about a thread is its name.
    func testAThreadIsNamedByItsIdentifierAlone() {
        let reader = reader(
            open: [],
            index: [
                line("thread-a", "first", "2026-09-27T07:21:00Z"),
                line("thread-a", "enarche-codex", "2026-09-27T07:22:00Z"),
                line("thread-b", nil, "2026-09-27T07:22:00Z"),
            ].joined(separator: "\n"))

        XCTAssertEqual(reader.name(ofSession: "thread-a", vendor: .codex), "enarche-codex")
        XCTAssertNil(reader.name(ofSession: "thread-b", vendor: .codex), "a thread never named")
        XCTAssertNil(reader.name(ofSession: "thread-z", vendor: .codex), "one the index never heard of")
    }

    /// And asked about another vendor's session, it answers nothing without
    /// going to disk; the composite asks every reader and takes the first
    /// answer, the way it does for a process.
    func testAThreadOfAnotherVendorIsNotLookedUp() {
        let asked = ReadCounter()
        let index = line("thread-a", "codex", "2026-09-08T09:25:23Z")
        let reader = CodexSessionNameReader(
            home: home,
            openFiles: { _ in [] },
            contents: { _ in
                asked.increment()
                return index.data(using: .utf8)
            },
            stamp: { _ in
                asked.increment()
                return .init(modified: 1, size: 1)
            })

        XCTAssertNil(reader.name(ofSession: "thread-a", vendor: .claude))
        XCTAssertEqual(asked.value, 0, "the reader went to disk for a vendor it does not serve")
        XCTAssertEqual(
            AgentSessionMetadataReaders([NoAgentSessionMetadataReader(), reader])
                .name(ofSession: "thread-a", vendor: .codex),
            "codex")
        XCTAssertNil(
            AgentSessionMetadataReaders([NoAgentSessionMetadataReader()])
                .name(ofSession: "thread-a", vendor: .codex))
    }

    private let server = ProcessIdentity(pid: 31_592, startTime: 1_000, uid: 501)

    private func serverReader(
        open: [String],
        records: [String: CodexThreadTable.Record]?,
        loadedAt: [String: Date],
        index: String = "",
        marked: Set<String> = [],
        asked: Mutable<[[String]]> = Mutable([]),
        listed: ReadCounter = ReadCounter()
    ) -> CodexSessionNameReader {
        let locks = locks
        return CodexSessionNameReader(
            home: home,
            openFiles: { _ in
                listed.increment()
                return open
            },
            contents: { _ in index.data(using: .utf8) },
            stamp: { _ in .init(modified: 1, size: 1) },
            threadRecords: { identifiers in
                asked.value.append(identifiers)
                return records
            },
            loadedAt: { url in
                guard url.deletingLastPathComponent().path == locks.path else { return nil }
                return loadedAt[url.deletingPathExtension().lastPathComponent]
            },
            markedByWindow: { marked.contains($0) })
    }

    /// The threads the shared server holds loaded are the locks it has open —
    /// measured on the owner's machine 2026-09-27: a lock appears the second
    /// the thread is loaded, before any turn, and goes a minute after the last
    /// window lets go of it. The table codex keeps of its threads says where
    /// each was started and whether the owner started it; the lock's own time
    /// says when it was loaded; the index names it.
    ///
    /// Only threads the owner started. With every window the server loads a
    /// second thread of its own half a second later, which the table never
    /// hears of; a subagent is in the table, under its parent's directory, and
    /// is not a window's thread either.
    ///
    /// And a thread the table has not heard of yet, if a window marked it as
    /// its own: codex writes a thread down only at its first turn, its
    /// `/rename` or its unloading, and a window leaves its mark on every
    /// thread it starts — `/new` included, which is how the owner's window
    /// stood on its old name at 19:28 on 2026-09-27. Its directory is not
    /// known, and it is loaded all the same.
    func testTheThreadsTheSharedServerHoldsAreItsLocksTheOwnerStarted() throws {
        let loadedAt = Date(timeIntervalSince1970: 1_790_500_768)
        let asked = Mutable<[[String]]>([])
        let reader = serverReader(
            open: [
                "/dev/null",
                lockPath("thread-a"),
                lockPath("thread-companion"),
                lockPath("thread-subagent"),
                lockPath("thread-b"),
                lockPath("thread-new"),
            ],
            records: [
                "thread-a": .init(cwd: "/Users/owner/development", isTopLevel: true),
                "thread-subagent": .init(cwd: "/Users/owner/development", isTopLevel: false),
                "thread-b": .init(cwd: "/Users/owner/development/my", isTopLevel: true),
            ],
            loadedAt: [
                "thread-a": loadedAt,
                "thread-companion": loadedAt,
                "thread-subagent": loadedAt.addingTimeInterval(30),
                "thread-b": loadedAt.addingTimeInterval(60),
                "thread-new": loadedAt.addingTimeInterval(90),
            ],
            index: line("thread-a", "codex", "2026-09-27T08:19:36Z"),
            marked: ["thread-a", "thread-b", "thread-new"],
            asked: asked)

        let threads = try XCTUnwrap(reader.threads(loadedBy: [server], vendor: .codex))

        XCTAssertEqual(threads.sorted { $0.id < $1.id }, [
            LoadedAgentThread(
                id: "thread-a", cwd: "/Users/owner/development", loadedAt: loadedAt, name: "codex"),
            LoadedAgentThread(
                id: "thread-b", cwd: "/Users/owner/development/my",
                loadedAt: loadedAt.addingTimeInterval(60), name: nil),
            LoadedAgentThread(
                id: "thread-new", cwd: nil, loadedAt: loadedAt.addingTimeInterval(90), name: nil),
        ])
        XCTAssertEqual(
            asked.value.map(Set.init),
            [["thread-a", "thread-companion", "thread-subagent", "thread-b", "thread-new"]],
            "the table is asked once, and only about the locks")
    }

    /// No answer — not an empty one — without a server, for another vendor,
    /// when the server's descriptors will not read or the table will not: the
    /// window then keeps what it had. A server that holds no lock at all is an
    /// answer, and an empty one.
    func testNoServerAnotherVendorOrAnUnreadableTableIsNoAnswer() {
        let listed = ReadCounter()
        let asked = Mutable<[[String]]>([])
        let loadedAt = ["thread-a": Date(timeIntervalSince1970: 1_790_500_768)]
        let readable = serverReader(
            open: [lockPath("thread-a")],
            records: ["thread-a": .init(cwd: "/Users/owner/development", isTopLevel: true)],
            loadedAt: loadedAt, asked: asked, listed: listed)

        XCTAssertNil(readable.threads(loadedBy: [], vendor: .codex))
        XCTAssertNil(readable.threads(loadedBy: [server], vendor: .claude))
        XCTAssertEqual(listed.value, 0, "nothing is listed for no server or another vendor")
        XCTAssertEqual(asked.value, [])

        let unreadable = serverReader(
            open: [lockPath("thread-a")], records: nil, loadedAt: loadedAt)
        XCTAssertNil(unreadable.threads(loadedBy: [server], vendor: .codex))

        let unlisted = serverReader(open: [], records: [:], loadedAt: loadedAt, asked: asked)
        XCTAssertNil(unlisted.threads(loadedBy: [server], vendor: .codex))

        let noLocks = serverReader(
            open: ["/dev/null"], records: [:], loadedAt: loadedAt, asked: asked)
        XCTAssertEqual(noLocks.threads(loadedBy: [server], vendor: .codex), [])
        XCTAssertEqual(asked.value, [], "no lock, no question to the table")
    }

    /// The composite asks every reader, the way it does for a process, and has
    /// no answer when none of them has one.
    func testTheCompositeGathersTheLoadedThreadsOfEveryReader() {
        let reader = serverReader(
            open: [lockPath("thread-a")],
            records: ["thread-a": .init(cwd: "/Users/owner/development", isTopLevel: true)],
            loadedAt: ["thread-a": Date(timeIntervalSince1970: 1_790_500_768)])

        XCTAssertEqual(
            AgentSessionMetadataReaders([NoAgentSessionMetadataReader(), reader])
                .threads(loadedBy: [server], vendor: .codex)?.map(\.id),
            ["thread-a"])
        XCTAssertNil(
            AgentSessionMetadataReaders([NoAgentSessionMetadataReader()])
                .threads(loadedBy: [server], vendor: .codex))
    }

    /// The window's mark as codex leaves it: an empty file named for the
    /// thread in `~/.codex/tui-thread-reference-capabilities`, seen on the
    /// owner's machine for every thread of a window and for no companion.
    /// Read on a real directory, because this is the seam that goes out.
    func testAWindowsMarkIsAFileNamedForTheThread() throws {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let isMarked = CodexSessionNameReader.windowMarks(codexHome: home.appendingPathComponent(".codex"))
        XCTAssertFalse(isMarked("thread-a"), "no directory yet")

        let marks = home.appendingPathComponent(".codex/tui-thread-reference-capabilities")
        try FileManager.default.createDirectory(
            at: marks.appendingPathComponent("thread-dir"), withIntermediateDirectories: true)
        try Data().write(to: marks.appendingPathComponent("thread-a"))
        try Data().write(to: home.appendingPathComponent(".codex/thread-x"))

        XCTAssertTrue(isMarked("thread-a"))
        XCTAssertFalse(isMarked("thread-b"))
        XCTAssertFalse(isMarked("thread-dir"), "a directory is not a mark")
        XCTAssertFalse(isMarked("../thread-x"), "an identifier with a separator is not one")
    }

    /// A file in a directory under the locks is not a lock of this process, and
    /// a lock without a name is not an identifier.
    func testOnlyTheLocksThemselvesAreRead() {
        let paths = [
            locks.appendingPathComponent("nested/thread-a.lock").path,
            locks.appendingPathComponent(".lock").path,
            locks.appendingPathComponent("thread-a.tmp").path,
            "/elsewhere/thread-a.lock",
        ]

        XCTAssertEqual(CodexSessionNameReader.threadIdentifiers(openFiles: paths, in: locks), [])
    }

    /// A Claude session must not cost a scan of its descriptors to be told this
    /// reader has nothing to say about it.
    func testAVendorThisReaderDoesNotServeIsAnsweredWithoutReadingAnything() {
        let asked = ReadCounter()
        let reader = CodexSessionNameReader(
            home: home,
            openFiles: { _ in
                asked.increment()
                return []
            },
            contents: { _ in
                asked.increment()
                return nil
            },
            stamp: { _ in
                asked.increment()
                return nil
            })

        XCTAssertNil(reader.metadata(for: identity, vendor: .claude))
        XCTAssertEqual(
            asked.value, 0, "the reader went to disk for a vendor it does not serve")
    }

    /// The index is a file another program appends to on every turn of every
    /// thread, and this runs on the sampling cycle. It is read again only when
    /// its stamp has moved.
    func testTheIndexIsReadAgainOnlyWhenItChanges() {
        let counter = ReadCounter()
        let reader = reader(
            open: [lockPath("thread-a")],
            index: line("thread-a", "codex", "2026-09-08T09:25:23Z"),
            reads: { counter.increment() })

        for _ in 0..<5 { _ = reader.metadata(for: identity, vendor: .codex) }

        XCTAssertEqual(counter.value, 1)
    }

    /// The descriptors are listed every cycle, and that is deliberate.
    ///
    /// This answer used to be remembered until the index moved, which is a fair
    /// rule for a name — a rename appends a line — and a wrong one for the
    /// threads: a thread nobody names appends nothing, so a run the index has
    /// never heard of would have kept its first answer for life. Measured cost
    /// of the scan on the owner's machine 2026-09-14: 0.041 ms for a codex
    /// process, on a cycle of five seconds.
    func testTheDescriptorsAreListedEveryTimeTheyAreAsked() {
        let scans = ReadCounter()
        let path = lockPath("thread-a")
        let index = line("thread-a", "codex", "2026-09-08T09:25:23Z")
        let reader = CodexSessionNameReader(
            home: home,
            openFiles: { _ in
                scans.increment()
                return [path]
            },
            contents: { _ in index.data(using: .utf8) },
            stamp: { _ in .init(modified: 1, size: 1) })

        for _ in 0..<5 {
            XCTAssertEqual(reader.metadata(for: identity, vendor: .codex)?.name, "codex")
        }

        XCTAssertEqual(scans.value, 5)
    }

    /// A process that has just opened its lock is answered for as it is, and the
    /// answer given before it had one is not what it keeps.
    func testAThreadOpenedLaterIsFoundOnTheNextCycle() {
        let index = line("thread-a", "codex", "2026-09-08T09:25:23Z")
        let opened = Mutable<Bool>(false)
        let path = lockPath("thread-a")
        let reader = CodexSessionNameReader(
            home: home,
            openFiles: { _ in opened.value ? [path] : [] },
            contents: { _ in index.data(using: .utf8) },
            stamp: { _ in .init(modified: 1, size: 1) })

        XCTAssertNil(reader.metadata(for: identity, vendor: .codex))
        opened.value = true

        XCTAssertEqual(reader.metadata(for: identity, vendor: .codex)?.name, "codex")
    }

    /// A rename appends a line, which moves the stamp, which is what makes the
    /// reader look again. Without that the name the owner just typed would not
    /// arrive until the process ended.
    func testAMovedIndexIsWorkedOutAgain() {
        let scans = ReadCounter()
        let path = lockPath("thread-a")
        let first = line("thread-a", "before", "2026-09-08T09:00:00Z")
        let second = [first, line("thread-a", "after", "2026-09-08T09:25:23Z")]
            .joined(separator: "\n")
        let moved = Mutable<Bool>(false)
        let reader = CodexSessionNameReader(
            home: home,
            openFiles: { _ in
                scans.increment()
                return [path]
            },
            contents: { _ in (moved.value ? second : first).data(using: .utf8) },
            stamp: { _ in .init(modified: moved.value ? 2 : 1, size: 1) })

        XCTAssertEqual(reader.metadata(for: identity, vendor: .codex)?.name, "before")
        moved.value = true
        XCTAssertEqual(reader.metadata(for: identity, vendor: .codex)?.name, "after")
        XCTAssertEqual(scans.value, 2, "one scan for each time it was asked")
    }

    /// Every reader in turn, and the cost of asking is the cost of the one that
    /// answers.
    func testTheCompositeTakesTheFirstAnswerAndNothingWhenThereIsNone() {
        let silent = NoAgentSessionMetadataReader()
        let path = lockPath("thread-a")
        let index = line("thread-a", "codex", "2026-09-08T09:25:23Z")
        let speaking = CodexSessionNameReader(
            home: home,
            openFiles: { _ in [path] },
            contents: { _ in index.data(using: .utf8) },
            stamp: { _ in .init(modified: 1, size: 1) })

        XCTAssertEqual(
            AgentSessionMetadataReaders([silent, speaking])
                .metadata(for: identity, vendor: .codex)?.name,
            "codex")
        XCTAssertNil(
            AgentSessionMetadataReaders([silent, silent])
                .metadata(for: identity, vendor: .codex))
        XCTAssertNil(
            AgentSessionMetadataReaders([]).metadata(for: identity, vendor: .codex))
    }
}

/// A value a `@Sendable` closure can read and a case can set.
private final class Mutable<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) { stored = value }

    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

/// A count that can be raised from a `@Sendable` closure.
private final class ReadCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func increment() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}
