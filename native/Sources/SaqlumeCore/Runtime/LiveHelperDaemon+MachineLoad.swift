import Foundation

/// What the load block keeps between cycles (task 606).
struct MachineLoadState: Sendable {
    var meter = LoadMeter()
    /// The clocks of the last look: the time asleep between two is no time
    /// the machine worked.
    var last: (wall: Date, monotonic: TimeInterval)?
    /// The command lines of simulators' roots and emulators, and the names of
    /// programs, read once a program: a pid keeps them till it runs another.
    var lines: [ProcessIdentity: (path: String?, words: [String])] = [:]
    var names: [ProcessIdentity: (path: String?, name: String)] = [:]
}

extension LiveHelperDaemon {
    /// Counts every process of the owner once and lays the sums into the
    /// snapshot (`machineLoadShown`). The reading is off this actor.
    func countMachineLoad(
        rows: [AgentSession], sessions: [TrackedAgentSession], processes: [ProcessSnapshot],
        shape: ProcessTreeShape, buildDaemons: [ProcessIdentity: BuildDaemonKind], host: HostSample
    ) async {
        let roots = Dictionary(sessions.map { ($0.id, $0.rootIdentity) }, uniquingKeysWith: { first, _ in first })
        for row in rows { descendantMembership.mark(row.id, own: row.own == true) }

        var groups = LoadGroups(processes: processes)
        groups.shape = shape
        groups.sessions = rows.compactMap { row in
            roots[row.id].map {
                LoadGroupSession(
                    id: row.id, vendor: row.vendor, root: $0, parent: row.parentSessionId, own: row.own == true)
            }
        }
        var titles: [RunKey: String] = [:]
        for (key, command) in await routineDesk()?.roots() ?? [:] {
            groups.routines[command.root] = key
            titles[key] = command.title
        }
        for queue in await loadDeskWiring.hall?.all.values.map({ $0 }) ?? [] {
            for (token, root) in await queue.roots() { groups.runs[root] = token }
        }
        for run in loadRunsShown?.rows ?? [] {
            guard let root = processes.first(where: { "\($0.identity.pid)-\($0.identity.startTime)" == run.key })
            else { continue }
            groups.sessionRuns[root.identity] = run.key
        }
        groups.buildDaemons = buildDaemons
        groups.membership = descendantMembership
        groups.windowExecutable = dependencies.windowExecutable
        groups.helperPID = getpid()
        groups.adopters = ProcessAdopters(processes: processes)

        let before = machineLoad
        let clocks = (wall: host.capturedAt, monotonic: dependencies.monotonicClock())
        let slept = before.last.map {
            clocks.wall.timeIntervalSince($0.wall) - (clocks.monotonic - $0.monotonic)
        } ?? 0
        let cpus = processProvider.processorCount
        let deviceTitles = deviceLeaseState.titles
        let (load, after) = await Task.detached {
            [groups, titles, deviceTitles, reader = dependencies.runTimes, commandLines = dependencies.commandLines,
             invocations = dependencies.processInvocations] in
            var state = before
            let times = reader.times(of: processes.map(\.identity))
            let running = Set(processes.map(\.identity))
            let cores = state.meter.look(
                at: clocks.wall, times: times, parents: Self.parents(of: processes), running: running,
                // Below this the clocks were corrected, not stopped.
                slept: slept > Self.shortestSleepWorthNoticing ? slept : 0)
            state.last = clocks

            let byIdentity = Dictionary(
                processes.map { ($0.identity, $0) }, uniquingKeysWith: { first, _ in first })
            var lines: [ProcessIdentity: (path: String?, words: [String])] = [:]
            var groups = groups
            groups.commandLine = { identity in
                let path = byIdentity[identity]?.resolvedExecutablePath
                if let known = lines[identity] ?? state.lines[identity], known.path == path {
                    lines[identity] = known
                    return known.words
                }
                let words = commandLines.commandLine(of: identity)
                // Not read is not an answer: asked again next cycle.
                if !words.isEmpty { lines[identity] = (path, words) }
                return words
            }
            let places = groups.assign()

            var loads: [ProcessIdentity: ProcessLoad] = [:]
            for process in processes {
                let identity = process.identity
                loads[identity] = times[identity].map { ProcessLoad(cores: cores?[identity], bytes: $0.privateBytes) }
                    // One that would not say its times keeps the table's word.
                    ?? ProcessLoad(
                        cores: cores == nil ? nil : process.cpuPercent.cores(processorCount: cpus).cores,
                        bytes: process.residentBytes)
            }

            var names: [ProcessIdentity: (path: String?, name: String)] = [:]
            let composer = MachineLoadComposer(
                cpus: cpus, busyCores: host.cpuPercent.percent / 100 * Double(cpus),
                memoryUsed: host.memoryUsedBytes, memoryTotal: host.memoryTotalBytes,
                places: places, loads: loads, titles: titles,
                // The list of simulators is read only when somebody asks.
                deviceTitle: { deviceTitles[$0] ?? VirtualDevices.simulatorName($0) },
                name: { identity in
                    guard let process = byIdentity[identity] else { return "" }
                    let path = process.resolvedExecutablePath
                    let known: (path: String?, name: String) = state.names[identity].flatMap { $0.path == path ? $0 : nil }
                        ?? (path, Self.consumerName(of: process, invocations: invocations))
                    names[identity] = known
                    return known.name
                })
            let load = composer.compose()
            state.lines = lines
            state.names = names
            return (load, state)
        }.value
        machineLoad = after
        machineLoadShown = load
        deviceShutdowns.keepFailures(of: Set(load.groups.compactMap(\.device)))
    }

    /// The owner stops the whole command of a routine's run: its end in the
    /// journal says they did.
    func stopRoutineRun(_ run: RunKey, context: RequestContext) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw LoadDeskRefusal.ownerOnly }
        guard let routine = loadDeskWiring.routine, await routine.stop(run) else { throw LoadDeskRefusal.unknownRun }
        return HelperRouteResponse(type: "routine_run_stopped", payload: [:])
    }

    /// No list of processes this cycle, or nobody to count for: nothing is
    /// shown, and the count starts anew with the next list.
    func forgetMachineLoad() {
        machineLoad = MachineLoadState()
        machineLoadShown = nil
    }

    /// The parent of each process in this table, by its whole identity.
    nonisolated static func parents(of processes: [ProcessSnapshot]) -> [ProcessIdentity: ProcessIdentity] {
        let byPID = Dictionary(processes.map { ($0.identity.pid, $0.identity) }, uniquingKeysWith: { first, _ in first })
        return processes.reduce(into: [:]) { parents, process in
            guard let parent = byPID[process.parentPID], parent.startTime <= process.identity.startTime else { return }
            parents[process.identity] = parent
        }
    }
}
