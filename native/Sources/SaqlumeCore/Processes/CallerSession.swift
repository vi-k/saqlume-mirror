#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// Which agent session a calling process runs in, if any.
///
/// What `run_in_app` asks before it lends the app's permissions: the caller is
/// whoever is on the other end of the helper's socket, and any program of the
/// owner's can open that socket. So the answer is a claim about the process
/// tree and it is made strictly — a doubt is «none», never a guess. A false
/// «yes» hands the app's macOS permissions to a stranger.
enum CallerSession {
    /// The session whose process the caller is, or whose work started it, and
    /// nothing for a process that stands outside every session.
    ///
    /// The caller is named by its whole identity, and the table has to hold that
    /// very process under its pid: the identity was read when the connection
    /// was accepted and the table is read for this request, and a connection can
    /// outlive the process that opened it while its pid goes to another one,
    /// possibly one inside a session. A pid with another start time is not the
    /// caller, and what stands under it is not asked about.
    ///
    /// The climb is the one the tracker makes for a parent session
    /// (`SessionTracker.above`): through the parent the kernel draws, except
    /// where the shape moved the process to an adopter or cut it off, so a job
    /// of Codex's shared server counts for the window running its thread and
    /// not for the window that happened to start the server. It stops after
    /// `SessionTracker.ancestorWalkLimit` steps, since a table that was not
    /// collected in an instant may hold a parent that already belongs to
    /// somebody else.
    ///
    /// A session is recognised by its whole root identity, start time included:
    /// a pid the system handed on to a stranger after the agent ended is not the
    /// agent. For the same reason a pid the table holds twice is no process
    /// at all — the table cannot say which of the two the number means — and a
    /// step up to a parent that started after its child is no step: a child never
    /// starts before its parent, so that number was handed on. Steps the shape
    /// made are exempt, as in `ProcessTreeBuilder`: a thread resumed in a window
    /// opened after its command began is still that window's thread.
    ///
    /// The session's own process counts as inside it: the agent itself may call.
    /// When several sessions name one root process, the one with the smallest
    /// identifier answers, so the same table always gives the same answer.
    ///
    /// Computed from the table it is given, every time; nothing is remembered
    /// between calls.
    ///
    /// `thread` is the Codex thread the request says it is made for, and it
    /// counts only for a caller under Codex's shared server (`place`).
    static func find(
        caller: ProcessIdentity,
        thread: String? = nil,
        in processes: [ProcessSnapshot],
        sessions: [TrackedAgentSession],
        shape: ProcessTreeShape
    ) -> TrackedAgentSession? {
        if case let .session(session) = place(
            caller: caller, thread: thread, in: processes, sessions: sessions, shape: shape
        ) {
            return session
        }
        return nil
    }

    /// Where a caller stands in the process tree.
    enum Place: Equatable {
        /// Inside this session.
        case session(TrackedAgentSession)
        /// Under Codex's shared server and in no session there, with no thread
        /// named or none a window shows.
        case threadServer
        /// Outside every session.
        case nowhere
        /// Under an agent's process the last cycle did not see, before any
        /// session on the way up: a session started a moment ago, which the
        /// next cycle tells from a tool of the agent's binary. Until then the
        /// caller is in no session the helper can name, and the one above
        /// is not its own.
        case unsettled
    }

    /// `find`, and for a caller found under Codex's shared server with no
    /// session on the way, what it is there.
    ///
    /// Codex 0.163 starts a thread's MCP servers under its shared server, with
    /// no word of the thread in their environment, and every tool call it
    /// makes names the thread in `_meta.threadId`. Such a caller is taken at
    /// that word: the session is the window that shows the thread
    /// (`ProcessTreeShape.rootByThread`), or the thread's own row when no
    /// window does (`rowByThread`). Only a caller that reached the server
    /// without passing a window: a command a thread runs names its thread in
    /// its environment and was moved under its window already, so it never
    /// gets here. The word is trusted as far as a program the owner put in
    /// Codex's MCP servers is: such a program could name another thread. See
    /// `docs/records/2026-10-22-own-codex-session-design.md`.
    ///
    /// `judged` is every process the last cycle's table held, the cycle the
    /// sessions come from, and nothing where that is not known. A process
    /// running an agent's binary that the cycle did not see stops the climb
    /// (`unsettled`): the climb would pass it as no session and reach the
    /// session that started it. On 2026-11-21 `claude -p` started from a
    /// session's shell read that session's tracker for its first seconds,
    /// and would have written there under its name. A process the cycle saw
    /// and left out is walked past, as before: the tracker judged it.
    static func place(
        caller: ProcessIdentity,
        thread: String?,
        in processes: [ProcessSnapshot],
        sessions: [TrackedAgentSession],
        shape: ProcessTreeShape,
        judged: Set<ProcessIdentity>? = nil
    ) -> Place {
        var sessionsByRoot: [ProcessIdentity: TrackedAgentSession] = [:]
        for session in sessions {
            if let known = sessionsByRoot[session.rootIdentity], known.id <= session.id { continue }
            sessionsByRoot[session.rootIdentity] = session
        }

        var processesByPID: [Int32: ProcessSnapshot] = [:]
        var ambiguous = Set<Int32>()
        for process in processes {
            let number = process.identity.pid
            if processesByPID.updateValue(process, forKey: number) != nil { ambiguous.insert(number) }
        }
        for number in ambiguous { processesByPID[number] = nil }

        guard var current = processesByPID[caller.pid], current.identity == caller else {
            return .nowhere
        }
        func unjudgedAgent(_ process: ProcessSnapshot) -> Bool {
            guard let judged, !judged.contains(process.identity),
                  let path = process.resolvedExecutablePath else { return false }
            return AgentRecognizer.isAgentsBinary(path: path)
        }

        if let own = sessionsByRoot[current.identity] { return .session(own) }
        if unjudgedAgent(current) { return .unsettled }
        for _ in 0..<SessionTracker.ancestorWalkLimit {
            guard let parent = SessionTracker.above(
                current, among: processesByPID, shape: shape
            ) else {
                return .nowhere
            }
            if shape.adoptions[current.identity] == nil,
               parent.identity.startTime > current.identity.startTime {
                return .nowhere
            }
            if let session = sessionsByRoot[parent.identity] { return .session(session) }
            if unjudgedAgent(parent) { return .unsettled }
            if shape.threadServers.contains(parent.identity) {
                guard let thread,
                      let root = shape.rootByThread[thread] ?? shape.rowByThread[thread],
                      let session = sessionsByRoot[root] else { return .threadServer }
                return .session(session)
            }
            current = parent
        }
        return .nowhere
    }
}
