import Foundation

/// What codex last wrote of its limits and of a conversation's tokens: the
/// `token_count` events of the conversation's file (`rollout-*.jsonl`).
///
/// codex says its limits nowhere else: no status line runs a command of ours,
/// and its hooks carry no numbers. After each answer of the model it writes
/// an event to the conversation's file, one line:
///
/// ```json
/// {"timestamp":"2026-12-13T22:55:30.243Z","type":"event_msg","payload":{
///   "type":"token_count",
///   "info":{"last_token_usage":{…},"model_context_window":475000,…},
///   "rate_limits":{"limit_id":"codex","primary":{"used_percent":34.0,
///     "window_minutes":10080,"resets_at":1797674637},"secondary":null,…}}}
/// ```
///
/// Measured on the owner's machine 2026-12-14, 22 000 events of codex
/// 0.157 to 0.172. `rate_limits` is null at times; `info` is null in a
/// thread that has had no tokens yet, its turn cut off before the model
/// answered (26 events in a week, none after a thread's first tokens), and
/// such an event keeps the tokens said before it (`take`). `limit_id` is
/// `premium` with both windows null in a few events, as next to a limit
/// reached: an event of the `premium` bucket, or of none, says nothing of
/// the `codex` bucket, whose numbers are the subscription's. `primary` and `secondary` are no fixed windows: on a
/// plan with only a week the week stands in `primary`, so a window's kind is
/// read from its `window_minutes`.
///
/// Both halves are kept apart, each from the last event that said it: the
/// limits for the status bar (task 79), the tokens and the model's window
/// for the session's context (task 197), out of one reading of the file.
///
/// The moment of the limits is the moment of the request their numbers
/// came from, not the line's: codex 0.172.0 takes the numbers from the
/// headers at the start of a request and writes the event once the turn's
/// tools are done, the owner's answer awaited too, minutes or hours later.
/// A request starts right after the thread's previous `token_count`, or at
/// its turn's `task_started` when that is later; the reader of the file
/// knows both (`DarwinCodexTokenCounts`). The tokens' moment is the line's.
struct CodexTokenCount: Equatable, Sendable {
    /// The limits of the last event that said any window of the `codex`
    /// bucket, and that event's moment.
    var limits: Limits?

    /// The tokens of the last event that said them, and that event's moment.
    var usage: Usage?

    struct Limits: Equatable, Sendable {
        let windows: [RateLimitWindowKind: RateLimitWindow]
        /// When the request whose numbers these are started; the line's
        /// own moment where the reading knew no earlier line of the thread.
        let at: Date
    }

    struct Usage: Equatable, Sendable {
        /// `model_context_window`: how many tokens the model takes; none
        /// when the event did not say it.
        let contextWindow: Int?
        /// `last_token_usage`: the tokens of the last request to the model,
        /// whose `total` is the context's size now.
        let last: Tokens
        let at: Date

        /// How full the context is, as codex itself says it: its status
        /// line's «Context N% used», 100 less the share left that its
        /// `TokenUsage::percent_of_context_window_remaining` counts (codex
        /// 0.172 to 0.177), with the tokens and the window its `/status`
        /// says beside it. None without the window, as codex says no share
        /// then, or with no tokens: before the model's first answer a share
        /// would be one made up.
        ///
        /// The window is `model_context_window`, the part of the model's
        /// window codex lets a conversation fill (95% of it by default), not
        /// the point it compacts at, which no line says. Of it codex keeps
        /// `baselineTokens` for prompts and tools, and counts the share of
        /// the rest, rounded half away from zero, as Rust's `round`.
        var context: ContextWindow? {
            guard let window = contextWindow, last.total > 0 else { return nil }
            let left: Double
            if window <= Self.baselineTokens {
                left = 0
            } else {
                let effective = window - Self.baselineTokens
                let used = max(last.total - Self.baselineTokens, 0)
                let remaining = max(effective - used, 0)
                left = min(max(Double(remaining) / Double(effective) * 100, 0), 100).rounded()
            }
            return ContextWindow(
                usedPercentage: min(max(100 - left, 0), 100),
                totalInputTokens: last.total,
                contextWindowSize: window)
        }

        /// What codex keeps of a window for its prompts, its tools and the
        /// room to compact in (`BASELINE_TOKENS`).
        static let baselineTokens = 12_000
    }

    struct Tokens: Equatable, Sendable {
        let input: Int
        let cachedInput: Int
        let output: Int
        let reasoningOutput: Int
        let total: Int
    }

    /// One line of a thread's file the reader takes apart.
    enum Line: Equatable, Sendable {
        /// `task_started`: a turn's first request starts, at this moment.
        case turnStarted(Date)
        /// `token_count`, written at `written`; its limits' moment is the
        /// line's until the reader sets the request's (`numbered(at:)`).
        case count(CodexTokenCount, written: Date)
    }

    /// What one line is, if it is a `task_started` or a `token_count` event.
    /// Nil for any other line, or one that is not JSON or has no moment.
    static func line(_ line: Data) -> Line? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["type"] as? String == "event_msg",
              let payload = object["payload"] as? [String: Any],
              let at = (object["timestamp"] as? String).flatMap(moment) else { return nil }
        switch payload["type"] as? String {
        case "task_started":
            return .turnStarted(at)
        case "token_count":
            return .count(CodexTokenCount(
                limits: limits(payload["rate_limits"], at: at),
                usage: usage(payload["info"], at: at)
            ), written: at)
        default:
            return nil
        }
    }

    /// What one line says, if it is a `token_count` event, the limits at the
    /// line's moment: each half nil when the event does not say it. Nil for
    /// any other line, or one that is not JSON.
    static func event(_ line: Data) -> CodexTokenCount? {
        guard case let .count(count, _)? = Self.line(line) else { return nil }
        return count
    }

    /// The same count with its limits' numbers taken at [at], the start of
    /// the request they came from.
    func numbered(at: Date) -> CodexTokenCount {
        var count = self
        count.limits = limits.map { Limits(windows: $0.windows, at: at) }
        return count
    }

    /// [later] laid over this: each half it says replaces the one on file.
    mutating func take(_ later: CodexTokenCount) {
        if let limits = later.limits { self.limits = limits }
        if let usage = later.usage { self.usage = usage }
    }

    /// The bucket whose numbers are the subscription's. An event of an older
    /// codex that names no bucket is taken as this one's.
    static let subscriptionBucket = "codex"

    /// The kinds of window codex's `window_minutes` name: five hours and a
    /// week. Another length is no window the bar has a name for.
    static func kind(ofMinutes minutes: Int) -> RateLimitWindowKind? {
        switch minutes {
        case 300: .fiveHour
        case 10_080: .sevenDay
        default: nil
        }
    }

    private static func limits(_ value: Any?, at: Date) -> Limits? {
        guard let fields = value as? [String: Any] else { return nil }
        switch fields["limit_id"] {
        case nil, is NSNull: break
        case let bucket as String where bucket == subscriptionBucket: break
        default: return nil
        }
        var windows: [RateLimitWindowKind: RateLimitWindow] = [:]
        for key in ["primary", "secondary"] {
            guard let (kind, window) = window(fields[key], at: at), windows[kind] == nil else { continue }
            windows[kind] = window
        }
        return windows.isEmpty ? nil : Limits(windows: windows, at: at)
    }

    /// A window as the status line's bridge takes one
    /// (`StatusLineBridge.window`): the percentage clamped to 0…100, the
    /// reset a whole second of Unix time no earlier than a day before the
    /// event and no later than eight days after it; and a length the bar has
    /// a name for.
    private static func window(_ value: Any?, at: Date) -> (RateLimitWindowKind, RateLimitWindow)? {
        guard let fields = value as? [String: Any],
              let used = number(fields["used_percent"]),
              let minutes = whole(fields["window_minutes"]),
              let kind = kind(ofMinutes: minutes),
              let seconds = number(fields["resets_at"]),
              seconds.rounded() == seconds else { return nil }
        let day: TimeInterval = 86_400
        let resetsAt = Date(timeIntervalSince1970: seconds)
        guard resetsAt >= at.addingTimeInterval(-day),
              resetsAt <= at.addingTimeInterval(8 * day) else { return nil }
        return (kind, RateLimitWindow(usedPercentage: min(max(used, 0), 100), resetsAt: resetsAt))
    }

    private static func usage(_ value: Any?, at: Date) -> Usage? {
        guard let info = value as? [String: Any],
              let last = tokens(info["last_token_usage"]) else { return nil }
        let window = whole(info["model_context_window"]).flatMap { $0 > 0 ? $0 : nil }
        return Usage(contextWindow: window, last: last, at: at)
    }

    private static func tokens(_ value: Any?) -> Tokens? {
        guard let fields = value as? [String: Any],
              let input = whole(fields["input_tokens"]),
              let output = whole(fields["output_tokens"]),
              let total = whole(fields["total_tokens"]) else { return nil }
        return Tokens(
            input: input,
            cachedInput: whole(fields["cached_input_tokens"]) ?? 0,
            output: output,
            reasoningOutput: whole(fields["reasoning_output_tokens"]) ?? 0,
            total: total
        )
    }

    /// A JSON number. `true` reads as 1 through `NSNumber`, and a flag is not
    /// a number.
    /// A number, and not a `true` or `false`, which Foundation reads as one.
    static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        return double.isFinite ? double : nil
    }

    /// A whole number, not below zero.
    private static func whole(_ value: Any?) -> Int? {
        guard let number = number(value), number.rounded() == number,
              number >= 0, number <= Double(Int32.max) else { return nil }
        return Int(number)
    }

    private static func moment(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) { return date }
        let whole = ISO8601DateFormatter()
        whole.formatOptions = [.withInternetDateTime]
        return whole.date(from: text)
    }
}
