import Foundation
import XCTest

@testable import SaqlumeCore

/// A repository in a temporary folder with a store of changes beside it
/// (task 452), driven by the git the helper uses.
final class ChangeRepo {
    let folder: String
    let project: String
    let store: String

    /// Seconds since the epoch the next commit is made at: every commit a
    /// minute after the one before, so that the times of a case do not
    /// depend on how fast it runs.
    var now = 1_790_000_000

    init() throws {
        let made = "\(testTemporaryRoot)/sl-changes-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: made, withIntermediateDirectories: true)
        folder = realpath(made, nil).map { pointer in
            defer { free(pointer) }
            return String(cString: pointer)
        } ?? made
        project = folder + "/project"
        store = folder + "/store"
        for path in [project, store + "/objects", store + "/scratch"] {
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        }
        git(["init", "-q", "-b", "main"])
        git(["config", "user.name", "Test"])
        git(["config", "user.email", "test@localhost"])
    }

    func remove() { try? FileManager.default.removeItem(atPath: folder) }

    @discardableResult
    func git(_ arguments: [String], in path: String? = nil, author: String? = nil, fails: Bool = false) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: TrackerHistory.git()!)
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: path ?? project)
        var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        environment["GIT_CONFIG_GLOBAL"] = "/dev/null"
        environment["GIT_EDITOR"] = "true"
        environment["GIT_AUTHOR_DATE"] = nil
        environment["GIT_COMMITTER_DATE"] = "\(now) +0000"
        if arguments.first == "commit", !arguments.contains("--amend") {
            environment["GIT_AUTHOR_DATE"] = "\(now) +0000"
        }
        if let author {
            environment["GIT_AUTHOR_NAME"] = author
            environment["GIT_AUTHOR_EMAIL"] = "\(author)@localhost"
        }
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try? process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        if !fails { XCTAssertEqual(process.terminationStatus, 0, "git \(arguments.joined(separator: " "))") }
        now += 60
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func write(_ text: String, _ name: String, in path: String? = nil) {
        let file = "\(path ?? project)/\(name)"
        try? FileManager.default.createDirectory(
            atPath: URL(fileURLWithPath: file).deletingLastPathComponent().path, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: file, contents: Data(text.utf8))
    }

    func delete(_ name: String, in path: String? = nil) {
        try? FileManager.default.removeItem(atPath: "\(path ?? project)/\(name)")
    }

    /// Commits everything in the copy and gives the commit.
    @discardableResult
    func commit(_ message: String, in path: String? = nil, author: String? = nil) -> String {
        git(["add", "-A"], in: path)
        git(["commit", "-q", "--allow-empty", "-m", message], in: path, author: author)
        return head(in: path)
    }

    func head(in path: String? = nil) -> String { git(["rev-parse", "HEAD"], in: path) }

    /// A working copy of its own on a new branch from [from].
    func worktree(_ name: String, from: String = "main") -> String {
        let path = "\(folder)/\(name)"
        git(["worktree", "add", "-q", "-b", name, path, from])
        return path
    }

    /// Git over [path] that writes to the store.
    func changes(in path: String? = nil) throws -> ChangeGit {
        try XCTUnwrap(ChangeGit(folder: path ?? project, objects: store + "/objects", scratch: store + "/scratch"))
    }

    /// The numbered lines of a file, with some of them said otherwise.
    static func lines(_ count: Int = 30, _ changed: [Int: String] = [:]) -> String {
        (1...count).map { (changed[$0] ?? "line \($0)") + "\n" }.joined()
    }

    /// Every file under the project's `.git` with its size and time.
    func gitFolder() throws -> [String: String] {
        let root = project + "/.git"
        var out: [String: String] = [:]
        for name in try FileManager.default.subpathsOfDirectory(atPath: root) {
            var info = stat()
            guard lstat("\(root)/\(name)", &info) == 0, info.st_mode & S_IFMT == S_IFREG else { continue }
            out[name] = FileManager.default.contents(atPath: "\(root)/\(name)")?.base64EncodedString()
        }
        return out
    }
}
