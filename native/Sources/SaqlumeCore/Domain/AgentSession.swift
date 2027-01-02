import Foundation

enum AgentVendor: String, CaseIterable, Codable, Equatable, Sendable {
    case codex
    case claude
    case agy

    /// The vendors whose hook configuration Saqlume writes, in the order hook
    /// rollback undoes them. Order matters there, so it is stated with the type
    /// rather than as a literal far away from it.
    ///
    /// Every case is in it again, and it stays written out rather than derived
    /// from `allCases`: recognising a vendor reads what the system already shows
    /// about a process, and installing a hook writes a file that belongs to
    /// somebody else. A vendor is added here when the editor knows the shape of
    /// its file — which for agy happened a few hours after it was recognised.
    static let installationOrder: [AgentVendor] = [.codex, .claude, .agy]
}

struct AgentSession: Codable, Equatable, Sendable {
    let id: String
    let vendor: AgentVendor
    let state: String
    let cwdBasename: String

    /// Where the agent works, whole, with the owner's home written `~`.
    ///
    /// Folded to `~` here rather than on the panel's side so the user name never
    /// leaves this process — not in the snapshot, not in the journal, not in a
    /// diagnostic export. A live fact like the load: sent every cycle, never
    /// stored. The database keeps [cwdBasename] and nothing more.
    let cwd: String?

    /// The main checkout of the repository [cwd] is a worktree of, written as
    /// [cwd] is, and nothing when the session works in its checkout or outside
    /// git. The owner's sections of that folder are this session's too. See
    /// `GitProject`.
    let project: String?

    /// What the owner called this session, when the agent publishes it — and
    /// nothing when it does not. Never stored and never exported.
    let name: String?

    /// Which of the three sources the state came from, spelled as the tracker
    /// spells it. The state alone no longer says: `working` can arrive from a
    /// hook or from the agent's session file.
    let stateSource: String

    /// When an event of this session's hooks last reached the helper, and
    /// nothing when none ever has.
    ///
    /// The state above says which of the three sources won; this says whether
    /// the first one is still speaking at all. The two answer different
    /// questions, and only together do they tell a session whose hooks are
    /// silent from one that is simply not working: a row saying «Работает» from
    /// a hook that last spoke nine minutes ago is a row about to be wrong. The
    /// deduction that took twenty minutes on 2026-09-11 — timing the expiry of
    /// a stale word backwards — is one field read here.
    let lastHookEventAt: Date?

    /// When the session's root process started.
    ///
    /// Sessions of one project are alike in everything else the helper is
    /// allowed to look at — same vendor, same directory, often the same state —
    /// and this is part of what tells them apart. It used to be the only part
    /// that held still, because the identifier moved whenever a hook bound; the
    /// identifier answers for the process now and holds still too.
    let startedAt: Date

    /// When the session's conversation began, which a resumed one began long
    /// before its process: see `ConversationStarts`. Nothing where the helper
    /// does not know it — agy, a conversation with no message yet.
    let conversationStartedAt: Date?

    /// The conversation's own id, the one its agent names it by: Claude
    /// Code's session, codex's thread. The card of a session shows it, «id
    /// сессии добавь, чтобы оно было во всех сессиях» (the owner,
    /// 2026-11-09). Nothing where the helper does not know it.
    let conversationId: String?

    /// The root process, as `ps` and a terminal multiplexer show it to the owner.
    ///
    /// The identifier is built from this and does not outlive it, but it is not a
    /// substitute for it: what the owner types into `kill` is the number.
    /// Nothing for a row of a thread no window shows: it has no process of its
    /// own, and nothing to stop. See [threadId].
    let pid: Int32?

    /// What the whole tree is using, as of this snapshot.
    ///
    /// These used to be read out of the history answer, which returns the
    /// oldest rows of its window: with several agents running, the card showed
    /// numbers from forty minutes ago. The daemon measures them every cycle
    /// anyway.
    /// Fully busy cores across the whole tree, not a share of the machine.
    ///
    /// The same unit the loop rule is judged in and the same one `top` prints, so
    /// what the card says can be compared with both. The stored sample beside this
    /// keeps the machine share: the history chart is about the machine, and this
    /// is about one tree.
    let cpuCores: CoreEquivalents
    let memoryBytes: UInt64
    let processCount: Int

    /// Who started the session, spelled as the tracker spells it. A build that
    /// does not send this is read as the owner's, which is what every session
    /// was before the field existed.
    let startedBy: String

    /// When the current episode of waiting for the owner began. Nothing while
    /// the agent is not waiting; a helper from before the field sends nothing.
    let waitingSince: Date?

    /// When the current stretch of work began. Nothing while the agent is not
    /// working, and nothing from a helper too old to say. The mirror of
    /// `waitingSince`: the panel reads it as «how long», beside the load.
    let workingSince: Date?

    /// When the job the agent left behind began holding this session, and
    /// nothing while it holds none. The panel reads it as «how long», beside the
    /// other two; a helper from before the field sends nothing.
    let backgroundSince: Date?

    /// When the session came to the state it is in, whatever the state, and
    /// nothing when no one can say; a helper from before the field sends
    /// nothing. The panel's time for a row the three above are not about.
    let stateSince: Date?

    /// Since when the agent has had a question on its screen by its own
    /// session file — a picker, a permission, a dialog — whatever the state
    /// says, and nothing while it has none, for an agent that keeps no such
    /// file, or from a helper too old to say. See
    /// `TrackedAgentSession.askingSince`.
    let askingSince: Date?

    /// How old that job is, which the field above stops answering the moment the
    /// owner walks into the session's terminal: that one counts how long he has
    /// been away, this one how long the job has held. The banner is written from
    /// this, and so nothing but the end of the episode moves it.
    let jobHeldSince: Date?

    /// Whether the job has held long enough to call him out loud. On the wire
    /// only while the call stands: a session not calling says nothing here, and
    /// neither does a helper too old to call.
    let jobAsksOutLoud: Bool?

    /// The kind of the API error that ended the turn this session waits at, as
    /// the agent spelled it (`server_error`, `rate_limit`, ...), or who cut the
    /// turn when not the owner did (`interrupt.permission_denied`,
    /// `interrupt.other`, `interrupt.session`, task 189). On the wire only
    /// while it waits after such a turn; a helper too old to know says
    /// nothing. See `TrackedAgentSession.turnFailure`.
    let turnFailure: String?

    /// The question of permission the session waits on, its tool and what it
    /// is about to do: on the wire only while it waits on one the bridge
    /// named, and the window shows it at the end of the Conversation; a
    /// helper too old to know says nothing. Never on disk. See
    /// `TrackedAgentSession.permissionAsk`.
    let permissionAsk: PermissionAsk?

    /// When the owner's compaction (`/compact`) began, while it goes on:
    /// on the wire only then. See `TrackedAgentSession.compactingSince`.
    let compactingSince: Date?

    /// When the agent's own compaction began, while it goes on: on the
    /// wire only then. See `TrackedAgentSession.agentCompactingSince`.
    let agentCompactingSince: Date?

    /// The owner's last compaction of the session that ended. See
    /// `TrackedAgentSession.lastCompaction`.
    let lastCompaction: CompactionSpan?

    /// Whether the owner has seen that episode, spelled as the tracker spells it
    /// (`SessionAttention`). Nothing while the agent is neither waiting nor
    /// holding a job that has asked for him.
    let attention: String?

    /// Since when codex has asked the owner a question while its turn goes
    /// on that he has not answered, and its first line, the banner's words
    /// (`TrackedAgentSession.askedMidTurnSince`, task 403). On the wire only
    /// while the episode stands; a window built before them calls nothing.
    let askedMidTurnSince: Date?
    let askedMidTurnText: String?

    /// Which model this session runs, and which of two answers that is —
    /// `reported` when the run named it in its hooks (task 329) or on its own
    /// command line, `configured`
    /// when it named none and this is what the vendor's settings say. Both or
    /// neither: a model without its source is a claim the panel cannot weigh,
    /// because the setting is the weaker of the two — a model chosen inside a
    /// session changes what it asks and leaves that file alone.
    let model: String?
    let modelSource: String?

    /// Which of Claude Code's logins this session signs in with, in the word the
    /// owner's alias gives it (`c1` for `~/.claude-auth-1`), and nothing for the
    /// shared login, for any other vendor, or from a helper too old to read it.
    ///
    /// The owner keeps one login per alias and moves a project between them when
    /// a limit runs out; `/status` names whichever login wrote the shared
    /// configuration last. A live fact read from the environment the process was
    /// started with, and for a background job from what the job saved laid over
    /// it — the word, never the directory, and never stored.
    let accountSlot: String?

    /// The version of the agent's program the session's process runs, as the
    /// path of its executable names it (`2.1.312`), and nothing where the path
    /// names none or from a helper too old to say. A live fact, never stored.
    /// See `AgentRecognizer.cliVersion(ofExecutable:)`.
    let cliVersion: String?

    /// The program that started this session, and where that program lives.
    ///
    /// Only for a session a program started: the owner's own were started by his
    /// shell, and the terminal already says where that is. The path is what makes
    /// the name worth reading — `bun` says nothing, and
    /// `~/.claude/plugins/…/claude-mem/…/worker-service.cjs` says everything —
    /// so it is the file the program was given to run when the program is a
    /// runtime, and the program's own executable otherwise.
    let parentName: String?
    let parentPath: String?

    /// The plugin of Claude Code that started this session, by the plugin's
    /// own name (`claude-mem`), and nothing when the program is no plugin.
    ///
    /// The path says it too, but only to whoever reads the path: the owner took
    /// a plugin's sessions for Claude's own work, by his word of 2026-10-19. A
    /// word the panel can put on the row itself.
    let parentPlugin: String?

    /// The name of the session this one was started from, and nothing when no
    /// ancestor is a session.
    ///
    /// The word on that session's own row — what the agent calls it, or the
    /// directory it works in when nothing has named it — so that the card and
    /// the row say one name. The identifier is not sent: the panel has nothing
    /// to do with it, and the session is alive by construction, having been
    /// found in the process table of this very cycle. See
    /// `docs/records/2026-09-12-parent-session-line-design.md`.
    let parentSessionName: String?

    /// Which session that is, and nothing when there is no parent.
    ///
    /// The name answers «whose work is this», and the panel needs no identifier
    /// for that. The place on the list is another question: a child stands with
    /// its parent, and to stand with a row you have to know which row it is —
    /// two sessions of one project wear one word. The identifier of a session
    /// the panel already addresses every action by. See
    /// `docs/records/2026-09-14-a-family-of-sessions-holds-together-design.md`.
    let parentSessionId: String?

    /// The terminal the session is shown in, as `ps` names it (`ttys041`), and
    /// nothing for a process without one. Which window shows that terminal is the
    /// host's to find out; the helper knows no terminal by name.
    let tty: String?

    /// The process the terminal [tty] names was opened with: the leader of its
    /// session. A terminal closed is the next one's by the same name, and a row
    /// may name it a scan or two after: the window knows its own terminals by
    /// this and no other row for theirs (task 528). Nothing where it is not
    /// known.
    let ttyLeader: Int32?

    /// The terminal of the nearest ancestor that has one, and nothing when the
    /// session has its own or when no ancestor has one either.
    ///
    /// A session started by another session gets no terminal of its own, and its
    /// work happens in the tab of the one that started it. Sent beside [tty]
    /// rather than in place of it: [tty] means «this session's terminal», and it
    /// is what says whether the owner is sitting in it. See
    /// `docs/records/2026-09-09-session-parent-navigation-design.md`.
    let ancestorTty: String?

    /// The background job of Claude Code this session is, by its directory —
    /// the eight hexadecimal digits `claude agents` shows and `claude attach`
    /// takes — and nothing for any other session.
    ///
    /// What the panel opens the conversation by in a console of its own, when
    /// no terminal shows it. A live fact, like the terminal: sent every cycle,
    /// never stored and never exported. See
    /// `docs/records/2026-10-15-what-a-claude-viewer-shows-design.md`.
    let jobId: String?

    /// The name the owner gave this job's conversation and Claude Code did not
    /// keep, when it did not: a `/rename` typed in a window before the
    /// conversation went to the background. [name] is then the job's digits.
    /// See `ClaudeJobReading.forgottenName(of:)`.
    let forgottenName: String?

    /// What the job of this row says it is doing, and nothing for a row that is
    /// no job's. See `ClaudeJob.detail`. A live fact, never stored.
    let jobDetail: String?

    /// What the session said about its own work through `set_summary`, and
    /// nothing from one that never said. See `SessionSummary`.
    let summary: SessionSummary?

    /// Which conversation of the session's own history this row is, and how
    /// long it is (`SessionConversationBook`); nothing before its first
    /// message.
    let conversation: ConversationMark?

    /// The picker of Claude Code (`AskUserQuestion`) the session waits on
    /// while Saqlume's picker guard holds it (`PickerDesk`), for the window
    /// to show it and answer it; nothing otherwise.
    let picker: PendingPicker?

    /// The questions of a picker the session waits on in its console alone,
    /// none of the guards holding it (`ConsoleQuestionWatch`): for the
    /// window to show, and the owner to answer in the console. Nothing
    /// otherwise, and never beside [picker]. A live fact, never stored.
    let consoleQuestions: [PickerQuestion]?

    /// The questions codex asked while its turn goes on that are still open
    /// (`SessionConversationBook.openAsks`), for the window to show and
    /// answer; nothing with none, or from another agent (task 518).
    let codexQuestions: [PendingCodexQuestion]?

    /// How full the session's context is, as its status line last said
    /// (`SessionContextBook`); nothing from a session whose line has not
    /// spoken since its conversation began, and from any but Claude Code's.
    let contextWindow: ContextWindow?

    /// The thread of codex's shared server this row is, when no window shows
    /// it and the row stands for the thread alone, or the thread a window's
    /// row shows — and nothing for any other row. A row with no pid is the
    /// thread's own: what the panel opens by `codex resume <id>` in a terminal
    /// of its own. What the owner's press makes his, as [jobId] is for Claude
    /// Code (`OwnSessionKey.thread`). A live fact, like [jobId]. See
    /// `docs/records/2026-10-22-codex-background-thread-design.md`.
    let threadId: String?

    /// The thread of codex's shared server a window's row still holds what
    /// it holds under, when it is not the one the row shows: the thread the
    /// window left by `/new` or `/resume`, until its leases and tasks follow
    /// the window to the new one (`CodexWindowThreads`). Nothing for any
    /// other row, and nothing for a thread another process names too. What
    /// the window finds the row's holdings by (task 308).
    let previousThreadId: String?

    /// Whether this session is the owner's — launched by Saqlume, made
    /// Saqlume's by his press, or started by one that is — and so may use what
    /// Saqlume lends an agent. Said for every row of a cycle; nothing only from
    /// a helper too old to say, which the panel reads as foreign. See
    /// `OwnSessionRule` and `docs/records/2026-10-19-own-sessions-design.md`.
    let own: Bool?

    /// Whether the app runs the review of a task this session holds (task
    /// 390): its turn ended on `start_review`, and what it waits for is the
    /// review, not the owner. Only on the wire, and only when true: set where
    /// the snapshot is published (`Snapshot.marking(reviewing:)`).
    private(set) var reviewing: Bool? = nil

    /// Whether the result of that review is there and does not reach the
    /// session, its turn over (task 632): the window calls the owner to it,
    /// a job going on under it or not. Set with [reviewing], only when true.
    private(set) var reviewUnheard: Bool? = nil

    /// Grows with every boundary of what is kept of the changes of this
    /// row's conversation (task 453), and as the session goes to another
    /// copy: the window asks for them again when it does. Nothing where
    /// nothing is kept. Set with [reviewing].
    private(set) var changes: Int? = nil

    /// What the session waits for before it goes on by itself after an error
    /// (task 642). Set with [reviewing], only while it waits.
    private(set) var resuming: ResumeMark? = nil

    /// What the session said it waits for (`set_summary`'s `waiting`, task
    /// 529): nothing when it said none, or nothing is left to wake it.
    var waiting: WaitMark?

    init(
        id: String,
        vendor: AgentVendor,
        state: String,
        cwdBasename: String,
        startedAt: Date,
        conversationStartedAt: Date? = nil,
        conversationId: String? = nil,
        pid: Int32?,
        cwd: String? = nil,
        project: String? = nil,
        name: String? = nil,
        stateSource: String = SessionStateSource.process.rawValue,
        lastHookEventAt: Date? = nil,
        cpuCores: CoreEquivalents = CoreEquivalents(cores: 0),
        memoryBytes: UInt64 = 0,
        processCount: Int = 0,
        startedBy: String = AgentSessionOrigin.owner.rawValue,
        waitingSince: Date? = nil,
        workingSince: Date? = nil,
        backgroundSince: Date? = nil,
        stateSince: Date? = nil,
        askingSince: Date? = nil,
        jobHeldSince: Date? = nil,
        jobAsksOutLoud: Bool? = nil,
        turnFailure: String? = nil,
        permissionAsk: PermissionAsk? = nil,
        compactingSince: Date? = nil,
        agentCompactingSince: Date? = nil,
        lastCompaction: CompactionSpan? = nil,
        attention: String? = nil,
        askedMidTurnSince: Date? = nil,
        askedMidTurnText: String? = nil,
        model: String? = nil,
        modelSource: String? = nil,
        accountSlot: String? = nil,
        cliVersion: String? = nil,
        parentName: String? = nil,
        parentPath: String? = nil,
        parentPlugin: String? = nil,
        parentSessionName: String? = nil,
        parentSessionId: String? = nil,
        tty: String? = nil,
        ttyLeader: Int32? = nil,
        ancestorTty: String? = nil,
        jobId: String? = nil,
        forgottenName: String? = nil,
        jobDetail: String? = nil,
        summary: SessionSummary? = nil,
        conversation: ConversationMark? = nil,
        picker: PendingPicker? = nil,
        consoleQuestions: [PickerQuestion]? = nil,
        codexQuestions: [PendingCodexQuestion]? = nil,
        contextWindow: ContextWindow? = nil,
        threadId: String? = nil,
        previousThreadId: String? = nil,
        own: Bool? = nil,
        waiting: WaitMark? = nil
    ) {
        self.id = id
        self.vendor = vendor
        self.state = state
        self.cwdBasename = cwdBasename
        self.cwd = cwd
        self.project = project
        self.name = name
        self.stateSource = stateSource
        self.lastHookEventAt = lastHookEventAt
        self.startedAt = startedAt
        self.conversationStartedAt = conversationStartedAt
        self.conversationId = conversationId
        self.pid = pid
        self.cpuCores = cpuCores
        self.memoryBytes = memoryBytes
        self.processCount = processCount
        self.startedBy = startedBy
        self.waitingSince = waitingSince
        self.workingSince = workingSince
        self.backgroundSince = backgroundSince
        self.stateSince = stateSince
        self.askingSince = askingSince
        self.jobHeldSince = jobHeldSince
        self.jobAsksOutLoud = jobAsksOutLoud
        self.turnFailure = turnFailure
        self.permissionAsk = permissionAsk
        self.compactingSince = compactingSince
        self.agentCompactingSince = agentCompactingSince
        self.lastCompaction = lastCompaction
        self.attention = attention
        self.askedMidTurnSince = askedMidTurnSince
        self.askedMidTurnText = askedMidTurnText
        self.model = model
        self.modelSource = modelSource
        self.accountSlot = accountSlot
        self.cliVersion = cliVersion
        self.parentName = parentName
        self.parentPath = parentPath
        self.parentPlugin = parentPlugin
        self.parentSessionName = parentSessionName
        self.parentSessionId = parentSessionId
        self.tty = tty
        self.ttyLeader = ttyLeader
        self.ancestorTty = ancestorTty
        self.jobId = jobId
        self.forgottenName = forgottenName
        self.jobDetail = jobDetail
        self.summary = summary
        self.conversation = conversation
        self.picker = picker
        self.consoleQuestions = picker == nil ? consoleQuestions : nil
        self.codexQuestions = codexQuestions?.isEmpty == true ? nil : codexQuestions
        self.contextWindow = contextWindow
        self.threadId = threadId
        self.previousThreadId = previousThreadId
        self.own = own
        self.waiting = waiting
    }

    /// The same session marked as waiting for the review of a task it holds,
    /// when [holders], the sessions with one, name it: written as a tracker
    /// writes its holder, in lower case. Only a turn that simply ended is
    /// such a wait: a permission, a question on the screen, a turn cut
    /// short and a session that says it waits for the owner still call them.
    /// So does one of [unheard], whom the result of its review does not reach:
    /// with nothing else to call the owner to, a question among it.
    /// With how the [changes] of its conversation grew, by their names in the
    /// store (`ChangeOwner`), and with what it waits for in [resuming] before
    /// it goes on after the error its turn ended on, unless it asks something.
    func marked(
        reviewing holders: Set<String>, unheard: Set<String> = [], changes marks: [String: Int] = [:],
        resuming: [String: ResumeMark] = [:]
    ) -> AgentSession {
        let ids = switch vendor {
        case .claude: [conversationId]
        case .codex: [threadId, conversationId, previousThreadId]
        case .agy: [String?]()
        }
        let names = ids.compactMap { id in id.map { "\(vendor.rawValue) \($0.lowercased())" } }
        func named(in holders: Set<String>) -> Bool { names.contains(where: holders.contains) }
        let noQuestion = askingSince == nil && picker == nil && permissionAsk == nil
        let asksNothing = noQuestion && turnFailure == nil && waiting?.for != SessionWait.Whom.owner.rawValue
        var marked = self
        marked.reviewing =
            asksNothing && state == AgentSessionState.waitingInput.rawValue && named(in: holders) ? true : nil
        marked.reviewUnheard =
            asksNothing && askedMidTurnSince == nil && AgentSessionState(rawValue: state)?.ear == .console
                && named(in: unheard) ? true : nil
        marked.changes = conversation?.changes(in: marks)
        marked.resuming = noQuestion && AgentSessionState(rawValue: state)?.ear == .console
            ? names.lazy.compactMap { resuming[$0] }.first : nil
        // Not for a thread the row's window has left.
        if let left = previousThreadId, marked.resuming != nil,
           resuming["\(vendor.rawValue) \(left.lowercased())"] == marked.resuming { marked.resuming = nil }
        // It goes on by itself, whatever it said it waits for (task 666).
        if marked.resuming != nil, marked.waiting?.isOwn == false { marked.waiting = nil }
        return marked
    }

    /// The same session with its episode's attention changed and nothing else.
    func marked(attention: SessionAttention) -> AgentSession {
        copy(attention: attention.rawValue, own: own, summary: summary, conversation: conversation, picker: picker, permissionAsk: permissionAsk, contextWindow: contextWindow, consoleQuestions: consoleQuestions)
    }

    /// The same session, the owner's or not, and nothing else changed.
    func with(own: Bool) -> AgentSession {
        copy(attention: attention, own: own, summary: summary, conversation: conversation, picker: picker, permissionAsk: permissionAsk, contextWindow: contextWindow, consoleQuestions: consoleQuestions)
    }

    /// The same session with what it just said about its work, and its
    /// conversation as long as it is now.
    func with(summary: SessionSummary, conversation: ConversationMark?) -> AgentSession {
        copy(attention: attention, own: own, summary: summary, conversation: conversation, picker: picker, permissionAsk: permissionAsk, contextWindow: contextWindow, consoleQuestions: consoleQuestions)
    }

    /// The same session with the question in its console gone.
    func withoutConsoleQuestions() -> AgentSession {
        copy(attention: attention, own: own, summary: summary, conversation: conversation, picker: picker, permissionAsk: permissionAsk, contextWindow: contextWindow, consoleQuestions: nil)
    }

    /// The same session with the picker it waits on now, or none.
    func with(picker: PendingPicker?) -> AgentSession {
        copy(attention: attention, own: own, summary: summary, conversation: conversation, picker: picker, permissionAsk: permissionAsk, contextWindow: contextWindow, consoleQuestions: consoleQuestions)
    }

    /// The same session with its question of permission offering the
    /// answers of [pending], the question the guard holds for it, or none;
    /// or with [pending] itself where its hooks named none
    /// (`PermissionAsk.shown`).
    func with(permissionQuestion pending: PendingPermission?) -> AgentSession {
        copy(
            attention: attention, own: own, summary: summary, conversation: conversation, picker: picker,
            permissionAsk: PermissionAsk.shown(held: permissionAsk, pending: pending, askingSince: askingSince),
            contextWindow: contextWindow, consoleQuestions: consoleQuestions
        )
    }

    /// The same session with how full its context is now.
    func with(contextWindow: ContextWindow?) -> AgentSession {
        copy(attention: attention, own: own, summary: summary, conversation: conversation, picker: picker, permissionAsk: permissionAsk, contextWindow: contextWindow, consoleQuestions: consoleQuestions)
    }

    /// The same session with the model its hooks named (task 329), which
    /// the session reported itself; the model as it was where none.
    func with(reportedModel: String?) -> AgentSession {
        copy(
            attention: attention, own: own, summary: summary, conversation: conversation, picker: picker,
            permissionAsk: permissionAsk, contextWindow: contextWindow, reportedModel: reportedModel,
            consoleQuestions: consoleQuestions
        )
    }

    private func copy(
        attention: String?, own: Bool?, summary: SessionSummary?, conversation: ConversationMark?,
        picker: PendingPicker?, permissionAsk: PermissionAsk?, contextWindow: ContextWindow?,
        reportedModel: String? = nil, consoleQuestions: [PickerQuestion]?
    ) -> AgentSession {
        AgentSession(
            id: id,
            vendor: vendor,
            state: state,
            cwdBasename: cwdBasename,
            startedAt: startedAt,
            conversationStartedAt: conversationStartedAt,
            conversationId: conversationId,
            pid: pid,
            cwd: cwd,
            project: project,
            name: name,
            stateSource: stateSource,
            lastHookEventAt: lastHookEventAt,
            cpuCores: cpuCores,
            memoryBytes: memoryBytes,
            processCount: processCount,
            startedBy: startedBy,
            waitingSince: waitingSince,
            workingSince: workingSince,
            backgroundSince: backgroundSince,
            stateSince: stateSince,
            askingSince: askingSince,
            jobHeldSince: jobHeldSince,
            jobAsksOutLoud: jobAsksOutLoud,
            turnFailure: turnFailure,
            permissionAsk: permissionAsk,
            compactingSince: compactingSince,
            agentCompactingSince: agentCompactingSince,
            lastCompaction: lastCompaction,
            attention: attention,
            askedMidTurnSince: askedMidTurnSince,
            askedMidTurnText: askedMidTurnText,
            model: reportedModel ?? model,
            modelSource: reportedModel == nil ? modelSource : SessionModelSource.reported.rawValue,
            accountSlot: accountSlot,
            cliVersion: cliVersion,
            parentName: parentName,
            parentPath: parentPath,
            parentPlugin: parentPlugin,
            parentSessionName: parentSessionName,
            parentSessionId: parentSessionId,
            tty: tty,
            ttyLeader: ttyLeader,
            ancestorTty: ancestorTty,
            jobId: jobId,
            forgottenName: forgottenName,
            jobDetail: jobDetail,
            summary: summary,
            conversation: conversation,
            picker: picker,
            consoleQuestions: consoleQuestions,
            codexQuestions: codexQuestions,
            contextWindow: contextWindow,
            threadId: threadId,
            previousThreadId: previousThreadId,
            own: own,
            waiting: waiting
        )
    }
}

/// One compaction of a session, from its start to the word that ended it:
/// the owner's `/compact` (`TrackedAgentSession.lastCompaction`).
struct CompactionSpan: Codable, Equatable, Sendable {
    let startedAt: Date
    let endedAt: Date
}
