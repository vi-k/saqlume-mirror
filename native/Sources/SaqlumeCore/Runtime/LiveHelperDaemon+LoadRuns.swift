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
    func watchLoadRuns(
        sessions: [TrackedAgentSession], rows: [AgentSession], processes: [ProcessSnapshot],
        shape: ProcessTreeShape, buildDaemons daemons: [ProcessIdentity: BuildDaemonKind], at now: Date
    ) async {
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
        loadRunWatch = state
        loadRunsShown = LoadRunsShown(cpus: cpus, cores: cores, rows: verdict.rows.map { row in
            var row = row
            row.told = row.told || toldNow.contains(row.key)
            return row
        })
        await watchPlaces(
            on: desk, tracked: tracked, judged: byID, wanted: state.book.holdersWanted, language: language, at: now)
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
