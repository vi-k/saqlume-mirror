import Foundation

/// The numbers of a tracker's tasks, live and archived, as closed ranges in
/// their order: a tracker has hundreds, and most follow each other.
struct TrackerNumberSet: Equatable, Sendable {
    private(set) var ranges: [ClosedRange<Int>] = []

    init(_ numbers: some Sequence<Int>) {
        for number in Set(numbers).sorted() {
            if let last = ranges.last, last.upperBound + 1 == number {
                ranges[ranges.count - 1] = last.lowerBound...number
            } else {
                ranges.append(number...number)
            }
        }
    }

    func contains(_ number: Int) -> Bool { ranges.contains { $0.contains(number) } }
}

/// A project as the words of another name it (task 527): the names its
/// tasks go by, and the numbers and routine keys its tracker has.
struct TrackerNeighbour: Equatable, Sendable {
    /// The path of its main checkout.
    let project: String
    /// Its short name (`# Sessions {name: …}`), when it has one, and its
    /// folder's, composed (NFC): macOS may keep a folder's letters apart.
    let names: [String]
    let numbers: TrackerNumberSet
    let routines: [String]
}

/// Which tasks the words written in one project name, its own and other
/// projects' (task 527): `#41` is the project's own, `tez#41` and `tez #41`
/// the task 41 of the project tez. The window reads the same rule
/// (`MdNumberLinks`, `lib/markdown/md_inline.dart`); both are held to
/// `protocol/fixtures/tracker-mentions.json`. The design is
/// `docs/records/2026-12-26-other-project-links-design.md`.
struct TrackerMentions: Equatable, Sendable {
    /// Whose task a mention names.
    enum Owner: Equatable, Sendable {
        case own
        case other(String)
    }

    struct Mention: Equatable, Sendable {
        let owner: Owner
        let number: Int
        /// Where it stands in the words, its name included.
        let range: Range<String.Index>
    }

    /// What words name: tasks of the project, or only tasks of others, which
    /// are said to no task here, or nobody.
    enum Named: Equatable, Sendable {
        case nobody
        case own(Set<Int>)
        case onlyOthers

        /// The project's own tasks among them.
        var tasks: Set<Int> {
            guard case .own(let tasks) = self else { return [] }
            return tasks
        }
    }

    private struct Name: Equatable, Sendable {
        let word: String
        let length: Int
        /// The project it names; nil for the one the words are written in.
        let neighbour: Int?
    }

    /// The rule with no name known: `#41` alone names a task, the project's
    /// own. For words the tracker writes itself, and for a desk made with no
    /// daemon beside it.
    static let bare = TrackerMentions(own: [], others: [])

    private let names: [Name]
    private let others: [TrackerNeighbour]

    /// The words of a project called [own] beside [others].
    init(own: [String], others: [TrackerNeighbour]) {
        func name(_ word: String, _ neighbour: Int?) -> Name? {
            let folded = word.precomposedStringWithCanonicalMapping.lowercased()
            return folded.isEmpty ? nil : Name(word: folded, length: word.count, neighbour: neighbour)
        }
        names = own.compactMap { name($0, nil) }
            + others.enumerated().flatMap { place, other in Set(other.names).sorted().compactMap { name($0, place) } }
        self.others = others
    }

    /// The tasks [words] name, in their order. A number in a fenced block, a
    /// code span, a link, an autolink or Claude Code's mark of a pasted
    /// picture (`[Image #1]`) names none, nor one with a leading zero or
    /// letters after it. A bare number names a task of the project whether
    /// its tracker has it or not: words that name a task nobody has are not
    /// said to the one at hand. A line's end is no space: each line of the
    /// owner's is said by itself (the owner's word of 2026-12-08).
    func mentions(in words: String) -> [Mention] {
        var found: [Mention] = []
        var from = words.startIndex
        let whole = NSRange(words.startIndex..., in: words)
        for kept in Self.keptPattern.matches(in: words, range: whole) {
            guard let range = Range(kept.range, in: words) else { continue }
            find(in: words, from..<range.lowerBound, into: &found)
            from = range.upperBound
        }
        find(in: words, from..<words.endIndex, into: &found)
        return found
    }

    /// Whom [words] name.
    func named(in words: String) -> Named {
        let found = mentions(in: words)
        guard !found.isEmpty else { return .nobody }
        let own = Set(found.filter { $0.owner == .own }.map(\.number))
        return own.isEmpty ? .onlyOthers : .own(own)
    }

    /// [words] with each task of the project's own written by its number
    /// alone, `sq #527` as `#527`, and each of another project joined to its
    /// name, `tez #41` as `tez#41`: a reader that passes over `#N` passes
    /// over the first whole and keeps the second as a word.
    func plain(_ words: String) -> String {
        var out = ""
        var from = words.startIndex
        for mention in mentions(in: words) {
            out += words[from..<mention.range.lowerBound]
            let said = words[mention.range]
            switch mention.owner {
            case .own: out += "#\(mention.number)"
            case .other: out += said.replacingOccurrences(of: #"[ \x{A0}]#"#, with: "#", options: .regularExpression)
            }
            from = mention.range.upperBound
        }
        return out + words[from...]
    }

    /// The mentions of [part] of [words], which has no code or link in it.
    private func find(in words: String, _ part: Range<String.Index>, into found: inout [Mention]) {
        guard part.lowerBound < part.upperBound else { return }
        for match in Self.numberPattern.matches(in: words, range: NSRange(part, in: words)) {
            guard let mark = Range(match.range, in: words), let digits = Range(match.range(at: 1), in: words),
                let number = Int(words[digits])
            else { continue }
            let before = words[part.lowerBound..<mark.lowerBound]
            // A name takes nothing of the mention before it: in «App #1#2»
            // of a project whose folder is `App #1` the `#1` is said already.
            let free = found.last?.range.upperBound ?? words.startIndex
            if let named = name(endingAt: before), named.start >= free {
                guard let owner = owner(of: named.names, number: number) else { continue }
                found.append(Mention(owner: owner, number: number, range: named.start..<mark.upperBound))
                continue
            }
            if let last = before.unicodeScalars.last, Self.joins(last, marks: "_/#&") { continue }
            if let last = before.last, Self.isSpace(last), let named = name(endingAt: before.dropLast()),
                named.start >= free, let owner = owner(of: named.names, number: number)
            {
                found.append(Mention(owner: owner, number: number, range: named.start..<mark.upperBound))
            } else {
                found.append(Mention(owner: .own, number: number, range: mark))
            }
        }
    }

    /// The longest known name [text] ends with, not a part of a longer word
    /// or a path, and all the projects it is a name of.
    private func name(endingAt text: Substring) -> (names: [Name], start: String.Index)? {
        var best: (names: [Name], start: String.Index)?
        for name in names {
            if let best, best.names[0].length > name.length { continue }
            guard let start = text.index(text.endIndex, offsetBy: -name.length, limitedBy: text.startIndex),
                text[start...].lowercased() == name.word
            else { continue }
            if let before = text[..<start].unicodeScalars.last, Self.joins(before, marks: "_/#&@.-") { continue }
            if best?.names[0].length == name.length {
                best?.names.append(name)
            } else {
                best = ([name], start)
            }
        }
        return best
    }

    /// Whose task [number] is by [names], one word: the project's own before
    /// all, another's when it is the only one of that name and has the
    /// number; nil when the name chooses none.
    private func owner(of names: [Name], number: Int) -> Owner? {
        if names.contains(where: { $0.neighbour == nil }) { return .own }
        guard names.count == 1, let place = names[0].neighbour, others[place].numbers.contains(number) else {
            return nil
        }
        return .other(others[place].project)
    }

    private static func isSpace(_ character: Character) -> Bool { character == " " || character == "\u{A0}" }

    /// Whether [scalar] before a word makes it a part of a longer one: a
    /// letter or a number (`\p{L}`, `\p{N}`), or one of [marks].
    private static func joins(_ scalar: Unicode.Scalar, marks: String) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
            .decimalNumber, .letterNumber, .otherNumber:
            true
        default:
            marks.unicodeScalars.contains(scalar)
        }
    }

    /// What names no task: a fenced block, a code span, a link, an autolink
    /// and the mark of a pasted picture.
    private static let keptPattern = try! NSRegularExpression(
        pattern:
            #"^[ \t]*(`{3,}|~{3,})[\s\S]*?(?:^[ \t]*\1|\z)|(`+)[\s\S]*?\2|!?\[[^\]]*\]\([^)]*\)|<[^>\s]+>|\[Image #\d+\]"#,
        options: .anchorsMatchLines)

    private static let numberPattern = try! NSRegularExpression(
        pattern: #"#([1-9][0-9]{0,8})(?![\p{L}\p{N}_])"#)
}
