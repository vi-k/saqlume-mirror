import XCTest

@testable import SaqlumeCore

final class LeaseNoticeBoxTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("lease-notices-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private var box: LeaseNoticeBox {
        LeaseNoticeBox(socketURL: directory.appendingPathComponent("run/helper.sock"))
    }

    func testANoticeIsTakenOnceBySessionItWasPostedFor() throws {
        try box.post("the owner needs it", vendor: .claude, sessionID: "alice")
        XCTAssertNil(box.take(vendor: .claude, sessionID: "bob"))
        XCTAssertNil(box.take(vendor: .codex, sessionID: "alice"))
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "alice"), "the owner needs it")
        XCTAssertNil(box.take(vendor: .claude, sessionID: "alice"))
    }

    /// `/clear` gave the session another id: what waited under the old one is
    /// taken under the new, by the moments it was posted at, among what the
    /// new one had already.
    func testNoticesHandedOnAreTakenUnderTheNewIdInTheirOrder() throws {
        try box.post("first", vendor: .claude, sessionID: "old")
        try box.post("second", vendor: .claude, sessionID: "new")
        try box.post("third", vendor: .claude, sessionID: "old")
        box.handOn(vendor: .claude, from: "old", to: "new")
        XCTAssertNil(box.take(vendor: .claude, sessionID: "old"))
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "new"), "first\n\nsecond\n\nthird")
    }

    /// The one file a session's word or an older helper's notices are kept
    /// in goes on as the oldest notice of the new id.
    func testTheOneFileOfTheOldIdIsHandedOnAsItsOldestNotice() throws {
        try box.put("older", vendor: .claude, sessionID: "old")
        try box.post("newer", vendor: .claude, sessionID: "new")
        box.handOn(vendor: .claude, from: "old", to: "new")
        XCTAssertNil(box.take(vendor: .claude, sessionID: "old"))
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "new"), "older\n\nnewer")
    }

    func testTwoNoticesBeforeATakeAreTakenTogetherInOrder() throws {
        try box.post("first", vendor: .codex, sessionID: "019a-thread")
        try box.post("second", vendor: .codex, sessionID: "019a-thread")
        XCTAssertEqual(box.take(vendor: .codex, sessionID: "019a-thread"), "first\n\nsecond")
    }

    /// The window typed one notice into the console: it comes out, the rest
    /// stays in order.
    func testAWithdrawnNoticeLeavesTheRest() throws {
        try box.post("first", vendor: .claude, sessionID: "alice")
        try box.post("granted", vendor: .claude, sessionID: "alice")
        try box.post("third", vendor: .claude, sessionID: "alice")
        XCTAssertTrue(box.withdraw("granted", vendor: .claude, sessionID: "alice"))
        XCTAssertFalse(box.withdraw("granted", vendor: .claude, sessionID: "alice"))
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "alice"), "first\n\nthird")
    }

    func testTheOnlyNoticeWithdrawnLeavesNoFile() throws {
        try box.post("granted", vendor: .claude, sessionID: "alice")
        XCTAssertTrue(box.withdraw("granted", vendor: .claude, sessionID: "alice"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: box.directory.path), [])
    }

    /// A box of one word: `put` writes over what was there, notices posted
    /// before it too.
    func testAPutWordTakesThePlaceOfWhatWasThere() throws {
        try box.post("first", vendor: .claude, sessionID: "alice")
        try box.put("due", vendor: .claude, sessionID: "alice")
        try box.put("due again", vendor: .claude, sessionID: "alice")
        XCTAssertEqual(box.read(vendor: .claude, sessionID: "alice"), "due again")
        box.remove(vendor: .claude, sessionID: "alice")
        XCTAssertNil(box.read(vendor: .claude, sessionID: "alice"))
    }

    /// A helper before 2026-12-01 kept a session's notices in one file, a
    /// paragraph each: a bridge of today takes them first, and the window
    /// takes one of them out.
    func testTheFileOfAnOlderHelperIsTakenFirst() throws {
        try FileManager.default.createDirectory(at: box.directory, withIntermediateDirectories: true)
        try Data("old one\n\nold two".utf8).write(to: box.file(vendor: .claude, sessionID: "alice"))
        try box.post("new", vendor: .claude, sessionID: "alice")
        XCTAssertTrue(box.withdraw("old one", vendor: .claude, sessionID: "alice"))
        XCTAssertEqual(box.read(vendor: .claude, sessionID: "alice"), "old two\n\nnew")
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "alice"), "old two\n\nnew")
        XCTAssertNil(box.take(vendor: .claude, sessionID: "alice"))
    }

    /// Past the limit, a long notice is cut and the notices after it wait
    /// for the next call.
    func testNoticesPastTheLimitWaitForTheNextCall() throws {
        let long = String(repeating: "x", count: LeaseNoticeBox.maximumBytes + 10)
        try box.post(long, vendor: .claude, sessionID: "alice")
        try box.post("after", vendor: .claude, sessionID: "alice")
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "alice")?.utf8.count, LeaseNoticeBox.maximumBytes)
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "alice"), "after")
    }

    /// Not there, or only part of a paragraph: nothing is taken out.
    func testANoticeNotThereIsNotWithdrawn() throws {
        XCTAssertFalse(box.withdraw("granted", vendor: .claude, sessionID: "alice"))
        try box.post("granted until 12:27", vendor: .claude, sessionID: "alice")
        XCTAssertFalse(box.withdraw("granted", vendor: .claude, sessionID: "alice"))
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "alice"), "granted until 12:27")
    }

    func testTheBoxLivesBesideTheSocket() {
        XCTAssertEqual(
            box.directory.standardizedFileURL,
            directory.appendingPathComponent("run/lease-notices", isDirectory: true).standardizedFileURL)
    }

    /// A session id is the agent's to choose; it never names a path outside
    /// the box.
    func testASessionIdCannotLeaveTheBox() throws {
        for id in ["../escape", "a/b", "", ".", "..", String(repeating: "x", count: 300)] {
            let file = box.file(vendor: .claude, sessionID: id)
            XCTAssertEqual(
                file.deletingLastPathComponent().standardizedFileURL, box.directory.standardizedFileURL,
                id)
            XCTAssertFalse(file.lastPathComponent.contains("/"), id)
            XCTAssertLessThanOrEqual(file.lastPathComponent.utf8.count, 255, id)
        }
        try box.post("x", vendor: .claude, sessionID: "../escape")
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "../escape"), "x")
    }

    /// Two of the helper's threads post at once (the daemon's actor and the
    /// lease desk's) while two bridges take (calls of one session at once):
    /// every notice comes out once. Before 2026-12-01 a post read the file and
    /// wrote it anew, and `tool/notice_model` found both ways that breaks: a
    /// take between the read and the write brought what it took back, and two
    /// posts at once kept only one of them.
    func testNoticesPostedAndTakenAtOnceComeOutOnceEach() throws {
        let box = self.box
        let shared = TakenNotices()
        let perPoster = 400
        let posters = DispatchGroup()
        for poster in 0..<2 {
            DispatchQueue.global().async(group: posters) {
                for k in 0..<perPoster {
                    try? box.post("p\(poster)-\(k)", vendor: .claude, sessionID: "alice")
                }
            }
        }
        let takers = DispatchGroup()
        for _ in 0..<2 {
            DispatchQueue.global().async(group: takers) {
                while true {
                    let over = shared.postersDone
                    if let text = box.take(vendor: .claude, sessionID: "alice") {
                        shared.add(text.components(separatedBy: "\n\n"))
                    } else if over {
                        return
                    }
                }
            }
        }
        posters.wait()
        shared.postersDone = true
        takers.wait()
        let expected = (0..<2).flatMap { poster in (0..<perPoster).map { "p\(poster)-\($0)" } }
        let taken = shared.all
        XCTAssertEqual(taken.count, expected.count, "taken \(taken.count), posted \(expected.count)")
        let lost = Set(expected).subtracting(taken)
        XCTAssertTrue(lost.isEmpty, "lost \(lost.count), such as \(lost.sorted().prefix(3))")
    }

    func testNoBoxIsNoNotice() {
        XCTAssertNil(box.take(vendor: .claude, sessionID: "alice"))
    }
}

/// What the takers of a test took, shared between their threads.
private final class TakenNotices: @unchecked Sendable {
    private let lock = NSLock()
    private var taken: [String] = []
    private var done = false

    var postersDone: Bool {
        get { lock.withLock { done } }
        set { lock.withLock { done = newValue } }
    }

    var all: [String] { lock.withLock { taken } }

    func add(_ notices: [String]) {
        lock.withLock { taken.append(contentsOf: notices) }
    }
}
