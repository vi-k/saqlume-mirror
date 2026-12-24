import Foundation

/// The project as it would be without the task (task 452): the state the
/// work began on with everything others brought since, and nothing of the
/// task's.
struct ForeignTree: Sendable {
    let git: ChangeGit
    let ownership: TaskOwnership
    let trunks: Trunks
    /// The task's squashes found before, each with its mixed paths: what one
    /// was told by, the work not committed at a boundary, is gone at the
    /// next.
    var squashes: [String: Set<GitPath>] = [:]

    struct Result: Equatable, Sendable {
        let tree: String
        /// Paths where the task's lines and others' cannot be parted.
        var mixed: Set<GitPath>
        /// The squashes in the copy's line of commits, with their mixed
        /// paths.
        var squashes: [String: Set<GitPath>] = [:]
    }

    /// What a step of the copy's line of commits brought from others.
    private enum Step {
        case own
        /// The change between two states is others'.
        case foreign(from: String, to: String)
    }

    /// The world without the task for a copy that stands on [head], nil
    /// before the first commit, its work begun by [spans]. [left] is a commit and a tree over it that
    /// was not committed at the last boundary: a squash made since may be
    /// of it. A span's tree is what lay in this very copy when it
    /// began; one of another copy has none.
    func build(head: String?, spans: [WorkSpan], left: (head: String, tree: String)? = nil) throws -> Result {
        guard let first = spans.first else { throw ChangeGitError(what: "changes", said: "no work began") }
        // Begun before the first commit, the work stands on nothing.
        var base = try git.emptyTree()
        var line = head
        if let head, !first.head.isEmpty {
            let common = try git.attempt(["merge-base", first.head, head])
            guard common.status == 0 else {
                throw ChangeGitError(what: "merge-base", said: common.error.isEmpty ? "no common commit" : common.error)
            }
            base = String(decoding: common.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            line = "\(base)..\(head)"
        }
        var world = try others(along: line, from: base, left: left)
        for (index, span) in spans.enumerated() {
            guard let tree = span.tree else { continue }
            var from = span.head.isEmpty ? try git.emptyTree() : try git.tree(span.head)
            // What the task itself had left there uncommitted is its own
            // when it comes back to it.
            if index > 0, let end = spans[index - 1].endTree {
                from = try sharing(from, tree, with: end)
            }
            let laid = try TreeCarry(git: git).carry(from: from, to: tree, onto: world.tree)
            world = Result(tree: laid.tree, mixed: world.mixed.union(laid.mixed), squashes: world.squashes)
        }
        return world
    }

    /// The state [base] with what others brought along [line], a range of
    /// commits or a commit with all before it; nil for no commits.
    func others(along line: String?, from base: String, left: (head: String, tree: String)? = nil) throws -> Result {
        let chain = try line.map { line in
            TaskOwnership.parse(
                try git.output(["log", "--reverse", "--first-parent", "--format=" + TaskOwnership.format, line, "--"]))
        } ?? []

        let carry = TreeCarry(git: git)
        var world = TreeCarry.Result(tree: try git.tree(base), mixed: [])
        func lay(_ from: String, _ to: String) throws {
            let laid = try carry.carry(from: from, to: to, onto: world.tree)
            world = TreeCarry.Result(tree: laid.tree, mixed: world.mixed.union(laid.mixed))
        }

        var squashes: [String: Set<GitPath>] = [:]
        for commit in chain { squashes[commit.hash] = self.squashes[commit.hash] }
        squashes.merge(try self.squashes(among: chain.filter { squashes[$0.hash] == nil }, left: left)) { known, _ in known }
        for (_, paths) in squashes { world.mixed.formUnion(paths) }
        // Others' commits in a row are laid at once.
        var run: (from: String, to: String)?
        for commit in chain {
            let parent = commit.parents.first ?? base
            let step = squashes[commit.hash] == nil ? try self.step(commit, parent: parent) : .own
            if case let .foreign(from, to) = step, from == parent, to == commit.hash {
                run = (run?.from ?? from, to)
                continue
            }
            if let laid = run { try lay(laid.from, laid.to) }
            run = nil
            if case let .foreign(from, to) = step { try lay(from, to) }
        }
        if let laid = run { try lay(laid.from, laid.to) }
        return Result(tree: world.tree, mixed: world.mixed, squashes: squashes)
    }

    /// [from] with the files of [to] that [kept] has the same: the change
    /// from it to [to] is then only of the others.
    private func sharing(_ from: String, _ to: String, with kept: String) throws -> String {
        let carry = TreeCarry(git: git)
        let differs = try carry.changes(from: kept, to: to)
        let same = try carry.changes(from: from, to: to).filter { differs[$0.key] == nil }
        return same.isEmpty ? from : try carry.placing(same.mapValues(\.new), over: from)
    }

    private func step(_ commit: CommitFacts, parent: String) throws -> Step {
        if commit.parents.count > 1 { return try merge(commit, parent: parent) }
        if let original = ownership.priorOriginal(of: commit) {
            // Of before the task: as it was then, if it was changed since.
            let same = try patchIDs([original, commit.hash])
            if commit.hash != original, same[original] != same[commit.hash],
                let before = try TaskOwnership.facts(of: [original], git: git).first?.parents.first
            {
                return .foreign(from: before, to: original)
            }
            return .foreign(from: parent, to: commit.hash)
        }
        return ownership.isOwn(commit) ? .own : .foreign(from: parent, to: commit.hash)
    }

    /// A merge is judged by what it merged. The task's branch merged into a
    /// main one is the task's step; a main branch merged into the task's
    /// brought others' work, up to where the main branches stood then.
    private func merge(_ commit: CommitFacts, parent: String) throws -> Step {
        let second = commit.parents[1]
        let merged = try TaskOwnership.facts(of: [second], git: git).first
        let isTheirs = merged.map { !ownership.isOwn($0) } ?? true
        guard ownership.isOwn(commit) else { return isTheirs ? .foreign(from: parent, to: commit.hash) : .own }
        let stood = try trunks.stood(at: commit.committed, before: commit.hash, git: git)
        var brought: String? = isTheirs ? second : nil
        if !stood.isEmpty {
            let met = try git.attempt(["merge-base", second] + stood)
            let found = String(decoding: met.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            // A branch of others that is in no main one came whole.
            if met.status == 0, !found.isEmpty, !isTheirs { brought = found }
        }
        guard let brought else { return .own }
        let common = try git.attempt(["merge-base", parent, brought])
        guard common.status == 0 else { return .foreign(from: parent, to: commit.hash) }
        let from = String(decoding: common.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return from == brought ? .own : .foreign(from: from, to: brought)
    }

    /// The patch of each commit by git's own hash of it, which leaves line
    /// numbers and spaces out.
    private func patchIDs(_ commits: [String]) throws -> [String: String] {
        let patches = try git.output(
            ["diff-tree", "--stdin", "-r", "--root", "-p", "--no-renames", "--no-ext-diff", "--no-textconv"],
            input: Data(commits.map { $0 + "\n" }.joined().utf8))
        var out: [String: String] = [:]
        for line in try git.lines(["patch-id", "--stable"], input: patches) {
            let parts = line.split(separator: " ").map(String.init)
            if parts.count == 2 { out[parts[1]] = parts[0] }
        }
        return out
    }

    // MARK: Squashes

    /// A changed line as a squash and the commits it is made of share it.
    private struct Line: Hashable {
        let path: Substring
        let isAdded: Bool
        let text: Substring
    }

    /// The commits of [chain] that look others' and are the task's work
    /// squashed: at least half of their changed lines are in its commits
    /// already, those a `reset` left behind among them, and one of these is
    /// there at least by half. Each with the files where not all are: what
    /// was changed on the page of the request.
    private func squashes(among chain: [CommitFacts], left: (head: String, tree: String)?) throws
        -> [String: Set<GitPath>]
    {
        let looks = chain.filter {
            $0.parents.count < 2 && !ownership.isOwn($0) && ownership.priorOriginal(of: $0) == nil
        }
        guard !looks.isEmpty, !ownership.own.isEmpty || left != nil else { return [:] }
        var touched = Set(try paths(of: ownership.own).values.joined())
        var uncommitted = ""
        if let left {
            uncommitted = String(
                decoding: try git.output([
                    "diff-tree", "-r", "-p", "-U0", "--full-index", "--no-renames", "--no-ext-diff", "--no-textconv",
                    left.head, left.tree,
                ]), as: UTF8.self)
            touched.formUnion(Self.changedLines(uncommitted[...]).keys.map(\.path))
        }
        let near = try paths(of: looks.map(\.hash)).filter { !$0.value.isDisjoint(with: touched) }.map(\.key)
        guard !near.isEmpty else { return [:] }

        // A squash has in it what was committed before it, and nothing later.
        let made = try TaskOwnership.facts(of: ownership.own, git: git).sorted { $0.committed < $1.committed }
        let own = try patches(of: ownership.own)
        let loose = Self.changedLines(uncommitted[...])
        var mine = loose
        var before = made[...]
        var out: [String: Set<GitPath>] = [:]
        let asked = Set(near)
        let theirs = try patches(of: near)
        for squash in looks.sorted(by: { $0.committed < $1.committed }) where asked.contains(squash.hash) {
            let lines = theirs[squash.hash] ?? [:]
            while let next = before.first, next.committed <= squash.committed + Self.clocksApart {
                mine.merge(own[next.hash] ?? [:]) { $0 + $1 }
                before = before.dropFirst()
            }
            var (all, known) = (0, 0)
            var odd: Set<GitPath> = []
            for (line, count) in lines {
                let shared = min(count, mine[line] ?? 0)
                all += count
                known += shared
                if shared < count { odd.insert(Self.path(line.path)) }
            }
            // Lines as common as `],` are in anyone's commit: one of the
            // work's own has to be there too, half of it at least.
            let parts = [loose] + made[..<before.startIndex].compactMap { own[$0.hash] }
            if all > 0, known * 2 >= all, parts.contains(where: { Self.isHalf($0, in: lines) }) {
                out[squash.hash] = odd
            }
        }
        return out
    }

    /// A squash made on a server is dated by its clock, in seconds.
    private static let clocksApart = 60

    private static func isHalf(_ part: [Line: Int], in lines: [Line: Int]) -> Bool {
        let all = part.values.reduce(0, +)
        return all > 0 && part.reduce(0) { $0 + min($1.value, lines[$1.key] ?? 0) } * 2 >= all
    }

    /// The paths each commit changed, spelled as git prints them, quoted
    /// where they have odd letters: only compared.
    private func paths(of commits: [String]) throws -> [String: Set<Substring>] {
        guard !commits.isEmpty else { return [:] }
        let said = try git.output(
            ["diff-tree", "--stdin", "-r", "--root", "--no-renames", "--name-only"],
            input: Data(commits.map { $0 + "\n" }.joined().utf8))
        var out: [String: Set<Substring>] = [:]
        let asked = Set(commits)
        var current = ""
        for line in Self.rows(String(decoding: said, as: UTF8.self)[...]) where !line.isEmpty {
            if asked.contains(String(line)) { current = String(line) } else { out[current, default: []].insert(line) }
        }
        return out
    }

    /// The changed lines of each commit, in one run of git.
    private func patches(of commits: [String]) throws -> [String: [Line: Int]] {
        guard !commits.isEmpty else { return [:] }
        let said = String(
            decoding: try git.output(
                [
                    "diff-tree", "--stdin", "-r", "--root", "-p", "-U0", "--full-index", "--no-renames", "--no-ext-diff",
                    "--no-textconv",
                ], input: Data(commits.map { $0 + "\n" }.joined().utf8)), as: UTF8.self)
        let asked = Set(commits)
        var out: [String: [Line: Int]] = [:]
        var current = ""
        var start = said.startIndex
        var place = said.startIndex
        // A line of a patch begins with a sign, a space or a word of git's:
        // a bare hash is the next commit's name.
        for line in Self.rows(said[...]) {
            place = line.startIndex
            guard line.utf8.count >= 40, asked.contains(String(line)) else { continue }
            out[current] = Self.changedLines(said[start..<place])
            current = String(line)
            start = line.endIndex
        }
        out[current] = Self.changedLines(said[start...])
        out[""] = nil
        return out
    }

    /// The lines of [text] by the byte that ends them: to `Character` a
    /// `\r\n` is one letter, and no end of a line.
    private static func rows(_ text: Substring) -> [Substring] {
        text.utf8.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false).map { Substring($0) }
    }

    /// A file with no lines, as a picture, stands as one: what it became.
    private static func changedLines(_ patch: Substring) -> [Line: Int] {
        var out: [Line: Int] = [:]
        var path: Substring = ""
        var became: Substring = ""
        var inHunk = false
        for line in rows(patch) {
            if line.hasPrefix("diff --git ") {
                // Without renames both names are the same path: the header
                // is the path twice, and stands for it.
                path = Self.name(line)
                inHunk = false
            } else if !inHunk, line.hasPrefix("index "), let dots = line.range(of: "..") {
                became = line[dots.upperBound...].prefix { $0 != " " }
            } else if !inHunk, line.hasPrefix("Binary files ") {
                out[Line(path: path, isAdded: true, text: became)] = 1
            } else if line.hasPrefix("@@") {
                inHunk = true
            } else if inHunk, let sign = line.first, sign == "+" || sign == "-" {
                let text = line.dropFirst().drop { $0 == " " || $0 == "\t" }
                guard text.contains(where: { !$0.isWhitespace }) else { continue }
                out[Line(path: path, isAdded: sign == "+", text: text), default: 0] += 1
            }
        }
        return out
    }

    /// The path of a header `diff --git a/<path> b/<path>`, spelled as
    /// `--name-only` spells it: quoted whole where it has odd letters.
    private static func name(_ header: Substring) -> Substring {
        let names = header.dropFirst("diff --git ".count)
        let half = names.prefix((names.count - 1) / 2)
        return half.hasPrefix("\"a/") ? Substring("\"" + half.dropFirst(3)) : half.dropFirst(2)
    }

    /// A path as git printed it, its quotes and octal letters undone.
    static func path(_ printed: Substring) -> GitPath {
        guard printed.hasPrefix("\""), printed.hasSuffix("\""), printed.count > 1 else { return GitPath(String(printed)) }
        var bytes: [UInt8] = []
        var rest = Array(printed.dropFirst().dropLast().utf8)[...]
        let named: [UInt8: UInt8] = [
            UInt8(ascii: "n"): 10, UInt8(ascii: "t"): 9, UInt8(ascii: "r"): 13, UInt8(ascii: "a"): 7,
            UInt8(ascii: "b"): 8, UInt8(ascii: "f"): 12, UInt8(ascii: "v"): 11,
        ]
        while let byte = rest.popFirst() {
            guard byte == UInt8(ascii: "\\"), let next = rest.popFirst() else {
                bytes.append(byte)
                continue
            }
            if (UInt8(ascii: "0")...UInt8(ascii: "3")).contains(next), rest.count >= 2 {
                let digits = [next, rest.removeFirst(), rest.removeFirst()].map { Int($0) - 48 }
                bytes.append(UInt8(truncatingIfNeeded: digits[0] * 64 + digits[1] * 8 + digits[2]))
            } else {
                bytes.append(named[next] ?? next)
            }
        }
        return GitPath(bytes)
    }
}
