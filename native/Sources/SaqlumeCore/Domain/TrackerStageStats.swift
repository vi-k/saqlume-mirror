import Foundation

/// One task as the stage figures take it: its number, kind and way.
struct TrackerStageSample: Equatable, Sendable {
    let number: Int
    let type: TrackerTaskType?
    let journey: TrackerStageJourney
}

/// A spread of times over tasks: the median and the longest, with the task
/// it was.
struct TrackerTimeSpread: Equatable, Sendable {
    let median: TimeInterval
    let longest: TimeInterval
    let longestTask: Int

    /// The spread of [times] by task, nil when there are none. The longest
    /// of equal ones is the first given.
    static func of(_ times: [(task: Int, time: TimeInterval)]) -> TrackerTimeSpread? {
        guard let top = times.max(by: { $0.time < $1.time }) else { return nil }
        let sorted = times.map(\.time).sorted()
        let middle = sorted.count / 2
        let median = sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
        // max(by:) keeps the last of equals; the first given is wanted.
        let first = times.first { $0.time == top.time } ?? top
        return TrackerTimeSpread(median: median, longest: first.time, longestTask: first.task)
    }
}

/// What the figures suggest of a stage: its gate may be let go, or it is
/// to be held. Words only: nothing changes by them.
enum TrackerStageHint: String, Equatable, Sendable {
    case letGo = "let_go"
    case hold
}

/// The figures of one stage over the tasks taken.
/// A task that passed a stage over, and why.
struct TrackerStageSkip: Equatable, Sendable {
    let task: Int
    let reason: String
}

/// A return to a stage with the owner's words before it: what a rule of
/// the stage may be made of (task 103).
struct TrackerStageComment: Equatable, Sendable {
    let task: Int
    let at: Date
    /// Its number among the task's returns to the stage in its minute,
    /// from 1, and its time as the feed writes it (task 163): these name it.
    var nth = 1
    var stamp = ""
    /// The stage it came back from; nil for none.
    let from: String?
    /// The owner's entries, a blank line between them.
    let words: String
}

/// A return to a stage: its task, its time, and its number among the
/// task's returns to the stage in that minute (task 163).
struct TrackerStageReturnTime: Equatable, Sendable {
    let task: Int
    let at: Date
    let nth: Int
    /// Its time as the feed writes it, which a rule's marks name it by.
    var stamp = ""
}

struct TrackerStageFigures: Equatable, Sendable {
    let stage: String
    /// Tasks that entered it at least once.
    var passed = 0
    /// Tasks that passed it over.
    var skipped = 0
    /// Why, by task: the reason each gave, the newest tasks first.
    var skips: [TrackerStageSkip] = []
    /// Tasks whose first time on it is decided. On a stage with no gate:
    /// they left it, or came to it again. At a gate, the owner decided it:
    /// they passed it (a press, their words, a close on the last stage), or
    /// it was left back or came to again; a gate a change to auto let go,
    /// or one left on, nobody judged.
    var decided = 0
    /// Of [decided], those on it once; at a gate, passed by the owner at
    /// the first handing over (codex review of task 102, finding 1).
    var firstTime = 0
    /// Returns to it, and by the stage they came from (`""` for none).
    var returns = 0
    var returnsFrom: [String: Int] = [:]
    /// Tasks returned to it at least once.
    var returnedTasks = 0
    /// When each return to it was, in no order: what a rule's «returns
    /// after» counts by (task 103).
    var returnTimes: [TrackerStageReturnTime] = []
    /// Returns to it with the owner's words, the newest first (task 103).
    var comments: [TrackerStageComment] = []
    /// The time worked on it per task, waits for the owner left out.
    var work: TrackerTimeSpread?
    /// The time it waited for the owner per task, of tasks with a wait over:
    /// one still on is no time yet, as a visit still on is no work.
    var waited: TrackerTimeSpread?
    var hint: TrackerStageHint?
}

/// The stage figures of a project: per stage of the task cycle, over the
/// newest tasks that went by it. See «Что считается» of
/// `docs/records/2026-12-05-stage-stats-design.md`.
struct TrackerStageStats: Equatable, Sendable {
    let stages: [TrackerStageFigures]
    /// How many tasks were taken, and how many there were to take.
    let taken: Int
    let total: Int
    /// The last stage event of the oldest task taken: a lost archived task
    /// closed before it would not have been taken either (codex review of
    /// task 165, finding 4).
    var oldest: Date? = nil

    /// The fewest decided tasks a gate is suggested to be let go by, and
    /// the share of them (9 of 10) that passed it the first time.
    static let fewestToLetGo = 10

    /// Counts [samples] over [cycle]: tasks with a stage entered, not
    /// dropped, of [type] when one is given; the [last] newest by their
    /// last stage event, all when nil. Of a [type], the stages are its
    /// variant's (task 104).
    static func count(
        _ samples: [TrackerStageSample], cycle: TrackerCycle, last: Int?, type: TrackerTaskType?
    ) -> TrackerStageStats {
        let fitting = samples.filter { sample in
            !sample.journey.visits.isEmpty && !sample.journey.dropped
                && (type == nil || sample.type == type)
        }
        .sorted { ($0.journey.lastEvent ?? .distantPast) > ($1.journey.lastEvent ?? .distantPast) }
        let taken = last.map { Array(fitting.prefix(max(0, $0))) } ?? fitting
        let shown = cycle.variant(for: type)
        let stages = shown.stages.map { figures(of: $0, over: taken, last: $0.id == cycle.last.id) }
        return TrackerStageStats(
            stages: stages, taken: taken.count, total: fitting.count, oldest: taken.last?.journey.lastEvent)
    }

    /// The figures of [stage], [last] when it is the cycle's last: its gate
    /// holds in auto too, so no hint lets it go (codex review of task 102,
    /// finding 7). A task of a type the stage is not for counts neither in
    /// its passed nor in its skipped (task 104).
    private static func figures(
        of stage: TrackerStage, over samples: [TrackerStageSample], last: Bool
    ) -> TrackerStageFigures {
        var figures = TrackerStageFigures(stage: stage.id)
        var work: [(task: Int, time: TimeInterval)] = []
        var waited: [(task: Int, time: TimeInterval)] = []
        for sample in samples {
            if let type = sample.type, stage.except.contains(type) { continue }
            let journey = sample.journey
            if let reason = journey.skipped[stage.id] {
                figures.skipped += 1
                figures.skips.append(TrackerStageSkip(task: sample.number, reason: reason))
            }
            let visits = journey.visits.filter { $0.stage == stage.id }
            let returns = journey.returns(to: stage.id)
            figures.returns += returns.count
            for (back, nth) in returns {
                figures.returnsFrom[back.from ?? "", default: 0] += 1
                figures.returnTimes.append(
                    TrackerStageReturnTime(task: sample.number, at: back.at, nth: nth, stamp: back.stamp))
                let words = back.words.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                if !words.isEmpty {
                    figures.comments.append(
                        TrackerStageComment(
                            task: sample.number, at: back.at, nth: nth, stamp: back.stamp, from: back.from,
                            words: words.joined(separator: "\n\n")))
                }
            }
            if !returns.isEmpty { figures.returnedTasks += 1 }
            guard !visits.isEmpty else { continue }
            figures.passed += 1
            if stage.gate {
                let byOwner = visits[0].passed?.byOwner == true
                if visits.count > 1 || byOwner || journey.returns.contains(where: { $0.from == stage.id }) {
                    figures.decided += 1
                    if visits.count == 1, byOwner, visits[0].handovers <= 1 { figures.firstTime += 1 }
                }
            } else if visits.count > 1 || visits[0].left != nil {
                figures.decided += 1
                if visits.count == 1 { figures.firstTime += 1 }
            }
            let finished = visits.filter { $0.left != nil }
            if !finished.isEmpty {
                let spent = finished.reduce(0.0) {
                    $0 + $1.left!.timeIntervalSince($1.entered) - $1.waited - $1.away
                }
                work.append((sample.number, max(0, spent)))
            }
            let wait = visits.reduce(0.0) { $0 + $1.waited }
            if visits.contains(where: { $0.waits.contains { $0.to != nil } }) { waited.append((sample.number, wait)) }
        }
        figures.comments.sort { ($0.at, $0.task, $0.nth) > ($1.at, $1.task, $1.nth) }
        figures.work = TrackerTimeSpread.of(work)
        figures.waited = TrackerTimeSpread.of(waited)
        if figures.passed > 0, figures.returnedTasks * 3 > figures.passed {
            figures.hint = .hold
        } else if stage.gate, !last, figures.decided >= fewestToLetGo,
            figures.firstTime * 10 >= figures.decided * 9
        {
            figures.hint = .letGo
        }
        return figures
    }
}
