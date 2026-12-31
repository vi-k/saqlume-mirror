import Foundation

/// A conversation Claude Code keeps as a background job after its supervisor
/// took the process away: what `claude agents --all` lists beyond the live
/// ones. The conversation goes on when the owner comes back to it, so it is
/// still the owner's row: quiet, in the folder it works in.
///
/// And a codex thread the panel showed as a row, after codex's server let it
/// go: the same conversation without a process, brought back by `codex
/// resume`. See `CodexThreadMemory`.
///
/// Its own list rather than a session with nothing in it: a session row is a
/// process — its start, its load, its tree — and this has none of those, so
/// every field a session row holds on to would be an invention here. Never
/// stored, never exported, not in Telegram: there is nothing to say about it
/// until the conversation is brought back. See
/// `docs/records/2026-10-15-every-claude-background-session-in-the-panel-design.md`.
struct UnloadedSession: Codable, Equatable, Sendable {
    /// `job-claude-<uid>-<job>`, or `thread-codex-<uid>-<thread>`: held by the
    /// job or the thread rather than by a process, so the owner's section and
    /// silence stay with the row for as long as the conversation is there.
    let id: String
    let vendor: AgentVendor

    /// The job's directory, the name `claude attach` takes. Nothing for a
    /// codex thread.
    let jobId: String?

    /// The codex thread, the name `codex resume` takes. Nothing for a job of
    /// Claude Code.
    let threadId: String?

    /// The conversation Claude Code's job goes on with, the id a session
    /// holding a tracker's task is named by (`claude <id>`): the window
    /// finds what the unloaded conversation holds by it. Nothing for a codex
    /// thread, which goes by [threadId], and from a helper too old to say.
    let conversationId: String?
    let name: String?

    /// Where the conversation works, with the owner's home written `~`, as a
    /// session row's `cwd` is and for the same reason.
    let cwd: String
    let cwdBasename: String

    /// The main checkout of the repository [cwd] is a worktree of, as a
    /// session row's `project` is.
    let project: String?

    /// Claude Code's word about the turn, as the job's file spells it: the
    /// conversation ended its turn, waited for the owner's answer, or failed.
    /// A word this build does not know is still sent; the panel says what it
    /// can about it.
    let jobState: String?

    /// When Claude Code last wrote the job's file, which for a job without a
    /// process is the moment it was unloaded.
    let unloadedAt: Date?

    /// The login the conversation goes on with when it is brought back, in the
    /// word a session row says for it (`c1`): the one the job saved. Nothing
    /// when it saved none, or the shared one.
    let accountSlot: String?

    /// The name the owner gave the conversation and Claude Code did not keep,
    /// as a session row's `forgottenName` is.
    let forgottenName: String?

    /// The Claude Code the conversation was last run by, as its job's file
    /// names it. Nothing for codex's, or a file that names none.
    let cliVersion: String?

    /// Whether the conversation is the owner's, by its job or thread on the
    /// list: the key the process that brings it back is known by. The window asks
    /// before it shows a foreign one, as it does for a job running with no
    /// terminal. Nothing from a helper too old to say.
    let own: Bool?

    /// Which conversation of the session's own history this is, as a session
    /// row's `conversation` is: History shows it while the job sleeps and
    /// while Claude Code wakes it, before any process names it. «нужна
    /// быстрая загрузка беседы, хотя бы последних строк, чтобы сразу
    /// показать на экране при возобновлении сессии» (the owner, 2026-11-27).
    let conversation: ConversationMark?

    /// Why the session is ending, and when it said it may be: as a session
    /// row's summary says (`SessionSummary.ending`, task 530). One unloaded
    /// after it finished waits for the owner to read its answer.
    let ending: SessionEnding?
    let readyToEndAt: Date?

    /// Grows with what is kept of what the session changed, as a session
    /// row's `changes`; put as the snapshot is published
    /// (`Snapshot.marking(reviewing:changes:)`).
    var changes: Int?

    /// What it waits for before it goes on by itself, as a session row's
    /// (`AgentSession.resuming`).
    var resuming: ResumeMark?

    init(
        id: String,
        vendor: AgentVendor = .claude,
        jobId: String?,
        threadId: String? = nil,
        conversationId: String? = nil,
        name: String?,
        cwd: String,
        cwdBasename: String,
        project: String? = nil,
        jobState: String?,
        unloadedAt: Date?,
        accountSlot: String? = nil,
        forgottenName: String? = nil,
        cliVersion: String? = nil,
        own: Bool? = nil,
        conversation: ConversationMark? = nil,
        ending: SessionEnding? = nil,
        readyToEndAt: Date? = nil
    ) {
        self.id = id
        self.vendor = vendor
        self.jobId = jobId
        self.threadId = threadId
        self.conversationId = conversationId
        self.name = name
        self.cwd = cwd
        self.cwdBasename = cwdBasename
        self.project = project
        self.jobState = jobState
        self.unloadedAt = unloadedAt
        self.accountSlot = accountSlot
        self.forgottenName = forgottenName
        self.cliVersion = cliVersion
        self.own = own
        self.conversation = conversation
        self.ending = ending
        self.readyToEndAt = readyToEndAt
    }

    /// The same conversation, the owner's or not, and nothing else changed.
    func with(own: Bool) -> UnloadedSession {
        copy(own: own, ending: ending, readyToEndAt: readyToEndAt)
    }

    /// The same conversation with what its session's [summary] says of its
    /// end.
    func with(endingOf summary: SessionSummary?) -> UnloadedSession {
        copy(own: own, ending: summary?.ending, readyToEndAt: summary?.ending == nil ? nil : summary?.readyToEndAt)
    }

    private func copy(own: Bool?, ending: SessionEnding?, readyToEndAt: Date?) -> UnloadedSession {
        var made = UnloadedSession(
            id: id, vendor: vendor, jobId: jobId, threadId: threadId, conversationId: conversationId,
            name: name, cwd: cwd,
            cwdBasename: cwdBasename, project: project, jobState: jobState, unloadedAt: unloadedAt,
            accountSlot: accountSlot, forgottenName: forgottenName, cliVersion: cliVersion, own: own,
            conversation: conversation, ending: ending, readyToEndAt: readyToEndAt
        )
        made.changes = changes
        made.resuming = resuming
        return made
    }

    /// The same conversation with how what it changed grew, by the names in
    /// the store (`ChangeOwner`).
    func marked(changes marks: [String: Int], resuming: [String: ResumeMark] = [:]) -> UnloadedSession {
        var marked = self
        marked.changes = conversation?.changes(in: marks)
        marked.resuming = (vendor == .codex ? threadId ?? conversationId : conversationId)
            .flatMap { resuming["\(vendor.rawValue) \($0.lowercased())"] }
        return marked
    }

    /// The key the conversation is on the owner's list by.
    var ownKey: OwnSessionKey? {
        jobId.map(OwnSessionKey.job) ?? threadId.map(OwnSessionKey.thread)
    }
}

/// Which of Claude Code's background jobs have no process left.
///
/// A job is unloaded when no live process runs it or shows it two cycles
/// running, the way an absence counts everywhere in the helper: the supervisor
/// hands a conversation to a spare process within seconds, and a process can
/// be late to be recognised. It stops being unloaded on the cycle a process
/// names it.
///
/// A job whose conversation a live row already carries is not unloaded either,
/// whatever names the job: `claude -r` brings the same conversation back in a
/// window, and that window is the row.
///
/// The count is of the cycles no process names the job, and the conversation
/// only keeps the row from being drawn. The tracker holds the row of a process
/// that left the scan for one cycle more, and that row carries the
/// conversation; counted as a reason to start again, it left a cycle with no
/// row at all between the process's row and the job's.
///
/// A job whose row closed on the session's own word — `SessionEnd`, which
/// `claude stop` sends — is unloaded the cycle the row closes. That row is not
/// held: the tracker closes it the first cycle its process is missing, and
/// waiting the second cycle here left the same gap with no row. A spare that
/// does take the conversation names the job, and naming outranks the word.
struct UnloadedJobWatch: Sendable {
    var pace = WatchPace()
    private var unnamedFor: [String: Int] = [:]

    mutating func unloaded(
        jobs: [ClaudeJob],
        named: Set<String>,
        conversations: Set<String>,
        ended: Set<String> = []
    ) -> [ClaudeJob] {
        let unnamed = jobs.filter { !named.contains($0.id) }
        let left = pace.gone(Set(unnamed.map(\.id)), counted: &unnamedFor)
        return unnamed.filter { job in
            (left.contains(job.id) || ended.contains(job.id))
                && !(job.sessionID.map(conversations.contains) ?? false)
        }
    }
}
