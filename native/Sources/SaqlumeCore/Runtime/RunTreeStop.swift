#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
import Foundation

/// The one way a command's tree goes out (task 152): TERM to the root and
/// every process below it by a fresh table, the deepest first; after the
/// grace, KILL to whatever of that tree still lives, with what it started
/// meanwhile. A kill of the command's group alone does not reach a child
/// with a group of its own (a job under `set -m`), whose trap of TERM never
/// runs when its parent is killed outright. The limit, a close, a helper
/// restarted and an interruption all take this path.
struct RunTreeStop: Sendable {
    static let grace: TimeInterval = 30

    /// The processes now; nil when the table could not be read.
    let table: @Sendable () -> [ProcessSnapshot]?
    /// Sends [signal] to the process if it is still the one named.
    let signal: @Sendable (ProcessIdentity, Int32) -> Void
    /// Runs the work after the delay.
    let later: @Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void

    static let live = RunTreeStop(
        table: { try? LibprocProcessProvider().snapshot() },
        signal: { identity, signal in
            guard ProcessIdentity.current(identity.pid) == identity else { return }
            Libc.kill(identity.pid, signal)
        },
        later: { delay, work in DispatchQueue.global().asyncAfter(deadline: .now() + delay, execute: work) })

    /// TERM to [root]'s tree but [sparing], CONT after it to what stands —
    /// a stopped process hears no TERM till it goes on — and KILL after
    /// [grace] to what is left, whether the root itself still lives. The
    /// processes told.
    @discardableResult
    func stop(
        _ root: ProcessIdentity, grace: TimeInterval = Self.grace, sparing: Set<ProcessIdentity> = []
    ) -> Set<ProcessIdentity> {
        guard let processes = table() else { return [] }
        let tree = Self.tree(of: root, in: processes).filter { !sparing.contains($0) }
        guard !tree.isEmpty else { return [] }
        for process in tree { signal(process, SIGTERM) }
        let standing = Set(processes.filter(\.stopped).map(\.identity))
        for process in tree where standing.contains(process) { signal(process, SIGCONT) }
        let table = self.table
        let signal = self.signal
        later(grace) {
            let fresh = table() ?? []
            var seen = sparing
            var living: [ProcessIdentity] = []
            for member in tree {
                for process in LiveHelperDaemon.runTree(of: member, in: fresh) where seen.insert(process).inserted {
                    living.append(process)
                }
            }
            for process in living { signal(process, SIGKILL) }
        }
        return Set(tree)
    }

    /// KILL to [root]'s tree but [sparing], now: the second press.
    func kill(_ root: ProcessIdentity, sparing: Set<ProcessIdentity> = []) {
        guard let processes = table() else { return }
        for process in Self.tree(of: root, in: processes) where !sparing.contains(process) {
            signal(process, SIGKILL)
        }
    }

    /// The root's tree, and the trees of its group's members the root no
    /// longer parents (adopted by launchd), the deepest first.
    static func tree(of root: ProcessIdentity, in processes: [ProcessSnapshot]) -> [ProcessIdentity] {
        guard processes.contains(where: { $0.identity == root }) else { return [] }
        var seen = Set<ProcessIdentity>()
        var found: [ProcessIdentity] = []
        func add(_ top: ProcessIdentity) {
            for process in LiveHelperDaemon.runTree(of: top, in: processes) where seen.insert(process).inserted {
                found.append(process)
            }
        }
        add(root)
        for process in processes where process.processGroupID == root.pid
            && process.identity.startTime >= root.startTime && !seen.contains(process.identity)
        {
            add(process.identity)
        }
        return found
    }
}
