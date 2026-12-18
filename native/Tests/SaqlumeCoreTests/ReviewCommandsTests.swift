import Foundation
import XCTest

@testable import SaqlumeCore

/// The command lines of a review's agents (task 390): what they ask of
/// `codex exec` and `claude -p`, run by a real `/bin/sh` against programs
/// standing in for them.
final class ReviewCommandsTests: XCTestCase {
    private var root = ""
    private let fm = FileManager.default

    override func setUpWithError() throws {
        // A quote and a space in every path: the command reads them whole.
        root = testTemporaryRoot + "/review cmd's " + String(UUID().uuidString.prefix(6))
        try fm.createDirectory(atPath: root + "/bin", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: root + "/run", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: root + "/brief", withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? fm.removeItem(atPath: root) }

    // MARK: Lines

    func testCodexInItsCloneWritesThereAndInTheNamedFoldersWithNoServerAndNoApps() {
        let line = ReviewCommands.command(
            order(.codex, model: "gpt-6.3", effort: "high", writes: ["~/.pub-cache", "/opt/x"], servers: ["saqlume", "my tool"]),
            home: "/Users/я")
        XCTAssertTrue(line.hasPrefix("git clone -q --shared --no-checkout \(q(root + "/repo")) \(q(clone)) && git -C"), line)
        for words in [
            "exec codex exec --ephemeral -s workspace-write -c sandbox_workspace_write.network_access=true",
            "--add-dir '/Users/я/.pub-cache' --add-dir /opt/x",
            #"-c 'approval_policy="never"' --disable apps"#,
            "-c mcp_servers.saqlume.enabled=false -c 'mcp_servers.\"my tool\".enabled=false'",
            "-m gpt-6.3 -c model_reasoning_effort=high --json -o",
        ] {
            XCTAssertTrue(line.contains(words), "\(words)\n\(line)")
        }
        XCTAssertFalse(line.contains("skip-git-repo-check"), line)
    }

    func testCodexWithoutGitReadsTheProjectInPlace() {
        let line = ReviewCommands.command(order(.codex, source: .folder(root + "/project"), writes: ["/opt/x"]))
        XCTAssertTrue(
            line.hasPrefix("cd \(q(root + "/project")) && exec codex exec --ephemeral -s read-only --skip-git-repo-check"),
            line)
        XCTAssertFalse(line.contains("git clone"), line)
        XCTAssertFalse(line.contains("--add-dir"), line)
        XCTAssertFalse(line.contains(" -m "), line)
        XCTAssertFalse(line.contains("model_reasoning_effort"), line)
    }

    func testClaudeIsSafeWithItsToolsAndItsSandbox() throws {
        let given = order(.claude, model: "opus", effort: "high", writes: ["~/.pub-cache"])
        let line = ReviewCommands.command(given, home: "/Users/я")
        XCTAssertTrue(
            line.contains(
                "exec claude -p --safe-mode --strict-mcp-config --no-session-persistence --output-format json "
                    + "--permission-mode dontAsk --settings \(q(root + "/run/settings.json")) --add-dir \(q(root + "/brief")) "
                    + "--model opus --effort high --allowedTools Bash,Read,Grep,Glob < \(q(root + "/run/request")) "
                    + "> \(q(root + "/run/answer"))"),
            line)
        let settings = try XCTUnwrap(
            JSONSerialization.jsonObject(with: ReviewCommands.settings(given, home: "/Users/я")) as? [String: Any])
        let sandbox = try XCTUnwrap(settings["sandbox"] as? [String: Any])
        XCTAssertEqual(sandbox["enabled"] as? Bool, true)
        XCTAssertEqual(sandbox["allowUnsandboxedCommands"] as? Bool, false)
        XCTAssertEqual((sandbox["network"] as? [String: Any])?["allowedDomains"] as? [String], ["*"])
        XCTAssertEqual((sandbox["network"] as? [String: Any])?["allowLocalBinding"] as? Bool, true)
        XCTAssertEqual((sandbox["filesystem"] as? [String: Any])?["allowWrite"] as? [String], ["/Users/я/.pub-cache"])
        // `--add-dir` opens the brief for writing too, and it lies in the
        // project's tracker (tried alive 2026-12-17, the trial of task 390).
        XCTAssertEqual((sandbox["filesystem"] as? [String: Any])?["denyWrite"] as? [String], [root + "/brief"])

        // Without git it writes nothing of the project's.
        let bare = order(.claude, source: .folder(root + "/project"), writes: ["~/.pub-cache"])
        let denied = try XCTUnwrap(
            JSONSerialization.jsonObject(with: ReviewCommands.settings(bare, home: "/h")) as? [String: Any])
        XCTAssertEqual(
            ((denied["sandbox"] as? [String: Any])?["filesystem"] as? [String: Any])?["denyWrite"] as? [String],
            [root + "/brief", root + "/project"])
        XCTAssertNil(((denied["sandbox"] as? [String: Any])?["filesystem"] as? [String: Any])?["allowWrite"])
    }

    func testClaudeSignsInWithTheLoginItIsGivenAndCodexWithItsOwn() {
        var given = order(.claude)
        XCTAssertEqual(ReviewCommands.environment(given), [:])
        given.login = ClaudeLogin(storage: "/Users/я/.claude-b", configDirectory: nil)
        XCTAssertEqual(ReviewCommands.environment(given), ["CLAUDE_SECURESTORAGE_CONFIG_DIR": "/Users/я/.claude-b"])
        given.login = ClaudeLogin(storage: "", configDirectory: "/c")
        XCTAssertEqual(
            ReviewCommands.environment(given), ["CLAUDE_SECURESTORAGE_CONFIG_DIR": "", "CLAUDE_CONFIG_DIR": "/c"])
        var codex = order(.codex)
        codex.login = ClaudeLogin(storage: "/x")
        XCTAssertEqual(ReviewCommands.environment(codex), [:])
    }

    func testAWordIsQuotedOnlyWhenAShellWouldSplitIt() {
        XCTAssertEqual(ReviewCommands.quoted("gpt-6.3"), "gpt-6.3")
        XCTAssertEqual(ReviewCommands.quoted("a b"), "'a b'")
        XCTAssertEqual(ReviewCommands.quoted("it's"), #"'it'\''s'"#)
        XCTAssertEqual(ReviewCommands.quoted("$HOME"), "'$HOME'")
        XCTAssertEqual(ReviewCommands.quoted(""), "''")
    }

    // MARK: Runs

    func testCodexRunsInItsCloneOnTheCommitAndItsLastAnswerIsTheReport() throws {
        let commit = try repository()
        program("codex", #"printf '%s\n' "$@" > "$ARGS"; pwd -P > "$WHERE"; git rev-parse HEAD >> "$WHERE"; cat > "$ASKED"; while [ "$#" -gt 1 ]; do [ "$1" = -o ] && out=$2; shift; done; printf 'Отчёт\n' > "$out"; echo '{"type":"turn.completed"}'"#)
        let given = order(.codex, source: .clone(repository: root + "/repo", commit: commit))
        XCTAssertTrue(ReviewCommands.lay(given, request: "Прочти задание в файле /x и выполни его."))
        let code = try run(given)
        XCTAssertEqual(code, 0)
        let place = try String(contentsOfFile: root + "/where", encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(place.first.map(String.init), real(clone))
        XCTAssertEqual(place.last.map(String.init), commit)
        XCTAssertEqual(try String(contentsOfFile: root + "/asked", encoding: .utf8), "Прочти задание в файле /x и выполни его.\n")
        XCTAssertEqual(ReviewCommands.answer(given, code: code, lastLine: nil), .report("Отчёт\n"))
        // The repository is not touched: the clone borrows its objects.
        XCTAssertEqual(git(["status", "--porcelain"], in: root + "/repo"), "")
    }

    func testCodexThatFailsSaysWhyInItsEvents() throws {
        let commit = try repository()
        program("codex", #"echo '{"type":"error","message":"stream error"}'; echo '{"type":"turn.failed","error":{"message":"You'"'"'ve hit your usage limit."}}'; exit 1"#)
        let given = order(.codex, source: .clone(repository: root + "/repo", commit: commit))
        XCTAssertTrue(ReviewCommands.lay(given, request: "r"))
        let code = try run(given)
        XCTAssertEqual(code, 1)
        let answer = ReviewCommands.answer(given, code: code, lastLine: "last")
        XCTAssertEqual(answer, .failed(said: "You've hit your usage limit."))
        guard case let .failed(said) = answer else { return }
        XCTAssertEqual(ReviewBook.why(code: code, said: said, timedOut: false), .limit)
    }

    func testAProgramThatIsNotThereExitsWith127() throws {
        let commit = try repository()
        let given = order(.codex, source: .clone(repository: root + "/repo", commit: commit))
        XCTAssertTrue(ReviewCommands.lay(given, request: "r"))
        let code = try run(given)
        XCTAssertEqual(code, 127)
        guard case let .failed(said) = ReviewCommands.answer(given, code: code, lastLine: nil) else {
            return XCTFail("a report")
        }
        XCTAssertEqual(ReviewBook.why(code: code, said: said, timedOut: false), .notInstalled)
    }

    func testAnEmptyAnswerIsNoReport() throws {
        let commit = try repository()
        program("codex", #"while [ "$#" -gt 1 ]; do [ "$1" = -o ] && out=$2; shift; done; printf '  \n' > "$out""#)
        let given = order(.codex, source: .clone(repository: root + "/repo", commit: commit))
        XCTAssertTrue(ReviewCommands.lay(given, request: "r"))
        let code = try run(given)
        XCTAssertEqual(code, 0)
        XCTAssertEqual(ReviewCommands.answer(given, code: code, lastLine: "done"), .failed(said: "done"))
    }

    func testClaudeAnswersInItsJSONAndAnErrorThereIsNoReport() throws {
        let commit = try repository()
        program("claude", #"printf '%s\n' "$@" > "$ARGS"; cat > "$ASKED"; printf '%s' "${CLAUDE_SECURESTORAGE_CONFIG_DIR-unset}" > "$WHERE"; printf '{"type":"result","is_error":false,"result":"Отчёт судьи"}'"#)
        var given = order(.claude, source: .clone(repository: root + "/repo", commit: commit))
        given.login = ClaudeLogin(storage: "/вход")
        XCTAssertTrue(ReviewCommands.lay(given, request: "r"))
        XCTAssertTrue(fm.fileExists(atPath: root + "/run/settings.json"))
        var code = try run(given)
        XCTAssertEqual(code, 0)
        XCTAssertEqual(ReviewCommands.answer(given, code: code, lastLine: nil), .report("Отчёт судьи"))
        XCTAssertEqual(try String(contentsOfFile: root + "/where", encoding: .utf8), "/вход")

        try fm.removeItem(atPath: root + "/run/clone")
        program("claude", #"printf '{"type":"result","is_error":true,"result":"Not logged in · Please run /login"}'; exit 1"#)
        code = try run(given)
        XCTAssertEqual(code, 1)
        let answer = ReviewCommands.answer(given, code: code, lastLine: nil)
        XCTAssertEqual(answer, .failed(said: "Not logged in · Please run /login"))
        guard case let .failed(said) = answer else { return }
        XCTAssertEqual(ReviewBook.why(code: code, said: said, timedOut: false), .login)

        program("claude", "echo boom >&2; exit 2")
        try fm.removeItem(atPath: root + "/run/clone")
        code = try run(given)
        XCTAssertEqual(ReviewCommands.answer(given, code: code, lastLine: "boom"), .failed(said: "boom"))
    }

    func testWithoutGitTheProgramWorksInTheProjectsFolder() throws {
        try fm.createDirectory(atPath: root + "/project", withIntermediateDirectories: true)
        program("codex", #"pwd -P > "$WHERE"; while [ "$#" -gt 1 ]; do [ "$1" = -o ] && out=$2; shift; done; printf 'R' > "$out""#)
        let given = order(.codex, source: .folder(root + "/project"))
        XCTAssertTrue(ReviewCommands.lay(given, request: "r"))
        XCTAssertEqual(try run(given), 0)
        XCTAssertEqual(
            try String(contentsOfFile: root + "/where", encoding: .utf8).trimmingCharacters(in: .newlines),
            real(root + "/project"))
        XCTAssertEqual(ReviewCommands.answer(given, code: 0, lastLine: nil), .report("R"))
    }

    // MARK: Helpers

    private var clone: String { root + "/run/clone" }

    private func q(_ word: String) -> String { ReviewCommands.quoted(word) }

    /// [path] with its links resolved, as `pwd -P` says it.
    private func real(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private func order(
        _ vendor: AgentVendor, model: String? = nil, effort: String? = nil, source: ReviewSource? = nil,
        writes: [String] = [], servers: [String] = []
    ) -> ReviewCommandOrder {
        ReviewCommandOrder(
            agent: ReviewAgent(vendor: vendor, model: model, effort: effort), folder: root + "/run",
            source: source ?? .clone(repository: root + "/repo", commit: "abc"), brief: root + "/brief",
            writes: writes, mcpServers: servers)
    }

    /// A program standing in for [name], a shell script of [body].
    private func program(_ name: String, _ body: String) {
        let path = root + "/bin/" + name
        fm.createFile(atPath: path, contents: Data(("#!/bin/sh\n" + body + "\n").utf8))
        chmod(path, 0o755)
    }

    /// The command of [given] run as its keeper runs it, in the project's
    /// folder: its exit.
    private func run(_ given: ReviewCommandOrder) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", ReviewCommands.command(given)]
        process.currentDirectoryURL = URL(fileURLWithPath: root)
        var environment = ["PATH": root + "/bin:/usr/bin:/bin", "HOME": NSHomeDirectory()]
        environment["ARGS"] = root + "/args"
        environment["ASKED"] = root + "/asked"
        environment["WHERE"] = root + "/where"
        for (name, value) in ReviewCommands.environment(given) { environment[name] = value }
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    /// A repository with one commit: its hash.
    private func repository() throws -> String {
        let repo = root + "/repo"
        try fm.createDirectory(atPath: repo, withIntermediateDirectories: true)
        _ = git(["init", "-q"], in: repo)
        try "код".write(toFile: repo + "/a.txt", atomically: false, encoding: .utf8)
        _ = git(["add", "a.txt"], in: repo)
        _ = git(["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "one"], in: repo)
        return git(["rev-parse", "HEAD"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @discardableResult
    private func git(_ arguments: [String], in folder: String) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", folder] + arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try? process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    // Codex's MCP servers are its config's `[mcp_servers.<name>]` tables,
    // quoted names too; a table under one is not a server of its own.
    func testCodexsServersAreItsConfigsTables() {
        let config = """
            model = "gpt-6.3"
            [mcp_servers.saqlume]
            command = "saqlume"
            [mcp_servers.saqlume.env]
            A = "1"
              [mcp_servers."two words"]
            [mcp_servers.'dots.in.it']
            [[mcp_servers.list]]
            [mcp_servers_other.x]
            [profiles.mcp_servers.y]
            """
        XCTAssertEqual(ReviewCommands.codexMCPServers(config: config), ["saqlume", "two words", "dots.in.it"])
        XCTAssertEqual(ReviewCommands.codexMCPServers(config: ""), [])
    }
}
