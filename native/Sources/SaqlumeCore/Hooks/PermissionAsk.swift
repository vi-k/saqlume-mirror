import Foundation

/// The question of permission a session waits on, for the Conversation: the
/// tool and a short line of what it is about to do, and when it asked. The
/// owner's task 195: «сессия стоит на вопросе разрешения ... а Беседа этого
/// не показывает». The bridge takes it from `PermissionRequest`
/// ([asked(vendor:payload:home:)]), the tracker keeps it on the hooks'
/// binding while the row waits for permission by their word, and the
/// snapshot carries it on the row (`AgentSession.permissionAsk`). Never on
/// disk: neither the summary nor the Conversation's book nor Telegram has it,
/// and it goes with the answer. See
/// `docs/records/2026-12-09-permission-ask-design.md`.
struct PermissionAsk: Codable, Equatable, Sendable {
    /// The tool's name, as the agent spelled it: `Bash`, `mcp__srv__tool`.
    let tool: String

    /// What the tool is about to do, one line cut to [longestWhat]
    /// ([what(tool:vendor:input:cwd:home:)]); nothing where its input has
    /// no key the bridge knows.
    let what: String?

    /// When the agent asked: the event's own time.
    let at: Date

    /// The question's number on the desk of questions of permission
    /// (`PermissionDesk`), which the window's answer names: only while the
    /// guard holds it there (`PermissionGuard`), with [options].
    var id: String? = nil

    /// The session that asked, as its agent names it, which the window's
    /// answer names too. Only with [id].
    var sessionId: String? = nil

    /// The answers the window may give, in their order: the number of one
    /// is the window's answer (`answer_permission`). Only with [id].
    var options: [PermissionOption]? = nil

    /// Whether the desk lent this question to a row whose hooks named none
    /// ([shown(held:pending:askingSince:)]): it goes with the desk's. The
    /// helper's alone, never on the wire.
    var lent = false

    enum CodingKeys: String, CodingKey {
        case tool, what, at, id, sessionId, options
    }

    /// This question with the answers of [pending], the question the guard
    /// holds for its session, when it is this one — the same tool, the same
    /// line of what it does, asked with it ([pairing]) — and with none
    /// else: the row shows them only while the desk holds them. An older
    /// question left on the desk, its call failed or its end lost, is not
    /// the one asked now: its answers would go to a hook Claude Code no
    /// longer hears (the review of task 195, Minor-2).
    func offering(_ pending: PendingPermission?) -> PermissionAsk {
        var ask = PermissionAsk(tool: tool, what: what, at: at)
        if let pending, pending.tool == tool, pending.what == what, Self.pairs(pending.since, at) {
            ask.id = pending.id
            ask.sessionId = pending.sessionID
            ask.options = pending.options
        }
        return ask
    }

    /// The question a row shows: [held], the one its hooks named, with the
    /// answers of [pending] ([offering(_:)]); or, where its hooks named none,
    /// [pending] itself with its answers, while the session's own file says
    /// a question stands on its screen since the guard asked ([askingSince],
    /// within [pairing]). A helper restarted under the question has lost
    /// the hooks' word, and the guard asks it again: without this the desk
    /// held a question the window never showed (the review of task 195,
    /// Minor-3). A question the desk lent goes with the desk's.
    static func shown(held: PermissionAsk?, pending: PendingPermission?, askingSince: Date?) -> PermissionAsk? {
        if let held, !held.lent { return held.offering(pending) }
        guard let pending, let askingSince, pairs(pending.since, askingSince) else { return nil }
        var ask = PermissionAsk(tool: pending.tool, what: pending.what, at: pending.since).offering(pending)
        ask.lent = true
        return ask
    }

    /// How far apart the guard's start and another word of the same
    /// question may be: the event that names it, which a process of its
    /// own beside the guard stamps, and the session's file. Claude Code
    /// starts them together; a machine under load starts them slower.
    static let pairing: TimeInterval = 5

    private static func pairs(_ a: Date, _ b: Date) -> Bool {
        abs(a.timeIntervalSince(b)) <= pairing
    }
}

/// One answer the window may give to a question of permission
/// (`PermissionGuard`): yes, yes and one of Claude Code's own suggestions
/// for not asking again, or no. [text] is what the suggestion allows, shown
/// whole; the window words the rest in its language.
struct PermissionOption: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable, CaseIterable {
        /// «Да»: the call allowed, once.
        case allow
        /// «Да, и больше не спрашивать: <rule>»: a rule of `allow` added.
        case rule
        /// «Да, и разрешить доступ к <folder>»: a folder added.
        case directory
        /// «Да, и принимать правки до конца сессии»: `acceptEdits` mode.
        case acceptEdits = "accept_edits"
        /// «Да, и разрешить чтение <path> в этой сессии»: a rule of `Read`
        /// for the session.
        case read
        /// «Нет»: the call denied, the turn stopped, as «No» in the terminal.
        case deny
    }

    let kind: Kind
    var text: String? = nil

    /// Whether the kind says what it allows in [text]: a rule, a folder, a
    /// path.
    var needsText: Bool { [.rule, .directory, .read].contains(kind) }
}

/// The question of permission a session waits on while the guard holds it
/// (`PermissionDesk`): its own id, which the window's answer names, the
/// session that asked as its agent names it, when the guard asked, the tool
/// and what it does, and the answers the window may give.
struct PendingPermission: Codable, Equatable, Sendable {
    let id: String
    let sessionID: String
    let since: Date
    let tool: String
    let what: String?
    let options: [PermissionOption]
}

extension PendingPermission: DeskQuestion {
    /// The number of one of [options].
    func isAnswered(by answer: Int) -> Bool { options.indices.contains(answer) }
}

extension PermissionAsk {
    /// The longest a tool's name is taken, in bytes.
    static let longestTool = 128

    /// The longest the line of what a tool does is kept, in characters, an
    /// ellipsis in place of the rest.
    static let longestWhat = 200

    /// The picker's tool: its question is shown by the picker's card, not as
    /// a question of permission.
    static let pickerTool = "AskUserQuestion"

    /// The tool and what it does of a `PermissionRequest` [payload]: nothing
    /// for a tool named out of shape and for the picker. What is read from
    /// known keys alone ([what(tool:vendor:input:cwd:home:)]).
    static func asked(
        vendor: AgentVendor,
        payload: [String: Any],
        home: String = NSHomeDirectory()
    ) -> (tool: String, what: String?)? {
        guard let tool = payload["tool_name"] as? String,
              HookSanitizer.isSafeToken(tool, maximumByteCount: longestTool),
              tool != pickerTool else { return nil }
        let input = payload["tool_input"] as? [String: Any] ?? [:]
        let cwd = payload["cwd"] as? String
        return (tool, what(tool: tool, vendor: vendor, input: input, cwd: cwd, home: home))
    }

    /// What [tool] is about to do, by its known keys: a command, a file's
    /// path, a search's pattern, an address. Never the body of an edit or a
    /// file, a prompt, a patch's lines, nor a key that names a secret; the
    /// line is folded, secrets in it masked ([masked]) and cut ([cut]).
    static func what(
        tool: String,
        vendor: AgentVendor,
        input: [String: Any],
        cwd: String?,
        home: String
    ) -> String? {
        let said = said(tool: tool, vendor: vendor, input: input, cwd: cwd, home: home)
        // An address without who signs in, its query and its fragment.
        let shown = tool == "WebFetch" ? said.flatMap(address) : said
        return shown.map(masked).flatMap(cut)
    }

    /// What [tool] is about to do as [what(tool:vendor:input:cwd:home:)]
    /// reads it, before it is folded, masked and cut: the guard offers
    /// answers only where the line shown is all of it (`PermissionGuard`).
    static func said(
        tool: String,
        vendor: AgentVendor,
        input: [String: Any],
        cwd: String?,
        home: String
    ) -> String? {
        func string(_ key: String) -> String? {
            (input[key] as? String).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        }
        func path(_ key: String) -> String? { string(key).map { shortPath($0, cwd: cwd, home: home) } }
        let said: String? = switch tool {
        case "Edit", "MultiEdit", "Write", "Read": path("file_path")
        case "NotebookEdit": path("notebook_path")
        case "Glob", "Grep": string("pattern").map { pattern in path("path").map { "\(pattern) · \($0)" } ?? pattern }
        case "WebFetch": string("url").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        case "WebSearch": string("query")
        case "ExitPlanMode": string("plan").flatMap(firstLine)
        // Codex's patch: its files, never a line of its body.
        case "apply_patch": patchFiles(input, cwd: cwd, home: home)
        default: patchFiles(input, cwd: cwd, home: home)
            ?? (tool == "Bash" || vendor == .codex ? command(input["command"]) : nil)
            ?? firstKnown(input, cwd: cwd, home: home)
        }
        return said
    }

    /// The keys a tool [what] knows nothing of is read by, the first that
    /// holds a string, in this order.
    static let knownKeys = ["command", "cmd", "file_path", "path", "url", "query", "pattern", "name", "title"]

    private static func firstKnown(_ input: [String: Any], cwd: String?, home: String) -> String? {
        for key in knownKeys {
            guard let value = input[key] as? String,
                  !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            return switch key {
            case "file_path", "path": shortPath(value, cwd: cwd, home: home)
            case "url": address(value)
            default: value
            }
        }
        return nil
    }

    /// A command as Codex gives it: a string, or a list of words run as
    /// they are — `bash -lc X` is X, the rest joined as a shell would read
    /// them.
    private static func command(_ value: Any?) -> String? {
        if let line = value as? String { return line }
        guard let words = value as? [String], !words.isEmpty else { return nil }
        if words.count == 3, ["bash", "zsh", "sh"].contains((words[0] as NSString).lastPathComponent),
           ["-lc", "-c"].contains(words[1]) {
            return words[2]
        }
        return words.map(quoted).joined(separator: " ")
    }

    private static func quoted(_ word: String) -> String {
        let plain = !word.isEmpty && word.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) || "-_./=:,@%+".unicodeScalars.contains($0)
        }
        return plain ? word : "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The files a patch of Codex touches, by its lines that name them, or
    /// by the keys of its changes; nothing of its body. Nothing when it is
    /// no patch.
    private static func patchFiles(_ input: [String: Any], cwd: String?, home: String) -> String? {
        let files = patchedPaths(input)
        return files.isEmpty ? nil : files.map { shortPath($0, cwd: cwd, home: home) }.joined(separator: ", ")
    }

    /// The paths a patch of Codex touches, as it writes them; none when
    /// [input] is no patch.
    static func patchedPaths(_ input: [String: Any]) -> [String] {
        if let changes = input["changes"] as? [String: Any], !changes.isEmpty { return changes.keys.sorted() }
        // The shell's word for it too: `["apply_patch", "<patch>"]`.
        let run = (input["command"] as? [String]).flatMap { $0.count == 2 && $0[0] == "apply_patch" ? $0[1] : nil }
        let text = [input["patch"], input["input"], input["command"], run].lazy
            .compactMap { $0 as? String }
            .first { $0.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(patchStart) }
        return text.map(patchedPaths(in:)) ?? []
    }

    /// The paths the patch [text] names on its own lines, those that add,
    /// update, delete and move a file.
    static func patchedPaths(in text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).compactMap { line -> String? in
            for mark in patchFileMarks where line.hasPrefix(mark) {
                let file = line.dropFirst(mark.count).trimmingCharacters(in: .whitespaces)
                return file.isEmpty ? nil : file
            }
            return nil
        }
    }

    private static let patchStart = "*** Begin Patch"
    private static let patchFileMarks = ["*** Add File: ", "*** Update File: ", "*** Delete File: ", "*** Move to: "]

    /// [path] inside [cwd] from it, inside [home] from `~`, any other as
    /// it is.
    static func shortPath(_ path: String, cwd: String?, home: String) -> String {
        if let cwd, !cwd.isEmpty, cwd != "/" {
            if path == cwd { return "." }
            if path.hasPrefix(cwd + "/") { return String(path.dropFirst(cwd.count + 1)) }
        }
        if !home.isEmpty, home != "/" {
            if path == home { return "~" }
            if path.hasPrefix(home + "/") { return "~/" + path.dropFirst(home.count + 1) }
        }
        return path
    }

    /// [url] without who signs in, its query and its fragment: any of them
    /// may hold a secret. Nothing for what is no address. With none of them
    /// it is the address as written: `URLComponents` writes a path in
    /// Cyrillic, a space, `|` or brackets in percents and a Cyrillic domain
    /// in punycode, and the line shown was then not the address the agent
    /// fetches — nor answered from the window, which answers only an
    /// address shown whole (`PermissionGuard.shownWhole`).
    private static func address(_ url: String) -> String? {
        let written = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: written), parts.scheme != nil else { return nil }
        if parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil {
            return written
        }
        parts.user = nil
        parts.password = nil
        parts.query = nil
        parts.fragment = nil
        return parts.string
    }

    private static func firstLine(_ text: String) -> String? {
        text.split(whereSeparator: \.isNewline).lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
    }

    /// [text] as one line ([SessionSummary.line]), cut to [longestWhat] with
    /// an ellipsis; nothing when nothing is left. The route takes a line
    /// only as this leaves it.
    static func cut(_ text: String) -> String? {
        guard let line = SessionSummary.line(text) else { return nil }
        guard line.count > longestWhat else { return line }
        return line.prefix(longestWhat - 1).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// The words a secret's name holds, each a whole part of it: a value
    /// named by one is masked. A name parts at `_` and `-`, where its case
    /// turns up (`apiKey`, `APIKey`) and between letters and digits (`KEY1`).
    /// A run of their letters is no word: `--author=`, `keyboard=`,
    /// `monkey=`, `KEYS=` are plain (the review of task 195, Minor-5). The
    /// compounds a secret's name is written as one word with are words of
    /// their own: `APIKEY=`, `PRIVATEKEY=` (round 2, Minor-1).
    static let secretWords: Set<String> = [
        "token", "secret", "password", "passwd", "auth", "authorization", "key", "cookie", "credential",
        "credentials",
        "apikey", "apitoken", "apisecret", "accesskey", "accesstoken", "authkey", "authtoken", "privatekey",
        "secretkey", "clientsecret", "refreshtoken", "sessiontoken", "idtoken", "bearertoken", "secrettoken",
    ]

    /// What stands in place of a secret.
    static let mask = "***"

    /// [text] with what may be a secret masked: an `Authorization:` header's
    /// value, a `Bearer` token, and the value of `NAME=value`, of a header
    /// `Name: value` or of a key of JSON `"name": value` one of whose name's
    /// parts is a secret's word ([secretWords]). It finds what it knows, not
    /// every secret: the line goes only to the owner's window over its
    /// local socket, where the console shows the whole command anyway.
    static func masked(_ text: String) -> String {
        let whole = NSRange(text.startIndex..., in: text)
        return maskedNamedValues(
            authorization.stringByReplacingMatches(in: text, range: whole, withTemplate: "$1: \(mask)")
        )
    }

    // Built from fixed patterns: a failure here is a mistake in them. What
    // it leaves glued to the value, [maskedNamedValues(_:)] takes:
    // `authorization` is a secret's word.
    private static let authorization = try! NSRegularExpression(pattern: #"(?i)\b(authorization)\s*:\s*[^'"\n]+"#)

    /// A whole name — letters, digits, `_` and `-`, a dash or two before it
    /// as an option's — a quote after it as a key of JSON's, and the `=` or
    /// the `:` of a header or a key after them. Begun only where a name may
    /// begin, and taking no value: a long run of parts is read once, and a
    /// name that is no secret's (`https:`) leaves what follows it to be read.
    private static let namedValue = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9_-])([A-Za-z0-9_-]+)("?)(=|:(?!:))"#
    )

    /// A `Bearer` and the spaces before its token. Apart from [namedValue]:
    /// one pattern of both reads a long line thrice as slow.
    private static let bearer = try! NSRegularExpression(pattern: #"(?i)\b(bearer)\s+"#)

    /// How a value is read after its name ([namedValue]).
    private enum ValueShape {
        /// After `=`, and a `Bearer`'s token: a word of the shell.
        case word
        /// After a header's `:`: the rest up to a quote or the line's end,
        /// or a quoted string.
        case header
        /// After a key of JSON: a quoted string, or a bare value up to `,`,
        /// `}`, `]`, a quote or a space.
        case json
    }

    /// [text] with the value of each name a secret's word is a part of
    /// masked ([secretWords], [isSecretName(_:)]), and of each `Bearer`.
    /// A value is read in pieces, quoted and bare, glued to each other: after
    /// `=` the whole word of the shell, up to a space, `&`, `;` or `|`
    /// (`TOKEN=abc"def"`); after a header's `:` or a key's, quoted pieces
    /// glued after it, and nothing bare after a quoted one, so that a key's
    /// `"}'` stays. A quote right after a piece opens one glued to it only
    /// when what follows it is no space, end of a word or of the line: one
    /// that does closes what the name stands in (`'api_key=abc' -H …`), as
    /// the line is read here without what came before the name. One pass: a
    /// quote never closed is looked for once.
    private static func maskedNamedValues(_ text: String) -> String {
        let units = Array(text.utf16)
        let string = text as NSString
        var out = ""
        var cursor = 0
        func unit(_ ascii: Unicode.Scalar) -> UInt16 { UInt16(UInt8(ascii: ascii)) }
        // From where on no closing quote of each kind stands. In double
        // quotes a backslash takes the next unit with it, so `\"` closes
        // nothing; single quotes know no escapes. A search that failed
        // passed every quote after its start as escaped, so one begun right
        // after any of them fails as well.
        var unclosed: [UInt16: Int] = [:]
        func quoted(from start: Int) -> Int? {
            let quote = units[start]
            if let from = unclosed[quote], start + 1 >= from { return nil }
            let escapes = quote == unit("\"")
            var index = start + 1
            while index < units.count, units[index] != quote {
                index += escapes && units[index] == unit("\\") ? 2 : 1
            }
            guard index < units.count else {
                unclosed[quote] = min(unclosed[quote] ?? .max, start + 1)
                return nil
            }
            return index + 1
        }
        let quotes: Set<UInt16> = [unit("'"), unit("\"")]
        let endsAHeader = quotes.union([unit("\n")])
        let endsAWord: Set<UInt16> = [unit("&"), unit(";"), unit("|")]
        let endsAJSONValue = quotes.union([unit(","), unit("}"), unit("]")])
        func isSpace(_ unit: UInt16) -> Bool {
            Unicode.Scalar(unit).map { CharacterSet.whitespacesAndNewlines.contains($0) } ?? false
        }
        func opensAPiece(at index: Int) -> Bool {
            index + 1 < units.count && !isSpace(units[index + 1]) && !endsAWord.contains(units[index + 1])
        }
        func valueEnd(from start: Int, _ shape: ValueShape) -> Int {
            var end = start
            var bareMayFollow = true
            while end < units.count {
                if quotes.contains(units[end]) {
                    guard end == start || opensAPiece(at: end), let closed = quoted(from: end) else { break }
                    end = closed
                    bareMayFollow = shape == .word
                    continue
                }
                guard bareMayFollow else { break }
                let from = end
                switch shape {
                case .word:
                    while end < units.count, !quotes.contains(units[end]), !endsAWord.contains(units[end]),
                          !isSpace(units[end]) { end += 1 }
                case .header:
                    while end < units.count, !endsAHeader.contains(units[end]) { end += 1 }
                case .json:
                    while end < units.count, !endsAJSONValue.contains(units[end]), !isSpace(units[end]) { end += 1 }
                }
                // A bare piece ends at a quote or at the value's end.
                guard end > from else { break }
                bareMayFollow = false
            }
            return end
        }
        let whole = NSRange(location: 0, length: string.length)
        // The names and the bearers, each in the line's order, read as one.
        let named = namedValue.matches(in: text, range: whole)
        let bearers = bearer.matches(in: text, range: whole)
        var nextName = 0
        var nextBearer = 0
        while nextName < named.count || nextBearer < bearers.count {
            let name: NSRange
            let shape: ValueShape
            if nextBearer < bearers.count,
               nextName == named.count || bearers[nextBearer].range.location < named[nextName].range.location {
                name = bearers[nextBearer].range
                shape = .word
                nextBearer += 1
            } else {
                let match = named[nextName]
                nextName += 1
                guard match.range.location >= cursor,
                      isSecretName(string.substring(with: match.range(at: 1))) else { continue }
                name = match.range
                shape = units[match.range(at: 3).location] == unit("=") ? .word
                    : match.range(at: 2).length > 0 ? .json : .header
            }
            guard name.location >= cursor else { continue }
            var start = name.location + name.length
            if shape != .word {
                while start < units.count, units[start] == unit(" ") || units[start] == unit("\t") { start += 1 }
            }
            let end = valueEnd(from: start, shape)
            guard end > start else { continue }
            out += string.substring(with: NSRange(location: cursor, length: start - cursor))
            out += mask
            cursor = end
        }
        out += string.substring(from: cursor)
        return out
    }

    /// Whether one of [name]'s parts is a secret's word ([secretWords]): a
    /// name of ASCII letters, digits, `_` and `-`, as [namedValue] finds it.
    static func isSecretName(_ name: String) -> Bool {
        let letters = Array(name.utf8)
        func kind(_ index: Int) -> Character? {
            guard letters.indices.contains(index) else { return nil }
            switch letters[index] {
            case UInt8(ascii: "a")...UInt8(ascii: "z"): return "a"
            case UInt8(ascii: "A")...UInt8(ascii: "Z"): return "A"
            case UInt8(ascii: "0")...UInt8(ascii: "9"): return "0"
            default: return nil
            }
        }
        // Read as a word only a part as long as one: a long name of many
        // short parts makes no string of each.
        var start = 0
        func isSecret(endingAt end: Int) -> Bool {
            defer { start = end }
            guard secretWordLengths.contains(end - start) else { return false }
            return secretWords.contains(String(decoding: letters[start..<end], as: UTF8.self).lowercased())
        }
        for index in letters.indices {
            guard let this = kind(index) else {
                if isSecret(endingAt: index) { return true }
                start = index + 1
                continue
            }
            if let before = kind(index - 1) {
                let digitTurns = (before == "0") != (this == "0")
                let caseTurns = before == "a" && this == "A"
                // The last capital of a run before a small letter begins a
                // word: `APIKey` is `API` and `Key`.
                let runEnds = before == "A" && this == "A" && kind(index + 1) == "a"
                if digitTurns || caseTurns || runEnds, isSecret(endingAt: index) { return true }
            }
        }
        return isSecret(endingAt: letters.count)
    }

    private static let secretWordLengths = Set(secretWords.map(\.count))
}
