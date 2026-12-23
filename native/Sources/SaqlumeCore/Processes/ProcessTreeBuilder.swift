#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

struct ProcessTreeAggregate: Equatable, Sendable {
    let root: ProcessIdentity
    let identities: [ProcessIdentity]
    let totalCPUPercent: MachineCPUShare
    let totalResidentBytes: UInt64
    let executableHistogram: [String: Int]

    init(
        root: ProcessIdentity,
        identities: [ProcessIdentity],
        totalCPUPercent: MachineCPUShare,
        totalResidentBytes: UInt64,
        executableHistogram: [String: Int]
    ) {
        self.root = root
        self.identities = identities
        self.totalCPUPercent = totalCPUPercent
        self.totalResidentBytes = totalResidentBytes
        self.executableHistogram = executableHistogram
    }
}

/// Where the tree the kernel draws is not whose work a process is.
///
/// Codex's shared server hangs under the window that happened to start it and
/// runs the threads of every window, so the parent a process has is no answer
/// for what runs under it. A detached process belongs to no tree it hangs
/// under, and neither does anything below it; an adopted one leaves the tree it
/// hangs under for its adopter's, with everything below it. See
/// `docs/records/2026-09-27-a-codex-session-behind-the-shared-server-design.md`.
struct ProcessTreeShape: Equatable, Sendable {
    let detached: Set<ProcessIdentity>
    let adoptions: [ProcessIdentity: ProcessIdentity]

    /// Codex's shared servers. What hangs under one and names no thread —
    /// an MCP server it started for a thread — speaks for whichever thread
    /// its request names (`CallerSession`).
    let threadServers: Set<ProcessIdentity>

    /// The window showing each thread, for a thread one window alone shows.
    let rootByThread: [String: ProcessIdentity]

    /// The row of each thread no window shows. Nothing runs under it, so no
    /// process is moved there; only a caller naming the thread is placed in
    /// it (`CallerSession`).
    let rowByThread: [String: ProcessIdentity]

    /// The folder of each such row, as the server wrote its thread down: the
    /// row is no process, and has none to be asked for it (task 450).
    let rowFolders: [ProcessIdentity: String]

    /// What the walk down from the servers read of each process it passed:
    /// the direct children of a server and what is under one that names no
    /// thread. The watch of runs tells a command from a service by it
    /// (task 150) and reads nothing of these again.
    let environments: [ProcessIdentity: RunEnvironment]

    init(
        detached: Set<ProcessIdentity> = [],
        adoptions: [ProcessIdentity: ProcessIdentity] = [:],
        threadServers: Set<ProcessIdentity> = [],
        rootByThread: [String: ProcessIdentity] = [:],
        rowByThread: [String: ProcessIdentity] = [:],
        rowFolders: [ProcessIdentity: String] = [:],
        environments: [ProcessIdentity: RunEnvironment] = [:]
    ) {
        self.detached = detached
        self.adoptions = adoptions
        self.threadServers = threadServers
        self.rootByThread = rootByThread
        self.rowByThread = rowByThread
        self.rowFolders = rowFolders
        self.environments = environments
    }

    /// The tree as the kernel draws it.
    static let plain = ProcessTreeShape()

    /// The folder a session works in, by its [root]: the process's among
    /// [processes], or a thread's own row's.
    func folder(of root: ProcessIdentity, among processes: [ProcessSnapshot]) -> String? {
        processes.first { $0.identity == root }?.cwd ?? rowFolders[root]
    }
}

struct ProcessTreeBuilder: Sendable {
    private struct PIDOwner: Hashable {
        let pid: Int32
        let uid: uid_t
    }

    private let processByIdentity: [ProcessIdentity: ProcessSnapshot]
    private let childrenByParent: [ProcessIdentity: [ProcessIdentity]]

    init(processes: [ProcessSnapshot], shape: ProcessTreeShape = .plain) {
        let snapshotsByIdentity = Dictionary(grouping: processes, by: \.identity)
        let uniqueProcesses = snapshotsByIdentity.compactMapValues { snapshots in
            snapshots.count == 1 ? snapshots[0] : nil
        }
        processByIdentity = uniqueProcesses

        let identitiesByPID = Dictionary(grouping: processes) {
            PIDOwner(pid: $0.identity.pid, uid: $0.identity.uid)
        }
        let unambiguousParents = identitiesByPID.compactMapValues { snapshots -> ProcessIdentity? in
            guard snapshots.count == 1 else { return nil }
            return snapshots[0].identity
        }

        var children: [ProcessIdentity: [ProcessIdentity]] = [:]
        for process in processes where snapshotsByIdentity[process.identity]?.count == 1 {
            if shape.detached.contains(process.identity) { continue }
            // Without the start-time rule below: a thread resumed in a window
            // opened after its command began is still that window's thread.
            if let adopter = shape.adoptions[process.identity] {
                if uniqueProcesses[adopter] != nil, adopter != process.identity {
                    children[adopter, default: []].append(process.identity)
                }
                continue
            }
            let parentOwner = PIDOwner(pid: process.parentPID, uid: process.identity.uid)
            guard let parentIdentity = unambiguousParents[parentOwner],
                  let parent = uniqueProcesses[parentIdentity],
                  process.identity.startTime >= parent.identity.startTime else {
                continue
            }
            children[parentIdentity, default: []].append(process.identity)
        }
        childrenByParent = children
    }

    /// The processes directly under this one, as this builder's shape has them.
    func children(of identity: ProcessIdentity) -> [ProcessIdentity] {
        childrenByParent[identity] ?? []
    }

    func aggregate(root: ProcessIdentity) -> ProcessTreeAggregate? {
        guard processByIdentity[root] != nil else { return nil }

        var pending = [root]
        var visited = Set<ProcessIdentity>()
        var identities: [ProcessIdentity] = []
        var totalCPUPercent = MachineCPUShare(percent: 0)
        var totalResidentBytes: UInt64 = 0
        var executableHistogram: [String: Int] = [:]

        while !pending.isEmpty {
            let identity = pending.removeFirst()
            guard visited.insert(identity).inserted,
                  let process = processByIdentity[identity],
                  process.identity.uid == root.uid else {
                continue
            }

            identities.append(identity)
            totalCPUPercent = totalCPUPercent + process.cpuPercent
            let (residentSum, overflow) = totalResidentBytes.addingReportingOverflow(
                process.residentBytes
            )
            totalResidentBytes = overflow ? UInt64.max : residentSum
            executableHistogram[process.basename, default: 0] += 1
            pending.append(contentsOf: childrenByParent[identity] ?? [])
        }

        return ProcessTreeAggregate(
            root: root,
            identities: identities,
            totalCPUPercent: totalCPUPercent,
            totalResidentBytes: totalResidentBytes,
            executableHistogram: executableHistogram
        )
    }
}
