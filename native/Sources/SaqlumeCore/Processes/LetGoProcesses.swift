import Foundation

/// Which processes a session let go: claimed by one, no session themselves,
/// and taken in by an adopter (`ProcessAdopters`: launchd, or on Linux the
/// user's `systemd`) when their parent died. One judge for the list of
/// processes, which marks an orphan by it, and for the load block, which
/// counts such a build daemon to no session (task 606).
struct LetGoProcesses: Sendable {
    let adopters: ProcessAdopters
    let sessionRoots: Set<ProcessIdentity>
    let membership: DescendantMembership
    let buildDaemons: [ProcessIdentity: BuildDaemonKind]
    let byPID: [Int32: ProcessSnapshot]

    /// Only our own can be, and the root of a session never is, whoever its
    /// parent is.
    func isLetGo(_ process: ProcessSnapshot) -> Bool {
        adopters.adopted(process) && !sessionRoots.contains(process.identity)
            && membership.sessionID(of: process.identity) != nil
    }

    /// A build daemon is let go with the one that started it, too: Gradle
    /// starts the Kotlin daemon as its child, and a later build may, which
    /// no session claims (task 524).
    func isOrphan(_ process: ProcessSnapshot) -> Bool {
        if isLetGo(process) { return true }
        guard buildDaemons[process.identity] != nil, !sessionRoots.contains(process.identity) else {
            return false
        }
        var seen: Set<Int32> = [process.identity.pid]
        var above = process.parentPID
        while seen.insert(above).inserted, let ancestor = byPID[above] {
            if buildDaemons[ancestor.identity] != nil, isLetGo(ancestor) { return true }
            above = ancestor.parentPID
        }
        return false
    }
}
