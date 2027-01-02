import Foundation

// A session defers a task of the tracker, puts a deferred one back into the
// plan (tasks 187 and 665) and lifts a task's wait on others (task 668), on
// what the owner's setting `agents.defer_tasks` asks. The owner's own presses
// go by `setStatus` alone.

/// Which way a session moves a task.
enum TrackerPlanMove: Equatable, Sendable {
    /// Out of the plan, for later.
    case putOff
    /// A deferred task back into the plan.
    case back
    /// A task that waits on others open again before they close.
    case lift

    /// How a refusal says that the task stays as it was.
    var refused: String {
        switch self {
        case .putOff: "is not deferred"
        case .back: "stays deferred"
        case .lift: "still waits"
        }
    }

    /// The button of the window that does the same, as a refusal names it.
    var button: String {
        switch self {
        case .putOff: "defer it"
        case .back: "put it back with Into the plan"
        case .lift: "lift it with Lift the wait"
        }
    }
}

/// What a session's move stands on, as the setting in force asks.
enum TrackerPlanGrounds: Equatable, Sendable {
    /// The session's own decision, and why.
    case itself(reason: String?)
    /// The owner's words in plain language: `quote` stands in a line of
    /// `heard`, the prompts the helper heard for this conversation, that
    /// names the task, or in their answer to a question of the tracker said
    /// to it.
    case word(quote: String?, heard: [TrackerHeardWords])
    /// A plain order typed into the session's console ([TrackerDesk.plainOrder]).
    case order(quote: String?, heard: [TrackerHeardWords])

    var policy: TrackerDeferPolicy {
        switch self {
        case .itself: .itself
        case .word: .word
        case .order: .order
        }
    }
}

/// Why a session moved a task, as the feed's note says it.
enum TrackerPlanWhy: Equatable, Sendable {
    case reason(String)
    case word(String)
}

extension TrackerDeferPolicy {
    /// What the setting asks of a session, for its answers and refusals. It
    /// goes before the workflow's text: a project's own copy may keep the
    /// rule of task 187.
    var asked: String {
        let asks = switch self {
        case .itself:
            "The owner's setting agents.defer_tasks is \"itself\": you defer a task, put a deferred one back into "
                + "the plan and lift a task's wait on others by your own decision, with set_task status deferred or "
                + "open and reason, one line that says why. What the owner says of a task goes before your own decision."
        case .word:
            "The owner's setting agents.defer_tasks is \"word\": you defer a task, put a deferred one back into "
                + "the plan and lift a task's wait on others only on the owner's words about it, with set_task "
                + "status deferred or open and quote: a line they typed into your console that names the task's "
                + "number, or their answer to a question in its feed or its epic's feed, said since the task was "
                + "last deferred or put back, for a wait since it was set."
        case .order:
            "The owner's setting agents.defer_tasks is \"order\": you defer a task, put a deferred one back into "
                + "the plan and lift a task's wait on others only on a plain order typed into your console since it "
                + "was last deferred or put back, for a wait since it was set, with set_task status deferred or open "
                + "and quote: a line of task numbers and the order alone (\"#12 defer\", \"#12 отложи\", \"#12 back "
                + "into the plan\", \"#12 верни в план\", \"#12 lift the wait\", \"#12 сними ожидание\")."
        }
        return asks + " This goes before what the workflow's text says of it."
    }
}

extension TrackerDesk {
    /// `set_task` of a session with status deferred, or open on a deferred
    /// or a waiting task (`TrackerChange.agentPlan`): the task goes as on the
    /// owner's press (`setStatus`), once what [grounds] bring holds. Which of
    /// the two open means the header says, as it stands now: a task may have
    /// begun or ended its wait since the caller read it. A task another
    /// live session holds is that session's, whoever asks, the epic's lead
    /// too; [expecting] is the holder the caller saw gone.
    func agentPlan(
        number: Int, by: TrackerAgent, move: TrackerPlanMove, grounds: TrackerPlanGrounds, expecting: TrackerHeld?
    ) throws {
        let item = try item(number)
        guard !item.isEpic, !item.isRelease else { throw TrackerRefusal.badStatus(number) }
        let (_, _, doc) = try readHeader(of: item)
        let move = move == .putOff ? move : doc.status == .waiting ? .lift : .back
        switch move {
        case .lift: break
        case .back:
            guard doc.status == .deferred else {
                throw TrackerRefusal.notDeferred(number, doc.status ?? .open)
            }
        case .putOff:
            if doc.status == .done || doc.status == .dropped { throw TrackerRefusal.closed(number) }
            if doc.status == .deferred { throw TrackerRefusal.deferredAlready(number) }
            if let held = doc.held, !isHeld(held, by: by), held != expecting {
                throw TrackerRefusal.taken(number, by: Self.lastTaker(of: doc))
            }
        }
        let why: TrackerPlanWhy
        switch grounds {
        case .itself(let reason):
            let line = Self.plainSpaces(reason ?? "")
            guard !line.isEmpty else { throw TrackerRefusal.planReason(number, move) }
            why = .reason(line)
        case .word(let quote, let heard):
            why = .word(try planWord(quote, on: item, doc, move: move, heard: heard))
        case .order(let quote, let heard):
            why = .word(try planOrder(quote, on: number, doc, move: move, heard: heard))
        }
        try setStatus(
            number: number, status: move == .putOff ? .deferred : .open, seen: nil, workflow: nil, plan: (by, why))
    }

    /// The line of the owner's typed into the console that [quote] stands in
    /// whole, when it is a plain order of [move] for task [number]. Words in
    /// a feed count not: the owner who writes there has the window's buttons
    /// at hand (their choice after the fourth review of task 187). A line in
    /// a fenced block of code is no order.
    private func planOrder(
        _ quote: String?, on number: Int, _ doc: TrackerDocument, move: TrackerPlanMove, heard: [TrackerHeardWords]
    ) throws -> String {
        func refusal(_ why: String) -> TrackerRefusal { .planWord(number, move, .order, why: why) }
        guard let quote, !Self.plainWords(quote).isEmpty else { throw refusal("no words of the owner's were quoted.") }
        let moved = Self.wordsCount(from: doc, move, zone: writingZone)
        let wanted = Self.plainWords(quote).lowercased()
        let names = names()
        var earlier = false
        var named = false
        var quoted = false
        for prompt in heard {
            for line in Self.ownersLines(prompt.words, by: names) where !line.code {
                // The line as typed is read for the order: a quote mark
                // round it makes it an example, not one (the review of task
                // 187, round 5); the quote is matched without them.
                let text = line.text.trimmingCharacters(in: .whitespaces)
                guard Self.plainWords(text).lowercased().contains(wanted) else { continue }
                guard prompt.at > moved else {
                    earlier = true
                    continue
                }
                quoted = true
                guard line.named.tasks.contains(number) else { continue }
                named = true
                guard Self.plainOrder(names.plain(text), move).contains(number) else { continue }
                return Self.oneLine(text)
            }
        }
        if named {
            switch move {
            case .back:
                throw refusal(
                    "the quoted line is no plain order to put #\(number) back: it holds task numbers and words of "
                        + "putting back alone, as «#\(number) верни в план» or «#\(number) back into the plan».")
            case .putOff:
                throw refusal(
                    "the quoted line is no plain order to defer #\(number): it holds task numbers and words of "
                        + "deferring alone, as «#\(number) отложи» or «#\(number) defer».")
            case .lift:
                throw refusal(
                    "the quoted line is no plain order to lift the wait of #\(number): it holds the numbers of the "
                        + "waiting tasks and words of lifting alone, as «#\(number) сними ожидание» or "
                        + "«#\(number) lift the wait».")
            }
        }
        if quoted { throw refusal("the line of the owner's that holds the quote names no #\(number).") }
        throw refusal(
            earlier
                ? "the owner typed the quoted line into your console before it was \(Self.lastMove(doc, move))."
                : "the quote stands whole on no line the owner typed into your console since it was "
                    + "\(Self.lastMove(doc, move)).")
    }

    /// The owner's line that [quote] stands in, said of task [item] since it
    /// was last deferred or put back, or set to wait: typed into the console
    /// with its number in the line, or their answer to a question in its feed
    /// or its epic's.
    /// What the line means is the session's to read: «отложи» and «не
    /// откладывай» are alike here (the owner's choice, task 665).
    private func planWord(
        _ quote: String?, on item: TrackerItem, _ doc: TrackerDocument, move: TrackerPlanMove,
        heard: [TrackerHeardWords]
    ) throws -> String {
        let number = item.number
        func refusal(_ why: String) -> TrackerRefusal { .planWord(number, move, .word, why: why) }
        guard let quote, !Self.plainWords(quote).isEmpty else { throw refusal("no words of the owner's were quoted.") }
        let moved = Self.wordsCount(from: doc, move, zone: writingZone)
        let wanted = Self.plainWords(quote).lowercased()
        let names = names()
        var earlier = false
        var quoted = false
        /// The line the move goes by: one quoted whole goes before one that
        /// only holds the quote, such as an earlier «не выполняй «#2
        /// отложи»», and of two alike the later said, wherever it was said.
        var goneBy: (line: String, whole: Bool, at: Date)?
        /// Weighs the lines of [words] that hold the quote and are said to
        /// the task, with [unnamed] when they name none.
        func weigh(_ words: String, at moment: Date, unnamed: Bool) {
            for line in Self.ownersLines(words, by: names) where !line.code {
                let plain = Self.plainWords(line.text).lowercased()
                guard plain.contains(wanted) else { continue }
                guard moment > moved else {
                    earlier = true
                    continue
                }
                quoted = true
                guard line.isSaid(to: number, unnamed: unnamed) else { continue }
                let whole = plain == wanted
                if let best = goneBy, best.whole != whole ? best.whole : best.at > moment { continue }
                goneBy = (line.text, whole, moment)
            }
        }
        for prompt in heard { weigh(prompt.words, at: prompt.at, unnamed: false) }
        // The feeds are read themselves, not through what the session holds:
        // it may have let the task go by now.
        var feeds = [(doc: doc, own: true)]
        if let epic = item.epic, let lead = try? readHeader(of: self.item(epic)).doc { feeds.append((lead, false)) }
        for feed in feeds {
            for entry in feed.doc.entries {
                guard let outcome = TrackerFormat.questionEnd(in: entry), let answer = Self.answerWords(outcome),
                      let at = TrackerFormat.moment(entry.at, zone: writingZone)
                else { continue }
                let unnamed = feed.own || Self.titleTasks(of: outcome, in: feed.doc, by: names).contains(number)
                weigh(answer, at: at, unnamed: unnamed)
            }
        }
        if let line = goneBy?.line {
            return Self.quoted(quote, in: [line]) ?? String(Self.oneLine(line).prefix(Self.longestQuote))
        }
        throw refusal(
            quoted
                ? "the line of the owner's that holds the quote is not said of #\(number): it names other tasks or none."
                : earlier
                    ? "the owner said the quoted line before it was \(Self.lastMove(doc, move))."
                    : "the quote stands whole in no line the owner typed into your console, nor in their answer to a "
                        + "question in its feed or its epic's, since it was \(Self.lastMove(doc, move)).")
    }

    /// The owner's own words in their answer to a question, without the
    /// question's title: the option pressed, or what they typed. Nil for a
    /// question that ended otherwise, such as by a session on their word.
    private static func answerWords(_ outcome: TrackerQuestionOutcome) -> String? {
        switch outcome.end {
        case .option(_, let option): option
        case .words(let typed): TrackerFormat.withoutPictures(ownWords(typed))
        default: nil
        }
    }

    /// When the task was last deferred or put back: words count only after
    /// it. The header's moment, which no deleted note moves; for a task of an
    /// earlier build the header's `deferred_at`, or the end of the time of
    /// its last note of either, or of its first entry. A moment none can read
    /// lets no word count.
    static func planMoved(_ doc: TrackerDocument, zone: TimeZone) -> Date {
        if let written = doc.nonEmpty("plan_moved_at") ?? doc.nonEmpty("deferred_at") {
            return TrackerFormat.preciseDate(written) ?? .distantFuture
        }
        return lastPlanNote(of: doc).flatMap { TrackerFormat.span($0.at, zone: zone)?.upperBound } ?? .distantFuture
    }

    /// When the wait [doc] stands in was set: the owner's words lift it only
    /// said after it, so those it was set on do not. The header's moment; for
    /// a wait of an earlier build the end of the time of its last note, and
    /// with none no word counts.
    static func waitSet(_ doc: TrackerDocument, zone: TimeZone) -> Date {
        if let written = doc.nonEmpty("waits_at") { return TrackerFormat.preciseDate(written) ?? .distantFuture }
        return doc.entries.last { $0.author == "note" && $0.text.hasPrefix(waitsNote) }
            .flatMap { TrackerFormat.span($0.at, zone: zone)?.upperBound } ?? .distantFuture
    }

    /// How a note that sets a task to wait on others begins
    /// (`TrackerNote.waits`).
    static let waitsNote = "waits on "

    /// The moment the owner's words on [move] count after.
    private static func wordsCount(from doc: TrackerDocument, _ move: TrackerPlanMove, zone: TimeZone) -> Date {
        move == .lift ? waitSet(doc, zone: zone) : planMoved(doc, zone: zone)
    }

    /// Puts the moments the owner's words are read against, of [doc]'s last
    /// move and of its wait, into the header of [left], what stays of it
    /// without a deleted entry, when the entry was the one that said them
    /// (the codex review of task 187, round 2).
    static func pinPlanMove(of doc: TrackerDocument, in left: inout TrackerDocument, zone: TimeZone) {
        let moved = planMoved(doc, zone: zone)
        if moved != .distantFuture, planMoved(left, zone: zone) != moved {
            left.set("plan_moved_at", TrackerFormat.preciseStamp(moved, zone: zone))
        }
        guard doc.status == .waiting else { return }
        let set = waitSet(doc, zone: zone)
        if set != .distantFuture, waitSet(left, zone: zone) != set {
            left.set("waits_at", TrackerFormat.preciseStamp(set, zone: zone))
        }
    }

    private static func lastPlanNote(of doc: TrackerDocument) -> TrackerEntry? {
        doc.entries.last { entry in
            entry.author == "note" && ["deferred by ", "put back in the plan by "].contains { entry.text.hasPrefix($0) }
        } ?? doc.entries.first
    }

    /// How the refusals name the moment of [wordsCount].
    private static func lastMove(_ doc: TrackerDocument, _ move: TrackerPlanMove) -> String {
        if move == .lift { return "set to wait" }
        if doc.status == .deferred { return "deferred" }
        return lastPlanNote(of: doc)?.text.hasPrefix("put back in the plan by ") == true ? "put back" : "added"
    }

    /// The session that took the task last, by its feed, for a refusal to
    /// name the holder.
    static func lastTaker(of doc: TrackerDocument) -> String? {
        let taken = "taken by "
        guard let note = doc.entries.last(where: { $0.author == "note" && $0.text.hasPrefix(taken) }) else { return nil }
        let name = note.text.dropFirst(taken.count).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    private static func plainSpaces(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// [text] on one line with single spaces, as quotes are matched.
    static func plainWords(_ text: String) -> String {
        let marks = CharacterSet(charactersIn: "«»\"“”„'‘’").union(.whitespacesAndNewlines)
        return plainSpaces(text.trimmingCharacters(in: marks))
    }

    /// The tasks a line of the owner's defers, puts back into the plan or
    /// lets wait no more: a plain order of task numbers (`#2`), commas, «и», «and»,
    /// «пожалуйста», «please» and the words of [move] alone, a full stop or
    /// an exclamation at its end if any. Of putting back, a verb (верни,
    /// вернуть, undefer, put … back) or a phrase of the plan, its words in a
    /// row («в план», «обратно в план», «into the plan», «back to the
    /// plan»): «#2 верни в план», «верни #2, #4 в план», «put #7 back into
    /// the plan». Of deferring, a verb: «#2 отложи», «отложить #2, #4»,
    /// «defer #7», «put off #7», «put #7 off». Of lifting a wait, one phrase
    /// with the numbers all before it or, after a preposition, all behind it:
    /// «#2, #4 сними ожидание», «снять ожидание с #2», «#2 lift the wait»,
    /// «lift the wait of #2»; «#2 сними ожидание #4» may name the task waited
    /// on, and orders nothing. Any other word or mark orders
    /// nothing: a question, a «не», a condition, a pause, a quote mark, a
    /// preposition out of the phrase («put #2 into #1», «верни #2 в #186»
    /// move a task, not put it back), the other move's words (the owner's
    /// choice after the fourth review of task 187, as free words kept being
    /// misread; the review's fifth round).
    static func plainOrder(_ line: String, _ move: TrackerPlanMove = .back) -> Set<Int> {
        var text = line.lowercased().trimmingCharacters(in: .whitespaces)
        while let last = text.last, last == "." || last == "!" { text.removeLast() }
        let allowed = CharacterSet.letters.union(.decimalDigits).union(.whitespaces)
            .union(CharacterSet(charactersIn: "#,"))
        guard !text.isEmpty, text.unicodeScalars.allSatisfy(allowed.contains) else { return [] }
        // A task's number stands as "#" among the words: a phrase is
        // whole only with no number inside it.
        var tasks = Set<Int>()
        var tokens: [String] = []
        for token in text.split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init) {
            if token.hasPrefix("#") {
                guard let number = Int(token.dropFirst()), number > 0 else { return [] }
                tasks.insert(number)
                tokens.append("#")
            } else {
                tokens.append(token)
            }
        }
        guard !tasks.isEmpty else { return [] }
        return says(tokens, move) ? tasks : []
    }

    /// Whether [tokens], a task's number each «#», order [move] and nothing
    /// else.
    private static func says(_ tokens: [String], _ move: TrackerPlanMove) -> Bool {
        let joining: Set<String> = ["пожалуйста", "и", "please", "and"]
        if move == .putOff {
            let verbs = tokens.filter { $0 != "#" && !joining.contains($0) }
            // «put» and «off» are one verb, in that order, each once.
            return [["отложи"], ["отложите"], ["отложить"], ["defer"], ["put", "off"]].contains(verbs)
        }
        if move == .lift {
            let said = tokens.filter { !joining.contains($0) }
            let words = said.filter { $0 != "#" }
            // The numbers stand together, before the words or behind them.
            if Array(said.suffix(words.count)) == words {
                return [["сними", "ожидание"], ["снимите", "ожидание"], ["снять", "ожидание"], ["lift", "the", "wait"]]
                    .contains(words)
            }
            guard Array(said.prefix(words.count)) == words else { return false }
            return [
                ["сними", "ожидание", "с"], ["снимите", "ожидание", "с"], ["снять", "ожидание", "с"],
                ["lift", "the", "wait", "of"], ["lift", "the", "wait", "from"],
            ].contains(words)
        }
        let phrases = [
            ["back", "into", "the", "plan"], ["back", "in", "the", "plan"], ["back", "to", "the", "plan"],
            ["into", "the", "plan"], ["to", "the", "plan"], ["обратно", "в", "план"], ["в", "план"],
        ]
        var plan = false
        var words: [String] = []
        var place = 0
        while place < tokens.count {
            if let phrase = phrases.first(where: {
                place + $0.count <= tokens.count && Array(tokens[place..<(place + $0.count)]) == $0
            }) {
                plan = true
                place += phrase.count
            } else {
                if tokens[place] != "#" { words.append(tokens[place]) }
                place += 1
            }
        }
        let vocabulary = joining.union(["верни", "верните", "вернуть", "обратно", "put", "back", "undefer"])
        guard words.allSatisfy(vocabulary.contains) else { return false }
        let verbs: Set<String> = ["верни", "верните", "вернуть", "undefer"]
        let put = words.contains("put")
        // «put» alone moves; it puts back with «back» or the plan.
        if put { return plan || words.contains("back") }
        return plan || words.contains(where: verbs.contains)
    }
}
