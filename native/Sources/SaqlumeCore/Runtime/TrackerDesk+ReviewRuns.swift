import Foundation

/// What `start_review` begins with: what the session says, and what the
/// desk of reviews decided of it.
struct ReviewStart: Equatable, Sendable {
    /// The working copy whose commit is reviewed.
    var folder: String
    /// The task's session named that copy for its work.
    var isNamed = false
    /// The design's files, on design.
    var files: [String]? = nil
    /// How the approach changed, for a second review of one design.
    var reason: String? = nil
    /// The owner's words that let it go past where it stands.
    var quote: String? = nil
    /// The id of the first program's run.
    var id: String
    /// Who reviews, and who judges when it goes on from the judge.
    var reviewer: ReviewStep
    var judge: ReviewStep
}

/// What happened to a review the app runs.
enum ReviewRunChange: Equatable, Sendable {
    /// The agent fell or never started: who goes now, under run [id].
    /// [again] is the same one once more.
    case next(ReviewStep, id: String, again: Bool = false)
    /// The step begins anew after a wait or a stop.
    case anew(ReviewStep, id: String, byOwner: Bool)
    case stopped
    /// The reviewer's report; with findings in it, who judges them.
    case reviewed(String, judge: ReviewStep, id: String)
    /// The judge's report. [author] is the model that did the work.
    case judged(String, author: String? = nil)
    /// The session heard what the run says.
    case told
    /// The session is at rest and the words do not reach it.
    case unheard

    /// For the tracker's history.
    var summary: String {
        switch self {
        case .next(.run, _, let again): again ? "the agent started again" : "an agent started"
        case .next(.wait, _, _), .anew(.wait, _, _): "nobody to start"
        case .anew: "started again"
        case .stopped: "stopped by the owner"
        case .reviewed: "the reviewer's report"
        case .judged: "the judge's report"
        case .told: "the session heard"
        case .unheard: "the session does not hear"
        }
    }
}

/// A review the app runs, with what its program needs.
struct ReviewWork: Equatable, Sendable {
    let number: Int
    let run: ReviewRun
    /// The brief of the step under way, the reviewer's or the judge's.
    let brief: TrackerBriefIssued
    /// The commit reviewed; nil in a project without a history.
    let commit: String?
    /// The numbers of the reviewer's findings, for the judge's report.
    var findings: [Int] = []
    /// The task's holder, `<vendor> <id>`: its login is claude's.
    var holder: String? = nil
}

/// Reviews the app runs itself (task 390): who goes, what they brought and
/// the result of the round, written by the app and not by the session whose
/// work it is.
extension TrackerDesk {
    /// Whom the feed names where the app writes.
    static let app = "Saqlume"
    /// The app as it puts a file of its own: no session, it holds nothing.
    static let appAgent = TrackerAgent(holder: "", author: app)

    // MARK: Beginning

    /// `start_review` of session [caller] on task [number]: the round begins
    /// as a step onto the stage begins it, with its limits and the owner's
    /// "continue", the reviewer's brief is given and `review_run` says who
    /// goes. One that waits or was stopped goes on only on the owner's words
    /// since, [ReviewStart.quote]: from the judge when the brief is still
    /// the same, for the reviewer's report lies in the task.
    ///
    /// The rounds of a design are counted here: the first goes, the second
    /// says how the approach changed, the third on the owner's words.
    func startReview(
        number: Int, by caller: TrackerAgent, _ start: ReviewStart, workflow: TrackerWorkflowChoice,
        language: AppLanguage.Resolved, expecting: TrackerHeld?
    ) throws -> Bool {
        let before = try briefPlace(number: number, by: caller, workflow: workflow, expecting: expecting)
        let key = before.stage.id
        let isDesign = key == Self.designStage
        // One of another stage held too: a review of the design would write
        // over the owner's stop of the code's (round 3, finding 2).
        let held = before.doc.reviewRun.flatMap { $0.stage == key && $0.phase != .judged || $0.isHeld ? $0 : nil }
        if let held, held.goes { throw TrackerRefusal.reviewGoing(number, held) }

        var notes: [TrackerNote] = []
        let handed = isDesign ? Self.resultsSinceEntry(before.doc, stage: key).count : 0
        if held != nil || handed > 1 {
            let place = before.doc.entries.lastIndex {
                held == nil ? Self.isResult($0, of: key) : Self.isReviewHeld($0)
            }
            guard let said = Self.quoted(start.quote, in: ownersSaid(after: place, in: before.item, before.doc)) else {
                throw held.map { TrackerRefusal.reviewHeld(number, $0, zone: writingZone) }
                    ?? TrackerRefusal.designRound(number, handed: handed)
            }
            notes.append(.reviewAsked(by: caller.name, said: said))
        } else if handed == 1 {
            guard let reason = start.reason.map(Self.oneLine), !reason.isEmpty else {
                throw TrackerRefusal.designRound(number, handed: handed)
            }
            notes.append(.reviewAsked(by: caller.name, reason: reason))
        }
        var subject: [String] = []
        if isDesign {
            guard let files = start.files, !files.isEmpty else { throw TrackerRefusal.briefFiles(number) }
            subject = try gateFiles(files, of: before.item)
        }
        let repositories = ProjectRepositories(project: project, choice: workflow)
        let facts = try copyFacts(
            start.folder, task: number, in: repositories, isDesign: isDesign && !start.isNamed)

        func enter() throws -> BriefPlace {
            _ = try agentStage(
                number: number, by: caller, stage: key, skip: nil, workflow: workflow, expecting: expecting)
            return try briefPlace(number: number, by: caller, workflow: workflow, expecting: expecting)
        }
        var place = try enter()
        // The owner's word at a call goes on with the work alone: the round
        // asked for here begins with the next step.
        if place.stage.limits.findings, !Self.roundIsOpen(place.doc, stage: key) { place = try enter() }

        var changed = place.doc
        var run: ReviewRun
        if let held, held.stage == key, held.step == .judge, isSameWork(held, commit: facts.commit, subject: subject, at: place) {
            run = held
            put(start.judge, anew: true, id: start.id, into: &run, notes: &notes)
        } else {
            let made = try makeBrief(
                place, facts: facts, subject: subject, in: repositories, language: language)
            if made.isNew {
                let stage = isDesign ? "design" : "review"
                changed.setBriefs(
                    changed.briefs + [
                        TrackerBriefIssue(number: made.issued.number, stage: stage, commit: made.commit)
                    ])
                notes.append(.briefGiven(made.issued.number, stage: stage, by: Self.app))
            }
            run = ReviewRun(
                id: start.id, phase: .reviewer, step: .reviewer, stage: key, brief: made.issued.number, since: clock())
            put(start.reviewer, anew: true, id: start.id, into: &run, notes: &notes)
            lastBrief = made.issued
        }
        // The answer to the call says that nobody is there to start.
        run.told = run.phase == .waiting
        changed.setReviewRun(run, zone: writingZone)
        try write(changed, notes, of: place.item, file: place.file, text: place.text)
        return true
    }

    /// Whether a round of [stage] is begun with no result, a task from
    /// before results with its round under way too.
    static func roundIsOpen(_ doc: TrackerDocument, stage: String) -> Bool {
        let begun = TrackerStageLimits.rounds(doc.stageCounts[stage], onIt: doc.stage == stage)
        return begun > doc.stageCounts[stage]?.reviewed ?? max(begun - 1, 0)
    }

    /// Whether what [run]'s reviewer read is what would be reviewed now, so
    /// that its report still stands: the same commit and, on design, the
    /// same documents. The brief itself is another whenever the owner said
    /// something, for the summary of the task has their words. Without a
    /// history of versions the work of a review cannot be told the same.
    private func isSameWork(
        _ run: ReviewRun, commit: String?, subject: [String], at place: BriefPlace
    ) -> Bool {
        guard run.judgeBrief != nil, let given = place.doc.briefs.first(where: { $0.number == run.brief }),
            given.commit == commit, commit != nil || !subject.isEmpty
        else { return false }
        let package = packageFiles(place.item, run.brief).filter { $0.key.hasPrefix("subject/") }
        return Set(package.keys) == Set(subject.map { "subject/" + $0 })
            && subject.allSatisfy {
                FileManager.default.contents(atPath: absolute(place.item.folder + "/" + $0)) == package["subject/" + $0]
            }
    }

    /// Writes [next] into [run] with its notes; [anew] when the step begins
    /// with nobody out. A wait has no program of its own and keeps the id of
    /// the last one, whose log says why nobody is left (codex review of task
    /// 390, round 1, finding 14).
    private func put(
        _ next: ReviewStep, anew: Bool, again: Bool = false, id: String, into run: inout ReviewRun,
        notes: inout [TrackerNote]
    ) {
        let known = anew ? [] : run.out
        func say(_ out: [ReviewOut]) {
            for one in out where !known.contains(where: { $0.agent == one.agent && $0.why == one.why }) {
                notes.append(.reviewOut(run.step, one, zone: writingZone))
            }
        }
        if case .run = next { run.id = id }
        run.since = clock()
        run.told = false
        run.unheard = false
        run.again = again
        switch next {
        case .run(let agent, let out):
            say(out)
            run.phase = run.step == .judge ? .judge : .reviewer
            run.agent = agent
            run.until = nil
            run.out = out
            let brief = run.step == .judge ? run.judgeBrief ?? run.brief : run.brief
            notes.append(.reviewGoes(run.step, agent, brief: brief, again: again))
        case .wait(let until, let out):
            say(out)
            run.phase = .waiting
            run.agent = nil
            run.until = until
            run.out = out
            notes.append(.reviewWaits(run.step, until: until, zone: writingZone))
        }
    }

    private func write(
        _ doc: TrackerDocument, _ notes: [TrackerNote], of item: TrackerItem, file: String, text: String
    ) throws {
        var out = TrackerFormat.replacingHeader(in: text, with: doc)
        for note in notes { out = TrackerFormat.appending(entry(note: note), to: out) }
        try commit(out, file: file, folder: item.folder)
    }

    // MARK: Going

    /// What happened to run [id] of task [number]'s review. One that is no
    /// longer the task's — stopped, left behind with its stage, closed — is
    /// `stageStale`, and nothing is written.
    func changeReview(
        number: Int, run id: String, _ change: ReviewRunChange, workflow: TrackerWorkflowChoice,
        language: AppLanguage.Resolved
    ) throws -> Bool {
        let item = try item(number)
        let (file, text, doc) = try readHeader(of: item)
        guard var run = doc.liveReviewRun, run.id == id else { throw TrackerRefusal.stageStale(number) }
        var changed = doc
        var notes: [TrackerNote] = []
        switch change {
        case .next(let step, let next, let again):
            guard run.goes else { throw TrackerRefusal.stageStale(number) }
            put(step, anew: false, again: again, id: next, into: &run, notes: &notes)
        case .anew(let step, let next, let byOwner):
            guard run.phase == .waiting || run.phase == .stopped else { throw TrackerRefusal.stageStale(number) }
            if byOwner { notes.append(.reviewAsked(by: nil)) }
            put(step, anew: true, id: next, into: &run, notes: &notes)
        case .stopped:
            guard run.goes || run.phase == .waiting else { throw TrackerRefusal.stageStale(number) }
            run.phase = .stopped
            run.agent = nil
            run.until = nil
            run.told = false
            run.unheard = false
            run.since = clock()
            run.out = []
            notes.append(.reviewStopped)
        case .told:
            switch run.phase {
            case .judged:
                changed.setReviewRun(nil, zone: writingZone)
                try write(changed, [], of: item, file: file, text: text)
                return true
            case .waiting, .stopped:
                guard !run.told else { return false }
                run.told = true
                run.unheard = false
            case .reviewer, .judge: return false
            }
        case .unheard:
            guard !run.goes, !run.told, !run.unheard else { return false }
            run.unheard = true
        case .reviewed(let report, let judge, let next):
            guard run.phase == .reviewer, let agent = run.agent else { throw TrackerRefusal.stageStale(number) }
            return try takeReport(report, of: item, run, by: agent, judge: judge, id: next, workflow, language)
        case .judged(let report, let author):
            guard run.phase == .judge, let judge = run.agent else { throw TrackerRefusal.stageStale(number) }
            return try takeJudgement(report, of: item, run, by: judge, author: author, workflow, language)
        }
        changed.setReviewRun(run, zone: writingZone)
        try write(changed, notes, of: item, file: file, text: text)
        return true
    }

    /// The review of task [number] under way or held, with what its program
    /// needs; nil with none.
    func reviewWork(_ number: Int) throws -> ReviewWork? {
        let item = try item(number)
        let doc = try readHeader(of: item).doc
        guard let run = doc.liveReviewRun else { return nil }
        let n = run.step == .judge ? run.judgeBrief ?? run.brief : run.brief
        let package = packageFiles(item, n)
        guard TrackerBriefPackage.isWhole(package), let manifest = package[TrackerBriefPackage.manifest] else {
            throw TrackerRefusal.writeFailed("the package of brief \(n) in the task is not whole")
        }
        return ReviewWork(
            number: number, run: run,
            brief: TrackerBriefIssued(
                number: n, id: TrackerBriefPackage.id(manifest: manifest), folder: briefFolder(item, n)),
            commit: doc.briefs.first { $0.number == run.brief }?.commit.flatMap { $0.isEmpty ? nil : $0 },
            findings: n == run.brief ? [] : headlines(of: item, run).map(\.finding), holder: doc.session)
    }

    /// The reviewer's findings as the judge got them.
    private func headlines(of item: TrackerItem, _ run: ReviewRun) -> [ReviewHeadline] {
        guard let judge = run.judgeBrief,
            let report = packageFiles(item, judge)[TrackerJudgeBrief.report],
            let manifest = packageFiles(item, run.brief)[TrackerBriefPackage.manifest]
        else { return [] }
        return (try? ReviewReports.reviewer(
            String(decoding: report, as: UTF8.self), id: TrackerBriefPackage.id(manifest: manifest)
        ).get()) ?? []
    }

    // MARK: The reports

    /// The reviewer's report goes into the task as it came; one with no
    /// findings is the round's result at once, for there is nothing to
    /// judge, any other goes to the judge by a brief of its own.
    private func takeReport(
        _ report: String, of item: TrackerItem, _ going: ReviewRun, by reviewer: ReviewAgent, judge: ReviewStep,
        id: String, _ workflow: TrackerWorkflowChoice, _ language: AppLanguage.Resolved
    ) throws -> Bool {
        guard let manifest = packageFiles(item, going.brief)[TrackerBriefPackage.manifest] else {
            throw TrackerRefusal.writeFailed("the package of brief \(going.brief) in the task is not whole")
        }
        let found = try ReviewReports.reviewer(report, id: TrackerBriefPackage.id(manifest: manifest)).get()
        try putReport("review-\(going.brief)", report, of: item)
        let read = try readHeader(of: item)
        let place = try reviewed(at: (item, read.file, read.text, read.doc), in: workflow)
        var run = going
        run.reviewer = reviewer
        run.found = found.count
        guard !found.isEmpty else {
            return try writeResult([], bar: [], of: place, run, judge: nil, author: nil, language)
        }
        guard let on = place.doc.briefs.first(where: { $0.number == run.brief }) else {
            throw TrackerRefusal.stageStale(item.number)
        }
        var notes: [TrackerNote] = []
        var changed = place.doc
        let made = try makeJudgeBrief(
            place, on: on, report: report, in: ProjectRepositories(project: project, choice: workflow),
            language: language)
        if made.isNew {
            changed.setJudgeBriefs(
                changed.judgeBriefs + [TrackerJudgeBriefIssue(number: made.issued.number, on: on.number)])
            notes.append(.judgeBriefGiven(made.issued.number, on: on.number, by: Self.app))
        }
        run.step = .judge
        run.judgeBrief = made.issued.number
        put(judge, anew: true, id: id, into: &run, notes: &notes)
        changed.setReviewRun(run, zone: writingZone)
        try write(changed, notes, of: item, file: place.file, text: place.text)
        lastBrief = made.issued
        return true
    }

    /// The judge's report goes into the task, and what it says of every
    /// finding is the round's result.
    private func takeJudgement(
        _ report: String, of item: TrackerItem, _ run: ReviewRun, by judge: ReviewAgent, author: String?,
        _ workflow: TrackerWorkflowChoice, _ language: AppLanguage.Resolved
    ) throws -> Bool {
        guard let brief = run.judgeBrief, let manifest = packageFiles(item, brief)[TrackerBriefPackage.manifest]
        else { throw TrackerRefusal.writeFailed("the judge's package in the task is not whole") }
        let found = headlines(of: item, run)
        let judged = try ReviewReports.judge(
            report, id: TrackerBriefPackage.id(manifest: manifest), findings: found.map(\.finding)
        ).get()
        try putReport("judge-\(brief)", report, of: item)
        let read = try readHeader(of: item)
        let place = try reviewed(at: (item, read.file, read.text, read.doc), in: workflow)
        let findings = zip(found, judged.rows).enumerated().map { place, pair in
            let (headline, row) = pair
            return TrackerFinding(
                title: headline.title, verdict: row.verdict, rule: row.rule, fate: row.fate,
                severity: row.verdict == .defect ? row.severity : nil, fromFix: row.fromFix,
                number: headline.finding == place + 1 ? nil : headline.finding, task: row.task, reason: row.reason,
                ask: row.ask.flatMap { ask in row.severity.map { TrackerFindingAsk(text: ask, severity: $0) } })
        }
        return try writeResult(
            findings, bar: judged.bar, of: place, run, judge: judge, author: author, language)
    }

    /// A report as it came, under [name] or, when another lies there, with
    /// `-2`, `-3`: the same one again, after a write cut short, is that one.
    private func putReport(_ name: String, _ report: String, of item: TrackerItem) throws {
        let listed = try readHeader(of: item).doc.agentFiles
        var file = name + ".md"
        var n = 2
        while let there = FileManager.default.contents(atPath: absolute(item.folder + "/" + file)) {
            if there == Data(report.utf8), listed.contains(file) { return }
            file = "\(name)-\(n).md"
            n += 1
        }
        try putFile(
            number: item.number, by: Self.appAgent, name: file, source: .text(report))
    }

    // MARK: The result

    /// Writes the result of the round [run] reviewed: the round is closed,
    /// the note is the app's, and the session has yet to hear of it. A class
    /// of cases the bar is silent about is asked of the owner, beside it.
    private func writeResult(
        _ given: [TrackerFinding], bar: [String], of place: BriefPlace, _ going: ReviewRun, judge: ReviewAgent?,
        author: String?, _ language: AppLanguage.Resolved
    ) throws -> Bool {
        let (item, file, text, doc, cycle, stage) = place
        var changed = doc
        var counts = doc.stageCounts
        let round: Int
        if stage.limits.findings {
            round = Self.roundToHand(doc, stage: stage.id)
            counts[stage.id, default: .zero].rounds = round
            counts[stage.id, default: .zero].reviewed = round
        } else {
            round = Self.resultsSinceEntry(doc, stage: stage.id).count + 1
        }
        var findings = given
        var asked: [TrackerNote] = []
        var states = doc.offers
        for index in findings.indices {
            guard var ask = findings[index].ask else { continue }
            let number = max(Self.nextOffer(in: doc), (states.keys.max() ?? 0) + 1)
            ask.question = number
            findings[index].ask = ask
            states[number] = .may
            let words = BarQuestion(ru: language == .ru)
            asked.append(
                .question(
                    TrackerQuestion(
                        number: number, title: words.title(ask.text), text: words.text(findings[index].title),
                        by: Self.app,
                        options: words.options(ask.severity), recommended: findings[index].verdict == .defect ? 1 : 2,
                        reason: findings[index].reason, verdict: words.verdict)))
        }
        if !asked.isEmpty { changed.setOffers(states) }
        let reviewer = going.reviewer
        let result = TrackerReviewResult(
            round: round, stage: stage.id, by: Self.app, reviewer: reviewer?.vendor.rawValue ?? "unknown",
            models: TrackerReviewModels(
                reviewer: reviewer?.model ?? "unknown", effort: reviewer?.effort,
                judge: judge.map { $0.model ?? $0.vendor.rawValue }, author: author),
            bar: bar, findings: findings, brief: going.brief, judgeBrief: judge == nil ? nil : going.judgeBrief)
        foldClock(item.number, into: &counts)
        changed.setStageCounts(counts, order: cycle.order)
        var run = going
        run.phase = .judged
        run.step = .judge
        run.agent = nil
        run.out = []
        run.again = false
        run.told = false
        run.since = clock()
        changed.setReviewRun(run, zone: writingZone)
        try write(changed, [.review(result)] + asked, of: item, file: file, text: text)
        return true
    }

    /// What the owner is asked of a class of cases the bar is silent about.
    private struct BarQuestion {
        let ru: Bool

        func title(_ ask: String) -> String {
            let ask = ask.trimmingCharacters(in: CharacterSet(charactersIn: " .?!…"))
            return ru ? "Считать ли дефектом, \(ask)?" : "Is it a defect \(ask)?"
        }

        func text(_ finding: String) -> String {
            ru
                ? "Планка находок об этом молчит. Случай нашёлся в ревью: \(finding)"
                : "The bar of findings says nothing of it. The review found such a case: \(finding)"
        }

        var verdict: String {
            ru ? "Планка молчит, решать владельцу; задача ответа не ждёт."
                : "The bar is silent, and it is the owner's to say; the task does not wait for it."
        }

        func options(_ severity: TrackerFindingSeverity) -> [String] {
            let word =
                switch severity {
                case .critical: ru ? "критичный" : "critical"
                case .important: ru ? "важный" : "important"
                case .minor: ru ? "мелкий" : "minor"
                }
            return ru ? ["Дефект, \(word)", "Не дефект"] : ["A defect, \(word)", "Not a defect"]
        }
    }

    // MARK: After the result

    /// The owner's press under a question on the bar: the finding is what
    /// they say it is, and the result of its round is corrected by it, in
    /// the same write as the answer. Nil when [offer] is no such question.
    func corrected(
        _ doc: TrackerDocument, question offer: Int, isDefect: Bool
    ) -> TrackerReviewResult? {
        for result in TrackerFormat.reviewResults(in: doc).reversed() {
            guard let place = result.findings.firstIndex(where: { $0.ask?.question == offer }) else { continue }
            var corrected = result
            corrected.corrected = true
            corrected.by = Self.app
            corrected.findings[place].verdict = isDefect ? .defect : .notDefect
            corrected.findings[place].severity = isDefect ? corrected.findings[place].ask?.severity : nil
            corrected.findings[place].fate = isDefect ? .fix : .none
            corrected.findings[place].rule = nil
            corrected.findings[place].judge = nil
            corrected.findings[place].judgeTask = nil
            corrected.findings[place].why = nil
            corrected.findings[place].byOwner = true
            return corrected
        }
        return nil
    }

    /// Whether question [offer] is one on the bar, the app's own: the owner
    /// alone answers it, and by its options.
    static func isOnTheBar(_ offer: Int, _ doc: TrackerDocument) -> Bool {
        TrackerFormat.reviewResults(in: doc).contains { $0.findings.contains { $0.ask?.question == offer } }
    }

    /// The last result of round [round] with what the session does with its
    /// findings otherwise than the judge advised ([fates]).
    func corrected(
        _ doc: TrackerDocument, round: Int, _ fates: [TrackerFateGiven], of number: Int, by name: String
    ) throws -> TrackerReviewResult {
        let results = TrackerFormat.reviewResults(in: doc)
        let ofRound = results.filter { $0.round == round }
        guard var result = ofRound.last(where: { $0.stage == doc.stage }) ?? ofRound.last else {
            throw TrackerRefusal.noRound(number, last: results.last?.round ?? 0)
        }
        func bad(_ place: Int, _ field: String, _ why: String) -> TrackerRefusal {
            .badReview("fates[\(place)].\(field)", why)
        }
        for (place, given) in fates.enumerated() {
            guard let index = result.place(of: given.finding) else {
                throw bad(place, "finding", "names no finding of round \(round)")
            }
            let reason = Self.oneLine(given.reason)
            guard !reason.isEmpty else { throw bad(place, "reason", "is empty: say why") }
            guard reason.count <= TrackerReviewPost.longestReason else {
                throw bad(place, "reason", "is longer than \(TrackerReviewPost.longestReason) characters")
            }
            if given.fate == .task {
                guard let task = given.task else { throw bad(place, "task", "is missing: the task that covers it") }
                guard current.item(task) != nil || current.archive?.row(task) != nil else {
                    throw bad(place, "task", "names no task of this tracker")
                }
            } else if given.task != nil {
                throw bad(place, "task", "goes with the fate task only")
            }
            var finding = result.findings[index]
            // What the owner said of it is no advice of the judge's.
            let advice = finding.byOwner ? finding.judge : finding.judge ?? finding.fate
            let advised = finding.byOwner || finding.judge != nil ? finding.judgeTask : finding.task
            finding.fate = given.fate
            finding.task = given.task
            // Another task is another advice too (round 2, finding 4).
            let same = advice == given.fate && (advice != .task || advised == given.task)
            finding.judge = same ? nil : advice
            finding.judgeTask = same || advice != .task ? nil : advised
            finding.why = reason
            result.findings[index] = finding
        }
        result.corrected = true
        result.by = name
        return result
    }

    /// The results of [stage] handed since the task last entered it, a
    /// corrected one once.
    static func resultsSinceEntry(_ doc: TrackerDocument, stage: String) -> [TrackerReviewResult] {
        sinceEntry(doc, stage: stage).compactMap(TrackerFormat.reviewResult(in:))
            .filter { $0.stage == stage && !$0.corrected }
    }

    private static func isResult(_ entry: TrackerEntry, of stage: String) -> Bool {
        TrackerFormat.reviewResult(in: entry)?.stage == stage
    }

    /// Whether [entry] says that the review waits, or that the owner stopped
    /// it.
    private static func isReviewHeld(_ entry: TrackerEntry) -> Bool {
        guard entry.author == "note" else { return false }
        let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.hasPrefix(TrackerNote.reviewWaitsPrefix) || text == TrackerNote.reviewStoppedText
    }

    /// Whether the design of [doc] was reviewed since the task entered the
    /// stage: the app wrote a result, or, of a task under way when it began
    /// to, a session was given both briefs.
    static func designReviewed(_ doc: TrackerDocument) -> Bool {
        !resultsSinceEntry(doc, stage: designStage).isEmpty
            || (briefSinceEntry(doc, stage: designStage) && judgeBriefSinceEntry(doc, stage: designStage))
    }

    /// The findings of [stage] whose fate is an offer to the owner, with no
    /// offer made yet: their round and numbers, nil with none, those of the
    /// last round first.
    static func findingsToOffer(
        _ doc: TrackerDocument, stage: String, cycle: TrackerCycle?
    ) -> (round: Int, findings: [Int])? {
        guard let first = unoffered(doc, stage: stage, cycle: cycle).first else { return nil }
        return (first.round, first.findings.map(\.number))
    }

    /// The rounds of [stage] with findings to offer and no offer made, the
    /// last round first: those since the task last went past the stage in
    /// [cycle], for a step back and a new entry leave them owed (codex
    /// review of task 390, round 1, finding 7); every one with no cycle.
    ///
    /// An offer counts for the finding it names alone: one that names none
    /// is of another thing (round 2, finding 3), but for a session whose
    /// tools have no field for it, whose offer takes one as it is made
    /// (`firstOwed`).
    private static func unoffered(
        _ doc: TrackerDocument, stage: String, cycle: TrackerCycle?
    ) -> [(round: Int, findings: [TrackerOfferFinding])] {
        let passed = cycle.flatMap { cycle in
            cycle.index(of: stage).map { lastPassed(doc, $0, cycle: cycle) }
        } ?? -1
        // The whole feed, then those since: a correction stands in for its own
        // round, which may be of before (round 2, finding 1).
        var results: [(place: Int, result: TrackerReviewResult)] = []
        for index in doc.entries.indices {
            guard let result = TrackerFormat.reviewResult(in: doc.entries[index]), result.stage == stage else { continue }
            if result.corrected, let place = TrackerFormat.corrects(result, in: results.map(\.result)) {
                results[place].result = result
            } else {
                results.append((index, result))
            }
        }
        let offers = doc.entries.compactMap { TrackerFormat.offer(in: $0)?.finding }
        var owed: [(round: Int, findings: [TrackerOfferFinding])] = []
        for (place, result) in results.reversed() where place > passed {
            // A result with no brief is a session's, from before task 390.
            guard let brief = result.brief else { continue }
            var findings: [TrackerOfferFinding] = []
            for index in result.findings.indices
            where result.findings[index].fate == .offer && result.findings[index].reason != nil {
                let finding = TrackerOfferFinding(brief: brief, number: result.number(at: index))
                if !offers.contains(finding) { findings.append(finding) }
            }
            if !findings.isEmpty { owed.append((result.round, findings)) }
        }
        return owed
    }

    /// The finding an offer is of that a session whose tools cannot name one
    /// makes: the first owed on its stage, nil with none.
    static func firstOwed(_ doc: TrackerDocument) -> TrackerOfferFinding? {
        doc.stage.flatMap { unoffered(doc, stage: $0, cycle: nil).first?.findings.first }
    }

    /// Finding [number] as an offer names it: of the last round that has it
    /// to offer still, as `findingsToOffer` asks for it, else of the task's
    /// last result on its stage (codex review of task 390, round 1,
    /// finding 6).
    static func offered(_ number: Int, _ doc: TrackerDocument, of task: Int) throws -> TrackerOfferFinding {
        if let stage = doc.stage,
            let owed = unoffered(doc, stage: stage, cycle: nil).lazy.flatMap(\.findings).first(where: { $0.number == number })
        {
            return owed
        }
        let results = TrackerFormat.reviewResults(in: doc)
        guard let result = results.last(where: { $0.stage == doc.stage }) ?? results.last, let brief = result.brief,
            result.place(of: number) != nil
        else { throw TrackerRefusal.noFinding(task, number) }
        return TrackerOfferFinding(brief: brief, number: number)
    }

    /// The place in [doc]'s feed of the note that began the last round of
    /// [stage]: the step onto it, the round's own, or the owner's return;
    /// -1 with none.
    static func roundBegan(_ doc: TrackerDocument, stage: String) -> Int {
        let entered = sinceEntry(doc, stage: stage).startIndex - 1
        let round = doc.entries.lastIndex { entry in
            entry.author == "note" && entry.text.hasPrefix("round ") && entry.text.contains(" of stage \(stage) by ")
        }
        return max(entered, round ?? -1)
    }

    /// The files of the task Saqlume put there itself, the reports of its
    /// reviews, as [doc]'s feed says.
    static func filesOfTheApp(_ doc: TrackerDocument) -> Set<String> {
        Set(doc.entries.compactMap { entry in
            guard entry.author == "note" else { return nil }
            return between("file ", " by \(app)", in: entry.text.trimmingCharacters(in: .whitespacesAndNewlines))
        })
    }

    private static func between(_ head: String, _ tail: String, in text: String) -> String? {
        guard text.hasPrefix(head), text.hasSuffix(tail), text.count > head.count + tail.count else { return nil }
        return String(text.dropFirst(head.count).dropLast(tail.count))
    }
}

extension TrackerDocument {
    /// The review the app runs while the task is at it: not one left behind
    /// with its stage, nor of a task closed, deferred or waiting on others.
    var liveReviewRun: ReviewRun? {
        guard let run = reviewRun, run.stage == stage else { return nil }
        switch status {
        case .done?, .dropped?, .deferred?, .waiting?, .returned?: return nil
        default: return run
        }
    }

    mutating func dropReviewRun() { header.removeAll { $0.key == "review_run" } }

    /// The same for a change a session makes: a review the owner stopped,
    /// or one that waits for nobody to review, stays so, or it would begin
    /// anew with no word of theirs once the task is back (codex review of
    /// task 390, round 2, finding 2; round 3, finding 3).
    mutating func leaveReviewRun() {
        if reviewRun?.isHeld != true { dropReviewRun() }
    }
}

/// A finding an offer is of (task 390): by the reviewer's brief, the one
/// number of its round a task has once, and its number in the report.
struct TrackerOfferFinding: Equatable, Sendable {
    let brief: Int
    let number: Int

    var written: String { "\(brief).\(number)" }

    init(brief: Int, number: Int) {
        self.brief = brief
        self.number = number
    }

    init?(written: some StringProtocol) {
        let sides = written.split(separator: ".", omittingEmptySubsequences: false).compactMap { Int($0) }
        guard sides.count == 2, sides.allSatisfy({ $0 > 0 }) else { return nil }
        self.init(brief: sides[0], number: sides[1])
    }
}

/// What a session does with a finding otherwise than the judge advised.
struct TrackerFateGiven: Equatable, Sendable {
    var finding: Int
    var fate: TrackerFindingFate
    var task: Int? = nil
    var reason: String
}

/// What the session whose work a review is hears of it (task 390): the
/// result, a wait nobody ends by itself, or the owner's stop.
struct ReviewTelling: Equatable, Sendable {
    let number: Int
    /// The run it is of: once told, the header's run of this id says so.
    let run: String
    let phase: ReviewRun.Phase
    /// The holder as the header writes it, `<vendor> <id>`; nil for none.
    let holder: String?
    let process: ProcessIdentity?
    let text: String
}

extension TrackerDesk {
    /// What task [number]'s holder is to hear of its review now: the result
    /// of the round, a wait or a stop it was not told of; nil with nothing
    /// to tell.
    func reviewTelling(_ number: Int, zone: TimeZone) throws -> ReviewTelling? {
        let item = try item(number)
        let doc = try readHeader(of: item).doc
        guard let run = doc.reviewRun, doc.stage == run.stage else { return nil }
        let text: String
        switch run.phase {
        case .judged:
            text = Self.judgedWords(number, run, doc)
        case .waiting where !run.told:
            text = Self.waitWords(number, run, zone: zone)
        case .stopped where !run.told:
            text = "Saqlume: the owner stopped the review of task \(number). Saqlume starts it again on the "
                + "owner's word, or start_review {task: \(number), folder, quote} with their words."
        default:
            return nil
        }
        return ReviewTelling(
            number: number, run: run.id, phase: run.phase, holder: doc.session, process: doc.sessionProcess,
            text: text)
    }

    private static func judgedWords(_ number: Int, _ run: ReviewRun, _ doc: TrackerDocument) -> String {
        let result = doc.entries.reversed().lazy.compactMap(TrackerFormat.reviewResult(in:))
            .first { $0.stage == run.stage && !$0.corrected }
        let round = result.map { ", round \($0.round) of stage \(run.stage)," } ?? ""
        var counts: [String] = []
        let findings = result?.findings ?? []
        for severity in TrackerFindingSeverity.allCases {
            let count = findings.filter { $0.verdict == .defect && $0.severity == severity }.count
            if count > 0 { counts.append("\(count) \(severity.word)") }
        }
        let unrated = findings.filter { $0.verdict == .defect && $0.severity == nil }.count
        if unrated > 0 { counts.append("\(unrated) without a severity") }
        let none = findings.count - findings.filter { $0.verdict == .defect }.count
        let said = findings.isEmpty
            ? "no findings"
            : (counts.isEmpty ? "no defects" : "defects " + counts.joined(separator: ", "))
                + (none > 0 ? "; not defects \(none)" : "")
        let files = doc.agentFiles.filter { name in
            name.hasPrefix("review-\(run.brief)") || run.judgeBrief.map { name.hasPrefix("judge-\($0)") } == true
        }
        let reports = files.isEmpty ? "" : " The reports are \(files.joined(separator: " and ")) in the task."
        return "Saqlume: the review of task \(number)\(round) is judged: \(said).\(reports) Read the result in the "
            + "task's feed (describe_tracker {task: \(number)}) and go on: where you do otherwise than the judge "
            + "advised, say so with post_review; offer_task {finding} what it advises to offer."
    }

    private static func waitWords(_ number: Int, _ run: ReviewRun, zone: TimeZone) -> String {
        let who = run.step == .judge ? "judge" : "review"
        let out = run.out.map { out in
            "\(out.agent.written): \(out.why.rawValue.replacingOccurrences(of: "_", with: " "))"
        }
        let why = out.isEmpty ? "" : " (" + out.joined(separator: "; ") + ")"
        let when = run.until.map { "it starts again by itself at \(RoutineFormat.stamp($0, zone: zone))" }
            ?? "it starts again on the owner's word, or start_review {task: \(number), folder, quote} with their words"
        return "Saqlume: the review of task \(number) waits: nobody can \(who) now\(why); \(when). The task goes on "
            + "only after its result: end your turn, or call the owner with set_task review with reason."
    }
}
