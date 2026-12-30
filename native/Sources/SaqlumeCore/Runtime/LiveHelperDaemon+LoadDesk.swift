#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// The six routes of the load desk (task 148): `saqlume-run` asks for a
/// place, says it locked the file or could not, and the owner's window holds
/// the queue or stops a run. The design is task 148's, «Маршрут» and «Книга».
/// An agent reads the queue with `describe_load` (task 149).
///
/// The rules are `LoadBook`'s and the order of calls the desk's
/// (`LoadDesk`); what is here is who the caller is, which process is the
/// root of its run, how an answer reads, and which processes a stop signals.
/// Every route runs outside the daemon's actor (`handle`): a wrapper waits
/// five seconds for its answer, and a sampling cycle can hold the actor longer.
extension LiveHelperDaemon {
    /// How long the owner's stop waits for its line to be written to the
    /// wrapper before it signals anyway: a wrapper that does not read must
    /// not keep its run from being stopped.
    static let loadStopTold: Duration = .seconds(2)

    // MARK: - Lifecycle

    /// Makes the desk over the place files, beside `load-desk.json` in the
    /// helper's folder, and the hall of all the queues with that desk in it,
    /// which shows them in the snapshot from now on.
    func startLoadDesk() async {
        guard loadDeskWiring.desk == nil, let foundation else { return }
        let machine = Self.loadMachine()
        let desk = LoadDesk(
            files: dependencies.loadPlaceFiles,
            stateDirectory: foundation.paths.baseDirectory,
            places: await foundation.settings.values[.runsAtOnce],
            ncpu: machine.ncpu,
            memsize: machine.memsize,
            terms: LoadTerms(await foundation.settings.values),
            clock: dependencies.clock
        )
        await foundation.settings.follow([.runsAtOnce, .runsExtra]) {
            await desk.setPlaces($0[.runsAtOnce])
            await desk.setExtra($0[.runsExtra])
        }
        let yields = await desk.yieldings()
        let freezings = await desk.freezings()
        let wiring = loadDeskWiring
        let openFiles = dependencies.openFileIDs
        let hall = QueueHall(
            store: QueueStore(data: foundation.paths.baseDirectory), placesRoot: dependencies.queuePlacesRoot,
            runs: desk, terms: LoadTerms(await foundation.settings.values), clock: dependencies.clock,
            holding: Self.holding(scans: processScans, openFiles: openFiles),
            describe: { [weak self] in
                guard let self else { throw LiveHelperDaemonError.stageUnavailable }
                try await self.describeQueues(of: $0, $1)
            })
        await foundation.settings.follow(LoadTerms.settings) { await hall.setTerms(LoadTerms($0)) }
        await hall.watch(
            { await wiring.routine?.busy($0) },
            runs: { [weak self] in await self?.showLoadDesk($0) },
            show: { [weak self] in await self?.showQueues($0) })
        readOutsideQueues(from: foundation.paths.baseDirectory)
        readQueueAsks(from: foundation.paths.baseDirectory)
        loadDeskWiring.set(
            hall: hall,
            freezer: dependencies.runHands.freezer(holdsPlace: { process in
                let places = wiring.placeFiles
                return !places.isEmpty && !openFiles.fileIDs(of: process).isDisjoint(with: places)
            }),
            priority: dependencies.runHands.priority,
            ledger: HeavyRunLedger(boxes: foundation.paths.runURL))
        // The last helper may have ended between a queue's change and its word.
        settleQueueAsks(hall)
        await noteQueueFiles(of: Set(hall.store.permissions().map(\.project) + hall.store.landings().map(\.project)))
        loadYieldWatch = Task { [weak self] in
            for await stopping in yields {
                guard let self else { return }
                await self.giveUpPlace(stopping)
            }
        }
        loadFreezeWatch = Task { [weak self] in
            for await _ in freezings {
                guard let self else { return }
                await self.settleFreeze()
            }
        }
    }

    /// Which of the files each process has open, itself or a child of it: how
    /// a run of the file queue holds its place, in a perl its script started.
    private nonisolated static func holding(
        scans: FreshScans<[ProcessSnapshot]>, openFiles: any OpenFileIDReading
    ) -> QueueHall.HoldersReading {
        { asked, files in
            guard let processes = try? await scans.fresh() else { return [:] }
            let pids = Dictionary(asked.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
            var found: [ProcessIdentity: Set<LoadFileID>] = [:]
            for process in processes {
                let of = asked.contains(process.identity) ? process.identity : pids[process.parentPID]
                guard let of, process.identity.startTime >= of.startTime else { continue }
                found[of, default: []].formUnion(openFiles.fileIDs(of: process.identity).intersection(files))
            }
            return found
        }
    }

    func stopLoadDesk() async {
        loadYieldWatch?.cancel()
        loadYieldWatch = nil
        loadFreezeWatch?.cancel()
        loadFreezeWatch = nil
        let hall = loadDeskWiring.hall
        loadDeskWiring.set(hall: nil)
        await hall?.stop()
        queuesShown = nil
        clearLoadRuns()
    }

    /// The same snapshot again with the desk as it is now: a route's change,
    /// or the poll's grant with no route to answer. Nothing awaits between
    /// reading the last snapshot and publishing the new one.
    func showLoadDesk(_ state: LoadDeskState) async {
        loadDeskShown = state
        guard let current = shared.snapshot() else { return }
        await publish(current)
    }

    /// The same for the projects' queues (task 544).
    func showQueues(_ queues: [ProjectQueueState]) async {
        queuesShown = queues
        guard let current = shared.snapshot() else { return }
        await publish(current)
    }

    /// `hw.ncpu` and `hw.memsize` of this Mac, as `model_queue` reads them;
    /// what Foundation says when `sysctl` will not.
    nonisolated static func loadMachine() -> (ncpu: Int, memsize: UInt64) {
        #if os(macOS)
        var cpus: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let ncpu = sysctlbyname("hw.ncpu", &cpus, &size, nil, 0) == 0 && cpus > 0
            ? Int(cpus) : ProcessInfo.processInfo.processorCount
        var bytes: UInt64 = 0
        size = MemoryLayout<UInt64>.size
        let memsize = sysctlbyname("hw.memsize", &bytes, &size, nil, 0) == 0 && bytes > 0
            ? bytes : ProcessInfo.processInfo.physicalMemory
        return (ncpu, memsize)
        #else
        (ProcessInfo.processInfo.processorCount, ProcessInfo.processInfo.physicalMemory)
        #endif
    }

    // MARK: - Connections

    nonisolated func connectionOpened(_ connection: UInt64) {
        loadDeskWiring.opened(connection)
    }

    /// Everything the connection held at the desk goes: its requests, its
    /// places, its stream. Only a connection that asked the desk calls it.
    nonisolated func connectionClosed(_ connection: UInt64) async {
        let desk = loadDeskWiring.desk(of: connection)
        guard loadDeskWiring.closed(connection), let desk else { return }
        await desk.leave(LoadConnection(connection))
    }

    nonisolated func loadEvents(connection: UInt64) -> LoadEventOutlet? {
        guard let events = loadDeskWiring.takeEvents(connection) else { return nil }
        let wiring = loadDeskWiring
        return LoadEventOutlet(events: events, written: { wiring.written(connection, $0) })
    }

    // MARK: - Routes

    nonisolated func loadRoute(
        _ request: HelperRouteRequest, context: RequestContext
    ) async throws -> HelperRouteResponse {
        switch request {
        case let .takeLoadPlace(place):
            return try await takeLoadPlace(place, context: context)
        case let .takeQueuePlace(place):
            return try await takeQueuePlace(place, context: context)
        case let .loadPlaceLocked(token):
            let (desk, connection) = try loadDeskAndConnection(context)
            let counted = await desk.locked(token, connection: connection)
            return HelperRouteResponse(type: "load_place_locked", payload: ["counted": .bool(counted)])
        case let .loadPlaceMissed(token):
            let (desk, connection) = try loadDeskAndConnection(context)
            let counted = await desk.missed(token, connection: connection)
            return HelperRouteResponse(type: "load_place_missed", payload: ["counted": .bool(counted)])
        case let .loadPlacePaused(token):
            let (desk, connection) = try loadDeskAndConnection(context)
            let counted = await desk.parked(token, connection: connection)
            return HelperRouteResponse(type: "load_place_paused", payload: ["counted": .bool(counted)])
        case let .setLoadHold(held, queue):
            return try await setLoadHold(held, of: queue, context: context)
        case let .setLoadOrder(tokens, queue):
            return try await setLoadOrder(tokens, of: queue, context: context)
        case let .pauseLoadRun(token, paused):
            return try await pauseLoadRun(token, paused, context: context)
        case let .routinePauseRun(project, _, run, paused):
            guard try await passesOwnersLocks(context) else { throw LoadDeskRefusal.ownerOnly }
            guard try await pauseRoutine(RunKey(project: project, run: run), paused) else {
                throw LoadDeskRefusal.cannotPause
            }
            return HelperRouteResponse(type: "routine_run_paused", payload: ["paused": .bool(paused)])
        case let .routineReturnAnswer(project, _, run, answer):
            guard try await passesOwnersLocks(context) else { throw LoadDeskRefusal.ownerOnly }
            guard let routine = loadDeskWiring.routine,
                  await routine.answer(RunKey(project: project, run: run), answer)
            else { throw LoadDeskRefusal.unknownRun }
            await settleFreeze()
            await noteRoutineSummary()
            return HelperRouteResponse(type: "routine_return_answered", payload: ["answer": .string(answer.rawValue)])
        case let .stopLoadRun(token, queue):
            return try await stopLoadRun(token, of: queue, context: context)
        case .describeLoad:
            return try await describeLoad(context: context)
        case let .checkHeavyRun(check):
            return checkHeavyRun(check)
        default:
            throw LiveHelperDaemonError.stageUnavailable
        }
    }

    /// The desk, and the connection the request came on, which a wrapper's
    /// every request after the first is counted by.
    private nonisolated func loadDeskAndConnection(
        _ context: RequestContext
    ) throws -> (LoadDesk, LoadConnection) {
        guard let desk = context.connection.flatMap(loadDeskWiring.desk(of:)) ?? loadDeskWiring.desk else {
            throw LiveHelperDaemonError.stageUnavailable
        }
        guard let connection = context.connection else { throw LoadDeskRefusal.noConnection }
        return (desk, LoadConnection(connection))
    }

    /// A place for a heavy run. Who may stand there and who goes past the queue
    /// is `placeTake`'s.
    private nonisolated func takeLoadPlace(
        _ place: LoadPlaceRequest, context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard let hall = loadDeskWiring.hall else { throw LiveHelperDaemonError.stageUnavailable }
        guard let connection = context.connection else { throw LoadDeskRefusal.noConnection }
        guard loadDeskWiring.begin(connection, peer: context.callerIdentity, desk: hall.runs) else {
            throw LoadDeskRefusal.noConnection
        }
        switch try await placeTake(place, context: context) {
        case let .outside(reason):
            return HelperRouteResponse(type: LoadPlaceWire.type, payload: LoadPlaceWire.outside(reason))
        case let .take(take):
            // The wrapper asks again on this error for up to 30 s, and in
            // that time the outer run comes back to this helper.
            if await hall.runs.asksTooEarly(take) { throw LiveHelperDaemonError.stageUnavailable }
            return try await stand(take, in: .runs, of: hall, desk: hall.runs, connection: connection)
        }
    }

    /// Puts a request in the queue of `key`, whichever it is, and answers where
    /// it stands. The request and its stream are made in one call of the desk;
    /// the socket writes the stream after this answer (`loadEvents`). A
    /// connection that ended while this was answered is taken off the desk
    /// again, so no request stands without its wrapper.
    private nonisolated func stand(
        _ take: LoadTake, in key: QueueKey, of hall: QueueHall, desk: LoadDesk, connection: UInt64
    ) async throws -> HelperRouteResponse {
        switch await hall.take(take, in: key, desk: desk, connection: LoadConnection(connection)) {
        case .changing:
            throw LiveHelperDaemonError.stageUnavailable
        case let .taken(answer, events):
            if !loadDeskWiring.keep(connection, events: events) {
                await desk.leave(LoadConnection(connection))
            }
            await hall.unwind()
            return HelperRouteResponse(type: LoadPlaceWire.type, payload: LoadPlaceWire.payload(answer))
        }
    }

    /// A place in a project's queue (task 543), for any process of this
    /// user's: a session of the window's or another's, a terminal, watched or
    /// not. Where it stands and what follows is the desk's of that queue.
    private nonisolated func takeQueuePlace(
        _ place: QueuePlaceRequest, context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard let hall = loadDeskWiring.hall else { throw LiveHelperDaemonError.stageUnavailable }
        guard let connection = context.connection else { throw LoadDeskRefusal.noConnection }
        let key = QueueKey.project(root: place.project, name: place.queue)
        let desk: LoadDesk
        switch await hall.open(project: place.project, name: place.queue, holding: place.holding != nil) {
        case let .desk(found): desk = found
        case .unallowed:
            // Of a project the helper did not know, the owner is asked from
            // now on.
            await noteQueueFile(of: place.project)
            return HelperRouteResponse(
                type: LoadPlaceWire.type,
                payload: LoadPlaceWire.refused(QueueRunClient.unallowed("the queue \(place.queue)", place.project)))
        case .changing: throw LiveHelperDaemonError.stageUnavailable
        case .none:
            return HelperRouteResponse(
                type: LoadPlaceWire.type,
                payload: LoadPlaceWire.refused("\(place.project) has no queue \(place.queue)"))
        }
        guard loadDeskWiring.begin(connection, peer: context.callerIdentity, desk: desk) else {
            throw LoadDeskRefusal.noConnection
        }
        var ancestry: [ProcessIdentity] = []
        var routine: RoutineRunOwner?
        let wired = loadDeskWiring.routine
        let routineRuns = await wired?.runs() == true
        // Always: a run of the file queue names itself to nobody, and is
        // found above a waiter by its processes alone.
        if let caller = context.callerIdentity {
            ancestry = Self.ancestry(of: caller, in: try await processScans.fresh())
            if routineRuns { routine = await wired?.owning([caller] + ancestry) }
        }
        if let inside = place.inside {
            // Taken, but its command is not written yet, or the file is gone:
            // the wrapper asks again rather than wait for itself.
            guard let command = hall.files(project: place.project, name: place.queue)
                .taken(under: inside, places: QueueDescription.maximumPlaces)?.command
            else { throw LiveHelperDaemonError.stageUnavailable }
            if ancestry.contains(command) {
                return HelperRouteResponse(type: LoadPlaceWire.type, payload: LoadPlaceWire.inPlace)
            }
        }
        var found: JSONValue?
        if routine == nil, case let (kind, known?)? = try? await standing(of: context), kind != .outside {
            found = known
        }
        let take = LoadTake(
            ask: LoadAsk(
                label: place.label, command: place.command, cwd: place.cwd,
                session: found.flatMap(Self.sessionID),
                sessionName: routine.map { "@\($0.routineKey) \($0.title)" } ?? found.flatMap(sessionName),
                root: context.callerIdentity, keeper: context.callerIdentity, thread: context.thread,
                within: place.within, ancestry: ancestry, onward: place.onward,
                waitsOwner: place.waitsOwner),
            since: place.since, holding: place.holding)
        return try await stand(take, in: key, of: hall, desk: desk, connection: connection)
    }

    private enum PlaceTake {
        case outside(LoadPlaceWire.OutsideReason)
        case take(LoadTake)
    }

    /// Whose run it is and where it stands, as the desk takes it.
    ///
    /// The first request of a run is let in only from a session the owner made
    /// Saqlume's (R6, R7), as `run_in_app` is: a run from his terminal goes
    /// the file queue's way. A run back with its `since` or its lock stood in
    /// the queue or holds a place already, and is not asked again: its
    /// session is named if the helper knows it, by a later cycle if it does
    /// not yet (`nameRuns`), and nothing hangs on it.
    ///
    /// The root of the run is the caller, the wrapper whose command it is; a
    /// holder's (`--hold`) is its `owner`, the script it holds the place for,
    /// taken only if it is the caller's parent in a table read now.
    private nonisolated func placeTake(
        _ place: LoadPlaceRequest, context: RequestContext
    ) async throws -> PlaceTake {
        guard let caller = context.callerIdentity else { return .outside(.notOwn) }
        // A periodic command's run is the helper's own, watched or not
        // (task 152, R5): its requests are found by the command's tree.
        var processes: [ProcessSnapshot] = []
        var routine: RoutineRunOwner?
        if let wired = loadDeskWiring.routine, await wired.runs() {
            processes = try await processScans.fresh()
            routine = await wired.owning([caller] + Self.ancestry(of: caller, in: processes))
        }
        // Inside a project's queue a run is let in whoever asks it (task 543):
        // past the desk it would wait for the files where nobody sees that
        // those who hold them wait for it.
        var ancestry: [ProcessIdentity] = []
        var isWithin = false
        if !place.within.isEmpty {
            if processes.isEmpty { processes = try await processScans.fresh() }
            ancestry = Self.ancestry(of: caller, in: processes)
            isWithin = await loadDeskWiring.hall?.stands(within: place.within, lineage: Set([caller] + ancestry)) == true
        }
        var found: JSONValue?
        if routine != nil {
            found = nil
        } else if !isWithin, place.holding == nil, place.parked == nil, place.since == nil {
            guard shared.settings().monitoringEnabled else { return .outside(.monitoringOff) }
            // `stageUnavailable` before the first cycle and `sessionUnsettled`
            // for an agent the last cycle did not see are thrown: the wrapper
            // asks again.
            guard case let (.own, own?) = try await standing(of: context) else { return .outside(.notOwn) }
            found = own
        } else if case let (kind, known?)? = try? await standing(of: context), kind != .outside {
            found = known
        }
        if processes.isEmpty, place.owner != nil || place.inside != nil {
            processes = try await processScans.fresh()
        }
        var root = caller
        if let owner = place.owner {
            guard let parent = Self.parent(of: caller, in: processes), parent.pid == owner else {
                throw LoadDeskRefusal.notTheOwner
            }
            root = parent
        }
        return .take(LoadTake(
            ask: LoadAsk(
                label: place.label, command: place.command, cwd: place.cwd,
                session: found.flatMap(Self.sessionID),
                sessionName: routine.map { "@\($0.routineKey) \($0.title)" } ?? found.flatMap(sessionName),
                root: root, loadClass: Self.loadClass(asked: place.loadClass, routine: routine),
                routine: routine.map {
                    LoadRoutine(
                        project: $0.project, key: $0.routineKey, title: $0.title, run: $0.run, away: $0.isAway)
                },
                pauses: place.pauses, keeper: caller, thread: context.thread,
                heavyRun: routine == nil && place.owner == nil ? heavyRun(ofWrapper: caller, cwd: place.cwd) : nil,
                within: place.within, ancestry: ancestry, isInQueue: isWithin),
            since: place.since,
            holding: place.holding,
            parked: place.parked,
            word: routine?.word,
            inside: place.inside,
            ancestry: place.inside == nil ? [] : Self.ancestry(of: caller, in: processes)))
    }

    /// Names the runs that came back while the helper did not know their
    /// session, most of them ahead of its first cycle, by where the cycle's
    /// own table and sessions put their wrapper: as `standing(of:)` would, a
    /// foreign session named too. One not found is looked for on the next
    /// cycle; until 2026-12-24 nobody looked again, and such a run was of an
    /// unknown session to its end (task 461).
    ///
    /// A run of a Codex thread is looked for every cycle: it is the
    /// thread's, not the window's that showed it as the run came. Left with
    /// that window, it read as the next thread's there, and its own did not
    /// know it (task 464). A thread no row shows keeps the window till that
    /// one shows another thread; the run is then of an unknown session.
    func nameRuns(
        on desk: LoadDesk, sessions: [TrackedAgentSession], rows: [AgentSession],
        processes: [ProcessSnapshot], shape: ProcessTreeShape
    ) async {
        var found: [String: (session: String?, name: String?)] = [:]
        for run in await desk.sought() {
            guard let keeper = run.ask.keeper else { continue }
            guard let session = CallerSession.find(
                caller: keeper, thread: run.ask.thread, in: processes, sessions: sessions, shape: shape)
            else {
                if let thread = run.ask.thread, shape.rootByThread[thread] == nil,
                   let window = sessions.first(where: { $0.id == run.ask.session })?.rootIdentity,
                   shape.rootByThread.values.contains(window) {
                    found[run.token] = (nil, nil)
                }
                continue
            }
            let name = Self.rowName(session.id, in: rows)
            if session.id == run.ask.session, run.ask.sessionName != nil || name == nil { continue }
            found[run.token] = (session.id, name)
        }
        if !found.isEmpty { await desk.name(found) }
    }

    /// The class of a request (task 152): a periodic run started by the
    /// owner's word goes first whatever its wrapper asked, one for while the
    /// owner is away goes last; any other run names its own.
    nonisolated static func loadClass(asked: LoadClass, routine: RoutineRunOwner?) -> LoadClass {
        guard let routine else { return asked }
        if routine.by == .owner || routine.by == .trigger { return .default }
        return routine.isAway ? .idle : asked
    }

    /// The name a waiter reads: the session's row as the window draws it —
    /// its name, else its vendor and process (`claude 3744`) — the id being
    /// a long key nobody reads. Nil for a session the snapshot has no row of.
    private nonisolated func sessionName(_ session: JSONValue) -> String? {
        Self.sessionID(session).flatMap { Self.rowName($0, in: shared.snapshot()?.agents ?? []) }
    }

    nonisolated static func rowName(_ id: String, in rows: [AgentSession]) -> String? {
        guard let row = rows.first(where: { $0.id == id }) else { return nil }
        if let name = row.name, !name.isEmpty { return name }
        return row.pid.map { "\(row.vendor.rawValue) \($0)" }
    }

    /// The queue as an agent reads it, and where the caller's runs stand
    /// (task 149). The caller is placed as a wrapper's first request is
    /// (`placeTake`): by the session of the MCP server's process, or of the
    /// thread Codex names. Where the helper cannot place it yet — before its
    /// first cycle, or in a session the last cycle did not see — the queue
    /// is read all the same, and the answer says the caller is not known yet.
    ///
    /// A run is the caller's when its session is the caller's: a subagent of
    /// Claude lives in its session's process, and a Codex run sits on its
    /// thread's session as the call does.
    private nonisolated func describeLoad(context: RequestContext) async throws -> HelperRouteResponse {
        guard let desk = loadDeskWiring.desk else { throw LoadDeskRefusal.noDesk }
        var runs = LoadDeskReading.Runs.notKnownYet
        var session: JSONValue?
        if !shared.settings().monitoringEnabled {
            runs = .atOnce(.monitoringOff)
        } else if case let (kind, found)? = try? await standing(of: context) {
            runs = kind == .own && found != nil ? .queued : .atOnce(.notOwn)
            if kind != .outside { session = found }
        }
        let state = await desk.state()
        let rows = shared.snapshot()?.agents ?? []
        let mine = session.flatMap(Self.sessionID)
        let payload = LoadDeskReading.payload(
            state, runs: runs, mine: mine, myName: mine.flatMap { Self.rowName($0, in: rows) },
            name: { Self.rowName($0, in: rows) },
            home: FileManager.default.homeDirectoryForCurrentUser.path)
        return HelperRouteResponse(type: LoadDeskReading.type, payload: payload)
    }

    nonisolated static func sessionID(_ session: JSONValue) -> String? {
        guard case let .object(fields) = session, case let .string(id)? = fields["id"] else { return nil }
        return id
    }

    /// The desk the owner's press is of; one that names no queue is of the
    /// heavy runs. Only for his window.
    private nonisolated func ownersDesk(_ queue: QueueKey?, context: RequestContext) async throws -> LoadDesk {
        guard try await passesOwnersLocks(context) else { throw LoadDeskRefusal.ownerOnly }
        guard let hall = loadDeskWiring.hall else { throw LiveHelperDaemonError.stageUnavailable }
        let queue = queue ?? .runs
        guard let desk = await hall.desk(queue) else { throw QueueRefusal.unknown(queue.name) }
        return desk
    }

    /// The owner holds the queue or lets it go; only from his window.
    private nonisolated func setLoadHold(
        _ held: Bool, of queue: QueueKey?, context: RequestContext
    ) async throws -> HelperRouteResponse {
        let desk = try await ownersDesk(queue, context: context)
        let was = await desk.state().held
        var saved = true
        do {
            try await desk.setHeld(held)
        } catch {
            // The queue is held all the same, until the helper restarts.
            saved = false
            Task { await self.logFailure(component: "load_desk", operation: "hold", error: error) }
        }
        return HelperRouteResponse(type: "load_hold", payload: [
            "held": .bool(held), "changed": .bool(was != held), "saved": .bool(saved),
        ])
    }

    /// The owner puts the waiting runs in the order of [tokens] (task 526);
    /// only from the window. A run gone or given its place since the press is
    /// passed over, and the snapshot shows the order that came of it.
    private nonisolated func setLoadOrder(
        _ tokens: [String], of queue: QueueKey?, context: RequestContext
    ) async throws -> HelperRouteResponse {
        let desk = try await ownersDesk(queue, context: context)
        var changed = true
        var saved = true
        do {
            changed = try await desk.order(tokens)
        } catch {
            // The order stands all the same, until the helper restarts.
            saved = false
            Task { await self.logFailure(component: "load_desk", operation: "order", error: error) }
        }
        return HelperRouteResponse(
            type: "load_order",
            payload: ["changed": .bool(changed), "saved": .bool(saved), "orders": .number(Double(await desk.orders))])
    }

    /// The owner stops the run of `token`: TERM, and KILL on every stop
    /// after the first, to each process of the run's tree but the one that
    /// holds the place.
    ///
    /// The order is guaranteed thus: the desk puts `stop` in the holder's
    /// stream before it returns, and this waits for the socket's word that the
    /// line was written whole into the holder's socket (`LoadEventOutlet`),
    /// up to `loadStopTold`, before the first signal. So a wrapper reading its
    /// socket after its command ends finds `stop` there, ahead of the end the
    /// signal brings, and exits as stopped by the owner (к2.5). A wrapper
    /// that reads nothing for two seconds, or whose line breaks, is signalled
    /// all the same.
    ///
    /// The tree is the root's in a table read after the wait: the root itself
    /// and every process below it, by parent and start time. The holder is
    /// spared, being the place's keeper: in a wrapper's run it is the root
    /// itself, and only its command's tree is signalled; a holder's root is
    /// its `owner`, which is signalled with all below it but the holder.
    /// Each process is signalled by the identity that table read moments ago
    /// holds, pid and start time, so a pid that went to another process since
    /// an older table is not among them.
    private nonisolated func stopLoadRun(
        _ token: String, of queue: QueueKey?, context: RequestContext
    ) async throws -> HelperRouteResponse {
        let desk = try await ownersDesk(queue, context: context)
        guard let stopping = await desk.stopping(token) else { throw LoadDeskRefusal.unknownRun }
        let (told, signalled) = try await signalStop(stopping)
        return HelperRouteResponse(type: "load_run_stopped", payload: [
            "kill": .bool(stopping.stop == .kill), "told": .bool(told), "signalled": .number(Double(signalled)),
        ])
    }

    /// The owner pauses the run of `token` or lets it go on (task 152). The
    /// answer waits for the tree to stand: a run that could not be stopped
    /// goes on, and the press is refused.
    private nonisolated func pauseLoadRun(
        _ token: String, _ paused: Bool, context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw LoadDeskRefusal.ownerOnly }
        guard let desk = loadDeskWiring.desk else { throw LiveHelperDaemonError.stageUnavailable }
        switch await desk.pause(token, paused) {
        case .unknown: throw LoadDeskRefusal.unknownRun
        case .cannot: throw LoadDeskRefusal.cannotPause
        case let .routine(run):
            guard try await pauseRoutine(RunKey(project: run.project, run: run.run), paused) else {
                throw LoadDeskRefusal.cannotPause
            }
            return HelperRouteResponse(type: "load_run_paused", payload: ["paused": .bool(paused)])
        case .done:
            break
        }
        await settleFreeze()
        // The stream of the desk's changes may have settled it first: what
        // became of the run is asked of the desk, not read of this settling.
        if paused, await desk.canPause(token) == false { throw LoadDeskRefusal.cannotPause }
        return HelperRouteResponse(type: "load_run_paused", payload: ["paused": .bool(paused)])
    }

    /// The owner pauses a periodic run's command or lets it go on: its desk
    /// keeps why it stands, for every request of it. False when it is not
    /// going or its tree could not be stopped.
    nonisolated func pauseRoutine(_ run: RunKey, _ paused: Bool) async throws -> Bool {
        guard let routine = loadDeskWiring.routine, await routine.pause(run, paused) else { return false }
        await settleFreeze()
        await noteRoutineSummary()
        if !paused { return true }
        return await routine.canPause(run)
    }

    /// Brings the trees of runs to what the desks say is to stand and to run
    /// lowered, and tells the desks what came of it. Nothing is read of the
    /// processes while there is nothing to do.
    ///
    /// The load desk hears of the periodic runs here and nowhere else: each
    /// settling reads the world after the one before it ended, so a later
    /// word is never overtaken by an earlier one.
    nonisolated func settleFreeze() async {
        let wiring = loadDeskWiring
        guard let desk = wiring.desk, let freezer = wiring.freezer else { return }
        let routine = wiring.routine
        let outcome = await freezer.settle {
            var standing: [FreezeWorld.Standing] = []
            if let routine {
                await desk.setRuns(await routine.words())
                standing = await routine.standing()
            }
            var world = await desk.freezeWorld()
            world.add(
                standing, adopted: await routine?.adopted() ?? [:], pastGrace: await desk.isPastGrace())
            if !world.standing.isEmpty { wiring.set(placeFiles: await desk.placeFileIDs()) }
            return world
        }
        await desk.settled(outcome)
        await routine?.settled(outcome)
        let left = await routine?.adopted().values.filter(\.lowered).map(\.root) ?? []
        await wiring.priority?.settle(await routine?.lowered() ?? [], left: Set(left))
    }

    /// The signals of a stop the desk told: the line first, then TERM or
    /// KILL to the run's tree but its keeper. Whether the line was written
    /// in time, and how many processes were signalled.
    private nonisolated func signalStop(_ stopping: LoadStopping) async throws -> (told: Bool, signalled: Int) {
        let connection = stopping.connection.raw
        let told = await loadDeskWiring.waitForStop(
            connection, number: loadDeskWiring.toldStop(connection), timeout: Self.loadStopTold)
        let spared = loadDeskWiring.peer(connection)
        if stopping.stood, stopping.stop == .term, let run = stopping.routine, let routine = loadDeskWiring.routine,
            await routine.stop(RunKey(project: run.project, run: run.run))
        {
            return (told, 1)
        }
        if stopping.stood, stopping.stop == .term, let root = stopping.root {
            // A run that stood hears TERM only once it goes on, and what is
            // left of its tree past the grace is killed whether or not its
            // wrapper is there to be asked of again.
            return (told, dependencies.runHands.treeStop.stop(root, sparing: spared.map { [$0] } ?? []).count)
        }
        if let run = stopping.routine, let routine = loadDeskWiring.routine {
            await routine.stoppedStep(RunKey(project: run.project, run: run.run))
        }
        let signal: StopSignal = stopping.stop == .kill ? .kill : .terminate
        var signalled = 0
        if let root = stopping.root {
            let processes = try await processScans.fresh()
            for process in Self.runTree(of: root, in: processes) where process != spared {
                if dependencies.stopSignals.send(signal, to: .process(process)) == .sent { signalled += 1 }
            }
        }
        return (told, signalled)
    }

    /// A run of the idle class gives its place up to one that cannot wait
    /// (task 152). A periodic run is interrupted by its desk, which stops
    /// its command's whole tree and writes why; any other run's tree is
    /// signalled as the owner's stop does it.
    nonisolated func giveUpPlace(_ stopping: LoadStopping) async {
        if let run = stopping.routine, let routine = loadDeskWiring.routine,
            await routine.interrupt(RunKey(project: run.project, run: run.run))
        {
            // The desk's line is in the stream already: counted, so the
            // owner's stop later waits for its own line.
            _ = loadDeskWiring.toldStop(stopping.connection.raw)
            return
        }
        do {
            _ = try await signalStop(stopping)
        } catch {
            await logFailure(component: "load_desk", operation: "yield", error: error)
        }
    }

    // MARK: - Process tree

    /// The table by pid, without the pids it holds twice: such a number is no
    /// process the table can name.
    private nonisolated static func byPID(_ processes: [ProcessSnapshot]) -> [Int32: ProcessSnapshot] {
        var found: [Int32: ProcessSnapshot] = [:]
        var twice = Set<Int32>()
        for process in processes where found.updateValue(process, forKey: process.identity.pid) != nil {
            twice.insert(process.identity.pid)
        }
        for pid in twice { found[pid] = nil }
        return found
    }

    /// The caller's parent, if the table holds the caller under its identity
    /// and a parent started no later than it.
    nonisolated static func parent(
        of caller: ProcessIdentity, in processes: [ProcessSnapshot]
    ) -> ProcessIdentity? {
        let table = byPID(processes)
        guard let me = table[caller.pid], me.identity == caller, let parent = table[me.parentPID],
              parent.identity.startTime <= me.identity.startTime
        else { return nil }
        return parent.identity
    }

    /// The caller's ancestors, nearest first, as the kernel draws them; a
    /// step to a parent that started after its child is no step, that pid
    /// having gone to another process.
    nonisolated static func ancestry(
        of caller: ProcessIdentity, in processes: [ProcessSnapshot]
    ) -> [ProcessIdentity] {
        let table = byPID(processes)
        guard var current = table[caller.pid], current.identity == caller else { return [] }
        var chain: [ProcessIdentity] = []
        for _ in 0..<64 {
            guard current.parentPID > 1, let parent = table[current.parentPID],
                  parent.identity.startTime <= current.identity.startTime
            else { break }
            chain.append(parent.identity)
            current = parent
        }
        return chain
    }

    /// The root and every process below it, the deepest first; nothing when
    /// the table does not hold the root under its identity.
    nonisolated static func runTree(
        of root: ProcessIdentity, in processes: [ProcessSnapshot]
    ) -> [ProcessIdentity] {
        let table = byPID(processes)
        guard let top = table[root.pid], top.identity == root else { return [] }
        var children: [Int32: [ProcessSnapshot]] = [:]
        for process in table.values.sorted(by: { $0.identity.pid < $1.identity.pid }) {
            children[process.parentPID, default: []].append(process)
        }
        var tree = [top]
        var seen: Set<Int32> = [top.identity.pid]
        var index = 0
        while index < tree.count {
            let node = tree[index]
            index += 1
            for child in children[node.identity.pid] ?? []
            where child.identity.startTime >= node.identity.startTime && seen.insert(child.identity.pid).inserted {
                tree.append(child)
            }
        }
        return tree.reversed().map(\.identity)
    }
}

/// The queues and the connections that asked them, under a lock of their own:
/// the socket tells of a connection's start and end without entering any
/// actor, and the routes read it from outside the daemon's.
final class LoadDeskWiring: @unchecked Sendable {
    private let lock = NSLock()
    private var heldFreezer: RunFreezer?
    private var heldPriority: RunTreePriority?
    private var heldLedger: HeavyRunLedger?
    private var heldHall: QueueHall?
    private var heldPlaceFiles: Set<LoadFileID> = []
    /// The connections the socket has opened and not yet closed.
    private var open: Set<UInt64> = []
    /// The connections that asked the desk, with their peers: the process a
    /// stop spares.
    private var asked: [UInt64: ProcessIdentity?] = [:]
    /// The desk each of them asked: one to a connection (task 543).
    private var asking: [UInt64: LoadDesk] = [:]
    /// The streams made and not yet taken by the socket.
    private var pending: [UInt64: AsyncStream<LoadEvent>] = [:]
    /// How many `stop` events each connection was given, and how many the
    /// socket has written.
    private var stopsTold: [UInt64: Int] = [:]
    private var stopsWritten: [UInt64: Int] = [:]
    private var waiters: [UInt64: [UInt64: (number: Int, resume: CheckedContinuation<Bool, Never>)]] = [:]
    private var nextWaiter: UInt64 = 0
    private var heldRoutine: RoutineOnLoadDesk?

    /// The desk of the machine's heavy runs, the hall's.
    var desk: LoadDesk? { hall?.runs }

    /// The desk of periodic tasks as the load desk's routes ask it.
    var routine: RoutineOnLoadDesk? { lock.withLock { heldRoutine } }

    func set(routine: RoutineOnLoadDesk?) {
        lock.withLock { heldRoutine = routine }
    }

    func set(
        hall: QueueHall?, freezer: RunFreezer? = nil, priority: RunTreePriority? = nil, ledger: HeavyRunLedger? = nil
    ) {
        lock.withLock {
            heldFreezer = freezer
            heldPriority = priority
            heldLedger = ledger
            heldHall = hall
        }
    }

    /// All the queues (tasks 543 and 548).
    var hall: QueueHall? { lock.withLock { heldHall } }

    /// The desk the connection stands at; nil for one that asked none.
    func desk(of connection: UInt64) -> LoadDesk? { lock.withLock { asking[connection] } }

    /// What was measured of runs, heavy and light (task 463).
    var ledger: HeavyRunLedger? { lock.withLock { heldLedger } }

    /// The hand that stops and wakes runs, one to a desk (task 152).
    var freezer: RunFreezer? { lock.withLock { heldFreezer } }

    /// The hand that lowers runs' priority, one to a desk.
    var priority: RunTreePriority? { lock.withLock { heldPriority } }

    /// The places' files as of the last settling: a process that has one
    /// open keeps its place even stopped.
    var placeFiles: Set<LoadFileID> { lock.withLock { heldPlaceFiles } }

    func set(placeFiles: Set<LoadFileID>) {
        lock.withLock { heldPlaceFiles = placeFiles }
    }

    func opened(_ connection: UInt64) {
        _ = lock.withLock { open.insert(connection) }
    }

    /// A request of `connection` begins; false when the connection has
    /// already ended, which the request must not outlive, or stands at
    /// another desk, whose places it would leave behind.
    func begin(_ connection: UInt64, peer: ProcessIdentity?, desk: LoadDesk? = nil) -> Bool {
        lock.withLock {
            guard open.contains(connection), asking[connection] == nil || asking[connection] === desk else { return false }
            asked[connection] = peer
            asking[connection] = desk
            return true
        }
    }

    /// The stream the desk made, kept for the socket; false when the
    /// connection ended while the desk was asked, and its request is to go.
    func keep(_ connection: UInt64, events: AsyncStream<LoadEvent>) -> Bool {
        lock.withLock {
            guard open.contains(connection) else { return false }
            pending[connection] = events
            return true
        }
    }

    func takeEvents(_ connection: UInt64) -> AsyncStream<LoadEvent>? {
        lock.withLock { pending.removeValue(forKey: connection) }
    }

    func peer(_ connection: UInt64) -> ProcessIdentity? {
        lock.withLock { asked[connection] ?? nil }
    }

    /// The connection ended: forgotten, and whether it had asked the desk.
    /// A stop waiting for its line is let go.
    func closed(_ connection: UInt64) -> Bool {
        let (wasAsked, gone) = lock.withLock {
            open.remove(connection)
            pending[connection] = nil
            asking[connection] = nil
            stopsTold[connection] = nil
            stopsWritten[connection] = nil
            let gone = waiters.removeValue(forKey: connection).map { Array($0.values) } ?? []
            return (asked.removeValue(forKey: connection) != nil, gone)
        }
        for waiter in gone { waiter.resume.resume(returning: false) }
        return wasAsked
    }

    /// A `stop` was put in the connection's stream: its number among the
    /// connection's stops, which `waitForStop` waits to see written.
    func toldStop(_ connection: UInt64) -> Int {
        lock.withLock {
            let number = (stopsTold[connection] ?? 0) + 1
            stopsTold[connection] = number
            return number
        }
    }

    /// The socket wrote `event` to `connection` whole.
    func written(_ connection: UInt64, _ event: LoadEvent) {
        guard case .stop = event else { return }
        let ready: [CheckedContinuation<Bool, Never>] = lock.withLock {
            guard open.contains(connection) else { return [] }
            let count = (stopsWritten[connection] ?? 0) + 1
            stopsWritten[connection] = count
            let done = (waiters[connection] ?? [:]).filter { $0.value.number <= count }
            for id in done.keys { waiters[connection]?[id] = nil }
            return done.values.map(\.resume)
        }
        for waiter in ready { waiter.resume(returning: true) }
    }

    /// Whether the connection's stop number `number` was written within
    /// `timeout`; false on the timeout or when the connection ends first.
    func waitForStop(_ connection: UInt64, number: Int, timeout: Duration) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let id: UInt64? = lock.withLock {
                guard open.contains(connection), (stopsWritten[connection] ?? 0) < number else { return nil }
                nextWaiter += 1
                waiters[connection, default: [:]][nextWaiter] = (number, continuation)
                return nextWaiter
            }
            guard let id else {
                let written = lock.withLock { (stopsWritten[connection] ?? 0) >= number }
                continuation.resume(returning: written)
                return
            }
            Task {
                try? await Task.sleep(for: timeout)
                let late = self.lock.withLock { self.waiters[connection]?.removeValue(forKey: id) }
                late?.resume.resume(returning: false)
            }
        }
    }
}

/// What the load desk's routes ask the desk of periodic tasks (task 152);
/// a case puts its own here.
struct RoutineOnLoadDesk: Sendable {
    /// Whether a command of a run goes now.
    var runs: @Sendable () async -> Bool
    /// The run whose command is among the caller and its ancestors.
    var owning: @Sendable ([ProcessIdentity]) async -> RoutineRunOwner?
    /// Interrupts the run so another may have its place; false when its
    /// command is not the helper's.
    var interrupt: @Sendable (RunKey) async -> Bool
    /// The owner pauses the run or lets it go on; false when it cannot be.
    var pause: @Sendable (RunKey, Bool) async -> Bool = { _, _ in false }
    /// Whether it can be, asked again once the trees are settled.
    var canPause: @Sendable (RunKey) async -> Bool = { _ in false }
    /// The owner's answer to the run's question; false when it asks none.
    var answer: @Sendable (RunKey, AwayReturn) async -> Bool = { _, _ in false }
    /// The owner stops a run that stands, whole; false when its command is
    /// not the helper's.
    var stop: @Sendable (RunKey) async -> Bool = { _ in false }
    /// The owner stopped a step of a run that goes on.
    var stoppedStep: @Sendable (RunKey) async -> Void = { _ in }
    /// Every run going and what it is to do.
    var words: @Sendable () async -> [RunKey: LoadRunWord] = { [:] }
    var standing: @Sendable () async -> [FreezeWorld.Standing] = { [] }
    var lowered: @Sendable () async -> Set<ProcessIdentity> = { [] }
    /// The commands of the helper before (task 357).
    var adopted: @Sendable () async -> [RunKey: AdoptedTree] = { [:] }
    var settled: @Sendable (FreezeOutcome) async -> Void = { _ in }
    /// The processes above everyone in the projects' queues (task 543).
    var busy: @Sendable (Set<ProcessIdentity>) async -> Void = { _ in }
}

/// A load route refused.
enum LoadDeskRefusal: Error, Equatable, Sendable {
    /// One of the owner's routes, asked by someone else than his window.
    case ownerOnly
    /// No run holds a place under the token: it waits, it ended, or never was.
    case unknownRun
    /// A holder named as its `owner` a process that is not its parent.
    case notTheOwner
    /// A request with no connection of the socket, or one whose connection
    /// has ended.
    case noConnection
    /// This helper keeps no load desk: an agent runs its heavy commands as
    /// usual (task 149, R9).
    case noDesk
    /// A run that cannot be paused: an older wrapper's, a usual run of
    /// tests, or one whose tree could not be stopped (task 152).
    case cannotPause
}

extension LoadDeskRefusal: HelperRouteFailure, DiagnosticallyNameable {
    var routeFailureCode: String {
        switch self {
        case .ownerOnly: "owner_only"
        case .unknownRun: "unknown_load_run"
        case .notTheOwner: "not_the_owner"
        case .noConnection: "no_connection"
        case .noDesk: "no_load_queue"
        case .cannotPause: "cannot_pause"
        }
    }

    var routeFailureMessage: String {
        switch self {
        case .ownerOnly: "only the owner's window may hold the load queue, pause a run or stop it"
        case .unknownRun: "no run holds a place under that token"
        case .notTheOwner: "the owner named is not the caller's parent"
        case .noConnection: "a place is asked over a connection of its own, which this request has not"
        case .noDesk: "this saqlume has no queue of heavy runs"
        case .cannotPause: "this run cannot be paused"
        }
    }

    var diagnosticReason: String { routeFailureCode }
}

extension HelperRouteRequest {
    /// The load desk's routes, which the daemon answers outside its actor.
    var isTheLoadDesks: Bool {
        switch self {
        case .takeLoadPlace, .takeQueuePlace, .loadPlaceLocked, .loadPlaceMissed, .loadPlacePaused, .setLoadHold,
             .setLoadOrder, .stopLoadRun, .pauseLoadRun, .routinePauseRun, .routineReturnAnswer, .describeLoad, .checkHeavyRun: true
        default: false
        }
    }
}
