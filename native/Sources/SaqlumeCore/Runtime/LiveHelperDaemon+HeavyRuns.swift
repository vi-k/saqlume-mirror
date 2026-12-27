import Foundation

/// The helper's half of the guard of the queue of heavy runs (task 463): it
/// measures which runs are heavy and which are light, and says whether a
/// session's run is to go by the queue at all. The bridge judges the command
/// (`HeavyRunGuard`).
extension LiveHelperDaemon {
    /// Whether the queue is there for the session that asks: watched, with a
    /// desk, and a session the owner made Saqlume's, as `saqlume-run` lets
    /// in. Any other goes as it is; so does one the helper does not know.
    ///
    /// Outside the daemon's actor, as the desk's own routes: a command waits.
    nonisolated func checkHeavyRun(_ check: HeavyRunCheck) -> HelperRouteResponse {
        func answer(_ verdict: String) -> HelperRouteResponse {
            HelperRouteResponse(type: "heavy_run_verdict", payload: ["verdict": .string(verdict)])
        }
        guard shared.settings().monitoringEnabled, loadDeskWiring.desk != nil else { return answer("allow") }
        let (sessions, shape) = sessionRegistry.sessionsAndShape()
        let session = sessions.first { $0.vendor == check.vendor && $0.rootIdentity == check.process }
            ?? Self.tracked(check.vendor, check.sessionID, sessions: sessions, shape: shape)
        guard let session, isOwn(session) else { return answer("allow") }
        return answer("deny")
    }

    /// Whether [session] is one the owner made Saqlume's: by its row, or by
    /// its key or its job's in the settings.
    nonisolated func isOwn(_ session: TrackedAgentSession) -> Bool {
        let row = shared.snapshot()?.agents.first { $0.id == session.id }
        if row?.own == true { return true }
        let keys = OwnSessionRule.keys(in: shared.settings().ownSessions)
        if keys.contains(.session(session.id)) { return true }
        let job = dependencies.sessionFiles.metadata(for: session.rootIdentity, vendor: session.vendor)?.jobID
            ?? row?.jobId
        return job.map { keys.contains(.job($0)) } == true
    }

    /// The run a wrapper was given, by its own command line: the desk's copy
    /// is cut short. Nil for one whose end would say nothing of it: several
    /// runs, or one after a step that may have failed.
    nonisolated func heavyRun(ofWrapper wrapper: ProcessIdentity, cwd: String) -> HeavyRunFingerprint? {
        let line = dependencies.commandLines.commandLine(of: wrapper)
        guard let options = try? LoadRunOptions.parse(Array(line.dropFirst())),
              case let .run(command) = options.mode else { return nil }
        let runs = HeavyRunParser.runs(ofWrapped: command, cwd: cwd, home: nil)
        guard runs.count == 1, runs[0].first else { return nil }
        return HeavyRunFingerprint(runs[0])
    }

    /// What one cycle of the watch measured, taken into the memory:
    /// [noticed] past the queue, found among their sessions' calls, and what
    /// ended light in it. A run that queues itself inside is not heavy past
    /// the queue; [lines] are the runs' own command lines.
    func rememberRuns(
        noticed: [LoadRunNoticed], sessions: [String: LoadRunSession], lines: [ProcessIdentity: [String]],
        ended: [HeavyRunFingerprint], at now: Date
    ) {
        guard let ledger = loadDeskWiring.ledger else { return }
        let heavy = noticed.compactMap { run -> HeavyRunFingerprint? in
            guard !run.queuesItself, let session = sessions[run.naming.session],
                  let conversation = run.naming.thread ?? session.conversation else { return nil }
            let root: HeavyRunCalls.Root
            if SessionTracker.shells.contains(run.root.basename) {
                let runs = LoadRunWatch.line(of: lines[run.root.identity] ?? [])
                    .map { HeavyRunParser.runs(in: $0, cwd: nil, home: nil) } ?? []
                root = .shell(words: runs.count == 1 ? HeavyRunFingerprint.words(of: runs[0]) : nil)
            } else {
                root = .program
            }
            return heavyRunCalls.run(
                vendor: session.vendor, sessionID: conversation, root: root,
                started: Date(timeIntervalSince1970: TimeInterval(run.root.identity.startTime) / 1_000_000))
        }
        do {
            try ledger.record(.light, of: ended, at: now, keeping: tuned[.heavyMemory])
            try ledger.record(.heavy, of: heavy, at: now, keeping: tuned[.heavyMemory])
        } catch {
            logFailure(component: "load_desk", operation: "heavy_runs", error: error)
        }
    }
}
