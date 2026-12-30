import XCTest

@testable import SaqlumeCore

/// What goes of a review the app runs, as a task's header keeps it (task 390).
final class ReviewRunTests: XCTestCase {
    private let since = RoutineFormat.moment("2026-12-17T15:00:00+05:00")!
    private let zone = TimeZone(secondsFromGMT: 5 * 3600)!

    private func assertReadsBack(_ run: ReviewRun, _ text: String, line: UInt = #line) {
        XCTAssertEqual(run.written(zone: zone), text, line: line)
        XCTAssertEqual(ReviewRun(written: text), run, line: line)
    }

    func testEveryPhaseReadsBack() {
        var run = ReviewRun(
            id: "a1b2c3", phase: .reviewer, step: .reviewer, stage: "review", brief: 3,
            agent: ReviewAgent(vendor: .codex, model: "gpt-6.3-astra", effort: "high"), since: since)
        assertReadsBack(
            run, "a1b2c3 reviewer stage=review brief=3 agent=codex:gpt-6.3-astra:high since=2026-12-17T15:00:00+05:00")

        run.phase = .judge
        run.step = .judge
        run.judgeBrief = 4
        run.found = 5
        run.agent = ReviewAgent(vendor: .claude)
        run.again = true
        run.out = [
            ReviewOut(
                agent: ReviewAgent(vendor: .codex, effort: "high"), why: .limit,
                until: RoutineFormat.moment("2026-12-17T20:00:00+05:00")!),
            ReviewOut(agent: ReviewAgent(vendor: .claude, model: "a/b:c", effort: nil), why: .login),
        ]
        assertReadsBack(
            run,
            "a1b2c3 judge stage=review brief=3 judge=4 agent=claude found=5 since=2026-12-17T15:00:00+05:00 again=1 "
                + "out=codex::high|limit|2026-12-17T20:00:00+05:00,claude:a/b:c:|login")

        run.phase = .waiting
        run.agent = nil
        run.again = false
        run.out = [ReviewOut(agent: ReviewAgent(vendor: .codex), why: .notInstalled)]
        run.until = since.addingTimeInterval(3600)
        run.told = true
        assertReadsBack(
            run,
            "a1b2c3 waiting step=judge stage=review brief=3 judge=4 found=5 since=2026-12-17T15:00:00+05:00 "
                + "until=2026-12-17T16:00:00+05:00 told=1 out=codex|not_installed")

        run.told = false
        run.unheard = true
        run.out = []
        run.until = nil
        assertReadsBack(
            run,
            "a1b2c3 waiting step=judge stage=review brief=3 judge=4 found=5 since=2026-12-17T15:00:00+05:00 unheard=1")
        XCTAssertFalse(run.holdsSession)
    }

    /// A later build may add a word: this one reads past it, and one with no
    /// phase it knows is none.
    func testAWordItDoesNotKnowIsReadPast() {
        XCTAssertEqual(
            ReviewRun(written: "x1 stopped stage=design brief=2 since=2026-12-17T15:00:00+05:00 later=on"),
            ReviewRun(id: "x1", phase: .stopped, step: .reviewer, stage: "design", brief: 2, since: since))
        for text in [
            "", "x1", "x1 dancing stage=design brief=2 since=2026-12-17T15:00:00+05:00",
            "x1 judged brief=2 since=2026-12-17T15:00:00+05:00", "x1 judged stage=design brief=0 since=2026-12-17T15:00:00+05:00",
            "x1 judged stage=design brief=2",
        ] {
            XCTAssertNil(ReviewRun(written: text), text)
        }
    }

    func testTheHeaderKeepsItAndLetsItGo() {
        var doc = TrackerFormat.parse("---\ntitle: A\nstatus: working\n---\n\nDo it.\n")
        XCTAssertNil(doc.reviewRun)
        let run = ReviewRun(id: "x1", phase: .judged, step: .judge, stage: "review", brief: 1, judgeBrief: 2, since: since)
        doc.setReviewRun(run, zone: zone)
        XCTAssertEqual(TrackerFormat.parse(TrackerFormat.render(doc)).reviewRun, run)
        doc.setReviewRun(nil, zone: zone)
        XCTAssertNil(doc.value("review_run"))
    }

    /// A session whose turn ended on the review the app runs waits for the
    /// review; a question, a permission and a turn cut short still call the
    /// owner, and one at work is at work.
    func testOnlyATurnThatSimplyEndedWaitsForTheReview() throws {
        func row(
            _ vendor: AgentVendor = .claude, state: String = "waitingInput", thread: String? = nil,
            asking: Date? = nil, failure: String? = nil, waits whom: String? = nil
        ) -> AgentSession {
            AgentSession(
                id: "row", vendor: vendor, state: state, cwdBasename: "app", startedAt: .now,
                conversationId: vendor == .claude ? "ABC" : nil, pid: 1, askingSince: asking, turnFailure: failure,
                threadId: thread, waiting: whom.map { WaitMark(for: $0, what: "Ответ", since: .now) })
        }
        let holders: Set<String> = ["claude abc", "codex t1"]
        XCTAssertEqual(row().marked(reviewing: holders).reviewing, true)
        XCTAssertEqual(row(.codex, thread: "T1").marked(reviewing: holders).reviewing, true)
        XCTAssertNil(row(.codex, thread: "t2").marked(reviewing: holders).reviewing)
        XCTAssertNil(row(state: "working").marked(reviewing: holders).reviewing)
        XCTAssertNil(row(state: "waitingPermission").marked(reviewing: holders).reviewing)
        XCTAssertNil(row(asking: .now).marked(reviewing: holders).reviewing)
        XCTAssertNil(row(failure: "rate_limit").marked(reviewing: holders).reviewing)
        // Its own word that it waits for the owner is above the guess.
        XCTAssertNil(row(waits: "owner").marked(reviewing: holders).reviewing)
        XCTAssertEqual(row(waits: "own").marked(reviewing: holders).reviewing, true)
        // The mark goes with the review.
        XCTAssertNil(row().marked(reviewing: holders).marked(reviewing: []).reviewing)
        // One the result does not reach calls the owner, a job under it or
        // not, unless it calls them to something of its own.
        func unheard(_ row: AgentSession) -> Bool? { row.marked(reviewing: [], unheard: holders).reviewUnheard }
        for state in ["waitingInput", "backgroundJob", "runningSubagents"] {
            XCTAssertEqual(unheard(row(state: state)), true, state)
        }
        XCTAssertEqual(unheard(row(state: "backgroundJob", waits: "own")), true)
        for state in ["working", "waitingPermission"] { XCTAssertNil(unheard(row(state: state)), state) }
        XCTAssertNil(unheard(row(asking: .now)))
        XCTAssertNil(unheard(row(failure: "rate_limit")))
        XCTAssertNil(unheard(row(waits: "owner")))
        XCTAssertNil(unheard(row(.codex, thread: "t2")))
        // Under the name the window reads.
        let wire = try ProtocolCodec.encodeDomain(row().marked(reviewing: [], unheard: holders))
        XCTAssertEqual(wire["review_unheard"], .bool(true))
    }
}
