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
            TrackerStageLimits.oneMore(count, over: .rounds, limit: review),
            TrackerStageCount(rounds: 3, worked: 5000, extraRounds: 1, extraSeconds: 1800))
        // A stop for time alone adds only time.
        XCTAssertEqual(
            TrackerStageLimits.oneMore(count, over: .time, limit: review),
            TrackerStageCount(rounds: 3, worked: 5000, extraRounds: 0, extraSeconds: 1800))
        // A stage without a time limit gets no time.
        XCTAssertEqual(
            TrackerStageLimits.oneMore(
                nil, over: .rounds, limit: TrackerStageLimit(rounds: 3, seconds: nil)),
            TrackerStageCount(extraRounds: 1))
    }

    func testAnewKeepsTheRoundTheSessionIsIn() {
        XCTAssertEqual(TrackerStageLimits.anew(over: .rounds), TrackerStageCount(rounds: 0))
        XCTAssertEqual(TrackerStageLimits.anew(over: .time), TrackerStageCount(rounds: 1))
        XCTAssertEqual(TrackerStageLimits.anew(over: .stuck), TrackerStageCount(rounds: 1))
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
