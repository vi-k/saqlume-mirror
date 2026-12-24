import Foundation

/// Lays the change between two trees over a third (task 452): what came
/// from others over a state of the task's work. `git merge-tree` does it
/// since git 2.40; this does with the commands older ones have.
///
/// Where both sides changed the same lines, the change is left out and the
/// path is told in `mixed`: the tab then shows too much of others there,
/// and never hides the task's own.
struct TreeCarry: Sendable {
    let git: ChangeGit

    /// Whether a file the change gave another name is followed: the state it
    /// is laid over gets the name, its own content kept (task 453).
    var followsRenames = false

    struct Result: Equatable, Sendable {
        let tree: String
        var mixed: Set<GitPath>
    }

    /// One side of a changed path: its mode and object, nil where there is
    /// none.
    struct Entry: Equatable, Sendable {
        let mode: String
        let object: String

        /// A regular file, whose lines can be merged; not a link or a
        /// submodule.
        var isFile: Bool { mode.hasPrefix("100") }
    }

    struct Change: Equatable, Sendable {
        let old: Entry?
        let new: Entry?
    }

    /// [onto] with the change from [base] to [to] over it.
    func carry(from base: String, to: String, onto: String) throws -> Result {
        let onto = try git.tree(onto)
        guard base != to else { return Result(tree: onto, mixed: []) }
        let theirs = try changes(from: base, to: to)
        guard !theirs.isEmpty else { return Result(tree: onto, mixed: []) }
        let ours = try changes(from: base, to: onto)
        if ours.isEmpty { return Result(tree: try git.tree(to), mixed: []) }

        var mixed: Set<GitPath> = []
        var placed: [(path: GitPath, entry: Entry?)] = []
        var both: [(path: GitPath, base: Entry, ours: Entry, theirs: Entry)] = []
        var moved: Set<GitPath> = []
        if followsRenames {
            for (was, now) in try renames(from: base, to: to) {
                // A name only one side touched is laid as it is.
                guard let mine = ours[was], ours[now] == nil, let old = theirs[was]?.old, let new = theirs[now]?.new
                else { continue }
                moved.formUnion([was, now])
                // Not there on this side: there is nothing to rename.
                guard let kept = mine.new else { continue }
                placed.append((was, nil))
                if old.isFile, kept.isFile, new.isFile {
                    both.append((now, old, kept, new))
                } else {
                    placed.append((now, kept))
                }
            }
        }
        for (path, change) in theirs where !moved.contains(path) {
            guard let mine = ours[path] else {
                placed.append((path, change.new))
                continue
            }
            if mine.new == change.new { continue }
            if let old = change.old, let kept = mine.new, let new = change.new, old.isFile, kept.isFile, new.isFile {
                both.append((path, old, kept, new))
            } else {
                mixed.insert(path)
            }
        }
        for (path, entry) in try merged(both, mixed: &mixed) { placed.append((path, entry)) }

        // A file where the task has a folder, or the other way round, goes
        // nowhere: it would take the task's files with it.
        let kept = ours.compactMap { $1.new == nil ? nil : $0 }
        placed.removeAll { path, entry in
            guard entry != nil, ours[path] == nil, kept.contains(where: { $0.isUnder(path) || path.isUnder($0) })
            else { return false }
            mixed.insert(path)
            return true
        }
        return Result(tree: try write(placed, over: onto), mixed: mixed)
    }

    /// What differs between two trees, by path, renames told as a file gone
    /// and a file new.
    func changes(from old: String, to new: String) throws -> [GitPath: Change] {
        let data = try git.output(["diff-tree", "-r", "-z", "--raw", "--no-renames", "--full-index", old, new])
        var out: [GitPath: Change] = [:]
        var fields = data.split(separator: 0, omittingEmptySubsequences: true).makeIterator()
        while let head = fields.next(), let path = fields.next() {
            let parts = String(decoding: head.dropFirst(), as: UTF8.self).split(separator: " ").map(String.init)
            guard head.first == UInt8(ascii: ":"), parts.count == 5 else {
                throw ChangeGitError(what: "diff-tree", said: "an answer not understood")
            }
            out[GitPath(path)] = Change(old: Self.entry(parts[0], parts[2]), new: Self.entry(parts[1], parts[3]))
        }
        return out
    }

    /// The files that have another name in [new] than in [old].
    private func renames(from old: String, to new: String) throws -> [(was: GitPath, now: GitPath)] {
        let data = try git.output(["diff-tree", "-r", "-z", "-M", "--diff-filter=R", "--name-status", old, new])
        let fields = data.split(separator: 0).map { GitPath($0) }
        return stride(from: 0, to: fields.count - 2, by: 3).map { (fields[$0 + 1], fields[$0 + 2]) }
    }

    private static func entry(_ mode: String, _ object: String) -> Entry? {
        mode == "000000" ? nil : Entry(mode: mode, object: object)
    }

    /// The files both sides changed, line by line: each merged, or, where
    /// they met on the same lines, merged with the task's side kept there
    /// and told in [mixed].
    private func merged(
        _ files: [(path: GitPath, base: Entry, ours: Entry, theirs: Entry)], mixed: inout Set<GitPath>
    ) throws -> [(GitPath, Entry)] {
        guard !files.isEmpty else { return [] }
        let texts = try blobs(Set(files.flatMap { [$0.base.object, $0.ours.object, $0.theirs.object] }))
        var out: [(GitPath, Entry)] = []
        var written: [(place: Int, text: Data)] = []
        for file in files {
            guard let base = texts[file.base.object], let ours = texts[file.ours.object],
                let theirs = texts[file.theirs.object]
            else { throw ChangeGitError(what: "cat-file", said: "no object of \(file.path.text)") }
            let mode = file.ours.mode == file.base.mode ? file.theirs.mode : file.ours.mode
            var object = file.ours.object
            if file.ours.object == file.base.object {
                object = file.theirs.object
            } else if file.theirs.object != file.base.object, file.theirs.object != file.ours.object {
                let (text, clean) = try merge(base: base, ours: ours, theirs: theirs)
                if !clean { mixed.insert(file.path) }
                // Not a text: the task's side stays whole.
                if let text { written.append((out.count, text)) }
            }
            out.append((file.path, Entry(mode: mode, object: object)))
        }
        for (one, object) in zip(written, try git.keep(written.map(\.text))) {
            out[one.place].1 = Entry(mode: out[one.place].1.mode, object: object)
        }
        return out
    }

    /// The three texts merged, and whether without a conflict. `--ours`
    /// answers 0 even where it chose, so a run without it is what tells.
    private func merge(base: Data, ours: Data, theirs: Data) throws -> (text: Data?, clean: Bool) {
        try git.withFile(ours) { mine in
            try git.withFile(base) { old in
                try git.withFile(theirs) { new in
                    let run = try git.attempt(["merge-file", "-p", "-q", mine, old, new])
                    if run.status == 0 { return (run.output, true) }
                    // 1 to 127 counts the conflicts; past it git could not
                    // merge, as it cannot a file that is no text.
                    guard (1...127).contains(run.status) else {
                        if run.status == 255 { return (nil, false) }
                        throw ChangeGitError(what: "merge-file", said: run.error)
                    }
                    return (try git.output(["merge-file", "-p", "-q", "--ours", mine, old, new]), false)
                }
            }
        }
    }

    /// The contents of blobs, by object, in one run.
    func blobs(_ objects: Set<String>) throws -> [String: Data] {
        guard !objects.isEmpty else { return [:] }
        let asked = Data(objects.sorted().joined(separator: "\n").utf8) + Data("\n".utf8)
        let data = try git.output(["cat-file", "--batch"], input: asked)
        var out: [String: Data] = [:]
        var place = data.startIndex
        while place < data.endIndex, let end = data[place...].firstIndex(of: UInt8(ascii: "\n")) {
            let head = String(decoding: data[place..<end], as: UTF8.self).split(separator: " ")
            place = data.index(after: end)
            // «<object> missing» has no content after it.
            guard head.count == 3, let size = Int(head[2]), let last = data.index(place, offsetBy: size, limitedBy: data.endIndex)
            else { continue }
            out[String(head[0])] = Data(data[place..<last])
            place = min(last + 1, data.endIndex)
        }
        return out
    }

    /// The tree [onto] with [files] put into it, nil taking one out.
    func placing(_ files: [GitPath: Entry?], over onto: String) throws -> String {
        try write(files.map { ($0.key, $0.value) }, over: try git.tree(onto))
    }

    /// The tree [onto] with [files] put into it, nil taking one out. Those
    /// go first: a file may take the place of a folder emptied here.
    private func write(_ files: [(path: GitPath, entry: Entry?)], over onto: String) throws -> String {
        guard !files.isEmpty else { return onto }
        let nothing = String(repeating: "0", count: onto.count)
        var input = Data()
        for file in files.sorted(by: { ($0.entry == nil ? 0 : 1, $0.path) < ($1.entry == nil ? 0 : 1, $1.path) }) {
            let head = file.entry.map { "\($0.mode) \($0.object)" } ?? "0 \(nothing)"
            input.append(Data("\(head)\t".utf8))
            input.append(contentsOf: file.path.bytes)
            input.append(0)
        }
        return try git.withIndex { index in
            try git.output(["read-tree", onto], index: index)
            try git.output(["update-index", "-z", "--index-info"], input: input, index: index)
            return try git.line(["write-tree"], index: index)
        }
    }
}
