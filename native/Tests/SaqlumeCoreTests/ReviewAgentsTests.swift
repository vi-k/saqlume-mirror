import XCTest

@testable import SaqlumeCore

/// Who reviews and who judges (task 390): the `{agents}` section of a stage.
final class ReviewAgentsTests: XCTestCase {
    private func read(_ text: String) -> (agents: ReviewAgents, warnings: [String]) {
        var warnings: [String] = []
        let agents = ReviewAgents.parse(text) { warnings.append($0) }
        return (agents, warnings)
    }

    func testTheLinesReadInTheirOrder() {
        let (agents, warnings) = read(
            """
            reviewer: codex gpt-6.3-astra high, claude opus high
            judge: claude opus high, codex - high

            writes: ~/fvm, /opt/cache dir
            """)
        XCTAssertEqual(warnings, [])
        XCTAssertEqual(
            agents.reviewer,
            [
                ReviewAgent(vendor: .codex, model: "gpt-6.3-astra", effort: "high"),
                ReviewAgent(vendor: .claude, model: "opus", effort: "high"),
            ])
        XCTAssertEqual(
            agents.judge,
            [
                ReviewAgent(vendor: .claude, model: "opus", effort: "high"),
                ReviewAgent(vendor: .codex, model: nil, effort: "high"),
            ])
        XCTAssertEqual(agents.writes, ["~/fvm", "/opt/cache dir"])
    }

    func testALineOfNoAgentIsLeftOutWithAWarning() {
        let (agents, warnings) = read(
            """
            reviewer: gemini pro, codex
            judge: claude opus; high
            critic: claude
            just words
            writes: fvm, ~, /, ~/ok
            """)
        XCTAssertEqual(agents.reviewer, [ReviewAgent(vendor: .codex)])
        // A line with nothing that reads names nobody: the layer below stays.
        XCTAssertNil(agents.judge)
        XCTAssertEqual(agents.writes, ["~/ok"])
        XCTAssertEqual(warnings.count, 7, "\(warnings)")
    }

    func testWhatItWritesReadsBack() {
        let agents = ReviewAgents(
            reviewer: [ReviewAgent(vendor: .codex, effort: "low"), ReviewAgent(vendor: .claude, model: "opus")],
            judge: [ReviewAgent(vendor: .claude)], writes: ["~/a b"])
        let (again, warnings) = read(agents.text)
        XCTAssertEqual(again, agents)
        XCTAssertEqual(warnings, [])
    }

    func testAKeyOfTheLayerAboveStandsInForTheOneBelow() {
        let below = read("reviewer: codex\njudge: claude").agents
        let above = read("judge: codex").agents
        let both = below.under(above)
        XCTAssertEqual(both.reviewer, [ReviewAgent(vendor: .codex)])
        XCTAssertEqual(both.judge, [ReviewAgent(vendor: .codex)])
    }

    /// A reviewer is of another vendor than the session that did the work
    /// first, then of its own; the judge goes by the list.
    func testTheReviewersOrderGoesByTheAuthor() {
        let agents = read("reviewer: codex a, claude b, codex c\njudge: claude, codex").agents
        XCTAssertEqual(agents.reviewers(author: .claude).map(\.model), ["a", "c", "b"])
        XCTAssertEqual(agents.reviewers(author: .codex).map(\.model), ["b", "a", "c"])
        XCTAssertEqual(agents.reviewers(author: nil).map(\.model), ["a", "b", "c"])
        XCTAssertEqual(agents.judges.map(\.vendor), [.claude, .codex])
    }

    func testWithNoLinesTheStandardGoes() {
        XCTAssertEqual(ReviewAgents().reviewers(author: .claude), ReviewAgents.standard.reviewer)
        XCTAssertEqual(ReviewAgents().judges, ReviewAgents.standard.judge)
    }
}
