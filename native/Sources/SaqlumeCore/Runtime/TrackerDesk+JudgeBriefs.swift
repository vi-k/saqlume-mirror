import Foundation

/// A judge's brief from the tracker (task 389): the judge of a review's
/// findings gets the reviewer's report as it lies in the task, and not the
/// session's words about it.
extension TrackerDesk {
    /// `judge_brief`: a new brief for the judge of [report], the file of
    /// task [number] the reviewer's report was put into, by the stage's last
    /// reviewer's brief; its package goes into the task's `briefs/<N>/`, the
    /// number one row with the reviewer's, with a note in the feed, and
    /// `lastBrief` says which. The report is held to that brief by its first
    /// line: a report of an earlier one, or of none, is refused, so a judge
    /// never rules on a review of work that has changed since.
    ///
    /// Built again and the same byte for byte as the last judge's brief on
    /// that report, it is that one, and nothing is written, as with
    /// `issueBrief`.
    func issueJudgeBrief(
        number: Int, by caller: TrackerAgent, report: String, workflow: TrackerWorkflowChoice,
        language: AppLanguage.Resolved, expecting: TrackerHeld?
    ) throws -> Bool {
        let place = try briefPlace(number: number, by: caller, workflow: workflow, expecting: expecting)
        let (item, file, _, doc, cycle, stage) = place
        let isDesign = stage.id == Self.designStage
        let name = isDesign ? "design" : "review"
        let named = try gateFiles([report], of: item)[0]
        guard let on = doc.briefs.last(where: { $0.stage == name }) else {
            throw TrackerRefusal.judgeReport(number, named, expected: nil)
        }
        let given = packageFiles(item, on.number)
        guard TrackerBriefPackage.isWhole(given), let manifest = given[TrackerBriefPackage.manifest] else {
            throw TrackerRefusal.writeFailed("the package of brief \(on.number) in the task is not whole")
        }
        let id = TrackerBriefPackage.id(manifest: manifest)
        guard let found = FileManager.default.contents(atPath: absolute(item.folder + "/" + named)),
            TrackerJudgeBrief.fingerprint(ofReport: String(decoding: found, as: UTF8.self)) == id
        else {
            throw TrackerRefusal.judgeReport(
                number, named,
                expected: TrackerBriefIssued(number: on.number, id: id, folder: briefFolder(item, on.number)))
        }

        let about = briefAbout(of: item, doc: doc, cycle: cycle, language: language)
        var other = about.files
        other[TrackerBriefPackage.about] = Data(about.text.utf8)
        other[TrackerJudgeBrief.report] = found
        other[TrackerJudgeBrief.tasks] = Data(TrackerJudgeBrief.tasks(judgeRows(), language: language).utf8)
        for (path, data) in given { other[TrackerJudgeBrief.reviewer + "/" + path] = data }
        var facts = TrackerJudgeBrief.Facts(
            task: number, title: doc.title ?? item.title, stage: name, number: 0, on: on.number,
            hasHistory: on.commit != nil)
        if isDesign {
            // The design as the brief before gave it: what a fix brought in
            // shows against it, as the last round's commit does on review.
            if let before = doc.briefs.last(where: { $0.stage == name && $0.number < on.number }) {
                for (path, data) in packageFiles(item, before.number) where path.hasPrefix("subject/") {
                    other[TrackerJudgeBrief.previous + path.dropFirst("subject".count)] = data
                    facts.hasPrevious = true
                }
            }
        } else {
            // The round whose result named the brief already, when the judge
            // rules on it again; else the one to hand.
            facts.round =
                TrackerFormat.reviewResults(in: doc).last(where: { $0.brief == on.number })?.round
                ?? Self.roundToHand(doc, stage: stage.id)
        }
        func package(_ n: Int) -> TrackerBriefPackage {
            var numbered = facts
            numbered.number = n
            return TrackerBriefPackage(
                brief: { TrackerJudgeBrief.text(numbered, additions: stage.judge, language: language, id: $0) },
                other: other)
        }

        if let last = doc.judgeBriefs.last(where: { $0.on == on.number }) {
            let again = package(last.number)
            if packageFiles(item, last.number) == again.files {
                lastBrief = TrackerBriefIssued(number: last.number, id: again.id, folder: briefFolder(item, last.number))
                // Given again on an entry of the stage since: the feed says
                // so, or the hand-over would be marked as without one.
                guard !Self.judgeBriefSinceEntry(doc, stage: stage.id) else { return false }
                try writing(into: item.folder) {
                    let out = TrackerFormat.appending(
                        entry(note: .judgeBriefGiven(last.number, on: on.number, by: caller.name)), to: try read(file))
                    try commit(out, file: file, folder: item.folder)
                }
                return true
            }
        }
        let n = doc.nextBriefNumber
        let made = package(n)
        try writing(into: item.folder) {
            try writePackage(made, into: briefFolder(item, n))
            let now = try read(file)
            var changed = TrackerFormat.parse(now)
            guard !changed.headerBroken else { throw TrackerRefusal.headerBroken(number) }
            changed.setJudgeBriefs(changed.judgeBriefs + [TrackerJudgeBriefIssue(number: n, on: on.number)])
            let out = TrackerFormat.appending(
                entry(note: .judgeBriefGiven(n, on: on.number, by: caller.name)),
                to: TrackerFormat.replacingHeader(in: now, with: changed))
            try commit(out, file: file, folder: item.folder)
        }
        lastBrief = TrackerBriefIssued(number: n, id: made.id, folder: briefFolder(item, n))
        return true
    }

    /// The tracker's tasks and epics, live and archived, for `tasks.md`:
    /// releases and routines are no place for a finding.
    private func judgeRows() -> [TrackerJudgeBrief.Row] {
        let live = current.items.filter { !$0.isRelease && !$0.isRoutine }.map {
            TrackerJudgeBrief.Row(number: $0.number, isEpic: $0.isEpic, status: $0.status, title: $0.title)
        }
        let archived = (current.archive?.rows ?? []).filter { $0.kind == .task || $0.kind == .epic }.map {
            TrackerJudgeBrief.Row(
                number: $0.number, isEpic: $0.kind == .epic, status: $0.status == .dropped ? .dropped : .done,
                title: $0.title)
        }
        return live + archived
    }

    /// Whether a judge's brief on a report of [stage] was given since the
    /// task last entered it: the note names the reviewer's brief, and that
    /// brief its stage.
    static func judgeBriefSinceEntry(_ doc: TrackerDocument, stage: String) -> Bool {
        let name = stage == designStage ? "design" : "review"
        for entry in doc.entries.reversed() where entry.author == "note" {
            let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let on = judgedBrief(text), doc.briefs.contains(where: { $0.number == on && $0.stage == name }) {
                return true
            }
            if text.hasPrefix("stage \(stage) by ") || returnedTo(text) == stage { return false }
        }
        return false
    }

    /// The reviewer's brief a note `judge brief <n> on brief <r> given to
    /// <name>` names, nil for any other text.
    private static func judgedBrief(_ text: String) -> Int? {
        let words = text.split(separator: " ", maxSplits: 8, omittingEmptySubsequences: false)
        guard words.count >= 9, words[0] == "judge", words[1] == "brief", Int(words[2]) != nil,
            words[3] == "on", words[4] == "brief", words[6] == "given", words[7] == "to"
        else { return nil }
        return Int(words[5])
    }
}
