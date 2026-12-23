import Foundation

/// What a step of a review does now.
enum ReviewStep: Equatable, Sendable {
    case run(ReviewAgent, out: [ReviewOut])
    /// Nobody is left: it starts by itself at `until`, or with nil only by
    /// the owner's word.
    case wait(until: Date?, out: [ReviewOut])
}

/// Decides what a review the app runs does next (task 390): whom to start,
/// what a program's end means, when to begin again. Pure: the desk of
/// reviews gives it the facts.
enum ReviewBook {
    /// How long an agent may be at it, the Mac's sleep left out. Silence is
    /// no sign: codex was seen silent for minutes amid a turn it finished.
    static let patience: TimeInterval = 90 * 60

    /// When a limit with no reset known is looked at again.
    static let blindRetry: TimeInterval = 3600

    /// The first of [agents] not in [out] and whose vendor's limit is not
    /// spent ([backAt] says when it is back).
    static func next(
        _ agents: [ReviewAgent], out: [ReviewOut], now: Date, backAt: (AgentVendor) -> Date?
    ) -> ReviewStep {
        var out = out
        for agent in agents where !out.contains(where: { $0.agent == agent || $0.why.ofVendor && $0.agent.vendor == agent.vendor }) {
            guard let back = backAt(agent.vendor), back > now else { return .run(agent, out: out) }
            out.append(ReviewOut(agent: agent, why: .limit, until: back))
        }
        let limits = out.filter { $0.why == .limit }
        return .wait(
            until: limits.map { $0.until ?? now.addingTimeInterval(blindRetry) }.min(), out: out)
    }

    /// Why a program that gave no report fell: its exit [code], nil when it
    /// was lost, and what it [said] of its error.
    static func why(code: Int32?, said: String, timedOut: Bool) -> ReviewOut.Why {
        if timedOut { return .silent }
        if code == 127 { return .notInstalled }
        func says(_ pattern: String) -> Bool {
            said.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }
        // codex: «You've hit your usage limit», «last status: 429»; Claude:
        // «You've hit your session limit», «out of extra usage».
        if says(#"(usage|session|weekly|rate|spend(ing)?)[ _-]limit|out of (extra )?usage|\b429\b|quota exceeded|credit balance is too low"#) {
            return .limit
        }
        if says(#"not logged in|/login\b|\b401\b|invalid api key|unauthorized|sign in again|codex login"#) { return .login }
        return .crashed
    }

    /// Whether the agent that fell so goes once more: the Mac slept or went
    /// down under it ([cut]), and it was not at it [again] already.
    static func goesAgain(_ why: ReviewOut.Why, cut: Bool, again: Bool) -> Bool {
        cut && !again && (why == .crashed || why == .silent)
    }

    /// When an account whose [limits] are spent works again: the latest
    /// reset of its spent windows; nil when none is spent or none is known.
    static func backAt(_ limits: LoginRateLimits?, now: Date) -> Date? {
        limits?.windows.values.filter { $0.usedPercentage >= 100 }.compactMap(\.resetsAt).filter { $0 > now }.max()
    }
}
