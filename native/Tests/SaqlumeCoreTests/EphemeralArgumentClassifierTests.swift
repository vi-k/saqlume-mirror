#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import XCTest

@testable import SaqlumeCore

/// The arguments say what the executable path cannot: whether this run of the
/// agent is a coding session or a service that outlives every session. They are
/// read to answer that question and are never stored.
final class EphemeralArgumentClassifierTests: XCTestCase {
    func testReadsTheFirstArgumentOfARunningProcess() throws {
        let sleeper = try spawnSleeper()
        let identity = try liveIdentity(of: sleeper.processIdentifier)

        let arguments = try DarwinEphemeralArgumentReader().arguments(of: identity)

        XCTAssertEqual(arguments.first, "37")
        XCTAssertEqual(arguments.invocation, "/bin/sleep")
    }

    func testReadsNothingFromAProcessThatIsGone() throws {
        let sleeper = try spawnSleeper()
        let identity = try liveIdentity(of: sleeper.processIdentifier)
        sleeper.terminate()
        sleeper.waitUntilExit()

        XCTAssertNil(try DarwinEphemeralArgumentReader().arguments(of: identity).first)
    }

    /// A PID says nothing on its own: it is reused. The start time read back after
    /// the arguments is what ties them to the process they were read for.
    func testReadsNothingWhenTheIdentityNoLongerMatches() throws {
        let sleeper = try spawnSleeper()
        let live = try liveIdentity(of: sleeper.processIdentifier)
        let impostor = ProcessIdentity(
            pid: live.pid,
            startTime: live.startTime &+ 1,
            uid: live.uid
        )

        XCTAssertNil(try DarwinEphemeralArgumentReader().arguments(of: impostor).first)
    }

    // MARK: - The model a run names

    /// The model is not where a subcommand is: in the observer sessions of a
    /// plugin it is the seventh argument. So it is looked for rather than
    /// indexed, in the three shapes a command line writes it in.
    func testTheModelIsFoundWhereverItStands() {
        let reader = DarwinEphemeralArgumentReader.self
        XCTAssertEqual(
            reader.model(inArguments: [
                "/usr/local/bin/claude", "--output-format", "stream-json", "--verbose",
                "--input-format", "stream-json", "--model", "claude-haiku-4-5-20251001",
            ]),
            "claude-haiku-4-5-20251001"
        )
        XCTAssertEqual(
            reader.model(inArguments: ["codex", "-m", "gpt-5.6-luna"]),
            "gpt-5.6-luna"
        )
        XCTAssertEqual(
            reader.model(inArguments: ["claude", "--model=opus[1m]"]),
            "opus[1m]"
        )
    }

    /// And is absent rather than wrong. A flag with nothing after it, a flag
    /// followed by the next flag, and a value too long or with a space in it are
    /// all the same answer: this run did not name a model.
    func testAModelThatCannotBeReadIsNotGuessedAt() {
        let reader = DarwinEphemeralArgumentReader.self
        XCTAssertNil(reader.model(inArguments: ["claude"]))
        XCTAssertNil(reader.model(inArguments: ["claude", "--model"]))
        XCTAssertNil(reader.model(inArguments: ["claude", "--model", "--verbose"]))
        XCTAssertNil(reader.model(inArguments: ["claude", "--model", ""]))
        XCTAssertNil(reader.model(inArguments: ["claude", "--model", "a b"]))
        XCTAssertNil(
            reader.model(inArguments: ["claude", "--model", String(repeating: "m", count: 65)])
        )
        XCTAssertNil(reader.model(inArguments: ["claude", "--model", "opus\u{7}"]))
    }

    // MARK: - A run started to print one answer

    /// `agy -p` is a run a program starts: it takes one prompt, prints one
    /// answer and has nobody at a terminal to ask. The flag is looked for the way
    /// the model is — kj put it first, a run with a model puts it later — and in
    /// the three spellings `agy --help` gives it.
    func testAPrintFlagIsFoundWhereverItStands() {
        let reader = DarwinEphemeralArgumentReader.self
        XCTAssertTrue(reader.namesPrint(inArguments: ["agy", "-p", "the prompt"]))
        XCTAssertTrue(reader.namesPrint(inArguments: [
            "agy", "--model", "gemini-3.8-flash-high", "--print", "the prompt",
        ]))
        XCTAssertTrue(reader.namesPrint(inArguments: ["agy", "--prompt", "the prompt"]))
    }

    /// And only those words, whole. The interactive prompt is the owner's own
    /// session with its first message typed for him, and a flag that merely
    /// starts like one is another flag.
    func testARunWithoutThePrintFlagIsNotAPrintRun() {
        let reader = DarwinEphemeralArgumentReader.self
        XCTAssertFalse(reader.namesPrint(inArguments: ["agy"]))
        XCTAssertFalse(reader.namesPrint(inArguments: ["agy", "-i", "the prompt"]))
        XCTAssertFalse(reader.namesPrint(inArguments: ["agy", "--prompt-interactive", "x"]))
        XCTAssertFalse(reader.namesPrint(inArguments: ["agy", "--print-timeout", "5s"]))
        XCTAssertFalse(reader.namesPrint(inArguments: ["-p"]), "argv[0] is not a flag")
    }

    /// Off a process that is really running, so the reader that ships is the one
    /// asked, not a function beside it.
    func testThePrintFlagIsReadFromARunningProcess() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        // The shell's own `read` on a pipe nobody writes to keeps the shell
        // itself running: see testTheModelIsReadFromARunningProcess.
        process.arguments = ["-c", "read line", "sh", "-p", "the prompt"]
        process.standardInput = Pipe()
        try process.run()
        addTeardownBlock {
            if process.isRunning {
                process.terminate()
                process.waitUntilExit()
            }
        }
        let identity = try liveIdentity(of: process.processIdentifier)

        let arguments = try DarwinEphemeralArgumentReader().arguments(of: identity)

        XCTAssertTrue(arguments.namesPrint)
    }

    /// `claude -p` writes no session file, so its command line is the only
    /// witness of who started it. Found 2026-12-17: a codex reviewer under
    /// `solo` ran `claude -p --model opus`, and the panel called the owner to
    /// a session in `wt27c` he could not answer. Claude Code spells its one-shot
    /// run `-p` and `--print`; `--prompt` is agy's word and no flag of claude's.
    func testAClaudeRunStartedToPrintIsAProgramsSessionByWhatItWasStartedWith() throws {
        let cases: [([String], AgentSessionOrigin)] = [
            (["-p", "the prompt"], .program),
            (["--model", "opus", "--print", "the prompt"], .program),
            // `claude --help` turns the tools off with an empty value.
            (["--tools", "", "-p", "the prompt"], .program),
            (["--prompt", "the prompt"], .owner),
            (["--prompt-suggestions", "true"], .owner),
            (["the prompt"], .owner),
        ]
        for (flags, expected) in cases {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = ["-c", "read line", "claude"] + flags
            process.standardInput = Pipe()
            try process.run()
            defer {
                process.terminate()
                process.waitUntilExit()
            }
            let identity = try liveIdentity(of: process.processIdentifier)

            let arguments = try DarwinEphemeralArgumentReader().arguments(of: identity)

            XCTAssertEqual(
                AgentSessionOrigin.origin(of: .claude, arguments: arguments),
                expected,
                flags.joined(separator: " ")
            )
        }
    }

    // MARK: - The account a run signs in with

    /// The owner keeps one login per alias: `c1` starts claude with
    /// `CLAUDE_SECURESTORAGE_CONFIG_DIR=~/.claude-auth-1`, and that directory is
    /// all that tells the Keychain entry of one account from another. The row
    /// says the alias, not the directory.
    func testTheAccountIsNamedTheWayTheAliasNamesIt() {
        let reader = DarwinEphemeralArgumentReader.self
        XCTAssertEqual(
            reader.accountSlot(inEnvironment: [
                "HOME=/Users/owner",
                "CLAUDE_SECURESTORAGE_CONFIG_DIR=/Users/owner/.claude-auth-1",
            ]),
            "c1"
        )
        XCTAssertEqual(
            reader.accountSlot(inEnvironment: [
                "CLAUDE_SECURESTORAGE_CONFIG_DIR=/Users/owner/.claude-auth-3/",
            ]),
            "c3"
        )
        // A directory named for what it holds keeps its own word.
        XCTAssertEqual(
            reader.accountSlot(inEnvironment: [
                "CLAUDE_SECURESTORAGE_CONFIG_DIR=/Users/owner/.claude-work",
            ]),
            "work"
        )
        XCTAssertEqual(
            reader.accountSlot(inEnvironment: [
                "CLAUDE_SECURESTORAGE_CONFIG_DIR=/Users/owner/accounts/personal",
            ]),
            "personal"
        )
    }

    /// Claude's own rule for which Keychain entry a run reads: the storage
    /// directory when it is set, the configuration directory when it is not, and
    /// the shared entry when neither is — or when the storage one is set empty,
    /// which pins the shared entry even under a configuration directory.
    func testTheAccountFollowsClaudesOwnRule() {
        let reader = DarwinEphemeralArgumentReader.self
        XCTAssertEqual(
            reader.accountSlot(inEnvironment: [
                "CLAUDE_CONFIG_DIR=/Users/owner/.claude-work",
            ]),
            "work"
        )
        XCTAssertEqual(
            reader.accountSlot(inEnvironment: [
                "CLAUDE_CONFIG_DIR=/Users/owner/.claude-work",
                "CLAUDE_SECURESTORAGE_CONFIG_DIR=/Users/owner/.claude-auth-2",
            ]),
            "c2"
        )
        XCTAssertNil(reader.accountSlot(inEnvironment: [
            "CLAUDE_CONFIG_DIR=/Users/owner/.claude-work",
            "CLAUDE_SECURESTORAGE_CONFIG_DIR=",
        ]))
        XCTAssertNil(reader.accountSlot(inEnvironment: ["HOME=/Users/owner"]))
        XCTAssertNil(reader.accountSlot(inEnvironment: []))
    }

    /// A value that would not read as a word on a row is not shown at all
    /// rather than shown cut or garbled.
    func testAnAccountThatCannotBeReadIsNotGuessedAt() {
        let reader = DarwinEphemeralArgumentReader.self
        XCTAssertNil(reader.accountSlot(inEnvironment: [
            "CLAUDE_SECURESTORAGE_CONFIG_DIR=/",
        ]))
        XCTAssertNil(reader.accountSlot(inEnvironment: [
            "CLAUDE_SECURESTORAGE_CONFIG_DIR=/Users/owner/.claude-auth-\u{7}",
        ]))
        XCTAssertNil(reader.accountSlot(inEnvironment: [
            "CLAUDE_SECURESTORAGE_CONFIG_DIR=/Users/owner/"
                + String(repeating: "a", count: 40),
        ]))
        // A name that merely starts like the variable is another variable.
        XCTAssertNil(reader.accountSlot(inEnvironment: [
            "CLAUDE_SECURESTORAGE_CONFIG_DIR_OLD=/Users/owner/.claude-auth-1",
        ]))
    }

    /// The environment follows the arguments in what the kernel hands back, and
    /// the reader has to walk past every argument to get there — including the
    /// ones it has no use for.
    func testTheAccountIsFoundPastEveryArgument() {
        let buffer = procargs(
            path: "/Users/owner/.local/bin/claude",
            arguments: ["claude", "--model", "claude-haiku-4-5-20251001", "--verbose"],
            environment: [
                "PATH=/usr/bin:/bin",
                "CLAUDE_SECURESTORAGE_CONFIG_DIR=/Users/owner/.claude-auth-2",
            ]
        )

        let arguments = DarwinEphemeralArgumentReader.arguments(in: buffer)

        XCTAssertEqual(arguments.accountSlot, "c2")
        XCTAssertEqual(arguments.model, "claude-haiku-4-5-20251001")
    }

    /// An empty argument is an argument: `claude --tools "" -p` is how its own
    /// help turns the tools off. Read as the end of the list, it hid the flag
    /// after it and the environment after that, and the run called the owner
    /// as his own session (review of task 398, 2026-12-17).
    func testAnEmptyArgumentIsReadPastAndSoIsTheEnvironment() {
        let buffer = procargs(
            path: "/Users/owner/.local/bin/claude",
            arguments: ["claude", "--tools", "", "-p", "--model", "opus", ""],
            environment: ["CLAUDE_SECURESTORAGE_CONFIG_DIR=/Users/owner/.claude-auth-2"]
        )

        let arguments = DarwinEphemeralArgumentReader.arguments(in: buffer)

        XCTAssertTrue(arguments.namesClaudePrint)
        XCTAssertEqual(arguments.model, "opus")
        XCTAssertEqual(arguments.accountSlot, "c2")
        XCTAssertEqual(AgentSessionOrigin.origin(of: .claude, arguments: arguments), .program)
    }

    /// Off a process that is really running, so the reader that ships is the one
    /// asked. Not `/bin/sh`: macOS hands back no environment for a program of its
    /// own, and the kernel said nothing where the variable stood. A program built
    /// here is an ordinary one, the way claude is — measured 2026-09-26, `ps eww`
    /// shows the variable on `claude` and nothing past the arguments on
    /// `/bin/sleep`.
    func testTheAccountIsReadFromARunningProcess() throws {
        let sleeper = try spawnOrdinarySleeper(environment: [
            "PATH": "/usr/bin:/bin",
            "CLAUDE_SECURESTORAGE_CONFIG_DIR": "/Users/owner/.claude-auth-2",
        ])

        let arguments = try argumentsOnceStarted(sleeper)

        XCTAssertEqual(arguments.accountSlot, "c2")
    }

    /// And a run started without one says nothing, rather than taking the
    /// account of the session that started it from somewhere else.
    func testARunWithoutAnAccountOfItsOwnSaysNothing() throws {
        let sleeper = try spawnOrdinarySleeper(environment: ["PATH": "/usr/bin:/bin"])

        XCTAssertNil(try argumentsOnceStarted(sleeper).accountSlot)
    }

    /// End to end, off a process that is really running: the reader walks every
    /// argument the kernel holds, not the two it stops at for the vendor.
    func testTheModelIsReadFromARunningProcess() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        // Everything after the command becomes `$0` onward, so the shell
        // carries arguments of our choosing. The command is the shell's own
        // `read`, waiting on a pipe nobody writes to: with `sleep` the shell
        // became `sleep` by exec, and under load it did so before the case
        // read it. And bash by its name: on macOS `/bin/sh` becomes it by exec
        // a moment after the start, and until then the kernel refuses the
        // arguments (EIO), which reads as a run that named none.
        process.arguments = ["-c", "read line", "sh", "--model", "claude-haiku-4-5-20251001"]
        process.standardInput = Pipe()
        try process.run()
        addTeardownBlock {
            if process.isRunning {
                process.terminate()
                process.waitUntilExit()
            }
        }
        let identity = try liveIdentity(of: process.processIdentifier)

        let arguments = try DarwinEphemeralArgumentReader().arguments(of: identity)

        XCTAssertEqual(arguments.model, "claude-haiku-4-5-20251001")
        XCTAssertEqual(arguments.invocation, "/bin/bash")
        XCTAssertEqual(arguments.first, "-c")
        XCTAssertFalse(arguments.namesPrint)
    }

    func testCodexServiceSubcommandsAreNotSessions() throws {
        for subcommand in ["app-server", "exec-server", "mcp-server", "remote-control"] {
            let verdict = try classify(codexPath, firstArgument: subcommand)
            XCTAssertEqual(verdict?.invocation, .service, subcommand)
        }
    }

    /// Codex runs `app-server` two ways. Its shared server listens on a socket
    /// for every window — `app-server --listen unix:// --managed-daemon`, with
    /// `app-server daemon pid-update-loop` beside it — and what it starts is
    /// the windows' work. A program that wants codex to itself runs `app-server`
    /// on its own pipes: the codex plugin for Claude Code does, under a claude
    /// session, and that server's work is the session's.
    func testTheSharedServerOfCodexIsToldFromOnePrivateToAProgram() throws {
        XCTAssertEqual(
            try classify(codexPath, firstArgument: "app-server", secondArgument: "--listen", namesListen: true)?
                .invocation,
            .sharedServer
        )
        XCTAssertEqual(
            try classify(codexPath, firstArgument: "app-server", secondArgument: "daemon")?.invocation,
            .sharedServer
        )
        XCTAssertEqual(
            try classify(codexPath, firstArgument: "app-server")?.invocation, .service,
            "on its own pipes it serves the program that started it"
        )
        XCTAssertEqual(
            try classify(codexPath, firstArgument: "mcp-server", namesListen: true)?.invocation, .service,
            "only the app server serves windows"
        )
        XCTAssertEqual(
            try classify(claudePath, firstArgument: "mcp", secondArgument: "daemon", namesListen: true)?
                .invocation,
            .service,
            "only codex has one"
        )
    }

    /// What that rule reads, off the bytes the kernel hands back: the second
    /// argument, and whether `--listen` stands anywhere, in either spelling.
    func testTheSecondArgumentAndAListeningFlagAreRead() {
        func read(_ arguments: [String]) -> EphemeralArguments {
            DarwinEphemeralArgumentReader.arguments(in: procargs(
                path: codexPath, arguments: arguments, environment: ["PATH=/usr/bin"]
            ))
        }

        let managed = read(["codex", "app-server", "--listen", "unix://", "--managed-daemon"])
        XCTAssertEqual(managed.first, "app-server")
        XCTAssertEqual(managed.second, "--listen")
        XCTAssertTrue(managed.namesListen)
        XCTAssertTrue(read(["codex", "app-server", "--remote-control", "--listen=unix://"]).namesListen)
        let updater = read(["codex", "app-server", "daemon", "pid-update-loop"])
        XCTAssertEqual(updater.second, "daemon")
        XCTAssertFalse(updater.namesListen)
        let plugin = read(["codex", "app-server"])
        XCTAssertNil(plugin.second)
        XCTAssertFalse(plugin.namesListen)
        XCTAssertFalse(read(["codex", "--listener"]).namesListen, "compared whole")
    }

    /// A codex run of one turn is read past the options before its
    /// subcommand, off the bytes the kernel hands back, and the session it
    /// makes is a program's: `codex -m <model> exec` called the owner as his
    /// own (task 417). A line that cannot be read for sure stays his.
    func testACodexRunOfOneTurnIsReadPastItsOptions() {
        func origin(_ arguments: [String]) -> AgentSessionOrigin {
            AgentSessionOrigin.origin(of: .codex, arguments: DarwinEphemeralArgumentReader.arguments(in: procargs(
                path: codexPath, arguments: ["codex"] + arguments, environment: ["PATH=/usr/bin"]
            )))
        }

        for line in [
            ["exec", "x"], ["e", "x"], ["review"], ["-m", "gpt-5.6-luna", "exec", "x"],
            ["-m", "gpt-5.6-luna", "e", "x"], ["--model=gpt-5.6-luna", "exec"], ["-mgpt-5.6-luna", "exec"],
            ["-c", "model_reasoning_effort=high", "-s", "read-only", "--no-daemon", "exec", "x"],
            ["--config=a=b", "-C", "/tmp", "--add-dir", "/tmp", "review"],
            ["-p", "work", "--dangerously-bypass-approvals-and-sandbox", "-a", "never", "exec", "-"],
            // As codex 0.179.0 reads them (review of task 417).
            ["--yolo", "exec", "x"], ["--image=a.png", "exec"], ["--image=a.png,b.png", "exec"],
            ["-ia.png", "exec"], ["-i", "a.png", "-m", "gpt-5", "exec"],
            ["--image", "a.png", "b.png", "--no-daemon", "exec"],
        ] {
            XCTAssertEqual(origin(line), .program, "\(line)")
        }
        for line in [
            [], ["resume"], ["-m", "gpt-5.6-luna"], ["-m", "gpt-5.6-luna", "resume", "--last"],
            ["the prompt"], ["-m", "exec"], ["--unknown-flag", "exec"], ["-i", "a.png", "exec"],
            ["--", "exec"], ["-m"],
            // The words after `-i` are its pictures, `exec` too.
            ["--image", "a.png", "exec"], ["-i", "a.png", "b.png", "exec"], ["-i"],
        ] {
            XCTAssertEqual(origin(line), .owner, "\(line)")
        }
    }

    /// `--bg` and `--background` are read wherever they stand: the window's
    /// launch puts `--name` after `--bg`, and the owner may type it first.
    func testABackgroundFlagIsReadWhereverItStands() {
        func read(_ arguments: [String]) -> EphemeralArguments {
            DarwinEphemeralArgumentReader.arguments(in: procargs(
                path: claudePath, arguments: arguments, environment: ["PATH=/usr/bin"]
            ))
        }

        XCTAssertTrue(read(["claude", "--bg"]).namesBackground)
        XCTAssertTrue(read(["claude", "--bg", "--name", "Desktop"]).namesBackground)
        XCTAssertTrue(read(["claude", "-n", "Desktop", "--background"]).namesBackground)
        XCTAssertFalse(read(["claude"]).namesBackground)
        XCTAssertFalse(read(["claude bg-spare", "--bg-spare"]).namesBackground, "compared whole")
        XCTAssertFalse(read(["--bg"]).namesBackground, "argv[0] is not a flag")
    }

    /// The thread a command of codex works for, from the one variable codex
    /// sets on every command it runs — measured in its source, tag
    /// `rust-v0.157.1`: `CODEX_THREAD_ID`. Nothing else of the environment goes
    /// further than the read, and a value that cannot be an identifier is none.
    func testTheThreadACommandWorksForIsReadFromItsEnvironment() {
        func thread(_ environment: [String]) -> String? {
            DarwinEphemeralArgumentReader.arguments(in: procargs(
                path: "/opt/homebrew/bin/python3",
                arguments: ["python3", "-c", "pass"],
                environment: environment
            )).codexThreadID
        }
        let identifier = "019e89a5-27ab-7c93-8e1d-2c0f3b1a9d10"

        XCTAssertEqual(thread(["PATH=/usr/bin", "CODEX_THREAD_ID=\(identifier)"]), identifier)
        XCTAssertNil(thread(["PATH=/usr/bin"]))
        XCTAssertNil(thread(["XCODEX_THREAD_ID=\(identifier)"]))
        XCTAssertNil(thread(["CODEX_THREAD_ID="]))
        XCTAssertNil(thread(["CODEX_THREAD_ID=" + String(repeating: "a", count: 65)]))
        XCTAssertNil(thread(["CODEX_THREAD_ID=a\u{1}b"]))
        XCTAssertNil(thread(["CODEX_THREAD_ID=a b"]))
        XCTAssertEqual(thread(["CODEX_THREAD_ID=first", "CODEX_THREAD_ID=second"]), "first")
    }

    /// Whether the kernel handed over any environment at all, and what the
    /// wrapper told a command that went at once (task 150): a program of
    /// macOS's own hands none, and that is no service, only a process the
    /// watch of runs reads past.
    func testWhetherAnEnvironmentWasReadAndWhyTheWrapperWentAtOnce() {
        func read(_ environment: [String]) -> EphemeralArguments {
            DarwinEphemeralArgumentReader.arguments(in: procargs(
                path: "/bin/zsh", arguments: ["zsh", "-lc", "swift test"], environment: environment))
        }

        XCTAssertFalse(read([]).carriesEnvironment)
        XCTAssertNil(read([]).runWhy)
        XCTAssertTrue(read(["PATH=/usr/bin"]).carriesEnvironment)
        XCTAssertNil(read(["PATH=/usr/bin"]).runWhy)
        XCTAssertEqual(read(["SAQLUME_RUN_WHY=sandbox", "SAQLUME_RUN_WHY=no_answer"]).runWhy, "sandbox")
        XCTAssertEqual(read(["SAQLUME_RUN_WHY=no_answer"]).runWhy, "no_answer")
        XCTAssertNil(read(["SAQLUME_RUN_WHY="]).runWhy)
        XCTAssertNil(read(["SAQLUME_RUN_WHY=" + String(repeating: "a", count: 33)]).runWhy)
        XCTAssertTrue(read(["CODEX_SANDBOX=seatbelt"]).codexSandbox)
        XCTAssertFalse(read(["CODEX_SANDBOX="]).codexSandbox)
        XCTAssertFalse(read(["PATH=/usr/bin"]).codexSandbox)
    }

    /// The watch of runs reads a process once for as long as it runs the
    /// same program, and again when it becomes another: between `fork` and
    /// `exec` the read finds its parent's environment. What was not read in
    /// a cycle is forgotten.
    func testAnEnvironmentIsReadOncePerProgramOfAProcess() {
        let reader = CountingEnvironmentReader()
        let identity = ProcessIdentity(pid: 77, startTime: 1, uid: 501)
        func process(_ path: String) -> ProcessSnapshot {
            ProcessSnapshot(
                identity: identity, parentPID: 1, resolvedExecutablePath: path, cwd: nil,
                cpuPercent: MachineCPUShare(percent: 0), residentBytes: 0,
                basename: URL(fileURLWithPath: path).lastPathComponent)
        }
        var readings = RunEnvironmentReadings()

        reader.thread = nil
        XCTAssertNil(readings.environment(of: process("/opt/homebrew/bin/codex"), reader: reader).thread)
        reader.thread = "thread-a"
        XCTAssertNil(readings.environment(of: process("/opt/homebrew/bin/codex"), reader: reader).thread)
        XCTAssertEqual(reader.reads, 1)
        XCTAssertEqual(
            readings.environment(of: process("/usr/bin/java"), reader: reader).thread, "thread-a",
            "read again for the program it became")
        XCTAssertEqual(reader.reads, 2)

        readings.forgetUnread()
        readings.forgetUnread()
        _ = readings.environment(of: process("/usr/bin/java"), reader: reader)
        XCTAssertEqual(reader.reads, 3, "a cycle that did not read it forgot it")
    }

    /// And off a process that is really running, the way the account is.
    func testTheThreadIsReadFromARunningProcess() throws {
        let sleeper = try spawnOrdinarySleeper(environment: [
            "PATH": "/usr/bin:/bin",
            "CODEX_THREAD_ID": "019e89a5-27ab-7c93-8e1d-2c0f3b1a9d10",
        ])

        XCTAssertEqual(
            try argumentsOnceStarted(sleeper).codexThreadID,
            "019e89a5-27ab-7c93-8e1d-2c0f3b1a9d10"
        )
    }

    func testCodexRunsThatDoWorkStaySessions() throws {
        for subcommand in ["exec", "e", "review", "resume", "fork", "--help-me-code"] {
            let verdict = try classify(codexPath, firstArgument: subcommand)
            XCTAssertEqual(verdict?.invocation, .session, subcommand)
        }
    }

    func testClaudeServiceSubcommandsAreNotSessions() throws {
        for subcommand in ["rc", "remote-control", "gateway", "mcp"] {
            let verdict = try classify(claudePath, firstArgument: subcommand)
            XCTAssertEqual(verdict?.invocation, .service, subcommand)
        }
    }

    func testClaudeRunsThatDoWorkStaySessions() throws {
        for subcommand in ["--session-id", "--output-format", "ultrareview"] {
            let verdict = try classify(claudePath, firstArgument: subcommand)
            XCTAssertEqual(verdict?.invocation, .session, subcommand)
        }
    }

    /// Claude Code keeps background sessions under a supervisor of its own:
    /// `claude daemon run`, one for the whole configuration directory, started
    /// by whichever session first needed it and serving every session after.
    /// Measured 2026-10-11 on 2.1.296, where the owner's `enarche` had been
    /// sent to the background: the supervisor stood in the panel as a session
    /// named after his home directory, the child of `enarche`.
    ///
    /// The supervisor is `daemon` followed by `run`, by an option or by
    /// nothing; the other words under `daemon` ask it something and leave.
    func testTheSupervisorOfClaudesBackgroundSessionsIsASharedServer() throws {
        XCTAssertEqual(
            try classify(claudePath, startedAs: "/Users/example/.local/bin/claude",
                         firstArgument: "daemon", secondArgument: "run")?.invocation,
            .sharedServer
        )
        XCTAssertEqual(
            try classify(claudePath, firstArgument: "daemon")?.invocation, .sharedServer,
            "run is what it does when it is told nothing"
        )
        XCTAssertEqual(
            try classify(claudePath, firstArgument: "daemon", secondArgument: "--json-path")?.invocation,
            .sharedServer
        )
        for question in ["status", "logs", "stop", "uninstall"] {
            XCTAssertEqual(
                try classify(claudePath, firstArgument: "daemon", secondArgument: question)?.invocation,
                .service, question
            )
        }
        XCTAssertEqual(
            try classify(codexPath, firstArgument: "daemon", secondArgument: "run")?.invocation, .session,
            "the word is claude's"
        )
    }

    /// The terminal a background session runs in is a process of the same
    /// file, started with a flag where a subcommand would be:
    /// `…/ClaudeCode.app/Contents/MacOS/claude --bg-pty-host <socket> 118 53 --
    /// <the session's own command line>`. Read as a session it was the second
    /// row the owner saw under `enarche`, in `enarche`'s directory.
    func testTheTerminalOfABackgroundSessionIsNotASession() throws {
        let verdict = try classify(
            claudePath,
            startedAs: "/Users/example/.local/share/claude/ClaudeCode.app/Contents/MacOS/claude",
            firstArgument: "--bg-pty-host"
        )

        XCTAssertEqual(verdict?.invocation, .service)
    }

    /// `claude agents` is the view the owner manages background sessions from:
    /// it lists them, starts new ones and opens them, and holds no conversation
    /// of its own. Measured 2026-10-14 on 2.1.299: run over SSH from the owner's
    /// phone, it was a session row named after the directory it was started in,
    /// with no name, no session file and no processes under it, while every
    /// conversation it showed already had a row.
    ///
    /// Still a tab the owner works in, so it is a viewer and not a service:
    /// the tracker is told of it, by the name it was started as.
    func testTheViewOfBackgroundSessionsIsAViewer() throws {
        let verdict = try classify(
            claudePath, startedAs: "/Users/example/.local/bin/claude", firstArgument: "agents"
        )

        XCTAssertEqual(verdict?.invocation, .viewer("agents"))
    }

    /// `claude attach <name>` opens one background session in the terminal it
    /// is run from, and the conversation goes on in the supervisor's process.
    /// Measured 2026-10-14 on 2.1.300 with `claude attach enarche` run in
    /// `/tmp`: no session file, nothing under it, a socket to the supervisor —
    /// and a session row called `tmp` beside the `enarche` row it showed.
    func testOpeningABackgroundSessionInATerminalIsAViewer() throws {
        let verdict = try classify(
            claudePath, startedAs: "/Users/example/.local/bin/claude",
            firstArgument: "attach", secondArgument: "enarche"
        )

        XCTAssertEqual(verdict?.invocation, .viewer("attach"))
    }

    /// `codex agents` lists the shared server's conversations and holds none
    /// of its own; codex has no `attach`. Measured 2026-10-22 on 0.163: the
    /// window was a row without a name, `idleInferred`, beside the row of the
    /// conversation it had sent to the background.
    func testCodexAgentsIsAViewer() throws {
        XCTAssertEqual(try classify(codexPath, firstArgument: "agents")?.invocation, .viewer("agents"))
        XCTAssertNotEqual(try classify(codexPath, firstArgument: "attach")?.invocation, .viewer("attach"))
    }

    /// `claude --bg` hands its session to the supervisor and exits; until then
    /// it asks about trusting the folder in the terminal it was started in.
    /// Measured 2026-10-17 on 2.1.302, started from Saqlume's own console in
    /// `~/Desktop`: for the 13 seconds of the question it was a session row
    /// of its own, lit as the terminal the owner sits in, beside the row of
    /// the job it was making. It holds no conversation, so it is a service.
    func testStartingASessionInTheBackgroundIsAService() throws {
        XCTAssertEqual(
            try classify(claudePath, startedAs: "claude", firstArgument: "--bg", namesBackground: true)?
                .invocation,
            .service
        )
        XCTAssertEqual(
            try classify(
                claudePath, startedAs: "claude", firstArgument: "-n", secondArgument: "Desktop",
                namesBackground: true
            )?.invocation,
            .service
        )
    }

    /// Only Claude Code's `--bg` sends a session away: to codex the word is
    /// nothing of the kind.
    func testOnlyClaudeStartsSessionsInTheBackground() throws {
        XCTAssertEqual(
            try classify(codexPath, startedAs: "codex", namesBackground: true)?.invocation,
            .session
        )
    }

    /// What the supervisor starts carries no name of the agent in front. The
    /// terminal of its spare and the spare itself rename themselves — one
    /// string with a space in it — and the background session is started as
    /// the path of the version file. None of them is the agent started as
    /// itself, and which of them is a session after all is not for the
    /// arguments to say: the session keeps a file, and the tracker asks it.
    func testWhatTheSupervisorStartsIsNotStartedAsTheAgent() throws {
        for (invocation, first) in [
            ("claude bg-pty-host", "--bg-pty-host"),
            ("claude bg-spare", "--bg-spare"),
            ("/Users/example/.local/share/claude/versions/2.1.237", "--session-id"),
        ] {
            let verdict = try classify(claudePath, startedAs: invocation, firstArgument: first)
            XCTAssertEqual(verdict?.invocation, .tool, invocation)
        }
    }

    /// agy serves two things that outlive a session — the remote control daemon
    /// and this machine's microphone — and manages its MCP servers with a third.
    func testAgyServiceSubcommandsAreNotSessions() throws {
        for subcommand in ["remote-control", "mic-serve", "mcp"] {
            let verdict = try classify(agyPath, firstArgument: subcommand)
            XCTAssertEqual(verdict?.invocation, .service, subcommand)
        }
    }

    func testAgyRunsThatDoWorkStaySessions() throws {
        for subcommand in ["-p", "--continue", "--mode", "--dangerously-skip-permissions"] {
            let verdict = try classify(agyPath, firstArgument: subcommand)
            XCTAssertEqual(verdict?.invocation, .session, subcommand)
        }
    }

    /// The failure direction is chosen: a subcommand this build has never heard
    /// of holds sleep for nothing, rather than letting the Mac sleep on an agent
    /// that is working.
    func testAnUnknownSubcommandIsTreatedAsASession() throws {
        XCTAssertEqual(
            try classify(codexPath, firstArgument: "quantum-refactor")?.invocation,
            .session
        )
    }

    func testAnInvocationWithNoArgumentsIsASession() throws {
        XCTAssertEqual(try classify(codexPath, firstArgument: nil)?.invocation, .session)
    }

    private let codexPath =
        "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex"
    private let claudePath = "/Users/example/.local/share/claude/versions/2.1.237"
    private let agyPath = "/Users/example/.local/bin/agy"

    /// The agent runs its own bundled tools out of its own file — its search, for
    /// one — so everything the recognizer looks at says «agent» about them: the
    /// path is the agent's, the signature is the vendor's, and the name the
    /// kernel keeps is the agent's too, because that name comes from the file.
    /// Measured on the owner's machine: a `ugrep` the agent started reported
    /// `proc_pidpath` and `p_comm` identical to a real session's, and differed
    /// only in what it was started as.
    func testAToolTheAgentRunsOutOfItsOwnBinaryIsNotASession() throws {
        let verdict = try classify(claudePath, startedAs: "ugrep", firstArgument: "-G")

        XCTAssertEqual(verdict?.invocation, .tool)
    }

    /// codex keeps no session under another name, and on Linux it starts every
    /// command through its own file as `codex-linux-sandbox`, which holds open
    /// files and no thread. Read as a tool, its reader of open files made it a
    /// session «kept elsewhere», a row for each command, and the command's
    /// `saqlume-run` came out `not_own` (live check of task 109, 2026-12-17).
    func testCodexUnderAnotherNameIsNeverASession() throws {
        for invocation in [
            "/home/example/.codex/tmp/arg0-linux/codex-arg0GlhgiC/codex-linux-sandbox",
            "codex-linux-sandbox",
            "apply_patch",
        ] {
            let verdict = try classify(codexPath, startedAs: invocation, firstArgument: "--sandbox-policy-cwd")
            XCTAssertEqual(verdict?.invocation, .service, invocation)
        }
        XCTAssertEqual(try classify(codexPath, startedAs: "codex")?.invocation, .session)
    }

    func testTheAgentStartedAsItselfIsStillASession() throws {
        for invocation in [
            "/Users/example/.local/bin/claude",
            "claude",
            "claude-code",
        ] {
            let verdict = try classify(claudePath, startedAs: invocation)
            XCTAssertEqual(verdict?.invocation, .session, invocation)
        }
    }

    /// Arguments that cannot be read say nothing, and nothing is not «a tool».
    /// A process on its way out reads as unreadable, and refusing every one of
    /// those would lose real sessions to a race the owner would see as sessions
    /// flickering out of his panel.
    func testAnUnreadableInvocationIsNotHeldAgainstTheProcess() throws {
        let verdict = try classify(claudePath)

        XCTAssertEqual(verdict?.invocation, .session)
    }

    private func classify(
        _ path: String,
        startedAs invocation: String? = nil,
        firstArgument: String? = nil,
        secondArgument: String? = nil,
        namesListen: Bool = false,
        namesBackground: Bool = false
    ) throws -> EphemeralArgumentVerdict? {
        try SubcommandArgumentClassifier(
            reader: StubArgumentReader(
                invocation: invocation,
                first: firstArgument,
                second: secondArgument,
                namesListen: namesListen,
                namesBackground: namesBackground
            )
        )
            .classify(
                identity: ProcessIdentity(pid: 42, startTime: 1, uid: 501),
                resolvedExecutablePath: path
            )
    }

    private func spawnSleeper() throws -> Process {
        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["37"]
        try sleeper.run()
        addTeardownBlock {
            if sleeper.isRunning {
                sleeper.terminate()
                sleeper.waitUntilExit()
            }
        }
        return sleeper
    }

    /// What `KERN_PROCARGS2` hands back: `argc`, the executable path, the zeros
    /// that pad it, the arguments, the environment, and a zero after it.
    private func procargs(
        path: String,
        arguments: [String],
        environment: [String]
    ) -> [UInt8] {
        var buffer = withUnsafeBytes(of: Int32(arguments.count).littleEndian) { Array($0) }
        buffer += Array(path.utf8) + [0, 0, 0, 0]
        for string in arguments + environment {
            buffer += Array(string.utf8) + [0]
        }
        return buffer + [0]
    }

    /// A sleeper that is not one of macOS's own programs, built once for the run.
    private func spawnOrdinarySleeper(environment: [String: String]) throws -> Process {
        let executable = try Self.ordinarySleeper()
        let sleeper = Process()
        sleeper.executableURL = executable
        sleeper.environment = environment
        try sleeper.run()
        addTeardownBlock {
            if sleeper.isRunning {
                sleeper.terminate()
                sleeper.waitUntilExit()
            }
        }
        return sleeper
    }

    /// Read once the sleeper is itself: the first start of a program just built
    /// waits on its signature, and until then there is nothing of it to read.
    private func argumentsOnceStarted(_ sleeper: Process) throws -> EphemeralArguments {
        let identity = try liveIdentity(of: sleeper.processIdentifier)
        let deadline = Date().addingTimeInterval(10)
        while true {
            let arguments = try DarwinEphemeralArgumentReader().arguments(of: identity)
            if arguments.invocation?.hasSuffix("ordinary-sleeper") == true || Date() > deadline {
                return arguments
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
    }

    /// Where the sleeper is built, once per run and gone with it: a directory
    /// left behind by every run piles up in the temporary folder.
    private static let sleeperDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("saqlume-ordinary-sleeper-\(UUID().uuidString)")

    override class func tearDown() {
        try? FileManager.default.removeItem(at: sleeperDirectory)
        super.tearDown()
    }

    private static let sleeperBuild = Result<URL, any Error> {
        let directory = sleeperDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = directory.appendingPathComponent("sleeper.c")
        let executable = directory.appendingPathComponent("ordinary-sleeper")
        try "#include <unistd.h>\nint main(void) { sleep(37); return 0; }\n"
            .write(to: source, atomically: true, encoding: .utf8)
        let compiler = Process()
        compiler.executableURL = URL(fileURLWithPath: "/usr/bin/cc")
        compiler.arguments = ["-o", executable.path, source.path]
        try compiler.run()
        compiler.waitUntilExit()
        guard compiler.terminationStatus == 0 else {
            throw XCTSkip("cc could not build the sleeper (\(compiler.terminationStatus))")
        }
        return executable
    }

    private static func ordinarySleeper() throws -> URL {
        try sleeperBuild.get()
    }

    private func liveIdentity(of pid: Int32) throws -> ProcessIdentity {
        let metadata = try XCTUnwrap(try SystemServices.libprocSystem().processMetadata(pid: pid))
        return metadata.identity
    }
}

private struct StubArgumentReader: EphemeralArgumentReading {
    let invocation: String?
    let first: String?
    var second: String? = nil
    var namesListen = false
    var namesBackground = false

    func arguments(of identity: ProcessIdentity) throws -> EphemeralArguments {
        EphemeralArguments(
            invocation: invocation, first: first, second: second, namesListen: namesListen,
            namesBackground: namesBackground
        )
    }
}

/// A reader that counts its reads and says the thread a case sets.
private final class CountingEnvironmentReader: EphemeralArgumentReading, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var said: String?

    var thread: String? {
        get { lock.withLock { said } }
        set { lock.withLock { said = newValue } }
    }

    var reads: Int { lock.withLock { count } }

    func arguments(of identity: ProcessIdentity) throws -> EphemeralArguments {
        lock.withLock {
            count += 1
            return EphemeralArguments(codexThreadID: said, carriesEnvironment: true)
        }
    }
}
