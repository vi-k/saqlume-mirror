import Foundation

/// A brief the tracker gave for a review (task 388), as a task's header
/// keeps it in `briefs`: `<number>=<stage>:<commit>`, the commit empty in a
/// project without a history of versions.
struct TrackerBriefIssue: Equatable, Sendable {
    let number: Int
    let stage: String
    let commit: String?

    var written: String { "\(number)=\(stage):\(commit ?? "")" }

    init(number: Int, stage: String, commit: String?) {
        self.number = number
        self.stage = stage
        self.commit = commit
    }

    /// One item of `briefs`, or nil when it does not read as one.
    init?(written: String) {
        let parts = written.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, let number = Int(parts[0]), number > 0 else { return nil }
        let rest = parts[1].split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard rest.count == 2, !rest[0].isEmpty else { return nil }
        self.number = number
        stage = String(rest[0])
        commit = rest[1].isEmpty ? nil : String(rest[1])
    }
}

/// A judge's brief the tracker gave (task 389), as a task's header keeps it
/// in `judge_briefs`: `<number>=<the reviewer's brief whose report it
/// judges>`. The numbers are one row with the reviewer's briefs; the stage
/// and the commit are the reviewer's brief's.
struct TrackerJudgeBriefIssue: Equatable, Sendable {
    let number: Int
    /// The number of the reviewer's brief.
    let on: Int

    var written: String { "\(number)=\(on)" }

    init(number: Int, on: Int) {
        self.number = number
        self.on = on
    }

    /// One item of `judge_briefs`, or nil when it does not read as one.
    init?(written: String) {
        let parts = written.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, let number = Int(parts[0]), number > 0, let on = Int(parts[1]), on > 0 else {
            return nil
        }
        self.init(number: number, on: on)
    }
}

/// A document of a stage's gate the reviewer's summary takes, as the
/// task's header keeps it in `accepted_files` (task 388):
/// `<stage>:<name>=<blob>`, and `:auto` after it when the session passed the
/// gate in auto mode and the owner never accepted it (the owner's choice 2A).
/// `blob` is the file's git blob hash when it was accepted, by which the
/// tracker's history gives it back as it was then.
struct TrackerAcceptedFile: Equatable, Sendable {
    let stage: String
    let name: String
    let blob: String
    let byOwner: Bool

    var written: String { "\(stage):\(name)=\(blob)" + (byOwner ? "" : ":auto") }

    init(stage: String, name: String, blob: String, byOwner: Bool) {
        self.stage = stage
        self.name = name
        self.blob = blob
        self.byOwner = byOwner
    }

    init?(written: String) {
        let parts = written.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let place = parts[0].split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard place.count == 2, !place[0].isEmpty, !place[1].isEmpty else { return nil }
        var blob = Substring(parts[1])
        var byOwner = true
        if blob.hasSuffix(":auto") {
            blob = blob.dropLast(":auto".count)
            byOwner = false
        }
        guard !blob.isEmpty, blob.allSatisfy(\.isHexDigit) else { return nil }
        stage = String(place[0])
        name = String(place[1])
        self.blob = String(blob)
        self.byOwner = byOwner
    }
}

extension TrackerDocument {
    /// The main branch's tip when the task first entered the build stage:
    /// where its work began, the base of its review (task 388).
    var start: String? { nonEmpty("start") }

    /// The briefs the tracker gave, in the order given. Items that do not
    /// read are left out.
    var briefs: [TrackerBriefIssue] { keys("briefs").compactMap(TrackerBriefIssue.init(written:)) }

    /// The judge's briefs the tracker gave, in the order given (task 389).
    var judgeBriefs: [TrackerJudgeBriefIssue] {
        keys("judge_briefs").compactMap(TrackerJudgeBriefIssue.init(written:))
    }

    /// The number the next brief of the task takes, a reviewer's or a
    /// judge's: their packages lie side by side in `briefs/`.
    var nextBriefNumber: Int { max(briefs.map(\.number).max() ?? 0, judgeBriefs.map(\.number).max() ?? 0) + 1 }

    /// The documents the session named handing the current gate over.
    var gateFiles: [String] { keys("gate_files") }

    /// The documents of the gates passed, with their blobs when passed.
    var acceptedFiles: [TrackerAcceptedFile] {
        keys("accepted_files").compactMap(TrackerAcceptedFile.init(written:))
    }

    mutating func setBriefs(_ briefs: [TrackerBriefIssue]) {
        setKeys("briefs", briefs.map(\.written))
    }

    mutating func setJudgeBriefs(_ briefs: [TrackerJudgeBriefIssue]) {
        setKeys("judge_briefs", briefs.map(\.written))
    }

    /// Records the documents of `stage` passed now, in place of what it
    /// recorded before for that stage.
    mutating func setAcceptedFiles(_ files: [TrackerAcceptedFile], of stage: String) {
        setKeys(
            "accepted_files",
            (acceptedFiles.filter { $0.stage != stage } + files).map(\.written))
    }
}
