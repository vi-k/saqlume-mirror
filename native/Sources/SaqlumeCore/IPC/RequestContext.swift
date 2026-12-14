import Foundation

/// What the socket knows about one request beyond its payload.
///
/// The caller's process is the only thing that can tell an agent's own call from
/// anyone else's: a route that acts for an agent session maps this process to
/// that session, and the payload cannot be trusted to name it.
struct RequestContext: Sendable, Equatable {
    /// The process on the other end of the socket, or `nil` when the kernel
    /// would not say or there is no socket.
    ///
    /// The whole identity and not the pid: it is read once when the connection
    /// is accepted and serves every request on it, and a connection can outlive
    /// the process that opened it while its number goes to another. A route
    /// compares this against the process table of its own moment, and a pid
    /// there with another start time is not the caller.
    let callerIdentity: ProcessIdentity?

    /// Whether the request was made inside the helper's own process, with no
    /// socket and so no one to name. Only tests make such a request; every
    /// request in production comes through the socket.
    let isInProcess: Bool

    /// The Codex thread an agent's request says it is made for, when it says.
    ///
    /// Codex's MCP server for a thread runs under the shared server, not under
    /// the window showing the thread, so its process alone names no session.
    /// The payload's word is heard only for such a caller (`CallerSession`).
    let thread: String?

    /// The socket's number for the connection the request came on, the same
    /// for every request of it and never given to another while the helper
    /// runs; nil with no socket. The load desk counts its requests by it,
    /// and the socket says when the connection ends
    /// (`HelperRequestHandling.connectionClosed`).
    let connection: UInt64?

    init(callerIdentity: ProcessIdentity?, thread: String? = nil, connection: UInt64? = nil) {
        self.callerIdentity = callerIdentity
        self.thread = thread
        self.connection = connection
        isInProcess = false
    }

    private init(inProcess: Void) {
        callerIdentity = nil
        thread = nil
        connection = nil
        isInProcess = true
    }

    /// The same request, said to be made for `thread`.
    func naming(thread: String) -> RequestContext {
        isInProcess
            ? self : RequestContext(callerIdentity: callerIdentity, thread: thread, connection: connection)
    }

    /// The same request, come on connection `connection`.
    func on(connection: UInt64) -> RequestContext {
        isInProcess
            ? self : RequestContext(callerIdentity: callerIdentity, thread: thread, connection: connection)
    }

    /// For a peer that cannot be named. It is no one's: no route lends it
    /// anything a session needs, and none of the owner's locks opens to it, so
    /// a call that forgets its context is refused rather than let through.
    static let unknown = RequestContext(callerIdentity: nil)

    /// For a request the helper's own process makes, which the owner's locks
    /// trust as they trust the window. Written out where it is meant, never a
    /// default: it is the one context that opens a lock without a name.
    static let inProcess = RequestContext(inProcess: ())
}
