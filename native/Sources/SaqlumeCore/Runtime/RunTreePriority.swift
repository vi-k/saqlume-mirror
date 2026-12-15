import Foundation

/// Lowers the priority of runs' trees and gives it back (task 152, R19):
/// the kernel's background band, which a process may leave without root,
/// unlike `nice`.
///
/// The band of another process cannot be read back (`getpriority` answers 0
/// for it too), so nothing here asks: a lowered tree is lowered again at
/// every settling, and one given back is told so several times over. What
/// was lowered is remembered by process: a server the command left behind
/// is in no tree of its root's, and would stay lowered for good.
actor RunTreePriority {
    /// A child is born with its parent's band: one born as its parent was
    /// told is found by the next look, and its own by the one after.
    static let raises = 3

    private let table: @Sendable () -> [ProcessSnapshot]?
    private let lower: @Sendable (ProcessIdentity, Bool) -> Void
    /// By root, the processes of its tree told to run lowered.
    private var lowered: [ProcessIdentity: Set<ProcessIdentity>] = [:]
    /// The roots the helper before left lowered, as they were first told.
    private var before: Set<ProcessIdentity> = []
    private var raising: [ProcessIdentity: (looks: Int, told: Set<ProcessIdentity>)] = [:]

    init(
        table: @escaping @Sendable () -> [ProcessSnapshot]?,
        lower: @escaping @Sendable (ProcessIdentity, Bool) -> Void
    ) {
        self.table = table
        self.lower = lower
    }

    /// The trees of [roots] are to run lowered, and no other. Those of
    /// [left] were lowered by the helper before this one, which told nobody
    /// but their runs' folders: given back once, unless they are to go on so.
    func settle(_ roots: Set<ProcessIdentity>, left: Set<ProcessIdentity> = []) {
        for root in left where before.insert(root).inserted { lowered[root] = lowered[root] ?? [] }
        before.formIntersection(left)
        for (root, told) in lowered where !roots.contains(root) {
            raising[root] = (Self.raises, told)
            lowered[root] = nil
        }
        for root in roots { lowered[root] = lowered[root] ?? raising.removeValue(forKey: root)?.told ?? [] }
        guard !lowered.isEmpty || !raising.isEmpty, let processes = table() else { return }
        for (root, left) in raising {
            for process in Self.trees(root, left.told, in: processes) { lower(process, false) }
            raising[root] = left.looks > 1 ? (left.looks - 1, left.told) : nil
        }
        for (root, told) in lowered {
            let tree = Self.trees(root, told, in: processes)
            for process in tree { lower(process, true) }
            lowered[root] = tree
        }
    }

    /// The tree of [root] and those of the processes [told] that still live.
    private static func trees(
        _ root: ProcessIdentity, _ told: Set<ProcessIdentity>, in processes: [ProcessSnapshot]
    ) -> Set<ProcessIdentity> {
        told.reduce(into: Set(RunTreeStop.tree(of: root, in: processes))) {
            $0.formUnion(LiveHelperDaemon.runTree(of: $1, in: processes))
        }
    }
}
