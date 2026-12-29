import Foundation

/// What loads this machine, for the load block (task 606): how much of it is
/// taken, and by which of saqlume's sessions, devices and services. What is
/// outside saqlume is the rest, which the window counts.
struct MachineLoad: Codable, Equatable, Sendable {
    let cpus: Int
    /// Busy cores of the whole machine and saqlume's part of them, over the
    /// time since the look before; nil at the first look.
    let cores: Double?
    let ownCores: Double?
    let memoryBytes: UInt64
    let memoryTotalBytes: UInt64
    let ownMemoryBytes: UInt64
    /// Every group once, the busiest first.
    let groups: [MachineLoadGroup]
}

/// One group of processes, or a part of a session's. Which fields it has goes
/// by [kind]; a window passes by a kind it does not know.
struct MachineLoadGroup: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        /// A session's agent and what of it is no part below. `session`.
        case session
        /// A queue's run of a session. `session`, `token`.
        case run
        /// A session's heavy run past the queue. `session`, `key`, `processes`.
        case sessionRun = "session_run"
        /// Another program of a session. `session`, `name`, `processes`.
        case program
        /// `project`, `run`, `title`.
        case routine
        /// `platform`, `device`, `title` when its name is known.
        case device
        case simulatorService = "simulator_service"
        /// A build daemon no session holds. `name`, `processes`.
        case buildDaemon = "build_daemon"
        /// What a closed session left. `session`, `sessionName`, `name`, `processes`.
        case left
        /// `processes` (the one child), `tty`.
        case windowChild = "window_child"
        case saqlume
        /// What an agent's sessions share. `name` is the vendor.
        case agents
    }

    struct Process: Codable, Hashable, Sendable {
        let pid: Int32
        let startedAt: Date
    }

    let kind: Kind
    var session: String?
    var sessionName: String?
    var token: String?
    var key: String?
    var name: String?
    var project: String?
    var run: String?
    var title: String?
    var platform: String?
    var device: String?
    var tty: String?
    var processes: [Process]?
    var cores: Double = 0
    var bytes: UInt64 = 0
}

/// What one process takes.
struct ProcessLoad: Equatable, Sendable {
    /// Nil while nothing was counted yet.
    var cores: Double?
    var bytes: UInt64
}

/// Sums the processes of one cycle into what the snapshot carries.
struct MachineLoadComposer {
    /// The programs of a session told apart: the rest goes with the agent.
    static let programsPerSession = 6
    /// A snapshot is read whole at every change of it.
    static let groupLimit = 200
    /// Steps of the numbers: a tremble below one is no change to send.
    static let coreStep = 0.05
    static let byteStep: UInt64 = 16 << 20

    let cpus: Int
    let busyCores: Double
    let memoryUsed: UInt64
    let memoryTotal: UInt64
    let places: [ProcessIdentity: LoadPlace]
    let loads: [ProcessIdentity: ProcessLoad]
    /// The title of each routine's run going.
    let titles: [RunKey: String]
    /// The name a device goes by, by its key.
    var deviceTitle: (String) -> String? = { _ in nil }
    /// The name the list of processes gives a process.
    let name: (ProcessIdentity) -> String

    private struct Sum {
        var cores = 0.0
        var bytes: UInt64 = 0
        var members: [ProcessIdentity] = []

        mutating func add(_ other: Sum) {
            cores += other.cores
            bytes += other.bytes
            members += other.members
        }
    }

    private struct Program: Hashable {
        let group: LoadGroup
        let name: String
    }

    func compose() -> MachineLoad {
        var wholes: [LoadGroup: Sum] = [:]
        var parts: [LoadPlace: Sum] = [:]
        var programs: [Program: Sum] = [:]
        var own = Sum()
        var counted = false
        for (identity, place) in places {
            guard let load = loads[identity] else { continue }
            counted = counted || load.cores != nil
            let sum = Sum(cores: load.cores ?? 0, bytes: load.bytes, members: [identity])
            own.cores += sum.cores
            own.bytes += sum.bytes
            switch (place.group, place.part) {
            case (.session, .run), (.session, .sessionRun):
                parts[place, default: Sum()].add(sum)
            case (.session, .other), (.left, _):
                programs[Program(group: place.group, name: name(identity)), default: Sum()].add(sum)
            default:
                wholes[place.group, default: Sum()].add(sum)
            }
        }

        var shown: [Program: Sum] = [:]
        for (group, found) in Dictionary(grouping: programs, by: \.key.group) {
            guard case .session = group else {
                for (program, sum) in found { shown[program] = sum }
                continue
            }
            let ranked = found.sorted { Self.heavier($0.value, $0.key.name, $1.value, $1.key.name) }
            for (index, (program, sum)) in ranked.enumerated() {
                // Fewer than one step of either is nothing to tell apart.
                if index < Self.programsPerSession, sum.cores >= Self.coreStep || sum.bytes >= Self.byteStep {
                    shown[program] = sum
                } else {
                    wholes[group, default: Sum()].add(sum)
                }
            }
        }
        // Past the limit the lightest programs go back to their own session:
        // two groups are never mixed.
        let over = wholes.count + parts.count + shown.count - Self.groupLimit
        if over > 0 {
            let lightest = shown.filter { if case .session = $0.key.group { true } else { false } }
                .sorted { Self.heavier($1.value, $1.key.name, $0.value, $0.key.name) }
            for (program, sum) in lightest.prefix(over) {
                shown[program] = nil
                wholes[program.group, default: Sum()].add(sum)
            }
        }

        let groups = wholes.map { row(of: $0.key, $0.value) }
            + parts.map { row(of: $0.key, $0.value) }
            + shown.map { row(of: $0.key, $0.value) }
        return MachineLoad(
            cpus: cpus, cores: counted ? Self.rounded(busyCores) : nil,
            ownCores: counted ? Self.rounded(own.cores) : nil,
            memoryBytes: Self.rounded(memoryUsed), memoryTotalBytes: memoryTotal,
            ownMemoryBytes: Self.rounded(own.bytes),
            groups: groups.sorted(by: Self.before))
    }

    private func row(of group: LoadGroup, _ sum: Sum) -> MachineLoadGroup {
        var row: MachineLoadGroup
        switch group {
        case let .session(id): row = MachineLoadGroup(kind: .session, session: id)
        case let .device(platform, id):
            row = MachineLoadGroup(
                kind: .device, title: id.flatMap(deviceTitle), platform: platform.rawValue, device: id)
        case .simulatorService: row = MachineLoadGroup(kind: .simulatorService)
        case let .routine(key):
            row = MachineLoadGroup(kind: .routine, project: key.project, run: key.run, title: titles[key])
        case let .buildDaemon(kind):
            row = MachineLoadGroup(kind: .buildDaemon, name: kind.wireName, processes: Self.processes(sum))
        case let .left(session, name):
            row = MachineLoadGroup(kind: .left, session: session, sessionName: name)
        case let .windowChild(child, tty):
            row = MachineLoadGroup(kind: .windowChild, tty: tty, processes: [Self.process(child)])
        case .saqlume: row = MachineLoadGroup(kind: .saqlume)
        case let .agents(vendor): row = MachineLoadGroup(kind: .agents, name: vendor.rawValue)
        }
        fill(&row, sum)
        return row
    }

    private func row(of place: LoadPlace, _ sum: Sum) -> MachineLoadGroup {
        var row = MachineLoadGroup(kind: .run)
        if case let .session(id) = place.group { row.session = id }
        switch place.part {
        case let .run(token): row.token = token
        case let .sessionRun(key):
            row = MachineLoadGroup(kind: .sessionRun, session: row.session, key: key, processes: Self.processes(sum))
        case .agent, .other: break
        }
        fill(&row, sum)
        return row
    }

    private func row(of program: Program, _ sum: Sum) -> MachineLoadGroup {
        var row = MachineLoadGroup(kind: .program, name: program.name, processes: Self.processes(sum))
        switch program.group {
        case let .session(id): row.session = id
        case let .left(session, name):
            row = MachineLoadGroup(
                kind: .left, session: session, sessionName: name, name: program.name, processes: row.processes)
        default: break
        }
        fill(&row, sum)
        return row
    }

    /// No group works on more cores than there are: what a parent reaped late
    /// is a burst of the past, not of this look.
    private func fill(_ row: inout MachineLoadGroup, _ sum: Sum) {
        row.cores = Self.rounded(min(sum.cores, Double(cpus)))
        row.bytes = Self.rounded(sum.bytes)
    }

    private static func process(_ identity: ProcessIdentity) -> MachineLoadGroup.Process {
        MachineLoadGroup.Process(pid: identity.pid, startedAt: identity.startDate)
    }

    /// In a steady order, so that the same processes are the same bytes.
    private static func processes(_ sum: Sum) -> [MachineLoadGroup.Process] {
        sum.members.sorted { ($0.pid, $0.startTime) < ($1.pid, $1.startTime) }.map(process)
    }

    static func rounded(_ cores: Double) -> Double {
        // Through whole hundredths, so that 0.15 is written as 0.15.
        ((cores / coreStep).rounded() * coreStep * 100).rounded() / 100
    }

    static func rounded(_ bytes: UInt64) -> UInt64 {
        (bytes + byteStep / 2) / byteStep * byteStep
    }

    private static func heavier(_ one: Sum, _ oneName: String, _ other: Sum, _ otherName: String) -> Bool {
        (other.cores, other.bytes, oneName) < (one.cores, one.bytes, otherName)
    }

    private static func before(_ one: MachineLoadGroup, _ other: MachineLoadGroup) -> Bool {
        if one.cores != other.cores { return one.cores > other.cores }
        if one.bytes != other.bytes { return one.bytes > other.bytes }
        return order(one) < order(other)
    }

    private static func order(_ row: MachineLoadGroup) -> String {
        [row.kind.rawValue, row.session, row.token, row.key, row.name, row.project, row.run, row.device,
         row.processes?.first.map { "\($0.pid)" }].map { $0 ?? "" }.joined(separator: "\u{1f}")
    }
}
