import Foundation

/// What the desk of the sessions that go on by themselves keeps between
/// cycles beside its book (task 642).
struct ResumeState: Sendable {
    /// Nil till the file is read.
    var book: ResumeBook?
    var written: ResumeBook.Saved?
    /// The words the window is asked to type now, by holder.
    var saying: [String: Task<Void, Never>] = [:]
    /// The servers asked now, by agent.
    var asking: [String: Task<Void, Never>] = [:]
    var lastLook: (wall: Date, monotonic: TimeInterval)?
    /// On the monotonic clock.
    var wokeAt: TimeInterval?
}

/// A session an error stopped goes on by itself once the error is over
/// (task 642): `ResumeBook` decides, this feeds it and asks the window.
extension LiveHelperDaemon {
    /// How long the window may take to bring a console up and type into it.
    static let goOnTimeout: Duration = .seconds(60)

    nonisolated static func resumeHolder(_ vendor: AgentVendor, _ id: String) -> String {
        "\(vendor.rawValue) \(id.lowercased())"
    }

    /// The book, read from its file the first time; none before the helper
    /// has its folders.
    private func resumeBook() -> ResumeBook? {
        if let book = resumeState.book { return book }
        guard let file = resumeFile else { return nil }
        var saved: ResumeBook.Saved?
        do { saved = try file.read() } catch { logFailure(component: "resume", operation: "read", error: error) }
        resumeState.written = saved
        let book = saved.map(ResumeBook.init) ?? ResumeBook()
        resumeState.book = book
        return book
    }

    private var resumeFile: ResumeFile? {
        foundation.map { ResumeFile(folder: $0.paths.baseDirectory) }
    }

    /// Keeps [book], on disk before anything it says is done: false when it
    /// could not be written.
    @discardableResult
    private func keep(_ book: ResumeBook) -> Bool {
        resumeState.book = book
        guard book.saved != resumeState.written, let file = resumeFile else { return true }
        do {
            try file.write(book.saved)
            resumeState.written = book.saved
            return true
        } catch {
            logFailure(component: "resume", operation: "write", error: error)
            return false
        }
    }

    /// What each session waits for, for its row. Turned off, none at once: the
    /// window asks the row before it types.
    var resumeMarks: [String: ResumeMark] {
        shared.settings().goesOnAfterErrors ? resumeState.book?.marks ?? [:] : [:]
    }

    // MARK: - What the sessions say

    /// An event of a session's own turn, never a subagent's.
    func noteResume(of event: HookEvent) {
        guard event.vendor != .agy, event.subagentID == nil, var book = resumeBook() else { return }
        let holder = Self.resumeHolder(event.vendor, event.sessionID)
        let at = event.timestamp
        switch event.event {
        case "StopFailure":
            guard let kind = event.failure, let cause = ResumeCause.ofClaude(kind: kind, text: event.failureText)
            else {
                // One nobody sees the end of: it calls.
                book.ended(holder, answered: false, at: at)
                break
            }
            book.failed(
                holder, cause: cause, at: at, episode: UUID().uuidString.lowercased(), row: resumeRows()[holder])
        case "UserPromptSubmit":
            book.began(holder, ours: event.prompt.map(Self.isWindowsLine) ?? true, at: at)
        case "PostToolUse":
            guard !book.saved.entries.isEmpty else { return }
            book.stepped(holder, at: at)
        case "Stop":
            guard !book.saved.entries.isEmpty else { return }
            book.ended(holder, answered: true, at: at)
        case "Interrupt":
            book.ended(holder, answered: false, at: at)
        case "SessionEnd" where event.stopReason == "clear":
            book.ended(holder, answered: false, at: at)
        default:
            return
        }
        keep(book)
    }

    /// The error a codex turn ended on, new to its conversation.
    func noteResume(ofCodex threadID: String, _ failure: CodexTurnFailure) {
        guard var book = resumeBook() else { return }
        let holder = Self.resumeHolder(.codex, threadID)
        if let cause = failure.info.flatMap(ResumeCause.ofCodex) {
            book.failed(
                holder, cause: cause, at: failure.at, episode: UUID().uuidString.lowercased(),
                row: resumeRows()[holder])
        } else {
            book.ended(holder, answered: false, at: failure.at)
        }
        keep(book)
    }

    // MARK: - The tick

    func tickResumes() async {
        guard var book = resumeBook() else { return }
        noticeResumeSleep()
        book.enable(shared.settings().goesOnAfterErrors, at: dependencies.clock())
        guard !book.saved.entries.isEmpty else {
            keep(book)
            return
        }
        let runs = await trackerState.routine?.runHolders() ?? []
        // The actor may have heard an event meanwhile.
        book = resumeState.book ?? book
        book.enable(shared.settings().goesOnAfterErrors, at: dependencies.clock())
        let world = resumeWorld(runs: runs)
        learnResets(&book, world)
        for agent in book.serversToAsk(world) where resumeState.asking[agent] == nil {
            book.asks(agent, at: world.now)
            ask(agent, at: world.now)
        }
        for step in book.tick(world) where resumeState.saying[step.holder] == nil {
            book.sends(step, at: world.now)
            // Not on disk, a helper started anew would say it again.
            guard keep(book) else {
                book.sent(step, .refused, at: world.now)
                continue
            }
            say(step)
        }
        keep(book)
    }

    private func noticeResumeSleep() {
        let look = (wall: dependencies.clock(), monotonic: dependencies.monotonicClock())
        defer { resumeState.lastLook = look }
        guard let last = resumeState.lastLook else { return }
        let slept = look.wall.timeIntervalSince(last.wall) - (look.monotonic - last.monotonic)
        if slept > Self.shortestSleepWorthNoticing { resumeState.wokeAt = look.monotonic }
    }

    private func ask(_ agent: String, at moment: Date) {
        let probe = dependencies.resumeServers
        resumeState.asking[agent] = Task {
            let answers = await probe.answers(agent)
            resumeState.asking[agent] = nil
            guard answers, var book = resumeState.book else { return }
            book.answered(agent, at: moment)
            keep(book)
        }
    }

    private func say(_ step: ResumeBook.Step) {
        let text = Self.windowsMark + Self.resumeWords(step.why, in: resolvedLanguage())
        resumeState.saying[step.holder] = Task {
            let outcome = await askWindowToGoOn(step, text)
            resumeState.saying[step.holder] = nil
            guard var book = resumeState.book else { return }
            book.sent(step, outcome, at: dependencies.clock())
            keep(book)
        }
    }

    /// Returns once nothing is asked of the window or a server: for the cases.
    func settleResumes() async {
        for task in resumeState.asking.values { await task.value }
        for task in resumeState.saying.values { await task.value }
    }

    /// `app_call session_go_on`: the window brings up the console of the
    /// session unseen, if it has none, and types [text] into it, if the
    /// session still waits for the same error then.
    private func askWindowToGoOn(_ step: ResumeBook.Step, _ text: String) async -> ResumeBook.Outcome {
        guard let appCalls = socket?.appCalls else { return .refused }
        do {
            _ = try await appCalls.call(
                "session_go_on",
                arguments: [
                    "holder": .string(step.holder), "episode": .string(step.episode), "text": .string(text),
                ],
                timeout: Self.goOnTimeout)
            return .went
        } catch let failure as AppCallFailure {
            return failure == .timedOut ? .unknown : .refused
        } catch {
            return .unknown
        }
    }

    /// What a session is told, in the window's language. Never a bare
    /// «продолжи»: the tracker would take it for the owner's word.
    nonisolated static func resumeWords(_ why: ResumeBook.Why, in language: AppLanguage.Resolved) -> String {
        let russian = language == .ru
        let over = switch why {
        case .limit: russian ? "лимит сбросился." : "the limit has reset."
        case .connection: russian ? "связь вернулась." : "the connection is back."
        case .overload: russian ? "сервер должен был освободиться." : "the server should have room again."
        case .youngLogin: russian ? "вход снова работает." : "the login works again."
        case .newLogin: russian ? "сессия под другим входом." : "the session is under another login."
        }
        return over + (russian ? " Продолжи с того места, где остановилась." : " Go on from where you stopped.")
    }

    // MARK: - The world

    private func resumeWorld(runs: Set<String>) -> ResumeWorld {
        let now = dependencies.clock()
        var world = ResumeWorld(now: now, rows: resumeRows(runs: runs))
        world.awake = resumeState.wokeAt.map {
            dependencies.monotonicClock() - $0 >= RoutineBook.awakeForASession
        } ?? true
        // A store that cannot be asked says nothing against it.
        world.hasNameService = dependencies.nameService.hasNameService() ?? true
        world.sessionsSeen = sessionRegistry.hasCycled && shared.settings().monitoringEnabled
        for entry in rateLimitBook.entries {
            world.limits[ResumeBook.account(AgentVendor.claude.rawValue, entry.accountSlot)] = Self.polled(entry)
        }
        if let entry = codexRateLimitBook.entry {
            world.limits[ResumeBook.account(AgentVendor.codex.rawValue, nil)] = Self.polled(entry)
        }
        return world
    }

    private nonisolated static func polled(_ entry: LoginRateLimits) -> ResumeLimits? {
        entry.polled.map { polled in
            ResumeLimits(
                polledAt: polled.at,
                windows: entry.windows.values.map { .init(used: $0.usedPercentage, resetsAt: $0.resetsAt) }
                    + polled.models.map { .init(used: $0.usedPercentage, resetsAt: $0.resetsAt) })
        }
    }

    /// The sessions by holder, those unloaded too.
    private func resumeRows(runs: Set<String> = []) -> [String: ResumeRow] {
        guard let snapshot = shared.snapshot() else { return [:] }
        let tracked = Dictionary(
            sessionRegistry.sessionsAndShape().0.map { ($0.id, $0) }, uniquingKeysWith: { one, _ in one })
        var rows: [String: ResumeRow] = [:]
        for row in snapshot.unloadedSessions {
            guard let id = Self.sleepingID(of: row) else { continue }
            let holder = Self.resumeHolder(row.vendor, id)
            rows[holder] = ResumeRow(
                mayGoOn: row.own == true, holdsRun: runs.contains(holder), login: row.accountSlot)
        }
        for row in snapshot.agents {
            guard let id = row.conversationId else { continue }
            let holder = Self.resumeHolder(row.vendor, id)
            let asks = row.askingSince != nil || row.picker != nil || row.permissionAsk != nil
            rows[holder] = ResumeRow(
                mayGoOn: row.own == true && row.startedBy == AgentSessionOrigin.owner.rawValue
                    && (row.vendor == .codex || row.jobId != nil),
                holdsRun: runs.contains(holder),
                busy: asks || AgentSessionState(rawValue: row.state)?.ear != .console,
                login: row.accountSlot, startedAt: tracked[row.id]?.ownProcess?.startDate)
        }
        return rows
    }

    /// When the limits reset that sessions wait for and that came without
    /// it: by the error's own record, else by the used up windows of its
    /// login.
    private func learnResets(_ book: inout ResumeBook, _ world: ResumeWorld) {
        for (holder, entry) in book.saved.entries
        where entry.cause == .limit && entry.phase == .armed && entry.resetsAt == nil && !entry.newLogin {
            let vendor = ResumeBook.agent(holder)
            var known: Date?
            if vendor == AgentVendor.claude.rawValue {
                known = claudeReset(of: holder, since: entry.failedAt.addingTimeInterval(-60))
            }
            let windows = vendor == AgentVendor.claude.rawValue
                ? rateLimitBook.entries.first { $0.accountSlot == entry.login }?.windows
                : codexRateLimitBook.entry?.windows
            known = known ?? windows?.values.filter { $0.usedPercentage >= 100 }.compactMap(\.resetsAt).max()
            if let known { book.learned(holder, episode: entry.episode, resetsAt: known) }
        }
    }

    private func claudeReset(of holder: String, since moment: Date) -> Date? {
        let row = shared.snapshot()?.agents.first {
            $0.vendor == .claude && $0.conversationId.map { Self.resumeHolder(.claude, $0) } == holder
        }
        guard let job = row?.jobId.flatMap(dependencies.claudeJobs.job(id:)),
              let url = dependencies.claudeJobs.transcript(of: job) else { return nil }
        return ClaudeLimitReset.read(url, since: moment)
    }
}
