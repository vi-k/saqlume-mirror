#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

enum AgentSessionState: String, Codable, Equatable, Sendable {
    case working
    case waitingPermission
    case waitingInput
    case runningSubagents

    /// The turn is over and a job the agent started is still running under it.
    ///
    /// Its own word rather than `working`, which is what it used to be. The
    /// agent is doing nothing: whether the next move is the owner's or the
    /// job's cannot be told from outside — a delegation to another agent's CLI
    /// works for minutes without touching the processor — so the panel says
    /// what it knows, and after a while asks him to look for himself.
    case backgroundJob
    case activeInferred
    case idleInferred
    case ended
    case possiblyStuck
}

/// Where the state on screen came from, in the order they are believed.
///
/// A hook is an event with a time on it. The agent's own session file is its
/// word about itself, which beats a reading of processor use. Processor use is
/// what is left when neither said anything.
enum SessionStateSource: String, Codable, Equatable, Sendable {
    case hook
    case agentFile
    case process
}

/// Where the model on screen came from, in the order they are believed.
///
/// A run that named a model on its command line has settled the question, until
/// its hooks name another (`SessionModelBook`, laid on the snapshot's row). A run
/// that named none leaves the vendor's own setting, which is a weaker claim: it
/// says what the vendor starts with, and `/model` inside a session changes what
/// that session asks without touching the file. The panel says which of the two
/// it is holding, the way it already says where a state came from.
enum SessionModelSource: String, Codable, Equatable, Sendable {
    case reported
    case configured
}

/// Whether the owner has seen that a session is waiting for him.
///
/// A property of the episode of waiting, not of the session: it is born
/// `unseen` when the agent stops, becomes `seen` by his hand, and is gone the
/// moment the agent moves again. That last part is the automatic reset he asked
/// for, and it needs no signal beyond the state itself.
enum SessionAttention: String, Codable, Equatable, Sendable {
    case unseen
    case seen
}

extension AgentSessionState {
    /// The two states that mean the agent has stopped and the next move is the
    /// owner's.
    var isWaitingForOwner: Bool {
        self == .waitingInput || self == .waitingPermission
    }

    /// The two states that mean the agent is at work on the owner's behalf: on
    /// its own, or through subagents it started. A reading of processor use is
    /// not among them — it flickers at a threshold, and «working since 12:03»
    /// would be a lie.
    var isWorking: Bool {
        self == .working || self == .runningSubagents
    }
}

extension ProcessIdentity {
    /// The moment this process started, as a date. The identity carries it in
    /// microseconds because that is what the kernel reports; every caller that
    /// wants a date used to convert it again.
    var startDate: Date {
        Date(timeIntervalSince1970: TimeInterval(startTime) / 1_000_000)
    }
}

struct TrackedAgentSession: Codable, Equatable, Sendable {
    /// What names this session for as long as it exists — and it answers for the
    /// **process**, not for what the agent calls itself.
    ///
    /// Everything the owner does to a row is pinned to this: he stops watching
    /// it, he marks a wait seen, and the helper returns it to his watch when it
    /// leaves that wait. All of it compares this across two snapshots, so a name
    /// that moves under a live session aims every one of them at a name it has
    /// just stopped wearing. It used to move three ways — the first hook to bind
    /// gave it the agent's own name, a hook reporting the end took it back, and a
    /// restart of the helper forgot the binding entirely — and the owner saw the
    /// result: a session he had stopped watching went back to work and stayed in
    /// the list, because the release was aimed at the name it no longer had.
    let id: String

    /// What the agent calls this session itself, once anything has said so.
    ///
    /// Kept beside the identifier rather than as it, because this is what hooks
    /// bind by and what stitches a session's history across a resume — and none
    /// of that requires it to be the name of a row on a screen.
    let agentSessionID: String?

    let vendor: AgentVendor
    let rootIdentity: ProcessIdentity
    let state: AgentSessionState
    let stateSource: SessionStateSource
    let cwdBasename: String
    let lastSeenAt: Date
    let lastHookEventAt: Date?

    /// What the owner called this session, when the agent publishes it. Free
    /// text they wrote, so it is not stored and not exported — with one
    /// exception the owner made on 2026-09-25: an incident that accuses a
    /// session names it, in the database, in the export and in Telegram.
    let name: String?

    /// Whether the owner started this session himself. Only the agent's own
    /// session file can say, so a session without one is the owner's.
    let origin: AgentSessionOrigin

    /// When the current episode of waiting for the owner began, and nothing while
    /// the agent is not waiting. The event's own time when a hook said so, the
    /// tick that saw it otherwise.
    let waitingSince: Date?

    /// When the current stretch of work began, and nothing while the agent is
    /// not working. The mirror of `waitingSince`: a prompt begins it, a stop
    /// ends it, and subagents going out and coming back do not interrupt it.
    let workingSince: Date?

    /// When the current stretch of holding a background job began, and nothing
    /// while there is none. The third clock, by the rule of the other two — and
    /// the one the tracker's patience is measured against.
    let backgroundSince: Date?

    /// When the session came to the state it is in, whatever the state: the
    /// panel's time for a row none of the three clocks above is about — a
    /// session asleep at its prompt — by the owner's word of 2026-10-24, «время
    /// - это всегда время после смены состояния». The event's time when a hook
    /// moved it, the tick otherwise, the agent's own file's time for a state
    /// it was in when the helper first saw it; nothing when no one can say,
    /// which is a process guessed at by its load the first time it is seen.
    let stateSince: Date?

    /// Since when the agent has had a question on its screen — a picker, a
    /// permission, a plan to approve, a dialog — by its own session file, and
    /// nothing while it has none or keeps no such file. Told apart from the
    /// state: the file writes `waiting` for every one of them, a word the
    /// state reads as [AgentSessionState.waitingInput] when it wins, and it
    /// writes it the moment the question is shown, while a hook's
    /// `PermissionRequest` reaches the state at the next cycle, up to five
    /// seconds later, and not at all when the event is lost or the dialog has
    /// none. The window takes History over the whole agent down for it.
    let askingSince: Date?

    /// How old the job holding this session is, which is not the same question.
    /// `backgroundSince` answers «how long has he been away from a session
    /// nobody is driving», so his coming restarts it; this one answers «how long
    /// has this job been holding the session», and nothing but the end of the
    /// episode moves it. The owner asked for the difference on 2026-09-13: the
    /// call was to reach him «even when the window with the session is open»,
    /// and a clock his own visits restart can never say that. Since 2026-10-28
    /// the banner also waits for the mark to be unseen, so it is this clock
    /// that says when, and `attention` that says whether.
    let jobHeldSince: Date?

    /// Whether that job has held long enough to call him out loud — a banner,
    /// not only a mark, while the mark is still unseen. False while it holds
    /// none, and false for the whole patience before it.
    let jobAsksOutLoud: Bool

    /// Whether the owner has seen this episode. Nothing while the agent is not
    /// waiting. See `SessionAttention`.
    let attention: SessionAttention?

    /// Since when the agent has asked the owner a question while its work
    /// goes on that he has not answered — codex mid-turn
    /// (`request_user_input_async`, task 403), or Claude Code at its turn's
    /// end with a subagent or a shell out (`blocked`, task 434): the
    /// episode's beginning, its first question, or the first after the last
    /// he saw.
    /// Nothing while there is none, while the session waits for him — the
    /// wait calls then — and before this tracker has heard a hook of the
    /// session (task 403).
    let askedMidTurnSince: Date?
    /// The first line of the last such question, as this tracker read its
    /// moment: the banner's words and the episode the owner sees come from
    /// one reading (the review of task 403, round 1, finding 4).
    let askedMidTurnText: String?

    /// What the session said it waits for, while the row rests on it (task
    /// 529).
    let waiting: WaitMark?

    /// Which model this session runs, and which of the two answers that is. Both
    /// or neither: a model with nothing to say about where it came from would be
    /// a claim the panel cannot weigh. See `SessionModelSource`.
    let model: String?
    let modelSource: SessionModelSource?

    /// Which of Claude Code's logins this session's process was started with,
    /// and nothing for any other vendor. See `EphemeralArguments.login`: a
    /// process that runs a background job signs in with what the job saved laid
    /// over this, and only the snapshot reads the job.
    let login: ClaudeLogin

    /// `CODEX_HOME` its process was started with, for Codex alone.
    let codexHome: String?

    /// The login in the word the owner's alias gives it (`c1`), and nothing
    /// for the shared one.
    var accountSlot: String? { login.accountSlot }

    /// The terminal the root process is shown in, as `ps` names it. What window
    /// that is belongs to the host; the tracker only carries the name.
    let tty: String?

    /// The leader of the session that holds `tty`, the process that terminal
    /// was opened with: of the viewer's terminal where a viewer shows the
    /// session. Kept with `tty` while a scan misses the process.
    let ttyLeader: Int32?

    /// The terminal of the nearest ancestor that has one, and nothing when the
    /// session has its own or when no ancestor has one either.
    ///
    /// A session started by another session gets no terminal of its own —
    /// measured 2026-09-09 on `tt-2375-scopo-ladder`, whose `codex` sits under
    /// a shell with no terminal and whose grandparent is the `claude` that
    /// started it, on `ttys006`. Its work happens in that tab, and this is the
    /// name of it. See `docs/records/2026-09-09-session-parent-navigation-design.md`.
    let ancestorTTY: String?

    /// The nearest ancestor that is itself the root of a session, and nothing
    /// when no ancestor is one.
    ///
    /// The same climb as `ancestorTTY` and a different question: that one asks
    /// which tab to open, this one asks whose work this is. So an ancestor with
    /// a terminal that is not a session neither answers it nor ends the climb.
    /// The identifier rather than the name, because the name is the word on
    /// that session's own row and only the list of rows has it. See
    /// `docs/records/2026-09-12-parent-session-line-design.md`.
    let parentSessionID: String?

    /// The kind of the API error that ended the turn this session waits at
    /// (Claude Code's `StopFailure`, `error`), as the agent spelled it, or
    /// who cut the turn when not the owner did (`HookEvent.cutKind`, its
    /// own prefix `interrupt.`); nothing while it does not wait, or waits
    /// after a turn that ended as turns do.
    let turnFailure: String?

    /// The question of permission this session waits on, its tool and what
    /// it is about to do, while the row waits for permission by the hooks'
    /// word: Esc on it, which the agent's file alone tells, and codex's ten
    /// seconds take it with the wait. Nothing for a question the bridge
    /// could not name. The owner's task 195.
    let permissionAsk: PermissionAsk?

    /// When the owner's compaction (`/compact`, `PreCompact(manual)`) began,
    /// while it goes on by the hooks' word: the agent drops what is typed
    /// meanwhile, and the window holds a prompt of the Conversation until
    /// it ends (the owner's task 318). Nothing for the agent's own.
    let compactingSince: Date?

    /// When the agent's own compaction (`PreCompact(auto)`) began, while no
    /// other word of the session has come since: one inside a turn goes
    /// on a minute with nothing else said, and the window says it over the
    /// Conversation's field, holding nothing — Claude Code queues what is
    /// typed meanwhile. The one Claude Code prepares in the background as a
    /// turn goes on says its start and no end until the next request, and
    /// the turn's next word ends it here (the owner's word on task 318,
    /// 2026-12-14: «показывать, промпт не держать»).
    let agentCompactingSince: Date?

    /// The owner's last compaction of this session that ended, by its
    /// `PostCompact` or the next word of a turn's end or the owner's: the
    /// window sends again a prompt it typed in meanwhile that the agent
    /// dropped, the compaction gone by between two of its snapshots too.
    let lastCompaction: CompactionSpan?

    /// Whether another process keeps this session's conversations: a Codex
    /// window onto the shared server. Its calls come from the server, for
    /// the thread they name, and the window goes from thread to thread while
    /// a thread it left may go on without it (`ownProcess`, task 450).
    let onSharedServer: Bool

    init(
        id: String,
        agentSessionID: String? = nil,
        vendor: AgentVendor,
        rootIdentity: ProcessIdentity,
        state: AgentSessionState,
        stateSource: SessionStateSource,
        cwdBasename: String,
        lastSeenAt: Date,
        lastHookEventAt: Date? = nil,
        name: String? = nil,
        origin: AgentSessionOrigin = .owner,
        waitingSince: Date? = nil,
        workingSince: Date? = nil,
        backgroundSince: Date? = nil,
        stateSince: Date? = nil,
        askingSince: Date? = nil,
        jobHeldSince: Date? = nil,
        jobAsksOutLoud: Bool = false,
        attention: SessionAttention? = nil,
        askedMidTurnSince: Date? = nil,
        askedMidTurnText: String? = nil,
        waiting: WaitMark? = nil,
        model: String? = nil,
        modelSource: SessionModelSource? = nil,
        login: ClaudeLogin = .unnamed,
        codexHome: String? = nil,
        tty: String? = nil,
        ttyLeader: Int32? = nil,
        ancestorTTY: String? = nil,
        parentSessionID: String? = nil,
        turnFailure: String? = nil,
        permissionAsk: PermissionAsk? = nil,
        compactingSince: Date? = nil,
        agentCompactingSince: Date? = nil,
        lastCompaction: CompactionSpan? = nil,
        onSharedServer: Bool = false
    ) {
        self.id = id
        self.agentSessionID = agentSessionID
        self.vendor = vendor
        self.rootIdentity = rootIdentity
        self.state = state
        self.stateSource = stateSource
        self.cwdBasename = cwdBasename
        self.lastSeenAt = lastSeenAt
        self.lastHookEventAt = lastHookEventAt
        self.name = name
        self.origin = origin
        self.waitingSince = waitingSince
        self.workingSince = workingSince
        self.backgroundSince = backgroundSince
        self.stateSince = stateSince
        self.askingSince = askingSince
        self.jobHeldSince = jobHeldSince
        self.jobAsksOutLoud = jobAsksOutLoud
        self.attention = attention
        self.askedMidTurnSince = askedMidTurnSince
        self.askedMidTurnText = askedMidTurnText
        self.waiting = waiting
        self.model = model
        self.modelSource = modelSource
        self.login = login
        self.codexHome = codexHome
        self.tty = tty
        self.ttyLeader = ttyLeader
        self.ancestorTTY = ancestorTTY
        self.parentSessionID = parentSessionID
        self.turnFailure = turnFailure
        self.permissionAsk = permissionAsk
        self.compactingSince = compactingSince
        self.agentCompactingSince = agentCompactingSince
        self.lastCompaction = lastCompaction
        self.onSharedServer = onSharedServer
    }

    /// The same session with its episode marked seen. Nothing else moves: seeing
    /// does not restart the episode, so «waiting for 12 minutes» keeps counting.
    func seen() -> TrackedAgentSession {
        TrackedAgentSession(
            id: id,
            agentSessionID: agentSessionID,
            vendor: vendor,
            rootIdentity: rootIdentity,
            state: state,
            stateSource: stateSource,
            cwdBasename: cwdBasename,
            lastSeenAt: lastSeenAt,
            lastHookEventAt: lastHookEventAt,
            name: name,
            origin: origin,
            waitingSince: waitingSince,
            workingSince: workingSince,
            backgroundSince: backgroundSince,
            stateSince: stateSince,
            askingSince: askingSince,
            jobHeldSince: jobHeldSince,
            jobAsksOutLoud: jobAsksOutLoud,
            attention: .seen,
            askedMidTurnSince: askedMidTurnSince,
            askedMidTurnText: askedMidTurnText,
            waiting: waiting,
            model: model,
            modelSource: modelSource,
            login: login,
            codexHome: codexHome,
            tty: tty,
            ttyLeader: ttyLeader,
            ancestorTTY: ancestorTTY,
            parentSessionID: parentSessionID,
            turnFailure: turnFailure,
            permissionAsk: permissionAsk,
            compactingSince: compactingSince,
            agentCompactingSince: agentCompactingSince,
            lastCompaction: lastCompaction
        )
    }
}

struct SessionDelta: Equatable, Sendable {
    let sessions: [TrackedAgentSession]
    let started: [TrackedAgentSession]
    let updated: [TrackedAgentSession]
    let ended: [TrackedAgentSession]
    let diagnostics: [AgentRecognitionDiagnostic]

    /// The rows the processes recognition could not settle this cycle would
    /// be, under every vendor's name: whether such a process is an agent is
    /// not known yet, and neither is whose. Not one of them is gone.
    ///
    /// A helper that has just come up knows no process and has validated no
    /// signature: until the hash of each agent's executable is done, off the
    /// cycle, every process of it is unsettled and no row. Counted as absent,
    /// two such cycles took the owner's sections and silences off his live
    /// sessions — «ставлю ярлык, через какое-то время он пропадает»
    /// (2026-11-06), and the helper comes up again with every build shown.
    var unsettledRows: Set<String> {
        Set(diagnostics.flatMap { diagnostic in
            AgentVendor.allCases.map { SessionTracker.rowID(vendor: $0, identity: diagnostic.identity) }
        })
    }

    /// Whose work each process is, where the kernel's tree does not say: the
    /// tree every reader of a session's processes builds on. See
    /// `ProcessTreeShape`.
    let treeShape: ProcessTreeShape

    /// The background jobs of Claude Code that a live process runs, by the
    /// job's directory. A job no process runs has none left: its conversation
    /// is unloaded, whichever window still names it as the one it showed. See
    /// `UnloadedJobWatch`.
    let namedJobs: Set<String>

    /// The background jobs of Claude Code whose row closed this cycle on the
    /// session's own word, `SessionEnd`, with its process gone. Unloaded at
    /// once: the word says what the second cycle of an absence waits to be
    /// sure of. See `UnloadedJobWatch`.
    let jobsEnded: Set<String>

    /// The rows the windows that became viewers would be, by id, each with the
    /// conversation the window named: the one it sent to the background. None
    /// of them is a row, and a place the owner gave one goes to the row of
    /// that conversation — a helper that comes up beside such a window never
    /// saw the row stand, and has nothing else to hand the place over by.
    let viewedConversations: [String: String]

    /// The background job of Claude Code each row of a conversation is, by row
    /// id: the name `claude attach` opens it by. Only a job one process runs —
    /// a job two processes name is a guess between two, and no row's.
    let jobs: [String: String]

    /// The viewers that are rows: each standing in its list, or in
    /// a conversation its trace did not name. See `TrackedViewer`.
    let viewers: [TrackedViewer]

    /// The thread of a shared server each row of a thread no window shows
    /// is, by row id. Such a row has no process: where it works is the
    /// thread's, and the owner opens it again by the thread's identifier.
    let threads: [String: RowThread]

    /// The thread each row of a window onto codex's shared server shows, by
    /// row id, when the window is known to show one. What the owner's press
    /// makes his: the thread goes on in the background without the window.
    let shownThreads: [String: String]

    /// The thread each row of a process started as `codex resume <id>` was
    /// started to resume, by row id, while the row has no thread of its own:
    /// until the process publishes itself a window and the server reports the
    /// thread loaded, a cycle or two after the owner's press. What the row
    /// will show, for a silence on that thread's row to stand on it at once.
    let resumedThreads: [String: String]

    /// The rows of codex windows known to show a thread nothing names yet,
    /// by row id: after `/new`, or in a fresh window, until the thread's
    /// first turn. Such a row may still hold the binding of the thread it
    /// was on, and that thread's numbers are not on its screen.
    let rowsOnUnknownThreads: Set<String>

    /// When each row's process took its conversation, by row id, where that
    /// was long after the process began: a spare process of Claude Code's
    /// handed a job (`AgentSessionMetadata.takenAt`). A model the
    /// conversation named before it is a past run's (task 329).
    let conversationsTakenAt: [String: Date]

    /// The thread nothing names yet each row of `rowsOnUnknownThreads` is
    /// on, by row id, when the helper knows it: the one its hooks are bound
    /// to, or the window's own new thread — come in while the window was
    /// the only one onto the server (task 308). What the row shows as its
    /// conversation; nothing of it is written anywhere yet.
    let unnamedThreads: [String: String]

    /// The threads more than one process names, in lower case: the tree
    /// shape places them on nobody. A window's thread another process names
    /// too is not the window's to let go of (task 308).
    let sharedThreads: Set<String>

    init(
        sessions: [TrackedAgentSession],
        started: [TrackedAgentSession],
        updated: [TrackedAgentSession],
        ended: [TrackedAgentSession],
        diagnostics: [AgentRecognitionDiagnostic] = [],
        treeShape: ProcessTreeShape = .plain,
        namedJobs: Set<String> = [],
        jobsEnded: Set<String> = [],
        viewedConversations: [String: String] = [:],
        jobs: [String: String] = [:],
        viewers: [TrackedViewer] = [],
        threads: [String: RowThread] = [:],
        shownThreads: [String: String] = [:],
        resumedThreads: [String: String] = [:],
        rowsOnUnknownThreads: Set<String> = [],
        conversationsTakenAt: [String: Date] = [:],
        unnamedThreads: [String: String] = [:],
        sharedThreads: Set<String> = []
    ) {
        self.sessions = sessions
        self.started = started
        self.updated = updated
        self.ended = ended
        self.diagnostics = diagnostics
        self.treeShape = treeShape
        self.namedJobs = namedJobs
        self.jobsEnded = jobsEnded
        self.viewedConversations = viewedConversations
        self.jobs = jobs
        self.viewers = viewers
        self.threads = threads
        self.shownThreads = shownThreads
        self.resumedThreads = resumedThreads
        self.rowsOnUnknownThreads = rowsOnUnknownThreads
        self.conversationsTakenAt = conversationsTakenAt
        self.unnamedThreads = unnamedThreads
        self.sharedThreads = sharedThreads
    }
}

/// A thread of a shared server, as the row it is a row of carries it.
struct RowThread: Equatable, Sendable {
    let id: String
    let cwd: String
}

/// A tab that shows the sessions Claude Code's supervisor runs and holds none
/// of its own — `claude agents`, `claude attach`, or a window that sent its
/// conversation to the background — while it is a row: standing in its list,
/// or in a conversation its trace did not name. One whose trace named the
/// conversation is no row; its tab is that conversation's. The owner's choice
/// of 2026-10-15, option 1 of point 2 in
/// `docs/records/2026-10-15-what-a-claude-viewer-shows-design.md`.
struct TrackedViewer: Equatable, Sendable {
    /// `viewer-<vendor>-<uid>-<pid>-<start>`: held by the process, as a
    /// session row's is. The row takes no place and no silence from the
    /// owner, so nothing has to outlive the process.
    let id: String
    let vendor: AgentVendor
    let rootIdentity: ProcessIdentity

    /// `claude agents` or `claude attach`, as the tab was started; a window
    /// that sent its conversation to the background is `claude agents`, the
    /// list it goes back to.
    let name: String
    let tty: String
    var ttyLeader: Int32? = nil

    /// The whole path, as the process has it.
    let cwd: String

    /// Whether the viewer is in a conversation at all: one its trace did not
    /// name, or it would be no row.
    let inConversation: Bool

    /// Stopped, as Ctrl+Z in its tab stops it: the tab shows a shell, and
    /// the list or the conversation waits for `fg`. The owner's word of
    /// 2026-10-16, «Ctrl+Z - отдельным видом».
    var stopped = false

    /// Which of Claude Code's logins the viewer was started with, as a
    /// session's `login` is; nothing for any other vendor.
    var login: ClaudeLogin = .unnamed

    /// The login in the word the owner's alias gives it (`c2`).
    var accountSlot: String? { login.accountSlot }
}

/// A question codex asked the owner mid-turn that stands open, as the helper
/// read it from the conversation: its moment and its first line (task 403).
typealias OpenQuestion = (at: Date, words: String?)

final class SessionTracker: @unchecked Sendable {
    /// How often it is asked; under the lock.
    private var pace = WatchPace()

    func set(pace: WatchPace) { lock.withLock { self.pace = pace } }

    private struct HookBinding {
        var sessionID: String
        var lastAcceptedAt: Date
        var reportedState: AgentSessionState
        var waitingSince: Date?

        /// Whose word the wait the binding says is: a subagent's, by its
        /// identifier, or the main agent's (`nil`). A subagent works apart
        /// from the main agent — in the background, beside the main agent's
        /// question — and its tools answer a wait of its own only.
        var waitSaidBy: String?

        /// When the hooks last said what the agent does: [lastAcceptedAt],
        /// unless bookkeeping came after it and left the state as it was. A
        /// subagent coming back says nothing of the main agent, and taken for
        /// its word it made the question Claude Code's file had asked look
        /// older than the work, and the row went back to work under the
        /// owner's eyes (the third codex review of 2026-12-03). What the file
        /// says, and when the state moved, are measured against this.
        var saidAt: Date

        /// The subagents this session started and has not yet seen return, by
        /// identifier — or by a blank where the vendor sent none, so a subagent
        /// without a name is still counted.
        ///
        /// The main agent stops when it has handed work out and has nothing to do
        /// until it comes back, and Claude Code says `Stop` for that as for any
        /// other end of a turn. While this list is not empty, that stop is not the
        /// owner's to answer.
        var openSubagents: [String] = []

        /// What the session was doing when a compaction began, until it ends.
        ///
        /// A compaction is work wherever it falls, but where it leaves the
        /// session depends on where it fell: typed between turns, or run by the
        /// agent after one, it leaves the move with the owner; run inside a
        /// turn, it leaves the turn going on. `PostCompact` says neither, so
        /// the session goes back to what it was before.
        var stateBeforeCompaction: AgentSessionState?

        /// When the `Stop` this state came from was said, for the guard's
        /// word that sends it back (`HookEvent.stopSentBack`) to find it.
        var stopAt: Date?

        /// When the guard sent back a turn whose `Stop` has not come yet: the
        /// two are said by processes the agent runs side by side, and either
        /// may be stamped first.
        var sentBackAt: Date?

        /// The kind of the API error that ended the turn (`StopFailure`), or
        /// who cut it when not the owner did (`HookEvent.cutKind`), until the
        /// session works again: bookkeeping keeps it, any other word takes
        /// it.
        var failure: String? = nil

        /// The question of permission the agent asked (`PermissionRequest`),
        /// until its next word: bookkeeping keeps it, a new question takes
        /// its place, any other word takes it.
        var ask: PermissionAsk? = nil

        /// When the owner's compaction began, until a word ends it
        /// (`TrackedAgentSession.compactingSince`).
        var compactingSince: Date? = nil

        /// When the agent's own compaction began, until another word
        /// (`TrackedAgentSession.agentCompactingSince`).
        var agentCompactingSince: Date? = nil

        /// The owner's last compaction that ended
        /// (`TrackedAgentSession.lastCompaction`).
        var lastCompaction: CompactionSpan? = nil

        /// When the agent's latest turn on this session began
        /// (`UserPromptSubmit`): the owner typed into the window showing it.
        /// A window whose hooks began a turn on its own thread after another
        /// window's unwritten thread came in is on its own (task 308). A
        /// message sent into a turn already running begins none: Codex says
        /// the same word for it once the running command is over, when the
        /// window may have left the thread by `/new` (task 450).
        var promptedAt: Date? = nil

        /// Whether the main agent's turn runs: it works, or waits for a
        /// permission. Not once it stopped with subagents out.
        var isMidTurn: Bool {
            switch reportedState {
            case .working, .waitingPermission: true
            case .runningSubagents: subagentStopAt == nil
            default: false
            }
        }

        /// When the main agent said `Stop` with subagents out, which leaves it
        /// `runningSubagents`, until the hooks say anything but bookkeeping
        /// that leaves it so. [stopAt] keeps a stop for the guard's pairing
        /// only; this one is the turn's end for as long as the subagents run,
        /// for a job file that names the owner's move after it (task 434,
        /// the design's review, round 1, finding 1).
        var subagentStopAt: Date? = nil

        /// The same binding with no failure.
        var withoutFailure: HookBinding {
            var binding = self
            binding.failure = nil
            return binding
        }
    }

    private struct ReportedTransition {
        let index: Int
        let event: HookEvent
        let state: AgentSessionState
    }

    /// What one event the binding took says of the owner's waits, in the
    /// order the binding took them: a wait begins, the agent works, or the
    /// guard sends a stop back. Bookkeeping and an end say neither.
    private struct Beat {
        enum Kind { case wait, work, sentBack }
        let at: Date
        let kind: Kind
        /// The event's word, normalized (`normalizedEventName`).
        let name: String
    }

    /// Where the wait the hooks of a cycle may answer was when the cycle
    /// began: on the screen, held for its delay or for the guard's word, or
    /// nowhere — begun within the batch.
    private enum WaitOrigin { case shown, held, heldForTheGuard, inBatch }

    private struct OpenWait {
        let since: Date
        let origin: WaitOrigin
    }

    private struct RecognizedProcess {
        let process: ProcessSnapshot
        let vendor: AgentVendor
        let cwdBasename: String
    }

    /// Whose a thread of a shared server is: a window's, or no window's.
    private enum ThreadOwner: Equatable {
        case window(ProcessIdentity)
        case nobody
    }

    /// A thread a shared server holds loaded that no window shows: a row of
    /// its own, under an identity no process can have — pid 0 and the time
    /// the server loaded it.
    private struct ThreadRow {
        let vendor: AgentVendor
        let thread: LoadedAgentThread
        let identity: ProcessIdentity
    }

    private struct Entry {
        var session: TrackedAgentSession
        var consecutiveMissingScans: Int
        var hookBinding: HookBinding?
        var lastInferredState: AgentSessionState
        var pendingWaitingSince: Date?
        /// The last moment the owner was at this session's terminal, or at
        /// another tab showing it: when he came, when he left — laid on the
        /// row by the next cycle that finds it, if the terminal shows it
        /// then — or the last cycle that found him there.
        ///
        /// Marking a wait seen looks at rows that are waiting, and a wait
        /// still held, or said after the last cycle, is not on any row yet:
        /// the row still says «Работает». So his visit fell between the two —
        /// too late for the row he came to, too early for the row the banner
        /// would be about — and the banner arrived after him. A wait that
        /// appears has been seen if he was there once it began.
        ///
        /// A moment rather than a mark, and kept whatever the row shows,
        /// because the wait may begin after he came: a request after a stop
        /// he was shown, a question the file asked while he stood there (the
        /// second, third and fourth codex reviews of 2026-12-03).
        var ownerWasHereAt: Date?
        /// The terminals the owner left while a scan missed this process, and
        /// when: the cycle that finds it again says which of them show it
        /// (the sixth codex review of 2026-12-03).
        var departuresWhileMissed: [String: Date] = [:]
        /// When the agent's own file said the wait it says now, by its own
        /// clock: a question, or a rest. The file asks before the hooks do,
        /// and its moment is the question's beginning — for an answer to it,
        /// for the owner's visit to it, and for the window, which tells one
        /// question from the next by it (the fourth codex review of
        /// 2026-12-03).
        var fileWaitSaidAt: Date?
        /// Whether the wait held is a stop waiting a second for the guard's
        /// word rather than a codex request waiting out its delay. The turn
        /// may yet go on, so it is no stop to a silence given at work
        /// (`sessionsStopping`).
        var heldForTheGuard = false
        /// When the hooks the last cycle read answered the wait it found —
        /// the one shown or the one still held — if they did: the session went
        /// back to work then, though the cycle may not show it working, the
        /// agent may already be asking again (`sessionsBackAtWork`).
        var wentBackToWorkAt: Date?
        /// The model this run named on its command line, read once. Arguments
        /// cannot change after a process starts, and the cycle comes round every
        /// five seconds for hours; `nil` here means «read, and it named none»,
        /// which is why the entry keeps the answer rather than the question.
        var namedModel: String?
        /// Who started this run, as its command line says — read in the same
        /// read as the model and for the same reason.
        var namedOrigin: AgentSessionOrigin = .owner
        /// Which login this run signs in with, as the environment it was started
        /// with says — read in the same read as the model, and for the same
        /// reason: that environment cannot change either.
        var namedLogin: ClaudeLogin = .unnamed
        var namedCodexHome: String?
        /// The sessions this process last said it is, kept when a later read
        /// finds nothing. Asked of a process that has already gone, too: the
        /// agent's file goes with it, and the end it sent arrives after.
        var knownSessionIDs: [String] = []
        /// Whether this process last said its sessions are kept by another
        /// process, kept for the same reason: a scan that misses a window is
        /// not the window saying anything new about itself.
        var sessionsKeptElsewhere = false
        /// The tabs that show this conversation besides the row's own: a
        /// second viewer in it. The owner standing in any of them sees it.
        var otherTabs: Set<String> = []
        /// The moment of the last open question codex asked that this cycle
        /// read (`askedMidTurnSince`): a later one is a new question.
        var lastQuestionAt: Date?
        /// The moment of the last question the owner has seen in this
        /// session: one asked again after a wait for permission is not a new
        /// call (task 403, the design's second review).
        var questionSeenThrough: Date?
        /// Whether this cycle's row was the job's word after the hooks'
        /// stop (`jobAfterTheStop`): the stop stays current under it, as a
        /// wait shown does, however long the hooks are silent (task 434).
        var stopHeldByTheJob = false
        /// The moment of the question the job's `blocked` asked at the stop
        /// this cycle (`jobAfterTheStop`): the wait that follows the work
        /// keeps it as its beginning (task 434, the design's review, round 1,
        /// finding 2).
        var questionAtTheStopSince: Date?
        /// When the agent's own file said the state it says, whatever the
        /// state (`KeptEpisode.fileSaidAt`).
        var fileSaidAt: Date?
        /// The stop this cycle's row read the job's word behind, and when the
        /// job said it (`KeptEpisode.stoppedAt`).
        var stopOfTheJob: Date?
        var jobSaidAt: Date?
    }

    /// How much earlier than the hook's own time the agent's word may be stamped
    /// and still count as written after the stop. The hook's time is the moment
    /// the helper received it, the file's is the agent's own clock, and the two
    /// were a third of a second apart on the machine this was written on.
    static let stopWriteTolerance: TimeInterval = 2
    /// How far apart the guard's word of a turn sent back
    /// (`HookEvent.stopSentBack`) and the `Stop` it answers may be stamped.
    /// The agent starts the two processes together and each stamps its
    /// moment within milliseconds; the next `Stop` comes after the guard has
    /// answered and the model has spoken again.
    static let sentBackPairing: TimeInterval = 1
    /// How long the tasks a `Stop` named are believed over a session's file
    /// not written since: a turn another hook sent back leaves it so until
    /// the model has thought and called a tool (task 529).
    static let tasksOfTheStopPatience: TimeInterval = 60

    /// Whether the guard's word and a stop stamped [a] and [b] are one pair,
    /// whichever was stamped first.
    static func pairs(_ a: Date, _ b: Date) -> Bool {
        abs(a.timeIntervalSince(b)) <= sentBackPairing
    }

    static let waitingConfirmationDelay: TimeInterval = 10
    /// How long an end is kept for a process that outlived it. An agent is gone
    /// a few seconds after its `SessionEnd`; a minute covers one that is slow
    /// about it.
    static let heldEndPatience: TimeInterval = 60
    /// How far past the moment of a cycle an event may be stamped and still
    /// wait for the next one. The moment is taken before the scan of the
    /// processes, which runs off the daemon and took up to eight seconds on
    /// 2026-11-04; a hook that came in meanwhile is later than it. An event
    /// further ahead than this is a clock that is wrong, and it is dropped as
    /// it always was rather than held until that clock comes true.
    static let laterHookPatience: TimeInterval = 300

    private let lock = NSLock()
    private let recognizer: AgentRecognizer
    private let metadataReader: any AgentSessionMetadataReading
    private let arguments: any EphemeralArgumentReading
    private let configuredModels: any ConfiguredModelReading
    private let viewers: any ClaudeViewerReading
    /// The files Claude Code keeps for its background jobs: what a job says
    /// about a turn its session file has stopped writing about.
    private let jobs: any ClaudeJobReading
    private let monitoredUID: uid_t
    private let activeCPUThreshold: MachineCPUShare
    private let reportedStateFreshness: TimeInterval
    private let backgroundJobPatience: TimeInterval
    private let backgroundJobCallPatience: TimeInterval
    private var entries: [ProcessIdentity: Entry] = [:]
    private var pendingHookEvents: [HookEvent] = []
    /// Retry only for the exact process already bound to these events. A reused
    /// PID or another session in the same directory must never inherit them.
    private var deferredHookEvents: [ProcessIdentity: [HookEvent]] = [:]
    /// The terminal the owner is looking at, as the host last said. In memory
    /// like the episodes it acts on: a restarted helper has not been told, and
    /// the window that knows says it again.
    private var ownerTTY: String?
    /// The terminals the owner left since the last cycle, and when. A tab
    /// shows what it shows as of a cycle, and one that went on to another
    /// conversation after it no longer showed this one when he left: the
    /// next cycle, which reads the tabs again, says which rows his leaving
    /// was a moment at (the fifth codex review of 2026-12-03).
    private var departures: [String: Date] = [:]
    /// The open questions of codex's sessions by their rows' ids, the
    /// moments of their asking, the earliest first, as the helper read them
    /// from their conversations after the last cycle (`setOpenQuestions`,
    /// task 403).
    private var openQuestions: [String: [OpenQuestion]] = [:]
    /// What each session said it waits for, by `waitKey`, as the book had it
    /// before this cycle (`setWaits`, task 529).
    private var waits: [String: HeardWait] = [:]
    /// The episodes a helper before this one left, by the rows' ids, each
    /// until its row first appears (`recall`, task 550).
    private var recalled: [String: KeptEpisode] = [:]
    private var recalledUntil: Date?
    /// How long a kept episode waits for its row: an agent is recognised on
    /// the first cycle or a few after it, and one that never comes has ended.
    static let recallPatience: TimeInterval = 600
    private static let pendingHookEventCapacity = 256

    /// The thread a process under a shared server works for, and the program
    /// it was running when that was read.
    ///
    /// Read once per program rather than once per process: a command is forked
    /// from the server and only then becomes itself, under the same pid and
    /// start time, and a read in between finds the server's environment and no
    /// thread. Kept only for what was under a server in the last cycle.
    private struct ThreadReading {
        let program: String?
        /// The thread among the rest the watch of runs asks (task 150):
        /// whether anything was read, and what the wrapper said.
        let environment: RunEnvironment

        var thread: String? { environment.thread }
    }
    private var threadReadings: [ProcessIdentity: ThreadReading] = [:]

    /// The sessions of the last cycle that were started under another name:
    /// the ones Claude Code runs in the background, recognised by the file
    /// each keeps and by nothing in its command line. Kept for the cycle in
    /// which nothing about a process can be proved a second time.
    private var sessionsUnderAnotherName: [ProcessIdentity: AgentVendor] = [:]
    /// The background sessions no window shows that rest in a row he has seen,
    /// each with the time of the rest it was left in — nothing when its file
    /// gave none. A rest with another time is one nobody was shown.
    private var restsLeftQuiet: [ProcessIdentity: Date?] = [:]
    /// The background sessions a viewer showed in the last cycle. One that is
    /// not shown any more was left by the owner: a rest it was left in is a
    /// rest he saw, as a rest is after the window it stood in closed.
    private var conversationsShown = Set<ProcessIdentity>()
    /// What each `claude attach` viewer was started to open, read once: a
    /// command line cannot change, and the cycle comes round every five
    /// seconds. Nothing when it names no job; dropped with the viewer's trace.
    private var attachTargets: [ProcessIdentity: String?] = [:]
    /// The login each viewer was started with, read once for the reason
    /// `attachTargets` is; dropped with the viewer's row.
    private var viewerLogins: [ProcessIdentity: ClaudeLogin] = [:]
    /// The background job each row's process ran, by the file it last kept.
    /// A process runs one job for its life, and a row can stand a cycle
    /// without its job: Claude Code takes the file away before a retired
    /// job's process is gone, and a process that missed a scan — gone, or
    /// not yet proved by a helper just started — keeps its row for one more.
    /// Such a row lost its job, and with it the owner's key, and stood
    /// hatched under all the rest — the owner's word of 2026-10-21 of
    /// `sprint_57`: «на время она появилась в самом конце списка всех агентов
    /// заштрихованной». Dropped with the row.
    private var jobsOfProcesses: [ProcessIdentity: String] = [:]
    /// Whose each thread a shared server holds loaded is, by vendor and
    /// thread: decided once and kept while the thread stays loaded. See
    /// `publishThreadsOfWindows`.
    private var threadOwners: [AgentVendor: [String: ThreadOwner]] = [:]
    /// The threads each vendor's server held at its last answer, and nothing
    /// for a vendor whose server has not answered yet: a thread missing from
    /// them was loaded while the helper watched.
    private var threadsLoaded: [AgentVendor: Set<String>] = [:]
    /// The loaded threads that were loaded while the helper watched.
    private var threadsLoadedWhileWatched: [AgentVendor: Set<String>] = [:]
    /// The unwritten threads each vendor's server holds that a window loaded
    /// as it started, kept while they stay loaded: the window may be long gone
    /// and its thread still loaded. See `publishThreadsOfWindows`.
    private var threadsWindowsStartedWith: [AgentVendor: Set<String>] = [:]
    /// The window each loaded thread is that window's own new one for, by
    /// vendor and thread, decided at the answer the thread first came in:
    /// the window, when it was the only one onto the server in that answer
    /// and in the answer before; nothing when it was not, and then for as
    /// long as the server holds the thread. A window that made `/new` and
    /// closed between two answers was in the one before, and its thread is
    /// nobody's — not the window left alone (task 308; the same reasoning as
    /// `threadsWindowsStartedWith`).
    private var threadsFirstSeenAlone: [AgentVendor: [String: ProcessIdentity?]] = [:]
    /// The threads whose turn ran when their window left them, by `/new`,
    /// `/resume` or `/agents` (Codex 0.180.0 and later, task 450): the window,
    /// and when it left. Each is nobody's meanwhile, a row of its own, until
    /// the window comes back to it or the server lets it go.
    private var threadsLeftMidTurn: [AgentVendor: [String: (window: ProcessIdentity, at: Date)]] = [:]
    /// When the latest turn on each loaded thread began, as its hooks said
    /// it: the owner typed there then, and the window is on it.
    private var turnsBegunOnThreads: [AgentVendor: [String: Date]] = [:]
    /// The rows whose threads their windows came back to in this cycle.
    private var rowsTakenBack: [(row: ProcessIdentity, window: ProcessIdentity)] = []
    /// The thread nothing names yet each window onto a shared server is on,
    /// when it is the window's own (`threadsFirstSeenAlone`), and the
    /// vendor's threads nothing places: what a window's row shows after
    /// `/new` (`SessionDelta.unnamedThreads`).
    private var unnamedThreadsOfWindows: [ProcessIdentity: String] = [:]
    private var unplacedThreads: [AgentVendor: Set<String>] = [:]
    /// The windows onto each vendor's server its last answer saw: one that
    /// started and went between two answers is still the one that started
    /// the thread the second answer shows.
    private var windowsOfLastAnswer: [AgentVendor: [ProcessIdentity]] = [:]
    /// The thread each window was started to resume, `codex resume <id>`,
    /// read once for the reason `attachTargets` is; nothing when it names none.
    private var resumedThreads: [ProcessIdentity: String?] = [:]
    /// The windows onto a shared server the last cycle saw. A window missing
    /// from one scan is not gone yet, and its threads are not left alone.
    private var windowsLastSeen = Set<ProcessIdentity>()
    /// The rows of the threads no window shows, each under the identity it
    /// was given the first time: a thread's row answers for the thread.
    private var threadRowIdentities: [String: ProcessIdentity] = [:]
    /// Those rows as the last answer gave them, for a cycle whose server
    /// could not be asked.
    private var lastThreadRows: [AgentVendor: [ThreadRow]] = [:]
    /// The thread each such row is, for as long as the row stands.
    private var threadsOfRows: [ProcessIdentity: LoadedAgentThread] = [:]
    /// The thread each window onto a shared server shows, while it shows one
    /// it is known to: what the window's row is known by when the thread goes
    /// on without it (`SessionDelta.shownThreads`).
    private var threadsShownByWindows: [ProcessIdentity: String] = [:]
    /// The executable of the application whose consoles are the owner's own
    /// place to look at a conversation: Saqlume's, the bundle the helper is in.
    /// A viewer under it wins the conversation's tab. See
    /// `tabsOfShownConversations`.
    private let consoleApplication: String?

    /// The terminals a vendor's supervisor holds for its background sessions.
    ///
    /// A background session stands in a terminal like any other, and so does
    /// everything it starts — but no tab shows that terminal: the supervisor
    /// holds the other end of it. What the owner looks at is the viewer that
    /// shows the session, when one does, and nothing when none does.
    private struct SupervisedTerminals {
        var held: Set<String> = []
        var windows: [String: ShownIn] = [:]

        /// The terminal a tab shows this one in.
        func tab(of tty: String?) -> String? {
            guard let tty else { return nil }
            return held.contains(tty) ? windows[tty]?.tab : tty
        }

        /// The leader of the session that holds the terminal `tab(of:)` names
        /// for this process.
        func leader(of process: ProcessSnapshot) -> Int32? {
            guard let tty = process.tty else { return nil }
            return held.contains(tty) ? windows[tty]?.leader : process.ttyLeader
        }
    }

    init(
        recognizer: AgentRecognizer = AgentRecognizer(),
        metadataReader: any AgentSessionMetadataReading = NoAgentSessionMetadataReader(),
        arguments: any EphemeralArgumentReading = DarwinEphemeralArgumentReader(),
        configuredModels: any ConfiguredModelReading = NoConfiguredModelReader(),
        viewers: any ClaudeViewerReading = NoClaudeViewerReader(),
        jobs: any ClaudeJobReading = NoClaudeJobReader(),
        consoleApplication: String? = nil,
        monitoredUID: uid_t = getuid(),
        // Stated as a share of the whole machine, which is what the aggregate carries.
        // Naming the base is the point: the same literal read as "half a core" would
        // mean something different on every machine.
        activeCPUThreshold: MachineCPUShare = MachineCPUShare(percent: 0.5),
        reportedStateFreshness: TimeInterval = 600,
        // How long a background job may hold a session before the row asks the
        // owner to look at it. Ten minutes by his word (2026-09-08), down from
        // the half hour he first chose: a job of his own comes back before
        // that, and a process nobody will ever collect does not. The number is
        // the whole difference between the two.
        backgroundJobPatience: TimeInterval = 600,
        // And how long it may hold before he is called out loud. Half an hour
        // by his word (2026-09-13), and deliberately longer than the patience
        // above: the mark is a question in the panel, the banner interrupts
        // him, and two signals that differ only in loudness teach him to
        // believe neither.
        backgroundJobCallPatience: TimeInterval = 1_800
    ) {
        self.recognizer = recognizer
        self.metadataReader = metadataReader
        self.arguments = arguments
        self.configuredModels = configuredModels
        self.viewers = viewers
        self.jobs = jobs
        self.consoleApplication = consoleApplication
        self.monitoredUID = monitoredUID
        self.activeCPUThreshold = activeCPUThreshold
        self.reportedStateFreshness = max(reportedStateFreshness, 0)
        self.backgroundJobPatience = max(backgroundJobPatience, 0)
        self.backgroundJobCallPatience = max(backgroundJobCallPatience, 0)
    }

    /// One cycle.
    func reconcile(
        processes: [ProcessSnapshot],
        events: [HookEvent],
        now: Date
    ) -> SessionDelta {
        lock.withLock {
            if !recalled.isEmpty {
                let until = recalledUntil ?? now.addingTimeInterval(Self.recallPatience)
                recalledUntil = until
                if now >= until { recalled = [:] }
            }
            // A hook stamped after this cycle came in while its processes were
            // being scanned: this cycle would drop it, so it waits for the next.
            let offered = pendingHookEvents + events
            let acceptedEvents = offered.filter { $0.timestamp <= now }
            let result = reconcileLocked(
                processes: processes, events: acceptedEvents, now: now
            )
            pendingHookEvents = offered.filter {
                $0.timestamp > now && $0.timestamp.timeIntervalSince(now) <= Self.laterHookPatience
            }.suffix(Self.pendingHookEventCapacity)
            let uncertain = Set(result.diagnostics.map(\.identity))
            var deferred: [ProcessIdentity: [HookEvent]] = [:]
            var remaining = Self.pendingHookEventCapacity
            for identity in entries.keys.sorted(by: { identitySortKey($0) < identitySortKey($1) }) {
                guard remaining > 0, let entry = entries[identity],
                      let binding = entry.hookBinding, binding.reportedState != .ended else { continue }
                // A process that is here and proved keeps one thing only: an
                // end it was not given because it still named the session. It
                // is the word the row closes on at the first missed scan, and
                // it is kept no longer than an agent takes to leave — an end
                // that was another process's must not wait for a scan that
                // misses this one.
                let isHere = !uncertain.contains(identity) && entry.consecutiveMissingScans == 0
                let candidates = (deferredHookEvents[identity] ?? []) + acceptedEvents
                // The identifier settles it, so the directory is not asked for
                // again: it was a second answer to a question already answered,
                // and one vendor sends events with no directory in them at all.
                // The other half of the guard's pair is kept whatever its stamp,
                // as the binding would take it.
                let retained = candidates.filter {
                    $0.vendor == entry.session.vendor
                        && $0.sessionID == binding.sessionID
                        && ($0.timestamp > binding.lastAcceptedAt || completesAPair($0, of: binding))
                        && $0.timestamp <= now
                        && (!isHere || (reportedState(for: $0) == .ended
                            && now.timeIntervalSince($0.timestamp) <= Self.heldEndPatience))
                }.sorted { $0.timestamp < $1.timestamp }.suffix(remaining)
                if !retained.isEmpty {
                    deferred[identity] = Array(retained)
                    remaining -= retained.count
                }
            }
            // Entries removed after the second missed scan take their retries
            // with them. Recovered entries have consumed theirs above.
            deferredHookEvents = deferred
            return result
        }
    }

    /// The owner has seen that this session is waiting for him.
    ///
    /// True when there was an episode to mark. False for a session that is not
    /// waiting — he may have clicked in the second the agent answered — or one the
    /// tracker does not know; neither is an error, and nothing changes.
    ///
    /// With [since], the beginning of the episode he saw, as the row he
    /// pressed drew it: a session that has gone on to another episode since
    /// — its turn ended on the question, another question came after one he
    /// had seen — keeps the new one's call (task 403, the design's second
    /// review). Without it, any episode, as a window built before it asks.
    @discardableResult
    func acknowledgeSession(id: String, since: Date? = nil) -> Bool {
        lock.withLock {
            guard let key = entries.first(where: { $0.value.session.id == id })?.key,
                  var entry = entries[key],
                  entry.session.attention != nil else { return false }
            if let since {
                let session = entry.session
                let begun = session.waiting?.overdue == true
                    ? session.waiting?.since
                    : session.state.isWaitingForOwner
                        ? session.waitingSince
                        : session.jobHeldSince ?? session.askedMidTurnSince
                // The wire keeps whole seconds at worst: the same second is
                // the same episode.
                guard let begun, abs(begun.timeIntervalSince(since)) < 1 else { return false }
            }
            entry.session = entry.session.seen()
            entries[key] = entry
            return true
        }
    }

    /// The open questions codex's sessions have asked, by their rows' ids,
    /// the moments of their asking, the earliest first, as their
    /// conversations say after this cycle: the next cycle reads them (task
    /// 403). A row not named has none.
    func setOpenQuestions(_ questions: [String: [OpenQuestion]]) {
        lock.withLock { openQuestions = questions }
    }

    /// What the sessions said they wait for, by `waitKey`: the next cycle
    /// reads them (task 529).
    func setWaits(_ heard: [String: HeardWait]) {
        lock.withLock { waits = heard }
    }

    static func waitKey(_ vendor: AgentVendor, _ sessionID: String) -> String {
        "\(vendor.rawValue):\(sessionID.lowercased())"
    }

    /// The waits whose call the owner has seen, by `waitKey`, with the
    /// beginning each goes by: for the book to remember over a restart.
    var waitsSeen: [String: Date] {
        lock.withLock {
            Dictionary(
                entries.values.compactMap { entry in
                    guard let mark = entry.session.waiting, mark.carried != true, entry.session.attention == .seen,
                          let id = entry.session.agentSessionID else { return nil }
                    return (Self.waitKey(entry.session.vendor, id), mark.since)
                }, uniquingKeysWith: { first, _ in first })
        }
    }

    /// The episodes a helper before this one kept: each goes on in its row.
    func recall(_ episodes: [String: KeptEpisode]) {
        lock.withLock {
            recalled = episodes
            recalledUntil = nil
        }
    }

    /// The episodes to keep for a helper after this one, by the rows' ids.
    var episodes: [String: KeptEpisode] {
        lock.withLock {
            var kept = recalled
            for entry in entries.values where entry.hookBinding?.reportedState != .ended {
                let row = entry.session
                guard row.waitingSince != nil || row.backgroundSince != nil || entry.questionSeenThrough != nil
                    || (row.askedMidTurnSince != nil && row.attention == .seen) else { continue }
                // «Видел» on a question is on the row until the next cycle
                // lays it on the question.
                let questionSeen = row.askedMidTurnSince != nil && row.attention == .seen
                    ? [entry.questionSeenThrough, entry.lastQuestionAt].compactMap { $0 }.max()
                    : entry.questionSeenThrough
                let onItsOwn = row.waiting?.isOwn == true && row.waiting?.carried != true
                kept[row.id] = KeptEpisode(
                    fileSaidAt: entry.fileSaidAt.map(ExactMoment.init),
                    waitingSince: onItsOwn ? nil : row.waitingSince.map(ExactMoment.init),
                    backgroundSince: row.backgroundSince.map(ExactMoment.init),
                    jobHeldSince: row.jobHeldSince.map(ExactMoment.init),
                    attention: !onItsOwn && (row.waitingSince != nil || row.jobHeldSince != nil)
                        ? row.attention : nil,
                    questionSeenThrough: questionSeen.map(ExactMoment.init),
                    onItsOwn: onItsOwn ? true : nil,
                    stoppedAt: entry.stopOfTheJob.map(ExactMoment.init),
                    jobSaidAt: entry.jobSaidAt.map(ExactMoment.init))
            }
            return kept
        }
    }

    /// The row that is this session, when one row alone is.
    func row(ofSession id: String, vendor: AgentVendor) -> TrackedAgentSession? {
        lock.withLock {
            let rows = entries.values.filter {
                $0.session.vendor == vendor && $0.session.agentSessionID?.lowercased() == id.lowercased()
            }
            return rows.count == 1 ? rows.first?.session : nil
        }
    }

    /// The terminal the owner is sitting in, or nothing when what is in front of
    /// him is not one. Read when a snapshot is composed, so the name on it is the
    /// one that is true at that moment rather than at the last sampling cycle.
    var ownerTerminal: String? { lock.withLock { ownerTTY } }

    /// The sessions whose wait is still held (`pendingWaitingSince`): working to
    /// every consumer, and stopped as far as the agent is concerned. A silence
    /// placed at work waits for a stop, and the owner who answers inside those
    /// seconds would otherwise leave it standing through the turns that follow.
    ///
    /// Not a stop that waits for the guard's word (`heldForTheGuard`): the
    /// guard may send the turn back, and a turn sent back is the work the
    /// silence was given in, going on. Found by the second codex review of
    /// 2026-12-03.
    var sessionsStopping: Set<String> {
        lock.withLock {
            Set(entries.values.filter { $0.pendingWaitingSince != nil && !$0.heldForTheGuard }
                .map(\.session.id))
        }
    }

    /// The sessions whose stop waits a second for the guard's word
    /// (`heldForTheGuard`): drawn at work, and not back at it. A silence
    /// given at the stop before is for that stop, and a second of work on
    /// the screen spends nothing (the fourth codex review of 2026-12-03).
    var sessionsHeldForTheGuard: Set<String> {
        lock.withLock {
            Set(entries.values.filter { $0.pendingWaitingSince != nil && $0.heldForTheGuard }
                .map(\.session.id))
        }
    }

    /// The sessions the last cycle found back at work after the wait it had
    /// shown or held, with the moment of the answer (`wentBackToWorkAt`),
    /// whatever they are shown doing now: the owner answered, and the agent
    /// may have asked again within the same cycle. A silence given at the
    /// wait before that moment is spent, as it is when a cycle sees the work
    /// (the second and third codex reviews of 2026-12-03).
    var sessionsBackAtWork: [String: Date] {
        lock.withLock {
            Dictionary(
                entries.values.compactMap { entry in entry.wentBackToWorkAt.map { (entry.session.id, $0) } },
                uniquingKeysWith: max
            )
        }
    }

    /// The owner is looking at this terminal, or at none, from [moment] on —
    /// the helper's clock. Every waiting session shown there has been seen;
    /// the rest is untouched. Says whether anything moved, so the caller
    /// knows whether a snapshot is owed now.
    @discardableResult
    func setOwnerTerminal(_ tty: String?, at moment: Date) -> Bool {
        lock.withLock {
            let left = ownerTTY
            ownerTTY = tty
            func shows(_ entry: Entry, _ terminal: String) -> Bool {
                entry.session.tty == terminal || entry.otherTabs.contains(terminal)
            }
            // A wait still held, or said since the last cycle, has no episode
            // to mark yet, and he is standing in front of it, or was until
            // now. Remembered rather than published: nothing on any screen
            // changes now, and when the wait does appear it appears already
            // seen — if he was there once it began (`ownerWasHereAt`). His
            // leaving is laid on the rows the next cycle finds the terminal
            // showing (`departures`).
            //
            // His coming is laid on the rows the last cycle found the terminal
            // showing, unless he has left it since that cycle: a tab goes on
            // to another conversation by what is done in it, and once he has
            // been in it since the cycle, the cycle no longer says what it
            // shows. A tab he came back to after it went on to another
            // conversation was taken for a visit to the conversation it had
            // left (the sixth codex review of 2026-12-03).
            if let left, left != tty {
                departures[left] = moment
            }
            guard let tty, departures[tty] == nil else { return false }
            var changed = false
            for (key, entry) in entries where shows(entry, tty) {
                var entry = entry
                if entry.session.attention == .unseen {
                    entry.session = entry.session.seen()
                    changed = true
                }
                entry.ownerWasHereAt = moment
                entries[key] = entry
            }
            return changed
        }
    }

    @discardableResult
    func acceptHookEvent(_ event: HookEvent) -> Bool {
        lock.withLock {
            guard !pendingHookEvents.contains(event) else { return true }
            if pendingHookEvents.count >= Self.pendingHookEventCapacity {
                pendingHookEvents.removeFirst()
            }
            pendingHookEvents.append(event)
            return true
        }
    }

    /// How far up the tree the search for a terminal goes.
    ///
    /// Not a guard against cycles — process trees have none — but against a
    /// table that was not collected in an instant: a parent in it may already
    /// belong to somebody else, and a walk that trusted it without end would
    /// follow a stranger's ancestry.
    static let ancestorWalkLimit = 16

    /// The terminal of the nearest ancestor that has one, and nothing when none
    /// of them does.
    ///
    /// Walked over this cycle's table rather than asked of the system again: the
    /// table is what the tracker already holds, and a second read would answer
    /// about a different moment than the one being reconciled.
    ///
    /// A terminal the supervisor holds is passed by the way a process without
    /// one is: the climb goes on to the window that shows it.
    private func terminalOfAncestor(
        of process: ProcessSnapshot,
        among processesByPID: [Int32: ProcessSnapshot],
        shape: ProcessTreeShape,
        supervised: SupervisedTerminals
    ) -> String? {
        var current = process
        for _ in 0..<Self.ancestorWalkLimit {
            guard let parent = Self.above(current, among: processesByPID, shape: shape) else {
                return nil
            }
            if let tty = supervised.tab(of: parent.tty) { return tty }
            current = parent
        }
        return nil
    }

    /// The tab each background session of Claude Code is shown in: the
    /// terminal of the viewer whose trace says it shows that conversation now.
    ///
    /// The trace names no job. It carries the three numbers the conversation
    /// loaded, which the supervisor keeps by the job, and a conversation
    /// opened with `claude attach <job>` is named by the viewer's own command
    /// as well — the only way to know one that sent no numbers. A trace is
    /// believed only for a live viewer of this start, on a terminal of this
    /// Mac, and only about a job one process is, the one the roster says runs
    /// it. Two viewers in one conversation leave it the tab of the later one:
    /// the supervisor gives the screen to the last that came. A console of the
    /// app's own comes first all the same: by the owner's word of 2026-10-19,
    /// «если сессий несколько, показывай информацию только по нашей». A
    /// conversation opened in cmux as well stays the app's row, unhatched, and
    /// a press opens the app's console. See
    /// `docs/records/2026-10-15-what-a-claude-viewer-shows-design.md`.
    ///
    /// Beside the tabs, which viewers are in a conversation at all and which
    /// of them in one it told: a viewer with no trace stands in its list, and
    /// one whose trace told nothing is in a conversation nobody can name.
    private func tabsOfShownConversations(
        conversationOfJob: [String: ProcessIdentity],
        jobsNamed: [String: [String]],
        processesByPID: [Int32: ProcessSnapshot]
    ) -> ShownConversations {
        var targets: [ProcessIdentity: String?] = [:]
        defer { attachTargets = targets }
        let records = viewers.records()
        guard !records.isEmpty else { return ShownConversations() }
        var latest: [Int32: ClaudeViewerRecord] = [:]
        for record in records where record.openedAt > latest[record.pid]?.openedAt ?? .min {
            latest[record.pid] = record
        }
        let workers = Dictionary(
            viewers.workers().map { ($0.job, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var shown: [ProcessIdentity: ShownIn] = [:]
        var traced = Set<ProcessIdentity>()
        var telling = Set<ProcessIdentity>()
        for record in latest.values {
            guard let viewer = processesByPID[record.pid],
                  viewer.identity.uid == monitoredUID,
                  Int64(viewer.identity.startTime / 1_000_000) == record.processStart,
                  let tab = viewer.tty,
                  !Self.isReachedOverSSH(viewer, among: processesByPID) else { continue }
            traced.insert(viewer.identity)
            var target: String??
            if record.surface == .attach {
                let read = attachTargets[viewer.identity] ?? {
                    let read = try? arguments.arguments(of: viewer.identity)
                    return read?.first == "attach" ? read?.second : nil
                }()
                targets[viewer.identity] = read
                target = .some(read)
            }
            guard let job = shownJob(by: record, attachedTo: target, workers: workers, jobsNamed: jobsNamed),
                  let conversation = conversationOfJob[job],
                  let worker = workers[job], worker.replPID == conversation.pid,
                  worker.replStart == Int64(conversation.startTime / 1_000_000) else { continue }
            telling.insert(viewer.identity)
            let inConsole = isInConsole(viewer, among: processesByPID)
            var entry = shown[conversation]
                ?? ShownIn(
                    tab: tab, leader: viewer.ttyLeader, openedAt: record.openedAt, inConsole: inConsole,
                    otherTabs: []
                )
            let wins = inConsole == entry.inConsole
                ? record.openedAt > entry.openedAt
                : inConsole
            if wins {
                entry.otherTabs.insert(entry.tab)
                entry.tab = tab
                entry.leader = viewer.ttyLeader
                entry.openedAt = record.openedAt
                entry.inConsole = inConsole
            } else if tab != entry.tab {
                entry.otherTabs.insert(tab)
            }
            entry.otherTabs.remove(entry.tab)
            shown[conversation] = entry
        }
        return ShownConversations(tabs: shown, traced: traced, telling: telling)
    }

    /// Where a background session is shown: the tab of the app's console or of
    /// the viewer that came last, and the tabs of any other that show it still.
    private struct ShownIn {
        var tab: String
        /// The leader of the session that holds `tab`.
        var leader: Int32?
        var openedAt: Int64
        /// Whether `tab` is one of the app's own consoles.
        var inConsole: Bool
        var otherTabs: Set<String>
    }

    /// Whether a viewer runs in one of the app's consoles: the app's process
    /// is among its ancestors.
    private func isInConsole(
        _ viewer: ProcessSnapshot,
        among processesByPID: [Int32: ProcessSnapshot]
    ) -> Bool {
        guard let consoleApplication else { return false }
        var current = viewer
        for _ in 0..<Self.ancestorWalkLimit {
            guard current.parentPID > 1, let parent = processesByPID[current.parentPID] else {
                return false
            }
            if parent.resolvedExecutablePath == consoleApplication { return true }
            current = parent
        }
        return false
    }

    /// What the viewers' traces said in one scan.
    private struct ShownConversations {
        /// The tab of each background session a viewer shows, by its process.
        var tabs: [ProcessIdentity: ShownIn] = [:]
        /// The viewers a live trace says are in a conversation.
        var traced = Set<ProcessIdentity>()
        /// The viewers whose trace told which conversation that is.
        var telling = Set<ProcessIdentity>()
    }

    /// The job a trace says its viewer shows, and nothing when it says too
    /// little: no numbers, or numbers two jobs loaded alike. `target` is what
    /// a `claude attach` viewer was started to open, and nothing for any
    /// other viewer.
    private func shownJob(
        by record: ClaudeViewerRecord,
        attachedTo target: String??,
        workers: [String: ClaudeWorker],
        jobsNamed: [String: [String]]
    ) -> String? {
        if case let .some(.some(target)) = target {
            let named = DarwinClaudeJobReader.isJobID(target) ? [target] : jobsNamed[target] ?? []
            guard named.count == 1 else { return nil }
            // Numbers that are another conversation's say ← was pressed and
            // something else opened; a trace has no way to say so otherwise.
            if let paint = record.paint, workers[named[0]]?.paint != paint { return nil }
            return named[0]
        }
        guard let paint = record.paint else { return nil }
        let painted = workers.values.filter { $0.paint == paint }
        return painted.count == 1 ? painted[0].job : nil
    }

    /// Whether a process is somebody's session over SSH: its terminal is a
    /// pseudoterminal of `sshd`, which no window on this Mac shows. The owner
    /// opens `claude agents` from their iPhone that way.
    private static func isReachedOverSSH(
        _ process: ProcessSnapshot,
        among processesByPID: [Int32: ProcessSnapshot]
    ) -> Bool {
        var current = process
        for _ in 0..<ancestorWalkLimit {
            guard current.parentPID > 1, let parent = processesByPID[current.parentPID] else {
                return false
            }
            if parent.basename == "sshd-session" || parent.basename == "sshd" { return true }
            current = parent
        }
        return false
    }

    /// The next process up, as the shape has it: the adopter of a process it
    /// moved, nothing above one it cut off, and the parent otherwise. So a
    /// session a codex thread started climbs to the window showing the thread,
    /// and not through the shared server to the window that started the server
    /// — and one a background session of Claude Code started, to the window
    /// showing that session.
    static func above(
        _ process: ProcessSnapshot,
        among processesByPID: [Int32: ProcessSnapshot],
        shape: ProcessTreeShape
    ) -> ProcessSnapshot? {
        if shape.detached.contains(process.identity) { return nil }
        if let adopter = shape.adoptions[process.identity] {
            return processesByPID[adopter.pid].flatMap { $0.identity == adopter ? $0 : nil }
        }
        guard process.parentPID > 1 else { return nil }
        return processesByPID[process.parentPID]
    }

    /// What the nearest ancestor that is a session is to the one below it.
    enum SessionAbove: Equatable {
        /// The session it came out of, by identifier.
        case parent(String)
        /// A session it only grew under: a service of that session started it,
        /// not the session's own work.
        case host

        var parentSessionID: String? {
            if case let .parent(id) = self { return id }
            return nil
        }
    }

    /// The nearest ancestor that is a session of its own, by the same climb and
    /// under the same limit as the one for a terminal.
    ///
    /// The two are kept apart rather than answered in one pass: a shell with a
    /// terminal ends the search for a tab and says nothing about whose work this
    /// is, and stopping this climb there would lose the session standing above
    /// it. See `docs/records/2026-09-12-parent-session-line-design.md`.
    ///
    /// Standing under a session is not coming out of it. An agent runs what it
    /// runs through a shell, and what it keeps for itself — an MCP server, and
    /// whatever daemon that server brings up — it starts by name. So the step
    /// right under the session says which this is, and a step that is no shell
    /// makes the session a host rather than a parent. A step the shape moved
    /// there is a command by the thread it names and is not asked for a shell.
    /// See `docs/records/2026-10-01-a-session-grown-from-a-service-report.md`.
    ///
    /// A wrapper is no step: the first step under however many of them stand
    /// in a row right under the session is the one judged, and when there is
    /// none, the session below came out of it. See `commandWrappers`.
    static func sessionAbove(
        _ process: ProcessSnapshot,
        among processesByPID: [Int32: ProcessSnapshot],
        sessionsByPID: [Int32: (id: String, vendor: AgentVendor)],
        shape: ProcessTreeShape
    ) -> SessionAbove? {
        var current = process
        // The steps passed on the way up, the lowest first.
        var steps: [ProcessSnapshot] = []
        for _ in 0..<Self.ancestorWalkLimit {
            guard let parent = Self.above(current, among: processesByPID, shape: shape) else {
                return nil
            }
            if let session = sessionsByPID[parent.identity.pid] {
                guard !steps.isEmpty,
                      shape.adoptions[current.identity] == nil,
                      Self.runsCommandsThroughAShell(session.vendor) else {
                    return .parent(session.id)
                }
                let judged = steps.last { !Self.commandWrappers.contains($0.basename) }
                let isService = judged.map { !Self.shells.contains($0.basename) } ?? false
                return isService ? .host : .parent(session.id)
            }
            steps.append(parent)
            current = parent
        }
        return nil
    }

    /// The programs an agent hands a command to.
    static let shells: Set<String> = ["sh", "bash", "zsh", "dash", "ksh", "fish", "csh", "tcsh"]

    /// The programs whose whole work is to run the command in their arguments:
    /// a shell that ran one of them becomes it, and the step under the session
    /// is then the wrapper rather than the shell. The owner met it on
    /// 2026-12-05, when the hook of rtk had turned a reviewing codex's
    /// `claude -p` into `rtk proxy claude -p` and the session stood alone.
    ///
    /// `sudo` is not one — it runs as somebody else — and neither are `npx` or
    /// `uvx`, which run a package and are how MCP servers are started. Task 133
    /// of the tracker.
    static let commandWrappers: Set<String> = [
        "rtk", "env", "nice", "nohup", "timeout", "gtimeout", "time", "caffeinate", "stdbuf",
    ]

    /// Whether everything this vendor's agent runs for its work goes through a
    /// shell, which is what lets the step under its session be read.
    ///
    /// Measured, not assumed: claude's tool starts `/bin/zsh -c` (2026-10-01) and
    /// codex's `/bin/zsh -lc` (2026-09-27). Nobody has looked at how agy does
    /// it, so a step under agy is not judged, and a new vendor has to be looked
    /// at before this compiles.
    private static func runsCommandsThroughAShell(_ vendor: AgentVendor) -> Bool {
        switch vendor {
        case .claude, .codex: true
        case .agy: false
        }
    }

    /// A window onto a shared server holds no thread of its own, and so has no
    /// word about which session it is until an event of its first turn says
    /// so. The server has: it holds every thread it has loaded, and each was
    /// started in a directory. So each loaded thread is given to a window, or
    /// to none, and a window says so the way a process that holds its thread
    /// does — the name, and the identifier its events are bound by. The owner
    /// met the want of it on 2026-09-27: `/rename` in a new window, and the row
    /// stood under the directory until the first turn, while cmux had the name
    /// at once from the title codex writes into the terminal.
    ///
    /// A thread is decided once and stays decided while it is loaded — the
    /// owner's choice of 2026-10-22, points 1–4 of
    /// `docs/records/2026-10-22-codex-background-thread-design.md` — by
    /// the first of these that fits:
    ///
    /// - a window started as `codex resume <id>` takes that thread, always;
    /// - a window loads its own thread as it starts — within four seconds
    ///   measured on 2026-10-22 — so a thread loaded in a window's directory
    ///   up to ten seconds after it started is that window's;
    /// - a thread loaded while the helper watched — `/new`, a pick from the
    ///   list — is the window's alone in its directory, and nobody's when the
    ///   directory has none or several;
    /// - a thread the helper found loaded when it came up, in a directory with
    ///   one window that took none of the above, is that window's if it was
    ///   loaded there last, and nobody's otherwise. In a directory with several
    ///   windows it is left undecided: a guess between them, and no row.
    ///
    /// A thread nobody's, or whose window is gone, is a row of its own for as
    /// long as the server holds it: the owner's thread sent to the background,
    /// and since codex 0.163 also one whose window closed — the server keeps a
    /// thread nobody watches for half an hour. That holds for a window closed
    /// between turns too: hidden from 18:52 on 2026-10-22, after one stood on
    /// as a second «codex», and a row again by the owner's choice of 23:46,
    /// once Saqlume closed its own terminal on codex's exit and the session
    /// was gone from the panel while codex's list still had it. Before this,
    /// a window took the thread loaded last in its directory, and on
    /// 2026-10-22 the row of 7633, open since 2026-10-16, stood named after a
    /// timer the owner had sent to the background from another window that
    /// morning.
    ///
    /// The window shows the thread of its own loaded last, because `/new`
    /// loads a new thread and keeps the old one. The new thread of `/new`,
    /// though, has no directory yet — codex writes it down at its first turn
    /// or its `/rename` — so the thread loaded last may be the one the window
    /// has left. What the server does show is how many threads it holds that
    /// nothing places, loaded after the window's own. The other windows can
    /// account for one each; any more are this window's, and then it is on a
    /// thread nothing names — news the row shows as no name at all, not as
    /// the name it had. The owner met the old name standing on 2026-09-27 at
    /// 19:28, and chose this at 19:39: at once with one window, and with two a
    /// minute of the old name rather than a name lost to the other's `/new`.
    ///
    /// A thread the window left while its turn ran is no window's from then
    /// on, and a row of its own: Codex 0.180.0 lets `/new` and `/resume <id>`
    /// go through mid-turn, and the turn goes on at the server (task 450). A
    /// thread at rest is left as before: nothing goes on there. What the turn
    /// did when the window left is read from the hooks up to that moment,
    /// which is the new thread's loading.
    ///
    /// Nothing says at once that the window came back to a thread the server
    /// still holds: no lock is taken anew and no hook runs (measured on
    /// 0.180.0, 2026-12-23). A turn begun there says it, and so does the
    /// window left with no other thread: the one at rest it went from is let
    /// go a minute later.
    private func publishThreadsOfWindows(
        _ recognizedProcesses: [RecognizedProcess],
        servers: [AgentVendor: [ProcessIdentity]],
        events: [HookEvent],
        now: Date,
        into published: inout [ProcessIdentity: AgentSessionMetadata]
    ) -> [ThreadRow] {
        var rows: [ThreadRow] = []
        var windowsNow = Set<ProcessIdentity>()
        var rowIdentities: [String: ProcessIdentity] = [:]
        var shown = threadsShownByWindows
        rowsTakenBack = []
        defer {
            windowsLastSeen = windowsNow
            threadRowIdentities = rowIdentities
            let codexNow = Set(recognizedProcesses.filter { $0.vendor == .codex }.map(\.process.identity))
            resumedThreads = resumedThreads.filter { codexNow.contains($0.key) }
            threadsShownByWindows = shown.filter { windowsNow.contains($0.key) }
            unnamedThreadsOfWindows = unnamedThreadsOfWindows.filter { windowsNow.contains($0.key) }
        }
        for vendor in AgentVendor.allCases {
            guard let serverList = servers[vendor] else {
                threadOwners[vendor] = nil
                threadsLoaded[vendor] = nil
                threadsLoadedWhileWatched[vendor] = nil
                threadsWindowsStartedWith[vendor] = nil
                threadsFirstSeenAlone[vendor] = nil
                threadsLeftMidTurn[vendor] = nil
                turnsBegunOnThreads[vendor] = nil
                unplacedThreads[vendor] = nil
                windowsOfLastAnswer[vendor] = nil
                lastThreadRows[vendor] = nil
                continue
            }
            let windows = recognizedProcesses.filter {
                guard $0.vendor == vendor, let own = published[$0.process.identity] else { return false }
                return own.sessionsKeptElsewhere && own.sessionIDs.isEmpty
            }
            windowsNow.formUnion(windows.map(\.process.identity))
            // A server that could not be asked says nothing new about anyone.
            guard let loaded = metadataReader.threads(loadedBy: serverList, vendor: vendor) else {
                for row in lastThreadRows[vendor] ?? [] {
                    rowIdentities[row.thread.id] = row.identity
                    rows.append(row)
                }
                continue
            }
            let ids = Set(loaded.map(\.id))
            var watched = (threadsLoadedWhileWatched[vendor] ?? []).intersection(ids)
            if let before = threadsLoaded[vendor] {
                watched.formUnion(ids.subtracting(before))
            }
            threadsLoaded[vendor] = ids
            threadsLoadedWhileWatched[vendor] = watched
            var owners = (threadOwners[vendor] ?? [:]).filter { ids.contains($0.key) }
            let order = loaded.sorted { ($0.loadedAt, $0.id) < ($1.loadedAt, $1.id) }
            // A window talks to the server of its own folder of settings: a
            // thread on another one is not its (task 590).
            func isOn(_ folder: String?, _ window: ProcessIdentity) -> Bool {
                metadataReader.settingsFolder(of: window, vendor: vendor) == folder
            }
            func windowsIn(_ cwd: String, _ folder: String?) -> [RecognizedProcess] {
                windows.filter { $0.process.cwd == cwd && isOn(folder, $0.process.identity) }
            }
            let seen = windowsNow.union(windowsLastSeen)
            func takeBack(_ thread: String, to window: ProcessIdentity) {
                owners[thread] = .window(window)
                left[thread] = nil
                if let row = threadRowIdentities[thread] { rowsTakenBack.append((row: row, window: window)) }
            }
            var left = (threadsLeftMidTurn[vendor] ?? [:]).filter {
                ids.contains($0.key) && seen.contains($0.value.window)
            }
            for window in windows {
                let identity = window.process.identity
                // Where it began, not where it is, once it left that thread
                // or a window started later resumed it.
                guard let id = resumedThread(of: identity), ids.contains(id),
                      left[id]?.window != identity, owners[id] != .window(identity) else { continue }
                if case let .window(other) = owners[id], other.startTime > identity.startTime { continue }
                // A thread with a row of its own gives the window the
                // episode it is in: a press on the row of a thread that waits
                // for permission opens such a window.
                takeBack(id, to: identity)
            }
            struct Place: Hashable {
                let cwd: String
                let folder: String?
            }
            var undecided: [Place: [LoadedAgentThread]] = [:]
            for thread in order where owners[thread.id] == nil {
                guard let cwd = thread.cwd else { continue }
                let here = windowsIn(cwd, thread.folder)
                let starter = here.filter {
                    let gap = thread.loadedAt.timeIntervalSince($0.process.identity.startDate)
                    return gap >= -Self.threadLoadTolerance && gap <= Self.threadLoadPatience
                }.max { $0.process.identity.startTime < $1.process.identity.startTime }
                if let starter {
                    owners[thread.id] = .window(starter.process.identity)
                } else if watched.contains(thread.id) {
                    owners[thread.id] = here.count == 1 ? .window(here[0].process.identity) : .nobody
                } else {
                    undecided[Place(cwd: cwd, folder: thread.folder), default: []].append(thread)
                }
            }
            for (place, threads) in undecided {
                let here = windowsIn(place.cwd, place.folder)
                guard here.count <= 1 else { continue }
                let window = here.first.map(\.process.identity)
                let hasOwn = window.map { owners.values.contains(.window($0)) } ?? true
                let last = threads.last?.id
                for thread in threads {
                    owners[thread.id] = !hasOwn && thread.id == last ? window.map(ThreadOwner.window) ?? .nobody
                        : .nobody
                }
            }
            // An unwritten thread loaded as a window started is that window's
            // first, and no other window's `/new` — even once the window is
            // gone and the server still holds it. A fresh codex that left
            // without a turn cost the window resumed before it its name and
            // the owner's mark on 2026-10-23. A window already on a thread of
            // its own started with that one.
            var startedWith = (threadsWindowsStartedWith[vendor] ?? []).intersection(ids)
            var starters = windows.map(\.process.identity)
            for gone in windowsOfLastAnswer[vendor] ?? [] where !starters.contains(gone) {
                starters.append(gone)
            }
            starters.removeAll { owners.values.contains(.window($0)) }
            for thread in order where thread.cwd == nil && owners[thread.id] == nil {
                let started = starters.contains {
                    let gap = thread.loadedAt.timeIntervalSince($0.startDate)
                    return gap >= -Self.threadLoadTolerance && gap <= Self.threadLoadPatience
                        && isOn(thread.folder, $0)
                }
                if started { startedWith.insert(thread.id) }
            }
            threadsWindowsStartedWith[vendor] = startedWith
            // Whose own new thread each thread that came in with this answer
            // is: the window's, when it was the only one onto the server in
            // this answer and the one before; nobody's else. A window that
            // made `/new` and closed between the two was in the one before,
            // and its thread is not the window left alone's (task 308).
            let answerWindows = windows.map(\.process.identity)
            let soleWindow: ProcessIdentity? = answerWindows.count == 1
                && windowsOfLastAnswer[vendor].map { Set($0) == Set(answerWindows) } == true
                ? answerWindows[0] : nil
            var firstSeen = (threadsFirstSeenAlone[vendor] ?? [:]).filter { ids.contains($0.key) }
            for thread in order where !firstSeen.keys.contains(thread.id) {
                firstSeen.updateValue(soleWindow, forKey: thread.id)
            }
            threadsFirstSeenAlone[vendor] = firstSeen
            windowsOfLastAnswer[vendor] = answerWindows
            let unplaced = order.filter {
                $0.cwd == nil && owners[$0.id] == nil && !startedWith.contains($0.id)
            }
            unplacedThreads[vendor] = Set(unplaced.map(\.id))
            let present = Set(answerWindows)
            var begun = (turnsBegunOnThreads[vendor] ?? [:]).filter { ids.contains($0.key) }
            for thread in order {
                let holder: ProcessIdentity? = if left[thread.id] != nil {
                    threadRowIdentities[thread.id]
                } else if case let .window(window) = owners[thread.id] {
                    window
                } else {
                    nil
                }
                if let holder, let at = hooksWord(
                    on: thread.id, vendor: vendor, holder: holder, events: events, now: now)?.promptedAt {
                    begun[thread.id] = at
                }
            }
            turnsBegunOnThreads[vendor] = begun
            // Since when a window on the thread is on it.
            func since(_ thread: LoadedAgentThread) -> Date {
                max(thread.loadedAt, begun[thread.id] ?? thread.loadedAt)
            }
            for (thread, leaving) in left where present.contains(leaving.window) {
                if let at = begun[thread], at > leaving.at { takeBack(thread, to: leaving.window) }
            }
            for window in windows {
                let identity = window.process.identity
                shown[identity] = nil
                unnamedThreadsOfWindows[identity] = nil
                func ownThread() -> LoadedAgentThread? {
                    order.filter { owners[$0.id] == .window(identity) }.max { (since($0), $0.id) < (since($1), $1.id) }
                }
                var own = ownThread()
                // The thread it left last, when it is on none of its own that
                // is written down: on a new one, or back on that one when
                // nothing loaded since can be the new one — a thread written
                // down and nobody's, one that is the window's own, or more
                // unwritten ones than the other windows account for.
                var lastLeft = own != nil ? nil : left.filter { $0.value.window == identity }
                    .max { ($0.value.at, $0.key) < ($1.value.at, $1.key) }
                if let back = lastLeft, let thread = order.first(where: { $0.id == back.key }) {
                    // Counted from the thread itself, as for one of its own.
                    let unwritten = unplaced.filter { ($0.loadedAt, $0.id) > (thread.loadedAt, thread.id) }
                    let elsewhere = unwritten.count > windows.count - 1
                        || unwritten.contains {
                            $0.loadedAt >= back.value.at && firstSeen[$0.id].flatMap { $0 } == identity
                        }
                        || order.contains {
                            $0.loadedAt >= back.value.at && left[$0.id] == nil && owners[$0.id] == .nobody
                        }
                    if !elsewhere {
                        takeBack(back.key, to: identity)
                        own = ownThread()
                        lastLeft = nil
                    }
                }
                let alone = window.process.cwd.map {
                    windowsIn($0, metadataReader.settingsFolder(of: identity, vendor: vendor)).count == 1
                } ?? false
                guard own != nil || lastLeft != nil || alone else { continue }
                let unplacedAfter = own.map { own in
                    unplaced.filter { ($0.loadedAt, $0.id) > (own.loadedAt, own.id) }
                } ?? lastLeft.map { left in unplaced.filter { $0.loadedAt >= left.value.at } }
                let unplacedSince = unplacedAfter?.count
                // A window whose hooks began a turn on its own thread after
                // the newest of those threads came in is on its own thread:
                // the owner typed into it. Only a turn's beginning counts — a
                // `Stop` of the old thread may come after `/new` (task 308).
                // The owner's choice of 2026-09-27 the other way round: a
                // minute of the old name rather than a name lost to another
                // window's `/new`.
                let promptedOnOwn = own.flatMap { begun[$0.id] }.map { prompted in
                    (unplacedAfter?.last?.loadedAt).map { $0 < prompted } ?? false
                } ?? false
                let staysOnOwn = own != nil
                    && (unplacedSince.map { $0 <= windows.count - 1 } == true || promptedOnOwn)
                // The threads of the window's own it is not on now, and since
                // when: the one its hooks last spoke of, and any this cycle's
                // events speak of — a first turn may begin and be left between
                // two cycles.
                for from in order where from.cwd != nil && owners[from.id] == .window(identity)
                    && (!staysOnOwn || own?.id != from.id) {
                    let to = staysOnOwn ? own : unplacedAfter.flatMap { unplaced in
                        let later = unplaced.filter { $0.loadedAt > since(from) }
                        return later.last { firstSeen[$0.id].flatMap { $0 } == identity } ?? later.last
                    }
                    guard let to else { continue }
                    let known = to.loadedAt > since(from)
                    let at = known ? to.loadedAt : since(to)
                    // Back on a thread the server held all along, the window
                    // left this one at a moment nothing tells: some time
                    // before the turn begun there. A turn run here may have
                    // been going on then, and what this thread holds is not
                    // given away on a guess.
                    let mayHaveRun = !known && begun[from.id] != nil
                        && entries[identity]?.hookBinding?.sessionID == from.id
                        && hooksWord(
                            on: from.id, vendor: vendor, holder: identity, events: events, now: now
                        )?.reportedState != .ended
                    if mayHaveRun
                        || ranATurn(on: from.id, at: at, vendor: vendor, holder: identity, events: events, now: now) {
                        owners[from.id] = .nobody
                        left[from.id] = (window: identity, at: at)
                    } else if staysOnOwn, entries[identity]?.hookBinding?.sessionID == from.id {
                        // Left at rest, and its end may be in this cycle's
                        // events: the row, on another thread now, takes none
                        // of them, and the next cycle would find it at work.
                        let rested = hooksWord(
                            on: from.id, vendor: vendor, holder: identity, events: events, now: now)
                        entries[identity]?.hookBinding = rested
                    }
                }
                if let own, staysOnOwn {
                    shown[identity] = own.id
                    published[identity] = AgentSessionMetadata(
                        name: own.name,
                        reportedState: nil,
                        sessionIDs: [own.id],
                        sessionsKeptElsewhere: true
                    )
                } else {
                    published[identity] = AgentSessionMetadata(
                        name: nil,
                        reportedState: nil,
                        sessionIDs: [],
                        sessionsKeptElsewhere: true,
                        showsUnknownThread: true
                    )
                    // The thread the window is on, when it is its own new one.
                    unnamedThreadsOfWindows[identity] = (unplacedAfter ?? unplaced).last {
                        firstSeen[$0.id].flatMap { $0 } == identity
                    }?.id
                }
            }

            var vendorRows: [ThreadRow] = []
            for thread in order where thread.cwd != nil {
                switch owners[thread.id] {
                case nil: continue
                // A window missing from one scan is not gone, and neither is
                // what it shows.
                case let .window(window) where seen.contains(window): continue
                case .window, .nobody: break
                }
                var identity = threadRowIdentities[thread.id] ?? ProcessIdentity(
                    pid: 0,
                    startTime: UInt64(max(0, thread.loadedAt.timeIntervalSince1970) * 1_000_000),
                    uid: monitoredUID
                )
                let taken = Set(rowIdentities.values)
                while taken.contains(identity) {
                    identity = ProcessIdentity(pid: 0, startTime: identity.startTime + 1, uid: identity.uid)
                }
                rowIdentities[thread.id] = identity
                vendorRows.append(ThreadRow(vendor: vendor, thread: thread, identity: identity))
            }
            threadOwners[vendor] = owners
            threadsLeftMidTurn[vendor] = left
            lastThreadRows[vendor] = vendorRows
            rows += vendorRows
        }
        return rows
    }

    /// What the hooks say of [thread] with this cycle's [events] read: the
    /// binding of the row [holder] when it is bound to the thread, and the
    /// events alone when it is not.
    private func hooksWord(
        on thread: String, vendor: AgentVendor, holder: ProcessIdentity, events: [HookEvent], now: Date
    ) -> HookBinding? {
        let bound = entries[holder]?.hookBinding.flatMap { $0.sessionID == thread ? $0 : nil }
        let said = ((deferredHookEvents[holder] ?? []) + events).filter {
            $0.vendor == vendor && $0.sessionID == thread
        }
        guard !said.isEmpty else { return bound }
        return applyReportedTransitions(
            to: bound, vendor: vendor, cwdBasename: "", rootIdentity: holder, events: said, now: now,
            mayBindNewSession: false, publishedSessionIDs: [thread], sessionsKeptElsewhere: true
        ).binding
    }

    /// Whether a turn ran on [thread] at [moment], when its window [holder]
    /// left it, by the hooks: it was running then, its subagents alone
    /// included, or it ended later. The window may be known to have left a
    /// few cycles after it did.
    private func ranATurn(
        on thread: String, at moment: Date, vendor: AgentVendor, holder: ProcessIdentity, events: [HookEvent], now: Date
    ) -> Bool {
        guard let word = hooksWord(
            on: thread, vendor: vendor, holder: holder, events: events.filter { $0.timestamp <= moment }, now: now)
        else { return false }
        return word.isMidTurn || word.reportedState == .runningSubagents
            || (word.reportedState != .ended && word.saidAt > moment)
    }

    /// How long after a window starts the thread it loads for itself is still
    /// its own: four seconds measured on 2026-10-22, with room to spare.
    private static let threadLoadPatience: TimeInterval = 10
    /// The lock is written after the window starts, but its time and the
    /// kernel's are two clocks.
    private static let threadLoadTolerance: TimeInterval = 1

    /// The thread a window was started to resume, `codex resume <id>`, and
    /// nothing for one started any other way — `codex resume --last` and the
    /// list of `codex resume` included, which say no thread on the command line.
    private func resumedThread(of window: ProcessIdentity) -> String? {
        if let known = resumedThreads[window] { return known }
        let thread = Self.threadResumed(by: try? arguments.arguments(of: window))
        resumedThreads[window] = .some(thread)
        return thread
    }

    private static func threadResumed(by read: EphemeralArguments?) -> String? {
        read?.first == "resume" ? read?.second.flatMap { $0.hasPrefix("-") ? nil : $0 } : nil
    }

    /// A shared server leaves every tree, and what it runs for a window goes
    /// to that window.
    ///
    /// Codex's runs threads, and a command says which thread it is for. So the
    /// tree is walked down from each of its servers over the kernel's tree. A
    /// process that names a thread takes everything under it along — to the
    /// window showing that thread, or to nobody when no window does. One that
    /// names none is passed through: a shell of macOS's own hands the kernel
    /// no environment, and the command under it does. What no window claims
    /// stays with the server, in no session's tree.
    ///
    /// Claude Code's runs whole sessions, and the session's file says which it
    /// is. Nothing is walked for it: a session is a row of its own with
    /// everything under it, and the terminals and the spare the supervisor
    /// keeps stay with the supervisor.
    private func treeShape(
        sharedServers: [ProcessIdentity],
        serversOfThreads: [ProcessIdentity],
        processes: [ProcessSnapshot],
        rootByThread: [String: ProcessIdentity],
        rowByThread: [String: ProcessIdentity],
        rowFolders: [ProcessIdentity: String]
    ) -> ProcessTreeShape {
        guard !sharedServers.isEmpty else {
            threadReadings = [:]
            return .plain
        }
        var adoptions: [ProcessIdentity: ProcessIdentity] = [:]
        var readings: [ProcessIdentity: ThreadReading] = [:]
        guard !serversOfThreads.isEmpty else {
            threadReadings = [:]
            return ProcessTreeShape(detached: Set(sharedServers), adoptions: adoptions)
        }
        let kernelTree = ProcessTreeBuilder(processes: processes)
        let processByIdentity = Dictionary(
            processes.map { ($0.identity, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var visited = Set(serversOfThreads)
        var pending = serversOfThreads.flatMap(kernelTree.children(of:))
        while let identity = pending.popLast() {
            guard visited.insert(identity).inserted,
                  let process = processByIdentity[identity] else { continue }
            let program = process.resolvedExecutablePath
            let reading = threadReadings[identity].flatMap { $0.program == program ? $0 : nil }
                ?? ThreadReading(
                    program: program,
                    environment: (try? arguments.arguments(of: identity)).map(RunEnvironment.init) ?? .unread
                )
            readings[identity] = reading
            guard let thread = reading.thread else {
                pending.append(contentsOf: kernelTree.children(of: identity))
                continue
            }
            if let root = rootByThread[thread] {
                adoptions[identity] = root
            }
        }
        threadReadings = readings
        return ProcessTreeShape(
            detached: Set(sharedServers),
            adoptions: adoptions,
            threadServers: Set(serversOfThreads),
            rootByThread: rootByThread,
            rowByThread: rowByThread,
            rowFolders: rowFolders,
            environments: readings.mapValues(\.environment)
        )
    }

    private func reconcileLocked(
        processes: [ProcessSnapshot],
        events: [HookEvent],
        now: Date
    ) -> SessionDelta {
        let departed = departures
        departures = [:]
        let uniqueProcesses = Dictionary(grouping: processes, by: \.identity)
            .compactMapValues { snapshots in snapshots.count == 1 ? snapshots[0] : nil }
            .values
            .filter { $0.identity.uid == monitoredUID }
            .sorted { identitySortKey($0.identity) < identitySortKey($1.identity) }
        // For the walk up from a session with no terminal of its own. Keyed by
        // pid, because that is what a parent is named by; a pid this table
        // holds twice names nobody, so it is left out rather than guessed at.
        let processesByPID = Dictionary(grouping: processes, by: \.identity.pid)
            .compactMapValues { $0.count == 1 ? $0[0] : nil }
        var diagnostics: [AgentRecognitionDiagnostic] = []
        var sharedServers: [ProcessIdentity] = []
        var sharedServersByVendor: [AgentVendor: [ProcessIdentity]] = [:]
        // Read before any event is judged: the file says which session a
        // process is, and that is what tells one session in a directory from
        // another. For a process started under another name it is read at
        // once, because it also says whether there is a session there at all.
        var publishedByIdentity: [ProcessIdentity: AgentSessionMetadata] = [:]
        var underAnotherName: [ProcessIdentity: AgentVendor] = [:]
        var viewerTabs: [(process: ProcessSnapshot, vendor: AgentVendor, name: String)] = []
        var recognizedProcesses: [RecognizedProcess] = uniqueProcesses.compactMap {
            process -> RecognizedProcess? in
            switch recognizer.recognitionResult(process) {
            case let .recognized(vendor):
                return RecognizedProcess(
                    process: process,
                    vendor: vendor,
                    cwdBasename: process.cwd.map {
                        URL(fileURLWithPath: $0).lastPathComponent
                    } ?? ""
                )
            case .notRecognized:
                // An agent that updates itself deletes the version directory it is
                // running from, and the provider then reports the live process with
                // no path at all. Nothing about it can be proved a second time, so
                // it keeps the identity it was already proved to have. A process
                // never recognised is still not adopted: a name is not proof.
                guard process.resolvedExecutablePath == nil else { return nil }
                if let remembered = entries[process.identity]?.session {
                    if let vendor = sessionsUnderAnotherName[process.identity] {
                        underAnotherName[process.identity] = vendor
                    }
                    return RecognizedProcess(
                        process: process,
                        vendor: remembered.vendor,
                        cwdBasename: process.cwd.map {
                            URL(fileURLWithPath: $0).lastPathComponent
                        } ?? remembered.cwdBasename
                    )
                }
                return nil
            case let .indeterminate(diagnostic):
                diagnostics.append(diagnostic)
                return nil
            case let .sharedServer(vendor):
                sharedServers.append(process.identity)
                sharedServersByVendor[vendor, default: []].append(process.identity)
                return nil
            case let .viewer(vendor, subcommand):
                viewerTabs.append((process, vendor, "\(vendor.rawValue) \(subcommand)"))
                return nil
            case let .underAnotherName(vendor):
                // The vendor's own file, started as something else: a tool,
                // nearly always, and a tool keeps no session file. A session
                // Claude Code runs in the background is started the same way
                // and keeps one, so the file is asked and its word is final —
                // the same file that outvotes a reading of processor use says
                // here that there is a session to read at all.
                guard let file = metadataReader.metadata(for: process.identity, vendor: vendor) else {
                    return nil
                }
                publishedByIdentity[process.identity] = file
                underAnotherName[process.identity] = vendor
                return RecognizedProcess(
                    process: process,
                    vendor: vendor,
                    cwdBasename: process.cwd.map {
                        URL(fileURLWithPath: $0).lastPathComponent
                    } ?? ""
                )
            }
        }
        // What was found no agent is kept for the processes still running,
        // and only for them: a pid comes back as somebody else.
        recognizer.forgetNotAgents(except: Set(uniqueProcesses.map(\.identity)))
        sessionsUnderAnotherName = underAnotherName
        for recognized in recognizedProcesses
            where publishedByIdentity[recognized.process.identity] == nil {
            publishedByIdentity[recognized.process.identity] = metadataReader.metadata(
                for: recognized.process.identity,
                vendor: recognized.vendor
            )
        }
        // A window that sent its conversation to the background is a viewer
        // of the supervisor from then on, like `claude agents`: it runs no
        // conversation, and the list it goes back to with ← opens any of them.
        // So it is no row. The conversation is a row of its own process, and
        // its tab is the viewer that shows it now, by the trace the viewer
        // leaves. Until 2026-10-15 the window and the job its file named were
        // one row, the window's, for as long as both stood — and `my-a9`, a
        // window whose job was long gone, waited for the owner in the panel on
        // its own day-old word. See
        // `docs/records/2026-10-15-what-a-claude-viewer-shows-design.md`.
        struct Job: Hashable {
            let vendor: AgentVendor
            let id: String
        }
        var runningJob: [Job: [ProcessIdentity]] = [:]
        var viewerWindows: [ProcessIdentity: Job] = [:]
        for recognized in recognizedProcesses {
            let identity = recognized.process.identity
            guard let file = publishedByIdentity[identity] else { continue }
            if let id = file.jobID {
                runningJob[Job(vendor: recognized.vendor, id: id), default: []].append(identity)
            } else if let id = file.shownJobID {
                viewerWindows[identity] = Job(vendor: recognized.vendor, id: id)
            }
        }
        // A job two processes name is a guess between two, and no viewer's.
        var conversationOfJob: [String: ProcessIdentity] = [:]
        var jobsNamed: [String: [String]] = [:]
        for (job, running) in runningJob where job.vendor == .claude && running.count == 1 {
            conversationOfJob[job.id] = running[0]
            if let name = publishedByIdentity[running[0]]?.name {
                jobsNamed[name, default: []].append(job.id)
            }
        }
        let shownConversations = tabsOfShownConversations(
            conversationOfJob: conversationOfJob,
            jobsNamed: jobsNamed,
            processesByPID: processesByPID
        )
        let tabOfConversation = shownConversations.tabs
        for recognized in recognizedProcesses where viewerWindows[recognized.process.identity] != nil {
            viewerTabs.append((recognized.process, recognized.vendor, "\(recognized.vendor.rawValue) agents"))
        }
        // Only a tab of this Mac: a viewer over SSH is the owner's iPhone,
        // and no window here shows it.
        var logins: [ProcessIdentity: ClaudeLogin] = [:]
        defer { viewerLogins = logins }
        let viewerRows = viewerTabs.compactMap { viewer -> TrackedViewer? in
            let identity = viewer.process.identity
            guard !shownConversations.telling.contains(identity),
                  let tty = viewer.process.tty, let cwd = viewer.process.cwd,
                  !Self.isReachedOverSSH(viewer.process, among: processesByPID) else { return nil }
            let login = viewer.vendor != .claude ? .unnamed : viewerLogins[identity] ?? {
                (try? arguments.arguments(of: identity))?.login ?? .unnamed
            }()
            logins[identity] = login
            return TrackedViewer(
                id: "viewer-\(viewer.vendor.rawValue)-\(identity.uid)-\(identity.pid)-\(identity.startTime)",
                vendor: viewer.vendor,
                rootIdentity: identity,
                name: viewer.name,
                tty: tty,
                ttyLeader: viewer.process.ttyLeader,
                cwd: cwd,
                inConversation: shownConversations.traced.contains(identity),
                stopped: viewer.process.stopped,
                login: login
            )
        }
        .sorted { identitySortKey($0.rootIdentity) < identitySortKey($1.rootIdentity) }
        var supervised = SupervisedTerminals()
        for recognized in recognizedProcesses {
            let identity = recognized.process.identity
            guard publishedByIdentity[identity]?.jobID != nil,
                  let tty = recognized.process.tty else { continue }
            supervised.held.insert(tty)
            if let shown = tabOfConversation[identity] {
                supervised.windows[tty] = shown
            }
        }
        var ended: [TrackedAgentSession] = []
        // The row a background session had on its own ends at once, and not
        // after the two scans a vanished process is given: the process has
        // not vanished, and for as long as the row stood it would name a
        // session that another row may name now — an identifier two processes
        // name is no proof of either.
        func endRow(of session: ProcessIdentity) {
            guard let entry = entries.removeValue(forKey: session),
                  entry.hookBinding?.reportedState != .ended else { return }
            ended.append(TrackedAgentSession(
                id: entry.session.id,
                agentSessionID: entry.session.agentSessionID,
                vendor: entry.session.vendor,
                rootIdentity: session,
                state: .ended,
                stateSource: .process,
                cwdBasename: entry.session.cwdBasename,
                lastSeenAt: entry.session.lastSeenAt,
                lastHookEventAt: entry.session.lastHookEventAt
            ))
        }
        // A window that became a viewer leaves its row at once: the
        // conversation's own row names the session the window named, and an
        // identifier two rows name reaches neither.
        for window in viewerWindows.keys {
            publishedByIdentity.removeValue(forKey: window)
            endRow(of: window)
        }
        // A background session no window shows is a row whatever it is doing,
        // the way `claude agents` lists it: the owner's word of 2026-10-15,
        // «показывай в панели всех агентов (--all)». At rest it is a row that
        // waits for him and that he has seen, like any session standing at
        // its prompt. From 2026-10-11 to then a rest he had been shown was no
        // row at all — the `enarche` he had just closed stood in the panel
        // waiting for him, unseen, with no terminal to go to — and a
        // conversation he could reach from `claude agents` was missing from
        // the panel.
        //
        // What nobody saw is still told three ways. A row that is waiting and
        // not marked seen stays unseen until it is. A rest he was shown — in a
        // window, or by that row — is not news, and neither is the rest a
        // session was in when the helper first looked: a helper that comes up
        // must not call him to every conversation that was resting before it.
        // And a rest with another time than the one it was left quiet in is a
        // turn that began and ended between two scans, which nobody saw.
        //
        // A session a viewer shows is not quiet: it is a session in a tab like
        // any other, and its rest calls him unless he is there. One a viewer
        // stopped showing was left by him — he was in that tab to switch it —
        // and the rest it was left in is a rest he saw.
        let shownNow = Set(tabOfConversation.keys)
        let leftByAViewer = conversationsShown.subtracting(shownNow)
        conversationsShown = shownNow
        var quietRests: [ProcessIdentity: Date?] = [:]
        var restsNobodySaw = Set<ProcessIdentity>()
        var restsLeftShown = Set<ProcessIdentity>()
        for running in runningJob.values {
            for session in running where !shownNow.contains(session) {
                guard let said = publishedByIdentity[session],
                      said.reportedState == .waitingInput, !said.asksForAnAnswer else { continue }
                let left = restsLeftQuiet[session]
                if let row = entries[session]?.session {
                    guard row.state == .waitingInput else { continue }
                    if leftByAViewer.contains(session) {
                        restsLeftShown.insert(session)
                    } else {
                        guard row.attention == .seen else { continue }
                        if let left, left != said.stateReportedAt {
                            restsNobodySaw.insert(session)
                            continue
                        }
                    }
                } else if let left, left != said.stateReportedAt {
                    continue
                } else if let word = said.sessionID.flatMap({ waits[Self.waitKey(.claude, $0)]?.word }),
                          word.stands, !word.seen {
                    // The book knows of this rest what a first look cannot:
                    // the session waits, and the owner has not seen it.
                    restsNobodySaw.insert(session)
                    continue
                } else if let kept = recalled[Self.rowID(vendor: .claude, identity: session)],
                          let before = kept.fileSaidAt,
                          before != said.stateReportedAt.map(ExactMoment.init) || kept.onItsOwn == true
                          || (kept.waitingSince != nil && kept.attention == .unseen) {
                    // So do the episodes: it called before the restart, or a
                    // turn went by while no helper ran, or what was to wake it
                    // may be gone.
                    restsNobodySaw.insert(session)
                    continue
                }
                quietRests.updateValue(said.stateReportedAt, forKey: session)
            }
        }
        restsLeftQuiet = quietRests
        let quiet = Set(quietRests.keys)
        recognizedProcesses.removeAll { viewerWindows[$0.process.identity] != nil }
        let recognitionCounts = Dictionary(grouping: recognizedProcesses) {
            recognitionKey(vendor: $0.vendor, cwdBasename: $0.cwdBasename)
        }.mapValues(\.count)
        // For the walk up from a session to the session that started it. Every
        // recognised process is the root of one, and its identifier is a
        // function of the process, so the table can be laid out before a single
        // session is built.
        let sessionsByPID = Dictionary(
            recognizedProcesses.map {
                (
                    $0.process.identity.pid,
                    (
                        id: stableSessionID(vendor: $0.vendor, identity: $0.process.identity),
                        vendor: $0.vendor
                    )
                )
            },
            uniquingKeysWith: { first, _ in first }
        )
        let threadRows = publishThreadsOfWindows(
            recognizedProcesses,
            servers: sharedServersByVendor,
            events: events,
            now: now,
            into: &publishedByIdentity
        )
        // A thread no window shows is a row like a process that holds it: it
        // names the thread, and its events are its own. It takes over from
        // the row that showed the thread before — its binding, and the
        // episode the owner was in — so a window closing on a rest he saw
        // leaves a rest he saw, and the window's row lets go of the thread.
        // Born from nothing, it takes no event by the directory: it has no
        // directory of its own to be guessed by.
        var threadOfRow: [ProcessIdentity: LoadedAgentThread] = [:]
        var inheritedEntries: [ProcessIdentity: Entry] = [:]
        let rowThreadIDs = Set(threadRows.map(\.thread.id))
        let liveNow = Set(recognizedProcesses.map(\.process.identity))
        for row in threadRows {
            threadOfRow[row.identity] = row.thread
            publishedByIdentity[row.identity] = AgentSessionMetadata(
                name: row.thread.name,
                reportedState: nil,
                sessionIDs: [row.thread.id],
                sessionsKeptElsewhere: true
            )
            recognizedProcesses.append(RecognizedProcess(
                process: ProcessSnapshot(
                    identity: row.identity,
                    parentPID: 0,
                    resolvedExecutablePath: nil,
                    cwd: row.thread.cwd,
                    cpuPercent: MachineCPUShare(percent: 0),
                    residentBytes: 0,
                    basename: row.vendor.rawValue
                ),
                vendor: row.vendor,
                cwdBasename: row.thread.cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
            ))
            guard entries[row.identity] == nil,
                  let (shower, entry) = entries
                      .filter({
                          $0.key != row.identity && $0.value.session.agentSessionID == row.thread.id
                              && $0.value.hookBinding?.reportedState != .ended
                      })
                      .min(by: { identitySortKey($0.key) < identitySortKey($1.key) }) else { continue }
            inheritedEntries[row.identity] = entry
            entries[shower]?.hookBinding = nil
            if !liveNow.contains(shower), entry.session.state.isWaitingForOwner {
                restsLeftShown.insert(row.identity)
            }
        }
        // The other way round: a thread its window came back to is the
        // window's row again, with the episode the thread's own row was in,
        // and that row ends at once — an identifier two rows name reaches
        // neither (task 450). After the rows above, which take the binding of
        // the thread the window left for it.
        var takenBack: [ProcessIdentity: Entry] = [:]
        for back in rowsTakenBack {
            takenBack[back.window] = entries[back.row] ?? takenBack[back.window]
            endRow(of: back.row)
        }
        // Which sessions every process the tracker knows says it is — the ones
        // here now and the ones this scan missed. An identifier is proof of a
        // process only while no other process names it too.
        var knownSessionIDs = entries.mapValues(\.knownSessionIDs)
        for (identity, published) in publishedByIdentity where !published.sessionIDs.isEmpty {
            knownSessionIDs[identity] = published.sessionIDs
        }
        // A quiet conversation answers for no identifier while it rests: a
        // window that resumed the same session is the only one that names it.
        // It still takes the events of its own session when no other process
        // names it, by what it publishes about itself.
        for session in quiet {
            knownSessionIDs[session] = []
        }
        // A thread with a row of its own is that row's alone, whatever the
        // window that showed it last said.
        for (identity, ids) in knownSessionIDs where threadOfRow[identity] == nil {
            knownSessionIDs[identity] = ids.filter { !rowThreadIDs.contains($0) }
        }
        let namingCounts = knownSessionIDs.values.reduce(into: [String: Int]()) { counts, ids in
            for id in Set(ids) { counts[id, default: 0] += 1 }
        }
        // Which process shows each thread: the ones it holds, and the one its
        // events were bound to by the last cycle — a window onto the shared
        // server holds none. A thread two processes claim is nobody's to take.
        var rootsByThread: [String: Set<ProcessIdentity>] = [:]
        // Not a thread's own row: it is no process, and nothing runs under it.
        for recognized in recognizedProcesses where threadOfRow[recognized.process.identity] == nil {
            let identity = recognized.process.identity
            var threads = Set(knownSessionIDs[identity] ?? [])
            if let entry = entries[identity], entry.hookBinding?.reportedState != .ended,
               let bound = entry.session.agentSessionID {
                threads.insert(bound)
            }
            for thread in threads.subtracting(rowThreadIDs) {
                rootsByThread[thread, default: []].insert(identity)
            }
        }
        let treeShape = treeShape(
            sharedServers: sharedServers,
            // Only codex's server runs threads a command names in its
            // environment; nothing under Claude Code's supervisor is asked.
            serversOfThreads: sharedServersByVendor[.codex] ?? [],
            processes: processes,
            rootByThread: rootsByThread.compactMapValues { $0.count == 1 ? $0.first : nil },
            rowByThread: Dictionary(
                threadOfRow.map { ($0.value.id, $0.key) },
                uniquingKeysWith: { first, _ in first }
            ),
            rowFolders: threadOfRow.compactMapValues(\.cwd)
        )
        let treeBuilder = ProcessTreeBuilder(processes: processes, shape: treeShape)

        var discoveredIdentities = Set<ProcessIdentity>()
        var started: [TrackedAgentSession] = []
        var updated: [TrackedAgentSession] = []

        for recognized in recognizedProcesses {
            let process = recognized.process
            let vendor = recognized.vendor
            let cwdBasename = recognized.cwdBasename
            discoveredIdentities.insert(process.identity)
            let isThreadRow = threadOfRow[process.identity] != nil
            let mayBindNewSession = !isThreadRow && recognitionCounts[
                recognitionKey(vendor: vendor, cwdBasename: cwdBasename)
            ] == 1
            let aggregateCPU = treeBuilder.aggregate(root: process.identity)?.totalCPUPercent
                ?? process.cpuPercent
            let inferredState: AgentSessionState = aggregateCPU.isFinite
                && aggregateCPU > activeCPUThreshold ? .activeInferred : .idleInferred
            let inherited = inheritedEntries[process.identity]
            let previousEntry = takenBack[process.identity] ?? entries[process.identity] ?? inherited
            let published = publishedByIdentity[process.identity]
            let ownSessionIDs = knownSessionIDs[process.identity] ?? []
            let sessionsKeptElsewhere = published?.sessionsKeptElsewhere
                ?? previousEntry?.sessionsKeptElsewhere ?? false
            let transition = applyReportedTransitions(
                to: previousEntry?.hookBinding,
                vendor: vendor,
                cwdBasename: cwdBasename,
                rootIdentity: process.identity,
                events: (deferredHookEvents[process.identity] ?? []) + events,
                now: now,
                mayBindNewSession: mayBindNewSession,
                publishedSessionIDs: published?.sessionIDs ?? [],
                sessionsNamedElsewhere: Set(namingCounts.compactMap { id, count in
                    count > (ownSessionIDs.contains(id) ? 1 : 0) ? id : nil
                }),
                sessionsKeptElsewhere: sessionsKeptElsewhere
            )
            let hookBinding = transition.binding

            if let endedBinding = transition.acceptedEnd {
                ended.append(TrackedAgentSession(
                    // The row that ends is the row that was on the screen, so it
                    // ends under the name it had there. Its own name goes beside
                    // it, which is what stitches a resumed session to this one.
                    id: stableSessionID(vendor: vendor, identity: process.identity),
                    agentSessionID: endedBinding.sessionID,
                    vendor: vendor,
                    rootIdentity: process.identity,
                    state: .ended,
                    stateSource: .hook,
                    cwdBasename: cwdBasename,
                    lastSeenAt: now,
                    lastHookEventAt: endedBinding.lastAcceptedAt
                ))
            }

            let heardState = hookBinding.flatMap { binding in
                isCurrent(
                    binding: binding,
                    previous: previousEntry?.session,
                    heldByTheJob: previousEntry?.stopHeldByTheJob == true,
                    now: now
                ) && binding.reportedState != .ended
                    ? binding.reportedState
                    : nil
            }
            // The agent's own session file is its word about itself: better
            // than a reading of processor use, worse than an event that arrived
            // with a time on it. Read above, because it also says which session
            // this process is.
            let previous = previousEntry?.session
            // What the helper before this one kept of the row, for the first
            // cycle that shows it; its episodes only while the agent's file
            // says what it said then (`KeptEpisode`).
            let kept = recalled.removeValue(forKey: stableSessionID(vendor: vendor, identity: process.identity))
                .flatMap { previousEntry == nil ? $0 : nil }
            let keptEpisode = kept.flatMap { kept in
                kept.fileSaidAt != nil && kept.fileSaidAt == published?.stateReportedAt.map(ExactMoment.init)
                    ? kept : nil
            }
            // The stop the helper before this one heard, for a job that has said
            // nothing since: no file repeats it, and without it the job's word
            // is not read. The next hook takes its place.
            let recalledStop: Date? = hookBinding != nil ? nil : previousEntry?.stopOfTheJob
                ?? keptEpisode.flatMap { kept in
                    kept.jobSaidAt != nil && published?.jobID.flatMap(jobs.job(id:))?.updatedAt
                        .map(ExactMoment.init) == kept.jobSaidAt ? kept.stoppedAt?.date : nil
                }
            let currentReportedState = heardState ?? (recalledStop != nil ? .waitingInput : nil)
            let stopSaidAt = hookBinding?.saidAt ?? recalledStop
            // A stop the agent itself followed with «busy» or «shell» is a turn
            // ended to wait on a background job, not on the owner — the same
            // shape as a stop with subagents out, told apart by the time on the
            // agent's own word rather than by an event, because no event says
            // it. Only the word written after the stop counts: the one before it
            // is the turn that just ended, and the file says `idle` a moment
            // later. Which of the two words it is decides what the row then says
            // — the agent went back to work, or a job is holding the session —
            // and that is the file's to say, not this rule's.
            let jobBehindTheStop: Bool = {
                guard currentReportedState == .waitingInput,
                      let word = published?.reportedState,
                      word == .working || word == .backgroundJob,
                      let wordAt = published?.stateReportedAt,
                      let stopAt = stopSaidAt else { return false }
                return wordAt >= stopAt.addingTimeInterval(-Self.stopWriteTolerance)
            }()
            // The same word from the job's own file, for a background job of
            // Claude Code 2.1.304, whose session file is not written again once
            // the job runs: `kj` on 2026-10-20 ended a turn with a subagent and
            // five shells out, its session file last said `busy` 1 h 40 min
            // before, and its job file said `working` as the stop came in. The
            // job writes `blocked` for the owner's move and `done` for none.
            //
            // Unless the job says it has nothing out: the owner's own session
            // `saqlume` of 2.1.316 on 2026-11-01 ended its turn at 16:58:50,
            // and its job's last word was `working` with no kinds and no tasks
            // — the turn's own summary, which had begun with «Гоняю всю
            // панель». The row said «Фоновая задача» for the ten minutes until
            // he asked why: «почему у твоей сессии сейчас значок в панели -
            // работа в фоне?». A job that names no work is waiting on no work.
            //
            // And `blocked` with work it names out (task 434): the turn ended
            // on a question to the owner while a subagent or a shell goes on.
            // `saqlume#422` on 2026-12-21 asked «Какой из ответов записать
            // в планку?» with a subagent out, and its row said «ждёт ввода»
            // over the work: «в saqlume#422 выполняется фоновая задача, но
            // статус - ожидает ввода». Both are so, and the row says both:
            // the work, and the question calls beside it as a question codex
            // asks mid-turn does (task 403). Its moment is the stop's — a
            // stop the hooks read with subagents out is one too — and its
            // words the job's own line.
            //
            // Under `shell` too: Claude Code 2.1.358 writes it into the
            // session's file after the stop, and the job's `blocked` was not
            // read behind it (task 529). Not under `busy`: the agent works.
            let jobAfterTheStop: (
                state: AgentSessionState, question: OpenQuestion?, stop: Date, saidAt: Date
            )? = {
                let heldByAShell = jobBehindTheStop && published?.reportedState == .backgroundJob
                guard !jobBehindTheStop || heldByAShell, let id = published?.jobID, let job = jobs.job(id: id),
                      let wordAt = job.updatedAt else { return nil }
                func written(after stop: Date?) -> Bool {
                    stop.map { wordAt >= $0.addingTimeInterval(-Self.stopWriteTolerance) } ?? false
                }
                let shown: AgentSessionState = !heldByAShell && !job.inFlight.isEmpty
                    && job.inFlight.allSatisfy { $0 == "local_agent" } ? .runningSubagents : .backgroundJob
                switch job.state {
                case "working":
                    guard !heldByAShell, currentReportedState == .waitingInput, !job.nothingOut,
                          let stop = stopSaidAt, written(after: stop) else { return nil }
                    return (shown, nil, stop, wordAt)
                case "blocked":
                    let stop: Date? = switch currentReportedState {
                    case .waitingInput: written(after: stopSaidAt) ? hookBinding?.waitingSince ?? stopSaidAt : nil
                    case .runningSubagents: hookBinding?.subagentStopAt.flatMap { written(after: $0) ? $0 : nil }
                    default: nil
                    }
                    guard job.workOut, let stop else { return nil }
                    return (shown, (at: stop, words: job.detail), stop, wordAt)
                default:
                    return nil
                }
            }()
            // The mirror of it, for the stop that never arrived. An event can
            // be lost — the hook writes into a socket with a tenth of a second
            // to spare and says nothing when it fails — and then the newest
            // word the tracker holds is the work that came before the stop. The
            // owner met it: thirteen events of one session, four tool calls and
            // the stop closing the turn, never arrived, and the row said
            // «Работает» for the whole ten minutes of freshness while the
            // agent's own file had said `idle` seventeen milliseconds after the
            // stop hook ran. The banner asking him to come was nine minutes
            // late.
            //
            // Only a word of **work** can be unseated this way, and that is the
            // line this stops at. The file has no word for «the agent is asking
            // permission» — it writes `waiting` — so believing it over a
            // question would put out the one mark that says he has been asked
            // something. That is why the comparison was left undone when it was
            // last considered; the narrow half of it is safe and is here.
            let stopBehindTheWork: Bool = {
                guard let reported = currentReportedState, reported.isWorking,
                      let word = published?.reportedState, !word.isWorking,
                      let wordAt = published?.stateReportedAt,
                      let workAt = hookBinding?.saidAt else { return false }
                return wordAt > workAt
            }()
            // The other half, for a question: `waiting` is the file's word for
            // it, so any other word written after the question was asked is
            // the question gone. Claude Code sends no event when the owner
            // presses Esc on one, and the row said «ждёт разрешения» over a
            // session that waited on nothing of the kind: «пикер ушёл, но
            // состояние осталось "ждёт разрешения"» (2026-12-02). Measured
            // that evening: `waiting` under the picker, `shell` the moment of
            // Esc, a background job being out. A word within the tolerance of
            // the question is its own start, not its end.
            //
            // A question left this way ends the turn on the owner's move:
            // Claude Code asks him «What should Claude do instead?» whatever
            // job is out, so `shell` here is waiting for him, not a job the
            // agent waits on — the row said «Фоновая задача» after his Esc,
            // «но это тоже не дело» (2026-12-03). Only `busy` is the agent at
            // work: a prompt he approved in the terminal, a job's report.
            let questionLeft: Bool = {
                guard currentReportedState == .waitingPermission,
                      let published, published.reportedState != nil, !published.asksForAnAnswer,
                      let wordAt = published.stateReportedAt,
                      let askedAt = hookBinding?.saidAt else { return false }
                return wordAt > askedAt.addingTimeInterval(Self.stopWriteTolerance)
            }()
            var state: AgentSessionState
            var stateSource: SessionStateSource
            if let currentReportedState, !jobBehindTheStop, jobAfterTheStop == nil, !stopBehindTheWork,
               !questionLeft {
                state = currentReportedState
                stateSource = .hook
            } else if let jobAfterTheStop {
                state = jobAfterTheStop.state
                stateSource = .agentFile
            } else if questionLeft, let word = published?.reportedState {
                state = word == .backgroundJob ? .waitingInput : word
                stateSource = .agentFile
            } else if let word = published?.reportedState {
                state = word
                stateSource = .agentFile
            } else {
                state = inferredState
                stateSource = .process
            }
            // The session's own word of what it waits for (task 529), the
            // conversation on its screen alone: a window on a thread nothing
            // names yet has none.
            let heardWait: HeardWait? = published?.showsUnknownThread == true ? nil
                : (hookBinding?.sessionID ?? published?.sessionID ?? previous?.agentSessionID).flatMap {
                    waits[Self.waitKey(vendor, $0)]
                }
            let standingWait = heardWait.flatMap { $0.word.stands ? $0 : nil }
            // A process that only looks idle, whose word stands: the stop the
            // helper was restarted after, which codex's files do not tell.
            if state == .idleInferred, standingWait != nil {
                state = .waitingInput
                stateSource = .agentFile
            }
            // Keep codex's short permission requests in the previous state for
            // every consumer, not just for notifications: codex runs the
            // `PermissionRequest` hooks before its automatic reviewer
            // (`approvals_reviewer = "auto_review"`, `request_approval_with_
            // user_prompt` in `codex-rs/core/src/tools/approvals.rs`), and the
            // reviewer approves most of them in seconds with nobody asked —
            // 142 of 148 escalations in a month of the owner's codex sessions
            // ended inside ten seconds, measured 2026-12-03. Every other wait
            // is shown at the next cycle: a question of Claude Code's comes only
            // before a dialog, and a stop the guard sends back is taken back by
            // the guard (`HookEvent.stopSentBack`). The owner's word of
            // 2026-12-03: «убери везде, кроме разрешений codex, и почини
            // возврат хода сторожем». A new session already waiting has no
            // work to preserve. Hook times are usable only after the last
            // observation: an old stop overridden by the agent file cannot
            // backdate a new wait.
            //
            // A stop of an agent the guard stands by is held for a second from
            // its own moment, and no longer: the guard's word that sends the
            // turn back comes within it, and a cycle that fell between the two
            // would show the owner a wait — and ring him — for a turn that goes
            // on. A cycle comes every five seconds, so one stop in five waits
            // for the next. Found by the codex review of 2026-12-03.
            //
            // A wait the owner answered within this batch is over, and what
            // follows it is a wait of its own: a codex request after the
            // owner's prompt waits its ten seconds as after work, and is shown
            // as work while it does. Found by the same review.
            //
            // An answer is a word of work said once the wait it answers had
            // begun — the one shown, a wait still held, or one the batch
            // itself began (`answers(to:hooksKnewIt:in:)`). Work said before
            // it and delivered after it is no answer: Claude Code's file can
            // ask a moment after work still on its way. A wait the file shows
            // began when the file said it, by the file's own clock: the
            // hooks of that question come after it, and the cycle that showed
            // it first is later still. A new wait is the hooks' word, or the
            // file's when it was written after the work (`stopBehindTheWork`):
            // the file asks before the hook does, and the second of two
            // questions read there first kept the first's episode, its seen
            // mark and its silence (the third and fourth codex reviews of
            // 2026-12-03).
            var pendingWaitingSince: Date?
            var confirmedWaitingSince: Date?
            var heldForTheGuard = false
            // A job's `shell` after Esc is a wait as well, and the file said
            // it then: the prompt he is given began with his own key (the
            // sixth codex review of 2026-12-03).
            let fileWaitSaidAt: Date? = published?.reportedState?.isWaitingForOwner == true
                || published?.asksForAnAnswer == true
                || (questionLeft && jobAfterTheStop == nil && published?.reportedState == .backgroundJob)
                ? published?.stateReportedAt
                : nil
            let shownSince: Date? = previous?.state.isWaitingForOwner == true
                ? (previous?.stateSource == .agentFile
                    ? previousEntry?.fileWaitSaidAt
                    : previousEntry?.hookBinding.flatMap { $0.reportedState.isWaitingForOwner ? $0.waitingSince : nil })
                    ?? previous?.waitingSince
                : nil
            let found: OpenWait? = shownSince.map { OpenWait(since: $0, origin: .shown) }
                ?? previousEntry?.pendingWaitingSince.map {
                    OpenWait(since: $0, origin: previousEntry?.heldForTheGuard == true ? .heldForTheGuard : .held)
                }
            // The hooks said the file's wait if the wait they say began with
            // it or after: the file asks first. A wait of theirs from before
            // is an older question — one left by Esc, say, its binding stale
            // since (the fifth codex review of 2026-12-03).
            let hooksSaidTheFilesWait = previousEntry?.hookBinding.flatMap { binding in
                binding.reportedState.isWaitingForOwner ? binding.waitingSince : nil
            }.map { said in shownSince.map { said >= $0 } ?? true } ?? false
            let reply = Self.answers(
                to: found,
                hooksKnewIt: previous?.stateSource != .agentFile || hooksSaidTheFilesWait,
                in: transition.beats
            )
            let interrupted = reply.broken
            let answeredAt = reply.answers.last
            // An answer only the file told: he allowed the tool in the
            // terminal, the file said so, and the tool's hooks come at its
            // end. The file's moment is the answer's, for a silence given
            // after it is one given at work (the sixth codex review of
            // 2026-12-03).
            let fileAnsweredAt: Date? = stateSource == .agentFile && state.isWorking
                && published?.reportedState == state && previous?.state.isWaitingForOwner == true
                ? published?.stateReportedAt.flatMap { said in
                    shownSince.map { said > $0 } ?? true ? min(said, now) : nil
                }
                : nil
            // The wait shown was answered — not merely one before it, which
            // the file's question may follow within the batch.
            let waitBeganAgain = (stateSource == .hook || stopBehindTheWork) && reply.broken
                && previous?.state.isWaitingForOwner == true
            if state.isWaitingForOwner, let previous,
               !previous.state.isWaitingForOwner || waitBeganAgain, previous.state != .ended,
               previousEntry?.hookBinding?.reportedState != .ended,
               transition.acceptedEnd == nil {
                // A hook's moment older than the last cycle is a wait the
                // binding held while that cycle showed something else, and it
                // begins now. Unless the binding began it in this very batch:
                // said before the cycle and delivered after it, it keeps its
                // moment, and a codex request its ten seconds from it (the
                // second codex review of 2026-12-03).
                let hookStart = stateSource == .hook ? hookBinding?.waitingSince ?? recalledStop : nil
                let saidInThisBatch = hookBinding?.waitingSince != previousEntry?.hookBinding?.waitingSince
                // So does a stop the job held with a question: the wait after
                // the work is the question's, and begins with it (task 434).
                // A stop under `working`, or one the session file overrode,
                // has no question and begins now.
                let questionsStop = hookStart != nil && hookStart == previousEntry?.questionAtTheStopSince
                let began = hookStart.flatMap {
                    $0 > previous.lastSeenAt || saidInThisBatch || questionsStop ? $0 : nil
                } ?? now
                let pending = interrupted ? nil : previousEntry?.pendingWaitingSince
                let since = pending ?? began
                let byTheGuard = vendor != .agy && state == .waitingInput && stateSource == .hook
                let heldUntil: Date? = if vendor == .codex, state == .waitingPermission {
                    since.addingTimeInterval(Self.waitingConfirmationDelay)
                } else if byTheGuard {
                    hookBinding?.stopAt?.addingTimeInterval(Self.sentBackPairing)
                } else {
                    nil
                }
                if let heldUntil, now < heldUntil {
                    pendingWaitingSince = since
                    heldForTheGuard = byTheGuard
                    if waitBeganAgain {
                        state = .working
                        stateSource = .hook
                    } else {
                        state = previous.state
                        stateSource = previous.stateSource
                    }
                } else {
                    confirmedWaitingSince = since
                }
            }
            // The word is read while the row rests: not at work, nor at a
            // question of permission or a picker, nor after a turn an error
            // ended, nor beside a question codex asked mid-turn.
            let codexAsks = vendor == .codex
                && openQuestions[stableSessionID(vendor: vendor, identity: process.identity)]?.isEmpty == false
            let restsOnTheWord = [.waitingInput, .backgroundJob, .runningSubagents].contains(state)
                && published?.asksForAnAnswer != true && !codexAsks
                && !(hookBinding?.reportedState == .waitingInput && hookBinding?.failure != nil)
            let readWait = restsOnTheWord ? standingWait : nil
            let ownersWait = readWait.flatMap { $0.word.whom != .own ? $0.word : nil }
            // Its own work calls nobody while something is there to wake the
            // session; with nothing left it is as if it said no word.
            let ownWait: HeardWait? = readWait.flatMap { heard in
                guard heard.word.whom == .own else { return nil }
                // A `Stop` another hook sends back leaves the session's file
                // as it was before it: for that while the tasks the `Stop`
                // named are the word of the work.
                let namedByTheStop = heard.tasksOut && hookBinding?.reportedState == .waitingInput
                    && (hookBinding?.saidAt).map { stop in
                        now < stop.addingTimeInterval(Self.tasksOfTheStopPatience)
                            && published?.stateReportedAt.map { $0 >= stop } != true
                    } ?? false
                let wakes = state != .waitingInput || heard.hasWaker || namedByTheStop
                    || heard.timersOf.map { $0 == HookEvent.Process(process.identity) } ?? false
                return wakes ? heard : nil
            }
            let overdue = ownWait?.until.map { now >= $0 } ?? false
            // Nothing is left to wake a session that rested on its own work:
            // the call begins now, whatever he saw while it was quiet.
            let quietEnded = previous?.waiting?.isOwn == true && previous?.waiting?.carried != true
                && previous?.state == .waitingInput && state == .waitingInput && ownWait == nil && ownersWait == nil
                && !waitBeganAgain
                || kept?.onItsOwn == true && state == .waitingInput && ownWait == nil && ownersWait == nil
            let questionAtTheStop: OpenQuestion? = if ownWait != nil {
                nil
            } else if let ownersWait, let since = ownersWait.since, state != .waitingInput {
                (at: since.date, words: ownersWait.what)
            } else {
                jobAfterTheStop?.question
            }
            // An episode of waiting begins when the state first waits and runs
            // until it stops waiting; a tick in between changes nothing about it.
            // It begins at the event's own time when a hook said so — the tick is
            // up to five seconds late — and at the tick otherwise.
            //
            // Except for a background session no window shows, whose rest
            // moved under a row he had seen: a turn went by between two
            // scans, and its end is a new episode. A rest of such a session
            // begins when its file says it did, not when the helper read it.
            let restIsShown = quiet.contains(process.identity)
            let restNobodySaw = restsNobodySaw.contains(process.identity)
            let restBegan = restIsShown || restNobodySaw
                ? published?.stateReportedAt.map { min($0, now) }
                : nil
            //
            // A wait the session named goes by its own beginning, over a
            // silent turn and a restart alike: one name, one call. A wait
            // shown since before that beginning was another.
            let namedSince = state == .waitingInput ? (ownersWait ?? ownWait?.word)?.since?.date : nil
            let isTheNamedWait = namedSince.map { named in
                previous?.waitingSince.map { $0 >= named.addingTimeInterval(-1) } ?? false
            } ?? true
            let episodeContinues = previous?.waitingSince != nil && state.isWaitingForOwner
                && !restNobodySaw && !waitBeganAgain && !quietEnded && isTheNamedWait
            let keptWait = state.isWaitingForOwner && namedSince == nil && keptEpisode?.waitingSince != nil
                ? keptEpisode : nil
            let waitingSince: Date? = switch (state.isWaitingForOwner, episodeContinues) {
            case (false, _): nil
            case (true, _) where namedSince != nil: namedSince
            case (true, _) where keptWait != nil: keptWait?.waitingSince?.date
            case (true, false) where quietEnded: now
            case (true, true): previous?.waitingSince
            case (true, false): restBegan ?? confirmedWaitingSince
                ?? (stateSource == .hook ? hookBinding?.waitingSince ?? now : now)
            }
            // Work is an episode by the same rule, with the same beginning: it
            // starts when the state first works — on its own or through
            // subagents — and a subagent going out or coming back does not start
            // it over. The event's own time when a hook said so; the tick when
            // the agent's own file did, because the file's word carries no time
            // the tracker trusts for this. Work after a wait the owner answered
            // began with his answer, though the hooks said more after it: the
            // agent may already ask again, and the row says «Работает» over a
            // request still held (the fourth codex review of 2026-12-03).
            let workResumedAt = state.isWorking && previous?.state.isWaitingForOwner == true ? answeredAt : nil
            let workContinues = previous?.workingSince != nil && state.isWorking
            let workingSince: Date? = switch (state.isWorking, workContinues) {
            case (false, _): nil
            case (true, true): previous?.workingSince
            case (true, false): stateSource == .hook ? workResumedAt ?? hookBinding?.saidAt ?? now : now
            }
            let tty = supervised.tab(of: process.tty)
            let otherTabs = tabOfConversation[process.identity]?.otherTabs ?? []
            let ownerIsHere = ownerTTY.map { $0 == tty || otherTabs.contains($0) } ?? false
            let leavings = departed.merging(previousEntry?.departuresWhileMissed ?? [:], uniquingKeysWith: max)
            let lastVisit = ([previousEntry?.ownerWasHereAt] + leavings.compactMap { terminal, moment in
                terminal == tty || otherTabs.contains(terminal) ? moment : nil
            }).compactMap { $0 }.max()
            // The third episode: the turn is over and a job the agent started
            // holds the session. It begins the way the work episode does and is
            // carried on the same way — except while the owner is sitting in
            // that very terminal, where it keeps starting over. What is counted
            // is how long he has been away from a session nobody is driving, not
            // how long the job has been there, and coming to it is what he asked
            // to start the count again.
            let holdsJob = state == .backgroundJob
            let backgroundContinues = previous?.backgroundSince != nil && holdsJob
            let backgroundSince: Date? = switch (holdsJob, backgroundContinues) {
            case (false, _): nil
            case (true, true): ownerIsHere ? now : previous?.backgroundSince
            case (true, false): ownerIsHere ? now : keptEpisode?.backgroundSince?.date ?? now
            }
            // A job that has held past the patience asks for him too. Before
            // that it asks for nothing: a build of his own is back long before
            // half an hour, and a row that lit up for every background command
            // would be a light he learns to ignore. Once it asks, the row keeps
            // the answer it already has, and walking into its terminal answers
            // it: seen stays seen until the job lets the session go. The owner's
            // word of 2026-10-28: «пусть больше не зовёт через 10 минут».
            //
            // Not while the job's question calls: one call to a row, and the
            // question's — a job asks nothing of him he has not been asked
            // already, and one he has seen does not call again (task 434).
            let jobCalls = holdsJob && questionAtTheStop == nil && ownWait == nil
            let jobAsksForHim = jobCalls && backgroundSince.map {
                now.timeIntervalSince($0) >= backgroundJobPatience
            } ?? false
            // The job's own age, on its own clock. His coming restarts the one
            // above and leaves this one alone, because the two answer different
            // questions — «how long has he been away from it» and «how long has
            // it been held» — and the call he asked for is about the second.
            let jobHeldContinues = previous?.jobHeldSince != nil && jobCalls
            let jobHeldSince: Date? = switch (jobCalls, jobHeldContinues) {
            case (false, _): nil
            case (true, true): previous?.jobHeldSince
            case (true, false): keptEpisode?.jobHeldSince?.date ?? now
            }
            let jobAsksOutLoud = jobHeldSince.map {
                now.timeIntervalSince($0) >= backgroundJobCallPatience
            } ?? false
            // The state's own clock: carried while the state stays, begun again
            // when it moves — and when a wait began again within the batch,
            // though it is the same wait as before: the window tells a
            // question by it when the agent's file says nothing (the second
            // codex review of 2026-12-03). See `TrackedAgentSession.stateSince`.
            // Work resumed with the answer, but subagents only when started:
            // the work's clock and the state's are two (the fifth codex review
            // of 2026-12-03).
            let movedAt = stateSource == .hook
                ? ((state == .working ? workResumedAt : nil) ?? hookBinding?.saidAt).map { min($0, now) } ?? now
                : now
            let stateSince: Date? = if let previous {
                previous.state == state && !waitBeganAgain ? previous.stateSince : movedAt
            } else {
                switch stateSource {
                case .hook: movedAt
                case .agentFile: (published?.stateReportedAt).map { min($0, now) }
                case .process: nil
                }
            }
            // Born seen when it stops in the window the owner is looking at: he
            // saw it before any snapshot could say otherwise — and equally when
            // he was there at any point between its beginning and this cycle,
            // while it was held or not yet read, even if he has looked away
            // since (`ownerWasHereAt`). And a background session's rest he was
            // shown, or that was there before the helper looked.
            //
            // A visit counts for a wait he was there for, though: once it had
            // begun — when the file said it, if the file said it since the
            // last cycle read it, for the file asks before the hooks do; by the
            // hooks' word otherwise (the second, third, fourth and fifth codex
            // reviews of 2026-12-03). By the file's own moment, not the
            // cycle's: the cycle takes its moment before it scans, and the
            // file asks during the scan after the owner has gone.
            //
            // A wait the last cycle held is not shown yet, and the file's word
            // of its end is as new as the wait: read while held, it is still
            // the moment it began — if said after the work it ends began (the
            // sixth codex review of 2026-12-03).
            let heldSinceTheFileSaidIt = previousEntry?.pendingWaitingSince != nil
                && fileWaitSaidAt.map { said in previous?.workingSince.map { said > $0 } ?? true } == true
            let fileSaidItSince = fileWaitSaidAt != previousEntry?.fileWaitSaidAt || heldSinceTheFileSaidIt
                ? fileWaitSaidAt : nil
            let hooksBegan = pendingWaitingSince ?? confirmedWaitingSince ?? waitingSince
            let newWaitBegan: Date? = namedSince != nil || quietEnded ? waitingSince
                : stateSource == .agentFile
                ? fileWaitSaidAt ?? waitingSince
                : [fileSaidItSince, hooksBegan].compactMap { $0 }.min()
            let cameAfterItBegan = lastVisit.map { visit in
                newWaitBegan.map { visit >= $0 } == true
            } ?? false
            let ownerHasSeenItStop = ownerIsHere || cameAfterItBegan || restIsShown
            // A wait already going on is seen when it comes to the terminal he
            // is in, as it is when he comes to its terminal. Saqlume's console
            // names its new terminal a second after it opens a conversation,
            // and the viewer's trace says what that terminal shows only on the
            // next scan: the terminal reaches him before the row does.
            // The fourth episode: codex asked the owner a question and works on
            // (task 403). It holds by the conversation, not by the work the
            // row shows: ten minutes of a long command with no hook take the
            // row off work, and the question stands (the design's first
            // review). Not while the session waits — the wait calls — nor
            // before this tracker has heard the session: a helper started
            // again cannot tell a sleeping turn from one the owner cut with
            // Esc, which writes no end of the turn into the conversation, and
            // the session's first hook tells it (the design's second review).
            //
            // The fifth: Claude Code ended the turn on a question while its
            // work goes on (task 434). The same episode, its one question
            // the job's, asked at the stop.
            let questions: [OpenQuestion] = if let questionAtTheStop {
                [questionAtTheStop]
            } else if vendor == .codex && hookBinding != nil && !holdsJob
                && !state.isWaitingForOwner && state != .ended {
                openQuestions[stableSessionID(vendor: vendor, identity: process.identity)] ?? []
            } else {
                []
            }
            let asked = questions.map(\.at)
            let lastAsked = asked.last
            // What he saw in the last cycle's episode counts as seen, though
            // no cycle came between his «Видел» or his visit and the next
            // question: the mark is laid on the episode, not on the cycle.
            let seenBefore = previous?.askedMidTurnSince != nil && previous?.attention == .seen
                ? [previousEntry?.questionSeenThrough, previousEntry?.lastQuestionAt].compactMap { $0 }.max()
                : previousEntry?.questionSeenThrough ?? kept?.questionSeenThrough?.date
            // A visit sees the questions asked before it, not one asked
            // after he left (the review of task 403, round 1, finding 3).
            let visitedThrough = lastVisit.flatMap { visit in asked.last { $0 <= visit } }
            // What the book remembers of an owner's wait he has seen, over a
            // silent turn and a restart.
            let seenByTheBook = ownersWait.flatMap { $0.seen ? $0.since?.date : nil }
            let questionSeenThrough = [seenBefore, visitedThrough, seenByTheBook].compactMap { $0 }.max()
            // One episode for the questions asked while it calls, so a second
            // one rings nothing; a question after one he saw begins another.
            let askedMidTurnSince: Date? = if lastAsked == nil {
                nil
            } else if let going = previous?.askedMidTurnSince, asked.contains(going),
                      lastAsked == previousEntry?.lastQuestionAt || previous?.attention == .unseen {
                going
            } else {
                asked.first { question in questionSeenThrough.map { question > $0 } ?? true } ?? asked.first
            }
            let questionAttention: SessionAttention? = if let since = askedMidTurnSince, let lastAsked {
                if since == previous?.askedMidTurnSince, let was = previous?.attention {
                    ownerIsHere ? .seen : was
                } else {
                    ownerIsHere || questionSeenThrough.map { $0 >= lastAsked } == true ? .seen : .unseen
                }
            } else {
                nil
            }
            // The seventh episode: the limit the session gave its own work has
            // passed, and the work still goes on. One call, by the wait's
            // beginning.
            let overdueAttention: SessionAttention? = if overdue, let ownWait {
                ownerIsHere || ownWait.word.seen
                    || (previous?.waiting?.overdue == true && previous?.waiting?.since == ownWait.word.since?.date
                        && previous?.attention == .seen)
                    || (lastVisit.flatMap { visit in ownWait.until.map { visit >= $0 } } ?? false)
                    ? .seen : .unseen
            } else {
                nil
            }
            let attention: SessionAttention? = switch (state.isWaitingForOwner, episodeContinues) {
            case _ where ownWait != nil: overdueAttention
            case (false, _): if jobHeldContinues, let asked = previous?.attention {
                ownerIsHere ? .seen : asked
            } else if jobCalls, keptEpisode?.jobHeldSince != nil, let asked = keptEpisode?.attention {
                ownerIsHere ? .seen : asked
            } else if jobAsksForHim {
                .unseen
            } else {
                questionAttention
            }
            case (true, true): restsLeftShown.contains(process.identity) || ownerIsHere
                ? .seen : previous?.attention ?? .unseen
            // A wait that begins with a question he saw — the job's, asked
            // at the stop the wait is — is seen too (task 434). A question
            // codex asked before the turn's end is older than the wait and
            // leaves it alone.
            case (true, false): ownerHasSeenItStop || keptWait?.attention == .seen
                || (questionSeenThrough.flatMap { seen in newWaitBegan.map { seen >= $0 } } ?? false)
                ? .seen : .unseen
            }
            let waiting: WaitMark? = if let word = ownersWait ?? ownWait?.word, let since = word.since {
                WaitMark(
                    for: word.whom.onRow.rawValue, what: word.what, since: since.date, until: ownWait?.until,
                    overdue: overdue ? true : nil)
            } else if let word = heardWait?.word, word.carriedAt != nil || state == .working, let since = word.since {
                // At work under a word that stands: a `Stop` the guard may
                // still send back, or a turn another hook did. The wait may
                // go on, and the window keeps its banner.
                WaitMark(for: word.whom.onRow.rawValue, since: since.date, carried: true)
            } else {
                nil
            }
            // Read once and carried: the command line of a running process cannot
            // change, and this cycle comes round every five seconds. A session
            // that named nothing falls to the vendor's own setting, which is the
            // weaker claim of the two and is marked as such.
            let named = previousEntry.map {
                (model: $0.namedModel, origin: $0.namedOrigin, login: $0.namedLogin,
                 codexHome: $0.namedCodexHome)
            } ?? {
                // A thread's own row has no command line to read.
                let read = isThreadRow ? nil : try? arguments.arguments(of: process.identity)
                // The same read says what a codex was started to resume.
                if vendor == .codex, !isThreadRow, resumedThreads[process.identity] == nil {
                    resumedThreads[process.identity] = .some(Self.threadResumed(by: read))
                }
                return (
                    model: read?.model,
                    origin: AgentSessionOrigin.origin(of: vendor, arguments: read),
                    // Claude's variable, and inherited by everything a session
                    // starts: a codex under a `c1` session carries it too and
                    // signs in with nothing of it.
                    login: vendor == .claude ? read?.login ?? .unnamed : .unnamed,
                    codexHome: vendor == .codex ? read?.settingsFolder(of: .codex) : nil
                )
            }()
            let namedModel = named.model
            let model = namedModel ?? configuredModels.model(for: vendor)
            let modelSource: SessionModelSource? = switch (namedModel, model) {
            case (.some, _): .reported
            case (nil, .some): .configured
            case (nil, nil): nil
            }
            // Sticky: what the agent calls itself does not stop being true
            // when the hook that said it stops arriving, and a helper that
            // forgot its bindings has not learnt anything new about the
            // session in front of it. A window known to be on a thread
            // nothing names has: the thread it was on is not on its screen.
            let agentSessionID = hookBinding?.sessionID ?? published?.sessionID
                ?? (published?.showsUnknownThread == true ? nil : previous?.agentSessionID)
            // The name the process publishes, and failing that the name of the
            // session its events bound it to. A codex window onto the shared
            // server holds no thread and so publishes no name, and on
            // 2026-09-27 both of the owner's codex rows stood under their
            // directories after `/rename`. Asked every cycle: a rename sends
            // no event, and the reader reads its index again only when it moves.
            //
            // Only for a process that names no session of its own, though. One
            // that does has said which session is on its screen, and after
            // `/new` that is not the one an earlier event bound the row to —
            // nor is it when the window is known to be on a thread nothing
            // names yet.
            let name: String? = if let published,
                                   !published.sessionIDs.isEmpty || published.showsUnknownThread {
                published.name
            } else {
                published?.name ?? agentSessionID.flatMap {
                    metadataReader.name(ofSession: $0, vendor: vendor)
                }
            }
            let above = Self.sessionAbove(
                process,
                among: processesByPID,
                sessionsByPID: sessionsByPID,
                shape: treeShape
            )
            let session = TrackedAgentSession(
                id: stableSessionID(vendor: vendor, identity: process.identity),
                agentSessionID: agentSessionID,
                vendor: vendor,
                rootIdentity: process.identity,
                state: state,
                stateSource: stateSource,
                cwdBasename: cwdBasename,
                lastSeenAt: now,
                lastHookEventAt: hookBinding?.lastAcceptedAt,
                name: name,
                // Two witnesses, and a program wins from either: `owner` is what a
                // session is when nobody said otherwise — agy's lock says it of
                // every run — so it outvotes nothing.
                origin: published?.origin == .program ? .program : named.origin,
                waitingSince: waitingSince,
                workingSince: workingSince,
                backgroundSince: backgroundSince,
                stateSince: stateSince,
                // The file's own time for the question, which stays while it
                // stays: the window tells one question from the next by it. A
                // file without that time keeps the first tick that saw it, and
                // so does a question the file asked after the cycle took its
                // moment: the same word read again is the same question.
                askingSince: published?.asksForAnAnswer == true && state != .ended
                    ? (published?.stateReportedAt == previousEntry?.fileWaitSaidAt ? previous?.askingSince : nil)
                        ?? (published?.stateReportedAt).map { min($0, now) }
                        ?? previous?.askingSince ?? now
                    : nil,
                jobHeldSince: jobHeldSince,
                jobAsksOutLoud: jobAsksOutLoud,
                attention: attention,
                askedMidTurnSince: askedMidTurnSince,
                askedMidTurnText: askedMidTurnSince == nil ? nil : questions.last?.words,
                waiting: waiting,
                model: model,
                modelSource: modelSource,
                login: named.login,
                codexHome: named.codexHome,
                tty: tty,
                ttyLeader: supervised.leader(of: process),
                // The tab above a host is the host's, and a click on this row
                // would open a session it did not come out of.
                ancestorTTY: tty == nil && above != .host
                    ? terminalOfAncestor(
                        of: process, among: processesByPID, shape: treeShape, supervised: supervised
                    )
                    : nil,
                parentSessionID: above?.parentSessionID,
                // The binding's failure while the row waits after it: the
                // file's `idle`, once the hook's word has aged, is the same
                // wait. Any word of work took the failure off the binding.
                turnFailure: state.isWaitingForOwner && hookBinding?.reportedState == .waitingInput
                    ? hookBinding?.failure : nil,
                // The binding's question while the row waits for permission
                // by the hooks' word: Esc, which only the file tells, takes it
                // with the wait, and codex's is held its ten seconds as the
                // wait is.
                permissionAsk: state == .waitingPermission && stateSource == .hook
                    && hookBinding?.reportedState == .waitingPermission
                    ? hookBinding?.ask : nil,
                // While the hooks' word stands: a compaction whose end never
                // came holds the window no longer than it (task 318).
                // The hook's word alone, while it is fresh: Claude Code's
                // files say nothing of a compaction, and one of their words
                // after the hook's hid it on the owner's trial (task 318).
                compactingSince: currentReportedState == nil ? nil : hookBinding?.compactingSince,
                agentCompactingSince: currentReportedState == nil ? nil : hookBinding?.agentCompactingSince,
                lastCompaction: hookBinding?.lastCompaction,
                onSharedServer: sessionsKeptElsewhere
            )
            entries[process.identity] = Entry(
                session: session,
                consecutiveMissingScans: 0,
                // Work shown takes the failure off: the next wait, the file's
                // alone too, is not the failed turn's (the codex review of
                // task 130, 2026-12-06).
                hookBinding: state.isWorking ? hookBinding.map { $0.withoutFailure } : hookBinding,
                lastInferredState: inferredState,
                pendingWaitingSince: pendingWaitingSince,
                ownerWasHereAt: [ownerIsHere ? now : nil, lastVisit].compactMap { $0 }.max(),
                fileWaitSaidAt: fileWaitSaidAt,
                heldForTheGuard: heldForTheGuard,
                wentBackToWorkAt: answeredAt ?? fileAnsweredAt,
                namedModel: namedModel,
                namedOrigin: named.origin,
                namedLogin: named.login,
                namedCodexHome: named.codexHome,
                knownSessionIDs: ownSessionIDs,
                sessionsKeptElsewhere: sessionsKeptElsewhere,
                otherTabs: otherTabs,
                lastQuestionAt: lastAsked,
                questionSeenThrough: questionSeenThrough,
                stopHeldByTheJob: jobAfterTheStop != nil,
                questionAtTheStopSince: questionAtTheStop?.at,
                fileSaidAt: published?.stateReportedAt,
                stopOfTheJob: jobAfterTheStop?.stop ?? recalledStop,
                jobSaidAt: jobAfterTheStop?.saidAt
            )
            if hookBinding?.reportedState != .ended {
                let previousWasEnded = previousEntry?.hookBinding?.reportedState == .ended
                // A row that closed itself and opened a new one whenever the
                // identifier switched used to live here. The identifier answers
                // for the process now and cannot switch under a live session, so
                // a first hook binding is what it looks like: the same row, told
                // something new about itself.
                if previous == nil || previousWasEnded || inherited != nil {
                    started.append(session)
                } else {
                    updated.append(session)
                }
            }
        }

        for diagnostic in diagnostics where entries[diagnostic.identity] != nil {
            discoveredIdentities.insert(diagnostic.identity)
            guard var entry = entries[diagnostic.identity] else { continue }
            entry.consecutiveMissingScans = 0
            entry.wentBackToWorkAt = nil
            expireReportedStateIfNeeded(entry: &entry, now: now)
            entries[diagnostic.identity] = entry
        }

        var jobsEnded: Set<String> = []
        for identity in entries.keys.sorted(by: { identitySortKey($0) < identitySortKey($1) })
            where !discoveredIdentities.contains(identity) {
            guard var entry = entries[identity] else { continue }
            // What the last cycle found is that cycle's word, not this one's.
            entry.wentBackToWorkAt = nil
            // The end outlives the process that sent it. `SessionEnd` is run
            // about a second before the agent exits, so by this sweep there is
            // no process left to read it against, and the loop above — which
            // walks the processes that are here — never sees it. Read here, the
            // row closes on the agent's own word instead of waiting to be missed
            // a second time; the word is already in hand either way, because
            // events of a row whose process is missing are kept for exactly this
            // window.
            //
            // The owner met the wait on 2026-09-15: he left a session and came
            // straight back with `claude -c`, and stood in front of two rows of
            // the same name while the old one served out its missed scans.
            //
            // Not for a window whose sessions another process keeps: its end
            // is about a thread the server unloaded, and a scan that missed the
            // window in that cycle would take its row off the list for good.
            if !entry.sessionsKeptElsewhere,
               let binding = entry.hookBinding, binding.reportedState != .ended,
               let end = ((deferredHookEvents[identity] ?? []) + events).first(where: {
                   $0.vendor == entry.session.vendor
                       && $0.sessionID == binding.sessionID
                       && $0.timestamp > binding.lastAcceptedAt
                       && $0.timestamp <= now
                       && reportedState(for: $0) == .ended
               }) {
                ended.append(TrackedAgentSession(
                    id: entry.session.id,
                    agentSessionID: binding.sessionID,
                    vendor: entry.session.vendor,
                    rootIdentity: identity,
                    state: .ended,
                    stateSource: .hook,
                    cwdBasename: entry.session.cwdBasename,
                    lastSeenAt: entry.session.lastSeenAt,
                    lastHookEventAt: end.timestamp
                ))
                // The row is kept, ended, rather than dropped: a scan that
                // missed a process which is in fact alive would otherwise hand
                // it back a moment later as a session nobody has heard of, and
                // the owner would watch a row close and reopen without a name.
                // An ended binding keeps it off the list either way, and the
                // second missed scan takes the entry itself.
                entry.hookBinding?.reportedState = .ended
                entry.hookBinding?.lastAcceptedAt = end.timestamp
                entry.hookBinding?.saidAt = end.timestamp
                entry.hookBinding?.waitingSince = nil
                entry.consecutiveMissingScans += 1
                entries[identity] = entry
                if let job = jobsOfProcesses[identity] {
                    jobsEnded.insert(job)
                }
                continue
            }
            entry.consecutiveMissingScans += 1
            if entry.consecutiveMissingScans >= pace.looksToBeGone {
                if entry.hookBinding?.reportedState != .ended {
                    ended.append(TrackedAgentSession(
                        id: entry.session.id,
                        agentSessionID: entry.session.agentSessionID,
                        vendor: entry.session.vendor,
                        rootIdentity: identity,
                        state: .ended,
                        stateSource: .process,
                        cwdBasename: entry.session.cwdBasename,
                        lastSeenAt: entry.session.lastSeenAt,
                        lastHookEventAt: entry.session.lastHookEventAt
                    ))
                }
                entries.removeValue(forKey: identity)
            } else {
                // His leaving waits for the cycle that finds the process
                // again: a scan that missed it is no word that he was not
                // there (the sixth codex review of 2026-12-03). That cycle
                // weighs it as it weighs a leaving since the last one, by the
                // tabs it finds showing the row.
                entry.departuresWhileMissed.merge(departed, uniquingKeysWith: max)
                expireReportedStateIfNeeded(entry: &entry, now: now)
                entries[identity] = entry
            }
        }

        // A process runs one job for its life, and a row this cycle found no
        // job for is still that job's while it stands: see `jobsOfProcesses`.
        let namedNow = Set(runningJob.keys.filter { $0.vendor == .claude }.map(\.id))
        let runningNow = Set(runningJob.values.joined())
        var jobOfRow = conversationOfJob
        for (identity, entry) in entries
            where entry.hookBinding?.reportedState != .ended && !runningNow.contains(identity) {
            guard let job = jobsOfProcesses[identity], !namedNow.contains(job) else { continue }
            jobOfRow[job] = identity
        }
        jobsOfProcesses = Dictionary(
            jobOfRow.compactMap { job, identity in entries[identity].map { _ in (identity, job) } },
            uniquingKeysWith: { first, _ in first }
        )
        threadsOfRows = threadsOfRows.merging(threadOfRow) { _, new in new }
            .filter { entries[$0.key] != nil }
        // Only a process in this scan names its job to the watch over the
        // unloaded ones. A row whose process missed it is kept for one cycle,
        // and that cycle is the first of the two the watch waits before the
        // job's own row takes over: see `UnloadedJobWatch`.
        let seenNow = Set(recognizedProcesses.map(\.process.identity))
        let namedJobs = namedNow.union(jobOfRow.compactMap { job, identity in
            seenNow.contains(identity) ? job : nil
        })
        // A window not yet bound to the thread it resumes: one that moved on
        // to a thread nobody named has left the one on its command line.
        let resumedByRows = Dictionary(
            entries.compactMap { identity, entry -> (String, String)? in
                guard entry.session.vendor == .codex, entry.session.agentSessionID == nil,
                      seenNow.contains(identity),
                      publishedByIdentity[identity]?.showsUnknownThread != true,
                      let thread = resumedThread(of: identity) else { return nil }
                return (entry.session.id, thread)
            },
            uniquingKeysWith: { first, _ in first }
        )

        return SessionDelta(
            sessions: entries.values
                .filter { $0.hookBinding?.reportedState != .ended }
                .map(\.session).sorted {
                identitySortKey($0.rootIdentity) < identitySortKey($1.rootIdentity)
            },
            started: started,
            updated: updated,
            ended: ended,
            diagnostics: diagnostics.sorted {
                identitySortKey($0.identity) < identitySortKey($1.identity)
            },
            treeShape: treeShape,
            namedJobs: namedJobs,
            jobsEnded: jobsEnded,
            viewedConversations: Dictionary(
                viewerWindows.compactMap { window, job -> (String, String)? in
                    guard job.vendor == .claude,
                          let conversation = conversationOfJob[job.id],
                          let named = entries[conversation]?.session.agentSessionID else { return nil }
                    return (stableSessionID(vendor: job.vendor, identity: window), named)
                },
                uniquingKeysWith: { first, _ in first }
            ),
            jobs: Dictionary(
                jobOfRow.compactMap { job, conversation -> (String, String)? in
                    entries[conversation].map { ($0.session.id, job) }
                },
                uniquingKeysWith: { first, _ in first }
            ),
            viewers: viewerRows,
            threads: Dictionary(
                threadsOfRows.compactMap { identity, thread -> (String, RowThread)? in
                    guard let entry = entries[identity], let cwd = thread.cwd else { return nil }
                    return (entry.session.id, RowThread(id: thread.id, cwd: cwd))
                },
                uniquingKeysWith: { first, _ in first }
            ),
            shownThreads: Dictionary(
                threadsShownByWindows.compactMap { identity, thread -> (String, String)? in
                    entries[identity].map { ($0.session.id, thread) }
                },
                uniquingKeysWith: { first, _ in first }
            ),
            resumedThreads: resumedByRows,
            rowsOnUnknownThreads: Set(entries.compactMap { identity, entry in
                entry.session.vendor == .codex && publishedByIdentity[identity]?.showsUnknownThread == true
                    ? entry.session.id : nil
            }),
            conversationsTakenAt: Dictionary(
                entries.compactMap { identity, entry -> (String, Date)? in
                    publishedByIdentity[identity]?.takenAt.map { (entry.session.id, $0) }
                },
                uniquingKeysWith: { first, _ in first }
            ),
            unnamedThreads: Dictionary(
                entries.compactMap { identity, entry -> (String, String)? in
                    guard entry.session.vendor == .codex,
                          publishedByIdentity[identity]?.showsUnknownThread == true else { return nil }
                    // Hooks of a thread nothing places, from this window: its
                    // first turn has begun.
                    let unplaced = unplacedThreads[.codex] ?? []
                    let bound = entry.session.agentSessionID.flatMap { id in
                        unplaced.contains { $0.lowercased() == id.lowercased() } ? id : nil
                    }
                    return (bound ?? unnamedThreadsOfWindows[identity]).map { (entry.session.id, $0) }
                },
                uniquingKeysWith: { first, _ in first }
            ),
            sharedThreads: Set(rootsByThread.filter { $0.value.count > 1 }.keys.map { $0.lowercased() })
        )
    }

    private func applyReportedTransitions(
        to existing: HookBinding?,
        vendor: AgentVendor,
        cwdBasename: String,
        rootIdentity: ProcessIdentity,
        events: [HookEvent],
        now: Date,
        mayBindNewSession: Bool,
        publishedSessionIDs: [String] = [],
        sessionsNamedElsewhere: Set<String> = [],
        sessionsKeptElsewhere: Bool = false
    ) -> (binding: HookBinding?, acceptedEnd: HookBinding?, beats: [Beat]) {
        let rootStartedAt = Date(
            timeIntervalSince1970: TimeInterval(rootIdentity.startTime) / 1_000_000
        )
        let candidates: [ReportedTransition] = events.enumerated().compactMap { item in
            let index = item.offset
            let event = item.element
            // The directory is how an event finds its process when nothing
            // better is on offer, and it stops being an answer the moment the
            // session changes directory — into a worktree, say — while the
            // process stays where it was started. What the process publishes
            // about itself answers it outright, so an event naming this session
            // is hers wherever it was sent from.
            //
            // The owner met the whole of that on 2026-09-14: `codex exec -C` is
            // run from one directory and works in another, the events carried
            // the directory of the work and the process stood in the directory
            // of the launch, and so not one of the run's own events ever reached
            // its row.
            let namesThisSession = publishedSessionIDs.contains(event.sessionID)
            // Unless another process names it as well. `claude -c` goes on with
            // the newest conversation of its directory, and while a session
            // there is talking that conversation is hers: two processes then
            // say they are one session, and its identifier no longer says which
            // of them sent anything. Nor does the directory, which they share.
            // So the event is taken by neither, and each stays on its own file.
            //
            // The owner met it on 2026-09-19: `claude -c` twice in `solo`, each
            // time into the conversation of the live `solo-docs`, each left by
            // `/exit`. Both ends named `solo-docs`, she took them for hers, and
            // an ended binding keeps a row off the list for the rest of its
            // process — her row was gone while the agent in it went on working.
            guard !sessionsNamedElsewhere.contains(event.sessionID) else { return nil }
            guard event.vendor == vendor,
                  event.cwdBasename == cwdBasename || namesThisSession,
                  event.timestamp >= rootStartedAt,
                  event.timestamp <= now,
                  let state = reportedState(for: event) else {
                return nil
            }
            // A shared server ends a thread when it unloads it, a minute after
            // the last window let go of it, and not when a window closes. The
            // end of a window that shows such threads is the end of its
            // process; until then an end is about a thread, not about the row.
            if sessionsKeptElsewhere, state == .ended { return nil }
            // Nor is an end taken from a process that still names the session
            // it ends. The agent that sent one is leaving or has moved on to
            // another session, and either way its file stops saying this; a
            // file that still does belongs to a process the end may not be
            // about at all. Counting who else names the session cannot settle
            // that, because the count is taken at scans: the owner resumed the
            // live `enarche-map` from another tab on 2026-10-08 and left at
            // once, the second process was never caught with a file, and its
            // end closed the row he was working in. The end is held instead and
            // read when the process is gone.
            if state == .ended, namesThisSession { return nil }
            return ReportedTransition(index: index, event: event, state: state)
        }.sorted {
            if $0.event.timestamp == $1.event.timestamp {
                return $0.index < $1.index
            }
            return $0.event.timestamp < $1.event.timestamp
        }

        var binding = existing
        var acceptedEnd: HookBinding?
        // Every word of the batch about the owner's waits, in order: which
        // of them answered a wait, and when, is read from all of them
        // (`answers(to:hooksKnewIt:in:)`). The first word of work alone
        // hid a later answer behind an earlier one (the fourth codex review
        // of 2026-12-03).
        var beats: [Beat] = []
        for candidate in candidates {
            // The process's own word about which sessions it is, when it
            // publishes any. Proof rather than a guess: it names the sessions
            // the events name, so an event that names another session is not
            // this process's however few sessions the directory holds, and one
            // that names a session of its own is this process's however many it
            // holds.
            //
            // Without it a directory with two sessions in it left every one of
            // them on its own file for good, and the file has no word for «the
            // agent is asking permission»: the owner watched a session ask him
            // for a decision and saw the mark for a question. Without it a
            // process that published nothing took whatever the directory sent
            // it: a codex run of 2026-09-14 stood calling the owner for the rest
            // of its life over a turn another session had ended.
            let claimsThisProcess: Bool
            if !publishedSessionIDs.isEmpty {
                guard publishedSessionIDs.contains(candidate.event.sessionID) else { continue }
                claimsThisProcess = true
            } else {
                claimsThisProcess = false
            }
            let isSessionStart = normalizedEventName(candidate.event) == "sessionstart"
            let name = normalizedEventName(candidate.event)
            // The guard's word that sends a turn back (`HookEvent.stopSentBack`)
            // and the `Stop` it answers are said by two processes the agent
            // starts together, and either may be stamped first — to the same
            // millisecond, too, which is all the wire keeps — or delivered a
            // cycle after the other. So the pair is looked for before the order
            // of events is: a stop that finds its word is not taken, and a
            // word that finds its stop taken gives the turn back to work. One
            // word answers one stop. Found by the codex review of 2026-12-03.
            //
            // The turn goes back when the pair is whole: at the stop, if the
            // word was stamped before it. At its own moment a word stamped
            // first fell before the wait it ends, and the next work answered
            // that wait in the guard's place (the fifth codex review of
            // 2026-12-03).
            if let current = binding, current.sessionID == candidate.event.sessionID,
               current.reportedState != .ended, completesAPair(candidate.event, of: current) {
                if name == "stop" {
                    // Whole at the stop: the work it gave back is said then
                    // (the sixth codex review of 2026-12-03).
                    binding?.sentBackAt = nil
                    binding?.saidAt = max(current.saidAt, candidate.event.timestamp)
                } else {
                    let sentBack = max(candidate.event.timestamp, current.stopAt ?? candidate.event.timestamp)
                    binding?.stopAt = nil
                    binding?.reportedState = .working
                    binding?.waitingSince = nil
                    binding?.waitSaidBy = nil
                    binding?.lastAcceptedAt = max(current.lastAcceptedAt, candidate.event.timestamp)
                    binding?.saidAt = max(current.saidAt, candidate.event.timestamp)
                    beats.append(Beat(at: sentBack, kind: .sentBack, name: name))
                }
                continue
            }
            if let current = binding {
                guard candidate.event.timestamp > current.lastAcceptedAt else { continue }
                if current.reportedState == .ended, !isSessionStart {
                    continue
                }
                let isSameSession = candidate.event.sessionID == current.sessionID
                guard isSameSession || claimsThisProcess
                    || (isSessionStart && mayBindNewSession) else {
                    continue
                }
            } else if !mayBindNewSession, !claimsThisProcess {
                continue
            }

            var openSubagents = binding?.openSubagents ?? []
            let subagent = candidate.event.subagentID ?? ""
            switch normalizedEventName(candidate.event) {
            case "subagentstart":
                openSubagents.append(subagent)
            case "subagentstop":
                // The one it names; failing that, one that was never named. A stop
                // for a subagent this binding never saw start is nothing to count.
                if let index = openSubagents.firstIndex(of: subagent)
                    ?? openSubagents.firstIndex(of: "") {
                    openSubagents.remove(at: index)
                }
            case "sessionstart":
                openSubagents = []
            default:
                break
            }
            // A stop with subagents still out is the agent waiting on them, not on
            // the owner. A subagent returning says nothing about the main agent
            // by itself: it was read as «working», and the owner's own session
            // — stopped, with stray SubagentStops arriving minutes after every
            // Stop — was shown working instead of waiting. So it is bookkeeping
            // only: the state stays what it was, and only a stop-with-subagents
            // whose last subagent has returned becomes work, because the main
            // agent is about to be given its turn back.
            var state = candidate.state
            switch normalizedEventName(candidate.event) {
            case "subagentstop":
                let current = binding?.reportedState ?? .working
                state = current == .runningSubagents && openSubagents.isEmpty
                    ? .working
                    : current
            case "stop" where !openSubagents.isEmpty,
                 "stopfailure" where !openSubagents.isEmpty:
                state = .runningSubagents
            // The same bookkeeping-only shape, for the one start that is not a
            // beginning: compaction fires `SessionStart` under the same session
            // identifier in the middle of a turn, and there the event says
            // nothing about what the agent is doing. A start that names another
            // session — `/clear`, a resume, a session after the one that ended —
            // is a session with no turn in it, and takes the word above.
            case "sessionstart":
                if let current = binding, current.reportedState != .ended,
                   current.sessionID == candidate.event.sessionID {
                    state = current.reportedState
                }
            default:
                break
            }
            // A subagent works apart from the main agent — in the background,
            // beside a question the main agent asked — and its tools are its
            // own: while the session waits on a word that is not the
            // subagent's, they leave the wait as it is and answer nothing.
            // Read as work, a background subagent's tool drew the row at work
            // over the main agent's question and spent the silence given at
            // work (the fifth codex review of 2026-12-03).
            //
            // So while the main agent works, too: its question may be known
            // to Claude Code's file alone — the picker has no hook — or have
            // its hook still on the way, and the subagent's tool is neither
            // a newer word than the file's nor an answer to it. Nor is a
            // subagent starting beside a question: the agent tool asks no
            // permission, so the main agent launched it with the tool that
            // asks, not after the owner's answer (the sixth codex review of
            // 2026-12-03).
            //
            // And after the main agent's stop with subagents out: it has
            // ended its turn, its subagents' tools are theirs, and the stop —
            // with the question its job may name after it — stands until the
            // last of them comes back (task 434, the review of the code,
            // round 1, finding 1).
            let subagentAside = binding.map { current in
                current.sessionID == candidate.event.sessionID
                    && !(candidate.event.subagentID ?? "").isEmpty
                    && (current.reportedState.isWaitingForOwner
                        ? candidate.event.subagentID != current.waitSaidBy
                        : current.reportedState == .working ? name != "subagentstart"
                        : current.reportedState == .runningSubagents && current.subagentStopAt != nil)
                    && !state.isWaitingForOwner && state != .ended
                    && name != "subagentstop"
            } ?? false
            if subagentAside, let current = binding {
                state = current.reportedState
            }
            // A subagent's API error ends the subagent, not the turn: the main
            // agent is told and goes on, so the row keeps what it was (the
            // codex review of task 130, 2026-12-06).
            let subagentFailed = name == "stopfailure" && !(candidate.event.subagentID ?? "").isEmpty
            if subagentFailed {
                guard let current = binding, current.sessionID == candidate.event.sessionID else { continue }
                state = current.reportedState
            }
            // A compaction is work, and its end gives the session back what it
            // was doing before it began: the owner's move after `/compact` or
            // after a turn, the turn itself when the agent compacted inside
            // one. An end whose beginning this binding never heard — the helper
            // started in the middle of it — says nothing, and is not taken.
            var stateBeforeCompaction: AgentSessionState?
            let sameSession = binding?.sessionID == candidate.event.sessionID
            switch normalizedEventName(candidate.event) {
            case "precompact":
                stateBeforeCompaction = sameSession
                    ? binding?.stateBeforeCompaction ?? binding?.reportedState
                    : nil
            case "postcompact":
                guard let current = binding, sameSession else { continue }
                state = current.stateBeforeCompaction ?? current.reportedState
            // Claude starts the session again inside its compaction, between
            // the pair: bookkeeping, and the compaction is not over.
            case "sessionstart" where sameSession:
                stateBeforeCompaction = binding?.stateBeforeCompaction
            default:
                break
            }
            // Bookkeeping says nothing of what the agent does — a subagent
            // coming back, compaction starting the session again under its
            // own identifier — and keeps what it finds: it breaks no wait, and
            // a stop's mark goes on through it. Read as breaking one, a
            // subagent's return between Claude Code's file asking and its
            // `PermissionRequest` made one question two (the second codex
            // review of 2026-12-03). Nor does it say a wait it finds going on:
            // the wait is the word that began it.
            let isBookkeeping = subagentAside || subagentFailed || name == "subagentstop"
                || (name == "sessionstart" && sameSession && binding?.reportedState != .ended)
            let waitingSince: Date?
            let waitSaidBy: String?
            if state.isWaitingForOwner {
                let goesOn = binding?.reportedState.isWaitingForOwner == true
                    && binding?.sessionID == candidate.event.sessionID
                waitingSince = goesOn
                    ? binding?.waitingSince ?? candidate.event.timestamp
                    : candidate.event.timestamp
                waitSaidBy = goesOn
                    ? binding?.waitSaidBy
                    : candidate.event.subagentID.flatMap { $0.isEmpty ? nil : $0 }
                if !isBookkeeping {
                    beats.append(Beat(at: candidate.event.timestamp, kind: .wait, name: name))
                }
            } else {
                waitingSince = nil
                waitSaidBy = nil
                if !isBookkeeping, state != .ended {
                    beats.append(Beat(
                        at: candidate.event.timestamp,
                        kind: name == "stopsentback" ? .sentBack : .work,
                        name: name
                    ))
                }
            }
            // Either half of the pair waits for the other through what comes
            // between them for as long as the pairing lasts. The guard's word
            // waits through anything: the turn it sends back may begin before
            // the stop is stamped. A stop's mark goes on through bookkeeping
            // only — a subagent coming back, whatever state that leaves: a
            // turn the owner began, or his interrupt, is not the stop's any
            // more, and is not to be held for the guard or taken back by it.
            let sameSessionBinding = binding?.sessionID == candidate.event.sessionID ? binding : nil
            let stopAt: Date? = name == "stop"
                ? candidate.event.timestamp
                : isBookkeeping
                    ? sameSessionBinding?.stopAt.flatMap { Self.pairs(candidate.event.timestamp, $0) ? $0 : nil }
                    : nil
            let sentBackAt: Date? = name == "stopsentback"
                ? candidate.event.timestamp
                : sameSessionBinding?.sentBackAt.flatMap {
                    Self.pairs(candidate.event.timestamp, $0) ? $0 : nil
                }
            // Nor does a stop with subagents out that finds them out already:
            // they run from their start, whether a cycle read them before the
            // stop or not (the sixth codex review of 2026-12-03).
            let keepsTheWord = isBookkeeping
                || ((name == "stop" || name == "stopfailure") && state == .runningSubagents && !subagentFailed)
            let saidAt = keepsTheWord && sameSessionBinding?.reportedState == state
                ? sameSessionBinding?.saidAt ?? candidate.event.timestamp
                : candidate.event.timestamp
            // The owner's compaction, from its start to the word that ends
            // it: its own end, or a turn's end, an interrupt, a prompt
            // taken, the session's end — a compaction cut short or failed
            // says no `PostCompact`. The agent's own (`auto`) begins none:
            // Claude Code's prepared in the background shuts no input.
            var compactingSince = sameSessionBinding?.compactingSince
            var lastCompaction = sameSessionBinding?.lastCompaction
            switch name {
            case "precompact" where candidate.event.compaction == "manual":
                compactingSince = compactingSince ?? candidate.event.timestamp
            case "postcompact", "stop", "stopfailure", "interrupt", "userpromptsubmit", "sessionend":
                if let since = compactingSince {
                    lastCompaction = CompactionSpan(startedAt: since, endedAt: candidate.event.timestamp)
                    compactingSince = nil
                }
            default:
                break
            }
            // The agent's own, from its start to the session's next word
            // that is no bookkeeping: `SessionStart` inside it is.
            let agentCompactingSince: Date? = switch name {
            case "precompact" where candidate.event.compaction == "auto":
                sameSessionBinding?.agentCompactingSince ?? candidate.event.timestamp
            case _ where isBookkeeping:
                sameSessionBinding?.agentCompactingSince
            default:
                nil
            }
            let accepted = HookBinding(
                sessionID: candidate.event.sessionID,
                lastAcceptedAt: candidate.event.timestamp,
                reportedState: state,
                waitingSince: waitingSince,
                waitSaidBy: waitSaidBy,
                saidAt: saidAt,
                openSubagents: openSubagents,
                stateBeforeCompaction: stateBeforeCompaction,
                stopAt: stopAt,
                sentBackAt: sentBackAt,
                // A failure says no kind only from a Claude Code that sent
                // none: still a turn the error ended. A turn Claude Code or
                // another session cut says who cut it, the same way
                // (`HookEvent.cutKind`, task 189).
                failure: name == "stopfailure" && !subagentFailed
                    ? candidate.event.failure ?? "unknown"
                    : name == "interrupt" ? candidate.event.cutKind
                    : isBookkeeping ? sameSessionBinding?.failure : nil,
                // A question the bridge could not name replaces the one
                // before all the same: that one is answered.
                ask: name == "permissionrequest"
                    ? candidate.event.askedTool.map {
                        PermissionAsk(tool: $0, what: candidate.event.askedWhat, at: candidate.event.timestamp)
                    }
                    : isBookkeeping ? sameSessionBinding?.ask : nil,
                compactingSince: compactingSince,
                agentCompactingSince: agentCompactingSince,
                lastCompaction: lastCompaction,
                promptedAt: name == "userpromptsubmit" && sameSessionBinding?.isMidTurn != true
                    ? candidate.event.timestamp
                    : sameSessionBinding?.promptedAt,
                subagentStopAt: state != .runningSubagents ? nil
                    : name == "stop" ? candidate.event.timestamp
                    : isBookkeeping ? sameSessionBinding?.subagentStopAt : nil
            )
            binding = accepted
            if candidate.state == .ended {
                acceptedEnd = accepted
            }
        }
        return (binding, acceptedEnd, beats)
    }

    /// The moments the hooks of a batch answered a wait — the one [found]
    /// at the cycle's start, and any begun within the batch — and whether
    /// [found] itself is over.
    ///
    /// A wait is answered by the first word of work said once it began; the
    /// guard sending a stop back ends it too, but answers only one already
    /// on the screen: a stop held for its word was the turn going on, not
    /// the owner. Every answer counts, not the first: a silence given
    /// between two questions is spent by the second answer, and work said
    /// before a question and delivered with it is no answer to the question
    /// (the fourth codex review of 2026-12-03).
    ///
    /// Claude Code runs its hooks apart from itself, and the tool's
    /// `PreToolUse` may be stamped after its file already asks: while the
    /// hooks have not said the wait the file shows, a `PreToolUse` right
    /// before a `PermissionRequest` at or after [found]'s beginning is that
    /// question's beginning, not an answer to it ([hooksKnewIt]).
    ///
    /// [found] is open from its beginning on, not from the batch's: the
    /// file may show a question the hooks of the batch come to only after
    /// an earlier question and its answer. That earlier question is a wait
    /// of its own, its answer counts, and its hooks are not the hooks of
    /// the file's question (the fifth codex review of 2026-12-03).
    private static func answers(
        to found: OpenWait?,
        hooksKnewIt: Bool,
        in beats: [Beat]
    ) -> (answers: [Date], broken: Bool) {
        var ahead = found
        var open: OpenWait?
        var hooksKnew = hooksKnewIt
        var answers: [Date] = []
        var broken = false
        for (index, beat) in beats.enumerated() {
            // The beats reached the moment [found] began: it is the wait
            // open now — the same question still asked, if the batch began
            // one before it that nothing answered.
            if let wait = ahead, beat.at >= wait.since {
                open = OpenWait(since: open?.since ?? wait.since, origin: wait.origin)
                ahead = nil
            }
            switch beat.kind {
            case .wait:
                if open == nil { open = OpenWait(since: beat.at, origin: .inBatch) }
                if ahead == nil { hooksKnew = true }
            case .work, .sentBack:
                // The beginning of the file's question, once the beats are
                // at it: before it, the tool is work after the wait the batch
                // has open, whose own hook said it — the answer to it, the
                // tool it allowed having failed unheard (the sixth codex
                // review of 2026-12-03).
                let next = beats.indices.contains(index + 1) ? beats[index + 1] : nil
                if !hooksKnew, ahead == nil, beat.name == "pretooluse",
                   next?.kind == .wait, next?.name == "permissionrequest" {
                    continue
                }
                guard let wait = open, beat.at >= wait.since else { continue }
                if beat.kind == .work || wait.origin == .shown { answers.append(beat.at) }
                if wait.origin != .inBatch { broken = true }
                open = nil
            }
        }
        return (answers, broken)
    }

    private func isCurrent(
        binding: HookBinding,
        previous: TrackedAgentSession?,
        heldByTheJob: Bool = false,
        now: Date
    ) -> Bool {
        let age = now.timeIntervalSince(binding.lastAcceptedAt)
        // Silence cannot retract a confirmed request for the owner. A stop
        // overridden by the agent's own work is no longer such a request and
        // must not return when that newer source temporarily disappears.
        let continuingWait = binding.reportedState.isWaitingForOwner
            && previous?.state.isWaitingForOwner == true && previous?.stateSource == .hook
            && previous?.agentSessionID == binding.sessionID
        // Nor can it retract a stop the job's own word after it holds: the
        // job says what the row shows, and the stop is what it is said
        // against. Ten minutes of a shell with no hook took it, and the row
        // fell back on the session file's word from before the stop —
        // «Работает», with the question gone (task 434).
        let continuingStop = heldByTheJob && previous?.agentSessionID == binding.sessionID
            && (binding.reportedState == .waitingInput
                || (binding.reportedState == .runningSubagents && binding.subagentStopAt != nil))
        return age >= 0 && (continuingWait || continuingStop || age <= reportedStateFreshness)
    }

    private func expireReportedStateIfNeeded(entry: inout Entry, now: Date) {
        guard let binding = entry.hookBinding,
              entry.session.stateSource == .hook,
              !isCurrent(binding: binding, previous: entry.session, now: now) else {
            return
        }
        entry.session = TrackedAgentSession(
            // The row keeps its name. This used to rename it to the hook's — a
            // fourth way the identifier moved under a live session, and the one
            // that fired without anything happening at all: the binding merely
            // went stale.
            id: entry.session.id,
            agentSessionID: entry.session.agentSessionID,
            vendor: entry.session.vendor,
            rootIdentity: entry.session.rootIdentity,
            state: entry.lastInferredState,
            stateSource: .process,
            cwdBasename: entry.session.cwdBasename,
            lastSeenAt: entry.session.lastSeenAt,
            lastHookEventAt: binding.lastAcceptedAt,
            stateSince: entry.session.state == entry.lastInferredState
                ? entry.session.stateSince : now
        )
    }

    private func reportedState(for event: HookEvent) -> AgentSessionState? {
        let normalized = normalizedEventName(event)
        return switch normalized {
        // `preinvocation` is agy's: the model is being called, and for agy it is
        // the first sign of a turn there is — it has no event for a prompt being
        // sent, and no event for a session at all.
        // A call that failed (`PostToolUseFailure`) is over as one that ran:
        // the agent goes on with the turn.
        case "usermessagesubmit", "userpromptsubmit", "pretooluse",
             "posttooluse", "posttoolusefailure", "subagentstop", "preinvocation":
            .working
        // The bridge's guard sent the turn back (`HookEvent.stopSentBack`):
        // the agent goes on with it.
        case "stopsentback":
            .working
        // The pair Codex and Claude say around a compaction. The end is work
        // only until the binding gives it the state the compaction interrupted.
        case "precompact", "postcompact":
            .working
        // A session that has just started has been given no turn, so the next
        // move is the owner's. Read as work, this was the one word about a
        // session nobody had touched, and it held for the whole freshness — ten
        // minutes of «Работает» over a prompt waiting for him, while the
        // session's own file said `idle` twenty seconds in and lost to it.
        case "sessionstart":
            .waitingInput
        case "permissionrequest":
            .waitingPermission
        case "stop":
            .waitingInput
        // The end of a turn an API error cut (Claude Code's `StopFailure`):
        // the next move is the owner's, as after any end.
        case "stopfailure":
            .waitingInput
        // A turn cut short leaves the session where a finished one does. Codex
        // says nothing else about it: measured 2026-09-15, twenty-six seconds
        // after «Conversation interrupted» not one further event had come, and
        // the row would have stood «working» for the whole ten minutes a hook's
        // word stays fresh.
        case "interrupt":
            .waitingInput
        case "subagentstart":
            .runningSubagents
        case "sessionend":
            .ended
        case "possiblystuck":
            .possiblyStuck
        case "notification" where event.permission != nil:
            .waitingPermission
        default:
            nil
        }
    }

    /// Whether [event] is the other half of a pair whose first half
    /// [binding] took: the guard's word for a stop, a stop for the guard's
    /// word (`sentBackPairing`).
    private func completesAPair(_ event: HookEvent, of binding: HookBinding) -> Bool {
        switch normalizedEventName(event) {
        case "stopsentback": binding.stopAt.map { Self.pairs(event.timestamp, $0) } ?? false
        case "stop": binding.sentBackAt.map { Self.pairs(event.timestamp, $0) } ?? false
        default: false
        }
    }

    private func normalizedEventName(_ event: HookEvent) -> String {
        event.event.lowercased().filter(\.isLetter)
    }

    private func stableSessionID(vendor: AgentVendor, identity: ProcessIdentity) -> String {
        Self.rowID(vendor: vendor, identity: identity)
    }

    /// The id of the row a process of `vendor` is, for as long as it runs.
    static func rowID(vendor: AgentVendor, identity: ProcessIdentity) -> String {
        "process-\(vendor.rawValue)-\(identity.uid)-\(identity.pid)-\(identity.startTime)"
    }

    private func recognitionKey(vendor: AgentVendor, cwdBasename: String) -> String {
        "\(vendor.rawValue)\u{0}\(cwdBasename)"
    }

    /// Uid, then pid, then start time: the order the zero-padded string
    /// `%010u-%010d-%020llu` gave, without formatting a string for every
    /// comparison of every sort of every cycle — a third of a second on the
    /// helper's actor in ten on 2026-11-18.
    private func identitySortKey(_ identity: ProcessIdentity) -> (uid_t, Int32, UInt64) {
        (identity.uid, identity.pid, identity.startTime)
    }
}

extension TrackedAgentSession {
    /// The word the panel puts on this session's row: the owner's name for it,
    /// or the project it runs in. Everything else that speaks of a session —
    /// a process it left behind, an incident about it — says the same word, so
    /// the card and the row it is about read as one.
    var rowName: String { name ?? cwdBasename }
}
