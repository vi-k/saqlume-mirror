#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// What is to stand: a request of the load desk, its run's tree, or a
/// periodic run, its whole command.
enum FreezeWant: Hashable, Sendable {
    case entry(String)
    case run(RunKey)
}

/// A run whose wrapper's connection ended while the wrapper's process may
/// live on: left as it is till it comes back.
struct PartedRun: Hashable, Sendable {
    let root: ProcessIdentity
    let keeper: ProcessIdentity
}

/// What is to stand now, as the load desk and the desk of periodic tasks
/// say it.
struct FreezeWorld: Equatable, Sendable {
    struct Standing: Equatable, Sendable {
        let want: FreezeWant
        let root: ProcessIdentity
    }

    var standing: [Standing] = []
    /// The wrappers with a connection to the desk: each lets its lock go by
    /// the desk's word, and one frozen would not. What runs below them
    /// stands.
    var keepers: Set<ProcessIdentity> = []
    var parted: [PartedRun] = []
    /// The runs that came back holding their places, by token: after a new
    /// helper began their trees may stand from the one before.
    var back: [String: ProcessIdentity] = [:]

    /// The commands of periodic runs that are to stand, and those [adopted]
    /// from the helper before this one (task 357). [pastGrace]: the wrappers
    /// inside have had time to come back to the desk.
    mutating func add(_ commands: [Standing], adopted: [RunKey: AdoptedTree], pastGrace: Bool) {
        var commands = commands
        if pastGrace {
            // What stands of them stands by the hand of the helper before; a
            // request parked inside has come back and says itself that it
            // stands.
            for (run, tree) in adopted { back["\(run.project) \(run.run)"] = tree.root }
        } else {
            // Not touched either way till then: a wrapper frozen before it
            // came back would be lost to the desk.
            let roots = Set(adopted.values.map(\.root))
            commands.removeAll { roots.contains($0.root) }
        }
        // Whole commands first: their trees stand from the root down.
        standing = commands + standing
    }
}

/// What a settling found.
struct FreezeOutcome: Equatable, Sendable {
    /// What could not be stopped, and goes on whole.
    var refused: Set<FreezeWant> = []
    /// The parted runs whose wrapper is dead: the desk forgets them.
    var gone: [PartedRun] = []
    /// The resident memory of what stands.
    var memory: [FreezeWant: UInt64] = [:]
}

/// What the runs' trees are read and signalled with (task 152): the
/// kernel's, or a case's own over the processes it made up.
struct RunHands: Sendable {
    let table: @Sendable () -> [ProcessSnapshot]?
    let signal: @Sendable (ProcessIdentity, Int32) -> RunFreezer.Sent
    let later: @Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void
    /// Lowers the process's priority or gives the usual one back.
    let lower: @Sendable (ProcessIdentity, Bool) -> Void
    /// Whether the process stands now; one that is gone stands as well as
    /// any. A case's hands, signalling a table of its own, stand at once.
    var stopped: @Sendable (ProcessIdentity) -> Bool = { _ in true }

    static let live = RunHands(
        table: RunTreeStop.live.table,
        signal: { identity, signal in
            guard ProcessIdentity.current(identity.pid) == identity else { return .gone }
            if Libc.kill(identity.pid, signal) == 0 { return .sent }
            return errno == ESRCH ? .gone : .refused
        },
        later: RunTreeStop.live.later,
        lower: { identity, lowered in
            guard ProcessIdentity.current(identity.pid) == identity else { return }
            #if os(macOS)
            _ = setpriority(PRIO_DARWIN_PROCESS, id_t(identity.pid), lowered ? PRIO_DARWIN_BG : 0)
            #else
            // Linux has no background band a process can leave again without
            // privilege (a raised nice is not lowered back, and `setpriority`
            // by pid reaches one thread). A run for while the owner is away
            // lives in its own systemd scope instead, and its CPU weight is
            // lowered and given back (task 397); a process in no run's scope
            // is left alone, and its run is paused rather than lowered.
            LinuxScopeWeights.live.lower(identity.pid, lowered)
            #endif
        },
        stopped: { identity in
            guard let metadata = (try? SystemServices.libprocSystem().processMetadata(pid: identity.pid)) ?? nil,
                  metadata.identity == identity
            else { return true }
            return metadata.stopped
        })

    func freezer(holdsPlace: @escaping @Sendable (ProcessIdentity) -> Bool) -> RunFreezer {
        RunFreezer(table: table, signal: signal, stopped: stopped, holdsPlace: holdsPlace)
    }

    var priority: RunTreePriority { RunTreePriority(table: table, lower: lower) }

    var treeStop: RunTreeStop {
        RunTreeStop(table: table, signal: { [signal] in _ = signal($0, $1) }, later: later)
    }
}

/// The one hand that stops runs and wakes them (task 152): told what is to
/// stand, it compares that with a fresh process table and signals the
/// difference — STOP from the root down, so that a parent starts no more
/// children, CONT from the leaves up. What it stopped it remembers by pid
/// and start time, and wakes nothing else.
///
/// It knows no reasons and no places: those are the desks'. A settling is
/// asked for at every change of theirs, once a wrapper says it let its lock
/// go — alive, it may have started its command after the first pass — and
/// every five seconds while anything stands.
actor RunFreezer {
    enum Sent: Sendable {
        case sent
        /// No such process any more: nothing to stop, and no refusal.
        case gone
        case refused
    }

    /// The most looks at the table one settling takes to see no new child.
    private static let passes = 8

    /// How long a stopped parent is waited for to stand before its children
    /// are stopped all the same.
    static let standPatience: TimeInterval = 0.5

    private let table: @Sendable () -> [ProcessSnapshot]?
    private let signal: @Sendable (ProcessIdentity, Int32) -> Sent
    /// Whether the process stands now.
    private let stopped: @Sendable (ProcessIdentity) -> Bool
    /// Whether the process itself has a place's file open: the perl holder
    /// of the file queue keeps its place for as long as it lives, frozen or
    /// not.
    private let holdsPlace: @Sendable (ProcessIdentity) -> Bool
    private var frozen: Set<ProcessIdentity> = []
    private var looked: Set<String> = []
    private var tail: Task<Void, Never>?
    private var closed = false

    init(
        table: @escaping @Sendable () -> [ProcessSnapshot]?,
        signal: @escaping @Sendable (ProcessIdentity, Int32) -> Sent,
        stopped: @escaping @Sendable (ProcessIdentity) -> Bool = { _ in true },
        holdsPlace: @escaping @Sendable (ProcessIdentity) -> Bool
    ) {
        self.table = table
        self.signal = signal
        self.stopped = stopped
        self.holdsPlace = holdsPlace
    }

    static func live(holdsPlace: @escaping @Sendable (ProcessIdentity) -> Bool) -> RunFreezer {
        RunHands.live.freezer(holdsPlace: holdsPlace)
    }

    /// Nothing stands by this hand.
    var resting: Bool { frozen.isEmpty }

    /// The helper goes: nobody is woken. Its socket closes every wrapper's
    /// connection, and runs woken then would run without their places.
    func close() { closed = true }

    /// Brings the processes to what [world] says. One settling at a time,
    /// each reading the world after the one before it ended: a later word
    /// is never overtaken by an earlier one.
    func settle(_ world: @escaping @Sendable () async -> FreezeWorld) async -> FreezeOutcome {
        let before = tail
        let turn = Task { () -> FreezeOutcome in
            await before?.value
            return self.apply(await world())
        }
        tail = Task { _ = await turn.value }
        return await turn.value
    }

    private func apply(_ world: FreezeWorld) -> FreezeOutcome {
        var outcome = FreezeOutcome()
        guard !closed else { return outcome }
        if world.standing.isEmpty, world.parted.isEmpty, world.back.isEmpty, frozen.isEmpty {
            looked = []
            return outcome
        }
        guard var processes = table() else { return outcome }
        let living = Set(processes.map(\.identity))
        outcome.gone = world.parted.filter { !living.contains($0.keeper) }
        let parted = world.parted.filter { living.contains($0.keeper) }

        looked.formIntersection(world.back.keys)
        for (token, root) in world.back where looked.insert(token).inserted {
            let tree = Set(RunTreeStop.tree(of: root, in: processes))
            for process in processes where process.stopped && tree.contains(process.identity) {
                frozen.insert(process.identity)
            }
        }

        var wanted: [ProcessIdentity] = []
        var signalled = Set<ProcessIdentity>()
        // A run's request and its whole command hold the same processes: one
        // that could not be stopped refuses both.
        var denied = Set<ProcessIdentity>()
        for pass in 0..<Self.passes {
            if pass > 0 {
                guard let fresh = table() else { break }
                processes = fresh
            }
            let stopped = Set(processes.filter(\.stopped).map(\.identity))
            let left = Self.trees(parted.map(\.root), in: processes)
            var new = false
            wanted = []
            for standing in world.standing where !outcome.refused.contains(standing.want) {
                let tree = RunTreeStop.tree(of: standing.root, in: processes).reversed()
                    .filter { !world.keepers.contains($0) && !left.contains($0) }
                for process in tree {
                    if denied.contains(process) {
                        outcome.refused.insert(standing.want)
                        break
                    }
                    if !stopped.contains(process), !signalled.contains(process) {
                        new = true
                        signalled.insert(process)
                        let sent = holdsPlace(process) ? .refused : signal(process, SIGSTOP)
                        if sent == .refused {
                            denied.insert(process)
                            outcome.refused.insert(standing.want)
                            break
                        }
                        if sent == .gone { continue }
                        if processes.contains(where: { $0.parentPID == process.pid }) {
                            waitTillItStands(process)
                        }
                    }
                    frozen.insert(process)
                }
                if !outcome.refused.contains(standing.want) { wanted += tree }
            }
            if !new { break }
        }

        let stands = Set(wanted)
        let left = Self.trees(parted.map(\.root), in: processes)
        let order = Dictionary(
            Self.depths(processes).map { ($0.key, $0.value) }, uniquingKeysWith: { one, _ in one })
        for process in frozen.subtracting(stands).subtracting(left)
            .sorted(by: { (order[$0] ?? 0, $0.pid) > (order[$1] ?? 0, $1.pid) })
        {
            _ = signal(process, SIGCONT)
            frozen.remove(process)
        }
        // Those that ended while they stood.
        frozen.formIntersection(Set(processes.map(\.identity)))
        let bytes = Dictionary(
            processes.map { ($0.identity, $0.residentBytes) }, uniquingKeysWith: { one, _ in one })
        for standing in world.standing where !outcome.refused.contains(standing.want) {
            outcome.memory[standing.want] = RunTreeStop.tree(of: standing.root, in: processes)
                .reduce(0) { $0 + (bytes[$1] ?? 0) }
        }
        return outcome
    }

    /// Waits, [standPatience] at most, till [process] stands. A signal
    /// stops its process only once the kernel runs it: a child stopped
    /// while its parent still ran is a stop the parent hears, and a shell
    /// under `set -m` answers `wait` with 147 at it. Each parent stands
    /// before its children are told; under load on Linux it had not
    /// (task 109).
    private func waitTillItStands(_ process: ProcessIdentity) {
        let until = Date().addingTimeInterval(Self.standPatience)
        while !stopped(process), Date() < until { usleep(1_000) }
    }

    private static func trees(_ roots: [ProcessIdentity], in processes: [ProcessSnapshot]) -> Set<ProcessIdentity> {
        Set(roots.flatMap { RunTreeStop.tree(of: $0, in: processes) })
    }

    /// How deep each process lies, for waking the leaves first.
    private static func depths(_ processes: [ProcessSnapshot]) -> [ProcessIdentity: Int] {
        let parents = Dictionary(
            processes.map { ($0.identity.pid, $0.parentPID) }, uniquingKeysWith: { one, _ in one })
        var found: [ProcessIdentity: Int] = [:]
        for process in processes {
            var depth = 0
            var pid = process.parentPID
            while depth < 64, pid > 1, let parent = parents[pid] {
                depth += 1
                pid = parent
            }
            found[process.identity] = depth
        }
        return found
    }
}
