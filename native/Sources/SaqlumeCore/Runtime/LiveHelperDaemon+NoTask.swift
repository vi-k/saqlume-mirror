import Foundation

/// The helper's half of the guard that has a session without a task offer
/// one (`NoTaskGuard`, task 612).
extension LiveHelperDaemon {
    /// The words for the session of [check], none when it holds open work or
    /// there is nothing to say: the section of the workflow that applies in
    /// its project (`TrackerNoTask`) after a line of what it is about.
    ///
    /// The work is looked for in the trackers the helper has open: a task
    /// held in another project's not opened since the helper started is not
    /// seen, as `offerRefused` does not see it. The words forbid nothing.
    func checkNoTask(_ check: NoTaskCheck) async -> HelperRouteResponse {
        let words = await wordsWithoutATask(check)
        return HelperRouteResponse(
            type: "no_task_checked", payload: words.map { ["words": .string($0)] } ?? [:])
    }

    private func wordsWithoutATask(_ check: NoTaskCheck) async -> String? {
        // Without it every tool the words send the session to refuses.
        guard shared.settings().monitoringEnabled else { return nil }
        let (vendor, id) = (check.vendor, check.sessionID)
        // A turn the session's own timer began carries its words as a
        // message of the owner's would.
        if let armed = check.armed, sessionSummaries.isArmed(armed, vendor: vendor, sessionID: id) { return nil }
        guard let project = Self.trackerProject(of: check.cwd), isOwnersRun(check),
              // A Codex thread an agent started, a subagent's or a guardian's.
              vendor != .codex || dependencies.codexThreads.records(of: [id])?[id]?.isTopLevel != false,
              trackerState.desks[project] != nil || TrackerScan.scan(project: project).exists,
              let desk = try? sessionTrackerDesk(project: project), await desk.index().exists
        else { return nil }
        let holder = LeaseHolder.session(vendor: vendor, sessionID: id)
        for desk in trackerState.desks.values {
            if runsARoutine(holder, in: await desk.index()) { return nil }
        }
        let held = TrackerHeld(id: "\(vendor.rawValue) \(id)", process: check.process)
        let work = await openWork(of: held, besides: project)
        guard work.here.isEmpty, work.elsewhere.isEmpty,
              let text = trackerWorkflow(project: project).workflow.noTask, !text.isEmpty else { return nil }
        return AgentNotices.noTask(in: resolvedLanguage()) + "\n\n" + text
    }

    /// Whether the session is one the owner talks to, not a program's run
    /// (`claude -p`, `codex exec`: a reviewer or a judge of saqlume's among
    /// them). By its process first: its first message comes before a cycle
    /// has given it a row. One nothing is known of is the owner's.
    private func isOwnersRun(_ check: NoTaskCheck) -> Bool {
        if let process = check.process {
            if dependencies.sessionFiles.metadata(for: process, vendor: check.vendor)?.origin == .program {
                return false
            }
            let arguments = try? dependencies.processInvocations.arguments(of: process)
            if AgentSessionOrigin.origin(of: check.vendor, arguments: arguments) == .program { return false }
        }
        let (sessions, shape) = sessionRegistry.sessionsAndShape()
        let row = sessions.first { $0.vendor == check.vendor && $0.rootIdentity == check.process }
            ?? Self.tracked(check.vendor, check.sessionID, sessions: sessions, shape: shape)
        return row?.origin != .program
    }
}
