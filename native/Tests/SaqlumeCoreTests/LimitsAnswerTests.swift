import Foundation
import XCTest
@testable import SaqlumeCore

/// What the programs' answers about the limits are read as (task 385). The
/// shapes are those of claude 2.1.355 and codex-cli 0.179.0, the numbers are
/// made up.
final class LimitsAnswerTests: XCTestCase {
    private static func claude(_ response: String) -> LimitsAnswer? {
        ClaudeLimitsQuestion.answer(in: Data((
            #"{"type":"control_response","response":{"subtype":"success","request_id":"saqlume-limits","response":"#
                + response + "}}").utf8))
    }

    private static func codex(_ rest: String) -> LimitsAnswer? {
        CodexLimitsQuestion.answer(in: Data(("{\"id\":2," + rest + "}").utf8))
    }

    private static func date(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }

    func testClaudesAnswerGivesTheWindowsTheModelsAndTheCredits() {
        let answer = Self.claude("""
        {"rate_limits_available":true,"rate_limits":{
          "five_hour":{"utilization":1,"resets_at":"2033-05-18T03:33:19.600000+00:00"},
          "seven_day":{"utilization":61.5,"resets_at":"2033-05-20T03:33:20+00:00"},
          "limits":[
            {"kind":"session","percent":1,"resets_at":null,"scope":null},
            {"kind":"weekly_scoped","percent":82,"resets_at":"2033-05-20T03:33:20Z",
             "scope":{"model":{"id":null,"display_name":"Fable"}}},
            {"kind":"weekly_scoped","percent":3,"resets_at":null,"scope":{"surface":"x"}}],
          "spend":{"used":{"amount_minor":0,"currency":"USD","exponent":2},
                   "balance":{"amount_minor":1250,"currency":"USD","exponent":2}}}}
        """)
        let week = Self.date(2_000_172_800)
        XCTAssertEqual(answer, .limits(LimitsNumbers(
            windows: [
                .fiveHour: RateLimitWindow(usedPercentage: 1, resetsAt: Self.date(2_000_000_000)),
                .sevenDay: RateLimitWindow(usedPercentage: 61.5, resetsAt: week),
            ],
            models: [PolledLimits.ModelLimit(name: "Fable", usedPercentage: 82, resetsAt: week)],
            credits: PolledLimits.CreditBalance(amount: 12.5, currency: "USD"))))
    }

    func testAWindowNotBegunHasNoReset() {
        XCTAssertEqual(
            Self.claude(#"{"rate_limits_available":true,"rate_limits":{"five_hour":{"utilization":0,"resets_at":null}}}"#),
            .limits(LimitsNumbers(windows: [.fiveHour: RateLimitWindow(usedPercentage: 0, resetsAt: nil)])))
    }

    func testABalanceOfAnotherShapeIsLeftOut() {
        for balance in ["12", "null", #"{"amount":12}"#, #"{"amount_minor":1,"currency":"USD","exponent":99}"#] {
            guard case let .limits(numbers)? = Self.claude(
                #"{"rate_limits_available":true,"rate_limits":{"seven_day":{"utilization":5,"resets_at":null},"spend":{"balance":"#
                    + balance + "}}}") else { return XCTFail(balance) }
            XCTAssertNil(numbers.credits, balance)
        }
    }

    func testClaudeWithoutALoginHasNoneAndWithoutNumbersFailed() {
        XCTAssertEqual(Self.claude(#"{"rate_limits_available":false,"rate_limits":null}"#), LimitsAnswer.none)
        XCTAssertEqual(Self.claude(#"{"rate_limits_available":true,"rate_limits":null}"#), .failed)
        XCTAssertEqual(
            Self.claude(#"{"rate_limits_available":true,"rate_limits":{"five_hour":null,"seven_day":null}}"#), .failed)
        XCTAssertEqual(Self.claude("{}"), .failed)
        XCTAssertEqual(ClaudeLimitsQuestion.answer(in: Data(
            #"{"type":"control_response","response":{"subtype":"error","request_id":"saqlume-limits","error":"x"}}"#.utf8)),
            .failed)
    }

    func testLinesOfOtherThingsAreNoAnswer() {
        for line in [
            "", "not json", #"{"type":"system","subtype":"init"}"#,
            #"{"type":"control_response","response":{"subtype":"success","request_id":"saqlume-hello","response":{}}}"#,
        ] { XCTAssertNil(ClaudeLimitsQuestion.answer(in: Data(line.utf8)), line) }
        for line in ["", "[]", #"{"id":1,"result":{}}"#, #"{"method":"account/updated","params":{}}"#] {
            XCTAssertNil(CodexLimitsQuestion.answer(in: Data(line.utf8)), line)
        }
    }

    func testCodexsAnswerGivesTheWindowsAndBothKindsOfCredits() {
        let bucket = #"""
        {"limitId":"codex","primary":{"usedPercent":1,"windowDurationMins":300,"resetsAt":2000000000},
         "secondary":{"usedPercent":34,"windowDurationMins":10080,"resetsAt":null},
         "credits":{"hasCredits":true,"unlimited":false,"balance":"7.5"}}
        """#
        let expected = LimitsAnswer.limits(LimitsNumbers(
            windows: [
                .fiveHour: RateLimitWindow(usedPercentage: 1, resetsAt: Self.date(2_000_000_000)),
                .sevenDay: RateLimitWindow(usedPercentage: 34, resetsAt: nil),
            ],
            credits: PolledLimits.CreditBalance(amount: 7.5), resetCredits: 1))
        XCTAssertEqual(
            Self.codex(#""result":{"rateLimits":{"limitId":"other"},"rateLimitsByLimitId":{"codex":"# + bucket
                + #"},"rateLimitResetCredits":{"availableCount":1,"credits":null}}"#), expected)
        XCTAssertEqual(
            Self.codex(#""result":{"rateLimits":"# + bucket + #","rateLimitResetCredits":{"availableCount":1}}"#), expected)
    }

    func testCodexsCreditsUnlimitedOrNone() {
        func credits(_ value: String) -> PolledLimits.CreditBalance? {
            guard case let .limits(numbers)? = Self.codex(
                #""result":{"rateLimits":{"primary":{"usedPercent":1,"windowDurationMins":10080,"resetsAt":null},"credits":"#
                    + value + "}}") else {
                XCTFail(value)
                return nil
            }
            return numbers.credits
        }
        XCTAssertEqual(
            credits(#"{"hasCredits":true,"unlimited":true,"balance":null}"#), PolledLimits.CreditBalance(unlimited: true))
        XCTAssertNil(credits(#"{"hasCredits":false,"unlimited":false,"balance":"0"}"#))
        XCTAssertNil(credits("null"))
    }

    func testCodexWithoutALoginHasNoneAndOtherErrorsFailed() {
        XCTAssertEqual(Self.codex(#""error":{"code":-32600,"message":"x"}"#), LimitsAnswer.none)
        XCTAssertEqual(Self.codex(#""error":{"code":-32603,"message":"x"}"#), .failed)
        XCTAssertEqual(Self.codex(#""result":{"rateLimits":{"limitId":"other"}}"#), .failed)
        XCTAssertEqual(Self.codex(#""result":{"rateLimits":{"primary":null,"secondary":null}}"#), .failed)
    }
}
