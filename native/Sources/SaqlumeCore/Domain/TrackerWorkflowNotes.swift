import Foundation

/// The owner's notes of a stage in a workflow file (task 103): rules the
/// owner made of their words before returns, as a list under the stage's own
/// `### Owner's notes`, each line ending in a comment that names the return
/// it came of; and comments naming returns the owner let go. Sessions read
/// the rules as the stage's text, the comments drop out before they do. See
/// `docs/records/2026-12-06-returns-to-stage-text-design.md`.
enum TrackerWorkflowNotes {
    /// A return: its task, its time as the feed writes it,
    /// `YYYY-MM-DD HH:MM:SS ±HH:MM` (without the seconds before task 164,
    /// and the offset before task 163), and its number among the task's
    /// returns to the stage at that time, from 1 (task 163): a feed kept no
    /// seconds before, and two returns may share one.
    /// The stage is the section it stands in. Two keys of one task and
    /// number are one return when their times with an offset name one
    /// moment, however spelled (`10:20 +00:00`, `10:20:00 +00:00`,
    /// `13:20 +03:00`; review of task 164, finding 5); times without one
    /// are one when spelled alike.
    struct Key: Hashable, Sendable {
        let task: Int
        let at: String
        let nth: Int
        /// The moment [at] names, when it says its offset; else [at].
        private let instant: String

        init(task: Int, at: String, nth: Int = 1) {
            self.task = task
            self.at = at
            self.nth = nth
            if TrackerFormat.hasOffset(at), let moment = TrackerFormat.moment(at, zone: .gmt) {
                instant = "\(moment.timeIntervalSince1970)"
            } else {
                instant = at
            }
        }

        static func == (lhs: Key, rhs: Key) -> Bool {
            lhs.task == rhs.task && lhs.nth == rhs.nth && lhs.instant == rhs.instant
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(task)
            hasher.combine(nth)
            hasher.combine(instant)
        }

        /// As a mark writes it: the minute, and `/n` after it from the
        /// second return of the minute on; a mark without is the first.
        var spelled: String { nth > 1 ? "\(at)/\(nth)" : at }
    }

    /// A rule of a stage: its text, the return it came of, when it was
    /// written, as a feed writes a time (task 163), and the returns to the
    /// stage the feed had in that minute then (`seen`, each by its task and
    /// number, at the rule's time): a return of the minute not among them
    /// came after it. A mark from before task 163 names none.
    struct Rule: Equatable, Sendable {
        let text: String
        let key: Key
        let added: String
        var seen: Set<Key> = []

        /// Whether return [key], at moment [at], came after the rule was
        /// written at moment [added]: a later minute, or the rule's own
        /// minute and not seen then. Never the rule's own return, nor one
        /// written without its offset when the rule has one: that was
        /// written before task 163, so before the rule, whatever zone reads
        /// it now (review of task 163, finding 3).
        func isAfter(_ key: Key, at: Date, added: Date) -> Bool {
            if key == self.key { return false }
            if !TrackerFormat.hasOffset(key.at), TrackerFormat.hasOffset(self.added) { return false }
            if at > added { return true }
            return at == added && !seen.contains(Key(task: key.task, at: self.added, nth: key.nth))
        }
    }

    /// What a stage's section says of returns: its rules in order, and the
    /// returns let go.
    struct Marks: Equatable, Sendable {
        var rules: [Rule] = []
        var dismissed: Set<Key> = []

        /// The return is a rule or let go: it is offered no more.
        func knows(_ key: Key) -> Bool { dismissed.contains(key) || rules.contains { $0.key == key } }
    }

    /// What the owner's press does: a rule written, a rule taken out, a
    /// return let go.
    enum Action: String, Equatable, Sendable {
        case add, drop, dismiss
    }

    /// The file a stage's notes stand in: a workflow file, its stages under
    /// the task heading; or a type's own file (task 424), every `##` under
    /// its one `#` heading a stage of its cycle.
    enum Kind: Equatable, Sendable {
        case workflow, type
    }

    /// The most rules a stage keeps.
    static let maximum = 10
    /// The longest rule, in characters, as a reason to pass a stage over.
    static let maximumLength = 500

    /// The heading the rules stand under, in the app's language when it is
    /// made; either is read.
    static func heading(_ language: AppLanguage.Resolved) -> String {
        switch language {
        case .ru: "Замечания владельца"
        case .en: "Owner's notes"
        }
    }

    private static let headings: Set<String> = ["### Замечания владельца", "### Owner's notes"]

    /// [date] in [zone] as a feed writes a time, with its offset (task
    /// 163), as `TrackerStageJourney.time` reads it back.
    static func stamp(_ date: Date, zone: TimeZone) -> String {
        TrackerFormat.entryTime(date, zone: zone)
    }

    /// [text] as a rule's one line: line breaks become spaces, runs of
    /// spaces one, the ends trimmed. Empty, longer than [maximumLength] or
    /// with a comment mark in it is no rule (`badNote`).
    static func note(_ text: String) throws -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !line.isEmpty, line.count <= maximumLength, !line.contains("<!--"), !line.contains("-->")
        else { throw TrackerRefusal.badNote }
        return line
    }

    /// The rules and the let-go returns of [stage]'s sections of the task
    /// cycle in [file]; none without one. A rule counts where a session
    /// reads it: one inside a comment is none.
    static func marks(in file: String, stage: TrackerStage, kind: Kind = .workflow) -> Marks {
        let place = Place(file, stage: stage, kind: kind)
        var marks = Marks()
        for section in place.sections {
            for index in section {
                let line = place.lines[index]
                // A mark in a code block is an example, not a mark.
                guard place.outsideCode(index) else { continue }
                if let rule = rule(line), place.visible(index) { marks.rules.append(rule) }
                for key in dismissed(line) { marks.dismissed.insert(key) }
            }
        }
        return marks
    }

    /// Whether [file] has a section of [stage] in its task cycle, a type's
    /// file in its own: where a rule of the stage stands without a section
    /// made for it (task 424).
    static func hasSection(of stage: TrackerStage, in file: String, kind: Kind = .workflow) -> Bool {
        !Place(file, stage: stage, kind: kind).sections.isEmpty
    }

    /// [file] with [text] as a new rule of [stage], made of return [key] at
    /// [added], the feed having returns [seen] to the stage in that minute:
    /// last under the stage's notes heading, which is made at the
    /// section's end when there is none; in an addition with no section of
    /// the stage, a section is made at the end of the task cycle, of a
    /// type's file at its end. A stage
    /// with [maximum] rules takes none more (`stageNotesFull`), a return
    /// that is a rule or let go is not made one (`workflowChanged`).
    static func adding(
        _ text: String, key: Key, added: String, seen: Set<Key> = [], stage: TrackerStage, to file: String,
        kind: Kind = .workflow, language: AppLanguage.Resolved
    ) throws -> String {
        let note = try note(text)
        let marks = marks(in: file, stage: stage, kind: kind)
        if marks.knows(key) { throw TrackerRefusal.workflowChanged }
        if marks.rules.count >= maximum { throw TrackerRefusal.stageNotesFull(stage.id) }
        let saw = seen.sorted { ($0.task, $0.nth) < ($1.task, $1.nth) }
            .map { "#\($0.task)" + ($0.nth > 1 ? "/\($0.nth)" : "") }
        let line =
            "- \(note) <!-- rule #\(key.task) \(key.spelled), added \(added)"
            + (saw.isEmpty ? "" : ", seen " + saw.joined(separator: " ")) + " -->"
        return try inserting(line, stage: stage, into: file, kind: kind, language: language, under: true)
    }

    /// [file] with the rule of return [key] taken out of [stage]'s section,
    /// and the return let go in its place, so it is not offered again. A
    /// notes heading left with nothing under it goes too; returns let go on
    /// the rule's line stay let go. No such rule is `workflowChanged`.
    static func dropping(_ key: Key, stage: TrackerStage, from file: String, kind: Kind = .workflow) throws -> String {
        let place = Place(file, stage: stage, kind: kind)
        var found: (number: Int, index: Int)?
        for (number, section) in place.sections.enumerated() where found == nil {
            if let index = section.first(where: {
                rule(place.lines[$0])?.key == key && place.outsideCode($0) && place.visible($0)
            }) {
                found = (number, index)
            }
        }
        guard let (number, index) = found else { throw TrackerRefusal.workflowChanged }
        var lines = place.lines
        let others = dismissed(lines[index])
        lines.remove(at: index)
        var left = Place(place.closed(lines), stage: stage, kind: kind)
        if number < left.sections.count, let heading = left.notesHeading(in: left.sections[number]) {
            let block = left.notesBlock(from: heading, in: left.sections[number])
            if !((heading + 1)..<block.upperBound).contains(where: { left.visible($0) }) {
                left.lines.remove(at: heading)
                if heading > 0, heading < left.lines.count,
                    left.lines[heading - 1].allSatisfy(\.isWhitespace)
                {
                    left.lines.remove(at: heading - 1)
                }
            }
        }
        var text = left.text
        for other in others + [key] {
            text = try dismissing(other, stage: stage, in: text, kind: kind, language: .en)
        }
        return text
    }

    /// [file] with return [key] let go in [stage]'s section: a comment under
    /// the notes, or at the section's end. A return let go or made a rule
    /// already leaves the file as it is.
    static func dismissing(
        _ key: Key, stage: TrackerStage, in file: String, kind: Kind = .workflow, language: AppLanguage.Resolved
    ) throws -> String {
        if marks(in: file, stage: stage, kind: kind).knows(key) { return file }
        return try inserting(
            dismissedMark(key), stage: stage, into: file, kind: kind, language: language, under: false)
    }

    // MARK: - Lines

    private static func dismissedMark(_ key: Key) -> String {
        "<!-- dismissed #\(key.task) \(key.spelled) -->"
    }

    /// A feed's time, with its offset since task 163 and its seconds since
    /// task 164.
    private static let stampPattern = "(" + TrackerFormat.timeText + ")"
    /// A return's minute, and its number in the minute after a `/`: as
    /// many digits as the route lets a number have, `Int32.max` (review of
    /// task 163, finding 10).
    private static let returnPattern = stampPattern + #"(?:/(\d{1,10}))?"#
    private static let seenPattern = #"#\d{1,10}(?:/\d{1,10})?"#
    private static let rulePattern = try! NSRegularExpression(
        pattern: #"^- (.*?)\s*<!-- rule #(\d+) "# + returnPattern + ", added " + stampPattern
            + "(?:, seen ((?:" + seenPattern + ")(?: " + seenPattern + ")*))? -->")
    private static let dismissedPattern = try! NSRegularExpression(
        pattern: #"<!-- dismissed #(\d+) "# + returnPattern + " -->")
    private static let commentPattern = try! NSRegularExpression(pattern: "<!--.*?-->")

    private static func rule(_ line: String) -> Rule? {
        let range = NSRange(line.startIndex..., in: line)
        guard let match = rulePattern.firstMatch(in: line, range: range) else { return nil }
        func group(_ n: Int) -> String {
            Range(match.range(at: n), in: line).map { String(line[$0]) } ?? ""
        }
        guard let task = Int(group(2)), let nth = number(group(4)) else { return nil }
        // Other comments on the line before the mark are not the rule's text.
        let said = group(1)
        let text = commentPattern.stringByReplacingMatches(
            in: said, range: NSRange(said.startIndex..., in: said), withTemplate: ""
        ).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let added = group(5)
        var seen: Set<Key> = []
        for one in group(6).split(separator: " ") {
            let parts = one.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
            guard let task = Int(parts[0]), let nth = number(parts.count > 1 ? String(parts[1]) : "") else {
                return nil
            }
            seen.insert(Key(task: task, at: added, nth: nth))
        }
        return Rule(text: text, key: Key(task: task, at: group(3), nth: nth), added: added, seen: seen)
    }

    /// A return's number in its minute as a mark writes it: none is the
    /// first; nil for none a mark writes.
    private static func number(_ text: String) -> Int? {
        guard !text.isEmpty else { return 1 }
        guard let nth = Int(text), nth >= 1 else { return nil }
        return nth
    }

    private static func dismissed(_ line: String) -> [Key] {
        let range = NSRange(line.startIndex..., in: line)
        return dismissedPattern.matches(in: line, range: range).compactMap { match in
            guard let task = Range(match.range(at: 1), in: line).flatMap({ Int(line[$0]) }),
                let at = Range(match.range(at: 2), in: line).map({ String(line[$0]) }),
                let nth = number(Range(match.range(at: 3), in: line).map { String(line[$0]) } ?? "")
            else { return nil }
            return Key(task: task, at: at, nth: nth)
        }
    }

    /// [line] put into [stage]'s section: last under its notes heading, or,
    /// with none, [under] a new one at the section's end, else at the end.
    private static func inserting(
        _ line: String, stage: TrackerStage, into file: String, kind: Kind, language: AppLanguage.Resolved,
        under: Bool
    ) throws -> String {
        var place = Place(file, stage: stage, kind: kind)
        let notes = "### " + heading(language)
        // A rule goes after the last line a session reads, ahead of the
        // marks of returns let go; such a mark, after the last line of all.
        func last(in range: Range<Int>) -> Int {
            place.lastText(in: range, visible: under)
        }
        if let section = place.section {
            if let heading = place.notesHeading(in: section) {
                place.insert([line], at: last(in: place.notesBlock(from: heading, in: section)) + 1)
            } else {
                let at = last(in: (section.lowerBound - 1)..<section.upperBound) + 1
                place.insert(under ? ["", notes, line] : [line], at: at)
            }
            return place.text
        }
        guard place.extends else {
            throw TrackerRefusal.workflowBroken("it has no section of stage \(stage.id)")
        }
        var made = ["", "## \(stage.name) {id: \(stage.id)}"]
        made += under ? ["", notes, line] : [line]
        if let cycle = place.taskCycle {
            place.insert(made, at: place.lastText(in: cycle, visible: false) + 1)
        } else {
            let name = language == .ru ? "Задача" : "Task"
            place.insert(
                ["", "# \(name)"] + made, at: place.lastText(in: 0..<place.lines.count, visible: false) + 1)
        }
        return place.text
    }

    /// Where [stage] stands in a file's lines: its sections of the task
    /// cycle found as an addition finds them — by its key when the heading
    /// has one, else by name, then by the key the name gives. In a type's
    /// file the cycle is the whole file: its `#` heading is the type's.
    private struct Place {
        var lines: [String]
        /// Each line as a session reads it, nil in a code block
        /// (`TrackerWorkflowScan.outside`).
        private let outside: [String?]
        /// The stage's sections, each its lines after its heading up to the
        /// next heading, in order.
        let sections: [Range<Int>]
        /// The task cycle's lines after its heading, up to the next cycle;
        /// a type's file whole.
        let taskCycle: Range<Int>?
        let extends: Bool
        /// The code block left open to the file's end
        /// (`TrackerWorkflowScan.openFence`).
        private let openFence: (line: Int, closing: String)?
        /// The `<!--` left as text (`TrackerWorkflowScan.keptOpeners`).
        private let keptOpeners: [(line: Int, at: Int)]
        /// `TrackerWorkflowScan.commentOpen`.
        private let commentOpen: [Bool]
        /// The file's line break, and whether it ended in one.
        private let lineBreak: String
        private let endsInBreak: Bool

        /// The section written to: the last, since a later one, as a
        /// `replace`, may cover what an earlier one says.
        var section: Range<Int>? { sections.last }

        init(_ file: String, stage: TrackerStage, kind: Kind) {
            lineBreak = file.contains("\r\n") ? "\r\n" : "\n"
            let text = file.replacingOccurrences(of: "\r\n", with: "\n")
            var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            endsInBreak = text.hasSuffix("\n")
            if endsInBreak { lines.removeLast() }
            self.lines = lines
            let scan = TrackerWorkflowScan(text)
            outside = scan.outside
            openFence = scan.openFence
            keptOpeners = scan.keptOpeners
            commentOpen = scan.commentOpen
            if case .extends = scan.mark { extends = true } else { extends = false }
            let quiet: TrackerWorkflowReading.Warn = { _, _ in }
            var sections: [Range<Int>] = []
            var cycle: Range<Int>? = kind == .type ? 0..<lines.count : nil
            var inTasks = kind == .type
            for (place, heading) in scan.headings.enumerated() {
                let start = heading.line  // the line after the heading, 0-based
                let end = scan.headings[(place + 1)...].first.map { $0.line - 1 } ?? lines.count
                // A type's one `#` is its name; its parse refuses another.
                if heading.level == 1, kind == .type { continue }
                if heading.level == 1 {
                    inTasks = TrackerWorkflowReading.cycle(heading, warn: quiet)?.kind == .task
                    if inTasks, cycle == nil {
                        let next = scan.headings[(place + 1)...].first { $0.level == 1 }
                        cycle = start..<(next.map { $0.line - 1 } ?? lines.count)
                    }
                    continue
                }
                guard inTasks else { continue }
                let tags = TrackerWorkflowReading.sectionTags(heading, warn: quiet) { _ in false }
                if tags.isEvent { continue }
                let found =
                    if let id = tags.id {
                        id == stage.id
                    } else {
                        heading.name.lowercased() == stage.name.lowercased()
                            || TrackerSlug.make(heading.name) == stage.id
                    }
                if found { sections.append(start..<end) }
            }
            self.sections = sections
            taskCycle = cycle
        }

        var text: String { closed(lines) }

        /// [new] put in at [index]. Past the start of a code block left open
        /// to the file's end, the block is closed first, or a session would
        /// read [new] as code (task 169). A `<!--` left as text above is
        /// written `<!\--`, which Markdown shows the same: the `-->` of a mark
        /// in [new] would end it as a comment and hide all between (task
        /// 169's review). After a line a comment goes on past, [new] goes in
        /// where the comment ends, not inside it; a heading after its end on
        /// that line goes to a line of its own, so [new] stays in this
        /// section.
        mutating func insert(_ new: [String], at index: Int) {
            var index = index
            while index > 0, index < lines.count, index - 1 < commentOpen.count, commentOpen[index - 1] {
                if index < outside.count, let seen = outside[index],
                    seen.trimmingCharacters(in: .whitespaces).hasPrefix("#"),
                    let end = lines[index].range(of: "-->")
                {
                    let line = lines[index]
                    lines[index] = String(line[..<end.upperBound])
                    lines.insert(String(line[end.upperBound...]), at: index + 1)
                    index += 1
                    break
                }
                index += 1
            }
            for line in Set(keptOpeners.map(\.line)) where line < index && line < lines.count {
                let offsets = keptOpeners.filter { $0.line == line }.map(\.at)
                lines[line] = TrackerWorkflowScan.escapingOpeners(lines[line], at: offsets)
            }
            let closing = openFence.flatMap { index > $0.line ? [$0.closing] : nil } ?? []
            lines.insert(contentsOf: closing + new, at: index)
        }

        /// [lines] as a file, ending as this one did.
        func closed(_ lines: [String]) -> String {
            lines.joined(separator: lineBreak) + (endsInBreak ? lineBreak : "")
        }

        /// Whether a session reads anything of line [index]: something is
        /// left of it without its comments; a code block's text is read.
        func visible(_ index: Int) -> Bool {
            let seen = index < outside.count ? (outside[index] ?? lines[index]) : lines[index]
            return !seen.allSatisfy(\.isWhitespace)
        }

        /// Whether line [index] is read as text: neither in a code block
        /// nor the file's mark.
        func outsideCode(_ index: Int) -> Bool {
            index < outside.count && outside[index] != nil
        }

        /// The notes heading of [section], as the reader takes a `###`.
        func notesHeading(in section: Range<Int>) -> Int? {
            section.first { index in
                guard index < outside.count, let line = outside[index], line.hasPrefix("### ") else {
                    return false
                }
                return headings.contains(line.trimmingCharacters(in: .whitespaces))
            }
        }

        /// The lines from the notes heading to the next `###` the reader
        /// takes, or [section]'s end.
        func notesBlock(from heading: Int, in section: Range<Int>) -> Range<Int> {
            let next = ((heading + 1)..<section.upperBound).first { index in
                index < outside.count && outside[index]?.hasPrefix("### ") == true
            }
            return heading..<(next ?? section.upperBound)
        }

        /// The last line of [range] with something on it, [visible] to a
        /// session when asked; the line before the range when none has.
        func lastText(in range: Range<Int>, visible: Bool) -> Int {
            range.last { visible ? self.visible($0) : !lines[$0].allSatisfy(\.isWhitespace) }
                ?? range.lowerBound - 1
        }
    }
}
