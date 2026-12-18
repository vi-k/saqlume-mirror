import Foundation

/// Where an agent of a review works (task 390): its own clone of the work
/// at the brief's commit, or, in a project without git, the project's
/// folder itself, which it only reads.
enum ReviewSource: Equatable, Sendable {
    case clone(repository: String, commit: String)
    case folder(String)
}

/// What a reviewer or a judge runs as.
struct ReviewCommandOrder: Equatable, Sendable {
    var agent: ReviewAgent
    /// The run's own folder, which the desk makes: the clone, the request,
    /// the settings and the answer lie in it.
    var folder: String
    var source: ReviewSource
    /// The brief's package: it reads the brief there.
    var brief: String
    /// The folders beside its working folder it may write into, for the
    /// tests it runs (`writes` of the owner's workflow), `~` as written.
    var writes: [String] = []
    /// codex's MCP servers, each turned off: its tables merge, and
    /// `mcp_servers={}` leaves them on.
    var mcpServers: [String] = []
    /// The account claude signs in with.
    var login: ClaudeLogin = .unnamed
}

/// What a program left: its report, or what it said of why it gave none.
enum ReviewAnswer: Equatable, Sendable {
    case report(String)
    case failed(said: String)
}

/// The command lines of a review's agents (task 390, «Команды» of
/// `docs/records/2026-12-17-app-runs-review-design.md`): `codex exec` and
/// `claude -p` unseen, in their sandboxes, the request on their input and
/// the answer into a file of the run's folder.
///
/// The clone is made by the command, outside the agent's sandbox: Claude's
/// does not let `git clone` write the new clone's hooks.
enum ReviewCommands {
    static let cloneName = "clone"
    static let requestName = "request"
    static let answerName = "answer"
    static let eventsName = "events.jsonl"
    static let settingsName = "settings.json"

    /// The tools claude reviews with.
    static let claudeTools = ["Bash", "Read", "Grep", "Glob"]

    /// The most of what a program said that its failure keeps.
    static let longestSaid = 4_096

    /// Lays the run's files into its folder: the [request], and claude's
    /// settings. False when they could not be written.
    static func lay(_ order: ReviewCommandOrder, request: String, home: String = NSHomeDirectory()) -> Bool {
        let manager = FileManager.default
        guard manager.createFile(atPath: path(order, requestName), contents: Data((request + "\n").utf8)) else {
            return false
        }
        guard order.agent.vendor == .claude else { return true }
        return manager.createFile(atPath: path(order, settingsName), contents: settings(order, home: home))
    }

    /// The shell command the run's keeper starts, in the project's folder.
    static func command(_ order: ReviewCommandOrder, home: String = NSHomeDirectory()) -> String {
        var lines: [String] = []
        let place: String
        switch order.source {
        case let .clone(repository, commit):
            place = path(order, cloneName)
            lines.append(
                "git clone -q --shared --no-checkout \(quoted(repository)) \(quoted(place)) && "
                    + "git -C \(quoted(place)) checkout -q --detach \(quoted(commit))")
        case let .folder(folder):
            place = folder
        }
        let program = switch order.agent.vendor {
        case .claude: claude(order, home: home)
        default: codex(order, home: home)
        }
        lines.append("cd \(quoted(place)) && exec " + program)
        return lines.joined(separator: " && ")
    }

    /// What the agent's program is given beside the helper's own: the
    /// account claude signs in with.
    static func environment(_ order: ReviewCommandOrder) -> [String: String] {
        guard order.agent.vendor == .claude else { return [:] }
        var environment: [String: String] = [:]
        if let storage = order.login.storage { environment["CLAUDE_SECURESTORAGE_CONFIG_DIR"] = storage }
        if let folder = order.login.configDirectory { environment["CLAUDE_CONFIG_DIR"] = folder }
        return environment
    }

    /// What the program of [order] left, once it ended with [code] (nil:
    /// lost) and [lastLine] of its log.
    static func answer(_ order: ReviewCommandOrder, code: Int32?, lastLine: String?) -> ReviewAnswer {
        let data = FileManager.default.contents(atPath: path(order, answerName)) ?? Data()
        let text = String(decoding: data, as: UTF8.self)
        let fallback = lastLine ?? ""
        switch order.agent.vendor {
        case .claude:
            // `--output-format json`: one object, its `result` the answer.
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return .failed(said: said(text.isEmpty ? fallback : text))
            }
            let result = object["result"] as? String ?? ""
            if code == 0, object["is_error"] as? Bool != true, !blank(result) { return .report(result) }
            return .failed(said: said(blank(result) ? fallback : result))
        default:
            if code == 0, !blank(text) { return .report(text) }
            let events = FileManager.default.contents(atPath: path(order, eventsName))
                .map { String(decoding: $0, as: UTF8.self) } ?? ""
            return .failed(said: said(codexError(in: events) ?? fallback))
        }
    }

    /// The MCP servers Codex's [config] (`config.toml`) names: each
    /// `[mcp_servers.<name>]` table, quoted names too; a table under one
    /// (`[mcp_servers.<name>.env]`) names none of its own.
    static func codexMCPServers(config: String) -> [String] {
        var names: [String] = []
        for line in config.split(separator: "\n", omittingEmptySubsequences: true) {
            let bare = line.trimmingCharacters(in: .whitespaces)
            guard bare.hasPrefix("[mcp_servers."), !bare.hasPrefix("[["), let close = bare.lastIndex(of: "]") else {
                continue
            }
            var rest = Substring(bare[bare.index(bare.startIndex, offsetBy: "[mcp_servers.".count)..<close])
            let name: String
            if let quote = rest.first, quote == "\"" || quote == "'" {
                rest = rest.dropFirst()
                guard let end = rest.firstIndex(of: quote) else { continue }
                name = String(rest[..<end])
                rest = rest[rest.index(after: end)...]
            } else {
                let end = rest.firstIndex(of: ".") ?? rest.endIndex
                name = String(rest[..<end]).trimmingCharacters(in: .whitespaces)
                rest = rest[end...]
            }
            guard rest.trimmingCharacters(in: .whitespaces).isEmpty, !name.isEmpty, !names.contains(name) else {
                continue
            }
            names.append(name)
        }
        return names
    }

    // MARK: - codex

    private static func codex(_ order: ReviewCommandOrder, home: String) -> String {
        var words = ["codex", "exec", "--ephemeral"]
        if case .clone = order.source {
            words += ["-s", "workspace-write", "-c", "sandbox_workspace_write.network_access=true"]
            for folder in order.writes { words += ["--add-dir", expanded(folder, home: home)] }
        } else {
            words += ["-s", "read-only", "--skip-git-repo-check"]
        }
        words += ["-c", #"approval_policy="never""#, "--disable", "apps"]
        for server in order.mcpServers { words += ["-c", "mcp_servers.\(tomlKey(server)).enabled=false"] }
        if let model = order.agent.model { words += ["-m", model] }
        if let effort = order.agent.effort { words += ["-c", "model_reasoning_effort=\(effort)"] }
        words += ["--json", "-o", path(order, answerName), "-"]
        return words.map(quoted).joined(separator: " ")
            + " < \(quoted(path(order, requestName))) > \(quoted(path(order, eventsName)))"
    }

    /// What codex's events say of its error: the last `error` or
    /// `turn.failed`.
    static func codexError(in events: String) -> String? {
        var said: String?
        for line in events.split(separator: "\n") {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else {
                continue
            }
            switch object["type"] as? String {
            case "error": said = object["message"] as? String ?? said
            case "turn.failed": said = (object["error"] as? [String: Any])?["message"] as? String ?? said
            default: break
            }
        }
        return said
    }

    // MARK: - claude

    private static func claude(_ order: ReviewCommandOrder, home: String) -> String {
        var words = [
            "claude", "-p", "--safe-mode", "--strict-mcp-config", "--no-session-persistence", "--output-format",
            "json", "--permission-mode", "dontAsk", "--settings", path(order, settingsName), "--add-dir", order.brief,
        ]
        if let model = order.agent.model { words += ["--model", model] }
        if let effort = order.agent.effort { words += ["--effort", effort] }
        words += ["--allowedTools", claudeTools.joined(separator: ",")]
        return words.map(quoted).joined(separator: " ")
            + " < \(quoted(path(order, requestName))) > \(quoted(path(order, answerName)))"
    }

    /// claude's sandbox: the network, the loopback, and writing into the
    /// named folders besides its own; no command outside it. Without git it
    /// writes nothing of the project's, and the brief it only reads either
    /// way: `--add-dir` alone would let it write there.
    static func settings(_ order: ReviewCommandOrder, home: String) -> Data {
        var filesystem: [String: Any] = [:]
        switch order.source {
        case .clone:
            filesystem["allowWrite"] = order.writes.map { expanded($0, home: home) }
            filesystem["denyWrite"] = [order.brief]
        case let .folder(folder): filesystem["denyWrite"] = [order.brief, folder]
        }
        let settings: [String: Any] = [
            "sandbox": [
                "enabled": true, "autoAllowBashIfSandboxed": true, "allowUnsandboxedCommands": false,
                "network": ["allowedDomains": ["*"], "allowLocalBinding": true], "filesystem": filesystem,
            ]
        ]
        return (try? JSONSerialization.data(withJSONObject: settings, options: [.sortedKeys])) ?? Data()
    }

    // MARK: - Words

    static func path(_ order: ReviewCommandOrder, _ name: String) -> String { order.folder + "/" + name }

    /// [word] as a shell reads it whole.
    static func quoted(_ word: String) -> String {
        if !word.isEmpty, word.unicodeScalars.allSatisfy({ safe.contains($0) }) { return word }
        return "'" + word.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    private static let safe = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_./:=,@%+")

    /// A key of a TOML table: bare when it may be, else in quotes.
    static func tomlKey(_ name: String) -> String {
        let bare = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        if !name.isEmpty, name.unicodeScalars.allSatisfy({ bare.contains($0) }) { return name }
        let escaped = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\"" + escaped + "\""
    }

    static func expanded(_ folder: String, home: String) -> String {
        folder.hasPrefix("~/") ? home + String(folder.dropFirst(1)) : folder
    }

    private static func blank(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// What was said, its tail kept.
    private static func said(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count > longestSaid ? String(trimmed.suffix(longestSaid)) : trimmed
    }
}
