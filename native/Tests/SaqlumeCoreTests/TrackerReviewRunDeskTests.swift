import Foundation
import XCTest

@testable import SaqlumeCore

/// Task 390 on the desk: the review the app runs, from `start_review` to
/// the result the session hears of. The design is
/// `docs/records/2026-12-17-app-runs-review-design.md`.
final class TrackerReviewRunDeskTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.saqlume/tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let now = ISO8601DateFormatter().date(from: "2026-12-17T10:40:00Z")!
    private let a = TrackerAgent(holder: "claude A", author: "session a")
    private let b = TrackerAgent(holder: "claude B", author: "session b")

    private let workflow: TrackerWorkflowChoice = {
        let text = """
            # Task

            ## Design {id: design, gate}
            Design it.

            ## Build {id: build}
            Build it.

            ## Review {id: review, rounds: 2, findings}
            Review it.

            ## Verify {id: verify}
            Check it.

            ## Acceptance {id: acceptance, gate}
            Hand it over.
            """
        guard case let .success(parsed) = TrackerWorkflow.parse(text) else {
            fatalError("the test workflow does not parse")
        }
        return TrackerWorkflowChoice(workflow: parsed, origin: .project, files: [], standardIsNewer: false)
    }()

    override func setUpWithError() throws {
        project = testTemporaryRoot + "/sl-" + String(UUID().uuidString.prefix(8).lowercased())
        try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? fm.removeItem(atPath: project)
        super.tearDown()
    }

    // MARK: Helpers

    /// Task 1 working on [stage] in a project outside git, held by session
    /// a; task 2 deferred beside it.
    private func working(_ stage: String, entered: String, more: [(String, String)] = []) async throws -> ReviewFlow {
        try? fm.removeItem(atPath: tracker.parentPath)
        let now = self.now
        let desk = TrackerDesk(project: project, clock: { now }, zone: zone, isLive: { _ in true }, language: { .ru })
        _ = try await desk.apply(.create)
        _ = try await desk.apply(.addTask(epic: nil, title: "Задача", body: nil, after: nil))
        _ = try await desk.apply(.addTask(epic: nil, title: "Другая", body: nil, after: nil))
        _ = try await desk.apply(.setStatus(number: 2, status: .deferred, workflow: workflow))
        let keys: [(String, String)] =
            [
                ("title", "Задача"), ("status", "working"), ("session", a.holder), ("mode", "interactive"),
                ("workflow", "1"), ("stage", stage), ("entered", entered),
            ].filter { key in !more.contains { $0.0 == key.0 } } + more
        let text = "---\n" + keys.map { "\($0.0): \($0.1)\n" }.joined() + "---\nBody.\n"
        try text.write(toFile: tracker + "/1-zadacha/task.md", atomically: false, encoding: .utf8)
        await desk.rescan()
        put("design.md", "решение")
        return ReviewFlow(desk: desk, by: a, folder: project, workflow: workflow)
    }

    /// On review as a step onto it leaves a task: its first round open.
    private func review(more: [(String, String)] = []) async throws -> ReviewFlow {
        try await working(
            "review", entered: "design, build, review", more: [("rounds", "review 1"), ("reviewed", "review 0")] + more)
    }

    private func design(more: [(String, String)] = []) async throws -> ReviewFlow {
        try await working("design", entered: "design", more: more)
    }

    private func read() -> String {
        (try? String(contentsOfFile: tracker + "/1-zadacha/task.md", encoding: .utf8)) ?? ""
    }

    private func doc() -> TrackerDocument { TrackerFormat.parse(read()) }

    private func notes() -> [String] {
        doc().entries.filter { $0.author == "note" }.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    private func results() -> [TrackerReviewResult] { TrackerFormat.reviewResults(in: doc()) }

    private func put(_ name: String, _ text: String) {
        fm.createFile(atPath: tracker + "/1-zadacha/" + name, contents: Data(text.utf8))
    }

    private func file(_ name: String) -> String? {
        try? String(contentsOfFile: tracker + "/1-zadacha/" + name, encoding: .utf8)
    }

    private func step(_ key: String) -> TrackerChange {
        .agentStage(number: 1, by: a, stage: key, skip: nil, workflow: workflow, expecting: nil, rework: false)
    }

    private func hand(reason: String? = nil) -> TrackerChange {
        .agentStatus(
            number: 1, by: a, status: .review, slug: nil, expecting: nil, workflow: workflow, reason: reason,
            files: nil)
    }

    private func fates(_ round: Int, _ fates: [TrackerFateGiven]) -> TrackerChange {
        .agentReview(number: 1, by: a, review: TrackerReviewPost(round: round, fates: fates), workflow: workflow)
    }

    private func offer(_ finding: Int? = nil, asked: Bool = false) -> TrackerChange {
        .agentOffer(
            number: 1, by: a, title: "Мигает", text: "Карточка мигает.", project: nil,
            advice: TrackerOfferAdvice(decision: .task, reason: "вне рамок"), verdict: "Дефект.", finding: finding,
            asked: asked)
    }

    private func say(_ flow: ReviewFlow, _ words: String) async throws {
        _ = try await flow.desk.apply(.comment(number: 1, text: words, images: [], workflow: workflow))
    }

    private func refused(
        _ desk: TrackerDesk, _ change: TrackerChange, file: StaticString = #filePath, line: UInt = #line
    ) async -> String? {
        let before = read()
        do {
            _ = try await desk.apply(change)
            return nil
        } catch {
            XCTAssertEqual(read(), before, "a refusal writes nothing", file: file, line: line)
            return (error as? TrackerRefusal)?.routeFailureCode
        }
    }

    private func noRound() -> TrackerChange {
        .agentReview(number: 1, by: a, review: TrackerReviewPost(noRound: "правка мелкая"), workflow: workflow)
    }

    private let found = TrackerFinding(title: "Счёт врёт", verdict: .defect, rule: "Д1", fate: .fix, severity: .minor)

    // MARK: A round

    /// The session calls once: the round, both briefs, both reports and the
    /// result are the app's.
    func testARoundGoesFromTheCallToTheResult() async throws {
        let flow = try await review()
        _ = try await flow.desk.apply(flow.start())
        var run = try XCTUnwrap(doc().reviewRun)
        XCTAssertEqual(run.phase, .reviewer)
        XCTAssertEqual(run.stage, "review")
        XCTAssertEqual(run.agent, ReviewFlow.reviewer)
        XCTAssertEqual(doc().value("rounds"), "review 1")
        XCTAssertEqual(doc().value("reviewed"), "review 0")
        XCTAssertEqual(
            notes().suffix(2), ["brief 1 of stage review given to Saqlume", "reviewer codex gpt-6.3 high started on brief 1"])

        let report = ReviewFlow.report(try await flow.work().brief.id, ["Счёт врёт", "Серое"])
        try await flow.change(.reviewed(report, judge: .run(ReviewFlow.judge, out: []), id: ReviewFlow.newID()))
        run = try XCTUnwrap(doc().reviewRun)
        XCTAssertEqual(run.phase, .judge)
        XCTAssertEqual(run.reviewer, ReviewFlow.reviewer)
        XCTAssertEqual(run.found, 2, "the window says how many the judge has")
        XCTAssertEqual(file("review-1.md"), report)
        XCTAssertEqual(
            notes().suffix(3),
            [
                "file review-1.md by Saqlume", "judge brief 2 on brief 1 given to Saqlume",
                "judge claude opus high started on brief 2",
            ])
        let work = try await flow.work()
        XCTAssertEqual(work.findings, [1, 2])
        XCTAssertEqual(work.brief.number, 2)
        XCTAssertEqual(
            file("briefs/2/report.md"), report, "the judge reads the report as it came")

        let below = TrackerFinding(title: "Серое", verdict: .notDefect, rule: "Н1", fate: .none, reason: "вкус")
        try await flow.judged([found, below], bar: ["Д1", "Н1"], author: "claude-opus-5-5")
        XCTAssertEqual(doc().reviewRun?.phase, .judged)
        XCTAssertEqual(doc().value("reviewed"), "review 1")
        let result = try XCTUnwrap(results().last)
        XCTAssertEqual(result.by, "Saqlume")
        XCTAssertEqual(result.round, 1)
        XCTAssertEqual(result.reviewer, "codex")
        XCTAssertEqual(
            result.models,
            TrackerReviewModels(reviewer: "gpt-6.3", effort: "high", judge: "opus", author: "claude-opus-5-5"))
        XCTAssertEqual(result.brief, 1)
        XCTAssertEqual(result.judgeBrief, 2)
        XCTAssertEqual(result.bar, ["Д1", "Н1"])
        XCTAssertEqual(result.findings.map(\.title), ["Счёт врёт", "Серое"], "in the reviewer's words")
        XCTAssertEqual(result.findings.map(\.reason), ["так и есть", "вкус"])
        XCTAssertNotNil(file("judge-2.md"))

        // Heard, nothing of the run is left, and the task goes on.
        try await flow.change(.told)
        XCTAssertNil(doc().reviewRun)
        _ = try await flow.desk.apply(step("verify"))
        XCTAssertEqual(doc().stage, "verify")
    }

    func testAReportWithNoFindingsIsTheResult() async throws {
        let flow = try await review()
        try await flow.round()
        XCTAssertEqual(results().map(\.findings), [[]])
        XCTAssertNil(results().last?.judgeBrief)
        XCTAssertNil(results().last?.models.judge)
        XCTAssertEqual(doc().judgeBriefs, [])
        XCTAssertEqual(doc().value("reviewed"), "review 1")
        XCTAssertEqual(doc().reviewRun?.phase, .judged)
    }

    /// Each call past a result is a new round, and the limit of rounds holds
    /// it as it holds the step onto the stage.
    func testTheNextCallIsTheNextRoundUpToTheLimit() async throws {
        let flow = try await review()
        try await flow.round()
        try await flow.round()
        XCTAssertEqual(results().map(\.round), [1, 2])
        XCTAssertEqual(doc().value("rounds"), "review 2")
        do {
            _ = try await flow.desk.apply(flow.start())
            XCTFail("a third round of two")
        } catch {
            XCTAssertEqual((error as? TrackerRefusal)?.routeFailureCode, "tracker_stage_limit")
        }
        XCTAssertEqual(doc().value("over"), "review rounds")
        try await say(flow, "#1 продолжай")
        _ = try await flow.desk.apply(flow.start())
        XCTAssertEqual(doc().value("rounds"), "review 3")
        XCTAssertEqual(doc().reviewRun?.phase, .reviewer)
    }

    /// At a call with a round left the owner's word goes on with the work
    /// alone; `start_review` still begins the round it is asked for.
    func testACallAnsweredBeginsTheRoundAtOnce() async throws {
        let flow = try await review()
        try await flow.round()
        _ = try await flow.desk.apply(hand(reason: "подход верен?"))
        try await say(flow, "продолжай")
        _ = try await flow.desk.apply(flow.start())
        XCTAssertEqual(doc().value("rounds"), "review 2")
        try await flow.reviewed([])
        XCTAssertEqual(results().map(\.round), [1, 2])
    }

    func testOnlyOneGoesAndOnlyItsHolderAsksIt() async throws {
        let flow = try await review()
        var code = await refused(flow.desk, flow.start(by: b))
        XCTAssertEqual(code, "tracker_taken")
        _ = try await flow.desk.apply(flow.start())
        code = await refused(flow.desk, flow.start())
        XCTAssertEqual(code, "tracker_review_going")
        code = await refused(flow.desk, step("verify"))
        XCTAssertEqual(code, "tracker_review_owed")
        code = await refused(
            flow.desk,
            .agentReview(number: 1, by: a, review: TrackerReviewPost(noRound: "мелочь"), workflow: workflow))
        XCTAssertEqual(code, "tracker_review_going")
        let off = try await working("build", entered: "design, build")
        code = await refused(off.desk, off.start())
        XCTAssertEqual(code, "tracker_no_review_here")
    }

    /// A report that does not read changes nothing: the desk of reviews has
    /// the next agent go.
    func testAReportThatDoesNotReadWritesNothing() async throws {
        let flow = try await review()
        _ = try await flow.desk.apply(flow.start())
        let before = read()
        for text in ["Готово.", ReviewFlow.report("000000000000", [])] {
            do {
                try await flow.change(.reviewed(text, judge: .run(ReviewFlow.judge, out: []), id: ReviewFlow.newID()))
                XCTFail("taken: \(text)")
            } catch {
                XCTAssertEqual(error as? ReviewReportFault, .noID)
            }
        }
        XCTAssertEqual(read(), before)
        XCTAssertNil(file("review-1.md"))
        try await flow.reviewed(["Счёт врёт"])
        let judging = read()
        do {
            try await flow.judged([])
            XCTFail("a finding left out")
        } catch {
            XCTAssertEqual(error as? ReviewReportFault, .missing([1]))
        }
        XCTAssertEqual(read(), judging)
    }

    // MARK: Who goes

    func testAnAgentThatFellIsSaidWithWhyAndTheNextGoes() async throws {
        let flow = try await review()
        let until = now.addingTimeInterval(3600)
        let claude = ReviewAgent(vendor: .claude, model: "opus", effort: "high")
        _ = try await flow.desk.apply(flow.start())
        let first = try await flow.work().run.id
        let limit = ReviewOut(agent: ReviewFlow.reviewer, why: .limit, until: until, said: "You've hit\nyour usage limit")
        try await flow.change(.next(.run(claude, out: [limit]), id: ReviewFlow.newID()))
        XCTAssertEqual(
            notes().suffix(2),
            [
                "reviewer codex gpt-6.3 high out: limit until 2026-12-17T16:40:00+05:00: You've hit your usage limit",
                "reviewer claude opus high started on brief 1",
            ])
        XCTAssertEqual(doc().reviewRun?.out.map(\.agent), [ReviewFlow.reviewer])
        // The run of the one that fell is over: what comes of it late is not
        // taken.
        let before = read()
        do {
            try await flow.change(.reviewed("x", judge: .run(ReviewFlow.judge, out: []), id: "x"), run: first)
            XCTFail("the old run's report taken")
        } catch {
            XCTAssertEqual((error as? TrackerRefusal)?.routeFailureCode, "tracker_stage_stale")
        }
        XCTAssertEqual(read(), before)
        // Cut off by the Mac's sleep, the same one goes again; the one out is
        // not said twice.
        try await flow.change(.next(.run(claude, out: [limit]), id: ReviewFlow.newID(), again: true))
        XCTAssertEqual(notes().last, "reviewer claude opus high started again on brief 1")
        XCTAssertEqual(notes().filter { $0.contains(" out: ") }.count, 1)
        XCTAssertEqual(doc().reviewRun?.again, true)
        try await flow.reviewed([])
        XCTAssertEqual(results().last?.reviewer, "claude")
    }

    /// Nobody is left: the review waits, and goes on by itself, by the
    /// owner's press, or with the session on the owner's words.
    func testAReviewWithNobodyToStartWaitsAndGoesOn() async throws {
        let until = now.addingTimeInterval(3600)
        let out = [
            ReviewOut(agent: ReviewFlow.reviewer, why: .limit, until: until),
            ReviewOut(agent: ReviewAgent(vendor: .claude), why: .notInstalled),
        ]
        func waiting() async throws -> ReviewFlow {
            let flow = try await review()
            _ = try await flow.desk.apply(flow.start(reviewer: .wait(until: until, out: out)))
            XCTAssertEqual(doc().reviewRun?.phase, .waiting)
            XCTAssertEqual(notes().last, "review waits for a reviewer until 2026-12-17T16:40:00+05:00")
            XCTAssertEqual(doc().reviewRun?.told, true, "the answer to the call said it")
            return flow
        }
        var flow = try await waiting()
        try await flow.change(.anew(.run(ReviewFlow.reviewer, out: []), id: ReviewFlow.newID(), byOwner: false))
        XCTAssertEqual(notes().last, "reviewer codex gpt-6.3 high started on brief 1")

        flow = try await waiting()
        try await flow.change(.anew(.run(ReviewFlow.reviewer, out: []), id: ReviewFlow.newID(), byOwner: true))
        XCTAssertEqual(
            notes().suffix(2), ["review asked again by the owner", "reviewer codex gpt-6.3 high started on brief 1"])

        flow = try await waiting()
        for quote in [nil, "запускай ещё"] {
            let code = await refused(flow.desk, flow.start(quote: quote))
            XCTAssertEqual(code, "tracker_review_held")
        }
        try await say(flow, "запускай ещё раз")
        _ = try await flow.desk.apply(flow.start(quote: "запускай ещё раз"))
        XCTAssertEqual(doc().reviewRun?.phase, .reviewer)
        XCTAssertTrue(
            notes().contains("review asked again by a on the owner's word: запускай ещё раз"), "\(notes())")
        XCTAssertEqual(doc().value("rounds"), "review 1", "the same round")
    }

    /// Stopped while the judge worked, it goes on from the judge by the
    /// owner's press, and with the session on the owner's words while the
    /// work is the same; changed, it goes to the reviewer again.
    func testAStoppedReviewGoesOnWhereItStood() async throws {
        for way in ["pressed", "said", "changed"] {
            let flow = try await design()
            _ = try await flow.desk.apply(flow.start(files: ["design.md"]))
            try await flow.reviewed(["Счёт врёт"])
            try await flow.change(.stopped)
            XCTAssertEqual(doc().reviewRun?.phase, .stopped)
            XCTAssertEqual(doc().reviewRun?.told, false, "the session is to hear of it")
            XCTAssertEqual(notes().last, "review stopped by the owner")
            try await flow.change(.told)
            XCTAssertEqual(doc().reviewRun?.told, true)
            if way == "pressed" {
                try await flow.change(.anew(.run(ReviewFlow.judge, out: []), id: ReviewFlow.newID(), byOwner: true))
            } else {
                if way == "changed" { put("design.md", "решение, правка") }
                try await say(flow, "пусть идёт дальше")
                _ = try await flow.desk.apply(flow.start(files: ["design.md"], quote: "пусть идёт дальше"))
            }
            XCTAssertEqual(doc().reviewRun?.phase, way == "changed" ? .reviewer : .judge, way)
            if way == "changed" { try await flow.reviewed(["Счёт врёт"]) }
            try await flow.judged([found], bar: ["Д1"])
            XCTAssertEqual(results().count, 1)
        }
    }

    /// A review the owner stopped stays stopped though the session defers the
    /// task and puts it back: it begins again on their word alone (task 665).
    func testAStoppedReviewOutlivesTheSessionsDeferral() async throws {
        let flow = try await design()
        _ = try await flow.desk.apply(flow.start(files: ["design.md"]))
        try await flow.change(.stopped)
        for (move, status) in [(TrackerPlanMove.putOff, TrackerStatus.deferred), (.back, .open)] {
            _ = try await flow.desk.apply(
                .agentPlan(number: 1, by: flow.by, move: move, grounds: .itself(reason: "рано"), expecting: nil))
            XCTAssertEqual(doc().status, status)
            XCTAssertEqual(doc().reviewRun?.phase, .stopped, "\(move)")
        }
        _ = try await flow.desk.apply(
            .agentStatus(number: 1, by: flow.by, status: .working, slug: nil, expecting: nil))
        let code = await refused(flow.desk, flow.start(files: ["design.md"]))
        XCTAssertEqual(code, "tracker_review_held")
    }

    /// A round the owner stopped, or one that waits, is not skipped by the
    /// session: it would begin the review again with no word of theirs
    /// (codex review of task 390, round 1, finding 1).
    func testARoundThatIsHeldIsNotSkipped() async throws {
        for way in ["stopped", "waits"] {
            let flow = try await review()
            try await flow.round([found], bar: ["Д1"])
            try await flow.change(.told)
            _ = try await flow.desk.apply(flow.start())
            if way == "stopped" {
                try await flow.change(.stopped)
            } else {
                try await flow.change(
                    .next(
                        .wait(until: nil, out: [ReviewOut(agent: ReviewFlow.reviewer, why: .login)]), id: "other",
                        again: false))
            }
            var code = await refused(flow.desk, noRound())
            XCTAssertEqual(code, "tracker_review_held", way)
            code = await refused(flow.desk, flow.start())
            XCTAssertEqual(code, "tracker_review_held", way)
        }
    }

    /// A wait has no program: it keeps the run of the last one, whose log
    /// says why nobody is left (finding 14).
    func testAWaitKeepsTheRunOfTheLastProgram() async throws {
        let flow = try await review()
        _ = try await flow.desk.apply(flow.start())
        let last = try await flow.work().run.id
        let out = [ReviewOut(agent: ReviewFlow.reviewer, why: .crashed, said: "упал")]
        try await flow.change(.next(.wait(until: nil, out: out), id: "other", again: false))
        XCTAssertEqual(doc().reviewRun?.phase, .waiting)
        XCTAssertEqual(doc().reviewRun?.id, last)
        try await flow.change(.anew(.run(ReviewFlow.reviewer, out: []), id: "third", byOwner: true))
        XCTAssertEqual(doc().reviewRun?.id, "third")
    }

    /// With nobody to review it the owner lets the task go as it is, by
    /// their acceptance of the stage said since the round began (finding 3).
    func testTheOwnerLetsTheTaskGoWithNoReview() async throws {
        for called in [true, false] {
            let flow = try await working("build", entered: "design, build")
            try await say(flow, "#1 review принимаю")
            _ = try await flow.desk.apply(step("review"))
            let before = await refused(flow.desk, step("verify"))
            XCTAssertEqual(before, "tracker_review_owed", "said before the round")
            _ = try await flow.desk.apply(
                flow.start(reviewer: .wait(until: nil, out: [ReviewOut(agent: ReviewFlow.reviewer, why: .login)])))
            if called {
                _ = try await flow.desk.apply(hand(reason: "ревьюить некому"))
                let silent = await refused(flow.desk, step("verify"))
                XCTAssertEqual(silent, "tracker_stage_limit")
            }
            try await say(flow, "#1 review принимаю")
            _ = try await flow.desk.apply(step("verify"))
            XCTAssertEqual(doc().stage, "verify")
            XCTAssertEqual(doc().status, .working)
            XCTAssertNil(doc().over)
            XCTAssertNil(doc().reviewRun)
            XCTAssertEqual(
                notes().filter { $0.hasPrefix("stage review accepted by ") },
                ["stage review accepted by a on the owner's word: #1 review принимаю"], "\(notes())")
        }
    }

    // MARK: Left behind

    func testTheOwnersHandAndAnotherStageEndTheRun() async throws {
        for way in ["back", "returned", "waits", "deferred", "dropped"] {
            let flow = try await review()
            _ = try await flow.desk.apply(flow.start())
            let id = try await flow.work().run.id
            switch way {
            case "back": _ = try await flow.desk.apply(step("build"))
            case "returned":
                _ = try await flow.desk.apply(
                    .returnToStage(number: 1, stage: "review", text: nil, workflow: workflow))
            case "waits":
                _ = try await flow.desk.apply(
                    .agentStatus(number: 1, by: a, status: .waiting, slug: nil, expecting: nil, workflow: workflow, waits: [2]))
            case "deferred": _ = try await flow.desk.apply(.setStatus(number: 1, status: .deferred, workflow: workflow))
            default: _ = try await flow.desk.apply(.setStatus(number: 1, status: .dropped, workflow: workflow))
            }
            XCTAssertNil(doc().reviewRun, way)
            do {
                try await flow.change(.stopped, run: id)
                XCTFail("\(way): the run went on")
            } catch {
                XCTAssertNotNil(error as? TrackerRefusal, way)
            }
        }
    }

    /// A step of the session's takes no stop of the owner's away: back on
    /// the stage the review begins on the owner's words alone, and the step
    /// past it ends it (round 2, finding 2).
    func testTheOwnersStopOutlivesTheSessionsStepBack() async throws {
        for way in ["back", "waits", "nobody", "design"] {
            let flow = try await review()
            _ = try await flow.desk.apply(flow.start())
            if way == "nobody" {
                // Nobody left to review: the wait is for the owner's word
                // as well (round 3, finding 3).
                try await flow.change(.next(.wait(until: nil, out: []), id: ReviewFlow.newID()))
            } else {
                try await flow.change(.stopped)
            }
            if way == "design" {
                // A review of the design does not write over it (round 3,
                // finding 2).
                _ = try await flow.desk.apply(step("design"))
                let code = await refused(flow.desk, flow.start(files: ["design.md"]))
                XCTAssertEqual(code, "tracker_review_held", way)
                XCTAssertEqual(doc().reviewRun?.phase, .stopped, way)
                continue
            } else if way != "waits" {
                _ = try await flow.desk.apply(step("build"))
                XCTAssertNil(doc().liveReviewRun, "nothing to show on another stage")
                let shown = await flow.desk.index().item(1)?.reviewRun
                XCTAssertNil(shown)
                _ = try await flow.desk.apply(step("review"))
            } else {
                _ = try await flow.desk.apply(
                    .agentStatus(
                        number: 1, by: a, status: .waiting, slug: nil, expecting: nil, workflow: workflow, waits: [2]))
                _ = try await flow.desk.apply(.setStatus(number: 2, status: .dropped, workflow: workflow))
                _ = try await flow.desk.apply(
                    .agentStatus(number: 1, by: a, status: .working, slug: nil, expecting: nil, workflow: workflow))
            }
            XCTAssertEqual(doc().liveReviewRun?.phase, way == "nobody" ? .waiting : .stopped, way)
            let code = await refused(flow.desk, flow.start())
            XCTAssertEqual(code, "tracker_review_held", way)
            try await say(flow, "запускай ревью")
            _ = try await flow.desk.apply(flow.start(quote: "запускай ревью"))
            XCTAssertEqual(doc().reviewRun?.phase, .reviewer, way)
        }
    }

    /// The holder gone, the review goes on: its result waits in the task.
    func testTheHolderGoneLeavesTheReviewGoing() async throws {
        let flow = try await review()
        _ = try await flow.desk.apply(flow.start())
        _ = try await flow.desk.apply(.setStatus(number: 1, status: .open, workflow: workflow))
        XCTAssertEqual(doc().reviewRun?.phase, .reviewer)
        try await flow.reviewed([])
        XCTAssertEqual(results().count, 1)
    }

    // MARK: The design

    func testADesignIsNotHandedOverUnreviewed() async throws {
        let flow = try await design()
        var code = await refused(flow.desk, hand())
        XCTAssertEqual(code, "tracker_design_unreviewed")
        code = await refused(flow.desk, flow.start())
        XCTAssertEqual(code, "tracker_brief_files")
        // A call with a question is open.
        _ = try await flow.desk.apply(hand(reason: "пропустить ревью?"))
        XCTAssertEqual(doc().status, .review)

        let reviewed = try await design()
        try await reviewed.round([found], bar: ["Д1"], files: ["design.md"])
        XCTAssertEqual(results().last?.stage, "design")
        XCTAssertEqual(results().last?.round, 1)
        _ = try await reviewed.desk.apply(hand())
        XCTAssertEqual(doc().status, .review)

        let auto = try await design(more: [("mode", "auto")])
        code = await refused(auto.desk, step("build"))
        XCTAssertEqual(code, "tracker_design_unreviewed")
        try await auto.round(files: ["design.md"])
        _ = try await auto.desk.apply(step("build"))
        XCTAssertEqual(doc().stage, "build")
    }

    /// The owner who takes a design as it is lets it go unreviewed.
    func testTheOwnersAcceptanceLetsADesignGo() async throws {
        let flow = try await design()
        _ = try await flow.desk.apply(hand(reason: "смотри сам"))
        _ = try await flow.desk.apply(.acceptStage(number: 1, stage: "design", since: doc().wait, workflow: workflow))
        _ = try await flow.desk.apply(step("build"))
        XCTAssertEqual(doc().stage, "build")
    }

    /// The first review of a design goes, the second says how the approach
    /// changed, the third on the owner's words; a return counts anew.
    func testTheRoundsOfADesign() async throws {
        let flow = try await design()
        try await flow.round(files: ["design.md"])
        var code = await refused(flow.desk, flow.start(files: ["design.md"]))
        XCTAssertEqual(code, "tracker_design_round")
        put("design.md", "другой подход")
        try await flow.round(files: ["design.md"], reason: "клон вместо копии")
        XCTAssertTrue(notes().contains("review asked again by a: клон вместо копии"), "\(notes())")
        code = await refused(flow.desk, flow.start(files: ["design.md"], reason: "ещё"))
        XCTAssertEqual(code, "tracker_design_round")
        try await say(flow, "дай ещё круг")
        try await flow.round(files: ["design.md"], quote: "дай ещё круг")
        XCTAssertEqual(results().map(\.round), [1, 2, 3])

        _ = try await flow.desk.apply(hand())
        _ = try await flow.desk.apply(.returnToStage(number: 1, stage: "design", text: "иначе", workflow: workflow))
        _ = try await flow.desk.apply(.agentStatus(number: 1, by: a, status: .working, slug: nil, expecting: nil))
        code = await refused(flow.desk, hand())
        XCTAssertEqual(code, "tracker_design_unreviewed", "the review before the return is of the old one")
        try await flow.round(files: ["design.md"])
        XCTAssertEqual(results().last?.round, 1)
    }

    /// The owner who answers the session's question by a press asks the
    /// third round as their words do (task 412: the third round of task
    /// 111 stood refused after «Третий круг по дельте»).
    func testAPressedAnswerAsksTheThirdRoundOfADesign() async throws {
        let flow = try await design()
        try await flow.round(files: ["design.md"])
        try await flow.round(files: ["design.md"], reason: "клон вместо копии")
        _ = try await flow.desk.apply(
            .agentAsk(
                number: 1, by: a,
                question: TrackerQuestion(
                    number: 0, title: "Ещё круг?", text: "", by: "", options: ["Третий круг по дельте", "Хватит"]),
                optional: false))
        _ = try await flow.desk.apply(.answerQuestion(number: 1, offer: 1, answer: .option(1)))
        try await flow.round(files: ["design.md"], quote: "Третий круг по дельте")
        XCTAssertEqual(results().map(\.round), [1, 2, 3])
    }

    /// A design under way when the app began to review: the session was given
    /// both briefs, and its review counts.
    func testADesignReviewedBeforeThisCounts() async throws {
        let flow = try await design(more: [("briefs", "1=design:"), ("judge_briefs", "2=1")])
        let text = read() + "\n## 2026-12-17 15:00:00 +05:00 · note\n\nbrief 1 of stage design given to a\n"
            + "\n## 2026-12-17 15:10:00 +05:00 · note\n\njudge brief 2 on brief 1 given to a\n"
        try text.write(toFile: tracker + "/1-zadacha/task.md", atomically: false, encoding: .utf8)
        await flow.desk.rescan()
        _ = try await flow.desk.apply(hand())
        XCTAssertEqual(doc().status, .review)
    }

    // MARK: After the result

    /// The verdicts are the judge's alone; what to do with a finding the
    /// session may decide otherwise, saying why.
    func testTheSessionChangesWhatItDoesNotTheVerdict() async throws {
        let flow = try await review()
        let other = TrackerFinding(title: "Мигает", verdict: .defect, rule: "Д1", fate: .offer, severity: .minor)
        try await flow.round([found, other], bar: ["Д1"])
        var code = await refused(
            flow.desk,
            .agentReview(number: 1, by: a, review: TrackerReviewPost(round: 1, hasVerdicts: true), workflow: workflow))
        XCTAssertEqual(code, "tracker_review_by_app")
        for bad in [
            TrackerFateGiven(finding: 3, fate: .fix, reason: "x"),
            TrackerFateGiven(finding: 2, fate: .fix, reason: "  "),
            TrackerFateGiven(finding: 2, fate: .task, reason: "x"),
            TrackerFateGiven(finding: 2, fate: .task, task: 9, reason: "x"),
            TrackerFateGiven(finding: 2, fate: .fix, task: 2, reason: "x"),
        ] {
            code = await refused(flow.desk, fates(1, [bad]))
            XCTAssertEqual(code, "tracker_bad_review", "\(bad)")
        }
        code = await refused(flow.desk, fates(2, [TrackerFateGiven(finding: 2, fate: .fix, reason: "x")]))
        XCTAssertEqual(code, "tracker_no_round")

        _ = try await flow.desk.apply(
            fates(1, [TrackerFateGiven(finding: 2, fate: .task, task: 2, reason: "покрыта другой")]))
        var result = try XCTUnwrap(results().last)
        XCTAssertEqual(results().count, 1)
        XCTAssertTrue(result.corrected)
        XCTAssertEqual(result.by, "a")
        XCTAssertEqual(result.findings[1].verdict, .defect)
        XCTAssertEqual(result.findings[1].fate, .task)
        XCTAssertEqual(result.findings[1].task, 2)
        XCTAssertEqual(result.findings[1].judge, .offer)
        XCTAssertEqual(result.findings[1].why, "покрыта другой")
        XCTAssertEqual(result.findings[0], results().first?.findings[0])
        _ = try await flow.desk.apply(fates(1, [TrackerFateGiven(finding: 2, fate: .offer, reason: "всё же владельцу")]))
        result = try XCTUnwrap(results().last)
        XCTAssertNil(result.findings[1].judge, "as the judge advised again")
    }

    /// Another task than the judge named is another advice: the result keeps
    /// both and the reason; the judge's own again is none (round 2,
    /// finding 4).
    func testAnotherTaskThanTheJudgesIsSaid() async throws {
        let flow = try await review()
        _ = try await flow.desk.apply(.addTask(epic: nil, title: "Третья", body: nil, after: nil))
        _ = try await flow.desk.apply(.setStatus(number: 3, status: .deferred, workflow: workflow))
        var covered = TrackerFinding(title: "Мигает", verdict: .defect, rule: "Д1", fate: .task, severity: .minor)
        covered.task = 2
        try await flow.round([covered], bar: ["Д1"])
        for (fate, task, judge, advised) in [
            (TrackerFindingFate.task, 3, TrackerFindingFate.task, 2), (.fix, nil, .task, 2), (.task, 3, .task, 2),
            (.task, 2, nil, nil),
        ] as [(TrackerFindingFate, Int?, TrackerFindingFate?, Int?)] {
            _ = try await flow.desk.apply(
                fates(1, [TrackerFateGiven(finding: 1, fate: fate, task: task, reason: "там же")]))
            let finding = try XCTUnwrap(results().last?.findings[0])
            XCTAssertEqual(finding.fate, fate)
            XCTAssertEqual(finding.task, task)
            XCTAssertEqual(finding.judge, judge, "\(fate) \(String(describing: task))")
            XCTAssertEqual(finding.judgeTask, advised, "\(fate) \(String(describing: task))")
        }
    }

    /// What the judge advised to offer the owner is offered, or the session
    /// says why not, before the task goes on.
    func testAFindingToOfferHoldsTheWayOn() async throws {
        let first = TrackerFinding(title: "Мигает", verdict: .defect, rule: "Д1", fate: .offer, severity: .minor)
        let second = TrackerFinding(title: "Серое", verdict: .defect, rule: "Д1", fate: .offer, severity: .minor)
        let flow = try await review()
        try await flow.round([first, found, second], bar: ["Д1"])
        var code = await refused(flow.desk, step("verify"))
        XCTAssertEqual(code, "tracker_findings_unoffered")
        code = await refused(flow.desk, offer(7))
        XCTAssertEqual(code, "tracker_no_finding")
        _ = try await flow.desk.apply(offer(3))
        do {
            _ = try await flow.desk.apply(step("verify"))
            XCTFail("finding 1 is not offered")
        } catch {
            XCTAssertEqual(error as? TrackerRefusal, .findingsUnoffered(1, round: 1, [1]))
        }
        _ = try await flow.desk.apply(fates(1, [TrackerFateGiven(finding: 1, fate: .fix, reason: "одна строка")]))
        _ = try await flow.desk.apply(step("verify"))
        XCTAssertEqual(doc().stage, "verify")
        XCTAssertEqual(
            doc().entries.compactMap { TrackerFormat.offer(in: $0)?.finding },
            [TrackerOfferFinding(brief: 1, number: 3)])
    }

    /// A session whose tools have no field for the finding offers without:
    /// an offer after the result counts for one.
    func testAnOfferThatNamesNoFindingCountsForOne() async throws {
        let flow = try await review()
        _ = try await flow.desk.apply(offer())
        let first = TrackerFinding(title: "Мигает", verdict: .defect, rule: "Д1", fate: .offer, severity: .minor)
        try await flow.round([first], bar: ["Д1"])
        let code = await refused(flow.desk, step("verify"))
        XCTAssertEqual(code, "tracker_findings_unoffered", "the offer before is of something else")
        _ = try await flow.desk.apply(offer())
        _ = try await flow.desk.apply(step("verify"))
        XCTAssertEqual(doc().stage, "verify")
    }

    /// An offer of a session that could name the finding and did not is of
    /// something else, and the finding stays owed (round 2, finding 3).
    func testAnOfferOfSomethingElseLeavesTheFindingOwed() async throws {
        let flow = try await review()
        let first = TrackerFinding(title: "Мигает", verdict: .defect, rule: "Д1", fate: .offer, severity: .minor)
        try await flow.round([first], bar: ["Д1"])
        _ = try await flow.desk.apply(offer(asked: true))
        let code = await refused(flow.desk, step("verify"))
        XCTAssertEqual(code, "tracker_findings_unoffered")
        _ = try await flow.desk.apply(offer(1, asked: true))
        _ = try await flow.desk.apply(step("verify"))
        XCTAssertEqual(doc().stage, "verify")
    }

    /// The owner's answer on a round the task went past corrects that round
    /// and leaves what the last one owes (round 2, finding 1).
    func testALateAnswerOnAnEarlierRoundLeavesTheLastOwed() async throws {
        let flow = try await review()
        var silent = TrackerFinding(title: "Окно моргает", verdict: .notDefect, fate: .none, reason: "редко")
        silent.ask = TrackerFindingAsk(text: "когда окно моргает при входе", severity: .minor)
        try await flow.round([silent], bar: ["Д1"])
        let question = try XCTUnwrap(results().last?.findings[0].ask?.question)
        try await flow.change(.told)
        _ = try await flow.desk.apply(step("verify"))
        _ = try await flow.desk.apply(step("review"))
        let offered = TrackerFinding(title: "Мигает", verdict: .defect, rule: "Д1", fate: .offer, severity: .minor)
        try await flow.round([offered], bar: ["Д1"])
        try await flow.change(.told)
        _ = try await flow.desk.apply(.answerQuestion(number: 1, offer: question, answer: .option(2)))
        do {
            _ = try await flow.desk.apply(step("verify"))
            XCTFail("the last round's finding is not offered")
        } catch {
            XCTAssertEqual(error as? TrackerRefusal, .findingsUnoffered(1, round: 2, [1]))
        }
    }

    /// What a round left to offer stays owed in the rounds after it: the
    /// refusal names the last round's first, and an offer that names a
    /// finding is of the round that asks for it (finding 6).
    func testAnOfferIsOfTheRoundThatAsksForIt() async throws {
        let offered = TrackerFinding(title: "Мигает", verdict: .defect, rule: "Д1", fate: .offer, severity: .minor)
        for lastOwes in [false, true] {
            let flow = try await review()
            try await flow.round([offered], bar: ["Д1"])
            try await flow.change(.told)
            try await flow.round([lastOwes ? offered : found], bar: ["Д1"])
            var asked: [TrackerRefusal?] = []
            for _ in 0..<(lastOwes ? 2 : 1) {
                do {
                    _ = try await flow.desk.apply(step("verify"))
                    XCTFail("a finding is not offered")
                } catch {
                    asked.append(error as? TrackerRefusal)
                }
                _ = try await flow.desk.apply(offer(1))
            }
            XCTAssertEqual(
                asked,
                lastOwes
                    ? [.findingsUnoffered(1, round: 2, [1]), .findingsUnoffered(1, round: 1, [1])]
                    : [.findingsUnoffered(1, round: 1, [1])])
            XCTAssertEqual(
                doc().entries.compactMap { TrackerFormat.offer(in: $0)?.finding?.brief }, lastOwes ? [3, 1] : [1])
            _ = try await flow.desk.apply(step("verify"))
            XCTAssertEqual(doc().stage, "verify")
        }
    }

    /// A step back and a new entry leave it owed; once the task went past
    /// the stage it is not asked again (finding 7).
    func testAFindingToOfferIsOwedPastANewEntry() async throws {
        let offered = TrackerFinding(title: "Мигает", verdict: .defect, rule: "Д1", fate: .offer, severity: .minor)
        let flow = try await review()
        try await flow.round([offered], bar: ["Д1"])
        try await flow.change(.told)
        _ = try await flow.desk.apply(step("build"))
        _ = try await flow.desk.apply(step("review"))
        try await flow.round()
        try await flow.change(.told)
        var code = await refused(flow.desk, step("verify"))
        XCTAssertEqual(code, "tracker_findings_unoffered")
        _ = try await flow.desk.apply(offer(1))
        _ = try await flow.desk.apply(step("verify"))

        let past = try await review(more: [("extra", "review 3 0")])
        try await past.round([offered], bar: ["Д1"])
        try await past.change(.told)
        // Past the stage with it owed, as before the rule.
        var text = read()
        text = TrackerFormat.appending(
            TrackerEntry(at: TrackerFormat.entryTime(now, zone: zone), author: "note", text: "stage verify by a"),
            to: text)
        text = TrackerFormat.appending(
            TrackerEntry(at: TrackerFormat.entryTime(now, zone: zone), author: "note", text: "stage review by a"),
            to: text)
        try text.write(toFile: tracker + "/1-zadacha/task.md", atomically: false, encoding: .utf8)
        await past.desk.rescan()
        code = await refused(past.desk, step("verify"))
        XCTAssertNil(code)
    }

    /// Offers that name no finding count for results they came after: two
    /// made after the first round pay for nothing of the second (finding 8).
    func testAnOfferCountsForNoLaterRound() async throws {
        let offered = TrackerFinding(title: "Мигает", verdict: .defect, rule: "Д1", fate: .offer, severity: .minor)
        let flow = try await review()
        try await flow.round([offered], bar: ["Д1"])
        try await flow.change(.told)
        _ = try await flow.desk.apply(offer())
        _ = try await flow.desk.apply(offer())
        try await flow.round([offered], bar: ["Д1"])
        do {
            _ = try await flow.desk.apply(step("verify"))
            XCTFail("the second round's finding is not offered")
        } catch {
            XCTAssertEqual(error as? TrackerRefusal, .findingsUnoffered(1, round: 2, [1]))
        }
        _ = try await flow.desk.apply(offer())
        _ = try await flow.desk.apply(step("verify"))
        XCTAssertEqual(doc().stage, "verify")
    }

    // MARK: The bar

    /// A class of cases the bar is silent about is asked of the owner, and
    /// their answer corrects the result.
    func testTheOwnersAnswerOnTheBarCorrectsTheResult() async throws {
        func asked() async throws -> ReviewFlow {
            let flow = try await review()
            var silent = TrackerFinding(title: "Окно моргает", verdict: .notDefect, fate: .none, reason: "редко")
            silent.ask = TrackerFindingAsk(text: "когда окно моргает при входе", severity: .important)
            try await flow.round([found, silent], bar: ["Д1"])
            return flow
        }
        var flow = try await asked()
        let question = try XCTUnwrap(results().last?.findings[1].ask?.question)
        XCTAssertEqual(doc().offers[question], .may, "the task does not wait for it")
        let put = try XCTUnwrap(doc().entries.compactMap(TrackerFormat.question(in:)).last)
        XCTAssertEqual(put.title, "Считать ли дефектом, когда окно моргает при входе?")
        XCTAssertEqual(put.options, ["Дефект, важный", "Не дефект"])
        XCTAssertEqual(put.recommended, 2)
        XCTAssertEqual(put.by, "Saqlume")
        // Words are no answer to it, the session's neither.
        var code = await refused(
            flow.desk,
            .answerQuestion(number: 1, offer: question, answer: .words("ну дефект")))
        XCTAssertEqual(code, "tracker_bar_question")
        code = await refused(
            flow.desk, .agentEndQuestion(number: 1, by: a, offer: question, end: .withdraw("не нужен")))
        XCTAssertEqual(code, "tracker_bar_question")

        _ = try await flow.desk.apply(
            .answerQuestion(number: 1, offer: question, answer: .option(1)))
        var finding = try XCTUnwrap(results().last?.findings[1])
        XCTAssertEqual(results().count, 1)
        XCTAssertEqual(finding.verdict, .defect)
        XCTAssertEqual(finding.severity, .important)
        XCTAssertEqual(finding.fate, .fix)
        XCTAssertTrue(finding.byOwner)
        // Grave and fixed here: a round checks the fix.
        code = await refused(flow.desk, step("verify"))
        XCTAssertEqual(code, "tracker_fix_unreviewed")

        flow = try await asked()
        _ = try await flow.desk.apply(
            .answerQuestion(number: 1, offer: question, answer: .option(2)))
        finding = try XCTUnwrap(results().last?.findings[1])
        XCTAssertEqual(finding.verdict, .notDefect)
        XCTAssertTrue(finding.byOwner)
        _ = try await flow.desk.apply(step("verify"))
    }

    /// The same report again, after a write cut short, is the same file;
    /// another under its name goes beside it.
    func testAReportKeepsAFileOfItsNameThatIsNotIt() async throws {
        let flow = try await review()
        put("review-1.md", "чужое")
        _ = try await flow.desk.apply(flow.start())
        try await flow.reviewed([])
        XCTAssertEqual(file("review-1.md"), "чужое")
        XCTAssertNotNil(file("review-1-2.md"))
    }

    /// The reports Saqlume laid are not the session's to replace: a file of
    /// its own under such a name goes beside, and is its own to put again
    /// (finding 4).
    func testASessionDoesNotReplaceAReport() async throws {
        let flow = try await review()
        _ = try await flow.desk.apply(flow.start())
        try await flow.reviewed([])
        let report = try XCTUnwrap(file("review-1.md"))
        for (name, text) in [("review-1.md", "мой отчёт"), ("review-1-2.md", "ещё раз")] {
            _ = try await flow.desk.apply(.putFile(number: 1, by: a, name: name, source: .text(text)))
            XCTAssertEqual(file("review-1.md"), report)
            XCTAssertEqual(file("review-1-2.md"), text)
        }
        XCTAssertEqual(doc().agentFiles, ["review-1.md", "review-1-2.md"])
    }
}
