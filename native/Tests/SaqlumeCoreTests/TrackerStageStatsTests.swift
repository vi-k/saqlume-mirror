import Foundation
import XCTest

@testable import SaqlumeCore

/// The stage figures over tasks' ways (task 102).
final class TrackerStageStatsTests: XCTestCase {
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!

    private let cycle: TrackerCycle = {
        guard case let .success(workflow) = TrackerWorkflow.parse(TrackerWorkflowStandard.text(.en)),
            let cycle = workflow.cycles[.task]
        else { fatalError("the standard workflow does not parse") }
        return cycle
    }()

    /// A task from `HH:MM author text` lines of one day.
    private func task(_ number: Int, _ type: TrackerTaskType? = nil, _ lines: [String]) -> TrackerStageSample {
        let entries = lines.map { line in
            let parts = line.split(separator: " ", maxSplits: 2).map(String.init)
            return TrackerEntry(at: "2026-12-05 \(parts[0])", author: parts[1], text: parts[2])
        }
        return TrackerStageSample(
            number: number, type: type, journey: TrackerStageJourney.read(entries, cycle: cycle, zone: zone))
    }

    private func figures(_ stats: TrackerStageStats, _ stage: String) -> TrackerStageFigures {
        stats.stages.first { $0.stage == stage }!
    }

    /// Design handed over once and accepted, build done: the first time.
    private func straight(_ number: Int, _ type: TrackerTaskType? = nil, at hour: Int = 10) -> TrackerStageSample {
        let h = String(format: "%02d", hour)
        return task(number, type, [
            "\(h):00 note stage design by s",
            "\(h):10 note ready for review by s",
            "\(h):30 note stage design accepted by owner",
            "\(h):30 note stage build by s",
            "\(h):50 note done by s",
        ])
    }

    func testAStageTakenTheFirstTime() {
        let stats = TrackerStageStats.count([straight(1)], cycle: cycle, last: nil, type: nil)
        let design = figures(stats, "design")
        XCTAssertEqual(design.passed, 1)
        XCTAssertEqual(design.decided, 1)
        XCTAssertEqual(design.firstTime, 1)
        XCTAssertEqual(design.work, TrackerTimeSpread(median: 10 * 60, longest: 10 * 60, longestTask: 1))
        XCTAssertEqual(design.waited, TrackerTimeSpread(median: 20 * 60, longest: 20 * 60, longestTask: 1))
        XCTAssertEqual(figures(stats, "build").waited, nil)
        XCTAssertEqual(figures(stats, "review").passed, 0)
        XCTAssertEqual(stats.stages.map(\.stage), cycle.stages.map(\.id))
    }

    // A return from the trial to build: build is returned to, the trial is
    // stayed on twice; neither is the first time.
    func testAReturnTakesTheFirstTimeFromBothStages() {
        let back = task(2, nil, [
            "10:00 note stage build by s",
            "10:20 note stage trial by s",
            "10:21 note ready for review by s",
            "10:30 owner переделай",
            "10:31 note review withdrawn by s",
            "10:31 note stage build by s",
            "10:50 note stage trial by s",
            "10:51 note ready for review by s",
            "11:00 note stage trial accepted by owner",
            "11:00 note stage review by s",
        ])
        let stats = TrackerStageStats.count([back], cycle: cycle, last: nil, type: nil)
        let build = figures(stats, "build"), trial = figures(stats, "trial")
        XCTAssertEqual(build.returns, 1)
        XCTAssertEqual(build.returnsFrom, ["trial": 1])
        XCTAssertEqual(build.firstTime, 0)
        XCTAssertEqual(build.work?.median, 39 * 60)
        XCTAssertEqual(trial.returns, 0)
        XCTAssertEqual(trial.firstTime, 0)
        XCTAssertEqual(trial.decided, 1)
        // 10:20–10:31 and 10:50–11:00, less the waits 10:21–10:30 and 10:51–11:00.
        XCTAssertEqual(trial.work?.median, 3 * 60)
        XCTAssertEqual(trial.waited?.median, 18 * 60)
        // The stage it is on is passed but not decided.
        let review = figures(stats, "review")
        XCTAssertEqual(review.passed, 1)
        XCTAssertEqual(review.decided, 0)
        XCTAssertNil(review.work)
        // One returned of one passed is more than a third.
        XCTAssertEqual(build.hint, .hold)
    }

    // The owner's words before a return are a comment of the stage it went
    // back to, the newest first; a return without words is none, but it is
    // counted in the times (task 103).
    func testAReturnWithTheOwnersWordsIsACommentOfItsStage() {
        let first = task(4, nil, [
            "10:00 note stage build by s",
            "10:20 note stage trial by s",
            "10:21 note ready for review by s",
            "10:30 owner кнопки справа",
            "10:30 owner и подпись короче",
            "10:31 note review withdrawn by s",
            "10:31 note stage build by s",
        ])
        let later = task(5, nil, [
            "11:00 note stage build by s",
            "11:20 note stage trial by s",
            "11:21 note ready for review by s",
            "11:30 owner опять не то",
            "11:31 note review withdrawn by s",
            "11:31 note stage build by s",
        ])
        let silent = task(6, nil, [
            "12:00 note stage build by s",
            "12:20 note stage trial by s",
            "12:30 note returned to stage build by owner",
        ])
        let build = figures(
            TrackerStageStats.count([first, later, silent], cycle: cycle, last: nil, type: nil), "build")
        XCTAssertEqual(build.returns, 3)
        XCTAssertEqual(build.returnTimes.count, 3)
        XCTAssertEqual(build.comments.map(\.task), [5, 4])
        XCTAssertEqual(build.comments.map(\.from), ["trial", "trial"])
        XCTAssertEqual(build.comments.last?.words, "кнопки справа\n\nи подпись короче")
        XCTAssertEqual(build.comments.first?.at, TrackerStageJourney.time("2026-12-05 11:31", zone: zone))
    }

    // Handed over twice on one stay is no first time.
    // The answer of task 103: comments let go are left out before the
    // newest fifty are taken; long words are cut; a rule counts the returns
    // after it (review of task 103, findings 18, 20 and 21).
    func testTheAnswerTakesTheNewestFiftyCommentsLeftAndCutsLongWords() {
        func clock(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }
        let samples = (1...51).map { number in
            let at = clock(600 + 2 * number)
            let words = number == 50 ? String(repeating: "я", count: 600) : "слова \(number)"
            return task(number, nil, [
                "\(at) note stage build by s", "\(at) note stage trial by s", "\(at) owner \(words)",
                "\(at) note returned to stage build by owner",
            ])
        }
        let stats = TrackerStageStats.count(samples, cycle: cycle, last: nil, type: nil)
        var marks = TrackerWorkflowNotes.Marks()
        marks.dismissed = [.init(task: 51, at: "2026-12-05 \(clock(600 + 2 * 51))")]
        marks.rules = [.init(text: "правило", key: .init(task: 99, at: "2026-12-04 09:00"), added: "2026-12-05 11:00")]
        let payload = LiveHelperDaemon.stageStatsPayload(stats, cycle: cycle, notes: ["build": marks], zone: zone)
        guard case let .array(stages)? = payload["stages"],
            case let .object(build)? = stages.first(where: {
                if case let .object(fields) = $0 { fields["stage"] == .string("build") } else { false }
            }),
            case let .array(comments)? = build["comments"], case let .array(rules)? = build["rules"]
        else { return XCTFail("no build: \(payload)") }
        XCTAssertEqual(LiveHelperDaemon.stageCommentsShown, 50)
        XCTAssertEqual(comments.count, 50)
        func field(_ value: JSONValue, _ name: String) -> JSONValue? {
            if case let .object(fields) = value { fields[name] } else { nil }
        }
        XCTAssertEqual(field(comments[0], "task"), .number(50))
        XCTAssertEqual(field(comments[49], "task"), .number(1))
        XCTAssertEqual(field(comments[0], "words"), .string(String(repeating: "я", count: LiveHelperDaemon.stageCommentLength - 1) + "…"))
        XCTAssertEqual(field(comments[1], "words"), .string("слова 49"))
        // Returns after 11:00: of tasks 31 to 51, and of task 30 at 11:00,
        // which the rule did not see (task 163).
        XCTAssertEqual(rules.count, 1)
        XCTAssertEqual(field(rules[0], "returns_after"), .number(22))
    }

    // Task 163: two returns of one task in one minute are two comments,
    // each with its number; one let go leaves the other. A rule counts as
    // after it the returns of its own minute it did not see.
    func testTwoReturnsOfAMinuteAreTwoAndARuleCountsItsMinute() {
        let twice = task(4, nil, [
            "10:00 note stage build by s",
            "10:20 note stage trial by s",
            "10:20 owner не то",
            "10:20 note stage build by s",
            "10:20 note stage trial by s",
            "10:20 owner и снова не то",
            "10:20 note stage build by s",
        ])
        let other = task(5, nil, [
            "10:00 note stage build by s",
            "10:19 note stage trial by s",
            "10:20 owner мимо",
            "10:20 note stage build by s",
        ])
        let stats = TrackerStageStats.count([twice, other], cycle: cycle, last: nil, type: nil)
        XCTAssertEqual(figures(stats, "build").comments.map { [$0.task, $0.nth] }, [[5, 1], [4, 2], [4, 1]])

        var marks = TrackerWorkflowNotes.Marks()
        marks.dismissed = [.init(task: 4, at: "2026-12-05 10:20")]
        // Written in the same minute, having seen the first return of task 4
        // and that of task 5: only the second of task 4 came after it.
        marks.rules = [
            .init(
                text: "правило", key: .init(task: 4, at: "2026-12-05 10:20"), added: "2026-12-05 10:20",
                seen: [.init(task: 4, at: "2026-12-05 10:20"), .init(task: 5, at: "2026-12-05 10:20")])
        ]
        let payload = LiveHelperDaemon.stageStatsPayload(stats, cycle: cycle, notes: ["build": marks], zone: zone)
        guard case let .array(stages)? = payload["stages"],
            case let .object(build)? = stages.first(where: {
                if case let .object(fields) = $0 { fields["stage"] == .string("build") } else { false }
            }),
            case let .array(comments)? = build["comments"], case let .array(rules)? = build["rules"]
        else { return XCTFail("no build: \(payload)") }
        func field(_ value: JSONValue, _ name: String) -> JSONValue? {
            if case let .object(fields) = value { fields[name] } else { nil }
        }
        XCTAssertEqual(comments.map { [field($0, "task"), field($0, "nth")] }, [
            [.number(5), .number(1)], [.number(4), .number(2)],
        ])
        XCTAssertEqual(rules.map { field($0, "returns_after") }, [.number(1)])
        XCTAssertEqual(rules.map { field($0, "nth") }, [.number(1)])
    }

    func testTwoHandingsOverAreNoFirstTime() {
        let again = task(3, nil, [
            "10:00 note stage design by s",
            "10:10 note ready for review by s",
            "10:20 owner а края?",
            "10:25 note ready for review by s",
            "10:40 note stage design accepted by owner",
            "10:40 note stage build by s",
        ])
        let design = figures(TrackerStageStats.count([again], cycle: cycle, last: nil, type: nil), "design")
        XCTAssertEqual(design.decided, 1)
        XCTAssertEqual(design.firstTime, 0)
        XCTAssertNil(design.hint)
    }

    // Ten tasks, nine of them straight: the gate may be let go. Nine is too
    // few to say so.
    func testAGateTakenNineTimesOfTenMayBeLetGo() {
        var tasks = (1...9).map { straight($0, at: $0 + 1) }
        tasks.append(task(10, nil, [
            "11:00 note stage design by s",
            "11:10 note ready for review by s",
            "11:20 note ready for review by s",
            "11:30 note stage design accepted by owner",
            "11:30 note stage build by s",
        ]))
        let ten = figures(TrackerStageStats.count(tasks, cycle: cycle, last: nil, type: nil), "design")
        XCTAssertEqual(ten.decided, 10)
        XCTAssertEqual(ten.firstTime, 9)
        XCTAssertEqual(ten.hint, .letGo)
        let nine = figures(TrackerStageStats.count(Array(tasks.prefix(9)), cycle: cycle, last: nil, type: nil), "design")
        XCTAssertNil(nine.hint)
        // Build is no gate: no let go, however straight.
        XCTAssertNil(figures(TrackerStageStats.count(tasks, cycle: cycle, last: nil, type: nil), "build").hint)
    }

    // The newest by their last stage event; dropped and stageless tasks are
    // not counted; the type filters.
    func testTheNewestTasksOfATypeAreTaken() {
        let dropped = task(20, .debt, ["09:00 note stage build by s", "09:30 note dropped by the owner"])
        let stageless = task(21, .debt, ["09:00 owner просто слово"])
        let tasks = [
            straight(1, .debt, at: 10), straight(2, .feature, at: 11), straight(3, .debt, at: 12),
            dropped, stageless,
        ]
        let all = TrackerStageStats.count(tasks, cycle: cycle, last: 2, type: nil)
        XCTAssertEqual(all.taken, 2)
        XCTAssertEqual(all.total, 3)
        XCTAssertEqual(figures(all, "design").work?.longestTask, 3)
        let debts = TrackerStageStats.count(tasks, cycle: cycle, last: nil, type: .debt)
        XCTAssertEqual(debts.taken, 2)
        XCTAssertEqual(figures(debts, "design").passed, 2)
    }

    // Task 104: the standard's design is not for a bug. A bug that went by
    // it before it was a bug counts there neither as passed nor as
    // skipped; the bugs' figures have no design row at all.
    func testAStageCountsNoTaskOfATypeItIsNotFor() {
        let tasks = [straight(1, .bug), straight(2, .feature, at: 11)]
        let all = TrackerStageStats.count(tasks, cycle: cycle, last: nil, type: nil)
        XCTAssertEqual(figures(all, "design").passed, 1)
        XCTAssertEqual(figures(all, "design").work?.longestTask, 2)
        XCTAssertEqual(figures(all, "build").passed, 2)
        XCTAssertEqual(all.stages.map(\.stage), cycle.stages.map(\.id))
        let bugs = TrackerStageStats.count(tasks, cycle: cycle, last: nil, type: .bug)
        XCTAssertEqual(bugs.stages.map(\.stage), cycle.stages.map(\.id).filter { $0 != "design" })
        XCTAssertEqual(figures(bugs, "build").passed, 1)

        // A feature stepped back from design to requirements, then became a
        // bug: read by the bug's variant, the step is still a return
        // (review of task 104, finding 4).
        let entries = [
            TrackerEntry(at: "2026-12-05 10:00", author: "note", text: "stage requirements by s"),
            TrackerEntry(at: "2026-12-05 10:10", author: "note", text: "stage design by s"),
            TrackerEntry(at: "2026-12-05 10:20", author: "note", text: "stage requirements by s"),
        ]
        let journey = TrackerStageJourney.read(entries, cycle: cycle.variant(for: .bug), zone: zone)
        XCTAssertEqual(journey.returns.map(\.to), ["requirements"])
    }

    func testSkippedStagesAreCounted() {
        let skipping = task(4, nil, [
            "10:00 note stage plan skipped by s: one step",
            "10:00 note stage build by s",
        ])
        let stats = TrackerStageStats.count([skipping], cycle: cycle, last: nil, type: nil)
        XCTAssertEqual(figures(stats, "plan").skipped, 1)
        XCTAssertEqual(figures(stats, "plan").passed, 0)
        // Why, by task (codex review of task 102, finding 14).
        XCTAssertEqual(figures(stats, "plan").skips, [TrackerStageSkip(task: 4, reason: "one step")])
    }

    // Codex review of task 102, finding 1: a gate handed over, sent back by
    // the owner's words and left back for build was not accepted the first
    // time, though it was handed over once and stayed on once.
    func testAGateLeftBackUnacceptedIsNoFirstTime() {
        let back = task(6, nil, [
            "10:00 note stage trial by s",
            "10:02 note ready for review by s",
            "10:05 owner переделай",
            "10:06 note review withdrawn by s",
            "10:06 note stage build by s",
        ])
        let trial = figures(TrackerStageStats.count([back], cycle: cycle, last: nil, type: nil), "trial")
        XCTAssertEqual(trial.decided, 1)
        XCTAssertEqual(trial.firstTime, 0)
    }

    // A gate a change to auto let go nobody judged: ten such tasks are no
    // ten of ten, and no hint lets it go.
    func testAGatePassedByAutoIsNotDecided() {
        let tasks = (1...10).map { number in
            task(number, nil, [
                "\(String(format: "%02d", number + 1)):00 note stage design by s",
                "\(String(format: "%02d", number + 1)):10 note gate design passed: mode auto",
                "\(String(format: "%02d", number + 1)):10 note stage build by s",
            ])
        }
        let design = figures(TrackerStageStats.count(tasks, cycle: cycle, last: nil, type: nil), "design")
        XCTAssertEqual(design.passed, 10)
        XCTAssertEqual(design.decided, 0)
        XCTAssertNil(design.hint)
    }

    // Codex review of task 102, finding 7: the last gate holds in auto too,
    // so ten of ten accepted at once is no "may be let go".
    func testTheLastStageIsNeverLetGo() {
        let tasks = (1...10).map { number in
            let h = String(format: "%02d", number + 1)
            return task(number, nil, [
                "\(h):00 note stage acceptance by s",
                "\(h):05 note ready for review by s",
                "\(h):20 note stage acceptance accepted by owner",
                "\(h):25 note done by s",
            ])
        }
        let last = figures(TrackerStageStats.count(tasks, cycle: cycle, last: nil, type: nil), "acceptance")
        XCTAssertEqual(last.decided, 10)
        XCTAssertEqual(last.firstTime, 10)
        XCTAssertNil(last.hint)
    }

    // Codex review of task 102, finding 2: a task dropped and reopened is
    // counted, and the time it was closed is no work.
    func testAReopenedTaskCountsWithoutItsTimeClosed() {
        let reopened = task(7, nil, [
            "10:00 note stage build by s",
            "10:10 note dropped by the owner",
            "10:20 note reopened by the owner",
            "10:30 note taken by s",
            "10:40 note stage trial by s",
        ])
        let stats = TrackerStageStats.count([reopened], cycle: cycle, last: nil, type: nil)
        XCTAssertEqual(stats.taken, 1)
        XCTAssertEqual(figures(stats, "build").work?.median, 30 * 60)
    }

    // A stage the cycle no longer has is no row; the stages around it count.
    func testAStageOutOfTheCycleIsNoRow() {
        let gone = task(5, nil, [
            "10:00 note stage sketch by s",
            "10:20 note stage build by s",
            "10:40 note done by s",
        ])
        let stats = TrackerStageStats.count([gone], cycle: cycle, last: nil, type: nil)
        XCTAssertFalse(stats.stages.contains { $0.stage == "sketch" })
        XCTAssertEqual(figures(stats, "build").firstTime, 1)
        XCTAssertEqual(figures(stats, "build").returns, 0)
    }

    // A wait still on is no time yet, as a visit still on is no work: the
    // task waiting now stays out of the wait's median, not in it with zero
    // (seen on the real tracker: a task handed over for acceptance a minute
    // before showed «0 min»).
    func testAWaitStillOnIsNoWaitYet() {
        let waiting = task(2, nil, [
            "11:00 note stage design by s",
            "11:05 note ready for review by s",
        ])
        let stats = TrackerStageStats.count([straight(1), waiting], cycle: cycle, last: nil, type: nil)
        let design = figures(stats, "design")
        XCTAssertEqual(design.passed, 2)
        XCTAssertEqual(design.waited, TrackerTimeSpread(median: 20 * 60, longest: 20 * 60, longestTask: 1))
        let alone = TrackerStageStats.count([waiting], cycle: cycle, last: nil, type: nil)
        XCTAssertNil(figures(alone, "design").waited)
    }

    func testTheMedianOfAnEvenCountIsBetweenTheMiddleTwo() {
        let spread = TrackerTimeSpread.of([(1, 10), (2, 40), (3, 20), (4, 40)])
        XCTAssertEqual(spread, TrackerTimeSpread(median: 30, longest: 40, longestTask: 2))
        XCTAssertNil(TrackerTimeSpread.of([]))
    }

    // Task 165: the answer stays under the line the window takes, 1 MiB,
    // whatever the cycle and the words: twenty stages, each with fifty
    // returns' words, fifty skips and ten rules, all of the longest and of
    // four-byte characters. The newest words and skips stay, and the answer
    // says how many it leaves out.
    func testTheAnswerStaysUnderTheWindowsLineAtWorst() throws {
        // Joined emoji, twenty-five bytes a character (codex review of task
        // 165, findings 1 and 5).
        let family = "👨‍👩‍👧‍👦"
        let heavy = String(repeating: family, count: 600)
        let moment = Date(timeIntervalSince1970: 1_765_000_000)
        let stages = (1...20).map { stage in
            TrackerStageFigures(
                stage: "stage-\(stage)", passed: 50, skipped: 50,
                skips: (1...50).map { TrackerStageSkip(task: $0, reason: heavy) },
                // An archive of old cycles: stages returned from by the
                // thousand.
                returnsFrom: Dictionary(uniqueKeysWithValues: (1...2000).map {
                    ("old-cycle-stage-number-\($0)", $0)
                }),
                comments: (1...50).map {
                    TrackerStageComment(
                        task: $0, at: moment, stamp: "2026-12-07 10:00:00 +05:00", from: "trial", words: heavy)
                })
        }
        let stats = TrackerStageStats(stages: stages, taken: 50, total: 50)
        var marks = TrackerWorkflowNotes.Marks()
        marks.rules = (1...10).map {
            .init(
                text: String(repeating: family, count: TrackerWorkflowNotes.maximumLength),
                // Of other returns: a rule's own return shows no words.
                key: .init(task: 100 + $0, at: "2026-12-07 10:00:00 +05:00"), added: "2026-12-07 10:00:00 +05:00")
        }
        let notes = Dictionary(uniqueKeysWithValues: stages.map { ($0.stage, marks) })

        let payload = LiveHelperDaemon.stageStatsPayload(stats, cycle: nil, notes: notes, zone: zone)

        let line = try JSONEncoder().encode(JSONValue.object(payload))
        XCTAssertLessThan(line.count, 1 << 20)
        guard case let .array(shown)? = payload["stages"] else { return XCTFail("no stages") }
        XCTAssertEqual(shown.count, 20)
        func field(_ value: JSONValue, _ name: String) -> JSONValue? {
            if case let .object(fields) = value { fields[name] } else { nil }
        }
        for stage in shown {
            guard case let .object(fields) = stage, case let .array(comments)? = fields["comments"],
                case let .array(skips)? = fields["skips"], case let .object(sources)? = fields["returns_from"]
            else { return XCTFail("no stage: \(stage)") }
            // Every stage keeps its newest, as the figures give them; an
            // empty list fails the case, not the run (codex review of task
            // 165, round 2, finding 10).
            guard let newest = comments.first, let reason = skips.first else {
                return XCTFail("a stage without its newest: \(comments.count) words, \(skips.count) reasons")
            }
            XCTAssertEqual(field(newest, "task"), .number(1))
            XCTAssertEqual(field(reason, "task"), .number(1))
            XCTAssertEqual(fields["comments_more"], .number(Double(50 - comments.count)))
            XCTAssertEqual(fields["skips_more"], .number(Double(50 - skips.count)))
            if case let .string(words)? = field(newest, "words") {
                XCTAssertLessThanOrEqual(
                    try JSONEncoder().encode(JSONValue.string(words)).count, LiveHelperDaemon.stageCommentBytes)
                XCTAssertTrue(words.hasSuffix("…"))
            } else {
                XCTFail("no words")
            }
            if case let .array(rules)? = fields["rules"] { XCTAssertEqual(rules.count, 10) } else { XCTFail("no rules") }
            // The stages most returns came from.
            XCTAssertEqual(sources.count, LiveHelperDaemon.stageReturnSourcesShown)
            XCTAssertEqual(sources["old-cycle-stage-number-2000"], .number(2000))
            XCTAssertNil(sources["old-cycle-stage-number-1"])
        }

        // A few short words all fit, and the answer says none is left out.
        let light = TrackerStageStats(stages: [stages[0]].map {
            var figures = $0
            figures.comments = Array(figures.comments.prefix(3)).map {
                TrackerStageComment(task: $0.task, at: $0.at, stamp: $0.stamp, from: $0.from, words: "мало")
            }
            figures.skips = [TrackerStageSkip(task: 1, reason: "нечего")]
            return figures
        }, taken: 3, total: 3)
        let small = LiveHelperDaemon.stageStatsPayload(light, cycle: nil, notes: [:], zone: zone)
        guard case let .array(few)? = small["stages"], case let .object(only)? = few.first,
            case let .array(words)? = only["comments"], case let .array(reasons)? = only["skips"]
        else { return XCTFail("no stage") }
        XCTAssertEqual(words.count, 3)
        XCTAssertEqual(reasons.count, 1)
        XCTAssertEqual(only["comments_more"], .number(0))
        XCTAssertEqual(only["skips_more"], .number(0))
    }

    // Codex review of task 165, round 2, findings 1 and 6: the longest names
    // a cycle may give its stages, rules and words of characters JSON
    // escapes, sources of returns named anyhow by hand-edited feeds: the
    // answer stays under the window's line, and every stage keeps its
    // newest words and reason.
    func testEscapesAndNamesKeepEveryStagesNewestUnderTheLine() throws {
        // Ten bytes as JSON for four characters.
        let escaped = String(repeating: "\"\u{1}\\/", count: 200)
        let moment = Date(timeIntervalSince1970: 1_765_000_000)
        let ids = (1...TrackerWorkflow.maximumStages).map { "stage-\($0)" }
        let cycle = TrackerCycle(
            stages: ids.enumerated().map {
                TrackerStage(
                    id: $1, name: String(repeating: "\u{1}", count: TrackerWorkflow.longestName), gate: false,
                    optional: false, text: "", line: $0 + 1)
            }, events: [:])
        let longestIDs = (1...2000).map {
            String(String(repeating: "a", count: TrackerWorkflow.longestID - 5) + "-\($0)")
        }
        let sources = Dictionary(
            uniqueKeysWithValues: longestIDs.map { ($0, 1) }
                + (1...2000).map { (String(repeating: "\u{1}", count: 1000) + "\($0)", 1000) })
        let stages = ids.map { id in
            TrackerStageFigures(
                stage: id, passed: 50, skipped: 50,
                skips: (1...50).map { TrackerStageSkip(task: $0, reason: escaped) },
                returnsFrom: sources,
                comments: (1...50).map {
                    TrackerStageComment(
                        task: $0, at: moment, stamp: "2026-12-07 10:00:00 +05:00", from: "trial", words: escaped)
                })
        }
        var marks = TrackerWorkflowNotes.Marks()
        marks.rules = (1...TrackerWorkflowNotes.maximum).map {
            .init(
                text: String(escaped.prefix(TrackerWorkflowNotes.maximumLength)),
                key: .init(task: 100 + $0, at: "2026-12-07 10:00:00 +05:00"), added: "2026-12-07 10:00:00 +05:00")
        }
        let notes = Dictionary(uniqueKeysWithValues: ids.map { ($0, marks) })

        let payload = LiveHelperDaemon.stageStatsPayload(
            TrackerStageStats(stages: stages, taken: 50, total: 50), cycle: cycle, notes: notes, zone: zone)

        let line = try JSONEncoder().encode(JSONValue.object(payload))
        XCTAssertLessThan(line.count, LiveHelperDaemon.stageAnswerBytes)
        guard case let .array(shown)? = payload["stages"] else { return XCTFail("no stages") }
        XCTAssertEqual(shown.count, ids.count)
        func field(_ value: JSONValue, _ name: String) -> JSONValue? {
            if case let .object(fields) = value { fields[name] } else { nil }
        }
        for stage in shown {
            guard case let .array(comments)? = field(stage, "comments"),
                case let .array(skips)? = field(stage, "skips"),
                case let .object(from)? = field(stage, "returns_from"),
                case let .array(rules)? = field(stage, "rules")
            else { return XCTFail("no stage: \(stage)") }
            guard let newest = comments.first, let reason = skips.first else {
                return XCTFail("a stage without its newest: \(comments.count) words, \(skips.count) reasons")
            }
            XCTAssertEqual(field(newest, "task"), .number(1))
            XCTAssertEqual(field(reason, "task"), .number(1))
            XCTAssertEqual(rules.count, TrackerWorkflowNotes.maximum)
            XCTAssertEqual(from.count, LiveHelperDaemon.stageReturnSourcesShown)
            XCTAssertTrue(from.keys.allSatisfy(TrackerWorkflow.isValidID), "\(from.keys)")
            for text in [field(newest, "words"), field(reason, "reason")] + rules.map({ field($0, "text") }) {
                guard case let .string(text)? = text else { return XCTFail("no text") }
                let bytes = try JSONEncoder().encode(JSONValue.string(text)).count
                XCTAssertLessThanOrEqual(bytes, LiveHelperDaemon.stageCommentBytes)
                XCTAssertLessThanOrEqual(text.count, LiveHelperDaemon.stageCommentLength)
            }
        }
    }

    // Codex review of task 165, round 4, finding 9; round 5, finding 8: a
    // stage's name is cut as a word is: eight characters, the last with
    // twenty thousand combining marks, take no more than a word may.
    func testAStagesNameIsCutAsAWordIs() throws {
        let name = "Buildin" + "g" + String(repeating: "\u{301}", count: 20_000)
        var text = TrackerWorkflowStandard.text(.en)
        let heading = try XCTUnwrap(text.range(of: "## Build {id: build}"))
        text.replaceSubrange(heading, with: "## \(name) {id: build}")
        let parsed = TrackerWorkflow.parse(text)
        guard case let .success(workflow) = parsed, let long = workflow.cycles[.task] else {
            return XCTFail("the workflow does not parse: \(text.utf8.count) bytes, \(parsed)")
        }
        let stats = TrackerStageStats.count(
            [task(1, nil, ["10:00 note stage build by s", "10:20 note stage trial by s"])], cycle: long, last: nil,
            type: nil)
        let payload = LiveHelperDaemon.stageStatsPayload(stats, cycle: long, notes: [:], zone: zone)
        guard case let .array(stages)? = payload["stages"],
            let build = stages.first(where: {
                if case let .object(fields) = $0 { fields["stage"] == .string("build") } else { false }
            }),
            case let .object(fields) = build, case let .string(shown)? = fields["name"]
        else { return XCTFail("no build stage: \(String(describing: payload["stages"]))") }
        XCTAssertLessThanOrEqual(
            try JSONEncoder().encode(JSONValue.string(shown)).count, LiveHelperDaemon.stageCommentBytes)
        XCTAssertTrue(shown.hasPrefix("Buildin"))
        XCTAssertTrue(shown.hasSuffix("…"))
    }

    // Codex review of task 165, round 2, finding 9: a cut text, its «…»
    // included, is no longer than the limits.
    // Codex review of task 165, round 3, finding 9: a character's bytes as
    // the answer's line has them, as `ProtocolCodec` encodes it, a plain
    // `JSONEncoder`: the plain escapes exactly, none fewer.
    func testACharactersBytesAreTheLinesBytes() throws {
        func encoded(_ character: Character) throws -> Int {
            try JSONEncoder().encode(JSONValue.string(String(character))).count - 2
        }
        for character: Character in ["\"", "\\", "/", "\n", "\t", "я", "a", "😀"] {
            XCTAssertEqual(LiveHelperDaemon.jsonBytes(character), try encoded(character), "\(character.unicodeScalars)")
        }
        for character: Character in ["\u{1}", "\u{8}", "\u{C}", "\u{1F}", "\u{7F}", "\u{2028}", "e\u{301}", "👩‍👩‍👧"] {
            XCTAssertGreaterThanOrEqual(
                LiveHelperDaemon.jsonBytes(character), try encoded(character), "\(character.unicodeScalars)")
        }
    }

    func testACutTextKeepsItsLimits() throws {
        for words in [
            String(repeating: "a", count: 501), String(repeating: "👨‍👩‍👧‍👦", count: 600),
            String(repeating: "\u{1}", count: 400), String(repeating: "a", count: 500),
        ] {
            let cut = LiveHelperDaemon.cutWords(words)
            XCTAssertLessThanOrEqual(cut.count, LiveHelperDaemon.stageCommentLength)
            XCTAssertLessThanOrEqual(
                try JSONEncoder().encode(JSONValue.string(cut)).count, LiveHelperDaemon.stageCommentBytes)
            XCTAssertEqual(cut == words, !cut.hasSuffix("…") || words.hasSuffix("…"))
        }
        XCTAssertEqual(LiveHelperDaemon.cutWords(String(repeating: "a", count: 500)).count, 500)
    }

    // Codex review of task 165, finding 8: what stages without skips leave
    // goes to the words: four stages of fifty long words, no skips, fit
    // whole.
    func testWhatAShortListLeavesGoesToTheLongOnes() {
        let long = String(repeating: "😀", count: 500)
        let moment = Date(timeIntervalSince1970: 1_765_000_000)
        let stages = (1...4).map { stage in
            TrackerStageFigures(
                stage: "stage-\(stage)", passed: 50,
                comments: (1...50).map {
                    TrackerStageComment(
                        task: $0, at: moment, stamp: "2026-12-07 10:00:00 +05:00", from: "trial", words: long)
                })
        }
        let payload = LiveHelperDaemon.stageStatsPayload(
            TrackerStageStats(stages: stages, taken: 50, total: 50), cycle: nil, notes: [:], zone: zone)
        guard case let .array(shown)? = payload["stages"] else { return XCTFail("no stages") }
        for stage in shown {
            guard case let .object(fields) = stage, case let .array(comments)? = fields["comments"] else {
                return XCTFail("no stage")
            }
            XCTAssertEqual(comments.count, 50)
            XCTAssertEqual(fields["comments_more"], .number(0))
        }
    }

    // Codex review of task 165, finding 5: one list shorter than its share
    // gives the rest to the others, and a list keeps its newest first.
    func testTheFillSharesWhatIsLeft() {
        let item = JSONValue.string(String(repeating: "a", count: 98))  // 100 bytes, 101 with its comma
        let kept = LiveHelperDaemon.fill(
            [Array(repeating: item, count: 1), Array(repeating: item, count: 10), []], budget: 1010)
        XCTAssertEqual(kept.map(\.count), [1, 9, 0])
        // A list whose first item fits takes it, though its turn's share
        // would not hold it (round 2, finding 8).
        let nine = JSONValue.string(String(repeating: "a", count: 6))  // 8 bytes, 9 with its comma
        let fourteen = JSONValue.string(String(repeating: "a", count: 11))
        XCTAssertEqual(LiveHelperDaemon.fill([[nine], [fourteen]], budget: 9).map(\.count), [1, 0])
        XCTAssertEqual(LiveHelperDaemon.fill([[nine], [fourteen]], budget: Int.min).map(\.count), [0, 0])
        XCTAssertEqual(LiveHelperDaemon.fill([[nine, nine], [fourteen]], budget: Int.max).map(\.count), [2, 1])
    }
}
