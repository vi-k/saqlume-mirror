import Foundation

/// The functions a command line defines and calls (task 609): where one is
/// defined, and what its body says with a call's arguments put in, for
/// ``HeavyRunParser`` to read as a line written out.
///
/// Not read, and left in the body as written: `$0`, a change of an argument
/// (`${1%.dart}`), zsh's flags and subscripts (`${(f)1}`, `$@[2,-1]`).
enum ShellFunctions {
    struct Definition: Equatable {
        let name: String
        /// Its body with the braces or parentheses round it.
        let body: [HeavyRunParser.Event]
        /// The last event of the definition.
        let end: Int
    }

    // MARK: - Where one is defined

    /// The function the event at [index] begins: `f() { …; }`, `f() (…)`,
    /// `function f { …; }`, each on one line or several. Nil for any other
    /// command, and for a body that does not end.
    static func definition(at index: Int, of events: [HeavyRunParser.Event]) -> Definition? {
        guard case let .piece(text, source) = events[index] else { return nil }
        let words = source.split(whereSeparator: \.isWhitespace)
        var at = words.prefix { DeviceCommandParser.keywords.contains(String($0)) }.count
        let named = at < words.count && words[at] == "function"
        if named { at += 1 }
        guard at < words.count, isName(words[at]) else { return nil }
        let name = String(words[at])
        at += 1
        if at < words.count {
            // `function f {`, its body in the same command.
            guard named, words[at] == "{", let end = end(ofBody: index, in: events, from: at) else { return nil }
            let first = HeavyRunParser.Event.piece(String(dropping(at, of: text)), source: String(dropping(at, of: source)))
            return Definition(name: name, body: [first] + events[(index + 1)..<(end + 1)], end: end)
        }
        var start = index + 1
        func skip(_ event: HeavyRunParser.Event) -> Bool {
            guard start < events.count, events[start] == event else { return false }
            start += 1
            return true
        }
        let bare = skip(.open(array: nil)) && skip(.close)
        guard bare || (named && start == index + 1) else { return nil }
        _ = skip(.link(.end))
        guard start < events.count, let end = end(ofBody: start, in: events, from: 0) else { return nil }
        return Definition(name: name, body: Array(events[start...end]), end: end)
    }

    private static func isName(_ word: Substring) -> Bool {
        word.contains(where: \.isLetter)
            && word.allSatisfy { $0.isLetter || $0.isNumber || "_-.:+@".contains($0) }
    }

    /// Where the body that begins at [start] ends: the parenthesis closed,
    /// or a `}` that begins a command. [skipped] words of the first command
    /// stand before the body.
    private static func end(ofBody start: Int, in events: [HeavyRunParser.Event], from skipped: Int) -> Int? {
        var depth = 0
        if events[start] == .open(array: nil) {
            for index in start..<events.count {
                switch events[index] {
                case .open: depth += 1
                case .close: depth -= 1
                default: continue
                }
                if depth == 0 { return index }
            }
            return nil
        }
        for index in start..<events.count {
            guard case let .piece(_, source) = events[index] else { continue }
            words: for word in source.split(whereSeparator: \.isWhitespace).dropFirst(index == start ? skipped : 0) {
                switch word {
                case "{": depth += 1
                case "}":
                    depth -= 1
                    if depth == 0 { return index }
                    break words
                case _ where word == "time" || DeviceCommandParser.keywords.contains(String(word)): continue
                default: break words
                }
            }
            // The body is no `{ …; }`.
            if depth == 0 { return nil }
        }
        return nil
    }

    private static func dropping(_ words: Int, of text: String) -> Substring {
        var rest = text[...]
        for _ in 0..<words { rest = rest.drop(while: \.isWhitespace).drop { !$0.isWhitespace } }
        return rest
    }

    // MARK: - A call's arguments in it

    static let maxNesting = 32

    /// [source], a simple command of a body, with [arguments] in the place of
    /// `$1`, `"$@"`, `${@:2}`, `${1:-x}` and `$#`. The arguments are the words
    /// of the call as written, their quotes and substitutions on, and what
    /// comes out is written the same way. Substitutions within each other
    /// are read ``maxNesting`` deep.
    static func placed(_ arguments: [String], in source: String, depth: Int = 0) -> String {
        guard depth < maxNesting, source.contains("$") else { return source }
        var out = Out()
        var rest = source[...]
        while let first = rest.first {
            let after = rest.dropFirst()
            switch first {
            case "\\":
                out.text += rest.prefix(2)
                rest = rest.dropFirst(2)
            case "'" where !out.quoted:
                let escapes = out.text.last == "$"
                var end = after.startIndex
                while end < after.endIndex, after[end] != "'" {
                    let next = after.index(after: end)
                    end = escapes && after[end] == "\\" && next < after.endIndex ? after.index(after: next) : next
                }
                end = end < after.endIndex ? after.index(after: end) : end
                out.text += rest[..<end]
                rest = rest[end...]
            case "\"":
                out.quote()
                rest = after
            case "`":
                guard let end = after.firstIndex(of: "`") else { return out.text + rest }
                out.text += "`" + placed(arguments, in: String(after[..<end]), depth: depth + 1) + "`"
                rest = after[after.index(after: end)...]
            case "$" where after.first == "(":
                guard let end = HeavyRunParser.closing(after) else { return out.text + rest }
                out.text += "$(" + placed(arguments, in: String(after[..<end].dropFirst()), depth: depth + 1) + ")"
                rest = after[after.index(after: end)...]
            case "$":
                guard let (value, end) = value(after, arguments, depth) else {
                    out.text.append(first)
                    rest = after
                    continue
                }
                rest = after[end...]
                switch value {
                case let .one(word): out.put(word)
                case let .joined(words) where out.quoted:
                    for (index, word) in words.enumerated() {
                        if index > 0 { out.text.append(" ") }
                        out.put(word)
                    }
                case let .each(words), let .joined(words):
                    if out.quoted {
                        out.putOutside(words.joined(separator: " "), before: &rest)
                    } else {
                        out.text += words.filter { !isEmpty($0) }.joined(separator: " ")
                    }
                }
            default:
                out.text.append(first)
                rest = after
            }
        }
        return out.text
    }

    /// What a parameter stands for.
    private enum Value {
        case one(String)
        /// `$@`, which stays several words in quotes, and `$*`, which is one.
        case each([String])
        case joined([String])
    }

    /// The text written so far.
    private struct Out {
        var text = ""
        /// Whether it is inside double quotes, and whether nothing stands
        /// after the quote that opened them.
        private(set) var quoted = false
        private var opened = 0

        mutating func quote() {
            quoted.toggle()
            text.append("\"")
            opened = quoted ? text.utf8.count : 0
        }

        /// Puts one [word] of a call in.
        mutating func put(_ word: String) {
            if isEmpty(word) { return }
            guard quoted else {
                text += word
                return
            }
            let inner = word.dropFirst().dropLast()
            if !word.hasPrefix("~"), !word.contains(where: { "\"'\\".contains($0) }) {
                text += word
            } else if word.count > 1, word.first == "\"", word.last == "\"", !inner.contains("\"") {
                text += inner
            } else {
                text += "\"" + word + "\""
                opened = text.utf8.count
            }
        }

        /// Puts [words] in where quotes end before them and begin again after
        /// them, with no empty pair of quotes left on either side.
        mutating func putOutside(_ words: String, before rest: inout Substring) {
            if text.utf8.count == opened { text.removeLast() } else { text.append("\"") }
            text += words
            if rest.first == "\"" {
                rest = rest.dropFirst()
                quoted = false
            } else {
                text.append("\"")
                opened = text.utf8.count
            }
        }
    }

    private static func isEmpty(_ word: String) -> Bool { word.isEmpty || word == "\"\"" || word == "''" }

    /// The value of the parameter [text] begins with, its `$` before it, and
    /// where it ends; nil for one that is no argument or is not read.
    private static func value(_ text: Substring, _ arguments: [String], _ depth: Int) -> (Value, Substring.Index)? {
        guard let first = text.first else { return nil }
        guard first == "{" else {
            let end = text.index(after: text.startIndex)
            return plain(text[..<end], arguments).map { ($0, end) }
        }
        guard let close = HeavyRunParser.closing(text.dropFirst(), opened: "{") else { return nil }
        let end = text.index(after: close)
        var inner = text[..<close].dropFirst()
        if inner == "#@" || inner == "#*" { inner = "#" }
        if inner.first == "=" { inner = inner.dropFirst() }
        if let value = plain(inner, arguments) { return (value, end) }
        guard inner.first != "#" else { return nil }
        let number = inner.prefix { ("0"..."9").contains($0) }
        let name = number.isEmpty ? inner.prefix(1) : number
        guard let value = plain(name, arguments) else { return nil }
        var rest = inner[name.endIndex...]
        let colon = rest.first == ":"
        if colon { rest = rest.dropFirst() }
        let (words, isSet): ([String], Bool) = switch value {
        case let .one(word): ([word], Int(name).map { $0 <= arguments.count } ?? false)
        case let .each(words), let .joined(words): (words, !words.isEmpty)
        }
        guard let sign = rest.first else { return nil }
        let holds = isSet && !(colon && words.allSatisfy(isEmpty))
        switch sign {
        case "-", "=": return (holds ? value : .one(placed(arguments, in: String(rest.dropFirst()), depth: depth + 1)), end)
        case "+": return (.one(holds ? placed(arguments, in: String(rest.dropFirst()), depth: depth + 1) : ""), end)
        case "?": return (value, end)
        default: break
        }
        // `${@:2}` and `${@:2:1}`.
        guard colon, number.isEmpty else { return nil }
        let bounds = rest.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
        guard bounds.count < 3, let from = bounds[0], from > 0, let most = bounds.count > 1 ? bounds[1] : .max, most >= 0
        else { return nil }
        let part = Array(arguments.dropFirst(from - 1).prefix(most))
        return (name == "*" ? .joined(part) : .each(part), end)
    }

    private static func plain(_ name: Substring, _ arguments: [String]) -> Value? {
        switch name {
        case "@": return .each(arguments)
        case "*": return .joined(arguments)
        case "#":
            // A word the shell may make none of, or several, is not counted.
            let known = arguments.allSatisfy { !$0.contains { "$`*?[{".contains($0) } }
            return known ? .one(String(arguments.count)) : nil
        default:
            guard name.allSatisfy({ ("0"..."9").contains($0) }), let number = Int(name), number > 0 else { return nil }
            return .one(number <= arguments.count ? arguments[number - 1] : "")
        }
    }
}
