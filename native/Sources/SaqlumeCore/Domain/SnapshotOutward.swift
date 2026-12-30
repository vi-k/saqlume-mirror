import Foundation

/// What of a snapshot leaves the helper: to the window, to Telegram.
///
/// On Linux only the owner's own sessions do (task 109, the owner's word of
/// 2026-12-04: other sessions are not carried over). The helper keeps the
/// whole snapshot for itself — sleep, the load desk and the caller's place
/// need every session — and everything it shows goes through `outward()`.
/// On macOS it is the snapshot as it is.
///
/// Every field of the snapshot is named in `outwardFields` with what
/// `ownSessionsOnly()` does to it, and `SnapshotOutwardTests` fails on a
/// field the list does not name: a new field that points at a session is a
/// line here and in that case.
extension Snapshot {
    func outward() -> Snapshot {
        #if os(Linux)
        ownSessionsOnly()
        #else
        self
        #endif
    }

    /// The snapshot's encoded fields and what becomes of each.
    static let outwardFields: [String: String] = [
        "capturedAt": "kept",
        "host": "kept: the machine's own figures",
        "agents": "own rows only; `own` already counts a row started by an own one",
        "incidents": "kept: the rules judge every session, and name only the ones `rulesMayName` lets them",
        "settings": "kept",
        "telegram": "kept",
        "sleep": "kept",
        "topConsumers": "a foreign session's program keeps its load and loses the session's id and name",
        "systemProcessesVisible": "kept",
        "pinned": "kept",
        "ownerTerminal": "kept",
        "hookConfigurationStamp": "kept",
        "unloadedSessions": "own rows only",
        "viewers": "none: no viewer tab is marked the owner's on Linux yet (task 111)",
        "deviceLeases": "a foreign holder or waiter keeps its kind and vendor, not its name, folder or row",
        "deviceQueues": "the same for each waiter",
        "deviceLeaseJournal": "the same for each entry's holder",
        "trackers": "kept: projects and revisions",
        "trackerWorkflowMark": "kept",
        "trackerDirectoryMark": "kept: a count",
        "liveSessions": "own holders only",
        "sleepingSessions": "kept: own rows only already",
        "trackerOwed": "kept: own rows only already",
        "routineTasks": "a foreign session a run went to is not named",
        "rateLimits": "kept: the logins' limits",
        "codexRateLimits": "kept",
        "limitCalls": "kept: they name logins, never a session",
        "settingsProblems": "kept: the owner's own file",
        "updates": "kept: saqlume's own version and release",
        "windowSettings": "kept: the owner's own window",
        "helperValues": "kept: numbers of the owner's settings",
        "windowValues": "kept: the owner's own window",
        "settingAsks": "kept: only an own session may ask, and the rest is the owner's own file",
        "settingAsksMore": "kept: how many more",
        "loadDesk": "a foreign session's run keeps its place and command, not the session's id or name",
        "queues": "as loadDesk, a foreign session's command marked so; the session a queue was allowed for is named "
            + "only if it was the owner's",
        "queueProposals": "a foreign session's stays, without the session's id or name",
        "outsideQueues": "kept: the owner's own commands; the session one was allowed for is named only if it was the owner's",
        "presence": "kept: the owner's own presence",
        "machineLoad": "kept: own sessions only already; a foreign one is outside saqlume",
        "deviceShutdowns": "kept: the owner's own presses",
    ]

    /// The sessions a rule's sentence may name: on Linux the rows the last
    /// cycle marked the owner's, a child of an own one included; on macOS
    /// every one (`nil`). A rule's sentence goes into the incident, the
    /// history and Telegram as it is, so a foreign session is unnamed before
    /// the rules speak, not after: it still counts, as its load does in
    /// `topConsumers`. A session no cycle has marked yet is unnamed too.
    static func rulesMayName(_ rows: [AgentSession]) -> Set<String>? {
        #if os(Linux)
        Set(rows.filter { $0.own == true }.map(\.id))
        #else
        nil
        #endif
    }

    /// Every reference to a session that is not the owner's, taken out.
    func ownSessionsOnly() -> Snapshot {
        let own = OwnSessionIdentities(agents: agents, unloaded: unloadedSessions)
        var shown = Snapshot(
            capturedAt: capturedAt, host: host,
            agents: agents.filter { $0.own == true },
            incidents: incidents, settings: settings, telegram: telegram, sleep: sleep,
            topConsumers: topConsumers.map { consumer in
                guard let session = consumer.sessionID, !own.contains(session) else { return consumer }
                var anonymous = consumer
                anonymous.sessionID = nil
                anonymous.sessionName = nil
                return anonymous
            },
            systemProcessesVisible: systemProcessesVisible, pinned: pinned,
            ownerTerminal: ownerTerminal, hookConfigurationStamp: hookConfigurationStamp,
            unloadedSessions: unloadedSessions.filter { $0.own == true },
            viewers: [],
            deviceLeases: deviceLeases.map { lease in
                var shown = lease
                shown.holder = own.shown(lease.holder)
                shown.waiting = lease.waiting.map(own.shown)
                return shown
            },
            deviceQueues: deviceQueues.map { queue in
                var shown = queue
                shown.waiting = queue.waiting.map(own.shown)
                return shown
            },
            deviceLeaseJournal: deviceLeaseJournal.map { entry in
                var shown = entry
                shown.holder = own.shown(entry.holder)
                return shown
            },
            trackers: trackers, trackerWorkflowMark: trackerWorkflowMark,
            trackerDirectoryMark: trackerDirectoryMark, rateLimits: rateLimits)
        shown = shown.naming(
            live: liveSessions.map { $0.filter(own.contains) } ?? [],
            sleeping: sleepingSessions ?? [],
            owed: trackerOwed ?? [],
            routine: (routineTasks ?? []).map { task in
                guard let session = task.session, !own.contains(session) else { return task }
                var shownTask = task
                shownTask.session = nil
                return shownTask
            })
        return shown
            .showing(codexRateLimits: codexRateLimits)
            .showing(limitCalls: limitCalls)
            .showing(settingsProblems: settingsProblems)
            .showing(updates: updates)
            .showing(windowSettings: windowSettings)
            .showing(helperValues: helperValues)
            .showing(windowValues: windowValues)
            .showing(settingAsks: settingAsks, more: settingAsksMore)
            .showing(loadDesk: loadDesk.map(own.shown))
            .showing(queues: queues?.map(own.shown), proposals: queueProposals?.map(own.shown))
            .showing(outsideQueues: outsideQueues?.map(own.shown))
            .showing(presence: presence)
            .showing(machineLoad: machineLoad, shutdowns: deviceShutdowns)
    }
}

/// The names an own session goes by — its row, its job, its thread, its
/// conversation — as the snapshot's other fields point at it: alone, or as a
/// holder `"<vendor> <id>"`.
struct OwnSessionIdentities: Sendable {
    private let ids: Set<String>

    init(agents: [AgentSession], unloaded: [UnloadedSession]) {
        var ids: Set<String> = []
        // A live Claude row is `process-claude-…` and holds as its
        // conversation: without it every own Claude left the live holders.
        for row in agents where row.own == true {
            for id in [row.id, row.jobId, row.threadId, row.previousThreadId, row.conversationId]
                .compactMap({ $0 })
            {
                ids.insert(id.lowercased())
            }
        }
        for row in unloaded where row.own == true {
            for id in [row.id, row.jobId, row.threadId, row.conversationId].compactMap({ $0 }) {
                ids.insert(id.lowercased())
            }
        }
        self.ids = ids
    }

    func contains(_ reference: String) -> Bool {
        let lowered = reference.lowercased()
        if ids.contains(lowered) { return true }
        guard let space = lowered.firstIndex(of: " ") else { return false }
        return ids.contains(String(lowered[lowered.index(after: space)...]))
    }

    /// The owner as it is; a session by its row: an own row's holder as it
    /// is, any other session's without its name, folder or row. A session
    /// with no row at all cannot be told the owner's, and is not named.
    func shown(_ holder: LeaseHolderView) -> LeaseHolderView {
        guard holder.kind != LeaseHolderView.owner.kind else { return holder }
        if let row = holder.rowId, contains(row) { return holder }
        return anonymous(holder)
    }

    func shown(_ waiter: LeaseWaiterEntry) -> LeaseWaiterEntry {
        var shown = waiter
        shown.holder = self.shown(waiter.holder)
        return shown
    }

    private func anonymous(_ holder: LeaseHolderView) -> LeaseHolderView {
        var shown = holder
        shown.name = nil
        shown.cwd = nil
        shown.rowId = nil
        return shown
    }

    func shown(_ queue: ProjectQueueState) -> ProjectQueueState {
        var shown = queue
        if queue.allowed.own != true { shown.allowed.sessionName = nil }
        shown.desk = self.shown(queue.desk)
        // The runs' desk says nothing of a foreign session; here the row would
        // read as one of the owner's terminal.
        for (index, holder) in queue.desk.holders.enumerated() where holder.session.map(contains) == false {
            shown.desk.holders[index].foreign = true
        }
        for (index, waiter) in queue.desk.waiting.enumerated() where waiter.session.map(contains) == false {
            shown.desk.waiting[index].foreign = true
        }
        return shown
    }

    func shown(_ queue: OutsideQueueShown) -> OutsideQueueShown {
        guard queue.allowed.own != true else { return queue }
        var shown = queue
        shown.allowed.sessionName = nil
        return shown
    }

    func shown(_ proposal: QueueProposalShown) -> QueueProposalShown {
        guard proposal.session.map(contains) != true else { return proposal }
        var shown = proposal
        shown.session = nil
        shown.sessionName = nil
        return shown
    }

    func shown(_ desk: LoadDeskState) -> LoadDeskState {
        var shown = desk
        shown.holders = desk.holders.map { holder in
            guard let session = holder.session, !contains(session) else { return holder }
            var anonymous = holder
            anonymous.session = nil
            anonymous.sessionName = nil
            return anonymous
        }
        shown.waiting = desk.waiting.map { waiter in
            guard let session = waiter.session, !contains(session) else { return waiter }
            var anonymous = waiter
            anonymous.session = nil
            anonymous.sessionName = nil
            return anonymous
        }
        shown.standing = desk.standing.map { standing in
            guard let session = standing.session, !contains(session) else { return standing }
            var anonymous = standing
            anonymous.session = nil
            anonymous.sessionName = nil
            return anonymous
        }
        shown.sessionRuns = desk.sessionRuns.map { run in
            guard let session = run.session, !contains(session) else { return run }
            var anonymous = run
            anonymous.session = nil
            anonymous.sessionName = nil
            return anonymous
        }
        return shown
    }
}
