import Foundation
import XCTest

@testable import SaqlumeCore

/// A git repository with `main` in its main copy and the branches a case makes
/// in copies of their own (task 545).
final class LandingStand {
    let root: URL
    let main: URL
    private(set) var said: [String] = []

    /// `at` puts it where another stand has its project.
    init(at project: URL? = nil) throws {
        root = project?.deletingLastPathComponent()
            ?? URL(fileURLWithPath: "/tmp/ls-\(UUID().uuidString.prefix(8))", isDirectory: true)
        main = project ?? root.appendingPathComponent("repo", isDirectory: true)
        owns = project == nil
        try? FileManager.default.removeItem(at: main.appendingPathComponent(".git"))
        try FileManager.default.createDirectory(at: main, withIntermediateDirectories: true)
        git("init", "-q", "-b", "main")
        for (key, value) in [("user.name", "Case"), ("user.email", "case@example.com"), ("commit.gpgsign", "false")] {
            git("config", key, value)
        }
        // As the helper leaves it out.
        _ = try? ProjectExclude.ensure(main.path)
        commit(["a.txt": "one\ntwo\nthree\n", "AGENTS.md": "rules\n"], "start")
    }

    private let owns: Bool
    deinit { if owns { try? FileManager.default.removeItem(at: root) } }

    static var environment: [String: String] {
        var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") && !$0.key.hasPrefix("SAQLUME_") }
        environment["GIT_CONFIG_GLOBAL"] = "/dev/null"
        environment["GIT_CONFIG_NOSYSTEM"] = "1"
        return environment
    }

    @discardableResult
    func git(_ arguments: String..., in folder: URL? = nil, fails: Bool = false, line: UInt = #line) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["git"] + arguments
        process.currentDirectoryURL = folder ?? main
        process.environment = Self.environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        do { try process.run() } catch {
            XCTFail("\(error)", line: line)
            return ""
        }
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        if !fails { XCTAssertEqual(process.terminationStatus, 0, "git \(arguments): \(text)", line: line) }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func copy(_ branch: String) -> URL { root.appendingPathComponent("copy-\(branch.replacingOccurrences(of: "/", with: "-"))") }

    /// A branch from `from` in a copy of its own.
    @discardableResult
    func branch(_ name: String, from: String = "main") -> URL {
        git("worktree", "add", "-q", "-b", name, copy(name).path, from)
        return copy(name)
    }

    func write(_ files: [String: String], in folder: URL? = nil) {
        for (path, text) in files {
            let file = (folder ?? main).appendingPathComponent(path)
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            XCTAssertNoThrow(try text.write(to: file, atomically: true, encoding: .utf8))
        }
    }

    @discardableResult
    func commit(_ files: [String: String], _ message: String, in folder: URL? = nil) -> String {
        write(files, in: folder)
        for path in files.keys { git("add", "-f", "--", path, in: folder) }
        git("commit", "-q", "-m", message, in: folder)
        return git("rev-parse", "HEAD", in: folder)
    }

    func text(_ path: String, in folder: URL? = nil) -> String? {
        try? String(contentsOf: (folder ?? main).appendingPathComponent(path), encoding: .utf8)
    }

    func tip(_ branch: String) -> String { git("rev-parse", "refs/heads/\(branch)") }

    func rule(into: String = "main", by: LandingRule.Way = .rebase, check: String? = nil) throws -> LandingRule {
        try XCTUnwrap(LandingRule(
            project: QueueProject.root(of: main.path), into: into, by: by, check: check,
            allowed: .init(words: "yes", at: Date(timeIntervalSince1970: 1_798_000_000), session: nil)))
    }

    /// Lands `branch` in this process, with no queue around; its code.
    func land(
        _ branch: String, into: String = "main", by: LandingRule.Way = .rebase, check: String? = nil,
        defaultBranch: String = "main", from folder: URL? = nil
    ) throws -> Int32 {
        said = []
        return LandingWork(
            order: LandingOrder(branch: branch, into: into, by: by),
            rule: try rule(into: defaultBranch, by: by, check: check), folder: (folder ?? main).path,
            shell: LandingShell(environment: Self.environment), say: { self.said.append($0) }
        ).run()
    }

    var words: String { said.joined(separator: "\n") }
}
