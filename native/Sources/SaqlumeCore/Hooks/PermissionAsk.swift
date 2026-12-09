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

    /// This question with the answers of [pending], the question the guard
    /// holds for its session, when it is this one — the same tool and the
    /// same line of what it does — and with none else: the row shows them
    /// only while the desk holds them.
    func offering(_ pending: PendingPermission?) -> PermissionAsk {
        var ask = PermissionAsk(tool: tool, what: what, at: at)
        if let pending, pending.tool == tool, pending.what == what {
            ask.id = pending.id
            ask.sessionId = pending.sessionID
            ask.options = pending.options
        }
        return ask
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
        if let changes = input["changes"] as? [String: Any], !changes.isEmpty {
            return changes.keys.sorted().map { shortPath($0, cwd: cwd, home: home) }.joined(separator: ", ")
        }
        // The shell's word for it too: `["apply_patch", "<patch>"]`.
        let run = (input["command"] as? [String]).flatMap { $0.count == 2 && $0[0] == "apply_patch" ? $0[1] : nil }
        let text = [input["patch"], input["input"], input["command"], run].lazy
            .compactMap { $0 as? String }
            .first { $0.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(patchStart) }
        guard let text else { return nil }
        let files = text.split(whereSeparator: \.isNewline).compactMap { line -> String? in
            for mark in patchFileMarks where line.hasPrefix(mark) {
                let file = line.dropFirst(mark.count).trimmingCharacters(in: .whitespaces)
                return file.isEmpty ? nil : shortPath(file, cwd: cwd, home: home)
            }
            return nil
        }
        return files.isEmpty ? nil : files.joined(separator: ", ")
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

    /// The words a secret's name holds: a value named by one is masked.
    static let secretWords = ["token", "secret", "password", "passwd", "auth", "key", "cookie", "credential"]

    /// What stands in place of a secret.
    static let mask = "***"

    /// [text] with what may be a secret masked: an `Authorization:` header's
    /// value, a `Bearer` token, and the value of `NAME=value` whose name
    /// holds a secret's word ([secretWords]). It finds what it knows, not
    /// every secret: the line goes only to the owner's window over its local
    /// socket, where the console shows the whole command anyway.
    static func masked(_ text: String) -> String {
        var text = text
        for (pattern, template) in maskings {
            let whole = NSRange(text.startIndex..., in: text)
            text = pattern.stringByReplacingMatches(in: text, range: whole, withTemplate: template)
        }
        return text
    }

    private static let maskings: [(NSRegularExpression, String)] = {
        let names = secretWords.joined(separator: "|")
        // Built from fixed patterns: a failure here is a mistake in them.
        return [
            (try! NSRegularExpression(pattern: #"(?i)\b(authorization)\s*:\s*[^'"\n]+"#), "$1: \(mask)"),
            (try! NSRegularExpression(pattern: #"(?i)\b(bearer)\s+[^\s'"]+"#), "$1 \(mask)"),
            (
                try! NSRegularExpression(
                    pattern: #"(?i)\b([a-z0-9_]*(?:\#(names))[a-z0-9_]*)=(?:"[^"]*"|'[^']*'|[^\s'"&;]+)"#
                ),
                "$1=\(mask)"
            ),
        ]
    }()
}
