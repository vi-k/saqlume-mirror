import Foundation

/// A working copy as it is at a moment (task 452): its commit and a tree of
/// everything in it, what is not committed too. Taken before the session
/// hears an answer, so nothing it does next gets in.
struct ChangeCapture: Codable, Equatable, Sendable {
    /// The commit the copy stands on; nil outside git and before the first
    /// commit.
    var head: String?
    /// The copy as a tree in the store.
    var tree: String?
    /// The task's documents as a tree of their names.
    var documents: String?
    /// New files too large to keep, by path.
    var large: [String] = []

    /// The largest file git does not know yet that a capture keeps.
    static let mostBytes = 20 * 1024 * 1024

    /// Takes the working copy [git] runs in. Its own index is read, never
    /// written.
    static func take(_ git: ChangeGit) throws -> ChangeCapture {
        let head = try git.attempt(["rev-parse", "--verify", "-q", "HEAD"])
        // Before the first commit git answers 1, and there is a tree all the
        // same.
        guard head.status == 0 || head.status == 1 else {
            throw ChangeGitError(what: "rev-parse", said: head.error.isEmpty ? "status \(head.status)" : head.error)
        }
        let root = try git.line(["rev-parse", "--show-toplevel"])
        let index = try git.line(["rev-parse", "--path-format=absolute", "--git-path", "index"])
        var large: [String] = []
        let tree = try git.withIndex { own in
            if FileManager.default.fileExists(atPath: index) {
                try FileManager.default.copyItem(atPath: index, toPath: own)
            }
            let said = try git.output(
                [
                    "status", "--porcelain", "-z", "--untracked-files=all", "--no-renames", "--ignore-submodules=dirty",
                    "--", ".", ":(exclude)\(TrackerScan.folderName)",
                ], index: own)
            var changed = Data()
            for entry in said.split(separator: 0) where entry.count > 3 {
                let path = GitPath(entry.dropFirst(3))
                // A repository of its own in the copy, not a submodule.
                if path.bytes.last == UInt8(ascii: "/") { continue }
                if entry.first == UInt8(ascii: "?"), Self.size(of: root + "/" + path.text) > mostBytes {
                    large.append(path.text)
                    continue
                }
                changed.append(contentsOf: path.bytes)
                changed.append(0)
            }
            if !changed.isEmpty {
                // The paths are the root's, wherever git runs.
                try git.output(["-C", root, "update-index", "--add", "--remove", "-z", "--stdin"], input: changed, index: own)
            }
            return try git.line(["write-tree"], index: own)
        }
        let commit = String(decoding: head.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return ChangeCapture(head: commit.isEmpty ? nil : commit, tree: tree, large: large)
    }

    private static func size(of path: String) -> Int {
        var info = stat()
        return lstat(path, &info) == 0 ? Int(info.st_size) : 0
    }

    /// Writes [files] into the store as one tree.
    static func documents(_ files: [String: Data], git: ChangeGit) throws -> String {
        var rows = ""
        for (name, text) in files.sorted(by: { $0.key < $1.key }) {
            rows += "100644 blob \(try git.line(["hash-object", "-w", "--stdin"], input: text))\t\(name)\n"
        }
        return try git.line(["mktree"], input: Data(rows.utf8))
    }
}

/// Which of a task's files are its documents (task 452): what the session
/// wrote for the owner to accept, not reports, sheets and pictures.
enum TaskDocuments {
    /// The names among [files] by the task's feed.
    static func names(files: [String], entries: [TrackerEntry]) -> Set<String> {
        named(entries).intersection(files)
    }

    /// The documents the feed names, there now or not. A Markdown file the
    /// session put before the stage of the work counts, and so does one
    /// named at a gate; with no such stage in the feed, any it put.
    static func named(_ entries: [TrackerEntry], stage build: String = TrackerDesk.buildStage) -> Set<String> {
        var out: Set<String> = []
        var isBuilt = false
        for entry in entries where entry.author == "note" {
            for line in entry.text.scalarComponents(separatedBy: "\n") {
                if line.hasPrefix("stage \(build) by ") {
                    isBuilt = true
                } else if line.hasPrefix("documents of stage "), let colon = line.range(of: ": ") {
                    out.formUnion(line[colon.upperBound...].components(separatedBy: ", "))
                } else if !isBuilt, line.hasPrefix("file "), let by = line.range(of: " by ") {
                    if line[by.upperBound...] != TrackerDesk.app {
                        out.insert(String(line[line.index(line.startIndex, offsetBy: 5)..<by.lowerBound]))
                    }
                }
            }
        }
        return out.filter { isDocument($0) }
    }

    /// The texts of the documents of a task whose folder is [folder].
    static func texts(in folder: String, files: [String], entries: [TrackerEntry]) -> [String: Data] {
        var out: [String: Data] = [:]
        for name in names(files: files, entries: entries) {
            out[name] = FileManager.default.contents(atPath: folder + "/" + name)
        }
        return out
    }

    static func isDocument(_ name: String) -> Bool {
        name.hasSuffix(".md") && !["task.md", "epic.md", "release.md", "notes.md"].contains(name)
            && name.range(of: #"^(review|judge)-\d+(-\d+)?\.md$"#, options: .regularExpression) == nil
    }
}
