import XCTest

@testable import SaqlumeCore

/// What a review the app runs does next (task 390).
final class ReviewBookTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let codex = ReviewAgent(vendor: .codex)
    private let mini = ReviewAgent(vendor: .codex, model: "mini")
    private let claude = ReviewAgent(vendor: .claude, model: "opus", effort: "high")

    private func next(
        _ agents: [ReviewAgent], out: [ReviewOut] = [], full: [AgentVendor: Date] = [:]
    ) -> ReviewStep {
        ReviewBook.next(agents, out: out, now: now) { full[$0] }
    }

    func testTheFirstStartsAndTheNextStandsIn() {
        XCTAssertEqual(next([codex, claude]), .run(codex, out: []))
        let fell = ReviewOut(agent: codex, why: .crashed)
        XCTAssertEqual(next([codex, claude], out: [fell]), .run(claude, out: [fell]))
        // Another model of the vendor that only fell may still do.
        XCTAssertEqual(next([codex, mini, claude], out: [fell]), .run(mini, out: [fell]))
    }

    func testAWordOfTheWholeAccountTakesEveryModelOfTheVendorOut() {
        for why in [ReviewOut.Why.limit, .login, .notInstalled] {
            let out = ReviewOut(agent: codex, why: why)
            XCTAssertEqual(next([codex, mini, claude], out: [out]), .run(claude, out: [out]), "\(why)")
        }
    }

    func testAnAgentWhoseLimitIsSpentIsNotStarted() {
        let back = now.addingTimeInterval(7200)
        let out = ReviewOut(agent: codex, why: .limit, until: back)
        XCTAssertEqual(next([codex, claude], full: [.codex: back]), .run(claude, out: [out]))
        // A reset that has passed is no limit.
        XCTAssertEqual(next([codex], full: [.codex: now]), .run(codex, out: []))
    }

    func testWithNobodyLeftItWaitsForTheNearestReset() {
        let soon = now.addingTimeInterval(600)
        let late = now.addingTimeInterval(86_400)
        let outs = [
            ReviewOut(agent: codex, why: .limit, until: late), ReviewOut(agent: claude, why: .limit, until: soon),
        ]
        XCTAssertEqual(next([codex, claude], out: outs), .wait(until: soon, out: outs))
        // A limit with no reset known is looked at in an hour.
        let blind = [ReviewOut(agent: codex, why: .limit), ReviewOut(agent: claude, why: .login)]
        XCTAssertEqual(next([codex, claude], out: blind), .wait(until: now.addingTimeInterval(3600), out: blind))
        // No limit among them: only the owner starts it again.
        let dead = [ReviewOut(agent: codex, why: .login), ReviewOut(agent: claude, why: .badReport, said: "no list")]
        XCTAssertEqual(next([codex, claude], out: dead), .wait(until: nil, out: dead))
        XCTAssertEqual(next([]), .wait(until: nil, out: []))
    }

    func testAProgramsEndNamesWhyItFell() {
        func why(_ code: Int32?, _ said: String = "", timedOut: Bool = false) -> ReviewOut.Why {
            ReviewBook.why(code: code, said: said, timedOut: timedOut)
        }
        XCTAssertEqual(why(127), .notInstalled)
        XCTAssertEqual(why(143, timedOut: true), .silent)
        for said in [
            "You've hit your usage limit. Upgrade to Pro or try again at 3:45 PM.",
            "You've hit your session limit · resets 3pm", "You're out of extra usage · resets 5pm",
            "exceeded retry limit, last status: 429 Too Many Requests", "Claude AI usage limit reached|1765900000",
            "rate_limit_error",
        ] {
            XCTAssertEqual(why(1, said), .limit, said)
        }
        for said in [
            "Not logged in · Please run /login", "unexpected status 401 Unauthorized",
            "Invalid API key · Fix external API key", "OAuth token has expired. Please run /login",
            "Your access token could not be refreshed. Please log out and sign in again.",
        ] {
            XCTAssertEqual(why(1, said), .login, said)
        }
        XCTAssertEqual(why(1, "stream disconnected before completion"), .crashed)
        XCTAssertEqual(why(nil), .crashed)
        // A number of a line is no status.
        XCTAssertEqual(why(1, "error at line 4290 of 401k"), .crashed)
    }

    /// The Mac slept or went down under it: the same agent once more, and
    /// only once.
    func testAnAgentTheMacCutOffGoesOnceMore() {
        for why in [ReviewOut.Why.crashed, .silent] {
            XCTAssertTrue(ReviewBook.goesAgain(why, cut: true, again: false), "\(why)")
            XCTAssertFalse(ReviewBook.goesAgain(why, cut: true, again: true), "\(why)")
            XCTAssertFalse(ReviewBook.goesAgain(why, cut: false, again: false), "\(why)")
        }
        for why in [ReviewOut.Why.limit, .login, .notInstalled, .badReport] {
            XCTAssertFalse(ReviewBook.goesAgain(why, cut: true, again: false), "\(why)")
        }
    }

    func testTheAccountsWindowsSayWhenItIsBack() {
        func window(_ used: Double, _ hours: Double) -> RateLimitWindow {
            RateLimitWindow(usedPercentage: used, resetsAt: now.addingTimeInterval(hours * 3600))
        }
        func back(_ windows: [RateLimitWindowKind: RateLimitWindow]) -> Date? {
            ReviewBook.backAt(LoginRateLimits(accountSlot: nil, windows: windows, receivedAt: now), now: now)
        }
        XCTAssertNil(ReviewBook.backAt(nil, now: now))
        XCTAssertNil(back([.fiveHour: window(99, 1), .sevenDay: window(60, 50)]))
        XCTAssertEqual(back([.fiveHour: window(100, 1), .sevenDay: window(60, 50)]), now.addingTimeInterval(3600))
        XCTAssertEqual(back([.fiveHour: window(100, 1), .sevenDay: window(100, 50)]), now.addingTimeInterval(50 * 3600))
        XCTAssertNil(back([.fiveHour: window(100, -1)]))
    }
}
