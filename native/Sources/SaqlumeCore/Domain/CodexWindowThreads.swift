import Foundation

/// The thread each Codex window showed at the last cycle, to tell when the
/// same window goes on under another thread.
///
/// `/new` and `/resume` give a running Codex window another thread, and the
/// window's row, which is the process's, stays. A Codex holder is named by
/// the thread of the call, so a phone leased under the old thread stayed
/// with it: the guard refused the window's new thread its own phone, and the
/// panel called the holder ended.
///
/// The thread a window shows is the one the tree shape places it on
/// (`ProcessTreeShape.rootByThread`), and nothing else. For a window onto
/// Codex's shared server that is the window's own thread among those the
/// server holds — a subagent's and a guardian review's are no window's
/// there (`CodexSessionNameReader.threads(loadedBy:vendor:)`). The row's
/// session id is not asked: a window with a server of its own holds the
/// locks of its subagents and its guardian reviews beside its own, and an
/// event of a subagent's binds the row to the subagent's thread, so by the
/// id a subagent at work would look like `/new` and take its parent's phone.
/// Such a window is placed on all its threads at once and never moves; its
/// old thread's phone goes the way of any holder gone `goneGrace`.
///
/// A window placed on no thread, or on more than one, in a cycle keeps the
/// one it last showed alone: a change is told only from one thread to
/// another. Right after `/new` the window shows none until Codex writes the
/// new thread down at its first turn, or the thread's hook binds the window
/// to it; the move comes with the first cycle that places it there. An old
/// thread something else still shows — another window, a row of its own on
/// the shared server — is a conversation still there, and keeps what it
/// holds. A window gone from the cycle is forgotten.
///
/// So is the thread a window left at work: it has a row of its own from the
/// first cycle after `/new`, while the window shows none yet (task 450).
/// Remembered on, it would be handed over by a helper restarted before Codex
/// wrote the new thread down: read back from disk, a window moves even from a
/// thread with a row.
///
/// The memory is kept on disk too (`022_codex_window_threads.sql`): a helper
/// restarted after Codex wrote the new thread down and before a cycle saw it
/// there would otherwise know the new thread only, and leave what the old
/// one held to a thread nobody runs (tool/tracker_model, `codex_restart`).
/// The window is the same process after the restart, and its identity the
/// same key.
///
/// A window read back from disk moves even when its old thread has a row of
/// its own, until a cycle first sees it alone on a thread. The shared server
/// keeps the old thread loaded for a minute after `/new`, and a tracker that
/// still knows the window was on it leaves it the window's; a tracker just
/// started does not know that, and gives the thread a row. Left to the row,
/// the old thread kept what it held until the server let it go, and then
/// nobody ran it (case
/// `testACodexLeaseFollowsItsWindowToANewThreadAcrossARestartOfTheHelper`).
struct CodexWindowThreads: Equatable, Sendable {
    typealias Move = ClaudeRowConversations.Move

    private var threads: [ProcessIdentity: String] = [:]
    /// The windows read back from disk that no cycle has seen alone on a
    /// thread since.
    private var restored: Set<ProcessIdentity> = []

    init() {}

    /// The memory read back at a start.
    init(restoring threads: [ProcessIdentity: String]) {
        self.threads = threads
        self.restored = Set(threads.keys)
    }

    /// Window to the thread it last showed alone: what the disk keeps.
    var remembered: [ProcessIdentity: String] { threads }

    /// What to write to bring `disk` up to this memory.
    func changes(since disk: [ProcessIdentity: String]) -> CodexWindowThreadChanges {
        CodexWindowThreadChanges(
            remembered: threads.filter { disk[$0.key] != $0.value },
            forgotten: Set(disk.keys).subtracting(threads.keys))
    }

    /// The windows that went on under another thread since the last call,
    /// and the memory brought up to this cycle. The threads are compared,
    /// and told, in lower case, as Codex writes them and a holder is named.
    mutating func moves(windows: [ProcessIdentity], shape: ProcessTreeShape) -> [Move] {
        var shown: [ProcessIdentity: Set<String>] = [:]
        for (thread, root) in shape.rootByThread {
            shown[root, default: []].insert(thread.lowercased())
        }
        let rows = Set(shape.rowByThread.values)
        let rowThreads = Set(shape.rowByThread.keys.map { $0.lowercased() })
        var moves: [Move] = []
        var next: [ProcessIdentity: String] = [:]
        var stillRestored: Set<ProcessIdentity> = []
        for window in windows where !rows.contains(window) {
            guard let now = shown[window], now.count == 1, let thread = now.first else {
                if let old = threads[window], rowThreads.contains(old), !restored.contains(window) { continue }
                next[window] = threads[window]
                if restored.contains(window) { stillRestored.insert(window) }
                continue
            }
            if let old = threads[window], old != thread,
               restored.contains(window) || !rowThreads.contains(old),
               !shown.contains(where: { $0.key != window && $0.value.contains(old) }),
               !moves.contains(where: { $0.from == old }) {
                moves.append(Move(from: old, to: thread, process: window))
            }
            next[window] = thread
        }
        threads = next
        restored = stillRestored
        return moves
    }
}

/// The windows written and the windows deleted to bring the disk's copy of
/// `CodexWindowThreads` up to the memory, in one transaction.
struct CodexWindowThreadChanges: Equatable, Sendable {
    var remembered: [ProcessIdentity: String] = [:]
    var forgotten: Set<ProcessIdentity> = []

    var isEmpty: Bool { remembered.isEmpty && forgotten.isEmpty }
}
