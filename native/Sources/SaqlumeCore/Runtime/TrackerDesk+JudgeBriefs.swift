import Foundation

/// A judge's brief from the tracker (task 389): the judge of a review's
/// findings gets the reviewer's report as it lies in the task, and not the
/// session's words about it.
extension TrackerDesk {
    /// The brief for the judge of [report], what the reviewer answered to
    /// brief [on] of the stage [place] stands on (task 389); its package goes
    /// into the task's `briefs/<N>/`, the number one row with the reviewer's.
    /// Built again and the same byte for byte as the last one on that brief,
    /// it is that one, as with `makeBrief`.
    func makeJudgeBrief(
        _ place: BriefPlace, on: TrackerBriefIssue, report: String, in repositories: ProjectRepositories,
        language: AppLanguage.Resolved
    ) throws -> BriefMade {
        let (item, _, _, doc, cycle, stage) = place
        let isDesign = stage.id == Self.designStage
        let given = packageFiles(item, on.number)
        guard TrackerBriefPackage.isWhole(given) else {
            throw TrackerRefusal.writeFailed("the package of brief \(on.number) in the task is not whole")
        }

        let about = briefAbout(of: item, doc: doc, cycle: cycle, language: language)
        var other = about.files
        other[TrackerBriefPackage.about] = Data(about.text.utf8)
        other[TrackerJudgeBrief.report] = Data(report.utf8)
        other[TrackerJudgeBrief.tasks] = Data(TrackerJudgeBrief.tasks(judgeRows(), language: language).utf8)
        for (path, data) in given { other[TrackerJudgeBrief.reviewer + "/" + path] = data }
        var facts = TrackerJudgeBrief.Facts(
            task: item.number, title: doc.title ?? item.title, stage: isDesign ? "design" : "review", number: 0,
            on: on.number, hasHistory: on.commit != nil)
        // The commit is all a brief keeps of the repository its work is in.
        if repositories.hasOthers, let home = on.commit.flatMap(repositories.holder), !home.isOwn {
            facts.trackerFolder = project
        }
        if isDesign {
            // The design as the brief before gave it: what a fix brought in
            // shows against it, as the last round's commit does on review.
            if let before = doc.briefs.last(where: { $0.stage == on.stage && $0.number < on.number }) {
                for (path, data) in packageFiles(item, before.number) where path.hasPrefix("subject/") {
                    other[TrackerJudgeBrief.previous + path.dropFirst("subject".count)] = data
                    facts.hasPrevious = true
                }
            }
        } else {
            facts.round = Self.roundToHand(doc, stage: stage.id)
        }
        return try made(doc.judgeBriefs.last { $0.on == on.number }?.number, of: item, doc, commit: on.commit) { n in
            var numbered = facts
            numbered.number = n
            return TrackerBriefPackage(
                brief: { TrackerJudgeBrief.text(numbered, additions: stage.judge, language: language, id: $0) },
                other: other)
        }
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

    /// Whether a session was given a judge's brief on a report of [stage]
    /// since the task last entered it: the note names the reviewer's brief,
    /// and that brief its stage. The app's own do not count.
    static func judgeBriefSinceEntry(_ doc: TrackerDocument, stage: String) -> Bool {
        let name = stage == designStage ? "design" : "review"
        return sinceEntry(doc, stage: stage).contains { entry in
            let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard entry.author == "note", !text.hasSuffix(" given to \(app)"), let on = judgedBrief(text) else {
                return false
            }
            return doc.briefs.contains { $0.number == on && $0.stage == name }
        }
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
