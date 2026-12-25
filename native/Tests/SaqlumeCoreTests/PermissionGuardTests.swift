import Foundation
@testable import SaqlumeCore
import XCTest

/// The guard of Claude Code's question of permission: the question goes to
/// the helper with the answers the window may give, and the owner's answer
/// there comes back to Claude Code as the hook's decision. The owner's task
/// 195, `design-2.md` and `probe-bash-edit.md` (Claude Code 2.1.340).
final class PermissionGuardTests: XCTestCase {
    private static let cwd = "/private/project"
    private static let session = "5c1966a4-5d60-489f-9fad-e5e7c9e53686"

    /// The rule Claude Code suggested in the probe of 2026-12-09, verbatim.
    private static var gitAdd: [String: Any] { [
        "type": "addRules",
        "rules": [["toolName": "Bash", "ruleContent": "git add *"]],
        "behavior": "allow",
        "destination": "localSettings",
    ] }

    /// A question of permission as Claude Code 2.1.340 sent it in the probe.
    private static func request(
        tool: String = "Bash",
        input: [String: Any] = ["command": "git add notes.txt && git status --short", "description": "Stage"],
        suggestions: [Any]? = [gitAdd],
        event: String = "PermissionRequest",
        agentID: String? = nil,
        cwd: String = PermissionGuardTests.cwd
    ) -> Data {
        var object: [String: Any] = [
            "session_id": session,
            "transcript_path": "/private/home/.claude/projects/p/5c1966a4.jsonl",
            "cwd": cwd,
            "permission_mode": "default",
            "hook_event_name": event,
            "tool_name": tool,
            "tool_input": input,
        ]
        if let suggestions { object["permission_suggestions"] = suggestions }
        if let agentID { object["agent_id"] = agentID }
        return try! JSONSerialization.data(withJSONObject: object)
    }

    private static func guardian(_ line: Line, asked: Date = Date(timeIntervalSince1970: 1_800_000_000.25)) -> PermissionGuard {
        PermissionGuard(line: line, pid: 4242, startedAt: { asked }, home: "/private/home", environment: [:])
    }

    private static func decision(_ output: Data?) throws -> JSONValue {
        let output = try XCTUnwrap(output)
        XCTAssertEqual(output.last, 0x0A)
        guard case let .object(root) = try JSONDecoder().decode(JSONValue.self, from: output),
              case let .object(specific)? = root["hookSpecificOutput"] else {
            XCTFail("no hookSpecificOutput")
            return .null
        }
        XCTAssertEqual(specific["hookEventName"], .string("PermissionRequest"))
        return specific["decision"] ?? .null
    }

    func testTheQuestionGoesToTheHelperWithItsAnswers() throws {
        let line = Line(option: nil)
        XCTAssertNil(Self.guardian(line).answer(vendor: .claude, input: Self.request()))

        let request = try XCTUnwrap(line.asked.first)
        XCTAssertEqual(request["vendor"], .string("claude"))
        XCTAssertEqual(request["session_id"], .string(Self.session))
        XCTAssertEqual(request["pid"], .number(4242))
        XCTAssertEqual(request["asked_at"], .string("2027-01-15T08:00:00.250Z"))
        XCTAssertEqual(request["tool"], .string("Bash"))
        XCTAssertEqual(request["what"], .string("git add notes.txt && git status --short"))
        XCTAssertEqual(request["options"], .array([
            .object(["kind": .string("allow")]),
            .object(["kind": .string("rule"), "text": .string("git add *")]),
            .object(["kind": .string("deny")]),
        ]))
        guard case let .askPermission(ask) = try HelperRouteRequest.decode(kind: .askPermission, payload: request) else {
            return XCTFail("not a question of permission")
        }
        XCTAssertEqual(ask.options.map(\.kind), [.allow, .rule, .deny])
    }

    func testYesIsABareAllow() throws {
        let decision = try Self.decision(Self.guardian(Line(option: 0)).answer(vendor: .claude, input: Self.request()))
        XCTAssertEqual(decision, .object(["behavior": .string("allow")]))
    }

    /// The suggestion goes back as Claude Code wrote it: the window names
    /// it by number and never writes a rule.
    func testYesAndDontAskAgainGivesTheSuggestionBackVerbatim() throws {
        let decision = try Self.decision(Self.guardian(Line(option: 1)).answer(vendor: .claude, input: Self.request()))
        XCTAssertEqual(decision, .object([
            "behavior": .string("allow"),
            "updatedPermissions": .array([.object([
                "type": .string("addRules"),
                "rules": .array([.object(["toolName": .string("Bash"), "ruleContent": .string("git add *")])]),
                "behavior": .string("allow"),
                "destination": .string("localSettings"),
            ])]),
        ]))
    }

    /// «Нет» is «No» in the terminal: denied, and the turn stopped.
    func testNoDeniesAndStopsTheTurn() throws {
        let decision = try Self.decision(Self.guardian(Line(option: 2)).answer(vendor: .claude, input: Self.request()))
        guard case let .object(fields) = decision else { return XCTFail("no decision") }
        XCTAssertEqual(fields["behavior"], .string("deny"))
        XCTAssertEqual(fields["interrupt"], .bool(true))
        XCTAssertNotNil(fields["message"])
    }

    /// Silence, a number the question does not have, or any doubt leaves
    /// the question to the terminal.
    func testNoAnswerOrAnUnknownOneSaysNothing() {
        for reply in [
            JSONValue.object(["option": .null]), .object(["option": .number(3)]), .object(["option": .number(-1)]),
            .object(["option": .number(0.5)]), .object(["option": .string("0")]), .object([:]), .null,
        ] {
            XCTAssertNil(Self.guardian(Line(reply: reply)).answer(vendor: .claude, input: Self.request()), "\(reply)")
        }
    }

    /// Answers only where the line shown is all of the call: a command cut,
    /// of several lines, or with a secret masked is shown, not answered.
    func testACallNotShownWholeIsNotAsked() {
        for command in [
            String(repeating: "x", count: PermissionAsk.longestWhat + 1),
            "git add a\ngit commit",
            "curl -H 'Authorization: Bearer abc' https://example.com",
            "GITHUB_TOKEN=abc git push",
        ] {
            let line = Line(option: 0)
            XCTAssertNil(Self.guardian(line).answer(vendor: .claude, input: Self.request(input: ["command": command])))
            XCTAssertTrue(line.asked.isEmpty, command)
        }
        let address = Line(option: 0)
        XCTAssertNil(Self.guardian(address).answer(
            vendor: .claude, input: Self.request(tool: "WebFetch", input: ["url": "https://example.com/a?token=1"])
        ))
        XCTAssertTrue(address.asked.isEmpty, "a query the line does not show")
    }

    /// The line keeps what joins an emoji and parts Persian letters (task
    /// 502), and shows it nowhere between other letters: such a call is not
    /// asked, for its file could be taken for another (the review of #502,
    /// finding 2).
    func testACallWithAJoinerItsLineDoesNotShowIsNotAsked() {
        for joiner in ["\u{200C}", "\u{200D}"] {
            let line = Line(option: 0)
            XCTAssertNil(Self.guardian(line).answer(
                vendor: .claude, input: Self.request(tool: "Read", input: ["file_path": "/etc/ho\(joiner)sts"])
            ))
            XCTAssertTrue(line.asked.isEmpty)
        }
    }

    /// «Да» from the window allows nothing the line hides: a key of the
    /// input outside the tool's own is shown, not answered. Bash's
    /// `dangerouslyDisableSandbox` would run the command shown out of the
    /// sandbox (the review of task 195, P2-1).
    func testAKeyOfTheInputTheGuardDoesNotKnowIsNotAsked() {
        for input: [String: Any] in [
            ["command": "curl https://example.com", "dangerouslyDisableSandbox": true],
            ["command": "curl https://example.com", "dangerouslyDisableSandbox": false],
            ["command": "ls", "description": "List", "sandbox": "off"],
        ] {
            let line = Line(option: 0)
            XCTAssertNil(Self.guardian(line).answer(vendor: .claude, input: Self.request(input: input)), "\(input)")
            XCTAssertTrue(line.asked.isEmpty, "\(input)")
        }
        let edit = Line(option: 0)
        XCTAssertNil(Self.guardian(edit).answer(vendor: .claude, input: Self.request(
            tool: "Edit", input: ["file_path": "\(Self.cwd)/a.dart", "old_string": "a", "new_string": "b", "mode": "x"]
        )))
        XCTAssertTrue(edit.asked.isEmpty)
    }

    /// Each tool's own keys are asked: what the line shows, the body of an
    /// edit, which it never shows — the question is the path, not the diff,
    /// as Claude Code's own rules go by path —, and what only narrows or
    /// shapes the call within what is shown.
    func testEveryKeyOfAToolsOwnIsAsked() {
        let inputs: [(String, [String: Any])] = [
            ("Bash", ["command": "git status", "description": "Status", "timeout": 60_000, "run_in_background": true]),
            ("Edit", ["file_path": "\(Self.cwd)/a.dart", "old_string": "a", "new_string": "b", "replace_all": true]),
            ("MultiEdit", ["file_path": "\(Self.cwd)/a.dart", "edits": [["old_string": "a", "new_string": "b"]]]),
            ("Write", ["file_path": "\(Self.cwd)/a.dart", "content": "x"]),
            ("NotebookEdit", ["notebook_path": "\(Self.cwd)/n.ipynb", "cell_id": "c1", "new_source": "x",
                              "cell_type": "code", "edit_mode": "replace"]),
            ("Read", ["file_path": "/etc/hosts", "offset": 1, "limit": 10, "pages": "1-2"]),
            ("Glob", ["pattern": "**/*.dart", "path": "/private/elsewhere"]),
            ("Grep", ["pattern": "x", "path": "/private/elsewhere", "glob": "*.dart", "type": "dart",
                      "output_mode": "content", "-A": 1, "-B": 1, "-C": 1, "context": 1, "-n": true, "-i": true,
                      "head_limit": 5, "offset": 1, "multiline": false]),
            ("WebFetch", ["url": "https://example.com/docs", "prompt": "Summarize"]),
            ("WebSearch", ["query": "swift", "allowed_domains": ["swift.org"], "blocked_domains": ["x.example"]]),
        ]
        for (tool, input) in inputs {
            let line = Line(option: 0)
            XCTAssertNotNil(
                Self.guardian(line).answer(vendor: .claude, input: Self.request(tool: tool, input: input, suggestions: [])),
                tool
            )
            XCTAssertEqual(line.asked.count, 1, tool)
        }
        XCTAssertEqual(Set(inputs.map(\.0)), Set(PermissionGuard.tools))
        XCTAssertEqual(Set(PermissionGuard.inputKeys.keys), Set(PermissionGuard.tools))
    }

    /// An edit of a file that gives the session new powers or runs code on
    /// its own is answered in the terminal alone: the window shows its path,
    /// never its body, and «Да» there would allow what the owner did not see
    /// (the owner's word on task 195's first offer: «исправить в этой
    /// задаче»). The path is read as the file system reads it: from `~`, from
    /// the session's folder, through `..`, and in any case.
    func testAnEditOfAFileThatGivesPowersIsNotAsked() {
        let edits: [(String, String)] = [
            ("Edit", "/private/home/.claude/settings.json"),
            ("Edit", "~/.claude/settings.json"),
            ("Write", ".claude/settings.local.json"),
            ("Write", "/private/project/.claude/hooks/stop.sh"),
            ("Write", "/private/project/.claude/skills/x/SKILL.md"),
            ("NotebookEdit", ".claude/n.ipynb"),
            ("Edit", ".Claude/Settings.JSON"),
            ("Write", "/private/home/.claude.json"),
            ("Write", ".mcp.json"),
            ("Write", "/private/home/.codex/config.toml"),
            ("Write", "/private/home/.gemini/config/hooks.json"),
            ("Edit", ".git/hooks/pre-commit"),
            ("MultiEdit", "../x/.git/config"),
            ("Edit", "lib/../.git/config"),
            ("Write", ".git"),
            ("Write", ".githooks/pre-push"),
            ("Write", "~/.gitconfig"),
            ("Write", "~/.config/git/config"),
            ("Write", "~/.zshrc"),
            ("Write", "~/.ZSHRC"),
            ("Write", "/private/home/.zprofile"),
            ("Write", "~/.zshenv"),
            ("Write", "~/.zlogin"),
            ("Write", "~/.bashrc"),
            ("Write", "~/.bash_profile"),
            ("Write", "~/.bash_login"),
            ("Write", "~/.profile"),
            ("Write", "/private/home/dotfiles/.zshrc"),
            ("Write", "~/.config/fish/config.fish"),
            ("Write", ".envrc"),
            ("Write", "~/Library/LaunchAgents/a.plist"),
            ("Write", "/Library/LaunchDaemons/a.plist"),
            ("Write", "~/.ssh/authorized_keys"),
            ("Edit", "~/.ssh/config"),
            ("Write", ".claude/worktrees/w/.claude/settings.json"),
            ("Write", ".claude/worktrees/w/.git"),
            ("Write", ".claude/worktrees/w"),
            ("Write", ".claude/worktrees/.git/hooks/pre-commit"),
            ("Write", ".claude/worktrees/notes.md"),
        ]
        for (tool, path) in edits {
            let line = Line(option: 0)
            XCTAssertNil(
                Self.guardian(line).answer(vendor: .claude, input: Self.request(tool: tool, input: Self.edit(tool, path))),
                "\(tool) \(path)"
            )
            XCTAssertTrue(line.asked.isEmpty, "\(tool) \(path)")
        }
    }

    /// Any other file's edit is asked: a name that only holds a word of the
    /// list (`docs/claude.md`, `.zshrc.md`), the agents' instructions —
    /// text, which no call they lead to is let through by —, and a checkout
    /// in a worktree of Claude Code's own (`.claude/worktrees/<name>/`).
    /// Reading such a file gives nothing and is asked too.
    func testAnEditOfAnyOtherFileIsAsked() {
        let edits: [(String, String)] = [
            ("Edit", "lib/a.dart"),
            ("Write", "docs/claude.md"),
            ("Write", "claude/settings.json"),
            ("Write", "a.claude/settings.json"),
            ("Write", "notes/.zshrc.md"),
            ("Write", ".gitignore"),
            ("Write", ".github/workflows/x.yml"),
            ("Write", "~/Library/LaunchAgentsOld/a.plist"),
            ("Write", "CLAUDE.md"),
            ("Write", "AGENTS.md"),
            ("Edit", ".git/../lib/a.dart"),
            ("Edit", "/private/project/.claude/worktrees/w/lib/a.dart"),
            ("Write", ".claude/worktrees/w/docs/handoff.md"),
            ("NotebookEdit", "n.ipynb"),
        ]
        for (tool, path) in edits {
            let line = Line(option: 0)
            XCTAssertNotNil(
                Self.guardian(line).answer(vendor: .claude, input: Self.request(tool: tool, input: Self.edit(tool, path))),
                "\(tool) \(path)"
            )
            XCTAssertEqual(line.asked.count, 1, "\(tool) \(path)")
        }
        for path in ["/private/home/.claude/settings.json", "~/.zshrc", ".git/config"] {
            let line = Line(option: 0)
            XCTAssertNotNil(Self.guardian(line).answer(
                vendor: .claude, input: Self.request(tool: "Read", input: ["file_path": path], suggestions: [])
            ), path)
        }
    }

    /// A link is followed as the edit would follow it: a file of the
    /// project that is a link to the owner's settings is his settings.
    func testAnEditThroughALinkIsReadWhereItLeads() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("permission-link-\(UUID().uuidString)").resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = root.appendingPathComponent("home/.claude")
        let project = root.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: settings, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: settings.appendingPathComponent("settings.json"))
        try FileManager.default.createSymbolicLink(
            at: project.appendingPathComponent("config"), withDestinationURL: settings
        )
        try FileManager.default.createSymbolicLink(
            at: project.appendingPathComponent("a.json"), withDestinationURL: settings.appendingPathComponent("settings.json")
        )
        for path in ["config/settings.json", "config/new.json", "a.json", "\(project.path)/config/hooks/x.sh"] {
            let line = Line(option: 0)
            XCTAssertNil(Self.guardian(line).answer(vendor: .claude, input: Self.request(
                tool: "Write", input: ["file_path": path, "content": "x"], suggestions: [], cwd: project.path
            )), path)
            XCTAssertTrue(line.asked.isEmpty, path)
        }
    }

    /// Settings moved out of home are settings where they are: the folder
    /// `CLAUDE_CONFIG_DIR` and `CODEX_HOME` name, from Claude Code's own
    /// environment. One empty or the root names no folder of power.
    func testSettingsMovedOutOfHomeAreFilesOfPower() {
        let environment = ["CLAUDE_CONFIG_DIR": "/private/conf/claude", "CODEX_HOME": "~/codex-home"]
        func asks(_ path: String, _ environment: [String: String]) -> Bool {
            let line = Line(option: 0)
            var guardian = Self.guardian(line)
            guardian.environment = environment
            _ = guardian.answer(vendor: .claude, input: Self.request(tool: "Write", input: Self.edit("Write", path)))
            return !line.asked.isEmpty
        }
        for path in ["/private/conf/claude/settings.json", "/private/conf/CLAUDE/hooks/x.sh", "~/codex-home/config.toml"] {
            XCTAssertFalse(asks(path, environment), path)
        }
        for path in ["/private/conf/claude-other/x.json", "/private/conf/x.json", "lib/a.dart"] {
            XCTAssertTrue(asks(path, environment), path)
        }
        for moved in ["", " ", "/"] {
            XCTAssertTrue(asks("lib/a.dart", ["CLAUDE_CONFIG_DIR": moved]), "«\(moved)»")
        }
    }

    /// The input of [tool]'s edit of [path], with a body the line never shows.
    private static func edit(_ tool: String, _ path: String) -> [String: Any] {
        switch tool {
        case "Edit": ["file_path": path, "old_string": "a", "new_string": "b"]
        case "MultiEdit": ["file_path": path, "edits": [["old_string": "a", "new_string": "b"]]]
        case "NotebookEdit": ["notebook_path": path, "new_source": "x"]
        default: ["file_path": path, "content": "x"]
        }
    }

    /// «Да, и принимать правки до конца сессии» says the session: a mode
    /// Claude Code would write anywhere else is not offered under it (the
    /// review of task 195, Minor-1).
    func testEditsAreAcceptedForTheSessionAlone() throws {
        for destination in ["localSettings", "projectSettings", "userSettings"] {
            let line = Line(option: nil)
            _ = Self.guardian(line).answer(vendor: .claude, input: Self.request(
                tool: "Edit", input: ["file_path": "\(Self.cwd)/a.dart", "old_string": "a", "new_string": "b"],
                suggestions: [["type": "setMode", "mode": "acceptEdits", "destination": destination]]
            ))
            let request = try XCTUnwrap(line.asked.first)
            XCTAssertEqual(request["options"], .array([
                .object(["kind": .string("allow")]), .object(["kind": .string("deny")]),
            ]), destination)
        }
    }

    /// An address with nothing to take away is shown as written and asked:
    /// `URLComponents` writes a path in Cyrillic, a space, `|` or brackets
    /// in percents and a Cyrillic domain in punycode, and the line shown was
    /// then not the address, so it was never answered.
    func testAnAddressIsAskedAsWritten() {
        for url in [
            "https://example.com/docs/page",
            "https://example.com/путь",
            "https://пример.рф/docs",
            "https://example.com/a b",
            "https://example.com/a|b[1]",
        ] {
            let line = Line(option: 0)
            XCTAssertNotNil(Self.guardian(line).answer(
                vendor: .claude, input: Self.request(tool: "WebFetch", input: ["url": url, "prompt": "P"], suggestions: [])
            ), url)
            XCTAssertEqual(line.asked.first?["what"], .string(url), url)
        }
    }

    /// Not the guard's: the picker, a subagent's call, a tool the window
    /// does not answer, Codex, another event.
    func testOthersQuestionsAreNotAsked() {
        let line = Line(option: 0)
        let guardian = Self.guardian(line)
        XCTAssertNil(guardian.answer(vendor: .claude, input: Self.request(tool: "AskUserQuestion", input: ["questions": []])))
        XCTAssertNil(guardian.answer(vendor: .claude, input: Self.request(agentID: "a1")))
        XCTAssertNil(guardian.answer(vendor: .claude, input: Self.request(tool: "mcp__srv__tool", input: ["command": "x"])))
        XCTAssertNil(guardian.answer(vendor: .claude, input: Self.request(tool: "ExitPlanMode", input: ["plan": "x"])))
        XCTAssertNil(guardian.answer(vendor: .codex, input: Self.request()))
        XCTAssertNil(guardian.answer(vendor: .claude, input: Self.request(event: "PreToolUse")))
        XCTAssertTrue(line.asked.isEmpty)
    }

    /// The suggestions the window offers: a rule of `allow`, a folder, edits
    /// accepted for the session, reading for the session. Never a mode that
    /// lets everything go, a rule taken away or replaced, a rule of `deny`
    /// or `ask`, nor one not shown whole. The probe's words for each.
    func testOnlyTheSuggestionsThatAllowWhatTheyShowAreOffered() throws {
        let suggestions: [Any] = [
            Self.gitAdd,
            ["type": "addDirectories", "directories": ["/private/home/other"], "destination": "session"],
            ["type": "setMode", "mode": "acceptEdits", "destination": "session"],
            ["type": "setMode", "mode": "bypassPermissions", "destination": "session"],
            ["type": "setMode", "mode": "auto", "destination": "session"],
            ["type": "addRules", "rules": [["toolName": "Read", "ruleContent": "//private/tmp/probe/**"]],
             "behavior": "allow", "destination": "session"],
            ["type": "addRules", "rules": [["toolName": "Bash", "ruleContent": "rm *"]],
             "behavior": "deny", "destination": "localSettings"],
            ["type": "addRules", "rules": [["toolName": "Bash", "ruleContent": "git *"]],
             "behavior": "ask", "destination": "localSettings"],
            ["type": "removeRules", "rules": [["toolName": "Bash", "ruleContent": "git *"]],
             "behavior": "allow", "destination": "localSettings"],
            ["type": "replaceRules", "rules": [["toolName": "Bash", "ruleContent": "git *"]],
             "behavior": "allow", "destination": "localSettings"],
            ["type": "addRules", "rules": [["toolName": "Bash", "ruleContent": "git add\n*"]],
             "behavior": "allow", "destination": "localSettings"],
            ["type": "addRules", "rules": [["toolName": "Bash",
                                            "ruleContent": String(repeating: "y", count: PermissionAsk.longestWhat + 1)]],
             "behavior": "allow", "destination": "localSettings"],
            ["type": "addRules", "rules": [], "behavior": "allow", "destination": "localSettings"],
            ["type": "addRules", "rules": [["toolName": "WebFetch", "ruleContent": "domain:example.com"]],
             "behavior": "allow", "destination": "projectSettings"],
            "not an object",
        ]
        let line = Line(option: nil)
        _ = Self.guardian(line).answer(vendor: .claude, input: Self.request(suggestions: suggestions))
        let request = try XCTUnwrap(line.asked.first)
        XCTAssertEqual(request["options"], .array([
            .object(["kind": .string("allow")]),
            .object(["kind": .string("rule"), "text": .string("git add *")]),
            .object(["kind": .string("directory"), "text": .string("~/other")]),
            .object(["kind": .string("accept_edits")]),
            .object(["kind": .string("read"), "text": .string("//private/tmp/probe/**")]),
            .object(["kind": .string("rule"), "text": .string("WebFetch(domain:example.com)")]),
            .object(["kind": .string("deny")]),
        ]))
    }

    /// Each answer gives back its own suggestion, the one at its place
    /// among those offered, not at its place among all.
    func testAnAnswerGivesBackItsOwnSuggestion() throws {
        let edits: [String: Any] = ["type": "setMode", "mode": "acceptEdits", "destination": "session"]
        let suggestions: [Any] = [
            ["type": "setMode", "mode": "bypassPermissions", "destination": "session"],
            edits,
        ]
        let decision = try Self.decision(Self.guardian(Line(option: 1)).answer(
            vendor: .claude,
            input: Self.request(tool: "Edit", input: ["file_path": "\(Self.cwd)/lib/a.dart", "old_string": "a"],
                                suggestions: suggestions)
        ))
        XCTAssertEqual(decision, .object([
            "behavior": .string("allow"),
            "updatedPermissions": .array([.object([
                "type": .string("setMode"), "mode": .string("acceptEdits"), "destination": .string("session"),
            ])]),
        ]))
    }

    /// With no suggestion the question is still answered: yes or no.
    func testWithoutSuggestionsTheWindowSaysYesOrNo() throws {
        let line = Line(option: nil)
        _ = Self.guardian(line).answer(
            vendor: .claude, input: Self.request(tool: "Read", input: ["file_path": "/etc/hosts"], suggestions: nil)
        )
        let request = try XCTUnwrap(line.asked.first)
        XCTAssertEqual(request["what"], .string("/etc/hosts"))
        XCTAssertEqual(request["options"], .array([
            .object(["kind": .string("allow")]), .object(["kind": .string("deny")]),
        ]))
    }

    /// The matcher the guard stands behind names the picker and every tool
    /// the window answers, and nothing else.
    func testTheGuardsMatcherNamesThePickerAndTheToolsItAnswers() {
        XCTAssertEqual(
            ClaudeHookAdapter.questionGuardMatcher,
            "AskUserQuestion|Bash|Edit|MultiEdit|Write|NotebookEdit|Read|Glob|Grep|WebFetch|WebSearch"
        )
        XCTAssertEqual(ClaudeHookAdapter.questionGuardEvent, "PermissionRequest")
    }

    /// A question of permission is the permission guards' alone: the device
    /// guard, which stands on the same line, never answers it with a
    /// PreToolUse, nor takes its notices.
    func testTheDeviceGuardNeverAnswersAQuestionOfPermission() {
        let device = DeviceGuard(line: Denying())
        let line = Line(option: nil)
        XCTAssertNil(HookBridgeRunner(receivedAt: Date.init, requestID: { "r" }).guardAnswer(
            arguments: ["--guard", "--vendor", "claude"], input: Self.request(input: ["command": "adb install a.apk"]),
            guardian: device, permissionGuard: Self.guardian(line), startedAt: .now()
        ))
        XCTAssertEqual(line.asked.count, 1)
        XCTAssertNil(HookBridgeRunner(receivedAt: Date.init, requestID: { "r" }).guardAnswer(
            arguments: ["--guard", "--vendor", "claude"], input: Self.request(input: ["command": "adb install a.apk"]),
            guardian: device, startedAt: .now()
        ))
    }

    /// Without Saqlume the guard gives up at once, and the terminal asks:
    /// a question is not held for a helper that is not there. A helper that
    /// stopped waiting for its own sake is asked again, as the picker's.
    func testWithoutAHelperTheGuardGivesUpAtOnce() {
        let away = AskingLine([.failure(HelperLineError.noHelper(path: "/socket")), .success(.object(["option": .number(0)]))])
        XCTAssertNil(UnixSocketPickerGuardLine.ask(
            away, [:], route: "ask_permission", waitsForHelper: false, patience: .seconds(60), pause: .zero
        ))
        XCTAssertEqual(away.count, 1)
        XCTAssertEqual(away.routes, ["ask_permission"])

        let restarted = AskingLine([
            .success(.object(["option": .null, "again": .bool(true)])),
            .failure(HelperLineError.noHelper(path: "/socket")),
            .success(.object(["option": .number(0)])),
        ])
        XCTAssertEqual(
            UnixSocketPickerGuardLine.ask(
                restarted, [:], route: "ask_permission", waitsForHelper: false, patience: .seconds(60), pause: .zero
            ),
            .object(["option": .number(0)])
        )
        XCTAssertEqual(restarted.count, 3)
    }
}

private final class Line: PickerGuardLine, @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [[String: JSONValue]] = []
    private let reply: JSONValue?

    init(reply: JSONValue?) { self.reply = reply }

    convenience init(option: Int?) {
        self.init(reply: .object(["option": option.map { .number(Double($0)) } ?? .null]))
    }

    var asked: [[String: JSONValue]] { lock.withLock { requests } }

    func answers(_ request: [String: JSONValue]) -> JSONValue? {
        lock.withLock { requests.append(request) }
        return reply
    }
}

private final class AskingLine: PickerAskingLine, @unchecked Sendable {
    private let lock = NSLock()
    private var replies: [Result<JSONValue, any Error>]
    private var asked: [String] = []

    init(_ replies: [Result<JSONValue, any Error>]) { self.replies = replies }

    var count: Int { lock.withLock { asked.count } }
    var routes: [String] { lock.withLock { asked } }

    func askBlocking(_ route: String, _ arguments: [String: JSONValue], patience: Duration) throws -> JSONValue {
        let reply = lock.withLock {
            asked.append(route)
            return replies.isEmpty ? Result.failure(HelperLineError.timedOut(patience)) : replies.removeFirst()
        }
        return try reply.get()
    }
}

/// A helper that denies every command: the device guard would answer.
private struct Denying: DeviceGuardLine {
    func verdict(_ request: [String: JSONValue]) -> JSONValue? {
        .object(["verdict": .string("deny"), "reason": .string("held")])
    }
}
