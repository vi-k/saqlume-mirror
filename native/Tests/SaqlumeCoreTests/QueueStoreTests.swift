import XCTest

@testable import SaqlumeCore

/// The projects' queues on disk, and the project a folder's queues are of
/// (task 543).
final class QueueStoreTests: XCTestCase {
    private var base: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("queue-store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    private var store: QueueStore { QueueStore(data: base) }
    private var one: String { base.appendingPathComponent("work/one").path }
    private var two: String { base.appendingPathComponent("work/two").path }

    private func queue(
        _ name: String = "landing", project: String? = nil, places: Int = 1, purpose: String = "вливание в main"
    ) throws -> QueueDescription {
        try XCTUnwrap(described(name, project: project ?? one, places: places, purpose: purpose))
    }

    private func described(
        _ name: String = "landing", project: String? = nil, places: Int = 1, purpose: String = "вливание в main"
    ) -> QueueDescription? {
        QueueDescription(
            project: project ?? one, name: name, places: places, purpose: purpose,
            allowed: .init(words: "заводи landing", at: Date(timeIntervalSince1970: 1_798_000_000), session: "sq#1"))
    }

    private func make(_ path: String) throws -> URL {
        let folder = base.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    // MARK: - The project

    func testAWorktreeAndTheMainCheckoutAreOneProject() throws {
        let main = try make("repo")
        let own = try make("repo/.git/worktrees/copy")
        try "../..\n".write(to: own.appendingPathComponent("commondir"), atomically: true, encoding: .utf8)
        let copy = try make("elsewhere/copy")
        try "gitdir: \(own.path)\n".write(to: copy.appendingPathComponent(".git"), atomically: true, encoding: .utf8)
        let below = try make("elsewhere/copy/lib/src")

        XCTAssertEqual(QueueProject.root(of: below.path), QueueProject.root(of: main.path))
        XCTAssertTrue(QueueProject.root(of: main.path).hasSuffix("/repo"))
    }

    func testAFolderOutsideGitIsItsOwnProject() throws {
        let folder = try make("plain/below")
        XCTAssertTrue(QueueProject.root(of: folder.path).hasSuffix("/plain/below"))
    }

    func testAPathThroughALinkIsTheSameProject() throws {
        let main = try make("repo")
        _ = try make("repo/.git")
        let link = base.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: main)
        XCTAssertEqual(QueueProject.root(of: link.path), QueueProject.root(of: main.path))
    }

    // MARK: - What a queue may be

    func testNamesAQueueMayHave() {
        for name in ["a", "landing", "stand-2", String(repeating: "a", count: 40)] {
            XCTAssertTrue(QueueDescription.isName(name), name)
        }
        for name in ["", "2nd", "-a", "Landing", "a b", "a/b", "..", "вливание", String(repeating: "a", count: 41)] {
            XCTAssertFalse(QueueDescription.isName(name), name)
        }
    }

    func testPlacesAndPurposeHaveLimits() throws {
        XCTAssertNil(described(places: 0))
        XCTAssertNil(described(places: 17))
        XCTAssertNil(described(purpose: " \n"))
        XCTAssertNil(described(purpose: String(repeating: "а", count: 201)))
        XCTAssertEqual(try queue(places: 16, purpose: "один\n  два").purpose, "один два")
    }

    // MARK: - The files

    func testAQueueReadsBackAsItWasWritten() throws {
        let written = try queue()
        try store.write(written)
        XCTAssertEqual(store.read(project: one, name: "landing"), .queue(written))
    }

    func testOneNameInTwoProjectsIsTwoQueues() throws {
        let first = try queue()
        let second = try queue(project: two, places: 3)
        try store.write(first)
        try store.write(second)
        XCTAssertEqual(store.read(project: one, name: "landing"), .queue(first))
        XCTAssertEqual(store.queues(of: two), [second])
        XCTAssertEqual(Set(store.all().map(\.key)), [first.key, second.key])
    }

    func testARemovedQueueTakesItsStateWithItAndLeavesTheOthers() throws {
        let kept = try queue("stand")
        try store.write(queue())
        try store.write(kept)
        let folder = store.folder(project: one, name: "landing")
        try Data("{}".utf8).write(to: folder.appendingPathComponent("load-desk.json"))

        try QueueFile.make(.queue(name: "landing", nil), in: one)
        try store.remove(project: one, name: "landing")
        XCTAssertEqual(store.read(project: one, name: "landing"), .none)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertEqual(store.queues(of: one), [kept])
        XCTAssertNoThrow(try store.remove(project: one, name: "landing"))
    }

    /// A permission that does not read allows nothing, and the queue waits for
    /// the owner.
    func testAPermissionThatDoesNotReadAllowsNothing() throws {
        try store.write(queue())
        let file = store.folder(project: one, name: "landing").appendingPathComponent("queue.json")
        let whole = try String(contentsOf: file, encoding: .utf8)
        for text in [
            "{", whole.replacingOccurrences(of: "\"places\" : 1", with: "\"places\" : 0"),
            whole.replacingOccurrences(of: "\"version\" : 1", with: "\"version\" : 2"),
        ] {
            XCTAssertNotEqual(text, whole)
            try text.write(to: file, atomically: true, encoding: .utf8)
            XCTAssertEqual(
                store.read(project: one, name: "landing"),
                .unallowed(.init(places: 1, purpose: "вливание в main"), allowed: nil))
            XCTAssertEqual(store.queues(of: one), [])
        }
    }

    // MARK: - What the project says and what is allowed

    private func say(_ text: String, in project: String? = nil) throws {
        let project = project ?? one
        try FileManager.default.createDirectory(
            atPath: project + "/.saqlume", withIntermediateDirectories: true)
        try text.write(toFile: QueueFile.path(of: project), atomically: true, encoding: .utf8)
    }

    func testAQueueIsThereWhenTheProjectSaysWhatIsAllowed() throws {
        let allowed = try queue(places: 2)
        try store.allow(allowed)
        XCTAssertEqual(store.read(project: one, name: "landing"), .none, "the project says nothing of it")
        XCTAssertNil(store.shape(project: one, name: "landing"))

        try say(#"{"version":1,"queues":[{"name":"landing","places":2,"purpose":"вливание  в main"}]}"#)
        XCTAssertEqual(store.read(project: one, name: "landing"), .queue(allowed))
        XCTAssertEqual(store.all(), [allowed])

        try say(#"{"version":1,"queues":[{"name":"landing","places":9,"purpose":"вливание в main"},"#
            + #"{"name":"stand","places":1,"purpose":"стенд"}]}"#)
        XCTAssertEqual(
            store.read(project: one, name: "landing"),
            .unallowed(.init(places: 9, purpose: "вливание в main"), allowed: allowed))
        XCTAssertEqual(
            store.read(project: one, name: "stand"), .unallowed(.init(places: 1, purpose: "стенд"), allowed: nil))
        XCTAssertEqual(store.queues(of: one), [])
        XCTAssertEqual(store.shape(project: one, name: "landing"), allowed.shape, "what the owner allowed")
        XCTAssertNil(store.shape(project: one, name: "stand"))
        XCTAssertEqual(store.said(project: one, name: "landing")?.places, 9)

        try say(#"{"version":1,"queues":[{"name":"landing","places":2,"purpose":"вливание в main"}]}"#)
        XCTAssertEqual(store.read(project: one, name: "landing"), .queue(allowed), "back to what is allowed")
    }

    func testLandingsAreAllowedAsTheProjectSaysThem() throws {
        let rule = try XCTUnwrap(LandingRule(
            project: one, into: "main", by: .rebase, check: "make test",
            allowed: .init(words: "да", at: Date(timeIntervalSince1970: 1_798_000_000), session: nil)))
        try store.allow(rule)
        XCTAssertEqual(store.landing(of: one), .none)
        try say(#"{"version":1,"landing":{"into":"main","by":"rebase","check":" make test "}}"#)
        XCTAssertEqual(store.landing(of: one), .rule(rule))
        try say(#"{"version":1,"landing":{"into":"main","by":"rebase","check":"rm -rf ~"}}"#)
        let said = LandingShape(into: "main", by: .rebase, check: "rm -rf ~")
        XCTAssertEqual(store.landing(of: one), .unallowed(said, allowed: rule))
        guard case .unallowed = store.read(project: one, name: "@main") else { return XCTFail("a branch's queue goes") }
    }

    /// One thing amiss, and nothing of the file is gone by.
    func testAFileThatDoesNotReadIsNoQueue() throws {
        try store.write(queue())
        let stand = #"{"name":"stand","places":1,"purpose":"стенд"}"#
        for text in [
            "{", "[]", #"{"queues":[]}"#, #"{"version":2,"queues":[\#(stand)]}"#,
            #"{"version":1,"queues":[\#(stand),\#(stand)]}"#,
            #"{"version":1,"queues":[\#(stand),{"name":"Landing","places":1,"purpose":"x"}]}"#,
            #"{"version":1,"queues":[{"name":"landing","places":17,"purpose":"x"}]}"#,
            #"{"version":1,"landing":{"into":"a b","by":"rebase"}}"#,
            #"{"version":1,"landing":{"into":"main","by":"squash"}}"#,
            #"{"version":1,"queues":[]}"# + String(repeating: " ", count: QueueFile.maximumBytes),
        ] {
            try say(text)
            XCTAssertEqual(QueueFile.read(one), .unreadable, String(text.prefix(80)))
            XCTAssertEqual(store.read(project: one, name: "landing"), .unreadable)
            XCTAssertEqual(store.landing(of: one), .unreadable)
        }
        // A link leads out of the project, and is not followed.
        let path = QueueFile.path(of: one), other = base.appendingPathComponent("other.json").path
        try #"{"version":1}"#.write(toFile: other, atomically: true, encoding: .utf8)
        try FileManager.default.removeItem(atPath: path)
        try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: other)
        XCTAssertEqual(QueueFile.read(one), .unreadable)
    }

    func testTheFileIsWrittenAsItIsReadByHand() throws {
        let made = QueueFile.Contents()
            .making(.queue(name: "show", QueueFile.Queue(name: "show", places: 1, purpose: "сборка и показ окна")))
            .making(.landing(LandingShape(into: "main", by: .rebase, check: "scripts/landing_check.sh")))
        XCTAssertEqual(String(decoding: try QueueFile.encode(made), as: UTF8.self), """
            {
              "landing" : {
                "by" : "rebase",
                "check" : "scripts/landing_check.sh",
                "into" : "main"
              },
              "queues" : [
                {
                  "name" : "show",
                  "places" : 1,
                  "purpose" : "сборка и показ окна"
                }
              ],
              "version" : 1
            }

            """)
        XCTAssertEqual(QueueFile.decode(try QueueFile.encode(made)), made)
    }

    func testNoQueuesAreNoFolders() {
        XCTAssertEqual(store.read(project: one, name: "landing"), .none)
        XCTAssertEqual(store.read(project: one, name: "../other"), .none)
        XCTAssertEqual(store.all(), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.root.path))
    }
}
