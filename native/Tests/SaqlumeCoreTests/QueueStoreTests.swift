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

    private func queue(
        _ name: String = "landing", project: String = "/work/one", places: Int = 1, purpose: String = "вливание в main"
    ) throws -> QueueDescription {
        try XCTUnwrap(described(name, project: project, places: places, purpose: purpose))
    }

    private func described(
        _ name: String = "landing", project: String = "/work/one", places: Int = 1, purpose: String = "вливание в main"
    ) -> QueueDescription? {
        QueueDescription(
            project: project, name: name, places: places, purpose: purpose,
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
        XCTAssertEqual(store.read(project: "/work/one", name: "landing"), .queue(written))
    }

    func testOneNameInTwoProjectsIsTwoQueues() throws {
        let one = try queue()
        let two = try queue(project: "/work/two", places: 3)
        try store.write(one)
        try store.write(two)
        XCTAssertEqual(store.read(project: "/work/one", name: "landing"), .queue(one))
        XCTAssertEqual(store.queues(of: "/work/two"), [two])
        XCTAssertEqual(Set(store.all().map(\.key)), [one.key, two.key])
    }

    func testARemovedQueueTakesItsStateWithItAndLeavesTheOthers() throws {
        let kept = try queue("stand")
        try store.write(queue())
        try store.write(kept)
        let folder = store.folder(project: "/work/one", name: "landing")
        try Data("{}".utf8).write(to: folder.appendingPathComponent("load-desk.json"))

        try store.remove(project: "/work/one", name: "landing")
        XCTAssertEqual(store.read(project: "/work/one", name: "landing"), .none)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertEqual(store.queues(of: "/work/one"), [kept])
        XCTAssertNoThrow(try store.remove(project: "/work/one", name: "landing"))
    }

    func testAFileThatDoesNotReadIsNotAMissingQueue() throws {
        try store.write(queue())
        let file = store.folder(project: "/work/one", name: "landing").appendingPathComponent("queue.json")
        let whole = try String(contentsOf: file, encoding: .utf8)
        for text in [
            "{", whole.replacingOccurrences(of: "\"places\" : 1", with: "\"places\" : 0"),
            whole.replacingOccurrences(of: "\"version\" : 1", with: "\"version\" : 2"),
        ] {
            XCTAssertNotEqual(text, whole)
            try text.write(to: file, atomically: true, encoding: .utf8)
            XCTAssertEqual(store.read(project: "/work/one", name: "landing"), .unreadable)
            XCTAssertEqual(store.queues(of: "/work/one"), [])
        }
    }

    func testNoQueuesAreNoFolders() {
        XCTAssertEqual(store.read(project: "/work/one", name: "landing"), .none)
        XCTAssertEqual(store.read(project: "/work/one", name: "../other"), .none)
        XCTAssertEqual(store.all(), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.root.path))
    }
}
