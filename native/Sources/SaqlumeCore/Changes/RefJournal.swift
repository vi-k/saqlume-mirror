import Foundation

/// What git remembers of where a name stood (its reflog): `HEAD` of a
/// working copy, or a branch.
struct RefJournal: Sendable {
    struct Entry: Codable, Equatable, Sendable {
        /// Where the name stood before; nil when it stood nowhere yet.
        let old: String?
        let new: String
        /// Seconds since the epoch.
        let at: Int
        let message: String
    }

    /// Oldest first.
    var entries: [Entry]

    /// The journal of [name], as `HEAD` or `refs/heads/main`, seen from the
    /// copy git runs in; empty when git keeps none.
    static func read(_ name: String, git: ChangeGit) throws -> RefJournal {
        let place = try git.attempt(["rev-parse", "--path-format=absolute", "--git-path", "logs/" + name])
        let path = String(decoding: place.output, as: UTF8.self).trimmingCharacters(in: .newlines)
        if place.status == 0, let data = FileManager.default.contents(atPath: path) {
            return RefJournal(parsing: String(decoding: data, as: UTF8.self))
        }
        // A repository that keeps its names in a table has no such file:
        // git reads it, newest first, and what stood before each is the
        // entry under it.
        let run = try git.attempt(["reflog", "show", "--format=%H%x09%gd%x09%gs", "--date=unix", name, "--"])
        guard run.status == 0 else { return RefJournal(entries: []) }
        var entries: [Entry] = []
        for line in String(decoding: run.output, as: UTF8.self).scalarComponents(separatedBy: "\n").reversed() {
            let parts = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3, let open = parts[1].lastIndex(of: "{"),
                let at = Int(parts[1][parts[1].index(after: open)...].dropLast())
            else { continue }
            entries.append(Entry(old: entries.last?.new, new: String(parts[0]), at: at, message: String(parts[2])))
        }
        return RefJournal(entries: entries)
    }

    init(entries: [Entry]) { self.entries = entries }

    /// The text of git's file: `<old> <new> <name> <<email>> <time> <zone>`,
    /// a tab and the message.
    init(parsing text: String) {
        entries = text.scalarComponents(separatedBy: "\n").compactMap { line in
            let halves = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard let head = halves.first, let close = head.lastIndex(of: ">") else { return nil }
            let names = head.split(separator: " ", maxSplits: 2)
            let time = head[head.index(after: close)...].split(separator: " ")
            guard names.count == 3, let at = time.first.flatMap({ Int($0) }) else { return nil }
            let old = String(names[0])
            return Entry(
                old: old.allSatisfy { $0 == "0" } ? nil : old, new: String(names[1]), at: at,
                message: halves.count > 1 ? String(halves[1]) : "")
        }
    }

    /// Where the name stood at the second [at]; nil when the journal does
    /// not reach so far back. Git itself answers with the oldest it has
    /// then, and says so on stderr alone.
    func value(at: Int) -> String? {
        if let entry = entries.last(where: { $0.at <= at }) { return entry.new }
        return nil
    }

    /// Where it stood before it first came to stand on [commit], at or
    /// before [at]: what a merge met, not what it made.
    func value(at: Int, before commit: String) -> String? {
        entries.last { $0.at <= at && $0.new != commit }?.new
    }
}
