import Foundation

/// What the sampling cycle last measured of heavy runs (task 150, design
/// §3): this Mac's cores, what each holder's tree uses by token, and the
/// sessions' runs past the queue. Kept apart from `loadDeskShown`, which
/// every change of the desk replaces with its own `state()`: laid over it
/// by `publish`, whoever calls it.
struct LoadRunsShown: Equatable, Sendable {
    let cpus: Int
    let cores: [String: Double]
    let rows: [LoadSessionRun]
}

/// What the watch of heavy runs keeps from cycle to cycle beside its book:
/// the environments and command lines read of its processes, each by the
/// program it ran, and which processes were found holding a place's file.
struct LoadRunWatchState: Sendable {
    var book = LoadRunBook()
    var environments = RunEnvironmentReadings()
    var commands: [ProcessIdentity: (program: String?, words: [String])] = [:]
    var holdsPlace: [ProcessIdentity: Bool] = [:]
    /// All the runs with a place as one (task 570): a build daemon that works
    /// for two of them is counted once.
    var placed = RunMeter()
    /// The emulators and simulators in their trees at the last cycle.
    var virtualDevices: Set<ProcessIdentity> = []
    /// Which runs do no work, by token or by the key of one past the desk.
    var quiet: [String: RunQuiet] = [:]
}

extension LoadDeskState {
    /// The desk with what the cycle measured laid over it; itself without.
    func measured(by shown: LoadRunsShown?) -> LoadDeskState {
        guard let shown else { return self }
        // A copy with the measures put in, not the fields named one by one: a
        // list the desk learnt later, as `standing`, went missing that way.
        var desk = self
        desk.holders = holders.map { holder in
            var holder = holder
            holder.cores = shown.cores[holder.token]
            return holder
        }
        desk.cpus = shown.cpus
        desk.sessionRuns = shown.rows
        return desk
    }
}

extension LiveHelperDaemon {
    /// One cycle of the watch of heavy runs past the queue (task 150): the
    /// runs of the owner's sessions (`LoadRunWatch.runs`) and the trees of
    /// the desk's holders are measured, each with the build daemons working
    /// for it (`BuildDaemons`), the connections and times read off this
    /// actor, and what the book says is shown with the desk from now on. The
    /// desk's runs of no known session, or of a Codex thread, are looked for
    /// first.
    ///
    /// [sessions] are the tracker's, [rows] as the snapshot draws them,
    /// `own` said; [shape] the tracker's, which names a command of codex's
    /// shared server and read what it passed. [daemons] are the build daemons
    /// of the cycle, as the list of processes names them.
    ///
    /// The runs with a place are measured together too, and the desk is told
    /// how much of [host]'s processor is not theirs (task 570).
    func watchLoadRuns(
        sessions: [TrackedAgentSession], rows: [AgentSession], processes: [ProcessSnapshot],
        shape: ProcessTreeShape, buildDaemons daemons: [ProcessIdentity: BuildDaemonKind], host: HostSample
    ) async {
        let now = host.capturedAt
        guard let desk = loadDeskWiring.desk else {
            clearLoadRuns()
            return
        }
        await nameRuns(on: desk, sessions: sessions, rows: rows, processes: processes, shape: shape)
        await desk.forgetTurns(butOf: Set(processes.map(\.identity)))
        for queue in await loadDeskWiring.hall?.all.values.map({ $0 }) ?? [] {
            await nameRuns(on: queue, sessions: sessions, rows: rows, processes: processes, shape: shape)
            await queue.forgetTurns(butOf: Set(processes.map(\.identity)))
        }
        let placed = await desk.toMeasure()
        let roots = await desk.roots()
        let placeFiles = await desk.placeFileIDs()
        let holderTokens = await desk.state().holders.map(\.token)
        let tracked = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let judged = rows.filter { $0.own == true && $0.vendor != .agy }.compactMap { row -> LoadRunSession? in
            guard let session = tracked[row.id] else { return nil }
            return LoadRunSession(
                id: row.id, vendor: row.vendor, root: session.rootIdentity, conversation: session.agentSessionID,
                name: row.name.flatMap { $0.isEmpty ? nil : $0 } ?? row.pid.map { "\(row.vendor.rawValue) \($0)" })
        }

        var state = loadRunWatch
        state.book.limits = LoadRunWatch.Limits(tuned)
        let invocations = dependencies.processInvocations
        let lines = dependencies.commandLines
        var environments = state.environments
        var commands = state.commands
        var commandsRead: [ProcessIdentity: (program: String?, words: [String])] = [:]
        let sessionRoots = Set(sessions.map(\.rootIdentity))
        let found = LoadRunWatch.runs(
            processes: processes, sessions: judged, sessionRoots: sessionRoots, shape: shape,
            deskRoots: Set(roots.values),
            environment: { environments.environment(of: $0, reader: invocations) },
            commandLine: { process in
                let program = process.resolvedExecutablePath
                if let known = commands[process.identity], known.program == program {
                    commandsRead[process.identity] = known
                    return known.words
                }
                let words = lines.commandLine(of: process.identity)
                commandsRead[process.identity] = (program, words)
                return words
            })
        environments.forgetUnread()
        commands = commandsRead
        state.environments = environments
        state.commands = commands

        let kernel = ProcessTreeBuilder(processes: processes)
        var trees: [String: (root: ProcessIdentity, members: [ProcessIdentity])] = [:]
        for token in holderTokens {
            guard let root = roots[token] else { continue }
            trees[token] = (root, kernel.aggregate(root: root)?.identities ?? [])
        }
        let past = await Self.holders(
            ofPlaces: placed.outside, among: processes, openFiles: dependencies.openFileIDs)
        for (key, run) in past { trees[key] = (run.root, kernel.aggregate(root: run.root)?.identities ?? []) }
        let excluded = sessionRoots.union(roots.values)
        let (runs, holders, times) = await Task.detached {
            [reader = dependencies.runTimes, sockets = dependencies.localConnections, trees] in
            let (runs, holders) = Self.joinedByDaemons(
                runs: found, holders: trees, daemons: daemons, processes: processes, kernel: kernel,
                excluded: excluded, sockets: sockets)
            let asked = Set(runs.flatMap { $0.members + $0.daemons }).union(holders.values.flatMap(\.members))
            return (runs, holders, reader.times(of: asked))
        }.value

        let running = Set(processes.map(\.identity))
        let openFiles = dependencies.openFileIDs
        var answers = state.holdsPlace.filter { running.contains($0.key) }
        let verdict = state.book.cycle(
            runs: runs, times: times, running: running, at: now, placeCPUs: await desk.share.cpus,
            sessions: Dictionary(judged.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }),
            holdsPlace: { identity in
                if let known = answers[identity] { return known }
                let holds = !placeFiles.isEmpty && !openFiles.fileIDs(of: identity).isDisjoint(with: placeFiles)
                answers[identity] = holds
                return holds
            })
        state.holdsPlace = answers
        rememberRuns(
            noticed: verdict.noticed,
            sessions: Dictionary(judged.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }),
            lines: commands.mapValues(\.words), ended: await desk.endedLight(running: running), at: now)
        // One note a run, told once it is in the box: a note the box did
        // not take is owed again next cycle.
        let cpus = Self.loadMachine().ncpu
        let byID = Dictionary(judged.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let language = shared.settings().language.resolved(
            preferring: dependencies.preferredLanguages.preferredLanguages)
        let box = leaseNoticeBox
        var toldNow: Set<String> = []
        for note in verdict.notes {
            guard let addressee = LoadRunNotices.addressee(of: note, sessions: byID) else { continue }
            let text = LoadRunNotices.text(note, of: cpus, in: language)
            if Self.tell(addressee.holder, text, in: box, process: addressee.process) {
                state.book.told(note.key)
                toldNow.insert("\(note.key.pid)-\(note.key.startTime)")
            }
        }
        let cores = state.book.holders(holders, times: times, running: running, at: now)
        let look = measure(
            &state, placed: placed, past: past, holders: holders, times: times, processes: processes,
            kernel: kernel, host: host)
        loadRunWatch = state
        loadRunsShown = LoadRunsShown(cpus: cpus, cores: cores, rows: verdict.rows.map { row in
            var row = row
            row.told = row.told || toldNow.contains(row.key)
            return row
        })
        await watchPlaces(
            on: desk, tracked: tracked, judged: byID, wanted: state.book.holdersWanted, language: language, at: now)
        await desk.look(look.machine, of: placed.lineup, quiet: await quiet(look.quiet, on: desk, past: past))
    }

    /// The cycle had no list of processes: the desk hears how memory is all
    /// the same.
    func lookWithoutRuns(_ host: HostSample) async {
        await loadDeskWiring.desk?.look(Self.look(host, runs: nil))
    }

    private static func look(_ host: HostSample, runs: MachineLook.Runs?) -> MachineLook {
        MachineLook(
            at: host.capturedAt, cores: host.cpuPercent.percent / 100 * Double(loadMachine().ncpu), runs: runs,
            pressure: host.memoryPressure, availableMemory: host.memoryAvailableBytes)
    }

    /// The runs that wait in a project's queue inside their place do no work
    /// either, whatever an emulator of theirs takes.
    private func quiet(
        _ found: LoadQuiet, on desk: LoadDesk, past: [String: (place: Int, root: ProcessIdentity)]
    ) async -> LoadQuiet {
        var quiet = found
        let holders = await desk.watched().holders
        for queue in await loadDeskWiring.hall?.all.values.map({ $0 }) ?? [] {
            let waiting = await queue.watched().waiting
            for holder in holders where waiting.contains(where: { $0.isInside(holder) }) {
                quiet.tokens.insert(holder.token)
            }
            for (place, root) in past.values
            where waiting.contains(where: { $0.ask.ancestry.contains(root) || $0.ask.keeper == root }) {
                quiet.places.insert(place)
            }
        }
        return quiet
    }

    /// Who holds the places past the desk: the `perl` of the file queue, whose
    /// run is the process that started it, or a wrapper left without a helper.
    /// One that cannot be told is not among them. A waiting `perl` opens the
    /// files of others for a moment, so two that have one open are nobody.
    private nonisolated static func holders(
        ofPlaces outside: [Int: Set<LoadFileID>], among processes: [ProcessSnapshot],
        openFiles: any OpenFileIDReading
    ) async -> [String: (place: Int, root: ProcessIdentity)] {
        guard !outside.isEmpty else { return [:] }
        return await Task.detached {
            let byPID = Dictionary(processes.map { ($0.identity.pid, $0.identity) }, uniquingKeysWith: { first, _ in first })
            var found: [Int: [(holder: ProcessIdentity, root: ProcessIdentity)]] = [:]
            for process in processes {
                let isPerl = process.basename.hasPrefix("perl")
                guard isPerl || process.basename == LoadRunWatch.wrapperName else { continue }
                let open = openFiles.fileIDs(of: process.identity)
                for (place, files) in outside where !open.isDisjoint(with: files) {
                    guard let root = isPerl ? byPID[process.parentPID] : process.identity else { continue }
                    found[place, default: []].append((process.identity, root))
                }
            }
            var holders: [String: (place: Int, root: ProcessIdentity)] = [:]
            for (place, those) in found where those.count == 1 {
                let holder = those[0].holder
                holders["file-\(place)-\(holder.pid)-\(holder.startTime)"] = (place, those[0].root)
            }
            return holders
        }.value
    }

    /// One look at all the runs with a place together, less the emulators and
    /// the simulators: those are nobody's run, whoever started them
    /// (requirement 6 of task 570). What cannot be told apart is not measured.
    private func measure(
        _ state: inout LoadRunWatchState, placed: LoadMeasured, past: [String: (place: Int, root: ProcessIdentity)],
        holders: [String: (root: ProcessIdentity, members: [ProcessIdentity])],
        times: [ProcessIdentity: RunTimes], processes: [ProcessSnapshot], kernel: ProcessTreeBuilder, host: HostSample
    ) -> (machine: MachineLook, quiet: LoadQuiet) {
        let running = Set(processes.map(\.identity))
        let keys = Set(placed.holders.keys).union(past.keys)
        let members = holders.filter { keys.contains($0.key) }.values.reduce(into: Set<ProcessIdentity>()) {
            $0.formUnion($1.members)
        }
        let devices = Set(processes.filter { members.contains($0.identity) && isVirtualDevice($0) }.map(\.identity))
        let apart = devices.reduce(into: Set<ProcessIdentity>()) {
            $0.formUnion(kernel.aggregate(root: $1)?.identities ?? [$1])
        }
        let since = state.placed.lastLook
        let before = state.placed.used
        state.placed.look(
            at: host.capturedAt, members: times.filter { members.contains($0.key) && !apart.contains($0.key) },
            running: { running.contains($0) })
        // The time of a device that ended is its parent's now, all of it.
        let deviceEnded = !state.virtualDevices.isSubset(of: running)
        state.virtualDevices = devices
        let isWhole = !placed.rootless && Set(past.values.map(\.place)) == Set(placed.outside.keys)
            && !deviceEnded && !state.placed.fellShort
        let runs = isWhole ? since.map { MachineLook.Runs(since: $0, used: state.placed.used - before) } : nil

        var quiet = LoadQuiet()
        let wanted = state.book.holdersWanted
        state.quiet = state.quiet.filter { keys.contains($0.key) }
        for key in keys where state.quiet[key, default: RunQuiet()].look(wanted: wanted[key], at: host.capturedAt) {
            if let place = past[key]?.place { quiet.places.insert(place) } else { quiet.tokens.insert(key) }
        }
        return (Self.look(host, runs: runs), quiet)
    }

    private func isVirtualDevice(_ process: ProcessSnapshot) -> Bool {
        if process.basename == VirtualDevices.simulatorRoot { return true }
        guard process.basename.hasPrefix(VirtualDevices.emulatorPrefix) else { return false }
        return VirtualDevices.isEmulator(dependencies.commandLines.commandLine(of: process.identity))
    }

    /// The runs and the holders' trees with the build daemons working for
    /// each. The sockets of the daemons are read first, and those of the
    /// processes that may be their clients only while one serves somebody:
    /// with no daemon on the Mac nothing is read.
    private nonisolated static func joinedByDaemons(
        runs: [LoadRunCandidate], holders: [String: (root: ProcessIdentity, members: [ProcessIdentity])],
        daemons: [ProcessIdentity: BuildDaemonKind], processes: [ProcessSnapshot], kernel: ProcessTreeBuilder,
        excluded: Set<ProcessIdentity>, sockets: any LocalConnectionReading
    ) -> ([LoadRunCandidate], [String: (root: ProcessIdentity, members: [ProcessIdentity])]) {
        guard !daemons.isEmpty, !runs.isEmpty || !holders.isEmpty else { return (runs, holders) }
        var connections = sockets.connections(of: daemons.keys)
        let busy = connections.filter { !$0.value.served.isEmpty }.keys
        guard !busy.isEmpty else { return (runs, holders) }
        let clients = Set(runs.flatMap(\.members)).union(holders.values.flatMap(\.members))
            .union(busy.flatMap { kernel.aggregate(root: $0)?.identities ?? [] })
        for (identity, read) in sockets.connections(of: clients.subtracting(daemons.keys)) {
            connections[identity] = read
        }
        let working = BuildDaemons(
            kinds: daemons, connections: connections, processes: processes, kernel: kernel, excluded: excluded)
        return (
            runs.map { run in
                var run = run
                run.daemons = working.serving(run.members)
                return run
            },
            holders.mapValues { ($0.root, $0.members + working.serving($0.members)) }
        )
    }

    /// Monitoring off or the desk gone: nothing is watched or shown.
    func clearLoadRuns() {
        loadRunWatch = LoadRunWatchState()
        loadRunsShown = nil
    }
}
