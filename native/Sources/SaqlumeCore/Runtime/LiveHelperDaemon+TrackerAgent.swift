#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

// A session's writes into the tracker of the project it stands in: the
// `post_task`, `take_task`, `set_task`, `set_stage`, `add_task`,
// `put_file`, `take_release`, `set_release`, `set_type`, `add_epic`,
// `move_task`, `set_request`, `set_title` and `offer_task` routes behind the MCP tools
// of the same names. Any session the helper can place
// may write, the owner's or not, as it may say its summary; every entry is
// signed with its name. See
// `docs/records/2026-11-21-tracker-agents-plan.md`.

extension LiveHelperDaemon {
    /// An entry by another session than the one at work on the item — its
    /// live holder, or the lead of its epic — is marked so in the feed, and
    /// that session hears of it as of the owner's comment: printed into its
    /// console by the window, or a note to its next call (task 252).
    func postTask(_ target: TrackerTarget, text: String, context: RequestContext) async throws -> HelperRouteResponse {
        let agent = try await trackerAgent(context)
        let place = try await agentTrackerDesk(context, need: target.need)
        try Self.check(target, in: place.index, routine: true)
        // A routine's feed (task 426): another session than the one of its
        // run is marked so, as on a task.
        if case let .routine(key) = target {
            let session = place.index.routine(key)?.session
            let foreign = session.map { $0.lowercased() != agent.holder.lowercased() } ?? true
            let written = try await agentWrite(
                .routineFeed(
                    key: key,
                    change: .post(number: TrackerDesk.routineFeedNumber, by: agent, text: text, foreign: foreign)),
                number: nil, routine: key, place: place, by: agent)
            return HelperRouteResponse(type: "tracker_posted", payload: [
                "routine": .string(key.value),
                "folder": .string(written.folder),
                "entries": .number(Double(written.doc.entries.count)),
            ])
        }
        let number = try Self.numbered(target)
        let own = trackerOwnSession(of: number, in: place.index)
        let foreign = own.map { !isCaller($0, agent) } ?? true
        let written = try await agentWrite(
            .post(number: number, by: agent, text: text, foreign: foreign), number: number,
            place: place, by: agent
        )
        if foreign, let own {
            holdSessionWord(
                Self.foreignPostNote(by: agent, on: written.item), for: own,
                project: Self.trackerProject(of: written.index.project) ?? written.index.project,
                about: written.item.number)
        }
        return HelperRouteResponse(type: "tracker_posted", payload: [
            "number": .number(Double(written.item.number)),
            "folder": .string(written.folder),
            "entries": .number(Double(written.doc.entries.count)),
        ])
    }

    /// `take_task` is `working` with a slug; `set_task` any status, the
    /// owner's refused by the desk. A task or an epic another live session
    /// holds is refused; one whose holder is gone goes to the caller. An
    /// epic's holder is its lead. What the caller holds goes
    /// by `heldBy`: its process's under any id (tool/tracker_model).
    /// [taking] is `take_task`, whose answer may ask for a name (`renameOffer`).
    func setTaskStatus(
        _ target: TrackerTarget, status: TrackerStatus, slug: String?, quote: String? = nil,
        waits: [Int] = [], reason: String? = nil, advice: TrackerStageAdvice? = nil,
        outcome: TrackerStageOutcome = .unasked, files: [String]? = nil, composition: [Int]? = nil,
        copy: TrackerCopyNaming = .unasked, taking: Bool = false, context: RequestContext
    ) async throws -> HelperRouteResponse {
        let number = try Self.numbered(target)
        let agent = try await trackerAgent(context)
        let place = try await agentTrackerDesk(context)
        try Self.check(target, in: place.index)
        let held = try await heldElsewhere(number, by: agent, place: place, naming: status == .deferred)
        let workflow = trackerWorkflow(project: place.index.project)
        let named = try await namedCopy(copy.folder, project: place.index.project)
        if [.working, .review].contains(status) {
            try await checkOneRepository(number, named: named, project: place.index.project)
        }
        if status == .review, copy.asked, Self.isWork(place.index.item(number), stage: nil, in: workflow) {
            try await checkCopyIsKnown(number, place: place)
        }
        // A session defers a task, puts a deferred one back and lifts a wait
        // on what the owner's setting asks (tasks 187, 665 and 668). open with
        // a quote or a reason is always that: once back, a repeat is refused,
        // not taken for a letting go (the codex review of task 187).
        var move: TrackerPlanMove?
        if case .task = target {
            if status == .deferred { move = .putOff }
            let stands = place.index.item(number)?.status
            if status == .open, quote != nil || reason != nil || stands == .deferred || stands == .waiting {
                // Which of the two the desk settles by the header it reads.
                move = stands == .waiting ? .lift : .back
            }
        }
        // The holder read is the one the desk lets go: another one written
        // meanwhile is `taken` there.
        let written = try await agentWrite(
            move.map {
                .agentPlan(
                    number: number, by: agent, move: $0, grounds: planGrounds(quote: quote, reason: reason, by: agent),
                    expecting: held)
            }
                ?? .agentStatus(
                    number: number, by: agent, status: status, slug: slug, expecting: held, workflow: workflow,
                    quote: quote, waits: waits, reason: reason, advice: advice, outcome: outcome,
                    files: files, composition: composition),
            number: number, place: place, by: agent, answering: agent, copy: named
        )
        var payload: [String: JSONValue] = [
            "number": .number(Double(written.item.number)),
            "status": .string((written.item.status ?? status).rawValue),
        ]
        // A task a lead on its own closed went into the archive with its
        // folder: the close went through, and there is no folder to name.
        if written.archived {
            payload["archived"] = .bool(true)
        } else {
            payload["folder"] = .string(written.folder)
        }
        if status == .working, let root = written.copy { payload["working_copy"] = .string(root) }
        if taking, named == nil,
            let note = await copyNote(number, copy: written.copy, folder: place.folder, project: place.index.project)
        {
            payload["copy_note"] = .string(note)
        }
        // Taken: how many of the owner's entries no session has read, to be
        // read with describe_tracker, which marks them read and new.
        let unread = status == .working ? Self.ownerUnread(written.doc) : 0
        if unread > 0 { payload["owner_unread"] = .number(Double(unread)) }
        // And other sessions' entries no session read: their notes went to
        // the session at work then, maybe not this one (task 252).
        let others = status == .working ? Self.sessionsUnread(written.doc) : 0
        if others > 0 { payload["sessions_unread"] = .number(Double(others)) }
        if taking { payload["deferring"] = .string(shared.settings().deferPolicy.asked) }
        // Taken: where it stands, and what to do there, the workflow's first
        // thing on no stage yet (the design's "Who moves").
        if status == .working { payload.merge(Self.stageFields(of: written.item, by: workflow)) { $1 } }
        // Handed over: the phrase the owner's entry accepts with, whole, in
        // the user's language, for the session to name to them (tasks 170
        // and 256): the number after «#», the gate's name and the word,
        // which the tracker reads as it says it. A task stopped there, the
        // session's call among them, goes on with the phrase of going on
        // instead (the codex review of task 170), and one the session called
        // the owner at on a gate, or whose time ran out there, both: the
        // acceptance answers the stop too (task 231). An epic at a gate before
        // its last stage goes on on the owner's words as a task does (task
        // 213), and a release at its gate before publishing (task 290): the
        // lead names the phrase too.
        if status == .review, written.item.status == .review || TrackerDesk.waitsOnWords(written.item, in: workflow)
        {
            let language = trackerLanguage()()
            let stopped = !written.item.isEpic && written.doc.over != nil
            if stopped {
                payload["continue_word"] = .string(
                    TrackerAcceptance.continuePhrase(number: written.item.number, language: language))
            }
            if !stopped || TrackerDesk.acceptanceAnswersStop(written.item, in: workflow) {
                payload["accept_word"] = .string(
                    TrackerDesk.acceptPhrase(
                        written.item,
                        stage: written.item.isEpic || written.item.isRelease ? written.item.atGate : written.item.stage,
                        workflow: workflow, language: language))
            }
        }
        if status == .review, await isHandedOverToClose(written.item, by: agent, desk: place.desk, workflow: workflow) {
            payload["after_close"] = .string(Self.afterCloseText)
        }
        // Set to wait: on what, as the desk took the list (task 135).
        if written.item.status == .waiting {
            payload["waits"] = .array(written.item.waits.map { .number(Double($0)) })
        }
        // Taken, or handed over: the offers the owner still decides, which
        // keep it from closing, for the session to list to the owner (task
        // 167).
        if status == .working || status == .review, !written.archived {
            let open = Self.openOfferObjects(of: written.doc)
            if !open.isEmpty { payload["open_offers"] = .array(open) }
            Self.nameOpenComments(of: written, in: &payload)
        }
        if status == .review, written.namedGateFiles { Self.nameTitleCheck(of: written, in: &payload) }
        // Taken: all its offers and where each stands, as describe_tracker
        // gives them, so that a session taking it after another hears of a
        // fix the owner wants in it (codex review of task 167, round 2,
        // P2-5).
        if status == .working, !written.archived {
            let offers = Self.offerObjects(of: written.doc.entries, states: written.item.offers)
            if !offers.isEmpty { payload["offers"] = .array(offers) }
        }
        if taking, let offer = renameOffer(written.item, held: held, by: agent, index: place.index, choice: workflow) {
            payload["offer_rename"] = .string(offer)
        }
        // The caller's own event (the cycle's text of done) is its answer;
        // agentWrite told the rest, a wait it ended for a task of its epic
        // among them (task 135).
        if let own = written.answer {
            payload["event_text"] = .string(own.text)
        }
        return HelperRouteResponse(type: "tracker_task_status", payload: payload)
    }

    /// Whether [item], handed over by [agent], a session of the owner's,
    /// waits for the acceptance that closes it: what the session does then is
    /// still in its context, and nowhere else (task 530). Whatever else it
    /// has open: any of its tasks may turn out the last to close. But for a
    /// task of an epic it leads, after which the epic goes on.
    private func isHandedOverToClose(
        _ item: TrackerItem, by agent: TrackerAgent, desk: TrackerDesk, workflow: TrackerWorkflowChoice
    ) async -> Bool {
        guard let holder = Self.trackerHolder(agent.holder), isOwnersSession(holder) else { return false }
        if item.isEpic || item.isRelease {
            guard TrackerDesk.waitsOnWords(item, in: workflow),
                  item.isRelease || item.atGate == TrackerDesk.cycle(of: item, in: workflow)?.last.id
            else { return false }
        } else {
            guard item.status == .review else { return false }
            if let stage = item.stage, stage != TrackerDesk.cycle(of: item, in: workflow)?.last.id { return false }
        }
        guard let epic = item.epic else { return true }
        return await !desk.openWork(of: agent.held).contains { $0.number == epic }
    }

    /// `set_stage`: the item moves onto stage `stage` of the workflow that
    /// applies, by the stage rules (`TrackerDesk.agentStage`). The holder
    /// checks are those of `setTaskStatus`: another live session's item is
    /// `taken` here, and the holder read is the one the desk expects, so the
    /// epic's lead moves a task whose holder is gone, never one a live
    /// session holds (coupling after the archive, rulings 7 and 25). The
    /// answer says where the item stands now and the stage's text.
    func setStage(
        _ target: TrackerTarget, stage: String, skip: String?, rework: Bool = false,
        outcome: TrackerStageOutcome = .unasked, files: [String]? = nil, copy: TrackerCopyNaming = .unasked,
        context: RequestContext
    ) async throws -> HelperRouteResponse {
        let number = try Self.numbered(target)
        let agent = try await trackerAgent(context)
        let place = try await agentTrackerDesk(context)
        try Self.check(target, in: place.index)
        let held = try await heldElsewhere(number, by: agent, place: place)
        let workflow = trackerWorkflow(project: place.index.project)
        let named = try await namedCopy(copy.folder, project: place.index.project)
        try await checkOneRepository(number, named: named, project: place.index.project)
        if named == nil, copy.asked, Self.isWork(place.index.item(number), stage: stage, in: workflow) {
            try await checkCopyIsKnown(number, place: place)
        }
        // Where the work starts from is asked of the task's own repository.
        let tip = stage == TrackerDesk.buildStage
            ? await mainTip(number, named: named, project: place.index.project) : .own
        let written = try await agentWrite(
            .agentStage(
                number: number, by: agent, stage: stage, skip: skip, workflow: workflow, expecting: held,
                rework: rework, outcome: outcome, files: files, tip: tip),
            number: number, place: place, by: agent, copy: named
        )
        var payload: [String: JSONValue] = [
            "number": .number(Double(written.item.number)),
            "folder": .string(written.folder),
        ]
        if !written.item.isEpic, !written.item.isRelease, let status = written.item.status {
            payload["status"] = .string(status.rawValue)
        }
        payload.merge(Self.stageFields(of: written.item, by: workflow)) { $1 }
        if let review = Self.reviewWord(of: written.item, doc: written.doc, by: workflow) { payload["review"] = .string(review) }
        Self.nameOpenComments(of: written, in: &payload)
        if written.namedGateFiles { Self.nameTitleCheck(of: written, in: &payload) }
        return HelperRouteResponse(type: "tracker_stage", payload: payload)
    }

    /// What `set_stage` tells of the round of review on a stage with
    /// `findings` the task stands on (task 269): the round open, whose
    /// result `post_review` hands, or none begun. Past the limit the task
    /// goes on after a minor fix, and to the owner while [doc]'s last
    /// result has a grave one no round has checked (task 332); with a round
    /// left, the work the owner's word let go on goes on, and the next step
    /// onto the stage begins one.
    static func reviewWord(
        of item: TrackerItem, doc: TrackerDocument, by choice: TrackerWorkflowChoice
    ) -> String? {
        guard let limits = item.limits, limits.stage == item.stage, let reviewed = limits.reviewed,
            let stage = TrackerDesk.cycle(of: item, in: choice)?.stage(limits.stage), stage.limits.findings
        else { return nil }
        if limits.round > reviewed {
            return "Round \(limits.round) of stage \(stage.id) is open: commit the work and call "
                + "start_review {task: \(item.number), folder}, then end your turn: Saqlume reviews it and tells you "
                + "the result; the task goes on only after it."
        }
        let waiting = TrackerFormat.uncheckedFix(in: doc, at: stage.id) != nil
        if TrackerDesk.hasARound(doc.stageCounts[stage.id], limits: stage.limits) {
            return "The work on stage \(stage.id) goes on, and no round was begun. "
                + (waiting
                    ? "Cover the fixes of its critical or important defects with tests that fail on the old "
                        + "code, then start_review begins the round that checks them."
                    : "A minor fix closed by a test goes on to the next stage; start_review begins "
                        + "a new round.")
        }
        if waiting {
            return "No round of stage \(stage.id) begun: its \(limits.round) rounds are spent, and no round has "
                + "checked the fixes of its critical or important defects, so the task does not go on: post "
                + "the table of the rounds into the feed and call the owner with set_task review with reason, "
                + "naming a round past the limit or a change of approach."
        }
        let spent = "No round of stage \(stage.id) begun: its \(limits.round) rounds are spent. A minor fix closed "
            + "by a test goes on to the next stage"
        // Back from a stage after it, where a grave defect may have been
        // found that no result names (task 407): the way the stage's text
        // gives for an unchecked fix, which the owner's word answers with
        // the round.
        guard let cycle = TrackerDesk.cycle(of: item, in: choice),
            TrackerDesk.cameBack(doc, to: stage.id, cycle: cycle)
        else { return spent + "; for a round more, call start_review, and the owner decides." }
        return spent + ". The fix of a critical or important defect found since the last round needs a "
            + "round past the limit: post the table of the rounds into the feed and call the owner with "
            + "set_task review with reason, naming a round past the limit or a change of approach. Their "
            + "Continue, pressed or said, gives the round, and start_review then begins it."
    }

    /// `post_review`: the holder of a task, or its epic's lead, says what it
    /// does with findings of a round otherwise than the judge advised, or why
    /// a round was none (`TrackerDesk.agentReview`). The answer says the
    /// stage's rounds begun and handed.
    func postReview(task number: Int, review: TrackerReviewPost, context: RequestContext) async throws
        -> HelperRouteResponse
    {
        let agent = try await trackerAgent(context)
        let place = try await agentTrackerDesk(context)
        try Self.check(.task(number), in: place.index)
        let held = try await heldElsewhere(number, by: agent, place: place)
        let workflow = trackerWorkflow(project: place.index.project)
        let written = try await agentWrite(
            .agentReview(number: number, by: agent, review: review, workflow: workflow, expecting: held),
            number: number, place: place, by: agent
        )
        var payload: [String: JSONValue] = ["number": .number(Double(written.item.number))]
        if let status = written.item.status { payload["status"] = .string(status.rawValue) }
        if let limits = written.item.limits {
            payload["stage"] = .string(limits.stage)
            payload["rounds"] = .number(Double(limits.round))
            if let reviewed = limits.reviewed { payload["reviewed"] = .number(Double(reviewed)) }
        }
        return HelperRouteResponse(type: "tracker_reviewed", payload: payload)
    }

    /// `start_review` (task 390): the app reviews the stage of the task the
    /// caller holds, or leads (`TrackerDesk.startReview`): its reviewer and
    /// its judge run unseen, and the session hears of the result. The answer
    /// says who reviews, or until when nobody can, and what the reviewer is
    /// given (`ReviewerGets`).
    func startReview(
        task number: Int, folder: String, files: [String]?, reason: String?, quote: String?, context: RequestContext
    ) async throws -> HelperRouteResponse {
        let agent = try await trackerAgent(context)
        let place = try await agentTrackerDesk(context)
        try Self.check(.task(number), in: place.index)
        let held = try await heldElsewhere(number, by: agent, place: place)
        let workflow = trackerWorkflow(project: place.index.project)
        let agents = place.index.item(number).flatMap { TrackerDesk.cycle(of: $0, in: workflow)?.reviewAgents }
            ?? .standard
        let now = dependencies.clock()
        var author: AgentVendor?
        if case .session(let vendor, _)? = Self.trackerHolder(agent.holder) { author = vendor }
        // Whose limits are spent now: claude signs in with the holder's
        // login, or the project's.
        let login = reviewLogin(project: place.index.project, holder: agent.holder)
        var back: [AgentVendor: Date] = [:]
        for vendor in Set((agents.reviewers(author: author) + agents.judges).map(\.vendor)) {
            back[vendor] = reviewBackAt(vendor, login: login)
        }
        let start = ReviewStart(
            folder: folder, isNamed: await isNamedCopy(folder, of: number, project: place.index.project), files: files, reason: reason, quote: quote, id: UUID().uuidString.lowercased(),
            reviewer: ReviewBook.next(agents.reviewers(author: author), out: [], now: now) { back[$0] },
            judge: ReviewBook.next(agents.judges, out: [], now: now) { back[$0] })
        let reviewed = await reviewedCopy(number, folder: folder, index: place.index)
        try await checkOneRepository(number, named: reviewed, project: place.index.project)
        let written = try await agentWrite(
            .startReview(
                number: number, by: agent, start: start, workflow: workflow, language: briefLanguage, expecting: held),
            number: number, place: place, by: agent,
            copy: reviewed)
        guard let run = written.doc.reviewRun else { throw TrackerRefusal.writeFailed("no review was begun") }
        // Its program starts now, not at the revision's echo.
        await noteReviewChange(project: place.index.project)
        var payload: [String: JSONValue] = [
            "number": .number(Double(number)), "stage": .string(run.stage), "brief": .number(Double(run.brief)),
            "phase": .string(run.phase.rawValue), "step": .string(run.step.rawValue),
            "reviewer_gets": .string(await place.desk.reviewerGets(run.brief, of: written.item, doc: written.doc).text),
        ]
        if let agent = run.agent { payload["agent"] = .string(agent.written) }
        if let until = run.until { payload["until"] = .string(RoutineFormat.stamp(until, zone: .current)) }
        return HelperRouteResponse(type: "tracker_review_started", payload: payload)
    }

    /// The language the briefs are written in: the user's.
    var briefLanguage: AppLanguage.Resolved {
        shared.settings().language.resolved(preferring: dependencies.preferredLanguages.preferredLanguages)
    }

    /// Where the reviewer reads brief [brief] of task [task]: under the
    /// helper's folder, by the project's last name and a digest of its path.
    nonisolated static func briefCopy(base: String, project: String, task: Int, brief: Int) -> String {
        briefCopies(base: base, project: project) + "/\(task)/\(brief)"
    }

    /// The folder of project [project]'s copies of briefs, a folder a task.
    nonisolated static func briefCopies(base: String, project: String) -> String {
        let name = (project as NSString).lastPathComponent
        let digest = TrackerBriefPackage.sha256(Data(project.utf8)).prefix(12)
        return base + "/briefs/\(name)-\(digest)"
    }

    /// Takes away the copies of briefs of [project]'s tasks that closed or
    /// went into the archive (task 388): heard on every revision, whoever
    /// wrote it. An index with no items, a tracker unread, takes nothing.
    func sweepBriefCopies(project: String) async {
        let folder = Self.briefCopies(base: baseDirectory.path, project: project)
        guard FileManager.default.fileExists(atPath: folder), let desk = trackerState.desks[project] else { return }
        let index = await desk.index()
        guard !index.items.isEmpty else { return }
        Self.sweepBriefCopies(in: folder) { number in
            guard let status = index.item(number)?.status else { return false }
            return status != .done && status != .dropped
        }
    }

    /// Takes away the folders of [folder] named by a task's number for
    /// which [stays] is false; any other name is left.
    nonisolated static func sweepBriefCopies(in folder: String, stays: (Int) -> Bool) {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: folder)) ?? [] {
            guard let number = Int(name), String(number) == name, !stays(number) else { continue }
            try? fm.removeItem(atPath: folder + "/" + name)
        }
    }

    /// Lays the copy [copy] of the package [source] unless it lies there
    /// whole already: built anew when it is missing or differs by a byte,
    /// through a folder beside it and one `rename`.
    nonisolated static func layBriefCopy(from source: String, to copy: String) throws {
        let package = TrackerDesk.files(under: source)
        guard !package.isEmpty, TrackerBriefPackage.isWhole(package) else {
            throw TrackerRefusal.writeFailed("the brief's package in the task is not whole")
        }
        if TrackerDesk.files(under: copy) == package { return }
        let fm = FileManager.default
        try? fm.removeItem(atPath: copy)
        try fm.createDirectory(atPath: copy.parentPath, withIntermediateDirectories: true)
        try TrackerDesk.writeWhole(package, at: copy, failed: TrackerRefusal.writeFailed("could not lay the brief's copy"))
    }

    /// `take_release`: the caller becomes the release's lead, as `take_task
    /// {epic}` makes it an epic's (`TrackerDesk.takeRelease`): another live
    /// session's release is `taken`, one whose holder is gone goes to the
    /// caller. The answer says where the release stands and what to do
    /// there, as `take_task`'s does.
    func takeRelease(_ number: Int, context: RequestContext) async throws -> HelperRouteResponse {
        let agent = try await trackerAgent(context)
        let place = try await agentTrackerDesk(context)
        try Self.check(.release(number), in: place.index)
        let held = try await heldElsewhere(number, by: agent, place: place)
        let workflow = trackerWorkflow(project: place.index.project)
        let written = try await agentWrite(
            .takeRelease(number: number, by: agent, expecting: held, workflow: workflow),
            number: number, place: place, by: agent
        )
        var payload: [String: JSONValue] = [
            "number": .number(Double(written.item.number)),
            "folder": .string(written.folder),
        ]
        let unread = Self.ownerUnread(written.doc)
        if unread > 0 { payload["owner_unread"] = .number(Double(unread)) }
        let others = Self.sessionsUnread(written.doc)
        if others > 0 { payload["sessions_unread"] = .number(Double(others)) }
        payload.merge(Self.stageFields(of: written.item, by: workflow)) { $1 }
        if let offer = renameOffer(written.item, held: held, by: agent, index: place.index, choice: workflow) {
            payload["offer_rename"] = .string(offer)
        }
        return HelperRouteResponse(type: "tracker_release_taken", payload: payload)
    }

    /// `offer_rename` of an answer to a take: asks the session to offer the
    /// owner the name the window gives a session it starts on [item]
    /// (`TrackerSessionNames`): `saqlume#12`, or its ticket. «хочу, чтобы
    /// сессия, которая берёт эпик или задачу, предлагала переименовать
    /// сессию» (the owner, 2026-12-25, task 493). Nil when [agent] held the
    /// item already ([held] is the holder before the take), when it works on
    /// more (`worksOnMore`), and when its name says the item.
    private func renameOffer(
        _ item: TrackerItem, held: TrackerHeld?, by agent: TrackerAgent, index: TrackerIndex,
        choice: TrackerWorkflowChoice
    ) -> String? {
        if let held, isCaller(held, agent) { return nil }
        let names = TrackerSessionNames(project: index.project, choice: choice)
        guard !worksOnMore(agent, than: item, in: index), !names.fits(agent.title, item) else { return nil }
        return Self.renameWords(from: agent.title, to: names.name(of: item))
    }

    /// `offer_rename` of `set_fields` (task 496): the field that names the
    /// sessions of [after] was empty till this edit ([before]), so the name
    /// the take offered is not the task's any more. Asked of the holder
    /// alone, once a task; a session whose name says the ticket already is
    /// told to offer none.
    private func fillOffer(
        before: TrackerItem, after: TrackerItem, by agent: TrackerAgent, index: TrackerIndex,
        choice: TrackerWorkflowChoice
    ) -> String? {
        let names = TrackerSessionNames(project: index.project, choice: choice)
        guard !names.isByField(before), names.isByField(after), let holder = after.session,
            isCaller(TrackerHeld(id: holder, process: after.sessionProcess), agent),
            !worksOnMore(agent, than: after, in: index)
        else { return nil }
        if names.fits(agent.title, after) {
            return "This session's name, \"\(agent.title)\", says the task already. If an answer before asked you to "
                + "offer the owner a /rename of this task, do not: pass set_summary without it, again if it "
                + "has gone already."
        }
        guard trackerState.namesOffered.insert("\(index.project) \(after.number) \(holder)").inserted else { return nil }
        return Self.renameWords(from: agent.title, to: names.name(of: after))
            + " It takes the place of any /rename an answer before asked you to offer for this task: one alone "
            + "stands in the list."
    }

    /// Whether [agent] works on more than [item], so that [item]'s name would
    /// say too little of it and it keeps its own: for a task, it holds any
    /// other item; for an epic or a release, it leads another. «сессия:
    /// у которой много задач в работе и даже эпик, предложила переименовать
    /// сессию по последней задаче. мне не нравится» (the owner, 2026-12-25).
    private func worksOnMore(_ agent: TrackerAgent, than item: TrackerItem, in index: TrackerIndex) -> Bool {
        index.items.contains { other in
            guard other.number != item.number, item.kind == .task || other.isEpic || other.isRelease,
                let holder = other.session
            else { return false }
            return isCaller(TrackerHeld(id: holder, process: other.sessionProcess), agent)
        }
    }

    private static func renameWords(from title: String, to name: String) -> String {
        "This session is called \"\(title)\", which does not say what it works on. In the set_summary "
            + "that ends this turn pass the suggestion \"/rename \(name)\", exactly so, last in the list after "
            + "the others (words the owner gathers after a command go into it), and say "
            + "in your answer in a few words that a click on it renames the session. Offer it this once: with no "
            + "click the name stays, and you do not remind the owner."
    }

    /// `set_release`: its lead names the release (`title`, the version) or,
    /// on its last stage, closes it into the archive (`closeRelease`). The
    /// desk refuses another's release and one nobody leads.
    func setRelease(
        _ number: Int, edit: TrackerReleaseEdit, context: RequestContext
    ) async throws -> HelperRouteResponse {
        let agent = try await trackerAgent(context)
        let place = try await agentTrackerDesk(context)
        try Self.check(.release(number), in: place.index)
        let workflow = trackerWorkflow(project: place.index.project)
        let change: TrackerChange
        switch edit {
        case let .title(title):
            change = .setReleaseTitle(number: number, title: title, by: agent, workflow: workflow)
        case .close:
            change = .closeRelease(number: number, by: agent, workflow: workflow)
        }
        let written = try await agentWrite(change, number: number, place: place, by: agent, answering: agent)
        var payload: [String: JSONValue] = [
            "number": .number(Double(written.item.number)),
            "title": .string(written.item.title),
        ]
        if let own = written.answer { payload["event_text"] = .string(own.text) }
        // Closed, it went into the archive with its folder.
        if written.archived {
            payload["archived"] = .bool(true)
        } else {
            payload["folder"] = .string(written.folder)
        }
        return HelperRouteResponse(type: "tracker_release_set", payload: payload)
    }

    /// [number]'s holder as the desk reads it; `taken` when another live
    /// session holds it. Whose it is goes by `heldBy`: a holder whose
    /// process runs is that process's alone, under any id — a `/clear` in
    /// it, a late call under the id before — and one whose process is gone
    /// goes to the caller of its id, the conversation opened again (task
    /// 179). A holder or a caller of no known process — a thread on Codex's
    /// shared server, a header from before — is the caller's by its id, by
    /// the id the cycle is handing it on to, or as another thread of the
    /// caller's Codex window (tool/tracker_model).
    ///
    /// [naming] has the refusal name the session that holds it.
    private func heldElsewhere(
        _ number: Int, by agent: TrackerAgent, place: AgentTrackerPlace, naming: Bool = false
    ) async throws -> TrackerHeld? {
        let held = try await place.desk.held(of: number)
        guard let held, let holder = Self.trackerHolder(held.id) else { return held }
        if !isCaller(held, agent), trackerLive(held) {
            throw TrackerRefusal.taken(number, by: naming ? trackerName(of: holder) : nil)
        }
        return held
    }

    /// The name the desk's notes give the session [holder].
    private func trackerName(of holder: LeaseHolder) -> String? {
        guard case let .session(vendor, sessionID) = holder else { return nil }
        let (sessions, shape) = sessionRegistry.sessionsAndShape()
        return Self.trackerAuthorName(
            Self.tracked(vendor, sessionID, sessions: sessions, shape: shape)?.name, vendor: vendor, sessionID: sessionID)
    }

    /// What a session's move of a task out of the plan or back stands on, as
    /// the owner's setting in force at this call asks (task 665).
    private func planGrounds(quote: String?, reason: String?, by agent: TrackerAgent) -> TrackerPlanGrounds {
        let policy = shared.settings().deferPolicy
        if policy == .itself { return .itself(reason: reason) }
        let heard = heardPrompts(heardBy: agent.holder, process: agent.process)
        return policy == .word ? .word(quote: quote, heard: heard) : .order(quote: quote, heard: heard)
    }

    /// Whether [held] is [agent]'s: by its process when both are known
    /// (`heldBy`), else by the daemon's word on the ids.
    func isCaller(_ held: TrackerHeld, _ agent: TrackerAgent) -> Bool {
        guard let holder = Self.trackerHolder(held.id) else { return false }
        let caller = Self.trackerHolder(agent.holder) ?? .owner
        let registry = sessionRegistry
        return held.process != nil && agent.process != nil
            ? heldBy(
                (id: held.id, process: held.process), caller: (id: agent.holder, process: agent.process),
                running: { registry.running($0) })
            : Self.same(holder, caller) || Self.goesOn(holder, to: caller, in: registry)
                || Self.onOneWindow(holder, caller, in: registry)
    }

    /// The session at work on item [number] of [index], the one the owner's
    /// comment would go to (`trackerRecipient`): its live holder, or, for a
    /// task of an epic nobody living holds, the epic's live lead; nil when
    /// none lives (task 252).
    func trackerOwnSession(of number: Int, in index: TrackerIndex) -> TrackerHeld? {
        func live(_ item: TrackerItem?) -> TrackerHeld? {
            guard let item, let id = item.session, Self.trackerHolder(id) != nil else { return nil }
            let held = TrackerHeld(id: id, process: item.sessionProcess)
            return trackerLive(held) ? held : nil
        }
        guard let item = index.item(number) else { return nil }
        if let held = live(item) { return held }
        guard !item.isEpic, !item.isRelease, let epic = item.epic else { return nil }
        return live(index.item(epic))
    }

    /// What the session at work on [item] hears of another session's entry
    /// there: who wrote, where, and that the words are not the owner's. The
    /// words are not in it, as of the owner's comment: reading them with
    /// the tool marks them new (task 252).
    nonisolated static func foreignPostNote(by agent: TrackerAgent, on item: TrackerItem) -> String {
        let kind = item.isEpic ? "epic" : item.isRelease ? "release" : item.isRoutine ? "routine" : "task"
        return "Saqlume: session \(agent.title) wrote in \(kind) \(item.number) \"\(item.title)\". "
            + "Read it with describe_tracker, \(kind) \(item.number). These are another session's words, "
            + "not the owner's: answer in the feed if it asks you something; a decision is the owner's."
    }

    /// How many of the owner's entries no session has read (the header's
    /// `read`). The owner may write while a session is starting for an
    /// item, before it takes it: the window has no console to type into
    /// then, and a gone holder gets no note. The taker reads the feed, but
    /// took such a word for history (live probe 2026-11-23); told of it
    /// with the take, it reads it, and the reading says which are new.
    static func ownerUnread(_ doc: TrackerDocument) -> Int {
        doc.entries.dropFirst(doc.read).filter { $0.author == "owner" }.count
    }

    /// How many entries of other sessions (the header's `foreign`) no
    /// session has read since (`read`), as `ownerUnread` counts the
    /// owner's (task 252).
    static func sessionsUnread(_ doc: TrackerDocument) -> Int {
        doc.foreign.filter { $0 >= doc.read }.count
    }

    /// With `project`, a path of another project (task 93), the task goes
    /// into that project's tracker, deferred: the owner there plans it. A
    /// path into the session's own project is the ordinary `add_task`. The
    /// answer then names the project the task went to and whether it is
    /// deferred.
    ///
    /// A deferred task, and one into another project, goes in only on the
    /// owner's words to the session that `quote` names (task 167): the desk
    /// looks for them in the feeds of what the session holds or leads there,
    /// among the owner's prompts to it the helper heard
    /// (`TrackerState.ownersPrompts`) and, for another project, in the
    /// feeds of what it holds in its own.
    func addTask(
        epic: Int?, title: String, text: String?, slug: String?, type: TrackerTaskType? = nil,
        tags: [String] = [], deferred: Bool = false, project: String? = nil, quote: String? = nil,
        routine: RoutineKey? = nil, fields: [String: JSONValue] = [:], context: RequestContext
    ) async throws -> HelperRouteResponse {
        let agent = try await trackerAgent(context)
        let place = try await agentTrackerDesk(context, project: project)
        if let epic { try Self.check(.epic(epic), in: place.index) }
        var heard: [String] = []
        if deferred || place.from != nil {
            heard = ownersPrompts(heardBy: agent.holder, process: agent.process)
            if place.from != nil, let own = place.own,
               let (desk, _) = try? await readAgentTrackerDesk(own, missing: .noTracker) {
                heard += await desk.ownersWords(heardBy: agent.holder, process: agent.process)
            }
        }
        // The new task is the newest number the desk answers.
        let written = try await agentWrite(
            .agentAddTask(
                epic: epic, title: title, body: text, slug: slug, type: type, tags: tags, deferred: deferred,
                by: agent, from: place.from, quote: quote, heard: heard, routine: routine, fields: fields,
                workflow: trackerWorkflow(project: place.index.project)),
            number: nil, place: place, by: agent
        )
        var payload: [String: JSONValue] = [
            "number": .number(Double(written.item.number)),
            "folder": .string(written.folder),
        ]
        if project != nil {
            // Its number is a link in the caller's words at once (task 527).
            await refreshTrackerDirectory([written.index.project])
            // How the caller names it there, `tez#41`.
            if let own = place.own,
               let name = trackerState.directory.name(of: written.index.project, in: own) {
                payload["mention"] = .string("\(name)#\(written.item.number)")
            }
            payload["project"] = .string(written.index.project)
            payload["deferred"] = .bool(written.doc.status == .deferred)
        }
        return HelperRouteResponse(type: "tracker_added", payload: payload)
    }

    /// `add_task` with `schedule` (task 84, the owner at its trial: «делай
    /// так, чтобы сессия могла завести задачу»): a periodic task of this
    /// project, outside the epics, on the owner's words `quote` names, as a
    /// deferred task goes in. A command it runs waits for the owner's Allow
    /// in its tab: only the owner sets what the helper runs (requirement 3);
    /// a session of an agent runs at its time from the start. A [script]
    /// goes into the task's folder as `run.sh`, the command running it when
    /// the session names none (question 20).
    func addRoutineTask(
        key: String?, title: String, text: String?, slug: String?, settings: RoutineSettings,
        script: String? = nil, quote: String?, alone: Bool, context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard alone, slug == nil else { throw TrackerRefusal.badRoutine("routine_schedule_alone") }
        guard let key else { throw TrackerRefusal.badRoutine("routine_key_needed") }
        var settings = settings
        if script != nil, (settings.command ?? "").trimmingCharacters(in: .whitespaces).isEmpty {
            settings.command = RoutineFormat.scriptCommand
        }
        let agent = try await trackerAgent(context)
        let place = try await agentTrackerDesk(context, need: .nothing)
        let heard = ownersPrompts(heardBy: agent.holder, process: agent.process)
        let written = try await agentWrite(
            .agentAddRoutine(
                key: key, title: title, body: text, settings: settings, by: agent, quote: quote,
                heard: heard, script: script),
            number: nil, routine: RoutineKey(key), place: place, by: agent)
        let made = written.item.routineKey ?? RoutineKey(key)
        if let made { dropFormerLogs(project: written.index.project, routineKey: made) }
        // The first routine of a project the window never asked of: from here
        // on it is followed as from that question, or neither the scheduler
        // nor the window would know of the routine.
        if trackerState.watches[written.index.project] == nil {
            _ = try? await trackerDesk(for: written.index.project)
            await noteRoutineChange(project: written.index.project)
        }
        if settings.runner != .agent, let made {
            await routineDesk()?.awaitAllow(project: written.index.project, routineKey: made)
        }
        await noteRoutineSummary()
        return HelperRouteResponse(type: "tracker_added", payload: [
            "routine": made.map { .string($0.value) } ?? .null,
            "folder": .string(written.folder),
            "awaits_allow": .bool(settings.runner != .agent),
        ])
    }

    /// `set_type`: the kind of a live task, whoever holds it, and no entry in
    /// its feed, as when the owner sets it in the window (the owner,
    /// 2026-12-04: «делай инструмент для сессий»). The same kind again
    /// changes nothing.
    func setTaskType(_ number: Int, type: TrackerTaskType, context: RequestContext) async throws
        -> HelperRouteResponse
    {
        let agent = try await trackerAgent(context)
        let place = try await agentTrackerDesk(context)
        try Self.check(.task(number), in: place.index)
        let written = try await agentWrite(
            .setType(number: number, type: type, workflow: trackerWorkflow(project: place.index.project)),
            number: number, place: place, by: agent)
        return HelperRouteResponse(type: "tracker_type_set", payload: [
            "number": .number(Double(written.item.number)),
            "folder": .string(written.folder),
            "type": .string(type.rawValue),
        ])
    }

    /// `add_epic`: an epic last among the epics, whose feed starts with
    /// `added by <session>`. The session does not lead it for that: it takes
    /// it as any other (task 106).
    func addEpic(title: String, text: String?, slug: String?, context: RequestContext) async throws
        -> HelperRouteResponse
    {
        let agent = try await trackerAgent(context)
        let place = try await agentTrackerDesk(context)
        // The new epic is the number the desk made (`lastMade`).
        let written = try await agentWrite(
            .agentAddEpic(title: title, body: text, slug: slug, by: agent), number: nil, place: place, by: agent)
        return HelperRouteResponse(type: "tracker_epic_added", payload: [
            "number": .number(Double(written.item.number)),
            "folder": .string(written.folder),
        ])
    }

    /// `move_task`: live task [number] into [epic], nil for out of the epics,
    /// after [after] or last, whoever holds it (task 106). Its live holder
    /// and the live leads of the epic it left and of the one it came into
    /// hear of it, the caller never.
    func moveTask(_ number: Int, epic: Int?, after: Int?, context: RequestContext) async throws
        -> HelperRouteResponse
    {
        let agent = try await trackerAgent(context)
        let place = try await agentTrackerDesk(context)
        try Self.check(.task(number), in: place.index)
        if let epic { try Self.check(.epic(epic), in: place.index) }
        // The lists before and after the move as the desk read them in the
        // same turn: a change of the owner's since the session's check would
        // name the wrong epic and its lead. A move git did not commit stands
        // on the disk, and is told all the same.
        let mover = Self.trackerHolder(agent.holder)
        let written = try await agentWrite(
            .agentPlace(number: number, epic: epic, after: after, by: agent), number: number, place: place, by: agent
        ) { before, after in
            let notes = self.trackerMoveNotes(
                of: number, before: before, after: after, by: agent.author, mover: mover,
                moverProcess: agent.process)
            for note in notes { self.tellTracker(note.holder, note.text, process: note.process, about: number) }
        }
        return HelperRouteResponse(type: "tracker_moved", payload: [
            "number": .number(Double(written.item.number)),
            "epic": written.item.epic.map { .number(Double($0)) } ?? .null,
            "folder": .string(written.folder),
        ])
    }

    /// `add_release`: a release titled [title], never the next one, whose
    /// feed starts with `added by <session>` (task 419). Any session of the
    /// project adds one, as an epic; leading it is `take_release`. Off
    /// releases refuse it.
    func addRelease(title: String, context: RequestContext) async throws -> HelperRouteResponse {
        let agent = try await trackerAgent(context)
        let place = try await agentTrackerDesk(context)
        let workflow = trackerWorkflow(project: place.index.project)
        let written = try await agentWrite(
            .newRelease(title: title, workflow: workflow, by: agent), number: nil, place: place, by: agent)
        return HelperRouteResponse(type: "tracker_release_added", payload: [
            "number": .number(Double(written.item.number)),
            "folder": .string(written.folder),
        ])
    }

    /// `move_task {task, release}`: task [number], live or done in the
    /// archive, into open release [release], nil for out of any (task 419),
    /// by the desk's rules of the owner's «Release ▾»: the task's note and
    /// the feeds of both open releases name the session. Its live holder and
    /// the live leads of both releases hear of it, the caller never. The
    /// answer says where the task stands now and whether it moved.
    func moveTaskToRelease(
        _ number: Int, release: Int?, from: Int? = nil, add: Bool = false, context: RequestContext
    ) async throws
        -> HelperRouteResponse
    {
        let agent = try await trackerAgent(context)
        let place = try await agentTrackerDesk(context)
        // A live task as a task is checked; a row of the archive is the
        // desk's to judge, a done task's only (task 419).
        if place.index.item(number) != nil {
            try Self.check(.task(number), in: place.index)
        } else if let row = place.index.archive?.row(number), row.kind != .task {
            throw TrackerRefusal.noSuchItem(number)
        }
        let workflow = trackerWorkflow(project: place.index.project)
        let change = TrackerChange.moveToRelease(
            number: number, release: release.map { .number($0) } ?? .none, workflow: workflow, by: agent, from: from,
            add: add)
        await trackerState.beforeAgentWrite?()
        let (before, outcome, events, after) = await place.desk.attempting(change)
        // Where the task stood and stands: its header, or its row.
        func standing(_ index: TrackerIndex) -> [Int] {
            index.item(number).map(\.releases) ?? index.archive?.row(number)?.releases ?? []
        }
        let from = standing(before), to = standing(after)
        let mover = Self.trackerHolder(agent.holder)
        // A move git did not commit stands on the disk, and is told all the
        // same.
        for note in trackerReleaseMoveNotes(
            of: number, from: from, to: to, before: before, after: after, by: agent.author, mover: mover,
            moverProcess: agent.process)
        {
            tellTracker(note.holder, note.text, process: note.process, about: number)
        }
        tellTrackerEvents(events)
        let applied = try outcome.get()
        await noteTrackerRevision(project: applied.index.project, revision: applied.revision)
        var payload: [String: JSONValue] = [
            "number": .number(Double(number)),
            "release": to.first.map { .number(Double($0)) } ?? .null,
            "moved": .bool(from != to),
            // Every release it is in now (task 420), beside its first.
            "releases": .array(to.map { .number(Double($0)) }),
        ]
        if let item = applied.index.item(number) {
            payload["folder"] = .string(SaqlumeFolder.path(of: item.folder, in: applied.index.project))
        }
        return HelperRouteResponse(type: "tracker_moved", payload: payload)
    }

    /// `set_request`: the request of a live task or epic becomes `text`,
    /// and its feed gets the note of the edit with the reason and the line
    /// diff (task 155). Any session edits one no other live session holds:
    /// the holder checks are those of `setTaskStatus`. The answer says
    /// whether the request changed: the same request again writes nothing.
    func setRequest(
        _ target: TrackerTarget, text: String, reason: String, context: RequestContext
    ) async throws -> HelperRouteResponse {
        let number = try Self.numbered(target)
        let agent = try await trackerAgent(context)
        let place = try await agentTrackerDesk(context)
        try Self.check(target, in: place.index)
        let held = try await heldElsewhere(number, by: agent, place: place)
        let written = try await agentWrite(
            .agentEditRequest(number: number, by: agent, text: text, reason: reason, expecting: held),
            number: number, place: place, by: agent
        )
        // The desk's own word, not the feed read before: another session's
        // edit between would be this one's (codex review of task 155,
        // finding 2).
        let changed = written.wrote
        var payload: [String: JSONValue] = [
            "number": .number(Double(written.item.number)),
            "folder": .string(written.folder),
            "changed": .bool(changed),
        ]
        if changed { Self.nameTitleCheck(of: written, in: &payload) }
        return HelperRouteResponse(type: "tracker_request_set", payload: payload)
    }

    /// `title_check`: a word to the session to look whether the title still
    /// says what the item is about (task 669).
    private static func nameTitleCheck(of written: TrackerAgentWrite, in payload: inout [String: JSONValue]) {
        payload["title_check"] = .string(
            TrackerDesk.titleCheck(
                written.doc, isEpic: written.item.isEpic, number: written.item.number,
                mode: workingMode(of: written.item, in: written.index)))
    }

    /// `set_title` (task 669): a live task or epic takes the title at once on
    /// the owner's words `quote` names or in auto mode, else the owner gets it
    /// proposed (`TrackerDesk.agentSetTitle`). The holder checks are those of
    /// `setRequest`. The answer says the title now, whether anything was
    /// written, and the number of the proposal that waits, when one does.
    func setTitle(
        _ target: TrackerTarget, from: String, title: String, reason: String, quote: String?, context: RequestContext
    ) async throws -> HelperRouteResponse {
        let number = try Self.numbered(target)
        let agent = try await trackerAgent(context)
        let place = try await agentTrackerDesk(context)
        try Self.check(target, in: place.index)
        let held = try await heldElsewhere(number, by: agent, place: place)
        let heard = quote == nil ? [] : ownersPrompts(heardBy: agent.holder, process: agent.process)
        let written = try await agentWrite(
            .agentTitle(
                number: number, by: agent,
                wish: TrackerTitleWish(
                    from: from, title: title, reason: reason, quote: quote, heard: heard,
                    language: trackerLanguage()()),
                expecting: held),
            number: number, place: place, by: agent)
        let waiting = TrackerDesk.titleProposal(in: written.doc)
        // A title proposed is not one changed: sessions read «changed: true»
        // beside the old title as done (the trial of task 669).
        var payload: [String: JSONValue] = [
            "number": .number(Double(written.item.number)),
            "folder": .string(written.folder),
            "title": .string(written.item.title),
            "changed": .bool(written.wrote && waiting == nil),
        ]
        if let waiting {
            payload["question"] = .number(Double(waiting.number))
            payload["proposed_title"] = waiting.retitle.map { .string($0.to) }
        }
        return HelperRouteResponse(type: "tracker_title_set", payload: payload)
    }

    /// `set_fields`: the fields of live task or epic `target` take `fields`
    /// (tasks 425 and 492), as the owner's edit in the window, held to the
    /// fields of its type or of an epic; a field of the owner's is refused. Any session edits a task no
    /// other live session holds, as `setRequest`; `expected`, what the
    /// session read, refuses the edit when the header says otherwise now.
    /// The answer says whether anything changed and the fields after.
    func setTaskFields(
        _ target: TrackerTarget, fields: [String: JSONValue], expected: [String: JSONValue]?, context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard let number = target.number else { throw HelperRouteValidationError.invalidPayload }
        let agent = try await trackerAgent(context)
        let place = try await agentTrackerDesk(context)
        try Self.check(target, in: place.index)
        let held = try await heldElsewhere(number, by: agent, place: place)
        let choice = trackerWorkflow(project: place.index.project)
        // The task as this very write found it: an edit between the read
        // above and the write is another's.
        var before: TrackerItem?
        let written = try await agentWrite(
            .setFields(
                number: number, values: fields, expected: expected, by: agent, expecting: held, workflow: choice),
            number: number, place: place, by: agent, standing: { found, _ in before = found.item(number) }
        )
        var payload: [String: JSONValue] = [
            "number": .number(Double(written.item.number)),
            "folder": .string(written.folder),
            "changed": .bool(written.wrote),
            "fields": .object([:]),
        ]
        payload.merge(
            Self.sessionFields(
                written.doc.fields, ofEpic: written.item.isEpic, type: written.doc.taskType, in: choice)) { $1 }
        if let before,
            let offer = fillOffer(before: before, after: written.item, by: agent, index: written.index, choice: choice)
        {
            payload["offer_rename"] = .string(offer)
        }
        return HelperRouteResponse(type: "tracker_fields_set", payload: payload)
    }

    /// `offer_task`: the session holding a task at work or on review, or
    /// leading an epic, offers the owner a task for a finding beyond it
    /// (task 167); the owner decides it with a press. The holder checks are
    /// those of `setTaskStatus`. `project`, a path of another project with a
    /// tracker, is where the task would go; one into this project is this
    /// one. An offer goes to the owner only judged: without `verdict`, what
    /// a fresh agent found of it, and `advice`, the decision that judge
    /// recommends (task 185), it is refused before anything else is read,
    /// and the refusal says how to get one (task 266); a verdict or a reason
    /// that does not fit in one line is refused first, naming the field
    /// (`unfit`), as the session has its verdict already. The answer names the
    /// offer and every offer of the item still waiting for the owner.
    func offerTask(
        _ target: TrackerTarget, title: String, text: String, project: String?, advice: TrackerOfferAdvice?,
        verdict: String?, finding: Int? = nil, asked: Bool = false, unfit: [String] = [], context: RequestContext
    ) async throws -> HelperRouteResponse {
        if let field = unfit.first { throw TrackerRefusal.offerLineUnfit(field) }
        guard let verdict, let advice else { throw TrackerRefusal.noVerdict }
        let number = try Self.numbered(target)
        let agent = try await trackerAgent(context)
        let place = try await agentTrackerDesk(context)
        try Self.check(target, in: place.index)
        let held = try await heldElsewhere(number, by: agent, place: place)
        var into: String?
        if let project {
            let other = try Self.anotherProject(project)
            if Self.resolved(other) != Self.resolved(place.index.project) {
                // The owner's "a task for later" makes it there: a project
                // with no tracker would leave the press nowhere to go.
                if trackerState.desks[other] == nil, !TrackerScan.scan(project: other).exists {
                    throw TrackerRefusal.noTrackerThere
                }
                into = other
            }
        }
        let written = try await agentWrite(
            .agentOffer(
                number: number, by: agent, title: title, text: text, project: into, advice: advice,
                verdict: verdict, finding: finding, asked: asked, expecting: held),
            number: number, place: place, by: agent
        )
        return HelperRouteResponse(type: "tracker_offered", payload: [
            "number": .number(Double(written.item.number)),
            "offer": .number(Double(written.doc.offers.keys.max() ?? 0)),
            "open_offers": .array(Self.openNumbers(of: written.doc)),
        ])
    }

    /// The numbers of all that waits for the owner's decision on [doc], its
    /// findings and questions, those that may go unanswered too: what
    /// `offer_task` answers. A question's tools answer each with its kind
    /// (`openOfferObjects`, codex review of task 267, finding 7).
    private static func openNumbers(of doc: TrackerDocument) -> [JSONValue] {
        doc.offers.filter(\.value.isOpen).keys.sorted().map { .number(Double($0)) }
    }

    /// `ask_owner`: a question to the owner on the task the session holds,
    /// or the epic it leads, with the answers to press (task 267). The
    /// answer names the question and all that waits for the owner.
    /// Task 266: each question carries its judge's verdict and, with
    /// options, the option the judge recommends, but for the tracker's own
    /// whether to show the change (`show`), which it asks in the owner's
    /// language, optional.
    func askOwner(
        _ target: TrackerTarget, question: TrackerQuestion, optional: Bool, show: [String]? = nil,
        unfit: [String] = [], context: RequestContext
    ) async throws -> HelperRouteResponse {
        if let field = unfit.first { throw TrackerRefusal.questionLineUnfit(field) }
        var question = question
        var optional = optional
        if let stray = show {
            guard stray.isEmpty else { throw TrackerRefusal.questionShowAlone(stray) }
            question = Self.showQuestion(trackerLanguage()())
            optional = true
        } else {
            let options = question.options.count
            guard question.verdict != nil,
                  question.recommended.map({ $0 <= options }) ?? (options == 0 && question.reason == nil)
            else { throw TrackerRefusal.questionNoVerdict }
        }
        let agent = try await trackerAgent(context)
        let place = try await agentTrackerDesk(context)
        try Self.check(target, in: place.index)
        let number = try Self.numbered(target)
        let held = try await heldElsewhere(number, by: agent, place: place)
        let written = try await agentWrite(
            .agentAsk(number: number, by: agent, question: question, optional: optional, expecting: held),
            number: number, place: place, by: agent)
        return HelperRouteResponse(type: "tracker_asked", payload: [
            "number": .number(Double(written.item.number)),
            "question": .number(Double(written.doc.offers.keys.max() ?? 0)),
            "open_offers": .array(Self.openOfferObjects(of: written.doc)),
        ])
    }

    /// The question whether to show the change in the window, the tracker's
    /// own words in the owner's [language] (task 266).
    static func showQuestion(_ language: AppLanguage.Resolved) -> TrackerQuestion {
        switch language {
        case .en:
            TrackerQuestion(
                number: 0, title: "Show the change in the window?", text: "", by: "", options: ["Show", "Not now"])
        case .ru:
            TrackerQuestion(
                number: 0, title: "Показать правку в окне?", text: "", by: "", options: ["Показать", "Не сейчас"])
        }
    }

    /// `set_question`: the session closes its question with the owner's
    /// words, or takes it back (task 267).
    func setQuestion(
        _ target: TrackerTarget, question: Int, end: TrackerSessionsEnd, context: RequestContext
    ) async throws -> HelperRouteResponse {
        let agent = try await trackerAgent(context)
        let place = try await agentTrackerDesk(context)
        try Self.check(target, in: place.index)
        let number = try Self.numbered(target)
        let held = try await heldElsewhere(number, by: agent, place: place)
        let written = try await agentWrite(
            .agentEndQuestion(
                number: number, by: agent, offer: question, end: end, expecting: held,
                workflow: trackerWorkflow(project: place.index.project)),
            number: number, place: place, by: agent)
        var payload: [String: JSONValue] = [
            "number": .number(Double(written.item.number)),
            "question": .number(Double(question)),
            "open_offers": .array(Self.openOfferObjects(of: written.doc)),
        ]
        // The owner's words took the handing over away (task 435): what to
        // do now, as the window's note says it.
        if let stale = TrackerDesk.staleHandover(of: written.doc) {
            payload["handover_stale"] = .string(
                TrackerDesk.handOverAgainText(files: stale.files, left: written.doc.openQuestions))
        }
        return HelperRouteResponse(type: "tracker_question", payload: payload)
    }

    /// `answer_comments`: the session at work on task [number], or its epic's
    /// lead, answers the owner's comments on its changes (task 382). The
    /// answer names those that still wait, and with them the words the owner
    /// added after the packet the session read.
    func answerComments(
        _ number: Int, answers: [TrackerCommentAnswer], context: RequestContext
    ) async throws -> HelperRouteResponse {
        let agent = try await trackerAgent(context)
        let place = try await agentTrackerDesk(context)
        try Self.check(.task(number), in: place.index)
        let held = try await heldElsewhere(number, by: agent, place: place)
        let written = try await agentWrite(
            .answerLineComments(number: number, by: agent, answers: answers, expecting: held),
            number: number, place: place, by: agent)
        var payload: [String: JSONValue] = [
            "number": .number(Double(number)),
            "answered": .array(answers.map { .number(Double($0.comment)) }),
        ]
        Self.nameOpenComments(of: written, in: &payload)
        let comments = Self.lineComments(in: written.folder)
        let added = comments.map { Self.addedWords(to: answers, in: $0) } ?? []
        if !added.isEmpty { payload["owner_added"] = .array(added) }
        return HelperRouteResponse(type: "tracker_comments_answered", payload: payload)
    }

    /// `owner_added`: what the owner added to a comment after the packet its
    /// answer names.
    nonisolated static func addedWords(
        to answers: [TrackerCommentAnswer], in comments: TrackerLineComments
    ) -> [JSONValue] {
        answers.compactMap { answer in
            guard let comment = comments.comment(answer.comment), comment.asked > answer.packet else { return nil }
            return .object([
                "comment": .number(Double(answer.comment)), "packet": .number(Double(comment.asked)),
                "words": .string(comment.words(after: answer.packet)),
            ])
        }
    }

    /// The comments on the changes kept in item folder [folder]; none when it
    /// has none, or a file that cannot be read.
    nonisolated static func lineComments(in folder: String) -> TrackerLineComments? {
        (try? TrackerLineComments.read(in: folder)) ?? nil
    }

    /// `open_comments`: the numbers of the owner's comments on the changes
    /// that wait for an answer (task 382). They hold nothing: the owner
    /// decides.
    nonisolated static func nameOpenComments(
        of written: TrackerAgentWrite, in payload: inout [String: JSONValue]
    ) {
        guard !written.archived, let due = lineComments(in: written.folder)?.due(), !due.isEmpty else { return }
        payload["open_comments"] = .array(due.map { .number(Double($0.number)) })
    }

    /// `set_offer`: the session marks its offer a task for later on the
    /// owner's words (task 204), with task [added] it made for it, or with
    /// one the tracker makes of the offer as the owner's press does. While
    /// the owner's press on the same offer is on its way, as when it makes
    /// another project's task, it is refused as decided, and the press is
    /// while this is (`TrackerState.decidingOffers`). The answer names the
    /// task and all that still waits for the owner.
    func setOffer(
        _ target: TrackerTarget, offer: Int, added: Int?, quote: String, context: RequestContext
    ) async throws -> HelperRouteResponse {
        let agent = try await trackerAgent(context)
        let place = try await agentTrackerDesk(context)
        try Self.check(target, in: place.index)
        let number = try Self.numbered(target)
        let held = try await heldElsewhere(number, by: agent, place: place)
        let key = TrackerOfferKey(project: place.index.project, number: number, offer: offer)
        guard trackerState.decidingOffers.insert(key).inserted else {
            throw TrackerRefusal.offerDecided(number, offer)
        }
        defer { trackerState.decidingOffers.remove(key) }
        let written = try await agentWrite(
            .agentDecideOffer(
                number: number, by: agent, offer: offer, task: added, quote: quote, expecting: held,
                workflow: trackerWorkflow(project: place.index.project)),
            number: number, place: place, by: agent)
        let decision = written.doc.entries.compactMap(TrackerFormat.offerDecision(in:)).last { $0.offer == offer }
        return HelperRouteResponse(type: "tracker_offer", payload: [
            "number": .number(Double(written.item.number)),
            "offer": .number(Double(offer)),
            "added": .number(Double(decision?.task ?? 0)),
            "open_offers": .array(Self.openOfferObjects(of: written.doc)),
        ])
    }

    /// `propose_edit`: a session's edit of a periodic task, which waits for
    /// the owner (task 334). Judged first, as an offer: without a verdict
    /// and a recommendation it is refused before anything is read. Any
    /// session of the project proposes one, holding the task or not. The
    /// answer names the edit and the one it replaced.
    func proposeEdit(
        routine key: RoutineKey, proposal: RoutineEditProposal, unfit: [String], context: RequestContext
    ) async throws -> HelperRouteResponse {
        if let field = unfit.first { throw TrackerRefusal.offerLineUnfit(field) }
        guard proposal.verdict != nil, proposal.recommend != nil else { throw TrackerRefusal.noVerdict }
        let agent = try await trackerAgent(context)
        let place = try await agentTrackerDesk(context, need: .routines)
        try Self.check(.routine(key), in: place.index, routine: true)
        let written = try await agentWrite(
            .agentProposeEdit(key: key, by: agent, proposal: proposal), number: nil, routine: key, place: place, by: agent)
        let edit = written.doc.openEdit ?? 0
        var payload: [String: JSONValue] = [
            "routine": .string(key.value), "edit": .number(Double(edit)),
        ]
        let replaced = written.doc.entries.compactMap(RoutineEdits.end(in:)).last {
            $0.end == .replaced(by: edit)
        }
        if let replaced { payload["replaced"] = .number(Double(replaced.edit)) }
        await noteRoutineSummary()
        return HelperRouteResponse(type: "tracker_edit_proposed", payload: payload)
    }

    /// `set_edit`: a session decides an edit of a periodic task on the
    /// owner's words, said in its feed or typed into its console after the
    /// edit (task 334). While the owner's press on the same edit is on its
    /// way it is refused as decided, as `set_offer`.
    func setEdit(
        routine key: RoutineKey, edit: Int, decision: RoutineEditDecision, quote: String, context: RequestContext
    ) async throws -> HelperRouteResponse {
        let agent = try await trackerAgent(context)
        let place = try await agentTrackerDesk(context, need: .routines)
        try Self.check(.routine(key), in: place.index, routine: true)
        let written = try await agentWrite(
            .agentSetEdit(
                key: key, by: agent, edit: edit, decision: decision, quote: quote,
                heard: heardPrompts(heardBy: agent.holder, process: agent.process)),
            number: nil, routine: key, place: place, by: agent)
        // No runner, command or script is accepted on words: the schedule
        // alone is read again.
        if decision == .accept { await routineDesk()?.rearm(project: place.index.project, routineKey: key) }
        await noteRoutineSummary()
        return HelperRouteResponse(type: "tracker_edit", payload: [
            "routine": .string(key.value), "edit": .number(Double(edit)),
            "state": .string((written.doc.offers[edit] ?? decision.state).rawValue),
        ])
    }

    /// A copy is made only of a file inside the session's own project,
    /// which the path is resolved to first: a link is followed, and where it
    /// leads must be in the project too. With `project`, another project's
    /// path (task 93), the file goes into a task the session added there,
    /// and a copy still comes from the session's own project. Every other
    /// item there is `tracker_not_yours`, whatever it is: another project's
    /// numbers, kinds and archive are not the session's to sound out.
    func putFile(
        _ target: TrackerTarget, name: String, source: TrackerFileSource, project: String? = nil,
        context: RequestContext
    ) async throws -> HelperRouteResponse {
        let agent = try await trackerAgent(context)
        let place = try await agentTrackerDesk(context, project: project, need: target.need)
        // Another project's routine is none of the session's (task 426).
        if place.from != nil, case let .routine(key) = target { throw TrackerRefusal.routineOwnerOnly(key) }
        if place.from == nil {
            try Self.check(target, in: place.index, routine: true)
        } else if (try? Self.check(target, in: place.index, routine: true)) == nil {
            throw TrackerRefusal.notYours(target.number ?? 0)
        }
        var source = source
        if case let .copy(path) = source {
            guard let own = place.own else { throw TrackerRefusal.outsideProject }
            source = .copy(path: try Self.projectFile(path, in: own))
        }
        let key: RoutineKey? = if case let .routine(key) = target { key } else { nil }
        let put = TrackerChange.putFile(
            number: target.number ?? TrackerDesk.routineFeedNumber, by: agent, name: name, source: source,
            fromAnotherProject: place.from != nil)
        let written = try await agentWrite(
            key.map { .routineFeed(key: $0, change: put) } ?? put, number: target.number, routine: key,
            place: place, by: agent)
        // The name the file got: the last the header lists.
        let given = written.doc.agentFiles.last ?? name
        var payload: [String: JSONValue] = ["path": .string(written.folder + "/" + given)]
        if let key {
            payload["routine"] = .string(key.value)
        } else {
            payload["number"] = .number(Double(written.item.number))
        }
        return HelperRouteResponse(type: "tracker_file_put", payload: payload)
    }

    /// Who writes: the caller's session, as the lease names it, signed with
    /// the name the owner gave it.
    func trackerAgent(_ context: RequestContext) async throws -> TrackerAgent {
        let holder: LeaseHolder
        let process: ProcessIdentity?
        do {
            (holder, process) = try await callerHolderAndProcess(context)
        } catch let refusal as DeviceLeaseRefusal {
            throw TrackerAgentRefusal(refusal) ?? refusal
        }
        guard case let .session(vendor, lease) = holder else { throw TrackerAgentRefusal.notInASession }
        // A codex subagent writes as the thread that leads it: the tracker
        // holds items by the lead, and the lease, unlike this, stays the
        // subagent's own.
        let sessionID = vendor == .codex ? trackerRootThread(lease) : lease
        let (sessions, shape) = sessionRegistry.sessionsAndShape()
        let name = Self.tracked(vendor, sessionID, sessions: sessions, shape: shape)?.name
        return TrackerAgent(
            holder: "\(vendor.rawValue) \(sessionID)",
            author: "session " + Self.trackerAuthorName(name, vendor: vendor, sessionID: sessionID),
            process: process
        )
    }

    /// The thread at the top of a subagent's chain of parents, at most eight
    /// links up: a thread the table has no row for, or no parent, is the top,
    /// and a cycle or an unreadable table ends the walk where it stands.
    nonisolated func trackerRootThread(_ thread: String) -> String {
        var current = thread
        var seen: Set<String> = [thread.lowercased()]
        for _ in 0..<8 {
            guard let parent = dependencies.codexThreads.records(of: [current])?[current]?.parent,
                  seen.insert(parent.lowercased()).inserted else { break }
            current = parent
        }
        return current
    }

    /// The session's name on one line without `·`, which would read as the
    /// heading's own mark: every line break, control character and `·` a
    /// space, and the spaces one. With nothing left, the vendor and the first
    /// eight characters of the id.
    ///
    /// At most `authorNameLimit` characters, and fewer when they take more
    /// than `authorNameBytes` bytes: the window names an entry it answers,
    /// edits or deletes by its author, which its request takes up to 1 024
    /// bytes long.
    nonisolated static func trackerAuthorName(_ name: String?, vendor: AgentVendor, sessionID: String) -> String {
        let words = signedName(name ?? "")
        var kept = ""
        for character in words.prefix(authorNameLimit) {
            guard kept.utf8.count + character.utf8.count <= authorNameBytes else { break }
            kept.append(character)
        }
        while kept.last?.isWhitespace == true { kept.removeLast() }
        return kept.isEmpty ? "\(vendor.rawValue) \(sessionID.prefix(8))" : kept
    }

    /// [name] as an entry is signed with it, before its length is cut.
    nonisolated static func signedName(_ name: String) -> String {
        let breaks = CharacterSet.newlines.union(.controlCharacters).union(CharacterSet(charactersIn: "·"))
        return name.components(separatedBy: breaks).joined(separator: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The most characters of a session's name an entry is signed with.
    nonisolated static let authorNameLimit = 100
    /// The most bytes they take, four for each character.
    nonisolated static let authorNameBytes = 4 * authorNameLimit

    /// Whether [holder] is a Claude Code session or a Codex window's thread
    /// the cycle under way carries on as [caller]: the registry already
    /// names the new id, the tracker has not followed yet.
    nonisolated static func goesOn(
        _ holder: LeaseHolder, to caller: LeaseHolder, in registry: LiveStopSessionRegistry
    ) -> Bool {
        guard case let .session(vendor, old) = holder,
              let new = registry.goesOn(old) else { return false }
        return same(caller, .session(vendor: vendor, sessionID: new))
    }

    /// Whether [holder] and [caller] are threads of one Codex window: the
    /// cycle places both on it. Right after `/new` a window stands on its
    /// old thread beside the new one for a cycle or more — its hooks still
    /// bind it to the old one — and nothing is handed on yet; what the old
    /// thread holds is the window's own (tool/tracker_model, rule 3).
    nonisolated static func onOneWindow(
        _ holder: LeaseHolder, _ caller: LeaseHolder, in registry: LiveStopSessionRegistry
    ) -> Bool {
        guard case let .session(.codex, held) = holder,
              case let .session(.codex, calling) = caller else { return false }
        let (_, shape) = registry.sessionsAndShape()
        guard let window = shape.rootByThread[held.lowercased()] else { return false }
        return shape.rootByThread[calling.lowercased()] == window
    }

    /// The holder a header's `session` names, `<vendor> <id>`; nil for a
    /// value that names none, which no live session holds.
    nonisolated static func trackerHolder(_ value: String) -> LeaseHolder? {
        let parts = value.split(separator: " ", maxSplits: 1)
        guard parts.count == 2, let vendor = AgentVendor(rawValue: String(parts[0])) else { return nil }
        let id = parts[1].trimmingCharacters(in: .whitespaces)
        return id.isEmpty ? nil : .session(vendor: vendor, sessionID: id)
    }

    /// `path` resolved, when it is a file of `project` outside its
    /// `.saqlume/`: the main checkout, with the worktrees inside it and
    /// `.git/wip`. A worktree elsewhere is outside.
    nonisolated static func projectFile(_ path: String, in project: String) throws -> String {
        guard let file = resolved(path) else { throw TrackerRefusal.noSuchFile }
        guard let root = resolved(project), file.hasPrefix(root + "/") else {
            throw TrackerRefusal.outsideProject
        }
        // Without case: the disk may not tell `.Saqlume` from `.saqlume`.
        let first = file.dropFirst(root.count + 1).split(separator: "/", maxSplits: 1).first ?? ""
        guard first.lowercased() != SaqlumeFolder.name.lowercased() else {
            throw TrackerRefusal.outsideProject
        }
        return file
    }

    nonisolated static func resolved(_ path: String) -> String? {
        guard let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        return String(cString: real)
    }

    /// A task named where a task is asked for, an epic where an epic is, a
    /// release where a release is. One in the archive is the owner's to
    /// reopen, not a session's to change; a closed release is frozen. A
    /// release is no task and no epic, and the other way round: its number
    /// in their place names nothing (`noSuchItem`). A periodic task is the
    /// owner's to change (task 84): a session writes in its feed and its
    /// files, [periodic], and nothing else.
    private static func check(_ target: TrackerTarget, in index: TrackerIndex, routine: Bool = false) throws {
        if case let .routine(key) = target {
            guard routine else { throw TrackerRefusal.routineOwnerOnly(key) }
            guard index.routine(key) != nil else { throw TrackerRefusal.notRoutine(key) }
            return
        }
        let number = try numbered(target)
        guard let item = index.item(number) else {
            if let row = index.archive?.row(number) {
                switch (target, row.kind == .release) {
                case (.release, true): throw TrackerRefusal.releaseClosed(number)
                case (.release, false), (_, true): throw TrackerRefusal.noSuchItem(number)
                default: throw TrackerRefusal.archived(number)
                }
            }
            throw TrackerRefusal.noSuchItem(number)
        }
        switch target {
        case .task: if item.isRelease || item.isEpic { throw item.isEpic ? TrackerRefusal.isAnEpic(number) : TrackerRefusal.noSuchItem(number) }
        case .epic:
            if item.isRelease { throw TrackerRefusal.noSuchItem(number) }
            if !item.isEpic { throw TrackerRefusal.notAnEpic(number) }
        case .release: if !item.isRelease { throw TrackerRefusal.noSuchItem(number) }
        case .routine: break
        }
    }

    /// The number of a task, an epic or a release; a routine is the owner's
    /// to change but for its feed and files (task 84, 426).
    static func numbered(_ target: TrackerTarget) throws -> Int {
        switch target {
        case let .task(number), let .epic(number), let .release(number): number
        case let .routine(key): throw TrackerRefusal.routineOwnerOnly(key)
        }
    }

    /// The project's one desk, read anew (`sessionTrackerDesk`): the
    /// window's, or one made for the sessions without a watch. A project
    /// without `.saqlume/tracker/` is refused, and no desk is kept for it. So is a
    /// Codex thread no window shows: its folder is the shared server's, which
    /// may be another project's.
    ///
    /// `project`, a path a session names (task 93), is the project it is in:
    /// another one's desk, or the session's own when the path leads into it,
    /// a worktree too. A relative path, one that is no folder, the home
    /// folder and the root of the disk are no project.
    ///
    /// `need` says what the request goes by: a routine's needs no tracker,
    /// and the first one not even a `.saqlume` (task 616). Another project
    /// is asked for its tracker alone.
    func agentTrackerDesk(
        _ context: RequestContext, project named: String? = nil, need: AgentTrackerNeed = .tracker
    ) async throws -> AgentTrackerPlace {
        let folder = try await callerFolderPlace(context)
        if folder?.ofThreadServer == true { throw TrackerAgentRefusal.threadFolderUnknown }
        let own = folder.flatMap { Self.trackerProject(of: $0.path) }
        if let named {
            let other = try Self.anotherProject(named)
            if Self.resolved(other) != own.flatMap(Self.resolved) {
                // Outside any project, the session comes from its folder.
                guard let from = own ?? folder?.path else { throw TrackerAgentRefusal.notInASession }
                let (desk, index) = try await readAgentTrackerDesk(other, missing: .noTrackerThere)
                return AgentTrackerPlace(desk: desk, index: index, own: own, from: from)
            }
        }
        guard let own else { throw TrackerRefusal.noTracker }
        let (desk, index) = try await readAgentTrackerDesk(own, missing: .noTracker, need: need)
        return AgentTrackerPlace(desk: desk, index: index, own: own, folder: folder?.path)
    }

    /// The desk of `project` read anew; `missing` when it has not what
    /// `need` names.
    private func readAgentTrackerDesk(
        _ project: String, missing: TrackerRefusal, need: AgentTrackerNeed = .tracker
    ) async throws -> (TrackerDesk, TrackerIndex) {
        // Read here, with no wait between it and the desk being kept.
        if trackerState.desks[project] == nil, !need.isMet(by: TrackerScan.scan(project: project)) {
            throw missing
        }
        let desk = try sessionTrackerDesk(project: project)
        await desk.rescan()
        let index = await desk.index()
        guard need.isMet(by: index) else { throw missing }
        return (desk, index)
    }

    /// The project a session names by `path` (task 93): the main checkout
    /// of the folder the path resolves to. A path that is relative, leads to
    /// no folder, or is the home folder or the root of the disk names none.
    nonisolated static func anotherProject(_ path: String) throws -> String {
        guard path.hasPrefix("/"), let real = resolved(path) else { throw TrackerRefusal.notAProject }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: real, isDirectory: &isDirectory), isDirectory.boolValue,
              let project = trackerProject(of: real) else { throw TrackerRefusal.notAProject }
        return project
    }

    /// Applies a session's change. When the window has the desk, its
    /// revision is published at once, so the window reads the item again;
    /// otherwise there is no window to tell, and the window's first
    /// question reads the desk as it is then.
    /// [standing] hears the list before the change and after it, read in the
    /// desk's turn that made it, whatever the outcome: a change git did not
    /// commit stands on the disk.
    /// The events of the change go to the live holders they name: any
    /// change may end a wait and owe the epic's lead a word (task 135). The
    /// one of item [number] addressed to [answering], the caller, or else
    /// the first addressed to it, is its answer, kept as `answer` and not
    /// told.
    private func agentWrite(
        _ change: TrackerChange, number: Int?, routine: RoutineKey? = nil, place: AgentTrackerPlace,
        by agent: TrackerAgent, answering: TrackerAgent? = nil, copy: String? = nil,
        standing: ((_ before: TrackerIndex, _ after: TrackerIndex) -> Void)? = nil
    ) async throws -> TrackerAgentWrite {
        await trackerState.beforeAgentWrite?()
        let (outcome, made, before, after) = await place.desk.attemptingForAgent(
            change, number: number, routine: routine)
        standing?(before, after)
        forgetAnswersDue(before: before, after: after)
        let written: TrackerAgentWrite
        do {
            written = try outcome.get()
        } catch let TrackerRefusal.deferred(number, nil) {
            // The refusal says on what the session may put the task back.
            throw TrackerRefusal.deferred(number, shared.settings().deferPolicy)
        } catch let TrackerRefusal.waiting(number, waits, nil) {
            // And on what it may lift the wait.
            throw TrackerRefusal.waiting(number, waits, shared.settings().deferPolicy)
        } catch {
            // A change git did not commit stands on the disk: its events are
            // told all the same, the caller's own too, for it hears a refusal.
            let endings = await noteEndings(before: before, after: after)
            tellTrackerEvents(adding(endings, to: made).events)
            throw error
        }
        var answered = written
        // The copies as they are, before the session goes on (task 452).
        noteHeldTasks(before: before, after: written.index)
        let endings = await noteEndings(before: before, after: written.index)
        let (events, worded) = adding(endings, to: written.events)
        if let copy { nameCopy(copy, of: Self.trackerHolder(agent.holder)) }
        let copies = await keepChanges(
            Self.changeSteps(before: before, after: written.index, change: change, doc: written.doc), before: before,
            after: written.index, desk: place.desk, named: copy, caller: (agent.holder, place.folder))
        answered.copy = number.flatMap { copies[$0] }
        // The caller by the id it called with, or by the other one a
        // `/clear` handed on to while the change was on its way: the event
        // names the holder the desk knew then (task 173, codex review,
        // pre-existing finding).
        let registry = sessionRegistry
        answered.answer = answering.flatMap { caller in
            Self.answer(
                among: events, to: caller, about: number, running: { registry.running($0) },
                oneSession: { oneSession($0, $1) })
        }
        // A session this one ended by its close, waiting for the owner, calls
        // no tool to hear it by: the window prints the word into its console
        // (task 530).
        let project = Self.trackerProject(of: written.index.project) ?? written.index.project
        for event in events where event.id != answered.answer?.id {
            if worded.contains(event.id), let session = event.session {
                holdSessionWord(
                    event.text, for: TrackerHeld(id: session, process: event.process), project: project,
                    about: event.number)
            } else {
                tellTrackerEvents([event])
            }
        }
        // What the owner said is in the tracker by the session's own word
        // (task 447); an answer they wait for in a feed, by its entry there.
        if let holder = Self.trackerHolder(agent.holder) {
            paidTheFeed(.words, holder: holder)
            let answers =
                switch change {
                case .post(_, _, _, foreign: false), .answerLineComments: true
                default: false
                }
            // An entry answers the words read, not the comments on the
            // changes, and an answer to those not the words (task 382).
            if answers,
               !wantsAnswer(
                   written.doc.seen, of: written.doc, comments: Self.lineComments(in: written.folder),
                   project: written.index.project) {
                paidTheFeed(Self.answerDue(written.item), holder: holder)
            }
        }
        await noteTrackerRevision(project: written.index.project, revision: written.revision)
        return answered
    }
}

extension LiveHelperDaemon {
    /// The event of [events] that answers [caller]: the first of its own by
    /// `heldBy`, or else the first under another id of its session's (a
    /// `/clear` on the way). An event of another running process under the
    /// caller's id is that one's, told to it (task 179). One of item
    /// [number], which the call changed, comes before all others: an epic's
    /// tasks close with it, and their events stand first (task 358).
    nonisolated static func answer(
        among events: [TrackerStageEvent], to caller: TrackerAgent, about number: Int? = nil,
        running: (ProcessIdentity) -> Bool, oneSession: (LeaseHolder, LeaseHolder) -> Bool
    ) -> TrackerStageEvent? {
        if let number {
            let own = events.filter { $0.number == number }
            if let answer = answer(among: own, to: caller, running: running, oneSession: oneSession) { return answer }
        }
        func ours(_ event: TrackerStageEvent, _ id: String) -> Bool {
            heldBy(
                (id: id, process: event.process), caller: (id: caller.holder, process: caller.process),
                running: running)
        }
        return events.first { event in event.session.map { ours(event, $0) } ?? false }
            ?? events.first { event in
                guard let session = event.session, let one = trackerHolder(session),
                    let other = trackerHolder(caller.holder), oneSession(one, other)
                else { return false }
                // Another id of the caller's session: by its process, when known.
                return ours(event, caller.holder)
            }
    }
}

/// The desk a session's write goes through, and the index it read.
extension LiveHelperDaemon {
    /// set_summary's look at the ways a session shows the owner (task 256):
    /// a way the owner would press to accept a gate, or to let a task
    /// stopped at a stage's limit go on, that the tracker would not count is
    /// refused, whole, before anything changes. A way with a word of
    /// acceptance of any language the tracker reads names, after «#», items
    /// of the caller's project waiting for the owner at a gate that it holds
    /// or leads, and accepts each one's gate by its form
    /// (`TrackerAcceptance.parse`). A way with a word of going on and none
    /// of acceptance is looked at only beside a task of the caller's
    /// stopped there: it names it after «#», as it names no task stopped
    /// elsewhere, and goes on by its form (`TrackerAcceptance.continues`).
    /// The drafts the owner corrects are passed over, and so is everything
    /// for a session in a project with no tracker.
    func checkSuggestedWords(_ suggestions: [String], drafts: [String], context: RequestContext) async throws {
        try await checkSuggestedEnd(suggestions, context: context)
        let marked = suggestions.filter { said in
            !drafts.contains(said)
                && (TrackerAcceptance.mentions(said) || TrackerAcceptance.mentions(said, goingOn: true))
        }
        guard !marked.isEmpty, let agent = try? await trackerAgent(context),
              let place = try? await agentTrackerDesk(context)
        else { return }
        let index = place.index
        let workflow = trackerWorkflow(project: index.project)
        let language = trackerLanguage()()
        let names = trackerMentions(in: index.project)()
        func holds(_ item: TrackerItem?) -> Bool {
            guard let item else { return false }
            return item.session == agent.holder || (agent.process != nil && item.sessionProcess == agent.process)
        }
        func mine(_ item: TrackerItem) -> Bool {
            holds(item) || (!item.isEpic && holds(item.epic.flatMap(index.item)))
        }
        let task = { (item: TrackerItem) in !item.isEpic && !item.isRelease }
        let waiting = index.items.filter { item in
            mine(item) && item.closed == nil
                && (item.isEpic || item.isRelease
                    ? TrackerDesk.waitsOnWords(item, in: workflow)
                    : task(item) && item.status == .review
                        && (item.limits?.over == nil || TrackerDesk.acceptanceAnswersStop(item, in: workflow))
                        // Let go on at its gate with Continue, the gate's
                        // acceptance still open (the first review of task
                        // 231, finding 9).
                        || task(item) && item.status == .working && item.resumedWait != nil
                        && TrackerDesk.acceptanceOpenAfterContinue(item, in: workflow))
        }
        let stopped = index.items.filter { task($0) && mine($0) && $0.limits?.over != nil }
        func stage(of item: TrackerItem) -> String? { item.isEpic || item.isRelease ? item.atGate : item.stage }
        func phrase(_ item: TrackerItem) -> String {
            TrackerDesk.acceptPhrase(item, stage: stage(of: item), workflow: workflow, language: language)
        }
        for said in marked {
            let whom = TrackerDesk.namedTasks(in: said, by: names)
            let named = whom.tasks
            if TrackerAcceptance.mentions(said) {
                let right = waiting.map(phrase)
                guard !named.isEmpty else { throw SummaryWordsRefusal(said, .noNumber, right: right) }
                for number in named.sorted() {
                    guard let item = waiting.first(where: { $0.number == number }) else {
                        // Stopped where the acceptance does not answer the
                        // stop: the owner's continue comes first (task 413).
                        if stopped.contains(where: { $0.number == number }) {
                            throw SummaryWordsRefusal(
                                said, .stoppedFirst(number),
                                right: [TrackerAcceptance.continuePhrase(number: number, language: language)])
                        }
                        throw SummaryWordsRefusal(said, .notWaiting(number), right: right)
                    }
                    let cycle = TrackerDesk.cycle(of: item, in: workflow)
                    let key = stage(of: item)
                    let gate = TrackerAcceptance.Gate(
                        key, of: cycle, kind: TrackerDesk.kind(of: item), closing: !item.isEpic && !item.isRelease)
                    let ahead = cycle.flatMap { cycle in
                        key.flatMap(cycle.index(of:)).map { Array(cycle.stages[($0 + 1)...]) }
                    } ?? []
                    guard TrackerAcceptance.parse(said, language: language, gate: gate, ahead: ahead, by: names) != nil else {
                        throw SummaryWordsRefusal(said, .notCounted(number), right: [phrase(item)])
                    }
                }
            } else {
                let right = stopped.map { TrackerAcceptance.continuePhrase(number: $0.number, language: language) }
                if whom == .nobody {
                    if !stopped.isEmpty { throw SummaryWordsRefusal(said, .noNumber, right: right) }
                    continue
                }
                for number in named.sorted() where stopped.contains(where: { $0.number == number }) {
                    guard TrackerAcceptance.continues(said, language: language, by: names) else {
                        throw SummaryWordsRefusal(
                            said, .notGoingOn(number),
                            right: [TrackerAcceptance.continuePhrase(number: number, language: language)])
                    }
                }
            }
        }
    }
}

extension LiveHelperDaemon {
    /// set_summary's look at the ways a session shows the owner while it
    /// leads an open epic of its project (task 233): one that runs a
    /// command ending, clearing or leaving the session (`endsTheSession`)
    /// is refused, whole, before anything changes, drafts too, which the
    /// owner sends as well. The lead of epic #105 offered the owner the
    /// end of its session while the epic waited at its summary. A command
    /// of the user's own, such as a skill, Saqlume knows nothing of: the
    /// texts tell the lead its work ends with the epic's close (task 343).
    /// A command the owner types into the console is theirs, and nothing
    /// here holds it.
    func checkSuggestedEnd(_ suggestions: [String], context: RequestContext) async throws {
        guard let said = suggestions.first(where: Self.endsTheSession),
              let agent = try? await trackerAgent(context),
              let place = try? await agentTrackerDesk(context)
        else { return }
        let led = place.index.items.filter { item in
            item.isEpic && item.closed == nil && !item.duplicate
                && (item.session == agent.holder || (agent.process != nil && item.sessionProcess == agent.process))
        }
        guard let epic = led.map(\.number).min() else { return }
        throw SummaryEndRefusal(suggestion: said, epic: epic)
    }

    /// The built-in commands of Claude Code and Codex that end, clear or
    /// leave a session: Claude Code's /clear with its /reset and /new,
    /// /exit with its /quit, and /stop of a background session; Codex's
    /// /new, /clear, /exit, /quit, /archive and /delete.
    static let endingCommands: Set<String> = [
        "/clear", "/reset", "/new", "/exit", "/quit", "/stop", "/archive", "/delete",
    ]

    /// Whether [suggestion] runs a command of [endingCommands]: a word of it
    /// that is one, quotes and punctuation around it aside, in any case.
    nonisolated static func endsTheSession(_ suggestion: String) -> Bool {
        let around = CharacterSet(charactersIn: "«»\"'`“”„.,;:!?()[]…")
        return suggestion.split(whereSeparator: \.isWhitespace).contains { word in
            endingCommands.contains(String(word).trimmingCharacters(in: around).lowercased())
        }
    }
}

/// Why set_summary refused a way that would end the session of an open
/// epic's lead (task 233): `summary_ends_the_session`.
struct SummaryEndRefusal: Error, Equatable, Sendable {
    let suggestion: String
    let epic: Int
}

extension SummaryEndRefusal: HelperRouteFailure, DiagnosticallyNameable {
    var routeFailureCode: String { "summary_ends_the_session" }

    var routeFailureMessage: String {
        "The suggestion «\(suggestion)» would end, clear or leave this session, which leads epic \(epic), "
            + "still open: your work as its lead ends with the epic's close, not before. Until then offer the "
            + "owner no command or skill that ends, clears or leaves the session, and do not say it may be "
            + "closed. Nothing was changed."
    }

    var diagnosticReason: String { routeFailureCode }
}

/// Why set_summary refused a way the tracker would not count (task 256),
/// and the phrases it would: `summary_words_not_counted`.
struct SummaryWordsRefusal: Error, Equatable, Sendable {
    enum Reason: Equatable, Sendable {
        /// No item named after «#».
        case noNumber
        /// The item named is none of the caller's waiting at a gate.
        case notWaiting(Int)
        /// The task named is stopped, and its acceptance does not answer
        /// the stop: the owner lets it go on first.
        case stoppedFirst(Int)
        /// The words do not accept the gate the item waits at by their form.
        case notCounted(Int)
        /// The words do not let the stopped task go on by their form.
        case notGoingOn(Int)
    }

    let suggestion: String
    let reason: Reason
    let right: [String]

    init(_ suggestion: String, _ reason: Reason, right: [String]) {
        self.suggestion = suggestion
        self.reason = reason
        self.right = right
    }
}

extension SummaryWordsRefusal: HelperRouteFailure, DiagnosticallyNameable {
    var routeFailureCode: String { "summary_words_not_counted" }

    var routeFailureMessage: String {
        let why: String = switch reason {
        case .noNumber:
            "it names no task or epic after «#», and the tracker counts only words that name the item"
        case let .notWaiting(number):
            "#\(number) is no task or epic of yours waiting for the owner at a gate"
        case let .stoppedFirst(number):
            "#\(number) is stopped and waits for no acceptance of the owner's: their word of going on "
                + "comes first"
        case let .notCounted(number):
            "the tracker would not read it as accepting the gate #\(number) waits at: the word of acceptance "
                + "beside the gate's name is the last piece of a line, only a skip of stages after it"
        case let .notGoingOn(number):
            "the tracker would not read it as letting #\(number) go on: the word of going on stands last on "
                + "the line"
        }
        let instead = right.isEmpty
            ? "Leave the word out of it."
            : "Suggest " + right.map { "«\($0)»" }.joined(separator: " or ")
                + " instead, as set_task review answered it, or leave the word out."
        return "The suggestion «\(suggestion)» would not count: \(why). \(instead) Nothing was changed."
    }

    var diagnosticReason: String { routeFailureCode }
}

struct AgentTrackerPlace {
    let desk: TrackerDesk
    let index: TrackerIndex
    /// The session's own project, whose files it copies; nil when it works
    /// in none.
    let own: String?
    /// Where the session works when the desk is another project's (task
    /// 93): its project, or its folder outside any; nil for its own.
    var from: String? = nil
    /// The folder the session stands in.
    var folder: String? = nil
}

/// The working copy a session names for a task (task 452), and whether its
/// server of MCP showed it the field: one started before is not asked.
struct TrackerCopyNaming: Equatable, Sendable {
    var folder: String?
    var asked: Bool

    static let unasked = TrackerCopyNaming(folder: nil, asked: false)
}

/// A session's change as the desk made it, and the item it was about as its
/// file reads after.
struct TrackerAgentWrite: Sendable {
    let index: TrackerIndex
    let revision: Int
    let item: TrackerItem
    /// The whole path of the item's folder; gone when `archived`.
    let folder: String
    let doc: TrackerDocument
    /// The change closed the item, and it went into the archive: `item` is
    /// as the archive took it, and `doc` empty.
    let archived: Bool
    /// What the sessions are to hear of the change (`TrackerDesk.lastEvents`);
    /// one addressed to the caller itself is its answer, not a note.
    var events: [TrackerStageEvent] = []
    /// The change wrote something (`TrackerDesk.lastWrote`).
    var wrote = false
    /// The change handed a gate over, or left it, with its documents
    /// (`TrackerDesk.lastNamedGateFiles`).
    var namedGateFiles = false
    /// The caller's own event, its answer (`agentWrite`'s `answering`).
    var answer: TrackerStageEvent? = nil
    /// The brief the change gave (`TrackerDesk.lastBrief`, task 388).
    var brief: TrackerBriefIssued? = nil
    /// The working copy the task's work is taken to be in (task 452).
    var copy: String? = nil
}

extension TrackerDesk {
    /// `applying`, and item `number` read in the same turn, so no other
    /// change gets between; nil is the number the change gave the task it
    /// added (`lastMade`). A file that is a link or cannot be read is an
    /// empty one.
    /// An item the change took into the archive is the one it took; one
    /// archived before, since the session's check, is refused as archived.
    func applyingForAgent(_ change: TrackerChange, number: Int?, routine: RoutineKey? = nil) throws
        -> TrackerAgentWrite
    {
        rescan()
        return try applyingForAgent(change, number: number, routine: routine, before: index())
    }

    /// `applyingForAgent` on the list [before] the turn has just read.
    private func applyingForAgent(
        _ change: TrackerChange, number: Int?, routine: RoutineKey? = nil, before: TrackerIndex
    ) throws -> TrackerAgentWrite {
        let index: TrackerIndex
        let revision: Int
        do {
            (index, revision) = try applying(change)
        } catch TrackerRefusal.noSuchItem(let missing) where current.archive?.row(missing) != nil {
            throw TrackerRefusal.archived(missing)
        }
        // A routine by its key (task 426); a new one, by the key it was made
        // under.
        let live = routine.map { index.routine($0) } ?? (number ?? lastMade).flatMap { index.item($0) }
        let taken = live == nil ? number.flatMap { number in lastArchived?.items.first { $0.number == number } } : nil
        guard let item = live ?? taken else { throw TrackerRefusal.noSuchItem(number ?? 0) }
        let folder = SaqlumeFolder.path(of: item.folder, in: index.project)
        guard taken == nil else {
            return TrackerAgentWrite(
                index: index, revision: revision, item: item, folder: folder, doc: TrackerFormat.parse(""),
                archived: true, events: lastEvents)
        }
        let file = folder + "/" + item.file
        var info = stat()
        let isRegular = lstat(file, &info) == 0 && info.st_mode & S_IFMT == S_IFREG
        let text = isRegular ? (try? String(contentsOfFile: file, encoding: .utf8)) ?? "" : ""
        return TrackerAgentWrite(
            index: index, revision: revision, item: item, folder: folder, doc: TrackerFormat.parse(text),
            archived: false, events: lastEvents, wrote: lastWrote,
            namedGateFiles: lastNamedGateFiles, brief: lastBrief
        )
    }

    /// `applyingForAgent` that never throws: its outcome, the events of the
    /// change and the list before and after it, whatever the outcome, read in
    /// the same turn (`attempting`). A change git refused stands on the disk,
    /// and the list after has it.
    func attemptingForAgent(
        _ change: TrackerChange, number: Int?, routine: RoutineKey? = nil
    ) -> (
        outcome: Result<TrackerAgentWrite, Error>, events: [TrackerStageEvent],
        before: TrackerIndex, after: TrackerIndex
    ) {
        rescan()
        let before = index()
        do {
            let written = try applyingForAgent(change, number: number, routine: routine, before: before)
            return (.success(written), written.events, before, written.index)
        } catch {
            return (.failure(error), lastEvents, before, index())
        }
    }
}

/// Why a session's write was refused before the tracker was read: the
/// lease's reasons for not knowing the caller, said about the tracker.
enum TrackerAgentRefusal: Error, Equatable, Sendable {
    case notInASession
    case sessionNotNamed
    case monitoringOff
    /// A Codex thread on the shared server that no window shows: the lease
    /// names it, but its folder is the server's, not the thread's.
    case threadFolderUnknown

    init?(_ refusal: DeviceLeaseRefusal) {
        switch refusal {
        case .notInASession: self = .notInASession
        case .sessionNotNamed: self = .sessionNotNamed
        case .monitoringOff: self = .monitoringOff
        default: return nil
        }
    }
}

extension TrackerAgentRefusal: HelperRouteFailure, DiagnosticallyNameable {
    var routeFailureCode: String {
        switch self {
        case .notInASession, .threadFolderUnknown: "not_in_a_session"
        case .sessionNotNamed: "session_not_named"
        case .monitoringOff: "monitoring_off"
        }
    }

    var routeFailureMessage: String {
        switch self {
        case .notInASession:
            "The tracker takes writes from an agent session, signed with its name, "
                + "and this caller is in none that saqlume sees."
        case .sessionNotNamed:
            "saqlume sees this session but has not learnt its id yet, as just after the helper "
                + "starts. Try again after your next tool call: its hook names the session."
        case .monitoringOff:
            "Saqlume's monitoring is off, so it sees no session to sign the tracker's entries with; "
                + "the owner can turn it on."
        // A thread `/new` or `/resume` just gave a window is shown on it from
        // the next cycle, five seconds at most: until then its call is
        // refused here too, and the window is already where the conversation
        // is open (2026-12-02-codex-new-liveness-report.md).
        case .threadFolderUnknown:
            "This Codex thread runs on Codex's shared server and no Saqlume window shows it yet, so Saqlume "
                + "does not know the thread's folder and cannot tell which project's tracker to read or write. "
                + "A conversation just started or resumed in a window shows there within a few seconds: "
                + "try again then. If it is still refused, open the conversation in a Saqlume window."
        }
    }

    var diagnosticReason: String { routeFailureCode }
}
