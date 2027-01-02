import Foundation

/// What the helper itself writes into a feed, an entry by `note` or, for
/// [nextRunOnce], by the owner whose press it is: a case for each thing it
/// says, and its English text as the file keeps it (task 361).
///
/// The window says each in the owner's language (`trackerNoted` in
/// `lib/tracker/tracker_page.dart`), and the files stay English. A note goes
/// into a feed only as one of these (`TrackerDesk.entry(note:)`), so a new
/// one needs a case, and a case needs a [kind]. `TrackerNoteTests` wants a
/// sample of every kind in `protocol/fixtures/tracker-notes.json`, and
/// `test/tracker/tracker_notes_test.dart` wants the window to say each sample
/// there in Russian: a note the window does not know fails the project's
/// check. The texts are read back by the desk and by the window, from files
/// written long ago too: changing one changes the format.
enum TrackerNote: Equatable, Sendable {
    // An item comes to be.
    case created
    /// [from] is the main checkout of the project the session works in, when
    /// another one; [said] the owner's words it was added on.
    case added(by: String, from: String? = nil, said: String? = nil)
    case addedFromOffer(Int, of: Int, project: String? = nil)

    // Who holds it.
    case taken(by: String)
    case led(by: String)
    case released(by: String)
    case releasedByOwner
    case sessionRemoved

    // It waits for the owner.
    /// [reason] is what a session calls the owner for on any stage.
    case readyForReview(by: String, reason: String? = nil)
    case roundsReached(by: String, stage: String, allowed: Int)
    /// [composition] is the tasks of a release handed over, nil for an epic.
    case atGate(String, by: String, composition: [Int]? = nil)
    case reviewWithdrawn(by: String, forRework: Bool = false)
    /// The owner answered question [question] of the gate [stage] the task
    /// was handed over at with its documents: the handing over is stale,
    /// and the gate waits for the session to hand it over again with the
    /// answers in (task 435).
    case handoverStale(stage: String, question: Int)

    // It closes and opens.
    case done(by: String, said: String? = nil)
    case closedByOwner
    case closed(by: String)
    case droppedByOwner
    case closedAtStage(String)
    case closedWithEpic(Int)
    case reopened
    case deferred
    case planned
    /// A session deferred the task or put it back into the plan: by its own
    /// decision, with the reason, or on the owner's word (tasks 187 and 665).
    case deferredBy(String, TrackerPlanWhy)
    case plannedBy(String, TrackerPlanWhy)

    // It waits on others (task 135).
    /// [by] nil is the owner.
    case waits(on: [Int], by: String?, said: String? = nil)
    case waitLifted
    /// A session lifted the wait, as it defers a task (task 668).
    case waitLiftedBy(String, TrackerPlanWhy)
    case waitedClosed(Int, how: TrackerWaitedEnd)
    case waitOver(stage: String?)

    // Its stages.
    case stage(String, by: String)
    case stageSkipped(String, by: String, reason: String)
    case stageSkippedAsAccepted(String, by: String, reason: String)
    case stageSkippedOnWord(String, by: String, said: String)
    case stageMaySkip(String)
    case stageAccepted(String)
    case stageAcceptedOnWord(String, by: String, said: String)
    case returned(stage: String)
    case outcome(stage: String, by: String, text: String)
    case mode(TrackerMode)
    case gatePassed(String)

    // Its rounds and the limits of a stage (tasks 72, 269, 288).
    case round(Int, stage: String, by: String)
    case noRound(stage: String, by: String, reason: String)
    case review(TrackerReviewResult)
    /// [limit] in seconds.
    case timeReached(stage: String, limit: Int)
    case stoppedByOwner
    case goesOn(stage: String, TrackerGoOn)
    /// [was] is what the stage counted before (`TrackerDesk.countBefore`).
    case limitsAnew(stage: String, was: String)
    case goesOnOnWord(stage: String, TrackerGoOn, by: String, was: String, said: String)
    case pastItsTime(stage: String)

    // A reviewer's brief from the tracker (task 388).
    /// The tracker gave the session brief [number] for a review on
    /// [stage]: its package is `briefs/<number>/` of the item's folder.
    case briefGiven(Int, stage: String, by: String)
    /// The documents of [stage] the session named handing its gate over:
    /// the files of the item's folder the reviewer's summary takes once
    /// the owner accepts the gate.
    case gateFiles(stage: String, files: [String], by: String)
    /// A round's result handed with no brief of the tracker named. Only the
    /// app writes a result since task 390: this and the three marks like it
    /// are in the feeds written before, which the window still says.
    case resultWithoutBrief(stage: String, by: String)
    /// A stage handed over, or passed in auto, with no brief of the tracker
    /// given since the session entered it.
    case handedWithoutBrief(stage: String, by: String)

    // A judge's brief from the tracker (task 389).
    /// The tracker gave the session brief [number] for the judge of the
    /// report of the reviewer's brief [on].
    case judgeBriefGiven(Int, on: Int, by: String)
    /// A round's result handed with no judge's brief named.
    case resultWithoutJudgeBrief(stage: String, by: String)
    /// A stage handed over, or passed in auto, with no judge's brief given
    /// since the session entered it.
    case handedWithoutJudgeBrief(stage: String, by: String)

    // The review the app runs (task 390).
    /// The agent that reviews or judges is started on brief [brief]; [again]
    /// when the Mac cut it off and it goes once more.
    case reviewGoes(ReviewRun.Step, ReviewAgent, brief: Int, again: Bool = false)
    /// The agent does not do this step, and why.
    case reviewOut(ReviewRun.Step, ReviewOut, zone: TimeZone)
    /// Nobody is left to start: [until] when the app tries again by itself,
    /// nil for only by the owner's word.
    case reviewWaits(ReviewRun.Step, until: Date?, zone: TimeZone)
    case reviewStopped
    /// Who had it go once more: [by] nil is the owner's press; a session on
    /// the owner's words [said], or a second review of a design for [reason].
    case reviewAsked(by: String?, reason: String? = nil, said: String? = nil)

    /// A session answered the owner's comments on the changes (task 382).
    case commentsAnswered([TrackerCommentAnswer], by: String)

    // Findings, questions and edits put to the owner.
    case offer(TrackerOffer)
    case offerDecided(TrackerOfferDecision)
    case offerDecidedOnWord(Int, by: String, said: String)
    case offerNotDecided(Int, of: Int, project: String, reason: String)
    case question(TrackerQuestion)
    case questionEnded(TrackerQuestionOutcome)
    case edit(RoutineEdit)
    case editEnded(RoutineEditOutcome)

    // Its request, its files, its place.
    case requestEdited(by: String, reason: String, from: String, to: String)
    /// A task or an epic renamed by a session or by the owner's press on its
    /// proposal (task 669); the owner's edit in the window leaves no note.
    case renamed(TrackerRenamer, TrackerRetitle)
    /// A session's edit of field [key] of a task (task 425): [value] as the
    /// header stores it, nil taken away. Neither a step nor a call.
    case fieldSet(key: String, by: String, value: String?)
    case file(String, by: String)
    /// [by] nil is the owner; a release's title is its version.
    case title(String, by: String?)
    case movedInto(epic: Int, by: String)
    case movedOut(of: Int, by: String)
    case movedBetween(epic: Int, into: Int, by: String)
    case oldNameTaken(from: String, to: String)

    // Releases.
    case nextRelease
    /// Two releases were next after an edit by hand: the one that stays.
    case nextTakenOff(for: Int)
    case nextStarted
    case releaseGathered(Int)
    /// [by] nil is the owner's press in the window; a session's name
    /// otherwise (task 419).
    case releaseChosen(Int, by: String? = nil)
    case releaseLeft(Int, by: String? = nil)
    /// A session moved task [Int] into this release or out of it: a note of
    /// the release's feed, for a done task in the archive has none of its
    /// own (task 419).
    case releaseTaskIn(Int, by: String)
    case releaseTaskOut(Int, by: String)
    case handingStale(Int, TrackerReleaseLeaving)
    case acceptanceWithdrawn(Int, TrackerReleaseLeaving)

    /// The end of a periodic task's run.
    case run(RoutineRunNote)
    /// The owner set a periodic task's next run once: [at] as the tracker
    /// writes a moment (`RoutineFormat.stamp`), [reason] theirs, one line.
    /// An entry of the owner's (`author`).
    case nextRunOnce(at: String, reason: String?)

    /// The text of the project's workflow for an event nobody alive is there
    /// to hear (`TrackerDesk.cycleEvent`): the project's words, in its
    /// language, which the window shows as they are.
    case workflowText(String)

    /// The case without its values: the name of its samples in
    /// `protocol/fixtures/tracker-notes.json`.
    enum Kind: String, CaseIterable, Sendable {
        case created, added, addedFromOffer
        case taken, led, released, releasedByOwner, sessionRemoved
        case readyForReview, roundsReached, atGate, reviewWithdrawn, handoverStale
        case done, closedByOwner, closed, droppedByOwner, closedAtStage, closedWithEpic, reopened, deferred
        case planned, deferredItself, deferredOnWord, plannedItself, plannedOnWord
        case waits, waitLifted, waitLiftedItself, waitLiftedOnWord, waitedClosed, waitOver
        case stage, stageSkipped, stageSkippedAsAccepted, stageSkippedOnWord, stageMaySkip, stageAccepted
        case stageAcceptedOnWord, returned, outcome, mode, gatePassed
        case round, noRound, review, timeReached, stoppedByOwner, goesOn, limitsAnew, goesOnOnWord, pastItsTime
        case briefGiven, gateFiles, resultWithoutBrief, handedWithoutBrief
        case judgeBriefGiven, resultWithoutJudgeBrief, handedWithoutJudgeBrief
        case reviewGoes, reviewOut, reviewWaits, reviewStopped, reviewAsked
        case commentsAnswered
        case offer, offerDecided, offerDecidedOnWord, offerNotDecided, question, questionEnded, edit, editEnded
        case requestEdited, renamed, fieldSet, file, title, movedInto, movedOut, movedBetween, oldNameTaken
        case nextRelease, nextTakenOff, nextStarted, releaseGathered, releaseChosen, releaseLeft
        case releaseTaskIn, releaseTaskOut
        case handingStale, acceptanceWithdrawn
        case run, nextRunOnce, workflowText
    }

    var kind: Kind {
        switch self {
        case .created: .created
        case .added: .added
        case .addedFromOffer: .addedFromOffer
        case .taken: .taken
        case .led: .led
        case .released: .released
        case .releasedByOwner: .releasedByOwner
        case .sessionRemoved: .sessionRemoved
        case .readyForReview: .readyForReview
        case .roundsReached: .roundsReached
        case .atGate: .atGate
        case .reviewWithdrawn: .reviewWithdrawn
        case .handoverStale: .handoverStale
        case .done: .done
        case .closedByOwner: .closedByOwner
        case .closed: .closed
        case .droppedByOwner: .droppedByOwner
        case .closedAtStage: .closedAtStage
        case .closedWithEpic: .closedWithEpic
        case .reopened: .reopened
        case .deferred: .deferred
        case .planned: .planned
        case .deferredBy(_, .reason): .deferredItself
        case .deferredBy(_, .word): .deferredOnWord
        case .plannedBy(_, .reason): .plannedItself
        case .plannedBy(_, .word): .plannedOnWord
        case .waits: .waits
        case .waitLifted: .waitLifted
        case .waitLiftedBy(_, .reason): .waitLiftedItself
        case .waitLiftedBy(_, .word): .waitLiftedOnWord
        case .waitedClosed: .waitedClosed
        case .waitOver: .waitOver
        case .stage: .stage
        case .stageSkipped: .stageSkipped
        case .stageSkippedAsAccepted: .stageSkippedAsAccepted
        case .stageSkippedOnWord: .stageSkippedOnWord
        case .stageMaySkip: .stageMaySkip
        case .stageAccepted: .stageAccepted
        case .stageAcceptedOnWord: .stageAcceptedOnWord
        case .returned: .returned
        case .outcome: .outcome
        case .commentsAnswered: .commentsAnswered
        case .mode: .mode
        case .gatePassed: .gatePassed
        case .round: .round
        case .noRound: .noRound
        case .review: .review
        case .timeReached: .timeReached
        case .stoppedByOwner: .stoppedByOwner
        case .goesOn: .goesOn
        case .limitsAnew: .limitsAnew
        case .goesOnOnWord: .goesOnOnWord
        case .pastItsTime: .pastItsTime
        case .briefGiven: .briefGiven
        case .gateFiles: .gateFiles
        case .resultWithoutBrief: .resultWithoutBrief
        case .handedWithoutBrief: .handedWithoutBrief
        case .judgeBriefGiven: .judgeBriefGiven
        case .resultWithoutJudgeBrief: .resultWithoutJudgeBrief
        case .handedWithoutJudgeBrief: .handedWithoutJudgeBrief
        case .reviewGoes: .reviewGoes
        case .reviewOut: .reviewOut
        case .reviewWaits: .reviewWaits
        case .reviewStopped: .reviewStopped
        case .reviewAsked: .reviewAsked
        case .offer: .offer
        case .offerDecided: .offerDecided
        case .offerDecidedOnWord: .offerDecidedOnWord
        case .offerNotDecided: .offerNotDecided
        case .question: .question
        case .questionEnded: .questionEnded
        case .edit: .edit
        case .editEnded: .editEnded
        case .requestEdited: .requestEdited
        case .renamed: .renamed
        case .fieldSet: .fieldSet
        case .file: .file
        case .title: .title
        case .movedInto: .movedInto
        case .movedOut: .movedOut
        case .movedBetween: .movedBetween
        case .oldNameTaken: .oldNameTaken
        case .nextRelease: .nextRelease
        case .nextTakenOff: .nextTakenOff
        case .nextStarted: .nextStarted
        case .releaseGathered: .releaseGathered
        case .releaseChosen: .releaseChosen
        case .releaseLeft: .releaseLeft
        case .releaseTaskIn: .releaseTaskIn
        case .releaseTaskOut: .releaseTaskOut
        case .handingStale: .handingStale
        case .acceptanceWithdrawn: .acceptanceWithdrawn
        case .run: .run
        case .nextRunOnce: .nextRunOnce
        case .workflowText: .workflowText
        }
    }

    /// The entry's author, as the file keeps it.
    var author: String {
        if case .nextRunOnce = self { return "owner" }
        return "note"
    }

    /// The entry's text, as the file keeps it.
    /// The longest words of a session's on one comment in the note; the task
    /// keeps them whole (`TrackerLineComments`).
    static let longestCommentWords = 300

    /// `comments 4, 6 answered by X:`, and a line on each.
    private static func commentsNote(_ answers: [TrackerCommentAnswer], by: String) -> String {
        let name = by.split(whereSeparator: \.isNewline).joined(separator: " ")
        let numbers = answers.map { String($0.comment) }.joined(separator: ", ")
        return (["\(answers.count == 1 ? "comment" : "comments") \(numbers) answered by \(name):"]
            + answers.map { answer in
                var words = answer.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                if words.count > longestCommentWords { words = String(words.prefix(longestCommentWords - 1)) + "…" }
                return "\(answer.comment) \(answer.fixed ? "fixed" : "not done")" + (words.isEmpty ? "" : ": \(words)")
            }).joined(separator: "\n")
    }

    var text: String {
        switch self {
        case .created: "created"
        case let .added(by, from, said):
            (from.map { "added from \($0) by \(by)" } ?? "added by \(by)") + Self.onWord(said)
        case let .addedFromOffer(offer, number, project):
            "added from offer \(offer) of #\(number)" + (project.map { " in \($0)" } ?? "") + " by the owner"
        case let .taken(by): "taken by \(by)"
        case let .led(by): "led by \(by)"
        case let .released(by): "released by \(by)"
        case .releasedByOwner: "released by owner"
        case .sessionRemoved: TrackerDesk.sessionRemovedNote
        case let .readyForReview(by, reason): "ready for review by \(by)" + (reason.map { ": \($0)" } ?? "")
        case let .roundsReached(by, stage, allowed):
            "ready for review by \(by): stage \(stage) reached its limit of \(allowed) rounds"
        case let .atGate(gate, by, composition):
            "at gate \(gate) by \(by)" + (composition.map { "\n" + TrackerDesk.compositionLine($0) } ?? "")
        case let .reviewWithdrawn(by, forRework): "review withdrawn \(forRework ? "for rework " : "")by \(by)"
        case let .handoverStale(stage, question):
            "\(TrackerDesk.staleHandover)\(stage) stale: question \(question) answered by the owner"
        case let .done(by, said): "done by \(by)" + Self.onWord(said)
        case .closedByOwner: "closed by the owner"
        case let .closed(by): "closed by \(by)"
        case .droppedByOwner: "dropped by the owner"
        case let .closedAtStage(stage): "closed at stage \(stage)"
        case let .closedWithEpic(epic): "closed with epic \(epic)"
        case .reopened: "reopened by the owner"
        case .deferred: "deferred by the owner"
        case .planned: "put back in the plan by the owner"
        case let .deferredBy(by, why): "deferred by \(by)" + Self.because(why)
        case let .plannedBy(by, why): "put back in the plan by \(by)" + Self.because(why)
        case let .waits(numbers, by, said):
            "waits on \(TrackerRefusal.numbers(numbers)) by \(by ?? "the owner")" + Self.onWord(said)
        case .waitLifted: "wait lifted by the owner"
        case let .waitLiftedBy(by, why): "wait lifted by \(by)" + Self.because(why)
        case let .waitedClosed(number, how): "#\(number) \(how.rawValue)"
        case let .waitOver(stage): "waiting over: you may go on" + (stage.map { " at stage \($0)" } ?? "")
        case let .stage(stage, by): "stage \(stage) by \(by)"
        case let .stageSkipped(stage, by, reason): "stage \(stage) skipped by \(by): \(reason)"
        case let .stageSkippedAsAccepted(stage, by, reason):
            "stage \(stage) skipped as accepted before by \(by): \(reason)"
        case let .stageSkippedOnWord(stage, by, said): "stage \(stage) skipped by \(by)" + Self.onWord(said)
        case let .stageMaySkip(stage): "stage \(stage) may be skipped, by owner"
        case let .stageAccepted(stage): "stage \(stage) accepted by owner"
        case let .stageAcceptedOnWord(stage, by, said): "stage \(stage) accepted by \(by)" + Self.onWord(said)
        case let .returned(stage): "returned to stage \(stage) by owner"
        case let .outcome(stage, by, text): TrackerFormat.outcomeNote(stage: stage, by: by, text: text)
        case let .commentsAnswered(answers, by): Self.commentsNote(answers, by: by)
        case let .mode(mode): "mode \(mode.rawValue) by owner"
        case let .gatePassed(gate): "gate \(gate) passed: mode auto"
        case let .round(round, stage, by): "round \(round) of stage \(stage) by \(by)"
        case let .noRound(stage, by, reason): TrackerFormat.noRoundNote(stage: stage, by: by, reason: reason)
        case let .review(result): TrackerFormat.reviewNote(result)
        case let .timeReached(stage, limit): "stage \(stage) time limit \(TrackerStageLimit.duration(limit)) reached"
        case .stoppedByOwner: TrackerDesk.ownersStopNote
        case let .goesOn(stage, more): "stage \(stage) \(more.words) by owner"
        case let .limitsAnew(stage, was): "stage \(stage) limits anew by owner" + Self.before(was)
        case let .goesOnOnWord(stage, more, by, was, said):
            "stage \(stage) \(more.words) by \(by) on the owner's word\(Self.before(was)): \(said)"
        case let .pastItsTime(stage): "stage \(stage) ended past its time"
        case let .briefGiven(number, stage, by): "brief \(number) of stage \(stage) given to \(by)"
        case let .gateFiles(stage, files, by):
            "documents of stage \(stage) by \(by): \(files.joined(separator: ", "))"
        case let .resultWithoutBrief(stage, by): "result of stage \(stage) without the tracker's brief by \(by)"
        case let .handedWithoutBrief(stage, by): "stage \(stage) handed without the tracker's brief by \(by)"
        case let .judgeBriefGiven(number, on, by): "judge brief \(number) on brief \(on) given to \(by)"
        case let .resultWithoutJudgeBrief(stage, by):
            "result of stage \(stage) without the tracker's judge brief by \(by)"
        case let .handedWithoutJudgeBrief(stage, by):
            "stage \(stage) handed without the tracker's judge brief by \(by)"
        case let .reviewGoes(step, agent, brief, again):
            "\(step.rawValue) \(agent.written) started \(again ? "again " : "")on brief \(brief)"
        case let .reviewOut(step, out, zone):
            "\(step.rawValue) \(out.agent.written) out: \(out.why.rawValue)"
                + (out.until.map { " until \(RoutineFormat.stamp($0, zone: zone))" } ?? "")
                + (out.said.map { said in
                    ": " + String(said.split { $0.isWhitespace }.joined(separator: " ").prefix(ReviewOut.longestSaid))
                } ?? "")
        case let .reviewWaits(step, until, zone):
            "\(Self.reviewWaitsPrefix)\(step.rawValue) "
                + (until.map { "until \(RoutineFormat.stamp($0, zone: zone))" } ?? "till the owner's word")
        case .reviewStopped: Self.reviewStoppedText
        case let .reviewAsked(by, reason, said):
            "review asked again by \(by ?? "the owner")" + (reason.map { ": \($0)" } ?? "") + Self.onWord(said)
        case let .offer(offer):
            TrackerFormat.offerNote(
                number: offer.number, by: offer.by, title: offer.title, text: offer.text, project: offer.project,
                advice: offer.advice, verdict: offer.verdict, finding: offer.finding)
        case let .offerDecided(decision): TrackerFormat.offerDecisionNote(decision)
        case let .offerDecidedOnWord(offer, by, said):
            TrackerFormat.offerOnWordNote(offer: offer, by: by, quote: said)
        case let .offerNotDecided(offer, number, project, reason):
            "offer \(offer) of #\(number) in \(project) was not decided: \(reason)"
        case let .question(question): TrackerFormat.questionNote(question)
        case let .questionEnded(outcome): TrackerFormat.questionEndNote(outcome)
        case let .edit(edit): RoutineEdits.note(edit)
        case let .editEnded(outcome): RoutineEdits.endNote(outcome)
        case let .requestEdited(by, reason, old, new):
            TrackerDesk.requestEditNote(by: by, reason: reason, from: old, to: new)
        case let .renamed(by, retitle): TrackerFormat.renamedNote(by, retitle)
        case let .fieldSet(key, by, value):
            value.map { "field \(key) set by \(by): \($0)" } ?? "field \(key) removed by \(by)"
        case let .file(name, by): "file \(name) by \(by)"
        case let .title(title, by): "title \(title) by \(by ?? "owner")"
        case let .movedInto(epic, by): "moved into epic \(epic) by \(by)"
        case let .movedOut(epic, by): "moved out of epic \(epic) by \(by)"
        case let .movedBetween(from, to, by): "moved from epic \(from) into epic \(to) by \(by)"
        case let .oldNameTaken(from, to):
            "Moved from \(from) to \(to). Something already took the old name, "
                + "so no link to the new folder was left there."
        case .nextRelease: "next by saqlume"
        case let .nextTakenOff(kept): "next taken off: #\(kept) is next"
        case .nextStarted: "next taken off: started"
        case let .releaseGathered(release): "release \(release) by saqlume"
        case let .releaseChosen(release, by): "release \(release) by \(by ?? "owner")"
        case let .releaseLeft(release, by): "out of release \(release) by \(by ?? "owner")"
        case let .releaseTaskIn(number, by): "#\(number) moved in by \(by)"
        case let .releaseTaskOut(number, by): "#\(number) moved out by \(by)"
        case let .handingStale(number, cause): "\(TrackerDesk.staleHanding) #\(number) \(cause.rawValue)"
        case let .acceptanceWithdrawn(number, cause):
            "\(TrackerDesk.withdrawnAcceptance) #\(number) \(cause.rawValue)"
        case let .run(run): run.text
        case let .nextRunOnce(at, reason): "Next run \(at)" + (reason.map { ": \($0)" } ?? ".")
        case let .workflowText(text): text
        }
    }

    /// What a review's wait and its stop begin with: the owner's words since
    /// let it go on.
    static let reviewWaitsPrefix = "review waits for a "
    static let reviewStoppedText = "review stopped by the owner"

    private static func onWord(_ said: String?) -> String { said.map { " on the owner's word: \($0)" } ?? "" }

    /// Read back by its first `: `, which no session's name has
    /// (`TrackerAgent.name`): before it « on the owner's word» or nothing, so
    /// a reason that has those words is not taken for the owner's.
    private static func because(_ why: TrackerPlanWhy) -> String {
        switch why {
        case .reason(let reason): ": \(reason)"
        case .word(let said): onWord(said)
        }
    }

    private static func before(_ was: String) -> String { was.isEmpty ? "" : " (was \(was))" }
}

/// How a task another one waited on ended (task 135).
enum TrackerWaitedEnd: String, CaseIterable, Sendable {
    case done, dropped
    /// Its folder is gone, and no row of the archive has it.
    case removed
}

/// What the owner's go on gives at a stop (task 288).
enum TrackerGoOn: Equatable, Sendable {
    case goesOn
    /// As much as `tracker.more_time` said when it was given.
    case moreTime(minutes: Int)
    case oneRound

    /// Its words in the feed: half an hour as it was written before the time
    /// could be another.
    var words: String {
        switch self {
        case .goesOn: "goes on"
        case .moreTime(30): "half an hour more"
        case let .moreTime(minutes): "\(minutes) minutes more"
        case .oneRound: "one more round"
        }
    }

    /// Any of the words, for a regular expression.
    static let pattern = "goes on|half an hour more|[0-9]+ minutes more|one more round"
}

/// What the feed says of a run's end: the run's line when it found, stopped
/// or failed, and what went wrong beside it, a line each.
struct RoutineRunNote: Equatable, Sendable {
    struct End: Equatable, Sendable {
        let id: String
        let outcome: RoutineOutcome
        var report: String = ""
        var why: String? = nil
    }

    var end: End?
    /// The moment a run of a routine of one run asked to run again at, and
    /// why: not taken, said for the owner (the review of task 393).
    var askedNext: String? = nil
    var askedReason: String? = nil
    /// macOS refused the command something.
    var denied = false
    var lapsedShift = false
    /// The limit of a run whose Codex turn nothing stops.
    var codexGoesOn = false

    static let codexTurnGoesOn = "the Codex turn is not stopped: stop it in its thread's console"

    var isEmpty: Bool { text.isEmpty }

    /// What a refused command says: on Linux the service has no sandbox,
    /// and «Operation not permitted» is the system's own word (task 421).
    static let deniedOnMac =
        "macOS refused the command something: a command of the helper has no local network and no protected folders"
    static let deniedOnLinux = "the system refused the command something: «Operation not permitted» is in its output"
    #if os(Linux)
    static let onLinux = true
    #else
    static let onLinux = false
    #endif

    var text: String { text(onLinux: Self.onLinux) }

    func text(onLinux: Bool) -> String {
        var lines: [String] = []
        if let end {
            let said = end.report.isEmpty ? (end.why ?? "") : end.report
            let because = end.outcome == .failed && !end.report.isEmpty ? end.why.map { " (\($0))" } ?? "" : ""
            lines.append("run \(end.id) \(end.outcome.rawValue): \(said)\(because)")
        }
        if let askedNext {
            lines.append("the run asked to run again at \(askedNext)" + (askedReason.map { ": \($0)" } ?? ""))
        }
        if denied { lines.append(onLinux ? Self.deniedOnLinux : Self.deniedOnMac) }
        if lapsedShift { lines.append("the next run the command asked for had passed; the rule counts from the end") }
        if codexGoesOn { lines.append(Self.codexTurnGoesOn) }
        return lines.joined(separator: "\n")
    }
}
