import Foundation

/// Who may review and judge a task's work, and where they may write.
struct ReviewCandidates: Equatable, Sendable {
    var reviewers: [ReviewAgent]
    var judges: [ReviewAgent]
    /// `writes` of the owner's workflow, `~` as written.
    var writes: [String] = []

    func list(_ step: ReviewRun.Step) -> [ReviewAgent] { step == .judge ? judges : reviewers }
}

/// What the desk of reviews asks of the helper around it.
struct ReviewPort: Sendable {
    /// nil once the helper is gone.
    var workflow: @Sendable (_ project: String) async -> TrackerWorkflowChoice?
    var candidates: @Sendable (_ project: String, _ number: Int) async -> ReviewCandidates
    var language: @Sendable () async -> AppLanguage.Resolved
    /// When [vendor]'s spent limit is back for the account its program signs
    /// in with; nil when it is not spent.
    var backAt: @Sendable (_ vendor: AgentVendor, _ login: ClaudeLogin) async -> Date?
    /// The account claude signs in with for a task of [holder] in
    /// [project]: the holder's own, or the project's.
    var login: @Sendable (_ project: String, _ holder: String?) async -> ClaudeLogin
    /// codex's MCP servers, each to be turned off.
    var mcpServers: @Sendable () async -> [String]
    /// Lays the copy of brief [brief] of task [number] whose package lies at
    /// [source]: the folder the program reads it in.
    var briefCopy: @Sendable (_ project: String, _ number: Int, _ brief: Int, _ source: String) throws -> String
    /// Where the helper publishes `saqlume-run`.
    var runBinary: @Sendable () -> String?
    /// Says it to the holder.
    var tell: @Sendable (_ project: String, ReviewTelling) async -> ReviewHearing
}

/// What became of the words to a review's session.
enum ReviewHearing: Equatable, Sendable {
    /// It heard them, or nobody is there to hear.
    case heard
    /// Not yet: they are said again at a later tick.
    case notYet
    /// Nor for a while now, its turn over: said again all the same, and the
    /// owner is called.
    case unheard
}

/// Who hears of a task's review: its holder, or, with it gone, the lead of
/// the task's epic (`tellReview`).
struct ReviewHearers: Equatable, Sendable {
    let holder: String?
    let lead: String?
}

/// The runner the desk starts programs by: the periodic commands' runner
/// under a root of its own.
protocol ReviewCommandPort: RoutineCommandPort {
    /// The folder of every project's runs.
    var root: String { get }
    /// The folder of [owner]'s runs in [project]: a reviewed task's
    /// number.
    func folder(project: String, owner: String) -> String
}

extension RoutineCommandRunner: ReviewCommandPort {}

/// Runs the reviews the app does (task 390, «Кто ведёт» of
/// `docs/records/2026-12-17-app-runs-review-design.md`): the reviewer's
/// program, then the judge's, each in its own clone, their reports into the
/// task through its `TrackerDesk`, and the word to the session whose work it
/// is. It keeps nothing of its own on disk: what goes is the header's
/// `review_run`, the process is the runner's folder, and a helper after this
/// one takes up both.
actor ReviewDesk {
    /// Where the runs of every project's reviews lie.
    static let rootName = "review-runs"
    /// The variables a review's command is told its run by.
    static let families = ["SAQLUME_REVIEW_"]
    /// The prefix of a run's own folder beside the runner's.
    static let folderPrefix = "review-"
    /// The wall clock running ahead of the monotonic one by more than this
    /// is the Mac's sleep.
    static let sleepSlack: TimeInterval = 30

    private let trackers: @Sendable (String) async throws -> TrackerDesk
    private let commands: any ReviewCommandPort
    private let port: ReviewPort
    private let clock: @Sendable () -> Date
    private let monotonic: @Sendable () -> TimeInterval
    private let zone: @Sendable () -> TimeZone
    private let tuned: SettingsInForce
    private let newID: @Sendable () -> String

    /// A program going, this helper's or taken up from the one before.
    private struct Going {
        let project: String
        let number: Int
        let run: ReviewRun
        let order: ReviewCommandOrder
        let identity: ProcessIdentity?
        /// The task's holder, whose account claude signs in with.
        let holder: String?
        /// When it began, on the monotonic clock and on the wall's: by this
        /// helper's count.
        let since: TimeInterval
        let wall: Date
    }

    /// Why the desk stopped a program: its end is not the program's own.
    private enum Stop { case silent, owner, gone }

    private var going: [RunKey: Going] = [:]
    private var starting: Set<RunKey> = []
    private var stopping: [RunKey: Stop] = [:]
    /// Ends the tracker did not take yet: written again at a tick.
    private var unwritten: [RunKey: (going: Going, result: RoutineCommandResult)] = [:]
    /// The tasks of each project whose header names a review.
    private(set) var pointer: [String: Set<Int>] = [:]
    /// The holders of the tasks whose review holds its session
    /// (`ReviewRun.holdsSession`), by project, in lower case: what the window
    /// does not call the owner to.
    private var held: [String: Set<String>] = [:]
    /// Who may be the one the result of a judged review does not reach
    /// (`ReviewRun.unheard`), by project, a review each.
    private var deaf: [String: [ReviewHearers]] = [:]
    /// The words on their way to the sessions: the window types for as long as
    /// a console makes it wait, and the helper's cycle does not (task 632).
    private var telling: [RunKey: Task<Void, Never>] = [:]

    init(
        trackers: @escaping @Sendable (String) async throws -> TrackerDesk, commands: any ReviewCommandPort,
        port: ReviewPort, clock: @escaping @Sendable () -> Date, monotonic: @escaping @Sendable () -> TimeInterval,
        zone: @escaping @Sendable () -> TimeZone,
        newID: @escaping @Sendable () -> String = { UUID().uuidString.lowercased() },
        tuned: @escaping SettingsInForce = { .untouched }
    ) {
        self.tuned = tuned
        self.trackers = trackers
        self.commands = commands
        self.port = port
        self.clock = clock
        self.monotonic = monotonic
        self.zone = zone
        self.newID = newID
    }

    /// The sessions that wait for a review and not for the owner.
    var holders: Set<String> { held.values.reduce(into: []) { $0.formUnion($1) } }

    /// The sessions the result of their review does not reach.
    var unheard: [ReviewHearers] { deaf.values.flatMap { $0 } }

    /// Whether a program goes: the Mac stays awake for it.
    var isGoing: Bool { !going.isEmpty }

    // MARK: - The pointer

    /// Reads [project]'s reviews anew after its tracker changed: a review
    /// that goes and has no program gets one, and a program whose review
    /// is gone, or is another by now, is stopped. Read off the disk: a
    /// project with no review has no desk made for it.
    func refresh(project: String) async {
        let index = TrackerScan.scan(project: project)
        var runs: [Int: ReviewRun] = [:]
        var holders: Set<String> = []
        var unheard: [ReviewHearers] = []
        for item in index.items where !item.isEpic && !item.isRelease && !item.isRoutine {
            guard let run = item.reviewRun else { continue }
            runs[item.number] = run
            if run.holdsSession, let holder = item.session { holders.insert(holder.lowercased()) }
            if run.phase == .judged, run.unheard {
                unheard.append(ReviewHearers(
                    holder: item.session, lead: item.epic.flatMap { index.item($0) }?.session))
            }
        }
        deaf[project] = unheard.isEmpty ? nil : unheard
        held[project] = holders.isEmpty ? nil : holders
        pointer[project] = runs.isEmpty ? nil : Set(runs.keys)
        for (key, program) in going where key.project == project {
            guard let run = runs[program.number], run.id == program.run.id, run.goes else {
                stop(key, why: .gone)
                continue
            }
        }
        for number in runs.keys.sorted() { await look(project: project, number: number) }
    }

    /// What task [number] of [project] needs now: a program started, a
    /// wait ended, the session told.
    private func look(project: String, number: Int) async {
        guard let tracker = try? await trackers(project), let work = try? await tracker.reviewWork(number) else {
            return
        }
        let run = work.run
        let key = RunKey(project: project, run: run.id)
        if run.goes {
            await launch(project: project, work: work, tracker: tracker)
        } else if run.phase == .waiting, let until = run.until, until <= clock() {
            await begin(project: project, number: number, run: run, holder: work.holder)
        } else if run.phase == .judged || !run.told {
            guard telling[key] == nil else { return }
            telling[key] = Task {
                defer { telling[key] = nil }
                await tell(project: project, number: number, tracker: tracker)
            }
        }
    }

    // MARK: - A program

    /// Starts the program [work] names, unless it goes already.
    private func launch(project: String, work: ReviewWork, tracker: TrackerDesk) async {
        let run = work.run
        let key = RunKey(project: project, run: run.id)
        guard let agent = run.agent, going[key] == nil, unwritten[key] == nil, !starting.contains(key) else { return }
        starting.insert(key)
        defer { starting.remove(key) }
        let folder = commands.folder(project: project, owner: String(work.number)) + "/" + Self.folderPrefix + run.id
        // The clone is of the repository that has the commit: the task may be
        // done in another the project lists (task 469).
        var source = ReviewSource.folder(project)
        if let commit = work.commit {
            let choice = await port.workflow(project)
            let repositories = choice.map { ProjectRepositories(project: project, choice: $0) }
                ?? ProjectRepositories(project: project)
            guard let home = repositories.holder(of: commit) else {
                await fail(
                    project: project, number: work.number, run: run, holder: work.holder,
                    said: "no repository of the project has the commit \(commit)")
                return
            }
            source = .clone(repository: home.folder, commit: commit)
        }
        let candidates = await port.candidates(project, work.number)
        var order = ReviewCommandOrder(
            agent: agent, folder: folder, source: source, brief: "", writes: candidates.writes)
        if agent.vendor == .codex { order.mcpServers = await port.mcpServers() }
        if agent.vendor == .claude { order.login = await port.login(project, work.holder) }
        // Awaited above: another look may have started it meanwhile.
        guard going[key] == nil, unwritten[key] == nil else { return }
        let manager = FileManager.default
        try? manager.removeItem(atPath: folder)
        let source0 = tracker.root + "/" + work.brief.folder
        guard (try? manager.createDirectory(
                atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil,
            let copy = try? port.briefCopy(project, work.number, work.brief.number, source0)
        else {
            try? manager.removeItem(atPath: folder)
            await fail(
                project: project, number: work.number, run: run, holder: work.holder,
                said: "its folder could not be laid")
            return
        }
        order.brief = copy
        let request = TrackerBrief.line(path: copy + "/" + TrackerBriefPackage.brief, language: await port.language())
        guard ReviewCommands.lay(order, request: request) else {
            try? manager.removeItem(atPath: folder)
            await fail(
                project: project, number: work.number, run: run, holder: work.holder,
                said: "its folder could not be laid")
            return
        }
        var command = RoutineCommandOrder(
            project: project, owner: .task(work.number), id: run.id, command: ReviewCommands.command(order),
            title: "review of task \(work.number)")
        command.runBinary = port.runBinary()
        command.environment = ReviewCommands.environment(order)
        let number = work.number
        guard let started = commands.start(command, ended: { [weak self] result in
            Task { await self?.ended(key, number: number, result: result) }
        }) else {
            try? manager.removeItem(atPath: folder)
            await fail(
                project: project, number: number, run: run, holder: work.holder,
                said: "its program could not be started")
            return
        }
        going[key] = Going(
            project: project, number: number, run: run, order: order, identity: started.identity,
            holder: work.holder, since: monotonic(), wall: clock())
    }

    /// A program that could not start: the next one goes. A tracker that
    /// does not take it leaves the review as it is for the next tick: looked
    /// at again now, it would start and fail without end.
    private func fail(project: String, number: Int, run: ReviewRun, holder: String?, said: String) async {
        guard let agent = run.agent else { return }
        let order = ReviewCommandOrder(agent: agent, folder: "", source: .folder(project), brief: "")
        let program = Going(
            project: project, number: number, run: run, order: order, identity: nil, holder: holder,
            since: monotonic(), wall: clock())
        let change = await failure(program, why: .crashed, said: said, cut: false)
        guard await write(change, project: project, number: number, run: run.id) == .written else { return }
        await look(project: project, number: number)
    }

    /// The program of [key] ended: its report goes into the task, or the
    /// next one goes.
    private func ended(_ key: RunKey, number: Int, result: RoutineCommandResult) async {
        guard let program = going.removeValue(forKey: key) else { return }
        let why = stopping.removeValue(forKey: key)
        if why == .owner || why == .gone {
            clean(program)
            return
        }
        await settle(program, result: result, timedOut: why == .silent)
    }

    /// Writes what [program]'s end brought; kept for a later tick when the
    /// tracker does not take it.
    private func settle(_ program: Going, result: RoutineCommandResult, timedOut: Bool) async {
        let key = RunKey(project: program.project, run: program.run.id)
        // The Mac slept under it when the wall clock went further than the
        // monotonic one, which sleep stops.
        let slept = clock().timeIntervalSince(program.wall) - (monotonic() - program.since) > Self.sleepSlack
        let cut = slept || result.why == RoutineWhy.macRestarted.rawValue
            || result.why == RoutineWhy.commandGone.rawValue
        let change: ReviewRunChange
        switch ReviewCommands.answer(program.order, code: result.code, lastLine: result.report) {
        case .report(let report) where !timedOut:
            change = program.run.step == .judge
                ? .judged(report)
                : .reviewed(
                    report, judge: await next(program.project, program.number, .judge, out: [], holder: program.holder),
                    id: newID())
        case .report:
            change = await failure(program, why: .silent, said: "", cut: cut)
        case .failed(let said):
            let why = ReviewBook.why(code: result.code, said: said, timedOut: timedOut)
            change = await failure(program, why: why, said: said, cut: cut)
        }
        switch await write(change, project: program.project, number: program.number, run: program.run.id) {
        case .written, .stale:
            say(change, of: program)
            clean(program)
            await look(project: program.project, number: program.number)
        case .badReport(let fault):
            let change = await failure(program, why: .badReport, said: fault.written, cut: false)
            if await write(change, project: program.project, number: program.number, run: program.run.id) == .failed {
                unwritten[key] = (program, result)
                return
            }
            say(change, of: program)
            clean(program)
            await look(project: program.project, number: program.number)
        case .failed:
            unwritten[key] = (program, result)
        }
    }

    /// Who goes after [program] fell so: the same once more when the Mac cut
    /// it off, else the next of its list.
    private func failure(_ program: Going, why: ReviewOut.Why, said: String, cut: Bool) async -> ReviewRunChange {
        guard let agent = program.run.agent else { return .stopped }
        if ReviewBook.goesAgain(why, cut: cut, again: program.run.again) {
            return .next(.run(agent, out: program.run.out), id: newID(), again: true)
        }
        var until: Date?
        if why == .limit { until = await port.backAt(agent.vendor, await port.login(program.project, program.holder)) }
        let out = program.run.out + [ReviewOut(agent: agent, why: why, until: until, said: said.isEmpty ? nil : said)]
        return .next(
            await next(program.project, program.number, program.run.step, out: out, holder: program.holder),
            id: newID())
    }

    /// Who does [step] of task [number] with [out] out of it.
    private func next(
        _ project: String, _ number: Int, _ step: ReviewRun.Step, out: [ReviewOut], holder: String?
    ) async -> ReviewStep {
        let list = await port.candidates(project, number).list(step)
        let login = await port.login(project, holder)
        var back: [AgentVendor: Date] = [:]
        for vendor in Set(list.map(\.vendor)) { back[vendor] = await port.backAt(vendor, login) }
        return ReviewBook.next(list, out: out, now: clock()) { back[$0] }
    }

    /// The step of a review that waits or was stopped begins anew.
    private func begin(project: String, number: Int, run: ReviewRun, holder: String?) async {
        let step = await next(project, number, run.step, out: [], holder: holder)
        guard await write(.anew(step, id: newID(), byOwner: false), project: project, number: number, run: run.id)
            == .written
        else { return }
        await look(project: project, number: number)
    }

    private enum Written: Equatable {
        case written
        /// The review is another by now, or none: nothing to write.
        case stale
        case badReport(ReviewReportFault)
        case failed
    }

    private func write(_ change: ReviewRunChange, project: String, number: Int, run: String) async -> Written {
        guard let tracker = try? await trackers(project), let workflow = await port.workflow(project) else {
            return .failed
        }
        let language = await port.language()
        do {
            _ = try await tracker.apply(
                .reviewRun(number: number, run: run, change: change, workflow: workflow, language: language))
            return .written
        } catch let fault as ReviewReportFault {
            return .badReport(fault)
        } catch TrackerRefusal.stageStale {
            return .stale
        } catch {
            return .failed
        }
    }

    /// Why [program] is out by [change], in its log, which the bar's Log
    /// opens: what it wrote goes with its folder (codex review of task 390,
    /// round 2, finding 5). With nobody left that log is the last the bar
    /// has, and it says it of each.
    private func say(_ change: ReviewRunChange, of program: Going) {
        guard case let .next(step, _, again) = change, !again else { return }
        let gone: [ReviewOut]
        switch step {
        case let .run(_, out): gone = out.suffix(1)
        case let .wait(_, out): gone = out
        }
        let path = log(project: program.project, number: program.number, id: program.run.id)
        for out in gone {
            commands.note("\(out.agent.written) is out: \(out.why.rawValue)\(out.said.map { ": " + $0 } ?? "")", log: path)
        }
    }

    /// The program's folders go: the runner's and its own.
    private func clean(_ program: Going) {
        commands.forget(project: program.project, owner: String(program.number), id: program.run.id)
        if !program.order.folder.isEmpty { try? FileManager.default.removeItem(atPath: program.order.folder) }
    }

    private func stop(_ key: RunKey, why: Stop) {
        guard let program = going[key] else { return }
        stopping[key] = why
        if let identity = program.identity { commands.stop(identity) }
    }

    /// saqlume is being removed: every program is stopped, and killed after
    /// [grace], as the periodic tasks' commands are (`RoutineDesk.stopAll`).
    /// Its folder may be on its way to the Trash, and it would spend the
    /// owner's limits for a report nobody takes. The review itself goes on in
    /// its task: a helper set up again starts its program anew.
    func stopAll(grace: TimeInterval = 3) async {
        var told: Set<ProcessIdentity> = []
        for (key, program) in going {
            stopping[key] = .gone
            if let identity = program.identity { told.formUnion(commands.stop(identity, grace: grace)) }
        }
        let until = Date().addingTimeInterval(grace + 1)
        while told.contains(where: commands.running), Date() < until {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    // MARK: - The session

    private func tell(project: String, number: Int, tracker: TrackerDesk) async {
        guard let telling = try? await tracker.reviewTelling(number, zone: zone()) else { return }
        switch await port.tell(project, telling) {
        case .heard: _ = await write(.told, project: project, number: number, run: telling.run)
        case .unheard: _ = await write(.unheard, project: project, number: number, run: telling.run)
        case .notYet: break
        }
    }

    // MARK: - The tick

    /// The desk's tick, from the helper's cycle: a program past its
    /// patience stopped, ends the tracker refused written again, waits over
    /// begun and sessions told.
    func tick() async {
        let now = monotonic()
        let patience = tuned().seconds(.reviewPatience)
        for (key, program) in going where stopping[key] == nil && now - program.since > patience {
            stop(key, why: .silent)
        }
        for (key, end) in unwritten {
            unwritten[key] = nil
            await settle(end.going, result: end.result, timedOut: false)
        }
        for (project, numbers) in pointer {
            for number in numbers.sorted() { await look(project: project, number: number) }
        }
    }

    // MARK: - The helper before

    /// Takes up the programs the helper before left: one whose review goes
    /// on is watched as this one's, one whose review is gone is stopped and
    /// its folders go.
    func adopt() async {
        for order in commands.kept() {
            // A review's order names its task: by `task` since task 426, by
            // `number` before.
            guard let number = order.task ?? order.number else { continue }
            let key = RunKey(project: order.project, run: order.id)
            let work = try? await trackers(order.project).reviewWork(number)
            let run = work?.run
            let folder = commands.folder(project: order.project, owner: String(number)) + "/" + Self.folderPrefix
                + order.id
            guard let run, run.id == order.id, run.goes, let agent = run.agent else {
                if let started = commands.going(order), let identity = started.identity { commands.stop(identity) }
                commands.forget(project: order.project, owner: String(number), id: order.id)
                try? FileManager.default.removeItem(atPath: folder)
                continue
            }
            let program = Going(
                project: order.project, number: number, run: run,
                order: ReviewCommandOrder(agent: agent, folder: folder, source: .folder(order.project), brief: ""),
                identity: nil, holder: work?.holder, since: monotonic(), wall: clock())
            switch commands.adopt(order, ended: { [weak self] result in
                Task { await self?.ended(key, number: number, result: result) }
            }) {
            case .going(let started, _):
                going[key] = Going(
                    project: program.project, number: program.number, run: run, order: program.order,
                    identity: started.identity, holder: program.holder, since: program.since, wall: program.wall)
            case .ended(let result, _):
                await settle(program, result: result, timedOut: false)
            }
            pointer[order.project, default: []].insert(number)
        }
        sweep()
    }

    /// Takes away the folders of runs no program goes for: left by a helper
    /// gone between a program's end and its folder's removal.
    private func sweep() {
        let manager = FileManager.default
        func inside(_ folder: String) -> [String] {
            ((try? manager.contentsOfDirectory(atPath: folder)) ?? []).map { folder + "/" + $0 }
        }
        let ids = Set(going.keys.map(\.run)).union(unwritten.keys.map(\.run))
        for folder in inside(commands.root).flatMap(inside).flatMap(inside) {
            let name = (folder as NSString).lastPathComponent
            guard name.hasPrefix(Self.folderPrefix), !ids.contains(String(name.dropFirst(Self.folderPrefix.count)))
            else { continue }
            try? manager.removeItem(atPath: folder)
        }
    }

    /// Where the programs of run [id] of task [number]'s review write: one
    /// log for its every program, kept after it as a routine's is.
    nonisolated func log(project: String, number: Int, id: String) -> String {
        commands.folder(project: project, owner: String(number)) + "/\(id).log"
    }

    // MARK: - The owner

    /// The owner stops the review of task [number]: its program too.
    func stop(project: String, number: Int) async throws {
        let tracker = try await trackers(project)
        guard let run = try await tracker.reviewWork(number)?.run, let workflow = await port.workflow(project) else {
            throw TrackerRefusal.stageStale(number)
        }
        _ = try await tracker.apply(
            .reviewRun(
                number: number, run: run.id, change: .stopped, workflow: workflow, language: await port.language()))
        stop(RunKey(project: project, run: run.id), why: .owner)
        await look(project: project, number: number)
    }

    /// The owner has the review of task [number], which waits or was
    /// stopped, begin anew.
    func again(project: String, number: Int) async throws {
        let tracker = try await trackers(project)
        guard let work = try await tracker.reviewWork(number), work.run.phase == .waiting || work.run.phase == .stopped
        else { throw TrackerRefusal.stageStale(number) }
        let run = work.run
        let step = await next(project, number, run.step, out: [], holder: work.holder)
        guard let workflow = await port.workflow(project) else { throw TrackerRefusal.stageStale(number) }
        _ = try await tracker.apply(
            .reviewRun(
                number: number, run: run.id, change: .anew(step, id: newID(), byOwner: true), workflow: workflow,
                language: await port.language()))
        pointer[project, default: []].insert(number)
        await look(project: project, number: number)
    }

    /// For the cases: returns once no program goes.
    var goingCount: Int { going.count }
}
