import Foundation

/// Finds in a short script what would write over the helper's own files
/// (`SettingsFileGuard`): one a command hands to an interpreter itself, by
/// `-c` or `-e` or as a heredoc.
///
/// The script is not run and not parsed whole. It is cut into words, and the
/// calls that write are looked for, those with a guarded file where they take
/// their target. A file is known by a string that names it and by a variable
/// set to such, not by one that holds what was read of it: a script that
/// reads the settings and writes a report elsewhere goes.
struct SettingsScriptReader {
    typealias Hit = SettingsFileGuard.Hit

    enum Language: Equatable {
        case python, node, ruby, perl, osascript

        init?(program: String) {
            switch program {
            case _ where program.hasPrefix("python"): self = .python
            case "node", "deno", "bun": self = .node
            case "ruby": self = .ruby
            case "perl": self = .perl
            case "osascript": self = .osascript
            default: return nil
            }
        }

        /// The script among the [words] after the interpreter, or [input],
        /// what it is given to read, and the script's own arguments; nil for
        /// one in a file.
        func script(in words: [String], input: String?) -> (code: String, arguments: [String])? {
            var pieces: [String] = []
            var index = 0
            while index < words.count {
                let word = words[index]
                if self == .node, index == 0, word == "eval", words.count > 1 { return (words[1], Array(words.dropFirst(2))) }
                guard word.hasPrefix("-"), word != "-" else { break }
                index += 1
                if word == "--" { break }
                if let glued = codeOption(word) {
                    if !glued.isEmpty {
                        pieces.append(glued)
                    } else if index < words.count {
                        pieces.append(words[index])
                        index += 1
                    }
                    // What stands after python's `-c` is the script's.
                    if self == .python { break }
                } else if takesValue(word) {
                    if self == .python, word == "-m" { return nil }
                    index += 1
                }
            }
            if !pieces.isEmpty { return (pieces.joined(separator: "\n"), Array(words.dropFirst(index))) }
            guard let input, index == words.count || words[index] == "-" else { return nil }
            return (input, Array(words.dropFirst(index + 1)))
        }

        /// What an option that hands the script over holds of it in its own
        /// word, empty when the script is the next word; nil for another.
        private func codeOption(_ word: String) -> String? {
            switch self {
            case .python:
                guard !word.hasPrefix("--"), let at = word.firstIndex(of: "c"),
                      !word[..<at].contains(where: { "WXm".contains($0) }) else { return nil }
                return String(word[word.index(after: at)...])
            case .node:
                return ["-e", "--eval", "-p", "--print", "-pe"].contains(word) ? "" : nil
            case .ruby, .perl:
                guard !word.hasPrefix("--"), let at = word.firstIndex(where: { $0 == "e" || $0 == "E" }),
                      !word[..<at].contains(where: { "IMmrCxi".contains($0) }) else { return nil }
                return String(word[word.index(after: at)...])
            case .osascript:
                return word == "-e" ? "" : nil
            }
        }

        private func takesValue(_ word: String) -> Bool {
            switch self {
            case .python: ["-m", "-W", "-X"].contains(word)
            case .node: ["-r", "--require", "--import"].contains(word)
            case .ruby, .perl: word == "-I"
            case .osascript: word == "-l"
            }
        }

        /// Whether `$NAME` in [code] can only be the shell's. Perl's and
        /// Ruby's own variables look the same when the script sets them.
        func takesShellVariables(_ code: String) -> Bool {
            switch self {
            case .python, .node, .osascript: true
            case .perl, .ruby: !code.contains("my $") && !code.contains("our $")
            }
        }

        var hasBareCalls: Bool { self == .perl || self == .ruby }
        fileprivate var comment: String? {
            switch self {
            case .python, .ruby, .perl: "#"
            case .node: "//"
            case .osascript: "--"
            }
        }
    }

    let language: Language
    /// The script's own arguments, each with the values it may hold.
    let arguments: [[String]]
    let files: SettingsFilePaths
    let directory: String?
    let home: String?

    /// The command lines [code] hands to a shell as one string: AppleScript's
    /// `do shell script`, `os.system` and its like.
    static func shellLines(in code: String, _ language: Language) -> [String] {
        let tokens = tokens(of: code, language)
        return tokens.indices.compactMap { index in
            guard case let .word(name) = tokens[index] else { return nil }
            var next = index + 1
            if language != .osascript {
                guard shellCalls.contains(name) else { return nil }
                if tokens.indices.contains(next), tokens[next] == .mark("(") { next += 1 }
            } else if name != "script" {
                return nil
            }
            guard tokens.indices.contains(next), case let .string(line) = tokens[next] else { return nil }
            return line
        }
    }

    private static let shellCalls: Set<String> = [
        "system", "popen", "Popen", "run", "call", "check_call", "check_output", "getoutput", "exec", "execSync",
    ]

    func read(_ code: String) -> Hit? {
        let tokens = Self.tokens(of: code, language)
        let strings = tokens.compactMap { if case let .string(text) = $0 { text } else { nil } }
        let folder = files.folder.split(separator: "/").suffix(2).joined(separator: "/")
        let namesFolder = directory.flatMap(files.inside) != nil
            || strings.joined(separator: "/").contains(folder)
        var script = Script(reader: self, tokens: tokens, namesFolder: namesFolder)
        return script.firstWrite()
    }

    /// The guarded file the string [text] names, or a folder round them.
    ///
    /// What a language puts into a string (`f"{home}/…"`) is cut off with all
    /// before it: a file is known by the end of its path. By its bare name
    /// it is known only when the script names their folder too.
    fileprivate func hit(_ text: String, namesFolder: Bool) -> Hit? {
        let plain = !text.contains { "{}$".contains($0) }
        if plain, let path = SettingsFilePaths.absolute(text, in: directory, home: home) {
            if let hit = files.written(at: path) { return hit }
            if text.hasPrefix("/") || text.hasPrefix("~"), let folder = files.inside(path) { return folder }
        }
        var end = text.lastIndex { "{}".contains($0) }.map { text[text.index(after: $0)...] } ?? text[...]
        if let dollar = end.lastIndex(of: "$") {
            end = end[end.index(after: dollar)...].drop { $0 == "_" || $0.isLetter || $0.isNumber }
        }
        let tail = end.split(separator: "/", omittingEmptySubsequences: true).joined(separator: "/")
        guard plain || end.hasPrefix("/"),
              let name = SettingsFileGuard.names.first(where: { tail == $0 || tail.hasSuffix("/" + $0) }) else { return nil }
        if tail == name { return namesFolder ? .file(name) : nil }
        return (files.folder + "/" + name).hasSuffix("/" + tail) ? .file(name) : nil
    }

    fileprivate func hit(argument number: Int) -> Hit? {
        guard arguments.indices.contains(number) else { return nil }
        return arguments[number].lazy.compactMap {
            SettingsFilePaths.absolute($0, in: directory, home: home).flatMap(files.written)
        }.first
    }

    // MARK: - Cutting

    fileprivate enum Token: Equatable {
        case string(String)
        case word(String)
        case mark(Character)
        case line
    }

    /// The words, strings and marks of [code]; spaces and comments dropped.
    /// Perl's `$name` and `@name` are their names.
    private static func tokens(of code: String, _ language: Language) -> [Token] {
        let text = Array(code)
        var tokens: [Token] = []
        var index = 0
        func starts(_ word: String, at place: Int) -> Bool {
            text[place...].starts(with: word)
        }
        while index < text.count {
            let character = text[index]
            if character.isNewline {
                tokens.append(.line)
                index += 1
            } else if character.isWhitespace {
                index += 1
            } else if let comment = language.comment, character == comment.first, starts(comment, at: index) {
                while index < text.count, !text[index].isNewline { index += 1 }
            } else if character == "\"" || character == "'" || (character == "`" && language == .node) {
                let triple = language == .python && starts(String(repeating: character, count: 3), at: index)
                let width = triple ? 3 : 1
                var value = ""
                var place = index + width
                var ended = false
                while place < text.count {
                    if text[place] == "\\", place + 1 < text.count {
                        value.append(text[place + 1])
                        place += 2
                    } else if triple ? starts(String(repeating: character, count: 3), at: place) : text[place] == character {
                        ended = true
                        break
                    } else if text[place].isNewline, !triple, language == .python || (language == .node && character != "`") {
                        break
                    } else {
                        value.append(text[place])
                        place += 1
                    }
                }
                // A quote that does not end is no string: an apostrophe in a
                // pattern or a comment read as code.
                if ended {
                    tokens.append(.string(value))
                    index = place + width
                } else {
                    index += 1
                }
            } else if character == "_" || character.isLetter || character.isNumber {
                let start = index
                while index < text.count, text[index] == "_" || text[index].isLetter || text[index].isNumber { index += 1 }
                let word = String(text[start..<index])
                // A string's prefix: `f"…"`, `rb'…'`.
                if language == .python, index < text.count, text[index] == "\"" || text[index] == "'",
                   word.count <= 2, word.lowercased().allSatisfy({ "rbfu".contains($0) }) { continue }
                tokens.append(.word(word))
            } else {
                if !(character == "$" || character == "@") || language == .python { tokens.append(.mark(character)) }
                index += 1
            }
        }
        return tokens
    }
}

/// One script being read.
private struct Script {
    typealias Hit = SettingsFileGuard.Hit
    typealias Token = SettingsScriptReader.Token

    let reader: SettingsScriptReader
    let tokens: [Token]
    let namesFolder: Bool
    /// The variables that hold a guarded file.
    private var known: [String: Hit] = [:]
    /// The places inside the parentheses of a call, up to a `;` or a brace.
    private let inCall: [Bool]

    init(reader: SettingsScriptReader, tokens: [Token], namesFolder: Bool) {
        self.reader = reader
        self.tokens = tokens
        self.namesFolder = namesFolder
        var depth = 0
        inCall = tokens.map { token in
            let inside = depth > 0
            switch token {
            case .mark("("): depth += 1
            case .mark(")"): depth = max(0, depth - 1)
            case .mark(";"), .mark("{"), .mark("}"): depth = 0
            default: break
            }
            return inside
        }
    }

    mutating func firstWrite() -> Hit? {
        for index in tokens.indices {
            learn(at: index)
            if let hit = write(at: index) { return hit }
        }
        return nil
    }

    // MARK: Variables

    /// Reads `name = …` and `for name in …` that start at [index].
    private mutating func learn(at index: Int) {
        guard case let .word(name) = tokens[index] else { return }
        if name == "for", case let .word(each)? = token(index + 1), token(index + 2) == .word("in") {
            let list = tokens[(index + 3)...].prefix { $0 != .line && $0 != .mark(":") }
            known[each] = list.indices.compactMap { place in path(tokens[place...place]) }.first
            return
        }
        // Not `==`, `=>`, `+=`, nor a keyword's value in a call.
        guard token(index + 1) == .mark("="), token(index + 2) != .mark("="), token(index + 2) != .mark(">"),
              !isMember(index), !inCall[index] else { return }
        known[name] = path(expression(from: index + 2)) ?? folder(expression(from: index + 2))
    }

    /// What stands from [index] to the end of the statement.
    private func expression(from index: Int) -> ArraySlice<Token> {
        var depth = 0
        var end = index
        while end < tokens.count {
            switch tokens[end] {
            case .mark("("), .mark("["), .mark("{"): depth += 1
            case .mark(")"), .mark("]"), .mark("}"): depth -= 1
            case .line where depth == 0, .mark(";"): return tokens[index..<end]
            default: break
            }
            if depth < 0 { break }
            end += 1
        }
        return tokens[min(index, tokens.count)..<end]
    }

    /// Calls that make a path of a path, and leave it the same file.
    private static let sameFile: Set<String> = [
        "Path", "PosixPath", "PurePath", "join", "expanduser", "expandvars", "resolve", "abspath", "realpath",
        "absolute", "home", "str", "String", "normpath", "normalize", "fspath", "homedir", "getenv", "get", "Pathname",
        "new", "expand_path", "file", "cwd", "joinpath", "to_s", "fetch", "pathToFileURL", "URL", "require",
    ]
    /// Words before a parenthesis that call nothing.
    private static let keywords: Set<String> = [
        "return", "await", "not", "in", "with", "if", "elif", "while", "and", "or", "yield", "print", "assert", "for",
        "else", "unless", "typeof", "my", "var", "let", "const",
    ]
    /// What names another file or a folder by the path it stands after.
    private static let otherFile: Set<String> = ["parent", "parents", "name", "stem", "suffix", "dirname", "basename"]

    /// The guarded file [words], an expression, stands for; nil when it is a
    /// path made of one (`path + ".bak"`) or what was read of it.
    private func path(_ words: ArraySlice<Token>) -> Hit? {
        var found: Hit?
        for index in words.indices {
            let next = index + 1 < words.endIndex ? tokens[index + 1] : nil
            var hit: Hit?
            switch tokens[index] {
            case let .string(text):
                hit = reader.hit(text, namesFolder: namesFolder) ?? Self.interpolated(text).flatMap { known[$0] }
            case let .word(name):
                if next == .mark("("), !Self.sameFile.contains(name), !Self.keywords.contains(name) { return nil }
                if Self.otherFile.contains(name), isMember(index) { return nil }
                if name == "argv" || name == "ARGV" {
                    hit = argument(at: index)
                } else if !isMember(index) {
                    hit = known[name]
                }
            default:
                continue
            }
            // More is joined to it.
            guard case .file? = hit, next != .mark("+"), next != .mark("/") else { continue }
            found = hit
        }
        return found
    }

    /// The folder of the guarded files, or one round it, when [words] are it
    /// alone: nothing is joined to it.
    private func folder(_ words: ArraySlice<Token>) -> Hit? {
        var found: Hit?
        for index in words.indices {
            switch tokens[index] {
            case let .string(text):
                guard found == nil, case let .folder(path)? = reader.hit(text, namesFolder: namesFolder) else { return nil }
                found = .folder(path)
            case let .word(name) where !Self.sameFile.contains(name):
                guard found == nil, case let .folder(path)? = known[name] else { return nil }
                found = .folder(path)
            case .mark("/"), .mark("+"), .mark(","): return nil
            default: continue
            }
        }
        return found
    }

    /// The variable a string is nothing but: `f"{path}"`, `"$path"`,
    /// `${path}`.
    private static func interpolated(_ text: String) -> String? {
        let name = text.drop { "#$@{".contains($0) }.prefix { $0 == "_" || $0.isLetter || $0.isNumber }
        let rest = text[name.endIndex...]
        return !name.isEmpty && name.startIndex != text.startIndex && (rest.isEmpty || rest == "}") ? String(name) : nil
    }

    /// `argv[1]`: what the command gives the script at that place.
    private func argument(at index: Int) -> Hit? {
        guard token(index + 1) == .mark("["), case let .word(text)? = token(index + 2), let number = Int(text),
              token(index + 3) == .mark("]") else { return nil }
        switch reader.language {
        case .ruby, .perl: return reader.hit(argument: number)
        case .node:
            // `node -e` counts from the program alone, `node -` from `-` too.
            return reader.hit(argument: number - 1) ?? reader.hit(argument: number - 2)
        case .python, .osascript: return reader.hit(argument: number - 1)
        }
    }

    // MARK: Calls

    private static let modules: Set<String> = [
        "os", "io", "codecs", "fs", "fsp", "fsPromises", "promises", "shutil", "FileUtils", "File", "IO", "Deno", "Bun",
    ]
    /// Calls that write their first argument, whoever's they are.
    private static let first: Set<String> = [
        "createWriteStream", "writeFile", "writeFileSync", "appendFile", "appendFileSync", "outputFile",
        "outputFileSync", "outputJson", "outputJsonSync", "writeJson", "writeJsonSync", "writeTextFile",
        "writeTextFileSync", "truncateSync", "ftruncateSync", "unlinkSync", "rmSync", "removeSync", "rmtree",
        "binwrite", "rm_f", "rm_r", "rm_rf",
    ]
    /// The same, with names that others have too: only a module's own.
    private static let firstOfModule: Set<String> = ["write", "truncate", "unlink", "remove", "rm", "delete"]
    /// Those of them that take a folder with all in it.
    private static let wholeFolders: Set<String> = [
        "rmtree", "rm_r", "rm_rf", "rmSync", "removeSync", "rm", "remove", "rename", "renameSync", "move", "moveSync", "mv",
    ]
    private static let either: Set<String> = ["renameSync", "moveSync", "renames"]
    private static let eitherOfModule: Set<String> = ["rename", "move", "replace", "mv"]
    private static let last: Set<String> = [
        "copyfile", "copy2", "copyFile", "copyFileSync", "cpSync", "copySync", "copytree", "copy_file",
    ]
    private static let lastOfModule: Set<String> = ["copy", "cp"]
    /// Calls on a path itself.
    private static let own: Set<String> = [
        "write_text", "write_bytes", "unlink", "rename", "write", "delete", "binwrite", "truncate",
    ]

    private static let writers = first.union(firstOfModule).union(either).union(eitherOfModule).union(last)
        .union(lastOfModule).union(own).union(["open", "openSync", "new"])

    /// What the call named at [index] writes over.
    private func write(at index: Int) -> Hit? {
        guard case let .word(name) = tokens[index], Self.writers.contains(name), let arguments = arguments(after: index) else { return nil }
        let receiver = receiver(before: index)
        let isBare = receiver == nil
        var ofModule = isBare
        if let receiver, case let .word(module)? = receiver.last { ofModule = Self.modules.contains(module) }
        func argument(_ number: Int) -> Hit? {
            arguments.indices.contains(number) ? path(arguments[number]) : nil
        }
        if name == "open" || name == "openSync" || name == "new" && receiver?.last == .word("File") {
            if let receiver, !ofModule {
                return Self.opensToWrite(arguments.prefix(1)) ? path(receiver) : nil
            }
            if Self.opensToWrite(arguments.dropFirst()), let hit = arguments.lazy.compactMap(path).first { return hit }
            return redirected(arguments)
        }
        if ofModule || Self.first.contains(name) || Self.either.contains(name), Self.wholeFolders.contains(name),
           let whole = arguments.first.flatMap(folder) {
            return whole
        }
        if Self.first.contains(name) || (ofModule && Self.firstOfModule.contains(name)) { return argument(0) }
        if Self.either.contains(name) || (ofModule && Self.eitherOfModule.contains(name) && (!isBare || name != "replace")) {
            return argument(0) ?? argument(1)
        }
        if Self.last.contains(name) || (ofModule && Self.lastOfModule.contains(name)) { return argument(1) }
        guard let receiver, !ofModule else { return nil }
        // A string's `replace` takes two.
        if name == "replace" { return arguments.count == 1 ? path(receiver) ?? argument(0) : nil }
        if name == "rename" { return path(receiver) ?? argument(0) }
        return Self.own.contains(name) ? path(receiver) : nil
    }

    /// Whether what `open` is given after the path has it write: a mode with
    /// `w`, `a`, `x` or `+`, perl's `>`, or a flag of the system's `open`.
    private static func opensToWrite(_ arguments: ArraySlice<ArraySlice<Token>>) -> Bool {
        let modes = arguments.prefix(2)
        for argument in modes {
            // `encoding="…"` is no mode.
            if case let .word(key)? = argument.first, argument.dropFirst().first == .mark("="),
               key != "mode", key != "flags" { continue }
            for token in argument {
                switch token {
                case let .string(text):
                    let mode = text.prefix { $0 != ":" }.trimmingCharacters(in: .whitespaces)
                    if mode.hasPrefix(">") || mode.hasPrefix("+") { return true }
                    if mode.count <= 4, mode.contains(where: { "wax+".contains($0) }),
                       mode.allSatisfy({ "rwaxbtU+s".contains($0) }) { return true }
                case let .word(flag):
                    if ["O_WRONLY", "O_RDWR", "O_CREAT", "O_TRUNC", "O_APPEND", "WRONLY", "RDWR", "CREAT", "TRUNC", "APPEND"]
                        .contains(flag) { return true }
                default: break
                }
            }
        }
        return false
    }

    /// Perl's `open(F, ">$path")`, the mode and the path in one string.
    private func redirected(_ arguments: [ArraySlice<Token>]) -> Hit? {
        guard reader.language == .perl else { return nil }
        for case let .string(text) in arguments.joined() {
            guard let mark = text.first, mark == ">" || mark == "+" else { continue }
            let target = text.drop { ">+< ".contains($0) }
            if target.hasPrefix("$"), let hit = known[String(target.dropFirst())] { return hit }
            if let hit = reader.hit(String(target), namesFolder: namesFolder) { return hit }
        }
        return nil
    }

    /// The arguments of the call named at [index], those of a call without
    /// parentheses among them where the language has such; nil for no call.
    private func arguments(after index: Int) -> [ArraySlice<Token>]? {
        let opened = token(index + 1) == .mark("(")
        guard opened || (reader.language.hasBareCalls && token(index + 1) != nil) else { return nil }
        var all: [ArraySlice<Token>] = []
        var start = index + (opened ? 2 : 1)
        var place = start
        var depth = 0
        scan: while place < tokens.count {
            switch tokens[place] {
            case .mark("("), .mark("["), .mark("{"): depth += 1
            case .mark(")"), .mark("]"), .mark("}"):
                if depth == 0 { break scan }
                depth -= 1
            case .mark(",") where depth == 0:
                all.append(tokens[start..<place])
                start = place + 1
            case .line where !opened && depth == 0, .mark(";") where !opened: break scan
            case let .word(word) where !opened && depth == 0 && ["or", "do", "if", "unless", "and"].contains(word): break scan
            default: break
            }
            place += 1
        }
        if start < place { all.append(tokens[start..<place]) }
        return all.map { $0.drop { $0 == .line } }
    }

    /// What stands before the dot of the member at [index]: `Path("a")`,
    /// `(folder / "a")`, `shutil`; nil for no member.
    private func receiver(before index: Int) -> ArraySlice<Token>? {
        guard isMember(index) else { return nil }
        let end = index - 1
        var start = end
        while start > 0 {
            switch tokens[start - 1] {
            case .mark(")"), .mark("]"):
                var depth = 0
                repeat {
                    start -= 1
                    if tokens[start] == .mark(")") || tokens[start] == .mark("]") { depth += 1 }
                    if tokens[start] == .mark("(") || tokens[start] == .mark("[") { depth -= 1 }
                } while depth > 0 && start > 0
                // The name of the call the parentheses are of.
                if start > 0, case let .word(name) = tokens[start - 1], !Self.keywords.contains(name) { start -= 1 }
            case .word, .string:
                start -= 1
            default:
                return tokens[start..<end]
            }
            guard start > 0, tokens[start - 1] == .mark(".") else { break }
            start -= 1
        }
        return tokens[start..<end]
    }

    private func isMember(_ index: Int) -> Bool { index > 0 && tokens[index - 1] == .mark(".") }

    private func token(_ index: Int) -> Token? { tokens.indices.contains(index) ? tokens[index] : nil }
}
