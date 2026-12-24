import Foundation

/// A run of git that could not answer: what was asked and what git said.
struct ChangeGitError: Error, Equatable, CustomStringConvertible {
    let what: String
    let said: String

    var description: String { "git \(what): \(said)" }
}

/// A path in a tree as git holds it: bytes. `String` would take the two
/// spellings of one accented name for one path, and a folder on Linux may
/// have both.
struct GitPath: Hashable, Comparable, Sendable {
    let bytes: [UInt8]

    init(_ bytes: some Sequence<UInt8>) { self.bytes = Array(bytes) }

    init(_ text: String) { bytes = Array(text.utf8) }

    var text: String { String(decoding: bytes, as: UTF8.self) }

    /// Whether this path is a file under the folder [other] names.
    func isUnder(_ other: GitPath) -> Bool {
        bytes.count > other.bytes.count && bytes[other.bytes.count] == UInt8(ascii: "/")
            && bytes.starts(with: other.bytes)
    }

    static func < (one: GitPath, other: GitPath) -> Bool { one.bytes.lexicographicallyPrecedes(other.bytes) }
}

/// Git over a project's repository that writes nothing into it (task 452):
/// new objects go into the store of the changes, and the project's own are
/// read beside them. Plumbing only, of the commands git 2.39 has, which
/// Xcode 15 ships.
struct ChangeGit: Sendable {
    /// Where git runs: a working copy, or any folder of the repository.
    let folder: String

    /// The store's folder of objects, which git writes to.
    let objects: String

    /// The folder of objects of the project's repository.
    let projectObjects: String

    /// Where the files of one run go: an index, a stdin.
    let scratch: String

    /// How long one run may take.
    var seconds: TimeInterval = 30

    /// Git over the working copy [folder], its objects going to [objects];
    /// nil outside git.
    init?(folder: String, objects: String, scratch: String) {
        let run = TrackerHistory.runInFolder(
            ["rev-parse", "--path-format=absolute", "--git-common-dir"], folder: folder, seconds: 10)
        let common = Self.text(run)
        guard run.status == 0, common.hasPrefix("/") else { return nil }
        self.folder = folder
        self.objects = objects
        projectObjects = common + "/objects"
        self.scratch = scratch
    }

    /// The environment that has git write to the store. Its list of other
    /// folders is parted by colons, so a path with one goes in quotes.
    var environment: [String: String] {
        let quoted = projectObjects.contains(":") || projectObjects.hasPrefix("\"")
            ? "\"" + projectObjects.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"") + "\""
            : projectObjects
        return [
            "GIT_OBJECT_DIRECTORY": objects, "GIT_ALTERNATE_OBJECT_DIRECTORIES": quoted,
            // A clone without all of its objects would go for them to the
            // network, and wait for it.
            "GIT_NO_LAZY_FETCH": "1",
        ]
    }

    /// Runs git, whatever it answers. [input] is its stdin; [index] stands
    /// in for the copy's index; [file] is a stdin that lies on the disk.
    func attempt(_ arguments: [String], input: Data? = nil, index: String? = nil, file: String? = nil) throws
        -> TrackerGitRun
    {
        var extra = environment
        if let index { extra["GIT_INDEX_FILE"] = index }
        if let file {
            return TrackerHistory.runInFolder(arguments, folder: folder, seconds: seconds, extra: extra, input: file)
        }
        guard let input else {
            return TrackerHistory.runInFolder(arguments, folder: folder, seconds: seconds, extra: extra)
        }
        return try withFile(input) {
            TrackerHistory.runInFolder(arguments, folder: folder, seconds: seconds, extra: extra, input: $0)
        }
    }

    /// Runs git and gives what it printed; anything but 0 is an error.
    @discardableResult
    func output(_ arguments: [String], input: Data? = nil, index: String? = nil, file: String? = nil) throws -> Data {
        let run = try attempt(arguments, input: input, index: index, file: file)
        guard run.status == 0 else {
            throw ChangeGitError(what: arguments.first ?? "", said: run.error.isEmpty ? "status \(run.status)" : run.error)
        }
        return run.output
    }

    func line(_ arguments: [String], input: Data? = nil, index: String? = nil) throws -> String {
        String(decoding: try output(arguments, input: input, index: index), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func lines(_ arguments: [String], input: Data? = nil) throws -> [String] {
        String(decoding: try output(arguments, input: input), as: UTF8.self)
            .scalarComponents(separatedBy: "\n").filter { !$0.isEmpty }
    }

    /// The tree of a commit, or the tree itself.
    func tree(_ name: String) throws -> String { try line(["rev-parse", "--verify", "-q", name + "^{tree}"]) }

    /// The empty tree, written into the store: a repository without a
    /// commit is compared with it.
    func emptyTree() throws -> String { try line(["mktree"], input: Data()) }

    /// Runs [body] with a file of the scratch folder holding [data], gone
    /// after it.
    func withFile<T>(_ data: Data, _ body: (String) throws -> T) throws -> T {
        let path = scratchPath()
        guard FileManager.default.createFile(atPath: path, contents: data, attributes: [.posixPermissions: 0o600])
        else { throw ChangeGitError(what: "input", said: "cannot write \(path)") }
        defer { try? FileManager.default.removeItem(atPath: path) }
        return try body(path)
    }

    /// Writes [texts] into the store in one run and gives their objects.
    func keep(_ texts: [Data]) throws -> [String] {
        guard !texts.isEmpty else { return [] }
        var paths: [String] = []
        defer { for path in paths { try? FileManager.default.removeItem(atPath: path) } }
        for text in texts {
            let path = scratchPath()
            paths.append(path)
            guard FileManager.default.createFile(atPath: path, contents: text, attributes: [.posixPermissions: 0o600])
            else { throw ChangeGitError(what: "input", said: "cannot write \(path)") }
        }
        let made = try lines(
            ["hash-object", "-w", "--no-filters", "--stdin-paths"], input: Data(paths.map { $0 + "\n" }.joined().utf8))
        guard made.count == texts.count else {
            throw ChangeGitError(what: "hash-object", said: "\(made.count) objects of \(texts.count)")
        }
        return made
    }

    /// Runs [body] with the path of an index of its own, gone after it with
    /// the lock a killed git leaves beside it.
    func withIndex<T>(_ body: (String) throws -> T) throws -> T {
        let path = scratchPath()
        defer {
            try? FileManager.default.removeItem(atPath: path)
            try? FileManager.default.removeItem(atPath: path + ".lock")
        }
        return try body(path)
    }

    private func scratchPath() -> String { scratch + "/" + UUID().uuidString }

    private static func text(_ run: TrackerGitRun) -> String {
        String(decoding: run.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
