import CryptoKit
import Darwin
import Foundation

/// Runs the periodic tasks of every project the helper knows (task 84,
/// «Расписание в helper» of `docs/records/2026-12-13-periodic-tasks-design.md`):
/// a pointer of their headers, a tick that asks `PeriodicBook` what to do
/// and writes it through the project's `TrackerDesk`, the commands it
/// started, the sessions' busy time and the prints of the commands the
/// owner saved. One for the helper.
actor PeriodicDesk {
    /// How often the tick decides, on the monotonic clock.
    static let step: TimeInterval = 60
    /// A gap of the wall clock past the monotonic one longer than this, between
    /// two ticks, is the Mac asleep.
    static let sleepNoticed: TimeInterval = 60

    private let trackers: @Sendable (String) async throws -> TrackerDesk
    private let commands: any PeriodicCommandPort
    private let window: PeriodicWindowPort
    private let prints: PeriodicPrints
    private let clock: @Sendable () -> Date
    private let monotonic: @Sendable () -> TimeInterval
    private let zone: @Sendable () -> TimeZone

    /// The periodic tasks of each project, as its tracker had them when
    /// last read.
    private(set) var pointer: [String: [Int: PeriodicEntry]] = [:]
    /// The commands this helper started and watches, by project and run.
    private var running: [RunKey: RunningCommand] = [:]
    /// Commands started whose run is still being written: an end that
    /// comes meanwhile waits in [endedEarly] for the write, or a short
    /// command would end a run not yet there (review round 1 of task 84).
    private var beginning: Set<RunKey> = []
    private var endedEarly: [RunKey: PeriodicCommandResult] = [:]
    /// How long each session run has been busy, in seconds, since this
    /// helper began counting.
    private var busy: [RunKey: Int] = [:]
    private var lastTick: (wall: Date, monotonic: TimeInterval)?
    /// The gate of runs for while the owner is away, as the sampling cycle
    /// last said: nil — open. Shut until it says (task 152).
    private var gateHold: AwayHold? = .ownerHere
    /// Why a run's command is being stopped: its end is an interruption,
    /// not a failure.
    private var interrupting: [RunKey: PeriodicInterruption] = [:]
    /// The seconds each command has worked, on the monotonic clock, with
    /// the waits for a place on the load desk left out, and where the count
    /// last stood.
    private var working: [RunKey: TimeInterval] = [:]
    private var workedTo: [RunKey: TimeInterval] = [:]
    /// Asks the load desk to tell a run's requests why they are stopped.
    private var loadStop: @Sendable (RunKey, PeriodicInterruption) async -> Void = { _, _ in }
    /// Where the helper publishes `saqlume-run`: a command finds it there.
    private var runBinary: String?
    /// What the window last heard of the summary.
    private var told: [PeriodicSummary] = []

    init(
        trackers: @escaping @Sendable (String) async throws -> TrackerDesk,
        commands: any PeriodicCommandPort, window: PeriodicWindowPort, prints: PeriodicPrints,
        clock: @escaping @Sendable () -> Date, monotonic: @escaping @Sendable () -> TimeInterval,
        zone: @escaping @Sendable () -> TimeZone
    ) {
        self.trackers = trackers
        self.commands = commands
        self.window = window
        self.prints = prints
        self.clock = clock
        self.monotonic = monotonic
        self.zone = zone
    }

    // MARK: - The pointer

    /// Reads [project]'s periodic tasks anew, without a write: the helper's
    /// start reads every project it knows this way, and a change of a
    /// tracker reads its project again. A command whose task is gone is
    /// stopped.
    func refresh(project: String) {
        let index = TrackerScan.scan(project: project)
        var entries: [Int: PeriodicEntry] = [:]
        for item in index.items where item.isPeriodic {
            guard let periodic = item.periodic else { continue }
            let history = Self.history(project: project, folder: item.folder)
            entries[item.number] = PeriodicEntry(
                number: item.number, title: item.title, folder: item.folder, periodic: periodic,
                runs: history, session: item.session)
        }
        pointer[project] = entries.isEmpty ? nil : entries
        for (key, command) in running where key.project == project && entries[command.number] == nil {
            command.identity.map(commands.stop)
            running[key] = nil
        }
    }

    /// Every project with a periodic task, read anew.
    func refresh(projects: Set<String>) {
        for project in projects.sorted() { refresh(project: project) }
    }

    private static func history(project: String, folder: String) -> [PeriodicRunLine] {
        let path = project + "/" + TrackerScan.folderName + "/" + folder + "/" + PeriodicFormat.runsFile
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        return PeriodicFormat.runs(in: text)
    }

    private func header(_ project: String, _ entry: PeriodicEntry) -> TrackerDocument? {
        let path = project + "/" + TrackerScan.folderName + "/" + entry.folder + "/" + PeriodicFormat.file
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        let doc = TrackerFormat.parse(text)
        return doc.headerBroken ? nil : doc
    }

    // MARK: - The tick

    /// Decides every periodic task once a minute: [facts] are the window
    /// and the sessions as the cycle sees them. False when it was not its
    /// minute yet.
    @discardableResult
    func tick(_ facts: PeriodicTickFacts) async -> Bool {
        let wall = clock()
        let now = monotonic()
        var asleep = false
        if let last = lastTick {
            guard now - last.monotonic >= Self.step else { return false }
            asleep = wall.timeIntervalSince(last.wall) - (now - last.monotonic) > Self.sleepNoticed
        }
        lastTick = (wall, now)
        for key in running.keys {
            let since = workedTo[key] ?? now
            workedTo[key] = now
            if !facts.waitsForPlace(key) { working[key, default: 0] += max(0, now - since) }
        }
        for project in pointer.keys.sorted() {
            for number in (pointer[project] ?? [:]).keys.sorted() {
                await decide(project: project, number: number, facts: facts, asleep: asleep)
            }
        }
        return true
    }

    private func decide(project: String, number: Int, facts: PeriodicTickFacts, asleep: Bool) async {
        guard let entry = pointer[project]?[number], let doc = header(project, entry),
            let task = PeriodicTask(doc, number: number)
        else { return }
        let world = world(
            project: project, number: number, folder: entry.folder, doc: doc, task: task, facts: facts,
            asleep: asleep)
        let step = PeriodicBook.tick(task, world)
        await carry(step, project: project, number: number, doc: doc, world: world)
    }

    private func world(
        project: String, number: Int, folder: String, doc: TrackerDocument, task: PeriodicTask,
        facts: PeriodicTickFacts, asleep: Bool
    ) -> PeriodicWorld {
        var world = PeriodicWorld(
            now: clock(), zone: zone(), windowOpen: facts.windowOpen, asleep: asleep,
            printMatches: printMatches(project: project, number: number, folder: folder, doc: doc))
        world.awaitsAllow = prints.awaitsAllow(project: project, number: number)
        world.away = gateHold
        if let run = task.run {
            let key = RunKey(project: project, run: run.id)
            world.ownsCommand = running[key] != nil
            if run.phase == .command { world.commandSeconds = working[key].map { Int($0) } }
            if run.phase == .agent, let holder = doc.session {
                let seen = facts.session(holder)
                if seen.busy { busy[key, default: 0] += Int(Self.step) }
                world.session = PeriodicSessionFacts(
                    alive: seen.alive, busySeconds: busy[key] ?? 0,
                    turnFailure: seen.turnFailure.flatMap(Self.turnFailure))
            }
        }
        return world
    }

    /// A Claude turn's `StopFailure` kind as the book reads it: the account's
    /// limit, or any other error. A turn cut by Claude Code or another
    /// session (`HookEvent.cutKind`) is none: the run waits after it, as
    /// after any interrupt (task 189).
    static func turnFailure(_ kind: String) -> PeriodicTurnFailure? {
        if kind.hasPrefix(HookEvent.cutPrefix) { return nil }
        return ["rate_limit", "billing_error"].contains(kind) ? .limit : .failed
    }

    private func carry(
        _ step: PeriodicStep, project: String, number: Int, doc: TrackerDocument, world: PeriodicWorld
    ) async {
        switch step {
        case .none:
            return
        case let .arm(next):
            await write(project, number, .arm(next))
        case let .begin(begin):
            await start(begin, project: project, number: number, doc: doc)
        case let .fail(failure):
            await fail(failure, project: project, number: number, doc: doc, world: world)
        case let .interrupt(why):
            guard let run = PeriodicTask(doc, number: number)?.run else { return }
            await interrupt(RunKey(project: project, run: run.id), why: why)
        }
    }

    // MARK: - Beginning a run

    private func start(_ begin: PeriodicBegin, project: String, number: Int, doc: TrackerDocument) async {
        switch begin.run.phase {
        case .command:
            guard let command = doc.periodicCommand else { return }
            let key = RunKey(project: project, run: begin.run.id)
            beginning.insert(key)
            defer { beginning.remove(key) }
            var order = PeriodicCommandOrder(
                project: project, number: number, id: begin.run.id, command: command,
                state: stateData(project: project, number: number),
                folder: pointer[project]?[number].map { project + "/" + TrackerScan.folderName + "/" + $0.folder })
            order.idle = doc.periodicWhen == .away && Self.isScheduled(begin.run.by)
            order.runBinary = runBinary
            guard let started = commands.start(order, ended: { [weak self] result in
                Task { await self?.commandEnded(key: key, number: number, result: result) }
            }) else {
                // The shell did not start, as a shell that finds no command
                // ends: `exit 127`.
                await failAtOnce(begin, why: PeriodicWhy.exit(127), project: project, number: number, doc: doc)
                return
            }
            // How it began is kept from now: its first request on the load
            // desk may come while the run is still being written.
            running[key] = RunningCommand(
                pid: started.pid, identity: started.identity, number: number,
                title: pointer[project]?[number]?.title ?? "", by: begin.run.by,
                whenAway: doc.periodicWhen == .away)
            working[key] = 0
            workedTo[key] = monotonic()
            let written = await write(project, number, .begin(begin, process: started.identity))
            beginning.remove(key)
            let early = endedEarly.removeValue(forKey: key)
            if !written {
                started.identity.map(commands.stop)
                running[key] = nil
            } else if let early {
                await commandEnded(key: key, number: number, result: early)
            }
        case .launching:
            guard await write(project, number, .begin(begin, process: nil)) else { return }
            await launch(begin.run, project: project, number: number, doc: doc)
        case .waiting, .agent, .away:
            await write(project, number, .begin(begin, process: nil))
        }
    }

    private func launch(_ run: PeriodicRunState, project: String, number: Int, doc: TrackerDocument) async {
        guard let agent = doc.periodicAgent else { return }
        let refused = await window.launch(PeriodicLaunch(
            project: project, number: number, run: run.id, agent: agent, login: doc.periodicLogin,
            model: doc.periodicModel, prompt: Self.prompt(run: run.id, number: number)))
        guard let why = refused else { return }
        // The window would not start it: the run fails now, and not at the
        // end of its patience.
        refresh(project: project)
        guard let entry = pointer[project]?[number], let now = header(project, entry),
            let task = PeriodicTask(now, number: number), task.run?.id == run.id, task.run?.phase == .launching
        else { return }
        let end = PeriodicEnd(
            outcome: .failed, report: now.periodicRunReport?.report ?? "", why: why.rawValue,
            log: now.periodicRunReport.map { _ in run.id }, at: clock())
        guard let finish = PeriodicBook.finish(task, end, zone: zone()) else { return }
        await write(project, number, .finish(run: run.id, finish, state: nil, note: Self.note(finish, denied: false)))
    }

    /// The first words of a run's session (`trackerPeriodicRunPrompt`).
    static func prompt(run: String, number: Int) -> String {
        "Run \(run) of periodic task \(number): read it with describe_tracker, take it with take_task, "
            + "do what it says, end with finish_run."
    }

    private func stateData(project: String, number: Int) -> Data? {
        guard let entry = pointer[project]?[number] else { return nil }
        let path = project + "/" + TrackerScan.folderName + "/" + entry.folder + "/" + PeriodicFormat.stateFile
        return FileManager.default.contents(atPath: path)
    }

    // MARK: - Ending a run

    /// A command this helper started ended.
    func commandEnded(key: RunKey, number: Int, result: PeriodicCommandResult) async {
        if beginning.contains(key) {
            endedEarly[key] = result
            return
        }
        running[key] = nil
        working[key] = nil
        workedTo[key] = nil
        let interruption = interrupting.removeValue(forKey: key)
        refresh(project: key.project)
        guard let entry = pointer[key.project]?[number], let doc = header(key.project, entry),
            let task = PeriodicTask(doc, number: number), task.run?.id == key.run
        else { return }
        if let interruption {
            // A quiet `nothing` and the next run waiting; the killed
            // command's memory is not taken, it may be half written.
            guard let finish = PeriodicBook.interrupted(
                task, why: interruption, history: entry.runs, at: clock(), zone: zone())
            else { return }
            await write(key.project, number, .finish(run: key.run, finish, state: nil, note: nil))
            return
        }
        let world = PeriodicWorld(now: clock(), zone: zone(), windowOpen: await window.isOpen())
        let end = PeriodicEnd(
            outcome: result.outcome, report: result.report, why: result.why, log: result.log,
            next: result.next, nextReason: result.reason, at: world.now)
        switch PeriodicBook.commandEnded(task, end, world) {
        case nil:
            return
        case let .finish(finish)?:
            await write(key.project, number, .finish(
                run: key.run, finish, state: result.state, note: Self.note(finish, denied: result.denied)))
        case let .handOver(begin, report)?:
            guard await write(key.project, number, .handOver(begin, report, state: result.state)) else { return }
            if begin.run.phase == .launching { await launch(begin.run, project: key.project, number: number, doc: doc) }
        }
    }

    /// The run of a session ended by its `finish_run`: nil when no run of
    /// [run] is going in phase `agent`.
    func sessionFinished(
        project: String, number: Int, run: String, end: PeriodicEnd, state: Data?
    ) async throws -> Bool {
        refresh(project: project)
        guard let entry = pointer[project]?[number], let doc = header(project, entry),
            let task = PeriodicTask(doc, number: number), let going = task.run, going.id == run,
            going.phase == .agent,
            let finish = PeriodicBook.finish(task, end, zone: zone())
        else { throw TrackerRefusal.periodicNotRunning(number) }
        busy[RunKey(project: project, run: run)] = nil
        let desk = try await trackers(project)
        _ = try await desk.apply(.periodic(
            number: number, change: .finish(run: run, finish, state: state, note: Self.note(finish, denied: false))))
        refresh(project: project)
        // «Nothing»: the session is ended once its turn is over; a finding
        // or a stop leaves it for the owner.
        if end.outcome == .nothing, let holder = end.session ?? doc.session {
            await window.end(PeriodicSessionEnd(
                project: project, number: number, run: run, holder: holder, process: doc.sessionProcess, idle: true))
        }
        return true
    }

    private func fail(
        _ failure: PeriodicFailure, project: String, number: Int, doc: TrackerDocument, world: PeriodicWorld
    ) async {
        guard let task = PeriodicTask(doc, number: number) else { return }
        let key = RunKey(project: project, run: failure.begin.run.id)
        if failure.killCommand {
            if let identity = running[key]?.identity ?? doc.periodicRunProcess {
                // A command this helper started, or one a helper before it
                // did: its tree, not its group alone (task 152).
                if running[key] != nil || commands.running(identity) { commands.stop(identity) }
            }
            running[key] = nil
        }
        if failure.endSession, let holder = doc.session {
            // A Codex turn past its limit only the window stops: with none,
            // the run waits for it, and the window opening stops the turn
            // and ends the run (design, «Предел»; review round 1).
            if failure.why == PeriodicWhy.timeout.rawValue, !world.windowOpen,
                holder.hasPrefix(AgentVendor.codex.rawValue + " ")
            {
                return
            }
            await window.end(PeriodicSessionEnd(
                project: project, number: number, run: key.run, holder: holder, process: doc.sessionProcess,
                idle: false))
        }
        busy[key] = nil
        guard task.run != nil else {
            await failAtOnce(failure.begin, why: failure.why, project: project, number: number, doc: doc)
            return
        }
        // A run its command handed over keeps what the command found and
        // its log, though the session failed: the command's memory is
        // written, and it will not find it again (review round 2).
        let handed = doc.periodicRunReport
        let end = PeriodicEnd(
            outcome: .failed, report: handed?.report ?? "", why: failure.why, session: doc.session,
            log: task.run?.phase == .command || handed != nil ? key.run : nil, at: world.now)
        guard let finish = PeriodicBook.finish(task, end, zone: world.zone) else { return }
        var note = Self.note(finish, denied: false)
        // Neither the window nor the helper stops a Codex turn: closing its
        // terminal does not, and a thread with none it cannot end. The feed
        // says so rather than a timeout that looks like a stop (review
        // round 2; offer 23 of task 84).
        if failure.why == PeriodicWhy.timeout.rawValue, doc.session?.hasPrefix(AgentVendor.codex.rawValue + " ") == true {
            note = [note, Self.codexGoesOn].compactMap { $0 }.joined(separator: "\n")
        }
        await write(project, number, .finish(run: key.run, finish, state: nil, note: note))
    }

    /// The feed's line on a Codex turn past its limit.
    static let codexGoesOn = "the Codex turn is not stopped: stop it in its thread's console"

    /// A run that fails as it begins: its counter, missed line and failed
    /// line in one commit.
    private func failAtOnce(
        _ begin: PeriodicBegin, why: String, project: String, number: Int, doc: TrackerDocument
    ) async {
        guard var task = PeriodicTask(doc, number: number) else { return }
        task.run = begin.run
        task.runs = begin.runs
        let end = PeriodicEnd(outcome: .failed, report: "", why: why, at: clock())
        guard let finish = PeriodicBook.finish(task, end, zone: zone()) else { return }
        await write(project, number, .finish(
            run: begin.run.id, finish, state: nil, note: Self.note(finish, denied: false), begun: begin))
    }

    /// What the feed says of a run's end, or nil when nothing.
    static func note(_ finish: PeriodicFinish, denied: Bool) -> String? {
        var lines: [String] = []
        if finish.noted {
            let line = finish.line
            let said = line.report.isEmpty ? (line.why ?? "") : line.report
            let because = line.outcome == .failed && !line.report.isEmpty ? line.why.map { " (\($0))" } ?? "" : ""
            lines.append("run \(line.id) \(line.outcome.rawValue): \(said)\(because)")
        }
        if denied {
            lines.append("macOS refused the command something: a command of the helper has no local network and no protected folders")
        }
        if finish.lapsedShift { lines.append("the next run the command asked for had passed; the rule counts from the end") }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// Writes [change] of task [number] in [project]; false when the
    /// tracker refused it. The pointer reads the project again after.
    @discardableResult
    private func write(_ project: String, _ number: Int, _ change: PeriodicChange) async -> Bool {
        defer { refresh(project: project) }
        do {
            let desk = try await trackers(project)
            _ = try await desk.apply(.periodic(number: number, change: change))
            return true
        } catch {
            return false
        }
    }

    // MARK: - While the owner is away (task 152)

    static func isScheduled(_ by: PeriodicTrigger) -> Bool { by == .schedule || by == .catchUp }

    /// The sampling cycle's gate, every five seconds: shut, every run for
    /// while the owner is away whose command runs is interrupted; opened,
    /// the runs waiting for it are decided now. [mayHold] — power and heat
    /// allow a run for while away (`AwayGate`). True when such a run goes
    /// or waits and the Mac may be kept from idle sleep for it (choice 1A).
    @discardableResult
    func gate(_ hold: AwayHold?, mayHold: Bool, facts: PeriodicTickFacts) async -> Bool {
        let opened = gateHold != nil && hold == nil
        gateHold = hold
        var wants = false
        for project in pointer.keys.sorted() {
            for (number, entry) in (pointer[project] ?? [:]).sorted(by: { $0.key < $1.key }) {
                guard entry.periodic.when == .away, let phase = entry.periodic.phase, let id = entry.periodic.run
                else { continue }
                if phase == .command || phase == .away { wants = true }
                let key = RunKey(project: project, run: id)
                if let hold, phase == .command, running[key] != nil, interrupting[key] == nil,
                    let doc = header(project, entry), let run = doc.periodicRun, Self.isScheduled(run.by)
                {
                    await interrupt(key, why: PeriodicInterruption(hold))
                } else if opened, phase == .away {
                    await decide(project: project, number: number, facts: facts, asleep: false)
                }
            }
        }
        return wants && mayHold
    }

    /// Stops run [key]'s command for [why]: its requests on the load desk
    /// hear why, its tree gets TERM and KILL after the grace, and its end is
    /// written as an interruption. Nothing when the command is not this
    /// helper's or is already being stopped.
    ///
    /// True when the command is this helper's: whoever asked leaves its tree
    /// to this stop.
    @discardableResult
    func interrupt(_ key: RunKey, why: PeriodicInterruption) async -> Bool {
        guard let command = running[key] else { return false }
        guard interrupting[key] == nil else { return true }
        interrupting[key] = why
        await loadStop(key, why)
        command.identity.map(commands.stop)
        return true
    }

    /// Whether a command of a run goes now: only then may a request on the
    /// load desk be one (`runOwning`), and only then is the table read.
    var runsCommands: Bool { !running.isEmpty }

    /// Whether an open task runs only while the owner is away: only then is
    /// the owner's presence read.
    var hasAwayTasks: Bool {
        for tasks in pointer.values {
            for entry in tasks.values where entry.periodic.when == .away && entry.periodic.status == .open {
                return true
            }
        }
        return false
    }

    /// The run whose command is among [ancestry], the caller's ancestors:
    /// a run of a periodic command on the load desk, as it began — not as
    /// the header says, which may not hold the run yet.
    func runOwning(ancestry: [ProcessIdentity]) -> PeriodicRunOwner? {
        let chain = Set(ancestry)
        for (key, command) in running {
            guard let identity = command.identity, chain.contains(identity) else { continue }
            return PeriodicRunOwner(
                project: key.project, number: command.number, title: command.title, run: key.run, by: command.by,
                whenAway: command.whenAway)
        }
        return nil
    }

    func setLoadStop(_ stop: @escaping @Sendable (RunKey, PeriodicInterruption) async -> Void) {
        loadStop = stop
    }

    func setRunBinary(_ path: String?) { runBinary = path }

    // MARK: - The owner's

    /// Whether [print] is the one the owner saved for task [number].
    func printMatches(project: String, number: Int, print: String) -> Bool {
        prints.matches(project: project, number: number, print: print)
    }

    /// Whether the runner, the command and the script of task [number] in
    /// [folder], as its header [doc] and its folder have them now, are
    /// those the owner saved.
    private func printMatches(project: String, number: Int, folder: String, doc: TrackerDocument) -> Bool {
        prints.matches(
            project: project, number: number,
            print: doc.periodicPrint(script: PeriodicSettings.script(project: project, folder: folder)))
    }

    /// The owner saved [settings] as task [number]'s runner and command,
    /// and allowed the script whose print is [allowing]: the one the window
    /// showed them, never the folder's as it is now, so that a script
    /// changed past what they read waits for their Allow again. None
    /// allowed, a script waits for it too.
    func saved(project: String, number: Int, settings: PeriodicSettings, allowing: String? = nil) {
        refresh(project: project)
        // A session's script the owner did not read goes on waiting quietly
        // for their Allow, rather than failing at each run (review round 2).
        if allowing == nil, settings.runner != .agent, prints.awaitsAllow(project: project, number: number),
            let entry = pointer[project]?[number],
            PeriodicSettings.script(project: project, folder: entry.folder) != nil
        {
            return
        }
        prints.set(
            project: project, number: number,
            print: PeriodicSettings.print(runner: settings.runner, command: settings.command, scriptPrint: allowing))
    }

    /// The owner accepted an edit of task [number] that leaves its runner,
    /// command and script as they were (task 334): its schedule is read
    /// again, and the print stays the one the owner saved. A command a
    /// session set goes on waiting for their Allow, and a script they
    /// allowed stays allowed (review of the design, finding 2).
    func rearm(project: String, number: Int) {
        refresh(project: project)
    }

    /// A session added task [number] with a command, which waits for the
    /// owner's Allow (task 84).
    func awaitAllow(project: String, number: Int) {
        prints.awaitAllow(project: project, number: number)
    }

    /// The owner's Run now, or a trigger from outside: false when a run
    /// is going or the task is closed.
    func startNow(project: String, number: Int, by: PeriodicTrigger, windowOpen: Bool) async -> Bool {
        refresh(project: project)
        guard let entry = pointer[project]?[number], let doc = header(project, entry),
            let task = PeriodicTask(doc, number: number)
        else { return false }
        var world = PeriodicWorld(now: clock(), zone: zone(), windowOpen: windowOpen)
        world.printMatches = printMatches(project: project, number: number, folder: entry.folder, doc: doc)
        guard let step = PeriodicBook.startNow(task, by: by, world) else { return false }
        await carry(step, project: project, number: number, doc: doc, world: world)
        return true
    }

    /// Decides task [number] now, outside the minute: the owner closed it,
    /// and its run stops at once.
    func decideNow(project: String, number: Int, facts: PeriodicTickFacts) async {
        refresh(project: project)
        await decide(project: project, number: number, facts: facts, asleep: false)
    }

    // MARK: - The snapshot

    /// Every periodic task of every project for the window's snapshot: its
    /// state and last end, and the most important end the window has not
    /// announced with how many others; not the lines.
    var summary: [PeriodicSummary] {
        pointer.keys.sorted().flatMap { project in
            (pointer[project] ?? [:]).values.sorted { $0.number < $1.number }.map {
                var row = PeriodicSummary(project: project, entry: $0)
                // A command edited past the window waits for the owner's
                // Allow; it runs no more until then.
                row.commandChanged = $0.periodic.runner != .agent
                    && !prints.matches(
                        project: project, number: $0.number,
                        print: PeriodicSettings.print(
                            runner: $0.periodic.runner, command: $0.periodic.command,
                            script: PeriodicSettings.script(project: project, folder: $0.folder)))
                return row
            }
        }
    }

    /// The summary when it changed since the last call, nil when not.
    func changedSummary() -> [PeriodicSummary]? {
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

private struct RunningCommand: Sendable {
    let pid: pid_t
    let identity: ProcessIdentity?
    let number: Int
    /// The task's title, who started the run and whether the task waited
    /// for the owner to be away, as they were at its start.
    let title: String
    let by: PeriodicTrigger
    let whenAway: Bool
}

/// A periodic task in the pointer: its header and its history, as last
/// read.
struct PeriodicEntry: Equatable, Sendable {
    let number: Int
    let title: String
    let folder: String
    let periodic: TrackerItemPeriodic
    let runs: [PeriodicRunLine]
    /// The session holding its run, as the tracker writes it.
    var session: String? = nil
}

/// A run of a periodic command, found among a caller's ancestors.
struct PeriodicRunOwner: Equatable, Sendable {
    let project: String
    let number: Int
    let title: String
    let run: String
    let by: PeriodicTrigger
    /// The task has `when: away`.
    let whenAway: Bool

    /// A run for while the owner is away: its task's condition, started by
    /// the schedule.
    var isAway: Bool { whenAway && PeriodicDesk.isScheduled(by) }
}

/// What the cycle tells the tick of the world.
struct PeriodicTickFacts: Sendable {
    /// The app runs and takes snapshots.
    var windowOpen: Bool
    /// Whether a request of the run waits for a place on the load desk: its
    /// command's limit does not count it.
    var waitsForPlace: @Sendable (RunKey) -> Bool = { _ in false }
    /// A session by its holder as the tracker writes it: whether it lives,
    /// whether it is busy now, and the kind of the error its last turn
    /// ended with.
    var session: @Sendable (String) -> (alive: Bool, busy: Bool, turnFailure: String?)

    init(
        windowOpen: Bool,
        session: @escaping @Sendable (String) -> (alive: Bool, busy: Bool, turnFailure: String?) = { _ in
            (false, false, nil)
        },
        waitsForPlace: @escaping @Sendable (RunKey) -> Bool = { _ in false }
    ) {
        self.windowOpen = windowOpen
        self.session = session
        self.waitsForPlace = waitsForPlace
    }
}

/// What starts and stops a command: `PeriodicCommandRunner`, or a case's
/// stand-in.
protocol PeriodicCommandPort: Sendable {
    func start(
        _ order: PeriodicCommandOrder, ended: @escaping @Sendable (PeriodicCommandResult) -> Void
    ) -> PeriodicCommandStart?
    /// Stops the command and its tree: TERM, KILL after the grace.
    func stop(_ identity: ProcessIdentity)
    func running(_ identity: ProcessIdentity) -> Bool
}

extension PeriodicCommandRunner: PeriodicCommandPort {
    func stop(_ identity: ProcessIdentity) { stop(identity, grace: RunTreeStop.grace) }
    func running(_ identity: ProcessIdentity) -> Bool { Self.running(identity) }
}

/// What the desk asks of the window.
struct PeriodicWindowPort: Sendable {
    /// Whether the app runs and takes snapshots.
    var isOpen: @Sendable () async -> Bool
    /// `app_call periodic_launch`: start a run's session without a dialog;
    /// why the window would not, or nil when it started it or did not
    /// answer (the run waits for its session then).
    var launch: @Sendable (PeriodicLaunch) async -> PeriodicWhy?
    /// End a run's session: `app_call periodic_end` with the window, the
    /// session's process by SIGTERM without.
    var end: @Sendable (PeriodicSessionEnd) async -> Void
}

struct PeriodicLaunch: Equatable, Sendable {
    let project: String
    let number: Int
    let run: String
    let agent: String
    let login: String?
    let model: String?
    let prompt: String
}

struct PeriodicSessionEnd: Equatable, Sendable {
    let project: String
    let number: Int
    let run: String
    let holder: String
    let process: ProcessIdentity?
    /// Ended once its turn is over, after its run ended «nothing»; else at
    /// once, a turn going cut off: a run that failed.
    let idle: Bool
}

/// A periodic task as the snapshot carries it to the window.
struct PeriodicSummary: Equatable, Sendable, Codable {
    var project: String
    var number: Int
    var title: String
    var status: PeriodicStatus
    var rule: String?
    var next: String?
    var nextReason: String?
    /// The phase of the run going on, nil when none.
    var phase: PeriodicPhase?
    var runner: PeriodicRunner
    /// The last end: its outcome, report and moment.
    var last: PeriodicRunLine?
    /// The most important end the window has not announced (found, then
    /// stopped, then failed), and how many others it has not.
    var unannounced: PeriodicRunLine?
    var unannouncedOthers: Int
    /// The latest of the ends not announced: `periodic_announced` marks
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
    /// When the run waiting in phase `away` fell due.
    var due: String?

    enum CodingKeys: String, CodingKey {
        case project, number, title, status, rule, next, phase, runner, last, unannounced, session, when, due
        case editsOpen = "edits_open"
        case nextReason = "next_reason"
        case unannouncedOthers = "unannounced_others"
        case unannouncedThrough = "unannounced_through"
        case commandChanged = "command_changed"
    }

    init(project: String, entry: PeriodicEntry) {
        self.project = project
        number = entry.number
        title = entry.title
        status = entry.periodic.status
        rule = entry.periodic.rule
        next = entry.periodic.next
        nextReason = entry.periodic.nextReason
        phase = entry.periodic.phase
        runner = entry.periodic.runner
        last = entry.runs.last { $0.outcome != .missed }
        let waiting = entry.runs.filter { !$0.announced && [.found, .stopped, .failed].contains($0.outcome) }
        let rank: [PeriodicOutcome: Int] = [.found: 0, .stopped: 1, .failed: 2]
        unannounced = waiting.min { (rank[$0.outcome] ?? 3, $1.id) < (rank[$1.outcome] ?? 3, $0.id) }
        unannouncedOthers = max(0, waiting.count - 1)
        unannouncedThrough = waiting.max { (PeriodicFormat.runCount($0.id) ?? 0) < (PeriodicFormat.runCount($1.id) ?? 0) }?.id
        session = entry.periodic.run == nil ? nil : entry.session
        editsOpen = entry.periodic.editOpen == nil ? 0 : 1
        when = entry.periodic.when?.rawValue
        due = entry.periodic.phase == .away ? entry.periodic.due : nil
    }
}

/// The prints of the commands the owner saved, by project and task: kept
/// beside the settings in `periodic-prints.json`, not in the tracker,
/// whose files are edited past the window too.
final class PeriodicPrints: @unchecked Sendable {
    private let url: URL?
    private let lock = NSLock()
    private var prints: [String: String]

    /// [url] nil keeps them in memory alone.
    init(url: URL?) {
        self.url = url
        prints = url.flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
    }

    private static func key(_ project: String, _ number: Int) -> String { "\(project)#\(number)" }

    static func digest(_ print: String) -> String {
        SHA256.hash(data: Data(print.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func matches(project: String, number: Int, print: String?) -> Bool {
        guard let print else { return false }
        return lock.withLock { prints[Self.key(project, number)] } == Self.digest(print)
    }

    /// What a task a session added keeps until the owner allows its
    /// command (task 84): no print matches it.
    static let awaiting = "awaiting allow"

    /// Whether task [number]'s command is one a session set, which the
    /// owner has not allowed yet: it waits quietly rather than fails.
    func awaitsAllow(project: String, number: Int) -> Bool {
        lock.withLock { prints[Self.key(project, number)] } == Self.awaiting
    }

    /// Task [number]'s command, set by a session, waits for the owner's
    /// Allow.
    func awaitAllow(project: String, number: Int) { store(project, number, Self.awaiting) }

    func set(project: String, number: Int, print: String) { store(project, number, Self.digest(print)) }

    private func store(_ project: String, _ number: Int, _ value: String) {
        let snapshot: [String: String] = lock.withLock {
            prints[Self.key(project, number)] = value
            return prints
        }
        guard let url, let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: url, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
