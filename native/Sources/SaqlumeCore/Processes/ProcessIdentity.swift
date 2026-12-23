#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

struct ProcessIdentity: Codable, Equatable, Hashable, Sendable {
    let pid: Int32
    let startTime: UInt64
    let uid: uid_t

    init(pid: Int32, startTime: UInt64, uid: uid_t) {
        self.pid = pid
        self.startTime = startTime
        self.uid = uid
    }
}

extension ProcessIdentity {
    /// The process as a holder's is written beside its id: pid, start time
    /// and uid, by spaces (task 179, `session_process` of a tracker's item).
    var written: String { "\(pid) \(startTime) \(uid)" }

    /// A process read back from `written`; nil for anything else.
    init?(written: String) {
        let parts = written.split(whereSeparator: \.isWhitespace)
        guard parts.count == 3, let pid = Int32(parts[0]), pid > 0,
              let startTime = UInt64(parts[1]), let uid = uid_t(parts[2])
        else { return nil }
        self.init(pid: pid, startTime: startTime, uid: uid)
    }
}

/// Whether what [held] holds is the caller's: the one rule of a holder that
/// knows its process, for the tracker, the phones and the notes (task 179).
/// A holder is the id of a session and the root of its process; the id
/// changes with `/clear` in the same process, and `/resume` opens the same
/// id in another.
///
/// - The holder's process runs: it is the caller's only from that process,
///   under whatever id — a late call under the id before `/clear`, an early
///   one under the id after. Another process under the same id is a
///   conversation `/resume`d there, and not the holder.
/// - The holder's process is gone: it is the caller's under the same id —
///   the conversation opened again, which takes it up.
/// - No process (a thread on Codex's shared server, a record written before
///   task 179), on the holder's side or the caller's — the owner's words
///   typed for a console's id: by the id, as before.
func heldBy<ID: Equatable>(
    _ held: (id: ID, process: ProcessIdentity?),
    caller: (id: ID, process: ProcessIdentity?),
    running: (ProcessIdentity) -> Bool
) -> Bool {
    guard let process = held.process, caller.process != nil else { return held.id == caller.id }
    if process == caller.process { return true }
    if running(process) { return false }
    return held.id == caller.id
}

extension TrackedAgentSession {
    /// The process a session's calls are of, and what it holds: its root, or nil
    /// for a row of a Codex thread on a shared server, which the tracker
    /// gives a made-up root (pid 0) and whose calls come from the server,
    /// not a process of its own (task 179). Nor for a window onto that
    /// server: its thread's calls come from the server as well, and by the
    /// window's process the new thread of `/new` would hold what the thread
    /// it left at work holds (task 450).
    var ownProcess: ProcessIdentity? { rootIdentity.pid == 0 || onSharedServer ? nil : rootIdentity }
}
