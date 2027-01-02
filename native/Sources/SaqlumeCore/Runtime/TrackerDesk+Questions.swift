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
    func answerQuestion(
        number: Int, offer: Int, answer: TrackerOwnersAnswer, workflow: TrackerWorkflowChoice? = nil
    ) throws {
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
            let question = TrackerFormat.questions(in: doc).first { $0.number == offer }
            let options = question?.options ?? []
            guard options.indices.contains(chosen - 1) else { throw TrackerRefusal.stageStale(number) }
            // The press on a proposed title renames the item (task 669).
            if doc.offers[offer] == .title, chosen == 1, let retitle = question?.retitle {
                return try acceptTitle(
                    offer, retitle, option: options[0], of: item, file: file, text: text, doc: doc)
            }
            end = .option(chosen, options[chosen - 1])
        case .words(let words):
            end = .words(words)
        }
        try endQuestion(offer, of: item, file: file, text: text, doc: doc, end, correction, workflow: workflow)
    }

    /// `set_question`: the session closes question [offer] with the owner's
    /// words said after it was asked, or takes it back. The words are an
    /// entry of the owner's that stands after the question in the item's
    /// feed, or in its epic's is of a later second: the feeds keep their
    /// times to the second, and words of the question's own second may stand
    /// before it (codex review of task 267, finding 2).
    func agentEndQuestion(
        number: Int, by: TrackerAgent, offer: Int, end: TrackerSessionsEnd, expecting: TrackerHeld?,
        workflow: TrackerWorkflowChoice? = nil
    ) throws {
        let item = try item(number)
        guard !item.isRelease else { throw TrackerRefusal.noSuchItem(number) }
        let (file, text, doc) = try readHeader(of: item)
        if doc.offers[offer] == .title {
            let end = try agentEndTitle(offer, of: item, doc, by: by, end: end, expecting: expecting)
            return try endQuestion(offer, of: item, file: file, text: text, doc: doc, end)
        }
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
                offer, of: item, file: file, text: text, doc: doc, .onWord(by: by.name, answer: answer, quote: quoted),
                workflow: workflow)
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
        var said = ((index.map { $0 + 1 } ?? 0)..<doc.entries.count).compactMap { Self.ownersWord(at: $0, of: doc) }
        if let index, let since = TrackerFormat.moment(doc.entries[index].at, zone: zone) {
            said += epicsWords(to: item, naming: naming, after: since)
        }
        return said
    }

    /// The owner's words in the feed of [item]'s epic said to the item, or to
    /// task [naming], later than [since], or any time with none (task 669);
    /// none for an item outside the epics.
    func epicsWords(to item: TrackerItem, naming: Int?, after since: Date?) -> [String] {
        guard let epic = item.epic, let lead = try? readHeader(of: self.item(epic)).doc else { return [] }
        let names = names()
        let ours: Set<Int> = naming.map { [item.number, $0] } ?? [item.number]
        var said: [String] = []
        for (place, entry) in lead.entries.enumerated() {
            if let since, (TrackerFormat.moment(entry.at, zone: zone) ?? .distantPast) <= since { continue }
            if entry.author == "owner" {
                guard !lead.isPacket(place),
                      !Self.saidTo(entry.text, addressee: item.number, by: names).isDisjoint(with: ours)
                else { continue }
                said.append(TrackerFormat.withoutPictures(Self.ownWords(entry.text)))
            } else if let answer = TrackerFormat.ownersAnswer(in: entry, of: lead),
                      !Self.answeredTo(entry, of: lead, by: names).isDisjoint(with: ours) {
                said.append(answer)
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
    static func answeredTo(
        _ entry: TrackerEntry, of epic: TrackerDocument, by names: TrackerMentions
    ) -> Set<Int> {
        guard let outcome = TrackerFormat.questionEnd(in: entry) else { return [] }
        let words: String
        switch outcome.end {
        case .option(_, let option): words = option
        case .words(let typed): words = typed
        case .onWord, .withdrawn, .lapsed: return []
        }
        let addressees = titleTasks(of: outcome, in: epic, by: names)
        var tasks = ownersLines(TrackerFormat.withoutPictures(ownWords(words)), by: names)
            .reduce(into: Set<Int>()) { $0.formUnion($1.named.tasks) }
        if !everyLineNamesATask(words, by: names) { tasks.formUnion(addressees) }
        return tasks
    }

    /// The tasks the title of the question [outcome] answers names, which a
    /// line of the answer naming none is said to.
    static func titleTasks(
        of outcome: TrackerQuestionOutcome, in doc: TrackerDocument, by names: TrackerMentions
    ) -> Set<Int> {
        let title = TrackerFormat.questions(in: doc).first { $0.number == outcome.question }?.title ?? ""
        return ownersLines(title, by: names).reduce(into: Set<Int>()) { $0.formUnion($1.named.tasks) }
    }

    /// The owner's word [entry] of feed [doc] carries: an entry of theirs,
    /// without the quotes of others' words and the pictures, or their
    /// answer to a question of [doc] (task 267). Nil for any other.
    static func ownersWord(at place: Int, of doc: TrackerDocument) -> String? {
        let entry = doc.entries[place]
        guard entry.author == "owner" else { return TrackerFormat.ownersAnswer(in: entry, of: doc) }
        return doc.isPacket(place) ? nil : TrackerFormat.withoutPictures(ownWords(entry.text))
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

    /// The owner's words of `ownersWords(heardBy:)`, each with when it was
    /// said; one whose time does not read is left out (task 543). With
    /// `sinceTaken` only what stands in a feed after the item was last taken:
    /// earlier words were said to another session (task 558).
    func heardWords(
        heardBy holder: String, process: ProcessIdentity? = nil, sinceTaken: Bool = false
    ) -> [TrackerHeardWords] {
        let caller = TrackerHeld(id: holder, process: process)
        return current.items.filter { isHeld($0.held, by: caller) && $0.closed == nil }.flatMap { item -> [TrackerHeardWords] in
            guard let doc = try? readHeader(of: item).doc else { return [] }
            let taken = !sinceTaken ? doc.entries.startIndex : doc.entries.lastIndex { entry in
                let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
                return entry.author != "owner" && (text.hasPrefix("taken by ") || text.hasPrefix("led by "))
            }
            guard let taken else { return [] }
            return doc.entries.indices[taken...].compactMap { place in
                guard let words = Self.ownersWord(at: place, of: doc),
                      let at = TrackerFormat.moment(doc.entries[place].at, zone: zone)
                else { return nil }
                return TrackerHeardWords(words: words, at: at)
            }
        }
    }

    private func requireOpenQuestion(_ offer: Int, of item: TrackerItem, _ doc: TrackerDocument) throws {
        guard let state = doc.offers[offer], state.isQuestion else { throw TrackerRefusal.stageStale(item.number) }
        guard state.isOpen else { throw TrackerRefusal.questionEnded(item.number, offer) }
    }

    private func endQuestion(
        _ offer: Int, of item: TrackerItem, file: String, text: String, doc: TrackerDocument, _ end: TrackerQuestionEnd,
        _ correction: TrackerReviewResult? = nil, workflow: TrackerWorkflowChoice? = nil
    ) throws {
        var changed = doc
        var states = doc.offers
        states[offer] = end.state
        changed.setOffers(states)
        // The owner's answer to a question the gate waits on makes its
        // handing over stale (task 435): the documents do not carry it yet.
        let stale = Self.goesStale(item, doc, question: offer, end, workflow: workflow ?? Self.standardWorkflow)
        if stale != nil {
            changed.set("status", TrackerStatus.working.rawValue)
            // The acceptance and the advice belong to the wait that ends,
            // and so does a stop of the gate's: it held that handing over.
            // `gate_files` stays: the next handing over names them again.
            changed.dropAcceptance()
            if changed.over != nil { changed.setOver(nil) }
        }
        let note = TrackerNote.questionEnded(TrackerQuestionOutcome(question: offer, end: end))
        var out = TrackerFormat.appending(entry(note: note), to: TrackerFormat.replacingHeader(in: text, with: changed))
        if let stale { out = TrackerFormat.appending(entry(note: .handoverStale(stage: stale, question: offer)), to: out) }
        if let correction { out = TrackerFormat.appending(entry(note: .review(correction)), to: out) }
        try commit(out, file: file, folder: item.folder)
        if stale != nil { workResumes(item.number) }
    }

    // MARK: A handing over the owner's answer made stale (task 435)

    /// The start of the note that a task's handing over at a gate is stale:
    /// the owner answered a question of the gate after it.
    static let staleHandover = "handing over of stage "

    /// Whether [entry] is the note that the handing over before it is
    /// stale (task 435).
    static func isStaleHandover(_ entry: TrackerEntry) -> Bool {
        entry.author == "note" && entry.text.hasPrefix(staleHandover)
            && entry.text.contains(" stale: question ") && entry.text.contains(" answered by the owner")
    }

    /// The gate whose handing over the owner's answer [end] to question
    /// [question] of task [item], [doc] its file, makes stale; nil when it
    /// makes none. Only a task waiting at a gate before its last stage,
    /// handed over with its documents, or answered there after the owner's
    /// Continue (`resumedOnGate`), and only a question it has to answer,
    /// not one on the bar, answered by the owner: one taken back or lapsed
    /// changes nothing the documents say. A stop of the stage ahead (the
    /// gate accepted on the way) is not this wait.
    static func goesStale(
        _ item: TrackerItem, _ doc: TrackerDocument, question: Int, _ end: TrackerQuestionEnd,
        workflow: TrackerWorkflowChoice
    ) -> String? {
        switch end {
        case .option, .words, .onWord: break
        case .withdrawn, .lapsed: return nil
        }
        guard !item.isEpic, !item.isRelease, doc.offers[question] == .ask, !isOnTheBar(question, doc),
              !doc.gateFiles.isEmpty, let stage = doc.stage, let cycle = cycle(of: item, in: workflow),
              TrackerStageRules.isGate(stage, in: cycle), stage != cycle.last.id,
              doc.over.map({ $0.stage == stage }) ?? true
        else { return nil }
        guard doc.status == .review || resumedOnGate(doc, stage) != nil else { return nil }
        return stage
    }

    /// The gate and its documents, when the last step of [doc] is the note
    /// that its handing over went stale (task 435): the task waits for the
    /// session to hand it over again. Another session taking the task on
    /// meanwhile hands over the same gate, and so does one that takes it
    /// after a wait on other tasks (the codex review of task 668's design,
    /// finding 3).
    static func staleHandover(of doc: TrackerDocument) -> (stage: String, files: [String])? {
        guard let last = doc.entries.last(where: { entry in
            let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return (isStepOfTheTask(entry) || isHandingOver(entry))
                && !text.hasPrefix("taken by ") && !text.hasPrefix(waitsNote)
        }), isStaleHandover(last)
        else { return nil }
        let text = last.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let stage = text.dropFirst(staleHandover.count).prefix { $0 != " " }
        return (String(stage), doc.gateFiles)
    }

    /// The documents of task [number]'s handing over the owner's answer
    /// made stale (task 435), while it waits to be handed over again.
    func staleHandoverFiles(_ number: Int) -> [String]? {
        guard let item = try? item(number), let doc = try? readHeader(of: item).doc else { return nil }
        return Self.staleHandover(of: doc)?.files
    }

    /// What a session hears when the owner's answer made its handing over
    /// of [files] stale (task 435), [left] the questions still open: as the
    /// window says it in English.
    static func handOverAgainText(files: [String], left: [Int]) -> String {
        let named = files.isEmpty ? "the gate's documents" : files.joined(separator: ", ")
        if left.isEmpty {
            return "The handing over of the stage is stale: take the answers into its documents and hand the "
                + "stage over again with set_task review and files: \(named). Words of acceptance said before "
                + "that do not count: ask the owner to accept again."
        }
        return "The handing over of the stage is stale: wait for the last answer, take them all into its "
            + "documents and hand the stage over again with set_task review and files: \(named)."
    }

    /// Refuses a way on from a question the owner has to answer: a stage
    /// forward, an acceptance, a close by a session.
    static func requireNoOpenQuestions(_ number: Int, _ doc: TrackerDocument) throws {
        let open = doc.openQuestions
        if !open.isEmpty { throw TrackerRefusal.questionOpen(number, open) }
    }

    /// Takes the open questions of [doc] away because of [why], and answers
    /// the notes that say so: all of them when the item closes, a proposal of
    /// a title among them (task 669), those that may go unanswered when a
    /// stage is accepted.
    static func lapse(_ doc: inout TrackerDocument, _ why: TrackerQuestionLapse) -> [TrackerNote] {
        let open = why == .closed
            ? doc.openQuestions + doc.optionalQuestions + doc.titleProposals : doc.optionalQuestions
        guard !open.isEmpty else { return [] }
        var states = doc.offers
        for offer in open { states[offer] = .lapsed }
        doc.setOffers(states)
        return open.sorted().map {
            .questionEnded(TrackerQuestionOutcome(question: $0, end: .lapsed(why)))
        }
    }
}
