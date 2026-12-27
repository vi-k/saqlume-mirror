import Foundation

/// Finds in a Bash command line what would write over the helper's own files
/// (`SettingsFileGuard`).
///
/// The line is cut by ``HeavyRunParser/cut(_:)`` and its simple commands are
/// read by ``DeviceCommandParser/segment(_:inString:)``, as the other guards
/// read it. Of the ways through the line it keeps only this much: a variable
/// set for certain holds its last value, one set behind `&&`, `||` or in an
/// `if` or a loop may hold either, and one of its values that leads to a
/// guarded file is enough.
///
/// What it does not know it lets go: a value out of `$(…)`, a folder the line
/// does not show, the arguments of a function, a script in a file.
struct SettingsCommandReader {
    typealias Hit = SettingsFileGuard.Hit

    /// The most values kept of a variable, and made of one word.
    private static let mostValues = 16

    private let files: SettingsFilePaths
    private let home: String?
    /// What each variable may hold; none for one the line does not show.
    private var variables: [String: [String]] = [:]
    private var directory: String?

    init(files: SettingsFilePaths, environment: [String: String]) {
        self.files = files
        home = environment["HOME"]
        for name in ["HOME", "XDG_DATA_HOME"] {
            if let value = environment[name], !value.isEmpty { variables[name] = [value] }
        }
    }

    /// What [command], started in [cwd], would write over first.
    mutating func read(_ command: String, in cwd: String?) -> Hit? {
        directory = cwd
        return read(command, depth: 0)
    }

    private mutating func read(_ command: String, depth: Int) -> Hit? {
        guard depth <= HeavyRunParser.maxNesting else { return nil }
        let (line, bodies) = DeviceCommandParser.takeHeredocs(command)
        /// What the parentheses round this point change for themselves alone.
        var outer: [(array: String?, variables: [String: [String]], directory: String?)] = []
        /// How many `if`, `case` and loops stand open.
        var branches = 0
        var chained = false
        for event in HeavyRunParser.cut(line).events {
            switch event {
            case let .open(array):
                if let array, !array.adds { variables[array.name] = [] }
                outer.append((array?.name, variables, directory))
            case .close:
                guard let last = outer.popLast(), last.array == nil else { continue }
                (variables, directory) = (last.variables, last.directory)
            case let .link(link):
                chained = link == .and || link == .or
            case let .piece(text, _):
                if let array = outer.last?.array {
                    let words = (DeviceCommandParser.shellWords(text) ?? []).flatMap(expanded)
                    variables[array] = Array(((variables[array] ?? []) + words).prefix(Self.mostValues))
                    continue
                }
                if let hit = step(text, bodies: bodies, certain: branches == 0 && !chained, depth: depth) { return hit }
                branches = max(0, branches + Self.nesting(of: text))
            }
        }
        return nil
    }

    /// How many `if`, `case` and loops the words [text] starts with open,
    /// less those they close.
    private static func nesting(of text: String) -> Int {
        var depth = 0
        for word in text.split(whereSeparator: \.isWhitespace) {
            switch word {
            case "if", "while", "until", "for", "case", "select": depth += 1
            case "fi", "done", "esac": depth -= 1
            default: if !DeviceCommandParser.keywords.contains(String(word)) { return depth }
            }
        }
        return depth
    }

    // MARK: - One command

    private mutating func step(_ text: String, bodies: [String], certain: Bool, depth: Int) -> Hit? {
        // Quotes that do not end: the line was read wrong somewhere.
        guard let raw = HeavyRunParser.rawWords(text) else { return nil }
        var kept: [String] = []
        var body: String?
        var index = 0
        while index < raw.count {
            guard let redirection = Redirection(raw[index]) else {
                kept.append(raw[index])
                index += 1
                continue
            }
            index += 1
            var target = redirection.target
            if target.isEmpty {
                guard index < raw.count else { break }
                target = raw[index]
                index += 1
            }
            if redirection.isHeredoc {
                body = target.lastIndex(of: DeviceCommandParser.heredocMark)
                    .flatMap { Int(target[target.index(after: $0)...]) }
                    .flatMap { bodies.indices.contains($0) ? bodies[$0] : nil }
            } else if redirection.isHereString {
                body = unquoted(target)
            } else if redirection.writes, let hit = values(of: unquoted(target)).lazy.compactMap(written).first {
                return hit
            }
        }
        let segment = DeviceCommandParser.segment(kept.joined(separator: " "), inString: false)
        guard let first = segment.words.first else {
            for (name, value) in segment.assignments { set(name, to: values(of: value), certain: certain) }
            return nil
        }
        let words = segment.words.dropFirst().flatMap(expanded)
        let name = DeviceCommandParser.basename(expanded(first).first ?? first)
        switch name {
        case "export", "local", "declare", "typeset", "readonly":
            for word in segment.words.dropFirst() {
                guard let equals = DeviceCommandParser.assignmentSplit(word) else { continue }
                set(String(word[..<equals]), to: values(of: String(word[word.index(after: equals)...])), certain: certain)
            }
            return nil
        case "for", "select":
            guard segment.words.count > 1 else { return nil }
            let list = segment.words.drop { $0 != "in" }.dropFirst()
            variables[segment.words[1]] = Array(list.flatMap(expanded).prefix(Self.mostValues))
            return nil
        case "read":
            for word in segment.words.dropFirst() where !word.hasPrefix("-") { variables[word] = [] }
            return nil
        case "cd", "pushd":
            let target = words.first { !$0.hasPrefix("-") || $0 == "-" } ?? home
            directory = target.flatMap { $0 == "-" || Self.isPattern($0) ? nil : absolute($0) }
            return nil
        default:
            break
        }

        // What a command is run with stays its own.
        let outside = (variables, directory)
        defer { (variables, directory) = outside }
        for (name, value) in segment.assignments { set(name, to: values(of: value), certain: true) }
        for folder in segment.folders { directory = expanded(folder).first.flatMap(absolute) }
        if let script = segment.script { return read(script, depth: depth + 1) }
        if let body, DeviceCommandParser.shells.contains(name) { return read(body, depth: depth + 1) }
        if name == "apply_patch" {
            return PermissionAsk.patchedPaths(in: body ?? words.joined(separator: "\n"))
                .lazy.compactMap(written).first
        }
        for way in ways(of: segment.words.dropFirst()) {
            if let hit = write(by: name, way) { return hit }
        }
        return run(name, Array(segment.words.dropFirst()), body: body, depth: depth)
    }

    /// A script handed to an interpreter in the command itself.
    private mutating func run(_ name: String, _ words: [String], body: String?, depth: Int) -> Hit? {
        guard let language = SettingsScriptReader.Language(program: name),
              let (code, arguments) = language.script(in: words, input: body) else { return nil }
        let whole = language.takesShellVariables(code) ? inserted(code) : code
        for line in SettingsScriptReader.shellLines(in: whole, language) {
            if let hit = read(line, depth: depth + 1) { return hit }
        }
        let reader = SettingsScriptReader(
            language: language, arguments: arguments.map { values(of: $0) },
            files: files, directory: directory, home: home)
        return reader.read(whole)
    }

    // MARK: - The programs that write

    /// The programs that put, move and remove files, and those that edit
    /// them. A name with GNU's `g` before it is the same program.
    private func write(by program: String, _ words: [String]) -> Hit? {
        var name = program
        if name.hasPrefix("g"), Self.gnu.contains(String(name.dropFirst())) { name.removeFirst() }
        switch name {
        case "tee", "sponge", "truncate", "ed", "ex", "patch":
            return operands(words).lazy.compactMap(written).first
        case "sed", "perl", "ruby":
            return Self.editsInPlace(words, after: name == "sed" ? "efl" : "eEfFmMIrCxdD") ? operands(words).lazy.compactMap(written).first : nil
        case "dd":
            return words.lazy.filter { $0.hasPrefix("of=") }.compactMap { written(String($0.dropFirst(3))) }.first
        case "rm", "unlink", "trash":
            let whole = name == "trash" || words.contains { Self.option($0, has: "rR") || $0 == "--recursive" }
            return operands(words).lazy.compactMap { gone($0, whole: whole) }.first
        case "mv":
            let (sources, target) = Self.copies(words, withValue: ["-S", "--suffix"])
            return sources.lazy.compactMap { gone($0, whole: true) }.first ?? landing(sources, in: target, replaces: true)
        case "cp", "ditto", "scp":
            let (sources, target) = Self.copies(words, withValue: name == "scp" ? Self.scpValues : ["-S", "--suffix"])
            return landing(sources, in: target, replaces: false, merges: name == "ditto")
        case "ln":
            let (sources, target) = Self.copies(words, withValue: ["-S", "--suffix"])
            return sources.isEmpty ? nil : landing(sources, in: target, replaces: true)
        case "install":
            guard !words.contains(where: { Self.option($0, has: "d") || $0 == "--directory" }) else { return nil }
            let (sources, target) = Self.copies(words, withValue: Self.installValues)
            return landing(sources, in: target, replaces: true)
        case "rsync":
            guard !words.contains(where: { Self.option($0, has: "n") || $0 == "--dry-run" }) else { return nil }
            let (sources, target) = Self.copies(words, withValue: Self.rsyncValues)
            if let target, words.contains(where: { $0.hasPrefix("--delete") || $0 == "--del" }),
               let folder = absolute(target).flatMap(files.inside) {
                return folder
            }
            return landing(sources, in: target, replaces: true)
        default:
            return nil
        }
    }

    private static let gnu: Set<String> = ["sed", "tee", "truncate", "dd", "rm", "mv", "cp", "ln", "install", "patch"]
    private static let scpValues: Set<String> = ["-P", "-i", "-o", "-c", "-F", "-J", "-l", "-S", "-D", "-X"]
    private static let installValues: Set<String> = ["-m", "-o", "-g", "-f", "-B", "-S", "--mode", "--owner", "--group"]
    private static let rsyncValues: Set<String> = [
        "-e", "--rsh", "-f", "--filter", "--exclude", "--include", "--exclude-from", "--include-from", "--files-from",
        "--chmod", "--chown", "--log-file", "--bwlimit", "--timeout", "--backup-dir", "--suffix", "-T", "--temp-dir",
        "--partial-dir", "--compare-dest", "--copy-dest", "--link-dest", "--max-size", "--min-size", "--out-format",
        "--info", "--port", "-B", "--block-size", "-M", "--remote-option",
    ]

    /// Whether [word] is options of one letter, with one of [letters] among
    /// them.
    private static func option(_ word: String, has letters: String) -> Bool {
        word.hasPrefix("-") && !word.hasPrefix("--") && word.dropFirst().contains(where: letters.contains)
    }

    /// Whether `sed`, `perl` or `ruby` edits its files in place: an `i` among
    /// the letters of an option, before one that takes the rest of the word
    /// for its value, those of [after] (`-e`, `-f`, `-M`).
    private static func editsInPlace(_ words: [String], after: String) -> Bool {
        words.contains { word in
            if word.hasPrefix("--") { return word.hasPrefix("--in-place") }
            guard word.hasPrefix("-") else { return false }
            return word.dropFirst().prefix { !after.contains($0) }.contains("i")
        }
    }

    private func operands(_ words: [String]) -> [String] {
        DeviceCommandParser.operands(words, withValue: [])
    }

    /// The sources and the target of a command that copies: the target is
    /// the last operand, or the folder of `-t`.
    private static func copies(_ words: [String], withValue: Set<String>) -> (sources: [String], target: String?) {
        let folders: Set<String> = ["-t", "--target-directory"]
        // `-t` is a folder only to GNU's `cp`, `mv`, `ln` and `install`.
        let named = !withValue.contains("-S") || withValue.contains("-P") ? [] : folders
        var target: String?
        for (index, word) in words.enumerated() {
            if named.contains(word), index + 1 < words.count { target = words[index + 1] }
            if !named.isEmpty, word.hasPrefix("--target-directory=") {
                target = String(word.dropFirst("--target-directory=".count))
            }
        }
        var operands = DeviceCommandParser.operands(words, withValue: withValue.union(named))
        if target == nil { target = operands.count > 1 ? operands.removeLast() : nil }
        return (operands, target)
    }

    /// What copying [sources] to [target] writes over. A program that
    /// [replaces] puts a new file in the place of the old one, any other
    /// writes into it; one that [merges] lays a folder's own files in the
    /// target, as all do for a source that ends with a slash or `/.`.
    private func landing(_ sources: [String], in target: String?, replaces: Bool, merges: Bool = false) -> Hit? {
        guard let target, let place = absolute(target) else { return nil }
        let itself = Self.isPattern(target) ? files.matching(place, folders: false)
            : replaces ? files.changed(at: place) : files.written(at: place)
        if let itself { return itself }
        guard SettingsFilePaths.isFolder(place) else { return nil }
        for (name, way) in files.ways(from: place) {
            let top = String(way.prefix { $0 != "/" })
            let rest = way.dropFirst(top.count)
            for source in sources {
                // `host:path` shows its name alone.
                let (folder, base) = Self.split(source)
                if base == top, rest.isEmpty { return .file(name) }
                if base == top || (Self.isPattern(base) && fnmatch(base, top, 0) == 0),
                   let folder = absolute(folder), SettingsFilePaths.exists(folder + "/" + way) {
                    return .file(name)
                }
                if merges || source.hasSuffix("/") || source.hasSuffix("/.") || source == ".",
                   let folder = absolute(source), SettingsFilePaths.exists(folder + "/" + way) {
                    return .file(name)
                }
            }
        }
        return nil
    }

    /// The folder [source] lies in and the name it lands by, past a slash at
    /// its end and the host before it.
    private static func split(_ source: String) -> (folder: String, base: String) {
        var source = source[...]
        while source.count > 1, source.last == "/" { source.removeLast() }
        guard let cut = source.lastIndex(where: { $0 == "/" || $0 == ":" }) else { return (".", String(source)) }
        return (String(source[...cut]), String(source[source.index(after: cut)...]))
    }

    // MARK: - Files

    /// [path] opened to be written, or a pattern of such.
    private func written(_ path: String) -> Hit? {
        absolute(path).flatMap { Self.isPattern(path) ? files.matching($0, folders: false) : files.written(at: $0) }
    }

    /// [path] removed or moved away; [whole], with what lies in it.
    private func gone(_ path: String, whole: Bool) -> Hit? {
        guard let place = absolute(path) else { return nil }
        if Self.isPattern(path) { return files.matching(place, folders: whole) }
        return files.changed(at: place) ?? (whole ? files.inside(place) : nil)
    }

    private func absolute(_ path: String) -> String? {
        path.contains("$") || path.contains("`") ? nil : SettingsFilePaths.absolute(path, in: directory, home: home)
    }

    private static func isPattern(_ path: String) -> Bool { path.contains { "*?[".contains($0) } }

    // MARK: - Variables

    private mutating func set(_ name: String, to values: [String], certain: Bool) {
        let before = certain ? [] : variables[name] ?? []
        variables[name] = Array((before + values.filter { !before.contains($0) }).suffix(Self.mostValues))
    }

    /// The words of a command, one set for the first value of each and one
    /// for every other value of each alone.
    private func ways(of words: ArraySlice<String>) -> [[String]] {
        let values = words.map(expanded)
        let first = values.map { $0[0] }
        var ways = [first]
        for (index, other) in values.enumerated() {
            for value in other.dropFirst() {
                var way = first
                way[index] = value
                ways.append(way)
            }
        }
        return ways
    }

    /// The words [word] may stand for: itself when it names no variable, one
    /// for each value of those it names, and itself again when the line does
    /// not show one, so that the words round it keep their places.
    private func expanded(_ word: String) -> [String] {
        let values = values(of: word)
        return values.isEmpty ? [word] : values
    }

    /// As ``expanded(_:)``, with nothing for a word the line does not show.
    private func values(of word: String) -> [String] {
        guard let dollar = word.firstIndex(of: "$") else { return [word] }
        let head = String(word[..<dollar])
        let after = word[word.index(after: dollar)...]
        guard let (values, rest) = variable(after) else { return [] }
        let tails = self.values(of: String(rest))
        return Array(values.flatMap { value in tails.map { head + value + $0 } }.prefix(Self.mostValues))
    }

    /// The values of the variable [text] starts with, past its `$`, and what
    /// stands after it; nil for what is no plain variable.
    private func variable(_ text: Substring) -> (values: [String], rest: Substring)? {
        let braced = text.first == "{"
        let inner = braced ? text.dropFirst() : text
        let name = inner.prefix { $0 == "_" || ($0.isASCII && ($0.isLetter || $0.isNumber)) }
        guard let letter = name.first, !letter.isNumber else { return nil }
        let known = variables[String(name)] ?? []
        guard braced else { return (known, inner[name.endIndex...]) }
        guard let close = inner.firstIndex(of: "}") else { return nil }
        var operation = inner[name.endIndex..<close]
        let rest = inner[inner.index(after: close)...]
        if operation.isEmpty || operation == "[@]" || operation == "[*]" { return (known, rest) }
        // `${F:-value}`, whose braces hold no others.
        if operation.first == ":" { operation = operation.dropFirst() }
        guard let sign = operation.first, sign == "-" || sign == "=" else { return nil }
        return (known.isEmpty ? values(of: String(operation.dropFirst())) : known, rest)
    }

    /// [code] with the variables the shell puts in it, those it shows.
    private func inserted(_ code: String) -> String {
        guard code.contains("$") else { return code }
        var out = ""
        var rest = Substring(code)
        while let dollar = rest.firstIndex(of: "$") {
            out += rest[..<dollar]
            let after = rest[rest.index(after: dollar)...]
            if let (values, tail) = variable(after), let value = values.last {
                out += value
                rest = tail
            } else {
                out += "$"
                rest = after
            }
        }
        return out + rest
    }

    private func unquoted(_ raw: String) -> String {
        DeviceCommandParser.shellWords(raw)?.first ?? ""
    }
}

/// A word that redirects: `>file`, `2>>`, `&>`, `<<TAG`. One in quotes or
/// behind a backslash is a plain word, for the shell and here.
private struct Redirection {
    let operation: Substring
    /// What stands in the same word after it, empty when the next word does.
    let target: String

    init?(_ raw: String) {
        let body = raw.drop { $0.isASCII && $0.isNumber }
        guard body.hasPrefix("<") || body.hasPrefix(">") || raw.hasPrefix("&>") else { return nil }
        operation = body.prefix { "<>&|".contains($0) }
        var rest = body.dropFirst(operation.count)
        // zsh's `>!`, which is `>|`.
        if rest == "!" { rest = rest.dropFirst() }
        target = String(rest)
    }

    var isHereString: Bool { operation == "<<<" }
    var isHeredoc: Bool { operation == "<<" }
    /// `2>&1` and `>&-` write no file of their own.
    var writes: Bool {
        operation.contains(">")
            && !(operation.hasSuffix(">&") && !target.isEmpty && (target == "-" || target.allSatisfy(\.isNumber)))
    }
}
