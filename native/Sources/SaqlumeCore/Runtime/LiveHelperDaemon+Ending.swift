import Foundation

/// The end of a session whose work is over (task 530): the last open item it
/// held is closed, whoever closed it, or the owner ends an epic's lead from
/// its ⋯. The helper marks the session (`SessionSummary.ending`), tells it in
/// the words of the close to clean up and say `ready_to_end`, and notes when
/// the owner has seen its last answer; the window removes it by the three
/// (`SessionEnder`). See `docs/architecture.md`, «Сессии трекера».
extension LiveHelperDaemon {
    /// What one session is told of its end, or of the work it has elsewhere,
    /// with the close of item [number].
    struct TrackerEndingWord: Equatable, Sendable {
        let held: TrackerHeld
        let holder: LeaseHolder
        let number: Int
        /// Said in place of the event of the close when the change made none:
        /// what was closed.
        let head: String
        let text: String
    }

    /// Marks the sessions the change from [before] to [after] left with no
    /// open work, by the items it closed, and takes the mark off those it
    /// gave work to: every way of closing goes through the two lists. What
    /// each session is to hear, once each.
    ///
    /// The work is that of every tracker the helper has a desk of, not of
    /// this project alone. A project it has not opened yet is not seen: the
    /// window asks its own lists again before it removes anything.
    func noteEndings(before: TrackerIndex, after: TrackerIndex) async -> [TrackerEndingWord] {
        let project = Self.trackerProject(of: after.project) ?? after.project
        await forgetEndings(before: before, after: after, project: project)
        var groups: [(holder: LeaseHolder, closed: [(item: TrackerItem, dropped: Bool)])] = []
        for item in before.items where Self.isOpenWork(item) {
            guard let dropped = Self.closedIn(after, item), let holder = item.session.flatMap(Self.trackerHolder)
            else { continue }
            if let at = groups.firstIndex(where: { oneSession($0.holder, holder) }) {
                groups[at].closed.append((item, dropped))
            } else {
                groups.append((holder, [(item, dropped)]))
            }
        }
        var words: [TrackerEndingWord] = []
        for (holder, closed) in groups {
            // The epic or the release a lead closed names its end, not a task
            // of it.
            guard let (item, dropped) = closed.first(where: { $0.item.isEpic || $0.item.isRelease }) ?? closed.last,
                  let held = item.held, isOwnersSession(holder), !runsARoutine(holder, in: after)
            else { continue }
            let kind = TrackerDesk.kind(of: item)
            let head = "Saqlume: \(kind.rawValue) \(item.number) \"\(item.title)\" is "
                + (dropped ? "dropped." : "closed.")
            let (here, elsewhere) = await openWork(of: held, besides: project)
            if here.isEmpty, elsewhere.isEmpty {
                let ending = SessionEnding(
                    project: project, kind: kind, number: item.number, title: item.title,
                    outcome: dropped ? .dropped : .done, at: dependencies.clock())
                await mark(ending, on: holder)
                words.append(
                    .init(held: held, holder: holder, number: item.number, head: head, text: Self.endingText))
            } else {
                // A task of an epic it leads was asked for no such word
                // (`isHandedOverToClose`).
                var texts = item.epic.map { epic in here.contains { $0.number == epic } } == true
                    ? [] : [Self.agreedText(item)]
                if !elsewhere.isEmpty { texts.append(Self.workElsewhereText(elsewhere)) }
                guard !texts.isEmpty else { continue }
                words.append(
                    .init(
                        held: held, holder: holder, number: item.number, head: head,
                        text: texts.joined(separator: "\n\n")))
            }
        }
        return words
    }

    /// Takes the mark off the sessions that have open work after the change,
    /// and off those whose item it opened again; a lead the owner ends
    /// (`asked`) keeps it while the epic is its own.
    private func forgetEndings(before: TrackerIndex, after: TrackerIndex, project: String) async {
        for (vendor, sessionID, ending) in sessionSummaries.endings() {
            let holder = LeaseHolder.session(vendor: vendor, sessionID: sessionID)
            let item = ending.project == project ? after.item(ending.number) : nil
            let open = item.map { Self.closedIn(after, $0) == nil } ?? false
            let stays: Bool
            if ending.outcome == .asked {
                let leads = item?.session.flatMap(Self.trackerHolder).map { oneSession($0, holder) } ?? false
                stays = !open || leads
            } else {
                let wasClosed = before.item(ending.number).map { Self.closedIn(before, $0) != nil } ?? true
                let work = await openWork(of: TrackerHeld(id: "\(vendor.rawValue) \(sessionID)"), besides: project)
                stays = !(open && wasClosed) && work.here.isEmpty
            }
            if !stays { await mark(nil, on: holder) }
        }
    }

    /// An open item somebody holds, as `TrackerDesk` counts a session's work.
    private nonisolated static func isOpenWork(_ item: TrackerItem) -> Bool {
        item.session != nil && !item.duplicate && item.closed == nil
            && ![TrackerStatus.done, .dropped, .deferred, .waiting].contains(item.status)
    }

    /// Whether [item] is closed in [index], and dropped if it is: by its
    /// status, or its date for an epic and a release, or by its row of the
    /// archive, where the two are `closed`. Nil while it is open, and for one
    /// that is in neither: it was removed.
    private nonisolated static func closedIn(_ index: TrackerIndex, _ item: TrackerItem) -> Bool? {
        if let now = index.item(item.number) {
            if now.status == .dropped { return true }
            return now.status == .done || now.closed != nil ? false : nil
        }
        return index.archive?.row(item.number).map { $0.status == .dropped }
    }

    /// The open items [held] has in [project], and in the helper's other
    /// trackers.
    private func openWork(
        of held: TrackerHeld, besides project: String
    ) async -> (here: [TrackerItem], elsewhere: [(project: String, item: TrackerItem)]) {
        var here: [TrackerItem] = []
        var elsewhere: [(project: String, item: TrackerItem)] = []
        for (key, desk) in trackerState.desks.sorted(by: { $0.key < $1.key }) {
            let work = await desk.openWork(of: held)
            if key == project { here = work } else { elsewhere += work.map { (key, $0) } }
        }
        return (here, elsewhere)
    }

    /// Whether [holder] is a session of the owner's the panel shows, running
    /// or asleep: no other is Saqlume's to end.
    func isOwnersSession(_ holder: LeaseHolder) -> Bool {
        let snapshot = shared.snapshot()
        let rows = snapshot?.agents ?? []
        if let id = leaseHolderNamer(rows: rows).view(holder).rowId, rows.first(where: { $0.id == id })?.own == true {
            return true
        }
        return Self.sleepingRow(of: holder, among: snapshot?.unloadedSessions ?? []) != nil
    }

    /// Whether [holder] is the session of a routine's run going on: the run
    /// ends it itself (`TrackerBook.endRunSession`).
    private func runsARoutine(_ holder: LeaseHolder, in index: TrackerIndex) -> Bool {
        index.routines.live.values.contains { item in
            item.routine?.isRunning == true
                && item.session.flatMap(Self.trackerHolder).map { oneSession($0, holder) } == true
        }
    }

    /// Puts [ending] on the session of [holder], or takes it off, on its row
    /// at once.
    func mark(_ ending: SessionEnding?, on holder: LeaseHolder) async {
        guard case let .session(vendor, sessionID) = holder,
              let summary = sessionSummaries.setEnding(
                  ending, vendor: vendor, sessionID: sessionID, at: dependencies.clock())
        else { return }
        await showEnding(summary, of: holder)
    }

    /// `show`, on the grey row of a session unloaded too.
    func showEnding(_ summary: SessionSummary, of holder: LeaseHolder) async {
        if await show(summary, of: holder) != nil { return }
        guard let row = Self.sleepingRow(of: holder, among: shared.snapshot()?.unloadedSessions ?? []) else { return }
        await republishAgents({ $0 }, unloaded: { $0.id == row.id ? $0.with(endingOf: summary) : $0 })
    }

    /// Puts [words] after the events of the change: each after the last one
    /// its session hears, and one with no event as an event of its own.
    /// A session hears its close and what comes of it in one turn. [worded]
    /// are the ids of the events that carry a word.
    func adding(
        _ words: [TrackerEndingWord], to events: [TrackerStageEvent]
    ) -> (events: [TrackerStageEvent], worded: Set<String>) {
        var events = events
        var worded: Set<String> = []
        for word in words {
            let mine = events.indices.filter { at in
                events[at].session.flatMap(Self.trackerHolder).map { oneSession($0, word.holder) } == true
            }
            if let at = mine.last(where: { events[$0].number == word.number }) ?? mine.last {
                events[at] = TrackerStageEvent(
                    id: events[at].id, number: events[at].number, session: events[at].session,
                    text: events[at].text + "\n\n" + word.text, process: events[at].process)
                worded.insert(events[at].id)
            } else {
                events.append(
                    TrackerStageEvent(
                        id: nextWordID(), number: word.number, session: word.held.id,
                        text: word.head + "\n\n" + word.text, process: word.held.process))
                worded.insert(events[events.count - 1].id)
            }
        }
        return (events, worded)
    }

    /// The id of a word the helper holds that is no event of an item's.
    func nextWordID() -> String {
        let serial = max(trackerState.wordSerial + 1, Int(Date().timeIntervalSince1970 * 1_000))
        trackerState.wordSerial = serial
        return "0-\(serial)"
    }

    /// `tracker_end_session`. `ask` marks the lead of epic [number] as
    /// ending and asks it to wrap up; an epic with no session of the owner's
    /// to end answers `changed: false`, as an end called off already does.
    func trackerEndSession(
        project: String, number: Int, action: TrackerEndAction, context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw TrackerRouteRefusal.ownerOnly }
        var changed = false
        switch action {
        case .ask:
            guard let key = Self.trackerProject(of: project) else { throw TrackerRouteRefusal.notAProject }
            if let desk = trackerState.desks[key], let item = await desk.index().item(number),
               item.isEpic || item.isRelease, item.closed == nil, let held = item.held,
               let holder = Self.trackerHolder(held.id), isOwnersSession(holder) {
                let ending = SessionEnding(
                    project: key, kind: TrackerDesk.kind(of: item), number: number, title: item.title, outcome: .asked,
                    at: dependencies.clock())
                await mark(ending, on: holder)
                holdSessionWord(Self.askedToEndText(item), for: held, project: key, about: number)
                changed = true
            }
        case .cancel:
            let key = Self.trackerProject(of: project) ?? project
            for (vendor, sessionID, ending) in sessionSummaries.endings()
            where ending.project == key && ending.number == number {
                await mark(nil, on: .session(vendor: vendor, sessionID: sessionID))
                changed = true
            }
        }
        return HelperRouteResponse(type: "tracker_end_session", payload: ["changed": .bool(changed)])
    }

    // MARK: What the owner has seen

    /// Marks the sessions that are ending whose last answer the owner has
    /// seen: they were at its console once the turn was over and the session
    /// had said it may be ended. [rows] are the panel's, or the cycle's about
    /// to be; the summaries of those marked, by row.
    @discardableResult
    func noteSeenEndings(_ rows: [(id: String, vendor: AgentVendor, ids: [String?])]) -> [String: SessionSummary] {
        guard let visits = sessions?.visitsAtRest(), !visits.isEmpty else { return [:] }
        var marked: [String: SessionSummary] = [:]
        for row in rows {
            let ids = row.ids.compactMap { $0 }
            guard let visit = visits[row.id], sessions?.beganSinceCycle(vendor: row.vendor, ids: ids) == false
            else { continue }
            for id in ids {
                guard let summary = sessionSummaries.summary(vendor: row.vendor, ids: [id]), summary.ending != nil,
                      let ready = summary.readyToEndAt, visit >= ready,
                      let seen = sessionSummaries.setEndingSeen(vendor: row.vendor, sessionID: id)
                else { continue }
                marked[row.id] = seen
            }
        }
        return marked
    }

    /// `noteSeenEndings` over the rows of the snapshot, when the owner came
    /// to a terminal or left one: on the rows at once.
    func noteOwnersVisit() async {
        let rows = (shared.snapshot()?.agents ?? []).filter { $0.summary?.ending?.seen == false }
        guard !rows.isEmpty else { return }
        let marked = noteSeenEndings(rows.map { ($0.id, $0.vendor, [$0.conversationId, $0.threadId]) })
        guard !marked.isEmpty else { return }
        await republishAgents { row in marked[row.id].map { row.with(summary: $0, conversation: row.conversation) } ?? row }
    }

    /// The owner pressed «Видел» on row [id]: they have seen its answer, if
    /// its turn is over.
    func noteSeenByPress(_ id: String) async {
        guard let row = shared.snapshot()?.agents.first(where: { $0.id == id }), row.summary?.ending != nil,
              [AgentSessionState.waitingInput, .idleInferred].contains(where: { $0.rawValue == row.state })
        else { return }
        let ids = [row.conversationId, row.threadId].compactMap { $0 }
        guard sessions?.beganSinceCycle(vendor: row.vendor, ids: ids) == false else { return }
        for sessionID in ids {
            guard let summary = sessionSummaries.setEndingSeen(vendor: row.vendor, sessionID: sessionID) else { continue }
            await show(summary, of: .session(vendor: row.vendor, sessionID: sessionID))
        }
    }

    // MARK: The words

    /// How the end goes, after what is particular to its reason.
    private nonisolated static let wrapUp =
        "clean up after yourself by the project's rules, tell the owner what came of it, call ready_to_end and end "
        + "your turn. Saqlume removes the session once the owner has read that answer and left it."

    /// What a session with no open work left hears with the close.
    nonisolated static let endingText =
        "With this you have no open work left, so this session is ending. Read what you said in the feed you would do "
        + "after the close (describe_tracker, archived). If you agreed with the owner on what to take next, take it "
        + "now with take_task: the session goes on. If it is refused, tell the owner and wait. If you still owe the "
        + "owner an answer or something they asked for, or need an answer of them, do that and do not call "
        + "ready_to_end. Otherwise " + wrapUp

    /// What the lead of [item] hears when the owner ends its session.
    nonisolated static func askedToEndText(_ item: TrackerItem) -> String {
        "Saqlume: the owner is ending this session, the lead of \(TrackerDesk.kind(of: item).rawValue) \(item.number) "
            + "\"\(item.title)\". If you still owe the owner an answer or need one of them, say so and do not call "
            + "ready_to_end. Otherwise " + wrapUp
    }

    /// What a session with other open work hears with the close of [item]:
    /// the word it left in the feed as it handed it over (`afterCloseText`)
    /// is read by nothing later.
    nonisolated static func agreedText(_ item: TrackerItem) -> String {
        "Read what you said in the feed of \(TrackerDesk.kind(of: item).rawValue) \(item.number) you would do after "
            + "its close (describe_tracker, archived). If you agreed with the owner on a task to take then, take it now "
            + "with take_task, beside the work you have. If it is refused, tell the owner."
    }

    /// The open work of other projects a close leaves a session with, as
    /// `TrackerDesk` names that of its own.
    private nonisolated static func workElsewhereText(_ work: [(project: String, item: TrackerItem)]) -> String {
        let named = work.map { project, item in
            "\((project as NSString).lastPathComponent) \(TrackerDesk.kind(of: item).rawValue) \(item.number) "
                + "\"\(item.title)\""
        }
        return "You still have open work in other projects: \(named.joined(separator: ", ")). Your work ends when that "
            + "is closed, not before: keep the session, go on with it, and do not say the session may be closed."
    }

    /// What a session handing its last open item over for the owner's last
    /// acceptance is asked to write into the feed.
    nonisolated static let afterCloseText =
        "Write into the feed now (post_task) what you do once the owner accepts this: the task you take next, if you "
        + "and the owner agreed on one (\"after the acceptance I take #15\"), the open work you go on with, or that "
        + "this session ends. With no open work left after the close, Saqlume asks you to clean up and removes the "
        + "session once the owner has read its last answer and left it; a task you take, or a message of the owner's, keeps it."
}
