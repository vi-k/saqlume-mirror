import Foundation

/// What a line a polled program wrote says of its login's limits (task 385).
enum LimitsAnswer: Equatable, Sendable {
    /// The login's numbers; `at` of the poll is the asker's to say.
    case limits(LimitsNumbers)
    /// The login has none to say: nobody is signed in, or a key is.
    case none
    /// The program answered without the numbers: no network, a server that
    /// asks to wait, a version that knows no such question.
    case failed
}

struct LimitsNumbers: Equatable, Sendable {
    var windows: [RateLimitWindowKind: RateLimitWindow]
    var models: [PolledLimits.ModelLimit] = []
    var credits: PolledLimits.CreditBalance?
    var resetCredits: Int?

    func polled(at moment: Date) -> PolledLimits {
        PolledLimits(at: moment, models: models, credits: credits, resetCredits: resetCredits)
    }
}

/// The question to `claude -p --input-format stream-json` and its answer:
/// `get_usage`, what its own `/usage` shows, asked over the control channel
/// its SDK uses. Not in its documentation; an answer of another shape is
/// `failed` and the sessions' numbers stay. Measured on 2.1.355, 2026-12-22.
enum ClaudeLimitsQuestion {
    private static let id = "saqlume-limits"

    static let lines = [
        #"{"type":"control_request","request_id":"saqlume-hello","request":{"subtype":"initialize"}}"#,
        #"{"type":"control_request","request_id":"saqlume-limits","request":{"subtype":"get_usage","skip_behaviors":true}}"#,
    ]

    /// The answer in `line`, nil when the line is about something else.
    static func answer(in line: Data) -> LimitsAnswer? {
        guard let object = LimitsJSON.object(line), object["type"] as? String == "control_response",
              let response = object["response"] as? [String: Any],
              response["request_id"] as? String == id else { return nil }
        guard response["subtype"] as? String == "success",
              let answer = response["response"] as? [String: Any],
              let available = answer["rate_limits_available"] as? Bool else { return .failed }
        guard available else { return LimitsAnswer.none }
        // Without the network the windows are all null and nothing says why.
        guard let limits = answer["rate_limits"] as? [String: Any] else { return .failed }
        var windows: [RateLimitWindowKind: RateLimitWindow] = [:]
        for kind in RateLimitWindowKind.allCases {
            windows[kind] = window(limits[kind.rawValue], percent: "utilization")
        }
        guard !windows.isEmpty else { return .failed }
        let models = (limits["limits"] as? [[String: Any]] ?? []).compactMap(model)
        let spend = limits["spend"] as? [String: Any]
        return .limits(LimitsNumbers(windows: windows, models: models, credits: balance(spend?["balance"])))
    }

    private static func window(_ value: Any?, percent: String) -> RateLimitWindow? {
        guard let fields = value as? [String: Any], let used = LimitsJSON.number(fields[percent]) else { return nil }
        return LimitsJSON.window(used, resets: fields["resets_at"], as: LimitsJSON.moment)
    }

    private static func model(_ fields: [String: Any]) -> PolledLimits.ModelLimit? {
        guard fields["kind"] as? String == "weekly_scoped",
              let scope = fields["scope"] as? [String: Any],
              let model = scope["model"] as? [String: Any],
              let name = LimitsJSON.name(model["display_name"]),
              let window = window(fields, percent: "percent") else { return nil }
        return PolledLimits.ModelLimit(
            name: name, usedPercentage: window.usedPercentage, resetsAt: window.resetsAt)
    }

    /// Read as `spend.used` beside it is written; a balance of another shape
    /// is none. No login at hand had one on 2026-12-22.
    private static func balance(_ value: Any?) -> PolledLimits.CreditBalance? {
        guard let fields = value as? [String: Any],
              let minor = LimitsJSON.number(fields["amount_minor"]),
              let exponent = LimitsJSON.number(fields["exponent"]), (0...6).contains(exponent),
              let currency = LimitsJSON.name(fields["currency"]) else { return nil }
        return PolledLimits.CreditBalance(amount: minor / pow(10, exponent), currency: currency)
    }
}

/// The question to `codex app-server` and its answer:
/// `account/rateLimits/read`. Measured on codex-cli 0.179.0, 2026-12-22.
enum CodexLimitsQuestion {
    static let lines = [
        #"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"saqlume","title":"Saqlume","version":"1"}}}"#,
        #"{"method":"initialized"}"#,
        #"{"id":2,"method":"account/rateLimits/read"}"#,
    ]

    /// What the server says of a request it cannot take: with no login,
    /// there is no account to read.
    private static let noAccount = -32600.0

    static func answer(in line: Data) -> LimitsAnswer? {
        guard let object = LimitsJSON.object(line), LimitsJSON.number(object["id"]) == 2 else { return nil }
        if let error = object["error"] as? [String: Any] {
            return LimitsJSON.number(error["code"]) == noAccount ? LimitsAnswer.none : .failed
        }
        guard let result = object["result"] as? [String: Any],
              let limits = codexBucket(result) else { return .failed }
        var windows: [RateLimitWindowKind: RateLimitWindow] = [:]
        for key in ["primary", "secondary"] {
            guard let (kind, window) = window(limits[key]), windows[kind] == nil else { continue }
            windows[kind] = window
        }
        guard !windows.isEmpty else { return .failed }
        let resets = result["rateLimitResetCredits"] as? [String: Any]
        return .limits(LimitsNumbers(
            windows: windows, credits: credits(limits["credits"]),
            resetCredits: LimitsJSON.number(resets?["availableCount"]).flatMap { Int(exactly: $0) }))
    }

    /// The bucket the threads' files are read for too (`CodexTokenCount`).
    private static func codexBucket(_ result: [String: Any]) -> [String: Any]? {
        if let all = result["rateLimitsByLimitId"] as? [String: Any], let codex = all["codex"] as? [String: Any] {
            return codex
        }
        guard let limits = result["rateLimits"] as? [String: Any] else { return nil }
        let id = limits["limitId"] as? String
        return id == nil || id == "codex" ? limits : nil
    }

    private static func window(_ value: Any?) -> (RateLimitWindowKind, RateLimitWindow)? {
        guard let fields = value as? [String: Any],
              let used = LimitsJSON.number(fields["usedPercent"]),
              let minutes = LimitsJSON.number(fields["windowDurationMins"]).flatMap({ Int(exactly: $0) }),
              let kind = CodexTokenCount.kind(ofMinutes: minutes),
              let window = LimitsJSON.window(used, resets: fields["resetsAt"], as: { value in
                  LimitsJSON.number(value).map { Date(timeIntervalSince1970: $0.rounded()) }
              }) else { return nil }
        return (kind, window)
    }

    private static func credits(_ value: Any?) -> PolledLimits.CreditBalance? {
        guard let fields = value as? [String: Any] else { return nil }
        if fields["unlimited"] as? Bool == true { return PolledLimits.CreditBalance(unlimited: true) }
        guard fields["hasCredits"] as? Bool == true,
              let balance = (fields["balance"] as? String).flatMap(Double.init), balance.isFinite else { return nil }
        return PolledLimits.CreditBalance(amount: balance)
    }
}

/// What both answers are read with.
private enum LimitsJSON {
    static func object(_ line: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
    }

    static func number(_ value: Any?) -> Double? { CodexTokenCount.number(value) }

    /// A name fit for one line of the bar.
    static func name(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 40,
              !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        return name
    }

    /// A window used `used`: with no reset when the answer says null, and none
    /// at all when what it says is no moment.
    static func window(_ used: Double, resets value: Any?, as moment: (Any) -> Date?) -> RateLimitWindow? {
        let percentage = min(max(used, 0), 100)
        guard let value, !(value is NSNull) else {
            return RateLimitWindow(usedPercentage: percentage, resetsAt: nil)
        }
        guard let resetsAt = moment(value) else { return nil }
        return RateLimitWindow(usedPercentage: percentage, resetsAt: resetsAt)
    }

    /// `2026-12-25T14:00:00+00:00`, a fraction rounded to the second: the
    /// status line says the same reset in whole ones.
    static func moment(_ value: Any) -> Date? {
        guard var text = value as? String, text.utf8.count <= 64 else { return nil }
        var fraction = 0.0
        if let range = text.range(of: #"\.[0-9]+"#, options: .regularExpression) {
            fraction = Double("0" + text[range]) ?? 0
            text.removeSubrange(range)
        }
        return ISO8601DateFormatter().date(from: text)?.addingTimeInterval(fraction.rounded())
    }
}
