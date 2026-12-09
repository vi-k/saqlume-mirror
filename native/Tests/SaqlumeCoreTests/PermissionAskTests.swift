import Foundation
import XCTest
@testable import SaqlumeCore

/// What the bridge takes of a question of permission for the Conversation:
/// the tool and a short line of what it is about to do, from known keys
/// alone, never the body of an edit, a prompt or a secret. The owner's task
/// 195, `design.md`, «Как сокращать ввод».
final class PermissionAskTests: XCTestCase {
    private let cwd = "/Users/example/work/saqlume"
    private let home = "/Users/example"

    private func what(
        _ tool: String,
        _ input: [String: Any],
        vendor: AgentVendor = .claude
    ) -> String? {
        PermissionAsk.asked(
            vendor: vendor,
            payload: ["tool_name": tool, "tool_input": input, "cwd": cwd],
            home: home
        )?.what
    }

    func testABashCommandIsShownAsTyped() {
        XCTAssertEqual(what("Bash", ["command": "git status", "description": "Show status"]), "git status")
    }

    func testAFilesToolShowsItsPathInsideTheFolderOrHome() {
        XCTAssertEqual(what("Edit", [
            "file_path": "\(cwd)/lib/main.dart", "old_string": "OLD_CANARY", "new_string": "NEW_CANARY",
        ]), "lib/main.dart")
        XCTAssertEqual(what("MultiEdit", ["file_path": "\(cwd)/a.swift", "edits": [["old_string": "x"]]]), "a.swift")
        XCTAssertEqual(what("Write", ["file_path": "\(home)/notes/todo.md", "content": "BODY_CANARY"]), "~/notes/todo.md")
        XCTAssertEqual(what("Read", ["file_path": "/etc/hosts"]), "/etc/hosts")
        XCTAssertEqual(what("Read", ["file_path": "\(cwd)-old/x.md"]), "~/work/saqlume-old/x.md", "a sibling is no inside")
        XCTAssertEqual(what("NotebookEdit", ["notebook_path": "\(cwd)/n.ipynb", "new_source": "BODY"]), "n.ipynb")
    }

    func testASearchShowsItsPatternAndWhere() {
        XCTAssertEqual(what("Grep", ["pattern": "TODO", "path": "\(cwd)/lib"]), "TODO · lib")
        XCTAssertEqual(what("Glob", ["pattern": "**/*.swift"]), "**/*.swift")
    }

    func testTheWebShowsTheAddressWithoutWhatMayBeSecretAndTheQuery() {
        XCTAssertEqual(
            what("WebFetch", ["url": "https://user:pw@example.com/a/b?token=SECRET#part", "prompt": "PROMPT_CANARY"]),
            "https://example.com/a/b"
        )
        // Nothing to take away: as written, not in percents or punycode.
        XCTAssertEqual(what("WebFetch", ["url": "https://пример.рф/путь"]), "https://пример.рф/путь")
        XCTAssertEqual(what("WebFetch", ["url": " https://example.com/a b "]), "https://example.com/a b")
        XCTAssertEqual(what("WebSearch", ["query": "swift regex"]), "swift regex")
    }

    func testAPlanShowsItsFirstLine() {
        XCTAssertEqual(what("ExitPlanMode", ["plan": "\n\n  # Ship it  \n- step one\n"]), "# Ship it")
    }

    func testAnUnknownToolShowsItsFirstKnownString() {
        XCTAssertEqual(
            what("mcp__github__create_issue", ["title": "Crash on start", "body": "BODY_CANARY"]),
            "Crash on start"
        )
        XCTAssertEqual(what("mcp__x__y", ["count": 3, "url": "https://a.example/p?q=1"]), "https://a.example/p")
        XCTAssertEqual(what("mcp__x__run", ["cmd": "make", "path": "\(cwd)/x"]), "make", "the first by the list")
    }

    func testNothingElseOfTheInputGoesOn() {
        for input: [String: Any] in [
            ["content": "BODY_CANARY"],
            ["prompt": "PROMPT_CANARY"],
            ["api_key": "SECRET_CANARY", "auth_token": "SECRET_CANARY"],
            ["password": "SECRET_CANARY"],
            ["command": 42],
            [:],
        ] {
            let asked = PermissionAsk.asked(
                vendor: .claude,
                payload: ["tool_name": "mcp__x__y", "tool_input": input, "cwd": cwd],
                home: home
            )
            XCTAssertEqual(asked?.tool, "mcp__x__y", "\(input)")
            XCTAssertNil(asked?.what, "\(input)")
        }
        XCTAssertNil(what("Bash", ["description": "no command"]))
    }

    func testThePickerIsNoQuestionOfPermission() {
        XCTAssertNil(PermissionAsk.asked(
            vendor: .claude,
            payload: ["tool_name": "AskUserQuestion", "tool_input": ["questions": []], "cwd": cwd],
            home: home
        ))
    }

    func testAToolNamedOutOfShapeIsNoQuestionShown() {
        for tool in ["", "Bash; rm", "Тул", String(repeating: "t", count: 129)] {
            XCTAssertNil(PermissionAsk.asked(
                vendor: .claude,
                payload: ["tool_name": tool, "tool_input": ["command": "ls"], "cwd": cwd],
                home: home
            ), tool)
        }
        XCTAssertNil(PermissionAsk.asked(vendor: .claude, payload: ["cwd": cwd], home: home))
        XCTAssertEqual(
            PermissionAsk.asked(
                vendor: .claude,
                payload: ["tool_name": String(repeating: "t", count: 128), "cwd": cwd],
                home: home
            )?.tool.count,
            128
        )
    }

    func testTheLineIsOneAndCutWithAnEllipsis() throws {
        XCTAssertEqual(what("Bash", ["command": "cd lib &&\n  flutter   test\n"]), "cd lib && flutter test")
        let long = try XCTUnwrap(what("Bash", ["command": String(repeating: "a", count: 500)]))
        XCTAssertEqual(long.count, PermissionAsk.longestWhat)
        XCTAssertTrue(long.hasSuffix("…"))
        XCTAssertEqual(PermissionAsk.cut(long), long, "cut once, the same again")
        XCTAssertNil(PermissionAsk.cut(" \n\t "))
    }

    func testSecretsInTheLineAreMasked() {
        XCTAssertEqual(
            what("Bash", ["command": "curl -H 'Authorization: Bearer abc.def' https://x.example"]),
            "curl -H 'Authorization: ***' https://x.example"
        )
        XCTAssertEqual(what("Bash", ["command": "curl -H \"Bearer abc\" x"]), "curl -H \"Bearer ***\" x")
        XCTAssertEqual(
            what("Bash", ["command": "GITHUB_TOKEN=ghp_1 API_KEY='a b' db_password=\"x\" PATH=/bin make"]),
            "GITHUB_TOKEN=*** API_KEY=*** db_password=*** PATH=/bin make"
        )
        XCTAssertEqual(
            what("Bash", ["command": "curl 'https://x.example/?client_secret=s3&page=2'"]),
            "curl 'https://x.example/?client_secret=***&page=2'"
        )
    }

    func testCodexCommandsAreReadInTheirShapes() {
        XCTAssertEqual(what("Bash", ["command": "cargo test"], vendor: .codex), "cargo test")
        XCTAssertEqual(
            what("exec_command", ["command": ["bash", "-lc", "git log -1 && ls"]], vendor: .codex),
            "git log -1 && ls"
        )
        XCTAssertEqual(
            what("shell", ["command": ["/bin/zsh", "-c", "make all"]], vendor: .codex),
            "make all"
        )
        XCTAssertEqual(
            what("shell", ["command": ["git", "commit", "-m", "two words"]], vendor: .codex),
            "git commit -m 'two words'"
        )
    }

    func testACodexPatchShowsItsFilesAndNotItsBody() {
        let patch = """
        *** Begin Patch
        *** Update File: \(cwd)/lib/a.dart
        @@
        -BODY_CANARY
        +BODY_CANARY
        *** Add File: docs/new.md
        +BODY_CANARY
        *** Delete File: old.txt
        *** End Patch
        """
        XCTAssertEqual(what("apply_patch", ["command": patch], vendor: .codex), "lib/a.dart, docs/new.md, old.txt")
        XCTAssertEqual(what("apply_patch", ["patch": patch], vendor: .codex), "lib/a.dart, docs/new.md, old.txt")
        XCTAssertEqual(
            what("apply_patch", ["changes": ["\(cwd)/b.swift": ["unified_diff": "BODY_CANARY"], "\(cwd)/a.swift": [:]]],
                 vendor: .codex),
            "a.swift, b.swift"
        )
        XCTAssertNil(what("apply_patch", ["command": "BODY_CANARY"], vendor: .codex))
    }
}
