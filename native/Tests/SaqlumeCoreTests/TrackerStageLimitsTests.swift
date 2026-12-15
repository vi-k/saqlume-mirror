import Foundation
import XCTest
@testable import SaqlumeCore

/// Task 72: a stage's limits and the counts a task keeps of them.
final class TrackerStageLimitsTests: XCTestCase {
    private let review = TrackerStageLimit(rounds: 3, seconds: 7200)

    private func document(_ header: String) -> TrackerDocument {
        TrackerFormat.parse("---\n\(header)\n---\nbody\n")
    }

    func testARoundBeginsWithinTheLimitAndTheOwnersExtra() {
        XCTAssertTrue(TrackerStageLimits.mayBegin(round: 3, count: nil, limit: review))
        XCTAssertFalse(TrackerStageLimits.mayBegin(round: 4, count: nil, limit: review))
        let more = TrackerStageCount(rounds: 3, extraRounds: 1)
        XCTAssertTrue(TrackerStageLimits.mayBegin(round: 4, count: more, limit: review))
        XCTAssertFalse(TrackerStageLimits.mayBegin(round: 5, count: more, limit: review))
        // No rounds limit: any round.
        XCTAssertTrue(
            TrackerStageLimits.mayBegin(
                round: 50, count: nil, limit: TrackerStageLimit(rounds: nil, seconds: 60)))
    }

    func testTheTimeIsOutAtTheLimitAndTheOwnersExtra() {
        XCTAssertFalse(TrackerStageLimits.timeIsOut(worked: 7199, count: nil, limit: review))
        XCTAssertTrue(TrackerStageLimits.timeIsOut(worked: 7200, count: nil, limit: review))
        let more = TrackerStageCount(extraSeconds: 1800)
        XCTAssertFalse(TrackerStageLimits.timeIsOut(worked: 8999, count: more, limit: review))
        XCTAssertTrue(TrackerStageLimits.timeIsOut(worked: 9000, count: more, limit: review))
        XCTAssertFalse(
            TrackerStageLimits.timeIsOut(
                worked: 1_000_000, count: nil, limit: TrackerStageLimit(rounds: 3, seconds: nil)))
    }

    // A stage the task stands on with no count yet went there before the
    // limits: it is in its first round.
    func testAStageWithNoCountIsInItsFirstRoundWhenTheTaskIsOnIt() {
        XCTAssertEqual(TrackerStageLimits.rounds(nil, onIt: true), 1)
        XCTAssertEqual(TrackerStageLimits.rounds(nil, onIt: false), 0)
        XCTAssertEqual(TrackerStageLimits.rounds(TrackerStageCount(rounds: 2), onIt: true), 2)
    }

    func testTheOwnersReturnResetsFromItsStageOn() {
        let counts: [String: TrackerStageCount] = [
            "build": TrackerStageCount(rounds: 2), "review": TrackerStageCount(rounds: 3),
            "verify": TrackerStageCount(rounds: 1), "gone": TrackerStageCount(rounds: 1),
        ]
        let order = ["plan", "build", "review", "verify"]
        XCTAssertEqual(
            Set(TrackerStageLimits.reset(counts, from: "review", order: order).keys), ["build"])
        XCTAssertEqual(TrackerStageLimits.reset(counts, from: "plan", order: order), [:])
        // A target the cycle does not know resets nothing.
        XCTAssertEqual(TrackerStageLimits.reset(counts, from: "nope", order: order), counts)
    }

    func testOneMoreAddsARoundAndHalfAnHour() {
        let count = TrackerStageCount(rounds: 3, worked: 5000)
        XCTAssertEqual(
            TrackerStageLimits.oneMore(count, over: .rounds, limit: review, worked: 5000),
            TrackerStageCount(rounds: 3, worked: 5000, extraRounds: 1, extraSeconds: 1800))
        // A stop for time alone adds only time.
        XCTAssertEqual(
            TrackerStageLimits.oneMore(count, over: .time, limit: review, worked: 5000),
            TrackerStageCount(rounds: 3, worked: 5000, extraRounds: 0, extraSeconds: 1800))
        // A stage without a time limit gets no time.
        XCTAssertEqual(
            TrackerStageLimits.oneMore(
                nil, over: .rounds, limit: TrackerStageLimit(rounds: 3, seconds: nil), worked: 9000),
            TrackerStageCount(extraRounds: 1))
    }

    // Task 364: the time past the stage's counts from what is worked, so
    // the half hour is whole however long the session worked on past the
    // stop; time left of the stage stays under it.
    func testTheHalfHourIsFromTheTimeWorkedPastTheLimit() {
        let count = TrackerStageCount(rounds: 3, worked: 19000, extraSeconds: 1800)
        for over in [TrackerOverReason.time, .rounds] {
            let more = TrackerStageLimits.oneMore(count, over: over, limit: review, worked: 19080)
            XCTAssertEqual(more.extraSeconds, 19080 - 7200 + 1800, "\(over)")
            XCTAssertEqual(more.worked, 19000, "\(over)")
            XCTAssertFalse(TrackerStageLimits.timeIsOut(worked: 19080 + 1799, count: more, limit: review), "\(over)")
            XCTAssertTrue(TrackerStageLimits.timeIsOut(worked: 19080 + 1800, count: more, limit: review), "\(over)")
        }
        // At the limit to the second, as before it.
        XCTAssertEqual(
            TrackerStageLimits.oneMore(count, over: .time, limit: review, worked: 9000).extraSeconds, 3600)
        // The session's call changes nothing, however long it worked.
        XCTAssertEqual(TrackerStageLimits.goOn(count, over: .stuck, limit: review, worked: 19080), count)
    }

    func testAnewKeepsTheRoundTheSessionIsIn() {
        XCTAssertEqual(TrackerStageLimits.anew(over: .rounds), TrackerStageCount(rounds: 0))
        XCTAssertEqual(TrackerStageLimits.anew(over: .time), TrackerStageCount(rounds: 1))
        XCTAssertEqual(TrackerStageLimits.anew(over: .stuck), TrackerStageCount(rounds: 1))
    }

    // Task 269: on a stage with findings "Anew" keeps the round whose
    // result is not handed, and none when every round begun was handed,
    // whatever stopped the stage; a stage without findings goes as before.
    func testAnewOnAStageWithFindingsKeepsOnlyAnOpenRound() {
        let open = TrackerStageCount(rounds: 2, reviewed: 1)
        let closed = TrackerStageCount(rounds: 2, reviewed: 2)
        for over in [TrackerOverReason.rounds, .time, .stuck] {
            XCTAssertEqual(
                TrackerStageLimits.anew(over: over, findings: true, count: open),
                TrackerStageCount(rounds: 1, reviewed: 0), "\(over)")
            XCTAssertEqual(
                TrackerStageLimits.anew(over: over, findings: true, count: closed),
                TrackerStageCount(rounds: 0, reviewed: 0), "\(over)")
        }
        // A task from before findings owes nothing: no round of it is open.
        XCTAssertEqual(
            TrackerStageLimits.anew(over: .time, findings: true, count: TrackerStageCount(rounds: 2)),
            TrackerStageCount(rounds: 0, reviewed: 0))
        XCTAssertEqual(
            TrackerStageLimits.anew(over: .time, findings: false, count: open),
            TrackerStageCount(rounds: 1))
    }

    func testARoundIsOpenWhileFewerResultsAreHandedThanRoundsBegun() {
        XCTAssertTrue(TrackerStageCount(rounds: 1, reviewed: 0).isOpen)
        XCTAssertFalse(TrackerStageCount(rounds: 1, reviewed: 1).isOpen)
        XCTAssertFalse(TrackerStageCount(rounds: 0, reviewed: 0).isOpen)
        XCTAssertFalse(TrackerStageCount(rounds: 3).isOpen)
        XCTAssertFalse(TrackerStageCount.zero.isOpen)
    }

    func testTheResultsHandedReadAndWriteTheirKey() {
        var doc = document("status: working\nstage: review")
        doc.setStageCounts(
            ["review": TrackerStageCount(rounds: 2, reviewed: 1), "build": TrackerStageCount(rounds: 1)],
            order: ["build", "review"])
        XCTAssertEqual(
            doc.header.map { "\($0.key)=\($0.value)" },
            ["status=working", "stage=review", "rounds=build 1, review 2", "reviewed=review 1"])
        XCTAssertEqual(doc.stageCounts["review"], TrackerStageCount(rounds: 2, reviewed: 1))
        XCTAssertNil(doc.stageCounts["build"]?.reviewed)
        // None handed is written: it is not a task from before findings.
        doc.setStageCounts(["review": TrackerStageCount(rounds: 1, reviewed: 0)], order: ["review"])
        XCTAssertEqual(doc.stageCounts["review"], TrackerStageCount(rounds: 1, reviewed: 0))
        XCTAssertEqual(document("reviewed: review x, verify 1").stageCounts, ["verify": TrackerStageCount(reviewed: 1)])
    }

    func testTheCountsReadAndWriteTheirKeysInPlace() {
        var doc = document("status: working\nstage: review\nowner: me")
        XCTAssertEqual(doc.stageCounts, [:])
        doc.setStageCounts(
            [
                "review": TrackerStageCount(rounds: 2, worked: 4210, extraRounds: 1, extraSeconds: 1800),
                "build": TrackerStageCount(rounds: 1),
                "other": TrackerStageCount(worked: 5),
            ],
            order: ["build", "review"])
        XCTAssertEqual(
            doc.header.map { "\($0.key)=\($0.value)" },
            [
                "status=working", "stage=review", "owner=me", "rounds=build 1, review 2",
                "worked=review 4210, other 5", "extra=review 1 1800",
            ])
        XCTAssertEqual(doc.stageCounts["review"], TrackerStageCount(rounds: 2, worked: 4210, extraRounds: 1, extraSeconds: 1800))
        XCTAssertEqual(doc.stageCounts["other"], TrackerStageCount(worked: 5))
        doc.setStageCounts([:], order: [])
        XCTAssertEqual(doc.header.map(\.key), ["status", "stage", "owner"])
    }

    func testAPairThatDoesNotReadIsPassedOver() {
        let doc = document(
            "rounds: review 2, Bad 3, build x, verify 1 2, plan -1\nworked: review\nextra: review 1")
        XCTAssertEqual(doc.stageCounts, ["review": TrackerStageCount(rounds: 2)])
    }

    func testOverReadsAndGoes() {
        var doc = document("status: review")
        XCTAssertNil(doc.over)
        doc.setOver(TrackerStageOver(stage: "review", reason: .time))
        XCTAssertEqual(doc.over, TrackerStageOver(stage: "review", reason: .time))
        XCTAssertEqual(doc.header.last.map { "\($0.key)=\($0.value)" }, "over=review time")
        doc.setOver(nil)
        XCTAssertEqual(doc.header.map(\.key), ["status"])
        XCTAssertNil(document("over: review late").over)
        XCTAssertNil(document("over: review").over)
    }
}
