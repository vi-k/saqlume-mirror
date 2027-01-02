import Foundation

/// A title a session gives a task or an epic (`set_title`, task 669).
struct TrackerTitleWish: Equatable, Sendable {
    /// The title it replaces, as the session read it: another one there by
    /// now stands, the owner's edit not written over.
    let from: String
    let title: String
    let reason: String
    /// The owner's words that ask for the new title, and what the helper
    /// heard of them in the session's console.
    var quote: String? = nil
    var heard: [String] = []
    /// The language a proposal is put to the owner in.
    var language: AppLanguage.Resolved = .en

    /// The longest title a session gives, in characters.
    static let longest = 200

    /// [title] on one line, each run of blanks a space.
    static func plain(_ title: String) -> String {
        title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

// MARK: - Titles by sessions (task 669)

extension TrackerDesk {
    /// Checks that session [by] may rename [item], [doc] its file, or propose
    /// it a title: as for its request (`agentEditRequest`), an item open and
    /// not another live session's. Nobody need hold it: a press renames it
    /// with no session.
    private func requireRenaming(
        _ item: TrackerItem, _ doc: TrackerDocument, by: TrackerAgent, expecting: TrackerHeld?
    ) throws {
        if item.closed != nil || doc.closed != nil || doc.status == .done || doc.status == .dropped {
            throw TrackerRefusal.closed(item.number)
        }
        if let held = doc.held, !isHeld(held, by: by), held != expecting { throw TrackerRefusal.taken(item.number) }
    }

    /// `set_title`: the item takes the new title at once on the owner's words
    /// or in auto mode, the epic's for a task of one; else the title goes to
    /// the owner as a question with two answers, in place of the one that
    /// waited. False when nothing was written: the title, or the proposal, is
    /// there already.
    func agentSetTitle(number: Int, by: TrackerAgent, wish: TrackerTitleWish, expecting: TrackerHeld?) throws -> Bool {
        let item = try item(number)
        guard !item.isRelease else { throw TrackerRefusal.noSuchItem(number) }
        let (file, source, doc) = try readHeader(of: item)
        try requireRenaming(item, doc, by: by, expecting: expecting)
        let now = doc.value("title") ?? ""
        let retitle = TrackerRetitle(from: now, to: TrackerTitleWish.plain(wish.title))
        guard retitle.to != TrackerTitleWish.plain(now) else { return false }
        guard TrackerTitleWish.plain(wish.from) == TrackerTitleWish.plain(now) else {
            throw TrackerRefusal.titleChanged(number, now)
        }
        var changed = doc
        var notes: [TrackerNote]
        if let quote = wish.quote {
            let said = ownersSaid(after: nil, in: item, doc) + titleWords(to: item, by: by, heard: wish.heard)
            guard let quoted = Self.quoted(quote, in: said) else { throw TrackerRefusal.titleWord(number) }
            notes = Self.rename(&changed, retitle, .onWord(by: by.name, quote: quoted))
        } else if mode(of: item, doc) == .auto {
            notes = Self.rename(&changed, retitle, .session(by.name, reason: wish.reason))
        } else {
            let waiting = Self.titleProposal(in: doc)
            if let waiting, waiting.retitle.map({ $0.from == retitle.from && $0.to == retitle.to }) == true {
                return false
            }
            notes = Self.lapseTitles(&changed, .replaced)
            let question = Self.titleQuestion(
                Self.nextOffer(in: doc), retitle, reason: wish.reason, by: by.name, isEpic: item.isEpic,
                language: wish.language)
            var states = changed.offers
            states[question.number] = .title
            changed.setOffers(states)
            notes.append(.question(question))
        }
        var out = TrackerFormat.replacingHeader(in: source, with: changed)
        for note in notes { out = TrackerFormat.appending(entry(note: note), to: out) }
        try commit(out, file: file, folder: item.folder)
        return true
    }

    /// The owner's words said elsewhere than in [item]'s feed that may give it
    /// a title, each with only the lines said to it: [heard] in the console
    /// and its epic's feed, where a line naming no task may be said to it,
    /// and the feeds of what else the session holds, where it is said to
    /// that. «#2 call it Entry» names no other task (the review of task 669,
    /// finding 1).
    private func titleWords(to item: TrackerItem, by: TrackerAgent, heard: [String]) -> [String] {
        let names = names()
        func lines(_ said: [String], unnamed: Bool) -> [String] {
            said.map { text in
                Self.ownersLines(text, by: names).filter { $0.isSaid(to: item.number, unnamed: unnamed) }
                    .map(\.text).joined(separator: "\n")
            }
        }
        return lines(heard + epicsWords(to: item, naming: nil, after: nil), unnamed: true)
            + lines(
                ownersWords(heardBy: by.holder, process: by.process, except: [item.number, item.epic ?? item.number]),
                unnamed: false)
    }

    /// The owner's press on proposal [offer] of [item]: its title becomes the
    /// proposed one in the same write as the answer. Changed meanwhile, it
    /// stays, and the proposal lapses.
    func acceptTitle(
        _ offer: Int, _ retitle: TrackerRetitle, option: String, of item: TrackerItem, file: String, text: String,
        doc: TrackerDocument
    ) throws {
        var changed = doc
        var notes: [TrackerNote]
        if TrackerTitleWish.plain(doc.value("title") ?? "") == TrackerTitleWish.plain(retitle.from) {
            let end = TrackerQuestionEnd.option(1, option)
            var states = doc.offers
            states[offer] = end.state
            changed.setOffers(states)
            notes = [.questionEnded(TrackerQuestionOutcome(question: offer, end: end))]
            notes += Self.rename(&changed, retitle, .owner(proposal: offer))
        } else {
            notes = Self.lapseTitles(&changed, .retitled)
        }
        var out = TrackerFormat.replacingHeader(in: text, with: changed)
        for note in notes { out = TrackerFormat.appending(entry(note: note), to: out) }
        try commit(out, file: file, folder: item.folder)
    }

    /// `set_question` on a proposal of a title: a session takes it back, as
    /// one that may rename the item; the owner's answer in words is
    /// `set_title` with their quote, or the title would stay.
    func agentEndTitle(
        _ offer: Int, of item: TrackerItem, _ doc: TrackerDocument, by: TrackerAgent, end: TrackerSessionsEnd,
        expecting: TrackerHeld?
    ) throws -> TrackerQuestionEnd {
        try requireRenaming(item, doc, by: by, expecting: expecting)
        switch end {
        case .withdraw(let reason): return .withdrawn(by: by.name, reason: reason)
        case .answer: throw TrackerRefusal.titleQuestion(item.number, offer)
        }
    }

    private static func rename(
        _ doc: inout TrackerDocument, _ retitle: TrackerRetitle, _ by: TrackerRenamer
    ) -> [TrackerNote] {
        doc.set("title", retitle.to)
        return [.renamed(by, retitle)] + lapseTitles(&doc, .retitled)
    }

    /// Takes the proposals of a title [doc] has waiting away because of
    /// [why], and answers the notes that say so.
    static func lapseTitles(_ doc: inout TrackerDocument, _ why: TrackerQuestionLapse) -> [TrackerNote] {
        let open = doc.titleProposals
        guard !open.isEmpty else { return [] }
        var states = doc.offers
        for offer in open { states[offer] = .lapsed }
        doc.setOffers(states)
        return open.map { .questionEnded(TrackerQuestionOutcome(question: $0, end: .lapsed(why))) }
    }

    /// The proposal of a title that waits for the owner in [doc].
    static func titleProposal(in doc: TrackerDocument) -> TrackerQuestion? {
        guard let open = doc.titleProposals.last else { return nil }
        return TrackerFormat.questions(in: doc).first { $0.number == open }
    }

    /// The title the owner last chose to leave the item without, by a press
    /// on its proposal.
    static func declinedTitle(in doc: TrackerDocument) -> String? {
        let questions = TrackerFormat.questions(in: doc)
        for outcome in doc.entries.reversed().compactMap(TrackerFormat.questionEnd(in:)) {
            guard let retitle = questions.first(where: { $0.number == outcome.question })?.retitle else { continue }
            if case .option(2, _) = outcome.end { return retitle.to }
            return nil
        }
        return nil
    }

    /// The question a proposal of a title puts to the owner, the tracker's
    /// own words in their [language].
    static func titleQuestion(
        _ number: Int, _ retitle: TrackerRetitle, reason: String, by: String, isEpic: Bool,
        language: AppLanguage.Resolved
    ) -> TrackerQuestion {
        let (title, options) =
            switch language {
            case .en: ("Rename the \(isEpic ? "epic" : "task") to “\(retitle.to)”?", ["Rename", "Keep"])
            case .ru: ("Переименовать \(isEpic ? "эпик" : "задачу") в «\(retitle.to)»?", ["Переименовать", "Оставить"])
            }
        return TrackerQuestion(
            number: number, title: title, text: reason, by: by, options: options, retitle: retitle)
    }

    /// What a session is told when the item may have come to mean something
    /// else (`title_check`): after it rewrote the request, or handed over a
    /// gate with its documents. [mode] is the one it works in, its epic's for
    /// a task of one: in auto the title changes with no word of the owner's.
    static func titleCheck(_ doc: TrackerDocument, isEpic: Bool, number: Int, mode: TrackerMode) -> String {
        let kind = isEpic ? "epic" : "task"
        var said = "The \(kind) is called «\(doc.value("title") ?? "")». "
        if let waiting = titleProposal(in: doc), let retitle = waiting.retitle {
            said += "The owner has «\(retitle.to)» proposed, question \(waiting.number), not answered yet. If that no "
                + "longer says what the \(kind) is about either, call set_title with another, which replaces it, or "
                + "take it back with set_question and withdraw. If it fits, do nothing and do not mention it."
            return said
        }
        said += "If its meaning changed and that no longer says what it is about, call set_title {\(kind): \(number), "
            + "from, title, reason}: "
            + (mode == .auto ? "the title changes at once" : "the owner gets the new title to accept")
            + ". If it fits, do nothing and do not mention it. Without set_title among your tools, the session is "
            + "older than it: say the title to the owner, who has /mcp to reconnect saqlume."
        if let declined = declinedTitle(in: doc) {
            said += " The owner kept the title when «\(declined)» was proposed: propose again only if the meaning "
                + "changed since."
        }
        return said
    }
}
