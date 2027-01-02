import Foundation
import XCTest
@testable import SaqlumeCore

/// What waits for the routines on events, held against their headers (task
/// 383, the table of section 4 of the design).
final class RoutineEventBookTests: XCTestCase {
    private let key = RoutineKey.of("clean")
    private let rule = "on low_disk_space:began"
    private let t0 = Date(timeIntervalSince1970: 1_798_884_000)

    private func event(_ id: String, at seconds: TimeInterval = 0) -> RoutineEvent {
        RoutineEvent(id: id, kind: "low_disk_space", moment: .began, at: t0.addingTimeInterval(seconds))
    }

    private func book(_ ids: [String]) -> RoutineEventBook {
        var book = RoutineEventBook()
        for id in ids { book.hear(event(id), project: "/p", key: key, rule: rule) }
        return book
    }

    private func header(
        run: String? = nil, attempt: Bool = false, ended: [String] = [], rule: String? = nil, listens: Bool = true
    ) -> RoutineEventBook.Header {
        RoutineEventBook.Header(
            rule: rule ?? self.rule, listens: listens, run: run, hasAttempt: attempt, ended: ended)
    }

    private func waiting(_ book: RoutineEventBook) -> [String]? { book["/p", key]?.waiting.map(\.id) }
    private func taken(_ book: RoutineEventBook) -> [String]? { book["/p", key]?.run?.events.map(\.id) }

    private func afterTaking(_ header: RoutineEventBook.Header) -> RoutineEventBook {
        var book = book(["a", "b"])
        book.take(project: "/p", key: key, run: "clean-3", streak: 2)
        book.hear(event("c"), project: "/p", key: key, rule: rule)
        book.settle(project: "/p", key: key, header)
        return book
    }

    func testARunGoingKeepsItsEvents() {
        let book = afterTaking(header(run: "clean-3", ended: ["clean-2"]))
        XCTAssertEqual(taken(book), ["a", "b"])
        XCTAssertEqual(waiting(book), ["c"])
        XCTAssertEqual(book["/p", key]?.streak, 2)
    }

    func testTheNextOfAnInterruptedRunHasThem() {
        let book = afterTaking(header(run: "clean-4", ended: ["clean-2", "clean-3"]))
        XCTAssertEqual(book["/p", key]?.run?.id, "clean-4")
        XCTAssertEqual(taken(book), ["a", "b"])
    }

    func testASecondTryHasThem() {
        XCTAssertEqual(taken(afterTaking(header(attempt: true, ended: ["clean-3"]))), ["a", "b"])
    }

    func testAnEndedRunLetsThemGo() {
        let book = afterTaking(header(ended: ["clean-2", "clean-3"]))
        XCTAssertNil(taken(book))
        XCTAssertEqual(waiting(book), ["c"])
    }

    func testARunThatNeverBeganGivesThemBack() {
        let book = afterTaking(header(ended: ["clean-2"]))
        XCTAssertNil(taken(book))
        XCTAssertEqual(waiting(book), ["a", "b", "c"])
        XCTAssertEqual(afterTaking(header(run: "clean-9", ended: ["clean-2"]))["/p", key]?.waiting.count, 3)
    }

    func testABeginNotWrittenPutsTheChainBack() {
        var book = book(["a"])
        book.take(project: "/p", key: key, run: "clean-1", streak: 1)
        book.settle(project: "/p", key: key, header(ended: ["clean-1"]))
        book.hear(event("b"), project: "/p", key: key, rule: rule)
        book.take(project: "/p", key: key, run: "clean-2", streak: 2)
        book.giveBack(project: "/p", key: key, run: "clean-1")
        XCTAssertEqual(taken(book), ["b"], "another run's")
        book.giveBack(project: "/p", key: key, run: "clean-2")
        XCTAssertEqual(waiting(book), ["b"])
        XCTAssertEqual(book["/p", key]?.streak, 1)
    }

    func testTheNextTryTakesWhatCameSince() {
        var book = afterTaking(header(attempt: true, ended: ["clean-3"]))
        book.take(project: "/p", key: key, run: "clean-4", streak: nil)
        XCTAssertEqual(taken(book), ["a", "b", "c"])
        XCTAssertEqual(waiting(book), [])
        XCTAssertEqual(book["/p", key]?.streak, 2)
    }

    func testAPauseAndANewRuleLetWhatWaitsGoButNotWhatARunHas() {
        for changed in [header(run: "clean-3", listens: false), header(run: "clean-3", rule: "on battery_low:began")] {
            let book = afterTaking(changed)
            XCTAssertEqual(waiting(book), [])
            XCTAssertEqual(taken(book), ["a", "b"])
            XCTAssertEqual(book["/p", key]?.streak, 0)
        }
    }

    func testNoMoreThanTwoHundredWait() {
        var book = book((1...205).map(String.init))
        XCTAssertEqual(waiting(book)?.count, 200)
        XCTAssertEqual(waiting(book)?.first, "6")
        XCTAssertEqual(book["/p", key]?.dropped, 5)
        book.take(project: "/p", key: key, run: "clean-1", streak: 1)
        XCTAssertEqual(book["/p", key]?.run?.dropped, 5)
        XCTAssertEqual(book["/p", key]?.dropped, 0)
        book.hear(event("last"), project: "/p", key: key, rule: rule)
        book.giveBack(project: "/p", key: key, run: "clean-1")
        XCTAssertEqual(waiting(book)?.count, 200)
        XCTAssertEqual(waiting(book)?.last, "last")
        XCTAssertEqual(book["/p", key]?.dropped, 6)
    }

    func testARoutineThatIsGoneIsForgotten() {
        var book = book(["a"])
        book.keep([.of("other")], of: "/p")
        XCTAssertEqual(book.routines, [:])
    }

    // MARK: - The file

    private func place() throws -> URL {
        let folder = URL(fileURLWithPath: testTemporaryRoot + "/pf-" + UUID().uuidString.prefix(8).lowercased())
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testTheFileIsReadAsItWasWritten() throws {
        let url = try place().appendingPathComponent("routine-events.json")
        let file = RoutineEventFile(url: url)
        file.save()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "nothing to write")
        file.book = book(["a"])
        file.save()
        XCTAssertEqual(RoutineEventFile(url: url).book, file.book)
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
    }

    func testWhatCouldNotBeWrittenIsWrittenLater() throws {
        let folder = try place()
        let url = folder.appendingPathComponent("later/routine-events.json")
        let file = RoutineEventFile(url: url)
        file.book = book(["a"])
        file.save()
        XCTAssertEqual(file.book, book(["a"]))
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        file.save()
        XCTAssertEqual(RoutineEventFile(url: url).book, book(["a"]))
    }

    func testAFileOfNonsenseIsAnEmptyBook() throws {
        let url = try place().appendingPathComponent("routine-events.json")
        try Data("{".utf8).write(to: url)
        XCTAssertEqual(RoutineEventFile(url: url).book, RoutineEventBook())
    }
}
