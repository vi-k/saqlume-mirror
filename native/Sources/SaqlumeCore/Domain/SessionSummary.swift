import Foundation

/// One answer of the agent: what it said at the end of a turn, and when.
struct SessionAnswer: Codable, Equatable, Sendable {
    let text: String
    let at: Date
}

/// Why a session is reminded of its line «Сейчас»
/// (`SessionSummaryBook.staleStep`).
enum StaleStep: Equatable, Sendable {
    /// It took up a step of its task list and did not say so.
    case stepTaken
    /// It has not said the line since then, working on.
    case unchanged(since: Date)
}

/// Why a session may be ended (task 530): the last open item it held is
/// closed, the owner ends an epic's lead from its ⋯, or the session itself
/// says that what it was asked for is done (task 583). The helper keeps it
/// beside `SessionSummary.readyToEndAt`; by the two the window asks the owner
/// in the session's Conversation whether to end it.
struct SessionEnding: Codable, Equatable, Sendable {
    enum Outcome: String, Codable, Sendable {
        case done, dropped
        /// The owner ends the epic's lead, whatever it still holds.
        case asked
        /// The session offers it, with no item closed: it holds none.
        case offered
    }

    /// The main checkout the item's tracker is of. The item's four are there
    /// together, and none of them when the end is `offered`.
    let project: String?
    let kind: TrackerCycleKind?
    let number: Int?
    let title: String?
    let outcome: Outcome
    let at: Date

    static func offered(at moment: Date) -> SessionEnding {
        SessionEnding(project: nil, kind: nil, number: nil, title: nil, outcome: .offered, at: moment)
    }
}

/// What the window says of a session's end (`tracker_end_session`).
enum TrackerEndAction: String, Sendable {
    case ask
}

/// What a session says about its own work, in its own words, for the owner:
/// what it works on as a whole and what it does now, which the session writes
/// with the `set_summary` tool of Saqlume's MCP server, and the owner's
/// latest message to it, which its hook brings. The field under its console
/// shows them. The owner's word of 2026-11-06, after Claude Code's own `detail`
/// read as «неинформативный… какой-то технический»: «берись за mcp».
struct SessionSummary: Codable, Equatable, Sendable {
    /// What the session works on as a whole: the task, in a sentence.
    let overall: String?
    /// What it does right now: the step, in a sentence.
    let now: String?
    /// The owner's latest message to the session, from its hook: the owner's
    /// words of 2026-11-06, «добавь его в сводку», then «да, делай через
    /// хуки». Kept in the book on disk beside the settings, and nowhere else.
    let ask: String?
    /// The owner's messages before [ask] in the same turn, apart by
    /// `askSeparator`, the oldest first: kept apart from the latest so the field shows the
    /// latest from its start, «последний промпт всегда показывай с начала,
    /// если не вмещается, обрезай с конца. если перед ним есть другие, то
    /// показывай от предыдущих, сколько влезет» (the owner, 2026-11-10). None
    /// when the latest came alone; a book kept before it has them glued into
    /// [ask].
    let askBefore: String?
    /// When each of [askBefore]'s messages was said, the oldest first, so
    /// that the field writes a time by each: «у промптов - время у каждого»
    /// (the owner in TODO.md, 2026-11-13). As many as the messages kept, the
    /// oldest let go with their words; a book kept before it has none, and
    /// fewer than the messages when the turn began before it.
    let askBeforeAt: [Date]?
    /// What the agent said at the end of each of its turns since the owner's
    /// last message, from its `Stop` hook, the oldest first. A turn the
    /// agent's program starts itself — a background task's notice — ends
    /// with an answer of its own, and the earlier ones run up the console
    /// out of sight: the owner's words of 2026-11-09, «был вопрос, как найти
    /// ответ, который убежал», and «возможно это будет ряд блоков: [ответ 1],
    /// [ответ 2], [ответ 3]». His next message clears them. Kept in the book
    /// on disk, as his message is; none when nil.
    let answers: [SessionAnswer]?
    /// What the session offers the owner to say next, a few ways, each one
    /// line in the owner's words: «сделать свои promptSuggestion через
    /// set_summary», «можно предложить несколько вариантов» (the owner,
    /// 2026-11-12). The field shows them; a click sends one to the session,
    /// a Command-click puts it into the session's prompt for the owner to
    /// finish, followed by a new line, so a few gathered go as one message:
    /// «чтобы можно было за раз выбрать несколько вариантов» (the owner's
    /// TODO.md, 2026-11-13). His next message clears them: they answer the
    /// turn before it.
    /// None when nil or empty.
    let suggestions: [String]?
    /// The ways of [suggestions] the session recommends, as it wrote them:
    /// «в подсказках нужно сделать рекомендуемые. агент сам отмечает
    /// рекомендуемые. при показе их добавлять в начало звездочку. порядок
    /// показа подсказок важен, но пусть решение о порядке принимает агент»
    /// (the owner in TODO.md, 2026-11-13). A mark, not an order: the ways
    /// stand in the order the session gave them. Only ways of [suggestions];
    /// none when nil.
    let recommended: [String]?
    /// The ways of [suggestions] the owner has to correct or fill in before
    /// they go, as the session wrote them: «в подсказках добавь возможность
    /// агенту сообщить, что промпт требует исправления пользователем. такой
    /// промпт при нажатии не отправляется сразу, действует всегда как
    /// Cmd-click» (the owner in TODO.md, 2026-11-13). A click puts such a way
    /// into the prompt and never sends it. Only ways of [suggestions]; none
    /// when nil.
    let drafts: [String]?
    /// When the session last said any of them.
    let at: Date
    /// When each line was said: the field writes it in a column on the
    /// right, the owner's word of 2026-11-06, «время сообщений! добавь
    /// отдельной колонкой справа». A summary kept before them has none, and
    /// its lines go by `at`.
    let overallAt: Date?
    let nowAt: Date?
    let askAt: Date?
    let suggestionsAt: Date?
    /// When the session said, by `ready_to_end`, that it has wrapped up and
    /// may be ended: the window then asks the owner whether to end it (task
    /// 583; it removed the session itself before). The owner's word of 2026-11-27,
    /// asked «может сессия сама после очистки уведомлять о том, что её можно
    /// завершить?»: «да, делай сигнал от сессии, и удаляй после него». The
    /// owner's next message takes it back: the session goes on.
    ///
    /// With [ending] set it is a word on the turn it was said in: a turn
    /// begun after it, by another session's message too, takes it back
    /// (`SessionSummaryBook.turnBegan`), for the session may ask the owner
    /// something there.
    let readyToEndAt: Date?
    /// Why the session is ending, if it is (task 530). The owner's next
    /// message takes it away with [readyToEndAt], and so does open work.
    let ending: SessionEnding?
    /// When the owner answered «Keep it» to the question whether to end the
    /// session (task 583): it offers no end again till they write to it. The
    /// end of an item closed later asks all the same.
    let keptAt: Date?

    init(
        overall: String?, now: String?, ask: String? = nil, askBefore: String? = nil,
        askBeforeAt: [Date]? = nil, answers: [SessionAnswer]? = nil, suggestions: [String]? = nil, recommended: [String]? = nil,
        drafts: [String]? = nil, at: Date, overallAt: Date? = nil, nowAt: Date? = nil, askAt: Date? = nil, suggestionsAt: Date? = nil,
        readyToEndAt: Date? = nil, ending: SessionEnding? = nil, keptAt: Date? = nil
    ) {
        self.overall = overall
        self.now = now
        self.ask = ask
        self.askBefore = askBefore
        self.askBeforeAt = askBefore == nil || askBeforeAt?.isEmpty == true ? nil : askBeforeAt
        self.answers = answers
        let ways = suggestions?.isEmpty == true ? nil : suggestions
        self.suggestions = ways
        func marks(_ given: [String]?) -> [String]? {
            let marked = (given ?? []).filter { ways?.contains($0) == true }
            return marked.isEmpty ? nil : marked
        }
        self.recommended = marks(recommended)
        self.drafts = marks(drafts)
        self.at = at
        self.overallAt = overallAt
        self.nowAt = nowAt
        self.askAt = askAt
        self.suggestionsAt = self.suggestions == nil ? nil : suggestionsAt
        self.readyToEndAt = readyToEndAt
        self.ending = ending
        self.keptAt = keptAt
    }

    /// This summary with [answers], the latest said at [moment].
    func with(answers: [SessionAnswer]?, at moment: Date) -> SessionSummary {
        SessionSummary(
            overall: overall, now: now, ask: ask, askBefore: askBefore, askBeforeAt: askBeforeAt, answers: answers,
            suggestions: suggestions, recommended: recommended, drafts: drafts, at: moment,
            overallAt: overallAt, nowAt: nowAt, askAt: askAt, suggestionsAt: suggestionsAt,
            readyToEndAt: readyToEndAt, ending: ending, keptAt: keptAt
        )
    }

    /// This summary with the session ready to end since [moment].
    func readyToEnd(at moment: Date) -> SessionSummary {
        SessionSummary(
            overall: overall, now: now, ask: ask, askBefore: askBefore, askBeforeAt: askBeforeAt, answers: answers,
            suggestions: suggestions, recommended: recommended, drafts: drafts, at: moment,
            overallAt: overallAt, nowAt: nowAt, askAt: askAt, suggestionsAt: suggestionsAt,
            readyToEndAt: moment, ending: ending, keptAt: keptAt
        )
    }

    /// This summary with [ending], ready to end since [readyToEndAt].
    func with(ending: SessionEnding?, readyToEndAt: Date?, keptAt: Date? = nil) -> SessionSummary {
        SessionSummary(
            overall: overall, now: now, ask: ask, askBefore: askBefore, askBeforeAt: askBeforeAt, answers: answers,
            suggestions: suggestions, recommended: recommended, drafts: drafts, at: at,
            overallAt: overallAt, nowAt: nowAt, askAt: askAt, suggestionsAt: suggestionsAt,
            readyToEndAt: readyToEndAt, ending: ending, keptAt: keptAt ?? self.keptAt
        )
    }

    /// The longest either line may be, in characters: a sentence, not a
    /// report. A longer one is refused rather than cut, so the session learns
    /// the limit from the answer.
    static let longestLine = 300

    /// The longest the owner's message is kept, in characters. Longer is cut
    /// with an ellipsis.
    static let longestAsk = 600

    /// The longest an answer of the agent is kept, in characters. Longer is
    /// cut with an ellipsis. Raised from 4000 so that a long answer keeps
    /// the table at its end: the owner's word of 2026-11-10, «предел
    /// подними».
    static let longestAnswer = 20000

    /// The most answers kept since the owner's last message; past them the
    /// oldest go.
    static let mostAnswers = 12

    /// The most ways to go on a session may offer at once: a few to choose
    /// from, not a menu.
    static let mostSuggestions = 5

    /// The owner's message with its lines as he broke them, cut to
    /// `longestAsk`: each line folded as `line(_:)` folds one, a run of empty
    /// lines kept as one, none at the ends. The owner's word of 2026-11-06,
    /// «а надо ли соединять промпт в одну строку? сессии действительно
    /// игнорируют переводы строк?» — a session reads the breaks; only the
    /// field once joined them.
    /// What stands between two messages of one turn: the record separator,
    /// which no message holds, so the field tells one from the next rather
    /// than from a paragraph of it: «промпты между собой фоном не объединяй.
    /// пусть будет видно, что это разные промпты» (the owner, 2026-11-11).
    static let askSeparator = "\u{1E}"

    /// What opens and what closes the question a picker answer names, in
    /// the message the helper makes of the owner's answer in Claude Code's
    /// picker (`HookSanitizer.pickedAnswer`): the file and the group
    /// separators. No message the owner types holds them, `answerText`
    /// drops every control character, so the window greys exactly the
    /// question and its arrow: «в истории и сводке в строке после пикера
    /// сделай вопрос со стрелкой другим цветом», grey as the time (the
    /// owner, 2026-11-13).
    static let questionStart: Unicode.Scalar = "\u{1C}"
    static let questionEnd: Unicode.Scalar = "\u{1D}"

    /// [text] without the marks of a picker's questions.
    static func withoutQuestionMarks(_ text: String) -> String {
        var kept = String.UnicodeScalarView()
        for scalar in text.unicodeScalars where scalar != questionStart && scalar != questionEnd {
            kept.append(scalar)
        }
        return String(kept)
    }

    /// [after] after [before] and the separator, the oldest words let go
    /// past `longestAsk` with an ellipsis in their place.
    static func glued(_ before: String, _ after: String) -> String {
        let whole = before + askSeparator + after
        guard whole.count > longestAsk else { return whole }
        return "…" + whole.suffix(longestAsk - 1).drop(while: \.isWhitespace)
    }

    /// The agent's answer with its lines as written, cut to `longestAnswer`:
    /// it is Markdown, and the field draws it as text, so an indent, the
    /// spaces in code and the two of a hard break are kept. Line ends are
    /// `\n`, control characters but tabs go ([isDropped]), and empty lines at
    /// the ends;
    /// with [keepingQuestions], the marks of a picker's questions stay, as in
    /// `askText`. See `docs/records/2026-11-10-md-grid-design.md`, «Ответ
    /// в helper».
    static func answerText(_ text: String, keepingQuestions: Bool = false) -> String? {
        var kept = ""
        for scalar in text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n").unicodeScalars
        where scalar == "\n" || scalar == "\t"
            || keepingQuestions && (scalar == questionStart || scalar == questionEnd)
            || !isDropped(scalar) {
            kept.unicodeScalars.append(scalar)
        }
        var lines = kept.split(separator: "\n", omittingEmptySubsequences: false)
        while let first = lines.first, isBlank(first) { lines.removeFirst() }
        while let last = lines.last, isBlank(last) { lines.removeLast() }
        guard !lines.isEmpty else { return nil }
        let whole = lines.joined(separator: "\n")
        guard whole.count > longestAnswer else { return whole }
        return whole.prefix(longestAnswer - 1).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    /// With [keepingQuestions], the marks of a picker's questions stay
    /// (`questionStart`, `questionEnd`): the helper's own, in the message it
    /// makes of a picker answer, and no other control character.
    static func askText(_ text: String, keepingQuestions: Bool = false) -> String? {
        paragraphs(text, longest: longestAsk, keepingQuestions: keepingQuestions)
    }

    /// The words a session armed its scheduler with, or a message to tell
    /// from them, folded as the owner's message is ([askText]) but cut only
    /// where the owner's whole message is (`longestAnswer`): two texts that
    /// part past `longestAsk` cut alike, and an owner's message so close to
    /// the armed words was taken for the program's (task 132's review).
    static func armedText(_ text: String) -> String? {
        paragraphs(text, longest: longestAnswer, keepingQuestions: false)
    }

    private static func paragraphs(_ text: String, longest: Int, keepingQuestions: Bool) -> String? {
        var lines: [String] = []
        for part in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let said = line(String(part), keepingQuestions: keepingQuestions) ?? ""
            if said.isEmpty && (lines.last?.isEmpty ?? true) { continue }
            lines.append(said)
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        guard !lines.isEmpty else { return nil }
        let whole = lines.joined(separator: "\n")
        guard whole.count > longest else { return whole }
        return whole.prefix(longest - 1).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    /// One line: every run of white space and control characters is one
    /// space, the ends trimmed; nothing left is nothing. With
    /// [keepingQuestions], the marks of a picker's questions stay as they
    /// stand.
    static func line(_ text: String, keepingQuestions: Bool = false) -> String? {
        var line = ""
        var gap = false
        for scalar in text.unicodeScalars {
            if keepingQuestions, scalar == questionStart || scalar == questionEnd {
                if gap { line.unicodeScalars.append(" ") }
                line.unicodeScalars.append(scalar)
                gap = false
            } else if CharacterSet.whitespacesAndNewlines.contains(scalar) || isDropped(scalar) {
                gap = !line.isEmpty
            } else {
                if gap { line.unicodeScalars.append(" ") }
                line.unicodeScalars.append(scalar)
                gap = false
            }
        }
        return isBlank(line[...]) ? nil : line
    }

    /// U+200D, which joins the parts of one emoji, and U+200C, which keeps
    /// two letters of a Persian word apart: of the characters of format
    /// these are part of the words (task 502).
    static func isJoiner(_ scalar: Unicode.Scalar) -> Bool { scalar == "\u{200D}" || scalar == "\u{200C}" }

    /// Whether [scalar] goes from the words shown: a control character or
    /// one of format, but the joiners. The window cleans the owner's words
    /// alike (`sentText` in `lib/console/sent_prompts.dart`).
    static func isDropped(_ scalar: Unicode.Scalar) -> Bool {
        CharacterSet.controlCharacters.contains(scalar) && !isJoiner(scalar)
    }

    /// Whether [text] shows nothing: white space, and joiners with nothing
    /// to join.
    static func isBlank(_ text: Substring) -> Bool {
        text.unicodeScalars.allSatisfy { $0.properties.isWhitespace || isJoiner($0) }
    }
}

/// The summaries sessions gave, by session, kept on disk so that a restarted
/// helper still shows them: a session says its summary when its work changes,
/// not every time the helper starts.
///
/// A session is its vendor and the id its agent gave it — the conversation
/// for Claude Code, the thread for Codex — as the phone lease names a holder.
/// A summary nobody renewed for `keptFor`, or what the owner made of it
/// (`sessions.summary_kept`), is forgotten when the book is told so ([keep]).
///
/// A lock of its own: the route writes and the sampling cycle reads, and
/// neither waits on the other's actor.
final class SessionSummaryBook: @unchecked Sendable {
    /// How long a summary is kept without a word from its session.
    static let keptFor: TimeInterval = 3 * 24 * 3600

    /// How long one of a session that is ending is: it waits for the owner to
    /// read its answer, and they may be long in coming (task 530).
    static let endingKeptFor: TimeInterval = 90 * 24 * 3600

    private let url: URL?
    private let lock = NSLock()
    private var entries: [String: SessionSummary] = [:]
    /// The sessions the owner has spoken to in the turn still going: their
    /// next message is glued to the one kept ([setAsk]). In memory only: a
    /// message kept from before a restart may be from any turn.
    private var asked: Set<String> = []
    /// The words each session armed its scheduler with ([armed]), the latest
    /// `armedKept` of them, oldest first. On disk too: a helper restarted
    /// between the arming and the firing took every firing for the owner's
    /// words (task 132).
    private var armedWords: [String: [ArmedWords]] = [:]
    static let armedKept = 16
    /// How long armed words are kept from the last time a session armed
    /// them: a recurring `CronCreate` job expires by itself after 30 days, a
    /// one-shot one and a `ScheduleWakeup` sooner, and then nothing fires
    /// them again.
    static let armedKeptFor: TimeInterval = 31 * 24 * 3600
    /// When each session last took up a step of its own task list
    /// ([staleStep]), and when it was last reminded of its line. In memory
    /// only: a reminder lost to a restart comes again.
    private var stepsTaken: [String: Date] = [:]
    private var reminded: [String: Date] = [:]
    /// What each session said it waits for (`SessionWait`, task 529), on
    /// disk too: a restarted helper neither forgets a wait nor calls again
    /// for one the owner has seen.
    private var waits: [String: SessionWaitState] = [:]

    /// The book kept at `url`, read from it now; none, in memory only. With
    /// no `keptFor` nothing is forgotten before `keep(for:)`: the helper reads
    /// the book before it knows the owner's settings.
    init(url: URL?, now: Date = Date(), keptFor: TimeInterval? = SessionSummaryBook.keptFor) {
        self.url = url
        guard let url, let data = try? Data(contentsOf: url),
              let file = try? Self.decoder.decode(File.self, from: data),
              file.version == File.currentVersion else { return }
        entries = file.summaries.mapValues(Self.withoutForeignWords)
        armedWords = (file.armed ?? [:])
            .mapValues { $0.filter { now.timeIntervalSince($0.at) < Self.armedKeptFor } }
            .filter { !$0.value.isEmpty }
        waits = file.waits ?? [:]
        if let keptFor { keep(for: keptFor, now: now) }
    }

    /// Forgets the summaries and the waits nobody renewed for `span`.
    func keep(for span: TimeInterval, now: Date) {
        lock.withLock {
            entries = entries.filter {
                now.timeIntervalSince($0.value.at) < ($0.value.ending == nil ? span : Self.endingKeptFor)
            }
            waits = waits.filter { now.timeIntervalSince($0.value.touchedAt.date) < span }
        }
    }

    /// The wait of a session, by any of the ids it may go by.
    func wait(vendor: AgentVendor, ids: [String?]) -> SessionWaitState? {
        lock.withLock { ids.lazy.compactMap { $0 }.compactMap { self.waits[Self.key(vendor, $0)] }.first }
    }

    /// The waits the sessions said, by the book's keys.
    var waitsSaid: [String: SessionWaitState] {
        lock.withLock { waits.filter { $0.value.word?.since != nil } }
    }

    /// The owner has seen the call of the wait under [key] that began at
    /// [since].
    func sawWait(_ key: String, since: Date) {
        let snapshot = lock.withLock { () -> File? in
            guard let word = waits[key]?.word, !word.seen, word.since?.date == since else { return nil }
            waits[key]?.word?.seen = true
            return fileLocked()
        }
        if let snapshot { try? write(snapshot) }
    }

    /// Changes the wait of a session and keeps it, on disk when it changed.
    /// Only a session's own word begins one ([creating]): the turns of a
    /// session that never says what it waits for are not kept.
    @discardableResult
    func changeWait(
        vendor: AgentVendor, sessionID: String, at moment: Date, creating: Bool = false,
        _ change: (inout SessionWaitState) -> Void
    ) -> SessionWaitState? {
        let (state, snapshot) = lock.withLock { () -> (SessionWaitState?, File?) in
            let key = Self.key(vendor, sessionID)
            let before = waits[key]
            guard before != nil || creating else { return (nil, nil) }
            var state = before ?? SessionWaitState(touchedAt: moment)
            change(&state)
            guard state != before else { return (state, nil) }
            waits[key] = state
            return (state, fileLocked())
        }
        if let snapshot { try? write(snapshot) }
        return state
    }

    /// A summary whose kept message is not the owner's by today's rule —
    /// a subagent's report an older helper let through — without it.
    private static func withoutForeignWords(_ summary: SessionSummary) -> SessionSummary {
        guard let ask = summary.ask, HookSanitizer.ownersWords(ask) == nil else { return summary }
        return SessionSummary(
            overall: summary.overall, now: summary.now, answers: summary.answers,
            suggestions: summary.suggestions, recommended: summary.recommended, drafts: summary.drafts,
            at: summary.at,
            overallAt: summary.overallAt, nowAt: summary.nowAt, suggestionsAt: summary.suggestionsAt,
            readyToEndAt: summary.readyToEndAt, ending: summary.ending, keptAt: summary.keptAt
        )
    }

    /// The summary of a session, by any of the ids it may go by: a Codex row
    /// is its process's session and the thread a window shows.
    func summary(vendor: AgentVendor, ids: [String?]) -> SessionSummary? {
        lock.withLock {
            ids.lazy.compactMap { $0 }.compactMap { self.entries[Self.key(vendor, $0)] }.first
        }
    }

    /// Keeps what a session said. A line it left out stays as it was, so a
    /// session may say only what it does now; the moment is renewed every
    /// time. Suggestions given replace the ones before, and an empty list
    /// takes them away; the marks of [recommended] and [drafts] go with
    /// them, given or none. Throws when the book cannot be written: the summary
    /// still stands until the helper restarts.
    @discardableResult
    func set(
        vendor: AgentVendor, sessionID: String, overall: String?, now: String?,
        suggestions: [String]? = nil, recommended: [String]? = nil, drafts: [String]? = nil,
        at moment: Date
    ) throws -> SessionSummary {
        let (summary, snapshot) = lock.withLock { () -> (SessionSummary, File) in
            let key = Self.key(vendor, sessionID)
            let before = entries[key]
            let summary = SessionSummary(
                overall: overall ?? before?.overall,
                now: now ?? before?.now,
                ask: before?.ask,
                askBefore: before?.askBefore,
                askBeforeAt: before?.askBeforeAt,
                answers: before?.answers,
                suggestions: suggestions ?? before?.suggestions,
                recommended: suggestions == nil ? before?.recommended : recommended,
                drafts: suggestions == nil ? before?.drafts : drafts,
                at: moment,
                overallAt: overall == nil ? before?.overallAt : moment,
                nowAt: now == nil ? before?.nowAt : moment,
                askAt: before?.askAt,
                suggestionsAt: suggestions == nil ? before?.suggestionsAt : moment,
                readyToEndAt: before?.readyToEndAt,
                ending: before?.ending,
                keptAt: before?.keptAt
            )
            entries[key] = summary
            return (summary, fileLocked())
        }
        try write(snapshot)
        return summary
    }

    /// The word that each session may be ended a turn begun since took back
    /// ([turnBegan]), for one that ended without a word to the owner to give
    /// it back ([turnEndedQuietly]). In memory only: lost to a restart, the
    /// session says it again.
    private var takenBack: [String: Date] = [:]

    /// The sessions that are ending, each by its vendor and its id in lower
    /// case.
    func endings() -> [(vendor: AgentVendor, sessionID: String, ending: SessionEnding)] {
        lock.withLock {
            entries.compactMap { key, summary in
                guard let ending = summary.ending, let colon = key.firstIndex(of: ":"),
                      let vendor = AgentVendor(rawValue: String(key[..<colon]))
                else { return nil }
                return (vendor, String(key[key.index(after: colon)...]), ending)
            }
        }
    }

    /// The session is ending because of [ending], or no longer is (nil). What
    /// it said of being ready before is not about this end.
    @discardableResult
    func setEnding(_ ending: SessionEnding?, vendor: AgentVendor, sessionID: String, at moment: Date) -> SessionSummary? {
        change(vendor, sessionID) { summary in
            guard ending != nil || summary?.ending != nil else { return nil }
            return (summary ?? SessionSummary(overall: nil, now: nil, at: moment))
                .with(ending: ending, readyToEndAt: ending == nil ? summary?.readyToEndAt : nil)
        }
    }

    /// A session with no open work says it may be ended: its end is `offered`
    /// and it is ready for it (`SessionSummary.readyToEndAt`), in one write.
    /// One that is ending already keeps its end. Nil when the owner kept the
    /// session and has not written to it since. Throws when the book cannot be
    /// written: the word still stands until the helper restarts.
    func offerEnd(vendor: AgentVendor, sessionID: String, at moment: Date) throws -> SessionSummary? {
        let written = lock.withLock { () -> (SessionSummary, File)? in
            let key = Self.key(vendor, sessionID)
            let before = entries[key] ?? SessionSummary(overall: nil, now: nil, at: moment)
            guard before.ending != nil || before.keptAt == nil else { return nil }
            let summary = before.with(ending: before.ending ?? .offered(at: moment), readyToEndAt: nil)
                .readyToEnd(at: moment)
            entries[key] = summary
            return (summary, fileLocked())
        }
        guard let (summary, snapshot) = written else { return nil }
        try write(snapshot)
        return summary
    }

    /// The owner keeps a session that is ending: neither its end nor its word
    /// stands, and it offers none till they write to it.
    @discardableResult
    func keep(vendor: AgentVendor, sessionID: String, at moment: Date) -> SessionSummary? {
        change(vendor, sessionID) { summary in
            guard let summary, summary.ending != nil else { return nil }
            takenBack[Self.key(vendor, sessionID)] = nil
            return summary.with(ending: nil, readyToEndAt: nil, keptAt: moment)
        }
    }

    /// A turn of a session that is ending began: what it said in the turn
    /// before stands no longer. The session's summary when that changed it.
    @discardableResult
    func turnBegan(vendor: AgentVendor, sessionID: String) -> SessionSummary? {
        change(vendor, sessionID) { summary in
            guard let summary, summary.ending != nil, let ready = summary.readyToEndAt else { return nil }
            takenBack[Self.key(vendor, sessionID)] = ready
            return summary.with(ending: summary.ending, readyToEndAt: nil)
        }
    }

    /// The turn [turnBegan] took the word back for ended with nothing said to
    /// the owner: the word stands again.
    @discardableResult
    func turnEndedQuietly(vendor: AgentVendor, sessionID: String) -> SessionSummary? {
        change(vendor, sessionID) { summary in
            guard let before = takenBack.removeValue(forKey: Self.key(vendor, sessionID)), let summary,
                  let ending = summary.ending, summary.readyToEndAt == nil, before >= ending.at
            else { return nil }
            return summary.with(ending: ending, readyToEndAt: before)
        }
    }

    /// The turn [turnBegan] took the word back for told the owner something:
    /// the word stays taken back.
    func turnEndedWithWords(vendor: AgentVendor, sessionID: String) {
        _ = lock.withLock { takenBack.removeValue(forKey: Self.key(vendor, sessionID)) }
    }

    /// Puts what [made] makes of a session's summary into the book, under
    /// the lock; nil leaves it as it is.
    private func change(
        _ vendor: AgentVendor, _ sessionID: String, _ made: (SessionSummary?) -> SessionSummary?
    ) -> SessionSummary? {
        let written = lock.withLock { () -> (SessionSummary, File)? in
            let key = Self.key(vendor, sessionID)
            guard let summary = made(entries[key]), summary != entries[key] else { return nil }
            entries[key] = summary
            return (summary, fileLocked())
        }
        guard let (summary, snapshot) = written else { return nil }
        try? write(snapshot)
        return summary
    }

    /// Keeps the owner's latest message to a session, in the book on disk
    /// too, so a restarted helper still shows it: the owner's word of
    /// 2026-11-06, «helper перезапустился и я не вижу мой промпт. может, нам
    /// всё-таки сохранять его на время рестарта?». The session's own
    /// transcript keeps the same words on disk already. A book that cannot be
    /// written still shows the message until the helper restarts.
    ///
    /// Messages said before the session's turn ends ([turnEnded]) are kept
    /// together, at the moment of the last: «что делать, когда несколько
    /// промптов друг за другом? возможно их как-то склеивать до тех пор, пока
    /// сессия не придёт в состояние ожидания ввода?» (the owner, 2026-11-06).
    /// The latest is `ask`, the ones before it `askBefore`, apart by
    /// `SessionSummary.askSeparator`;
    /// past `SessionSummary.longestAsk` their oldest words go.
    ///
    /// [answering]: the owner's answer to a question of the session's own,
    /// not a message that takes it up again. One that is ending goes on
    /// ending, and says anew that it may be ended (task 530).
    @discardableResult
    func setAsk(
        vendor: AgentVendor, sessionID: String, ask: String, at moment: Date, answering: Bool = false
    ) -> SessionSummary {
        let (summary, snapshot) = lock.withLock { () -> (SessionSummary, File) in
            let key = Self.key(vendor, sessionID)
            let before = entries[key]
            // The messages before this one in the turn, glued; the latest
            // stands apart.
            let earlier = asked.contains(key)
                ? before?.ask.map { last in before?.askBefore.map { SessionSummary.glued($0, last) } ?? last }
                : nil
            // Their times, as many as the messages the glue kept.
            let earlierAt = earlier.map { kept in
                Array(
                    ((before?.askBeforeAt ?? []) + [before?.askAt ?? before?.at].compactMap { $0 })
                        .suffix(kept.components(separatedBy: SessionSummary.askSeparator).count)
                )
            }
            asked.insert(key)
            takenBack[key] = nil
            // His message clears the answers to the ones before it: he has
            // read them, and the next stand on their own. And the ways the
            // session offered to go on: they answered the turn he ended. And
            // its word that it may be ended: it goes on.
            let summary = SessionSummary(
                overall: before?.overall, now: before?.now, ask: ask, askBefore: earlier, askBeforeAt: earlierAt,
                at: moment,
                overallAt: before?.overallAt, nowAt: before?.nowAt, askAt: moment,
                ending: answering ? before?.ending : nil
            )
            entries[key] = summary
            return (summary, fileLocked())
        }
        try? write(snapshot)
        return summary
    }

    /// Keeps what the agent said at the end of a turn after the ones since
    /// the owner's last message, in the book on disk too, as his message is
    /// kept: «там надо накапливать ответы до промпта пользователя» (the
    /// owner, 2026-11-09). Past `SessionSummary.mostAnswers` the oldest go.
    /// With [replacingLast], the answer takes the place of the last one: the
    /// guard sent that turn back, and it is one turn with this (task 340).
    @discardableResult
    func setAnswer(
        vendor: AgentVendor, sessionID: String, answer: String, at moment: Date, replacingLast: Bool = false
    ) -> SessionSummary {
        let (summary, snapshot) = lock.withLock { () -> (SessionSummary, File) in
            let key = Self.key(vendor, sessionID)
            let before = entries[key]
            let kept = (before?.answers ?? []).dropLast(replacingLast ? 1 : 0)
            let answers = Array(
                (kept + [SessionAnswer(text: answer, at: moment)])
                    .suffix(SessionSummary.mostAnswers)
            )
            let summary = (before ?? SessionSummary(overall: nil, now: nil, at: moment))
                .with(answers: answers, at: moment)
            entries[key] = summary
            return (summary, fileLocked())
        }
        try? write(snapshot)
        return summary
    }

    /// Remembers words a session armed its own scheduler with: a turn
    /// submitting them later is the program's, not the owner's ([isArmed]).
    /// «посмотри текущий промпт в salume-4. я не писал такого» (the owner,
    /// 2026-11-09). Kept, not spent, when it fires: a `CronCreate` job fires
    /// again and again from one call. In the book on disk too, so a restarted
    /// helper still knows them (task 132); a book that cannot be written
    /// still knows them until the helper restarts.
    func armed(_ words: String, vendor: AgentVendor, sessionID: String, at moment: Date = Date()) {
        let snapshot = lock.withLock { () -> File in
            let key = Self.key(vendor, sessionID)
            var kept = armedWords[key, default: []].filter { $0.words != words }
            kept.append(ArmedWords(words: words, at: moment))
            armedWords[key] = Array(kept.suffix(Self.armedKept))
            return fileLocked()
        }
        try? write(snapshot)
    }

    /// Whether a session armed its scheduler with exactly these words.
    func isArmed(_ words: String, vendor: AgentVendor, sessionID: String) -> Bool {
        lock.withLock { armedWords[Self.key(vendor, sessionID)]?.contains { $0.words == words } ?? false }
    }

    /// The session's turn is over and it waits for the owner again: their
    /// next message stands alone ([setAsk]).
    func turnEnded(vendor: AgentVendor, sessionID: String) {
        _ = lock.withLock { asked.remove(Self.key(vendor, sessionID)) }
    }

    /// How long a working session's «Сейчас» may stand unchanged before it
    /// is reminded of it.
    static let staleAfter: TimeInterval = 10 * 60

    /// How long after a session takes up a step it still has to say so
    /// unreminded: the call that says it may come after the one that took
    /// the step, or beside it and be heard first.
    static let stepGrace: TimeInterval = 60

    /// Why a working session should be reminded of its line «Сейчас», at a
    /// call of one of its tools at [moment], or nil. The owner's word of
    /// 2026-11-15, after a session's line stood for twenty-five minutes over
    /// four tasks of his list: «почему случился недосмотр с set_summary и что
    /// сделать, чтобы такое не повторилось?», then «делай напоминание хука
    /// о старой сводке». The reminder of the owner's message
    /// (`HookBridgeRunner.summaryReminder`) comes only with his messages, and
    /// between them a session works on alone.
    ///
    /// Only a session that has said its line once: it has the tool. Then
    /// either it took up a step of its task list ([tookStep]) and said
    /// nothing in [stepGrace], or its line is [staleAfter] older than the
    /// latest of the line, the owner's message and the last reminder. A
    /// reminder answers both until the session takes another step.
    func staleStep(
        vendor: AgentVendor, sessionID: String, tookStep: Bool, at moment: Date,
        staleAfter: TimeInterval = SessionSummaryBook.staleAfter
    ) -> StaleStep? {
        lock.withLock {
            let key = Self.key(vendor, sessionID)
            guard let summary = entries[key], let nowAt = summary.nowAt else { return nil }
            // A step taken beside the line said just before it is said.
            if tookStep, moment.timeIntervalSince(nowAt) > Self.stepGrace { stepsTaken[key] = moment }
            let last = [nowAt, summary.askAt, reminded[key]].compactMap { $0 }.max() ?? nowAt
            let stale: StaleStep? = if let step = stepsTaken[key], step > last,
                                       moment.timeIntervalSince(step) >= Self.stepGrace {
                .stepTaken
            } else if moment.timeIntervalSince(last) >= staleAfter {
                .unchanged(since: nowAt)
            } else {
                nil
            }
            if stale != nil { reminded[key] = moment }
            return stale
        }
    }

    /// What the book keeps on disk, as it stands; called under [lock].
    private func fileLocked() -> File {
        File(
            version: File.currentVersion, summaries: entries, armed: armedWords.isEmpty ? nil : armedWords,
            waits: waits.isEmpty ? nil : waits
        )
    }

    private func write(_ file: File) throws {
        guard let url else { return }
        let data = try Self.encoder.encode(file)
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let temporary = folder.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString)")
        guard FileManager.default.createFile(
            atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]
        ) else { throw CocoaError(.fileWriteUnknown) }
        guard rename(temporary.path, url.path) == 0 else {
            try? FileManager.default.removeItem(at: temporary)
            throw CocoaError(.fileWriteUnknown)
        }
    }

    private static func key(_ vendor: AgentVendor, _ sessionID: String) -> String {
        SessionTracker.waitKey(vendor, sessionID)
    }

    private struct File: Codable {
        static let currentVersion = 1
        let version: Int
        let summaries: [String: SessionSummary]
        /// [armedWords]; none in a book an older helper wrote, which reads
        /// a book with them and leaves them out.
        let armed: [String: [ArmedWords]]?
        /// [waits]; read and left out as [armed] is.
        let waits: [String: SessionWaitState]?

        init(
            version: Int, summaries: [String: SessionSummary], armed: [String: [ArmedWords]]?,
            waits: [String: SessionWaitState]?
        ) {
            self.version = version
            self.summaries = summaries
            self.armed = armed
            self.waits = waits
        }

        /// Armed words that do not read are none: the summaries beside them
        /// still load, and the next write does not lose them (task 132's
        /// review).
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            version = try container.decode(Int.self, forKey: .version)
            summaries = try container.decode([String: SessionSummary].self, forKey: .summaries)
            armed = try? container.decodeIfPresent([String: [ArmedWords]].self, forKey: .armed)
            waits = try? container.decodeIfPresent([String: SessionWaitState].self, forKey: .waits)
        }
    }

    /// Words a session armed its scheduler with, and when it last did.
    private struct ArmedWords: Codable {
        let words: String
        let at: Date
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
