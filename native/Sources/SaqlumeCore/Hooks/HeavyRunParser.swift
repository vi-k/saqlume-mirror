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
    /// measured (``HeavyRunParser/isListed(_:hidden:)``).
    let listed: Bool
    /// Whether it is listed only because the files it names are substituted
    /// (`$(cat list)`, `$FILES`): the line does not show whether there are
    /// any, and with none the run is the whole suite.
    let hidesFiles: Bool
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
/// Files a run names by a substitution alone are no files here: an empty
/// one leaves the whole suite (task 497). But for a variable the line set to
/// words, a loop's (`for`, `while read`) and an array's written out: those
/// name something. A run is judged by each value the ways through the line
/// before it (`if`, a loop, `&&` and `||`) may have left: listed when one of
/// them leaves it the whole suite. Of the conditions only whether a variable
/// is empty is read.
///
/// A function the line defines is read where it is called, the call's
/// arguments in its body (``ShellFunctions``, task 609); one the line shows
/// no call of, once where it is defined. Of arguments that differ by the way
/// gone (`[ … ] && shift`) the longer list is read.
///
/// Gaps left on purpose: a run in a double-quoted `"$(…)"`, and a program
/// named by a variable, are not seen; the arguments of a script, and of a
/// function called where the line does not show (`"$@"`, `$1`), are taken for
/// files.
enum HeavyRunParser {
    /// What a session writes in a comment of its command to have it go at
    /// once: `# saqlume: light`.
    static let lightMark = "saqlume: light"

    /// How many shells deep a line handed on is read.
    static let maxNesting = 4

    /// How many bytes of functions' bodies are read for the calls of a line:
    /// functions that call each other several times over would take for ever.
    static let maxCalled = 200_000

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
        /// What the variables hold at the point read.
        private var state = State()
        /// What the point read stands in, the line itself first.
        private var frames: [Frame] = []
        /// The functions defined so far, by name, and those called.
        private var functions: [String: ShellFunctions.Definition] = [:]
        private var called: Set<String> = []
        /// The calls the point read is inside, the bytes read for them all,
        /// and the settings of variables before them (`A=1 f x`).
        private var calls = 0
        private var bytesCalled = 0
        private var lead = ""
        /// What the variables a function made its own held before it; nil
        /// outside of one.
        private var locals: [String: [Value]?]?

        init(home: String?) { self.home = home }

        mutating func read(_ command: String, in start: String?, depth: Int) {
            let outside = (state, frames, functions, locals)
            frames = [Frame(.line)]
            // A script has arguments of its own.
            state.arguments = nil
            locals = nil
            defer { (state, frames, functions, locals) = outside }
            var directory = start
            var defined: [Defined] = []
            read(cut(DeviceCommandParser.stripHeredocs(command)).events, in: &directory, depth: depth, defined: &defined)
            // One called where the line does not show, as by `trap`: the last
            // first, for it may call those before it.
            let outsideStepped = stepped
            defer { stepped = stepped || outsideStepped }
            while let one = defined.popLast() {
                guard !called.contains(one.function.name) else { continue }
                (state, stepped) = (one.state, one.stepped)
                state.arguments = nil
                frames = [Frame(.line)]
                var directory = one.directory
                read(one.function.body, in: &directory, depth: depth, defined: &defined)
            }
        }

        /// A function where it is defined.
        private struct Defined {
            let function: ShellFunctions.Definition
            let state: State
            let directory: String?
            let stepped: Bool
        }

        private mutating func read(
            _ events: [Event], in directory: inout String?, depth: Int, defined: inout [Defined]
        ) {
            var index = -1
            while index + 1 < events.count {
                index += 1
                switch events[index] {
                case let .open(array):
                    if let array, !array.adds { state.values[array.name] = [Value(filled: false)] }
                    frames.append(Frame(.parenthesis(array: array?.name, directory: directory, dead: state.dead)))
                case .close:
                    // `a)` of a `case` closes nothing.
                    guard case let .parenthesis(array, outside, dead) = frames.last?.kind else { continue }
                    leave()
                    directory = outside
                    state.dead = dead
                    var last = Outcome(ifSo: state, ifNot: state)
                    if array != nil { last.ifNot.dead = true }
                    frames[frames.count - 1].last = last
                case let .link(link):
                    join(link)
                case let .piece(asWritten, sourceAsWritten):
                    var isArray = false
                    if case .parenthesis(array: .some, _, _) = frames.last?.kind { isArray = true }
                    if !isArray, let function = ShellFunctions.definition(at: index, of: events) {
                        follow(sourceAsWritten)
                        functions[function.name] = function
                        if !defined.contains(where: { $0.function.name == function.name && $0.function.body == function.body }) {
                            defined.append(Defined(function: function, state: state, directory: directory, stepped: stepped))
                        }
                        var made = Outcome(ifSo: state, ifNot: state)
                        made.ifNot.dead = true
                        frames[frames.count - 1].last = made
                        index = function.end
                        continue
                    }
                    guard let (text, source) = placed(asWritten, sourceAsWritten) else { continue }
                    // The words of an array, which are no command.
                    if case let .parenthesis(array?, _, _) = frames.last?.kind {
                        let filled = state.filled
                        if (rawWords(source) ?? []).contains(where: { hiddenWord($0, filled: filled) == nil }) {
                            state.values[array] = [Value(filled: true)]
                        }
                        continue
                    }
                    follow(source)
                    keepLocals(source)
                    // `NAME=(a b)`: the piece before its parenthesis.
                    if index + 1 < events.count, case .open(array: .some) = events[index + 1] { continue }
                    if !call(source, in: &directory, depth: depth, defined: &defined) {
                        step(text, source: source, directory: &directory, depth: depth)
                    }
                    frames[frames.count - 1].last = outcome(of: source)
                }
            }
        }

        // MARK: Functions

        /// A piece with the arguments of the call it is read for put in; nil
        /// when nothing is left of it.
        private func placed(_ text: String, _ source: String) -> (text: String, source: String)? {
            guard let arguments = state.arguments else { return (text, source) }
            let put = ShellFunctions.placed(arguments, in: source)
            if put == source { return (text, source) }
            guard case let .piece(text, source)? = cut(put).events.last else { return nil }
            return (text, source)
        }

        /// The words of the simple command [source] from its program on, as
        /// written, when nothing but the shell's own words and settings of
        /// variables, [lead], stands before it.
        private func bare(_ source: String) -> (lead: String, words: ArraySlice<String>) {
            var words = DeviceCommandParser.withoutRedirections(rawWords(source) ?? [])[...]
            var lead = ""
            while let word = words.first {
                if DeviceCommandParser.assignmentSplit(word) != nil {
                    lead += word + " "
                } else if word != "time", word != "-p", !DeviceCommandParser.keywords.contains(word) {
                    break
                }
                words = words.dropFirst()
            }
            return (lead, words)
        }

        /// Reads the body of the function [source] calls; false when it calls
        /// none.
        private mutating func call(
            _ source: String, in directory: inout String?, depth: Int, defined: inout [Defined]
        ) -> Bool {
            guard !functions.isEmpty else { return false }
            let command = bare(source)
            guard let name = command.words.first, let function = functions[name] else { return false }
            called.insert(name)
            let bytes = function.body.reduce(0) { sum, event in
                if case let .piece(_, source) = event { sum + source.utf8.count } else { sum }
            }
            guard calls < maxNesting, bytesCalled + bytes <= maxCalled else { return true }
            let outside = (state.arguments, lead, locals)
            bytesCalled += bytes
            calls += 1
            lead += command.lead
            locals = [:]
            let counted = state.counted
            state.arguments = Array(command.words.dropFirst())
            state.counted = true
            frames.append(Frame(.function))
            let inside = frames.count
            read(function.body, in: &directory, depth: depth, defined: &defined)
            while frames.count >= inside { leave() }
            for (name, before) in locals ?? [:] { state.values[name] = before }
            (state.arguments, lead, locals) = outside
            state.counted = counted
            calls -= 1
            return true
        }

        /// Keeps what the variables [source] makes a function's own hold.
        private mutating func keepLocals(_ source: String) {
            guard locals != nil else { return }
            let words = bare(source).words
            guard let word = words.first, word != "export", settings.contains(word) else { return }
            for word in words.dropFirst() where !word.hasPrefix("-") {
                let name = String(word.prefix { $0 != "=" && $0 != "+" })
                if locals?[name] == nil { locals?[name] = .some(state.values[name]) }
            }
        }

        // MARK: The ways through a line

        /// One value a variable may hold.
        private struct Value: Equatable {
            /// Nil for one the line does not show.
            var text: String?
            /// Whether it names something.
            var filled: Bool
        }

        private struct State {
            /// The most values kept of a variable.
            static let most = 8

            /// What each variable the line set may hold, the last set first.
            var values: [String: [Value]] = [:]
            /// Whether the line does not come here (`exit`).
            var dead = false
            /// The arguments of the function read, as written; nil where the
            /// line does not show them.
            var arguments: [String]?
            /// Whether their number is the same whatever way was gone.
            var counted = true

            /// The variables that name something whatever way was gone.
            var filled: Set<String> { Set(values.filter { $0.value.allSatisfy(\.filled) }.keys) }

            /// Where this way and [other] meet.
            func met(_ other: State) -> State {
                if other.dead, !dead { return self }
                if dead, !other.dead { return other }
                var met = self
                met.arguments = arguments.flatMap { mine in
                    other.arguments.map { $0.count > mine.count ? $0 : mine }
                }
                met.counted = counted && other.counted && arguments?.count == other.arguments?.count
                for name in Set(values.keys).union(other.values.keys) {
                    let unset = [Value(filled: false)]
                    let mine = values[name] ?? unset
                    let all = mine + (other.values[name] ?? unset).filter { !mine.contains($0) }
                    // Of many the one that names nothing is the one to keep.
                    met.values[name] = all.count <= State.most
                        ? all : Array(all.filter { !$0.filled }.prefix(State.most / 2) + all.filter(\.filled).prefix(State.most / 2))
                }
                return met
            }
        }

        /// The variables after a command that did what it was asked, and
        /// after one that did not.
        private struct Outcome {
            var ifSo: State
            var ifNot: State
        }

        /// The line, or what stands in it as one command.
        private struct Frame {
            enum Kind {
                case line, brace, branches, function
                case loop(until: Bool)
                case parenthesis(array: String?, directory: String?, dead: Bool)
            }

            let kind: Kind
            /// The last command read, and the list of `&&` and `||` before it.
            var last: Outcome?
            var before: Outcome?
            var link = Link.end
            var negated = false
            /// Whether the condition of the `if` or the loop is read now.
            var asks = false
            /// The list that ended last: the condition, at `then` and `do`.
            var condition: Outcome?
            /// The way that goes round the branch or the body read now.
            var around: State?
            /// The ways out of the branches read, and of `break`, `continue`.
            var out: [State] = []

            init(_ kind: Kind) { self.kind = kind }
        }

        /// Ends a command at [link].
        private mutating func join(_ link: Link) {
            let at = frames.count - 1
            guard link != .pipe, var last = frames[at].last else { return }
            if frames[at].negated { last = Outcome(ifSo: last.ifNot, ifNot: last.ifSo) }
            if let before = frames[at].before {
                switch frames[at].link {
                case .and: last.ifNot = last.ifNot.met(before.ifNot)
                case .or: last.ifSo = last.ifSo.met(before.ifSo)
                case .end, .pipe: break
                }
            }
            frames[at].last = nil
            frames[at].negated = false
            frames[at].link = link
            frames[at].before = link == .end ? nil : last
            frames[at].condition = last
            switch link {
            case .and: state = last.ifSo
            case .or: state = last.ifNot
            case .end, .pipe: state = last.ifSo.met(last.ifNot)
            }
        }

        /// Ends what the innermost frame holds: one command of the frame
        /// round it.
        private mutating func leave() {
            join(.end)
            let frame = frames.removeLast()
            for way in frame.out.reversed() + [frame.around].compactMap({ $0 }) { state = state.met(way) }
            frames[frames.count - 1].last = Outcome(ifSo: state, ifNot: state)
        }

        /// Follows the shell's words [source] starts with.
        private mutating func follow(_ source: String) {
            let words = rawWords(source) ?? source.split(whereSeparator: \.isWhitespace).map(String.init)
            for word in words {
                let at = frames.count - 1
                let condition = frames[at].condition ?? Outcome(ifSo: state, ifNot: state)
                switch (word, frames[at].kind) {
                case ("!", _):
                    frames[at].negated.toggle()
                case ("{", _):
                    frames.append(Frame(.brace))
                case ("if", _):
                    frames.append(Frame(.branches))
                    frames[at + 1].asks = true
                case ("while", _), ("until", _):
                    frames.append(Frame(.loop(until: word == "until")))
                    frames[at + 1].asks = true
                case ("for", _):
                    // Over words written out it goes round for certain, by
                    // numbers (`for ((…))`) it may not.
                    let filled = state.filled
                    let list = words.drop { $0 != "in" }.dropFirst()
                    let mayBeNone = words.last == "for" || (list.isEmpty && words.last == "in")
                        || (!list.isEmpty && list.allSatisfy { hiddenWord($0, filled: filled) != nil })
                    var loop = Frame(.loop(until: false))
                    loop.around = state
                    loop.around?.dead = !mayBeNone
                    frames.append(loop)
                    return
                case ("then", .branches):
                    (state, frames[at].around) = (condition.ifSo, condition.ifNot)
                    frames[at].asks = false
                case ("elif", .branches), ("else", .branches):
                    frames[at].out.append(state)
                    if let around = frames[at].around { state = around }
                    frames[at].around = nil
                    frames[at].asks = word == "elif"
                case ("do", .loop(let until)):
                    frames[at].asks = false
                    // A `for` has its way round already.
                    guard frames[at].around == nil else { continue }
                    state = until ? condition.ifNot : condition.ifSo
                    frames[at].around = until ? condition.ifSo : condition.ifNot
                case ("fi", .branches), ("done", .loop), ("}", .brace):
                    leave()
                    return
                case ("then", _), ("do", _), ("time", _):
                    continue
                default:
                    return
                }
            }
        }

        /// The variables after the simple command [source], read already.
        private mutating func outcome(of source: String) -> Outcome {
            var both = Outcome(ifSo: state, ifNot: state)
            let words = (rawWords(source) ?? []).drop {
                DeviceCommandParser.keywords.contains($0) || DeviceCommandParser.assignmentSplit($0) != nil
            }
            guard let name = words.first else {
                // A setting of variables comes out, but for a command's in it.
                both.ifNot.dead = !source.contains("`") && !source.contains("$(") && source.contains("=") || state.dead
                return both
            }
            switch name {
            case "exit", "return", "break", "continue":
                if name == "break" || name == "continue",
                   let loop = frames.lastIndex(where: { if case .loop = $0.kind { true } else { false } }) {
                    frames[loop].out.append(state)
                }
                if name == "return", let function = frames.lastIndex(where: { if case .function = $0.kind { true } else { false } }) {
                    frames[function].out.append(state)
                }
                state.dead = true
                both.ifSo.dead = true
                both.ifNot.dead = true
            case "[", "[[", "test":
                if let so = compared(words.dropFirst()) {
                    if so { both.ifNot.dead = true } else { both.ifSo.dead = true }
                    break
                }
                guard let (variable, full) = asked(words.dropFirst(), joins: name == "[[") else { break }
                let name = String(variable)
                let values = state.values[name] ?? [Value(filled: false)]
                // What it cannot answer is no way through the line.
                var something = both.ifSo
                something.values[name] = values.filter { $0.text != "" }.map { Value(text: $0.text, filled: true) }
                something.dead = something.dead || something.values[name]?.isEmpty != false
                var nothing = both.ifSo
                nothing.values[name] = [Value(text: "", filled: false)]
                nothing.dead = nothing.dead || values.allSatisfy(\.filled)
                // A way not gone still reads the values there were.
                if something.values[name]?.isEmpty != false { something.values[name] = values }
                both = full ? Outcome(ifSo: something, ifNot: nothing) : Outcome(ifSo: nothing, ifNot: something)
            case ":", "true":
                both.ifNot.dead = true
            case "wait" where words.count > 1, "mkdir" where !words.contains("-p"):
                // The outcome of the command waited for; a folder there is.
                break
            case _ where sure.contains(name) && !frames[frames.count - 1].asks:
                both.ifNot.dead = true
            default: break
            }
            return both
        }

        /// What the words of a `[` that compare two numbers written out come
        /// to: `$#` is one once the arguments of the call stand in its place.
        /// Nil where the number of them is not sure, and for the condition of
        /// a loop, asked again after its body.
        private func compared(_ words: ArraySlice<String>) -> Bool? {
            if case .loop = frames[frames.count - 1].kind, frames[frames.count - 1].asks { return nil }
            guard state.counted else { return nil }
            var words = words.filter { $0 != "]" && $0 != "]]" }
            let not = words.first == "!"
            if not { words.removeFirst() }
            guard words.count == 3 else { return nil }
            func number(_ word: String) -> Int? {
                let isQuoted = word.count > 2 && word.first == "\"" && word.last == "\""
                return Int(isQuoted ? String(word.dropFirst().dropLast()) : word)
            }
            guard let one = number(words[0]), let other = number(words[2]) else { return nil }
            let so: Bool
            switch words[1] {
            case "-eq", "=", "==": so = one == other
            case "-ne", "!=": so = one != other
            case "-gt": so = one > other
            case "-ge": so = one >= other
            case "-lt": so = one < other
            case "-le": so = one <= other
            default: return nil
            }
            return so != not
        }

        /// The variable the words of a `[` ask of whether it holds something
        /// (`-n "$F"`, `${#F[@]} -gt 0`), or whether it does not.
        /// [joins] is `[[`, where one that holds nothing is a word still:
        /// `[ -n $F ]` and `[ -n "${F[@]}" ]` of none are so, and tell nothing.
        private func asked(_ words: ArraySlice<String>, joins: Bool) -> (variable: Substring, full: Bool)? {
            var words = words.filter { $0 != "]" && $0 != "]]" }
            let not = words.first == "!"
            if not { words.removeFirst() }
            func variable(_ word: String, _ opening: String) -> Substring? {
                var bare = word[...]
                if bare.count > 1, bare.first == "\"", bare.last == "\"" { bare = bare.dropFirst().dropLast() }
                guard bare.hasPrefix(opening) else { return nil }
                bare = bare.dropFirst(opening.count)
                if opening.hasSuffix("#") || bare.first == "{" {
                    guard bare.last == "}" else { return nil }
                    bare = bare.dropLast()
                    if bare.first == "{" { bare = bare.dropFirst() }
                    if bare.hasSuffix("[@]") || bare.hasSuffix("[*]") { bare = bare.dropLast(3) }
                }
                let isName = !bare.isEmpty
                    && bare.allSatisfy { $0 == "_" || ($0.isASCII && ($0.isLetter || $0.isNumber)) }
                return isName ? bare : nil
            }
            switch words.count {
            case 2 where words[0] == "-n" && !joins && (!words[1].hasPrefix("\"") || words[1].contains("[@]")):
                return nil
            case 2 where words[0] == "-n" || words[0] == "-z":
                return variable(words[1], "$").map { ($0, (words[0] == "-n") != not) }
            case 3 where words[2] == "0" && ["-gt", "-ne", "-eq"].contains(words[1]):
                return variable(words[0], "${#").map { ($0, (words[1] != "-eq") != not) }
            default:
                return nil
            }
        }

        /// The values the variables [text] names may hold there, a set for
        /// each way: the last set, each other of each variable alone, and all
        /// that may name nothing doing so at once.
        private func ways(of text: String) -> [[String: Value]] {
            let last = state.values.compactMapValues(\.first)
            var ways = [last]
            var none = last
            for (name, values) in state.values.sorted(by: { $0.key < $1.key }) where values.count > 1 && names(name, in: text) {
                if let empty = values.first(where: { !$0.filled }) { none[name] = empty }
                for value in values.dropFirst() {
                    var way = last
                    way[name] = value
                    ways.append(way)
                }
            }
            return ways.contains(none) ? ways : ways + [none]
        }

        private func names(_ variable: String, in text: String) -> Bool {
            text.split(separator: "$", omittingEmptySubsequences: false).dropFirst().contains { after in
                let name = after.drop { "{=#".contains($0) }
                    .prefix { $0 == "_" || ($0.isASCII && ($0.isLetter || $0.isNumber)) }
                return name == variable
            }
        }

        private mutating func step(_ text: String, source: String, directory: inout String?, depth: Int) {
            let ways = ways(of: text)
            func read(_ way: [String: Value]) -> DeviceCommandParser.Segment {
                DeviceCommandParser.segment(expanded(text, way), inString: false)
            }
            let segment = read(ways[0])
            guard let program = segment.words.first else {
                set(ways.map { ($0, read($0).prefix) })
                return
            }
            if settings.contains(program) {
                set(ways.map { way in
                    (way, Dictionary(read(way).words.dropFirst().compactMap { word in
                        DeviceCommandParser.assignmentSplit(word).map {
                            (String(word[..<$0]), String(word[word.index(after: $0)...]))
                        }
                    }, uniquingKeysWith: { $1 }))
                })
                return
            }
            if let arguments = state.arguments, program == "shift" {
                let count = segment.words.count > 1 ? Int(segment.words[1]) : 1
                state.arguments = count.map { Array(arguments.dropFirst(max($0, 0))) }
                return
            }
            if state.arguments != nil, program == "set", segment.words.dropFirst().first == "--" {
                state.arguments = Array(bare(source).words.dropFirst(2))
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
                if depth < maxNesting { self.read(script, in: here, depth: depth + 1) }
                return
            }
            let name = DeviceCommandParser.basename(program)
            defer { stepped = true }
            if name == "for", segment.words.count > 1 {
                state.values[segment.words[1]] = [Value(filled: true)]
            }
            if name == "read" {
                // A loop goes round only on what was read; any other `read`
                // may read nothing.
                let loops = (rawWords(source) ?? []).prefix { DeviceCommandParser.keywords.contains($0) }
                    .contains { $0 == "while" || $0 == "until" }
                for word in segment.words.dropFirst() where !word.hasPrefix("-") {
                    state.values[word] = [Value(filled: loops)]
                }
            }
            guard isProgram(name), !trivial.contains(name) else { return }
            let runs = ways.map { way in
                run(way == ways[0] ? segment : read(way), source: source, filled: Set(way.filter(\.value.filled).keys))
            }
            // The whole suite by one way, and files or one test by another.
            guard let run = runs.compactMap({ $0 }).first(where: \.listed) ?? runs[0] else { return }
            found.append(HeavyRun(
                words: run.words, program: run.program, directory: here, listed: run.listed,
                hidesFiles: run.hidesFiles || (run.listed && !runs.allSatisfy { $0?.listed == true }),
                identifiable: run.identifiable && ways.count == 1, first: !stepped,
                written: written(source).map { HeavyRun.Written(lead: lead + $0.lead, command: $0.command) }))
        }

        /// The run [segment] is with the variables of [filled] naming
        /// something, or nil when it is none.
        private func run(
            _ segment: DeviceCommandParser.Segment, source: String, filled: Set<String>
        ) -> (words: [String], program: String?, listed: Bool, hidesFiles: Bool, identifiable: Bool)? {
            guard let program = segment.words.first else { return nil }
            let heredoc = segment.words.contains { $0.hasPrefix("<<") }
            let words = normal([DeviceCommandParser.basename(program)]
                + DeviceCommandParser.withoutRedirections(Array(segment.words.dropFirst())))
            guard !isLightByItself(words), !isPreparation(words) else { return nil }
            // A known tool is the same wherever it lies; a script is not.
            let isScript = program.contains("/") && !outputTools.contains(words[0]) && !interpreters.contains(words[0])
            let path = isScript ? DeviceCommandParser.expandUser(program, home: home) : nil
            let known = segment.feed == nil && !heredoc && !readsScript(words) && isScript == (path != nil)
                && !(words + [path ?? ""]).contains { $0.contains("$") || $0.contains("`") }
            let whole = isListed(words)
            let hidden = whole ? [] : hiddenWords(source, filled: filled)
            let hidesFiles = !hidden.isEmpty && isListed(words, hidden: hidden)
            return (words, path, whole || hidesFiles, hidesFiles, known)
        }

        /// Sets the variables to what each way sets them to. A value that is
        /// not plain text is not kept, but text round its substitutions names
        /// something.
        private mutating func set(_ ways: [(way: [String: Value], values: [String: String])]) {
            for name in Set(ways.flatMap(\.values.keys)) {
                var values: [Value] = []
                for (way, set) in ways {
                    guard let text = set[name] else { continue }
                    let filled = Set(way.filter(\.value.filled).keys)
                    let value = Value(
                        text: text.contains(where: { "$`(".contains($0) }) ? nil : text,
                        filled: HeavyRunParser.words(ofValue: text)
                            .contains { substitution($0[...], filled: filled) == nil })
                    if !values.contains(value) { values.append(value) }
                }
                state.values[name] = values
            }
        }

        /// [text] with `$name` and `${name}` of [variables] put in.
        private func expanded(_ text: String, _ variables: [String: Value]) -> String {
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
                if let value = variables[name]?.text, !braced || end.first == "}" {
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
        // The place among the runs is asked for inside the project's queue:
        // outside it, the run would hold it while it waits there.
        while let end = DeviceCommandParser.queueWrapperEnd(Array(words)) {
            lead += words.prefix(end).joined(separator: " ") + " "
            words = words.dropFirst(end)
        }
        let command = words.joined(separator: " ")
        guard !command.isEmpty, !(lead + command).contains(where: \.isNewline) else { return nil }
        return HeavyRun.Written(lead: lead, command: command)
    }

    /// The words of [source] with their quotes and substitutions left as they
    /// are; nil for a quote or a substitution that does not end.
    static func rawWords(_ source: String) -> [String]? {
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

    // MARK: - Files the line does not show

    /// The words of [source] a substitution alone makes, as the reading of
    /// the line leaves them (`$` for a command's): the shell drops such a
    /// word when nothing comes of it. Not those that name something: with a
    /// variable of [filled], or a default in the braces. In quotes a word
    /// stays, but for an array's.
    static func hiddenWords(_ source: String, filled: Set<String>) -> Set<String> {
        Set((rawWords(source) ?? []).compactMap { hiddenWord($0, filled: filled) })
    }

    private static func hiddenWord(_ raw: String, filled: Set<String>) -> String? {
        let bare = raw.hasPrefix("\"${") && raw.hasSuffix("[@]}\"") ? raw.dropFirst().dropLast() : raw[...]
        return substitution(bare, filled: filled)
    }

    /// The words of a variable's [value], its quotes gone, with a
    /// substitution whole. Of one that does not end, as in quotes within
    /// quotes (`"$(cat "a b")"`), only the words before it are read.
    private static func words(ofValue value: String) -> [String] {
        if let words = rawWords(value) { return words }
        let starts = [value.range(of: "$(")?.lowerBound, value.firstIndex(of: "`")].compactMap { $0 }
        return value[..<(starts.min() ?? value.endIndex)].split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// [word] as read, when it is substitutions from end to end that may all
    /// come to nothing.
    private static func substitution(_ word: Substring, filled: Set<String>) -> String? {
        var read = ""
        var rest = word
        while let first = rest.first {
            let after = rest.dropFirst()
            if first == "`" {
                guard let end = after.firstIndex(of: "`") else { return nil }
                read += "$"
                rest = after[after.index(after: end)...]
                continue
            }
            guard first == "$" else { return nil }
            if after.first == "(" {
                // `$((…))` is a number.
                guard !after.hasPrefix("(("), let end = closing(after) else { return nil }
                read += "$"
                rest = after[after.index(after: end)...]
                continue
            }
            // What the reading of the line left of `$(…)`.
            if after.isEmpty || after.first == "$" {
                read += "$"
                rest = after
                continue
            }
            let braced = after.first == "{"
            let inner = braced ? after.dropFirst().drop { $0 == "=" } : after
            let name = inner.prefix { $0 == "_" || ($0.isASCII && ($0.isLetter || $0.isNumber)) }
            guard let letter = name.first, !letter.isNumber, !filled.contains(String(name)) else { return nil }
            var end = name.endIndex
            if braced {
                guard let close = closing(rest[end...], opened: "{"),
                      let inside = emptied(rest[end..<close], filled: filled) else { return nil }
                read += rest[..<end]
                read += inside
                read += "}"
                end = rest.index(after: close)
            } else {
                read += rest[..<end]
            }
            rest = rest[end...]
        }
        return read.isEmpty ? nil : read
    }

    /// [rest] of a variable's braces after its name, as read, when the whole
    /// may come to nothing: not with a default that names something, nor
    /// with `:?`, which ends the command.
    private static func emptied(_ rest: Substring, filled: Set<String>) -> String? {
        var after = rest
        if after.first == "[", let end = after.firstIndex(of: "]") { after = after[after.index(after: end)...] }
        let colon = after.first == ":"
        if colon { after = after.dropFirst() }
        guard let sign = after.first else { return String(rest) }
        let word = after.dropFirst()
        if sign == "?" { return colon ? nil : String(rest) }
        guard sign == "-" || sign == "=" else { return String(rest) }
        if word.isEmpty || word == "\"\"" || word == "''" { return String(rest.dropLast(word.count)) }
        return substitution(word, filled: filled).map { rest[..<word.startIndex] + $0 }
    }

    /// Where the parenthesis [text] starts with closes, or the brace that
    /// was [opened] before it.
    static func closing(_ text: Substring, opened: Character = "(") -> Substring.Index? {
        let closes: Character = opened == "(" ? ")" : "}"
        var depth = opened == "(" ? 0 : 1
        var quote: Character?
        for index in text.indices {
            let character = text[index]
            if let open = quote {
                if character == open { quote = nil }
            } else if character == "'" || character == "\"" {
                quote = character
            } else if character == opened {
                depth += 1
            } else if character == closes {
                depth -= 1
                if depth == 0 { return index }
            }
        }
        return nil
    }

    // MARK: - Cutting

    enum Event: Equatable {
        /// A simple command to read, and the same as it stands in the line,
        /// its substitutions whole.
        case piece(String, source: String)
        /// A parenthesis, with the array it fills (`NAME=(`, `NAME+=(`).
        case open(array: ArrayName?)
        case close
        case link(Link)
    }

    /// What stands between two commands: `;`, `&` and a new line are the end.
    enum Link: Equatable {
        case end, and, or, pipe
    }

    struct ArrayName: Equatable {
        let name: String
        let adds: Bool

        /// The one whose `NAME=` or `NAME+=` ends [source].
        init?(endOf source: String) {
            guard source.last == "=", let last = source.split(whereSeparator: \.isWhitespace).last else { return nil }
            adds = last.hasSuffix("+=")
            let name = String(last.dropLast(adds ? 2 : 1))
            guard DeviceCommandParser.assignmentSplit(name + "=") == name.endIndex else { return nil }
            self.name = name
        }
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
        /// A new line goes on after `&&`, `||` and `|`.
        func link(_ link: Link) {
            finish()
            if case .link = events.last { return }
            events.append(.link(link))
        }
        func open(_ interrupted: Piece?, backquote: Bool, array: ArrayName? = nil) {
            outer.append((interrupted, backquote, index))
            events.append(.open(array: array))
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
                        let array = ArrayName(endOf: piece.source)
                        finish()
                        open(nil, backquote: false, array: array)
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
                case "|" where piece.read.last == ">":
                    // `>|`, which writes over a file whatever `noclobber` says.
                    piece.append(character)
                case "&", "|":
                    let twice = next < command.endIndex && command[next] == character
                    link(twice ? (character == "&" ? .and : .or) : (character == "&" ? .end : .pipe))
                    if twice {
                        index = command.index(after: next)
                        continue
                    }
                case ";":
                    link(.end)
                case _ where character.isNewline:
                    link(.end)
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

    /// The words that set the variables after them.
    private static let settings: Set<String> = ["export", "local", "declare", "typeset", "readonly"]

    /// Commands taken to come out: what stands behind one and `&&` is done.
    private static let sure: Set<String> = [
        ":", "true", "cd", "pushd", "popd", "mkdir", "touch", "echo", "printf", "export", "local", "declare", "typeset",
        "readonly", "set", "setopt", "unset", "sleep", "date", "wait", "for",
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
    /// minute. [hidden] are words that name no file for certain.
    static func isListed(_ words: [String], hidden: Set<String> = []) -> Bool {
        func namesNoFile(_ words: ArraySlice<String>, _ withValue: Set<String>) -> Bool {
            paths(words, withValue: withValue).allSatisfy(hidden.contains)
        }
        guard let verb = words.dropFirst().first ?? (words[0] == "pytest" ? "" : nil) else { return false }
        let rest = words.dropFirst(2)
        switch words[0] {
        case "flutter":
            if verb == "test" { return namesNoFile(rest, dartTestOptionsWithValue) }
            return verb == "build" && !rest.contains("--config-only")
        case "swift":
            return verb == "test"
        case "go":
            return verb == "test" && rest.contains { $0.hasSuffix("...") }
        case "cargo":
            return verb == "test" && namesNoFile(rest, cargoOptionsWithValue)
                && !names(rest, anyOf: cargoPartOptions)
        case "pytest":
            return namesNoFile(words.dropFirst(), pytestOptionsWithValue)
        case "npm", "pnpm", "yarn":
            let script = verb == "run" ? rest.first : verb
            let after = verb == "run" ? rest.dropFirst() : rest
            return script == "build" || (["test", "t"].contains(script ?? "") && isWholeScriptSuite(Array(after), hidden: hidden))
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
    /// value may name a file or a test: each runner has its own options. A
    /// word of [hidden] names none for certain, but after an option that is
    /// no ``scriptFlags`` it may be that option's.
    private static func isWholeScriptSuite(_ words: [String], hidden: Set<String>) -> Bool {
        guard !names(words[...], anyOf: scriptPartOptions) else { return false }
        func picksNothing(_ value: Substring) -> Bool {
            value == "true" || value == "false" || value.allSatisfy { ("0"..."9").contains($0) || $0 == "%" }
        }
        return words.indices.allSatisfy { index in
            let word = words[index]
            if word.hasPrefix("-") { return word.firstIndex(of: "=").map { picksNothing(word[$0...].dropFirst()) } ?? true }
            if hidden.contains(word) {
                return index == 0 || words[index - 1] == "--" || !words[index - 1].hasPrefix("-")
                    || words[index - 1].contains("=") || scriptFlags.contains(words[index - 1])
            }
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
    /// Those runners' options that take no value.
    private static let scriptFlags: Set<String> = [
        "--runInBand", "-i", "--coverage", "--no-coverage", "--ci", "--run", "--passWithNoTests", "--forceExit",
        "--detectOpenHandles", "--no-cache", "--watchAll", "--updateSnapshot", "-u", "--exit",
    ]
    private static let xcodeOptionsWithValue: Set<String> = [
        "-workspace", "-project", "-scheme", "-target", "-destination", "-configuration", "-sdk", "-arch",
        "-derivedDataPath", "-resultBundlePath", "-archivePath", "-testPlan", "-jobs", "-toolchain",
    ]
}
