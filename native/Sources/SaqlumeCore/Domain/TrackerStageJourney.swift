import Foundation

/// How a wait for the owner ended: their word in the feed, an acceptance
/// (pressed, on their words or by a change to auto), the handing over
/// withdrawn, withdrawn for the owner's asking to change the work there
/// (`rework`, task 269), the task sent back, or the task closed or let go.
/// `answered` is the owner's answer to a stop at a stage's limit: one more
/// round, more time, the stage counted anew, the session let go on (task
/// 322; before it such a wait ran on to the session's next step).
enum TrackerWaitEnd: String, Equatable, Sendable {
    case word, accepted, withdrawn, rework, returned, closed, answered
}

/// One wait for the owner: from a handing over to its end; open while the
/// task still waits.
struct TrackerStageWait: Equatable, Sendable {
    let from: Date
    var to: Date?
    var end: TrackerWaitEnd?
    /// The session withdrew this handing over with no change asked, though
    /// the owner's words had ended the wait before: the next handing goes
    /// on with it (task 269's design; review of task 269, round 2,
    /// finding 3).
    var withdrawn = false
}

/// How a gate was passed: the owner's Accept stage, their words a session
/// quoted, the owner closing the task on its last stage (or its epic), or a
/// change to auto.
enum TrackerGatePass: String, Equatable, Sendable {
    case pressed, words, closed, auto

    /// The owner passed it: by a press, their words or a close; a change to
    /// auto lets it go unseen.
    var byOwner: Bool { self != .auto }
}

/// Something the feed says at a moment: an outcome of a stage, a file put
/// (task 322).
struct TrackerStageSaid: Equatable, Sendable {
    let at: Date
    /// Its time as the feed writes it.
    let stamp: String
    let text: String
}

/// A round of review of a stay (task 322): the result `post_review` handed,
/// a corrected one standing in for it, or a round that was none, with why.
struct TrackerVisitRound: Equatable, Sendable {
    var at: Date
    var stamp: String
    var result: TrackerReviewResult?
    var noRound: String?
}

/// One stay of a task on a stage: from entering it to leaving it (none
/// while the task is still on it), with the handings over and waits in it.
struct TrackerStageVisit: Equatable, Sendable {
    let stage: String
    let entered: Date
    var left: Date?
    var handovers = 0
    var waits: [TrackerStageWait] = []
    var passed: TrackerGatePass?
    /// The time it spent closed: a task closed on it and reopened goes on
    /// with the same stay (codex review of task 102, finding 2).
    var away: TimeInterval = 0
    /// What the session said was done on it, in order (task 322).
    var outcomes: [TrackerStageSaid] = []
    /// The files put while it lasted, by name (task 322).
    var files: [TrackerStageSaid] = []
    /// Its rounds of review, by the stage each names (task 322).
    var rounds: [TrackerVisitRound] = []
    /// The step back that began it, when one did (task 322).
    var cameBack: TrackerStageReturn?
    /// The changes the owner asked for at it (task 322).
    var reworks: [TrackerStageReturn] = []

    /// The time spent waiting for the owner, of the waits that ended.
    var waited: TimeInterval {
        waits.reduce(0) { sum, wait in sum + (wait.to.map { $0.timeIntervalSince(wait.from) } ?? 0) }
    }
}

/// A step back: to a stage before the one the task was on in its cycle, or
/// the owner's Return. `words` are the owner's entries since the last
/// handing over on the stage it left (or since it entered it): what they
/// sent it back for.
struct TrackerStageReturn: Equatable, Sendable {
    let to: String
    let from: String?
    /// The moment its time names; one written without its offset is taken
    /// no earlier than the entry before it.
    let at: Date
    /// Its time as the feed writes it, which names it in a workflow file's
    /// marks (task 163).
    var stamp = ""
    let byOwner: Bool
    let words: [String]
}

/// A return to a stage, or a change asked at it: its task, its time, and
/// its number among the task's returns to the stage in that minute (task
/// 163).
struct TrackerStageReturnTime: Equatable, Sendable {
    let task: Int
    let at: Date
    let nth: Int
    /// Its time as the feed writes it, which a rule's marks name it by.
    var stamp = ""
}

/// A task's way through the stages of its cycle, read from its feed: the
/// notes the desk writes (`agentStage`, `acceptStage`, `returnToStage`,
/// `setTaskStatus`, `setMode`) and the owner's entries. Minutes are all the
/// feed keeps; its times are read in [zone]. See «Путь задачи по этапам» of
/// `docs/records/2026-12-05-stage-stats-design.md`.
struct TrackerStageJourney: Equatable, Sendable {
    var visits: [TrackerStageVisit] = []
    var returns: [TrackerStageReturn] = []
    /// The changes the owner asked for at a gate the task waited at, made
    /// there (`review withdrawn for rework by`, task 269): a return to the
    /// stage from itself, apart from [returns], which read as before.
    var reworks: [TrackerStageReturn] = []
    /// The stages passed over, each with its reason.
    var skipped: [String: String] = [:]
    /// When it was closed done; nil while it is not.
    var done: Date?
    var dropped = false
    /// The time of its last stage event: what the newest tasks are by.
    var lastEvent: Date?

    /// The returns to [stage] in order, each with its number among the
    /// returns to it at the same time, from 1: a feed kept no seconds before
    /// task 164, so this is what tells two of one minute apart (task 163).
    /// Of one time by the moment, not by how it is written: two zones'
    /// spellings of a minute are one (review of task 163, finding 1).
    func returns(to stage: String) -> [(back: TrackerStageReturn, nth: Int)] {
        var counted: [Date: Int] = [:]
        return returns.filter { $0.to == stage }.map { back in
            counted[back.at, default: 0] += 1
            return (back, counted[back.at] ?? 1)
        }
    }

    /// The returns to [stage] and then its reworks, numbered as
    /// `returns(to:)` numbers them: a rework goes after the returns of its
    /// minute, so a rule's marks name the returns they named before (task
    /// 269).
    func returnsAndReworks(to stage: String) -> [(back: TrackerStageReturn, nth: Int)] {
        var list = returns(to: stage)
        var counted: [Date: Int] = [:]
        for (back, nth) in list { counted[back.at] = max(counted[back.at] ?? 0, nth) }
        for back in reworks where back.to == stage {
            counted[back.at, default: 0] += 1
            list.append((back, counted[back.at] ?? 1))
        }
        return list
    }

    /// The stage it is on, still under way.
    var current: TrackerStageVisit? {
        guard let last = visits.last, last.left == nil else { return nil }
        return last
    }

    /// Reads [entries] against [cycle], whose order tells a step back from
    /// one forward; without a cycle no step is a return but the owner's. The
    /// whole cycle's order, a variant's too: a step from a stage the task's
    /// type has since left out is still a step back (review of task 104).
    static func read(_ entries: [TrackerEntry], cycle: TrackerCycle?, zone: TimeZone) -> TrackerStageJourney {
        read(entries, order: cycle?.order, zone: zone)
    }

    /// Reads [entries] against the keys of the task's own cycle in [order]:
    /// an archived task's is the one it went by, which its archive row keeps,
    /// as the workflow may have put its stages in another order since.
    static func read(_ entries: [TrackerEntry], order: [String]?, zone: TimeZone) -> TrackerStageJourney {
        var reader = Reader(order: order, zone: zone)
        for entry in entries { reader.take(entry) }
        return reader.journey
    }

    /// The journey of epic [epic] from its feed (task 322): its handing over
    /// at a gate is `at gate <g> by …`. Of the owner's entries, with the
    /// feed's [addressed] the lines the epic's gate reads as said to it
    /// (`TrackerDesk.gateAcceptance`): a line naming the epic, or naming
    /// none in an entry said to the epic; an entry with none of them is not
    /// the epic's (codex review of task 322, finding 12). Without it, those
    /// that name no other item.
    static func readEpic(
        _ entries: [TrackerEntry], epic: Int, order: [String]?, zone: TimeZone, addressed: [Int: Int]? = nil,
        by names: TrackerMentions
    ) -> TrackerStageJourney {
        var reader = Reader(order: order, zone: zone, epic: epic, names: names)
        // The lines chosen as the gate reads them are the epic's: a number
        // left in them (`C#12` in code, a line naming the epic and a task)
        // does not drop them again (codex review of task 322, round 2).
        reader.chosen = addressed != nil
        for (place, entry) in entries.enumerated() {
            guard let addressed, entry.author == "owner" else {
                reader.take(entry)
                continue
            }
            let words = TrackerFormat.withoutPictures(TrackerDesk.ownWords(entry.text))
            let unnamed = addressed[place] == epic
            let lines = TrackerDesk.ownersLines(words, by: names).filter { $0.isSaid(to: epic, unnamed: unnamed) }
            guard lines.contains(where: { !$0.blank }) else { continue }
            reader.take(TrackerEntry(at: entry.at, author: entry.author, text: lines.map(\.text).joined(separator: "\n")))
        }
        return reader.journey
    }

    private struct Reader {
        let order: [String]?
        let zone: TimeZone
        /// The epic's number when the feed is an epic's.
        var epic: Int?
        /// Which tasks the owner's words name.
        let names: TrackerMentions
        /// Whether the owner's entries of an epic's feed come as the lines
        /// said to it (`readEpic` with the feed's addressing).
        var chosen = false
        var journey = TrackerStageJourney()
        /// The owner's entries since the last handing over, or since the
        /// stage was entered.
        var words: [String] = []
        /// The latest time read: a time before it (the hour a clock change
        /// in autumn repeats) is read as it, so no span comes out negative
        /// (codex review of task 102, finding 13).
        var latest: Date?
        /// The time of the entry being read, as the feed writes it.
        var stamp = ""
        /// The moment of the entry being read for a return: the one its
        /// offset names, while a time without one, read in [zone], is taken
        /// no earlier than the one before it. An older entry read in a zone
        /// it was not written in moves no time that says its offset (review
        /// of task 163, finding 2).
        var moment = Date.distantPast

        init(order: [String]?, zone: TimeZone, epic: Int? = nil, names: TrackerMentions = .bare) {
            self.order = order
            self.zone = zone
            self.epic = epic
            self.names = names
        }

        mutating func take(_ entry: TrackerEntry) {
            guard let own = TrackerStageJourney.time(entry.at, zone: zone) else { return }
            var at = own
            if let latest, at < latest { at = latest }
            latest = at
            stamp = entry.at
            moment = TrackerFormat.hasOffset(entry.at) ? own : at
            if entry.author == "owner" {
                let said = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if let epic, !chosen, Self.namesAnother(said, than: epic, by: names) { return }
                if !said.isEmpty { words.append(said) }
                endWait(at, .word)
                return
            }
            guard entry.author == "note" else { return }
            let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
            // What a stay was (task 322): the outcome of a stage, a file put,
            // a round of review; none of them a step.
            if let said = TrackerFormat.outcome(in: entry) {
                if let place = journey.visits.lastIndex(where: { $0.stage == said.stage }) {
                    journey.visits[place].outcomes.append(TrackerStageSaid(at: at, stamp: stamp, text: said.text))
                }
                return
            }
            if let result = TrackerFormat.reviewResult(in: entry) {
                round(TrackerVisitRound(at: at, stamp: stamp, result: result), stage: result.stage)
                return
            }
            if let none = TrackerFormat.noRound(in: entry) {
                round(TrackerVisitRound(at: at, stamp: stamp, noRound: none.reason), stage: none.stage)
                return
            }
            if let name = Self.between(text: text, "file ", " by "), !journey.visits.isEmpty {
                journey.visits[journey.visits.count - 1].files.append(TrackerStageSaid(at: at, stamp: stamp, text: name))
                return
            }
            // `stage <key>` and what follows the key: the key is read first,
            // so a reason or a quote saying "skipped by" is no skip (codex
            // review of task 102, finding 12).
            if let rest = Self.after(text, "stage "), let space = rest.firstIndex(of: " "),
                TrackerStageRules.isKey(String(rest[..<space]))
            {
                let key = String(rest[..<space])
                let tail = String(rest[space...])
                if let reason = Self.after(tail, " skipped by ")
                    ?? Self.after(tail, " skipped as accepted before by ")
                {
                    let why = reason.split(separator: ":", maxSplits: 1).dropFirst().first
                    journey.skipped[key] = why.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
                    journey.lastEvent = at
                } else if tail == " accepted by owner" {
                    pass(key, at: at, how: .pressed)
                } else if tail.hasPrefix(" accepted by ") {
                    pass(key, at: at, how: .words)
                } else if tail.hasPrefix(" by ") {
                    enter(key, at: at, byOwner: false)
                } else if tail.range(of: Self.ownersAnswer, options: .regularExpression) != nil, tail.contains(" by owner") {
                    // The owner's answer to a stop at the stage's limit
                    // (task 322): the wait for it is over.
                    endWait(at, .answered)
                }
                // The stage's time running out (`time limit … reached`)
                // begins no wait: the session finishes what runs and may
                // go on to the next stage without the owner; their Stop
                // does (codex review of task 322, round 2, finding 1).
            } else if let key = Self.between(text, "gate ", " passed: mode auto") {
                pass(key, at: at, how: .auto)
            } else if let key = Self.between(text, "returned to stage ", " by owner") {
                enter(key, at: at, byOwner: true)
            } else if text.hasPrefix("ready for review by ") {
                handOver(at)
            } else if TrackerDesk.isStaleHandover(entry) {
                // The owner's answer made the handing over stale (task 435):
                // the session is at work on it again.
                endWait(at, .word)
            } else if text.hasPrefix("stopped at the stage limit by owner") {
                // The owner's Stop at the stage's time (`ownersStopNote`):
                // the task waits for their word on review.
                waitFrom(at)
            } else if epic != nil, Self.between(text, "at gate ", " by ") != nil {
                // An epic's lead hands it over at a gate (task 322).
                handOver(at)
            } else if text.hasPrefix("review withdrawn by ") {
                if let last = journey.visits.indices.last, journey.visits[last].left == nil,
                    let wait = journey.visits[last].waits.indices.last
                {
                    journey.visits[last].waits[wait].withdrawn = true
                }
                endWait(at, .withdrawn)
            } else if text.hasPrefix("review withdrawn for rework by ") {
                rework(at)
            } else if text == "released by owner" {
                // The owner's release of a session leaves its task on review
                // (`TrackerDesk.letGo(epic:)`): the wait goes on (codex
                // review of task 102, finding 4).
            } else if text.hasPrefix("released by ") {
                endWait(at, .withdrawn)
            } else if text.hasPrefix(TrackerDesk.waitsNote) {
                // Handed over, then set to wait on other tasks: it waits for
                // them now, not for the owner, and is handed over again once
                // it goes on (task 668).
                endWait(at, .withdrawn)
            } else if text.hasPrefix("deferred by ") {
                endWait(at, .closed)
                journey.lastEvent = at
            } else if text.hasPrefix("done by ") {
                // Closing on the owner's words passes the last stage by them.
                if text.contains(" on the owner's word: "), let key = journey.current?.stage {
                    pass(key, at: at, how: .words)
                }
                close(at)
                journey.done = at
            } else if text == "closed by the owner" || text.hasPrefix("closed with epic ") {
                // The owner closing the task on its last stage passes it.
                if let key = journey.current?.stage, key == order?.last {
                    pass(key, at: at, how: .closed)
                }
                close(at)
                journey.done = at
            } else if text == "dropped by the owner" {
                close(at)
                journey.dropped = true
            } else if text == "reopened by the owner" {
                reopen(at)
            }
        }

        mutating func enter(_ key: String, at: Date, byOwner: Bool) {
            let from = journey.current?.stage
            // A session's step to the stage it is on is no new stay; the
            // owner's Return to it is (a stage done over).
            if !byOwner, from == key {
                journey.lastEvent = at
                return
            }
            let back: Bool
            if byOwner {
                back = true
            } else if let from, let order, let was = order.firstIndex(of: from), let now = order.firstIndex(of: key) {
                back = now < was
            } else {
                back = false
            }
            var cameBack: TrackerStageReturn?
            if back {
                let back = TrackerStageReturn(
                    to: key, from: from, at: moment, stamp: stamp, byOwner: byOwner, words: words)
                journey.returns.append(back)
                cameBack = back
            }
            endWait(at, back ? .returned : .withdrawn)
            leave(at)
            var visit = TrackerStageVisit(stage: key, entered: at)
            visit.cameBack = cameBack
            journey.visits.append(visit)
            words = []
            journey.lastEvent = at
        }

        /// The owner asked to change the work at the gate the task waits at,
        /// and the session took it up there (task 269): their words since
        /// the handing over are its reason, as a return's are.
        mutating func rework(_ at: Date) {
            guard let stage = journey.current?.stage else { return }
            let back = TrackerStageReturn(to: stage, from: stage, at: moment, stamp: stamp, byOwner: false, words: words)
            journey.reworks.append(back)
            journey.visits[journey.visits.count - 1].reworks.append(back)
            endWait(at, .rework)
            words = []
        }

        mutating func handOver(_ at: Date) {
            guard !journey.visits.isEmpty, journey.visits[journey.visits.count - 1].left == nil else { return }
            let last = journey.visits.count - 1
            journey.visits[last].handovers += 1
            if journey.visits[last].waits.last.map({ $0.to == nil }) != true {
                journey.visits[last].waits.append(TrackerStageWait(from: at))
            }
            words = []
            journey.lastEvent = at
        }

        /// A wait for the owner that no handover began: their Stop at the
        /// stage's time. One open goes on.
        mutating func waitFrom(_ at: Date) {
            guard let last = journey.visits.indices.last, journey.visits[last].left == nil else { return }
            if journey.visits[last].waits.last.map({ $0.to == nil }) != true {
                journey.visits[last].waits.append(TrackerStageWait(from: at))
            }
            journey.lastEvent = at
        }

        mutating func pass(_ key: String, at: Date, how: TrackerGatePass) {
            endWait(at, .accepted)
            // Words that came with an acceptance are no reason for a later
            // return (review of task 103, finding 10).
            words = []
            if let last = journey.visits.indices.last, journey.visits[last].stage == key,
                journey.visits[last].passed == nil
            {
                journey.visits[last].passed = how
            }
            journey.lastEvent = at
        }

        /// Ends the open wait, if one is: an event of its stage, which the
        /// newest tasks are taken by (codex review of task 102, finding 3).
        mutating func endWait(_ at: Date, _ end: TrackerWaitEnd) {
            guard let last = journey.visits.indices.last,
                let open = journey.visits[last].waits.indices.last,
                journey.visits[last].waits[open].to == nil
            else { return }
            journey.visits[last].waits[open].to = at
            journey.visits[last].waits[open].end = end
            journey.lastEvent = at
        }

        /// A closed task reopened goes on with the stay it closed on, the
        /// time closed left out; it is neither done nor dropped, and an
        /// acceptance does not outlive the close (`reopenHeader`).
        mutating func reopen(_ at: Date) {
            journey.done = nil
            journey.dropped = false
            journey.lastEvent = at
            guard let last = journey.visits.indices.last, let left = journey.visits[last].left else { return }
            journey.visits[last].away += at.timeIntervalSince(left)
            journey.visits[last].left = nil
            journey.visits[last].passed = nil
        }

        mutating func leave(_ at: Date) {
            guard let last = journey.visits.indices.last, journey.visits[last].left == nil else { return }
            journey.visits[last].left = at
        }

        mutating func close(_ at: Date) {
            endWait(at, .closed)
            leave(at)
            journey.lastEvent = at
        }

        /// A round of stage [stage] (task 322) goes to the last stay on it
        /// up to now: a session may hand it after stepping back. A corrected
        /// result stands in for the last round of its number on the stage.
        mutating func round(_ round: TrackerVisitRound, stage: String) {
            if let result = round.result, result.corrected {
                // By the brief first, in every stay: a round's number comes
                // again after a return (task 390).
                let named: (TrackerReviewResult) -> Bool = { result.brief != nil && $0.brief == result.brief }
                for told in [named, { $0.round == result.round }] {
                    for place in journey.visits.indices.reversed() where journey.visits[place].stage == stage {
                        if let held = journey.visits[place].rounds.lastIndex(where: { $0.result.map(told) ?? false }) {
                            journey.visits[place].rounds[held] = round
                            return
                        }
                    }
                }
            }
            guard let place = journey.visits.lastIndex(where: { $0.stage == stage }) else { return }
            journey.visits[place].rounds.append(round)
        }

        /// The owner's answers to a stop at a stage's limit, as their notes
        /// write them after the stage's key (`TrackerDesk.answerStop`).
        static let ownersAnswer = "^ (?:\(TrackerGoOn.pattern)|limits anew)"

        /// Whether the owner's [words] in epic [epic]'s feed name another
        /// item, of this project or of another: they are for that one.
        static func namesAnother(_ words: String, than epic: Int, by names: TrackerMentions) -> Bool {
            names.mentions(in: words).contains { $0.owner != .own || $0.number != epic }
        }

        /// The text between [head] and [tail] in [text], whatever it is.
        static func between(text: String, _ head: String, _ tail: String) -> String? {
            guard let rest = after(text, head), let end = rest.range(of: tail) else { return nil }
            let name = String(rest[..<end.lowerBound])
            return name.isEmpty || name.contains(" ") ? nil : name
        }

        static func after(_ text: String, _ head: String) -> Substring? {
            text.hasPrefix(head) ? text.dropFirst(head.count) : nil
        }

        /// The text between [head] at the start and [tail], at its first
        /// place after the head; nil when the text does not start so or the
        /// key between is no stage key.
        static func between(_ text: String, _ head: String, _ tail: String) -> String? {
            guard let rest = after(text, head), let end = rest.range(of: tail) else { return nil }
            let key = String(rest[..<end.lowerBound])
            return TrackerStageRules.isKey(key) ? key : nil
        }
    }

    /// The time of a feed heading, `YYYY-MM-DD HH:MM[:SS]` with its offset
    /// or, written before task 163, in [zone]; nil for a day no calendar has
    /// (February 31 is no March 3).
    static func time(_ at: String, zone: TimeZone) -> Date? {
        TrackerFormat.moment(at, zone: zone)
    }
}
