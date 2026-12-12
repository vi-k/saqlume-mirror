import Foundation

/// One item of a project as the analytics read it (task 269): a task or an
/// epic, with its own feed. An epic counts only for its offers.
struct TrackerAnalyticsItem: Equatable, Sendable {
    let number: Int
    var title = ""
    var type: TrackerTaskType? = nil
    var isEpic = false
    var entries: [TrackerEntry]
    /// The keys of the cycle the task went by, in order: an archived one's
    /// as its row keeps them. Nil reads no step as a return but the owner's.
    var order: [String]? = nil
}

/// A rule of a stage the owner made of their words, with the moment it was
/// added (`added` of its mark): a change on the time axis.
struct TrackerAnalyticsRule: Equatable, Sendable {
    let stage: String
    let text: String
    let added: Date
}

/// The time the analytics count over: the last days to now, all time, or
/// from a change to now.
enum TrackerAnalyticsPeriod: Equatable, Sendable {
    case days(Int)
    case all
    case since(Date)
}

/// The step of the rows: a day, a week or thirty days.
enum TrackerAnalyticsStep: String, Equatable, Sendable {
    case day, week, month

    var seconds: TimeInterval {
        switch self {
        case .day: 86_400
        case .week: 7 * 86_400
        case .month: 30 * 86_400
        }
    }

    /// A day for a week or less, else a week while there are no more than
    /// 26 of them, else thirty days.
    static func of(span: TimeInterval) -> TrackerAnalyticsStep {
        if span <= 7 * 86_400 + 60 { return .day }
        if span <= 26 * 7 * 86_400 { return .week }
        return .month
    }
}

/// A number with the items behind it, the newest number first.
struct TrackerAnalyticsCount: Equatable, Sendable {
    var count = 0
    var items: [Int] = []

    mutating func add(_ item: Int, _ times: Int = 1) {
        guard times > 0 else { return }
        count += times
        if !items.contains(item) { items.append(item) }
    }

    var sortedItems: [Int] { items.sorted(by: >) }
}

/// A share: [hits] of [cases], with the items of the cases.
struct TrackerAnalyticsShare: Equatable, Sendable {
    var hits = 0
    var cases = 0
    var items: [Int] = []

    mutating func add(_ item: Int, hit: Bool) {
        cases += 1
        if hit { hits += 1 }
        if !items.contains(item) { items.append(item) }
    }
}

/// One finding as the bar's block lists it.
struct TrackerAnalyticsFinding: Equatable, Sendable {
    let task: Int
    let round: Int
    let at: Date
    let finding: TrackerFinding
}

/// The owner's words before a return to a stage, a step back or a change
/// asked at its gate: what a rule of the stage is made of. `nth` and
/// `stamp` name it as a rule's marks do.
struct TrackerAnalyticsWords: Equatable, Sendable {
    let stage: String
    let task: Int
    let at: Date
    let nth: Int
    let stamp: String
    let from: String?
    let rework: Bool
    let words: String
}

/// A gate the owner looks at the work at (task 269): a gate after the
/// cycle's first required stage without one, Trial and Acceptance in the
/// standard workflow.
struct TrackerAnalyticsGate: Equatable, Sendable {
    let stage: String
    /// Handings over whose wait ended.
    var handed = TrackerAnalyticsCount()
    /// Of the first wait at the gate, ended by the owner: accepted then.
    var firstTime = TrackerAnalyticsShare()
    /// Changes asked at the gate and made there.
    var reworks = TrackerAnalyticsCount()
    /// Steps back from the gate, the owner's Return from it too.
    var returns = TrackerAnalyticsCount()
}

/// An offer the owner decided, or one still waiting.
struct TrackerAnalyticsOffer: Equatable, Sendable {
    let item: Int
    let offer: Int
    let title: String
    let decision: TrackerOfferState
    let advice: TrackerOfferState?
}

/// The figures of one period.
struct TrackerAnalyticsFigures: Equatable, Sendable {
    // Review: tasks closed done with a result, by the rounds of their
    // longest series (3 for three and more); those that met the limit;
    // defects by the round of the series they were found in.
    var reviewed = TrackerAnalyticsCount()
    var byRounds: [Int: TrackerAnalyticsCount] = [:]
    var limited = TrackerAnalyticsCount()
    var defectsByRound: [Int: TrackerAnalyticsCount] = [:]
    var firstRounds = TrackerAnalyticsCount()
    // The bar: findings by verdict and by point, the findings it said
    // nothing of where it was known, the points of the bars handed that
    // caught nothing.
    var findings: [TrackerAnalyticsFinding] = []
    var byVerdict: [TrackerFindingVerdict: TrackerAnalyticsCount] = [:]
    var byRule: [String: [TrackerFindingVerdict: Int]] = [:]
    var silent = TrackerAnalyticsCount()
    var withBar = 0
    var unused: [String] = []
    // What reached the owner.
    var gates: [TrackerAnalyticsGate] = []
    var words: [TrackerAnalyticsWords] = []
    // Offers decided, by decision; as advised of those with advice; open now.
    var offers: [TrackerOfferState: TrackerAnalyticsCount] = [:]
    var advised = TrackerAnalyticsShare()
    var decided: [TrackerAnalyticsOffer] = []
    // Times: tasks closed done by type; the median hours from the first
    // take to the close, and the median share of it waiting for the owner.
    var closed: [TrackerTaskType: TrackerAnalyticsCount] = [:]
    var closedAll = TrackerAnalyticsCount()
    var hours: Double?
    var waitShare: Double?
    var timed = 0
}

/// One point of a row: the step it starts at, its value (a share, a mean
/// or hours), and the hits and cases it came of. No cases is a gap.
struct TrackerAnalyticsPoint: Equatable, Sendable {
    let start: Date
    var value: Double?
    var hits = 0
    var cases = 0
    var items: [Int] = []
}

/// A row of points over the steps of the period.
struct TrackerAnalyticsRow: Equatable, Sendable {
    let key: String
    var points: [TrackerAnalyticsPoint]
}

/// A change on the time axis: a model of the reviewer, the judge or the
/// author three results running, a rule added, a point new to the bar.
struct TrackerAnalyticsChange: Equatable, Sendable {
    enum Kind: String, Equatable, Sendable { case reviewer, judge, author, rule, bar }

    let kind: Kind
    let at: Date
    let task: Int?
    let what: String
    var was: String?
    var stage: String?
}

/// The results of one model and effort of the reviewer over the period.
struct TrackerAnalyticsReviewer: Equatable, Sendable {
    let model: String
    var rounds = 0
    var firstRounds = 0
    var firstDefects = 0
    var findings = 0
    var defects = 0
    /// Of its rounds a next round of the same series followed, those whose
    /// next one found a defect still.
    var followed = 0
    var foundMore = 0
    var items: [Int] = []
}

/// The analytics of a project's tracker (task 269): what review, the bar,
/// the gates, the offers and the times came to over a period and the one
/// before it, with rows over steps of time and the changes along it. Read
/// from the feeds alone; see task 269's `design.md`, part 3.
struct TrackerAnalytics: Equatable, Sendable {
    let from: Date?
    let to: Date
    /// The start of the period before, of as long; nil for all time.
    let before: Date?
    let step: TrackerAnalyticsStep
    let figures: TrackerAnalyticsFigures
    let previous: TrackerAnalyticsFigures?
    /// The offers waiting for the owner's decision now, of any time.
    let openOffers: TrackerAnalyticsCount
    let rows: [TrackerAnalyticsRow]
    let changes: [TrackerAnalyticsChange]
    let reviewers: [TrackerAnalyticsReviewer]
    /// The gates the owner looks at the work at, in the cycle's order.
    let gates: [String]
    /// Some result handed a bar: the bar's block has something to show.
    let barKnown: Bool
    /// The returns to each stage and the changes asked at it, of all time,
    /// of tasks not dropped: what a rule's «returns after» counts by.
    let returns: [String: [TrackerStageReturnTime]]

    /// The most steps a row has.
    static let mostSteps = 120

    static func count(
        _ items: [TrackerAnalyticsItem], cycle: TrackerCycle?, rules: [TrackerAnalyticsRule] = [],
        period: TrackerAnalyticsPeriod, now: Date, zone: TimeZone
    ) -> TrackerAnalytics {
        let facts = items.map { Facts($0, cycle: cycle, zone: zone) }
        let gates = watchedGates(cycle)
        let from: Date?
        switch period {
        case let .days(days): from = now.addingTimeInterval(-Double(days) * 86_400)
        case .all: from = nil
        case let .since(date): from = date
        }
        let before = from.map { $0.addingTimeInterval(-now.timeIntervalSince($0)) }
        let earliest = facts.compactMap(\.first).min()
        let span = now.timeIntervalSince(from ?? earliest ?? now)
        // All time goes by weeks at the least: its span is not chosen.
        let step = from == nil && span <= 7 * 86_400 ? .week : TrackerAnalyticsStep.of(span: span)
        // The period goes to now and takes what happened this very moment;
        // the one before ends where it begins.
        let figures = Self.figures(facts, from: from, to: now, gates: gates, through: true)
        let previous = before.map { Self.figures(facts, from: $0, to: from ?? now, gates: gates) }
        var steps = Int((max(span, 1) / step.seconds).rounded(.up))
        steps = min(max(steps, 1), mostSteps)
        let starts = (0..<steps).map { now.addingTimeInterval(-Double(steps - $0) * step.seconds) }
        let buckets = starts.enumerated().map { place, start in
            (
                start,
                Self.figures(
                    facts, from: start, to: start.addingTimeInterval(step.seconds), gates: gates,
                    through: place == starts.count - 1)
            )
        }
        let open = facts.flatMap { fact in
            fact.offers.filter { $0.decision == nil }.map { _ in fact.number }
        }
        return TrackerAnalytics(
            from: from, to: now, before: before, step: step, figures: figures, previous: previous,
            openOffers: TrackerAnalyticsCount(count: open.count, items: Array(Set(open)).sorted(by: >)),
            rows: rows(buckets, gates: gates), changes: changes(facts, rules: rules),
            reviewers: reviewers(facts, from: from, to: now), gates: gates,
            barKnown: facts.contains { $0.results.contains { !$0.result.bar.isEmpty } },
            returns: returns(facts))
    }

    /// The gates after the cycle's first required stage without a gate.
    static func watchedGates(_ cycle: TrackerCycle?) -> [String] {
        guard let stages = cycle?.stages,
            let first = stages.firstIndex(where: { !$0.gate && !$0.optional })
        else { return [] }
        return stages[(first + 1)...].filter(\.gate).map(\.id)
    }

    // MARK: Facts of an item

    /// A result as the series reads it: its moment, its series and its
    /// round in the series, from 1.
    struct Result: Equatable, Sendable {
        let result: TrackerReviewResult
        let at: Date
        let series: Int
        let nth: Int

        var defects: Int { result.findings.filter { $0.verdict == .defect }.count }

        var reviewer: String {
            [result.models.reviewer, result.models.effort].compactMap { $0 }.joined(separator: " ")
        }
    }

    struct Offer: Equatable, Sendable {
        let offer: TrackerOffer
        var decision: TrackerOfferDecision?
        var decided: Date?
    }

    /// What an item's feed says, read once.
    struct Facts: Equatable, Sendable {
        let number: Int
        let type: TrackerTaskType?
        let isEpic: Bool
        let journey: TrackerStageJourney
        var results: [Result] = []
        var limited = false
        var taken: Date?
        var offers: [Offer] = []
        /// The moment of its first entry.
        var first: Date?

        init(_ item: TrackerAnalyticsItem, cycle: TrackerCycle?, zone: TimeZone) {
            number = item.number
            type = item.type
            isEpic = item.isEpic
            let order = item.order ?? cycle?.order
            journey = item.isEpic ? TrackerStageJourney() : TrackerStageJourney.read(item.entries, order: order, zone: zone)
            let asking = Set(cycle?.stages.filter(\.limits.findings).map(\.id) ?? [])
            // The series: the owner's Return, and a step back from a gate
            // after the first stage asking results, begin a new one.
            let review = order?.firstIndex { asking.contains($0) }
            let breakers: Set<String> = {
                guard let order, let review, let cycle else { return [] }
                return Set(order.enumerated().filter { place, key in
                    place > review && cycle.stage(key)?.gate == true
                }.map(\.element))
            }()
            var series = 0
            var inSeries = 0
            var stage: String?
            var latest: Date?
            for entry in item.entries {
                guard var at = TrackerFormat.moment(entry.at, zone: zone) else { continue }
                if let latest, at < latest { at = latest }
                latest = at
                if first == nil { first = at }
                guard entry.author == "note" else { continue }
                let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if let result = TrackerFormat.reviewResult(in: entry) {
                    if result.corrected, let last = results.last {
                        results[results.count - 1] = Result(result: result, at: last.at, series: last.series, nth: last.nth)
                    } else {
                        inSeries += 1
                        results.append(Result(result: result, at: at, series: series, nth: inSeries))
                    }
                } else if let offer = TrackerFormat.offer(in: entry) {
                    if !offers.contains(where: { $0.offer.number == offer.number }) {
                        offers.append(Offer(offer: offer))
                    }
                } else if let decision = TrackerFormat.offerDecision(in: entry) {
                    if let place = offers.firstIndex(where: { $0.offer.number == decision.offer }),
                        offers[place].decision == nil
                    {
                        offers[place].decision = decision
                        offers[place].decided = at
                    }
                } else if text.hasPrefix("taken by ") {
                    if taken == nil { taken = at }
                } else if let key = Self.between(text, "returned to stage ", " by owner") {
                    if inSeries > 0 { series += 1; inSeries = 0 }
                    stage = key
                } else if text.hasPrefix("stage "), let key = Self.entered(text) {
                    if let was = stage, breakers.contains(was), let order,
                        let from = order.firstIndex(of: was), let to = order.firstIndex(of: key), to < from,
                        inSeries > 0
                    {
                        series += 1
                        inSeries = 0
                    }
                    stage = key
                } else if text.hasPrefix("ready for review by "), let head = text.range(of: ": stage "),
                    let tail = text.range(of: " reached its limit of ", range: head.upperBound..<text.endIndex),
                    asking.contains(String(text[head.upperBound..<tail.lowerBound]))
                {
                    limited = true
                }
            }
        }

        /// The key of a `stage <key> by …` note of a step.
        static func entered(_ text: String) -> String? {
            guard text.hasPrefix("stage ") else { return nil }
            let rest = text.dropFirst("stage ".count)
            guard let space = rest.firstIndex(of: " "), rest[space...].hasPrefix(" by ") else { return nil }
            let key = String(rest[..<space])
            return TrackerStageRules.isKey(key) ? key : nil
        }

        static func between(_ text: String, _ head: String, _ tail: String) -> String? {
            guard text.hasPrefix(head) else { return nil }
            let rest = text.dropFirst(head.count)
            guard let end = rest.range(of: tail) else { return nil }
            let key = String(rest[..<end.lowerBound])
            return TrackerStageRules.isKey(key) ? key : nil
        }

        /// The longest series of results, in rounds.
        var longestSeries: Int {
            Dictionary(grouping: results, by: \.series).values.map(\.count).max() ?? 0
        }
    }

    // MARK: Figures of a period

    /// The figures of what happened from [from] (all before [to] when
    /// nil) to [to], [to] itself [through].
    static func figures(
        _ facts: [Facts], from: Date?, to: Date, gates: [String], through: Bool = false
    ) -> TrackerAnalyticsFigures {
        func within(_ date: Date?) -> Bool {
            guard let date else { return false }
            return (from.map { date >= $0 } ?? true) && (date < to || through && date == to)
        }
        var figures = TrackerAnalyticsFigures()
        figures.gates = gates.map { TrackerAnalyticsGate(stage: $0) }
        var bars: Set<String> = []
        var used: Set<String> = []
        var hours: [Double] = []
        var shares: [Double] = []
        for fact in facts {
            let number = fact.number
            // Offers, of epics and dropped tasks too, by their decision.
            for offer in fact.offers {
                guard let decision = offer.decision, within(offer.decided) else { continue }
                figures.offers[decision.state, default: TrackerAnalyticsCount()].add(number)
                if let advice = offer.offer.advice?.decision {
                    figures.advised.add(number, hit: advice == decision.state)
                }
                figures.decided.append(
                    TrackerAnalyticsOffer(
                        item: number, offer: offer.offer.number, title: offer.offer.title, decision: decision.state,
                        advice: offer.offer.advice?.decision))
            }
            guard !fact.isEpic else { continue }
            let journey = fact.journey
            // The bar and the rounds, of dropped tasks too, by the result.
            for result in fact.results where within(result.at) {
                let defects = result.defects
                if defects > 0 {
                    figures.defectsByRound[min(result.nth, 3), default: TrackerAnalyticsCount()].add(number, defects)
                }
                if result.nth == 1 { figures.firstRounds.add(number) }
                let bar = result.result.bar
                bars.formUnion(bar)
                for finding in result.result.findings {
                    figures.findings.append(
                        TrackerAnalyticsFinding(task: number, round: result.nth, at: result.at, finding: finding))
                    figures.byVerdict[finding.verdict, default: TrackerAnalyticsCount()].add(number)
                    if let rule = finding.rule {
                        used.insert(rule)
                        figures.byRule[rule, default: [:]][finding.verdict, default: 0] += 1
                    }
                    if !bar.isEmpty {
                        figures.withBar += 1
                        if finding.rule == nil { figures.silent.add(number) }
                    }
                }
            }
            // The words before a return, on every stage, by the return.
            for stage in Set(journey.returns.map(\.to) + journey.reworks.map(\.to)).sorted() {
                for (back, nth) in journey.returnsAndReworks(to: stage) where within(back.at) {
                    let words = back.words.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    guard !words.isEmpty, !journey.dropped else { continue }
                    figures.words.append(
                        TrackerAnalyticsWords(
                            stage: stage, task: number, at: back.at, nth: nth, stamp: back.stamp, from: back.from,
                            rework: back.from == back.to && !back.byOwner, words: words.joined(separator: "\n\n")))
                }
            }
            guard !journey.dropped else { continue }
            // What reached the owner, by the end of each wait.
            for place in figures.gates.indices {
                let gate = figures.gates[place].stage
                let visits = journey.visits.filter { $0.stage == gate }
                for visit in visits {
                    for wait in visit.waits where within(wait.to) {
                        figures.gates[place].handed.add(number)
                    }
                }
                // Decided as the stage figures decided it: passed by the
                // owner, changed there, left back or come to again; at the
                // first handing over when passed once by the owner with no
                // change asked. A gate a change to auto let go nobody judged.
                if let visit = visits.first, visit.passed != .auto {
                    let reworked = journey.reworks.contains { $0.to == gate }
                    let byOwner = visit.passed?.byOwner == true
                    let decided =
                        visits.count > 1 || byOwner || reworked || journey.returns.contains { $0.from == gate }
                    if decided, within(visit.waits.first?.to ?? visit.left) {
                        figures.gates[place].firstTime.add(
                            number, hit: visits.count == 1 && byOwner && visit.handovers <= 1 && !reworked)
                    }
                }
                for back in journey.reworks where back.to == gate && within(back.at) {
                    figures.gates[place].reworks.add(number)
                }
                for back in journey.returns where back.from == gate && within(back.at) {
                    figures.gates[place].returns.add(number)
                }
            }
            // Review and times, by the close.
            guard let done = journey.done, within(done) else { continue }
            figures.closedAll.add(number)
            if let type = fact.type { figures.closed[type, default: TrackerAnalyticsCount()].add(number) }
            if !fact.results.isEmpty {
                figures.reviewed.add(number)
                figures.byRounds[min(fact.longestSeries, 3), default: TrackerAnalyticsCount()].add(number)
                if fact.limited { figures.limited.add(number) }
            }
            if let taken = fact.taken, done > taken {
                let span = done.timeIntervalSince(taken)
                hours.append(span / 3_600)
                let waited = journey.visits.reduce(0.0) { $0 + $1.waited }
                shares.append(min(1, waited / span))
            }
        }
        figures.unused = bars.subtracting(used).sorted()
        figures.hours = median(hours)
        figures.waitShare = median(shares)
        figures.timed = hours.count
        figures.words.sort { ($0.at, $0.task, $0.nth) > ($1.at, $1.task, $1.nth) }
        figures.decided.sort { ($0.item, $0.offer) > ($1.item, $1.offer) }
        return figures
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }

    static func returns(_ facts: [Facts]) -> [String: [TrackerStageReturnTime]] {
        var by: [String: [TrackerStageReturnTime]] = [:]
        for fact in facts where !fact.isEpic && !fact.journey.dropped {
            let journey = fact.journey
            for stage in Set(journey.returns.map(\.to) + journey.reworks.map(\.to)) {
                for (back, nth) in journey.returnsAndReworks(to: stage) {
                    by[stage, default: []].append(
                        TrackerStageReturnTime(task: fact.number, at: back.at, nth: nth, stamp: back.stamp))
                }
            }
        }
        return by
    }

    // MARK: Rows

    /// The keys of the rows, in order; one row of first acceptance per
    /// gate the owner looks at follows `bar_silent`.
    static func rowKeys(gates: [String]) -> [String] {
        ["first_pass", "first_defects", "defect_share", "bar_silent"] + gates.map { "gate_first:" + $0 }
            + ["advised", "hours"]
    }

    static func rows(_ buckets: [(Date, TrackerAnalyticsFigures)], gates: [String]) -> [TrackerAnalyticsRow] {
        rowKeys(gates: gates).map { key in
            TrackerAnalyticsRow(
                key: key,
                points: buckets.map { start, figures in point(key, start: start, figures) })
        }
    }

    static func point(_ key: String, start: Date, _ figures: TrackerAnalyticsFigures) -> TrackerAnalyticsPoint {
        func share(_ hits: Int, _ cases: Int, _ items: [Int]) -> TrackerAnalyticsPoint {
            TrackerAnalyticsPoint(
                start: start, value: cases == 0 ? nil : Double(hits) / Double(cases), hits: hits, cases: cases,
                items: items.sorted(by: >))
        }
        switch key {
        case "first_pass":
            return share(figures.byRounds[1]?.count ?? 0, figures.reviewed.count, figures.reviewed.items)
        case "first_defects":
            return share(
                figures.defectsByRound[1]?.count ?? 0, figures.firstRounds.count, figures.firstRounds.items)
        case "defect_share":
            return share(
                figures.byVerdict[.defect]?.count ?? 0, figures.findings.count,
                Array(Set(figures.findings.map(\.task))))
        case "bar_silent":
            return share(figures.silent.count, figures.withBar, Array(Set(figures.findings.map(\.task))))
        case "advised":
            return share(figures.advised.hits, figures.advised.cases, figures.advised.items)
        case "hours":
            return TrackerAnalyticsPoint(
                start: start, value: figures.hours, hits: 0, cases: figures.timed,
                items: figures.closedAll.items.sorted(by: >))
        default:
            let gate = key.hasPrefix("gate_first:") ? String(key.dropFirst("gate_first:".count)) : ""
            let figures = figures.gates.first { $0.stage == gate }?.firstTime ?? TrackerAnalyticsShare()
            return share(figures.hits, figures.cases, figures.items)
        }
    }

    // MARK: Changes

    /// Results with another model three running (a one-off stand-in makes
    /// none), rules by the moment they were added, points new to the bar.
    static func changes(_ facts: [Facts], rules: [TrackerAnalyticsRule]) -> [TrackerAnalyticsChange] {
        let results = facts.flatMap { fact in fact.results.map { (task: fact.number, result: $0) } }
            .sorted { ($0.result.at, $0.task) < ($1.result.at, $1.task) }
        var changes: [TrackerAnalyticsChange] = []
        let tracks: [(TrackerAnalyticsChange.Kind, (Result) -> String?)] = [
            (.reviewer, { $0.reviewer }),
            (.judge, { $0.result.models.judge }),
            (.author, { $0.result.models.author }),
        ]
        for (kind, value) in tracks {
            let seen = results.compactMap { task, result in value(result).map { (task, result.at, $0) } }
            var current: String?
            var place = 0
            while place < seen.count {
                let (task, at, model) = seen[place]
                guard let was = current else {
                    current = model
                    place += 1
                    continue
                }
                if model != was, place + 2 < seen.count, seen[place + 1].2 == model, seen[place + 2].2 == model {
                    changes.append(TrackerAnalyticsChange(kind: kind, at: at, task: task, what: model, was: was))
                    current = model
                }
                place += 1
            }
        }
        for rule in rules {
            changes.append(
                TrackerAnalyticsChange(kind: .rule, at: rule.added, task: nil, what: rule.text, stage: rule.stage))
        }
        var points: Set<String> = []
        for (task, result) in results where !result.result.bar.isEmpty {
            let new = result.result.bar.filter { !points.contains($0) }
            if !points.isEmpty, !new.isEmpty {
                changes.append(
                    TrackerAnalyticsChange(kind: .bar, at: result.at, task: task, what: new.joined(separator: " ")))
            }
            points.formUnion(result.result.bar)
        }
        return changes.sorted { ($0.at, $0.kind.rawValue) < ($1.at, $1.kind.rawValue) }
    }

    // MARK: Reviewers

    /// The period's results by the reviewer's model and effort, the most
    /// rounds first.
    static func reviewers(_ facts: [Facts], from: Date?, to: Date) -> [TrackerAnalyticsReviewer] {
        var by: [String: TrackerAnalyticsReviewer] = [:]
        for fact in facts where !fact.isEpic {
            for (place, result) in fact.results.enumerated() {
                guard (from.map { result.at >= $0 } ?? true), result.at <= to else { continue }
                var reviewer = by[result.reviewer] ?? TrackerAnalyticsReviewer(model: result.reviewer)
                reviewer.rounds += 1
                reviewer.findings += result.result.findings.count
                reviewer.defects += result.defects
                if result.nth == 1 {
                    reviewer.firstRounds += 1
                    reviewer.firstDefects += result.defects
                }
                if place + 1 < fact.results.count, fact.results[place + 1].series == result.series {
                    reviewer.followed += 1
                    if fact.results[place + 1].defects > 0 { reviewer.foundMore += 1 }
                }
                if !reviewer.items.contains(fact.number) { reviewer.items.append(fact.number) }
                by[result.reviewer] = reviewer
            }
        }
        return by.values.sorted { ($0.rounds, $1.model) > ($1.rounds, $0.model) }
    }
}
