import Foundation
import XCTest
@testable import SaqlumeCore

/// `LimitsProbe` over a script in place of `claude` or `codex` (task 385).
final class LimitsProbeTests: XCTestCase {
    private var root: URL!
    private var bin: URL { root.appendingPathComponent("bin") }
    private var polls: URL { root.appendingPathComponent("limit-polls") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("limits-probe-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private static let answered =
        #"{"type":"control_response","response":{"subtype":"success","request_id":"saqlume-limits","response":{"rate_limits_available":true,"rate_limits":{"five_hour":{"utilization":7,"resets_at":null}}}}}"#
    /// The answer of a script, which reads the question first, as the programs
    /// do: one gone before it was asked leaves nobody to write to, and under
    /// load that came first (2026-12-23, task 446).
    private static let answers = "read -r asked; echo '\(answered)'"
    private static let seven = LimitsAnswer.limits(
        LimitsNumbers(windows: [.fiveHour: RateLimitWindow(usedPercentage: 7, resetsAt: nil)]))

    private func script(_ body: String, as name: String = "claude") throws {
        let url = bin.appendingPathComponent(name)
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    /// Every script is new to macOS, which checks it before its first start,
    /// one at a time and over the network: under a full run that took more
    /// than ten seconds (2026-12-23, task 447). No case waits this out.
    private func probe(patience: TimeInterval = 60, environment: [String: String] = [:]) -> LimitsProbe {
        let path = bin.path + ":/usr/bin:/bin"
        return LimitsProbe(
            root: polls, home: root, path: { path }, environment: environment,
            settings: root.appendingPathComponent("settings.json"), patience: patience)
    }

    private func said(_ name: String) -> String {
        ((try? String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The program hears both requests with its input still open, and the
    /// answer's line is found among others.
    func testAnAnswerAmongOtherLines() async throws {
        try script("""
        read first; read second
        printf '%s\\n%s\\n' "$first" "$second" > '\(root.path)/heard'
        echo 'a warning'; echo '{"type":"system"}'
        echo '\(Self.answered)'
        cat > /dev/null
        echo left > '\(root.path)/left'
        """)
        let answer = await probe().ask(.claude(storage: "/x/c2"))
        XCTAssertEqual(answer, Self.seven)
        XCTAssertEqual(said("heard"), ClaudeLimitsQuestion.lines.joined(separator: "\n"))
        XCTAssertEqual(said("left"), "left", "the program ends by itself once its input closes")
    }

    func testCodexIsAskedOfItsAppServer() async throws {
        try script("""
        echo "$@" > '\(root.path)/arguments'
        read a; read b; read c
        echo '{"id":1,"result":{}}'
        echo '{"id":2,"error":{"code":-32600,"message":"no account"}}'
        """, as: "codex")
        let answer = await probe().ask(.codex)
        XCTAssertEqual(answer, LimitsAnswer.none)
        XCTAssertEqual(said("arguments"), "app-server")
    }

    /// No answer in time: the program and its child are both gone.
    func testASilentProgramIsKilledWithWhatItStarted() async throws {
        try script("""
        sleep 60 &
        echo $! > '\(root.path)/child'; echo $$ > '\(root.path)/self'
        wait
        """)
        // Under load the program may not get to its first line in a second:
        // then nothing was started, and it is asked again with more time.
        for patience in [1.0, 5, 20] where said("self").isEmpty {
            let began = Date()
            let answer = await probe(patience: patience).ask(.claude(storage: ""))
            XCTAssertEqual(answer, .failed)
            XCTAssertLessThan(Date().timeIntervalSince(began), patience + 7)
        }
        for name in ["child", "self"] {
            let pid = try XCTUnwrap(pid_t(said(name)))
            var gone = false
            for _ in 0..<100 where !gone {
                gone = kill(pid, 0) == -1
                if !gone { try await Task.sleep(for: .milliseconds(20)) }
            }
            XCTAssertTrue(gone, name)
        }
    }

    func testEndlessOutputAnEarlyEndAndNoProgramAllFail() async throws {
        let missing = await probe().ask(.claude(storage: ""))
        XCTAssertEqual(missing, .failed)
        try script("exit 3")
        let early = await probe().ask(.claude(storage: ""))
        XCTAssertEqual(early, .failed)
        try script("yes 'something else'")
        let began = Date()
        let endless = await probe().ask(.claude(storage: ""))
        XCTAssertEqual(endless, .failed)
        XCTAssertLessThan(Date().timeIntervalSince(began), 30, "stopped by the size, not the time")
    }

    /// Of the owner's variables only the network's are told, and the login
    /// is the one asked for, the shared one by an empty name.
    func testTheEnvironmentNamesTheLoginAndNoKeys() async throws {
        try script("env > '\(root.path)/env'; \(Self.answers)")
        try Data(#"{"env":{"HTTPS_PROXY":"http://proxy:1","ANTHROPIC_API_KEY":"set","OTHER":"x"}}"#.utf8)
            .write(to: root.appendingPathComponent("settings.json"))
        _ = await probe(environment: [
            "HOME": root.path, "CLAUDE_CONFIG_DIR": "/x/c9", "CLAUDECODE": "1", "ANTHROPIC_API_KEY": "key",
        ]).ask(.claude(storage: ""))
        let lines = Set(said("env").split(separator: "\n").map(String.init))
        XCTAssertTrue(lines.contains("CLAUDE_SECURESTORAGE_CONFIG_DIR="))
        XCTAssertTrue(lines.contains("HTTPS_PROXY=http://proxy:1"))
        XCTAssertTrue(lines.contains("HOME=\(root.path)"))
        let folder = try XCTUnwrap(try FileManager.default.contentsOfDirectory(atPath: polls.path).first)
        XCTAssertEqual(
            Set(lines.filter { $0.hasPrefix("CLAUDE") || $0.hasPrefix("ANTHROPIC") || $0.hasPrefix("OTHER") }),
            Set(["CLAUDE_SECURESTORAGE_CONFIG_DIR=", "CLAUDE_CONFIG_DIR=\(polls.path)/\(folder)"]))
    }

    /// Each login's folder is its own, and starts a poll with nothing but
    /// Claude Code's settings without the answer it kept.
    func testTheFolderIsEmptiedAndTheKeptAnswerForgotten() async throws {
        try script("""
        ls -A "$CLAUDE_CONFIG_DIR" > '\(root.path)/files'
        cat "$CLAUDE_CONFIG_DIR/.claude.json" > '\(root.path)/kept' 2>/dev/null
        mkdir -p "$CLAUDE_CONFIG_DIR/projects"
        echo '{"cachedUsageUtilization":{"x":1},"seen":true}' > "$CLAUDE_CONFIG_DIR/.claude.json"
        echo '\(Self.answered)'
        """)
        let probe = probe()
        _ = await probe.ask(.claude(storage: "/x/c2"))
        XCTAssertEqual(said("files"), "")
        _ = await probe.ask(.claude(storage: "/x/c2"))
        XCTAssertEqual(said("files"), ".claude.json")
        XCTAssertEqual(said("kept"), #"{"seen":true}"#)
        _ = await probe.ask(.claude(storage: "/x/c3"))
        XCTAssertEqual(said("files"), "")
        let folders = try FileManager.default.contentsOfDirectory(atPath: polls.path)
        XCTAssertEqual(folders.count, 2)
        for folder in folders {
            let mode = try FileManager.default.attributesOfItem(atPath: polls.path + "/" + folder)[.posixPermissions]
            XCTAssertEqual(mode as? Int, 0o700)
        }
    }

    func testAFolderUnusedForAMonthGoes() async throws {
        try script("\(Self.answers)")
        let probe = probe()
        _ = await probe.ask(.claude(storage: "/x/c2"))
        let old = try XCTUnwrap(try FileManager.default.contentsOfDirectory(atPath: polls.path).first)
        _ = await probe.ask(.claude(storage: "/x/c3"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: polls.path).count, 2)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-LimitsProbe.keptFor - 60)],
            ofItemAtPath: polls.path + "/" + old)
        // No question of a login goes after: with the asking off none does,
        // and codex, which is not there, only tells that the line is through.
        probe.dropUnusedFolders()
        _ = await probe.ask(.codex)
        let left = try FileManager.default.contentsOfDirectory(atPath: polls.path)
        XCTAssertEqual(left.count, 1)
        XCTAssertFalse(left.contains(old))
    }

    /// The window starts the installer's link before anything on the `PATH`,
    /// and with none there at all; so does the poll.
    func testTheInstallersLinkIsFoundBeforeThePath() async throws {
        let local = root.appendingPathComponent(".local/bin")
        try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
        try script("\(Self.answers)")
        try FileManager.default.moveItem(
            at: bin.appendingPathComponent("claude"), to: local.appendingPathComponent("claude"))
        let alone = await probe().ask(.claude(storage: ""))
        XCTAssertEqual(alone, Self.seven)
        try script("exit 3")
        let beforeThePath = await probe().ask(.claude(storage: ""))
        XCTAssertEqual(beforeThePath, Self.seven)
    }

    /// A scan begun during the poll and ended after it still leaves the
    /// program and its child out, and nothing else.
    func testAScanLeavesOutTheProgramAndItsChildren() async throws {
        try script("echo $$ > '\(root.path)/self'; \(Self.answers)")
        let probe = probe()
        func process(_ pid: Int32, parent: Int32) -> ProcessSnapshot {
            ProcessSnapshot(
                identity: ProcessIdentity(pid: pid, startTime: 1, uid: getuid()), parentPID: parent,
                resolvedExecutablePath: "/x/claude", cwd: "/", cpuPercent: MachineCPUShare(percent: 0),
                residentBytes: 1, basename: "claude")
        }
        _ = await probe.ask(.claude(storage: ""))
        let own = try XCTUnwrap(Int32(said("self")))
        let others = [process(900_001, parent: 1), process(900_002, parent: getpid())]
        let scan = [process(900_003, parent: 900_004), process(900_004, parent: own), process(own, parent: getpid())]
        XCTAssertEqual(probe.leavingOwn(others + scan), others)
        XCTAssertEqual(probe.leavingOwn([process(own, parent: 1)]).count, 1, "another's program by now")
    }
}
