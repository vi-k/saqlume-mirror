import Foundation

/// One run of a session's command line, as the guard of the queue of heavy
/// runs judges it before the line starts (task 463).
///
/// It lives in the bridge's process, and in the helper only for a command
/// `saqlume-run` ran: what is kept and sent is its fingerprint
/// (`HeavyRunFingerprint`), never its words.
struct HeavyRun: Equatable, Sendable {
    /// The program by its basename and its words, without redirections, and
    /// for a known tool without the options that change its output alone.
    let words: [String]
    /// The path the line runs the program by, for one that is no known tool:
    /// two scripts of one name are two runs. Nil for a bare name.
    let program: String?
    /// The folder it runs in, or nil when the line does not show it.
    let directory: String?
    /// Whether it is on the list of runs taken for heavy till one is
    /// measured (``HeavyRunParser/isListed(_:)``).
    let listed: Bool
    /// Whether its words name one and the same run each time: false with a
    /// variable left in them, a script read from its input, or words an
    /// `xargs` adds.
    let identifiable: Bool
    /// Whether nothing but `cd` and settings of variables stands before it:
    /// a line that ended ended in it or after it, not before.
    let first: Bool
    /// The command as the session wrote it, or nil when it does not fit in
    /// one line.
    let written: Written?

    /// A command cut where `saqlume-run` goes into it.
    struct Written: Equatable, Sendable {
        /// What stays before the wrapper: the settings of variables and the
        /// shell's own `time` and `exec`, each with a space after it.
        let lead: String
        /// What the wrapper runs, without redirections.
        let command: String
    }
}

/// Finds the runs of a Bash command line that may be heavy.
///
/// It shares the reading of one simple command with ``DeviceCommandParser``
/// (`segment`): quoting, `VAR=value` prefixes, keywords, wrappers with their
/// options. The line is cut otherwise, for here a false denial is worse than
/// a miss: only outside quotes, so a commit message that names a run is no
/// run; comments are dropped; and a subshell's `cd` ends with it. A variable
/// the line itself set to plain text is read in what follows.
///
/// Not a run: the shell's own words and the usual text tools (``trivial``);
/// one test and an analyzer, whatever they cost; and what prepares a run
/// (`pub get`, `npm install`). A command already under `saqlume-run` is none
/// either.
///
/// Gaps left on purpose: a run in a double-quoted `"$(…)"`, and a program
/// named by a variable, are not seen.
enum HeavyRunParser {
    /// What a session writes in a comment of its command to have it go at
    /// once: `# saqlume: light`.
    static let lightMark = "saqlume: light"

    /// How many shells deep a line handed on is read.
    static let maxNesting = 4

    /// The runs of [command], started in [cwd], in order. [home] is read
    /// for `~`.
    static func runs(in command: String, cwd: String?, home: String?) -> [HeavyRun] {
        var reader = Reader(home: home)
        reader.read(command, in: cwd, depth: 0)
        return reader.found
    }

    /// The runs of the command `saqlume-run` was given after its `--`.
    static func runs(ofWrapped words: [String], cwd: String?, home: String?) -> [HeavyRun] {
        runs(in: words.map(DeviceCommandParser.quotedWord).joined(separator: " "), cwd: cwd, home: home)
    }

    /// Whether [command] carries the session's word that it is light, in a
    /// comment.
    static func isMarkedLight(_ command: String) -> Bool {
        guard command.contains(lightMark) else { return false }
        return cut(DeviceCommandParser.stripHeredocs(command)).comments.contains { comment in
            comment.drop { $0 == "#" || $0 == " " }.hasPrefix(lightMark)
        }
    }

    // MARK: - Reading a line

    private struct Reader {
        let home: String?
        var found: [HeavyRun] = []
        /// Whether a step other than `cd` and settings of variables was read.
        var stepped = false

        mutating func read(_ command: String, in start: String?, depth: Int, variables outer: [String: String] = [:]) {
            var variables = outer
            var directory = start
            var directories: [String?] = []
            for event in cut(DeviceCommandParser.stripHeredocs(command)).events {
                switch event {
                case .open:
                    directories.append(directory)
                case .close:
                    if let outside = directories.popLast() { directory = outside }
                case let .piece(text, source):
                    step(text, source: source, directory: &directory, variables: &variables, depth: depth)
                }
            }
        }

        private mutating func step(
            _ text: String, source: String, directory: inout String?, variables: inout [String: String], depth: Int
        ) {
            let segment = DeviceCommandParser.segment(
                variables.isEmpty ? text : expanded(text, variables), inString: false)
            guard let program = segment.words.first else {
                set(segment.prefix, in: &variables)
                return
            }
            if program == "export" {
                for word in segment.words.dropFirst() {
                    guard let equals = DeviceCommandParser.assignmentSplit(word) else { continue }
                    set([String(word[..<equals]): String(word[word.index(after: equals)...])], in: &variables)
                }
                return
            }
            if program == "cd" {
                let target = segment.words.count > 1 ? segment.words[1] : home
                directory = target.flatMap { moved(from: directory, to: $0) }
                return
            }
            // Its own place is asked for by the wrapper.
            if segment.queued {
                stepped = true
                return
            }
            let here = segment.folders.reduce(directory) { moved(from: $0, to: $1) }
            if let script = segment.script {
                if depth < maxNesting { read(script, in: here, depth: depth + 1, variables: variables) }
                return
            }
            let name = DeviceCommandParser.basename(program)
            defer { stepped = true }
            guard isProgram(name), !trivial.contains(name) else { return }
            let heredoc = segment.words.contains { $0.hasPrefix("<<") }
            let words = normal([name] + DeviceCommandParser.withoutRedirections(Array(segment.words.dropFirst())))
            guard !isLightByItself(words), !isPreparation(words) else { return }
            // A known tool is the same wherever it lies; a script is not.
            let isScript = program.contains("/") && !outputTools.contains(words[0]) && !interpreters.contains(words[0])
            let path = isScript ? DeviceCommandParser.expandUser(program, home: home) : nil
            let known = segment.feed == nil && !heredoc && !readsScript(words) && isScript == (path != nil)
                && !(words + [path ?? ""]).contains { $0.contains("$") || $0.contains("`") }
            found.append(HeavyRun(
                words: words, program: path, directory: here, listed: isListed(words), identifiable: known,
                first: !stepped, written: written(source)))
        }

        private func set(_ values: [String: String], in variables: inout [String: String]) {
            for (name, value) in values {
                variables[name] = value.contains(where: { "$`(".contains($0) }) ? nil : value
            }
        }

        /// [text] with `$name` and `${name}` of [variables] put in.
        private func expanded(_ text: String, _ variables: [String: String]) -> String {
            guard text.contains("$") else { return text }
            var out = ""
            var rest = Substring(text)
            while let dollar = rest.firstIndex(of: "$") {
                out += rest[..<dollar]
                var after = rest[rest.index(after: dollar)...]
                let braced = after.first == "{"
                if braced { after = after.dropFirst() }
                let name = String(after.prefix { $0 == "_" || ($0.isASCII && ($0.isLetter || $0.isNumber)) })
                let end = after.dropFirst(name.count)
                if let value = variables[name], !braced || end.first == "}" {
                    out += value
                    rest = braced ? end.dropFirst() : end
                } else {
                    out.append("$")
                    rest = rest[rest.index(after: dollar)...]
                }
            }
            return out + rest
        }

        /// Where `cd [target]` leads from [directory], by the letter; nil
        /// when the line does not show it.
        private func moved(from directory: String?, to target: String) -> String? {
            guard target != "-", !target.contains(where: { "$`*?".contains($0) }),
                  let path = DeviceCommandParser.expandUser(target, home: home), !path.isEmpty else { return nil }
            guard path.hasPrefix("/") || directory != nil else { return nil }
            var parts: [Substring] = []
            for part in (path.hasPrefix("/") ? path : directory! + "/" + path).split(separator: "/") {
                switch part {
                case ".": continue
                case "..": if !parts.isEmpty { parts.removeLast() }
                default: parts.append(part)
                }
            }
            return "/" + parts.joined(separator: "/")
        }
    }

    private static func isProgram(_ name: String) -> Bool {
        name.contains { $0.isLetter }
            && name.unicodeScalars.allSatisfy { scalar in
                scalar.properties.isAlphabetic || ("0"..."9").contains(scalar)
                    || "._+-@:".unicodeScalars.contains(scalar)
            }
    }

    // MARK: - As the session wrote it

    /// [source], a simple command, cut where the wrapper goes into it. The
    /// shell's keywords before it are left out.
    static func written(_ source: String) -> HeavyRun.Written? {
        guard let raw = rawWords(source) else { return nil }
        var words = DeviceCommandParser.withoutRedirections(raw)[...]
        var lead = ""
        while let word = words.first {
            if DeviceCommandParser.assignmentSplit(word) != nil || word == "exec" || word == "time" {
                lead += word + " "
            } else if word == "-p", lead.hasSuffix("time ") {
                lead += "-p "
            } else if !DeviceCommandParser.keywords.contains(word) {
                break
            }
            words = words.dropFirst()
        }
        let command = words.joined(separator: " ")
        guard !command.isEmpty, !(lead + command).contains(where: \.isNewline) else { return nil }
        return HeavyRun.Written(lead: lead, command: command)
    }

    /// The words of [source] with their quotes and substitutions left as they
    /// are; nil for a quote or a substitution that does not end.
    private static func rawWords(_ source: String) -> [String]? {
        var words: [String] = []
        var word = ""
        var quote: Character?
        var parentheses = 0
        var escaped = false
        for character in source {
            if quote == nil, parentheses == 0, !escaped, character.isWhitespace {
                if !word.isEmpty { words.append(word) }
                word = ""
                continue
            }
            word.append(character)
            if escaped {
                escaped = false
            } else if character == "\\", quote != "'" {
                escaped = true
            } else if let open = quote {
                if character == open { quote = nil }
            } else if character == "'" || character == "\"" || character == "`" {
                quote = character
            } else if character == "(" {
                parentheses += 1
            } else if character == ")" {
                parentheses -= 1
            }
        }
        guard quote == nil, parentheses == 0, !escaped else { return nil }
        if !word.isEmpty { words.append(word) }
        return words
    }

    // MARK: - Cutting

    enum Event: Equatable {
        /// A simple command to read, and the same as it stands in the line,
        /// its substitutions whole.
        case piece(String, source: String)
        case open
        case close
    }

    /// The simple commands of [command] with the subshells round them, and
    /// its comments. Cut at `; & |`, newlines, backquotes and parentheses
    /// outside quotes; the `&` of `2>&1` and `&>` cuts nothing. A command
    /// substitution comes before the command it stands in, which goes on
    /// after it with a `$` in its place. A redirection written close to a
    /// word (`test>log`) is set apart from it, as the shell reads it.
    static func cut(_ command: String) -> (events: [Event], comments: [Substring]) {
        var events: [Event] = []
        var comments: [Substring] = []
        var piece = Piece()
        var quote: Character?
        /// What the parentheses and backquotes round this point interrupted:
        /// the piece a substitution stands in, nil for a subshell, and where
        /// they open.
        var outer: [(piece: Piece?, backquote: Bool, from: String.Index)] = []
        var index = command.startIndex
        func finish() {
            if piece.read.contains(where: { !$0.isWhitespace }) {
                events.append(.piece(piece.read, source: piece.source))
            }
            piece = Piece()
        }
        func open(_ interrupted: Piece?, backquote: Bool) {
            outer.append((interrupted, backquote, index))
            events.append(.open)
        }
        func close() {
            finish()
            events.append(.close)
            let last = outer.popLast()
            piece = last?.piece ?? Piece()
            if let last, last.piece != nil { piece.source += command[last.from...index] }
        }
        /// Inside `((…))`, where `<` and `>` compare.
        func inArithmetic() -> Bool {
            guard outer.count > 1 else { return false }
            return outer[outer.count - 1].from == command.index(after: outer[outer.count - 2].from)
        }
        /// Sets a redirection's first character apart from the word it
        /// touches, but for the number before it (`2>`).
        func setApart() {
            guard !inArithmetic() else { return }
            let word = piece.read.reversed().prefix { !$0.isWhitespace }
            if !word.isEmpty, !word.allSatisfy({ ("0"..."9").contains($0) || "<>&".contains($0) }) {
                piece.append(" ")
            }
        }
        while index < command.endIndex {
            let character = command[index]
            let next = command.index(after: index)
            if let open = quote {
                piece.append(character)
                if character == "\\", open == "\"", next < command.endIndex {
                    piece.append(command[next])
                    index = command.index(after: next)
                    continue
                }
                if character == open { quote = nil }
            } else {
                switch character {
                case "'", "\"":
                    quote = character
                    piece.append(character)
                case "\\" where next < command.endIndex:
                    // A line broken by a backslash goes on.
                    if command[next].isNewline {
                        piece.append(" ")
                    } else {
                        piece.append(character)
                        piece.append(command[next])
                    }
                    index = command.index(after: next)
                    continue
                case "#" where piece.read.last?.isWhitespace ?? true:
                    let end = command[index...].firstIndex(where: \.isNewline) ?? command.endIndex
                    comments.append(command[index..<end])
                    index = end
                    continue
                case "&" where piece.read.last == ">" || (next < command.endIndex && command[next] == ">"):
                    if piece.read.last != ">" { setApart() }
                    piece.append(character)
                case ">", "<":
                    setApart()
                    piece.append(character)
                case "(":
                    if piece.read.last == "$" {
                        let interrupted = piece
                        piece = Piece()
                        open(interrupted, backquote: false)
                    } else {
                        finish()
                        open(nil, backquote: false)
                    }
                case ")":
                    close()
                case "`":
                    if outer.last?.backquote == true {
                        close()
                    } else {
                        var interrupted = piece
                        interrupted.read.append("$")
                        piece = Piece()
                        open(interrupted, backquote: true)
                    }
                case ";", "&", "|":
                    finish()
                case _ where character.isNewline:
                    finish()
                default:
                    piece.append(character)
                }
            }
            index = next
        }
        finish()
        return (events, comments)
    }

    /// A simple command as it is gathered: to read and to quote.
    private struct Piece {
        var read = ""
        var source = ""

        mutating func append(_ character: Character) {
            read.append(character)
            source.append(character)
        }
    }

    // MARK: - Judging one run

    /// The shell's own words and the tools that read, list and move text and
    /// files: nobody's heavy run.
    static let trivial: Set<String> = [
        "alias", "awk", "basename", "break", "builtin", "case", "cat", "chmod", "continue", "cp", "curl", "cut",
        "date", "declare", "df", "diff", "dirname", "disown", "done", "du", "echo", "egrep", "env", "esac", "exit",
        "false", "fgrep", "fi", "file", "find", "for", "function", "gh", "git", "glab", "grep", "head", "hostname",
        "id", "in", "jobs", "jq", "kill", "less", "let", "ln", "local", "ls", "lsof", "mkdir", "mktemp", "mv",
        "nl", "od", "open", "paste", "pgrep", "pkill", "printenv", "printf", "ps", "pwd", "read", "readlink",
        "readonly", "realpath", "return", "rg", "rm", "rmdir", "sed", "select", "seq", "set", "setopt", "shasum",
        "shift", "sleep", "sort", "source", "stat", "sw_vers", "sysctl", "tail", "tee", "test", "touch", "tr",
        "trap", "tree", "true", "type", "typeset", "ulimit", "umask", "uname", "uniq", "unset", "unsetopt",
        "uptime", "wait", "wc", "which", "whoami", "yes",
    ]

    /// Analyzers, formatters and linters that are programs of their own.
    private static let analyzers: Set<String> = [
        "swiftlint", "swiftformat", "eslint", "prettier", "tsc", "mypy", "ruff", "flake8", "black", "pylint",
        "shellcheck", "shfmt", "ktlint", "detekt", "rubocop", "golangci-lint", "gofmt", "rustfmt", "clang-format",
    ]

    /// Programs that run a script their input or a `-` hands them.
    private static let interpreters: Set<String> = ["python", "python3", "node", "ruby", "perl", "osascript", "deno"]

    /// Python runs under several names, and pytest as its module; gradle by
    /// its wrapper. For the known tools the options that change the output
    /// alone go.
    static func normal(_ words: [String]) -> [String] {
        var words = words
        if ["python", "python3"].contains(words[0]), words.count > 2, words[1] == "-m", words[2] == "pytest" {
            words.removeFirst(2)
        }
        if words[0] == "gradle" || words[0] == "gradlew.bat" { words[0] = "gradlew" }
        guard outputTools.contains(words[0]) else { return words }
        let dartish = words[0] == "flutter" || words[0] == "dart"
        if dartish {
            // The verb first, the tool's own options before it after it.
            let (global, command) = DeviceCommandParser.afterFlutterOptions(Array(words.dropFirst()))
            if let verb = command.first { words = [words[0], verb] + global + command.dropFirst() }
        }
        var out = [words[0]]
        var skip = false
        for word in words.dropFirst() {
            if skip {
                skip = false
            } else if dartish, word == "-r" || word == "--reporter" {
                skip = true
            } else if dartish, word.hasPrefix("--reporter=") || dartOutputOptions.contains(word) {
                continue
            } else if !outputOptions.contains(word) {
                out.append(word)
            }
        }
        return out
    }

    private static let outputTools: Set<String> = [
        "flutter", "dart", "swift", "go", "cargo", "pytest", "npm", "pnpm", "yarn", "gradlew", "xcodebuild",
    ]
    private static let dartOutputOptions: Set<String> = [
        "--no-pub", "--pub", "--suppress-analytics", "--disable-analytics", "--enable-analytics",
        "--version-check", "--no-version-check",
    ]
    private static let outputOptions: Set<String> = [
        "-v", "-vv", "--verbose", "-q", "--quiet", "-quiet", "--silent", "--color", "--no-color", "--color=always",
        "--color=never",
    ]

    private static func readsScript(_ words: [String]) -> Bool {
        guard interpreters.contains(words[0]) else { return false }
        return words.count == 1 || words.dropFirst().contains("-")
            || words.dropFirst().allSatisfy { $0.hasPrefix("-") }
    }

    /// One test or an analyzer, or a question to the tool about itself:
    /// never held, measured heavy or not.
    static func isLightByItself(_ words: [String]) -> Bool {
        let rest = words.dropFirst()
        if analyzers.contains(words[0]) { return true }
        if rest.contains(where: { ["--help", "-h", "--version", "-version", "help"].contains($0) }) { return true }
        guard let verb = rest.first else { return false }
        func has(_ options: String...) -> Bool {
            rest.contains { word in options.contains { word == $0 || word.hasPrefix($0 + "=") || word.hasPrefix($0 + ":") } }
        }
        switch words[0] {
        case "flutter", "dart":
            if verb == "test" {
                if has("--name", "--plain-name", "-n", "-N") { return true }
                let files = paths(rest.dropFirst(), withValue: dartTestOptionsWithValue)
                return files.count == 1 && files[0].contains(".dart")
            }
            return ["analyze", "format", "fix", "doctor", "devices", "config", "create", "clean", "logs"].contains(verb)
        case "swift":
            if verb == "test" { return has("--filter", "--list-tests", "-l") || rest.dropFirst().first == "list" }
            return verb == "format"
        case "go":
            return ["vet", "fmt", "env", "list", "doc"].contains(verb) || (verb == "test" && has("-run", "--run"))
        case "cargo":
            return ["clippy", "fmt", "check", "metadata", "tree"].contains(verb)
        case "pytest":
            let files = paths(rest, withValue: pytestOptionsWithValue)
            return has("-k", "--collect-only") || files.contains { $0.contains("::") }
                || (files.count == 1 && files[0].hasSuffix(".py"))
        case "gradlew":
            return has("--tests") || ["tasks", "projects", "properties", "--status", "--stop"].contains(verb)
        case "xcodebuild":
            return has("-only-testing", "-list", "-showsdks", "-showBuildSettings", "-showdestinations")
        default:
            return false
        }
    }

    /// What gets a project ready for a run: no run to remember, and none to
    /// hold.
    static func isPreparation(_ words: [String]) -> Bool {
        guard words.count > 1 else { return words[0] == "yarn" }
        switch words[0] {
        case "flutter", "dart": return ["pub", "gen-l10n", "precache"].contains(words[1])
        case "npm", "pnpm", "yarn": return ["install", "i", "ci", "add"].contains(words[1])
        case "pip", "pip3", "pod", "bundle": return words[1] == "install"
        case "go": return ["mod", "get"].contains(words[1])
        case "cargo": return ["fetch", "update"].contains(words[1])
        case "swift": return words[1] == "package"
        case "xcodebuild": return words[1] == "-resolvePackageDependencies"
        default: return false
        }
    }

    /// The runs taken for heavy till they are measured (design, «Список
    /// известных»): whole suites and builds of an application. `dart test`
    /// and the builds that mostly add to the last one (`swift build`,
    /// `cargo build`) are not among them: half of them are over in half a
    /// minute.
    static func isListed(_ words: [String]) -> Bool {
        guard let verb = words.dropFirst().first ?? (words[0] == "pytest" ? "" : nil) else { return false }
        let rest = words.dropFirst(2)
        switch words[0] {
        case "flutter":
            if verb == "test" { return paths(rest, withValue: dartTestOptionsWithValue).isEmpty }
            return verb == "build" && !rest.contains("--config-only")
        case "swift":
            return verb == "test"
        case "go":
            return verb == "test" && rest.contains { $0.hasSuffix("...") }
        case "cargo":
            return verb == "test" && paths(rest, withValue: cargoOptionsWithValue).isEmpty
                && !names(rest, anyOf: cargoPartOptions)
        case "pytest":
            return paths(words.dropFirst(), withValue: pytestOptionsWithValue).isEmpty
        case "npm", "pnpm", "yarn":
            let script = verb == "run" ? rest.first : verb
            let after = verb == "run" ? rest.dropFirst() : rest
            return script == "build" || (["test", "t"].contains(script ?? "") && isWholeScriptSuite(Array(after)))
        case "gradlew":
            return words.dropFirst().contains { word in
                guard !word.hasPrefix("-") else { return false }
                let task = word.split(separator: ":").last ?? ""
                return task == "check" || task == "build" || ["test", "assemble", "bundle"].contains {
                    task == $0 || (task.hasPrefix($0) && task.dropFirst($0.count).first?.isUppercase == true)
                }
            }
        case "xcodebuild":
            return paths(words.dropFirst(), withValue: xcodeOptionsWithValue).contains {
                ["test", "build", "archive"].contains($0)
            }
        default:
            return false
        }
    }

    /// Whether [words] after `npm test` leave it the whole suite: options
    /// alone, none of which picks tests, with no value but a number
    /// (`--maxWorkers 4`, `--maxWorkers=4`), `true` or `false`. Any other
    /// value may name a file or a test: each runner has its own options.
    private static func isWholeScriptSuite(_ words: [String]) -> Bool {
        guard !names(words[...], anyOf: scriptPartOptions) else { return false }
        func picksNothing(_ value: Substring) -> Bool {
            value == "true" || value == "false" || value.allSatisfy { ("0"..."9").contains($0) || $0 == "%" }
        }
        return words.indices.allSatisfy { index in
            let word = words[index]
            if word.hasPrefix("-") { return word.firstIndex(of: "=").map { picksNothing(word[$0...].dropFirst()) } ?? true }
            return index > 0 && words[index - 1].hasPrefix("--") && words[index - 1] != "--" && picksNothing(word[...])
        }
    }

    /// Whether one of [options] stands in [words], with its value in the
    /// same word or not.
    private static func names(_ words: ArraySlice<String>, anyOf options: Set<String>) -> Bool {
        words.contains { options.contains(String($0.prefix { $0 != "=" })) }
    }

    private static func paths(_ words: ArraySlice<String>, withValue: Set<String>) -> [String] {
        DeviceCommandParser.positional(Array(words), withValue: withValue)
    }

    private static let dartTestOptionsWithValue: Set<String> = ([
        "-j", "--concurrency", "-t", "--tags", "-x", "--exclude-tags", "--timeout", "--dart-define",
        "--dart-define-from-file", "--coverage-path", "--total-shards", "--shard-index", "--flavor", "-d",
        "--device-id", "--test-randomize-ordering-seed", "-p", "--platform", "-P", "--preset", "--file-reporter",
    ] as Set<String>).union(DeviceCommandParser.flutterGlobalOptionsWithValue)
    private static let pytestOptionsWithValue: Set<String> = ["-m", "-n", "-c", "-o", "-p", "-W", "--maxfail", "--tb"]
    /// `cargo test`'s own that name a part of the workspace: with one it is
    /// no whole suite.
    private static let cargoPartOptions: Set<String> = ["-p", "--package", "--test", "--bin", "--example"]
    private static let cargoOptionsWithValue: Set<String> = [
        "-j", "--jobs", "-F", "--features", "--target", "--target-dir", "--manifest-path", "--profile", "--config",
        "-Z", "--color", "--message-format", "--exclude", "--test-threads", "--format", "--skip",
    ]
    /// The options of jest, vitest, mocha and node's own runner that pick
    /// some of the tests.
    private static let scriptPartOptions: Set<String> = [
        "-t", "--testNamePattern", "--testPathPattern", "--testPathPatterns", "-g", "--grep", "-f", "--fgrep",
        "--findRelatedTests", "-o", "--onlyChanged", "--changed", "--changedSince", "--onlyFailures",
        "--test-name-pattern", "--test-only", "--listTests",
    ]
    private static let xcodeOptionsWithValue: Set<String> = [
        "-workspace", "-project", "-scheme", "-target", "-destination", "-configuration", "-sdk", "-arch",
        "-derivedDataPath", "-resultBundlePath", "-archivePath", "-testPlan", "-jobs", "-toolchain",
    ]
}
