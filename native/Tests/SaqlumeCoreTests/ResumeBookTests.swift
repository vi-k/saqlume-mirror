import Foundation
import XCTest
@testable import SaqlumeCore

/// Which sessions go on by themselves after an error, and when (task 642).
final class ResumeBookTests: XCTestCase {
    private let one = "claude 1"
    private let two = "claude 2"
    private let codex = "codex 3"
    /// Every case begins here; `t` is seconds from it.
    private static let start = Date(timeIntervalSince1970: 1_800_000_000)
    private var book = ResumeBook()
    private var world = ResumeWorld(now: start)
    private var episodes = 0

    override func setUp() {
        book = ResumeBook()
        book.enable(true, at: t(-1_000))
        world = ResumeWorld(now: t(0), rows: [
            one: ResumeRow(mayGoOn: true, login: "c1", startedAt: t(-900)),
            two: ResumeRow(mayGoOn: true, login: "c1", startedAt: t(-900)),
            codex: ResumeRow(mayGoOn: true, startedAt: t(-900)),
        ])
        episodes = 0
    }

    private func t(_ seconds: TimeInterval) -> Date { Self.start.addingTimeInterval(seconds) }

    private func fail(_ holder: String, _ cause: ResumeCause, at: TimeInterval, resets: TimeInterval? = nil) {
        episodes += 1
        book.failed(
            holder, cause: cause, at: t(at), resetsAt: resets.map(t), episode: "e\(episodes)",
            row: world.rows[holder])
    }

    /// Who is told at [at], their words not sent.
    private func told(_ at: TimeInterval) -> [String] {
        world.now = t(at)
        return book.tick(world).map(\.holder)
    }

    /// Tells whoever is due at [at], the words gone and their turn begun.
    @discardableResult
    private func goOn(_ at: TimeInterval) -> [String] {
        world.now = t(at)
        let steps = book.tick(world)
        for step in steps {
            book.sends(step, at: t(at))
            book.began(step.holder, ours: true, at: t(at + 1))
            book.sent(step, .went, at: t(at + 1))
        }
        return steps.map(\.holder)
    }

    private func poll(_ at: TimeInterval, _ used: Double, resets: TimeInterval? = nil, login: String = "c1") {
        world.limits["claude \(login)"] = ResumeLimits(
            polledAt: t(at), windows: [.init(used: 12, resetsAt: t(90_000)), .init(used: used, resetsAt: resets.map(t))])
    }

    // MARK: - The limit

    func testALimitWithNoPollWaitsForItsResetAndAMinute() {
        fail(one, .limit, at: 0, resets: 1_000)
        XCTAssertEqual(book.resuming(one)?.why, ResumeBook.Why.limit.rawValue)
        XCTAssertEqual(told(1_059), [])
        XCTAssertEqual(told(1_060), [one])
    }

    func testAPollWithRoomGoesBeforeTheReset() {
        fail(one, .limit, at: 0, resets: 10_000)
        poll(30, 5)
        XCTAssertEqual(told(90), [], "asked too soon after the error")
        poll(120, 5)
        XCTAssertEqual(told(121), [one])
    }

    func testALimitStillFullAfterTheResetItNamedIsWaitedFor() {
        fail(one, .limit, at: 0, resets: 1_000)
        poll(1_100, 100, resets: 5_000)
        XCTAssertEqual(told(1_200), [])
        poll(4_900, 100, resets: 5_000)
        XCTAssertEqual(told(5_059), [])
        XCTAssertEqual(told(5_060), [one])
    }

    /// A model may have a limit the poll does not show: the session does not
    /// knock at every poll.
    func testAPollThatWasWrongIsNotBelievedTillTheReset() {
        fail(one, .limit, at: 0, resets: 10_000)
        poll(120, 5)
        XCTAssertEqual(goOn(121), [one])
        fail(one, .limit, at: 125, resets: 10_000)
        poll(420, 5)
        XCTAssertEqual(told(421), [])
        poll(10_055, 5)
        XCTAssertEqual(told(10_059), [])
        XCTAssertEqual(told(10_060), [one])
    }

    func testRefusalsByTheLimitAreNoAttempts() {
        var at: TimeInterval = 0
        for _ in 0 ..< 6 {
            fail(one, .limit, at: at, resets: at + 100)
            at += 160
            XCTAssertEqual(goOn(at), [one])
            at += 5
        }
        XCTAssertEqual(book.entry(one)?.attempts, 0)
    }

    func testALimitWithNoResetIsTriedWithGrowingPauses() {
        fail(one, .limit, at: 0)
        XCTAssertEqual(told(899), [])
        XCTAssertEqual(goOn(900), [one])
        fail(one, .limit, at: 905)
        XCTAssertEqual(told(905 + 3_599), [])
        XCTAssertEqual(goOn(905 + 3_600), [one])
        fail(one, .limit, at: 5_000)
        XCTAssertEqual(told(5_000 + 10_799), [])
        XCTAssertEqual(told(5_000 + 10_800), [one])
    }

    func testTheAccountsWaitedForAreThoseOfTheLimit() {
        fail(one, .limit, at: 0, resets: 1_000)
        fail(codex, .connection, at: 0)
        XCTAssertEqual(book.awaitedAccounts, ["claude c1"])
        book.ended(one, answered: true, at: t(10))
        XCTAssertEqual(book.awaitedAccounts, [])
    }

    // MARK: - The connection

    func testAConnectionGoesOnOnceTheServerAnswers() {
        fail(one, .connection, at: 0)
        XCTAssertEqual(told(300), [])
        book.answered("claude", at: t(301))
        XCTAssertEqual(told(302), [one])
    }

    func testAnotherSessionsStepSaysTheServerAnswers() {
        fail(one, .connection, at: 0)
        book.stepped(codex, at: t(5))
        XCTAssertEqual(told(6), [], "another agent's server")
        book.stepped(two, at: t(7))
        XCTAssertEqual(told(8), [one])
    }

    func testNobodyIsToldAsleepOrWithNoNames() {
        fail(one, .connection, at: 0)
        book.answered("claude", at: t(5))
        world.awake = false
        XCTAssertEqual(told(10), [])
        world.awake = true
        world.hasNameService = false
        XCTAssertEqual(told(11), [])
        world.hasNameService = true
        XCTAssertEqual(told(12), [one])
    }

    func testTheServerIsAskedLessAndLessOften() {
        fail(one, .connection, at: 0)
        var asked: [Int] = []
        for second in 0 ... 200 {
            world.now = t(TimeInterval(second))
            for agent in book.serversToAsk(world) {
                XCTAssertEqual(agent, "claude")
                asked.append(second)
                book.asks(agent, at: world.now)
            }
        }
        XCTAssertEqual(asked, [5, 15, 30, 90, 150])
        book.answered("claude", at: t(150))
        world.now = t(400)
        XCTAssertEqual(book.serversToAsk(world), [])
        // An error since begins the count anew.
        fail(two, .connection, at: 400)
        world.now = t(405)
        XCTAssertEqual(book.serversToAsk(world), ["claude"])
    }

    func testNobodyAsksTheServerForAnotherError() {
        fail(one, .limit, at: 0)
        fail(two, .overload, at: 0)
        world.now = t(100)
        XCTAssertEqual(book.serversToAsk(world), [])
    }

    /// Our question may fail where the agent's own works: one session tries.
    func testOneSessionTriesAServerNobodyKnowsToAnswer() {
        fail(one, .connection, at: 0)
        fail(two, .connection, at: 1)
        XCTAssertEqual(told(599), [])
        XCTAssertEqual(goOn(620), [one])
        XCTAssertEqual(told(660), [], "the others wait for how it goes")
        fail(one, .connection, at: 700)
        XCTAssertEqual(book.entry(one)?.attempts, 0, "a try is no attempt")
        XCTAssertEqual(goOn(730), [two])
        book.stepped(two, at: t(740))
        XCTAssertEqual(told(760), [one], "it answers")
    }

    func testThreeErrorsInARowThoughTheServerAnswersPark() {
        fail(one, .connection, at: 0)
        book.answered("claude", at: t(1))
        XCTAssertEqual(goOn(2), [one])
        fail(one, .connection, at: 10)
        book.answered("claude", at: t(11))
        XCTAssertEqual(told(69), [])
        XCTAssertEqual(goOn(70), [one])
        fail(one, .connection, at: 80)
        book.answered("claude", at: t(81))
        XCTAssertEqual(told(379), [])
        XCTAssertEqual(goOn(380), [one])
        XCTAssertNil(book.resuming(one))
        fail(one, .connection, at: 390)
        XCTAssertEqual(book.entry(one)?.phase, .parked)
        XCTAssertNil(book.resuming(one), "it calls the owner")
        book.answered("claude", at: t(391))
        XCTAssertEqual(told(9_000), [])
    }

    func testAStepOfTheTurnBeginsTheCountAnew() {
        fail(one, .overload, at: 0)
        goOn(60)
        fail(one, .overload, at: 70)
        XCTAssertEqual(book.entry(one)?.attempts, 1)
        goOn(250)
        book.stepped(one, at: t(260))
        fail(one, .connection, at: 270)
        XCTAssertEqual(book.entry(one)?.attempts, 0)
    }

    func testAnotherKindOfErrorDoesNotBeginTheCountAnew() {
        fail(one, .overload, at: 0)
        goOn(60)
        fail(one, .connection, at: 70)
        XCTAssertEqual(book.entry(one)?.attempts, 1)
    }

    func testAnOverloadIsWaitedOutThrice() {
        fail(one, .overload, at: 0)
        XCTAssertEqual(told(59), [])
        XCTAssertEqual(goOn(60), [one])
        fail(one, .overload, at: 100)
        XCTAssertEqual(told(279), [])
        XCTAssertEqual(goOn(280), [one])
        fail(one, .overload, at: 300)
        XCTAssertEqual(told(899), [])
        XCTAssertEqual(goOn(900), [one])
        fail(one, .overload, at: 910)
        XCTAssertEqual(book.entry(one)?.phase, .parked)
    }

    // MARK: - The login

    func testAYoungProcessIsWaitedForOnce() {
        world.rows[one]?.startedAt = t(-5)
        fail(one, .youngLogin, at: 0)
        XCTAssertEqual(book.resuming(one)?.why, ResumeBook.Why.youngLogin.rawValue)
        XCTAssertEqual(told(34), [])
        XCTAssertEqual(goOn(35), [one])
        world.rows[one]?.startedAt = t(30)
        fail(one, .youngLogin, at: 40)
        XCTAssertEqual(book.entry(one)?.phase, .parked)
    }

    func testAnOldProcesssLoginHasEnded() {
        fail(one, .youngLogin, at: 0)
        XCTAssertEqual(book.entry(one)?.phase, .parked)
        fail(two, .login, at: 0)
        XCTAssertEqual(book.entry(two)?.phase, .parked)
        XCTAssertNil(book.resuming(two))
    }

    func testAnotherLoginWithRoomGoesOnAtOnce() {
        for cause in [ResumeCause.limit, .login] {
            setUp()
            fail(one, cause, at: 0, resets: 10_000)
            world.rows[one]?.login = "c2"
            XCTAssertEqual(told(50), [one], "\(cause)")
            XCTAssertEqual(book.resuming(one)?.why, ResumeBook.Why.newLogin.rawValue)
        }
    }

    func testAnotherLoginThatIsFullWaitsForItsOwnReset() {
        fail(one, .login, at: 0)
        poll(40, 100, resets: 3_000, login: "c2")
        world.rows[one]?.login = "c2"
        XCTAssertEqual(told(50), [])
        XCTAssertEqual(book.resuming(one)?.why, ResumeBook.Why.limit.rawValue)
        XCTAssertEqual(told(3_060), [one])
    }

    func testAnotherLoginChangesNothingForALostConnection() {
        fail(one, .connection, at: 0)
        world.rows[one]?.login = "c2"
        XCTAssertEqual(told(50), [])
        XCTAssertEqual(book.resuming(one)?.why, ResumeBook.Why.connection.rawValue)
    }

    func testAnotherLoginWakesOneThatWasGivenUp() {
        testThreeErrorsInARowThoughTheServerAnswersPark()
        fail(two, .login, at: 9_001)
        world.rows[two]?.login = "c2"
        XCTAssertEqual(told(9_002), [two])
    }

    // MARK: - Whose session it is

    func testAnErrorBeforeItsRowWaitsForIt() {
        let row = world.rows.removeValue(forKey: one)
        fail(one, .overload, at: 0)
        XCTAssertEqual(book.entry(one)?.phase, .unclaimed)
        XCTAssertNil(book.resuming(one))
        XCTAssertEqual(told(60), [])
        world.rows[one] = row
        world.rows[one]?.mayGoOn = false
        XCTAssertEqual(told(90), [])
        world.rows[one]?.mayGoOn = true
        XCTAssertEqual(told(100), [one])
    }

    func testAnErrorNobodyClaimsIsForgotten() {
        world.rows[one]?.mayGoOn = false
        fail(one, .overload, at: 0)
        XCTAssertEqual(told(120), [])
        XCTAssertNotNil(book.entry(one))
        XCTAssertEqual(told(121), [])
        XCTAssertNil(book.entry(one))
    }

    func testARunsSessionIsNotTheBooks() {
        world.rows[one]?.holdsRun = true
        fail(one, .overload, at: 0)
        XCTAssertNil(book.entry(one))
    }

    func testASessionMissingTenMinutesIsForgotten() {
        fail(one, .limit, at: 0, resets: 50_000)
        let row = world.rows.removeValue(forKey: one)
        world.sessionsSeen = false
        _ = told(1_000)
        world.sessionsSeen = true
        _ = told(1_001)
        _ = told(1_600)
        XCTAssertNotNil(book.entry(one))
        world.rows[one] = row
        _ = told(1_601)
        world.rows[one] = nil
        _ = told(1_700)
        _ = told(2_299)
        XCTAssertNotNil(book.entry(one))
        _ = told(2_300)
        XCTAssertNil(book.entry(one))
    }

    // MARK: - The words

    func testTheOwnersTurnTakesTheWaitAway() {
        fail(one, .limit, at: 0, resets: 1_000)
        book.began(one, ours: false, at: t(10))
        XCTAssertNil(book.entry(one))
        // One before the error, heard late, does not.
        fail(one, .limit, at: 100, resets: 1_000)
        book.began(one, ours: false, at: t(99))
        book.ended(one, answered: true, at: t(99))
        XCTAssertNotNil(book.entry(one))
        // Nor is a turn ours while nothing was sent.
        book.began(one, ours: true, at: t(101))
        XCTAssertNil(book.entry(one))
    }

    func testATurnThatEndsWellEndsTheWait() {
        fail(one, .overload, at: 0)
        goOn(60)
        XCTAssertNil(book.resuming(one))
        book.ended(one, answered: true, at: t(100))
        XCTAssertNil(book.entry(one))
    }

    func testABusySessionIsNotTold() {
        fail(one, .overload, at: 0)
        world.rows[one]?.busy = true
        XCTAssertEqual(told(60), [])
        world.rows[one]?.busy = false
        XCTAssertEqual(told(61), [one])
    }

    func testRefusedWordsAreTriedAgainInAMinute() {
        fail(one, .overload, at: 0)
        world.now = t(60)
        let step = book.tick(world)[0]
        book.sends(step, at: t(60))
        XCTAssertEqual(told(61), [])
        book.sent(step, .refused, at: t(62))
        XCTAssertEqual(book.entry(one)?.attempts, 0)
        XCTAssertNotNil(book.resuming(one))
        XCTAssertEqual(told(121), [])
        XCTAssertEqual(told(122), [one])
    }

    func testWordsNoTurnBeganOnAreSentAgainAndCounted() {
        fail(one, .overload, at: 0)
        var at: TimeInterval = 60
        for attempt in 1 ... 3 {
            world.now = t(at)
            let step = book.tick(world)[0]
            book.sends(step, at: t(at))
            book.sent(step, .unknown, at: t(at + 1))
            XCTAssertNotNil(book.resuming(one))
            _ = told(at + 120)
            XCTAssertEqual(book.entry(one)?.phase, .sent)
            at += 700
            world.now = t(at)
            world.rows[one]?.busy = true
            _ = book.tick(world)
            world.rows[one]?.busy = false
            world.awake = false
            _ = book.tick(world)
            world.awake = true
            XCTAssertEqual(book.entry(one)?.attempts, attempt)
        }
        XCTAssertEqual(book.entry(one)?.phase, .parked)
    }

    func testTheAnswerForAnOlderErrorChangesNothing() {
        fail(one, .overload, at: 0)
        world.now = t(60)
        let step = book.tick(world)[0]
        book.sends(step, at: t(60))
        fail(one, .overload, at: 65)
        book.sent(step, .refused, at: t(66))
        XCTAssertEqual(book.entry(one)?.phase, .armed)
        XCTAssertNil(book.entry(one)?.notBefore)
    }

    func testSessionsOfOneLoginGoOnOneByOne() {
        fail(two, .limit, at: 0, resets: 1_000)
        fail(one, .limit, at: 1, resets: 1_000)
        fail(codex, .limit, at: 2, resets: 1_000)
        XCTAssertEqual(goOn(1_060), [two, codex])
        XCTAssertEqual(told(1_079), [])
        XCTAssertEqual(told(1_080), [one])
    }

    // MARK: - The switch and the disk

    func testTheSwitchEndsEveryWaitAndLeavesOldErrorsAlone() {
        fail(one, .limit, at: 0, resets: 1_000)
        book.enable(false, at: t(10))
        XCTAssertNil(book.resuming(one))
        fail(one, .limit, at: 20)
        XCTAssertNil(book.entry(one))
        book.enable(true, at: t(30))
        fail(one, .limit, at: 25)
        XCTAssertNil(book.entry(one), "from before it was turned on")
        fail(one, .limit, at: 31)
        XCTAssertNotNil(book.entry(one))
        book.enable(true, at: t(40))
        XCTAssertEqual(book.saved.enabledSince, t(30))
    }

    func testAWaitOutlivesTheHelper() throws {
        fail(one, .limit, at: 0, resets: 1_000)
        fail(two, .overload, at: 0)
        world.now = t(60)
        let step = book.tick(world)[0]
        XCTAssertEqual(step.holder, two)
        book.sends(step, at: t(60))
        let data = try JSONEncoder().encode(book.saved)
        book = ResumeBook(try JSONDecoder().decode(ResumeBook.Saved.self, from: data))
        XCTAssertEqual(book.entry(two)?.phase, .sent, "the words may have gone")
        XCTAssertEqual(told(170), [])
        XCTAssertEqual(told(181), [two])
        XCTAssertEqual(told(1_060), [one])
    }

    func testAnErrorReadTwiceIsOne() {
        fail(one, .limit, at: 0, resets: 1_000)
        fail(one, .limit, at: 0, resets: 1_000)
        XCTAssertEqual(book.entry(one)?.episode, "e1")
    }
}
