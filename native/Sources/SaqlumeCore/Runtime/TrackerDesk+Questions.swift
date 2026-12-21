import Foundation

/// What the owner answers a question with: one of its options, counted
/// from 1, or their own words.
enum TrackerOwnersAnswer: Equatable, Sendable {
    case option(Int)
    case words(String)
}

/// How a session closes its question without a press of the owner's: with
/// their words, which `quote` names, or by taking the question back.
enum TrackerSessionsEnd: Equatable, Sendable {
    case answer(String, quote: String)
    case withdraw(String)
}

// MARK: - Questions to the owner (task 267)

extension TrackerDesk {
    /// Checks that session [by] may offer or ask on [item], [doc] its file:
    /// it holds the task at work or on review, or leads the epic.
    func requireOffering(_ item: TrackerItem, _ doc: TrackerDocument, by: TrackerAgent, expecting: TrackerHeld?) throws {
        if item.isEpic ? doc.closed != nil : doc.status == .done || doc.status == .dropped {
            throw TrackerRefusal.closed(item.number)
        }
        if let held = doc.held, !isHeld(held, by: by), held != expecting { throw TrackerRefusal.taken(item.number) }
        guard isHeld(doc.held, by: by), item.isEpic || doc.status == .working || doc.status == .review
        else { throw TrackerRefusal.notHeld(item.number) }
    }

    /// The number the next offer or question of [doc] gets: after those of
    /// the header and those of the feed's notes.
    static func nextOffer(in doc: TrackerDocument) -> Int {
        let noted = TrackerFormat.offers(in: doc).map(\.number) + TrackerFormat.questions(in: doc).map(\.number)
        return max(doc.offers.keys.max() ?? 0, noted.max() ?? 0) + 1
    }

    /// `ask_owner`: [question] comes in open, with the next number instead
    /// of its own. The header says whether it may go unanswered.
    func agentAsk(
        number: Int, by: TrackerAgent, question: TrackerQuestion, optional: Bool, expecting: TrackerHeld?
    ) throws {
        let item = try item(number)
        guard !item.isRelease else { throw TrackerRefusal.noSuchItem(number) }
        let (file, source, doc) = try readHeader(of: item)
        try requireOffering(item, doc, by: by, expecting: expecting)
        let asked = TrackerQuestion(
            number: Self.nextOffer(in: doc), title: question.title, text: question.text, by: by.name,
            options: question.options, recommended: question.recommended, reason: question.reason,
            verdict: question.verdict)
        var changed = doc
        var states = doc.offers
        states[asked.number] = optional ? .may : .ask
        changed.setOffers(states)
        try commit(
            TrackerFormat.appending(
                entry(note: .question(asked)),
                to: TrackerFormat.replacingHeader(in: source, with: changed)),
            file: file, folder: item.folder)
    }

    /// The owner's answer to question [offer] of item [number]: only an
    /// open one, once. One whose note is gone takes the owner's own words.
    func answerQuestion(number: Int, offer: Int, answer: TrackerOwnersAnswer) throws {
        let item = try item(number)
        let (file, text, doc) = try readHeader(of: item)
        try requireOpenQuestion(offer, of: item, doc)
        // One on the bar takes an option alone: the answer corrects the
        // result of the review (task 390).
        var correction: TrackerReviewResult?
        if Self.isOnTheBar(offer, doc) {
            guard case .option(let chosen) = answer else { throw TrackerRefusal.barQuestion(number, offer) }
            correction = corrected(doc, question: offer, isDefect: chosen == 1)
        }
        let end: TrackerQuestionEnd
        switch answer {
        case .option(let chosen):
            let options = TrackerFormat.questions(in: doc).first { $0.number == offer }?.options ?? []
            guard options.indices.contains(chosen - 1) else { throw TrackerRefusal.stageStale(number) }
            end = .option(chosen, options[chosen - 1])
        case .words(let words):
            end = .words(words)
        }
        try endQuestion(offer, of: item, file: file, text: text, doc: doc, end, correction)
    }

    /// `set_question`: the session closes question [offer] with the owner's
    /// words said after it was asked, or takes it back. The words are an
    /// entry of the owner's that stands after the question in the item's
    /// feed, or in its epic's is of a later second: the feeds keep their
    /// times to the second, and words of the question's own second may stand
    /// before it (codex review of task 267, finding 2).
    func agentEndQuestion(
        number: Int, by: TrackerAgent, offer: Int, end: TrackerSessionsEnd, expecting: TrackerHeld?
    ) throws {
        let item = try item(number)
        guard !item.isRelease else { throw TrackerRefusal.noSuchItem(number) }
        let (file, text, doc) = try readHeader(of: item)
        try requireOffering(item, doc, by: by, expecting: expecting)
        try requireOpenQuestion(offer, of: item, doc)
        if Self.isOnTheBar(offer, doc) { throw TrackerRefusal.barQuestion(number, offer) }
        switch end {
        case .withdraw(let reason):
            try endQuestion(offer, of: item, file: file, text: text, doc: doc, .withdrawn(by: by.name, reason: reason))
        case .answer(let answer, let quote):
            let asked = doc.entries.firstIndex { TrackerFormat.question(in: $0)?.number == offer }
            let said = ownersSaid(after: asked, in: item, doc)
            guard let quoted = Self.quoted(quote, in: said) else { throw TrackerRefusal.ownerAnswer(number, offer) }
            try endQuestion(
                offer, of: item, file: file, text: text, doc: doc, .onWord(by: by.name, answer: answer, quote: quoted))
        }
    }

    /// The owner's words said after entry [index] of [item]'s feed [doc]
    /// (all of them with none): its entries after it, and those of its
    /// epic's feed of a later second. The feeds keep their times to the
    /// second, and words of the entry's own second may stand before it
    /// (codex review of task 267, finding 2). An entry of the epic's counts
    /// only when said to the item, or to task [naming]: one whose every
    /// line names other tasks is theirs (task 63; the review of task 204,
    /// round 1). The owner's answers to the item's questions, pressed or in
    /// a question's field, are their words too, as `ownersWords` reads them
    /// (task 412); an answer to a question of the epic's, only to the tasks
    /// it is said to (`answeredTo`, task 414).
    func ownersSaid(
        after index: Int?, in item: TrackerItem, _ doc: TrackerDocument, naming: Int? = nil
    ) -> [String] {
        var said = doc.entries[(index.map { $0 + 1 } ?? 0)...].compactMap { Self.ownersWord(in: $0, of: doc) }
        if let index, let since = TrackerFormat.moment(doc.entries[index].at, zone: zone),
           let epic = item.epic, let lead = try? readHeader(of: self.item(epic)).doc {
            let ours: Set<Int> = naming.map { [item.number, $0] } ?? [item.number]
            for entry in lead.entries where (TrackerFormat.moment(entry.at, zone: zone) ?? .distantPast) > since {
                if entry.author == "owner" {
                    guard !Self.saidTo(entry.text, addressee: item.number).isDisjoint(with: ours) else { continue }
                    said.append(TrackerFormat.withoutPictures(Self.unquoted(entry.text)))
                } else if let answer = TrackerFormat.ownersAnswer(in: entry, of: lead),
                          !Self.answeredTo(entry, of: lead).isDisjoint(with: ours) {
                    said.append(answer)
                }
            }
        }
        return said
    }

    /// The tasks the owner's answer [entry] to a question of epic feed [epic]
    /// is said to (task 414): the ones its lines name, and those the
    /// question's title names when a line of it names none, as `saidTo`
    /// reads the owner's entry with the title for its addressee. A pressed
    /// option is its one line. The question's text below the title names
    /// nobody: it is where other tasks are cited. None for an answer the
    /// owner did not give themselves, such as one a session closed on their
    /// word, which is an entry of theirs already.
    static func answeredTo(_ entry: TrackerEntry, of epic: TrackerDocument) -> Set<Int> {
        guard let outcome = TrackerFormat.questionEnd(in: entry) else { return [] }
        let words: String
        switch outcome.end {
        case .option(_, let option): words = option
        case .words(let typed): words = typed
        case .onWord, .withdrawn, .lapsed: return []
        }
        let title = TrackerFormat.questions(in: epic).first { $0.number == outcome.question }?.title ?? ""
        let addressees = ownersLines(title).reduce(into: Set<Int>()) { $0.formUnion($1.named) }
        var tasks = ownersLines(TrackerFormat.withoutPictures(unquoted(words)))
            .reduce(into: Set<Int>()) { $0.formUnion($1.named) }
        if !everyLineNamesATask(words) { tasks.formUnion(addressees) }
        return tasks
    }

    /// The owner's word [entry] of feed [doc] carries: an entry of theirs,
    /// without the quotes of others' words and the pictures, or their
    /// answer to a question of [doc] (task 267). Nil for any other.
    static func ownersWord(in entry: TrackerEntry, of doc: TrackerDocument) -> String? {
        entry.author == "owner"
            ? TrackerFormat.withoutPictures(unquoted(entry.text))
            : TrackerFormat.ownersAnswer(in: entry, of: doc)
    }

    /// The owner's answers to the questions of the live items [holder]
    /// holds or leads, given at [since] or later: what a session decides
    /// a periodic task's edit on, whose own feed takes no question (task
    /// 412, round 1). [process] is the root of the caller's process, when
    /// known (`heldBy`).
    func ownersAnswers(heardBy holder: String, process: ProcessIdentity? = nil, since: Date) -> [String] {
        let caller = TrackerHeld(id: holder, process: process)
        return current.items.filter { isHeld($0.held, by: caller) && $0.closed == nil }.flatMap { item -> [String] in
            guard let doc = try? readHeader(of: item).doc else { return [] }
            return doc.entries.compactMap { entry in
                guard let at = TrackerFormat.moment(entry.at, zone: zone), at >= since else { return nil }
                return TrackerFormat.ownersAnswer(in: entry, of: doc)
            }
        }
    }

    private func requireOpenQuestion(_ offer: Int, of item: TrackerItem, _ doc: TrackerDocument) throws {
        guard let state = doc.offers[offer], state.isQuestion else { throw TrackerRefusal.stageStale(item.number) }
        guard state.isOpen else { throw TrackerRefusal.questionEnded(item.number, offer) }
    }

    private func endQuestion(
        _ offer: Int, of item: TrackerItem, file: String, text: String, doc: TrackerDocument, _ end: TrackerQuestionEnd,
        _ correction: TrackerReviewResult? = nil
    ) throws {
        var changed = doc
        var states = doc.offers
        states[offer] = end.state
        changed.setOffers(states)
        let note = TrackerNote.questionEnded(TrackerQuestionOutcome(question: offer, end: end))
        var out = TrackerFormat.appending(entry(note: note), to: TrackerFormat.replacingHeader(in: text, with: changed))
        if let correction { out = TrackerFormat.appending(entry(note: .review(correction)), to: out) }
        try commit(out, file: file, folder: item.folder)
    }

    /// Refuses a way on from a question the owner has to answer: a stage
    /// forward, an acceptance, a close by a session.
    static func requireNoOpenQuestions(_ number: Int, _ doc: TrackerDocument) throws {
        let open = doc.openQuestions
        if !open.isEmpty { throw TrackerRefusal.questionOpen(number, open) }
    }

    /// Takes the open questions of [doc] away because of [why], and answers
    /// the notes that say so: all of them when the item closes, those that
    /// may go unanswered when a stage is accepted.
    static func lapse(_ doc: inout TrackerDocument, _ why: TrackerQuestionLapse) -> [TrackerNote] {
        let open = why == .closed ? doc.openQuestions + doc.optionalQuestions : doc.optionalQuestions
        guard !open.isEmpty else { return [] }
        var states = doc.offers
        for offer in open { states[offer] = .lapsed }
        doc.setOffers(states)
        return open.sorted().map {
            .questionEnded(TrackerQuestionOutcome(question: $0, end: .lapsed(why)))
        }
    }
}
