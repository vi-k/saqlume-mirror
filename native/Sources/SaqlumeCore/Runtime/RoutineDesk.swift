#if canImport(CryptoKit)
import CryptoKit
#endif
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// Runs the periodic tasks of every project the helper knows (task 84,
/// «Расписание в helper» of `docs/records/2026-12-13-periodic-tasks-design.md`):
/// a pointer of their headers, a tick that asks `RoutineBook` what to do
/// and writes it through the project's `TrackerDesk`, the commands it
/// started, the sessions' busy time and the prints of the commands the
/// owner saved. One for the helper.
actor RoutineDesk {
    /// How often the tick decides, on the monotonic clock.
    static let step: TimeInterval = 60

    private let trackers: @Sendable (String) async throws -> TrackerDesk
    private let commands: any RoutineCommandPort
    private let window: RoutineWindowPort
    private let prints: RoutinePrints
    /// The events that wait for their routines, and the incidents they come
    /// of (task 383).
    private let events: RoutineEventFile
    private let incidents: RoutineIncidents
    /// The kinds of events nothing is heard of, and why (`RoutineDeafness`).
    private var deaf: [String: RoutineDeafness] = [:]
    /// Why the begin of a routine's run could not be written, till one is.
    private var notWritten: [TaskKey: String] = [:]
    /// The routines something happened for since they were last decided.
    private var heard: Set<TaskKey> = []
    private let clock: @Sendable () -> Date
    private let monotonic: @Sendable () -> TimeInterval
    private let zone: @Sendable () -> TimeZone

    /// The periodic tasks of each project, as its tracker had them when
    /// last read.
    private(set) var pointer: [String: [RoutineKey: RoutineEntry]] = [:]
    /// The commands going which this helper watches, those it took up from
    /// the one before among them, by project and run.
    private var running: [RunKey: RunningCommand] = [:]
    /// Commands whose begin is being written, or is and the command has not
    /// started yet: this desk's, though no process is there.
    private var beginning: Set<RunKey> = []
    /// Routines a run of begins now, a session's too: another is not begun
    /// meanwhile, and their events are between two places.
    private var startingTasks: Set<TaskKey> = []
    /// Routines whose command a session set and the owner allowed since
    /// it waited: a routine of one run allowed past its moment runs late,
    /// with no missed line saying the helper was down (the review of task
    /// 393). Gone once its run begins.
    private var allowedAfterWaiting: Set<TaskKey> = []
    /// Runs whose end is being written: no one else ends them meanwhile.
    private var finishing: Set<RunKey> = []
    /// Runs whose command ended and whose end the tracker refused: still
    /// this desk's, written at a later tick from their folder, and no tick
    /// meanwhile fails them as runs whose helper went (review round 1 of
    /// task 357).
    private var unwritten: Set<RunKey> = []
    /// Runs taken up whose header could not be read yet: their tracker may
    /// be away, or name another run by now.
    private var unconfirmed: Set<RunKey> = []
    /// What was last written of each run for the helper after this one.
    private var remembered: [RunKey: RoutineRunMemory] = [:]
    /// How long each session run has been busy, in seconds, since this
    /// helper began counting.
    private var busy: [RunKey: Int] = [:]
    private var lastTick: TimeInterval?
    /// The two clocks when last held against each other (`noticeSleep`).
    private var lastLook: (wall: Date, monotonic: TimeInterval)?
    /// When the Mac was last seen back from sleep, on the monotonic clock.
    private var woke: TimeInterval?
    /// When each run's session was last told to go on (task 399), on the
    /// monotonic clock; a new helper counts anew.
    private var nudged: [RunKey: TimeInterval] = [:]
    /// When each run's session was first seen with the error of its last
    /// turn, on the monotonic clock: an error itself says no time.
    private var failedAt: [RunKey: TimeInterval] = [:]
    /// The words on their way to a run's session: a console may have to come
    /// up for them, and the cycle does not wait for it.
    private var nudging: [RunKey: Task<Void, Never>] = [:]
    /// The gate of runs for while the owner is away and the facts behind it,
    /// as the sampling cycle last said (task 152).
    private var away = AwayWorld.unread
    /// Why a run's command is being stopped: its end is an interruption,
    /// not a failure.
    private var interrupting: [RunKey: RoutineInterruption] = [:]
    /// The processes above everyone in the projects' queues (`setBusy`).
    private var aboveQueues: Set<ProcessIdentity> = []
    /// The seconds each command has worked, on the monotonic clock, with
    /// the waits for a place on the load desk and the time it stood or ran
    /// lowered left out, and where the count last stood.
    private var working: [RunKey: TimeInterval] = [:]
    private var workedTo: [RunKey: TimeInterval] = [:]
    /// Whose time counts now, and who has had a place on the load desk, as
    /// the last count saw them.
    private var counting: Set<RunKey> = []
    private var begun: Set<RunKey> = []
    /// Asks the load desk to tell a run's requests why they are stopped.
    private var loadStop: @Sendable (RunKey, RoutineInterruption) async -> Void = { _, _ in }
    /// Tells the load desk of the processes of a command stopped that this
    /// helper did not start: their requests name no run of its.
    private var treesStopped: @Sendable (Set<ProcessIdentity>) async -> Void = { _ in }
    /// Told when what the runs are to do changed: the trees are settled.
    private var runsChanged: @Sendable () -> Void = {}
    /// Where the helper publishes `saqlume-run`: a command finds it there.
    private var runBinary: String?
    /// Returns once this build's `saqlume-run` is published: the one before
    /// may keep no command (task 357).
    private let ready: @Sendable () async -> Void
    private let tuned: SettingsInForce
    /// The limit of a run whose routine names none.
    private var runLimit: Int { tuned()[.routineLimit] * 60 }
    /// What the window last heard of the summary.
    private var told: [RoutineSummary] = []

    init(
        trackers: @escaping @Sendable (String) async throws -> TrackerDesk,
        commands: any RoutineCommandPort, window: RoutineWindowPort, prints: RoutinePrints, eventsURL: URL? = nil,
        clock: @escaping @Sendable () -> Date, monotonic: @escaping @Sendable () -> TimeInterval,
        zone: @escaping @Sendable () -> TimeZone, ready: @escaping @Sendable () async -> Void = {},
        tuned: @escaping SettingsInForce = { .untouched }
    ) {
        self.tuned = tuned
        self.trackers = trackers
        self.commands = commands
        self.window = window
        self.prints = prints
        let events = RoutineEventFile(url: eventsURL)
        self.events = events
        incidents = RoutineIncidents(remembering: events.book.incidents)
        self.clock = clock
        self.monotonic = monotonic
        self.zone = zone
        self.ready = ready
    }

    // MARK: - The pointer

    /// Reads [project]'s periodic tasks anew, without a write: the helper's
    /// start reads every project it knows this way, and a change of a
    /// tracker reads its project again. A command whose task is gone is
    /// stopped — one whose tracker cannot be read is not: a disk taken away
    /// takes the tracker with it, and the task is still there.
    func refresh(project: String) {
        let index = TrackerScan.scan(project: project)
        guard index.hasHome else {
            pointer[project] = nil
            return
        }
        var entries: [RoutineKey: RoutineEntry] = [:]
        for item in index.routines.sorted {
            guard let routine = item.routine, let routineKey = item.routineKey else { continue }
            let history = Self.history(project: project, folder: item.folder)
            entries[routineKey] = RoutineEntry(
                routineKey: routineKey, title: item.title, folder: item.folder, routine: routine,
                runs: history, session: item.session)
        }
        pointer[project] = entries.isEmpty ? nil : entries
        events.book.keep(Set(index.routines.sorted.compactMap(\.routineKey)), of: project)
        settleEvents(of: project)
        for (key, command) in running where key.project == project && entries[command.routineKey] == nil
            && !RoutineScan.holds(command.routineKey, project: project)
        {
            // One made for a terminal and not begun is given up by the next
            // look at the folders (`dismiss`).
            stopTree(command)
            running[key] = nil
            runsChanged()
        }
    }

    /// Every project with a periodic task, read anew.
    func refresh(projects: Set<String>) {
        for project in projects.sorted() { refresh(project: project) }
    }

    private static func history(project: String, folder: String) -> [RoutineRunLine] {
        let path = SaqlumeFolder.path(of: folder, in: project) + "/" + RoutineFormat.runsFile
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        return RoutineFormat.runs(in: text)
    }

    private func header(_ project: String, _ entry: RoutineEntry) -> TrackerDocument? {
        let folder = SaqlumeFolder.path(of: entry.folder, in: project)
        let path = folder + "/" + RoutineFormat.file(in: folder)
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        let doc = TrackerFormat.parse(text)
        return doc.headerBroken ? nil : doc
    }

    // MARK: - Runs of the helper before (task 357)

    /// The projects whose routines of a number did not move apart yet: the
    /// move failed as the helper started (the tracker unread, git busy). The
    /// header of a run there cannot be read, and a command going is ended by
    /// nobody; the tick tries the move again (task 426, «Когда»).
    private(set) var awaitingMove: Set<String> = []

    func setAwaitingMove(_ projects: Set<String>) { awaitingMove = projects }

    /// What the header of a run's task says of the run.
    private enum HeaderWord {
        /// Its command goes.
        case command
        /// Nothing: the task is gone, its run is another, or this one is
        /// not in its command.
        case other
        /// It cannot be read now.
        case unread
    }

    private func headerWord(_ key: RunKey, routineKey: RoutineKey) -> HeaderWord {
        guard TrackerScan.hasHome(project: key.project), !awaitingMove.contains(key.project) else { return .unread }
        guard let entry = pointer[key.project]?[routineKey] else {
            return RoutineScan.holds(routineKey, project: key.project) ? .unread : .other
        }
        guard let doc = header(key.project, entry) else { return .unread }
        return doc.routineRun?.id == key.run && doc.routineRun?.phase == .command ? .command : .other
    }

    /// Takes up the runs whose folders are there and which this helper does
    /// not watch: as it starts, before its socket opens — the wrappers inside
    /// come back within a second and have to find their run — and before
    /// every tick. A run that goes is taken up whether or not its tracker can
    /// be read; one that ended is written once it can; one no header has is
    /// stopped, and its folder goes once it has.
    func adopt() async {
        let kept = commands.kept()
        // An end whose folder went is no one's to write any more.
        unwritten.formIntersection(kept.map { RunKey(project: $0.project, run: $0.id) })
        for order in kept {
            let key = RunKey(project: order.project, run: order.id)
            guard running[key] == nil, !beginning.contains(key), !finishing.contains(key) else { continue }
            var found = routineKey(of: order)
            if found.map({ pointer[key.project]?[$0] == nil || headerWord(key, routineKey: $0) != .command }) ?? true {
                refresh(project: key.project)
                found = routineKey(of: order)
            }
            guard let routineKey = found else {
                // An order of version 1 no header of a routine names, its
                // tracker read and its routines moved apart: no routine's.
                // Unread, or its routines still to move, it waits.
                if order.number != nil, TrackerScan.hasHome(project: key.project),
                    !awaitingMove.contains(key.project)
                {
                    await dismiss(order)
                }
                continue
            }
            let word = headerWord(key, routineKey: routineKey)
            if word == .other {
                await dismiss(order)
                continue
            }
            if word == .unread, commands.going(order) == nil { continue }
            // Made for a terminal by the helper before, its keeper not there
            // yet: waited for as this one's own (task 522).
            if let made = order.terminal, !commands.begun(order) {
                await awaitAgain(order, routineKey, made: made)
                continue
            }
            let adoption = commands.adopt(order, ended: { [weak self] result in
                Task { await self?.commandEnded(key: key, routineKey: routineKey, result: result) }
            })
            switch adoption {
            case let .going(start, memory):
                await take(order, routineKey, start, memory, confirmed: word == .command)
            case let .ended(result, memory):
                interrupting[key] = memory?.interrupting
                await commandEnded(key: key, routineKey: routineKey, result: result)
            }
        }
        for key in unconfirmed {
            guard let command = running[key] else {
                unconfirmed.remove(key)
                continue
            }
            refresh(project: key.project)
            switch headerWord(key, routineKey: command.routineKey) {
            case .unread: continue
            case .command: break
            case .other:
                // Its folder goes by `dismiss` at the next look.
                await treesStopped(stopTree(command))
                drop(key)
                runsChanged()
            }
            unconfirmed.remove(key)
        }
    }

    /// The routine of [order]: its key since task 426; for an order of
    /// version 1, which names a number gone, the routine whose header runs
    /// it. Nil for none of these.
    private func routineKey(of order: RoutineRunOrder) -> RoutineKey? {
        if let key = order.routine { return key }
        guard order.number != nil else { return nil }
        return pointer[order.project]?.first { $0.value.routine.run == order.id }?.key
    }

    /// A run no header has: the helper before fell between its start and the
    /// header, or the task was closed or removed meanwhile.
    private func dismiss(_ order: RoutineRunOrder) async {
        if let going = commands.going(order) {
            if let identity = going.identity {
                await treesStopped(
                    order.terminal == nil ? commands.stop(identity) : commands.stopInTerminal(identity))
            }
        } else if order.terminal != nil, !commands.begun(order) {
            // Under the lock: its line may be read yet, and starts nothing
            // then. Its keeper there this instant, the next look has it.
            _ = commands.giveUp(order)
        } else {
            commands.forget(project: order.project, owner: order.folderOwner, id: order.id)
        }
    }

    /// Goes on with a run as [memory] has it: the time that counted as the
    /// helper before went went on counting without it.
    private func take(
        _ order: RoutineRunOrder, _ routineKey: RoutineKey, _ start: RoutineCommandStart, _ memory: RoutineRunMemory?,
        confirmed: Bool
    ) async {
        let key = RunKey(project: order.project, run: order.id)
        let doc = pointer[order.project]?[routineKey].flatMap { header(order.project, $0) }
        var command = RunningCommand(
            pid: start.pid, identity: start.identity, routineKey: routineKey, title: order.title,
            by: memory?.by ?? doc?.routineRun?.by ?? .owner,
            whenAway: memory?.whenAway ?? (doc?.routineWhen == .away), log: start.log)
        command.adopted = true
        command.inTerminal = order.terminal != nil
        let now = monotonic()
        working[key] = 0
        workedTo[key] = now
        if let memory {
            command.say = memory.say
            command.plan = memory.plan
            command.pausedAt = memory.pausedAt
            command.saidBy = memory.saidBy
            command.stoodAt = memory.stoodAt
            command.cannotStand = memory.cannotStand
            command.stopping = memory.stopping
            command.wasLowered = memory.plan.lowered
            command.wasBegun = memory.begun
            working[key] = memory.worked + (memory.counting ? max(0, now - memory.workedTo) : 0)
            if memory.counting { counting.insert(key) }
            if memory.begun { begun.insert(key) }
            interrupting[key] = memory.interrupting
        }
        if command.inTerminal { command.cannotStand = true }
        running[key] = command
        if !confirmed { unconfirmed.insert(key) }
        note(command, Self.tookOver)
        // The KILL that was to follow the stop went with the helper that
        // sent it.
        if command.stopping || interrupting[key] != nil { await treesStopped(stopTree(command)) }
        remember(key, whole: true)
        runsChanged()
    }

    /// The line of a run's log where a new helper went on with it.
    static let tookOver = "a new helper took the run over"

    /// Writes what is known of run [key] for the helper after this one: when
    /// it changed, and with [whole] for the seconds alone.
    private func remember(_ key: RunKey, whole: Bool = false) {
        guard let command = running[key] else { return }
        let memory = RoutineRunMemory(
            by: command.by, whenAway: command.whenAway, say: command.say, plan: command.plan,
            pausedAt: command.pausedAt, saidBy: command.saidBy, stoodAt: command.stoodAt,
            cannotStand: command.cannotStand, stopping: command.stopping, interrupting: interrupting[key],
            begun: begun.contains(key), worked: working[key] ?? 0, workedTo: workedTo[key] ?? monotonic(),
            counting: counting.contains(key))
        if !whole, var last = remembered[key] {
            last.worked = memory.worked
            last.workedTo = memory.workedTo
            if last == memory { return }
        }
        remembered[key] = memory
        commands.remember(memory, project: key.project, owner: command.routineKey.value, id: key.run)
    }

    /// Stops [command]'s tree; in a terminal its keeper stays to write the
    /// end. The processes told; none for one not begun.
    @discardableResult
    private func stopTree(_ command: RunningCommand, grace: TimeInterval = RunTreeStop.grace) -> Set<ProcessIdentity> {
        guard let identity = command.identity else { return [] }
        return command.inTerminal
            ? commands.stopInTerminal(identity, grace: grace) : commands.stop(identity, grace: grace)
    }

    /// Run [key] is no longer this desk's to watch.
    private func drop(_ key: RunKey) {
        running[key] = nil
        working[key] = nil
        workedTo[key] = nil
        counting.remove(key)
        begun.remove(key)
        remembered[key] = nil
        unconfirmed.remove(key)
    }

    /// saqlume is being removed: every command is stopped, and killed after
    /// [grace]. Once the helper has gone nobody is left to stop one. Called
    /// with the cycle and the socket closed, so that none begins after.
    func stopAll(grace: TimeInterval = 3) async {
        var told: Set<ProcessIdentity> = []
        for command in running.values {
            if let order = command.awaited { _ = commands.giveUp(order) }
            told.formUnion(stopTree(command, grace: grace))
        }
        let until = Date().addingTimeInterval(grace + 1)
        while told.contains(where: commands.running), Date() < until {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    // MARK: - The tick

    /// Decides every periodic task once a minute: [facts] are the window
    /// and the sessions as the cycle sees them. False when it was not its
    /// minute yet.
    @discardableResult
    func tick(_ facts: RoutineTickFacts) async -> Bool {
        count(facts)
        noticeSleep()
        let now = monotonic()
        if let last = lastTick, now - last < Self.step { return false }
        lastTick = now
        await adopt()
        for key in running.keys { remember(key, whole: true) }
        for project in pointer.keys.sorted() {
            for routineKey in (pointer[project] ?? [:]).keys.sorted() {
                await decide(project: project, routineKey: routineKey, facts: facts)
            }
        }
        return true
    }

    /// Holds the two clocks against each other: the wall clock runs through
    /// the Mac's sleep and the monotonic one does not. At every cycle, not at
    /// the tick alone: the Mac wakes and sleeps several times in a minute
    /// with its lid shut (task 399).
    private func noticeSleep() {
        let look = (wall: clock(), monotonic: monotonic())
        defer { lastLook = look }
        guard let last = lastLook else { return }
        let slept = look.wall.timeIntervalSince(last.wall) - (look.monotonic - last.monotonic)
        if slept > LiveHelperDaemon.shortestSleepWorthNoticing { woke = look.monotonic }
    }

    /// [moment] of the monotonic clock on the wall clock as it stands now.
    private func wall(_ moment: TimeInterval) -> Date { clock().addingTimeInterval(moment - monotonic()) }

    /// The time since the last count is work of every command that went at
    /// its usual pace: lowered, a command takes several times as long, and
    /// its limit would end it over the owner's working day.
    private func count(_ facts: RoutineTickFacts) {
        let now = monotonic()
        for (key, command) in running {
            let since = workedTo[key] ?? now
            workedTo[key] = now
            if command.plan.reasons.isEmpty, !command.plan.lowered, !facts.waitsForPlace(key) {
                working[key, default: 0] += max(0, now - since)
                counting.insert(key)
            } else {
                counting.remove(key)
            }
            if facts.hadPlace(key) { begun.insert(key) }
            remember(key)
        }
    }

    private func decide(project: String, routineKey: RoutineKey, facts: RoutineTickFacts) async {
        guard var entry = pointer[project]?[routineKey], var doc = header(project, entry) else { return }
        // A run's end, or its begin, is on the disk a moment before the desk
        // has read it back: decided on the history before it, the next run
        // would keep no interval and take the events of the last (task 383).
        if entry.routine.run != doc.routineRun?.id {
            refresh(project: project)
            guard let now = pointer[project]?[routineKey], let its = header(project, now) else { return }
            (entry, doc) = (now, its)
        }
        guard let task = routineTask(doc, project: project, routineKey: routineKey) else { return }
        heard.remove(TaskKey(project: project, routineKey: routineKey))
        let world = world(
            project: project, routineKey: routineKey, folder: entry.folder, doc: doc, task: task, facts: facts)
        let step = RoutineBook.tick(task, world)
        await carry(step, project: project, routineKey: routineKey, doc: doc, world: world)
    }

    private func world(
        project: String, routineKey: RoutineKey, folder: String, doc: TrackerDocument, task: RoutineTask,
        facts: RoutineTickFacts
    ) -> RoutineWorld {
        var world = RoutineWorld(
            now: clock(), zone: zone(), windowOpen: facts.windowOpen, wokeAt: woke.map(wall),
            printMatches: printMatches(project: project, routineKey: routineKey, folder: folder, doc: doc))
        world.missedAfter = tuned().seconds(.routineMissed)
        world.awaitsAllow = prints.awaitsAllow(project: project, routineKey: routineKey)
        world.allowedAfterWaiting = allowedAfterWaiting.contains(TaskKey(project: project, routineKey: routineKey))
        world.away = away.hold
        world.sessionsSeen = facts.sessionsSeen
        if let run = task.run {
            let key = RunKey(project: project, run: run.id)
            world.nudgedAt = nudged[key].map(wall)
            world.ownsCommand = running[key] != nil || beginning.contains(key) || finishing.contains(key)
                || unwritten.contains(key)
            if run.phase == .command {
                world.commandSeconds = working[key].map { Int($0) }
                world.unlimited = running[key]?.inTerminal ?? (doc.routineTerminalPlace != nil)
            }
            if run.phase == .agent, let holder = doc.session {
                let seen = facts.session(holder)
                if seen.busy { busy[key, default: 0] += Int(Self.step) }
                world.session = RoutineSessionFacts(
                    alive: seen.alive, busySeconds: busy[key] ?? 0, busy: seen.busy,
                    turnFailure: seen.turnFailure.flatMap(Self.turnFailure),
                    started: RoutineStartedSession(
                        holder: holder, process: doc.sessionProcess, turnFailure: seen.turnFailure))
            }
            if run.phase == .launching, let order = Self.launch(run.id, project: project, routineKey: routineKey, doc: doc),
                let started = facts.started(order)
            {
                world.session = RoutineSessionFacts(
                    alive: true, busySeconds: 0, busy: facts.session(started.holder).busy,
                    turnFailure: started.turnFailure.flatMap(Self.turnFailure), started: started)
            }
            if world.session?.turnFailure == nil {
                failedAt[key] = nil
            } else {
                let seen = failedAt[key] ?? monotonic()
                failedAt[key] = seen
                world.session?.failedAt = wall(seen)
            }
        }
        return world
    }

    /// A Claude turn's `StopFailure` kind as the book reads it: the account's
    /// limit, a login it does not take, or any other error. A turn cut by
    /// Claude Code or another session (`HookEvent.cutKind`) is none: the run
    /// waits after it, as after any interrupt (task 189).
    static func turnFailure(_ kind: String) -> RoutineTurnFailure? {
        if kind.hasPrefix(HookEvent.cutPrefix) { return nil }
        return switch kind {
        case "rate_limit", "billing_error": .limit
        case "authentication_failed", "oauth_org_not_allowed", "verification_required", "cloud_credential_error",
            "account_on_hold":
            .login
        default: .failed
        }
    }

    private func carry(
        _ step: RoutineStep, project: String, routineKey: RoutineKey, doc: TrackerDocument, world: RoutineWorld
    ) async {
        switch step {
        case .none:
            return
        case let .arm(next):
            await write(project, routineKey, .arm(next))
        case let .begin(begin):
            allowedAfterWaiting.remove(TaskKey(project: project, routineKey: routineKey))
            await start(begin, project: project, routineKey: routineKey, doc: doc)
        case let .fail(failure):
            await fail(failure, project: project, routineKey: routineKey, doc: doc, world: world)
        case let .halt(halt):
            await write(project, routineKey, .finish(
                run: halt.begin.run.id, halt.finish, state: nil, note: Self.note(halt.finish, denied: false),
                begun: halt.begin))
        case let .nudge(nudge):
            tell(nudge, project: project, routineKey: routineKey, phase: doc.routineRun?.phase)
        }
    }

    // MARK: - A session told to go on (task 399)

    /// Types [nudge] into its session through the window, the cycle not
    /// waiting. Words that did not go — a turn going, the owner's words in
    /// the prompt, no window — count for nothing: a later tick tries again.
    private func tell(_ nudge: RoutineNudge, project: String, routineKey: RoutineKey, phase: RoutinePhase?) {
        let key = RunKey(project: project, run: nudge.run)
        guard nudging[key] == nil else { return }
        let order = RoutineSay(
            project: project, routineKey: routineKey, run: nudge.run, holder: nudge.session.holder,
            process: nudge.session.process, text: Self.words(nudge, routineKey: routineKey))
        nudging[key] = Task {
            defer { nudging[key] = nil }
            // The session may have taken the run, or ended it, since.
            guard let entry = pointer[project]?[routineKey], let doc = header(project, entry),
                doc.routineRun?.id == nudge.run, doc.routineRun?.phase == phase
            else { return }
            if await window.say(order) {
                nudged[key] = monotonic()
                failedAt[key] = nil
            }
        }
    }

    /// The window's words, not the owner's (`LiveHelperDaemon.isWindowsLine`).
    static func words(_ nudge: RoutineNudge, routineKey: RoutineKey) -> String {
        let words = switch nudge.kind {
        case .take: prompt(run: nudge.run, routineKey: routineKey)
        case .goOn:
            "\(HostWords.current.theMachine) slept and cut your turn off. Go on with run \(nudge.run) of routine \(routineKey), "
                + "and end it with finish_run."
        }
        return LiveHelperDaemon.windowsMark + words
    }

    /// Returns once no words are on their way: for the cases.
    func settleNudges() async {
        for task in nudging.values { await task.value }
    }

    // MARK: - Beginning a run

    private func start(_ begin: RoutineBegin, project: String, routineKey: RoutineKey, doc: TrackerDocument) async {
        let task = TaskKey(project: project, routineKey: routineKey)
        let key = RunKey(project: project, run: begin.run.id)
        // Two starts would share an id and a folder; a command no header
        // has any more may still be going out.
        guard !(begin.run.phase == .command
            ? starts(project: project, routineKey: routineKey) : startingTasks.contains(task))
        else { return }
        startingTasks.insert(task)
        defer {
            startingTasks.remove(task)
            settleEvents(of: project)
        }
        takeEvents(for: begin, project: project, routineKey: routineKey, doc: doc)
        switch begin.run.phase {
        case .command:
            await startCommand(begin, key: key, routineKey: routineKey, doc: doc)
        case .launching:
            guard await writeBegin(begin, project: project, routineKey: routineKey) else { return }
            // The window may take its time, and what happens meanwhile is for
            // the next run.
            startingTasks.remove(task)
            await launch(begin.run, project: project, routineKey: routineKey, doc: doc)
        case .waiting, .agent, .away:
            await writeBegin(begin, project: project, routineKey: routineKey)
        }
    }

    /// Begins a run of a command: its begin first and the command after it
    /// (task 383). The other way round, a tracker that cannot be written — a
    /// full disk, which the command may be there to clean — had the command
    /// killed midway at each try.
    private func startCommand(
        _ begin: RoutineBegin, key: RunKey, routineKey: RoutineKey, doc: TrackerDocument
    ) async {
        let project = key.project
        guard let command = doc.routineCommand else {
            giveBackEvents(of: begin.run.id, project: project, routineKey: routineKey)
            return
        }
        beginning.insert(key)
        defer { beginning.remove(key) }
        await ready()
        var order = RoutineCommandOrder(
            project: project, owner: .routine(routineKey), id: begin.run.id, command: command,
            title: pointer[project]?[routineKey]?.title ?? "",
            state: stateData(project: project, routineKey: routineKey),
            folder: pointer[project]?[routineKey].map { SaqlumeFolder.path(of: $0.folder, in: project) })
        order.idle = doc.routineWhen == .away && begin.run.by.isByRule
        order.runBinary = runBinary
        let taken = Self.taken(events.book[project, routineKey], by: begin.run.id) ?? RoutineRunEvents(events: [])
        order.events = try? JSONEncoder().encode(taken.told(notOver: incidents.notOver))
        order.event = taken.events.last?.word
        if let place = doc.routineTerminalPlace {
            await startInTerminal(begin, order, place, key: key, routineKey: routineKey, doc: doc)
            return
        }
        guard await writeBegin(begin, project: project, routineKey: routineKey) else { return }
        // Closed, or its end is being written, while the begin was.
        guard !finishing.contains(key), headerWord(key, routineKey: routineKey) == .command else { return }
        guard let started = commands.start(order, ended: { [weak self] result in
            Task { await self?.commandEnded(key: key, routineKey: routineKey, result: result) }
        }) else {
            // The shell did not start, as a shell that finds no command
            // ends: `exit 127`.
            beginning.remove(key)
            await failGoing(key, routineKey: routineKey, in: .command, why: RoutineWhy.exit(127))
            return
        }
        running[key] = RunningCommand(
            pid: started.pid, identity: started.identity, routineKey: routineKey, title: order.title,
            by: begin.run.by, whenAway: doc.routineWhen == .away, log: started.log)
        working[key] = 0
        workedTo[key] = monotonic()
        beginning.remove(key)
        await review(key)
        remember(key)
    }

    /// Writes the begin of a run. Not written, the run is none, and what it
    /// took waits again.
    @discardableResult
    private func writeBegin(_ begin: RoutineBegin, project: String, routineKey: RoutineKey) async -> Bool {
        if await write(project, routineKey, .begin(begin, process: nil)) { return true }
        giveBackEvents(of: begin.run.id, project: project, routineKey: routineKey)
        return false
    }

    /// Ends run [key], still in [phase], as failed for [why].
    private func failGoing(_ key: RunKey, routineKey: RoutineKey, in phase: RoutinePhase, why: String) async {
        let project = key.project
        refresh(project: project)
        guard let entry = pointer[project]?[routineKey], let doc = header(project, entry),
            let task = routineTask(doc, project: project, routineKey: routineKey), task.run?.id == key.run,
            task.run?.phase == phase
        else { return }
        let end = RoutineEnd(
            outcome: .failed, report: doc.routineRunReport?.report ?? "", why: why,
            log: doc.routineRunReport.map { _ in key.run }, at: clock())
        guard let finish = RoutineBook.finish(task, end, zone: zone()) else { return }
        await write(project, routineKey, .finish(run: key.run, finish, state: nil, note: Self.note(finish, denied: false)))
    }

    // MARK: - What happened (task 383)

    /// The incidents as the cycle's inputs have them, looked at whether or
    /// not any routine waits: what stands must not lag behind. Before the
    /// base is written, which may not be. True when something happened for a
    /// routine, and [decideOnEvents] is to follow.
    func observe(_ inputs: [RuleInput]) -> Bool {
        var said: [RoutineEvent] = []
        var changed = false
        for input in inputs {
            let taken = incidents.take(input)
            said += taken.events
            changed = changed || taken.changed
        }
        if changed { events.book.incidents = incidents.memory }
        return happened(said)
    }

    /// Something happened: it waits for every routine of every project whose
    /// rule names it. True when there is one.
    @discardableResult
    func happened(_ said: [RoutineEvent]) -> Bool {
        defer { events.save() }
        guard !said.isEmpty else { return false }
        var isForSome = false
        for (project, entries) in pointer {
            for (key, entry) in entries {
                guard let rule = entry.routine.rule, let waits = Self.events(of: entry),
                    listens(project: project, entry: entry)
                else { continue }
                for event in said where waits.wait(for: event) {
                    events.book.hear(event, project: project, key: key, rule: rule)
                    heard.insert(TaskKey(project: project, routineKey: key))
                    isForSome = true
                }
            }
        }
        return isForSome
    }

    /// Decides the routines something happened for, at once and not at the
    /// minute's tick.
    func decideOnEvents(_ facts: RoutineTickFacts) async {
        noticeSleep()
        while let next = heard.min(by: { ($0.project, $0.routineKey) < ($1.project, $1.routineKey) }) {
            heard.remove(next)
            await decide(project: next.project, routineKey: next.routineKey, facts: facts)
        }
    }

    private static func events(of entry: RoutineEntry) -> RoutineEvents? {
        entry.routine.rule.flatMap { try? RoutineRule.parse($0, zone: entry.routine.zone).get() }?.events
    }

    /// Whether what happens now is for the routine of [entry]: not for a
    /// paused one, nor for one whose command waits for the owner's Allow.
    private func listens(project: String, entry: RoutineEntry) -> Bool {
        entry.routine.status == .open && Self.events(of: entry) != nil
            && (entry.routine.runner == .agent || !prints.awaitsAllow(project: project, routineKey: entry.routineKey))
    }

    /// Holds the events of [project]'s routines against their headers as just
    /// read; those of a run that begins now wait for its begin to be written.
    private func settleEvents(of project: String) {
        defer { events.save() }
        guard events.book.routines[project] != nil else { return }
        for (key, entry) in pointer[project] ?? [:] where events.book[project, key] != nil {
            guard !startingTasks.contains(TaskKey(project: project, routineKey: key)),
                let doc = header(project, entry)
            else { continue }
            events.book.settle(
                project: project, key: key,
                RoutineEventBook.Header(
                    rule: entry.routine.rule, listens: listens(project: project, entry: entry),
                    run: doc.routineRun?.id, hasAttempt: doc.routineAttempt != nil,
                    ended: entry.runs.filter { $0.outcome != .missed }.map(\.id)))
        }
    }

    /// Run [begin] takes what waits for its routine, unless its command did
    /// its part already: the session has what it found.
    private func takeEvents(for begin: RoutineBegin, project: String, routineKey: RoutineKey, doc: TrackerDocument) {
        guard events.book[project, routineKey] != nil, doc.routineRunReport == nil else { return }
        var streak: Int? = nil
        if events.book[project, routineKey]?.run?.id != begin.run.id, begin.run.by == .event,
            let facts = routineTask(doc, project: project, routineKey: routineKey)?.events
        {
            streak = facts.isLinked ? facts.streak + 1 : 1
        }
        events.book.take(project: project, key: routineKey, run: begin.run.id, streak: streak)
        events.save()
    }

    private func giveBackEvents(of run: String, project: String, routineKey: RoutineKey) {
        events.book.giveBack(project: project, key: routineKey, run: run)
        events.save()
    }

    /// The header [doc] of a routine with what waits for it.
    private func routineTask(_ doc: TrackerDocument, project: String, routineKey: RoutineKey) -> RoutineTask? {
        guard var task = RoutineTask(doc, key: routineKey, limit: runLimit) else { return nil }
        task.events = task.rule?.events.map { facts(of: $0, project: project, routineKey: routineKey) }
        task.taken = Self.taken(events.book[project, routineKey])
        return task
    }

    /// What a run has taken of [notes]; with [run], only that run.
    private static func taken(_ notes: RoutineEventBook.Notes?, by run: String? = nil) -> RoutineRunEvents? {
        guard let taken = notes?.run, run == nil || taken.id == run else { return nil }
        return RoutineRunEvents(events: taken.events, dropped: taken.dropped)
    }

    /// What the run going of a routine is for, as its session is told it; nil
    /// when it is for no event.
    func toldEvents(project: String, routineKey: RoutineKey, run: String) -> JSONValue? {
        Self.taken(events.book[project, routineKey], by: run)?.told(notOver: incidents.notOver)
    }

    /// What of the events of a routine on [rule] decides its next run.
    private func facts(of rule: RoutineEvents, project: String, routineKey: RoutineKey) -> RoutineEventFacts {
        let notes = events.book[project, routineKey]
        let last = pointer[project]?[routineKey]?.runs.last { $0.outcome != .missed }
        let ended = last.flatMap { RoutineFormat.moment($0.ended) }
        var facts = RoutineEventFacts(
            apart: rule.apart ?? tuned()[.routineInterval] * 60, first: notes?.waiting.first?.at,
            streak: notes?.streak ?? 0, lastEnded: ended)
        if let ended, let started = last.flatMap({ RoutineFormat.moment($0.started) }) {
            let until = ended.addingTimeInterval(RoutineBook.runMakesEvents)
            facts.isLinked = notes?.waiting.contains { $0.at >= started && $0.at <= until } ?? false
        }
        return facts
    }

    /// Whether any routine is on events: only then is it asked what they are
    /// deaf to.
    var isOnEvents: Bool { pointer.values.contains { $0.values.contains { Self.events(of: $0) != nil } } }

    func hear(nothingOf deaf: [String: RoutineDeafness]) { self.deaf = deaf }

    /// What the row of a routine on events says beyond its header: what it
    /// will never hear of, and when it runs for what it has heard.
    private func say(_ row: inout RoutineSummary, of entry: RoutineEntry) {
        guard let rule = Self.events(of: entry), row.status == .open else { return }
        let never = deaf.filter { rule.moments[$0.key] != nil }
        row.deaf = never.isEmpty ? nil : never
        guard row.phase == nil, row.next == nil else { return }
        let facts = facts(of: rule, project: row.project, routineKey: row.key)
        let now = clock()
        if facts.first != nil, let until = facts.apartUntil(now: now), until > now {
            row.next = RoutineFormat.stamp(until, zone: zone())
        }
    }

    // MARK: - A command in the owner's terminal (task 522)

    /// How long the line typed into a terminal may take to begin: the files
    /// a shell reads as it starts take seconds.
    static let terminalPatience: TimeInterval = 30

    /// Makes the run ready, writes its begin, and only then asks the window
    /// for its terminal, waiting for neither the window nor the command: the
    /// window's answer comes by the connection its own Run now holds.
    private func startInTerminal(
        _ begin: RoutineBegin, _ order: RoutineCommandOrder, _ place: RoutinePlace, key: RunKey,
        routineKey: RoutineKey, doc: TrackerDocument
    ) async {
        guard let ready = commands.prepare(order, now: clock()) else {
            await failAtOnce(
                begin, why: RoutineWhy.terminalNotStarted.rawValue, project: key.project, routineKey: routineKey,
                doc: doc)
            return
        }
        watchForStart(ready.order, routineKey: routineKey, by: begin.run.by)
        guard await write(key.project, routineKey, .begin(begin, process: nil)) else {
            _ = commands.giveUp(ready.order)
            drop(key)
            return
        }
        beginning.remove(key)
        awaitStart(key, patience: Self.terminalPatience)
        let ask = RoutineTerminalOrder(
            project: key.project, routineKey: routineKey, title: order.title, run: key.run, place: place,
            by: begin.run.by, keeper: ready.keeper, address: ready.address)
        let window = self.window
        Task {
            if await !window.terminal(ask) { await self.terminalRefused(key) }
        }
    }

    /// The run of [order], which no process is of yet, is this desk's.
    private func watchForStart(_ order: RoutineRunOrder, routineKey: RoutineKey, by: RoutineTrigger) {
        let key = RunKey(project: order.project, run: order.id)
        var command = RunningCommand(
            pid: 0, identity: nil, routineKey: routineKey, title: order.title, by: by, whenAway: false,
            log: order.log)
        command.inTerminal = true
        command.awaited = order
        // A command that stands in the foreground is a terminal that hears
        // nobody.
        command.cannotStand = true
        running[key] = command
        working[key] = 0
        workedTo[key] = monotonic()
    }

    /// Looks for the start of run [key] till it is there or [patience] is
    /// over.
    private func awaitStart(_ key: RunKey, patience: TimeInterval) {
        let until = monotonic() + patience
        Task { [weak self] in
            while await self?.lookForStart(key, until: until) == true {
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    /// True while there is something to look for.
    private func lookForStart(_ key: RunKey, until: TimeInterval) async -> Bool {
        guard running[key]?.awaited != nil else { return false }
        if takeStart(key) { return false }
        if monotonic() >= until { await notStarted(key) }
        return running[key]?.awaited != nil
    }

    /// The keeper of run [key] as its folder has it now: watched from here
    /// like any other. False while it has not begun.
    @discardableResult
    private func takeStart(_ key: RunKey) -> Bool {
        guard var command = running[key], let order = command.awaited, commands.begun(order) else { return false }
        let routineKey = command.routineKey
        let adoption = commands.adopt(order, ended: { [weak self] result in
            Task { await self?.commandEnded(key: key, routineKey: routineKey, result: result) }
        })
        command.awaited = nil
        switch adoption {
        case let .going(start, _):
            command.pid = start.pid
            command.identity = start.identity
            running[key] = command
            workedTo[key] = monotonic()
            remember(key)
            runsChanged()
        case let .ended(result, _):
            running[key] = command
            Task { await self.commandEnded(key: key, routineKey: routineKey, result: result) }
        }
        return true
    }

    /// The window has no terminal for run [key].
    private func terminalRefused(_ key: RunKey) async {
        if !takeStart(key) { await notStarted(key) }
    }

    /// Ends run [key], whose line began nothing; nothing when its keeper is
    /// there after all.
    private func notStarted(_ key: RunKey) async {
        guard let command = running[key], let order = command.awaited, commands.giveUp(order) else { return }
        running[key]?.awaited = nil
        forgetLine(key, command.routineKey)
        await commandEnded(key: key, routineKey: command.routineKey, result: .notStarted(key.run, at: clock()))
    }

    /// The window takes back the line it has not typed yet.
    private func forgetLine(_ key: RunKey, _ routineKey: RoutineKey) {
        let window = self.window
        Task { await window.terminalEnd(key, routineKey) }
    }

    /// A helper before this one made the run of [order] ready at [made] and
    /// went: the window may have its line, and the time it has goes on.
    private func awaitAgain(_ order: RoutineRunOrder, _ routineKey: RoutineKey, made: Date) async {
        let key = RunKey(project: order.project, run: order.id)
        let doc = pointer[order.project]?[routineKey].flatMap { header(order.project, $0) }
        watchForStart(order, routineKey: routineKey, by: doc?.routineRun?.by ?? .owner)
        let left = Self.terminalPatience - clock().timeIntervalSince(made)
        guard left > 0 else {
            await notStarted(key)
            // Its keeper took it this instant.
            if running[key]?.awaited != nil { awaitStart(key, patience: 0) }
            return
        }
        awaitStart(key, patience: min(left, Self.terminalPatience))
    }

    /// The run of [key], closed by the owner before its command was seen:
    /// given up, or, its keeper at it already, seen now.
    private func settleStart(_ key: RunKey) async {
        for _ in 0..<100 {
            guard let command = running[key], let order = command.awaited else { return }
            if takeStart(key) { return }
            if commands.giveUp(order) {
                running[key]?.awaited = nil
                forgetLine(key, command.routineKey)
                return
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Whether a command of task [routineKey] is starting now, or one goes that
    /// is none of its header's.
    private func starts(project: String, routineKey: RoutineKey) -> Bool {
        startingTasks.contains(TaskKey(project: project, routineKey: routineKey))
            || commands.isBusy(project: project, owner: routineKey.value)
    }

    /// What the window is asked to start for [run]; nil without an agent.
    private static func launch(
        _ run: String, project: String, routineKey: RoutineKey, doc: TrackerDocument
    ) -> RoutineLaunch? {
        doc.routineAgent.map {
            RoutineLaunch(
                project: project, routineKey: routineKey, run: run, agent: $0, login: doc.routineLogin,
                model: doc.routineModel, prompt: prompt(run: run, routineKey: routineKey))
        }
    }

    private func launch(_ run: RoutineRunState, project: String, routineKey: RoutineKey, doc: TrackerDocument) async {
        guard let order = Self.launch(run.id, project: project, routineKey: routineKey, doc: doc) else { return }
        let refused = await window.launch(order)
        guard let why = refused else { return }
        // The window would not start it: the run fails now, and not at the
        // end of its patience.
        await failGoing(
            RunKey(project: project, run: run.id), routineKey: routineKey, in: .launching, why: why.rawValue)
    }

    /// The first words of a run's session (`trackerPeriodicRunPrompt`).
    static func prompt(run: String, routineKey: RoutineKey) -> String {
        "Run \(run) of routine \(routineKey): \(promptsOrder)"
    }

    private static let promptsOrder =
        "read it with describe_tracker, take it with take_task, do what it says, end with finish_run."

    /// Whether a session's message is the first words of a run (`prompt`),
    /// typed by the window: the run is taken only after them.
    static func isPrompt(_ message: String) -> Bool {
        let line = message.trimmingCharacters(in: .whitespacesAndNewlines)
        return line.range(
            of: #"^Run \S+ of routine \S+: "# + NSRegularExpression.escapedPattern(for: promptsOrder) + "$",
            options: .regularExpression) != nil
    }

    private func stateData(project: String, routineKey: RoutineKey) -> Data? {
        guard let entry = pointer[project]?[routineKey] else { return nil }
        let path = SaqlumeFolder.path(of: entry.folder, in: project) + "/" + RoutineFormat.stateFile
        return FileManager.default.contents(atPath: path)
    }

    // MARK: - Ending a run

    /// A command this helper watched ended, or one that ended before it
    /// looked. Its folder stays until its end is written: a tracker that
    /// cannot be read or written now has it at a later tick (`adopt`).
    func commandEnded(key: RunKey, routineKey: RoutineKey, result: RoutineCommandResult) async {
        guard finishing.insert(key).inserted else { return }
        defer { finishing.remove(key) }
        let stopped = running[key].map { $0.stopping || ($0.stepStopped && result.outcome == .failed) } ?? false
        drop(key)
        runsChanged()
        let interruption = interrupting.removeValue(forKey: key)
        refresh(project: key.project)
        guard headerWord(key, routineKey: routineKey) == .command, let entry = pointer[key.project]?[routineKey],
            let doc = header(key.project, entry),
            let task = routineTask(doc, project: key.project, routineKey: routineKey)
        else {
            if headerWord(key, routineKey: routineKey) == .other {
                commands.forget(project: key.project, owner: routineKey.value, id: key.run)
            }
            return
        }
        noticeSleep()
        let world = RoutineWorld(
            now: clock(), zone: zone(), windowOpen: await window.isOpen(), wokeAt: woke.map(wall))
        let at = min(result.at ?? world.now, world.now)
        var launches: RoutineRunState?
        let written: Bool
        if let interruption {
            // A quiet `nothing` and the next run waiting; the killed
            // command's memory is not taken, it may be half written.
            guard let finish = RoutineBook.interrupted(
                task, why: interruption, history: entry.runs, at: at, zone: zone())
            else { return }
            written = await write(key.project, routineKey, .finish(run: key.run, finish, state: nil, note: nil))
        } else if stopped {
            // The owner's stop: a quiet end that says so, not the signal it
            // was killed with, and no banner of a failure. The killed
            // command's memory is not taken, it may be half written.
            let end = RoutineEnd(
                outcome: .nothing, report: "", why: RoutineWhy.stoppedByOwner.rawValue, log: result.log,
                at: at, now: world.now, inTerminal: result.inTerminal)
            guard case let .finish(finish)? = RoutineBook.commandEnded(task, end, world) else { return }
            written = await write(key.project, routineKey, .finish(run: key.run, finish, state: nil, note: nil))
        } else {
            let end = RoutineEnd(
                outcome: result.outcome, report: result.report, why: result.why, log: result.log,
                next: result.next, nextReason: result.reason, at: at, now: world.now,
                inTerminal: result.inTerminal)
            switch RoutineBook.commandEnded(task, end, world) {
            case nil:
                return
            case let .finish(finish)?:
                written = await write(key.project, routineKey, .finish(
                    run: key.run, finish, state: result.state, note: Self.note(finish, denied: result.denied)))
            case let .handOver(begin, report)?:
                written = await write(key.project, routineKey, .handOver(begin, report, state: result.state))
                if begin.run.phase == .launching { launches = begin.run }
            }
        }
        guard written else {
            unwritten.insert(key)
            return
        }
        unwritten.remove(key)
        commands.forget(project: key.project, owner: routineKey.value, id: key.run)
        if let launches { await launch(launches, project: key.project, routineKey: routineKey, doc: doc) }
    }

    /// The run of a session ended by its `finish_run`: nil when no run of
    /// [run] is going in phase `agent`.
    func sessionFinished(
        project: String, routineKey: RoutineKey, run: String, end: RoutineEnd, state: Data?
    ) async throws -> Bool {
        refresh(project: project)
        guard let entry = pointer[project]?[routineKey], let doc = header(project, entry),
            let task = routineTask(doc, project: project, routineKey: routineKey), let going = task.run, going.id == run,
            going.phase == .agent,
            let finish = RoutineBook.finish(task, end, zone: zone())
        else { throw TrackerRefusal.routineNotRunning(routineKey) }
        busy[RunKey(project: project, run: run)] = nil
        nudged[RunKey(project: project, run: run)] = nil
        failedAt[RunKey(project: project, run: run)] = nil
        let desk = try await trackers(project)
        _ = try await desk.apply(.routine(
            key: routineKey, change: .finish(run: run, finish, state: state, note: Self.note(finish, denied: false))))
        refresh(project: project)
        // «Nothing»: the session is ended once its turn is over; a finding
        // or a stop leaves it for the owner.
        if end.outcome == .nothing, let holder = end.session ?? doc.session {
            _ = await window.end(RoutineSessionEnd(
                project: project, routineKey: routineKey, run: run, holder: holder, process: doc.sessionProcess, idle: true))
        }
        return true
    }

    private func fail(
        _ failure: RoutineFailure, project: String, routineKey: RoutineKey, doc: TrackerDocument, world: RoutineWorld
    ) async {
        guard let task = routineTask(doc, project: project, routineKey: routineKey) else { return }
        let key = RunKey(project: project, run: failure.begin.run.id)
        // The command ends of the stop below while its end is being written
        // here: that end is not another.
        guard finishing.insert(key).inserted else { return }
        defer { finishing.remove(key) }
        let inTerminal = running[key]?.inTerminal
            ?? (task.run?.phase == .command && doc.routineTerminalPlace != nil)
        if failure.killCommand {
            await settleStart(key)
            // A command this helper started, or one a helper before it did:
            // its tree, not its group alone (task 152).
            if let command = running[key] {
                stopTree(command)
            } else if let identity = doc.routineRunProcess, commands.running(identity) {
                await treesStopped(commands.stop(identity))
            }
            drop(key)
            runsChanged()
        }
        var goesOn = false
        // A run no session took has no holder written: its session is the
        // one found by its name, when there is one.
        let started = world.session?.started
        let holder = doc.session ?? started?.holder
        if failure.endSession, let holder {
            let ended = await window.end(RoutineSessionEnd(
                project: project, routineKey: routineKey, run: key.run, holder: holder,
                process: doc.session == nil ? started?.process : doc.sessionProcess, idle: false))
            goesOn = !ended && holder.hasPrefix(AgentVendor.codex.rawValue + " ")
        }
        busy[key] = nil
        nudged[key] = nil
        failedAt[key] = nil
        guard task.run != nil else {
            await failAtOnce(failure.begin, why: failure.why, project: project, routineKey: routineKey, doc: doc)
            return
        }
        // A run its command handed over keeps what the command found and
        // its log, though the session failed: the command's memory is
        // written, and it will not find it again (review round 2).
        let handed = doc.routineRunReport
        let end = RoutineEnd(
            outcome: .failed, report: handed?.report ?? "", why: failure.why, session: holder,
            log: task.run?.phase == .command || handed != nil ? key.run : nil, at: world.now,
            inTerminal: inTerminal)
        guard let finish = RoutineBook.finish(task, end, zone: world.zone) else { return }
        var note = Self.note(finish, denied: false)
        // A Codex turn lives past its terminal: one its server did not stop
        // goes on spending the limit, and the feed says so rather than a
        // failure that looks like a stop (task 321).
        if goesOn {
            note = note ?? RoutineRunNote()
            note?.codexGoesOn = true
        }
        await write(project, routineKey, .finish(run: key.run, finish, state: nil, note: note))
    }

    /// A run that fails as it begins: its counter, missed line and failed
    /// line in one commit.
    private func failAtOnce(
        _ begin: RoutineBegin, why: String, project: String, routineKey: RoutineKey, doc: TrackerDocument
    ) async {
        takeEvents(for: begin, project: project, routineKey: routineKey, doc: doc)
        guard var task = routineTask(doc, project: project, routineKey: routineKey) else { return }
        task.run = begin.run
        task.runs = begin.runs
        let end = RoutineEnd(outcome: .failed, report: "", why: why, at: clock())
        guard let finish = RoutineBook.finish(task, end, zone: zone()) else { return }
        let key = TaskKey(project: project, routineKey: routineKey)
        let isMine = startingTasks.insert(key).inserted
        defer {
            if isMine { startingTasks.remove(key) }
            settleEvents(of: project)
        }
        let written = await write(project, routineKey, .finish(
            run: begin.run.id, finish, state: nil, note: Self.note(finish, denied: false), begun: begin))
        if !written { giveBackEvents(of: begin.run.id, project: project, routineKey: routineKey) }
    }

    /// What the feed says of a run's end, or nil when nothing.
    static func note(_ finish: RoutineFinish, denied: Bool) -> RoutineRunNote? {
        let line = finish.line
        let note = RoutineRunNote(
            end: finish.noted
                ? RoutineRunNote.End(id: line.id, outcome: line.outcome, report: line.report, why: line.why) : nil,
            askedNext: finish.askedOnce ? line.next : nil,
            askedReason: finish.askedOnce ? line.nextReason : nil,
            denied: denied, lapsedShift: finish.lapsedShift)
        return note.isEmpty ? nil : note
    }

    /// Writes [change] of task [routineKey] in [project]; false when the
    /// tracker refused it. The pointer reads the project again after.
    @discardableResult
    private func write(_ project: String, _ routineKey: RoutineKey, _ change: RoutineChange) async -> Bool {
        defer { refresh(project: project) }
        do {
            try await trackers(project).applyRoutine(routineKey, change)
            notWritten[TaskKey(project: project, routineKey: routineKey)] = nil
            return true
        } catch {
            if case let .begin(begin, _) = change, begin.run.by.isByRule {
                notWritten[TaskKey(project: project, routineKey: routineKey)] =
                    (error as? any HelperRouteFailure)?.routeFailureMessage ?? error.localizedDescription
            }
            return false
        }
    }

    // MARK: - While the owner is away (task 152)

    /// The sampling cycle's gate, every five seconds: opened, the runs
    /// waiting for it are decided now; every run going does what its plan
    /// says by the facts (`AwayPlan`). True when a run for while the owner
    /// is away goes or waits and the Mac may be kept from idle sleep for it
    /// (choice 1A); one the owner paused is no reason to.
    @discardableResult
    func gate(_ world: AwayWorld, facts: RoutineTickFacts) async -> Bool {
        count(facts)
        noticeSleep()
        let opened = away.hold != nil && world.hold == nil
        away = world
        for key in running.keys.sorted(by: { ($0.project, $0.run) < ($1.project, $1.run) }) {
            await review(key)
            sayPlace(key, stands: facts.standsForPlace(key))
        }
        var wants = false
        for project in pointer.keys.sorted() {
            for (routineKey, entry) in (pointer[project] ?? [:]).sorted(by: { $0.key < $1.key }) {
                guard entry.routine.when == .away, let phase = entry.routine.phase, let id = entry.routine.run
                else { continue }
                if phase == .away { wants = true }
                if phase == .command {
                    let plan = running[RunKey(project: project, run: id)]?.plan
                    if plan?.reasons.contains(.owner) != true { wants = true }
                }
                if opened, phase == .away {
                    await decide(project: project, routineKey: routineKey, facts: facts)
                }
            }
        }
        return wants && world.mayHold
    }

    /// The command of run [key], if it is this helper's and not being
    /// stopped: one told to stop is never made to stand.
    private func going(_ key: RunKey) -> RunningCommand? {
        guard interrupting[key] == nil, let command = running[key], !command.stopping else { return nil }
        return command
    }

    /// What run [key] does now, by the facts, its way and the owner's word
    /// of it. One that cannot stand is interrupted, as every run was before
    /// a run could.
    ///
    /// One busy in a project's queue (`setBusy`) stands and is interrupted for
    /// no reason of these: they are kept, and it is reviewed again once it is
    /// busy no more.
    private func review(_ key: RunKey) async {
        guard var command = going(key) else { return }
        command.say.see(away.facts)
        // The task's own way as its header has it now: changed while the run
        // goes, it holds from the next look.
        let way = pointer[key.project]?[command.routineKey]?.routine.onReturn ?? away.way
        let lowers = command.identity.map(commands.canLower) ?? true
        var plan = command.isAway
            ? AwayPlan.away(way, away.facts, command.say, canLower: lowers) : AwayPlan.hand(command.say)
        if isBusy(command) { plan.reasons = [] }
        if command.cannotStand, let why = RoutineInterruption(plan.reasons) {
            running[key] = command
            await interrupt(key, why: why)
            return
        }
        let was = command.plan
        command.plan = plan
        if plan.reasons.isEmpty {
            command.pausedAt = nil
        } else {
            command.pausedAt = command.pausedAt ?? clock()
            // First said once its tree is seen standing (`settled`).
            if command.saidBy != nil { say(&command) }
        }
        if plan.lowered != was.lowered {
            note(command, plan.lowered ? "the owner is back: going on at a lower priority" : "back to the usual priority")
        }
        running[key] = command
        remember(key)
        if plan != was { runsChanged() }
    }

    private func isBusy(_ command: RunningCommand) -> Bool { command.identity.map(aboveQueues.contains) == true }

    /// The processes above everyone in the projects' queues now (task 543): a
    /// run whose command is among them would hold the queue up standing.
    func setBusy(_ processes: Set<ProcessIdentity>) async {
        aboveQueues = processes
        for key in running.keys.sorted(by: { ($0.project, $0.run) < ($1.project, $1.run) }) { await review(key) }
    }

    private func say(_ command: inout RunningCommand) {
        let by = LoadPauseBy.told(command.plan.reasons)
        guard command.saidBy != by else { return }
        command.saidBy = by
        command.stoodAt = command.stoodAt ?? command.pausedAt
        note(command, LoadRunClient.pauseWords(by.rawValue))
    }

    /// What the log of run [key] says once nothing keeps the run itself: its
    /// request [stands] for a place, given up or not got back yet, or the
    /// run went on. Its wrappers leave a pause to this log.
    private func sayPlace(_ key: RunKey, stands: Bool) {
        guard var command = going(key), command.plan.reasons.isEmpty else { return }
        if stands {
            guard command.saidBy != .yield else { return }
            note(command, command.saidBy == nil
                ? LoadRunClient.pauseWords(LoadPauseBy.yield.rawValue) : LoadRunClient.waitWords)
            command.saidBy = .yield
            command.stoodAt = command.stoodAt ?? clock()
        } else if let since = command.stoodAt {
            note(command, LoadRunClient.goneOnWords(after: clock().timeIntervalSince(since)))
            command.saidBy = nil
            command.stoodAt = nil
        }
        running[key] = command
        remember(key)
    }

    private func note(_ command: RunningCommand, _ line: String) { commands.note(line, log: command.log) }

    /// The owner pauses run [key] or lets it go on; false when its command
    /// is not going or cannot stand.
    func pause(_ key: RunKey, _ paused: Bool) async -> Bool {
        guard var command = going(key), command.identity != nil,
              !(paused && (command.cannotStand || isBusy(command)))
        else { return false }
        if paused { command.say.pause() } else { command.say.goOn(past: command.plan.reasons) }
        running[key] = command
        await review(key)
        return true
    }

    /// Whether run [key] can be paused: after a settling, false says its
    /// tree could not be stopped.
    func canPause(_ key: RunKey) -> Bool {
        going(key).map { $0.identity != nil && !$0.cannotStand } ?? false
    }

    /// The owner's answer to «the run goes, you are back»: for this return.
    func answer(_ key: RunKey, _ answer: AwayReturn) async -> Bool {
        guard var command = going(key), command.isAway else { return false }
        command.say.reply(answer)
        running[key] = command
        await review(key)
        return true
    }

    /// The owner's stop of a run that stands: the whole command, or the
    /// shell around the request stopped would stand for ever.
    func stop(_ key: RunKey) -> Bool {
        guard let command = going(key), command.identity != nil else { return false }
        running[key]?.stopping = true
        remember(key)
        stopTree(command)
        runsChanged()
        return true
    }

    /// The owner stopped a step of run [key] that went on: if the command
    /// fails after it, the failure is the owner's stop.
    func stoppedStep(_ key: RunKey) {
        running[key]?.stepStopped = true
    }

    /// What the load desk is to know of every run going.
    var words: [RunKey: LoadRunWord] {
        var words: [RunKey: LoadRunWord] = [:]
        for key in running.keys { words[key] = going(key).map(word) }
        return words
    }

    private func word(_ command: RunningCommand) -> LoadRunWord {
        LoadRunWord(
            reasons: command.plan.reasons, ownerHere: command.isAway && away.facts.ownerHere, idle: command.isAway,
            begun: command.wasBegun)
    }

    /// The commands taken up from the helper before: their trees may stand by
    /// its hand, and run lowered.
    var adopted: [RunKey: AdoptedTree] {
        running.compactMapValues { command in
            guard command.adopted, let root = command.identity else { return nil }
            return AdoptedTree(root: root, lowered: command.wasLowered)
        }
    }

    /// The commands that are to stand, whole.
    var standing: [FreezeWorld.Standing] {
        running.keys.compactMap { key in
            guard let command = going(key), !command.plan.reasons.isEmpty, let root = command.identity else { return nil }
            return FreezeWorld.Standing(want: .run(key), root: root)
        }
    }

    /// The commands that are to run at a lower priority.
    var lowered: Set<ProcessIdentity> {
        Set(running.keys.compactMap { key in going(key).flatMap { $0.plan.lowered ? $0.identity : nil } })
    }

    /// What a settling of the trees found: one that could not be stopped
    /// goes on from the owner's hand, and is interrupted for any other
    /// reason.
    func settled(_ outcome: FreezeOutcome) async {
        for case let .run(key) in outcome.memory.keys {
            guard var command = going(key), command.saidBy == nil, !command.plan.reasons.isEmpty else { continue }
            say(&command)
            running[key] = command
            remember(key)
        }
        for case let .run(key) in outcome.refused {
            guard var command = going(key), !command.cannotStand else { continue }
            command.cannotStand = true
            command.say.goOn(past: [])
            running[key] = command
            await review(key)
            runsChanged()
        }
    }

    /// Stops run [key]'s command for [why]: its requests on the load desk
    /// hear why, its tree gets TERM and KILL after the grace, and its end is
    /// written as an interruption. Nothing when the command is not this
    /// helper's or is already being stopped.
    ///
    /// True when the command is this helper's: whoever asked leaves its tree
    /// to this stop.
    @discardableResult
    func interrupt(_ key: RunKey, why: RoutineInterruption) async -> Bool {
        guard let command = running[key] else { return false }
        guard interrupting[key] == nil else { return true }
        interrupting[key] = why
        remember(key)
        await loadStop(key, why)
        stopTree(command)
        runsChanged()
        return true
    }

    /// Whether a command of a run goes now: only then may a request on the
    /// load desk be one (`runOwning`), and only then is the table read.
    var runsCommands: Bool { !running.isEmpty }
    var goingRuns: Set<RunKey> { Set(running.keys) }

    /// The sessions a run goes in or failed in, `claude <conversation>`, in
    /// lower case: this desk tells the first to go on itself, and has ended
    /// the others.
    func runHolders() -> Set<String> {
        Set(pointer.values.flatMap(\.values).flatMap { entry in
            [entry.session] + entry.runs.filter { $0.outcome == .failed }.map(\.session)
        }.compactMap { $0?.lowercased() })
    }

    /// The root of each command going and its task's title, those taken up
    /// from the helper before among them: they are not under this helper, so
    /// nothing else names them (task 606).
    func roots() -> [RunKey: (root: ProcessIdentity, title: String)] {
        running.compactMapValues { command in command.identity.map { ($0, command.title) } }
    }

    /// Whether the gate is to be read: an open task runs only while the
    /// owner is away, or a run goes — its schedule taken off midway, it would
    /// stand or run lowered for ever.
    var needsGate: Bool {
        if !running.isEmpty { return true }
        for tasks in pointer.values {
            for entry in tasks.values where entry.routine.when == .away && entry.routine.status == .open {
                return true
            }
        }
        return false
    }

    /// The run whose command is among [ancestry], the caller's ancestors:
    /// a run of a periodic command on the load desk, as it began — not as
    /// the header says, which may not hold the run yet.
    func runOwning(ancestry: [ProcessIdentity]) -> RoutineRunOwner? {
        let chain = Set(ancestry)
        // The first word of a command in a terminal may be to ask for a
        // place, before the look at its folder saw it begin.
        for key in running.filter({ $0.value.awaited != nil }).keys { takeStart(key) }
        for (key, command) in running {
            guard let identity = command.identity, chain.contains(identity) else { continue }
            return RoutineRunOwner(
                project: key.project, routineKey: command.routineKey, title: command.title, run: key.run, by: command.by,
                whenAway: command.whenAway, word: going(key).map(word))
        }
        return nil
    }

    func setLoadStop(_ stop: @escaping @Sendable (RunKey, RoutineInterruption) async -> Void) {
        loadStop = stop
    }

    func setTreesStopped(_ stopped: @escaping @Sendable (Set<ProcessIdentity>) async -> Void) {
        treesStopped = stopped
    }

    func setRunsChanged(_ changed: @escaping @Sendable () -> Void) { runsChanged = changed }

    func setRunBinary(_ path: String?) { runBinary = path }

    // MARK: - The owner's

    /// Whether [print] is the one the owner saved for task [routineKey].
    func printMatches(project: String, routineKey: RoutineKey, print: String) -> Bool {
        prints.matches(project: project, routineKey: routineKey, print: print)
    }

    /// Whether the runner, the command and the script of task [routineKey] in
    /// [folder], as its header [doc] and its folder have them now, are
    /// those the owner saved.
    private func printMatches(project: String, routineKey: RoutineKey, folder: String, doc: TrackerDocument) -> Bool {
        prints.matches(
            project: project, routineKey: routineKey,
            print: doc.routinePrint(script: RoutineSettings.script(project: project, folder: folder)))
    }

    /// The owner saved [settings] as task [routineKey]'s runner and command,
    /// and allowed the script whose print is [allowing]: the one the window
    /// showed them, never the folder's as it is now, so that a script
    /// changed past what they read waits for their Allow again. None
    /// allowed, a script waits for it too.
    func saved(project: String, routineKey: RoutineKey, settings: RoutineSettings, allowing: String? = nil) {
        refresh(project: project)
        let waited = prints.awaitsAllow(project: project, routineKey: routineKey)
        // A session's script the owner did not read goes on waiting quietly
        // for their Allow, rather than failing at each run (review round 2).
        if allowing == nil, settings.runner != .agent, prints.awaitsAllow(project: project, routineKey: routineKey),
            let entry = pointer[project]?[routineKey],
            RoutineSettings.script(project: project, folder: entry.folder) != nil
        {
            return
        }
        prints.set(
            project: project, routineKey: routineKey,
            print: RoutineSettings.print(
                runner: settings.runner, command: settings.command, scriptPrint: allowing,
                place: settings.place(keeping: pointer[project]?[routineKey]?.routine.place)))
        if waited { allowedAfterWaiting.insert(TaskKey(project: project, routineKey: routineKey)) }
    }

    /// The owner accepted an edit of task [routineKey] that leaves its runner,
    /// command and script as they were (task 334): its schedule is read
    /// again, and the print stays the one the owner saved. A command a
    /// session set goes on waiting for their Allow, and a script they
    /// allowed stays allowed (review of the design, finding 2).
    func rearm(project: String, routineKey: RoutineKey) {
        refresh(project: project)
    }

    /// A session added task [routineKey] with a command, which waits for the
    /// owner's Allow (task 84).
    func awaitAllow(project: String, routineKey: RoutineKey) {
        prints.awaitAllow(project: project, routineKey: routineKey)
    }

    /// The owner's Run now, or a trigger from outside: false when a run
    /// is going or the task is closed.
    func startNow(project: String, routineKey: RoutineKey, by: RoutineTrigger, windowOpen: Bool) async -> Bool {
        refresh(project: project)
        guard let entry = pointer[project]?[routineKey], let doc = header(project, entry),
            let task = routineTask(doc, project: project, routineKey: routineKey)
        else { return false }
        var world = RoutineWorld(now: clock(), zone: zone(), windowOpen: windowOpen)
        world.printMatches = printMatches(project: project, routineKey: routineKey, folder: entry.folder, doc: doc)
        guard let step = RoutineBook.startNow(task, by: by, world),
            task.runner == .agent
                ? !startingTasks.contains(TaskKey(project: project, routineKey: routineKey))
                : !starts(project: project, routineKey: routineKey)
        else { return false }
        await carry(step, project: project, routineKey: routineKey, doc: doc, world: world)
        return true
    }

    /// Decides task [routineKey] now, outside the minute: the owner closed it,
    /// and its run stops at once.
    func decideNow(project: String, routineKey: RoutineKey, facts: RoutineTickFacts) async {
        await adopt()
        refresh(project: project)
        noticeSleep()
        await decide(project: project, routineKey: routineKey, facts: facts)
    }

    // MARK: - The snapshot

    /// Every periodic task of every project for the window's snapshot: its
    /// state and last end, and the most important end the window has not
    /// announced with how many others; not the lines.
    var summary: [RoutineSummary] {
        pointer.keys.sorted().flatMap { project in
            (pointer[project] ?? [:]).values.sorted { $0.routineKey < $1.routineKey }.map {
                var row = RoutineSummary(project: project, entry: $0)
                say(&row, of: $0)
                // A run opened and waiting has not begun either.
                if row.status == .open, [nil, .away, .waiting].contains(row.phase) {
                    row.notWritten = notWritten[TaskKey(project: project, routineKey: $0.routineKey)]
                }
                if let id = $0.routine.run, let command = going(RunKey(project: project, run: id)) {
                    row.run = id
                    row.pausable = command.identity != nil && !command.cannotStand ? true : nil
                    row.lowered = command.plan.lowered ? true : nil
                    row.asks = command.plan.asks ? true : nil
                    if let since = command.pausedAt {
                        row.paused = RoutinePause(
                            by: LoadPauseBy.allCases.filter(command.plan.reasons.contains),
                            since: RoutineFormat.stamp(since, zone: zone()))
                    }
                }
                // A command edited past the window waits for the owner's
                // Allow; it runs no more until then.
                row.commandChanged = $0.routine.runner != .agent
                    && !prints.matches(
                        project: project, routineKey: $0.routineKey,
                        print: RoutineSettings.print(
                            runner: $0.routine.runner, command: $0.routine.command,
                            script: RoutineSettings.script(project: project, folder: $0.folder),
                            place: $0.routine.place))
                return row
            }
        }
    }

    /// The summary when it changed since the last call, nil when not.
    func changedSummary() -> [RoutineSummary]? {
        let now = summary
        guard now != told else { return nil }
        told = now
        return now
    }
}

/// A run of a project: the key of what the desk keeps per run.
struct RunKey: Hashable, Sendable {
    let project: String
    let run: String
}

private struct TaskKey: Hashable {
    let project: String
    let routineKey: RoutineKey
}

/// The tree of a command taken up from the helper before.
struct AdoptedTree: Equatable, Sendable {
    let root: ProcessIdentity
    /// It ran lowered.
    let lowered: Bool
}

private struct RunningCommand: Sendable {
    /// 0 for one in a terminal that has not begun.
    var pid: pid_t
    var identity: ProcessIdentity?
    let routineKey: RoutineKey
    /// The task's title, who started the run and whether the task waited
    /// for the owner to be away, as they were at its start.
    let title: String
    let by: RoutineTrigger
    let whenAway: Bool
    let log: String
    /// What the owner said of it, and what it does now (task 152).
    var say = AwayRunSay()
    var plan = AwayPlan()
    /// Since when it has a reason to stand.
    var pausedAt: Date?
    /// The reason its log last gave, `yield` while only a place is waited
    /// for, and since when by that log it stands.
    var saidBy: LoadPauseBy?
    var stoodAt: Date?
    /// Its tree could not be stopped once.
    var cannotStand = false
    /// The owner stopped it.
    var stopping = false
    /// The owner stopped one of its steps: a failure it ends with is the
    /// owner's stop, not the command's.
    var stepStopped = false
    /// The helper before this one started it, and as that one left it: with
    /// the lowered priority, and having had a place on the load desk.
    var adopted = false
    /// It runs in the owner's terminal, [identity] its keeper there (task
    /// 522).
    var inTerminal = false
    /// The run made ready for a terminal, till its keeper is seen there.
    var awaited: RoutineRunOrder?
    var wasLowered = false
    var wasBegun = false

    /// A run for while the owner is away: its task's condition, started by
    /// the schedule.
    var isAway: Bool { whenAway && by.isByRule }
}

/// A periodic task in the pointer: its header and its history, as last
/// read.
struct RoutineEntry: Equatable, Sendable {
    let routineKey: RoutineKey
    let title: String
    let folder: String
    let routine: TrackerItemRoutine
    let runs: [RoutineRunLine]
    /// The session holding its run, as the tracker writes it.
    var session: String? = nil
}

/// A run of a periodic command, found among a caller's ancestors.
struct RoutineRunOwner: Equatable, Sendable {
    let project: String
    let routineKey: RoutineKey
    let title: String
    let run: String
    let by: RoutineTrigger
    /// The task has `when: away`.
    let whenAway: Bool
    /// What the run is to do now; nil once it is being stopped.
    var word: LoadRunWord?

    /// A run for while the owner is away: its task's condition, started by
    /// the schedule.
    var isAway: Bool { whenAway && by.isByRule }
}

/// What the cycle tells the tick of the world.
struct RoutineTickFacts: Sendable {
    /// The app runs and takes snapshots.
    var windowOpen: Bool
    /// The sessions were looked at since the helper started: before that
    /// none lives for [session], whatever runs (task 321).
    var sessionsSeen = true
    /// Whether a request of the run waits for a place on the load desk: its
    /// command's limit does not count it.
    var waitsForPlace: @Sendable (RunKey) -> Bool = { _ in false }
    /// Whether a request of the run stands there.
    var standsForPlace: @Sendable (RunKey) -> Bool = { _ in false }
    /// Whether one ever had a place there.
    var hadPlace: @Sendable (RunKey) -> Bool = { _ in false }
    /// A session by its holder as the tracker writes it: whether it lives,
    /// whether it is busy now, and the kind of the error its last turn
    /// ended with.
    var session: @Sendable (String) -> (alive: Bool, busy: Bool, turnFailure: String?)
    /// The session the window started for a launch and that has not taken
    /// its run yet; nil while none is seen.
    var started: @Sendable (RoutineLaunch) -> RoutineStartedSession? = { _ in nil }

    init(
        windowOpen: Bool,
        session: @escaping @Sendable (String) -> (alive: Bool, busy: Bool, turnFailure: String?) = { _ in
            (false, false, nil)
        },
        waitsForPlace: @escaping @Sendable (RunKey) -> Bool = { _ in false },
        standsForPlace: @escaping @Sendable (RunKey) -> Bool = { _ in false },
        hadPlace: @escaping @Sendable (RunKey) -> Bool = { _ in false }
    ) {
        self.windowOpen = windowOpen
        self.session = session
        self.waitsForPlace = waitsForPlace
        self.standsForPlace = standsForPlace
        self.hadPlace = hadPlace
    }
}

/// What starts and stops a command: `RoutineCommandRunner`, or a case's
/// stand-in.
protocol RoutineCommandPort: Sendable {
    func start(
        _ order: RoutineCommandOrder, ended: @escaping @Sendable (RoutineCommandResult) -> Void
    ) -> RoutineCommandStart?
    /// Stops the command and its tree: TERM, KILL after the grace. The
    /// processes told.
    @discardableResult
    func stop(_ identity: ProcessIdentity, grace: TimeInterval) -> Set<ProcessIdentity>
    func running(_ identity: ProcessIdentity) -> Bool

    /// A run in the owner's terminal (task 522): made ready, whether it
    /// began, taken away before it did, and its command stopped, its
    /// [keeper] left to write the end.
    func prepare(_ order: RoutineCommandOrder, now: Date) -> RoutineTerminalReady?
    func begun(_ order: RoutineRunOrder) -> Bool
    func giveUp(_ order: RoutineRunOrder) -> Bool
    @discardableResult
    func stopInTerminal(_ keeper: ProcessIdentity, grace: TimeInterval) -> Set<ProcessIdentity>
    /// A line of the helper's own in the log of a command going.
    func note(_ line: String, log: String)

    /// The runs on disk, this helper's and the one before's (task 357).
    func kept() -> [RoutineRunOrder]
    func adopt(
        _ order: RoutineRunOrder, ended: @escaping @Sendable (RoutineCommandResult) -> Void
    ) -> RoutineAdoption
    func going(_ order: RoutineRunOrder) -> RoutineRunStarted?
    func isBusy(project: String, owner: String) -> Bool
    func remember(_ memory: RoutineRunMemory, project: String, owner: String, id: String)
    func forget(project: String, owner: String, id: String)
    /// Whether the run whose root is [identity] can go on at a lowered
    /// priority: always on the Mac; on Linux, a run in its own scope
    /// (task 397). One that cannot is paused instead.
    func canLower(_ identity: ProcessIdentity) -> Bool
}

/// What runs no command in a terminal, as a review's, has none ready.
extension RoutineCommandPort {
    func prepare(_ order: RoutineCommandOrder, now: Date) -> RoutineTerminalReady? { nil }
    func begun(_ order: RoutineRunOrder) -> Bool { false }
    func giveUp(_ order: RoutineRunOrder) -> Bool { true }
    @discardableResult
    func stopInTerminal(_ keeper: ProcessIdentity, grace: TimeInterval) -> Set<ProcessIdentity> {
        stop(keeper, grace: grace)
    }

    func canLower(_ identity: ProcessIdentity) -> Bool { true }

    @discardableResult
    func stop(_ identity: ProcessIdentity) -> Set<ProcessIdentity> { stop(identity, grace: RunTreeStop.grace) }

    @discardableResult
    func stopInTerminal(_ keeper: ProcessIdentity) -> Set<ProcessIdentity> {
        stopInTerminal(keeper, grace: RunTreeStop.grace)
    }
}

extension RoutineCommandRunner: RoutineCommandPort {
    func running(_ identity: ProcessIdentity) -> Bool { Self.running(identity) }

    #if os(Linux)
    /// A run in its own scope with the `cpu` controller (task 397); one
    /// started by a keeper of before, or where systemd gave it none, is not.
    func canLower(_ identity: ProcessIdentity) -> Bool {
        ProcessIdentity.current(identity.pid) == identity && LinuxRunScope.canLower(identity.pid)
    }
    #endif
}

/// What the desk asks of the window.
struct RoutineWindowPort: Sendable {
    /// Whether the app runs and takes snapshots.
    var isOpen: @Sendable () async -> Bool
    /// `app_call routine_launch`: start a run's session without a dialog;
    /// why the window would not, or nil when it started it or did not
    /// answer (the run waits for its session then).
    var launch: @Sendable (RoutineLaunch) async -> RoutineWhy?
    /// End a run's session: `app_call routine_end` with the window, the
    /// session's process by SIGTERM without, a Codex thread's turn through
    /// Codex's server first. False when its turn may go on.
    var end: @Sendable (RoutineSessionEnd) async -> Bool
    /// `app_call routine_say`: type into a run's session at rest; false when
    /// the words did not go (task 399).
    var say: @Sendable (RoutineSay) async -> Bool
    /// `app_call routine_terminal`: type the line of a run into a terminal
    /// (task 522); false when the window has none for it. No answer is no
    /// refusal: the run waits for its start.
    var terminal: @Sendable (RoutineTerminalOrder) async -> Bool = { _ in false }
    /// `app_call routine_terminal_end`: that run is over before it began, and
    /// a line not typed yet is not to be.
    var terminalEnd: @Sendable (RunKey, RoutineKey) async -> Void = { _, _ in }
}

/// A run made ready, for the window to start in a terminal of its (task 522).
struct RoutineTerminalOrder: Equatable, Sendable {
    let project: String
    let routineKey: RoutineKey
    let title: String
    let run: String
    let place: RoutinePlace
    let by: RoutineTrigger
    /// Where `saqlume-run` is, and what its `--terminal` is given.
    let keeper: String
    let address: String
}

struct RoutineSay: Equatable, Sendable {
    let project: String
    let routineKey: RoutineKey
    let run: String
    let holder: String
    let process: ProcessIdentity?
    let text: String
}

struct RoutineLaunch: Equatable, Sendable {
    let project: String
    let routineKey: RoutineKey
    let run: String
    let agent: String
    let login: String?
    let model: String?
    let prompt: String

    /// The end of the name of run [run]'s session, by the base of its id
    /// (task 426): `@<key>·<count>` for a key, `#<N>·<count>` for the number
    /// of a run begun before the move apart. What stands before it is the
    /// project's (`TrackerSessionNames.run`), and may change while the run
    /// goes (task 496): the session is told by this alone, for the count of
    /// a task only grows.
    static func sessionTail(run: String) -> String {
        let count = run.lastIndex(of: "-").map { String(run[run.index(after: $0)...]) } ?? run
        let base = RoutineFormat.runBase(run) ?? run
        return Int(base) != nil ? "#\(base)·\(count)" : "@\(base)·\(count)"
    }
}

struct RoutineSessionEnd: Equatable, Sendable {
    let project: String
    let routineKey: RoutineKey
    let run: String
    let holder: String
    let process: ProcessIdentity?
    /// Ended once its turn is over, after its run ended «nothing»; else at
    /// once, a turn going cut off: a run that failed.
    let idle: Bool
}

/// A periodic task as the snapshot carries it to the window.
struct RoutineSummary: Equatable, Sendable, Codable {
    var project: String
    var key: RoutineKey
    var title: String
    var status: RoutineStatus
    var rule: String?
    var next: String?
    var nextReason: String?
    /// The phase of the run going on, nil when none.
    var phase: RoutinePhase?
    var runner: RoutineRunner
    /// The last end: its outcome, report and moment.
    var last: RoutineRunLine?
    /// The most important end the window has not announced (found, then
    /// stopped, then failed), and how many others it has not.
    var unannounced: RoutineRunLine?
    var unannouncedOthers: Int
    /// The latest of the ends not announced: `routine_announced` marks
    /// every one up to it, the one banner said them all.
    var unannouncedThrough: String?
    /// The session holding the run going on, as the tracker writes it: the
    /// window shows the row waiting for the owner while that session does.
    var session: String?
    /// Its runner and command are not those the owner saved.
    var commandChanged = false
    /// The edits a session proposed that wait for the owner (task 334): the
    /// row says it waits for them, as for an Allow.
    var editsOpen = 0
    /// The condition over the rule (task 152): `away`, nil for none.
    var when: String?
    /// What its run does once the owner is back; nil as the settings say.
    var onReturn: String?
    /// When the run waiting in phase `away` fell due.
    var due: String?
    /// The run whose command goes, which the owner's presses on it name.
    var run: String?
    /// It stands, why and since when (task 152).
    var paused: RoutinePause?
    /// It can be paused; nil when not.
    var pausable: Bool?
    /// It goes at a lower priority while the owner is back.
    var lowered: Bool?
    /// The owner is asked what to do with it (`AwayReturn.ask`).
    var asks: Bool?
    /// Its rule runs once (task 393): the window need not read the rule
    /// for its sign and words. Written only when true.
    var once: Bool?
    /// It runs only when started (task 522). Written only when true.
    var manual: Bool?
    /// The terminal its command runs in, `bottom` or `terminal`; nil in the
    /// background (task 522).
    var place: String?
    /// The kinds of events its rule names and never hears of, and why; nil
    /// when it hears of them all (task 383).
    var deaf: [String: RoutineDeafness]?
    /// The tracker could not be written, and its run waits for that: why.
    var notWritten: String?

    enum CodingKeys: String, CodingKey {
        case project, key, title, status, rule, next, phase, runner, last, unannounced, session, when, due
        case run, paused, pausable, lowered, asks, once, manual, place, deaf
        case notWritten = "not_written"
        case onReturn = "on_return"
        case editsOpen = "edits_open"
        case nextReason = "next_reason"
        case unannouncedOthers = "unannounced_others"
        case unannouncedThrough = "unannounced_through"
        case commandChanged = "command_changed"
    }

    init(project: String, entry: RoutineEntry) {
        self.project = project
        key = entry.routineKey
        title = entry.title
        status = entry.routine.status
        rule = entry.routine.rule
        next = entry.routine.next
        nextReason = entry.routine.nextReason
        phase = entry.routine.phase
        runner = entry.routine.runner
        last = entry.runs.last { $0.outcome != .missed }
        let waiting = entry.runs.filter { !$0.announced && [.found, .stopped, .failed].contains($0.outcome) }
        let rank: [RoutineOutcome: Int] = [.found: 0, .stopped: 1, .failed: 2]
        unannounced = waiting.min { (rank[$0.outcome] ?? 3, $1.id) < (rank[$1.outcome] ?? 3, $0.id) }
        unannouncedOthers = max(0, waiting.count - 1)
        unannouncedThrough = waiting.max { (RoutineFormat.runCount($0.id) ?? 0) < (RoutineFormat.runCount($1.id) ?? 0) }?.id
        session = entry.routine.run == nil ? nil : entry.session
        editsOpen = entry.routine.editOpen == nil ? 0 : 1
        when = entry.routine.when?.rawValue
        onReturn = entry.routine.onReturn?.rawValue
        due = entry.routine.phase == .away ? entry.routine.due : nil
        once = entry.routine.rule?.hasPrefix("once ") == true ? true : nil
        manual = entry.routine.rule == RoutineRule.manualWord ? true : nil
        place = entry.routine.terminalPlace?.rawValue
    }
}

/// Why a periodic run's command stands, and since when.
struct RoutinePause: Equatable, Sendable, Codable {
    var by: [LoadPauseBy]
    var since: String
}

/// The prints of the commands the owner saved, by project and task: kept
/// beside the settings in `routine-prints.json`, not in the tracker,
/// whose files are edited past the window too.
final class RoutinePrints: @unchecked Sendable {
    private let url: URL?
    /// Where they were before task 393: read while [url] is not there, so
    /// an allowed command is not asked again, and removed once [url] is
    /// written.
    private let formerURL: URL?
    private let lock = NSLock()
    private var prints: [String: String]

    /// [url] nil keeps them in memory alone.
    init(url: URL?, formerURL: URL? = nil) {
        self.url = url
        self.formerURL = formerURL
        func read(_ url: URL?) -> [String: String]? {
            url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([String: String].self, from: $0) }
        }
        let here = url.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        prints = (here ? read(url) : read(formerURL)) ?? [:]
    }

    /// `<project>@<key>` (task 426): a print saved under a routine's
    /// number before is moved to its key by the move apart.
    private static func key(_ project: String, _ routineKey: RoutineKey) -> String { "\(project)@\(routineKey)" }

    static func digest(_ print: String) -> String {
        SHA256.hash(data: Data(print.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func matches(project: String, routineKey: RoutineKey, print: String?) -> Bool {
        guard let print else { return false }
        return lock.withLock { prints[Self.key(project, routineKey)] } == Self.digest(print)
    }

    /// What a task a session added keeps until the owner allows its
    /// command (task 84): no print matches it.
    static let awaiting = "awaiting allow"

    /// Whether task [routineKey]'s command is one a session set, which the
    /// owner has not allowed yet: it waits quietly rather than fails.
    func awaitsAllow(project: String, routineKey: RoutineKey) -> Bool {
        lock.withLock { prints[Self.key(project, routineKey)] } == Self.awaiting
    }

    /// Task [routineKey]'s command, set by a session, waits for the owner's
    /// Allow.
    func awaitAllow(project: String, routineKey: RoutineKey) { store(project, routineKey, Self.awaiting) }

    func set(project: String, routineKey: RoutineKey, print: String) { store(project, routineKey, Self.digest(print)) }

    /// The print or the mark of [awaiting] a build before task 426 saved
    /// under routine [number] of [project] (`<project>#<N>`), moved to
    /// [routineKey] by the move apart: an Allow is not asked again, and a
    /// command a session set still waits for one (Т23). One under the key
    /// already stays; none under the number moves nothing.
    func move(project: String, number: Int, to routineKey: RoutineKey) {
        let snapshot: [String: String]? = lock.withLock {
            guard let value = prints.removeValue(forKey: "\(project)#\(number)") else { return nil }
            if prints[Self.key(project, routineKey)] == nil { prints[Self.key(project, routineKey)] = value }
            return prints
        }
        guard let snapshot else { return }
        write(snapshot)
    }

    private func store(_ project: String, _ routineKey: RoutineKey, _ value: String) {
        let snapshot: [String: String] = lock.withLock {
            prints[Self.key(project, routineKey)] = value
            return prints
        }
        write(snapshot)
    }

    private func write(_ snapshot: [String: String]) {
        guard let url, let data = try? JSONEncoder().encode(snapshot) else { return }
        guard (try? data.write(to: url, options: [.atomic])) != nil else { return }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        if let formerURL { try? FileManager.default.removeItem(at: formerURL) }
    }
}
