import Foundation
import XCTest
@testable import SaqlumeCore

/// Which errors a session goes on after by itself (task 642). The texts are
/// Claude Code's own, as its conversations on the owner's machine keep them.
final class ResumeCauseTests: XCTestCase {
    func testClaudesErrors() {
        let cases: [(String, String?, ResumeCause?)] = [
            ("rate_limit", "You've hit your 5-hour limit · resets 8:20pm (Asia/Almaty)", .limit),
            ("rate_limit", "You've hit your weekly limit · resets Dec 12 at 3pm · out of usage credits", .limit),
            ("rate_limit", "You've hit your limit", .limit),
            ("rate_limit", "You're out of extra usage · resets 5pm (Asia/Almaty)", .limit),
            ("rate_limit", "API Error: Request rejected (429)", .overload),
            ("rate_limit", nil, .overload),
            ("overloaded", "API Error: Overloaded", .overload),
            ("server_error", "API Error: Your computer went to sleep mid-response.", .connection),
            ("server_error", nil, .connection),
            ("authentication_failed", "Login reached its time limit · Please run /login", .youngLogin),
            (
                "authentication_failed",
                "Failed to authenticate: this login reached its time limit and cannot be renewed.", .login
            ),
            ("authentication_failed", "Please run /login · API Error: 403", .login),
            ("account_on_hold", nil, .login),
            ("billing_error", nil, nil),
            ("model_not_found", nil, nil),
            ("invalid_request", "This session belongs to another account, so nothing was sent.", nil),
            ("max_output_tokens", nil, nil),
            ("interrupt.claude", nil, nil),
            ("a_kind_of_tomorrow", nil, nil),
        ]
        for (kind, text, cause) in cases {
            XCTAssertEqual(ResumeCause.ofClaude(kind: kind, text: text), cause, "\(kind) \(text ?? "")")
        }
    }

    func testCodexsErrors() {
        let cases: [(CodexErrorInfo, ResumeCause?)] = [
            (.init(kind: "usage_limit_exceeded"), .limit),
            (.init(kind: "server_overloaded"), .overload),
            (.init(kind: "unauthorized"), .login),
            (.init(kind: "internal_server_error"), .connection),
            (.init(kind: "response_stream_disconnected"), .connection),
            (.init(kind: "http_connection_failed", status: 502), .connection),
            (.init(kind: "http_connection_failed", status: 408), .connection),
            (.init(kind: "http_connection_failed", status: 401), .login),
            (.init(kind: "response_too_many_failed_attempts", status: 429), .overload),
            (.init(kind: "http_connection_failed", status: 404), nil),
            (.init(kind: "cyber_policy"), nil),
            (.init(kind: "api_key_spend_limit_exceeded"), nil),
            (.init(kind: "context_window_exceeded"), nil),
            (.init(kind: "a_kind_of_tomorrow"), nil),
        ]
        for (info, cause) in cases {
            XCTAssertEqual(ResumeCause.ofCodex(info), cause, "\(info)")
        }
    }

    func testCodexsInfoIsAWordOrAnObjectOfOneKey() {
        XCTAssertEqual(CodexErrorInfo(json: "cyber_policy"), CodexErrorInfo(kind: "cyber_policy"))
        XCTAssertEqual(
            CodexErrorInfo(json: ["http_connection_failed": ["http_status_code": 502]]),
            CodexErrorInfo(kind: "http_connection_failed", status: 502)
        )
        XCTAssertEqual(
            CodexErrorInfo(json: ["response_stream_disconnected": ["http_status_code": NSNull()]]),
            CodexErrorInfo(kind: "response_stream_disconnected")
        )
        XCTAssertNil(CodexErrorInfo(json: nil))
        XCTAssertNil(CodexErrorInfo(json: 7))
    }
}
