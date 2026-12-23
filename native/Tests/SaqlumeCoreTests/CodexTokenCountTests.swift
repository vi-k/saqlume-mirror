import Foundation
import XCTest
@testable import SaqlumeCore

/// codex's limits and tokens out of the `token_count` events of a thread's
/// file (task 79), the file read on from where it was read last.
final class CodexTokenCountTests: XCTestCase {
    private static let at = Date(timeIntervalSince1970: 1_797_000_000)
    private static let week = Int(at.timeIntervalSince1970) + 3 * 86_400
    private static let fiveHours = Int(at.timeIntervalSince1970) + 3_600

    // MARK: - One event

    /// A plan with only a week writes the week in `primary`: the kind is
    /// the window's length, not its place.
    func testAWeekInPrimaryIsTheWeek() throws {
        let count = try XCTUnwrap(CodexTokenCount.event(Self.line(
            primary: Self.window(34, minutes: 10_080, resets: Self.week))))
        XCTAssertEqual(count.limits, CodexTokenCount.Limits(
            windows: [.sevenDay: RateLimitWindow(usedPercentage: 34, resetsAt: Self.date(Self.week))],
            at: Self.at))
        XCTAssertEqual(count.usage, CodexTokenCount.Usage(
            contextWindow: 475_000,
            last: .init(input: 73_922, cachedInput: 72_320, output: 442, reasoningOutput: 245, total: 74_364),
            at: Self.at))
    }

    /// Five hours and a week, each by its length.
    func testFiveHoursAndAWeek() throws {
        let count = try XCTUnwrap(CodexTokenCount.event(Self.line(
            primary: Self.window(12.5, minutes: 300, resets: Self.fiveHours),
            secondary: Self.window(40, minutes: 10_080, resets: Self.week))))
        XCTAssertEqual(count.limits?.windows, [
            .fiveHour: RateLimitWindow(usedPercentage: 12.5, resetsAt: Self.date(Self.fiveHours)),
            .sevenDay: RateLimitWindow(usedPercentage: 40, resetsAt: Self.date(Self.week)),
        ])
    }

    /// `rate_limits: null`, both windows null (as next to a limit reached),
    /// and a bucket other than the subscription's say no limits; the tokens
    /// of the same event stand.
    func testNullLimitsAndAnotherBucketSayNoLimits() throws {
        for rateLimits in [
            "null",
            #"{"limit_id":"codex","primary":null,"secondary":null}"#,
            #"{"limit_id":"premium","primary":null,"secondary":null}"#,
            #"{"limit_id":"premium","primary":\#(Self.window(5, minutes: 10_080, resets: Self.week)),"secondary":null}"#,
        ] {
            let count = try XCTUnwrap(CodexTokenCount.event(Self.line(rateLimits: rateLimits)), rateLimits)
            XCTAssertNil(count.limits, rateLimits)
            XCTAssertNotNil(count.usage, rateLimits)
        }
    }

    /// An older codex names no bucket: its numbers are the subscription's.
    func testNoBucketIsTheSubscriptions() throws {
        let count = try XCTUnwrap(CodexTokenCount.event(Self.line(
            rateLimits: #"{"primary":\#(Self.window(7, minutes: 10_080, resets: Self.week))}"#)))
        XCTAssertEqual(count.limits?.windows.keys.sorted { $0.rawValue < $1.rawValue }, [.sevenDay])
    }

    /// `info: null`, the first event of a turn, says no tokens.
    func testNullInfoSaysNoTokens() throws {
        let count = try XCTUnwrap(CodexTokenCount.event(Self.line(
            info: "null", primary: Self.window(34, minutes: 10_080, resets: Self.week))))
        XCTAssertNil(count.usage)
        XCTAssertNotNil(count.limits)
    }

    /// A window of a length the bar has no name for, one with no reset or a
    /// reset out of reason, is left out; a percentage past 100 is clamped.
    func testAWindowOutOfReasonIsLeftOut() throws {
        let strange = try XCTUnwrap(CodexTokenCount.event(Self.line(
            primary: Self.window(10, minutes: 60, resets: Self.fiveHours),
            secondary: #"{"used_percent":10,"window_minutes":10080,"resets_at":null}"#)))
        XCTAssertNil(strange.limits)
        let late = try XCTUnwrap(CodexTokenCount.event(Self.line(
            primary: Self.window(10, minutes: 10_080, resets: Self.week + 30 * 86_400))))
        XCTAssertNil(late.limits)
        let over = try XCTUnwrap(CodexTokenCount.event(Self.line(
            primary: Self.window(130, minutes: 10_080, resets: Self.week))))
        XCTAssertEqual(over.limits?.windows[.sevenDay]?.usedPercentage, 100)
    }

    /// A broken line, another event, and a line without a moment are none.
    func testABrokenLineIsNoEvent() {
        let good = Self.line(primary: Self.window(34, minutes: 10_080, resets: Self.week))
        XCTAssertNil(CodexTokenCount.event(Data(good.prefix(good.count / 2))))
        XCTAssertNil(CodexTokenCount.event(Data(#"{"type":"event_msg","payload":{"type":"task_started"}}"#.utf8)))
        XCTAssertNil(CodexTokenCount.event(Data(
            #"{"type":"event_msg","payload":{"type":"token_count","info":null,"rate_limits":null}}"#.utf8)))
    }

    // MARK: - The context

    /// The share of the context is codex's own «Context N% used» (task
    /// 197): of the window less the 12 000 tokens it keeps for prompts and
    /// tools, the tokens of the last request less the same, rounded as codex
    /// rounds what is left, half away from zero. The tokens and the window
    /// are the pair `/status` says.
    func testTheContextIsCodexsOwnShareUsed() {
        for (total, window, used) in [
            (74_364, 475_000, 13.0),
            (148_561, 258_400, 55),
            // Just before codex compacted, and just after.
            (245_030, 258_400, 95),
            (42_987, 258_400, 13),
            // What is left is 12.5%, which codex rounds up to 13.
            (99_500, 112_000, 87),
            (5_000, 258_400, 0),
            (300_000, 258_400, 100),
            // A window no larger than what codex keeps has nothing left.
            (5_000, 12_000, 100),
        ] {
            XCTAssertEqual(
                Self.usage(total: total, window: window).context,
                ContextWindow(usedPercentage: used, totalInputTokens: total, contextWindowSize: window),
                "\(total) of \(window)")
        }
    }

    /// An event without the model's window, or with no tokens, says no
    /// share: codex too says none without the window.
    func testNoWindowOrNoTokensIsNoContext() {
        XCTAssertNil(Self.usage(total: 74_364, window: nil).context)
        XCTAssertNil(Self.usage(total: 0, window: 258_400).context)
    }

    /// The context is the last event's that said tokens: an `info: null`
    /// after it keeps it, and an event without the window takes it away.
    func testTheContextIsTheLastTokensOfTheFile() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("rollout.jsonl")
        let counted = Self.line()
        let none = Self.line(at: Self.at.addingTimeInterval(30), info: "null")
        try (counted + Data("\n".utf8) + none + Data("\n".utf8)).write(to: file)
        let reader = Self.reader(["t1": file])

        XCTAssertEqual(
            reader.tokenCounts(of: ["t1"])["t1"]?.usage?.context,
            ContextWindow(usedPercentage: 13, totalInputTokens: 74_364, contextWindowSize: 475_000))

        let windowless = Self.line(
            at: Self.at.addingTimeInterval(60),
            info: #"{"last_token_usage":{"input_tokens":80000,"cached_input_tokens":0,"output_tokens":10,"reasoning_output_tokens":0,"total_tokens":80010}}"#)
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: windowless + Data("\n".utf8))
        try handle.close()
        XCTAssertNil(reader.tokenCounts(of: ["t1"])["t1"]?.usage?.context)
    }

    // MARK: - A thread's file

    /// The fixture has the form of a real file of codex 0.172 (2026-12-06),
    /// its `token_count` lines as codex wrote them and its words replaced:
    /// a week at 98%, a `rate_limits: null`, the week at 100%, and then an
    /// event of the `premium` bucket with both windows null, which codex
    /// wrote with the limit reached. The limits are the 100%, the tokens the
    /// last event's.
    func testTheFixtureSaysItsLastLimitsAndTokens() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("rollout.jsonl")
        try FileManager.default.copyItem(at: Self.fixture, to: file)
        let reader = Self.reader(["t1": file])

        let count = try XCTUnwrap(reader.tokenCounts(of: ["t1"])["t1"])
        // The 100%'s request started after the count before it.
        XCTAssertEqual(count.limits, CodexTokenCount.Limits(
            windows: [.sevenDay: RateLimitWindow(
                usedPercentage: 100, resetsAt: Date(timeIntervalSince1970: 1_796_890_507))],
            at: try Self.moment("2026-12-06T19:11:48.999Z")))
        XCTAssertEqual(count.usage, CodexTokenCount.Usage(
            contextWindow: 258_400,
            last: .init(input: 148_514, cachedInput: 148_352, output: 47, reasoningOutput: 14, total: 148_561),
            at: try Self.moment("2026-12-06T19:22:59.332Z")))
    }

    /// Of several events the last says the numbers; a line still being
    /// written is read once it is whole; and what was read stands while the
    /// file does not grow.
    func testTheLastEventOfTheFileSaysTheNumbers() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("rollout.jsonl")
        let first = Self.line(primary: Self.window(30, minutes: 10_080, resets: Self.week))
        let second = Self.line(
            at: Self.at.addingTimeInterval(60), primary: Self.window(31, minutes: 10_080, resets: Self.week))
        try (first + Data("\n".utf8) + second + Data("\n".utf8)).write(to: file)
        let reader = Self.reader(["t1": file])

        XCTAssertEqual(reader.tokenCounts(of: ["t1"])["t1"]?.limits?.windows[.sevenDay]?.usedPercentage, 31)

        let third = Self.line(
            at: Self.at.addingTimeInterval(120), primary: Self.window(33, minutes: 10_080, resets: Self.week))
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: third.prefix(40))
        XCTAssertEqual(
            reader.tokenCounts(of: ["t1"])["t1"]?.limits?.windows[.sevenDay]?.usedPercentage, 31,
            "half a line is not read")
        try handle.write(contentsOf: third.dropFirst(40) + Data("\n".utf8))
        try handle.close()
        XCTAssertEqual(reader.tokenCounts(of: ["t1"])["t1"]?.limits?.windows[.sevenDay]?.usedPercentage, 33)
        XCTAssertEqual(reader.tokenCounts(of: ["t1"])["t1"]?.limits?.windows[.sevenDay]?.usedPercentage, 33)
    }

    /// A thread with no event yet, as a fresh one, and a thread whose file
    /// is not found say nothing; a broken line among good ones costs that
    /// line alone.
    func testAFreshThreadSaysNothing() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let fresh = folder.appendingPathComponent("fresh.jsonl")
        try Data(#"{"timestamp":"2026-12-14T00:00:00Z","type":"session_meta","payload":{}}"#.utf8 + [0x0A])
            .write(to: fresh)
        let broken = folder.appendingPathComponent("broken.jsonl")
        let good = Self.line(primary: Self.window(30, minutes: 10_080, resets: Self.week))
        try (good + Data("\n".utf8) + Data(#"{"type":"event_msg","payload":{"type":"token_count","#.utf8)
            + Data("\n".utf8)).write(to: broken)
        let reader = Self.reader(["fresh": fresh, "broken": broken])

        let counts = reader.tokenCounts(of: ["fresh", "broken", "gone"])
        XCTAssertNil(counts["fresh"])
        XCTAssertNil(counts["gone"])
        XCTAssertEqual(counts["broken"]?.limits?.windows[.sevenDay]?.usedPercentage, 30)
    }

    /// A file seen for the first time is read from its last megabyte: what
    /// is older is the conversation's past.
    func testAFileIsFirstReadFromItsEnd() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("rollout.jsonl")
        let old = Self.line(primary: Self.window(10, minutes: 10_080, resets: Self.week))
        let filler = Data(#"{"type":"response_item","payload":{"type":"message"}}"#.utf8 + [0x0A])
        var data = old + Data("\n".utf8)
        while data.count <= DarwinCodexTokenCounts.firstLook { data.append(filler) }
        let last = Self.line(
            at: Self.at.addingTimeInterval(60), primary: Self.window(20, minutes: 10_080, resets: Self.week))
        data.append(last + Data("\n".utf8))
        try data.write(to: file)

        let count = Self.reader(["t1": file]).tokenCounts(of: ["t1"])["t1"]
        XCTAssertEqual(count?.limits?.windows[.sevenDay]?.usedPercentage, 20)

        let none = folder.appendingPathComponent("none.jsonl")
        try (old + Data("\n".utf8) + data.dropFirst(old.count + 1).dropLast(last.count + 1)).write(to: none)
        XCTAssertNil(Self.reader(["t2": none]).tokenCounts(of: ["t2"])["t2"], "the event is past the last megabyte")
    }

    // MARK: - The book

    /// The moment of the numbers is the start of their request: the
    /// thread's previous `token_count`, or its turn's `task_started` when
    /// later; the first count read, with neither before it, keeps its
    /// line's. Both are carried from one reading to the next. The tokens
    /// keep the line's moment (task 197).
    func testTheLimitsTakeTheMomentOfTheirRequest() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("rollout.jsonl")
        func append(_ lines: [Data]) throws {
            if !FileManager.default.fileExists(atPath: file.path) { try Data().write(to: file) }
            let handle = try FileHandle(forWritingTo: file)
            try handle.seekToEnd()
            for line in lines { try handle.write(contentsOf: line + Data("\n".utf8)) }
            try handle.close()
        }
        let week = Self.window(30, minutes: 10_080, resets: Self.week)
        let reader = Self.reader(["t1": file])
        func moments() -> (limits: Date?, usage: Date?) {
            let count = reader.tokenCounts(of: ["t1"])["t1"]
            return (count?.limits?.at, count?.usage?.at)
        }

        try append([Self.line(at: Self.at, primary: week)])
        XCTAssertEqual(moments().limits, Self.at, "the first count read: its line's")

        try append([Self.line(at: Self.at.addingTimeInterval(600), primary: week)])
        XCTAssertEqual(moments().limits, Self.at, "after the previous count, carried over")

        try append([
            Self.started(at: Self.at.addingTimeInterval(700)),
            Self.line(at: Self.at.addingTimeInterval(900), primary: week),
        ])
        XCTAssertEqual(moments().limits, Self.at.addingTimeInterval(700), "the turn started later")

        try append([Self.started(at: Self.at.addingTimeInterval(800))])
        try append([Self.line(at: Self.at.addingTimeInterval(1_000), primary: week)])
        let last = moments()
        XCTAssertEqual(last.limits, Self.at.addingTimeInterval(900), "the previous count is later than the turn")
        XCTAssertEqual(last.usage, Self.at.addingTimeInterval(1_000), "the tokens keep the line's")
    }

    /// B's numbers from a request at 10, then A's 81 written later from a
    /// request at 5: the week stays at 97 (review round 1 of task 79).
    func testAnEarlierRequestDoesNotRollTheNumberBack() {
        var book = CodexRateLimitBook()
        XCTAssertEqual(book.apply(Self.week(97, after: 10)), .changed)
        XCTAssertEqual(book.apply(Self.week(81, after: 5)), .confirmed)
        XCTAssertEqual(book.entry?.windows[.sevenDay]?.usedPercentage, 97)
        XCTAssertEqual(book.entry?.receivedAt, Self.at.addingTimeInterval(10))
    }

    /// A later request that says a five hours' window whose reset is before
    /// the one on file, as after hours of waiting, leaves the window on
    /// file: a window gone by.
    func testAWindowGoneByIsLeftOut() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("codex-limits.json")
        let r2 = Self.at.addingTimeInterval(4 * 3_600)
        var saved = CodexRateLimitBook()
        _ = saved.apply(.init(windows: [.fiveHour: RateLimitWindow(usedPercentage: 10, resetsAt: r2)], at: Self.at))
        try saved.save(to: url)
        var book = CodexRateLimitBook.load(from: url)

        let gone = CodexTokenCount.Limits(
            windows: [.fiveHour: RateLimitWindow(
                usedPercentage: 60, resetsAt: Self.at.addingTimeInterval(-2 * 3_600))],
            at: Self.at.addingTimeInterval(60))
        XCTAssertEqual(book.apply(gone), .confirmed)
        XCTAssertEqual(book.entry?.windows[.fiveHour], RateLimitWindow(usedPercentage: 10, resetsAt: r2))
    }

    /// After a restart the file's moment is the latest heard: a request
    /// before it changes nothing, a later one is taken as it is.
    func testAfterARestartAnEarlierRequestChangesNothing() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("codex-limits.json")
        var saved = CodexRateLimitBook()
        _ = saved.apply(Self.week(34, after: 0))
        try saved.save(to: url)
        var book = CodexRateLimitBook.load(from: url)

        XCTAssertEqual(book.apply(Self.week(30, after: -60)), .confirmed)
        XCTAssertEqual(book.apply(Self.week(30, after: 0)), .confirmed, "the file's own moment")
        XCTAssertEqual(book.entry?.windows[.sevenDay]?.usedPercentage, 34)
        XCTAssertEqual(book.apply(Self.week(35, after: 60)), .changed)
        XCTAssertEqual(book.entry?.windows[.sevenDay]?.usedPercentage, 35)
    }

    /// A week reset early, its reset where it was, said by a later request
    /// of any thread, is taken; a later request repeating the numbers moves
    /// neither them nor `receivedAt`, which never goes back.
    func testAnEarlyResetOfALaterRequestIsTaken() {
        var book = CodexRateLimitBook()
        _ = book.apply(Self.week(98, after: 0))
        XCTAssertEqual(book.apply(Self.week(0, after: 60)), .changed)
        XCTAssertEqual(book.entry?.windows[.sevenDay]?.usedPercentage, 0)
        XCTAssertEqual(book.apply(Self.week(0, after: 120)), .checked)
        XCTAssertEqual(book.entry?.receivedAt, Self.at.addingTimeInterval(60))
        XCTAssertEqual(book.entry?.checkedAt, Self.at.addingTimeInterval(120))
    }

    /// A later reset is the next window, taken whole with its lower number;
    /// a window an event does not say stays.
    func testANewWindowIsTakenWhole() {
        var book = CodexRateLimitBook()
        let five = RateLimitWindow(usedPercentage: 12, resetsAt: Self.date(Self.fiveHours))
        _ = book.apply(.init(
            windows: [.fiveHour: five, .sevenDay: RateLimitWindow(usedPercentage: 90, resetsAt: Self.date(Self.week))],
            at: Self.at))
        let nextWeek = RateLimitWindow(usedPercentage: 3, resetsAt: Self.date(Self.week + 7 * 86_400))
        XCTAssertEqual(book.apply(.init(windows: [.sevenDay: nextWeek], at: Self.at.addingTimeInterval(60))), .changed)
        XCTAssertEqual(book.entry?.windows, [.fiveHour: five, .sevenDay: nextWeek])
    }

    /// Two threads read in one cycle: the earlier request is taken first,
    /// whichever thread comes first in the reading, so the later one's
    /// numbers stand; a thread with no limits, as of `premium` or `null`,
    /// is none.
    func testTwoThreadsOfOneReadingAreTakenInTheirRequestsOrder() {
        var book = CodexRateLimitBook()
        let counts: [String: CodexTokenCount] = [
            "late": CodexTokenCount(limits: Self.week(50, after: 0)),
            "early": CodexTokenCount(limits: Self.week(52, after: -600)),
            "premium": CodexTokenCount(),
        ]
        XCTAssertEqual(book.apply(counts), .changed)
        XCTAssertEqual(book.entry?.windows[.sevenDay]?.usedPercentage, 50)
        XCTAssertEqual(book.entry?.receivedAt, Self.at)
        XCTAssertEqual(book.apply(counts), .confirmed, "the same reading again")
    }

    /// The file keeps the numbers over a restart, and a book with nothing
    /// writes nothing.
    func testTheBookOutlivesARestart() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("codex-limits.json")
        var empty = CodexRateLimitBook()
        try empty.save(to: url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))

        var book = CodexRateLimitBook()
        _ = book.apply(.init(
            windows: [
                .fiveHour: RateLimitWindow(usedPercentage: 12, resetsAt: Self.date(Self.fiveHours)),
                .sevenDay: RateLimitWindow(usedPercentage: 40, resetsAt: Self.date(Self.week)),
            ],
            at: Self.at))
        XCTAssertTrue(book.unsaved)
        try book.save(to: url)
        XCTAssertFalse(book.unsaved)
        var loaded = CodexRateLimitBook.load(from: url)
        XCTAssertEqual(loaded.entry, book.entry)
        XCTAssertEqual(loaded.apply(.init(windows: [:], at: Self.at.addingTimeInterval(-1))), .confirmed)
        XCTAssertEqual(CodexRateLimitBook.load(from: folder.appendingPathComponent("none.json")).entry, nil)
    }

    // MARK: - Support

    private static let fixture = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/codex/rollout-token-counts.jsonl")

    private static func reader(_ files: [String: URL]) -> DarwinCodexTokenCounts {
        DarwinCodexTokenCounts(rollouts: { threads in files.filter { threads.contains($0.key) } })
    }

    private static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("codex-token-counts-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// The week, used [percent], said [seconds] after `at`.
    private static func week(_ percent: Double, after seconds: TimeInterval, reset: Int = week) -> CodexTokenCount.Limits {
        .init(
            windows: [.sevenDay: RateLimitWindow(usedPercentage: percent, resetsAt: date(reset))],
            at: at.addingTimeInterval(seconds))
    }

    private static func date(_ seconds: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(seconds)) }

    private static func usage(total: Int, window: Int?) -> CodexTokenCount.Usage {
        CodexTokenCount.Usage(
            contextWindow: window,
            last: .init(input: total, cachedInput: 0, output: 0, reasoningOutput: 0, total: total),
            at: at)
    }

    private static func moment(_ text: String) throws -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return try XCTUnwrap(formatter.date(from: text))
    }

    private static func window(_ percent: Double, minutes: Int, resets: Int) -> String {
        #"{"used_percent":\#(percent),"window_minutes":\#(minutes),"resets_at":\#(resets)}"#
    }

    /// A turn's start as codex 0.172 writes it.
    private static func started(at: Date) -> Data {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return Data(#"{"timestamp":"\#(formatter.string(from: at))","ordinal":1,"type":"event_msg","payload":{"type":"task_started","turn_attribution":{"turn_id":"t"}}}"#.utf8)
    }

    /// One `token_count` line as codex 0.172 writes it.
    private static func line(
        at: Date = at,
        info: String? = nil,
        primary: String = "null",
        secondary: String = "null",
        rateLimits: String? = nil
    ) -> Data {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let info = info ?? #"{"total_token_usage":{"input_tokens":465426,"cached_input_tokens":405120,"cache_write_input_tokens":0,"output_tokens":3654,"reasoning_output_tokens":785,"total_tokens":469080},"last_token_usage":{"input_tokens":73922,"cached_input_tokens":72320,"cache_write_input_tokens":0,"output_tokens":442,"reasoning_output_tokens":245,"total_tokens":74364},"last_usage_includes_reasoning":true,"model_context_window":475000}"#
        let limits = rateLimits ?? #"{"limit_id":"codex","limit_name":null,"primary":\#(primary),"secondary":\#(secondary),"credits":{"has_credits":false,"unlimited":false,"balance":"0"},"individual_limit":null,"spend_control_reached":null,"plan_type":"prolite","rate_limit_reached_type":null}"#
        return Data(#"{"timestamp":"\#(formatter.string(from: at))","ordinal":100,"type":"event_msg","payload":{"type":"token_count","info":\#(info),"rate_limits":\#(limits)}}"#.utf8)
    }
}
