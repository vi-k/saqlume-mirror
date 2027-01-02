import Foundation

/// What a session says it waits for when its turn ends (`SessionWait`, task
/// 529): `waiting` of `set_summary` and the turns it is weighed by.
extension LiveHelperDaemon {
    typealias Wait = (whom: SessionWait.Whom, what: String, term: TimeInterval?)

    /// [word] as the book keeps it, or the refusal that says what of it is
    /// not to be said.
    nonisolated static func wait(_ word: SessionWaitWord) throws -> Wait {
        guard let whom = word.whom.flatMap(SessionWait.Whom.init) else {
            throw SessionSummaryRefusal.waiting("for is owner, own or limit")
        }
        guard let what = word.what.flatMap({ SessionSummary.line($0) }), what.count <= SessionSummary.longestLine else {
            throw SessionSummaryRefusal.waiting(
                "what is one sentence of at most \(SessionSummary.longestLine) characters on what you wait for")
        }
        guard let given = word.overdueIn else { return (whom, what, nil) }
        guard whom == .own else {
            throw SessionSummaryRefusal.waiting("overdue_in goes with own alone")
        }
        guard let term = try? leaseDuration(given, longest: SessionWait.longestTerm), term >= SessionWait.shortestTerm
        else { throw SessionSummaryRefusal.waiting("overdue_in is from a minute to 48h, like 30m or 2h") }
        return (whom, what, term)
    }

    /// Keeps [wait], and that the session's tool has the field: only such a
    /// session is asked for it at the end of a turn.
    func noteWait(_ wait: Wait?, knowsLimit: Bool, vendor: AgentVendor, sessionID: String, at moment: Date) async {
        let others = wait == nil ? [] : await wakers()[SessionTracker.waitKey(vendor, sessionID)] ?? []
        let uptime = dependencies.monotonicClock()
        sessionSummaries.changeWait(vendor: vendor, sessionID: sessionID, at: moment, creating: true) { state in
            state.knows = true
            state.knowsLimit = knowsLimit ? true : nil
            guard let wait else { return }
            var alive = others.union(state.tasks)
            if state.timers > 0 { alive.insert(SessionWaitState.timer) }
            state.say(wait.whom, what: wait.what, overdueIn: wait.term, at: moment, uptime: uptime, alive: alive)
        }
    }

    /// Weighs the session's word by an event of its own turn, never a
    /// subagent's. A session that never said a word has none kept.
    func noteWaits(of event: HookEvent) async {
        let (vendor, id) = (event.vendor, event.sessionID)
        guard event.subagentID == nil, sessionSummaries.wait(vendor: vendor, ids: [id]) != nil else { return }
        let at = event.timestamp
        let change: (inout SessionWaitState) -> Void
        switch event.event {
        case "UserPromptSubmit":
            let byOwner = isByOwner(event)
            change = { $0.turnBegan(at: at, byOwner: byOwner) }
        case "Stop":
            let others = await wakers()[SessionTracker.waitKey(vendor, id)] ?? []
            let process = sessions?.row(ofSession: id, vendor: vendor)
                .map { HookEvent.Process($0.rootIdentity) }
            change = {
                $0.stopped(
                    at: at, silent: event.silent == true, tasks: event.outTasks ?? [], timers: event.timers ?? 0,
                    process: process, others: others, resumed: event.resumed == true)
            }
        case HookEvent.stopSentBack: change = { $0.sentBack(at: at) }
        case "Interrupt", "StopFailure": change = { $0.cut(at: at) }
        default: return
        }
        sessionSummaries.changeWait(vendor: vendor, sessionID: id, at: dependencies.clock(), change)
    }

    /// Whether the owner's message began the turn of [event]: not a notice, a
    /// line of the window, nor words the session armed its scheduler with.
    func isByOwner(_ event: HookEvent) -> Bool {
        guard event.startedByNotice != true, let prompt = event.prompt, !Self.isWindowsLine(prompt) else { return false }
        return !(SessionSummary.armedText(prompt).map {
            sessionSummaries.isArmed($0, vendor: event.vendor, sessionID: event.sessionID)
        } ?? false)
    }

    /// What will wake each session besides its tasks and timers, by
    /// `SessionTracker.waitKey`: a review the app runs for it, its place in
    /// a phone's queue, or a phone given to it that it has not taken yet.
    func wakers() async -> [String: Set<String>] {
        var wakers: [String: Set<String>] = [:]
        // A holder as the tracker writes it, `claude <id>`.
        for holder in trackerState.reviewHolders {
            let parts = holder.split(separator: " ", maxSplits: 1)
            guard parts.count == 2, let vendor = AgentVendor(rawValue: String(parts[0])) else { continue }
            wakers[SessionTracker.waitKey(vendor, String(parts[1])), default: []].insert(SessionWaitState.review)
        }
        guard let book = await deviceLeaseDesk?.snapshot() else { return wakers }
        func add(_ holder: LeaseHolder, _ device: String) {
            guard case let .session(vendor, id) = holder else { return }
            wakers[SessionTracker.waitKey(vendor, id), default: []].insert(SessionWaitState.queue(device))
        }
        for lease in book.leases where lease.claim { add(lease.holder, lease.device) }
        for (device, queue) in book.queues { for waiter in queue { add(waiter.holder, device) } }
        return wakers
    }

    /// Tells the tracker of sessions what they wait for, before a cycle.
    func tellWaits(to sessions: SessionTracker, at moment: Date) async {
        let states = sessionSummaries.waitsSaid
        guard !states.isEmpty else { return sessions.setWaits([:]) }
        let wakers = await wakers()
        let uptime = dependencies.monotonicClock()
        sessions.setWaits(states.reduce(into: [:]) { heard, item in
            guard let word = item.value.word else { return }
            heard[item.key] = HeardWait(
                word: word, until: word.until(now: moment, uptime: uptime),
                hasWaker: wakers[item.key]?.isEmpty == false,
                timersOf: item.value.timers > 0 ? item.value.process : nil,
                tasksOut: !item.value.tasks.isEmpty)
        })
    }

    /// Keeps which calls of those waits the owner has seen, and since when
    /// every row calls or holds a job: a silent turn or a restarted helper
    /// does not call for them again.
    func keepSeenWaits() {
        guard let sessions else { return }
        for (key, since) in sessions.waitsSeen { sessionSummaries.sawWait(key, since: since) }
        keptEpisodes.keep(sessions.episodes)
    }

    /// Where the rows' episodes are kept: beside the settings.
    nonisolated static func episodesURL(in baseDirectory: URL) -> URL {
        baseDirectory.appendingPathComponent("session-episodes.json")
    }

    /// Whether the turn that ends owes a word of what its session waits for
    /// (`SummaryStopGuard`): its tool has the field, the owner started it, it
    /// has not said it may be ended, something will wake it, and no word is
    /// left once this `Stop` is weighed, heard already or not. With the word
    /// it said before, to say again if it waits for the same. Or whether it
    /// owes a word on the work left under a note of the limit, `limit`.
    func checkTurnEnd(_ check: TurnEndCheck) async -> HelperRouteResponse {
        func answer(_ ask: Bool, _ what: String? = nil) -> HelperRouteResponse {
            var payload: [String: JSONValue] = ["ask": .bool(ask)]
            if let what { payload["what"] = .string(what) }
            return HelperRouteResponse(type: "turn_end_checked", payload: payload)
        }
        let (vendor, id) = (check.vendor, check.sessionID)
        guard shared.settings().monitoringEnabled,
              let state = sessionSummaries.wait(vendor: vendor, ids: [id]), state.knows,
              sessionSummaries.summary(vendor: vendor, ids: [id])?.readyToEndAt == nil,
              let row = sessions?.row(ofSession: id, vendor: vendor), row.origin == .owner else { return answer(false) }
        if await asksOfLimitNote(state, vendor: vendor, sessionID: id) {
            return HelperRouteResponse(
                type: "turn_end_checked", payload: ["ask": .bool(true), "limit": .bool(true)])
        }
        guard !state.keepsAWord(afterStopAt: check.at, silent: check.silent) else { return answer(false) }
        if check.tasks == 0, check.timers == 0,
           await wakers()[SessionTracker.waitKey(vendor, id)]?.isEmpty != false { return answer(false) }
        return answer(true, (state.word ?? state.wordBefore)?.what)
    }
}
