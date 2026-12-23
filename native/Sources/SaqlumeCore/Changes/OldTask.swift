import Foundation

extension OldTask {
    /// What the feed of a task says of its work (task 452); nil when no
    /// session took it. [briefs] are the reviews' briefs with their
    /// commits, [closed] when it closed, [path] its folder in the tracker's
    /// history [root].
    static func read(
        entries: [TrackerEntry], briefs: [TrackerBriefIssue], closed: String?, path: String, root: String,
        zone: TimeZone
    ) -> OldTask? {
        func seconds(_ at: String) -> Int? {
            TrackerFormat.moment(at, zone: zone).map { Int($0.timeIntervalSince1970) }
        }
        func line(_ entry: TrackerEntry) -> String {
            String(entry.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix { $0 != "\n" })
        }
        guard
            let started = entries.lazy.filter({ $0.author == "note" && line($0).hasPrefix("taken by ") })
                .compactMap({ seconds($0.at) }).first
        else { return nil }

        var marks: [Mark] = []
        var rounds: [String: Int] = [:]
        for (place, entry) in entries.enumerated() {
            if let result = TrackerFormat.reviewResult(in: entry), !result.corrected {
                rounds[result.stage, default: 0] += 1
                continue
            }
            guard entry.author == "note", let at = seconds(entry.at), at >= started else { continue }
            var mark: Mark?
            let words = line(entry).split(separator: " ")
            if let stage = TrackerDesk.returnedTo(entry.text) {
                mark = Mark(kind: .rework, stage: stage, returned: true, at: at)
            } else if words.count > 6, words[0] == "brief", words[2] == "of", let number = Int(words[1]) {
                let stage = String(words[4])
                mark = Mark(
                    kind: .review, stage: stage, round: rounds[stage, default: 0] + 1, brief: number,
                    commit: briefs.first { $0.number == number }?.commit, at: at)
            }
            guard var mark else { continue }
            mark.documents = documents(entries[...place], at: at, path: path, root: root)
            marks.append(mark)
        }
        if let at = closed.flatMap(seconds) {
            marks.append(Mark(kind: .end, at: at, documents: documents(entries[...], at: at, path: path, root: root)))
        }
        return OldTask(started: started, marks: marks)
    }

    /// The task's documents as the tracker's history had them at [at].
    private static func documents(_ entries: ArraySlice<TrackerEntry>, at: Int, path: String, root: String)
        -> [String: Data]
    {
        let names = TaskDocuments.named(Array(entries))
        guard !names.isEmpty else { return [:] }
        // The entry is written a moment before the commit that keeps it.
        let found = TrackerHistory.run(["rev-list", "-1", "--before=\(at + 2)", "HEAD"], root: root)
        let commit = String(decoding: found.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard found.status == 0, !commit.isEmpty else { return [:] }
        var out: [String: Data] = [:]
        let shown = TrackerHistory.shownAll(root, revision: commit, paths: names.map { path + "/" + $0 })
        for name in names {
            if case let .file(text)? = shown[path + "/" + name] { out[name] = text }
        }
        return out
    }
}
