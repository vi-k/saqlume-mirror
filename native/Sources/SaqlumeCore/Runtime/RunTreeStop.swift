#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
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
    /// Whether the process is still the one named. Every member of a tree
    /// is asked before the first signal goes, and the signals then go back
    /// to back: a check between two of them let a shell hear its child's end
    /// before its own TERM, and `wait` answered that end 0, so a stopped
    /// periodic run said it ended well. The check reads `/proc` on Linux,
    /// long enough for that under load (task 109).
    let named: @Sendable (ProcessIdentity) -> Bool
    /// Sends [signal] to the process; [named] has just said it is the one.
    let signal: @Sendable (ProcessIdentity, Int32) -> Void
    /// Runs the work after the delay.
    let later: @Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void

    init(
        table: @escaping @Sendable () -> [ProcessSnapshot]?,
        named: @escaping @Sendable (ProcessIdentity) -> Bool = { _ in true },
        signal: @escaping @Sendable (ProcessIdentity, Int32) -> Void,
        later: @escaping @Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void
    ) {
        self.table = table
        self.named = named
        self.signal = signal
        self.later = later
    }

    static let live = checked { ProcessIdentity.current($0.pid) == $0 }

    /// The kernel's tree, its processes named by [named]: `live`, or a case's
    /// slower check.
    static func checked(_ named: @escaping @Sendable (ProcessIdentity) -> Bool) -> RunTreeStop {
        RunTreeStop(
            table: { try? LibprocProcessProvider().snapshot() },
            named: named,
            signal: { identity, signal in Libc.kill(identity.pid, signal) },
            later: { delay, work in DispatchQueue.global().asyncAfter(deadline: .now() + delay, execute: work) })
    }

    /// [signal] to those of [processes] still named, in their order: every
    /// one asked first, then the signals back to back.
    private func send(_ signal: Int32, to processes: [ProcessIdentity]) {
        Self.send(signal, to: processes, named: named, signal: self.signal)
    }

    private static func send(
        _ signal: Int32, to processes: [ProcessIdentity], named: (ProcessIdentity) -> Bool,
        signal send: (ProcessIdentity, Int32) -> Void
    ) {
        for process in processes.filter(named) { send(process, signal) }
    }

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
        send(SIGTERM, to: tree)
        let standing = Set(processes.filter(\.stopped).map(\.identity))
        send(SIGCONT, to: tree.filter(standing.contains))
        let table = self.table
        let named = self.named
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
            Self.send(SIGKILL, to: living, named: named, signal: signal)
        }
        return Set(tree)
    }

    /// KILL to [root]'s tree but [sparing], now: the second press.
    func kill(_ root: ProcessIdentity, sparing: Set<ProcessIdentity> = []) {
        guard let processes = table() else { return }
        send(SIGKILL, to: Self.tree(of: root, in: processes).filter { !sparing.contains($0) })
    }

    /// The root's tree, and the trees of its group's members the root no
    /// longer parents (adopted by launchd, or on Linux the user's `systemd`),
    /// the deepest first.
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
