import Foundation

/// An error that ended a session's turn and whose end saqlume can see, so
/// that the session goes on by itself after it (task 642). Any other error
/// has no cause here and waits for the owner.
enum ResumeCause: String, Codable, CaseIterable, Sendable {
    /// The account's limit is used up.
    case limit
    /// The server has more to do than it can.
    case overload
    /// The answer was cut: no network, no name server, the Mac's sleep.
    case connection
    /// Claude Code just started and took its login for one that ran out
    /// (`youngFor`): the same login works once the process is older.
    case youngLogin = "young_login"
    /// The login has ended: only another one helps.
    case login

    /// The oldest process whose «reached its time limit» is taken for its
    /// youth. Measured 2026-12-31: none of the errors that went away by
    /// themselves came from a process older than half a minute.
    static let youngFor: TimeInterval = 40

    /// The cause of a Claude Code turn's end (`StopFailure`): [kind] is its
    /// `error`, [text] the message it ended on.
    static func ofClaude(kind: String, text: String?) -> ResumeCause? {
        let text = (text ?? "").lowercased()
        switch kind {
        case "rate_limit": return saysLimit(text) ? .limit : .overload
        case "overloaded": return .overload
        case "server_error": return .connection
        case "authentication_failed":
            return text.contains("reached its time limit") && !text.contains("cannot be renewed")
                ? .youngLogin : .login
        case "oauth_org_not_allowed", "verification_required", "cloud_credential_error", "account_on_hold":
            return .login
        default: return nil
        }
    }

    /// «You've hit your weekly limit», of any limit, or «You're out of extra
    /// usage»: a `rate_limit` without such words is the server's, unless its
    /// record says when the limit resets (`ClaudeLimitReset`).
    private static func saysLimit(_ text: String) -> Bool {
        text.range(of: #"hit your\b.{0,60}\blimit|out of (extra )?usage"#, options: .regularExpression) != nil
    }

    /// The cause of a codex turn's end, from its `codex_error_info`. The
    /// names are those of codex 0.180.
    static func ofCodex(_ info: CodexErrorInfo) -> ResumeCause? {
        switch info.kind {
        case "usage_limit_exceeded": return .limit
        case "server_overloaded", "rate_limit_exceeded", "flex_unavailable": return .overload
        case "unauthorized": return .login
        case "internal_server_error": return .connection
        case "http_connection_failed", "response_stream_connection_failed", "response_stream_disconnected",
            "response_too_many_failed_attempts":
            switch info.status {
            case 401: return .login
            case 429, 503: return .overload
            case let status? where (400 ..< 500).contains(status) && status != 408: return nil
            default: return .connection
            }
        default: return nil
        }
    }
}

/// What codex says of the error a turn ended on, beside its words: the
/// error's name and, of a request that failed, the server's status.
struct CodexErrorInfo: Equatable, Sendable {
    let kind: String
    var status: Int? = nil

    init(kind: String, status: Int? = nil) {
        self.kind = kind
        self.status = status
    }

    /// `"server_overloaded"`, or
    /// `{"response_stream_disconnected":{"http_status_code":502}}`.
    init?(json: Any?) {
        if let kind = json as? String {
            self.init(kind: kind)
        } else if let object = json as? [String: Any], object.count == 1, let (kind, fields) = object.first {
            self.init(kind: kind, status: (fields as? [String: Any])?["http_status_code"] as? Int)
        } else {
            return nil
        }
    }
}
