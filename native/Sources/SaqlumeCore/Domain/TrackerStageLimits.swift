import Foundation

/// What a task counted on one stage since the count was last reset (task
/// 72): its rounds, its seconds of work (the open stretch not yet in), and
/// what the owner added past the stage's limits with "One more round".
/// Rounds nil are rounds not counted: a task that stood on the stage before
/// the limits, whose clock wrote only its time; 0 is the count "Anew" left
/// after a refused round (the codex review of task 72, finding 1).
///
/// On a stage with `findings` (task 269) `reviewed` is how many of the
/// rounds begun the session handed a result of with `post_review`: a round
/// is open while fewer are handed than begun. nil is a task from before
/// findings, whose rounds owe nothing.
struct TrackerStageCount: Equatable, Sendable {
    var rounds: Int?
    var worked = 0
    var extraRounds = 0
    var extraSeconds = 0
    var reviewed: Int?

    static let zero = TrackerStageCount()

    /// A round begun whose result is not handed yet.
    var isOpen: Bool {
        guard let reviewed else { return false }
        return (rounds ?? 0) > reviewed
    }
}

/// Why a stage stopped: its rounds ran out (a round was refused), its time
/// ran out (the session goes on with what runs), or the session called the
/// owner itself.
enum TrackerOverReason: String, Equatable, Sendable {
    case rounds, time, stuck
}

/// The owner's answer to a stop at a stage's limit (task 72): stop the
/// work under way (a stop for time), one more round (and half an hour), or
/// the stage's count from nothing.
enum TrackerLimitAction: String, Equatable, Sendable {
    case stop
    case oneMore = "one_more"
    case anew
}

/// The stage a task is stopped at and why, from the header's `over`.
struct TrackerStageOver: Equatable, Sendable {
    let stage: String
    let reason: TrackerOverReason
}

/// The rules of a stage's limits (task 72), with no disk: when a round may
/// begin, when the time is out, and what the owner's answers do to the
/// count. The design is `docs/records/2026-12-07-stage-limits-design.md`.
enum TrackerStageLimits {
    /// What "One more round" adds to the time, when the stage has a time
    /// limit unless the owner sets another (`tracker.more_time`): half an
    /// hour, from what is worked when that is past the limit.
    static let moreTime = 30 * 60

    /// The rounds a stage counts for a task: what the header says, or, for
    /// the stage the task stands on with no count yet (it went there before
    /// the limits), the one round it is in.
    static func rounds(_ count: TrackerStageCount?, onIt: Bool) -> Int {
        count?.rounds ?? (onIt ? 1 : 0)
    }

    /// Whether round [round] (counted from 1) may begin under [limit].
    static func mayBegin(round: Int, count: TrackerStageCount?, limit: TrackerStageLimit) -> Bool {
        guard let rounds = limit.rounds else { return true }
        return round <= rounds + (count?.extraRounds ?? 0)
    }

    /// Whether the time is out: [worked] seconds of work, the open stretch
    /// in, reached the stage's time and what the owner added.
    static func timeIsOut(worked: Int, count: TrackerStageCount?, limit: TrackerStageLimit) -> Bool {
        guard let seconds = limit.seconds else { return false }
        return worked >= seconds + (count?.extraSeconds ?? 0)
    }

    /// The counts with every stage from [stage] on in [cycle]'s order gone:
    /// the owner's Return begins them anew. A stage the cycle does not know
    /// goes too: nothing reads its count.
    static func reset(
        _ counts: [String: TrackerStageCount], from stage: String, order: [String]
    ) -> [String: TrackerStageCount] {
        guard let from = order.firstIndex(of: stage) else { return counts }
        let kept = Set(order[..<from])
        return counts.filter { kept.contains($0.key) }
    }

    /// "One more round": a round past the limit and half an hour more, when
    /// the stage has those limits; a stop for time alone adds only the time.
    /// The half hour is of work still ahead: a session that finished what
    /// ran past the time has it from the [worked] seconds, not from a limit
    /// those passed already, which would refuse the round given (task 364).
    static func oneMore(
        _ count: TrackerStageCount?, over: TrackerOverReason, limit: TrackerStageLimit, worked: Int,
        more: Int = moreTime
    ) -> TrackerStageCount {
        var next = count ?? .zero
        if over != .time, limit.rounds != nil { next.extraRounds += 1 }
        if let seconds = limit.seconds {
            next.extraSeconds = max(next.extraSeconds, worked - seconds) + more
        }
        return next
    }

    /// The owner's go on at a stop for [over], pressed or said (task 288):
    /// the first item of Continue, "One more round" or "30 more minutes",
    /// or at the session's call its one Continue, which leaves the count as
    /// it is. The button and the owner's «continue» both go through it, with
    /// the seconds [worked] on the stage, the open stretch in.
    static func goOn(
        _ count: TrackerStageCount?, over: TrackerOverReason, limit: TrackerStageLimit, worked: Int,
        more: Int = moreTime
    ) -> TrackerStageCount? {
        over == .stuck ? count : oneMore(count, over: over, limit: limit, worked: worked, more: more)
    }

    /// "Anew": the stage's count from nothing. The round the session is in
    /// (the time ran out in it, or it called the owner) stays one; a round
    /// the limit refused was never begun.
    ///
    /// On a stage with `findings` (task 269) the round the session is in is
    /// the one whose result is not handed: [count] open stays one begun and
    /// none handed, closed is nothing begun, whatever stopped it (the review
    /// of task 269's design, finding 6).
    static func anew(
        over: TrackerOverReason, findings: Bool = false, count: TrackerStageCount? = nil
    ) -> TrackerStageCount {
        guard findings else { return TrackerStageCount(rounds: over == .rounds ? 0 : 1) }
        return count?.isOpen == true
            ? TrackerStageCount(rounds: 1, reviewed: 0) : TrackerStageCount(rounds: 0, reviewed: 0)
    }
}

extension TrackerDocument {
    /// The counts of the stages with a limit (task 72), from the header's
    /// `rounds` (`review 2, build 1`), `worked` (`review 4210`) and `extra`
    /// (`review 1 1800`): a stage none of them names has no count. A pair
    /// that does not read is passed over.
    var stageCounts: [String: TrackerStageCount] {
        var counts: [String: TrackerStageCount] = [:]
        for (key, numbers) in pairs("rounds") where numbers.count == 1 {
            counts[key, default: .zero].rounds = numbers[0]
        }
        for (key, numbers) in pairs("worked") where numbers.count == 1 {
            counts[key, default: .zero].worked = numbers[0]
        }
        for (key, numbers) in pairs("extra") where numbers.count == 2 {
            counts[key, default: .zero].extraRounds = numbers[0]
            counts[key, default: .zero].extraSeconds = numbers[1]
        }
        for (key, numbers) in pairs("reviewed") where numbers.count == 1 {
            counts[key, default: .zero].reviewed = numbers[0]
        }
        return counts
    }

    /// Writes [counts] into `rounds`, `worked` and `extra`, each stage in
    /// [order] first and the rest by key; a key with nothing to say goes.
    /// Rounds counted are written, 0 too; rounds not counted are not, nor
    /// results not counted (`reviewed`, task 269).
    mutating func setStageCounts(_ counts: [String: TrackerStageCount], order: [String]) {
        let keys =
            order.filter { counts[$0] != nil }
            + counts.keys.filter { !order.contains($0) }.sorted()
        setKeys("rounds", keys.compactMap { key in
            counts[key]?.rounds.map { "\(key) \($0)" }
        })
        setKeys("worked", keys.compactMap { key in
            counts[key].flatMap { $0.worked > 0 ? "\(key) \($0.worked)" : nil }
        })
        setKeys("extra", keys.compactMap { key in
            counts[key].flatMap {
                $0.extraRounds > 0 || $0.extraSeconds > 0
                    ? "\(key) \($0.extraRounds) \($0.extraSeconds)" : nil
            }
        })
        setKeys("reviewed", keys.compactMap { key in
            counts[key]?.reviewed.map { "\(key) \($0)" }
        })
    }

    /// The stage the task is stopped at and why (the header's `over`,
    /// `review rounds`); nil when it is not, or the value does not read.
    var over: TrackerStageOver? {
        let words = (nonEmpty("over") ?? "").split(separator: " ").map(String.init)
        guard words.count == 2, TrackerStageRules.isKey(words[0]),
            let reason = TrackerOverReason(rawValue: words[1])
        else { return nil }
        return TrackerStageOver(stage: words[0], reason: reason)
    }

    mutating func setOver(_ over: TrackerStageOver?) {
        if let over {
            set("over", "\(over.stage) \(over.reason.rawValue)")
        } else {
            header.removeAll { $0.key == "over" }
        }
    }

    /// The `key n …` pairs of a list: a stage key and its numbers, none
    /// below 0 and each at most `longestWait`.
    private func pairs(_ name: String) -> [(String, [Int])] {
        (nonEmpty(name) ?? "").split(separator: ",").compactMap { pair in
            let words = pair.split(separator: " ").map(String.init)
            guard let key = words.first, TrackerStageRules.isKey(key) else { return nil }
            let numbers = words.dropFirst().compactMap { Int($0) }
            guard numbers.count == words.count - 1, numbers.allSatisfy({ $0 >= 0 }) else {
                return nil
            }
            return (key, numbers.map { min($0, Self.longestWait) })
        }
    }
}
