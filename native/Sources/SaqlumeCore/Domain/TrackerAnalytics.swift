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
    /// The gates of the cycle it went by: an archived one's as its row
    /// keeps them; nil reads them from the workflow now.
    var gates: Set<String>? = nil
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
    /// The results handed, of tasks not dropped: a clean later round is
    /// review too (review of task 269, round 3, finding 3).
    var results = TrackerAnalyticsCount()
    var firstRounds = TrackerAnalyticsCount()
    // The bar: findings by verdict and by point, the findings it said
    // nothing of where it was known, the points of the bars handed that
    // caught nothing.
    var findings: [TrackerAnalyticsFinding] = []
    var byVerdict: [TrackerFindingVerdict: TrackerAnalyticsCount] = [:]
    var byRule: [String: [TrackerFindingVerdict: Int]] = [:]
    /// The tasks behind each count of [byRule].
    var ruleItems: [String: [TrackerFindingVerdict: TrackerAnalyticsCount]] = [:]
    var silent = TrackerAnalyticsCount()
    var withBar = 0
    /// The tasks of the [withBar] findings.
    var withBarItems: [Int] = []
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
    /// Closed done with no type said, nor in its row nor in its header.
    var untyped = TrackerAnalyticsCount()
    var hours: Double?
    var waitShare: Double?
    /// The tasks the two medians are of: closed done with a take before.
    var timed = TrackerAnalyticsCount()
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
    /// The tasks behind its first rounds, its findings and its rounds a
    /// next one followed (review of task 269, round 2, finding 8).
    var firstItems: [Int] = []
    var findingItems: [Int] = []
    var followedItems: [Int] = []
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
    /// The reviewers of the period before; nil for all time (review of
    /// task 269, round 3, finding 4).
    var previousReviewers: [TrackerAnalyticsReviewer]? = nil
    /// The gates the owner looks at the work at, in the cycle's order.
    let gates: [String]
    /// Some result handed a bar: the bar's block has something to show.
    let barKnown: Bool
    /// The first result that handed a bar: a finding of no point from it
    /// on is one the bar said nothing of.
    let barSince: Date?
    /// The returns to each stage and the changes asked at it, of all time,
    /// of tasks not dropped: what a rule's «returns after» counts by.
    let returns: [String: [TrackerStageReturnTime]]

    /// The most steps a row has.
    static let mostSteps = 120

    static func count(
        _ items: [TrackerAnalyticsItem], cycle: TrackerCycle?, gates watched: [String]? = nil,
        rules: [TrackerAnalyticsRule] = [], period: TrackerAnalyticsPeriod, now: Date, zone: TimeZone
    ) -> TrackerAnalytics {
        let facts = items.map { Facts($0, cycle: cycle, zone: zone) }
        // The gates watched: [watched] when given, those of the analytics
        // of every type (review of task 424, round 1, finding 6), else
        // [cycle]'s.
        let gates = watched ?? watchedGates(cycle)
        // A finding is one the bar said nothing of from the first result
        // that handed a bar on: a result handing none still had it.
        let barSince = facts.flatMap { $0.results.filter { !$0.result.bar.isEmpty }.map(\.at) }.min()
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
        let figures = Self.figures(facts, from: from, to: now, gates: gates, barSince: barSince, through: true)
        let previous = before.map { Self.figures(facts, from: $0, to: from ?? now, gates: gates, barSince: barSince) }
        var steps = Int((max(span, 1) / step.seconds).rounded(.up))
        steps = min(max(steps, 1), mostSteps)
        // The first step is cut at the period's start: thirty days are
        // five weeks but the first, and nothing before the period counts.
        let starts = (0..<steps).map { place -> Date in
            let start = now.addingTimeInterval(-Double(steps - place) * step.seconds)
            return from.map { max($0, start) } ?? start
        }
        let buckets = starts.enumerated().map { place, start in
            (
                start,
                Self.figures(
                    facts, from: start,
                    to: now.addingTimeInterval(-Double(steps - place - 1) * step.seconds), gates: gates,
                    barSince: barSince, through: place == starts.count - 1)
            )
        }
        let open = facts.flatMap { fact in
            fact.offers.filter { $0.decision == nil }.map { _ in fact.number }
        }
        return TrackerAnalytics(
            from: from, to: now, before: before, step: step, figures: figures, previous: previous,
            openOffers: TrackerAnalyticsCount(count: open.count, items: Array(Set(open)).sorted(by: >)),
            rows: rows(buckets, gates: gates), changes: changes(facts, rules: rules),
            reviewers: reviewers(facts, from: from, to: now, through: true),
            previousReviewers: before.map { reviewers(facts, from: $0, to: from ?? now) }, gates: gates,
            barKnown: barSince != nil, barSince: barSince,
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
        /// The gates of the cycle it went by (`TrackerAnalyticsItem.gates`),
        /// nil when its item names none: the figures watch a gate only of
        /// the tasks it is one of (review of task 424, round 2, finding 3).
        let gates: Set<String>?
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
            gates = item.gates
            let order = item.order ?? cycle?.order
            journey = item.isEpic ? TrackerStageJourney() : TrackerStageJourney.read(item.entries, order: order, zone: zone)
            // The stages asking results: those the task's own results were
            // handed on, so a workflow changed since does not rewrite how a
            // closed task went (review of task 269, round 1, finding 8;
            // round 2, finding 5). With no result, nothing of review counts.
            let asking = Set(item.entries.compactMap { TrackerFormat.reviewResult(in: $0)?.stage })
            func isGate(_ key: String) -> Bool { item.gates?.contains(key) ?? (cycle?.stage(key)?.gate == true) }
            // The series: the owner's Return, and a step back from a gate
            // after the first stage asking results, begin a new one. The
            // design's results (task 390) come before the work there is to
            // review: they say nothing of its gates.
            let work = asking.subtracting([TrackerDesk.designStage])
            let review = order?.firstIndex { (work.isEmpty ? asking : work).contains($0) }
            let breakers: Set<String> = {
                guard let order, let review else { return [] }
                return Set(order.enumerated().filter { place, key in place > review && isGate(key) }.map(\.element))
            }()
            var series = 0
            // The rounds of each stage in the series: those of the design are
            // not of the code (codex review of task 390, round 1, finding
            // 15).
            var inSeries: [String: Int] = [:]
            var stage: String?
            var latest: Date?
            // The stages a result was handed on so far: a stage asks results
            // only past its first round closed by one, so a limit there with
            // none before it was met while the stage asked none, however the
            // workflow changed later (review of task 269, round 3, finding 2).
            var handedOn: Set<String> = []
            for entry in item.entries {
                guard var at = TrackerFormat.moment(entry.at, zone: zone) else { continue }
                if let latest, at < latest { at = latest }
                latest = at
                if first == nil { first = at }
                guard entry.author == "note" else { continue }
                let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if let result = TrackerFormat.reviewResult(in: entry) {
                    handedOn.insert(result.stage)
                    if result.corrected, let place = TrackerFormat.corrects(result, in: results.map(\.result)) {
                        let held = results[place]
                        results[place] = Result(result: result, at: held.at, series: held.series, nth: held.nth)
                    } else {
                        inSeries[result.stage, default: 0] += 1
                        results.append(
                            Result(result: result, at: at, series: series, nth: inSeries[result.stage] ?? 1))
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
                    if !inSeries.isEmpty { series += 1; inSeries = [:] }
                    stage = key
                } else if text.hasPrefix("stage "), let key = Self.entered(text) {
                    if let was = stage, breakers.contains(was), let order,
                        let from = order.firstIndex(of: was), let to = order.firstIndex(of: key), to < from,
                        !inSeries.isEmpty
                    {
                        series += 1
                        inSeries = [:]
                    }
                    stage = key
                } else if text.hasPrefix("ready for review by "), let head = text.range(of: ": stage "),
                    let tail = text.range(of: " reached its limit of ", range: head.upperBound..<text.endIndex),
                    handedOn.contains(String(text[head.upperBound..<tail.lowerBound]))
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

        /// The longest series of results of one stage, in rounds.
        var longestSeries: Int { results.map(\.nth).max() ?? 0 }

        /// The round after the one at [place] of the results: of its stage,
        /// in its series.
        func next(after place: Int) -> Result? {
            results[(place + 1)...].first { $0.result.stage == results[place].result.stage }
                .flatMap { $0.series == results[place].series ? $0 : nil }
        }
    }

    // MARK: Figures of a period

    /// The figures of what happened from [from] (all before [to] when
    /// nil) to [to], [to] itself [through].
    static func figures(
        _ facts: [Facts], from: Date?, to: Date, gates: [String], barSince: Date? = nil, through: Bool = false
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
            // The bar, of dropped tasks too, and the rounds, of tasks not
            // dropped, by the result.
            for result in fact.results where within(result.at) {
                let defects = result.defects
                if !journey.dropped {
                    figures.results.add(number)
                    if defects > 0 {
                        figures.defectsByRound[min(result.nth, 3), default: TrackerAnalyticsCount()].add(number, defects)
                    }
                    if result.nth == 1 { figures.firstRounds.add(number) }
                }
                let bar = result.result.bar
                let barKnown = !bar.isEmpty || barSince.map { result.at >= $0 } == true
                bars.formUnion(bar)
                for finding in result.result.findings {
                    figures.findings.append(
                        TrackerAnalyticsFinding(task: number, round: result.nth, at: result.at, finding: finding))
                    figures.byVerdict[finding.verdict, default: TrackerAnalyticsCount()].add(number)
                    if let rule = finding.rule {
                        used.insert(rule)
                        figures.byRule[rule, default: [:]][finding.verdict, default: 0] += 1
                        figures.ruleItems[rule, default: [:]][finding.verdict, default: TrackerAnalyticsCount()]
                            .add(number)
                    }
                    if barKnown {
                        figures.withBar += 1
                        if !figures.withBarItems.contains(number) { figures.withBarItems.append(number) }
                        if finding.rule == nil { figures.silent.add(number) }
                    }
                }
            }
            // The words before a return, on every stage, by the return.
            for stage in Set(journey.returns.map(\.to) + journey.reworks.map(\.to)).sorted() {
                for (back, nth) in journey.returnsAndReworks(to: stage) where within(back.at) {
                    let words = back.words.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty && !Self.onlyLetsShow($0) }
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
                // A stage of the key of another type's gate is no gate of
                // this task's: its steps back are no returns from a gate.
                if let own = fact.gates, !own.contains(gate) { continue }
                let visits = journey.visits.filter { $0.stage == gate }
                for visit in visits {
                    for wait in Self.handings(visit) where within(wait.to) {
                        figures.gates[place].handed.add(number)
                    }
                }
                // Decided as the stage figures decided it: passed by the
                // owner, changed there, left back or come to again; at the
                // first handing over when passed once by the owner with no
                // change asked; a withdrawal with none is no second handing. A gate a change to auto let go nobody judged.
                if let visit = visits.first, visit.passed != .auto {
                    let reworked = journey.reworks.contains { $0.to == gate }
                    let byOwner = visit.passed?.byOwner == true
                    let decided =
                        visits.count > 1 || byOwner || reworked || journey.returns.contains { $0.from == gate }
                    // Dated by the end of the first handing, as the
                    // handings are counted (review of task 269, round 2,
                    // finding 3).
                    if decided, within(Self.handings(visit).first?.to ?? visit.left) {
                        figures.gates[place].firstTime.add(
                            number, hit: visits.count == 1 && byOwner && Self.handings(visit).count <= 1 && !reworked)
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
            if let type = fact.type {
                figures.closed[type, default: TrackerAnalyticsCount()].add(number)
            } else {
                figures.untyped.add(number)
            }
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
                figures.timed.add(number)
            }
        }
        figures.unused = bars.subtracting(used).sorted()
        figures.hours = median(hours)
        figures.waitShare = median(shares)
        figures.words.sort { ($0.at, $0.task, $0.nth) > ($1.at, $1.task, $1.nth) }
        figures.decided.sort { ($0.item, $0.offer) > ($1.item, $1.offer) }
        return figures
    }

    /// The waits of [visit] that are handings over: one the session
    /// withdrew with no change asked goes on in the next (task 269's
    /// design; review of task 269, finding 7).
    static func handings(_ visit: TrackerStageVisit) -> [TrackerStageWait] {
        visit.waits.enumerated().filter { place, wait in
            !(wait.end == .withdrawn || wait.withdrawn) || place == visit.waits.count - 1
        }.map(\.element)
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
            return share(figures.silent.count, figures.withBar, figures.withBarItems)
        case "advised":
            return share(figures.advised.hits, figures.advised.cases, figures.advised.items)
        case "hours":
            return TrackerAnalyticsPoint(
                start: start, value: figures.hours, hits: 0, cases: figures.timed.count,
                items: figures.timed.sortedItems)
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
            // A result that names no model is in the run too: three running
            // are three results in a row, none of them without it.
            let seen = results.map { task, result in (task, result.at, value(result)) }
            var current: String?
            var place = 0
            while place < seen.count {
                guard let model = seen[place].2 else {
                    place += 1
                    continue
                }
                let (task, at) = (seen[place].0, seen[place].1)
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

    // MARK: The owner's words

    /// The words that let the session show its work, in each language the
    /// window speaks, and the words that may stand beside them.
    static let showWords: Set<String> = [
        "покажи", "покажите", "показывай", "показывайте", "показать", "show",
    ]
    static let showFiller: Set<String> = [
        "да", "давай", "ок", "окей", "и", "пожалуйста", "можно", "теперь", "yes", "ok", "okay", "and", "it",
        "me", "please", "go", "now",
    ]

    /// Whether the owner's entry [said] does no more than let the work be
    /// shown, as «показывай», «показывай #219», «да, покажи #209 и #219»:
    /// no reason of a change, so no words before a return (task 269, the
    /// owner's acceptance). An entry with a remark beside it stays whole.
    static func onlyLetsShow(_ said: String) -> Bool {
        var shows = false
        for word in said.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "#" }) {
            if word.first == "#", word.dropFirst().allSatisfy(\.isNumber), word.count > 1 { continue }
            if showWords.contains(String(word)) {
                shows = true
            } else if !showFiller.contains(String(word)) {
                return false
            }
        }
        return shows
    }

    // MARK: Reviewers

    /// The period's results by the reviewer's model and effort, the most
    /// rounds first.
    static func reviewers(
        _ facts: [Facts], from: Date?, to: Date, through: Bool = false
    ) -> [TrackerAnalyticsReviewer] {
        var by: [String: TrackerAnalyticsReviewer] = [:]
        // Of tasks not dropped, as review's numbers are (review of task 269,
        // round 2, finding 4).
        for fact in facts where !fact.isEpic && !fact.journey.dropped {
            for (place, result) in fact.results.enumerated() {
                guard (from.map { result.at >= $0 } ?? true), result.at < to || through && result.at == to
                else { continue }
                var reviewer = by[result.reviewer] ?? TrackerAnalyticsReviewer(model: result.reviewer)
                reviewer.rounds += 1
                reviewer.findings += result.result.findings.count
                reviewer.defects += result.defects
                func add(_ list: inout [Int]) { if !list.contains(fact.number) { list.append(fact.number) } }
                if result.nth == 1 {
                    reviewer.firstRounds += 1
                    reviewer.firstDefects += result.defects
                    add(&reviewer.firstItems)
                }
                if !result.result.findings.isEmpty { add(&reviewer.findingItems) }
                if let next = fact.next(after: place) {
                    reviewer.followed += 1
                    if next.defects > 0 { reviewer.foundMore += 1 }
                    add(&reviewer.followedItems)
                }
                if !reviewer.items.contains(fact.number) { reviewer.items.append(fact.number) }
                by[result.reviewer] = reviewer
            }
        }
        return by.values.sorted { ($0.rounds, $1.model) > ($1.rounds, $0.model) }
    }
}
