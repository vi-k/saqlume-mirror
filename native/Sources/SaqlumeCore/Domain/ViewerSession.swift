import Foundation

/// A tab that shows the conversations Claude Code's supervisor runs and holds
/// none of its own: `claude agents`, `claude attach`, or a window that sent its
/// conversation to the background. It is a row while it stands in its list, or
/// in a conversation its trace did not name; in one it named, its tab is that
/// conversation's and it is no row.
///
/// A row the owner works in, and nothing to call them from: no state, no
/// attention, no load worth a rule, nothing to stop. Its own list rather than
/// a session, for the reason an unloaded conversation is: every field a
/// session row holds on to would be an invention here. Never stored, never
/// exported, not in Telegram. See
/// `docs/records/2026-10-15-what-a-claude-viewer-shows-design.md`.
struct ViewerSession: Codable, Equatable, Sendable {
    /// `viewer-<vendor>-<uid>-<pid>-<start>`: held by the process.
    let id: String
    let vendor: AgentVendor

    /// `claude agents` or `claude attach`, as the tab was started; a window
    /// that sent its conversation to the background is `claude agents`, the
    /// list it goes back to.
    let name: String
    let pid: Int32
    let startedAt: Date

    /// The terminal the viewer runs in, which a press on the row goes to.
    let tty: String

    /// The leader of the session `tty` belongs to: see `AgentSession.ttyLeader`.
    let ttyLeader: Int32?

    /// Where the viewer was started, with the owner's home written `~`, as
    /// a session row's `cwd` is and for the same reason.
    let cwd: String
    let cwdBasename: String

    /// Whether the viewer is in a conversation its trace did not name, rather
    /// than in its list.
    let inConversation: Bool

    /// Stopped, as Ctrl+Z in its tab stops it, and showing nothing until `fg`.
    let stopped: Bool

    /// The login the viewer was started with, in the word a session row says
    /// it in (`c2`); nothing for the default one. The owner's word of
    /// 2026-10-21, «да, напиши на ряду».
    let accountSlot: String?

    init(
        id: String,
        vendor: AgentVendor = .claude,
        name: String,
        pid: Int32,
        startedAt: Date,
        tty: String,
        ttyLeader: Int32? = nil,
        cwd: String,
        cwdBasename: String,
        inConversation: Bool,
        stopped: Bool = false,
        accountSlot: String? = nil
    ) {
        self.id = id
        self.vendor = vendor
        self.name = name
        self.pid = pid
        self.startedAt = startedAt
        self.tty = tty
        self.ttyLeader = ttyLeader
        self.cwd = cwd
        self.cwdBasename = cwdBasename
        self.inConversation = inConversation
        self.stopped = stopped
        self.accountSlot = accountSlot
    }
}
