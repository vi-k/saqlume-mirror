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

    /// A secret's word is a whole part of the name, between `_`, `-` and its
    /// ends, not any run of its letters: `--author=` is no `auth`, nor
    /// `keyboard=` and `monkey=` a `key`. A line masked for nothing was shown
    /// and never answered (the review of task 195, Minor-5).
    func testASecretsWordIsAWholePartOfTheName() {
        for plain in [
            "git commit --author=me -m x", "setxkbmap keyboard=us", "zoo monkey=1", "make KEYS=1",
            "env AUTHOR_NAME=me x", "x --tokenize=yes", "x secretary=bob",
        ] {
            XCTAssertEqual(PermissionAsk.masked(plain), plain, plain)
        }
        XCTAssertEqual(PermissionAsk.masked("API_KEY=abc x"), "API_KEY=*** x")
        XCTAssertEqual(PermissionAsk.masked("x --auth-token=abc"), "x --auth-token=***")
        XCTAssertEqual(PermissionAsk.masked("x --api-key=abc"), "x --api-key=***")
        XCTAssertEqual(PermissionAsk.masked("MY_SECRET_VALUE=abc"), "MY_SECRET_VALUE=***")
        XCTAssertEqual(PermissionAsk.masked("x key=abc"), "x key=***")
        XCTAssertEqual(PermissionAsk.masked("x Auth=abc"), "x Auth=***")
    }

    /// A name's parts are parted by case and digits too, and a secret's
    /// compound written as one word is a secret's word; a header names its
    /// secret with a colon (the review of task 195, round 2, Minor-1).
    func testASecretsNameIsReadInEveryShape() {
        for (line, shown) in [
            ("APIKEY=sk-1 x", "APIKEY=*** x"),
            ("OPENAI_APIKEY=sk-1 x", "OPENAI_APIKEY=*** x"),
            ("x apiKey=abc", "x apiKey=***"),
            ("x accessToken=abc", "x accessToken=***"),
            ("x authToken=abc", "x authToken=***"),
            ("PRIVATEKEY=abc x", "PRIVATEKEY=*** x"),
            ("KEY1=abc x", "KEY1=*** x"),
            ("DB_PASSWORD2=abc x", "DB_PASSWORD2=*** x"),
            ("x --clientSecret=abc", "x --clientSecret=***"),
            ("curl -H 'x-api-key: abc' https://x.example", "curl -H 'x-api-key: ***' https://x.example"),
            ("curl -H \"X-Auth-Token: abc def\" x", "curl -H \"X-Auth-Token: ***\" x"),
            ("curl -H 'Cookie:a=b' x", "curl -H 'Cookie:***' x"),
            ("printf 'api_key: \"abc\"'", "printf 'api_key: ***'"),
        ] {
            XCTAssertEqual(PermissionAsk.masked(line), shown, line)
        }
        for plain in [
            "git commit --author=me -m x", "setxkbmap keyboard=us", "zoo monkey=1", "make KEYS=1",
            "env AUTHOR_NAME=me x", "x --tokenize=yes", "x secretary=bob", "x authorName=me", "x KeyboardLayout=us",
            "open https://x.example/?page=2", "c++ std::key::x", "docker run -v keys:/x img",
        ] {
            XCTAssertEqual(PermissionAsk.masked(plain), plain, plain)
        }
        XCTAssertEqual(
            PermissionAsk.masked("curl 'https://x.example/?client_secret=s3&page=2'"),
            "curl 'https://x.example/?client_secret=***&page=2'",
            "a name before the colon of a link takes nothing after it"
        )
    }

    /// A value is a whole word of the shell: quoted pieces and bare ones
    /// glued to them, up to a space, `&`, `;` or `|`. A quote right before a
    /// space or the end closes what the name stands in (the review of task
    /// 195, round 3, Minor-2).
    func testAValueIsAWholeWordOfTheShell() {
        for (line, shown) in [
            ("TOKEN=abc\"def\" x", "TOKEN=*** x"),
            ("TOKEN=\"abc\"def x", "TOKEN=*** x"),
            ("TOKEN='a b'\"c\"d|x", "TOKEN=***|x"),
            ("x-api-key:abc'def'", "x-api-key:***"),
            ("x Authorization: abc'def' y", "x Authorization: *** y"),
            ("x Bearer abc\"def\" y", "x Bearer *** y"),
            ("curl -H \"Bearer abc\" x", "curl -H \"Bearer ***\" x"),
            ("x --authorization=abc'def' y", "x --authorization=*** y"),
            ("curl -d 'api_key=abc' -H 'X: y'", "curl -d 'api_key=***' -H 'X: y'"),
            ("curl -H 'x-api-key: abc' -H 'X: y'", "curl -H 'x-api-key: ***' -H 'X: y'"),
            ("TOKEN=abc\"def x", "TOKEN=***\"def x"),
        ] {
            XCTAssertEqual(PermissionAsk.masked(line), shown, line)
        }
    }

    /// In double quotes `\"` closes nothing, as the shell and JSON read it;
    /// in single quotes the shell knows no escapes.
    func testAnEscapedQuoteInDoubleQuotesClosesNothing() {
        for (line, shown) in [
            (#"{"token":"a\"b"}"#, #"{"token":***}"#),
            (#"TOKEN="a\"b" x"#, "TOKEN=*** x"),
            (#"TOKEN="a\\" x"#, "TOKEN=*** x"),
            (#"x-api-key: "a\"b" y"#, "x-api-key: *** y"),
            (#"TOKEN='a\' x"#, "TOKEN=*** x"),
            (#"TOKEN="a\" x"#, #"TOKEN="a\" x"#),
        ] {
            XCTAssertEqual(PermissionAsk.masked(line), shown, line)
        }
    }

    /// A key of JSON names its secret with a quote before the colon: its
    /// value is masked, and the line's quotes and braces after it stay (the
    /// review of task 195, round 3, Minor-3).
    func testAKeyOfJSONNamesASecret() {
        for (line, shown) in [
            ("curl -d '{\"apiKey\":\"sk-1\"}'", "curl -d '{\"apiKey\":***}'"),
            ("{\"api_key\": \"sk\"}", "{\"api_key\": ***}"),
            ("{\"token\":123,\"page\":2}", "{\"token\":***,\"page\":2}"),
            ("{\"a\":1,\"secret\":\"s\",\"b\":[\"x\"]}", "{\"a\":1,\"secret\":***,\"b\":[\"x\"]}"),
        ] {
            XCTAssertEqual(PermissionAsk.masked(line), shown, line)
        }
        for plain in [
            "rg \"key\"", "rg \"key\" src", "git commit --author=me -m x", "setxkbmap keyboard=us", "make KEYS=1",
            "c++ std::key::x", "open https://u:p@h.example/x", "{\"page\":\"2\"}",
        ] {
            XCTAssertEqual(PermissionAsk.masked(plain), plain, plain)
        }
    }

    /// Long lines are read in one pass: a quote never closed, a run of
    /// names, a value that runs to the end. The bound is 3 s a line: one
    /// pass takes 0.03 s on a developer's Mac and 0.57 s on the mirror's CI
    /// runner beside two other shards (2026-12-13), while a quote looked
    /// for again to the line's end from every quote takes 12 s on the same
    /// Mac. 0.5 s failed on the runner.
    func testALongLineIsMaskedInTime() {
        let lines = [
            String(repeating: "key=\"", count: 16_000),
            String(repeating: "key='", count: 16_000),
            String(repeating: "a_b-", count: 20_000) + "=x",
            String(repeating: "aB1", count: 26_000) + "Key=x",
            "x-api-key: " + String(repeating: "a ", count: 40_000),
            String(repeating: "token: ", count: 11_000),
            String(repeating: "q", count: 80_000),
            String(repeating: "key=a\"", count: 13_000),
            String(repeating: "TOKEN=a\"b\" ", count: 7_000),
            String(repeating: "\"key\":\"", count: 11_000),
            String(repeating: "{\"token\":1,", count: 7_000),
            String(repeating: "Bearer a\"", count: 9_000),
            String(repeating: "x-api-key:a'", count: 7_000),
            String(repeating: "aB1", count: 26_000) + "Key\":x",
            "key=\"" + String(repeating: #"\""#, count: 40_000),
            String(repeating: #"key="a\""#, count: 11_000),
        ]
        for line in lines {
            let start = Date()
            _ = PermissionAsk.masked(line)
            XCTAssertLessThan(Date().timeIntervalSince(start), 3, String(line.prefix(12)))
        }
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
