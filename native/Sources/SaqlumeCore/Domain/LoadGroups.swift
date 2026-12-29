import Foundation

/// Whose load a process is, for the load block (task 606).
enum LoadGroup: Hashable, Sendable {
    /// A simulator or an emulator, whoever started it. The device is its UDID
    /// or its AVD's name; nil when its command line does not say.
    case device(platform: LoadDevicePlatform, id: String?)
    /// `Simulator.app` and the services every simulator shares.
    case simulatorService
    /// The command of a routine's run.
    case routine(RunKey)
    /// A build daemon its session let go: it works for several.
    case buildDaemon(BuildDaemonKind)
    /// One of the owner's own sessions, with what the sessions it started run.
    case session(String)
    /// What a closed own session left running.
    case left(session: String, name: String?)
    /// What runs under one direct child of the window: a terminal, a command
    /// run in the window's name.
    case windowChild(ProcessIdentity, tty: String?)
    /// The window itself and the helper.
    case saqlume
    /// What an agent's sessions share: codex's server, claude's daemon.
    case agents(AgentVendor)
}

enum LoadDevicePlatform: String, Hashable, Sendable {
    case simulator = "ios_simulator"
    case emulator = "android_emulator"
}

/// Which part of its group a process is.
enum LoadPart: Hashable, Sendable {
    /// A run of a queue, by its token.
    case run(String)
    /// A heavy run past the queue, by its key (`LoadSessionRun.key`).
    case sessionRun(String)
    /// The agent's own process: it is stopped with its session alone.
    case agent
    case other
}

struct LoadPlace: Hashable, Sendable {
    let group: LoadGroup
    let part: LoadPart
}

/// A session as the load block tells one from another.
struct LoadGroupSession: Equatable, Sendable {
    let id: String
    let vendor: AgentVendor
    let root: ProcessIdentity
    /// The row it stands under, when another session started it.
    let parent: String?
    /// Whether it is started from saqlume. One that is not counts, with all
    /// it runs, to what is outside saqlume.
    let own: Bool
}

/// The one place of every process of the owner (task 606, design «Группы»):
/// no process is in two, so the sums add up. One with no place is outside
/// saqlume.
struct LoadGroups {
    var processes: [ProcessSnapshot]
    var shape: ProcessTreeShape = .plain
    var sessions: [LoadGroupSession] = []
    /// The root of each routine's command.
    var routines: [ProcessIdentity: RunKey] = [:]
    /// The root of each run on the desks, those waiting and paused too.
    var runs: [ProcessIdentity: String] = [:]
    /// The root of each run past the queue.
    var sessionRuns: [ProcessIdentity: String] = [:]
    var buildDaemons: [ProcessIdentity: BuildDaemonKind] = [:]
    var membership = DescendantMembership()
    var windowExecutable: String?
    var helperPID: Int32 = 0
    var adopters = ProcessAdopters.processOne
    /// Asked of a simulator's root and of an emulator alone.
    var commandLine: (ProcessIdentity) -> [String] = { _ in [] }

    func assign() -> [ProcessIdentity: LoadPlace] {
        let byPID = Dictionary(processes.map { ($0.identity.pid, $0) }, uniquingKeysWith: { first, _ in first })
        let rows = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let roots = Dictionary(
            sessions.filter { $0.root.pid > 0 }.map { ($0.root, $0) }, uniquingKeysWith: { first, _ in first })
        // The rows of codex's threads no window shows: none is a process.
        let threads = Dictionary(
            sessions.filter { $0.root.pid == 0 }.map { ($0.root, $0) }, uniquingKeysWith: { first, _ in first })
        let ownVendors = Set(sessions.filter(\.own).map(\.vendor))
        let letGo = LetGoProcesses(
            adopters: adopters, sessionRoots: Set(roots.keys), membership: membership,
            buildDaemons: buildDaemons, byPID: byPID)
        let devices = processes.reduce(into: [ProcessIdentity: LoadGroup]()) { found, process in
            found[process.identity] = device(process)
        }
        let daemons = processes.reduce(into: [ProcessIdentity: BuildDaemonKind]()) { found, process in
            guard let kind = buildDaemons[process.identity], letGo.isOrphan(process) else { return }
            found[process.identity] = kind
        }

        var places: [ProcessIdentity: LoadPlace] = [:]
        for process in processes {
            let line = lineage(of: process, byPID: byPID)
            if let device = line.lazy.compactMap({ devices[$0.identity] }).first {
                places[process.identity] = LoadPlace(group: device, part: .other)
                continue
            }
            places[process.identity] = place(
                line, roots: roots, threads: threads, rows: rows, daemons: daemons, ownVendors: ownVendors)
        }
        return places
    }

    /// The process and everything above it, as the shape has it.
    private func lineage(of process: ProcessSnapshot, byPID: [Int32: ProcessSnapshot]) -> [ProcessSnapshot] {
        var line = [process]
        var seen: Set<Int32> = [process.identity.pid]
        while let last = line.last, let above = SessionTracker.above(last, among: byPID, shape: shape),
              seen.insert(above.identity.pid).inserted {
            line.append(above)
        }
        return line
    }

    private func place(
        _ line: [ProcessSnapshot], roots: [ProcessIdentity: LoadGroupSession],
        threads: [ProcessIdentity: LoadGroupSession], rows: [String: LoadGroupSession],
        daemons: [ProcessIdentity: BuildDaemonKind], ownVendors: Set<AgentVendor>
    ) -> LoadPlace? {
        var part = LoadPart.other
        for process in line {
            let identity = process.identity
            if part == .other { part = runPart(identity) }
            if Self.isSimulatorService(process) { return LoadPlace(group: .simulatorService, part: .other) }
            if let key = routines[identity] { return LoadPlace(group: .routine(key), part: part) }
            if let kind = daemons[identity] {
                return isForeign(line, rows: rows) ? nil : LoadPlace(group: .buildDaemon(kind), part: .other)
            }
            if let session = roots[identity] {
                guard session.own else { return nil }
                let isRoot = identity == line[0].identity
                return LoadPlace(group: .session(outermost(session, rows: rows)), part: isRoot ? .agent : part)
            }
            // A command on codex's server names its thread, and a window that
            // went on to another conversation claims it no more (`/new`).
            if let thread = shape.environments[identity]?.thread, let row = shape.rowByThread[thread],
               let session = threads[row] {
                guard session.own else { return nil }
                // The run's root may stand above what names the thread: macOS
                // tells the environment of no shell of its own.
                let run = line.lazy.map { runPart($0.identity) }.first { $0 != .other }
                return LoadPlace(group: .session(outermost(session, rows: rows)), part: run ?? .other)
            }
        }
        // The tree that would have said is gone, and the claim is not.
        for process in line {
            guard let id = membership.sessionID(of: process.identity) else { continue }
            if let session = rows[id] {
                return session.own
                    ? LoadPlace(group: .session(outermost(session, rows: rows)), part: part) : nil
            }
            guard membership.isOwn(id) else { return nil }
            return LoadPlace(group: .left(session: id, name: membership.label(of: id)), part: part)
        }
        for (index, process) in line.enumerated() {
            if process.identity.pid == helperPID { return LoadPlace(group: .saqlume, part: .other) }
            if let windowExecutable, process.resolvedExecutablePath == windowExecutable {
                guard index > 0 else { return LoadPlace(group: .saqlume, part: .other) }
                let child = line[index - 1]
                return LoadPlace(group: .windowChild(child.identity, tty: child.tty), part: part)
            }
            if shape.detached.contains(process.identity) {
                guard let vendor = Self.vendor(of: process), ownVendors.contains(vendor) else { return nil }
                return LoadPlace(group: .agents(vendor), part: .other)
            }
        }
        return nil
    }

    /// The run [identity] is the root of; `other` for any other process.
    private func runPart(_ identity: ProcessIdentity) -> LoadPart {
        if let token = runs[identity] { return .run(token) }
        return sessionRuns[identity].map { .sessionRun($0) } ?? .other
    }

    /// Whether the first claim on [line] is of a session not the owner's.
    private func isForeign(_ line: [ProcessSnapshot], rows: [String: LoadGroupSession]) -> Bool {
        guard let id = line.lazy.compactMap({ membership.sessionID(of: $0.identity) }).first else { return false }
        return !(rows[id]?.own ?? membership.isOwn(id))
    }

    /// The row a session stands under in «Агенты»: the outermost own one.
    private func outermost(_ session: LoadGroupSession, rows: [String: LoadGroupSession]) -> String {
        var top = session
        var seen: Set<String> = [session.id]
        while let parent = top.parent.flatMap({ rows[$0] }), parent.own, seen.insert(parent.id).inserted {
            top = parent
        }
        return top.id
    }

    private func device(_ process: ProcessSnapshot) -> LoadGroup? {
        if process.basename == VirtualDevices.simulatorRoot {
            return .device(platform: .simulator, id: VirtualDevices.simulatorID(in: commandLine(process.identity)))
        }
        guard process.basename.hasPrefix(VirtualDevices.emulatorPrefix) || process.basename == Self.emulatorLauncher
        else { return nil }
        // Another machine `qemu` runs has no `-avd`.
        return VirtualDevices.avd(in: commandLine(process.identity)).map { .device(platform: .emulator, id: $0) }
    }

    /// What starts an emulator and stays alive beside it.
    private static let emulatorLauncher = "emulator"

    private static func isSimulatorService(_ process: ProcessSnapshot) -> Bool {
        guard let path = process.resolvedExecutablePath else { return false }
        return path.contains("/CoreSimulator.framework/") || path.contains("/Simulator.app/")
    }

    private static func vendor(of process: ProcessSnapshot) -> AgentVendor? {
        let path = (process.resolvedExecutablePath ?? process.basename).lowercased()
        return AgentVendor.allCases.first { path.contains("/\($0.rawValue)") || path == $0.rawValue }
    }
}
