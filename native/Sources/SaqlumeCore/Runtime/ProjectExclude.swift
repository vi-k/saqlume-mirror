import Foundation

/// Keeps `.saqlume` out of the project's own git (task 616): a line of
/// `info/exclude`, git's list of the owner's own machine, which no commit
/// carries. The project's `.gitignore` is not touched: it is one of the
/// project's files, and the owner of an open project may not want it to
/// name Saqlume.
enum ProjectExclude {
    enum Answer: Equatable {
        /// The project is outside git, or there is no git: nothing to keep
        /// the folder out of.
        case notInGit
        /// The line is there, and git leaves the folder out.
        case excluded
        /// The line is there, and git sees the folder all the same: a
        /// `.gitignore` takes it back, which goes before `info/exclude`
        /// (`*` with `!*/`), or the folder is in the index. Only the owner
        /// can mend it.
        case seen
    }

    /// Adds the line that leaves [project]'s `.saqlume` out, unless it is
    /// there. Whether git ignores the folder already is not asked before: it
    /// answers for the branch checked out, and the `.gitignore` of another
    /// may say otherwise. Every worktree of a repository reads one
    /// `info/exclude`.
    @discardableResult
    static func ensure(_ project: String) throws -> Answer {
        guard TrackerHistory.git() != nil, mayBeInGit(project) else { return .notInGit }
        let prefix = run(["rev-parse", "--show-prefix"], in: project)
        // Not a repository, or one git does not trust, whose `add` it
        // refuses as well.
        guard prefix.status == 0 else { return .notInGit }
        guard let line = line(prefix: answer(prefix)) else {
            throw TrackerRefusal.writeFailed("could not name the .saqlume folder in the project's info/exclude")
        }
        let named = run(["rev-parse", "--git-path", "info/exclude"], in: project)
        guard named.status == 0, let path = String(data: answer(named), encoding: .utf8), !path.isEmpty else {
            throw TrackerRefusal.gitFailed(named.error)
        }
        try append(line, to: path.hasPrefix("/") ? path : project + "/" + path)
        // By its name as a folder's, for it may not be there yet. Any other
        // answer than «not ignored» tells nothing.
        let ignored = run(["check-ignore", "-q", "--", SaqlumeFolder.name + "/"], in: project)
        return ignored.status == 1 ? .seen : .excluded
    }

    /// The line for the folder in the folder [prefix] names, a path from the
    /// top of the working copy with a `/` at its end, empty at the top:
    /// anchored by a leading `/`, the prefix's wildcards escaped. Nil for a
    /// name with a line break, which no line holds.
    static func line(prefix: Data) -> Data? {
        var line = Data("/".utf8)
        for byte in prefix {
            if byte == UInt8(ascii: "\n") || byte == UInt8(ascii: "\r") { return nil }
            if #"\*?["#.utf8.contains(byte) { line.append(UInt8(ascii: "\\")) }
            line.append(byte)
        }
        return line + Data((SaqlumeFolder.name + "/").utf8)
    }

    /// Whether a `.git` lies in [project] or above it: without one git is
    /// not run, which is most of the cost, for a project outside git is
    /// asked about before every commit.
    private static func mayBeInGit(_ project: String) -> Bool {
        var folder = project
        while true {
            var info = stat()
            if lstat(folder + "/.git", &info) == 0 { return true }
            let above = (folder as NSString).deletingLastPathComponent
            guard above != folder, !above.isEmpty else { return false }
            folder = above
        }
    }

    private static func run(_ arguments: [String], in project: String) -> TrackerGitRun {
        TrackerHistory.runInFolder(arguments, folder: project, seconds: ProjectGit.seconds)
    }

    /// What git printed, without the line break it ends with. Bytes, not a
    /// string: two spellings of one letter are equal strings, and not to
    /// git.
    private static func answer(_ run: TrackerGitRun) -> Data {
        run.output.last == UInt8(ascii: "\n") ? run.output.dropLast() : run.output
    }

    /// Appends [line] to the file at [path] unless a line of it is just that:
    /// in one write, after a line break if the file ends without one. The
    /// file and its folder are made when they are not there.
    private static func append(_ line: Data, to path: String) throws {
        let failed = TrackerRefusal.writeFailed("could not write the project's info/exclude")
        let file = open(path, O_RDWR | O_APPEND | O_CLOEXEC)
        guard file >= 0 else {
            guard errno == ENOENT else { throw failed }
            let made: Int32
            do {
                try FileManager.default.createDirectory(
                    atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            } catch {
                throw failed
            }
            made = open(path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o644)
            guard made >= 0 else { throw failed }
            defer { close(made) }
            return try write(line + Data("\n".utf8), to: made, failed)
        }
        defer { close(file) }
        guard let text = FileManager.default.contents(atPath: path) else { throw failed }
        let has = text.split(separator: UInt8(ascii: "\n")).contains { each in
            (each.last == UInt8(ascii: "\r") ? each.dropLast() : each).elementsEqual(line)
        }
        if has { return }
        let lead = text.isEmpty || text.last == UInt8(ascii: "\n") ? Data() : Data("\n".utf8)
        try write(lead + line + Data("\n".utf8), to: file, failed)
    }

    private static func write(_ data: Data, to file: Int32, _ failed: TrackerRefusal) throws {
        let wrote = data.withUnsafeBytes { Libc.write(file, $0.baseAddress!, $0.count) }
        guard wrote == data.count else { throw failed }
    }
}
