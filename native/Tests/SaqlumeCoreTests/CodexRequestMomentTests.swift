import Foundation
import XCTest
@testable import SaqlumeCore

/// codex's limits by the moment of the request their numbers came from
/// (review round 2 of task 79): codex takes the numbers from the headers at
/// the start of a request and writes the `token_count` event when the turn's
/// tools are done, so the moment of the numbers is the start of the request
/// — the thread's previous `token_count`, or its turn's `task_started` when
/// later — and not when the line was written.
final class CodexRequestMomentTests: XCTestCase {
    private static let at = Date(timeIntervalSince1970: 1_797_000_000)
    private static let week = at.addingTimeInterval(3 * 86_400)

    /// A 81 from a request at -60, B 97 from a request at 120, then A writes
    /// 82 at 600 from a request that started at 0: the week stays at 97,
    /// and at the next reading too.
    func testALateLineOfAnOldRequestDoesNotRollTheNumberBack() throws {
        let files = try Files()
        defer { files.remove() }
        try files.write("A", [Self.started(-60), Self.count(81, written: 0)])
        try files.write("B", [Self.started(120), Self.count(97, written: 130)])
        let reader = files.reader()
        var book = CodexRateLimitBook()
        _ = book.apply(reader.tokenCounts(of: ["A", "B"]))
        XCTAssertEqual(Self.percent(book), 97)

        try files.append("A", [Self.count(82, written: 600)])
        _ = book.apply(reader.tokenCounts(of: ["A", "B"]))
        XCTAssertEqual(Self.percent(book), 97)
        _ = book.apply(reader.tokenCounts(of: ["A", "B"]))
        XCTAssertEqual(Self.percent(book), 97)
    }

    /// A says 98; B's week is reset early, and B writes 0 and 1 between two
    /// readings: the week is 1, and stays 1 over 720 readings more.
    func testAnEarlyResetFromAnyThreadIsTakenAndStays() throws {
        let files = try Files()
        defer { files.remove() }
        try files.write("A", [Self.started(0), Self.count(98, written: 10)])
        // B's file is there from its thread's start, its counts not yet.
        try files.write("B", [#"{"type":"session_meta","payload":{}}"#])
        let reader = files.reader()
        var book = CodexRateLimitBook()
        _ = book.apply(reader.tokenCounts(of: ["A", "B"]))
        XCTAssertEqual(Self.percent(book), 98)

        try files.append("B", [Self.started(100), Self.count(0, written: 110), Self.count(1, written: 120)])
        _ = book.apply(reader.tokenCounts(of: ["A", "B"]))
        XCTAssertEqual(Self.percent(book), 1)
        for _ in 0 ..< 720 { _ = book.apply(reader.tokenCounts(of: ["A", "B"])) }
        XCTAssertEqual(Self.percent(book), 1)
    }

    /// A 98, B 98 from a request at 10, A 0 from a request at 60; the book
    /// over a restart, and a reading that finds A's 0 and B's old 98: 0,
    /// and 0 again.
    func testARestartKeepsAnEarlyResetOverAnIdleThread() throws {
        let files = try Files()
        defer { files.remove() }
        try files.write("A", [Self.started(0), Self.count(98, written: 5)])
        try files.write("B", [Self.started(10), Self.count(98, written: 15)])
        var book = CodexRateLimitBook()
        let reader = files.reader()
        _ = book.apply(reader.tokenCounts(of: ["A", "B"]))
        try files.append("A", [Self.started(60), Self.count(0, written: 65)])
        _ = book.apply(reader.tokenCounts(of: ["A", "B"]))
        XCTAssertEqual(Self.percent(book), 0)
        let url = files.folder.appendingPathComponent("codex-limits.json")
        try book.save(to: url)

        var restarted = CodexRateLimitBook.load(from: url)
        let fresh = files.reader()
        _ = restarted.apply(fresh.tokenCounts(of: ["A", "B"]))
        XCTAssertEqual(Self.percent(restarted), 0)
        _ = restarted.apply(fresh.tokenCounts(of: ["A", "B"]))
        XCTAssertEqual(Self.percent(restarted), 0)
    }

    /// B's numbers changed from a request at 30; a lagging thread then says
    /// two old numbers in a row, from requests at 20 and 25: neither rolls
    /// the week back.
    func testTwoOldNumbersInARowDoNotRollBack() {
        func week(_ percent: Double, _ seconds: TimeInterval) -> CodexTokenCount {
            CodexTokenCount(limits: .init(
                windows: [.sevenDay: RateLimitWindow(usedPercentage: percent, resetsAt: Self.week)],
                at: Self.at.addingTimeInterval(seconds)))
        }
        var book = CodexRateLimitBook()
        _ = book.apply(["A": week(50, 10), "B": week(60, 30)])
        _ = book.apply(["A": week(51, 20), "B": week(60, 30)])
        XCTAssertEqual(Self.percent(book), 60)
        _ = book.apply(["A": week(52, 25), "B": week(60, 30)])
        XCTAssertEqual(Self.percent(book), 60)
    }

    // MARK: - Support

    private static func percent(_ book: CodexRateLimitBook) -> Double? {
        book.entry?.windows[.sevenDay]?.usedPercentage
    }

    private static func moment(_ seconds: TimeInterval) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: at.addingTimeInterval(seconds))
    }

    /// A turn starting at [seconds], as codex 0.172 writes it.
    static func started(_ seconds: TimeInterval) -> String {
        #"{"timestamp":"\#(moment(seconds))","ordinal":1,"type":"event_msg","payload":{"type":"task_started","turn_attribution":{"turn_id":"t"}}}"#
    }

    /// A `token_count` of the week used [percent], written at [written].
    static func count(_ percent: Double, written: TimeInterval) -> String {
        let reset = Int(week.timeIntervalSince1970)
        return #"{"timestamp":"\#(moment(written))","ordinal":2,"type":"event_msg","payload":{"type":"token_count","info":null,"rate_limits":{"limit_id":"codex","primary":{"used_percent":\#(percent),"window_minutes":10080,"resets_at":\#(reset)},"secondary":null}}}"#
    }

    /// The threads' files of a case.
    struct Files {
        let folder: URL

        init() throws {
            folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("codex-moments-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        func url(_ thread: String) -> URL { folder.appendingPathComponent("\(thread).jsonl") }

        func write(_ thread: String, _ lines: [String]) throws {
            try Data(lines.map { $0 + "\n" }.joined().utf8).write(to: url(thread))
        }

        func append(_ thread: String, _ lines: [String]) throws {
            let handle = try FileHandle(forWritingTo: url(thread))
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(lines.map { $0 + "\n" }.joined().utf8))
            try handle.close()
        }

        func reader() -> DarwinCodexTokenCounts {
            let folder = folder
            return DarwinCodexTokenCounts(rollouts: { threads in
                Dictionary(uniqueKeysWithValues: threads.map {
                    ($0, folder.appendingPathComponent("\($0).jsonl"))
                })
            })
        }

        func remove() { try? FileManager.default.removeItem(at: folder) }
    }
}
