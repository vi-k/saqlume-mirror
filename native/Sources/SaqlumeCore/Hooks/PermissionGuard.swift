#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// The guard of Claude Code's question of permission («Do you want to
/// proceed?»): the question goes to the helper with the answers the window
/// may give, and the owner's answer there comes back to Claude Code as the
/// hook's decision. The owner's word on the trial of 2026-12-09: «список
/// с ответом из Беседы, как у пикера». See
/// `docs/records/2026-12-09-permission-ask-design.md`.
///
/// It stands with the picker's guard (`PickerGuard`) in one group on
/// `PermissionRequest`, behind the picker and the tools listed in [tools],
/// synchronous and with a day's timeout. The probe of 2026-12-09 (Claude
/// Code 2.1.340) found the dialog in the terminal live beside the hook for
/// `Bash` and the edits, as it is for the picker: the first answer wins.
/// Yes in the terminal runs the call and leaves the hook to its timeout, so
/// the helper lets the question go on the session's next `PostToolUse` and
/// the guard ends saying nothing; No or Esc there ends the hook (SIGTERM),
/// and the helper lets go on the bridge's exit. Claude Code says nothing
/// else of that turn, not even `Stop`: the helper cuts the row's turn at
/// once and keeps a guess that the turn was cut, which the session's next
/// word settles — a call (`PreToolUse`, `PostToolUse`,
/// `PostToolUseFailure`) says it went on, the next prompt that it ended
/// (`LiveHelperDaemon.bridgeGone`, `settleTheCutGuess`). «Нет» from the
/// window ends the turn at once.
///
/// The window says a number and nothing else: the guard keeps Claude Code's
/// own suggestions and gives back the one the owner chose as Claude Code
/// wrote it. It offers no mode that lets everything go, no rule taken away
/// or of `deny`, and answers only where the line shown is all of the call
/// ([isShownWhole]): what the owner sees is what he allows. Nothing here
/// fails the hook: every doubt is silence, and silence leaves the question
/// to the terminal. An edit of a file that gives the session powers — its
/// settings and hooks, git's, a shell's profile, what macOS starts — is the
/// terminal's alone too ([PowerFiles]): the window shows its path, the
/// terminal its diff.
struct PermissionGuard: Sendable {
    let line: any PickerGuardLine

    /// The process asking, for the helper to let the question go when it
    /// exits.
    var pid: Int32 = getpid()

    /// When the guard asked: its process's start, as the picker guard's
    /// (`PickerGuard.startedAt`).
    var startedAt: @Sendable () -> Date = {
        SystemServices.processStarts().startTime(of: getpid())?.date ?? Date()
    }

    /// The owner's home, for a path to be shown from `~`.
    var home: String = NSHomeDirectory()

    /// The guard's environment, Claude Code's: where it keeps its settings
    /// when they are moved out of home ([PowerFiles.movedSettings]).
    var environment: [String: String] = ProcessInfo.processInfo.environment

    /// The event the guard stands on.
    static let event = "PermissionRequest"

    /// The tools whose question the window answers: Claude Code's own that
    /// run a command, touch a file or the web. MCP, `ExitPlanMode` and the
    /// rest are shown, not answered: what they are about to do is not read
    /// whole.
    static let tools = [
        "Bash", "Edit", "MultiEdit", "Write", "NotebookEdit", "Read", "Glob", "Grep", "WebFetch", "WebSearch",
    ]

    /// The keys of each tool's input an answer from the window may allow
    /// (the review of task 195, P2-1): a call with any other is shown, not
    /// answered, for «Да» would allow what the line hides — Bash's
    /// `dangerouslyDisableSandbox` runs the command shown out of the
    /// sandbox. Three kinds are here, by Claude Code 2.1.340's tools:
    ///
    /// - what the line shows ([PermissionAsk.said]): the command, the path,
    ///   the pattern and its folder, the address, the query;
    /// - the body of a file's edit — the strings, `replace_all`, the cells,
    ///   the content —, which the line never shows: the question is the
    ///   file, not the diff, as Claude Code's own rules go by path, and
    ///   `Write` with a content unseen may already rewrite the whole file,
    ///   so `replace_all` allows nothing more;
    /// - what only narrows or shapes the call within what is shown: a
    ///   command's description, timeout and running in the background, a
    ///   read's lines and pages, a search's filters and output, a fetch's
    ///   prompt, a web search's domains.
    static let inputKeys: [String: Set<String>] = [
        "Bash": ["command", "description", "timeout", "run_in_background"],
        "Edit": ["file_path", "old_string", "new_string", "replace_all"],
        "MultiEdit": ["file_path", "edits"],
        "Write": ["file_path", "content"],
        "NotebookEdit": ["notebook_path", "cell_id", "new_source", "cell_type", "edit_mode"],
        "Read": ["file_path", "offset", "limit", "pages"],
        "Glob": ["pattern", "path"],
        "Grep": [
            "pattern", "path", "glob", "type", "output_mode", "-A", "-B", "-C", "context", "-n", "-i",
            "head_limit", "offset", "multiline",
        ],
        "WebFetch": ["url", "prompt"],
        "WebSearch": ["query", "allowed_domains", "blocked_domains"],
    ]

    /// The key of the path of each tool that edits a file: an edit of a
    /// file of power is answered in the terminal alone ([PowerFiles]).
    static let editedPath = [
        "Edit": "file_path", "MultiEdit": "file_path", "Write": "file_path", "NotebookEdit": "notebook_path",
    ]

    /// The most answers a question has: yes, no, and Claude Code's
    /// suggestions between them.
    static let mostOptions = 8

    /// What the turn is told when the owner said no in the window. Claude
    /// Code shows none of it with `interrupt` (the probe of 2026-12-09); it
    /// is there for one that does.
    static let deniedMessage = "The owner said no in Saqlume's window."

    /// Whether [input] is a question of permission at all: the picker's or a
    /// tool's, it is the question guards' alone, never the device guard's.
    static func isQuestion(_ input: Data) -> Bool {
        (try? JSONDecoder().decode(Request.self, from: input))?.hookEventName == event
    }

    /// The answer for Claude Code, or `nil` for a payload that is not a
    /// question the window answers, one not shown whole, or one the owner
    /// did not answer in the window.
    func answer(vendor: AgentVendor, input: Data) -> Data? {
        guard let call = Self.call(vendor: vendor, input: input),
              let what = Self.shownWhole(call, home: home),
              !Self.givesPowers(call, home: home, environment: environment)
        else { return nil }
        let offered = Self.options(call.suggestions, tool: call.tool, home: home)
        let request: [String: JSONValue] = [
            "vendor": .string(vendor.rawValue),
            "session_id": .string(call.sessionID),
            "pid": .number(Double(pid)),
            "asked_at": .string(ProtocolCodec.wireMoment(startedAt())),
            "tool": .string(call.tool),
            "what": .string(what),
            "options": .array(offered.map { Self.wire($0.option) }),
        ]
        guard (try? HelperRouteRequest.decode(kind: .askPermission, payload: request)) != nil,
              case let .object(reply)? = line.answers(request),
              case let .number(number)? = reply["option"],
              let chosen = Int(exactly: number), offered.indices.contains(chosen)
        else { return nil }
        return Self.output(offered[chosen])
    }

    /// What Claude Code is told for [chosen], and a newline: yes, yes with
    /// the suggestion as it came, or no with the turn stopped.
    static func output(_ chosen: (option: PermissionOption, suggestion: JSONValue?)) -> Data? {
        var decision: [String: JSONValue]
        switch chosen.option.kind {
        case .deny:
            decision = [
                "behavior": .string("deny"),
                "message": .string(deniedMessage),
                "interrupt": .bool(true),
            ]
        case .allow, .rule, .directory, .acceptEdits, .read:
            decision = ["behavior": .string("allow")]
            if let suggestion = chosen.suggestion { decision["updatedPermissions"] = .array([suggestion]) }
        }
        let output: JSONValue = .object([
            "hookSpecificOutput": .object([
                "hookEventName": .string(event),
                "decision": .object(decision),
            ]),
        ])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard var data = try? encoder.encode(output) else { return nil }
        data.append(0x0A)
        return data
    }

    // MARK: - Reading

    struct Call {
        let sessionID: String
        let tool: String
        let input: [String: Any]
        let cwd: String?
        let suggestions: [Any]
    }

    /// The question of permission of a Claude Code session itself, for a
    /// tool the window answers: a subagent's has no row of its own to show
    /// it on, and Codex's hook stands before its question, not beside it.
    static func call(vendor: AgentVendor, input: Data) -> Call? {
        guard vendor == .claude,
              let object = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any],
              object["hook_event_name"] as? String == event,
              let tool = object["tool_name"] as? String, tools.contains(tool),
              object["agent_id"] == nil,
              let sessionID = object["session_id"] as? String, !sessionID.isEmpty,
              let toolInput = object["tool_input"] as? [String: Any]
        else { return nil }
        return Call(
            sessionID: sessionID,
            tool: tool,
            input: toolInput,
            cwd: object["cwd"] as? String,
            suggestions: object["permission_suggestions"] as? [Any] ?? []
        )
    }

    /// The line the Conversation shows of [call], when it is all of the
    /// call: not folded, nothing masked or hidden, not cut, and no key of the
    /// input but the tool's own ([inputKeys]). Nothing else.
    static func shownWhole(_ call: Call, home: String) -> String? {
        guard let keys = inputKeys[call.tool], Set(call.input.keys).isSubset(of: keys),
              let said = PermissionAsk.said(tool: call.tool, vendor: .claude, input: call.input, cwd: call.cwd, home: home),
              PermissionAsk.what(tool: call.tool, vendor: .claude, input: call.input, cwd: call.cwd, home: home) == said,
              !hidesAJoiner(said)
        else { return nil }
        return said
    }

    /// Whether [text] has a character its line keeps (task 502) and does not
    /// show: between other letters a joiner is not seen.
    private static func hidesAJoiner(_ text: String) -> Bool {
        text.unicodeScalars.contains(where: SessionSummary.isJoiner)
    }

    /// Whether [call] edits a file that gives the session powers
    /// ([PowerFiles]): its path is all the window shows, and the diff only
    /// the terminal does.
    static func givesPowers(_ call: Call, home: String, environment: [String: String]) -> Bool {
        guard let key = editedPath[call.tool] else { return false }
        guard let path = call.input[key] as? String else { return true }
        return PowerFiles.givesPowers(path, cwd: call.cwd, home: home, environment: environment)
    }

    /// Whether [text] is shown as it is: one line, no secret masked, not
    /// cut, no joiner hidden.
    static func isShownWhole(_ text: String) -> Bool {
        PermissionAsk.cut(PermissionAsk.masked(text)) == text && !hidesAJoiner(text)
    }

    /// The answers the window may give to a question of [tool] with Claude
    /// Code's [suggestions]: yes; each suggestion the window can word and
    /// that allows only what it shows, with the suggestion as it came; no.
    static func options(
        _ suggestions: [Any], tool: String, home: String
    ) -> [(option: PermissionOption, suggestion: JSONValue?)] {
        var offered: [(option: PermissionOption, suggestion: JSONValue?)] = [(PermissionOption(kind: .allow), nil)]
        for suggestion in suggestions {
            guard offered.count < mostOptions - 1,
                  let option = option(of: suggestion, tool: tool, home: home),
                  !offered.contains(where: { $0.option == option }),
                  let data = try? JSONSerialization.data(withJSONObject: suggestion),
                  let verbatim = try? JSONDecoder().decode(JSONValue.self, from: data)
            else { continue }
            offered.append((option, verbatim))
        }
        offered.append((PermissionOption(kind: .deny), nil))
        return offered
    }

    /// The answer [suggestion] makes, as the probe of 2026-12-09 saw them:
    /// `addRules` of `allow` — reading for the session, or a rule —,
    /// `addDirectories`, and `setMode` to `acceptEdits`. Nothing for any
    /// other, and for one whose rule or folder is not shown whole.
    static func option(of suggestion: Any, tool: String, home: String) -> PermissionOption? {
        guard let suggestion = suggestion as? [String: Any],
              let destination = suggestion["destination"] as? String, destinations.contains(destination)
        else { return nil }
        let option: PermissionOption
        switch suggestion["type"] as? String {
        case "addRules":
            guard suggestion["behavior"] as? String == "allow",
                  let rules = suggestion["rules"] as? [Any], !rules.isEmpty else { return nil }
            var named: [(tool: String, content: String?)] = []
            for rule in rules {
                guard let rule = rule as? [String: Any],
                      let name = rule["toolName"] as? String,
                      HookSanitizer.isSafeToken(name, maximumByteCount: PermissionAsk.longestTool)
                else { return nil }
                let content = rule["ruleContent"] as? String
                if rule["ruleContent"] != nil, content == nil { return nil }
                named.append((name, content))
            }
            if destination == "session", named.allSatisfy({ $0.tool == "Read" && $0.content != nil }) {
                option = PermissionOption(kind: .read, text: named.compactMap(\.content).joined(separator: ", "))
            } else {
                let text = named.map { rule in
                    guard let content = rule.content else { return rule.tool }
                    return rule.tool == tool ? content : "\(rule.tool)(\(content))"
                }
                option = PermissionOption(kind: .rule, text: text.joined(separator: ", "))
            }
        case "addDirectories":
            guard let folders = suggestion["directories"] as? [Any], !folders.isEmpty,
                  folders.allSatisfy({ $0 is String }) else { return nil }
            let shown = folders.compactMap { $0 as? String }.map { PermissionAsk.shortPath($0, cwd: nil, home: home) }
            option = PermissionOption(kind: .directory, text: shown.joined(separator: ", "))
        case "setMode":
            // The window says «до конца сессии»: a mode written to settings
            // would hold past it (the review of task 195, Minor-1).
            guard suggestion["mode"] as? String == "acceptEdits", destination == "session" else { return nil }
            option = PermissionOption(kind: .acceptEdits)
        default:
            return nil
        }
        guard option.text.map(isShownWhole) ?? true, option.text?.isEmpty != true else { return nil }
        return option
    }

    /// Where a suggestion may write: the session, the project's settings and
    /// the owner's, as Claude Code names them.
    static let destinations: Set<String> = ["session", "localSettings", "projectSettings", "userSettings"]

    /// An answer as `ask_permission` takes it.
    private static func wire(_ option: PermissionOption) -> JSONValue {
        var object: [String: JSONValue] = ["kind": .string(option.kind.rawValue)]
        if let text = option.text { object["text"] = .string(text) }
        return .object(object)
    }

    /// The field of the request read to tell a question of permission.
    private struct Request: Decodable {
        let hookEventName: String?

        enum CodingKeys: String, CodingKey {
            case hookEventName = "hook_event_name"
        }
    }
}
