import Foundation

/// The helper's side of the reviews the app runs (task 390): the one
/// `ReviewDesk`, its tick in the cycle, the trackers' changes it hears, the
/// programs the helper before left, and what it asks of the helper — the
/// limits, the logins, the brief's copy and the word to the session.
extension LiveHelperDaemon {
    /// The folders of the reviews' programs, beside the routines' logs.
    static func reviewRuns(baseDirectory: URL) -> String {
        (trackerSnapshotCache(baseDirectory: baseDirectory) as NSString).deletingLastPathComponent + "/"
            + ReviewDesk.rootName
    }

    /// The desk, made on first use; none after the helper stopped.
    func reviewDesk() -> ReviewDesk? {
        if let made = trackerState.review { return made }
        guard !trackerState.stopped else { return nil }
        let base = baseDirectory
        let keeper = foundation?.hookManager.keeperURLs.map(\.path) ?? []
        let runner = dependencies.reviewCommands ?? RoutineCommandRunner(
            root: Self.reviewRuns(baseDirectory: base), path: trackerState.terminalPath,
            keeper: { keeper.first(where: FileManager.default.isExecutableFile) }, families: ReviewDesk.families)
        let runBinary = foundation?.hookManager.runURL.path
        let codexHome = Self.codexHome(environment: ProcessInfo.processInfo.environment)
        let desk = ReviewDesk(
            trackers: { [weak self] project in
                guard let self else { throw LiveHelperDaemonError.stageUnavailable }
                return try await self.sessionTrackerDesk(project: project)
            },
            commands: runner,
            port: ReviewPort(
                workflow: { [weak self] project in await self?.trackerWorkflow(project: project) },
                candidates: { [weak self] project, number in
                    await self?.reviewCandidates(project: project, number: number)
                        ?? ReviewCandidates(reviewers: [], judges: [])
                },
                language: { [weak self] in await self?.briefLanguage ?? .en },
                backAt: { [weak self] vendor, login in await self?.reviewBackAt(vendor, login: login) },
                login: { [weak self] holder in await self?.reviewLogin(holder: holder) ?? .unnamed },
                mcpServers: {
                    let config = (try? String(contentsOfFile: codexHome + "/config.toml", encoding: .utf8)) ?? ""
                    return ReviewCommands.codexMCPServers(config: config)
                },
                briefCopy: { project, number, brief, source in
                    let copy = Self.briefCopy(base: base.path, project: project, task: number, brief: brief)
                    try Self.layBriefCopy(from: source, to: copy)
                    return copy
                },
                runBinary: { runBinary },
                tell: { [weak self] project, telling in await self?.tellReview(project: project, telling) ?? false }),
            clock: dependencies.clock, monotonic: dependencies.monotonicClock, zone: dependencies.timeZone)
        trackerState.review = desk
        return desk
    }

    /// Takes up the programs the helper before left, then reads every
    /// project the helper knows for the reviews that go, as the helper
    /// starts: in this order, or a review whose program goes on would get a
    /// second one.
    func readReviewTasks() async {
        guard let desk = reviewDesk() else { return }
        await desk.adopt()
        for project in Set(trackerState.desks.keys).union(trackerState.projects).sorted() {
            await desk.refresh(project: project)
        }
        await noteReviews(desk)
    }

    /// Keeps what the cycle and the snapshot read of the desk: whether a
    /// program goes, and the sessions that wait for a review. The snapshot is
    /// published anew when those changed: the window calls the owner to a
    /// session by its row.
    private func noteReviews(_ desk: ReviewDesk) async {
        lastReviewGoing = await desk.isGoing
        let holders = await desk.holders
        guard holders != trackerState.reviewHolders else { return }
        trackerState.reviewHolders = holders
        guard let current = shared.snapshot() else { return }
        await publish(current)
    }

    /// Where the log of the review [run] of task [number] is, for the tab to
    /// open it as a file: while a program goes, where it writes, there yet
    /// or not; after, only a log still there.
    func reviewLogPath(project: String, number: Int, run: ReviewRun) -> String? {
        guard let path = reviewDesk()?.log(project: project, number: number, id: run.id) else { return nil }
        return run.goes || FileManager.default.fileExists(atPath: path) ? path : nil
    }

    /// The reviews of [project] read anew after its tracker changed.
    func noteReviewChange(project: String) async {
        guard let desk = trackerState.review ?? reviewDesk() else { return }
        await desk.refresh(project: project)
        await noteReviews(desk)
    }

    /// The tick of the reviews, from the cycle.
    func tickReviewTasks() async {
        guard let desk = trackerState.review else { return }
        await desk.tick()
        await noteReviews(desk)
    }

    /// The owner's "Stop", or "Again" ([again]), on the review of task
    /// [number] the app runs (`review_stop`, `review_again`).
    func ownersReview(project: String, number: Int, again: Bool, context: RequestContext) async throws
        -> HelperRouteResponse
    {
        guard try await passesOwnersLocks(context) else { throw TrackerRouteRefusal.ownerOnly }
        let tracker = try await trackerDesk(for: project)
        let place = await tracker.index().project
        guard let desk = reviewDesk() else { throw LiveHelperDaemonError.stageUnavailable }
        if again {
            try await desk.again(project: place, number: number)
        } else {
            try await desk.stop(project: place, number: number)
        }
        await noteReviews(desk)
        return HelperRouteResponse(
            type: again ? "tracker_review_again" : "tracker_review_stopped",
            payload: ["number": .number(Double(number))])
    }

    /// Who may review and judge task [number] of [project]: its workflow's
    /// lists, the reviewers of the session's own vendor last.
    func reviewCandidates(project: String, number: Int) async -> ReviewCandidates {
        let workflow = trackerWorkflow(project: project)
        let item = await trackerState.desks[project]?.index().item(number)
        let agents = item.flatMap { TrackerDesk.cycle(of: $0, in: workflow)?.reviewAgents } ?? .standard
        var author: AgentVendor?
        if case .session(let vendor, _)? = item?.session.flatMap(Self.trackerHolder) { author = vendor }
        return ReviewCandidates(
            reviewers: agents.reviewers(author: author), judges: agents.judges, writes: agents.writes ?? [])
    }

    /// When [vendor]'s spent limit is back for [login]: by the limits the
    /// status lines and Codex's threads last said.
    func reviewBackAt(_ vendor: AgentVendor, login: ClaudeLogin) -> Date? {
        let now = dependencies.clock()
        switch vendor {
        case .claude:
            return ReviewBook.backAt(rateLimitBook.entries.first { $0.accountSlot == login.accountSlot }, now: now)
        case .codex:
            return ReviewBook.backAt(codexRateLimitBook.entry, now: now)
        default:
            return nil
        }
    }

    /// The login of [holder]'s Claude Code session, its job's laid over its
    /// process's; the shared one for a holder unknown or of another vendor.
    func reviewLogin(holder: String?) -> ClaudeLogin {
        guard case .session(.claude, let id)? = holder.flatMap(Self.trackerHolder) else { return .unnamed }
        let rows = shared.snapshot()?.agents ?? []
        guard let row = rows.first(where: {
            $0.vendor == .claude && ($0.threadId ?? $0.conversationId)?.lowercased() == id.lowercased()
        }), let session = sessionRegistry.sessionsAndShape().0.first(where: { $0.id == row.id })
        else { return .unnamed }
        return Self.login(of: session, runningJob: row.jobId, in: dependencies.claudeJobs)
    }

    /// Says [telling] to its holder: into the box of a session asleep or at
    /// work, which hears it at its next call; typed into the console of a
    /// session at rest by the window. True once it went, or when nobody is
    /// there to hear it; false to try again at a later tick.
    func tellReview(project: String, _ telling: ReviewTelling) async -> Bool {
        guard let value = telling.holder, let holder = Self.trackerHolder(value) else { return true }
        let facts = await routineTickFacts()
        // Before the first cycle a session is not known yet: gone it is not.
        guard facts.sessionsSeen else { return false }
        let (alive, busy, _) = facts.session(value)
        guard alive else { return true }
        if busy || trackerAsleep(holder) {
            return tellTracker(holder, telling.text, process: telling.process, about: telling.number)
        }
        return await askWindowToSay(
            RoutineSay(
                project: project, number: telling.number, run: telling.run, holder: value,
                process: telling.process, text: telling.text))
    }

    /// Where Codex keeps its settings: `CODEX_HOME`, else `~/.codex`.
    nonisolated static func codexHome(environment: [String: String]) -> String {
        if let home = environment["CODEX_HOME"], !home.isEmpty { return home }
        return FileManager.default.homeDirectoryForCurrentUser.path + "/.codex"
    }
}
