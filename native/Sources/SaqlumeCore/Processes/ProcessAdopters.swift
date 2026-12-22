#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// The processes that adopt an orphan: whose child a process becomes when its
/// parent dies under it.
///
/// On the Mac that is launchd, process 1, alone. On Linux process 1 adopts
/// only outside the user's session: inside it the user's service manager,
/// `systemd --user`, is a child subreaper, and every process of the session
/// descends from it, so a session's orphan goes to it rather than to process 1
/// (measured on Fedora under Plasma, task 428). The manager is told by its
/// name and its user, the helper's own: another user's `systemd`, such as the
/// login screen's, adopts none of ours.
///
/// The manager is not in the table of our own processes: it makes itself
/// undumpable, its `/proc/<pid>/exe` is closed even to its own user, and the
/// table takes it for another user's. So it is looked for among the parents
/// of our processes, by its `comm` and `Uid:`, which stay open (measured on
/// the stand, the probe of task 428).
struct ProcessAdopters: Equatable, Sendable {
    let pids: Set<Int32>

    /// Launchd alone, for a cycle that read no processes.
    static let processOne = ProcessAdopters(pids: [1])

    /// A process's name and effective user, by pid, or nothing for one gone.
    typealias Lookup = @Sendable (Int32) -> (name: String, uid: uid_t)?

    init(pids: Set<Int32>) {
        self.pids = pids
    }

    /// The adopters of [processes]: process 1 and, where [userManagers],
    /// each parent of theirs named `systemd` of [uid] other than process 1,
    /// as [lookup] names it.
    init(
        processes: [ProcessSnapshot],
        uid: uid_t = getuid(),
        userManagers: Bool = Self.userManagersAdopt,
        lookup: Lookup = Self.systemLookup
    ) {
        var pids: Set<Int32> = [1]
        if userManagers {
            for parent in Set(processes.map(\.parentPID)) where parent > 1 {
                if let found = lookup(parent), found.name == "systemd", found.uid == uid {
                    pids.insert(parent)
                }
            }
        }
        self.pids = pids
    }

    /// Whether the user's service manager adopts orphans here: on Linux.
    static var userManagersAdopt: Bool {
        #if os(Linux)
        true
        #else
        false
        #endif
    }

    /// `comm` and `Uid:` of `/proc/<pid>` on Linux; nothing elsewhere.
    static let systemLookup: Lookup = { pid in
        #if os(Linux)
        let proc = ProcFileSystem()
        guard let stat = proc.stat(of: pid), let uid = proc.effectiveUID(of: pid) else { return nil }
        return (stat.name, uid)
        #else
        return nil
        #endif
    }

    /// Whether [process]'s parent is an adopter: its own parent died under
    /// it, or it was started by one.
    func adopted(_ process: ProcessSnapshot) -> Bool {
        pids.contains(process.parentPID)
    }

    func contains(_ pid: Int32) -> Bool {
        pids.contains(pid)
    }
}
