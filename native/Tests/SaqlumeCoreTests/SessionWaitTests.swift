import Foundation
import XCTest
@testable import SaqlumeCore

/// What a session says it waits for (task 529): which turns keep the word,
/// which take it, and what stays the same wait.
final class SessionWaitTests: XCTestCase {
    private static let base = Date(timeIntervalSince1970: 2_000_000_000)
    private static let process = HookEvent.Process(ProcessIdentity(pid: 41, startTime: 7, uid: getuid()))
    private static let other = HookEvent.Process(ProcessIdentity(pid: 42, startTime: 9, uid: getuid()))

    private func at(_ seconds: TimeInterval) -> Date { Self.base.addingTimeInterval(seconds) }

    /// A session told at 10 what it waits for, in a turn the owner began at
    /// 0, and ended the turn at 20.
    private func waiting(
        _ whom: SessionWait.Whom = .own, overdueIn: TimeInterval? = 3600, tasks: [String] = ["build"],
        timers: Int = 0, others: Set<String> = []
    ) -> SessionWaitState {
        var state = SessionWaitState(touchedAt: at(0))
        state.turnBegan(at: at(0), byOwner: true)
        state.say(whom, what: "сборка", overdueIn: overdueIn, at: at(10), uptime: 10, alive: [])
        stop(&state, 20, silent: false, tasks: tasks, timers: timers, others: others)
        return state
    }

    private func stop(
        _ state: inout SessionWaitState, _ moment: TimeInterval, silent: Bool, tasks: [String] = ["build"],
        timers: Int = 0, others: Set<String> = [], resumed: Bool = false
    ) {
        state.stopped(
            at: at(moment), silent: silent, tasks: tasks, timers: timers, process: Self.process, others: others,
            resumed: resumed)
    }

    func testAWordStandsFromTheEndOfItsTurn() {
        var state = SessionWaitState(touchedAt: at(0))
        state.turnBegan(at: at(0), byOwner: true)
        state.say(.own, what: "сборка", overdueIn: nil, at: at(10), uptime: 10, alive: [])
        XCTAssertEqual(state.word?.stands, false)
        stop(&state, 20, silent: false)
        XCTAssertEqual(state.word?.stands, true)
        XCTAssertEqual(state.word?.since?.date, at(20))
        XCTAssertEqual(state.word?.basis, ["build"])
    }

    func testTheOwnersMessageTakesTheWord() {
        var state = waiting()
        state.turnBegan(at: at(30), byOwner: true)
        XCTAssertNil(state.word)
    }

    /// A session that may be ended waits for nothing it named before, not
    /// even once the guard takes back a `Stop` heard late (task 621).
    func testTheEndOfTheWorkTakesTheWordForGood() {
        var state = waiting()
        state.finished(at: at(25))
        XCTAssertNil(state.word)
        state.sentBack(at: at(20))
        XCTAssertNil(state.word)

        var later = waiting()
        later.finished(at: at(5))
        XCTAssertEqual(later.word?.what, "сборка", "said after it")
    }

    /// The word passed to the helper before the message it answers is heard.
    func testTheOrderIsTheMomentsNotTheComing() {
        var state = SessionWaitState(touchedAt: at(0))
        state.say(.own, what: "сборка", overdueIn: nil, at: at(10), uptime: 10, alive: [])
        state.turnBegan(at: at(5), byOwner: true)
        XCTAssertNotNil(state.word)
    }

    func testASilentTurnOfANoticeKeepsTheSameWait() {
        var state = waiting(tasks: ["build", "tests"])
        state.turnBegan(at: at(30), byOwner: false)
        XCTAssertEqual(state.word?.stands, false)
        stop(&state, 40, silent: true, tasks: ["tests"])
        XCTAssertEqual(state.word?.stands, true)
        XCTAssertEqual(state.word?.since?.date, at(20))
        XCTAssertEqual(state.word?.term?.seconds, 3600)
    }

    /// «Пушить?» is said to the owner, however short.
    func testATurnThatSpokeTakesTheWord() {
        var state = waiting()
        state.turnBegan(at: at(30), byOwner: false)
        stop(&state, 40, silent: false)
        XCTAssertNil(state.word)
    }

    /// The beginning of the notice's turn was lost: what the turn before it
    /// said is not its own.
    func testASilentTurnWithNoStartHeardKeepsTheWord() {
        var state = waiting()
        XCTAssertTrue(state.keepsAWord(afterStopAt: at(40), silent: true))
        stop(&state, 40, silent: true)
        XCTAssertEqual(state.word?.stands, true)
        XCTAssertEqual(state.word?.since?.date, at(20))
        XCTAssertEqual(state.word?.term?.seconds, 3600)
    }

    /// The beginning of the notice's turn was lost, and the session said the
    /// same again: one wait still, with its limit and what the owner saw.
    func testTheSameWaitSaidAgainWithNoStartHeardStaysThatWait() {
        for whom in [SessionWait.Whom.own, .owner] {
            var state = waiting(whom)
            state.word?.seen = true
            state.say(whom, what: "сборка", overdueIn: nil, at: at(35), uptime: 35, alive: ["build"])
            XCTAssertEqual(state.word?.stands, true)
            stop(&state, 40, silent: false)
            XCTAssertEqual(state.word?.since?.date, at(20))
            XCTAssertEqual(state.word?.term?.seconds, 3600)
            XCTAssertEqual(state.word?.seen, true)
        }
    }

    /// The beginning of the turn was lost, the session asked something, and
    /// the guard sent it back: the wait before must not hide the question.
    func testAQuestionWithNoStartHeardIsNotHiddenByTheGuardsReturn() {
        for sentBackFirst in [false, true] {
            var state = waiting()
            if sentBackFirst { state.sentBack(at: at(40.2)) }
            stop(&state, 40, silent: false)
            if !sentBackFirst { state.sentBack(at: at(40.2)) }
            stop(&state, 50, silent: true, resumed: true)
            XCTAssertNil(state.word, "\(sentBackFirst)")
        }
    }

    /// The work beside a question ended, and the session asks the same again:
    /// one the owner has seen does not call them twice.
    func testTheSameQuestionAfterItsWorkIsTheSameWait() {
        for sentBack in [false, true] {
            var state = waiting(.owner, overdueIn: nil)
            state.word?.seen = true
            state.turnBegan(at: at(30), byOwner: false)
            if sentBack {
                stop(&state, 32, silent: false, tasks: [])
                state.sentBack(at: at(32.1))
            }
            state.say(.owner, what: "сборка", overdueIn: nil, at: at(35), uptime: 35, alive: [])
            stop(&state, 40, silent: false, tasks: [])
            XCTAssertEqual(state.word?.since?.date, at(20), "\(sentBack)")
            XCTAssertEqual(state.word?.seen, true, "\(sentBack)")
        }
    }

    /// Another program's hook sent the turn back, and the session answered
    /// it aloud: the word of that turn stands, by the same beginning. A
    /// message of the owner's or a notice's turn between them is another turn.
    func testATurnAnotherHookSentBackKeepsItsWord() {
        for whom in [SessionWait.Whom.own, .owner] {
            var state = waiting(whom)
            stop(&state, 40, silent: false, resumed: true)
            XCTAssertEqual(state.word?.stands, true)
            XCTAssertEqual(state.word?.since?.date, at(20))
            state.turnBegan(at: at(50), byOwner: false)
            stop(&state, 60, silent: false, resumed: true)
            XCTAssertNil(state.word)
        }
        var state = waiting()
        state.turnBegan(at: at(30), byOwner: true)
        stop(&state, 40, silent: false, resumed: true)
        XCTAssertNil(state.word)
    }

    func testAStopWithNoStartHeardGoesByTheStopBefore() {
        var state = waiting()
        stop(&state, 40, silent: false)
        XCTAssertNil(state.word)
        state = waiting()
        state.say(.owner, what: "ответ", overdueIn: nil, at: at(30), uptime: 30, alive: [])
        stop(&state, 40, silent: false)
        XCTAssertEqual(state.word?.whom, .owner)
        XCTAssertEqual(state.word?.since?.date, at(40))
    }

    /// The question is asked before the guard sends the turn back, and the
    /// next `Stop` is empty, as the guard asks: the word of the turn before
    /// must not hide the question.
    func testAQuestionBeforeTheGuardsReturnIsNotSilence() {
        for sentBackFirst in [false, true] {
            var state = waiting()
            state.turnBegan(at: at(30), byOwner: false)
            if sentBackFirst { state.sentBack(at: at(40.2)) }
            stop(&state, 40, silent: false)
            if !sentBackFirst { state.sentBack(at: at(40.2)) }
            XCTAssertEqual(state.word?.carriedAt?.date, at(30), "\(sentBackFirst)")
            stop(&state, 50, silent: true)
            XCTAssertNil(state.word, "\(sentBackFirst)")
        }
    }

    func testTheSameWaitSaidAgainStaysThatWait() {
        for sentBack in [false, true] {
            var state = waiting(tasks: ["build", "tests"])
            state.word?.seen = true
            state.turnBegan(at: at(30), byOwner: false)
            if sentBack {
                stop(&state, 40, silent: false, tasks: ["tests"])
                state.sentBack(at: at(40))
            }
            state.say(.own, what: "сборка", overdueIn: 7200, at: at(45), uptime: 45, alive: ["tests"])
            XCTAssertNotNil(state.word?.carriedAt)
            stop(&state, 50, silent: !sentBack, tasks: ["tests"])
            XCTAssertEqual(state.word?.stands, true, "\(sentBack)")
            XCTAssertEqual(state.word?.since?.date, at(20))
            XCTAssertEqual(state.word?.term?.seconds, 3600)
            XCTAssertEqual(state.word?.seen, true)
        }
    }

    /// One build follows another, and the session says the same words: the
    /// turn ended on other work than the wait began with, another wait.
    func testTheSameWordsOverOtherWorkAreAnotherWait() {
        var state = waiting(tasks: ["build"])
        state.word?.seen = true
        state.turnBegan(at: at(30), byOwner: false)
        state.say(.own, what: "сборка", overdueIn: 7200, at: at(35), uptime: 35, alive: ["build"])
        stop(&state, 40, silent: false, tasks: ["build2"])
        XCTAssertEqual(state.word?.since?.date, at(40))
        XCTAssertEqual(state.word?.term?.seconds, 7200)
        XCTAssertEqual(state.word?.term?.from.date, at(35))
        XCTAssertEqual(state.word?.basis, ["build2"])
        XCTAssertEqual(state.word?.seen, false)
    }

    func testAnotherWaitIsAnother() {
        for (whom, what, alive) in [
            (SessionWait.Whom.own, "тесты", Set(["build"])), (.owner, "сборка", ["build"]), (.own, "сборка", ["tests"]),
        ] {
            var state = waiting()
            state.word?.seen = true
            state.turnBegan(at: at(30), byOwner: false)
            state.say(whom, what: what, overdueIn: nil, at: at(35), uptime: 35, alive: alive)
            stop(&state, 40, silent: false, tasks: Array(alive))
            XCTAssertEqual(state.word?.since?.date, at(40), what)
            XCTAssertEqual(state.word?.seen, false, what)
        }
    }

    func testTheTimeGoesWithTheWorkItWasGivenFor() {
        var state = waiting(tasks: ["build"], timers: 1)
        XCTAssertEqual(state.word?.basis, ["build"])
        state.turnBegan(at: at(30), byOwner: false)
        stop(&state, 40, silent: true, tasks: [], timers: 1)
        XCTAssertNil(state.word?.term?.seconds)
        XCTAssertEqual(state.word?.stands, true)
    }

    func testTheTimeStaysWithAReviewAndWithNothingNamed() {
        for others in [Set([SessionWaitState.review]), []] {
            var state = waiting(tasks: [], others: others)
            state.turnBegan(at: at(30), byOwner: false)
            stop(&state, 40, silent: true, tasks: [], others: others)
            XCTAssertEqual(state.word?.term?.seconds, 3600)
        }
        var timer = waiting(tasks: [], timers: 1)
        XCTAssertEqual(timer.word?.basis, [SessionWaitState.timer])
        timer.turnBegan(at: at(30), byOwner: false)
        stop(&timer, 40, silent: true, tasks: [], timers: 1)
        XCTAssertEqual(timer.word?.term?.seconds, 3600)
    }

    func testTimersLiveInTheirProcess() {
        var state = waiting(tasks: [], timers: 1)
        XCTAssertTrue(state.hasTimers(in: Self.process))
        XCTAssertFalse(state.hasTimers(in: Self.other))
        XCTAssertFalse(state.hasTimers(in: nil))
        state.turnBegan(at: at(30), byOwner: false)
        stop(&state, 40, silent: true, tasks: [])
        XCTAssertFalse(state.hasTimers(in: Self.process))
    }

    func testACutTakesTheWord() {
        var state = waiting()
        state.turnBegan(at: at(30), byOwner: false)
        state.cut(at: at(35))
        XCTAssertNil(state.word)
    }

    /// The guard asks beside the `Stop`: before it is heard or after.
    func testTheGuardsQuestionDoesNotDependOnTheOrder() {
        for silent in [false, true] {
            var state = waiting()
            state.turnBegan(at: at(30), byOwner: false)
            XCTAssertEqual(state.keepsAWord(afterStopAt: at(40.1), silent: silent), silent)
            stop(&state, 40, silent: silent)
            XCTAssertEqual(state.keepsAWord(afterStopAt: at(40.1), silent: silent), silent)
        }
    }

    func testTheMacsSleepIsNoTimeOfTheWait() throws {
        let word = try XCTUnwrap(waiting().word)
        XCTAssertEqual(word.until(now: at(1000), uptime: 1000), at(3610))
        XCTAssertEqual(word.until(now: at(30_000), uptime: 2000), at(3610 + 28_000))
        // Another boot's clock says nothing of this one's sleep.
        XCTAssertEqual(word.until(now: at(30_000), uptime: 3), at(3610))
        XCTAssertNil(waiting(overdueIn: nil).word?.until(now: at(1000), uptime: 1000))
    }

    /// The window names a wait by its beginning: the same before a restart
    /// and after it.
    func testAWaitKeepsItsNameOnDisk() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("summaries.json")
        for step in 0..<200 {
            let moment = Self.base.addingTimeInterval(Double(step) * 1.0137 + 0.7004)
            let book = SessionSummaryBook(url: url, now: moment)
            let id = "s\(step)"
            book.changeWait(vendor: .claude, sessionID: id, at: moment, creating: true) {
                $0.say(.own, what: "сборка", overdueIn: 60, at: moment, uptime: 1, alive: [])
                $0.stopped(
                    at: moment.addingTimeInterval(0.0333), silent: true, tasks: ["a"], timers: 0,
                    process: Self.process, others: [])
            }
            let before = try XCTUnwrap(book.wait(vendor: .claude, ids: [id]))
            let after = SessionSummaryBook(url: url, now: moment).wait(vendor: .claude, ids: [id])
            XCTAssertEqual(after, before)
            XCTAssertEqual(
                try ProtocolCodec.wireMoment(XCTUnwrap(after?.word?.since).date),
                try ProtocolCodec.wireMoment(XCTUnwrap(before.word?.since).date))
        }
    }

    func testABookWithNoWaitsReadsAndOneThatDoesNotReadLosesNoSummary() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("summaries.json")
        let book = SessionSummaryBook(url: url, now: at(0))
        try book.set(vendor: .claude, sessionID: "s", overall: "цель", now: nil, at: at(0))
        XCTAssertNil(book.wait(vendor: .claude, ids: ["s"]))
        XCTAssertNil(book.changeWait(vendor: .claude, sessionID: "s", at: at(1)) { $0.knows = true })
        var file = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertNil(file["waits"])
        file["waits"] = ["claude:s": ["word": 3]]
        try JSONSerialization.data(withJSONObject: file).write(to: url)
        XCTAssertEqual(SessionSummaryBook(url: url, now: at(1)).summary(vendor: .claude, ids: ["s"])?.overall, "цель")
    }

    func testAWaitNobodyTouchedIsForgotten() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("summaries.json")
        SessionSummaryBook(url: url, now: at(0))
            .changeWait(vendor: .claude, sessionID: "s", at: at(0), creating: true) { $0.knows = true }
        XCTAssertNotNil(SessionSummaryBook(url: url, now: at(60)).wait(vendor: .claude, ids: ["s"]))
        XCTAssertNil(SessionSummaryBook(url: url, now: at(4 * 24 * 3600)).wait(vendor: .claude, ids: ["s"]))
    }
}
