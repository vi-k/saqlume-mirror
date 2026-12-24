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
                case let .piece(text):
                    step(text, directory: &directory, variables: &variables, depth: depth)
                }
            }
        }

        private mutating func step(
            _ text: String, directory: inout String?, variables: inout [String: String], depth: Int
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
            let name = DeviceCommandParser.basename(program)
            // Its own place is asked for by the wrapper.
            if name == LoadRunWatch.wrapperName || wrapperNames.contains(program) {
                stepped = true
                return
            }
            if let script = segment.script {
                if depth < maxNesting { read(script, in: directory, depth: depth + 1, variables: variables) }
                return
            }
            defer { stepped = true }
            guard isProgram(name), !trivial.contains(name) else { return }
            let heredoc = segment.words.contains { $0.hasPrefix("<<") }
            let words = normal([name] + DeviceCommandParser.withoutRedirections(Array(segment.words.dropFirst())))
            guard !isLightByItself(words), !isPreparation(words) else { return }
            let known = segment.feed == nil && !heredoc && !readsScript(words)
                && !words.contains { $0.contains("$") || $0.contains("`") }
            found.append(HeavyRun(
                words: words, directory: directory, listed: isListed(words), identifiable: known, first: !stepped))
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

    private static let wrapperNames: Set<String> = ["$SAQLUME_RUN_BIN", "${SAQLUME_RUN_BIN}"]

    private static func isProgram(_ name: String) -> Bool {
        name.contains { $0.isLetter }
            && name.unicodeScalars.allSatisfy { scalar in
                scalar.properties.isAlphabetic || ("0"..."9").contains(scalar)
                    || "._+-@:".unicodeScalars.contains(scalar)
            }
    }

    // MARK: - Cutting

    enum Event: Equatable {
        case piece(String)
        case open
        case close
    }

    /// The simple commands of [command] with the subshells round them, and
    /// its comments. Cut at `; & |`, newlines, backquotes and parentheses
    /// outside quotes; the `&` of `2>&1` and `&>` cuts nothing. A command
    /// substitution comes before the command it stands in, which goes on
    /// after it with a `$` in its place.
    static func cut(_ command: String) -> (events: [Event], comments: [Substring]) {
        var events: [Event] = []
        var comments: [Substring] = []
        var piece = ""
        var quote: Character?
        /// What the parentheses and backquotes round this point interrupted:
        /// the piece a substitution stands in, nil for a subshell.
        var outer: [(piece: String?, backquote: Bool)] = []
        var index = command.startIndex
        func finish() {
            if piece.contains(where: { !$0.isWhitespace }) { events.append(.piece(piece)) }
            piece = ""
        }
        func open(_ interrupted: String?, backquote: Bool) {
            outer.append((interrupted, backquote))
            events.append(.open)
        }
        func close() {
            finish()
            events.append(.close)
            piece = outer.popLast()?.piece ?? ""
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
                case "#" where piece.last?.isWhitespace ?? true:
                    let end = command[index...].firstIndex(where: \.isNewline) ?? command.endIndex
                    comments.append(command[index..<end])
                    index = end
                    continue
                case "&" where piece.last == ">" || (next < command.endIndex && command[next] == ">"):
                    piece.append(character)
                case "(":
                    if piece.last == "$" {
                        let interrupted = piece
                        piece = ""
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
                        let interrupted = piece + "$"
                        piece = ""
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
        var out = [words[0]]
        var skip = false
        for word in words.dropFirst() {
            if skip {
                skip = false
            } else if dartish, word == "-r" || word == "--reporter" {
                skip = true
            } else if dartish, word.hasPrefix("--reporter=") || word == "--no-pub" || word == "--pub" {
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
                && !rest.contains { cargoOptionsWithValue.contains($0) }
        case "pytest":
            return paths(words.dropFirst(), withValue: pytestOptionsWithValue).isEmpty
        case "npm", "pnpm", "yarn":
            let script = verb == "run" ? rest.first : verb
            let after = verb == "run" ? rest.dropFirst() : rest
            return ["test", "t", "build"].contains(script ?? "") && after.isEmpty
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

    private static func paths(_ words: ArraySlice<String>, withValue: Set<String>) -> [String] {
        DeviceCommandParser.positional(Array(words), withValue: withValue)
    }

    private static let dartTestOptionsWithValue: Set<String> = [
        "-j", "--concurrency", "-t", "--tags", "-x", "--exclude-tags", "--timeout", "--dart-define",
        "--dart-define-from-file", "--coverage-path", "--total-shards", "--shard-index", "--flavor", "-d",
        "--device-id", "--test-randomize-ordering-seed", "-p", "--platform", "-P", "--preset", "--file-reporter",
    ]
    private static let pytestOptionsWithValue: Set<String> = ["-m", "-n", "-c", "-o", "-p", "-W", "--maxfail", "--tb"]
    /// `cargo test`'s own that name a part of the workspace: with one it is
    /// no whole suite.
    private static let cargoOptionsWithValue: Set<String> = ["-p", "--package", "--test", "--bin", "--example"]
    private static let xcodeOptionsWithValue: Set<String> = [
        "-workspace", "-project", "-scheme", "-target", "-destination", "-configuration", "-sdk", "-arch",
        "-derivedDataPath", "-resultBundlePath", "-archivePath", "-testPlan", "-jobs", "-toolchain",
    ]
}
