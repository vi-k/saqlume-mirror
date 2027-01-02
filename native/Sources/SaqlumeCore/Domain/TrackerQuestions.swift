import Foundation

// A session's questions to the owner (task 267): kept in the header's
// `offers` beside the findings, one numbering and one owner of the state,
// and asked and answered by notes of the feed. See
// `docs/records/2026-12-12-awaiting-decision-design.md`.

/// A session's question to the owner, as its note in the feed asks it:
/// `question <number> by <by>: <title>`, an `option:` line for each answer
/// offered, `recommend: <option>[: <reason>]`, `verdict: <words>` when a
/// judge judged it (task 266), `title from:` and `title to:` of a proposal to
/// rename the item (task 669), a blank line and the text.
/// Whether it may go unanswered is the header's word while it is open
/// (`TrackerOfferState.may`), not the note's.
struct TrackerQuestion: Equatable, Sendable {
    let number: Int
    let title: String
    let text: String
    /// The name of the session that asked, as the feed signs it.
    let by: String
    /// The answers offered, none or up to `mostOptions`: the owner may
    /// always answer in their own words.
    var options: [String] = []
    /// The option the session recommends, counted from 1, and why.
    var recommended: Int? = nil
    var reason: String? = nil
    /// What the judge found of it, one line (task 266): then `recommended`
    /// is the judge's.
    var verdict: String? = nil
    /// The titles of a proposal to rename the item (task 669).
    var retitle: TrackerRetitle? = nil

    static let mostOptions = 6
    static let longestOption = 100
}

/// A change of an item's title, from one to the other (task 669).
struct TrackerRetitle: Equatable, Sendable {
    let from: String
    let to: String
}

/// Whose word renamed an item, as the note of it says (task 669): the
/// session's own with its reason, the owner's words it quotes, or the owner's
/// press on question `proposal`.
enum TrackerRenamer: Equatable, Sendable {
    case session(String, reason: String)
    case onWord(by: String, quote: String)
    case owner(proposal: Int)
}

/// How a question ended, as its note in the feed says it.
enum TrackerQuestionEnd: Equatable, Sendable {
    /// The owner pressed the option `number`, counted from 1.
    case option(Int, String)
    /// The owner answered in their own words.
    case words(String)
    /// The owner answered in the feed or in the console, and session `by`
    /// closed the question with their words, `quote`.
    case onWord(by: String, answer: String, quote: String)
    case withdrawn(by: String, reason: String)
    case lapsed(TrackerQuestionLapse)

    /// What the header says of a question that ended so.
    var state: TrackerOfferState {
        switch self {
        case .option, .words, .onWord: .answered
        case .withdrawn: .withdrawn
        case .lapsed: .lapsed
        }
    }
}

/// Why a question nobody answered is no longer asked: the owner accepted
/// the stage (its key), closed the item, or deleted the question; a proposal
/// of a title, also when the title changed or another was proposed (task 669).
enum TrackerQuestionLapse: Equatable, Sendable {
    case accepted(stage: String)
    case closed
    case deleted
    case retitled
    case replaced
}

struct TrackerQuestionOutcome: Equatable, Sendable {
    let question: Int
    let end: TrackerQuestionEnd
}

extension TrackerOfferState {
    /// What the owner decides on a finding; the rest are states only.
    static let decisions: Set<TrackerOfferState> = [.task, .fix, .drop]

    /// A state of a question, not of a finding.
    var isQuestion: Bool {
        switch self {
        case .open, .task, .fix, .drop, .edit, .accepted, .rejected, .replaced: false
        case .ask, .may, .title, .answered, .withdrawn, .lapsed: true
        }
    }

    /// A state of a periodic task's edit (task 334). `lapsed` is a
    /// question's too: a periodic task holds no questions.
    var isEdit: Bool {
        switch self {
        case .edit, .accepted, .rejected, .replaced: true
        case .open, .task, .fix, .drop, .ask, .may, .title, .answered, .withdrawn, .lapsed: false
        }
    }

    /// Whether it still waits for the owner.
    var isOpen: Bool { self == .open || self == .ask || self == .may || self == .title }
}

extension TrackerDocument {
    /// The numbers of the questions the owner has to answer, in order: what
    /// keeps the item on its stage (`tracker_question_open`).
    var openQuestions: [Int] { offers.filter { $0.value == .ask }.keys.sorted() }

    /// The numbers of the open questions the owner may leave unanswered:
    /// they keep nothing, and the next acceptance takes them away.
    var optionalQuestions: [Int] { offers.filter { $0.value == .may }.keys.sorted() }

    /// The numbers of the open proposals of a title (task 669): they keep
    /// nothing, and only a close or another title takes them away.
    var titleProposals: [Int] { offers.filter { $0.value == .title }.keys.sorted() }
}

extension TrackerFormat {
    static func questionNote(_ question: TrackerQuestion) -> String {
        // The name ends at the first `: `, as an offer's does.
        let name = line(question.by).replacingOccurrences(of: ": ", with: " - ")
        var note = "question \(question.number) by \(name): \(line(question.title))\n"
        for option in question.options { note += "\(optionPrefix)\(line(option))\n" }
        if let recommended = question.recommended {
            note += "\(questionRecommendPrefix)\(recommended)"
            let reason = question.reason.map(line) ?? ""
            note += reason.isEmpty ? "\n" : ": \(reason)\n"
        }
        if let verdict = question.verdict.map(line), !verdict.isEmpty { note += "\(questionVerdictPrefix)\(verdict)\n" }
        if let retitle = question.retitle {
            note += "\(titleFromPrefix)\(line(retitle.from))\n\(titleToPrefix)\(line(retitle.to))\n"
        }
        return note + "\n" + question.text.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    /// The question a note of the feed asks, nil for any other entry. A
    /// recommendation of no option of it is none.
    static func question(in entry: TrackerEntry) -> TrackerQuestion? {
        guard entry.author == "note" else { return nil }
        var lines = entry.text.replacingOccurrences(of: "\r\n", with: "\n").scalarComponents(separatedBy: "\n")
        guard let first = lines.first, let said = groups(questionPattern, first), let number = Int(said[0])
        else { return nil }
        lines.removeFirst()
        var options: [String] = []
        while let next = lines.first, next.hasPrefix(optionPrefix) {
            options.append(String(next.dropFirst(optionPrefix.count)))
            lines.removeFirst()
        }
        var recommended: Int?
        var reason: String?
        if let next = lines.first, next.hasPrefix(questionRecommendPrefix) {
            let rest = next.dropFirst(questionRecommendPrefix.count)
            let digits = rest.prefix { $0.isASCII && $0.isNumber }
            if let option = Int(digits), option >= 1, option <= options.count {
                recommended = option
                let tail = rest.dropFirst(digits.count)
                if tail.hasPrefix(": ") {
                    let why = tail.dropFirst(2).trimmingCharacters(in: .whitespaces)
                    if !why.isEmpty { reason = why }
                }
            }
            lines.removeFirst()
        }
        var verdict: String?
        if let next = lines.first, next.hasPrefix(questionVerdictPrefix) {
            let said = next.dropFirst(questionVerdictPrefix.count).trimmingCharacters(in: .whitespaces)
            if !said.isEmpty { verdict = said }
            lines.removeFirst()
        }
        var retitle: TrackerRetitle?
        if lines.count > 1, lines[0].hasPrefix(titleFromPrefix), lines[1].hasPrefix(titleToPrefix) {
            retitle = TrackerRetitle(
                from: String(lines[0].dropFirst(titleFromPrefix.count)),
                to: String(lines[1].dropFirst(titleToPrefix.count)))
            lines.removeFirst(2)
        }
        return TrackerQuestion(
            number: number, title: said[2],
            text: lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines),
            by: said[1], options: options, recommended: recommended, reason: reason, verdict: verdict,
            retitle: retitle)
    }

    /// The item's questions in the order their notes stand in the feed,
    /// each number once, by its first note.
    static func questions(in doc: TrackerDocument) -> [TrackerQuestion] {
        var seen: Set<Int> = []
        return doc.entries.compactMap(question(in:)).filter { seen.insert($0.number).inserted }
    }

    static func questionEndNote(_ outcome: TrackerQuestionOutcome) -> String {
        let question = "question \(outcome.question)"
        func name(_ by: String) -> String { line(by).replacingOccurrences(of: ": ", with: " - ") }
        switch outcome.end {
        case .option(let number, let option):
            return "\(question) answered by the owner: option \(number): \(line(option))"
        case .words(let words):
            return "\(question) answered by the owner in words:\n\(words.trimmingCharacters(in: .whitespacesAndNewlines))"
        case .onWord(let by, let answer, let quote):
            return "\(question) answered by \(name(by)) on the owner's word: \(line(answer))\n"
                + quote.trimmingCharacters(in: .whitespacesAndNewlines)
        case .withdrawn(let by, let reason):
            return "\(question) withdrawn by \(name(by)): \(line(reason))"
        case .lapsed(.accepted(let stage)): return "\(question) lapsed: stage \(line(stage)) accepted"
        case .lapsed(.closed): return "\(question) lapsed: closed"
        case .lapsed(.deleted): return "\(question) lapsed: deleted"
        case .lapsed(.retitled): return "\(question) lapsed: title changed"
        case .lapsed(.replaced): return "\(question) lapsed: another title proposed"
        }
    }

    /// How a question ended as a note of the feed says it, nil for any
    /// other entry.
    static func questionEnd(in entry: TrackerEntry) -> TrackerQuestionOutcome? {
        guard entry.author == "note" else { return nil }
        let text = entry.text.replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let cut = text.firstIndex(of: "\n")
        let first = cut.map { String(text[..<$0]) } ?? text
        let rest = cut.map { text[text.index(after: $0)...].trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        guard let head = groups(questionEndPattern, first), let number = Int(head[0]) else { return nil }
        let said = head[1]
        let end: TrackerQuestionEnd
        if said == "answered by the owner in words:" {
            end = .words(rest)
        } else if let option = groups(optionAnswerPattern, said), let chosen = Int(option[0]) {
            end = .option(chosen, option[1])
        } else if let word = groups(wordAnswerPattern, said) {
            end = .onWord(by: word[0], answer: word[1], quote: rest)
        } else if let taken = groups(withdrawnPattern, said) {
            end = .withdrawn(by: taken[0], reason: taken[1])
        } else if said == "lapsed: closed" {
            end = .lapsed(.closed)
        } else if said == "lapsed: deleted" {
            end = .lapsed(.deleted)
        } else if said == "lapsed: title changed" {
            end = .lapsed(.retitled)
        } else if said == "lapsed: another title proposed" {
            end = .lapsed(.replaced)
        } else if let stage = groups(lapsedPattern, said) {
            end = .lapsed(.accepted(stage: stage[0]))
        } else {
            return nil
        }
        return TrackerQuestionOutcome(question: number, end: end)
    }

    /// The owner's words an answer note carries: their own, without the
    /// lines they quote (`withoutQuotes`), or the option
    /// they pressed with the question it answers, since «yes» alone says
    /// nothing. Nil for any other entry, and for an answer a session closed
    /// on the owner's word: that word is an entry of theirs already.
    static func ownersAnswer(in entry: TrackerEntry, of doc: TrackerDocument) -> String? {
        guard let outcome = questionEnd(in: entry) else { return nil }
        switch outcome.end {
        case .words(let words): return withoutQuotes(words)
        case .option(_, let option):
            let question = questions(in: doc).first { $0.number == outcome.question }
            // A press on a proposed title is done as it is pressed: no word
            // of theirs for anything else (task 669).
            if question?.retitle != nil { return nil }
            return question.map { "\($0.title) — \(option)" } ?? option
        case .onWord, .withdrawn, .lapsed: return nil
        }
    }

    /// The note of an item renamed by a session or by a press on its proposal
    /// (task 669): who and why, then the old title after `- ` and the new
    /// after `+ `, as the note of an edited request has its lines.
    static func renamedNote(_ by: TrackerRenamer, _ retitle: TrackerRetitle) -> String {
        func name(_ by: String) -> String { line(by).replacingOccurrences(of: ": ", with: " - ") }
        let head = switch by {
        case .session(let by, let reason): "renamed by \(name(by)): \(line(reason))"
        case .onWord(let by, let quote): "renamed by \(name(by)) on the owner's word: \(line(quote))"
        case .owner(let proposal): "renamed by the owner: question \(proposal)"
        }
        return "\(head)\n- \(line(retitle.from))\n+ \(line(retitle.to))"
    }

    private static func line(_ text: String) -> String {
        singleLine(text).trimmingCharacters(in: .whitespaces)
    }

    private static func groups(_ pattern: NSRegularExpression, _ text: String) -> [String]? {
        guard let match = pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
    }

    private static let optionPrefix = "option: "
    private static let questionRecommendPrefix = "recommend: "
    private static let questionVerdictPrefix = "verdict: "
    private static let titleFromPrefix = "title from: "
    private static let titleToPrefix = "title to: "
    private static let questionPattern = try! NSRegularExpression(
        pattern: #"^question ([1-9][0-9]{0,8}) by (.+?): (.*)$"#)
    private static let questionEndPattern = try! NSRegularExpression(
        pattern: #"^question ([1-9][0-9]{0,8}) ((?:answered by|withdrawn by|lapsed:) ?.+)$"#)
    private static let optionAnswerPattern = try! NSRegularExpression(
        pattern: #"^answered by the owner: option ([1-9]): (.*)$"#)
    private static let wordAnswerPattern = try! NSRegularExpression(
        pattern: #"^answered by (.+?) on the owner's word: (.*)$"#)
    private static let withdrawnPattern = try! NSRegularExpression(pattern: #"^withdrawn by (.+?): (.*)$"#)
    private static let lapsedPattern = try! NSRegularExpression(pattern: #"^lapsed: stage (.+) accepted$"#)
}
