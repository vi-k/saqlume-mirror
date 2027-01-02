import Foundation

/// Whether an entry of the owner's accepts the stage a task waits at, read
/// by its form alone (task 170): the tracker decides, not the session.
///
/// The entry is cut into pieces at commas, full stops, semicolons, dashes
/// (an em or en dash, or a hyphen with spaces around it) and line breaks.
/// One piece is the acceptance, the last but for the skip that may follow
/// it: the word of acceptance and, before or after it, the name of the
/// gate it accepts (task 256: «требования принимаю», «accept
/// requirements»), on the last stage «задачу принимаю» («accept task») as
/// well. A piece naming another stage, or none, accepts nothing. The
/// pieces before it are the owner's remarks; after it stands nothing, or
/// only the skip: a word of skipping and the names of stages ahead, joined
/// by commas or a conjunction, the word before the names or after them
/// («пропусти проектирование и план», «проектирование пропускай»). The last
/// piece may be a word of going on, after the acceptance or after its skip
/// («пробу принимаю, продолжай», task 231): the line accepts and tells a
/// stopped task to go on, [Accepted.goesOn]. A «?»
/// in the piece makes it a question, and no acceptance. Case, spaces, a
/// «!» or «…» at a piece's end and a task's number (#170) do not matter.
///
/// The words are those of the user's language and English, which every
/// user may write in (the owner's word of 2026-12-07). A language written in
/// Cyrillic is read in Latin letters too, in their common spellings.
enum TrackerAcceptance {
    /// An entry that accepts: the owner's remarks before the word, the
    /// keys of the stages ahead the skip names, in their order, and whether
    /// a word of going on ends it (task 231): the tracker reads that word
    /// only once the task stopped at a limit, as [continues] does.
    struct Accepted: Equatable, Sendable {
        let remarks: [String]
        let skips: [String]
        var goesOn = false
    }

    /// The gate an entry is read at (task 256): its stage, nil for an item
    /// on no stage of its cycle; whether it is the cycle's last, where the
    /// word names the item itself («задачу принимаю»); and what the item is.
    struct Gate: Equatable, Sendable {
        let stage: TrackerStage?
        let last: Bool
        var kind: TrackerCycleKind = .task

        /// The gate [key] of [cycle], [kind] an item of it: its stage, and
        /// whether it is the last; an item on no stage of the cycle is on
        /// its last when [closing].
        init(_ key: String?, of cycle: TrackerCycle?, kind: TrackerCycleKind = .task, closing: Bool = false) {
            let stage = key.flatMap { cycle?.stage($0) }
            self.stage = stage
            last = stage.map { $0.id == cycle?.last.id } ?? closing
            self.kind = kind
        }

        init(stage: TrackerStage?, last: Bool, kind: TrackerCycleKind = .task) {
            self.stage = stage
            self.last = last
            self.kind = kind
        }

        /// Whether the word naming the item accepts the gate too: on the
        /// cycle's last stage («задачу принимаю»), and at every gate of a
        /// release (task 290: «выпуск принимаю»), whose words the tracker
        /// reads only at its gate before publishing.
        var namesItem: Bool { last || kind == .release }
    }

    /// The words of one language.
    struct Words: Equatable, Sendable {
        let accept: String
        let skip: [String]
        let and: [String]
        /// The words that tell a task stopped at a stage's limit to go on
        /// (task 72), the first the one a session names.
        let goOn: [String]
        /// The words that tell the session which task to take next, before
        /// its number (task 530): «бери #15».
        let take: [String]
        /// The word that names the task, and the epic, on its last stage,
        /// as the phrase writes it (task 256): «задачу принимаю». Read by
        /// its stem, as a stage's name.
        let task: String
        let epic: String
        /// The word that names a release at its gate (task 290): «выпуск
        /// принимаю».
        let release: String
        /// The words that deny what follows them in a piece («не
        /// принимаю», «do not accept»): a word of acceptance after one is
        /// no acceptance meant (task 256).
        let not: [String]
        /// Whether the phrase writes the name before the word of acceptance
        /// («требования принимаю») or after it («accept requirements»). The
        /// owner may write either.
        let nameFirst: Bool
        /// Written in Cyrillic: read in Latin letters too.
        let cyrillic: Bool

        /// The word naming an item of [kind].
        func item(_ kind: TrackerCycleKind) -> String {
            switch kind {
            case .task: task
            case .epic: epic
            case .release: release
            }
        }
    }

    /// The words of [language]. A new language of the app brings its own
    /// here: the switch has no default.
    static func words(_ language: AppLanguage.Resolved) -> Words {
        switch language {
        case .ru:
            Words(
                accept: "принимаю", skip: ["пропусти", "пропускай"], and: ["и"],
                goOn: ["продолжай", "продолжи"], take: ["бери", "возьми"], task: "задачу", epic: "эпик", release: "выпуск", not: ["не"],
                nameFirst: true,
                cyrillic: true)
        case .en:
            Words(
                accept: "accept", skip: ["skip"], and: ["and"], goOn: ["continue"], take: ["take"], task: "task", epic: "epic",
                release: "release",
                not: [
                    "not", "don't", "don’t", "dont", "doesn't", "doesn’t", "won't", "won’t", "can't", "can’t",
                    "cannot",
                ],
                nameFirst: false, cyrillic: false)
        }
    }

    /// The languages an entry is read in when the user's language is
    /// [language]: it and English.
    static func languages(for language: AppLanguage.Resolved) -> [AppLanguage.Resolved] {
        language == .en ? [.en] : [language, .en]
    }

    /// The phrase that accepts [gate], in the user's [language], after
    /// item [number]'s `#` when given (task 256): «#256 требования
    /// принимаю», «#256 accept requirements», on the last stage «#256
    /// задачу принимаю». The name as the workflow writes it, in lower
    /// case, in Russian as the object of the word ([accusative]: «пробу
    /// принимаю», not «проба принимаю», the owner's word of 2026-12-11);
    /// a gate's `accept` form, when the workflow gives one, comes before
    /// the name in every language, as written but in lower case («ручную
    /// проверку»). One that would not read back («Ревью?») gives way to the
    /// next, the stage's key last. The tracker reads the phrase as it says
    /// it, always.
    static func phrase(number: Int? = nil, gate: Gate, language: AppLanguage.Resolved) -> String {
        let words = words(language)
        let item = words.item(gate.kind)
        var subjects: [String] = []
        if gate.namesItem { subjects.append(item) }
        if let stage = gate.stage {
            if let form = stage.acceptName { subjects.append(form.lowercased()) }
            let name = stage.name.lowercased()
            if words.cyrillic { subjects.append(accusative(name)) }
            subjects += [name, stage.id]
        }
        subjects.append(item)
        func said(_ subject: String) -> String {
            words.nameFirst ? "\(subject) \(words.accept)" : "\(words.accept) \(subject)"
        }
        let subject = subjects.first { parse(said($0), language: language, gate: gate, ahead: [], by: .bare) != nil } ?? item
        return (number.map { "#\($0) " } ?? "") + said(subject)
    }

    /// [name], a stage's name in lower case, as the object of «принимаю»:
    /// the leading adjectives and the first noun after them in the
    /// accusative of a thing, the words after it as written («ручная
    /// проверка кода» → «ручную проверку кода»). A thing's accusative
    /// differs from its nominative only in the feminine singular: «-ая»
    /// and «-яя» become «-ую» and «-юю», «-а» and «-я» become «-у» and «-ю»;
    /// a plural of «-ание», «-ение» («требования», «изменения») keeps its
    /// «-ния». The tracker reads a name by its stems, so either case is
    /// read.
    static func accusative(_ name: String) -> String {
        var done = false
        return name.split(separator: " ", omittingEmptySubsequences: false).map { raw -> String in
            let word = String(raw)
            guard !done else { return word }
            for (from, to) in [("ая", "ую"), ("яя", "юю")] where word.count > 2 && word.hasSuffix(from) {
                return String(word.dropLast(2)) + to
            }
            done = true
            if ["ания", "ения", "яния"].contains(where: word.hasSuffix) { return word }
            for (from, to) in [("а", "у"), ("я", "ю")] where word.count > 1 && word.hasSuffix(from) {
                return String(word.dropLast()) + to
            }
            return word
        }.joined(separator: " ")
    }

    /// The phrase that tells task [number], stopped at a stage's limit, to
    /// go on, in the user's [language]: «#256 продолжай».
    static func continuePhrase(number: Int, language: AppLanguage.Resolved) -> String {
        "#\(number) \(words(language).goOn[0])"
    }

    /// [entry], already without a reply's quote and pictures, read for the
    /// user's [language] at [gate] with [ahead] the stages after it: what
    /// it accepts, or nil when it is no acceptance. Each line is read by
    /// itself (the owner's word of 2026-12-08: «принимаю» on one line, «бери
    /// #143» on the next): the entry accepts when a line does, the other
    /// lines are remarks or words for other tasks, and two lines that
    /// accept with different skips hold the gate. A task of the project's own
    /// that [names] finds in it is no part of the phrase, whichever way it is
    /// written («sq#170 требования принимаю»); one of another project stays
    /// in it as a word, and a phrase with it accepts nothing (task 527).
    static func parse(
        _ entry: String, language: AppLanguage.Resolved, gate: Gate, ahead: [TrackerStage], by names: TrackerMentions
    ) -> Accepted? {
        let read = languages(for: language).map(words)
        var remarks: [String] = []
        var skips: [String]?
        var goesOn = false
        for line in lines(of: entry, by: names) {
            guard let accepted = parse(line: line, read: read, gate: gate, ahead: ahead) else {
                remarks += pieces(of: line)
                continue
            }
            // The same stages named in another order are the same skip
            // (the codex review of task 170, round 4).
            if let skips, Set(skips) != Set(accepted.skips) { return nil }
            skips = accepted.skips
            remarks += accepted.remarks
            goesOn = goesOn || accepted.goesOn
        }
        guard let skips else { return nil }
        return Accepted(remarks: remarks, skips: skips, goesOn: goesOn)
    }

    /// Whether a line of [entry], read as [parse] reads it for the user's
    /// [language], has a word of acceptance as a word of its own in a piece
    /// that neither asks nor denies it (task 256): the owner meant to
    /// accept, and the window offers the press under such an entry [parse]
    /// did not count. A piece with a «?» asks («что я тут принимаю?»), and
    /// one with a word of denial before the word («требования не
    /// принимаю», «do not accept») refuses: neither meant to accept (the
    /// review of task 256, finding 3).
    static func mentionsAccepting(_ entry: String, language: AppLanguage.Resolved) -> Bool {
        let read = languages(for: language).map(words)
        func isAccept(_ word: String) -> Bool { read.contains { same(word, $0.accept, cyrillic: $0.cyrillic) } }
        func isNot(_ word: String) -> Bool {
            read.contains { language in language.not.contains { same(word, $0, cyrillic: language.cyrillic) } }
        }
        return lines(of: entry).contains { line in
            pieces(of: line).contains { piece in
                guard !piece.contains("?") else { return false }
                let words = piece.split(separator: " ").map {
                    $0.trimmingCharacters(in: CharacterSet.letters.union(.decimalDigits).inverted)
                }
                guard let at = words.firstIndex(where: isAccept) else { return false }
                return !words[..<at].contains(where: isNot)
            }
        }
    }

    /// Whether [text] has a word of acceptance, or with [goingOn] one of
    /// going on, of any language the tracker reads, as a word of its own:
    /// a suggestion a session would show the owner (task 256).
    static func mentions(_ text: String, goingOn: Bool = false) -> Bool {
        let read = AppLanguage.Resolved.allCases.map(words)
        return lines(of: text).contains { line in
            pieces(of: line).contains { mentions($0, read.map { goingOn ? $0.goOn : [$0.accept] }, read) }
        }
    }

    /// Whether a word of [piece], trimmed of the signs around it, is one
    /// of the words [said] gives for each language of [read], in its order.
    private static func mentions(_ piece: String, _ said: [[String]], _ read: [Words]) -> Bool {
        piece.split(separator: " ").contains { raw in
            let word = raw.trimmingCharacters(in: CharacterSet.letters.union(.decimalDigits).inverted)
            return zip(said, read).contains { words, language in
                words.contains { same(word, $0, cyrillic: language.cyrillic) }
            }
        }
    }

    /// The lines of [entry] with words, as the owner wrote them, but for a
    /// fenced block of code: a sample in it is no word of theirs (the codex
    /// review of task 170, round 4). With [names], a task's number stands
    /// alone or joined to another project's name (`TrackerMentions.plain`).
    static func lines(of entry: String, by names: TrackerMentions? = nil) -> [String] {
        var code = FencedCode()
        var kept: [String] = []
        for line in entry.split(whereSeparator: \.isNewline).flatMap({ apartFromTheNext(String($0)) }) {
            if code.takes(line) { continue }
            let line = names?.plain(line) ?? line
            if !pieces(of: line).isEmpty { kept.append(line) }
        }
        return kept
    }

    /// [line] as the lines it says (task 530): a line that accepts and ends
    /// with an order to take another task, «#12 задачу принимаю, бери #15»,
    /// is two, for each line is said to the tasks it names and read by
    /// itself. The order is the last piece, a word of taking and numbers
    /// alone, a word such as «задачу» or a project's name before each; with
    /// no word of acceptance before it, or anything after the numbers, the
    /// line is one.
    static func apartFromTheNext(_ line: String) -> [String] {
        let all = NSRange(line.startIndex..., in: line)
        guard let match = nextPattern.firstMatch(in: line, range: all),
              let order = Range(match.range(at: 1), in: line), let verb = Range(match.range(at: 2), in: line),
              let whole = Range(match.range, in: line)
        else { return [line] }
        let read = AppLanguage.Resolved.allCases.map(words)
        let before = String(line[..<whole.lowerBound])
        guard read.contains(where: { words in
            words.take.contains { same(String(line[verb]), $0, cyrillic: words.cyrillic) }
        }), pieces(of: before).contains(where: { mentions($0, read.map { [$0.accept] }, read) })
        else { return [line] }
        return [before, String(line[order])]
    }

    /// The order to take a task that ends a line, after a separator: its
    /// first word is matched against `Words.take`.
    private static let nextPattern: NSRegularExpression = {
        let task = #"(?:[\p{L}\p{N}_-]+\s*)?#[1-9][0-9]{0,8}(?![\p{L}\p{N}_])"#
        return try! NSRegularExpression(
            pattern: #"(?:[,.;—–]|(?<=\s)-(?=\s))\s*((\p{L}+)\s+\#(task)(?:(?:\s*,\s*|\s+)\#(task))*)[\s.!…]*$"#)
    }()

    /// The fenced blocks of code of a text given line by line, as the page
    /// draws them (`mdFenceOpened` and `mdFenceCloses` in
    /// `lib/markdown/md_text.dart`): a block closes at its own mark, at
    /// least as many as opened it and nothing after them, so that a fence
    /// shown inside a longer one is the code's (the review of task 646).
    struct FencedCode {
        private var open: (mark: Unicode.Scalar, count: Int)?

        /// Whether the next line stands in a block.
        var inside: Bool { open != nil }

        /// Takes the next line; whether it is of a block, its fences too, or
        /// a line that starts with code between such marks, which opens none.
        mutating func takes(_ line: String) -> Bool {
            let said = line.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars
            var fence: (mark: Unicode.Scalar, count: Int)?
            if let mark = said.first, mark == "`" || mark == "~" {
                let count = said.prefix { $0 == mark }.count
                if count >= 3 { fence = (mark, count) }
            }
            if let open {
                if let fence, fence.mark == open.mark, fence.count >= open.count, fence.count == said.count {
                    self.open = nil
                }
                return true
            }
            guard let fence else { return false }
            if fence.mark == "~" || !said.dropFirst(fence.count).contains("`") { open = fence }
            return true
        }
    }

    /// [line], one line of an entry, read as [parse] reads an entry: what
    /// it accepts, or nil. The acceptance is the last piece with a word of
    /// acceptance in it: one that does not accept [gate] holds the line.
    private static func parse(line: String, read: [Words], gate: Gate, ahead: [TrackerStage]) -> Accepted? {
        let pieces = Self.pieces(of: line)
        guard let at = pieces.lastIndex(where: { mentions($0, read.map { [$0.accept] }, read) }),
              accepts(pieces[at], read: read, gate: gate)
        else { return nil }
        var remarks = Array(pieces[..<at])
        var tail = Array(pieces[(at + 1)...])
        // A word of going on beside the acceptance, last on the line or just
        // before it: the line goes on too (task 231, and its first review,
        // finding 6).
        let goOn = { (piece: String) in
            !piece.contains("?")
                && read.contains { words in words.goOn.contains { same(piece, $0, cyrillic: words.cyrillic) } }
        }
        var goesOn = false
        if let last = tail.last, goOn(last) {
            tail.removeLast()
            goesOn = true
        }
        if let before = remarks.last, goOn(before) {
            remarks.removeLast()
            goesOn = true
        }
        if tail.isEmpty { return Accepted(remarks: remarks, skips: [], goesOn: goesOn) }
        // A skip asked about is no skip, and no acceptance (the codex
        // review of task 170, finding 4).
        guard !tail.contains(where: { $0.contains("?") }) else { return nil }
        guard let skips = skipped(tail, read: read, ahead: ahead) else { return nil }
        return Accepted(remarks: remarks, skips: skips, goesOn: goesOn)
    }

    /// Whether [entry], already without a reply's quote and pictures,
    /// tells a task stopped at a stage's limit to go on, read for the
    /// user's [language] (tasks 72 and 170): a line of it, each read by
    /// itself as [parse] reads them, ends with a word of going on of that
    /// language or English, the owner's remarks before it on the line.
    static func continues(_ entry: String, language: AppLanguage.Resolved, by names: TrackerMentions) -> Bool {
        let read = languages(for: language).map(words)
        return lines(of: entry, by: names).contains { line in
            guard let last = pieces(of: line).last, !last.contains("?") else { return false }
            return read.contains { words in words.goOn.contains { same(last, $0, cyrillic: words.cyrillic) } }
        }
    }

    /// Whether [entry] is nothing but words of going on (task 292): every
    /// piece of it, task numbers aside, is one, as in «#48 продолжай». Such
    /// an entry lets a task go on and says nothing of an acceptance.
    static func continuesAlone(_ entry: String, language: AppLanguage.Resolved, by names: TrackerMentions) -> Bool {
        onlyContinues(names.plain(entry), read: languages(for: language).map(words))
    }

    /// `continuesAlone` of words whose numbers stand plain already.
    private static func onlyContinues(_ plain: String, read: [Words]) -> Bool {
        let all = pieces(of: plain)
        return !all.isEmpty && all.allSatisfy { piece in
            read.contains { words in words.goOn.contains { same(piece, $0, cyrillic: words.cyrillic) } }
        }
    }

    /// Whether every line of [entry], already without a reply's quote and
    /// pictures, only accepts a gate of [workflow] or lets a task go on
    /// (task 447): the tracker writes what such words decided itself, and
    /// the session owes the feed nothing of them. A remark beside the word
    /// is more than that.
    static func onlyDecides(
        _ entry: String, language: AppLanguage.Resolved, workflow: TrackerWorkflow, by names: TrackerMentions
    ) -> Bool {
        let read = languages(for: language).map(words)
        let all = lines(of: entry, by: names)
        return !all.isEmpty && all.allSatisfy { line in
            onlyContinues(line, read: read)
                || workflow.cycles.contains { kind, cycle in
                    cycle.stages.indices.contains { at in
                        let gate = Gate(cycle.stages[at].id, of: cycle, kind: kind)
                        return parse(line: line, read: read, gate: gate, ahead: Array(cycle.stages[(at + 1)...]))?
                            .remarks.isEmpty ?? false
                    }
                }
        }
    }

    /// Every word of going on of every language, for a session to name:
    /// it names to the owner the one of their language.
    static var everyContinueWord: [String] {
        AppLanguage.Resolved.allCases.flatMap { words($0).goOn }
    }

    // MARK: Pieces

    /// The pieces of [entry]: without task numbers and Claude Code's marks
    /// of a pasted picture (`[Image #1]`), cut at the separators, trimmed of
    /// spaces, quotation marks, «!» and «…», empty ones dropped.
    static func pieces(of entry: String) -> [String] {
        var text = entry
        for (pattern, with) in [(imagePattern, " "), (numberPattern, " "), (dashPattern, "\n")] {
            text = pattern.stringByReplacingMatches(
                in: text, range: NSRange(text.startIndex..., in: text), withTemplate: with)
        }
        let cuts = CharacterSet(charactersIn: ",.;—–\n\r")
        let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "!…«»\"“”„'‘’"))
        return text.components(separatedBy: cuts)
            .map { $0.trimmingCharacters(in: trim).split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { !$0.isEmpty }
    }

    /// Claude Code's mark of a picture pasted into the console: a picture,
    /// not words, and no border of a piece either: «Пока не [Image #1]
    /// принимаю» is one piece (the codex review of task 170, rounds 1
    /// and 2).
    private static let imagePattern = try! NSRegularExpression(pattern: #"\[Image #\d+\]"#)

    /// A task's number, as `TrackerMentions.plain` leaves one of the
    /// project's own: not joined to a word.
    private static let numberPattern = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}_/#&])#[1-9][0-9]{0,8}(?![\p{L}\p{N}_])"#)

    /// A hyphen with spaces (or the entry's edge) around it: a dash. One
    /// inside a word («во-первых») is not.
    private static let dashPattern = try! NSRegularExpression(
        pattern: #"(?:^|(?<=\s))-(?=\s|$)"#, options: .anchorsMatchLines)

    /// Whether [piece] accepts [gate] (task 256): the word of acceptance
    /// of a language of [read] first or last, and the other words, all of
    /// them, the name of the gate's stage, its `accept` form or its key
    /// ([names]), or on the last stage
    /// the item's word («задачу», «task»). No «?» in it.
    private static func accepts(_ piece: String, read: [Words], gate: Gate) -> Bool {
        guard !piece.contains("?") else { return false }
        let words = piece.split(separator: " ").map(String.init)
        guard words.count >= 2, let first = words.first, let last = words.last else { return false }
        func isWord(_ word: String) -> Bool {
            read.contains { same(word, $0.accept, cyrillic: $0.cyrillic) }
        }
        let and = read.flatMap { language in language.and.map { (word: $0, cyrillic: language.cyrillic) } }
        func isAnd(_ word: String) -> Bool { and.contains { same(word, $0.word, cyrillic: $0.cyrillic) } }
        var named: [[String]] = []
        if isWord(last) { named.append(Array(words.dropLast())) }
        if isWord(first) { named.append(Array(words.dropFirst())) }
        let items: [TrackerStage] = gate.namesItem
            ? read.map { language in
                TrackerStage(
                    id: gate.kind.rawValue, name: language.item(gate.kind), gate: true, optional: false, text: "",
                    line: 0)
            }
            : []
        return named.contains { phrase in
            (gate.stage.map { names(phrase, $0, isAnd: isAnd) } ?? false)
                || items.contains { names(phrase, $0, isAnd: isAnd) }
        }
    }

    // MARK: Skip

    /// The keys the skip [tail] names, or nil when [tail] is not a skip
    /// alone: the word of skipping once, first or last, and between it and
    /// the other end only names of stages of [ahead], each naming one,
    /// separated by commas or a conjunction. A conjunction may stand inside
    /// a name («Ревью и проверка»): the names are read every way the
    /// conjunctions may cut them, and the skip names its stages only when
    /// every way that reads gives the same (the codex review of task 170).
    /// A word of anything but letters, digits, apostrophes and dashes
    /// («проектирование👍») is no name.
    private static func skipped(_ tail: [String], read: [Words], ahead: [TrackerStage]) -> [String]? {
        let and = read.flatMap { language in language.and.map { (word: $0, cyrillic: language.cyrillic) } }
        let skip = read.flatMap { language in language.skip.map { (word: $0, cyrillic: language.cyrillic) } }
        func isAnd(_ word: String) -> Bool { and.contains { same(word, $0.word, cyrillic: $0.cyrillic) } }
        func isSkip(_ word: String) -> Bool { skip.contains { same(word, $0.word, cyrillic: $0.cyrillic) } }
        var pieces = tail.map { $0.split(separator: " ").map(String.init) }
        guard pieces.allSatisfy({ piece in
            piece.allSatisfy { word in word.allSatisfy { $0.isLetter || $0.isNumber || "'’-".contains($0) } }
        }) else { return nil }
        guard pieces.flatMap({ $0 }).filter(isSkip).count == 1 else { return nil }
        if let first = pieces.first?.first, isSkip(first) {
            pieces[0].removeFirst()
        } else if let last = pieces.last?.last, isSkip(last) {
            pieces[pieces.count - 1].removeLast()
        } else {
            return nil
        }
        var keys: [String] = []
        for piece in pieces {
            guard let named = named(piece, isAnd: isAnd, ahead: ahead) else { return nil }
            for key in named where !keys.contains(key) { keys.append(key) }
        }
        return keys
    }

    /// The keys of the stages of [ahead] that the words of [piece] name,
    /// cut at its conjunctions every way: nil when no way names a stage
    /// with each part, two ways name different ones, or a part of a way
    /// that reads to the end names several stages (the codex review of task
    /// 170, round 2). Read from the end: what the groups from each
    /// conjunction on name, so that every cut is weighed once per pair of
    /// conjunctions, however many there are.
    private static func named(
        _ piece: [String], isAnd: (String) -> Bool, ahead: [TrackerStage]
    ) -> [String]? {
        guard !piece.isEmpty else { return nil }
        // Group g holds the words between bounds[g] and bounds[g + 1].
        let bounds = [-1] + piece.indices.filter { isAnd(piece[$0]) } + [piece.count]
        let groups = bounds.count - 1
        var from = [Reading](repeating: .none, count: groups + 1)
        from[groups] = .one([])
        for g in stride(from: groups - 1, through: 0, by: -1) {
            var reading = Reading.none
            for h in (g + 1)...groups {
                guard from[h] != .none else { continue }
                let keys = stages(
                    namedBy: Array(piece[(bounds[g] + 1)..<bounds[h]]), ahead: ahead, isAnd: isAnd)
                guard !keys.isEmpty else { continue }
                guard keys.count == 1, case let .one(rest) = from[h] else {
                    reading = .several
                    continue
                }
                switch reading {
                case .none: reading = .one([keys[0]] + rest)
                case let .one(other) where other == [keys[0]] + rest: break
                default: reading = .several
                }
            }
            from[g] = reading
        }
        guard case let .one(keys) = from[0] else { return nil }
        return keys
    }

    /// What words name: nothing, one list of keys, or several.
    private enum Reading: Equatable {
        case none
        case one([String])
        case several
    }

    /// The keys of the stages of [ahead] that [phrase] names. A key written
    /// alone names its stage, whatever another stage's name (the codex
    /// review of task 170).
    private static func stages(
        namedBy phrase: [String], ahead: [TrackerStage], isAnd: (String) -> Bool
    ) -> [String] {
        guard !phrase.isEmpty else { return [] }
        if phrase.count == 1,
           let byKey = ahead.first(where: { $0.id.lowercased() == phrase[0].lowercased() })
        {
            return [byKey.id]
        }
        return ahead.filter { names(phrase, $0, isAnd: isAnd) }.map(\.id)
    }

    /// Whether the words of [phrase] are, all of them, the name of [stage],
    /// its `accept` form (task 256) or its key: every word of the name, or
    /// of the form, given by a word of the phrase and every word of the
    /// phrase giving one, by their stems (`TrackerStageRules.stem`, task
    /// 127), and in Latin letters too;
    /// each word of the phrase gives a word of the name of its own
    /// («design and and plan», «planning and and», the codex review of task
    /// 170, rounds 2 and 3). A conjunction of [isAnd] gives itself in any
    /// case, as where it cuts the names («ПРОЕКТИРОВАНИЕ И ПЛАН», round 3).
    static func names(
        _ phrase: [String], _ stage: TrackerStage, isAnd: (String) -> Bool = { _ in false }
    ) -> Bool {
        if phrase.count == 1, phrase[0].lowercased() == stage.id.lowercased() { return true }
        return ([stage.name] + (stage.acceptName.map { [$0] } ?? [])).contains {
            names(phrase, written: $0, isAnd: isAnd)
        }
    }

    /// Whether the words of [phrase] are, all of them, the words of
    /// [written], a stage's name or its `accept` form, as [names] reads it.
    private static func names(_ phrase: [String], written: String, isAnd: (String) -> Bool) -> Bool {
        let parts = TrackerStageRules.wordRanges(written).map { String(written[$0]) }
        guard !parts.isEmpty, phrase.count <= parts.count else { return false }
        func gives(_ word: String, _ part: String) -> Bool {
            Self.gives(word, part) || (isAnd(word) && isAnd(part) && fold(word) == fold(part))
        }
        guard parts.allSatisfy({ part in phrase.contains { gives($0, part) } }) else { return false }
        var taken = [Bool](repeating: false, count: parts.count)
        func match(_ at: Int) -> Bool {
            guard at < phrase.count else { return true }
            for j in parts.indices where !taken[j] && gives(phrase[at], parts[j]) {
                taken[j] = true
                if match(at + 1) { return true }
                taken[j] = false
            }
            return false
        }
        return match(0)
    }

    /// Whether [word] gives [part], a word of a stage's name, as task 127
    /// read the owner's words: a part with a digit by itself,
    /// one whose stem is shorter than three letters by itself as written,
    /// another by a word starting with its stem; a Cyrillic part by its
    /// Latin spellings too.
    private static func gives(_ word: String, _ part: String) -> Bool {
        let folded = fold(word)
        let partFolded = fold(part)
        if part.contains(where: \.isNumber) { return folded == partFolded }
        let stem = TrackerStageRules.stem(of: part)
        if stem.count < 3 { return word == part || latin(word, matches: part, whole: true) }
        // The Latin spellings of the stem as written: «ё» has its own.
        let written = String(part.lowercased().prefix(stem.count))
        return folded.hasPrefix(stem) || latin(word, matches: written, whole: false)
    }

    // MARK: Letters

    /// [text] in lower case, «ё» as «е».
    static func fold(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "ё", with: "е")
    }

    /// Whether [said] is [word]: folded alike, or, for a Cyrillic [word],
    /// one of its Latin spellings.
    private static func same(_ said: String, _ word: String, cyrillic: Bool) -> Bool {
        fold(said) == fold(word) || (cyrillic && latin(said, matches: word, whole: true))
    }

    /// Whether [said], in Latin letters, spells the Cyrillic [word] whole,
    /// or starts with a spelling of it.
    static func latin(_ said: String, matches word: String, whole: Bool) -> Bool {
        let folded = fold(said)
        guard folded.contains(where: { $0.isLetter }),
              folded.allSatisfy({ !$0.isLetter || ("a"..."z").contains($0) })
        else { return false }
        let letters = word.lowercased()
        guard letters.contains(where: { spellings[$0] != nil }) else { return false }
        var pattern = "^"
        for letter in letters {
            if let options = spellings[letter] {
                pattern += "(?:" + options.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|") + ")"
            } else {
                pattern += NSRegularExpression.escapedPattern(for: String(letter))
            }
        }
        if whole { pattern += "$" }
        return folded.range(of: pattern, options: .regularExpression) != nil
    }

    /// The common Latin spellings of each Cyrillic letter (the
    /// requirements of task 170, «Транслит»): «ь» and «ъ» are left out or
    /// written as an apostrophe, and only they.
    static let spellings: [Character: [String]] = [
        "а": ["a"], "б": ["b"], "в": ["v"], "г": ["g"], "д": ["d"], "е": ["e"], "ё": ["yo", "jo", "e"],
        "ж": ["zh"], "з": ["z"], "и": ["i"], "й": ["y", "j", "i"], "к": ["k"], "л": ["l"],
        "м": ["m"], "н": ["n"], "о": ["o"], "п": ["p"], "р": ["r"], "с": ["s"], "т": ["t"],
        "у": ["u"], "ф": ["f"], "х": ["kh", "h", "x"], "ц": ["ts", "c"], "ч": ["ch"],
        "ш": ["sh"], "щ": ["shch", "sch"], "ъ": ["", "'", "’"], "ы": ["y", "i"], "ь": ["", "'", "’"],
        "э": ["e"], "ю": ["yu", "ju", "iu"], "я": ["ya", "ja", "ia"],
    ]
}
