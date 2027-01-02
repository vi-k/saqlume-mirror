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

    /// The review of task 642, finding 5: the reset is found after the
    /// error.
    func testAResetFoundLaterIsTheOneAPollThatWasWrongWaitsFor() {
        fail(one, .limit, at: 0, resets: 10_000)
        poll(120, 5)
        XCTAssertEqual(goOn(121), [one])
        fail(one, .limit, at: 125)
        book.learned(one, episode: "e\(episodes)", resetsAt: t(10_000))
        for at in stride(from: 420.0, through: 9_900, by: 300) {
            poll(at, 5)
            XCTAssertEqual(told(at + 1), [], "\(at)")
        }
        poll(10_055, 5)
        XCTAssertEqual(told(10_060), [one])
    }

    /// Finding 4: the server is late with the new numbers.
    func testAPollMadeAfterTheResetThatStillSaysFullIsWaitedOut() {
        fail(one, .limit, at: 0, resets: 1_000)
        poll(1_005, 100, resets: 1_000)
        XCTAssertEqual(told(1_060), [])
        poll(1_300, 100, resets: 1_000)
        XCTAssertEqual(told(1_400), [])
        poll(1_600, 3, resets: 19_000)
        XCTAssertEqual(told(1_601), [one])
    }

    /// Finding 9: Claude Code's record of the error says when, its words do
    /// not say of what.
    func testAnOverloadWithAResetIsALimit() {
        fail(one, .overload, at: 0)
        book.learned(one, episode: "e1", resetsAt: t(5_000))
        XCTAssertEqual(book.resuming(one)?.why, ResumeBook.Why.limit.rawValue)
        XCTAssertEqual(told(700), [])
        XCTAssertEqual(told(5_060), [one])
    }

    /// The second review, finding 3: the record comes after the error each
    /// time.
    func testRefusalsByALimitFoundLateAreNoAttemptsEither() {
        var at: TimeInterval = 0
        for _ in 0 ..< 6 {
            fail(one, .overload, at: at)
            book.learned(one, episode: "e\(episodes)", resetsAt: t(at + 1_000))
            poll(at + 65, 5)
            XCTAssertEqual(book.entry(one)?.attempts, 0)
            at += 1_060
            poll(at, 5)
            XCTAssertEqual(goOn(at), [one])
            at += 5
        }
    }

    /// Told on a poll that was wrong: the next waits for the reset itself.
    func testALimitFoundLateWaitsForItsResetLikeOneThatSaidSo() {
        fail(one, .limit, at: 0, resets: 9_000)
        poll(120, 5)
        XCTAssertEqual(goOn(121), [one])
        fail(one, .overload, at: 125)
        book.learned(one, episode: "e2", resetsAt: t(9_000))
        poll(420, 5)
        XCTAssertEqual(told(421), [])
        poll(9_055, 5)
        XCTAssertEqual(told(9_060), [one])
    }

    /// Two overloads that were, and the last attempt a limit found late.
    func testTheLastAttemptGivenBackWaitsAgain() {
        fail(one, .overload, at: 0)
        for at in [61.0, 250, 860] {
            XCTAssertEqual(goOn(at), [one], "\(at)")
            fail(one, .overload, at: at + 5)
        }
        XCTAssertNil(book.resuming(one))
        book.learned(one, episode: "e4", resetsAt: t(5_000))
        XCTAssertEqual(book.resuming(one)?.why, ResumeBook.Why.limit.rawValue)
        XCTAssertEqual(told(5_060), [one])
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

    // MARK: - The note of the limit (task 666)

    private func note(_ holder: String, at: TimeInterval, _ kind: ClaudeLimitNote.Kind = .wrapUp) {
        book.noted(holder, ClaudeLimitNote(kind: kind, at: t(at)))
    }

    /// A turn that ended well at [at], with the word of its wait said then.
    private func ends(_ holder: String, at: TimeInterval, _ whom: SessionWait.Whom? = nil, said: TimeInterval? = nil) {
        episodes += 1
        book.wrappedUp(
            holder, word: whom.map {
                SessionWait(
                    whom: $0, what: "", saidAt: ExactMoment(t(said ?? at)), since: nil, carriedAt: nil, term: nil,
                    renewal: nil, basis: [], seen: false)
            }, episode: "e\(episodes)", row: world.rows[holder], at: t(at))
    }

    /// Ends of turns that notices began, as at hb#121: each is the wait anew.
    func testATurnEndedUnderTheNoteWaitsForTheReset() {
        poll(0, 100, resets: 1_000)
        note(one, at: 10)
        ends(one, at: 20)
        XCTAssertEqual(book.resuming(one)?.why, "limit")
        for at in stride(from: 100.0, to: 700, by: 100) {
            book.began(one, ours: true, at: t(at))
            XCTAssertNotNil(book.entry(one))
            ends(one, at: at + 50)
        }
        poll(900, 100, resets: 1_000)
        XCTAssertEqual(told(1_000), [])
        poll(1_070, 3)
        XCTAssertEqual(goOn(1_080), [one])
        // Spent: what it did since ends like any other turn.
        ends(one, at: 1_200)
        XCTAssertNil(book.entry(one))
        XCTAssertNil(book.resuming(one))
    }

    /// With no note a turn that ended well waits for nothing, and so does one
    /// whose note was let go.
    func testWithNoNoteInForceATurnsEndIsNoWait() {
        ends(one, at: 20)
        XCTAssertNil(book.entry(one))
        note(one, at: 30)
        note(one, at: 40, .release)
        ends(one, at: 50)
        XCTAssertNil(book.entry(one))
        XCTAssertNil(book.saved.notes)
    }

    func testWhatItSaidDecidesWhetherItGoesOn() {
        typealias Whom = SessionWait.Whom
        let cases: [(asked: TimeInterval?, word: Whom?, said: TimeInterval, goesOn: Bool)] = [
            (nil, nil, 0, true), (nil, .limit, 15, true), (nil, .owner, 15, true), (nil, .own, 15, true),
            (18, nil, 0, true), (18, .limit, 19, true), (18, .owner, 15, true), (18, .owner, 19, false),
            (18, .own, 15, true), (18, .own, 19, false),
        ]
        for item in cases {
            setUp()
            note(one, at: 10)
            if let asked = item.asked { book.asksOfNote(one, at: t(asked)) }
            ends(one, at: 20, item.word, said: item.said)
            XCTAssertEqual(book.entry(one) != nil, item.goesOn, "\(item)")
            // The answer holds for the turns after it that say nothing; work
            // of its own that ended leaves it to the limit again.
            ends(one, at: 30)
            XCTAssertEqual(book.entry(one) != nil, item.goesOn || item.word == .own, "\(item), later")
            // And what it says later is the answer from then on.
            if item.asked != nil {
                ends(one, at: 40, .owner, said: 39)
                XCTAssertNil(book.entry(one))
            }
            ends(one, at: 50, .limit, said: 49)
            XCTAssertNotNil(book.entry(one))
        }
    }

    func testTheOwnersMessageSpendsTheNote() {
        note(one, at: 10)
        ends(one, at: 20)
        book.began(one, ours: false, byOwner: true, at: t(30))
        // The file still ends with the same note.
        note(one, at: 10)
        ends(one, at: 40)
        XCTAssertNil(book.entry(one))
        // One it was given for the owner's message holds.
        note(one, at: 31)
        ends(one, at: 50)
        XCTAssertNotNil(book.entry(one))

        // Spoken to before the note of the turn was read.
        setUp()
        book.began(two, ours: false, byOwner: true, at: t(30))
        note(two, at: 10)
        ends(two, at: 40)
        XCTAssertNil(book.entry(two))

        // And a session the owner stopped is not told.
        note(one, at: 31)
        book.stopped(one, at: t(60))
        ends(one, at: 70)
        XCTAssertNil(book.entry(one))
    }

    func testAnotherLoginWithRoomEndsTheWaitOfANote() {
        poll(0, 100, resets: 9_000)
        poll(0, 5, login: "c2")
        note(one, at: 10)
        ends(one, at: 20)
        XCTAssertEqual(told(90), [])
        world.rows[one]?.login = "c2"
        XCTAssertEqual(goOn(100), [one])
    }

    /// A poll that says there is room was wrong once: the note came again, and
    /// the next try waits, whatever notices come meanwhile.
    func testANoteAgainAfterItWentOnIsNotTriedAtOnce() {
        poll(100, 99)
        note(one, at: 10)
        ends(one, at: 20)
        XCTAssertEqual(goOn(110), [one])
        note(one, at: 120)
        ends(one, at: 130)
        book.began(one, ours: true, at: t(140))
        ends(one, at: 150)
        poll(300, 99)
        XCTAssertEqual(told(310), [])
        poll(1_040, 99)
        XCTAssertEqual(told(1_060), [one])
    }

    /// Those that stopped before the helper knew of the notes, and while the
    /// switch was off, are left alone.
    func testANoteFromBeforeIsNotCounted() throws {
        let old = #"{"enabledSince":1000,"entries":{}}"#
        book = ResumeBook(try JSONDecoder().decode(ResumeBook.Saved.self, from: Data(old.utf8)))
        note(one, at: 5)
        XCTAssertNil(book.note(one), "no moment to count from yet")
        book.enable(true, at: t(10))
        XCTAssertEqual(book.saved.enabledSince, Date(timeIntervalSinceReferenceDate: 1_000))
        note(one, at: 5)
        ends(one, at: 20)
        XCTAssertNil(book.entry(one))
        note(one, at: 15)
        XCTAssertNotNil(book.note(one))
        book.enable(false, at: t(30))
        XCTAssertNil(book.saved.notes)
        book.enable(true, at: t(40))
        note(one, at: 15)
        XCTAssertNil(book.note(one))
        note(one, at: 50)
        book.enable(true, at: t(50 + ResumeBook.noteKept + 1))
        XCTAssertNil(book.saved.notes, "a note nobody came back to is forgotten")
    }

    /// The helper that asked the window is gone: the words may have gone.
    func testANoteIsSpentByWordsThatMayHaveGone() {
        poll(100, 3)
        note(one, at: 10)
        ends(one, at: 20)
        world.now = t(110)
        for step in book.tick(world) { book.sends(step, at: t(110)) }
        XCTAssertNotNil(book.note(one))
        book = ResumeBook(book.saved)
        XCTAssertNil(book.note(one))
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
        XCTAssertNil(book.resuming(one))
        XCTAssertEqual(told(15), [])
        XCTAssertEqual(book.entry(one)?.phase, .parked)
        world.rows[one]?.login = "c2"
        XCTAssertEqual(told(20), [one])
        fail(two, .login, at: 0)
        XCTAssertEqual(book.entry(two)?.phase, .parked)
        XCTAssertNil(book.resuming(two))
    }

    /// Finding 3: the error of the process that woke the conversation comes
    /// while its row is still the unloaded one, or the process before.
    func testAYoungProcessIsKnownOnceItsRowIsHere() {
        for before in [nil, t(-5_000)] {
            setUp()
            world.rows[one]?.startedAt = before
            fail(one, .youngLogin, at: 0)
            XCTAssertEqual(told(2), [])
            world.rows[one]?.startedAt = t(-4)
            XCTAssertEqual(told(7), [])
            XCTAssertEqual(book.resuming(one)?.why, ResumeBook.Why.youngLogin.rawValue)
            XCTAssertEqual(told(35), [])
            XCTAssertEqual(told(36), [one])
        }
    }

    func testALoginErrorOfAConversationThatStaysUnloadedCalls() {
        world.rows[one]?.startedAt = nil
        fail(one, .youngLogin, at: 0)
        XCTAssertEqual(told(119), [])
        XCTAssertEqual(book.entry(one)?.phase, .unclaimed)
        XCTAssertEqual(told(121), [])
        XCTAssertEqual(book.entry(one)?.phase, .parked)
    }

    /// The row of the process before was of another login too.
    func testAYoungProcessUnderAnotherLoginIsWaitedForAsWell() {
        fail(one, .youngLogin, at: 0)
        world.rows[one] = ResumeRow(mayGoOn: true, login: "c2", startedAt: t(-4))
        XCTAssertEqual(told(5), [])
        XCTAssertEqual(told(10), [])
        XCTAssertEqual(told(36), [one])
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

    /// Finding 6: with the polls off, the login's own sessions said so.
    func testAnotherLoginThatIsFullByItsSessionsWordWaitsToo() {
        fail(one, .limit, at: 0, resets: 1_000)
        world.limits["claude c2"] = ResumeLimits(polledAt: nil, windows: [.init(used: 100, resetsAt: t(3_000))])
        world.rows[one]?.login = "c2"
        XCTAssertEqual(told(50), [])
        XCTAssertEqual(told(3_059), [])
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

    /// Finding 10: codex in a terminal of another program calls, and goes on
    /// once the window can type to it.
    func testOneOutOfReachCallsAndIsNotTold() {
        for late in [false, true] {
            setUp()
            world.rows[codex]?.outOfReach = !late
            fail(codex, .overload, at: 0)
            XCTAssertEqual(book.resuming(codex) == nil, !late)
            world.rows[codex]?.outOfReach = true
            XCTAssertEqual(told(70), [])
            XCTAssertNil(book.resuming(codex))
            world.rows[codex]?.outOfReach = false
            XCTAssertEqual(told(80), [codex])
            XCTAssertNotNil(book.resuming(codex))
        }
    }

    /// Finding 1.
    func testOneTheOwnerStoppedWaitsForNothing() {
        fail(one, .limit, at: 0, resets: 1_000)
        book.stopped(one, at: t(1))
        world.rows[one] = ResumeRow(mayGoOn: true, login: "c1")
        XCTAssertNil(book.resuming(one))
        XCTAssertEqual(told(1_100), [])
        world.rows[one]?.login = "c2"
        XCTAssertEqual(told(1_200), [])
    }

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
        XCTAssertEqual(told(1_080), [], "twenty seconds from when the words went")
        XCTAssertEqual(told(1_081), [one])
    }

    func testTheNextOfTheLoginNeedNotWaitAfterARefusal() {
        fail(one, .overload, at: 0)
        fail(two, .overload, at: 1)
        world.now = t(61)
        let step = book.tick(world)[0]
        book.sends(step, at: t(61))
        XCTAssertEqual(told(62), [])
        book.sent(step, .refused, at: t(63))
        XCTAssertEqual(told(64), [two])
    }

    /// Finding 7: three with a draft in their prompts do not hold up the
    /// rest of the login, however long a cycle or a refusal takes.
    func testOnesThatRefuseDoNotHoldUpTheOthers() {
        for (cycle, refusal) in [(5.0, 0.0), (6, 0), (7, 0), (6, 40)] {
            setUp()
            let holders = (1 ... 5).map { "claude \($0)" }
            for (index, holder) in holders.enumerated() {
                world.rows[holder] = ResumeRow(mayGoOn: true, login: "c1", startedAt: t(-900))
                fail(holder, .limit, at: TimeInterval(index), resets: 1_000)
            }
            var free: [String] = []
            var at: TimeInterval = 1_060
            while at < 1_400 {
                world.now = t(at)
                for step in book.tick(world) {
                    book.sends(step, at: t(at))
                    if holders.prefix(3).contains(step.holder) {
                        at += refusal
                        book.sent(step, .refused, at: t(at))
                    } else {
                        free.append(step.holder)
                        book.began(step.holder, ours: true, at: t(at))
                        book.sent(step, .went, at: t(at))
                    }
                }
                at += cycle
            }
            XCTAssertEqual(free, Array(holders.suffix(2)), "a cycle of \(cycle), a refusal of \(refusal)")
        }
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

    /// The files of the helper before `outOfReach`.
    func testAnEntryWithoutTheNewFieldIsRead() throws {
        fail(one, .limit, at: 0, resets: 1_000)
        let written = String(decoding: try JSONEncoder().encode(book.saved), as: UTF8.self)
        XCTAssertFalse(written.contains("outOfReach"))
        XCTAssertEqual(try JSONDecoder().decode(ResumeBook.Saved.self, from: Data(written.utf8)), book.saved)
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
